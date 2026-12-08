"""The Glasswright blown-glass gather (issue 2964 run 13, Ryan's Direction B "Drawn cane", Dec 6 2026 13:06 UTC).

Ryan, Dec 6 12:36 UTC, on the run 12 pilots: "I am almost want it like chorus where it comes out. Like blown glass. It
shouldn't feel glued on." Neon's design (issue 3037, contrib/neon/reviews/glasswright_blown_glass_1206.md sections 2 and 3)
picks drawn Venetian cane: one continuous gather per body whose pearl canes spiral and pull to points, opening in meniscus
coves onto a marbled jewel core, with the bridges, the bow lances and the turret necks drawn out of the same glass.

How: every part of the gather is a signed distance field (a pod with its canes, a bridge arch, a drawn neck, a fluted lance
or barrel). The parts are joined with a smooth minimum, so each join is a fillet the way molten glass wets a join, never a
crease or a plug. One surface is meshed from the joined field by surface nets (quads, one manifold) and only then split into
the sheet's named pieces, with shared boundary vertices and shading normals taken from the whole gather. The turret neck is
cut on a level ring round its own yaw axis, a surface of revolution, so the turning crown meets the fixed collar at any aim.

Everything here is numpy plus Blender's own mesh API: the PC's Blender runs it unchanged.
"""
import math

import numpy as np

TAU = 2 * math.pi


# ------------------------------------------------------------------------------------------------------------- field maths
def smin(a, b, k):
    """polynomial smooth minimum: a fillet of about k where two surfaces meet"""
    if np.ndim(k) == 0 and k <= 0:
        return np.minimum(a, b)
    h = np.clip(0.5 + 0.5 * (b - a) / np.maximum(k, 1e-9), 0.0, 1.0)
    return b + (a - b) * h - k * h * (1.0 - h)


def smax(a, b, k):
    return -smin(-a, -b, k)


def ease(t):
    t = np.clip(t, 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


class Polyline:
    """a drawn tube along a polyline, radius r(t) and an elliptical section (wide across, flat up), t 0..1 along it"""

    def __init__(self, points, radius, flat=1.0, up=(0.0, 0.0, 1.0)):
        self.p = np.asarray(points, dtype=np.float64)
        seg = np.diff(self.p, axis=0)
        self.len = np.linalg.norm(seg, axis=1)
        self.t0 = np.concatenate([[0.0], np.cumsum(self.len)]) / max(1e-9, self.len.sum())
        self.radius, self.flat = radius, flat
        self.up = np.asarray(up, dtype=np.float64)
        lo = self.p.min(axis=0); hi = self.p.max(axis=0)
        self.box = (lo, hi)

    def eval(self, P):
        """(distance, t along, across -1..1 round the section, height in the section) for points P (n, 3)"""
        best = np.full(len(P), np.inf); bt = np.zeros(len(P)); bw = np.zeros(len(P)); bu = np.zeros(len(P))
        for i in range(len(self.p) - 1):
            a, b = self.p[i], self.p[i + 1]
            ab = b - a
            L2 = float(ab @ ab)
            s = np.clip(((P - a) @ ab) / L2, 0.0, 1.0)
            q = a + s[:, None] * ab
            o = P - q
            T = ab / math.sqrt(L2)
            U = self.up - T * float(self.up @ T); nu = np.linalg.norm(U)
            U = U / nu if nu > 1e-6 else np.array([1.0, 0.0, 0.0])
            W = np.cross(T, U)
            ow, ou = o @ W, o @ U
            t = self.t0[i] + s * (self.t0[i + 1] - self.t0[i])
            r = self.radius(t)
            rw, ru = r, r * self.flat
            e = np.sqrt((ow / rw) ** 2 + (ou / ru) ** 2)
            dp = (e - 1.0) * np.minimum(rw, ru)
            # past either end the tube is capped flat (a capped cylinder): the along offset counts too
            past = np.abs(o @ T)
            d = np.where(past > 1e-7, np.hypot(np.maximum(dp, 0.0), past), dp)
            take = d < best
            best = np.where(take, d, best); bt = np.where(take, t, bt)
            ang = np.arctan2(ou / ru, ow / rw)
            bw = np.where(take, np.cos(ang), bw); bu = np.where(take, np.sin(ang), bu)
        return best, bt, bw, bu


def spline(points, steps):
    """Catmull-Rom through the points"""
    pts = [np.asarray(p, dtype=np.float64) for p in points]
    pts = [pts[0] * 2 - pts[1]] + pts + [pts[-1] * 2 - pts[-2]]
    out = []
    for i in range(1, len(pts) - 2):
        p0, p1, p2, p3 = pts[i - 1:i + 3]
        for k in range(steps):
            t = k / steps
            out.append(0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t +
                              (-p0 + 3 * p1 - 3 * p2 + p3) * t * t * t))
    out.append(pts[-2])
    return np.array(out)


