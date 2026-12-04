"""Shared neutral maintenance steel, authored by surface duty like the ship stacks."""
import math

AUTHORED_LOOK = True
AO_LIGHT = .45
FINISH = dict(authored_look=1, rim_soft=True, ao_light=AO_LIGHT, ao_light_affect=AO_LIGHT,
              rim=.17, rim_tint=.16, paint_stack='neutral')
LAYERS = dict(bump_strength=1.0, bump_distance=.045)
SCALE = 1.0

# Linear tones. Broad changes belong to distinct metal plates and assemblies.
COATS = {
    'plate': ((.34,.32,.29),.54,.54), 'plate2': ((.50,.47,.42),.34,.49),
    'trim': ((.20,.19,.17),.64,.57), 'edge': ((.30,.29,.27),.34,.77),
    'frame': ((.25,.24,.22),.61,.64), 'deck': ((.20,.186,.162),.69,.40),
    'recess': ((.083,.075,.063),.83,.32), 'weld': ((.43,.39,.33),.40,.68),
    'oxide': ((.26,.175,.105),.77,.27), 'pipe': ((.25,.225,.19),.45,.67),
    'bare_metal': ((.43,.40,.37),.25,.85), 'scorch': ((.18,.148,.125),.93,.12),
    'heated_steel': ((.14,.092,.063),.76,.38),
    'lap': ((.42,.40,.36),.42,.60), 'fastener': ((.50,.47,.42),.25,.79),
    'port_frame': ((.125,.12,.11),.67,.60), 'liner': ((.090,.082,.072),.66,.54),
    'frost': ((.46,.43,.38),.58,.49), 'rack': ((.17,.16,.15),.71,.52),
    'plant': ((.19,.17,.14),.68,.62), 'scar': ((.18,.148,.125),.93,.12),
    'hazard': ((.21,.15,.072),.67,.34), 'stencil': ((.16,.15,.13),.58,.38),
}
PROFILES = ('field','lip','paired','shelter')
GRID = (32, 4, .09)
ZONES = {f'{zone}_{profile}': {} for zone in COATS for profile in PROFILES}
SWATCHES = [(f'{zone}_{profile}',i,j) for i,zone in enumerate(COATS) for j,profile in enumerate(PROFILES)]
COLUMN = {zone:i for i,zone in enumerate(COATS)}
MARKINGS = frozenset(('hazard','stencil'))


def stencil_image():
    """Original maintenance marking, printed on a dedicated bolted plate."""
    import numpy as np
    from PIL import Image, ImageDraw
    import paint_stack as ps

    im = Image.new('RGBA',(256,128),(0,0,0,255))
    draw = ImageDraw.Draw(im)
    font = Image.new('L',(80,16))
    ImageDraw.Draw(font).text((2,1),'SERVICE',fill=255)
    im.paste((255,255,255,255),(32,12,224,73),font.crop((0,0,56,15)).resize((192,61)))
    draw.line((36,87,218,87),fill=(255,)*4,width=4)
    for x in (39,61,82,150,174,206):
        draw.rectangle((x,97,x+8,110), fill=(255,)*4)
    return ps.np_image('neutral_service_stencil',np.asarray(im,dtype=np.float32)/255,False)


