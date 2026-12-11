"""Issue 2916 R2: Glasswrights sculptural 3D optical-instrument trim kit.

Applies four faction-specific watertight 3D trim assemblies onto blown-glass
Glasswright hulls (piloted on I15_11 / ithar_GP1), BVH-fitted directly onto the
real hull and bridge meshes with zero floating pieces and zero break-line crosses:

  1. Raised optical framing ribs & facet casing trim (gw_platinum + gw_silver)
     tracing the real spiralling blown-glass cane ridges and bow lance shoulders
     like jewel-setting bezels, cleanly terminating in tapered diamond spear-caps.
  2. Sculpted conformal recessed optical lens bezels & concentric calibration rings
     (gw_platinum + gw_pearl + gw_prism_dark + gw_silver + gw_optic_glint)
     on hull flanks, pod brows, and forward bridge shoulders.
  3. Geometric 36-segment prism spine collars (wrapping bow lance throat, midships
     waist, stern taper, and bridge roots) plus an iconic multi-layered dorsal
     optical astrolabe / faceted prism crest centerpiece on the aft bridge crown.
  4. Sculpted twin-prong crescent tuning-fork sensor filigree vanes and pointed
     marquise dark-prism refraction louver bays tucked along prow and aft bays.

All materials obey Glasswrights material laws (stack.py): transmission 0.0,
zero wear/grime, strict two-sided PBR split (metal >= 0.65 vs dielectric 0.0),
and restrained refractive cyan-white optical glints well under glow caps.
"""

import math
from math import cos, pi, sin, tau

import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

# Trim material zones covered by tools/blender/kits/ithar/stack.py.
TRIM_ZONES = ('gw_platinum', 'gw_silver', 'gw_pearl', 'gw_prism_dark', 'gw_optic_glint')


# ---------------------------------------------------------------------------------------------------------- mesh builders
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
    """Closed watertight annular ring where profile_rings[i] is a P-point loop around the circumference."""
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


def _prism_gem(center, axis, u_vec, rx, ry, height, back_depth=0.0, sides=8):
    """Closed watertight faceted rose-cut optical prism jewel (flat-shaded facets)."""
    c = Vector(center)
    ax = Vector(axis).normalized()
    u = (Vector(u_vec) - ax * Vector(u_vec).dot(ax)).normalized()
    w = ax.cross(u).normalized()

    def ring(sx, sy, d, phase=0.0):
        return [
            tuple(c + ax * d + u * (rx * sx * cos(phase + tau * i / sides))
                  + w * (ry * sy * sin(phase + tau * i / sides)))
            for i in range(sides)
        ]

    base = ring(0.92, 0.92, -back_depth, 0.0)
    girdle = ring(1.0, 1.0, 0.0, 0.0)
    crown = ring(0.58, 0.58, height * 0.68, pi / sides)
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


def _diamond_cap_sweep(centers, tangents, normals, binormals, half_widths, sinks, heights, cap_len=0.11):
    """Sweep a chamfered faceted hexagonal optical rib with tapered diamond spear-caps at both ends."""
    n = len(centers)
    if n < 2:
        return [], []
    rings = []

    def make_ring(p, nrm, bn, hw, sink, h, scale_w=1.0, scale_h=1.0):
        w = max(0.0022, hw * scale_w)
        ht = max(0.0025, h * scale_h)
        sh = ht * 0.58
        pts = (
            (-w * 1.04, -sink),
            (-w * 0.94, sh * 0.34),
            (-w * 0.38, ht),
            (w * 0.38, ht),
            (w * 0.94, sh * 0.34),
            (w * 1.04, -sink),
        )
        return [tuple(p + bn * bu + nrm * nu) for bu, nu in pts]

    # Tapered diamond spear tip at start (diving flush into the pearl cane ridge).
    p0, t0, n0, b0 = centers[0], tangents[0], normals[0], binormals[0]
    rings.append(make_ring(p0 - t0 * cap_len, n0, b0, half_widths[0], sinks[0] * 1.05, heights[0], 0.14, 0.10))
    rings.append(make_ring(p0 - t0 * (cap_len * 0.42), n0, b0, half_widths[0], sinks[0], heights[0], 0.58, 0.54))

    for i in range(n):
        rings.append(make_ring(centers[i], normals[i], binormals[i], half_widths[i], sinks[i], heights[i]))

    # Tapered diamond spear tip at end.
    p1, t1, n1, b1 = centers[-1], tangents[-1], normals[-1], binormals[-1]
    rings.append(make_ring(p1 + t1 * (cap_len * 0.42), n1, b1, half_widths[-1], sinks[-1], heights[-1], 0.58, 0.54))
    rings.append(make_ring(p1 + t1 * cap_len, n1, b1, half_widths[-1], sinks[-1] * 1.05, heights[-1], 0.14, 0.10))
    return _loft(rings)


def _make_trim_obj(K, name, verts, faces, mat_name, *, smooth=False, emissive=False, tag=''):
    """Create a strictly closed manifold hull-trim object with outward normals and valid Glasswright attributes."""
    if not verts or not faces:
        return None
    ob = K._obj(name, verts, faces, mat_name, smooth=smooth, grp='hull', role='hull', recalc_normals=False)
    me = ob.data
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(me)
    bm.free()
    for poly in me.polygons:
        poly.use_smooth = smooth
    if mat_name == 'gw_pearl':
        n = len(me.vertices)
        for aname, _ in (('gw_across', 0.0), ('gw_along', 0.5), ('gw_smooth', 1.0), ('gw_blown', 1.0)):
            if me.attributes.get(aname) is None:
                me.attributes.new(aname, 'FLOAT', 'POINT')
        for aname, val in (('gw_across', 0.0), ('gw_along', 0.5), ('gw_smooth', 1.0), ('gw_blown', 1.0)):
            me.attributes[aname].data.foreach_set('value', np.full(n, val, np.float32))
    if emissive or mat_name == 'gw_optic_glint':
        ob['emissive_zone'] = mat_name
    ob['gw_trim'] = 1
    if tag:
        ob['gw_trim_part'] = tag
    me.update()
    return ob


# ---------------------------------------------------------------------------------------------------------- BVH surface query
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
        """Cast radially inward toward the pod centerline (x, yc, 0) along section angle `angle`."""
        d_out = Vector((0.0, cos(angle), squash * sin(angle))).normalized()
        origin = Vector((x, yc, 0.0)) + d_out * reach
        loc, nrm, _, _ = self.bvh.ray_cast(origin, -d_out, reach * 1.4)
        if loc is None:
            return None, None
        n = nrm.normalized()
        if n.dot(d_out) < 0.0:
            n = -n
        return loc, n

    def pod_envelope(self, x, yc, angle, half_ang=0.055, half_x=0.045, squash=1.0):
        """Return (outer_point, radial_out, max_r, min_r, avg_normal) across a local patch on the blown pod."""
        d_out = Vector((0.0, cos(angle), squash * sin(angle))).normalized()
        axis_p = Vector((x, yc, 0.0))
        rs = []
        ns = []
        for dx in (-half_x, 0.0, half_x):
            for da in (-half_ang, 0.0, half_ang):
                loc, nrm = self.pod_hit(x + dx, yc, angle + da, squash=squash)
                if loc is not None:
                    rs.append((loc - axis_p).dot(d_out))
                    ns.append(nrm)
        if not rs:
            return None
        r_max = max(rs)
        r_min = min(rs)
        n_avg = sum(ns, Vector((0.0, 0.0, 0.0)))
        n_avg = n_avg.normalized() if n_avg.length > 1e-6 else d_out
        if n_avg.dot(d_out) < 0.0:
            n_avg = -n_avg
        return axis_p + d_out * r_max, d_out, r_max, r_min, n_avg

    def ray(self, origin, direction, reach=4.0):
        loc, nrm, _, _ = self.bvh.ray_cast(Vector(origin), Vector(direction).normalized(), reach)
        if loc is None:
            return None, None
        return loc, nrm.normalized()


def _orthonormal_frame(normal, hint_x=(1.0, 0.0, 0.0)):
    n = Vector(normal).normalized()
    hx = Vector(hint_x)
    u = hx - n * hx.dot(n)
    if u.length < 1e-5:
        hx = Vector((0.0, 1.0, 0.0))
        u = hx - n * hx.dot(n)
    u.normalize()
    v = n.cross(u).normalized()
    return u, v, n


def _smooth_series(vals, passes=3):
    out = list(vals)
    m = len(out)
    if m < 3:
        return out
    for _ in range(passes):
        nxt = [out[0]]
        for i in range(1, m - 1):
            nxt.append(0.25 * out[i - 1] + 0.50 * out[i] + 0.25 * out[i + 1])
        nxt.append(out[-1])
        out = nxt
    return out


def _ease_scalar(t):
    t = max(0.0, min(1.0, t))
    return t * t * (3.0 - 2.0 * t)