# ------------------------------------------------------------------------------------------------------------ surface nets
def surface_nets(field, lo, hi, h, slab=24):
    """mesh the zero set of field(P (n,3)) -> d over the box lo..hi at spacing h; returns (verts (n,3), quads (m,4)).
    Naive surface nets: one vertex per crossed cell (the mean of its edge crossings), one quad per crossed grid edge."""
    lo = np.asarray(lo, dtype=np.float64); hi = np.asarray(hi, dtype=np.float64)
    n = np.ceil((hi - lo) / h).astype(int) + 1
    nx, ny, nz = (int(v) for v in n)
    # a coarse pass first (every third point); the full field is evaluated only in the band near the surface
    C = 3
    cx, cy, cz = (nx + C - 1) // C + 1, (ny + C - 1) // C + 1, (nz + C - 1) // C + 1
    gx, gy, gz = np.meshgrid(lo[0] + C * h * np.arange(cx), lo[1] + C * h * np.arange(cy), lo[2] + C * h * np.arange(cz),
                             indexing='ij')
    coarse = field(np.stack([gx.ravel(), gy.ravel(), gz.ravel()], axis=1)).reshape(cx, cy, cz).astype(np.float32)
    band = 2.5 * C * h
    F = np.empty((nx, ny, nz), dtype=np.float32)
    ys = lo[1] + h * np.arange(ny); zs = lo[2] + h * np.arange(nz)
    jy = np.clip(np.rint(np.arange(ny) / C).astype(int), 0, cy - 1); kz = np.clip(np.rint(np.arange(nz) / C).astype(int), 0, cz - 1)
    for i0 in range(0, nx, slab):
        i1 = min(nx, i0 + slab)
        ix = np.clip(np.rint(np.arange(i0, i1) / C).astype(int), 0, cx - 1)
        guess = coarse[np.ix_(ix, jy, kz)]
        near = np.abs(guess) < band
        idx = np.argwhere(near)
        P = np.stack([lo[0] + h * (idx[:, 0] + i0), ys[idx[:, 1]], zs[idx[:, 2]]], axis=1)
        out = guess.copy()
        if len(P):
            out[near] = field(P)
        F[i0:i1] = out
    inside = F < 0
    cell_sum = {}
    acc = np.zeros((nx - 1, ny - 1, nz - 1, 3), dtype=np.float32)
    cnt = np.zeros((nx - 1, ny - 1, nz - 1), dtype=np.int16)
    edges = []
    for axis in range(3):
        sl0 = [slice(None)] * 3; sl1 = [slice(None)] * 3
        sl0[axis] = slice(0, -1); sl1[axis] = slice(1, None)
        cross = inside[tuple(sl0)] != inside[tuple(sl1)]
        idx = np.argwhere(cross)
        f0 = F[tuple(sl0)][cross].astype(np.float64); f1 = F[tuple(sl1)][cross].astype(np.float64)
        t = f0 / (f0 - f1)
        pos = idx.astype(np.float64)
        pos[:, axis] += t
        # the up to four cells that share this edge
        o1, o2 = [a for a in range(3) if a != axis]
        for d1 in (0, -1):
            for d2 in (0, -1):
                c = idx.copy(); c[:, o1] += d1; c[:, o2] += d2
                ok = (c[:, o1] >= 0) & (c[:, o2] >= 0) & (c[:, o1] < n[o1] - 1) & (c[:, o2] < n[o2] - 1) & (c[:, axis] < n[axis] - 1)
                cc = c[ok]
                np.add.at(acc, (cc[:, 0], cc[:, 1], cc[:, 2]), pos[ok].astype(np.float32))
                np.add.at(cnt, (cc[:, 0], cc[:, 1], cc[:, 2]), 1)
        inner = (idx[:, o1] > 0) & (idx[:, o2] > 0) & (idx[:, o1] < n[o1] - 1) & (idx[:, o2] < n[o2] - 1)
        flip = inside[tuple(sl0)][cross]
        edges.append((axis, o1, o2, idx[inner], flip[inner]))
    active = cnt > 0
    vid = np.full(active.shape, -1, dtype=np.int64)
    cells = np.argwhere(active)
    vid[active] = np.arange(len(cells))
    verts = lo + h * (acc[active] / cnt[active][:, None]).astype(np.float64)
    quads = []
    for axis, o1, o2, idx, flip in edges:
        def cell(d1, d2):
            c = idx.copy(); c[:, o1] += d1; c[:, o2] += d2
            return vid[c[:, 0], c[:, 1], c[:, 2]]
        a, b, c, d = cell(-1, -1), cell(0, -1), cell(0, 0), cell(-1, 0)
        q = np.stack([a, b, c, d], axis=1)
        # orient outward: the quad's winding follows the edge from inside to outside
        rev = np.where(flip, False, True)
        if axis == 1:
            rev = ~rev
        q[rev] = q[rev][:, ::-1]
        quads.append(q)
    quads = np.concatenate(quads)
    quads = quads[(quads >= 0).all(axis=1)]
    return verts, quads


