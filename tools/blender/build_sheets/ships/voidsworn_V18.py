"""Hearth V18_51-G, the Gate-leaning carrier with one cowled fin stack."""

import math

from mathutils import Vector
from voidsworn_capital import Capital

CODE = 'voidsworn_V18'
NAME = 'Hearth-class carrier (Sunward Crusade)'
KIT = 'voidsworn'
FACTION = 'Sunward Crusade (voidsworn)'
CLASS = 'Carrier'
LENGTH = 16.5
BEAUTY = 'docs/ship_pipeline/build_sheets/voidsworn_V18/concept_beauty.png'
GAME = 'data.js reliquary (Godot tables.json, Carrier)'

STATIONS = (
    (0, 0.50, 0.24, -0.20), (8, 1.31, 0.58, -0.43),
    (18, 2.17, 0.75, -0.67), (26, 2.75, 0.92, -0.84),
    (35, 3.03, 1.03, -1.04), (37.6, 3.08, 1.04, -1.06),
    (50, 3.14, 1.08, -1.09), (62.4, 3.22, 1.09, -1.12),
    (65, 3.22, 1.09, -1.13), (72, 2.87, 1.04, -1.06),
    (86, 2.25, 0.95, -0.96), (94, 1.83, 0.82, -0.81),
)


def flight_gallery(ship, side, suffix, plating):
    K = ship.K
    # This metal follows the continuous shoulder and sill of the hull loft.
    for label, b, t in (('header', 0.615, 0.835), ('sill', -0.68, -0.475)):
        rows = [(s, side * (ship.dims(s)[0] - 0.20), w, b, t)
                for s, w in ((34, 0.36), (37.6, 0.47), (50, 0.47), (62.4, 0.47), (66, 0.38))]
        name = label + suffix
        plating.append((name, ship.body(name, rows), (0, 1, 2, 3, 4, 5, 6, 7)))
    for i, (a, b) in enumerate(((34.4, 36.7), (63.4, 65.8)), 1):
        name = f'jamb_{suffix}{i}'
        rings = ship.body(name, [(a, side * (ship.dims(a)[0] - 0.23), 0.48, -0.61, 0.79),
                                 (b, side * (ship.dims(b)[0] - 0.46), 0.40, -0.61, 0.79)])
        plating.append((name, rings, (0, 1, 2, 3, 4, 5, 6, 7)))
    # Paired recessed guide runs stop at the jambs. Nothing crosses the lane.
    for i, s in enumerate((38, 44, 50, 56, 62), 1):
        lit = s in (38, 62)
        part = ship.HP.slit(0.21 if lit else 0.10, 0.115 if lit else 0.048, depth=0.032, fr=0.010, panes=1)
        if not lit:
            next(c for c in part.comps if c['name'] == 'glass0')['mat'] = 'dark'
        K._surface_part(f'GUIDE{suffix}{i}', part,
                        (ship.x(s), side * 2.70, -0.429), (0, 0, 1), (1, 0, 0), 'bay_guides',
                        'Recessed guide fitting in the sill', 'slit', 'designed',
                        'Lit lane endpoint.' if lit else 'Unlit sill detail.')
    d = Vector((math.sin(math.radians(10)), side * math.cos(math.radians(10)), 0))
    # The takeoff point is above the outer sill rather than floating in the
    # middle of the recess. The launch ray still points out of the open bay.
    p = (ship.x(50), side * 3.31, -0.39)
    K.point('bay', 'hp_bay_' + suffix, p, side='port' if side > 0 else 'stbd', dir=d)
    K.fitting('BAY' + suffix, 'Open flank hangar with one continuous flight floor', p,
              aim=(side * 80, 0), src='designed', note='Flight lane runs outboard and ten degrees forward.', kind='bay')
    K.fitdata.append(dict(id='BAY' + suffix, kind='bay',
                          apertures=[dict(pos=p, dir=tuple(d), r=0.31, length=2.5, cone=4, what='hangar exit')]))


