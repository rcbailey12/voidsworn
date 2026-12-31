"""Run with Blender in background mode and --python-exit-code 1.

Pass `-- path/to/E12.blend` to also measure the full stage 5 bake.
"""
from pathlib import Path
import sys

import bpy
import bmesh
import numpy as np

KITS = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(KITS), str(KITS / 'shared'), str(KITS.parent / 'build_sheets')]

from eclipse import stack
from eclipse.machining import CUT_MASK, CUT_RELIEF, FRAME, machine
from paint_stack import Ctx, _emit_switch, _target, bake, new_image, node, np_image, zone_material
from ships import deathless_E11, deathless_E12, deathless_E13, deathless_E15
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


def _mesh_tris(mesh):
    if hasattr(mesh, 'calc_loop_triangles'):
        mesh.calc_loop_triangles()
        return len(mesh.loop_triangles)
    return sum(max(0, len(p.vertices) - 2) for p in mesh.polygons)


def check_d21_hybrid(ship, game):
    """Validate the approved frozen D21-HYBRID build sheet for D21_23 and d_harvester_t."""
    expected = {
        'd_harvester': (179764, 198380, 35, 11192),
        'd_harvester_t': (171344, 189960, 34, 10880),
    }[game]
    expected_ext_tris, expected_tris, expected_glow_objs, expected_glow_tris = expected

    assert deathless_E12.SHEET['round'] == 'D21-HYBRID', deathless_E12.SHEET
    assert 'd_harvester_t' in deathless_E12.VARIANTS, 'missing d_harvester_t variant builder'
    assert ship.own_surface_finish is True and ship.interior_kit_off is True

    ext_meshes = [o for o in ship.coll.objects if o.type == 'MESH']
    in_meshes = [o for o in ship.cin.objects if o.type == 'MESH']
    by_name = {o.name: o for o in ext_meshes}

    hull = by_name.get('deathless_E12_hull')
    assert hull is not None, f'{game}: missing closed block_shell deathless_E12_hull'
    assert [m.name for m in hull.data.materials] == ['shade'], f'{game}: unexpected block_shell materials'
    skin = hull.modifiers.get('skin')
    assert skin is not None and skin.type == 'SOLIDIFY', f'{game}: missing SOLIDIFY skin modifier on block_shell'
    assert abs(skin.thickness - 0.15) < 1e-6 and skin.offset == -1.0, f'{game}: unexpected skin thickness/offset'
    assert skin.use_rim is True and skin.use_rim_only is True, f'{game}: block_shell skin must be rim-only'
    wn = hull.modifiers.get('weighted normals')
    assert wn is not None and wn.type == 'WEIGHTED_NORMAL' and wn.keep_sharp is True, (
        f'{game}: missing keep_sharp WEIGHTED_NORMAL on block_shell'
    )

    for legacy in ('E12_saddle1', 'E12_saddle2', 'E12_roofstep', 'E12_core_gyro_band',
                   'C1_reactor_ecore', 'S1p_mount_gunv'):
        assert legacy not in by_name, f'{game}: deleted pre-hybrid procedural mesh returned: {legacy}'
    assert not any('block_shell' in o.name for o in in_meshes), f'{game}: doubled interior liner for block_shell'

    glow_zones = set(stack.GLOW)
    covered = set(stack.ZONES) | glow_zones
    for ob in ext_meshes:
        mats = [m.name for m in ob.data.materials if m]
        assert len(mats) == 1 and mats[0] in covered, f'{game}: {ob.name} has uncovered materials {mats}'
        assert 'UVMap' in ob.data.uv_layers, f'{game}: {ob.name} missing UVMap'

    assert len(in_meshes) == 24, f'{game}: expected 24 interior meshes, got {len(in_meshes)}'
    in_by_name = {o.name: o for o in in_meshes}
    for ob in in_meshes:
        assert ob.get('role') == 'interior' and ob.get('inside') is True, f'{game}: bad interior role on {ob.name}'
        assert ob.get('interior_kit') == 3, f'{game}: bad interior_kit on {ob.name}'
        assert abs(float(ob.get('wreck_skin_ratio', 0.0)) - 0.15 / ship.length) < 1e-6, (
            f'{game}: bad wreck_skin_ratio on {ob.name}'
        )
    lamp_ob = in_by_name.get('E12_in_engine_room_violet_bus')
    assert lamp_ob is not None and lamp_ob.get('bay_member') == 'lamp' and lamp_ob.get('dress_of') == 'in_engine_room'
    assert in_by_name['E12_in_engine_room_frame'].get('bay_member') == 'frame'
    assert in_by_name['E12_in_engine_room_machinery'].get('bay_member') == 'hardware'
    assert in_by_name['E12_in_seam_B1_frame'].get('bay_member') == 'truss'
    for tag in ('Q1p', 'Q1s', 'Q2p', 'Q2s'):
        fairing = by_name[f'E12_{tag}_shade2']
        assert fairing.get('role') == 'hull' and fairing.get('machine') == 0, f'{game}: {fairing.name} must be hull'
        port = by_name[f'E12_{tag}_port_gunv']
        assert port.get('part_kind') == 'thruster' and port.get('machine') == 1, f'{game}: {port.name} must be thruster'

    ext_tris = sum(_mesh_tris(o.data) for o in ext_meshes)
    assert ext_tris == expected_ext_tris, f'{game}: expected {expected_ext_tris} ext tris, got {ext_tris}'
    total_tris = ext_tris + sum(_mesh_tris(o.data) for o in in_meshes)
    assert total_tris == expected_tris, f'{game}: expected {expected_tris} tris, got {total_tris}'

    glow_objs = [o for o in ext_meshes if o.data.materials and o.data.materials[0].name in glow_zones]
    assert len(glow_objs) == expected_glow_objs, (
        f'{game}: expected {expected_glow_objs} standalone glow objects, got {len(glow_objs)}'
    )
    glow_tris = sum(_mesh_tris(o.data) for o in glow_objs)
    assert glow_tris == expected_glow_tris, f'{game}: expected {expected_glow_tris} glow tris, got {glow_tris}'
    assert all(_mesh_tris(o.data) > 0 for o in glow_objs), f'{game}: dropped empty glow object'

    for arc, _, _ in deathless_E12.ARCS_T:
        for side in ('p', 's'):
            prefix = f'E12_arc_{arc}_{side}_'
            assert any(n.startswith(prefix) for n in by_name), f'{game}: missing arc group {prefix}'
            corona = by_name.get(f'E12_arc_{arc}_{side}_corona_corona')
            assert corona is not None, f'{game}: missing arc corona strip for {arc}_{side}'
            assert 0.5 <= float(corona.get('corona_gain', 1.0)) <= 0.75, f'{game}: bad corona_gain on {corona.name}'

    for side in ('p', 's'):
        for idx in range(1, 5):
            assert f'E12_S{idx}{side}_filament_corona' in by_name, f'{game}: missing split-arch filament S{idx}{side}'
        for idx in range(1, 4):
            assert f'E12_R{idx}{side}_filament_corona' in by_name, f'{game}: missing ring-gap filament R{idx}{side}'

    core = by_name.get('E12_C1_reactor_ecore')
    assert core is not None and core.get('role') == 'reactor', f'{game}: missing E12_C1_reactor_ecore'
    assert 0.5 <= float(core.get('core_gain', 1.0)) <= 0.75, f'{game}: bad core_gain on {core.name}'
    assert 'E12_C1_gyro_line_corona' in by_name, f'{game}: missing E12_C1_gyro_line_corona'
    assert 'E12_A1_lens_lens' in by_name and 'E12_A1_eye_corona_corona' in by_name, f'{game}: missing A1 glow optics'

    if game == 'd_harvester':
        assert 'E12_T1_pulse_corona' in by_name and 'E12_bow_blade_shade2' not in by_name
        a1_lens = by_name['E12_A1_lens_lens']
        assert a1_lens.get('role') == 'body' and a1_lens.get('part_kind') == 'spinal'
        assert a1_lens.get('gun_fixed') == 1 and a1_lens.get('turret') == 0
    else:
        assert 'E12_T1_pulse_corona' not in by_name and 'E12_bow_blade_shade2' in by_name
        for nm in ('E12_A1_lens_lens', 'E12_A1_eye_corona_corona'):
            ob = by_name[nm]
            assert ob.get('role') == 'turn' and ob.get('part_kind') == 'gun' and ob.get('turret') == 1
            assert ob.parent is not None and ob.parent.name == 'A1_turret', f'{game}: {nm} missing A1_turret parent'

    print(
        f'PASS Eclipse: D21-HYBRID ({game}) verified '
        f'(tris={total_tris}, glow_objs={len(glow_objs)}, glow_tris={glow_tris}, rim_only_skin=SOLIDIFY)'
    )
    return [o for o in ext_meshes if o.name.startswith('E12_arc_') and o.data.materials[0].name not in glow_zones]