def _cane_centre_angle(x, k, side, *, n_canes=11, twist=0.17, xs=-6.55, xb=6.15):
    """Exact centerline section angle of blown pearl cane `k` at station `x` (matches ithar_GP1.py)."""
    step = tau / n_canes
    start = 0.15 if side > 0 else 0.4
    seed = 1.3 if side > 0 else 4.1
    calm = max(_ease_scalar((x - (xb - 2.4)) / 2.0), 0.7 * _ease_scalar(((xs + 1.6) - x) / 1.4))
    base = start + side * twist * x
    kw = k % n_canes
    sgn = 1.0 if kw % 2 == 0 else -1.0
    ph = float(kw)
    return base + kw * step + (1.0 - calm) * 0.20 * sgn * sin(0.85 * x + 1.7 * ph + seed)


def _pod_squash(x, *, xb=6.15):
    return 0.86 + 0.14 * _ease_scalar((x - (xb - 1.7)) / 1.2)


# -------------------------------------------------------------------------------------- 1. Optical framing ribs & casings
def _build_framing_ribs(K, pod_surfs, yp, keepout_zones):
    """Sculpted brushed-platinum jewel-setting framing ribs tracing the ACTUAL spiralling blown pearl cane ridges.

    Each rib hugs a raised blown pearl cane crest cleanly (never cutting diagonally across recessed stained-glass
    coves), parting with tapered diamond spear-caps around collars, break lines, bridge roots, bezels, and bays.
    """
    plat_by_sec = {'stern': [], 'mid': [], 'bow': []}
    silver_by_sec = {'stern': [], 'mid': [], 'bow': []}

    # Compartment x-spans (strictly clear of B1=-4.35, B2=+4.05, collars at -4.74/-0.42/+4.42, and stern/bow tips).
    sec_windows = (
        ('stern', -5.75, -5.00),
        ('mid',   -4.12, -0.72),
        ('mid',   -0.12,  3.82),
        ('bow',    4.72,  5.45),
    )

    def blocked(x, pt, side):
        # Keep clear of both bridge roots where bridges pull out of the inner-dorsal pod canes.
        if -3.35 <= x <= -2.25 and pt.z > 0.35 and (pt.y * side) < yp + 0.18:
            return True
        if 1.55 <= x <= 2.65 and pt.z > 0.35 and (pt.y * side) < yp + 0.18:
            return True
        for kp, kr in keepout_zones:
            if (pt - kp).length < kr:
                return True
        return False

    # Trace 7 evenly balanced canes per pod so dorsal crown, upper flank, and cleft shoulders all wear
    # crisp brushed-platinum jewel-setting ribs flowing along the actual blown Murano canes!
    for side in (1, -1):
        surf = pod_surfs[side]
        yc = side * yp
        for k in (0, 1, 3, 5, 6, 8, 10):
            for sec, xa, xb in sec_windows:
                if sec == 'bow' and k not in (0, 3, 6, 8):
                    continue
                n_samp = max(14, int(round((xb - xa) / 0.11)))
                xs_all = [xa + (xb - xa) * i / n_samp for i in range(n_samp + 1)]
                # Split into uninterrupted valid runs clear of bezels, louvers, tuning forks, and bridge roots.
                runs = []
                cur = []
                for x in xs_all:
                    ang = _cane_centre_angle(x, k, side)
                    sq = _pod_squash(x)
                    loc, nrm = surf.pod_hit(x, yc, ang, squash=sq)
                    if loc is None or blocked(x, loc, side):
                        if len(cur) >= 5:
                            runs.append(cur)
                        cur = []
                    else:
                        cur.append((x, ang, sq, loc, nrm))
                if len(cur) >= 5:
                    runs.append(cur)

                for run in runs:
                    # Trim one sample off each end so diamond spear-caps never graze a collar or bezel keepout.
                    if len(run) >= 7:
                        run = run[1:-1]
                    run_len = (run[-1][3] - run[0][3]).length
                    if run_len < 0.42:
                        continue
                    pts_raw = [r[3] for r in run]
                    # Smoothly filter 3D centerline along the cane ridge to remove surface-nets micro-jitter.
                    px = _smooth_series([p.x for p in pts_raw], passes=2)
                    py = _smooth_series([p.y for p in pts_raw], passes=2)
                    pz = _smooth_series([p.z for p in pts_raw], passes=2)
                    centers = [Vector((a, b, c)) for a, b, c in zip(px, py, pz)]
                    m = len(centers)

                    tangents, normals, binormals = [], [], []
                    for i in range(m):
                        i0, i1 = max(0, i - 1), min(m - 1, i + 1)
                        t = (centers[i1] - centers[i0]).normalized()
                        ang = run[i][1]
                        sq = run[i][2]
                        d_rad = Vector((0.0, cos(ang), sq * sin(ang))).normalized()
                        n_raw = (run[i][4] * 0.55 + d_rad * 0.45).normalized()
                        n = (n_raw - t * n_raw.dot(t)).normalized()
                        b = t.cross(n).normalized()
                        tangents.append(t)
                        normals.append(n)
                        binormals.append(b)

                    # Sleek, jewel-precise platinum bezel rib seated neatly into solid raised pearl (zero tall cove skirt!).
                    is_bow = (sec == 'bow')
                    hw0 = 0.028 if is_bow else 0.038
                    h0 = 0.032 if is_bow else 0.044
                    hws = [hw0 * (0.84 + 0.24 * sin(pi * i / (m - 1))) for i in range(m)]
                    hts = [h0 * (0.86 + 0.22 * sin(pi * i / (m - 1))) for i in range(m)]
                    sinks = [0.034] * m
                    cap = min(0.11, run_len * 0.22)

                    plat_by_sec[sec].append(_diamond_cap_sweep(
                        centers, tangents, normals, binormals, hws, sinks, hts, cap_len=cap
                    ))
                    # Hairline bright-silver crest inlay tracing the spine of each spiral framing rib!
                    crest_c = [p + n * (ht * 0.74) for p, n, ht in zip(centers, normals, hts)]
                    silver_by_sec[sec].append(_diamond_cap_sweep(
                        crest_c, tangents, normals, binormals,
                        [w * 0.28 for w in hws], [ht * 0.38 for ht in hts], [ht * 0.42 for ht in hts],
                        cap_len=cap * 0.72,
                    ))

        # Dedicated bow lance-shoulder alignment framing ribs (dorsal + outer flank on [4.72..5.40]).
        for a_bow in (pi * 0.5, 0.0 if side > 0 else pi):
            steps = 12
            xs = [4.74 + (5.38 - 4.74) * i / steps for i in range(steps + 1)]
            pts, nrms = [], []
            for x in xs:
                sq = _pod_squash(x)
                loc, nrm = surf.pod_hit(x, yc, a_bow, squash=sq)
                if loc is not None:
                    pts.append(loc)
                    nrms.append(nrm)
            if len(pts) == len(xs):
                m = len(pts)
                tangents, normals, binormals = [], [], []
                for i in range(m):
                    i0, i1 = max(0, i - 1), min(m - 1, i + 1)
                    t = (pts[i1] - pts[i0]).normalized()
                    n = (nrms[i] - t * nrms[i].dot(t)).normalized()
                    b = t.cross(n).normalized()
                    tangents.append(t); normals.append(n); binormals.append(b)
                hws = [0.025 * (1.0 - 0.30 * i / (m - 1)) for i in range(m)]
                hts = [0.030 * (1.0 - 0.25 * i / (m - 1)) for i in range(m)]
                plat_by_sec['bow'].append(_diamond_cap_sweep(pts, tangents, normals, binormals, hws, [0.028] * m, hts, cap_len=0.10))
                crest_c = [p + n * (ht * 0.74) for p, n, ht in zip(pts, normals, hts)]
                silver_by_sec['bow'].append(_diamond_cap_sweep(
                    crest_c, tangents, normals, binormals,
                    [w * 0.28 for w in hws], [ht * 0.38 for ht in hts], [ht * 0.42 for ht in hts], cap_len=0.075
                ))

    for sec in ('stern', 'mid', 'bow'):
        _make_trim_obj(K, f'gw_trim_ribs_{sec}_platinum', *_join(plat_by_sec[sec]), 'gw_platinum', smooth=False, tag='ribs')
        _make_trim_obj(K, f'gw_trim_ribs_{sec}_silver', *_join(silver_by_sec[sec]), 'gw_silver', smooth=False, tag='ribs')


