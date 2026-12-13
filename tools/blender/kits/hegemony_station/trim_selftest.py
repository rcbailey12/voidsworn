"""Issue 2916: Orbital Station (station_T2 + station_outpost) Neutral 3D Sculptural Trim Selftest.

Hard assertions verified in pure CPU Blender 4.5.14 (--threads 4):
  1. Strictly faction-neutral orbital-port palette (zero Sunward brass/gold,
     zero cyan/blue faction hue on metallic/trim zones, warm-white / soft amber lights).
  2. All sculptural 3D trim pillars present, unique (module, zone, inside) keys,
     and cleanly mapped in both stack.py and production.py.
  3. Every trim mesh and every individual closed island is watertight
     (non_manifold == 0, zero_faces == 0) with strictly positive signed volume (> 1e-9).
  4. Zero BVH triangle overlaps between all trim geometry and all baseline station
     meshes (hull, mounts, docking fittings, pipes, airlocks, hatches, handrails,
     cranes, hangar door, cargo, radiators, lights, viewport), zero inter-trim
     island overlaps, and zero overlaps across all 49 radiator swing poses.
  5. Cast from evaluated glass through each opening against the full station.
  6. Exact origin/main contract parity against trim_main_baseline.json:
     kit bounds, R247 uniform scale & span (69.28), 5 open core breach apertures,
     5 upright tower axes, 1 continuous T2_viewport glazing shell in exported GLB,
     exact 90*12 blue and 5*12 battery light triangles, and hardpoints/joints.
  7. Evaluated light islands have dark backing, projecting frame and mullions.
     The base slate values and actual docking joint positions are pinned.
  8. station_outpost trim watertightness, positive volume, zero BVH clash, and
     zero light occlusion with unchanged plan_reach and bounds.

Run with:
  blender -b --factory-startup --threads 4 --python-exit-code 1 -P tools/blender/kits/hegemony_station/trim_selftest.py
  Append -- --production T2_DIR OUTPOST_DIR to inspect both completed exports instead of material coupons.
"""
import argparse
from collections import deque
import io
import json
import math
from pathlib import Path
import sys
import struct
import tempfile

import bmesh
import bpy
import numpy as np
from PIL import Image
from mathutils import Vector
from mathutils.bvhtree import BVHTree

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import check as station_check
import design as D
import outpost
import production
import review
import stack
import trim as station_trim
from scale import contract

REQUIRED_T2_PILLARS = (
    'core_observation_gallery',
    'core_shoulder_coaming',
    'core_shoulder_gusset',
    'core_drum_gallery',
    'core_buttress_trench',
    'core_crown_parapet',
    'ring_flanged_rib',
    'ring_keel_rib',
    'ring_belt_coaming',
    'ring_observation_gallery',
    'ring_deck_louver',
    'ring_deck_trench',
    'dock_collar_truss',
    'dock_arm_coaming',
    'dock_arm_louver',
    'dock_arm_keel',
    'dock_hangar_gantry',
    'bridge_coaming',
    'tower_pedestal_buttress',
    'tower_spine_rib',
    'tower_spire_cage',
)


def _split_islands(bm):
    """Split a BMesh into connected vertex/face island sub-bmeshes."""
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()
    seen = set()
    islands = []
    for f in bm.faces:
        if f.index in seen:
            continue
        q = deque([f])
        comp_f = []
        seen.add(f.index)
        while q:
            cur = q.popleft()
            comp_f.append(cur)
            for e in cur.edges:
                for nb in e.link_faces:
                    if nb.index not in seen:
                        seen.add(nb.index)
                        q.append(nb)
        sub = bmesh.new()
        vmap = {}
        for cf in comp_f:
            vs = []
            for v in cf.verts:
                nv = vmap.get(v.index)
                if nv is None:
                    nv = sub.verts.new(v.co.copy())
                    vmap[v.index] = nv
                vs.append(nv)
            sub.faces.new(vs)
        sub.verts.index_update()
        sub.edges.index_update()
        sub.faces.index_update()
        sub.verts.ensure_lookup_table()
        sub.edges.ensure_lookup_table()
        sub.faces.ensure_lookup_table()
        islands.append(sub)
    return islands


