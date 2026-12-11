"""Eclipse Obsidian Monolith Dock zero-G orbital bay kit (issue 3648, refs 3598, 3245).

Builds 12 precision-machined dark faceted obsidian monolith meshes for the Eclipse
(deathless) zero-G orbital bay: true-proportion tapered suspended phase-lock alignment
ring arcs, curved overhead phase-bridge halos, towering beveled basalt/obsidian
monolith pillars, sharp faceted floating grav-pylons, hexagonal obsidian framing
monolith bars, hovering octahedral grav-anchor nodes, cantilevered sunshade heat-shield
baffles, an integrated rear Archive telemetry monolith vault, segmented phase-lock
emitter lances, an overhead phase-calibrator crown, faceted pyramid alignment beacons,
and collimated cold-violet inspection projectors.

Zero human industrial steel trusses, zero walkways/catwalks, zero bolts/rivets,
zero flame/amber glow, and strictly zero green (all cold violet-indigo, violet-white
corona lines, smoked violet glass, and crisp subtle white-gold accents per R571/1419).

Coordinate convention (Blender space -> glTF export_yup=True -> Godot space):
  Blender +X -> Godot +X (right)
  Blender +Z -> Godot +Y (up)
  Blender -Y -> Godot +Z (front, toward camera)
  Blender +Y -> Godot -Z (back / Godot Basis.looking_at forward)
"""
import math
import os
import sys

from mathutils import Matrix, Vector

HERE = os.path.dirname(os.path.abspath(__file__))
KITS = os.path.normpath(os.path.join(HERE, '..'))
SHARED = os.path.join(KITS, 'shared')
if SHARED not in sys.path:
    sys.path.insert(0, SHARED)

from geom import Part, block, frame, moved, revolve  # noqa: E402


def _join(vf_list):
    verts, faces = [], []
    for v, f in vf_list:
        off = len(verts)
        verts.extend(v)
        faces.extend(tuple(off + idx for idx in poly) for poly in f)
    return verts, faces


def _add_comp(part, name, mat, vf, smooth=False):
    v, f = vf
    part.comps.append(dict(
        name=name,
        role='body',
        mat=mat,
        verts=[Vector(p) for p in v],
        faces=f,
        smooth=smooth,
    ))


def _bevel_slab(cx, cy, cz, sx, sy, sz, ch=0.025, taper_x=1.0, taper_y=1.0):
    hx, hy, hz = sx * 0.5, sy * 0.5, sz * 0.5
    c0 = min(ch, hx * 0.42, hy * 0.42)
    c1 = min(ch * min(taper_x, taper_y), hx * taper_x * 0.42, hy * taper_y * 0.42)

    def ring_xy(w, d, c, z):
        return [
            (cx + w, cy + d - c, z),
            (cx + w - c, cy + d, z),
            (cx - w + c, cy + d, z),
            (cx - w, cy + d - c, z),
            (cx - w, cy - d + c, z),
            (cx - w + c, cy - d, z),
            (cx + w - c, cy - d, z),
            (cx + w, cy - d + c, z),
        ]

    bz = min(ch * 0.65, hz * 0.35)
    rings = [
        ring_xy(hx * 0.90, hy * 0.90, c0 * 0.85, cz - hz),
        ring_xy(hx, hy, c0, cz - hz + bz),
        ring_xy(hx * taper_x, hy * taper_y, c1, cz + hz - bz),
        ring_xy(hx * taper_x * 0.88, hy * taper_y * 0.88, c1 * 0.85, cz + hz),
    ]
    n = 8
    verts = []
    for r in rings:
        verts.extend(r)
    faces = []
    for li in range(len(rings) - 1):
        a0, a1 = li * n, (li + 1) * n
        for i in range(n):
            i2 = (i + 1) % n
            faces.append((a0 + i, a0 + i2, a1 + i2, a1 + i))
    faces.append(tuple(range(n))[::-1])
    off = (len(rings) - 1) * n
    faces.append(tuple(range(off, off + n)))
    return verts, faces