def project(field, verts, h, steps=1):
    """pull net vertices onto the zero set along the field's gradient (forward differences, at most half a cell a step)"""
    v = verts.copy()
    e = 0.25 * h
    for _ in range(steps):
        d = field(v)
        g = np.stack([field(v + np.array([e, 0, 0])) - d, field(v + np.array([0, e, 0])) - d,
                      field(v + np.array([0, 0, e])) - d], axis=1) / e
        gl = np.maximum(np.linalg.norm(g, axis=1), 1e-6)
        step = np.clip(d / gl, -0.5 * h, 0.5 * h)
        v = v - (step / gl)[:, None] * g
    return v


def relax(verts, quads, iters=2, keep=0.5):
    """a gentle Laplacian pass over the net (it is a little stepped at grazing slopes)"""
    n = len(verts)
    v = verts.copy()
    a = np.concatenate([quads[:, 0], quads[:, 1], quads[:, 2], quads[:, 3]])
    b = np.concatenate([quads[:, 1], quads[:, 2], quads[:, 3], quads[:, 0]])
    for _ in range(iters):
        s = np.zeros_like(v); c = np.zeros(n)
        np.add.at(s, a, v[b]); np.add.at(c, a, 1)
        np.add.at(s, b, v[a]); np.add.at(c, b, 1)
        m = s / np.maximum(c, 1)[:, None]
        v = keep * v + (1 - keep) * m
    return v


