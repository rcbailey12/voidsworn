"""GA1, the Glasswright aperture (data.js i_carrier, Carrier). I16-HYBRID: the woven ribs, leaf windows and sunk O1 seat of the
Opus clay, the wide open launch galleries and long needle prow of the Astra clay, and the Ark's almond steering jets.

The mesh is authored: the payloads named in HYBRID_FILES hold every point, triangle, paint zone and hard edge in sheet units (+X bow, +Y
port, +Z up, 16.9534 units to one ship length). This file gives them their objects, paint fields, mounts, seams and hard points.
Every lit face is a standalone gw_light object, because the paint stack files an object by its first material and would otherwise
paint a lamp as plain pearl. The prow needle runs past one ship length, so the sheet shows it a little short and the weapon fit, which
runs after the ship is scaled, lays the full needle, its iris and the O1 head (lay_weapons).
  python THIS_FILE review TEMP_OUT
  python THIS_FILE layout TEMP_OUT docs/ship_pipeline/build_sheets/ithar_GA1
"""
import math
from pathlib import Path
import sys

try:
    import numpy as np
except ModuleNotFoundError:     # weapon_match_selftest.py reads this file in a plain Python with no packages
    np = None

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[4]
CODE = 'ithar_GA1'
SHORT = 'GA1 Aperture'
NAME = 'Glasswright aperture GA1'
PICK = 'V1'
FACTION = 'The Glasswrights (ithar)'
CLASS = 'Carrier'
LENGTH = 16.5
GAME_SHIP = 'i_carrier'
GAME = 'data.js i_carrier (Carrier); CLS_LEN Carrier = 16.5, SHIP_K 1.6 = 26.4 on the board'
BEAUTY = 'contrib/muse/design/glasswright_family_2026_11/img/carrier_aperture_v1.webp'
SHEET = dict(version=2, round='Wave 4B I16-HYBRID', date='2026-12-30', stage='hybrid sculpt')
CAMERA = dict(az=64.0, el=36.0, roll=-10.0, scale=32.0)
CLOSE = dict(daz=-8, del_=4, scale=0.42, target=(-0.06, 0.12, 0.0))
COMPARE_NOTE = ['One closed skin of flowing silver ribs parts round leaf windows and two open launch galleries.',
                'The prow draws out in one long taper to a needle; O1 turns in a seat sunk into the spine.']
SIDE_NOTE = 'One long leaf: a vaulted gallery in each flank, almond steering jets fore and aft, one concentric stern drive.'
INSIDE_NOTE = 'A pressure wall from collar to collar, three floors, eleven rooms and the lens train of the lance, cut at three breaks.'

HYBRID_FILES = (
    'i16_hybrid/hull.npz',
    'i16_hybrid/fittings.npz',
    'i16_hybrid/rooms.npz',
    'i16_hybrid/machines.npz',
)
ZONES = ('gw_pearl', 'gw_silver', 'gw_mosaic', 'gw_light', 'gw_smoke',
         'gw_in_frame', 'gw_in_amber', 'gw_in_socket', 'gw_in_violet', 'gw_in_green', 'gw_in_light')

