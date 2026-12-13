# Eclipse (deathless) sculptural 3D identity and trim kit (Issue #2916 R2).
# Raises Eclipse hull trim to Sunward #2910's full sculptural 3D craftsmanship bar on top of Gatehouse plating (#3374),
# ZC-H2 Split-Arch magnetic couplers (#3518), and EW-1 teardrop weapon hoods (#3495), while staying 100% Eclipse-authentic:
#   - Strictly faceted obsidian-violet architectural precision (eobs + etrim + esmoke, ZERO Sunward motifs)
#   - Strictly R372 violet-only emission (corona / lens, ZERO gold, orange, amber, warm yellow, or green)
#   - Every trim piece is a watertight closed manifold solid (non_manifold == 0, zero_faces == 0) seated solidly into its
#     host hull surface (grp='hull' so it tears cleanly with plating) with local ps_frame grain for stage 5 bakes.
#
# Public builders used by Eclipse build sheets:
#   ensure_materials()        create esmoke, etrim, eobs review PBR materials without touching kit.py
#   glass_band(K, ...)        deeply recessed beveled smoked-glass architectural viewband with cantilevered brow hood,
#                             stepped sill bolster, mitered end cheeks, dark throat reveal, and angled geometric mullions
#   edge_light(K, ...)        restrained hairline violet corona tucked cleanly under the viewband brow lip
#   ports(K, ...)             sleek recessed chamfered-lozenge violet bay ports framed in satin etrim bezels
#   crown_ridge(K, ...)       sculpted segmented obsidian-violet dorsal crown spine + metallic base & crest inlays
#   outer_rim_bevel(K, ...)   beveled armored curb rail framing the outer rim corona channel and Gatehouse crown plates
#   ring_tip_cap(K, ...)      faceted obsidian-violet + metallic collar prow/stern end-caps on open crescent ring tips
#   step_collar(K, ...)       3-tier faceted metallic & obsidian transition collar wrapping octagonal hull/neck steps
#   seam_bevel_rail(K, ...)   chamfered satin dark-violet metallic trim rail with mitered tapered end-caps
#   spine_collar_trim(K, ...) dual-bevel machined clamp bands upgrading plain octagonal spine collars
#   stern_crest_monolith(...) signature sculpted Eclipse split-diamond faceted monolith dorsal crest vane
#   neck_crest_spine(...)     swept faceted dorsal keel crest bridging the spine-to-stern-block neck taper
#   surface_crown_ridge(...)  generalized segmented obsidian-violet crown spine along any curved 3D surface polyline
#   bevel_curb_rail(...)      generalized faceted obsidian + satin metallic armored curb rail along any 3D surface
#   ring_step_collar(...)     generalized 3-tier obsidian + satin metallic collar wrapping any closed hull cross-section
#   prow_collar_cuff(...)     sculpted faceted obsidian + metallic chevron armor cuff hugging blade/horn/mandible tips
import math

import bmesh
import bpy
from mathutils import Vector

# World-unit proportions at Eclipse cruiser scale (E12 is 14.5 units long).
GLASS = dict(
    h=0.118,          # recessed smoked-glass channel height (tall enough to read cleanly with mullions)
    t=0.014,          # glass outer face proud of hull wall (recessed deep behind +0.062 brow hood)
    sink=0.022,       # buried root depth into outer hull wall for rock-solid contact
    brow_h=0.046,     # cantilevered upper brow hood height
    brow_t=0.062,     # cantilevered upper brow overhang projection
    sill_h=0.038,     # stepped lower sill bolster height
    sill_t=0.050,     # lower sill projection
    lip=0.012,        # kept for compatibility with callers referencing GLASS['lip']
    lip_t=0.062,      # kept for compatibility
)
EDGE = dict(w=0.010, t=0.008)
PORT = dict(w=0.125, h=0.026, bezel=0.011, t=0.010, r=0.012, n=12)

# Preview material specs matching tools/blender/kits/eclipse/stack.py zones (kit.py stays untouched).
SMOKE_RGB = (0.010, 0.006, 0.018)
TRIM_SPECS = {
    'esmoke': dict(rgb=SMOKE_RGB, rough=0.07, metal=0.04),
    'etrim':  dict(rgb=(0.078, 0.064, 0.118), rough=0.21, metal=0.90),
    'eobs':   dict(rgb=(0.018, 0.013, 0.032), rough=0.22, metal=0.40),
}


def _glow_preview_specs():
    """R372 violet-only unbaked preview emitter specs sourced from eclipse/stack.py faction_look().

    Overrides build_sheets/kit.py's legacy green preview MATS in bpy.data.materials while keeping exact
    material names ('corona', 'lens', 'ecore') so Stage 5 paint-stack routing stays 100% identical.
    """
    rim = (0.60, 0.30, 1.00)
    dmg = (0.72, 0.50, 1.00)
    try:
        from eclipse import stack as _estack
        fl = _estack.faction_look() or {}
        if fl.get('death', {}).get('rim'):
            rim = tuple(float(c) for c in fl['death']['rim'][:3])
        if fl.get('damage_glow'):
            dmg = tuple(float(c) for c in fl['damage_glow'][:3])
    except Exception:
        pass
    return {
        'corona': dict(rgb=rim, em=0.7, rough=0.25),
        'lens':   dict(rgb=(0.58, 0.22, 1.00), em=1.2, rough=0.14),
        'ecore':  dict(rgb=dmg, em=1.4, rough=0.20),
    }


def ensure_materials():
    """Ensure Eclipse trim and R372 violet emitter preview materials exist in bpy.data.materials without touching kit.py."""
    mats = {}
    for name, spec in TRIM_SPECS.items():
        m = bpy.data.materials.get(name)
        if m is None:
            m = bpy.data.materials.new(name)
            m.use_nodes = True
        b = m.node_tree.nodes.get('Principled BSDF') if m.use_nodes else None
        if b is not None:
            b.inputs['Base Color'].default_value = (*spec['rgb'], 1.0)
            b.inputs['Roughness'].default_value = spec['rough']
            b.inputs['Metallic'].default_value = spec['metal']
            b.inputs['Emission Strength'].default_value = 0.0
        m.diffuse_color = (*spec['rgb'], 1.0)
        mats[name] = m
    for name, spec in _glow_preview_specs().items():
        m = bpy.data.materials.get(name)
        if m is None:
            m = bpy.data.materials.new(name)
            m.use_nodes = True
        b = m.node_tree.nodes.get('Principled BSDF') if m.use_nodes else None
        if b is not None:
            b.inputs['Base Color'].default_value = (*spec['rgb'], 1.0)
            b.inputs['Roughness'].default_value = spec['rough']
            b.inputs['Metallic'].default_value = 0.0
            b.inputs['Emission Color'].default_value = (*spec['rgb'], 1.0)
            b.inputs['Emission Strength'].default_value = spec['em']
        m.diffuse_color = (*spec['rgb'], 1.0)
        mats[name] = m
    return mats


def smoke_material():
    """Return the sheet's review material for smoked glass (esmoke zone in eclipse/stack.py)."""
    return ensure_materials()['esmoke']


def _join_vfs(parts):
    V, F = [], []
    for vv, ff in parts:
        if not vv or not ff:
            continue
        off = len(V)
        V.extend(tuple(p) for p in vv)
        F.extend(tuple(idx + off for idx in f) for f in ff)
    return V, F


def _loft_closed(rings):
    """Build a watertight closed loft from a list of P-point station rings (P >= 3, len(rings) >= 2)."""
    if len(rings) < 2:
        return [], []
    p = len(rings[0])
    V = [tuple(q) for r in rings for q in r]
    F = [tuple(reversed(range(p)))]
    for i in range(len(rings) - 1):
        a, b = i * p, (i + 1) * p
        for j in range(p):
            jn = (j + 1) % p
            F.append((a + j, a + jn, b + jn, b + j))
    last = (len(rings) - 1) * p
    F.append(tuple(range(last, last + p)))
    return V, F


def _torus_closed(rings):
    """Build a watertight closed loop loft around a ring of P-point cross-sections."""
    n = len(rings)
    if n < 3:
        return [], []
    p = len(rings[0])
    V = [tuple(q) for r in rings for q in r]
    F = []
    for i in range(n):
        inext = (i + 1) % n
        a, b = i * p, inext * p
        for j in range(p):
            jn = (j + 1) % p
            F.append((a + j, b + j, b + jn, a + jn))
    return V, F


