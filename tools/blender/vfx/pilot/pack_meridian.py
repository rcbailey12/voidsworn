"""Issue 3139 run 5: pack, check and install the Meridian death set (meridian_recipe.py, bake_pilots.py --only
meridian_death) in the shared pilot atlas format (4x4, color/flow/thickness, lossless imports; pack_pilots.verify_atlases).
The other pilots are untouched: publish_pilots.py stays the r2 set's publisher, and this adds or replaces only the
`meridian_death` event in registry.json.

  pack    <bake folder> <out folder>   (PC, after the Blender bake): checks every layer, writes
          <out>/layer_pilots/lw_<layer>_meridian_death/*.png(+.import), <out>/meridian_event.json and a review sheet
  install <out folder> [repo root] [--proof]  (cloud or PC; a full PC bake only, unless --proof): copies the checked folders into godot/fx/atlases/layer_pilots and
          merges the event into registry.json, after re-checking each file's sha256 against the event receipt
"""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import sys

from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent)]
import pack_death
from pack_pilots import ROOT, verify_atlases

NAME = 'meridian_death'
LAYERS = ('flash', 'arc', 'pop', 'sparks', 'smoke')
FLOW_LAYERS = ('smoke',)   # Issue 3139 run 6: Horn-Schunck optical flow on continuous smoke only; sparse electrical layers play frame to frame
URI = 'res://fx/atlases/layer_pilots/'
BG = (11, 17, 30)


def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def pack(bake, out):
    src = json.loads((bake / 'bake.json').read_text(encoding='utf-8'))
    record = src['records'][NAME]
    full = src['mode'] == 'optix-full'
    # A full PC bake must carry all five layers. A cloud proof (pip bpy has no Mantaflow) may leave out the smoke:
    # meridian.gd then draws no gas card, because pilot.draw finds no binding for it.
    need = set(LAYERS) if full else set(LAYERS) - {'smoke'}
    if not need <= set(record['layers']) <= set(LAYERS):
        raise ValueError(f'Expected the Meridian layers {sorted(need)}, got {record["layers"]}')
    layers = [layer for layer in LAYERS if layer in record['layers']]
    pixels = 4 * record['render_tile']
    if full and pixels != record['pixels']:
        raise ValueError(f'A full bake must be {record["pixels"]} px, got {pixels}')
    out.mkdir(parents=True, exist_ok=False)
    event = dict(faction=record['faction'], death_style='arc', hull=record['hull'], origin_uv=record['origin_uv'],
                 seconds=record['seconds'], mode=src['mode'], card_width=4.0, arc_ends_uv=record['arc_ends_uv'],
                 maps={})
    cells = {}
    for layer in layers:
        kind = f'lw_{layer}_{NAME}'
        use_flow = layer in FLOW_LAYERS
        atlases, meta = pack_death.make_atlases(bake / NAME / layer, blur_px=0, levels=None, use_detail=True,
                                                compute_flow=use_flow)
        folder = out / 'layer_pilots' / kind
        paths = pack_death.write_atlases(atlases, folder, kind, URI + kind, import_color=True)
        peaks = verify_atlases(paths, pixels, layer, require_flow=use_flow)
        event['maps'][layer] = dict(kind=kind, pixels=pixels, origin_uv=record['origins'][layer],
                                    life=record['life'][layer], flow=use_flow, max_alpha_per_frame=peaks,
                                    files={ch: dict(name=p.name, sha256=sha(p), bytes=p.stat().st_size)
                                           for ch, p in paths.items()})
        cells[layer] = atlases[0]
        print(f'PACKED {kind} (flow={use_flow}) {sum(p.stat().st_size for p in paths.values()):,} bytes', flush=True)
    (out / 'meridian_event.json').write_text(json.dumps(event, indent=2) + '\n', encoding='utf-8')
    sheet(cells, pixels, src['mode'], out / 'meridian_death_review.png')


