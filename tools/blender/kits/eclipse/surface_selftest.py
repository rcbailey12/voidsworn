"""Run with Blender in background mode and --python-exit-code 1.

Pass `-- path/to/E12.blend` to also measure the full stage 5 bake.
"""
from pathlib import Path
import sys
from unittest.mock import patch

import bpy
import bmesh
import numpy as np

KITS = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(KITS), str(KITS / 'shared'), str(KITS.parent / 'build_sheets')]

from eclipse import machining, stack
from eclipse.machining import CUT_MASK, CUT_RELIEF, FRAME, machine
from paint_stack import Ctx, _emit_switch, _target, bake, bake_copy, new_image, node, np_image, zone_material
from ships import deathless_E12, deathless_E13, deathless_E15
import variants


# sRGB luma. The washout was lilac, not neutral RGB white, so do not
# require every channel to clip. The run 9 wall colour reached .78 luma.
# Issue 3095 (R555, R556): the near-white share, the armour hue window and the glow area share below are look numbers,
# judged by eye on the sheet. They print a WARNING line with their value and never fail the run; the structural checks
# (finish follows the cuts, no emission outside the light geometry, cut skin dark, manifold skin) still fail.
BRIGHT_LUMA = .68
BRIGHT_SHARE = .02
GLOW_AREA_LIMIT = .03


def check_albedo(label, rgb, weights=None):
    luma = rgb @ (.2126, .7152, .0722)
    bright = float(np.average(luma >= BRIGHT_LUMA, weights=weights))
    if bright > BRIGHT_SHARE:
        print(f'WARNING Eclipse: {label}: {bright:.2%} near-white albedo, over the {BRIGHT_SHARE:.0%} guide (judge by eye)')
    return bright


def has_emission(material):
    if not material or not material.use_nodes:
        return False
    for n in material.node_tree.nodes:
        if n.type == 'BSDF_PRINCIPLED':
            strength, colour = n.inputs['Emission Strength'], n.inputs['Emission Color']
        elif n.type == 'EMISSION':
            strength, colour = n.inputs['Strength'], n.inputs['Color']
        else:
            continue
        if (strength.is_linked or strength.default_value > 0) and (colour.is_linked or any(colour.default_value[:3])):
            return True
    return False


def check_finish():
    material = bpy.data.materials.new('eclipse_etch_test')
    material.use_nodes = True
    mask = bpy.data.images.new('dummy_masks', 4, 4)
    ctx = Ctx(material.node_tree, mask, stack.SCALE)
    base = node(ctx.nt, 'ShaderNodeRGB').outputs[0]
    col, cuts = stack.panel_nodes(ctx, base, 1.0)
    assert col != base and cuts is not None and ctx.seam_normal is not None
    assert {n.attribute_name for n in ctx.nt.nodes if n.type == 'ATTRIBUTE'} == {FRAME, CUT_RELIEF}
    assert sum(n.type == 'TEX_NOISE' for n in ctx.nt.nodes) == 2  # satin brush + Gatehouse r20 peen
    assert tuple(stack.SHIP_FINISH['peen']) == (900, 0.16, 0.05) and stack.SHIP_FINISH.get('r20_lattice') is True
    assert stack.AUTHORED_EXTRAS['coat'] == 0.0
    assert stack.LAYERS['bare_roughness'] == .42 and stack.ZONES['bell']['base'] == 'shade'
    assert stack.ZONES['violet']['rough'] == .40 and stack.ZONES['violet']['metal'] == .30
    assert stack.CORONA['rim_mix'] == .85 and stack.CORONA['hot'] == .60
    print('PASS Eclipse: Gatehouse r20 satin follows the local frame and cut geometry, with peen, unframed fallback and no clearcoat')


