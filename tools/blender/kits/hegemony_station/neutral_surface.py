"""Neutral metal weathering. Only modeled fittings carry structural paint."""
from functools import lru_cache
import math

import numpy as np
from PIL import Image

TILE = 5.0  # physical world units per PBR repeat, not a ship-wide projection
PATCH = 512
JOINT_ZONES = frozenset(('lap', 'fastener', 'weld'))
FINISH = dict(authored_look=1, rim_soft=True, ao_light=.46, rim=.17, rim_tint=.16)
TONES = dict(plate=(.57,.55,.51), plate2=(.85,.80,.70), trim=(.37,.35,.32),
             edge=(.47,.45,.42), frame=(.34,.33,.31), deck=(.29,.28,.27),
             liner=(.26,.26,.25), rack=(.36,.35,.34), recess=(.19,.19,.18),
             frost=(.60,.58,.54), lap=(.80,.75,.66), fastener=(.57,.55,.51),
             weld=(.41,.40,.38), scar=(.18,.14,.12))
ROLES = dict(deck='deck', frame='frame', rack='machinery', plant='machinery')
INNER = dict(wall=(.048,.046,.043), deck=(.072,.068,.061),
             frame=(.085,.080,.071), machinery=(.091,.085,.073))


def weather_field(rng, cells):
    """A wrapped, smoothly interpolated field with no drawing or joint coordinates."""
    lattice = rng.standard_normal((cells, cells))
    i, f = divmod(np.arange(PATCH)*cells, PATCH)
    t = f/PATCH
    t = t*t*(3-2*t)
    next_i = (i+1) % cells
    along = lattice[:, i]*(1-t) + lattice[:, next_i]*t
    return along[i]*(1-t[:,None]) + along[next_i]*t[:,None]


@lru_cache(maxsize=1)
def tile_patch():
    """Micropitting, oxidized coating and exposed metal. No structural motifs."""
    rng = np.random.default_rng(2486)
    dirt = np.tanh(weather_field(rng, 8))
    oxidation = weather_field(rng, 32)
    grain = weather_field(rng, 64)
    pits = weather_field(rng, 128)
    coat = np.tanh(.88*oxidation + .73*grain + .38*pits - .23*dirt)
    lum = 149 + 85*coat - 12*dirt
    ao = 241 + 13*coat - 6*dirt
    rough = 156 - 76*coat + 18*dirt
    metal = 126 + 83*coat - 15*dirt
    h = .34*oxidation + .23*grain + .14*pits
    dy = (np.roll(h,-1,0)-np.roll(h,1,0))*.5
    dx = (np.roll(h,-1,1)-np.roll(h,1,1))*.5
    n = np.stack((-dx,dy,np.ones_like(dx)),axis=-1)
    n /= np.linalg.norm(n,axis=-1,keepdims=True)
    return dict(albedo=np.round(np.stack((lum,lum*.985,lum*.952),axis=-1)).astype(np.uint8),
                normal=np.round(n*127.5+127.5).astype(np.uint8),
                orm=np.clip(np.round(np.stack((ao,rough,metal),axis=-1)),0,255).astype(np.uint8))