def _faceted_obelisk(cx, cy, z0, z1, r0x, r0y, r1x, r1y, sides=6, phase=0.0):
    verts = []
    for z, rx, ry in ((z0, r0x, r0y), (z1, r1x, r1y)):
        for i in range(sides):
            a = math.tau * i / sides + phase
            verts.append((cx + rx * math.cos(a), cy + ry * math.sin(a), z))
    faces = []
    for i in range(sides):
        i2 = (i + 1) % sides
        faces.append((i, i2, sides + i2, sides + i))
    faces.append(tuple(range(sides))[::-1])
    faces.append(tuple(range(sides, 2 * sides)))
    return verts, faces


def _swept_tapered_xz(pts, profile_uv, scales, ref_center=(-2.5, 0.0, 0.0), cap0=True, cap1=True):
    """Sweep a sharp closed cross-section along an X-Z curve with per-station scale factors."""
    pts = [Vector(p) for p in pts]
    rc = Vector(ref_center)
    k = len(pts)
    m = len(profile_uv)
    verts = []
    for i, (pt, sc) in enumerate(zip(pts, scales)):
        d = pts[min(i + 1, k - 1)] - pts[max(i - 1, 0)]
        tan = d.normalized() if d.length > 1e-8 else Vector((0, 0, 1))
        out = Vector((-tan.z, 0.0, tan.x))
        if out.dot(pt - rc) < 0.0:
            out.negate()
        out.normalize()
        for u, v in profile_uv:
            q = pt + out * (u * sc) + Vector((0.0, v * sc, 0.0))
            verts.append((q.x, q.y, q.z))
    faces = []
    for i in range(k - 1):
        r0, r1 = i * m, (i + 1) * m
        for j in range(m):
            j2 = (j + 1) % m
            faces.append((r0 + j, r0 + j2, r1 + j2, r1 + j))
    if cap0:
        faces.append(tuple(range(m))[::-1])
    if cap1:
        off = (k - 1) * m
        faces.append(tuple(range(off, off + m)))
    return verts, faces


def _zrev(profile, n=8, closed=False, cap0=False, cap1=False, phase=0.0):
    return revolve(profile, n=n, closed=closed, cap0=cap0, cap1=cap1, phase=phase, axis='Z')


