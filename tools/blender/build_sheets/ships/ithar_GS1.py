"""GS1 Sliver, I14-HYBRID. Ryan's 2C silhouette and 3A steering optics.

Eight silver arches gather at twelve triple clasps over inset diamond panes.
A single shard mount has three hollow-ground needles. All exit coordinates
are in the original sheet frame (+X bow, +Y port, +Z crown). The split
galleries and ten fitted rooms keep the original seven-point shatter line.
The solid glass already includes its inner surface. The adjacent frame
shell is closed, so its rim-only modifier cannot add a second liner.
"""

import math
from pathlib import Path
import sys

try:
    import numpy as np
except ModuleNotFoundError:
    np = None  # Plain Python reads the weapon list without loading geometry.


sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[4]
CODE = 'ithar_GS1'
SHORT = 'GS1 Sliver'
NAME = 'Glasswright sliver GS1'
PICK = 'R2a'
FACTION = 'The Glasswrights (ithar)'
CLASS = 'Frigate'
LENGTH = 6.5
GAME_SHIP = 'i_wisp'
GAME = 'data.js i_wisp (Frigate); CLS_LEN Frigate = 6.5, SHIP_K 1.6 = 10.4 on the board'
BEAUTY = 'contrib/muse/design/glasswright_family_2026_11/img/frigate_sliver_r2a.webp'
SHEET = dict(version=2, round='I14-HYBRID 2C', date='2026-12-30', stage='hybrid sculpt')
CAMERA = dict(az=300.0, el=40.0, roll=12.0, scale=31.0)
CLOSE = dict(daz=10, del_=8, scale=0.55, target=(0.05, 0, 0.02))
COMPARE_NOTE = ['Paired silver ribbons over diamond glass, with three clasps at each meeting.',
                'A long split prow carries three veined shard emitters.']
SIDE_NOTE = 'Four almond steering optics, one fluted stern drive and a tapered bow.'
INSIDE_NOTE = 'Ten annealed rooms, two decks and three light guides divide at the aft fracture.'
SKIN = 0.02
HYBRID_FILES = (
    'i14_hybrid/glass.npz',
    'i14_hybrid/ribbons.npz',
    'i14_hybrid/fittings.npz',
    'i14_hybrid/rooms.npz',
)
ZONES = ('gw_pearl', 'gw_silver', 'gw_mosaic', 'gw_light', 'gw_smoke', 'gw_lance', 'gw_in_frame', 'gw_in_amber',
 'gw_in_socket', 'gw_in_violet', 'gw_in_green', 'gw_in_light')
JETS = (((-1.8999999762, 0.325373441, 0.0), (-0.18087825179100037, 0.8459076881408691, 0.5017204880714417)),
 ((-1.8999999762, -0.325373441, 0.0), (-0.18087825179100037, -0.8459076881408691, -0.5017204880714417)),
 ((1.5, 0.351881355, 0.0), (0.19279997050762177, 0.8591507077217102, -0.47401291131973267)),
 ((1.5, -0.351881355, 0.0), (0.19279997050762177, -0.8591507077217102, 0.47401291131973267)))
BREACH = (0.35, 0.5724878214, 0.4726971102)
BOARDS = ((-2.2, 0.2660982703, 0.0), (1.2, -0.4204450727, 0.0))
DRIVE = {'radius': 0.2322, 'width': 0.4644, 'height': 0.4752, 'recess': 0.0837, 'inner_r': 0.1215}
ROOMS = (('gw_crew_01', 'crew', (-1.996, -1.714), (-0.232916891, 0.139750135), (0.161742309, 0.238138531)),
 ('gw_engroom_01', 'engroom', (-1.996, -1.714), (-0.139750135, 0.232916891), (-0.238138531, -0.176241027)),
 ('gw_crew_02', 'crew', (-1.506, -1.236), (-0.333607873, 0.111202624), (0.173279207, 0.284239043)),
 ('gw_engroom_02', 'engroom', (-1.506, -1.236), (-0.111202624, 0.333607873), (-0.284239043, -0.189700742)),
 ('gw_machineryp_10', 'machinery', (-0.664, 0.225), (0.180625852, 0.513099405), (-0.048175927, 0.030615081)),
 ('gw_machinerys_10', 'machinery', (-0.664, 0.225), (-0.513099405, -0.180625852), (-0.048175927, 0.030615081)),
 ('gw_crew_10', 'crew', (-0.664, 0.225), (-0.543683816, -0.341382861), (0.182135057, 0.240635057)),
 ('gw_crew_11', 'crew', (0.277, 1.166), (0.151462753, 0.389475651), (0.17965876, 0.262001616)),
 ('gw_magazine_11', 'magazine', (0.277, 1.166), (-0.389475651, -0.151462753), (-0.264624335, -0.197143554)),
 ('gw_crew_12', 'crew', (1.374, 1.796), (-0.128668243, 0.214447071), (0.159543404, 0.219254646)))

