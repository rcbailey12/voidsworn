"""hegemony_H8: the Cordon destroyer (H8_23), the Meridian Directorate's ion escort. Approved hybrid, Wave 4B batch 3.

The outside and the rooms are one audited sculpt, h8_hybrid/*.npz: the open ion coil bay, stepped bridge, eight sided
turret pad and working galleries of the first study, with the second study's reactive armour set into grooved pockets on
the flanks and the hammerhead's cheeks, and its fine plate lines carried over the bridge and the drive hull.
This file owns every game fact: the length, the guns, the drives, the thrusters, the rooms, the tears and the hard points.
Game slots: ion F (one shot, fixed), turbo T (two shots, one turning turret), torp F (one shot, twin fixed tubes).
+X bow, +Y port, +Z up, in Godot units. The 9.5 length runs from the thruster mouths on the bow to the nozzle lips.
Plain Python can import this file. Only build() needs Blender and numpy."""
import json
import math
from pathlib import Path
try:
    import numpy as np
except ImportError:
    np = None

HYBRID_FILES = (
    'h8_hybrid/hull.npz',
    'h8_hybrid/armour.npz',
    'h8_hybrid/fittings.npz',
    'h8_hybrid/inside.npz',
)
HYBRID_TRIANGLES = 176852

CODE = 'hegemony_H8'
NAME = 'Cordon destroyer (Meridian Directorate Navy escort)'
FACTION = 'Meridian Directorate (hegemony)'
CLASS = 'Destroyer'
LENGTH = 9.5
GAME = "data.js h_interdictor (cls 'Destroyer', 'Cordon destroyer'; the Godot rules table godot/rules/data/tables.json carries it); length from godot/render/hull_table.gd CLS_LEN['Destroyer'] = 9.5; game folder H8_23 (AI_HULLS hegemony|Destroyer)"
BEAUTY = 'docs/ship_pipeline/build_sheets/hegemony_H8/concept_beauty.jpg'
KIT = 'hegemony'
CONCEPT_SHEET = 'docs/ship_pipeline/build_sheets/hegemony_H8/concept_sheet.jpg'
CONCEPT_VIEWS = dict(top=dict(box=(1140, 105, 1510, 1040), largest=True, flip=False, rot=90), side=dict(box=(55, 795, 1060, 995), largest=True, flip=False))
CROPS = [('bow (the ion bay, the tubes and the armoured cheeks)', (170, 420, 960, 1010)), ('midships (the lance turret, the step, the bridge)', (700, 300, 1400, 950)),
         ('stern (the drive hull and the shuttered drives)', (1250, 230, 1920, 760))]
SHEET = dict(version=3, round='Wave 4B H8-HYBRID', date='2026-12-30', blend=CODE, blend_where='Rebuild through the sheet recipe',
             before='Version 2', before_note='The kit built Cordon, before the approved hybrid.')

XF = 4.75                       # bow face behind the forward retro fittings
TIP = XF + 0.071
ENGINE_SETBACK = 0.40           # exits aft of the transom so the housings seat without clipping the bells
XS = TIP - LENGTH + ENGINE_SETBACK
XB = 3.8                        # the trench's back wall: the block's loft ends here, the bow frame runs on to the face
STEP = TIP - LENGTH * 0.35      # the step: the ion block's aft face, the aft body starts here
TRENCH = dict(w=1.1, h=0.6, zc=-0.05)
TORP_Y = 0.99                   # twin bow-cheek modular torpedo silos flanking the ion trench (Issue #1988, torp F)
TORP_Z = TRENCH['zc']
TORP_DEPTH = 0.56               # recessed silo depth inside bow cheek, well ahead of XB=3.8
TORP_REACH = 0.056              # proud titanium bezel x_max = 4.806 < TIP = 4.821 (preserves model_length = 9.5)
BANDS_B = (2.75,)               # module band on the ion block
BANDS_A = (STEP - 0.12, TIP - LENGTH * 0.70)
TURRET = 2.55                   # the lance stays on the high deck and clear of the forward break
FIN = (0.45, 0.24, 0.88)        # the sensor fin on the aft body: x, height, length
SHELL = 0.12
C1, C2 = 0.1, 0.12

