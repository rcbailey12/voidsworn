"""Chorus Organic Growth Cradle zero-G orbital bay kit (issue 3648, refs 3598, 3245).

Builds 12 sculpted living reef-cradle meshes for the Chorus zero-G orbital bay:
true-proportion tapered curved chitin cradle ribs, sweeping overhead organic bridge
arches, undulating calcified reef spines, cartilaginous root hubs, tiered brooding
anchor columns, an integrated rear nutrient incubator ridge, overhead layered dorsal
carapace fronds, sinuous nutrient tether tendrils, lower perimeter bio-polyp mooring
blossoms, cantilevered sinew-bone ligaments, hooded bioluminescent spore-vein
lanterns, and an overhead dorsal tending cilia cluster.

Zero industrial metal, zero steel girders, zero bolts/rivets, zero gravity floor
plates, zero Tyranid gore horror, and zero neon-lime glow (R542/R549/R558 compliant).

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


# ---------------------------------------------------------------------------
# Organic sculpting geometry primitives (pure mathutils, zero bpy)
# ---------------------------------------------------------------------------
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


def _swept_tube(pts, rx_list, rz_list=None, seg=12, ridge_amp=0.0, ridge_freq=0,
                cap0=True, cap1=True, ref_up=None, twist=0.0):
    if rz_list is None:
        rz_list = rx_list
    pts, T, N, B = _frames(pts, ref_up=ref_up)
    verts, faces = [], []
    k = len(pts)
    for i, (pt, n_vec, b_vec, rx, rz) in enumerate(zip(pts, N, B, rx_list, rz_list)):
        u_t = i / max(1, k - 1)
        ph = twist * u_t
        for j in range(seg):
            ang = math.tau * j / seg + ph
            mod = 1.0 + ridge_amp * math.cos(ridge_freq * (ang - ph)) if ridge_freq > 0 else 1.0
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


def _organic_blob(cx, cy, cz, rx, ry, rz, nu=16, nv=10, amp=0.08, seed=1.0, flute=0):
    verts = [(cx, cy, cz - rz)]
    for j in range(1, nv):
        th = math.pi * j / nv - math.pi * 0.5
        ct, st = math.cos(th), math.sin(th)
        for i in range(nu):
            ph = math.tau * i / nu
            cp, sp = math.cos(ph), math.sin(ph)
            lump = (
                0.55 * math.sin(3.0 * ph + seed * 1.7 + 2.0 * th)
                + 0.45 * math.cos(2.0 * ph - seed * 2.3 + 3.0 * th)
            )
            fl = math.cos(flute * ph) * 0.08 * ct if flute > 0 else 0.0
            k = 1.0 + amp * lump + fl
            verts.append((cx + rx * ct * cp * k, cy + ry * ct * sp * k, cz + rz * st * k))
    verts.append((cx, cy, cz + rz))
    faces = [(0, 1 + (i + 1) % nu, 1 + i) for i in range(nu)]
    for j in range(nv - 2):
        for i in range(nu):
            a = 1 + j * nu + i
            b = 1 + j * nu + (i + 1) % nu
            faces.append((a, b, b + nu, a + nu))
    top = len(verts) - 1
    off = 1 + (nv - 2) * nu
    for i in range(nu):
        faces.append((off + i, off + (i + 1) % nu, top))
    return verts, faces


def _scute_plate(center, tangent, outward, width, length, thickness, crest_h=0.055, curl=0.0):
    """Curved overlapping chitin armadillo scute shield oriented along tangent/outward."""
    t = Vector(tangent).normalized()
    n = Vector(outward)
    n = (n - t * n.dot(t))
    if n.length < 1e-6:
        n = t.orthogonal()
    n.normalize()
    b = t.cross(n).normalized()
    c = Vector(center)

    u_vals = (-0.50, 0.05, 0.50)
    v_vals = (-0.50, -0.26, 0.0, 0.26, 0.50)
    ring_n = 10
    verts = []
    for ui, u in enumerate(u_vals):
        w_sc = 0.84 if ui == 0 else (1.0 if ui == 1 else 0.72)
        lift = crest_h * (0.25 if ui == 0 else (1.0 if ui == 1 else 0.65))
        dip = -curl * (u * u)
        th_local = thickness * (0.85 if ui == 0 else (1.0 if ui == 1 else 0.50))
        for v in v_vals:
            arch = math.cos(v * math.pi)
            keel = (1.0 - abs(v) * 2.0) * crest_h * 0.52
            pt = c + t * (u * length) + b * (v * width * w_sc) + n * (lift * arch + keel + dip + th_local * 0.5)
            verts.append((pt.x, pt.y, pt.z))
        for v in reversed(v_vals):
            arch = math.cos(v * math.pi) * 0.65
            pt = c + t * (u * length) + b * (v * width * w_sc * 0.88) + n * (lift * arch * 0.4 + dip - th_local * 0.5)
            verts.append((pt.x, pt.y, pt.z))

    faces = []
    for ui in range(len(u_vals) - 1):
        r0, r1 = ui * ring_n, (ui + 1) * ring_n
        for j in range(ring_n):
            j2 = (j + 1) % ring_n
            faces.append((r0 + j, r0 + j2, r1 + j2, r1 + j))
    c_root = len(verts)
    p_root = c - t * (0.50 * length)
    verts.append((p_root.x, p_root.y, p_root.z))
    for j in range(ring_n):
        faces.append((c_root, (j + 1) % ring_n, j))
    c_lip = len(verts)
    p_lip = c + t * (0.50 * length) + n * (crest_h * 0.35 - curl * 0.25)
    verts.append((p_lip.x, p_lip.y, p_lip.z))
    off = (len(u_vals) - 1) * ring_n
    for j in range(ring_n):
        faces.append((c_lip, off + j, off + (j + 1) % ring_n))
    return verts, faces


def _puckered_pore(origin, outward, radius=0.075, depth=0.055, seg=10):
    n = Vector(outward).normalized()
    m = frame(origin, n, n.orthogonal())
    lip = revolve([
        (-depth * 0.45, radius * 1.18),
        (0.0, radius * 1.24),
        (depth * 0.36, radius * 1.04),
        (depth * 0.40, radius * 0.72),
        (0.0, radius * 0.52),
        (-depth * 0.50, radius * 0.48),
    ], n=seg, closed=True)
    bore = revolve([
        (-depth * 0.55, radius * 0.50),
        (depth * 0.05, radius * 0.44),
    ], n=seg, cap0=True, cap1=True)
    return moved(lip, m), moved(bore, m)


def _zrev(profile, n=14, closed=False, cap0=False, cap1=False, phase=0.0):
    return revolve(profile, n=n, closed=closed, cap0=cap0, cap1=cap1, phase=phase, axis='Z')


# ---------------------------------------------------------------------------
# 1. chorus_cradle_rib: True-proportion sculpted organic chitin ribcage arch
#    Anchored on the outer flank at local x = 0.0, z = 0.0 (placed at x = +bay_side on right,
#    or rotated 180 deg around Godot Y at x = -bay_side on left, with near-1.0 scale!).
#    Spans z = -2.05..+2.05. Keeps x >= -0.04 across the entire vertical hull band (|z| <= 0.96)
#    then curves gracefully inward overhead and underneath to tapered chitin horn-tips (x = -1.35).
# ---------------------------------------------------------------------------
def chorus_cradle_rib():
    p = Part('chorus_cradle_rib')
    steps = 20
    half_h = 2.05
    pts = []
    rx_list, rz_list = [], []
    for i in range(steps + 1):
        t = -1.0 + 2.0 * i / steps  # -1..+1
        a = abs(t)
        if a <= 0.46:
            x = 0.08 * math.cos(t * math.pi / 0.92)
        else:
            u = (a - 0.46) / 0.54
            x = -1.32 * (u ** 1.75)
        z = t * half_h
        pts.append(Vector((x, 0.0, z)))
        # Gracefully tapered organic rib: thick muscular waist, tapering to sculpted horn tips!
        taper = max(0.22, 1.0 - 0.78 * (abs(t) ** 2.2))
        rx_list.append(0.165 * taper)
        rz_list.append(0.195 * taper)

    # Fibrous olive-umber hide inner trunk
    _add_comp(p, 'core_hide', 'chorus_hide',
              _swept_tube(pts, rx_list, rz_list, seg=12, ridge_amp=0.08, ridge_freq=5, ref_up=(0, 1, 0)))

    pts_v, T, N, B = _frames(pts, ref_up=(0, 1, 0))
    scutes, seams, bio_nodes = [], [], []
    keel_pts, keel_r = [], []

    for idx in range(1, steps):
        pt = pts_v[idx]
        tan = T[idx]
        t_val = -1.0 + 2.0 * idx / steps
        taper = max(0.32, 1.0 - 0.68 * (abs(t_val) ** 2.0))
        # Outward normal in X-Z plane points away from center (-3.0, 0, 0)
        out_xz = Vector((-tan.z, 0.0, tan.x))
        if out_xz.dot(Vector((pt.x + 2.5, 0.0, pt.z * 0.5))) < 0.0:
            out_xz.negate()
        out_xz.normalize()
        in_xz = -out_xz

        # Overlapping calcified chitin armadillo scutes hugging the outer arch spine
        scutes.append(_scute_plate(pt + out_xz * (0.095 * taper), tan, out_xz,
                                   0.40 * taper, 0.38 * (0.65 + 0.35 * taper),
                                   0.085 * taper, crest_h=0.072 * taper, curl=0.035))
        keel_pts.append(pt + out_xz * (0.195 * taper))
        keel_r.append(0.068 * taper)

        # Recessed dark crimson-umber vascular sinew cushions tucked between scutes
        if idx % 2 == 1:
            seams.append(_organic_blob(pt.x + in_xz.x * 0.04, 0.0, pt.z + in_xz.z * 0.04,
                                       0.115 * taper, 0.165 * taper, 0.125 * taper,
                                       nu=10, nv=6, amp=0.07, seed=idx * 1.3))

        # Inner glowing amber-olive bioluminescent spore-vein pocket every 3rd segment
        if idx in (4, 7, 10, 13, 16):
            lip, bore = _puckered_pore(pt + in_xz * (0.145 * taper), in_xz,
                                       radius=0.082 * taper, depth=0.055 * taper, seg=10)
            _add_comp(p, f'pore_lip_{idx}', 'chorus_seam', lip)
            _add_comp(p, f'pore_bore_{idx}', 'chorus_pore', bore)
            gp = pt + in_xz * (0.128 * taper)
            bio_nodes.append(_organic_blob(gp.x, gp.y, gp.z,
                                           0.058 * taper, 0.068 * taper, 0.058 * taper,
                                           nu=10, nv=6, amp=0.05, seed=idx + 2.0))

    _add_comp(p, 'chitin_scutes', 'chorus_chitin', _join(scutes))
    _add_comp(p, 'sinew_seams', 'chorus_seam', _join(seams))
    _add_comp(p, 'spore_nodes', 'chorus_bio_olive', _join(bio_nodes))

    # Prominent weathered ochre-bone dorsal crest running the full sweep of the rib
    _add_comp(p, 'bone_crest', 'chorus_bone',
              _swept_tube(keel_pts, keel_r, [r * 0.72 for r in keel_r], seg=9, ref_up=(0, 1, 0)))

    # Sculpted curved bone horn-tips terminating both crown and keel ends cleanly
    for end_i, sgn in ((0, -1.0), (-1, 1.0)):
        ep = pts_v[end_i]
        et = T[end_i] * sgn
        tip_pts = [ep, ep + et * 0.22 + Vector((-0.06, 0.0, 0.0)), ep + et * 0.44 + Vector((-0.14, 0.0, -0.05 * sgn))]
        _add_comp(p, f'horn_tip_{end_i}', 'chorus_bone',
                  _swept_tube(tip_pts, [0.068, 0.042, 0.008], seg=8, ref_up=(0, 1, 0)))

    # Braided crimson-umber vascular veins hugging front and back flanks
    veins = []
    for sy in (-1.0, 1.0):
        v_pts = [pt + Vector((-0.02, sy * (0.155 * max(0.35, 1.0 - 0.65 * ((-1.0 + 2.0 * i / steps) ** 2))), 0.0))
                 for i, pt in enumerate(pts_v)]
        v_r = [0.036 * max(0.35, 1.0 - 0.60 * ((-1.0 + 2.0 * i / steps) ** 2)) for i in range(len(v_pts))]
        veins.append(_swept_tube(v_pts, v_r, seg=7, ref_up=(1, 0, 0)))
    _add_comp(p, 'flank_veins', 'chorus_seam', _join(veins))
    return p


# ---------------------------------------------------------------------------
# 2. chorus_overhead_arch: Sweeping organic dorsal bridge arch spanning x = -3.0..+3.0
#    Connects left and right flanks overhead at z = -1.0 and z = back so overhead tending
#    cilia, dorsal canopy fronds, and spore lanterns root into real living bone/chitin!
# ---------------------------------------------------------------------------
def chorus_overhead_arch():
    p = Part('chorus_overhead_arch')
    steps = 18
    pts = []
    rx, rz = [], []
    for i in range(steps + 1):
        t = -1.0 + 2.0 * i / steps  # -1..+1
        x = t * 3.0
        # Gentle organic arch curving subtly upward at center (+0.16) and down to -0.08 at flanks
        z = 0.16 * math.cos(t * math.pi * 0.5) - 0.04
        y = 0.04 * math.sin(t * math.pi)
        pts.append(Vector((x, y, z)))
        belly = 0.78 + 0.28 * (1.0 - abs(t) * 0.45)
        rx.append(0.115 * belly)
        rz.append(0.125 * belly)

    _add_comp(p, 'arch_hide', 'chorus_hide',
              _swept_tube(pts, rx, rz, seg=12, ridge_amp=0.07, ridge_freq=5, ref_up=(0, 0, 1)))

    # Dorsal chitin plates + central weathered bone spine crest + underside bioluminescent pores
    scutes, glows = [], []
    for idx in range(2, steps - 1, 2):
        pt = pts[idx]
        scutes.append(_scute_plate(pt + Vector((0, 0, 0.085)), (1, 0, 0), (0, 0, 1), 0.30, 0.42, 0.055, crest_h=0.048))
        if idx in (4, 9, 14):
            glows.append(_organic_blob(pt.x, pt.y - 0.08, pt.z - 0.06, 0.052, 0.048, 0.042, nu=10, nv=6, amp=0.05, seed=idx))
    _add_comp(p, 'arch_chitin', 'chorus_chitin', _join(scutes))
    _add_comp(p, 'arch_spore_glows', 'chorus_bio_olive', _join(glows))

    crest_pts = [pt + Vector((0.0, 0.0, 0.145)) for pt in pts[1:-1]]
    _add_comp(p, 'arch_bone_crest', 'chorus_bone',
              _swept_tube(crest_pts, [0.048] * len(crest_pts), seg=8, ref_up=(0, 0, 1)))
    return p


# ---------------------------------------------------------------------------
# 3. chorus_spine_segment: Modular organic reef-backbone span (len 1.0 along +Y)
# ---------------------------------------------------------------------------
def chorus_spine_segment():
    p = Part('chorus_spine_segment')
    steps = 10
    pts, rx, rz = [], [], []
    for i in range(steps + 1):
        u = i / steps
        y = -0.5 + u
        pts.append(Vector((0.022 * math.sin(u * math.tau), y, 0.014 * math.cos(u * math.tau))))
        swell = 1.0 + 0.18 * math.cos(u * math.tau * 2.0)
        rx.append(0.118 * swell)
        rz.append(0.108 * swell)

    _add_comp(p, 'hide_trunk', 'chorus_hide',
              _swept_tube(pts, rx, rz, seg=12, ridge_amp=0.08, ridge_freq=5, ref_up=(0, 0, 1)))
    scutes, bones = [], []
    for yi in (-0.34, 0.0, 0.34):
        for ang in (0.0, math.tau / 3.0, 2.0 * math.tau / 3.0):
            out_v = Vector((math.cos(ang), 0.0, math.sin(ang)))
            scutes.append(_scute_plate(Vector((0.0, yi, 0.0)) + out_v * 0.085,
                                       (0.0, 1.0, 0.0), out_v, 0.17, 0.30, 0.038, crest_h=0.036))
        bones.append(_organic_blob(0.0, yi, 0.122, 0.048, 0.105, 0.050, nu=10, nv=6, amp=0.08, seed=yi * 9.0))
    _add_comp(p, 'chitin_scales', 'chorus_chitin', _join(scutes))
    _add_comp(p, 'bone_knuckles', 'chorus_bone', _join(bones))

    v_pts = [Vector((math.cos(u * math.tau * 1.5) * 0.122, -0.48 + u * 0.96, math.sin(u * math.tau * 1.5) * 0.116))
             for u in [i / 14.0 for i in range(15)]]
    _add_comp(p, 'vascular_cord', 'chorus_seam', _swept_tube(v_pts, [0.028] * len(v_pts), seg=7, ref_up=(0, 0, 1)))
    return p


# ---------------------------------------------------------------------------
# 4. chorus_root_node: Sculpted cartilaginous reef junction hub
# ---------------------------------------------------------------------------
def chorus_root_node():
    p = Part('chorus_root_node')
    _add_comp(p, 'core_bulb', 'chorus_hide',
              _organic_blob(0.0, 0.0, 0.0, 0.22, 0.22, 0.21, nu=16, nv=10, amp=0.10, seed=3.1, flute=5))
    petals = []
    for i in range(6):
        a = math.tau * i / 6.0
        out_v = Vector((math.cos(a), math.sin(a), 0.25 if i % 2 == 0 else -0.25)).normalized()
        tan_v = Vector((-math.sin(a), math.cos(a), 0.35)).normalized()
        petals.append(_scute_plate(out_v * 0.15, tan_v, out_v, 0.21, 0.25, 0.044, crest_h=0.040))
    _add_comp(p, 'calyx_plates', 'chorus_chitin', _join(petals))
    knobs = [_organic_blob(math.cos(math.tau * i / 4.0) * 0.18, math.sin(math.tau * i / 4.0) * 0.18, 0.0,
                           0.072, 0.072, 0.092, nu=10, nv=6, amp=0.08, seed=i + 2.0) for i in range(4)]
    _add_comp(p, 'bone_knobs', 'chorus_bone', _join(knobs))
    lip, bore = _puckered_pore((0.0, -0.20, 0.0), (0.0, -1.0, 0.0), radius=0.078, depth=0.055, seg=10)
    _add_comp(p, 'front_lip', 'chorus_seam', lip)
    _add_comp(p, 'front_bore', 'chorus_pore', bore)
    _add_comp(p, 'spore_heart', 'chorus_bio_olive',
              _organic_blob(0.0, -0.175, 0.0, 0.052, 0.042, 0.052, nu=10, nv=6, amp=0.05, seed=7.0))
    return p


# ---------------------------------------------------------------------------
# 5. chorus_brood_pillar: Tall living anchor-column flanking rear perimeter (height ~4.0)
# ---------------------------------------------------------------------------
def chorus_brood_pillar():
    p = Part('chorus_brood_pillar')
    pts, rx, rz = [], [], []
    for i in range(17):
        u = i / 16.0
        z = -1.96 + 3.92 * u
        pts.append(Vector((0.06 * math.sin(u * math.pi * 1.4) - 0.04 * (u - 0.5), 0.05 * math.cos(u * math.pi * 1.2), z)))
        taper = 1.22 if u < 0.2 else (1.0 - 0.24 * ((u - 0.2) / 0.8))
        if 0.72 < u < 0.90:
            taper *= 1.18
        rx.append(0.32 * taper)
        rz.append(0.36 * taper)
    _add_comp(p, 'pillar_hide', 'chorus_hide',
              _swept_tube(pts, rx, rz, seg=14, ridge_amp=0.09, ridge_freq=6, ref_up=(0, 1, 0)))

    roots = []
    for ax, ay in ((-0.46, -0.20), (0.38, -0.32), (0.28, 0.42)):
        r_pts = [Vector((ax * 0.28, ay * 0.28, -1.15)), Vector((ax * 0.72, ay * 0.72, -1.58)), Vector((ax, ay, -1.94))]
        roots.append(_swept_tube(r_pts, [0.11, 0.13, 0.085], seg=10, ref_up=(0, 0, 1)))
    _add_comp(p, 'root_buttresses', 'chorus_chitin', _join(roots))

    scutes, seams = [], []
    for ti, zc in enumerate((-1.35, -0.68, -0.02, 0.64, 1.28)):
        rad_x = 0.34 if ti < 3 else (0.38 if ti == 4 else 0.31)
        for ang in (-2.4, -1.57, -0.75, 0.4, 1.57, 2.5):
            out_v = Vector((math.cos(ang), math.sin(ang), 0.18)).normalized()
            base_pt = Vector((math.cos(ang) * rad_x, math.sin(ang) * (rad_x * 1.05), zc))
            scutes.append(_scute_plate(base_pt, (0, 0, 1), out_v, 0.34, 0.56, 0.068, crest_h=0.056, curl=0.03))
        seams.append(_organic_blob(0.0, 0.0, zc - 0.28, rad_x * 0.98, rad_x * 1.04, 0.11, nu=12, nv=6, amp=0.07, seed=ti * 2.1))
    _add_comp(p, 'carapace_tiers', 'chorus_chitin', _join(scutes))
    _add_comp(p, 'tier_seams', 'chorus_seam', _join(seams))

    bio_olive, bio_amber = [], []
    for idx, wz in enumerate((-0.40, 0.30, 1.18)):
        for face_n, pos in (((0, -1, 0), (0.0, -0.37, wz)), ((-1, 0, 0), (-0.34, 0.0, wz))):
            lip, bore = _puckered_pore(pos, face_n, radius=0.105 if idx == 2 else 0.082, depth=0.065, seg=10)
            _add_comp(p, f'gill_lip_{idx}_{face_n[0]}', 'chorus_seam', lip)
            _add_comp(p, f'gill_bore_{idx}_{face_n[0]}', 'chorus_pore', bore)
            in_p = Vector(pos) - Vector(face_n) * 0.012
            target = bio_amber if idx == 2 else bio_olive
            r_g = 0.068 if idx == 2 else 0.052
            target.append(_organic_blob(in_p.x, in_p.y, in_p.z, r_g, r_g, r_g * 1.25, nu=10, nv=6, amp=0.05, seed=idx + 4.0))
    _add_comp(p, 'spore_veins_olive', 'chorus_bio_olive', _join(bio_olive))
    _add_comp(p, 'spore_veins_amber', 'chorus_bio_amber', _join(bio_amber))

    crown_pts = [Vector((0.0, 0.0, 1.65)), Vector((0.05, 0.08, 1.98)), Vector((0.14, 0.16, 2.20))]
    _add_comp(p, 'crown_horn', 'chorus_bone', _swept_tube(crown_pts, [0.16, 0.10, 0.025], seg=10, ref_up=(1, 0, 0)))
    vein_pts = [Vector((0.34, -0.14, -1.75 + 0.32 * i)) + Vector((0.04 * math.sin(i), 0.03 * math.cos(i), 0.0)) for i in range(12)]
    _add_comp(p, 'vascular_trunk', 'chorus_seam', _swept_tube(vein_pts, [0.044] * len(vein_pts), seg=8, ref_up=(1, 0, 0)))
    return p


# ---------------------------------------------------------------------------
# 6. chorus_incubator_sac: Horizontal rear brooding & nutrient gallery (3.40 x 0.65 x 0.65)
# ---------------------------------------------------------------------------
def chorus_incubator_sac():
    p = Part('chorus_incubator_sac')
    pts = [Vector((-1.68 + 3.36 * i / 12.0, 0.06 * math.sin(i * math.pi / 6.0), 0.08 * math.cos(i * math.pi / 12.0))) for i in range(13)]
    rads = [0.24 + 0.08 * math.sin(i * math.pi / 12.0) for i in range(13)]
    _add_comp(p, 'ridge_hide', 'chorus_hide', _swept_tube(pts, rads, [r * 0.92 for r in rads], seg=12, ridge_amp=0.07, ridge_freq=5, ref_up=(0, 0, 1)))

    scutes, sacs, seams, glows = [], [], [], []
    for bi, xc in enumerate((-1.08, 0.0, 1.08)):
        scutes.append(_scute_plate((xc, -0.08, 0.25), (0, -1, -0.25), (0, -0.25, 1), 0.80, 0.68, 0.065, crest_h=0.072, curl=0.06))
        sacs.append(_organic_blob(xc, -0.24, -0.02, 0.35, 0.23, 0.23, nu=14, nv=8, amp=0.09, seed=bi * 3.1 + 1.0, flute=4))
        seams.append(_organic_blob(xc, -0.18, -0.02, 0.38, 0.16, 0.26, nu=12, nv=6, amp=0.06, seed=bi + 2.0))
        lip, bore = _puckered_pore((xc, -0.45, -0.02), (0, -1, 0), radius=0.098, depth=0.06, seg=10)
        _add_comp(p, f'sac_lip_{bi}', 'chorus_seam', lip)
        _add_comp(p, f'sac_bore_{bi}', 'chorus_pore', bore)
        glows.append(_organic_blob(xc, -0.42, -0.02, 0.068, 0.044, 0.062, nu=10, nv=6, amp=0.04, seed=bi + 9.0))
    for xi in (-1.52, -0.54, 0.54, 1.52):
        r_pts = [Vector((xi, 0.28, -0.26)), Vector((xi, 0.0, 0.38)), Vector((xi, -0.34, 0.14))]
        _add_comp(p, f'rib_bone_{xi:.2f}', 'chorus_bone', _swept_tube(r_pts, [0.066, 0.082, 0.052], seg=8, ref_up=(1, 0, 0)))

    _add_comp(p, 'chitin_hoods', 'chorus_chitin', _join(scutes))
    _add_comp(p, 'brood_sacs', 'chorus_membrane', _join(sacs))
    _add_comp(p, 'sac_seams', 'chorus_seam', _join(seams))
    _add_comp(p, 'sac_glows', 'chorus_bio_amber', _join(glows))
    return p


# ---------------------------------------------------------------------------
# 7. chorus_canopy_frond: Layered overhead chitin reef-baffle frond (1.12 x 1.04 x 0.20)
# ---------------------------------------------------------------------------
def chorus_canopy_frond():
    p = Part('chorus_canopy_frond')
    scutes = []
    for yc, zc, w, l in ((-0.22, 0.02, 1.06, 0.56), (0.06, 0.06, 1.14, 0.58), (0.32, 0.02, 0.96, 0.50)):
        scutes.append(_scute_plate((0.0, yc, zc), (0, 1, 0), (0, 0, 1), w, l, 0.056, crest_h=0.062, curl=0.05))
    _add_comp(p, 'frond_plates', 'chorus_chitin', _join(scutes))
    _add_comp(p, 'under_membrane', 'chorus_membrane',
              _organic_blob(0.0, 0.04, -0.025, 0.48, 0.46, 0.055, nu=14, nv=6, amp=0.06, seed=5.5))
    ribs = []
    for sx in (-0.34, 0.0, 0.34):
        r_pts = [Vector((sx * 0.85, -0.44, -0.05)), Vector((sx, 0.0, 0.03)), Vector((sx * 0.92, 0.46, -0.04))]
        ribs.append(_swept_tube(r_pts, [0.042, 0.054, 0.036], seg=8, ref_up=(0, 0, 1)))
    _add_comp(p, 'bone_ribs', 'chorus_bone', _join(ribs))
    return p


# ---------------------------------------------------------------------------
# 8. chorus_feeder_tendril: Zero-G sinuous nutrient tether tendril (reach 1.0 along +Y)
# ---------------------------------------------------------------------------
def chorus_feeder_tendril():
    p = Part('chorus_feeder_tendril')
    _add_comp(p, 'root_collar', 'chorus_chitin',
              _organic_blob(0.0, 0.03, 0.0, 0.16, 0.15, 0.16, nu=12, nv=8, amp=0.10, seed=2.2, flute=6))
    _add_comp(p, 'root_seam', 'chorus_seam',
              _organic_blob(0.0, 0.11, 0.0, 0.115, 0.08, 0.115, nu=12, nv=6, amp=0.06, seed=4.1))

    pts, rads = [], []
    for i in range(15):
        u = i / 14.0
        pts.append(Vector((0.042 * math.sin(u * math.tau * 0.85), 0.08 + 0.80 * u, 0.095 * math.sin(u * math.pi))))
        rads.append((0.068 * (1.0 - 0.54 * u)) * (1.0 + 0.12 * math.sin(u * math.tau * 3.0)))
    _add_comp(p, 'tendril_stalk', 'chorus_hide',
              _swept_tube(pts, rads, seg=10, ridge_amp=0.07, ridge_freq=4, ref_up=(0, 0, 1)))

    rings = [_organic_blob(pts[idx].x, pts[idx].y, pts[idx].z, rads[idx] * 1.25, rads[idx] * 0.60, rads[idx] * 1.25,
                           nu=10, nv=6, amp=0.05, seed=idx) for idx in (3, 6, 9, 12)]
    _add_comp(p, 'grip_rings', 'chorus_bone', _join(rings))

    v_pts = [pt + Vector((rads[i] * 0.95 * math.cos(i * 0.55), 0.0, rads[i] * 0.95 * math.sin(i * 0.55)))
             for i, pt in enumerate(pts)]
    _add_comp(p, 'nutrient_vein', 'chorus_seam', _swept_tube(v_pts, [0.019] * len(v_pts), seg=6, ref_up=(0, 0, 1)))

    tip = pts[-1]
    petals = []
    for i in range(3):
        a = math.tau * i / 3.0 + 0.35
        ca, sa = math.cos(a), math.sin(a)
        p_pts = [tip, tip + Vector((ca * 0.052, 0.055, sa * 0.052)), tip + Vector((ca * 0.032, 0.105, sa * 0.032))]
        petals.append(_swept_tube(p_pts, [0.028, 0.022, 0.010], seg=7, ref_up=(0, 0, 1)))
    _add_comp(p, 'tip_claspers', 'chorus_chitin', _join(petals))
    _add_comp(p, 'tip_spore_node', 'chorus_bio_olive',
              _organic_blob(tip.x, tip.y + 0.052, tip.z, 0.034, 0.042, 0.034, nu=10, nv=6, amp=0.04, seed=8.0))
    return p


# ---------------------------------------------------------------------------
# 9. chorus_bio_polyp: Lower perimeter floating reef-anchor polyp pylon (max z <= +0.58)
# ---------------------------------------------------------------------------
def chorus_bio_polyp():
    p = Part('chorus_bio_polyp')
    _add_comp(p, 'root_pad', 'chorus_chitin',
              _organic_blob(0.0, 0.0, 0.03, 0.27, 0.27, 0.095, nu=14, nv=8, amp=0.09, seed=1.9, flute=6))
    stalk_pts = [Vector((0.0, -0.02, 0.04)), Vector((0.0, 0.08, 0.20)), Vector((0.0, 0.24, 0.36)), Vector((0.0, 0.36, 0.48))]
    _add_comp(p, 'polyp_stalk', 'chorus_hide',
              _swept_tube(stalk_pts, [0.145, 0.125, 0.105, 0.115], seg=12, ridge_amp=0.08, ridge_freq=5, ref_up=(1, 0, 0)))

    spurs = []
    for sx in (-0.11, 0.11):
        s_pts = [Vector((sx, -0.18, 0.04)), Vector((sx * 0.9, -0.02, 0.22)), Vector((sx * 0.65, 0.14, 0.34))]
        spurs.append(_swept_tube(s_pts, [0.044, 0.036, 0.024], seg=8, ref_up=(0, 0, 1)))
    _add_comp(p, 'bone_spurs', 'chorus_bone', _join(spurs))

    crown = stalk_pts[-1]
    aim = (stalk_pts[-1] - stalk_pts[-2]).normalized()
    m_head = frame(crown, aim, Vector((0, 0, 1)))
    petals = []
    for i in range(4):
        a = math.pi * 0.25 + i * math.pi * 0.5
        mf = m_head @ Matrix.Rotation(a, 4, 'X')
        c_pts = [Vector((0.0, 0.06, 0.0)), Vector((0.06, 0.135, 0.0)), Vector((0.12, 0.095, 0.0))]
        petals.append(moved(_swept_tube(c_pts, [0.042, 0.034, 0.016], seg=7, ref_up=(0, 0, 1)), mf))
    _add_comp(p, 'calyx_petals', 'chorus_chitin', _join(petals))
    _add_comp(p, 'calyx_throat', 'chorus_seam',
              moved(_organic_blob(0.02, 0.0, 0.0, 0.065, 0.085, 0.085, nu=10, nv=6, amp=0.05, seed=3.0), m_head))
    _add_comp(p, 'spore_organ', 'chorus_bio_amber',
              moved(_organic_blob(0.055, 0.0, 0.0, 0.058, 0.064, 0.064, nu=12, nv=8, amp=0.06, seed=5.0), m_head))
    return p


# ---------------------------------------------------------------------------
# 10. chorus_tendon_bridge: Cantilevered sinew-bone outrigger ligament (reach 1.0 along +Y)
# ---------------------------------------------------------------------------
def chorus_tendon_bridge():
    p = Part('chorus_tendon_bridge')
    _add_comp(p, 'anchor_knot', 'chorus_chitin',
              _organic_blob(0.0, 0.0, 0.0, 0.20, 0.16, 0.18, nu=12, nv=8, amp=0.09, seed=6.2))
    chords = []
    for sx in (-0.095, 0.095):
        c_pts = [Vector((sx, 0.0, 0.04)), Vector((sx * 0.85, 0.48, 0.07)), Vector((sx * 0.72, 0.94, 0.02))]
        chords.append(_swept_tube(c_pts, [0.046, 0.038, 0.044], seg=8, ref_up=(0, 0, 1)))
    _add_comp(p, 'sinew_chords', 'chorus_hide', _join(chords))
    bone_pts = [Vector((0.0, 0.02, -0.22)), Vector((0.0, 0.45, -0.14)), Vector((0.0, 0.92, -0.02))]
    _add_comp(p, 'under_bone_arch', 'chorus_bone', _swept_tube(bone_pts, [0.068, 0.056, 0.052], seg=10, ref_up=(0, 0, 1)))
    _add_comp(p, 'tip_socket', 'chorus_chitin',
              _organic_blob(0.0, 0.94, 0.01, 0.24, 0.24, 0.09, nu=12, nv=8, amp=0.07, seed=8.1))
    _add_comp(p, 'mid_vein_wrap', 'chorus_seam',
              _organic_blob(0.0, 0.48, -0.03, 0.14, 0.09, 0.14, nu=10, nv=6, amp=0.06, seed=3.7))
    return p


# ---------------------------------------------------------------------------
# 11. chorus_spore_lantern: Hooded chitin calyx cradling bioluminescent spore nodules
# ---------------------------------------------------------------------------
def chorus_spore_lantern():
    p = Part('chorus_spore_lantern')
    _add_comp(p, 'stalk', 'chorus_hide',
              _zrev([(-0.10, 0.11), (-0.03, 0.085), (0.02, 0.095)], n=10, cap0=True, cap1=True))
    _add_comp(p, 'calyx_cup', 'chorus_seam',
              _zrev([(0.0, 0.095), (0.055, 0.105), (0.075, 0.072), (0.02, 0.060)], n=12, closed=True))
    hoods = []
    for i in range(3):
        a = math.tau * i / 3.0 + 0.3
        ca, sa = math.cos(a), math.sin(a)
        h_pts = [Vector((ca * 0.095, sa * 0.095, 0.02)), Vector((ca * 0.105, sa * 0.105, 0.095)), Vector((ca * 0.032, sa * 0.032, 0.152))]
        hoods.append(_swept_tube(h_pts, [0.024, 0.022, 0.011], seg=6, ref_up=(0, 0, 1)))
    _add_comp(p, 'chitin_hood', 'chorus_chitin', _join(hoods))
    nodes = [
        _organic_blob(0.0, 0.0, 0.088, 0.062, 0.062, 0.056, nu=12, nv=8, amp=0.06, seed=1.0),
        _organic_blob(0.040, -0.028, 0.068, 0.036, 0.036, 0.034, nu=8, nv=6, amp=0.04, seed=2.0),
        _organic_blob(-0.038, 0.030, 0.072, 0.034, 0.034, 0.032, nu=8, nv=6, amp=0.04, seed=3.0),
    ]
    _add_comp(p, 'spore_cluster', 'chorus_bio_olive', _join(nodes))
    return p


# ---------------------------------------------------------------------------
# 12. chorus_crown_cilia: Overhead dorsal tending symbiote cluster (max drop z = -0.80)
# ---------------------------------------------------------------------------
def chorus_crown_cilia():
    p = Part('chorus_crown_cilia')
    _add_comp(p, 'saddle_hide', 'chorus_hide',
              _organic_blob(0.0, 0.0, -0.04, 0.42, 0.24, 0.18, nu=14, nv=8, amp=0.09, seed=2.7, flute=5))
    _add_comp(p, 'saddle_chitin', 'chorus_chitin',
              _scute_plate((0.0, 0.0, 0.06), (1, 0, 0), (0, 0, 1), 0.56, 0.88, 0.062, crest_h=0.068, curl=0.06))
    _add_comp(p, 'gland_hub', 'chorus_seam',
              _organic_blob(-0.06, -0.04, -0.25, 0.22, 0.20, 0.15, nu=12, nv=8, amp=0.08, seed=4.5))
    _add_comp(p, 'gland_glow', 'chorus_bio_amber',
              _organic_blob(-0.06, -0.18, -0.27, 0.072, 0.046, 0.056, nu=10, nv=6, amp=0.04, seed=6.0))

    arm_pts = [Vector((-0.06, -0.04, -0.26)), Vector((-0.26, -0.14, -0.42)), Vector((-0.46, -0.28, -0.56)), Vector((-0.62, -0.44, -0.72))]
    _add_comp(p, 'main_tendril', 'chorus_hide',
              _swept_tube(arm_pts, [0.095, 0.082, 0.065, 0.054], seg=10, ridge_amp=0.08, ridge_freq=5, ref_up=(0, 0, 1)))
    knuckles = [_organic_blob(pt.x, pt.y, pt.z + 0.048, 0.068, 0.068, 0.050, nu=8, nv=6, amp=0.06, seed=i + 1.0)
                for i, pt in enumerate(arm_pts[1:])]
    _add_comp(p, 'arm_knuckles', 'chorus_bone', _join(knuckles))

    cilia_parts, tips_glow = [], []
    wrist = arm_pts[-1]
    for si, off in enumerate((Vector((-0.11, -0.06, -0.06)), Vector((0.08, -0.10, -0.05)))):
        c_pts = [wrist, wrist + off * 0.55 + Vector((0, 0, -0.02)), wrist + off]
        cilia_parts.append(_swept_tube(c_pts, [0.036, 0.025, 0.012], seg=8, ref_up=(0, 0, 1)))
        tp = c_pts[-1]
        tips_glow.append(_organic_blob(tp.x, tp.y, tp.z, 0.028, 0.028, 0.028, nu=8, nv=6, amp=0.04, seed=si + 3.0))
    _add_comp(p, 'sensory_cilia', 'chorus_chitin', _join(cilia_parts))
    _add_comp(p, 'cilia_tips', 'chorus_bio_olive', _join(tips_glow))
    return p


BUILDERS = {
    'chorus_cradle_rib': chorus_cradle_rib,
    'chorus_overhead_arch': chorus_overhead_arch,
    'chorus_spine_segment': chorus_spine_segment,
    'chorus_root_node': chorus_root_node,
    'chorus_brood_pillar': chorus_brood_pillar,
    'chorus_incubator_sac': chorus_incubator_sac,
    'chorus_canopy_frond': chorus_canopy_frond,
    'chorus_feeder_tendril': chorus_feeder_tendril,
    'chorus_bio_polyp': chorus_bio_polyp,
    'chorus_tendon_bridge': chorus_tendon_bridge,
    'chorus_spore_lantern': chorus_spore_lantern,
    'chorus_crown_cilia': chorus_crown_cilia,
}
