"""GL1 Lancet. I11-HYBRID 1C, a cut-glass vault with four inclined optical jets.
The packet contains the original sheet coordinate system, +X forward, +Y port,
+Z crown. The quill and launcher seats match the vault at their circular returns.
"""
import math
from pathlib import Path
import sys
import json
import hashlib

try:
    import numpy as np
except ModuleNotFoundError:
    np = None


sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[4]
CODE = 'ithar_GL1'
SHORT = 'GL1 Lancet'
NAME = 'Glasswright lancet GL1'
PICK = 'Step 1'
FACTION = 'The Glasswrights (ithar)'
CLASS = 'Destroyer'
LENGTH = 9.5
GAME_SHIP = 'i_blade'
GAME = 'data.js i_blade (Destroyer); CLS_LEN Destroyer = 9.5, SHIP_K 1.6 = 15.2 on the board'
BEAUTY = 'contrib/muse/design/glasswright_family_2026_11/img/destroyer_lancet_s1.webp'
SHEET = dict(version=2, round='I11-HYBRID 1C R4', date='2026-12-30', stage='production sculpt')
SKIN = .025
HYBRID_FILES = ('i11_hybrid/crystal.npz', 'i11_hybrid/ribbons.npz',
                'i11_hybrid/silver.npz', 'i11_hybrid/vault.npz', 'i11_hybrid/ports.npz',
                'i11_hybrid/hardware.npz', 'i11_hybrid/rooms.npz')
HYBRID_CONTRACT = 'i11_hybrid/i11_contract.json'
ZONES = ('gw_pearl', 'gw_silver', 'gw_mosaic', 'gw_light', 'gw_smoke', 'gw_in_frame', 'gw_in_amber', 'gw_in_socket',
 'gw_in_violet', 'gw_in_green', 'gw_in_light')
CAMERA = dict(az=62.0, el=30.0, roll=-14.0, scale=30.0)
CLOSE = dict(daz=-10, del_=8, scale=0.50, target=(0.05, 0, 0.0))
COMPARE_NOTE = ['One slender leaf: pearl ribbons sweep stern to bow over glowing panels; shards in the bow optic.',
                'Opaque (R337). The star torpedo rides the keel in a grown pearl cradle, carried, not docked.']
SIDE_NOTE = 'One long axis, about 4.5 to 1; the torpedo hangs on the keel under the forward body.'
INSIDE_NOTE = 'Two shaped glass decks, open annealed frames and three braided light cores, cut at both break lines.'

XS, XB = -4.45, 3.70
W = 1.02
S = (LENGTH / 26.0) ** 0.7
TORP = dict(x=0.35, len=2.7, r=0.31)


def hk(name):
    from importlib import import_module
    kits = str(ROOT / 'tools/blender/kits')
    if kits not in sys.path:
        sys.path.insert(0, kits)
    return import_module('ithar.' + name)


def width(x):
    t = min(1.0, max(0.0, (x - XS) / (XB - XS)))
    leaf = max(0.0, math.sin(math.pi * t ** 1.30)) ** 0.85
    neck = 1.0 - 0.38 * math.exp(-((t - 0.12) / 0.07) ** 2)         # a waist before the stern bulb
    bulb = 0.42 * math.exp(-((x - XS - 0.40) / 0.42) ** 2)           # the stern bulb that carries the drive optic
    return 0.03 + W * leaf * neck + bulb


def height(x):
    return 0.74 * width(x)


def flow_phase(x):
    return 0.30 * x + 0.40 * math.sin(x * 0.6)


def skin(x, a, inset=0.0):
    """an oval leaf with broad poured ridges flowing along it (CD5 language), slightly flatter on the belly"""
    w = max(0.02, width(x) - inset)
    h = max(0.02, height(x) - inset)
    folded = math.atan2(math.sin(a), abs(math.cos(a)))
    ridge = 4 * (folded - flow_phase(x))
    flow = 1.0 + 0.10 * math.cos(ridge) + 0.025 * math.cos(2 * ridge)
    belly = 0.88 if math.sin(a) < 0 else 1.0
    return (x, w * math.cos(a) * flow, h * math.sin(a) * flow * belly)


W8 = 1.12   # R431 round 3: i8_shell ribbon width, set when the kit had a 0.42 bare-glass gate (removed by R555)


def field():
    hl = hk('hull')
    # R431 round 3 (Ryan Nov 23, the white "more detailed and wrapping" like I8_37): the Ark's spiralling field from the kit
    return hl.i8_field(XB - XS, start=0.2, gather=hl.bow_gather(1.6, 4.0, (0.25, math.pi - 0.25, -math.pi / 2), 0.85))




def payload(path):
    """[object] of one payload: name, points, triangles, paint zones, hard edges, and optional offsets"""
    if np is None:
        raise RuntimeError('building the GL1 sheet needs numpy')
    with np.load(Path(__file__).with_name(path.split('/')[0]) / path.split('/')[1], allow_pickle=False) as d:
        return [dict(name=str(n), **{k: d[k + str(i)] for k in ('v', 'f', 'z', 'e') if k + str(i) in d.files})
                for i, n in enumerate(d['names'])]


