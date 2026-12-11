"""Issue 2916 R2 (v2): Lore-integrated Glasswrights blown-glass, leaded stained-glass, and rose-cut crystal 3D trim.

Grounded strictly in tools/blender/kits/ithar/README.md and docs/playbooks/factions.md (R192, R196, R337, R572):
  - Zero industrial louver vents, zero stuck-on flank circles, zero grey perpendicular clamp bands, zero wear.
  - Uses only canonical Glasswrights materials (stack.py: gw_pearl, gw_silver, gw_prism_lens, gw_light).
  - Every trim piece is watertight closed manifold geometry (non_manifold == 0, zero_faces == 0), BVH-fitted onto
    the real blown-glass hull and bridge skins (zero floating), and split strictly inside break compartments.

Four integrated assemblies:
  A. Sweeping continuous silver leading rails tracing both curled shoulders of all 11 blown pearl canes, plus
     sculpted blown-pearl & silver teardrop clasp finials nested at natural cane convergence cusps.
  B. Smooth Art-Nouveau / cathedral leaded stained-glass mullion tracery (gw_silver) hugging the recessed glowing
     mosaic core inside open cove windows and tucking seamlessly into the inner pearl cane walls on both sides.
  C. Integrated rose-cut faceted amethyst crystal lenses (gw_prism_lens) cradled in flowing blown-pearl & silver
     petal calyxes strictly at bilaterally symmetric architectural focal convergences (bow lance crown brows,
     forward bridge shoulders, and stern drive crowns).
  D. Soaring swept blown-pearl & silver cathedral observatory arch crowning the aft bridge over a hero rose-cut
     faceted amethyst prism + subtle seafoam stored-light jewel accents (gw_light), plus cane-aligned blown-pearl
     & silver tulip-calyx filigree crowns sweeping longitudinally into the bow lance throats and stern drive domes.
"""

import math
from math import cos, pi, sin, tau

import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

# Canonical Glasswrights material zones used by v2 trim (all native to ithar/stack.py).
TRIM_ZONES = ('gw_pearl', 'gw_silver', 'gw_prism_lens', 'gw_light')
GLOW_TRIM_ZONES = {'gw_prism_lens', 'gw_light'}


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


def _silver_cord(points, normals, radii, *, sides=8, flute_amp=0.04, twist_rate=6.0, proud_bias=0.35, taper_ends=True):
    """Sweep a sleek, continuous burnished-silver leading rail or filigree wire along 3D `points`.

    Uses an 8-sided gently fluted cross-section (zero bumpy rope aliasing) shifted outward by `proud_bias * r`
    so the upper silhouette gleams smoothly while the lower flank stays solidly embedded in the host skin.
    """
    m = len(points)
    if m < 2:
        return [], []
    rings = []
    arc = 0.0
    for i in range(m):
        p = points[i]
        if i > 0:
            arc += (p - points[i - 1]).length
        i0, i1 = max(0, i - 1), min(m - 1, i + 1)
        t = points[i1] - points[i0]
        if t.length < 1e-8:
            t = Vector((1.0, 0.0, 0.0))
        else:
            t.normalize()
        n = normals[i] - t * normals[i].dot(t)
        if n.length < 1e-6:
            n = t.orthogonal()
        n.normalize()
        b = t.cross(n).normalized()

        r = radii[i]
        if taper_ends and m >= 4:
            if i == 0 or i == m - 1:
                r *= 0.28
            elif i == 1 or i == m - 2:
                r *= 0.72
        r = max(0.0024, r)
        phi = arc * twist_rate
        c = p + n * (r * proud_bias)
        ring = []
        for j in range(sides):
            a = phi + tau * j / sides
            flute = 1.0 + flute_amp * cos(2.0 * a)
            # Slightly proud elliptical dome (1.06 along normal, 0.96 laterally) for crisp light-catching silver came.
            ring.append(tuple(c + b * (cos(a) * r * 0.96 * flute) + n * (sin(a) * r * 1.06 * flute)))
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


def _make_trim_obj(K, name, verts, faces, mat_name, *, smooth=False, tag=''):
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
        xs = np.array([v.co.x for v in me.vertices], dtype=np.float32)
        ys = np.array([v.co.y for v in me.vertices], dtype=np.float32)
        zs = np.array([v.co.z for v in me.vertices], dtype=np.float32)
        if tag == 'arch':
            # The observatory arch spans port-to-starboard (Y): run combed nacre strands smoothly ALONG the arch!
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


# ---------------------------------------------------------------------------------------------------------- BVH & cane math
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
    """Return (e1, e2, span, a_mid) for cove between cane `k` and cane `k+1` at station `x`."""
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