XS, XB = -7.05, 6.95                                    # the woven skin runs from the drive collar to the prow cuff
W = 2.86                                                # its widest half beam
S = (LENGTH / 26.0) ** 0.7
SKIN = 0.05                                             # shell thickness
UNITS = 16.953449249267578                              # sheet units in one ship length, the scale of the hull in the game
BAY = dict(x=-0.55, len=6.46, hgt=1.43, depth=2.23, z=0.375)     # each gallery's mouth; the depth runs in to the spine wall
BAY_CLEAR = 0.235                                       # the pressure wall stands this far under the pearl
SPINE = 0.59                                            # half the width of the room between the two galleries
TURRET_X = -2.6
O1_PIVOT = (TURRET_X, 0.0, 1.62551114)
O1_SEAT = (-2.154, 0.0, 1.478)                          # where the head's foot meets its seat, level with the bearing ring
LANCE_X = 8.48624964                                    # the muzzle of the lance
NEEDLE_X = 8.20                                         # the needle forward of here is drawn in on the sheet, and full in the game
DRIVE = dict(x=-8.45759982, radius=1.1868, width=2.3736, height=2.4288, recess=0.4278, inner_r=0.621)
BREAKS = (-5.45, -4.15, 3.05)
JETS = (((-5.0, 1.7072010, 0.0), (0.0213355, 0.7639118, -0.6449679)), ((4.0, 1.8503602, 0.0), (0.2083394, 0.9132860, 0.3500048)))
BREACHES = ((4.6, 1.38431008, 0.543760206, 'prow'), (3.6, -1.86903132, 0.654741875, 'prow'), (1.6, 1.42680785, 1.24161462, 'mid'),
            (-1.63488509, -1.11598885, 1.65457413, 'mid'), (-6.05651171, 2.22067217, 0.582408333, 'eng'))
BOARDS = ((-4.2, 1.88683741, 0.0), (4.8, -1.64983525, 0.0))
FLOORS = (('hold', -1.02, -6.50, 3.40), ('nave', -0.225, -5.86, 3.94), ('choir', 0.46, -5.86, 3.94))
ROOMS = (('resonator hall', (-6.6, -5.78), (-1.9, 1.9), (-1.3, 1.3)), ('lens vault', (-5.12, -4.48), (-1.0, 1.0), (-0.25, 0.46)),
         ('nave, prism racks', (-3.5, -1.2), (-0.62, 0.62), (-0.24, 0.47)), ('heart', (0.2, 1.1), (-0.62, 0.62), (-0.24, 0.47)),
         ('choir', (1.0, 2.4), (-0.62, 0.62), (0.44, 1.0)), ('chart alcoves', (-0.8, 0.95), (-0.62, 0.62), (0.44, 0.8)),
         ('O1 loft', (-3.65, -1.0), (-0.62, 0.62), (0.44, 1.25)), ('craft shop', (-3.7, 2.6), (-1.7, 1.7), (-1.06, -0.3)),
         ('light guides', (-2.95, 2.15), (-0.5, 0.5), (-1.3, -1.05)), ('bow stores', (3.38, 4.0), (-1.0, 1.0), (-0.25, 0.1)),
         ('lance lens train', (4.05, 5.3), (-1.4, 1.4), (-1.4, 1.4)))

# station, half beam, crown and keel of the woven skin, measured on the sculpt
SECTIONS = (
    (-7.05, 1.985, 1.408, -1.430), (-6.50, 2.257, 1.463, -1.582), (-6.00, 2.264, 1.455, -1.616), (-5.50, 1.895, 1.388, -1.532),
    (-5.00, 1.685, 1.310, -1.441), (-4.50, 1.710, 1.286, -1.415), (-4.00, 1.939, 1.302, -1.436), (-3.00, 2.253, 1.327, -1.518),
    (-2.00, 2.555, 1.362, -1.645), (-1.00, 2.804, 1.391, -1.790), (0.00, 2.853, 1.427, -1.873), (1.00, 2.707, 1.454, -1.868),
    (2.00, 2.511, 1.464, -1.745), (3.00, 2.248, 1.438, -1.539), (3.50, 2.054, 1.387, -1.416), (4.00, 1.823, 1.296, -1.288),
    (4.50, 1.588, 1.163, -1.144), (5.00, 1.311, 1.000, -0.982), (5.50, 1.031, 0.831, -0.821), (6.00, 0.794, 0.679, -0.675),
    (6.50, 0.611, 0.549, -0.549), (6.95, 0.486, 0.452, -0.452))


def hk(name):
    from importlib import import_module
    kits = str(ROOT / 'tools/blender/kits')
    if kits not in sys.path:
        sys.path.insert(0, kits)
    return import_module('ithar.' + name)