# ---------------------------------------------------------------------------
# 1. eclipse_phase_arc: True-proportion tapered suspended obsidian phase-lock ring arc
#    Anchored on the outer flank at local x = 0.0, z = 0.0 (placed at x = +bay_side on right
#    and rotated 180 deg around Godot Y at x = -bay_side on left, near-1.0 scale!).
#    Spans z = -2.05..+2.05. Keeps x >= -0.02 through |z| <= 0.96, then sweeps cleanly inward
#    into razor-tapered obsidian blade-tips (x = -1.48) lined with a cold violet-white corona!
# ---------------------------------------------------------------------------
def eclipse_phase_arc():
    p = Part('eclipse_phase_arc')
    steps = 18
    half_h = 2.05
    pts = []
    scales = []
    for i in range(steps + 1):
        t = -1.0 + 2.0 * i / steps
        a = abs(t)
        if a <= 0.46:
            x = 0.04 * math.cos(t * math.pi / 0.92)
        else:
            u = (a - 0.46) / 0.54
            x = -1.46 * (u ** 1.65)
        pts.append(Vector((x, 0.0, t * half_h)))
        # Razor-tapered sunshade blade profile toward both floating tips
        scales.append(max(0.24, 1.0 - 0.76 * (a ** 2.4)))

    # Crisp hexagonal faceted obsidian main sunshade arc
    outer_prof = [
        (-0.150, -0.075),
        (-0.088, -0.160),
        (0.115, -0.160),
        (0.185, -0.068),
        (0.185, 0.068),
        (0.115, 0.160),
        (-0.088, 0.160),
        (-0.150, 0.075),
    ]
    _add_comp(p, 'arc_obsidian', 'eclipse_obsidian', _swept_tapered_xz(pts, outer_prof, scales))

    # Stepped floating dusk-violet precision armor laminae hovering proud along outer flank
    for seg_a, seg_b in ((2, 6), (7, 11), (12, 16)):
        sub = pts[seg_a:seg_b + 1]
        sub_s = scales[seg_a:seg_b + 1]
        lam_prof = [
            (0.145, -0.115),
            (0.255, -0.082),
            (0.255, 0.082),
            (0.145, 0.115),
        ]
        _add_comp(p, f'shade_lamina_{seg_a}', 'eclipse_violet', _swept_tapered_xz(sub, lam_prof, sub_s))
        glass_prof = [
            (0.055, -0.172),
            (0.125, -0.172),
            (0.125, -0.154),
            (0.055, -0.154),
        ]
        _add_comp(p, f'sglass_f_{seg_a}', 'eclipse_sglass', _swept_tapered_xz(sub, glass_prof, sub_s))
        glass_b = [(u, -v) for (u, v) in reversed(glass_prof)]
        _add_comp(p, f'sglass_b_{seg_a}', 'eclipse_sglass', _swept_tapered_xz(sub, glass_b, sub_s))

    # Razor-thin cold violet-white corona edge inlay along the inner aperture lip
    corona_prof = [
        (-0.172, -0.022),
        (-0.142, -0.032),
        (-0.142, 0.032),
        (-0.172, 0.022),
    ]
    _add_comp(p, 'corona_rim', 'eclipse_corona', _swept_tapered_xz(pts[1:-1], corona_prof, scales[1:-1]))

    # Precision machined pale-lilac trim collars at transitions
    collars = []
    for idx in (5, 9, 13):
        pt = pts[idx]
        collars.append(_bevel_slab(pt.x + 0.03, 0.0, pt.z, 0.42, 0.36, 0.082, ch=0.018))
    _add_comp(p, 'arc_collars', 'eclipse_trim', _join(collars))
    return p


# ---------------------------------------------------------------------------
# 2. eclipse_overhead_ring: Suspended curved overhead obsidian phase-bridge arch
#    Spans x = -3.0..+3.0 with a subtle faceted crown arch (z = -0.04..+0.18).
#    Physically anchors overhead crown projector, shade baffles, and phase beacons!
# ---------------------------------------------------------------------------
def eclipse_overhead_ring():
    p = Part('eclipse_overhead_ring')
    steps = 16
    pts = []
    scales = []
    for i in range(steps + 1):
        t = -1.0 + 2.0 * i / steps
        x = t * 3.0
        z = 0.18 * math.cos(t * math.pi * 0.5) - 0.04
        pts.append(Vector((x, 0.0, z)))
        scales.append(0.88 + 0.22 * math.cos(t * math.pi * 0.5))

    beam_prof = [
        (-0.115, -0.085),
        (-0.075, -0.145),
        (0.085, -0.145),
        (0.125, -0.075),
        (0.125, 0.075),
        (0.085, 0.145),
        (-0.075, 0.145),
        (-0.115, 0.085),
    ]
    _add_comp(p, 'ring_obsidian', 'eclipse_obsidian',
              _swept_tapered_xz(pts, beam_prof, scales, ref_center=(0.0, 0.0, -3.5)))
    corona_prof = [
        (-0.132, -0.022),
        (-0.106, -0.030),
        (-0.106, 0.030),
        (-0.132, 0.022),
    ]
    _add_comp(p, 'ring_corona', 'eclipse_corona',
              _swept_tapered_xz(pts[1:-1], corona_prof, scales[1:-1], ref_center=(0.0, 0.0, -3.5)))
    bands = []
    for idx in (3, 8, 13):
        pt = pts[idx]
        bands.append(_bevel_slab(pt.x, 0.0, pt.z, 0.24, 0.34, 0.28, ch=0.028))
    _add_comp(p, 'ring_bands', 'eclipse_violet', _join(bands))
    return p