# Original section helpers for the fitted room envelope and the sheet tools.
XS, XB = -2.95, 2.85          # the fused stern and bow of the twisted body
W = 0.70                      # half beam at the widest
CLEFT = (-1.25, 1.15)         # the short cleft amidships


def hk(name):
    from importlib import import_module
    kits = str(ROOT / 'tools/blender/kits')
    if kits not in sys.path:
        sys.path.insert(0, kits)
    return import_module('ithar.' + name)


def t_of(x):
    return min(1.0, max(0.0, (x - XS) / (XB - XS)))


def env(x):
    t = t_of(x)
    # fused at both ends; the stern stays round enough to carry its drive optic, the bow draws to a point for the shards
    return max(0.0, math.sin(math.pi * t)) ** 0.55 * (1.0 - 0.18 * t) + 0.10 * math.exp(-((x - XS - 0.25) / 0.35) ** 2)


def theta(x):
    """the direction of the two lobes: horizontal amidships, turned about 50 degrees each way toward bow and stern"""
    return 1.35 * math.sin(math.pi * (t_of(x) - 0.5))


def cleft(x):
    a, b = CLEFT
    if x <= a or x >= b:
        return 0.0
    return math.sin(math.pi * (x - a) / (b - a)) ** 1.5


def skin(x, a, inset=0.0):
    """two round lobes along theta(x), pressed together (a shallow groove top and bottom) except in the cleft, where they part
    over a small core of stored light. A soft union (p = 8) keeps the groove smooth, never a crease."""
    e = env(x)
    rho = 0.43 * W / 0.70 * e
    d = (0.25 + 0.30 * cleft(x)) * W / 0.70 * e
    core = (0.30 - 0.10 * cleft(x)) * W / 0.70 * e
    u = a - theta(x)
    rr = []
    for c in (math.cos(u), -math.cos(u)):
        s2 = 1 - c * c
        disc = rho * rho - d * d * s2
        rr.append(max(0.0, d * c + math.sqrt(disc)) if disc > 0 else 0.0)
    r = (rr[0] ** 8 + rr[1] ** 8 + core ** 8) ** 0.125
    r = max(0.012, r - inset)
    return (x, r * math.cos(a), r * math.sin(a))


# the insides' envelope (decks, frames, light cores, rooms): Ryan Nov 24, "make sure the frigate has something to show
# inside material and not just empty". The old 0.62 x 0.30 of the beam was a slim spine in a hollow twice its size; it now
# fills the twin lobes' hollow, inside their inner glass (the rooms reach 1.12 of it, the frame rings 0.8)
def half_w(x):
    return IN_W * W * env(x)


def half_h(x):
    return IN_H * W * env(x)


IN_W, IN_H = 0.80, 0.56


S = (LENGTH / 26.0) ** 0.7     # ribbon and line scale against CD5
# R431 round 3 (Ryan Nov 23 2026: every Glasswright reads as I8_37, the white "more detailed and wrapping"): the two
# twisting lobes stay in the body; the shell over them is the kit's I8_37 one, the Ark's spiralling ribbons with crossing
# leaves, and the glass shows only in their leaf seams. The old crest stripes (RIBS, gap_of) are gone.
def field():
    hl = hk('hull')
    return hl.i8_field(XB - XS, start=0.2, gather=hl.bow_gather(2.2, 2.85, (0.0, math.pi), 0.9))


def light(x, a):
    """seafoam stored light in the grooves, strongest and widest in the cleft"""
    u = a - theta(x)
    s_ = abs(math.sin(u))
    groove = max(0.0, s_ - 0.93) / 0.07
    wide = max(0.0, s_ - 0.55) / 0.30
    return max(0.7 * groove, min(1.0, wide) * cleft(x) ** 0.6)


