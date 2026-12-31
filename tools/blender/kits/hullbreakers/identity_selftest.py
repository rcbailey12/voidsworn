"""CPU Blender check for the five Ashfall V3 sheets, including an isolated origin/main build.

Run from the repo root with PC_GPU_MODE=none:
    blender -b --threads 4 --python-exit-code 1 -P tools/blender/kits/hullbreakers/identity_selftest.py
"""
import hashlib
import os
import importlib.util
import io
import json
import math
import runpy
import subprocess
import sys
import tarfile
import tempfile
from pathlib import Path
from types import SimpleNamespace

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


def _check_manifold_faces_and_volume(obj):
    """Return (n_faces, non_manifold, zero_faces, finite, n_islands, neg_vol_islands)."""
    bm = bmesh.new()
    bm.from_mesh(obj.data)
    non_manifold = sum(1 for e in bm.edges if not e.is_manifold)
    zero_faces = sum(1 for f in bm.faces if f.calc_area() < 1e-9)
    n_faces = len(bm.faces)
    # Flood-fill connected islands and check signed volume of every island
    seen = set()
    n_islands = 0
    neg_vol = 0
    for f in bm.faces:
        if f.index in seen:
            continue
        n_islands += 1
        stack_f = [f]
        comp = []
        seen.add(f.index)
        while stack_f:
            cur = stack_f.pop()
            comp.append(cur)
            for e in cur.edges:
                for lf in e.link_faces:
                    if lf.index not in seen:
                        seen.add(lf.index)
                        stack_f.append(lf)
        # Signed volume via divergence theorem over triangulated island faces
        vol6 = 0.0
        for cf in comp:
            vs = [v.co for v in cf.verts]
            v0 = vs[0]
            for k in range(1, len(vs) - 1):
                vol6 += v0.dot(vs[k].cross(vs[k + 1]))
        if vol6 <= 0.0:
            neg_vol += 1
    bm.free()
    finite = all(math.isfinite(c) for v in obj.data.vertices for c in v.co)
    return n_faces, non_manifold, zero_faces, finite, n_islands, neg_vol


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


# Sheet number, game code and number of independent running lamp assemblies.
FLEET = {18: ('C13s_23', 5), 19: ('C14s_23', 7), 17: ('C15s_23', 12),
         20: ('C16s_23', 8), 16: ('C19_51', 14)}


def _build(number):
    import variants
    code = f'corsair_A{number}'
    ship = _load(code, SHEETS / 'ships' / (code + '.py'))
    config = json.loads((RECIPE / 'ships' / (code + '.json')).read_bytes())
    assert config['game_code'] == FLEET[number][0]
    bpy.ops.wm.read_factory_settings(use_empty=True)
    return ship, variants.build(ship), config


def _fit(K, ship):
    import clash
    with tempfile.TemporaryDirectory(prefix='ashfall_fit_') as tmp:
        return clash.run(K, tmp, ship.CODE, ship.LENGTH, verbose=False)


def _export_frames(number):
    """Run stage 7 last (it joins meshes). Use its full precision frames, not the rounded JSON report."""
    argv, paths = sys.argv, sys.path[:]
    with tempfile.TemporaryDirectory(prefix='ashfall_export_') as tmp:
        try:
            ship = RECIPE / 'ships' / f'corsair_A{number}.json'
            sys.argv = [bpy.app.binary_path, '--', str(ship), tmp, 'unbaked=1']
            export = runpy.run_path(str(RECIPE / 'export7.py'), run_name='__main__')
        finally:
            sys.argv = argv
            sys.path[:] = paths
        assert (Path(tmp) / 'export_status.txt').read_text().startswith('WRITTEN ' + FLEET[number][0])
        frames = {h['name']: {key: list(h[key]) for key in ('p', 'fwd', 'up')} for h in export['HPS']}
        assert len(frames) == len(export['HPS']) == sum(export['counts'].values()) > 0
        return frames


def _snapshot(number, K, rec, fit):
    """Compare the exported coordinates and full seam paths without rounding."""
    sc = bpy.context.scene
    seams = [list(sc['r209_t_lines']), json.loads(sc['r209_t_paths']), json.loads(sc['r209_l_lines'])]
    data = dict(points=K.points, slots=rec['slots'], seams=seams,
                features=[(f['id'], f['kind'], list(f['pos'])) for f in K.features
                          if f['kind'] in ('gun', 'launcher', 'engine', 'thruster', 'lamp', 'dish',
                                           'antenna', 'hatch', 'vent')],
                exported=[json.loads(sc[key]) for key in ('r209_hp', 'r209_guns', 'r209_points')],
                clearance={key: fit['counts'][key] for key in ('ARC', 'SWEEP', 'SENSOR')})
    if number == 18 and getattr(K, 'interior_kit_off', False):
        data['sheet_variant'] = 'c13_hybrid'
    elif number == 19 and getattr(K, 'interior_kit_off', False):
        data['sheet_variant'] = 'c14_hybrid'
    snapshot = json.loads(json.dumps(data, default=list, allow_nan=False))
    snapshot['projected'] = _export_frames(number)
    return snapshot


def _write_baseline(path):
    import contract
    stack = _load('hullbreakers_stack_base', HERE / 'stack.py')
    snapshots = {}
    for number in FLEET:
        ship, K, config = _build(number)
        base_rays = None
        if not getattr(ship, 'HYBRID_FILES', None):
            _, _, base_rays, _ = _verify_all_emissive_light_rays(K, stack)
        fit = _fit(K, ship)
        snap = _snapshot(number, K, contract.to_recipe(K, config), fit)
        if base_rays is not None:
            snap['light_rays'] = base_rays
        snapshots[ship.CODE] = snap
        print('[MAIN]', ship.CODE, fit['counts'], flush=True)
    path.write_text(json.dumps(snapshots), encoding='utf-8')


def _main_baseline():
    """Run this test driver against only archived code, in a fresh Blender process."""
    commit = subprocess.check_output(['git', '-C', str(REPO), 'rev-parse', 'origin/main'], text=True).strip()
    print('[MAIN] isolated baseline', commit, flush=True)
    archive = subprocess.check_output(['git', '-C', str(REPO), 'archive', '--format=tar', commit,
                                       'tools/blender', 'tools/recipe', 'godot/rules', 'godot/render',
                                       'godot/fx/faction_looks.json'])
    with tempfile.TemporaryDirectory(prefix='ashfall_main_') as tmp:
        with tarfile.open(fileobj=io.BytesIO(archive), mode='r:') as tf:
            tf.extractall(tmp)
        driver = Path(tmp) / HERE.relative_to(REPO) / 'fleet_baseline_driver.py'
        driver.write_bytes(Path(__file__).read_bytes())
        output = Path(tmp) / 'baseline.json'
        env = dict(os.environ, PC_GPU_MODE='none')
        env.pop('PYTHONPATH', None)
        subprocess.run([bpy.app.binary_path, '-b', '--threads', '4', '--python-exit-code', '1',
                        '-P', str(driver), '--', '--baseline', str(output)], cwd=tmp, env=env, check=True)
        return json.loads(output.read_bytes())