def _author_trim_frame(ob, length, domain='CORNER'):
    """Write local ps_frame (CORNER for machined ships, POINT for own_surface_finish ships like E15)
    so stage 5 Gatehouse finish brushes cleanly along the trim geometry."""
    me = ob.data
    if me.attributes.get('ps_frame') is not None:
        return
    L = max(float(length), 1.0)
    verts = me.vertices
    if not len(verts):
        return
    if domain == 'CORNER' and not len(me.loops):
        return
    cx = sum(v.co.x for v in verts) / len(verts)
    cy = sum(v.co.y for v in verts) / len(verts)
    cz = sum(v.co.z for v in verts) / len(verts)
    ex = max(v.co.x for v in verts) - min(v.co.x for v in verts)
    ey = max(v.co.y for v in verts) - min(v.co.y for v in verts)
    ez = max(v.co.z for v in verts) - min(v.co.z for v in verts)
    # Pick dominant local span as 'along' and cross perimeter as 'around'.
    axis = 0 if ex >= ey and ex >= ez else (1 if ey >= ez else 2)
    attr = me.attributes.new('ps_frame', 'FLOAT_VECTOR', domain)
    flat = []

    def _frame_vec(v):
        dx, dy, dz = v.x - cx, v.y - cy, v.z - cz
        if axis == 0:
            return (dx / L, math.hypot(dy, dz) / L, 1.0)
        if axis == 1:
            return (dy / L, math.hypot(dx, dz) / L, 1.0)
        return (dz / L, math.hypot(dx, dy) / L, 1.0)

    if domain == 'POINT':
        for v in verts:
            flat.extend(_frame_vec(v.co))
    else:
        for loop in me.loops:
            flat.extend(_frame_vec(verts[loop.vertex_index].co))
    attr.data.foreach_set('vector', flat)


def _make_trim_obj(K, name, V, F, mat_name, *, smooth=False, corona_gain=None, frame=True):
    """Create a watertight manifold hull trim mesh with outward normals and optional Gatehouse ps_frame."""
    ensure_materials()
    if not V or not F:
        return None
    ob = K._obj(name, V, F, mat_name, grp='hull', smooth=smooth)
    me = ob.data
    if len(me.polygons):
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        bm.to_mesh(me)
        bm.free()
        for poly in me.polygons:
            poly.use_smooth = smooth
        me.update()
    if frame and mat_name not in ('corona', 'lens', 'ecore', 'esmoke', 'dark'):
        domain = 'POINT' if getattr(K, 'own_surface_finish', False) else 'CORNER'
        _author_trim_frame(ob, getattr(K, 'length', 14.5), domain=domain)
    if corona_gain is not None:
        ob['corona_gain'] = float(corona_gain)
    return ob


def _sweep_profile(pts, nrms, ups, profile_un, *, taper_ends=0.0):
    """Sweep a closed 2D (du, dn) cross-section along stations (pts, nrms, ups).

    profile_un: list of (u_offset, n_offset) points forming a closed polygon.
    taper_ends: if > 0, adds beveled tapered end stations pulled inward along tangent by taper_ends.
    """
    pts = [Vector(p) for p in pts]
    nrms = [Vector(n).normalized() for n in nrms]
    ups = [Vector(u).normalized() for u in ups]
    n_st = len(pts)
    if n_st < 2:
        return [], []

    # Orthogonalize up against normal at every station for distortion-free bevels.
    o_ups = []
    for n, u in zip(nrms, ups):
        ou = u - n * u.dot(n)
        if ou.length < 1e-6:
            ou = n.orthogonal()
        o_ups.append(ou.normalized())

    def ring_at(p, n, u, scale_n=1.0, scale_u=1.0):
        u_mid = sum(q[0] for q in profile_un) / len(profile_un)
        n_min = min(q[1] for q in profile_un)
        out = []
        for du, dn in profile_un:
            du_s = u_mid + (du - u_mid) * scale_u
            dn_s = n_min + (dn - n_min) * scale_n if dn > n_min else dn
            out.append(p + u * du_s + n * dn_s)
        return out

    rings = []
    if taper_ends > 1e-4 and n_st >= 2:
        d0 = (pts[1] - pts[0])
        l0 = d0.length
        f0 = min(0.32, taper_ends / max(l0, 1e-4))
        p0_in = pts[0].lerp(pts[1], f0)
        n0_in = nrms[0].lerp(nrms[1], f0).normalized()
        u0_in = o_ups[0].lerp(o_ups[1], f0).normalized()

        d1 = (pts[-1] - pts[-2])
        l1 = d1.length
        f1 = min(0.32, taper_ends / max(l1, 1e-4))
        p1_in = pts[-1].lerp(pts[-2], f1)
        n1_in = nrms[-1].lerp(nrms[-2], f1).normalized()
        u1_in = o_ups[-1].lerp(o_ups[-2], f1).normalized()

        rings.append(ring_at(pts[0], nrms[0], o_ups[0], scale_n=0.38, scale_u=0.76))
        rings.append(ring_at(p0_in, n0_in, u0_in, scale_n=1.0, scale_u=1.0))
        for i in range(1, n_st - 1):
            rings.append(ring_at(pts[i], nrms[i], o_ups[i]))
        rings.append(ring_at(p1_in, n1_in, u1_in, scale_n=1.0, scale_u=1.0))
        rings.append(ring_at(pts[-1], nrms[-1], o_ups[-1], scale_n=0.38, scale_u=0.76))
    else:
        for p, n, u in zip(pts, nrms, o_ups):
            rings.append(ring_at(p, n, u))

    return _loft_closed(rings)


def _local_box(origin, ax_t, ax_u, ax_n, t0, t1, u0, u1, n0, n1, *, bev_t=0.0, bev_u=0.0):
    """Watertight chamfered architectural block in a local (ax_t, ax_u, ax_n) frame."""
    o = Vector(origin)
    bt = min(bev_t, (t1 - t0) * 0.32)
    bu = min(bev_u, (u1 - u0) * 0.32)

    def rect(ta, tb, ua, ub, nn):
        return [
            o + ax_t * ta + ax_u * ua + ax_n * nn,
            o + ax_t * tb + ax_u * ua + ax_n * nn,
            o + ax_t * tb + ax_u * ub + ax_n * nn,
            o + ax_t * ta + ax_u * ub + ax_n * nn,
        ]

    if bt > 1e-5 or bu > 1e-5:
        nm = n0 + (n1 - n0) * 0.70
        return _loft_closed([
            rect(t0, t1, u0, u1, n0),
            rect(t0, t1, u0, u1, nm),
            rect(t0 + bt, t1 - bt, u0 + bu, u1 - bu, n1),
        ])
    return _loft_closed([rect(t0, t1, u0, u1, n0), rect(t0, t1, u0, u1, n1)])


# ====================================================================================================
# 1. DEEPER BEVELED SMOKED-GLASS VIEWBANDS, ANGLED MULLIONS, HAIRLINE CORONA, RECESSED VIOLET PORTS
# ====================================================================================================
def _trim_endpoints(pts, nrms, ups, trim_dist):
    """Pull start and end of a polyline inward by trim_dist so viewbands stop cleanly inside ring tip caps."""
    P = [Vector(p) for p in pts]
    N = [Vector(n).normalized() for n in nrms]
    U = [Vector(u).normalized() for u in ups]
    if len(P) < 2 or trim_dist <= 1e-5:
        return P, N, U
    # Trim start
    d0 = (P[1] - P[0]).length
    if d0 > trim_dist * 1.4:
        f = trim_dist / d0
        P[0] = P[0].lerp(P[1], f)
        N[0] = N[0].lerp(N[1], f).normalized()
        U[0] = U[0].lerp(U[1], f).normalized()
    # Trim end
    d1 = (P[-1] - P[-2]).length
    if d1 > trim_dist * 1.4:
        f = trim_dist / d1
        P[-1] = P[-1].lerp(P[-2], f)
        N[-1] = N[-1].lerp(N[-2], f).normalized()
        U[-1] = U[-1].lerp(U[-2], f).normalized()
    return P, N, U