def section(x):
    """(half beam, crown, keel) of the woven skin at a station"""
    x = min(XB, max(XS, x))
    for a, b in zip(SECTIONS, SECTIONS[1:]):
        if x <= b[0]:
            t = (x - a[0]) / (b[0] - a[0])
            return tuple(p + (q - p) * t for p, q in zip(a[1:], b[1:]))
    return SECTIONS[-1][1:]


def width(x):
    return section(x)[0]


def height(x):
    _, crown, keel = section(x)
    return (crown - keel) / 2


def flow_phase(x):
    """how far the ribs have swept round the hull at a station, in radians"""
    return 0.16 * x + 0.42 * math.sin(x * 0.35)


def base_skin(x, a, inset=0.0):
    """the point of the closed section at angle a (0 port beam, pi/2 crown), and its swell, which is 1: the ribs are modelled"""
    w, crown, keel = section(x)
    rise = crown if math.sin(a) > 0 else -keel
    return (x, max(0.03, w - inset) * math.cos(a), max(0.03, rise - inset) * math.sin(a)), 1.0


def bay_q(x, a):
    """the gallery mouth as an ellipse in (x, height): 0 at its middle, 1 at its rim; and the side (+1 port, -1 starboard)"""
    z = base_skin(x, a)[0][2]
    return mouth_q(x, z), 1 if math.cos(a) >= 0 else -1


def mouth_q(x, z):
    return ((x - BAY['x']) / (BAY['len'] / 2)) ** 2 + ((z - BAY['z']) / (BAY['hgt'] / 2)) ** 2


def skin(x, a, inset=0.0):
    """the closed section with a gallery let into each flank, as far in as the spine wall"""
    (x, y, z), _ = base_skin(x, a, inset)
    d = min(1.0, max(0.0, (1.0 - bay_q(x, a)[0]) / 0.12))
    wall = min(abs(y), SPINE + BAY_CLEAR - 0.205)
    return x, math.copysign(abs(y) + (wall - abs(y)) * d * d * (3 - 2 * d), y), z


def side_land(x, a):
    return base_skin(x, a)[0]


def in_bay(p):
    """a sheet point inside a launch gallery"""
    return mouth_q(p[0], p[2]) < 1.12 and abs(p[1]) > SPINE


LEAD_KEEP_OUT = in_bay                                  # identity_selftest counts no window here


def light(x, a):
    """how much stored light the galleries lend the skin at a point: full in the mouth, none past the rim"""
    return 0.0 if abs(math.cos(a)) < 0.3 else max(0.0, min(1.0, (1.0 - bay_q(x, a)[0]) / 0.35))


def inside_w(x):
    """half the width of the rooms: the spine between the galleries, the whole hull less its wall elsewhere"""
    full = width(x) - BAY_CLEAR
    k = min(1.0, max(0.0, (BAY['len'] / 2 + 0.35 - abs(x - BAY['x'])) / 0.35))
    return full + (min(full, SPINE) - full) * k * k * (3 - 2 * k)


# ------------------------------------------------------------------------------------------------------------ the authored mesh
def payload(path):
    """[object] of one payload: name, points, triangles, paint zones, hard edges, and the opening move of an iris"""
    if np is None:
        raise RuntimeError('building the GA1 sheet needs numpy')
    with np.load(Path(__file__).with_name(path.split('/')[0]) / path.split('/')[1], allow_pickle=False) as d:
        return [dict(name=str(n), **{k: d[k + str(i)] for k in ('v', 'f', 'z', 'e', 'open') if k + str(i) in d.files})
                for i, n in enumerate(d['names'])]


def field(me, name, values, kind='FLOAT'):
    key = {'FLOAT': 'value', 'FLOAT_VECTOR': 'vector', 'FLOAT_COLOR': 'color'}[kind]
    me.attributes.new(name, kind, 'POINT').data.foreach_set(key, np.ascontiguousarray(values, dtype=np.float32).ravel())