CAGE_MAX = 0.40  # issue 3954: share of a running lamp's lens rays its own guard cage may stop


def _verify_all_emissive_light_rays(K, stack):
    """Explicit outward light-visibility ray check for EVERY emissive light mesh/face."""
    glow_mats = set(stack.GLOW) - {'glow', 'ember'}  # all exterior lights, lamps, slits, windows, floods
    all_mesh = [o for o in K.coll.objects if o.type == 'MESH' and len(o.data.polygons)]
    emissive_objs = sorted(
        [o for o in all_mesh if o.data.materials and o.data.materials[0] and o.data.materials[0].name in glow_mats],
        key=lambda o: o.name,
    )
    assert emissive_objs, 'no exterior emissive light objects found'

    blocker_bvhs = [(o.name, _bvh_for([o])) for o in all_mesh]

    mass_bvh = _bvh_for([o for o in all_mesh if o.get('mass')])
    # Map lamp ids L0..L6 to their expected outward flank normal from K.fitdata apertures
    lamp_dirs = {}
    for fd in K.fitdata:
        if fd.get('kind') == 'lamp' and fd.get('apertures'):
            lamp_dirs[fd['id']] = Vector(fd['apertures'][0]['dir']).normalized()

    def first_hit(orig, direction, max_d=0.60):
        best_d = 999.0
        best_name = None
        for bname, bvh in blocker_bvhs:
            hit, _, _, d = bvh.ray_cast(orig, direction, max_d)
            if hit is not None and d < best_d:
                best_d = d
                best_name = bname
        return best_name, best_d

    blocked = []
    caged = {}  # issue 3954: rays stopped only by the lamp's own dark-iron guard cage (<fid>_body_iron)
    tested_faces = 0
    tested_rays = 0
    per_obj_counts = {}

    for o in emissive_objs:
        mw = o.matrix_world
        nmw = mw.to_3x3().inverted_safe().transposed()
        fid = o.name.split('_')[0]
        is_side_lamp = o.get('part_kind') == 'lamp' and fid in lamp_dirs
        obj_faces = 0
        obj_rays = 0

        if is_side_lamp:
            n_axis = lamp_dirs[fid]
            for poly in o.data.polygons:
                n = (nmw @ poly.normal).normalized()
                # Check EVERY outward-facing dome face of every side running light (all front faces, skipping back cap & radial rim)
                if n.dot(n_axis) < 0.25:
                    continue
                c = mw @ poly.center
                obj_faces += 1
                tested_faces += 1
                # Fire BOTH exact face-normal ray AND lamp-axis outward ray!
                for rdir in (n, n_axis):
                    obj_rays += 1
                    tested_rays += 1
                    bname, bd = first_hit(c + rdir * 0.002, rdir)
                    if bname == fid + '_body_iron':
                        caged[o.name] = caged.get(o.name, 0) + 1
                    elif bname is not None:
                        blocked.append((o.name, poly.index, tuple(round(x, 3) for x in c), bname, round(bd, 4)))
            assert obj_faces >= 12, f'{o.name}: expected >= 12 outward dome faces, got {obj_faces}'
            # The cage is a thin guard, never a cover: at most CAGE_MAX of a lamp's rays may meet it.
            assert caged.get(o.name, 0) <= CAGE_MAX * obj_rays, (
                f'{o.name}: guard cage stops {caged.get(o.name, 0)}/{obj_rays} lens rays (cap {CAGE_MAX:.0%})')
        else:
            # Recessed planar lenses (hull_fs_slit_b brow lamps, hull_slits_slit_* salvaged slits, etc.)
            # Split into connected islands so each lens's true front emitting face is tested cleanly
            bm = bmesh.new()
            bm.from_mesh(o.data)
            bm.faces.ensure_lookup_table()
            seen = set()
            for f in bm.faces:
                if f.index in seen:
                    continue
                stack_f = [f]
                comp = []
                seen.add(f.index)
                while stack_f:
                    cur = stack_f.pop()
                    comp.append(cur)
                    for e in cur.edges:
                        for lf in e.link_faces:
                            if lf.index not in seen:
                                seen.add(lf.index)
                                stack_f.append(lf)
                # Find the outward-facing front emitting face(s) of this lens island:
                # largest faces pointing outward away from the base hull mass skin
                island_c = sum((mw @ cf.calc_center_median() for cf in comp), Vector()) / len(comp)
                mh, mn, _, _ = mass_bvh.find_nearest(island_c)
                out_hint = mn.normalized() if mn is not None else Vector((0.0, 1.0, 0.0))
                max_area = max(cf.calc_area() for cf in comp)
                front_faces = [
                    cf for cf in comp
                    if cf.calc_area() >= max_area * 0.45 and (nmw @ cf.normal).normalized().dot(out_hint) >= 0.65
                ]
                assert front_faces, f'{o.name}: lens island near {tuple(round(x, 2) for x in island_c)} has no outward front face'
                for cf in front_faces:
                    c = mw @ cf.calc_center_median()
                    n = (nmw @ cf.normal).normalized()
                    obj_faces += 1
                    tested_faces += 1
                    # Cast outward rays from center + inset vertex samples across the front face
                    pts_test = [c] + [c.lerp(mw @ v.co, 0.72) for v in cf.verts]
                    for pt in pts_test:
                        obj_rays += 1
                        tested_rays += 1
                        bname, bd = first_hit(pt + n * 0.002, n)
                        if bname is not None:
                            blocked.append((o.name, cf.index, tuple(round(x, 3) for x in pt), bname, round(bd, 4)))
            bm.free()

        per_obj_counts[o.name] = (obj_faces, obj_rays)

    assert not blocked, f'OUTWARD LIGHT-VISIBILITY CHECK FAILED ({len(blocked)} blocked rays): {blocked[:10]}'
    if caged:
        print(f'[SELFTEST] lamp guard cages: {sum(caged.values())} lens rays meet their own cage, '
              f'max {max(caged.values())} per lamp (cap {CAGE_MAX:.0%}); every other ray clear', flush=True)
    return len(emissive_objs), tested_faces, tested_rays, per_obj_counts