# ---------------------------------------------------------------------------------------------------------------- the canes
class Canes:
    """n drawn canes round a body. Neighbours sway in opposite senses and swell and thin out of step, so between them the
    pearl opens in long lens-shaped coves onto the core and closes again where they press together (Murano cane work)."""

    def __init__(self, n, twist, start=0.0, sway=0.20, sway_f=0.85, swell=0.30, swell_f=0.9, seed=0.0, calm=None, fill=1.0):
        self.n, self.twist, self.start, self.fill = n, twist, start, fill
        self.sway, self.sway_f, self.swell, self.swell_f, self.seed = sway, sway_f, swell, swell_f, seed
        self.calm = calm or (lambda x: np.zeros_like(x))     # 0..1: canes even out and close up (toward a drawn point)

    def _cane(self, x, k, base, calm, step):
        """centre angle and half width of cane k (unwrapped index) at x"""
        # sway sign and phase from the wrapped cane index: on an odd cane count the unwrapped k gave one cane two different
        # sways either side of atan2's +-pi wrap, which tore the canes apart along that meridian (Neon r13c, Artoo 759bbcd1)
        kw = k % self.n
        sign = np.where(kw % 2 == 0, 1.0, -1.0)
        ph = kw.astype(np.float64)
        centre = base + k * step + (1 - calm) * self.sway * sign * np.sin(self.sway_f * x + 1.7 * ph + self.seed)
        width = 0.5 * step * (self.fill + (1 - self.fill) * calm) * (1.0 + (1 - calm) * self.swell * np.sin(self.swell_f * x + 2.3 * ph + 0.6 * self.seed)
                              + 0.16 * calm)
        return centre, width

    def gap(self, x, a):
        """(cove index, depth 0..1, span): which cove between two canes the point is in, how far from its pearl lips (0 at a
        cane edge, 1 in the middle of the cove) and the cove's angular width there; points on a cane get depth 0, span TAU"""
        step = TAU / self.n
        calm = self.calm(x)
        base = self.start + self.twist(x)
        k0 = np.floor((a - base) / step).astype(np.int64)
        idx = np.zeros(x.shape, dtype=np.int64); depth = np.zeros(x.shape); span = np.full(x.shape, TAU)
        for dk in (-2, -1, 0, 1):
            k = k0 + dk
            c1, w1 = self._cane(x, k, base, calm, step)
            c2, w2 = self._cane(x, k + 1, base, calm, step)
            e1, e2 = c1 + w1, c2 - w2
            inside = (a >= e1) & (a <= e2) & (e2 > e1)
            t = 1.0 - np.abs(2.0 * (a - 0.5 * (e1 + e2)) / np.maximum(e2 - e1, 1e-6))
            idx = np.where(inside, k % self.n, idx); depth = np.where(inside, np.clip(t, 0, 1), depth)
            span = np.where(inside, e2 - e1, span)
        return idx, depth, span

    def nearest(self, x, a):
        """(cover 0..1, across -1..1 on the nearest cane, cane index): cover is the cane's rounded height share"""
        step = TAU / self.n
        calm = self.calm(x)
        base = self.start + self.twist(x)
        u = (a - base) / step
        k0 = np.floor(u).astype(np.int64)
        best_c = np.full(x.shape, -1.0); best_s = np.full(x.shape, -9.0); best_u = np.zeros(x.shape); best_k = np.zeros(x.shape, dtype=np.int64)
        for dk in (-1, 0, 1, 2):
            k = k0 + dk
            centre, width = self._cane(x, k, base, calm, step)
            uu = (a - centre) / width
            cover = np.sqrt(np.clip(1.0 - uu * uu, 0.0, 1.0)) ** 0.55
            score = cover - 1e-4 * np.abs(uu)        # in a cove every cover is 0: the nearer cane edge owns the point
            take = score > best_s
            best_s = np.where(take, score, best_s)
            best_c = np.where(take, cover, best_c); best_u = np.where(take, uu, best_u); best_k = np.where(take, k % self.n, best_k)
        return best_c, np.clip(best_u, -1.0, 1.0), best_k


