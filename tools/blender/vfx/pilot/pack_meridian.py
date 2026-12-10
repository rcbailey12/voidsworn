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


def parse_layers(raw):
    if not raw:
        return None
    picks = [item.strip() for item in raw.split(',') if item.strip()]
    bad = [item for item in picks if item not in LAYERS]
    if not picks or bad:
        raise ValueError(f'Unknown Meridian layer(s) {bad}; expected a subset of {list(LAYERS)}')
    return [layer for layer in LAYERS if layer in set(picks)]


def pack(bake, out, layers_arg=None):
    src = json.loads((bake / 'bake.json').read_text(encoding='utf-8'))
    record = src['records'][NAME]
    full = src['mode'] == 'optix-full'
    requested = parse_layers(layers_arg)
    if requested is not None:
        missing = [layer for layer in requested if layer not in record['layers']]
        if missing:
            raise ValueError(f'Requested Meridian layers {missing} not present in bake ({record["layers"]})')
        layers = requested
    else:
        # A full PC bake must carry all five layers unless --layers explicitly asks for a subset.
        # A cloud proof (pip bpy has no Mantaflow) may leave out the smoke.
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
    if set(layers) != set(LAYERS):
        event['partial_layers'] = list(layers)
    cells = {}
    for layer in layers:
        kind = f'lw_{layer}_{NAME}'
        use_flow = layer in FLOW_LAYERS
        atlases, meta = pack_death.make_atlases(bake / NAME / layer, blur_px=0, levels=None, use_detail=True,
                                                compute_flow=use_flow)
        folder = out / 'layer_pilots' / kind
        paths = pack_death.write_atlases(atlases, folder, kind, URI + kind, import_color=True)
        peaks = verify_atlases(paths, pixels, layer, require_flow=use_flow)
        layer_meta = dict(kind=kind, pixels=pixels, origin_uv=record['origins'][layer],
                          life=record['life'][layer], flow=use_flow, max_alpha_per_frame=peaks,
                          files={ch: dict(name=p.name, sha256=sha(p), bytes=p.stat().st_size)
                                 for ch, p in paths.items()})
        variants = record.get('variants', {}).get(layer)
        if variants and int(variants) > 1:
            layer_meta['variants'] = int(variants)
        event['maps'][layer] = layer_meta
        cells[layer] = atlases[0]
        print(f'PACKED {kind} (flow={use_flow}) {sum(p.stat().st_size for p in paths.values()):,} bytes', flush=True)
    (out / 'meridian_event.json').write_text(json.dumps(event, indent=2) + '\n', encoding='utf-8')
    sheet(cells, pixels, src['mode'], out / 'meridian_death_review.png',
          variants_by_layer={k: v.get('variants', 1) for k, v in event['maps'].items()})


