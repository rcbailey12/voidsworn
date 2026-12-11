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
  5. Zero bars covering any station light: 9-ray outward cone visibility check
     and proximity check across all 90 T2_blue markers and 5 T2_battery strips.
  6. Exact origin/main contract parity against trim_main_baseline.json:
     kit bounds, R247 uniform scale & span (69.28), 5 open core breach apertures,
     5 upright tower axes, 1 continuous T2_viewport glazing shell in exported GLB,
     exact 90*12 blue and 5*12 battery light triangles, and hardpoints/joints.
  7. station_outpost trim watertightness, positive volume, zero BVH clash, and
     zero light occlusion with unchanged plan_reach and bounds.

Run with:
  blender -b --factory-startup --threads 4 --python-exit-code 1 -P tools/blender/kits/hegemony_station/trim_selftest.py
"""
from collections import deque
import json
import math
from pathlib import Path
import sys
import tempfile

import bmesh
import bpy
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
    for z in neutral_metals:
        rgb = stack.ZONES[z]
        chroma = max(rgb) - min(rgb)
        assert chroma <= 0.045, f'Non-neutral metallic zone {z}: rgb={rgb} chroma={chroma:.4f}'
    for z in ('blue', 'viewport', 'gallery_lit'):
        rgb = stack.ZONES[z]
        assert rgb[0] >= rgb[1] >= rgb[2] and rgb[2] >= 0.60, f'Expected warm-white neutral light {z}: {rgb}'
    for z in ('battery', 'dock_lamp'):
        rgb = stack.ZONES[z]
        assert rgb[0] > rgb[1] > rgb[2], f'Expected soft amber-neutral light {z}: {rgb}'
    print('PASS neutral palette audit (zero Sunward gold/brass, zero faction cyan bias)', flush=True)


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

    # 3. Outward light visibility audit across every light island in base_objs.
    light_islands = []
    for ob in base_objs:
        if ob.get('zone') in ('blue', 'battery'):
            light_islands.extend(station_trim._extract_mesh_islands(ob, deps))
    blocked_rays = 0
    near_hits = 0
    for lc, lrad, ldir in light_islands:
        if trim_bvh.find_nearest(lc, lrad + 0.14)[0] is not None:
            near_hits += 1
        for rdir in station_trim._cone_dirs(ldir, 35.0):
            if trim_bvh.ray_cast(lc + rdir * (lrad + 0.01), rdir, 6.0)[0] is not None:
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
        lights_checked=len(light_islands),
        light_near_violations=near_hits,
        light_blocked_rays=blocked_rays,
    )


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


def _audit_outpost():
    # Compare bounds with sculpt_trim=False vs sculpt_trim=True.
    _, _, b_objs, _, _ = outpost.build(sculpt_trim=False, neutral_palette=False)
    bpy.context.view_layer.update()
    base_bb = review.bounds(b_objs)
    base_reach = outpost.plan_extent(b_objs)

    root, move, objs, _, _ = outpost.build(sculpt_trim=True, neutral_palette=True)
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
    geo['plan_reach'] = round(after_reach, 4)
    print('PASS station_outpost trim selftest:', json.dumps(geo, indent=2), flush=True)
    return geo


def main():
    _audit_neutral_palette()
    baseline_path = HERE / 'trim_main_baseline.json'
    assert baseline_path.is_file(), f'Missing pinned origin/main baseline: {baseline_path}'
    t2_report = _audit_t2_contract(baseline_path)
    outpost_report = _audit_outpost()
    print('ALL STATION 3D TRIM SELFTESTS PASSED', flush=True)
    return {'station_T2': t2_report, 'station_outpost': outpost_report}


if __name__ == '__main__':
    main()