def _near_bridge_root(x, pt, side, yp):
    """True where a pulled glass bridge emerges from the inner-dorsal pod skin."""
    if pt.z < 0.26:
        return False
    if (pt.y * side) > yp + 0.18:
        return False
    return (-3.38 <= x <= -2.22) or (1.50 <= x <= 2.66)


# ------------------------------------------------------------------ A. Sweeping silver ribbon edging & pearl clasps
def _build_ribbon_filigree(K, pod_surfs, yp, keepouts):
    """Continuous sleek silver leading rails tracing both curled lip shoulders of all 11 blown pearl canes,
    plus sculpted blown-pearl & silver teardrop clasp finials nested at natural cane convergence cusps.
    """
    edge_by_sec = {'stern': [], 'mid': [], 'bow': []}
    clasp_pearl_sec = {'stern': [], 'mid': [], 'bow': []}
    clasp_silver_sec = {'stern': [], 'mid': [], 'bow': []}

    sec_spans = (
        ('stern', -5.42, -4.46),
        ('mid',   -4.24,  3.94),
        ('bow',    4.16,  5.24),
    )

    def is_blocked(x, pt, side):
        if _near_bridge_root(x, pt, side, yp):
            return True
        for kp, kr in keepouts:
            if (pt - kp).length < kr:
                return True
        return False

    for side in (1, -1):
        surf = pod_surfs[side]
        yc = side * yp
        for sec, xa, xb in sec_spans:
            dx_step = 0.075
            n_st = max(12, int(round((xb - xa) / dx_step)))
            xs = [xa + (xb - xa) * i / n_st for i in range(n_st + 1)]

            # 1. Continuous burnished-silver leading rails gliding smoothly along BOTH curled pearl lip shoulders!
            for k in range(11):
                for lip_sgn in (-1.0, 1.0):
                    # On the fused bow lance taper, trace converging silver flutes along alternating canes.
                    if sec == 'bow' and (lip_sgn < 0.0 or k not in (0, 2, 4, 6, 8, 10)):
                        continue
                    runs = []
                    cur = []
                    for x in xs:
                        c_k, w_k = _cane_geom(x, k, side)
                        k_cove = k if lip_sgn > 0.0 else (k - 1)
                        _, _, span, _ = _cove_edges(x, k_cove, side)
                        if sec != 'bow' and span < 0.032:
                            if len(cur) >= 5:
                                runs.append(cur)
                            cur = []
                            continue
                        # Sit solidly on the smooth pearl lip shoulder (0.76 * w_k -> continuous pearl crest, zero drop-off!).
                        a_lip = c_k + lip_sgn * (0.76 * w_k if sec != 'bow' else 0.0)
                        sq = _pod_squash(x)
                        loc, nrm = surf.pod_hit(x, yc, a_lip, squash=sq)
                        if loc is None or is_blocked(x, loc, side):
                            if len(cur) >= 5:
                                runs.append(cur)
                            cur = []
                            continue
                        d_rad = Vector((0.0, cos(a_lip), sq * sin(a_lip))).normalized()
                        n_use = (nrm * 0.45 + d_rad * 0.55).normalized()
                        cur.append((x, loc, n_use, a_lip))
                    if len(cur) >= 5:
                        runs.append(cur)

                    for run in runs:
                        raw_pts = [r[1] for r in run]
                        if (raw_pts[-1] - raw_pts[0]).length < 0.30:
                            continue
                        # Smooth 3D curve and gently re-seat onto the pearl lip so the silver thread gleams unbroken!
                        pts = _smooth_pts(raw_pts, passes=4)
                        nrms = [r[2] for r in run]
                        seated_pts = []
                        for p_sm, (_, p_raw, n_u, _) in zip(pts, run):
                            # Keep outward-proud of raw surface along n_u so the silver wire never dips under pearl!
                            dp = (p_raw - p_sm).dot(n_u)
                            seated_pts.append(p_sm + n_u * max(0.0, dp))
                        seated_pts = _smooth_pts(seated_pts, passes=2)
                        m = len(seated_pts)
                        r_base = 0.015 if sec == 'bow' else 0.019
                        rads = [r_base * (0.85 + 0.22 * sin(pi * i / (m - 1))) for i in range(m)]
                        edge_by_sec[sec].append(
                            _silver_cord(seated_pts, nrms, rads, sides=6, flute_amp=0.03,
                                         twist_rate=5.0, proud_bias=0.42, taper_ends=True)
                        )

            # 2. Sculpted blown-pearl & silver teardrop clasp finials at natural cove convergence cusps!
            if sec != 'mid':
                continue
            for k in range(11):
                spans = [_cove_edges(x, k, side)[2] for x in xs]
                cusp_xs = []
                win = 12  # ~0.90 units along pod so gentle blown-cove tapers from >0.12 down to <=0.06 trigger cleanly
                for i in range(2, len(xs) - 2):
                    if spans[i] <= 0.060 and spans[i - 1] > 0.060 and max(spans[max(0, i - win):i]) > 0.12:
                        if not cusp_xs or abs(xs[i] - cusp_xs[-1][0]) > 0.90:
                            cusp_xs.append((xs[i], 1.0))
                    elif spans[i] <= 0.060 and spans[i + 1] > 0.060 and max(spans[i + 1:min(len(xs), i + win + 1)]) > 0.12:
                        if not cusp_xs or abs(xs[i] - cusp_xs[-1][0]) > 0.90:
                            cusp_xs.append((xs[i], -1.0))

                for xc, dir_x in cusp_xs:
                    if xc < -3.90 or xc > 3.60:
                        continue
                    _, _, _, a_mid = _cove_edges(xc, k, side)
                    sq = _pod_squash(xc)
                    loc, nrm = surf.pod_hit(xc, yc, a_mid, squash=sq)
                    if loc is None or is_blocked(xc, loc, side):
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

                    # Sculpt a sleek Venetian blown-pearl teardrop clasp embracing the cane convergence!
                    clasp_len = 0.42
                    clasp_hw = 0.072
                    clasp_h = 0.032
                    st = []
                    rim_l, rim_r, mid_pts, rim_n = [], [], [], []
                    for s_i in range(11):
                        u = s_i / 10.0
                        du = (u - 0.30) * clasp_len
                        wf = sin(pi * (u ** 0.72)) ** 0.84
                        hw = max(0.004, clasp_hw * wf)
                        ht = max(0.004, clasp_h * (0.20 + 0.80 * wf))
                        q0 = loc + t_dir * du
                        hq, hn = surf.ray(q0 + n * 0.9, -n, reach=1.8)
                        p_s = hq if hq is not None else q0
                        pn = hn if (hn is not None and hn.dot(n) > 0.25) else n
                        sink = 0.034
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
                    clasp_pearl_sec[sec].append(_loft(st))
                    # Gleaming burnished-silver edge wires + delicate silver spine rib along each pearl teardrop clasp!
                    r_rim = [0.011] * len(rim_l)
                    r_mid = [0.012 * (0.65 + 0.45 * sin(pi * i / (len(mid_pts) - 1))) for i in range(len(mid_pts))]
                    clasp_silver_sec[sec].append(
                        _silver_cord(rim_l, rim_n, r_rim, sides=6, flute_amp=0.02, twist_rate=5.0, proud_bias=0.32)
                    )
                    clasp_silver_sec[sec].append(
                        _silver_cord(rim_r, rim_n, r_rim, sides=6, flute_amp=0.02, twist_rate=5.0, proud_bias=0.32)
                    )
                    clasp_silver_sec[sec].append(
                        _silver_cord(mid_pts, rim_n, r_mid, sides=6, flute_amp=0.02, twist_rate=5.0, proud_bias=0.35)
                    )

    for sec in ('stern', 'mid', 'bow'):
        _make_trim_obj(K, f'gw_filigree_edges_{sec}_silver', *_join(edge_by_sec[sec]),
                       'gw_silver', smooth=True, tag='filigree')
        _make_trim_obj(K, f'gw_filigree_clasps_{sec}_pearl', *_join(clasp_pearl_sec[sec]),
                       'gw_pearl', smooth=True, tag='filigree')
        _make_trim_obj(K, f'gw_filigree_clasps_{sec}_silver', *_join(clasp_silver_sec[sec]),
                       'gw_silver', smooth=True, tag='filigree')