class Pod:
    """one blown pod: an elliptical body round an axis along x with canes in its skin, a rounded stern and a bow drawn into
    a fluted lance that ends in a rolled mouth (the Iris sits in it). Distances in sheet units."""

    def __init__(self, yc, zc, radius, x0, x1, canes, mouth, lance_r, squash=0.86, crest=0.035, cove=0.115,
                 lance_from=None, flutes=9, stern_round=0.35, pocket=0.34, meniscus=0.024, fuse=0.085):
        self.yc, self.zc, self.radius, self.x0, self.x1 = yc, zc, radius, x0, x1
        self.canes, self.mouth, self.lance_r, self.squash = canes, mouth, lance_r, squash
        self.crest, self.cove, self.flutes, self.stern_round, self.pocket = crest, cove, flutes, stern_round, pocket
        self.meniscus, self.fuse = meniscus, fuse
        self.lance_from = lance_from if lance_from is not None else x1 - 1.6

    def polar(self, P):
        dy = P[:, 1] - self.yc
        # the drawn lance is a round barrel: the pod's squash eases out from lance_from, so the bore keeps a real wall
        sq = self.squash + (1.0 - self.squash) * ease((P[:, 0] - self.lance_from) / 1.2)
        dz = (P[:, 2] - self.zc) / sq
        return np.hypot(dy, dz), np.arctan2(dz, dy)

    def base_r(self, x):
        """the body's radius at x: the sheet's own profile, drawn from lance_from into the lance barrel out to the mouth"""
        if not hasattr(self, '_rtab'):
            xs = np.linspace(self.x0 - 0.5, self.mouth[0] + 0.5, 1600)
            self._rtab = (xs, np.array([self.radius(min(self.x1, max(self.x0, v))) for v in xs]))
        body = np.interp(x, *self._rtab)
        t = ease((x - self.lance_from) / (self.x1 - self.lance_from))
        return np.maximum(body * (1 - t) + self.lance_r * t, np.where(t > 0, self.lance_r, 0.0))

    def relief(self, x, a):
        """(radial relief, cover, across, cane): canes stand crest above the body line, coves sink cove below it"""
        cover, across, k = self.canes.nearest(x, a)
        r = self.base_r(x)
        scale = np.clip(r / 0.75, 0.3, 1.0)
        rel = scale * (-self.cove + (self.crest + self.cove) * cover)
        return rel, cover, across, k

    def _cane_parts_polar(self, x, rho, a, r, scale):
        r_core = r - scale * self.cove
        height = scale * (self.crest + self.cove)
        d_core = rho - r_core
        z = np.maximum(d_core, 0.0)
        canes = self.canes
        step = TAU / canes.n
        calm = canes.calm(x)
        base = canes.start + canes.twist(x)
        k0 = np.floor((a - base) / step).astype(np.int64)
        d_canes = np.full(len(x), 1e6, dtype=np.float64)
        kf = self.fuse * scale
        for dk in (-1, 0, 1, 2):
            k = k0 + dk
            centre, width = canes._cane(x, k, base, calm, step)
            hw = np.maximum(r * width, 1e-4)
            s_arc = r * (a - centre)
            qx = s_arc / hw
            qz = z / height
            e = np.hypot(qx, qz)
            g = np.hypot(qx / hw, qz / height)
            dk_sdf = np.where(e > 1e-6, e * (e - 1.0) / np.maximum(g, 1e-6), -np.minimum(hw, height))
            d_canes = smin(d_canes, dk_sdf, kf)
        return d_core, d_canes

    def cane_parts(self, P):
        """(d_core, d_canes): signed distances to the recessed jewel core floor and to the fused drawn pearl canes.
        Each cane is a smooth elliptical rod of half-width r*width and height crest+cove above the core floor;
        neighbouring canes fuse smoothly (self.fuse) so narrowing coves taper flush to a glass point instead of staying
        an open trench."""
        x = P[:, 0]
        rho, a = self.polar(P)
        r = self.base_r(x)
        scale = np.clip(r / 0.75, 0.3, 1.0)
        return self._cane_parts_polar(x, rho, a, r, scale)

    def lip_signed(self, P):
        """smooth unit-gradient scalar for the pearl/core boundary on the pod skin: positive on every cane crown,
        side wall, rolled meniscus and rounded stern dome; negative strictly on the recessed cove floor."""
        d_core, d_canes = self.cane_parts(P)
        return np.abs(d_core) - d_canes

    def field(self, P):
        x = P[:, 0]
        rho, a = self.polar(P)
        r = self.base_r(x)
        scale = np.clip(r / 0.75, 0.3, 1.0)
        # points far outside or deep inside this pod (such as the opposite pod) cannot reach the canes or bridge fillet
        d_body = np.where(rho > r, rho - (r + scale * self.crest), rho - (r - scale * self.cove))
        near = (np.abs(rho - r) < 0.55) & (x > self.x0 - 0.55) & (x < self.x1 + 0.55)
        if near.any():
            dc, dn = self._cane_parts_polar(x[near], rho[near], a[near], r[near], scale[near])
            d_body[near] = smin(dc, dn, self.meniscus * scale[near])
        # the lance's flutes: the canes close up toward the bow (Canes.calm), the barrel keeps soft flutes of its own
        bow = ease((x - self.x1 + 0.3) / 0.6)
        mx, my, mz, rake, rr = self.mouth
        cut = ((x - mx) + rake * (P[:, 2] - mz)) / math.sqrt(1 + rake * rake)
        # the flutes calm out over the last 0.14 before the raked lip, so the rolled lip is one smooth round (Neon r13b)
        fl = self.lance_r * (0.065 * np.cos(self.flutes * a) + 0.016 * np.cos(2 * self.flutes * a)) * np.clip(-cut / 0.14, 0, 1)
        d_bow = rho - (r + fl)
        d = ((1 - bow) * d_body + bow * d_bow) * 0.85
        # rounded stern
        d = smax(d, (self.x0 - x), self.stern_round)
        # the raked mouth (weapons.IRIS_RAKE) and its pocket, with a rolled lip
        d = smax(d, cut, 0.035)
        pocket = np.maximum(np.hypot(P[:, 1] - my, P[:, 2] - mz) - rr, -(cut + self.pocket))
        d = smax(d, -pocket, 0.03)
        return d


def tube_field(line, P):
    d, *_ = line.eval(P)
    return d