def check_d22_hybrid(ship):
    """Validate the approved frozen D22-HYBRID build sheet for D22_23 (deathless_E11)."""
    from interior_trim import role_of

    assert len(deathless_E11.HYBRID_FILES) == 7, deathless_E11.HYBRID_FILES
    assert ship.interior_kit_off is True

    ext_meshes = [o for o in ship.coll.objects if o.type == 'MESH']
    in_meshes = [o for o in ship.cin.objects if o.type == 'MESH']
    by_name = {o.name: o for o in ext_meshes}

    hull = by_name.get('E11_lid_upper_shade')
    assert hull is not None, 'd_boss: missing closed upper lid E11_lid_upper_shade'
    assert [m.name for m in hull.data.materials] == ['shade'], 'd_boss: unexpected upper lid materials'
    skin = hull.modifiers.get('skin')
    assert skin is not None and skin.type == 'SOLIDIFY', 'd_boss: missing SOLIDIFY skin modifier on E11_lid_upper_shade'
    assert abs(skin.thickness - 0.22) < 1e-6 and skin.offset == -1.0, 'd_boss: unexpected skin thickness/offset'
    assert skin.use_rim is True and skin.use_rim_only is True, 'd_boss: lid skin must be rim-only'

    for legacy in ('deathless_E11_hull', 'E11_crescent_blade', 'E11_crescent_upper', 'E11_crescent_root',
                   'E11_tier1', 'E11_barb1', 'E11_barb2', 'E11_band', 'E11_belt', 'E11_skirt'):
        assert legacy not in by_name, f'd_boss: deleted pre-hybrid procedural mesh returned: {legacy}'

    glow_zones = set(stack.GLOW)
    covered = set(stack.ZONES) | glow_zones
    for ob in ext_meshes:
        mats = [m.name for m in ob.data.materials if m]
        assert len(mats) == 1 and mats[0] in covered, f'd_boss: {ob.name} has uncovered materials {mats}'
        assert 'UVMap' in ob.data.uv_layers, f'd_boss: {ob.name} missing UVMap'
        if mats[0] in ('etrim', 'eobs'):
            pf = ob.data.attributes.get('ps_frame')
            assert pf is not None and pf.domain == 'CORNER', f'd_boss: {ob.name} missing CORNER ps_frame'

    assert len(in_meshes) == 44, f'd_boss: expected 44 interior meshes, got {len(in_meshes)}'
    for ob in in_meshes:
        assert ob.get('role') == 'interior' and ob.get('inside') is True, f'd_boss: bad interior role on {ob.name}'
        assert ob.get('interior_kit') == 3, f'd_boss: bad interior_kit on {ob.name}'
        assert abs(float(ob.get('wreck_skin_ratio', 0.0)) - 0.22 / ship.length) < 1e-6, (
            f'd_boss: bad wreck_skin_ratio on {ob.name}'
        )
        assert 'UVMap' in ob.data.uv_layers, f'd_boss: interior {ob.name} missing UVMap'
        mat = ob.data.materials[0]
        assert mat.get('interior_zone') == ob.get('zone'), f'd_boss: bad interior_zone on {ob.name}'
        assert mat.get('interior_role') == role_of(ob.get('zone')), f'd_boss: bad interior_role on {ob.name}'

    ext_tris = sum(_mesh_tris(o.data) for o in ext_meshes)
    in_tris = sum(_mesh_tris(o.data) for o in in_meshes)
    total_tris = ext_tris + in_tris
    assert ext_tris == 165716, f'd_boss: expected 165716 ext tris, got {ext_tris}'
    assert in_tris == 31946, f'd_boss: expected 31946 interior tris, got {in_tris}'
    assert total_tris == 197662, f'd_boss: expected 197662 total tris, got {total_tris}'

    glow_objs = [o for o in ext_meshes if o.data.materials and o.data.materials[0].name in glow_zones]
    assert len(glow_objs) == 39, f'd_boss: expected 39 standalone glow objects, got {len(glow_objs)}'
    glow_tris = sum(_mesh_tris(o.data) for o in glow_objs)
    assert glow_tris == 10800, f'd_boss: expected 10800 glow tris, got {glow_tris}'
    assert all(_mesh_tris(o.data) > 0 for o in glow_objs), 'd_boss: dropped empty glow object'

    for drive in ('E1_body_corona', 'E2_body_corona', 'E3_body_corona'):
        ob = by_name.get(drive)
        assert ob is not None and ob.get('part_kind') == 'engine' and ob.get('machine') == 1, f'd_boss: missing {drive}'
    assert 'C1_body_ecore' in by_name and by_name['C1_body_ecore'].get('machine') == 0
    for nm in ('A1_body_lens', 'A1_body_corona'):
        ob = by_name.get(nm)
        assert ob is not None and ob.get('part_kind') == 'spinal' and ob.get('gun_fixed') == 1 and ob.get('turret') == 0
    for turret in ('T1', 'T2', 'F1'):
        turns = [o for o in ext_meshes if o.get('grp') == turret and o.get('role') == 'turn']
        assert turns, f'd_boss: missing turning meshes for {turret}'
        for ob in turns:
            assert ob.get('part_kind') == 'gun' and ob.get('turret') == 1
            assert ob.parent is not None and ob.parent.name == f'{turret}_turret', f'd_boss: {ob.name} missing pivot parent'
    assert len(ship.masses) == 13, f'd_boss: expected 13 registered masses, got {len(ship.masses)}'

    print(
        f'PASS Eclipse: D22-HYBRID (d_boss) verified '
        f'(tris={total_tris}, glow_objs={len(glow_objs)}, glow_tris={glow_tris}, rim_only_skin=SOLIDIFY)'
    )
    return [o for o in ext_meshes if o.name.startswith('E11_shade_blade_')]


