"""Station coats on the same neutral mill finish as the shipyard."""
import neutral_finish as steel

PATCH = 512
PERIOD_WORLD = steel.TILE_WORLD / 4  # Same ~.002 world-unit pits as S2.
JOINT_ZONES = frozenset(('lap', 'fastener', 'weld'))
RECESS_ZONES = frozenset(('recess', 'port_frame'))
SHIP_LIGHT_LIMIT = .8  # brightest linear channel, per recipe emissive audit
FINISH = dict(authored_look=1, rim_soft=True, ao_light=.46, rim=.17, rim_tint=.16)
COATS = dict(steel.STEEL, lap=(.76,.74,.70), fastener=steel.STEEL['bare_metal'],
             weld=(.61,.60,.57), port_frame=(.38,.37,.35), liner=steel.STEEL['recess'],
             frost=(.60,.58,.54), rack=(.44,.43,.41), scar=steel.STEEL['scorch'])
ROLES = dict(deck='deck', frame='frame', rack='machinery', plant='machinery')
INNER = dict(wall=(.048,.046,.043), deck=(.072,.068,.061),
             frame=(.085,.080,.071), machinery=(.091,.085,.073))


def tile_images(folder, band):
    # The maps keep the station's size bands. Only micro relief and roughness
    # need more amplitude than S2 to retain the station's run 5 detail.
    return steel.maps(folder,band,f'neutral_{band}',repeats=band//PATCH,
                      seeds_per_side=128,relief=1.8,rough_span=.59)


def material(images, name='station_neutral_skin', base_tone=None):
    if base_tone is None:
        m = steel.material(name,images,wear_layer='station_wear')
        for k,v in FINISH.items():
            m[k] = v
    else:
        m = steel.material(name,images,base_factor=tuple(2*c for c in base_tone))
        m['ps_inside'] = 1
        m['interior_trim'] = 'station_neutral'
    return m


def inside_materials(folder):
    # Keep Interior Kit V2 geometry and role values. Exposed rooms also use
    # weathering without the shared trim's painted panel grid and bolt rows.
    images = tile_images(folder,1024)
    return {role: material(images,'station_in_'+role,rgb) for role,rgb in INNER.items()}


def lamp_material(name, rgb=(0,0,0), strength=0):
    import bpy

    m = bpy.data.materials.new('station_lamp_'+name); m.use_nodes = True
    bs = m.node_tree.nodes['Principled BSDF']
    if max(rgb)*strength >= SHIP_LIGHT_LIMIT:
        raise ValueError('station lamp exceeds the ship glow budget: '+name)
    bs.inputs['Base Color'].default_value = (.023,.022,.019,1)
    bs.inputs['Roughness'].default_value = .57
    bs.inputs['Emission Color'].default_value = (*rgb,1)
    bs.inputs['Emission Strength'].default_value = strength
    return m


def lamps(wreck):
    dark = lamp_material('dark')
    if wreck:
        dim = lamp_material('cold',(.46,.57,.73),.12)
        return dict(port_dark=dark,port_dim=dim,port_lit=dark,blue=dim,battery=dark)
    warm = (1,.76,.53)
    return dict(port_dark=dark,port_dim=lamp_material('warm_dim',warm,.18),
                port_lit=lamp_material('warm',warm,.42),
                blue=lamp_material('marker',warm,.28),battery=dark)


def paint(ob, skin, insides, lamps, band, scale, tree):
    zone, module = ob['zone'], ob['module']
    me = ob.data
    coat = None
    if ob['inside']:
        mat = insides[ROLES.get(zone,'wall')]
        band = 1024
    elif zone in lamps:
        mat = lamps[zone]
    else:
        mat = skin
        if zone == 'scar' and not module.startswith(('snap_','debris_')):
            raise ValueError('scorch must be on modeled fracture or debris: '+module)
        coat = COATS.get(zone,COATS['plate'])
    me.materials.clear()
    me.materials.append(mat)
    sheltered = coat is not None and zone in RECESS_ZONES
    steel.paint_mesh(me,'UVMap','station_wear',coat,scale=scale,
                     repeat_world=PERIOD_WORLD*(band//PATCH),tree=tree if sheltered else None,
                     transform=ob.matrix_world if sheltered else None,
                     quiet=zone in JOINT_ZONES|{'edge','frame','scar'},color_type='BYTE_COLOR')
