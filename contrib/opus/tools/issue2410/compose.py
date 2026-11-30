"""Issue 2410: before and after pictures from quick_cams.py renders, one picture per camera, code name, revision and stage on
each (AGENTS.md: no taller than 720 px). camera 170 at true pixels (the middle 640 x 360 of the screen, never scaled);
camera 26 cropped to the ship at true pixels, then a 2x enlargement of its middle third.
usage: V/bin/python compose.py BEFORE_CAMS AFTER_CAMS OUT_DIR CODE NAME BEFORE_REV AFTER_REV"""
import os, sys
from pathlib import Path
sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parents[4] / 'tools'))
import numpy as np
from PIL import Image, ImageDraw, ImageFont
from picture_provenance import Review

B, A, OUT, CODE, NAME, RB, RA = sys.argv[1:8]
os.makedirs(OUT, exist_ok=True)
PIC = Review('paint proof')
BG = (14, 15, 18); FG = (225, 228, 232); DIM = (165, 170, 178)


def font(s):
    p = '/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'
    return ImageFont.truetype(p, s) if os.path.exists(p) else ImageFont.load_default()


def bbox(im, pad):
    a = np.asarray(im.convert('L')).astype(np.int32)      # Review.open gives the pixels under the stamp strip back
    ys, xs = np.where(a > 14)
    return max(0, xs.min() - pad), max(0, ys.min() - pad), min(im.width, xs.max() + pad), min(im.height, ys.max() + pad)


def _pad(im, w):
    c = Image.new('RGB', (w, im.height), BG); c.paste(im, ((w - im.width) // 2, 0)); return c


def sheet(tiles, title, sub, path, sources=()):
    # room under the tiles for the provenance strip (picture_provenance.py stamps the bottom left corner)
    W = max(900, max(max(t[0].width, 440) for t in tiles) * 2 + 18); H = 86 + max(t[0].height for t in tiles) + 130
    img = Image.new('RGB', (W, H), BG); d = ImageDraw.Draw(img)
    d.text((10, 8), title, fill=FG, font=font(19)); d.text((10, 36), sub, fill=DIM, font=font(13))
    x = 6
    tiles = [(im if im.width >= 440 else _pad(im, 440), lab) for im, lab in tiles]
    for im, lab in tiles:
        img.paste(im, (x, 86)); d.text((x + 4, 66), lab, fill=FG, font=font(14)); x += im.width + 6
    assert img.height <= 720, img.height
    PIC.save(img, path, sources=sources, quality=93); print('wrote', path, img.size)


b170 = PIC.open(os.path.join(B, 'cam170.png')).convert('RGB'); a170 = PIC.open(os.path.join(A, 'cam170.png')).convert('RGB')
bb = bbox(a170, 30); bb = (bb[0], bb[1], bb[2], bb[3])
stage = 'paint proof (cloud Cycles quick bake 1024, game key and fill light, no Godot V2 look)'
sheet([(b170.crop(bb), f'BEFORE  {RB}'), (a170.crop(bb), f'AFTER  {RA}')],
      f'{CODE} {NAME}: camera 170, true pixels', stage, os.path.join(OUT, f'{CODE}_2410_cam170.jpg'))
b26 = PIC.open(os.path.join(B, 'cam26.png')).convert('RGB'); a26 = PIC.open(os.path.join(A, 'cam26.png')).convert('RGB')
bb = bbox(a26, 16); src26 = PIC.take_sources()
sheet([(b26.crop(bb), f'BEFORE  {RB}'), (a26.crop(bb), f'AFTER  {RA}')],
      f'{CODE} {NAME}: camera 26, true pixels', stage, os.path.join(OUT, f'{CODE}_2410_cam26.jpg'), src26)
w = bb[2] - bb[0]; mid = (bb[0] + w // 3, bb[1], bb[0] + 2 * w // 3, bb[3])
z = lambda im: im.crop(mid).resize(((mid[2] - mid[0]) * 2, (mid[3] - mid[1]) * 2), Image.LANCZOS)   # noqa: E731
sheet([(z(b26), f'BEFORE  {RB}'), (z(a26), f'AFTER  {RA}')],
      f'{CODE} {NAME}: camera 26, middle third enlarged 2x', stage, os.path.join(OUT, f'{CODE}_2410_cam26_zoom.jpg'), src26)
if os.path.exists(os.path.join(A, 'close.png')):      # the cue check: a close look at the same pitch (not a game camera)
    bc = PIC.open(os.path.join(B, 'close.png')).convert('RGB'); ac = PIC.open(os.path.join(A, 'close.png')).convert('RGB')
    h = lambda im: im.resize((im.width // 2, im.height // 2), Image.LANCZOS)   # noqa: E731
    sheet([(h(bc), f'BEFORE  {RB}'), (h(ac), f'AFTER  {RA}')],
          f'{CODE} {NAME}: close look at the scale cues (cue check, not a game camera)', stage,
          os.path.join(OUT, f'{CODE}_2410_close.jpg'))
