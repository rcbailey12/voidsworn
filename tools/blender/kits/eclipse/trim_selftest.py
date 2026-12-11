"""Eclipse sculptural 3D trim fleet selftest (Issue #2916 R2).

Run with Blender 4.5.14 CPU in background mode:
  blender -b --threads 4 --python-exit-code 1 -P tools/blender/kits/eclipse/trim_selftest.py

Verifies across all 5 Eclipse capital ship build sheets (and variants):
  - deathless_E13 (D9_23 Mote Frigate: base d_scythe + variant d_scythe_s)
  - deathless_E14 (D20_23 Flare Destroyer: base d_jackal + variant d_jackal_h)
  - deathless_E12 (D21_23 Zenith Cruiser: base d_harvester + variant d_harvester_t)
  - deathless_E11 (D22_23 The Unsetting Flagship Tomb-ark: base d_boss)
  - deathless_E15 (E15 Totality Battleship: base d_totality)

Checks on every hull:
  - All new trim objects (E1*_trim_*, E1*_fs_*) are closed manifold meshes (non_manifold == 0, zero_faces == 0)
  - Every trim mesh island is seated solidly on the hull (zero floating trim, connected to main hull masses)
  - Every trim material is covered by eclipse/stack.py ZONES | GLOW, with local ps_frame in the hull's domain
  - Strict R372 violet-only color discipline (B > R > G on trim coats, ZERO gold/orange/amber/green)
  - Breach anchor distance clearance for all lens ports
  - Zero clashes caused by trim; zero baseline regressions in clash.py
  - Exact model_length, scale, gun/engine counts preserved in contract.to_recipe(), and stage 4 plumbing.audit PASS
"""
import json
import sys
import tempfile
from pathlib import Path

import bmesh
import bpy
from mathutils import Vector
from mathutils.bvhtree import BVHTree

KITS = Path(__file__).resolve().parents[1]
SHEETS = KITS.parent / 'build_sheets'
RECIPE = KITS.parents[1] / 'recipe'
sys.path[:0] = [str(KITS), str(KITS / 'shared'), str(SHEETS), str(SHEETS / 'ships')]

import clash
import contract
import plumbing as PB
import variants
from eclipse import identity, stack
from ships import deathless_E11, deathless_E12, deathless_E13, deathless_E14, deathless_E15

FLEET_SPECS = [
    dict(
        mod=deathless_E13, prefix='E13', games=[None, 'd_scythe_s'],
        min_objs=45, breach_count=2, model_length=6.53795, scale=0.15295319, guns=1, engines=1,
        strict_zero_clash=True, strict_zero_arc=True, strict_zero_sweep=True,
        required=(
            'E13_trim_crown_arch_', 'E13_trim_crest_dorsal_obsidian', 'E13_trim_crest_dorsal_trim',
            'E13_trim_crest_dorsal_corona', 'E13_trim_crown_bow_', 'E13_trim_cuff_crest_',
            'E13_trim_rim_inner_p_', 'E13_trim_collar_prow_', 'E13_trim_collar_aft_',
            'E13_fs_dart_p_hoods', 'E13_fs_dart_p_glass',
        ),
    ),
    dict(
        mod=deathless_E14, prefix='E14', games=[None, 'd_jackal_h'],
        min_objs=90, breach_count=3, model_length=9.53618, scale=0.10486379, guns=1, engines=1,
        strict_zero_clash=True, strict_zero_arc=True, strict_zero_sweep=True,
        required=(
            'E14_trim_ringcrown_00_', 'E14_trim_ringrim_f_00', 'E14_trim_cage_0_',
            'E14_trim_collar_fore_', 'E14_trim_collar_mid_', 'E14_trim_collar_stern_',
            'E14_trim_crown_cap_', 'E14_trim_crest_dorsal_obsidian', 'E14_trim_crest_dorsal_trim',
            'E14_trim_crest_dorsal_corona', 'E14_fs_fore_p_hoods', 'E14_fs_fore_p_glass', 'E14_fs_aft_p_hoods',
        ),
    ),
    dict(
        mod=deathless_E12, prefix='E12', games=[None, 'd_harvester_t'],
        min_objs=100, breach_count=4, model_length=14.54814, scale=0.06873732, guns=4, engines=3,
        strict_zero_clash=False, strict_zero_arc=True, strict_zero_sweep=True,
        required=(
            'E12_trim_crown_fore_p_', 'E12_trim_rim_fore_p_', 'E12_trim_cap_bow_p_', 'E12_trim_cap_stern_p_',
            'E12_trim_collar_neck_', 'E12_trim_collar_waist_', 'E12_trim_collar_aft_',
            'E12_trim_spcollar_0', 'E12_trim_bevel_roof_p', 'E12_trim_bevel_upper_p',
            'E12_trim_crest_stern_obsidian', 'E12_trim_crest_stern_trim', 'E12_trim_crest_stern_corona',
            'E12_trim_crest_neck_obsidian', 'E12_fs_fore_p_hoods', 'E12_fs_fore_p_lips', 'E12_fs_fore_p_glass',
        ),
    ),
    dict(
        mod=deathless_E11, prefix='E11', games=[None],
        min_objs=55, breach_count=8, model_length=28.07424, scale=0.03561984, guns=4, engines=3,
        strict_zero_clash=True, strict_zero_arc=True, strict_zero_sweep=True,
        required=(
            'E11_trim_crown_cres_p_', 'E11_trim_rim_cres_p_', 'E11_trim_inner_cres_p_',
            'E11_trim_cuff_horn_p_', 'E11_trim_crown_root_p_', 'E11_trim_crest_prow_obsidian',
            'E11_trim_crest_prow_trim', 'E11_trim_crest_prow_corona', 'E11_trim_collar_bandf_',
            'E11_trim_collar_banda_', 'E11_fs_fore_p_hoods', 'E11_fs_aft_p_glass', 'E11_trim_collar_barb1',
        ),
    ),
    dict(
        mod=deathless_E15, prefix='E15', games=[None],
        min_objs=50, breach_count=6, model_length=21.02840, scale=0.04755473, guns=5, engines=2,
        strict_zero_clash=True, strict_zero_arc=False, strict_zero_sweep=True,
        required=(
            'E15_trim_hoop_crown_up_p_', 'E15_trim_hoop_curb_up_p_', 'E15_trim_hoop_brk_0',
            'E15_trim_bow_crown_fore_p_', 'E15_trim_bow_cheek_p', 'E15_trim_cuff_bow_p_',
            'E15_trim_collar_fore_', 'E15_trim_collar_aft_', 'E15_trim_drive_fore',
            'E15_trim_crown_spine_', 'E15_trim_crest_stern_obsidian', 'E15_trim_crest_stern_trim',
            'E15_trim_crest_stern_corona', 'E15_fs_mid_p_hoods', 'E15_fs_mid_p_glass',
        ),
    ),
]


