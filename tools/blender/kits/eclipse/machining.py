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
    coat: str = 'dark'


@dataclass
class Band:
    direction: Vector
    datum: Vector
    station: float
    corners: tuple = ()
    bezel_v: float | None = None
    strip_width: float = 0.
    sweep: bool = False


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


def _gatehouse_profile(ref_w, width=None):
    """Gatehouse longitudinal courses per strip width, ordered monotonically across V."""
    w_check = ref_w if width is None else width
    if ref_w >= .50:
        profile = [(.12, .052, .045, 'band seam'), (.88, .052, .045, 'band seam')]
        if w_check * .016 * .55 >= .0005:
            profile.append((.50, .016, .020, 'band etch'))
        return sorted(profile)
    if ref_w >= .14:
        return [(.50, .070, .035, 'band seam')]
    return [(.50, .065, .020, 'band etch')]


def _gatehouse_register(add, corners, bezel_v, length, strip_width=0.):
    """Gatehouse edge courses and a finer etch, measured across the real strip.

    Register every cut to the two loft sections so it follows the arc or blade,
    even when the facet tapers. The original outer edges stay welded and uncut.
    """
    a, b, c, d = corners
    span = ((d - a).length + (c - b).length) / 2
    width = ((b - a).length + (c - d).length) / 2
    w = WIDTH * length

    def at(u, v):
        return a.lerp(b, v).lerp(d.lerp(c, v), u)

    def orient(coords):
        contour = [at(u, v) for u, v in coords]
        return contour if area2(contour) > 0 else contour[::-1]

    def cut(kind, coords, depth, bevel, coat='dark', floor_coords=None, u_lip=None):
        floor = orient(floor_coords) if floor_coords is not None else None
        add(kind, orient(coords), depth * length / 21., bevel, coat, floor, u_lip)

    # One band profile per strip, not a grid of boxes. Broad armour bands take
    # two edge courses plus a fine centre hairline; medium bevels and ridge
    # strips take one continuous centre course; slim chamfers take one fine etch.
    ref_w = strip_width or width
    profile = _gatehouse_profile(ref_w, width)

    for v, half, depth, kind in profile:
        bevel = width * half * .45
        floor_half = half * .55
        # Keep the longitudinal end-wall tight so adjacent loft rings read as
        # one unbroken Gatehouse groove instead of a dotted zipper track.
        u_lip = max(1e-4, min(bevel * .30, w * .25, span * .025))
        cut(kind, rect(0., 1., v - half, v + half), depth, bevel,
            floor_coords=rect(0., 1., v - floor_half, v + floor_half), u_lip=u_lip)
    if bezel_v is not None:
        half_u, half_v = min(.28, .13 / span), .068
        # The glass floor and the sloped bezel are inside the crown, with
        # one backed slit per arc or blade rather than a repeated cover row.
        cut('bezel', _trimmed_rect(.5, bezel_v, half_u, half_v, .035), .081,
            min(span * half_u, width * half_v) * .45, 'sglass')


def _register(poly, length, band, service, *, gatehouse=None, bezel_v=None, strip_width=0.):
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
    if gatehouse:
        a, b, c, d = gatehouse
        g_span = ((d - a).length + (c - b).length) / 2
        g_width = ((b - a).length + (c - d).length) / 2
        pad = min(w * .22, g_span * .025, g_width * .04)
    else:
        pad = w * 1.4
    work = _clean(inset(poly, pad))
    if not work:
        return []
    lo, hi = (min(p.x for p in work), max(p.x for p in work))
    bot, top = (min(p.y for p in work), max(p.y for p in work))
    out = []

    def add(kind, contour, height, bevel, coat='dark', floor_contour=None, u_lip=None):
        mouth = _clean(intersect(contour, work))
        if not mouth:
            return
        if any(area2(intersect(mouth, cut.mouth)) > 1e-8 for cut in out):
            return
        if floor_contour is not None and u_lip is not None:
            inner = _clean(inset(mouth, u_lip))
            floor = _clean(intersect(floor_contour, inner)) if inner else []
        else:
            floor = _clean(inset(mouth, bevel))
        if floor:
            out.append(Cut(kind, floor, mouth, height, coat))

    if gatehouse:
        _gatehouse_register(add, gatehouse, bezel_v, length, strip_width)
        return out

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


