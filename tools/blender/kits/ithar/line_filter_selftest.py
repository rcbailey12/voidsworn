"""Self-test for the Glasswright line filter (issue 3926: black specks on the stained glass, dotted rows on the pearl at 4096).

The bake averages the shader over each texel's own square (Cycles jitters its bake samples inside the texel). A painted line
narrower than a texel then bakes as dark as the share of the texel it covers, which changes texel by texel along the line:
the mosaic leading turns into black dashes and junction dots, the strands' silver lines into rows of dots. stack.py now draws
a line thinner than LINE_MIN_PX texels at that width, lightened to keep its darkness per unit length (line_widen, lead_band,
strand_line). This file proves, with no GPU and no Blender, at GL1's measured texel (the installed I11_37 hull atlas: 0.2201
UV per ship length):
  1. footprint_arrays reads the texel and gw_across's change per texel exactly from a mesh's UVs;
  2. the authored lead and strand line are under one texel at 4096 and at 2048, and the filtered ones are LINE_MIN_PX;
     LEAD_CDF (the share of a panel within x of the leading) matches the Voronoi field;
  3. a box-filtered bake of a 3D Voronoi slice (Blender's distance-to-edge, randomness 1) with the authored lead breaks up
     along the true cell edges, with black specks, at 4096 and 2048; with lead_band it is one continuous line, and the
     panel's mean darkness and its 1024 mean (detail_check's measure) stay the same;
  4. the same for the strand lines across a GL1 ribbon (the strands' wander included), at its widest and near a tip;
  5. the node graph strands() builds gives exactly strand_line's numbers (a small evaluator runs the real graph), and
     surface_layers feeds lead_band and the footprint attribute to the mosaic and pearl;
  6. under Blender (blender -b --factory-startup --python-exit-code 1 -P THIS_FILE): a 128 x 128 CPU Cycles bake of the
     real gw_mosaic and gw_pearl zone graphs through paint_stack, authored and filtered, shows the same change, and
     LEAD_CDF matches Cycles' own Voronoi (a few seconds, no GPU).
Run: python tools/blender/kits/ithar/line_filter_selftest.py (numpy only). Prints PASS lines and exits 1 on any FAIL.
"""
import math
import os
import sys
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import stack  # noqa: E402

FAILS = []
UV_PER_LENGTH = 0.2201          # measured: I11_37.glb hull atlas, area-weighted median (p10 0.2012, p90 0.2287)
RIBBON_WIDE = 0.028             # GL1 i8_shell ribbon at its widest, in ship lengths (W8 1.12, half 0.135..0.16 rad, r 0.9)


def ok(cond, msg):
    print(('PASS ' if cond else 'FAIL ') + msg, flush=True)
    if not cond:
        FAILS.append(msg)


def texel_len(res):
    return 1.0 / (UV_PER_LENGTH * res)


# ------------------------------------------------------------------------------------------------ 1. the footprint reader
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
    row = nv + 1
    quads = [(i * row + j, i * row + j + 1, (i + 1) * row + j + 1, (i + 1) * row + j) for i in range(nu) for j in range(nv)]
    tris = np.array([(a, b, c) for a, b, c, d in quads] + [(a, c, d) for a, b, c, d in quads])
    # one loop per triangle corner, as Blender's loop triangles index them
    loops = np.arange(tris.size).reshape(-1, 3)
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


# ------------------------------------------------------------------------------------------------ 2. widths in texels
def check_widths():
    cells = stack.CELLS_PER_LENGTH
    lead = stack.LOOK['mosaic']['lead']
    n = stack.LOOK['pearl']['strands']
    w = stack.LOOK['pearl']['line']
    for res in (4096, 2048):
        tc = texel_len(res) * cells
        b_px = lead / tc
        ok(b_px < 1.0, f'{res}: the authored lead is {b_px:.2f} texel each side of the edge (under one texel)')
        fmin, fmax, tmin = stack.lead_band(tc)
        ok(abs(fmax / tc - stack.LINE_MIN_PX) < 1e-9 and abs(fmin - fmax / 2) < 1e-12,
           f'{res}: the filtered lead is {fmax / tc:.2f} texels each side, dark core half that')
        kept = (1 - tmin) * stack.lead_cover(fmin, fmax) / stack.lead_cover(lead * 0.5, lead)
        ok(abs(kept - 1) < 1e-9, f'{res}: lightened to {1 - tmin:.3f}, the panel keeps its authored cover of lead')
        strand_px = n * 0.5 * (2.0 / RIBBON_WIDE) * texel_len(res)
        ok(w / strand_px < 1.0, f'{res}: the authored strand line is {w / strand_px:.2f} texel each side at GL1 widest ribbon')
    big = stack.lead_band(0.01)            # a texel a hundredth of a cell: the lead is 4.5 texels, untouched
    ok(big == (lead * 0.5, lead, 0.0), 'a lead already wider than LINE_MIN_PX texels keeps its authored band')
    ok(stack.lead_band(0.0) == (lead * 0.5, lead, 0.0), 'an unknown footprint keeps the authored band')
    e = np.linspace(0, 0.5, 11)
    ok(np.allclose(stack.strand_line(e, 0.0), 1 - np.minimum(e / w, 1)), 'strand_px 0 gives the authored line exactly')


