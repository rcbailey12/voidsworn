"""Self-test for the Glasswright line filter (issue 3926: black specks on the stained glass, dotted rows on the pearl at 4096).

The bake averages the shader over each texel's own square (Cycles jitters its bake samples inside the texel). A painted line
narrower than a texel then bakes as dark as the share of the texel it covers, which changes texel by texel along the line:
a dark line turns into dashes and dots, a bright silver line into a row of dots. stack.py draws a line thinner than
LINE_MIN_PX texels at that width, lightened to keep its panel's mean (line_widen, lead_band, strand_line; and since round
2 the silver lattice: grid_widen, GRID_COVER, silver_grid). Round 2 (Astra 6.3 on PR 4071): identity.apply_ribbons lays
gw_blown 1 on every current Glasswright core, which switches the Voronoi leading off, so the glass's leading is the silver
lattice (_silver_grid), and round 1's filter changed no texel of it. This file proves, with no GPU:
  numpy only (python THIS_FILE):
  1. footprint_arrays and lattice_arrays read the texel, gw_across's change per texel and the lattice's (|du|^2, |dv|^2,
     |du.dv|) per texel exactly from a mesh's UVs;
  2. the authored Voronoi lead and strand line are under one texel at GL1's 4096 and 2048 texel, the filtered ones
     LINE_MIN_PX; LEAD_CDF matches the Voronoi field;
  3. legacy glass (gw_blown 0): a box-filtered bake of a 3D Voronoi slice with the authored lead breaks up along the true
     cell edges; with lead_band it is one continuous line, the panel's mean and detail_check's 1024 mean kept;
  4. the strand lines across a GL1 ribbon, at its widest and near a tip, the same;
  5. the silver lattice (gw_blown 1): GRID_COVER matches the widened lattice's cover, and silver_grid keeps the panel's
     mean of lead and crown at every footprint; at GL1's measured taper footprint the authored lattice bakes as dashes
     and dots and the filtered one as continuous lines, at the mid-ship footprint it is untouched;
  6. the node graphs strands() and _silver_grid() build give exactly strand_line's and silver_grid's numbers (a small
     evaluator runs the real graphs), _silver_grid with no footprint is main's authored lattice, and surface_layers feeds
     the footprints to the mosaic's lead, its lattice and the pearl;
  under Blender (blender -b --factory-startup --python-exit-code 1 -P THIS_FILE), CPU Cycles, no GPU, about a minute:
  7. 128 x 128 bakes of the real gw_mosaic (legacy gw_blown 0) and gw_pearl zone graphs on a plane, authored and filtered,
     and LEAD_CDF on Cycles' own Voronoi;
  8. production: the real GL1 sheet (identity.apply_ribbons lays gw_blown 1 and the lattice on its core), its hull atlas
     unwrapped at 4096 and joined as paint_stack does (GL1_H_bake), and 128 x 128 crops of that atlas baked through
     paint_stack.zone_material at 64 samples. On a taper and a mid-ship glass patch: round 1's filter alone changes no
     texel; the lattice is the dark sub-texel line; the filtered lattice bakes continuous, with the patch's mean emission,
     albedo and ORM kept. The same patch as legacy gw_blown 0 glass, and a pearl patch, the same.
Run: python tools/blender/kits/ithar/line_filter_selftest.py (numpy only). Prints PASS lines and exits 1 on any FAIL.
"""
import contextlib
import io
import math
import os
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[3]
sys.path.insert(0, str(HERE))
import stack  # noqa: E402

FAILS = []
UV_PER_LENGTH = 0.2201          # measured: I11_37.glb hull atlas, area-weighted median (p10 0.2012, p90 0.2287)
RIBBON_WIDE = 0.028             # GL1 i8_shell ribbon at its widest, in ship lengths (W8 1.12, half 0.135..0.16 rad, r 0.9)
# The silver lattice's footprint (|du|, |dv| per texel) on GL1_H_bake's blown glass at 4096, texel-weighted (du and dv
# orthogonal: cos 0.005 at the median): mid-ship the median, and the bow and stern tapers' p95, where the around
# coordinate crowds (p99 0.142).
GRID_MID = (0.0375, 0.0330)
GRID_TAPER = (0.0375, 0.0902)
R_DETAIL = 3                    # tools/recipe/detail_check.py measure(r=3): its local average is a 7 x 7 box


def ok(cond, msg):
    print(('PASS ' if cond else 'FAIL ') + msg, flush=True)
    if not cond:
        FAILS.append(msg)


def texel_len(res):
    return 1.0 / (UV_PER_LENGTH * res)


def _strip(nu, nv):
    """the triangles of an (nu + 1) x (nv + 1) vertex grid, and one loop per triangle corner, as loop triangles index them"""
    row = nv + 1
    quads = [(i * row + j, i * row + j + 1, (i + 1) * row + j + 1, (i + 1) * row + j) for i in range(nu) for j in range(nv)]
    tris = np.array([(a, b, c) for a, b, c, d in quads] + [(a, c, d) for a, b, c, d in quads])
    return tris, np.arange(tris.size).reshape(-1, 3)


# ------------------------------------------------------------------------------------------------ 1. the footprint readers
def check_footprint():
    """a flat GL1-like ribbon strip, UV-packed rotated at GL1's density: texel and across-per-texel come back exactly"""
    nu, nv, length = 40, 6, 0.9
    x, v = np.meshgrid(np.linspace(0, length, nu + 1), np.linspace(-1, 1, nv + 1), indexing='ij')
    y = v * RIBBON_WIDE * 0.5
    co = np.stack([x.ravel(), y.ravel(), 0.3 * x.ravel()], 1)          # tilted out of plane: its true area counts
    stretch = math.sqrt(1 + 0.3 ** 2)
    ang = 0.37
    rot = np.array([[math.cos(ang), -math.sin(ang)], [math.sin(ang), math.cos(ang)]])
    flat = np.stack([x.ravel() * stretch, y.ravel()], 1) @ rot.T * UV_PER_LENGTH + 0.05
    tris, loops = _strip(nu, nv)
    uv = flat[tris.ravel()]
    for res in (4096, 2048):
        texel, g = stack.footprint_arrays(co, uv, tris, loops, res, v.ravel()[tris])
        want_t = texel_len(res)                         # the strip's world area over its UV area is 1 / UV_PER_LENGTH^2
        want_g = (2.0 / RIBBON_WIDE) * texel_len(res)
        ok(abs(texel / want_t - 1) < 1e-6, f'footprint {res}: texel {texel:.6e} of a ship length (want {want_t:.6e})')
        ok(float(np.abs(g / want_g - 1).max()) < 1e-6,
           f'footprint {res}: gw_across changes {g.mean():.4f} per texel on every triangle (want {want_g:.4f})')
    _, none = stack.footprint_arrays(co, uv, tris, loops, 4096)
    ok(none is None, 'footprint: no gw_across, no gradient')
    flat_uv = np.zeros_like(uv)
    t0, g0 = stack.footprint_arrays(co, flat_uv, tris, loops, 4096, v.ravel()[tris])
    ok(t0 == 0.0 and not g0.any(), 'footprint: triangles with no UV area own no texel and read 0')


def check_lattice_footprint():
    """a GL1-like core strip as identity.apply_ribbons lays it (u = x / pitch along, v = angle x turns / 2 pi around, on a
    radius r), unrolled at GL1's density then rotated and sheared in the atlas: lattice_arrays returns the exact
    (|du|^2, |dv|^2, |du.dv|) per texel, and grid_widen the lead's widening from it"""
    pitch, turns, r = 1 / 36.0, 15.0, 0.05
    nu, nv = 30, 12
    x, th = np.meshgrid(np.linspace(0, 0.3, nu + 1), np.linspace(-0.6, 0.6, nv + 1), indexing='ij')
    flat = np.stack([x.ravel(), r * th.ravel()], 1)                    # the strip unrolled, in ship lengths
    M = np.array([[math.cos(.37), -math.sin(.37)], [math.sin(.37), math.cos(.37)]]) @ np.array([[1.0, 0.2], [0.0, 1.0]])
    tris, loops = _strip(nu, nv)
    uv = (flat @ M.T * UV_PER_LENGTH + 0.05)[tris.ravel()]
    along, around = x.ravel() / pitch, th.ravel() * turns / (2 * math.pi)
    for res in (4096, 2048):
        got = stack.lattice_arrays(uv, loops, res, along[tris], around[tris])
        inv_t = np.linalg.inv(M).T / (UV_PER_LENGTH * res)          # a gradient in ship lengths to one per texel
        gu, gv = inv_t @ np.array([1 / pitch, 0.0]), inv_t @ np.array([0.0, turns / (2 * math.pi * r)])
        want = np.array([gu @ gu, gv @ gv, abs(gu @ gv)])
        err = float(np.abs(got / want - 1).max())
        ok(err < 1e-6, f'lattice footprint {res}: |du| {math.sqrt(want[0]):.4f}, |dv| {math.sqrt(want[1]):.4f}, |du.dv| '
                       f'{want[2]:.2e} per texel on every triangle (largest error {err:.1e})')
        k = 1 + stack.SILVER_GRID['curl'] * 4 * math.pi
        wide = math.sqrt(k * k * want[0] + 2 * k * want[2] + want[1]) * stack.LINE_MIN_PX / stack.SILVER_GRID['lead'][1]
        ok(abs(float(stack.grid_widen(got.T).mean()) / wide - 1) < 1e-6,
           f'lattice footprint {res}: grid_widen {wide:.3f} (u + v and u - v at the curl\'s steepest stretch)')
    ok(not stack.lattice_arrays(np.zeros_like(uv), loops, 4096, along[tris], around[tris]).any(),
       'lattice footprint: triangles with no UV area read 0, so the lattice keeps its authored width there')