def marble(p, seed=2.0):
    """(colour, glow) of the poured glass behind the ribs: amber, violet, green and blue currents folded through each other and
    drawn out along the ship, deep at the ribs and warm in the heart of a pane"""
    noise, st = hk('blown_body').value_noise, hk('stack')
    deep, hot = (np.array([st.TONES[n][k] for n in st.PALETTE], float) for k in (0, 1))
    deep += (np.array([0.020, 0.018, 0.026]) - deep) * 0.35                      # smoked
    share = np.asarray(st.WEIGHTS, float) / sum(st.WEIGHTS)
    mid = np.cumsum(share) - share / 2
    q = p * [0.45, 1.0, 1.0]
    q = q + 0.55 * np.stack([noise(q, 0.55, seed + k * 7.3) - 0.5 for k in range(3)], 1)
    u = np.mod(1.17 * noise(q, 0.6, seed + 31.0) + 0.33 * noise(q, 0.22, seed + 53.0) - 0.25 + 0.03 * p[:, 0], 1.0)
    j = np.searchsorted(mid, u) % len(mid)
    i = (j - 1) % len(mid)
    t = np.mod(u - mid[i], 1.0) / np.mod(mid[j] - mid[i], 1.0)
    t = (t * t * (3 - 2 * t))[:, None]
    heart = 0.35 + 0.65 * noise(p, 0.9, seed + 91.0)
    glow = 0.05 + 0.24 * heart * (0.55 + 0.45 * noise(p, 0.045, seed + 77.0))
    lit = (glow ** 1.5)[:, None]
    tone = lambda k: deep[k] + (hot[k] - deep[k]) * lit
    return (tone(i) * (1 - t) + tone(j) * t) * (0.45 + 0.55 * np.sqrt(heart))[:, None], glow


def paint(me, p, zones, keep_out):
    """the paint stack's fields, one continuous set over the whole ship. gw_lattice 1 asks for the prism grade on the glass (0 in
    the galleries); the still lattice coordinates (.5, 0) lie between its lines, because the ribs and leads are modelled"""
    n = len(p)
    field(me, 'gw_along', (p[:, 0] - XS) / (XB - XS))
    field(me, 'gw_across', np.arctan2(p[:, 2], np.abs(p[:, 1])) / math.pi)
    field(me, 'gw_blown', np.ones(n))
    field(me, 'gw_smooth', np.ones(n))
    if 'gw_mosaic' in zones:
        rgb, glow = marble(p)
        field(me, 'gw_tint', np.column_stack((rgb, np.ones(n))), 'FLOAT_COLOR')
        field(me, 'gw_glow', glow)
        field(me, 'gw_lattice', np.zeros(n) if keep_out else np.ones(n))
        field(me, 'gw_along_cell', np.full(n, 0.5))
        field(me, 'gw_around_cell', np.zeros(n))


