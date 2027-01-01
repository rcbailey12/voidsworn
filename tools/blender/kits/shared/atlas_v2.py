# Atlas layout v2 and the micro_id colour (issue 4404, Track M1-6b, board 4366). Opt-in per ship json ("atlas": 2);
# paint_stack.py is the only caller, and no other ship runs any of this.
# layout() works in this order, because each step changes what the next one measures:
#   1. diet      deletes the faces nobody can ever see (diet.py; a ship json's own "diet": 0 is honoured)
#   2. break     faces only a wreck shows keep their paint at BREAK_SCALE of the texel density; never deleted
#   3. strip     every bolt and weld on the hull folds onto four CELL px cells inside the hull atlas, one per shape. No new
#                material, texture or draw call: a stud's own island is a few texels wide with 16 px of gutter round it
#   4. slivers   an island under SLIVER px wide unfolds onto the neighbour it shares the most edge with, laid flat from its
#                real 3D shape, at most STRETCH times off the atlas density and never over another face
#   5. pack      PAD px round every island, so 16 px between two; tools/recipe/pad_gutters.py fills the gutter at export
# park_copies() then moves every stud but the painted one of each shape out of the bake mesh's UV square: they still cast
# AO, and cannot paint over the cell. write_micro_id() stores the slot of each corner's material as a colour.
# Everything above the "Blender" line is numpy only, so atlas_v2_selftest.py proves it on a stock Python.
import math
import time

import numpy as np

PAD, GUTTER, CELL = 8, 16, 48
SHAPES = ('dome', 'hex', 'slot', 'weld')
STRIP_PX = (len(SHAPES) * CELL + (len(SHAPES) - 1) * GUTTER, CELL)      # the strip without its own pad
STRIP_SLACK = 6             # px of spare room the pack keeps round the strip, so it can sit on whole pixels
BREAK_SCALE, SLIVER, STRETCH = .35, 6.0, 1.25
EPS = 1e-3 / 4096           # how far two outlines may touch, in UV: never in the pixels of a pack, which can be next to none
STUD_MAX = .008              # widest stud or weld section, in ship lengths: corsair_A19, the smallest hull here, has .0064
STUD_TALL = 2.0              # tallest, in its own widths: a taller spike is a feature, not a fastener
STRIP_SLOT, LEGACY = 4, 255
RAYS = [(math.sqrt(u) * math.cos(a), math.sqrt(u) * math.sin(a), math.sqrt(1 - u))       # even light over a half sphere
        for u, a in (((i + .5) / 24, i * math.pi * (3 - math.sqrt(5))) for i in range(24))]
MICRO, STRIP = 'micro_id', 'av2_strip'
PAINTED, PARKED = 1, 2      # STRIP values: the one stud of a shape that is painted, and every other
PARK = 2.0
FULL, PROXY = 4096, 2048    # px: a bake smaller than PROXY is a trial one, laid out as FULL
DEFAULT_CHART_ANGLE = 50.0  # deg: max dihedral angle merged across smooth/developable creases
DEFAULT_CONE_ANGLE = 55.0   # deg: max normal deviation from a chart's tangent plane
DEFAULT_ANGLE_STEP = 3      # deg: multi-angle minimum-bbox search step
GUTTER_GUARD_PX = 0.1       # px: float32 safety cushion so packed boxes never lose a gutter pixel


# ---------------------------------------------------------------------------------------------------------- micro_id
def micro_byte(slot):
    """The alpha byte of a slot: the middle of its band of 32, which the hull shader reads back as floor(alpha / 32).
    None, a face with no library material, is LEGACY, the band of a hull baked before the libraries."""
    if slot is None:
        return LEGACY
    if slot not in range(STRIP_SLOT + 1):
        raise ValueError(f'micro slot {slot!r} is not 0 to {STRIP_SLOT}')
    return 16 + 32 * slot


def micro_slot(zone, S):
    """The library slot of a paint zone, or None: a light with no tile, or a zone the table does not know."""
    return S.MICRO_BY_ZONE.get(zone)


def micro_faults(table, zones, lights, library):
    """Every way a stack's MICRO_BY_ZONE differs from its own zones or from its entry in the micro library's json."""
    out = [f'unmapped zone {z}' for z in sorted(set(zones) | set(lights)) if z not in table]
    out += [f'{z} is not a zone of this stack' for z in sorted(set(table) - set(zones) - set(lights))]
    want = {**library['zones'], **library['lights']}
    return out + [f'{z} is slot {table[z]}, the library says {want.get(z, "nothing")}' for z in sorted(table)
                  if z not in want or table[z] != want[z]]


def colour_faults(rgba, painted, slots):
    """What is wrong with an exported COLOR_0 (0 to 255). painted: this primitive's paint reads the micro libraries, so
    its slots must have survived; anything else (glow, a room) must be plain white or it renders black."""
    rgba = np.asarray(rgba)
    out = []
    if (rgba[:, :3] != 255).any():
        out.append('COLOR_0 darkens the paint: its RGB is not white')
    alpha = set(np.unique(rgba[:, 3]).tolist())
    if not painted:
        return out + (['COLOR_0 gives a surface outside the paint a micro slot'] if alpha - {LEGACY} else [])
    if alpha == {LEGACY} and set(slots) != {None}:
        out.append('micro_id is lost: every corner is plain white')
    return out + [f'alpha byte {a} is no slot' for a in sorted(alpha - {micro_byte(s) for s in slots})]


# ---------------------------------------------------------------------------------------------------------- fasteners
def strip_cells(res, origin=(PAD, PAD), turned=False):
    """{shape: (centre u, v)} in UV for the strip whose lower left pixel is origin. turned: it runs up the atlas."""
    x, y = origin
    out = {}
    for i, shape in enumerate(SHAPES):
        along, across = i * (CELL + GUTTER) + CELL / 2, CELL / 2
        out[shape] = ((x + (across if turned else along)) / res, (y + (along if turned else across)) / res)
    return out


def _unit(v):
    n = np.linalg.norm(v)
    return v / n if n > 1e-15 else v * 0


def _normal(p):
    return _unit(np.cross(p - p[0], np.roll(p, -1, axis=0) - p[0]).sum(axis=0))


def _rings(co, ids, axis, n):
    """The vertices ids as regular rings of n about axis, top first: [(ids, height, radius)], or None when they are not."""
    if not len(ids) or len(ids) % n:
        return None
    centre = co[ids].mean(axis=0)
    h = (co[ids] - centre) @ axis
    r = np.linalg.norm(co[ids] - centre - h[:, None] * axis, axis=1)
    order, wide, out = np.argsort(-h, kind='stable'), r.max(), []
    for k in range(0, len(ids), n):
        g = order[k:k + n]
        if np.ptp(h[g]) > .08 * wide or np.ptp(r[g]) > .08 * wide or r[g].min() < .02 * wide:
            return None
        out.append((ids[g], float(h[g].mean()), float(r[g].mean())))
    return centre, out


def _revolved(co, axis, top, centre, rings, shape):
    """UV offsets (unit disc) of a stud: the distance from the axis is the length walked down its profile from the top, so
    an upright wall keeps its own texels where a view from above would fold it to a line."""
    ref = co[rings[-1][0][0]] - centre
    x = _unit(ref - axis * (ref @ axis))
    y = np.cross(axis, x)
    d, uv = co - centre, np.zeros((len(co), 2))
    angle = np.arctan2(d @ y, d @ x)
    walked, h0, r0 = 0., top if top is not None else rings[0][1], 0.
    for ids, h, r in rings:
        walked += math.hypot(r - r0, h - h0)
        uv[ids] = walked * np.stack((np.cos(angle[ids]), np.sin(angle[ids])), axis=1)
        h0, r0 = h, r
    wide = 2 * max(r for _, _, r in rings)
    tall = (rings[0][1] if top is None else top) - rings[-1][1]
    if tall > STUD_TALL * wide:
        return None
    return dict(shape=shape, axis=axis, centre=centre, width=wide, uv=uv / walked)


def _stud(co, faces, out):
    """A bolt or rivet head: flat-topped (hex with six sides, slot with any other count from five) or pointed (dome)."""
    count = np.zeros(len(co), int)
    tris = np.zeros(len(co), int)
    for f in faces:
        count[list(f)] += 1
        if len(f) == 3:
            tris[list(f)] += 1
    every = np.arange(len(co))
    for a in np.nonzero((count == tris) & (count >= 3) & (count <= 16))[0]:
        rim = {v for f in faces if a in f for v in f} - {a}
        if len(rim) != count[a]:
            continue
        rest = every[every != a]
        axis = _unit(co[a] - co[sorted(rim)].mean(axis=0))
        got = _rings(co, rest, axis, len(rim))
        if got and (co[a] - got[0]) @ axis > got[1][0][1]:
            return _revolved(co, axis, float((co[a] - got[0]) @ axis), *got, 'dome')
    caps = []
    for f in faces:
        if len(f) >= 5:
            axis = _normal(co[list(f)])
            got = _rings(co, every, axis, len(f))
            if got and set(got[1][0][0].tolist()) == set(f):
                caps.append((round(got[1][0][2], 9), -float(axis @ out), len(f), axis, got))
    if not caps:
        return None
    _, _, n, axis, got = min(caps, key=lambda c: c[:2])       # the narrow end, else the one that faces out of the ship
    return _revolved(co, axis, None, *got, 'hex' if n == 6 else 'slot')


def _weld(co, faces):
    """A weld bead: three-cornered sections in a row (top, one side, the other), as kits/hullbreakers/plating.py lays them."""
    k = len(co) // 3
    if len(co) % 3 or k < 3 or any(max(f) // 3 - min(f) // 3 > 1 for f in faces):
        return None
    s = co.reshape(k, 3, 3)
    side = np.linalg.norm(s - np.roll(s, -1, axis=1), axis=2)
    step = np.diff(s.mean(axis=1), axis=0)
    if np.ptp(side, axis=0).max() > .15 * side.max() or side.min() < .3 * side.max():
        return None
    run = _unit(step.sum(axis=0))
    if (step @ run <= 0).any() or abs(np.cross(s[:, 1] - s[:, 0], s[:, 2] - s[:, 0]) @ run).min() < .5 * side.min() ** 2:
        return None
    up = _unit((s[:, 0] - s[:, 1:].mean(axis=1)).mean(axis=0))
    left = 1. if np.cross(run, (s[:, 1] - s[:, 2]).mean(axis=0)) @ up > 0 else -1.
    uv = np.zeros((k, 3, 2))
    uv[:, :, 0] = np.linspace(-.7, .7, k)[:, None]
    uv[:, 1, 1], uv[:, 2, 1] = left, -left
    return dict(shape='weld', axis=up, centre=co.mean(axis=0), width=float(side.max()), uv=uv.reshape(-1, 2))


def fastener(co, faces, length, out=(0, 0, 1)):
    """One loose piece of a hull as a fastener, or None. co: its corners; faces: index tuples; out: roughly away from the
    ship. Returns shape, axis, centre, width, uv (unit cell offsets per face corner) and hidden (faces never painted: the
    foot in the plate, which would land on top of the head)."""
    co = np.asarray(co, float)
    got = _stud(co, faces, np.asarray(out, float)) or _weld(co, faces)
    if got is None or not 0 < got['width'] <= STUD_MAX * length:
        return None
    uv, hidden = [], []
    for f in faces:
        here = got['uv'][list(f)]
        if got['shape'] == 'weld' and len({v // 3 for v in f}) == 1:      # an end cap: its top corner leans out past the run
            here = here.copy()
            here[[v % 3 for v in f].index(0), 0] *= 1 / .7
        area = sum(a[0] * b[1] - a[1] * b[0] for a, b in zip(here, np.roll(here, -1, axis=0)))
        uv.append(here)
        hidden.append(bool(area <= 1e-9))
    got.update(uv=uv, hidden=hidden)
    return got


def _triangulate_polygon_2d(poly, loop_ids):
    """Ear-clipping triangulation of a simple (possibly concave) 2D polygon; preserves winding."""
    n = len(loop_ids)
    if n < 3:
        return []
    if n == 3:
        return [(int(loop_ids[0]), int(loop_ids[1]), int(loop_ids[2]))]
    pts = np.asarray(poly, dtype=np.float64)
    if not np.isfinite(pts).all():
        return [(int(loop_ids[0]), int(loop_ids[k]), int(loop_ids[k + 1])) for k in range(1, n - 1)]
    nxt = np.roll(pts, -1, axis=0)
    area2 = float(np.sum(pts[:, 0] * nxt[:, 1] - pts[:, 1] * nxt[:, 0]))
    if abs(area2) <= 1e-18:
        return [(int(loop_ids[0]), int(loop_ids[k]), int(loop_ids[k + 1])) for k in range(1, n - 1)]
    orient = 1.0 if area2 > 0.0 else -1.0
    eps = 1e-12
    active = list(range(n))
    out = []

    def pt_in_tri(p, a, b, c):
        c1 = orient * ((b[0] - a[0]) * (p[1] - a[1]) - (b[1] - a[1]) * (p[0] - a[0]))
        c2 = orient * ((c[0] - b[0]) * (p[1] - b[1]) - (c[1] - b[1]) * (p[0] - b[0]))
        c3 = orient * ((a[0] - c[0]) * (p[1] - c[1]) - (a[1] - c[1]) * (p[0] - c[0]))
        return c1 >= -eps and c2 >= -eps and c3 >= -eps

    while len(active) > 3:
        m = len(active)
        best_k = -1
        best_score = -1.0
        for k in range(m):
            ip, ic, inx = active[k - 1], active[k], active[(k + 1) % m]
            a, b, c = pts[ip], pts[ic], pts[inx]
            cross = orient * ((b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0]))
            if cross <= eps:
                continue
            blocked = False
            for j in range(m):
                iv = active[j]
                if iv == ip or iv == ic or iv == inx:
                    continue
                p = pts[iv]
                if (max(abs(p[0] - a[0]), abs(p[1] - a[1])) < eps
                        or max(abs(p[0] - b[0]), abs(p[1] - b[1])) < eps
                        or max(abs(p[0] - c[0]), abs(p[1] - c[1])) < eps):
                    continue
                if pt_in_tri(p, a, b, c):
                    blocked = True
                    break
            if not blocked:
                denom = (
                    (b[0] - a[0]) ** 2 + (b[1] - a[1]) ** 2
                    + (c[0] - b[0]) ** 2 + (c[1] - b[1]) ** 2
                    + (a[0] - c[0]) ** 2 + (a[1] - c[1]) ** 2
                )
                score = cross / max(denom, 1e-30)
                if score > best_score:
                    best_score = score
                    best_k = k
        if best_k < 0:
            # Relax for collinear boundary vertex, else fall back cleanly.
            for k in range(m):
                ip, ic, inx = active[k - 1], active[k], active[(k + 1) % m]
                a, b, c = pts[ip], pts[ic], pts[inx]
                cross = orient * ((b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0]))
                if cross >= -eps:
                    best_k = k
                    break
            if best_k < 0:
                best_k = 1
        ip, ic, inx = active[best_k - 1], active[best_k], active[(best_k + 1) % m]
        out.append((int(loop_ids[ip]), int(loop_ids[ic]), int(loop_ids[inx])))
        active.pop(best_k)
    out.append((int(loop_ids[active[0]]), int(loop_ids[active[1]]), int(loop_ids[active[2]])))
    return out


def _triangulate_face(xyz, uv, vert, start, n):
    """Triangulate one polygon face using 3D Newell-plane ear clipping (or 2D UV fallback)."""
    lids = list(range(start, start + n))
    if n == 3:
        return [(lids[0], lids[1], lids[2])]
    pts3 = xyz[vert[start:start + n]]
    if np.isfinite(pts3).all():
        nrm = np.cross(pts3 - pts3[0], np.roll(pts3, -1, axis=0) - pts3[0]).sum(axis=0)
        nlen = float(np.linalg.norm(nrm))
        if nlen > 1e-12:
            unit_n = nrm / nlen
            ax = int(np.argmin(np.abs(unit_n)))
            ref = np.zeros(3, dtype=np.float64)
            ref[ax] = 1.0
            t = _unit(np.cross(ref, unit_n))
            b = np.cross(unit_n, t)
            poly2 = np.column_stack(((pts3 - pts3[0]) @ t, (pts3 - pts3[0]) @ b))
            return _triangulate_polygon_2d(poly2, lids)
    pts2 = uv[start:start + n]
    if np.isfinite(pts2).all():
        return _triangulate_polygon_2d(pts2, lids)
    return [(lids[0], lids[k], lids[k + 1]) for k in range(1, n - 1)]


# ---------------------------------------------------------------------------------------------------------- islands
class Net:
    """The faces of one atlas: loops (face corners) in face order. vert: a vertex id per loop, xyz: a point per vertex, uv:
    per loop, tri: loop triples, kind: faces of different kinds never share an island."""

    def __init__(self, total, vert, xyz, uv, kind=None, tri=None):
        self.total = np.asarray(total, np.int64)
        self.vert, self.xyz = np.asarray(vert, np.int64), np.asarray(xyz, float)
        self.uv = np.array(uv, float)
        self.kind = np.zeros(len(self.total), np.int64) if kind is None else np.asarray(kind)
        self.start = np.cumsum(self.total) - self.total
        self.face = np.repeat(np.arange(len(self.total)), self.total)
        self.next = np.arange(len(self.vert)) + 1
        if len(self.total):
            self.next[self.start + self.total - 1] = self.start
        if tri is None:
            if len(self.total) and bool((self.total == 3).all()):
                tri = np.column_stack((self.start, self.start + 1, self.start + 2))
            else:
                tri = [t for s, n in zip(self.start.tolist(), self.total.tolist())
                       for t in _triangulate_face(self.xyz, self.uv, self.vert, s, n)]
        self.tri = np.asarray(tri, np.int64).reshape(-1, 3)
        a, b = self.vert, self.vert[self.next]
        key = np.minimum(a, b) * (np.int64(a.max(initial=0)) + 1) + np.maximum(a, b)
        order = np.argsort(key, kind='stable')
        same = np.diff(key[order]) == 0
        lone = same & ~np.r_[False, same[:-1]] & ~np.r_[same[1:], False]
        self.i, self.j = order[:-1][lone], order[1:][lone]
        opposite = (a[self.i] != a[self.j]) & (self.face[self.i] != self.face[self.j])     # wound the same way round
        self.i, self.j = self.i[opposite], self.j[opposite]

    def joined(self):
        """Which of the side pairs i, j are one line in the atlas too, exactly, as Blender tells islands apart."""
        i, j = self.i, self.j
        return ((self.uv[i] == self.uv[self.next[j]]).all(axis=1) & (self.uv[self.next[i]] == self.uv[j]).all(axis=1)
                & (self.kind[self.face[i]] == self.kind[self.face[j]]))

    def islands(self):
        """An island number per face: the lowest face in it."""
        parent = np.arange(len(self.total))
        j = self.joined()
        a, b = self.face[self.i[j]], self.face[self.j[j]]
        while len(a):
            np.minimum.at(parent, np.maximum(a, b), np.minimum(a, b))
            while np.any(parent != parent[parent]):
                parent = parent[parent]
            a, b = parent[a], parent[b]
            keep = a != b
            a, b = a[keep], b[keep]
        return parent

    def areas(self):
        """Signed UV area per face."""
        p, q = self.uv, self.uv[self.next]
        return np.bincount(self.face, p[:, 0] * q[:, 1] - p[:, 1] * q[:, 0], minlength=len(self.total)) / 2

    def edge_length(self):
        return np.linalg.norm(self.uv - self.uv[self.next], axis=1)

    def widths(self, island, res):
        """Mean width in px of each island (twice its area over its outline, the measure of surface_gate.py)."""
        n = len(self.total)
        rim = self.edge_length()
        j = self.joined()
        rim[self.i[j]] = rim[self.j[j]] = 0
        area = np.bincount(island, abs(self.areas()), minlength=n)
        edge = np.bincount(island[self.face], rim, minlength=n)
        return np.where(edge > 0, 2 * area / np.maximum(edge, 1e-30), 0) * res

    def density(self):
        """UV units per ship unit that the atlas gives a face it sees square on."""
        t = self.xyz[self.vert[self.tri]]
        world = np.linalg.norm(np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0]), axis=1) / 2
        a, b = self.uv[self.tri[:, 1]] - self.uv[self.tri[:, 0]], self.uv[self.tri[:, 2]] - self.uv[self.tri[:, 0]]
        flat = abs(a[:, 0] * b[:, 1] - a[:, 1] * b[:, 0]) / 2
        live = world > 1e-12
        if not live.any():
            return 0.
        d, w = np.sqrt(flat[live] / world[live]), world[live]
        order = np.argsort(d)
        total = np.cumsum(w[order])
        return float(d[order][np.searchsorted(total, .9 * total[-1])])