# (x, half-beam, deck z, belly z) keys and the section's band and edge offsets for each mass
BLOCK = dict(keys=[(4.75, 1.25, 0.70, -0.62), (4.35, 1.45, 0.74, -0.68), (3.7, 1.6, 0.75, -0.70), (STEP, 1.6, 0.75, -0.70)], kt=0.18, kb=-0.32, ddw=0.3, dbw=0.25)
AFT = dict(keys=[(STEP, 0.95, 0.40, -0.62), (XS, 0.95, 0.40, -0.62)], kt=0.10, kb=-0.24, ddw=0.22, dbw=0.18)


def key_at(m, x):
    s = m['keys']
    if x >= s[0][0]:
        return list(s[0])
    if x <= s[-1][0]:
        return list(s[-1])
    for a, b in zip(s, s[1:]):
        if a[0] >= x >= b[0]:
            t = (a[0] - x) / (a[0] - b[0]) if a[0] != b[0] else 0.0
            return [a[i] + (b[i] - a[i]) * t for i in range(4)]


def mass_at(x):
    return BLOCK if x > STEP else AFT


def st_at(x, m=None):
    m = m or mass_at(x)
    _, hw, zt, zb = key_at(m, x)
    dw = hw - m['ddw']; bw = hw - m['dbw']
    return [x, hw, zt, zb, m['kt'], m['kb'], dw, bw, dw * 0.45, dw * 0.7, 0.0]


HULL = [(r[0], r[1], r[1], r[3], r[2], 0.0, 0.0) for r in [st_at(k[0], BLOCK) for k in BLOCK['keys']] + [st_at(k[0] - 1e-3, AFT) for k in AFT['keys']]]


def half_ring(x, inset=0.0, m=None):
    _, hw, zt, zb, kt, kb, dw, bw, y1, y1b, sd = st_at(x, m)
    hw -= inset; zt -= inset; zb += inset; dw -= inset * 0.5; bw -= inset * 0.5; y1 -= inset * 0.5; y1b -= inset * 0.5
    kt_ = min(kt, zt - C1 - 0.02); kb_ = max(kb, zb + C2 + 0.02)
    return [(0.0, zt), (y1, zt), (y1b, zt), (dw, zt), (dw + C1, zt - C1), (hw, kt_), (hw, kb_), (bw + C2, zb + C2), (bw, zb), (0.0, zb)]


def ring(x, inset=0.0, m=None):
    h = half_ring(x, inset, m)
    full = h + [(-y, z) for (y, z) in reversed(h[1:-1])]
    return [(x, y, z) for (y, z) in full]


def hw_at(x, z, inset=0.0, m=None):
    h = half_ring(x, inset, m)
    best = 0.0
    for (y0, z0), (y1, z1) in zip(h, h[1:]):
        if min(z0, z1) - 1e-6 <= z <= max(z0, z1) + 1e-6:
            if abs(z1 - z0) < 1e-6:
                best = max(best, y0, y1)
            else:
                best = max(best, y0 + (y1 - y0) * (z - z0) / (z1 - z0))
    return best


def deck_z(x):
    return half_ring(x)[0][1]


def belly_z(x):
    return st_at(x)[3]


def facet(x, i, side, frac=0.5):
    """a point on the port (side +1) or starboard edge i of the half section at x, and its outward normal"""
    from mathutils import Vector
    h = half_ring(x)
    (ya, za), (yb, zb) = h[i], h[i + 1]
    p = Vector((x, side * (ya + (yb - ya) * frac), za + (zb - za) * frac))
    n = Vector((0, side * (zb - za), -(yb - ya)))
    if n.length < 1e-6:
        n = Vector((0, side, 0))
    n.normalize()
    if (n.y * side) < 0 and abs(n.z) < 0.9:
        n = -n
    return p, n