# ---------------------------------------------------------------------------
# 3. eclipse_spine_bar: Machined faceted obsidian framing rail monolith (len 1.0 along +Y)
# ---------------------------------------------------------------------------
def eclipse_spine_bar():
    p = Part('eclipse_spine_bar')
    _add_comp(p, 'core_beam', 'eclipse_obsidian',
              moved(block(-0.50, 0.50, 0.115, 0.125, ch=0.042), Matrix.Rotation(math.pi * 0.5, 4, 'Z')))
    plates = [_bevel_slab(0.0, yc, 0.0, 0.255, 0.275, 0.245, ch=0.036) for yc in (-0.32, 0.0, 0.32)]
    _add_comp(p, 'basalt_bands', 'eclipse_basalt', _join(plates))
    _add_comp(p, 'end_collar_a', 'eclipse_gunv', _bevel_slab(0.0, -0.47, 0.0, 0.27, 0.055, 0.27, ch=0.028))
    _add_comp(p, 'end_collar_b', 'eclipse_gunv', _bevel_slab(0.0, 0.47, 0.0, 0.27, 0.055, 0.27, ch=0.028))
    seams = [_bevel_slab(sx * 0.130, 0.0, 0.0, 0.014, 0.90, 0.026, ch=0.004) for sx in (-1.0, 1.0)]
    _add_comp(p, 'phase_seam', 'eclipse_indigo', _join(seams))
    return p


# ---------------------------------------------------------------------------
# 4. eclipse_anchor_node: Floating octahedral faceted obsidian grav-anchor junction
# ---------------------------------------------------------------------------
def eclipse_anchor_node():
    p = Part('eclipse_anchor_node')
    _add_comp(p, 'core_oct', 'eclipse_obsidian', _bevel_slab(0.0, 0.0, 0.0, 0.34, 0.34, 0.34, ch=0.085))
    caps = [
        _bevel_slab(0.0, 0.0, 0.175, 0.22, 0.22, 0.045, ch=0.022),
        _bevel_slab(0.0, 0.0, -0.175, 0.22, 0.22, 0.045, ch=0.022),
        _bevel_slab(0.175, 0.0, 0.0, 0.045, 0.22, 0.22, ch=0.022),
        _bevel_slab(-0.175, 0.0, 0.0, 0.045, 0.22, 0.22, ch=0.022),
        _bevel_slab(0.0, -0.175, 0.0, 0.22, 0.045, 0.22, ch=0.022),
        _bevel_slab(0.0, 0.175, 0.0, 0.22, 0.045, 0.22, ch=0.022),
    ]
    _add_comp(p, 'shield_caps', 'eclipse_violet', _join(caps))
    _add_comp(p, 'waist_corona', 'eclipse_corona',
              _zrev([(-0.018, 0.184), (0.018, 0.184), (0.018, 0.155), (-0.018, 0.155)], n=8, closed=True, phase=math.pi / 8.0))
    _add_comp(p, 'trim_collar', 'eclipse_trim',
              _zrev([(-0.036, 0.174), (-0.020, 0.174), (-0.020, 0.152), (-0.036, 0.152)], n=8, closed=True, phase=math.pi / 8.0))
    return p


