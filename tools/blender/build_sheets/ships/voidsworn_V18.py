"""Hearth V18_51, V18-HYBRID: the frozen carrier sculpt on the production kit and contract.

The bow courses, hangar gates and drive bells were sculpted together, so the outside finish and the open rooms are already in
the payload. This sheet places those meshes, gives each its paint zone, and writes the records the recipe reads."""

from pathlib import Path
import hashlib
import math

try:
    import numpy as np
except ImportError:      # the plain Python weapon check imports every sheet without numpy
    np = None

CODE = 'voidsworn_V18'
NAME = 'Hearth-class carrier (Sunward Crusade)'
KIT = 'voidsworn'
FACTION = 'Sunward Crusade (voidsworn)'
CLASS = 'Carrier'
LENGTH = 16.5
SHELL = 0.16
BEAUTY = 'docs/ship_pipeline/build_sheets/voidsworn_V18/concept_beauty.png'
GAME = 'data.js reliquary (Godot tables.json, Carrier)'
SHEET = dict(version=1, round='V18-HYBRID', before='Hearth', during='Opus sculpt with the Astra gates, bow armour and drive bells')

# station percent from the bow, half beam, deck, belly
STATIONS = (
    (0, 0.50, 0.24, -0.20), (8, 1.31, 0.58, -0.43),
    (18, 2.17, 0.75, -0.67), (26, 2.75, 0.92, -0.84),
    (35, 3.03, 1.03, -1.04), (37.6, 3.08, 1.04, -1.06),
    (50, 3.14, 1.08, -1.09), (62.4, 3.22, 1.09, -1.12),
    (65, 3.22, 1.09, -1.13), (72, 2.87, 1.04, -1.06),
    (86, 2.25, 0.95, -0.96), (94, 1.83, 0.82, -0.81),
)

DATA = Path(__file__).resolve().parent
# Literal relative paths let stale_bakes trace every payload shard as 'model'.
HYBRID_FILES = (
    'v18_hybrid/hull.npz',
    'v18_hybrid/interior.npz',
    'v18_hybrid/mounts.npz',
    'v18_hybrid/weapons_drives.npz',
)
HYBRID_SHA256 = (
    '489a0e54acd28abbbd11be0f7ac31a37130ef843fb057ff41c299d9cd6620d90',
    '48f866205c0a309c86a8680920061d5fe0269c13bafe4b5f983c4d7c3171b132',
    '0fd465f2bf26e8c87fbac4405cac949c3c3419887bf8f5aaf061f8a86ecacb40',
    '0ad40dca73eca07da858bd03ae2dd774dc38aba9c092fa6db9d10962e35cc935',
)
TRIANGLES = 207576