def glass_band(K, name, pts, nrms, ups, *, inset_ends=0.0, scale=1.0):
    """Build a deeply recessed architectural smoked-glass viewband with sculpted obsidian brow/sill hoods,
    burnished satin metallic trim rails, dark throat reveal, mitered end cheeks, and angled geometric mullions."""
    ensure_materials()
    P, N, U = _trim_endpoints(pts, nrms, ups, inset_ends)
    if len(P) < 2:
        return

    s = float(scale)
    g = GLASS['h'] * 0.5 * s        # recessed glass bay half-height
    gt = GLASS['t'] * s             # recessed glass outer face
    sk = GLASS['sink'] * s          # embedded root
    bh = GLASS['brow_h'] * s        # upper cantilevered brow hood height
    bt = GLASS['brow_t'] * s        # upper cantilevered brow overhang
    sh = GLASS['sill_h'] * s        # lower sill bolster height
    st = GLASS['sill_t'] * s        # lower sill projection

    # 1) Recessed glossy smoked-glass pane channel (esmoke) deeply sheltered behind brow, sill, and mullions.
    glass_prof = [(-g, -sk), (g, -sk), (g, gt), (-g, gt)]
    _make_trim_obj(K, name + '_glass', *_sweep_profile(P, N, U, glass_prof), 'esmoke', frame=False)

    # 2) Shadowed dark inner reveal framing upper & lower throat seats just inside the brow & sill.
    rev_parts = []
    rev_parts.append(_sweep_profile(P, N, U, [
        (g - 0.008 * s, -sk), (g + 0.006 * s, -sk),
        (g + 0.006 * s, bt * 0.56), (g - 0.008 * s, gt + 0.005 * s),
    ]))
    rev_parts.append(_sweep_profile(P, N, U, [
        (-g - 0.006 * s, -sk), (-g + 0.008 * s, -sk),
        (-g + 0.008 * s, gt + 0.005 * s), (-g - 0.006 * s, st * 0.54),
    ]))
    _make_trim_obj(K, name + '_reveal', *_join_vfs(rev_parts), 'dark', frame=False)

    # 3) Sculpted faceted obsidian-violet cantilevered upper brow hood, stepped lower sill bolster, and mitered end cheeks.
    brow_prof = [
        (g + 0.002 * s, -sk),
        (g + bh, -sk),
        (g + bh, bt * 0.42),
        (g + bh * 0.62, bt * 0.94),
        (g + bh * 0.16, bt),
        (g - 0.004 * s, bt * 0.84),
        (g + 0.002 * s, bt * 0.44),
    ]
    sill_prof = [
        (-g - sh, -sk),
        (-g - 0.002 * s, -sk),
        (-g - 0.002 * s, st * 0.48),
        (-g + 0.004 * s, st * 0.88),
        (-g - sh * 0.24, st),
        (-g - sh * 0.72, st * 0.88),
        (-g - sh, st * 0.36),
    ]
    obs_parts = [
        _sweep_profile(P, N, U, brow_prof),
        _sweep_profile(P, N, U, sill_prof),
    ]

    # Mitered obsidian end-cheek bulkheads uniting brow and sill at station 0 and station -1.
    trim_parts = []
    for end_idx in (0, -1):
        p_e = P[end_idx]
        n_e = N[end_idx]
        u_e = (U[end_idx] - n_e * U[end_idx].dot(n_e)).normalized()
        t_dir = (P[1] - P[0]).normalized() if end_idx == 0 else (P[-2] - P[-1]).normalized()
        t_dir = (t_dir - n_e * t_dir.dot(n_e)).normalized()
        obs_parts.append(_local_box(
            p_e, t_dir, u_e, n_e,
            -0.008 * s, 0.046 * s, -(g + sh * 0.88), g + bh * 0.88, -sk, bt * 0.88,
            bev_t=0.010 * s, bev_u=0.010 * s,
        ))
        trim_parts.append(_local_box(
            p_e, t_dir, u_e, n_e,
            0.002 * s, 0.036 * s, -(g + sh * 0.62), g + bh * 0.62, bt * 0.56, bt * 0.98,
            bev_t=0.008 * s, bev_u=0.008 * s,
        ))

    # 4) Burnished satin dark-violet metallic (etrim) bevel cornice on brow crown and sill nose.
    brow_trim_prof = [
        (g + bh * 0.24, bt * 0.64),
        (g + bh * 0.86, bt * 0.56),
        (g + bh * 0.70, bt + 0.008 * s),
        (g + bh * 0.34, bt + 0.008 * s),
    ]
    sill_trim_prof = [
        (-g - sh * 0.74, st * 0.58),
        (-g - sh * 0.14, st * 0.58),
        (-g - sh * 0.24, st + 0.007 * s),
        (-g - sh * 0.58, st + 0.006 * s),
    ]
    trim_parts.append(_sweep_profile(P, N, U, brow_trim_prof, taper_ends=0.032 * s))
    trim_parts.append(_sweep_profile(P, N, U, sill_trim_prof, taper_ends=0.032 * s))

    # 5) Angled geometric faceted mullion ribs dividing the smoked glass into sleek architectural bays.
    # Placed at every interior station i = 1 .. len(P) - 2, swept with subtle angular slant matching Eclipse faceting.
    for i in range(1, len(P) - 1):
        p_m = P[i]
        n_m = N[i]
        u_m = (U[i] - n_m * U[i].dot(n_m)).normalized()
        t_v = (P[i + 1] - P[i - 1])
        t_v = (t_v - n_m * t_v.dot(n_m)).normalized()
        # Ensure consistent bowward/sternward angular rake mirrored port vs starboard (tilt aft as we rise +u).
        slant_sgn = -1.0 if t_v.x >= 0.0 else 1.0
        slant = 0.022 * s * slant_sgn

        # 6-point faceted diamond mullion swept from lower sill up into upper brow hood.
        m_rings_obs = []
        m_rings_trim = []
        for frac, u_val, hw, n_front in (
            (0.0, -(g + sh * 0.55), 0.024 * s, st * 0.88),
            (0.18, -(g - 0.004 * s), 0.017 * s, bt * 0.80),
            (0.82, +(g - 0.004 * s), 0.017 * s, bt * 0.82),
            (1.0, +(g + bh * 0.55), 0.024 * s, bt * 0.90),
        ):
            t_shift = slant * (frac - 0.5)
            c = p_m + u_m * u_val + t_v * t_shift
            # Obsidian faceted mullion body (sunk behind glass into hull, tapering to sharp beveled front ridge)
            m_rings_obs.append([
                c - t_v * hw - n_m * (sk * 0.6),
                c + t_v * hw - n_m * (sk * 0.6),
                c + t_v * hw + n_m * (gt + 0.010 * s),
                c + t_v * (hw * 0.52) + n_m * n_front,
                c - t_v * (hw * 0.52) + n_m * n_front,
                c - t_v * hw + n_m * (gt + 0.010 * s),
            ])
            # Proud burnished etrim center bevel fin on each mullion catching crisp vertical specular highlights
            tw_f = hw * 0.44
            m_rings_trim.append([
                c - t_v * tw_f + n_m * (n_front - 0.014 * s),
                c + t_v * tw_f + n_m * (n_front - 0.014 * s),
                c + t_v * (tw_f * 0.45) + n_m * (n_front + 0.008 * s),
                c - t_v * (tw_f * 0.45) + n_m * (n_front + 0.008 * s),
            ])
        obs_parts.append(_loft_closed(m_rings_obs))
        trim_parts.append(_loft_closed(m_rings_trim))

    _make_trim_obj(K, name + '_hoods', *_join_vfs(obs_parts), 'eobs')
    _make_trim_obj(K, name + '_lips', *_join_vfs(trim_parts), 'etrim')


def edge_light(K, name, pts, nrms, ups, *, inset_ends=0.0, scale=1.0, corona_gain=0.74):
    """Restrained hairline violet corona tucked cleanly along the viewband's cantilevered brow visor lip."""
    ensure_materials()
    s = float(scale)
    P, N, U = _trim_endpoints(pts, nrms, ups, inset_ends + 0.045 * s)
    if len(P) < 2:
        return
    u_off = (GLASS['h'] * 0.5 + 0.010) * s
    n_off = GLASS['brow_t'] * 0.94 * s
    line_pts = []
    line_nrms = []
    for p, n, u in zip(P, N, U):
        ou = (u - n * u.dot(n)).normalized()
        line_pts.append(tuple(p + ou * u_off + n * n_off))
        line_nrms.append(tuple(n))
    ob = K.strip(name, line_pts, w=0.011 * s, t=0.009 * s, normals=line_nrms, m='corona', grp='hull')
    ob['corona_gain'] = float(corona_gain)
    return ob


def _lozenge_prism(c, t_v, u_v, n_v, hw, hh, ch, n0, n1):
    """Closed 8-sided chamfered lozenge/architectural window prism in local (t_v, u_v, n_v) frame."""
    ch = min(ch, hw * 0.42, hh * 0.42)
    pts2 = [
        (-hw + ch, -hh), (hw - ch, -hh), (hw, -hh + ch), (hw, hh - ch),
        (hw - ch, hh), (-hw + ch, hh), (-hw, hh - ch), (-hw, -hh + ch),
    ]
    r0 = [c + t_v * a + u_v * b + n_v * n0 for a, b in pts2]
    r1 = [c + t_v * (a * 0.92) + u_v * (b * 0.92) + n_v * n1 for a, b in pts2]
    return _loft_closed([r0, r1])


def ports(K, name, pts, nrms, tangents=None, ups=None, *, scale=1.0):
    """Sleek recessed chamfered-lozenge violet architectural bay ports framed in satin etrim bezels.

    Each lens is emitted as its own hull object so eclipse/stack.py draws per-port center-to-rim violet falloff.
    Deeply recessed inside the smoked-glass channel behind the brow hood and angled mullions (never running-light dots).
    """
    ensure_materials()
    s = float(scale)
    made = 0
    bez_parts = []
    gt = GLASS['t'] * s
    hw = PORT['w'] * 0.5 * s
    hh = PORT['h'] * 0.5 * s
    bz = PORT['bezel'] * s
    for i, (p, n) in enumerate(zip(pts, nrms)):
        p = Vector(p)
        n = Vector(n).normalized()
        u = Vector(ups[i]).normalized() if ups is not None else Vector((0.0, 0.0, 1.0))
        u = (u - n * u.dot(n)).normalized()
        if tangents is not None:
            t_v = Vector(tangents[i])
            t_v = (t_v - n * t_v.dot(n) - u * t_v.dot(u))
            t_v = t_v.normalized() if t_v.length > 1e-6 else u.cross(n).normalized()
        else:
            t_v = u.cross(n).normalized()
        # Beveled satin etrim outer frame bezel seated into the smoked glass backing
        bez_parts.append(_lozenge_prism(p, t_v, u, n, hw + bz, hh + bz * 0.85, 0.011 * s, gt - 0.010 * s, gt + 0.011 * s))
        # Recessed inner violet optical aperture lens (strictly R372 violet in stack.py)
        lv, lf = _lozenge_prism(p, t_v, u, n, hw, hh, 0.008 * s, gt - 0.004 * s, gt + 0.014 * s)
        ob = K._obj('%s_%d' % (name, i), lv, lf, 'lens', grp='hull')
        me = ob.data
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        bm.to_mesh(me)
        bm.free()
        me.update()
        made += 1
    if bez_parts:
        _make_trim_obj(K, name + '_bezels', *_join_vfs(bez_parts), 'etrim')
    return made