# ---------------------------------------------------------------------------
# 5. eclipse_monolith_pillar: Towering sharp dark faceted obsidian monolith (height ~4.0)
# ---------------------------------------------------------------------------
def eclipse_monolith_pillar():
    p = Part('eclipse_monolith_pillar')
    _add_comp(p, 'monolith_core', 'eclipse_obsidian',
              _faceted_obelisk(0.0, 0.0, -1.98, 1.98, 0.38, 0.46, 0.28, 0.36, sides=6, phase=math.pi / 6.0))
    shades, violets, glasses, coronas = [], [], [], []
    tiers = (
        (-1.55, 0.62, 0.72, 0.78, 0.94),
        (-0.82, 0.56, 0.68, 0.74, 0.92),
        (-0.08, 0.58, 0.68, 0.76, 0.96),
        (0.68, 0.62, 0.72, 0.80, 0.94),
        (1.42, 0.54, 0.66, 0.72, 0.82),
    )
    for ti, (zc, h, wx, wy, tp) in enumerate(tiers):
        (shades if ti % 2 == 0 else violets).append(_bevel_slab(0.0, 0.0, zc, wx, wy, h, ch=0.055, taper_x=tp, taper_y=tp))
        glasses.append(_bevel_slab(0.0, -wy * 0.50, zc, wx * 0.54, 0.04, h * 0.22, ch=0.008))
        glasses.append(_bevel_slab(-wx * 0.50, 0.0, zc, 0.04, wy * 0.54, h * 0.22, ch=0.008))
        if ti in (1, 2, 3, 4):
            coronas.append(_bevel_slab(0.0, 0.0, zc - h * 0.50 - 0.012, wx * 0.92, wy * 0.92, 0.022, ch=0.020))
    _add_comp(p, 'shade_tiers', 'eclipse_basalt', _join(shades))
    _add_comp(p, 'violet_tiers', 'eclipse_violet', _join(violets))
    _add_comp(p, 'smoked_vis_slits', 'eclipse_sglass', _join(glasses))
    _add_comp(p, 'tier_coronas', 'eclipse_corona', _join(coronas))

    _add_comp(p, 'outer_blade', 'eclipse_obsidian',
              _bevel_slab(0.42, 0.06, 0.15, 0.14, 0.52, 3.30, ch=0.032, taper_x=0.65, taper_y=0.72))
    _add_comp(p, 'outer_blade_edge', 'eclipse_indigo',
              _bevel_slab(0.495, 0.06, 0.15, 0.016, 0.036, 3.05, ch=0.004))
    _add_comp(p, 'crown_cap', 'eclipse_gunv', _bevel_slab(0.0, 0.0, 1.90, 0.52, 0.58, 0.14, ch=0.035))
    _add_comp(p, 'crown_prism', 'eclipse_obsidian',
              _faceted_obelisk(0.0, 0.0, 2.02, 2.34, 0.18, 0.22, 0.02, 0.02, sides=6, phase=math.pi / 6.0))
    _add_comp(p, 'crown_gold_slit', 'eclipse_whitegold',
              _bevel_slab(0.0, -0.12, 2.04, 0.14, 0.024, 0.026, ch=0.004))
    return p


# ---------------------------------------------------------------------------
# 6. eclipse_archive_vault: Horizontal rear Archive telemetry monolith (3.40 x 0.58 x 0.58)
# ---------------------------------------------------------------------------
def eclipse_archive_vault():
    p = Part('eclipse_archive_vault')
    _add_comp(p, 'vault_core', 'eclipse_obsidian', _bevel_slab(0.0, 0.0, 0.02, 3.42, 0.56, 0.56, ch=0.065))
    _add_comp(p, 'upper_shade', 'eclipse_basalt', _bevel_slab(0.0, -0.06, 0.30, 3.56, 0.66, 0.095, ch=0.025))
    _add_comp(p, 'lower_shade', 'eclipse_basalt', _bevel_slab(0.0, -0.04, -0.26, 3.48, 0.62, 0.085, ch=0.022))

    shutters = [_bevel_slab(-1.56 + i * (3.12 / 5.0), -0.02, 0.02, 0.12, 0.66, 0.64, ch=0.022) for i in range(6)]
    glasses = [_bevel_slab(-1.248 + b * (3.12 / 5.0), -0.29, 0.02, 0.44, 0.04, 0.18, ch=0.008) for b in range(5)]
    _add_comp(p, 'vault_shutters', 'eclipse_violet', _join(shutters))
    _add_comp(p, 'vault_sglass', 'eclipse_sglass', _join(glasses))

    _add_comp(p, 'brow_corona', 'eclipse_corona', _bevel_slab(0.0, -0.39, 0.28, 3.46, 0.020, 0.022, ch=0.004))
    _add_comp(p, 'center_slit', 'eclipse_indigo', _bevel_slab(0.0, -0.315, 0.02, 0.36, 0.024, 0.055, ch=0.005))
    _add_comp(p, 'center_gold', 'eclipse_whitegold', _bevel_slab(0.0, -0.326, 0.02, 0.14, 0.016, 0.018, ch=0.003))
    return p


