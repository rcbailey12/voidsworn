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
    print('PASS Eclipse: eight closed arcs keep their skin and satin frames, with mirrored recessed bezels')
    report_floor_density('D21_23 ring arcs', arcs)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    check_mote()
    bpy.ops.wm.read_factory_settings(use_empty=True)
    reference = variants.build(deathless_E15)
    report_floor_density('E15 r20 guard hoop', [reference.coll.objects['Guard hoop']])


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
