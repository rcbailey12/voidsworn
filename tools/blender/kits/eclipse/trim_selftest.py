"""Eclipse sculptural 3D trim fleet selftest (Issue #2916 R2).

Run with Blender 4.5.14 CPU in background mode:
  blender -b --threads 4 --python-exit-code 1 -P tools/blender/kits/eclipse/trim_selftest.py

Verifies across all 5 Eclipse capital ship build sheets AND all 3 Godot variants (8 recipes total):
  - deathless_E13 (D9_23 Mote Frigate: base d_scythe + variant d_scythe_s)
  - deathless_E14 (D20_23 Flare Destroyer: base d_jackal + variant d_jackal_h)
  - deathless_E12 (D21_23 Zenith Cruiser: base d_harvester + variant d_harvester_t)
  - deathless_E11 (D22_23 The Unsetting Flagship Tomb-ark: base d_boss)
  - deathless_E15 (E15 Totality Battleship: base d_totality)

Checks on every build (all 8 recipes):
  - All new trim objects (E1*_trim_*, E1*_fs_*) are closed manifold meshes (non_manifold == 0, zero_faces == 0)
  - Every trim mesh island is seated solidly on the hull (zero floating trim, connected to main hull masses)
  - Direct per-object-pair BVH overlap test: every trim mesh vs every non-hull fitting/weapon/turret/engine/RCS/part
    mesh (never masked by clash.py grouping!) and vs host hull sglass bezels/pockets
  - Every trim material is covered by eclipse/stack.py ZONES | GLOW, with local ps_frame in the hull's domain
  - Strict R372 violet-only unbaked preview emitters AND stack palette (B > R > G, zero green/amber/orange/cyan)
  - Nonzero trim lens ports asserted per hull + exact triangle-surface BVH breach-anchor clearance (never vertices-only)
  - Full clash.py fit check (zero trim clashes; zero baseline regressions)
  - Real contract.to_recipe() + Stage 4 plumbing.audit() + exact origin/main hardpoint parity (K.points & r209_guns)
    on ALL 5 base hulls AND ALL 3 variants
"""
import hashlib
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
        mod=deathless_E13, prefix='E13',
        min_objs=45, expected_lens_ports=6, breach_count=2,
        model_length=6.53795, scale=0.15295319,
        strict_zero_clash=True, strict_zero_arc=True, strict_zero_sweep=True,
        allowed_mount_pairs=set(),
        builds=[
            dict(game=None, recipe='deathless_E13.json', guns=1, engines=1, muzzles=2,
                 points_count=9, points_sha='40f27384cecc1d6e', guns_sha='9bbf638c41cce9c7'),
            dict(game='d_scythe_s', recipe='deathless_E13_sentinel.json', guns=2, engines=1, muzzles=4,
                 points_count=9, points_sha='40f27384cecc1d6e', guns_sha='6214dab82ddd3d8d'),
        ],
        required=(
            'E13_trim_crown_arch_', 'E13_trim_crest_dorsal_obsidian', 'E13_trim_crest_dorsal_trim',
            'E13_trim_crest_dorsal_corona', 'E13_trim_crown_bow_', 'E13_trim_cuff_crest_',
            'E13_trim_rim_inner_p_', 'E13_trim_collar_prow_', 'E13_trim_collar_aft_',
            'E13_fs_dart_p_hoods', 'E13_fs_dart_p_glass', 'E13_fs_dart_p_port_0', 'E13_fs_dart_s_port_0',
        ),
    ),
    dict(
        mod=deathless_E14, prefix='E14',
        min_objs=90, expected_lens_ports=12, breach_count=3,
        model_length=9.53618, scale=0.10486379,
        strict_zero_clash=True, strict_zero_arc=True, strict_zero_sweep=True,
        allowed_mount_pairs=set(),
        builds=[
            dict(game=None, recipe='deathless_E14.json', guns=1, engines=1, muzzles=1,
                 points_count=10, points_sha='83401af4a7d6720b', guns_sha='003fda6f19053514'),
            dict(game='d_jackal_h', recipe='deathless_E14_guard.json', guns=2, engines=1, muzzles=3,
                 points_count=10, points_sha='83401af4a7d6720b', guns_sha='d50d77f082961a82'),
        ],
        required=(
            'E14_trim_ringcrown_00_', 'E14_trim_ringrim_f_00', 'E14_trim_cage_0_',
            'E14_trim_collar_fore_', 'E14_trim_collar_mid_', 'E14_trim_collar_stern_',
            'E14_trim_crown_cap_', 'E14_trim_crest_dorsal_obsidian', 'E14_trim_crest_dorsal_trim',
            'E14_trim_crest_dorsal_corona', 'E14_fs_fore_p_hoods', 'E14_fs_fore_p_glass',
            'E14_fs_fore_p_port_0', 'E14_fs_aft_p_hoods', 'E14_fs_aft_p_port_0',
        ),
    ),
    dict(
        mod=deathless_E12, prefix='E12',
        min_objs=100, expected_lens_ports=39, breach_count=4,
        model_length=14.54814, scale=0.06873732,
        strict_zero_clash=False, strict_zero_arc=True, strict_zero_sweep=True,
        # A1_mount_mauve is A1's buried breech foot seated inside E12_collar0, which E12_trim_spcollar_0 wraps.
        allowed_mount_pairs={('E12_trim_spcollar_0', 'A1_mount_mauve')},
        builds=[
            dict(game=None, recipe='deathless_E12.json', guns=4, engines=3, muzzles=7,
                 points_count=11, points_sha='206048963ecca4a7', guns_sha='9d006495c0237959'),
            dict(game='d_harvester_t', recipe='deathless_E12_turreted.json', guns=3, engines=3, muzzles=5,
                 points_count=11, points_sha='206048963ecca4a7', guns_sha='ef9dffec66f34d82'),
        ],
        required=(
            'E12_trim_crown_fore_p_', 'E12_trim_rim_fore_p_', 'E12_trim_cap_bow_p_', 'E12_trim_cap_stern_p_',
            'E12_trim_collar_neck_', 'E12_trim_collar_waist_', 'E12_trim_collar_aft_',
            'E12_trim_spcollar_0', 'E12_trim_bevel_roof_p', 'E12_trim_bevel_upper_p',
            'E12_trim_crest_stern_obsidian', 'E12_trim_crest_stern_trim', 'E12_trim_crest_stern_corona',
            'E12_trim_crest_neck_obsidian', 'E12_fs_fore_p_hoods', 'E12_fs_fore_p_lips',
            'E12_fs_fore_p_glass', 'E12_fs_fore_p_port_0',
        ),
    ),
    dict(
        mod=deathless_E11, prefix='E11',
        min_objs=55, expected_lens_ports=16, breach_count=8,
        model_length=28.07424, scale=0.03561984,
        strict_zero_clash=True, strict_zero_arc=True, strict_zero_sweep=True,
        allowed_mount_pairs=set(),
        builds=[
            dict(game=None, recipe='deathless_E11.json', guns=4, engines=3, muzzles=10,
                 points_count=15, points_sha='69f3c7d3b3ce8b29', guns_sha='bd2a9f91f5a5f689'),
        ],
        required=(
            'E11_trim_crown_cres_p_', 'E11_trim_rim_cres_p_', 'E11_trim_inner_cres_p_',
            'E11_trim_cuff_horn_p_', 'E11_trim_crown_root_p_', 'E11_trim_crest_prow_obsidian',
            'E11_trim_crest_prow_trim', 'E11_trim_crest_prow_corona', 'E11_trim_collar_bandf_',
            'E11_trim_collar_banda_', 'E11_fs_fore_p_hoods', 'E11_fs_aft_p_glass',
            'E11_fs_fore_p_port_0', 'E11_fs_aft_p_port_0', 'E11_trim_collar_barb1',
        ),
    ),
    dict(
        mod=deathless_E15, prefix='E15',
        min_objs=50, expected_lens_ports=5, breach_count=6,
        model_length=21.02840, scale=0.04755473,
        strict_zero_clash=True, strict_zero_arc=False, strict_zero_sweep=True,
        allowed_mount_pairs=set(),
        builds=[
            dict(game=None, recipe='deathless_E15.json', guns=5, engines=2, muzzles=6,
                 points_count=11, points_sha='e39319c53582f8c4', guns_sha='27a5a6a7226eabcf'),
        ],
        required=(
            'E15_trim_hoop_crown_up_p_', 'E15_trim_hoop_curb_up_p_', 'E15_trim_hoop_brk_0',
            'E15_trim_bow_crown_fore_p_', 'E15_trim_bow_cheek_p', 'E15_trim_cuff_bow_p_',
            'E15_trim_collar_fore_', 'E15_trim_collar_aft_', 'E15_trim_drive_fore',
            'E15_trim_crown_spine_', 'E15_trim_crest_stern_obsidian', 'E15_trim_crest_stern_trim',
            'E15_trim_crest_stern_corona', 'E15_fs_mid_p_hoods', 'E15_fs_mid_p_glass',
            'E15_fs_mid_p_port_0', 'E15_fs_mid_s_port_0',
        ),
    ),
]


