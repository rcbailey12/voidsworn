"""Cut the Eclipse service register directly into the original armour skin."""
from dataclasses import dataclass

from mathutils import Vector
from mathutils.bvhtree import BVHTree
from mathutils.geometry import delaunay_2d_cdt

from surface_layout import area2, grid, inset, intersect, rect


CUT_MASK = 'ps_eclipse_cut'
FRAME = 'ps_frame'
CUT_RELIEF = 'ps_panel_cut'
# Fractions of ship length. Both the mouth and floor are real mesh edges.
DEPTH = .00105
WIDTH = .00135
MIN_FACE_AREA = .32
COATS = {'shade', 'shade2', 'violet', 'mauve', 'lilac', 'gunv', 'steel'}


@dataclass
class Cut:
    kind: str
    floor: list
    mouth: list
    depth: float


def _clean(poly):
    """Drop clipping duplicates before feeding a contour to CDT."""
    result = []
    for p in poly:
        p = Vector(p)
        if not result or (p - result[-1]).length > 1e-6:
            result.append(p)
    if len(result) > 1 and (result[0] - result[-1]).length <= 1e-6:
        result.pop()
    return result if len(result) >= 3 and area2(result) > 1e-8 else []


def _stations(lo, hi, pitch, clearance, centre=False):
    if hi - lo < 2 * clearance:
        return []
    out = [x for x in grid(lo, hi, pitch)[1:-1] if lo + clearance < x < hi - clearance]
    if centre and not out:
        out = [(lo + hi) / 2]
    return out


def _trimmed_rect(x, y, a, b, corner):
    """Chamfered cover or octagonal socket, with independent bevel and floor."""
    return [(x + dx, y + dy) for dx, dy in (
        (-a + corner, -b), (a - corner, -b), (a, -b + corner), (a, b - corner),
        (a - corner, b), (-a + corner, b), (-a, b - corner), (-a, -b + corner))]


def _register(poly, length, band, service):
    w = WIDTH * length
    depth = DEPTH * length
    if service:
        span = min(max(p[i] for p in poly) - min(p[i] for p in poly) for i in range(2))
        w = min(w, span * .11)
        depth = min(depth, w * .78)
    if w < 1e-4:
        return []
    # Keep original edges intact, including between loft facets. No cuts
    # change the outline, thin frame edges, or the bleed into a break wall.
    work = _clean(inset(poly, w * 1.4))
    if not work:
        return []
    lo, hi = (min(p.x for p in work), max(p.x for p in work))
    bot, top = (min(p.y for p in work), max(p.y for p in work))
    out = []

    def add(kind, contour, height, bevel):
        mouth = _clean(intersect(contour, work))
        if not mouth:
            return
        if any(area2(intersect(mouth, cut.mouth)) > 1e-8 for cut in out):
            return
        floor = _clean(inset(mouth, bevel))
        if floor:
            out.append(Cut(kind, floor, mouth, height))

    # On curved bands, U runs along the arc and V is measured from its
    # cross-section centre. The same V register follows each ring facet.
    # On the cage/frames, the local service grid is closer together.
    pitch_u, pitch_v = ((.105, .060) if band else (.032, .024))
    us = _stations(lo, hi, pitch_u * length, 4 * w, centre=not band)
    vs = _stations(bot, top, pitch_v * length, 4 * w, centre=True)
    if band and bot + 4 * w < 0 < top - 4 * w:
        vs = sorted({0., *(v for v in vs if abs(v) > 4 * w)})
    for v in vs:
        add('band seam' if band else 'service seam', rect(lo, hi, v - w, v + w), depth, .63 * w)
        # Thin deburring lines shoulder the principal cut where there is
        # room. They too have a floor, not an extra normal-map stripe.
        if band:
            for offset in (-3.5 * w, 3.5 * w):
                y = v + offset
                if bot + w < y < top - w and all(abs(y - other) > 2 * w for other in vs):
                    add('band etch', rect(lo, hi, y - .47 * w, y + .47 * w), .54 * depth, .29 * w)

    # Cross cuts stop at the long register. Leave a tiny lip between
    # adjacent tool passes so constraints never intersect at a junction.
    ys = [bot, *vs, top]
    margin = 4.2 * w if band else 1.12 * w
    for y0, y1 in zip(ys, ys[1:]):
        a = y0 + (margin if y0 != bot else 0)
        b = y1 - (margin if y1 != top else 0)
        if b - a < 4 * w:
            continue
        for u in us:
            add('cross seam', rect(u - .72 * w, u + .72 * w, a, b), .74 * depth, .36 * w)
        # Broad armour bands stay clear. Keep covers only where they serve
        # the cage or its frames, not as a row of boxes across the shade.
        if not service:
            continue
        xs = [lo, *us, hi]
        for x0, x1 in zip(xs, xs[1:]):
            if x1 - x0 < 6 * w or b - a < 5 * w:
                continue
            u, v = (x0 + x1) / 2, (a + b) / 2
            aw, bw = min((x1 - x0) * .25, 3.3 * w), min((b - a) * .24, 2.5 * w)
            add('access cover', _trimmed_rect(u, v, aw, bw, .62 * w), 1.13 * depth, .54 * w)
            if x1 - x0 > 12 * w:
                add('fastener seat', _trimmed_rect(u + 5 * w, v, .86 * w, .86 * w, .48 * w),
                    .80 * depth, .30 * w)
    # Narrow core and frame faces can take a single cover rather than a
    # clipped fragment of the regular register.
    if service and not any(c.kind == 'access cover' for c in out):
        u, v = sum(work, Vector((0, 0))) / len(work)
        add('access cover', _trimmed_rect(u, v, 1.8 * w, 1.35 * w, .50 * w), .65 * depth, .35 * w)
    return out