# ------------------------------------------------------------------------------------------------------ into Blender objects
def mesh_gather(field, lo, hi, h):
    """the joined field as one manifold quad net, projected onto its surface"""
    verts, quads = surface_nets(field, lo, hi, h)
    verts = project(field, verts, h, 1)
    # one gentle relax and a last pull back onto the surface: rounds the net's small steps on slim necks and lips
    return project(field, relax(verts, quads, 1, 0.5), h, 1), quads



def field_normals(field, verts, h):
    """shading normals from the field's own gradient (central differences over half a cell): smooth, with none of the
    net's cell-scale dimples that vertex normals of the quad net carry into the bake (Neon r13b: pitted lance barrels)"""
    e = 0.5 * h
    g = np.stack([field(verts + np.array([e, 0, 0])) - field(verts - np.array([e, 0, 0])),
                  field(verts + np.array([0, e, 0])) - field(verts - np.array([0, e, 0])),
                  field(verts + np.array([0, 0, e])) - field(verts - np.array([0, 0, e]))], axis=1)
    return g / np.maximum(np.linalg.norm(g, axis=1), 1e-9)[:, None]


def cut_contour(bm, value, level, layer=None):
    """split the net along value == level (value: array of N points -> N values, read at the vertices) so faces on either
    side of the line follow it exactly: a material boundary there runs smooth instead of stepping face by face.
    When `layer` is named, stamps a BMesh face int layer with 1 on the negative (value < level) side and 0 elsewhere."""
    import bmesh
    bm.verts.ensure_lookup_table()
    co = np.array([tuple(v.co) for v in bm.verts])
    raw = np.asarray(value(co), dtype=np.float64) - level
    # keep every original vertex strictly non-zero so no contour passes silently through an unsplit corner
    raw = np.where(np.abs(raw) < 1e-9, 1e-9, raw)
    val = dict(zip(bm.verts, raw.tolist()))
    cross = [e for e in bm.edges if val[e.verts[0]] * val[e.verts[1]] < 0]
    made = set()
    if cross:
        # refine split fractions on curved contours with two vectorized bracketed secant steps (fast on ~20k edges)
        pa = np.array([tuple(e.verts[0].co) for e in cross], dtype=np.float64)
        pb = np.array([tuple(e.verts[1].co) for e in cross], dtype=np.float64)
        va = np.array([val[e.verts[0]] for e in cross], dtype=np.float64)
        vb = np.array([val[e.verts[1]] for e in cross], dtype=np.float64)
        t_lo = np.zeros(len(cross), dtype=np.float64)
        t_hi = np.ones(len(cross), dtype=np.float64)
        v_lo, v_hi = va.copy(), vb.copy()
        for _ in range(2):
            t = t_lo + (t_hi - t_lo) * (v_lo / (v_lo - v_hi))
            vm = np.asarray(value(pa + t[:, None] * (pb - pa)), dtype=np.float64) - level
            same_lo = (vm * v_lo) > 0
            t_lo = np.where(same_lo, t, t_lo); v_lo = np.where(same_lo, vm, v_lo)
            t_hi = np.where(same_lo, t_hi, t); v_hi = np.where(same_lo, v_hi, vm)
        ts = np.clip(t_lo + (t_hi - t_lo) * (v_lo / np.where(v_lo != v_hi, v_lo - v_hi, 1.0)), 1e-3, 1.0 - 1e-3)
        for e, t in zip(cross, ts.tolist()):
            a = e.verts[0]
            _, nv = bmesh.utils.edge_split(e, a, t)
            val[nv] = 0.0
            made.add(nv)
    # one call for every face (a call per face walks the whole mesh each time: quadratic on a 2.5M face net); the
    # operator splits each face across the new vertices it holds
    bmesh.ops.connect_verts(bm, verts=list(made), check_degenerate=True)
    # finish any face that still straddles the zero line (e.g., 4-crossing saddle quads or tight corner splits)
    for _ in range(4):
        straddle = [f for f in bm.faces if any(val[v] > 0 for v in f.verts) and any(val[v] < 0 for v in f.verts)]
        if not straddle:
            break
        did = False
        for f in straddle:
            if not f.is_valid:
                continue
            vs = list(f.verts)
            z_idx = [i for i, v in enumerate(vs) if val[v] == 0.0]
            if len(z_idx) < 2:
                continue
            paired = False
            for p in range(len(z_idx)):
                i0, i1 = z_idx[p], z_idx[(p + 1) % len(z_idx)]
                mid = []
                k = (i0 + 1) % len(vs)
                while k != i1:
                    mid.append(val[vs[k]])
                    k = (k + 1) % len(vs)
                if mid and (all(m > 0 for m in mid) or all(m < 0 for m in mid)):
                    try:
                        bmesh.utils.face_split(f, vs[i0], vs[i1])
                        did = True
                        paired = True
                        break
                    except ValueError:
                        pass
            if not paired:
                try:
                    bmesh.utils.face_split(f, vs[z_idx[0]], vs[z_idx[1]])
                    did = True
                except ValueError:
                    pass
        if not did:
            break
    bm.verts.ensure_lookup_table(); bm.faces.ensure_lookup_table()
    if layer is not None:
        tag = bm.faces.layers.int.get(layer) or bm.faces.layers.int.new(layer)
        for f in bm.faces:
            f[tag] = 1 if sum(val[v] for v in f.verts) < 0.0 else 0
    return len(made)


