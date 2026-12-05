
"""R540 shape checks. Run with Blender in background mode and --python-exit-code 1."""
import sys
from collections import Counter
from pathlib import Path

from mathutils import Vector

KITS = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(KITS / 'shared'), str(KITS)]

from eclipse import parts as eclipse
from hegemony import parts as meridian
from voidsworn import parts as sunward

# A flat deck, one face of an actual open-ended loft. Thickness values passed
# by older sheets deliberately exceed the R540 relief on all three kits.
rings = [[(x, 1., 0.), (x, -1., 0.), (x, -1., -1.), (x, 1., -1.)] for x in (0., 4.)]


def extent(vertices, axis):
    return max(p[axis] for p in vertices) - min(p[axis] for p in vertices)


def check_inlay(meshes):
    for vertices, faces in meshes.values():
        assert all(0.0 < v[2] < .001 for v in vertices), 'inlay stands proud of the deck'
        for face in faces:
            assert len(face) == 4, 'inlays must not contain a slab side or underside'
            a, b, c = (Vector(vertices[i]) for i in face[:3])
            assert (b - a).cross(c - a).z > 0, 'inlay faces away from the deck'


def check():
    # Closely spaced hull stations must not turn the strakes into tiles.
    fine_rings = [[(i / 4, y, z) for _, y, z in rings[0]] for i in range(17)]
    armour, (rivets, _), courses = sunward.forged_plates(
        fine_rings, [0], (.36, .4), (.03, .08), {'siron': 1}, step_every=4)
    assert courses and rivets
    vertices, faces = armour['siron']
    assert min(v[2] for v in vertices) < 0 < max(v[2] for v in vertices) <= .137
    top = [f for f in faces if all(abs(vertices[i][2] - .075) < 1e-6 for i in f)]
    # Consecutive top faces share the cross edge at each internal loft station.
    edges = Counter(tuple(sorted((a, b))) for f in top for a, b in zip(f, f[1:] + f[:1])
                    if abs(vertices[a][0] - vertices[b][0]) < 1e-6)
    assert sum(n == 2 for n in edges.values()) >= 12, 'strakes close at hull stations'
    decks = [[vertices[i] for i in face] for face in top]
    assert any(extent([vertices[i] for i in face], 1) > extent([vertices[i] for i in face], 0)
               for face in faces if all(vertices[i][2] > .12 for i in face))
    assert max(p[2] for p in rivets) > .08, 'rivets must clear the strake face'
    studs = [v for v in rivets if v[2] > .08]
    assert any(v[1] > .85 for v in studs) and any(v[1] < -.85 for v in studs), 'missing edge rivets'
    assert any(v[2] > .13 for v in rivets), 'missing raised rib rivets'
    assert any(.075 < v[2] < .095 for v in vertices), 'missing shallow strake laps or welds'
    for v in decks:
        a, b, c = map(Vector, v[:3])
        assert (b - a).cross(c - a).z > 0, 'strake top face is backwards'

    bands, fasteners, count = eclipse.even_panels(rings, [0], thick=.08, fasteners=True)
    assert count and not any(fasteners)
    check_inlay(bands)
    for vertices, faces in bands.values():
        assert all(max(vertices[i][1] for i in face) - min(vertices[i][1] for i in face) > 1.9
                   for face in faces), 'Eclipse band was split into square tiles'

    meridian_rings = [rings[0], [(2., y, z) for _, y, z in rings[0]], rings[1]]
    modules, count = meridian.module_panels(meridian_rings, [0], t_big=.1, t_small=.05)
    assert count > 2 and all(mesh[1] for mesh in modules.values())
    check_inlay(modules)
    print('PASS R540: riveted strakes and buttresses, smooth full-width bands, and flush module fields')