def check_ring():
    ship = variants.build(deathless_E12)
    arcs = check_d21_hybrid(ship, 'd_harvester')
    report_floor_density('D21_23 ring arcs', arcs)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    ship_t = variants.build(deathless_E12, game='d_harvester_t')
    check_d21_hybrid(ship_t, 'd_harvester_t')
    bpy.ops.wm.read_factory_settings(use_empty=True)
    check_mote()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    reference = variants.build(deathless_E15)
    report_floor_density('E15 r20 guard hoop', [reference.coll.objects['Guard hoop']])
    bpy.ops.wm.read_factory_settings(use_empty=True)
    ship_e11 = variants.build(deathless_E11)
    check_d22_hybrid(ship_e11)


def check_d9_hybrid(ship, game):
    """Validate the approved frozen D9-HYBRID 5C build sheet for D9_23 and d_scythe_s."""
    expected = {
        'd_scythe': (187540, 237918, 26, 11052),
        'd_scythe_s': (200652, 251030, 28, 11364),
    }[game]
    expected_ext_tris, expected_tris, expected_glow_objs, expected_glow_tris = expected

    assert deathless_E13.SHEET['round'] == 'D9-HYBRID 5C', deathless_E13.SHEET
    assert 'd_scythe_s' in deathless_E13.VARIANTS, 'missing d_scythe_s variant builder'
    assert ship.own_surface_finish is True and ship.interior_kit_off is True

    ext_meshes = [o for o in ship.coll.objects if o.type == 'MESH']
    in_meshes = [o for o in ship.cin.objects if o.type == 'MESH']
    by_name = {o.name: o for o in ext_meshes}

    hull = by_name.get('deathless_E13_hull')
    assert hull is not None, f'{game}: missing closed dart shell deathless_E13_hull'
    assert [m.name for m in hull.data.materials] == ['shade'], f'{game}: unexpected hull materials'
    skin = hull.modifiers.get('skin')
    assert skin is not None and skin.type == 'SOLIDIFY', f'{game}: missing SOLIDIFY skin modifier on hull'
    assert abs(skin.thickness - deathless_E13.SHELL) < 1e-6 and skin.offset == -1.0, f'{game}: unexpected skin thickness/offset'
    assert skin.use_rim is True and skin.use_rim_only is True, f'{game}: hull skin must be rim-only'

    for legacy in ('E13_blade_crest', 'E13_blade_inner_p', 'E13_layer_crest', 'C1_reactor_ecore'):
        assert legacy not in by_name, f'{game}: deleted pre-hybrid procedural mesh returned: {legacy}'
    assert not any('dart_upper' in o.name for o in in_meshes), f'{game}: doubled interior liner for dart_upper'

    glow_zones = set(stack.GLOW)
    covered = set(stack.ZONES) | glow_zones
    for ob in ext_meshes:
        mats = [m.name for m in ob.data.materials if m]
        assert len(mats) == 1 and mats[0] in covered, f'{game}: {ob.name} has uncovered materials {mats}'
        assert 'UVMap' in ob.data.uv_layers, f'{game}: {ob.name} missing UVMap'

    assert len(in_meshes) == 40, f'{game}: expected 40 interior meshes, got {len(in_meshes)}'
    in_by_name = {o.name: o for o in in_meshes}
    for ob in in_meshes:
        assert ob.get('role') == 'interior' and ob.get('inside') is True, f'{game}: bad interior role on {ob.name}'
        assert ob.get('interior_kit') == 3, f'{game}: bad interior_kit on {ob.name}'
        assert abs(float(ob.get('wreck_skin_ratio', 0.0)) - deathless_E13.SHELL / ship.length) < 1e-6, (
            f'{game}: bad wreck_skin_ratio on {ob.name}'
        )
    for key, member in (
        ('E13_in_switch_frame_frame', 'frame'),
        ('E13_in_switch_hardware_machinery', 'hardware'),
        ('E13_in_switch_lamp_violet_bus', 'lamp'),
    ):
        ob = in_by_name.get(key)
        assert ob is not None and ob.get('bay_member') == member and ob.get('dress_of') == 'in_capacitors', (
            f'{game}: bad Kit 3 switch metadata on {key}'
        )

    ext_tris = sum(_mesh_tris(o.data) for o in ext_meshes)
    assert ext_tris == expected_ext_tris, f'{game}: expected {expected_ext_tris} ext tris, got {ext_tris}'
    total_tris = ext_tris + sum(_mesh_tris(o.data) for o in in_meshes)
    assert total_tris == expected_tris, f'{game}: expected {expected_tris} tris, got {total_tris}'

    glow_objs = [o for o in ext_meshes if o.data.materials and o.data.materials[0].name in glow_zones]
    assert len(glow_objs) == expected_glow_objs, (
        f'{game}: expected {expected_glow_objs} standalone glow objects, got {len(glow_objs)}'
    )
    glow_tris = sum(_mesh_tris(o.data) for o in glow_objs)
    assert glow_tris == expected_glow_tris, f'{game}: expected {expected_glow_tris} glow tris, got {glow_tris}'
    assert all(_mesh_tris(o.data) > 0 for o in glow_objs), f'{game}: dropped empty glow object'

    blades = []
    for tag in ('ip', 'is', 'op', 'os'):
        body = by_name.get(f'E13_blade_{tag}_body_shade')
        line = by_name.get(f'E13_blade_{tag}_line_corona')
        assert body is not None and line is not None, f'{game}: missing scythe blade {tag} body or corona'
        assert 0.5 <= float(line.get('corona_gain', 1.0)) <= 0.7, f'{game}: bad corona_gain on {line.name}'
        blades.append(body)

    core = by_name.get('E13_C1_reactor_ecore')
    assert core is not None and core.get('role') == 'reactor', f'{game}: missing E13_C1_reactor_ecore'
    assert 0.5 <= float(core.get('core_gain', 1.0)) <= 0.7, f'{game}: bad core_gain on {core.name}'
    assert by_name['E13_C1_stay_gunv'].get('machine') == 0, f'{game}: C1 stay must be non-machine structure'
    drive = by_name.get('E13_E1_ring_drive')
    assert drive is not None and drive.get('part_kind') == 'engine' and drive.get('machine') == 1
    t1_pulse = by_name.get('E13_T1_pulse_corona')
    assert t1_pulse is not None and t1_pulse.get('role') == 'turn' and t1_pulse.get('turret') == 1
    assert t1_pulse.parent is not None and t1_pulse.parent.name == 'T1_turret'

    if game == 'd_scythe':
        assert not any('E13_G1_' in n or 'E13_seat_G1_' in n for n in by_name), f'{game}: unexpected G1 mesh on base D9_23'
    else:
        for nm in ('E13_G1_pulse_corona', 'E13_G1_sight_glass_glass'):
            ob = by_name.get(nm)
            assert ob is not None and ob.get('role') == 'turn' and ob.get('part_kind') == 'gun' and ob.get('turret') == 1
            assert ob.parent is not None and ob.parent.name == 'G1_turret', f'{game}: {nm} missing G1_turret parent'
        seat_g1 = by_name.get('E13_seat_G1_shade')
        assert seat_g1 is not None and seat_g1.get('role') == 'mount' and seat_g1.get('machine') == 1

    print(
        f'PASS Eclipse: D9-HYBRID 5C ({game}) verified '
        f'(tris={total_tris}, glow_objs={len(glow_objs)}, glow_tris={glow_tris}, rim_only_skin=SOLIDIFY)'
    )
    return blades


def check_mote():
    ship = variants.build(deathless_E13)
    blades = check_d9_hybrid(ship, 'd_scythe')
    report_floor_density('D9_23 scythe blades', blades)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    ship_s = variants.build(deathless_E13, game='d_scythe_s')
    check_d9_hybrid(ship_s, 'd_scythe_s')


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