def value_noise(P, scale, seed=0.0):
    """smooth 3D value noise 0..1 at points P (cells of `scale` units)"""
    q = P / scale + seed
    i = np.floor(q); f = q - i
    f = f * f * (3 - 2 * f)

    def h(c):
        return np.modf(np.sin(c @ np.array([127.1, 311.7, 74.7])) * 43758.5453)[0] % 1.0
    out = 0.0
    for dx in (0, 1):
        for dy in (0, 1):
            for dz in (0, 1):
                w = (f[:, 0] if dx else 1 - f[:, 0]) * (f[:, 1] if dy else 1 - f[:, 1]) * (f[:, 2] if dz else 1 - f[:, 2])
                out = out + w * h(i + np.array([dx, dy, dz]))
    return out

def to_bmesh(verts, quads):
    import bmesh
    bm = bmesh.new()
    vs = [bm.verts.new(tuple(v)) for v in verts.tolist()]
    for q in quads.tolist():
        try:
            bm.faces.new([vs[i] for i in q])
        except ValueError:      # a doubled quad where the net touches itself: keep the first
            pass
    bm.verts.ensure_lookup_table(); bm.faces.ensure_lookup_table()
    bm.normal_update()
    return bm


def cut_ring(bm, centre, z, reach, radius=None):
    """cut the gather level at height z within reach of the vertical axis through centre (a surface of revolution there),
    snap the cut to an exact circle round the axis and split it: returns the faces above the cut that connect to the axis"""
    import bmesh
    from mathutils import Vector
    cx, cy = centre
    near = [f for f in bm.faces if any(math.hypot(v.co.x - cx, v.co.y - cy) < reach and abs(v.co.z - z) < reach for v in f.verts)]
    geom = list({e for f in near for e in f.edges}) + near + list({v for f in near for v in f.verts})
    res = bmesh.ops.bisect_plane(bm, geom=geom, plane_co=(cx, cy, z), plane_no=(0, 0, 1), dist=1e-6)
    cut = [e for e in res['geom_cut'] if isinstance(e, bmesh.types.BMEdge)]
    ring = {v for e in cut for v in e.verts}
    if not ring:
        raise ValueError('cut_ring: nothing to cut at the waist')
    r = radius or sum(math.hypot(v.co.x - cx, v.co.y - cy) for v in ring) / len(ring)
    for v in ring:
        a = math.atan2(v.co.y - cy, v.co.x - cx)
        v.co = Vector((cx + r * math.cos(a), cy + r * math.sin(a), z))
    bmesh.ops.split_edges(bm, edges=cut)
    bm.faces.ensure_lookup_table()
    # the crown: everything above the cut reached from the highest face near the axis without crossing the cut
    seed = max((f for f in bm.faces if math.hypot(f.calc_center_median().x - cx, f.calc_center_median().y - cy) < reach),
               key=lambda f: f.calc_center_median().z)
    crown, todo = {seed}, [seed]
    while todo:
        f = todo.pop()
        for e in f.edges:
            for g in e.link_faces:
                if g not in crown:
                    crown.add(g); todo.append(g)
    return crown, r