def offset_loop(pts, d):
    """a closed (y, z) loop moved out by d along each vertex's bisector (H10's helper)"""
    n = len(pts)
    cy = sum(p[0] for p in pts) / n; cz = sum(p[1] for p in pts) / n
    out = []
    for i in range(n):
        p0, p1, p2 = pts[i - 1], pts[i], pts[(i + 1) % n]
        nrm = []
        for (a, b) in ((p0, p1), (p1, p2)):
            ey, ez = b[0] - a[0], b[1] - a[1]; L = math.hypot(ey, ez) or 1.0
            ny, nz = ez / L, -ey / L
            if (ny * (p1[0] - cy) + nz * (p1[1] - cz)) < 0:
                ny, nz = -ny, -nz
            nrm.append((ny, nz))
        my, mz = nrm[0][0] + nrm[1][0], nrm[0][1] + nrm[1][1]; L = math.hypot(my, mz) or 1.0
        my, mz = my / L, mz / L
        cosh = max(0.35, my * nrm[0][0] + mz * nrm[0][1])
        out.append((p1[0] + my * d / cosh, p1[1] + mz * d / cosh))
    return out


def dedupe(loop, eps=1e-4):
    out = []
    for p in loop:
        if not out or math.hypot(p[0] - out[-1][0], p[1] - out[-1][1]) > eps:
            out.append(p)
    if len(out) > 1 and math.hypot(out[0][0] - out[-1][0], out[0][1] - out[-1][1]) < eps:
        out.pop()
    return out


def tube(K, name, x0, x1, outer, inner, m, grp='hull'):
    n = len(outer)
    V = [(x0, y, z) for (y, z) in outer] + [(x1, y, z) for (y, z) in outer] + [(x0, y, z) for (y, z) in inner] + [(x1, y, z) for (y, z) in inner]
    F = []
    for i in range(n):
        j = (i + 1) % n
        F.append((i, j, n + j, n + i))
        F.append((2 * n + j, 2 * n + i, 3 * n + i, 3 * n + j))
        F.append((j, i, 2 * n + i, 2 * n + j))
        F.append((n + i, n + j, 3 * n + j, 3 * n + i))
    return K._obj(name, V, F, m, grp=grp)


# ---------------------------------------------------------------------------------------------- the game facts of the hybrid
PIVOT = (TURRET, 0.0, 0.842)                                         # the turret's turning point, on its race
ION_MOUTH = (4.4225, 0.0, TRENCH['zc'])
TORP_X = 4.806
LANCE_MOUTHS = ((3.7058, -0.14875, 1.01954), (3.7058, 0.14875, 1.01954))
DRIVE = dict(x=XS - ENGINE_SETBACK, y=0.45, z=-0.1, width=0.68, height=0.56, radius=0.341, recess=0.2046, inner_r=0.154)
# id, place, direction, mouths, bore: port side. The starboard quads mirror them
THRUSTERS = (
    ('Q1{}0', (4.755, 0.88, 0.42), (1.0, 0.0, 0.0), ((4.821, 0.88, 0.4629), (4.821, 0.88, 0.3771)), 0.0286),
    ('Q1{}1', (4.755, 0.88, -0.42), (1.0, 0.0, 0.0), ((4.821, 0.88, -0.3771), (4.821, 0.88, -0.4629)), 0.0286),
    ('Q2{}', (3.3, 1.50368, 0.41657), (0.0, 0.92015, 0.39156), ((3.3, 1.60235, 0.39922), (3.3, 1.55959, 0.4997)), 0.0364),
    ('Q3{}', (-3.55, 0.89343, 0.20206), (0.0, 0.85749, 0.5145), ((-3.55, 0.9864, 0.19871), (-3.55, 0.93423, 0.28566)), 0.0338),
)
# name, room kind, x, y, z spans: the open rooms a broken hull shows
ROOMS = (
    ('ion_capacitors', 'machinery', (2.9, 3.7), (-0.9, 0.9), (-0.5, 0.06)),
    ('fwd_corridor', 'hcorr', (2.9, 3.7), (-1.23, 1.23), (0.18, 0.5)),
    ('command', 'bridge', (2.25, 2.6), (-0.9, 0.9), (0.18, 0.52)),
    ('lance_room', 'magazine', (1.62, 2.23), (-0.75, 0.75), (0.18, 0.5)),
    ('reactor', 'core', (1.63, 2.55), (-0.7, 0.7), (-0.49, 0.06)),
    ('rack_0_p', 'hrack', (2.16, 2.55), (0.78, 1.31), (-0.42, 0.04)),
    ('rack_0_s', 'hrack', (2.16, 2.55), (-1.31, -0.78), (-0.42, 0.04)),
    ('rack_1_p', 'hrack', (1.68, 2.07), (0.78, 1.31), (-0.42, 0.04)),
    ('rack_1_s', 'hrack', (1.68, 2.07), (-1.31, -0.78), (-0.42, 0.04)),
    ('emerg_mid', 'hemerg', (1.596, 2.6), (-0.08, 0.08), (0.5, 0.53)),
    ('aft_crew', 'hcorr', (-1.679, 1.226), (-0.61, 0.61), (-0.05, 0.2)),
    ('aft_stores', 'machinery', (-1.679, 1.226), (-0.65, 0.65), (-0.42, -0.15)),
    ('engine_room', 'engroom', (-4.029, -1.979), (-0.61, 0.61), (-0.42, 0.2)),
)
INSIDE_ROLE = dict(hcorr='wall', hemerg='wall', crew='wall', bridge='wall', deck='deck', frame='frame', core='core',
                   machinery='machinery', engroom='machinery', magazine='machinery', hrack='machinery')