# --------------------------------------------------------------- B. Leaded cathedral stained-glass mullion tracery
def _build_stained_glass_mullions(K, pod_surfs, yp, keepouts):
    """Flowing Art-Nouveau / cathedral silver-lead mullions hugging the recessed glowing mosaic core.

    Samples strictly inside the open glass cove and tucks both ends horizontally into the inner base wall
    of the bordering pearl canes (zero awkward climb-up kicks onto the cane lip!), creating true curved
    cathedral ogive / vesica-piscis stained-glass leading.
    """
    mullions_by_sec = {'stern': [], 'mid': [], 'bow': []}

    sec_spans = (
        ('stern', -5.45, -4.46),
        ('mid',   -4.24,  3.94),
    )

    def blocked(x, pt, side):
        if _near_bridge_root(x, pt, side, yp):
            return True
        for kp, kr in keepouts:
            if (pt - kp).length < kr:
                return True
        return False

    def glass_pt(surf, x, yc, a, sq):
        """Sample point & smooth radial-blended normal on the recessed stained-glass cove."""
        loc, nrm = surf.pod_hit(x, yc, a, squash=sq)
        if loc is None:
            return None, None
        d_rad = Vector((0.0, cos(a), sq * sin(a))).normalized()
        return loc, (nrm * 0.55 + d_rad * 0.45).normalized()

    def build_ogive_arc(surf, yc, k, side, x_root, x_apex, *, half_steps=11, radius=0.0135):
        """Build one smooth S-curved cathedral lancet arch across the glass cove, tucking smoothly into both cane walls."""
        pts_l, nrms_l = [], []
        pts_r, nrms_r = [], []
        for j in range(half_steps + 1):
            u = j / half_steps
            # Graceful cathedral lancet / ogive curve: broad sweeping shoulder near cane walls, tangent merge into spine!
            ux = sin(0.5 * pi * u) ** 0.92
            ua = 0.5 - 0.5 * cos(pi * (u ** 0.90))
            xx = x_root + (x_apex - x_root) * ux
            e1_u, e2_u, span_u, am_u = _cove_edges(xx, k, side)
            if span_u < 0.05:
                continue
            # Keep glass samples strictly inside the glass cove (margin 0.018 rad from lip wall so ray never jumps up!)
            m_edge = min(0.022, span_u * 0.14)
            a_l = (e1_u + m_edge) + (am_u - (e1_u + m_edge)) * ua
            a_r = (e2_u - m_edge) + (am_u - (e2_u - m_edge)) * ua
            sq = _pod_squash(xx)
            pl, nl = glass_pt(surf, xx, yc, a_l, sq)
            pr, nr = glass_pt(surf, xx, yc, a_r, sq)
            if pl is not None:
                pts_l.append((xx, a_l, pl, nl, sq))
            if pr is not None:
                pts_r.append((xx, a_r, pr, nr, sq))

        if len(pts_l) < 5 or len(pts_r) < 5:
            return None

        # Tuck both starting ends cleanly sideways into the inner pearl cane wall AT GLASS DEPTH (zero upward jump!).
        def tuck_anchor(item, dir_ang):
            xx, aa, pt, nrm, sq = item
            # Circumferential tangent around pod at (xx, aa)
            t_ang = Vector((0.0, -sin(aa), sq * cos(aa))).normalized()
            # Push 0.065 laterally into the raised pearl cane wall and 0.014 gently inward so it seats invisibly inside pearl!
            return pt + t_ang * (dir_ang * 0.068) - nrm * 0.012, nrm

        p_l0, n_l0 = tuck_anchor(pts_l[0], -1.0)
        p_r0, n_r0 = tuck_anchor(pts_r[0], 1.0)

        # Assemble continuous curve: tucked left root -> left glass sweep -> apex -> right glass sweep -> tucked right root.
        all_pts = [p_l0] + [it[2] for it in pts_l] + [it[2] for it in reversed(pts_r[:-1])] + [p_r0]
        all_nrms = [n_l0] + [it[3] for it in pts_l] + [it[3] for it in reversed(pts_r[:-1])] + [n_r0]
        # Smooth only the interior glass points so tucked anchors stay buried cleanly inside the cane walls.
        sm = _smooth_pts(all_pts[1:-1], passes=2)
        all_pts = [all_pts[0]] + sm + [all_pts[-1]]
        m_a = len(all_pts)
        rads = [radius * (0.88 + 0.20 * sin(pi * i / (m_a - 1))) for i in range(m_a)]
        return _silver_cord(all_pts, all_nrms, rads, sides=6, flute_amp=0.02, twist_rate=4.0,
                            proud_bias=0.28, taper_ends=False)

    for side in (1, -1):
        surf = pod_surfs[side]
        yc = side * yp
        for sec, xa, xb in sec_spans:
            dx = 0.08
            n_st = max(12, int(round((xb - xa) / dx)))
            xs = [xa + (xb - xa) * i / n_st for i in range(n_st + 1)]

            for k in range(11):
                runs = []
                cur = []
                for x in xs:
                    e1, e2, span, a_mid = _cove_edges(x, k, side)
                    if span < 0.11:
                        if len(cur) >= 6:
                            runs.append(cur)
                        cur = []
                        continue
                    sq = _pod_squash(x)
                    loc, nrm = glass_pt(surf, x, yc, a_mid, sq)
                    if loc is None or blocked(x, loc, side):
                        if len(cur) >= 6:
                            runs.append(cur)
                        cur = []
                        continue
                    cur.append((x, e1, e2, span, a_mid, loc, nrm, sq))
                if len(cur) >= 6:
                    runs.append(cur)

                for run in runs:
                    x_start, x_end = run[0][0], run[-1][0]
                    if x_end - x_start < 0.48:
                        continue

                    # 1. Graceful curved Art-Nouveau / cathedral ogive lancet mullions FIRST so we know exact span!
                    arch_pitch = 0.68
                    n_arches = max(1, int((x_end - x_start - 0.14) / arch_pitch))
                    sp_lo, sp_hi = 1e9, -1e9
                    made_arches = 0
                    for ai in range(n_arches):
                        x_root = x_start + (ai + 0.45) * ((x_end - x_start - 0.14) / max(1, n_arches))
                        sweep = min(0.46, max(0.22, (x_end - x_root) * 0.72))
                        x_apex = min(xb - 0.04, x_root + sweep)
                        if x_apex - x_root < 0.18:
                            continue
                        _, _, span_r, _ = _cove_edges(x_root, k, side)
                        if span_r < 0.13:
                            continue
                        arc = build_ogive_arc(surf, yc, k, side, x_root, x_apex, half_steps=10, radius=0.014)
                        if arc is not None:
                            mullions_by_sec[sec].append(arc)
                            sp_lo = min(sp_lo, x_root)
                            sp_hi = max(sp_hi, x_apex)
                            made_arches += 1

                        # 2. Opposing curved petal arch forming graceful vesica-piscis / rose-leaf leaded glass panes!
                        if sec == 'mid' and span_r >= 0.19 and (x_root - 0.28) >= xa + 0.04:
                            x_tail = max(xa + 0.04, x_root - 0.28)
                            sub_arc = build_ogive_arc(surf, yc, k, side, x_root, x_tail, half_steps=8, radius=0.0115)
                            if sub_arc is not None:
                                mullions_by_sec[sec].append(sub_arc)
                                sp_lo = min(sp_lo, x_tail)

                    # 3. Flowing central silver-lead spine vein strictly linking the arched tracery (zero bare whiskers!).
                    if made_arches > 0 and sp_hi - sp_lo >= 0.22:
                        spine_pts, spine_nrms = [], []
                        x_ext0 = max(xa, sp_lo - 0.04)
                        x_ext1 = min(xb, sp_hi + 0.04)
                        m_sp = max(10, int(round((x_ext1 - x_ext0) / 0.085)))
                        for i in range(m_sp + 1):
                            x = x_ext0 + (x_ext1 - x_ext0) * i / m_sp
                            _, _, _, am = _cove_edges(x, k, side)
                            loc, nrm = glass_pt(surf, x, yc, am, _pod_squash(x))
                            if loc is not None:
                                spine_pts.append(loc)
                                spine_nrms.append(nrm)
                        if len(spine_pts) >= 5:
                            spine_pts = _smooth_pts(spine_pts, passes=3)
                            m = len(spine_pts)
                            rads = [0.0155 * (0.85 + 0.22 * sin(pi * i / (m - 1))) for i in range(m)]
                            mullions_by_sec[sec].append(
                                _silver_cord(spine_pts, spine_nrms, rads, sides=6, flute_amp=0.02,
                                             twist_rate=4.0, proud_bias=0.30, taper_ends=True)
                            )

    for sec in ('stern', 'mid', 'bow'):
        if mullions_by_sec[sec]:
            _make_trim_obj(K, f'gw_mullions_{sec}_silver', *_join(mullions_by_sec[sec]),
                           'gw_silver', smooth=True, tag='mullions')


