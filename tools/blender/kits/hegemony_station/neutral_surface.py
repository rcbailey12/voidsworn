"""Neutral lap-plate paint stack. Geometry gives the large seams their depth."""
from functools import lru_cache
import math

import bpy
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

import interior_trim

TILE = 5.0  # physical world units per PBR repeat, not a ship-wide projection
FINISH = dict(authored_look=1, rim_soft=True, ao_light=.46, rim=.17, rim_tint=.16)
TONES = dict(plate=(.57,.55,.51), plate2=(.85,.80,.70), trim=(.37,.35,.32),
             edge=(.47,.45,.42), frame=(.34,.33,.31), deck=(.29,.28,.27),
             liner=(.26,.26,.25), rack=(.36,.35,.34), recess=(.19,.19,.18),
             frost=(.60,.58,.54), lap=(.80,.75,.66), fastener=(.57,.55,.51),
             weld=(.41,.40,.38), scar=(.18,.14,.12))
ROLES = dict(deck='deck', frame='frame', rack='machinery', plant='machinery')
INNER = dict(wall=(.048,.046,.043), deck=(.072,.068,.061),
             frame=(.085,.080,.071), machinery=(.091,.085,.073))


def tile_patch():
    """Draw one 512px lap plate with signed relief and actual coating duty masks."""
    h, duty = Image.new('L', (512,512), 60), Image.new('L', (512,512), 0)
    d, m = ImageDraw.Draw(h), ImageDraw.Draw(duty)
    d.rounded_rectangle((15,17,503,503), 19, fill=112)
    m.rounded_rectangle((15,17,503,503), 19, fill=100)
    d.rounded_rectangle((32,29,494,488), 14, fill=136)
    m.rounded_rectangle((32,29,494,488), 14, fill=171)
    for y in (45, 468):
        for x in (55,145,255,365,454):
            d.ellipse((x-19,y-17,x+19,y+17), fill=76)
            m.ellipse((x-19,y-17,x+19,y+17), fill=21)
            d.regular_polygon((x,y,11), 6, rotation=30, fill=207)
            m.regular_polygon((x,y,11), 6, rotation=30, fill=255)
    for j in range(5):
        x = 76+j*27
        d.rounded_rectangle((x,96,x+17,206), 6, fill=84)
        m.rounded_rectangle((x,96,x+17,206), 6, fill=22)
    for j in range(16):
        x = 215+j*14
        d.arc((x,414,x+21,438), 50, 280, fill=197, width=6)
        m.arc((x,414,x+21,438), 50, 280, fill=244, width=6)
    # Short heat-stained stitches and the abraded lips beside them.
    for y in (93,233,354):
        for x in range(218,465,31):
            d.rounded_rectangle((x,y,x+19,y+14),4,fill=85)
            m.rounded_rectangle((x-1,y-2,x+23,y+15),4,fill=20)
            d.line((x,y+9,x+19,y+9),fill=181,width=4)
            m.line((x,y+9,x+19,y+9),fill=255,width=4)
    for j in range(13):
        y = 238+j*12
        d.line((46,y,157,y+2),fill=96,width=5)
        m.line((46,y,157,y+2),fill=30,width=5)
        m.line((46,y+5,157,y+7),fill=226,width=3)
    # Stamped handling wear, following the maintenance cover and weld rather than a uniform grit carpet.
    for j in range(9):
        x, y = 290+(j*37)%162, 117+(j*29)%236
        d.line((x,y,x+34,y+15), fill=120, width=3)
        m.line((x,y,x+34,y+15), fill=219, width=3)
    h = np.asarray(h.filter(ImageFilter.GaussianBlur(1.7)), np.float32)
    duty = np.asarray(duty)
    ao = np.select((duty<45, duty<145), (136, 198), default=247)
    rough = np.select((duty<45, duty<145, duty<208), (239, 178, 119), default=55)
    metal = np.select((duty<45, duty<208), (23, 89), default=222)
    # Exposed lips and recessed grime are separate value layers under the same key light.
    lum = np.select((duty<45, duty<145, duty<208), (21, 72, 161), default=225).astype(np.float32)
    y, x = np.ogrid[:512,:512]
    lum *= 1-.18*np.exp(-((x-51)/36)**2) * np.exp(-np.maximum(0,y-45)/140)
    lum *= 1+.03*np.cos(y*.78)*np.cos(x*.046)
    dy, dx = np.gradient(h*.065)
    n = np.stack((-dx,dy,np.ones_like(dx)),axis=-1)
    n /= np.linalg.norm(n,axis=-1,keepdims=True)
    return dict(albedo=np.stack((lum,lum*.985,lum*.952),axis=-1).astype(np.uint8),
                normal=np.round(n*127.5+127.5).astype(np.uint8),
                orm=np.stack((ao,rough,metal),axis=-1).astype(np.uint8))