def lay(K, ob, xyz=None, grp='hull', role='hull', name=None):
    """one payload object as a sheet object, its triangles exactly as authored"""
    v, f, zone = ob['v'], ob['f'], ob['z']
    xyz = np.asarray(v if xyz is None else xyz, np.float32)
    used, slot = np.unique(zone, return_inverse=True)
    inside = role == 'interior'
    made = K._obj(name or CODE + '_' + ob['name'] if not inside else ob['name'], xyz.tolist(), f.tolist(), ZONES[used[0]], inside=inside,
                  smooth=True, grp=grp, role=role, recalc_normals=False)
    me = made.data
    co, corner = np.empty(xyz.size, np.float32), np.empty(f.size, np.int32)
    if len(me.vertices) == len(v) and len(me.loops) == f.size:
        me.vertices.foreach_get('co', co)
        me.loops.foreach_get('vertex_index', corner)
    if not np.array_equal(co, xyz.ravel()) or not np.array_equal(corner, f.ravel()):
        raise ValueError('GA1: Blender repaired the mesh of ' + ob['name'])
    for k in used[1:]:
        me.materials.append(hk('hull').mat_of(ZONES[k]))
    me.polygons.foreach_set('material_index', slot.reshape(-1).astype(np.int32))
    ends = np.empty(2 * len(me.edges), np.int32)
    me.edges.foreach_get('vertices', ends)
    ends, hard = np.sort(ends.reshape(-1, 2).astype(np.int64), 1), ob['e'].astype(np.int64)
    me.edges.foreach_set('use_edge_sharp', np.isin(ends[:, 0] * len(v) + ends[:, 1], hard[:, 0] * len(v) + hard[:, 1]))
    if inside:
        import interior_kit
        interior_kit.box_uv(made, interior_kit.TILE * LENGTH)
        made['interior_kit'], made['wreck_skin_ratio'] = 3, SKIN / LENGTH
        for m in me.materials:
            m.node_tree.nodes['Principled BSDF'].inputs['Metallic'].default_value = 0.0
        return made
    if used[0] != ZONES.index('gw_light'):
        paint(me, v, {ZONES[k] for k in used}, grp == 'bays')
    if grp in ('E1', 'L1', 'O1'):
        made['machine'], made['part_kind'] = 1, 'engine' if grp == 'E1' else 'gun'
        if grp != 'E1':
            made['turret' if grp == 'O1' else 'gun_fixed'] = 1
    return made


def still(ob):
    """keep every authored triangle: the bake's clean-up passes leave an object with a modifier alone, and the surface is triangles
    already, so this changes nothing else"""
    ob.modifiers.new(name='GA1 authored triangles', type='TRIANGULATE')


def carrier_shell(K):
    """the woven skin, its window leads and the prow spire, one closed surface with its lamps"""
    for ob in payload(HYBRID_FILES[0]):
        made = lay(K, ob)
        if ob['name'] != 'weave':
            still(made)
            continue
        # The skin is closed but for its lamps and has its own pressure wall behind it, so the shell is a rim only: a short wall
        # behind the edge of each lamp, and never a second liner.
        shell = made.modifiers.new(name='shell', type='SOLIDIFY')
        shell.thickness, shell.offset = SKIN, -1.0
        shell.use_rim = shell.use_rim_only = True
        shell.use_even_offset = False
        K.mass('Woven leaf', made, 'silver ribs over dark glass', note='One closed skin; the windows are cut between the ribs.')


def weapon_parts():
    return {ob['name']: ob for ob in payload(HYBRID_FILES[1]) if ob['name'].startswith(('needle', 'iris', 'turret'))}


def lay_head(K, parts, scale=1.0):
    """the O1 head and its lamps, in the frame of its pivot, turning with it"""
    pivot = K.coll.objects['O1_turret']
    for k in ('turret_o1', 'turret_o1_light'):
        ob = lay(K, parts[k], (parts[k]['v'].astype(float) - O1_PIVOT) * scale, 'O1', 'turn')
        ob.parent = pivot


