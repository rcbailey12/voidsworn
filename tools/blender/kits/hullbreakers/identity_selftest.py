"""Issue 2916 R2 V3 selftest: Ashfall Hullbreakers cohesive zero-clash 3D trim + unobstructed lights on C14s_23 (corsair_A19).

Verifies:
  1. Stack zone coverage, #1684 panel_relief preservation, and slit_b brightness cap (<= 0.32).
  2. All five cohesive V2/V3 trim families built cleanly (rails, structural bay ribs, hatches, unobstructed work lamps, shackles).
  3. Watertight closed-manifold geometry (non_manifold == 0, zero_faces == 0) AND zero negative-volume islands across
     every hull_fs_* mesh and every L0..L6 side running-light mesh.
  4. Explicit ZERO-INTERPENETRATION BVH clearance check against ALL existing patchwork plates, rivets, trophy slabs,
     salvaged slits, and ALL non-hull parts/light boxes (overlap pairs == 0).
  5. Explicit OUTWARD LIGHT-VISIBILITY RAY CHECK across EVERY emissive light mesh on C14s_23 (all 7 red side running
     lights L0..L6, all 8 brow work lamps hull_fs_slit_b, and all salvaged hull slits hull_slits_slit_*): asserts
     ZERO obstructions along every outward lens ray.
  6. Exact origin/main hardpoint, weapon, lamp-position, and break-line parity verified via isolated git archive.
  7. Full clash.py, weapon_match.py, contract.to_recipe, and Stage 4 plumbing.audit checks (0 break-seam crosses).

Run inside Blender CPU (--threads 4 --python-exit-code 1):
    blender -b --threads 4 --python-exit-code 1 -P tools/blender/kits/hullbreakers/identity_selftest.py
"""
import importlib.util
import io
import json
import math
import subprocess
import sys
import tarfile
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


def _extract_snapshot(K, rec):
    pts = [
        (p['kind'], p['name'], tuple(round(c, 5) for c in p['pos']), p.get('side', ''), p.get('section', ''))
        for p in sorted(K.points, key=lambda x: (x['kind'], x['name']))
    ]
    feats = [
        (f['id'], f['kind'], tuple(round(c, 5) for c in f['pos']))
        for f in sorted(K.features, key=lambda x: x['id'])
        if f.get('kind') in ('gun', 'launcher', 'engine', 'thruster', 'lamp', 'dish', 'antenna', 'hatch', 'vent')
    ]
    return dict(
        points=pts,
        features=feats,
        t_lines=[round(v, 5) for v in rec['t_lines']],
        slots=list(rec['slots']),
        guns=rec['guns'],
        engines=rec['engines'],
        muzzles=rec['muzzles'],
    )


def _baseline_snapshot_via_git_archive(ship_json):
    """Build origin/main's corsair_A19 from an isolated git archive into a temp directory for exact hardpoint parity."""
    import contract
    import variants

    rel_paths = [
        'tools/blender/build_sheets/ships/corsair_A19.py',
        'tools/blender/kits/hullbreakers/identity.py',
        'tools/blender/kits/hullbreakers/stack.py',
    ]
    tar_bytes = subprocess.check_output(
        ['git', '-C', str(REPO), 'archive', '--format=tar', 'origin/main', *rel_paths]
    )
    with tempfile.TemporaryDirectory(prefix='ashfall_main_archive_') as tmp:
        with tarfile.open(fileobj=io.BytesIO(tar_bytes), mode='r:') as tf:
            tf.extractall(tmp)
        tmp_p = Path(tmp)
        orig_id = _load('hullbreakers_identity_origin_main', tmp_p / rel_paths[1])
        # Execute archived corsair_A19.py with __file__ pointing at the repo path so plating.py resolves cleanly,
        # then bind its _identity reference to the archived origin/main identity.py.
        src = (tmp_p / rel_paths[0]).read_text(encoding='utf-8')
        import types
        orig_ship = types.ModuleType('corsair_A19_origin_main')
        orig_ship.__file__ = str(SHEETS / 'ships' / 'corsair_A19.py')
        exec(compile(src, 'origin/main:' + rel_paths[0], 'exec'), orig_ship.__dict__)
        orig_ship._identity = orig_id

        bpy.ops.wm.read_factory_settings(use_empty=True)
        K_base = variants.build(orig_ship)
        rec_base = contract.to_recipe(K_base, ship_json)
        return _extract_snapshot(K_base, rec_base)


