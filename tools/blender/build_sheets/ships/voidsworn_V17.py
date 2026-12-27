"""Bastion V17_37-B Hammer, the Sunward battleship with ten flank guns."""

import os
from functools import partial
from types import SimpleNamespace

from voidsworn_capital import Capital

CODE = 'voidsworn_V17'
NAME = 'Bastion-class battleship (Sunward Crusade)'
KIT = 'voidsworn'
FACTION = 'Sunward Crusade (voidsworn)'
CLASS = 'Battleship'
LENGTH = 21.0
WRECK_SKIN_RATIO = 0.18 / LENGTH
BEAUTY = 'docs/ship_pipeline/build_sheets/voidsworn_V17/concept_beauty.png'
GAME = 'data.js cathedral (Godot tables.json, Battleship)'


def gallery_face(station):
    # One planar, slightly swept flank from ahead of BP1/BS1 to behind BP5/BS5.
    return 2.65 + 0.01 * (station - 35)


# Station from the bow, then half-beam, deck and belly. The split blades
# continue forward of the pressure hull to station zero.
STATIONS = (
    (9.12, 0.78, 0.44, -0.40), (10, 0.87, 0.48, -0.42),
    (26, 1.68, 0.86, -0.80), (28.7, 1.847, 0.898, -0.854), (31, 2.32, 0.93, -0.90),
    (32.5, gallery_face(32.5), 0.964, -0.941),
    (35, gallery_face(35), 1.02, -1.01), (38, gallery_face(38), 1.05, -1.05),
    (42, gallery_face(42), 1.07, -1.08), (49, gallery_face(49), 1.09, -1.13),
    (56, gallery_face(56), 1.10, -1.15), (63, gallery_face(63), 1.11, -1.18),
    (65.25, gallery_face(65.25), 1.118, -1.195), (66.5, 3.15, 1.12, -1.20),
    (70, 2.94, 1.09, -1.17), (83, 2.52, 0.97, -1.08),
    (94, 2.05, 0.82, -0.88),
)


# (along, up, width) on a single forged face. Dark bays break the groups between lit rooms.
ROOMS = (
    ((-.147, .004, .036), (-.082, .004, .056), (.055, -.017, .044), (.121, .014, .034)),
    ((-.110, -.012, .060), (.018, .015, .038), (.082, .015, .046), (.085, -.034, .031)),
    ((-.125, .014, .041), (-.061, -.009, .051), (.097, -.009, .064)),
)


def _windows(ship, fid, rings, side, station, layout, inv):
    # Top chamfer on each flank of Capital.body. Follow both the taper and the sweep.
    j = 0 if side > 0 else 6
    face = ship.HP._Chart(rings, j, j + 1)
    x = ship.x(station)
    ship.K._surface_part(fid, ship.HP.hearth_cluster(ROOMS[layout]), face.at(x, .5), face.normal(x, .5),
                         (0, 0, 1), inv, 'Recessed ember windows', 'slit', 'designed', 'Stepped crew compartments.')