# ====================================================================================================
# 2. SCULPTED OBSIDIAN-VIOLET CROWN RIDGES, OUTER RIM BEVELS, AND FACETED RING-TIP END-CAPS
# ====================================================================================================
def crown_ridge(K, name, ring_pt_fn, side, t0, t1, zt, *,
                r_out=0.462, r_in=0.580, h=0.094, sink=0.026, segments=3, pad_deg=1.6):
    """Build a silhouette-breaking segmented obsidian-violet dorsal crown spine along a crescent arc's inner lip.

    Stays strictly at r in [r_out, r_in] so the central Gatehouse crown (r=0.12..0.45), recessed sglass bezel,
    breach anchors (r=0.30), outer corona line (r=0.02), and ZC-H2 ring-gap claws (r=0.08..0.44) remain 100% clear.
    """
    ensure_materials()
    ta = t0 + pad_deg
    tb = t1 - pad_deg
    if tb <= ta + 2.0:
        return
    r_mid = 0.5 * (r_out + r_in)
    hw_base = 0.5 * (r_in - r_out)
    n_base = max(6, int(round((tb - ta) / 3.2)))

    def arc_frame(t_deg):
        st = side * t_deg
        p_out = Vector((*ring_pt_fn(st, r_out), zt))
        p_in = Vector((*ring_pt_fn(st, r_in), zt))
        p_mid = 0.5 * (p_out + p_in)
        # rad points from outer (r_out) toward inner bay edge (r_in)
        rad = (p_in - p_out)
        r_len = rad.length
        rad = rad.normalized() if r_len > 1e-6 else Vector((0.0, -side, 0.0))
        return p_mid, rad, r_len * 0.5

    # 1) Continuous machined satin metallic (etrim) chamfered foundation plinth rail along the inner crown lip.
    plinth_rings = []
    ts_base = [ta + (tb - ta) * i / n_base for i in range(n_base + 1)]
    for i, t_deg in enumerate(ts_base):
        p_m, rad, hw = arc_frame(t_deg)
        end_k = 0.45 if i in (0, len(ts_base) - 1) else 1.0
        zh = 0.024 * end_k
        plinth_rings.append([
            p_m - rad * (hw * 1.04) - Vector((0, 0, sink)),
            p_m + rad * (hw * 0.98) - Vector((0, 0, sink)),
            p_m + rad * (hw * 0.96) + Vector((0, 0, zh * 0.65)),
            p_m + rad * (hw * 0.72) + Vector((0, 0, zh)),
            p_m - rad * (hw * 0.76) + Vector((0, 0, zh)),
            p_m - rad * (hw * 1.04) + Vector((0, 0, zh * 0.55)),
        ])
    trim_parts = [_loft_closed(plinth_rings)]

    # 2) Segmented sculpted faceted obsidian-violet dorsal spine crowns + burnished etrim ridge crest caps.
    obs_parts = []
    gap_deg = min(1.8, (tb - ta) * 0.055) if segments > 1 else 0.0
    seg_span = (tb - ta - gap_deg * (segments - 1)) / segments
    for si in range(segments):
        s0 = ta + si * (seg_span + gap_deg)
        s1 = s0 + seg_span
        if s1 <= s0 + 1.2:
            continue
        # Sharp angular faceted monolith profile: crisp 45-deg prow/stern chamfers, stepped crown plateau, central facet step.
        fracs = [0.0, 0.08, 0.14, 0.43, 0.50, 0.57, 0.86, 0.92, 1.0]
        h_mul = [0.22, 0.90, 1.00, 1.00, 1.12, 1.00, 1.00, 0.90, 0.22]
        w_mul = [0.60, 0.94, 1.00, 1.00, 1.04, 1.00, 1.00, 0.94, 0.60]
        seg_obs = []
        seg_cap = []
        for f, hm, wm in zip(fracs, h_mul, w_mul):
            t_deg = s0 + (s1 - s0) * f
            p_m, rad, hw = arc_frame(t_deg)
            hh = h * hm
            ww = hw * 0.88 * wm
            # Stepped sharp-faceted alien monolith armor crest: crisp chamfer shoulders, flat angled facets
            seg_obs.append([
                p_m - rad * (ww * 1.04) + Vector((0, 0, 0.004)),
                p_m + rad * (ww * 0.96) + Vector((0, 0, 0.004)),
                p_m + rad * (ww * 0.90) + Vector((0, 0, hh * 0.58)),
                p_m + rad * (ww * 0.44) + Vector((0, 0, hh)),
                p_m - rad * (ww * 0.30) + Vector((0, 0, hh * 0.96)),
                p_m - rad * (ww * 0.92) + Vector((0, 0, hh * 0.48)),
            ])
            # Burnished metallic spine cap rail crowning the faceted obsidian ridge
            cw = ww * 0.38
            seg_cap.append([
                p_m - rad * (cw * 0.95) + Vector((0, 0, hh * 0.82)),
                p_m + rad * (cw * 1.15) + Vector((0, 0, hh * 0.86)),
                p_m + rad * (cw * 0.58) + Vector((0, 0, hh + 0.017 * hm)),
                p_m - rad * (cw * 0.42) + Vector((0, 0, hh + 0.014 * hm)),
            ])
        obs_parts.append(_loft_closed(seg_obs))
        trim_parts.append(_loft_closed(seg_cap))

    # 3) Rhythmic faceted clamp gusset lugs at segment junctions tying the crown ridge into the Gatehouse deck.
    for si in range(1, segments):
        t_j = ta + si * seg_span + (si - 0.5) * gap_deg
        st = side * t_j
        p_j0 = Vector((*ring_pt_fn(st, r_out - 0.038), zt))
        p_j1 = Vector((*ring_pt_fn(st, r_in - 0.012), zt))
        rad = (p_j1 - p_j0).normalized()
        tang = (Vector((*ring_pt_fn(st + 0.6 * side, r_mid), zt)) - Vector((*ring_pt_fn(st - 0.6 * side, r_mid), zt))).normalized()
        c_lug = 0.5 * (p_j0 + p_j1)
        span_r = (p_j1 - p_j0).length * 0.5
        trim_parts.append(_local_box(
            c_lug, tang, rad, Vector((0, 0, 1)),
            -0.055, 0.055, -span_r, span_r, -sink * 0.7, 0.036,
            bev_t=0.016, bev_u=0.020,
        ))

    _make_trim_obj(K, name + '_obsidian', *_join_vfs(obs_parts), 'eobs')
    _make_trim_obj(K, name + '_trim', *_join_vfs(trim_parts), 'etrim')


def outer_rim_bevel(K, name, ring_pt_fn, side, t0, t1, zt, *,
                    r_lo=0.050, r_hi=0.110, h=0.038, sink=0.022, pad_lo=2.0, pad_hi=2.0):
    """Build a crisp beveled curb rail inboard of the outer rim corona line, creating a recessed armored channel."""
    ensure_materials()
    ta = t0 + pad_lo
    tb = t1 - pad_hi
    if tb <= ta + 2.0:
        return
    n_st = max(5, int(round((tb - ta) / 3.8)))
    ts = [ta + (tb - ta) * i / n_st for i in range(n_st + 1)]
    obs_rings = []
    trim_rings = []
    for i, t_deg in enumerate(ts):
        st = side * t_deg
        p_o = Vector((*ring_pt_fn(st, r_lo), zt))
        p_i = Vector((*ring_pt_fn(st, r_hi), zt))
        p_m = 0.5 * (p_o + p_i)
        rad = (p_i - p_o)
        hw = rad.length * 0.5
        rad = rad.normalized()
        end_k = 0.40 if i in (0, len(ts) - 1) else 1.0
        hh = h * end_k
        obs_rings.append([
            p_m - rad * hw - Vector((0, 0, sink)),
            p_m + rad * hw - Vector((0, 0, sink)),
            p_m + rad * (hw * 0.88) + Vector((0, 0, hh * 0.55)),
            p_m + rad * (hw * 0.25) + Vector((0, 0, hh)),
            p_m - rad * (hw * 0.55) + Vector((0, 0, hh)),
            p_m - rad * hw + Vector((0, 0, hh * 0.60)),
        ])
        trim_rings.append([
            p_m - rad * (hw * 0.62) + Vector((0, 0, hh * 0.72)),
            p_m + rad * (hw * 0.34) + Vector((0, 0, hh * 0.72)),
            p_m + rad * (hw * 0.14) + Vector((0, 0, hh + 0.008 * end_k)),
            p_m - rad * (hw * 0.42) + Vector((0, 0, hh + 0.008 * end_k)),
        ])
    _make_trim_obj(K, name + '_curb', *_loft_closed(obs_rings), 'eobs')
    _make_trim_obj(K, name + '_rail', *_loft_closed(trim_rings), 'etrim')


