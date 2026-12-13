# Issue 3807: before/after sheet for the H9E bow trench from bow_shot.gd stills (transparent background).
# usage: python sheet.py SHOTS_DIR OUT_DIR LABEL [RUN]   (RUN 2 adds the canyon crops and the top view beside IM5)
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

src, out, label = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
RUN = int(sys.argv[4]) if len(sys.argv) > 4 else 1
TAG = f'3807r{RUN}'
out.mkdir(parents=True, exist_ok=True)
BG = (10, 12, 18, 255)
try:
    FONT = ImageFont.truetype('/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf', 26)
except OSError:
    FONT = ImageFont.load_default()


def load(name):
    im = Image.open(src / f'{name}.png').convert('RGBA')
    bg = Image.new('RGBA', im.size, BG)
    bg.alpha_composite(im)
    return bg.convert('RGB'), im.getchannel('A')


def crop_box(alpha, w, h, anchor='centre'):
    x0, y0, x1, y1 = alpha.point(lambda a: 255 if a > 8 else 0).getbbox()
    cy = (y0 + y1) // 2 if anchor == 'centre' else int(y0 + 0.62 * (y1 - y0))
    cx = (x0 + x1) // 2 if anchor == 'centre' else x1 - int(w * 0.36)
    left = max(0, min(alpha.width - w, cx - w // 2))
    top = max(0, min(alpha.height - h, cy - h // 2))
    return left, top, left + w, top + h


def tag(im, text):
    d = ImageDraw.Draw(im)
    d.rectangle((0, 0, d.textlength(text, font=FONT) + 24, 40), fill=(0, 0, 0))
    d.text((12, 6), text, fill=(235, 235, 235), font=FONT)
    return im


def row(items, w, h, anchor, scale=1.0):
    tiles = []
    for name, text in items:
        im, a = load(name)
        cw, ch = int(w / scale), int(h / scale)
        tile = im.crop(crop_box(a, cw, ch, anchor))
        if scale != 1.0:
            tile = tile.resize((w, h), Image.LANCZOS)
        tiles.append(tag(tile, text))
    sheet = Image.new('RGB', (w * len(tiles), h), BG[:3])
    for i, t in enumerate(tiles):
        sheet.paste(t, (i * w, 0))
    return sheet, tiles


rows = {
    'cam26': row([('before_c26', f'BEFORE main 68d69b38 | cam 26'), ('after_c26', f'AFTER {label} | cam 26')], 1280, 720, 'centre'),
    # The 170 camera shows the ship tiny; crop 1:1 round it, then 4x so the bow can be read on a phone.
    'cam170': row([('before_c170', 'BEFORE | cam 170 (4x crop)'), ('after_c170', f'AFTER {label} | cam 170 (4x crop)')], 1280, 720, 'centre', 4.0),
    'bow': row([('before_bow', 'H9E BEFORE (main)'), ('after_bow', f'H9E AFTER r{RUN}'),
                ('H8_bow', 'H8_23 Cordon (main)'), ('H10_bow', 'H10_23 Dominion (main)')], 960, 720, 'bow'),
}
if RUN >= 2:
    rows['canyon'] = row([('before_canyon', 'H9E BEFORE (main): raised jacket'), ('after_canyon', f'H9E AFTER r{RUN}: canyon')], 1280, 720, 'centre')
    rows['top'] = row([('before_top', 'H9E BEFORE (main) | top'), ('after_top', f'H9E AFTER r{RUN} | top'),
                       ('IM5_top', 'H4_11 Iron Mandate IM5 (main) | top')], 1280, 720, 'centre')
for key, (sheet, tiles) in rows.items():
    sheet.save(out / f'{TAG}_H9E_{key}_sheet.jpg', quality=92)
full = ['before_bow', 'after_bow', 'H8_bow', 'H10_bow'] + (['before_canyon', 'after_canyon', 'after_top', 'IM5_top'] if RUN >= 2 else [])
for name in full:
    load(name)[0].save(out / f'{TAG}_{name}_full.jpg', quality=94)
print('wrote', sorted(p.name for p in out.iterdir()))
