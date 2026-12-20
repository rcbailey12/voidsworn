"""Issues 1777 and 4169 (Law 6, issue 3065 Layer 1): the six faction micro-detail maps in godot/assets/ships/detail/.

Every map is made from seeded, periodic noise, so it tiles with no seam and the same seed always writes the same file.
Two files per faction (ids never change, display names do):
  <faction>_n.png      tangent-space normal map, OpenGL convention (green up), the micro relief
  <faction>_grain.png  RGBA grain for Godot's detail albedo (multiply): RGB is the colour grain (near white, never
                       brighter than the hull), A is how strongly the layer applies (render/look.gd reads it as the share)

Issue 4169: one tile now covers 4 to 5 game units (render/look.gd V2 "faction_tiles"), so every feature here
is drawn at 0.04 to 0.15 units and one 4K pixel at camera 26 is about one texel. Laid over a whole hull at that size, a
straight line, a brushed direction or a fastener grid repeats as wallpaper, so nothing here has a direction, a line or a
rhythm: seams, rivets and panel rows are the hull's own cut geometry (docs/RYANS_BAR.md line 8). measure() proves it and
the script stops on a map that breaks the rule.

Run: python3 contrib/opus/tools/issue1777/make_detail_maps.py [out_dir] [--preview FILE.jpg]   (numpy and Pillow only)
"""
import os
import re
import sys

import numpy as np
from PIL import Image, ImageDraw

N = 512
ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "..")
OUT = os.path.join(ROOT, "godot", "assets", "ships", "detail")


def tile_units():
    """Game units one tile covers, per faction: 1 / render/look.gd V2 "faction_tiles", read from there and never copied."""
    with open(os.path.join(ROOT, "godot", "render", "look.gd"), encoding="utf8") as f:
        row = re.search(r'"faction_tiles": \{([^}]*)\}', f.read())[1]
    return {fac: 1.0 / float(v) for fac, v in re.findall(r'"(\w+)": ([0-9.]+)', row)}


TILE_U = tile_units()


def band(rng, tile_u, small_u, big_u):
    """Periodic isotropic noise whose features (half a wave) run from small_u to big_u game units; mean 0, deviation 1."""
    lo, hi = tile_u / (2.0 * big_u), tile_u / (2.0 * small_u)
    f = np.fft.fftfreq(N) * N
    fx, fy = np.meshgrid(f, f)
    r = np.maximum(np.sqrt(fx * fx + fy * fy), 1e-6)
    filt = np.exp(-((np.log(r) - np.log(np.sqrt(lo * hi))) ** 2) / (2 * (np.log(hi / lo) / 2.5) ** 2))
    filt[r > N / 2] = 0.0
    filt[0, 0] = 0.0
    out = np.real(np.fft.ifft2(np.fft.fft2(rng.standard_normal((N, N))) * filt))
    out -= out.mean()
    return out / (out.std() + 1e-9)


def voronoi(rng, cells, warp_px=0.0):
    """Periodic jittered Voronoi: (F1 distance, F2 - F1 edge distance, cell id) in cell units. warp bends the cell walls."""
    pts = rng.random((cells, cells, 2))
    ids = rng.random((cells, cells))
    ys, xs = np.mgrid[0:N, 0:N].astype(float)
    if warp_px > 0.0:
        xs = xs + band(rng, 1.0, 0.04, 0.12) * warp_px
        ys = ys + band(rng, 1.0, 0.04, 0.12) * warp_px
    xs, ys = xs / N * cells, ys / N * cells
    cx, cy = np.floor(xs).astype(int), np.floor(ys).astype(int)
    d1 = np.full((N, N), 9.0)
    d2 = np.full((N, N), 9.0)
    idm = np.zeros((N, N))
    for oy in (-1, 0, 1):
        for ox in (-1, 0, 1):
            gx, gy = cx + ox, cy + oy
            p = pts[gy % cells, gx % cells]
            d = np.hypot(xs - gx - p[..., 0], ys - gy - p[..., 1])
            closer = d < d1
            d2 = np.where(closer, d1, np.minimum(d2, d))
            idm = np.where(closer, ids[gy % cells, gx % cells], idm)
            d1 = np.where(closer, d, d1)
    return d1, d2 - d1, idm


def pits(rng, tile_u, per_u2, width_u):
    """Periodic round pits, width_u across (0.6 to 1.4 of it), at random places; 0 outside, 1 at the floor."""
    h = np.zeros((N, N))
    px = N / tile_u
    for _ in range(int(per_u2 * tile_u * tile_u)):
        x0, y0 = rng.random(2) * N
        r = 0.5 * width_u * px * (0.6 + 0.8 * rng.random())
        k = int(np.ceil(r)) + 1
        ys, xs = np.mgrid[-k:k + 1, -k:k + 1]
        ix, iy = int(x0), int(y0)
        d = np.clip(1.0 - ((xs - (x0 - ix)) ** 2 + (ys - (y0 - iy)) ** 2) / (r * r), 0.0, 1.0) ** 1.5
        rows, cols = (iy + ys) % N, (ix + xs) % N
        h[rows, cols] = np.maximum(h[rows, cols], d)
    return h