def build(K):
    ship = Capital(K, STATIONS, 0.18)
    giant_scale = os.environ.get('R209_STAGE1') == '1'
    if giant_scale:
        # Capital.plates calls self.HP for every skin and armour run. Bind only this ship's copy.
        ship.HP = SimpleNamespace(**vars(ship.HP))
        ship.HP.forged_scale = partial(ship.HP.forged_scale, giant_scale=True)
    ship.hull()
    armour = []
    for side, suffix in ((1, 'P'), (-1, 'S')):
        # issue 3155 run 3: keep the bow-blade lower edge smooth into the hull flank at station 26 (no diagonal jump
        # from -0.35 to +0.23 that sheared side courses into stair-step teeth) and clad each prong with one clean
        # forged pattern (no collar-band chop, no mixed tip lames)
        armour.append(('blade_' + suffix, ship.body('blade_' + suffix, [
            (0, side * 0.33, 0.11, -0.12, 0.17),
            (4, side * 0.47, 0.42, -0.29, 0.36),
            (10, side * 0.69, 0.63, -0.33, 0.54),
            (17, side * 0.79, 1.00, -0.35, 0.67),
            (26, side * 0.90, 1.11, -0.32, 0.87),
        ], 'siron'), (0, 1, 5, 6, 7),
            dict(bands=(), quarters=False, unit=0.72, max_courses=2, force_clinker=True)))
        # issue 3155 run 3: crown and sill start at station 32.5 tucked inside the hull shoulder (never cantilevered
        # at 29.5 into open air), widen inward into hull faces 2/6 so no bare pocket opens behind them, and carry
        # one clean longitudinal forged course on their visible faces (no choppy cross-cut ribs)
        for lip, z0, z1 in (('crown', 0.54, 0.79), ('sill', -0.55, -0.36)):
            vis = ((0, 1, 7) if side > 0 else (5, 6, 7)) if lip == 'crown' else ((1, 2, 3) if side > 0 else (3, 4, 5))
            lip_rings = ship.body(lip + suffix, [
                (s, side * (ship.dims(s)[0] - inset), w, z0, z1)
                for s, inset, w in (
                    (32.5, 0.75, 0.30), (34.0, 0.28, 0.72), (38, 0.28, 0.72),
                    (49, 0.28, 0.72), (56, 0.28, 0.72), (63, 0.28, 0.72),
                    (65.25, 0.28, 0.72), (66.2, 0.68, 0.30),
                )
            ])
            armour.append((lip + suffix, lip_rings, vis,
                           dict(bands=(), quarters=False, unit=0.58, max_courses=1, force_clinker=True)))
            if giant_scale and lip == 'crown':
                stations = (38.7, 52.) if side > 0 else (45.1, 59.4)
                for i, s in enumerate(stations):
                    _windows(ship, f'GAL{suffix}{i}', lip_rings, side, s, (i + side) % len(ROOMS), 'heavy_battery')

    trunk = ship.body('command_trunk', [(21, 0, 0.34, 0.65, 0.83), (27, 0, 0.88, 0.78, 1.03),
                                      (34, 0, 0.90, 0.85, 1.16), (43, 0, 0.52, 0.97, 1.20),
                                      (56, 0, 0.55, 1.02, 1.19), (65, 0, 0.34, 1.05, 1.13)])
    # issue 3155 (Ryan Dec 8 2026, plate runs must end flush): the command trunk is clad like the other masses, so the deck
    # courses end against forged plating, not against a bare clay spine
    armour.append(('command_trunk', trunk, (0, 1, 5, 6, 7), {}))
    if giant_scale:
        for side, suffix in ((1, 'P'), (-1, 'S')):
            _windows(ship, 'CMD' + suffix, trunk, side, 32, int(side > 0), 'command')
    else:
        ship.window_pair(32, 0.445, 1.10)
    K.spinal('LA', (ship.x(6.4) - 0.94, 0, 0.39), 1.14, r=0.205, depth=0.30,
             point=(0.51, 0.32, 0.81), slot='F', weapon='lance',
             inv='lance', note='Recessed Oath lance between two forged bow blades.')
    for side, suffix in ((1, 'P'), (-1, 'S')):
        for i, s in enumerate((35, 42, 49, 56, 63), 1):
            K.gun(f'B{suffix}{i}', (ship.x(s), side * (gallery_face(s) - 0.045), 0.10),
                  side * 90, barrels=1, cal=0.11, blen=0.76, normal=(0, side, 0),
                  slot=suffix, weapon='hbattery', size=0.91, inv='heavy_battery',
                  note='Long heavy sear barrel in a keyed, recessed flank collar.')
    ship.turret_pair('FL', 47, 1.35, 'flak', 2, 0.57, 0.051, 0.39, rise=0.07)
    cradle = ship.body('radiator_cradle', [
        (68, 0, 0.70, 1.00, 1.14), (69.2, 0, 1.18, 0.98, 1.19),
        (85.8, 0, 1.18, 0.85, 1.19), (87, 0, 0.77, 0.85, 1.13),
    ])
    for i, (s, h, prof) in enumerate(((69.5, 0.80, 0), (73, 1.00, 3), (77, 1.20, 2),
                                       (81, 1.00, 1), (85, 0.80, 0)), 1):
        ship.radiator(f'RAD{i}', s, 1.17, h, 0.56, prof, 0.38)
    for side, suffix in ((1, 'P'), (-1, 'S')):
        if giant_scale:
            for i, s in enumerate((73, 82.3)):
                _windows(ship, f'HEARTH{suffix}{i}', cradle, side, s, (i - side) % len(ROOMS), 'radiator')
        for i, s in enumerate((74.5, 80.4, 84.4), 1):
            x = ship.x(s)
            ship.brace(f'CRADLE{suffix}{i}', (x, side * 0.47, 1.159),
                       (x, side * 0.87, ship.dims(s)[1] - 0.029),
                       'The radiator cradle flange ties into the aft deck.')
    armour.append(('radiator_cradle', cradle, (1, 2, 5, 6, 7), dict(bands=())))
    belly = ship.body('lower_belt', [
        (22, 0, 0.59, -0.77, -0.60), (31, 0, 1.60, -0.99, -0.81),
        (45, 0, 2.17, -1.24, -1.05), (65, 0, 2.76, -1.34, -1.13),
        (79, 0, 2.31, -1.23, -1.03), (90, 0, 1.96, -1.08, -0.84),
    ])
    armour.append(('lower_belt', belly, (2, 3, 4, 5), {}))
    ship.engine_bank(1.53, 1.45, 1.24, -0.10)
    ship.fittings(20, 82, (14, 20, 25, 33, 40, 54, 67, 81, 90), (33, 81),
                  ((20, 0.26), (41, 0.78), (86, 0.83)), ((73, 1.55), (80, 1.55), (87, 1.55)),
                  rcs_aft_station=76)

    K.armour('Gallery belt', 0.32, 'Continuous gun wall and keyed lips, chamfered into the bow cheeks.')
    ship.inside_rooms(
        [
            ('lance_charge_racks', 'magazine', 13, 25, -0.39, 0.39, -0.25, 0.21),
            ('fire_control', 'bridge', 31, 64, -0.53, 0.53, 0.38, 0.74),
            ('gun_deck_hoist_fwd', 'machinery', 33, 48, -0.66, 0.66, -0.44, 0.32),
            ('gun_deck_hoist_aft', 'machinery', 49, 64, -0.66, 0.66, -0.44, 0.32),
            ('magazine_port', 'magazine', 33, 64, 0.75, 1.58, -0.45, 0.32),
            ('magazine_stbd', 'magazine', 33, 64, -1.58, -0.75, -0.45, 0.32),
            ('drive_feed', 'machinery', 70, 87, -0.58, 0.58, 0.31, 0.73),
            ('reactor', 'core', 70, 81, -0.96, 0.96, -0.77, 0.27),
            ('couplings', 'engroom', 82, 92, -1.41, 1.41, -0.48, 0.39),
        ],
        [(f'frame_{s}', s, 0.24) for s in (17, 27, 30, 35.5, 41, 47, 53, 59, 65.6, 68.8, 80, 92)],
        [('bow', 12, 27, -0.30, 0.42), ('fire_control', 30, 66, 0.37, 1.20),
         ('gun_deck', 30, 66, -0.48, 1.32), ('drive_deck', 69, 93, -0.61, 1.11)],
    )
    for ob in K.cin.objects:
        if ob.type == 'MESH':
            ob['wreck_skin_ratio'] = WRECK_SKIN_RATIO
    ship.transverse('B1', 28, 0.23, 'Stepped joint behind the lance buttress.')
    ship.transverse('B2', 67, 0.11, 'Curved aft magazine bulkhead.')
    ship.peel('B3', 31, 65, 0.67, 'Gun roof peels above the fixed casemates.')
    ship.peel('B4', 67.5, 87, 1.13, 'The cradle and radiator row shear above the reactor.')
    ship.staggered_breaches((
        ('prow', (5.749, 1.509, 0.075), (6.942, -1.288, 0.212)),
        ('mid', (-0.014, 2.022, -0.923), (-1.207, -2.044, -0.923)),
        ('eng', (-7.980, 2.306, -0.435), (-7.355, -2.404, 0.567)),
    ))
    K.point('core', 'hp_core', (ship.x(54), 0, -0.08))
    # issue 3155 run 3: clad vertical flank faces 4 and 13 on bow (10..31) and midship (31..67) as well as aft (67..94),
    # eliminating the bare bow-shoulder flank wall (26..32.5) and the bare flank behind BS5/BP5 (63..67)
    ship.skin_courses(((10, 31, (0, 2, 4, 6, 8, 9, 11, 13, 15, 17)),
                       (31, 67, (0, 2, 4, 6, 8, 9, 11, 13, 15, 17)),
                       (67, 94, (0, 2, 4, 6, 8, 9, 11, 13, 15, 17))))
    for i, (name, rings, faces, opts) in enumerate(armour):
        ship.plates(name, rings, faces, pitch=(0.23, 0.68), seed=61 + i, **opts)
    if giant_scale:
        K.change('Smaller, sparse plate rivets and clustered command, gun gallery and hearth windows.',
                 'Crew-sized openings behind forged brows give the battleship scale.')
    K.change('Dorsal heavy turrets replaced with ten fixed flank casemates.',
             'The weapon slots in the Godot tables govern the fittings.')
    K.change('Command trunk clad in forged scale like the other armour masses.',
             'Plate runs end flush against plating, never a bare spine (Ryan, Dec 8 2026).')
    K.change('Open split bow houses one recessed Oath lance.', 'The approved outline and forward slot both stay.')
    K.change('Longer flank barrels and level, axis-aligned flak at rest.', 'Make each gun read without changing its slot or arc.')
    K.change('Continuous gallery faces with a forged chamfer ahead of the first casemate.',
             'Seat all five square surrounds per flank at the same depth without moving their stations or turning the guns.')
    K.change('Long riveted strakes, sparse deck lights and open fin edges.', 'Match the Sunward surface and keep heat behind the iron fins.')


INV_NOTES = {}
