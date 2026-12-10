"""Issue 2966 r9: shade a pixel_render.py id buffer with the dump's own key light only (Lambert on the vertex normal,
flipped toward the camera as cull_disabled does), plus an optional flat ambient, and put it beside the PC frame.
If the PC frame's black shapes come out black here too, they are faces the key light does not reach (lighting), not
two surfaces fighting for depth.
    python key_shade.py <dump base> <ids.npz> <pc frame.png> x0,y0,x1,y1 <out.png> [ambient=0.0] [zoom=2]
"""
import json, sys
import numpy as np
from PIL import Image, ImageDraw

base, ids, frame, box, out = sys.argv[1:6]
amb = float(sys.argv[6]) if len(sys.argv) > 6 else 0.0
zoom = int(sys.argv[7]) if len(sys.argv) > 7 else 2
x0, y0, x1, y1 = map(int, box.split(","))
info = json.load(open(base + "_cam.json"))
tris = np.fromfile(base + "_tris.bin", dtype=np.float32).reshape(-1, 3, 3).astype(float)
nr = np.fromfile(base + "_nrms.bin", dtype=np.float32).reshape(-1, 3, 3).astype(float)
z = np.load(ids)
f = z["first"][y0:y1, x0:x1]
L = np.array(info["lights"][0]["toward_light"])
o = np.array(info["origin"])
vn = nr.mean(1)
vn /= np.maximum(np.linalg.norm(vn, axis=1, keepdims=True), 1e-9)
cen = tris.mean(1)
view = o - cen
view /= np.linalg.norm(view, axis=1, keepdims=True)
flip = np.where(np.einsum("ij,ij->i", vn, view) < 0, -1.0, 1.0)
lam = np.clip((vn * flip[:, None]) @ L, 0, 1)
g = np.zeros(f.shape)
m = f >= 0
g[m] = np.clip(amb + lam[f[m]], 0, 1)
shade = Image.fromarray((np.sqrt(g) * 235).astype(np.uint8)).convert("RGB")
pc = Image.open(frame).convert("RGB").crop((x0, y0, x1, y1))
w, h = (x1 - x0) * zoom, (y1 - y0) * zoom
sheet = Image.new("RGB", (w * 2 + 8, h + 28), (20, 20, 24))
sheet.paste(pc.resize((w, h), Image.NEAREST), (0, 28))
sheet.paste(shade.resize((w, h), Image.NEAREST), (w + 8, 28))
d = ImageDraw.Draw(sheet)
d.text((6, 6), "PC frame (run 8 pilot)", fill=(255, 255, 255))
d.text((w + 14, 6), "same pixels: key light only on the traced triangles (ambient %.2f)" % amb, fill=(255, 255, 255))
sheet.save(out)