def soft(x, lo, hi):
    t = np.clip((x - lo) / (hi - lo), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def settle(h, tile_u, small_u=0.04):
    """Drop relief finer than small_u: below that a wall or a pit rim is under a pixel at every camera and only shimmers."""
    f = np.fft.fftfreq(N) * N
    fx, fy = np.meshgrid(f, f)
    cut = tile_u / (2.0 * small_u)
    return np.real(np.fft.ifft2(np.fft.fft2(h) * np.exp(-0.5 * (fx * fx + fy * fy) / (0.62 * cut) ** 2)))


def normal_map(h, mean_tilt_deg, wear):
    """The relief's normals, scaled so the mean tilt is mean_tilt_deg: the one number that says how rough the metal reads.
    wear (0..1) rubs the relief smoother in places, so a plate never reads as one even sheet of leather."""
    gx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 0.5 * wear
    gy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 0.5 * wear
    lo, hi = 0.0, 1e6
    for _ in range(60):
        k = (lo + hi) / 2 if hi < 1e6 else max(lo * 2, 1.0)
        if np.degrees(np.arctan(np.hypot(gx, gy) * k)).mean() < mean_tilt_deg:
            lo = k
        else:
            hi = k
    n = np.dstack([-gx * lo, gy * lo, np.ones_like(h)])   # OpenGL: +Y is up the image
    n /= np.linalg.norm(n, axis=2, keepdims=True)
    return np.uint8(np.clip((n * 0.5 + 0.5) * 255.0 + 0.5, 0, 255))


def grain_map(dark, depth, tint, alpha):
    """dark is 0 (the hull's own paint) to 1 (darkest grain); colour = tint x (1 .. 1 - depth), so the multiply only darkens."""
    v = 1.0 - depth * np.clip(dark, 0.0, 1.0)
    rgba = np.dstack([v * tint[0], v * tint[1], v * tint[2], np.full((N, N), alpha)])
    return np.uint8(np.clip(rgba * 255.0 + 0.5, 0, 255))


# Each faction returns (relief, mean tilt in degrees, darkness 0..1, depth, tint, layer share).
def sunward(rng, u):
    # forged black iron: hammer-scale flakes with lifted edges, a fine cast grain, furnace pits; soft carbon mottling
    scale = np.clip(band(rng, u, 0.07, 0.15), -1.1, 1.1)
    flake = soft(band(rng, u, 0.08, 0.15), 0.35, 0.75)
    cast = band(rng, u, 0.04, 0.07)
    pit = pits(rng, u, 9.0, 0.09)
    h = scale * 0.55 + flake * 0.8 + cast * 0.22 - pit * 1.6
    mott = soft(band(rng, u, 0.12, 0.30), -0.4, 2.0)
    return h, 6.5, mott * 0.50 + flake * 0.34 + pit * 0.6, 0.38, (1.0, 0.985, 0.97), 0.42


def hegemony(rng, u):
    # satin machined alloy: a bead-blasted grain with a few shallow handling scuffs, no brushed direction and no rows
    blast = band(rng, u, 0.04, 0.07)
    roll = band(rng, u, 0.09, 0.15)
    scuff = soft(band(rng, u, 0.05, 0.10), 1.35, 2.1)
    h = blast * 0.30 + roll * 0.35 - scuff * 0.6
    mott = soft(band(rng, u, 0.12, 0.28), 0.0, 2.2)
    return h, 3.2, mott * 0.45 + scuff * 0.6 + np.clip(blast, 0, 2) * 0.10, 0.26, (0.99, 0.995, 1.0), 0.34


def corsair(rng, u):
    # hammered, pitted salvage iron: shallow uneven dimples, rust pits that cluster, crusty oxide breakup
    d1, _, size = voronoi(rng, 34, 3.0)
    dimple = -(1.0 - np.clip(d1 * (1.1 + 0.5 * size), 0, 1) ** 2)
    crust = band(rng, u, 0.04, 0.08)
    rust = soft(band(rng, u, 0.12, 0.30), 0.1, 1.5)
    pit = np.maximum(pits(rng, u, 22.0, 0.07) * (0.35 + 0.65 * rust), pits(rng, u, 3.0, 0.15) * 0.7)
    h = dimple * 0.8 + crust * (0.10 + 0.22 * rust) - pit * 1.3
    return h, 8.0, rust * 0.62 + pit * 0.45 + np.clip(crust, 0, 2) * 0.08, 0.38, (1.0, 0.97, 0.94), 0.46


def chorus(rng, u):
    # grown carapace: fine pebbled chitin with wet pores and soft folds that wander every way, no striations
    _, edge, size = voronoi(rng, 46, 4.0)
    pebble = soft(edge, 0.02, 0.55) * (0.6 + 0.4 * size)
    fold = np.abs(band(rng, u, 0.10, 0.15))
    pore = pits(rng, u, 16.0, 0.06)
    h = pebble * 0.7 + fold * 0.35 - pore * 1.1
    mott = soft(band(rng, u, 0.12, 0.30), -0.5, 2.0)
    return h, 6.0, (1.0 - pebble) * 0.34 + mott * 0.35 + pore * 0.4, 0.30, (1.0, 0.98, 0.985), 0.38


def ithar(rng, u):
    # blown glass skin: slow flow ripple, rare seed bubbles, a trace of fire polish; almost no colour of its own
    ripple = band(rng, u, 0.09, 0.15)
    polish = band(rng, u, 0.04, 0.07)
    seed = pits(rng, u, 4.0, 0.05)
    h = ripple * 0.6 + polish * 0.10 + seed * 0.7
    return h, 2.2, soft(ripple, 0.4, 2.2) * 0.5 + seed * 0.4, 0.14, (0.995, 1.0, 1.0), 0.22


def deathless(rng, u):
    # obsidian slate: conchoidal chips and short broken hairlines that bend with the stone, smooth between them
    _, edge, _ = voronoi(rng, 32, 9.0)
    here = soft(band(rng, u, 0.12, 0.22), 0.35, 1.2)
    crack = (1.0 - soft(edge, 0.03, 0.16)) * here
    chip = soft(band(rng, u, 0.06, 0.14), 0.9, 1.7)
    slate = band(rng, u, 0.04, 0.08)
    h = -crack * 1.1 - chip * 0.7 + slate * 0.12
    return h, 4.0, crack * 0.6 + chip * 0.35 + np.clip(slate, 0, 2) * 0.06, 0.26, (0.992, 0.988, 1.0), 0.36


FACTIONS = {"voidsworn": sunward, "hegemony": hegemony, "corsair": corsair, "chorus": chorus, "ithar": ithar, "deathless": deathless}


def to_lin(s):
    return np.where(s <= 0.04045, s / 12.92, ((s + 0.055) / 1.055) ** 2.4)


def measure(normal, grain, tile_u):
    """What the pictures must hold, from the saved 8-bit maps:
    aniso   structure tensor eigenvalue ratio of the relief (1 = no direction; a brushed metal is 5 or more)
    peak    the strongest single wave over the mean of its ring, in deviations of noise (a line or a grid is a spike)
    size_u  the typical feature width in game units (half the power-weighted mean wave)
    layer   the mean the grain multiplies a hull by; tilt the relief's mean tilt in degrees"""
    n = normal / 255.0 * 2.0 - 1.0
    sx, sy = n[..., 0] / np.maximum(n[..., 2], 0.05), n[..., 1] / np.maximum(n[..., 2], 0.05)
    e = np.linalg.eigvalsh(np.array([[(sx * sx).mean(), (sx * sy).mean()], [(sx * sy).mean(), (sy * sy).mean()]]))
    a = grain[0, 0, 3] / 255.0
    lum = to_lin(grain[..., :3] / 255.0) @ np.array([0.2126, 0.7152, 0.0722])
    f = np.fft.fftfreq(N) * N
    ring = np.round(np.hypot(*np.meshgrid(f, f))).astype(int)
    peak = 0.0
    for img in (sx, sy, lum):
        p = np.abs(np.fft.fft2(img - img.mean())) ** 2
        mean = np.bincount(ring.ravel(), p.ravel()) / np.maximum(np.bincount(ring.ravel()), 1)
        ok = (ring >= 6) & (ring < N // 2) & (p > p.sum() * 1e-5)
        # slopes of isotropic relief vary as cos^2 round the ring, hence the mean over the whole ring, not a sector
        peak = max(peak, float((p[ok] / mean[ring[ok]]).max()) if ok.any() else 0.0)
    ps = sum(np.abs(np.fft.fft2(s - s.mean())) ** 2 for s in (sx, sy))
    r = np.maximum(np.hypot(*np.meshgrid(f, f)), 1.0)
    size = tile_u / (2.0 * float((ps * r).sum() / ps.sum()))
    return dict(aniso=float(e[1] / e[0]), peak=peak, size_u=size, layer=float((1 - a + a * lum).mean()),
                tilt=float(np.degrees(np.arccos(np.clip(n[..., 2] / np.linalg.norm(n, axis=2), -1, 1))).mean()))


def faults(m):
    """Why a pair breaks the Layer 1 rule (empty when it holds)."""
    out = []
    if m["aniso"] > 1.15:
        out.append("has a direction (%.2f)" % m["aniso"])
    if m["peak"] > 30.0:
        out.append("has a line or a grid (%.0f)" % m["peak"])
    if not 0.04 <= m["size_u"] <= 0.15:
        out.append("feature size %.3f units is outside 0.04 to 0.15" % m["size_u"])
    return out


def preview(maps, path):
    """Flat plate 14 units long in each faction's grain, lit from a low angle, at cameras 26, 60 and 170 of a 1080 screen.
    A flat picture for the eye (wallpaper, stripes), not an in-game frame."""
    tone = {"voidsworn": (.10, .09, .085), "hegemony": (.34, .36, .39), "corsair": (.19, .11, .075), "chorus": (.17, .10, .11),
            "ithar": (.55, .56, .52), "deathless": (.055, .05, .075)}
    light = np.array([-0.62, 0.42, 0.66]) / np.linalg.norm([-0.62, 0.42, 0.66])
    cams, rows = (26, 60, 170), []
    for fac, (normal, grain) in maps.items():
        u, a = TILE_U[fac], grain[0, 0, 3] / 255.0
        n = normal / 255.0 * 2.0 - 1.0
        n = np.dstack([n[..., :2] * (a / (1 - a)), np.maximum(n[..., 2:], 0.05)])
        n /= np.linalg.norm(n, axis=2, keepdims=True)
        lay = 1 - a + a * to_lin(grain[..., :3] / 255.0)
        spec = np.clip(n @ (light + np.array([0, 0, 1])) / np.linalg.norm(light + np.array([0, 0, 1])), 0, 1) ** 40
        lit = np.array(tone[fac]) * lay * (np.clip(n @ light, 0, 1)[..., None] * 1.3 + 0.06) + spec[..., None] * 0.10
        strip = []
        for cam in cams:
            w, hgt = 14.0, 4.2
            ppu = 540.0 / (np.tan(np.radians(22.5)) * cam)
            big = np.tile(lit, (int(np.ceil(hgt / u)) + 1, int(np.ceil(w / u)) + 1, 1))
            big = big[:int(hgt / u * N), :int(w / u * N)]
            srgb = np.where(big <= 0.0031308, big * 12.92, 1.055 * np.maximum(big, 0.0031308) ** (1 / 2.4) - 0.055)
            im = Image.fromarray(np.uint8(np.clip(srgb, 0, 1) * 255))
            strip.append(im.resize((max(1, int(w * ppu)), max(1, int(hgt * ppu))), Image.BOX))
        row = Image.new("RGB", (sum(s.width for s in strip) + 40, strip[0].height + 24), (8, 9, 12))
        ImageDraw.Draw(row).text((6, 5), "%s  tile %.2f units  cams 26, 60, 170 (14 x 4.2 unit plate)" % (fac, u), fill=(220, 220, 220))
        x = 6
        for s in strip:
            row.paste(s, (x, 22))
            x += s.width + 12
        rows.append(row)
    sheet = Image.new("RGB", (max(r.width for r in rows), sum(r.height for r in rows)), (8, 9, 12))
    y = 0
    for r in rows:
        sheet.paste(r, (0, y))
        y += r.height
    sheet.save(path, quality=88)


def main(argv):
    out, shot, i = OUT, "", 0
    while i < len(argv):
        if argv[i] == "--preview":
            shot = argv[i + 1]
            i += 1
        else:
            out = argv[i]
        i += 1
    os.makedirs(out, exist_ok=True)
    maps, bad = {}, 0
    for i, (fac, fn) in enumerate(FACTIONS.items()):
        rng, u = np.random.default_rng(4169 + i), TILE_U[fac]
        h, tilt, dark, depth, tint, alpha = fn(rng, u)
        wear = 0.30 + 0.70 * soft(band(rng, u, 0.18, 0.40), -0.7, 1.0)
        normal, grain = normal_map(settle(h, u), tilt, wear), grain_map(dark, depth, tint, alpha)
        m = measure(normal, grain, u)
        why = faults(m)
        bad += len(why)
        print("%-10s %s %s" % (fac, " ".join("%s=%.3f" % kv for kv in m.items()), "FAIL " + "; ".join(why) if why else "ok"))
        maps[fac] = (normal, grain)
    if shot:
        preview(maps, shot)
    if bad:
        return 1
    for fac, (normal, grain) in maps.items():
        Image.fromarray(normal, "RGB").save(os.path.join(out, fac + "_n.png"), optimize=True)
        Image.fromarray(grain, "RGBA").save(os.path.join(out, fac + "_grain.png"), optimize=True)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