# id: ring centre, weapon, muzzles, bore radius, aim, rest pitch, turning radius
GUNS = {
    'DTP': ((3.465, 0.88, 1.063667), 'turret', ((4.083552, 0.88, 1.214867),), 0.0335, (1.0, 0.0, 0.0), 0.0, 0.62),
    'DTS': ((3.465, -0.88, 1.063667), 'turret', ((4.083552, -0.88, 1.214867),), 0.0335, (1.0, 0.0, 0.0), 0.0, 0.62),
    'FLP': ((-0.165, 1.28, 1.122806), 'flak', ((0.218342, 1.1918, 1.327589), (0.218342, 1.3682, 1.327589)), 0.0245,
            (0.997564, 0.0, 0.069757), 4.0, 0.41),
    'FLS': ((-0.165, -1.28, 1.122806), 'flak', ((0.218342, -1.3682, 1.327589), (0.218342, -1.1918, 1.327589)), 0.0245,
            (0.997564, 0.0, 0.069757), 4.0, 0.41),
}
# id: exit centre, bell radius, throat width, recess, inner radius
ENGINES = {
    'E1': ((-8.244, 0.0, -0.13), 0.654, 1.2, 0.3168, 0.33),
    'E2': ((-8.244, 1.26, -0.13), 0.558, 1.02, 0.26928, 0.2805),
    'E3': ((-8.244, -1.26, -0.13), 0.558, 1.02, 0.26928, 0.2805),
}
# port side of each mirrored pair: name, seat, mouths, jet direction
THRUSTERS = (
    ('hp_rcs_', (5.28, 1.87054, -0.450508), ((5.423437, 1.878126, -0.667252), (5.423437, 2.028433, -0.599187)),
     (0.639201, 0.317241, -0.700557)),
    ('hp_rcs_aft_', (-6.6, 1.75848, -0.595074), ((-6.6, 1.824369, -0.852311), (-6.6, 1.963579, -0.763735)),
     (0.0, 0.536822, -0.843696)),
)
RCS_BORE = 0.055
BOARD = (-4.29, 2.692857, 0.011531)
BREACHES = (
    ('prow', (5.187, 2.211, 0.106), (4.249, -2.658, 0.07)),
    ('mid', (-1.437, 3.23, -0.538), (-0.499, -3.194, -0.538)),
    ('eng', (-4.998, 2.517, 0.079), (-5.936, -2.251, 0.079)),
)
CORE = (-0.165, 0.0, -0.12)
# name, kind, x, y, z
ROOMS = (
    ('forward_store', 'hold', (4.29, 6.435), (-0.47, 0.47), (-0.22, 0.35)),
    ('flight_control', 'bridge', (2.475, 3.63), (-1.0, 1.0), (-0.24, 0.58)),
    ('central_tram', 'crew', (-2.31, 2.31), (-0.55, 0.55), (-0.39, 0.47)),
    ('port_fuel_runs', 'machinery', (-2.145, 1.815), (0.61, 1.15), (-0.35, 0.40)),
    ('stbd_fuel_runs', 'machinery', (-2.145, 1.815), (-1.15, -0.61), (-0.35, 0.40)),
    ('drive_reactor', 'core', (-5.28, -3.795), (-0.80, 0.80), (-0.72, 0.30)),
    ('three_drives', 'engroom', (-7.095, -5.379), (-1.29, 1.29), (-0.49, 0.42)),
)
INTERIOR_ROLES = dict(deck='deck', frame='frame', armour='frame', core='core', engroom='machinery', machinery='machinery',
                      magazine='machinery', hold='wall', crew='wall', bridge='wall', vigil_lamp='wall')


def payload():
    """Every packed mesh as a dict: names, paint zone, points, quads (-1 closes a triangle), corner normals and UVs."""
    if np is None:
        raise ModuleNotFoundError("No module named 'numpy'")
    rows = []
    for name, want in zip(HYBRID_FILES, HYBRID_SHA256):
        path = DATA / name
        if hashlib.sha256(path.read_bytes()).hexdigest() != want:
            raise ValueError('V18 payload hash mismatch for ' + path.name)
        with np.load(path, allow_pickle=False) as data:
            f = {k: data[k] for k in data.files}
        v = q = 0
        for i, (nv, nq) in enumerate(f['count'].tolist()):
            rows.append(dict({k: str(f[k][i]) for k in ('name', 'zone', 'grp', 'role', 'kind')},
                             V=f['V'][v:v + nv], F=f['F'][q:q + nq], N=f['N'][q:q + nq] / 32767.0, UV=f['UV'][q:q + nq]))
            v += nv
            q += nq
    if sum(len(r['F']) + int((r['F'][:, 3] >= 0).sum()) for r in rows) != TRIANGLES:
        raise ValueError('V18 triangle count differs')
    return rows


def triangles(row):
    """The audited 0-2 diagonal: vertex ids, corner normals and corner UVs of every triangle."""
    F, quad = row['F'], row['F'][:, 3] >= 0
    face = np.concatenate([np.arange(len(F)), np.flatnonzero(quad)])
    corner = np.concatenate([np.tile([0, 1, 2], (len(F), 1)), np.tile([0, 2, 3], (int(quad.sum()), 1))])
    order = np.argsort(face, kind='stable')
    face, corner = face[order, None], corner[order]
    return F[face, corner].astype(np.int32), row['N'][face, corner], row['UV'][face, corner]


def flight_gallery(K, side, suffix, plating=None):
    """One open flank hangar: the launch point over the outer sill and its lane, ten degrees forward. The gates are already in
    the payload, so the old plating argument is taken and not used."""
    d = (math.sin(math.radians(10)), side * math.cos(math.radians(10)), 0.0)
    p = (0.0, side * 3.31, -0.39)
    K.point('bay', 'hp_bay_' + suffix, p, side='port' if side > 0 else 'stbd', dir=d)
    K.fitting('BAY' + suffix, 'Open flank hangar behind forged gates with one continuous flight floor', p,
              aim=(side * 80, 0), src='designed', note='Flight lane runs outboard and ten degrees forward.', kind='bay')
    K.fitdata.append(dict(id='BAY' + suffix, kind='bay',
                          apertures=[dict(pos=p, dir=d, r=0.31, length=2.5, cone=4, what='hangar exit')]))