# -------------------------------------------------------------------------------------- 2. Sculpted recessed lens bezels
def _build_single_lens_bezel(surf, center_pt, n_out, hint_u, rx, ry, depth, *, oval=False):
    """Build one conformal, deeply recessed multi-stepped optical lens bezel assembly.

    Base housing skirt conforms vertex-by-vertex to the curved blown hull while the recessed dark-prism
    aperture, concentric silver calibration rings, and soft refractive cyan-aqua optical iris sit cleanly inside.
    """
    u, v, n = _orthonormal_frame(n_out, hint_u)
    segs = 40 if oval else 32

    # Sample local hull depth at every perimeter direction for seamless curved-hull base seating!
    def hull_d(du, dv):
        q = center_pt + u * du + v * dv
        hit, _ = surf.ray(q + n * 1.4, -n, reach=2.8)
        return (hit - center_pt).dot(n) if hit is not None else -0.02

    # Find highest cane inside the inner lens aperture so the recessed lens never clips underlying glass.
    ap_ds = [hull_d(0.0, 0.0)]
    for f in (0.45, 0.88):
        for i in range(16):
            a = tau * i / 16
            ap_ds.append(hull_d(rx * f * cos(a), ry * f * sin(a)))
    z0 = max(ap_ds) + 0.008

    # Conformal per-angle sink depth around the outer perimeter (smoothed around the loop).
    raw_sink = [hull_d(rx * 1.28 * cos(tau * i / segs), ry * 1.28 * sin(tau * i / segs)) - 0.036 for i in range(segs)]
    sink_ring = [min(raw_sink[(i - 1) % segs], raw_sink[i], raw_sink[(i + 1) % segs]) for i in range(segs)]

    def pt(du, dv, dz):
        return tuple(center_pt + u * du + v * dv + n * dz)

    def ring_ell(sx, sy, dz, count=segs, phase=0.0):
        return [pt(rx * sx * cos(phase + tau * i / count), ry * sy * sin(phase + tau * i / count), dz)
                for i in range(count)]

    out = {z: [] for z in TRIM_ZONES}

    # 1. Conformal brushed-platinum stepped jewel-setting housing collar (40 smooth/crisp precision segments).
    outer_rings = []
    for i in range(segs):
        a = tau * i / segs
        ca, sa = cos(a), sin(a)
        sk = min(sink_ring[i], z0 - 0.025)
        prof = (
            (1.30, sk),
            (1.29, z0 + depth * 0.24),
            (1.22, z0 + depth * 0.62),
            (1.11, z0 + depth * 0.98),
            (1.02, z0 + depth * 1.06),
            (0.95, z0 + depth * 0.92),
            (0.92, z0 + depth * 0.14),
            (1.06, sk),
        )
        outer_rings.append([pt(rx * sc * ca, ry * sc * sa, dz) for sc, dz in prof])
    out['gw_platinum'].append(_torus_loft(outer_rings))

    # 4 sleek tapered lancet jewel-setting clasp prongs embracing the cardinal points of the bezel!
    claws = ((0.0, 1.54 if oval else 1.42, 0.115), (pi, 1.54 if oval else 1.42, 0.115),
             (pi * 0.5, 1.38, 0.110), (-pi * 0.5, 1.38, 0.110))
    for a_c, rad_far, hw_frac in claws:
        ca, sa = cos(a_c), sin(a_c)
        dv_dir = Vector((-rx * sa, ry * ca, 0.0)).normalized()
        hw = min(rx, ry) * hw_frac
        claw_st = []
        for rf, wf, z_hi in (
            (0.96, 0.62, z0 + depth * 1.15),
            (1.12, 0.95, z0 + depth * 1.18),
            (1.28, 0.68, z0 + depth * 0.72),
            (rad_far, 0.18, z0 + depth * 0.18),
        ):
            bu, bv = rx * rf * ca, ry * rf * sa
            sk = min(hull_d(bu, bv) - 0.032, z0 - 0.015) if rf >= 1.10 else (z0 + depth * 0.28)
            w_ = hw * wf
            claw_st.append([
                pt(bu - dv_dir.x * w_,        bv - dv_dir.y * w_,        sk),
                pt(bu - dv_dir.x * w_ * 0.68, bv - dv_dir.y * w_ * 0.68, z_hi * 0.82 + sk * 0.18),
                pt(bu,                        bv,                        z_hi),
                pt(bu + dv_dir.x * w_ * 0.68, bv + dv_dir.y * w_ * 0.68, z_hi * 0.82 + sk * 0.18),
                pt(bu + dv_dir.x * w_,        bv + dv_dir.y * w_,        sk),
            ])
        out['gw_platinum'].append(_loft(claw_st))

    # 2. Inner combed pearl-ceramic bezel sleeve lining the optical recess throat.
    pearl_rings = []
    pearl_prof = (
        (0.96, z0 + depth * 0.12),
        (0.96, z0 + depth * 0.82),
        (0.89, z0 + depth * 0.88),
        (0.84, z0 + depth * 0.72),
        (0.84, z0 + depth * 0.10),
    )
    for i in range(segs):
        a = tau * i / segs
        ca, sa = cos(a), sin(a)
        pearl_rings.append([pt(rx * sc * ca, ry * sc * sa, dz) for sc, dz in pearl_prof])
    out['gw_pearl'].append(_torus_loft(pearl_rings))

    # 3. Deep recessed dark-prism optical well + convex faceted dark-prism objective lens!
    out['gw_prism_dark'].append(_loft([
        ring_ell(0.90, 0.90, z0 + depth * 0.02),
        ring_ell(0.87, 0.87, z0 + depth * 0.30),
        ring_ell(0.66, 0.66, z0 + depth * 0.44),
        ring_ell(0.32, 0.32, z0 + depth * 0.54),
        ring_ell(0.08, 0.08, z0 + depth * 0.57),
    ]))

    # 4. Two delicate concentric bright-silver vernier calibration rings + 8 micro-graduations inside the recess.
    for r_out, r_in, z_bot, z_top in (
        (0.85, 0.79, z0 + depth * 0.30, z0 + depth * 0.76),   # outer vernier calibration ring
        (0.58, 0.53, z0 + depth * 0.36, z0 + depth * 0.66),   # inner optical iris ring
    ):
        s_prof = (
            (r_out, z_bot),
            (r_out, z_top * 0.90 + z_bot * 0.10),
            (0.5 * (r_out + r_in), z_top),
            (r_in, z_top * 0.90 + z_bot * 0.10),
            (r_in, z_bot),
        )
        s_rings = []
        for i in range(segs):
            a = tau * i / segs
            ca, sa = cos(a), sin(a)
            s_rings.append([pt(rx * sc * ca, ry * sc * sa, dz) for sc, dz in s_prof])
        out['gw_silver'].append(_torus_loft(s_rings))

    # 4 crisp radial reticle hairlines + 4 outer bezel index ticks!
    for k in range(4):
        a = (k + 0.5) * pi * 0.5
        ca, sa = cos(a), sin(a)
        tx, ty = -sa, ca
        tw = min(rx, ry) * 0.026
        tick_st = []
        for rf in (0.55, 0.82):
            bu, bv = rx * rf * ca, ry * rf * sa
            tick_st.append([
                pt(bu - tx * tw, bv - ty * tw, z0 + depth * 0.34),
                pt(bu - tx * tw * 0.5, bv - ty * tw * 0.5, z0 + depth * 0.68),
                pt(bu + tx * tw * 0.5, bv + ty * tw * 0.5, z0 + depth * 0.68),
                pt(bu + tx * tw, bv + ty * tw, z0 + depth * 0.34),
            ])
        out['gw_silver'].append(_loft(tick_st))

    # 5. Ethereal recessed refractive cyan-aqua concentric optical glint ring + tiny faceted inner core prism!
    # Leaves dark-prism glass visible both outside AND inside the cyan aperture ring (true telescope lens depth!).
    g_prof = (
        (0.39, z0 + depth * 0.38),
        (0.38, z0 + depth * 0.58),
        (0.34, z0 + depth * 0.62),
        (0.30, z0 + depth * 0.58),
        (0.29, z0 + depth * 0.38),
    )
    g_rings = []
    for i in range(24):
        a = tau * i / 24
        ca, sa = cos(a), sin(a)
        g_rings.append([pt(rx * sc * ca, ry * sc * sa, dz) for sc, dz in g_prof])
    out['gw_optic_glint'].append(_torus_loft(g_rings))

    glint_c = center_pt + n * (z0 + depth * 0.52)
    out['gw_optic_glint'].append(_prism_gem(
        glint_c, n, u, rx * 0.11, ry * 0.11, depth * 0.16, back_depth=depth * 0.14, sides=8
    ))
    return out