def _verify_all_emissive_light_rays(K, stack):
    """Explicit outward light-visibility ray check for EVERY emissive light mesh/face on C14s_23."""
    glow_mats = set(stack.GLOW) - {'glow', 'ember'}  # all exterior lights, lamps, slits, windows, floods
    all_mesh = [o for o in K.coll.objects if o.type == 'MESH' and len(o.data.polygons)]
    emissive_objs = sorted(
        [o for o in all_mesh if o.data.materials and o.data.materials[0] and o.data.materials[0].name in glow_mats],
        key=lambda o: o.name,
    )
    assert emissive_objs, 'no exterior emissive light objects found on C14s_23'

    non_emissive = [o for o in all_mesh if o not in emissive_objs]
    blocker_bvhs = []
    for o in non_emissive:
        b = _bvh_for([o])
        if b is not None:
            blocker_bvhs.append((o.name, b))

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
                    bname, bd = first_hit(c + rdir * 0.002, rdir, 0.60)
                    if bname is not None:
                        blocked.append((o.name, poly.index, tuple(round(x, 3) for x in c), bname, round(bd, 4)))
            assert obj_faces >= 12, f'{o.name}: expected >= 12 outward dome faces, got {obj_faces}'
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
                        bname, bd = first_hit(pt + n * 0.002, n, 0.60)
                        if bname is not None:
                            blocked.append((o.name, cf.index, tuple(round(x, 3) for x in pt), bname, round(bd, 4)))
            bm.free()

        per_obj_counts[o.name] = (obj_faces, obj_rays)

    assert not blocked, f'OUTWARD LIGHT-VISIBILITY CHECK FAILED ({len(blocked)} blocked rays): {blocked[:10]}'
    return len(emissive_objs), tested_faces, tested_rays, per_obj_counts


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

    # 2. Build corsair_A19 (V3)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    K = variants.build(ship)
    rep = getattr(K, 'fs_report', {})
    summary = {k: v for k, v in rep.items() if k != 'lamp_lenses'}
    print('[SELFTEST] fs_report:', json.dumps(summary), flush=True)

    # Confirm all five cohesive trim families built cleanly
    assert rep.get('rails', 0) >= 8, f'too few shaped chine/gunwale rails: {summary}'
    assert rep.get('collars', 0) >= 8, f'too few flanged structural bay ribs: {summary}'
    assert rep.get('hatches', 0) >= 5, f'too few recessed bulkhead hatches: {summary}'
    assert rep.get('markers', 0) >= 6, f'too few unobstructed recessed work lamps: {summary}'
    assert rep.get('shackles', 0) >= 6, f'too few flush tow shackles/cleats: {summary}'
    assert rep.get('bolts', 0) >= 60, f'too few 3D hex bolts: {summary}'

    # 3. Watertight closed-manifold, zero-face, zero-negative-volume, and stack-coverage checks
    #    on ALL hull_fs_* trim meshes AND ALL V3 L0..L6 side running-light meshes
    covered = set(stack.ZONES) | set(stack.GLOW)
    fs_objs = sorted([o for o in K.coll.objects if o.type == 'MESH' and o.name.startswith('hull_fs_')], key=lambda o: o.name)
    lamp_objs = sorted([o for o in K.coll.objects if o.type == 'MESH' and o.get('part_kind') == 'lamp'], key=lambda o: o.name)
    assert fs_objs, 'no hull_fs_* objects built'
    assert len({o.name.split('_')[0] for o in lamp_objs}) == 7, f'expected 7 side running lamps L0..L6, got {len(lamp_objs)} meshes'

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

    for o in lamp_objs:
        assert o.data.materials and o.data.materials[0] is not None, f'{o.name}: missing material'
        mname = o.data.materials[0].name
        assert mname in covered, f'{o.name}: material {mname!r} not covered by hullbreakers/stack.py'
        n_faces, nm, zf, finite, n_isl, neg_v = _check_manifold_faces_and_volume(o)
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
    assert plate_objs, 'expected existing patchwork plates on corsair_A19'
    assert part_objs, 'expected existing non-hull parts on corsair_A19'

    fs_bvh = _bvh_for(fs_objs)
    plate_bvh = _bvh_for(plate_objs)
    part_bvh = _bvh_for(part_objs)
    slit_bvh = _bvh_for(slit_objs)
    lamp_bvh = _bvh_for(lamp_objs)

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

    # 5. EXPLICIT OUTWARD LIGHT-VISIBILITY RAY CHECK across EVERY emissive light mesh/face on C14s_23
    n_em, n_faces_tested, n_rays_tested, per_obj = _verify_all_emissive_light_rays(K, stack)
    print(
        f'[SELFTEST] outward light-visibility: {n_em} emissive light objects, '
        f'{n_faces_tested} outward emitting faces, {n_rays_tested} rays tested, 0 obstructions; detail={per_obj}',
        flush=True,
    )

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

    # 8. Run contract.to_recipe + stage 4 plumbing.audit check (0 break-seam crosses)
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

    # 9. Exact origin/main hardpoint & break-line parity via isolated git archive
    v3_snap = _extract_snapshot(K, rec)
    base_snap = _baseline_snapshot_via_git_archive(ship_json)
    assert v3_snap == base_snap, f'HARDPOINT PARITY DRIFT vs origin/main:\n  v3={v3_snap}\n  main={base_snap}'
    print(
        f'[SELFTEST] origin/main hardpoint parity (via isolated git archive): EXACT MATCH '
        f'({len(v3_snap["points"])} points, {len(v3_snap["features"])} key features, '
        f't_lines={v3_snap["t_lines"]}, slots={v3_snap["slots"]})',
        flush=True,
    )

    print(
        f'PASS identity_selftest v3: C14s_23 ({total_tris} total tris, {fs_tris} trim tris across {len(fs_objs)} '
        f'watertight closed-manifold hull_fs_* meshes, non_manifold=0, zero_faces=0, neg_vol=0, '
        f'plate_overlaps=0, part_overlaps=0, light_rays_clear={n_rays_tested}/{n_rays_tested} across {n_em} emissive lights, '
        f'slit_b={slit_b_bright:.3f}<={stack.SLITS["cap"]}, clash=0, break_crosses=0, hardpoint_parity=EXACT, contract=PASS, audit=PASS)',
        flush=True,
    )


if __name__ == '__main__':
    main()
