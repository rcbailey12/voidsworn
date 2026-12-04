"""Neutral maintenance steel. A world-scale trim and masks from the actual build."""
import bpy
import numpy as np
from PIL import Image
from mathutils.bvhtree import BVHTree

from joint_check import check_mesh
import paint_stack as shared

TILE_WORLD = .96
AO_LIGHT = .45
# Linear tints: zinc-grey beams, warm off-white covers and graphite service bays.
COATS = {
    'plate': (.69,.68,.65), 'plate2': (.89,.87,.82), 'trim': (.66,.65,.62),
    'edge': (.58,.58,.56), 'frame': (.54,.54,.52), 'deck': (.43,.42,.40),
    'recess': (.26,.26,.25), 'weld': (.75,.73,.69), 'oxide': (.64,.45,.30),
    'pipe': (.44,.42,.38), 'bare_metal': (.78,.75,.70),
    # Heat tint belongs to torn skin and loaded steel, never the repeating trim.
    'scorch': (.155,.128,.111), 'heated_steel': (.305,.252,.215),
}
GLASS = {
    'glass_dark': ((.045,.061,.069), 0),
    'glass_warm': ((.66,.51,.33), .87), 'glass_cold': ((.34,.48,.58), .50),
    'lamp_cold': ((.41,.65,.82), 1.12), 'lamp_work': ((.90,.77,.55), 1.46),
    'lamp_red': ((.85,.10,.055), 1.52), 'lamp_amber': ((.90,.39,.064), 1.37),
    'lamp_task': ((.72,.67,.50), .68),
}


def maps(out, res, cell):
    """Subpixel mill finish. No low-frequency dirt, streaks or seams in the tile."""
    rng = np.random.default_rng(2924)

    def sample(field):
        # Extend by one cell when filtering so the tile wraps without a seam.
        size = field.shape[0]
        wrap = np.pad(field, 1, mode='wrap')
        return np.asarray(Image.fromarray(wrap).resize(
            (res,res), Image.Resampling.BILINEAR, box=(1,1,size+1,size+1)), dtype=np.float32)/255

    # A pit is about .002 world units wide on a 72-unit yard. Tiny dark cores
    # and their roughness are in the mipped maps, not broad speckle or white grit.
    seeds = rng.integers(0, 256, (512,512), dtype=np.uint8)
    pitting = sample(np.where(seeds > 181, 255, 0).astype(np.uint8))
    value = .56 * (1 - .59*pitting)
    rough = .43 + .55*pitting
    metal = .59 - .32*pitting
    ao = .99 - .06*pitting
    height = -.13*pitting
    dx = (np.roll(height, -1, 1)-np.roll(height, 1, 1))*1.60
    dy = (np.roll(height, 1, 0)-np.roll(height, -1, 0))*1.60
    nz = 1/np.sqrt(1+dx*dx+dy*dy)
    layers = {
        'albedo': (value, value, value),
        'orm': (ao, rough, metal),
        'normal': (.5+.5*dx*nz, .5+.5*dy*nz, .5+.5*nz),
    }
    result = {}
    for role, rgb in layers.items():
        path = out / f'{cell}_hull_{role}.png'
        pixels = np.empty((res,res,3),np.uint8)
        for i, band in enumerate(rgb):
            pixels[:,:,i] = np.rint(np.clip(band,0,1)*255).astype(np.uint8)
        Image.fromarray(pixels).save(path, compress_level=2)
        image = bpy.data.images.load(str(path), check_existing=False)
        image.name = f'{cell}_hull_{role}'
        if role != 'albedo':
            image.colorspace_settings.name = 'Non-Color'
        image.pack()
        result[role] = image
    return result


def materials(images):
    metal = shared.textured('S2_neutral_steel', images['albedo'], images['orm'], images['normal'])
    metal['authored_look'] = 1
    metal['ao_light_affect'] = AO_LIGHT
    metal['ao_light'] = AO_LIGHT
    metal['rim_soft'] = True
    metal['paint_stack'] = 'neutral_shipyard'
    nt = metal.node_tree
    bs = nt.nodes['Principled BSDF']
    tex = next(n for n in nt.nodes if n.type == 'TEX_IMAGE' and n.image == images['albedo'])
    orm = next(n for n in nt.nodes if n.type == 'TEX_IMAGE' and n.image == images['orm'])
    tint = nt.nodes.new('ShaderNodeVertexColor')
    tint.layer_name = 'Yard_wear'
    mix = nt.nodes.new('ShaderNodeMixRGB')
    mix.blend_type = 'MULTIPLY'
    mix.inputs[0].default_value = 1
    nt.links.new(tex.outputs['Color'], mix.inputs[1])
    nt.links.new(tint.outputs['Color'], mix.inputs[2])
    nt.links.new(mix.outputs[0], bs.inputs['Base Color'])
    settings = bpy.data.node_groups.get('glTF Material Output')
    if settings is None:
        settings = bpy.data.node_groups.new('glTF Material Output', 'ShaderNodeTree')
        settings.interface.new_socket(name='Occlusion', in_out='INPUT', socket_type='NodeSocketFloat')
    gltf = nt.nodes.new('ShaderNodeGroup')
    gltf.node_tree = settings
    channels = next(n for n in nt.nodes if n.type == 'SEPARATE_COLOR' and n.inputs[0].links[0].from_node == orm)
    nt.links.new(channels.outputs[0], gltf.inputs['Occlusion'])
    result = dict.fromkeys(COATS, metal)
    for zone, (colour, strength) in GLASS.items():
        m = bpy.data.materials.new(zone)
        m.use_nodes = True
        shader = m.node_tree.nodes['Principled BSDF']
        shader.inputs['Base Color'].default_value = (*tuple(c*.27 for c in colour),1)
        shader.inputs['Metallic'].default_value = .24
        shader.inputs['Roughness'].default_value = .36
        shader.inputs['Emission Color'].default_value = (*colour,1)
        shader.inputs['Emission Strength'].default_value = strength
        result[zone] = m
    return result