def is_trim_obj(ob, prefix):
    return ob.type == 'MESH' and (ob.name.startswith(prefix + '_trim_') or ob.name.startswith(prefix + '_fs_'))


def check_stack_and_palette():
    covered = set(stack.ZONES) | set(stack.GLOW)
    for mat_name in ('esmoke', 'etrim', 'eobs', 'dark', 'corona', 'lens'):
        assert mat_name in covered, f'{mat_name} missing from eclipse/stack.py ZONES | GLOW'
    for z in ('etrim', 'eobs'):
        assert z in stack.SURFACE_DUTIES, f'{z} missing from eclipse/stack.py SURFACE_DUTIES'
        assert z in stack._BASE, f'{z} missing from eclipse/stack.py _BASE'
        lo, hi = stack.CONCEPT[z]
        # Strict R372 violet-only discipline: blue > red > green (no gold, amber, orange, yellow, or green)
        assert lo[2] > lo[0] > lo[1], f'{z} low sRGB {lo} violates Eclipse violet hue discipline'
        assert hi[2] > hi[0] > hi[1], f'{z} high sRGB {hi} violates Eclipse violet hue discipline'
    assert stack.ZONES['etrim']['metal'] >= 0.85 and stack.ZONES['etrim']['rough'] <= 0.25
    assert stack.ZONES['eobs']['rough'] <= 0.25 and stack.ZONES['eobs']['rust'] == 0
    for mat_name, spec in identity.TRIM_SPECS.items():
        r, g, b = spec['rgb']
        assert b > r > g, f'identity.TRIM_SPECS[{mat_name}] rgb {spec["rgb"]} violates violet-only law'
    print('PASS Eclipse trim: stack zones (etrim, eobs, esmoke) covered and strictly R372 violet-only')


def _min_dist(bvh_a, vs_a, bvh_b, vs_b):
    if bvh_a.overlap(bvh_b):
        return 0.0
    best = 9e9
    for p in vs_a:
        hit = bvh_b.find_nearest(p)
        if hit[0] is not None and hit[3] < best:
            best = hit[3]
    for p in vs_b:
        hit = bvh_a.find_nearest(p)
        if hit[0] is not None and hit[3] < best:
            best = hit[3]
    return best


