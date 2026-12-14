# Issue 3938: a labelled before (main) | after (this branch) sheet from two renders of the same view, at most 720 px tall (R556).
# usage: python compose.py BEFORE.png AFTER.png OUT.jpg "CODE: view" ["note under the pair"]
import sys
from PIL import Image, ImageDraw, ImageFont

b, a, out, title = sys.argv[1:5]
note = sys.argv[5] if len(sys.argv) > 5 else ''
B, A = Image.open(b).convert('RGB'), Image.open(a).convert('RGB')
H = 720
band = 64 + (26 if note else 0)
ih = H - band
sc = ih / max(B.height, A.height)
B = B.resize((round(B.width * sc), round(B.height * sc)), Image.LANCZOS)
A = A.resize((round(A.width * sc), round(A.height * sc)), Image.LANCZOS)
gap = 8
W = B.width + A.width + gap
img = Image.new('RGB', (W, H), (18, 19, 22))
img.paste(B, (0, band)); img.paste(A, (B.width + gap, band))
d = ImageDraw.Draw(img)
try:
    f = ImageFont.truetype('arialbd.ttf', 22); fs = ImageFont.truetype('arial.ttf', 17)
except OSError:
    f = fs = ImageFont.load_default()
d.text((10, 10), title, fill=(240, 236, 220), font=f)
d.text((10, band - 22), 'BEFORE (main)', fill=(225, 160, 140), font=fs)
d.text((B.width + gap + 10, band - 22), 'AFTER (opus/issue-3938)', fill=(160, 220, 160), font=fs)
if note:
    d.text((10, 36), note, fill=(200, 200, 200), font=fs)
img.save(out, quality=90)
print('SHEET', out, img.size)
