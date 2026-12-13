"""Neutral orbital-port 3D sculptural trim & architectural detail kit (issue 2916).

Elevates station_T2 (and station_outpost) to the 6-faction ship sculptural 3D
craftsmanship bar while staying 100% faction-neutral (civilian-industrial
orbital port alloys: brushed titanium-steel, slate structural alloy, dark
gunmetal conduit framing, crisp warm-white observation galleries, and soft
amber-neutral docking approach lamps; zero Sunward gold/brass, zero cathedral
motifs, zero faction heraldry or cyan bias).

Every emitted trim mesh is:
  - Watertight closed manifold (non_manifold == 0, zero_faces == 0).
  - Strictly positive signed volume (> 1e-9) on every closed island.
  - Zero BVH triangle overlap with any baseline station mesh (hull, mounts,
    pipes, airlocks, hatches, handrails, cranes, hangar door, cargo, radiators,
    lights, viewport) or with any other trim mesh, including across the full
    radiator swing cycle.
  - Strictly clear of all 90 marker lights and 5 battery strips (both proximity
    and outward cone ray visibility checks) and all 5 core damage apertures.
  - Strictly within the baseline station silhouette envelope so R247 uniform
    scale, 7-hex source footprint, and hardpoint/joint contracts stay exact.
"""
import math
from collections import deque

import bmesh
import bpy
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

TAU = math.tau

# Small positive spacing (kit units, ~0.004 m at world scale) so multi-tier
# trim assemblies sit visually bolted flush while guaranteeing 0 BVH overlaps.
CLEAR_SEAT = 0.006
CLEAR_SUB = 0.0025


# ---------------------------------------------------------------------------
# Pure watertight BMesh geometry builders
# ---------------------------------------------------------------------------
def _finalize_bm(bm):
    """Ensure closed manifold, outward normals, positive signed volume."""
    bm.verts.ensure_lookup_table()
    bm.edges.ensure_lookup_table()
    bm.faces.ensure_lookup_table()
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    vol = bm.calc_volume(signed=True)
    if vol < 0.0:
        for f in bm.faces:
            f.normal_flip()
        bm.normal_update()
        vol = bm.calc_volume(signed=True)
    return bm, vol


def _bm_stats(bm):
    nm = sum(1 for e in bm.edges if not e.is_manifold)
    zf = sum(1 for f in bm.faces if f.calc_area() < 1e-10)
    vol = bm.calc_volume(signed=True)
    return nm, zf, vol


def _bm_aabb(bm):
    xs = [v.co.x for v in bm.verts]
    ys = [v.co.y for v in bm.verts]
    zs = [v.co.z for v in bm.verts]
    return Vector((min(xs), min(ys), min(zs))), Vector((max(xs), max(ys), max(zs)))


def _bm_bvh(bm):
    bm.verts.index_update()
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()
    verts = [v.co.copy() for v in bm.verts]
    tris = []
    for f in bm.faces:
        vs = [v.index for v in f.verts]
        for i in range(1, len(vs) - 1):
            tris.append((vs[0], vs[i], vs[i + 1]))
    return BVHTree.FromPolygons(verts, tris, all_triangles=True)


def _loft_bm(rings, closed_loop=False):
    """Build a closed watertight BMesh loft through matching cross-section rings."""
    bm = bmesh.new()
    m = len(rings)
    n = len(rings[0])
    vrings = [[bm.verts.new(Vector(p)) for p in ring] for ring in rings]
    span = m if closed_loop else m - 1
    for i in range(span):
        ra = vrings[i]
        rb = vrings[(i + 1) % m]
        for j in range(n):
            jn = (j + 1) % n
            bm.faces.new((ra[j], ra[jn], rb[jn], rb[j]))
    if not closed_loop:
        bm.faces.new(list(reversed(vrings[0])))
        bm.faces.new(vrings[-1])
    bm, _ = _finalize_bm(bm)
    return bm


def _chamfer_box_bm(origin, u, v, n, u0, u1, v0, v1, z0, z1, bev_u=0.0, bev_v=0.0, bev_frac=0.66):
    """Watertight chamfered box in right-handed local frame (origin, u, v, n)."""
    p = Vector(origin)
    u = Vector(u).normalized()
    v = Vector(v).normalized()
    n = Vector(n).normalized()
    if u.cross(v).dot(n) < 0:
        v = -v
    bu = min(bev_u, (u1 - u0) * 0.36)
    bv = min(bev_v, (v1 - v0) * 0.36)

    def ring(ua, ub, va, vb, z):
        return [
            p + u * ua + v * va + n * z,
            p + u * ub + v * va + n * z,
            p + u * ub + v * vb + n * z,
            p + u * ua + v * vb + n * z,
        ]

    if bu > 1e-5 or bv > 1e-5:
        zm = z0 + (z1 - z0) * bev_frac
        rings = [
            ring(u0, u1, v0, v1, z0),
            ring(u0, u1, v0, v1, zm),
            ring(u0 + bu, u1 - bu, v0 + bv, v1 - bv, z1),
        ]
    else:
        rings = [ring(u0, u1, v0, v1, z0), ring(u0, u1, v0, v1, z1)]
    return _loft_bm(rings, closed_loop=False)


def _cyl_arc_bm(cx, cy, a0, a1, profile_rz, steps=12, closed_loop=False):
    """Sweep a 2D (r, z) polygon around vertical axis (cx, cy) from a0 to a1."""
    rings = []
    count = steps if closed_loop else steps + 1
    for i in range(count):
        a = a0 + (a1 - a0) * (i / steps)
        ca, sa = math.cos(a), math.sin(a)
        rings.append([(cx + r * ca, cy + r * sa, z) for r, z in profile_rz])
    return _loft_bm(rings, closed_loop=closed_loop)


def _gusset_bm(pts_2d, origin, u, v, n, half_t, bev=0.0):
    """Watertight extruded chamfered polygon in plane (u, v) centered along n."""
    p = Vector(origin)
    u = Vector(u).normalized()
    v = Vector(v).normalized()
    n = Vector(n).normalized()
    if u.cross(v).dot(n) < 0:
        n = -n
    cu = sum(x for x, _ in pts_2d) / len(pts_2d)
    cv = sum(y for _, y in pts_2d) / len(pts_2d)

    def ring(inset, z):
        out = []
        for x, y in pts_2d:
            dx, dy = x - cu, y - cv
            ln = math.hypot(dx, dy)
            if inset > 1e-6 and ln > inset * 2.2:
                s = (ln - inset) / ln
                xx, yy = cu + dx * s, cv + dy * s
            else:
                xx, yy = x, y
            out.append(p + u * xx + v * yy + n * z)
        return out

    if bev > 1e-5 and half_t > bev * 1.4:
        rings = [
            ring(bev, -half_t),
            ring(0.0, -half_t + bev),
            ring(0.0, half_t - bev),
            ring(bev, half_t),
        ]
    else:
        rings = [ring(0.0, -half_t), ring(0.0, half_t)]
    return _loft_bm(rings, closed_loop=False)


def _rod_bm(a, b, radius, seg=8):
    """Watertight capped cylindrical/octagonal strut from a to b."""
    va, vb = Vector(a), Vector(b)
    d = vb - va
    if d.length < 1e-5:
        return None
    axis = d.normalized()
    side = axis.cross(Vector((0, 0, 1)))
    if side.length < 0.1:
        side = axis.cross(Vector((0, 1, 0)))
    side.normalize()
    other = axis.cross(side).normalized()
    rings = []
    for end in (va, vb):
        rings.append([
            end + (side * math.cos(TAU * i / seg) + other * math.sin(TAU * i / seg)) * radius
            for i in range(seg)
        ])
    return _loft_bm(rings, closed_loop=False)


def _transform_bm(bm, mat):
    bmesh.ops.transform(bm, matrix=mat, verts=bm.verts)
    bm, _ = _finalize_bm(bm)
    return bm


def _angle_diff(a, b):
    return abs(math.atan2(math.sin(a - b), math.cos(a - b)))


# ---------------------------------------------------------------------------
# Exact BVH zero-clash + light-visibility + breach-clearance guard
# ---------------------------------------------------------------------------
def _extract_mesh_islands(ob, deps):
    """Return list of (center, radius, outward_dir) for each connected island."""
    ev = ob.evaluated_get(deps)
    me = ev.to_mesh()
    bm = bmesh.new()
    bm.from_mesh(me)
    bm.transform(ob.matrix_world)
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()
    seen = set()
    islands = []
    for v in bm.verts:
        if v.index in seen:
            continue
        q = deque([v])
        comp = []
        seen.add(v.index)
        while q:
            cur = q.popleft()
            comp.append(cur)
            for e in cur.link_edges:
                nb = e.other_vert(cur)
                if nb.index not in seen:
                    seen.add(nb.index)
                    q.append(nb)
        c = sum((u.co for u in comp), Vector((0, 0, 0))) / len(comp)
        rad = max((u.co - c).length for u in comp)
        # Outward radial direction in XY for ring/core markers, fallback to +Z.
        out_dir = Vector((c.x, c.y, 0.0))
        if out_dir.length > 0.2:
            out_dir.normalize()
            # Inner ring lights (around r ~ 14.3) point inward toward core!
            if 13.5 < math.hypot(c.x, c.y) < 15.0 and -1.2 < c.z < 2.2:
                out_dir = -out_dir
        else:
            out_dir = Vector((0, 0, 1))
        islands.append((c, rad, out_dir))
    bm.free()
    ev.to_mesh_clear()
    return islands


def _cone_dirs(n, half_angle_deg=35.0):
    """Return central normal + 8 cone rays around n."""
    n = n.normalized()
    t = n.cross(Vector((0, 0, 1)))
    if t.length < 0.1:
        t = n.cross(Vector((0, 1, 0)))
    t.normalize()
    b = n.cross(t).normalized()
    ang = math.radians(half_angle_deg)
    ca, sa = math.cos(ang), math.sin(ang)
    dirs = [n]
    for k in range(8):
        phi = TAU * k / 8
        dirs.append((n * ca + (t * math.cos(phi) + b * math.sin(phi)) * sa).normalized())
    return dirs


