"""Validate and pack an offline r2 bake in the shared Godot death-atlas format."""
import argparse
import hashlib
import io
import json
import math
from pathlib import Path
import shutil
import struct
import sys
import time

import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[3]
sys.path[:0] = [str(HERE.parent), str(ROOT / 'tools')]
import pack_death
import picture_provenance as proof

PILOT = ROOT / 'godot/fx/atlases/pilot'
LAYERS = {
    'flash': ('FLASH', 'flash.gd', 'Camera-facing light, short life'),
    'core': ('CORE', 'core.gd', 'Camera-facing cooling light'),
    'smoke': ('GAS', 'smoke.gd', 'Directional vent volume'),
    'sparks': ('MOLTEN DROPLETS', 'sparks.gd', 'Compact weapon-hit droplets'),
    'scorch': ('SCORCH', 'scorch.gd', 'Surface-aligned hot lip and soot'),
}
METAL = {'flash', 'core', 'smoke', 'sparks', 'scorch'}
PILOTS = {
    'sunward_death': ('SUNWARD DEATH', {'flash'}),
    'glasswright_death': ('GLASSWRIGHT DEATH', {'flash', 'core'}),
    'sunward_heavy_hit': ('SUNWARD HEAVY HIT', METAL),
}
STAGE = 'paint proof'  # Registered offline evidence stage.
BG = '#0b111e'
MATTE = '#151e30'


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def file_record(path, directory):
    return dict(name=path.relative_to(directory).as_posix(), bytes=path.stat().st_size, sha256=digest(path))


def verify_atlases(paths, pixels, layer, require_flow=None):
    data = {}
    for suffix, target in paths.items():
        with Image.open(target) as im:
            if im.size != (pixels, pixels) or im.mode != 'RGBA':
                raise ValueError(f'Wrong atlas layout or pixel format: {target}')
            data[suffix] = np.array(im)
        settings = target.with_suffix('.png.import').read_text(encoding='utf-8')
        if not all(s in settings for s in ('compress/mode=0', 'mipmaps/generate=false',
                                           'process/fix_alpha_border=false', 'process/premult_alpha=false')):
            raise ValueError(f'Unsafe data texture import: {target}')
    motion = data['flow']
    alpha = data['color'][:, :, 3].astype(np.int16)
    thick = data['thickness']
    cell = pixels // 4
    if not np.all(motion[:cell, :cell, 2:] == 127) or not np.all(motion[-cell:, -cell:, :2] == 127):
        raise ValueError('Death atlas endpoints must not wrap')
    if np.max(np.abs(alpha - thick[:, :, 2])) > 1 or not np.array_equal(thick[:, :, 2], thick[:, :, 3]):
        raise ValueError('Thickness coverage did not come from the rendered alpha')
    if np.any((thick[:, :, 0] > 0) & (alpha == 0)):
        raise ValueError('Thickness leaks out of the rendered alpha')
    frames = []
    for i in range(16):
        x, y = i % 4 * cell, i // 4 * cell
        a = alpha[y:y+cell, x:x+cell]
        frames.append(int(np.max(a)))
        border = np.concatenate([a[0], a[-1], a[:, 0], a[:, -1]])
        if np.max(border) > 8:
            raise ValueError(f'{layer} artwork reaches cell edge at {i:02d} (alpha {np.max(border)})')
    # A short flash legitimately leaves blank end cells, unlike a smoke pass or
    # a cooling scar. Fail on an empty layer without forcing a perpetual flash.
    min_cells = {'flash': 2, 'core': 3, 'smoke': 5, 'sparks': 4, 'scorch': 8, 'arc': 3, 'pop': 3}   # arc, pop: issue 3139
    if sum(m >= 9 for m in frames) < min_cells[layer] or max(frames) < (15 if layer == 'smoke' else 45):
        raise ValueError(f'{layer} missing visible frames: {frames}')
    need_flow = (layer in ('smoke', 'sparks')) if require_flow is None else bool(require_flow)
    if need_flow:
        vectors = np.abs(motion[alpha >= 9].astype(np.int16) - 127)
        if not np.all(np.max(vectors, axis=0) > 3):
            raise ValueError(f'{layer} missing measured bidirectional displacement')
    elif require_flow is False:
        if not np.all(motion == 127):
            raise ValueError(f'{layer} sparse layer must keep neutral zero optical flow (127)')
    return frames


