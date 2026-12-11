"""Run with blender -b --threads 4 --python-exit-code 1 -P chorus_interior_selftest.py.
Probe both banks of each authored seam, including the craft's recipe-only cut.
The companion death_interiors_check tests the actual Godot flesh rim.
"""
import importlib
import json
import sys
from pathlib import Path

import bpy
import bmesh
import numpy as np
from mathutils import Vector
from mathutils.bvhtree import BVHTree

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / 'r209'), str(HERE.parent / 'kits')]
import kit
import variants
from chorus import stack

FLEET = dict(C10='B16_23', C11='B21_11', C12='B19_11', C13='B20_11', C14='B22_11', CS1BA2='B23_51')


def probe(seam, sections, tree, names, shell):
    s = kit.sec_at(sections, seam['x'])
    ry, rz = min(s[1:3]), (s[4] - s[3]) * 0.5
    r = min(ry, rz)
    path = sorted(seam['path'], key=lambda p: p[1])
    xs, ys = zip(*path)
    rows = []
    for side in (-1, 1):
        visible, deep, ribs = set(), [], set()
        direction = Vector((side, 0, 0))
        end_x = sections[0 if side > 0 else -1][0]
        # A short end cap has less axial room than its transverse radius.
        room = min(r, abs(end_x - seam['x']) - shell)
        assert room > 0
        for j in range(-36, 37):
            y = ry * j / 44
            x = float(np.interp(y, ys, xs))
            for k in range(-36, 37):
                if j*j + k*k > 36*36:
                    continue
                z = (s[4] + s[3]) * 0.5 + rz * k / 44
                # First hits only. Neither empty sky nor an occluded triangle counts.
                _, _, i, depth = tree.ray_cast(Vector((x, y, z)), direction, 1.6 * r)
                if i is None:
                    continue
                visible.add(i)
                if depth >= 0.35 * room:
                    deep.append(depth)
                if names[i] == 'in_thorax_%s_bonefr' % seam['name']:
                    ribs.add(i)
        row = dict(seam=seam['name'], bank=side, visible=len(visible), ribs=len(ribs),
                   deep_rays=len(deep), depth=round(float(np.median(deep)), 4) if deep else 0,
                   radius=round(r, 4), room=round(room, 4))
        print('CHEST', row, flush=True)
        rows.append(row)
    return rows


def check_material(mat):
    metal = mat.node_tree.nodes['Principled BSDF'].inputs['Metallic']
    assert metal.default_value == 0, mat.name
    if metal.is_linked:
        # glTF packs metallic into blue even for an entirely dielectric trim.
        link = metal.links[0]
        assert link.from_socket.name == 'Blue', mat.name
        image = link.from_node.inputs[0].links[0].from_node.image
        pixels = np.empty(len(image.pixels), dtype=np.float32)
        image.pixels.foreach_get(pixels)
        assert np.all(pixels[2::4] == 0), mat.name


def check(code, length, sections, inside, seams):
    hull = next(o for o in bpy.data.objects if o.name in (code + '_hull', code + '_body'))
    shell = hull.modifiers['shell'].thickness
    skin = BVHTree.FromPolygons([hull.matrix_world @ v.co for v in hull.data.vertices],
                                [p.vertices[:] for p in hull.data.polygons])
    verts, faces, names, materials = [], [], [], set()
    vol = 0
    for ob in inside:
        if ob.type != 'MESH':
            continue
        assert ob['interior_kit'] == 3 and abs(ob['wreck_skin_ratio'] * length - shell) < 1e-6
        materials.update(ob.data.materials)
        bm = bmesh.new()
        bm.from_mesh(ob.data)
        volume = bm.calc_volume(signed=True)
        bm.free()
        assert volume > 0, (ob.name, volume)
        vol += volume
        offset = len(verts)
        verts.extend(ob.matrix_world @ v.co for v in ob.data.vertices)
        for tri in ob.data.loop_triangles:
            faces.append(tuple(offset + i for i in tri.vertices))
            names.append(ob.name)
    for mat in materials:
        check_material(mat)
        check_material(stack.inside_material(mat.name, trim=False))
        check_material(stack.inside_material(mat.name, trim=True))
    tree = BVHTree.FromPolygons(verts, faces, all_triangles=True)
    outside = {i for i, _ in tree.overlap(skin)}
    # An entire island outside won't intersect. Vote with first-hit winding
    # along all axes: a nearest face normal is ambiguous at a concave fold.
    # Ignore rays through open pores, but never accept a point with no hits.
    directions = [Vector(axis) * sign for axis in ((1, 0, 0), (0, 1, 0), (0, 0, 1)) for sign in (-1, 1)]
    for i, tri in enumerate(faces):
        p = sum((verts[j] for j in tri), Vector()) / 3
        votes = 0
        for direction in directions:
            _, normal, _, _ = skin.ray_cast(p, direction)
            if normal is not None:
                votes += 1 if normal.dot(direction) > 0 else -1
        if votes <= 0:
            outside.add(i)
    print(code, 'outside_hull', len(outside), sorted({names[i] for i in outside}),
          'volume', round(vol, 6), 'triangles', len(faces), flush=True)
    rows = [row for seam in seams for row in probe(seam, sections, tree, names, shell)]
    assert seams and not outside and all(row['visible'] >= 100 and row['ribs'] >= 10 and
                                         row['deep_rays'] >= 200 for row in rows), code
    return rows


if __name__ == '__main__':
    for short, name in FLEET.items():
        bpy.ops.wm.read_factory_settings(use_empty=True)
        ship = importlib.import_module('ships.chorus_' + short)
        model = variants.build(ship)
        bpy.context.view_layer.update()
        seams = [s for s in model.inside if s['kind'] == 'break']
        print(name, json.dumps(check(ship.CODE, ship.LENGTH, model.hull_sections, model.cin.objects, seams)))
    print('CHORUS_INTERIORS PASS')