def boxed(tri):
    """Triangles with their corners, low and high: what overlaps() reads."""
    tri = np.asarray(tri, float).reshape(-1, 3, 2)
    return tri, tri.min(axis=1), tri.max(axis=1)


def overlaps(A, B, eps=1e-9):
    """Does any triangle of A lie over one of B (both boxed) by more than eps? Touching along a line does not count."""
    for t, low, high in zip(*A):
        near = B[0][((B[1] < high - eps) & (B[2] > low + eps)).all(axis=1)]
        if not len(near):
            continue
        apart = np.zeros(len(near), bool)
        for sides in (np.repeat(t[None], len(near), axis=0), near):
            d = np.roll(sides, -1, axis=1) - sides
            axis = np.stack((-d[..., 1], d[..., 0]), axis=-1)
            axis /= np.maximum(np.linalg.norm(axis, axis=-1, keepdims=True), 1e-30)
            p = np.einsum('nak,vk->nav', axis, t)
            q = np.einsum('nak,nvk->nav', axis, near)
            gap = np.maximum(q.min(axis=2) - p.max(axis=2), p.min(axis=2) - q.max(axis=2))
            apart |= (gap >= -eps).any(axis=1)
        if not apart.all():
            return True
    return False


def _flat_frame(points, a, b):
    """The corners of a flat face in ship units, x along a to b and y into the face."""
    x = [q - p for p, q in zip(a, b)]
    real = math.sqrt(sum(c * c for c in x))
    if real < 1e-12:
        return None, 0.
    x = [c / real for c in x]
    n = [0., 0., 0.]
    for p, q in zip(points, points[1:] + points[:1]):       # Newell, so a slightly bent quad has one plane too
        n[0] += (p[1] - q[1]) * (p[2] + q[2])
        n[1] += (p[2] - q[2]) * (p[0] + q[0])
        n[2] += (p[0] - q[0]) * (p[1] + q[1])
    size = math.sqrt(sum(c * c for c in n))
    if size < 1e-18:
        return None, 0.
    n = [c / size for c in n]
    y = (n[1] * x[2] - n[2] * x[1], n[2] * x[0] - n[0] * x[2], n[0] * x[1] - n[1] * x[0])
    out = []
    for p in points:
        d = (p[0] - a[0], p[1] - a[1], p[2] - a[2])
        out.append((d[0] * x[0] + d[1] * x[1] + d[2] * x[2], d[0] * y[0] + d[1] * y[1] + d[2] * y[2]))
    return out, real


def _within(points, uv, density):
    """Does this triangle keep to density within STRETCH in every direction, and the right way up?"""
    u, w = ([q - p for p, q in zip(points[0], points[k])] for k in (1, 2))
    lu = math.sqrt(sum(c * c for c in u))
    if lu < 1e-12:
        return True
    along = sum(p * q for p, q in zip(u, w)) / lu
    up = sum(c * c for c in w) - along * along
    if up < 1e-12 * lu * lu:
        return True                             # a needle has no area to stretch
    up = math.sqrt(up)
    a, c = (uv[1][0] - uv[0][0]) / lu, (uv[1][1] - uv[0][1]) / lu
    b, d = (uv[2][0] - uv[0][0] - a * along) / up, (uv[2][1] - uv[0][1] - c * along) / up
    q, r = math.hypot(a + d, c - b) / 2, math.hypot(a - d, c + b) / 2      # singular values q + r and q - r
    return q > r and q + r <= STRETCH * density and (q - r) * STRETCH >= density


class _Merge:
    """Step 4 at work. Plain lists: it lays out thousands of single faces, where numpy's call cost is the whole time."""

    def __init__(self, net, res, scale, sharp_edges=None):
        self.net, self.res, self.scale = net, res, scale
        self.vert, self.next, self.face = net.vert.tolist(), net.next.tolist(), net.face.tolist()
        self.xyz, self.uv, self.kind = net.xyz.tolist(), [tuple(q) for q in net.uv.tolist()], net.kind.tolist()
        self.loops = [list(range(s, s + n)) for s, n in zip(net.start.tolist(), net.total.tolist())]
        self.tris = [[] for _ in self.loops]
        for t in net.tri.tolist():
            self.tris[self.face[t[0]]].append(t)
        self.blocked = _edge_set(sharp_edges)
        self.across = {}
        for a, b in zip(net.i.tolist(), net.j.tolist()):
            self.across[a], self.across[b] = b, a
        self.long = np.linalg.norm(net.xyz[net.vert] - net.xyz[net.vert[net.next]], axis=1).tolist()
        self.base = net.density()
        self.island = net.islands().tolist()
        self.members = {}
        for f, k in enumerate(self.island):
            self.members.setdefault(k, []).append(f)
        self.forbid = {k: set() for k in self.members}
        if self.blocked:
            for a, b in zip(net.i.tolist(), net.j.tolist()):
                u, v = self.vert[a], self.vert[self.next[a]]
                if ((u, v) if u <= v else (v, u)) in self.blocked:
                    fa, fb = self.face[a], self.face[b]
                    self.forbid[self.island[fa]].add(fb)
                    self.forbid[self.island[fb]].add(fa)
        self.cover = {k: self.triangles(m, self.uv) for k, m in self.members.items()}
        self.refused = {}                       # {(island, neighbour): their sizes when it did not fit}

    def triangles(self, faces, uv):
        return boxed([[uv[c] for c in t] for f in faces for t in self.tris[f]])

    def one_line(self, a, b):
        return self.uv[a] == self.uv[self.next[b]] and self.uv[self.next[a]] == self.uv[b]

    def width(self, k):
        area = rim = 0.
        for f in self.members[k]:
            twice = 0.
            for a in self.loops[f]:
                (x, y), (u, v) = self.uv[a], self.uv[self.next[a]]
                twice += x * v - y * u
                b = self.across.get(a)
                if b is None or self.island[self.face[b]] != k or not self.one_line(a, b):
                    rim += math.hypot(u - x, v - y)
            area += abs(twice)
        return area / rim * self.res if rim > 0 else 0.

    def unfold(self, faces, hinge, density):
        """{loop: uv} of faces laid flat, starting from hinge (a side of theirs) on the side it shares, or None when one
        would sit more than STRETCH off density in any direction."""
        own, onto = set(faces), self.across[hinge]
        at = {self.vert[hinge]: self.uv[self.next[onto]], self.vert[self.next[hinge]]: self.uv[onto]}
        todo, placed, out = [hinge], set(), {}
        for side in todo:
            f = self.face[side]
            if f in placed:
                continue
            placed.add(f)
            loops, start, end = self.loops[f], self.vert[side], self.vert[self.next[side]]
            points = [self.xyz[self.vert[c]] for c in loops]
            flat, real = _flat_frame(points, self.xyz[start], self.xyz[end])
            (x, y), (u, v) = at[start], at[end]
            drawn = math.hypot(u - x, v - y)
            if flat is None or drawn < 1e-15:
                return None
            ex, ey = (u - x) / drawn, (v - y) / drawn
            for c, (p, q) in zip(loops, flat):
                p, q = p * drawn / real, q * density
                out[c] = at.setdefault(self.vert[c], (x + p * ex - q * ey, y + p * ey + q * ex))
            if not all(_within([self.xyz[self.vert[c]] for c in t], [out[c] for c in t], density) for t in self.tris[f]):
                return None
            todo += [b for b in map(self.across.get, loops) if b is not None and self.face[b] in own and self.face[b] not in placed]
        return out if len(placed) == len(faces) else None

    def onto(self, k):
        """Unfold island k onto a neighbour: the one it shares the most edge with that has room for it."""
        faces, eps = self.members[k], EPS
        mine, touching = self.scale.get(self.kind[faces[0]], 1.), {}
        for f in faces:
            for a in self.loops[f]:
                b = self.across.get(a)
                if b is not None and self.island[self.face[b]] != k:
                    if self.blocked:
                        u, v = self.vert[a], self.vert[self.next[a]]
                        if ((u, v) if u <= v else (v, u)) in self.blocked:
                            continue
                    touching.setdefault(self.island[self.face[b]], []).append(a)
        for other in sorted(touching, key=lambda o: (-sum(self.long[a] for a in touching[o]), o)):
            if self.forbid[k] and not self.forbid[k].isdisjoint(self.members[other]):
                continue
            kind = self.kind[self.members[other][0]]
            scale = self.scale.get(kind, 1.)
            sizes = len(faces), len(self.members[other])
            if scale < mine or self.refused.get((k, other)) == sizes:       # a face in view never drops to the wreck density
                continue
            for hinge in sorted(touching[other], key=lambda a: (-self.long[a], a))[:3]:
                laid = self.unfold(faces, hinge, self.base * scale)
                if laid is None:
                    continue
                flat = self.triangles(faces, laid)
                if overlaps(flat, self.cover[other], eps) or any(
                        overlaps([x[n:n + 1] for x in flat], [x[n + 1:] for x in flat], eps) for n in range(len(flat[0]) - 1)):
                    continue
                snap = {}                       # corners that landed on their partner take its place to the last bit
                for a in touching[other]:
                    b = self.across[a]
                    for c, d in ((a, self.next[b]), (self.next[a], b)):
                        if max(abs(p - q) for p, q in zip(laid[c], self.uv[d])) < eps:
                            snap[self.vert[c]] = self.uv[d]
                for c, uv in laid.items():
                    self.uv[c] = snap.get(self.vert[c], uv)
                for f in faces:
                    self.island[f], self.kind[f] = other, kind
                self.members[other] += self.members.pop(k)
                self.forbid[other] |= self.forbid.pop(k)
                self.cover[other] = tuple(map(np.concatenate, zip(self.cover[other], flat)))
                del self.cover[k]
                return True
            self.refused[k, other] = sizes
        return False


def merge_slivers(net, res, scale=None, sharp_edges=None):
    """Step 4, in place on net. scale: {kind: density factor}. A thin break-only island may join a full-size neighbour and
    then takes its density: at BREAK_SCALE it would save fewer pixels than its own gutter costs. Returns the counts."""
    _validate_finite(net.xyz, 'net.xyz')
    _validate_finite(net.uv, 'net.uv')
    work = _Merge(net, res, scale or {}, sharp_edges=sharp_edges)
    first = {k: work.width(k) for k in work.members}
    thin = sorted((k for k in first if first[k] < SLIVER), key=lambda k: (first[k], k))
    todo, merged = thin, 0
    while todo:
        left = [k for k in todo if work.width(k) < SLIVER and not work.onto(k)]
        done = len(todo) - len(left)
        merged += sum(k not in work.members for k in todo)
        todo = [k for k in left if k in work.members] if done else []
    net.uv, net.kind = np.array(work.uv), np.array(work.kind)
    return dict(slivers=len(thin), merged=merged, islands=len(work.members))


