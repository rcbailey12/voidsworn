"""Clean neutral metal from the S2 run 3 pilot. Geometry owns the visible paint."""
import numpy as np
from PIL import Image

TILE_WORLD = .96
AO_LIGHT = .45
STEEL = {
    'plate': (.69,.68,.65), 'plate2': (.89,.87,.82), 'trim': (.66,.65,.62),
    'edge': (.58,.58,.56), 'frame': (.54,.54,.52), 'deck': (.43,.42,.40),
    'recess': (.26,.26,.25), 'weld': (.75,.73,.69), 'oxide': (.64,.45,.30),
    'pipe': (.44,.42,.38), 'bare_metal': (.78,.75,.70),
    'scorch': (.155,.128,.111), 'heated_steel': (.305,.252,.215),
}


def map_pixels(res, *, seeds_per_side=512, relief=1, rough_span=.55):
    """Subpixel mill finish. No low-frequency dirt, streaks or seams in the tile."""
    rng = np.random.default_rng(2924)

    def sample(field):
        size = field.shape[0]
        wrap = np.pad(field, 1, mode='wrap')
        return np.asarray(Image.fromarray(wrap).resize(
            (res,res), Image.Resampling.BILINEAR, box=(1,1,size+1,size+1)), dtype=np.float32)/255

    # About .002 world units per pit on both kits. The pit depth and sheen
    # live in the mipped maps, never in a coarser dirt or streak pass.
    seeds = rng.integers(0, 256, (seeds_per_side,seeds_per_side), dtype=np.uint8)
    pitting = sample(np.where(seeds > 181, 255, 0).astype(np.uint8))
    value = .56 * (1 - .59*pitting)
    rough = .43 + rough_span*pitting
    metal = .59 - .32*pitting
    ao = .99 - .06*pitting
    height = -.13*pitting
    dx = (np.roll(height, -1, 1)-np.roll(height, 1, 1))*(1.60*relief)
    dy = (np.roll(height, 1, 0)-np.roll(height, -1, 0))*(1.60*relief)
    nz = 1/np.sqrt(1+dx*dx+dy*dy)
    layers = {
        'albedo': (value, value, value),
        'orm': (ao, rough, metal),
        'normal': (.5+.5*dx*nz, .5+.5*dy*nz, .5+.5*nz),
    }
    result = {}
    for role, rgb in layers.items():
        pixels = np.empty((res,res,3),np.uint8)
        for i, band in enumerate(rgb):
            pixels[:,:,i] = np.rint(np.clip(band,0,1)*255).astype(np.uint8)
        result[role] = pixels
    return result


def maps(out, res, cell, *, repeats=1, **profile):
    import bpy

    out.mkdir(parents=True, exist_ok=True)
    result = {}
    for role, pixels in map_pixels(res//repeats, **profile).items():
        name = f'{cell}_hull_{role}'
        path = out / f'{name}.png'
        if repeats > 1:
            pixels = np.tile(pixels,(repeats,repeats,1))
        Image.fromarray(pixels).save(path, compress_level=2)
        image = bpy.data.images.load(str(path), check_existing=False)
        image.name = name
        if role != 'albedo':
            image.colorspace_settings.name = 'Non-Color'
        image.pack()
        result[role] = image
    return result


def material(name, images, *, wear_layer=None, base_factor=None):
    import bpy
    import paint_stack

    metal = paint_stack.textured(name, images['albedo'], images['orm'], images['normal'])
    nt = metal.node_tree
    bs = nt.nodes['Principled BSDF']
    tex = next(n for n in nt.nodes if n.type == 'TEX_IMAGE' and n.image == images['albedo'])
    orm = next(n for n in nt.nodes if n.type == 'TEX_IMAGE' and n.image == images['orm'])
    if wear_layer is not None:
        tint = nt.nodes.new('ShaderNodeVertexColor')
        tint.layer_name = wear_layer
        mix = nt.nodes.new('ShaderNodeMixRGB')
        mix.blend_type = 'MULTIPLY'
        mix.inputs[0].default_value = 1
        nt.links.new(tex.outputs['Color'], mix.inputs[1])
        nt.links.new(tint.outputs['Color'], mix.inputs[2])
        nt.links.new(mix.outputs[0], bs.inputs['Base Color'])
    elif base_factor is not None:
        mix = nt.nodes.new('ShaderNodeMix')
        mix.data_type = 'RGBA'
        mix.blend_type = 'MULTIPLY'
        mix.inputs['Factor'].default_value = 1
        mix.inputs['B'].default_value = (*base_factor,1)
        nt.links.new(tex.outputs['Color'], mix.inputs['A'])
        nt.links.new(mix.outputs['Result'], bs.inputs['Base Color'])
    settings = bpy.data.node_groups.get('glTF Material Output')
    if settings is None:
        settings = bpy.data.node_groups.new('glTF Material Output', 'ShaderNodeTree')
        settings.interface.new_socket(name='Occlusion', in_out='INPUT', socket_type='NodeSocketFloat')
    gltf = nt.nodes.new('ShaderNodeGroup')
    gltf.node_tree = settings
    channels = next(n for n in nt.nodes if n.type == 'SEPARATE_COLOR' and n.inputs[0].links[0].from_node == orm)
    nt.links.new(channels.outputs[0], gltf.inputs['Occlusion'])
    return metal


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


def paint_mesh(mesh, uv_name, wear_layer, coat=None, *, joint_slot=-1, tree=None,
               transform=None, quiet=False, scale=1, repeat_world=TILE_WORLD,
               color_type='FLOAT_COLOR'):
    """Tint the actual pieces, chamfers and sheltered recesses."""
    mesh.uv_layers.new(name=uv_name)
    if coat is not None:
        ca = mesh.color_attributes.new(name=wear_layer, type=color_type, domain='CORNER')
        mesh.color_attributes.active_color = ca
        tones = plate_tones(mesh)
        coat = np.asarray(coat, dtype=np.float32)
        if quiet:
            tones = [1 + (t-1)*.35 for t in tones]
        colours = np.ones((len(mesh.loops),4),np.float32)
    uv = mesh.uv_layers[uv_name].data
    uvs = np.zeros((len(mesh.loops),2),np.float32)
    for poly in mesh.polygons:
        n = poly.normal
        if n.length < .5:
            continue
        k = max(range(3),key=lambda i: abs(n[i]))
        u,v = (k+1)%3,(k+2)%3
        c = poly.center
        ray = n if transform is None else (transform.to_3x3() @ n).normalized()
        offset = ray*.012
        edge_wear = poly.material_index == joint_slot
        for li in poly.loop_indices:
            vi = mesh.loops[li].vertex_index
            q = mesh.vertices[vi].co
            uvs[li] = (q[u]*scale/repeat_world + .36, q[v]*scale/repeat_world + .59)
            if coat is None:
                continue
            shelter = 0
            if tree is not None:
                # Before triangulation, so a large plate never gains a paint diagonal.
                start = q.lerp(c,.10)
                if transform is not None:
                    start = transform @ start
                cavity = tree.ray_cast(start+offset,ray,.62)[3]
                shelter = 0 if cavity is None else 1-cavity/.62
            fade = tones[vi]*(1-.25*shelter)
            if edge_wear:
                fade *= 1+.14*(1-shelter)
            colours[li,:3] = np.minimum(1, coat*fade)
    uv.foreach_set('uv', uvs.ravel())
    if coat is not None:
        ca.data.foreach_set('color', colours.ravel())