def _test_stacked_lenses():
    """Two disconnected lens faces share one mesh. Only the rear five rays must fail."""
    def planes(name, heights):
        mesh = bpy.data.meshes.new(name)
        verts = [(x, y, z) for z in heights for x, y in ((-1, -1), (1, -1), (1, 1), (-1, 1))]
        mesh.from_pydata(verts, [], [tuple(range(i, i + 4)) for i in range(0, len(verts), 4)])
        mesh.update()
        return bpy.data.objects.new(name, mesh)

    hull = planes('test_mass', [-0.1])
    hull['mass'] = True
    lenses = planes('test_lenses', [0.0, 0.1])
    mat = bpy.data.materials.new('test_glow')
    lenses.data.materials.append(mat)
    kit = SimpleNamespace(coll=SimpleNamespace(objects=[hull, lenses]), fitdata=[])
    try:
        _verify_all_emissive_light_rays(kit, SimpleNamespace(GLOW={mat.name}))
    except AssertionError as exc:
        if 'OUTWARD LIGHT-VISIBILITY CHECK FAILED (5 blocked rays)' not in str(exc):
            raise
    else:
        raise AssertionError('front lens in the same mesh failed to block the rear lens')
    finally:
        for obj in (hull, lenses):
            mesh = obj.data
            bpy.data.objects.remove(obj)
            bpy.data.meshes.remove(mesh)
        bpy.data.materials.remove(mat)
    print('PASS stacked lenses: 5 rear rays blocked in the same mesh', flush=True)


def _check_ship(number, baseline):
    stack = _load('hullbreakers_stack_test', HERE / 'stack.py')
    code, lamp_count = FLEET[number]
    import contract
    import plumbing as PB
    import weapon_match

    # 1. Verify stack zones, #1684 relief preservation, and slit_b brightness cap
    for z in ('brass_strap', 'iron_weld', 'iron_edge', 'slit_frame'):
        assert z in stack.ZONES, f'missing stack zone {z}'
        assert z in stack.SURFACE_DUTIES, f'missing SURFACE_DUTIES entry {z}'
    assert stack.LAYERS['panel_relief'] >= 1.35, f'#1684 panel_relief regressed: {stack.LAYERS["panel_relief"]}'
    profile = stack.CONTRAST_PILOT
    for zone in ('brass_strap', 'iron_weld'):
        assert zone in profile['armour'] and zone in profile['part_armour'], zone
        lo, hi = profile['metal_bounds'][zone]
        assert .80 <= lo <= stack.ZONES[zone]['metal'] <= hi <= .95 and profile['plate_metal'] > 0, zone
    slit_b_bright = stack.slit_brightness('slit_b')
    assert slit_b_bright <= stack.SLITS['cap'], f'slit_b brightness {slit_b_bright:.3f} exceeds cap {stack.SLITS["cap"]}'

    ship, K, ship_json = _build(number)
    if number == 18 and getattr(ship, 'HYBRID_FILES', None):
        return _check_c13_hybrid(ship, K, ship_json, stack, baseline)
    if number == 19 and getattr(ship, 'HYBRID_FILES', None):
        return _check_c14_hybrid(ship, K, ship_json, stack, baseline)
    print('[SELFTEST]', code, ship.CODE, flush=True)
    rep = getattr(K, 'fs_report', {})
    summary = {k: v for k, v in rep.items() if k != 'lamp_lenses'}
    print('[SELFTEST] fs_report:', json.dumps(summary), flush=True)

    # Keep coverage on each sheet as detailed as the available bare bays allow.
    minimum = {18: (10, 4, 3, 3, 4, 120), 19: (8, 8, 5, 6, 6, 60), 17: (20, 45, 8, 5, 5, 700),
               20: (10, 20, 2, 4, 2, 250), 16: (15, 45, 8, 7, 16, 650)}[number]
    for family, count in zip(('rails', 'collars', 'hatches', 'markers', 'shackles', 'bolts'), minimum):
        assert rep.get(family, 0) >= count, f'{code}: too few {family}: {summary}'

    covered = set(stack.ZONES) | set(stack.GLOW)
    fs_objs = sorted([o for o in K.coll.objects if o.type == 'MESH' and o.name.startswith('hull_fs_')], key=lambda o: o.name)
    lamp_objs = sorted([o for o in K.coll.objects if o.type == 'MESH' and o.get('part_kind') == 'lamp'], key=lambda o: o.name)
    assert fs_objs, 'no hull_fs_* objects built'
    lamps = {fd['id'] for fd in K.fitdata if fd['kind'] == 'lamp' and fd.get('apertures')}
    assert len(lamps) == lamp_count, (code, lamps)
    assert {o.name.split('_')[0] for o in lamp_objs} == lamps
    for fid in lamps:
        parts = {o.name.split('_', 1)[1] for o in lamp_objs if o.name.startswith(fid + '_')}
        assert {'body_light', 'body_steel', 'body_iron', 'mount_iron', 'mount_dark', 'mount_steel'} <= parts, (fid, parts)

    fs_mats = set()
    fs_tris = 0
    total_tris = 0
    total_islands = 0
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
        n_faces, nm, zf, finite, n_isl, neg_v = _check_manifold_faces_and_volume(o)
        assert n_faces > 0, f'{o.name}: empty mesh'
        assert finite, f'{o.name}: non-finite vertex coordinate'
        assert nm == 0, f'{o.name}: non_manifold edges = {nm}'
        assert zf == 0, f'{o.name}: zero_faces = {zf}'
        assert neg_v == 0, f'{o.name}: negative-volume islands = {neg_v}/{n_isl}'
        total_islands += n_isl
        fs_tris += len(o.data.loop_triangles)

    lamp_islands = 0
    for o in lamp_objs:
        assert o.data.materials and o.data.materials[0] is not None, f'{o.name}: missing material'
        mname = o.data.materials[0].name
        assert mname in covered, f'{o.name}: material {mname!r} not covered by hullbreakers/stack.py'
        n_faces, nm, zf, finite, n_isl, neg_v = _check_manifold_faces_and_volume(o)
        lamp_islands += n_isl
        assert n_faces > 0 and finite and nm == 0 and zf == 0 and neg_v == 0, (
            f'{o.name}: bad lamp mesh faces={n_faces} nm={nm} zf={zf} neg_v={neg_v}'
        )

    for req_mat in ('brass_strap', 'iron_weld', 'iron', 'steel', 'dark', 'slit_b', 'iron_edge'):
        assert req_mat in fs_mats, f'missing expected trim material {req_mat} in {sorted(fs_mats)}'
    print(f'[SELFTEST] manifold & positive volume: {total_islands} hull_fs_* islands + {len(lamp_objs)} lamp meshes, non_manifold=0, zero_faces=0, neg_vol=0', flush=True)

    # 4. EXPLICIT ZERO-INTERPENETRATION CHECK against ALL existing patchwork plates, rivets, trophy slabs, slits, & parts
    non_fs = [o for o in K.coll.objects if o.type == 'MESH' and not o.name.startswith('hull_fs_')]
    plate_objs = [o for o in non_fs if o.get('grp') == 'hull' and not o.get('mass')]
    part_objs = [o for o in non_fs if o.get('grp') != 'hull']
    slit_objs = [o for o in plate_objs if 'slit' in o.name.lower()]
    assert plate_objs, 'expected existing patchwork plates'
    assert part_objs, 'expected existing non-hull parts'

    fs_bvh = _bvh_for(fs_objs)
    plate_bvh = _bvh_for(plate_objs)
    part_bvh = _bvh_for(part_objs)
    slit_bvh = _bvh_for(slit_objs)
    lamp_bvh = _bvh_for(lamp_objs)

    plate_hits = fs_bvh.overlap(plate_bvh) if plate_bvh else []
    part_hits = fs_bvh.overlap(part_bvh) if part_bvh else []
    slit_hits = fs_bvh.overlap(slit_bvh) if slit_bvh else []
    lamp_hits = fs_bvh.overlap(lamp_bvh) if lamp_bvh else []

    if plate_hits or part_hits or slit_hits or lamp_hits:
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

    # 5. EXPLICIT OUTWARD LIGHT-VISIBILITY RAY CHECK across EVERY emissive light mesh/face
    n_em, n_faces_tested, n_rays_tested, per_obj = _verify_all_emissive_light_rays(K, stack)
    for fid in lamps:
        assert per_obj.get(fid + '_body_light') == (25, 50), (fid, per_obj)
    assert per_obj['hull_fs_slit_b'][0] == rep['markers']
    if number == 20:
        assert all(per_obj.get(name) == (3, 15) for name in ('H1_mount_lamp', 'H2_mount_lamp'))
    if number == 19:
        assert n_rays_tested == 420, 'approved pilot lens coverage changed'
    print(
        f'[SELFTEST] outward light-visibility: {n_em} emissive light objects, '
        f'{n_faces_tested} outward emitting faces, {n_rays_tested} rays tested, 0 obstructions; detail={per_obj}',
        flush=True,
    )

    # 6. Run full clash.py check (CLASH, MOUNT, STRUT, DRESS, CROSS, ARC, SWEEP, EXHAUST, EXIT, LANE)
    fit = _fit(K, ship)
    counts = fit['counts']
    print('[SELFTEST] clash counts:', json.dumps(counts), flush=True)
    # SENSOR is compared to main in _snapshot. The approved A19 already has six sensor warnings.
    for chk in ('CLASH', 'MOUNT', 'STRUT', 'DRESS', 'CROSS', 'ARC', 'SWEEP', 'EXHAUST', 'EXIT', 'LANE'):
        if counts.get(chk, 0) != 0:
            bad = [c for c in fit['clashes'] if c['check'] == chk][:6]
            raise AssertionError(f'{chk} failed ({counts[chk]}): {bad}')

    # 7. Run weapon_match check
    wm, probs = weapon_match.run(K, K.game_ship)
    assert wm['result'] == 'PASS' and not probs, f'weapon_match failed: {wm} {probs}'

    # 8. Run contract.to_recipe + stage 4 plumbing.audit check (0 break-seam crosses)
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

    # 9. Exact origin/main hardpoint & break-line parity via isolated git archive
    expected = baseline[ship.CODE]
    # Check the original surface position before stage 7 joins the meshes. Moving
    # an anchor to a different clear spot must never hide an oversized bezel.
    if number in (19, 20):
        name, fid = {19: ('hp_breach_0', 'L1'), 20: ('hp_breach_4', 'L5')}[number]
        anchor = Vector(expected['projected'][name]['p'])
        lamp = _bvh_for([o for o in lamp_objs if o.name.startswith(fid + '_')])
        clearance = lamp.find_nearest(anchor)[3]
        print(f'[SELFTEST] {code} {name} to {fid} clearance={clearance:.8f}', flush=True)
        assert clearance >= .035, (code, name, fid, clearance)
    current = _snapshot(number, K, rec, fit)
    assert current['projected'].keys() == expected['projected'].keys(), f'{code}: exported hardpoint set changed'
    for name, frame in current['projected'].items():
        original = expected['projected'][name]
        assert frame == original, f'{code}: {name} drift vs origin/main: {frame} != {original}'
    for key, value in current.items():
        if key == 'projected':
            continue
        assert value == expected[key], f'{code}: {key} drift vs origin/main: {value} != {expected[key]}'
    if 'light_rays' in expected:
        assert n_rays_tested == expected['light_rays'], (
            f'{code}: light ray count drift vs origin/main: {n_rays_tested} != {expected["light_rays"]}')
    seam_hash = hashlib.sha256(json.dumps(current['seams']).encode()).hexdigest()
    print(f'PASS {code} {ship.CODE}: tris={total_tris} trim_tris={fs_tris} '
          f'positive_islands={total_islands + lamp_islands} neg_vol=0 non_manifold=0 zero_faces=0 '
          f'lamps={lamp_count} light_rays_clear={n_rays_tested}/{n_rays_tested} '
          f'BVH_overlaps=0 clash=0 break_crosses=0 ARC=0 SWEEP=0 weapon_match=PASS '
          f'projected_hardpoints={len(current["projected"])} hardpoint_parity=EXACT seam_sha256={seam_hash} contract=PASS audit=PASS', flush=True)
    return len(current['projected']), n_rays_tested