def ring_tip_cap(K, name, ring_pt_fn, side, t_tip, t_in, zb, zt, *, extend_deg=1.45, r_inner=0.595, lift_scale=1.0):
    """Build a sculpted faceted obsidian-violet + satin metallic prow/stern end-cap on a crescent ring tip."""
    ensure_materials()
    # Direction from interior t_in outward past t_tip
    sgn = 1.0 if t_tip > t_in else -1.0
    t_nose = t_tip + sgn * extend_deg
    t_mid = t_tip + sgn * (extend_deg * 0.45)
    ls = float(lift_scale)
    ri = float(r_inner)

    def cap_ring(t_deg, r_lo, r_hi, z_lo, z_hi, z_peak):
        st = side * t_deg
        p0 = Vector((*ring_pt_fn(st, r_lo), 0.0))
        p1 = Vector((*ring_pt_fn(st, r_hi), 0.0))
        p_m = 0.5 * (p0 + p1)
        rad = (p1 - p0)
        hw = rad.length * 0.5
        rad = rad.normalized()
        return [
            Vector((p0.x, p0.y, z_lo)),
            Vector((p1.x, p1.y, z_lo)),
            Vector((p1.x, p1.y, z_hi)),
            Vector((p_m.x + rad.x * hw * 0.40, p_m.y + rad.y * hw * 0.40, z_peak)),
            Vector((p_m.x - rad.x * hw * 0.45, p_m.y - rad.y * hw * 0.45, z_peak)),
            Vector((p0.x, p0.y, z_hi)),
        ]

    # 1) Sculpted obsidian-violet upper crown prow cap hugging the arc's top plate and tapering to a sharp faceted nose.
    obs_crown = _loft_closed([
        cap_ring(t_in,   -0.016, ri,         zt - 0.060, zt + 0.022 * ls, zt + 0.044 * ls),
        cap_ring(t_tip,  -0.022, ri + 0.003, zt - 0.068, zt + 0.032 * ls, zt + 0.058 * ls),
        cap_ring(t_mid,   0.015, ri * 0.915, zt - 0.056, zt + 0.020 * ls, zt + 0.040 * ls),
        cap_ring(t_nose,  0.110, ri * 0.705, zt - 0.026, zt - 0.004,      zt + 0.008 * ls),
    ])
    # 2) Outer wall armored chin & cheek nose cap closing the open bow/stern profile cleanly.
    obs_wall = _loft_closed([
        cap_ring(t_in,   -0.018, 0.115, zb - 0.006, zt - 0.010, zt + 0.004 * ls),
        cap_ring(t_tip,  -0.024, 0.125, zb - 0.010, zt - 0.005, zt + 0.012 * ls),
        cap_ring(t_mid,   0.008, 0.135, zb + 0.035, zt - 0.025, zt - 0.012),
        cap_ring(t_nose,  0.075, 0.155, zb + 0.115, zt - 0.085, zt - 0.070),
    ])
    _make_trim_obj(K, name + '_obsidian', *_join_vfs([obs_crown, obs_wall]), 'eobs')

    # 3) Burnished satin metallic (etrim) faceted chevron collar cuff framing the ring-tip join.
    t_c0 = t_in + sgn * 0.25
    t_c1 = t_tip - sgn * 0.20
    t_c2 = t_tip + sgn * (extend_deg * 0.30)
    trim_cuff = _loft_closed([
        cap_ring(t_c0, -0.024, ri + 0.007, zt - 0.052, zt + 0.034 * ls, zt + 0.056 * ls),
        cap_ring(t_c1, -0.028, ri + 0.011, zt - 0.056, zt + 0.040 * ls, zt + 0.066 * ls),
        cap_ring(t_c2,  0.004, ri * 0.955, zt - 0.042, zt + 0.028 * ls, zt + 0.048 * ls),
    ])
    trim_lip = _loft_closed([
        cap_ring(t_c0, -0.026, 0.045, zb + 0.010, zt - 0.030, zt - 0.018),
        cap_ring(t_c1, -0.030, 0.045, zb + 0.008, zt - 0.026, zt - 0.014),
        cap_ring(t_c2, -0.004, 0.068, zb + 0.040, zt - 0.046, zt - 0.034),
    ])
    _make_trim_obj(K, name + '_collar', *_join_vfs([trim_cuff, trim_lip]), 'etrim')


# ====================================================================================================
# 3. FACETED METALLIC TRIM BEVELS & SEGMENTED STEP COLLARS ALONG GATEHOUSE SEAMS / NECK TRANSITIONS
# ====================================================================================================
def _octa_ring_pts(x, hwp, hws, zb, zt, ct, cb, out=0.0):
    """8-point chamfered octagon cross-section at station x offset outward by `out`."""
    hp = hwp + out
    hs = hws + out
    zb_ = zb - out
    zt_ = zt + out
    ct_ = max(0.01, min(ct + out * 0.4, (zt_ - zb_) * 0.48, (hp + hs) * 0.48))
    cb_ = max(0.01, min(cb + out * 0.4, (zt_ - zb_) * 0.48, (hp + hs) * 0.48))
    return [
        Vector((x, hp, zt_ - ct_)),
        Vector((x, hp - ct_, zt_)),
        Vector((x, -hs + ct_, zt_)),
        Vector((x, -hs, zt_ - ct_)),
        Vector((x, -hs, zb_ + cb_)),
        Vector((x, -hs + cb_, zb_)),
        Vector((x, hp - cb_, zb_)),
        Vector((x, hp, zb_ + cb_)),
    ]


def _band_shell(sec_fn, x0, x1, out_a, out_b, sink=0.035):
    """Watertight hollow octagonal collar sleeve wrapping sec_fn(x) from x0 (fore) to x1 (aft)."""
    s0 = sec_fn(x0)
    s1 = sec_fn(x1)
    xm = 0.5 * (x0 + x1)
    sm = sec_fn(xm)
    # Build 8 closed wall panels joined as one continuous octagonal ring via torus loft around the 8 corners!
    n = 8
    r_in0 = _octa_ring_pts(x0, *s0, out=-sink)
    r_in1 = _octa_ring_pts(x1, *s1, out=-sink)
    r_out0 = _octa_ring_pts(x0, *s0, out=out_a)
    r_outm = _octa_ring_pts(xm, *sm, out=out_b)
    r_out1 = _octa_ring_pts(x1, *s1, out=out_a)
    # Torus loft: 8 angular stations, each with a 5-point axial cross-section!
    rings = []
    for k in range(n):
        rings.append([r_in0[k], r_out0[k], r_outm[k], r_out1[k], r_in1[k]])
    return _torus_closed(rings)


def step_collar(K, name, x_mid, half_len, sec_fn, *, proud=0.044, sink=0.038):
    """3-tier sculpted faceted obsidian + satin dark-violet metallic transition collar around an octagonal hull step."""
    ensure_materials()
    x0, x1 = x_mid + half_len, x_mid - half_len
    # Tier 1: broad chamfered obsidian foundation collar
    obs_v, obs_f = _band_shell(sec_fn, x0, x1, out_a=proud * 0.40, out_b=proud * 0.68, sink=sink)
    _make_trim_obj(K, name + '_obsidian', obs_v, obs_f, 'eobs')

    # Tier 2: narrower stepped burnished satin metallic crown rail catching sharp highlights on all 8 facets
    hl2 = half_len * 0.54
    tr_v, tr_f = _band_shell(sec_fn, x_mid + hl2, x_mid - hl2, out_a=proud * 0.72, out_b=proud, sink=sink * 0.5)

    # Tier 3: four sculpted faceted corner lock-clasp gussets on the diagonal chamfer faces
    sm = sec_fn(x_mid)
    pts_m = _octa_ring_pts(x_mid, *sm, out=proud * 0.50)
    clasp_parts = [(tr_v, tr_f)]
    for ia, ib in ((0, 1), (2, 3), (4, 5), (6, 7)):
        pa, pb = pts_m[ia], pts_m[ib]
        mid = 0.5 * (pa + pb)
        tang = (pb - pa)
        hw = tang.length * 0.42
        tang = tang.normalized()
        nrm = Vector((0.0, mid.y, mid.z - 0.5 * (sm[2] + sm[3]))).normalized()
        ax_x = Vector((1.0, 0.0, 0.0))
        clasp_parts.append(_local_box(
            mid, ax_x, tang, nrm,
            -half_len * 0.82, half_len * 0.82, -hw, hw, -0.022, proud * 0.58,
            bev_t=half_len * 0.22, bev_u=hw * 0.26,
        ))
    _make_trim_obj(K, name + '_trim', *_join_vfs(clasp_parts), 'etrim')


