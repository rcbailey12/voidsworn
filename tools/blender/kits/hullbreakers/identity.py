# Ashfall Hullbreakers (corsair) sculptural 3D identity trim kit (issue 2916 R2).
# Brings Ashfall up to Sunward #2910's sculptural 3D craftsmanship bar while staying 100% Ashfall Hullbreaker industrial
# salvage character: gritty, bolted, scorched brass/iron, heavy weld beads, dull-red caged work lamps, zero clean ceremonial
# gold, zero sea-ship railings, zero loose dangling chains, zero bright neon lights.
#
# All five sculptural 3D trim families are built as watertight closed-manifold hull meshes (grp='hull', role='hull') seated
# deeply into the finished ship (after #1684 plating, parts, #3140 thrusters, trophy patches, and salvaged slits stand),
# strictly clear of weapons, turret sweeps, thrusters, hatches, vents, dishes, lamps, slits, and breach/rcs/board hard points:
#   1. collars   Riveted scorched-brass & iron salvage girth collar straps with raised hex-bolt rows and chunky tension buckles
#   2. repairs   Bold overlapping bolted armor-plate lips with proud beveled edges, chunky corner bolts, and sculpted weld seams
#   3. rails     Heavy industrial roll-cage grab-rails, gusseted stanchions, and prow/flank ram-bumper brackets
#   4. shackles  Forged D-ring tow shackles, salvage tie-down cleats, and external armored conduit runs with bolted brass clamps
#   5. markers   Chunky industrial caged work lamps with bolted iron brackets, protective rib cages/brows, and recessed dull-red
#                slit_b lenses (strictly under stack.py SLITS['cap'])
#   + scrapes    Bold beveled bare-iron rub-strips along major hull/spade/spine/stern chamfers with riveted brass clips
import importlib.util
import math
import os
import random
from types import MethodType

import bmesh
from mathutils import Vector
from mathutils.bvhtree import BVHTree

# Sizes in world units at Hullbreaker destroyer scale (A19 is 9.5 long)
MARKER = dict(w=(0.145, 0.185), h=(0.095, 0.125), d=(0.072, 0.092), lens='slit_b', most=12, spacing=0.72)
SCRAPE = dict(w=(0.040, 0.058), t=0.020, run=(0.45, 1.15), step=0.07, jump=0.032, most=16)
REPAIR = dict(w=(0.36, 0.66), h=(0.16, 0.27), t=(0.028, 0.042), bead=0.016, most=16, spacing=0.58,
              mats=('rust', 'iron', 'pale', 'blood', 'steel', 'iron', 'rust'))
CLEAR_POINTS = 0.05  # ship lengths from a breach, RCS or boarding point (matches stack.py SLITS)

_PREVIEW_MATS = {
    'brass_strap': ((0.22, 0.15, 0.065), 0.90, 0.36),
    'iron_weld': ((0.30, 0.29, 0.27), 0.92, 0.30),
    'iron_edge': ((0.34, 0.32, 0.30), 0.90, 0.32),
    'slit_frame': ((0.11, 0.11, 0.12), 0.86, 0.38),
}


def _mat(name):
    """Review materials for stack zones not in build_sheets/kit.py MATS (the stage 5 bake repaints every zone by name)."""
    import bpy
    if bpy.data.materials.get(name) is not None or name in ('iron', 'steel', 'pale', 'rust', 'blood', 'soot', 'soot2', 'dark', 'brass'):
        return
    if name.startswith('slit_'):
        sp = importlib.util.spec_from_file_location(
            'hullbreakers_plating_fs',
            os.path.join(os.path.dirname(os.path.abspath(__file__)), 'plating.py'),
        )
        m = importlib.util.module_from_spec(sp)
        sp.loader.exec_module(m)
        m._slit_mat(name)
        return
    rgb, metal, rough = _PREVIEW_MATS.get(name, ((0.20, 0.19, 0.18), 0.90, 0.32))
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes.get('Principled BSDF')
    if b is not None:
        b.inputs['Base Color'].default_value = (*rgb, 1.0)
        b.inputs['Metallic'].default_value = metal
        b.inputs['Roughness'].default_value = rough
    m.diffuse_color = (*rgb, 1.0)


def install(K, plan):
    """Attach the Ashfall 3D trim pass to run after the kit's own finish (plates, salvaged slits)."""
    base_finish = K.finish

    def finish(self):
        base_finish()
        place(self, plan)

    K.finish = MethodType(finish, K)


# --------------------------------------------------------------------------------------------- closed-manifold primitives
def _frame(n, dorsal=False):
    n = Vector(n).normalized()
    u = Vector((1.0, 0.0, 0.0)) - n * n.x
    if u.length < 0.20:
        u = Vector((0.0, 0.0, 1.0)) - n * n.z
        if dorsal:
            v = u.normalized()
            return n, v.cross(n).normalized(), v
    u.normalize()
    v = n.cross(u).normalized()
    if dorsal and v.z < 0.0:
        return n, -u, -v
    return n, u, v


def _loft(rings):
    """Closed watertight loft through matching-length rings (n >= 3). Ensures non-empty closed solids."""
    if len(rings) < 2:
        return [], []
    n = len(rings[0])
    if n < 3:
        return [], []
    verts = [tuple(v) for r in rings for v in r]
    faces = [tuple(reversed(range(n)))]
    for i in range(len(rings) - 1):
        a, b = i * n, (i + 1) * n
        for j in range(n):
            jn = (j + 1) % n
            faces.append((a + j, a + jn, b + jn, b + j))
    last = (len(rings) - 1) * n
    faces.append(tuple(range(last, last + n)))
    return verts, faces


def _rect_ring(c, n, u, v, u0, u1, v0, v1, d, flip=False):
    pts = [
        c + u * u0 + v * v0 + n * d,
        c + u * u1 + v * v0 + n * d,
        c + u * u1 + v * v1 + n * d,
        c + u * u0 + v * v1 + n * d,
    ]
    return pts[::-1] if flip else pts


def _bevel_box(c, n, u, v, w, h, d0, d1, bev_u=0.0, bev_v=0.0, shoulder=0.68):
    """Closed manifold bevelled slab in local frame (n out, u along, v across), d0 < d1."""
    if w < 1e-4 or h < 1e-4 or (d1 - d0) < 1e-4:
        return [], []
    flip = (u.cross(v)).dot(n) < 0.0
    hw, hh = w * 0.5, h * 0.5
    bu = max(0.0, min(bev_u, hw * 0.42))
    bv = max(0.0, min(bev_v, hh * 0.42))
    if bu > 1e-5 or bv > 1e-5:
        dm = d0 + (d1 - d0) * shoulder
        return _loft([
            _rect_ring(c, n, u, v, -hw, hw, -hh, hh, d0, flip),
            _rect_ring(c, n, u, v, -hw, hw, -hh, hh, dm, flip),
            _rect_ring(c, n, u, v, -hw + bu, hw - bu, -hh + bv, hh - bv, d1, flip),
        ])
    return _loft([
        _rect_ring(c, n, u, v, -hw, hw, -hh, hh, d0, flip),
        _rect_ring(c, n, u, v, -hw, hw, -hh, hh, d1, flip),
    ])


def _hex_bolt(c, n, r, h, sink=0.014, sides=6):
    """Closed 6-sided forged domed hex-bolt head seated deeply into its host strap or armor plate."""
    if r < 1e-4 or h < 1e-4:
        return [], []
    c = Vector(c)
    n = Vector(n).normalized()
    u = n.orthogonal().normalized()
    w = n.cross(u).normalized()
    rings = []
    for rad, z in ((r, -sink), (r, h * 0.56), (r * 0.62, h)):
        rings.append([
            c + (u * math.cos(i * math.tau / sides) + w * math.sin(i * math.tau / sides)) * rad + n * z
            for i in range(sides)
        ])
    return _loft(rings)


def _cyl(c, n, u, v, r0, d0, d1, k=8, r1=None):
    if r0 < 1e-4 or abs(d1 - d0) < 1e-4:
        return [], []
    r1 = r0 if r1 is None else max(1e-4, r1)
    if d1 < d0:
        d0, d1, r0, r1 = d1, d0, r1, r0
    c = Vector(c)
    flip = (u.cross(v)).dot(n) < 0.0
    rings = []
    for rr, d in ((r0, d0), (r1, d1)):
        ring = [c + (u * math.cos(i * math.tau / k) + v * math.sin(i * math.tau / k)) * rr + n * d for i in range(k)]
        rings.append(ring[::-1] if flip else ring)
    return _loft(rings)


