# Issue 2436: a before/after frame sheet from two clips. Top row today (r0), bottom row the layer on.
# usage: python3 pair.py before.mp4 after.mp4 out.jpg "title" t1 t2 t3 t4
import sys, subprocess, tempfile, os
from PIL import Image, ImageDraw
b, a, out, title, ts = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4], sys.argv[5:]
d = tempfile.mkdtemp()
rows = []
for tag, f in (("B", b), ("A", a)):
    row = []
    for i, t in enumerate(ts):
        p = f"{d}/{tag}{i}.png"
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-ss", t, "-i", f, "-frames:v", "1", "-vf", "crop=960:510:0:0", p], check=True)
        row.append(Image.open(p).convert("RGB"))
    rows.append(row)
n = len(ts); W = 1920 // n; H = int(W * 510 / 960)
sh = Image.new("RGB", (W * n, H * 2 + 28), (12, 12, 16)); dr = ImageDraw.Draw(sh)
dr.text((6, 8), title, fill=(255, 255, 255))
for r in range(2):
    for i in range(n):
        sh.paste(rows[r][i].resize((W, H)), (i * W, 28 + r * H))
        dr.rectangle((i * W, 28 + r * H, i * W + 150, 28 + r * H + 14), fill=(0, 0, 0))
        dr.text((i * W + 4, 29 + r * H), ("today r0" if r == 0 else "layer on") + f"  t={ts[i]}s", fill=(255, 230, 80))
sh.save(out, quality=86)
print(out, sh.size)