MACHINES = ('antenna', 'bow_launcher', 'capbank', 'engine', 'gun', 'spinal', 'thruster')
TILE = 0.055                                                         # interior_kit.TILE: one trim tile over this part of the length


def read_hybrid():
    """[(name, material, group, role, part kind, points, triangles, corner normals)], in the audited order"""
    if np is None:
        raise RuntimeError('building the H8 sheet needs numpy')
    out = []
    for path in HYBRID_FILES:
        with np.load(Path(__file__).resolve().parent / path, allow_pickle=False) as d:
            rows, V, T, N, C = json.loads(str(d['objects'].item())), d['V'], d['T'], d['N'], d['C']
        v = t = 0
        for name, mat, grp, role, kind, nv, nt in rows:
            n = N[C[t:t + nt]].astype(np.float64)
            out.append((name, mat, grp, role, kind, V[v:v + nv], T[t:t + nt].astype(np.int64), n / np.linalg.norm(n, axis=2, keepdims=True)))
            v += nv; t += nt
        if (v, t) != (len(V), len(T)):
            raise ValueError('unread points or faces in ' + path)
    if sum(len(r[6]) for r in out) != HYBRID_TRIANGLES:
        raise ValueError('the payload is not the approved sculpt')
    return out


def box_uv(V, T):
    """interior_kit.box_uv's projection: each face takes the two axes across its normal, one tile per TILE of the length"""
    p = V[T].astype(np.float64)
    ax = np.abs(np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0])).argmax(1)
    return np.take_along_axis(p, np.array([(1, 2), (0, 2), (0, 1)])[ax][:, None, :], 2) / (TILE * LENGTH)