def is_trim_obj(ob, prefix):
    return ob.type == 'MESH' and (ob.name.startswith(prefix + '_trim_') or ob.name.startswith(prefix + '_fs_'))


def _assert_violet_rgb(rgb, context_label):
    r, g, b = float(rgb[0]), float(rgb[1]), float(rgb[2])
    assert b > g and r > g and b > r, (
        f'{context_label}: RGB ({r:.3f}, {g:.3f}, {b:.3f}) violates Eclipse R372 violet-only law (must satisfy B > R > G)'
    )


def check_stack_and_palette():
    covered = set(stack.ZONES) | set(stack.GLOW)
    for mat_name in ('esmoke', 'etrim', 'eobs', 'dark', 'corona', 'lens'):
        assert mat_name in covered, f'{mat_name} missing from eclipse/stack.py ZONES | GLOW'
    for z in ('etrim', 'eobs'):
        assert z in stack.SURFACE_DUTIES, f'{z} missing from eclipse/stack.py SURFACE_DUTIES'
        assert z in stack._BASE, f'{z} missing from eclipse/stack.py _BASE'
        lo, hi = stack.CONCEPT[z]
        _assert_violet_rgb(lo, f'stack.CONCEPT[{z}].lo')
        _assert_violet_rgb(hi, f'stack.CONCEPT[{z}].hi')
    assert stack.ZONES['etrim']['metal'] >= 0.85 and stack.ZONES['etrim']['rough'] <= 0.25
    assert stack.ZONES['eobs']['rough'] <= 0.25 and stack.ZONES['eobs']['rust'] == 0
    for mat_name, spec in identity.TRIM_SPECS.items():
        _assert_violet_rgb(spec['rgb'], f'identity.TRIM_SPECS[{mat_name}]')
    for mat_name, spec in identity._glow_preview_specs().items():
        _assert_violet_rgb(spec['rgb'], f'identity._glow_preview_specs[{mat_name}]')
    print('PASS Eclipse trim: stack zones (etrim, eobs, esmoke) and R372 violet preview emitters verified', flush=True)


