"""Issue 2916 R2 v2 selftest: Ashfall Hullbreakers cohesive zero-clash 3D trim kit on C14s_23 (corsair_A19).

Verifies:
  1. Stack zone coverage, #1684 panel_relief preservation, and slit_b brightness cap (<= 0.32).
  2. All five cohesive V2 trim families built cleanly (rails, structural bay ribs, hatches, unobstructed work lamps, shackles).
  3. Watertight closed-manifold geometry (non_manifold == 0, zero_faces == 0) across all hull_fs_* meshes.
  4. Explicit ZERO-INTERPENETRATION BVH clearance check against ALL existing patchwork plates, rivets, trophy slabs,
     salvaged slits, and ALL non-hull parts/light boxes (overlap pairs == 0).
  5. Explicit UNOBSTRUCTED WORK-LAMP LENS raycast check proving zero bars or geometry block any slit_b lens.
  6. Full clash.py, weapon_match.py, contract.to_recipe, and Stage 4 plumbing.audit checks.

Run inside Blender CPU (--threads 4 --python-exit-code 1):
    blender -b --threads 4 --python-exit-code 1 -P tools/blender/kits/hullbreakers/identity_selftest.py
"""
import importlib.util
import json
import math
import sys
import tempfile
from pathlib import Path

import bmesh
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

HERE = Path(__file__).resolve().parent
REPO = HERE.parents[3]
SHEETS = REPO / 'tools' / 'blender' / 'build_sheets'
SHARED = REPO / 'tools' / 'blender' / 'kits' / 'shared'
RECIPE = REPO / 'tools' / 'recipe'
R209 = REPO / 'tools' / 'blender' / 'r209'

for p in (RECIPE, SHARED, R209, SHEETS):
    if str(p) not in sys.path:
        sys.path.insert(0, str(p))


def _load(name, path):
    sp = importlib.util.spec_from_file_location(name, str(path))
    mod = importlib.util.module_from_spec(sp)
    sp.loader.exec_module(mod)
    return mod


def _check_manifold_and_faces(obj):
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    non_manifold = sum(1 for e in bm.edges if not e.is_manifold)
    zero_faces = sum(1 for f in bm.faces if f.calc_area() < 1e-9)
    n_faces = len(bm.faces)
    bm.free()
    finite = all(math.isfinite(c) for v in obj.data.vertices for c in v.co)
    return n_faces, non_manifold, zero_faces, finite


def _bvh_for(objs):
    verts, faces = [], []
    for o in objs:
        if o.type != 'MESH' or not len(o.data.polygons):
            continue
        off = len(verts)
        mw = o.matrix_world
        verts.extend(mw @ v.co for v in o.data.vertices)
        faces.extend(tuple(off + i for i in p.vertices) for p in o.data.polygons)
    return BVHTree.FromPolygons(verts, faces) if faces else None