# ---------------------------------------------------------------------------
# 7. eclipse_shade_baffle: Broad cantilevered obsidian sunshade canopy slab
# ---------------------------------------------------------------------------
def eclipse_shade_baffle():
    p = Part('eclipse_shade_baffle')
    _add_comp(p, 'main_shade', 'eclipse_obsidian', _bevel_slab(0.0, 0.0, 0.0, 1.08, 0.98, 0.088, ch=0.032))
    _add_comp(p, 'upper_step', 'eclipse_violet', _bevel_slab(0.0, 0.04, 0.055, 0.86, 0.78, 0.044, ch=0.020))
    _add_comp(p, 'under_rib_a', 'eclipse_gunv', _bevel_slab(-0.34, 0.0, -0.055, 0.10, 0.90, 0.048, ch=0.014))
    _add_comp(p, 'under_rib_b', 'eclipse_gunv', _bevel_slab(0.34, 0.0, -0.055, 0.10, 0.90, 0.048, ch=0.014))
    _add_comp(p, 'front_corona', 'eclipse_corona', _bevel_slab(0.0, -0.495, 0.005, 0.96, 0.022, 0.020, ch=0.004))
    _add_comp(p, 'back_corona', 'eclipse_indigo', _bevel_slab(0.0, 0.495, 0.005, 0.96, 0.022, 0.020, ch=0.004))
    return p


# ---------------------------------------------------------------------------
# 8. eclipse_tether_emitter: Floating zero-G phase-lock emitter lance (reach 1.0 along +Y)
# ---------------------------------------------------------------------------
def eclipse_tether_emitter():
    p = Part('eclipse_tether_emitter')
    _add_comp(p, 'base_anchor', 'eclipse_obsidian', _bevel_slab(0.0, 0.02, 0.0, 0.28, 0.20, 0.28, ch=0.048))
    _add_comp(p, 'base_ring', 'eclipse_corona', _bevel_slab(0.0, 0.13, 0.0, 0.22, 0.022, 0.22, ch=0.026))
    _add_comp(p, 'spine_rod', 'eclipse_gunv',
              moved(block(0.06, 0.92, 0.036, 0.036, ch=0.012), Matrix.Rotation(math.pi * 0.5, 4, 'Z')))

    shrouds, rings = [], []
    for yc, r_w, l_y in ((0.28, 0.115, 0.16), (0.54, 0.098, 0.15), (0.78, 0.084, 0.14)):
        shrouds.append(_bevel_slab(0.0, yc, 0.0, r_w * 2.0, l_y, r_w * 1.65, ch=0.024))
        rings.append(_bevel_slab(0.0, yc + l_y * 0.5 + 0.012, 0.0, r_w * 1.65, 0.018, r_w * 1.35, ch=0.018))
    _add_comp(p, 'focal_shrouds', 'eclipse_basalt', _join(shrouds))
    _add_comp(p, 'phase_rings', 'eclipse_indigo', _join(rings))

    prongs = [_bevel_slab(sx * 0.072, 0.92, 0.0, 0.032, 0.14, 0.068, ch=0.008) for sx in (-1.0, 1.0)]
    _add_comp(p, 'tip_prongs', 'eclipse_violet', _join(prongs))
    _add_comp(p, 'tip_lens', 'eclipse_corona',
              moved(_zrev([(-0.02, 0.046), (0.04, 0.032), (0.06, 0.001)], n=6, cap0=True),
                    Matrix.Translation((0.0, 0.92, 0.0)) @ Matrix.Rotation(-math.pi * 0.5, 4, 'X')))
    return p