def weapons(K):
    for fid, (ring, weapon, muzzles, bore, aim, pitch, reach) in GUNS.items():
        twin = len(muzzles)
        K.features.append(dict(id=fid, kind='gun', what='%s turret' % ('twin' if twin == 2 else 'single'), count=twin, pos=ring,
                               aim=(0.0, pitch), slot='T', weapon=weapon, src='designed', note='', muzzle=list(muzzles),
                               normal=(0.0, 0.0, 1.0), inv=['guns']))
        K.fitdata.append(dict(id=fid, kind='gun', slot='T', mount='turret', ring=ring, up=(0.0, 0.0, 1.0),
                              pivot=(ring[0], ring[1], ring[2] + 0.1512), rest_yaw=0.0, rest_pitch=pitch, reach=reach,
                              band=(0, 10, 20, 30, 45, 60) if weapon == 'flak' else (0, 10, 20, 30), muzzles=list(muzzles),
                              cal=bore * 3.1, hous_r=reach, aim=aim, bore=bore))
        K.built.append(dict(id=fid, kind='gun', type='gun', inv=['guns'], shaped=True, detailed=True,
                            subs=['bore', 'jacket', 'mantlet', 'muzzle', 'ring', 'barrel']))


def drives(K):
    for fid, (exit_, radius, width, recess, inner) in ENGINES.items():
        K.features.append(dict(id=fid, kind='engine', what='engine, fluted bell %.1f across' % (2 * radius), count=1, pos=exit_,
                               aim=(180.0, 0.0), src='designed', note='Fluted bell in one closed nacelle, seated in the socket of the stern collar.',
                               exit=exit_, radius=radius, shape='circle', width=width, height=width, aspect=1.0, recess=recess,
                               inner_r=inner, inv=['engines']))
        K.fitdata.append(dict(id=fid, kind='engine', cones=[dict(apex=exit_, dir=(-1, 0, 0), r0=radius, half=12.0,
                                                                length=max(5 * radius, 0.22 * LENGTH))]))
        K.built.append(dict(id=fid, kind='engine', type='engine', inv=['engines'], shaped=True, detailed=True,
                            subs=['housing', 'band', 'collar', 'bell', 'lining', 'throat', 'plug', 'bellring']))


def hard_points(K):
    for side, suffix, word in ((1, 'P', 'port'), (-1, 'S', 'stbd')):
        flip = lambda p: (p[0], side * p[1], p[2])  # noqa: E731
        flight_gallery(K, side, suffix)
        for name, seat, mouths, jet in THRUSTERS:
            K.point('rcs', name + suffix, flip(seat), side=word, mouths=[flip(m) for m in mouths[::side]], mouth_dir=flip(jet),
                    radius=RCS_BORE)
        K.point('board', 'hp_board_' + suffix, flip(BOARD), side=word)
    for i, (section, port, starboard) in enumerate(BREACHES, 1):
        K.point('breach', 'hp_breach_%dP' % i, port, side='port', section=section)
        K.point('breach', 'hp_breach_%dS' % i, starboard, side='stbd', section=section)
    K.point('core', 'hp_core', CORE)


def insides(K):
    K.open_room_boxes = []
    for name, kind, x, y, z in ROOMS:
        K.open_room_boxes.append(dict(name=name, kind=kind, lo=[x[0], y[0], z[0]], hi=[x[1], y[1], z[1]]))
        K.inside.append(dict(kind='space', name=name, mat=kind, x=x, y=y, z=z, note='Open room between the frames.'))
    K.armour('Pressure skin', SHELL, 'Closed iron skin over an inner liner.')
    K.armour('Bay jambs', 0.26, 'Forged gate posts and lintels seated in the hangar wall.')
    for name, x, bend, note in (('B1', 3.96, 0.17, 'Offset joint around the forward bay buttresses.'),
                                ('B2', -3.135, -0.14, 'Keyed joint behind the rear bay jambs.')):
        K.break_line(name, x, note, path=[(x, 7), (x, 1.45), (x + bend, 1.04), (x + bend, -1.04), (x, -1.45), (x, -7)])
    for name, lo, hi, z, note in (('B3', -2.805, 3.30, 0.72, 'The gallery roof shears above the mouths.'),
                                  ('B4', -5.94, -3.465, 1.02, 'Both cowl cheeks and the fin stack shear above the reactor.')):
        K.break_line(name, (lo + hi) / 2, note, kind='long', path=[(hi, z), ((lo + hi) / 2, z), (lo, z)])