def surface_layers(c, key, _tiles):
    """Clean lacquer, fitted metal lip, contact grime and directional runoff."""
    from paint_stack import math_, mixc, mulc, node, ramp

    zone, profile = key.rsplit('_',1)
    base, rough, metal = COATS[zone]
    nt = c.nt
    uv = node(nt,'ShaderNodeUVMap',uv_map='kit_profile')
    xy = node(nt,'ShaderNodeSeparateXYZ')
    nt.links.new(uv.outputs[0],xy.inputs[0])
    u,v = xy.outputs[0],xy.outputs[1]
    op = lambda mode,a,b: math_(nt,mode,a,b)
    inv = lambda a: op('SUBTRACT',1.,a)
    height = op('MULTIPLY',u,0.)
    if zone in MARKINGS:
        if zone == 'hazard':
            bands = op('ADD',op('MULTIPLY',u,4.),op('MULTIPLY',v,1.75))
            phase = math_(nt,'FRACT',bands)
            yellow = ramp(nt,phase,.43,.55)
            col = mixc(nt,(.052,.041,.028),(.46,.286,.075),yellow)
        else:
            plate = node(nt,'ShaderNodeTexImage',image=c.decal_atlas,extension='EXTEND')
            nt.links.new(uv.outputs[0],plate.inputs[0])
            col = mixc(nt,base,(.64,.62,.51),plate.outputs['Color'])
        return col,height,rough,metal
    if profile == 'field':
        return base,height,rough,metal

    d = op('MINIMUM',u,inv(u)) if profile == 'paired' else u
    # Within one profile the order is recess, silver lip, satiny field. There is
    # no middle stripe or repeating panel line. The UV fitter puts d=0 at a
    # modeled crease and never puts the paired profile on an open-ended face.
    shadow = inv(ramp(nt,d,.074,.111))
    lip = op('MULTIPLY',ramp(nt,d,.072,.128),inv(ramp(nt,d,.15,.238)))
    soot = (.014,.011,.008) if zone in ('scorch','scar','heated_steel') else (.011,.010,.008)
    worked = tuple(c*.52 for c in base) if zone in ('scorch','scar','heated_steel') else (.73,.68,.60)
    col = mixc(nt,mixc(nt,base,soot,shadow),worked,lip)
    height = op('ADD',op('MULTIPLY',shadow,-.20),op('MULTIPLY',lip,.22))
    roughness = op('MAXIMUM',op('SUBTRACT',rough,op('MULTIPLY',lip,.23)),op('MULTIPLY',shadow,.96))
    metallic = op('MAXIMUM',metal,op('MULTIPLY',lip,.81))
    # A smooth runoff tail in a real sheltered recess. It fades along the face,
    # not through point noise, and can never become granite or a blotch mask.
    if profile == 'shelter':
        run = op('MULTIPLY',inv(ramp(nt,d,.10,.46)),ramp(nt,v,.20,.96))
        col = mulc(nt,col,op('SUBTRACT',1.,op('MULTIPLY',run,.49)))
        roughness = op('MAXIMUM',roughness,op('MULTIPLY',run,.87))
    c.ao = op('SUBTRACT',1.,op('MULTIPLY',shadow,.31))
    return col,height,roughness,metallic


def maps(folder, res, cell):
    import sys
    import paint_stack as ps

    return ps.bake_kit_trim(sys.modules[__name__],folder,cell,res,GRID,SWATCHES,stencil_image())


def material(name, images, wear=None, tint=None):
    import bpy
    import paint_stack as ps
    from paint_stack import mulc

    m = ps.textured(name, images['albedo'], images['orm'], images['normal'])
    nt = m.node_tree
    bs = nt.nodes['Principled BSDF']
    tex = next(n for n in nt.nodes if n.type=='TEX_IMAGE' and n.image==images['albedo'])
    if wear:
        attr = nt.nodes.new('ShaderNodeVertexColor')
        attr.layer_name = wear
        nt.links.new(mulc(nt,tex.outputs['Color'],attr.outputs['Color']),bs.inputs['Base Color'])
    elif tint:
        mix = nt.nodes.new('ShaderNodeMix')
        mix.data_type = 'RGBA'
        mix.blend_type = 'MULTIPLY'
        mix.inputs['Factor'].default_value = 1
        mix.inputs['B'].default_value = (*tint,1)
        nt.links.new(tex.outputs['Color'],mix.inputs['A'])
        nt.links.new(mix.outputs['Result'],bs.inputs['Base Color'])
    orm = next(n for n in nt.nodes if n.type=='TEX_IMAGE' and n.image==images['orm'])
    settings = bpy.data.node_groups.get('glTF Material Output')
    if settings is None:
        settings = bpy.data.node_groups.new('glTF Material Output','ShaderNodeTree')
        settings.interface.new_socket(name='Occlusion',in_out='INPUT',socket_type='NodeSocketFloat')
    out = nt.nodes.new('ShaderNodeGroup')
    out.node_tree = settings
    channels = next(n for n in nt.nodes if n.type=='SEPARATE_COLOR' and n.inputs[0].links[0].from_node==orm)
    nt.links.new(channels.outputs[0],out.inputs['Occlusion'])
    if wear:
        for key,value in FINISH.items():
            m[key] = value
    return m