# ----------------------------------------------------------- C. Integrated rose-cut crystal lenses in petal calyxes
def _build_petal_lens(surf, center, n_out, tangent_dir, rx, ry, lens_h, *, tail_len=0.44, lead_len=0.38):
    """Build one organically integrated rose-cut faceted amethyst crystal lens cradled in a blown-pearl & silver calyx.

    Zero stuck-on flat discs: twin swept blown-pearl petal lips rise organically out of the surrounding hull canes,
    embrace the faceted amethyst stone, and taper cleanly fore & aft into gleaming burnished-silver tendrils.
    """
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

    # 1. Twin sweeping blown-pearl calyx petals embracing both flanks of the rose-cut amethyst stone!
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

    # 2. Delicate inner silver bezel collar + 4 fine jewel prongs embracing the rose-cut amethyst stone!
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

    # 3. Deep faceted rose-cut amethyst optical crystal stone (gw_prism_lens: rich jewel facets, zero white blowout!).
    gem_center = center + n * (z_seat + lens_h * 0.16)
    gem_parts.append(_rose_cut_lens(gem_center, n, u, rx, ry, lens_h, back_depth=0.055, sides=10))
    return pearl_parts, silver_parts, gem_parts


def _build_focal_lenses(K, pod_surfs, fwd_bridge_surf, yp):
    """Place rose-cut faceted amethyst crystal lenses strictly at bilaterally symmetric focal convergences.

    1. Forward prow crown brow jewels (bow compartment, x = +4.65, dorsal crown on both pods).
    2. Twin stern drive-collar crown jewels (stern compartment, x = -5.42, dorsal crown on both pods).
    3. Forward bridge shoulder alignment jewels (mid compartment, x = +2.00, y = +/-0.90 flanking O1).
    """
    keepouts = []
    by_sec = {
        sec: {'gw_pearl': [], 'gw_silver': [], 'gw_prism_lens': []}
        for sec in ('stern', 'mid', 'bow')
    }

    # 1. Forward prow crown brow jewels (where spiraling canes gather into the bow lance throat!).
    for side in (1, -1):
        surf = pod_surfs[side]
        yc = side * yp
        sq = _pod_squash(4.65)
        loc, nrm = surf.pod_hit(4.65, yc, pi * 0.5, squash=sq)
        if loc is not None:
            n_use = (nrm * 0.65 + Vector((0.22, 0.0, 0.97)).normalized() * 0.35).normalized()
            pp, sp, gp = _build_petal_lens(
                surf, loc, n_use, (1.0, 0.0, 0.0), rx=0.148, ry=0.094, lens_h=0.062,
                tail_len=0.38, lead_len=0.46
            )
            by_sec['bow']['gw_pearl'].extend(pp)
            by_sec['bow']['gw_silver'].extend(sp)
            by_sec['bow']['gw_prism_lens'].extend(gp)
            keepouts.append((loc, 0.44))

    # 2. Twin stern drive-collar crown jewels (where aft canes gather into the stern drive optic!).
    for side in (1, -1):
        surf = pod_surfs[side]
        yc = side * yp
        sq = _pod_squash(-5.42)
        loc, nrm = surf.pod_hit(-5.42, yc, pi * 0.5, squash=sq)
        if loc is not None:
            n_use = (nrm * 0.65 + Vector((-0.18, 0.0, 0.98)).normalized() * 0.35).normalized()
            pp, sp, gp = _build_petal_lens(
                surf, loc, n_use, (-1.0, 0.0, 0.0), rx=0.135, ry=0.090, lens_h=0.058,
                tail_len=0.34, lead_len=0.36
            )
            by_sec['stern']['gw_pearl'].extend(pp)
            by_sec['stern']['gw_silver'].extend(sp)
            by_sec['stern']['gw_prism_lens'].extend(gp)
            keepouts.append((loc, 0.40))

    # 3. Forward bridge shoulder alignment jewels flanking O1_crown (strictly clear of O1 360-deg turning radius!).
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

    for sec in ('stern', 'mid', 'bow'):
        _make_trim_obj(K, f'gw_lenses_{sec}_pearl', *_join(by_sec[sec]['gw_pearl']),
                       'gw_pearl', smooth=True, tag='lenses')
        _make_trim_obj(K, f'gw_lenses_{sec}_silver', *_join(by_sec[sec]['gw_silver']),
                       'gw_silver', smooth=True, tag='lenses')
        if by_sec[sec]['gw_prism_lens']:
            _make_trim_obj(K, f'gw_lenses_{sec}_prism', *_join(by_sec[sec]['gw_prism_lens']),
                           'gw_prism_lens', smooth=False, tag='lenses')
    return keepouts