def sheet(cells, pixels, mode, target, variants_by_layer=None):
    """Review strip on the dark matte, under 720 px tall. Single-layer 4-variant arc rebakes show 4 rows x 4 phases
    (136 px cells, 676 px tall); other single-layer rebakes show 2x8 at 128 px; multi-layer packs show one row per
    layer across 9 key frames."""
    n = pixels // 4
    stage = 'optix-full bake, not in game' if mode == 'optix-full' else 'proof, not final'
    variants_by_layer = variants_by_layer or {}
    if len(cells) == 1:
        layer = next(iter(cells))
        n_var = int(variants_by_layer.get(layer, 1))
        font = ImageFont.load_default(size=13)
        sub_font = ImageFont.load_default(size=11)
        if n_var == 4:
            cell_px, pad, left, top = 136, 12, 92, 52
            cols, rows = 4, 4
            row_names = ('V0 SWEPT', 'V1 ARCH', 'V2 TWIN', 'V3 WHIP')
            phase_names = ('leader', 'peak', 'crackle', 'cool')
            w = left + cols * (cell_px + 8) + pad
            h = top + rows * (cell_px + 20) + pad
            board = Image.new('RGB', (w, h), BG)
            draw = ImageDraw.Draw(board)
            draw.text((pad, 12), f'MERIDIAN {layer.upper()} (4x4 variants)  /  issue 3139 run 8  /  {mode}  /  {pixels} px  /  {stage}',
                      fill=(240, 236, 220), font=font)
            for i in range(16):
                r, c = divmod(i, cols)
                x = left + c * (cell_px + 8)
                y = top + r * (cell_px + 20)
                if c == 0:
                    draw.text((pad, y + cell_px // 2 - 6), row_names[r], fill=(200, 214, 232), font=sub_font)
                cell = cells[layer].crop((i % 4 * n, i // 4 * n, i % 4 * n + n, i // 4 * n + n)).resize((cell_px, cell_px))
                matte = Image.new('RGBA', cell.size, (*BG, 255))
                matte.alpha_composite(cell)
                board.paste(matte.convert('RGB'), (x, y))
                draw.text((x + 4, y + cell_px + 3), f'f{i:02d} {phase_names[c]}', fill=(190, 206, 228), font=sub_font)
            board.save(target)
            return
        cell_px, pad, top = 128, 12, 52
        cols, rows = 8, 2
        board = Image.new('RGB', (pad * 2 + cols * (cell_px + 6), top + rows * (cell_px + 22) + pad), BG)
        draw = ImageDraw.Draw(board)
        draw.text((pad, 12), f'MERIDIAN {layer.upper()}  /  issue 3139 run 8  /  {mode}  /  {pixels} px  /  {stage}',
                  fill=(240, 236, 220), font=font)
        for i in range(16):
            r, c = divmod(i, cols)
            x = pad + c * (cell_px + 6)
            y = top + r * (cell_px + 22)
            cell = cells[layer].crop((i % 4 * n, i // 4 * n, i % 4 * n + n, i // 4 * n + n)).resize((cell_px, cell_px))
            matte = Image.new('RGBA', cell.size, (*BG, 255))
            matte.alpha_composite(cell)
            board.paste(matte.convert('RGB'), (x, y))
            draw.text((x + 4, y + cell_px + 3), f'f{i:02d}', fill=(190, 206, 228), font=sub_font)
        board.save(target)
        return
    pick = (0, 1, 2, 3, 5, 7, 9, 12, 15)
    size, left, top = 74, 130, 50
    board = Image.new('RGB', (left + size * len(pick) + 10, top + size * len(cells) + 10), BG)
    draw = ImageDraw.Draw(board)
    font = ImageFont.load_default(size=13)
    draw.text((10, 10), f'MERIDIAN DEATH  /  issue 3139 run 8  /  {mode}  /  {pixels} px sheets  /  {stage}',
              fill=(240, 236, 220), font=font)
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


def install(out, root, proof=False, layers_arg=None):
    event = json.loads((out / 'meridian_event.json').read_text(encoding='utf-8'))
    dest = root / 'godot/fx/atlases/layer_pilots'
    requested = parse_layers(layers_arg)
    if requested is not None:
        missing = [layer for layer in requested if layer not in event['maps']]
        if missing:
            raise ValueError(f'Requested layers {missing} not in {out / "meridian_event.json"}')
        layers = requested
    else:
        layers = list(event['maps'])
    is_partial = set(layers) != set(LAYERS)
    if is_partial and requested is None and not event.get('partial_layers'):
        if not proof:
            raise ValueError(f'Refused: incomplete layer set {layers} without --layers or partial_layers receipt')
    # Artoo on PR 3204: a cloud proof must never pass as the final set. Without --proof, only optix-full 1536 px
    # sheets install (all five for a full install, or a verified partial subset merged into an existing optix-full set).
    if not proof:
        sizes = {layer: event['maps'][layer].get('pixels') for layer in layers}
        if event.get('mode') != 'optix-full' or any(px != FULL_PIXELS for px in sizes.values()):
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
    reg_path = dest / 'registry.json'
    registry = json.loads(reg_path.read_text(encoding='utf-8'))
    if is_partial:
        existing = registry['events'].get(NAME)
        if not isinstance(existing, dict) or (not proof and existing.get('mode') != 'optix-full') or \
                set(existing.get('maps', {})) != set(LAYERS):
            raise ValueError(f'Refused partial install of {layers}: existing {NAME} in registry must already be '
                             f'optix-full with all five layers')
        # Verify untouched layers on disk still match their existing registry sha256s before writing anything.
        for keep in LAYERS:
            if keep in layers:
                continue
            row = existing['maps'][keep]
            for ch, f in row.get('files', {}).items():
                p = dest / row['kind'] / f['name']
                if not p.exists() or sha(p) != f['sha256']:
                    raise ValueError(f'Untouched layer {keep}/{ch} failed existing sha256 check on {p}')
    for layer in layers:
        kind = event['maps'][layer]['kind']
        shutil.copytree(out / 'layer_pilots' / kind, dest / kind, dirs_exist_ok=True)
        # Keep the verified sha256 receipt in registry.json so DEATH3139's registry gate can check every sheet.
        for f in event['maps'][layer]['files'].values():
            f.pop('bytes', None)
        event['maps'][layer].setdefault('flow', layer in FLOW_LAYERS)
        event['maps'][layer].pop('max_alpha_per_frame', None)
    if is_partial:
        merged = dict(registry['events'][NAME])
        merged_maps = dict(merged['maps'])
        for layer in layers:
            merged_maps[layer] = event['maps'][layer]
        merged['maps'] = merged_maps
        merged.pop('partial_layers', None)
        registry['events'][NAME] = merged
    else:
        event.pop('partial_layers', None)
        registry['events'][NAME] = event
    reg_path.write_text(json.dumps(registry, indent=2) + '\n', encoding='utf-8')
    tag = f'partial ({", ".join(layers)})' if is_partial else f'{len(layers)} layers'
    print(f'INSTALLED {NAME}: {tag} into {dest}', flush=True)


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest='cmd', required=True)
    a = sub.add_parser('pack')
    a.add_argument('bake', type=Path)
    a.add_argument('out', type=Path)
    a.add_argument('--layers', default='', help='comma-separated Meridian layer subset (e.g. arc)')
    b = sub.add_parser('install')
    b.add_argument('out', type=Path)
    b.add_argument('root', type=Path, nargs='?', default=ROOT)
    b.add_argument('--proof', action='store_true', help='allow a cloud proof (fewer layers, smaller, not optix-full)')
    b.add_argument('--layers', default='', help='comma-separated Meridian layer subset to merge into existing optix-full set')
    args = p.parse_args()
    if args.cmd == 'pack':
        pack(args.bake.resolve(), args.out.resolve(), args.layers or None)
    else:
        install(args.out.resolve(), args.root.resolve(), args.proof, args.layers or None)