def _bilinear_pt_n(ca, cb, cc, cd, u, v, poly_n):
    pos = ca.lerp(cb, v).lerp(cd.lerp(cc, v), u)
    du = cd.lerp(cc, v) - ca.lerp(cb, v)
    dv = (cb - ca).lerp(cc - cd, u)
    n = du.cross(dv)
    if n.length > 1e-9:
        if n.dot(poly_n) < 0:
            n.negate()
        n.normalize()
    else:
        n = poly_n
    return pos, n


def _clamp_depth(skin, origin, n, depth):
    start = origin - n * 1e-5
    remain = depth * 2.5
    while remain > 1e-5:
        hit, hit_n, _, dist = skin.ray_cast(start, -n, remain)
        if hit is None:
            break
        if hit_n.dot(n) < 0.:
            thickness = (origin - hit).dot(n)
            if thickness > 0.:
                depth = min(depth, thickness * .39)
            break
        step = dist + 1e-5
        start = hit - n * 1e-5
        remain -= step
    return depth


def _sweep_chains(mesh, original, length, bands):
    """Group consecutive Gatehouse band quads along shared loft-ring edges."""
    edge_uses = {}
    for poly in mesh.polygons:
        vs = poly.vertices
        nv = len(vs)
        for k in range(nv):
            a, b = vs[k], vs[(k + 1) % nv]
            key = (a, b) if a < b else (b, a)
            edge_uses[key] = edge_uses.get(key, 0) + 1

    eligible = {}
    by_start = {}
    for poly in mesh.polygons:
        band = bands.get(poly.index)
        if (band is None or not band.sweep or len(band.corners) != 4 or len(poly.vertices) != 4
                or mesh.materials[poly.material_index].name not in COATS):
            continue
        if poly.area < min(MIN_FACE_AREA, .012 * (length / 12.) ** 2):
            continue
        ids = tuple(poly.vertices)
        if all((original[i] - c).length < 1e-5 for i, c in zip(ids, band.corners)):
            canon, flip = ids, False
        elif all((original[i] - c).length < 1e-5 for i, c in zip((ids[0], ids[3], ids[2], ids[1]), band.corners)):
            canon, flip = (ids[0], ids[3], ids[2], ids[1]), True
        else:
            continue
        ca, cb, cc, cd = band.corners
        span = ((cd - ca).length + (cc - cb).length) / 2
        width = ((cb - ca).length + (cc - cd).length) / 2
        if span <= 1e-5 or width <= 1e-5:
            continue
        prof = tuple(_gatehouse_profile(band.strip_width or width))
        eligible[poly.index] = (poly, band, canon, prof, flip)
        by_start[(canon[0], canon[1])] = poly.index

    nxt, prv = {}, {}
    for idx, (poly, band, canon, prof, flip) in eligible.items():
        end_edge = (canon[3], canon[2])
        mate = by_start.get(end_edge)
        if mate is None or mate == idx:
            continue
        ekey = (end_edge[0], end_edge[1]) if end_edge[0] < end_edge[1] else (end_edge[1], end_edge[0])
        if edge_uses.get(ekey) != 2:
            continue
        mpoly, _, _, mprof, mflip = eligible[mate]
        if mpoly.material_index != poly.material_index or mprof != prof or mflip != flip:
            continue
        if idx not in nxt and mate not in prv:
            nxt[idx] = mate
            prv[mate] = idx

    chains = []
    seen = set()
    for idx in eligible:
        if idx in prv or idx in seen:
            continue
        chain = []
        cur = idx
        while cur is not None and cur not in seen:
            seen.add(cur)
            chain.append(eligible[cur])
            cur = nxt.get(cur)
        if len(chain) >= 2:
            chains.append(chain)
    return chains