def cap(bm, faces, centre, z, dz):
    """close the open ring of these faces at height z with a shallow cone (dz: + up, - down), wound outward"""
    import bmesh
    from mathutils import Vector
    fs = set(faces)
    edges = [e for f in fs for e in f.edges if abs(e.verts[0].co.z - z) < 1e-6 and abs(e.verts[1].co.z - z) < 1e-6
             and sum(1 for g in e.link_faces if g in fs) == 1]
    if not edges:
        return []
    tip = bm.verts.new(Vector((centre[0], centre[1], z + dz)))
    made = []
    for e in edges:
        f = next(g for g in e.link_faces if g in fs)
        # follow the owner face's winding the other way along the shared edge
        loop = next(l for l in f.loops if l.edge == e)
        a, b = loop.vert, loop.link_loop_next.vert
        made.append(bm.faces.new((b, a, tip)))
    return made


def merge_crumbs(groups, keep=200, rounds=4):
    """hand every small island of a face group (a few faces left behind where the dominant part flips along a fillet) to
    the group it borders most, so each object is one solid for the contact check; groups: {name: [BMFace]}"""
    for _ in range(rounds):
        owner = {f: g for g, fs in groups.items() for f in fs}
        moved = 0
        for g, fs in list(groups.items()):
            left, seen = set(fs), set()
            for f in fs:
                if f in seen:
                    continue
                isl, st = [], [f]
                seen.add(f)
                while st:
                    h = st.pop(); isl.append(h)
                    for e in h.edges:
                        for k in e.link_faces:
                            if k in left and k not in seen:
                                seen.add(k); st.append(k)
                if len(isl) >= keep:
                    continue
                votes = {}
                for h in isl:
                    for e in h.edges:
                        for k in e.link_faces:
                            o = owner.get(k)
                            if o is not None and o != g:
                                votes[o] = votes.get(o, 0) + 1
                if votes:
                    to = max(votes, key=votes.get)
                    for h in isl:
                        left.discard(h); owner[h] = to
                    groups[to].extend(isl); moved += len(isl)
                elif len(isl) < 20:          # a loose speck of the net with no neighbour at all: drop it
                    for h in isl:
                        left.discard(h); owner.pop(h, None)
            groups[g] = [f for f in fs if f in left]
        if not moved:
            break
    return groups


def objects_from(K, name_of, groups, bm, materials, attrs, normals):
    """one Blender object per face group: name_of[g] -> (object name, zone, grp); materials(face centre, group) -> slot;
    attrs(points, group) -> {name: values}; normals: per-vertex shading normals from the whole gather (dict BMVert -> n)"""
    import bpy
    from mathutils import Vector
    out = {}
    for g, faces in groups.items():
        if not faces:
            continue
        name, zone, grp, mats = name_of[g]
        vmap, verts, polys = {}, [], []
        for f in faces:
            idx = []
            for v in f.verts:
                if v not in vmap:
                    vmap[v] = len(verts); verts.append(v.co.copy())
                idx.append(vmap[v])
            polys.append(idx)
        ob = K._obj(name, verts, polys, zone, smooth=True, grp=grp, recalc_normals=False)
        me = ob.data
        import kit
        for m in mats[1:]:
            me.materials.append(kit.mat(m))
        P = np.array([[c for c in v] for v in verts])
        C = np.array([[c for c in f.calc_center_median()] for f in faces])
        slots = materials(C, g)
        me.polygons.foreach_set('material_index', np.asarray(slots, dtype=np.int32))
        made = attrs(P, g)
        for an, (kind, _) in made.items():
            if kind == 'FLOAT':
                me.attributes.new(an, 'FLOAT', 'POINT')
            else:
                me.color_attributes.new(an, 'FLOAT_COLOR', 'POINT')
        for an, (kind, vals) in made.items():   # fetch after creating all (adding one moves the others' storage)
            if kind == 'FLOAT':
                me.attributes[an].data.foreach_set('value', np.asarray(vals, dtype=np.float32).ravel())
            else:
                me.attributes[an].data.foreach_set('color', np.asarray(vals, dtype=np.float32).ravel())
        inv = {i: v for v, i in vmap.items()}
        ob['gw_normals'] = 1
        out[g] = (ob, [tuple(normals[inv[i]]) for i in range(len(verts))])
        me.update()
    return out


def set_normals(ob, vnormals, count=None):
    """shading normals from the whole gather on the first `count` vertices (the outer skin); the rest keep their own"""
    me = ob.data
    count = len(vnormals) if count is None else count
    loops = []
    for l in me.loops:
        loops.append(vnormals[l.vertex_index] if l.vertex_index < count else (0.0, 0.0, 0.0))
    me.normals_split_custom_set(loops)
