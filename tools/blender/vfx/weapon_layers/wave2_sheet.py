"""Make the issue 2761 contact sheet from packed color atlases, never from draft geometry."""
import argparse
from pathlib import Path
import sys

from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / 'tools'))
from picture_provenance import save_picture


COLS = ('Ignition', 'Flight body', 'Body glints', 'Detached wake', 'Hull contact', 'Shield contact')
ROWS = (
    ('TORP', 'Sunward', (
        ('lw_muzzle_kick_torp', (1, 5), True), ('Reused casing mesh', (), True), ('None', (), True),
        ('lw_trail_exhaust_torp', (0, 7), False), ('lw_impact_threads_torp', (2, 8), True),
        ('lw_shield_arc_torp', (3, 8), True))),
    ('ROCKETS', 'Ashfall', (
        ('lw_muzzle_kick_rockets', (1, 4), True), ('Reused casing mesh', (), True), ('None', (), True),
        ('lw_trail_exhaust_rockets', (0, 7), False), ('lw_impact_threads_rockets', (2, 7), True),
        ('lw_shield_arc_torp', (3, 8), True))),
    ('STAR', 'Glasswrights', (
        ('lw_muzzle_release_star', (0, 5), False), ('lw_body_core_star', (0, 5), False),
        ('lw_body_glints_star', (0, 5), False), ('lw_trail_wake_star', (0, 7), False),
        ('lw_impact_fracture_star', (0, 6), False), ('lw_shield_arc_star', (2, 6), False))),
)


def atlas_cells(root, kind, frames):
    file = root / kind / (kind + '_color.png')
    with Image.open(file) as im:
        if im.size != (1024, 1024):
            raise ValueError(f'{kind} is not a Wave 1 format atlas')
        for i in frames:
            x, y = i % 4 * 256, i // 4 * 256
            yield im.crop((x, y, x + 256, y + 256)).convert('RGBA')


def make_sheet(root):
    sheet = Image.new('RGB', (1552, 692), '#141b25')
    draw = ImageDraw.Draw(sheet)
    title, header, small = (ImageFont.load_default(size=s) for s in (32, 19, 14))
    draw.text((24, 17), 'WAVE 2 / LAUNCHED ROUNDS', font=title, fill='#f8f3e9')
    draw.text((25, 60), 'ATLAS BAKED, NOT INSTALLED   /   UNTINTED COLOR CELLS   /   #2761',
              font=small, fill='#ebba7a')
    draw.text((895, 60), 'Amber = new atlas     Gray = reused art or casing     Forward = up',
              font=small, fill='#b7c3d0')
    x0, dx = 152, 229
    for c, label in enumerate(COLS):
        draw.text((x0 + c * dx, 93), label, font=header, fill='#e7ecf3')
    for row, (code, faction, cards) in enumerate(ROWS):
        y = 126 + row * 157
        draw.text((24, y + 12), code, font=header, fill='#f8f3e9')
        draw.text((24, y + 41), faction, font=small, fill='#a6b5c7')
        for c, (kind, frames, reused) in enumerate(cards):
            x = x0 + dx * c
            draw.rectangle((x, y, x + 219, y + 145), fill='#0d131d')
            label = kind[3:] if frames else kind
            draw.text((x + 7, y + 5), label, font=small, fill='#a6b5c7' if reused else '#ebba7a')
            if not frames:
                continue
            for j, (cell, i) in enumerate(zip(atlas_cells(root, kind, frames), frames)):
                bx = x + 6 + j * 106
                draw.rectangle((bx, y + 23, bx + 101, y + 124), fill='#17202d')
                cell = cell.resize((102, 102), Image.Resampling.LANCZOS)
                sheet.paste(cell, (bx, y + 23), cell)
                draw.text((bx + 4, y + 127), f'Cell {i + 1:02d}', font=small, fill='#a6b5c7')
    return sheet


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('out', type=Path)
    parser.add_argument('--atlases', type=Path, default=ROOT / 'godot/fx/atlases/weapons')
    args = parser.parse_args()
    save_picture(make_sheet(args.atlases), args.out, 'sheet built', repo=ROOT)


if __name__ == '__main__':
    main()