def _build_lens_bezels(K, pod_surfs, fwd_bridge_surf, yp):
    """Place symmetric conformal recessed optical viewport & sensor lens bezels; return keepout list for ribs."""
    buckets = {z: [] for z in TRIM_ZONES}
    keepouts = []

    # (tag, x, angle_port, rx, ry, depth, oval)
    pod_bezels = (
        ('flank_aft', -1.28, 0.28, 0.32, 0.160, 0.068, True),
        ('flank_fwd',  0.84, 0.28, 0.29, 0.150, 0.066, True),
        ('brow_fwd',   3.18, 0.88, 0.155, 0.155, 0.060, False),
        ('brow_aft',  -3.55, 0.90, 0.145, 0.145, 0.058, False),
    )

    for side in (1, -1):
        surf = pod_surfs[side]
        yc = side * yp
        for _tag, x, a_port, rx, ry, depth, oval in pod_bezels:
            ang = a_port if side > 0 else (pi - a_port)
            env = surf.pod_envelope(x, yc, ang, half_ang=0.06, half_x=0.06)
            if env is None:
                continue
            p_hit, d_out, _, _, n_avg = env
            n_use = (n_avg * 0.65 + d_out * 0.35).normalized()
            res = _build_single_lens_bezel(surf, p_hit, n_use, (1.0, 0.0, 0.0), rx, ry, depth, oval=oval)
            for z, ms in res.items():
                buckets[z].extend(ms)
            keepouts.append((p_hit, max(rx, ry) * 1.62 + 0.06))

    # Compact forward bridge-brow alignment calibration lenses flanking O1's bridge arch.
    for side in (1, -1):
        y_b = side * 0.74
        ray_dir = Vector((-0.65, 0.0, -0.76)).normalized()
        origin = Vector((2.20, y_b, 0.96)) - ray_dir * 1.2
        hit, nrm = fwd_bridge_surf.ray(origin, ray_dir, reach=2.4)
        if hit is not None:
            n_use = (nrm * 0.7 + Vector((0.55, 0.0, 0.83)).normalized() * 0.3).normalized()
            res = _build_single_lens_bezel(
                fwd_bridge_surf, hit, n_use, (0.0, side, 0.0), 0.100, 0.092, 0.042, oval=False
            )
            for z, ms in res.items():
                buckets[z].extend(ms)

    _make_trim_obj(K, 'gw_trim_bezels_platinum', *_join(buckets['gw_platinum']), 'gw_platinum', smooth=False, tag='bezels')
    _make_trim_obj(K, 'gw_trim_bezels_pearl', *_join(buckets['gw_pearl']), 'gw_pearl', smooth=True, tag='bezels')
    _make_trim_obj(K, 'gw_trim_bezels_glass', *_join(buckets['gw_prism_dark']), 'gw_prism_dark', smooth=False, tag='bezels')
    _make_trim_obj(K, 'gw_trim_bezels_silver', *_join(buckets['gw_silver']), 'gw_silver', smooth=False, tag='bezels')
    _make_trim_obj(K, 'gw_trim_bezels_glint', *_join(buckets['gw_optic_glint']), 'gw_optic_glint',
                   smooth=False, emissive=True, tag='bezels')
    return keepouts


