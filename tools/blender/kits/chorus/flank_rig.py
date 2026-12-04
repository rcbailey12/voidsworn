"""B21_11 flank skin. Paint the uninterrupted loft, then split it at export."""

import math

import bpy
from mathutils import Matrix, Vector, kdtree


REGION = 'flank_sac_region'
YAW = 32.0
ANCHOR = 'SacSkinAnchor'
BONE = 'SacAim'


def mark(skin, seats):
    """Stamp the stock loft before sculpting, so the raised crown can't shift the join."""
    region = skin.data.attributes.new(REGION, 'INT', 'POINT')
    for vert, tag in zip(skin.data.vertices, region.data):
        best = 1.48
        for i, (centre, normal, along, across, radius) in enumerate(seats, 1):
            d = (vert.co - centre) / radius
            r = math.hypot(d.dot(along) + .12, d.dot(across) + .10)
            if d.dot(normal) > -.68 and r < best:
                best = r
                tag.value = i
    for i, (centre, normal, _, _, _) in enumerate(seats, 1):
        marker = bpy.data.objects.new(f'flank_sac_seat_{i}', None)
        skin.users_collection[0].objects.link(marker)
        marker.location = centre
        marker['flank_sac'] = i
        marker['flank_normal'] = normal


def patch(mesh, faces, name):
    ids = sorted({v for f in faces for v in f.vertices})
    remap = {v: i for i, v in enumerate(ids)}
    data = bpy.data.meshes.new(name)
    data.from_pydata([mesh.vertices[i].co for i in ids], [], [[remap[i] for i in f.vertices] for f in faces])
    for mat in mesh.materials:
        data.materials.append(mat)
    uvs = [(src, data.uv_layers.new(name=src.name)) for src in mesh.uv_layers]
    if mesh.uv_layers.active:
        data.uv_layers.active = data.uv_layers[mesh.uv_layers.active.name]
    normals = []
    for old, new in zip(faces, data.polygons):
        new.material_index = old.material_index
        new.use_smooth = old.use_smooth
        for src, dst in zip(old.loop_indices, new.loop_indices):
            normals.append(mesh.corner_normals[src].vector.copy())
            for before, after in uvs:
                after.uv[dst].vector = before.uv[src].vector
    data.normals_split_custom_set(normals)
    return data, ids


def separate(hull, markers):
    """Keep a recessed, closed rigid hull under six flexible exterior patches.

    Shared edges are original loft edges, with identical UVs, normals and zero
    moving weight. Keep one stationary row inside the rim before the blend.
    """
    mesh = hull.data
    region = mesh.attributes.get(REGION)
    if region is None:
        raise ValueError('flank rig has seats but no skin regions')
    regions = [v.value for v in region.data]
    faces = [[] for _ in markers]
    for f in mesh.polygons:
        i = regions[f.vertices[0]]
        if i and all(regions[v] == i for v in f.vertices):
            faces[i - 1].append(f)
    original_normals = [n.vector.copy() for n in mesh.corner_normals]
    original = [v.co.copy() for v in mesh.vertices]
    normals = [v.normal.copy() for v in mesh.vertices]
    # The well and blend use actual stock patch widths, not a world-scale guess.
    pieces = []
    for marker, fs in zip(markers, faces):
        name = marker.name.replace('_seat_', '_skin_')
        if not fs:
            raise ValueError(f'{name}: no faces in the authored sac region')
        data, ids = patch(mesh, fs, name)
        edges = {}
        for f in fs:
            for e in f.edge_keys:
                edges[e] = edges.get(e, 0) + 1
        rim = {i for e, count in edges.items() if count == 1 for i in e}
        if not rim:
            raise ValueError(f'{name}: no root rim')
        outward = Vector(marker['flank_normal']).normalized()
        along = (Vector((1, 0, 0)) - outward * outward.x).normalized()
        across = outward.cross(along)
        project = lambda p: Vector((p.dot(along), p.dot(across), 0))
        tree = kdtree.KDTree(len(rim))
        for i in rim:
            tree.insert(project(original[i]), i)
        tree.balance()
        distances = [tree.find(project(original[i]))[2] for i in ids]
        reach = max(distances)
        weights = [smooth((d / reach - .06) / .84) for d in distances]
        if not weights or max(weights) != 1. or min(weights) != 0.:
            raise ValueError(f'{name}: weights lack a rigid crown or fixed outer rim')
        for i, d in zip(ids, distances):
            if i not in rim:
                u = d / reach
                n = normals[i].lerp(outward, smooth(u / .75)).normalized()
                mesh.vertices[i].co = original[i] - n * (reach * 1.25 * smooth(u ** .65 / .85))
        pieces.append((marker, data, weights))
    mesh.update()
    mesh.normals_split_custom_set(original_normals)
    return pieces


def smooth(t):
    t = min(1., max(0., t))
    return t * t * (3. - 2. * t)


def bind(scene, pivot, data, weights):
    """The sac has one moving bone. A static bind joint carries the outer rim."""
    skin = bpy.data.objects.new(pivot.name + '_turn', data)
    scene.collection.objects.link(skin)
    rig = bpy.data.objects.new(pivot.name + '_rig', bpy.data.armatures.new(pivot.name + '_rig'))
    scene.collection.objects.link(rig)
    # Blender writes skinned POSITION in scene space. Keep the mesh and its
    # skeleton at scene identity so CPU hull readers see the same bind mesh.
    rig.parent = pivot
    rig.matrix_world = Matrix.Identity(4)
    skin.parent = rig
    skin.matrix_basis = Matrix.Identity(4)
    bpy.context.view_layer.objects.active = rig
    rig.select_set(True)
    bpy.ops.object.mode_set(mode='EDIT')
    for name in (ANCHOR, BONE):
        bone = rig.data.edit_bones.new(name)
        bone.head = pivot.matrix_world.translation
        # The rest frame is identity. Blender +Y is its bone axis.
        bone.tail = bone.head + Vector((0, .04, 0))
    bpy.ops.object.mode_set(mode='OBJECT')
    fixed = skin.vertex_groups.new(name=ANCHOR)
    aim = skin.vertex_groups.new(name=BONE)
    for i, w in enumerate(weights):
        if w < 1.:
            fixed.add([i], 1. - w, 'REPLACE')
        if w > 0.:
            aim.add([i], w, 'REPLACE')
    mod = skin.modifiers.new('Flank skin', 'ARMATURE')
    mod.object = rig
    bpy.context.view_layer.objects.active = skin
    bpy.ops.object.material_slot_remove_unused()
    return skin