def _eval_bvh(ob, dg):
    eo = ob.evaluated_get(dg)
    me = eo.to_mesh()
    try:
        me.calc_loop_triangles()
        mw = eo.matrix_world
        vs = [mw @ v.co for v in me.vertices]
        ts = [tuple(t.vertices) for t in me.loop_triangles]
        if not vs or not ts:
            return None, None
        lo = Vector((min(v.x for v in vs), min(v.y for v in vs), min(v.z for v in vs)))
        hi = Vector((max(v.x for v in vs), max(v.y for v in vs), max(v.z for v in vs)))
        return BVHTree.FromPolygons(vs, ts, all_triangles=True, epsilon=0.0), (lo, hi)
    finally:
        eo.to_mesh_clear()


def _host_sglass_bvh(host_objs, dg):
    vs_all, ts_all = [], []
    for ho in host_objs:
        mats = [m.name if m else '' for m in ho.data.materials]
        if 'sglass' not in mats:
            continue
        sg_idx = {i for i, m in enumerate(mats) if m == 'sglass'}
        eo = ho.evaluated_get(dg)
        me = eo.to_mesh()
        try:
            me.calc_loop_triangles()
            mw = eo.matrix_world
            off = len(vs_all)
            vs_all.extend(mw @ v.co for v in me.vertices)
            for tri in me.loop_triangles:
                if me.polygons[tri.polygon_index].material_index in sg_idx:
                    ts_all.append((tri.vertices[0] + off, tri.vertices[1] + off, tri.vertices[2] + off))
        finally:
            eo.to_mesh_clear()
    if not ts_all:
        return None
    return BVHTree.FromPolygons(vs_all, ts_all, all_triangles=True, epsilon=0.0)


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