def attribute(me, name, values, kind='FLOAT'):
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
    attribute(me, 'gw_along', (p[:, 0] - XS) / (XB - XS))
    attribute(me, 'gw_across', np.arctan2(p[:, 2], np.abs(p[:, 1])) / math.pi)
    attribute(me, 'gw_blown', np.ones(n))
    attribute(me, 'gw_smooth', np.ones(n))
    if 'gw_mosaic' in zones:
        rgb, glow = marble(p)
        attribute(me, 'gw_tint', np.column_stack((rgb, np.ones(n))), 'FLOAT_COLOR')
        attribute(me, 'gw_glow', glow)
        attribute(me, 'gw_lattice', np.zeros(n) if keep_out else np.ones(n))
        attribute(me, 'gw_along_cell', (p[:, 0] - XS) * 24 / (XB - XS))
        # Interpolate across the wrap on the short arc of each triangle.
        loops = np.empty(len(me.loops), dtype=np.int32)
        me.loops.foreach_get('vertex_index', loops)
        angle = np.arctan2(p[:, 2], p[:, 1])[loops].reshape(-1, 3)
        phase = np.unwrap(angle.astype(float), axis=1) * (8 / math.pi)
        attr = me.attributes.new('gw_around_cell', 'FLOAT', 'CORNER')
        attr.data.foreach_set('value', phase.ravel().astype(np.float32))


def lay(K, ob, xyz=None, grp='hull', role='hull', name=None, room_names=()):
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
        raise ValueError('GL1: Blender repaired the mesh of ' + ob['name'])
    for k in used[1:]:
        me.materials.append(hk('hull').mat_of(ZONES[k]))
    me.polygons.foreach_set('material_index', slot.reshape(-1).astype(np.int32))
    ends = np.empty(2 * len(me.edges), np.int32)
    me.edges.foreach_get('vertices', ends)
    ends, hard = np.sort(ends.reshape(-1, 2).astype(np.int64), 1), ob['e'].astype(np.int64)
    me.edges.foreach_set('use_edge_sharp', np.isin(ends[:, 0] * len(v) + ends[:, 1], hard[:, 0] * len(v) + hard[:, 1]))

    import kit
    if inside:
        import interior_kit
        made['interior_kit'], made['wreck_skin_ratio'] = 3, SKIN / LENGTH
        label = ob['name']
        if label.startswith(('in_lamp_', 'in_bay_', 'in_gallery_')):
            made['dress_of'] = 'in_' + room_names[int(label[-2:])]
            made['bay_member'] = {'bay': 'frame', 'lamp': 'lamp', 'gallery': 'hardware'}[label.split('_')[1]]
        if label.startswith('in_lamp_'):
            # Six quads, with the four UV corners of a service light on every face.
            uv = me.uv_layers.new(name='UVMap')
            uv.data.foreach_set('uv', np.tile(np.array([0, 0, 1, 0, 1, 1, 0, 1], 'f4'), len(f)))
        else:
            interior_kit.box_uv(made, interior_kit.TILE * LENGTH)
        return made
    if used[0] != ZONES.index('gw_light'):
        paint(me, v, {ZONES[k] for k in used}, False)
    else:
        made['emissive_zone'] = 'gw_light'
    kind = {'E1': 'engine', 'S1': 'gun', 'T1': 'gun'}.get(grp, 'hull')
    made['part_kind'] = kind
    made['machine'] = int(kind in kit.HP.MACHINES)
    if kind == 'gun':
        made['gun_fixed'] = 1
    return made


