"""Issue 2966 r9: trace pixels of a look bench still to the triangles under them.

Reads the dump that godot/bench/wreck_pixel_dump.gd writes at a still (VS_LB_DUMP=<dir> on a look bench run, headless
is fine) and casts the camera ray of each given pixel through every triangle. Prints, per pixel, the nearest hits with
their surface label, depth and gap to the hit in front, and whether the triangle faces the camera by its winding.

    python pixel_pick.py <dump base> x0 y0 x1 y1 [step]      # a pixel box in the 1920x1080 still
    python pixel_pick.py <dump base> --mask mask.png [step]  # every pixel that is white in a mask the size of the still
"""
import json, sys
import numpy as np


def load(base):
    info = json.load(open(base + "_cam.json"))
    tris = np.fromfile(base + "_tris.bin", dtype=np.float32).reshape(-1, 3, 3).astype(np.float64)
    labs = np.fromfile(base + "_labs.bin", dtype=np.int32)
    return info, tris, labs


def ray(info, px, py):
    W, H = info["size"]
    t = np.tan(np.radians(info["fov"]) * 0.5)
    x = (2.0 * (px + 0.5) / W - 1.0) * t * (W / H)
    y = (1.0 - 2.0 * (py + 0.5) / H) * t
    b = np.array(info["basis"])
    d = b[0] * x + b[1] * y - b[2]
    return np.array(info["origin"]), d / np.linalg.norm(d)


def hits(tris, o, d):
    a, b, c = tris[:, 0], tris[:, 1], tris[:, 2]
    e1, e2 = b - a, c - a
    p = np.cross(d, e2)
    det = np.einsum("ij,ij->i", e1, p)
    ok = np.abs(det) > 1e-14
    inv = np.where(ok, 1.0 / np.where(ok, det, 1.0), 0.0)
    s = o - a
    u = np.einsum("ij,ij->i", s, p) * inv
    q = np.cross(s, e1)
    v = (q @ d) * inv
    t = np.einsum("ij,ij->i", e2, q) * inv
    m = ok & (u >= 0) & (v >= 0) & (u + v <= 1) & (t > 0)
    idx = np.nonzero(m)[0]
    n = np.cross(e1[idx], e2[idx])
    facing = (n @ d) < 0   # winding normal points back at the camera
    order = np.argsort(t[idx])
    return idx[order], t[idx][order], facing[order], n[order]


def name(info, li):
    l = info["labels"][li]
    node = l["node"].split("/")[-1][:40]
    return "%s | %s | si %d%s" % (node, l["mat"] or l["mat_class"], l["si"], " | " + ",".join("%s=%s" % kv for kv in l["meta"].items())[:120] if l["meta"] else "")


def main():
    base = sys.argv[1]
    info, tris, labs = load(base)
    if sys.argv[2] == "--mask":
        from PIL import Image
        mk = np.array(Image.open(sys.argv[3]).convert("L")) > 127
        step = int(sys.argv[4]) if len(sys.argv) > 4 else 1
        ys, xs = np.nonzero(mk)
        pts = [(x, y) for x, y in zip(xs, ys) if x % step == 0 and y % step == 0]
    else:
        x0, y0, x1, y1 = map(int, sys.argv[2:6])
        step = int(sys.argv[6]) if len(sys.argv) > 6 else 4
        pts = [(x, y) for y in range(y0, y1, step) for x in range(x0, x1, step)]
    summary = {}
    for px, py in pts:
        o, d = ray(info, px, py)
        idx, t, facing, n = hits(tris, o, d)
        if len(idx) == 0:
            continue
        first = idx[0]
        key = (int(labs[first]), bool(facing[0]))
        nxt = "%s @+%.5f %s" % (name(info, labs[idx[1]]), t[1] - t[0], "front" if facing[1] else "back") if len(idx) > 1 else "-"
        print("px %4d %4d  t %.4f  %s  %s  tri %d  | next: %s" % (px, py, t[0], "front" if facing[0] else "back", name(info, labs[first]), first, nxt))
        summary[key] = summary.get(key, 0) + 1
    print("== first hit by surface (front/back by winding):")
    for (li, f), k in sorted(summary.items(), key=lambda kv: -kv[1]):
        print("%5d  %s  %s" % (k, "front" if f else "back ", name(info, li)))


if __name__ == "__main__":
    main()
