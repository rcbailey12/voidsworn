"""Run with Blender in background mode and --python-exit-code 1."""
from pathlib import Path
import sys

import bpy
from mathutils.bvhtree import BVHTree

KITS = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(KITS), str(KITS / 'shared'), str(KITS.parent / 'build_sheets')]

from eclipse import stack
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
    assert col != base and cuts != base, 'machined shoulders and groove depth are separate from the coat'
    assert not any(n.type == 'TEX_NOISE' for n in ctx.nt.nodes)
    keys = ('grain', 'mottle_range', 'side_dark', 'rough_grain', 'coat_roughness', 'scuff', 'wear', 'grime', 'ao_dark')
    for zone in ('shade', 'shade2', 'violet', 'mauve', 'lilac'):
        coat = stack.ZONES[zone]
        assert not any(coat.get(k, stack.LAYERS.get(k, 0)) for k in keys), zone
        assert coat['patchwork'] > 0 and coat['rough'] < .40
    print('PASS Eclipse: constant polished coat with separate tool cuts')


def values(mesh):
    return [p.value for p in mesh.attributes['ps_arc_etch'].data]


def check_ring():
    ship = variants.build(deathless_E12)
    objs = ship.coll.objects
    arcs = [objs[f'E12_arc_{arc}_{side}'] for arc, _, _ in deathless_E12.ARCS_T for side in ('p', 's')]
    for arc in arcs:
        mesh = arc.data
        track = values(mesh)
        along = mesh.attributes['ps_arc_along'].data
        etched = []
        for face in mesh.polygons:
            coords = [track[i] for i in face.loop_indices]
            if all(v == 2 for v in coords):
                continue
            assert min(coords) < 1 < max(coords), 'a cut must cross the face, not wander along it'
            assert abs(sum(coords) / 4 - 1) < 1e-6
            stations = [along[i].value for i in face.loop_indices]
            assert len(set(stations)) == 2 and min(stations) < max(stations), 'missing ring-local along-track length'
            etched.append(face)
        assert len(etched) == 3 * (len(mesh.vertices) // 8 - 1), arc.name
        inlays = [o for o in objs if o.name.startswith(arc.name + '_panels_')]
        assert inlays and all(.9 < v < 1.1 for o in inlays for v in values(o.data))
        for obj in inlays:
            assert all(0 <= v.value <= max(k.value for k in along) for v in obj.data.attributes['ps_arc_along'].data)
        skin = BVHTree.FromPolygons([v.co for v in mesh.vertices], [f.vertices[:] for f in etched])
        foot = objs[arc.name + '_clamps_gunv'].data
        cap = objs[arc.name + '_clamps_shade2'].data
        assert len(foot.vertices) == len(cap.vertices) >= 8
        assert all(0.009 < skin.find_nearest(v.co)[3] < .031 for i, v in enumerate(foot.vertices) if i % 8 < 4), arc.name
        assert all(v == 2 for m in (foot, cap) for v in values(m)), 'clamps must not inherit armour etches'
        assert any(o.name.startswith(arc.name.replace('_arc_', '_frame_') + '_') for o in objs), arc.name

    # Stage 5 joins the ship into a bake source. Curved tracks and unmarked
    # hull must still be distinct after that join.
    joined = bake_copy([objs['E12_arc_fore_p'], objs['E12_spine_fore']], 'eclipse_etch_bake')
    track = values(joined.data)
    assert 0.0 in track and 2.0 in track and any(.9 < v < 1 for v in track)
    along = joined.data.attributes['ps_arc_along'].data
    assert any(v.value > 0 for v in along) and all(a.value == 0 for a, t in zip(along, track) if t == 0)
    print('PASS Eclipse: eight ring segments retain frames and seated clamps, and etch tracks survive the bake join')


if __name__ == '__main__':
    check_finish()
    check_ring()