def plate_tones(mesh):
    """One restrained shade per connected piece, anchored to its geometry."""
    parent = list(range(len(mesh.vertices)))

    def root(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    for edge in mesh.edges:
        a,b = sorted(root(i) for i in edge.vertices)
        parent[b] = a
    islands = [root(i) for i in range(len(parent))]
    shades = {}
    for i in set(islands):
        x,y,z = mesh.vertices[i].co
        seed = np.sin(x*12.9898 + y*78.233 + z*37.719)*43758.5453
        shades[i] = .94 + .12*(seed % 1)
    return [shades[i] for i in islands]


def finish(objects):
    # Let the actual bevel modifier mark the machined faces. This temporary
    # slot is checked, then folds back into the one steel draw.
    marker = bpy.data.materials.new('Yard_joint_marker')
    bpy.ops.object.select_all(action='DESELECT')
    for ob in objects:
        bevel = ob.modifiers.get('machined_edges')
        if bevel is not None:
            bevel.material = len(ob.data.materials)
            ob.data.materials.append(marker)
        ob.select_set(True)
    bpy.context.view_layer.objects.active = objects[0]
    bpy.ops.object.convert(target='MESH')
    joint_faces = 0
    for ob in objects:
        slot = ob.data.materials.find(marker.name)
        if slot != -1:
            painted = [p.index for p in ob.data.polygons if p.material_index == slot]
            joint_faces += check_mesh(ob, painted)
    if not joint_faces:
        raise ValueError('joint check found no machined faces')
    verts, faces = [], []
    for ob in objects:
        offset = len(verts)
        verts.extend(v.co.copy() for v in ob.data.vertices)
        faces.extend(tuple(offset+i for i in p.vertices) for p in ob.data.polygons)
    tree = BVHTree.FromPolygons(verts, faces)
    for ob in objects:
        zone = ob['zone']
        if zone not in COATS:
            ob['emissive_zone'] = True
            continue
        ob['detail_wrap_uv'] = True
        if ob['inside']:
            ob['role'] = 'interior'
        mesh = ob.data
        joint_slot = mesh.materials.find(marker.name)
        mesh.uv_layers.new(name='Yard_trim')
        mesh.color_attributes.new(name='Yard_wear', type='FLOAT_COLOR', domain='CORNER')
        uv = mesh.uv_layers['Yard_trim'].data
        ca = mesh.color_attributes['Yard_wear']
        mesh.color_attributes.active_color = ca
        tones = plate_tones(mesh)
        coat = np.asarray(COATS[zone], dtype=np.float32)
        if zone in ('edge','frame','weld'):
            # Hardware shade changes are quieter than changes on large sheets.
            tones = [1 + (t-1)*.35 for t in tones]
        colours = np.ones((len(mesh.loops),4),np.float32)
        uvs = np.zeros((len(mesh.loops),2),np.float32)
        for poly in mesh.polygons:
            n = poly.normal
            if n.length < .5:
                continue
            k = max(range(3),key=lambda i: abs(n[i]))
            u,v = (k+1)%3,(k+2)%3
            c = poly.center
            offset = n*.012
            edge_wear = poly.material_index == joint_slot
            for li in poly.loop_indices:
                vi = mesh.loops[li].vertex_index
                q = mesh.vertices[vi].co
                uvs[li] = (q[u]/TILE_WORLD + .36, q[v]/TILE_WORLD + .59)
                # Shade only where another surface shelters this point. Paint
                # before triangulation so a large plate never gains a paint diagonal.
                cavity = tree.ray_cast(q.lerp(c,.10)+offset,n,.62)[3]
                shelter = 0 if cavity is None else 1-cavity/.62
                fade = tones[vi]*(1-.25*shelter)
                if edge_wear:
                    fade *= 1+.14*(1-shelter)
                colours[li,:3] = np.minimum(1, coat*fade)
        uv.foreach_set('uv', uvs.ravel())
        ca.data.foreach_set('color', colours.ravel())
        if joint_slot != -1:
            mesh.materials.pop(index=joint_slot)
    bpy.data.materials.remove(marker)
    for ob in objects:
        ob.modifiers.new('triangulate_for_normal_maps','TRIANGULATE')
    bpy.ops.object.convert(target='MESH')
    print(f'PASS joint check: {joint_faces:,} painted chamfer faces backed by mesh creases')
    return joint_faces