def build(K):
    import interior_kit
    hl = hk('hull')
    hl.material_setup(CODE, LENGTH)
    K.interior_kit_off = True
    root = Path(__file__).parent
    ledger = json.loads((root / HYBRID_CONTRACT).read_bytes())
    room_names = [r[0] for r in ledger['rooms']]
    for path in HYBRID_FILES:
        digest = hashlib.sha256((root / path).read_bytes()).hexdigest()
        if ledger['packet_sha256'][Path(path).stem] != digest:
            raise RuntimeError('Unexpected I11 packet ' + path)
        for ob in payload(path):
            key = ob['name']
            grp = key[:2] if key[:2] in ('S1', 'T1', 'E1') else 'hull'
            role = 'interior' if key.startswith('in_') else ('hull' if grp == 'hull' else 'mount')
            made = lay(K, ob, grp=grp, role=role, room_names=room_names)
            if key == 'coaming':
                mod = made.modifiers.new(name='shell', type='SOLIDIFY')
                mod.thickness, mod.offset = SKIN, -1.0
                mod.use_rim = mod.use_rim_only = True
                mod.use_even_offset = False
            elif role != 'interior':
                made.modifiers.new(name='GL1 authored triangles', type='TRIANGULATE')
            if key == 'mosaic_core':
                made['closed_packet_skin'] = True
                K.mass('Annealed glass return', made, 'inner glass', note='The folded inner wall encloses every gallery.')
    K.mark('flowing_hull', 'hull', ['bevel', 'step', 'overhang'])
    interior_kit.bay_finish(K, 'ithar', interior_kit.BAY_PROFILES['ithar'])
    shard = hl.own_part()
    tips = [(1.35, .09 * math.cos(math.pi / 2 + k * math.tau / 3),
             .09 * math.sin(math.pi / 2 + k * math.tau / 3)) for k in range(3)]
    shard.fit = dict(pivot=('p', (1.35, 0, 0)), reach=.06, radius=.21,
                     muzzles=[('p', p) for p in tips], aim=('d', (1, 0, 0)))
    K.gun('S1', (XB - .35, 0, 0), 0, cal=.05, blen=1.35, fixed=True, slot='F', weapon='shard',
          part=shard, inv=['bow_shards'], band=(0, 5, 10), note='Three silver quills at the original tips.')
    K.built[-1].update(detailed=True, subs=['veined crystal quills', 'chamfered sockets', 'recessed crystals'])
    pod = hl.own_part()
    nose = (.61 * TORP['len'], 0, 0)
    pod.fit = dict(pivot=('p', nose), reach=.05, radius=TORP['r'] * 1.2,
                   muzzles=[('p', nose)], aim=('d', (1, 0, 0)))
    zt = -height(TORP['x']) * .88 - TORP['r'] * 1.12
    K.gun('T1', (TORP['x'], 0, zt), 0, cal=.08, blen=TORP['len'], fixed=True, slot='F', weapon='startorp',
          part=pod, inv=['star_torpedo'], band=(0, 5), note='Five sided star well between two arches.')
    K.built[-1].update(detailed=True, subs=['star chamber', 'four arms', 'two segmented bands'])
    e = json.loads(ledger['scene']['r209_hp'])['engines'][0]
    scale = ledger['scene']['r209_scale']
    drive = {k: e[k] / scale for k in ('radius', 'width', 'height', 'recess', 'inner_r')}
    at = tuple(v / scale for v in e['pos'])
    K.features.append(dict(id='E1', kind='engine', what='recessed stern optic', count=1, pos=at, exit=at,
                           shape='optic', aspect=e['aspect'], aim=(180, 0), src='picture', note='One recessed bloom.',
                           inv=['stern_drive'], **drive))
    K.fitdata.append(dict(id='E1', kind='engine', cones=[dict(apex=at, dir=(-1, 0, 0), r0=drive['radius'],
                                                               half=10, length=LENGTH * .2)]))
    K.built.append(dict(id='E1', kind='engine', inv=['stern_drive'], shaped=True, detailed=True,
                        subs=['six stators', 'rose cut', 'turned shroud']))
    for key, kind, bounds in ledger['rooms']:
        a, b, c, d, e0, f = bounds
        K.inside.append(dict(kind='space', name=key, mat=kind, x=(a, b), y=(c, d), z=(e0, f), note='Open optical bay.'))
    for z in (-.35, .25):
        K.inside.append(dict(kind='deck', name='annealed deck %g' % z, x=(-3.85, 3), z=z, note='Formed glass deck.'))
    for x in np.linspace(-3.77, 3.02, 21):
        K.inside.append(dict(kind='bulkhead', name='vault %g' % x, x=float(x), note='Annealed open ring.'))
    K.armour('annealed outer glass', SKIN, 'Full folded liner.')
    breaks = (-2.05, 2.30)
    breach_x = (2.95, -3.05)
    hl.ragged_break(K, 'B1', breaks[0], 2.6, 'ragged shatter path aft of the waist; the stern optic stays whole')
    hl.ragged_break(K, 'B2', breaks[1], 2.6, 'ragged shatter path forward of the torpedo cradle; the shard optic stays whole on the bow piece')
    K.point('core', 'hp_core', (-0.4, 0, 0.0))
    K.point('breach', 'hp_breach_0', skin(breach_x[0], 0.30), side='port', section='prow')
    K.point('breach', 'hp_breach_1', skin(breach_x[1], math.pi - 0.30), side='stbd', section='eng')

    for i, r in enumerate(q for q in json.loads(ledger['scene']['r209_points']) if q['kind'] == 'rcs'):
        p = tuple(v / scale for v in r['pos'])
        K.point('rcs', r['name'], p, side='port' if i % 2 == 0 else 'stbd',
                mouths=[p], mouth_dir=tuple(r['mouth_dir']), radius=.065)
    for i, (x, a, side) in enumerate(((-2.9, 0.0, 'port'), (2.2, math.pi, 'stbd'))):
        K.point('board', 'hp_board_%d' % i, skin(x - 0.5, a), side=side)

    K.colour('opaque pearl ribbons, silver edges', XB, XS, 'Double stepped arches follow both hands of the weave.')
    K.colour('amber, violet, green mosaic panels', XB, XS, 'Continuous poured colour under diamond tables.')
    K.change('Recessed almond mouths', 'All four original vectors start at a three-crystal optical tray.')
    K.change('Slanted quills and an open cradle', '1C preserves all four F slot exits.')


if __name__ == '__main__':
    hk('hull').main(sys.modules[__name__])