def _emit_swept_chain(chain, obj, length, original, skin, vertices, relief, emit_face):
    """Cut continuous swept Gatehouse courses across all loft rings in a chain."""
    m = len(chain)
    profile = chain[0][3]
    flip = chain[0][4]
    slot = chain[0][0].material_index
    use_smooth = chain[0][0].use_smooth

    def face(ids, slot_, smooth_, cut=0., frame=None, floor_coat=None):
        ids = tuple(ids)
        emit_face(ids[::-1] if flip else ids, slot_, smooth_, cut, frame, floor_coat)
    # Compute safe per-ring depths for each course so tapered tips never poke through.
    ring_corners = [c[1].corners for c in chain]
    ring_normals = [c[0].normal.copy() for c in chain]

    def ring_pt_n(k, v):
        if k == 0:
            return _bilinear_pt_n(*ring_corners[0], 0., v, ring_normals[0])
        if k == m:
            return _bilinear_pt_n(*ring_corners[m - 1], 1., v, ring_normals[m - 1])
        p0, n0 = _bilinear_pt_n(*ring_corners[k - 1], 1., v, ring_normals[k - 1])
        _, n1 = _bilinear_pt_n(*ring_corners[k], 0., v, ring_normals[k])
        n = n0 + n1
        return p0, (n.normalized() if n.length > 1e-9 else n1)

    active = []
    for v_c, half, depth_ref, kind in profile:
        nominal = depth_ref * length / 21.
        fl_h = half * .55
        depths = []
        for k in range(m + 1):
            d = nominal
            for vs in (v_c - fl_h, v_c, v_c + fl_h):
                p, n = ring_pt_n(k, vs)
                d = _clamp_depth(skin, p, n, d)
            depths.append(d)
        if min(depths) >= .00010 * length:
            active.append((v_c, half, fl_h, depths, kind))
    if not active:
        return False

    # Build monotonic V stations across [0, 1] and interval kinds between adjacent stations.
    v_st = [0.]
    st_course = [None]  # None for surface (depth 0), else index into active
    iv_kind = []        # 'land', 'wall', 'floor'
    for ci, (v_c, half, fl_h, _, _) in enumerate(active):
        v_st.extend([v_c - half, v_c - fl_h, v_c + fl_h, v_c + half])
        st_course.extend([None, ci, ci, None])
        iv_kind.extend(['land', 'wall', 'floor', 'wall'])
    v_st.append(1.)
    st_course.append(None)
    iv_kind.append('land')
    s_len = len(v_st)

    def add_vert(pos, h):
        idx = len(vertices)
        vertices.append(pos)
        relief.append(min(h / (.0016 * length), 1.))
        return idx

    # Shared vertices along interior loft-ring edges k = 1 .. m - 1.
    rows = [None] * (m + 1)
    for k in range(1, m):
        va, vb = chain[k][2][0], chain[k][2][1]
        row = [va]
        for s in range(1, s_len - 1):
            ci = st_course[s]
            h = active[ci][3][k] if ci is not None else 0.
            p, n = ring_pt_n(k, v_st[s])
            row.append(add_vert(p - n * h, h))
        row.append(vb)
        rows[k] = row

    def quad_frame(poly, band):
        n = poly.normal
        u = band.direction - n * n.dot(band.direction)
        if u.length < .1:
            u = Vector((0, 1, 0)) - n * n.y
        u.normalize()
        v = n.cross(u)
        p0 = band.corners[0]
        base = band.datum + n * (p0 - band.datum).dot(n) - u * band.station

        def fn(i):
            p = vertices[i] - base
            return p.dot(u) / length, p.dot(v) / length, 1.

        return fn

    def emit_strip_quad(a0, a1, b1, b0, kind, fn):
        if kind == 'floor':
            face((a0, a1, b1, b0), slot, False, 1., fn, 'dark')
        elif kind == 'wall':
            face((a0, a1, b1, b0), slot, False, .38, fn, None)
        else:
            face((a0, a1, b1, b0), slot, use_smooth, 0., fn, None)

    def emit_bezel_substrip(poly, band, s, r0, r1, fn):
        ca, cb, cc, cd = band.corners
        v0, v1 = v_st[s], v_st[s + 1]
        q_span = ((cd - ca).length + (cc - cb).length) / 2
        q_width = ((cb - ca).length + (cc - cd).length) / 2
        sub_w = q_width * (v1 - v0)
        b_ids = (r0[s], r0[s + 1], r1[s + 1], r1[s])
        outline = [Vector((0., sub_w)), Vector((0., 0.)), Vector((q_span, 0.)), Vector((q_span, sub_w))]
        half_u = min(.28, .13 / q_span)
        v_sub = (band.bezel_v - v0) / (v1 - v0)
        half_v_sub = .068 / (v1 - v0)
        mouth_uv = _trimmed_rect(.5, v_sub, half_u, half_v_sub, .035)
        mouth_2d = [Vector((u_ * q_span, (1. - v_) * sub_w)) for u_, v_ in mouth_uv]
        if area2(mouth_2d) < 0:
            mouth_2d.reverse()
        pad = min(WIDTH * length * .22, q_span * .025, sub_w * .04)
        work = _clean(inset(outline, pad))
        mouth = _clean(intersect(mouth_2d, work)) if work else []
        bevel = min(q_span * half_u, q_width * .068) * .45
        floor = _clean(inset(mouth, bevel)) if mouth else []
        if not floor:
            face(b_ids, slot, use_smooth, 0., fn, None)
            return

        def world(p, h=0.):
            up_ = p[0] / q_span
            vp_ = v0 + (1. - p[1] / sub_w) * (v1 - v0)
            pos, n_uv = _bilinear_pt_n(ca, cb, cc, cd, up_, vp_, poly.normal)
            return pos - n_uv * h

        depth = .081 * length / 21.
        centre = sum(floor, Vector((0, 0))) / len(floor)
        for pt in [centre, *floor]:
            pos = world(pt, 0.)
            depth = _clamp_depth(skin, pos, poly.normal, depth)
        if depth < .00010 * length:
            face(b_ids, slot, use_smooth, 0., fn, None)
            return
        coords = list(outline) + list(mouth) + list(floor)
        heights = [0.] * (len(outline) + len(mouth)) + [depth] * len(floor)
        contours = [tuple(range(len(outline))),
                    tuple(range(len(outline), len(outline) + len(mouth))),
                    tuple(range(len(outline) + len(mouth), len(coords)))]
        xy, _, tris, source, _, regions = delaunay_2d_cdt(coords, [], contours, 1, 1e-7)
        index = []
        for xy_i, sources in zip(xy, source):
            if not sources or (len(sources) > 1 and max(sources) >= 4):
                raise ValueError(f'{obj.name}: touching bezel contours on face {poly.index}')
            i = sources[0]
            if i < 4:
                index.append(b_ids[i])
            else:
                index.append(add_vert(world(xy_i, heights[i]), heights[i]))
        for tri, region in zip(tris, regions):
            which = max(region, default=0)
            cut = 0. if not which else (1. if which % 2 == 0 else .38)
            coat = 'sglass' if cut == 1. else None
            face((index[i] for i in tri), slot, use_smooth and not which, cut, fn, coat)

    # Start end-cap quad (k = 0): keep original uncut edge (va, vb) and side edges intact.
    p0, b0, ids0, _, _ = chain[0]
    fn0 = quad_frame(p0, b0)
    ca0, cb0, cc0, cd0 = b0.corners
    span0 = ((cd0 - ca0).length + (cc0 - cb0).length) / 2
    u_pad0 = min(.06, .008 / max(span0, 1e-4))
    u_lip0 = min(.12, max(.04, .014 / max(span0, 1e-4)))
    if u_pad0 + u_lip0 > .35:
        u_pad0, u_lip0 = .10, .15
    rm0, rf0 = [None] * s_len, [None] * s_len
    for s in range(1, s_len - 1):
        ci = st_course[s]
        h = (active[ci][3][0] * (1. - u_pad0 - u_lip0) + active[ci][3][1] * (u_pad0 + u_lip0)) if ci is not None else 0.
        pm, _ = _bilinear_pt_n(ca0, cb0, cc0, cd0, u_pad0, v_st[s], p0.normal)
        pf, nf = _bilinear_pt_n(ca0, cb0, cc0, cd0, u_pad0 + u_lip0, v_st[s], p0.normal)
        rm0[s] = add_vert(pm, 0.)
        rf0[s] = add_vert(pf - nf * h, h)
    va0, vb0, vb1, va1 = ids0
    mid = (s_len - 1) // 2
    for s in range(1, mid):
        face((va0, rm0[s + 1], rm0[s]), slot, use_smooth, 0., fn0, None)
    face((va0, vb0, rm0[mid]), slot, use_smooth, 0., fn0, None)
    for s in range(mid, s_len - 2):
        face((vb0, rm0[s + 1], rm0[s]), slot, use_smooth, 0., fn0, None)
    face((va0, rm0[1], va1), slot, use_smooth, 0., fn0, None)
    face((va1, rm0[1], rf0[1]), slot, use_smooth, 0., fn0, None)
    face((va1, rf0[1], rows[1][1]), slot, use_smooth, 0., fn0, None)
    face((rm0[s_len - 2], vb0, vb1), slot, use_smooth, 0., fn0, None)
    face((rf0[s_len - 2], rm0[s_len - 2], vb1), slot, use_smooth, 0., fn0, None)
    face((rows[1][s_len - 2], rf0[s_len - 2], vb1), slot, use_smooth, 0., fn0, None)
    for s in range(1, s_len - 2):
        ramp_kind = 'land' if iv_kind[s] == 'land' else 'wall'
        emit_strip_quad(rm0[s], rm0[s + 1], rf0[s + 1], rf0[s], ramp_kind, fn0)
        emit_strip_quad(rf0[s], rf0[s + 1], rows[1][s + 1], rows[1][s], iv_kind[s], fn0)

    # Interior quads (k = 1 .. m - 2): zero bridges, pure swept courses (plus optional bezel sub-strip).
    for k in range(1, m - 1):
        pk, bk, _, _, _ = chain[k]
        fnk = quad_frame(pk, bk)
        r0, r1 = rows[k], rows[k + 1]
        bezel_s = None
        if bk.bezel_v is not None:
            for s in range(s_len - 1):
                if iv_kind[s] == 'land' and v_st[s] < bk.bezel_v < v_st[s + 1]:
                    bezel_s = s
                    break
        for s in range(s_len - 1):
            if s == bezel_s:
                emit_bezel_substrip(pk, bk, s, r0, r1, fnk)
            else:
                emit_strip_quad(r0[s], r0[s + 1], r1[s + 1], r1[s], iv_kind[s], fnk)

    # End cap quad (k = m - 1): keep original uncut edge (vd, vc) and side edges intact.
    pm_, bm_, idsm, _, _ = chain[m - 1]
    fnm = quad_frame(pm_, bm_)
    cam, cbm, ccm, cdm = bm_.corners
    spanm = ((cdm - cam).length + (ccm - cbm).length) / 2
    u_padm = min(.06, .008 / max(spanm, 1e-4))
    u_lipm = min(.12, max(.04, .014 / max(spanm, 1e-4)))
    if u_padm + u_lipm > .35:
        u_padm, u_lipm = .10, .15
    uf1, um1 = 1. - u_padm - u_lipm, 1. - u_padm
    rf1, rm1 = [None] * s_len, [None] * s_len
    for s in range(1, s_len - 1):
        ci = st_course[s]
        h = (active[ci][3][m - 1] * (1. - uf1) + active[ci][3][m] * uf1) if ci is not None else 0.
        pf, nf = _bilinear_pt_n(cam, cbm, ccm, cdm, uf1, v_st[s], pm_.normal)
        pm, _ = _bilinear_pt_n(cam, cbm, ccm, cdm, um1, v_st[s], pm_.normal)
        rf1[s] = add_vert(pf - nf * h, h)
        rm1[s] = add_vert(pm, 0.)
    vam, vbm, vcm, vdm = idsm
    rlast = rows[m - 1]
    for s in range(1, s_len - 2):
        emit_strip_quad(rlast[s], rlast[s + 1], rf1[s + 1], rf1[s], iv_kind[s], fnm)
        ramp_kind = 'land' if iv_kind[s] == 'land' else 'wall'
        emit_strip_quad(rf1[s], rf1[s + 1], rm1[s + 1], rm1[s], ramp_kind, fnm)
    for s in range(1, mid):
        face((rm1[s], rm1[s + 1], vdm), slot, use_smooth, 0., fnm, None)
    face((rm1[mid], vcm, vdm), slot, use_smooth, 0., fnm, None)
    for s in range(mid, s_len - 2):
        face((rm1[s], rm1[s + 1], vcm), slot, use_smooth, 0., fnm, None)
    face((vam, rlast[1], rf1[1]), slot, use_smooth, 0., fnm, None)
    face((vam, rf1[1], rm1[1]), slot, use_smooth, 0., fnm, None)
    face((vam, rm1[1], vdm), slot, use_smooth, 0., fnm, None)
    face((rlast[s_len - 2], vbm, rf1[s_len - 2]), slot, use_smooth, 0., fnm, None)
    face((rf1[s_len - 2], vbm, rm1[s_len - 2]), slot, use_smooth, 0., fnm, None)
    face((rm1[s_len - 2], vbm, vcm), slot, use_smooth, 0., fnm, None)
    return True