def _sweep_profile(pts, normals, prof_fn, cap_taper=0.0):
    """Sweep a closed cross-section along a 3D polyline with matching outward normals.

    prof_fn(i, frac, p, tang, side, nrm) -> list of Vector ring vertices (constant length >= 3).
    """
    m = len(pts)
    if m < 2:
        return [], []
    # Filter coincident points to guarantee zero-face-free sweeps
    clean_p = [Vector(pts[0])]
    clean_n = [Vector(normals[0]).normalized()]
    for p, n in zip(pts[1:], normals[1:]):
        pv = Vector(p)
        if (pv - clean_p[-1]).length > 1e-3:
            clean_p.append(pv)
            clean_n.append(Vector(n).normalized())
    m = len(clean_p)
    if m < 2:
        return [], []
    arc = [0.0]
    for i in range(m - 1):
        arc.append(arc[-1] + (clean_p[i + 1] - clean_p[i]).length)
    total = max(arc[-1], 1e-6)
    rings = []
    for i in range(m):
        if i == 0:
            t = (clean_p[1] - clean_p[0]).normalized()
        elif i == m - 1:
            t = (clean_p[-1] - clean_p[-2]).normalized()
        else:
            t0 = (clean_p[i] - clean_p[i - 1]).normalized()
            t1 = (clean_p[i + 1] - clean_p[i]).normalized()
            t = t0 + t1
            t = t.normalized() if t.length > 1e-4 else t1
        nrm = clean_n[i]
        side = nrm.cross(t)
        if side.length < 1e-4:
            side = t.orthogonal()
        side.normalize()
        nrm_o = t.cross(side).normalized()
        if nrm_o.dot(nrm) < 0.0:
            side = -side
            nrm_o = -nrm_o
        rings.append(prof_fn(i, arc[i] / total, clean_p[i], t, side, nrm_o))
    if cap_taper > 1e-4 and m >= 2:
        for end_idx, step_sign in ((0, -1.0), (m - 1, 1.0)):
            r0 = rings[end_idx]
            cen = sum(r0, Vector()) / len(r0)
            t = ((clean_p[1] - clean_p[0]) if end_idx == 0 else (clean_p[-1] - clean_p[-2])).normalized()
            cap = [v.lerp(cen, 0.30) + t * (step_sign * cap_taper) for v in r0]
            if end_idx == 0:
                rings.insert(0, cap)
            else:
                rings.append(cap)
    return _loft(rings)


def _tube_polyline(pts, r, seg=8, cap_taper=0.0):
    """Continuous closed octagonal/hexagonal bar swept cleanly along a 3D polyline."""
    if len(pts) < 2 or r < 1e-4:
        return [], []
    # Deduplicate near-coincident points
    cp = [Vector(pts[0])]
    for p in pts[1:]:
        pv = Vector(p)
        if (pv - cp[-1]).length > 1e-3:
            cp.append(pv)
    if len(cp) < 2:
        return [], []
    # Parallel-transport orthonormal frame along polyline so corners never twist
    t0 = (cp[1] - cp[0]).normalized()
    u0 = t0.orthogonal().normalized()
    frames = []
    u = u0
    for i in range(len(cp)):
        if i == 0:
            t = (cp[1] - cp[0]).normalized()
        elif i == len(cp) - 1:
            t = (cp[-1] - cp[-2]).normalized()
        else:
            ta = (cp[i] - cp[i - 1]).normalized()
            tb = (cp[i + 1] - cp[i]).normalized()
            t = ta + tb
            t = t.normalized() if t.length > 1e-4 else tb
        u = u - t * u.dot(t)
        if u.length < 1e-4:
            u = t.orthogonal()
        u.normalize()
        v = t.cross(u).normalized()
        frames.append((cp[i], t, u, v))
    rings = []
    for p, t, u, v in frames:
        rings.append([p + (u * math.cos(k * math.tau / seg) + v * math.sin(k * math.tau / seg)) * r for k in range(seg)])
    if cap_taper > 1e-4:
        p0, t0, u0, v0 = frames[0]
        p1, t1, u1, v1 = frames[-1]
        r_cap = r * 0.65
        rings.insert(0, [p0 - t0 * cap_taper + (u0 * math.cos(k * math.tau / seg) + v0 * math.sin(k * math.tau / seg)) * r_cap for k in range(seg)])
        rings.append([p1 + t1 * cap_taper + (u1 * math.cos(k * math.tau / seg) + v1 * math.sin(k * math.tau / seg)) * r_cap for k in range(seg)])
    return _loft(rings)


def _weld_seam(p0, p1, nrm, r=0.015, sink=0.010, phase=0.0, pitch=0.042):
    """Continuous rippled 4-sided sculpted industrial weld bead from p0 to p1, deeply bedded into the skin."""
    a, b = Vector(p0), Vector(p1)
    ln = (b - a).length
    if ln < 0.03 or r < 1e-4:
        return [], []
    steps = max(4, min(28, int(round(ln / pitch))))
    pts = [a.lerp(b, i / steps) for i in range(steps + 1)]
    n = Vector(nrm).normalized()
    norms = [n] * len(pts)

    def prof(i, frac, p, tang, side, n_o):
        taper = 0.65 + 0.35 * math.sin(math.pi * max(0.05, min(0.95, frac)))
        rip = 1.0 + 0.24 * math.sin(phase + i * 2.35)
        w = r * 1.15 * taper * rip
        h = r * 1.10 * taper * (0.92 + 0.26 * math.cos(phase + i * 2.35))
        return [
            p - side * w - n_o * sink,
            p + side * w - n_o * sink,
            p + side * (w * 0.55) + n_o * h,
            p - side * (w * 0.55) + n_o * h,
        ]

    return _sweep_profile(pts, norms, prof, cap_taper=r * 0.35)


class _Acc:
    def __init__(self):
        self.b = {}

    def add(self, m, VF):
        V, F = VF
        if not V or not F:
            return
        bv, bf = self.b.setdefault(m, ([], []))
        o = len(bv)
        bv.extend(V)
        bf.extend(tuple(x + o for x in q) for q in F)


# --------------------------------------------------------------------------------------------- scene surface & obstacle map
def _build_bvh(objs):
    verts, faces = [], []
    for o in objs:
        if o.type != 'MESH' or not len(o.data.polygons):
            continue
        off = len(verts)
        mw = o.matrix_world
        verts.extend(mw @ v.co for v in o.data.vertices)
        faces.extend(tuple(off + i for i in p.vertices) for p in o.data.polygons)
    return BVHTree.FromPolygons(verts, faces) if faces else None


def _obj_aabb_bvh(o):
    if o.type != 'MESH' or not len(o.data.polygons):
        return None
    mw = o.matrix_world
    verts = [mw @ v.co for v in o.data.vertices]
    faces = [tuple(p.vertices) for p in o.data.polygons]
    if not verts or not faces:
        return None
    lo = Vector((min(v.x for v in verts), min(v.y for v in verts), min(v.z for v in verts)))
    hi = Vector((max(v.x for v in verts), max(v.y for v in verts), max(v.z for v in verts)))
    return lo, hi, BVHTree.FromPolygons(verts, faces)


def _collect_scene_geometry(K):
    import bpy
    hull_objs = []
    mass_objs = []
    part_obs = []  # (lo, hi, bvh, pad)
    turret_cyls = []  # (cx, cy, z_lo, z_hi, radius)

    for o in K.coll.objects:
        if o.type != 'MESH' or not len(o.data.polygons):
            continue
        if o.name.startswith('hull_fs_'):
            continue
        if o.get('inside'):
            continue
        role = o.get('role', 'hull')
        grp = o.get('grp', 'hull')
        if role == 'hull' and grp == 'hull':
            if o.name.startswith('hull_slits_'):
                entry = _obj_aabb_bvh(o)
                if entry is not None:
                    part_obs.append((*entry, 0.045))
            else:
                hull_objs.append(o)
                if o.get('mass'):
                    mass_objs.append(o)
        else:
            entry = _obj_aabb_bvh(o)
            if entry is not None:
                pk = o.get('part_kind', '')
                pad = 0.075 if pk in ('thruster', 'engine', 'gun', 'launcher', 'bow_launcher', 'dish', 'antenna') else 0.055
                part_obs.append((*entry, pad))

    # Build explicit turret sweep clearance cylinders so dorsal trim never pins or clips a turning turret!
    for o in K.coll.objects:
        if o.type == 'EMPTY' and o.get('turret'):
            piv = o.matrix_world.translation
            max_r = 0.42
            z_lo, z_hi = piv.z - 0.02, piv.z + 0.50
            for ch in o.children_recursive:
                if ch.type == 'MESH' and len(ch.data.vertices):
                    mw = ch.matrix_world
                    for v in ch.data.vertices:
                        w = mw @ v.co
                        max_r = max(max_r, math.hypot(w.x - piv.x, w.y - piv.y))
                        z_lo = min(z_lo, w.z - 0.03)
                        z_hi = max(z_hi, w.z + 0.10)
            turret_cyls.append((piv.x, piv.y, z_lo, z_hi, max_r + 0.06))

    # Build explicit thruster exhaust cones and tight dish/antenna columns (hatches/vents/lamps/slits use exact part_obs BVH)
    exit_boxes = []
    for f in getattr(K, 'features', []):
        fk = f.get('kind', '')
        p = Vector(f['pos'])
        if fk == 'thruster':
            s = 1.0 if p.y >= 0 else -1.0
            lo = Vector((p.x - 0.30, min(p.y - 0.14, p.y + s * 1.10), p.z - 0.28))
            hi = Vector((p.x + 0.30, max(p.y + 0.14, p.y + s * 1.10), p.z + 0.28))
            exit_boxes.append((lo, hi))
        elif fk == 'dish':
            lo = p - Vector((0.30, 0.30, 0.08))
            hi = p + Vector((0.30, 0.30, 0.85))
            exit_boxes.append((lo, hi))
        elif fk == 'antenna':
            lo = p - Vector((0.26, 0.26, 0.06))
            hi = p + Vector((0.26, 0.26, 1.05))
            exit_boxes.append((lo, hi))

    skin_bvh = _build_bvh(hull_objs)
    mass_bvh = _build_bvh(mass_objs) or skin_bvh
    all_pts = [o.matrix_world @ Vector(c) for o in hull_objs for c in o.bound_box]
    lo = Vector([min(v[i] for v in all_pts) for i in range(3)])
    hi = Vector([max(v[i] for v in all_pts) for i in range(3)])
    return skin_bvh, mass_bvh, part_obs, turret_cyls, exit_boxes, lo, hi


