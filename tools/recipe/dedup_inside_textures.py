"""Relink stage 7 interior maps, without decoding or re-encoding a pixel.

python dedup_inside_textures.py SHIPS [--dry-run] [--shared-dir] [--manifest]
python dedup_inside_textures.py SHIPS --apply --stage NEW_FOLDER --shared-dir --manifest
python dedup_inside_textures.py NEW_FOLDER --verify --shared-dir --manifest

Default output is flat. For a tree of CODE/ folders, --shared-dir preserves
them and puts interior maps in their sibling shared_inside/. Use the same
flag for verification. Prefer --stage to keep the source intact. Without
--stage, --apply replaces GLBs and removes verified redundant originals.
inside_relinks.json records original paths, image indices and hashes. To
undo, restore those files, image URIs and interior_map_means keys and refresh
manifest hashes before removing newly created shared files.
"""
import argparse
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import tempfile


INSIDE = re.compile(r'[A-Za-z0-9_-]+_(inside_[a-z0-9_]+_[0-9a-fA-F]{8}_[a-z]+[.](?:jpg|png))')
REPORT = 'inside_relinks.json'
SHARED = 'shared_inside'
PREFIX = '../' + SHARED + '/'


def shared_name(name):
    match = INSIDE.fullmatch(name)
    return 'shared_' + match[1] if match else name


def shared_uri(name, shared_dir):
    if not INSIDE.fullmatch(name):
        raise ValueError(f'invalid interior filename: {name}')
    return (PREFIX if shared_dir else '') + shared_name(name)


@contextmanager
def atomic_output(path):
    tmp = tempfile.NamedTemporaryFile(dir=path.parent, delete=False)
    try:
        with tmp:
            yield tmp
        os.replace(tmp.name, path)
    finally:
        Path(tmp.name).unlink(missing_ok=True)


def write_shared(path, data):
    path = Path(path)
    if path.is_symlink():
        raise ValueError(f'linked destination: {path}')
    if path.exists():
        if fingerprint(path)['sha256'] != hashlib.sha256(data).hexdigest():
            raise ValueError(f'SHA-256 collision for {path}')
        return
    with atomic_output(path) as out:
        out.write(data)


def write_json(path, doc):
    with atomic_output(path) as out:
        out.write(json.dumps(doc, indent=1).encode())


def fingerprint(path):
    digest = hashlib.sha256()
    with path.open('rb') as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b''):
            digest.update(chunk)
        return dict(bytes=f.tell(), sha256=digest.hexdigest())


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


def relink_means(nodes, renames):
    # check_export._map_mean looks up the exact URI when PIL isn't available.
    for node in nodes:
        extras = node.get('extras')
        if not isinstance(extras, dict):
            continue
        for owner in (extras, extras.get('voidsworn_destruct')):
            if not isinstance(owner, dict) or 'interior_map_means' not in owner:
                continue
            means = owner['interior_map_means']
            for old, new in renames.items():
                if old not in means:
                    continue
                if new in means and means[new] != means[old]:
                    raise ValueError(f'conflicting interior_map_means for {new}')
                means[new] = means.pop(old)


def relink(src, dest, changes, shared_dir):
    doc, offset = read_json_chunk(src)
    renames = {}
    for change in changes:
        image = doc['images'][change['index']]
        if image['uri'] != change['old']:
            raise ValueError(f'{src} changed during scan')
        new = shared_uri(change['old'], shared_dir)
        if new != change['new']:
            raise ValueError(f'{src}: invalid shared URI')
        image['uri'] = new
        renames[change['old']] = new
    relink_means(doc.get('nodes', []), renames)
    data = json.dumps(doc, separators=(',', ':')).encode()
    data += b' ' * (-len(data) % 4)
    total = src.stat().st_size - offset + 20 + len(data)
    with atomic_output(dest) as out, src.open('rb') as f:
        out.write(struct.pack('<4sIII4s', b'glTF', 2, total, len(data), b'JSON'))
        out.write(data)
        f.seek(offset)
        shutil.copyfileobj(f, out)


def image_name(uri, shared_dir):
    """Accept one exact sibling URI form. Never join a relative URI to a path."""
    if shared_dir and uri.startswith(PREFIX):
        name = uri[len(PREFIX):]
        if INSIDE.fullmatch(name) and uri == shared_uri(name, True):
            return name
    elif (re.fullmatch(r'[A-Za-z0-9_.-]+', uri)
          and uri.lower() not in ('.', '..', REPORT, 'manifest.json')
          and not uri.lower().endswith('.glb')):
        return uri
    raise ValueError(f'expected a local image filename or canonical shared URI, got {uri!r}')


def image_path(root, folder, uri, shared_dir):
    name = image_name(uri, shared_dir)
    src = (root / SHARED if uri != name else folder) / name
    if not src.is_file() or src.is_symlink():
        raise ValueError(f'missing or linked image: {src}')
    return src