def main():
    stack = _load('hullbreakers_stack_test', HERE / 'stack.py')
    ship = _load('corsair_A19_test', SHEETS / 'ships' / 'corsair_A19.py')
    import clash
    import contract
    import plumbing as PB
    import variants
    import weapon_match

    # 1. Verify stack zones, #1684 relief preservation, and slit_b brightness cap
    for z in ('brass_strap', 'iron_weld', 'iron_edge', 'slit_frame'):
        assert z in stack.ZONES, f'missing stack zone {z}'
        assert z in stack.SURFACE_DUTIES, f'missing SURFACE_DUTIES entry {z}'
    assert stack.LAYERS['panel_relief'] >= 1.35, f'#1684 panel_relief regressed: {stack.LAYERS["panel_relief"]}'
    assert stack.ZONES['brass_strap']['metal'] >= 0.85 and stack.ZONES['iron_weld']['metal'] >= 0.85
    slit_b_bright = stack.slit_brightness('slit_b')
    assert slit_b_bright <= stack.SLITS['cap'], f'slit_b brightness {slit_b_bright:.3f} exceeds cap {stack.SLITS["cap"]}'

    # 2. Build corsair_A19
    bpy.ops.wm.read_factory_settings(use_empty=True)
    K = variants.build(ship)
    rep = getattr(K, 'fs_report', {})
    summary = {k: v for k, v in rep.items() if k != 'lamp_lenses'}
    print('[SELFTEST] fs_report:', json.dumps(summary), flush=True)

    # Confirm all five cohesive V2 trim families built cleanly
    assert rep.get('rails', 0) >= 8, f'too few shaped chine/gunwale rails: {summary}'
    assert rep.get('collars', 0) >= 8, f'too few flanged structural bay ribs: {summary}'
    assert rep.get('hatches', 0) >= 5, f'too few recessed bulkhead hatches: {summary}'
    assert rep.get('markers', 0) >= 6, f'too few unobstructed recessed work lamps: {summary}'
    assert rep.get('shackles', 0) >= 6, f'too few flush tow shackles/cleats: {summary}'
    assert rep.get('bolts', 0) >= 60, f'too few 3D hex bolts: {summary}'

    # 3. Watertight closed-manifold, zero-face, stack-coverage, and brightness-law checks on ALL hull_fs_* meshes
    covered = set(stack.ZONES) | set(stack.GLOW)
    fs_objs = sorted([o for o in K.coll.objects if o.type == 'MESH' and o.name.startswith('hull_fs_')], key=lambda o: o.name)
    assert fs_objs, 'no hull_fs_* objects built'
    fs_mats = set()
    fs_tris = 0
    total_tris = 0
    for o in K.coll.objects:
        if o.type != 'MESH':
            continue
        o.data.calc_loop_triangles()
        total_tris += len(o.data.loop_triangles)
    for o in fs_objs:
        assert o.get('grp') == 'hull', f'{o.name}: expected grp=hull, got {o.get("grp")}'
        assert o.get('role') == 'hull', f'{o.name}: expected role=hull, got {o.get("role")}'
        assert o.data.materials and o.data.materials[0] is not None, f'{o.name}: missing material'
        mname = o.data.materials[0].name
        fs_mats.add(mname)
        assert mname in covered, f'{o.name}: material {mname!r} not covered by hullbreakers/stack.py'
        assert mname not in ('light', 'lamp', 'glow', 'ember'), f'{o.name}: forbidden bright light zone {mname!r}'
        n_faces, nm, zf, finite = _check_manifold_and_faces(o)
        assert n_faces > 0, f'{o.name}: empty mesh'
        assert finite, f'{o.name}: non-finite vertex coordinate'
        assert nm == 0, f'{o.name}: non_manifold edges = {nm}'
        assert zf == 0, f'{o.name}: zero_faces = {zf}'
        fs_tris += len(o.data.loop_triangles)
    for req_mat in ('brass_strap', 'iron_weld', 'iron', 'steel', 'dark', 'slit_b', 'iron_edge'):
        assert req_mat in fs_mats, f'missing expected trim material {req_mat} in {sorted(fs_mats)}'

    # 4. EXPLICIT ZERO-INTERPENETRATION CHECK against ALL existing patchwork plates, rivets, trophy slabs, slits, & parts
    non_fs = [o for o in K.coll.objects if o.type == 'MESH' and not o.name.startswith('hull_fs_')]
    plate_objs = [o for o in non_fs if o.get('grp') == 'hull' and not o.get('mass')]
    part_objs = [o for o in non_fs if o.get('grp') != 'hull']
    slit_objs = [o for o in plate_objs if 'slit' in o.name.lower()]
    lamp_part_objs = [o for o in part_objs if o.get('part_kind') == 'lamp']
    assert plate_objs, 'expected existing patchwork plates on corsair_A19'
    assert part_objs, 'expected existing non-hull parts on corsair_A19'

    fs_bvh = _bvh_for(fs_objs)
    plate_bvh = _bvh_for(plate_objs)
    part_bvh = _bvh_for(part_objs)
    slit_bvh = _bvh_for(slit_objs)
    lamp_bvh = _bvh_for(lamp_part_objs)

    plate_hits = fs_bvh.overlap(plate_bvh) if plate_bvh else []
    part_hits = fs_bvh.overlap(part_bvh) if part_bvh else []
    slit_hits = fs_bvh.overlap(slit_bvh) if slit_bvh else []
    lamp_hits = fs_bvh.overlap(lamp_bvh) if lamp_bvh else []

    if plate_hits or part_hits:
        bad = []
        for tgt in plate_objs + part_objs:
            tb = _bvh_for([tgt])
            if tb is None:
                continue
            ov = fs_bvh.overlap(tb)
            if ov:
                bad.append((tgt.name, len(ov)))
        raise AssertionError(
            f'ZERO-INTERPENETRATION FAILED: plate_overlaps={len(plate_hits)}, part_overlaps={len(part_hits)}, '
            f'slit_overlaps={len(slit_hits)}, lamp_overlaps={len(lamp_hits)}, offenders={bad[:12]}'
        )
    print(
        f'[SELFTEST] zero-interpenetration: plate_overlaps=0 ({len(plate_objs)} plate/rivet/trophy/slit meshes), '
        f'part_overlaps=0 ({len(part_objs)} part meshes), slit_overlaps=0, lamp_box_overlaps=0',
        flush=True,
    )

    # 5. EXPLICIT UNOBSTRUCTED WORK-LAMP LENS CHECK (zero bars or neighbor meshes crossing any slit_b lens normal!)
    lens_specs = rep.get('lamp_lenses', [])
    assert len(lens_specs) >= 6, f'missing lamp lens records: {len(lens_specs)}'
    blocker_bvh = _bvh_for([o for o in fs_objs if o.name != 'hull_fs_slit_b'] + plate_objs + part_objs)
    blocked = []
    for idx, (pos_t, nrm_t) in enumerate(lens_specs):
        p = Vector(pos_t)
        n = Vector(nrm_t).normalized()
        u = Vector((1.0, 0.0, 0.0)) - n * n.x
        if u.length < 0.2:
            u = Vector((0.0, 0.0, 1.0)) - n * n.z
        u.normalize()
        v = n.cross(u).normalized()
        # Probe center + 4 points across the front of the recessed lens face
        for du, dv in ((0.0, 0.0), (-0.035, 0.0), (0.035, 0.0), (0.0, -0.014), (0.0, 0.014)):
            orig = p + u * du + v * dv + n * 0.002
            hit, _, _, dist = blocker_bvh.ray_cast(orig, n, 0.35)
            if hit is not None:
                blocked.append((idx, pos_t, (du, dv), round(dist, 4)))
    assert not blocked, f'UNOBSTRUCTED LIGHT CHECK FAILED (geometry blocking slit_b lenses): {blocked[:8]}'
    print(f'[SELFTEST] unobstructed work lamps: {len(lens_specs)}/{len(lens_specs)} lenses 100% clear (0 blocking hits)', flush=True)

    # 6. Run full clash.py check (CLASH, MOUNT, STRUT, DRESS, CROSS, ARC, SWEEP, EXHAUST, EXIT, LANE)
    with tempfile.TemporaryDirectory(prefix='ashfall_trim_selftest_') as tmp:
        fit = clash.run(K, tmp, ship.CODE, ship.LENGTH, verbose=False)
    counts = fit['counts']
    print('[SELFTEST] clash counts:', json.dumps(counts), flush=True)
    for chk in ('CLASH', 'MOUNT', 'STRUT', 'DRESS', 'CROSS', 'ARC', 'SWEEP', 'EXHAUST', 'EXIT', 'LANE'):
        if counts.get(chk, 0) != 0:
            bad = [c for c in fit['clashes'] if c['check'] == chk][:6]
            raise AssertionError(f'{chk} failed ({counts[chk]}): {bad}')

    # 7. Run weapon_match check
    wm, probs = weapon_match.run(K, K.game_ship)
    assert wm['result'] == 'PASS' and not probs, f'weapon_match failed: {wm} {probs}'

    # 8. Run contract.to_recipe + stage 4 plumbing.audit check
    ship_json = json.loads((RECIPE / 'ships' / 'corsair_A19.json').read_text(encoding='utf-8'))
    rec = contract.to_recipe(K, ship_json)
    print('[SELFTEST] contract:', json.dumps(rec), flush=True)
    sc = bpy.context.scene
    objs = [o for o in sc.objects if o.type == 'MESH']
    hull = [o for o in objs if o.get('role') == 'hull']
    parts = [o for o in objs if o.get('role') not in ('hull', 'glow', 'interior')]
    guns = [(g[0], Vector(g[1]), Vector(g[2])) for g in json.loads(sc['r209_guns'])]
    t_paths = json.loads(sc.get('r209_t_paths', 'null')) or None
    l_lines = [tuple(v) for v in json.loads(sc.get('r209_l_lines', '[]'))]
    l_line = tuple(sc.get('r209_l_line', ()))
    au = PB.audit(hull, parts, guns, t_lines=tuple(sc['r209_t_lines']), l_line=l_line, t_paths=t_paths, l_lines=l_lines)
    assert not au['problems'], f'stage 4 audit problems: {au["problems"]}'
    assert not au['crossing_break_lines'], f'stage 4 audit machines crossing break lines: {au["crossing_break_lines"]}'

    print(
        f'PASS identity_selftest v2: C14s_23 ({total_tris} total tris, {fs_tris} trim tris across {len(fs_objs)} '
        f'watertight closed-manifold hull_fs_* meshes, non_manifold=0, zero_faces=0, '
        f'plate_overlaps=0, part_overlaps=0, unobstructed_lamps={len(lens_specs)}, '
        f'slit_b={slit_b_bright:.3f}<={stack.SLITS["cap"]}, clash=0, contract=PASS, audit=PASS)',
        flush=True,
    )


if __name__ == '__main__':
    main()
