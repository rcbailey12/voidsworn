"""Partition structural faces in their own coordinates, before adding relief."""
from dataclasses import dataclass
from itertools import pairwise
from math import ceil, floor

from mathutils import Vector


EPS = 1e-8


def cross(a, b, c):
    return (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])


def area2(poly):
    return sum(a[0] * b[1] - a[1] * b[0] for a, b in edges(poly))


def edges(poly):
    return zip(poly, poly[1:] + poly[:1])


def rect(a, b, c, d):
    return [(a, c), (b, c), (b, d), (a, d)]


def clip(poly, distance):
    out = []
    for a, b in edges(poly):
        da, db = distance(a), distance(b)
        if da >= 0:
            out.append(a)
        if da * db < 0:
            t = da / (da - db)
            out.append(tuple(x + (y - x) * t for x, y in zip(a, b)))
    return out


def intersect(poly, boundary):
    for a, b in edges(boundary):
        poly = clip(poly, lambda p: cross(a, b, p))
    return poly


def inset(poly, distance):
    out = poly
    for a, b in edges(poly):
        length = Vector((b[0] - a[0], b[1] - a[1])).length
        if length > EPS:
            out = clip(out, lambda p: cross(a, b, p) - distance * length)
    return out


def grid(lo, hi, pitch):
    """Interior cuts share one datum. The outer cells end on the real edge."""
    return [lo] + [i * pitch for i in range(floor(lo / pitch) + 1, ceil(hi / pitch))
                   if lo + EPS < i * pitch < hi - EPS] + [hi]


def clear_runs(lo, hi, pitch, blocked):
    """Snap a fitting exclusion to the row register and merge contiguous cells."""
    runs = []
    for a, b in pairwise(grid(lo, hi, pitch)):
        if blocked(a, b):
            continue
        if runs and runs[-1][1] == a:
            runs[-1] = (runs[-1][0], b)
        else:
            runs.append((a, b))
    return runs


@dataclass
class Facet:
    # Triangles use a longitudinal coordinate and a metric cross-face
    # coordinate. They carry the actual three points of the skin.
    uv: list
    xyz: tuple
    up: Vector

    def point(self, p, height=0):
        a, b, c = self.uv
        den = cross(a, b, c)
        u, v = cross(a, p, c) / den, cross(a, b, p) / den
        x, y, z = self.xyz
        return x + (y - x) * u + (z - x) * v + self.up * height

    @property
    def normal(self):
        a, b, c = self.xyz
        n = (b - a).cross(c - a).normalized()
        return n if n.dot(self.up) > 0 else -n


def _facet(uv, xyz, up):
    if abs(area2(uv)) <= EPS:
        return None
    if area2(uv) < 0:
        uv, xyz = uv[::-1], xyz[::-1]
    return Facet(uv, xyz, up)


