"""Glasswright Prism Kiln zero-G orbital bay kit (issue 3648, refs 3598, 3245).

Builds 13 sculpted blown-glass and faceted prism-lattice meshes for the Glasswrights
(ithar) zero-G orbital bay: true-proportion tapered Venetian drawn-cane kiln arches
with smoothly inset faceted prism-glass coves (zero glued-on studs per R196), curved
overhead blown-glass vault bridges, twisted prism-lattice alignment ribs, optical
astrolabe lens junctions, fluted blown-glass kiln furnace spires, a rear arched
stained-glass refraction gallery, curved overhead pearl-nacre reflector vaults,
braided spun crystalline filament tethers, lower perimeter tuning-fork prism kiln
pylons, swept double-arch blown-glass cantilever canes, an overhead astrolabe kiln
calibrator crown, cut-crystal refraction beacons, and sculptural hooded optical lamps.

Zero human industrial steel girders, zero bolts/rivets, zero rust/smoke/flame,
and zero transparent-pass sorting hazards (opaque pearl-nacre, brushed silver
filigree, smoked optical glass, faceted gold/cyan prism glass, and controlled
stored-light refraction emitters per R337/R431/R549/R572).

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

from geom import Part, frame, moved, revolve  # noqa: E402


def _join(vf_list):
    verts, faces = [], []
    for v, f in vf_list:
        off = len(verts)
        verts.extend(v)
        faces.extend(tuple(off + idx for idx in poly) for poly in f)
    return verts, faces


def _add_comp(part, name, mat, vf, smooth=True):
    v, f = vf
    part.comps.append(dict(
        name=name,
        role='body',
        mat=mat,
        verts=[Vector(p) for p in v],
        faces=f,
        smooth=smooth,
    ))


def _frames(pts, ref_up=None):
    pts = [Vector(p) for p in pts]
    k = len(pts)
    tangents = []
    for i in range(k):
        d = pts[min(i + 1, k - 1)] - pts[max(i - 1, 0)]
        tangents.append(d.normalized() if d.length > 1e-8 else Vector((0.0, 1.0, 0.0)))
    if ref_up is not None:
        u0 = Vector(ref_up)
        n0 = u0 - tangents[0] * u0.dot(tangents[0])
        if n0.length < 1e-6:
            n0 = tangents[0].orthogonal()
        n0.normalize()
    else:
        n0 = tangents[0].orthogonal().normalized()
    normals = [n0]
    for i in range(1, k):
        t = tangents[i]
        nxt = normals[-1] - t * normals[-1].dot(t)
        if nxt.length < 1e-6:
            nxt = t.orthogonal()
        normals.append(nxt.normalized())
    binormals = [t.cross(n).normalized() for t, n in zip(tangents, normals)]
    return pts, tangents, normals, binormals


def _drawn_cane(pts, rx_list, rz_list=None, seg=14, flute_amp=0.0, flute_n=0,
                twist=0.0, cap0=True, cap1=True, ref_up=None):
    if rz_list is None:
        rz_list = rx_list
    pts, T, N, B = _frames(pts, ref_up=ref_up)
    verts, faces = [], []
    k = len(pts)
    for i, (pt, n_vec, b_vec, rx, rz) in enumerate(zip(pts, N, B, rx_list, rz_list)):
        u = i / max(1, k - 1)
        ph = twist * u
        for j in range(seg):
            ang = math.tau * j / seg + ph
            mod = 1.0 + flute_amp * math.cos(flute_n * (ang - ph)) if flute_n > 0 else 1.0
            p = pt + b_vec * (math.cos(ang) * rx * mod) + n_vec * (math.sin(ang) * rz * mod)
            verts.append((p.x, p.y, p.z))
    for i in range(k - 1):
        r0, r1 = i * seg, (i + 1) * seg
        for j in range(seg):
            j2 = (j + 1) % seg
            faces.append((r0 + j, r0 + j2, r1 + j2, r1 + j))
    if cap0:
        c0 = len(verts)
        verts.append((pts[0].x, pts[0].y, pts[0].z))
        for j in range(seg):
            faces.append((c0, (j + 1) % seg, j))
    if cap1:
        c1 = len(verts)
        verts.append((pts[-1].x, pts[-1].y, pts[-1].z))
        off = (k - 1) * seg
        for j in range(seg):
            faces.append((c1, off + j, off + (j + 1) % seg))
    return verts, faces


def _swept_ribbon_xz(pts, profile_uv, scales, ref_center=(-2.5, 0.0, 0.0), cap0=True, cap1=True):
    """Sweep a smooth/faceted cross-section along an X-Z arch with per-station scale."""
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


def _cut_prism_gem(center, rx, ry, rz, sides=6, phase=0.0):
    cx, cy, cz = center
    verts = [(cx, cy, cz - rz)]
    for z_off, rad_sc in ((-rz * 0.36, 0.92), (0.0, 1.0), (rz * 0.36, 0.92)):
        for i in range(sides):
            a = math.tau * i / sides + phase
            verts.append((cx + rx * rad_sc * math.cos(a), cy + ry * rad_sc * math.sin(a), cz + z_off))
    verts.append((cx, cy, cz + rz))
    faces = []
    for i in range(sides):
        faces.append((0, 1 + (i + 1) % sides, 1 + i))
    for ring in range(2):
        r0 = 1 + ring * sides
        r1 = 1 + (ring + 1) * sides
        for i in range(sides):
            i2 = (i + 1) % sides
            faces.append((r0 + i, r0 + i2, r1 + i2, r1 + i))
    top = len(verts) - 1
    off = 1 + 2 * sides
    for i in range(sides):
        faces.append((off + i, off + (i + 1) % sides, top))
    return verts, faces


def _torus_ring(radius, tube_r, major_seg=20, minor_seg=10, axis='Z', flat=1.0):
    verts, faces = [], []
    for i in range(major_seg):
        u = math.tau * i / major_seg
        cu, su = math.cos(u), math.sin(u)
        for j in range(minor_seg):
            v = math.tau * j / minor_seg
            cv, sv = math.cos(v), math.sin(v)
            rr = radius + tube_r * cv
            zz = tube_r * flat * sv
            if axis == 'Z':
                verts.append((rr * cu, rr * su, zz))
            elif axis == 'Y':
                verts.append((rr * cu, zz, rr * su))
            else:
                verts.append((zz, rr * cu, rr * su))
    for i in range(major_seg):
        i2 = (i + 1) % major_seg
        r0, r1 = i * minor_seg, i2 * minor_seg
        for j in range(minor_seg):
            j2 = (j + 1) % minor_seg
            faces.append((r0 + j, r1 + j, r1 + j2, r0 + j2))
    return verts, faces


def _zrev(profile, n=16, closed=False, cap0=False, cap1=False, phase=0.0):
    return revolve(profile, n=n, closed=closed, cap0=cap0, cap1=cap1, phase=phase, axis='Z')


# ---------------------------------------------------------------------------
# 1. glass_kiln_arch: True-proportion tapered Venetian blown-glass kiln arch rib
#    Anchored on the outer flank at local x = 0.0, z = 0.0 (placed at x = +bay_side on right
#    and rotated 180 deg around Godot Y at x = -bay_side on left, near-1.0 scale!).
#    Continuous drawn pearl-nacre twin ribbons cradling seamlessly inset elongated stained
#    gold & cyan kiln-glass coves (R196: grown/blown-in, zero glued-on studs!).
# ---------------------------------------------------------------------------
def glass_kiln_arch():
    p = Part('glass_kiln_arch')
    steps = 22
    half_h = 2.05
    pts = []
    scales = []
    for i in range(steps + 1):
        t = -1.0 + 2.0 * i / steps
        a = abs(t)
        if a <= 0.46:
            x = 0.06 * math.cos(t * math.pi / 0.92)
        else:
            u = (a - 0.46) / 0.54
            x = -1.44 * (u ** 1.65)
        pts.append(Vector((x, 0.0, t * half_h)))
        # Gracefully drawn pointed blown-glass cane tips at both crown and keel
        scales.append(max(0.18, 1.0 - 0.82 * (a ** 2.3)))

    # Sculpted fluted outer pearl-nacre blown-glass arch ribbon
    pearl_prof = [
        (-0.085, -0.145),
        (0.020, -0.175),
        (0.135, -0.125),
        (0.178, 0.0),
        (0.135, 0.125),
        (0.020, 0.175),
        (-0.085, 0.145),
        (-0.045, 0.085),
        (-0.045, -0.085),
    ]
    _add_comp(p, 'pearl_arch_body', 'glass_pearl', _swept_ribbon_xz(pts, pearl_prof, scales), smooth=True)

    # Outer drawn champagne-pearl crest cane flowing smoothly over the pearl arch
    champ_prof = [
        (0.125, -0.065),
        (0.225, -0.042),
        (0.252, 0.0),
        (0.225, 0.042),
        (0.125, 0.065),
    ]
    _add_comp(p, 'champagne_crest', 'glass_champagne', _swept_ribbon_xz(pts, champ_prof, scales), smooth=True)

    # Twin fine silver filigree edge ribbons hugging front and back cove lips
    for sy_name, sy in (('f', -1.0), ('b', 1.0)):
        lip_prof = [
            (-0.102, sy * 0.122),
            (-0.072, sy * 0.158),
            (-0.042, sy * 0.142),
            (-0.068, sy * 0.106),
        ]
        if sy < 0:
            lip_prof = list(reversed(lip_prof))
        _add_comp(p, f'silver_lip_{sy_name}', 'glass_silver', _swept_ribbon_xz(pts[1:-1], lip_prof, scales[1:-1]), smooth=True)

    # Three seamlessly INSET elongated faceted stained kiln-glass coves nestled INSIDE the inner arch channel!
    # Lower cove = warm kiln gold, middle waist cove = iridescent seafoam-cyan, upper cove = warm kiln gold
    cove_prof = [
        (-0.132, 0.0),
        (-0.102, -0.082),
        (-0.045, -0.102),
        (-0.045, 0.102),
        (-0.102, 0.082),
    ]
    glow_prof = [
        (-0.144, 0.0),
        (-0.122, -0.042),
        (-0.102, 0.0),
        (-0.122, 0.042),
    ]
    coves = (
        ('lo_gold', 2, 7, 'glass_prism_gold', 'glass_emit_gold'),
        ('mid_cyan', 8, 14, 'glass_prism_cyan', 'glass_emit_cyan'),
        ('hi_gold', 15, 20, 'glass_prism_gold', 'glass_emit_gold'),
    )
    for cname, ia, ib, pmat, emat in coves:
        sub_pts = pts[ia:ib + 1]
        # Pinched leaf-shaped taper at both ends of each cove so it grows smoothly out of the pearl!
        n_sub = len(sub_pts)
        sub_sc = []
        for j in range(n_sub):
            u = j / max(1, n_sub - 1)
            leaf = math.sin(u * math.pi) ** 0.55
            sub_sc.append(scales[ia + j] * max(0.15, leaf))
        _add_comp(p, f'cove_{cname}', pmat, _swept_ribbon_xz(sub_pts, cove_prof, sub_sc), smooth=False)
        _add_comp(p, f'glow_{cname}', emat, _swept_ribbon_xz(sub_pts, glow_prof, sub_sc), smooth=False)
    return p


# ---------------------------------------------------------------------------
# 2. glass_overhead_vault: Sweeping curved blown-glass overhead bridge arch
#    Spans x = -3.0..+3.0 with a graceful cathedral glass crown curve (z = -0.04..+0.20).
# ---------------------------------------------------------------------------
def glass_overhead_vault():
    p = Part('glass_overhead_vault')
    steps = 18
    pts = []
    scales = []
    for i in range(steps + 1):
        t = -1.0 + 2.0 * i / steps
        x = t * 3.0
        z = 0.20 * math.cos(t * math.pi * 0.5) - 0.04
        pts.append(Vector((x, 0.0, z)))
        scales.append(0.84 + 0.26 * math.cos(t * math.pi * 0.5))

    vault_prof = [
        (-0.082, -0.125),
        (0.025, -0.145),
        (0.128, -0.095),
        (0.155, 0.0),
        (0.128, 0.095),
        (0.025, 0.145),
        (-0.082, 0.125),
        (-0.042, 0.065),
        (-0.042, -0.065),
    ]
    _add_comp(p, 'vault_pearl', 'glass_pearl',
              _swept_ribbon_xz(pts, vault_prof, scales, ref_center=(0.0, 0.0, -3.8)), smooth=True)

    # Recessed faceted cyan-gold refraction soffit running smoothly along underside of vault
    soffit_prof = [
        (-0.112, 0.0),
        (-0.085, -0.058),
        (-0.045, -0.068),
        (-0.045, 0.068),
        (-0.085, 0.058),
    ]
    _add_comp(p, 'vault_prism_soffit', 'glass_prism_cyan',
              _swept_ribbon_xz(pts[2:-2], soffit_prof, scales[2:-2], ref_center=(0.0, 0.0, -3.8)), smooth=False)
    glow_prof = [(-0.120, 0.0), (-0.102, -0.026), (-0.088, 0.0), (-0.102, 0.026)]
    _add_comp(p, 'vault_emit_line', 'glass_emit_gold',
              _swept_ribbon_xz(pts[3:-3], glow_prof, scales[3:-3], ref_center=(0.0, 0.0, -3.8)), smooth=False)

    # Silver optical collars spaced along the arch
    rings = [moved(_torus_ring(0.155, 0.020, major_seg=18, minor_seg=8, axis='X'), Matrix.Translation(pts[idx]))
             for idx in (4, 9, 14)]
    _add_comp(p, 'vault_silver_rings', 'glass_silver', _join(rings), smooth=True)
    return p


# ---------------------------------------------------------------------------
# 3. glass_prism_rib: Modular twisted faceted prism-lattice alignment strut (len 1.0 along +Y)
# ---------------------------------------------------------------------------
def glass_prism_rib():
    p = Part('glass_prism_rib')
    steps = 12
    pts = [Vector((0.0, -0.5 + i / steps, 0.0)) for i in range(steps + 1)]
    _add_comp(p, 'optical_core', 'glass_smoke',
              _drawn_cane(pts, [0.048] * len(pts), seg=10, ref_up=(0, 0, 1)), smooth=True)

    canes = []
    for ci in range(3):
        base_a = math.tau * ci / 3.0
        c_pts = [Vector((math.cos(base_a + (i / steps) * math.pi * 1.3333) * 0.092,
                         -0.5 + i / steps,
                         math.sin(base_a + (i / steps) * math.pi * 1.3333) * 0.092))
                 for i in range(steps + 1)]
        canes.append(_drawn_cane(c_pts, [0.032] * len(c_pts), seg=8, ref_up=(0, 0, 1)))
    _add_comp(p, 'spiral_canes', 'glass_pearl', _join(canes), smooth=True)

    collars = [moved(_torus_ring(0.105, 0.020, major_seg=16, minor_seg=8, axis='Y'), Matrix.Translation((0.0, yc, 0.0)))
               for yc in (-0.47, 0.0, 0.47)]
    _add_comp(p, 'silver_collars', 'glass_silver', _join(collars), smooth=True)
    _add_comp(p, 'lattice_prism_cyan', 'glass_prism_cyan', _cut_prism_gem((0.0, -0.24, 0.0), 0.068, 0.092, 0.068, sides=6), smooth=False)
    _add_comp(p, 'lattice_prism_gold', 'glass_prism_gold', _cut_prism_gem((0.0, 0.24, 0.0), 0.068, 0.092, 0.068, sides=6, phase=math.pi / 6.0), smooth=False)
    return p


# ---------------------------------------------------------------------------
# 4. glass_lens_node: Concentric spun pearl-and-silver astrolabe optical junction orb
# ---------------------------------------------------------------------------
def glass_lens_node():
    p = Part('glass_lens_node')
    _add_comp(p, 'outer_ring_z', 'glass_pearl', _torus_ring(0.18, 0.038, major_seg=20, minor_seg=10, axis='Z'), smooth=True)
    _add_comp(p, 'outer_ring_y', 'glass_champagne', _torus_ring(0.17, 0.032, major_seg=20, minor_seg=10, axis='Y'), smooth=True)
    _add_comp(p, 'silver_meridian', 'glass_silver', _torus_ring(0.195, 0.016, major_seg=20, minor_seg=8, axis='X'), smooth=True)
    _add_comp(p, 'core_prism', 'glass_prism_cyan', _cut_prism_gem((0.0, 0.0, 0.0), 0.115, 0.115, 0.125, sides=8), smooth=False)
    _add_comp(p, 'core_glow', 'glass_emit_gold', _cut_prism_gem((0.0, -0.055, 0.0), 0.058, 0.058, 0.058, sides=6), smooth=False)
    return p


# ---------------------------------------------------------------------------
# 5. glass_kiln_spire: Tall fluted blown-glass kiln furnace spire (height ~4.0)
# ---------------------------------------------------------------------------
def glass_kiln_spire():
    p = Part('glass_kiln_spire')
    prof = [
        (-1.98, 0.36), (-1.78, 0.42), (-1.42, 0.30), (-0.95, 0.34),
        (-0.35, 0.28), (0.28, 0.34), (0.95, 0.40), (1.42, 0.32),
        (1.78, 0.22), (1.98, 0.12), (2.22, 0.015),
    ]
    _add_comp(p, 'spire_pearl', 'glass_pearl', _zrev(prof, n=16, cap0=True, cap1=True), smooth=True)

    ribs = []
    for ang in (0.0, math.pi * 0.5, math.pi, math.pi * 1.5):
        ca, sa = math.cos(ang), math.sin(ang)
        r_pts, r_rad = [], []
        for i in range(15):
            u = i / 14.0
            z = -1.85 + 3.70 * u
            rad = 0.34 + 0.14 * math.sin(u * math.pi) + 0.05 * math.cos(u * math.tau * 2.0)
            r_pts.append(Vector((ca * rad, sa * rad, z)))
            r_rad.append(0.055 * (1.0 - 0.35 * abs(u - 0.5)))
        ribs.append(_drawn_cane(r_pts, r_rad, seg=10, ref_up=(ca, sa, 0)))
    _add_comp(p, 'flute_ribs', 'glass_champagne', _join(ribs), smooth=True)

    collars, gold_chambers, cyan_chambers, emit_gold, emit_cyan = [], [], [], [], []
    for ti, zc in enumerate((-1.25, -0.45, 0.35, 1.12)):
        rr = 0.38 if ti == 3 else 0.34
        collars.append(moved(_torus_ring(rr, 0.026, major_seg=18, minor_seg=8, axis='Z'), Matrix.Translation((0, 0, zc - 0.22))))
        collars.append(moved(_torus_ring(rr, 0.026, major_seg=18, minor_seg=8, axis='Z'), Matrix.Translation((0, 0, zc + 0.22))))
        for face_pos in ((0.0, -rr * 0.90, zc), (-rr * 0.90, 0.0, zc)):
            gem = _cut_prism_gem(face_pos, 0.115, 0.115, 0.21, sides=6)
            if ti % 2 == 0:
                gold_chambers.append(gem)
                emit_gold.append(_cut_prism_gem((face_pos[0] * 1.03, face_pos[1] * 1.03, zc), 0.064, 0.064, 0.135, sides=6))
            else:
                cyan_chambers.append(gem)
                emit_cyan.append(_cut_prism_gem((face_pos[0] * 1.03, face_pos[1] * 1.03, zc), 0.064, 0.064, 0.135, sides=6))
    _add_comp(p, 'silver_collars', 'glass_silver', _join(collars), smooth=True)
    _add_comp(p, 'kiln_chambers_gold', 'glass_prism_gold', _join(gold_chambers), smooth=False)
    _add_comp(p, 'kiln_chambers_cyan', 'glass_prism_cyan', _join(cyan_chambers), smooth=False)
    _add_comp(p, 'kiln_emit_gold', 'glass_emit_gold', _join(emit_gold), smooth=False)
    _add_comp(p, 'kiln_emit_cyan', 'glass_emit_cyan', _join(emit_cyan), smooth=False)

    _add_comp(p, 'crown_halo', 'glass_silver',
              moved(_torus_ring(0.24, 0.020, major_seg=18, minor_seg=8, axis='Y'), Matrix.Translation((0, 0, 2.02))), smooth=True)
    _add_comp(p, 'crown_gem', 'glass_emit_prism', _cut_prism_gem((0.0, 0.0, 2.02), 0.095, 0.095, 0.165, sides=6), smooth=False)
    return p


# ---------------------------------------------------------------------------
# 6. glass_refraction_gallery: Rear arched stained-glass kiln furnace gallery
#    Elongated seamlessly inset stained kiln-glass leaf coves inside flowing pearl ribbons!
# ---------------------------------------------------------------------------
def glass_refraction_gallery():
    p = Part('glass_refraction_gallery')
    pts = [Vector((-1.72 + 3.44 * i / 14.0, -0.05 * math.cos(i * math.pi / 14.0), 0.10 * math.sin(i * math.pi / 14.0)))
           for i in range(15)]
    rx = [0.22 + 0.09 * math.sin(i * math.pi / 14.0) for i in range(15)]
    rz = [0.22 + 0.08 * math.sin(i * math.pi / 14.0) for i in range(15)]
    _add_comp(p, 'gallery_pearl', 'glass_pearl',
              _drawn_cane(pts, rx, rz, seg=14, flute_amp=0.06, flute_n=6, ref_up=(0, 0, 1)), smooth=True)

    # Flowing upper & lower champagne-pearl cornice ribbons framing the stained-glass kiln coves
    cornices = []
    for sz in (-0.26, 0.28):
        c_pts = [Vector((-1.66 + 3.32 * i / 12.0, -0.20, sz + 0.08 * math.sin(i * math.pi / 12.0))) for i in range(13)]
        cornices.append(_drawn_cane(c_pts, [0.044] * len(c_pts), [0.032] * len(c_pts), seg=10, ref_up=(0, 0, 1)))
    _add_comp(p, 'champagne_cornices', 'glass_champagne', _join(cornices), smooth=True)

    # Inset stained kiln-glass coves flush along front face (-Y), framed by delicate silver arches
    g_panes, c_panes, g_emit, c_emit, ribs = [], [], [], [], []
    for b in range(5):
        xc = -1.24 + b * 0.62
        u = (b + 0.5) / 5.0
        yc_body = -0.05 * math.cos(u * math.pi)
        r_body = 0.22 + 0.09 * math.sin(u * math.pi)
        zc = 0.08 * math.sin(u * math.pi)
        # Wide shallow horizontal leaf-shaped stained glass inset cleanly proud of curved pearl barrel
        gem = _cut_prism_gem((xc, yc_body - r_body * 0.92, zc), 0.24, 0.085, 0.145, sides=6)
        core = _cut_prism_gem((xc, yc_body - r_body * 1.10, zc), 0.15, 0.045, 0.082, sides=6)
        if b % 2 == 0:
            g_panes.append(gem)
            g_emit.append(core)
        else:
            c_panes.append(gem)
            c_emit.append(core)
    for i in range(6):
        xr = -1.55 + i * 0.62
        ribs.append(moved(_torus_ring(0.28, 0.024, major_seg=16, minor_seg=8, axis='X'), Matrix.Translation((xr, 0.0, 0.05))))
    _add_comp(p, 'silver_ribs', 'glass_silver', _join(ribs), smooth=True)
    _add_comp(p, 'panes_gold', 'glass_prism_gold', _join(g_panes), smooth=False)
    _add_comp(p, 'panes_cyan', 'glass_prism_cyan', _join(c_panes), smooth=False)
    _add_comp(p, 'emit_gold', 'glass_emit_gold', _join(g_emit), smooth=False)
    _add_comp(p, 'emit_cyan', 'glass_emit_cyan', _join(c_emit), smooth=False)
    return p


# ---------------------------------------------------------------------------
# 7. glass_canopy_lens: Overhead sculpted blown-glass kiln reflector hood
# ---------------------------------------------------------------------------
def glass_canopy_lens():
    p = Part('glass_canopy_lens')
    arches = []
    for sy in (-0.32, 0.0, 0.32):
        a_pts = [Vector((-0.52 + 1.04 * i / 10.0, sy, 0.08 * math.sin(i * math.pi / 10.0))) for i in range(11)]
        arches.append(_drawn_cane(a_pts, [0.068] * len(a_pts), [0.14] * len(a_pts), seg=10, ref_up=(0, 1, 0)))
    _add_comp(p, 'vault_pearl', 'glass_pearl', _join(arches), smooth=True)
    ribs = [_drawn_cane([Vector((sx, -0.46, 0.02)), Vector((sx, 0.0, 0.095)), Vector((sx, 0.46, 0.02))],
                        [0.028] * 3, seg=8, ref_up=(0, 0, 1)) for sx in (-0.42, 0.0, 0.42)]
    _add_comp(p, 'silver_ribs', 'glass_silver', _join(ribs), smooth=True)
    _add_comp(p, 'center_prism', 'glass_prism_cyan', _cut_prism_gem((0.0, 0.0, -0.02), 0.34, 0.24, 0.055, sides=8), smooth=False)
    _add_comp(p, 'center_glow', 'glass_emit_gold', _cut_prism_gem((0.0, 0.0, -0.052), 0.20, 0.12, 0.028, sides=6), smooth=False)
    return p


# ---------------------------------------------------------------------------
# 8. glass_filament_tether: Spun crystalline filament tether (reach 1.0 along +Y)
# ---------------------------------------------------------------------------
def glass_filament_tether():
    p = Part('glass_filament_tether')
    _add_comp(p, 'root_goblet', 'glass_pearl',
              moved(_zrev([(-0.06, 0.145), (0.04, 0.125), (0.14, 0.085)], n=14, cap0=True, cap1=True),
                    Matrix.Rotation(-math.pi * 0.5, 4, 'X')), smooth=True)
    _add_comp(p, 'root_silver', 'glass_silver',
              moved(_torus_ring(0.135, 0.020, major_seg=16, minor_seg=8, axis='Y'), Matrix.Translation((0.0, 0.06, 0.0))),
              smooth=True)

    fil_pearl, fil_silver = [], []
    steps = 16
    for phase, target, rad in ((0.0, fil_pearl, 0.032), (math.pi, fil_pearl, 0.028), (math.pi * 0.5, fil_silver, 0.015)):
        pts, rads = [], []
        for i in range(steps + 1):
            u = i / steps
            env = (0.058 * (1.0 - 0.55 * u)) * math.sin(u * math.pi * 0.88 + 0.18)
            ang = phase + u * math.tau * 1.35
            pts.append(Vector((math.cos(ang) * env, 0.08 + 0.80 * u, 0.11 * math.sin(u * math.pi) + math.sin(ang) * env)))
            rads.append(rad * (1.0 - 0.30 * u))
        target.append(_drawn_cane(pts, rads, seg=8, ref_up=(0, 0, 1)))
    _add_comp(p, 'spun_filaments', 'glass_champagne', _join(fil_pearl), smooth=True)
    _add_comp(p, 'silver_strand', 'glass_silver', _join(fil_silver), smooth=True)

    _add_comp(p, 'tip_collar', 'glass_silver',
              moved(_torus_ring(0.082, 0.018, major_seg=16, minor_seg=8, axis='Y'), Matrix.Translation((0.0, 0.89, 0.02))),
              smooth=True)
    _add_comp(p, 'tip_prism', 'glass_prism_gold', _cut_prism_gem((0.0, 0.92, 0.02), 0.068, 0.072, 0.068, sides=6), smooth=False)
    _add_comp(p, 'tip_core', 'glass_emit_cyan', _cut_prism_gem((0.0, 0.96, 0.02), 0.038, 0.038, 0.038, sides=6), smooth=False)
    return p


# ---------------------------------------------------------------------------
# 9. glass_kiln_pylon: Lower perimeter blown-glass kiln tuning-fork emitter pylon (max z <= +0.58)
# ---------------------------------------------------------------------------
def glass_kiln_pylon():
    p = Part('glass_kiln_pylon')
    _add_comp(p, 'base_tulip', 'glass_pearl',
              _zrev([(-0.04, 0.28), (0.04, 0.26), (0.10, 0.18)], n=14, cap0=True, cap1=True), smooth=True)
    _add_comp(p, 'base_ring', 'glass_silver',
              moved(_torus_ring(0.24, 0.020, major_seg=18, minor_seg=8, axis='Z'), Matrix.Translation((0, 0, 0.055))),
              smooth=True)

    forks, silvers = [], []
    for sx in (-1.0, 1.0):
        f_pts = [Vector((sx * 0.08, -0.02, 0.06)), Vector((sx * 0.14, 0.12, 0.24)),
                 Vector((sx * 0.13, 0.28, 0.42)), Vector((sx * 0.09, 0.40, 0.54))]
        forks.append(_drawn_cane(f_pts, [0.058, 0.048, 0.040, 0.024], seg=10, ref_up=(0, 0, 1)))
        silvers.append(_drawn_cane([pt + Vector((sx * 0.035, -0.02, 0.0)) for pt in f_pts], [0.014] * 4, seg=6, ref_up=(0, 0, 1)))
    _add_comp(p, 'tuning_forks', 'glass_champagne', _join(forks), smooth=True)
    _add_comp(p, 'fork_silver', 'glass_silver', _join(silvers), smooth=True)

    aim = Vector((0.0, 0.40, 0.52)).normalized()
    m_gem = frame(Vector((0.0, 0.26, 0.39)), aim, Vector((0, 0, 1)))
    _add_comp(p, 'focal_prism_gold', 'glass_prism_gold',
              moved(_cut_prism_gem((0.0, 0.0, 0.0), 0.135, 0.092, 0.092, sides=6), m_gem), smooth=False)
    _add_comp(p, 'focal_halo', 'glass_silver',
              moved(_torus_ring(0.125, 0.015, major_seg=16, minor_seg=8, axis='X'), m_gem), smooth=True)
    _add_comp(p, 'focal_core', 'glass_emit_gold',
              moved(_cut_prism_gem((0.08, 0.0, 0.0), 0.055, 0.048, 0.048, sides=6), m_gem), smooth=False)
    return p


# ---------------------------------------------------------------------------
# 10. glass_cantilever_cane: Swept blown-glass double-arch cantilever bracket (reach 1.0 along +Y)
# ---------------------------------------------------------------------------
def glass_cantilever_cane():
    p = Part('glass_cantilever_cane')
    _add_comp(p, 'mount_collar', 'glass_silver', _torus_ring(0.16, 0.032, major_seg=16, minor_seg=8, axis='Y'), smooth=True)
    canes = [_drawn_cane([Vector((sx, 0.0, 0.04)), Vector((sx * 0.90, 0.48, 0.075)), Vector((sx * 0.78, 0.94, 0.025))],
                         [0.042, 0.036, 0.038], seg=10, ref_up=(0, 0, 1)) for sx in (-0.095, 0.095)]
    _add_comp(p, 'upper_canes', 'glass_pearl', _join(canes), smooth=True)
    arch_pts = [Vector((0.0, 0.02, -0.22)), Vector((0.0, 0.46, -0.13)), Vector((0.0, 0.92, -0.02))]
    _add_comp(p, 'lower_arch', 'glass_champagne', _drawn_cane(arch_pts, [0.058, 0.046, 0.044], seg=10, ref_up=(0, 0, 1)), smooth=True)
    _add_comp(p, 'tip_pad', 'glass_pearl',
              moved(_zrev([(-0.04, 0.22), (0.04, 0.24), (0.08, 0.20)], n=14, cap0=True, cap1=True),
                    Matrix.Translation((0.0, 0.94, 0.01))), smooth=True)
    _add_comp(p, 'mid_prism', 'glass_prism_cyan', _cut_prism_gem((0.0, 0.48, -0.02), 0.085, 0.070, 0.085, sides=6), smooth=False)
    return p


# ---------------------------------------------------------------------------
# 11. glass_prism_crown: Overhead optical astrolabe kiln-calibrator (max drop z = -0.80)
# ---------------------------------------------------------------------------
def glass_prism_crown():
    p = Part('glass_prism_crown')
    cradle_pts = [Vector((-0.44, 0.0, 0.02)), Vector((0.0, 0.0, -0.14)), Vector((0.44, 0.0, 0.02))]
    _add_comp(p, 'cradle_cane', 'glass_pearl', _drawn_cane(cradle_pts, [0.068, 0.085, 0.068], seg=12, ref_up=(0, 1, 0)), smooth=True)
    _add_comp(p, 'ring_outer', 'glass_champagne',
              moved(_torus_ring(0.24, 0.028, major_seg=20, minor_seg=8, axis='Y'), Matrix.Translation((0.0, 0.0, -0.30))), smooth=True)
    _add_comp(p, 'ring_inner', 'glass_silver',
              moved(_torus_ring(0.18, 0.018, major_seg=18, minor_seg=8, axis='Z'), Matrix.Translation((0.0, 0.0, -0.30))), smooth=True)
    _add_comp(p, 'gimbal_prism', 'glass_emit_gold', _cut_prism_gem((0.0, 0.0, -0.30), 0.088, 0.088, 0.115, sides=6), smooth=False)

    arm_pts = [Vector((-0.08, -0.02, -0.32)), Vector((-0.34, -0.16, -0.50)), Vector((-0.56, -0.36, -0.66)), Vector((-0.66, -0.48, -0.76))]
    _add_comp(p, 'calibrator_cane', 'glass_pearl', _drawn_cane(arm_pts, [0.065, 0.056, 0.044, 0.036], seg=12, ref_up=(0, 0, 1)), smooth=True)
    _add_comp(p, 'calibrator_silver', 'glass_silver',
              _drawn_cane([pt + Vector((0.0, 0.0, 0.048)) for pt in arm_pts], [0.015] * 4, seg=8, ref_up=(0, 0, 1)), smooth=True)

    w = arm_pts[-1]
    _add_comp(p, 'wrist_ring', 'glass_silver',
              moved(_torus_ring(0.095, 0.016, major_seg=16, minor_seg=8, axis='Z'), Matrix.Translation(w)), smooth=True)
    _add_comp(p, 'wrist_prism', 'glass_prism_cyan', _cut_prism_gem((w.x, w.y, w.z - 0.015), 0.062, 0.062, 0.055, sides=6), smooth=False)
    _add_comp(p, 'wrist_emitter', 'glass_emit_prism', _cut_prism_gem((w.x - 0.02, w.y - 0.03, w.z - 0.05), 0.034, 0.034, 0.038, sides=6), smooth=False)
    return p


# ---------------------------------------------------------------------------
# 12 & 13. glass_refraction_beacon & glass_kiln_lamp
# ---------------------------------------------------------------------------
def glass_refraction_beacon():
    p = Part('glass_refraction_beacon')
    _add_comp(p, 'calyx_base', 'glass_pearl',
              _zrev([(-0.08, 0.105), (-0.01, 0.085), (0.03, 0.095)], n=12, cap0=True, cap1=True), smooth=True)
    _add_comp(p, 'silver_halo', 'glass_silver',
              moved(_torus_ring(0.088, 0.012, major_seg=16, minor_seg=8, axis='Z'), Matrix.Translation((0, 0, 0.055))), smooth=True)
    _add_comp(p, 'prism_body', 'glass_prism_gold', _cut_prism_gem((0.0, 0.0, 0.095), 0.068, 0.068, 0.072, sides=6), smooth=False)
    _add_comp(p, 'prism_core', 'glass_emit_gold', _cut_prism_gem((0.0, 0.0, 0.115), 0.040, 0.040, 0.044, sides=6), smooth=False)
    return p


def glass_kiln_lamp():
    p = Part('glass_kiln_lamp')
    _add_comp(p, 'hood_pearl', 'glass_pearl',
              moved(_zrev([(-0.14, 0.085), (-0.04, 0.145), (0.08, 0.155), (0.12, 0.115)], n=14, cap0=True, cap1=True),
                    Matrix.Rotation(-math.pi * 0.5, 4, 'X')), smooth=True)
    _add_comp(p, 'rim_silver', 'glass_silver',
              moved(_torus_ring(0.148, 0.018, major_seg=16, minor_seg=8, axis='Y'), Matrix.Translation((0.0, 0.09, 0.0))), smooth=True)
    _add_comp(p, 'lens_gem', 'glass_emit_prism', _cut_prism_gem((0.0, 0.085, 0.0), 0.105, 0.048, 0.105, sides=8), smooth=False)
    return p


BUILDERS = {
    'glass_kiln_arch': glass_kiln_arch,
    'glass_overhead_vault': glass_overhead_vault,
    'glass_prism_rib': glass_prism_rib,
    'glass_lens_node': glass_lens_node,
    'glass_kiln_spire': glass_kiln_spire,
    'glass_refraction_gallery': glass_refraction_gallery,
    'glass_canopy_lens': glass_canopy_lens,
    'glass_filament_tether': glass_filament_tether,
    'glass_kiln_pylon': glass_kiln_pylon,
    'glass_cantilever_cane': glass_cantilever_cane,
    'glass_prism_crown': glass_prism_crown,
    'glass_refraction_beacon': glass_refraction_beacon,
    'glass_kiln_lamp': glass_kiln_lamp,
}