@lru_cache(maxsize=2)
def tile_files(folder, band):
    folder.mkdir(parents=True, exist_ok=True)
    result = {}
    for role, patch in tile_patch().items():
        result[role] = folder / f'neutral_{band}_{role}.png'
        tile = Image.fromarray(np.tile(patch,(band//PATCH,band//PATCH,1)))
        tile.save(result[role], compress_level=4)
    return result


def material(folder, band, name='station_neutral_skin', base_tone=None):
    import bpy

    paths = tile_files(folder,band)
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    if base_tone is None:
        for k,v in FINISH.items():
            m[k] = v
    else:
        m['ps_inside'] = 1
        m['interior_trim'] = 'station_neutral'
    n, links = m.node_tree.nodes, m.node_tree.links
    bs = n['Principled BSDF']
    tex = {}
    for role,path in paths.items():
        tex[role] = n.new('ShaderNodeTexImage')
        tex[role].image = bpy.data.images.load(str(path),check_existing=True)
        if role != 'albedo':
            tex[role].image.colorspace_settings.name = 'Non-Color'
    if base_tone is None:
        colour = n.new('ShaderNodeVertexColor'); colour.layer_name = 'station_wear'
        mix = n.new('ShaderNodeMixRGB'); mix.blend_type = 'MULTIPLY'; mix.inputs[0].default_value = 1
        links.new(tex['albedo'].outputs[0],mix.inputs[1]); links.new(colour.outputs[0],mix.inputs[2])
        links.new(mix.outputs[0],bs.inputs['Base Color'])
    else:
        mix = n.new('ShaderNodeMix'); mix.data_type = 'RGBA'; mix.blend_type = 'MULTIPLY'
        mix.inputs['Factor'].default_value = 1
        mix.inputs['B'].default_value = (*[2*c for c in base_tone],1)
        links.new(tex['albedo'].outputs[0],mix.inputs['A'])
        links.new(mix.outputs['Result'],bs.inputs['Base Color'])
    sep = n.new('ShaderNodeSeparateColor'); links.new(tex['orm'].outputs[0],sep.inputs[0])
    links.new(sep.outputs['Green'],bs.inputs['Roughness']); links.new(sep.outputs['Blue'],bs.inputs['Metallic'])
    group = bpy.data.node_groups.get('glTF Material Output') or bpy.data.node_groups.new('glTF Material Output','ShaderNodeTree')
    if not group.interface.items_tree:
        group.interface.new_socket('Occlusion',in_out='INPUT',socket_type='NodeSocketFloat')
    ao = n.new('ShaderNodeGroup'); ao.node_tree = group; links.new(sep.outputs['Red'],ao.inputs['Occlusion'])
    nm = n.new('ShaderNodeNormalMap'); links.new(tex['normal'].outputs[0],nm.inputs['Color'])
    links.new(nm.outputs[0],bs.inputs['Normal'])
    return m


def inside_materials(folder):
    # Keep Interior Kit V2 geometry and role values. Exposed rooms also use
    # weathering without the shared trim's painted panel grid and bolt rows.
    return {role: material(folder,1024,'station_in_'+role,rgb) for role,rgb in INNER.items()}


def lamp_material(name, rgb, strength):
    import bpy

    m = bpy.data.materials.new('station_lamp_'+name); m.use_nodes = True
    bs = m.node_tree.nodes['Principled BSDF']
    bs.inputs['Base Color'].default_value = (.042,.038,.032,1)
    bs.inputs['Roughness'].default_value = .31
    bs.inputs['Emission Color'].default_value = (*rgb,1)
    bs.inputs['Emission Strength'].default_value = strength
    return m


def paint(ob, skin, insides, lamps, wreck, band, scale):
    zone, module = ob['zone'], ob['module']
    me = ob.data
    if ob['inside']:
        mat = insides[ROLES.get(zone,'wall')]
        tile = 1.6
    elif zone in ('blue','battery','glazing','viewport'):
        mat = lamps[zone]
        tile = TILE
    else:
        mat = skin
        tile = TILE
    me.materials.clear(); me.materials.append(mat)
    me.uv_layers.new(name='UVMap')
    if mat != skin:
        layer = None
    else:
        layer = me.color_attributes.new(name='station_wear',type='BYTE_COLOR',domain='CORNER')
    # Adding the color layer can invalidate Blender's earlier UV handle.
    uv = me.uv_layers['UVMap']
    coords = np.empty((len(me.loops),2),np.float32)
    color = np.ones((len(me.loops),4),np.float32)
    # A bigger map stores more weather repeats at the same physical scale.
    uv_scale = scale/tile * (4096/band if mat == skin else 1)
    for face in me.polygons:
        n = face.normal
        axis = max(range(3), key=lambda i: abs(n[i]))
        a,b = ((1,2),(0,2),(0,1))[axis]
        for li in face.loop_indices:
            p = me.vertices[me.loops[li].vertex_index].co
            coords[li] = (p[a]*uv_scale,p[b]*uv_scale)
            if layer is not None:
                # Slow dirt catch and underside wear are separate from the short-range maps.
                world = ob.matrix_world @ p
                down = max(0,-n.z)
                use = .89+.09*math.sin(world.z*.22+world.x*.21)
                burn = 1.0
                if wreck and (module.startswith(('snap_','debris_')) or zone == 'scar'):
                    burn = .43+.18*math.sin(world.y*.54+world.x*.37)**2
                elif wreck:
                    phase = math.atan2(world.y,world.x)
                    burn -= .53*math.exp(-((phase-1.80)/.16)**2)*min(1,math.hypot(world.x,world.y)/25)
                # Plate, fastener and stitch colours stay on those actual faces.
                # No UV mask can add their outlines to the surrounding pressure skin.
                tone = TONES.get(zone,TONES['plate'])
                color[li,:3] = np.asarray(tone)*use*(1-.20*down)*burn
    uv.data.foreach_set('uv',coords.ravel())
    if layer is not None:
        layer.data.foreach_set('color',color.ravel())
