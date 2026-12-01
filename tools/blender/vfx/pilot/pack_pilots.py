"""Pack the three rendered recipes using the shared death-atlas encoder."""
import argparse
import hashlib
import json
from pathlib import Path
import sys
import time

import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[3]
sys.path[:0] = [str(HERE.parent), str(ROOT / 'tools')]
import pack_death
import picture_provenance as proof

CODES = {
    'sunward_death': ('SUNWARD DEATH', 1536),
    'glasswright_death': ('GLASSWRIGHT DEATH', 1536),
    'sunward_heavy_hit': ('SUNWARD HEAVY HIT', 1024),
}


def verify_atlases(paths, pixels):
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
    if not all(np.any(np.abs(motion[:, :, i].astype(np.int16)[alpha > 24] - 127) > 3) for i in range(4)):
        raise ValueError('Missing measured bidirectional displacement on visible parts')
    if np.max(np.abs(alpha - thick[:, :, 2])) > 1 or not np.array_equal(thick[:, :, 2], thick[:, :, 3]):
        raise ValueError('Thickness coverage did not come from the rendered alpha')
    for i in range(16):
        x, y = i % 4 * cell, i // 4 * cell
        a = alpha[y:y+cell, x:x+cell]
        if np.max(a) < 16:
            raise ValueError(f'Missing or effectively blank cell {i:02d}')
        border = np.concatenate([a[0], a[-1], a[:, 0], a[:, -1]])
        if np.max(border) > 8:
            raise ValueError(f'Artwork reaches a cell edge at {i:02d}')


def font(pixels):
    return ImageFont.load_default(size=pixels)


def review_sheet(atlas, folder, name, label, info, smoke, files, source):
    target = folder / f'{name}_{"smoke" if smoke else "bake"}.png'
    cell = atlas.width // 4
    board = Image.new('RGB', (668, 712), '#090d16')
    draw = ImageDraw.Draw(board)
    draw.text((17, 9), label, fill='#f1f4fc', font=font(25))
    stage = 'smoke bake, not final' if smoke else 'full OptiX bake'
    draw.text((18, 41), f'Stage bake  |  {stage}  |  {atlas.width} px atlas  |  {info["render_tile"]} px rendered cells',
              fill='#aebdd5', font=font(15))
    draw.line((17, 65, 651, 65), fill='#37435a')
    for i in range(16):
        sx, sy = i % 4 * cell, i // 4 * cell
        frame = atlas.crop((sx, sy, sx+cell, sy+cell))
        frame.thumbnail((133, 133), Image.Resampling.LANCZOS)
        x, y = 20 + (i % 4) * 160, 71 + (i // 4) * 144
        draw.rounded_rectangle((x, y, x+147, y+139), radius=5, fill='#111725', outline='#2a364c')
        board.paste(frame, (x+7, y+2), frame)
        draw.text((x+6, y+119), f'{i+1:02d}  /  {info["seconds"] * i/15:.2f}s', fill='#9eacc3', font=font(12))
    # The repo registers offline bake evidence as paint proof. The sheet carries the explicit bake stage.
    record = proof.save_picture(board, target, 'paint proof', repo=ROOT)
    record.update(bake_stage='bake', bake_mode=stage, pilot=name,
                  palette_sha256=source['palette_sha256'], atlas_files=files)
    proof.sidecar(target).write_text(json.dumps(record, indent=2) + '\n', encoding='utf-8')
    proof.verify(target)
    return target


def main():
    p = argparse.ArgumentParser()
    p.add_argument('render_dir', type=Path)
    p.add_argument('atlas_dir', type=Path)
    p.add_argument('shots_dir', type=Path)
    a = p.parse_args()
    start = time.monotonic()
    src = json.loads((a.render_dir / 'bake.json').read_text(encoding='utf-8'))
    smoke = src['mode'] == 'cpu-smoke'
    if src['mode'] not in ('cpu-smoke', 'optix-full') or src['records'].keys() != CODES.keys():
        raise ValueError('Expected exactly the three pilot recipes and a known bake mode')
    a.atlas_dir.mkdir(parents=True, exist_ok=True)
    manifest = dict(mode=src['mode'], source=src, atlases={},
                    axes='Sheet +U follows the tear or impact normal. +V is down.',
                    layout='RGBA color, motion RG forward and BA backward, thickness R depth G key B/A coverage')
    for name, (label, pixels) in CODES.items():
        record = src['records'][name]
        atlases, meta = pack_death.make_atlases(a.render_dir / name, blur_px=0, levels=None,
                                               cell_size=pixels // 4, use_detail=True)
        if record['pixels'] != pixels or meta['tile'] != (256 if smoke else pixels // 4):
            raise ValueError(f'Wrong source frame size for {name}')
        paths = pack_death.write_atlases(atlases, a.atlas_dir, name, 'res://fx/atlases/pilot', import_color=True)
        verify_atlases(paths, pixels)
        files = {suffix: dict(name=path.name, bytes=path.stat().st_size,
                              sha256=hashlib.sha256(path.read_bytes()).hexdigest()) for suffix, path in paths.items()}
        shot = review_sheet(atlases[0], a.shots_dir, name, label, record, smoke, files, src)
        manifest['atlases'][name] = dict(**meta, pixels=pixels, packed_cell=pixels//4,
                                         files=files, total_bytes=sum(f['bytes'] for f in files.values()))
        print(name, pixels, manifest['atlases'][name]['total_bytes'], shot, flush=True)
    (a.atlas_dir / 'bake_manifest.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')
    print(f'Checked 3 atlas sets, 48 RGBA cells, 9 PNGs and 3 provenance sidecars in {time.monotonic()-start:.1f} s')


if __name__ == '__main__':
    main()