def verify_piece(path):
    b = path.read_bytes()
    magic, version, total, size, tag = struct.unpack_from('<4sIII4s', b)
    if (magic, version, total, tag) != (b'glTF', 2, len(b), b'JSON'):
        raise ValueError(f'Invalid GLB header: {path}')
    model = json.loads(b[20:20+size])
    if len(model['meshes']) != 1 or 'animations' in model or len(model['materials']) != 2:
        raise ValueError(f'Expected one mesh with skin and cut edge on {path}')
    tree = model['nodes'][model['scenes'][model['scene']]['nodes'][0]]
    if 'mesh' not in tree or any(k in tree for k in ('matrix', 'translation', 'rotation', 'scale')):
        raise ValueError(f'Expected mesh local to its pivot on {path}')
    primitives = model['meshes'][0]['primitives']
    if {p['material'] for p in primitives} != {0, 1}:
        raise ValueError(f'Missing surface or rim primitives: {path}')
    tris = sum(model['accessors'][p['indices']]['count'] // 3 for p in primitives)
    if len(b) > 512*1024 or tris < 4 or tris > 6400:
        raise ValueError(f'Expected a small fracture mesh in {path}, got {len(b)} bytes and {tris} triangles')
    return tris


def cell_image(atlas, index):
    n = atlas.width // 4
    x, y = index % 4 * n, index // 4 * n
    return atlas.crop((x, y, x+n, y+n))


def picfont(px):
    return ImageFont.load_default(size=px)


def aligned_base(name, index, r2_origin, raw):
    r1 = json.loads((PILOT / 'bake_manifest.json').read_text(encoding='utf-8'))
    path = PILOT / (name + '_color.png')
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != r1['atlases'][name]['files']['color']['sha256']:
        raise ValueError(f'Run 1 comparison PNG does not match its manifest: {path}')
    with Image.open(io.BytesIO(data)) as atlas:
        old = cell_image(atlas, index).resize((raw, raw), Image.Resampling.LANCZOS)
    r1_origin = r1['source']['records'][name]['origin_uv']
    # Align on the contact, not the bitmap edge. No scaling change with revision.
    dest = [round((new - prev)*raw) for new, prev in zip(r2_origin, r1_origin)]
    return old, dest


def review(name, record, source, packed, frames, render, target, smoke):
    label = PILOTS[name][0]
    stage = 'smoke bake, not final' if smoke else 'full OptiX bake, not integrated'
    tile = record['render_tile']
    index = record['review_frame']
    width_at_170 = source['camera']['width'] * record['source']['length_world'] / source['camera']['normalized_ship_to_card']
    units_per_px = 2*170*math.tan(math.pi/8)/1080
    game_px = round(width_at_170 / units_per_px)
    rendered = render / name
    with Image.open(rendered / 'solid_preview.png') as im:
        model = im.convert('RGBA')
    r1, offset = aligned_base(name, index, record['origin_uv'], tile)

    left = Image.new('RGBA', (tile, tile), MATTE)
    right = left.copy()
    # Heavy hit gets the same hull backing on both revisions. Death r1 already
    # contains its own (billboard) solids. The r2 solids below are a preview only.
    if name.endswith('_hit'):
        left.alpha_composite(model)
        right.alpha_composite(model)
    elif 'smoke' in frames:
        right.alpha_composite(cell_image(frames['smoke'], index))
        right.alpha_composite(model)
    else:
        right.alpha_composite(model)
    left.alpha_composite(r1, tuple(offset))
    for layer in ('scorch', 'smoke', 'core', 'sparks', 'flash'):
        if layer in frames and not (layer == 'smoke' and name.endswith('_death')):
            right.alpha_composite(cell_image(frames[layer], index))

    swatches = (0, 1, 2, 3, 5, 8, 11, 15)
    header, row_h, width = 238, 78, 946
    board = Image.new('RGB', (width, header + row_h*len(frames) + 89), BG)
    draw = ImageDraw.Draw(board)
    draw.text((20, 11), label + '  /  R2', fill='#f7f1de', font=picfont(25))
    draw.text((21, 46), f'Stage bake  |  {stage}  |  {tile} px source cells',
              fill='#aabbd5', font=picfont(15))
    draw.text((21, 76), 'CAMERA 170 SCALE', fill='#efc782', font=picfont(15))
    draw.text((21, 101), 'Offline orthographic composite', fill='#ced7e5', font=picfont(13))
    draw.text((21, 122), '45 deg FOV / 1080p reference', fill='#ced7e5', font=picfont(13))
    draw.text((21, 143), f'{game_px} px card at 1:1 output', fill='#ced7e5', font=picfont(13))
    draw.text((21, 164), f'Frame {index+1:02d}  /  {index*record["seconds"]/15:.2f}s / contact aligned',
              fill='#ced7e5', font=picfont(13))
    draw.text((21, 185), f'{record["hull"]}  |  {len(record["pieces"])} exported pieces',
              fill='#ced7e5', font=picfont(13))
    for x, image, title in ((381, left, 'R1  /  COMPOSITE BILLBOARD'), (639, right, 'R2  /  SEPARATE LAYERS')):
        draw.text((x, 69), title, fill='#efc782', font=picfont(13))
        board.paste(image.resize((game_px, game_px), Image.Resampling.LANCZOS).convert('RGB'), (x, 90))
    # The source atlases hold all 16 cells. Use the key stages in the picture.
    frame_top = header + 9
    for j, ix in enumerate(swatches):
        x = 182 + j*94
        draw.text((x+4, frame_top), f'{ix+1:02d} / {ix*record["seconds"]/15:.2f}s',
                  fill='#b9c7df', font=picfont(11))
    for i, layer in enumerate(k for k in ('flash', 'core', 'smoke', 'sparks', 'scorch') if k in frames):
        y = frame_top + 18 + i*row_h
        draw.line((20, y, width-20, y), fill='#2d3b52')
        draw.text((20, y+16), LAYERS[layer][0], fill='#f7f1de', font=picfont(14))
        draw.text((20, y+39), LAYERS[layer][1], fill='#aabbd5', font=picfont(12))
        for j, ix in enumerate(swatches):
            x = 182 + j*94
            matte = Image.new('RGBA', (72, 72), MATTE)
            matte.alpha_composite(cell_image(frames[layer], ix).resize(matte.size, Image.Resampling.LANCZOS))
            board.paste(matte.convert('RGB'), (x, y+3))
    if board.height > 720:
        raise ValueError('Review sheet exceeds 720 px')
    r1_shot = ROOT / f'docs/shots/issue-2533-codex/{name}_smoke.png'
    r1_proof = proof.verify(r1_shot)
    # Keep the unscaled r2 composite in scratch as this sheet's other source.
    own = proof.save_picture(right, rendered / 'r2_composite_source.png', STAGE, repo=ROOT)
    result = proof.save_picture(board, target, STAGE, sources=[own, r1_proof], repo=ROOT)
    result.update(bake_stage='bake', bake_mode=stage, pilot=name, revision='r2',
                  palette_sha256=source['palette_sha256'], hull=record['source'], atlas_files=packed,
                  comparison=dict(frame=index+1, camera_radius=170, width_px=game_px,
                                  fov=45, viewport_height=1080, offline=True))
    proof.sidecar(target).write_text(json.dumps(result, indent=2) + '\n', encoding='utf-8')
    proof.verify(target)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('render_dir', type=Path)
    args = parser.parse_args()
    start = time.monotonic()
    raw = args.render_dir
    src = json.loads((raw / 'bake.json').read_text(encoding='utf-8'))
    smoke = src['mode'] == 'cpu-smoke'
    if src['mode'] not in ('cpu-smoke', 'optix-full') or src['revision'] != 'r2' or src['records'].keys() != PILOTS.keys():
        raise ValueError('Expected the three r2 pilots and a known bake mode')
    tree = 'smoke_r2' if smoke else 'full_r2'
    # Validate under this run's fresh scratch folder. Never overwrite the
    # project or mark an incomplete pack ready.
    work = raw / 'pack_building'
    work.mkdir()
    atlas_dir = work / tree
    atlas_dir.mkdir()
    shots = work / 'review'
    shots.mkdir()
    manifest = dict(revision='r2', mode=src['mode'], source=src, atlases={},
                    layout='4x4 RGBA color, flow RG forward and BA backward, thickness R depth G key B/A coverage',
                    axes='+U along the metal tear or impact normal, +V down. GLBs: Y up, local to each pivot.')
    for name, (_, expected) in PILOTS.items():
        record = src['records'][name]
        tile = 256 if smoke else record['pixels'] // 4
        if set(record['layers']) != expected or tile != record['render_tile']:
            raise ValueError(f'Unexpected layer set or cell size on {name}')
        if bool(record['simulation']['solver']) != ('smoke' in expected):
            raise ValueError(f'Wrong simulation for {name}')
        if bool(record['pieces']) != name.endswith('_death'):
            raise ValueError(f'Wrong fracture output for {name}')
        layer_manifest = {}
        frames = {}
        folder = atlas_dir / name
        for layer in record['layers']:
            atlases, meta = pack_death.make_atlases(raw / name / layer, blur_px=0, levels=None, use_detail=True)
            resource_dir = f'res://fx/atlases/pilot/{tree}/{name}'
            paths = pack_death.write_atlases(atlases, folder, layer, resource_dir, import_color=True)
            peaks = verify_atlases(paths, 4*tile, layer)
            files = {kind: file_record(path, atlas_dir) for kind, path in paths.items()}
            size = sum(f['bytes'] for f in files.values())
            layer_manifest[layer] = dict(**meta, pixels=4*tile, files=files,
                                         max_alpha_per_frame=peaks, total_bytes=size,
                                         consumer=LAYERS[layer][1], use=LAYERS[layer][2])
            frames[layer] = atlases[0]
            print(f'PACKED {name}/{layer} {size:,} bytes', flush=True)
        pieces = []
        for piece in record['pieces']:
            source = raw / name / 'pieces' / piece['file']
            tris = verify_piece(source)
            dest = folder / 'pieces' / source.name
            dest.parent.mkdir(exist_ok=True)
            shutil.copyfile(source, dest)
            pieces.append(dict(**piece, asset=file_record(dest, atlas_dir), triangles=tris))
        manifest['atlases'][name] = dict(layers=layer_manifest, pieces=pieces)
        review(name, record, src, layer_manifest, frames, raw, shots / f'{name}_r2_{tree[:-3]}.png', smoke)
    (atlas_dir / 'bake_manifest.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    work.rename(raw / 'verified')
    print(f'Checked {sum(len(a["layers"]) for a in manifest["atlases"].values())} atlas sets, '
          f'{sum(len(a["pieces"]) for a in manifest["atlases"].values())} GLBs and 3 sheets in {time.monotonic()-start:.1f}s.',
          flush=True)


if __name__ == '__main__':
    main()