# --------------------------------------------------------------------------------------------- family 1: riveted collar straps
def _add_tension_buckle(acc, c, n, u_along, v_across, strap_w, strap_h):
    """Chunky industrial turnbuckle / ratcheting tension clasp bolted onto a girth collar strap."""
    # u_along runs along the strap tangent; v_across runs fore/aft along ship X
    bh = strap_w * 0.96
    bw = strap_w * 1.12
    # Heavy forged iron tension base housing sunk deeply into the strap & hull
    acc.add('steel', _bevel_box(c, n, u_along, v_across, bw, bh, -0.025, strap_h + 0.022, bev_u=0.014, bev_v=0.014))
    # Twin stepped scorched-brass outer clamping yokes flanking the center tension recess
    for sgn in (-1.0, 1.0):
        acc.add('brass_strap', _bevel_box(
            c + u_along * (sgn * bw * 0.28), n, u_along, v_across,
            bw * 0.34, bh * 1.14, strap_h * 0.20, strap_h + 0.036, bev_u=0.008, bev_v=0.010,
        ))
    # Dark recessed tension channel between the yokes
    acc.add('dark', _bevel_box(c, n, u_along, v_across, bw * 0.24, bh * 0.72, strap_h * 0.35, strap_h + 0.018))
    # Forged steel tension turnbuckle screw bridging the two brass yokes + hex end lock-nuts
    pin_c = c + n * (strap_h + 0.024)
    for dy in (-bh * 0.24, bh * 0.24):
        pa = pin_c + v_across * dy - u_along * (bw * 0.56)
        pb = pin_c + v_across * dy + u_along * (bw * 0.56)
        acc.add('iron_weld', _tube_polyline([pa, pb], 0.011, seg=6, cap_taper=0.004))
        for sgn in (-1.0, 1.0):
            acc.add('iron_weld', _hex_bolt(
                pin_c + v_across * dy + u_along * (sgn * bw * 0.54),
                u_along * sgn, 0.016, 0.014, sink=0.012,
            ))
    # Four corner tie-down hex bolts locking the iron base onto the strap
    for su in (-1.0, 1.0):
        for sv in (-1.0, 1.0):
            bp = c + u_along * (su * bw * 0.38) + v_across * (sv * bh * 0.36) + n * (strap_h + 0.020)
            acc.add('iron_weld', _hex_bolt(bp, n, 0.013, 0.013, sink=0.014))


def _build_collars(acc, skin_bvh, mass_bvh, is_clear, plan, placed, counters):
    """Build riveted scorched-brass & forged-iron girth collar straps with chunky tension buckles."""
    collars = plan.get('collars', ())
    if not collars:
        return
    n_angles = 128
    r_scan = 4.2
    for spec in collars:
        x = float(spec['x'])
        w = float(spec.get('width', 0.16))
        z_min = float(spec.get('z_min', -0.44))
        z_max = float(spec.get('z_max', 0.85))
        z_mid = float(spec.get('z_mid', 0.05))
        want_top = bool(spec.get('top', True))
        want_flanks = bool(spec.get('flanks', True))
        want_buckles = bool(spec.get('buckles', True))
        max_step = float(spec.get('max_step', 0.22))
        y_lim = spec.get('y_abs_min', 0.0)
        x_offsets = (-w * 0.48, 0.0, w * 0.48)

        samples = []  # list of (ok, p_out, p_in_min_r, nrm, angle)
        for i in range(n_angles):
            ang = i * math.tau / n_angles
            ca, sa = math.cos(ang), math.sin(ang)
            rdir = Vector((0.0, ca, sa))
            ray_d = -rdir
            hits_r = []
            best_n = None
            best_p = None
            center = Vector((x, 0.0, z_mid))
            for dx in x_offsets:
                org = Vector((x + dx, r_scan * ca, z_mid + r_scan * sa))
                loc, nrm, _, _ = skin_bvh.ray_cast(org, ray_d, r_scan + 1.5)
                if loc is None:
                    continue
                rad = (loc - Vector((x + dx, 0.0, z_mid))).dot(rdir)
                if rad < 0.10:
                    continue
                hits_r.append((rad, loc, nrm.normalized()))
                if dx == 0.0:
                    best_p = loc
                    best_n = nrm.normalized()
            if len(hits_r) < 3 or best_p is None:
                samples.append((False, None, None, None, ang))
                continue
            r_max = max(h[0] for h in hits_r)
            r_min = min(h[0] for h in hits_r)
            # Drop abrupt overhang drops where the hull widens/narrows steeply across strap width
            if (r_max - r_min) > 0.26:
                samples.append((False, None, None, None, ang))
                continue
            p_out = center + rdir * r_max
            # Also check mass surface so base sink reaches solid hull even over gaps between plates
            mloc, mnrm, _, _ = mass_bvh.ray_cast(Vector((x, r_scan * ca, z_mid + r_scan * sa)), ray_d, r_scan + 1.5)
            r_mass = (mloc - center).dot(rdir) if mloc is not None else r_min
            # Filter requested zones
            ok = (z_min <= p_out.z <= z_max) and (abs(p_out.y) >= y_lim or p_out.z > 0.25)
            if not want_top and best_n.z > 0.72:
                ok = False
            if not want_flanks and abs(best_n.y) > 0.72 and best_n.z < 0.35:
                ok = False
            # Reject grazing normals (must face mostly outward in Y/Z plane, not fore/aft face)
            if abs(best_n.x) > 0.55:
                ok = False
            if ok:
                # Test clearance across the full width of the collar + proud height
                n_yz = Vector((0.0, best_n.y, best_n.z))
                n_yz = n_yz.normalized() if n_yz.length > 0.2 else rdir
                for dx in x_offsets:
                    for lift in (0.015, 0.055):
                        qp = Vector((x + dx, p_out.y, p_out.z)) + n_yz * lift
                        if not is_clear(qp, 0.04):
                            ok = False
                            break
                    if not ok:
                        break
            n_use = Vector((0.0, best_n.y, best_n.z))
            n_use = n_use.normalized() if n_use.length > 0.25 else rdir
            if n_use.dot(rdir) < 0.0:
                n_use = -n_use
            r_sink = min(r_min, r_mass) - 0.032
            p_sink = center + rdir * max(0.05, r_sink)
            samples.append((ok, p_out, p_sink, n_use, ang))

        # Extract maximal contiguous valid runs (handling wrap-around across angle 0)
        valid_mask = [s[0] for s in samples]
        if not any(valid_mask):
            continue
        # Find a False slot to break wrap-around cleanly (or 0 if all True)
        start_at = 0
        for idx in range(n_angles):
            if not valid_mask[idx]:
                start_at = idx
                break
        runs = []
        cur = []
        for step_i in range(n_angles):
            idx = (start_at + step_i) % n_angles
            ok, po, ps, nrm, ang = samples[idx]
            if not ok:
                if len(cur) >= 4:
                    runs.append(cur)
                cur = []
                continue
            if cur and ((po - cur[-1][0]).length > max_step or nrm.dot(cur[-1][2]) < 0.35):
                if len(cur) >= 4:
                    runs.append(cur)
                cur = [(po, ps, nrm, ang)]
            else:
                cur.append((po, ps, nrm, ang))
        if len(cur) >= 4:
            runs.append(cur)

        x_axis = Vector((1.0, 0.0, 0.0))
        for run in runs:
            pts_out = [r[0] for r in run]
            pts_sink = [r[1] for r in run]
            nrms = [r[2] for r in run]
            arc = [0.0]
            for a, b in zip(pts_out, pts_out[1:]):
                arc.append(arc[-1] + (b - a).length)
            run_len = arc[-1]
            if run_len < 0.28:
                continue

            # Smoothed local normals along the run to prevent profile inversions at sharp corners
            smooth_n = []
            for i in range(len(nrms)):
                acc_n = nrms[i].copy()
                if i > 0:
                    acc_n += nrms[i - 1] * 0.45
                if i + 1 < len(nrms):
                    acc_n += nrms[i + 1] * 0.45
                smooth_n.append(acc_n.normalized())

            # Layer 1: Wide stepped dark-iron base saddle sunk deeply into the hull mass
            hw_iron = w * 0.52
            h_iron = 0.030
            iron_rings = []
            for po, ps, nrm in zip(pts_out, pts_sink, smooth_n):
                sink_d = max(0.036, (po - ps).dot(nrm))
                p_base = po - nrm * sink_d
                iron_rings.append([
                    p_base - x_axis * hw_iron,
                    po - x_axis * hw_iron + nrm * (h_iron * 0.55),
                    po - x_axis * (hw_iron * 0.84) + nrm * h_iron,
                    po + x_axis * (hw_iron * 0.84) + nrm * h_iron,
                    po + x_axis * hw_iron + nrm * (h_iron * 0.55),
                    p_base + x_axis * hw_iron,
                ])
            acc.add('iron', _loft(iron_rings))

            # Layer 2: Bold raised chamfered scorched-brass outer cinch strap seated solidly in the iron saddle
            hw_brass = w * 0.34
            h_brass = 0.052
            brass_rings = []
            for po, nrm in zip(pts_out, smooth_n):
                brass_rings.append([
                    po - x_axis * hw_brass + nrm * (h_iron * 0.28),
                    po - x_axis * hw_brass + nrm * (h_brass * 0.70),
                    po - x_axis * (hw_brass * 0.78) + nrm * h_brass,
                    po + x_axis * (hw_brass * 0.78) + nrm * h_brass,
                    po + x_axis * hw_brass + nrm * (h_brass * 0.70),
                    po + x_axis * hw_brass + nrm * (h_iron * 0.28),
                ])
            acc.add('brass_strap', _loft(brass_rings))

            # Layer 3: Heavy bolted forged-steel terminal anchor shoes at both ends of the run
            for end_idx, end_dir_idx in ((0, 1), (-1, -2)):
                pe = pts_out[end_idx]
                ne = smooth_n[end_idx]
                te = (pts_out[end_dir_idx] - pe).normalized()
                te = (te - ne * te.dot(ne)).normalized()
                acc.add('steel', _bevel_box(
                    pe + te * 0.025, ne, te, x_axis,
                    0.10, w * 1.18, -0.028, h_brass + 0.010, bev_u=0.014, bev_v=0.014,
                ))
                for sx in (-1.0, 1.0):
                    acc.add('iron_weld', _hex_bolt(
                        pe + te * 0.030 + x_axis * (sx * w * 0.38) + ne * (h_brass + 0.008),
                        ne, 0.014, 0.014, sink=0.018,
                    ))
                    counters['bolts'] += 1

            # Layer 4: Raised 3D forged hex-bolt rows along the strap (staggered pairs)
            bolt_pitch = 0.16
            n_bolts = max(2, int(run_len / bolt_pitch))
            buckle_arc_spots = []
            for k in range(1, n_bolts):
                s_target = run_len * k / n_bolts
                # Interpolate along run
                idx_s = 0
                while idx_s + 1 < len(arc) and arc[idx_s + 1] < s_target:
                    idx_s += 1
                seg_l = max(arc[idx_s + 1] - arc[idx_s], 1e-6)
                tf = max(0.0, min(1.0, (s_target - arc[idx_s]) / seg_l))
                bp = pts_out[idx_s].lerp(pts_out[idx_s + 1], tf)
                bn = smooth_n[idx_s].lerp(smooth_n[idx_s + 1], tf).normalized()
                # Check if this is a prime buckle spot (upper flank shoulder or mid-flank)
                bt = (pts_out[min(len(pts_out) - 1, idx_s + 1)] - pts_out[max(0, idx_s)]).normalized()
                bt = (bt - bn * bt.dot(bn)).normalized()
                if want_buckles and 0.18 * run_len <= s_target <= 0.82 * run_len:
                    if not buckle_arc_spots or all(abs(s_target - bs) > 0.72 for bs in buckle_arc_spots):
                        if (abs(bn.y) > 0.55 and -0.25 < bp.z < 0.55) or (bn.z > 0.65 and abs(bp.y) > 0.45):
                            if is_clear(bp + bn * 0.05, 0.15):
                                _add_tension_buckle(acc, bp, bn, bt, x_axis, w, h_brass)
                                buckle_arc_spots.append(s_target)
                                counters['buckles'] += 1
                                placed.append((bp, 0.18))
                                continue
                # Twin flanking bolts on the dark-iron saddle shoulders + center cinch bolt on brass strap
                for sx in (-1.0, 1.0):
                    acc.add('iron_weld', _hex_bolt(
                        bp + x_axis * (sx * hw_iron * 0.80) + bn * h_iron,
                        bn, 0.012, 0.013, sink=0.016,
                    ))
                    counters['bolts'] += 1
                if k % 2 == 0:
                    acc.add('iron_weld', _hex_bolt(
                        bp + bn * h_brass, bn, 0.013, 0.013, sink=0.016,
                    ))
                    counters['bolts'] += 1
                placed.append((bp, w * 0.65))
            counters['collars'] += 1