# ---------------------------------------------- D1. Soaring swept blown-pearl & silver cathedral observatory arch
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

    # 1. Flowing blown-pearl saddle canopy base hugging the aft bridge crown seamlessly!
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

    # 2. Soaring twin blown-pearl cathedral canopy ribs arching gracefully OVER the aft bridge crown!
    # Smooth 56-segment sweep (zero polygonal faceting or bumpy beading!) arching up to z ~ cz + 0.40
    # (remains well clear of O1's aft firing cone!) and converging cleanly to a pointed gothic apex.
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
            # Soaring pointed gothic-leaf vault profile: tall smooth haunches converging into a poised crown!
            rise = arch_height * (sin(0.5 * pi * arch_u) ** 1.18)
            # Sleek fore/aft mandorla flare around the centerpiece, drawing gracefully together at the apex.
            flare_x = x_bow_sgn * 0.112 * (sin(pi * t) ** 1.05) * (1.0 - 0.64 * (arch_u ** 2.0))
            p_c = Vector((bp.x + flare_x, yy, bp.z - 0.032 + rise))

            # Knife-edged blown-pearl cathedral rib section (sculptural, refined, never blocky).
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

        # Mirror-smooth burnished-silver filigree crest & soffit rails hugging both edges of each soaring pearl arch!
        r_up = [0.0135 * (0.85 + 0.22 * sin(pi * i / n_a)) for i in range(n_a + 1)]
        r_lo = [0.0105 * (0.85 + 0.22 * sin(pi * i / n_a)) for i in range(n_a + 1)]
        silver_parts.append(_silver_cord(up_edge, e_nrm, r_up, sides=8, flute_amp=0.02, twist_rate=4.0, proud_bias=0.28))
        silver_parts.append(_silver_cord(lo_edge, [Vector((0.0, 0.0, -1.0))] * (n_a + 1), r_lo,
                                         sides=8, flute_amp=0.02, twist_rate=4.0, proud_bias=0.22))

    # 3. Delicate curved silver cathedral-tracery ribs linking the soaring vault into the bridge saddle!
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

    # 4. Graceful sculpted silver lancet finial crowning the pointed zenith of the observatory arch!
    z_zen = cz - 0.032 + arch_height
    silver_parts.append(_loft([
        [(cx + 0.048 * cos(i * tau / 10), 0.028 * sin(i * tau / 10), z_zen - 0.030) for i in range(10)],
        [(cx + 0.044 * cos(i * tau / 10), 0.032 * sin(i * tau / 10), z_zen + 0.018) for i in range(10)],
        [(cx + 0.018 * cos(i * tau / 10), 0.016 * sin(i * tau / 10), z_zen + 0.068) for i in range(10)],
        [(cx + 0.003 * cos(i * tau / 10), 0.003 * sin(i * tau / 10), z_zen + 0.112) for i in range(10)],
    ]))

    # 5. Hero faceted royal-amethyst rose-cut crystal prism centerpiece cradled in 6 sculpted blown-pearl lotus petals!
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

    # Hero royal-amethyst rose-cut centerpiece (gw_prism_lens: rich dark violet facets catching specular light!)
    gem_parts.append(_rose_cut_lens((cx, 0.0, z_seat + 0.026), (0.0, 0.0, 1.0), (1.0, 0.0, 0.0),
                                    rx_g, ry_g, h_g, back_depth=0.055, sides=12))
    # 6 tiny luminous seafoam stored-light jewel beads nestled delicately between the 6 lotus petals!
    for k in range(6):
        a = (k + 0.5) * tau / 6.0
        ux, uy = cos(a), sin(a)
        gx, gy = cx + rx_g * 0.96 * ux, ry_g * 0.96 * uy
        n_gem = Vector((ux * 0.52, uy * 0.52, 0.85)).normalized()
        light_parts.append(_rose_cut_lens((gx, gy, z_seat + 0.028), n_gem, (-uy, ux, 0.0),
                                          0.026, 0.022, 0.040, back_depth=0.048, sides=8))
    # Delicate faceted seafoam stored-light drop prism anchored inside the soaring zenith crown finial!
    light_parts.append(_rose_cut_lens((cx, 0.0, z_zen - 0.016), (0.0, 0.0, -1.0), (1.0, 0.0, 0.0),
                                      0.024, 0.030, 0.048, back_depth=0.044, sides=8))

    # 6. Sleek continuous silver edge filigree rails sweeping along BOTH forward & aft bridge shoulders!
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