# ------------------------------------------------------------------------------------------------ 2. widths in texels
def check_widths():
    cells = stack.CELLS_PER_LENGTH
    lead = stack.LOOK['mosaic']['lead']
    n = stack.LOOK['pearl']['strands']
    w = stack.LOOK['pearl']['line']
    for res in (4096, 2048):
        tc = texel_len(res) * cells
        b_px = lead / tc
        ok(b_px < 1.0, f'{res}: the authored Voronoi lead is {b_px:.2f} texel each side of the edge (under one texel)')
        fmin, fmax, tmin = stack.lead_band(tc)
        ok(abs(fmax / tc - stack.LINE_MIN_PX) < 1e-9 and abs(fmin - fmax / 2) < 1e-12,
           f'{res}: the filtered Voronoi lead is {fmax / tc:.2f} texels each side, dark core half that')
        kept = (1 - tmin) * stack.lead_cover(fmin, fmax) / stack.lead_cover(lead * 0.5, lead)
        ok(abs(kept - 1) < 1e-9, f'{res}: lightened to {1 - tmin:.3f}, the panel keeps its authored cover of lead')
        strand_px = n * 0.5 * (2.0 / RIBBON_WIDE) * texel_len(res)
        ok(w / strand_px < 1.0, f'{res}: the authored strand line is {w / strand_px:.2f} texel each side at GL1 widest ribbon')
    big = stack.lead_band(0.01)            # a texel a hundredth of a cell: the lead is 4.5 texels, untouched
    ok(big == (lead * 0.5, lead, 0.0), 'a lead already wider than LINE_MIN_PX texels keeps its authored band')
    ok(stack.lead_band(0.0) == (lead * 0.5, lead, 0.0), 'an unknown footprint keeps the authored band')
    e = np.linspace(0, 0.5, 11)
    ok(np.allclose(stack.strand_line(e, 0.0), 1 - np.minimum(e / w, 1)), 'strand_px 0 gives the authored line exactly')
    G = stack.SILVER_GRID
    for where, (du, dv) in (('mid-ship', GRID_MID), ('taper', GRID_TAPER)):
        g = math.hypot(du, dv)                               # u + v's change per texel with no curl
        wide = float(stack.grid_widen((du * du, dv * dv, 0.0)))
        print(f'  lattice {where}: lead core {G["lead"][0] / g:.2f} texel and outer edge {G["lead"][1] / g:.2f} texel each '
              f'side, widened {max(wide, 1):.2f} times', flush=True)
        if where == 'taper':
            ok(G['lead'][1] / g < 1.0 and wide > 1.0, f'lattice taper: the authored lead is {G["lead"][1] / g:.2f} texel each '
                                                       f'side at 4096, so the filter widens it {wide:.2f} times')
        else:
            ok(wide < 1.0, f'lattice mid-ship: the authored lead already holds a texel at the curl\'s steepest stretch '
                           f'({wide:.2f}): untouched')


# ------------------------------------------------------------------------------------------------ 3. the legacy Voronoi lead
def _hash3(c):
    """a fixed integer hash of cell coordinates to three floats in 0..1 (Blender's hash differs; the statistics do not)"""
    h = c.astype(np.int64) & 0xFFFFFFFF
    out = []
    for k, (a, b, d) in enumerate(((0x8DA6B343, 0xD8163841, 0xCB1AB31F), (0x4F6CDD1D, 0x9E3779B9, 0x2C1B3C6D),
                                   (0x297A2D39, 0x68E31DA4, 0xB5297A4D))):
        x = (h[..., 0] * a + h[..., 1] * b + h[..., 2] * d + 0x632BE5AB * (k + 1)) & 0xFFFFFFFF
        x ^= x >> 15; x = (x * 0x2C1B3C6D) & 0xFFFFFFFF; x ^= x >> 12; x = (x * 0x297A2D39) & 0xFFFFFFFF; x ^= x >> 15
        out.append((x & 0xFFFFFF) / float(0x1000000))
    return np.stack(out, -1)


OFFS = np.array([(i, j, k) for k in (-1, 0, 1) for j in (-1, 0, 1) for i in (-1, 0, 1)], float)


def voronoi_edge(p):
    """Blender's 3D Voronoi distance to edge (randomness 1) at points p (N, 3), in cells"""
    out = np.empty(len(p))
    for s in range(0, len(p), 40000):
        q = p[s:s + 40000]
        cell = np.floor(q)
        local = q - cell
        cand = cell[:, None, :] + OFFS[None]
        vp = OFFS[None] + _hash3(cand) - local[:, None, :]
        near = vp[np.arange(len(q)), np.argmin((vp * vp).sum(-1), 1)]
        perp = vp - near[:, None, :]
        ln = np.sqrt((perp * perp).sum(-1))
        dist = (((near[:, None, :] + vp) * 0.5) * perp).sum(-1) / np.where(ln > 0.01, ln, 1.0)
        out[s:s + 40000] = np.where(ln > 0.01, dist, np.inf).min(1)
    return out


PLANE_O = np.array([17.3, 5.1, 9.7])
PLANE_U = np.array([0.80, -0.48, 0.36]); PLANE_U /= np.linalg.norm(PLANE_U)
PLANE_V = np.cross(np.array([0.31, 0.52, 0.80]) / np.linalg.norm([0.31, 0.52, 0.80]), PLANE_U)


def _slice(px_u, px_v, tc):
    return PLANE_O + np.outer(px_u * tc, PLANE_U) + np.outer(px_v * tc, PLANE_V)


SUB = 4      # 4 x 4 stratified samples per texel: the box the bake's jitter averages (x16)


def bake_box(field, size):
    """bake field(px_u, px_v) -> value (texel coordinates) into a size x size image, box-filtered over each texel"""
    o = (np.arange(SUB) + 0.5) / SUB
    J, I = np.meshgrid(np.arange(size), np.arange(size), indexing='ij')
    acc = np.zeros((size, size))
    for dy in o:
        for dx in o:
            acc += field((I + dx).ravel(), (J + dy).ravel()).reshape(size, size)
    return acc / SUB ** 2


def bilinear(img, x, y):
    fx, fy = x - 0.5, y - 0.5
    x0 = np.clip(np.floor(fx).astype(int), 0, img.shape[1] - 2)
    y0 = np.clip(np.floor(fy).astype(int), 0, img.shape[0] - 2)
    tx, ty = np.clip(fx - x0, 0, 1), np.clip(fy - y0, 0, 1)
    if img.ndim == 3:
        tx, ty = tx[:, None], ty[:, None]
    return (img[y0, x0] * (1 - tx) * (1 - ty) + img[y0, x0 + 1] * tx * (1 - ty) + img[y0 + 1, x0] * (1 - tx) * ty
            + img[y0 + 1, x0 + 1] * tx * ty)


def box(img, r):
    """detail_check's _box: the local average over a (2r + 1) square, edges clamped"""
    p = np.pad(img, ((r + 1, r), (r + 1, r)), mode='edge')
    c = p.cumsum(0).cumsum(1)
    k = 2 * r + 1
    return (c[k:, k:] - c[:-k, k:] - c[k:, :-k] + c[:-k, :-k]) / (k * k)


def local_contrast(img, r=R_DETAIL):
    """detail_check's albedo read on an image: mean |value - its (2r + 1) square average| over the mean"""
    return float(np.abs(img - box(img, r)).mean() / img.mean())