class _StationGuard:
    """Enforces 0 BVH overlap against baseline/motion/trim and 0 light occlusion."""

    def __init__(self, baseline_objs, move_obj, bounds_lo, bounds_hi, breach_rays=()):
        deps = bpy.context.evaluated_depsgraph_get()
        all_v, all_f = [], []
        move_v, move_f = [], []
        self.lights = []
        for ob in baseline_objs:
            ev = ob.evaluated_get(deps)
            me = ev.to_mesh()
            me.calc_loop_triangles()
            vv = [ob.matrix_world @ v.co for v in me.vertices]
            off = len(all_v)
            all_v.extend(vv)
            all_f.extend(tuple(off + i for i in t.vertices) for t in me.loop_triangles)
            if move_obj is not None and ob.parent == move_obj:
                inv = move_obj.matrix_world.inverted()
                lv = [inv @ v for v in vv]
                moff = len(move_v)
                move_v.extend(lv)
                move_f.extend(tuple(moff + i for i in t.vertices) for t in me.loop_triangles)
            if ob.get('zone') in ('blue', 'battery'):
                self.lights.extend(_extract_mesh_islands(ob, deps))
            ev.to_mesh_clear()

        self.base_bvh = BVHTree.FromPolygons(all_v, all_f, all_triangles=True)
        self.motion_bvhs = []
        if move_obj is not None and move_f:
            orig_rot = move_obj.rotation_euler.copy()
            for deg in (-3.2, 0.0, 3.2):
                move_obj.rotation_euler.y = math.radians(deg)
                bpy.context.view_layer.update()
                mw = move_obj.matrix_world.copy()
                wv = [mw @ v for v in move_v]
                self.motion_bvhs.append(BVHTree.FromPolygons(wv, move_f, all_triangles=True))
            move_obj.rotation_euler = orig_rot
            bpy.context.view_layer.update()

        self.lo = Vector(bounds_lo) + Vector((0.005, 0.005, 0.005))
        self.hi = Vector(bounds_hi) - Vector((0.005, 0.005, 0.005))
        self.breach_rays = list(breach_rays)
        self.openings = []
        self.light_rays = [(c, r, _cone_dirs(d, 35.0)) for c, r, d in self.lights]
        self.accepted_bvhs = []
        self.buckets = {}  # (module, zone) -> list of (pillar, bmesh)
        self.stats = {}    # pillar -> {'placed': int, 'skipped': int}

    def _aabb_hit(self, lo_a, hi_a, lo_b, hi_b):
        return (
            lo_a.x <= hi_b.x and hi_a.x >= lo_b.x
            and lo_a.y <= hi_b.y and hi_a.y >= lo_b.y
            and lo_a.z <= hi_b.z and hi_a.z >= lo_b.z
        )

    def _piece_ok(self, bm, local_bvhs, light_clear=0.18):
        if bm is None or len(bm.verts) < 4 or len(bm.faces) < 4:
            return None
        nm, zf, vol = _bm_stats(bm)
        if nm != 0 or zf != 0 or vol <= 1e-9:
            return None
        lo, hi = _bm_aabb(bm)
        # Keep every trim vertex strictly inside the baseline station envelope.
        if (
            lo.x < self.lo.x or hi.x > self.hi.x
            or lo.y < self.lo.y or hi.y > self.hi.y
            or lo.z < self.lo.z or hi.z > self.hi.z
        ):
            return None
        bvh = _bm_bvh(bm)
        # Zero overlap with ALL baseline station geometry.
        if self.base_bvh.overlap(bvh):
            return None
        # Zero overlap across swinging radiator poses.
        for mbvh in self.motion_bvhs:
            if mbvh.overlap(bvh):
                return None
        # Zero overlap with other pieces in the same assembly.
        for l_lo, l_hi, l_bvh in local_bvhs:
            if self._aabb_hit(lo, hi, l_lo, l_hi) and l_bvh.overlap(bvh):
                return None
        # Zero overlap with previously accepted trim pieces.
        for a_lo, a_hi, a_bvh in self.accepted_bvhs:
            if self._aabb_hit(lo, hi, a_lo, a_hi) and a_bvh.overlap(bvh):
                return None
        # Zero proximity clash or outward visibility blockage on any station light.
        for lc, lrad, ldirs in self.light_rays:
            # Fast AABB pre-filter for light proximity & ray reach (6.0 units).
            if (
                lo.x > lc.x + 6.5 or hi.x < lc.x - 6.5
                or lo.y > lc.y + 6.5 or hi.y < lc.y - 6.5
                or lo.z > lc.z + 6.5 or hi.z < lc.z - 6.5
            ):
                continue
            hit_near = bvh.find_nearest(lc, lrad + light_clear)
            if hit_near[0] is not None:
                return None
            for rdir in ldirs:
                orig = lc + rdir * (lrad + 0.01)
                if bvh.ray_cast(orig, rdir, 6.0)[0] is not None:
                    return None
        # Keep all core breach openings 100% unblocked.
        for origin, direction, dist in self.breach_rays:
            if bvh.ray_cast(origin, direction, dist)[0] is not None:
                return None
        for start, end, openings in self.openings:
            if self._aabb_hit(lo, hi, start, end) and any(
                    bvh.ray_cast(*ray)[0] is not None for ray in openings):
                return None
        return (lo, hi, bvh)

    def try_add(self, module, pillar, pieces, light_clear=0.18):
        """Atomically validate and commit an assembly of (zone, bm) closed parts."""
        rec = self.stats.setdefault(pillar, {'placed': 0, 'skipped': 0})
        checked = []
        ok = True
        if isinstance(pieces, _Gallery):
            # Reject existing obstructions, then reserve these same openings
            # against later cages, braces and other galleries.
            low, high = pieces.bounds
            obstacles = [self.base_bvh] + [tree for a, b, tree in self.accepted_bvhs
                                           if self._aabb_hit(low, high, a, b)]
            ok = not any(tree.ray_cast(*ray)[0] is not None
                         for tree in obstacles for ray in pieces.openings)
        for zone, bm in pieces:
            if not ok:
                break
            res = self._piece_ok(bm, checked, light_clear=light_clear)
            if res is None:
                ok = False
                break
            checked.append(res)
        if not ok:
            for _, bm in pieces:
                if bm is not None:
                    bm.free()
            rec['skipped'] += 1
            return False
        for (zone, bm), box_bvh in zip(pieces, checked):
            self.accepted_bvhs.append(box_bvh)
            self.buckets.setdefault((module, zone), []).append((pillar, bm))
        if isinstance(pieces, _Gallery):
            self.openings.append((*pieces.bounds, pieces.openings))
        rec['placed'] += 1
        return True

    def try_add_each(self, module, pillar, pieces, light_clear=0.18):
        """Validate and commit each (zone, bm) piece independently."""
        added = 0
        for zone, bm in pieces:
            if self.try_add(module, pillar, [(zone, bm)], light_clear=light_clear):
                added += 1
        return added

    def emit(self, root, materials):
        """Merge accepted trim buckets per (module, zone) into clean objects under root."""
        emitted = []
        for (module, zone), items in sorted(self.buckets.items()):
            merged = bmesh.new()
            pillars = sorted({p for p, _ in items})
            for _, bm in items:
                tm = bpy.data.meshes.new('_tmp_trim_merge')
                bm.to_mesh(tm)
                bm.free()
                merged.from_mesh(tm)
                bpy.data.meshes.remove(tm)
            merged.verts.ensure_lookup_table()
            merged.faces.ensure_lookup_table()
            me = bpy.data.meshes.new(f'T2_trim_{module}_{zone}')
            merged.to_mesh(me)
            merged.free()
            for poly in me.polygons:
                poly.use_smooth = False
            me.update()
            ob = bpy.data.objects.new(me.name, me)
            bpy.context.collection.objects.link(ob)
            ob.data.materials.append(materials[zone])
            ob.parent = root
            ob['module'] = module
            ob['inside'] = False
            ob['zone'] = zone
            ob['route'] = 'hand-built'
            ob['kit'] = 'hegemony_station'
            ob['trim_pillars'] = ','.join(pillars)
            ob['is_sculpt_trim'] = True
            emitted.append(ob)
        return emitted


# ---------------------------------------------------------------------------
# Architectural sub-assembly builders (reusable across T2 and outpost)
# ---------------------------------------------------------------------------
class _Gallery(list):
    """Atomic assembly with clear sightlines through both rows of its frame."""

    def __init__(self, parts, openings):
        super().__init__(parts)
        self.openings = openings
        points = [p + n * d for p, n, reach in openings for d in (0, reach)]
        self.bounds = tuple(Vector(tuple(fn(p[i] for p in points) for i in range(3))) for fn in (min, max))


def _make_recessed_gallery(center, u, v, n, width, height, depth=0.13, mullions=4, split_panes=False):
    """Build a true 3D recessed illuminated observation gallery bay.

    Never a flat pasted strip:
      - Deep chamfered gunmetal perimeter frame cheeks (4 separate bars around
        the recessed pocket so nothing blocks the pane).
      - Recessed dark shadow liner backing + inset warm-white lit pane set
        deep behind the frame lip.
      - Cantilevered brushed titanium-steel top brow canopy & beveled sill.
      - Dark vertical mullions and horizontal transoms ahead of the inset pane.
    """
    p = Vector(center)
    u = Vector(u).normalized()
    v = Vector(v).normalized()
    n = Vector(n).normalized()
    if u.cross(v).dot(n) < 0:
        v = -v

    hw = width * 0.5
    hh = height * 0.5
    fr_w = min(0.085, width * 0.11)
    fr_h = min(0.075, height * 0.14)
    pieces = []

    # 1. Recessed dark shadow liner at back of pocket (z: 0 .. 0.018).
    pieces.append(('trim_recess', _chamfer_box_bm(
        p, u, v, n,
        -hw + fr_w + CLEAR_SUB, hw - fr_w - CLEAR_SUB,
        -hh + fr_h + CLEAR_SUB, hh - fr_h - CLEAR_SUB,
        0.0, 0.018,
    )))

    # 2. Recessed illuminated gallery pane (z: 0.021 .. 0.044, well behind frame lip).
    inner_w = width - 2 * fr_w - 0.024
    mw = min(0.028, inner_w / max(1, (mullions + 1) * 4.2))
    pitch = inner_w / (mullions + 1)
    # Emergency bays retain one closed lens per marker in the GLB contract.
    for k in range(mullions + 1 if split_panes else 1):
        left = -inner_w / 2 + k * pitch
        right = left + pitch if split_panes else inner_w / 2
        pieces.append(('blue' if split_panes else 'gallery_lit', _chamfer_box_bm(
            p, u, v, n, left, right - CLEAR_SUB if split_panes else right,
            -hh + fr_h + 0.012, hh - fr_h - 0.012, 0.021, 0.044,
        )))

    # 3. Four chamfered gunmetal perimeter embrasure walls (z: 0 .. depth).
    # Top & bottom horizontal rails span full width; side jambs fit cleanly between.
    pieces.append(('gunmetal', _chamfer_box_bm(
        p, u, v, n, -hw, hw, hh - fr_h, hh, 0.0, depth,
        bev_u=0.016, bev_v=0.014,
    )))
    pieces.append(('gunmetal', _chamfer_box_bm(
        p, u, v, n, -hw, hw, -hh, -hh + fr_h, 0.0, depth,
        bev_u=0.016, bev_v=0.014,
    )))
    for side in (-1, 1):
        ua = -hw if side < 0 else hw - fr_w
        ub = -hw + fr_w if side < 0 else hw
        pieces.append(('gunmetal', _chamfer_box_bm(
            p, u, v, n, ua, ub, -hh + fr_h + CLEAR_SUB, hh - fr_h - CLEAR_SUB,
            0.0, depth * 0.94, bev_u=0.012, bev_v=0.010,
        )))

    # 4. Cantilevered brushed titanium-steel top brow canopy & beveled lower sill.
    brow_h = fr_h * 0.82
    pieces.append(('steel_trim', _chamfer_box_bm(
        p, u, v, n, -hw - 0.025, hw + 0.025, hh + CLEAR_SUB, hh + CLEAR_SUB + brow_h,
        0.008, depth + 0.055, bev_u=0.022, bev_v=0.016, bev_frac=0.58,
    )))
    pieces.append(('steel_trim', _chamfer_box_bm(
        p, u, v, n, -hw - 0.015, hw + 0.015, -hh - CLEAR_SUB - brow_h * 0.78, -hh - CLEAR_SUB,
        0.008, depth + 0.028, bev_u=0.018, bev_v=0.012, bev_frac=0.62,
    )))

    # Dark mullions stand proud of the glazing, beneath the steel brow.
    for k in range(1, mullions + 1):
        mu = -inner_w * 0.5 + inner_w * (k / (mullions + 1))
        pieces.append(('gunmetal', _chamfer_box_bm(
            p, u, v, n,
            mu - mw * 0.5, mu + mw * 0.5,
            -hh + fr_h + CLEAR_SUB, hh - fr_h - CLEAR_SUB,
            0.048, depth * 0.90, bev_u=mw * 0.24, bev_v=0.004,
        )))
    if mullions:
        # Slender horizontal transom segments fitted cleanly between the vertical mullions.
        ty = hh * 0.14
        th = min(0.015, height * 0.045)
        edges_u = [-inner_w * 0.5] + [-inner_w * 0.5 + inner_w * (k / (mullions + 1)) for k in range(1, mullions + 1)] + [inner_w * 0.5]
        for k in range(len(edges_u) - 1):
            ua = edges_u[k] + (mw * 0.5 + CLEAR_SUB if k > 0 else CLEAR_SUB)
            ub = edges_u[k + 1] - (mw * 0.5 + CLEAR_SUB if k < len(edges_u) - 2 else CLEAR_SUB)
            if ub > ua + 0.02:
                pieces.append(('gunmetal', _chamfer_box_bm(
                    p, u, v, n, ua, ub, ty - th, ty + th, 0.048, max(0.056, depth * 0.72),
                    bev_u=0.003, bev_v=0.003,
                )))
    openings = []
    for k in range(mullions + 1):
        x = -inner_w / 2 + (k + .5) * pitch - (CLEAR_SUB / 2 if split_panes else 0)
        for y in (-.45, .65):
            mid = p + n * .044 + u * x + v * (hh - fr_h - .012) * y
            for dx in ((-.04, 0, .04) if split_panes else (0,)):
                openings.append((mid + u * dx, n, 6.0 if split_panes else .20))
            if split_panes and y < 0:
                openings.extend((mid, direction, .20) for direction in _cone_dirs(n)[1:])
    return _Gallery(pieces, openings)