def mount_weapons(K):
    """O1 on its pivot and the lance on the centreline, then the hand over to the weapon fit"""
    import bpy
    hl, parts = hk('hull'), weapon_parts()
    optic = hl.own_part()
    optic.fit = dict(pivot=('p', (0, 0, 0)), reach=0.351, radius=0.446, muzzles=[('p', (0.351, 0, 0))], aim=('d', (1, 0, 0)))
    K.gun('O1', O1_PIVOT, 0, cal=0.1215, blen=0.351, slot='T', weapon='turret', part=optic, inv=['optics'], band=(0, 5, 10, 15, 20, 30),
          note='The Needle beam: a cut prism on a foot set flush in its ring, 360 degrees.')
    K.built[-1].update(detailed=True, subs=['stepped seat', 'flush turning foot', 'cut prism', 'silver claws'])
    K.coll.objects['O1_turret']['gw_skin_contact'] = list(O1_SEAT)
    lay_head(K, parts)
    needle = hl.own_part()
    needle.fit = dict(pivot=('p', (0, 0, 0)), reach=0.06, radius=0.153, muzzles=[('p', (0, 0, 0))], aim=('d', (1, 0, 0)))
    K.gun('L1', (LANCE_X, 0.0, 0.0), 0, cal=0.06, blen=0.57, fixed=True, slot='F', weapon='pulsar', part=needle, inv=['forward_lances'],
          band=(0, 5, 10), note='The bow lance: the prow itself, drawn out to a needle; fixed forward, F arc.')
    K.built[-1].update(detailed=True, subs=['fluted needle', 'silver muzzle ring', 'iris'])
    tip = max(float(parts[k]['v'][:, 0].max()) for k in ('needle', 'needle_light'))
    draw = (UNITS + min(float(np.float32(DRIVE['x'])), DRIVE['x']) - NEEDLE_X) / (tip - NEEDLE_X)
    for k in ('needle', 'needle_light'):
        xyz = parts[k]['v'].astype(float)
        xyz[:, 0] = np.where(xyz[:, 0] > NEEDLE_X, NEEDLE_X + (xyz[:, 0] - NEEDLE_X) * draw, xyz[:, 0])
        lay(K, parts[k], xyz, 'L1', 'mount')
    # weapons.fit clears the sheet's O1 and L1 meshes and looks for this name before it asks for the lance's iris.
    K.coll.objects.link(bpy.data.objects.new('O1_waist', None))
    K.gw_blown = True
    K.gw_mouths = {'L1': (LANCE_X, 0.0, 0.0, 0.0, 0.0, 0.07)}
    make = K._obj

    def lay_weapons(name, *args, **kwargs):
        """stands in for the kit's object maker until weapons.fit asks for the iris well, its last request. The ship is at its
        recipe scale by then: the authored needle, iris and head take the places of the kit's"""
        if name != 'L1_iris_well':
            return make(name, *args, **kwargs)
        K._obj = make
        scale = float(bpy.context.scene['r209_scale'])
        if abs(scale * UNITS - 1.0) > 1e-6:
            raise ValueError('GA1: the contract scaled the hull by %r, the sculpt is drawn for 1/%r' % (scale, UNITS))
        for old in ('L1_iris_blades', 'O1_waist'):
            bpy.data.objects.remove(K.coll.objects[old], do_unlink=True)
        lay_head(K, parts, scale)
        host = lay(K, parts['needle'], parts['needle']['v'] * scale, 'L1', 'mount')
        lit = lay(K, parts['needle_light'], parts['needle_light']['v'] * scale, 'L1', 'mount')
        iris = parts['iris_L1']
        blades = lay(K, iris, iris['v'] * scale, 'L1', 'turn', 'L1_iris_blades')      # 'turn' keeps the bake's clean-up off a morph
        field(blades.data, 'gw_iris_open', iris['open'] * scale, 'FLOAT_VECTOR')
        blades['gw_iris'], blades['gw_iris_exit'] = 'L1', [8.8222 * scale, 0.0, 0.0]
        blades['contact_hosts'] = host.name
        still(host)
        still(lit)
        return host

    K._obj = lay_weapons


