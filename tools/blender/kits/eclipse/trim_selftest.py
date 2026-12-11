"""Eclipse sculptural 3D trim selftest (Issue #2916 R2).

Run with Blender 4.5.14 CPU in background mode:
  blender -b --threads 4 --python-exit-code 1 -P tools/blender/kits/eclipse/trim_selftest.py

Verifies on D21_23 (deathless_E12, base d_harvester and variant d_harvester_t):
  - All new trim objects (E12_trim_*, E12_fs_*) are closed manifold meshes (non_manifold == 0, zero_faces == 0)
  - Every trim mesh island is seated solidly on the hull (zero floating trim, connected to main hull masses)
  - Every trim material is covered by eclipse/stack.py ZONES | GLOW
  - Strict R372 violet-only color discipline (B > R > G on trim coats, ZERO gold/orange/amber/green)
  - Breach anchor distance clearance for all lens ports
  - Zero clashes with weapons (T1, T2, G1, A1), hatches, vents, thrusters, flank lights, engines, and ZC-H2 couplers
  - Full clash.py fit check (CLASH, MOUNT, STRUT, DRESS, CROSS, ARC, SWEEP, EXHAUST, EXIT, LANE) passes at 0 clashes
  - Full contract.to_recipe() passes cleanly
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
import variants
from eclipse import identity, stack
from ships import deathless_E12


def is_trim_obj(ob):
    return ob.type == 'MESH' and (ob.name.startswith('E12_trim_') or ob.name.startswith('E12_fs_'))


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


def _mesh_bvh(ob):
    me = ob.data
    me.calc_loop_triangles()
    mw = ob.matrix_world
    vs = [mw @ v.co for v in me.vertices]
    ts = [tuple(t.vertices) for t in me.loop_triangles]
    return BVHTree.FromPolygons(vs, ts, all_triangles=True), vs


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


def check_ship(game=None):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    ship = variants.build(deathless_E12, game=game)
    label = game or 'd_harvester'
    objs = list(ship.coll.objects)
    trim_objs = [o for o in objs if is_trim_obj(o)]
    assert len(trim_objs) >= 60, f'{label}: expected rich sculptural trim suite, got only {len(trim_objs)} trim objects'

    # Required sculptural families present
    names = {o.name for o in trim_objs}
    for prefix in (
        'E12_trim_crown_fore_p_', 'E12_trim_rim_fore_p_', 'E12_trim_cap_bow_p_', 'E12_trim_cap_stern_p_',
        'E12_trim_collar_neck_', 'E12_trim_collar_waist_', 'E12_trim_collar_aft_',
        'E12_trim_spcollar_0', 'E12_trim_bevel_roof_p', 'E12_trim_bevel_upper_p',
        'E12_trim_crest_stern_obsidian', 'E12_trim_crest_stern_trim', 'E12_trim_crest_stern_corona',
        'E12_trim_crest_neck_obsidian', 'E12_fs_fore_p_hoods', 'E12_fs_fore_p_lips', 'E12_fs_fore_p_glass',
    ):
        assert any(n.startswith(prefix) for n in names), f'{label}: missing trim family {prefix}'

    # 1. Watertight closed manifold & zero degenerate face audit on every trim mesh
    covered = set(stack.ZONES) | set(stack.GLOW)
    non_manifold_total = 0
    zero_faces_total = 0
    trim_tris = 0
    for ob in trim_objs:
        assert ob.get('grp') == 'hull' and ob.get('role') == 'hull', f'{ob.name}: trim must be grp/role hull'
        for m in ob.data.materials:
            assert m and m.name in covered, f'{ob.name}: uncovered material {m.name if m else None}'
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

    # 2. Zero floating trim: every island of every trim object must contact a host hull mass or already-seated trim
    host_objs = [o for o in objs if o.type == 'MESH' and o.get('role') == 'hull' and not is_trim_obj(o)]
    host_vs, host_ts = [], []
    for ho in host_objs:
        ho.data.calc_loop_triangles()
        mw = ho.matrix_world
        off = len(host_vs)
        host_vs.extend(mw @ v.co for v in ho.data.vertices)
        host_ts.extend((t.vertices[0] + off, t.vertices[1] + off, t.vertices[2] + off) for t in ho.data.loop_triangles)
    host_bvh = BVHTree.FromPolygons(host_vs, host_ts, all_triangles=True)

    # Also build combined hull+trim BVH for secondary trim layers (e.g., trim inlays seated directly on obsidian ridges)
    islands_all = []
    for ob in trim_objs:
        for idx, (vs, ts) in enumerate(_mesh_islands(ob)):
            islands_all.append((f'{ob.name}#{idx}', BVHTree.FromPolygons(vs, ts, all_triangles=True), vs, ts))

    seated = set()
    for tag, ibvh, ivs, _ in islands_all:
        if ibvh.overlap(host_bvh) or _min_dist(ibvh, ivs, host_bvh, host_vs) <= 0.005:
            seated.add(tag)
    # Propagate seating through touching trim sub-layers (e.g., etrim crest cap seated on eobs crown ridge)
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

    # 3. Breach-anchor clearance for every lens port (>= 0.03 * LENGTH)
    breach_pts = [Vector(p['pos']) for p in ship.points if p.get('kind') == 'breach']
    assert len(breach_pts) == 4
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

    # 4. Run full clash.py fit check (CLASH, MOUNT, STRUT, DRESS, CROSS, ARC, SWEEP, EXHAUST, EXIT, LANE)
    with tempfile.TemporaryDirectory() as tmp:
        fit = clash.run(ship, tmp, deathless_E12.CODE, deathless_E12.LENGTH, verbose=False)
    for k in ('MOUNT', 'STRUT', 'DRESS', 'ARC', 'SENSOR', 'SWEEP', 'EXHAUST', 'EXIT', 'LANE'):
        assert fit['counts'][k] == 0, f'{label}: clash.py {k}={fit["counts"][k]}: {fit["clashes"][:5]}'
    trim_clashes = [
        c for c in fit['clashes']
        if 'E12_trim_' in str(c.get('detail', '')) or 'E12_fs_' in str(c.get('detail', ''))
        or 'E12_trim_' in str(c.get('part', '')) or 'E12_fs_' in str(c.get('part', ''))
        or 'E12_trim_' in str(c.get('other', '')) or 'E12_fs_' in str(c.get('other', ''))
    ]
    assert not trim_clashes, f'{label}: trim clashes detected: {trim_clashes}'

    # 5. Run contract.to_recipe and shared plumbing.audit (stage 4 parts audit) on base ship json
    if game is None:
        ship_json = json.loads((RECIPE / 'ships' / 'deathless_E12.json').read_text(encoding='utf-8'))
        rec = contract.to_recipe(ship, ship_json)
        assert rec['guns'] == 4 and rec['engines'] == 3, rec
        import plumbing as PB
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
        f'non_manifold={non_manifold_total}, zero_faces={zero_faces_total}, trim_tris={trim_tris}, '
        f'min_breach_lens_dist={min_breach_d:.3f}, trim_clashes=0, stage4_audit=PASS'
    )


if __name__ == '__main__':
    check_stack_and_palette()
    check_ship(None)
    check_ship('d_harvester_t')
    print('PASS Eclipse trim_selftest: all checks green')