# --------------------------------------------------------------------------------------------- family 2: bolted armor lips & welds
def _add_bolted_armor_strip(acc, c, n, u, v, w, h, t, sink, mat_plate, lip_mat, rng, counters, lift=0.0):
    """Sculpted overlapping bolted salvage armor strip with beveled edge lip, corner hex bolts, and continuous weld seam."""
    top = lift + t
    # Main chunky beveled salvage plate seated cleanly from -sink up to lift + t
    acc.add(mat_plate, _bevel_box(c, n, u, v, w, h, -sink, top, bev_u=t * 0.45, bev_v=t * 0.45, shoulder=0.62))
    # Proud beveled reinforcing edge lip along the leading (+v or -v) rim
    lip_side = 1.0 if rng.random() < 0.72 else -1.0
    lip_h = max(0.036, h * 0.24)
    lip_c = c + v * (lip_side * (h * 0.50 - lip_h * 0.46))
    acc.add(lip_mat, _bevel_box(
        lip_c, n, u, v, w * 0.94, lip_h, lift + t * 0.25, top + 0.016,
        bev_u=0.012, bev_v=0.010, shoulder=0.60,
    ))
    # Chunky 3D forged hex corner & mid-edge bolts with raised heads
    bx = w * 0.50 - max(0.034, w * 0.10)
    by = h * 0.50 - max(0.028, h * 0.16)
    bolt_coords = [(-bx, -by), (bx, -by), (bx, by), (-bx, by)]
    if w >= 0.46:
        bolt_coords += [(0.0, -by), (0.0, by)]
    for du, dv in bolt_coords:
        on_lip = (lip_side * dv > (h * 0.50 - lip_h))
        bz = (top + 0.015) if on_lip else top
        acc.add('iron_weld', _hex_bolt(c + u * du + v * dv + n * bz, n, 0.015, 0.016, sink=0.018))
        counters['bolts'] += 1
    # Continuous sculpted rippled weld-bead seams along 3 perimeter edges where the plate meets the hull skin
    c00 = c - u * (w * 0.505) - v * (h * 0.505)
    c10 = c + u * (w * 0.505) - v * (h * 0.505)
    c11 = c + u * (w * 0.505) + v * (h * 0.505)
    c01 = c - u * (w * 0.505) + v * (h * 0.505)
    edges = [(c00, c10), (c10, c11), (c11, c01), (c01, c00)]
    rng.shuffle(edges)
    for ea, eb in edges[:3]:
        acc.add('iron_weld', _weld_seam(
            ea + n * (lift + t * 0.20), eb + n * (lift + t * 0.20), n,
            r=REPAIR['bead'], sink=sink + lift + 0.010, phase=rng.uniform(0.0, 6.28),
        ))
        counters['welds'] += 1