# Frozen landmark coordinates of the approved Wave 4B C13-HYBRID baseline, kept
# independent of candidate c13_hybrid/c13_contract.json so candidate drift can
# never flip the baseline classifier out of exact parity mode.
_C13_HYBRID_FROZEN_POINTS = {
    'hp_core': (-1.0, 0.0, -0.33),
    'hp_breach_0': (0.96506924, 1.076131405, 0.079999999),
    'hp_breach_1': (-0.649999985, -1.14697554, -0.050000001),
    'hp_breach_2': (-2.049999925, 0.87599989, -0.449999993),
    'hp_board_0': (-0.2000000035, 1.005882415, -0.289999995),
    'hp_board_1': (-0.2000000035, -1.00588261, -0.289999995),
    'hp_rcs_0': (0.620000005, 1.00800023, -0.3600000135),
    'hp_rcs_1': (0.620000005, -1.007999845, -0.3600000135),
    'hp_rcs_2': (-1.29999997, 0.98000012, -0.370000006),
    'hp_rcs_3': (-1.29999997, -0.98000012, -0.370000006),
}
_C13_FLANK_LAMP_DIRS = {
    'L0': (0.359, 0.9334, 0.0),
    'L1': (0.359, -0.9334, 0.0),
    'L2': (0.1513, 0.9885, 0.0),
    'L3': (0.1513, -0.9885, 0.0),
}
_C13_EXPECTED_MASSES = frozenset(('bow_shell', 'hull_core', 'tier_aft', 'tier_fore', 'tier_gun', 'tier_mast'))


