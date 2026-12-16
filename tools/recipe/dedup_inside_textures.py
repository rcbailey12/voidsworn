"""Relink stage 7 interior maps, without decoding or re-encoding a pixel.

python dedup_inside_textures.py SHIPS [--dry-run] [--manifest]
python dedup_inside_textures.py SHIPS --apply --stage NEW_FOLDER --manifest
python dedup_inside_textures.py NEW_FOLDER --verify --manifest

Savings assume one flat directory. For a tree of CODE/ folders, --stage writes
a separate flat set of GLBs and their images for import experiments. It is not
a replacement for the per-code install tree. Only a flat folder can be edited
in place. inside_relinks.json records original paths, image indices and hashes
for reversal. To undo, copy each shared file back under its old name and set
the listed image URIs back before removing newly created shared files.
"""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import struct
import tempfile


INSIDE = re.compile(r'[A-Za-z0-9_-]+_(inside_[a-z0-9_]+_[0-9a-fA-F]{8}_[a-z]+[.](?:jpg|png))')
REPORT = 'inside_relinks.json'


def shared_name(name):
    match = INSIDE.fullmatch(name)
    return 'shared_' + match[1] if match else name


def write_shared(path, data):
    """Stage 7 may reuse an earlier export only if the encoded bytes agree."""
    try:
        with Path(path).open('xb') as out:
            out.write(data)
    except FileExistsError:
        if fingerprint(Path(path))['sha256'] != hashlib.sha256(data).hexdigest():
            raise ValueError(f'SHA-256 collision for {path}')


def fingerprint(path):
    with path.open('rb') as f:
        return dict(bytes=path.stat().st_size, sha256=hashlib.file_digest(f, 'sha256').hexdigest())


def read_json_chunk(path):
    # Do not load the much larger geometry chunk during inventory.
    with path.open('rb') as f:
        magic, version, total, size, kind = struct.unpack('<4sIII4s', f.read(20))
        if ((magic, version, kind) != (b'glTF', 2, b'JSON') or total != path.stat().st_size
                or size % 4 or total % 4 or 20 + size > total):
            raise ValueError(f'invalid GLB header in {path}')
        doc = json.loads(f.read(size))
        offset = f.tell()
        while f.tell() < total:
            length, tag = struct.unpack('<I4s', f.read(8))
            if length % 4 or f.seek(length, 1) > total or tag == b'JSON':
                raise ValueError(f'invalid GLB chunk in {path}')
        return doc, offset


def relink(src, dest, changes):
    doc, offset = read_json_chunk(src)
    for change in changes:
        image = doc['images'][change['index']]
        if image['uri'] != change['old']:
            raise ValueError(f'{src} changed during scan')
        image['uri'] = change['new']
    data = json.dumps(doc, separators=(',', ':')).encode()
    data += b' ' * (-len(data) % 4)
    total = src.stat().st_size - offset + 20 + len(data)
    with tempfile.NamedTemporaryFile(dir=dest.parent, delete=False) as out, src.open('rb') as f:
        out.write(struct.pack('<4sIII4s', b'glTF', 2, total, len(data), b'JSON'))
        out.write(data)
        f.seek(offset)
        shutil.copyfileobj(f, out)
    Path(out.name).replace(dest)


def inventory(root):
    glbs, maps, groups, changes = {}, {}, {}, {}
    for glb in sorted(root.rglob('*.glb')):
        if glb.is_symlink():
            raise ValueError(f'linked GLB: {glb}')
        if glb.name in glbs:
            raise ValueError(f'duplicate GLB name in flat output: {glb.name}')
        glbs[glb.name] = glb
        doc, _ = read_json_chunk(glb)
        for i, image in enumerate(doc.get('images', [])):
            uri = image.get('uri', '')
            if not uri or uri.startswith('data:'):
                continue
            if not re.fullmatch(r'[A-Za-z0-9_.-]+', uri) or uri in ('.', '..', REPORT, 'manifest.json'):
                raise ValueError(f'{glb}: expected a local image filename, got {uri!r}')
            src = glb.parent / uri
            if not src.is_file() or src.is_symlink():
                raise ValueError(f'missing or linked image: {src}')
            name = shared_name(uri)
            if not INSIDE.fullmatch(uri):
                if maps.setdefault(uri, src) != src:
                    raise ValueError(f'duplicate image name in flat output: {uri}')
                continue
            group = groups.setdefault(name, set())
            group.add(src)
            # Include an existing destination even if no GLB references it yet.
            dest = glb.parent / name
            if dest.is_symlink():
                raise ValueError(f'linked destination: {dest}')
            if dest.exists():
                group.add(dest)
            if uri != name:
                changes.setdefault(glb.name, []).append(dict(index=i, old=uri, new=name))
    if not glbs:
        raise ValueError(f'no GLBs under {root}')
    return glbs, maps, groups, changes