# ---------------------------------------------------------------------------
# 9. eclipse_grav_pylon: Sharp dark faceted floating obsidian grav-pylon (max z <= +0.58)
# ---------------------------------------------------------------------------
def eclipse_grav_pylon():
    p = Part('eclipse_grav_pylon')
    _add_comp(p, 'base_plinth', 'eclipse_obsidian',
              _faceted_obelisk(0.0, 0.0, -0.04, 0.10, 0.30, 0.30, 0.24, 0.24, sides=6, phase=math.pi / 6.0))
    _add_comp(p, 'base_corona', 'eclipse_indigo',
              _zrev([(0.04, 0.275), (0.062, 0.275), (0.062, 0.235), (0.04, 0.235)], n=6, closed=True, phase=math.pi / 6.0))

    base_pt = Vector((0.0, -0.02, 0.08))
    tip_pt = Vector((0.0, 0.38, 0.54))
    axis = (tip_pt - base_pt).normalized()
    m_pylon = frame(base_pt, axis, Vector((0, 0, 1)))

    blades = [moved(block(0.0, 0.56, 0.058, 0.115, ch=0.024, yo=sy, taper=0.52, ztaper=0.55), m_pylon) for sy in (-0.075, 0.075)]
    _add_comp(p, 'split_blades', 'eclipse_obsidian', _join(blades))
    _add_comp(p, 'phase_core_slit', 'eclipse_indigo',
              moved(block(0.06, 0.54, 0.022, 0.052, ch=0.006, taper=0.55, ztaper=0.55), m_pylon))

    ring_m = m_pylon @ Matrix.Translation((0.40, 0.0, 0.0))
    _add_comp(p, 'focus_ring', 'eclipse_violet',
              moved(revolve([(-0.04, 0.18), (0.04, 0.18), (0.04, 0.135), (-0.04, 0.135)], n=6, closed=True), ring_m))
    _add_comp(p, 'focus_corona', 'eclipse_corona',
              moved(revolve([(-0.012, 0.192), (0.012, 0.192), (0.012, 0.172), (-0.012, 0.172)], n=6, closed=True), ring_m))
    _add_comp(p, 'apex_node', 'eclipse_whitegold',
              moved(revolve([(0.52, 0.036), (0.58, 0.014), (0.60, 0.001)], n=6, cap0=True), m_pylon))
    return p


# ---------------------------------------------------------------------------
# 10. eclipse_crown_projector: Overhead suspended grav-stabilizer (max drop z = -0.80)
# ---------------------------------------------------------------------------
def eclipse_crown_projector():
    p = Part('eclipse_crown_projector')
    _add_comp(p, 'mount_slab', 'eclipse_obsidian', _bevel_slab(0.0, 0.0, -0.04, 0.88, 0.34, 0.16, ch=0.036))
    _add_comp(p, 'mount_corona', 'eclipse_corona', _bevel_slab(0.0, -0.175, -0.04, 0.78, 0.018, 0.022, ch=0.004))
    _add_comp(p, 'gimbal_body', 'eclipse_basalt',
              _faceted_obelisk(0.0, 0.0, -0.38, -0.14, 0.22, 0.22, 0.28, 0.28, sides=8, phase=math.pi / 8.0))
    _add_comp(p, 'gimbal_ring', 'eclipse_indigo',
              _zrev([(-0.28, 0.255), (-0.24, 0.255), (-0.24, 0.225), (-0.28, 0.225)], n=8, closed=True, phase=math.pi / 8.0))

    p0 = Vector((-0.06, -0.02, -0.34))
    p1 = Vector((-0.44, -0.22, -0.56))
    p2 = Vector((-0.62, -0.44, -0.74))
    m01 = frame(p0, p1 - p0, Vector((0, 0, 1)))
    m12 = frame(p1, p2 - p1, Vector((0, 0, 1)))
    _add_comp(p, 'arm_upper', 'eclipse_obsidian',
              moved(block(0.0, (p1 - p0).length, 0.075, 0.095, ch=0.022, taper=0.80, ztaper=0.80), m01))
    _add_comp(p, 'arm_lower', 'eclipse_violet',
              moved(block(0.0, (p2 - p1).length, 0.058, 0.072, ch=0.016, taper=0.68, ztaper=0.68), m12))
    _add_comp(p, 'elbow_node', 'eclipse_gunv', _bevel_slab(p1.x, p1.y, p1.z, 0.18, 0.18, 0.16, ch=0.036))

    prongs = [_bevel_slab(p2.x + sx, p2.y - 0.04, p2.z - 0.03, 0.036, 0.12, 0.10, ch=0.008) for sx in (-0.09, 0.09)]
    _add_comp(p, 'tip_prongs', 'eclipse_obsidian', _join(prongs))
    _add_comp(p, 'tip_emitter', 'eclipse_corona', _bevel_slab(p2.x, p2.y - 0.06, p2.z - 0.04, 0.075, 0.045, 0.045, ch=0.010))
    return p