# ----------------------------- D2. Cane-aligned flowing tulip-calyx bow lance-throat & stern drive-dome crowns
def _build_tulip_calyx_crown(surf, x_c, yc, side, dir_sweep, *, petal_len=0.72, petal_h=0.030, keepouts=()):
    """Build 11 cane-aligned longitudinal blown-pearl & silver tulip-calyx petals at a pod taper transition.

    ZERO perpendicular belt or industrial clamp band: every sculpted blown-pearl petal and gleaming silver
    chevron tendril aligns 1-to-1 with the exact 11 helical canes converging onto the bow lance barrel or
    stern drive dome, reading like an artisan blown-glass tulip calyx pulled directly out of the hull canes.
    """
    pearl_parts, silver_parts = [], []

    def is_near_lens(pt):
        for kp, kr in keepouts:
            if (pt - kp).length < kr * 0.72:
                return True
        return False

    for k in range(11):
        # Sample along the exact helical path of cane `k` starting from `x_c` and sweeping longitudinally!
        # Alternate slightly longer and shorter tulip calyx petals for organic floral rhythm.
        plen = petal_len * (1.06 if k % 2 == 0 else 0.84)
        n_st = 14
        st = []
        edge_l, edge_r, mid_s, nrm_s = [], [], [], []
        valid = True
        for i in range(n_st + 1):
            u = i / n_st  # 0 = merged neck root, 1 = graceful pointed lancet petal tip along cane
            xx = x_c + dir_sweep * (plen * (u - 0.18))
            # Stay strictly inside compartment (never approach break seams B1=-4.35, B2=+4.05!).
            if (x_c > 0.0 and xx < 4.14) or (x_c < 0.0 and xx > -4.44):
                valid = False
                break
            c_k, w_k = _cane_geom(xx, k, side)
            sq = _pod_squash(xx)
            loc, nrm = surf.pod_hit(xx, yc, c_k, squash=sq)
            if loc is None or (i < 5 and is_near_lens(loc)):
                valid = False
                break
            d_rad = Vector((0.0, cos(c_k), sq * sin(c_k))).normalized()
            pn = (nrm * 0.50 + d_rad * 0.50).normalized()
            t_ang = Vector((0.0, -sin(c_k), sq * cos(c_k))).normalized()
            # Sleek tapered blown-pearl petal width hugging the cane crest!
            wf = sin(pi * (u ** 0.72)) ** 0.80
            hw = max(0.005, 0.072 * wf)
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