def _build_armor_lips(acc, skin_bvh, is_clear, open_spot, candidates_side, candidates_top, plan, placed, rng, counters):
    """Place bold overlapping bolted armor strips with proud beveled lips and continuous sculpted weld seams."""
    target = int(plan.get('repairs', REPAIR['most']))
    lip_spots = list(plan.get('lip_spots', ()))
    n_rep = 0
    own_placed = []

    def try_place(loc, nrm, w, h, t, tilt_deg, mat_p, lip_m, strict_spacing):
        nonlocal n_rep
        n, u, v = _frame(nrm, dorsal=(abs(nrm.z) < 0.7))
        ang = math.radians(tilt_deg)
        u, v = u * math.cos(ang) + v * math.sin(ang), v * math.cos(ang) - u * math.sin(ang)
        rad = min(w, h) * 0.45
        if strict_spacing and any((loc - oc).length < REPAIR['spacing'] for oc in own_placed):
            return False
        if any((loc - pc).length < pr + rad + 0.02 for pc, pr in placed):
            return False
        if not is_clear(loc + n * 0.04, rad, half_u=w * 0.50, half_v=h * 0.50, u=u, v=v):
            return False
        ok_spot, lo_off, hi_off = open_spot(loc, n, u, v, w + 0.03, h + 0.03, max_step=0.095)
        if not ok_spot:
            return False
        sink = max(0.030, -lo_off + 0.026)
        lift = max(0.0, hi_off)
        _add_bolted_armor_strip(acc, loc, n, u, v, w, h, t, sink, mat_p, lip_m, rng, counters, lift=lift)
        placed.append((loc, max(w, h) * 0.44))
        own_placed.append(loc)
        n_rep += 1
        return True

    # Curated hero seam locations first (raycast-fitted to actual hull skin)
    for sp in lip_spots:
        if n_rep >= target:
            break
        origin = Vector(sp['origin'])
        rdir = Vector(sp['dir']).normalized()
        loc, nrm, _, _ = skin_bvh.ray_cast(origin, rdir, 6.0)
        if loc is None:
            continue
        w = float(sp.get('w', rng.uniform(*REPAIR['w'])))
        h = float(sp.get('h', rng.uniform(*REPAIR['h'])))
        t = float(sp.get('t', rng.uniform(*REPAIR['t'])))
        tilt = float(sp.get('tilt', rng.uniform(-7.0, 7.0)))
        mat_p = sp.get('mat', rng.choice(REPAIR['mats']))
        lip_m = sp.get('lip', 'brass_strap' if rng.random() < 0.55 else 'iron_edge')
        try_place(loc, nrm.normalized(), w, h, t, tilt, mat_p, lip_m, strict_spacing=False)

    # Procedural flanking & deck bolted armor strips to fill remaining quota
    for c, n in candidates_side + candidates_top:
        if n_rep >= target:
            break
        w = rng.uniform(*REPAIR['w'])
        h = rng.uniform(*REPAIR['h'])
        t = rng.uniform(*REPAIR['t'])
        tilt = rng.uniform(-9.0, 9.0)
        mat_p = rng.choice(REPAIR['mats'])
        lip_m = 'brass_strap' if rng.random() < 0.45 else 'iron_edge'
        try_place(c, n, w, h, t, tilt, mat_p, lip_m, strict_spacing=True)

    counters['repairs'] = n_rep


def _build_scrapes(acc, skin_bvh, is_clear, plan, rng, counters):
    """Bold beveled bare-iron wear-strips along major hull/spade/spine/stern chamfers with riveted brass hold-down clips."""
    edges = list(plan.get('edges', ()))
    target = int(plan.get('scrapes', SCRAPE['most']))
    n_scr = 0
    for _ in range(220):
        if n_scr >= target or not edges:
            break
        x0, x1, at = rng.choice(edges)
        ln = rng.uniform(*SCRAPE['run'])
        if x1 - x0 < 0.35:
            continue
        xs = rng.uniform(x0, max(x0, x1 - ln))
        run, prev = [], None
        x = xs
        while x <= min(x1, xs + ln):
            p, n = at(x)
            p, n = Vector(p), Vector(n).normalized()
            loc, nrm, _, _ = skin_bvh.ray_cast(p + n * 1.2, -n, 3.0)
            if loc is None or (prev is not None and abs((loc - prev).dot(n)) > SCRAPE['jump']):
                break
            if not is_clear(loc + n * 0.02, 0.07):
                break
            run.append((loc.copy(), n))
            prev = loc
            x += SCRAPE['step']
        if len(run) < 5:
            continue
        w = rng.uniform(*SCRAPE['w'])
        t_h = SCRAPE['t']
        pts = [q for q, _ in run]
        nrms = [n for _, n in run]

        def prof(i, frac, p, tang, side, n_o):
            ww = w * (0.65 + 0.35 * math.sin(math.pi * max(0.05, min(0.95, frac))))
            return [
                p - side * (ww * 0.55) - n_o * 0.022,
                p - side * (ww * 0.50) + n_o * (t_h * 0.55),
                p - side * (ww * 0.32) + n_o * t_h,
                p + side * (ww * 0.32) + n_o * t_h,
                p + side * (ww * 0.50) + n_o * (t_h * 0.55),
                p + side * (ww * 0.55) - n_o * 0.022,
            ]

        acc.add('iron_edge', _sweep_profile(pts, nrms, prof, cap_taper=0.015))
        # Riveted brass clamp clips near both ends of the wear-strip
        for ci in (1, len(run) - 2):
            qp, qn = run[ci]
            qt = (run[min(len(run) - 1, ci + 1)][0] - run[max(0, ci - 1)][0]).normalized()
            qs = qn.cross(qt).normalized()
            acc.add('brass_strap', _bevel_box(qp, qn, qt, qs, 0.075, w * 1.38, -0.020, t_h + 0.012, bev_u=0.008, bev_v=0.008))
            acc.add('iron_weld', _hex_bolt(qp + qn * (t_h + 0.010), qn, 0.011, 0.012, sink=0.014))
            counters['bolts'] += 1
        n_scr += 1
    counters['scrapes'] = n_scr


# --------------------------------------------------------------------------------------------- family 3: hazard grab-rails & bumpers
def _build_rails_and_bumpers(acc, skin_bvh, is_clear, plan, placed, counters):
    """Heavy industrial roll-cage grab-rails, gusseted stanchions, and prow/flank ram-bumper brackets."""
    rails = plan.get('rails', ())
    for spec in rails:
        p_start = Vector(spec['start'])
        p_end = Vector(spec['end'])
        rdir = Vector(spec['dir']).normalized()
        kind = spec.get('kind', 'rail')  # 'bumper' | 'rail'
        standoff = float(spec.get('standoff', 0.088 if kind == 'bumper' else 0.070))
        bar_r = float(spec.get('bar_r', 0.026 if kind == 'bumper' else 0.021))
        span = (p_end - p_start).length
        if span < 0.30:
            continue
        n_posts = max(2, int(round(span / float(spec.get('post_pitch', 0.50)))) + 1)
        # Raycast each candidate stanchion onto actual hull skin
        valid_posts = []
        for i in range(n_posts):
            f = i / (n_posts - 1)
            probe = p_start.lerp(p_end, f)
            loc, nrm, _, _ = skin_bvh.ray_cast(probe + rdir * 2.2, -rdir, 5.0)
            if loc is None:
                valid_posts.append(None)
                continue
            nrm = nrm.normalized()
            bar_pt = loc + nrm * standoff
            if not is_clear(loc + nrm * 0.02, 0.09) or not is_clear(bar_pt, 0.09):
                valid_posts.append(None)
                continue
            valid_posts.append((loc.copy(), nrm.copy(), bar_pt))

        # Split into contiguous obstacle-free runs of >= 2 posts
        runs = []
        cur = []
        for vp in valid_posts:
            if vp is None:
                if len(cur) >= 2:
                    runs.append(cur)
                cur = []
            else:
                if cur:
                    mid = cur[-1][2].lerp(vp[2], 0.5)
                    if not is_clear(mid, 0.08) or (vp[0] - cur[-1][0]).length > 0.95 or vp[1].dot(cur[-1][1]) < 0.45:
                        if len(cur) >= 2:
                            runs.append(cur)
                        cur = [vp]
                        continue
                cur.append(vp)
        if len(cur) >= 2:
            runs.append(cur)

        for run in runs:
            if (run[-1][0] - run[0][0]).length < 0.30:
                continue
            # Build continuous bull-bar / roll-cage rail curving solidly into both end mounting pads
            bar_pts = [run[0][0] - run[0][1] * 0.020]
            for idx_p, (loc, nrm, bp) in enumerate(run):
                if idx_p == 0:
                    # Slight bevel elbow at start
                    t_fwd = (run[1][2] - bp).normalized()
                    bar_pts.append(bp + t_fwd * 0.03)
                elif idx_p == len(run) - 1:
                    t_back = (run[-2][2] - bp).normalized()
                    bar_pts.append(bp + t_back * 0.03)
                else:
                    bar_pts.append(bp)
            bar_pts.append(run[-1][0] - run[-1][1] * 0.020)
            bar_mat = 'iron_edge' if kind == 'bumper' else 'steel'
            acc.add(bar_mat, _tube_polyline(bar_pts, bar_r, seg=8, cap_taper=0.006))

            # Optional second parallel lower guard bar on heavy ram-bumpers
            if kind == 'bumper' and len(run) >= 2:
                bar_pts_lo = []
                for idx_p, (loc, nrm, bp) in enumerate(run):
                    tang = (run[min(len(run) - 1, idx_p + 1)][0] - run[max(0, idx_p - 1)][0]).normalized()
                    side = nrm.cross(tang).normalized()
                    if side.z > 0.0:
                        side = -side
                    off_p = loc + nrm * (standoff * 0.62) + side * (bar_r * 2.15)
                    if idx_p == 0:
                        bar_pts_lo.append(loc + side * (bar_r * 2.0) - nrm * 0.022)
                    bar_pts_lo.append(off_p)
                    if idx_p == len(run) - 1:
                        bar_pts_lo.append(loc + side * (bar_r * 2.0) - nrm * 0.022)
                acc.add('steel', _tube_polyline(bar_pts_lo, bar_r * 0.78, seg=6, cap_taper=0.005))

            # Gusseted stanchion brackets, bolted iron flange feet, scorched-brass clamp sleeves, hex bolts
            for idx_p, (loc, nrm, bp) in enumerate(run):
                tang = (run[min(len(run) - 1, idx_p + 1)][0] - run[max(0, idx_p - 1)][0]).normalized()
                tang = (tang - nrm * tang.dot(nrm)).normalized()
                side = nrm.cross(tang).normalized()
                pad_w = 0.125 if kind == 'bumper' else 0.105
                pad_h = 0.105 if kind == 'bumper' else 0.088
                # Bolted iron flange basepad deeply sunk into hull
                acc.add('iron', _bevel_box(loc, nrm, tang, side, pad_w, pad_h, -0.032, 0.022, bev_u=0.012, bev_v=0.012))
                # Twin forged anchor bolts on each stanchion flange
                for su in (-1.0, 1.0):
                    acc.add('iron_weld', _hex_bolt(
                        loc + tang * (su * pad_w * 0.34) + side * (pad_h * 0.28) + nrm * 0.020,
                        nrm, 0.012, 0.013, sink=0.016,
                    ))
                    acc.add('iron_weld', _hex_bolt(
                        loc + tang * (su * pad_w * 0.34) - side * (pad_h * 0.28) + nrm * 0.020,
                        nrm, 0.012, 0.013, sink=0.016,
                    ))
                    counters['bolts'] += 2
                # Heavy tapered structural stanchion strut + anti-shear gusset fin
                acc.add('steel', _bevel_box(
                    loc, nrm, tang, side,
                    0.056 if kind == 'bumper' else 0.044,
                    0.052 if kind == 'bumper' else 0.042,
                    -0.020, standoff + bar_r * 0.55,
                    bev_u=0.010, bev_v=0.010, shoulder=0.50,
                ))
                # Scorched-brass clamp collar sleeve gripping the heavy bar at each stanchion knuckle
                acc.add('brass_strap', _cyl(
                    bp, tang, nrm, side, bar_r * 1.48, -0.032, 0.032, k=8, r1=bar_r * 1.48,
                ))
                placed.append((loc, 0.14))
            counters['rails'] += 1