def sheet(cells, pixels, mode, target):
    """One row per layer, cells 1 2 3 4 6 8 10 13 16 at 72 px on the dark matte, under 720 px tall."""
    pick = (0, 1, 2, 3, 5, 7, 9, 12, 15)
    size, left, top = 74, 130, 50
    board = Image.new('RGB', (left + size * len(pick) + 10, top + size * len(cells) + 10), BG)
    draw = ImageDraw.Draw(board)
    font = ImageFont.load_default(size=13)
    draw.text((10, 10), f'MERIDIAN DEATH  /  issue 3139 run 6  /  {mode}  /  {pixels} px sheets  /  bake, not in game',
              fill=(240, 236, 220), font=font)
    n = pixels // 4
    for r, layer in enumerate(cells):
        y = top + r * size
        draw.text((10, y + 28), layer.upper(), fill=(200, 212, 230), font=font)
        for c, i in enumerate(pick):
            cell = cells[layer].crop((i % 4 * n, i // 4 * n, i % 4 * n + n, i // 4 * n + n)).resize((size - 2, size - 2))
            matte = Image.new('RGBA', cell.size, (*BG, 255))
            matte.alpha_composite(cell)
            board.paste(matte.convert('RGB'), (left + c * size, y))
    board.save(target)


FULL_PIXELS = 1536   # the approved size of every layer of a full PC bake (Board, issue 3139 run 5)


def install(out, root, proof=False):
    event = json.loads((out / 'meridian_event.json').read_text(encoding='utf-8'))
    dest = root / 'godot/fx/atlases/layer_pilots'
    layers = list(event['maps'])
    # Artoo on PR 3204: a cloud proof must never pass as the final set. Without --proof, only a full PC bake with all
    # five layers at the approved size installs; checked before anything is written.
    if not proof:
        sizes = {layer: event['maps'][layer].get('pixels') for layer in layers}
        if event.get('mode') != 'optix-full' or set(layers) != set(LAYERS) or \
                any(px != FULL_PIXELS for px in sizes.values()):
            raise ValueError(f'Refused: not a full bake (mode {event.get("mode")}, layers {sizes}); '
                             f'a cloud proof installs only with --proof')
    for layer in layers:
        row = event['maps'][layer]
        folder = out / 'layer_pilots' / row['kind']
        for ch, f in row['files'].items():
            path = folder / f['name']
            if sha(path) != f['sha256'] or path.stat().st_size != f['bytes']:
                raise ValueError(f'Receipt mismatch on {path}')
            if not path.with_suffix('.png.import').exists():
                raise ValueError(f'Missing import settings for {path}')
    for layer in layers:
        kind = event['maps'][layer]['kind']
        shutil.copytree(out / 'layer_pilots' / kind, dest / kind, dirs_exist_ok=True)
        # Keep the verified sha256 receipt in registry.json so DEATH3139R6's registry gate can check every sheet.
        for f in event['maps'][layer]['files'].values():
            f.pop('bytes', None)
        event['maps'][layer].setdefault('flow', layer in FLOW_LAYERS)
        event['maps'][layer].pop('max_alpha_per_frame', None)
    reg_path = dest / 'registry.json'
    registry = json.loads(reg_path.read_text(encoding='utf-8'))
    registry['events'][NAME] = event
    reg_path.write_text(json.dumps(registry, indent=2) + '\n', encoding='utf-8')
    print(f'INSTALLED {NAME}: {len(layers)} layers into {dest}', flush=True)


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest='cmd', required=True)
    a = sub.add_parser('pack')
    a.add_argument('bake', type=Path)
    a.add_argument('out', type=Path)
    b = sub.add_parser('install')
    b.add_argument('out', type=Path)
    b.add_argument('root', type=Path, nargs='?', default=ROOT)
    b.add_argument('--proof', action='store_true', help='allow a cloud proof (fewer layers, smaller, not optix-full)')
    args = p.parse_args()
    if args.cmd == 'pack':
        pack(args.bake.resolve(), args.out.resolve())
    else:
        install(args.out.resolve(), args.root.resolve(), args.proof)
