"""Continuous silver leading on blown glass, with the Prism's sculpted
clasps, rose-cut focal lenses, cane cuffs and aft observatory arch.
The silver grid is baked into the glass with raised relief. Only the
sculpted ornaments need physical clearance and shatter cuts.
"""

import math
from math import cos, pi, sin, tau

import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

# Canonical Glasswrights material zones used by v3 trim (100% native to ithar/stack.py).
TRIM_ZONES = ('gw_pearl', 'gw_silver', 'gw_prism_lens', 'gw_light')
GLOW_TRIM_ZONES = {'gw_prism_lens', 'gw_light'}

# Exact I15_11 transverse break seams (sheet units) and tight 0.03-unit split band for finished transom joints.
BREAK_B1 = -4.35
BREAK_B2 = 4.05

# Known I15_11 RCS thruster vent locations (sheet units, vent radius 0.085) when K.points is unavailable.
DEFAULT_RCS_KEEPOUTS = (
    (Vector((-3.2,  2.920, 0.0)),  0.145),   # hp_rcs_0
    (Vector((-3.2, -2.920, 0.0)),  0.145),   # hp_rcs_1
    (Vector((3.0,   2.906, 0.0)),  0.145),   # hp_rcs_2
    (Vector((3.0,  -2.906, 0.0)),  0.145),   # hp_rcs_3
)


# ---------------------------------------------------------------------------------------------------------- mesh helpers
def _loft(rings):
    """Closed watertight lofted solid from ordered cross-section rings, capped at both ends."""
    if len(rings) < 2:
        return [], []
    n = len(rings[0])
    verts = [tuple(v) for ring in rings for v in ring]
    faces = [tuple(reversed(range(n)))]
    for i in range(0, len(verts) - n, n):
        for j in range(n):
            k = (j + 1) % n
            faces.append((i + j, i + k, i + n + k, i + n + j))
    end0 = len(verts) - n
    faces.append(tuple(range(end0, end0 + n)))
    return verts, faces


def _torus_loft(profile_rings):
    """Closed watertight annular solid where profile_rings[i] is a P-point cross-section around a full loop."""
    n = len(profile_rings)
    if n < 3:
        return [], []
    p = len(profile_rings[0])
    verts = [tuple(v) for ring in profile_rings for v in ring]
    faces = []
    for i in range(n):
        inext = (i + 1) % n
        a, b = i * p, inext * p
        for q in range(p):
            qn = (q + 1) % p
            faces.append((a + q, b + q, b + qn, a + qn))
    return verts, faces


def _join(meshes):
    verts, faces = [], []
    for mv, mf in meshes:
        if not mv or not mf:
            continue
        off = len(verts)
        verts.extend(mv)
        faces.extend(tuple(off + i for i in f) for f in mf)
    return verts, faces


def _clean_polyline(points, normals, min_step=0.006):
    """Remove near-duplicate consecutive polyline samples so swept rings never degenerate into zero-area faces."""
    if len(points) < 2:
        return [], []
    out_p = [points[0]]
    out_n = [normals[0]]
    for p, n in zip(points[1:], normals[1:]):
        if (p - out_p[-1]).length >= min_step:
            out_p.append(p)
            out_n.append(n)
    if len(out_p) < 2:
        return [], []
    return out_p, out_n