# --------------------------------------------------------------------------------------------- family 4: shackles & conduits
def _add_tow_shackle(acc, c, n, u, v, scale, counters, sink=0.035):
    """Heavy forged D-ring tow shackle & bolted clevis lug, compact and seated solidly inside its unified anchor pad."""
    # Unified heavy beveled iron anchor baseplate deeply sunk into hull skin (contains both clevis & D-ring keeper-saddle)
    pw, ph, pt = 0.24 * scale, 0.16 * scale, 0.028 * scale
    acc.add('iron', _bevel_box(c, n, u, v, pw, ph, -sink, pt, bev_u=0.015 * scale, bev_v=0.014 * scale))
    # Four chunky corner anchor hex bolts
    for su in (-1.0, 1.0):
        for sv in (-1.0, 1.0):
            acc.add('iron_weld', _hex_bolt(
                c + u * (su * pw * 0.38) + v * (sv * ph * 0.34) + n * pt,
                n, 0.014 * scale, 0.015 * scale, sink=0.018,
            ))
            counters['bolts'] += 1
    # Twin heavy forged clevis cheek ears rising cleanly from the aft half of the basepad
    clevis_u = -0.048 * scale
    ear_off = 0.044 * scale
    ear_h = 0.082 * scale
    for sv in (-1.0, 1.0):
        acc.add('steel', _bevel_box(
            c + u * clevis_u + v * (sv * ear_off), n, u, v,
            0.092 * scale, 0.028 * scale, pt * 0.3, pt + ear_h,
            bev_u=0.020 * scale, bev_v=0.005 * scale, shoulder=0.55,
        ))
    # Heavy scorched-brass clevis cross-pin bridging both cheek ears + oversized hex lock-nut caps
    pin_c = c + u * clevis_u + n * (pt + ear_h * 0.62)
    pin_half = ear_off + 0.028 * scale
    acc.add('brass_strap', _cyl(pin_c, v, u, n, 0.018 * scale, -pin_half, pin_half, k=8))
    for sv in (-1.0, 1.0):
        acc.add('iron_weld', _hex_bolt(pin_c + v * (sv * pin_half), v * sv, 0.021 * scale, 0.014 * scale, sink=0.014))
        counters['bolts'] += 1
    # Bolted keeper-saddle cradle on the forward half of the SAME baseplate (zero overhang past hull steps!)
    rest_u = 0.072 * scale
    acc.add('brass_strap', _bevel_box(
        c + u * rest_u, n, u, v,
        0.046 * scale, 0.095 * scale, pt * 0.4, pt + 0.024 * scale,
        bev_u=0.008 * scale, bev_v=0.008 * scale,
    ))
    # Compact, thick forged 3D U-shackle D-ring smoothly curved over 9 stations from cross-pin onto the keeper-saddle
    d_r = 0.017 * scale
    loop_w = ear_off * 0.74
    bow_pts = []
    # Smooth horseshoe arch lying angled down from pin_c onto the keeper-saddle
    for k in range(9):
        t = k / 8.0  # 0 -> 1 around U-loop from -v pin to +v pin
        ang = -math.pi * 0.5 + math.pi * t
        s_fwd = math.cos(ang)  # 0 at pins, 1 at bow apex
        s_lat = math.sin(ang)  # -1 at -v pin, 0 at apex, +1 at +v pin
        u_pos = clevis_u + (rest_u - clevis_u + 0.012 * scale) * (s_fwd ** 0.85)
        v_pos = s_lat * loop_w * (1.0 + 0.14 * s_fwd)
        n_pos = (pt + ear_h * 0.62) * (1.0 - 0.54 * s_fwd) + (pt + 0.028 * scale) * (0.54 * s_fwd)
        bow_pts.append(c + u * u_pos + v * v_pos + n * n_pos)
    acc.add('iron_weld', _tube_polyline(bow_pts, d_r, seg=8, cap_taper=0.004))


def _add_cleat(acc, c, n, u, v, scale, counters, sink=0.035):
    """Heavy horned industrial salvage tie-down bollard / cleat bolted flat onto deck/flank armor."""
    pw, ph, pt = 0.22 * scale, 0.12 * scale, 0.024 * scale
    acc.add('iron', _bevel_box(c, n, u, v, pw, ph, -sink, pt, bev_u=0.012 * scale, bev_v=0.012 * scale))
    # Twin stubby pedestal posts
    for su in (-1.0, 1.0):
        acc.add('steel', _bevel_box(
            c + u * (su * 0.048 * scale), n, u, v,
            0.038 * scale, 0.044 * scale, pt * 0.4, pt + 0.056 * scale,
            bev_u=0.006 * scale, bev_v=0.006 * scale,
        ))
        acc.add('iron_weld', _hex_bolt(
            c + u * (su * 0.088 * scale) + n * pt, n, 0.013 * scale, 0.014 * scale, sink=0.016,
        ))
        counters['bolts'] += 1
    # Heavy horned scorched-brass cross-bar cap bridging both posts
    acc.add('brass_strap', _bevel_box(
        c + n * (pt + 0.044 * scale), n, u, v,
        0.25 * scale, 0.052 * scale, 0.0, 0.034 * scale,
        bev_u=0.032 * scale, bev_v=0.010 * scale, shoulder=0.55,
    ))