def machine(obj, length, bands, *, service=False, audit=None):
    mesh = obj.data
    original = [v.co.copy() for v in mesh.vertices]
    vertices, faces, mask, frames, slots, smooth, floor_coats = list(original), [], [], [], [], [], []
    relief = [0.] * len(original)
    mesh.calc_loop_triangles()
    triangles = {}
    for tri in mesh.loop_triangles:
        triangles.setdefault(tri.polygon_index, []).append((tuple(tri.vertices), tri.normal.copy()))
    skin = BVHTree.FromPolygons(original, [t.vertices[:] for t in mesh.loop_triangles], all_triangles=True)

    def face(ids, slot, use_smooth, cut=0., frame=None, floor_coat=None):
        ids = tuple(ids)
        faces.append(ids)
        mask.append(cut)
        frames.extend(frame(i) if frame else (0., 0., 0.) for i in ids)
        slots.append(slot)
        smooth.append(use_smooth)
        floor_coats.append(floor_coat)

    swept = set()
    if bands:
        for chain in _sweep_chains(mesh, original, length, bands):
            if _emit_swept_chain(chain, obj, length, original, skin, vertices, relief, face):
                swept.update(entry[0].index for entry in chain)

    for poly in mesh.polygons:
        if poly.index in swept:
            continue
        slot = poly.material_index
        band = bands.get(poly.index)
        minimum = .006 if service else .012 if band else .06
        if (mesh.materials[slot].name not in COATS
                or poly.area < min(MIN_FACE_AREA, minimum * (length / 12.) ** 2)):
            face(poly.vertices, slot, poly.use_smooth)
            if audit and poly.area >= MIN_FACE_AREA:
                audit(obj, poly.index, poly.normal, None, [])
            continue
        direction, datum, station = (band.direction, band.datum, band.station) if band else (Vector((1, 0, 0)), Vector(), 0.)
        count = 0
        # Non-planar loft quads (such as E13's twisted fan blades) keep one whole
        # bilinear surface instead of splitting along a diagonal, so Gatehouse
        # courses run unbroken and port/starboard bezels stay strictly mirrored.
        ids_quad = tuple(poly.vertices)
        use_bilinear = (
            band is not None and len(band.corners) == 4 and len(ids_quad) == 4
            and max(abs((mesh.vertices[i].co - mesh.vertices[ids_quad[0]].co).dot(poly.normal)) for i in ids_quad) >= 2e-5
            and all((mesh.vertices[i].co - corner).length < 1e-5 for i, corner in zip(ids_quad, band.corners))
        )
        if use_bilinear:
            ca, cb, cc, cd = band.corners
            q_span = ((cd - ca).length + (cc - cb).length) / 2
            q_width = ((cb - ca).length + (cc - cd).length) / 2
            if q_span > 1e-5 and q_width > 1e-5:
                facets = [(ids_quad, list(band.corners), poly.normal.copy(), True)]
            else:
                use_bilinear = False
        if not use_bilinear:
            facets = [(ids, pts, n, False) for ids, pts, n in _facets(mesh, poly, triangles)]

        for ids, points, n, bilinear in facets:
            u = direction - n * n.dot(direction)
            if u.length < .1:
                u = Vector((0, 1, 0)) - n * n.y
            u.normalize()
            v = n.cross(u)
            p0 = points[0]
            # Translate the datum only in-plane to keep good CDT precision.
            base = datum + n * (p0 - datum).dot(n) - u * station

            def frame(i):
                p = vertices[i] - base
                return p.dot(u) / length, p.dot(v) / length, 1.

            if bilinear:
                ca, cb, cc, cd = band.corners
                q_span = ((cd - ca).length + (cc - cb).length) / 2
                q_width = ((cb - ca).length + (cc - cd).length) / 2
                outline = [Vector((0., q_width)), Vector((0., 0.)), Vector((q_span, 0.)), Vector((q_span, q_width))]

                def world(p, depth=0.):
                    up_ = p[0] / q_span
                    vp_ = 1. - p[1] / q_width
                    pos = ca.lerp(cb, vp_).lerp(cd.lerp(cc, vp_), up_)
                    if depth == 0.:
                        return pos
                    du_ = cd.lerp(cc, vp_) - ca.lerp(cb, vp_)
                    dv_ = (cb - ca).lerp(cc - cd, up_)
                    n_uv = du_.cross(dv_)
                    if n_uv.length > 1e-9:
                        if n_uv.dot(n) < 0:
                            n_uv.negate()
                        n_uv.normalize()
                    else:
                        n_uv = n
                    return pos - n_uv * depth

                cuts = _register(outline, length, True, service,
                                 gatehouse=tuple(outline), bezel_v=band.bezel_v,
                                 strip_width=band.strip_width)
            else:
                def local(p):
                    return Vector(((p - base).dot(u), (p - base).dot(v)))

                outline = [local(p) for p in points]

                def world(p, depth=0.):
                    return base + u * p[0] + v * p[1] - n * depth

                if band and band.corners:
                    cuts = _register(outline, length, True, service,
                                     gatehouse=tuple(map(local, band.corners)), bezel_v=band.bezel_v,
                                     strip_width=band.strip_width)
                else:
                    cuts = _register(outline, length, band is not None, service)
            # Front and back tooling must leave a web in thin core petals,
            # frames and folded flanges. Only check near the intended depth.
            for cut in cuts:
                centre = sum(cut.floor, Vector((0, 0))) / len(cut.floor)
                for p in [centre, *cut.floor]:
                    origin = world(p, 0.)
                    start = origin - n * 1e-5
                    remain = cut.depth * 2.5
                    while remain > 1e-5:
                        hit, hit_n, _, dist = skin.ray_cast(start, -n, remain)
                        if hit is None:
                            break
                        if hit_n.dot(n) < 0.:
                            thickness = (origin - hit).dot(n)
                            if thickness > 0.:
                                cut.depth = min(cut.depth, thickness * .39)
                            break
                        # Skip this quad's own triangulated chord on warped bilinear faces.
                        step = dist + 1e-5
                        start = hit - n * 1e-5
                        remain -= step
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
                coat = cuts[which // 2 - 1].coat if cut == 1. else None
                face((index[i] for i in tri), slot, poly.use_smooth and not which, cut, frame, coat)
            if audit:
                audit(obj, poly.index, n, world, cuts)
            count += len(cuts)
        if audit and not count:
            audit(obj, poly.index, poly.normal, None, [])

    if not any(mask):
        return
    # Like Gatehouse, floors take the dark recess or smoked glass coat.
    # Walls stay in the parent coat, so the light shows the two cut edges.
    from kit import mat

    coats = {}
    for coat in dict.fromkeys(c for c in floor_coats if c):
        index = mesh.materials.find(coat)
        if index == -1:
            index = len(mesh.materials)
            mesh.materials.append(mat(coat))
        coats[coat] = index
    slots = [coats.get(coat, slot) for slot, coat in zip(slots, floor_coats)]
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
