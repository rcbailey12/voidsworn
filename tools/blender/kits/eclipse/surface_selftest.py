"""Run with Blender in background mode and --python-exit-code 1."""
from pathlib import Path
import sys

import bpy
import bmesh
from mathutils.bvhtree import BVHTree

KITS = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(KITS), str(KITS / 'shared'), str(KITS.parent / 'build_sheets')]

from eclipse import stack
from eclipse.machining import BAND_FINISH, CUT_MASK, machine
from paint_stack import Ctx, bake_copy, node
from ships import deathless_E12
import variants


def check_finish():
    material = bpy.data.materials.new('eclipse_etch_test')
    material.use_nodes = True
    mask = bpy.data.images.new('dummy_masks', 4, 4)
    ctx = Ctx(material.node_tree, mask, stack.SCALE)
    base = node(ctx.nt, 'ShaderNodeRGB').outputs[0]
    col, cuts = stack.panel_nodes(ctx, base, 1.0)
    assert col != base and cuts is None, 'only the real bevel gets the exposed alloy finish'
    assert {n.attribute_name for n in ctx.nt.nodes if n.type == 'ATTRIBUTE'} == {CUT_MASK, BAND_FINISH}
    assert sum(n.type == 'TEX_NOISE' for n in ctx.nt.nodes) == 1  # normal-only polish
    keys = ('grain', 'mottle_range', 'side_dark', 'rough_grain', 'coat_roughness', 'scuff', 'wear', 'grime', 'ao_dark')
    for zone in ('shade', 'shade2', 'violet', 'mauve', 'lilac'):
        coat = stack.ZONES[zone]
        assert not any(coat.get(k, stack.LAYERS.get(k, 0)) for k in keys), zone
        assert coat['patchwork'] > 0 and coat['rough'] < .40
    print('PASS Eclipse: constant polished coat, with exposed alloy only on cut bevels')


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
    check_ring()