def _is_c13_hybrid_baseline(expected):
    """Inspect expected (archived origin/main snapshot) alone, never candidate geometry."""
    if expected.get('sheet_variant') == 'c13_hybrid':
        return True
    if expected.get('sheet_variant') is not None:
        return False
    pts = {p['name']: tuple(p['pos']) for p in expected.get('points', ())}
    return set(_C13_HYBRID_FROZEN_POINTS) <= set(pts) and all(
        all(abs(a - b) < 1e-6 for a, b in zip(pts[name], want))
        for name, want in _C13_HYBRID_FROZEN_POINTS.items()
    )


def _check_c13_hybrid(ship, K, ship_json, stack, baseline):
    """Validate frozen Wave 4B C13-HYBRID corsair_A18 (C13s_23) without expecting deleted hull_fs_* meshes."""
    import contract
    import paint_stack as PS
    import plumbing as PB
    import weapon_match

    code, lamp_count = FLEET[18]
    c13_install = _load('c13_hybrid_install_test', SHEETS / 'ships' / 'c13_hybrid' / 'install.py')
    assert len(ship.HYBRID_FILES) == 6, f'{code}: unexpected HYBRID_FILES {ship.HYBRID_FILES}'
    assert getattr(K, 'interior_kit_off', False) is True, f'{code}: interior_kit_off must be True'

    ext_objs = sorted([o for o in K.coll.objects if o.type == 'MESH'], key=lambda o: o.name)
    in_objs = sorted([o for o in K.cin.objects if o.type == 'MESH'], key=lambda o: o.name)
    by_name = {o.name: o for o in ext_objs}
    assert len(ext_objs) == 87 and len(in_objs) == 59, f'{code}: expected (87, 59) meshes, got {(len(ext_objs), len(in_objs))}'
    assert not any(o.name.startswith('hull_fs_') for o in ext_objs), f'{code}: legacy hull_fs_* mesh returned'

    covered = set(stack.ZONES) | set(stack.GLOW)
    micro_keys = set(stack.MICRO_BY_ZONE)
    ext_tris = 0
    int_tris = 0
    total_islands = 0
    for o in ext_objs:
        assert o.data.materials and o.data.materials[0] is not None, f'{o.name}: missing material'
        mname = o.data.materials[0].name
        assert mname in covered, f'{o.name}: material {mname!r} not covered by hullbreakers/stack.py'
        assert mname in micro_keys, f'{o.name}: material {mname!r} missing from MICRO_BY_ZONE'
        assert 'UVMap' in o.data.uv_layers, f'{o.name}: missing UVMap'
        n_faces, nm, zf, finite, n_isl, neg_v = _check_manifold_faces_and_volume(o)
        assert n_faces > 0 and finite and nm == 0 and zf == 0 and neg_v == 0, (
            f'{o.name}: bad mesh faces={n_faces} finite={finite} nm={nm} zf={zf} neg_v={neg_v}'
        )
        o.data.calc_loop_triangles()
        ext_tris += len(o.data.loop_triangles)
        total_islands += n_isl
    for o in in_objs:
        o.data.calc_loop_triangles()
        int_tris += len(o.data.loop_triangles)
    assert (ext_tris, int_tris) == (160200, 92314), f'{code}: expected (160200, 92314) tris, got {(ext_tris, int_tris)}'

    hull_core = by_name.get('A18_hull_core_hull__soot')
    assert hull_core is not None, f'{code}: missing A18_hull_core_hull__soot'
    skin = hull_core.modifiers.get('shell')
    assert skin is not None and skin.type == 'SOLIDIFY', f'{code}: missing SOLIDIFY shell on hull_core'
    assert abs(skin.thickness - c13_install.WALL) < 1e-6 and skin.offset == -1.0 and skin.use_rim and skin.use_rim_only, (
        f'{code}: hull_core shell must be rim-only SOLIDIFY with WALL={c13_install.WALL}'
    )
    mass_names = {m['name'] for m in K.masses}
    assert mass_names == _C13_EXPECTED_MASSES, f'{code}: expected masses {sorted(_C13_EXPECTED_MASSES)}, got {sorted(mass_names)}'

    pivot = bpy.data.objects.get('T1_turret')
    assert pivot is not None, f'{code}: missing turret pivot T1_turret'
    turns = [o for o in ext_objs if o.get('grp') == 'T1' and o.get('role') == 'turn']
    assert len(turns) == 6 and all(o.parent == pivot and o.get('turret') == 1 for o in turns), (
        f'{code}: bad turret children for T1: {[o.name for o in turns]}'
    )

    prev_glow = set(PS.GLOW_ZONES)
    try:
        PS.GLOW_ZONES = set(stack.GLOW)
        _, _, glow_objs, split_in = PS.split(bpy.context.scene)
    finally:
        PS.GLOW_ZONES = prev_glow
    glow_tris = sum(len(o.data.loop_triangles) for o in glow_objs)
    expected_glow_names = {
        *(f'A18_E{i}_body_engine_{z}' for i in (1, 2, 3) for z in ('glow', 'ember')),
        *(f'A18_L{i}_body_lamp_light' for i in range(lamp_count)),
    }
    assert {o.name for o in glow_objs} == expected_glow_names, (
        f'{code}: glow object names drifted: {sorted(o.name for o in glow_objs)}'
    )
    assert len(glow_objs) == 11 and glow_tris == 1532, f'{code}: expected 11 glow objs / 1532 tris, got {len(glow_objs)} / {glow_tris}'
    assert all(len(o.data.loop_triangles) > 0 for o in glow_objs), f'{code}: dropped empty glow object'
    assert len(split_in) == len(in_objs), f'{code}: interior split mismatch'

    blocker_bvhs = [(o.name, _bvh_for([o])) for o in ext_objs]
    n_rays = 0
    blocked = []
    for fid in sorted(_C13_FLANK_LAMP_DIRS):
        lens = by_name.get(f'A18_{fid}_body_lamp_light')
        hood = by_name.get(f'A18_{fid}_body_lamp_iron')
        assert lens is not None and hood is not None, f'{code}: missing C13 lamp meshes for {fid}'
        assert lens.get('grp') == fid and lens.get('part_kind') == 'lamp', f'{code}: bad metadata on {lens.name}'
        out_dir = Vector(_C13_FLANK_LAMP_DIRS[fid]).normalized()
        mw = lens.matrix_world
        nmw = mw.to_3x3().inverted_safe().transposed()
        front = [p for p in lens.data.polygons if (nmw @ p.normal).normalized().dot(out_dir) > 0.9]
        assert len(front) == 2, f'{code}: expected 2 front lens triangles on {lens.name}, got {len(front)}'
        for poly in front:
            c = mw @ poly.center
            pts = [c] + [c.lerp(mw @ lens.data.vertices[vi].co, 0.72) for vi in poly.vertices]
            for pt in pts:
                n_rays += 1
                for bname, bvh in blocker_bvhs:
                    hit, _, _, dist = bvh.ray_cast(pt + out_dir * 0.002, out_dir, 0.60)
                    if hit is not None:
                        blocked.append((lens.name, poly.index, bname, round(dist, 4)))
                        break
    assert n_rays == 32 and not blocked, f'{code}: C13 flank lamp ray check failed (rays={n_rays}, blocked={blocked[:6]})'

    # L4 is the hooded brow landing light behind the foredeck ERA slab: verify mesh metadata,
    # 0 horizontal own-hood obstructions, >= 2/8 clear horizontal rays, and 5/8 clear at +20 deg elevation.
    l4_lens = by_name.get('A18_L4_body_lamp_light')
    l4_hood = by_name.get('A18_L4_body_lamp_iron')
    assert l4_lens is not None and l4_hood is not None, f'{code}: missing C13 brow lamp meshes for L4'
    assert l4_lens.get('grp') == 'L4' and l4_lens.get('part_kind') == 'lamp', f'{code}: bad metadata on {l4_lens.name}'
    mw4 = l4_lens.matrix_world
    nmw4 = mw4.to_3x3().inverted_safe().transposed()
    fwd4 = Vector((1.0, 0.0, 0.0))
    l4_front = [p for p in l4_lens.data.polygons if (nmw4 @ p.normal).normalized().dot(fwd4) > 0.9]
    assert len(l4_front) == 2, f'{code}: expected 2 front lens triangles on {l4_lens.name}, got {len(l4_front)}'
    elev4 = Vector((math.cos(math.radians(20.0)), 0.0, math.sin(math.radians(20.0)))).normalized()
    l4_clear_h, l4_clear_e, l4_bad_e = 0, 0, []
    for poly in l4_front:
        c = mw4 @ poly.center
        pts = [c] + [c.lerp(mw4 @ l4_lens.data.vertices[vi].co, 0.72) for vi in poly.vertices]
        for pt in pts:
            hit_h = next((bname for bname, bvh in blocker_bvhs if bvh.ray_cast(pt + fwd4 * 0.002, fwd4, 0.60)[0] is not None), None)
            assert hit_h != l4_hood.name, f'{code}: L4 horizontal ray blocked by own hood'
            l4_clear_h += int(hit_h is None)
            hit_e = next((bname for bname, bvh in blocker_bvhs if bvh.ray_cast(pt + elev4 * 0.002, elev4, 0.60)[0] is not None), None)
            if hit_e is None:
                l4_clear_e += 1
            elif hit_e != l4_hood.name:
                l4_bad_e.append((poly.index, hit_e))
    assert l4_clear_h >= 2 and l4_clear_e == 5 and not l4_bad_e, (
        f'{code}: L4 brow visibility failed (h={l4_clear_h}/8, elev={l4_clear_e}/8, bad={l4_bad_e})'
    )

    pts_by_name = {p['name']: tuple(p['pos']) for p in K.points}
    for pname, want in _C13_HYBRID_FROZEN_POINTS.items():
        got = pts_by_name.get(pname)
        assert got is not None and all(abs(a - b) < 1e-6 for a, b in zip(got, want)), f'{code}: point {pname} drift: {got} != {want}'

    # Run full clash.py check (CLASH, MOUNT, STRUT, DRESS, CROSS, ARC, SWEEP, EXHAUST, EXIT, LANE)
    fit = _fit(K, ship)
    counts = fit['counts']
    print('[SELFTEST] clash counts:', json.dumps(counts), flush=True)
    for chk in ('CLASH', 'MOUNT', 'STRUT', 'DRESS', 'CROSS', 'ARC', 'SWEEP', 'EXHAUST', 'EXIT', 'LANE'):
        if counts.get(chk, 0) != 0:
            bad = [c for c in fit['clashes'] if c['check'] == chk][:6]
            raise AssertionError(f'{chk} failed ({counts[chk]}): {bad}')

    wm, probs = weapon_match.run(K, K.game_ship)
    assert wm['result'] == 'PASS' and not probs, f'{code}: weapon_match failed: {wm} {probs}'

    rec = contract.to_recipe(K, ship_json)
    sc = bpy.context.scene
    objs = [o for o in sc.objects if o.type == 'MESH']
    hull = [o for o in objs if o.get('role') == 'hull']
    parts = [o for o in objs if o.get('role') not in ('hull', 'glow', 'interior')]
    guns = [(g[0], Vector(g[1]), Vector(g[2])) for g in json.loads(sc['r209_guns'])]
    t_paths = json.loads(sc.get('r209_t_paths', 'null')) or None
    l_lines = [tuple(v) for v in json.loads(sc.get('r209_l_lines', '[]'))]
    l_line = tuple(sc.get('r209_l_line', ()))
    au = PB.audit(hull, parts, guns, t_lines=tuple(sc['r209_t_lines']), l_line=l_line, t_paths=t_paths, l_lines=l_lines)
    assert not au['problems'] and not au['crossing_break_lines'], f'{code}: stage 4 audit failed: {au}'

    expected = baseline[ship.CODE]
    current = _snapshot(18, K, rec, fit)
    assert current['slots'] == expected['slots'], f'{code}: slots drift vs origin/main: {current["slots"]} != {expected["slots"]}'
    assert len(sc['r209_t_lines']) == 1, f'{code}: expected 1 transverse break line'
    assert current['projected'].keys() == expected['projected'].keys(), f'{code}: exported hardpoint set changed'
    hybrid_base = _is_c13_hybrid_baseline(expected)
    if hybrid_base:
        for name, frame in current['projected'].items():
            original = expected['projected'][name]
            assert frame == original, f'{code}: {name} drift vs origin/main: {frame} != {original}'
        for key, value in current.items():
            if key == 'projected':
                continue
            assert value == expected[key], f'{code}: {key} drift vs origin/main: {value} != {expected[key]}'
    parity_tag = 'EXACT' if hybrid_base else 'KEYS_PRE_HYBRID_BASE'
    seam_hash = hashlib.sha256(json.dumps(current['seams']).encode()).hexdigest()
    print(f'PASS {code} {ship.CODE} (C13-HYBRID): tris={ext_tris + int_tris} ({ext_tris}/{int_tris}) '
          f'glow_objs={len(glow_objs)} glow_tris={glow_tris} positive_islands={total_islands} '
          f'lamps={lamp_count} flank_rays_clear={n_rays}/{n_rays} l4_brow_elev={l4_clear_e}/8 '
          f'clash=0 ARC=0 SWEEP=0 weapon_match=PASS projected_hardpoints={len(current["projected"])} '
          f'hardpoint_parity={parity_tag} seam_sha256={seam_hash} contract=PASS audit=PASS', flush=True)
    return len(current['projected']), n_rays