def loft_facets(rings, face, width, mesh=None):
    """Use the render triangles when a sheet supplies the underlying loft."""
    n = len(rings[0])
    other = (face + 1) % n
    all_points = [Vector(p) for ring in rings for p in ring]
    longitudinal = [ring[0][0] for ring in rings]
    lo, hi = min(longitudinal), max(longitudinal)
    radial = sum((all_points[i] for i in range(len(all_points)) if i % n in (face, other)), Vector())
    radial = radial / (len(rings) * 2) - sum(all_points, Vector()) / len(all_points)
    edge = sum((all_points[i + other] - all_points[i + face]
                for i in range(0, len(all_points), n)), Vector())
    up = Vector((0, edge.z, -edge.y)).normalized()
    if up.dot(radial) < 0:
        up.negate()
    if up.length_squared < EPS:
        return []
    if mesh is None:
        tri_ids = [(a, b, b + n) if half == 0 else (a, b + n, a + n)
                   for i in range(len(rings) - 1) for a, b in [(i * n + face, i * n + other)]
                   for half in range(2)]
        points = all_points
        x = lambda i: longitudinal[i // n]
    else:
        mesh.calc_loop_triangles()
        tri_ids = (tuple(t.vertices) for t in mesh.loop_triangles
                   if min(t.vertices) // n != max(t.vertices) // n
                   and {i % n for i in t.vertices} == {face, other})
        points = [v.co.copy() for v in mesh.vertices]
        x = lambda i: points[i].x
    facets = []
    for ids in tri_ids:
        uv = [(x(i), width if i % n == other else 0.) for i in ids]
        if max(p[0] for p in uv) < lo or min(p[0] for p in uv) > hi:
            continue
        facet = _facet(uv, tuple(points[i] for i in ids), up)
        if facet is not None:
            facets.append(facet)
    return facets


def planar_facets(outline, z):
    up = Vector((0, 0, 1))
    return [_facet([outline[0], a, b], tuple(Vector((*p, z)) for p in (outline[0], a, b)), up)
            for a, b in pairwise(outline[1:]) if abs(cross(outline[0], a, b)) > EPS]


def probe(facets, p, height=0):
    for facet in facets:
        if all(cross(a, b, p) >= -EPS for a, b in edges(facet.uv)):
            return facet.point(p, height), facet.normal
    return None


def finish(facets, boundary, top_poly, rise, toe, bevel, mesh, *, solid=False, recesses=(), audit=None,
           shoulder=None):
    """Extrude a parallel face and a continuous bevel over the exact skin.

    Clip each bevel strip separately. A mesh diagonal or a loft break never
    becomes an armour seam. Only the shared cell boundaries become seams.
    A solid lifted plate can have an upright wall up to its bevel shoulder.
    """
    if abs(area2(top_poly)) <= EPS:
        return False
    vertices, faces = mesh
    index = {}
    if shoulder is not None and not (solid and toe < shoulder < rise):
        raise ValueError('the wall shoulder must be between the solid plate toe and cap')
    bevel_root = toe if shoulder is None else shoulder

    def vertex(facet, p, height):
        key = tuple(round(v, 7) for v in (*p, height))
        if key not in index:
            index[key] = len(vertices)
            vertices.append(tuple(facet.point(p, height)))
        return index[key]

    def emit(facet, poly, height, top, bottom=False):
        if area2(poly) <= EPS:
            return
        ids = []
        world = []
        for p in poly:
            i = vertex(facet, p, height(p))
            if i not in ids:
                ids.append(i)
                world.append(Vector(vertices[i]))
        if len(ids) < 3:
            return
        centre = world[0]
        normal = sum(((a - centre).cross(b - centre) for a, b in edges(world)), Vector())
        if normal.length_squared < 1e-18:
            return
        if (normal.dot(facet.up) < 0) != bottom:
            ids.reverse()
            normal.negate()
        faces.append(tuple(ids))
        if top and audit is not None:
            audit(facet, poly, normal.normalized(), tuple(vertices[i] for i in ids))

    for facet in facets:
        footprint = intersect(boundary, facet.uv)
        if not footprint:
            continue
        panels = [intersect(top_poly, facet.uv)]
        for ring, depth, wall in recesses:
            remaining = []
            for panel in panels:
                if area2(intersect(panel, ring)) <= EPS:
                    remaining.append(panel)
                    continue
                for a, b in edges(ring):
                    outside = clip(panel, lambda p: -cross(a, b, p))
                    if area2(outside) > EPS:
                        remaining.append(outside)
                    panel = clip(panel, lambda p: cross(a, b, p))
                floor = inset(ring, wall)
                emit(facet, intersect(panel, floor), lambda _: rise - depth, True)
                for a, b in edges(ring):
                    length = Vector((b[0] - a[0], b[1] - a[1])).length

                    def groove(p):
                        return cross(a, b, p) / length

                    funnel = clip(panel, lambda p: wall - groove(p))
                    for c, d in edges(ring):
                        length2 = Vector((d[0] - c[0], d[1] - c[1])).length
                        funnel = clip(funnel, lambda p: cross(c, d, p) / length2 - groove(p))
                    emit(facet, funnel, lambda p: rise - depth * groove(p) / wall, False)
            panels = remaining
        for panel in panels:
            emit(facet, panel, lambda _: rise, True)
        if solid:
            emit(facet, footprint, lambda _: toe, False, bottom=True)
        if shoulder is not None:
            a, b, c = facet.xyz
            mirrored = (b - a).cross(c - a).dot(facet.up) < 0
            for p, q in edges(footprint):
                if p == q or not any(abs(cross(a, b, p)) <= EPS and abs(cross(a, b, q)) <= EPS
                                     for a, b in edges(boundary)):
                    continue
                wall = [vertex(facet, uv, h) for uv, h in ((p, toe), (q, toe), (q, shoulder), (p, shoulder))]
                if len(set(wall)) == 4:
                    faces.append(tuple(reversed(wall)) if mirrored else tuple(wall))
        for i, (a, b) in enumerate(edges(boundary)):
            line = Vector((b[0] - a[0], b[1] - a[1])).length
            if line <= EPS:
                continue

            def distance(p):
                return cross(a, b, p) / line

            strip = clip(footprint, lambda p: bevel - distance(p))
            # A corner belongs to the nearer edge, not to two bevels.
            for j, (x, y) in enumerate(edges(boundary)):
                length = Vector((y[0] - x[0], y[1] - x[1])).length
                if i != j and length > EPS:
                    strip = clip(strip, lambda p: cross(x, y, p) / length - distance(p))
            emit(facet, strip, lambda p: bevel_root + (rise - bevel_root) * distance(p) / bevel, False)
    return bool(index)