def inventory(root, shared_dir):
    glbs, maps, groups, changes = {}, {}, {}, {}
    if shared_dir:
        shared = root / SHARED
        if shared.is_symlink() or shared.resolve() != shared or (shared.exists() and not shared.is_dir()):
            raise ValueError(f'expected a real shared directory: {shared}')
    for glb in sorted(root.rglob('*.glb')):
        if glb.is_symlink() or glb.resolve() != glb:
            raise ValueError(f'linked GLB: {glb}')
        if shared_dir and (glb.parent.parent != root or glb.parent == shared):
            raise ValueError(f'--shared-dir requires GLBs one folder below the root: {glb}')
        if glb.name in glbs:
            raise ValueError(f'duplicate GLB name: {glb.name}')
        glbs[glb.name] = glb
        doc, _ = read_json_chunk(glb)
        for i, image in enumerate(doc.get('images', [])):
            uri = image.get('uri', '')
            if not uri or uri.startswith('data:'):
                continue
            src = image_path(root, glb.parent, uri, shared_dir)
            if not INSIDE.fullmatch(src.name):
                key = src.relative_to(root) if shared_dir else Path(uri)
                if maps.setdefault(key, src) != src:
                    raise ValueError(f'duplicate image name in flat output: {uri}')
                continue
            name = shared_name(src.name)
            group = groups.setdefault(name, set())
            group.add(src)
            # Include an existing destination even if no GLB references it yet.
            dest = (shared if shared_dir else glb.parent) / name
            if dest.is_symlink():
                raise ValueError(f'linked destination: {dest}')
            if dest.exists():
                group.add(dest)
            new = shared_uri(src.name, shared_dir)
            if uri != new:
                changes.setdefault(glb.name, []).append(dict(index=i, old=uri, new=new))
    if not glbs:
        raise ValueError(f'no GLBs under {root}')
    return glbs, maps, groups, changes


def checked_manifest(root, glbs, shared_dir):
    doc = json.loads((root / 'manifest.json').read_bytes())
    checked = {}
    for code, row in doc['ships'].items():
        files = row['files']
        glb = glbs.get(code + '.glb')
        if not glb or glb.name not in files or (shared_dir and glb.parent.name != code):
            raise ValueError(f'manifest missing ship GLB: {code}')
        referenced, listed = set(), set()
        for name in files:
            if name.endswith('.glb'):
                path = glbs.get(name)
                if not path or path.parent != glb.parent:
                    raise ValueError(f'manifest mismatch: {name}')
                gltf, _ = read_json_chunk(path)
                referenced.update(im['uri'] for im in gltf.get('images', [])
                                  if INSIDE.fullmatch(im.get('uri', '').removeprefix(PREFIX)))
            elif INSIDE.fullmatch(image_name(name, shared_dir)):
                listed.add(name)
        if referenced != listed:
            raise ValueError(f'manifest interior names differ from GLB: {code}')
        for name, info in files.items():
            path = glbs.get(name) or image_path(root, glb.parent, name, shared_dir)
            if path not in checked:
                checked[path] = fingerprint(path)
            if info != checked[path]:
                raise ValueError(f'manifest mismatch: {name}')
    return doc


def run(root, mode='dry-run', stage=None, manifest=False, shared_dir=False):
    root = root.resolve()
    glbs, maps, groups, changes = inventory(root, shared_dir)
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
        doc = checked_manifest(root, glbs, shared_dir)
    if mode == 'verify':
        if changes or removed:
            raise ValueError('interior maps still need relinking')
        report = root / REPORT
        if report.exists() and json.loads(report.read_bytes())['shared'] != hashes:
            raise ValueError('shared files differ from the relink report')
        return summary
    if mode != 'apply' or (not changes and not stage):
        return summary
    if nested and not stage and not shared_dir:
        raise ValueError('use --stage NEW_FOLDER or --shared-dir for GLBs in separate directories')
    out = stage or root
    if stage:
        if stage.resolve().is_relative_to(root):
            raise ValueError('stage must be outside the source tree')
        out.mkdir()
        if shared_dir:
            for folder in {src.parent.name for src in glbs.values()}:
                (out / folder).mkdir()
    elif (out / REPORT).exists():
        raise ValueError(f'preserving prior {REPORT}, use a fresh stage')
    shared = out / SHARED if shared_dir else out
    if shared_dir and groups:
        shared.mkdir(exist_ok=True)
    report = dict(shared=hashes, images=changes,
                  originals={name: [p.relative_to(root).as_posix() for p in sorted(paths)]
                             for name, paths in sorted(groups.items())})
    if stage:
        for name, src in maps.items():
            shutil.copyfile(src, out / name)
    for name, paths in groups.items():
        dest = shared / name
        if dest not in paths:
            write_shared(dest, min(paths).read_bytes())
        if fingerprint(dest) != hashes[name]:
            raise ValueError(f'copy mismatch: {name}')
    for name, src in glbs.items():
        dest = out / (src.relative_to(root) if shared_dir else name)
        if name in changes:
            relink(src, dest, changes[name], shared_dir)
        elif stage:
            shutil.copyfile(src, dest)
    if manifest:
        for code, row in doc['ships'].items():
            folder = out / code if shared_dir else out
            if stage and 'pc_path' in row:
                row['pc_path'] = f'{code}/' if shared_dir else './'
            files = {}
            for name, info in row['files'].items():
                if name in changes:
                    info = fingerprint(folder / name)
                elif INSIDE.fullmatch(name):
                    name = shared_uri(name, shared_dir)
                files[name] = info
            row['files'] = files
        write_json(out / 'manifest.json', doc)
    # No source removal until all references have been replaced and checked.
    run(out, 'verify', manifest=manifest, shared_dir=shared_dir)
    write_json(out / REPORT, report)
    if not stage:
        for name, paths in groups.items():
            for src in paths:
                if src != shared / name:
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
    parser.add_argument('--stage', type=Path, help='write a copy in a new folder outside the source')
    parser.add_argument('--shared-dir', action='store_true',
                        help='keep CODE/ folders and share maps via ../shared_inside/')
    args = parser.parse_args()
    if args.stage and args.mode != 'apply':
        parser.error('--stage requires --apply')
    try:
        print(json.dumps(run(args.folder, args.mode, args.stage, args.manifest, args.shared_dir)))
    except (OSError, ValueError, KeyError, struct.error) as exc:
        parser.error(str(exc))
