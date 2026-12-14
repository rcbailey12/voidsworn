# Ashfall Hullbreakers (corsair) sculptural 3D identity trim kit (issue 2916 R2 v2).
# Brings Ashfall up to Sunward #2910's cohesive hard-surface 3D craftsmanship bar while staying 100% Ashfall Hullbreaker
# industrial salvage character: heavy forged steel and oily iron framing, oil-darkened oxidized bronze/brass wear accents,
# recessed armored bulkhead inspection hatches, flush bolted forged tow shackles, and crisp unobstructed recessed battle-lamp
# hoods (slit_b under brightness cap). Zero clean ceremonial gold, zero bright neon lights, zero bars blocking lights, zero
# floating pipes, zero trim stacked on top of patchwork armor plates.
#
# Architectural discipline (R147 hard-surface + strict zero-interpenetration):
# Every trim island seats solidly (-0.024u) into a base structural hull mass (mass_bvh) and passes an exact 3D BVH clearance
# gate against ALL non-mass hull detail (patchwork plates, rivets, trophy slabs, salvaged slits), ALL non-hull parts (turrets,
# dishes, thrusters, lamps, hatches, vents, claws, launchers, engines, antenna), turret sweep cylinders, firing/exhaust exits,
# hardpoints, and every previously placed trim island before being committed. Continuous rails and structural ribs split cleanly
# with chamfered 3D bolted end-shoes wherever they approach an existing plate or fixture.
import importlib.util
import math
import os
import random
from types import MethodType

import bmesh
from mathutils import Vector
from mathutils.bvhtree import BVHTree

CLEAR_POINTS_FIT = 0.24   # world units around breach/rcs/board points for discrete wall fittings
CLEAR_POINTS_RAIL = 0.16  # world units around breach/rcs/board points for structural rails/ribs

# The clear samples on the untrimmed fleet (export7, main bee3db9b). Offsets from
# the sheet in the exporter's 25 x 17 side search, omitted where the centre won.
# Keep the side ray free even when the authored position is inside an armour step.
_BREACH_SAMPLES = {
    'corsair_A16': {1: (0, -1), 2: (-2, -4), 5: (-1, 0)},
    'corsair_A17': {0: (-12, 7), 1: (0, -1), 4: (-7, 2)},
    'corsair_A18': {0: (-3, 0)},
    'corsair_A19': {0: (2, 1), 1: (-10, 0), 3: (7, -2)},
    'corsair_A20': {1: (2, 0), 3: (-3, 0), 5: (8, 2), 6: (-5, -1)},
}


def _side_rays(K, outside):
    """Return the projected side rays in sheet units before any trim is attached."""
    if not K.points:
        return []
    import contract
    lo, hi = contract._bbox(outside)
    length = hi.x - lo.x
    samples = _BREACH_SAMPLES.get(K.code, {})
    rays = []
    for point in K.points:
        if point['kind'] not in ('breach', 'rcs', 'board'):
            continue
        x, y, z = point['pos']
        if point['kind'] == 'breach':
            dx, dz = samples.get(int(point['name'].split('_')[-1]), (0, 0))
            x += length * dx / 300
            z += length * dz / 200
        side = 1 if y > 0 else -1
        rays.append((Vector((x, side * .6 * length, z)), Vector((0, -side, 0))))
    return rays

_PREVIEW_MATS = {
    'brass_strap': ((0.22, 0.15, 0.065), 0.90, 0.36),
    'iron_weld': ((0.30, 0.29, 0.27), 0.92, 0.30),
    'iron_edge': ((0.34, 0.32, 0.30), 0.90, 0.32),
    'slit_frame': ((0.11, 0.11, 0.12), 0.86, 0.38),
}


def _mat(name):
    """Review materials for stack zones not in build_sheets/kit.py MATS (stage 5 repaints every zone by name)."""
    import bpy
    if bpy.data.materials.get(name) is not None or name in (
        'iron', 'steel', 'pale', 'rust', 'blood', 'soot', 'soot2', 'dark', 'brass'
    ):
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


def flank_plan(sections, beam, stations, levels, *, width=0.032, decks=()):
    """Fit paired chine rails to the sheet sections. Probe the bay walls between ribs
    for fittings, accepting only flat, clear footprints on the finished structure.
    Stations run bow to stern. Levels give the marker, door and towing pad heights.
    """
    plan = dict(rails=[], lamp_spots=[], hatch_spots=[], shackles=[], ribs=[])
    for side in (1, -1):
        for up in (1, -1):
            pts = []
            for x, port, starboard, bottom, top, ct, cb in sections:
                half = port if side > 0 else starboard
                bevel = (ct if up > 0 else cb) * 0.5
                z = (top if up > 0 else bottom) - up * bevel
                pts.append((x, side * (half - bevel), z))
            plan['rails'].append(dict(points=pts, normals=[(0, side, up)] * len(pts),
                                      half_w=width, h_base=width, h_crown=width * 0.5, min_len=0.21))
        for fore, aft, half, z, offset in decks:
            plan['rails'].append(dict(points=[(x, offset + side * half, z) for x in (fore, aft)],
                                      normals=[(0, side, 1)] * 2, half_w=width, min_len=0.20))

        y = side * beam
        direction = (0, -side, 0)
        for x in stations:
            plan['ribs'].append(dict(start=(x, y, min(levels) - 0.32), end=(x, y, max(levels) + 0.32),
                                     dir=direction, half_w=width, min_len=0.18))
        for index, (a, b) in enumerate(zip(stations, stations[1:])):
            x = (a + b) * 0.5
            plan['lamp_spots'].append(dict(origin=(x, y, levels[0]), dir=direction))
            plan['hatch_spots'].append(dict(origin=(x, y, levels[1]), dir=direction, w=0.28, h=0.19))
            plan['shackles'].append(dict(origin=(x, y, levels[2]), dir=direction,
                                         kind='cleat' if index % 3 == 1 else 'shackle'))
    return plan


def running_lamp(K, HP, fid, pos, normal, inv, *, radius=0.08, offset=(0, 0)):
    """Keep the original lamp mount, inventory and aperture contract."""
    lamp = recessed_running_lamp(HP, radius)
    if any(offset):
        # Eccentric bezel on a sloping face. Move the entire socket in its tangent plane.
        shift = Vector((*offset, 0))
        for component in lamp.comps:
            for v in component['verts']:
                v += shift
    return K._surface_part(fid, lamp, pos, normal, (0, 0, 1), inv,
                           'running light', 'lamp', 'picture', '', aperture=0.35)


def install(K, plan):
    """Attach the Ashfall 3D trim pass to run after the kit's own finish (plates, salvaged slits)."""
    base_finish = K.finish

    def finish(self):
        base_finish()
        place(self, plan)

    K.finish = MethodType(finish, K)


# --------------------------------------------------------------------------------------------- closed-manifold primitives
def _frame(n, prefer_u=None, dorsal=False):
    """Orthonormal right-handed surface frame (n out, u along, v across)."""
    n = Vector(n).normalized()
    if prefer_u is not None:
        u = Vector(prefer_u) - n * Vector(prefer_u).dot(n)
    else:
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
    """Closed watertight loft through matching-length rings (n >= 3). Guarantees non-empty closed solids."""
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


def _bevel_box(c, n, u, v, w, h, d0, d1, bev_u=0.0, bev_v=0.0, shoulder=0.65):
    """Closed manifold bevelled slab in local frame (n out, u along, v across), d0 < d1."""
    if w < 1e-4 or h < 1e-4 or (d1 - d0) < 1e-4:
        return [], []
    flip = (u.cross(v)).dot(n) < 0.0
    hw, hh = w * 0.5, h * 0.5
    bu = max(0.0, min(bev_u, hw * 0.44))
    bv = max(0.0, min(bev_v, hh * 0.44))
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
    """Closed 6-sided forged domed hex-bolt head seated deeply into its host flange."""
    if r < 1e-4 or h < 1e-4:
        return [], []
    c = Vector(c)
    n = Vector(n).normalized()
    u = n.orthogonal().normalized()
    w = n.cross(u).normalized()
    rings = []
    for rad, z in ((r, -sink), (r, h * 0.58), (r * 0.62, h)):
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
    """Sweep a crisp closed cross-section along a 3D polyline with matching outward normals."""
    if len(pts) < 2:
        return [], []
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
            cap = [v.lerp(cen, 0.32) + t * (step_sign * cap_taper) for v in r0]
            if end_idx == 0:
                rings.insert(0, cap)
            else:
                rings.append(cap)
    return _loft(rings)


