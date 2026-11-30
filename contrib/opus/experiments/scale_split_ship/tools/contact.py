"""Issue 2418: a quick contact sheet of a cams.py folder, for an agent's own eye (not a delivery picture).
usage: V/bin/python contact.py CAMS_DIR OUT.jpg [names=a,b,c] [w=640]"""
import os, sys
from PIL import Image, ImageDraw
d, out = sys.argv[1:3]; kw = dict(x.split('=', 1) for x in sys.argv[3:] if '=' in x)
names = kw['names'].split(',') if 'names' in kw else sorted(f[:-4] for f in os.listdir(d) if f.endswith('.png'))
W = int(kw.get('w', 640)); tiles = []
for n in names:
    im = Image.open(os.path.join(d, n + '.png')).convert('RGB'); im = im.resize((W, int(im.height * W / im.width)), Image.LANCZOS)
    ImageDraw.Draw(im).text((6, 4), n, fill=(255, 220, 120)); tiles.append(im)
cols = 2; rows = (len(tiles) + 1) // 2; H = max(t.height for t in tiles)
sheet = Image.new('RGB', (cols * W + 6, rows * (H + 6)), (14, 15, 18))
for i, t in enumerate(tiles): sheet.paste(t, ((i % cols) * (W + 6), (i // cols) * (H + 6)))
sheet.save(out, quality=90); print(out, sheet.size)