def payload(path):
    """[object] of one payload: name, points, triangles, paint zones, hard edges, and the opening move of an iris"""
    if np is None:
        raise RuntimeError('building the GS1 sheet needs numpy')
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
    the galleries); the corner field wraps once round each section"""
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
        field(me, 'gw_along_cell', (p[:, 0] - XS) * 24 / (XB - XS))
        # Interpolate across the wrap on the short arc of each triangle.
        loops = np.empty(len(me.loops), dtype=np.int32)
        me.loops.foreach_get('vertex_index', loops)
        angle = np.arctan2(p[:, 2], p[:, 1])[loops].reshape(-1, 3)
        phase = np.unwrap(angle.astype(float), axis=1) * (8 / math.pi)
        attr = me.attributes.new('gw_around_cell', 'FLOAT', 'CORNER')
        attr.data.foreach_set('value', phase.ravel().astype(np.float32))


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
        raise ValueError('GS1: Blender repaired the mesh of ' + ob['name'])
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
    if grp in ('E1', 'S1'):
        made['machine'], made['part_kind'] = 1, 'engine' if grp == 'E1' else 'gun'
        if grp != 'E1':
            made['gun_fixed'] = 1
    return made


def still(ob):
    """keep every authored triangle: the bake's clean-up passes leave an object with a modifier alone, and the surface is triangles
    already, so this changes nothing else"""
    ob.modifiers.new(name='GS1 authored triangles', type='TRIANGULATE')



def build(K):
    hl = hk('hull')
    hl.material_setup(CODE, LENGTH)
    K.interior_kit_off = True
    for i, path in enumerate(HYBRID_FILES):
        for ob in payload(path):
            key = ob['name']
            grp = 'E1' if key.startswith('drive') else 'S1' if key.startswith('S1') else 'hull'
            role = ('hull', 'hull', 'mount', 'interior')[i]
            made = lay(K, ob, grp=grp, role=role)
            if key == 'frame_feet':
                shell = made.modifiers.new(name='shell', type='SOLIDIFY')
                shell.thickness, shell.offset = SKIN, -1.0
                shell.use_rim = shell.use_rim_only = True
                shell.use_even_offset = False
            elif i != 3:
                still(made)
            if key == 'mosaic_core':
                made['closed_packet_skin'] = True
                K.mass('Diamond glass', made, 'smoked inner glass and bright cut panes', note='The closed inner wall encloses the gallery.')
            if key.endswith('_light'):
                made['emissive_zone'] = 'gw_light'
    K.mark('flowing_hull', 'hull', ['bevel', 'step', 'overhang'])

    optic = hl.own_part()
    tips = [(0.75, 0.075 * math.cos(math.pi / 2 + i * math.tau / 3),
             0.075 * math.sin(math.pi / 2 + i * math.tau / 3)) for i in range(3)]
    optic.fit = dict(pivot=('p', (0.75, 0, 0)), reach=0.06, radius=0.16,
                     muzzles=[('p', tip) for tip in tips], aim=('d', (1, 0, 0)))
    K.gun('S1', (2.50, 0, 0), 0, cal=0.05, blen=0.75, fixed=True, slot='F', weapon='shard',
          part=optic, inv=['bow_shards'], band=(0, 5, 10), note='Three fixed shard tips, firing forward.')
    K.built[-1].update(detailed=True, subs=['hollow grinds', 'silver petals', 'light wells'])
    at = (-3.0054, 0, 0)
    K.features.append(dict(id='E1', kind='engine', what='fluted stern optic', count=1, pos=at, exit=at,
                           shape='optic', aspect=0.977273, aim=(180, 0), src='picture', note='One concentric lens.',
                           inv=['stern_drive'], **DRIVE))
    K.fitdata.append(dict(id='E1', kind='engine', cones=[dict(apex=at, dir=(-1, 0, 0), r0=DRIVE['radius'],
                                                               half=10, length=LENGTH * 0.2)]))
    K.built.append(dict(id='E1', kind='engine', inv=['stern_drive'], shaped=True, detailed=True,
                        subs=['flutes', 'rose cut', 'lens rings']))
    K.point('core', 'hp_core', (-0.3, 0, 0))
    K.point('breach', 'hp_breach_0', BREACH, side='port', section='mid')
    for i, (p, direction) in enumerate(JETS):
        K.point('rcs', 'hp_rcs_%d' % i, p, side='port' if i % 2 == 0 else 'stbd',
                mouths=[p], mouth_dir=direction, radius=0.048)
    for i, p in enumerate(BOARDS):
        K.point('board', 'hp_board_%d' % i, p, side='port' if i == 0 else 'stbd')
    for z in (-0.35, 0.30):
        K.inside.append(dict(kind='deck', name='annealed deck %g' % z, x=(-2.5, 2.3), z=z, note='Split at B1.'))
    for x in (-2.1, -1.61, 1.27, 1.90):
        K.inside.append(dict(kind='bulkhead', name='frame %g' % x, x=x, note='Open frame.'))
    for name, role, x, y, z in ROOMS:
        K.inside.append(dict(kind='space', name=name, x=x, y=y, z=z, mat='layered glass and light', note=role))
    K.armour('annealed outer glass', SKIN, 'Closed wall behind the prismatic panes.')
    hl.ragged_break(K, 'B1', -0.95, 1.6, 'Aft shatter path through the two split decks.')
    K.colour('silver ribbons', XB, XS, 'four pairs of arches with triple clasps')
    K.colour('stained glass', XB, XS, 'the diamond field behind the silver')
    K.change('Double ribs gather at twelve triple clasps', '2C combines the wide arcs and the finer woven field.')
    K.change('Twelve crystals in four almond bezels', '3A keeps the Ark steering optics on the original jet axes.')
    K.change('Six veins on each hollow-ground tip', 'Each needle ends at its original shot origin.')


if __name__ == '__main__':
    hk('hull').main(sys.modules[__name__])
