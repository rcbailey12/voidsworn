"""Section lofts and shared Sunward capital fittings for Hammer and Hearth."""

import math

from mathutils import Vector
import kit


class Capital:
    def __init__(self, K, stations, skin, bay=None):
        self.K = K
        self.HP = kit.HP
        for name, material in self.HP.MATS.items():
            kit.MATS.setdefault(name, material)
        self.stations = stations
        self.lo = stations[0][0]
        self.hi = stations[-1][0]
        self.skin = skin
        self.bay = bay
        self.code = K.code
        self.bodies = []   # (name, rings) of every armour mass, for covered()

    def x(self, station):
        return self.K.length * (0.5 - station / 100)

    def dims(self, station):
        d = min(self.hi, max(self.lo, station))
        for (a, *lo), (b, *hi) in zip(self.stations, self.stations[1:]):
            if a <= d <= b:
                t = (d - a) / (b - a)
                return tuple(u + t * (v - u) for u, v in zip(lo, hi))
        raise ValueError(f'{self.code}: station {station} outside the table')

    def half_ring(self, s):
        w, top, bottom = self.dims(s)
        upper = top * 0.56
        lower = bottom * 0.47
        flank = w
        if self.bay and 35 <= s <= 65:
            # The jambs slope inward. The flight deck, lintel and back wall are
            # continuous faces of the closed loft, not black cards on top of it.
            depth = min(1, (s - 35) / 2.6, (65 - s) / 2.6)
            flank = w - 1.62 * depth
            upper, lower = 0.62, -0.48
        return [
            (0, top), (w * 0.61, top), (w * 0.70, top * 0.91),
            (w, upper), (flank, upper - 0.025), (flank, lower + 0.025),
            (w, lower), (w * 0.70, bottom * 0.91), (w * 0.61, bottom), (0, bottom),
        ]

    def ring(self, s):
        h = self.half_ring(s)
        yz = h + [(-y, z) for y, z in reversed(h[1:-1])]
        return [(self.x(s), y, z) for y, z in yz]

    def face(self, s, side, index, t=0.5):
        ring = self.half_ring(s)
        a, b = ring[index:index + 2]
        p = Vector((self.x(s), side * (a[0] + t * (b[0] - a[0])), a[1] + t * (b[1] - a[1])))
        n = Vector((0, side * (a[1] - b[1]), b[0] - a[0])).normalized()
        return p, n

    def samples(self, lo, hi, pitch):
        n = math.ceil((self.x(lo) - self.x(hi)) / pitch)
        return sorted({lo + (hi - lo) * i / n for i in range(n + 1)} |
                      {s for s, *_ in self.stations if lo < s < hi})

    def hull(self):
        K = self.K
        K.hull_sections = [(self.x(s), w, w, b, t, w * 0.29, w * 0.29)
                           for s, w, t, b in self.stations]
        ob = K.loft_rings(self.code + '_hull', [self.ring(s) for s in self.samples(self.lo, self.hi, 0.18)], 'siron')
        skin = ob.modifiers.new('shell', 'SOLIDIFY')
        skin.thickness = self.skin
        skin.offset = -1
        K.mass('Faceted pressure hull', ob, 'forged iron over a dark liner')
        return ob

    def plates(self, label, rings, faces, pitch=(0.30, 0.72), closed=True, seed=1, bands=None,
               quarters='auto', max_courses=None, force_clinker=False, unit=None, accent_mat='sun_gold',
               **scale):
        K = self.K

        # issue 3155: the Vigil's approved forged scale (2851 r22) is the Sunward kit default; the capitals lay it from
        # their own rings at unit 0.78, cut round every fitting (keepouts)
        # issue 3155 (Ryan Dec 8 2026, Hammer pilot: "weird overlapping or jutting plates" at the bow): the cladding of the
        # hull, or of one mass, is cut where another armour mass sits on it, so no course runs on under a mass and pokes out
        # where the mass narrows; the course ends at the mass's side, flush against it
        # and the scale follows the mass it clads: a small mass (the bow blades, the crown and sill lips) takes proportionally
        # smaller lames and courses, so its forged run follows its own curve instead of a few hull-sized blocks stepping
        # along it (Ryan: "stacked boxes" at the bow)
        if unit is None:
            girth = max(max(abs(p[1] - q[1]) for p in r for q in r) + max(abs(p[2] - q[2]) for p in r for q in r) for r in rings)
            unit = 0.78 * min(1.0, max(0.5, girth / 4.0))
        acc, (rv, rf), laid = self.HP.forged_scale(
            rings, faces, pitch, (0.018, 0.040), {'siron': 4, 'siron2': 3},
            seed=seed, closed=closed, unit=unit, clear=K.plate_clear() + [self.covered(skip=label)], bands=bands,
            seats=K.plate_seats(), quarters=quarters, max_courses=max_courses, force_clinker=force_clinker,
            accent_mat=accent_mat, **scale,
        )
        for mat, (v, f) in acc.items():
            if v:
                K._obj(f'{self.code}_{label}_plates_{mat}', v, f, mat, grp='hull')
        if rv:
            K._obj(f'{self.code}_{label}_rivets', rv, rf, 'sworn', grp='hull')
        K.built.append(dict(id=label, kind='plate', type='plate', inv=[label],
                            shaped=True, detailed=laid > 0, subs=['slab', 'step', 'bevel', 'rivet']))

    def skin_courses(self, runs, **opts):
        for i, (lo, hi, faces) in enumerate(runs):
            # Break only at the loft stations. Short, uniform samples would turn
            # the kit's long strakes back into rows of small rectangular bumps.
            stations = [lo, *(s for s, *_ in self.stations if lo < s < hi), hi]
            self.plates(f'skin_{i}', [self.ring(s) for s in stations], faces, seed=31 + i, **opts)

    def body(self, name, rows, mat='siron2'):
        """Chamfered rectangular mass. Rows give station, centre y, width, bottom, top."""
        rings = []
        for s, y, w, b, t in rows:
            r = w / 2
            c = min(0.13, r * 0.37, (t - b) * 0.31)
            yz = [(r - c, t), (r, t - c), (r, b + c), (r - c, b),
                  (-r + c, b), (-r, b + c), (-r, t - c), (-r + c, t)]
            rings.append([(self.x(s), y + py, z) for py, z in yz])
        ob = self.K.loft_rings(f'{self.code}_{name}', rings, mat)
        self.K.mass(name, ob, 'keyed armour')
        self.bodies.append((name, rings))
        return rings

    def covered(self, skip=None, pad=0.01):
        """a clear-zone test for the forged cladding (parts.py _blocked takes a callable): is a hull point inside an armour
        mass's section (padded by pad), other than the mass named skip? Masses are chamfered boxes lofted along the ship,
        so each section is a convex polygon at that x."""
        boxes = []
        for name, rings in self.bodies:
            if name == skip:
                continue
            pts = [p for r in rings for p in r]
            lo = [min(p[i] for p in pts) - pad for i in range(3)]
            hi = [max(p[i] for p in pts) + pad for i in range(3)]
            rs = sorted(rings, key=lambda r: -r[0][0])
            boxes.append((lo, hi, rs))

        def section(rs, x):
            for a, b in zip(rs, rs[1:]):
                if a[0][0] >= x >= b[0][0]:
                    d = a[0][0] - b[0][0]
                    t = (a[0][0] - x) / d if d > 1e-9 else 0.
                    return [(pa[1] + (pb[1] - pa[1]) * t, pa[2] + (pb[2] - pa[2]) * t) for pa, pb in zip(a, b)]
            return None

        def inside(poly, y, z):
            n = len(poly)
            cy = sum(p[0] for p in poly) / n
            cz = sum(p[1] for p in poly) / n
            for i in range(n):
                (ay, az), (by, bz) = poly[i], poly[(i + 1) % n]
                ey, ez = by - ay, bz - az
                ln = math.hypot(ey, ez)
                if ln < 1e-9:
                    continue
                # outward normal of this edge (away from the centre of the convex section)
                ny, nz = ez / ln, -ey / ln
                if (cy - ay) * ny + (cz - az) * nz > 0:
                    ny, nz = -ny, -nz
                if (y - ay) * ny + (z - az) * nz > pad:
                    return False
            return True

        def zone(p):
            for lo, hi, rs in boxes:
                if not (lo[0] <= p[0] <= hi[0] and lo[1] <= p[1] <= hi[1] and lo[2] <= p[2] <= hi[2]):
                    continue
                poly = section(rs, p[0])
                if poly and inside(poly, p[1], p[2]):
                    return True
            return False
        return zone

    def engine_bank(self, offset, centre_diameter, outer_diameter, z):
        for i, y in enumerate((0, offset, -offset)):
            r = (centre_diameter if i == 0 else outer_diameter) / 2
            self.K.engine(f'E{i + 1}', (self.x(100) + 0.006, y, z), r, 1.28, bell=1,
                          body_r=r * 0.86, nose='flat', inv='engines',
                          note='Deep ember bell seated in the aft drive block.')

    def brace(self, fid, a, b, note):
        brace = self.K.cyl(fid, a, b, 0.074, 'sun_bronze', n=6, grp=fid)
        brace['part_kind'] = 'strut'
        brace['machine'] = 0
        self.K.features.append(dict(id=fid, kind='strut', what='Solid forged tie', count=1,
                                    pos=a, end=b, src='designed', note=note))

    def turret_pair(self, prefix, station, spacing, weapon, barrels, size, cal, blen, rise=0.04, pitch=0):
        top = self.dims(station)[1]
        for side, suffix in ((1, 'P'), (-1, 'S')):
            x, y = self.x(station), side * spacing
            r = 0.33 * size
            seat = self.K.cyl(f'{prefix}{suffix}_seat', (x, y, top - 0.18), (x, y, top + rise), r,
                              'siron2', r1=r * 0.90, n=12, grp='hull')
            self.K.mass(f'{prefix}{suffix} ring seat', seat, 'forged turret collar')
            self.K.gun(f'{prefix}{suffix}', (x, y, top + rise + 0.002), 0, pitch,
                       barrels=barrels, size=size, cal=cal, blen=blen, slot='T', weapon=weapon, inv=weapon)

    def window_pair(self, station, y, z):
        for side, suffix in ((1, 'P'), (-1, 'S')):
            self.K._surface_part('CMD' + suffix, self.HP.slit(0.43, 0.17, depth=0.10, fr=0.026, panes=1),
                                 (self.x(station), side * y, z), (0, side, 0), (0, 0, 1), 'command',
                                 'Worked-iron command slits', 'slit', 'designed', 'Inset flight or gun control windows.')

    def fittings(self, rcs_station, board_station, lamp_stations, lit_stations, hatches, vents, rcs_aft_station=None):
        K = self.K
        for side, suffix, side_name in ((1, 'P', 'port'), (-1, 'S', 'stbd')):
            p, n = self.face(rcs_station, side, 6, 0.46)
            # The nozzle looks forward from the bevel, not into the deck.
            direction = Vector((0.64, n.y * 0.77, n.z * 0.77)).normalized()
            tf = K.thruster('RCS' + suffix, p + n * 0.028, direction, r=0.22, inv='rcs')
            K.point('rcs', 'hp_rcs_' + suffix, p, side=side_name, dir=direction,
                    mouths=tf.get('mouths'), mouth_dir=tf.get('mouth_dir'), radius=tf.get('bore_radius'))
            if rcs_aft_station is not None:
                ap, an = self.face(rcs_aft_station, side, 6, 0.46)
                atf = K.thruster('RCSA' + suffix, ap + an * 0.028, an, r=0.22, inv='rcs')
                K.point('rcs', 'hp_rcs_aft_' + suffix, ap, side=side_name, dir=an,
                        mouths=atf.get('mouths'), mouth_dir=atf.get('mouth_dir'), radius=atf.get('bore_radius'))
            p, n = self.face(board_station, side, 4, 0.53)
            collar = K.cyl('board_collar_' + suffix, p - n * 0.08, p + n * 0.046,
                           0.24, 'siron2', r1=0.217, n=16, grp='hull')
            K.mass('Boarding collar ' + suffix, collar, 'keyed flank flange')
            K.hatch('BOARD' + suffix, p + n * 0.065, n, 0.37, 0.30, inv='boarding')
            K.point('board', 'hp_board_' + suffix, p, side=side_name, dir=n)
            for i, s in enumerate(lamp_stations, 1):
                p, n = self.face(s, side, 2, 0.19)
                lit = s in lit_stations
                part = self.HP.lamp(0.12 if lit else 0.055)
                if not lit:
                    next(c for c in part.comps if c['name'] == 'lens')['mat'] = 'dark'
                K._surface_part(f'L{i}{suffix}', part, p + n * 0.002, n, (1, 0, 0),
                                'running_lamps', 'Hooded deck fitting', 'lamp', 'designed',
                                'Frost running light.' if lit else 'Unlit inspection fitting.')
            for i, (s, y) in enumerate(hatches, 1):
                p = (self.x(s), side * y, self.dims(s)[1] + 0.026)
                K.hatch(f'H{i}{suffix}', p, (0, 0, 1), 0.24, 0.28, inv='service_hatches')
            for i, (s, y) in enumerate(vents, 1):
                p = (self.x(s), side * y, self.dims(s)[1])
                part = self.HP.vent(0.40, 0.19, slats=4)
                next(c for c in part.comps if c['name'] == 'back')['mat'] = 'dark'
                K._surface_part(f'V{i}{suffix}', part, p, (0, 0, 1), (1, 0, 0),
                                'heat_louvres', 'Unlit heat louvre', 'vent', 'designed',
                                'Dark recess behind the iron slats.', aperture=0.4)

    def radiator(self, fid, s, z, h, length, profile, width):
        part = self.HP.radiator(h, length, profile=profile, spread=width,
                                seed=profile, scale=0.56, glow='slats', open_fins=True)
        self.K.organ(fid, part, (self.x(s), 0, z), (0, 0, 1), fwd=(1, 0, 0),
                     what='Dark slatted radiator', kind='radiator', inv='radiator',
                     note='Separated iron fins with worked edge trim and a framed ember crown.')

    def transverse(self, name, s, bend, note):
        x = self.x(s)
        self.K.break_line(name, x, note,
                          path=[(x, 7), (x, 1.45), (x + bend, 1.04),
                                (x + bend, -1.04), (x, -1.45), (x, -7)])

    def peel(self, name, lo, hi, z, note):
        self.K.break_line(name, self.x((lo + hi) / 2), note, kind='long',
                          path=[(self.x(lo), z), (self.x((lo + hi) / 2), z), (self.x(hi), z)])

    def inside_rooms(self, rooms, frames, decks):
        K = self.K
        for name, kind, lo, hi, y0, y1, z0, z1 in rooms:
            K.room(name, kind, self.x(hi), self.x(lo), y0, y1, z0, z1)
        for name, s, inset in frames:
            if inset > 0.4:
                x = self.x(s)
                w, t, b = self.dims(s)
                K.box('in_bh_' + name, x - 0.065, x + 0.065, -w + inset, w - inset,
                      b + 0.17, t - 0.20, 'frame', inside=True, ch=0.09)
                K.inside.append(dict(kind='bulkhead', name=name, x=x))
            else:
                K.bulkhead(name, self.x(s), inset=inset, t=0.13)
        for name, lo, hi, z, width in decks:
            K.deck_box(name, z, self.x(hi), self.x(lo), width, t=0.11)
        K.armour('Pressure skin', self.skin, 'Closed iron skin and dark liner.')

    def staggered_breaches(self, pairs):
        # The exporter keeps anchors apart along the side profile as well as
        # away from fittings. Use measured armour lands, not mirrored guesses.
        for i, (section, port, starboard) in enumerate(pairs, 1):
            for suffix, side, p in (('P', 'port', port), ('S', 'stbd', starboard)):
                self.K.point('breach', f'hp_breach_{i}{suffix}', p, side=side, section=section)