def box_down(img, k):
    h, w = img.shape[0] // k * k, img.shape[1] // k * k
    return img[:h, :w].reshape(h // k, k, w // k, k).mean((1, 3))


def local_spread(px, py, val, radius=3.0):
    """a line's darkness at points on it, each against the points of the line within radius texels: (mean |value /
    their mean - 1|, its 95th percentile, the share of points under half their neighbours: a gap in a dashed line).
    A slow change along the line (a wider line drawn lighter) does not count; dashes and dots do."""
    out = np.empty(len(px))
    for s in range(0, len(px), 1500):
        dx, dy = px[s:s + 1500, None] - px[None], py[s:s + 1500, None] - py[None]
        near = (dx * dx + dy * dy) < radius * radius
        out[s:s + 1500] = (near * val[None]).sum(1) / near.sum(1)
    dev = np.abs(val / np.maximum(out, 1e-9) - 1)
    return float(dev.mean()), float(np.percentile(dev, 95)), float(np.mean(val < 0.5 * out))


_EDGE_PTS = {}


def along_edges(img, size, tc, pts=360000):
    """the baked darkness read (bilinear, as a renderer reads it) at points right on the true cell edges, inside the patch"""
    if (size, tc) not in _EDGE_PTS:
        rng = np.random.default_rng(3926)
        u = rng.uniform(4, size - 4, pts); v = rng.uniform(4, size - 4, pts)
        on = voronoi_edge(_slice(u, v, tc)) < 0.004
        _EDGE_PTS[size, tc] = u[on], v[on]
    u, v = _EDGE_PTS[size, tc]
    return bilinear(img, u, v)


def cdf_error(d):
    """the largest gap between the measured P(d < x) and stack.LEAD_CDF, x up to a third of a cell"""
    c, k = stack.LEAD_CDF
    xs = np.linspace(0.005, 0.33, 40)
    return float(max(abs((d < x).mean() - (1 - (1 - x / c) ** k)) for x in xs))


def check_cdf():
    d = voronoi_edge(np.random.default_rng(11).uniform(0, 120, (300000, 3)))
    err = cdf_error(d)
    ok(err < 0.004, f'LEAD_CDF matches the Voronoi distance to edge (largest gap {err:.4f} to a third of a cell)')


def check_lead():
    """legacy glass (gw_blown 0): the Voronoi leading"""
    cells = stack.CELLS_PER_LENGTH
    lead = stack.LOOK['mosaic']['lead']
    span = 15.5                                                 # cells across the patch at both sizes
    stats = {}
    for res in (4096, 2048):
        tc = texel_len(res) * cells
        size = int(round(span / tc))
        for name, band in (('authored', (lead * 0.5, lead, 0.0)), ('filtered', stack.lead_band(tc))):
            fmin, fmax, tmin = band

            def dark(pu, pv):
                d = voronoi_edge(_slice(pu, pv, tc))
                return (1 - tmin) * (1 - np.clip((d - fmin) / (fmax - fmin), 0, 1))
            img = bake_box(dark, size)
            on = along_edges(img, size, tc)
            stats[res, name] = img, on
            cv = float(on.std() / on.mean())
            gap = float((on < 0.5 * np.median(on)).mean())
            print(f'  legacy lead {res} {name}: darkest {img.max():.2f}, along-edge darkness mean {on.mean():.3f} cv {cv:.2f}, '
                  f'{gap:.0%} of the edge under half its median, patch mean {img.mean():.4f}', flush=True)
        a_img, a_on = stats[res, 'authored']
        f_img, f_on = stats[res, 'filtered']
        a_cv, f_cv = a_on.std() / a_on.mean(), f_on.std() / f_on.mean()
        f_gap = (f_on < 0.5 * np.median(f_on)).mean()
        ok(a_cv > 0.25, f'legacy lead {res}: the authored leading bakes broken along its edges (cv {a_cv:.2f})')
        ok(f_cv < 0.08 and f_gap < 0.01, f'legacy lead {res}: the filtered leading bakes continuous (cv {f_cv:.2f}, '
                                         f'gaps {f_gap:.1%})')
        ok(abs(f_img.mean() / a_img.mean() - 1) < 0.04,
           f'legacy lead {res}: the same darkness on the panel ({a_img.mean():.4f} to {f_img.mean():.4f})')
        # detail_check measures at 1024 over a 7 x 7 box: the panel's mean holds; its local contrast softens a little at
        # 4096 (the line is one texel each side, not a third), more at 2048, where a cell is four texels
        k = res // 1024
        a_ref, f_ref = box_down(1 - a_img, k), box_down(1 - f_img, k)
        ca, cf = local_contrast(a_ref), local_contrast(f_ref)
        ok(abs(f_ref.mean() / a_ref.mean() - 1) < 0.01 and (res != 4096 or cf > 0.8 * ca),
           f'legacy lead {res}: detail_check\'s 1024 view keeps its mean ({a_ref.mean():.4f} to {f_ref.mean():.4f}), '
           f'local contrast {ca:.4f} to {cf:.4f}')
        ok(f_img.max() < 0.5 * a_img.max(), f'legacy lead {res}: no black speck (darkest texel {a_img.max():.2f} to '
                                            f'{f_img.max():.2f})')


# ------------------------------------------------------------------------------------------------ 4. the strand lines
def check_strands():
    n = stack.LOOK['pearl']['strands']
    for res in (4096, 2048):
        T = texel_len(res)
        for where, width in (('widest', RIBBON_WIDE), ('toward the tip', RIBBON_WIDE * 0.4)):
            across_px = (2.0 / width) * T                     # gw_across per texel
            strand_px = n * 0.5 * across_px
            size_v = int(math.ceil(2.0 / across_px)) + 8      # the whole ribbon across, plus a margin
            size_u = 220
            slope = 1 / 19.0                                  # the ribbon runs at a shallow angle to the texel rows
            rib_len = 0.9 / T                                 # ribbon length in texels (gw_along 0..1)

            def coords(pu, pv):
                across = (pv - 4 - pu * slope) * across_px - 1.0
                along = pu * math.cos(math.atan(slope)) / rib_len
                return across, along

            def line_at(pu, pv, sp):
                across, along = coords(pu, pv)
                s = (across + 1.0) * n * 0.5 + 0.28 * np.sin(along * 19.0 + across * 2.3)
                fr = s - np.floor(s)
                edge = np.minimum(fr, 1 - fr)
                inside = (np.abs(across) <= 1.0)
                return stack.strand_line(edge, sp) * inside
            imgs = {}
            for name, sp in (('authored', 0.0), ('filtered', strand_px)):
                imgs[name] = bake_box(lambda pu, pv, sp=sp: line_at(pu, pv, sp), max(size_u, size_v))
            # points on the silver lines (s integer), away from the ribbon edges
            rng = np.random.default_rng(39)
            pu = rng.uniform(6, size_u - 6, 400000); pv = rng.uniform(4, max(size_u, size_v) - 4, 400000)
            across, along = coords(pu, pv)
            s = (across + 1.0) * n * 0.5 + 0.28 * np.sin(along * 19.0 + across * 2.3)
            sel = (np.abs(s - np.round(s)) < 0.01) & (np.abs(across) < 0.9)
            res_cv = {}
            for name in ('authored', 'filtered'):
                on = bilinear(imgs[name], pu[sel], pv[sel])
                res_cv[name] = (float(on.std() / on.mean()), float(on.max() - on.min()), float(imgs[name].mean()))
                print(f'  strands {res} {where} {name}: along-line cv {res_cv[name][0]:.2f}, dot contrast '
                      f'{res_cv[name][1]:.3f}, ribbon mean {res_cv[name][2]:.4f}', flush=True)
            a, f = res_cv['authored'], res_cv['filtered']
            if where == 'widest':
                ok(a[0] > 0.2, f'strands {res} {where}: the authored lines bake as dotted rows (cv {a[0]:.2f})')
                ok(f[1] < 0.35 * a[1], f'strands {res} {where}: dot contrast along a line {a[1]:.3f} to {f[1]:.3f}')
            # near a tip the strands themselves come under a texel apart: the filtered lines meet as one even silver
            ok(f[0] < 0.12, f'strands {res} {where}: the filtered lines bake continuous (cv {f[0]:.2f})')
            ok(abs(f[2] / a[2] - 1) < 0.04, f'strands {res} {where}: the same silver on the ribbon ({a[2]:.4f} to {f[2]:.4f})')


# ------------------------------------------------------------------------------------------------ 5. the silver lattice
def _fall(d, inner, outer):
    t = np.clip((d - inner) / (outer - inner), 0.0, 1.0)
    return 1.0 - t * t * (3.0 - 2.0 * t)


def authored_grid(u, v, lattice=1.0):
    """main's _silver_grid (8c6d0ef8a), its numbers written out: what the lattice must stay with no bake footprint"""
    c = u + .021 * np.sin(u * 12.566370614)
    a, b = np.abs((c + v) - np.floor(c + v + .5)), np.abs((c - v) - np.floor(c - v + .5))
    edge, rose = np.minimum(a, b), a + b
    mask = _fall(1.0 - np.asarray(lattice, float), .36, .64)
    return (mask * np.maximum(_fall(edge, .034, .061), _fall(rose, .115, .145)),
            mask * (_fall(edge, .0, .069) + .65 * _fall(rose, .01, .16)))


def _cell_grid(n=900):
    """u over the curl's half-period (the lattice repeats there, shifted half a cell) and v over a cell, evenly"""
    u = (np.arange(n) + 0.5) / n * 0.5
    v = (np.arange(2 * n) + 0.5) / (2 * n)
    U, V = np.meshgrid(u, v, indexing='ij')
    return U.ravel(), V.ravel()


def check_grid_cover():
    """GRID_COVER against the widened lattice's own cover, and silver_grid's panel mean at every footprint"""
    G = stack.SILVER_GRID
    U, V = _cell_grid()
    c = U + G['curl'] * np.sin(U * 4 * np.pi)
    a0, b0 = np.abs((c + V) - np.floor(c + V + .5)), np.abs((c - V) - np.floor(c - V + .5))
    S = np.linspace(1.0, stack.GRID_S_MAX, 9)
    covers = {'lead': [], 'crown': []}
    for s in S:
        a, b = a0 / s, b0 / s
        edge, rose = np.minimum(a, b), a + b
        covers['lead'].append(np.maximum(_fall(edge, *G['lead']), _fall(rose, *G['junction'])).mean())
        covers['crown'].append((_fall(edge, *G['crown']) + G['crown_junction_k'] * _fall(rose, *G['crown_junction'])).mean())
    for key, tol in (('lead', 0.002), ('crown', 0.008)):
        al, be = stack.GRID_COVER[key]
        meas = np.array(covers[key])
        err = float(np.abs((al * S + be * S * S) / meas - 1).max())
        ok(err < tol, f'GRID_COVER {key}: alpha s + beta s^2 matches the widened lattice\'s cover from s 1 to '
                      f'{stack.GRID_S_MAX:g} (largest error {err:.2%}; cover {meas[0]:.4f} to {meas[-1]:.4f})')
    L0, C0 = authored_grid(U, V)
    worst = {'lead': 0.0, 'crown': 0.0}
    for wide in (0.8, 1.3, 1.9, 2.6, 3.0, 4.5, 6.0, 9.0):
        for share in (0.0, 0.35):          # a sheared atlas: du and dv not orthogonal
            px = np.array([share, 1.0, share * 0.5])
            px = px * (wide / float(stack.grid_widen(px))) ** 2
            L, C = stack.silver_grid(U, V, px=tuple(np.full(U.size, x) for x in px))
            worst['lead'] = max(worst['lead'], abs(L.mean() / L0.mean() - 1))
            worst['crown'] = max(worst['crown'], abs(C.mean() / C0.mean() - 1))
    ok(worst['lead'] < 0.003 and worst['crown'] < 0.01,
       f'silver_grid keeps the panel\'s mean at every footprint, widened 1 to {stack.GRID_S_MAX:g} times and eased to '
       f'its mean past that (largest change: lead {worst["lead"]:.2%}, crown {worst["crown"]:.2%})')
    L1, C1 = stack.silver_grid(U, V, px=(np.full(U.size, 1e-3), np.full(U.size, 1e-3), np.zeros(U.size)), min_px=0.0)
    ok(np.array_equal(L1, L0) and np.array_equal(C1, C0), 'silver_grid with LINE_MIN_PX 0 is the authored lattice exactly')


def check_grid_bake():
    """a box-filtered bake of the lattice at GL1's measured footprints (u and v at a shallow angle to the texel rows)"""
    size, ang = 160, 0.23
    ca, sa = math.cos(ang), math.sin(ang)
    for where, (du, dv) in (('taper', GRID_TAPER), ('mid-ship', GRID_MID)):
        def coords(pu, pv):
            return 3.1 + (pu * ca + pv * sa) * du, 7.4 + (pv * ca - pu * sa) * dv
        px = (du * du, dv * dv, 0.0)
        imgs = {}
        for name, fp in (('authored', None), ('filtered', px)):
            imgs[name] = bake_box(lambda pu, pv, fp=fp: stack.silver_grid(*coords(pu, pv), px=fp)[0], size)
        a_img, f_img = imgs['authored'], imgs['filtered']
        if where == 'mid-ship':
            ok(np.array_equal(a_img, f_img), 'lattice mid-ship: the filtered bake is the authored one, texel for texel')
            continue
        rng = np.random.default_rng(3926)
        pu, pv = rng.uniform(4, size - 4, 400000), rng.uniform(4, size - 4, 400000)
        u, v = coords(pu, pv)
        c = u + stack.SILVER_GRID['curl'] * np.sin(u * 4 * np.pi)
        a, b = np.abs((c + v) - np.round(c + v)), np.abs((c - v) - np.round(c - v))
        line = (np.minimum(a, b) < 0.003) & (a + b > 0.3)            # on a line, away from the crossings
        spread = {}
        for name, img in imgs.items():
            spread[name] = local_spread(pu[line], pv[line], bilinear(img, pu[line], pv[line]))
            print(f'  lattice {where} {name}: darkest {img.max():.2f}, along-line spread {spread[name][0]:.3f} (p95 '
                  f'{spread[name][1]:.3f}), {spread[name][2]:.1%} gaps, patch mean {img.mean():.4f}', flush=True)
        sa_, sf_ = spread['authored'], spread['filtered']
        ok(sa_[1] > 0.2 and sf_[0] < sa_[0] / 3 and sf_[1] < 0.1,
           f'lattice {where}: the authored lattice bakes as dashes and dots, the filtered one continuous (along-line '
           f'spread {sa_[0]:.3f} to {sf_[0]:.3f}, p95 {sa_[1]:.3f} to {sf_[1]:.3f})')
        ok(abs(f_img.mean() / a_img.mean() - 1) < 0.01,
           f'lattice {where}: the same lead on the panel ({a_img.mean():.4f} to {f_img.mean():.4f})')
        a_ref, f_ref = box_down(a_img, 4), box_down(f_img, 4)
        c_a, c_f = local_contrast(a_ref), local_contrast(f_ref)
        ok(abs(f_ref.mean() / a_ref.mean() - 1) < 0.01 and c_f > 0.8 * c_a,
           f'lattice {where}: detail_check\'s 1024 view keeps its mean ({a_ref.mean():.4f} to {f_ref.mean():.4f}), '
           f'local contrast {c_a:.4f} to {c_f:.4f}')


# ------------------------------------------------------------------------------------------------ 6. the real node graphs
class _Sock:
    def __init__(self, node, value=0.0, name=''):
        self.node, self.default_value, self.links, self.name = node, value, [], name


class _Socks(list):
    def __getitem__(self, k):
        if isinstance(k, str):
            return next(s for s in self if s.name == k)
        return list.__getitem__(self, k)


class _Node:
    INPUTS = {'ShaderNodeMath': ('a', 'b', 'c'), 'ShaderNodeMix': ('Factor', 'x1', 'x2', 'x3', 'x4', 'x5', 'A', 'B'),
              'ShaderNodeMapRange': ('Value', 'From Min', 'From Max', 'To Min', 'To Max', 'Steps'),
              'ShaderNodeAttribute': (), 'ShaderNodeSeparateXYZ': ('Vector',)}
    OUTPUTS = {'ShaderNodeMath': ('Value',), 'ShaderNodeMix': ('r0', 'r1', 'Result'), 'ShaderNodeMapRange': ('Result',),
               'ShaderNodeAttribute': ('Color', 'Vector', 'Fac', 'Alpha'), 'ShaderNodeSeparateXYZ': ('X', 'Y', 'Z')}

    def __init__(self, kind, tree):
        self.bl_idname, self.tree = kind, tree
        self.operation, self.data_type, self.blend_type = 'ADD', 'FLOAT', 'MIX'
        self.interpolation_type, self.clamp, self.attribute_name = 'LINEAR', True, ''
        self.inputs = _Socks(_Sock(self, 0.0, nm) for nm in self.INPUTS[kind])
        self.outputs = _Socks(_Sock(self, 0.0, nm) for nm in self.OUTPUTS[kind])


class _Tree:
    def __init__(self, attrs=None):
        self.nodes = self
        self.links = self
        self.attrs = attrs or {}

    def new(self, a, b=None):
        if b is None:
            return _Node(a, self)
        b.links = [a]


MATH = {'ADD': np.add, 'SUBTRACT': np.subtract, 'MULTIPLY': np.multiply, 'DIVIDE': np.divide, 'MINIMUM': np.minimum,
        'MAXIMUM': np.maximum, 'POWER': np.power, 'SINE': lambda a, b: np.sin(a), 'FRACT': lambda a, b: a - np.floor(a),
        'FLOOR': lambda a, b: np.floor(a), 'GREATER_THAN': lambda a, b: (a > b) * 1.0, 'LESS_THAN': lambda a, b: (a < b) * 1.0,
        'ROUND': lambda a, b: np.floor(a + 0.5), 'ABSOLUTE': lambda a, b: np.abs(a),
        'SQRT': lambda a, b: np.sqrt(np.maximum(a, 0.0))}


def _eval(sock, memo):
    """the value of a socket of the fake tree, as Cycles' SVM computes it (math, smoothstep or clamped linear map range,
    geometry attributes, separate XYZ)"""
    if sock.links:
        return _eval(sock.links[0], memo)
    if hasattr(sock, 'array'):
        return sock.array
    nd = sock.node
    if nd is None or any(sock is s for s in nd.inputs):
        return np.asarray(sock.default_value, float)
    key = id(sock)
    if key not in memo:
        kind = nd.bl_idname
        if kind == 'ShaderNodeMath':
            memo[key] = MATH[nd.operation](_eval(nd.inputs[0], memo), _eval(nd.inputs[1], memo))
        elif kind == 'ShaderNodeMapRange':
            x, f0, f1, t0, t1 = (_eval(nd.inputs[i], memo) for i in range(5))
            f = (x - f0) / (f1 - f0)
            if nd.interpolation_type == 'SMOOTHSTEP':
                f = np.clip(f, 0.0, 1.0); f = f * f * (3.0 - 2.0 * f)
            elif nd.interpolation_type == 'LINEAR' and nd.clamp:
                f = np.clip(f, 0.0, 1.0)
            else:
                raise ValueError('map range ' + nd.interpolation_type)
            memo[key] = t0 + f * (t1 - t0)
        elif kind == 'ShaderNodeAttribute':
            memo[key] = np.asarray(nd.tree.attrs[nd.attribute_name], float)
        elif kind == 'ShaderNodeSeparateXYZ':
            memo[key] = _eval(nd.inputs[0], memo)[..., 'XYZ'.index(sock.name)]
        else:
            raise ValueError('the evaluator does not run ' + kind)
    return memo[key]


def _source(array):
    s = _Sock(None)
    s.array = array
    return s


def check_graph():
    rng = np.random.default_rng(1)
    across = rng.uniform(-1, 1, 20000); along = rng.uniform(0, 1, 20000)
    px = np.concatenate([np.zeros(5000), rng.uniform(0, 0.3, 15000)])
    n = stack.LOOK['pearl']['strands']
    for use_px in (False, True):
        t = _Tree()
        src = [_source(arr) for arr in (across, along, px)]
        _, _, line = stack.strands(t, src[0], src[1], px=src[2] if use_px else None)
        got = _eval(line, {})
        s = (across + 1.0) * n * 0.5 + 0.28 * np.sin(along * 19.0 + across * 2.3)
        fr = s - np.floor(s)
        want = stack.strand_line(np.minimum(fr, 1 - fr), (n * 0.5 * px) if use_px else 0.0)
        err = float(np.abs(got - want).max())
        ok(err < 1e-9, f'strands() graph {"with" if use_px else "without"} the footprint equals strand_line (max error {err:.1e})')
    # the silver lattice: footprints from none (a review material) through mid-ship and taper to past GRID_S_MAX
    N = 30000
    u, v = rng.uniform(-20, 40, N), rng.uniform(-12, 12, N)
    lat = np.concatenate([np.ones(N - 6000), rng.uniform(0, 1, 6000)])
    g = np.concatenate([np.zeros(3000), rng.uniform(0.02, 0.6, N - 3000)])
    share = rng.uniform(0, 1, N)
    fp = np.stack([(g * share) ** 2, g * g, rng.uniform(0, 1, N) * g * g * share], 1)
    attrs = dict(gw_along_cell=u, gw_around_cell=v, gw_lattice=lat)
    want_a = authored_grid(u, v, lat)
    kit_min = stack.LINE_MIN_PX
    for label, use_fp, min_px in (('no footprint', False, kit_min), ('the footprint', True, kit_min),
                                  ('the footprint and LINE_MIN_PX 0', True, 0.0)):
        stack.LINE_MIN_PX = min_px
        try:
            lead, crown = stack._silver_grid(_Tree(attrs), px=_source(fp) if use_fp else None)
        finally:
            stack.LINE_MIN_PX = kit_min
        got = _eval(lead, {}), _eval(crown, {})
        want = stack.silver_grid(u, v, lat, px=fp.T if use_fp else None, min_px=min_px)
        err = max(float(np.abs(x - y).max()) for x, y in zip(got, want))
        ok(err < 1e-9, f'_silver_grid() graph with {label} equals silver_grid (max error {err:.1e})')
        if not use_fp or min_px == 0.0:
            err = max(float(np.abs(x - y).max()) for x, y in zip(got, want_a))
            ok(err < 1e-12, f'_silver_grid() graph with {label} is main\'s authored lattice (max error {err:.1e})')
    src_text = (HERE / 'stack.py').read_text(encoding='utf-8')
    ok('lead_band(bake_footprint(c)[0] * cells_per_length(), lead_w)' in src_text
       and 'lead.inputs[1].default_value, lead.inputs[2].default_value, lead.inputs[3].default_value = band' in src_text,
       'surface_layers sets the legacy mosaic lead MapRange from lead_band and the bake footprint')
    ok("strands(nt, across, along, px=_attr(nt, px_attr).outputs['Fac'] if px_attr else None)" in src_text,
       'surface_layers feeds the footprint attribute to the pearl and lance strands')
    ok('grid_px = bake_footprint(c)[2]' in src_text
       and "px=_attr(nt, grid_px).outputs['Vector'] if grid_px else None)" in src_text,
       'surface_layers feeds the lattice footprint attribute to the blown glass\'s silver lattice')
    detail_text = (REPO / 'tools' / 'recipe' / 'detail_check.py').read_text(encoding='utf-8')
    ok('def measure(job, cell, r=3' in detail_text, f'detail_check still reads local contrast over a 7 x 7 box (r = {R_DETAIL})')


# ------------------------------------------------------------------------------------------------ 7. Cycles bakes, a plane
def _bl_across(x, y):
    """gw_across on the Blender test plane: a GL1-wide ribbon crossing it at a shallow slope (x, y from its corner)"""
    return (y - 0.15 * RIBBON_WIDE - 0.06 * x) / (RIBBON_WIDE / 2) - 1


def check_blender():
    """128 x 128 CPU bakes of the real zone graphs through paint_stack (authored with LINE_MIN_PX 0, then filtered) on a
    plane: legacy glass (gw_blown 0, no lattice) and pearl"""
    import bpy
    sys.path.insert(0, str(HERE.parent / 'shared'))
    import paint_stack as ps
    ps.use(stack) if hasattr(ps, 'use') else None
    sc = bpy.context.scene
    sc.render.engine = 'CYCLES'; sc.cycles.device = 'CPU'; sc.cycles.samples = 16
    RES = 128
    SIDE = RES * texel_len(4096)                    # a square patch at GL1's 4096 texel, about 15 cells across
    out = {}
    kit_min = stack.LINE_MIN_PX
    for zone in ('gw_mosaic', 'gw_pearl'):
        for name, min_px in (('authored', 0.0), ('filtered', kit_min)):
            for o in list(bpy.data.objects):
                bpy.data.objects.remove(o)
            me = bpy.data.meshes.new('T_H_bake')
            k = 48
            xs = np.linspace(0, SIDE, k + 1)
            verts = [(x + 3.1, y + 1.7, 0.4 * x) for y in xs for x in xs]
            faces = [(j * (k + 1) + i, j * (k + 1) + i + 1, (j + 1) * (k + 1) + i + 1, (j + 1) * (k + 1) + i)
                     for j in range(k) for i in range(k)]
            me.from_pydata(verts, [], faces); me.update()
            uv = me.uv_layers.new(name='UVMap')
            for lp in me.loops:
                x, y, _ = verts[lp.vertex_index]
                uv.data[lp.index].uv = ((x - 3.1) / SIDE, (y - 1.7) / SIDE)
            vals = dict(gw_glow=1.0, gw_blown=0.0, gw_smooth=0.0, gw_knot=0.0)
            for nm, v in vals.items():
                me.attributes.new(nm, 'FLOAT', 'POINT').data.foreach_set('value', [v] * len(verts))
            tint = me.attributes.new('gw_tint', 'FLOAT_COLOR', 'POINT')
            tint.data.foreach_set('color', [0.9, 0.6, 0.1, 1.0] * len(verts))
            me.attributes.new('gw_across', 'FLOAT', 'POINT').data.foreach_set(
                'value', [_bl_across(v[0] - 3.1, v[1] - 1.7) for v in verts])
            me.attributes.new('gw_along', 'FLOAT', 'POINT').data.foreach_set('value', [(v[0] - 3.1) / 0.9 for v in verts])
            ob = bpy.data.objects.new('T_H_bake', me); sc.collection.objects.link(ob)
            masks = ps.new_image('T_H_masks', RES, colour=False, fill=(1, 0, 1, 1))
            stack.LINE_MIN_PX = min_px
            m = bpy.data.materials.new(f'{zone}_{name}'); m.use_nodes = True; nt = m.node_tree; nt.nodes.clear()
            outn = nt.nodes.new('ShaderNodeOutputMaterial'); em = nt.nodes.new('ShaderNodeEmission')
            nt.links.new(em.outputs[0], outn.inputs[0])
            c = ps.Ctx(nt, masks, stack.SCALE)
            layers = stack.surface_layers(c, zone, {})
            if zone == 'gw_mosaic':
                nt.links.new(layers[4], em.inputs['Color'])            # the glow the emission atlas bakes
            else:
                mv = layers[3]                                         # metal 0.65 + 0.35 line: the dotted rows' cause
                nt.links.new(mv, em.inputs['Color'])
            me.materials.append(m)
            im = ps.new_image(f'{zone}_{name}_out', RES, colour=False)
            tn = nt.nodes.new('ShaderNodeTexImage'); tn.image = im; nt.nodes.active = tn
            bpy.ops.object.select_all(action='DESELECT'); ob.select_set(True); bpy.context.view_layer.objects.active = ob
            sc.render.bake.margin = 0
            bpy.ops.object.bake(type='EMIT')
            px = np.array(im.pixels[:]).reshape(RES, RES, 4)[4:-4, 4:-4, 0]
            out[zone, name] = px
            stack.LINE_MIN_PX = kit_min
    # the texels whose centre lies within a third of a texel of a strand line's centre (the plane's own geometry)
    t = (np.arange(RES) + 0.5) / RES * SIDE
    X, Y = np.meshgrid(t, t)
    across = _bl_across(X, Y)
    s = (across + 1.0) * stack.LOOK['pearl']['strands'] * 0.5 + 0.28 * np.sin(X / 0.9 * 19.0 + across * 2.3)
    strand_px = stack.LOOK['pearl']['strands'] * 0.5 * (2.0 / RIBBON_WIDE) * (SIDE / RES)
    on_line = ((np.abs(s - np.round(s)) < strand_px / 3) & (np.abs(across) < 0.9))[4:-4, 4:-4]
    for zone, label in (('gw_mosaic', 'glow'), ('gw_pearl', 'metal')):
        a, f = out[zone, 'authored'], out[zone, 'filtered']
        ok(abs(f.mean() / a.mean() - 1) < 0.05, f'blender plane {zone}: the filtered bake keeps the mean {label} '
                                                 f'({a.mean():.4f} to {f.mean():.4f})')
        if zone == 'gw_mosaic':
            a_d, f_d = 1 - a / np.percentile(a, 95), 1 - f / np.percentile(f, 95)
            print(f'  blender plane legacy {zone}: strongest lead texel {a_d.max():.2f} authored, {f_d.max():.2f} filtered',
                  flush=True)
            ok(f_d.max() < 0.6 * a_d.max(), f'blender plane legacy {zone} (gw_blown 0): no black speck in the baked glow '
                                             f'(strongest lead texel {a_d.max():.2f} to {f_d.max():.2f})')
        else:
            la, lf = (a[on_line] - 0.65) / 0.35, (f[on_line] - 0.65) / 0.35
            ca, cf = la.std() / la.mean(), lf.std() / lf.mean()
            print(f'  blender plane {zone}: {on_line.sum()} line texels, cv {ca:.2f} authored, {cf:.2f} filtered', flush=True)
            ok(ca > 0.25 and cf < 0.6 * ca, f'blender plane {zone}: the baked metal line goes from dotted to continuous '
                                             f'(cv {ca:.2f} to {cf:.2f})')
    check_blender_cdf(bpy, sc)


def check_blender_cdf(bpy, sc):
    """LEAD_CDF on Cycles' own Voronoi: one point sample per texel of the distance to edge over a plane 30 cells wide"""
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o)
    size, side = 256, 30.0
    o_, u_, v_ = np.array([3.3, 7.1, 1.9]), np.array([1.0, 0.0, 0.37]), np.array([0.0, 1.0, 0.23])
    me = bpy.data.meshes.new('T_cdf')
    me.from_pydata([tuple(o_), tuple(o_ + side * u_), tuple(o_ + side * (u_ + v_)), tuple(o_ + side * v_)], [], [(0, 1, 2, 3)])
    me.update()
    uv = me.uv_layers.new(name='UVMap')
    for lp, q in zip(me.loops, ((0, 0), (1, 0), (1, 1), (0, 1))):
        uv.data[lp.index].uv = q
    ob = bpy.data.objects.new('T_cdf', me); sc.collection.objects.link(ob)
    m = bpy.data.materials.new('T_cdf'); m.use_nodes = True; nt = m.node_tree; nt.nodes.clear()
    outn = nt.nodes.new('ShaderNodeOutputMaterial'); em = nt.nodes.new('ShaderNodeEmission')
    vo = nt.nodes.new('ShaderNodeTexVoronoi'); vo.voronoi_dimensions = '3D'; vo.feature = 'DISTANCE_TO_EDGE'
    vo.inputs['Scale'].default_value = 1.0
    nt.links.new(nt.nodes.new('ShaderNodeTexCoord').outputs['Object'], vo.inputs['Vector'])
    nt.links.new(vo.outputs['Distance'], em.inputs['Color']); nt.links.new(em.outputs[0], outn.inputs[0])
    me.materials.append(m)
    im = bpy.data.images.new('T_cdf_out', size, size, float_buffer=True); im.colorspace_settings.name = 'Non-Color'
    tn = nt.nodes.new('ShaderNodeTexImage'); tn.image = im; nt.nodes.active = tn
    bpy.ops.object.select_all(action='DESELECT'); ob.select_set(True); bpy.context.view_layer.objects.active = ob
    samples = sc.cycles.samples
    sc.cycles.samples = 1
    bpy.ops.object.bake(type='EMIT')
    sc.cycles.samples = samples
    d = np.array(im.pixels[:]).reshape(size, size, 4)[..., 0].ravel()
    err = cdf_error(d)
    ok(err < 0.012, f'blender: LEAD_CDF matches Cycles\' own Voronoi distance to edge (largest gap {err:.4f}, '
                    f'{d.size} point samples)')