# ------------------------------------------------------------------------------------------------ 3. the leading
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
    return (img[y0, x0] * (1 - tx) * (1 - ty) + img[y0, x0 + 1] * tx * (1 - ty) + img[y0 + 1, x0] * (1 - tx) * ty
            + img[y0 + 1, x0 + 1] * tx * ty)


def local_contrast(img):
    """detail_check's albedo read on an image: mean |value - its 3 x 3 average| over the mean"""
    p = np.pad(img, 1, mode='edge')
    avg = sum(p[1 + dy:1 + dy + img.shape[0], 1 + dx:1 + dx + img.shape[1]] for dy in (-1, 0, 1) for dx in (-1, 0, 1)) / 9
    return float(np.abs(img - avg).mean() / img.mean())


def box_down(img, k):
    h, w = img.shape[0] // k * k, img.shape[1] // k * k
    return img[:h, :w].reshape(h // k, k, w // k, k).mean((1, 3))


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
            print(f'  lead {res} {name}: darkest {img.max():.2f}, along-edge darkness mean {on.mean():.3f} cv {cv:.2f}, '
                  f'{gap:.0%} of the edge under half its median, patch mean {img.mean():.4f}', flush=True)
        a_img, a_on = stats[res, 'authored']
        f_img, f_on = stats[res, 'filtered']
        a_cv, f_cv = a_on.std() / a_on.mean(), f_on.std() / f_on.mean()
        a_gap, f_gap = (a_on < 0.5 * np.median(a_on)).mean(), (f_on < 0.5 * np.median(f_on)).mean()
        ok(a_cv > 0.25, f'lead {res}: the authored leading bakes broken along its edges (cv {a_cv:.2f})')
        ok(f_cv < 0.08 and f_gap < 0.01, f'lead {res}: the filtered leading bakes continuous (cv {f_cv:.2f}, gaps {f_gap:.1%})')
        ok(abs(f_img.mean() / a_img.mean() - 1) < 0.04,
           f'lead {res}: the same darkness on the panel ({a_img.mean():.4f} to {f_img.mean():.4f})')
        # detail_check measures at 1024: the panel's mean holds; its local contrast softens a little at 4096 (the line is
        # one texel each side, not a third), more at 2048, where a cell is four texels and no line can stay thin
        k = res // 1024
        a_ref, f_ref = box_down(1 - a_img, k), box_down(1 - f_img, k)
        ca, cf = local_contrast(a_ref), local_contrast(f_ref)
        ok(abs(f_ref.mean() / a_ref.mean() - 1) < 0.01 and (res != 4096 or cf > 0.8 * ca),
           f'lead {res}: detail_check\'s 1024 view keeps its mean ({a_ref.mean():.4f} to {f_ref.mean():.4f}), '
           f'local contrast {ca:.4f} to {cf:.4f}')
        ok(f_img.max() < 0.5 * a_img.max(), f'lead {res}: no black speck (darkest texel {a_img.max():.2f} to {f_img.max():.2f})')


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


# ------------------------------------------------------------------------------------------------ 5. the real node graph
class _Sock:
    def __init__(self, node, value=0.0):
        self.node, self.default_value, self.links = node, value, []


class _Socks(list):
    def __getitem__(self, k):
        if isinstance(k, str):
            return next(s for s in self if s.name == k)
        return list.__getitem__(self, k)


class _Node:
    def __init__(self, kind):
        self.bl_idname, self.operation, self.data_type, self.blend_type = kind, 'ADD', 'FLOAT', 'MIX'
        names = {'ShaderNodeMath': ('a', 'b', 'c'), 'ShaderNodeMix': ('Factor', 'x1', 'x2', 'x3', 'x4', 'x5', 'A', 'B')}[kind]
        self.inputs = _Socks(_Sock(self, 0.0) for _ in names)
        for s, nm in zip(self.inputs, names):
            s.name = nm
        out = ('Value',) if kind == 'ShaderNodeMath' else ('r0', 'r1', 'Result')
        self.outputs = _Socks(_Sock(self) for _ in out)
        for s, nm in zip(self.outputs, out):
            s.name = nm


class _Tree:
    def __init__(self):
        self.nodes = self
        self.links = self

    def new(self, a, b=None):
        if b is None:
            return _Node(a)
        b.links = [a]


MATH = {'ADD': np.add, 'SUBTRACT': np.subtract, 'MULTIPLY': np.multiply, 'DIVIDE': np.divide, 'MINIMUM': np.minimum,
        'MAXIMUM': np.maximum, 'POWER': np.power, 'SINE': lambda a, b: np.sin(a), 'FRACT': lambda a, b: a - np.floor(a),
        'FLOOR': lambda a, b: np.floor(a), 'GREATER_THAN': lambda a, b: (a > b) * 1.0, 'LESS_THAN': lambda a, b: (a < b) * 1.0}


def _eval(sock, memo):
    if sock.links:
        return _eval(sock.links[0], memo)
    if hasattr(sock, 'array'):
        return sock.array
    if sock.node is None or sock in sock.node.inputs:
        return np.asarray(sock.default_value, float)
    key = id(sock)
    if key not in memo:
        nd = sock.node
        if nd.bl_idname != 'ShaderNodeMath':
            raise ValueError('the line must be math nodes only')
        memo[key] = MATH[nd.operation](_eval(nd.inputs[0], memo), _eval(nd.inputs[1], memo))
    return memo[key]


def check_graph():
    rng = np.random.default_rng(1)
    across = rng.uniform(-1, 1, 20000); along = rng.uniform(0, 1, 20000)
    px = np.concatenate([np.zeros(5000), rng.uniform(0, 0.3, 15000)])
    n = stack.LOOK['pearl']['strands']
    for use_px in (False, True):
        t = _Tree()
        src = []
        for arr in (across, along, px):
            s = _Sock(None); s.array = arr; src.append(s)
        _, _, line = stack.strands(t, src[0], src[1], px=src[2] if use_px else None)
        got = _eval(line, {})
        s = (across + 1.0) * n * 0.5 + 0.28 * np.sin(along * 19.0 + across * 2.3)
        fr = s - np.floor(s)
        want = stack.strand_line(np.minimum(fr, 1 - fr), (n * 0.5 * px) if use_px else 0.0)
        err = float(np.abs(got - want).max())
        ok(err < 1e-9, f'strands() graph {"with" if use_px else "without"} the footprint equals strand_line (max error {err:.1e})')
    src_text = (HERE / 'stack.py').read_text(encoding='utf-8')
    ok('lead_band(bake_footprint(c)[0] * cells_per_length(), lead_w)' in src_text
       and 'lead.inputs[1].default_value, lead.inputs[2].default_value, lead.inputs[3].default_value = band' in src_text,
       'surface_layers sets the mosaic lead MapRange from lead_band and the bake footprint')
    ok("strands(nt, across, along, px=_attr(nt, px_attr).outputs['Fac'] if px_attr else None)" in src_text,
       'surface_layers feeds the footprint attribute to the pearl and lance strands')


# ------------------------------------------------------------------------------------------------ 6. a real Cycles bake
def _bl_across(x, y):
    """gw_across on the Blender test plane: a GL1-wide ribbon crossing it at a shallow slope (x, y from its corner)"""
    return (y - 0.15 * RIBBON_WIDE - 0.06 * x) / (RIBBON_WIDE / 2) - 1


def check_blender():
    """128 x 128 CPU bakes of the real zone graphs through paint_stack (authored with LINE_MIN_PX 0, then filtered)"""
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
        ok(abs(f.mean() / a.mean() - 1) < 0.05, f'blender {zone}: the filtered bake keeps the mean {label} '
                                                 f'({a.mean():.4f} to {f.mean():.4f})')
        if zone == 'gw_mosaic':
            a_d, f_d = 1 - a / np.percentile(a, 95), 1 - f / np.percentile(f, 95)
            print(f'  blender {zone}: strongest lead texel {a_d.max():.2f} authored, {f_d.max():.2f} filtered', flush=True)
            ok(f_d.max() < 0.6 * a_d.max(), f'blender {zone}: no black speck in the baked glow '
                                             f'(strongest lead texel {a_d.max():.2f} to {f_d.max():.2f})')
        else:
            la, lf = (a[on_line] - 0.65) / 0.35, (f[on_line] - 0.65) / 0.35
            ca, cf = la.std() / la.mean(), lf.std() / lf.mean()
            print(f'  blender {zone}: {on_line.sum()} line texels, cv {ca:.2f} authored, {cf:.2f} filtered', flush=True)
            ok(ca > 0.25 and cf < 0.6 * ca, f'blender {zone}: the baked metal line goes from dotted to continuous '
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


def main():
    check_footprint()
    check_widths()
    check_cdf()
    check_lead()
    check_strands()
    check_graph()
    try:
        import bpy  # noqa: F401
        in_blender = True
    except ImportError:
        in_blender = False
    if in_blender:
        check_blender()
    else:
        print('SKIP the 128 x 128 Cycles bake runs under Blender only', flush=True)
    print(('PASS line filter self-test' if not FAILS else f'FAIL line filter self-test: {len(FAILS)} failed'), flush=True)
    return 1 if FAILS else 0


if __name__ == '__main__':
    sys.exit(main())
