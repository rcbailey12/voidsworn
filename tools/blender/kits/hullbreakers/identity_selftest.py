"""Issue 2916 R2 selftest: Ashfall Hullbreakers Sunward-bar 3D trim kit on pilot ship C14s_23 (corsair_A19).

Run inside Blender CPU (--threads 4 --python-exit-code 1):
    blender -b --threads 4 --python-exit-code 1 -P tools/blender/kits/hullbreakers/identity_selftest.py
"""
import importlib.util
import json
import math
import os
import sys
import tempfile
from pathlib import Path

import bmesh
import bpy
from mathutils import Vector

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


def main():
    stack = _load('hullbreakers_stack_test', HERE / 'stack.py')
    ship = _load('corsair_A19_test', SHEETS / 'ships' / 'corsair_A19.py')
    import clash
    import contract
    import plumbing as PB
    import variants
    import weapon_match

    # 1. Verify stack zones and #1684 relief preservation + slit_b brightness cap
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
    print('[SELFTEST] fs_report:', json.dumps(rep), flush=True)

    # Confirm all 5 sculptural trim families built cleanly
    assert rep.get('collars', 0) >= 5, f'too few collars: {rep}'
    assert rep.get('buckles', 0) >= 4, f'too few tension buckles: {rep}'
    assert rep.get('rails', 0) >= 6, f'too few grab-rails/bumpers: {rep}'
    assert rep.get('shackles', 0) >= 6, f'too few tow shackles/cleats: {rep}'
    assert rep.get('conduits', 0) >= 3, f'too few conduit runs: {rep}'
    assert rep.get('markers', 0) >= 8, f'too few caged work lamps: {rep}'
    assert rep.get('repairs', 0) >= 10, f'too few bolted armor strips: {rep}'
    assert rep.get('scrapes', 0) >= 6, f'too few bare-iron wear strips: {rep}'
    assert rep.get('bolts', 0) >= 80, f'too few 3D hex bolts: {rep}'
    assert rep.get('welds', 0) >= 20, f'too few sculpted weld seams: {rep}'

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

    # 4. Run full clash.py check (CLASH, MOUNT, STRUT, DRESS, CROSS, ARC, SWEEP, EXHAUST, EXIT, LANE)
    with tempfile.TemporaryDirectory(prefix='ashfall_trim_selftest_') as tmp:
        fit = clash.run(K, tmp, ship.CODE, ship.LENGTH, verbose=False)
    counts = fit['counts']
    print('[SELFTEST] clash counts:', json.dumps(counts), flush=True)
    for chk in ('CLASH', 'MOUNT', 'STRUT', 'DRESS', 'CROSS', 'ARC', 'SWEEP', 'EXHAUST', 'EXIT', 'LANE'):
        if counts.get(chk, 0) != 0:
            bad = [c for c in fit['clashes'] if c['check'] == chk][:6]
            raise AssertionError(f'{chk} failed ({counts[chk]}): {bad}')

    # 5. Run weapon_match check
    wm, probs = weapon_match.run(K, K.game_ship)
    assert wm['result'] == 'PASS' and not probs, f'weapon_match failed: {wm} {probs}'

    # 6. Run contract.to_recipe + stage 4 plumbing.audit check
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
        f'PASS identity_selftest: C14s_23 ({total_tris} total tris, {fs_tris} trim tris across {len(fs_objs)} '
        f'watertight closed-manifold hull_fs_* meshes, non_manifold=0, zero_faces=0, '
        f'slit_b={slit_b_bright:.3f}<={stack.SLITS["cap"]}, clash=0, contract=PASS, audit=PASS)',
        flush=True,
    )


if __name__ == '__main__':
    main()