def _facets(mesh, poly, triangles):
    """Preserve the original render triangles of a warped or concave face."""
    normal = poly.normal.copy()
    ids = tuple(poly.vertices)
    points = [mesh.vertices[i].co.copy() for i in ids]
    planar = max(abs((p - points[0]).dot(normal)) for p in points) < 2e-5
    convex = all((b - a).cross(c - b).dot(normal) >= -1e-7
                 for a, b, c in zip(points, points[1:] + points[:1], points[2:] + points[:2]))
    if planar and convex:
        return [(ids, points, normal)]
    return [(ids, [mesh.vertices[i].co.copy() for i in ids], n) for ids, n in triangles[poly.index]]


def machine(obj, length, bands, *, service=False, audit=None):
    mesh = obj.data
    original = [v.co.copy() for v in mesh.vertices]
    vertices, faces, mask, frames, slots, smooth = list(original), [], [], [], [], []
    relief = [0.] * len(original)
    mesh.calc_loop_triangles()
    triangles = {}
    for tri in mesh.loop_triangles:
        triangles.setdefault(tri.polygon_index, []).append((tuple(tri.vertices), tri.normal.copy()))
    skin = BVHTree.FromPolygons(original, [t.vertices[:] for t in mesh.loop_triangles], all_triangles=True)

    def face(ids, slot, use_smooth, cut=0., frame=None):
        ids = tuple(ids)
        faces.append(ids)
        mask.append(cut)
        frames.extend(frame(i) if frame else (0., 0., 0.) for i in ids)
        slots.append(slot)
        smooth.append(use_smooth)

    for poly in mesh.polygons:
        slot = poly.material_index
        band = bands.get(poly.index)
        minimum = .006 if service else .012 if band else .06
        if (mesh.materials[slot].name not in COATS
                or poly.area < min(MIN_FACE_AREA, minimum * (length / 12.) ** 2)):
            face(poly.vertices, slot, poly.use_smooth)
            if audit and poly.area >= MIN_FACE_AREA:
                audit(obj, poly.index, poly.normal, None, [])
            continue
        (direction, datum, station) = band or (Vector((1, 0, 0)), Vector(), 0.)
        count = 0
        for ids, points, n in _facets(mesh, poly, triangles):
            u = direction - n * n.dot(direction)
            if u.length < .1:
                u = Vector((0, 1, 0)) - n * n.y
            u.normalize()
            v = n.cross(u)
            p0 = points[0]
            # Translate the datum only in-plane to keep good CDT precision.
            base = datum + n * (p0 - datum).dot(n) - u * station
            outline = [Vector(((p - base).dot(u), (p - base).dot(v))) for p in points]

            def world(p, depth=0.):
                return base + u * p[0] + v * p[1] - n * depth

            def frame(i):
                p = vertices[i] - base
                return p.dot(u) / length, p.dot(v) / length, 1.

            cuts = _register(outline, length, band is not None, service)
            # Front and back tooling must leave a web in thin core petals,
            # frames and folded flanges. Only check near the intended depth.
            for cut in cuts:
                centre = sum(cut.floor, Vector((0, 0))) / len(cut.floor)
                for p in [centre, *cut.floor]:
                    start = world(p, 1e-5)
                    hit, _, _, thickness = skin.ray_cast(start, -n, cut.depth * 2.5)
                    if hit is not None:
                        cut.depth = min(cut.depth, thickness * .39)
            cuts = [cut for cut in cuts if cut.depth >= .00010 * length]
            if not cuts:
                face(ids, slot, poly.use_smooth, frame=frame)
                continue
            coords, heights = list(outline), [0.] * len(outline)
            contours = [tuple(range(len(outline)))]
            for cut in cuts:
                for path, h in ((cut.mouth, 0.), (cut.floor, cut.depth)):
                    contours.append(tuple(range(len(coords), len(coords) + len(path))))
                    coords.extend(path)
                    heights.extend([h] * len(path))
            xy, _, tris, source, _, regions = delaunay_2d_cdt(coords, [], contours, 1, 1e-7)
            index = []
            for xy_i, sources in zip(xy, source):
                # Strictly nested, disjoint cuts cannot make new intersections.
                if not sources or (len(sources) > 1 and max(sources) >= len(ids)):
                    raise ValueError(f'{obj.name}: touching machining contours on face {poly.index} at {tuple(xy_i)}, inputs {sources}')
                i = sources[0]
                if i < len(ids):
                    index.append(ids[i])
                else:
                    index.append(len(vertices))
                    vertices.append(world(xy_i, heights[i]))
                    relief.append(min(heights[i] / (.0016 * length), 1.))
            for tri, region in zip(tris, regions):
                which = max(region, default=0)
                cut = 0. if not which else (1. if which % 2 == 0 else .38)
                face((index[i] for i in tri), slot, poly.use_smooth and not which, cut, frame)
            if audit:
                audit(obj, poly.index, n, world, cuts)
            count += len(cuts)
        if audit and not count:
            audit(obj, poly.index, poly.normal, None, [])

    if not any(mask):
        return
    # Like Gatehouse, give the actual recessed floors their own dark coat.
    # Walls stay in the parent coat, so the light shows the two cut edges.
    from kit import mat

    dark = mesh.materials.find('dark')
    if dark == -1:
        dark = len(mesh.materials)
        mesh.materials.append(mat('dark'))
    slots = [dark if cut == 1. else slot for slot, cut in zip(slots, mask)]
    mesh.clear_geometry()
    mesh.from_pydata(vertices, [], faces)
    mesh.polygons.foreach_set('material_index', slots)
    mesh.polygons.foreach_set('use_smooth', smooth)
    cut_layer = mesh.attributes.new(CUT_MASK, 'FLOAT', 'CORNER')
    cut_layer.data.foreach_set('value', [mask[p.index] for p in mesh.polygons for _ in p.loop_indices])
    frame_layer = mesh.attributes.new(FRAME, 'FLOAT_VECTOR', 'CORNER')
    frame_layer.data.foreach_set('vector', [value for uvw in frames for value in uvw])
    relief_layer = mesh.attributes.new(CUT_RELIEF, 'FLOAT', 'POINT')
    relief_layer.data.foreach_set('value', relief)
    mesh.update()