def _check_preview_emitters(label, trim_objs):
    """Assert every emissive preview material on trim objects (and hull glow zones) is strictly R372 violet."""
    seen_mats = set()
    for ob in trim_objs:
        for m in ob.data.materials:
            if m is not None:
                seen_mats.add(m)
    for glow_name in ('corona', 'lens', 'ecore'):
        gm = bpy.data.materials.get(glow_name)
        if gm is not None:
            seen_mats.add(gm)
    assert any(m.name == 'corona' for m in seen_mats), f'{label}: missing corona preview material'
    assert any(m.name == 'lens' for m in seen_mats), f'{label}: missing lens preview material'
    for m in seen_mats:
        bsdf = m.node_tree.nodes.get('Principled BSDF') if m.use_nodes and m.node_tree else None
        assert bsdf is not None, f'{label}: material {m.name} has no Principled BSDF'
        em_strength = float(bsdf.inputs['Emission Strength'].default_value)
        if m.name in ('corona', 'lens', 'ecore') or em_strength > 0.0:
            assert em_strength > 0.0, f'{label}: glow preview material {m.name} has zero Emission Strength'
            _assert_violet_rgb(bsdf.inputs['Emission Color'].default_value, f'{label} {m.name} Emission Color')
            _assert_violet_rgb(bsdf.inputs['Base Color'].default_value, f'{label} {m.name} Base Color')
            _assert_violet_rgb(m.diffuse_color, f'{label} {m.name} diffuse_color')
        elif m.name in ('esmoke', 'etrim', 'eobs', 'dark'):
            assert em_strength == 0.0, f'{label}: non-glow trim material {m.name} must not emit ({em_strength})'