def check_h10_inlays():
    from mathutils.bvhtree import BVHTree

    sys.path.insert(0, str(KITS.parent / 'build_sheets'))
    import variants
    from ships import hegemony_H10

    # Build the real sheet, including its keep-outs, and raycast its outer wedge
    # triangles. Do not use deck_z(), which describes the design, not the mesh.
    ship = variants.build(hegemony_H10)
    objects = ship.coll.objects
    wedge = objects[hegemony_H10.CODE + '_wedge'].data
    wedge.calc_loop_triangles()
    tris = [tuple(t.vertices) for t in wedge.loop_triangles]
    skin = BVHTree.FromPolygons([v.co for v in wedge.vertices], tris, all_triangles=True)
    up = Vector((0, 0, 1))
    samples = []
    strips = set()
    at_break = set()
    n = len(hegemony_H10.ring(hegemony_H10.XB))
    substrates = {
        'wedge_deck': wedge, 'wedge_flank': wedge, 'wedge_belly': wedge,
        'rail_p': objects[hegemony_H10.CODE + '_rail_p'].data,
        'rail_s': objects[hegemony_H10.CODE + '_rail_s'].data,
        'belly_step': objects['H10_belly'].data,
    }
    inlays = 0
    for region, mesh in substrates.items():
        mesh.calc_loop_triangles()
        parent = BVHTree.FromPolygons([v.co for v in mesh.vertices],
                                     [tuple(t.vertices) for t in mesh.loop_triangles], all_triangles=True)
        patches = [ob for ob in objects if ob.name.startswith(f'H10_{region}_panels_')]
        assert patches, f'missing H10 {region} inlays'
        for obj in patches:
            for face in obj.data.polygons:
                # A backwards normal bakes AO into the parent hull, blackening
                # the whole module even though the albedo and UVs are valid.
                assert face.area > 0, f'{obj.name} has a collapsed face'
                hit, normal, _, _ = parent.ray_cast(face.center + .005 * face.normal, -face.normal, .01)
                assert hit is not None and face.normal.dot(normal) > .9, (
                    f'{obj.name} face {face.index} disagrees with the parent hull at {tuple(face.center)}')
                inlays += 1
    print(f'PASS R540: all {inlays} H10 inlay faces point out of their parent hull')

    for obj in objects:
        if not obj.name.startswith('H10_wedge_deck_panels_'):
            continue
        points = [v.co for v in obj.data.vertices]
        # Face centres also catch a panel that bridges a crease between its vertices.
        points.extend(p.center for p in obj.data.polygons)
        for point in points:
            hit, _, tri, _ = skin.ray_cast(point + 2 * up, -up)
            assert hit is not None, f'H10 inlay misses the wedge at {tuple(point)}'
            strip = frozenset(i % n for i in tris[tri])
            strips.add(strip)
            if abs(point.x - 4.45) < .001:
                at_break.add(strip)
            samples.append((point.z - hit.z, tuple(point)))
    deck = {frozenset((0, 1)), frozenset((17, 0))}
    shoulders = {frozenset((2, 3)), frozenset((15, 16))}
    assert deck | shoulders <= strips, 'missing H10 deck or shoulder coverage'
    low, point = min(samples)
    high, _ = max(samples)
    assert low > 0, f'H10 inlay under the wedge by {-low:.6f} at {point}'
    assert high < .001, f'H10 inlay stands proud of the wedge by {high:.6f}'
    assert deck | shoulders <= at_break, 'missing inlay split at the H10 shoulder break (x=4.45)'
    print(f'PASS R540: H10 deck and shoulders, {len(samples)} samples, clearance {low:.6f} to {high:.6f}')


def check_materials():
    import bpy
    from unittest.mock import patch
    from eclipse import stack as eclipse_finish
    from hegemony import stack as meridian_finish
    from voidsworn import stack as sunward_finish
    from paint_stack import Ctx, node, patchwork, surface_line, zone_material

    mask = bpy.data.images.new('dummy_masks', 4, 4)
    unstyled = object()
    assert patchwork(None, object(), unstyled, 1) == (unstyled, None)
    swatch = bpy.data.materials.new('eclipse_band_swatch')
    swatch.use_nodes = True
    ctx = Ctx(swatch.node_tree, mask, eclipse_finish.SCALE)
    base = node(ctx.nt, 'ShaderNodeRGB').outputs[0]
    with patch('paint_stack.surface_line', wraps=surface_line) as lines:
        _, cuts = patchwork(ctx, eclipse_finish, base, 1)
    pitches = [call.args[2] for call in lines.call_args_list]
    assert len(pitches) == 8 and len(set(pitches[:5])) == 1, 'Eclipse must keep fine cuts parallel to the original three'
    assert max(call.args[3] for call in lines.call_args_list[3:5]) < lines.call_args_list[0].args[3]
    assert cuts is not None, 'Eclipse still needs recessed etches'
    # Meridian bands come from the sheet. Supply one for the synthetic hull.
    meridian_finish.module_bands = lambda: [(-.1, .1, -.2, .2, -.3, .3, -.01, .01)]
    for stack, zone in ((sunward_finish, 'siron'), (eclipse_finish, 'violet'), (meridian_finish, 'hgrey')):
        material = zone_material(stack, zone, 'H', mask, {'scuffs': mask, 'rivets': mask}, [], None, [])
        heights = [node for node in material.node_tree.nodes if node.label == 'NORMAL_PATCHWORK_HEIGHT']
        assert len(heights) == 1 and heights[0].outputs[0].is_linked
        assert all(link.to_node.operation == 'SUBTRACT' for link in heights[0].outputs[0].links)
        # Tool profiles must reach the exported map channels, not only the
        # Base Color socket used by the procedural preview.
        orm = next(node for node in material.node_tree.nodes if node.label == 'ORM')
        ao = orm.inputs[0].links[0].from_node
        assert ao.label == 'TOOL_PROFILE_AO' and all(socket.is_linked for socket in ao.inputs[:2]), (
            'tool AO is not combined with geometry AO')
        bump = next(node for node in material.node_tree.nodes if node.type == 'BUMP')
        assert bump.inputs['Height'].is_linked and orm.inputs[1].is_linked
    print('PASS R540: all three default material graphs bake shaped tooling into the normal, AO and roughness maps')


if __name__ == '__main__':
    check()
    check_h10_inlays()
    check_materials()

