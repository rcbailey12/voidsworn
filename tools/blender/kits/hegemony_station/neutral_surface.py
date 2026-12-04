"""Station-specific interior roles and lamps on the shared neutral stack."""
import neutral_stack as steel

JOINT_ZONES = frozenset(('lap', 'fastener', 'weld'))
SHIP_LIGHT_LIMIT = .8  # brightest linear channel, per recipe emissive audit
FINISH = steel.FINISH
DETAIL_FLOOR = dict(normal=2.754, albedo=.144, rough=.149)  # run 5, rounded up
ROLES = dict(deck='deck', frame='frame', rack='machinery', plant='machinery')
INNER = dict(wall=(.048,.046,.043), deck=(.072,.068,.061),
             frame=(.085,.080,.071), machinery=(.091,.085,.073))


def inside_material(images, name, base_tone):
    m = steel.material(name,images,tint=tuple(2*c for c in base_tone))
    m['ps_inside'] = 1
    m['interior_trim'] = 'station_neutral'
    return m


def inside_materials(folder):
    images = steel.maps(folder,1024,'station_in')
    return {role: inside_material(images,'station_in_'+role,rgb) for role,rgb in INNER.items()}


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


def paint(ob, skin, insides, lamps):
    zone = ob['zone']
    me = ob.data
    if ob['inside']:
        ob['role'] = 'interior'
        return steel.paint(ob,zone if zone in steel.COATS else 'liner',insides[ROLES.get(zone,'wall')])
    if zone in lamps:
        me.materials.clear()
        me.materials.append(lamps[zone])
        ob['emissive_zone'] = True
        return {}
    if zone not in steel.COATS:
        raise ValueError('unpainted station zone: '+zone)
    return steel.paint(ob,zone,skin,'station_wear')