def _build_bow_stern_cuffs(K, pod_surfs, yp, keepouts):
    """Build cane-aligned flowing blown-pearl & silver tulip-calyx crowns at bow lance throats & stern drive domes."""
    # Bow lance throat: starts near x=+4.92 and sweeps gracefully aft into fused throat (strictly in [4.16, 5.06]).
    # Stern drive crown: starts near x=-5.78 and sweeps gracefully forward onto stern dome (strictly in [-5.90, -5.06]).
    specs = (
        ('bow',    4.92, -1.0, 0.66, 0.028),
        ('stern', -5.78,  1.0, 0.64, 0.028),
    )
    for sec, xc, dir_sw, plen, h_out in specs:
        p_all, s_all = [], []
        for side in (1, -1):
            pp, sp = _build_tulip_calyx_crown(
                pod_surfs[side], xc, side * yp, side, dir_sw,
                petal_len=plen, petal_h=h_out, keepouts=keepouts
            )
            p_all.extend(pp)
            s_all.extend(sp)
        _make_trim_obj(K, f'gw_cuffs_{sec}_pearl', *_join(p_all), 'gw_pearl', smooth=True, tag='cuffs')
        _make_trim_obj(K, f'gw_cuffs_{sec}_silver', *_join(s_all), 'gw_silver', smooth=True, tag='cuffs')