@lru_cache(maxsize=2)
def tile_files(folder, band):
    folder.mkdir(parents=True, exist_ok=True)
    result = {}
    for role, patch in tile_patch().items():
        result[role] = folder / f'neutral_{band}_{role}.png'
        tile = Image.new('RGB', (band,band))
        for row in range(band//512):
            shift = (row % 2) * 256
            line = np.roll(np.tile(patch,(1,band//512,1)),shift,axis=1)
            tile.paste(Image.fromarray(line),(0,row*512))
        tile.save(result[role], compress_level=4)
    return result


def material(folder, band):
    paths = tile_files(folder,band)
    m = bpy.data.materials.new('station_neutral_skin')
    m.use_nodes = True
    for k,v in FINISH.items():
        m[k] = v
    n, links = m.node_tree.nodes, m.node_tree.links
    bs = n['Principled BSDF']
    tex = {}
    for role,path in paths.items():
        tex[role] = n.new('ShaderNodeTexImage')
        tex[role].image = bpy.data.images.load(str(path),check_existing=True)
        if role != 'albedo':
            tex[role].image.colorspace_settings.name = 'Non-Color'
    colour = n.new('ShaderNodeVertexColor'); colour.layer_name = 'station_wear'
    mix = n.new('ShaderNodeMixRGB'); mix.blend_type = 'MULTIPLY'; mix.inputs[0].default_value = 1
    links.new(tex['albedo'].outputs[0],mix.inputs[1]); links.new(colour.outputs[0],mix.inputs[2])
    links.new(mix.outputs[0],bs.inputs['Base Color'])
    sep = n.new('ShaderNodeSeparateColor'); links.new(tex['orm'].outputs[0],sep.inputs[0])
    links.new(sep.outputs['Green'],bs.inputs['Roughness']); links.new(sep.outputs['Blue'],bs.inputs['Metallic'])
    group = bpy.data.node_groups.get('glTF Material Output') or bpy.data.node_groups.new('glTF Material Output','ShaderNodeTree')
    if not group.interface.items_tree:
        group.interface.new_socket('Occlusion',in_out='INPUT',socket_type='NodeSocketFloat')
    ao = n.new('ShaderNodeGroup'); ao.node_tree = group; links.new(sep.outputs['Red'],ao.inputs['Occlusion'])
    nm = n.new('ShaderNodeNormalMap'); links.new(tex['normal'].outputs[0],nm.inputs['Color'])
    links.new(nm.outputs[0],bs.inputs['Normal'])
    return m


def inside_materials():
    # Shared Interior Kit V2 trim implementation, with the station's own role values.
    spec = dict(style='panels', seed=2486, metal=.56, rough=(.44,.85), relief=7.2, grime=.28, var=.20)
    return {role: interior_trim.trim_material('station_in_'+role,'station_neutral',spec,rgb,light=False)
            for role,rgb in INNER.items()}


def lamp_material(name, rgb, strength):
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
    uv = me.uv_layers.new(name='UVMap')
    if mat != skin:
        layer = None
    else:
        layer = me.color_attributes.new(name='station_wear',type='BYTE_COLOR',domain='CORNER')
    uv = me.uv_layers['UVMap']
    coords = np.empty((len(me.loops),2),np.float32)
    color = np.ones((len(me.loops),4),np.float32)
    # A bigger map stores more plates, not smaller plates, so units stay fixed across bands.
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
                tone = TONES.get(zone,TONES['plate'])
                color[li,:3] = np.asarray(tone)*use*(1-.20*down)*burn
    uv.data.foreach_set('uv',coords.ravel())
    if layer is not None:
        layer.data.foreach_set('color',color.ravel())