# ---------------------------------------------------------------------------
# 11 & 12. eclipse_phase_beacon & eclipse_lens_projector
# ---------------------------------------------------------------------------
def eclipse_phase_beacon():
    p = Part('eclipse_phase_beacon')
    _add_comp(p, 'base', 'eclipse_obsidian',
              _faceted_obelisk(0.0, 0.0, -0.09, 0.03, 0.12, 0.12, 0.095, 0.095, sides=6, phase=math.pi / 6.0))
    _add_comp(p, 'corona_ring', 'eclipse_corona',
              _zrev([(0.025, 0.102), (0.048, 0.102), (0.048, 0.074), (0.025, 0.074)], n=6, closed=True, phase=math.pi / 6.0))
    _add_comp(p, 'spire', 'eclipse_violet',
              _faceted_obelisk(0.0, 0.0, 0.045, 0.155, 0.072, 0.072, 0.012, 0.012, sides=6, phase=math.pi / 6.0))
    _add_comp(p, 'core_tip', 'eclipse_whitegold',
              _faceted_obelisk(0.0, 0.0, 0.145, 0.175, 0.022, 0.022, 0.003, 0.003, sides=6, phase=math.pi / 6.0))
    return p


def eclipse_lens_projector():
    p = Part('eclipse_lens_projector')
    _add_comp(p, 'body', 'eclipse_obsidian', _bevel_slab(0.0, -0.02, 0.0, 0.24, 0.24, 0.18, ch=0.038))
    _add_comp(p, 'baffle_top', 'eclipse_violet', _bevel_slab(0.0, 0.10, 0.095, 0.26, 0.11, 0.026, ch=0.006))
    _add_comp(p, 'baffle_bot', 'eclipse_violet', _bevel_slab(0.0, 0.10, -0.095, 0.26, 0.11, 0.026, ch=0.006))
    _add_comp(p, 'trim_rim', 'eclipse_trim', _bevel_slab(0.0, 0.095, 0.0, 0.25, 0.028, 0.16, ch=0.016))
    _add_comp(p, 'emitter_lens', 'eclipse_corona', _bevel_slab(0.0, 0.102, 0.0, 0.18, 0.024, 0.095, ch=0.008))
    return p


BUILDERS = {
    'eclipse_phase_arc': eclipse_phase_arc,
    'eclipse_overhead_ring': eclipse_overhead_ring,
    'eclipse_spine_bar': eclipse_spine_bar,
    'eclipse_anchor_node': eclipse_anchor_node,
    'eclipse_monolith_pillar': eclipse_monolith_pillar,
    'eclipse_archive_vault': eclipse_archive_vault,
    'eclipse_shade_baffle': eclipse_shade_baffle,
    'eclipse_tether_emitter': eclipse_tether_emitter,
    'eclipse_grav_pylon': eclipse_grav_pylon,
    'eclipse_crown_projector': eclipse_crown_projector,
    'eclipse_phase_beacon': eclipse_phase_beacon,
    'eclipse_lens_projector': eclipse_lens_projector,
}