def raster(uv, label, shape, clash=None):
    """The label of the triangle over each pixel centre (-1 for none) and how many pixels a second triangle also covers.
    clash: a set that takes every pair of labels sharing a pixel."""
    h, w = shape
    out = np.full(shape, -1, np.int64)
    shared = 0
    tri = np.asarray(uv, float) * [w, h]
    lo = np.maximum(np.ceil(tri.min(axis=1) - .5), 0).astype(int)
    hi = np.minimum(np.floor(tri.max(axis=1) - .5), [w - 1, h - 1]).astype(int)
    live = (hi >= lo).all(axis=1)
    for t, (x0, y0), (x1, y1), k in zip(tri[live].tolist(), lo[live].tolist(), hi[live].tolist(), np.asarray(label)[live].tolist()):
        x, y = np.arange(x0, x1 + 1) + .5, np.arange(y0, y1 + 1)[:, None] + .5
        (ax, ay), (bx, by), (cx, cy) = t
        if (bx - ax) * (cy - ay) < (by - ay) * (cx - ax):
            bx, by, cx, cy = cx, cy, bx, by
        on = (((bx - ax) * (y - ay) > (by - ay) * (x - ax)) & ((cx - bx) * (y - by) > (cy - by) * (x - bx))
              & ((ax - cx) * (y - cy) > (ay - cy) * (x - cx)))
        box = out[y0:y1 + 1, x0:x1 + 1]
        under = box[on]
        under = under[under >= 0]
        if len(under):
            shared += len(under)
            if clash is not None:
                clash.update((o, k) for o in np.unique(under).tolist() if o != k)
        box[on] = k
    return out, shared


def split_folds(net, island, res):
    """smart_project can lay a folded surface over itself (0.5 percent of deathless_E11's hull), so two faces would share
    paint. Each smaller one becomes its own island, which step 4 then unfolds beside its neighbour. Returns how many."""
    _validate_finite(net.uv, 'net.uv')
    clash = set()
    raster(net.uv[net.tri], net.face[net.tri[:, 0]], (res, res), clash)
    size = abs(net.areas())
    over = {min(pair, key=lambda f: (size[f], f)) for pair in clash if island[pair[0]] == island[pair[1]]}
    for f in over:
        island[f] = len(net.total) + f
    return len(over)


def nearest_gap(labels):
    """The fewest empty pixels between two different islands along any row or column, or None with one island."""
    best = None
    for grid in (labels, labels.T):
        row, col = np.nonzero(grid >= 0)
        k = grid[row, col]
        near = (row[1:] == row[:-1]) & (k[1:] != k[:-1])
        if near.any():
            gap = int((col[1:] - col[:-1])[near].min()) - 1
            best = gap if best is None else min(best, gap)
    return best


def parked(uv, flags, face):
    """The UVs of the bake mesh: loops of a PARKED face move PARK to the right of the atlas. Safe to run twice."""
    uv = np.array(uv, float)
    out = (np.asarray(flags)[face] == PARKED) & (uv[:, 0] < PARK / 2)
    uv[out, 0] += PARK
    return uv


# ---------------------------------------------------------------------------------------------------------- chart merge and uniform packer
def _validate_finite(arr, name):
    """Raise ValueError if arr contains any NaN or Inf values."""
    a = np.asarray(arr)
    if a.size and not np.isfinite(a).all():
        raise ValueError(f'non-finite values in {name}')


def _edge_set(edges):
    """Normalize vertex index pairs into a frozenset of ordered (lo, hi) integer tuples."""
    if edges is None:
        return frozenset()
    if isinstance(edges, (set, frozenset)):
        return frozenset((int(u), int(v)) if u <= v else (int(v), int(u)) for u, v in edges)
    arr = np.asarray(edges)
    if arr.size == 0:
        return frozenset()
    arr = arr.reshape(-1, 2)
    return frozenset((int(u), int(v)) if u <= v else (int(v), int(u)) for u, v in arr.tolist())


def _net_face_normals(net):
    """Unit 3D normals (F, 3) and 3D areas (F,) per face of net, vectorized over net.tri."""
    n_faces = len(net.total)
    if not n_faces or not len(net.tri):
        return np.tile(np.array([0.0, 0.0, 1.0]), (n_faces, 1)), np.zeros(n_faces, dtype=np.float64)
    t = net.xyz[net.vert[net.tri]]
    cross = np.cross(t[:, 1] - t[:, 0], t[:, 2] - t[:, 0])
    tri_area = np.linalg.norm(cross, axis=1) * 0.5
    tri_face = net.face[net.tri[:, 0]]
    face_n = np.zeros((n_faces, 3), dtype=np.float64)
    for ax in range(3):
        face_n[:, ax] = np.bincount(tri_face, weights=cross[:, ax], minlength=n_faces)
    face_area = np.bincount(tri_face, weights=tri_area, minlength=n_faces)
    n_len = np.linalg.norm(face_n, axis=1)
    unit_n = np.where(n_len[:, None] > 1e-15, face_n / np.maximum(n_len[:, None], 1e-15), np.array([0.0, 0.0, 1.0]))
    return unit_n, face_area


def _normalize_uv_input(authored_uv, net):
    """Accept (L, 2), (F, 3, 2) for triangle nets, or (V, 2) per-vertex UVs and return (L, 2) float64."""
    arr = np.asarray(authored_uv, dtype=np.float64)
    n_loops = len(net.vert)
    if arr.ndim == 2 and arr.shape == (n_loops, 2):
        return arr.copy()
    if arr.ndim == 3 and arr.shape[2] == 2 and arr.size == n_loops * 2:
        return arr.reshape(n_loops, 2).copy()
    if arr.ndim == 2 and arr.shape == (len(net.xyz), 2):
        return arr[net.vert].copy()
    raise ValueError(f'authored_uv shape {arr.shape} does not match loops ({n_loops}, 2) or vertices ({len(net.xyz)}, 2)')


def _tri_pairs_overlap_mask(t1, t2, eps=1e-9):
    """Vectorized SAT test: True where triangle pair (t1[k], t2[k]) strictly overlaps in 2D."""
    apart = np.zeros(len(t1), dtype=bool)
    for sides in (t1, t2):
        d = np.roll(sides, -1, axis=1) - sides
        axis = np.stack((-d[..., 1], d[..., 0]), axis=-1)
        axis /= np.maximum(np.linalg.norm(axis, axis=-1, keepdims=True), 1e-30)
        p1 = np.einsum('kax,kvx->kav', axis, t1)
        p2 = np.einsum('kax,kvx->kav', axis, t2)
        gap = np.maximum(p2.min(axis=2) - p1.max(axis=2), p1.min(axis=2) - p2.max(axis=2))
        apart |= (gap >= -eps).any(axis=1)
    return ~apart


def _count_tri_overlaps(tri_uv, eps=EPS):
    """Count strictly overlapping 2D triangle pairs within tri_uv (catches intra-island folds like ABC/ACB)."""
    tri_uv = np.asarray(tri_uv, dtype=np.float64).reshape(-1, 3, 2)
    m = len(tri_uv)
    if m <= 1:
        return 0
    e1 = tri_uv[:, 1] - tri_uv[:, 0]
    e2 = tri_uv[:, 2] - tri_uv[:, 0]
    area = np.abs(e1[:, 0] * e2[:, 1] - e1[:, 1] * e2[:, 0]) * 0.5
    live = np.flatnonzero(area > 1e-15)
    if len(live) <= 1:
        return 0
    tris = tri_uv[live]
    lo = tris.min(axis=1)
    hi = tris.max(axis=1)
    gmin = lo.min(axis=0)
    span = np.maximum(hi.max(axis=0) - gmin, 1e-12)
    grid = min(64, max(4, int(math.sqrt(len(tris)))))
    c0 = np.clip(np.floor((lo - gmin) / span * grid).astype(np.int64), 0, grid - 1)
    c1 = np.clip(np.floor((hi - gmin) / span * grid).astype(np.int64), 0, grid - 1)
    buckets = {}
    for idx in range(len(tris)):
        x0, y0 = int(c0[idx, 0]), int(c0[idx, 1])
        x1, y1 = int(c1[idx, 0]), int(c1[idx, 1])
        for gx in range(x0, x1 + 1):
            for gy in range(y0, y1 + 1):
                buckets.setdefault((gx, gy), []).append(idx)
    pairs = set()
    for cell in buckets.values():
        k = len(cell)
        if k < 2:
            continue
        for a in range(k):
            ia = cell[a]
            la0, la1 = float(lo[ia, 0]), float(lo[ia, 1])
            ha0, ha1 = float(hi[ia, 0]), float(hi[ia, 1])
            for b in range(a + 1, k):
                ib = cell[b]
                if lo[ib, 0] < ha0 - eps and hi[ib, 0] > la0 + eps and lo[ib, 1] < ha1 - eps and hi[ib, 1] > la1 + eps:
                    pairs.add((ia, ib) if ia < ib else (ib, ia))
    if not pairs:
        return 0
    pair_arr = np.array(sorted(pairs), dtype=np.int64)
    return int(_tri_pairs_overlap_mask(tris[pair_arr[:, 0]], tris[pair_arr[:, 1]], eps=eps).sum())


def _count_inter_tri_overlaps(tri_a, tri_b, eps=EPS):
    """Count strictly overlapping 2D triangle pairs between two distinct triangle sets."""
    tri_a = np.asarray(tri_a, dtype=np.float64).reshape(-1, 3, 2)
    tri_b = np.asarray(tri_b, dtype=np.float64).reshape(-1, 3, 2)
    if not len(tri_a) or not len(tri_b):
        return 0
    lo_a, hi_a = tri_a.min(axis=1), tri_a.max(axis=1)
    lo_b, hi_b = tri_b.min(axis=1), tri_b.max(axis=1)
    # Broadcast bbox filter in chunks to bound memory on large islands.
    count = 0
    for i0 in range(0, len(tri_a), 256):
        la, ha = lo_a[i0:i0 + 256], hi_a[i0:i0 + 256]
        hit = (
            (lo_b[None, :, 0] < ha[:, None, 0] - eps)
            & (hi_b[None, :, 0] > la[:, None, 0] + eps)
            & (lo_b[None, :, 1] < ha[:, None, 1] - eps)
            & (hi_b[None, :, 1] > la[:, None, 1] + eps)
        )
        ia, ib = np.nonzero(hit)
        if len(ia):
            count += int(_tri_pairs_overlap_mask(tri_a[i0 + ia], tri_b[ib], eps=eps).sum())
    return count


def _chart_overlapping_faces(tri_uv, tri_faces, eps=1e-9):
    """Return set of face ids to peel out so a single projected chart has zero 2D self-overlap."""
    m = len(tri_uv)
    if m <= 1:
        return set()
    e1 = tri_uv[:, 1] - tri_uv[:, 0]
    e2 = tri_uv[:, 2] - tri_uv[:, 0]
    signed = (e1[:, 0] * e2[:, 1] - e1[:, 1] * e2[:, 0]) * 0.5
    bad = {int(tri_faces[i]) for i in np.flatnonzero(signed <= 1e-15)}
    lo = tri_uv.min(axis=1)
    hi = tri_uv.max(axis=1)
    gmin = lo.min(axis=0)
    span = np.maximum(hi.max(axis=0) - gmin, 1e-12)
    tol = max(float(eps), float(span.max()) * 1e-9)
    grid = min(64, max(4, int(math.sqrt(m))))
    c0 = np.clip(np.floor((lo - gmin) / span * grid).astype(np.int64), 0, grid - 1)
    c1 = np.clip(np.floor((hi - gmin) / span * grid).astype(np.int64), 0, grid - 1)
    buckets = {}
    for idx in range(m):
        if int(tri_faces[idx]) in bad:
            continue
        x0, y0 = int(c0[idx, 0]), int(c0[idx, 1])
        x1, y1 = int(c1[idx, 0]), int(c1[idx, 1])
        for gx in range(x0, x1 + 1):
            for gy in range(y0, y1 + 1):
                buckets.setdefault((gx, gy), []).append(idx)
    pairs = set()
    for cell in buckets.values():
        k = len(cell)
        if k < 2:
            continue
        for a in range(k):
            ia = cell[a]
            la0, la1 = float(lo[ia, 0]), float(lo[ia, 1])
            ha0, ha1 = float(hi[ia, 0]), float(hi[ia, 1])
            for b in range(a + 1, k):
                ib = cell[b]
                if lo[ib, 0] < ha0 - tol and hi[ib, 0] > la0 + tol and lo[ib, 1] < ha1 - tol and hi[ib, 1] > la1 + tol:
                    pairs.add((ia, ib) if ia < ib else (ib, ia))
    if not pairs:
        return bad
    pair_arr = np.array(sorted(pairs), dtype=np.int64)
    clashing = _tri_pairs_overlap_mask(tri_uv[pair_arr[:, 0]], tri_uv[pair_arr[:, 1]], eps=tol)
    for idx_pair in np.flatnonzero(clashing):
        ia, ib = int(pair_arr[idx_pair, 0]), int(pair_arr[idx_pair, 1])
        fa, fb = int(tri_faces[ia]), int(tri_faces[ib])
        if fa in bad or fb in bad:
            continue
        bad.add(fa if (signed[ia], -fa) < (signed[ib], -fb) else fb)
    return bad


def _project_single_face_clean(net, f, face_normal, face_tris=None):
    """Project one face onto a fold-free 2D frame; uses exact isometric 2-triangle unfold
    when a warped non-planar quad folds on its Newell plane."""
    lids = np.arange(net.start[f], net.start[f] + net.total[f])
    pts = net.xyz[net.vert[lids]]
    t_axis, b_axis = _tangent_basis(face_normal)
    puv = np.column_stack((pts @ t_axis, pts @ b_axis))
    puv -= puv.min(axis=0)
    net.uv[lids] = puv
    if net.total[f] != 4:
        return
    t_idx = face_tris[f] if face_tris is not None else np.flatnonzero(net.face[net.tri[:, 0]] == f).tolist()
    if len(t_idx) != 2:
        return
    tri_arr = net.tri[t_idx]
    tri_uv = net.uv[tri_arr]
    e1 = tri_uv[:, 1] - tri_uv[:, 0]
    e2 = tri_uv[:, 2] - tri_uv[:, 0]
    signed = (e1[:, 0] * e2[:, 1] - e1[:, 1] * e2[:, 0]) * 0.5
    if (signed > 1e-15).all() and _count_tri_overlaps(tri_uv, eps=1e-9) == 0:
        return
    # Exact isometric diagonal unfold across the shared diagonal of the two quad triangles.
    t0, t1 = [int(x) for x in tri_arr[0]], [int(x) for x in tri_arr[1]]
    shared = [x for x in t0 if x in t1]
    if len(shared) != 2:
        return
    d0, d1 = shared[0], shared[1]
    p0 = net.xyz[net.vert[d0]]
    p1 = net.xyz[net.vert[d1]]
    edge = p1 - p0
    elen = float(np.linalg.norm(edge))
    if elen <= 1e-15:
        return
    ex = edge / elen
    out_uv = {d0: np.array([0.0, 0.0]), d1: np.array([elen, 0.0])}
    for tri in (t0, t1):
        w = next(x for x in tri if x != d0 and x != d1)
        pw = net.xyz[net.vert[w]] - p0
        x = float(np.dot(pw, ex))
        y = math.sqrt(max(float(np.dot(pw, pw)) - x * x, 0.0))
        i0 = tri.index(d0)
        sign = 1.0 if tri[(i0 + 1) % 3] == d1 else -1.0
        out_uv[w] = np.array([x, sign * y])
    arr = np.array([out_uv[int(c)] for c in lids], dtype=np.float64)
    arr -= arr.min(axis=0)
    net.uv[lids] = arr


def _tangent_basis(normal):
    """Deterministic right-handed orthonormal frame (T, B) orthogonal to unit normal."""
    n = _unit(np.asarray(normal, dtype=np.float64))
    if np.linalg.norm(n) < 0.5:
        n = np.array([0.0, 0.0, 1.0])
    axis = int(np.argmin(np.abs(n)))
    ref = np.zeros(3, dtype=np.float64)
    ref[axis] = 1.0
    t = _unit(np.cross(ref, n))
    b = np.cross(n, t)
    return t, b


def _groups(ids):
    """Split indices into contiguous groups of equal values (stable order)."""
    if not len(ids):
        return []
    order = np.argsort(ids, kind='stable')
    return np.split(order, np.flatnonzero(np.diff(ids[order])) + 1)


