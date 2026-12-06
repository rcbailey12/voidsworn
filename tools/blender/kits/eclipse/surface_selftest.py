"""Run with Blender in background mode and --python-exit-code 1.

Pass `-- path/to/E12.blend` to also measure the full stage 5 bake.
"""
from pathlib import Path
import sys
from unittest.mock import patch

import bpy
import bmesh
import numpy as np
from mathutils.bvhtree import BVHTree

KITS = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(KITS), str(KITS / 'shared'), str(KITS.parent / 'build_sheets')]

from eclipse import stack
from eclipse.machining import BAND_FINISH, CUT_MASK, machine
from paint_stack import Ctx, _emit_switch, _target, bake, bake_copy, new_image, node, np_image, zone_material
from ships import deathless_E12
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
    assert col != base and cuts is None, 'the finish must follow the real cuts'
    assert {n.attribute_name for n in ctx.nt.nodes if n.type == 'ATTRIBUTE'} == {CUT_MASK, BAND_FINISH}
    assert sum(n.type == 'TEX_NOISE' for n in ctx.nt.nodes) == 1  # normal-only polish
    keys = ('grain', 'mottle_range', 'side_dark', 'rough_grain', 'coat_roughness', 'scuff', 'wear', 'grime', 'ao_dark')
    for zone in ('shade', 'shade2', 'violet', 'mauve', 'lilac'):
        coat = stack.ZONES[zone]
        assert not any(coat.get(k, stack.LAYERS.get(k, 0)) for k in keys), zone
        assert coat['patchwork'] > 0 and coat['rough'] < .40
    print('PASS Eclipse: constant polished coat with no projected seam')


def check_bright_swatch():
    # Bake the actual zone graph with three equal UV strips: plate, wall,
    # floor. Give all three a full edge mask to catch leaks into recesses.
    mesh = bpy.data.meshes.new('cut_finish_swatch')
    mesh.from_pydata([(x, y, 0) for x in range(4) for y in (0, 1)], [],
                     [(2*i, 2*i+2, 2*i+3, 2*i+1) for i in range(3)])
    obj = bpy.data.objects.new(mesh.name, mesh)
    bpy.context.scene.collection.objects.link(obj)
    cut = mesh.attributes.new(CUT_MASK, 'FLOAT', 'CORNER')
    cut.data.foreach_set('value', np.repeat((0., .38, 1.), 4).astype(np.float32))
    uv = mesh.uv_layers.new()
    for loop in mesh.loops:
        x, y, _ = mesh.vertices[loop.vertex_index].co
        uv.data[loop.index].uv = x / 3, y
    mesh.update()
    mask = np_image('full_edge_mask', np.ones((4, 4, 4)), colour=False)
    assert not getattr(stack, 'EMISSIVE_ATLAS', False), 'armour must not get an emissive atlas'
    im = new_image('cut_finish_albedo', 96, float_buffer=True)
    scene = bpy.context.scene
    scene.render.engine = 'CYCLES'
    scene.cycles.device = 'CPU'
    scene.cycles.samples = 1

    def swatch():
        material = zone_material(stack, 'violet', 'H', mask, {'scuffs': mask}, [], None, [])
        assert not has_emission(material), 'armour must not emit light'
        mesh.materials.clear()
        mesh.materials.append(material)
        _target([material], im)
        _emit_switch(material, 'ALBEDO')
        bake(obj, 'EMIT', 0)
        return np.reshape(im.pixels[:], (96, 96, im.channels))[..., :3]

    with patch.object(stack, 'METAL_VALUE_GAIN', 1.):
        before = swatch()
    pixels = swatch()
    check_albedo('Eclipse cut finish', pixels)
    samples = pixels[48, (16, 48, 80)]
    plate, wall, floor = samples
    old_plate, old_wall, old_floor = before[48, (16, 48, 80)] @ stack._LUMA
    new_plate, new_wall, new_floor = samples @ stack._LUMA
    assert new_plate >= 2 * old_plate > 0, 'plate face stayed near the old base value'
    assert new_wall / new_plate <= old_wall / old_plate + .01, 'chamfer lost its value step'
    assert new_floor / new_plate <= old_floor / old_plate + .01, 'groove floor lost its value step'
    assert np.all(plate > wall) and np.all(wall > floor), (plate, wall, floor)
    expected = (samples @ stack._LUMA)[:, None] * np.asarray(stack.METAL_HUE)
    assert np.allclose(samples, expected, atol=1.5 / 255), f'painted wall or floor changed the metal hue: {samples}'
    print(f'PASS Eclipse: plate value {old_plate:.4f} to {new_plate:.4f}, cut value steps and no emission retained')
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
    machine(obj, 14.5, {}, service=True)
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
    ship = variants.build(deathless_E12)
    objs = ship.coll.objects
    arcs = [objs[f'E12_arc_{arc}_{side}'] for arc, _, _ in deathless_E12.ARCS_T for side in ('p', 's')]
    for arc in arcs:
        mesh = arc.data
        assert values(mesh, CUT_MASK) == {0., .38, 1.}, arc.name
        polish = values(mesh, BAND_FINISH)
        assert min(polish) == 0. and 0. < max(polish) <= 1., (arc.name, polish)
        assert not any(o.name.startswith(arc.name + '_panels_') for o in objs), 'inlay obscures the cut skin'
        skin = BVHTree.FromPolygons([v.co for v in mesh.vertices], [f.vertices[:] for f in mesh.polygons])
        foot = objs[arc.name + '_clamps_gunv'].data
        cap = objs[arc.name + '_clamps_shade2'].data
        assert any(o.name.startswith(arc.name.replace('_arc_', '_frame_') + '_') for o in objs), arc.name
        assert len(foot.vertices) >= 8 and len(cap.vertices) >= 8, arc.name
        assert all(skin.find_nearest(v.co)[3] < .06 for i, v in enumerate(foot.vertices[:8]) if i < 4), arc.name

    # Stage 5 joins cut and untouched surfaces. Its colour, AO and roughness
    # masks must remain attached to the exact cut faces after that join.
    joined = bake_copy([objs['E12_arc_fore_p'], objs['E12_corona_fore_p']], 'eclipse_etch_bake')
    assert values(joined.data, CUT_MASK) == {0., .38, 1.}
    assert values(joined.data, BAND_FINISH) == values(objs['E12_arc_fore_p'].data, BAND_FINISH) | {0.}
    print('PASS Eclipse: eight ring segments retain seated hardware and the cut mask survives the bake join')


if __name__ == '__main__':
    check_solid()
    check_finish()
    check_bright_swatch()
    check_ring()
    if '--' in sys.argv:
        check_painted_ship(Path(sys.argv[sys.argv.index('--') + 1]).resolve())