def spine_collar_trim(K, name, x_mid, *, hw=0.25, zb=-0.07, zt=0.37, ct=0.07, cb=0.07):
    """Upgrade a plain octagonal spine collar block with dual machined satin etrim bevel clamp bands."""
    ensure_materials()

    def sec(_x):
        return (hw, hw, zb, zt, ct, cb)

    parts = [
        _band_shell(sec, x_mid + 0.088, x_mid + 0.032, out_a=0.014, out_b=0.026, sink=0.025),
        _band_shell(sec, x_mid - 0.032, x_mid - 0.088, out_a=0.014, out_b=0.026, sink=0.025),
    ]
    _make_trim_obj(K, name, *_join_vfs(parts), 'etrim')


def seam_bevel_rail(K, name, pts, nrms, ups, *, w=0.030, t=0.026, sink=0.022, mat='etrim', taper=0.055):
    """Crisp 6-point chamfered metallic bevel trim rail with tapered mitered end-caps along a Gatehouse seam."""
    ensure_materials()
    hw = w * 0.5
    prof = [
        (-hw, -sink),
        (hw, -sink),
        (hw, t * 0.48),
        (hw * 0.52, t),
        (-hw * 0.52, t),
        (-hw, t * 0.48),
    ]
    return _make_trim_obj(K, name, *_sweep_profile(pts, nrms, ups, prof, taper_ends=taper), mat)


# ====================================================================================================
# 4. SIGNATURE ECLIPSE FACETED MONOLITH / SPLIT-DIAMOND DORSAL CREST VANE + NECK CREST SPINE
# ====================================================================================================
def stern_crest_monolith(K, name, *, x_fore=-5.64, x_aft=-6.24, z_sink=0.72, z_deck=0.95, z_peak=1.54,
                         scale_y=1.0, corona_gain=0.78):
    """Build the signature Eclipse sculpted split-diamond faceted monolith dorsal crest vane on the stern crown.

    Pure alien architectural obsidian-violet geometry (zero Sunward sun-disc motifs), 5 watertight manifold components:
      1. Stepped faceted obsidian foundation plinth deeply embedded into roofstep + stern hull
      2. Burnished satin metallic saddle clasp collar and fore/aft chevron spurs
      3. Twin split-diamond swept faceted obsidian monolith blades framing a central open split channel
      4. Burnished satin metallic leading-edge armor sheathing and outer facet bevel inlays
      5. Restrained recessed cold-violet diamond corona sliver suspended cleanly inside the central split channel
    """
    ensure_materials()
    span = x_fore - x_aft  # positive (fore > aft)
    h_span = z_peak - z_deck
    sy = float(scale_y)
    if abs(sy - 1.0) < 1e-6 and abs(span - 0.60) < 1e-4 and abs(h_span - 0.59) < 1e-4:
        sx = sz = 1.0
    else:
        sx = span / 0.60
        sz = h_span / 0.59

    def x_at(f):
        return x_fore - span * f

    # 1) Stepped faceted obsidian foundation plinth (buried cleanly to z_sink inside roofstep & stern hull).
    plinth_rings = []
    for f, hw_b, hw_t, dz_t in (
        (0.00, 0.21, 0.12, 0.04),
        (0.18, 0.25, 0.16, 0.10),
        (0.76, 0.24, 0.16, 0.10),
        (1.00, 0.18, 0.11, 0.02),
    ):
        x = x_at(f)
        hb, ht = hw_b * sy, hw_t * sy
        z_t = z_deck + dz_t * sz
        plinth_rings.append([
            Vector((x, -hb, z_sink)),
            Vector((x, hb, z_sink)),
            Vector((x, hb, z_deck - 0.02 * sz)),
            Vector((x, ht, z_t)),
            Vector((x, -ht, z_t)),
            Vector((x, -hb, z_deck - 0.02 * sz)),
        ])
    obs_parts = [_loft_closed(plinth_rings)]

    # 2) Burnished satin metallic (etrim) base collar rail + fore/aft chevron clasp spurs.
    trim_parts = []
    for sgn in (1.0, -1.0):
        collar_rings = []
        for f, y0, y1, dzb, dzt in (
            (0.02, 0.10, 0.23, -0.04, 0.055),
            (0.20, 0.13, 0.27, -0.04, 0.118),
            (0.78, 0.13, 0.26, -0.04, 0.118),
            (0.98, 0.09, 0.20, -0.06, 0.035),
        ):
            x = x_at(f)
            yy0, yy1 = y0 * sy, y1 * sy
            zb_ = z_deck + dzb * sz
            zt_ = z_deck + dzt * sz
            ym = 0.5 * (yy0 + yy1)
            collar_rings.append([
                Vector((x, sgn * yy0, zb_)),
                Vector((x, sgn * yy1, zb_)),
                Vector((x, sgn * (yy1 + 0.014 * sy), 0.5 * (zb_ + zt_))),
                Vector((x, sgn * (ym + 0.020 * sy), zt_)),
                Vector((x, sgn * yy0, zt_)),
            ])
        if sgn < 0:
            collar_rings = [r[::-1] for r in collar_rings]
        trim_parts.append(_loft_closed(collar_rings))

    # 3) Twin split-diamond faceted obsidian monolith blades + burnished satin metallic leading-edge sheathing.
    # (z_frac, x_lead_frac, x_trail_frac, y_in, y_out, ridge_x_frac)
    blade_levels = [
        (-0.08, 0.06, 0.94, 0.034, 0.135, 0.42),
        (0.14,  0.14, 0.92, 0.036, 0.128, 0.46),
        (0.42,  0.34, 0.98, 0.040, 0.120, 0.56),
        (0.72,  0.56, 1.04, 0.046, 0.114, 0.72),
        (0.94,  0.72, 0.98, 0.052, 0.100, 0.80),
        (1.00,  0.78, 0.90, 0.056, 0.082, 0.83),
    ]
    for sgn in (1.0, -1.0):
        b_rings = []
        edge_rings = []
        for zf, xl, xt, yi0, yo0, xr in blade_levels:
            z = z_deck + h_span * zf
            x_le = x_at(xl)
            x_te = x_at(xt)
            x_rg = x_at(xr)
            yi, yo = yi0 * sy, yo0 * sy
            ym = 0.5 * (yi + yo)
            # 6-sided faceted diamond cross-section (razor beveled leading edge, proud outer ridge, tapered trailing edge)
            ring = [
                Vector((x_le, sgn * (ym - 0.004 * sy), z)),
                Vector((x_rg, sgn * yo, z)),
                Vector((x_te, sgn * (ym + 0.002 * sy), z)),
                Vector((x_te + 0.012 * sx, sgn * (yi + 0.008 * sy), z)),
                Vector((x_rg, sgn * yi, z)),
                Vector((x_le - 0.012 * sx, sgn * (yi + 0.006 * sy), z)),
            ]
            if sgn < 0:
                ring.reverse()
            b_rings.append(ring)

            # Burnished satin etrim leading-edge armor sheathing hugging the swept front diamond edge
            if zf >= 0.0:
                x_e0 = x_le + 0.018 * sx
                x_e1 = x_le - 0.068 * sx
                y_ea = yi - 0.004 * sy
                y_eb = yo + 0.010 * sy
                y_em = 0.5 * (y_ea + y_eb)
                ering = [
                    Vector((x_e0, sgn * y_em, z)),
                    Vector((x_le - 0.016 * sx, sgn * y_eb, z)),
                    Vector((x_e1, sgn * (y_eb - 0.010 * sy), z)),
                    Vector((x_e1, sgn * (y_ea + 0.008 * sy), z)),
                    Vector((x_le - 0.016 * sx, sgn * y_ea, z)),
                ]
                if sgn < 0:
                    ering.reverse()
                edge_rings.append(ering)
        obs_parts.append(_loft_closed(b_rings))
        trim_parts.append(_loft_closed(edge_rings))

        # Sculpted outer chevron facet rib bracing each monolith blade halfway up its flank
        rib_rings = []
        for f, dz_lo, dz_hi, y_a, y_b in (
            (0.24, 0.08, 0.16, 0.105, 0.155),
            (0.56, 0.22, 0.30, 0.095, 0.150),
            (0.86, 0.30, 0.36, 0.090, 0.132),
        ):
            x = x_at(f)
            z_lo = z_deck + dz_lo * sz
            z_hi = z_deck + dz_hi * sz
            zm = 0.5 * (z_lo + z_hi)
            ya, yb = y_a * sy, y_b * sy
            rr = [
                Vector((x, sgn * ya, z_lo)),
                Vector((x, sgn * yb, zm - 0.014 * sz)),
                Vector((x, sgn * (yb + 0.008 * sy), zm)),
                Vector((x, sgn * yb, zm + 0.014 * sz)),
                Vector((x, sgn * ya, z_hi)),
            ]
            if sgn < 0:
                rr.reverse()
            rib_rings.append(rr)
        trim_parts.append(_loft_closed(rib_rings))

    _make_trim_obj(K, name + '_obsidian', *_join_vfs(obs_parts), 'eobs')
    _make_trim_obj(K, name + '_trim', *_join_vfs(trim_parts), 'etrim')

    # 4) Restrained cold-violet diamond corona core seated cleanly into the plinth inside the central split channel.
    core_rings = []
    for zf, xl, xt, hw0 in (
        (-0.02, 0.22, 0.84, 0.017),
        (0.28, 0.34, 0.90, 0.021),
        (0.62, 0.52, 0.94, 0.020),
        (0.88, 0.70, 0.90, 0.013),
    ):
        z = z_deck + h_span * zf
        x0 = x_at(xl)
        x1 = x_at(xt)
        xm = 0.5 * (x0 + x1)
        hw = hw0 * sy
        core_rings.append([
            Vector((x0, 0.0, z)),
            Vector((xm, hw, z)),
            Vector((x1, 0.0, z)),
            Vector((xm, -hw, z)),
        ])
    _make_trim_obj(K, name + '_corona', *_loft_closed(core_rings), 'corona', corona_gain=corona_gain, frame=False)