def develop_charts(
    net,
    pixels=256.0,
    max_chart_loops=4096,
    max_cost_ratio=1.18,
    len_tol=3e-6,
    sharp_edges=None,
    preserve_faces=None,
    max_dihedral_deg=None,
    gutter_px=GUTTER,
):
    """Join adjacent charts rigidly across shared hinge edges when both charts stay in disjoint
    closed half-planes and the merged bounding box plus gutter stays within max_cost_ratio.
    Preserves net.kind boundaries, sharp_edges (including transitive barriers), and preserve_faces."""
    _validate_finite(net.xyz, 'net.xyz')
    _validate_finite(net.uv, 'net.uv')
    n_faces = len(net.total)
    if not n_faces:
        return dict(initial_charts=0, merged=0, island_count=0)
    preserve = np.zeros(n_faces, dtype=bool) if preserve_faces is None else np.asarray(preserve_faces, dtype=bool)
    signed = net.areas()
    flip = (signed < 0.0) & (~preserve)
    if flip.any():
        net.uv[flip[net.face], 0] *= -1.0
    chart = net.islands()[net.face].copy()
    loops = {int(chart[g[0]]): g for g in _groups(chart)}
    before = len(loops)
    if not len(net.i):
        return dict(initial_charts=before, merged=0, island_count=before)

    blocked = _edge_set(sharp_edges)
    fi_all = net.face[net.i]
    fj_all = net.face[net.j]
    chart_faces = {cid: set(net.face[g].tolist()) for cid, g in loops.items()}
    forbid_faces = {cid: set() for cid in loops}
    if blocked:
        va_all = net.vert[net.i]
        vb_all = net.vert[net.next[net.i]]
        for idx in range(len(net.i)):
            u, v = int(va_all[idx]), int(vb_all[idx])
            if ((u, v) if u <= v else (v, u)) in blocked:
                fa, fb = int(fi_all[idx]), int(fj_all[idx])
                ca, cb = int(chart[net.i[idx]]), int(chart[net.j[idx]])
                forbid_faces[ca].add(fb)
                forbid_faces[cb].add(fa)

    seam = (chart[net.i] != chart[net.j]) & (net.kind[fi_all] == net.kind[fj_all]) & (~preserve[fi_all]) & (~preserve[fj_all])
    if max_dihedral_deg is not None and seam.any():
        unit_n, _ = _net_face_normals(net)
        cos_lim = math.cos(math.radians(float(max_dihedral_deg))) - 1e-9
        dots = np.einsum('ij,ij->i', unit_n[fi_all], unit_n[fj_all])
        seam &= dots >= cos_lim
    if blocked and seam.any():
        va = net.vert[net.i]
        vb = net.vert[net.next[net.i]]
        keep_mask = np.ones(len(net.i), dtype=bool)
        for idx in np.flatnonzero(seam):
            u, v = int(va[idx]), int(vb[idx])
            if ((u, v) if u <= v else (v, u)) in blocked:
                keep_mask[idx] = False
        seam &= keep_mask
    if not seam.any():
        return dict(initial_charts=before, merged=0, island_count=before)

    a, b = net.i[seam], net.j[seam]
    uv, nxt = net.uv, net.next
    la = np.linalg.norm(uv[a] - uv[nxt[a]], axis=1)
    lb = np.linalg.norm(uv[b] - uv[nxt[b]], axis=1)
    order = np.argsort(-np.minimum(la, lb).round(7), kind='stable')
    pad_cost = float(gutter_px) + 1.0

    def cost(points):
        w, h = np.ptp(points, axis=0) * pixels
        return (w + pad_cost) * (h + pad_cost)

    def frame(e):
        return np.array([[e[0], -e[1]], [e[1], e[0]]], dtype=np.float64)

    seen = set()
    for k in order:
        i, j = int(a[k]), int(b[k])
        p, q = int(chart[i]), int(chart[j])
        if p == q:
            continue
        if forbid_faces[p] and not forbid_faces[p].isdisjoint(chart_faces[q]):
            continue
        A, B = loops[p], loops[q]
        if len(A) > len(B) or (len(A) == len(B) and p > q):
            i, j, p, q, A, B = j, i, q, p, B, A
        len_a, len_b = float(la[k]), float(lb[k])
        if len(A) > max_chart_loops or len_a <= 1e-8 or len_b <= 1e-8:
            continue
        if abs(len_a - len_b) > max(len_tol, 1e-4 * max(len_a, len_b)):
            continue
        x, y = uv[i], uv[nxt[j]]
        u_vec, v_vec = uv[nxt[i]] - x, uv[j] - y
        u_sq, v_sq = float(u_vec @ u_vec), float(v_vec @ v_vec)
        if u_sq <= 1e-18 or v_sq <= 1e-18:
            continue
        sig = (p, q, len(A), len(B), tuple(np.round(u_vec, 5)), tuple(np.round(v_vec, 5)))
        if sig in seen:
            continue
        seen.add(sig)
        src = (uv[A] - x) @ frame(u_vec) / u_sq
        dst = (uv[B] - y) @ frame(v_vec) / v_sq
        if src[:, 1].min() < -1e-9 or dst[:, 1].max() > 1e-9:
            continue
        laid = src @ frame(v_vec).T + y
        if cost(np.vstack((laid, uv[B]))) > max_cost_ratio * (cost(uv[A]) + cost(uv[B])):
            continue
        laid[(src[:, 0] ** 2 + src[:, 1] ** 2) < 1e-12] = y
        laid[((src[:, 0] - 1.0) ** 2 + src[:, 1] ** 2) < 1e-12] = uv[j]
        b_uv = {int(net.vert[c]): uv[c] for c in B}
        for idx_a, loop_a in enumerate(A):
            target = b_uv.get(int(net.vert[loop_a]))
            if target is not None and float(np.max(np.abs(laid[idx_a] - target))) < 1e-5:
                laid[idx_a] = target
        uv[A] = laid
        chart[A] = q
        loops[q] = np.r_[A, B]
        chart_faces[q] |= chart_faces.pop(p)
        forbid_faces[q] |= forbid_faces.pop(p)
        del loops[p]
    return dict(initial_charts=before, merged=before - len(loops), island_count=len(loops))