# ------------------------------------------------------------------------------------------------ 8. Cycles bakes, GL1 itself
PROD_SHIP, PROD_RES, CROP, PROD_SAMPLES = 'ithar_GL1', 4096, 128, 64


class _Production:
    """the real GL1 sheet built, its hull atlas unwrapped at PROD_RES and joined as paint_stack.run does, and CROP x CROP
    windows of that atlas baked through paint_stack.zone_material (a crop UV is the atlas's own texels shifted, so the bake
    footprint reads the same texel)"""

    def __init__(self, bpy):
        self.bpy = bpy
        bpy.ops.wm.read_factory_settings(use_empty=True)
        for p in (REPO / 'tools' / 'blender' / 'r209', HERE.parent / 'shared', REPO / 'tools' / 'recipe'):
            if str(p) not in sys.path:
                sys.path.insert(0, str(p))
        os.environ['R209_SHIP'] = str(REPO / 'tools' / 'recipe' / 'ships' / f'{PROD_SHIP}.json')
        import sheet_hull
        import paint_stack as ps
        self.ps = ps
        ship = sheet_hull.load_ship()
        sheet_hull.build_geometry()          # the sheet calls identity.apply_ribbons on its mosaic core
        ps.use(stack)
        sc = self.sc = bpy.context.scene
        self.core = (sc.objects.get(sc['r209_sheet'] + '_weave_crystal')
                     or sc.objects[sc['r209_sheet'] + '_mosaic_core'])
        H = ps.split()[0]
        ps.unwrap(H, .0003, getattr(stack, 'UV_PAD_PX', 0), PROD_RES)
        self.J = J = ps.bake_copy(H, f'{ship["cell"]}_H_bake', getattr(stack, 'ZONE_BY_KIND', None), None,
                                  getattr(stack, 'authored_panel_mesh', None))
        for o in bpy.data.objects:
            if o is not J:
                o.hide_render = True
        sc.render.engine = 'CYCLES'; sc.cycles.device = 'CPU'; sc.cycles.samples = PROD_SAMPLES
        sc.render.bake.margin = 0; sc.render.bake.use_clear = True
        me = self.me = J.data
        self.zones = [s.material.name for s in J.material_slots]
        uv = np.empty(len(me.loops) * 2); me.uv_layers.active.data.foreach_get('uv', uv)
        self.uv = uv.reshape(-1, 2) * PROD_RES
        me.calc_loop_triangles()
        T = len(me.loop_triangles)
        self.tv = np.empty(T * 3, np.int64); me.loop_triangles.foreach_get('vertices', self.tv)
        self.tl = np.empty(T * 3, np.int64); me.loop_triangles.foreach_get('loops', self.tl)
        self.tv, self.tl = self.tv.reshape(-1, 3), self.tl.reshape(-1, 3)
        tp = np.empty(T, np.int64); me.loop_triangles.foreach_get('polygon_index', tp)
        mi = np.empty(len(me.polygons), np.int64); me.polygons.foreach_get('material_index', mi)
        self.tzone = mi[tp]
        self.crop = me.uv_layers.new(name='crop_3926')
        me.uv_layers.active = self.crop
        self.crop.active_render = True
        self.masks = ps.new_image(f'{ship["cell"]}_H_masks', CROP, colour=False, fill=(1, 0, 1, 1))

    def values(self, name):
        a = self.me.attributes[name]
        v = np.empty(len(a.data)); a.data.foreach_get('value', v)
        return v

    def corners(self, name):
        a = self.me.attributes[name]
        return self.values(name)[self.tv if a.domain == 'POINT' else self.tl]

    def window(self, zone, key, lo, hi, cover=0.45, bin_px=32):
        """the CROP window of the atlas with the most texels of zone whose texel-weighted mean of key is in lo..hi"""
        _, area = stack._texel_grads(self.uv.ravel() / PROD_RES, self.tl, PROD_RES)
        cen = self.uv[self.tl].mean(1)
        nb = PROD_RES // bin_px
        bx = np.clip((cen[:, 0] // bin_px).astype(int), 0, nb - 1)
        by = np.clip((cen[:, 1] // bin_px).astype(int), 0, nb - 1)
        sel = self.tzone == self.zones.index(zone)
        cov = np.zeros((nb, nb)); np.add.at(cov, (by[sel], bx[sel]), area[sel])
        kw = np.zeros((nb, nb)); np.add.at(kw, (by[sel], bx[sel]), area[sel] * key[sel])
        k = CROP // bin_px
        c = np.lib.stride_tricks.sliding_window_view(cov, (k, k)).sum((2, 3))
        w = np.lib.stride_tricks.sliding_window_view(kw, (k, k)).sum((2, 3)) / np.maximum(c, 1e-9)
        good = (c >= cover * CROP * CROP) & (w >= lo) & (w <= hi)
        if not good.any():
            return None
        j, i = np.unravel_index(np.argmax(np.where(good, c, -1)), c.shape)
        return int(i * bin_px), int(j * bin_px), float(w[j, i])

    def use_window(self, x0, y0):
        self.crop.data.foreach_set('uv', ((self.uv - np.array([x0, y0])) / CROP).ravel().astype(np.float32))
        self.forget()

    def forget(self):
        for k in ('gw_px_res', 'gw_px_texel'):
            if k in self.J:
                del self.J[k]

    def _img(self, name):
        im = self.bpy.data.images.new(name, CROP, CROP, float_buffer=True)
        im.colorspace_settings.name = 'Non-Color'
        return im

    def _bake(self, mats, kind='EMIT', which=None):
        bpy = self.bpy
        im = self._img('t3926_bake')
        self.ps._target(mats, im)
        for m in mats:
            if which is not False:
                self.ps._emit_switch(m, which)
        bpy.ops.object.select_all(action='DESELECT'); self.J.select_set(True)
        bpy.context.view_layer.objects.active = self.J
        bpy.ops.object.bake(type=kind)
        a = np.array(im.pixels[:]).reshape(CROP, CROP, 4)[..., :3].copy()
        bpy.data.images.remove(im)
        return a

    def fields(self, names):
        """the zone each texel belongs to (slot index + 1) and three float attributes per texel, baked"""
        bpy = self.bpy
        mats = []
        for i, _ in enumerate(self.zones):
            m = bpy.data.materials.new(f't3926_field_{i}'); m.use_nodes = True; nt = m.node_tree; nt.nodes.clear()
            o = nt.nodes.new('ShaderNodeOutputMaterial'); e = nt.nodes.new('ShaderNodeEmission')
            cmb = nt.nodes.new('ShaderNodeCombineXYZ')
            for j, an in enumerate(names):
                at = nt.nodes.new('ShaderNodeAttribute'); at.attribute_name = an
                nt.links.new(at.outputs['Fac'], cmb.inputs[j])
            nt.links.new(cmb.outputs[0], e.inputs['Color']); nt.links.new(e.outputs[0], o.inputs[0])
            self.J.material_slots[i].material = m; mats.append(m)
        f = self._bake(mats, which=False)
        for i, m in enumerate(mats):
            e = next(n for n in m.node_tree.nodes if n.type == 'EMISSION')
            for lk in list(e.inputs['Color'].links):
                m.node_tree.links.remove(lk)
            e.inputs['Color'].default_value = (i + 1, 0, 0, 1)
        zid = self._bake(mats, which=False)[..., 0]
        return zid, f

    def bake_variant(self, min_px=None, lattice=True, blown=None, round1=False, normal=False):
        """EMIT, ALBEDO, ORM (and NORMAL) of the window through the real zone materials. min_px: LINE_MIN_PX (0 the
        authored lines); lattice False zeroes gw_lattice; blown a gw_blown to lay; round1 drops the lattice footprint, as
        PR 4071's first head did. Returns (maps, what bake_footprint printed)."""
        kit_min, real_fp = stack.LINE_MIN_PX, stack.bake_footprint
        saved = {n: self.values(n) for n in ('gw_lattice', 'gw_blown')}
        try:
            stack.LINE_MIN_PX = kit_min if min_px is None else min_px
            if round1:
                stack.bake_footprint = lambda c: real_fp(c)[:2] + (None,)
            if not lattice:
                self.me.attributes['gw_lattice'].data.foreach_set('value', np.zeros(len(saved['gw_lattice']), np.float32))
            if blown is not None:
                self.me.attributes['gw_blown'].data.foreach_set('value', np.full(len(saved['gw_blown']), blown, np.float32))
            self.forget()
            log = io.StringIO()
            mats = {}
            with contextlib.redirect_stdout(log):
                for i, z in enumerate(self.zones):
                    if z not in mats:
                        mats[z] = self.ps.zone_material(stack, z, 'H', self.masks, {}, (), None, [])
                    self.J.material_slots[i].material = mats[z]
            ml = list(mats.values())
            maps = {which: self._bake(ml, which=which) for which in ('EMIT', 'ALBEDO', 'ORM')}
            if normal:
                maps['NORMAL'] = self._bake(ml, 'NORMAL', None)
            return maps, log.getvalue()
        finally:
            stack.LINE_MIN_PX, stack.bake_footprint = kit_min, real_fp
            for n, v in saved.items():
                self.me.attributes[n].data.foreach_set('value', v.astype(np.float32))
            self.forget()


def _lum(x):
    return x @ np.array([0.2126, 0.7152, 0.0722])


def _line_points(pure, coords, test, n=600000, seed=3926):
    """random points inside the window whose four nearest texels are all of the zone and no seam crosses them, with the
    coordinates baked there (bilinear), kept where test(coords) holds: points on the painted lines"""
    rng = np.random.default_rng(seed)
    x, y = rng.uniform(2, CROP - 2, n), rng.uniform(2, CROP - 2, n)
    x0 = np.clip(np.floor(x - 0.5).astype(int), 0, CROP - 2); y0 = np.clip(np.floor(y - 0.5).astype(int), 0, CROP - 2)
    quad = [(y0, x0), (y0, x0 + 1), (y0 + 1, x0), (y0 + 1, x0 + 1)]
    keep = np.logical_and.reduce([pure[q] for q in quad])
    for ch in range(coords.shape[2]):          # a wrap or a seam inside the four texels: their bake mixes both sides
        vals = [coords[..., ch][q] for q in quad]
        keep &= (np.maximum.reduce(vals) - np.minimum.reduce(vals)) < 0.5
    c = bilinear(coords, x, y)
    keep &= test(c)
    return x[keep], y[keep]


def _isolated_dark(D, pure, thr=0.5):
    """texels darker than thr of their own unleaded glow with at most one such neighbour of eight: a dot, never a line"""
    dark = (D > thr) & pure
    p = np.pad(dark, 1)
    nb = sum(p[1 + dy:1 + dy + D.shape[0], 1 + dx:1 + dx + D.shape[1]] for dy in (-1, 0, 1) for dx in (-1, 0, 1) if dy or dx)
    return int((dark & (nb <= 1)).sum())


def _means(tag, a, f, sel, tol):
    for ch in ('EMIT', 'ALBEDO', 'ORM'):
        ma, mf = a[ch][sel].mean(0), f[ch][sel].mean(0)
        rel = float(np.max(np.abs(mf - ma) / np.maximum(ma, 1e-6)))
        ok(rel < tol, f'{tag}: the patch keeps its mean {ch.lower()} ({np.round(ma, 4).tolist()} to '
                      f'{np.round(mf, 4).tolist()}, {rel:.2%} at most)')


def _changed(a, f, sel):
    return int(np.logical_or.reduce([(np.abs(f[ch] - a[ch]).max(2) > 1e-4) for ch in ('EMIT', 'ALBEDO', 'ORM')])[sel].sum())


def check_blender_production():
    import bpy
    P = _Production(bpy)
    me = P.core.data
    blown = np.empty(len(me.vertices)); me.attributes['gw_blown'].data.foreach_get('value', blown)
    ok({'gw_lattice', 'gw_along_cell', 'gw_around_cell'} <= set(me.attributes.keys()) and bool((blown == 1.0).all()),
       f'production {PROD_SHIP}: identity.apply_ribbons laid gw_blown 1 on all {len(blown)} core vertices and the lattice '
       f'coordinates, so the Voronoi leading never draws on this glass')
    G = stack.SILVER_GRID
    lat = stack.lattice_arrays(P.uv.ravel() / PROD_RES, P.tl, PROD_RES, P.corners('gw_along_cell'), P.corners('gw_around_cell'))
    wide = stack.grid_widen(lat.T)
    grad, _ = stack._texel_grads(P.uv.ravel() / PROD_RES, P.tl, PROD_RES)
    strand_wide = np.hypot(*grad(P.corners('gw_across')).T) * stack.LOOK['pearl']['strands'] * 0.5 / stack.LOOK['pearl']['line']
    smooth = P.values('gw_smooth') if 'gw_smooth' in P.me.attributes else np.zeros(len(P.me.vertices))
    pearl_tris = P.tzone == P.zones.index('gw_pearl')
    pearl_combed = bool(pearl_tris.any() and (smooth[P.tv[pearl_tris]] > 0.99).all())
    wins = dict(taper=P.window('gw_mosaic', wide, 1.4, 9.0), mid=P.window('gw_mosaic', wide, 0.0, 0.95))
    if not pearl_combed:
        wins['pearl'] = P.window('gw_pearl', strand_wide, 2.0, 1e9)
    for name, w in wins.items():
        ok(w is not None, f'production: a {name} window of the {PROD_RES} atlas ({w})')
    if any(w is None for w in wins.values()):
        return
    glass_id = P.zones.index('gw_mosaic') + 1
    for where in ('taper', 'mid'):
        x0, y0, mean_wide = wins[where]
        P.use_window(x0, y0)
        zid, coords = P.fields(('gw_along_cell', 'gw_around_cell', 'gw_lattice'))
        pure = (np.abs(zid - glass_id) < 1e-4) & (coords[..., 2] > 0.999)
        tag = f'production {where} glass ({x0},{y0}), {int(pure.sum())} texels, lattice widened {mean_wide:.2f} times'
        authored, _ = P.bake_variant(min_px=0.0, normal=True)
        round1, _ = P.bake_variant(round1=True)
        filtered, log = P.bake_variant(normal=True)
        unleaded, _ = P.bake_variant(lattice=False)
        n_round1 = _changed(authored, round1, pure)
        ok(n_round1 == 0, f'{tag}: round 1\'s filter alone (Voronoi lead and strands) changes {n_round1} texels')
        ok(f'{P.J.name}: silver lattice widened on' in log, f'{tag}: the bake log names the lattice filter on {P.J.name}')
        ref = _lum(unleaded['EMIT'])
        dark = {k: np.where(pure, 1 - _lum(m['EMIT']) / np.maximum(ref, 1e-9), 0) for k, m in
                (('authored', authored), ('filtered', filtered))}
        inner = box(pure.astype(float), 1) > 0.999          # texels whose 3 x 3 neighbourhood is all glass
        cu, ca = (float(np.abs(e - box(e, 1))[inner].mean() / e[inner].mean()) for e in (ref, _lum(authored['EMIT'])))
        ok(ca > 3 * cu, f'{tag}: the lattice is the glass\'s dark line (glow 3 x 3 local contrast {ca:.3f} with it, '
                        f'{cu:.3f} without)')

        def on_line(c):
            u = c[:, 0] + G['curl'] * np.sin(c[:, 0] * 4 * np.pi)
            a, b = np.abs((u + c[:, 1]) - np.round(u + c[:, 1])), np.abs((u - c[:, 1]) - np.round(u - c[:, 1]))
            return (np.minimum(a, b) < 0.003) & (a + b > 0.3)
        lx, ly = _line_points(pure, coords[..., :2], on_line)
        spread, ridge, specks = {}, {}, {}
        for name, maps in (('authored', authored), ('filtered', filtered)):
            spread[name] = local_spread(lx, ly, bilinear(dark[name], lx, ly))
            nrm = maps['NORMAL'] * 2 - 1
            tilt = box(np.hypot(nrm[..., 0], nrm[..., 1]), 1)
            ridge[name] = local_spread(lx, ly, bilinear(tilt, lx, ly)) + (float(bilinear(tilt, lx, ly).mean()),)
            specks[name] = _isolated_dark(dark[name], pure)
            print(f'  {tag} {name}: along-line darkness spread {spread[name][0]:.3f} (p95 {spread[name][1]:.3f}, '
                  f'{spread[name][2]:.1%} gaps), {specks[name]} isolated dark texels, crown ridge tilt {ridge[name][3]:.3f} '
                  f'spread {ridge[name][0]:.3f} (p95 {ridge[name][1]:.3f}), {len(lx)} line points', flush=True)
        n_changed = _changed(authored, filtered, pure)
        sa, sf = spread['authored'], spread['filtered']
        if where == 'taper':
            ok(n_changed > 0.1 * pure.sum(), f'{tag}: the lattice filter changes {n_changed} texels')
            ok(sf[0] < sa[0] / 3 and sf[1] < 0.1 and sf[2] < 0.005,
               f'{tag}: the lead\'s darkness along its lines, dashes and dots to continuous (spread {sa[0]:.3f} to '
               f'{sf[0]:.3f}, p95 {sa[1]:.3f} to {sf[1]:.3f}, gaps {sa[2]:.1%} to {sf[2]:.1%})')
            ok(specks['filtered'] < specks['authored'] / 2,
               f'{tag}: isolated black specks {specks["authored"]} to {specks["filtered"]}')
            ok(ridge['filtered'][1] < ridge['authored'][1],
               f'{tag}: the crown ridge in the normal map runs more even (spread p95 {ridge["authored"][1]:.3f} to '
               f'{ridge["filtered"][1]:.3f})')
        else:
            ok(n_changed < 0.05 * pure.sum() and abs(sf[0] - sa[0]) < 0.005,
               f'{tag}: lines already a texel wide stay as they were ({n_changed} texels change, spread {sa[0]:.3f} to '
               f'{sf[0]:.3f})')
        _means(tag, authored, filtered, pure, 0.015)
        if where == 'taper':           # the same patch as legacy glass: gw_blown 0, no lattice, the Voronoi leading
            legacy_a, _ = P.bake_variant(min_px=0.0, lattice=False, blown=0.0)
            legacy_f, _ = P.bake_variant(lattice=False, blown=0.0)
            ltag = f'production legacy glass (gw_blown 0) ({x0},{y0})'
            la = np.where(pure, 1 - _lum(legacy_a['EMIT']) / np.maximum(ref, 1e-9), 0)
            lf = np.where(pure, 1 - _lum(legacy_f['EMIT']) / np.maximum(ref, 1e-9), 0)
            n_legacy = _changed(legacy_a, legacy_f, pure)
            print(f'  {ltag}: darkest lead texel {la.max():.2f} to {lf.max():.2f}, isolated dark texels '
                  f'{_isolated_dark(la, pure)} to {_isolated_dark(lf, pure)}, {n_legacy} texels change', flush=True)
            ok(n_legacy > 0.1 * pure.sum() and lf.max() < 0.75 * la.max(),
               f'{ltag}: lead_band draws the Voronoi leading a texel wide ({n_legacy} texels change, darkest lead '
               f'texel {la.max():.2f} to {lf.max():.2f})')
            _means(ltag, legacy_a, legacy_f, pure, 0.03)
    # the pearl: the strands' silver lines
    if pearl_combed:
        ok(True, f'production {PROD_SHIP} pearl: combed gw_smooth=1.0 disables sub-texel strand lines')
        return
    x0, y0, mean_wide = wins['pearl']
    P.use_window(x0, y0)
    pearl_id = P.zones.index('gw_pearl') + 1
    zid, c1 = P.fields(('gw_across', 'gw_along', 'gw_smooth'))
    _, c2 = P.fields(('gw_knot', 'gw_knot', 'gw_knot'))
    pure = np.abs(zid - pearl_id) < 1e-4
    tag = f'production pearl ({x0},{y0}), {int(pure.sum())} texels, strand line widened {mean_wide:.2f} times'
    n = stack.LOOK['pearl']['strands']

    def on_strand(c):
        across, along = c[:, 0], c[:, 1]
        s = (across + 1) * n * 0.5 + 0.28 * np.sin(along * 19 + across * 2.3)
        return (np.abs(s - np.round(s)) < 0.01) & (np.abs(across) < 0.9) & (c[:, 2] < 0.01) & (c[:, 3] < 0.01)
    lx, ly = _line_points(pure, np.concatenate([c1, c2[..., :1]], 2), on_strand)
    authored, _ = P.bake_variant(min_px=0.0)
    filtered, _ = P.bake_variant()
    pm = stack.LOOK['pearl']['metallic']
    spread = {}
    for name, maps in (('authored', authored), ('filtered', filtered)):
        line = (maps['ORM'][..., 2] - pm) / (1 - pm)
        spread[name] = local_spread(lx, ly, bilinear(line, lx, ly))
        print(f'  {tag} {name}: silver line metal along the line spread {spread[name][0]:.3f} (p95 {spread[name][1]:.3f}, '
              f'{spread[name][2]:.1%} gaps), {len(lx)} line points', flush=True)
    sa, sf = spread['authored'], spread['filtered']
    ok(sf[0] < sa[0] / 3 and sf[2] < 0.01, f'{tag}: the silver lines, dotted rows to continuous (spread {sa[0]:.3f} to '
                                            f'{sf[0]:.3f}, p95 {sa[1]:.3f} to {sf[1]:.3f}, gaps {sa[2]:.1%} to {sf[2]:.1%})')
    _means(tag, authored, filtered, pure, 0.01)


def main():
    check_footprint()
    check_lattice_footprint()
    check_widths()
    check_cdf()
    check_lead()
    check_strands()
    check_grid_cover()
    check_grid_bake()
    check_graph()
    try:
        import bpy  # noqa: F401
        in_blender = True
    except ImportError:
        in_blender = False
    if in_blender:
        check_blender()
        check_blender_production()
    else:
        print('SKIP the Cycles bakes (a plane and the production GL1 atlas) run under Blender only', flush=True)
    print(('PASS line filter self-test' if not FAILS else f'FAIL line filter self-test: {len(FAILS)} failed'), flush=True)
    return 1 if FAILS else 0


if __name__ == '__main__':
    sys.exit(main())