def _add_marker_bays(guard, drums, clusters, ring=None):
    """Seat emergency panes on the nearest free wall bays, as complete assemblies."""
    up = Vector((0, 0, 1))
    for cluster in clusters:
        count = cluster['count']
        inner = cluster.get('kind') == 'equipment'
        target = math.radians(cluster.get('angle', 155))
        if 'deck' in cluster:
            drum = drums[cluster['deck']]
            radius = drum['radius'] + .081
            z = drum['bottom'] + drum['height'] * .745
            # Every pressure drum has 80 facade panels. Center on alternate seams.
            angles = [TAU * i / 40 for i in range(40)]
            columns = 5 if ring else 3
            groups = [columns] * (count // columns)
            height = .42
        else:
            radius = ring['inner'] - .135 if inner else ring['outer'] + .061
            z = ring['bottom'] + 1.93
            angles = []
            for slot in range(ring['slots']):
                a0, span = _ring_sector(ring, slot)
                angles.extend(a0 + span * f for f in (.23, .5, .77))
            groups = [5] * 4 if inner else [count - 8, 4, 4]
            height = .49
        if sum(groups) != count:
            raise ValueError(f'Incomplete emergency bay grouping: {cluster}')
        angles.sort(key=lambda a: _angle_diff(a, target))
        for columns in groups:
            width = columns * .21 + .19
            for a in angles:
                radial = Vector((math.cos(a), math.sin(a), 0))
                n = -radial if inner else radial
                center = radial * radius + up * z
                parts = _make_recessed_gallery(center, up.cross(n), up, n, width, height,
                                               depth=.115, mullions=columns - 1, split_panes=True)
                if guard.try_add('emergency_lights', 'marker_bay', parts):
                    angles.remove(a)
                    break
            else:
                raise RuntimeError(f'No clear wall bay for {cluster}')

    # Keep other trim out of the viewing cone. The frame and its own mullions
    # are already checked for intersections by the atomic placement above.
    for _, pane in guard.buckets['emergency_lights', 'blue']:
        c = sum((v.co for v in pane.verts), Vector()) / len(pane.verts)
        r = max((v.co - c).length for v in pane.verts)
        n = Vector((c.x, c.y, 0)).normalized()
        if ring and ring['inner'] - 1 < c.xy.length < ring['inner']:
            n.negate()
        guard.light_rays.append((c, r, _cone_dirs(n)))


def _ring_sector(ring, slot):
    start = ring['service_angle'] + ring['seized_offset'] + ring['gap_degrees'] * .5
    step = (360 - ring['gap_degrees']) / ring['slots']
    return math.radians(start + slot * step) + .018, math.radians(step) - .036


def _make_louver_bank(center, u, v, n, width, height, depth=0.095, slats=6):
    """Build a 3D recessed thermal louver bank with dark well & angled steel slats."""
    p = Vector(center)
    u = Vector(u).normalized()
    v = Vector(v).normalized()
    n = Vector(n).normalized()
    if u.cross(v).dot(n) < 0:
        v = -v

    hw = width * 0.5
    hh = height * 0.5
    fr = min(0.065, min(width, height) * 0.14)
    pieces = []

    # Dark shadow well floor.
    pieces.append(('trim_recess', _chamfer_box_bm(
        p, u, v, n,
        -hw + fr + CLEAR_SUB, hw - fr - CLEAR_SUB,
        -hh + fr + CLEAR_SUB, hh - fr - CLEAR_SUB,
        0.0, 0.016,
    )))
    # Chamfered gunmetal outer perimeter bezel (4 separate sides).
    pieces.append(('gunmetal', _chamfer_box_bm(
        p, u, v, n, -hw, hw, hh - fr, hh, 0.0, depth, bev_u=0.014, bev_v=0.012,
    )))
    pieces.append(('gunmetal', _chamfer_box_bm(
        p, u, v, n, -hw, hw, -hh, -hh + fr, 0.0, depth, bev_u=0.014, bev_v=0.012,
    )))
    for side in (-1, 1):
        ua = -hw if side < 0 else hw - fr
        ub = -hw + fr if side < 0 else hw
        pieces.append(('gunmetal', _chamfer_box_bm(
            p, u, v, n, ua, ub, -hh + fr + CLEAR_SUB, hh - fr - CLEAR_SUB,
            0.0, depth, bev_u=0.012, bev_v=0.010,
        )))
    # Brushed steel end accent rails along outer bezel shoulders.
    for side in (-1, 1):
        va = hh + CLEAR_SUB if side > 0 else -hh - CLEAR_SUB - fr * 0.45
        vb = hh + CLEAR_SUB + fr * 0.45 if side > 0 else -hh - CLEAR_SUB
        pieces.append(('steel_trim', _chamfer_box_bm(
            p, u, v, n, -hw, hw, va, vb, 0.008, depth * 0.78, bev_u=0.014, bev_v=0.008,
        )))
    # Angled beveled louver slats suspended cleanly inside the well.
    inner_u = width - 2 * fr - 0.024
    inner_v = height - 2 * fr - 0.024
    pitch = inner_u / max(1, slats)
    slat_t = min(0.022, pitch * 0.28)
    for k in range(slats):
        su = -inner_u * 0.5 + (k + 0.5) * pitch
        # Tilted blade profile in (u, n) extruded along v.
        tilt = pitch * 0.24
        z_lo = 0.022
        z_hi = depth * 0.88
        pts = [
            (su - tilt - slat_t * 0.5, z_lo),
            (su - tilt + slat_t * 0.5, z_lo),
            (su + tilt + slat_t * 0.5, z_hi),
            (su + tilt - slat_t * 0.5, z_hi),
        ]
        pieces.append(('steel_trim', _gusset_bm(
            pts, p, u, n, v, inner_v * 0.5 - CLEAR_SUB, bev=0.003,
        )))
    return pieces


def _make_conduit_trench(center, u, v, n, length, width, depth=0.09, clamps=3):
    """Build a recessed twin-rail conduit trench with paired pipes & bolted saddles."""
    p = Vector(center)
    u = Vector(u).normalized()
    v = Vector(v).normalized()
    n = Vector(n).normalized()
    if u.cross(v).dot(n) < 0:
        v = -v

    hl = length * 0.5
    hw = width * 0.5
    wall = min(0.055, width * 0.18)
    pieces = []

    # Dark shadow trough floor.
    pieces.append(('trim_recess', _chamfer_box_bm(
        p, u, v, n, -hl + 0.02, hl - 0.02, -hw + wall + CLEAR_SUB, hw - wall - CLEAR_SUB,
        0.0, 0.015,
    )))
    # Twin gunmetal coaming side walls.
    for side in (-1, 1):
        va = hw - wall if side > 0 else -hw
        vb = hw if side > 0 else -hw + wall
        pieces.append(('gunmetal', _chamfer_box_bm(
            p, u, v, n, -hl, hl, va, vb, 0.0, depth, bev_u=0.014, bev_v=0.010,
        )))
    # Twin brushed steel conduits running inside the trough.
    pipe_r = min(0.024, (width - 2 * wall) * 0.18)
    pipe_y = (width - 2 * wall) * 0.24
    pipe_z = 0.020 + pipe_r
    for side in (-1, 1):
        a = p - u * (hl - 0.04) + v * (side * pipe_y) + n * pipe_z
        b = p + u * (hl - 0.04) + v * (side * pipe_y) + n * pipe_z
        rod = _rod_bm(a, b, pipe_r, seg=8)
        if rod is not None:
            pieces.append(('steel_trim', rod))
    # Bolted transverse clamp saddles bridging across the pipes (clear above pipes).
    cz0 = pipe_z + pipe_r + CLEAR_SUB
    cz1 = depth + 0.022
    for k in range(clamps):
        cu = -hl * 0.72 + (1.44 * hl * k / max(1, clamps - 1)) if clamps > 1 else 0.0
        pieces.append(('steel_rib', _chamfer_box_bm(
            p, u, v, n, cu - 0.045, cu + 0.045, -hw + wall + CLEAR_SUB, hw - wall - CLEAR_SUB,
            cz0, cz1, bev_u=0.012, bev_v=0.010,
        )))
    return pieces


# ---------------------------------------------------------------------------
# Pillar builders for station_T2
# ---------------------------------------------------------------------------
def _core_breach_hit(deck_idx, angle, z_val, D):
    """True when (deck_idx, angle, z_val) is near an authored core breach or viewport."""
    hole = D.BREACHES.get(deck_idx, (-70, 4.8) if deck_idx == 8 else None)
    r = D.DRUMS[deck_idx]['radius']
    if hole is not None:
        if _angle_diff(angle, math.radians(hole[0])) * r < hole[1] * 0.78 + 0.55:
            if deck_idx != 8 or z_val > D.DRUMS[8]['bottom'] + D.DRUMS[8]['height'] * 0.18:
                return True
    if deck_idx == D.VIEWPORT['deck']:
        vp = D.VIEWPORT
        if _angle_diff(angle, math.radians(vp['angle'])) < math.radians(vp['degrees'] * 0.5 + 10.0):
            return True
    return False


def _add_core_observation_gallery(guard, D):
    """Pillar 1: Architectural cantilevered hood, sill, pilasters & curved mullions on T2 viewport."""
    drum = D.DRUMS[D.VIEWPORT['deck']]
    r = drum['radius']
    z = drum['bottom']
    h = drum['height']
    a0 = math.radians(D.VIEWPORT['angle'] - D.VIEWPORT['degrees'] * 0.5)
    a1 = math.radians(D.VIEWPORT['angle'] + D.VIEWPORT['degrees'] * 0.5)
    lo = z + h / 3.0
    hi = z + h * 5.0 / 6.0

    # 1. Cantilevered upper brow canopy above existing top edge band (hi + 0.18).
    brow_gun_prof = [
        (r + 0.095, hi + 0.195),
        (r + 0.35, hi + 0.215),
        (r + 0.33, hi + 0.285),
        (r + 0.095, hi + 0.285),
    ]
    brow_steel_prof = [
        (r + 0.105, hi + 0.290),
        (r + 0.375, hi + 0.290),
        (r + 0.34, hi + 0.355),
        (r + 0.105, hi + 0.355),
    ]
    guard.try_add('observation_window', 'core_observation_gallery', [
        ('gunmetal', _cyl_arc_bm(0, 0, a0 - 0.048, a1 + 0.048, brow_gun_prof, steps=22)),
        ('steel_trim', _cyl_arc_bm(0, 0, a0 - 0.052, a1 + 0.052, brow_steel_prof, steps=22)),
    ])

    # 2. Stepped lower sill apron below existing bottom edge band (lo - 0.18).
    sill_gun_prof = [
        (r + 0.095, lo - 0.285),
        (r + 0.30, lo - 0.285),
        (r + 0.33, lo - 0.195),
        (r + 0.095, lo - 0.195),
    ]
    sill_steel_prof = [
        (r + 0.105, lo - 0.345),
        (r + 0.28, lo - 0.345),
        (r + 0.315, lo - 0.290),
        (r + 0.105, lo - 0.290),
    ]
    guard.try_add('observation_window', 'core_observation_gallery', [
        ('gunmetal', _cyl_arc_bm(0, 0, a0 - 0.048, a1 + 0.048, sill_gun_prof, steps=22)),
        ('steel_trim', _cyl_arc_bm(0, 0, a0 - 0.052, a1 + 0.052, sill_steel_prof, steps=22)),
    ])

    # 3. Nine sculpted 3D vertical mullions proud of the unbroken T2_viewport pane (r+0.03).
    # Pane is at r+0.03; mullions sit at r+0.048..r+0.155, vertically lo+0.015..hi-0.015.
    n_mull = 9
    for k in range(1, n_mull + 1):
        a = a0 + (a1 - a0) * (k / (n_mull + 1))
        nrm = Vector((math.cos(a), math.sin(a), 0.0))
        tan = Vector((-math.sin(a), math.cos(a), 0.0))
        up = Vector((0.0, 0.0, 1.0))
        p_mid = nrm * (r + 0.052) + Vector((0, 0, (lo + hi) * 0.5))
        mh = (hi - lo) - 0.055
        # Deep gunmetal mullion web + gleaming thin brushed steel outer spine.
        w_m = 0.036 if k % 3 == 0 else 0.022
        d_m = 0.088 if k % 3 == 0 else 0.064
        guard.try_add('observation_window', 'core_observation_gallery', [
            ('gunmetal', _chamfer_box_bm(
                p_mid, tan, up, nrm, -w_m, w_m, -mh * 0.5, mh * 0.5,
                0.0, d_m, bev_u=w_m * 0.22, bev_v=0.005,
            )),
            ('steel_trim', _chamfer_box_bm(
                p_mid, tan, up, nrm, -w_m * 0.52, w_m * 0.52, -mh * 0.48, mh * 0.48,
                d_m + CLEAR_SUB, d_m + 0.032, bev_u=w_m * 0.18, bev_v=0.005,
            )),
        ])

    # 4. Slender horizontal transom bars spanning cleanly between vertical mullions.
    transom_z = lo + (hi - lo) * 0.68
    for k in range(n_mull + 1):
        aa = a0 + (a1 - a0) * (k / (n_mull + 1)) + 0.012
        bb = a0 + (a1 - a0) * ((k + 1) / (n_mull + 1)) - 0.012
        if bb <= aa + 0.01:
            continue
        t_prof = [
            (r + 0.055, transom_z - 0.018),
            (r + 0.108, transom_z - 0.013),
            (r + 0.108, transom_z + 0.013),
            (r + 0.055, transom_z + 0.018),
        ]
        guard.try_add('observation_window', 'core_observation_gallery', [
            ('steel_trim', _cyl_arc_bm(0, 0, aa, bb, t_prof, steps=4)),
        ])

    # 5. Flanking armored pilaster cheeks outside the viewport side rods (a0-0.025, a1+0.025).
    for side, edge_a in ((-1, a0 - 0.075), (1, a1 + 0.075)):
        nrm = Vector((math.cos(edge_a), math.sin(edge_a), 0.0))
        tan = Vector((-math.sin(edge_a), math.cos(edge_a), 0.0))
        up = Vector((0.0, 0.0, 1.0))
        p_chk = nrm * (r + 0.095) + Vector((0, 0, (lo + hi) * 0.5))
        ch = (hi - lo) + 0.30
        guard.try_add('observation_window', 'core_observation_gallery', [
            ('gunmetal', _chamfer_box_bm(
                p_chk, tan, up, nrm, -0.14, 0.14, -ch * 0.5, ch * 0.5,
                0.0, 0.16, bev_u=0.025, bev_v=0.025,
            )),
            ('steel_trim', _chamfer_box_bm(
                p_chk, tan, up, nrm, -0.075, 0.075, -ch * 0.45, ch * 0.45,
                0.16 + CLEAR_SUB, 0.215, bev_u=0.022, bev_v=0.022,
            )),
        ])


def _add_core_hub_trim(guard, D):
    """Pillar 2: Core drum shoulder armor coamings, inter-drum gussets, galleries & parapet."""
    # A. Inter-drum stepped shoulder armor coamings & radial load-bearing gusset knees.
    for i in range(len(D.DRUMS) - 1):
        d_lo = D.DRUMS[i]
        d_hi = D.DRUMS[i + 1]
        r_lo, r_hi = d_lo['radius'], d_hi['radius']
        z_top_lo = d_lo['bottom'] + d_lo['height']
        z_bot_hi = d_hi['bottom']
        mod = f'core_{i + 1:02d}'

        # Wide upward-facing shoulder ledge when lower drum is wider than upper drum.
        if r_lo - r_hi >= 0.35:
            z_ledge = z_top_lo + 0.082  # clear above lower drum top rim band (z_top_lo + 0.07)
            r_in = r_hi + 0.185
            r_out = r_lo + 0.105
            # 16 segmented chamfered shoulder coaming arcs around 360 deg.
            n_seg = 16
            for s in range(n_seg):
                a0 = TAU * s / n_seg + 0.042
                a1 = TAU * (s + 1) / n_seg - 0.042
                amid = 0.5 * (a0 + a1)
                if _core_breach_hit(i, amid, z_top_lo, D) or _core_breach_hit(i + 1, amid, z_bot_hi, D):
                    continue
                # Multi-tier chamfered shoulder curb (gunmetal base + bright steel crown rail).
                gun_prof = [
                    (r_out - 0.22, z_ledge),
                    (r_out, z_ledge),
                    (r_out - 0.02, z_ledge + 0.11),
                    (r_out - 0.20, z_ledge + 0.11),
                ]
                steel_prof = [
                    (r_out - 0.18, z_ledge + 0.114),
                    (r_out - 0.03, z_ledge + 0.114),
                    (r_out - 0.055, z_ledge + 0.168),
                    (r_out - 0.155, z_ledge + 0.168),
                ]
                guard.try_add(mod, 'core_shoulder_coaming', [
                    ('gunmetal', _cyl_arc_bm(0, 0, a0, a1, gun_prof, steps=5)),
                    ('steel_trim', _cyl_arc_bm(0, 0, a0 + 0.008, a1 - 0.008, steel_prof, steps=5)),
                ])
            # 16 radial chamfered gusset knees tying upper drum wall onto shoulder ledge.
            for s in range(n_seg):
                a = TAU * s / n_seg
                if _core_breach_hit(i, a, z_top_lo, D) or _core_breach_hit(i + 1, a, z_bot_hi + 0.4, D):
                    continue
                nrm = Vector((math.cos(a), math.sin(a), 0.0))
                tan = Vector((-math.sin(a), math.cos(a), 0.0))
                up = Vector((0.0, 0.0, 1.0))
                span_r = (r_out - 0.04) - r_in
                span_z = min(0.56, d_hi['height'] * 0.36)
                if span_r < 0.16:
                    continue
                orig = nrm * r_in + Vector((0, 0, z_ledge + 0.005))
                # Gusset web + strictly non-overlapping diagonal steel flange cap offset along +outward normal.
                pts_web = [(0.0, 0.0), (span_r, 0.0), (span_r, 0.085), (0.095, span_z), (0.0, span_z)]
                dx_h, dz_h = span_r - 0.095, 0.085 - span_z
                ln_h = math.hypot(dx_h, dz_h)
                nx_h, nz_h = -dz_h / ln_h, dx_h / ln_h  # outward unit normal of hypotenuse
                g_off = 0.012
                g_thk = 0.048
                pts_cap = [
                    (0.095 + nx_h * g_off, span_z + nz_h * g_off),
                    (span_r + nx_h * g_off, 0.085 + nz_h * g_off),
                    (span_r + nx_h * (g_off + g_thk), 0.085 + nz_h * (g_off + g_thk)),
                    (0.095 + nx_h * (g_off + g_thk), span_z + nz_h * (g_off + g_thk)),
                ]
                guard.try_add(mod, 'core_shoulder_gusset', [
                    ('gunmetal', _gusset_bm(pts_web, orig, nrm, up, tan, 0.055, bev=0.010)),
                    ('steel_trim', _gusset_bm(pts_cap, orig, nrm, up, tan, 0.036, bev=0.006)),
                ])

        # Downward-facing overhang corbel brackets when upper drum overhangs lower drum.
        elif r_hi - r_lo >= 0.35:
            z_under = z_bot_hi - 0.082
            r_in = r_lo + 0.165
            r_out = r_hi + 0.06
            n_seg = 16
            for s in range(n_seg):
                a = TAU * (s + 0.5) / n_seg
                if _core_breach_hit(i, a, z_top_lo - 0.3, D) or _core_breach_hit(i + 1, a, z_bot_hi, D):
                    continue
                nrm = Vector((math.cos(a), math.sin(a), 0.0))
                tan = Vector((-math.sin(a), math.cos(a), 0.0))
                up = Vector((0.0, 0.0, 1.0))
                span_r = r_out - r_in
                span_z = min(0.52, d_lo['height'] * 0.34)
                if span_r < 0.16:
                    continue
                orig = nrm * r_in + Vector((0, 0, z_under - 0.005))
                pts_web = [(0.0, 0.0), (0.0, -span_z), (0.09, -span_z), (span_r, -0.09), (span_r, 0.0)]
                guard.try_add(mod, 'core_shoulder_gusset', [
                    ('gunmetal', _gusset_bm(pts_web, orig, nrm, up, tan, 0.052, bev=0.010)),
                ])

    # B. Core drum recessed illuminated observation galleries & vertical armor buttresses.
    # Clean angular bays strictly between the 6 airlocks (0,60,120,180,240,300) and
    # 8 twin pipe risers (22.5,67.5,112.5,157.5,202.5,247.5,292.5,337.5).
    clean_gallery_degs = (42.0, 90.0, 138.0, 222.0, 270.0, 318.0)
    clean_trench_degs = (12.0, 78.0, 102.0, 168.0, 192.0, 258.0, 282.0, 348.0)
    for i, drum in enumerate(D.DRUMS):
        r = drum['radius']
        z = drum['bottom']
        h = drum['height']
        mod = f'core_{i + 1:02d}'
        if h < 1.55:
            continue
        for deg in clean_gallery_degs:
            a = math.radians(deg)
            z_mid = z + h * 0.45
            if _core_breach_hit(i, a, z_mid, D):
                continue
            nrm = Vector((math.cos(a), math.sin(a), 0.0))
            tan = Vector((-math.sin(a), math.cos(a), 0.0))
            up = Vector((0.0, 0.0, 1.0))
            p_surf = nrm * (r + 0.098) + Vector((0, 0, z_mid))
            # Sleek architectural horizontal observation gallery strip (not a tall bright square!).
            gw = min(1.52, r * 0.26)
            gh = min(0.50, h * 0.26)
            guard.try_add(mod, 'core_drum_gallery', _make_recessed_gallery(
                p_surf, tan, up, nrm, gw, gh, depth=0.145, mullions=5,
            ))
        if h >= 1.80:
            for deg in clean_trench_degs:
                a = math.radians(deg)
                z_mid = z + h * 0.50
                if _core_breach_hit(i, a, z_mid, D):
                    continue
                nrm = Vector((math.cos(a), math.sin(a), 0.0))
                tan = Vector((-math.sin(a), math.cos(a), 0.0))
                up = Vector((0.0, 0.0, 1.0))
                p_surf = nrm * (r + 0.098) + Vector((0, 0, z_mid))
                bh = h - 0.48
                guard.try_add(mod, 'core_buttress_trench', _make_conduit_trench(
                    p_surf, up, tan, nrm, bh, 0.34, depth=0.095, clamps=3,
                ))

    # C. Core upper crown parapet coaming along intact top rim of drum 8 (core_09).
    top_d = D.DRUMS[8]
    r_top = top_d['radius']
    z_top = top_d['bottom'] + top_d['height'] + 0.088  # clear above top rim band (top + 0.07)
    n_arc = 14
    for s in range(n_arc):
        a0 = TAU * s / n_arc + 0.038
        a1 = TAU * (s + 1) / n_arc - 0.038
        amid = 0.5 * (a0 + a1)
        if _core_breach_hit(8, amid, z_top, D):
            continue
        p_gun = [
            (r_top - 0.22, z_top),
            (r_top + 0.12, z_top),
            (r_top + 0.09, z_top + 0.26),
            (r_top - 0.18, z_top + 0.26),
        ]
        p_stl = [
            (r_top - 0.16, z_top + 0.264),
            (r_top + 0.08, z_top + 0.264),
            (r_top + 0.04, z_top + 0.355),
            (r_top - 0.12, z_top + 0.355),
        ]
        guard.try_add('core_09', 'core_crown_parapet', [
            ('gunmetal', _cyl_arc_bm(0, 0, a0, a1, p_gun, steps=5)),
            ('steel_trim', _cyl_arc_bm(0, 0, a0 + 0.008, a1 - 0.008, p_stl, steps=5)),
        ])


def _add_primary_ring_trim(guard, D):
    """Pillar 3: Primary ring raised flanged C-ribs, chamfered rim belts, galleries & deck louvers."""
    r = D.RING
    r_in, r_out = r['inner'], r['outer']
    z_bot = r['bottom']
    z_top = z_bot + r['height']

    for i in range(r['slots']):
        mod = f'habitat_{i // 2 + 1}_slot_{i:02d}'
        a0, span_a = _ring_sector(r, i)
        a1 = a0 + span_a

        # A. Four raised flanged structural C-ribs per sector (outer, inner, underside keel).
        rib_fracs = (0.11, 0.35, 0.65, 0.89)
        for rf in rib_fracs:
            a = a0 + span_a * rf
            nrm = Vector((math.cos(a), math.sin(a), 0.0))
            tan = Vector((-math.sin(a), math.cos(a), 0.0))
            up = Vector((0.0, 0.0, 1.0))

            # Outer vertical 3-tier flanged C-rib (clear of r_out+0.055 plates & +/-0.9..+1.9 bands).
            p_out = nrm * (r_out + 0.072) + Vector((0, 0, (z_bot + z_top) * 0.5))
            rh = r['height'] - 0.06
            guard.try_add(mod, 'ring_flanged_rib', [
                ('gunmetal', _chamfer_box_bm(
                    p_out, tan, up, nrm, -0.155, 0.155, -rh * 0.5, rh * 0.5,
                    0.0, 0.095, bev_u=0.025, bev_v=0.020,
                )),
                ('steel_rib', _chamfer_box_bm(
                    p_out, tan, up, nrm, -0.105, 0.105, -rh * 0.47, rh * 0.47,
                    0.095 + CLEAR_SUB, 0.165, bev_u=0.022, bev_v=0.018,
                )),
                ('steel_trim', _chamfer_box_bm(
                    p_out, tan, up, nrm, -0.055, 0.055, -rh * 0.45, rh * 0.45,
                    0.165 + 2 * CLEAR_SUB, 0.220, bev_u=0.018, bev_v=0.016,
                )),
            ])

            # Inner vertical 3-tier flanged C-rib facing core hub (liner extends to r_in - 0.11).
            p_in = nrm * (r_in - 0.145) + Vector((0, 0, (z_bot + z_top) * 0.5))
            guard.try_add(mod, 'ring_flanged_rib', [
                ('gunmetal', _chamfer_box_bm(
                    p_in, -tan, up, -nrm, -0.145, 0.145, -rh * 0.5, rh * 0.5,
                    0.0, 0.090, bev_u=0.024, bev_v=0.018,
                )),
                ('steel_rib', _chamfer_box_bm(
                    p_in, -tan, up, -nrm, -0.095, 0.095, -rh * 0.47, rh * 0.47,
                    0.090 + CLEAR_SUB, 0.155, bev_u=0.020, bev_v=0.016,
                )),
                ('steel_trim', _chamfer_box_bm(
                    p_in, -tan, up, -nrm, -0.050, 0.050, -rh * 0.45, rh * 0.45,
                    0.155 + 2 * CLEAR_SUB, 0.205, bev_u=0.016, bev_v=0.014,
                )),
            ])

            # Underside heavy chamfered keel rib bridging inner to outer bearing track.
            p_keel = nrm * ((r_in + r_out) * 0.5) + Vector((0, 0, z_bot - 0.215))
            kw = (r_out - r_in) - 0.12
            guard.try_add(mod, 'ring_keel_rib', [
                ('gunmetal', _chamfer_box_bm(
                    p_keel, nrm, tan, -up, -kw * 0.5, kw * 0.5, -0.13, 0.13,
                    0.0, 0.18, bev_u=0.06, bev_v=0.024,
                )),
                ('steel_trim', _chamfer_box_bm(
                    p_keel, nrm, tan, -up, -kw * 0.42, kw * 0.42, -0.06, 0.06,
                    0.18 + CLEAR_SUB, 0.24, bev_u=0.04, bev_v=0.016,
                )),
            ])

        # B. Multi-tier chamfered upper & lower ring armor belt coamings between C-ribs.
        bay_intervals = [
            (a0 + 0.008, a0 + span_a * 0.11 - 0.014),
            (a0 + span_a * 0.11 + 0.014, a0 + span_a * 0.35 - 0.014),
            (a0 + span_a * 0.35 + 0.014, a0 + span_a * 0.65 - 0.014),
            (a0 + span_a * 0.65 + 0.014, a0 + span_a * 0.89 - 0.014),
            (a0 + span_a * 0.89 + 0.014, a1 - 0.008),
        ]
        for ba, bb in bay_intervals:
            if bb - ba < 0.018:
                continue
            # Outer upper & lower stepped chamfer coaming belts.
            for z0_b, z1_b in ((z_top - 0.26, z_top - 0.02), (z_bot + 0.02, z_bot + 0.26)):
                zc = 0.5 * (z0_b + z1_b)
                bh = (z1_b - z0_b) * 0.5
                p_gun = [
                    (r_out + 0.072, zc - bh),
                    (r_out + 0.165, zc - bh * 0.80),
                    (r_out + 0.165, zc + bh * 0.80),
                    (r_out + 0.072, zc + bh),
                ]
                p_stl = [
                    (r_out + 0.168, zc - bh * 0.52),
                    (r_out + 0.222, zc - bh * 0.32),
                    (r_out + 0.222, zc + bh * 0.32),
                    (r_out + 0.168, zc + bh * 0.52),
                ]
                guard.try_add(mod, 'ring_belt_coaming', [
                    ('gunmetal', _cyl_arc_bm(0, 0, ba, bb, p_gun, steps=6)),
                    ('steel_trim', _cyl_arc_bm(0, 0, ba + 0.003, bb - 0.003, p_stl, steps=6)),
                ])
            # Inner upper & lower stepped chamfer coaming belts (clear of liner at r_in - 0.11).
            for z0_b, z1_b in ((z_top - 0.25, z_top - 0.02), (z_bot + 0.02, z_bot + 0.25)):
                zc = 0.5 * (z0_b + z1_b)
                bh = (z1_b - z0_b) * 0.5
                p_gun = [
                    (r_in - 0.145, zc - bh),
                    (r_in - 0.225, zc - bh * 0.78),
                    (r_in - 0.225, zc + bh * 0.78),
                    (r_in - 0.145, zc + bh),
                ]
                p_stl = [
                    (r_in - 0.228, zc - bh * 0.48),
                    (r_in - 0.275, zc - bh * 0.28),
                    (r_in - 0.275, zc + bh * 0.28),
                    (r_in - 0.228, zc + bh * 0.48),
                ]
                guard.try_add(mod, 'ring_belt_coaming', [
                    ('gunmetal', _cyl_arc_bm(0, 0, ba, bb, p_gun, steps=6)),
                    ('steel_trim', _cyl_arc_bm(0, 0, ba + 0.003, bb - 0.003, p_stl, steps=6)),
                ])

        # C. Recessed illuminated ring observation galleries on outer & inner walls.
        # Outer plates sit at r_out+0.055; glazing at z_bot+1.2 +/-0.20; center galleries cleanly at z_bot+1.52.
        # Inner liner sits at r_in-0.11; tangent chord on concave inner wall clears liner at r_in-0.165!
        for gf in (0.23, 0.77):
            a = a0 + span_a * gf
            nrm = Vector((math.cos(a), math.sin(a), 0.0))
            tan = Vector((-math.sin(a), math.cos(a), 0.0))
            up = Vector((0.0, 0.0, 1.0))
            p_og = nrm * (r_out + 0.088) + Vector((0, 0, z_bot + 1.54))
            guard.try_add(mod, 'ring_observation_gallery', _make_recessed_gallery(
                p_og, tan, up, nrm, 1.48, 0.50, depth=0.145, mullions=5,
            ))
            p_ig = nrm * (r_in - 0.165) + Vector((0, 0, z_bot + 1.54))
            guard.try_add(mod, 'ring_observation_gallery', _make_recessed_gallery(
                p_ig, -tan, up, -nrm, 1.24, 0.48, depth=0.140, mullions=4,
            ))

        a_mid = a0 + span_a * 0.50
        nrm_m = Vector((math.cos(a_mid), math.sin(a_mid), 0.0))
        tan_m = Vector((-math.sin(a_mid), math.cos(a_mid), 0.0))
        up = Vector((0.0, 0.0, 1.0))
        p_igm = nrm_m * (r_in - 0.165) + Vector((0, 0, z_bot + 1.54))
        guard.try_add(mod, 'ring_observation_gallery', _make_recessed_gallery(
            p_igm, -tan_m, up, -nrm_m, 1.42, 0.50, depth=0.140, mullions=5,
        ))

        # D. Dorsal ring deck 3D angled louver banks & recessed conduit trenches.
        # Top bearing deck is z = z_top + 0.16; ducts at r_in+0.25 & r_out-0.30; hatches at mid r=15.70.
        # Two clean longitudinal service lanes: r_lane_in = 15.05, r_lane_out = 16.33 (between 6 stiffeners!).
        for j in range(5):
            la = a0 + span_a * (j + 0.5) / 5.0
            nrm_l = Vector((math.cos(la), math.sin(la), 0.0))
            tan_l = Vector((-math.sin(la), math.cos(la), 0.0))
            for lane_idx, r_lane in enumerate((r_in + 0.65, r_out - 0.66)):
                p_deck = nrm_l * r_lane + Vector((0, 0, z_top + 0.172))
                if (i + j + lane_idx) % 2 == 0:
                    guard.try_add(mod, 'ring_deck_louver', _make_louver_bank(
                        p_deck, tan_l, nrm_l, up, 1.15, 0.42, depth=0.088, slats=6,
                    ))
                else:
                    guard.try_add(mod, 'ring_deck_trench', _make_conduit_trench(
                        p_deck, tan_l, nrm_l, up, 1.20, 0.40, depth=0.085, clamps=3,
                    ))


def _add_docking_arms_trim(guard, D):
    """Pillar 4: Sculpted docking-collar bracing arches, approach lamps, arm coamings & hangar frame."""
    for i, arm in enumerate(D.ARMS):
        mod = f'arm_{i + 1}'
        a = math.radians(arm['angle'])
        xf = Matrix.Rotation(a, 4, 'Z') @ Matrix.Translation(Vector((arm['root'], 0.0, arm['z'])))
        w = arm['width']
        h = w * 0.62
        if i == 3:
            # Bent stub arm: add chamfered flank coamings on its 2 intact root modules only.
            length = (arm['tip'] - arm['root']) * 0.58
            step = length / 2.0
            for k in range(2):
                xm = (k + 0.5) * step
                for side in (-1, 1):
                    p_fl = xf @ Vector((xm, side * (w * 0.61), h * 0.34))
                    u = (xf.to_3x3() @ Vector((1, 0, 0))).normalized()
                    n = (xf.to_3x3() @ Vector((0, side, 0))).normalized()
                    v = n.cross(u).normalized()
                    guard.try_add(mod, 'dock_arm_coaming', [
                        ('gunmetal', _chamfer_box_bm(
                            p_fl, u, v, n, -step * 0.40, step * 0.40, -0.09, 0.09,
                            0.0, 0.085, bev_u=0.02, bev_v=0.015,
                        )),
                        ('steel_trim', _chamfer_box_bm(
                            p_fl, u, v, n, -step * 0.36, step * 0.36, -0.045, 0.045,
                            0.085 + CLEAR_SUB, 0.130, bev_u=0.016, bev_v=0.012,
                        )),
                    ])
            continue

        length = arm['tip'] - arm['root'] - 1.2
        modules = arm['modules']
        step = length / modules
        collar_r = w * 0.61

        # A. Sculpted docking-collar radial bracing arches, truss knees & hooded amber approach lamps!
        # 6 radial arches at 15, 75, 135, 195, 255, 315 deg (dead-center between the 12 clamp jaws!).
        x_back = length - min(1.35, step * 0.42)
        x_front = length + 1.06  # strictly inside collar tip (length + 1.20) so span is unchanged!
        u_arm = (xf.to_3x3() @ Vector((1, 0, 0))).normalized()
        y_arm = (xf.to_3x3() @ Vector((0, 1, 0))).normalized()
        z_arm = (xf.to_3x3() @ Vector((0, 0, 1))).normalized()
        r_collar_out = collar_r * 1.075

        for k in range(6):
            phi = math.radians(15.0 + k * 60.0)
            r_dir = (y_arm * math.cos(phi) + z_arm * math.sin(phi)).normalized()
            t_dir = u_arm.cross(r_dir).normalized()
            orig = xf @ Vector((x_back, 0.0, 0.0)) + r_dir * r_collar_out
            dx = x_front - x_back
            arch_h = min(0.46, collar_r * 0.24)
            ht = min(0.085, collar_r * 0.045)
            # Chamfered radial bracing arch web sweeping from arm shoulder onto collar barrel.
            pts_web = [
                (0.0, 0.0),
                (dx, 0.0),
                (dx, arch_h * 0.54),
                (dx * 0.60, arch_h),
                (dx * 0.20, arch_h * 0.68),
                (0.0, arch_h * 0.22),
            ]
            # Two strictly convex machined brushed-steel flange caps following rear & front arch slopes.
            def _slope_bar(x0, y0, x1, y1, gap, thk):
                ddx, ddy = x1 - x0, y1 - y0
                ln = math.hypot(ddx, ddy)
                nx, ny = -ddy / ln, ddx / ln
                if ny < 0:
                    nx, ny = -nx, -ny
                return [
                    (x0 + nx * gap, y0 + ny * gap),
                    (x1 + nx * gap, y1 + ny * gap),
                    (x1 + nx * (gap + thk), y1 + ny * (gap + thk)),
                    (x0 + nx * (gap + thk), y0 + ny * (gap + thk)),
                ]

            cap_rear = _slope_bar(dx * 0.21, arch_h * 0.69, dx * 0.58, arch_h * 0.98, 0.015, 0.052)
            cap_front = _slope_bar(dx * 0.62, arch_h * 0.97, dx * 0.99, arch_h * 0.55, 0.015, 0.052)
            pieces = [
                ('gunmetal', _gusset_bm(pts_web, orig, u_arm, r_dir, t_dir, ht, bev=0.012)),
                ('steel_trim', _gusset_bm(cap_rear, orig, u_arm, r_dir, t_dir, ht * 0.66, bev=0.006)),
                ('steel_trim', _gusset_bm(cap_front, orig, u_arm, r_dir, t_dir, ht * 0.66, bev=0.006)),
            ]
            # Hooded soft amber-neutral docking approach beacon cleanly above the arch crown on 4 arches.
            # Use (-t_dir, r_dir, u_arm) so (-t_dir) x r_dir = +u_arm (right-handed, r_dir stays outward!).
            if k in (0, 2, 3, 5):
                p_lamp = orig + u_arm * (dx * 0.60) + r_dir * (arch_h + 0.088)
                pieces.append(('gunmetal', _chamfer_box_bm(
                    p_lamp, -t_dir, r_dir, u_arm, -ht * 0.88, ht * 0.88, 0.0, 0.105,
                    -0.12, 0.075, bev_u=0.010, bev_v=0.010,
                )))
                pieces.append(('dock_lamp', _chamfer_box_bm(
                    p_lamp, -t_dir, r_dir, u_arm, -ht * 0.58, ht * 0.58, 0.018, 0.088,
                    0.075 + CLEAR_SUB, 0.112, bev_u=0.006, bev_v=0.006,
                )))
            guard.try_add(mod, 'dock_collar_truss', pieces)

        # Circumferential collar truss shroud arcs tying the 6 radial bracing arches together!
        # Placed cleanly between the 6 arches (at x = length + 0.62..0.92, outside collar trim ring).
        collar_xf = xf @ Matrix.Translation(Vector((length, 0.0, 0.0))) @ Matrix.Rotation(math.pi / 2.0, 4, 'Y')
        r_sh = collar_r * 1.09
        for k in range(6):
            p0 = math.radians(15.0 + k * 60.0 + 7.0)
            p1 = math.radians(15.0 + (k + 1) * 60.0 - 7.0)
            prof_sh_g = [
                (r_sh, 0.62), (r_sh + 0.16, 0.65),
                (r_sh + 0.16, 0.90), (r_sh, 0.93),
            ]
            prof_sh_s = [
                (r_sh + 0.165, 0.68), (r_sh + 0.225, 0.72),
                (r_sh + 0.225, 0.83), (r_sh + 0.165, 0.87),
            ]
            bm_g = _transform_bm(_cyl_arc_bm(0, 0, p0, p1, prof_sh_g, steps=6), collar_xf)
            bm_s = _transform_bm(_cyl_arc_bm(0, 0, p0 + 0.02, p1 - 0.02, prof_sh_s, steps=6), collar_xf)
            guard.try_add(mod, 'dock_collar_truss', [('gunmetal', bm_g), ('steel_trim', bm_s)])

        # Machined brushed-steel crown flanges riding cleanly over each docking-arm module bulkhead arch!
        for k in range(1, modules):
            arch_xf = xf @ Matrix.Translation(Vector((k * step, 0.0, 0.0))) @ Matrix.Rotation(math.pi / 2.0, 4, 'Y')
            r_arch = w * 0.585  # baseline arch reaches w*0.57
            prof_a_g = [(r_arch, -0.095), (r_arch + 0.085, -0.08), (r_arch + 0.085, 0.08), (r_arch, 0.095)]
            prof_a_s = [(r_arch + 0.089, -0.048), (r_arch + 0.145, -0.032), (r_arch + 0.145, 0.032), (r_arch + 0.089, 0.048)]
            # Top dorsal semicircle arc (-75 deg to +75 deg in collar local XY around +Z).
            bm_ag = _transform_bm(_cyl_arc_bm(0, 0, -math.radians(52), math.radians(52), prof_a_g, steps=10), arch_xf)
            bm_as = _transform_bm(_cyl_arc_bm(0, 0, -math.radians(48), math.radians(48), prof_a_s, steps=10), arch_xf)
            guard.try_add(mod, 'dock_arm_coaming', [('gunmetal', bm_ag), ('steel_trim', bm_as)])

        # B. Architectural gantry frame around arm_3's recessed cargo hangar door (placed before arm coamings!).
        if i == 2:
            n_h = y_arm
            y_seat = w * 0.645
            p_hdr = xf @ Vector((10.0, y_seat, 1.15))
            guard.try_add(mod, 'dock_hangar_gantry', [
                ('gunmetal', _chamfer_box_bm(
                    p_hdr, u_arm, z_arm, n_h, -1.78, 1.78, -0.09, 0.13,
                    0.0, 0.24, bev_u=0.05, bev_v=0.022,
                )),
                ('steel_trim', _chamfer_box_bm(
                    p_hdr, u_arm, z_arm, n_h, -1.68, 1.68, 0.13 + CLEAR_SUB, 0.22,
                    0.02, 0.29, bev_u=0.04, bev_v=0.018,
                )),
            ])
            for sx in (-1, 1):
                p_jmb = xf @ Vector((10.0 + sx * 1.72, y_seat, 0.72))
                guard.try_add(mod, 'dock_hangar_gantry', [
                    ('gunmetal', _chamfer_box_bm(
                        p_jmb, u_arm, z_arm, n_h, -0.11, 0.11, -0.34, 0.34,
                        0.0, 0.22, bev_u=0.020, bev_v=0.020,
                    )),
                    ('steel_trim', _chamfer_box_bm(
                        p_jmb, u_arm, z_arm, n_h, -0.05, 0.05, -0.28, 0.28,
                        0.22 + CLEAR_SUB, 0.275, bev_u=0.014, bev_v=0.014,
                    )),
                    ('dock_lamp', _chamfer_box_bm(
                        p_jmb, u_arm, z_arm, n_h, -0.05, 0.05, 0.12, 0.26,
                        0.275 + CLEAR_SUB, 0.315, bev_u=0.008, bev_v=0.008,
                    )),
                ])

        # C. Docking corridor module flank armor coamings, recessed louver banks & keel ribs.
        for k in range(modules):
            xm = (k + 0.5) * step
            bay_len = step - 0.36
            if bay_len < 0.8:
                continue
            for side in (-1, 1):
                n = (xf.to_3x3() @ Vector((0, side, 0))).normalized()
                v = z_arm
                u = u_arm if side > 0 else -u_arm
                # Upper & lower stepped flank armor coaming rails.
                for z_rail in (h * 0.38, -h * 0.40):
                    p_r = xf @ Vector((xm, side * (w * 0.595), z_rail))
                    guard.try_add(mod, 'dock_arm_coaming', [
                        ('gunmetal', _chamfer_box_bm(
                            p_r, u, v, n, -bay_len * 0.46, bay_len * 0.46, -0.095, 0.095,
                            0.0, 0.088, bev_u=0.022, bev_v=0.016,
                        )),
                        ('steel_trim', _chamfer_box_bm(
                            p_r, u, v, n, -bay_len * 0.42, bay_len * 0.42, -0.045, 0.045,
                            0.088 + CLEAR_SUB, 0.132, bev_u=0.018, bev_v=0.012,
                        )),
                    ])
                # Flank 3D recessed louver bank (or recessed observation gallery on wide arm_3!).
                p_mid = xf @ Vector((xm, side * (w * 0.595), h * 0.06))
                if w >= 2.8:
                    if k % 2 == 0:
                        guard.try_add(mod, 'dock_arm_louver', _make_louver_bank(
                            p_mid, u, v, n, min(1.55, bay_len * 0.52), min(0.54, h * 0.24),
                            depth=0.092, slats=7,
                        ))
                    else:
                        guard.try_add(mod, 'dock_arm_gallery', _make_recessed_gallery(
                            p_mid, u, v, n, min(1.62, bay_len * 0.54), min(0.42, h * 0.20),
                            depth=0.115, mullions=5,
                        ))
                else:
                    guard.try_add(mod, 'dock_arm_louver', _make_louver_bank(
                        p_mid, u, v, n, min(1.25, bay_len * 0.48), min(0.36, h * 0.30),
                        depth=0.075, slats=5,
                    ))

            # Dorsal recessed conduit trench along +Y deck lane (opposite existing pipe_pair at -0.30*w).
            if w >= 2.5:
                p_top = xf @ Vector((xm, w * 0.28, h * 0.565))
                guard.try_add(mod, 'dock_arm_trench', _make_conduit_trench(
                    p_top, u_arm, y_arm, z_arm, min(1.85, bay_len * 0.58), min(0.42, w * 0.14),
                    depth=0.085, clamps=3,
                ))

            # Underslung keel structural truss rib beneath each docking arm module.
            p_keel = xf @ Vector((xm, 0.0, -h * 0.525))
            guard.try_add(mod, 'dock_arm_keel', [
                ('gunmetal', _chamfer_box_bm(
                    p_keel, u_arm, y_arm, -z_arm, -0.14, 0.14, -w * 0.44, w * 0.44,
                    0.0, 0.16, bev_u=0.024, bev_v=0.05,
                )),
                ('steel_trim', _chamfer_box_bm(
                    p_keel, u_arm, y_arm, -z_arm, -0.06, 0.06, -w * 0.38, w * 0.38,
                    0.16 + CLEAR_SUB, 0.215, bev_u=0.016, bev_v=0.04,
                )),
            ])


def _add_spire_towers_and_bridges_trim(guard, D):
    """Pillar 5: External sensor/comms spire cages, diagonal spine ribs, buttresses & bridge coamings."""
    r_in = D.RING['inner']
    up = Vector((0.0, 0.0, 1.0))

    # A. Radial tower bridges: side armor coaming rails & underside structural cross-ribs.
    for t in D.TOWERS:
        a = math.atan2(t['y'], t['x'])
        xf = Matrix.Rotation(a, 4, 'Z') @ Matrix.Translation(Vector((5.9, 0.0, t['base'] - 0.65)))
        length = r_in - 5.9
        u_b = (xf.to_3x3() @ Vector((1, 0, 0))).normalized()
        y_b = (xf.to_3x3() @ Vector((0, 1, 0))).normalized()
        for side in (-1, 1):
            n_b = y_b * side
            # Side deck armor coaming along bridge flanks (5 short bays clear of tower bases).
            for seg in range(5):
                xs = 0.55 + (length - 1.10) * (seg + 0.5) / 5.0
                sl = (length - 1.10) / 5.0 - 0.18
                p_c = xf @ Vector((xs, side * 0.885, 0.0))
                guard.try_add('equipment_deck', 'bridge_coaming', [
                    ('gunmetal', _chamfer_box_bm(
                        p_c, u_b if side > 0 else -u_b, up, n_b, -sl * 0.5, sl * 0.5, -0.14, 0.14,
                        0.0, 0.095, bev_u=0.022, bev_v=0.016,
                    )),
                    ('steel_trim', _chamfer_box_bm(
                        p_c, u_b if side > 0 else -u_b, up, n_b, -sl * 0.45, sl * 0.45, -0.055, 0.055,
                        0.095 + CLEAR_SUB, 0.142, bev_u=0.018, bev_v=0.012,
                    )),
                ])

    # B. All 5 spire towers: pedestal buttresses, diagonal spine ribs, telemetry slits & spire cages!
    for i, t in enumerate(D.TOWERS):
        mod = f'tower_{i + 1}'
        cx, cy, base = t['x'], t['y'], t['base']
        h = t['height']
        rad = 1.05 if i == 0 else 0.85

        # 1. Four diagonal pedestal bracing buttresses outside the pedestal band (rad*1.20) & tier-0 band (rad+0.20).
        r_ped = max(rad * 1.22, rad + 0.22)
        for k in range(4):
            a = math.radians(45.0 + k * 90.0)
            nrm = Vector((math.cos(a), math.sin(a), 0.0))
            tan = Vector((-math.sin(a), math.cos(a), 0.0))
            orig = Vector((cx, cy, base - 0.46)) + nrm * r_ped
            pts_w = [(0.0, 0.0), (0.36, 0.0), (0.36, 0.10), (0.10, 0.82), (0.0, 0.82)]
            dx_h, dz_h = 0.26, -0.72
            ln_h = math.hypot(dx_h, dz_h)
            nx_h, nz_h = -dz_h / ln_h, dx_h / ln_h
            g_off, g_thk = 0.012, 0.044
            pts_c = [
                (0.10 + nx_h * g_off, 0.82 + nz_h * g_off),
                (0.36 + nx_h * g_off, 0.10 + nz_h * g_off),
                (0.36 + nx_h * (g_off + g_thk), 0.10 + nz_h * (g_off + g_thk)),
                (0.10 + nx_h * (g_off + g_thk), 0.82 + nz_h * (g_off + g_thk)),
            ]
            guard.try_add(mod, 'tower_pedestal_buttress', [
                ('gunmetal', _gusset_bm(pts_w, orig, nrm, up, tan, 0.055, bev=0.010)),
                ('steel_trim', _gusset_bm(pts_c, orig, nrm, up, tan, 0.036, bev=0.006)),
            ])

        # 2. Diagonal chamfered vertical structural spine ribs on all 4 stepped tiers
        #    (drum radial studs reach rr + 0.175, so seat cleanly at rr + 0.188!).
        tier_h = h / 4.0
        for j in range(4):
            rr = rad * (1.0 - 0.085 * j)
            z0 = base + j * tier_h + 0.295   # clear above tier plate2 band (j*tier_h + 0.26)
            z1 = base + (j + 1) * tier_h - 0.22
            if z1 - z0 < 0.35:
                continue
            zm = 0.5 * (z0 + z1)
            rh = z1 - z0
            for k in range(4):
                a = math.radians(45.0 + k * 90.0)
                if i == 0 and j == 0 and k == 3:
                    continue  # leave tower_1 lower breach clear
                nrm = Vector((math.cos(a), math.sin(a), 0.0))
                tan = Vector((-math.sin(a), math.cos(a), 0.0))
                p_rib = Vector((cx, cy, zm)) + nrm * (rr + 0.188)
                guard.try_add(mod, 'tower_spine_rib', [
                    ('gunmetal', _chamfer_box_bm(
                        p_rib, tan, up, nrm, -0.070, 0.070, -rh * 0.5, rh * 0.5,
                        0.0, 0.090, bev_u=0.015, bev_v=0.015,
                    )),
                    ('steel_trim', _chamfer_box_bm(
                        p_rib, tan, up, nrm, -0.034, 0.034, -rh * 0.46, rh * 0.46,
                        0.090 + CLEAR_SUB, 0.138, bev_u=0.011, bev_v=0.012,
                    )),
                ])

            # 3. Recessed illuminated tower telemetry/observation slits on upper tiers (j=1, 2, 3).
            if j >= 1 and rh >= 0.65:
                for k in range(4):
                    a = math.radians(22.5 + k * 90.0)
                    nrm = Vector((math.cos(a), math.sin(a), 0.0))
                    tan = Vector((-math.sin(a), math.cos(a), 0.0))
                    p_sl = Vector((cx, cy, zm)) + nrm * (rr + 0.205)
                    sw = min(0.26, rr * 0.30)
                    sh = min(0.32, rh * 0.28)
                    guard.try_add(mod, 'tower_slit_gallery', _make_recessed_gallery(
                        p_sl, tan, up, nrm, sw, sh, depth=0.068, mullions=2,
                    ))

            # 1b. Stepped chamfered brushed-steel collar ring at each tower tier transition!
            z_ring = base + j * tier_h + 0.18
            if not (i == 0 and j == 0):
                prof_tr_g = [
                    (rr + 0.215, z_ring - 0.075),
                    (rr + 0.305, z_ring - 0.055),
                    (rr + 0.305, z_ring + 0.055),
                    (rr + 0.215, z_ring + 0.075),
                ]
                prof_tr_s = [
                    (rr + 0.309, z_ring - 0.035),
                    (rr + 0.360, z_ring - 0.020),
                    (rr + 0.360, z_ring + 0.020),
                    (rr + 0.309, z_ring + 0.035),
                ]
                guard.try_add(mod, 'tower_spire_cage', [
                    ('gunmetal', _cyl_arc_bm(cx, cy, 0.0, TAU, prof_tr_g, steps=16, closed_loop=True)),
                    ('steel_trim', _cyl_arc_bm(cx, cy, 0.0, TAU, prof_tr_s, steps=16, closed_loop=True)),
                ])

            # 4. External octagonal sensor / comms spire cage on upper tiers (j=1, 2, 3)!
            if j >= 1:
                r_cage = rr + 0.395
                z_lo_c = z0 + 0.06
                z_hi_c = z1 - 0.06
                for zc in (z_lo_c, z_hi_c):
                    prof_c = [
                        (r_cage - 0.044, zc - 0.040),
                        (r_cage + 0.046, zc - 0.025),
                        (r_cage + 0.046, zc + 0.025),
                        (r_cage - 0.044, zc + 0.040),
                    ]
                    guard.try_add(mod, 'tower_spire_cage', [
                        ('steel_trim', _cyl_arc_bm(cx, cy, 0.0, TAU, prof_c, steps=8, closed_loop=True)),
                    ])
                for s in range(8):
                    a_s = TAU * s / 8.0 + math.pi / 8.0
                    a_n = TAU * ((s + 1) % 8) / 8.0 + math.pi / 8.0
                    pa_lo = Vector((cx + r_cage * math.cos(a_s), cy + r_cage * math.sin(a_s), z_lo_c + 0.046))
                    pa_hi = Vector((cx + r_cage * math.cos(a_s), cy + r_cage * math.sin(a_s), z_hi_c - 0.046))
                    pb_hi = Vector((cx + r_cage * math.cos(a_n), cy + r_cage * math.sin(a_n), z_hi_c - 0.046))
                    pb_lo = Vector((cx + r_cage * math.cos(a_n), cy + r_cage * math.sin(a_n), z_lo_c + 0.046))
                    post = _rod_bm(pa_lo, pa_hi, 0.026, seg=6)
                    diag = _rod_bm(pa_lo + (pa_hi - pa_lo) * 0.06, pb_hi - (pb_hi - pb_lo) * 0.06, 0.019, seg=6)
                    n_s = Vector((math.cos(a_s), math.sin(a_s), 0.0))
                    p_st_in = Vector((cx, cy, z_lo_c)) + n_s * (rr + 0.195)
                    p_st_out = Vector((cx, cy, z_lo_c)) + n_s * (r_cage - 0.048)
                    standoff = _rod_bm(p_st_in, p_st_out, 0.024, seg=6)
                    guard.try_add_each(mod, 'tower_spire_cage', [
                        ('gunmetal', post),
                        ('steel_trim', diag),
                        ('gunmetal', standoff),
                    ])

        # 5. Beacon spire external octagonal comms cage around tower_5's beacon head!
        if t['cap'] == 'beacon':
            r_bc = 1.32
            for zc in (base + h + 0.16, base + h + 0.86):
                prof_b = [
                    (r_bc - 0.045, zc - 0.036),
                    (r_bc + 0.045, zc - 0.022),
                    (r_bc + 0.045, zc + 0.022),
                    (r_bc - 0.045, zc + 0.036),
                ]
                guard.try_add(mod, 'tower_spire_cage', [
                    ('steel_trim', _cyl_arc_bm(cx, cy, 0.0, TAU, prof_b, steps=8, closed_loop=True)),
                ])
            for s in range(8):
                a_s = TAU * s / 8.0 + math.pi / 8.0
                a_n = TAU * ((s + 1) % 8) / 8.0 + math.pi / 8.0
                pa_lo = Vector((cx + r_bc * math.cos(a_s), cy + r_bc * math.sin(a_s), base + h + 0.205))
                pa_hi = Vector((cx + r_bc * math.cos(a_s), cy + r_bc * math.sin(a_s), base + h + 0.815))
                pb_hi = Vector((cx + r_bc * math.cos(a_n), cy + r_bc * math.sin(a_n), base + h + 0.815))
                pb_lo = Vector((cx + r_bc * math.cos(a_n), cy + r_bc * math.sin(a_n), base + h + 0.205))
                guard.try_add_each(mod, 'tower_spire_cage', [
                    ('gunmetal', _rod_bm(pa_lo, pa_hi, 0.026, seg=6)),
                    ('steel_trim', _rod_bm(pa_lo + (pa_hi - pa_lo) * 0.06, pb_hi - (pb_hi - pb_lo) * 0.06, 0.018, seg=6)),
                ])


# ---------------------------------------------------------------------------
# Public entry points for station_T2 and station_outpost
# ---------------------------------------------------------------------------
def apply_t2(root, move, baseline_objs, materials, D, sculpt_trim=True):
    """Apply neutral 3D sculptural trim to station_T2 with zero-clash BVH verification."""
    if not sculpt_trim:
        return [], {}
    bpy.context.view_layer.update()
    pts = [ob.matrix_world @ Vector(v) for ob in baseline_objs for v in ob.bound_box]
    lo = [min(p[i] for p in pts) for i in range(3)]
    hi = [max(p[i] for p in pts) for i in range(3)]

    # Breach visibility rays matching review.geometry_report() so zero trim blocks any opening.
    breach_rays = []
    for deck, hole in list(D.BREACHES.items()) + [(8, (-70, 4.8))]:
        drum = D.DRUMS[deck]
        rad = drum['radius']
        ang = math.radians(hole[0])
        z = drum['bottom'] + drum['height'] * (0.8 if deck == 8 else 0.53)
        orig = Vector(((rad + 0.6) * math.cos(ang), (rad + 0.6) * math.sin(ang), z))
        direction = Vector((-math.cos(ang), -math.sin(ang), 0.0))
        breach_rays.append((orig, direction, 1.1))

    guard = _StationGuard(baseline_objs, move, lo, hi, breach_rays=breach_rays)
    _add_marker_bays(guard, D.DRUMS, D.LIGHT_CLUSTERS, D.RING)
    _add_core_observation_gallery(guard, D)
    _add_core_hub_trim(guard, D)
    _add_primary_ring_trim(guard, D)
    _add_docking_arms_trim(guard, D)
    _add_spire_towers_and_bridges_trim(guard, D)

    trim_objs = guard.emit(root, materials)
    return trim_objs, guard.stats


def apply_outpost(root, move, baseline_objs, materials, drums, arms, tower, breach, lights, sculpt_trim=True):
    """Apply matching neutral 3D sculptural trim to station_outpost."""
    if not sculpt_trim:
        return [], {}
    bpy.context.view_layer.update()
    pts = [ob.matrix_world @ Vector(v) for ob in baseline_objs for v in ob.bound_box]
    lo = [min(p[i] for p in pts) for i in range(3)]
    hi = [max(p[i] for p in pts) for i in range(3)]

    breach_rays = []
    for deck, hole in breach.items():
        drum = drums[deck]
        rad = drum['radius']
        ang = math.radians(hole[0])
        z = drum['bottom'] + drum['height'] * 0.53
        orig = Vector(((rad + 0.6) * math.cos(ang), (rad + 0.6) * math.sin(ang), z))
        direction = Vector((-math.cos(ang), -math.sin(ang), 0.0))
        breach_rays.append((orig, direction, 1.1))

    guard = _StationGuard(baseline_objs, move, lo, hi, breach_rays=breach_rays)
    up = Vector((0.0, 0.0, 1.0))

    _add_marker_bays(guard, drums, lights)

    # Core drums: shoulder coamings, gussets, recessed observation galleries & conduit trenches.
    for i in range(len(drums) - 1):
        d_lo, d_hi = drums[i], drums[i + 1]
        if d_lo['radius'] - d_hi['radius'] >= 0.18:
            z_ledge = d_lo['bottom'] + d_lo['height'] + 0.082
            r_out = d_lo['radius'] + 0.09
            for s in range(12):
                a0 = TAU * s / 12.0 + 0.04
                a1 = TAU * (s + 1) / 12.0 - 0.04
                p_gun = [(r_out - 0.18, z_ledge), (r_out, z_ledge), (r_out - 0.02, z_ledge + 0.09), (r_out - 0.16, z_ledge + 0.09)]
                p_stl = [(r_out - 0.14, z_ledge + 0.093), (r_out - 0.03, z_ledge + 0.093), (r_out - 0.05, z_ledge + 0.14), (r_out - 0.12, z_ledge + 0.14)]
                guard.try_add(f'core_{i + 1:02d}', 'core_shoulder_coaming', [
                    ('gunmetal', _cyl_arc_bm(0, 0, a0, a1, p_gun, steps=4)),
                    ('steel_trim', _cyl_arc_bm(0, 0, a0 + 0.008, a1 - 0.008, p_stl, steps=4)),
                ])
    for i, drum in enumerate(drums):
        r, z, h = drum['radius'], drum['bottom'], drum['height']
        # Clean angular bays between 4 airlocks (0,90,180,270) and 6 risers (30,90,150,210,270,330).
        for deg in (58.0, 122.0, 238.0, 302.0):
            a = math.radians(deg)
            hole = breach.get(i)
            if hole and _angle_diff(a, math.radians(hole[0])) * r < hole[1] * 0.8 + 0.4:
                continue
            nrm = Vector((math.cos(a), math.sin(a), 0.0))
            tan = Vector((-math.sin(a), math.cos(a), 0.0))
            p_s = nrm * (r + 0.098) + Vector((0, 0, z + h * 0.48))
            if h >= 1.5:
                guard.try_add(f'core_{i + 1:02d}', 'core_drum_gallery', _make_recessed_gallery(
                    p_s, tan, up, nrm, min(0.88, r * 0.26), min(0.58, h * 0.36), depth=0.10, mullions=3,
                ))
        for deg in (15.0, 165.0, 195.0, 345.0):
            a = math.radians(deg)
            hole = breach.get(i)
            if hole and _angle_diff(a, math.radians(hole[0])) * r < hole[1] * 0.8 + 0.4:
                continue
            nrm = Vector((math.cos(a), math.sin(a), 0.0))
            tan = Vector((-math.sin(a), math.cos(a), 0.0))
            p_s = nrm * (r + 0.098) + Vector((0, 0, z + h * 0.50))
            guard.try_add(f'core_{i + 1:02d}', 'core_buttress_trench', _make_conduit_trench(
                p_s, up, tan, nrm, h - 0.38, 0.28, depth=0.08, clamps=2,
            ))

    # Outpost docking arms & collar bracing arches.
    for i, arm in enumerate(arms):
        mod = f'arm_{i + 1}'
        a = math.radians(arm['angle'])
        xf = Matrix.Rotation(a, 4, 'Z') @ Matrix.Translation(Vector((arm['root'], 0.0, arm['z'])))
        w = arm['width']
        length = arm['tip'] - arm['root'] - 1.0
        collar_r = w * 0.61
        u_arm = (xf.to_3x3() @ Vector((1, 0, 0))).normalized()
        y_arm = (xf.to_3x3() @ Vector((0, 1, 0))).normalized()
        z_arm = (xf.to_3x3() @ Vector((0, 0, 1))).normalized()
        x_back = length - 0.85
        x_front = length + 0.90
        for k in range(6):
            phi = math.radians(15.0 + k * 60.0)
            r_dir = (y_arm * math.cos(phi) + z_arm * math.sin(phi)).normalized()
            t_dir = u_arm.cross(r_dir).normalized()
            orig = xf @ Vector((x_back, 0.0, 0.0)) + r_dir * (collar_r * 1.075)
            dx = x_front - x_back
            arch_h = collar_r * 0.24
            pts_w = [(0.0, 0.0), (dx, 0.0), (dx, arch_h * 0.58), (dx * 0.6, arch_h), (0.0, arch_h * 0.24)]
            guard.try_add(mod, 'dock_collar_truss', [
                ('gunmetal', _gusset_bm(pts_w, orig, u_arm, r_dir, t_dir, 0.045, bev=0.008)),
            ])

    # Outpost spire tower spine ribs & upper cage.
    ta = math.radians(tower['angle'])
    tx, ty = tower['dist'] * math.cos(ta), tower['dist'] * math.sin(ta)
    base, h, rad = tower['base'], tower['height'], 0.75
    for j in range(3):
        rr = rad * (1.0 - 0.085 * j)
        z0 = base + j * h / 3.0 + 0.29
        z1 = base + (j + 1) * h / 3.0 - 0.20
        if z1 - z0 < 0.35:
            continue
        zm, rh = 0.5 * (z0 + z1), z1 - z0
        for k in range(4):
            a = math.radians(45.0 + k * 90.0)
            nrm = Vector((math.cos(a), math.sin(a), 0.0))
            tan = Vector((-math.sin(a), math.cos(a), 0.0))
            p_rib = Vector((tx, ty, zm)) + nrm * (rr + 0.188)
            guard.try_add('tower_1', 'tower_spine_rib', [
                ('gunmetal', _chamfer_box_bm(p_rib, tan, up, nrm, -0.06, 0.06, -rh * 0.5, rh * 0.5, 0.0, 0.08, bev_u=0.012, bev_v=0.012)),
                ('steel_trim', _chamfer_box_bm(p_rib, tan, up, nrm, -0.03, 0.03, -rh * 0.45, rh * 0.45, 0.08 + CLEAR_SUB, 0.125, bev_u=0.010, bev_v=0.010)),
            ])
        if j == 1:
            r_cage = rr + 0.34
            for zc in (z0 + 0.08, z1 - 0.08):
                prof_c = [(r_cage - 0.036, zc - 0.030), (r_cage + 0.036, zc - 0.018), (r_cage + 0.036, zc + 0.018), (r_cage - 0.036, zc + 0.030)]
                guard.try_add('tower_1', 'tower_spire_cage', [
                    ('steel_trim', _cyl_arc_bm(tx, ty, 0.0, TAU, prof_c, steps=8, closed_loop=True)),
                ])

    trim_objs = guard.emit(root, materials)
    return trim_objs, guard.stats