def neck_crest_spine(K, name, sec_fn, *, x_fore=-3.04, x_aft=-3.98, z_max=1.02):
    """Low-profile swept faceted obsidian-violet dorsal keel crest bridging the stern-block neck taper into the roofstep."""
    ensure_materials()
    # Angular faceted trapezoid stations along the sloping neck taper (crisp alien monolith silhouette, zero rounded hump)
    station_specs = [
        (0.00, 0.036, 0.125),
        (0.14, 0.078, 0.165),
        (0.45, 0.088, 0.175),
        (0.82, 0.082, 0.170),
        (1.00, 0.042, 0.140),
    ]
    obs_rings = []
    trim_rings = []
    cor_pts = []
    cor_nrms = []
    for i, (f, rise, hw) in enumerate(station_specs):
        x = x_fore + (x_aft - x_fore) * f
        s = sec_fn(x)
        zt_hull = s[3]  # sec_fn returns (hwp, hws, zb, zt, ct, cb)
        z_top = min(z_max, zt_hull + rise)
        z_sink = zt_hull - 0.065
        obs_rings.append([
            Vector((x, -hw, z_sink)),
            Vector((x, hw, z_sink)),
            Vector((x, hw * 0.90, zt_hull + rise * 0.48)),
            Vector((x, hw * 0.34, z_top)),
            Vector((x, -hw * 0.34, z_top)),
            Vector((x, -hw * 0.90, zt_hull + rise * 0.48)),
        ])
        trim_rings.append([
            Vector((x, -hw * 0.46, z_top - 0.022)),
            Vector((x, hw * 0.46, z_top - 0.022)),
            Vector((x, hw * 0.24, z_top + 0.014)),
            Vector((x, -hw * 0.24, z_top + 0.014)),
        ])
        if 1 <= i <= len(station_specs) - 2:
            cor_pts.append((x, 0.0, z_top + 0.015))
            cor_nrms.append((0.0, 0.0, 1.0))

    _make_trim_obj(K, name + '_obsidian', *_loft_closed(obs_rings), 'eobs')
    _make_trim_obj(K, name + '_trim', *_loft_closed(trim_rings), 'etrim')
    if len(cor_pts) >= 2:
        ob_c = K.strip(name + '_corona', cor_pts, w=0.012, t=0.008, normals=cor_nrms, m='corona', grp='hull')
        ob_c['corona_gain'] = 0.68


# ====================================================================================================
# 5. FLEET-WIDE GENERALIZED SCULPTURAL 3D TRIM BUILDERS (E13, E14, E11, E15)
# ====================================================================================================
def _arc_sampler(pts, nrms, across_vecs, half_widths):
    """Build an arc-length interpolator returning (pos, nrm, across, tang, hw) for u in [0, 1]."""
    P = [Vector(p) for p in pts]
    N = [Vector(n).normalized() for n in nrms]
    A = []
    for n, a in zip(N, across_vecs):
        av = Vector(a)
        av = av - n * av.dot(n)
        if av.length < 1e-6:
            av = n.orthogonal()
        A.append(av.normalized())
    HW = [max(0.005, float(w)) for w in half_widths]
    S = [0.0]
    for a, b in zip(P, P[1:]):
        S.append(S[-1] + (b - a).length)
    total = max(S[-1], 1e-6)

    def sample(u):
        u = max(0.0, min(1.0, float(u)))
        target = u * total
        lo = 0
        for i in range(len(S) - 1):
            if S[i + 1] >= target or i == len(S) - 2:
                lo = i
                break
        hi = lo + 1
        seg = max(S[hi] - S[lo], 1e-6)
        f = max(0.0, min(1.0, (target - S[lo]) / seg))
        p = P[lo].lerp(P[hi], f)
        n = N[lo].lerp(N[hi], f).normalized()
        a = A[lo].lerp(A[hi], f)
        a = a - n * a.dot(n)
        if a.length < 1e-6:
            a = n.orthogonal()
        a = a.normalized()
        t = (P[hi] - P[lo])
        t = t - n * t.dot(n)
        if t.length < 1e-6:
            t = a.cross(n)
        t = t.normalized()
        hw = HW[lo] + (HW[hi] - HW[lo]) * f
        return p, n, a, t, hw

    return sample, total


def surface_crown_ridge(K, name, pts, nrms, across_vecs, half_widths, *,
                        h=0.094, sink=0.026, segments=3, plinth_h=None, lug_scale=1.0):
    """Generalized segmented obsidian-violet dorsal crown spine + satin metallic plinth, crest cap, and clamp lugs.

    Follows any 3D surface polyline (pts, nrms, across_vecs, half_widths) with the exact D21_23 sculptural profile.
    """
    ensure_materials()
    if len(pts) < 2:
        return
    sample, total = _arc_sampler(pts, nrms, across_vecs, half_widths)
    if total < 1e-3:
        return
    ph = (h * 0.26) if plinth_h is None else float(plinth_h)
    cap_h = h * 0.18
    n_base = max(6, min(28, int(round(total / max(0.18, h * 3.2)))))

    # 1) Continuous machined satin metallic (etrim) chamfered foundation plinth rail.
    plinth_rings = []
    for i in range(n_base + 1):
        u = i / n_base
        p, n, a, _, hw = sample(u)
        end_k = 0.45 if i in (0, n_base) else 1.0
        zh = ph * end_k
        plinth_rings.append([
            p - a * (hw * 1.04) - n * sink,
            p + a * (hw * 1.04) - n * sink,
            p + a * (hw * 0.96) + n * (zh * 0.62),
            p + a * (hw * 0.72) + n * zh,
            p - a * (hw * 0.72) + n * zh,
            p - a * (hw * 0.96) + n * (zh * 0.62),
        ])
    trim_parts = [_loft_closed(plinth_rings)]

    # 2) Segmented faceted obsidian-violet armor monolith crests + burnished etrim crest cap rails.
    obs_parts = []
    segs = max(1, int(segments))
    gap_u = min(0.055, 0.22 / segs) if segs > 1 else 0.0
    seg_span = (1.0 - gap_u * (segs - 1)) / segs
    fracs = (0.0, 0.09, 0.16, 0.43, 0.50, 0.57, 0.84, 0.91, 1.0)
    h_mul = (0.24, 0.90, 1.00, 1.00, 1.12, 1.00, 1.00, 0.90, 0.24)
    w_mul = (0.62, 0.94, 1.00, 1.00, 1.04, 1.00, 1.00, 0.94, 0.62)
    for si in range(segs):
        u0 = si * (seg_span + gap_u)
        u1 = u0 + seg_span
        if u1 <= u0 + 1e-3:
            continue
        seg_obs = []
        seg_cap = []
        for f, hm, wm in zip(fracs, h_mul, w_mul):
            u = u0 + (u1 - u0) * f
            p, n, a, _, hw = sample(u)
            hh = h * hm
            ww = hw * 0.86 * wm
            seg_obs.append([
                p - a * (ww * 1.02) + n * (ph * 0.16),
                p + a * (ww * 1.02) + n * (ph * 0.16),
                p + a * (ww * 0.90) + n * (hh * 0.56),
                p + a * (ww * 0.40) + n * hh,
                p - a * (ww * 0.40) + n * hh,
                p - a * (ww * 0.90) + n * (hh * 0.56),
            ])
            cw = ww * 0.38
            seg_cap.append([
                p - a * cw + n * (hh * 0.82),
                p + a * cw + n * (hh * 0.82),
                p + a * (cw * 0.52) + n * (hh + cap_h * hm),
                p - a * (cw * 0.52) + n * (hh + cap_h * hm),
            ])
        obs_parts.append(_loft_closed(seg_obs))
        trim_parts.append(_loft_closed(seg_cap))

    # 3) Transverse faceted clamp gusset lugs at segment junctions tying the crown ridge into the deck.
    if lug_scale > 1e-4:
        for si in range(1, segs):
            u_j = si * seg_span + (si - 0.5) * gap_u
            p, n, a, t, hw = sample(u_j)
            lug_t = max(0.016, min(total * gap_u * 0.46, h * 0.58)) * lug_scale
            lug_w = hw * 1.16
            trim_parts.append(_local_box(
                p, t, a, n,
                -lug_t, lug_t, -lug_w, lug_w, -sink * 0.72, ph * 1.48,
                bev_t=lug_t * 0.28, bev_u=lug_w * 0.18,
            ))

    _make_trim_obj(K, name + '_obsidian', *_join_vfs(obs_parts), 'eobs')
    _make_trim_obj(K, name + '_trim', *_join_vfs(trim_parts), 'etrim')


