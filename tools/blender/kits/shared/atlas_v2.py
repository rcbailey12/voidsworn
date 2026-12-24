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
            tri = [(s, s + k, s + k + 1) for s, n in zip(self.start, self.total) for k in range(1, n - 1)]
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

    def __init__(self, net, res, scale):
        self.net, self.res, self.scale = net, res, scale
        self.vert, self.next, self.face = net.vert.tolist(), net.next.tolist(), net.face.tolist()
        self.xyz, self.uv, self.kind = net.xyz.tolist(), [tuple(q) for q in net.uv.tolist()], net.kind.tolist()
        self.loops = [list(range(s, s + n)) for s, n in zip(net.start.tolist(), net.total.tolist())]
        self.tris = [[] for _ in self.loops]
        for t in net.tri.tolist():
            self.tris[self.face[t[0]]].append(t)
        self.across = {}
        for a, b in zip(net.i.tolist(), net.j.tolist()):
            self.across[a], self.across[b] = b, a
        self.long = np.linalg.norm(net.xyz[net.vert] - net.xyz[net.vert[net.next]], axis=1).tolist()
        self.base = net.density()
        self.island = net.islands().tolist()
        self.members = {}
        for f, k in enumerate(self.island):
            self.members.setdefault(k, []).append(f)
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
                    touching.setdefault(self.island[self.face[b]], []).append(a)
        for other in sorted(touching, key=lambda o: (-sum(self.long[a] for a in touching[o]), o)):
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
                self.cover[other] = tuple(map(np.concatenate, zip(self.cover[other], flat)))
                del self.cover[k]
                return True
            self.refused[k, other] = sizes
        return False


def merge_slivers(net, res, scale=None):
    """Step 4, in place on net. scale: {kind: density factor}. A thin break-only island may join a full-size neighbour and
    then takes its density: at BREAK_SCALE it would save fewer pixels than its own gutter costs. Returns the counts."""
    work = _Merge(net, res, scale or {})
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


def _atlas(objs, res, masks, length, strip):
    """Steps 2 to 5 for one atlas; returns its line of the report."""
    for o in objs:                      # a mesh the diet emptied needs its UV layer too: the paint reads one from every object
        if not o.data.uv_layers:
            o.data.uv_layers.new(name='UVMap')
        at = o.data.attributes.get(STRIP)       # a second run starts clean
        if at:
            o.data.attributes.remove(at)
    objs = _meshes(objs)
    if not objs:
        return dict(faces=0)
    studs = _studs(objs, length) if strip else []
    counts = _fold_studs(studs, length)
    # paint_stack.unwrap()'s own call: its tight layout fills the atlas, so a fold shows at about its final size
    _edit(objs, lambda ops: ops.uv.smart_project(angle_limit=math.radians(60), island_margin=.0003, margin_method='SCALED'))
    kinds = {o.name: masks[o.name].astype(np.int64) for o in objs}
    net, home = _net(objs, kinds)
    island = net.islands()
    folds = split_folds(net, island, res)
    for k in np.unique(island[net.kind == 1]):
        loops = island[net.face] == k
        middle = net.uv[loops].mean(axis=0)
        net.uv[loops] = middle + (net.uv[loops] - middle) * BREAK_SCALE
    _apart(net, island)
    _store(net, home, kinds)
    _pack(objs, res)                    # a first pack, only to learn how many pixels an island gets
    zoom = math.sqrt(abs(_net(objs, kinds)[0].areas()).sum() / abs(net.areas()).sum())
    # step 4 reads the shapes as they were before that pack: the gutters of hegemony_IM5's 53,000 islands alone overfill the
    # atlas, so it leaves them next to nothing and the rounding of 32-bit UVs broke the stretch limit of nine in ten
    made = dict(folds=folds, **merge_slivers(net, res * zoom, {1: BREAK_SCALE}))
    _apart(net, net.islands())
    _store(net, home, kinds)
    spot = _pack(objs, res, bool(studs))
    if studs:
        _write_studs(studs, strip_cells(res, *spot[:2]), res)
    net, home = _net(objs, kinds)
    island = net.islands()
    uv, label = net.uv[net.tri], island[net.face[net.tri[:, 0]]]
    if studs:
        cell = [(np.array(cells) + (np.array(q) - .5) * CELL / res) for cells in strip_cells(res, *spot[:2]).values()
                for q in (((0, 0), (1, 0), (1, 1)), ((0, 0), (1, 1), (0, 1)))]
        uv = np.concatenate((uv, cell))
        label = np.concatenate((label, len(net.total) + np.repeat(np.arange(len(SHAPES)), 2)))
    grid, shared = raster(uv, label, (res, res))
    width = net.widths(island, res)[np.unique(island)]
    return dict(faces=len(net.total), break_faces=int((net.kind == 1).sum()), fasteners=counts, **made,
                strip=dict(px=spot[0], turned=spot[1], packs=spot[2]) if studs else None, thin_left=int((width < SLIVER).sum()),
                gap_px=nearest_gap(grid), overlap_px=shared, used=round(float((grid >= 0).mean()), 4))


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


def layout(S, H, P, res, parts_res, diet=True):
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
    for name, objs, size in (('hull', H, res), ('parts', P, parts_res)):
        rep[name] = _atlas(objs, size if size >= PROXY else FULL, masks, length, name == 'hull')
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