def _build_shackles_and_conduits(acc, skin_bvh, is_clear, open_spot, plan, placed, counters):
    """Build rigged forged D-ring tow shackles, tie-down cleats, and external armored conduit runs with brass clamps."""
    own_shackles = []
    for sp in plan.get('shackles', ()):
        origin = Vector(sp['origin'])
        rdir = Vector(sp['dir']).normalized()
        loc, nrm, _, _ = skin_bvh.ray_cast(origin, rdir, 6.0)
        if loc is None:
            continue
        nrm = nrm.normalized()
        scale = float(sp.get('scale', 1.0))
        n, u, v = _frame(nrm, dorsal=(abs(nrm.z) < 0.7))
        if sp.get('flip_u'):
            u, v = -u, -v
        if not is_clear(loc + n * 0.05, 0.10 * scale, half_u=0.11 * scale, half_v=0.09 * scale, u=u, v=v):
            continue
        if any((loc - pc).length < pr + 0.08 * scale for pc, pr in placed):
            continue
        if any((loc - sc_p).length < 0.36 for sc_p in own_shackles):
            continue
        ok_spot, lo_off, hi_off = open_spot(loc, n, u, v, 0.22 * scale, 0.16 * scale, max_step=0.085)
        if not ok_spot:
            continue
        lift = max(0.0, hi_off)
        sink = max(0.035, (lift - lo_off) + 0.028)
        seat_c = loc + n * lift
        if sp.get('kind', 'shackle') == 'cleat':
            _add_cleat(acc, seat_c, n, u, v, scale, counters, sink=sink)
        else:
            _add_tow_shackle(acc, seat_c, n, u, v, scale, counters, sink=sink)
        placed.append((loc, 0.14 * scale))
        own_shackles.append(loc)
        counters['shackles'] += 1

    # External armored twin-conduit runs with bolted scorched-brass U-clamps
    for cs in plan.get('conduits', ()):
        p_a = Vector(cs['start'])
        p_b = Vector(cs['end'])
        rdir = Vector(cs['dir']).normalized()
        span = (p_b - p_a).length
        if span < 0.35:
            continue
        n_pts = max(4, int(round(span / 0.18)) + 1)
        run = []
        for i in range(n_pts):
            probe = p_a.lerp(p_b, i / (n_pts - 1))
            loc, nrm, _, _ = skin_bvh.ray_cast(probe + rdir * 2.0, -rdir, 5.0)
            if loc is None:
                continue
            nrm = nrm.normalized()
            if not is_clear(loc + nrm * 0.03, 0.075):
                if len(run) >= 3:
                    break
                run = []
                continue
            if any((loc - pc).length < pr + 0.02 for pc, pr in placed if pr >= 0.14):
                if len(run) >= 3:
                    break
                run = []
                continue
            if run and ((loc - run[-1][0]).length > 0.28 or abs((loc - run[-1][0]).dot(nrm)) > 0.085 or nrm.dot(run[-1][1]) < 0.65):
                if len(run) >= 3:
                    break
                run = [(loc.copy(), nrm.copy())]
                continue
            run.append((loc.copy(), nrm.copy()))
        if len(run) < 3 or (run[-1][0] - run[0][0]).length < 0.32:
            continue

        r_main, r_sub = 0.019, 0.013
        sep = 0.026
        pts_a, pts_b = [], []
        for idx_r, (lp, ln) in enumerate(run):
            tang = (run[min(len(run) - 1, idx_r + 1)][0] - run[max(0, idx_r - 1)][0]).normalized()
            side = ln.cross(tang).normalized()
            lift_a = ln * (r_main + 0.008) + side * sep
            lift_b = ln * (r_sub + 0.008) - side * sep
            if idx_r == 0:
                pts_a.append(lp + side * sep - ln * 0.022)
                pts_b.append(lp - side * sep - ln * 0.022)
            pts_a.append(lp + lift_a)
            pts_b.append(lp + lift_b)
            if idx_r == len(run) - 1:
                pts_a.append(lp + side * sep - ln * 0.022)
                pts_b.append(lp - side * sep - ln * 0.022)
        acc.add('steel', _tube_polyline(pts_a, r_main, seg=8, cap_taper=0.004))
        acc.add('iron_edge', _tube_polyline(pts_b, r_sub, seg=6, cap_taper=0.004))

        # Chunky bolted scorched-brass U-clamp brackets pinning both conduits tight against the hull
        clamp_step = max(1, len(run) // max(2, int(round(span / 0.34))))
        for ci in range(0, len(run), clamp_step):
            lp, ln = run[ci]
            tang = (run[min(len(run) - 1, ci + 1)][0] - run[max(0, ci - 1)][0]).normalized()
            tang = (tang - ln * tang.dot(ln)).normalized()
            side = ln.cross(tang).normalized()
            # Iron base shoe sunk into hull
            acc.add('iron', _bevel_box(lp, ln, tang, side, 0.068, 0.145, -0.026, 0.016, bev_u=0.007, bev_v=0.008))
            # Scorched-brass U-clamp saddle arching over both conduits
            acc.add('brass_strap', _bevel_box(lp, ln, tang, side, 0.048, 0.102, 0.006, r_main * 2.0 + 0.016, bev_u=0.006, bev_v=0.010))
            for sv in (-1.0, 1.0):
                acc.add('iron_weld', _hex_bolt(lp + side * (sv * 0.056) + ln * 0.016, ln, 0.010, 0.011, sink=0.014))
                counters['bolts'] += 1
            placed.append((lp, 0.10))
        counters['conduits'] += 1


# --------------------------------------------------------------------------------------------- family 5: caged dull-red work lamps
def _add_caged_work_lamp(acc, c, n, u, v, w, h, d, use_brass_brow, counters, lift=0.0, sink=0.032):
    """Chunky industrial caged work lamp with bolted iron brackets, protective rib cage/brow, and recessed dull-red slit_b lens."""
    c_top = c + n * lift
    # 1. Heavy bolted iron mounting baseplate + twin flanged side mounting ears sunk deeply into the hull
    acc.add('iron', _bevel_box(c_top, n, u, v, w * 1.32, h * 1.24, -(sink + lift), d * 0.26, bev_u=0.010, bev_v=0.010))
    for su in (-1.0, 1.0):
        for sv in (-1.0, 1.0):
            acc.add('iron_weld', _hex_bolt(
                c_top + u * (su * w * 0.54) + v * (sv * h * 0.44) + n * (d * 0.24),
                n, 0.011, 0.012, sink=0.016,
            ))
            counters['bolts'] += 1

    # 2. Stepped armored steel housing shroud forming a deep recessed embrasure (4 perimeter walls)
    wall = min(w, h) * 0.18
    in_w = w - 2.0 * wall
    in_h = h - 2.0 * wall
    # Top & bottom housing walls
    for sv in (-1.0, 1.0):
        acc.add('steel', _bevel_box(
            c_top + v * (sv * (in_h * 0.5 + wall * 0.5)), n, u, v,
            w, wall, d * 0.14, d * 0.88, bev_u=0.006, bev_v=0.005,
        ))
    # Fore & aft side housing walls
    for su in (-1.0, 1.0):
        acc.add('steel', _bevel_box(
            c_top + u * (su * (in_w * 0.5 + wall * 0.5)), n, u, v,
            wall, in_h + wall * 0.35, d * 0.14, d * 0.88, bev_u=0.005, bev_v=0.005,
        ))

    # 3. Shadowed dark inner cavity back wall
    acc.add('dark', _bevel_box(c_top, n, u, v, in_w + 0.008, in_h + 0.008, d * 0.12, d * 0.30))

    # 4. Recessed dull-red salvage lamp lens (slit_b, strictly under stack.py SLITS['cap'] brightness guide!)
    # Sits strictly recessed BEHIND d*0.88 housing rim and protective rib cage bars, cleanly visible between the cage ribs!
    acc.add(MARKER['lens'], _bevel_box(
        c_top, n, u, v, in_w * 0.92, in_h * 0.88, d * 0.34, d * 0.68,
        bev_u=0.005, bev_v=0.005, shoulder=0.65,
    ))

    # 5. Protective heavy forged iron rib-cage guard bars standing proud in front of the recessed lens (twin vertical ribs + lower sill bar)
    bar_w = max(0.008, w * 0.048)
    for frac in (-0.28, 0.28):
        acc.add('iron_weld', _bevel_box(
            c_top + u * (in_w * frac), n, u, v,
            bar_w, h * 0.94, d * 0.72, d * 1.00, bev_u=bar_w * 0.25, bev_v=0.004,
        ))
    # Lower horizontal protective crash-bar across the sill so the dull-red center pane stays cleanly readable from 3/4-above
    acc.add('iron_weld', _bevel_box(
        c_top - v * (in_h * 0.36), n, u, v, w * 0.96, max(0.008, h * 0.075), d * 0.76, d * 1.02, bev_u=0.004, bev_v=0.003,
    ))

    # 6. Heavy cantilevered blast-visor brow + twin side cheek gussets shielding the lamp from above without hiding the recessed lens
    brow_mat = 'brass_strap' if use_brass_brow else 'steel'
    acc.add(brow_mat, _bevel_box(
        c_top + v * (h * 0.50 + wall * 0.42), n, u, v,
        w * 1.24, wall * 1.15, d * 0.18, d * 1.18, bev_u=0.012, bev_v=0.008, shoulder=0.60,
    ))
    # Side cheek gussets bracing the cantilevered visor back into the housing
    for su in (-1.0, 1.0):
        acc.add(brow_mat, _bevel_box(
            c_top + u * (su * (w * 0.50 + wall * 0.15)) + v * (h * 0.24), n, u, v,
            wall * 0.78, h * 0.62, d * 0.18, d * 1.04, bev_u=0.005, bev_v=0.008,
        ))


def _build_work_lamps(acc, skin_bvh, is_clear, open_spot, candidates_side, plan, placed, rng, counters):
    """Place chunky industrial caged dull-red work lamps along both flanks."""
    target = int(plan.get('markers', MARKER['most']))
    n_mark = 0
    own_placed = []
    lamp_spots = list(plan.get('lamp_spots', ()))

    def try_lamp(loc, nrm, w, h, d, use_brass, strict_spacing):
        nonlocal n_mark
        if abs(nrm.y) < 0.58:
            return False
        n, u, v = _frame(nrm, dorsal=True)
        if strict_spacing and any((loc - oc).length < MARKER['spacing'] for oc in own_placed):
            return False
        if any((loc - pc).length < pr + w * 0.55 + 0.02 for pc, pr in placed):
            return False
        if not is_clear(loc + n * (d * 0.65), w * 0.45, half_u=w * 0.65, half_v=h * 0.65, u=u, v=v):
            return False
        ok_spot, lo_off, hi_off = open_spot(loc, n, u, v, w * 1.25, h * 1.20, max_step=0.085)
        if not ok_spot:
            return False
        sink = max(0.032, -lo_off + 0.026)
        lift = max(0.0, hi_off)
        _add_caged_work_lamp(acc, loc, n, u, v, w, h, d, use_brass, counters, lift=lift, sink=sink)
        placed.append((loc, max(w, h) * 0.68))
        own_placed.append(loc)
        n_mark += 1
        return True

    # Curated hero flank stations first
    for idx_l, sp in enumerate(lamp_spots):
        if n_mark >= target:
            break
        origin = Vector(sp['origin'])
        rdir = Vector(sp['dir']).normalized()
        loc, nrm, _, _ = skin_bvh.ray_cast(origin, rdir, 6.0)
        if loc is None:
            continue
        w = float(sp.get('w', rng.uniform(*MARKER['w'])))
        h = float(sp.get('h', rng.uniform(*MARKER['h'])))
        d = float(sp.get('d', rng.uniform(*MARKER['d'])))
        try_lamp(loc, nrm.normalized(), w, h, d, (idx_l % 3 != 2), strict_spacing=False)

    # Procedural flank candidates for remaining work lamps
    for c, n in candidates_side:
        if n_mark >= target:
            break
        w = rng.uniform(*MARKER['w'])
        h = rng.uniform(*MARKER['h'])
        d = rng.uniform(*MARKER['d'])
        try_lamp(c, n, w, h, d, rng.random() < 0.65, strict_spacing=True)

    counters['markers'] = n_mark


# --------------------------------------------------------------------------------------------- main entry point
def place(K, plan):
    import bpy
    for o in [o for o in bpy.data.objects if o.name.startswith('hull_fs_')]:
        bpy.data.objects.remove(o, do_unlink=True)
    bpy.context.view_layer.update()
    sc = bpy.context.scene
    dg = bpy.context.evaluated_depsgraph_get()
    rng = random.Random(plan.get('seed', 2916))
    L = K.length
    pts = [Vector(p['pos']) for p in getattr(K, 'points', []) if p['kind'] in ('breach', 'rcs', 'board')]

    skin_bvh, mass_bvh, part_obs, turret_cyls, exit_boxes, lo, hi = _collect_scene_geometry(K)
    if skin_bvh is None:
        return

    def clear_of_points(c, r=0.0):
        return all((c - p).length > CLEAR_POINTS * L + r for p in pts)

    def _pt_clear(q, pad=0.0):
        if not clear_of_points(q, min(pad, 0.08)):
            return False
        for cx, cy, z_lo, z_hi, rad in turret_cyls:
            if z_lo - 0.04 <= q.z <= z_hi + 0.06 and math.hypot(q.x - cx, q.y - cy) < rad + pad:
                return False
        ep = min(pad, 0.05)
        for elo, ehi in exit_boxes:
            if (elo.x - ep <= q.x <= ehi.x + ep
                    and elo.y - ep <= q.y <= ehi.y + ep
                    and elo.z - ep <= q.z <= ehi.z + ep):
                return False
        for olo, ohi, obvh, opad in part_obs:
            tot = opad + pad
            if (olo.x - tot <= q.x <= ohi.x + tot
                    and olo.y - tot <= q.y <= ohi.y + tot
                    and olo.z - tot <= q.z <= ohi.z + tot):
                near = obvh.find_nearest(q)
                if near[0] is not None and near[3] < tot:
                    return False
        return True

    def is_clear(c, pad=0.0, half_u=0.0, half_v=0.0, u=None, v=None):
        if not _pt_clear(c, pad):
            return False
        if u is not None and v is not None and (half_u > 1e-4 or half_v > 1e-4):
            for su, sv in ((-1, -1), (1, -1), (1, 1), (-1, 1)):
                if not _pt_clear(c + u * (su * half_u) + v * (sv * half_v), 0.025):
                    return False
        return True

    def open_spot(c, n, u, v, w, h, max_step=0.09):
        """Confirm the footprint rests cleanly on outermost hull skin (tolerating #1684 plate bevel steps)."""
        offs = []
        for a, b in ((0, 0), (-1, -1), (1, -1), (1, 1), (-1, 1), (0, -1), (0, 1), (-1, 0), (1, 0)):
            q = c + u * (a * w * 0.5) + v * (b * h * 0.5)
            ok, loc, _, _, ob, _ = sc.ray_cast(dg, q + n * 1.6, -n, distance=4.0)
            if not ok or ob is None or ob.get('role') != 'hull' or ob.get('inside') or ob.name.startswith(('hull_slits_', 'hull_fs_')):
                return False, 0.0, 0.0
            offs.append((loc - q).dot(n))
        lo_off, hi_off = min(offs), max(offs)
        if hi_off - lo_off > max_step or hi_off > 0.065 or lo_off < -0.075:
            return False, 0.0, 0.0
        return True, lo_off, hi_off

    def candidates(kind):
        out = []
        for i in range(260):
            x = lo.x + (hi.x - lo.x) * (0.06 + 0.88 * (i + rng.random()) / 260)
            if kind == 'side':
                s = rng.choice((1, -1))
                z = lo.z + (hi.z - lo.z) * rng.uniform(0.14, 0.88)
                ok, loc, nrm, _, ob, _ = sc.ray_cast(dg, Vector((x, s * (abs(hi.y) + abs(lo.y) + 2.0), z)), Vector((0.0, -s, 0.0)), distance=12.0)
                want = abs(nrm.y) > 0.72 if ok else False
            else:
                y = rng.uniform(lo.y * 0.72, hi.y * 0.72)
                ok, loc, nrm, _, ob, _ = sc.ray_cast(dg, Vector((x, y, hi.z + 2.0)), Vector((0.0, 0.0, -1.0)), distance=12.0)
                want = nrm.z > 0.72 if ok else False
            if not ok or not want or ob is None or ob.get('role') != 'hull' or ob.get('inside') or ob.name.startswith(('hull_slits_', 'hull_fs_')):
                continue
            out.append((loc.copy(), nrm.normalized()))
        rng.shuffle(out)
        return out

    cand_side = candidates('side')
    cand_top = candidates('top')

    acc = _Acc()
    placed = []
    counters = dict(collars=0, buckles=0, rails=0, shackles=0, conduits=0, markers=0, repairs=0, scrapes=0, bolts=0, welds=0)

    # 1. Riveted scorched-brass & iron salvage girth collar straps with tension buckles
    _build_collars(acc, skin_bvh, mass_bvh, is_clear, plan, placed, counters)
    # 2. Heavy industrial hazard grab-rails, stanchions, and prow/flank ram-bumper brackets
    _build_rails_and_bumpers(acc, skin_bvh, is_clear, plan, placed, counters)
    # 3. Rigged D-ring tow shackles, tie-down cleats, and external armored conduit clamps
    _build_shackles_and_conduits(acc, skin_bvh, is_clear, open_spot, plan, placed, counters)
    # 4. Chunky industrial caged dull-red work lamps (slit_b, strictly under brightness cap)
    _build_work_lamps(acc, skin_bvh, is_clear, open_spot, cand_side, plan, placed, rng, counters)
    # 5. Bold overlapping bolted armor-plate lips with continuous sculpted weld seams + scraped bare-iron wear-strips
    _build_armor_lips(acc, skin_bvh, is_clear, open_spot, cand_side, cand_top, plan, placed, rng, counters)
    _build_scrapes(acc, skin_bvh, is_clear, plan, rng, counters)

    for m, (V, F) in acc.b.items():
        if V and F:
            _mat(m)
            ob = K._obj('hull_fs_%s' % m, V, F, m, grp='hull', smooth=False)
            me = ob.data
            if len(me.polygons):
                bm = bmesh.new()
                bm.from_mesh(me)
                bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
                bm.to_mesh(me)
                bm.free()
                for poly in me.polygons:
                    poly.use_smooth = False
                me.update()

    K.fs_report = counters
    built_rows = [
        ('fs_markers', 'lamp', ['housing', 'hood', 'lens'], counters['markers']),
        ('fs_repairs', 'patch', ['slab', 'lift', 'rivet', 'weld'], counters['repairs']),
        ('fs_scrapes', 'rib', ['rib'], counters['scrapes']),
    ]
    if plan.get('collars'):
        built_rows.append(('fs_collars', 'rib', ['rib'], counters['collars']))
    if plan.get('rails'):
        built_rows.append(('fs_rails', 'pipe', ['run', 'flange'], counters['rails']))
    if plan.get('shackles') or plan.get('conduits'):
        built_rows.append(('fs_shackles', 'chain', ['link', 'lug'], counters['shackles'] + counters['conduits']))
    for iid, kind, subs, ok in built_rows:
        K.built[:] = [b for b in K.built if b.get('id') != iid]
        if ok:
            K.built.append(dict(id=iid, kind=kind, inv=[iid], shaped=True, detailed=True, subs=subs))
    print('[2916] FS-corsair', K.fs_report, flush=True)