def _tube_polyline(pts, r, seg=8, cap_taper=0.0):
    """Continuous closed octagonal bar swept cleanly along a 3D polyline."""
    if len(pts) < 2 or r < 1e-4:
        return [], []
    cp = [Vector(pts[0])]
    for p in pts[1:]:
        pv = Vector(p)
        if (pv - cp[-1]).length > 1e-3:
            cp.append(pv)
    if len(cp) < 2:
        return [], []
    t0 = (cp[1] - cp[0]).normalized()
    u = t0.orthogonal().normalized()
    frames = []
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
    rings = [
        [p + (u_ * math.cos(k * math.tau / seg) + v_ * math.sin(k * math.tau / seg)) * r for k in range(seg)]
        for p, _, u_, v_ in frames
    ]
    if cap_taper > 1e-4:
        p0, t0_, u0, v0 = frames[0]
        p1, t1_, u1, v1 = frames[-1]
        rc = r * 0.65
        rings.insert(0, [p0 - t0_ * cap_taper + (u0 * math.cos(k * math.tau / seg) + v0 * math.sin(k * math.tau / seg)) * rc for k in range(seg)])
        rings.append([p1 + t1_ * cap_taper + (u1 * math.cos(k * math.tau / seg) + v1 * math.sin(k * math.tau / seg)) * rc for k in range(seg)])
    return _loft(rings)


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


# --------------------------------------------------------------------------------------------- scene & zero-clash gate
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


def _pieces_bvh_aabb(pieces):
    verts, faces = [], []
    for _, (V, F) in pieces:
        if not V or not F:
            continue
        off = len(verts)
        verts.extend(Vector(v) for v in V)
        faces.extend(tuple(off + i for i in f) for f in F)
    if not verts or not faces:
        return None, None, None, verts
    lo = Vector((min(v.x for v in verts), min(v.y for v in verts), min(v.z for v in verts)))
    hi = Vector((max(v.x for v in verts), max(v.y for v in verts), max(v.z for v in verts)))
    return lo, hi, BVHTree.FromPolygons(verts, faces), verts


def _aabb_overlap(lo_a, hi_a, lo_b, hi_b, pad=0.0):
    return not (
        lo_a.x > hi_b.x + pad or lo_b.x > hi_a.x + pad
        or lo_a.y > hi_b.y + pad or lo_b.y > hi_a.y + pad
        or lo_a.z > hi_b.z + pad or lo_b.z > hi_a.z + pad
    )