# Frozen landmark coordinates of the approved Wave 4B C14-HYBRID baseline, kept
# independent of candidate c14_hybrid/install.py so candidate drift can never
# flip the baseline classifier out of exact parity mode.
_C14_HYBRID_FROZEN_POINTS = {
    'hp_breach_0': (2.062207, 1.137227, 0.046653),
    'hp_breach_1': (-0.061, -1.1732, -0.25),
    'hp_breach_2': (-1.15, 1.4833, -0.12),
    'hp_breach_3': (-3.0823, -1.2241, -0.0933),
    'hp_board_0': (0.0, 1.4936, -0.3),
    'hp_board_1': (-1.75, -1.1637, -0.36),
    'hp_core': (-0.6, 0.1, -0.36),
}


def _is_c14_hybrid_baseline(expected):
    """Inspect expected (archived origin/main snapshot) alone, never candidate geometry."""
    if expected.get('sheet_variant') == 'c14_hybrid':
        return True
    if expected.get('sheet_variant') is not None:
        return False
    pts = {p['name']: tuple(p['pos']) for p in expected.get('points', ())}
    return set(_C14_HYBRID_FROZEN_POINTS) <= set(pts) and all(
        all(abs(a - b) < 1e-6 for a, b in zip(pts[name], want))
        for name, want in _C14_HYBRID_FROZEN_POINTS.items()
    )