def bevel_curb_rail(K, name, pts, nrms, across_vecs, half_widths, *, h=0.038, sink=0.022):
    """Generalized beveled obsidian curb + burnished metallic cornice rail along any curved 3D surface polyline."""
    ensure_materials()
    if len(pts) < 2:
        return
    sample, total = _arc_sampler(pts, nrms, across_vecs, half_widths)
    if total < 1e-3:
        return
    n_st = max(5, min(28, int(round(total / max(0.16, h * 5.0)))))
    obs_rings = []
    trim_rings = []
    for i in range(n_st + 1):
        u = i / n_st
        p, n, a, _, hw = sample(u)
        end_k = 0.40 if i in (0, n_st) else 1.0
        hh = h * end_k
        obs_rings.append([
            p - a * hw - n * sink,
            p + a * hw - n * sink,
            p + a * (hw * 0.88) + n * (hh * 0.56),
            p + a * (hw * 0.36) + n * hh,
            p - a * (hw * 0.36) + n * hh,
            p - a * (hw * 0.88) + n * (hh * 0.56),
        ])
        trim_rings.append([
            p - a * (hw * 0.52) + n * (hh * 0.72),
            p + a * (hw * 0.52) + n * (hh * 0.72),
            p + a * (hw * 0.26) + n * (hh + h * 0.22 * end_k),
            p - a * (hw * 0.26) + n * (hh + h * 0.22 * end_k),
        ])
    _make_trim_obj(K, name + '_curb', *_loft_closed(obs_rings), 'eobs')
    _make_trim_obj(K, name + '_rail', *_loft_closed(trim_rings), 'etrim')


def _ring_band_shell(ring_fn, x0, x1, out_a, out_b, sink=0.035):
    """Watertight hollow closed-loop collar sleeve wrapping arbitrary closed ring_fn(x, out) from x0 to x1."""
    xm = 0.5 * (x0 + x1)
    r_in0 = [Vector(p) for p in ring_fn(x0, -sink)]
    r_in1 = [Vector(p) for p in ring_fn(x1, -sink)]
    r_out0 = [Vector(p) for p in ring_fn(x0, out_a)]
    r_outm = [Vector(p) for p in ring_fn(xm, out_b)]
    r_out1 = [Vector(p) for p in ring_fn(x1, out_a)]
    n = len(r_in0)
    rings = [[r_in0[k], r_out0[k], r_outm[k], r_out1[k], r_in1[k]] for k in range(n)]
    return _torus_closed(rings)


def ring_step_collar(K, name, x_mid, half_len, ring_fn, *, proud=0.044, sink=0.038, clasps=4, clasp_indices=None):
    """3-tier sculpted faceted obsidian + satin dark-violet metallic collar wrapping any closed hull cross-section.

    ring_fn(x, out) returns an ordered list of N closed-loop 3D points at station x offset outward by `out`.
    """
    ensure_materials()
    x0, x1 = x_mid + half_len, x_mid - half_len
    obs_v, obs_f = _ring_band_shell(ring_fn, x0, x1, out_a=proud * 0.40, out_b=proud * 0.68, sink=sink)
    _make_trim_obj(K, name + '_obsidian', obs_v, obs_f, 'eobs')

    hl2 = half_len * 0.54
    tr_v, tr_f = _ring_band_shell(ring_fn, x_mid + hl2, x_mid - hl2, out_a=proud * 0.72, out_b=proud, sink=sink * 0.5)
    clasp_parts = [(tr_v, tr_f)]

    pts_m = [Vector(p) for p in ring_fn(x_mid, proud * 0.50)]
    n = len(pts_m)
    if n >= 4 and (clasp_indices or clasps > 0):
        c_mid = sum(pts_m, Vector()) / n
        ax_x = Vector((1.0, 0.0, 0.0))
        if clasp_indices is not None:
            idxs = list(clasp_indices)
        else:
            step = max(1, n // max(1, int(clasps)))
            idxs = [(i * step + step // 2) % n for i in range(int(clasps))]
        for idx in idxs:
            pa = pts_m[idx % n]
            pb = pts_m[(idx + 1) % n]
            mid = 0.5 * (pa + pb)
            tang = pb - pa
            span_t = tang.length
            if span_t < 1e-4:
                continue
            hw = max(half_len * 0.55, min(span_t * 0.85, half_len * 1.65))
            tang = tang.normalized()
            nrm = (mid - c_mid)
            nrm = nrm - ax_x * nrm.dot(ax_x)
            nrm = nrm.normalized() if nrm.length > 1e-6 else Vector((0.0, 1.0, 0.0))
            tang = (tang - nrm * tang.dot(nrm)).normalized()
            clasp_parts.append(_local_box(
                mid, ax_x, tang, nrm,
                -half_len * 0.82, half_len * 0.82, -hw, hw, -proud * 0.52, proud * 0.62,
                bev_t=half_len * 0.22, bev_u=hw * 0.26,
            ))
    _make_trim_obj(K, name + '_trim', *_join_vfs(clasp_parts), 'etrim')


def prow_collar_cuff(K, name, ring_a, ring_m, ring_b, *, lift=0.028, sink=0.016):
    """Sculpted faceted obsidian + satin metallic chevron armor collar cuff wrapping 3 cross-section rings near a tip.

    Sits strictly between ring_a and ring_b so the ship's extreme tip coordinates (model_length / scale) never change.
    """
    ensure_materials()
    ra = [Vector(p) for p in ring_a]
    rm = [Vector(p) for p in ring_m]
    rb = [Vector(p) for p in ring_b]
    p = len(ra)
    if p < 3 or len(rm) != p or len(rb) != p:
        return

    ca = sum(ra, Vector()) / p
    cb = sum(rb, Vector()) / p
    ax = (cb - ca)
    ax = ax.normalized() if ax.length > 1e-6 else Vector((1.0, 0.0, 0.0))

    def _offset_ring(ring, delta, is_sink=False):
        c = sum(ring, Vector()) / p
        if is_sink:
            # Pull smoothly toward ring centroid so thin blades never self-intersect while seating deeply inside host.
            frac = max(0.18, min(0.42, abs(delta) * 14.0))
            return [q.lerp(c, frac) for q in ring]
        signed = 0.0
        for k in range(p):
            signed += (ring[k] - c).cross(ring[(k + 1) % p] - c).dot(ax)
        sgn = 1.0 if signed >= 0.0 else -1.0
        edge_n = []
        for k in range(p):
            e = ring[(k + 1) % p] - ring[k]
            en = (e.cross(ax) * sgn)
            if en.length < 1e-6:
                en = ring[k] - c
            edge_n.append(en.normalized() if en.length > 1e-6 else Vector((0.0, 0.0, 1.0)))
        out = []
        for k in range(p):
            nv = edge_n[(k - 1) % p] + edge_n[k]
            nv = nv.normalized() if nv.length > 1e-6 else edge_n[k]
            # Scale corner offset slightly (clamped miter) so flat faces sit evenly proud by delta.
            cos_a = max(0.55, nv.dot(edge_n[k]))
            out.append(ring[k] + nv * (delta / cos_a))
        return out

    # Tier 1: broad faceted obsidian armor cuff
    obs_in_a = _offset_ring(ra, sink, is_sink=True)
    obs_out_a = _offset_ring(ra, lift * 0.45)
    obs_out_m = _offset_ring(rm, lift * 0.88)
    obs_out_b = _offset_ring(rb, lift * 0.45)
    obs_in_b = _offset_ring(rb, sink, is_sink=True)
    obs_rings = [[obs_in_a[k], obs_out_a[k], obs_out_m[k], obs_out_b[k], obs_in_b[k]] for k in range(p)]
    _make_trim_obj(K, name + '_obsidian', *_torus_closed(obs_rings), 'eobs')

    # Tier 2: narrower burnished satin metallic bevel band crowning the midpoint of the cuff
    ra2 = [ra[k].lerp(rm[k], 0.45) for k in range(p)]
    rb2 = [rb[k].lerp(rm[k], 0.45) for k in range(p)]
    tr_in_a = _offset_ring(ra2, sink * 0.4, is_sink=True)
    tr_out_a = _offset_ring(ra2, lift * 0.86)
    tr_out_m = _offset_ring(rm, lift * 1.18)
    tr_out_b = _offset_ring(rb2, lift * 0.86)
    tr_in_b = _offset_ring(rb2, sink * 0.4, is_sink=True)
    tr_rings = [[tr_in_a[k], tr_out_a[k], tr_out_m[k], tr_out_b[k], tr_in_b[k]] for k in range(p)]
    _make_trim_obj(K, name + '_collar', *_torus_closed(tr_rings), 'etrim')