def build(K):
    ship = Capital(K, STATIONS, 0.16, bay=True)
    ship.hull()
    plating = []
    for side, suffix in ((1, 'P'), (-1, 'S')):
        flight_gallery(ship, side, suffix, plating)
    fc = ship.body('flight_control', [(15, 0, 0.53, 0.56, 0.78), (19, 0, 0.76, 0.65, 0.90),
                                      (25, 0, 0.78, 0.80, 1.01), (29, 0, 0.50, 0.91, 1.02)])
    plating.append(('flight_control', fc, (0, 1, 5, 6, 7), {}))
    ship.window_pair(22, 0.383, 0.993)
    ship.turret_pair('DT', 29, 0.88, 'turret', 1, 0.54, 0.067, 0.36, rise=0.077)
    ship.turret_pair('FL', 51, 1.28, 'flak', 2, 0.53, 0.049, 0.31, pitch=4)
    cradle = ship.body('cowl_cradle', [(71.5, 0, 0.83, 0.98, 1.11),
                                       (73, 0, 1.75, 0.94, 1.14),
                                       (84, 0, 1.67, 0.86, 1.13),
                                       (85.5, 0, 0.95, 0.87, 1.08)])
    plating.append(('cowl_cradle', cradle, (0, 1, 5, 6, 7), dict(bands=())))
    for side, suffix in ((1, 'P'), (-1, 'S')):
        name = 'cowl_' + suffix
        cheek = ship.body(name, [(72, side * 0.54, 0.36, 1.06, 1.27),
                                 (74.5, side * 0.58, 0.45, 1.07, 1.72),
                                 (81.3, side * 0.58, 0.45, 1.06, 1.78),
                                 (85, side * 0.54, 0.36, 1.03, 1.30)])
        plating.append((name, cheek, (0, 1, 2, 6, 7)))
        for i, s in enumerate((75.5, 81.7)):
            x = ship.x(s)
            a, b = (x, side * 0.60, 1.43), (x, side * 0.73, 1.09)
            ship.brace(f'COWL{suffix}{i}', a, b, 'Joins the cheek lug to the cradle flange.')
    ship.radiator('RAD', 78, 1.12, 0.79, 1.20, 1, 0.33)
    belly = ship.body('flattened_belly_step', [(19, 0, 0.82, -0.72, -0.61), (28, 0, 1.45, -0.97, -0.80),
                                               (49, 0, 2.19, -1.20, -1.04), (67, 0, 2.23, -1.24, -1.06),
                                               (86, 0, 1.26, -1.04, -0.88)])
    plating.append(('flattened_belly_step', belly, (1, 2, 3, 4, 5), dict(unit=0.78, accent_mat=None)))
    ship.engine_bank(1.26, 1.20, 1.02, -0.13)
    ship.fittings(18, 76, (13, 22, 30, 34, 66, 78, 89), (34, 66),
                  ((23, 1.03), (42, 0.68), (88, 0.70)), ((74, 1.41), (84, 1.41)),
                  rcs_aft_station=90)

    K.armour('Bay jambs', 0.26, 'Stepped flight gallery framing seated on the shell loft.')
    ship.inside_rooms(
        [
            ('forward_store', 'hold', 11, 24, -0.47, 0.47, -0.22, 0.35),
            ('flight_control', 'bridge', 28, 35, -1.00, 1.00, -0.24, 0.58),
            ('central_tram', 'crew', 36, 64, -0.55, 0.55, -0.39, 0.47),
            ('port_fuel_runs', 'machinery', 39, 63, 0.61, 1.15, -0.35, 0.40),
            ('stbd_fuel_runs', 'machinery', 39, 63, -1.15, -0.61, -0.35, 0.40),
            ('drive_reactor', 'core', 73, 82, -0.80, 0.80, -0.72, 0.30),
            ('three_drives', 'engroom', 82.6, 93, -1.29, 1.29, -0.49, 0.42),
        ],
        [(f'frame_{s}', s, inset) for s, inset in
         ((20, 0.22), (25, 0.22), (27, 0.22), (34, 0.22), (41, 1.84),
          (53, 1.90), (66, 0.22), (68, 0.22), (70.5, 0.22), (82, 0.22), (92, 0.22))],
        [('bow', 13, 25, -0.28, 0.47), ('service', 34, 67, -0.69, 1.57),
         ('weapon_trays', 37, 65, 0.69, 1.10), ('drive_deck', 71, 92, -0.62, 1.13)],
    )
    ship.transverse('B1', 26, 0.17, 'Offset joint around the forward bay buttresses.')
    ship.transverse('B2', 69, -0.14, 'Keyed joint behind the rear bay jambs.')
    ship.peel('B3', 30, 67, 0.72, 'The gallery roof shears above the mouths.')
    ship.peel('B4', 71, 86, 1.02, 'Both cowl cheeks and the fin stack shear above the reactor.')
    ship.staggered_breaches((
        ('prow', (5.187, 2.211, 0.106), (4.249, -2.658, 0.070)),
        ('mid', (-1.437, 3.230, -0.538), (-0.499, -3.194, -0.538)),
        ('eng', (-4.998, 2.517, 0.079), (-5.936, -2.251, 0.079)),
    ))
    K.point('core', 'hp_core', (ship.x(51), 0, -0.12))
    ship.skin_courses(((4, 34, (0, 2, 4, 6, 8, 9, 11, 13, 15, 17)),
                       (34, 66, (0, 2, 6, 8, 9, 11, 15, 17)),
                       (66, 94, (0, 2, 4, 6, 8, 9, 11, 13, 15, 17))), unit=0.90, rivet_density=2.0)
    # Clad the recessed open hangar back walls, flight floors, and overhead ceilings in dark forged iron
    # (no gold trim inside the bay so the outer bronze lintel and amber approach lamps own the bay read).
    bay_st = (37.6, 50, 62.4)
    ship.plates('bay_wall', [ship.ring(s) for s in bay_st], (4, 13),
                pitch=(0.23, 0.68), seed=68, bands=(), quarters=False, force_clinker=True,
                unit=0.58, accent_mat=None)
    for side, suffix in ((1, 'P'), (-1, 'S')):
        for kind, is_roof, face_idx, seed_off in (('bay_floor', False, 7, 0), ('bay_roof', True, 3, 2)):
            rings = []
            for s in bay_st:
                w = ship.dims(s)[0]
                flank = w - 1.62
                y_in, y_out = flank + 0.04, w - 0.46
                z_a = (0.595 if is_roof else -0.455) + (0.025 if is_roof else -0.025) * ((y_in - flank) / 1.62)
                z_b = (0.595 if is_roof else -0.455) + (0.025 if is_roof else -0.025) * ((y_out - flank) / 1.62)
                dz = 0.12 if is_roof else -0.12
                c = 0.004
                if side > 0:
                    y_hi, z_hi, y_lo, z_lo = y_out, z_b, y_in, z_a
                else:
                    y_hi, z_hi, y_lo, z_lo = -y_in, z_a, -y_out, z_b
                if is_roof:
                    t_hi, t_lo, b_hi, b_lo = z_hi + dz, z_lo + dz, z_hi, z_lo
                else:
                    t_hi, t_lo, b_hi, b_lo = z_hi, z_lo, z_hi + dz, z_lo + dz
                yz = [(y_hi - c, t_hi), (y_hi, t_hi - c), (y_hi, b_hi + c), (y_hi - c, b_hi),
                      (y_lo + c, b_lo), (y_lo, b_lo + c), (y_lo, t_lo - c), (y_lo + c, t_lo)]
                rings.append([(ship.x(s), py, pz) for py, pz in yz])
            ship.plates(f'{kind}_{suffix}', rings, (face_idx,),
                        pitch=(0.23, 0.68), seed=85 + seed_off + (0 if side > 0 else 1),
                        bands=(), quarters=False, force_clinker=True, max_courses=2,
                        unit=0.58, accent_mat=None)
    for i, entry in enumerate(plating):
        name, rings, faces, *rest = entry
        opts = rest[0] if rest else {}
        ship.plates(name, rings, faces, pitch=(0.23, 0.68), seed=71 + i, **opts)
    K.change('Flattened belly step, flight control, cowl cradle, and open hangar bays clad in forged scale.',
             'Remove bare hull masses and scale Hearth courses proportionally to length so surface contrast matches Hammer (issue 2910).')
    K.change('The D hull carries the chosen G cowl over one slatted radiator.',
             'Leave the slot visibly open and keep one flight floor per side.')
    K.change('The deck carries two Sear turrets and two twin Spark flak mounts.',
             'The Godot rules require two distinct traversing weapon slots.')
    K.change('Long riveted strakes, sparse lane and deck lights, and open fin edges.',
             'Keep the bay, cowl and heat read without a field of bright specks.')


INV_NOTES = {}