class _Scene:
    def __init__(self, K):
        mass_objs = []
        plate_objs = []
        part_objs = []
        turret_cyls = []

        for o in K.coll.objects:
            if o.type != 'MESH' or not len(o.data.polygons) or o.name.startswith('hull_fs_'):
                continue
            if o.get('mass'):
                mass_objs.append(o)
            elif o.get('grp') == 'hull':
                # All patchwork plates, rivets, trophy slabs, and salvaged slits are strict keep-out obstacles!
                plate_objs.append(o)
            else:
                part_objs.append(o)

        # Turret sweep cylinders so no trim ever intrudes into gun turn volumes
        by_gun = {}
        for o in part_objs:
            if o.get('part_kind') == 'gun':
                fid = o.name.split('_')[0]
                by_gun.setdefault(fid, []).append(o)
        for olist in by_gun.values():
            piv = next((o for o in olist if '_mount_' in o.name), olist[0])
            pws = [piv.matrix_world @ Vector(c) for c in piv.bound_box]
            cx = 0.5 * (min(v.x for v in pws) + max(v.x for v in pws))
            cy = 0.5 * (min(v.y for v in pws) + max(v.y for v in pws))
            turn = [o for o in olist if '_turn_' in o.name]
            if turn:
                tws = [o.matrix_world @ Vector(c) for o in turn for c in o.bound_box]
                r = max(math.hypot(v.x - cx, v.y - cy) for v in tws) + 0.14
                z_lo = min(v.z for v in tws) - 0.06
                z_hi = max(v.z for v in tws) + 0.25
                turret_cyls.append((cx, cy, z_lo, z_hi, r))

        # Firing, launch, and exhaust corridors
        exit_boxes = []
        for fd in K.fitdata:
            for ap in fd.get('apertures', ()):
                p = Vector(ap['pos'])
                d = Vector(ap['dir']).normalized()
                r = ap.get('r', 0.10) + 0.09
                exit_boxes.append((p, d, r, min(ap.get('length', 2.0), 2.5)))
            for ex in fd.get('exhausts', ()):
                p = Vector(ex['pos'])
                d = Vector(ex['dir']).normalized()
                r = ex.get('r', 0.22) + 0.14
                exit_boxes.append((p, d, r, min(ex.get('length', 2.2), 2.5)))

        self.K = K
        self.mass_objs = mass_objs
        self.mass_bvh = _build_bvh(mass_objs)
        self.plate_bvh = _build_bvh(plate_objs)
        self.part_bvh = _build_bvh(part_objs)
        self.turret_cyls = turret_cyls
        self.exit_boxes = exit_boxes
        self.points = [Vector(p['pos']) for p in K.points if p['kind'] in ('breach', 'rcs', 'board')]
        self.side_rays = []
        self.projected = []
        for start, direction in _side_rays(K, mass_objs + plate_objs + part_objs):
            hits = [b.ray_cast(start, direction) for b in (self.mass_bvh, self.plate_bvh) if b]
            depth = min((d for hit, _, _, d in hits if hit is not None), default=None)
            if depth is not None:
                self.side_rays.append((start, direction, depth))
                self.projected.append(start + direction * depth)
        self.placed_obs = []  # list of (lo, hi, bvh) for committed trim islands

    def in_turret_or_exit(self, p, pad=0.0):
        for cx, cy, zlo, zhi, r in self.turret_cyls:
            if zlo - pad <= p.z <= zhi + pad and math.hypot(p.x - cx, p.y - cy) <= r + pad:
                return True
        for orig, d, r, ln in self.exit_boxes:
            rel = p - orig
            t = rel.dot(d)
            if -0.04 <= t <= ln:
                perp = (rel - d * t).length
                if perp <= r + pad:
                    return True
        return False

    def near_point(self, p, clear_r):
        return any((p - q).length < clear_r for q in self.points)

    def dist_plate(self, p):
        if self.plate_bvh is None:
            return 999.0
        _, _, _, d = self.plate_bvh.find_nearest(p)
        return d

    def dist_part(self, p):
        if self.part_bvh is None:
            return 999.0
        _, _, _, d = self.part_bvh.find_nearest(p)
        return d

    def dist_placed(self, p):
        best = 999.0
        for lo, hi, bvh in self.placed_obs:
            # Quick AABB lower bound
            dx = max(lo.x - p.x, 0.0, p.x - hi.x)
            dy = max(lo.y - p.y, 0.0, p.y - hi.y)
            dz = max(lo.z - p.z, 0.0, p.z - hi.z)
            if math.sqrt(dx * dx + dy * dy + dz * dz) >= best:
                continue
            _, _, _, d = bvh.find_nearest(p)
            if d < best:
                best = d
        return best

    def sample_clear(self, p, plate_r=0.036, part_r=0.055, self_r=0.020, point_r=CLEAR_POINTS_RAIL):
        if self.in_turret_or_exit(p, pad=0.04):
            return False
        if point_r > 0.0 and self.near_point(p, point_r):
            return False
        # Break long runs before building their end shoes, including both A16 boarding exits.
        if any((p - hit).length < point_r for hit in self.projected):
            return False
        if self.dist_plate(p) < plate_r:
            return False
        if self.dist_part(p) < part_r:
            return False
        if self_r > 0.0 and self.dist_placed(p) < self_r:
            return False
        return True

    def accept_unit(self, acc, pieces, pad_plate=0.006, pad_part=0.012, pad_self=0.005):
        """Strict 4-way zero-interpenetration gate before committing any trim unit."""
        lo, hi, bvh, verts = _pieces_bvh_aabb(pieces)
        if bvh is None or not verts:
            return False
        # A broad fitting can cover an exit even when its centre and all vertices miss it.
        if any(bvh.ray_cast(start, direction, depth + .001)[0] is not None
               for start, direction, depth in self.side_rays):
            return False
        # Gate 1: finite coordinates
        for v in verts:
            if not (math.isfinite(v.x) and math.isfinite(v.y) and math.isfinite(v.z)):
                return False
        # Gate 2: solidly seated into a base structural hull mass (DRESS=0)
        if self.mass_bvh is None or not bvh.overlap(self.mass_bvh):
            return False
        # Gate 3: ZERO BVH overlap with ALL patchwork plates/rivets/trophy slabs/slits AND ALL non-hull parts
        if self.plate_bvh is not None and bvh.overlap(self.plate_bvh):
            return False
        if self.part_bvh is not None and bvh.overlap(self.part_bvh):
            return False
        # Gate 4: ZERO BVH overlap with any previously committed V2 trim unit
        for plo, phi, pbvh in self.placed_obs:
            if _aabb_overlap(lo, hi, plo, phi, pad=pad_self) and bvh.overlap(pbvh):
                return False
        # Vertex proximity checks against plates, parts, turret sweeps, and firing/exhaust corridors
        step = max(1, len(verts) // 96)
        for v in verts[::step]:
            if self.in_turret_or_exit(v, pad=0.015):
                return False
            if pad_plate > 0.0 and self.plate_bvh is not None:
                # Only require plate gap for vertices outside the hull mass (embedded base vertices sit inside hull skin)
                hit_m, n_m, _, d_m = self.mass_bvh.find_nearest(v)
                outward = (v - hit_m).dot(n_m) > -0.002 if hit_m is not None else True
                if outward and self.dist_plate(v) < pad_plate:
                    return False
            if pad_part > 0.0 and self.part_bvh is not None:
                if self.dist_part(v) < pad_part:
                    return False
        # Commit all sub-meshes to accumulator & register dynamic obstacle BVH
        for mat, vf in pieces:
            acc.add(mat, vf)
        self.placed_obs.append((lo, hi, bvh))
        return True

    def ray_mass_flat(self, origin, direction, half_u, half_v, max_step=0.014, prefer_u=None, dorsal=False):
        """Cast onto base structural mass_bvh and verify the entire local footprint lies cleanly on a flat plane."""
        if self.mass_bvh is None:
            return None
        d = Vector(direction).normalized()
        hit, nrm, _, _ = self.mass_bvh.ray_cast(Vector(origin), d, 6.0)
        if hit is None:
            return None
        n, u, v = _frame(nrm, prefer_u=prefer_u, dorsal=dorsal)
        # Verify 5 footprint corners hit mass_bvh at nearly identical plane depth and matching normal
        for su, sv in ((-1, -1), (1, -1), (1, 1), (-1, 1), (0, 0)):
            probe = hit + u * (su * half_u) + v * (sv * half_v) + n * 0.14
            hp, np_, _, _ = self.mass_bvh.ray_cast(probe, -n, 0.30)
            if hp is None:
                return None
            if abs((hp - hit).dot(n)) > max_step:
                return None
            if np_.dot(n) < 0.94:
                return None
        return hit, n, u, v


# --------------------------------------------------------------------------------------------- Family 1: Shaped Chine Rails
def _build_rail_run_pieces(pts, norms, cfg, bolts_counter):
    """Build crisp beveled heavy steel angle-iron rail + scorched-bronze crown + bolted chamfered end-shoes."""
    pieces = []
    hw = cfg.get('half_w', 0.032)
    h_base = cfg.get('h_base', 0.026)
    h_crown = cfg.get('h_crown', 0.012)
    sink = cfg.get('sink', 0.024)
    mat_base = cfg.get('mat_base', 'steel')
    mat_crown = cfg.get('mat_crown', 'brass_strap')
    mat_shoe = cfg.get('mat_shoe', 'iron_edge')
    bolt_pitch = cfg.get('bolt_pitch', 0.34)
    clip_pitch = cfg.get('clip_pitch', 0.80)
    clip_xs = cfg.get('clip_xs', None)

    # 1. Crisp 6-point chamfered heavy angle-iron base carrier
    def prof_base(_i, _f, p, _t, s, n):
        return [
            p - s * hw - n * sink,
            p + s * hw - n * sink,
            p + s * hw + n * (h_base * 0.56),
            p + s * (hw * 0.72) + n * h_base,
            p - s * (hw * 0.72) + n * h_base,
            p - s * hw + n * (h_base * 0.56),
        ]

    pieces.append((mat_base, _sweep_profile(pts, norms, prof_base, cap_taper=0.016)))

    # 2. Recessed-width scorched-bronze beveled wear fillet centered along the rail crown
    if h_crown > 1e-4 and mat_crown:
        cw = hw * 0.44
        c_top = h_base + h_crown

        def prof_crown(_i, _f, p, _t, s, n):
            return [
                p - s * cw + n * (h_base - 0.006),
                p + s * cw + n * (h_base - 0.006),
                p + s * (cw * 0.62) + n * c_top,
                p - s * (cw * 0.62) + n * c_top,
            ]

        pieces.append((mat_crown, _sweep_profile(pts, norms, prof_crown, cap_taper=0.012)))

    # Arc-length parameterization for chamfered end-shoes, saddle clips, and hex bolts
    arc = [0.0]
    for i in range(len(pts) - 1):
        arc.append(arc[-1] + (pts[i + 1] - pts[i]).length)
    total = arc[-1]

    def interp(s_val):
        s_val = max(0.0, min(total, s_val))
        for i in range(len(arc) - 1):
            if arc[i + 1] >= s_val - 1e-6:
                seg_l = max(arc[i + 1] - arc[i], 1e-6)
                f = (s_val - arc[i]) / seg_l
                p = pts[i].lerp(pts[i + 1], f)
                n = norms[i].lerp(norms[i + 1], f).normalized()
                t = (pts[i + 1] - pts[i]).normalized()
                return p, n, t
        t = (pts[-1] - pts[-2]).normalized()
        return pts[-1], norms[-1], t

    def add_clamp_shoe(s_pos, shoe_len, is_end=False):
        p, n, t = interp(s_pos)
        sd = n.cross(t)
        if sd.length < 1e-4:
            return
        sd.normalize()
        n_o = t.cross(sd).normalized()
        if n_o.dot(n) < 0.0:
            sd = -sd
            n_o = -n_o
        sh_w = hw * 2.0 + (0.014 if is_end else 0.012)
        sh_h = h_base + h_crown + (0.008 if is_end else 0.007)
        pieces.append((
            mat_shoe,
            _bevel_box(p, n_o, t, sd, shoe_len, sh_w, -sink, sh_h, bev_u=shoe_len * 0.24, bev_v=0.008, shoulder=0.60),
        ))
        # Twin domed hex bolts seated crisply on the shoe ears
        ear_off = hw * 0.72
        for sg in (-1.0, 1.0):
            bp = p + sd * (sg * ear_off) + n_o * (h_base + h_crown * 0.45)
            pieces.append(('iron_weld', _hex_bolt(bp, n_o, 0.011, 0.010, sink=0.014)))
            bolts_counter[0] += 1

    # 3. Chamfered 3D bolted end-shoes at both terminations (Sunward #2910 framing discipline)
    if total >= 0.14:
        add_clamp_shoe(0.036, 0.068, is_end=True)
        add_clamp_shoe(total - 0.036, 0.068, is_end=True)

    # 4. Intermediate saddle clamp clips (at exact kink X stations or rhythmic spacing)
    clip_s = []
    if clip_xs:
        for cx in clip_xs:
            # Find nearest segment crossing cx
            for i in range(len(pts) - 1):
                x0, x1 = pts[i].x, pts[i + 1].x
                if (x0 - cx) * (x1 - cx) <= 0.0 and abs(x1 - x0) > 1e-5:
                    f = (cx - x0) / (x1 - x0)
                    s_c = arc[i] + f * (arc[i + 1] - arc[i])
                    if 0.18 < s_c < total - 0.18:
                        clip_s.append(s_c)
                    break
    elif clip_pitch > 0.0 and total > clip_pitch * 1.1:
        n_clips = max(1, int(round(total / clip_pitch)) - 1)
        for k in range(1, n_clips + 1):
            s_c = total * k / (n_clips + 1)
            if 0.16 < s_c < total - 0.16:
                clip_s.append(s_c)

    for s_c in clip_s:
        add_clamp_shoe(s_c, 0.064, is_end=False)

    # 5. Crisp inline domed hex-bolt row along the bronze crown between shoes
    if bolt_pitch > 0.0 and total > 0.24:
        n_b = max(2, int(round((total - 0.18) / bolt_pitch)))
        for k in range(n_b + 1):
            s_b = 0.11 + (total - 0.22) * k / max(1, n_b)
            if any(abs(s_b - sc) < 0.085 for sc in clip_s):
                continue
            p, n, _ = interp(s_b)
            pieces.append(('iron_weld', _hex_bolt(p + n * (h_base + h_crown - 0.002), n, 0.0095, 0.009, sink=0.012)))
            bolts_counter[0] += 1

    return pieces


def _place_chine_rails(S, acc, rails_cfg, report):
    """Build continuous shaped angle-iron chine & gunwale framing rails, auto-split with chamfered end-caps."""
    placed_runs = 0
    bolts = [0]
    for cfg in rails_cfg:
        pts_in = cfg['points']
        norms_in = cfg['normals']
        if len(pts_in) < 2:
            continue
        # Resample densely along the mass bevel edge for tight obstacle splitting
        step = cfg.get('step', 0.045)
        raw_p, raw_n = [], []
        for i in range(len(pts_in) - 1):
            a, b = Vector(pts_in[i]), Vector(pts_in[i + 1])
            na, nb = Vector(norms_in[i]).normalized(), Vector(norms_in[i + 1]).normalized()
            seg_l = (b - a).length
            n_sub = max(1, int(math.ceil(seg_l / step)))
            for k in range(n_sub):
                f = k / n_sub
                raw_p.append(a.lerp(b, f))
                raw_n.append(na.lerp(nb, f).normalized())
        raw_p.append(Vector(pts_in[-1]))
        raw_n.append(Vector(norms_in[-1]).normalized())

        # Project every sample onto base structural mass_bvh and filter strictly clear across the full rail width
        hw = cfg.get('half_w', 0.032)
        h_tot = cfg.get('h_base', 0.026) + cfg.get('h_crown', 0.012)
        plate_r = cfg.get('clear_plate', 0.010)
        part_r = cfg.get('clear_part', 0.022)
        self_r = cfg.get('clear_self', 0.010)
        point_r = cfg.get('clear_point', CLEAR_POINTS_RAIL)
        snap_mass = cfg.get('snap_mass', True)

        # First snap all points to base mass_bvh
        snapped = []
        for p, n in zip(raw_p, raw_n):
            if snap_mass and S.mass_bvh is not None:
                hit, hn, _, _ = S.mass_bvh.ray_cast(p + n * 0.14, -n, 0.30)
                if hit is None:
                    nh, _, _, nd = S.mass_bvh.find_nearest(p)
                    if nh is None or nd > 0.06:
                        snapped.append(None)
                        continue
                    snapped.append((nh, n))
                else:
                    n_use = n if hn.dot(n) < 0.70 else (n * 0.75 + hn * 0.25).normalized()
                    snapped.append((hit, n_use))
            else:
                snapped.append((p, n))

        # Test full 3D cross-section clearance (left edge, center, right edge, outer crown) at each sample
        runs = []
        cur_p, cur_n = [], []
        for i, item in enumerate(snapped):
            if item is None:
                if len(cur_p) >= 2:
                    runs.append((cur_p, cur_n))
                cur_p, cur_n = [], []
                continue
            p_use, n_use = item
            # Local tangent & cross-section side vector
            p_prev = snapped[i - 1][0] if i > 0 and snapped[i - 1] is not None else None
            p_next = snapped[i + 1][0] if i + 1 < len(snapped) and snapped[i + 1] is not None else None
            if p_prev is not None and p_next is not None:
                tang = p_next - p_prev
            elif p_next is not None:
                tang = p_next - p_use
            elif p_prev is not None:
                tang = p_use - p_prev
            else:
                tang = Vector((1.0, 0.0, 0.0))
            tang = tang.normalized() if tang.length > 1e-4 else Vector((1.0, 0.0, 0.0))
            side = n_use.cross(tang)
            side = side.normalized() if side.length > 1e-4 else tang.orthogonal().normalized()
            ew = hw + 0.008  # covers clamp-shoe width cleanly
            probes = (
                p_use + n_use * 0.006,
                p_use + n_use * (h_tot + 0.006),
                p_use + side * ew + n_use * (h_tot * 0.5),
                p_use - side * ew + n_use * (h_tot * 0.5),
            )
            ok = all(
                S.sample_clear(pr, plate_r=plate_r, part_r=part_r, self_r=self_r, point_r=point_r)
                for pr in probes
            )
            if ok:
                if cur_p and (p_use - cur_p[-1]).length > step * 2.5:
                    if len(cur_p) >= 2:
                        runs.append((cur_p, cur_n))
                    cur_p, cur_n = [], []
                cur_p.append(p_use)
                cur_n.append(n_use)
            else:
                if len(cur_p) >= 2:
                    runs.append((cur_p, cur_n))
                cur_p, cur_n = [], []
        if len(cur_p) >= 2:
            runs.append((cur_p, cur_n))

        min_len = cfg.get('min_len', 0.24)
        pending = list(runs)
        while pending:
            rp, rn = pending.pop(0)
            span = sum((rp[k + 1] - rp[k]).length for k in range(len(rp) - 1))
            if len(rp) < 3 or span < min_len:
                continue
            b_cnt = [0]
            pieces = _build_rail_run_pieces(rp, rn, cfg, b_cnt)
            if S.accept_unit(acc, pieces, pad_plate=0.004, pad_part=0.010, pad_self=0.004):
                placed_runs += 1
                bolts[0] += b_cnt[0]
                continue
            # Try trimming 1..2 samples off ends first
            trimmed_ok = False
            for dl, dh in ((1, 0), (0, -1), (1, -1), (2, 0), (0, -2), (2, -2)):
                sub_p = rp[dl:len(rp) + dh]
                sub_n = rn[dl:len(rn) + dh]
                if len(sub_p) < 3:
                    continue
                sub_span = sum((sub_p[k + 1] - sub_p[k]).length for k in range(len(sub_p) - 1))
                if sub_span < min_len:
                    continue
                b_cnt = [0]
                pieces = _build_rail_run_pieces(sub_p, sub_n, cfg, b_cnt)
                if S.accept_unit(acc, pieces, pad_plate=0.004, pad_part=0.010, pad_self=0.004):
                    placed_runs += 1
                    bolts[0] += b_cnt[0]
                    trimmed_ok = True
                    break
            if not trimmed_ok and len(rp) >= 10:
                # Interior graze: bisect around the closest obstacle sample so clean halves still land with end-caps!
                worst_i = min(
                    range(2, len(rp) - 2),
                    key=lambda k: min(S.dist_plate(rp[k]), S.dist_part(rp[k])),
                )
                left_p, left_n = rp[:max(0, worst_i - 1)], rn[:max(0, worst_i - 1)]
                right_p, right_n = rp[min(len(rp), worst_i + 2):], rn[min(len(rn), worst_i + 2):]
                if len(left_p) >= 3:
                    pending.append((left_p, left_n))
                if len(right_p) >= 3:
                    pending.append((right_p, right_n))

    report['rails'] = placed_runs
    report['bolts'] = report.get('bolts', 0) + bolts[0]


def _place_prow_nose_caps(S, acc, caps_cfg, report):
    """Crisp beveled armored steel & scorched-bronze prow nose bumper cap across blunt bow tip."""
    placed = 0
    bolts = 0
    for cfg in caps_cfg:
        c = Vector(cfg['pos'])
        n, u, v = _frame(cfg['normal'], prefer_u=cfg.get('u', (0.0, 1.0, 0.0)))
        w = cfg.get('w', 0.36)
        h = cfg.get('h', 0.082)
        d = cfg.get('d', 0.044)
        sink = 0.028
        pieces = [
            ('steel', _bevel_box(c, n, u, v, w, h, -sink, d, bev_u=0.028, bev_v=0.014, shoulder=0.58)),
            ('brass_strap', _bevel_box(c, n, u, v, w * 0.72, h * 0.44, d - 0.008, d + 0.014, bev_u=0.018, bev_v=0.008, shoulder=0.55)),
        ]
        for su in (-0.34, 0.34):
            for sv in (-0.26, 0.26):
                bp = c + u * (su * w) + v * (sv * h) + n * (d - 0.002)
                pieces.append(('iron_weld', _hex_bolt(bp, n, 0.011, 0.010, sink=0.014)))
        if S.accept_unit(acc, pieces, pad_plate=0.006, pad_part=0.014, pad_self=0.003):
            placed += 1
            bolts += 4
    report['rails'] = report.get('rails', 0) + placed
    report['bolts'] = report.get('bolts', 0) + bolts


# --------------------------------------------------------------------------------------------- Family 2: Unobstructed Work Lamps
def _place_work_lamps(S, acc, lamp_spots, report):
    """Crisp beveled dark-iron armored brow hoods with 100% UNOBSTRUCTED recessed slit_b lenses (ZERO cage bars!)."""
    placed = 0
    bolts = 0
    lens_specs = []
    for sp in lamp_spots:
        w = sp.get('w', 0.165)
        h = sp.get('h', 0.092)
        d = sp.get('d', 0.056)
        flat = S.ray_mass_flat(sp['origin'], sp['dir'], w * 0.54, h * 0.54, max_step=0.014, dorsal=True)
        if flat is None:
            continue
        p, n, u, v = flat
        if S.near_point(p, CLEAR_POINTS_FIT):
            continue
        sink = 0.026
        frame_t = 0.018
        brow_ext = d + 0.026
        brow_t = 0.018
        flange_w = w + 0.044
        flange_h = h + 0.028

        pieces = []
        # 1. Chamfered heavy dark-iron base mounting plate sunk deeply into bare mass_bvh
        pieces.append(('iron', _bevel_box(p, n, u, v, flange_w, flange_h, -sink, 0.014, bev_u=0.010, bev_v=0.008, shoulder=0.58)))
        # 2. Four crisp hex mounting bolts on left/right base ears
        for su in (-1.0, 1.0):
            for sv in (-1.0, 1.0):
                bp = p + u * (su * (w * 0.5 + 0.010)) + v * (sv * (h * 0.36)) + n * 0.013
                pieces.append(('iron_weld', _hex_bolt(bp, n, 0.0085, 0.0085, sink=0.012)))
        # 3. Armored side cheek guards & lower sill framing the open-front pocket
        for su in (-1.0, 1.0):
            cp = p + u * (su * (w * 0.5 - frame_t * 0.45))
            pieces.append(('steel', _bevel_box(cp, n, u, v, frame_t, h, -sink * 0.6, d, bev_u=0.004, bev_v=0.006, shoulder=0.65)))
        sill_p = p - v * (h * 0.5 - frame_t * 0.45)
        pieces.append(('steel', _bevel_box(sill_p, n, u, v, w, frame_t, -sink * 0.6, d * 0.84, bev_u=0.006, bev_v=0.004, shoulder=0.65)))
        # 4. Cantilevered armored brow hood above the lens (open front, ZERO bars crossing the lens!)
        brow_p = p + v * (h * 0.5 + brow_t * 0.15)
        pieces.append(('steel', _bevel_box(brow_p, n, u, v, w + 0.016, brow_t, -sink * 0.5, brow_ext, bev_u=0.010, bev_v=0.005, shoulder=0.55)))
        # Oxidized bronze outer visor trim cap on top of brow hood
        visor_p = brow_p + v * (brow_t * 0.40)
        pieces.append(('brass_strap', _bevel_box(visor_p, n, u, v, w * 0.86, 0.009, 0.010, brow_ext + 0.005, bev_u=0.008, bev_v=0.003, shoulder=0.55)))
        # 5. Recessed shadowed dark interior backing cavity
        iw = max(0.04, w - frame_t * 2.0 + 0.004)
        ih = max(0.03, h - frame_t * 1.85)
        pieces.append(('dark', _bevel_box(p, n, u, v, iw, ih, 0.008, 0.022)))
        # 6. Crisp 100% UNOBSTRUCTED recessed dull-red/amber slit_b lens (strictly under brightness cap!)
        lw = max(0.035, iw - 0.014)
        lh = max(0.024, ih - 0.014)
        pieces.append(('slit_b', _bevel_box(p, n, u, v, lw, lh, 0.018, 0.032, bev_u=0.004, bev_v=0.004, shoulder=0.65)))

        if S.accept_unit(acc, pieces, pad_plate=0.012, pad_part=0.024, pad_self=0.012):
            placed += 1
            bolts += 4
            lens_specs.append((tuple(round(c, 4) for c in (p + n * 0.033)), tuple(round(c, 4) for c in n)))

    report['markers'] = placed
    report['bolts'] = report.get('bolts', 0) + bolts
    report['lamp_lenses'] = lens_specs


# --------------------------------------------------------------------------------------------- Family 3: Recessed Bulkhead Hatches
def _place_bulkhead_hatches(S, acc, hatch_spots, report):
    """Recessed armored bulkhead inspection hatches seated cleanly on verified open bare hull flats."""
    placed = 0
    bolts = 0
    for sp in hatch_spots:
        w = sp.get('w', 0.34)
        h = sp.get('h', 0.24)
        dorsal = abs(sp['dir'][2]) < 0.7
        flat = S.ray_mass_flat(sp['origin'], sp['dir'], w * 0.52, h * 0.52, max_step=0.014, dorsal=dorsal)
        if flat is None:
            continue
        p, n, u, v = flat
        if S.near_point(p, CLEAR_POINTS_FIT):
            continue
        sink = 0.026
        rim = 0.028
        rim_d = 0.024
        pieces = []
        # 1. Beveled heavy dark-iron outer coaming frame (4 crisp bars forming a real recessed perimeter)
        for sv in (-1.0, 1.0):
            cp = p + v * (sv * (h * 0.5 - rim * 0.5))
            pieces.append(('iron', _bevel_box(cp, n, u, v, w, rim, -sink, rim_d, bev_u=0.010, bev_v=0.006, shoulder=0.60)))
        inner_h = max(0.04, h - rim * 2.0 + 0.004)
        for su in (-1.0, 1.0):
            cp = p + u * (su * (w * 0.5 - rim * 0.5))
            pieces.append(('iron', _bevel_box(cp, n, u, v, rim, inner_h, -sink, rim_d, bev_u=0.006, bev_v=0.004, shoulder=0.60)))
        # 2. Recessed dark perimeter shadow recess inside the coaming
        iw = max(0.06, w - rim * 2.0 + 0.004)
        ih = max(0.05, h - rim * 2.0 + 0.004)
        pieces.append(('dark', _bevel_box(p, n, u, v, iw, ih, -sink * 0.6, 0.010)))
        # 3. Inset armored steel door leaf with crisp beveled face sitting inside the dark shadow groove
        dw = max(0.05, iw - 0.022)
        dh = max(0.04, ih - 0.022)
        pieces.append(('steel', _bevel_box(p, n, u, v, dw, dh, 0.006, 0.021, bev_u=0.009, bev_v=0.009, shoulder=0.58)))
        # 4. Central oxidized-bronze reinforcement lock-bar across the recessed door leaf
        pieces.append(('brass_strap', _bevel_box(p, n, u, v, dw * 0.86, 0.024, 0.017, 0.028, bev_u=0.006, bev_v=0.005, shoulder=0.55)))
        # 5. Twin heavy forged iron hinge barrels along the -u edge
        for sv in (-0.28, 0.28):
            hp = p - u * (dw * 0.5 + 0.004) + v * (sv * dh) + n * 0.021
            pieces.append(('iron_edge', _cyl(hp, v, u, n, 0.011, -0.020, 0.020, k=8)))
        # 6. Flush recessed dogging latch handle on the +u side
        lp = p + u * (dw * 0.34) + n * 0.020
        pieces.append(('iron_weld', _bevel_box(lp, n, u, v, 0.022, 0.052, -0.002, 0.013, bev_u=0.004, bev_v=0.006, shoulder=0.55)))
        # 7. Crisp domed hex bolts at all four coaming corners + mid-frame
        for su in (-1.0, 1.0):
            for sv in (-1.0, 1.0):
                bp = p + u * (su * (w * 0.5 - rim * 0.5)) + v * (sv * (h * 0.5 - rim * 0.5)) + n * (rim_d - 0.002)
                pieces.append(('iron_weld', _hex_bolt(bp, n, 0.009, 0.009, sink=0.012)))

        if S.accept_unit(acc, pieces, pad_plate=0.014, pad_part=0.026, pad_self=0.014):
            placed += 1
            bolts += 4

    report['hatches'] = placed
    report['bolts'] = report.get('bolts', 0) + bolts


# --------------------------------------------------------------------------------------------- Family 4: Flush Tow Shackles
def _place_tow_shackles(S, acc, shackle_spots, report):
    """Flush bolted forged D-ring tow shackles & recessed deck pad-eyes seated cleanly on bare hull flats."""
    placed = 0
    bolts = 0
    for sp in shackle_spots:
        sc = sp.get('scale', 1.0)
        kind = sp.get('kind', 'shackle')
        dorsal = abs(sp['dir'][2]) < 0.7
        pad_w = (0.175 if kind == 'shackle' else 0.160) * sc
        pad_h = (0.130 if kind == 'shackle' else 0.105) * sc
        flat = S.ray_mass_flat(sp['origin'], sp['dir'], pad_w * 0.55, pad_h * 0.55, max_step=0.014, dorsal=dorsal)
        if flat is None:
            continue
        p, n, u, v = flat
        if S.near_point(p, CLEAR_POINTS_FIT):
            continue
        if sp.get('flip_u'):
            u = -u
        sink = 0.026
        pad_d = 0.018 * sc
        pieces = []
        # 1. Chamfered heavy dark-iron mounting pad sunk solidly into bare hull mass
        pieces.append(('iron', _bevel_box(p, n, u, v, pad_w, pad_h, -sink, pad_d, bev_u=0.012 * sc, bev_v=0.010 * sc, shoulder=0.58)))
        # 2. Four corner hex bolts on the mounting pad
        for su in (-0.36, 0.36):
            for sv in (-0.34, 0.34):
                bp = p + u * (su * pad_w) + v * (sv * pad_h) + n * (pad_d - 0.002)
                pieces.append(('iron_weld', _hex_bolt(bp, n, 0.009 * sc, 0.009 * sc, sink=0.012)))
        if kind == 'shackle':
            # Twin chamfered steel clevis lugs
            lug_sep = 0.044 * sc
            lug_h = 0.048 * sc
            lug_u = -0.024 * sc
            for sg in (-1.0, 1.0):
                lp = p + u * lug_u + v * (sg * lug_sep)
                pieces.append(('steel', _bevel_box(lp, n, u, v, 0.044 * sc, 0.018 * sc, -sink * 0.5, lug_h, bev_u=0.008 * sc, bev_v=0.004 * sc, shoulder=0.55)))
            # Scorched-brass forged cross-pin bridging both clevis lugs
            pin_c = p + u * lug_u + n * (lug_h * 0.68)
            pieces.append(('brass_strap', _cyl(pin_c, v, u, n, 0.012 * sc, -(lug_sep + 0.020 * sc), lug_sep + 0.020 * sc, k=8)))
            # Forged octagonal D-ring loop resting cleanly flat against the anchor pad
            r_loop = 0.040 * sc
            r_bar = 0.012 * sc
            loop_pts = []
            for k in range(11):
                ang = -math.pi * 0.5 + math.pi * (k / 10.0)
                u_off = lug_u + 0.022 * sc + r_loop * 1.15 * math.cos(ang)
                v_off = r_loop * 0.92 * math.sin(ang)
                n_off = pad_d + r_bar * 0.95 + (lug_h * 0.68 - (pad_d + r_bar * 0.95)) * max(0.0, 1.0 - math.cos(ang))
                loop_pts.append(p + u * u_off + v * v_off + n * n_off)
            loop_pts.insert(0, pin_c - v * (lug_sep * 0.82))
            loop_pts.append(pin_c + v * (lug_sep * 0.82))
            pieces.append(('iron_edge', _tube_polyline(loop_pts, r_bar, seg=8)))
        else:
            # Flush recessed deck tie-down pad-eye / mooring cleat
            pieces.append(('steel', _bevel_box(p, n, u, v, 0.044 * sc, 0.036 * sc, -sink * 0.4, 0.038 * sc, bev_u=0.008 * sc, bev_v=0.006 * sc, shoulder=0.58)))
            horn = p + n * (0.038 * sc)
            pieces.append(('brass_strap', _bevel_box(horn, n, u, v, 0.130 * sc, 0.022 * sc, -0.006 * sc, 0.015 * sc, bev_u=0.016 * sc, bev_v=0.005 * sc, shoulder=0.52)))

        if S.accept_unit(acc, pieces, pad_plate=0.012, pad_part=0.024, pad_self=0.012):
            placed += 1
            bolts += 4

    report['shackles'] = placed
    report['bolts'] = report.get('bolts', 0) + bolts


# --------------------------------------------------------------------------------------------- Family 5: Flanged Bay Ribs & Deck Coamings
def _build_rib_run_pieces(pts, norms, cfg, bolts_counter):
    """Crisp flanged I-rib structural bay collar / stepped coaming strip with bolted anchor feet."""
    pieces = []
    hw = cfg.get('half_w', 0.042)
    h_flange = cfg.get('h_flange', 0.016)
    h_web = cfg.get('h_web', 0.032)
    sink = cfg.get('sink', 0.024)
    mat_flange = cfg.get('mat_flange', 'iron')
    mat_web = cfg.get('mat_web', 'brass_strap')
    mat_foot = cfg.get('mat_foot', 'steel')

    # 1. Wide beveled dark-iron mounting flange
    def prof_flange(_i, _f, p, _t, s, n):
        return [
            p - s * hw - n * sink,
            p + s * hw - n * sink,
            p + s * hw + n * (h_flange * 0.55),
            p + s * (hw * 0.80) + n * h_flange,
            p - s * (hw * 0.80) + n * h_flange,
            p - s * hw + n * (h_flange * 0.55),
        ]

    pieces.append((mat_flange, _sweep_profile(pts, norms, prof_flange, cap_taper=0.014)))

    # 2. Raised stepped scorched-bronze / forged-steel central structural web
    ww = hw * 0.44

    def prof_web(_i, _f, p, _t, s, n):
        return [
            p - s * ww + n * (h_flange - 0.006),
            p + s * ww + n * (h_flange - 0.006),
            p + s * (ww * 0.64) + n * h_web,
            p - s * (ww * 0.64) + n * h_web,
        ]

    pieces.append((mat_web, _sweep_profile(pts, norms, prof_web, cap_taper=0.012)))

    # Arc lengths for bolted anchor shoes & flange bolts
    arc = [0.0]
    for i in range(len(pts) - 1):
        arc.append(arc[-1] + (pts[i + 1] - pts[i]).length)
    total = arc[-1]

    def interp(s_val):
        s_val = max(0.0, min(total, s_val))
        for i in range(len(arc) - 1):
            if arc[i + 1] >= s_val - 1e-6:
                seg_l = max(arc[i + 1] - arc[i], 1e-6)
                f = (s_val - arc[i]) / seg_l
                p = pts[i].lerp(pts[i + 1], f)
                n = norms[i].lerp(norms[i + 1], f).normalized()
                t = (pts[i + 1] - pts[i]).normalized()
                return p, n, t
        t = (pts[-1] - pts[-2]).normalized()
        return pts[-1], norms[-1], t

    # 3. Chamfered bolted anchor feet at both ends of every bay rib
    if total >= 0.14:
        for s_end in (0.032, total - 0.032):
            p, n, t = interp(s_end)
            sd = n.cross(t)
            if sd.length < 1e-4:
                continue
            sd.normalize()
            n_o = t.cross(sd).normalized()
            if n_o.dot(n) < 0.0:
                sd = -sd
                n_o = -n_o
            pieces.append((
                mat_foot,
                _bevel_box(p, n_o, t, sd, 0.060, hw * 2.18, -sink, h_web + 0.006, bev_u=0.014, bev_v=0.008, shoulder=0.58),
            ))
            for sg in (-1.0, 1.0):
                bp = p + sd * (sg * hw * 0.78) + n_o * (h_flange + 0.001)
                pieces.append(('iron_weld', _hex_bolt(bp, n_o, 0.009, 0.009, sink=0.012)))
                bolts_counter[0] += 1

    # 4. Paired hex-bolt rows along both flange ears
    if total >= 0.22:
        n_rows = max(1, int(round((total - 0.16) / 0.16)))
        for k in range(n_rows):
            s_b = 0.09 + (total - 0.18) * ((k + 0.5) / n_rows)
            p, n, t = interp(s_b)
            sd = n.cross(t)
            if sd.length < 1e-4:
                continue
            sd.normalize()
            n_o = t.cross(sd).normalized()
            if n_o.dot(n) < 0.0:
                sd = -sd
                n_o = -n_o
            for sg in (-1.0, 1.0):
                bp = p + sd * (sg * hw * 0.74) + n_o * (h_flange - 0.002)
                pieces.append(('iron_weld', _hex_bolt(bp, n_o, 0.0085, 0.0085, sink=0.012)))
                bolts_counter[0] += 1

    return pieces


def _place_structural_ribs(S, acc, ribs_cfg, report):
    """Build crisp flanged structural hull-rib bay frames & stepped deck coaming strips on verified bare spans."""
    placed = 0
    bolts = [0]
    for cfg in ribs_cfg:
        a = Vector(cfg['start'])
        b = Vector(cfg['end'])
        ray_dir = Vector(cfg['dir']).normalized()
        out_hint = -ray_dir
        span_len = (b - a).length
        if span_len < 0.14:
            continue
        step = cfg.get('step', 0.036)
        n_sub = max(4, int(math.ceil(span_len / step)))
        hw = cfg.get('half_w', 0.042)
        plate_r = cfg.get('clear_plate', hw + 0.014)
        part_r = cfg.get('clear_part', hw + 0.026)
        self_r = cfg.get('clear_self', hw + 0.014)
        point_r = cfg.get('clear_point', CLEAR_POINTS_RAIL)
        min_len = cfg.get('min_len', 0.24)

        runs = []
        cur_p, cur_n = [], []
        for i in range(n_sub + 1):
            f = i / n_sub
            orig = a.lerp(b, f)
            hit, nrm, _, _ = S.mass_bvh.ray_cast(orig, ray_dir, 3.0)
            if hit is None or nrm.dot(out_hint) < 0.45:
                if len(cur_p) >= 3:
                    runs.append((cur_p, cur_n))
                cur_p, cur_n = [], []
                continue
            # Break cleanly across big surface depth steps or sharp corners so ribs NEVER bridge empty air!
            if cur_p:
                if (hit - cur_p[-1]).length > step * 2.2 or nrm.dot(cur_n[-1]) < 0.88:
                    if len(cur_p) >= 3:
                        runs.append((cur_p, cur_n))
                    cur_p, cur_n = [], []
            if S.sample_clear(hit, plate_r=plate_r, part_r=part_r, self_r=self_r, point_r=point_r):
                cur_p.append(hit)
                cur_n.append(nrm.normalized())
            else:
                if len(cur_p) >= 3:
                    runs.append((cur_p, cur_n))
                cur_p, cur_n = [], []
        if len(cur_p) >= 3:
            runs.append((cur_p, cur_n))

        for rp, rn in runs:
            # Back off slightly from obstacle boundaries and auto-trim if a corner grazes
            lo_i, hi_i = 0, len(rp)
            for _ in range(5):
                if hi_i - lo_i < 3:
                    break
                sub_p = rp[lo_i:hi_i]
                sub_n = rn[lo_i:hi_i]
                span = sum((sub_p[k + 1] - sub_p[k]).length for k in range(len(sub_p) - 1))
                if span < min_len:
                    break
                b_cnt = [0]
                pieces = _build_rib_run_pieces(sub_p, sub_n, cfg, b_cnt)
                if S.accept_unit(acc, pieces, pad_plate=0.006, pad_part=0.012, pad_self=0.006):
                    placed += 1
                    bolts[0] += b_cnt[0]
                    break
                lo_i += 1
                hi_i -= 1

    report['collars'] = placed
    report['bolts'] = report.get('bolts', 0) + bolts[0]


# --------------------------------------------------------------------------------------------- public entry point
def place(K, plan):
    """Build cohesive, zero-clash Ashfall Hullbreakers 3D structural trim on the finished ship."""
    import bpy

    for o in [o for o in list(K.coll.objects) if o.name.startswith('hull_fs_')]:
        bpy.data.objects.remove(o, do_unlink=True)

    S = _Scene(K)
    if S.mass_bvh is None:
        return

    # L1's narrower collar also opens a *new* search candidate below the original
    # A19 breach. Keep the old sample, subject to the same stage 7 clearance test.
    if K.code == 'corsair_A19' and not K.variant:
        bpy.context.scene['r209_breach_samples'] = {'hp_breach_0': _BREACH_SAMPLES[K.code][0]}

    acc = _Acc()
    report = dict(rails=0, collars=0, markers=0, hatches=0, shackles=0, bolts=0)

    # Strict priority order:
    # 1. Continuous shaped chine & gunwale framing rails + arrow-head prow bumper cap
    _place_chine_rails(S, acc, plan.get('rails', ()), report)
    _place_prow_nose_caps(S, acc, plan.get('prow_caps', ()), report)
    # 2. Crisp unobstructed recessed armored work-lamp hoods (slit_b under cap, ZERO cage bars!)
    _place_work_lamps(S, acc, plan.get('lamp_spots', ()), report)
    # 3. Recessed armored bulkhead inspection hatches on verified open bare hull flats
    _place_bulkhead_hatches(S, acc, plan.get('hatch_spots', ()), report)
    # 4. Flush bolted forged D-ring tow shackles & recessed deck pad-eyes on open flats
    _place_tow_shackles(S, acc, plan.get('shackles', ()), report)
    # 5. Flanged structural bay ribs & stepped deck coaming frames cleanly framing the open bays
    _place_structural_ribs(S, acc, plan.get('ribs', ()), report)

    for m, (V, F) in acc.b.items():
        if not F:
            continue
        _mat(m)
        ob = K._obj('hull_fs_' + m, V, F, m, grp='hull', smooth=False)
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

    if report.get('rails'):
        K.mark('fs_rails', 'rib', ['rib'])
    if report.get('collars'):
        K.mark('fs_collars', 'rib', ['rib'])
    if report.get('markers'):
        K.mark('fs_markers', 'lamp', ['housing', 'hood', 'lens'])
    if report.get('hatches'):
        K.mark('fs_hatches', 'hatch', ['rim', 'door', 'seam', 'hinge'])
    if report.get('shackles'):
        K.mark('fs_shackles', 'chain', ['link', 'lug'])

    K.fs_report = report
    summary = {k: v for k, v in report.items() if k != 'lamp_lenses'}
    print('[2916] FS-corsair V3', summary, flush=True)


# --------------------------------------------------------------------------------------------- V3 unobstructed running lamps
def _revolve_closed_ring(profile_zr, seg=12):
    """Watertight closed-manifold annular ring revolved around local +Z. profile_zr: [(z, r), ...] (r > 0)."""
    m = len(profile_zr)
    verts = []
    for z, rad in profile_zr:
        for i in range(seg):
            a = math.tau * i / seg
            verts.append((rad * math.cos(a), rad * math.sin(a), z))
    faces = []
    for j in range(m):
        jn = (j + 1) % m
        for i in range(seg):
            inext = (i + 1) % seg
            a, b = j * seg + i, j * seg + inext
            c, d = jn * seg + inext, jn * seg + i
            faces.append((a, b, c, d))
    return _orient_outward(verts, faces)


def _orient_outward(verts, faces):
    """Guarantee positive signed volume / outward-facing normals for any closed manifold mesh."""
    bm = bmesh.new()
    bvs = [bm.verts.new(v) for v in verts]
    bm.verts.ensure_lookup_table()
    for f in faces:
        try:
            bm.faces.new([bvs[idx] for idx in f])
        except ValueError:
            pass
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if bm.calc_volume(signed=True) < 0.0:
        bmesh.ops.reverse_faces(bm, faces=bm.faces)
    out_v = [tuple(v.co) for v in bm.verts]
    out_f = [tuple(v.index for v in f.verts) for f in bm.faces]
    bm.free()
    return out_v, out_f


def recessed_running_lamp(HP, r=0.08):
    """Unobstructed Hullbreakers running light (issue 2916 V3): replaces parts.py's misplaced front bar.

    Local frame matches kit.py _surface_part: +Z outward from hull, +X world up, +/-Y horizontal along flank.
    Frames the glowing red bulb cleanly inside a bolted recessed protective bezel collar with a curved armored
    top brow visor strictly arching over +X (never crossing in front of the lens).
    """
    p = HP.Part('lamp')
    seg = 12

    # 1. Beveled dark-iron annular protective bezel collar recessed cleanly AROUND the glowing lens (0 non-manifold)
    collar_prof = [
        (-0.036, r * 1.56),    # buried outer base sunk solidly into hull skin
        (r * 0.24, r * 1.56),  # flange shoulder
        (r * 0.52, r * 1.44),  # chamfered outer housing wall
        (r * 0.88, r * 1.38),  # protective bezel outer rim
        (r * 0.96, r * 1.26),  # front bevel lip around the bulb
        (r * 0.96, r * 1.18),  # flared inner opening (wide clear of r*0.95 lens!)
        (r * 0.52, r * 0.98),  # recessed inner socket bevel
        (-0.036, r * 0.98),    # buried inner base
    ]
    p.add('housing', 'mount', 'iron', _revolve_closed_ring(collar_prof, seg=seg))

    # 2. Recessed shadowed dark backing cup seated inside the collar behind the lens
    recess_rings = [
        [(r * 0.99 * math.cos(math.tau * i / seg), r * 0.99 * math.sin(math.tau * i / seg), -0.026) for i in range(seg)],
        [(r * 0.99 * math.cos(math.tau * i / seg), r * 0.99 * math.sin(math.tau * i / seg), r * 0.56) for i in range(seg)],
    ]
    p.add('recess', 'mount', 'dark', _orient_outward(*_loft(recess_rings)))

    # 3. Four forged hex mounting bolts around the beveled collar flange corners (+/-45, +/-135 deg)
    bv, bf = [], []
    for deg in (45.0, 135.0, 225.0, 315.0):
        ang = math.radians(deg)
        bc = Vector((r * 1.46 * math.cos(ang), r * 1.46 * math.sin(ang), r * 0.36))
        v_, f_ = _hex_bolt(bc, Vector((0.0, 0.0, 1.0)), r * 0.125, r * 0.14, sink=0.022)
        v_, f_ = _orient_outward(v_, f_)
        off = len(bv)
        bv.extend(v_)
        bf.extend(tuple(idx + off for idx in q) for q in f_)
    p.add('bolts', 'mount', 'steel', (bv, bf))

    # 4. Curved cantilevered dark-steel armored brow visor arching strictly OVER the top (+X) of the bezel
    #    Inner radius flares from 1.24*r to 1.36*r so EVERY outward lens ray clears it with generous margin!
    n_arc = 8
    arc_half = math.radians(64.0)
    visor_rings = []
    for k in range(n_arc + 1):
        ang = -arc_half + (2.0 * arc_half) * (k / n_arc)
        ca, sa = math.cos(ang), math.sin(ang)
        taper = 0.55 + 0.45 * max(0.0, math.cos(ang * 1.15))
        z_front_in = r * (0.96 + 0.30 * taper)
        z_front_out = r * (1.00 + 0.34 * taper)
        ring = [
            Vector((r * 1.24 * ca, r * 1.24 * sa, r * 0.56)),
            Vector((r * 1.45 * ca, r * 1.45 * sa, r * 0.56)),
            Vector((r * 1.48 * ca, r * 1.48 * sa, z_front_out)),
            Vector((r * 1.34 * ca, r * 1.34 * sa, z_front_in)),
        ]
        visor_rings.append(ring)
    p.add('hood', 'body', 'steel', _orient_outward(*_loft(visor_rings)))

    # 5. Recessed faceted glowing red glass lens seated cleanly inside the protective bezel (clear of all but its guard cage)
    lens_rings = [
        [(r * 0.95 * math.cos(math.tau * i / seg), r * 0.95 * math.sin(math.tau * i / seg), r * 0.54) for i in range(seg)],
        [(r * 0.95 * math.cos(math.tau * i / seg), r * 0.95 * math.sin(math.tau * i / seg), r * 0.66) for i in range(seg)],
        [(r * 0.62 * math.cos(math.tau * i / seg), r * 0.62 * math.sin(math.tau * i / seg), r * 0.80) for i in range(seg)],
        [(r * 0.28 * math.cos(math.tau * i / seg), r * 0.28 * math.sin(math.tau * i / seg), r * 0.87) for i in range(seg)],
    ]
    p.add('lens', 'body', 'light', _orient_outward(*_loft(lens_rings)))

    # 6. Issue 3954 (Ryan, Dec 14 2026): a thin dark-iron guard cage over the lens, two upright bars and one cross
    #    rib, so a close-up reads as a caged salvage beacon and not a smooth button in a bezel. The bars sit in
    #    front of the lens dome (top 0.87r) at 0.91r to 1.00r and their ends bury into the collar's front lip
    #    (0.96r, inner radius 1.18r to 1.26r), clear of the brow hood (inner radius 1.24r). They cover about a
    #    fifth of the lens, so the lamp still glows cleanly through at battle scale.
    cv, cf = [], []
    zn, ux, uy = Vector((0.0, 0.0, 1.0)), Vector((1.0, 0.0, 0.0)), Vector((0.0, 1.0, 0.0))
    for c, u, v, w, h, d0, d1 in ((Vector((0.0, r * 0.34, 0.0)), ux, uy, r * 2.32, r * 0.11, r * 0.91, r * 1.00),
                                  (Vector((0.0, -r * 0.34, 0.0)), ux, uy, r * 2.32, r * 0.11, r * 0.91, r * 1.00),
                                  (Vector((0.0, 0.0, 0.0)), uy, ux, r * 2.44, r * 0.10, r * 0.90, r * 0.98)):
        v_, f_ = _orient_outward(*_bevel_box(c, zn, u, v, w, h, d0, d1, bev_v=r * 0.022))
        off = len(cv)
        cv.extend(v_)
        cf.extend(tuple(idx + off for idx in q) for q in f_)
    p.add('cage', 'body', 'iron', (cv, cf))
    return p