# ---------------------------------------------------------------------------------------------------------- public entry
def apply(K, *, yp=1.72, bridges=(-2.7, 2.2)):
    """Fit the lore-integrated Glasswrights v2 blown-glass, leaded stained-glass, and rose-cut crystal 3D trim suite."""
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

    # Place deliberate symmetric focal rose-cut amethyst lenses first so ribbon edging & mullions flow around them.
    keepouts = _build_focal_lenses(K, pod_surfs, fwd_surf, yp)
    _build_ribbon_filigree(K, pod_surfs, yp, keepouts)
    _build_stained_glass_mullions(K, pod_surfs, yp, keepouts)
    _build_bridge_observatory_arch(K, aft_surf, fwd_surf, bridges)
    _build_bow_stern_cuffs(K, pod_surfs, yp, keepouts)

    K.change(
        'Lore-integrated Glasswrights 3D trim (v2): continuous burnished-silver cane-edge leading and blown-pearl '
        'cusp clasps, smooth Art-Nouveau leaded cathedral stained-glass mullion tracery inside open mosaic coves, '
        'rose-cut faceted amethyst crystal lenses in flowing pearl-and-silver petal calyxes at symmetric focal '
        'convergences, soaring blown-pearl cathedral bridge observatory arch over a hero amethyst rose-cut prism '
        'with seafoam stored-light accents, and cane-aligned tulip-calyx bow/stern filigree crowns',
        'Issue 2916 R2 v2: 100% Glasswrights blown glass, stained-glass leading, and cut crystal (README.md, R192, R196, R337).',
    )
    return [o for o in K.coll.objects if o.get('gw_trim')]
