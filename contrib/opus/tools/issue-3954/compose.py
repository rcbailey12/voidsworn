# Issue 3954: a labelled BEFORE | AFTER sheet from two renders of the same view, at most 720 px tall (R556), the ship's code
# name on it. With --native the two renders are pasted at their own pixel size (1:1 crops, no scaling), up to 720 tall.
# usage: python compose.py BEFORE.png AFTER.png OUT.jpg "CODE: view" ["note"] [--native]
import sys
from PIL import Image, ImageDraw, ImageFont

args = [x for x in sys.argv[1:] if x != '--native']
native = '--native' in sys.argv
b, a, out, title = args[:4]
note = args[4] if len(args) > 4 else ''
B, A = Image.open(b).convert('RGB'), Image.open(a).convert('RGB')
band = 64 + (26 if note else 0)
if native:
    H = min(720, band + max(B.height, A.height))
    ih = H - band
    B = B.crop((0, 0, B.width, min(B.height, ih))); A = A.crop((0, 0, A.width, min(A.height, ih)))
else:
    H = 720; ih = H - band
    sc = ih / max(B.height, A.height)
    B = B.resize((round(B.width * sc), round(B.height * sc)), Image.LANCZOS)
    A = A.resize((round(A.width * sc), round(A.height * sc)), Image.LANCZOS)
gap = 8
img = Image.new('RGB', (B.width + A.width + gap, H), (18, 19, 22))
img.paste(B, (0, band)); img.paste(A, (B.width + gap, band))
d = ImageDraw.Draw(img)
try:
    f = ImageFont.truetype('arialbd.ttf', 22); fs = ImageFont.truetype('arial.ttf', 17)
except OSError:
    f = fs = ImageFont.load_default()
d.text((10, 10), title, fill=(240, 236, 220), font=f)
d.text((10, band - 22), 'BEFORE (production bake 86c761ac)', fill=(225, 160, 140), font=fs)
d.text((B.width + gap + 10, band - 22), 'AFTER (opus/issue-3954)', fill=(160, 220, 160), font=fs)
if note:
    d.text((10, 36), note, fill=(200, 200, 200), font=fs)
img.save(out, quality=90)
print('SHEET', out, img.size)
