"""B21_11 flank skin. Paint the uninterrupted loft, then split it at export."""

import math

import bpy
from mathutils import Matrix, Vector, kdtree
from mathutils.bvhtree import BVHTree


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


def fit_mouth(data, weights, opening, pivot, outward, radius):
    """Fit the socket inside the sculpted opening, clear of its posed lip."""
    forward = Vector((max(0., outward.x), outward.y, 0.)).normalized()
    forward *= math.hypot(outward.x, outward.y)
    forward.z = outward.z
    verts = [v.co - pivot for v in data.vertices]
    faces = [tuple(f.vertices) for f in data.polygons]
    tests = []
    for yaw in (-YAW, -.5 * YAW, 0., .5 * YAW, YAW):
        turn = Matrix.Rotation(math.radians(yaw), 3, 'Z')
        tree = BVHTree.FromPolygons([v.lerp(turn @ v, w) for v, w in zip(verts, weights)], faces)
        tests.append((tree, turn, turn @ forward))
    for v in opening:
        tip = v - pivot + outward * (.12 * radius)
        if all(tree.ray_cast(turn @ tip, axis, 4 * radius)[0] is None for tree, turn, axis in tests):
            return tip + pivot, forward
    raise ValueError(f'{data.name}: no clear muzzle in the sculpted mouth through its yaw sweep')


def separate(hull, markers, wells=None):
    """Keep a recessed, closed rigid hull under six flexible exterior patches.

    Shared edges are original loft edges, with identical UVs, normals and zero
    moving weight. Keep one stationary row inside the rim before the blend.
    wells: a list that gets one closed volume per sac, the hollow between the
    stock loft and the recessed hull under it (see clip_wells).
    """
    mesh = hull.data
    region = mesh.attributes.get(REGION)
    if region is None:
        raise ValueError('flank rig has seats but no skin regions')
    regions = [v.value for v in region.data]
    mouth = mesh.attributes.get('scute_sac_mouth')
    if mouth is None:
        raise ValueError('flank rig has skin regions but no sculpted mouths')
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
        # The sculpt's hollow mask locates the real opening, not the highest
        # point of the crown. Fit the point on the inner wall and measure the
        # radius across the opening, in the same frame as the exported mesh.
        opening = [i for i in ids if mouth.data[i].value >= .25]
        if not opening:
            raise ValueError(f'{name}: no mouth on the skinned patch')
        opening.sort(key=lambda i: mouth.data[i].value, reverse=True)
        tip = original[opening[0]]
        radius = max((project(original[i]) - project(tip)).length for i in opening)
        if radius <= 0.:
            raise ValueError(f'{name}: mouth has no measurable radius')
        mouth_tip, mouth_forward = fit_mouth(data, weights, [original[i] for i in opening],
                                            marker.matrix_world.translation, outward, radius)
        for i, d in zip(ids, distances):
            if i not in rim:
                u = d / reach
                n = normals[i].lerp(outward, smooth(u / .75)).normalized()
                mesh.vertices[i].co = original[i] - n * (reach * 1.25 * smooth(u ** .65 / .85))
        pieces.append((marker, data, weights, mouth_tip, mouth_forward, radius))
        if wells is not None:
            wells.append((fs, ids, rim, outward))
    mesh.update()
    if wells is not None:
        wells[:] = [_well(hull, original, fs, ids, rim, outward) for fs, ids, rim, outward in wells]
    mesh.normals_split_custom_set(original_normals)
    return pieces


def _well(hull, original, faces, ids, rim, outward):
    """The hollow a recessed patch leaves under its stock loft, as a closed volume in world space: the loft faces on the
    outside, the same faces recessed on the inside, joined at the fixed rim."""
    mw = hull.matrix_world
    mesh = hull.data
    index = {}
    verts = []
    for i in ids:
        index[i] = len(verts)
        verts.append(mw @ original[i])
    inner = {}
    for i in ids:
        if i in rim:
            inner[i] = index[i]
        else:
            inner[i] = len(verts)
            verts.append(mw @ mesh.vertices[i].co)
    polys = [[index[v] for v in f.vertices] for f in faces]
    polys += [[inner[v] for v in reversed(f.vertices)] for f in faces]
    lo = Vector([min(v[k] for v in verts) for k in range(3)])
    hi = Vector([max(v[k] for v in verts) for k in range(3)])
    out = (mw.to_3x3() @ outward).normalized()
    side = out.cross(Vector((0, 0, 1)))
    side = side.normalized() if side.length > 1e-6 else Vector((1, 0, 0))
    dirs = [out, (out + side * .6).normalized(), (out - side * .6 + Vector((0, 0, .4))).normalized()]
    return BVHTree.FromPolygons(verts, polys), lo, hi, dirs


def _in_well(well, p):
    """p inside the well: a ray crosses its closed surface an odd number of times, in at least two of three directions."""
    tree, lo, hi, dirs = well
    if not all(lo[k] - 1e-6 <= p[k] <= hi[k] + 1e-6 for k in range(3)):
        return False
    odd = 0
    for d in dirs:
        o = p.copy()
        n = 0
        for _ in range(64):
            hit = tree.ray_cast(o, d)
            if hit[0] is None:
                break
            n += 1
            o = hit[0] + d * 1e-7
        odd += n % 2
    return odd >= 2


def clip_wells(objs, wells, keep=lambda ob, f: False):
    """Issue 3018 run 4: the recess under each sac skin swallows the hull's dark liner where it folds at the rim, and the
    corners of rooms laid out against the stock loft. Inside the sac's hollow they stand outside the rigid hull (the death
    seam check: B21_11 had 6 liner triangles outside their piece and 954 inside triangles outside the whole ship). Remove
    every face of objs with a corner in a well, except faces keep(ob, face) holds (the hull's own outer skin). Returns
    the number of faces removed."""
    import bmesh
    if not wells:
        return 0
    n = 0
    for ob in objs:
        mw = ob.matrix_world
        bm = bmesh.new()
        bm.from_mesh(ob.data)
        inside = {}
        kill = []
        for f in bm.faces:
            if keep(ob, f):
                continue
            for v in f.verts:
                if v.index not in inside:
                    p = mw @ v.co
                    inside[v.index] = any(_in_well(w, p) for w in wells)
                if inside[v.index]:
                    kill.append(f)
                    break
        if kill:
            bmesh.ops.delete(bm, geom=kill, context='FACES')
            bm.to_mesh(ob.data)
            ob.data.update()
            n += len(kill)
        bm.free()
    return n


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