def _eval_bvh(objs, deps, move_exclude=None):
    verts, tris = [], []
    for ob in objs:
        if move_exclude is not None and ob.parent == move_exclude:
            continue
        ev = ob.evaluated_get(deps)
        me = ev.to_mesh()
        me.calc_loop_triangles()
        off = len(verts)
        verts.extend(ob.matrix_world @ v.co for v in me.vertices)
        tris.extend(tuple(off + i for i in t.vertices) for t in me.loop_triangles)
        ev.to_mesh_clear()
    return BVHTree.FromPolygons(verts, tris, all_triangles=True), len(tris)


def _audit_neutral_palette():
    neutral_metals = (
        'plate', 'plate2', 'trim', 'edge', 'frame', 'deck', 'liner',
        'rack', 'recess', 'steel_trim', 'steel_rib', 'gunmetal', 'trim_recess',
    )
    slate = {
        'plate': (.145, .150, .155), 'plate2': (.235, .240, .246),
        'trim': (.072, .076, .080), 'edge': (.112, .116, .122),
        'deck': (.068, .071, .075), 'frame': (.096, .100, .105),
        'gunmetal': (.042, .045, .049), 'liner': (.016, .017, .019),
        'rack': (.046, .048, .052), 'recess': (.013, .014, .016),
        'trim_recess': (.011, .012, .014),
    }
    for z, rgb in slate.items():
        assert stack.ZONES[z] == rgb, f'Dark hull value drifted: {z}'
    for z in neutral_metals:
        rgb = stack.ZONES[z]
        chroma = max(rgb) - min(rgb)
        assert chroma <= 0.045, f'Non-neutral metallic zone {z}: rgb={rgb} chroma={chroma:.4f}'
    for z in ('blue', 'viewport', 'gallery_lit'):
        rgb = stack.ZONES[z]
        assert rgb[0] >= rgb[1] >= rgb[2] and rgb[2] >= 0.60, f'Expected warm-white neutral light {z}: {rgb}'
        assert 0 < stack.NEUTRAL_EMIT[z][1] <= .72, f'Overbright window: {z}'
    for z in ('battery', 'dock_lamp'):
        rgb = stack.ZONES[z]
        assert rgb[0] > rgb[1] > rgb[2], f'Expected soft amber-neutral light {z}: {rgb}'
    print('PASS neutral palette audit (zero Sunward gold/brass, zero faction cyan bias)', flush=True)


def _clearance(solid, panes, rays):
    """One BVH for structure and one per emitting island, including siblings."""
    for emitting, front, normal, reach, where in rays:
        for tree in (solid, *panes):
            if tree is emitting:
                continue
            hit = tree.ray_cast(front, normal, reach)
            assert hit[0] is None, f'Blocked pane at {where}, distance {hit[3]:.6f}'


