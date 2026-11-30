"""Issue 2418: the delivery pictures. Baseline (the single-agent 2410 stack) beside the scale-split result, one picture per item,
code name, revision and stage on each, no taller than 720 px (AGENTS.md). Inputs are cams.py folders whose pngs were stamped
(picture_provenance.stamp_file, stage paint proof) right after the render.
usage: V/bin/python compose.py BASE_CAMS SPLIT_CAMS OUT_DIR BASE_REV SPLIT_REV"""
import os, sys
from pathlib import Path
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[5] / 'tools'))
import numpy as np
from PIL import Image, ImageDraw, ImageFont
from picture_provenance import Review

B, A, OUT, RB, RA = sys.argv[1:6]
os.makedirs(OUT, exist_ok=True)
PIC = Review('paint proof')
BG = (14, 15, 18); FG = (225, 228, 232); DIM = (165, 170, 178)
STAGE = 'paint proof (cloud Cycles bake 2048, game key and fill light, no Godot V2 look; not installed in game)'


def font(s):
    p = '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'
    return ImageFont.truetype(p, s) if os.path.exists(p) else ImageFont.load_default()


def bbox(im, pad):
    a = np.asarray(im.convert('L')).astype(np.int32); ys, xs = np.where(a > 14)
    return max(0, xs.min() - pad), max(0, ys.min() - pad), min(im.width, xs.max() + pad), min(im.height, ys.max() + pad)


def sheet(tiles, title, path, stack=False):
    """tiles: [(image, label)], side by side, or one above the other when stack"""
    if stack:
        W = max(900, max(t.width for t, _ in tiles) + 12); H = 66 + sum(t.height + 26 for t, _ in tiles) + 130
    else:
        W = max(900, sum(t.width + 6 for t, _ in tiles) + 6); H = 86 + max(t.height for t, _ in tiles) + 130
    img = Image.new('RGB', (W, H), BG); d = ImageDraw.Draw(img)
    d.text((10, 8), title, fill=FG, font=font(19)); d.text((10, 36), STAGE, fill=DIM, font=font(13))
    x, y = 6, 66
    for im, lab in tiles:
        if stack:
            d.text((10, y), lab, fill=FG, font=font(14)); img.paste(im, (6, y + 22)); y += im.height + 26
        else:
            d.text((x + 4, 66), lab, fill=FG, font=font(14)); img.paste(im, (x, 86)); x += im.width + 6
    assert img.height <= 720, (path, img.height)
    PIC.save(img, path, quality=93); print('wrote', path, img.size)


def pair(name):
    return PIC.open(os.path.join(B, name + '.png')).convert('RGB'), PIC.open(os.path.join(A, name + '.png')).convert('RGB')


LB, LA = f'BEFORE  single agent, {RB}', f'AFTER  scale split, {RA}'
b, a = pair('cam170'); bb = bbox(b, 24); ba = bbox(a, 24); bb = (min(bb[0], ba[0]), min(bb[1], ba[1]), max(bb[2], ba[2]), max(bb[3], ba[3]))
z = lambda im: im.crop(bb).resize(((bb[2] - bb[0]) * 2, (bb[3] - bb[1]) * 2), Image.NEAREST)   # noqa: E731
sheet([(z(b), LB), (z(a), LA)], 'V16_37 Vigil: camera 170 (battle camera), ship crop enlarged 2x, pixels kept square', os.path.join(OUT, 'V16_37_2418_cam170.jpg'))
b, a = pair('cam26'); bb = bbox(b, 12); ba = bbox(a, 12); bb = (min(bb[0], ba[0]), min(bb[1], ba[1]), max(bb[2], ba[2]), max(bb[3], ba[3]))
sheet([(b.crop(bb), LB), (a.crop(bb), LA)], 'V16_37 Vigil: camera 26 (closest game camera), true pixels', os.path.join(OUT, 'V16_37_2418_cam26.jpg'), stack=True)
CLOSE = [('guns', 'gun_casemate', 'guns: casemate battery'), ('guns', 'gun_lance', 'guns: prow lance'),
         ('engines', 'eng_bells', 'engines: main bells'), ('engines', 'eng_spires', 'engines: radiator spires'),
         ('windows', 'win_gallery', 'windows: gallery slit'), ('windows', 'win_bridge', 'windows: bridge slits'),
         ('seams', 'seam_hatch', 'seams and bolts: hoist head and hatch'), ('seams', 'seam_flank', 'seams and bolts: flank plates'),
         ('markings', 'mark_number', 'markings: hull number side'), ('markings', 'mark_spine', 'markings: deck from above')]
for fam, v, title in CLOSE:
    b, a = pair(v); h = lambda im: im.resize((im.width // 2, im.height // 2), Image.LANCZOS)   # noqa: E731
    sheet([(h(b), LB), (h(a), LA)], f'V16_37 Vigil close-up, {title} ({v}, a part check nearer than camera 26)',
          os.path.join(OUT, f'V16_37_2418_{v}.jpg'))