def build(K):
    hl = hk('hull')
    hl.material_setup(CODE, LENGTH)
    K.interior_kit_off = True                           # the rooms are modelled, with their trim UVs laid in lay()
    carrier_shell(K)
    K.mark('flowing_hull', 'hull', ['bevel', 'step', 'overhang'])
    for ob in payload(HYBRID_FILES[1]):
        kind = ob['name'].replace('_light', '')
        if kind in ('stern', 'steer', 'gallery', 'starlings'):
            still(lay(K, ob, grp={'stern': 'E1', 'steer': 'jets'}.get(kind, 'bays'), role='mount'))
    for path in HYBRID_FILES[2:]:
        for ob in payload(path):
            lay(K, ob, role='interior')
    mount_weapons(K)

    at = (DRIVE['x'], 0.0, 0.0)
    K.features.append(dict(id='E1', kind='engine', what='concentric stern drive optic', count=1, pos=at, exit=at, shape='optic',
                           aspect=0.977273, aim=(180, 0), src='picture', note='Drive lens only; no flame or exhaust mesh.',
                           inv=['stern_drive'], **{k: DRIVE[k] for k in ('radius', 'width', 'height', 'recess', 'inner_r')}))
    K.fitdata.append(dict(id='E1', kind='engine', cones=[dict(apex=at, dir=(-1, 0, 0), r0=DRIVE['radius'], half=10, length=LENGTH * 0.2)]))
    K.built.append(dict(id='E1', kind='engine', inv=['stern_drive'], shaped=True, detailed=True,
                        subs=['return lip', 'twenty stator vanes', 'drive ring', 'polished lens', 'stored light']))
    for i, side in enumerate((1, -1)):
        fid, mouth = 'H%d' % (i + 1), (-0.6, side * 1.62732184, 0.0)
        K.features.append(dict(id=fid, kind='bay', what='vaulted launch gallery in the %s flank' % ('port' if side > 0 else 'starboard'),
                               count=1, pos=mouth, src='picture', note='data.js hangar: squadrons launch outward', inv=['hangar_lenses']))
        K.built.append(dict(id=fid, kind='bay', inv=['hangar_lenses'], shaped=True, detailed=True,
                            subs=['silver arch', 'vault ribs', 'catapult keel', 'lit rail', 'parked Starlings']))
        K.point('bay', 'hp_bay_%d' % i, mouth, side='port' if side > 0 else 'stbd', dir=(0.5, side * 0.87, 0))
    for i, (p, d) in enumerate(JETS):
        for j, side in enumerate((1, -1)):
            mouth = (p[0], side * p[1], p[2])
            K.point('rcs', 'hp_rcs_%d' % (2 * i + j), mouth, side='port' if side > 0 else 'stbd', mouths=[mouth],
                    mouth_dir=(d[0], side * d[1], d[2]), radius=0.1)
    K.point('core', 'hp_core', (0.6, 0.0, 0.0))
    for i, (x, y, z, sec) in enumerate(BREACHES):
        K.point('breach', 'hp_breach_%d' % i, (x, y, z), side='port' if y > 0 else 'stbd', section=sec)
    for i, p in enumerate(BOARDS):
        K.point('board', 'hp_board_%d' % i, p, side='port' if p[1] > 0 else 'stbd')

    for i, (x, note) in enumerate(zip(BREAKS, ('forward of the stern drive, which stays whole', 'aft of the galleries and the O1 seat',
                                               'forward of the galleries; the lance stays whole'))):
        hl.ragged_break(K, 'B%d' % (i + 1), x, 7.1, 'ragged shatter path ' + note)
    for name, z, x0, x1 in FLOORS:
        K.inside.append(dict(kind='deck', name=name + ' floor', z=z, x=(x0, x1), note='glass floor, torn at every break'))
    for name, x, y, z in ROOMS:
        K.inside.append(dict(kind='space', name=name, x=x, y=y, z=z, mat='layered glass and light', note='modelled'))
    K.armour('annealed outer glass', SKIN, 'layered blown glass, no armour plates')
    K.colour('silver ribs over a dark jewel prism', XB, XS, 'one run of ribs from stern to bow')
    K.colour('seafoam stored light', BAY['x'] + BAY['len'] / 2, BAY['x'] - BAY['len'] / 2, 'the rails of each launch gallery')
    K.colour('soft white bloom', -7.8, -8.5, 'the stern drive optic, no flame')
    K.change('Two vaulted galleries open the flanks instead of shallow lens wells', 'I16-HYBRID: the launch lanes read at battle range.')
    K.change('The prow draws out to a needle that is the lance', 'I16-HYBRID: one long taper, no separate bow block.')
    K.change('Almond bezels with three cut crystals at every steering jet', 'Locked 3A: the same jet as the Ark I8_37.')


if __name__ == '__main__':
    hk('hull').main(sys.modules[__name__])