def records(K):
    """what the game reads: the guns, drives, thrusters, rooms, tears and hard points"""
    up, fwd = (0.0, 0.0, 1.0), (1.0, 0.0, 0.0)
    part = lambda fid, kind, typ, inv, subs: K.built.append(dict(id=fid, kind=kind, type=typ, inv=[inv], shaped=True, detailed=True, subs=subs))  # noqa: E731
    lane = lambda p, hu, hw: dict(apex=p, dir=fwd, u=(0.0, 1.0, 0.0), w=up, hu=hu, hw=hw, half=3.0, length=LENGTH * 0.8, what='firing lane')  # noqa: E731

    bore = 0.108
    K.fitdata.append(dict(id='I1', kind='gun', slot='F', pivot=ION_MOUTH, up=(0, 0, 1), mount='spinal', ring=(XB, 0.0, TRENCH['zc']), rest_yaw=0.0, reach=0.1,
                          band=(-10, 0, 10, 20), muzzles=[ION_MOUTH], cal=0.3, hous_r=TRENCH['w'] / 2, rest_pitch=0.0, lanes=[lane(ION_MOUTH, 0.55, 0.3)], aim=fwd, bore=bore))
    K.features.append(dict(id='I1', kind='gun', what='ion cannon in an open coil bay (fixed)', count=1, pos=(XB, 0.0, TRENCH['zc']), aim=(0.0, 0.0), slot='F', weapon='ion',
                           src='designed', note='Four finned coils round one emitter tube, open to the sky between the armoured cheeks', muzzle=[ION_MOUTH], normal=(1, 0, 0), fixed=True, inv=['ion_trench']))
    part('I1', 'spinal', 'ion_trench', 'ion_trench', ['liner', 'coil', 'emitter', 'lens'])

    tubes = [(TORP_X, s * TORP_Y, TORP_Z) for s in (1, -1)]
    K.fitdata.append(dict(id='L1', kind='launcher', slot='F', lanes=[lane(p, 0.136, 0.136) for p in tubes],
                          apertures=[dict(pos=p, dir=fwd, r=0.096, length=LENGTH * 0.8, cone=4.0, what='launch tube') for p in tubes]))
    K.features.append(dict(id='L1', kind='launcher', what='twin bow torpedo tubes (one launcher, fixed forward)', count=2, pos=(XF, 0.0, TORP_Z), aim=(0.0, 0.0), slot='F', weapon='torp',
                           src='designed', note='One tube in each cheek of the hammerhead. A shot leaves port and starboard in turn', muzzle=tubes, normal=(1, 0, 0), fixed=True, inv=['torpedo_tubes']))
    part('L1', 'bow_launcher', 'bow_launcher', 'torpedo_tubes', ['tube', 'collar', 'lock'])

    K.fitdata.append(dict(id='T1', kind='gun', slot='T', pivot=PIVOT, up=up, mount='turret', ring=PIVOT, rest_yaw=0.0, reach=1.17, band=(0, 10, 20, 30), muzzles=list(LANCE_MOUTHS),
                          cal=0.085 * 1.55, hous_r=0.56, rest_pitch=0.0, aim=fwd, bore=0.0425))
    K.features.append(dict(id='T1', kind='gun', what='plasma lance, twin turret', count=2, pos=PIVOT, aim=(0.0, 0.0), slot='T', weapon='turbo', src='designed',
                           note='A low turret on a geared race. The whole race stands inside its eight sided deck pad', muzzle=list(LANCE_MOUTHS), normal=up, inv=['lance']))
    part('T1', 'gun', 'gun', 'lance', ['ring', 'housing', 'mantlet', 'barrel', 'coil', 'muzzle', 'bore'])

    d = DRIVE
    for k, s in enumerate((1, -1)):
        fid, p = 'E%d' % (k + 1), (d['x'], s * d['y'], d['z'])
        K.fitdata.append(dict(id=fid, kind='engine', cones=[dict(apex=p, dir=(-1, 0, 0), r0=d['radius'], half=12.0, length=0.22 * LENGTH)]))
        K.features.append(dict(id=fid, kind='engine', what='engine, rectangular nozzle 0.68 x 0.56', count=1, pos=p, aim=(180.0, 0.0), src='picture', note='Shuttered drive in an armoured shroud',
                               exit=p, radius=d['radius'], inv=['engines'], aperture=[d['width'], d['height']], shape='rect', width=d['width'], height=d['height'],
                               aspect=d['width'] / d['height'], recess=d['recess'], inner_r=d['inner_r']))
        part(fid, 'engine', 'engine', 'engines', ['housing', 'lip', 'lining', 'throat', 'vane', 'band'])
    for s, side in ((1, 'p'), (-1, 's')):
        for fid, p, n, mouths, r in THRUSTERS:
            fid = fid.format(side)
            flip = lambda a: (a[0], s * a[1], a[2])  # noqa: E731
            p, n, mouths = flip(p), flip(n), [flip(m) for m in (mouths if s > 0 or n[0] else mouths[::-1])]
            K.fitdata.append(dict(id=fid, kind='thruster', cones=[dict(apex=p, dir=n, r0=0.1, half=20.0, length=0.72)]))
            K.features.append(dict(id=fid, kind='thruster', what='thruster quad, four round nozzles on an armoured pad', count=1, pos=p, aim=None, src='designed',
                                   note='retro thrusters' if n[0] else 'attitude thrusters', inv=['thrusters'], mouths=mouths, mouth_dir=n, bore_radius=r))
            part(fid, 'thruster', 'thruster', 'thrusters', ['block', 'nozzle'])
    part('A1', 'antenna', 'antenna', 'sensor_fin', ['root', 'fin', 'window', 'lens'])
    part('P1', 'capbank', 'capbank', 'pulse_emitter', ['coil', 'cell', 'lens'])
    for fid, kind, n in (('hatches', 'hatch', 17), ('vents', 'vent', 8), ('boarding_doors', 'hatch', 2), ('galleries', 'fitting', 4), ('windows', 'slit', 5),
                         ('reactive_armour', 'plate', 1), ('deck_panels', 'plate', 1), ('flank_panels', 'plate', 1), ('belly_panels', 'plate', 1), ('blue_line', 'band', 1),
                         ('module_bands', 'band', 1), ('ion_block', 'hull', 1), ('bow_face', 'hull', 1), ('step', 'hull', 1), ('aft_body', 'hull', 1), ('bridge', 'hull', 1)):
        for k in range(n):
            part(fid if n == 1 else '%s_%d' % (fid, k), kind, kind, fid, [kind])

    K.open_room_boxes = []
    for name, kind, x, y, z in ROOMS:
        K.inside.append(dict(kind='space', name=name, mat=kind, x=x, y=y, z=z, note=''))
        K.open_room_boxes.append(dict(name=name, kind=kind, lo=[x[0], y[0], z[0]], hi=[x[1], y[1], z[1]]))
    K.armour('hull', SHELL, 'one modelled inner liner; the closed core keeps its scaled skin thickness')
    K.armour('bow face', 0.3, 'the blunt bow round the ion bay, the thickest plate')
    K.armour('step face', 0.2, "the ion block's aft face")
    R = 2.0
    K.break_line('B-1', STEP, 'the ion block tears from the aft body at the step, the ion bay, the reactor and the lance with it',
                 path=[(STEP, R), (STEP, 1.1), (STEP - 0.08, 0.5), (STEP + 0.06, 0.0), (STEP - 0.07, -0.5), (STEP, -1.1), (STEP, -R)])
    K.break_line('B-2', BANDS_A[1], 'the stern module falls away at the second bulkhead ring, the nozzles and the engine room with it',
                 path=[(BANDS_A[1], R), (BANDS_A[1], 1.1), (BANDS_A[1] - 0.08, 0.45), (BANDS_A[1] + 0.07, 0.0), (BANDS_A[1] - 0.06, -0.45), (BANDS_A[1], -1.1), (BANDS_A[1], -R)])
    K.point('core', 'hp_core', (2.06, 0, -0.25))
    for i, (x, sec, side, m) in enumerate(((BANDS_B[0], 'prow', 1, BLOCK), (BANDS_A[0], 'mid', -1, AFT), (BANDS_A[1], 'eng', 1, AFT))):
        h = half_ring(x, m=m)
        K.point('breach', 'hp_breach_%d' % i, (x, side * (h[5][0] + 0.07), (h[5][1] + h[6][1]) / 2 + 0.15), side='port' if side > 0 else 'stbd', section=sec, note='on a module joint')
    K.rcs_from_thrusters()
    for i, side in enumerate((1, -1)):
        K.point('board', 'hp_board_%d' % i, (-1.2, side * (AFT['keys'][0][1] + 0.06), 0.0), side='port' if side > 0 else 'stbd')
    K.colour('pale grey module plate, steel-blue trim (paint stage)', XF, XS, 'whole hull')
    K.colour('implant-blue light strips, the ion lens and the pulse ring, blue-white nozzles and windows', XF, XS, 'the galleries, the bow bay, the stern')
    K.change('H8-HYBRID: an open bow coil bay, a stepped bridge, working side galleries and an eight sided turret pad on the approved anvil',
             'The approved Wave 4B hybrid. Every gun, drive, thruster, room, tear and hard point keeps its place.')
    K.change('Modular reactive armour in grooved pockets on the flanks and the bow cheeks, fine plate lines over the bridge and the drive hull',
             'The second study\'s surface, built into the first study\'s plates instead of laid over them.')
    K.open_item('Stencil marks and the steel-blue trim tone are paint (the Hegemony stack), not modelled')


