"""Issue 2411 geometry and material checks. Run with Blender -b --python-exit-code 1 -P."""
from collections import Counter
from pathlib import Path
import sys

import bpy
from mathutils import Vector

KITS = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(KITS), str(KITS / 'shared')]
from geom import swept_rod  # noqa: E402
from hullbreakers import parts, stack  # noqa: E402
from paint_stack import zone_material  # noqa: E402


def triangle_count(faces):
    return sum(len(f) - 2 for f in faces)


def check_closed(verts, faces):
    edges = Counter((a, b) for f in faces for a, b in zip(f, f[1:] + f[:1]))
    assert all(count == edges[b, a] == 1 for (a, b), count in edges.items())
    volume6 = 0.0
    for a, *ring in faces:
        for b, c in zip(ring, ring[1:]):
            va, vb, vc = (Vector(verts[i]) for i in (a, b, c))
            assert (vb - va).cross(vc - va).length > 1e-9
            volume6 += va.dot(vb.cross(vc))
    assert volume6 > 0, 'stock must face outward'


path = [(0, 0, 0), (.1, 0, .01), (.2, 0, -.01), (.3, 0, 0)]
verts, weld = swept_rod(path, [.02] * len(path), 5, (0, 0, 1))
old_weld = sum(triangle_count(parts.rod(a, b, .02, 5)[1]) for a, b in zip(path, path[1:]))
check_closed(verts, weld)
assert len(verts) == 20 and triangle_count(weld) == 36 < old_weld == 60

verts, rivet = swept_rod([(0, 0, -.01), (0, 0, .03)], [.03, .03 * .82], 6, (0, 1, 0))
check_closed(verts, rivet)
assert len(verts) == 12 and triangle_count(rivet) == 20
assert triangle_count(parts.rod((0, 0, -.01), (0, 0, .024), .03, 6)[1]) == 24
print('PASS hullbreaker diet: closed and outward welds and rivets, fewer triangles')

mask = bpy.data.images.new('test_geom_mask', 4, 4)
tiles = {'rivets': mask, 'scuffs': mask}
labels = {'HULLBREAKER_MODELLED_JOINT_HEIGHT', 'HULLBREAKER_MODELLED_JOINT_ROUGHNESS'}


def ancestors(node):
    pending, seen = [node], set()
    while pending:
        current = pending.pop()
        if current not in seen:
            seen.add(current)
            pending.extend(link.from_node for socket in current.inputs for link in socket.links)
    return seen


stack.configure_size(9.5)
nt = zone_material(stack, 'iron', 'H', mask, tiles, [], None, []).node_tree
joint = {n.label: n for n in nt.nodes if n.label in labels}
assert set(joint) == labels
for label, node in joint.items():
    sources = {n.bl_idname for n in ancestors(node)}
    assert 'ShaderNodeSeparateColor' in sources and 'ShaderNodeTexNoise' not in sources, label
assert joint['HULLBREAKER_MODELLED_JOINT_HEIGHT'] in ancestors(next(n for n in nt.nodes if n.type == 'BUMP'))
assert joint['HULLBREAKER_MODELLED_JOINT_ROUGHNESS'] in ancestors(next(n for n in nt.nodes if n.label == 'ORM'))

for length, group, zone, extra in ((1.6, 'H', 'iron', {}), (9.5, 'P', 'iron', {}),
                                    (9.5, 'H', 'dark', {}), (9.5, 'H', 'iron', {'base_image': mask})):
    stack.configure_size(length)
    nt = zone_material(stack, zone, group, mask, tiles, [], None, [], **extra).node_tree
    assert not any(n.label in labels for n in nt.nodes), (length, group, zone, extra)
print('PASS hullbreaker relief: geometry mask feeds normals and ORM, not KF1, parts, recess or legacy paint')