def paint(ob, zone, mat, wear=None, *, joint_slot=-1):
    """Fit the trim to mesh creases. Coplanar edges and smooth splits get field."""
    from collections import defaultdict
    import numpy as np

    mesh = ob.data
    cols,rows,pad = GRID
    column = COLUMN[zone]
    mesh.uv_layers.new(name='UVMap')
    uvs = np.zeros((len(mesh.loops),2),np.float32)
    if wear:
        ca = mesh.color_attributes.new(name=wear, type='FLOAT_COLOR', domain='CORNER')
        mesh.color_attributes.active_color = ca
        colors = np.ones((len(mesh.loops),4),np.float32)
    coords = [v.co.copy() for v in mesh.vertices]
    faces, edges = [], defaultdict(list)
    parent = list(range(len(coords)))

    def root(i):
        while parent[i]!=i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i

    for face in mesh.polygons:
        ids = tuple(face.vertices)
        ring = [tuple(sorted(pair)) for pair in zip(ids,ids[1:]+ids[:1])]
        faces.append(ring)
        for a,b in ring:
            parent[root(b)] = root(a)
            edges[a,b].append(face.index)
    tone = {}
    stats = dict(field=0, lip=0, paired=0, shelter=0, markings=0)
    for face, ring in zip(mesh.polygons, faces):
        ids = tuple(face.vertices)
        xyz = [coords[i] for i in ids]
        normal = face.normal
        sharp = [(a,b) for a,b in ring if len(edges[a,b])>1 and any(
            normal.dot(mesh.polygons[j].normal)<.88 for j in edges[a,b] if j!=face.index)]
        profile = 'field'
        if zone in MARKINGS:
            profile = 'field'
            stats['markings'] += 1
        elif sharp and face.area>.012 and face.material_index!=joint_slot:
            profile = 'shelter' if zone in ('recess','pipe','port_frame','liner') else 'lip'
        candidates = sharp if profile!='field' else ring
        score = lambda ab:(coords[ab[1]]-coords[ab[0]]).length_squared
        if zone in MARKINGS:
            # On the face of a plaque the narrow side is the text's vertical.
            # Ignore the thin raised border of the plaque when picking that axis.
            a,b = min(candidates,key=lambda pair:score(pair) if score(pair)>.002 else float('inf'))
        else:
            a,b = max(candidates,key=score)
        edge = coords[b]-coords[a]
        along = edge.normalized()
        if zone in MARKINGS and along.z<0:
            along = -along
        across = normal.cross(along)
        if (face.center-coords[a]).dot(across)<0:
            across = -across
        us = [(p-coords[a]).dot(across) for p in xyz]
        vs = [p.dot(along) for p in xyz]
        if profile == 'lip' and len(ids)==4:
            end = {i for i,d in zip(ids,us) if max(us)-d<.001}
            if len(end)==2 and tuple(sorted(end)) in sharp:
                profile = 'paired'
        stats[profile] += 1
        width,span = max(max(us)-min(us),1e-6),max(max(vs)-min(vs),1e-6)
        for li,u,v in zip(face.loop_indices,us,vs):
            u = (u-min(us))/width
            v = (v-min(vs))/span
            if profile in ('lip','shelter'):
                # A small face uses a larger fraction of the lip at the same
                # world reach. The other end is unpainted, never a false seam.
                u *= max(.33,min(1.,width/.48))
            uvs[li] = ((column+pad+u*(1-2*pad))/cols,
                       (PROFILES.index(profile)+pad+v*(1-2*pad))/rows)
        if wear:
            seed = root(ids[0])
            if seed not in tone:
                x,y,z = coords[seed]
                h = math.sin(x*12.9898+y*78.233+z*37.719)*43758.5453
                shade = .86+.14*(h%1)
                tone[seed] = shade
            shade = tone[seed]
            if zone in ('scorch','scar'):
                colors[list(face.loop_indices),:3] = (.178*shade,.139*shade,.112*shade)
            else:
                if face.material_index==joint_slot:
                    shade = min(1.,shade*1.15)
                colors[list(face.loop_indices),:3] = shade
    mesh.uv_layers['UVMap'].data.foreach_set('uv',uvs.ravel())
    mesh.uv_layers.active_index = mesh.uv_layers.find('UVMap')
    if wear:
        ca.data.foreach_set('color',colors.ravel())
    mesh.materials.clear()
    mesh.materials.append(mat)
    mesh.polygons.foreach_set('material_index',np.zeros(len(mesh.polygons),np.int32))
    return stats