def check_bright_swatch():
    # Bake the actual zone graph with a strip of armoured plate beside its
    # dark recess. Give both a full edge mask to catch leaks into recesses.
    mesh = bpy.data.meshes.new('cut_finish_swatch')
    mesh.from_pydata([(x, y, 0) for x in range(3) for y in (0, 1)], [],
                     [(2*i, 2*i+2, 2*i+3, 2*i+1) for i in range(2)])
    obj = bpy.data.objects.new(mesh.name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    frame = mesh.attributes.new(FRAME, 'FLOAT_VECTOR', 'CORNER')
    frame.data.foreach_set('vector', [component for loop in mesh.loops
                                     for component in (*mesh.vertices[loop.vertex_index].co[:2], 1.)])
    uv = mesh.uv_layers.new()
    for loop in mesh.loops:
        x, y, _ = mesh.vertices[loop.vertex_index].co
        uv.data[loop.index].uv = x / 2, y
    mesh.update()
    mask = np_image('full_edge_mask', np.ones((4, 4, 4)), colour=False)
    assert not getattr(stack, 'EMISSIVE_ATLAS', False), 'armour must not get an emissive atlas'
    im = new_image('cut_finish_albedo', 96, float_buffer=True)
    scene = bpy.context.scene
    scene.render.engine = 'CYCLES'
    scene.cycles.device = 'CPU'
    scene.cycles.samples = 1

    materials = []
    for zone in ('violet', 'dark'):
        material = zone_material(stack, zone, 'H', mask, {'scuffs': mask}, [], None, [])
        assert not has_emission(material), 'armour must not emit light'
        mesh.materials.append(material)
        materials.append(material)
    mesh.polygons[1].material_index = 1
    _target(materials, im)
    for material in materials:
        _emit_switch(material, 'ALBEDO')
    bake(obj, 'EMIT', 0)
    pixels = np.reshape(im.pixels[:], (96, 96, im.channels))[..., :3]
    check_albedo('Eclipse cut finish', pixels)
    plate, floor = pixels[16:80, 12:36].mean(axis=(0, 1)), pixels[16:80, 60:84].mean(axis=(0, 1))
    luma = np.asarray((.2126, .7152, .0722))
    assert plate @ luma > floor @ luma > 0 and plate[2] > plate[0] > plate[1], (plate, floor)
    print('PASS Eclipse: baked violet satin and darker recess, no added plate emission')
    bpy.ops.wm.read_factory_settings(use_empty=True)


def check_painted_ship(path):
    sys.path.insert(0, str(KITS.parents[1] / 'recipe'))
    from detail_check import REF, _blend_atlas, skin_texels
    from surface_metrics import hue_spread, hull_value

    bpy.ops.wm.open_mainfile(filepath=str(path))
    cell = path.stem
    weights = skin_texels(cell, REF)
    for atlas in ('hull', 'parts'):
        rgb = _blend_atlas(f'{cell}_{atlas}_albedo')
        assert rgb is not None and atlas in weights, f'{cell}: missing painted {atlas}'
        bright = check_albedo(f'{cell} {atlas}', rgb, weights[atlas])
        print(f'Eclipse: {cell} {atlas} near-white albedo {bright:.2%} (guide {BRIGHT_SHARE:.0%})')
        if atlas == 'hull':
            hue = hue_spread(rgb, weights[atlas])
            if not 240 <= hue['p05_deg'] <= hue['p95_deg'] <= 262:
                print(f'WARNING Eclipse: {cell} armour hue outside the 240 to 262 degree guide (judge by eye): {hue}')
            print(f'Eclipse: {cell} armour hue {hue}', flush=True)
            print(f'Eclipse: {cell} armour value {hull_value(rgb, weights[atlas])}', flush=True)

    # Count the full area of any emitting exterior face, even a dim one.
    # This caps near-white emission without charging unused atlas space.
    total = glow = 0.
    for obj in bpy.context.scene.objects:
        if obj.type != 'MESH' or obj.get('role') == 'interior':
            continue
        slots = [slot.material for slot in obj.material_slots]
        emitting = set()
        for i, material in enumerate(slots):
            if has_emission(material):
                assert material.get('ps_glow'), f'{obj.name}: emission outside the light geometry'
                emitting.add(i)
        mesh = obj.data
        assert not (emitting and mesh.attributes.get(CUT_MASK)), f'{obj.name}: cut skin must not emit'
        mesh.calc_loop_triangles()
        world = [obj.matrix_world @ v.co for v in mesh.vertices]
        for tri in mesh.loop_triangles:
            a, b, c = (world[i] for i in tri.vertices)
            area = (b - a).cross(c - a).length / 2
            total += area
            if tri.material_index in emitting:
                glow += area
    assert total > 0 and glow > 0, f'{cell}: missing exterior or authored lights'
    if glow > GLOW_AREA_LIMIT * total:
        print(f'WARNING Eclipse: {cell} {glow/total:.2%} emitting exterior area, over the {GLOW_AREA_LIMIT:.0%} guide (judge by eye)')
    print(f'Eclipse: {cell} emitting exterior area {glow/total:.2%} (guide {GLOW_AREA_LIMIT:.0%})')


def values(mesh, key):
    attr = mesh.attributes.get(key)
    return {round(p.value, 4) for p in attr.data} if attr else set()


def check_solid():
    bpy.ops.mesh.primitive_cube_add()
    obj = bpy.context.object
    obj.data.materials.append(bpy.data.materials.new('shade'))
    vertices = [v.co.copy() for v in obj.data.vertices]
    machine(obj, 14.5, {}, service=True)
    assert [v.co for v in obj.data.vertices[:len(vertices)]] == vertices, 'machining moved the original hull skin'
    bm = bmesh.new()
    try:
        bm.from_mesh(obj.data)
        assert all(e.is_manifold for e in bm.edges), 'machining opened the skin'
        assert 0 < bm.calc_volume() < 8, 'the grooves did not subtract solid material'
    finally:
        bm.free()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    print('PASS Eclipse: cut walls and floors leave a closed solid')


def check_ring():
    original = {}

    def record_skin(obj, *args, **kwargs):
        if obj.name.startswith('E12_arc_'):
            original[obj.name] = [v.co.copy() for v in obj.data.vertices]
        machine(obj, *args, **kwargs)

    with patch.object(machining, 'machine', side_effect=record_skin):
        ship = variants.build(deathless_E12)
    objs = ship.coll.objects
    arcs = [objs[f'E12_arc_{arc}_{side}'] for arc, _, _ in deathless_E12.ARCS_T for side in ('p', 's')]
    centres = []
    for arc in arcs:
        mesh = arc.data
        skin = original[arc.name]
        assert [v.co for v in mesh.vertices[:len(skin)]] == skin, f'{arc.name}: original skin moved'
        bm = bmesh.new()
        try:
            bm.from_mesh(mesh)
            assert all(e.is_manifold for e in bm.edges), f'{arc.name}: cuts opened the skin'
        finally:
            bm.free()
        assert values(mesh, CUT_MASK) == {0., .38, 1.}, arc.name
        assert {v.vector.z for v in mesh.attributes[FRAME].data} == {0., 1.}, arc.name
        assert 0. < max(values(mesh, CUT_RELIEF)) <= 1., arc.name
        glass = []
        for face in mesh.polygons:
            coat = mesh.materials[face.material_index].name
            if mesh.attributes[CUT_MASK].data[face.loop_start].value == 1.:
                assert coat in {'dark', 'sglass'}, arc.name
                assert all(mesh.attributes[FRAME].data[i].vector.z == 1. for i in face.loop_indices), arc.name
            if coat == 'sglass':
                assert mesh.attributes[CUT_MASK].data[face.loop_start].value == 1., arc.name
                assert all(mesh.attributes[CUT_RELIEF].data[i].value > 0. for i in face.vertices), arc.name
                glass.append(face)
        assert glass, f'{arc.name}: missing recessed smoked bezel'
        centres.append(sum((f.center * f.area for f in glass), glass[0].center * 0) / sum(f.area for f in glass))
        assert not any(o.name.startswith(arc.name + '_panels_') for o in objs), 'inlay obscures the cut skin'
        assert not any(o.name.startswith(arc.name + '_clamps_') for o in objs), 'raised block row returned'
        assert any(o.name.startswith(arc.name.replace('_arc_', '_frame_') + '_') for o in objs), arc.name
    for port, starboard in zip(centres[::2], centres[1::2]):
        starboard.y *= -1
        assert (port - starboard).length < .001, 'port and starboard bezels disagree'

    # D21_23 arcs and saddles sit in E15's cohesive violet/shade2 family, with dimmed corona and core glare.
    for arc in arcs:
        arc_mats = {m.name for m in arc.data.materials}
        assert {'violet', 'shade2', 'dark', 'sglass'} <= arc_mats, f'{arc.name}: unexpected coats {arc_mats}'
    for name in ('deathless_E12_hull', 'E12_saddle1', 'E12_saddle2', 'E12_saddle1_deck', 'E12_saddle2_deck', 'E12_roofstep'):
        ob = objs[name]
        mats = {m.name for m in ob.data.materials}
        assert 'mauve' not in mats and 'shade2' in mats, f'{name}: expected unified shade2 coat, got {mats}'
        assert all(b.corners for b in ship._eclipse_bands[name].values()), f'{name}: fell back to non-Gatehouse zipper cuts'
    for arc, _, _ in deathless_E12.ARCS_T:
        for side in ('p', 's'):
            assert 0.5 <= float(objs[f'E12_corona_{arc}_{side}'].get('corona_gain', 1.0)) <= 0.75
    assert 0.5 <= float(objs['C1_reactor_ecore'].get('core_gain', 1.0)) <= 0.75

    # Stage 5 joins cut and untouched surfaces. Frame and depth must survive.
    joined = bake_copy([objs['E12_arc_fore_p'], objs['E12_corona_fore_p']], 'eclipse_etch_bake')
    assert values(joined.data, CUT_MASK) == {0., .38, 1.}
    assert values(joined.data, CUT_RELIEF) == values(objs['E12_arc_fore_p'].data, CUT_RELIEF) | {0.}
    assert {v.vector.z for v in joined.data.attributes[FRAME].data} == {0., 1.}
    check_zenith_zc_h2(ship)
    print('PASS Eclipse: eight closed arcs keep their skin and satin frames, with mirrored recessed bezels')
    report_floor_density('D21_23 ring arcs', arcs)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    check_mote()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    reference = variants.build(deathless_E15)
    report_floor_density('E15 r20 guard hoop', [reference.coll.objects['Guard hoop']])


def check_zenith_zc_h2(ship):
    """Verify Zenith ZC-H2 Split-Arch Magnetic Couplers, ring locks, core gyro-band, and breakup non-bridging."""
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree

    objs = ship.coll.objects
    couplers = getattr(ship, '_zc_h2_couplers', [])
    split_rows = [c for c in couplers if c['kind'] == 'split_arch']
    ring_rows = [c for c in couplers if c['kind'] == 'ring_gap']
    assert len(split_rows) == 8, f'expected 8 split-arch couplers, got {len(split_rows)}'
    assert len(ring_rows) == 6, f'expected 6 outer ring lock couplers, got {len(ring_rows)}'

    # Zero legacy industrial truss girders remain.
    for side in ('p', 's'):
        for idx in range(1, 5):
            for suf in ('mount_gunv', 'mount_steel', 'mount_mauve'):
                assert f'S{idx}{side}_{suf}' not in objs, f'legacy truss mesh still present: S{idx}{side}_{suf}'

    # Every coupler is registered in K.features as kind='strut' with explicit pos and end so clash.py checks all 14.
    feat_by_id = {f['id']: f for f in ship.features}
    for row in couplers:
        f = feat_by_id.get(row['id'])
        assert f is not None and f.get('kind') == 'strut' and f.get('end') is not None, f'{row["id"]}: missing clash.py strut feature'

    bvh_cache = {}

    def obj_mesh_world(name, shift=None):
        ob = objs[name]
        me = ob.data
        me.calc_loop_triangles()
        mw = ob.matrix_world
        if shift is None:
            verts = [mw @ v.co for v in me.vertices]
        else:
            verts = [(mw @ v.co) + shift for v in me.vertices]
        tris = [tuple(t.vertices) for t in me.loop_triangles]
        return verts, tris

    def obj_bvh(name):
        if name not in bvh_cache:
            verts, tris = obj_mesh_world(name)
            bvh_cache[name] = (BVHTree.FromPolygons(verts, tris, all_triangles=True), verts)
        return bvh_cache[name]

    def bvh_min_dist(ta, va, tb, vb):
        if ta.overlap(tb):
            return 0.0
        best = 9e9
        for p in va:
            hit = tb.find_nearest(p)
            if hit[0] is not None and hit[3] < best:
                best = hit[3]
        for p in vb:
            hit = ta.find_nearest(p)
            if hit[0] is not None and hit[3] < best:
                best = hit[3]
        return best

    def min_dist(name_a, name_b):
        ta, va = obj_bvh(name_a)
        tb, vb = obj_bvh(name_b)
        return bvh_min_dist(ta, va, tb, vb)

    def group_bvh(names, shift=None):
        verts, tris = [], []
        for nm in names:
            v_, t_ = obj_mesh_world(nm, shift=shift)
            off = len(verts)
            verts.extend(v_)
            tris.extend((a + off, b + off, c + off) for a, b, c in t_)
        return BVHTree.FromPolygons(verts, tris, all_triangles=True), verts

    def point_in_closed_bvh(bvh, pt):
        odd = 0
        for d in (
            Vector((1.0, 0.371, 0.219)).normalized(),
            Vector((-0.293, 1.0, 0.417)).normalized(),
            Vector((0.181, -0.433, 1.0)).normalized(),
        ):
            hits = 0
            cur = pt + d * 1e-5
            for _ in range(32):
                loc, _, _, _ = bvh.ray_cast(cur, d)
                if loc is None:
                    break
                hits += 1
                cur = loc + d * 1e-5
            if hits % 2 == 1:
                odd += 1
        return odd >= 2

    def filament_strands(name):
        """Split a coupler's filament mesh into its individual connected-component strands."""
        ob = objs[name]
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
                edges = {e for fc in faces for e in fc.edges}
                assert all(e.is_manifold for e in edges), f'{name}: non-manifold filament strand'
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

    def verify_per_strand_tips(row, min_span):
        """Verify BOTH tips of EACH of the 3 separate filament strands seat into claw_in and claw_out."""
        fid = row['id']
        islands = filament_strands(row['filament'])
        assert len(islands) == 3, f'{fid}: expected 3 separate filament strands, got {len(islands)}'
        t_in, v_in = obj_bvh(row['claw_in'])
        t_out, v_out = obj_bvh(row['claw_out'])
        fa, fb = Vector(row['fil_a']), Vector(row['fil_b'])
        ax = (fb - fa).normalized()
        strand_bvhs = []
        for si, (vs, ts) in enumerate(islands):
            sbvh = BVHTree.FromPolygons(vs, ts, all_triangles=True)
            for pj, prev_bvh in enumerate(strand_bvhs):
                assert not sbvh.overlap(prev_bvh), f'{fid}: filament strands {pj} and {si} overlap'
            strand_bvhs.append(sbvh)
            projs = [(v - fa).dot(ax) for v in vs]
            p_lo, p_hi = min(projs), max(projs)
            span = p_hi - p_lo
            assert span >= min_span, f'{fid} strand {si}: axial span {span:.4f} shorter than gap {min_span:.4f}'
            in_pts = [v for v, p in zip(vs, projs) if p <= p_lo + 1e-4]
            out_pts = [v for v, p in zip(vs, projs) if p >= p_hi - 1e-4]
            assert in_pts and out_pts, f'{fid} strand {si}: missing tip cap vertices'
            c_in = sum(in_pts, Vector()) / len(in_pts)
            c_out = sum(out_pts, Vector()) / len(out_pts)
            # Check tip cap itself is embedded inside or within 0.005 of its own claw (never satisfied by a sibling strand).
            hit_in = t_in.find_nearest(c_in)
            hit_out = t_out.find_nearest(c_out)
            in_seated = point_in_closed_bvh(t_in, c_in) or (hit_in[0] is not None and hit_in[3] <= 0.005)
            out_seated = point_in_closed_bvh(t_out, c_out) or (hit_out[0] is not None and hit_out[3] <= 0.005)
            assert in_seated, f'{fid} strand {si}: in-tip detached from {row["claw_in"]} (dist={hit_in[3] if hit_in[0] else -1:.4f})'
            assert out_seated, f'{fid} strand {si}: out-tip detached from {row["claw_out"]} (dist={hit_out[3] if hit_out[0] else -1:.4f})'
            # Also check the strand's local in-end and out-end triangle segments reach their respective claws within 0.005.
            in_tris = [t for t in ts if min(projs[i] for i in t) <= p_lo + span * 0.35]
            out_tris = [t for t in ts if max(projs[i] for i in t) >= p_hi - span * 0.35]
            in_seg_vs = [vs[i] for i in {idx for t in in_tris for idx in t}]
            out_seg_vs = [vs[i] for i in {idx for t in out_tris for idx in t}]
            d_in = bvh_min_dist(BVHTree.FromPolygons(vs, in_tris, all_triangles=True), in_seg_vs, t_in, v_in)
            d_out = bvh_min_dist(BVHTree.FromPolygons(vs, out_tris, all_triangles=True), out_seg_vs, t_out, v_out)
            assert d_in <= 0.005, f'{fid} strand {si}: in-end segment gap {d_in:.4f} from {row["claw_in"]}'
            assert d_out <= 0.005, f'{fid} strand {si}: out-end segment gap {d_out:.4f} from {row["claw_out"]}'
        return islands

    def assert_manifold(name):
        ob = objs[name]
        bm = bmesh.new()
        try:
            bm.from_mesh(ob.data)
            assert all(e.is_manifold for e in bm.edges), f'{name}: non-manifold edges'
        finally:
            bm.free()

    # Breakup piece assignment using Zenith's own authored B-1 and B-2 seam paths.
    breaks = sorted((r for r in ship.inside if r.get('kind') == 'break' and r.get('orient', 'trans') == 'trans'), key=lambda r: r['x'])
    assert len(breaks) == 2, f'expected 2 transverse break seams on E12, got {len(breaks)}'

    def seam_x(path, y):
        pts = sorted(path, key=lambda q: q[1])
        if y <= pts[0][1]:
            return pts[0][0]
        if y >= pts[-1][1]:
            return pts[-1][0]
        for (x0, y0), (x1, y1) in zip(pts, pts[1:]):
            if y0 <= y <= y1:
                return x0 + (x1 - x0) * (y - y0) / max(y1 - y0, 1e-6)
        return pts[0][0]

    def piece_of(pt):
        # 0 = stern (aft of B-2), 1 = mid (between B-2 and B-1), 2 = fore (ahead of B-1)
        if pt.x > seam_x(breaks[1]['path'], pt.y):
            return 2
        if pt.x > seam_x(breaks[0]['path'], pt.y):
            return 1
        return 0

    def single_transverse_piece(name):
        ob = objs[name]
        mw = ob.matrix_world
        pcs = {piece_of(mw @ v.co) for v in ob.data.vertices}
        assert len(pcs) == 1, f'{name}: vertices cross authored break seam into pieces {sorted(pcs)}'
        return next(iter(pcs))

    trans_piece_objs = {0: [], 1: [], 2: []}
    total_strands_verified = 0

    for row in split_rows:
        fid = row['id']
        for nm in (row['arch_in'], row['arch_out'], row['claw_in'], row['claw_out'], row['filament']):
            assert nm in objs, f'{fid}: missing {nm}'
            assert_manifold(nm)
        # Spine half-arch root seats cleanly on spine host; ring half-arch root seats cleanly on its assigned ring arc.
        d_sp = min_dist(row['arch_in'], row['spine_host'])
        d_arc = min_dist(row['arch_out'], row['arc_host'])
        assert d_sp <= 0.005, f'{fid}: spine arch root gap {d_sp:.4f} from {row["spine_host"]}'
        assert d_arc <= 0.005, f'{fid}: ring arch root gap {d_arc:.4f} from {row["arc_host"]}'
        # Each half-arch + claw touches ONLY its own host piece (zero cross-host contact).
        assert min_dist(row['arch_in'], row['arc_host']) >= 0.30, f'{fid}: spine arch touches ring arc'
        assert min_dist(row['claw_in'], row['arc_host']) >= 0.30, f'{fid}: spine claw touches ring arc'
        assert min_dist(row['arch_out'], row['spine_host']) >= 0.30, f'{fid}: ring arch touches spine'
        assert min_dist(row['claw_out'], row['spine_host']) >= 0.30, f'{fid}: ring claw touches spine'
        # Deliberate floating air gap between opposing metal lock-claws (zero metal bridging).
        d_gap = min_dist(row['claw_in'], row['claw_out'])
        assert 0.14 <= d_gap <= 0.36, f'{fid}: opposing lock-claw air gap out of range ({d_gap:.4f})'
        assert min_dist(row['arch_in'], row['arch_out']) >= 0.28, f'{fid}: split-arch halves touch across air gap'
        # Authored corona filaments: verify BOTH tips of EACH of the 3 separate strands seat into both claws.
        ob_fil = objs[row['filament']]
        assert [m.name for m in ob_fil.data.materials] == ['corona'], f'{fid}: filament must use authored corona material'
        assert float(ob_fil.get('corona_gain', 0.0)) >= 0.85 and not ob_fil.get('machine'), f'{fid}: bad filament metadata'
        islands = verify_per_strand_tips(row, min_span=d_gap)
        total_strands_verified += len(islands)
        # Transverse breakup non-bridging: every vertex of arch halves, claws, and filaments belongs to one transverse piece.
        coupler_pcs = set()
        for nm in (row['arch_in'], row['arch_out'], row['claw_in'], row['claw_out'], row['filament']):
            pc = single_transverse_piece(nm)
            coupler_pcs.add(pc)
            trans_piece_objs[pc].append(nm)
        assert len(coupler_pcs) == 1, f'{fid}: split-arch coupler parts split across transverse pieces {sorted(coupler_pcs)}'
        # Actual separated ring-vs-spine breakup proof: displace ring piece (arc + arch_out + claw_out) radially outward
        # by 1.0 along the split-arch vector and verify zero metal or per-strand filament bridging after separation.
        rad_dir = (Vector(row['gap_b']) - Vector(row['gap_a'])).normalized()
        drift = rad_dir * 1.0
        spine_bvh, spine_vs = group_bvh((row['spine_host'], row['arch_in'], row['claw_in']))
        ring_sep_bvh, ring_sep_vs = group_bvh((row['arc_host'], row['arch_out'], row['claw_out']), shift=drift)
        assert not spine_bvh.overlap(ring_sep_bvh), f'{fid}: separated ring piece still overlaps spine piece'
        claw_out_sep_bvh, claw_out_sep_vs = group_bvh((row['claw_out'],), shift=drift)
        claw_in_bvh, claw_in_vs = obj_bvh(row['claw_in'])
        d_sep_claw = bvh_min_dist(claw_in_bvh, claw_in_vs, claw_out_sep_bvh, claw_out_sep_vs)
        assert d_sep_claw >= d_gap + 0.90, f'{fid}: separated split-arch claws did not open cleanly ({d_sep_claw:.4f})'
        for si, (vs, ts) in enumerate(islands):
            # If filament stays with spine piece, every strand must be well clear of displaced ring piece.
            d_to_ring = bvh_min_dist(BVHTree.FromPolygons(vs, ts, all_triangles=True), vs, ring_sep_bvh, ring_sep_vs)
            assert d_to_ring >= 0.50, f'{fid} strand {si}: bridges into separated ring piece (dist={d_to_ring:.4f})'
            # If filament rides with displaced ring piece, every strand must be well clear of spine piece.
            vs_shift = [v + drift for v in vs]
            d_to_spine = bvh_min_dist(BVHTree.FromPolygons(vs_shift, ts, all_triangles=True), vs_shift, spine_bvh, spine_vs)
            assert d_to_spine >= 0.50, f'{fid} strand {si}: bridges into spine piece after ring separation (dist={d_to_spine:.4f})'

    for row in ring_rows:
        fid = row['id']
        for nm in (row['claw_in'], row['claw_out'], row['filament']):
            assert nm in objs, f'{fid}: missing {nm}'
            assert_manifold(nm)
        assert min_dist(row['claw_in'], row['host_a']) <= 0.005, f'{fid}: fore claw detached from {row["host_a"]}'
        assert min_dist(row['claw_out'], row['host_b']) <= 0.005, f'{fid}: aft claw detached from {row["host_b"]}'
        assert min_dist(row['claw_in'], row['host_b']) >= 0.06, f'{fid}: fore claw touches aft arc {row["host_b"]}'
        assert min_dist(row['claw_out'], row['host_a']) >= 0.06, f'{fid}: aft claw touches fore arc {row["host_a"]}'
        d_rgap = min_dist(row['claw_in'], row['claw_out'])
        assert d_rgap >= 0.06, f'{fid}: ring lock claws touch across arc gap ({d_rgap:.4f})'
        ob_fil = objs[row['filament']]
        assert [m.name for m in ob_fil.data.materials] == ['corona'], f'{fid}: ring filament must use authored corona material'
        assert not ob_fil.get('machine'), f'{fid}: ring filament must not be flagged machine'
        islands = verify_per_strand_tips(row, min_span=d_rgap)
        total_strands_verified += len(islands)
        coupler_pcs = set()
        for nm in (row['claw_in'], row['claw_out'], row['filament']):
            pc = single_transverse_piece(nm)
            coupler_pcs.add(pc)
            trans_piece_objs[pc].append(nm)
        assert len(coupler_pcs) == 1, f'{fid}: ring coupler parts split across transverse pieces {sorted(coupler_pcs)}'
        # Actual separated ring-arc breakup proof: displace adjacent ring arc pieces apart across the ring gap
        # and verify zero claw or per-strand filament bridging after separation.
        gap_dir = (Vector(row['fil_b']) - Vector(row['fil_a'])).normalized()
        shift_a, shift_b = -gap_dir * 0.6, gap_dir * 0.6
        arc_a_bvh, arc_a_vs = group_bvh((row['host_a'], row['claw_in']), shift=shift_a)
        arc_b_bvh, arc_b_vs = group_bvh((row['host_b'], row['claw_out']), shift=shift_b)
        assert not arc_a_bvh.overlap(arc_b_bvh), f'{fid}: separated adjacent ring arcs still overlap'
        ca_bvh, ca_vs = group_bvh((row['claw_in'],), shift=shift_a)
        cb_bvh, cb_vs = group_bvh((row['claw_out'],), shift=shift_b)
        d_sep_rgap = bvh_min_dist(ca_bvh, ca_vs, cb_bvh, cb_vs)
        assert d_sep_rgap >= d_rgap + 1.10, f'{fid}: separated ring lock claws did not open cleanly ({d_sep_rgap:.4f})'
        for si, (vs, ts) in enumerate(islands):
            vs_a = [v + shift_a for v in vs]
            d_a_to_b = bvh_min_dist(BVHTree.FromPolygons(vs_a, ts, all_triangles=True), vs_a, arc_b_bvh, arc_b_vs)
            assert d_a_to_b >= 0.50, f'{fid} strand {si}: bridges into separated aft ring arc (dist={d_a_to_b:.4f})'
            vs_b = [v + shift_b for v in vs]
            d_b_to_a = bvh_min_dist(BVHTree.FromPolygons(vs_b, ts, all_triangles=True), vs_b, arc_a_bvh, arc_a_vs)
            assert d_b_to_a >= 0.50, f'{fid} strand {si}: bridges into separated fore ring arc (dist={d_b_to_a:.4f})'

    # Actual transverse 3-piece breakup geometry check: displace stern (-1.5 X), mid (0), fore (+1.5 X) and verify
    # separated coupler assemblies never overlap or bridge across the widened B-1 and B-2 gaps.
    trans_shifts = {0: Vector((-1.5, 0.0, 0.0)), 1: Vector((0.0, 0.0, 0.0)), 2: Vector((1.5, 0.0, 0.0))}
    trans_bvhs = {pc: group_bvh(nms, shift=trans_shifts[pc]) for pc, nms in trans_piece_objs.items() if nms}
    assert set(trans_bvhs) == {0, 1, 2}, f'expected couplers across all 3 transverse pieces, got {sorted(trans_bvhs)}'
    for pa, pb in ((0, 1), (1, 2), (0, 2)):
        d_tb = bvh_min_dist(trans_bvhs[pa][0], trans_bvhs[pa][1], trans_bvhs[pb][0], trans_bvhs[pb][1])
        assert d_tb >= 1.20, f'transverse pieces {pa} and {pb} coupler geometry bridges after separation (dist={d_tb:.4f})'

    # Forward bow firing mouth stays completely open (no coupler claws or filaments ahead of x=5.0 inside |y|<1.35).
    for ob in objs:
        if any(k in ob.name for k in ('_arch_', '_claw_', '_ringclaw_', '_filament')):
            for v in ob.data.vertices:
                w = ob.matrix_world @ v.co
                assert not (w.x > 5.0 and abs(w.y) < 1.35), f'{ob.name}: intrudes into open bow firing mouth at {tuple(w)}'

    # Central core equatorial gyro-band: manifold, clear of hub collars, seated on C1 gimbal, R289 petals intact.
    for nm in ('E12_core_gyro_collar', 'E12_core_gyro_band'):
        assert nm in objs, f'missing {nm}'
        assert_manifold(nm)
        xs = [(objs[nm].matrix_world @ v.co).x for v in objs[nm].data.vertices]
        assert max(abs(x - deathless_E12.XC) for x in xs) <= 0.10, f'{nm}: encroaches on core hub collars'
    assert min_dist('E12_core_gyro_collar', 'C1_body_gunv') <= 0.005, 'core gyro collar detached from C1 gimbal'
    assert min_dist('E12_core_gyro_band', 'E12_core_gyro_collar') <= 0.005, 'core gyro band detached from gyro collar'
    assert [m.name for m in objs['E12_core_gyro_band'].data.materials] == ['corona']
    assert 'C1_reactor_ecore' in objs and 'C1_body_shade2' in objs, 'R289 armoured reactor petals missing'
    assert total_strands_verified == 42, f'expected 42 individual filament strands verified, got {total_strands_verified}'
    print('PASS Eclipse: Zenith ZC-H2 8 split-arch couplers, 6 ring-gap locks (42/42 per-strand tips), open bow mouth, core gyro-band, and separated-piece breakup non-bridging verified')


def check_mote():
    ship = variants.build(deathless_E13)
    objs = ship.coll.objects
    blades = [objs['E13_blade_crest']] + [objs[f'E13_blade_{nm}_{s}'] for nm in ('inner', 'outer') for s in ('p', 's')]
    centres = []
    for blade in blades:
        mesh = blade.data
        bm = bmesh.new()
        try:
            bm.from_mesh(mesh)
            assert all(e.is_manifold for e in bm.edges), f'{blade.name}: cuts opened the skin'
        finally:
            bm.free()
        assert all(b.corners for b in ship._eclipse_bands[blade.name].values()), f'{blade.name}: fell back to dotted zipper cuts'
        mats = {m.name for m in mesh.materials}
        assert 'shade2' in mats and 'dark' in mats, f'{blade.name}: unexpected coats {mats}'
        if blade.name != 'E13_blade_crest':
            glass = [f for f in mesh.polygons if mesh.materials[f.material_index].name == 'sglass']
            assert glass, f'{blade.name}: missing recessed smoked bezel'
            centres.append(sum((f.center * f.area for f in glass), glass[0].center * 0) / sum(f.area for f in glass))
            # Prove the two outer courses and centre etch sweep continuously across all N_BLADE loft rings (zero bridges).
            bm = bmesh.new()
            try:
                bm.from_mesh(mesh)
                dark_idx = mesh.materials.find('dark')
                top_dark = {f for f in bm.faces if f.material_index == dark_idx and f.normal.z > .3}
                comps, seen = [], set()
                for f in top_dark:
                    if f in seen:
                        continue
                    todo, comp = [f], []
                    while todo:
                        cur = todo.pop()
                        if cur in seen:
                            continue
                        seen.add(cur)
                        comp.append(cur)
                        for e in cur.edges:
                            for lf in e.link_faces:
                                if lf in top_dark and lf not in seen:
                                    todo.append(lf)
                    comps.append(len(comp))
                assert sorted(comps) == [deathless_E13.N_BLADE] * 3, (
                    f'{blade.name}: expected 3 continuous {deathless_E13.N_BLADE}-ring top grooves, got {sorted(comps)}')
            finally:
                bm.free()
    for port, starboard in zip(centres[::2], centres[1::2]):
        starboard.y *= -1
        assert (port - starboard).length < .001, 'D9_23 port and starboard blade bezels disagree'
    for nm in ('crest', 'inner_p', 'inner_s', 'outer_p', 'outer_s'):
        layer = objs[f'E13_layer_{nm}']
        assert all(b.corners for b in ship._eclipse_bands[layer.name].values()), f'{layer.name}: missing Gatehouse band cuts'
        # Verify the feather layer tapers toward its forward tip (Rule B/C: no blunt square cliff).
        xs = [v.co.x for v in layer.data.vertices]
        x_lo, x_hi = min(xs), max(xs)
        root_zs = [v.co.z for v in layer.data.vertices if v.co.x < x_lo + (x_hi - x_lo) * .25]
        tip_zs = [v.co.z for v in layer.data.vertices if v.co.x > x_hi - (x_hi - x_lo) * .10]
        assert (max(tip_zs) - min(tip_zs)) < (max(root_zs) - min(root_zs)) * .75, f'{layer.name}: tip did not taper flush'
    for ob in objs:
        if ob.name.startswith('E13_corona_'):
            assert 0.45 <= float(ob.get('corona_gain', 1.0)) <= 0.70, f'{ob.name}: un-dimmed corona rim'
    assert 'C1_reactor_ecore' in objs and 'C1_body_ecore' not in objs, 'D9_23 core must use armoured reactor_core'
    assert 0.45 <= float(objs['C1_reactor_ecore'].get('core_gain', 1.0)) <= 0.70
    print('PASS Eclipse: D9_23 blades, tapered feather layers, dimmed rims, and armoured reactor core verified')
    report_floor_density('D9_23 fan blades', blades)


def report_floor_density(label, objects):
    """Measure physical floors, not facet or triangle counts. Includes the ring liners in both denominators."""
    total = floor = 0.
    for obj in objects:
        mesh = obj.data
        for face in mesh.polygons:
            total += face.area
            if mesh.materials[face.material_index].name in {'dark', 'sglass'}:
                floor += face.area
    print(f'Eclipse: {label} cut/etch floor density {floor / total:.5f} m2/m2 ({floor:.3f} of {total:.3f} model area)')


if __name__ == '__main__':
    check_solid()
    check_finish()
    check_bright_swatch()
    check_ring()
    if '--' in sys.argv:
        check_painted_ship(Path(sys.argv[sys.argv.index('--') + 1]).resolve())