def check_ship(spec, build_cfg):
    mod = spec['mod']
    prefix = spec['prefix']
    game = build_cfg['game']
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

    # 1. R372 violet-only unbaked preview emitter verification (zero green/amber/cyan in bpy.data.materials)
    _check_preview_emitters(label, trim_objs)

    # 2. Watertight closed manifold, zero degenerate faces, material coverage, and ps_frame domain check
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

    # 3. Direct per-object-pair BVH overlap test (unmasked by clash.py grouping!):
    # every trim object vs every non-hull fitting/weapon/turret/engine/RCS/part mesh AND host sglass bezels/pockets
    dg = bpy.context.evaluated_depsgraph_get()
    part_meshes = [o for o in objs if o.type == 'MESH' and o.get('grp', 'hull') != 'hull']
    host_objs = [o for o in objs if o.type == 'MESH' and o.get('role') == 'hull' and not is_trim_obj(o, prefix)]

    trim_bvhs = []
    for to in trim_objs:
        tbvh, tbb = _eval_bvh(to, dg)
        assert tbvh is not None, f'{label}: empty trim mesh {to.name}'
        trim_bvhs.append((to, tbvh, tbb))
    part_bvhs = []
    for po in part_meshes:
        pbvh, pbb = _eval_bvh(po, dg)
        if pbvh is not None:
            part_bvhs.append((po, pbvh, pbb))

    direct_nonmount_hits = []
    direct_mount_hits = []
    for to, tbvh, (tlo, thi) in trim_bvhs:
        for po, pbvh, (plo, phi) in part_bvhs:
            if any(tlo[k] > phi[k] + 1e-4 or plo[k] > thi[k] + 1e-4 for k in range(3)):
                continue
            if tbvh.overlap(pbvh):
                if po.get('role') == 'mount':
                    if (to.name, po.name) not in spec['allowed_mount_pairs']:
                        direct_mount_hits.append((to.name, po.name, po.get('grp')))
                else:
                    direct_nonmount_hits.append((to.name, po.name, po.get('grp'), po.get('role')))
    assert not direct_nonmount_hits, f'{label}: direct trim vs fitting overlaps: {direct_nonmount_hits[:8]}'
    assert not direct_mount_hits, f'{label}: direct trim vs mount overlaps: {direct_mount_hits[:8]}'

    sg_bvh = _host_sglass_bvh(host_objs, dg)
    if sg_bvh is not None:
        sg_hits = [to.name for to, tbvh, _ in trim_bvhs if tbvh.overlap(sg_bvh)]
        assert not sg_hits, f'{label}: trim overlaps host smoked-glass bezels/pockets: {sg_hits[:8]}'

    # 4. Zero floating trim: every island of every trim object must contact a host hull mass or seated trim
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

    # 5. Nonzero lens port presence + exact triangle-surface BVH breach-anchor clearance (never vertices-only!)
    breach_pts = [Vector(p['pos']) for p in ship.points if p.get('kind') == 'breach']
    assert len(breach_pts) == spec['breach_count'], (
        f'{label}: expected {spec["breach_count"]} breach anchors, got {len(breach_pts)}'
    )
    trim_lens_objs = [ob for ob in trim_objs if ob.data.materials and ob.data.materials[0].name == 'lens']
    assert len(trim_lens_objs) == spec['expected_lens_ports'] and len(trim_lens_objs) > 0, (
        f'{label}: expected {spec["expected_lens_ports"]} trim lens ports, got {len(trim_lens_objs)}'
    )
    min_breach_d = float('inf')
    for ob in trim_lens_objs:
        lbvh, _ = _eval_bvh(ob, dg)
        assert lbvh is not None, f'{label}: empty lens mesh {ob.name}'
        for bp in breach_pts:
            hit = lbvh.find_nearest(bp)
            assert hit[0] is not None, f'{label}: BVH find_nearest failed on {ob.name}'
            if hit[3] < min_breach_d:
                min_breach_d = hit[3]
    assert min_breach_d < 1e6, f'{label}: breach-lens distance not measured'
    assert min_breach_d >= 0.035 * ship.length, (
        f'{label}: lens triangle surface too close to breach anchor ({min_breach_d:.4f} < {0.035 * ship.length:.4f})'
    )

    # 6. Exact origin/main sheet-space hardpoint (K.points) parity before contract scaling
    pts_canonical = [
        dict(id=p.get('id'), kind=p.get('kind'), side=p.get('side'), section=p.get('section'),
             pos=[round(float(c), 6) for c in p['pos']])
        for p in ship.points
    ]
    assert len(pts_canonical) == build_cfg['points_count'], (
        f'{label}: K.points count drifted ({len(pts_canonical)} vs {build_cfg["points_count"]})'
    )
    pts_sha = hashlib.sha256(json.dumps(pts_canonical, sort_keys=True).encode()).hexdigest()[:16]
    assert pts_sha == build_cfg['points_sha'], (
        f'{label}: K.points hardpoint drift detected (sha {pts_sha} != origin/main {build_cfg["points_sha"]})'
    )

    # 7. Run full clash.py fit check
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

    # 8. Real contract.to_recipe(), r209_guns parity, and Stage 4 plumbing.audit() on EVERY build (base AND variants!)
    ship_json = json.loads((RECIPE / 'ships' / build_cfg['recipe']).read_text(encoding='utf-8'))
    rec = contract.to_recipe(ship, ship_json)
    assert rec['guns'] == build_cfg['guns'] and rec['engines'] == build_cfg['engines'], f'{label}: {rec}'
    assert abs(rec['model_length'] - spec['model_length']) < 1e-4, (
        f'{label}: model_length drifted ({rec["model_length"]:.5f} vs {spec["model_length"]:.5f})'
    )
    assert abs(rec['scale'] - spec['scale']) < 1e-7, (
        f'{label}: scale drifted ({rec["scale"]:.8f} vs {spec["scale"]:.8f})'
    )
    sc = bpy.context.scene
    hp_rec = json.loads(sc.get('r209_hp', '{}'))
    assert len(hp_rec.get('muzzles', [])) == build_cfg['muzzles'], (
        f'{label}: muzzle hardpoint count drifted ({len(hp_rec.get("muzzles", []))} vs {build_cfg["muzzles"]})'
    )
    assert len(hp_rec.get('engines', [])) == build_cfg['engines'], (
        f'{label}: engine hardpoint count drifted ({len(hp_rec.get("engines", []))} vs {build_cfg["engines"]})'
    )
    guns_raw = json.loads(sc.get('r209_guns', '[]'))
    guns_sha = hashlib.sha256(json.dumps(guns_raw, sort_keys=True).encode()).hexdigest()[:16]
    assert guns_sha == build_cfg['guns_sha'], (
        f'{label}: r209_guns aim/normal drift detected (sha {guns_sha} != origin/main {build_cfg["guns_sha"]})'
    )
    mesh_objs = [o for o in sc.objects if o.type == 'MESH']
    s4_hull = [o for o in mesh_objs if o.get('role') == 'hull']
    s4_parts = [o for o in mesh_objs if o.get('role') not in ('hull', 'glow', 'interior')]
    guns_rec = [(g[0], Vector(g[1]), Vector(g[2]) if len(g) > 2 and g[2] is not None else None) for g in guns_raw]
    t_paths = json.loads(sc.get('r209_t_paths', 'null')) or None
    l_lines = [tuple(v) for v in json.loads(sc['r209_l_lines'])] if 'r209_l_lines' in sc else []
    au = PB.audit(s4_hull, s4_parts, guns_rec, t_lines=tuple(sc['r209_t_lines']),
                  l_line=tuple(sc.get('r209_l_line', ())), t_paths=t_paths, l_lines=l_lines)
    assert not au['problems'] and not au['crossing_break_lines'], f'{label}: stage 4 audit failed: {au}'

    print(
        f'PASS Eclipse trim ({label}): {len(trim_objs)} trim objs ({len(trim_lens_objs)} lens ports), '
        f'{len(islands_all)} islands seated (0 floating), direct_ov=0, sglass_ov=0, '
        f'non_manifold={non_manifold_total}, zero_faces={zero_faces_total}, '
        f'total_tris={total_tris}, trim_tris={trim_tris}, '
        f'breach_surf_dist={min_breach_d:.3f}, hp_parity=EXACT, CLASH={fit["counts"]["CLASH"]}, '
        f'trim_clashes=0, stage4_audit=PASS ({build_cfg["recipe"]})',
        flush=True,
    )


if __name__ == '__main__':
    check_stack_and_palette()
    for spec in FLEET_SPECS:
        for bcfg in spec['builds']:
            check_ship(spec, bcfg)
    print('PASS Eclipse trim_selftest: all 5 capital hulls and all 3 variants green (8/8 recipes)', flush=True)
