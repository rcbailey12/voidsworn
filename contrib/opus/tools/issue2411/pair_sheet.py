# Issue 2411: a before | after | difference strip for one camera still pair (cam_shots.py output), labelled with the code name,
# the camera and the stage. The difference panel is the per-pixel change times 4 (black: no change).
# usage: python3 pair_sheet.py BEFORE.png AFTER.png OUT.jpg "C14s_23 camera 26" "stage: cloud bake 1024, diet off vs on" [scale]
import sys
from PIL import Image, ImageChops, ImageDraw
a, b, out, title, stage = sys.argv[1:6]; k = int(sys.argv[6]) if len(sys.argv) > 6 else 1
A = Image.open(a).convert('RGB'); B = Image.open(b).convert('RGB')
D = ImageChops.difference(A, B).point(lambda v: min(255, v * 4))
if k > 1:
    A, B, D = (x.resize((x.width * k, x.height * k), Image.NEAREST) for x in (A, B, D))
w, h = A.size; top = 44
S = Image.new('RGB', (w * 3 + 16, h + top), (18, 18, 20)); d = ImageDraw.Draw(S)
for i, (im, lab) in enumerate(((A, 'before (no diet)'), (B, 'after (shared diet)'), (D, 'difference x4'))):
    S.paste(im, (i * (w + 8), top)); d.text((i * (w + 8) + 6, top + 4), lab, fill=(235, 235, 235))
d.text((6, 6), title, fill=(255, 210, 120)); d.text((6, 24), stage, fill=(200, 200, 200))
if S.height > 720:
    S = S.resize((int(S.width * 720 / S.height), 720), Image.LANCZOS)
S.save(out, quality=90)
import numpy as np
print('changed pixels (any channel > 8):', int((np.asarray(ImageChops.difference(Image.open(a).convert('RGB'), Image.open(b).convert('RGB'))).max(2) > 8).sum()))