# -------------------------------------------------------------------------------------- 3A. Geometric prism spine collars
def _build_pod_collar(surf, x_c, yc, half_len, height, sides=36):
    """Wrap one 360-degree refined 36-segment geometric prism spine collar around a blown pod at station x_c.

    Features smooth-contoured twin beveled platinum flanges, recessed dark-prism glass channel, 12 sculpted
    faceted pearl & silver jewel-clasp bridges, and fine recessed cyan-aqua optical calibration slits.
    """
    angs = [tau * i / sides for i in range(sides)]
    r_max, r_min = [], []
    for a in angs:
        env = surf.pod_envelope(x_c, yc, a, half_ang=0.045, half_x=half_len * 0.9)
        if env is None:
            return None
        r_max.append(env[2])
        r_min.append(env[3])
    # Smooth two passes around circumference so collars wrap seamlessly over curved canes & coves.
    r_max_s = list(r_max)
    for _ in range(2):
        r_max_s = [0.22 * r_max_s[(i - 1) % sides] + 0.56 * r_max_s[i] + 0.22 * r_max_s[(i + 1) % sides]
                   for i in range(sides)]
    r_min_s = [min(r_min[(i - 1) % sides], r_min[i], r_min[(i + 1) % sides]) for i in range(sides)]

    out = {z: [] for z in TRIM_ZONES}

    def p_cyl(i, dx, dr):
        a = angs[i % sides]
        rr = r_max_s[i % sides] + dr
        return (x_c + dx, yc + rr * cos(a), rr * sin(a))

    def p_sink(i, dx):
        a = angs[i % sides]
        rr = max(0.08, r_min_s[i % sides] - 0.032)
        return (x_c + dx, yc + rr * cos(a), rr * sin(a))

    # 1. Twin sculpted stepped brushed-platinum rim flanges (aft & fore borders of the collar).
    for sgn in (-1.0, 1.0):
        x_out = sgn * half_len
        x_mid = sgn * (half_len * 0.62)
        x_in = sgn * (half_len * 0.34)
        flange_rings = []
        for i in range(sides):
            h_f = height * (1.04 if i % 3 == 0 else 0.96)
            flange_rings.append([
                p_sink(i, x_out),
                p_cyl(i, x_out * 0.96, h_f * 0.48),
                p_cyl(i, x_mid,        h_f * 1.02),
                p_cyl(i, x_in,         h_f * 0.84),
                p_sink(i, x_in),
            ])
        out['gw_platinum'].append(_torus_loft(flange_rings))

    # 2. Central recessed dark-prism glass channel wrapping cleanly between the two platinum flanges.
    glass_rings = []
    for i in range(sides):
        h_g = height * 0.46
        glass_rings.append([
            p_sink(i, -half_len * 0.46),
            p_cyl(i,  -half_len * 0.42, h_g),
            p_cyl(i,   0.0,             h_g * 1.14),
            p_cyl(i,   half_len * 0.42, h_g),
            p_sink(i,  half_len * 0.46),
        ])
    out['gw_prism_dark'].append(_torus_loft(glass_rings))

    # 3. 12 sculpted faceted jewel-clasp bridges (4 cardinal bright silver, 8 smooth pearl-ceramic)
    #    plus fine recessed cyan-aqua optical calibration slits tucked cleanly between clasps!
    n_clasps = 12
    step_i = sides // n_clasps
    for k in range(n_clasps):
        i0 = (k * step_i) % sides
        a_mid = angs[i0]
        d_rad = Vector((0.0, cos(a_mid), sin(a_mid)))
        t_cir = Vector((0.0, -sin(a_mid), cos(a_mid)))
        rm = r_max_s[i0]
        rn = r_min_s[i0]
        hw_c = max(0.028, rm * (pi / n_clasps) * 0.42)
        c_base = Vector((x_c, yc, 0.0)) + d_rad * rm
        sink_d = max(0.030, (rm - rn) + 0.024)
        is_cardinal = (k % 3 == 0)

        st = []
        for dx, w_s, h_s in (
            (-half_len * 0.92, 0.36, 0.50),
            (-half_len * 0.48, 0.92, 1.18 if is_cardinal else 0.96),
            (0.0,              1.02, 1.28 if is_cardinal else 1.05),
            (half_len * 0.48,  0.92, 1.18 if is_cardinal else 0.96),
            (half_len * 0.92,  0.36, 0.50),
        ):
            w = hw_c * w_s
            h = height * h_s
            p = c_base + Vector((dx, 0.0, 0.0))
            st.append([
                tuple(p - t_cir * w - d_rad * sink_d),
                tuple(p - t_cir * w * 0.80 + d_rad * (h * 0.62)),
                tuple(p + d_rad * h),
                tuple(p + t_cir * w * 0.80 + d_rad * (h * 0.62)),
                tuple(p + t_cir * w - d_rad * sink_d),
            ])
        out['gw_silver' if is_cardinal else 'gw_pearl'].append(_loft(st))

        # Slender recessed cyan-aqua calibration slit inlaid cleanly inside the dark-prism channel!
        i_gap = (i0 + step_i // 2) % sides
        a_gap = angs[i_gap]
        if sin(a_gap) > -0.35:
            dg = Vector((0.0, cos(a_gap), sin(a_gap)))
            tg = Vector((0.0, -sin(a_gap), cos(a_gap)))
            rg = r_max_s[i_gap]
            slit_hw = max(0.022, rg * (pi / n_clasps) * 0.32)
            slit_hx = half_len * 0.14
            slit_c = Vector((x_c, yc, 0.0)) + dg * (rg + height * 0.44)
            slit_st = []
            for dt, sx in ((-slit_hw, 0.35), (-slit_hw * 0.65, 1.0), (slit_hw * 0.65, 1.0), (slit_hw, 0.35)):
                p = slit_c + tg * dt
                hx = slit_hx * sx
                slit_st.append([
                    tuple(p - Vector((hx, 0.0, 0.0)) - dg * (height * 0.16)),
                    tuple(p - Vector((hx * 0.6, 0.0, 0.0)) + dg * (height * 0.16)),
                    tuple(p + Vector((hx * 0.6, 0.0, 0.0)) + dg * (height * 0.16)),
                    tuple(p + Vector((hx, 0.0, 0.0)) - dg * (height * 0.16)),
                ])
            out['gw_optic_glint'].append(_loft(slit_st))
    return out


def _build_bridge_collar(bridge_surf, x_nom, y_c, z_nom, half_y, height, sides=24):
    """Wrap a sculpted faceted platinum-and-dark-prism collar band around an arched bridge at y = y_c."""
    angs = [tau * i / sides for i in range(sides)]
    probe = []
    for d in ((1, 0, 0), (-1, 0, 0), (0, 0, 1), (0, 0, -1)):
        dv = Vector(d)
        loc, _ = bridge_surf.ray(Vector((x_nom, y_c, z_nom)) + dv * 1.0, -dv, reach=2.0)
        if loc is not None:
            probe.append(loc)
    if len(probe) < 3:
        return None
    cx = 0.5 * (min(p.x for p in probe) + max(p.x for p in probe))
    cz = 0.5 * (min(p.z for p in probe) + max(p.z for p in probe))
    cen = Vector((cx, y_c, cz))

    r_out = []
    for a in angs:
        d = Vector((cos(a), 0.0, sin(a)))
        rs = []
        for dy in (-half_y * 0.75, 0.0, half_y * 0.75):
            loc, _ = bridge_surf.ray(Vector((cx, y_c + dy, cz)) + d * 1.2, -d, reach=2.4)
            if loc is not None:
                rs.append((loc - Vector((cx, y_c + dy, cz))).dot(d))
        if not rs:
            return None
        r_out.append((max(rs), min(rs)))

    out = {z: [] for z in TRIM_ZONES}
    for sgn in (-1.0, 1.0):
        rings = []
        for i, a in enumerate(angs):
            d = Vector((cos(a), 0.0, sin(a)))
            rmax, rmin = r_out[i]
            rsink = max(0.04, rmin - 0.024)
            h_f = height * (1.04 if i % 2 == 0 else 0.94)
            rings.append([
                tuple(cen + Vector((0.0, sgn * half_y, 0.0)) + d * rsink),
                tuple(cen + Vector((0.0, sgn * half_y * 0.94, 0.0)) + d * (rmax + h_f * 0.50)),
                tuple(cen + Vector((0.0, sgn * half_y * 0.62, 0.0)) + d * (rmax + h_f)),
                tuple(cen + Vector((0.0, sgn * half_y * 0.34, 0.0)) + d * (rmax + h_f * 0.76)),
                tuple(cen + Vector((0.0, sgn * half_y * 0.34, 0.0)) + d * rsink),
            ])
        out['gw_platinum'].append(_torus_loft(rings))

    g_rings = []
    for i, a in enumerate(angs):
        d = Vector((cos(a), 0.0, sin(a)))
        rmax, rmin = r_out[i]
        rsink = max(0.04, rmin - 0.024)
        g_rings.append([
            tuple(cen + Vector((0.0, -half_y * 0.42, 0.0)) + d * rsink),
            tuple(cen + Vector((0.0, -half_y * 0.38, 0.0)) + d * (rmax + height * 0.48)),
            tuple(cen + Vector((0.0,  0.0,           0.0)) + d * (rmax + height * 0.56)),
            tuple(cen + Vector((0.0,  half_y * 0.38, 0.0)) + d * (rmax + height * 0.48)),
            tuple(cen + Vector((0.0,  half_y * 0.42, 0.0)) + d * rsink),
        ])
    out['gw_prism_dark'].append(_torus_loft(g_rings))

    for a in (0.0, pi * 0.5, pi):
        d = Vector((cos(a), 0.0, sin(a)))
        t = Vector((-sin(a), 0.0, cos(a)))
        idx = int(round((a % tau) / tau * sides)) % sides
        rmax, rmin = r_out[idx]
        hw = 0.026
        st = []
        for dy, hs, ws in (
            (-half_y * 0.90, 0.54, 0.46),
            (-half_y * 0.40, 1.22, 1.00),
            (half_y * 0.40,  1.22, 1.00),
            (half_y * 0.90,  0.54, 0.46),
        ):
            p = cen + Vector((0.0, dy, 0.0))
            st.append([
                tuple(p - t * (hw * ws) + d * max(0.04, rmin - 0.020)),
                tuple(p - t * (hw * ws * 0.72) + d * (rmax + height * hs * 0.75)),
                tuple(p + d * (rmax + height * hs)),
                tuple(p + t * (hw * ws * 0.72) + d * (rmax + height * hs * 0.75)),
                tuple(p + t * (hw * ws) + d * max(0.04, rmin - 0.020)),
            ])
        out['gw_silver'].append(_loft(st))
    return out


def _build_spine_collars(K, pod_surfs, aft_bridge_surf, fwd_bridge_surf, yp, bridges):
    """Build refined 36-segment prism spine collars on bow throat, midships waist, stern taper, and both bridges."""
    by_sec = {sec: {z: [] for z in TRIM_ZONES} for sec in ('stern', 'mid', 'bow')}
    pod_collar_specs = (
        ('bow',   4.42,  0.155, 0.054, 36),
        ('mid',  -0.42,  0.172, 0.060, 36),
        ('stern', -4.74, 0.155, 0.054, 36),
    )
    for side in (1, -1):
        surf = pod_surfs[side]
        yc = side * yp
        for sec, xc, hlen, h_out, sides in pod_collar_specs:
            res = _build_pod_collar(surf, xc, yc, hlen, h_out, sides=sides)
            if res:
                for z, ms in res.items():
                    by_sec[sec][z].extend(ms)

    for b_surf, bx, z_nom, y_abs in (
        (aft_bridge_surf, bridges[0] - 0.25, 0.94, 0.86),
        (fwd_bridge_surf, bridges[1] - 0.25, 0.91, 0.90),
    ):
        for side in (1, -1):
            res = _build_bridge_collar(b_surf, bx, side * y_abs, z_nom, 0.115, 0.036, sides=24)
            if res:
                for z, ms in res.items():
                    by_sec['mid'][z].extend(ms)

    zone_suffix = (
        ('gw_platinum', 'platinum', False, False),
        ('gw_pearl', 'pearl', True, False),
        ('gw_prism_dark', 'glass', False, False),
        ('gw_silver', 'silver', False, False),
        ('gw_optic_glint', 'glint', False, True),
    )
    for sec in ('stern', 'mid', 'bow'):
        for z, sfx, sm, em in zone_suffix:
            if by_sec[sec][z]:
                _make_trim_obj(K, f'gw_trim_collars_{sec}_{sfx}', *_join(by_sec[sec][z]), z,
                               smooth=sm, emissive=em, tag='collars')


# ---------------------------------------------------------------------------- 3B. Dorsal optical astrolabe & prism crest
def _build_dorsal_astrolabe_crest(K, aft_bridge_surf, x_aft):
    """Iconic Glasswrights dorsal optical astrolabe / faceted prism crest centerpiece seated on the aft bridge crown."""
    c_hit, _ = aft_bridge_surf.ray((x_aft, 0.0, 2.5), (0.0, 0.0, -1.0), reach=3.0)
    if c_hit is None:
        raise ValueError('identity: could not locate aft bridge crown for dorsal optical crest')
    cx, cy, cz = c_hit.x, 0.0, c_hit.z

    def bridge_z(x, y):
        loc, _ = aft_bridge_surf.ray((x, y, cz + 0.6), (0.0, 0.0, -1.0), reach=1.6)
        if loc is not None:
            return loc.z
        dy = min(abs(y), 0.55)
        dx = min(abs(x - cx), 0.28)
        return cz - 0.18 * dy * dy - 0.45 * dx * dx

    R = 0.285  # proud hero optical astrolabe centerpiece seated squarely on the aft bridge crown!
    z_deck = cz + 0.012

    def pt_c(dx, dy, dz_rel, *, sink=False):
        x, y = cx + dx, cy + dy
        if sink:
            return (x, y, bridge_z(x, y) - 0.048)
        return (x, y, z_deck + dz_rel)

    def circle(count, rx, ry, dz, *, sink=False, phase=0.0):
        return [pt_c(rx * cos(phase + tau * i / count), ry * sin(phase + tau * i / count), dz, sink=sink)
                for i in range(count)]

    # 1. Contoured pearl-ceramic saddle plinth with sculpted lateral bridge-hugging lancet wings.
    plinth_parts = [
        _loft([
            circle(32, R * 0.94, R * 1.16, 0.0, sink=True),
            circle(32, R * 0.92, R * 1.12, 0.024),
            circle(32, R * 0.84, R * 0.94, 0.050),
            circle(32, R * 0.72, R * 0.76, 0.058),
        ])
    ]
    for sy in (-1.0, 1.0):
        spur_st = []
        for y_off, hw_x, z_hi in (
            (R * 0.82, 0.098, 0.058),
            (R * 1.24, 0.076, 0.044),
            (R * 1.62, 0.042, 0.022),
            (R * 1.90, 0.014, 0.002),
        ):
            yy = sy * y_off
            zb = bridge_z(cx, cy + yy) - 0.042
            zt = bridge_z(cx, cy + yy) + z_hi
            spur_st.append([
                (cx - hw_x,        cy + yy, zb),
                (cx - hw_x * 0.72, cy + yy, 0.55 * zt + 0.45 * zb),
                (cx,               cy + yy, zt),
                (cx + hw_x * 0.72, cy + yy, 0.55 * zt + 0.45 * zb),
                (cx + hw_x,        cy + yy, zb),
            ])
        plinth_parts.append(_loft(spur_st))
    _make_trim_obj(K, 'gw_trim_crest_plinth', *_join(plinth_parts), 'gw_pearl', smooth=True, tag='crest')

    # 2. Stepped 36-segment brushed-platinum astrolabe bezel ring + 8 radial facet lugs + 4 cardinal verniers.
    base_parts = []
    ring_prof = (
        (R * 1.04, 0.010),
        (R * 1.04, 0.070),
        (R * 0.96, 0.102),
        (R * 0.86, 0.108),
        (R * 0.79, 0.090),
        (R * 0.77, 0.036),
        (R * 0.92, 0.010),
    )
    b_rings = []
    for i in range(36):
        a = tau * i / 36
        ca, sa = cos(a), sin(a)
        b_rings.append([pt_c(rad * ca, rad * sa, dz) for rad, dz in ring_prof])
    base_parts.append(_torus_loft(b_rings))

    for i in range(8):
        a = i * tau / 8
        ux, uy = cos(a), sin(a)
        vx, vy = -uy, ux
        is_card = (i % 2 == 0)
        reach_far = R * (1.42 if is_card else 1.22)
        hw0 = R * (0.13 if is_card else 0.095)
        lug_st = []
        for rf, wf, zb, zt in (
            (R * 0.78, 0.78, 0.028, 0.118 if is_card else 0.102),
            (R * 1.02, 1.00, 0.016, 0.122 if is_card else 0.104),
            (reach_far * 0.92, 0.52, 0.004, 0.074 if is_card else 0.062),
            (reach_far, 0.12, -0.008, 0.032),
        ):
            w = hw0 * wf
            lug_st.append([
                pt_c(rf * ux - w * vx,        rf * uy - w * vy,        zb),
                pt_c(rf * ux - w * 0.68 * vx, rf * uy - w * 0.68 * vy, zt * 0.80 + zb * 0.20),
                pt_c(rf * ux,                 rf * uy,                 zt),
                pt_c(rf * ux + w * 0.68 * vx, rf * uy + w * 0.68 * vy, zt * 0.80 + zb * 0.20),
                pt_c(rf * ux + w * vx,        rf * uy + w * vy,        zb),
            ])
        base_parts.append(_loft(lug_st))
    _make_trim_obj(K, 'gw_trim_crest_base', *_join(base_parts), 'gw_platinum', smooth=False, tag='crest')

    # 3. Deeply recessed dark-prism parabolic optical mirror collector dish.
    dish = _loft([
        circle(32, R * 0.82, R * 0.82, 0.024),
        circle(32, R * 0.80, R * 0.80, 0.072),
        circle(32, R * 0.58, R * 0.58, 0.050),
        circle(32, R * 0.30, R * 0.30, 0.044),
        circle(32, R * 0.10, R * 0.10, 0.050),
    ])
    _make_trim_obj(K, 'gw_trim_crest_dish', *dish, 'gw_prism_dark', smooth=False, tag='crest')

    # 4. Sculpted 36-step orthogonal meridian armillary arches + horizontal & tilted ecliptic calibration rings.
    ring_parts = []
    arc_center = Vector((cx, cy, z_deck + 0.095))
    arc_r = R * 0.88  # ~0.251 -> peak at z_deck + 0.346 (well below O1 aft firing cone!)

    def build_armillary_arch(yaw_rad, r_arch, half_w, half_t, steps=36):
        cyw, syw = cos(yaw_rad), sin(yaw_rad)
        e1 = Vector((cyw, syw, 0.0))
        e2 = Vector((0.0, 0.0, 1.0))
        e3 = e1.cross(e2).normalized()
        a0, a1 = -0.18, pi + 0.18
        stations = []
        for i in range(steps + 1):
            t = i / steps
            a = a0 + (a1 - a0) * t
            rad_dir = e1 * cos(a) + e2 * sin(a)
            p = arc_center + rad_dir * r_arch
            swell = 1.0 + 0.22 * (1.0 - sin(pi * t))
            hw = half_w * swell
            ht = half_t * swell
            stations.append([
                tuple(p - rad_dir * ht),
                tuple(p - rad_dir * (ht * 0.45) - e3 * hw),
                tuple(p + rad_dir * (ht * 0.45) - e3 * hw),
                tuple(p + rad_dir * ht),
                tuple(p + rad_dir * (ht * 0.45) + e3 * hw),
                tuple(p - rad_dir * (ht * 0.45) + e3 * hw),
            ])
        return _loft(stations)

    ring_parts.append(build_armillary_arch(pi * 0.25,  arc_r, 0.018, 0.022))
    ring_parts.append(build_armillary_arch(-pi * 0.25, arc_r, 0.018, 0.022))

    eq_r = R * 0.86
    eq_z = z_deck + 0.175
    for tilt_eq in (0.0, 0.32):
        ct, st = cos(tilt_eq), sin(tilt_eq)
        e_a = Vector((1.0, 0.0, 0.0))
        e_b = Vector((0.0, ct, st))
        e_n = e_a.cross(e_b).normalized()
        c_eq = Vector((cx, cy, eq_z))
        eq_rings = []
        hw_r = 0.016 if tilt_eq == 0.0 else 0.013
        ht_r = 0.014 if tilt_eq == 0.0 else 0.012
        r_ring = eq_r if tilt_eq == 0.0 else eq_r * 0.96
        for i in range(36):
            a = tau * i / 36
            r_dir = (e_a * cos(a) + e_b * sin(a)).normalized()
            p = c_eq + r_dir * r_ring
            eq_rings.append([
                tuple(p + r_dir * hw_r),
                tuple(p + r_dir * (hw_r * 0.5) + e_n * ht_r),
                tuple(p - r_dir * (hw_r * 0.5) + e_n * ht_r),
                tuple(p - r_dir * hw_r),
                tuple(p - r_dir * (hw_r * 0.5) - e_n * ht_r),
                tuple(p + r_dir * (hw_r * 0.5) - e_n * ht_r),
            ])
        ring_parts.append(_torus_loft(eq_rings))
    _make_trim_obj(K, 'gw_trim_crest_rings', *_join(ring_parts), 'gw_platinum', smooth=False, tag='crest')

    # 5. Bright-silver graduation ring, 4 upright caliper prongs, central spindle, and zenith polar finial.
    caliper_parts = []
    v_prof = (
        (R * 0.79, 0.044),
        (R * 0.79, 0.098),
        (R * 0.74, 0.110),
        (R * 0.69, 0.098),
        (R * 0.69, 0.044),
    )
    v_rings = []
    for i in range(32):
        a = tau * i / 32
        ca, sa = cos(a), sin(a)
        v_rings.append([pt_c(rad * ca, rad * sa, dz) for rad, dz in v_prof])
    caliper_parts.append(_torus_loft(v_rings))

    for k in range(4):
        a = k * pi * 0.5
        ux, uy = cos(a), sin(a)
        vx, vy = -uy, ux
        prong_st = []
        for rad, dz, hw, ht in (
            (R * 0.74, 0.052, 0.021, 0.017),
            (R * 0.68, 0.125, 0.018, 0.015),
            (R * 0.50, 0.180, 0.014, 0.013),
            (R * 0.34, 0.194, 0.012, 0.011),
            (R * 0.24, 0.180, 0.009, 0.009),
        ):
            c_p = Vector((cx + rad * ux, cy + rad * uy, z_deck + dz))
            t_v = Vector((vx, vy, 0.0))
            up_v = Vector((0.0, 0.0, 1.0))
            prong_st.append([
                tuple(c_p - t_v * hw - up_v * ht),
                tuple(c_p - t_v * hw * 0.65 + up_v * ht),
                tuple(c_p + t_v * hw * 0.65 + up_v * ht),
                tuple(c_p + t_v * hw - up_v * ht),
            ])
        caliper_parts.append(_loft(prong_st))

    caliper_parts.append(_loft([
        circle(8, 0.044, 0.044, 0.025, phase=pi / 8),
        circle(8, 0.038, 0.038, 0.078, phase=pi / 8),
        circle(8, 0.025, 0.025, 0.124, phase=pi / 8),
        circle(8, 0.034, 0.034, 0.156, phase=pi / 8),
    ]))
    z_top_cross = z_deck + 0.095 + arc_r
    caliper_parts.append(_loft([
        [(cx + 0.030 * cos(i * tau / 8), cy + 0.030 * sin(i * tau / 8), z_top_cross - 0.032) for i in range(8)],
        [(cx + 0.038 * cos(i * tau / 8), cy + 0.038 * sin(i * tau / 8), z_top_cross + 0.006) for i in range(8)],
        [(cx + 0.020 * cos(i * tau / 8), cy + 0.020 * sin(i * tau / 8), z_top_cross + 0.042) for i in range(8)],
        [(cx + 0.005 * cos(i * tau / 8), cy + 0.005 * sin(i * tau / 8), z_top_cross + 0.062) for i in range(8)],
    ]))
    _make_trim_obj(K, 'gw_trim_crest_caliper', *_join(caliper_parts), 'gw_silver', smooth=False, tag='crest')

    # 6. Upright faceted hexagonal dark-prism optical centerpiece suspended on the silver spindle & cradle!
    z_p0 = z_deck + 0.114
    z_p1 = z_deck + 0.284
    z_pm = 0.5 * (z_p0 + z_p1)
    r_pr = 0.080
    prism_mesh = _loft([
        [(cx + r_pr * 0.24 * cos(i * tau / 6), cy + r_pr * 0.24 * sin(i * tau / 6), z_p0) for i in range(6)],
        [(cx + r_pr * 0.88 * cos(i * tau / 6), cy + r_pr * 0.88 * sin(i * tau / 6), z_pm - 0.040) for i in range(6)],
        [(cx + r_pr * 1.00 * cos(i * tau / 6), cy + r_pr * 1.00 * sin(i * tau / 6), z_pm) for i in range(6)],
        [(cx + r_pr * 0.88 * cos(i * tau / 6), cy + r_pr * 0.88 * sin(i * tau / 6), z_pm + 0.040) for i in range(6)],
        [(cx + r_pr * 0.20 * cos(i * tau / 6), cy + r_pr * 0.20 * sin(i * tau / 6), z_p1) for i in range(6)],
    ])
    _make_trim_obj(K, 'gw_trim_crest_prism', *prism_mesh, 'gw_prism_dark', smooth=False, tag='crest')

    # 7. Subtle refractive cyan-aqua optical prism girdle band, zenith jewel & 4 cardinal vernier glint jewels!
    glint_parts = [
        _loft([
            [(cx + r_pr * 0.90 * cos(i * tau / 6 + pi / 6), cy + r_pr * 0.90 * sin(i * tau / 6 + pi / 6), z_pm - 0.022) for i in range(6)],
            [(cx + r_pr * 1.08 * cos(i * tau / 6 + pi / 6), cy + r_pr * 1.08 * sin(i * tau / 6 + pi / 6), z_pm) for i in range(6)],
            [(cx + r_pr * 0.90 * cos(i * tau / 6 + pi / 6), cy + r_pr * 0.90 * sin(i * tau / 6 + pi / 6), z_pm + 0.022) for i in range(6)],
        ]),
        _prism_gem((cx, cy, z_top_cross - 0.024), (0.0, 0.0, -1.0), (1.0, 0.0, 0.0), 0.020, 0.020, 0.024, back_depth=0.022, sides=6),
    ]
    for k in range(4):
        a = k * pi * 0.5
        bc = Vector((cx + R * 1.12 * cos(a), cy + R * 1.12 * sin(a), z_deck + 0.098))
        glint_parts.append(_prism_gem(bc, (0.0, 0.0, 1.0), (cos(a), sin(a), 0.0), 0.017, 0.013, 0.015, back_depth=0.018, sides=6))
    _make_trim_obj(K, 'gw_trim_crest_glint', *_join(glint_parts), 'gw_optic_glint', smooth=False, emissive=True, tag='crest')


# ------------------------------------------------------------------ 4. Tuning-fork sensor filigree & refraction louvers
def _build_tuning_forks(K, pod_surfs, yp):
    """Sculpted crescent-swept twin-prong tuning-fork optical sensor vanes on prow & aft shoulder bays.

    Seated in sleek teardrop lancet jewel sockets, splitting into graceful parallel swept optical prongs
    cradling a dark-prism resonator bar and delicate cyan-aqua calibration crystal.
    """
    plat_parts, silver_parts, glass_parts, glint_parts = [], [], [], []
    keepouts = []

    # (tag, x_root, angle_port, dir_x, length, spread, lift_h)
    fork_specs = (
        ('prow',  3.16, 0.44,  1.0, 0.72, 0.092, 0.096),
        ('aft',  -2.18, 0.76, -1.0, 0.66, 0.086, 0.090),
    )

    for side in (1, -1):
        surf = pod_surfs[side]
        yc = side * yp
        for _tag, x_root, a_port, dir_x, length, spread, lift_h in fork_specs:
            ang = a_port if side > 0 else (pi - a_port)
            env = surf.pod_envelope(x_root, yc, ang, half_ang=0.06, half_x=0.08)
            if env is None:
                continue
            p_root, d_out, r_max, r_min, n_avg = env
            n = (n_avg * 0.55 + d_out * 0.45).normalized()
            fwd = Vector((dir_x, 0.0, 0.0))
            u = (fwd - n * fwd.dot(n)).normalized()
            v = n.cross(u).normalized()
            sink_d = min(0.14, max(0.042, (r_max - r_min) + 0.036))

            # 1. Sleek tapered teardrop/lancet jewel socket hugging the hull curvature!
            sock_st = []
            for du, hw, zh in (
                (-0.22, 0.014, 0.012),
                (-0.10, spread * 0.78, lift_h * 0.48),
                (0.02,  spread * 1.12, lift_h * 0.78),
                (0.12,  spread * 1.04, lift_h * 0.76),
                (0.20,  spread * 0.72, lift_h * 0.52),
            ):
                p = p_root + u * du
                hit_s, _ = surf.ray(p + n * 1.0, -n, reach=2.0)
                zb = ((hit_s - p).dot(n) - 0.036) if hit_s is not None else -sink_d
                zb = min(zb, -0.028)
                sock_st.append([
                    tuple(p - v * hw + n * zb),
                    tuple(p - v * hw * 0.76 + n * (zh * 0.68)),
                    tuple(p + n * zh),
                    tuple(p + v * hw * 0.76 + n * (zh * 0.68)),
                    tuple(p + v * hw + n * zb),
                ])
            plat_parts.append(_loft(sock_st))

            # 2. Twin graceful crescent-swept optical prongs (faceted platinum blades + hairline silver resonance spines!).
            for psgn in (-1.0, 1.0):
                tine_st = []
                inlay_st = []
                for frac, off_v, off_n, bw, bh in (
                    (0.00, 0.52, 0.34, 0.028, 0.030),
                    (0.16, 0.94, 0.68, 0.026, 0.028),
                    (0.42, 1.04, 0.94, 0.022, 0.025),
                    (0.70, 0.98, 1.04, 0.018, 0.020),
                    (0.90, 0.88, 1.06, 0.012, 0.014),
                    (1.00, 0.80, 1.04, 0.005, 0.006),
                ):
                    du = 0.04 + length * frac
                    p = p_root + u * du + v * (psgn * spread * off_v) + n * (lift_h * off_n)
                    tine_st.append([
                        tuple(p - v * bw),
                        tuple(p - v * bw * 0.35 + n * bh),
                        tuple(p + v * bw * 0.35 + n * bh),
                        tuple(p + v * bw),
                        tuple(p + v * bw * 0.35 - n * bh * 0.68),
                        tuple(p - v * bw * 0.35 - n * bh * 0.68),
                    ])
                    p_in = p - v * (psgn * bw * 0.78)
                    sw = bw * 0.36
                    sh = bh * 0.56
                    inlay_st.append([
                        tuple(p_in - v * sw),
                        tuple(p_in + n * sh),
                        tuple(p_in + v * sw),
                        tuple(p_in - n * sh),
                    ])
                plat_parts.append(_loft(tine_st))
                silver_parts.append(_loft(inlay_st))

            # 3. Recessed dark-prism waveguide bridge uniting the fork throat + refined cyan-aqua calibration prism!
            bridge_st = []
            for du, hw, zn_lo, zn_hi in (
                (0.02, spread * 0.84, lift_h * 0.24, lift_h * 0.62),
                (0.18, spread * 0.90, lift_h * 0.44, lift_h * 0.78),
                (0.34, spread * 0.32, lift_h * 0.58, lift_h * 0.74),
            ):
                p = p_root + u * du
                bridge_st.append([
                    tuple(p - v * hw + n * zn_lo),
                    tuple(p - v * hw * 0.72 + n * zn_hi),
                    tuple(p + v * hw * 0.72 + n * zn_hi),
                    tuple(p + v * hw + n * zn_lo),
                ])
            glass_parts.append(_loft(bridge_st))

            gc = p_root + u * 0.14 + n * (lift_h * 0.72)
            glint_parts.append(_prism_gem(gc, n, u, 0.040, 0.020, 0.020, back_depth=0.024, sides=6))
            keepouts.append((p_root + u * (length * 0.30), length * 0.56))

    _make_trim_obj(K, 'gw_trim_forks_platinum', *_join(plat_parts), 'gw_platinum', smooth=False, tag='forks')
    _make_trim_obj(K, 'gw_trim_forks_silver', *_join(silver_parts), 'gw_silver', smooth=False, tag='forks')
    _make_trim_obj(K, 'gw_trim_forks_glass', *_join(glass_parts), 'gw_prism_dark', smooth=False, tag='forks')
    _make_trim_obj(K, 'gw_trim_forks_glint', *_join(glint_parts), 'gw_optic_glint', smooth=False, emissive=True, tag='forks')
    return keepouts


def _build_refraction_louvers(K, pod_surfs, yp):
    """Pointed marquise / lancet-eye optical refraction louver bays conformed directly to the curved blown hull.

    Zero boxy rectangles: sculpted tapered diamond-eye platinum bezel framing curved-width angled silver/pearl
    optical diffraction slats over a recessed dark-prism trough with hairline cyan-aqua refraction slits.
    """
    plat_parts, pearl_parts, glass_parts, silver_parts, glint_parts = [], [], [], [], []
    keepouts = []

    # (tag, x_c, angle_port, half_len, half_w, depth, n_slats)
    bay_specs = (
        ('fwd_sh',  2.05, 0.56, 0.44, 0.145, 0.060, 5),
        ('aft_fl', -2.54, 0.22, 0.45, 0.148, 0.062, 5),
    )

    for side in (1, -1):
        surf = pod_surfs[side]
        yc = side * yp
        for _tag, x_c, a_port, hl, hw, depth, n_slats in bay_specs:
            ang = a_port if side > 0 else (pi - a_port)
            env = surf.pod_envelope(x_c, yc, ang, half_ang=0.06, half_x=0.08)
            if env is None:
                continue
            p0, d_out, _, _, n_avg = env
            n = (n_avg * 0.65 + d_out * 0.35).normalized()
            u, v, n = _orthonormal_frame(n, (1.0, 0.0, 0.0))

            def hull_d(du, dv):
                q = p0 + u * du + v * dv
                hit, _ = surf.ray(q + n * 1.4, -n, reach=2.8)
                return (hit - p0).dot(n) if hit is not None else -0.02

            # Marquise / lancet eye contour parameterized by angle a around perimeter!
            # Pointed smoothly at fore/aft tips (cos(a) = +-1) and broad across the optical waist (sin(a) = +-1).
            segs = 36

            def eye_uv(a, scale_u=1.0, scale_v=1.0):
                ca, sa = cos(a), sin(a)
                # Pointed marquise: sin^1.25 pinches gracefully toward lancet tips while staying manifold.
                du = hl * scale_u * ca
                dv = hw * scale_v * math.copysign(abs(sa) ** 1.18, sa) * (0.20 + 0.80 * (1.0 - ca * ca) ** 0.25)
                return du, dv

            # Find highest cane inside the inner recess so the dark-prism trough sits cleanly proud of canes.
            in_ds = [hull_d(0.0, 0.0)]
            for i in range(16):
                du, dv = eye_uv(tau * i / 16, 0.85, 0.85)
                in_ds.append(hull_d(du, dv))
            z0 = max(in_ds) + 0.008

            def pt(du, dv, dz):
                return tuple(p0 + u * du + v * dv + n * dz)

            # 1. Conformal pointed marquise brushed-platinum outer bezel housing (vertex-by-vertex curved hull skirt!).
            outer_rings = []
            for i in range(segs):
                a = tau * i / segs
                du_out, dv_out = eye_uv(a, 1.24, 1.32)
                sk = min(hull_d(du_out, dv_out) - 0.036, z0 - 0.022)
                prof = (
                    (1.24, 1.32, sk),
                    (1.22, 1.28, z0 + depth * 0.24),
                    (1.15, 1.20, z0 + depth * 0.64),
                    (1.06, 1.10, z0 + depth * 0.98),
                    (0.98, 1.02, z0 + depth * 1.04),
                    (0.92, 0.94, z0 + depth * 0.86),
                    (0.90, 0.90, z0 + depth * 0.14),
                    (1.04, 1.08, sk),
                )
                ring_p = []
                for su, sv, dz in prof:
                    du, dv = eye_uv(a, su, sv)
                    ring_p.append(pt(du, dv, dz))
                outer_rings.append(ring_p)
            plat_parts.append(_torus_loft(outer_rings))

            # Crisp bright-silver inner lancet trim lip hugging the marquise rim!
            lip_rings = []
            for i in range(segs):
                a = tau * i / segs
                prof_s = (
                    (1.02, 1.06, z0 + depth * 0.78),
                    (1.00, 1.04, z0 + depth * 1.08),
                    (0.95, 0.98, z0 + depth * 1.12),
                    (0.92, 0.94, z0 + depth * 0.96),
                    (0.94, 0.96, z0 + depth * 0.74),
                )
                lip_rings.append([pt(*eye_uv(a, su, sv), dz) for su, sv, dz in prof_s])
            silver_parts.append(_torus_loft(lip_rings))

            # 2. Recessed dark-prism marquise optical backing trough seated solidly inside the bezel!
            trough_bot = [pt(*eye_uv(tau * i / segs, 0.93, 0.93), z0 + depth * 0.06) for i in range(segs)]
            trough_top = [pt(*eye_uv(tau * i / segs, 0.90, 0.90), z0 + depth * 0.26) for i in range(segs)]
            glass_parts.append(_loft([trough_bot, trough_top]))

            # 3. Stepped angled optical diffraction baffles conforming smoothly to the marquise width + hairline cyan slits!
            u_span = hl * 0.68
            pitch = (2.0 * u_span) / max(1, n_slats)
            for k in range(n_slats):
                cu = -u_span + (k + 0.5) * pitch
                # Local half-width of the marquise eye at station cu!
                frac_u = min(0.92, abs(cu) / hl)
                loc_hw = hw * 0.94 * max(0.28, (1.0 - frac_u * frac_u) ** 0.72)
                # Subtle cyan-aqua refractive slit tucked deep behind each angled baffle.
                slit_u0, slit_u1 = cu - pitch * 0.22, cu - pitch * 0.08
                slit_v = loc_hw * 0.78
                glint_parts.append(_loft([
                    [pt(slit_u0, -slit_v, z0 + depth * 0.22), pt(slit_u1, -slit_v, z0 + depth * 0.22),
                     pt(slit_u1,  slit_v, z0 + depth * 0.22), pt(slit_u0,  slit_v, z0 + depth * 0.22)],
                    [pt(slit_u0, -slit_v, z0 + depth * 0.34), pt(slit_u1, -slit_v, z0 + depth * 0.34),
                     pt(slit_u1,  slit_v, z0 + depth * 0.34), pt(slit_u0,  slit_v, z0 + depth * 0.34)],
                ]))

                # Angled faceted prism diffraction slat anchored cleanly into both curved bezel walls!
                t_slat = pitch * 0.22
                slat_st = []
                for dv in (-loc_hw * 1.06, -loc_hw * 0.72, loc_hw * 0.72, loc_hw * 1.06):
                    slat_st.append([
                        pt(cu - t_slat * 1.05, dv, z0 + depth * 0.24),
                        pt(cu + t_slat * 0.32, dv, z0 + depth * 0.88),
                        pt(cu + t_slat * 0.88, dv, z0 + depth * 0.84),
                        pt(cu - t_slat * 0.30, dv, z0 + depth * 0.22),
                    ])
                (pearl_parts if k % 2 == 0 else silver_parts).append(_loft(slat_st))

            keepouts.append((p0, hl * 1.34 + 0.06))

    _make_trim_obj(K, 'gw_trim_refract_platinum', *_join(plat_parts), 'gw_platinum', smooth=False, tag='refract')
    _make_trim_obj(K, 'gw_trim_refract_pearl', *_join(pearl_parts), 'gw_pearl', smooth=False, tag='refract')
    _make_trim_obj(K, 'gw_trim_refract_glass', *_join(glass_parts), 'gw_prism_dark', smooth=False, tag='refract')
    _make_trim_obj(K, 'gw_trim_refract_silver', *_join(silver_parts), 'gw_silver', smooth=False, tag='refract')
    _make_trim_obj(K, 'gw_trim_refract_glint', *_join(glint_parts), 'gw_optic_glint', smooth=False, emissive=True, tag='refract')
    return keepouts


# ---------------------------------------------------------------------------------------------------------- public entry
def apply(K, *, yp=1.72, bridges=(-2.7, 2.2)):
    """Fit the Glasswrights optical 3D trim suite onto the finished blown-glass hull in K.coll."""
    objs = K.coll.objects
    code = K.code
    port_ob = objs.get(f'{code}_port_pane_hull')
    stbd_ob = objs.get(f'{code}_stbd_pane_hull')
    aft_ob = objs.get(f'{code}_bridge_aft')
    fwd_ob = objs.get(f'{code}_bridge_fwd')
    if not all((port_ob, stbd_ob, aft_ob, fwd_ob)):
        raise ValueError(f'{code}: missing blown hull/bridge meshes required for Glasswrights 3D trim')

    pod_surfs = {1: _HullSurface([port_ob]), -1: _HullSurface([stbd_ob])}
    aft_surf = _HullSurface([aft_ob])
    fwd_surf = _HullSurface([fwd_ob])

    # Build localized optical assemblies first so spiral cane framing ribs part cleanly around every one!
    keepouts = []
    keepouts.extend(_build_lens_bezels(K, pod_surfs, fwd_surf, yp))
    keepouts.extend(_build_tuning_forks(K, pod_surfs, yp))
    keepouts.extend(_build_refraction_louvers(K, pod_surfs, yp))
    _build_spine_collars(K, pod_surfs, aft_surf, fwd_surf, yp, bridges)
    _build_dorsal_astrolabe_crest(K, aft_surf, bridges[0])
    _build_framing_ribs(K, pod_surfs, yp, keepouts)

    K.change(
        'Sculpted optical-instrument 3D trim suite: cane-following brushed-platinum framing ribs, conformal recessed '
        'dark-prism lens bezels with concentric calibration rings, 36-segment geometric prism spine collars, aft-bridge '
        'dorsal optical astrolabe crest, crescent twin-prong tuning-fork sensor vanes, and marquise prism refraction louvers',
        'Issue 2916 R2: Sunward-bar 3D trim craftsmanship in 100% Glasswrights optical/crystalline precision.',
    )
    return [o for o in K.coll.objects if o.get('gw_trim')]