def _silver_cord(points, normals, radii, *, sides=6, flute_amp=0.03, twist_rate=5.0,
                 bead_amp=0.0, bead_freq=40.0, proud_bias=0.35, taper_ends=True):
    """Sweep a sleek burnished-silver or beaded milgrain leading rail along 3D `points`.

    Uses a smooth elliptical dome cross-section shifted outward by `proud_bias * r` while keeping the lower flank
    embedded solidly inside the host hull/glass skin (zero gaps, zero floating). Optional `bead_amp` adds fine
    jeweler milgrain beading along the frame length.
    """
    pts, nrms = _clean_polyline(points, normals, min_step=0.005)
    m = len(pts)
    if m < 2:
        return [], []
    # Resample radii if points were filtered.
    if len(radii) != m:
        r0 = radii[0] if radii else 0.012
        r1 = radii[-1] if radii else r0
        r_mid = radii[len(radii) // 2] if radii else r0
        rads = [r0 + (r_mid - r0) * sin(pi * i / max(1, m - 1)) for i in range(m)]
        rads[-1] = r1
    else:
        rads = list(radii)

    rings = []
    arc = 0.0
    prev_b = None
    for i in range(m):
        p = pts[i]
        if i > 0:
            arc += (p - pts[i - 1]).length
        i0, i1 = max(0, i - 1), min(m - 1, i + 1)
        t = pts[i1] - pts[i0]
        if t.length < 1e-7:
            t = (pts[min(m - 1, i + 1)] - pts[max(0, i - 1)])
        if t.length < 1e-7:
            t = Vector((1.0, 0.0, 0.0))
        else:
            t.normalize()
        n = nrms[i] - t * nrms[i].dot(t)
        if n.length < 1e-5:
            n = t.orthogonal()
        n.normalize()
        b = t.cross(n).normalized()
        # Keep frame twist consistent along sharp curves so rings never invert inside-out.
        if prev_b is not None and b.dot(prev_b) < 0.0:
            b = -b
            n = -n
        prev_b = b

        r = rads[i]
        if taper_ends and m >= 4:
            if i == 0 or i == m - 1:
                r *= 0.30
            elif i == 1 or i == m - 2:
                r *= 0.74
        if bead_amp > 0.0:
            r *= (1.0 + bead_amp * sin(arc * bead_freq))
        r = max(0.0024, r)
        phi = arc * twist_rate
        c = p + n * (r * proud_bias)
        ring = []
        for j in range(sides):
            a = phi + tau * j / sides
            flute = 1.0 + flute_amp * cos(2.0 * a)
            ring.append(tuple(c + b * (cos(a) * r * 0.96 * flute) + n * (sin(a) * r * 1.08 * flute)))
        rings.append(ring)
    return _loft(rings)


def _rose_cut_lens(center, axis, u_vec, rx, ry, height, back_depth=0.05, sides=10):
    """Watertight rose-cut faceted optical crystal stone (matches ithar/parts.py cut_lens silhouette + closed back)."""
    c = Vector(center)
    ax = Vector(axis).normalized()
    u = Vector(u_vec) - ax * Vector(u_vec).dot(ax)
    u = u.normalized() if u.length > 1e-6 else ax.orthogonal().normalized()
    w = ax.cross(u).normalized()

    def ring(sx, sy, d, phase=0.0):
        return [
            tuple(c + ax * d + u * (rx * sx * cos(phase + tau * i / sides))
                  + w * (ry * sy * sin(phase + tau * i / sides)))
            for i in range(sides)
        ]

    base = ring(0.84, 0.84, -back_depth, 0.0)
    girdle = ring(1.00, 1.00, 0.0, 0.0)
    crown = ring(0.58, 0.58, height * 0.60, pi / sides)
    apex = tuple(c + ax * height)
    verts = base + girdle + crown + [apex]
    n = sides
    faces = [tuple(reversed(range(n)))]
    for i in range(n):
        j = (i + 1) % n
        faces.append((i, j, n + j, n + i))
        faces.append((n + i, n + j, 2 * n + i))
        faces.append((n + j, 2 * n + j, 2 * n + i))
        faces.append((2 * n + i, 2 * n + j, 3 * n))
    return verts, faces


def _ensure_positive_volume_islands(bm, support=None):
    """Orient each closed solid and remove unsupported offcuts after splitting a lead rail."""
    bm.faces.ensure_lookup_table()
    seen = set()
    to_flip = []
    offcuts = []
    for f0 in bm.faces:
        if f0.index in seen:
            continue
        comp = []
        stack = [f0]
        seen.add(f0.index)
        while stack:
            f = stack.pop()
            comp.append(f)
            for e in f.edges:
                for f2 in e.link_faces:
                    if f2.index not in seen:
                        seen.add(f2.index)
                        stack.append(f2)
        if support is not None:
            verts = {v for f in comp for v in f.verts}
            ids = {v: i for i, v in enumerate(verts)}
            piece = BVHTree.FromPolygons([v.co for v in verts], [[ids[v] for v in f.verts] for f in comp])
            if not piece.overlap(support):
                offcuts.extend(verts)
                continue
        origin = f0.verts[0].co
        vol = 0.0
        for f in comp:
            v0 = f.verts[0].co - origin
            for k in range(1, len(f.verts) - 1):
                vol += v0.dot((f.verts[k].co - origin).cross(f.verts[k + 1].co - origin)) / 6.0
        if vol < 0.0:
            to_flip.extend(comp)
    if to_flip:
        bmesh.ops.reverse_faces(bm, faces=to_flip)
    if offcuts:
        bmesh.ops.delete(bm, geom=offcuts, context='VERTS')


def _split_seams(bm, breaks):
    """Cut the came at the same plan paths exported in voidsworn_destruct.

    Straighten each path temporarily, cut both sides in one pass and cap
    the open ends separately. The visible outline stays on its original seat.
    """
    low = min(v.co.x for v in bm.verts)
    high = max(v.co.x for v in bm.verts)
    for seam in breaks:
        if seam['kind'] != 'break':
            continue
        for path in ([(seam['x'], 0.)], seam.get('path')):
            if not path:
                continue
            xs, ys = zip(*path)
            if high <= min(xs) or low >= max(xs):
                continue
            def shift(sign):
                verts = list(bm.verts)
                dx = np.interp([v.co.y for v in verts], ys, xs)
                for v, d in zip(verts, dx):
                    v.co.x += sign * d

            # Keep a cut corner on both boundaries where the jagged path
            # meets the nominal plane. Moving only X can reopen a cap.
            if len(path) > 1:
                crossings = [y0 + (y1 - y0) * (seam['x'] - x0) / (x1 - x0)
                             for (x0, y0), (x1, y1) in zip(path, path[1:])
                             if min(x0, x1) <= seam['x'] <= max(x0, x1) and x1 != x0]
                for v in bm.verts:
                    if crossings and abs(v.co.x - seam['x']) < 1e-6:
                        y = min(crossings, key=lambda y: abs(y - v.co.y))
                        if abs(y - v.co.y) < .001:
                            v.co.y = y
            shift(-1)
            # A grazing plane can leave microscopic triangular slivers.
            # Snap near-coincident corners before cutting the two caps.
            for v in bm.verts:
                if abs(v.co.x) < .00005:
                    v.co.x = 0.
            cut = bmesh.ops.bisect_plane(bm, geom=list(bm.verts) + list(bm.edges) + list(bm.faces),
                                         plane_co=(0, 0, 0), plane_no=(1, 0, 0), dist=1e-6)
            edges = [e for e in cut['geom_cut'] if isinstance(e, bmesh.types.BMEdge)]
            if edges:
                bmesh.ops.split_edges(bm, edges=edges)
                boundary = [e for e in bm.edges if e.is_boundary]
                bmesh.ops.holes_fill(bm, edges=boundary)
            shift(1)
    bm.faces.index_update()


def _make_trim_obj(K, name, verts, faces, mat_name, *, smooth=False, tag='', support=None):
    """Create a strictly closed manifold, positive-volume hull-trim object with valid Glasswright attributes."""
    if not verts or not faces:
        return None
    ob = K._obj(name, verts, faces, mat_name, smooth=smooth, grp='hull', role='hull', recalc_normals=False)
    me = ob.data
    bm = bmesh.new()
    bm.from_mesh(me)
    _split_seams(bm, K.inside)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    _ensure_positive_volume_islands(bm, support)
    bm.to_mesh(me)
    bm.free()
    for poly in me.polygons:
        poly.use_smooth = smooth
    if mat_name == 'gw_pearl':
        n = len(me.vertices)
        xs = np.array([v.co.x for v in me.vertices], dtype=np.float32)
        ys = np.array([v.co.y for v in me.vertices], dtype=np.float32)
        zs = np.array([v.co.z for v in me.vertices], dtype=np.float32)
        if tag == 'arch':
            y_span = max(float(ys.max() - ys.min()), 1e-4)
            along = (ys - ys.min()) / y_span
            across = np.clip((xs - float(xs.mean())) * 2.4, -0.85, 0.85)
        else:
            x_span = max(float(xs.max() - xs.min()), 1e-4)
            along = (xs - xs.min()) / x_span
            across = np.sin((ys + zs) * 2.6) * 0.55
        for aname in ('gw_across', 'gw_along', 'gw_smooth', 'gw_blown'):
            if me.attributes.get(aname) is None:
                me.attributes.new(aname, 'FLOAT', 'POINT')
        me.attributes['gw_across'].data.foreach_set('value', across.astype(np.float32))
        me.attributes['gw_along'].data.foreach_set('value', along.astype(np.float32))
        me.attributes['gw_smooth'].data.foreach_set('value', np.ones(n, np.float32))
        me.attributes['gw_blown'].data.foreach_set('value', np.ones(n, np.float32))
    if mat_name in GLOW_TRIM_ZONES:
        ob['emissive_zone'] = mat_name
    ob['gw_trim'] = 1
    if tag:
        ob['gw_trim_part'] = tag
    me.update()
    return ob


# --------------------------------------------------------------------------------------------- BVH, clearances & canes
class _HullSurface:
    """Fast BVH wrapper for sampling real blown-glass pod and bridge skins."""

    def __init__(self, objs):
        verts, faces = [], []
        for ob in objs:
            if ob is None or ob.type != 'MESH' or not len(ob.data.polygons):
                continue
            off = len(verts)
            mw = ob.matrix_world
            verts.extend(mw @ v.co for v in ob.data.vertices)
            faces.extend(tuple(off + idx for idx in p.vertices) for p in ob.data.polygons)
        if not faces:
            raise ValueError('identity: empty hull surface for BVH fitting')
        self.bvh = BVHTree.FromPolygons(verts, faces)

    def pod_hit(self, x, yc, angle, reach=3.5, squash=1.0):
        d_out = Vector((0.0, cos(angle), squash * sin(angle))).normalized()
        origin = Vector((x, yc, 0.0)) + d_out * reach
        loc, nrm, _, _ = self.bvh.ray_cast(origin, -d_out, reach * 1.4)
        if loc is None:
            return None, None
        n = nrm.normalized()
        if n.dot(d_out) < 0.0:
            n = -n
        return loc, n

    def ray(self, origin, direction, reach=4.0):
        loc, nrm, _, _ = self.bvh.ray_cast(Vector(origin), Vector(direction).normalized(), reach)
        if loc is None:
            return None, None
        return loc, nrm.normalized()

    def nearest(self, pt):
        loc, nrm, _, dist = self.bvh.find_nearest(Vector(pt))
        if loc is None:
            return None, None, 1e9
        return loc, nrm.normalized(), dist


def _side_rays(K):
    """Reserve the side-facing Stage 7 rays in sheet space, independent of skin depth."""
    rays = []
    for point in K.points:
        if point['kind'] not in ('breach', 'board', 'rcs'):
            continue
        # GA1's aft port breach searches past the engine. Its first open
        # hit is +.113 X, -.170 Z. Keep nearer candidates clear as well.
        aft = K.code == 'ithar_GA1' and point['name'] == 'hp_breach_4'
        if K.code != 'ithar_GP1' and not aft:
            continue
        rx, rz = (.38, .22) if aft else (.085, .085)
        rays.append((Vector(point['pos']), rx, rz))
    return rays


def _blocks_ray(pt, rays):
    return any(pt.y * p.y > 0 and ((pt.x - p.x) / rx) ** 2 + ((pt.z - p.z) / rz) ** 2 < 1
               for p, rx, rz in rays)


class _ClearanceGuard:
    """Strict BVH + analytic clearance guard against weapons, engines, turret, bridges, RCS/hardpoints, and lenses."""

    def __init__(self, K, bridge_objs, yp):
        # Collect all non-hull exterior mounts (engines E1/E2, lances L1/L2, turret O1_crown).
        mount_objs = [
            o for o in K.coll.objects
            if o.type == 'MESH' and o.get('role') not in ('hull', 'interior') and not o.get('inside')
            and len(o.data.polygons) > 0
        ]
        self.mount_bvh = _HullSurface(mount_objs) if mount_objs else None
        self.bridge_bvh = _HullSurface(bridge_objs) if bridge_objs else None
        self.yp = yp

        self.rays = _side_rays(K)
        # Keep the physical RCS vent clear in addition to the side ray.
        self.hp_spheres = []
        raw_pts = getattr(K, 'points', None) or []
        if raw_pts:
            for p in raw_pts:
                if p.get('kind', '') == 'rcs':
                    self.hp_spheres.append((Vector(p['pos']), 0.145))
        if not self.hp_spheres:
            self.hp_spheres.extend(DEFAULT_RCS_KEEPOUTS)
        self.lens_keepouts = []

    def add_lens_keepout(self, center, radius):
        self.lens_keepouts.append((Vector(center), float(radius)))

    def in_stern_engine_envelope(self, pt, pad=0.030):
        """Clear post-weapons.fit E1/E2 grown stern drives (x <= -5.63, r <= 0.62 around yc=+/-1.72)."""
        if pt.x > -5.63 + pad:
            return False
        dy = abs(pt.y) - self.yp
        return math.hypot(dy, pt.z) < 0.618 + pad

    def in_bow_lance_envelope(self, pt, pad=0.05):
        return pt.x >= 6.80 - pad

    def blocked_for_pod_trim(self, pt, *, pad_mount=0.045, pad_bridge=0.042, check_lenses=True):
        """True if `pt` is inside or too close to any engine, weapon, bridge arch, hardpoint, or focal lens."""
        if self.in_stern_engine_envelope(pt, pad=pad_mount) or self.in_bow_lance_envelope(pt, pad=pad_mount):
            return True
        if self.mount_bvh is not None:
            _, _, dm = self.mount_bvh.nearest(pt)
            if dm < pad_mount:
                return True
        if self.bridge_bvh is not None and pad_bridge > 0.0:
            _, _, db = self.bridge_bvh.nearest(pt)
            if db < pad_bridge:
                return True
        if _blocks_ray(pt, self.rays):
            return True
        for hp, hr in self.hp_spheres:
            if (pt - hp).length < hr:
                return True
        if check_lenses:
            for kp, kr in self.lens_keepouts:
                if (pt - kp).length < kr:
                    return True
        return False


def _ease(t):
    t = max(0.0, min(1.0, t))
    return t * t * (3.0 - 2.0 * t)


def _pod_squash(x, *, xb=6.15):
    return 0.86 + 0.14 * _ease((x - (xb - 1.7)) / 1.2)


def _cane_geom(x, k, side, *, n_canes=11, twist=0.17, fill=0.55, xs=-6.55, xb=6.15):
    """Exact (centre_angle, half_width) of blown cane `k` at station `x` (matches ithar_GP1.py + blown_body.py)."""
    step = tau / n_canes
    start = 0.15 if side > 0 else 0.4
    seed = 1.3 if side > 0 else 4.1
    calm = max(_ease((x - (xb - 2.4)) / 2.0), 0.7 * _ease(((xs + 1.6) - x) / 1.4))
    base = start + side * twist * x
    kw = k % n_canes
    sgn = 1.0 if kw % 2 == 0 else -1.0
    ph = float(kw)
    centre = base + k * step + (1.0 - calm) * 0.20 * sgn * sin(0.85 * x + 1.7 * ph + seed)
    width = 0.5 * step * (fill + (1.0 - fill) * calm) * (
        1.0 + (1.0 - calm) * 0.38 * sin(0.9 * x + 2.3 * ph + 0.6 * seed) + 0.16 * calm
    )
    return centre, width


def _cove_edges(x, k, side):
    c1, w1 = _cane_geom(x, k, side)
    c2, w2 = _cane_geom(x, k + 1, side)
    e1, e2 = c1 + w1, c2 - w2
    return e1, e2, e2 - e1, 0.5 * (e1 + e2)


def _smooth_pts(pts, passes=2):
    if len(pts) < 3:
        return list(pts)
    out = [p.copy() for p in pts]
    for _ in range(passes):
        nxt = [out[0]]
        for i in range(1, len(out) - 1):
            nxt.append(out[i - 1] * 0.25 + out[i] * 0.50 + out[i + 1] * 0.25)
        nxt.append(out[-1])
        out = nxt
    return out


def _build_cusp_clasps(K, pod_surfs, yp, guard):
    """Sculpted Venetian blown-pearl & silver teardrop clasp finials nested at natural cane convergence cusps."""
    clasp_pearl = []
    clasp_silver = []

    xa, xb = -3.88, 3.58
    n_st = int(round((xb - xa) / 0.075))
    xs = [xa + (xb - xa) * i / n_st for i in range(n_st + 1)]

    for side in (1, -1):
        surf = pod_surfs[side]
        yc = side * yp
        for k in range(11):
            spans = [_cove_edges(x, k, side)[2] for x in xs]
            cusp_xs = []
            win = 12
            for i in range(2, len(xs) - 2):
                if spans[i] <= 0.060 and spans[i - 1] > 0.060 and max(spans[max(0, i - win):i]) > 0.12:
                    if not cusp_xs or abs(xs[i] - cusp_xs[-1][0]) > 0.90:
                        cusp_xs.append((xs[i], 1.0))
                elif spans[i] <= 0.060 and spans[i + 1] > 0.060 and max(spans[i + 1:min(len(xs), i + win + 1)]) > 0.12:
                    if not cusp_xs or abs(xs[i] - cusp_xs[-1][0]) > 0.90:
                        cusp_xs.append((xs[i], -1.0))

            for xc, dir_x in cusp_xs:
                _, _, _, a_mid = _cove_edges(xc, k, side)
                sq = _pod_squash(xc)
                loc, nrm = surf.pod_hit(xc, yc, a_mid, squash=sq)
                if loc is None or guard.blocked_for_pod_trim(loc, pad_mount=0.16, pad_bridge=0.22):
                    continue
                _, _, _, a_fwd = _cove_edges(xc + 0.16 * dir_x, k, side)
                loc_f, _ = surf.pod_hit(xc + 0.16 * dir_x, yc, a_fwd, squash=_pod_squash(xc + 0.16 * dir_x))
                if loc_f is None:
                    continue
                d_rad = Vector((0.0, cos(a_mid), sq * sin(a_mid))).normalized()
                n = (nrm * 0.45 + d_rad * 0.55).normalized()
                t_dir = loc_f - loc
                t_dir = t_dir - n * t_dir.dot(n)
                if t_dir.length < 1e-6:
                    continue
                t_dir.normalize()
                b_dir = t_dir.cross(n).normalized()

                clasp_len = 0.40
                clasp_hw = 0.068
                clasp_h = 0.030
                st = []
                rim_l, rim_r, mid_pts, rim_n = [], [], [], []
                ok = True
                for s_i in range(11):
                    u = s_i / 10.0
                    du = (u - 0.30) * clasp_len
                    wf = sin(pi * (u ** 0.72)) ** 0.84
                    hw = max(0.004, clasp_hw * wf)
                    ht = max(0.004, clasp_h * (0.20 + 0.80 * wf))
                    q0 = loc + t_dir * du
                    hq, hn = surf.ray(q0 + n * 0.9, -n, reach=1.8)
                    p_s = hq if hq is not None else q0
                    if guard.blocked_for_pod_trim(p_s, pad_mount=0.06, pad_bridge=0.08):
                        ok = False
                        break
                    pn = hn if (hn is not None and hn.dot(n) > 0.25) else n
                    sink = 0.032
                    st.append([
                        tuple(p_s - b_dir * hw - pn * sink),
                        tuple(p_s - b_dir * (hw * 0.72) + pn * (ht * 0.65)),
                        tuple(p_s + pn * ht),
                        tuple(p_s + b_dir * (hw * 0.72) + pn * (ht * 0.65)),
                        tuple(p_s + b_dir * hw - pn * sink),
                    ])
                    rim_l.append(p_s - b_dir * (hw * 0.86) + pn * (ht * 0.34))
                    rim_r.append(p_s + b_dir * (hw * 0.86) + pn * (ht * 0.34))
                    mid_pts.append(p_s + pn * (ht * 0.90))
                    rim_n.append(pn)
                if not ok:
                    continue
                clasp_pearl.append(_loft(st))
                r_rim = [0.0105] * len(rim_l)
                r_mid = [0.0115 * (0.65 + 0.45 * sin(pi * i / (len(mid_pts) - 1))) for i in range(len(mid_pts))]
                clasp_silver.append(_silver_cord(rim_l, rim_n, r_rim, sides=6, flute_amp=0.02, proud_bias=0.32))
                clasp_silver.append(_silver_cord(rim_r, rim_n, r_rim, sides=6, flute_amp=0.02, proud_bias=0.32))
                clasp_silver.append(_silver_cord(mid_pts, rim_n, r_mid, sides=6, flute_amp=0.02, proud_bias=0.35))

    _make_trim_obj(K, 'gw_filigree_clasps_mid_pearl', *_join(clasp_pearl), 'gw_pearl', smooth=True, tag='filigree')
    _make_trim_obj(K, 'gw_filigree_clasps_mid_silver', *_join(clasp_silver), 'gw_silver', smooth=True, tag='filigree')


# ----------------------------------------------------------- 3. Integrated rose-cut amethyst lenses in petal calyxes
def _build_petal_lens(surf, center, n_out, tangent_dir, rx, ry, lens_h, *, tail_len=0.44, lead_len=0.38):
    """Build one organically integrated rose-cut faceted amethyst crystal lens cradled in a blown-pearl & silver calyx."""
    n = Vector(n_out).normalized()
    u = Vector(tangent_dir)
    u = u - n * u.dot(n)
    u = u.normalized() if u.length > 1e-6 else n.orthogonal().normalized()
    v = n.cross(u).normalized()

    def hull_pt(du, dv):
        q = center + u * du + v * dv
        loc, nrm = surf.ray(q + n * 1.2, -n, reach=2.4)
        if loc is None:
            return q, n
        pn = nrm if nrm.dot(n) > 0.2 else n
        return loc, pn

    ap_ds = []
    for du in (-rx * 0.6, 0.0, rx * 0.6):
        for dv in (-ry * 0.6, 0.0, ry * 0.6):
            hp, _ = hull_pt(du, dv)
            ap_ds.append((hp - center).dot(n))
    z_seat = max(ap_ds) - 0.008

    pearl_parts, silver_parts, gem_parts = [], [], []

    for psgn in (-1.0, 1.0):
        st = []
        silver_outer, silver_nrm = [], []
        n_steps = 18
        for i in range(n_steps + 1):
            t = i / n_steps
            du = -tail_len + (tail_len + lead_len) * t
            swell = sin(pi * (t ** 0.88)) ** 0.78
            dv_in = psgn * (ry * 0.86 * (sin(pi * t) ** 1.12))
            petal_w = max(0.008, (ry * 0.44 + 0.026) * swell)
            dv_mid = dv_in + psgn * petal_w * 0.52
            hp, pn = hull_pt(du, dv_mid)
            ht = max(0.006, (lens_h * 0.82 + 0.022) * (0.14 + 0.86 * swell))
            sink = 0.036
            p_in = hp - v * (psgn * petal_w * 0.50)
            p_out = hp + v * (psgn * petal_w * 0.55)
            p_crest = hp + pn * ht
            st.append([
                tuple(p_in - pn * sink),
                tuple(p_in + pn * (ht * 0.62)),
                tuple(p_crest),
                tuple(p_out + pn * (ht * 0.46)),
                tuple(p_out - pn * sink),
            ])
            silver_outer.append(p_out + pn * (ht * 0.36))
            silver_nrm.append(pn)
        pearl_parts.append(_loft(st))
        r_s = [0.014 * (0.78 + 0.30 * sin(pi * i / n_steps)) for i in range(n_steps + 1)]
        silver_parts.append(
            _silver_cord(silver_outer, silver_nrm, r_s, sides=8, flute_amp=0.03, twist_rate=6.0, proud_bias=0.30)
        )

    # Inner silver bezel collar embracing the rose-cut amethyst stone girdle.
    segs = 28
    col_rings = []
    r_c = 0.014
    for i in range(segs):
        a = tau * i / segs
        du, dv = rx * 1.03 * cos(a), ry * 1.03 * sin(a)
        p = center + u * du + v * dv + n * (z_seat + lens_h * 0.24)
        r_dir = (u * (cos(a) / max(rx, 1e-4)) + v * (sin(a) / max(ry, 1e-4))).normalized()
        col_rings.append([
            tuple(p + (r_dir * cos(tau * j / 8) + n * sin(tau * j / 8)) * r_c)
            for j in range(8)
        ])
    silver_parts.append(_torus_loft(col_rings))

    gem_center = center + n * (z_seat + lens_h * 0.16)
    gem_parts.append(_rose_cut_lens(gem_center, n, u, rx, ry, lens_h, back_depth=0.055, sides=10))
    return pearl_parts, silver_parts, gem_parts


def _build_focal_lenses(K, pod_surfs, fwd_bridge_surf, yp, guard):
    """Place rose-cut faceted amethyst crystal lenses strictly at bilaterally symmetric focal convergences."""
    by_sec = {
        sec: {'gw_pearl': [], 'gw_silver': [], 'gw_prism_lens': []}
        for sec in ('stern', 'mid', 'bow')
    }

    # 1. Forward prow crown brow jewels (bow compartment, x = +4.65).
    for side in (1, -1):
        surf = pod_surfs[side]
        yc = side * yp
        loc, nrm = surf.pod_hit(4.65, yc, pi * 0.5, squash=_pod_squash(4.65))
        if loc is not None:
            n_use = (nrm * 0.65 + Vector((0.22, 0.0, 0.97)).normalized() * 0.35).normalized()
            pp, sp, gp = _build_petal_lens(
                surf, loc, n_use, (1.0, 0.0, 0.0), rx=0.148, ry=0.094, lens_h=0.062,
                tail_len=0.38, lead_len=0.46
            )
            by_sec['bow']['gw_pearl'].extend(pp)
            by_sec['bow']['gw_silver'].extend(sp)
            by_sec['bow']['gw_prism_lens'].extend(gp)
            # Keep exact tight keepout around rose-cut crystal stone (rx=0.148, ry=0.094) so frames kiss the calyx!
            guard.add_lens_keepout(loc, 0.19)

    # 2. Twin stern drive-collar crown jewels (stern compartment, x = -5.38, bilaterally symmetric & clear of E1/E2!).
    for side in (1, -1):
        surf = pod_surfs[side]
        yc = side * yp
        loc, nrm = surf.pod_hit(-5.38, yc, pi * 0.5, squash=_pod_squash(-5.38))
        if loc is not None:
            # Keep normal bilaterally symmetric across y=0 so port & stbd stern jewels sit at exact mirror y!
            n_sym = Vector((nrm.x, 0.0, abs(nrm.z))).normalized()
            n_use = (n_sym * 0.65 + Vector((-0.18, 0.0, 0.98)).normalized() * 0.35).normalized()
            pp, sp, gp = _build_petal_lens(
                surf, loc, n_use, (-1.0, 0.0, 0.0), rx=0.135, ry=0.090, lens_h=0.058,
                tail_len=0.30, lead_len=0.26
            )
            by_sec['stern']['gw_pearl'].extend(pp)
            by_sec['stern']['gw_silver'].extend(sp)
            by_sec['stern']['gw_prism_lens'].extend(gp)
            guard.add_lens_keepout(loc, 0.18)

    # 3. Forward bridge shoulder alignment jewels flanking O1_crown (strictly clear of O1 turning radius!).
    for side in (1, -1):
        y_b = side * 0.90
        loc, nrm = fwd_bridge_surf.ray((2.15, y_b, 2.2), (-0.25, 0.0, -0.97), reach=2.8)
        if loc is not None:
            n_use = (nrm * 0.65 + Vector((0.30, 0.0, 0.95)).normalized() * 0.35).normalized()
            pp, sp, gp = _build_petal_lens(
                fwd_bridge_surf, loc, n_use, (0.0, side, 0.0), rx=0.108, ry=0.074, lens_h=0.048,
                tail_len=0.25, lead_len=0.27
            )
            by_sec['mid']['gw_pearl'].extend(pp)
            by_sec['mid']['gw_silver'].extend(sp)
            by_sec['mid']['gw_prism_lens'].extend(gp)
            guard.add_lens_keepout(loc, 0.15)

    for sec in ('stern', 'mid', 'bow'):
        _make_trim_obj(K, f'gw_lenses_{sec}_pearl', *_join(by_sec[sec]['gw_pearl']),
                       'gw_pearl', smooth=True, tag='lenses')
        _make_trim_obj(K, f'gw_lenses_{sec}_silver', *_join(by_sec[sec]['gw_silver']),
                       'gw_silver', smooth=True, tag='lenses')
        if by_sec[sec]['gw_prism_lens']:
            _make_trim_obj(K, f'gw_lenses_{sec}_prism', *_join(by_sec[sec]['gw_prism_lens']),
                           'gw_prism_lens', smooth=False, tag='lenses')


# ---------------------------------------------- 4. Soaring swept blown-pearl & silver cathedral observatory arch
def _build_bridge_observatory_arch(K, aft_bridge_surf, fwd_bridge_surf, bridges):
    """Soaring swept blown-pearl & burnished-silver cathedral observatory arch crowning the aft bridge
    over a hero faceted royal-amethyst rose-cut prism (gw_prism_lens) with subtle seafoam stored-light accents,
    plus sleek silver edge filigree flowing down both bridge spans into the pods.
    """
    x_aft = bridges[0]
    c_hit, _ = aft_bridge_surf.ray((x_aft, 0.0, 2.5), (0.0, 0.0, -1.0), reach=3.0)
    if c_hit is None:
        raise ValueError('identity: could not locate aft bridge crown for observatory arch')
    cx, cz = c_hit.x, c_hit.z

    def aft_bridge_pt(y):
        u = min(1.0, abs(y) / 1.40)
        x_guess = x_aft - 0.45 * (u ** 1.35)
        loc, nrm = aft_bridge_surf.ray((x_guess, y, 2.2), (0.0, 0.0, -1.0), reach=2.8)
        if loc is not None:
            return loc, nrm
        return Vector((x_guess, y, cz - 0.22 * u * u)), Vector((0.0, 0.0, 1.0))

    pearl_parts, silver_parts, gem_parts, light_parts = [], [], [], []

    # 1. Flowing blown-pearl saddle canopy base hugging the aft bridge crown seamlessly.
    saddle_st = []
    n_sad = 36
    for i in range(n_sad + 1):
        s = -1.0 + 2.0 * i / n_sad
        yy = s * 1.24
        bp, _ = aft_bridge_pt(yy)
        env = max(0.0, 1.0 - s * s) ** 0.72
        hw_x = 0.032 + 0.172 * env
        h_z = 0.010 + 0.060 * env
        sink = 0.048
        saddle_st.append([
            (bp.x - hw_x,        yy, bp.z - sink),
            (bp.x - hw_x * 0.74, yy, bp.z + h_z * 0.62),
            (bp.x,               yy, bp.z + h_z),
            (bp.x + hw_x * 0.74, yy, bp.z + h_z * 0.62),
            (bp.x + hw_x,        yy, bp.z - sink),
        ])
    pearl_parts.append(_loft(saddle_st))

    # 2. Soaring twin blown-pearl cathedral canopy ribs arching gracefully over the aft bridge crown.
    arch_height = 0.40
    arch_span = 1.08
    for x_bow_sgn in (-1.0, 1.0):
        arch_st = []
        up_edge, lo_edge, e_nrm = [], [], []
        n_a = 56
        for i in range(n_a + 1):
            t = i / n_a
            s = -1.0 + 2.0 * t
            yy = s * arch_span
            bp, _ = aft_bridge_pt(yy)
            arch_u = 1.0 - abs(s)
            rise = arch_height * (sin(0.5 * pi * arch_u) ** 1.18)
            flare_x = x_bow_sgn * 0.112 * (sin(pi * t) ** 1.05) * (1.0 - 0.64 * (arch_u ** 2.0))
            p_c = Vector((bp.x + flare_x, yy, bp.z - 0.032 + rise))
            wx = 0.032 + 0.014 * (1.0 - sin(pi * t))
            hz = 0.034 + 0.012 * (arch_u ** 1.3)
            arch_st.append([
                (p_c.x - wx,        p_c.y, p_c.z),
                (p_c.x - wx * 0.45, p_c.y, p_c.z + hz * 0.78),
                (p_c.x,             p_c.y, p_c.z + hz),
                (p_c.x + wx * 0.45, p_c.y, p_c.z + hz * 0.78),
                (p_c.x + wx,        p_c.y, p_c.z),
                (p_c.x + wx * 0.48, p_c.y, p_c.z - hz * 0.72),
                (p_c.x - wx * 0.48, p_c.y, p_c.z - hz * 0.72),
            ])
            up_edge.append(Vector((p_c.x, p_c.y, p_c.z + hz * 0.94)))
            lo_edge.append(Vector((p_c.x, p_c.y, p_c.z - hz * 0.70)))
            e_nrm.append(Vector((x_bow_sgn * 0.25, 0.0, 0.97)).normalized())
        pearl_parts.append(_loft(arch_st))

        r_up = [0.0135 * (0.85 + 0.22 * sin(pi * i / n_a)) for i in range(n_a + 1)]
        r_lo = [0.0105 * (0.85 + 0.22 * sin(pi * i / n_a)) for i in range(n_a + 1)]
        silver_parts.append(_silver_cord(up_edge, e_nrm, r_up, sides=8, flute_amp=0.02, twist_rate=4.0, proud_bias=0.28))
        silver_parts.append(_silver_cord(lo_edge, [Vector((0.0, 0.0, -1.0))] * (n_a + 1), r_lo,
                                         sides=8, flute_amp=0.02, twist_rate=4.0, proud_bias=0.22))

    # 3. Delicate curved silver cathedral-tracery ribs linking the soaring vault into the bridge saddle.
    for sy in (-1.0, 1.0):
        for frac_y in (0.38, 0.66):
            yy_bot = sy * arch_span * frac_y
            yy_top = sy * arch_span * (frac_y - 0.14)
            bp_b, _ = aft_bridge_pt(yy_bot)
            bp_t, _ = aft_bridge_pt(yy_top)
            u_top = 1.0 - abs(yy_top / arch_span)
            z_top = bp_t.z - 0.032 + arch_height * (sin(0.5 * pi * u_top) ** 1.18)
            for x_sgn in (-1.0, 1.0):
                t_top = 0.5 + 0.5 * (yy_top / arch_span)
                fl_t = x_sgn * 0.112 * (sin(pi * t_top) ** 1.05) * (1.0 - 0.64 * (u_top ** 2.0))
                p0 = Vector((bp_b.x + x_sgn * 0.075, yy_bot, bp_b.z - 0.015))
                p2 = Vector((bp_t.x + fl_t, yy_top, z_top))
                p1 = p0.lerp(p2, 0.50) + Vector((x_sgn * 0.030, -sy * 0.055, 0.032))
                pts = [p0 * ((1 - q) ** 2) + p1 * (2 * (1 - q) * q) + p2 * (q ** 2) for q in [j / 12.0 for j in range(13)]]
                nrms = [Vector((x_sgn * 0.35, sy * 0.25, 0.90)).normalized()] * len(pts)
                silver_parts.append(_silver_cord(pts, nrms, [0.011] * len(pts), sides=8, flute_amp=0.02,
                                                 twist_rate=4.0, proud_bias=0.0, taper_ends=False))

    # 4. Graceful sculpted silver lancet finial crowning the pointed zenith of the observatory arch.
    z_zen = cz - 0.032 + arch_height
    silver_parts.append(_loft([
        [(cx + 0.048 * cos(i * tau / 10), 0.028 * sin(i * tau / 10), z_zen - 0.030) for i in range(10)],
        [(cx + 0.044 * cos(i * tau / 10), 0.032 * sin(i * tau / 10), z_zen + 0.018) for i in range(10)],
        [(cx + 0.018 * cos(i * tau / 10), 0.016 * sin(i * tau / 10), z_zen + 0.068) for i in range(10)],
        [(cx + 0.003 * cos(i * tau / 10), 0.003 * sin(i * tau / 10), z_zen + 0.112) for i in range(10)],
    ]))

    # 5. Hero faceted royal-amethyst rose-cut crystal prism centerpiece cradled in 6 blown-pearl lotus petals.
    z_seat = cz + 0.034
    rx_g, ry_g, h_g = 0.145, 0.195, 0.148
    for k in range(6):
        a = k * tau / 6.0
        ux, uy = cos(a), sin(a)
        vx, vy = -uy, ux
        rad0 = rx_g * abs(ux) + ry_g * abs(uy)
        p_st = []
        s_pts, s_nrms = [], []
        for rf, wf, dz in (
            (0.62, 0.046, -0.024),
            (0.86, 0.064,  0.022),
            (1.04, 0.066,  0.064),
            (1.18, 0.046,  0.098),
            (1.28, 0.022,  0.088),
            (1.34, 0.007,  0.064),
        ):
            rr = rad0 * rf
            px, py = cx + rr * ux, rr * uy
            zb = z_seat - 0.034 if rf < 1.0 else (z_seat + dz - 0.026)
            zt = z_seat + dz
            p_st.append([
                (px - wf * vx,        py - wf * vy,        zb),
                (px - wf * 0.65 * vx, py - wf * 0.65 * vy, 0.72 * zt + 0.28 * zb),
                (px,                  py,                  zt),
                (px + wf * 0.65 * vx, py + wf * 0.65 * vy, 0.72 * zt + 0.28 * zb),
                (px + wf * vx,        py + wf * vy,        zb),
            ])
            s_pts.append(Vector((px, py, zt + 0.004)))
            s_nrms.append(Vector((ux * 0.45, uy * 0.45, 0.80)).normalized())
        pearl_parts.append(_loft(p_st))
        silver_parts.append(_silver_cord(s_pts, s_nrms, [0.0095] * len(s_pts), sides=8, flute_amp=0.02,
                                         twist_rate=4.0, proud_bias=0.28))

    gem_parts.append(_rose_cut_lens((cx, 0.0, z_seat + 0.026), (0.0, 0.0, 1.0), (1.0, 0.0, 0.0),
                                    rx_g, ry_g, h_g, back_depth=0.055, sides=12))
    for k in range(6):
        a = (k + 0.5) * tau / 6.0
        ux, uy = cos(a), sin(a)
        gx, gy = cx + rx_g * 0.96 * ux, ry_g * 0.96 * uy
        n_gem = Vector((ux * 0.52, uy * 0.52, 0.85)).normalized()
        light_parts.append(_rose_cut_lens((gx, gy, z_seat + 0.028), n_gem, (-uy, ux, 0.0),
                                          0.026, 0.022, 0.040, back_depth=0.048, sides=8))
    light_parts.append(_rose_cut_lens((cx, 0.0, z_zen - 0.016), (0.0, 0.0, -1.0), (1.0, 0.0, 0.0),
                                      0.024, 0.030, 0.048, back_depth=0.044, sides=8))

    # 6. Sleek continuous silver edge filigree rails sweeping along both forward & aft bridge shoulders.
    for b_surf, x_b, y_min in ((fwd_bridge_surf, bridges[1], 0.58), (aft_bridge_surf, bridges[0], 0.95)):
        for sy in (-1.0, 1.0):
            for edge_x in (-0.115, 0.115):
                pts_b, nrms_b = [], []
                for j in range(13):
                    yy = sy * (y_min + (1.30 - y_min) * j / 12.0)
                    u = abs(yy) / 1.40
                    xg = x_b - 0.45 * (u ** 1.35) + edge_x
                    loc, nrm = b_surf.ray((xg, yy, 2.2), (0.0, 0.0, -1.0), reach=2.8)
                    if loc is not None:
                        pts_b.append(loc)
                        nrms_b.append(nrm if nrm.z > 0.0 else Vector((0.0, 0.0, 1.0)))
                if len(pts_b) >= 5:
                    pts_b = _smooth_pts(pts_b, passes=3)
                    silver_parts.append(_silver_cord(pts_b, nrms_b, [0.015] * len(pts_b),
                                                     sides=8, flute_amp=0.02, twist_rate=4.0, proud_bias=0.30))

    _make_trim_obj(K, 'gw_arch_mid_pearl', *_join(pearl_parts), 'gw_pearl', smooth=True, tag='arch')
    _make_trim_obj(K, 'gw_arch_mid_silver', *_join(silver_parts), 'gw_silver', smooth=True, tag='arch')
    _make_trim_obj(K, 'gw_arch_mid_prism', *_join(gem_parts), 'gw_prism_lens', smooth=False, tag='arch')
    _make_trim_obj(K, 'gw_arch_mid_light', *_join(light_parts), 'gw_light', smooth=False, tag='arch')


# ----------------------------- 5. Cane-aligned flowing tulip-calyx bow lance-throat & stern drive-dome crowns
def _build_tulip_calyx_crown(surf, x_c, yc, side, dir_sweep, *, petal_len=0.62, petal_h=0.028, guard=None):
    """Build 11 cane-aligned longitudinal blown-pearl & silver tulip-calyx petals at a pod taper transition."""
    pearl_parts, silver_parts = [], []
    for k in range(11):
        plen = petal_len * (1.06 if k % 2 == 0 else 0.84)
        n_st = 14
        st = []
        edge_l, edge_r, mid_s, nrm_s = [], [], [], []
        valid = True
        for i in range(n_st + 1):
            u = i / n_st
            xx = x_c + dir_sweep * (plen * (u - 0.14))
            # Strictly stay inside single compartment (never cross B1=-4.35 or B2=+4.05!).
            if (x_c > 0.0 and xx < BREAK_B2 + 0.08) or (x_c < 0.0 and xx > BREAK_B1 - 0.08):
                valid = False
                break
            c_k, _ = _cane_geom(xx, k, side)
            sq = _pod_squash(xx)
            loc, nrm = surf.pod_hit(xx, yc, c_k, squash=sq)
            if loc is None:
                valid = False
                break
            if guard is not None and guard.blocked_for_pod_trim(loc, pad_mount=0.06, pad_bridge=0.06):
                valid = False
                break
            d_rad = Vector((0.0, cos(c_k), sq * sin(c_k))).normalized()
            pn = (nrm * 0.50 + d_rad * 0.50).normalized()
            t_ang = Vector((0.0, -sin(c_k), sq * cos(c_k))).normalized()
            wf = sin(pi * (u ** 0.72)) ** 0.80
            hw = max(0.005, 0.066 * wf)
            ht = max(0.004, petal_h * (0.20 + 0.80 * wf))
            sink = 0.032
            st.append([
                tuple(loc - t_ang * hw - pn * sink),
                tuple(loc - t_ang * (hw * 0.72) + pn * (ht * 0.65)),
                tuple(loc + pn * ht),
                tuple(loc + t_ang * (hw * 0.72) + pn * (ht * 0.65)),
                tuple(loc + t_ang * hw - pn * sink),
            ])
            edge_l.append(loc - t_ang * (hw * 0.86) + pn * (ht * 0.34))
            edge_r.append(loc + t_ang * (hw * 0.86) + pn * (ht * 0.34))
            mid_s.append(loc + pn * (ht * 0.92))
            nrm_s.append(pn)
        if not valid or len(st) < 6:
            continue
        pearl_parts.append(_loft(st))
        r_e = [0.011 * (0.80 + 0.30 * sin(pi * i / (len(edge_l) - 1))) for i in range(len(edge_l))]
        r_m = [0.0125 * (0.70 + 0.40 * sin(pi * i / (len(mid_s) - 1))) for i in range(len(mid_s))]
        silver_parts.append(_silver_cord(edge_l, nrm_s, r_e, sides=6, flute_amp=0.02, twist_rate=4.0, proud_bias=0.32))
        silver_parts.append(_silver_cord(edge_r, nrm_s, r_e, sides=6, flute_amp=0.02, twist_rate=4.0, proud_bias=0.32))
        silver_parts.append(_silver_cord(mid_s, nrm_s, r_m, sides=6, flute_amp=0.02, twist_rate=4.0, proud_bias=0.35))

    return pearl_parts, silver_parts


def _build_bow_stern_cuffs(K, pod_surfs, yp, guard):
    """Build cane-aligned flowing blown-pearl & silver tulip-calyx crowns strictly clear of E1/E2 & L1/L2."""
    specs = (
        ('bow',    5.02, -1.0, 0.62, 0.028),   # bow lance throat: petals sweep aft onto fused canes
        ('stern', -5.42,  1.0, 0.56, 0.028),   # stern drive crown: strictly forward of E1/E2 (-5.63) and aft of B1 (-4.35)
    )
    for sec, xc, dir_sw, plen, h_out in specs:
        p_all, s_all = [], []
        for side in (1, -1):
            pp, sp = _build_tulip_calyx_crown(
                pod_surfs[side], xc, side * yp, side, dir_sw,
                petal_len=plen, petal_h=h_out, guard=guard
            )
            p_all.extend(pp)
            s_all.extend(sp)
        _make_trim_obj(K, f'gw_cuffs_{sec}_pearl', *_join(p_all), 'gw_pearl', smooth=True, tag='cuffs')
        _make_trim_obj(K, f'gw_cuffs_{sec}_silver', *_join(s_all), 'gw_silver', smooth=True, tag='cuffs')


# ---------------------------------------------------------------------------------------------------------- public entry
def apply(K, *, yp=1.72, bridges=(-2.7, 2.2)):
    """Fit the Glasswrights v3 jeweler-grade stained-glass & blown-pearl 3D trim suite."""
    objs = K.coll.objects
    code = K.code
    port_ob = objs.get(f'{code}_port_pane_hull')
    stbd_ob = objs.get(f'{code}_stbd_pane_hull')
    aft_ob = objs.get(f'{code}_bridge_aft')
    fwd_ob = objs.get(f'{code}_bridge_fwd')
    if not all((port_ob, stbd_ob, aft_ob, fwd_ob)):
        raise ValueError(f'{code}: missing blown hull/bridge meshes required for Glasswrights 3D trim')

    pod_objs = {1: port_ob, -1: stbd_ob}
    pod_surfs = {1: _HullSurface([port_ob]), -1: _HullSurface([stbd_ob])}
    aft_surf = _HullSurface([aft_ob])
    fwd_surf = _HullSurface([fwd_ob])
    guard = _ClearanceGuard(K, [aft_ob, fwd_ob], yp)

    # Seat the rose-cut stones first so the other ornaments can clear them.
    _build_focal_lenses(K, pod_surfs, fwd_surf, yp, guard)
    # Each pod turns around its own centre, including the inside of the cleft.
    for side, pod in pod_objs.items():
        apply_ribbons(K, pod, centre_y=side * yp)
    # Sculpted blown-pearl & silver convergence cusp clasps, observatory arch, and cane-aligned tulip crowns.
    _build_cusp_clasps(K, pod_surfs, yp, guard)
    _build_bridge_observatory_arch(K, aft_surf, fwd_surf, bridges)
    _build_bow_stern_cuffs(K, pod_surfs, yp, guard)

    return [o for o in K.coll.objects if o.get('gw_trim')]


def apply_ribbons(K, core, keep_out=None, *, centre_y=0.):
    """Lay continuous lead coordinates on the original, undivided glass.

    Carry phase on corners so the wrap is an integral number of diamonds.
    The two diagonals share one field across ribbons, vents and break lines.
    """
    me = core.data
    pitch = K.length / (19 if K.code in ('ithar_GV2', 'ithar_GW4') else 36)
    turns = {'ithar_GA1': 22, 'ithar_CD5': 21, 'ithar_GV2': 9, 'ithar_GL1': 15, 'ithar_GS1': 16,
             'ithar_GP1': 14, 'ithar_GW4': 22}[K.code]
    def field(name, data, domain='POINT'):
        attr = me.attributes.get(name) or me.attributes.new(name, 'FLOAT', domain)
        attr.data.foreach_set('value', np.asarray(data, dtype=np.float32))

    field('gw_blown', np.ones(len(me.vertices)))
    field('gw_lattice', [float(not keep_out or not keep_out(v.co)) for v in me.vertices])
    field('gw_along_cell', [v.co.x / pitch for v in me.vertices])
    angle = [math.atan2(v.co.z, v.co.y - centre_y) for v in me.vertices]
    phases = np.empty(len(me.loops))
    for face in me.polygons:
        a = angle[face.vertices[0]]
        for i in face.loop_indices:
            delta = math.remainder(angle[me.loops[i].vertex_index] - a, tau)
            phases[i] = (a + delta) * turns / tau
    field('gw_around_cell', phases, 'CORNER')
    K.change('Silver ogives on blown glass', 'Continuous burnished relief follows the skin beneath the pearl rolls.')
