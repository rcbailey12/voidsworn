"""Issue 2966 r9: redraw a look bench still from its triangle dump (wreck_pixel_dump.gd) by casting one ray per pixel
(trimesh + embree), so the dump's camera can be matched to a PC frame and every pixel of that frame named by triangle.

    python pixel_render.py <dump base> <out prefix> [scale]
writes <out>_shade.png (grey by facing, so a triangle seen from behind is red), <out>_label.png (a colour per surface)
and <out>_ids.npz (triangle index and depth of the first hit, and the gap to the second hit, per pixel).
"""
import json, sys
import numpy as np
import trimesh
from PIL import Image

base, out = sys.argv[1], sys.argv[2]
scale = float(sys.argv[3]) if len(sys.argv) > 3 else 1.0
info = json.load(open(base + "_cam.json"))
tris = np.fromfile(base + "_tris.bin", dtype=np.float32).reshape(-1, 3, 3).astype(np.float64)
labs = np.fromfile(base + "_labs.bin", dtype=np.int32)
W, H = info["size"]
w, h = int(W * scale), int(H * scale)
mesh = trimesh.Trimesh(vertices=tris.reshape(-1, 3), faces=np.arange(len(tris) * 3).reshape(-1, 3), process=False)
it = trimesh.ray.ray_pyembree.RayMeshIntersector(mesh)
t = np.tan(np.radians(info["fov"]) * 0.5)
xs, ys = np.meshgrid((np.arange(w) + 0.5) / scale, (np.arange(h) + 0.5) / scale)
x = (2.0 * xs / W - 1.0) * t * (W / H)
y = (1.0 - 2.0 * ys / H) * t
b = np.array(info["basis"])
d = x[..., None] * b[0] + y[..., None] * b[1] - b[2]
d = (d / np.linalg.norm(d, axis=-1, keepdims=True)).reshape(-1, 3)
o = np.repeat(np.array(info["origin"])[None], len(d), 0)
tri_idx, ray_idx, loc = it.intersects_id(o, d, multiple_hits=True, return_locations=True, max_hits=4)
depth = np.einsum("ij,ij->i", loc - o[ray_idx], d[ray_idx])
first = np.full(len(d), -1)
fd = np.full(len(d), np.inf)
second_gap = np.full(len(d), np.inf)
second = np.full(len(d), -1)
order = np.lexsort((depth, ray_idx))
r_s, d_s, t_s = ray_idx[order], depth[order], tri_idx[order]
starts = np.r_[0, np.nonzero(np.diff(r_s))[0] + 1]
first[r_s[starts]] = t_s[starts]
fd[r_s[starts]] = d_s[starts]
nxt = starts + 1
ok = (nxt < len(r_s))
ok[ok] &= r_s[nxt[ok]] == r_s[starts[ok]]
second[r_s[starts[ok]]] = t_s[nxt[ok]]
second_gap[r_s[starts[ok]]] = d_s[nxt[ok]] - d_s[starts[ok]]
n = np.cross(tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0])
n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-20)
hit = first >= 0
fn = n[first[hit]]
cosv = np.einsum("ij,ij->i", fn, d[hit])
shade = np.zeros((len(d), 3))
light = np.array([0.4, 0.8, 0.45]); light /= np.linalg.norm(light)
lam = 0.35 + 0.65 * np.abs(fn @ light)
front = cosv < 0
shade[hit] = np.where(front[:, None], lam[:, None] * np.array([1, 1, 1]), lam[:, None] * np.array([1, 0.25, 0.2]))
Image.fromarray((shade.reshape(h, w, 3) * 255).astype(np.uint8)).save(out + "_shade.png")
rng = np.random.default_rng(3)
pal = rng.uniform(0.2, 1.0, (len(info["labels"]) + 1, 3))
lab = np.zeros((len(d), 3))
lab[hit] = pal[labs[first[hit]]] * lam[:, None]
Image.fromarray((lab.reshape(h, w, 3) * 255).astype(np.uint8)).save(out + "_label.png")
np.savez_compressed(out + "_ids.npz", first=first.reshape(h, w), depth=fd.reshape(h, w), second=second.reshape(h, w), gap=second_gap.reshape(h, w), front=np.where(hit, 0, 0).reshape(h, w))
print("hit pixels", hit.sum(), "of", len(d))