def _check_c14_hybrid(ship, K, ship_json, stack, baseline):
    """Validate frozen Wave 4B C14-HYBRID corsair_A19 (C14s_23) without expecting deleted hull_fs_* meshes."""
    import contract
    import paint_stack as PS
    import plumbing as PB
    import weapon_match

    code, lamp_count = FLEET[19]
    c14_install = _load('c14_hybrid_install_test', SHEETS / 'ships' / 'c14_hybrid' / 'install.py')
    assert len(ship.HYBRID_FILES) == 5, f'{code}: unexpected HYBRID_FILES {ship.HYBRID_FILES}'
    assert getattr(K, 'interior_kit_off', False) is True, f'{code}: interior_kit_off must be True'

    ext_objs = sorted([o for o in K.coll.objects if o.type == 'MESH'], key=lambda o: o.name)
    in_objs = sorted([o for o in K.cin.objects if o.type == 'MESH'], key=lambda o: o.name)
    by_name = {o.name: o for o in ext_objs}
    assert not any(o.name.startswith('hull_fs_') for o in ext_objs), f'{code}: legacy hull_fs_* mesh returned'

    covered = set(stack.ZONES) | set(stack.GLOW)
    micro_keys = set(stack.MICRO_BY_ZONE)
    ext_tris = 0
    int_tris = 0
    total_islands = 0
    for o in ext_objs:
        assert o.data.materials and o.data.materials[0] is not None, f'{o.name}: missing material'
        mname = o.data.materials[0].name
        assert mname in covered, f'{o.name}: material {mname!r} not covered by hullbreakers/stack.py'
        assert mname in micro_keys, f'{o.name}: material {mname!r} missing from MICRO_BY_ZONE'
        assert 'UVMap' in o.data.uv_layers, f'{o.name}: missing UVMap'
        n_faces, nm, zf, finite, n_isl, neg_v = _check_manifold_faces_and_volume(o)
        assert n_faces > 0 and finite and nm == 0 and zf == 0 and neg_v == 0, (
            f'{o.name}: bad mesh faces={n_faces} finite={finite} nm={nm} zf={zf} neg_v={neg_v}'
        )
        o.data.calc_loop_triangles()
        ext_tris += len(o.data.loop_triangles)
        total_islands += n_isl
    for o in in_objs:
        o.data.calc_loop_triangles()
        int_tris += len(o.data.loop_triangles)
    assert (ext_tris, int_tris) == (137412, 61428), f'{code}: expected (137412, 61428) tris, got {(ext_tris, int_tris)}'

    hull_core = by_name.get('A19_hull_hull_core_soot')
    assert hull_core is not None, f'{code}: missing A19_hull_hull_core_soot'
    skin = hull_core.modifiers.get('skin')
    assert skin is not None and skin.type == 'SOLIDIFY', f'{code}: missing SOLIDIFY skin on hull_core'
    assert abs(skin.thickness - c14_install.WALL) < 1e-6 and skin.offset == -1.0 and skin.use_rim and skin.use_rim_only, (
        f'{code}: hull_core skin must be rim-only SOLIDIFY with WALL={c14_install.WALL}'
    )
    assert len(K.masses) == len(c14_install.MASSES), f'{code}: expected {len(c14_install.MASSES)} masses, got {len(K.masses)}'

    for tid in ('S4', 'S5'):
        pivot = bpy.data.objects.get(tid + '_turret')
        assert pivot is not None, f'{code}: missing turret pivot {tid}_turret'
        turns = [o for o in ext_objs if o.get('grp') == tid and o.get('role') == 'turn']
        assert turns and all(o.parent == pivot and o.get('turret') == 1 for o in turns), f'{code}: bad turret children for {tid}'

    prev_glow = set(PS.GLOW_ZONES)
    try:
        PS.GLOW_ZONES = set(stack.GLOW)
        _, _, glow_objs, split_in = PS.split(bpy.context.scene)
    finally:
        PS.GLOW_ZONES = prev_glow
    glow_tris = sum(len(o.data.loop_triangles) for o in glow_objs)
    expected_glow_names = {
        *(f'A19_E{i}_throat_{z}_{z}' for i in (1, 2, 3) for z in ('glow', 'ember')),
        *(f'A19_L{i}_lens_light' for i in range(lamp_count)),
    }
    assert {o.name for o in glow_objs} == expected_glow_names, (
        f'{code}: glow object names drifted: {sorted(o.name for o in glow_objs)}'
    )
    assert len(glow_objs) == 13 and glow_tris == 2596, f'{code}: expected 13 glow objs / 2596 tris, got {len(glow_objs)} / {glow_tris}'
    assert all(len(o.data.loop_triangles) > 0 for o in glow_objs), f'{code}: dropped empty glow object'
    assert len(split_in) == len(in_objs), f'{code}: interior split mismatch'

    lamps = {fd['id'] for fd in K.fitdata if fd['kind'] == 'lamp' and fd.get('apertures')}
    assert len(lamps) == lamp_count, (code, lamps)
    blocker_bvhs = [(o.name, _bvh_for([o])) for o in ext_objs]
    n_rays = 0
    blocked = []
    for fid in sorted(lamps):
        lens = by_name.get(f'A19_{fid}_lens_light')
        hood = by_name.get(f'A19_{fid}_lamp_steel')
        assert lens is not None and hood is not None, f'{code}: missing C14 lamp meshes for {fid}'
        assert lens.get('grp') == fid and lens.get('part_kind') == 'lamp', f'{code}: bad metadata on {lens.name}'
        out_dir = Vector(c14_install.MOVED[fid][1]).normalized()
        mw = lens.matrix_world
        nmw = mw.to_3x3().inverted_safe().transposed()
        front = [p for p in lens.data.polygons if (nmw @ p.normal).normalized().dot(out_dir) > 0.9]
        assert len(front) == 2, f'{code}: expected 2 front lens triangles on {lens.name}, got {len(front)}'
        for poly in front:
            c = mw @ poly.center
            pts = [c] + [c.lerp(mw @ lens.data.vertices[vi].co, 0.72) for vi in poly.vertices]
            for pt in pts:
                n_rays += 1
                for bname, bvh in blocker_bvhs:
                    hit, _, _, dist = bvh.ray_cast(pt + out_dir * 0.002, out_dir, 0.60)
                    if hit is not None:
                        blocked.append((lens.name, poly.index, bname, round(dist, 4)))
                        break
    assert n_rays == 56 and not blocked, f'{code}: C14 lamp ray check failed (rays={n_rays}, blocked={blocked[:6]})'

    pts_by_name = {p['name']: tuple(p['pos']) for p in K.points}
    for pname, want in c14_install.POINTS.items():
        got = pts_by_name.get(pname)
        assert got is not None and all(abs(a - b) < 1e-6 for a, b in zip(got, want)), f'{code}: point {pname} drift: {got} != {want}'
    l1_bvh = _bvh_for([o for o in ext_objs if o.get('grp') == 'L1'])
    span_x = max(v.co.x for o in ext_objs for v in o.data.vertices) - min(v.co.x for o in ext_objs for v in o.data.vertices)
    l1_clear = l1_bvh.find_nearest(Vector(c14_install.POINTS['hp_breach_0']))[3] / span_x
    assert l1_clear >= 0.035, f'{code}: hp_breach_0 to L1 clearance {l1_clear:.6f} G < 0.035'

    # Run full clash.py check (CLASH, MOUNT, STRUT, DRESS, CROSS, ARC, SWEEP, EXHAUST, EXIT, LANE)
    fit = _fit(K, ship)
    counts = fit['counts']
    print('[SELFTEST] clash counts:', json.dumps(counts), flush=True)
    for chk in ('CLASH', 'MOUNT', 'STRUT', 'DRESS', 'CROSS', 'ARC', 'SWEEP', 'EXHAUST', 'EXIT', 'LANE'):
        if counts.get(chk, 0) != 0:
            bad = [c for c in fit['clashes'] if c['check'] == chk][:6]
            raise AssertionError(f'{chk} failed ({counts[chk]}): {bad}')

    wm, probs = weapon_match.run(K, K.game_ship)
    assert wm['result'] == 'PASS' and not probs, f'{code}: weapon_match failed: {wm} {probs}'

    rec = contract.to_recipe(K, ship_json)
    sc = bpy.context.scene
    objs = [o for o in sc.objects if o.type == 'MESH']
    hull = [o for o in objs if o.get('role') == 'hull']
    parts = [o for o in objs if o.get('role') not in ('hull', 'glow', 'interior')]
    guns = [(g[0], Vector(g[1]), Vector(g[2])) for g in json.loads(sc['r209_guns'])]
    t_paths = json.loads(sc.get('r209_t_paths', 'null')) or None
    l_lines = [tuple(v) for v in json.loads(sc.get('r209_l_lines', '[]'))]
    l_line = tuple(sc.get('r209_l_line', ()))
    au = PB.audit(hull, parts, guns, t_lines=tuple(sc['r209_t_lines']), l_line=l_line, t_paths=t_paths, l_lines=l_lines)
    assert not au['problems'] and not au['crossing_break_lines'], f'{code}: stage 4 audit failed: {au}'

    expected = baseline[ship.CODE]
    current = _snapshot(19, K, rec, fit)
    assert current['slots'] == expected['slots'], f'{code}: slots drift vs origin/main: {current["slots"]} != {expected["slots"]}'
    assert len(sc['r209_t_lines']) == 2, f'{code}: expected 2 transverse break lines'
    assert current['projected'].keys() == expected['projected'].keys(), f'{code}: exported hardpoint set changed'
    hybrid_base = _is_c14_hybrid_baseline(expected)
    if hybrid_base:
        for name, frame in current['projected'].items():
            original = expected['projected'][name]
            assert frame == original, f'{code}: {name} drift vs origin/main: {frame} != {original}'
        for key, value in current.items():
            if key == 'projected':
                continue
            assert value == expected[key], f'{code}: {key} drift vs origin/main: {value} != {expected[key]}'
    parity_tag = 'EXACT' if hybrid_base else 'KEYS_PRE_HYBRID_BASE'
    seam_hash = hashlib.sha256(json.dumps(current['seams']).encode()).hexdigest()
    print(f'PASS {code} {ship.CODE} (C14-HYBRID): tris={ext_tris + int_tris} ({ext_tris}/{int_tris}) '
          f'glow_objs={len(glow_objs)} glow_tris={glow_tris} positive_islands={total_islands} '
          f'lamps={lamp_count} light_rays_clear={n_rays}/{n_rays} clash=0 ARC=0 SWEEP=0 weapon_match=PASS '
          f'projected_hardpoints={len(current["projected"])} hardpoint_parity={parity_tag} '
          f'seam_sha256={seam_hash} contract=PASS audit=PASS', flush=True)
    return len(current['projected']), n_rays


def main():
    import sheet_fixture_hash
    _test_stacked_lenses()
    baseline = _main_baseline()
    by_num = {number: _check_ship(number, baseline) for number in FLEET}
    frames = sum(f for f, _ in by_num.values())
    rays = sum(r for _, r in by_num.values())
    untouched_rays = sum(baseline[f'corsair_A{n}']['light_rays'] for n in (16, 17, 20))
    assert untouched_rays >= 1730, f'untouched Ashfall ray baseline unexpectedly low: {untouched_rays}'
    assert by_num[18][1] == 32 and by_num[19][1] == 56, f'hybrid lamp rays drifted: {by_num}'
    assert rays == untouched_rays + 32 + 56, f'fleet lamp ray coverage changed: {rays}'
    sheet_fixture_hash.check()
    print(f'PASS identity_selftest V3: all five Ashfall Hullbreakers, projected={frames} drift=0 '
          f'light_rays_clear={rays}/{rays}', flush=True)


if __name__ == '__main__':
    if '--baseline' in sys.argv:
        _write_baseline(Path(sys.argv[sys.argv.index('--baseline') + 1]))
    else:
        main()