def pivot(K, bpy, fid):
    ring, weapon, _, _, _, pitch, _ = GUNS[fid]
    ob = bpy.data.objects.new(fid + '_turret', None)
    K.coll.objects.link(ob)
    ob.location = ring
    for k, v in dict(turret=1, slot='T', weapon=weapon, arc_lo=-180.0, arc_hi=180.0, arc_deg=360.0, rest_yaw=0.0, rest_pitch=pitch,
                     turns_about='local +Z (the mount normal)', arc_frame='bearing from the bow, + to port (core.js inArc)').items():
        ob[k] = v
    return ob


def place(K, kit, row, pivots):
    """One packed mesh as one object with one material, so the paint split never hides a light behind another zone."""
    tris, normals, uv = triangles(row)
    inside, turning = row['role'] == 'interior', row['role'] == 'turn'
    V = row['V'].astype(float) - np.asarray(GUNS[row['grp']][0]) if turning else row['V']
    ob = K._obj(row['name'], V.tolist(), tris.tolist(), row['zone'], inside=inside, smooth=True, grp=row['grp'], role=row['role'],
                recalc_normals=False)
    me = ob.data
    kept = np.empty(len(me.loops), dtype=np.int32)
    me.loops.foreach_get('vertex_index', kept)
    if len(me.vertices) != len(V) or not np.array_equal(kept, tris.ravel()):
        raise ValueError('Mesh validation changed ' + row['name'])
    me.uv_layers.new(name='UVMap').data.foreach_set('uv', uv.astype(np.float32).ravel())
    me.normals_split_custom_set(normals.reshape(-1, 3).tolist())
    if inside:
        ob['interior_kit'], ob['wreck_skin_ratio'] = 3, SHELL / LENGTH
        mat = me.materials[0]
        mat['interior_zone'], mat['interior_role'] = row['zone'], INTERIOR_ROLES[row['zone']]
        return ob
    ob['part_kind'], ob['machine'] = row['kind'], int(row['kind'] in kit.HP.MACHINES)
    if row['zone'] == 'sun_window':
        ob['sun_window_lamp'] = int(row['kind'] == 'lamp')
    if turning:
        ob.parent, ob['turret'] = pivots[row['grp']], 1
    return ob


def build(K):
    import bpy
    import kit
    rows = payload()
    for table in (kit.HP.MATS, dict(vigil_lamp=((.05, .044, .035), 0))):
        for k, v in table.items():
            kit.MATS.setdefault(k, v)
    K.hull_sections = [(LENGTH / 2 - s * LENGTH / 100, w, w, belly, deck, 0.0, 0.0) for s, w, deck, belly in STATIONS]
    K.hull_rounded = False
    weapons(K)
    drives(K)
    hard_points(K)
    insides(K)
    pivots = {fid: pivot(K, bpy, fid) for fid in GUNS}
    for row in rows:
        ob = place(K, kit, row, pivots)
        if row['name'] == CODE + '_hull':
            K.mass('Hull', ob, 'Forged pressure hull', src='designed', note='Closed solid with the hangars let in.')
            # A closed solid has no open edge, so a rim-only skin records the thickness without a second liner.
            skin = ob.modifiers.new(name='skin', type='SOLIDIFY')
            skin.thickness = SHELL
            skin.offset = -1.0
            skin.use_rim = True
            skin.use_rim_only = True
    K.change('Forged gate posts, keyed lintels and mitred webs frame both open hangars.', 'The doors grow out of the bay wall instead of standing on it.')
    K.change('Six rolled and waisted courses share one outline from the neck to the tip.', 'The bow reads as one forging, with a sunk collar and no pasted cap.')
    K.change('Four armoured thruster bays are cut into the flank between its ribs.', 'The nozzles sit inside the hull instead of on a pod.')
    K.change('Each fluted bell grows out of one closed nacelle, seated in the socket of the stern collar.', 'The drives read as part of the hull.')

    # The payload already carries the outside finish and the open rooms, so the kit must not dress them again.
    def finish():
        if K._pending:
            raise ValueError('Unexpected deferred plating on the finished sculpt')
        bpy.context.view_layer.update()
    K.finish = finish


INV_NOTES = {}