def checked_manifest(root, glbs, hashes):
    doc = json.loads((root / 'manifest.json').read_bytes())
    for code, row in doc['ships'].items():
        files = row['files']
        referenced = set()
        for name, info in files.items():
            if name.endswith('.glb'):
                if info != fingerprint(glbs[name]):
                    raise ValueError(f'manifest mismatch: {name}')
                gltf, _ = read_json_chunk(glbs[name])
                referenced.update(im['uri'] for im in gltf.get('images', [])
                                  if INSIDE.fullmatch(im.get('uri', '')))
            elif INSIDE.fullmatch(name) and info != hashes.get(shared_name(name)):
                raise ValueError(f'manifest mismatch: {name}')
        if referenced != {name for name in files if INSIDE.fullmatch(name)}:
            raise ValueError(f'manifest interior names differ from GLB: {code}')
    return doc


def run(root, mode='dry-run', stage=None, manifest=False):
    glbs, maps, groups, changes = inventory(root)
    nested = any(p.parent != root for p in glbs.values())
    hashes = {}
    removed = saved = 0
    for name, paths in sorted(groups.items()):
        sources = sorted(paths)
        info = fingerprint(sources[0])
        for source in sources[1:]:
            if fingerprint(source) != info:
                raise ValueError(f'SHA-256 collision for {name}: {sources[0]} and {source}')
        hashes[name] = info
        removed += len(sources) - 1
        saved += (len(sources) - 1) * info['bytes']
    summary = dict(mode=mode, layout='nested' if nested else 'flat', glbs=len(glbs),
                   glbs_to_relink=len(changes), interior_files=len(groups) + removed,
                   unique_groups=len(groups), duplicate_files_removed=removed, bytes_saved=saved)
    if manifest:
        doc = checked_manifest(root, glbs, hashes)
    if mode == 'verify':
        if changes or removed:
            raise ValueError('interior maps still need relinking')
        report = root / REPORT
        if report.exists() and json.loads(report.read_bytes())['shared'] != hashes:
            raise ValueError('shared files differ from the relink report')
        return summary
    if mode != 'apply' or (not changes and not stage):
        return summary
    if nested and not stage:
        raise ValueError('use --stage NEW_FOLDER for GLBs in separate directories')
    out = stage or root
    if stage:
        if stage.is_relative_to(root):
            raise ValueError('stage must be outside the source tree')
        out.mkdir()
    report = dict(shared=hashes, images=changes,
                  originals={name: [p.relative_to(root).as_posix() for p in sorted(paths)]
                             for name, paths in sorted(groups.items())})
    with (out / REPORT).open('x', encoding='utf-8') as f:
        json.dump(report, f, indent=1)
    if stage:
        for name, src in maps.items():
            shutil.copyfile(src, out / name)
    for name, paths in groups.items():
        dest = out / name
        if dest not in paths:
            with dest.open('xb') as f, min(paths).open('rb') as src:
                shutil.copyfileobj(src, f)
        if fingerprint(dest) != hashes[name]:
            raise ValueError(f'copy mismatch: {name}')
    for name, src in glbs.items():
        if name in changes:
            relink(src, out / name, changes[name])
        elif stage:
            shutil.copyfile(src, out / name)
    if manifest:
        for row in doc['ships'].values():
            if stage and 'pc_path' in row:
                row['pc_path'] = './'
            row['files'] = {shared_name(name): fingerprint(out / name) if name in changes else info
                            for name, info in row['files'].items()}
        with tempfile.NamedTemporaryFile(dir=out, mode='w', encoding='utf-8', delete=False) as f:
            json.dump(doc, f, indent=1)
        Path(f.name).replace(out / 'manifest.json')
    # No source removal until all references have been replaced and checked.
    run(out, 'verify', manifest=manifest)
    if not stage:
        for name, paths in groups.items():
            for src in paths:
                if src.name != name:
                    if fingerprint(src) != hashes[name]:
                        raise ValueError(f'{src} changed during relink, keeping original')
                    src.unlink()
    return summary


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('folder', type=Path)
    modes = parser.add_mutually_exclusive_group()
    for mode in ('dry-run', 'apply', 'verify'):
        modes.add_argument('--' + mode, dest='mode', action='store_const', const=mode)
    parser.set_defaults(mode='dry-run')
    parser.add_argument('--manifest', action='store_true', help='check and update manifest.json')
    parser.add_argument('--stage', type=Path, help='write a flat copy in a new folder')
    args = parser.parse_args()
    if args.stage and args.mode != 'apply':
        parser.error('--stage requires --apply')
    try:
        print(json.dumps(run(args.folder.resolve(), args.mode, args.stage and args.stage.resolve(), args.manifest)))
    except (OSError, ValueError, KeyError, struct.error) as exc:
        parser.error(str(exc))