def merge_charts_net(
    net,
    angle_deg=DEFAULT_CHART_ANGLE,
    max_cone_deg=DEFAULT_CONE_ANGLE,
    sharp_edges=None,
    uv_seams=None,
    respect_uv_seams=False,
    preserve_faces=None,
    develop_merges=True,
    develop_angle_deg=None,
    tex_size=FULL,
    gutter_px=GUTTER,
):
    """Merge adjacent faces across smooth/coplanar creases into low-distortion tangent-projected
    charts, honoring sharp_edges, uv_seams, existing UV splits (when respect_uv_seams=True),
    transitive seam barriers, net.kind groups, and preserve_faces (authored UVs).
    Optionally runs develop_charts() to hinge-unfold remaining developable seams."""
    _validate_finite(net.xyz, 'net.xyz')
    n_faces = len(net.total)
    if not n_faces:
        return dict(initial_faces=0, island_count=0, chart_merges=0, develop_merges=0,
                    shared_edges=0, split_edges=0, raw_split_pct=0.0)
    preserve = np.zeros(n_faces, dtype=bool) if preserve_faces is None else np.asarray(preserve_faces, dtype=bool)
    if respect_uv_seams:
        _validate_finite(net.uv, 'net.uv')
    blocked_mut = set(_edge_set(sharp_edges) | _edge_set(uv_seams))
    joined_existing = net.joined() if respect_uv_seams and len(net.i) else None
    if joined_existing is not None:
        va_s = net.vert[net.i]
        vb_s = net.vert[net.next[net.i]]
        for idx in np.flatnonzero(~joined_existing):
            u, v = int(va_s[idx]), int(vb_s[idx])
            blocked_mut.add((u, v) if u <= v else (v, u))
    blocked = frozenset(blocked_mut)
    unit_n, face_area = _net_face_normals(net)

    cos_angle = math.cos(math.radians(float(angle_deg))) - 1e-9
    cos_cone = math.cos(math.radians(min(float(max_cone_deg), 84.0)))

    forbid_faces = [set() for _ in range(n_faces)]
    candidates = []
    if len(net.i):
        fi_all = net.face[net.i]
        fj_all = net.face[net.j]
        va_all = net.vert[net.i]
        vb_all = net.vert[net.next[net.i]]
        if blocked:
            for idx in range(len(net.i)):
                u, v = int(va_all[idx]), int(vb_all[idx])
                if ((u, v) if u <= v else (v, u)) in blocked:
                    f1, f2 = int(fi_all[idx]), int(fj_all[idx])
                    forbid_faces[f1].add(f2)
                    forbid_faces[f2].add(f1)
        dots = np.clip(np.einsum('ij,ij->i', unit_n[fi_all], unit_n[fj_all]), -1.0, 1.0)
        valid = (net.kind[fi_all] == net.kind[fj_all]) & (~preserve[fi_all]) & (~preserve[fj_all]) & (dots >= cos_angle)
        if joined_existing is not None:
            valid &= joined_existing
        elens = np.linalg.norm(net.xyz[va_all] - net.xyz[vb_all], axis=1)
        for idx in np.flatnonzero(valid):
            u, v = int(va_all[idx]), int(vb_all[idx])
            if blocked and (((u, v) if u <= v else (v, u)) in blocked):
                continue
            f1, f2 = int(fi_all[idx]), int(fj_all[idx])
            deg = math.degrees(math.acos(float(dots[idx])))
            candidates.append((round(deg, 5), -round(float(elens[idx]), 7), min(f1, f2), max(f1, f2)))
    candidates.sort()

    parent = list(range(n_faces))
    sum_n = (unit_n * np.maximum(face_area, 1e-12)[:, None]).copy()
    n_min = unit_n.copy()
    n_max = unit_n.copy()
    members = [[f] for f in range(n_faces)]
    member_sets = [{f} for f in range(n_faces)]

    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x

    chart_merges = 0
    for _, _, f1, f2 in candidates:
        ra, rb = find(f1), find(f2)
        if ra == rb:
            continue
        if len(members[ra]) < len(members[rb]) or (len(members[ra]) == len(members[rb]) and ra > rb):
            ra, rb = rb, ra
        if forbid_faces[ra] and not forbid_faces[ra].isdisjoint(member_sets[rb]):
            continue
        cand_sum = sum_n[ra] + sum_n[rb]
        clen = float(np.linalg.norm(cand_sum))
        if clen < 1e-12:
            continue
        m = cand_sum / clen
        lo = np.minimum(n_min[ra], n_min[rb])
        hi = np.maximum(n_max[ra], n_max[rb])
        lb = float(np.sum(np.where(m >= 0.0, lo * m, hi * m)))
        if lb < cos_cone:
            all_f = members[ra] + members[rb]
            if float((unit_n[all_f] @ m).min()) < cos_cone:
                continue
        parent[rb] = ra
        sum_n[ra] = cand_sum
        n_min[ra] = lo
        n_max[ra] = hi
        members[ra].extend(members[rb])
        members[rb] = []
        member_sets[ra] |= member_sets[rb]
        member_sets[rb].clear()
        forbid_faces[ra] |= forbid_faces[rb]
        forbid_faces[rb].clear()
        chart_merges += 1

    face_tris = [[] for _ in range(n_faces)]
    for t_idx, tri in enumerate(net.tri.tolist()):
        face_tris[int(net.face[tri[0]])].append(t_idx)

    charts = []
    for root in range(n_faces):
        if parent[root] != root or preserve[root]:
            continue
        group = members[root]
        if not group:
            continue
        if len(group) == 1:
            _project_single_face_clean(net, group[0], unit_n[group[0]], face_tris=face_tris)
            charts.append(group)
            continue
        t_axis, b_axis = _tangent_basis(sum_n[root])
        loop_ids = np.concatenate([np.arange(net.start[f], net.start[f] + net.total[f]) for f in group])
        pts = net.xyz[net.vert[loop_ids]]
        proj = np.column_stack((pts @ t_axis, pts @ b_axis))
        proj -= proj.min(axis=0)
        net.uv[loop_ids] = proj
        t_indices = [ti for f in group for ti in face_tris[f]]
        if t_indices:
            tri_arr = net.tri[t_indices]
            tri_faces = net.face[tri_arr[:, 0]]
            peeled = _chart_overlapping_faces(net.uv[tri_arr], tri_faces)
            if peeled:
                kept = [f for f in group if f not in peeled]
                if len(kept) == 1:
                    _project_single_face_clean(net, kept[0], unit_n[kept[0]], face_tris=face_tris)
                    charts.append(kept)
                elif kept:
                    charts.append(kept)
                for pf in sorted(peeled):
                    _project_single_face_clean(net, pf, unit_n[pf], face_tris=face_tris)
                    charts.append([pf])
                continue
        charts.append(group)

    # Space projected charts onto disjoint cells so distinct charts never alias in net.islands().
    if charts:
        spans = []
        loop_groups = []
        for group in charts:
            lids = np.concatenate([np.arange(net.start[f], net.start[f] + net.total[f]) for f in group])
            loop_groups.append(lids)
            spans.append(np.ptp(net.uv[lids], axis=0))
        stride = max(float(np.max(spans)) * 1.5, 1.0) + 1.0
        if preserve.any():
            p_loops = preserve[net.face]
            base_x = float(net.uv[p_loops, 0].max()) + stride
        else:
            base_x = 0.0
        cols = max(1, int(math.ceil(math.sqrt(len(charts)))))
        for idx, lids in enumerate(loop_groups):
            lo = net.uv[lids].min(axis=0)
            net.uv[lids] = (net.uv[lids] - lo) + np.array([base_x + (idx % cols) * stride, (idx // cols) * stride])

    dev_merged = 0
    if develop_merges and len(charts) > 1:
        live_area = float(face_area[~preserve].sum())
        est_px = math.sqrt(0.75 * tex_size * tex_size / max(live_area, 1e-12))
        dev_ang = angle_deg if develop_angle_deg is None else develop_angle_deg
        dev = develop_charts(
            net,
            pixels=est_px,
            sharp_edges=blocked,
            preserve_faces=preserve,
            max_dihedral_deg=dev_ang,
            gutter_px=gutter_px,
        )
        dev_merged = dev['merged']

    island = net.islands()
    shared_edges = len(net.i)
    split_edges = int((~net.joined()).sum()) if shared_edges else 0
    return dict(
        initial_faces=n_faces,
        island_count=int(len(np.unique(island))),
        chart_merges=chart_merges,
        develop_merges=dev_merged,
        shared_edges=shared_edges,
        split_edges=split_edges,
        raw_split_pct=round(100.0 * split_edges / max(1, shared_edges), 4),
    )


def merge_charts(
    xyz,
    faces,
    angle_deg=DEFAULT_CHART_ANGLE,
    max_cone_deg=DEFAULT_CONE_ANGLE,
    sharp_edges=None,
    uv_seams=None,
    groups=None,
    existing_uv=None,
    respect_uv_seams=False,
    develop_merges=True,
    develop_angle_deg=None,
    tex_size=FULL,
    gutter_px=GUTTER,
):
    """Build a Net from 3D (xyz, faces) and run smooth/developable chart merging.
    Returns dict(uv, chart_ids, net, stats)."""
    xyz_arr = np.asarray(xyz, dtype=np.float64)
    _validate_finite(xyz_arr, 'xyz')
    if isinstance(faces, np.ndarray) and faces.ndim == 2:
        total = np.full(len(faces), faces.shape[1], dtype=np.int64)
        vert = faces.astype(np.int64).ravel()
    else:
        total = np.array([len(f) for f in faces], dtype=np.int64)
        vert = np.array([int(v) for f in faces for v in f], dtype=np.int64)
    init_uv = np.zeros((len(vert), 2), dtype=np.float64)
    kind = None if groups is None else np.asarray(groups, dtype=np.int64)
    net = Net(total, vert, xyz_arr, init_uv, kind=kind)
    if existing_uv is not None:
        net.uv = _normalize_uv_input(existing_uv, net)
        _validate_finite(net.uv, 'existing_uv')
    stats = merge_charts_net(
        net,
        angle_deg=angle_deg,
        max_cone_deg=max_cone_deg,
        sharp_edges=sharp_edges,
        uv_seams=uv_seams,
        respect_uv_seams=respect_uv_seams,
        develop_merges=develop_merges,
        develop_angle_deg=develop_angle_deg,
        tex_size=tex_size,
        gutter_px=gutter_px,
    )
    return dict(uv=net.uv.copy(), chart_ids=net.islands(), net=net, stats=stats)


def orient_islands(
    uv,
    loop_island,
    n_islands,
    est_px=256.0,
    gutter_px=GUTTER,
    angle_step_deg=DEFAULT_ANGLE_STEP,
    lock_orientation=None,
):
    """Find the minimum padded-bbox orientation per island over [0, 90) degrees in angle_step_deg
    steps. Islands with lock_orientation[k] == True keep exact 0-degree orientation.
    Returns (local_uv, spans, angles_rad)."""
    uv = np.asarray(uv, dtype=np.float64)
    ix = np.asarray(loop_island, dtype=np.int64)
    if not n_islands:
        return uv.copy(), np.zeros((0, 2), dtype=np.float64), np.zeros(0, dtype=np.float64)
    locked = np.zeros(n_islands, dtype=bool) if lock_orientation is None else np.asarray(lock_orientation, dtype=bool)
    step = int(angle_step_deg) if angle_step_deg is not None else 90
    degs = [0] if step <= 0 or step >= 90 else list(range(0, 90, step))
    cost = np.full(n_islands, np.inf, dtype=np.float64)
    angles = np.zeros(n_islands, dtype=np.float64)
    org = np.zeros((n_islands, 2), dtype=np.float64)
    span = np.zeros((n_islands, 2), dtype=np.float64)
    x, y = uv[:, 0], uv[:, 1]
    for deg in degs:
        a = math.radians(deg)
        c, s = math.cos(a), math.sin(a)
        rot = uv if deg == 0 else np.column_stack((c * x - s * y, s * x + c * y))
        low = np.full((n_islands, 2), np.inf, dtype=np.float64)
        high = np.full((n_islands, 2), -np.inf, dtype=np.float64)
        np.minimum.at(low, ix, rot)
        np.maximum.at(high, ix, rot)
        here = np.prod((high - low) * est_px + gutter_px, axis=1)
        better = (here + 1e-9 < cost) if deg > 0 else np.ones(n_islands, dtype=bool)
        if deg > 0:
            better &= ~locked
        cost[better] = here[better]
        org[better] = low[better]
        span[better] = (high - low)[better]
        angles[better] = a
    c_arr = np.cos(angles)[ix]
    s_arr = np.sin(angles)[ix]
    local = np.column_stack((c_arr * x - s_arr * y, s_arr * x + c_arr * y)) - org[ix]
    return local, np.maximum(span, 1e-12), angles


def _subtract_rect(free, obs, min_dim=1):
    """Subtract obstacle rectangle (ox, oy, ow, oh) from a list of disjoint free rectangles."""
    ox, oy, ow, oh = obs
    ox2, oy2 = ox + ow, oy + oh
    out = []
    for x, y, w, h in free:
        x2, y2 = x + w, y + h
        if ox2 <= x or ox >= x2 or oy2 <= y or oy >= y2:
            out.append((x, y, w, h))
            continue
        ix0, ix1 = max(x, ox), min(x2, ox2)
        if ix0 - x >= min_dim:
            out.append((x, y, ix0 - x, h))
        if x2 - ix1 >= min_dim:
            out.append((ix1, y, x2 - ix1, h))
        if oy - y >= min_dim and ix1 - ix0 >= min_dim:
            out.append((ix0, y, ix1 - ix0, oy - y))
        if y2 - oy2 >= min_dim and ix1 - ix0 >= min_dim:
            out.append((ix0, oy2, ix1 - ix0, y2 - oy2))
    return out


def _pack_guillotine(boxes, size, order, allow_rotate, free_init=None, min_rem=1):
    """Best short-side fit guillotine packer over disjoint free rectangles."""
    free = [(0, 0, size, size)] if free_init is None else list(free_init)
    out = np.empty((len(boxes), 3), dtype=np.int64)
    dims = boxes.tolist()
    rot_ok = allow_rotate.tolist()
    for i in order.tolist():
        u, v = dims[i]
        can_rot = rot_ok[i] and u != v
        best_s0 = size + 1
        best_s1 = size + 1
        best_j = -1
        best_spin = 0
        for j, (_, _, w, h) in enumerate(free):
            if u <= w and v <= h:
                s0 = w - u if (w - u) < (h - v) else h - v
                s1 = h - v if (w - u) < (h - v) else w - u
                if s0 < best_s0 or (s0 == best_s0 and s1 < best_s1):
                    best_s0, best_s1, best_j, best_spin = s0, s1, j, 0
            if can_rot and v <= w and u <= h:
                s0 = w - v if (w - v) < (h - u) else h - u
                s1 = h - u if (w - v) < (h - u) else w - v
                if s0 < best_s0 or (s0 == best_s0 and s1 < best_s1):
                    best_s0, best_s1, best_j, best_spin = s0, s1, j, 1
        if best_j < 0:
            return None
        x, y, w, h = free.pop(best_j)
        if best_spin:
            u, v = v, u
        out[i] = (x, y, best_spin)
        right, above = w - u, h - v
        if right >= min_rem:
            free.append((x + u, y, right, h if right > above else v))
        if above >= min_rem:
            free.append((x, y + v, u if right > above else w, above))
    return out


def _pack_skyline(boxes, size, order, allow_rotate):
    """Skyline Bottom-Left packer with orthogonal rotation and contour merging."""
    sky = [(0, 0, size)]  # (x, y, width)
    out = np.empty((len(boxes), 3), dtype=np.int64)
    dims = boxes.tolist()
    rot_ok = allow_rotate.tolist()
    for i in order.tolist():
        bw, bh = dims[i]
        tries = ((bw, bh, 0), (bh, bw, 1)) if (rot_ok[i] and bw != bh) else ((bw, bh, 0),)
        best_top = size + 1
        best_y = size + 1
        best_x = size + 1
        best_idx = -1
        best_u = best_v = best_spin = 0
        n_sky = len(sky)
        for u, v, spin in tries:
            if u > size or v > size:
                continue
            for j in range(n_sky):
                sx = sky[j][0]
                if sx + u > size:
                    break
                # Find max y across contiguous skyline segments spanning [sx, sx + u)
                rem = u
                k = j
                y = 0
                while rem > 0 and k < n_sky:
                    sy = sky[k][1]
                    if sy > y:
                        y = sy
                    rem -= sky[k][2]
                    k += 1
                if rem > 0:
                    continue
                top = y + v
                if top <= size and (top < best_top or (top == best_top and (y < best_y or (y == best_y and sx < best_x)))):
                    best_top, best_y, best_x, best_idx = top, y, sx, j
                    best_u, best_v, best_spin = u, v, spin
        if best_idx < 0:
            return None
        out[i] = (best_x, best_y, best_spin)
        # Replace skyline span [best_x, best_x + best_u) with (best_x, best_top, best_u)
        end_x = best_x + best_u
        k = best_idx
        while k < len(sky) and sky[k][0] + sky[k][2] <= end_x:
            k += 1
        tail = []
        if k < len(sky) and sky[k][0] < end_x:
            rem_w = sky[k][0] + sky[k][2] - end_x
            tail.append((end_x, sky[k][1], rem_w))
            k += 1
        sky[best_idx:k] = [(best_x, best_top, best_u)] + tail
        # Merge adjacent segments with identical height
        merged = [sky[0]]
        for seg in sky[1:]:
            prev = merged[-1]
            if prev[1] == seg[1]:
                merged[-1] = (prev[0], prev[1], prev[2] + seg[2])
            else:
                merged.append(seg)
        sky = merged
    return out


def pack_rectangles(boxes, size, allow_rotate=None, free_rects=None, min_rem=1):
    """Pack integer (w, h) boxes into [0, size] x [0, size] with zero overlap.
    Tries deterministic Guillotine BSSF and Skyline Bottom-Left strategies.
    Returns (N, 3) int64 array of (x, y, spin) or None if the boxes do not fit."""
    boxes = np.asarray(boxes, dtype=np.int64).reshape(-1, 2)
    n = len(boxes)
    if n == 0:
        return np.zeros((0, 3), dtype=np.int64)
    if (boxes <= 0).any():
        raise ValueError('rectangle dimensions must be positive')
    rot = np.ones(n, dtype=bool) if allow_rotate is None else np.asarray(allow_rotate, dtype=bool)
    if (boxes[~rot].max(initial=0) > size) or (boxes.max() > size):
        return None
    free_area = int(size) * int(size) if free_rects is None else sum(int(w) * int(h) for _, _, w, h in free_rects)
    if int(boxes.prod(axis=1).sum()) > free_area:
        return None
    order_side = np.argsort(-2 * boxes.max(axis=1) - boxes.min(axis=1), kind='stable')
    order_area = np.argsort(-boxes[:, 0] * boxes[:, 1], kind='stable')
    order_max = np.argsort(-boxes.max(axis=1), kind='stable')
    if free_rects is not None:
        for order in (order_side, order_area, order_max):
            got = _pack_guillotine(boxes, size, order, rot, free_init=free_rects, min_rem=min_rem)
            if got is not None:
                return got
        return None
    for fn, order in (
        (_pack_guillotine, order_side),
        (_pack_skyline, order_side),
        (_pack_skyline, order_area),
        (_pack_guillotine, order_max),
    ):
        got = fn(boxes, size, order, rot) if fn is _pack_skyline else fn(boxes, size, order, rot, min_rem=min_rem)
        if got is not None:
            return got
    return None


def measure_uv_layout(net, tex_size=FULL, scale_by_kind=None, verify_raster=False):
    """Measure UV chart telemetry on net after float32 quantization: island_count, raw_split_pct,
    occupancy_pct, overlap_count (bbox + intra-island triangle folds), tri_overlap_count,
    min_gutter_px, border_margin_px, and uniform texel density stats."""
    _validate_finite(net.xyz, 'net.xyz')
    _validate_finite(net.uv, 'net.uv')
    n_faces = len(net.total)
    if not n_faces:
        return dict(
            island_count=0,
            shared_edges=0,
            split_edges=0,
            raw_split_pct=0.0,
            occupancy_pct=0.0,
            overlap_count=0,
            bbox_overlap_count=0,
            intra_overlap_count=0,
            inter_tri_overlap_count=0,
            tri_overlap_count=0,
            min_gutter_px=None,
            border_margin_px=None,
            texel_density_px_per_unit=0.0,
            texel_density_ratio_max_min=1.0,
        )
    uv_f32 = net.uv.astype(np.float32).astype(np.float64)
    island = net.islands()
    keys, inv = np.unique(island, return_inverse=True)
    n_islands = len(keys)
    shared_edges = len(net.i)
    split_edges = int((~net.joined()).sum()) if shared_edges else 0
    raw_split_pct = 100.0 * split_edges / max(1, shared_edges)

    loop_isl = inv[net.face]
    lo = np.full((n_islands, 2), np.inf, dtype=np.float64)
    hi = np.full((n_islands, 2), -np.inf, dtype=np.float64)
    np.minimum.at(lo, loop_isl, uv_f32)
    np.maximum.at(hi, loop_isl, uv_f32)
    px_lo = lo * float(tex_size)
    px_hi = hi * float(tex_size)

    # Exact sweep-line pairwise bbox separation in pixels on float32-quantized UVs.
    order = np.argsort(px_lo[:, 0], kind='stable')
    x0 = px_lo[:, 0]
    y0 = px_lo[:, 1]
    x1 = px_hi[:, 0]
    y1 = px_hi[:, 1]
    bbox_overlap_count = 0
    overlap_pairs = []
    best_gap = float('inf')
    for idx_a in range(n_islands):
        a = int(order[idx_a])
        ax1, ay0, ay1 = float(x1[a]), float(y0[a]), float(y1[a])
        for idx_b in range(idx_a + 1, n_islands):
            b = int(order[idx_b])
            dx = float(x0[b]) - ax1
            if dx > 0.0 and dx >= best_gap:
                break
            dy = max(float(y0[b]) - ay1, ay0 - float(y1[b]))
            sep = dx if dx >= dy else dy
            if sep < 0.0:
                bbox_overlap_count += 1
                overlap_pairs.append((a, b))
            if sep < best_gap:
                best_gap = sep

    min_gutter_px = None if n_islands < 2 else float(best_gap)
    border_margin_px = float(min(px_lo.min(), float(tex_size) - px_hi.max()))

    tri_uv = uv_f32[net.tri]
    tri_isl = inv[net.face[net.tri[:, 0]]] if len(net.tri) else np.zeros(0, dtype=np.int64)
    isl_tri_groups = {int(tri_isl[g[0]]): g for g in _groups(tri_isl)} if len(tri_isl) else {}
    intra_overlap_count = 0
    for g in isl_tri_groups.values():
        if len(g) > 1:
            intra_overlap_count += _count_tri_overlaps(tri_uv[g], eps=EPS)
    inter_tri_overlap_count = 0
    for a, b in overlap_pairs:
        ga, gb = isl_tri_groups.get(a), isl_tri_groups.get(b)
        if ga is not None and gb is not None:
            inter_tri_overlap_count += _count_inter_tri_overlaps(tri_uv[ga], tri_uv[gb], eps=EPS)
    tri_overlap_count = int(intra_overlap_count + inter_tri_overlap_count)
    overlap_count = int(bbox_overlap_count + intra_overlap_count)

    e1 = tri_uv[:, 1] - tri_uv[:, 0]
    e2 = tri_uv[:, 2] - tri_uv[:, 0]
    uv_tri_area = np.abs(e1[:, 0] * e2[:, 1] - e1[:, 1] * e2[:, 0]) * 0.5
    occupancy_pct = float(uv_tri_area.sum()) * 100.0

    p = net.xyz[net.vert[net.tri]]
    world_area = np.linalg.norm(np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0]), axis=1) * 0.5
    mass = np.bincount(tri_isl, weights=world_area, minlength=n_islands)
    ink = np.bincount(tri_isl, weights=uv_tri_area, minlength=n_islands)
    scales = scale_by_kind or {}
    isl_kind = np.zeros(n_islands, dtype=np.int64)
    isl_kind[inv] = net.kind
    weights = np.array([float(scales.get(int(k), 1.0)) for k in isl_kind], dtype=np.float64)
    live = (mass > 1e-14) & (ink > 1e-14) & (weights > 0.0)
    if live.any():
        norm_density = np.sqrt(ink[live] / mass[live]) * float(tex_size) / weights[live]
        td_med = float(np.median(norm_density))
        td_ratio = float(norm_density.max() / max(norm_density.min(), 1e-18))
    else:
        td_med, td_ratio = 0.0, 1.0

    out = dict(
        island_count=int(n_islands),
        shared_edges=int(shared_edges),
        split_edges=int(split_edges),
        raw_split_pct=round(float(raw_split_pct), 4),
        occupancy_pct=round(float(occupancy_pct), 4),
        overlap_count=overlap_count,
        bbox_overlap_count=int(bbox_overlap_count),
        intra_overlap_count=int(intra_overlap_count),
        inter_tri_overlap_count=int(inter_tri_overlap_count),
        tri_overlap_count=tri_overlap_count,
        min_gutter_px=min_gutter_px,
        border_margin_px=border_margin_px,
        texel_density_px_per_unit=round(td_med, 4),
        texel_density_ratio_max_min=round(td_ratio, 6),
    )
    if verify_raster:
        grid, shared = raster(tri_uv, island[net.face[net.tri[:, 0]]], (int(tex_size), int(tex_size)))
        out['raster_overlap_px'] = int(shared)
        out['raster_gap_px'] = nearest_gap(grid)
        out['raster_used_pct'] = round(float((grid >= 0).mean()) * 100.0, 4)
    return out


def _peel_non_authored_folds(net, authored, eps=EPS):
    """Peel any intra-island folded or overlapping triangles out of non-authored islands
    into clean per-face projections on disjoint UV offsets. Returns count of peeled faces."""
    if not len(net.tri):
        return 0
    island = net.islands()
    keys, inv = np.unique(island, return_inverse=True)
    n_islands = len(keys)
    is_authored = np.zeros(n_islands, dtype=bool)
    np.logical_or.at(is_authored, inv, authored)
    uv_q = net.uv.astype(np.float32).astype(np.float64)
    tri_isl = inv[net.face[net.tri[:, 0]]]
    isl_tri_groups = {int(tri_isl[g[0]]): g for g in _groups(tri_isl)}
    to_peel = []
    for k, g in isl_tri_groups.items():
        if is_authored[k] or len(g) <= 1:
            continue
        tri_arr = net.tri[g]
        tri_uv = uv_q[tri_arr]
        if _count_tri_overlaps(tri_uv, eps=eps) == 0:
            continue
        tri_faces = net.face[tri_arr[:, 0]]
        peeled = _chart_overlapping_faces(tri_uv, tri_faces, eps=eps)
        if not peeled:
            # Fallback if all triangles had flipped signs vs each other: peel higher-index faces.
            unique_f = sorted({int(f) for f in tri_faces.tolist()})
            peeled = set(unique_f[1:]) if len(unique_f) > 1 else set(unique_f)
        to_peel.extend(sorted(peeled))
    if not to_peel:
        return 0
    unit_n, _ = _net_face_normals(net)
    face_tris = [[] for _ in range(len(net.total))]
    for t_idx, tri in enumerate(net.tri.tolist()):
        face_tris[int(net.face[tri[0]])].append(t_idx)
    base_x = float(net.uv[:, 0].max()) + 4.0
    max_span = 1.0
    peeled_loops = []
    for pf in to_peel:
        _project_single_face_clean(net, pf, unit_n[pf], face_tris=face_tris)
        lids = np.arange(net.start[pf], net.start[pf] + net.total[pf])
        peeled_loops.append(lids)
        max_span = max(max_span, float(np.ptp(net.uv[lids], axis=0).max()))
    stride = max_span * 1.5 + 1.0
    cols = max(1, int(math.ceil(math.sqrt(len(peeled_loops)))))
    for idx, lids in enumerate(peeled_loops):
        lo = net.uv[lids].min(axis=0)
        net.uv[lids] = (net.uv[lids] - lo) + np.array([base_x + (idx % cols) * stride, (idx // cols) * stride])
    return len(to_peel)


def pack_net(
    net,
    tex_size=FULL,
    gutter_px=GUTTER,
    border_px=None,
    scale_by_kind=None,
    angle_step_deg=DEFAULT_ANGLE_STEP,
    authored_faces=None,
    authored_mode='pack',
    reserve_strip=False,
    binary_steps=20,
    verify_raster=False,
    allow_invalid_authored=False,
    _peel_depth=0,
):
    """Pack all UV islands of net into [0, 1] x [0, 1] with uniform physical texel density,
    multi-angle minimum-bbox orientation, strict post-float32 pixel gutters, and authored_uv
    pass-through/lock validation. Returns (strip_spot, telemetry)."""
    _validate_finite(net.xyz, 'net.xyz')
    _validate_finite(net.uv, 'net.uv')
    tex_size = int(tex_size)
    gutter_px = int(gutter_px)
    if tex_size <= 0 or gutter_px < 0:
        raise ValueError(f'invalid tex_size={tex_size} or gutter_px={gutter_px}')
    n_faces = len(net.total)
    if not n_faces:
        return None, measure_uv_layout(net, tex_size=tex_size, scale_by_kind=scale_by_kind, verify_raster=verify_raster)

    if authored_faces is None:
        authored = np.zeros(n_faces, dtype=bool)
    else:
        authored = np.asarray(authored_faces, dtype=bool)
        if authored.ndim != 1 or len(authored) != n_faces:
            raise ValueError(f'authored_faces length {len(authored)} != face count {n_faces}')
    if authored_mode not in ('pack', 'lock', 'passthrough'):
        raise ValueError(f'unknown authored_mode {authored_mode!r}')

    if authored_mode == 'passthrough' and (authored_faces is None or authored.all()):
        if not (np.isfinite(net.uv).all() and net.uv.min() >= 0.0 and net.uv.max() <= 1.0):
            raise ValueError('authored passthrough UVs must be finite and within [0, 1]')
        net.uv = net.uv.astype(np.float32).astype(np.float64)
        tel = measure_uv_layout(net, tex_size=tex_size, scale_by_kind=scale_by_kind, verify_raster=verify_raster)
        if not allow_invalid_authored:
            if tel['overlap_count'] > 0 or tel['tri_overlap_count'] > 0:
                raise ValueError(
                    f'authored passthrough UVs contain overlaps (overlap_count={tel["overlap_count"]}, '
                    f'tri_overlap_count={tel["tri_overlap_count"]})'
                )
            if tel['min_gutter_px'] is not None and tel['min_gutter_px'] < float(gutter_px):
                raise ValueError(
                    f'authored passthrough UV gutter {tel["min_gutter_px"]:.6f} px < required {gutter_px} px after float32 quantization'
                )
        tel['px_per_unit'] = tel['texel_density_px_per_unit']
        return None, tel

    # Repair any uncharted zero-area non-authored faces with a local 3D plane projection.
    face_uv_area = net.areas()
    for f in np.flatnonzero((np.abs(face_uv_area) < 1e-14) & (~authored)):
        lids = np.arange(net.start[f], net.start[f] + net.total[f])
        pts = net.xyz[net.vert[lids]]
        t_axis, b_axis = _tangent_basis(_normal(pts))
        net.uv[lids] = np.column_stack(((pts - pts[0]) @ t_axis, (pts - pts[0]) @ b_axis))

    island = net.islands()
    keys, inv = np.unique(island, return_inverse=True)
    n_islands = len(keys)
    is_authored = np.zeros(n_islands, dtype=bool)
    np.logical_or.at(is_authored, inv, authored)
    locked_isl = is_authored if authored_mode in ('lock', 'passthrough') else np.zeros(n_islands, dtype=bool)

    # Reject folded/self-overlapping authored islands upfront unless explicitly allowed.
    if is_authored.any() and not allow_invalid_authored and len(net.tri):
        tri_isl_pre = inv[net.face[net.tri[:, 0]]]
        uv_pre_f32 = net.uv.astype(np.float32).astype(np.float64)
        for k in np.flatnonzero(is_authored):
            sel = tri_isl_pre == k
            if int(sel.sum()) > 1 and _count_tri_overlaps(uv_pre_f32[net.tri[sel]], eps=EPS) > 0:
                raise ValueError(f'authored UV island {int(keys[k])} has self-overlapping or folded triangles')

    # Flip negative-area non-authored islands so all packed charts have positive orientation.
    isl_signed = np.bincount(inv, weights=net.areas(), minlength=n_islands)
    flip_isl = (isl_signed < 0.0) & (~is_authored)
    if flip_isl.any():
        net.uv[flip_isl[inv[net.face]], 0] *= -1.0

    # Uniform physical texel density: UV area strictly proportional to 3D surface area * weight^2.
    p = net.xyz[net.vert[net.tri]]
    world = np.linalg.norm(np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0]), axis=1) * 0.5
    tri_isl = inv[net.face[net.tri[:, 0]]]
    mass = np.bincount(tri_isl, weights=world, minlength=n_islands)
    ink = np.bincount(inv, weights=np.abs(net.areas()), minlength=n_islands)
    scales = scale_by_kind or {}
    isl_kind = np.zeros(n_islands, dtype=np.int64)
    isl_kind[inv] = net.kind
    weights = np.array([float(scales.get(int(k), 1.0)) for k in isl_kind], dtype=np.float64)
    corr = np.ones(n_islands, dtype=np.float64)
    scalable = (~locked_isl) & (mass > 1e-18) & (ink > 1e-18)
    corr[scalable] = weights[scalable] * np.sqrt(mass[scalable] / ink[scalable])

    loop_isl = inv[net.face]
    work_uv = net.uv * corr[loop_isl, None]
    pack_mask = ~locked_isl
    pack_ids = np.flatnonzero(pack_mask)

    pad_extra = max(0, (0 if border_px is None else int(border_px)) - (gutter_px + 1) // 2)
    pack_size = tex_size - 2 * pad_extra
    if pack_size <= gutter_px:
        raise ValueError(f'pack_size {pack_size} too small for gutter_px {gutter_px}')

    free_rects = None
    if locked_isl.any():
        locked_loops = locked_isl[loop_isl]
        if not (np.isfinite(net.uv[locked_loops]).all() and net.uv[locked_loops].min() >= 0.0 and net.uv[locked_loops].max() <= 1.0):
            raise ValueError('locked authored UVs must be finite and within [0, 1]')
        # Quantize locked UVs to float32 before obstacle subtraction and pairwise gutter validation.
        net.uv[locked_loops] = net.uv[locked_loops].astype(np.float32).astype(np.float64)
        locked_ids = np.flatnonzero(locked_isl)
        locked_boxes = []
        free_rects = [(0, 0, pack_size, pack_size)]
        half_g = gutter_px * 0.5 + GUTTER_GUARD_PX
        for k in locked_ids:
            pts = net.uv[loop_isl == k]
            u0, v0 = pts.min(axis=0) * float(tex_size)
            u1, v1 = pts.max(axis=0) * float(tex_size)
            locked_boxes.append((float(u0), float(v0), float(u1), float(v1)))
            ox0 = max(0, int(math.floor(u0 - half_g)) - pad_extra)
            oy0 = max(0, int(math.floor(v0 - half_g)) - pad_extra)
            ox1 = min(pack_size, int(math.ceil(u1 + half_g)) - pad_extra)
            oy1 = min(pack_size, int(math.ceil(v1 + half_g)) - pad_extra)
            if ox1 > ox0 and oy1 > oy0:
                free_rects = _subtract_rect(free_rects, (ox0, oy0, ox1 - ox0, oy1 - oy0), min_dim=max(1, gutter_px))
        if not allow_invalid_authored and len(locked_boxes) >= 2:
            for a_idx in range(len(locked_boxes)):
                ax0, ay0, ax1, ay1 = locked_boxes[a_idx]
                for b_idx in range(a_idx + 1, len(locked_boxes)):
                    bx0, by0, bx1, by1 = locked_boxes[b_idx]
                    sep = max(bx0 - ax1, ax0 - bx1, by0 - ay1, ay0 - by1)
                    if sep < 0.0:
                        raise ValueError(f'locked authored UV islands overlap (sep={sep:.6f} px)')
                    if sep < float(gutter_px):
                        raise ValueError(
                            f'locked authored UV gutter {sep:.6f} px < required {gutter_px} px after float32 quantization'
                        )

    if not len(pack_ids) and not reserve_strip:
        net.uv = net.uv.astype(np.float32).astype(np.float64)
        tel = measure_uv_layout(net, tex_size=tex_size, scale_by_kind=scale_by_kind, verify_raster=verify_raster)
        tel['px_per_unit'] = tel['texel_density_px_per_unit']
        return None, tel

    est_area = max(float((mass[pack_mask] * (weights[pack_mask] ** 2)).sum()), 1e-12) if len(pack_ids) else 1.0
    free_area = float(pack_size * pack_size) if free_rects is None else float(sum(w * h for _, _, w, h in free_rects))
    est_px = math.sqrt(0.75 * max(free_area, 1.0) / est_area)
    local_uv, all_spans, _ = orient_islands(
        work_uv,
        loop_isl,
        n_islands,
        est_px=est_px,
        gutter_px=gutter_px,
        angle_step_deg=angle_step_deg,
        lock_orientation=is_authored,
    )

    pack_spans = all_spans[pack_ids]
    rot_flags = ~is_authored[pack_ids]
    strip_box = np.array([STRIP_PX[0] + gutter_px, STRIP_PX[1] + gutter_px], dtype=np.int64) if reserve_strip else None
    if reserve_strip:
        rot_all = np.append(rot_flags, True)
    else:
        rot_all = rot_flags

    if len(pack_spans):
        max_span = float(pack_spans.max())
        sum_box_area = float(pack_spans.prod(axis=1).sum())
        avail_area = max(free_area - (float(strip_box.prod()) if reserve_strip else 0.0), 1.0)
        hi = min((pack_size - gutter_px - GUTTER_GUARD_PX) / max(max_span, 1e-12),
                 math.sqrt(avail_area / max(sum_box_area, 1e-12)) * 1.1)
    else:
        hi = 1.0

    lo = 0.0
    best_placed = None
    best_boxes = None
    best_scale = 0.0

    def try_scale(t):
        if len(pack_spans):
            boxes = np.ceil(t * pack_spans + GUTTER_GUARD_PX).astype(np.int64) + gutter_px
        else:
            boxes = np.zeros((0, 2), dtype=np.int64)
        if reserve_strip:
            boxes = np.vstack((boxes, strip_box[None, :]))
        placed = pack_rectangles(boxes, pack_size, allow_rotate=rot_all, free_rects=free_rects, min_rem=max(1, gutter_px))
        return placed, boxes

    if not len(pack_spans) and reserve_strip:
        placed, boxes = try_scale(1.0)
        if placed is None:
            raise ValueError('fastener strip does not fit around locked authored UVs')
        best_placed, best_boxes, best_scale = placed, boxes, 1.0
    else:
        for _ in range(int(binary_steps)):
            mid = 0.5 * (lo + hi)
            placed, boxes = try_scale(mid)
            if placed is not None:
                lo = mid
                best_placed, best_boxes, best_scale = placed, boxes, mid
            else:
                hi = mid

        if best_placed is None:
            placed, boxes = try_scale(lo * 0.5)
            if placed is None:
                raise ValueError('islands and gutters do not fit in atlas')
            best_placed, best_boxes, best_scale = placed, boxes, lo * 0.5

    spot = None
    if reserve_strip:
        sx, sy, sr = map(int, best_placed[-1])
        half_strip_pad = gutter_px // 2
        spot = ((sx + pad_extra + half_strip_pad, sy + pad_extra + half_strip_pad), bool(sr), 1)
        best_placed = best_placed[:-1]
        best_boxes = best_boxes[:-1]

    if len(pack_ids):
        isl_to_pack = np.full(n_islands, -1, dtype=np.int64)
        isl_to_pack[pack_ids] = np.arange(len(pack_ids), dtype=np.int64)
        p_idx = isl_to_pack[loop_isl]
        packed_loop = p_idx >= 0
        spin = best_placed[:, 2].astype(bool)
        sw = best_scale * pack_spans[:, 0]
        sh = best_scale * pack_spans[:, 1]
        placed_w = np.where(spin, sh, sw)
        placed_h = np.where(spin, sw, sh)
        box_w = np.where(spin, best_boxes[:, 1], best_boxes[:, 0]).astype(np.float64)
        box_h = np.where(spin, best_boxes[:, 0], best_boxes[:, 1]).astype(np.float64)
        ox = best_placed[:, 0].astype(np.float64) + float(pad_extra) + 0.5 * (box_w - placed_w)
        oy = best_placed[:, 1].astype(np.float64) + float(pad_extra) + 0.5 * (box_h - placed_h)

        lu = local_uv[packed_loop, 0] * best_scale
        lv = local_uv[packed_loop, 1] * best_scale
        lp = p_idx[packed_loop]
        turn = spin[lp]
        # 90-deg CCW rotation (sh - v, u) preserves positive orientation (det == +1).
        out_u = np.where(turn, sh[lp] - lv, lu) + ox[lp]
        out_v = np.where(turn, lu, lv) + oy[lp]
        net.uv[packed_loop, 0] = out_u / float(tex_size)
        net.uv[packed_loop, 1] = out_v / float(tex_size)

    net.uv = net.uv.astype(np.float32).astype(np.float64)
    if not (np.isfinite(net.uv).all() and net.uv.min() >= 0.0 and net.uv.max() <= 1.0):
        raise ValueError('packed UVs out of [0, 1] bounds')
    tel = measure_uv_layout(net, tex_size=tex_size, scale_by_kind=scale_by_kind, verify_raster=verify_raster)
    if tel['intra_overlap_count'] > 0 and _peel_depth < 3:
        peeled = _peel_non_authored_folds(net, authored, eps=EPS)
        if peeled > 0:
            return pack_net(
                net,
                tex_size=tex_size,
                gutter_px=gutter_px,
                border_px=border_px,
                scale_by_kind=scale_by_kind,
                angle_step_deg=angle_step_deg,
                authored_faces=authored_faces,
                authored_mode=authored_mode,
                reserve_strip=reserve_strip,
                binary_steps=binary_steps,
                verify_raster=verify_raster,
                allow_invalid_authored=allow_invalid_authored,
                _peel_depth=_peel_depth + 1,
            )
    if not allow_invalid_authored:
        if tel['overlap_count'] > 0 or tel['tri_overlap_count'] > 0:
            raise ValueError(
                f'packed UV layout has overlaps after float32 quantization '
                f'(overlap_count={tel["overlap_count"]}, tri_overlap_count={tel["tri_overlap_count"]})'
            )
        if tel['min_gutter_px'] is not None and tel['min_gutter_px'] < float(gutter_px):
            raise ValueError(
                f'packed UV gutter {tel["min_gutter_px"]:.6f} px < required {gutter_px} px after float32 quantization'
            )
    tel['px_per_unit'] = round(float(best_scale), 4)
    return spot, tel


def pack_uv_charts(
    xyz,
    faces,
    *,
    tex_size=FULL,
    gutter_px=GUTTER,
    border_px=None,
    angle_deg=DEFAULT_CHART_ANGLE,
    max_cone_deg=DEFAULT_CONE_ANGLE,
    angle_step_deg=DEFAULT_ANGLE_STEP,
    sharp_edges=None,
    uv_seams=None,
    groups=None,
    tag_weights=None,
    authored_uv=None,
    authored_faces=None,
    authored_mode='pack',
    preserve_authored_uv=False,
    develop_merges=True,
    develop_angle_deg=None,
    verify_raster=False,
    allow_invalid_authored=False,
):
    """Standalone pure-NumPy pipeline: chart-merge + uniform multi-angle rect packer + authored_uv hook.
    Works cleanly outside Blender for CPU preflights and Phase 1 procedural ship builds."""
    xyz_arr = np.asarray(xyz, dtype=np.float64)
    _validate_finite(xyz_arr, 'xyz')
    if isinstance(faces, np.ndarray) and faces.ndim == 2:
        total = np.full(len(faces), faces.shape[1], dtype=np.int64)
        vert = faces.astype(np.int64).ravel()
    else:
        total = np.array([len(f) for f in faces], dtype=np.int64)
        vert = np.array([int(v) for f in faces for v in f], dtype=np.int64)
    n_faces = len(total)
    kind = np.zeros(n_faces, dtype=np.int64) if groups is None else np.asarray(groups, dtype=np.int64)
    net = Net(total, vert, xyz_arr, np.zeros((len(vert), 2), dtype=np.float64), kind=kind)

    if authored_uv is not None:
        net.uv = _normalize_uv_input(authored_uv, net)
        if authored_faces is None:
            preserve_mask = np.ones(n_faces, dtype=bool) if (preserve_authored_uv or authored_mode in ('passthrough', 'lock', 'pack')) else np.zeros(n_faces, dtype=bool)
            _validate_finite(net.uv, 'authored_uv')
        else:
            preserve_mask = np.asarray(authored_faces, dtype=bool)
            if preserve_mask.ndim != 1 or len(preserve_mask) != n_faces:
                raise ValueError(f'authored_faces length {len(preserve_mask)} != face count {n_faces}')
            if preserve_mask.any():
                _validate_finite(net.uv[preserve_mask[net.face]], 'authored_uv')
    else:
        preserve_mask = np.zeros(n_faces, dtype=bool)

    merge_stats = None
    if not preserve_mask.all():
        merge_stats = merge_charts_net(
            net,
            angle_deg=angle_deg,
            max_cone_deg=max_cone_deg,
            sharp_edges=sharp_edges,
            uv_seams=uv_seams,
            preserve_faces=preserve_mask,
            develop_merges=develop_merges,
            develop_angle_deg=develop_angle_deg,
            tex_size=tex_size,
            gutter_px=gutter_px,
        )
    else:
        shared_edges = len(net.i)
        split_edges = int((~net.joined()).sum()) if shared_edges else 0
        merge_stats = dict(
            initial_faces=n_faces,
            island_count=int(len(np.unique(net.islands()))),
            chart_merges=0,
            develop_merges=0,
            shared_edges=shared_edges,
            split_edges=split_edges,
            raw_split_pct=round(100.0 * split_edges / max(1, shared_edges), 4),
        )

    eff_mode = 'pack' if not preserve_mask.any() else authored_mode
    _, telemetry = pack_net(
        net,
        tex_size=tex_size,
        gutter_px=gutter_px,
        border_px=border_px,
        scale_by_kind=tag_weights,
        angle_step_deg=angle_step_deg,
        authored_faces=preserve_mask,
        authored_mode=eff_mode,
        reserve_strip=False,
        verify_raster=verify_raster,
        allow_invalid_authored=allow_invalid_authored,
    )
    return dict(
        uv=net.uv.astype(np.float32),
        chart_ids=net.islands(),
        net=net,
        telemetry=telemetry,
        merge_stats=merge_stats,
    )


# ---------------------------------------------------------------------------------------------------------- Blender
def _moving_or_inside(o):
    import diet
    return diet.moving(o) or diet.is_inside(o)


def _length(objs):
    p = np.concatenate([np.array([tuple(o.matrix_world @ v.co) for v in o.data.vertices]) for o in objs if len(o.data.vertices)])
    return float(np.ptp(p, axis=0).max())


def _get(data, name, kind, width=1):
    out = np.empty(len(data) * width, kind)
    data.foreach_get(name, out)
    return out.reshape(-1, width) if width > 1 else out


def _meshes(objs):
    """One object per mesh: two objects on one mesh share one set of UVs."""
    seen = {}
    for o in objs:
        if len(o.data.polygons):
            seen.setdefault(o.data.name, o)
    return list(seen.values())


def break_faces(objs, length):
    """{object name: mask} of the faces only a broken ship shows: another surface stands in front of every part of them, and
    no battle view (tri_report.py, the camera's whole range) reaches one. The belly, which faces open space, is not among
    them, and neither is anything that turns or opens."""
    import bpy
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    import tri_report
    solid = [o for o in bpy.data.objects if o.type == 'MESH' and not o.hide_render and not _moving_or_inside(o)]
    points, faces = [], []
    for o in solid:
        base, M = len(points), o.matrix_world
        points += [M @ v.co for v in o.data.vertices]
        faces += [[base + v for v in p.vertices] for p in o.data.polygons]
    tree = BVHTree.FromPolygons(points, faces)
    views = [Vector(-tri_report._view_basis(el, az)[0]) for el, az in tri_report.views()][::-1]     # from above first
    lift, out = length * 2e-5, {}

    def seen(p, n):
        for d in views:
            facing = n.dot(d)
            if abs(facing) > .02 and tree.ray_cast(p + n * (lift if facing > 0 else -lift), d)[0] is None:
                return True
        return False

    for o in objs:
        mask = np.zeros(len(o.data.polygons), bool)
        if o.data.users == 1 and not _moving_or_inside(o) and not o.modifiers:
            M = o.matrix_world
            R = M.to_3x3().inverted().transposed()
            for p in o.data.polygons:
                n = (R @ p.normal).normalized()
                c = M @ p.center
                if n.length < .5 or tree.ray_cast(c + n * lift, n)[0] is None:
                    continue
                corner = [M @ o.data.vertices[v].co for v in p.vertices]
                cuts = min(6, 1 + int(max((q - c).length for q in corner) / (.01 * length)))     # a broad face, more points
                spots = [c] + [c.lerp(q, .9 * k / cuts) for q in corner for k in range(cuts, 0, -1)]
                mask[p.index] = not any(tree.ray_cast(q + n * lift, n)[0] is None or seen(q, n) for q in spots)
        out[o.name] = mask
    return out


def _pieces(me):
    """The loose pieces of a mesh, each (vertex ids, face ids)."""
    n = len(me.vertices)
    e = _get(me.edges, 'vertices', np.int64, 2)
    root = np.arange(n)
    a, b = e[:, 0], e[:, 1]
    while len(a):
        np.minimum.at(root, np.maximum(a, b), np.minimum(a, b))
        while np.any(root != root[root]):
            root = root[root]
        a, b = root[a], root[b]
        keep = a != b
        a, b = a[keep], b[keep]
    start = _get(me.polygons, 'loop_start', np.int64)
    of_face = root[_get(me.loops, 'vertex_index', np.int64)[start]]
    verts, faces = np.argsort(root, kind='stable'), np.argsort(of_face, kind='stable')
    vkeys, fkeys = root[verts], of_face[faces]
    for k in np.unique(fkeys):
        yield (verts[np.searchsorted(vkeys, k):np.searchsorted(vkeys, k, 'right')],
               faces[np.searchsorted(fkeys, k):np.searchsorted(fkeys, k, 'right')])


def _studs(objs, length):
    """Every fastener of the hull, with its object, its faces and its zone."""
    out = []
    for o in objs:
        me = o.data
        if o.modifiers or _moving_or_inside(o):
            continue
        M = np.array(o.matrix_world)
        xyz = _get(me.vertices, 'co', np.float32, 3).astype(float) @ M[:3, :3].T + M[:3, 3]
        middle = (xyz.min(axis=0) + xyz.max(axis=0)) / 2
        for verts, faces in _pieces(me):
            if not 4 <= len(verts) <= 240 or (len(verts) > 40 and len(verts) % 3):
                continue
            co = xyz[verts]
            if len(verts) <= 40 and np.ptp(co, axis=0).max() > 2 * STUD_MAX * length and len(verts) % 3:
                continue
            local = {int(v): k for k, v in enumerate(verts)}
            loops = [tuple(local[v] for v in me.polygons[f].vertices) for f in faces]
            got = fastener(co, loops, length, co.mean(axis=0) - middle)
            if got:
                slot = min(me.polygons[int(faces[0])].material_index, max(0, len(me.materials) - 1))
                mat = me.materials[slot] if len(me.materials) else None
                out.append(dict(got, object=o, faces=faces, zone=mat.name if mat else ''))
    return out


def _open(stud, length):
    """How much of the light its painted faces could catch nothing within a tenth of the ship blocks, 0 to 1. A stud under a
    roof scores low, and so does one sunk in its plate with only the tip showing."""
    import bpy
    scene, graph, me = bpy.context.scene, bpy.context.evaluated_depsgraph_get(), stud['object'].data
    place = stud['object'].matrix_world
    turned = place.to_3x3().inverted_safe().transposed()
    got = area = 0
    for f, hidden in zip(stud['faces'], stud['hidden']):
        if hidden:
            continue
        face = me.polygons[int(f)]
        n = (turned @ face.normal).normalized()
        side = n.orthogonal().normalized()
        over, start = n.cross(side), place @ face.center + n * stud['width'] * .02
        area += face.area
        got += face.area * sum(not scene.ray_cast(graph, start, side * x + over * y + n * z, distance=.1 * length)[0]
                               for x, y, z in RAYS) / len(RAYS)
    return got / area if area else 0


def _fold_studs(studs, length):
    """Step 3: mark the studs on their meshes, choose the painted one of each shape and return {shape: count}."""
    counts = {s: 0 for s in SHAPES}
    for shape in SHAPES:
        mine = [s for s in studs if s['shape'] == shape]
        counts[shape] = len(mine)
        if not mine:
            continue
        zones = [s['zone'] for s in mine]
        common = max(sorted(set(zones)), key=zones.count)
        usual = sorted((s for s in mine if s['zone'] == common), key=lambda s: s['width'])
        middle = usual[len(usual) // 2]['width']
        usual = [s for s in usual if s['width'] >= middle / 2]
        # the usual paint, and the stud that stands out furthest: every other one wears its light and shadow, and most rivets
        # of corsair_A19 are sunk until only the tip shows. A usual size settles a near tie; a scrap is no pattern for the rest.
        best = max(usual[::-(-len(usual) // 200)], key=lambda s: (round(_open(s, length), 1), -abs(s['width'] - middle)))
        for s in mine:
            s['flags'] = [PARKED if s is not best or h else PAINTED for h in s['hidden']]
    for o in {s['object'].name: s['object'] for s in studs}.values():
        flags = np.zeros(len(o.data.polygons), np.int32)
        for s in studs:
            if s['object'] == o:
                flags[s['faces']] = s['flags']
        at = o.data.attributes.get(STRIP) or o.data.attributes.new(STRIP, 'INT', 'FACE')
        at.data.foreach_set('value', flags)
    return counts


def _flags(me):
    at = me.attributes.get(STRIP)
    return _get(at.data, 'value', np.int32) if at else np.zeros(len(me.polygons), np.int32)


def _write_studs(studs, cells, res):
    """Put every stud's corners on the cell of its shape, half a pixel inside its edge."""
    by_mesh = {}
    for s in studs:
        by_mesh.setdefault(s['object'].name, (s['object'], []))[1].append(s)
    for o, mine in by_mesh.values():
        layer = o.data.uv_layers.active.data
        uv = _get(layer, 'uv', np.float32, 2)
        start = _get(o.data.polygons, 'loop_start', np.int64)
        for s in mine:
            for f, offsets in zip(s['faces'], s['uv']):
                uv[start[f]:start[f] + len(offsets)] = np.array(cells[s['shape']]) + offsets * (CELL / 2 - .5) / res
        layer.foreach_set('uv', uv.ravel())


def _net(objs, kinds):
    """The faces of these objects outside the strip as one Net, and where each of its loops lives."""
    total, vert, xyz, uv, kind, tri, home = [], [], [], [], [], [], []
    verts = loops = 0
    for o in objs:
        me = o.data
        me.calc_loop_triangles()
        keep = _flags(me) == 0
        n = _get(me.polygons, 'loop_total', np.int64)
        on = np.repeat(keep, n)
        M = np.array(o.matrix_world)
        new = np.cumsum(on) - 1 + loops
        t = _get(me.loop_triangles, 'loops', np.int64, 3)
        total.append(n[keep])
        vert.append(_get(me.loops, 'vertex_index', np.int64)[on] + verts)
        xyz.append(_get(me.vertices, 'co', np.float32, 3).astype(float) @ M[:3, :3].T + M[:3, 3])
        uv.append(_get(me.uv_layers.active.data, 'uv', np.float32, 2)[on])
        kind.append(kinds[o.name][keep])
        tri.append(new[t[keep[_get(me.loop_triangles, 'polygon_index', np.int64)]]])
        home.append((o, on))
        verts += len(me.vertices)
        loops += int(on.sum())
    return Net(*map(np.concatenate, (total, vert, xyz, uv, kind, tri))), home


def _store(net, home, kinds):
    """Write a Net back: its UVs to the meshes, and the kinds a merge changed to kinds."""
    at = done = 0
    for o, on in home:
        keep = _flags(o.data) == 0
        kinds[o.name][keep] = net.kind[done:done + int(keep.sum())]
        done += int(keep.sum())
        layer = o.data.uv_layers.active.data
        uv = _get(layer, 'uv', np.float32, 2)
        n = int(on.sum())
        uv[on] = net.uv[at:at + n]
        at += n
        layer.foreach_set('uv', uv.ravel())


def _edit(objs, work):
    """Run work in edit mode on every face outside the strip."""
    import bpy
    bpy.ops.object.select_all(action='DESELECT')
    for o in objs:
        o.hide_set(False)
        o.select_set(True)
        for part in (o.data.vertices, o.data.edges):
            part.foreach_set('select', np.zeros(len(part), bool))
        o.data.polygons.foreach_set('select', _flags(o.data) == 0)
    bpy.context.view_layer.objects.active = objs[0]
    settings = bpy.context.tool_settings
    was = tuple(settings.mesh_select_mode), settings.use_uv_select_sync
    settings.mesh_select_mode, settings.use_uv_select_sync = (False, False, True), False
    bpy.ops.object.mode_set(mode='EDIT')
    try:
        bpy.ops.uv.select_all(action='SELECT')
        work(bpy.ops)
    finally:
        bpy.ops.object.mode_set(mode='OBJECT')
        settings.mesh_select_mode, settings.use_uv_select_sync = was


def _pack(objs, res, strip=False):
    """Step 5. FRACTION is the one margin Blender measures on the finished atlas; ADD is set before the pack scales it, so
    its 8 px came out as 5 on corsair_A19. One px over PAD, because its outlines are simplified. With strip, returns the
    pixel its lower left corner sits on, whether it is turned, and how many packs that took."""
    import bpy

    def go(ops):
        ops.uv.pack_islands(margin=(PAD + 1) / res, margin_method='FRACTION', rotate=True)

    if not strip:
        _edit(objs, go)
        return None
    want = np.array(STRIP_PX, float) + 2 * STRIP_SLACK
    me = bpy.data.meshes.new('av2_strip_room')
    me.from_pydata([(0, 0, 0), (1, 0, 0), (1, 1, 0), (0, 1, 0)], [], [(0, 1, 2, 3)])
    room = bpy.data.objects.new('av2_strip_room', me)
    bpy.context.scene.collection.objects.link(room)
    try:
        me.uv_layers.new(name='UVMap')
        for turn in range(1, 9):            # every pack leaves the islands nearer their final size, so the room settles too
            layer = me.uv_layers.active.data
            layer.foreach_set('uv', (np.array([(0, 0), (1, 0), (1, 1), (0, 1)]) * want / res).astype(np.float32).ravel())
            _edit(objs + [room], go)
            uv = _get(me.uv_layers.active.data, 'uv', np.float32, 2) * res
            got = np.linalg.norm(uv[1] - uv[0])
            side = np.ptp(uv, axis=0)
            square = min(side) < want[1] * 1.3                   # not left lying at an angle
            if square and want[0] - STRIP_SLACK <= got <= want[0] + 3 * STRIP_SLACK:
                spare = (uv.min(axis=0) + side / 2) - np.array(STRIP_PX if side[0] > side[1] else STRIP_PX[::-1]) / 2
                return tuple(np.round(spare).astype(int).tolist()), bool(side[1] > side[0]), turn
        raise ValueError(f'the fastener strip did not settle: {got:.1f} px long, {want[0]:.0f} wanted')
    finally:
        bpy.data.objects.remove(room)
        bpy.data.meshes.remove(me)


def _blender_seams(objs):
    """Collect explicit UV seam / sharp edge vertex pairs across objs in combined _net() vertex ids."""
    out = []
    base = 0
    for o in objs:
        me = o.data
        n_edges = len(me.edges)
        if n_edges:
            ev = _get(me.edges, 'vertices', np.int64, 2) + base
            mask = np.zeros(n_edges, dtype=bool)
            for attr_name in ('use_seam',):
                try:
                    mask |= _get(me.edges, attr_name, bool)
                except Exception:
                    pass
            for attr_name in ('.uv_seam', 'sharp_edge'):
                at = me.attributes.get(attr_name)
                if at and len(at.data) == n_edges:
                    try:
                        mask |= _get(at.data, 'value', bool)
                    except Exception:
                        pass
            if mask.any():
                out.append(ev[mask])
        base += len(me.vertices)
    return np.concatenate(out, axis=0) if out else None


def _resolve_authored_uv(objs, authored_uv):
    """Resolve per-face authored_uv boolean mask (aligned with _net faces) and authored_mode."""
    masks = []
    modes = set()
    for o in objs:
        me = o.data
        keep = _flags(me) == 0
        n_poly = len(me.polygons)
        m = np.zeros(n_poly, dtype=bool)
        spec = authored_uv.get(o.name) if isinstance(authored_uv, dict) else authored_uv
        if spec is None:
            spec = o.get('authored_uv')
        if isinstance(spec, str):
            m[:] = True
            modes.add(spec)
        elif isinstance(spec, (bool, np.bool_)):
            if spec:
                m[:] = True
                modes.add('passthrough')
        elif isinstance(spec, (int, np.integer)):
            if spec:
                m[:] = True
                modes.add('passthrough')
        elif spec is not None:
            arr = np.asarray(spec, dtype=bool)
            if len(arr) == n_poly:
                m |= arr
                modes.add('pack')
        at = me.attributes.get('authored_uv')
        if at and len(at.data) == n_poly:
            try:
                m |= _get(at.data, 'value', np.int32) != 0
                modes.add('pack')
            except Exception:
                pass
        masks.append(m[keep])
    combined = np.concatenate(masks) if masks else np.zeros(0, dtype=bool)
    mode = 'passthrough' if 'passthrough' in modes else ('lock' if 'lock' in modes else 'pack')
    return (combined if combined.any() else None), mode


def _atlas(
    objs,
    res,
    masks,
    length,
    strip,
    *,
    packer='v2',
    authored_uv=None,
    angle_deg=DEFAULT_CHART_ANGLE,
    gutter_px=GUTTER,
    allow_invalid_authored=False,
):
    """Steps 2 to 5 for one atlas; returns its line of the report."""
    if callable(authored_uv):
        return authored_uv(objs, res, masks, length, strip)
    for o in objs:                      # a mesh the diet emptied needs its UV layer too: the paint reads one from every object
        if not o.data.uv_layers:
            o.data.uv_layers.new(name='UVMap')
        at = o.data.attributes.get(STRIP)       # a second run starts clean
        if at:
            o.data.attributes.remove(at)
    objs = _meshes(objs)
    if not objs:
        return dict(faces=0)
    kinds = {o.name: masks[o.name].astype(np.int64) for o in objs}
    pre_authored_mask, authored_mode = _resolve_authored_uv(objs, authored_uv)
    full_passthrough = bool(pre_authored_mask is not None and pre_authored_mask.all() and authored_mode == 'passthrough')

    if full_passthrough:
        # Full passthrough leaves every face (including fastener geometry) on its authored UVs.
        studs = []
        counts = {s: 0 for s in SHAPES}
        authored_mask = pre_authored_mask
    else:
        studs = _studs(objs, length) if strip else []
        counts = _fold_studs(studs, length)
        authored_mask, authored_mode = _resolve_authored_uv(objs, authored_uv)

    if packer == 'legacy' and authored_mask is None:
        # Legacy Blender smart_project + pack_islands path kept opt-in for A/B comparison.
        _edit(objs, lambda ops: ops.uv.smart_project(angle_limit=math.radians(60), island_margin=.0003, margin_method='SCALED'))
        net, home = _net(objs, kinds)
        island = net.islands()
        folds = split_folds(net, island, res)
        for k in np.unique(island[net.kind == 1]):
            loops = island[net.face] == k
            middle = net.uv[loops].mean(axis=0)
            net.uv[loops] = middle + (net.uv[loops] - middle) * BREAK_SCALE
        _apart(net, island)
        _store(net, home, kinds)
        _pack(objs, res)
        zoom = math.sqrt(abs(_net(objs, kinds)[0].areas()).sum() / abs(net.areas()).sum())
        made = dict(folds=folds, **merge_slivers(net, res * zoom, {1: BREAK_SCALE}))
        _apart(net, net.islands())
        _store(net, home, kinds)
        spot = _pack(objs, res, bool(studs))
        if studs:
            _write_studs(studs, strip_cells(res, *spot[:2]), res)
        net, home = _net(objs, kinds)
        tel = measure_uv_layout(net, tex_size=res, scale_by_kind={1: BREAK_SCALE})
        method = 'legacy_smart_project'
    else:
        net, home = _net(objs, kinds)
        seams = _blender_seams(objs)
        if full_passthrough:
            spot, tel = pack_net(
                net,
                tex_size=res,
                gutter_px=gutter_px,
                scale_by_kind={1: BREAK_SCALE},
                authored_faces=authored_mask,
                authored_mode='passthrough',
                reserve_strip=False,
                allow_invalid_authored=allow_invalid_authored,
            )
            made = dict(folds=0, slivers=0, merged=0, islands=tel['island_count'])
            method = 'authored_passthrough'
        else:
            if authored_mask is not None and authored_mask.all():
                mstats = dict(chart_merges=0, develop_merges=0, island_count=int(len(np.unique(net.islands()))))
            else:
                mstats = merge_charts_net(
                    net,
                    angle_deg=angle_deg,
                    sharp_edges=seams,
                    preserve_faces=authored_mask,
                    develop_merges=True,
                    develop_angle_deg=95.0,
                    tex_size=res,
                    gutter_px=gutter_px,
                )
            # Run sliver unfolding for any remaining sub-SLIVER faces when non-authored faces exist.
            sliver_stats = dict(slivers=0, merged=0, islands=mstats['island_count'])
            if authored_mask is None:
                spot0, _ = pack_net(net, tex_size=res, gutter_px=gutter_px, scale_by_kind={1: BREAK_SCALE},
                                    reserve_strip=bool(studs), binary_steps=14,
                                    allow_invalid_authored=allow_invalid_authored)
                sliver_stats = merge_slivers(net, res, {1: BREAK_SCALE}, sharp_edges=seams)
                if sliver_stats['merged']:
                    spot, tel = pack_net(net, tex_size=res, gutter_px=gutter_px, scale_by_kind={1: BREAK_SCALE},
                                         reserve_strip=bool(studs), allow_invalid_authored=allow_invalid_authored)
                else:
                    spot = spot0
                    tel = measure_uv_layout(net, tex_size=res, scale_by_kind={1: BREAK_SCALE})
            else:
                spot, tel = pack_net(
                    net,
                    tex_size=res,
                    gutter_px=gutter_px,
                    scale_by_kind={1: BREAK_SCALE},
                    authored_faces=authored_mask,
                    authored_mode=authored_mode,
                    reserve_strip=bool(studs),
                    allow_invalid_authored=allow_invalid_authored,
                )
            _store(net, home, kinds)
            if studs and spot is not None:
                _write_studs(studs, strip_cells(res, *spot[:2]), res)
            made = dict(
                folds=0,
                slivers=sliver_stats['slivers'],
                merged=mstats['chart_merges'] + mstats['develop_merges'] + sliver_stats['merged'],
                islands=tel['island_count'],
            )
            method = 'atlas_v2_chart_merge_packer'

    island = net.islands()
    uv, label = net.uv[net.tri], island[net.face[net.tri[:, 0]]]
    if studs and spot is not None:
        cell = [(np.array(cells) + (np.array(q) - .5) * CELL / res) for cells in strip_cells(res, *spot[:2]).values()
                for q in (((0, 0), (1, 0), (1, 1)), ((0, 0), (1, 1), (0, 1)))]
        uv = np.concatenate((uv, cell))
        label = np.concatenate((label, len(net.total) + np.repeat(np.arange(len(SHAPES)), 2)))
    grid, shared = raster(uv, label, (res, res))
    width = net.widths(island, res)[np.unique(island)]
    return dict(
        faces=len(net.total),
        break_faces=int((net.kind == 1).sum()),
        fasteners=counts,
        **made,
        strip=dict(px=spot[0], turned=spot[1], packs=spot[2]) if (studs and spot is not None) else None,
        thin_left=int((width < SLIVER).sum()),
        gap_px=nearest_gap(grid),
        overlap_px=shared,
        used=round(float((grid >= 0).mean()), 4),
        island_count=tel['island_count'],
        raw_split_pct=tel['raw_split_pct'],
        occupancy_pct=tel['occupancy_pct'],
        overlap_count=tel['overlap_count'],
        min_gutter_px=tel['min_gutter_px'],
        method=method,
    )


def _apart(net, island):
    """Set every island on its own spot, so the pack cannot take two that touch for one."""
    keys, k = np.unique(island, return_inverse=True)
    wide = 2 ** math.ceil(math.log2(max(1., math.sqrt(len(keys)))))
    lo = np.full((len(keys), 2), np.inf)
    hi = -lo
    np.minimum.at(lo, k[net.face], net.uv)
    np.maximum.at(hi, k[net.face], net.uv)
    # the grid is as fine as the largest island allows: a mesh keeps UVs as 32-bit floats, which lose pixels far from 0
    step = 2. ** math.ceil(math.log2((hi - lo).max() + 1e-6))
    net.uv = np.float32(net.uv - lo[k[net.face]]) + np.stack((k % wide, k // wide), axis=1)[net.face] * step
    return net


def layout(S, H, P, res, parts_res, diet=True, *, packer='v2', authored_uv=None, angle_deg=DEFAULT_CHART_ANGLE, gutter_px=GUTTER):
    """Lay out the hull and parts atlases of the open scene; returns what each step did. diet: False when the ship json turns
    it off, or when it already ran. A trial bake gets the real bake's layout: at 512 px (stale_bakes.py --prove) the gutters
    alone would overfill the atlas."""
    rep, clock = dict(diet=None), [time.time()]

    def lap():
        clock.append(time.time())
        return round(clock[-1] - clock[-2], 1)

    if diet:
        import diet as DIET
        rep['diet'] = dict(DIET.run(save=False), seconds=lap())
    length = _length(H + P)
    masks = break_faces(_meshes(H + P), length)
    rep['break_seconds'] = lap()
    eff_authored = authored_uv if authored_uv is not None else getattr(S, 'AUTHORED_UV', None)
    default_call = (packer == 'v2' and eff_authored is None and angle_deg == DEFAULT_CHART_ANGLE and gutter_px == GUTTER)
    for name, objs, size in (('hull', H, res), ('parts', P, parts_res)):
        target_res = size if size >= PROXY else FULL
        if default_call:
            rep[name] = _atlas(objs, target_res, masks, length, name == 'hull')
        else:
            rep[name] = _atlas(objs, target_res, masks, length, name == 'hull',
                               packer=packer, authored_uv=eff_authored, angle_deg=angle_deg, gutter_px=gutter_px)
        rep[name]['seconds'] = lap()
    print('[atlas_v2]', rep, flush=True)
    return rep


def park_copies(J):
    """Move the bake mesh's stud copies off the atlas. The ship's own meshes keep them on the shared cell."""
    me = J.data
    flags = _flags(me)
    layer = me.uv_layers.active.data
    uv = parked(_get(layer, 'uv', np.float32, 2), flags, np.repeat(np.arange(len(flags)), _get(me.polygons, 'loop_total', np.int64)))
    layer.foreach_set('uv', uv.astype(np.float32).ravel())
    return int((flags == PARKED).sum())


def write_micro_id(S, objs):
    """Store each corner's library slot. Runs before the paint's zones leave the meshes. Returns {alpha byte: faces}."""
    kinds, count = getattr(S, 'ZONE_BY_KIND', None) or {}, {}
    for o in _meshes(objs):
        me = o.data
        mats = list(me.materials) or [None]
        # the zone each face was painted as: paint_stack.bake_copy's part kind first, then paint_stack.zone_of
        whole = kinds.get((o.get('part_kind'), mats[0].name if mats[0] else ''))
        zones = [whole or (m.get('paint_zone', m.name) if m else 'soot') for m in mats]
        byte = np.array([micro_byte(micro_slot(z, S)) for z in zones])[np.minimum(_get(me.polygons, 'material_index', np.int32), len(mats) - 1)]
        byte = np.where(_flags(me) > 0, micro_byte(STRIP_SLOT), byte)
        for b, n in zip(*np.unique(byte, return_counts=True)):
            count[int(b)] = count.get(int(b), 0) + int(n)
        old = me.color_attributes.get(MICRO)
        if old:
            me.color_attributes.remove(old)
        rgba = np.ones((len(me.loops), 4), np.float32)
        rgba[:, 3] = np.repeat(byte, _get(me.polygons, 'loop_total', np.int64)) / 255
        me.color_attributes.new(MICRO, 'BYTE_COLOR', 'CORNER')
        me.color_attributes[MICRO].data.foreach_set('color', rgba.ravel())
    return count
