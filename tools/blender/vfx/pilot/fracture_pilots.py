"""Fracture the installed cruiser skins for the pilot. The mesh pieces never enter a flipbook."""
import hashlib
import math

import bmesh
import bpy
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree
import numpy as np


# Exported cruisers are normalized to length 1. Put the long axis up the card,
# and preserve the handedness and up axis of the imported ship.
CARD_SCALE = 2.9
SHIP_TO_CARD = Matrix(((0, -CARD_SCALE, 0, 0), (CARD_SCALE, 0, 0, 0),
                       (0, 0, CARD_SCALE, 0), (0, 0, 0, 1)))


def load_hull(root, code):
    path = root / code / (code + '.glb')
    if not path.is_file():
        raise FileNotFoundError(f'Installed cruiser missing: {path}. Set PILOT_SHIP_ROOT to the ships folder.')
    bpy.ops.import_scene.gltf(filepath=str(path), import_pack_images=False)
    shell = bpy.data.objects[code]
    geometry = [o for o in bpy.context.scene.objects if o.type == 'MESH']
    worlds = [(o, SHIP_TO_CARD @ o.matrix_world) for o in geometry]
    for o, world in worlds:
        o.parent = None
        o.matrix_world = world
    source = dict(hull=code, sha256=hashlib.sha256(path.read_bytes()).hexdigest(),
                  length_world=float(shell['length_world']), source_material=code + '_hull')
    return shell, geometry, source


def hull_skin(shell, material):
    me = shell.data
    me.calc_loop_triangles()
    coords = np.empty(len(me.vertices) * 3, dtype=np.float32)
    me.vertices.foreach_get('co', coords)
    xyz = coords.reshape(-1, 3) @ np.array(shell.matrix_world.to_3x3()).T
    xyz += np.array(shell.matrix_world.translation)
    tri_idx = np.empty(len(me.loop_triangles) * 3, dtype=np.int32)
    slot = np.empty(len(me.loop_triangles), dtype=np.int32)
    me.loop_triangles.foreach_get('vertices', tri_idx)
    me.loop_triangles.foreach_get('material_index', slot)
    tri_idx = tri_idx.reshape(-1, 3)[slot == me.materials.find(material)]
    a, b, c = xyz[tri_idx].transpose(1, 0, 2)
    # Dorsal skin only. The preview and fracture must not pick the underside,
    # made of the same material, through a thin pane or plate.
    z_cross = (b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0])
    roof = tri_idx[(z_cross > 1e-9) & ((a[:, 2] + b[:, 2] + c[:, 2]) > -.012)]
    if not len(roof):
        raise ValueError(f'No dorsal hull triangles in {material}')
    return xyz, roof


def from_triangles(xyz, tris):
    idx, inverse = np.unique(tris, return_inverse=True)
    return xyz[idx], inverse.reshape(-1, 3)


def surface_lookup(xyz, roof):
    co, faces = from_triangles(xyz, roof)
    tree = BVHTree.FromPolygons(co.tolist(), faces.tolist(), all_triangles=True)

    def surface(x, y):
        pos, _, _, _ = tree.ray_cast((x, y, 4), (0, 0, -1))
        return pos
    return surface


def cut_cell(xyz, roof, site, sites, glass, index):
    step = Vector((1.0, 1.0 if glass else .52))
    site = Vector(site)
    limits = []
    for other in sites:
        delta = Vector(other) - site
        if delta.length < .001:
            continue
        normal = Vector((delta.x * step.x ** 2, delta.y * step.y ** 2, 0)).normalized()
        mid = Vector((site.x + delta.x * .5, site.y + delta.y * .5, 0))
        # Remove a thin bite from the seam. The gap also keeps the exported pieces
        # distinct even before tumbling.
        limits.append((mid - normal * (.008 if glass else .013), normal))
    tri = xyz[roof]
    keep = np.ones(len(roof), dtype=bool)
    for mid, normal in limits:
        keep &= np.any((tri - mid[:]) @ np.array(normal[:]) <= .00001, axis=1)
    if not np.any(keep):
        return None
    co, faces = from_triangles(xyz, roof[keep])
    data = bpy.data.meshes.new(f'fracture_cell_{index:02d}')
    data.from_pydata(co.tolist(), [], faces.tolist())
    bm = bmesh.new()
    bm.from_mesh(data)
    bmesh.ops.remove_doubles(bm, verts=list(bm.verts), dist=.000025)
    for mid, normal in limits:
        bmesh.ops.bisect_plane(bm, geom=list(bm.verts) + list(bm.edges) + list(bm.faces),
                              dist=.00001, plane_co=mid, plane_no=normal, clear_outer=True)
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if not v.link_faces], context='VERTS')
    if not bm.faces or sum(f.calc_area() for f in bm.faces) < .0014:
        bm.free()
        bpy.data.meshes.remove(data)
        return None
    center = sum((v.co for v in bm.verts), Vector()) / len(bm.verts)
    for v in bm.verts:
        v.co -= center
    bm.normal_update()
    bm.to_mesh(data)
    bm.free()
    return data, center


