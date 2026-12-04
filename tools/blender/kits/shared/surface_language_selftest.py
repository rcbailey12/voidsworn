
"""R540 shape checks. Run with Blender in background mode and --python-exit-code 1."""
import sys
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
    armour, (rivets, _), courses = sunward.forged_plates(
        rings, [0], (.36, .4), (.03, .08), {'siron': 1}, step_every=4)
    assert courses and rivets
    vertices, faces = armour['siron']
    assert min(v[2] for v in vertices) < 0 < max(v[2] for v in vertices) <= .031
    # There is a long strake and a thin crosswise tapered buttress, with outward top winding.
    decks = [[vertices[i] for i in face] for face in faces if all(vertices[i][2] > 0 for i in face)]
    assert any(extent(v, 0) > 3 * extent(v, 1) for v in decks)
    assert any(extent(v, 1) > max(.14, 2 * extent(v, 0)) for v in decks)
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
    wedge = ship.coll.objects[hegemony_H10.CODE + '_wedge'].data
    wedge.calc_loop_triangles()
    tris = [tuple(t.vertices) for t in wedge.loop_triangles]
    skin = BVHTree.FromPolygons([v.co for v in wedge.vertices], tris, all_triangles=True)
    up = Vector((0, 0, 1))
    samples = []
    strips = set()
    at_break = set()
    n = len(hegemony_H10.ring(hegemony_H10.XB))
    for obj in ship.coll.objects:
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
    from eclipse import stack as eclipse_finish
    from hegemony import stack as meridian_finish
    from voidsworn import stack as sunward_finish
    from paint_stack import patchwork, zone_material

    mask = bpy.data.images.new('dummy_masks', 4, 4)
    unstyled = object()
    assert patchwork(None, object(), unstyled, 1) == (unstyled, None)
    # Meridian bands come from the sheet. Supply one for the synthetic hull.
    meridian_finish.module_bands = lambda: [(-.1, .1, -.2, .2, -.3, .3, -.01, .01)]
    for stack, zone in ((sunward_finish, 'siron'), (eclipse_finish, 'violet'), (meridian_finish, 'hgrey')):
        material = zone_material(stack, zone, 'H', mask, {'scuffs': mask, 'rivets': mask}, [], None, [])
        heights = [node for node in material.node_tree.nodes if node.label == 'NORMAL_PATCHWORK_HEIGHT']
        assert len(heights) == 1 and heights[0].outputs[0].is_linked
        assert all(link.to_node.operation == 'SUBTRACT' for link in heights[0].outputs[0].links)
    print('PASS R540: all three default material graphs bake their seams as cuts')


if __name__ == '__main__':
    check()
    check_h10_inlays()
    check_materials()