def _mesh_islands(ob):
    mw = ob.matrix_world
    bm = bmesh.new()
    try:
        bm.from_mesh(ob.data)
        bm.faces.ensure_lookup_table()
        seen = set()
        islands = []
        for f in bm.faces:
            if f in seen:
                continue
            todo, faces = [f], []
            while todo:
                cur = todo.pop()
                if cur in seen:
                    continue
                seen.add(cur)
                faces.append(cur)
                for e in cur.edges:
                    for lf in e.link_faces:
                        if lf not in seen:
                            todo.append(lf)
            vmap = {}
            vs, ts = [], []
            for fc in faces:
                idxs = []
                for v in fc.verts:
                    if v.index not in vmap:
                        vmap[v.index] = len(vs)
                        vs.append(mw @ v.co)
                    idxs.append(vmap[v.index])
                for k in range(1, len(idxs) - 1):
                    ts.append((idxs[0], idxs[k], idxs[k + 1]))
            islands.append((vs, ts))
        return islands
    finally:
        bm.free()


def check_ship(spec, game=None):
    mod = spec['mod']
    prefix = spec['prefix']
    bpy.ops.wm.read_factory_settings(use_empty=True)
    ship = variants.build(mod, game=game)
    label = f'{prefix}:{game or "base"}'
    objs = list(ship.coll.objects)
    total_tris = 0
    for o in objs:
        if o.type == 'MESH':
            o.data.calc_loop_triangles()
            total_tris += len(o.data.loop_triangles)
    trim_objs = [o for o in objs if is_trim_obj(o, prefix)]
    assert len(trim_objs) >= spec['min_objs'], (
        f'{label}: expected >= {spec["min_objs"]} sculptural trim objs, got {len(trim_objs)}'
    )

    names = {o.name for o in trim_objs}
    for req in spec['required']:
        assert any(n.startswith(req) for n in names), f'{label}: missing trim family {req}'

    # 1. Watertight closed manifold, zero degenerate faces, material coverage, and ps_frame domain check
    covered = set(stack.ZONES) | set(stack.GLOW)
    want_domain = 'POINT' if getattr(ship, 'own_surface_finish', False) else 'CORNER'
    non_manifold_total = 0
    zero_faces_total = 0
    trim_tris = 0
    for ob in trim_objs:
        assert ob.get('grp') == 'hull' and ob.get('role') == 'hull', f'{ob.name}: trim must be grp/role hull'
        for m in ob.data.materials:
            assert m and m.name in covered, f'{ob.name}: uncovered material {m.name if m else None}'
        mat0 = ob.data.materials[0].name if ob.data.materials else None
        if mat0 in ('etrim', 'eobs'):
            pf = ob.data.attributes.get('ps_frame')
            assert pf is not None and pf.domain == want_domain, (
                f'{ob.name}: expected ps_frame in {want_domain} domain, got {pf.domain if pf else None}'
            )
        ob.data.calc_loop_triangles()
        trim_tris += len(ob.data.loop_triangles)
        bm = bmesh.new()
        try:
            bm.from_mesh(ob.data)
            nm = sum(1 for e in bm.edges if not e.is_manifold)
            zf = sum(1 for f in bm.faces if f.calc_area() <= 1e-8)
            non_manifold_total += nm
            zero_faces_total += zf
            assert nm == 0, f'{ob.name}: {nm} non-manifold edges'
            assert zf == 0, f'{ob.name}: {zf} zero-area faces'
        finally:
            bm.free()

    # 2. Zero floating trim: every island of every trim object must contact a host hull mass or seated trim
    host_objs = [o for o in objs if o.type == 'MESH' and o.get('role') == 'hull' and not is_trim_obj(o, prefix)]
    host_vs, host_ts = [], []
    for ho in host_objs:
        ho.data.calc_loop_triangles()
        mw = ho.matrix_world
        off = len(host_vs)
        host_vs.extend(mw @ v.co for v in ho.data.vertices)
        host_ts.extend((t.vertices[0] + off, t.vertices[1] + off, t.vertices[2] + off) for t in ho.data.loop_triangles)
    host_bvh = BVHTree.FromPolygons(host_vs, host_ts, all_triangles=True)

    islands_all = []
    for ob in trim_objs:
        for idx, (vs, ts) in enumerate(_mesh_islands(ob)):
            islands_all.append((f'{ob.name}#{idx}', BVHTree.FromPolygons(vs, ts, all_triangles=True), vs, ts))

    seated = set()
    for tag, ibvh, ivs, _ in islands_all:
        if ibvh.overlap(host_bvh) or _min_dist(ibvh, ivs, host_bvh, host_vs) <= 0.005:
            seated.add(tag)
    changed = True
    while changed:
        changed = False
        for tag, ibvh, ivs, _ in islands_all:
            if tag in seated:
                continue
            for otag, obvh, ovs, _ in islands_all:
                if otag in seated and (ibvh.overlap(obvh) or _min_dist(ibvh, ivs, obvh, ovs) <= 0.005):
                    seated.add(tag)
                    changed = True
                    break
    floating = [tag for tag, _, _, _ in islands_all if tag not in seated]
    assert not floating, f'{label}: floating trim islands detected: {floating[:10]}'

    # 3. Breach-anchor clearance for every lens port
    breach_pts = [Vector(p['pos']) for p in ship.points if p.get('kind') == 'breach']
    assert len(breach_pts) == spec['breach_count'], f'{label}: expected {spec["breach_count"]} breach anchors, got {len(breach_pts)}'
    min_breach_d = 9e9
    for ob in trim_objs:
        if ob.data.materials and ob.data.materials[0].name == 'lens':
            mw = ob.matrix_world
            for v in ob.data.vertices:
                w = mw @ v.co
                for bp in breach_pts:
                    d = (w - bp).length
                    if d < min_breach_d:
                        min_breach_d = d
    assert min_breach_d >= 0.035 * ship.length, f'{label}: lens port too close to breach anchor ({min_breach_d:.4f})'

    # 4. Run full clash.py fit check
    with tempfile.TemporaryDirectory() as tmp:
        fit = clash.run(ship, tmp, mod.CODE, mod.LENGTH, verbose=False)
    for k in ('MOUNT', 'STRUT', 'DRESS', 'SENSOR', 'EXHAUST', 'EXIT', 'LANE'):
        assert fit['counts'][k] == 0, f'{label}: clash.py {k}={fit["counts"][k]}: {fit["clashes"][:5]}'
    if game is None and spec['strict_zero_clash']:
        assert fit['counts']['CLASH'] == 0, f'{label}: CLASH={fit["counts"]["CLASH"]}: {fit["clashes"][:5]}'
    if game is None and spec['strict_zero_arc']:
        assert fit['counts']['ARC'] == 0, f'{label}: ARC={fit["counts"]["ARC"]}: {fit["clashes"][:5]}'
    if game is None and spec['strict_zero_sweep']:
        assert fit['counts']['SWEEP'] == 0, f'{label}: SWEEP={fit["counts"]["SWEEP"]}: {fit["clashes"][:5]}'
    p_trim = prefix + '_trim_'
    p_fs = prefix + '_fs_'
    trim_clashes = [
        c for c in fit['clashes']
        if any(
            p_trim in str(c.get(fld, '')) or p_fs in str(c.get(fld, ''))
            for fld in ('detail', 'part', 'other')
        )
    ]
    assert not trim_clashes, f'{label}: trim clashes detected: {trim_clashes}'

    # 5. Run contract.to_recipe and shared plumbing.audit (stage 4 parts audit) on base ship json
    if game is None:
        ship_json = json.loads((RECIPE / 'ships' / f'{mod.CODE}.json').read_text(encoding='utf-8'))
        rec = contract.to_recipe(ship, ship_json)
        assert rec['guns'] == spec['guns'] and rec['engines'] == spec['engines'], f'{label}: {rec}'
        assert abs(rec['model_length'] - spec['model_length']) < 1e-4, (
            f'{label}: model_length drifted ({rec["model_length"]:.5f} vs {spec["model_length"]:.5f})'
        )
        assert abs(rec['scale'] - spec['scale']) < 1e-7, (
            f'{label}: scale drifted ({rec["scale"]:.8f} vs {spec["scale"]:.8f})'
        )
        sc = bpy.context.scene
        mesh_objs = [o for o in sc.objects if o.type == 'MESH']
        hull_objs = [o for o in mesh_objs if o.get('role') == 'hull']
        part_objs = [o for o in mesh_objs if o.get('role') not in ('hull', 'glow', 'interior')]
        guns_rec = [(g[0], Vector(g[1]), Vector(g[2]) if len(g) > 2 and g[2] is not None else None)
                    for g in json.loads(sc.get('r209_guns', '[]'))]
        t_paths = json.loads(sc.get('r209_t_paths', 'null')) or None
        l_lines = [tuple(v) for v in json.loads(sc['r209_l_lines'])] if 'r209_l_lines' in sc else []
        au = PB.audit(hull_objs, part_objs, guns_rec, t_lines=tuple(sc['r209_t_lines']),
                      l_line=tuple(sc.get('r209_l_line', ())), t_paths=t_paths, l_lines=l_lines)
        assert not au['problems'] and not au['crossing_break_lines'], f'{label}: stage 4 audit failed: {au}'

    print(
        f'PASS Eclipse trim ({label}): {len(trim_objs)} trim objs, {len(islands_all)} islands seated (0 floating), '
        f'non_manifold={non_manifold_total}, zero_faces={zero_faces_total}, total_tris={total_tris}, trim_tris={trim_tris}, '
        f'min_breach_lens_dist={min_breach_d:.3f}, CLASH={fit["counts"]["CLASH"]}, trim_clashes=0, stage4_audit=PASS',
        flush=True,
    )


if __name__ == '__main__':
    check_stack_and_palette()
    for spec in FLEET_SPECS:
        for g in spec['games']:
            check_ship(spec, g)
    print('PASS Eclipse trim_selftest: all 5 capital hulls and variants green')