def material(name, color, rough, metal=0, emission=0, alpha=1):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    mat.diffuse_color = (*color, alpha)
    if alpha < 1:
        mat.surface_render_method = 'BLENDED'
    shader = mat.node_tree.nodes.get('Principled BSDF')
    shader.inputs['Base Color'].default_value = (*color, 1)
    shader.inputs['Roughness'].default_value = rough
    shader.inputs['Metallic'].default_value = metal
    shader.inputs['Alpha'].default_value = alpha
    shader.inputs['Emission Color'].default_value = (*color, 1)
    shader.inputs['Emission Strength'].default_value = emission
    return mat


def apply(obj, mod):
    bpy.context.view_layer.objects.active = obj
    bpy.ops.object.modifier_apply(modifier=mod.name)


def pieces(shell, source, anchor, look, rng, out, glass):
    xyz, roof = hull_skin(shell, source['source_material'])
    # Staggered slice around the actual dorsal shape. Never split at exact
    # mirror coordinates. For the glass, more small panes peel from the optics.
    sites = [((side + shift) * width + rng.uniform(-jitter, jitter),
              y + rng.uniform(-.105, .105))
             for y, shift in [(-1.24, .15), (-.73, -.10), (-.29, .17),
                              (.18, -.21), (.63, .16), (1.12, -.05)]
             for side in ([-1.15, -.27, .52, 1.27] if glass else [-1, 1])
             for width, jitter in [(.42, .094) if glass else (.245, .081)]]
    if glass:
        rim_colors = [tuple(c * g for c, g in zip(look['death']['rim'], tint))
                      for tint in ((.53, .96, 1.40), (1.2, .45, 1.25), (.48, 1.23, 1.04),
                                   (1.35, 1.01, .53), (1.25, .64, .52), (.74, .77, 1.40))]
    if out is not None:
        out.mkdir()
    movers, records = [], []
    bpy.ops.object.select_all(action='DESELECT')
    for i, site in enumerate(sites):
        clipped = cut_cell(xyz, roof, site, sites, glass, i)
        if clipped is None:
            continue
        data, center = clipped
        name = f'{"pane" if glass else "plate"}_{i+1:02d}'
        obj = bpy.data.objects.new(name, data)
        bpy.context.scene.collection.objects.link(obj)
        tone = rng.uniform(.46, .85) if glass else rng.uniform(.18, .40)
        skin = tuple(c * tone for c in (look['death']['rim'] if glass else look['fragment_paint']))
        edge = (rim_colors[i % len(rim_colors)] if glass else
                tuple(c * .63 for c in look['death']['rim']))
        obj.data.materials.append(material(name + '_skin', skin, .21 if glass else .52,
                                           metal=.26 if not glass else 0,
                                           emission=.08, alpha=.70 if glass else 1))
        rim = material(name + '_cut_edge', edge, .34, emission=.72 if glass else .47)
        obj.data.materials.append(rim)
        if len(data.polygons) > 1100:
            dec = obj.modifiers.new('Panel mesh budget', 'DECIMATE')
            dec.ratio = 1100 / len(data.polygons)
            apply(obj, dec)
        solid = obj.modifiers.new('Real skin thickness and fracture lip', 'SOLIDIFY')
        solid.thickness = (.027 if glass else .035) * rng.uniform(.78, 1.29)
        solid.material_offset_rim = 1
        apply(obj, solid)
        if not any(p.material_index == 1 for p in obj.data.polygons):
            raise ValueError(f'Fracture produced no exposed edge on {name}')
        obj.select_set(True)
        filename = name + '.glb'
        if out is not None:
            bpy.ops.export_scene.gltf(filepath=str(out / filename), use_selection=True, export_yup=True)
        obj.select_set(False)
        obj.location = center
        ray = center - Vector(anchor)
        if glass:
            ray.z = rng.uniform(.10, .28)
        else:
            ray.x = math.copysign(rng.uniform(.33, .67), center.x - anchor[0])
            ray.y *= .35
            ray.z = rng.uniform(.02, .23)
        velocity = ray.normalized() * rng.uniform(.38, .90)
        spin = Vector([rng.uniform(-2.25, 2.25) for _ in range(3)])
        release = rng.uniform(.024, .11) if glass else rng.uniform(.10, .18)
        movers.append((obj, center, velocity, spin, release, rim))
        records.append(dict(file=filename, pivot_card=list(center), velocity_card=list(velocity),
                            spin_rad=list(spin), release_seconds=release))
    if len(movers) < (10 if glass else 6):
        raise ValueError(f'Fracture emitted too few pieces: {len(movers)}')

    def pose(seconds):
        for obj, center, velocity, spin, release, rim in movers:
            t = max(0, seconds - release)
            distance = -math.expm1(-1.8*t) / 1.8
            obj.location = center + velocity * (distance if glass else distance*1.46)
            obj.rotation_euler = spin * t
            edge = rim.node_tree.nodes.get('Principled BSDF').inputs['Emission Strength']
            edge.default_value = (.17 if glass else .04) + (.86 if glass else 1.18) * math.exp(-4.8*t)
    return movers, records, pose