def build(K):
    import bpy
    import kit
    from mathutils import Matrix
    for name, row in getattr(kit.HP, 'MATS', {}).items():
        kit.MATS.setdefault(name, row)
    K.hull_sections = list(HULL)
    K.hull_rounded = False
    K.interior_kit_off = True                                        # the sculpt brings its own rooms and its own liner
    pivot = bpy.data.objects.new('T1_turret', None)
    K.coll.objects.link(pivot)
    pivot.matrix_world = Matrix.Translation(PIVOT)
    for key, value in dict(turret=1, slot='T', weapon='turbo', arc_lo=-180.0, arc_hi=180.0, arc_deg=360.0, rest_yaw=0.0, rest_pitch=0.0,
                           turns_about='local +Z (the mount normal)', arc_frame='bearing from the bow, + to port (core.js inArc)').items():
        pivot[key] = value
    for name, mat, grp, role, kind, V, T, N in read_hybrid():
        inside = role == 'interior'
        at = V.astype(np.float64) - PIVOT if role == 'turn' else V   # a turning mesh lives in its pivot's own frame
        ob = K._obj(name, at.tolist(), T.tolist(), mat, inside=inside, smooth=True, grp=grp, role=role, recalc_normals=False)
        me = ob.data
        if (len(me.vertices), len(me.polygons), len(me.loops), len(me.materials)) != (len(V), len(T), 3 * len(T), 1):
            raise ValueError('Blender repaired the mesh ' + name)
        me.uv_layers.new(name='UVMap').data.foreach_set('uv', box_uv(V, T).astype(np.float32).ravel())
        me.normals_split_custom_set(N.reshape(-1, 3).tolist())
        if inside:
            ob['interior_kit'], ob['wreck_skin_ratio'] = 3, SHELL / LENGTH
            me.materials[0]['interior_zone'], me.materials[0]['interior_role'] = mat, INSIDE_ROLE[mat]
            continue
        if role != 'hull':
            ob['part_kind'], ob['machine'] = kind, int(kind in MACHINES)
        if role == 'turn':
            ob.parent = pivot
        if kind == 'gun':
            ob['turret'] = 1
        elif kind in ('spinal', 'bow_launcher'):
            ob['gun_fixed'], ob['turret'] = 1, 0
        if name == CODE + '_hull':
            # the core is closed and the liner is modelled, so the skin only marks the wall: it may add a rim, never a second wall
            skin = ob.modifiers.new('skin', 'SOLIDIFY')
            skin.thickness, skin.offset, skin.use_rim, skin.use_rim_only = SHELL, -1.0, True, True
            K.mass('Hull: the ion block and the drive hull', ob, 'pale grey module plate')
        elif name == 'H8_bridge_core':
            K.mass('Bridge', ob, 'pale grey module plate')
        elif name == 'H8_lance_terrace':
            K.mass('Lance terrace', ob, 'pale grey machined plate')
    for name in getattr(kit.HP, 'METALLIC', ()):
        if name in bpy.data.materials:
            bpy.data.materials[name].node_tree.nodes['Principled BSDF'].inputs['Metallic'].default_value = 0.35
    records(K)
    bpy.context.view_layer.update()


INV_NOTES = {}