def _blocked_pane_regression(solid, panes, ray):
    # Plant a square *inside* the reveal, before the old bounding sphere origin.
    _, front, n, _, _ = ray
    u = Vector((0, 0, 1)).cross(n).normalized()
    v = n.cross(u)
    vertices = [front + n * .002 + (u * i + v * j) * .015
                for i, j in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
    blocker = BVHTree.FromPolygons(vertices, [(0, 1, 2, 3)])
    try:
        _clearance(solid, [blocker, *panes], [ray])
    except AssertionError as exc:
        assert 'Blocked pane' in str(exc)
        return
    raise AssertionError('Accepted a blocked emergency pane')


def _audit_windows(label, objs, deps):
    """Inspect evaluated geometry in the pane's own axes, including inward-facing bays."""
    frames = {}
    panes, rays = [], []
    solid, _ = _eval_bvh([o for o in objs if o['zone'] not in ('blue', 'gallery_lit', 'viewport')], deps)
    marker_rays = []
    counts = dict(blue=0, gallery_lit=0, viewport=0)
    up = Vector((0, 0, 1))
    for ob in objs:
        module, zone = ob['module'], ob['zone']
        shader = ob.active_material.node_tree.nodes.get('Principled BSDF')
        if not shader or shader.inputs['Emission Strength'].default_value <= 0:
            assert zone not in counts, f'{label}: unlit {ob.name}'
            continue
        assert zone in stack.NEUTRAL_EMIT, f'{label}: unexpected emissive mesh {ob.name}'
        ev = ob.evaluated_get(deps)
        bm = bmesh.new()
        bm.from_mesh(ev.data)
        bm.transform(ob.matrix_world)
        for island in _split_islands(bm):
            points = [v.co.copy() for v in island.verts]
            center = sum(points, Vector()) / len(points)
            where = f'{label} {ob.name} at {center}'
            if zone == 'battery':
                size = sorted(max(p[i] for p in points) - min(p[i] for p in points) for i in range(3))
                assert size[2] > 3 * size[1], f'Expected a thin battery strip: {where}'
            elif zone == 'dock_lamp':
                # Amber beacons must sit on a metal bracket.
                assert _frame_bvh(frames, objs, deps, module, ('gunmetal', 'steel_trim')).find_nearest(
                    center, .035)[0] is not None, f'Bare beacon: {where}'
            elif zone == 'viewport':
                pane = station_trim._bm_bvh(island)
                panes.append(pane)
                _audit_command_window(points, objs, deps, pane, rays)
                counts[zone] += 1
            else:
                assert zone in ('blue', 'gallery_lit'), f'Unframed emitter: {where}'
                frame = _frame_bvh(frames, objs, deps, module, ('gunmetal',))
                island.normal_update()
                face = max(island.faces, key=lambda f: f.calc_area())
                n = face.normal.copy()
                assert abs(n.z) < .001, f'Nonvertical glass: {where}'
                # The thinnest axis must be behind the structural lip. Resolve its
                # sign from the shadow liner behind each pane, even on arm flanks.
                liner = _frame_bvh(frames, objs, deps, module, ('trim_recess',))
                if liner.ray_cast(center, n, .02)[0] is not None:
                    n.negate()
                assert liner.ray_cast(center, -n, .02)[0] is not None, f'No backing: {where}'
                u = up.cross(n).normalized()
                w, h, d = (max((p - center).dot(axis) for p in points) for axis in (u, up, n))
                assert d < min(w, h) * .25, f'Bare block: {where}'
                front = center + n * (d + .008)

                def bar(x, y, axis, reach):
                    hit = frame.ray_cast(front + u * x + up * y, axis, reach)[0]
                    assert hit is not None, f'Missing or shallow frame at ({x}, {y}): {where}'
                    return hit

                # Both jambs (or adjacent mullions), head and sill extend past
                # the glass. Trace just inside the pane to catch its two dividers.
                for sign in (-1, 1):
                    bar(sign * (w - .02), -.5 * h, sign * u, .045)
                    bar(-w + .03, sign * h, sign * up, .03)
                bar(-w + .03, -.5 * h, up, 1.35 * h)
                columns = 1
                if zone == 'gallery_lit':
                    # Measure the first divider's centre from its two sides.
                    # The pitch repeats across the unsplit glass island.
                    left = bar(-w + .015, -.5 * h, u, 2 * w - .03)
                    right = bar((left - front).dot(u) + .03, -.5 * h, -u, .031)
                    pitch = w + ((left + right) * .5 - front).dot(u)
                    columns = round(2 * w / pitch)
                    assert 3 <= columns <= 6 and abs(columns * pitch - 2*w) < .001, where
                pane = station_trim._bm_bvh(island)
                panes.append(pane)
                # Split bay lenses each span one column. Unsplit galleries
                # have a transom and 2 to 5 vertical bars, depending on width.
                for col in range(columns):
                    x = w * ((2 * col + 1) / columns - 1)
                    for y in (-.45, .65):
                        for dx in ((-.04, 0, .04) if zone == 'blue' else (0,)):
                            probe = front + u * (x + dx) + up * h * y
                            face = pane.ray_cast(probe, -n, .02)[0]
                            assert face is not None, f'No glass under opening: {where}'
                            # Check the full projection of the brow on galleries.
                            # Emergency markers also need a six-unit approach.
                            ray = (pane, face, n, 6.0 if zone == 'blue' else .20, where)
                            rays.append(ray)
                            if zone == 'blue':
                                marker_rays.append(ray)
                                if dx == 0 and y < 0:
                                    rays.extend((pane, face, direction, .20, where)
                                                for direction in station_trim._cone_dirs(n)[1:])
                counts[zone] += 1
            island.free()
        bm.free()
    assert counts['blue'] == (90 if label == 'station_T2' else 15), counts
    assert counts['viewport'] == int(label == 'station_T2'), counts
    assert counts['gallery_lit'] > 0, counts
    _clearance(solid, panes, rays)
    _blocked_pane_regression(solid, panes, marker_rays[0])
    counts.update(clear_rays=len(rays), blocked_fixture_rejected=True)
    return counts


def _frame_bvh(cache, objs, deps, module, zones):
    key = (module, zones)
    if key not in cache:
        parts = [o for o in objs if o['module'] == module and o['zone'] in zones]
        assert parts, f'Missing {zones} on {module}'
        cache[key] = _eval_bvh(parts, deps)[0]
    return cache[key]


def _audit_command_window(points, objs, deps, pane, rays):
    """The single curved command pane has radial depth and a continuous outer reveal."""
    parts = [o for o in objs if o['module'] == 'observation_window' and o['zone'] != 'viewport']
    frame, _ = _eval_bvh(parts, deps)
    radius = max(p.xy.length for p in points)
    lo, hi = min(p.z for p in points), max(p.z for p in points)
    start, end = min(math.atan2(p.y, p.x) for p in points), max(math.atan2(p.y, p.x) for p in points)

    def check(angle, z):
        n = Vector((math.cos(angle), math.sin(angle), 0))
        origin = n * (radius + .5) + Vector((0, 0, z))
        assert frame.ray_cast(origin, -n, .49)[0] is not None, 'Exposed curved command glazing'

    for a in (start - .025, end + .025):
        check(a, (lo + hi) / 2)
    for k in range(10):
        a = start + (end - start) * (k + .5) / 10
        n = Vector((math.cos(a), math.sin(a), 0))
        for fraction in (.34, .84):
            probe = n * (radius + .5) + Vector((0, 0, lo + fraction * (hi - lo)))
            face = pane.ray_cast(probe, -n, .6)[0]
            assert face is not None, 'Missing command window glass'
            rays.append((pane, face, n, .40, 'command window'))
        for z in (lo - .1, hi + .1, lo + .68 * (hi - lo)):
            check(a, z)
        if k:
            check(start + (end - start) * k / 10, (lo + hi) / 2)


def _audit_trim_geometry(label, base_objs, trim_objs, move_obj=None):
    deps = bpy.context.evaluated_depsgraph_get()
    base_bvh, base_tris = _eval_bvh(base_objs, deps)
    trim_bvh, trim_tris = _eval_bvh(trim_objs, deps)

    # 1. Zero BVH overlap against ALL baseline meshes.
    base_overlaps = base_bvh.overlap(trim_bvh)
    assert len(base_overlaps) == 0, f'{label}: {len(base_overlaps)} BVH overlaps between trim and baseline'

    # 2. Per-object & per-island watertightness, positive signed volume, and inter-island zero overlap.
    island_count = 0
    total_nm = 0
    total_zf = 0
    min_vol = float('inf')
    island_boxes = []
    inter_overlaps = 0

    for ob in trim_objs:
        ev = ob.evaluated_get(deps)
        me = ev.to_mesh()
        bm = bmesh.new()
        bm.from_mesh(me)
        bm.transform(ob.matrix_world)
        ev.to_mesh_clear()

        for sub in _split_islands(bm):
            island_count += 1
            nm, zf, vol = station_trim._bm_stats(sub)
            total_nm += nm
            total_zf += zf
            min_vol = min(min_vol, vol)
            assert nm == 0, f'{label}: non-manifold island in {ob.name} (nm={nm})'
            assert zf == 0, f'{label}: zero-area face in {ob.name} (zf={zf})'
            assert vol > 1e-9, f'{label}: non-positive signed volume in {ob.name} (vol={vol:.3e})'
            lo, hi = station_trim._bm_aabb(sub)
            sbvh = station_trim._bm_bvh(sub)
            for p_lo, p_hi, p_bvh in island_boxes:
                if (
                    lo.x <= p_hi.x and hi.x >= p_lo.x
                    and lo.y <= p_hi.y and hi.y >= p_lo.y
                    and lo.z <= p_hi.z and hi.z >= p_lo.z
                ):
                    if sbvh.overlap(p_bvh):
                        inter_overlaps += 1
            island_boxes.append((lo, hi, sbvh))
            sub.free()
        bm.free()

    assert inter_overlaps == 0, f'{label}: {inter_overlaps} inter-island trim BVH overlaps'

    windows = _audit_windows(label, base_objs + trim_objs, deps)
    # The legacy battery strips are inside hull compartments. Preserve their
    # independent no-new-trim proximity and cone check from the strip surface.
    batteries = [o for o in base_objs if o['zone'] == 'battery']
    strips, _ = _eval_bvh(batteries, deps)
    light_islands = [light for ob in batteries for light in station_trim._extract_mesh_islands(ob, deps)]
    blocked_rays = 0
    near_hits = 0
    for lc, lrad, ldir in light_islands:
        if trim_bvh.find_nearest(lc, lrad + 0.14)[0] is not None:
            near_hits += 1
        for rdir in station_trim._cone_dirs(ldir, 35.0):
            surface = strips.ray_cast(lc, rdir, lrad)[0]
            assert surface is not None, 'Missing battery strip face'
            if trim_bvh.ray_cast(surface, rdir, 6.0)[0] is not None:
                blocked_rays += 1
    assert near_hits == 0 and blocked_rays == 0, (
        f'{label}: light obstruction detected (near={near_hits}, blocked_rays={blocked_rays})'
    )

    # 4. Full 49-pose hanging radiator motion sweep against all trim.
    motion_overlaps = 0
    if move_obj is not None:
        move_objs = [o for o in base_objs if o.parent == move_obj]
        if move_objs:
            scene = bpy.context.scene
            for sec in range(0, int(D.MOTION['period']) + 1, 5):
                scene.frame_set(sec * scene.render.fps + 1)
                bpy.context.view_layer.update()
                d_eval = bpy.context.evaluated_depsgraph_get()
                mv_bvh, _ = _eval_bvh(move_objs, d_eval)
                motion_overlaps += len(mv_bvh.overlap(trim_bvh))
            scene.frame_set(1)
            bpy.context.view_layer.update()
    assert motion_overlaps == 0, f'{label}: {motion_overlaps} trim overlaps across 49 radiator motion poses'

    return dict(
        base_tris=base_tris,
        trim_tris=trim_tris,
        trim_objects=len(trim_objs),
        trim_islands=island_count,
        non_manifold=total_nm,
        zero_faces=total_zf,
        min_island_volume=min_vol,
        base_overlaps=len(base_overlaps),
        inter_trim_overlaps=inter_overlaps,
        motion_overlaps=motion_overlaps,
        recessed_windows=windows,
        lights_checked=windows['blue'] + len(light_islands),
        light_near_violations=near_hits,
        light_blocked_rays=blocked_rays,
    )


def _audit_docking(root, arms, details, collars):
    joints = {o.name: o.location for o in root.children if o.name.startswith('joint_arm_')}
    assert len(joints) == sum(a['modules'] for a in arms), 'Docking joint count drifted'
    for i, arm in enumerate(arms, 1):
        angle = math.radians(arm['angle'])
        for j in range(arm['modules']):
            r = arm['root'] + (arm['tip'] - arm['root']) * j / arm['modules']
            expected = Vector((r * math.cos(angle), r * math.sin(angle), arm['z']))
            key = f'joint_arm_{i}_{j}'
            assert (joints[key] - expected).length < 1e-5, f'Moved docking joint {key}'
    ports = [d for d in details if d['kind'] == 'docking_port']
    for i in range(1, collars + 1):
        assert sum(d['module'] == f'arm_{i}' for d in ports) == 12, f'Clamp loss on arm {i}'
    assert len(ports) == 12 * collars, 'Unexpected docking clamp count'
    return dict(joints=len(joints), clamps=len(ports))


def _audit_t2_contract(baseline_path):
    baseline = json.loads(baseline_path.read_text(encoding='utf-8'))

    root, move, objs, rows, details = review.build(repair_loose=True, sculpt_trim=True, neutral_palette=True)
    bpy.context.view_layer.update()

    base_objs = [o for o in objs if not o.get('is_sculpt_trim')]
    trim_objs = [o for o in objs if o.get('is_sculpt_trim')]
    stats = json.loads(root['trim_stats_json'])

    # Verify all required sculptural pillars placed.
    for pil in REQUIRED_T2_PILLARS:
        assert stats.get(pil, {}).get('placed', 0) > 0, f'Missing or zero-placement trim pillar: {pil}'

    # Verify unique (module, zone, inside, moving) keys and production.py zone coverage.
    seen_keys = set()
    prod_valid_zones = set(production.ZONE) | {'glazing', 'viewport', 'gallery_lit', 'blue', 'battery', 'dock_lamp'}
    for ob in objs:
        key = (ob['module'], ob['zone'], bool(ob['inside']), bool(ob.parent == move))
        assert key not in seen_keys, f'Duplicate (module, zone, inside, moving) key: {key}'
        seen_keys.add(key)
        assert ob['zone'] in stack.ZONES, f'Zone missing from stack.ZONES: {ob["zone"]}'
        assert ob['zone'] in prod_valid_zones, f'Zone unmapped in production.py: {ob["zone"]}'

    # Exact silhouette bounds & R247 scale parity with origin/main baseline.
    bb = review.bounds(objs)
    for k in ('min', 'max', 'size'):
        for i in range(3):
            diff = abs(bb[k][i] - baseline['kit_bounds'][k][i])
            assert diff <= 1e-4, f'Bounds drift on {k}[{i}]: got={bb[k][i]} base={baseline["kit_bounds"][k][i]}'

    sizing = contract()
    uniform_scale = sizing['range'][0] / max(bb['size'])
    assert abs(uniform_scale - baseline['uniform_scale']) <= 1e-6, (
        f'Uniform scale drift: got={uniform_scale} base={baseline["uniform_scale"]}'
    )

    # Exact structural contract parity (drums, ring, arms, towers, batteries, lights).
    assert D.DRUMS == baseline['drums'], 'DRUMS contract drifted'
    assert D.RING == baseline['ring'], 'RING contract drifted'
    assert D.ARMS == baseline['arms'], 'ARMS contract drifted'
    assert D.TOWERS == baseline['towers'], 'TOWERS contract drifted'
    assert [list(b) for b in D.BATTERIES] == baseline['batteries'], 'BATTERIES contract drifted'
    assert sum(c['count'] for c in D.LIGHT_CLUSTERS) == 90, 'Expected 90 marker lights'
    assert len(D.BATTERIES) == 5, 'Expected 5 battery strips'

    # Full geometry, island volume, BVH overlap, motion sweep & light visibility audit.
    geo = _audit_trim_geometry('station_T2', base_objs, trim_objs, move_obj=move)

    geo['docking'] = _audit_docking(root, baseline['arms'], details, 3)

    # Verify all 5 core damage breach apertures stay 100% open through combined shell + trim.
    deps = bpy.context.evaluated_depsgraph_get()
    trim_bvh, _ = _eval_bvh(trim_objs, deps)
    for deck, hole in list(D.BREACHES.items()) + [(8, (-70, 4.8))]:
        drum = D.DRUMS[deck]
        rad = drum['radius']
        ang = math.radians(hole[0])
        z = drum['bottom'] + drum['height'] * (0.8 if deck == 8 else 0.53)
        orig = Vector(((rad + 0.6) * math.cos(ang), (rad + 0.6) * math.sin(ang), z))
        direction = Vector((-math.cos(ang), -math.sin(ang), 0.0))
        assert trim_bvh.ray_cast(orig, direction, 1.1)[0] is None, f'Trim blocks breach on core_{deck + 1:02d}'

    # Export actual GLB roundtrip and verify check.py GLB invariants!
    root.scale = (uniform_scale,) * 3
    joints = dict(D.JOINTS, core=[z * uniform_scale for z in D.JOINTS['core']])
    root['joints_json'] = json.dumps(joints)
    bpy.context.view_layer.update()

    with tempfile.TemporaryDirectory(prefix='station_trim_glb_') as tmp:
        out = Path(tmp)
        review.export(root, move, objs, out)
        glb_path = out / 'station_T2_review.glb'
        glb = station_check.glb_json(glb_path)

        exported_root = next(n for n in glb['nodes'] if n.get('name') == D.CODE)
        assert json.loads(exported_root['extras']['joints_json']) == joints, 'Exported joints changed'

        # Single unbroken T2_viewport glazing shell.
        comps = station_check.pane_components(glb_path, glb)
        assert comps == 1, f'Expected 1 continuous T2_viewport shell, got {comps}'

        # Exact 90*12 blue and 5*12 battery light triangles.
        prims = [p for m in glb['meshes'] for p in m['primitives']]
        light_tris = {
            name: sum(
                glb['accessors'][p['indices']]['count'] // 3
                for p in prims
                if glb['materials'][p['material']]['name'] == name
            )
            for name in ('T2_blue', 'T2_battery')
        }
        assert light_tris == {'T2_blue': 90 * 12, 'T2_battery': 5 * 12}, f'Light tris drifted: {light_tris}'

        # Exported R247 span and upright tower axes.
        span = max(station_check.exported_bounds(glb))
        assert sizing['range'][0] - 0.002 <= span <= sizing['range'][1] + 0.002, f'GLB span out of R247 range: {span}'
        tilts = []
        for i in range(1, 6):
            nodes = [next(n for n in glb['nodes'] if n.get('name') == f'tower_axis_{i}_{end}') for end in ('base', 'tip')]
            axis = [nodes[1].get('translation', [0, 0, 0])[k] - nodes[0].get('translation', [0, 0, 0])[k] for k in range(3)]
            tilts.append(math.degrees(math.atan2(math.hypot(axis[0], axis[2]), abs(axis[1]))))
        assert max(tilts) <= 0.01, f'Tower axis tilted: {tilts}'

        # Animation target preserved.
        targets = {glb['nodes'][c['target']['node']]['name'] for a in glb.get('animations', []) for c in a['channels']}
        assert targets == {'T2_hanging_radiator'}, f'Animation targets drifted: {targets}'
        glb_tris = sum(glb['accessors'][p['indices']]['count'] // 3 for p in prims)
        assert glb_tris == geo['base_tris'] + geo['trim_tris'], (
            f'GLB tri mismatch: glb={glb_tris} scene={geo["base_tris"] + geo["trim_tris"]}'
        )
        geo['glb_tris'] = glb_tris
        geo['glb_span'] = round(span, 4)
        geo['viewport_shells'] = comps
        geo['light_tris'] = light_tris
        geo['tower_max_tilt_deg'] = round(max(tilts), 6)
        geo['pillars_placed'] = {k: v['placed'] for k, v in stats.items()}

    print('PASS station_T2 trim selftest:', json.dumps(geo, indent=2), flush=True)
    return geo


def _audit_outpost(baseline_path):
    arms = json.loads(baseline_path.read_text(encoding='utf-8'))['outpost_arms']
    assert outpost.ARMS == arms, 'Outpost docking arm contract drifted'
    # Compare bounds with sculpt_trim=False vs sculpt_trim=True.
    _, _, b_objs, _, _ = outpost.build(sculpt_trim=False, neutral_palette=False)
    bpy.context.view_layer.update()
    base_bb = review.bounds(b_objs)
    base_reach = outpost.plan_extent(b_objs)

    root, move, objs, _, details = outpost.build(sculpt_trim=True, neutral_palette=True)
    bpy.context.view_layer.update()
    after_bb = review.bounds(objs)
    after_reach = outpost.plan_extent(objs)

    assert abs(after_reach - base_reach) <= 1e-4, f'Outpost reach drifted: {after_reach} vs {base_reach}'
    for k in ('min', 'max'):
        for i in range(3):
            assert abs(after_bb[k][i] - base_bb[k][i]) <= 1e-4, f'Outpost bounds drifted on {k}[{i}]'

    base_objs = [o for o in objs if not o.get('is_sculpt_trim')]
    trim_objs = [o for o in objs if o.get('is_sculpt_trim')]
    assert len(trim_objs) >= 12, f'Expected >=12 outpost trim objects, got {len(trim_objs)}'
    geo = _audit_trim_geometry('station_outpost', base_objs, trim_objs, move_obj=None)
    geo['docking'] = _audit_docking(root, arms, details, 2)
    geo['plan_reach'] = round(after_reach, 4)
    print('PASS station_outpost trim selftest:', json.dumps(geo, indent=2), flush=True)
    return geo


def _audit_production_glb(path):
    """Read used GLB materials and every emission texel without the paint stack."""
    doc = station_check.glb_json(path)
    raw = path.read_bytes()
    offset = 28 + struct.unpack_from('<I', raw, 12)[0]

    def pixels(texture):
        image = doc['textures'][texture['index']]['source']
        view = doc['bufferViews'][doc['images'][image]['bufferView']]
        start = offset + view.get('byteOffset', 0)
        with Image.open(io.BytesIO(raw[start:start + view['byteLength']])) as im:
            return np.asarray(im.convert('RGB'))

    used = {p['material'] for mesh in doc['meshes'] for p in mesh['primitives']}
    mats = {doc['materials'][i]['name']: doc['materials'][i] for i in used}
    # Pin the sRGB values directly, independent of preview and production code.
    for zone, expected in dict(hgrey=(106, 108, 110), htrim=(76, 78, 80),
                               gunmetal=(58, 60, 63), trim_recess=(27, 29, 31)).items():
        mat = mats['T2_painted_' + zone]
        pbr = mat['pbrMetallicRoughness']
        assert pbr.get('baseColorFactor', [1]*4)[:3] == [1]*3
        median = np.median(pixels(pbr['baseColorTexture']).reshape(-1, 3), axis=0)
        assert np.allclose(median, expected, atol=2), f'{zone} is not slate: {median}'
    lights = {name for name, m in mats.items() if 'emissiveTexture' in m}
    assert {'T2_marker_lens', 'T2_gallery_pane', 'T2_battery_strip'} <= lights
    if path.stem != 'station_outpost':
        assert {'T2_glass_lit', 'T2_glass_dark'} <= lights
    for name in lights:
        mat = mats[name]
        r, g, b = pixels(mat['emissiveTexture']).transpose(2, 0, 1)
        assert np.all(r >= g) and np.all(g >= b), f'Cold emission texture on {name}'
        factor = mat['emissiveFactor']
        assert factor[0] >= factor[1] >= factor[2] > 0, f'Cold emission factor on {name}'
        if name not in ('T2_battery_strip', 'T2_dock_beacon'):
            gain = mat.get('extensions', {}).get('KHR_materials_emissive_strength', {}).get('emissiveStrength', 1)
            assert .03 <= factor[0] * gain <= .721 and r.max() > g.max() > b.max() > 175, name
    print('PASS exported neutral materials', path.name, sorted(lights), flush=True)


def _audit_production_coupons():
    """Default standalone run exercises the real production shader and GLB writer."""
    with tempfile.TemporaryDirectory(prefix='station_finish_') as tmp:
        out = Path(tmp)
        size = production.RES
        try:
            production.RES = 64
            maps = {family: {key: production.PS.new_image('sample_' + family + key, 64,
                              key == 'albedo', (.5, .5, .5, 1)) for key in ('albedo', 'normal', 'orm')}
                    for family in production.finish.COUPONS}
            bpy.ops.object.select_all(action='DESELECT')
            samples = []
            for zone in ('plate', 'trim', 'gunmetal', 'trim_recess', 'blue', 'battery',
                         'viewport', 'gallery_lit', 'glazing', 'dock_lamp'):
                bpy.ops.mesh.primitive_cube_add(location=(len(samples) * 3, 0, 0))
                ob = bpy.context.object
                ob['module'], ob['zone'] = 'service_finger_coupon', zone
                ob.data.color_attributes.new(name='T2_geometry_wear', type='FLOAT_COLOR', domain='CORNER')
                samples.append(ob)
            production.paint_station(samples, maps, out)
            for ob in samples:
                ob.select_set(True)
            path = out / 'finish.glb'
            bpy.ops.export_scene.gltf(filepath=str(path), use_selection=True, export_format='GLB')
            _audit_production_glb(path)
        finally:
            production.RES = size


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--production', nargs=2, type=Path)
    args = parser.parse_args(sys.argv[sys.argv.index('--')+1:] if '--' in sys.argv else [])
    _audit_neutral_palette()
    baseline_path = HERE / 'trim_main_baseline.json'
    assert baseline_path.is_file(), f'Missing pinned origin/main baseline: {baseline_path}'
    t2_report = _audit_t2_contract(baseline_path)
    outpost_report = _audit_outpost(baseline_path)
    if args.production:
        _audit_production_glb(args.production[0] / 'station_T2.glb')
        _audit_production_glb(args.production[1] / 'station_outpost.glb')
    else:
        _audit_production_coupons()
    print('ALL STATION 3D TRIM SELFTESTS PASSED', flush=True)
    return {'station_T2': t2_report, 'station_outpost': outpost_report}


if __name__ == '__main__':
    main()
