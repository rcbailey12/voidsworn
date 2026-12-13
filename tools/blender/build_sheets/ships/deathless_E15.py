"""The approved E15-E Gatehouse, built in Blender's +X bow, +Y port, +Z up frame."""

import math
from typing import NamedTuple

CODE = 'deathless_E15'
NAME = 'Eclipse Totality, Gatehouse'
FACTION = 'Eclipse (deathless)'
CLASS = 'Battleship'
LENGTH = 21.0
# The sheet loader still recognizes the old label, but reads Godot's table.
GAME = 'data.js d_totality (Godot tables.json, Battleship length 21)'
KIT = 'eclipse'
BEAUTY = 'docs/shots/issue-1423-codex/E15-E_full.png'
CONCEPT_SHEET = BEAUTY
CONCEPT_VIEWS = dict(top=dict(box=(235, 87, 1300, 445), flip=True),
                     side=dict(box=(235, 455, 1300, 654), flip=True))
SHEET = dict(version=8, round='Gatehouse pilot r20', date='2026-12-08', blend='recipe stage 4')

TAU = 2 * math.pi
# Issue 3830 (Ryan Dec 13 2026 15:06/15:07 UTC: "isn't gatehouse supposed to have the cowl centered? Right now it's offset";
# "It looks like it's shifted to the left when you look top down"): the approved concept's guard is symmetric about the
# centreline from above and canted only fore and aft (guard()'s s term). The old 24 degree roll about the ship's long axis
# (CANT) threw the whole hoop to port in plan; it is gone, so the hoop, its barbettes and its roots mirror port to starboard.
HOOP_DROP = .30     # run 10: 1.62 pressed the aft crown onto the spine


def x(s):
    return LENGTH / 2 - s


def courses(seams, base, closed=False):
    """Sample positions along one direction of a skin: an even base grid plus each cut's mouth and floor.
    seams: (centre, half width, depth) in the same 0..1 units. Returns [(u, depth, floored)]; a long band
    is only crossed by the few cuts the sheet names, never by a uniform tiled grid."""
    def cut(u):
        best, floor = 0.0, False
        for c, hw, depth in seams:
            d = abs(u - c)
            if closed:
                d = min(d, 1 - d)
            if d < hw:
                k = min(1.0, (hw - d) / (hw * .45))
                best = max(best, depth * k)
                floor = floor or (k >= .999 and depth > 0)
        return best, floor

    us = {round(i / base, 6) for i in range(base + (0 if closed else 1))}
    for c, hw, _ in seams:
        for d in (-hw, -hw * .55, hw * .55, hw):        # run 11: mouth and floor edges only (R224 budget)
            u = c + d
            us.add(round(u % 1 if closed else min(1, max(0, u)), 6))
    if closed:
        us.discard(1.0)
    return [(u,) + cut(u) for u in sorted(us)]


def region(u, seams):
    """Which long band a position lies in: counted across the band seams (depth over the etch depth)."""
    return sum(1 for c, hw, depth in seams if depth > ETCH and c < u)


def finish_faces(ob, rows, cols, mats, floor_rows, floor_cols, band_of, closed_rows=False, cut_rows=None, cut_cols=None,
                 floor_at=None, pocket_zone=None):
    """Plates take their band's coat; the floor of a cut is the dark recess and its two cut walls are bare honed
    steel, so each seam reads as a thin lit line beside a dark one, carried only by the cut's own faces."""
    from kit import mat

    slots = {}
    for m in list(mats) + ['dark', 'steel'] + (['sglass'] if pocket_zone else []):
        if m not in slots:
            slots[m] = len(ob.data.materials)
            ob.data.materials.append(mat(m))
    def shoulder(i, i1, j, j1):
        # A face on a cut's sloped wall: one edge on the plate, the other down in the cut.
        for cuts, a, b in ((cut_rows, i, i1), (cut_cols, j, j1)):
            if cuts and (cuts[a] > 0) != (cuts[b] > 0) or cuts and cuts[a] > 0 and cuts[b] > 0 and cuts[a] != cuts[b]:
                return True
        return False

    n = len(cols)
    count = (len(rows) if closed_rows else len(rows) - 1) * n
    for f, face in enumerate(ob.data.polygons):
        if f >= count:
            break  # end caps
        i, j = divmod(f, n)
        i1, j1 = (i + 1) % len(rows), (j + 1) % n
        floored = (floor_rows[i] and floor_rows[i1]) or (floor_cols[j] and floor_cols[j1]) or (
            floor_at is not None and all(floor_at(a, c) for a in (i, i1) for c in (j, j1)))
        zone = pocket_zone(i, i1, j, j1) if pocket_zone else None
        if zone:
            face.material_index = slots[zone]
        elif floored:
            face.material_index = slots['dark']
        elif SHOULDER and shoulder(i, i1, j, j1):
            face.material_index = slots['steel']
        else:
            face.material_index = slots[mats[band_of(i, j) % len(mats)]]


def closed_loft(K, name, rings, material, inside=False):
    """One welded ring, with no cap or duplicated seam at the end of the sweep."""
    n = len(rings[0])
    vertices = [p for section in rings for p in section]
    faces = [(i*n+j, i*n+(j+1)%n, ((i+1)%len(rings))*n+(j+1)%n, ((i+1)%len(rings))*n+j)
             for i in range(len(rings)) for j in range(n)]
    return K._obj(name, vertices, faces, material, inside=inside, smooth=True)


def crisp(ob, angle=38):
    """Hard machined edges: smooth faces, but creases past the angle stay sharp."""
    for face in ob.data.polygons:
        face.use_smooth = True
    ob.data.set_sharp_from_angle(angle=math.radians(angle))


def frame(ob, along, around):
    """Run 11: the part's own frame for the Eclipse finish (kits/eclipse/stack.py frame_finish): a point attribute
    ps_frame = (distance along the part, distance around it, 1), in ship lengths, so the brushed grain follows the
    part's length instead of world X."""
    me = ob.data
    if len(along) != len(me.vertices):
        raise ValueError('%s: ps_frame has %d values for %d vertices' % (ob.name, len(along), len(me.vertices)))
    a = me.attributes.get('ps_frame') or me.attributes.new('ps_frame', 'FLOAT_VECTOR', 'POINT')
    flat = []
    for u, v in zip(along, around):
        flat += [u / LENGTH, v / LENGTH, 1.0]
    me.attributes['ps_frame'].data.foreach_set('vector', flat)


def ring_frame(rings, along, mirror=None):
    """along and around values for loft rings: along is given per ring; around is the share of the way round each ring
    (so a line of constant around follows the skin's own iso-lines and converges with the shape, never wanders across it)
    times the skin's mean girth, measured from the ring's mirror line (share mirror, 0 to 1) both ways, so port and
    starboard match."""
    shares, girth = [], []
    for ring in rings:
        n = len(ring)
        cum = [0.0]
        for j in range(1, n + 1):
            cum.append(cum[-1] + math.dist(ring[j - 1], ring[j % n]))
        per = cum[-1] or 1.0
        girth.append(per)
        shares.append([c / per for c in cum[:n]])
    mean = sum(girth) / len(girth)
    A, R = [], []
    for row, u in zip(shares, along):
        for f in row:
            if mirror is not None:
                f = abs(f - mirror)
                f = min(f, 1 - f)
            A.append(u)
            R.append(f * mean)
    return A, R


# Cut sizes in ship-scale units (the skins' own 0..1 coordinates are converted per skin).
SHOULDER = False
ETCH = .020        # a thin etched seam: shallow, two texels wide on the 1024 atlas
BAND = .045        # a recessed machined band: the darker course between plates
# Run 17 (Neon #3162: the 0.009 covers vanished at cam 26): a service cover sits in a real groove and a step below its band
COVER_GROOVE = .036
COVER_FACE = .016


def cut_relief(ob, depths):
    """Carry the machined surface's cut profile into its detail normal bake."""
    a = ob.data.attributes.new('ps_panel_cut', 'FLOAT', 'POINT')
    a.data.foreach_set('value', [min(d / BAND, 1.0) for d in depths])


def guard(theta, across, inset=0):
    """A canted bow section swept fore and aft into an oval in plan, not a tilted planar washer."""
    c, h = math.cos(theta), math.sin(theta)
    y, z = (2.62 - inset) * c, (1.77 - inset) * h
    s = 10.625 + 3.36 * h + across * (1.32 + .09 * h * h)
    # Run 11: the aft crown no longer drops onto the spine; the hoop stands free with an air gap all round.
    aft = max(0, (h-.44)/.56)
    drop = HOOP_DROP * aft * aft * (3-2*aft)
    crown = .30 * math.exp(-((h-.47)/.32)**2)
    return x(s), y, .36 + z + crown - drop


def drive(theta, across, inset=0):
    # Issue 3830 (Neon look_3245_colab_1213: "a separate slanted hoop wraps the stern"): the collar's height came down from 1.25
    # to 0.90 so its inner face lies on the twin bells and the aft spine instead of standing 0.3 to 0.5 off them; the slant
    # term is scaled to keep the approved fore and aft lean.
    y = (2.16 - inset) * math.cos(theta)
    z = (.90 - inset) * math.sin(theta)
    return x(18.35 + .69*z + .325*across), y, z


def band(K, name, point, cross_seams, along_seams, depth, mats, wrap_base=120, bevel=0.0, across_scale=1.32, shear=0.0,
         step=0.0, pockets=(), fairings=()):
    """A closed machined band (guard hoop, drive collar): long plates around the loop, crossed by a few named
    seams, with etched lines and recessed edge courses running along it. Its back face is the plain liner.
    bevel (run 13): a rounded chamfer of that size on the band's four long corners (both side walls, face and liner),
    four stations a quarter turn apart, so the key light rolls round the edge instead of filling a flat side wall
    (the white tab behind TS on the hoop). across_scale converts a ship-scale size to the band's across.
    shear (run 17, Neon #3162: the concept's hoop has canted armour breaks across the band, not seams square to it): the cross
    seams lean by this share of a turn from one edge of the band to the other, so each plate break runs diagonally across it.
    step (run 17): every second plate sits this far below its neighbours, a real armour step at each break."""
    wrap = courses(list(cross_seams) + pocket_samples(pockets, 0) + fairing_samples(fairings, 0), wrap_base, closed=True)
    rails = courses(list(along_seams) + pocket_samples(pockets, 1) + fairing_samples(fairings, 1), 10)
    # the band's cross-section: (across 0..1, inset, on a course floor, cut depth); face first, then the liner back
    face = [(u, cut, fl, cut) for u, cut, fl in rails]
    root = [(u, depth, False, 0) for u, _, _ in reversed(rails)]
    if bevel:
        du = bevel / (2 * across_scale)
        quarter = [math.radians(a) for a in (0, 30, 60, 90)]
        inner = lambda u: du + 1e-4 < u < 1 - du - 1e-4
        face = ([(du * (1 - math.sin(a)), bevel * (1 - math.cos(a)), False, 0) for a in reversed(quarter)]
                + [r for r in face if inner(r[0])]
                + [(1 - du * (1 - math.sin(a)), bevel * (1 - math.cos(a)), False, 0) for a in quarter])
        root = ([(1 - du * (1 - math.sin(a)), depth - bevel * (1 - math.cos(a)), False, 0) for a in reversed(quarter)]
                + [r for r in root if inner(r[0])]
                + [(du * (1 - math.sin(a)), depth - bevel * (1 - math.cos(a)), False, 0) for a in quarter])
    profile = face + root
    nf, npf = len(face), len(profile)
    segments, relief = [], []
    for t, cut_t, _ in wrap:
        low = step if region(t, cross_seams) % 2 else 0.0
        section = []
        for k, (u, ins, _, _) in enumerate(profile):
            cut = max(cut_t, pocket_depth(pockets, t, u)) if k < nf else 0.0
            inset = max(cut, ins, low) - barbette_height(fairings, t, u) if k < nf else ins
            section.append(point(TAU * (t + shear * (u - .5)), 2*u-1, inset))
            relief.append(cut)
        segments.append(section)
    ob = closed_loft(K, name, segments, mats[0])
    cut_relief(ob, relief)
    # along the band = round its own loop; around = across the band
    loop = 0.0
    mids = [seg[nf // 2] for seg in segments]
    for a_, b_ in zip(mids, mids[1:] + mids[:1]):
        loop += math.dist(a_, b_)
    width = math.dist(segments[0][0], segments[0][nf - 1])
    frame(ob, [t * loop for t, _, _ in wrap for _ in range(npf)],
          [r[0] * width for _ in wrap for r in profile])
    finish_faces(ob, wrap, list(range(npf)), mats, [f for _, _, f in wrap], [r[2] for r in profile],
                 lambda i, j: region(wrap[i][0], cross_seams) if j < nf - 1 else 0, closed_rows=True,
                 cut_rows=[d for _, d, _ in wrap], cut_cols=[r[3] for r in profile],
                 pocket_zone=(lambda i, i1, j, j1: pocket_material(
                     pockets, (wrap[i][0], wrap[i1][0]), (profile[j][0], profile[j1][0])) if j1 < nf and j < nf else None)
                 if pockets else None)
    crisp(ob)
    K.mass(name, ob, 'dark gunmetal machined band, long plates, etched seams' + (', rounded edges' if bevel else ''))
    K.mark(name, 'ring', ['closed liner', 'recessed seams', 'band edges'])
    return ob


# Run 12: the hoop's corona lines sit in its two recessed edge courses (u .07 and .93, half width .035, floor within .55 of
# that). Half width of the lit line across the band (in the band's 0..1 across), its seat above the course floor and its height.
CORONA_COURSES = (.07, .93)
CORONA_HALF = .020     # run 15: wider again (Neon on pc-out-1423r14: .014 still broke into dots at cam 170); the edge courses widen
                       # to CORONA_COURSE so the line still sits on their flat floor (the floor spans .55 of a course's half width)
CORONA_COURSE = .038
# Run 13 (Neon on pc-out-1423r12: the rim lines still read as near-white tape): the hoop's lines carry a share of the
# ship's corona light (kits/eclipse/stack.py glow_vertex reads the object's corona_gain), a thin warm-violet line.
HOOP_CORONA_GAIN = .70
LIP_CORONA_GAIN = .55
HOOP_BEVEL = .08
CORONA_SEAT = .003
CORONA_T = .030


def seated_corona(K, cross_seams, pockets, fairings, wrap_base=88):
    """One closed corona ring per edge course: four vertices per hoop station (base left, base right, top right, top left, as
    kit.strip writes them for the glow bake), on exactly the stations of the band's own wrap. guard() is affine in (across,
    inset) at each station, so the ring's base stays CORONA_SEAT above the flat course floor everywhere and its lit top stays
    BAND - CORONA_SEAT - CORONA_T (a hair) below the plate face: inside the groove, never through a plate."""
    wrap = courses(list(cross_seams) + pocket_samples(pockets, 0) + fairing_samples(fairings, 0), wrap_base, closed=True)
    for u, tag in zip(CORONA_COURSES, ('fore', 'aft')):
        lo, hi = 2 * (u - CORONA_HALF) - 1, 2 * (u + CORONA_HALF) - 1
        base, top = BAND - CORONA_SEAT, BAND - CORONA_SEAT - CORONA_T
        V = []
        for t, _, _ in wrap:
            tl = TAU * (t + HOOP_SHEAR * lo / 2)
            tr = TAU * (t + HOOP_SHEAR * hi / 2)
            V += [guard(tl, lo, base), guard(tr, hi, base), guard(tr, hi, top), guard(tl, lo, top)]
        n = len(wrap)
        F = [(i * 4 + j, i * 4 + (j + 1) % 4, ((i + 1) % n) * 4 + (j + 1) % 4, ((i + 1) % n) * 4 + j)
             for i in range(n) for j in range(4)]
        ob = K._obj('E15_corona_hoop_' + tag, V, F, 'corona')
        ob['corona_gain'] = HOOP_CORONA_GAIN


def blend(stations, s):
    """Interpolate the approved stations without moving the extrema."""
    for a, b in zip(stations, stations[1:]):
        if s <= b[0]:
            u = max(0, (s-a[0]) / (b[0]-a[0]))
            return tuple(p + (q-p)*u for p, q in zip(a[1:], b[1:]))
    return stations[-1][1:]


# Half-beam, lower and upper heights, and the mandible's centre offset where present.
SPINE = [(2.5, .43, -.42, .43), (3.2, .66, -.59, .55), (5, 1.20, -.69, .67),
         (7, 1.34, -.76, .83), (8.4, 1.05, -.80, .93), (10.6, 1.05, -.82, .75),
         (12.6, 1.21, -.85, .79), (14.7, 1.25, -.84, .75), (16.2, 1.31, -.79, .79),
         (17.6, 1.45, -.83, .76), (18.8, 1.68, -.72, .70), (19.7, .91, -.48, .47)]
# Run 11: the jaw's gap (last column) closes to a hair forward of the root, so each mandible reads as one blade with a
# parting line; the height takes up the closed gap so the outline is kept. It opens only round the Corona lens.
BOW = [(0, .03, .05, .86, .004), (.45, .24, .15, .92, .004), (1.3, .58, .25, 1.06, .04),
       (2.4, 1.00, .27, 1.22, .27), (3.3, 1.01, .32, 1.30, .22), (4.5, .97, .34, 1.38, .12),
       (5.9, .75, .32, 1.30, .03), (7, .36, .20, 1.19, .025)]


# Run 17 (Neon #3162, gatehouse_exterior_material_1207.md): the value ladder is carried by the plates themselves. Each change of
# coat sits at a real cut, so the tiers read as separate machined plates, never as paint laid over one shape.
def spine_tier(u, t):
    """('shade2', 'shade', 'violet'): the deck between the deck-edge courses is the lighter dusk violet, the flanks above the
    waterline courses deep satin violet, the belly below them the near-black heat shield (mirrored t to 0.5 - t)."""
    if spine_u(16.27) - 1e-6 <= u < spine_u(16.55) - 1e-6 or .16 < t < .34:
        return 2
    return 0 if t < .5 else 1


def blade_tier(u, t):
    """('shade2', 'violet', 'shade') on an upper blade: the crown cap between the cheek ledges alternates dusk violet and deep
    satin violet across the three transverse breaks (tip, emitter bay, root shroud); the outer cheeks are satin violet and the
    inner jaw face the near-black heat shield."""
    if .12 < t < .38:
        k = sum(1 for c in (1.6, 3.8, 5.6) if c / 7.0 < u)
        return 1 if k % 2 == 0 else 0
    return 0 if t < .5 else 2


def sole_tier(u, t):
    """Issue 3830 (Neon look_3245_colab_1213: the cones read as smooth featureless clay from below): the lower blade carries
    the same three transverse breaks, keel cap ledges and covers as the upper one; its keel cap alternates deep satin violet
    and the near-black heat shield plate by plate, the rest stays heat shield."""
    if .12 < t < .38:
        k = sum(1 for c in (1.6, 3.8, 5.6) if c / 7.0 < u)
        return 1 if k % 2 == 0 else 2
    return 2


# Eight canted breaks round the hoop, mirrored port to starboard (t to 0.5 - t), none on the mirror line, so the plates pair.
HOOP_BREAKS = (.05, .17, .33, .45, .55, .67, .83, .95)
HOOP_SHEAR = .05       # a break leans this share of a turn from one edge of the band to the other
HOOP_STEP = .012       # every second plate a real step below its neighbours
SPINE_LENGTH = SPINE[-1][0] - SPINE[0][0]


class Pocket(NamedTuple):
    centre: tuple
    span: tuple
    depth: float
    glass: bool = True

    def radius(self, u, v):
        return max(abs(u - self.centre[0]) / self.span[0], abs(v - self.centre[1]) / self.span[1])


def pocket_samples(pockets, axis):
    # courses() inserts the mouth at span and the floor at .55 * span.
    return [(p.centre[axis], p.span[axis], 0) for p in pockets]


def pocket_depth(pockets, u, v):
    return max((p.depth * min(1.0, max(0.0, (1 - p.radius(u, v)) / .45)) for p in pockets), default=0.0)


def pocket_material(pockets, us, vs):
    for p in pockets:
        if all(p.radius(u, v) < .551 for u in us for v in vs):
            return 'sglass' if p.glass else 'dark'
        if p.radius(sum(us) / 2, sum(vs) / 2) < .95:
            return 'dark'
    return None


def spine_u(s):
    return (s - SPINE[0][0]) / SPINE_LENGTH


HOOP_PORTS = tuple(Pocket(((t + d) % 1, .5), (.008, .060), .081)
                   for t in (0, .5) for d in (-.0315, -.0105, .0105, .0315))
BRIDGE_PORTS = tuple(Pocket((spine_u(s), t), (.21 / SPINE_LENGTH, .023), .085)
                     for t in (.093, .407) for s in (6.4, 7.05, 7.75, 8.45, 9.12))
ARCHIVE_SLITS = tuple(Pocket((spine_u(13.64), t), (2.24 / SPINE_LENGTH, .014), .050, False)
                      for t in (.122, .378))
ARCHIVE_BAFFLES = tuple(Pocket((spine_u(12.9), t), (.28 / SPINE_LENGTH, .028), .108, False)
                        for t in (.926, .574))
# Issue 3830: with the hoop centred, the two null cannons sit as a mirrored pair on the hoop's upper flanks, as in the concept's
# plan view (port at 43 degrees round the hoop, starboard its mirror), each on the same teardrop barbette.
TURRET_THETA = .75
TURRETS = (('P', TURRET_THETA, .10), ('S', math.pi - TURRET_THETA, .10))
BARBETTES = tuple((theta / TAU - HOOP_SHEAR * (.355 - .5), .355, height) for _, theta, height in TURRETS)


def fairing_samples(fairings, axis):
    return [(f[axis] + d, 0, 0) for f in fairings
            for d in ((-.026, -.019, -.010, 0, .010, .019, .026) if axis == 0
                      else (-.16, -.10, -.05, 0, .06, .14, .225))]


def barbette_height(fairings, t, u):
    # Teardrop footprint, with a longer after shoulder. The C1 falloff is part of the hoop mesh, not an added disc.
    height = 0.0
    for t0, u0, h in fairings:
        du = (u - u0) / (.16 if u < u0 else .225)
        dt = (t - t0) / (.026 * (1 - .30 * max(du, 0))) if abs(du) < 1 else 0
        height = max(height, h * max(0.0, 1 - du * du - dt * dt)**2)
    return height


def _out_normal(point, *args):
    """The outward normal of a skin at a point given by point(..., inset): the inset direction reversed."""
    import mathutils
    a = mathutils.Vector(point(*args, 0.0))
    b = mathutils.Vector(point(*args, .01))
    return tuple((a - b).normalized())


def disc_frame(ob, p0, p1):
    """ps_frame on a turned part (a blister): along its axis and round it, so it takes the part-frame finish, not the
    world-X lattice."""
    import mathutils
    a, b = mathutils.Vector(p0), mathutils.Vector(p1)
    ax = (b - a).normalized()
    u = ax.orthogonal().normalized()
    w = ax.cross(u)
    along, around = [], []
    for v in ob.data.vertices:
        d = ob.matrix_world @ v.co - a
        r = (d - ax * d.dot(ax)).length
        along.append(d.dot(ax) + 10.0)
        around.append(abs(math.atan2(d.dot(w), d.dot(u))) * max(r, .05))
    frame(ob, along, around)


def hoop_surface(t, u, depth):
    return guard(TAU * (t + HOOP_SHEAR * (u - .5)), 2*u - 1, depth)


def pocket_lights(K, name, pockets, surface, width, gain, rim, samples=3):
    """A pane follows its own machined floor. Dark shoulders and smoked glass remain visible on all sides."""
    for i, p in enumerate(pockets):
        u, v = p.centre
        pts, normals = [], []
        for j in range(samples):
            uj = u + .49 * p.span[0] * (2 * j / (samples - 1) - 1)
            pts.append(surface(uj, v, p.depth - .003))
            normals.append(_out_normal(surface, uj, v))
        ob = K.strip('E15_%s%d' % (name, i), pts, w=width, t=.006, normals=normals)
        ob['corona_gain'] = gain
        if rim:
            ob['rim_port'] = True


def forward_spine_collar(K):
    """Forward collar. The aft collar is lofted into the spine so it meets the Archive fairing without a gap."""
    profile = ((-.13, .02), (-.09, -.10), (.09, -.10), (.13, .02))
    rings, along = [], []
    for ds, cut in profile:
        s = 9.4 + ds
        data = blend(SPINE, s)
        rings.append([spine_skin(s, data, TAU * j / 64, cut) for j in range(64)])
        along.append(s)
    ob = closed_loft(K, 'Spine collar 0', rings, 'violet')
    fa, fr = ring_frame(rings, along, mirror=.25)
    frame(ob, fa, fr)
    crisp(ob)
    K.mass('Spine collar 0', ob, 'dusk violet machined frame collar, bevelled')


def cover_cut(u, t, covers):
    """An inset service cover: a rectangle sunk a little below its band, outlined by an etched groove.
    covers: (u0, u1, t0, t1, hw_u, hw_t). Returns (depth, on the groove floor)."""
    best, floor = 0.0, False
    for u0, u1, t0, t1, hu, ht in covers:
        dx = max(u0 - u, 0, u - u1) / hu
        dy = max(t0 - t, 0, t - t1) / ht
        if dx or dy:
            d = max(dx, dy)
            inside = False
        else:
            d = min((u - u0) / hu, (u1 - u) / hu, (t - t0) / ht, (t1 - t) / ht)
            inside = True
        k = min(1.0, max(0.0, (1 - d) / .45))
        depth = COVER_GROOVE * k
        if inside and d >= 1:
            depth = COVER_FACE          # the cover's own face, a step below the band
        if depth > best:
            best = depth
        floor = floor or k >= .999
    return best, floor


def skin(K, name, stations, layout, seams, shell, mats, cheek=False, base=(64, 64), covers=(), mirror=None, band_of=None,
         pockets=(), stations_u=()):
    """Long machined plates that follow the hull's length and curves: a few transverse seams, longitudinal
    band courses around it, thin etched lines and a few inset covers. seams = (along, around), each
    [(centre, half width, depth)]; covers as cover_cut."""
    a, b = stations[0][0], stations[-1][0]
    # The covers' edges join the sampling (depth 0 adds points, never a cut of its own).
    along = courses(list(seams[0]) + [(v, c[4], 0) for c in covers for v in c[:2]]
                    + pocket_samples(pockets, 0) + [(u, 0, 0) for u in stations_u], base[0])
    around = courses(list(seams[1]) + [(v, c[5], 0) for c in covers for v in c[2:4]]
                     + pocket_samples(pockets, 1), base[1], closed=True)
    rings, floors, relief = [], [], []
    for u, cut_u, _ in along:
        s = a + (b - a)*u
        data = blend(stations, s)
        fade = min(1, (s + .20)/.90) if cheek else 1
        ring, row = [], []
        for t, cut_t, _ in around:
            cover, on_floor = cover_cut(u, t, covers)
            depth = fade * max(cut_u, cut_t, cover, pocket_depth(pockets, u, t))
            ring.append(layout(s, data, TAU * t, depth))
            relief.append(depth)
            row.append(on_floor)
        rings.append(ring)
        floors.append(row)
    ob = K.loft_rings(name, rings, mats[0])
    cut_relief(ob, relief)
    fa, fr = ring_frame(rings, [a + (b - a) * u for u, _, _ in along], mirror=mirror)
    frame(ob, fa, fr)
    # run 17: a skin may choose each plate's coat by both directions (band_of(along u, around t)), so a blade's transverse
    # breaks separate its tip, emitter bay and root shroud into plates of different tiers
    pick = (lambda i, j: band_of(along[i][0], around[j][0])) if band_of else (lambda i, j: region(around[j][0], seams[1]))
    finish_faces(ob, along, around, mats, [f for _, _, f in along], [f for _, _, f in around],
                 pick, cut_rows=[d for _, d, _ in along],
                 cut_cols=[d for _, d, _ in around], floor_at=lambda i, j: floors[i][j],
                 pocket_zone=(lambda i, i1, j, j1: pocket_material(
                     pockets, (along[i][0], along[i1][0]), (around[j][0], around[j1][0]))) if pockets else None)
    crisp(ob)
    if cheek:
        # A constant normal offset folds the thin tips through themselves.
        # Taper the liner with the cheek's real local section instead.
        liner = []
        for i in range(1, 34):
            s = a + (b-a)*i/34
            width, height, centre, gap = data = blend(stations, s)
            depth = min(shell, width*.55, height*.60)
            liner.append([layout(s, data, t*TAU/32, depth) for t in range(32)])
        lob = K.loft_rings(name + ' liner', liner, 'shade')   # the jaw's inner wall is coated plate too
        fa, fr = ring_frame(liner, [a + (b - a) * i / 34 for i in range(1, 34)])
        frame(lob, fa, fr)
    else:
        mod = ob.modifiers.new('skin', 'SOLIDIFY')
        mod.thickness, mod.offset = shell, -1
    K.mass(name, ob, mats[0] + ' machined plate, long bands, etched seams')
    return ob


def spine_skin(s, data, t, cut):
    w, low, high = data
    c, h = math.cos(t), math.sin(t)
    return x(s), math.copysign(abs(c)**.72, c) * max(.01, w-cut), (
        (high+low)/2 + math.copysign(abs(h)**.78, h)*max(.01, (high-low)/2-cut))


def smoothstep(v):
    v = min(1.0, max(0.0, v))
    return v * v * (3 - 2 * v)


def archive_spine(s, data, theta, cut):
    """A single pressure skin from the low Archive nose across the flank into the aft collar."""
    t = theta / TAU
    flank = 1 - smoothstep((abs((t + .25) % 1 - .5) - .17) / .19)
    pod = .12 * smoothstep((s - 11.38) / 1.65) * flank
    if s < 16.27:
        rise = pod
    elif s < 16.34:
        k = smoothstep((s - 16.27) / .07)
        rise = pod * (1 - k) + .12 * k
    else:
        rise = .12 * (1 - smoothstep((s - 16.46) / .09))
    return spine_skin(s, data, theta, cut - rise)


def spine_surface(u, t, inset):
    s = SPINE[0][0] + SPINE_LENGTH * u
    return archive_spine(s, blend(SPINE, s), TAU * t, inset)


def bow_skin(side, upper):
    """A mandible jaw as a hard machined blade: a crowned outer face and a near-flat inner face meeting in crisp
    edges (a lens section, not a padded ellipse)."""
    def place(s, data, t, cut):
        width, height, centre, gap = data
        c, h = math.cos(t), math.sin(t)
        y = centre + max(.005, width - cut) * c
        if h >= 0:
            z = gap + .10*height + 1.90*height*(1 - abs(c)**1.8)
        else:
            z = gap + .10*height*(1 - abs(h))
        # Cuts and the liner sink toward the section's own middle, so neither face crosses the other.
        mid = gap + .7*height
        z = mid + (z - mid) * max(.05, 1 - cut / max(height, .02))
        return x(s), side*y, upper*z
    return place


# Issue 3830 (Neon look_3245_colab_1213 crop eclipse_01, R558 one model): the old roots were round tubes about 0.3 thick (a peg
# strut propping the ribbon on the spine) and the fore guard roots and drive yokes were truss struts. Every root is now one
# grown web: a machined lens section, broad fore and aft and thin across, that flares out into a wide C1 fillet where it
# leaves the spine and again where it meets the hoop, both ends sunk into their host, so the hoop and the collar read as
# grown out of the hull. A real etched groove runs down the web's crest on both faces.
ROOT_PROFILE = ((-.07, 1.32, .36), (0, 1.20, .31), (.07, .86, .24), (.18, .62, .185), (.34, .52, .16), (.5, .50, .155),
                (.66, .52, .16), (.82, .58, .17), (.93, .62, .14), (1.0, .62, .11))      # ends at b, inside the band


def bury_in_host(ob, host_ob, root):
    """Issue 3830 (Neon look_3830_eclipse_r1: the fore web tips came out through the hoop's belly): a straight lens web meeting
    a curved band leaves its broad tips beyond the band's far skin. Any web vertex whose line from the web's own root crosses
    the host twice (in and out again) moves back to the middle of the host's wall on that line, so the end stays sunk."""
    import bpy
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    dg = bpy.context.evaluated_depsgraph_get()
    ev = host_ob.evaluated_get(dg)
    me = ev.to_mesh()
    M = host_ob.matrix_world
    tree = BVHTree.FromPolygons([M @ v.co for v in me.vertices], [tuple(f.vertices) for f in me.polygons])
    ev.to_mesh_clear()
    Mi, Mo = ob.matrix_world.inverted(), ob.matrix_world
    moved = 0
    for v in ob.data.vertices:
        p = Mo @ v.co
        d = p - root
        length = d.length
        if length < 1e-6:
            continue
        d.normalize()
        hits, o, gone = [], root.copy(), 0.0
        while len(hits) < 2:
            hit = tree.ray_cast(o, d, length - gone)[0]
            if hit is None:
                break
            hits.append(hit)
            gone = (hit - root).length + 1e-4
            o = hit + d * 1e-4
        if len(hits) == 2:
            v.co = Mi @ ((hits[0] + hits[1]) * .5)
            moved += 1
    ob.data.update()
    return moved


def root_shoe(K, name, a, b, scale=1.0, wide_axis=(1, 0, 0), host=None):
    """A grown armour web from a (in the spine) to b (in the hoop or collar), widest at both roots."""
    from mathutils import Vector

    a, b = Vector(a), Vector(b)
    run = b - a
    ax = Vector(wide_axis)
    wide = ax - run.normalized() * run.normalized().dot(ax)
    wide.normalize()
    thin = run.cross(wide).normalized()
    rings, along, relief = [], [], []
    n = 32
    for q, w, h in ROOT_PROFILE:
        c = a + q * run + .06 * math.sin(math.pi * min(1, max(0, q))) * thin
        ring = []
        for j in range(n):
            ang = TAU * j / n
            cw, sh = math.cos(ang), math.sin(ang)
            # lens section: crisp fore and aft edges, a crowned face either side; an etched groove on each crown
            groove = ETCH * .9 if abs(abs(cw) - 0.0) < .08 and .1 < q < .9 else 0.0
            fw = w * scale * math.copysign(abs(cw) ** .85, cw)
            fh = (h * scale - groove) * math.copysign(abs(sh) ** .55, sh)
            ring.append(c + fw * wide + fh * thin)
            relief.append(groove)
        rings.append(ring)
        along.append(q * run.length)
    ob = K.loft_rings(name, rings, 'shade2')
    if host is not None:
        print('%s: %d vertices sunk back inside %s' % (name, bury_in_host(ob, host, a), host.name))
    cut_relief(ob, relief)
    frame(ob, *ring_frame(rings, along))
    crisp(ob, angle=30)
    K.mass(name, ob, 'grown armour web: lens section flaring into C1 fillets at the spine and the hoop')
    return ob


def archive_baffles(K):
    for i, p in enumerate(ARCHIVE_BAFFLES):
        u, v = p.centre
        for j in (-1, 0, 1):
            t = v + j * .007
            us = (u - .46 * p.span[0], u, u + .46 * p.span[0])
            pts = [spine_surface(uj, t, p.depth - .002) for uj in us]
            normals = [_out_normal(spine_surface, uj, t) for uj in us]
            ob = K.strip('Archive_baffle%d_vane%d' % (i, j + 1), pts, w=.022, t=.022, normals=normals, m='shade')
            frame(ob, [x(SPINE[0][0]) - vtx.co.x for vtx in ob.data.vertices],
                  [vtx.co.z for vtx in ob.data.vertices])


def build(K):
    import kit
    from mathutils import Vector

    # Run 14: E15 carries its own frame finish (recipe json eclipse_finish), so the kit's 2851 machined register stays off it
    K.own_surface_finish = True

    # The spine, hoop and the twin cheek pairs are separately serviceable, closed armour masses.
    # Long bands down the spine: recessed courses at the deck edges, waterline and keel, a few etched lines between,
    # and only five frame seams across its length (2851 run 13 Eclipse language; no tiled grid).
    E, B = ETCH, BAND
    # Run 11 (Neon look on pc-out-1423r10): a few broad machined bands, not a ribbed grid. Three recessed courses (the
    # two deck edges and the keel) and three etched lines (the crest and the two waterlines) run the spine's length;
    # three frame seams cross it. No deburring etches beside the courses.
    # Run 17 (Neon #3162: the spine used two near-identical dark tones, a blank purple pipe): the waterlines are real recessed
    # courses too, so the spine reads in three tiers, a lighter dusk violet deck between the deck-edge courses, deep satin
    # violet flanks and a near-black heat-shield belly, each change of tier at a real cut.
    # issue 3830 (Neon: the central belly read as smooth featureless clay from below): two etched keel lines either side of
    # the keel course and four inset belly covers, the same machined language as the deck.
    spine_around = [(.16, .020, B), (.34, .020, B), (.75, .018, B),
                    (.25, .005, E), (0, .010, B), (.5, .010, B), (.66, .005, E), (.84, .005, E)]
    spine_along = [(.36, .0028, E), (.55, .0045, B), (.74, .0028, E)]
    hu, ht = .03 / 17.2, .03 / 6.0
    spine_covers = [(u0, u1, t0, t1, hu, ht) for u0, u1, t0, t1 in (
        (.40, .50, .44, .48), (.40, .50, .02, .06),            # archive access, port and starboard flanks
        (.60, .70, .19, .23), (.60, .70, .27, .31),            # drive feed covers either side of the crest etch
        (.20, .30, .69, .73), (.20, .30, .77, .81),            # issue 3830: forward belly covers either side of the keel
        (.63, .72, .69, .73), (.63, .72, .77, .81))]           # issue 3830: aft belly covers under the Archive
    spine = skin(K, 'Hull pressure spine', SPINE, archive_spine, (spine_along, spine_around), .18,
                 ('shade2', 'shade', 'violet'), base=(34, 40), covers=spine_covers, mirror=.25, band_of=spine_tier,
                 pockets=BRIDGE_PORTS + ARCHIVE_SLITS + ARCHIVE_BAFFLES,
                 stations_u=[spine_u(s) for s in (11.38, 11.75, 12.2, 13.03, 16.27, 16.30, 16.34, 16.46, 16.50, 16.55)])
    K.mark(spine.name, 'pressure hull', ['Archive pod fairs into aft collar', 'wrapped flank and recessed baffles', 'smoked bridge ports'])
    # Two smooth blades: each jaw's upper and lower halves meet in one parting line forward of the root (the BOW gap
    # closes to a hair), and part only at the root, round the Corona lens. One crest etch, no ribbing.
    # Run 17 (Neon #3162: the blades were one coat with no panel architecture, a third of the ship): three transverse armour
    # breaks (s 1.6, 3.8, 5.6) part the tip, the emitter bay and the root shroud; a stepped cheek ledge runs each side of the
    # crown cap; two service covers sit over the capacitor banks. The crown cap alternates dusk violet and deep satin violet
    # plate by plate, the cheeks and the inner jaw are the near-black heat shield.
    blade_along = [(s_ / 7.0, .006, B) for s_ in (1.6, 3.8, 5.6)]
    blade_around = [(.25, .006, E), (.12, .010, B), (.38, .010, B)]
    ht_b = .03 / 3.0
    blade_covers = [(.585, .655, .18, .32, .03 / 7.0, ht_b), (.68, .76, .18, .32, .03 / 7.0, ht_b)]
    for side, letter in ((1, 'P'), (-1, 'S')):
        for upper, label in ((1, 'shade'), (-1, 'sole')):
            # issue 3830: the sole (lower) blade takes the upper blade's seams and covers too, not a bare skin
            skin(K, letter + ' bow ' + label, BOW, bow_skin(side, upper),
                 (blade_along, blade_around), .22,
                 ('shade2', 'violet', 'shade'), cheek=True, base=(30, 36),
                 covers=blade_covers, band_of=blade_tier if upper > 0 else sole_tier)
    # The guard: dark gunmetal, one value step off the spine, standing free of it. Thin corona lines run in its two
    # recessed edge courses, as on the concept and the installed Eclipse rims.
    # Run 17 (Neon #3162: one flat matte coat round the whole hoop, its 2.64 wide band unarticulated): eight canted armour
    # breaks lean across the band like the concept's facets, each a real recessed cut, and the plates step: dusk violet and deep
    # satin violet in turn, the odd ones a real step below. The individual flank pockets stop clear of the solid crown.
    hoop_seams = [(t_, .006, B) for t_ in HOOP_BREAKS]
    hoop_ob = band(K, 'Guard hoop', guard, hoop_seams, [(.07, CORONA_COURSE, B), (.93, CORONA_COURSE, B)],
                   .28, ('shade2', 'violet'), wrap_base=88, bevel=HOOP_BEVEL, shear=HOOP_SHEAR, step=HOOP_STEP,
                   pockets=HOOP_PORTS, fairings=BARBETTES)
    # Run 12 (Neon look on pc-out-1423r11: white tape clipping through the guard, a white tab behind TS): each corona line is
    # seated on the floor of its recessed edge course, built on the hoop's own stations and its own (across, inset) frame,
    # so it can never cut a plate. A closed ring (no end caps to stack into a tab), narrow, its lit top below the plate face.
    seated_corona(K, hoop_seams, HOOP_PORTS, BARBETTES)
    # Run 17 (Neon #3162: a one-coat donut traced in chalk): six real breaks and stepped plates, deep satin and dusk violet
    band(K, 'Drive collar', drive, [(i / 6, .006, B) for i in range(6)],
         [(.12, .05, B), (.88, .05, B), (.50, .012, E)], .16, ('shade2', 'violet'), wrap_base=64, step=.010)
    pocket_lights(K, 'hoop_port', HOOP_PORTS, hoop_surface, width=.092, gain=.24, rim=True)
    pocket_lights(K, 'bridge_port', BRIDGE_PORTS, spine_surface, width=.082, gain=.27, rim=True)
    pocket_lights(K, 'archive_slit', ARCHIVE_SLITS, spine_surface, width=.055, gain=.66, rim=False, samples=17)
    forward_spine_collar(K)
    archive_baffles(K)

    def across_axis(f, theta, across, inset):
        a_, b_ = Vector(f(theta, across + .05, inset)), Vector(f(theta, across - .05, inset))
        return tuple((a_ - b_).normalized())

    # Issue 3830: every root is a grown web (root_shoe), mirrored port to starboard now the hoop is centred; the fore roots and
    # the drive yokes were truss struts.
    for side, letter in ((1, 'P'), (-1, 'S')):
        # the web's broad side lies along the band's own across direction where it lands, so its end stays inside the band
        th = -1.10 if side > 0 else math.pi + 1.10
        root_shoe(K, 'Fore root web ' + letter, (x(7.9), side*.80, -.30), guard(th, -.33, .14), scale=.85,
                  wide_axis=across_axis(guard, th, -.33, .14), host=hoop_ob)
        th = 1.06 if side > 0 else math.pi - 1.06
        root_shoe(K, 'Aft root shoe ' + letter, (x(14.92), side*.78, .18), guard(th, .32, .14),
                  wide_axis=across_axis(guard, th, .32, .14), host=hoop_ob)
        th = -1.20 if side > 0 else -math.pi + 1.20
        root_shoe(K, 'Drive yoke web ' + letter, (x(17.9), side*.40, -.52), drive(th, 0, .08), scale=.62,
                  wide_axis=across_axis(drive, th, 0, .08))

    def _teardrop_fairing(name, p_root, p_top, rx_f, rx_a, ry_f, r_top, mat_name='violet',
                          tail_taper=0.38, host_ob=None, n=44):
        """Sculpted C1 concave-flared teardrop hull-blending barbette/blister molded out of the hoop or spine.
        When host_ob is given, raycasts each perimeter station directly onto host_ob's top and underside skins so
        the buried root sits cleanly inside the host wall (zero underside poke-through, zero uphill/downhill air gap)."""
        from mathutils.bvhtree import BVHTree
        bvh = None
        if host_ob is not None:
            me = host_ob.data
            mw = host_ob.matrix_world
            bvh = BVHTree.FromPolygons([mw @ v.co for v in me.vertices], [tuple(f.vertices) for f in me.polygons])
        z0_def, z1 = p_root.z, p_top.z
        # (s_blend from host surface to top lip, radius flare, buried_mid_wall flag)
        prof = [
            (0.00, 1.00, True),
            (0.02, 1.00, False),
            (0.16, 0.78, False),
            (0.34, 0.52, False),
            (0.56, 0.28, False),
            (0.78, 0.10, False),
            (1.00, 0.00, False),
        ]
        rings = []
        for s_h, fl, buried in prof:
            rxf = r_top + (rx_f - r_top) * fl
            rxa = r_top + (rx_a - r_top) * fl
            ryt = r_top + (ry_f - r_top) * fl
            ring = []
            for j in range(n):
                ang = TAU * j / n
                c, sn = math.cos(ang), math.sin(ang)
                if c >= 0.0:
                    px = p_top.x + rxf * c
                    dy = ryt * sn
                else:
                    ac = -c
                    ym = 1.0 - tail_taper * fl * (ac ** 1.32)
                    px = p_top.x + rxa * c
                    dy = ryt * ym * sn
                py = p_top.y + dy
                if bvh is not None:
                    hit_top = bvh.ray_cast(Vector((px, py, z1 + 1.2)), Vector((0.0, 0.0, -1.0)), 4.0)
                    hit_bot = bvh.ray_cast(Vector((px, py, z1 - 2.2)), Vector((0.0, 0.0, 1.0)), 4.0)
                    z_surf = hit_top[0].z if hit_top[0] is not None else z0_def
                    z_bot = hit_bot[0].z if hit_bot[0] is not None else (z_surf - 0.16)
                    if buried:
                        # Seat root safely inside the host wall (mid-thickness, guaranteed above underside skin)
                        zt = max(z_bot + 0.045, min(z_surf - 0.045, 0.5 * (z_surf + z_bot)))
                    else:
                        # Blend smoothly from exact curved host surface up to level horizontal turret lip at z1
                        z_start = min(z1 - 0.012, z_surf - 0.008)
                        zt = z_start + (z1 - z_start) * (s_h ** 0.85)
                else:
                    zt = (z0_def - 0.12) if buried else (z0_def + (z1 - z0_def) * s_h)
                ring.append((px, py, zt))
            rings.append(ring)
        ob = K.loft_rings(name, rings, mat_name)
        disc_frame(ob, p_root, p_top)
        crisp(ob)
        return ob

    # Fit the bearings onto the sloped belt as sculpted C1 teardrop barbettes while keeping the pivot upright for full traverse.
    for letter, theta, _ in TURRETS:
        p = Vector(guard(theta, -.29, .027))
        # EW-1 run 5: sculpted wide concave-flared violet teardrop hoop-blister fairing conforming directly to the canted
        # guard hoop skin (mid-wall buried root: zero underside poke-through, zero gap) and sweeping generously aft.
        base = p + Vector((0, 0, .15))
        _teardrop_fairing('Faired bearing ' + letter, p - Vector((0, 0, .06)), base,
                          rx_f=.56, rx_a=1.08, ry_f=.50, r_top=.33, mat_name='violet',
                          tail_taper=0.42, host_ob=hoop_ob, n=44)
        K.gun('T' + letter, base, 0, barrels=1, cal=.087, blen=1.26, size=.72,
              slot='T', weapon='gauss', inv='null_cannons',
              note='EW-1 hull-fused teardrop fairing and compact shrouded twin rail pair')
    for side, letter in ((1, 'P'), (-1, 'S')):
        K.spinal('A' + letter, (x(3.56), side*1.05, 0), 1.20,
                 r=.155, collar_r=.24, collar_len=.38, block_len=.27, block_r=.21,
                 slot='F', weapon='doom', inv='corona_arcs',
                 note='Fixed lens behind open cheeks')
    K.seat('AP', 'P bow shade', 'The port breech flange is bedded in the upper cheek, clear of the lens.',
           ['breech0_plate_mauve'])
    # EW-1 run 5: one seamless wide low C1-faired teardrop dorsal spine blister (zero stacked footing stalk, zero shelf),
    # conforming directly to the forward spine skin and seating G1's wide low dome-blister flush while clearing B-1 and Guard peels.
    _teardrop_fairing('Spire blister', Vector((x(7.50), 0, .82)), Vector((x(7.50), 0, .88)),
                      rx_f=.66, rx_a=1.00, ry_f=.60, r_top=.35, mat_name='violet',
                      tail_taper=0.36, host_ob=spine, n=44)
    K.gun('G1', (x(7.50), 0, .88), 0, barrels=2, cal=.047, blen=.64, size=.68,
          slot='T', weapon='gsentry', inv='null_spire',
          note='EW-1 wide low hull-fused dome-blister seated flush on the forward dorsal spine')

    for i, side in enumerate((1, -1)):
        K.engine('E%d' % i, (x(21), side*1.30, 0), .71, 2.85, bell=1,
                 body_r=.66, rings=3, nose='flat', inv='twin_bells',
                 kw=dict(seg=36, machined=True), note='Cut bell courses and rolled lip')
    # Run 11: the engine exit rings carry a bright corona rim on the rolled lip (as on Zenith), and each Corona lens mouth
    # a thin lit slit along the jaw's outer lip, so the lenses read from above where the upper blade hides the bore.
    for i, side in enumerate((1, -1)):
        # round the outside of the rolled lip, clear of the exhaust cone behind the exit plane
        rr = .772
        ring = [(x(21) + .02, side*1.30 + rr*math.cos(TAU*k/48), rr*math.sin(TAU*k/48)) for k in range(49)]
        K.strip('E15_corona_exit%d' % i, ring, w=.05, t=.012,
                normals=[(0.0, math.cos(TAU*k/48), math.sin(TAU*k/48)) for k in range(49)])
        # on the upper blade's outer lip, just above the open mouth
        lip = []
        for k in range(15):
            sk = 1.9 + 3.0 * k / 14
            width, height, centre, gap = blend(BOW, sk)
            lip.append((x(sk), side*(centre + width*.985), gap + .086*height))
        # run 13: narrower and dimmer (Neon: a flat white bar on the jaw's lip)
        K.strip('E15_corona_lens_lip%d' % i, lip, w=.028, t=.010, normals=[(0.0, float(side), 0.0)] * len(lip))['corona_gain'] = LIP_CORONA_GAIN
    K.core('Archive', (x(12.75), 0, -.02), .55, inv='archive',
           part=kit.HP.reactor_core(.55))
    # A contained machine, not an exterior fitting. Its light is proxied only by the baffled slits.
    for ob in [ob for ob in K.coll.objects if ob.get('grp') == 'Archive']:
        zone = ob.data.materials[0].name.split('.')[0]
        # The reused cage was an exterior part on Zenith. Inside, give its
        # housing and hot faces the atlas roles of the gallery that holds it.
        ob.data.materials[0] = kit.mat('ecore' if zone in {'core', 'ecore', 'corona'} else 'machinery')
        K.cin.objects.link(ob)
        K.coll.objects.unlink(ob)
        ob['inside'] = True
        ob['role'] = 'interior'
    for i, side in enumerate((1, -1)):
        # Service fittings below the Archive's wrapped armour.
        K.vent('Heat_sink%d' % i, (x(16.95), side*1.389, .10), (0, side, 0),
               .45, .25, slats=5, inv='vents')
        K.hatch('Service_dock%d' % i, (x(15.55), side*1.36, -.38), (0, side, 0),
                .31, .23, inv='boarding')
        tf = K.thruster('Brake%d' % i, (x(4.76), side*2.26, -.27), (.45, side*.893, 0),
                        r=.17, inv='brakes')
        name = 'port' if side > 0 else 'stbd'
        K.point('rcs', 'hp_rcs_%d' % i, tf['pos'], side=name,
                mouths=tf.get('mouths'), mouth_dir=tf.get('mouth_dir'), radius=tf.get('bore_radius'))
        K.point('board', 'hp_board_%d' % i, (x(15.55), side*1.35, -.38), side=name)
        for j, (section, pos) in enumerate((
                ('prow', (x(4.0), side*1.54, .76)),
                ('mid', guard(-.25 if side > 0 else math.pi+.25, 0)),
                ('eng', (x(16.2), 1.0, .55) if side > 0 else (x(16.34), -1.11, -.55)))):
            K.point('breach', 'hp_breach_%d' % (2*j + i), pos, side=name, section=section)
    K.point('core', 'hp_core', (0, 0, 0))

    # K.finish dresses these enclosed volumes with the shared Eclipse machinery, trusses and atlas.
    for side, suffix in ((1, 'p'), (-1, 's')):
        centre = side*1.24
        lo, hi = centre-.29, centre+.29
        K.room('capacitor_bank_' + suffix, 'machinery', x(6.1), x(3.6), lo, hi, .27, .53)
        K.room('bow_service_%s' % side, 'magazine', x(5.9), x(2.0), lo, hi, -.53, -.28)
        K.room('drive_gallery_%s' % side, 'engroom', x(19.0), x(16.25),
               min(centre*.62, centre*.20), max(centre*.62, centre*.20), -.38, .46)
    K.room('archive_vault', 'archive', x(15.65), x(11.2), -.60, .60, -.44, .50)
    K.room('bridge', 'darkdeck', x(11.1), x(6.5), -.58, .58, -.31, .40)
    for z, title in ((-.56, 'lower'), (.47, 'upper')):
        K.deck_box(title + '_archive', z, x(18.6), x(5.4), .67, t=.075)
    for i, s in enumerate((5.2, 7.2, 9.6, 11.6, 13.6, 16.2, 18.2)):
        w, lo, hi = blend(SPINE, s)
        K.loft('in_bh_Frame%d' % i, [(x(s)+dx, w-.38, w-.38, lo+.26, hi-.23, .13, .13)
                                     for dx in (.045, -.045)], 'frame', inside=True)
        K.inside.append(dict(kind='bulkhead', name='Frame%d' % i, x=x(s)))
    K.armour('Mandible courses', .22)
    K.armour('Pressure shell', .18)
    K.armour('Guard and liner', .28)
    K.break_line('B-1', x(6.40), 'Cheek armour tears behind the paired emitters',
                 path=[(x(s), y) for s, y in ((6.6, 2.6), (6.1, 1.3), (6.7, .5), (6.25, -.55),
                                                (6.55, -1.3), (6.2, -2.6))])
    K.break_line('B-2', x(15.80), 'Archive aft frame and drive tubes tear together',
                 path=[(x(s), y) for s, y in ((15.85, 2.6), (15.55, 1.3), (15.98, .5), (15.64, -.55),
                                                (15.92, -1.3), (15.56, -2.6))])
    # Issue 3495 (same pattern as deathless_E11 issue 618): place the longitudinal guard peel above the spine
    # interiors (upper_archive +0.47, archive_vault +0.50, G1 top +1.23) and below TP/TS bearings (+1.53/+2.20),
    # so the upper guard courses peel cleanly off the spine without tearing through the central archive/bridge decks.
    K.break_line('Guard peels', x(11.1), 'Curved side courses peel away between the roots',
                 path=[(x(s), z) for s, z in ((7.1, 1.36), (8.6, 1.40), (10.0, 1.38),
                                                (12.5, 1.40), (15.1, 1.36))], kind='long')
    K.colour('Dark gunmetal machined metal, violet only in the lights', x(0), x(21), 'violet-black spine bands, gunmetal mandibles and guard, dark recessed courses')

    # ---------------- sculptural 3D Eclipse trim (Issue #2916 R2 fleet rollout, R372 violet-only) ----------------
    from eclipse import identity as FS
    FS.ensure_materials()

    # 1) Sculpted obsidian-violet crown ridges & canted armor-break bevel rails on clear Guard hoop sectors
    # (preserves Guard hoop mesh, HOOP_PORTS, TP/TS barbettes, corona courses, and hp_breach_2/3 100%).
    def _hoop_frame(t_, u_):
        p = Vector(hoop_surface(t_, u_, 0.0))
        n = Vector(_out_normal(hoop_surface, t_, u_))
        pa = Vector(hoop_surface(t_, min(0.98, u_ + 0.04), 0.0))
        pb = Vector(hoop_surface(t_, max(0.02, u_ - 0.04), 0.0))
        acr = (pa - pb)
        acr = (acr - n * acr.dot(n)).normalized()
        return p, n, acr

    # Issue 3830: the barbettes now sit mirrored at t 0.126 and 0.388 (footprint +-0.026), so the sectors mirror too
    hoop_sectors = [
        ('up_p',  0.045, 0.098, 0.74, 1),   # upper port flank (between HOOP_PORTS and TP)
        ('crown', 0.168, 0.346, 0.78, 3),   # dorsal crown between the TP and TS barbettes
        ('up_s',  0.402, 0.455, 0.74, 1),   # upper starboard flank (between TS and HOOP_PORTS), mirror of up_p
        ('lo_s',  0.580, 0.720, 0.74, 3),   # lower starboard arc
        ('lo_p',  0.780, 0.920, 0.74, 3),   # lower port arc
    ]
    for tag, t0, t1, u_pos, segs in hoop_sectors:
        ts_h = [t0 + (t1 - t0) * i / 12 for i in range(13)]
        h_pts, h_nrm, h_acr, h_hw = [], [], [], []
        for t_ in ts_h:
            p_, n_, a_ = _hoop_frame(t_, u_pos)
            h_pts.append(p_)
            h_nrm.append(n_)
            h_acr.append(a_)
            h_hw.append(0.135)
        FS.surface_crown_ridge(K, 'E15_trim_hoop_crown_%s' % tag, h_pts, h_nrm, h_acr, h_hw,
                               h=0.115, sink=0.042, segments=segs)
    # Matching fore-edge armored curb rails on the upper-port and lower-arc hoop sectors (inboard of fore corona course)
    for tag, t0, t1 in (('up_p', 0.045, 0.098), ('up_s', 0.402, 0.455), ('lo_s', 0.580, 0.720), ('lo_p', 0.780, 0.920)):
        ts_c = [t0 + (t1 - t0) * i / 10 for i in range(11)]
        c_pts, c_nrm, c_acr = [], [], []
        for t_ in ts_c:
            p_, n_, a_ = _hoop_frame(t_, 0.19)
            c_pts.append(p_)
            c_nrm.append(n_)
            c_acr.append(a_)
        FS.bevel_curb_rail(K, 'E15_trim_hoop_curb_%s' % tag, c_pts, c_nrm, c_acr, [0.090] * len(ts_c),
                           h=0.056, sink=0.036)
    # Canted satin metallic bevel trim ribs accenting the Guard hoop's signature diagonal armor breaks (clear of TP/TS/ports)
    for bi, t_brk in enumerate((0.17, 0.308, 0.67, 0.83)):     # 0.308 (issue 3830): the mirror of the 0.17 rib (on the 0.33 break)
        us_b = [0.15 + 0.70 * i / 6 for i in range(7)]
        b_pts, b_nrm, b_up = [], [], []
        for u_ in us_b:
            p_ = Vector(hoop_surface(t_brk + 0.011, u_, 0.0))
            n_ = Vector(_out_normal(hoop_surface, t_brk + 0.011, u_))
            pt_a = Vector(hoop_surface(t_brk + 0.025, u_, 0.0))
            pt_b = Vector(hoop_surface(t_brk - 0.003, u_, 0.0))
            up_ = (pt_a - pt_b)
            up_ = (up_ - n_ * up_.dot(n_)).normalized()
            b_pts.append(p_)
            b_nrm.append(n_)
            b_up.append(up_)
        FS.seam_bevel_rail(K, 'E15_trim_hoop_brk_%d' % bi, b_pts, b_nrm, b_up,
                           w=0.058, t=0.042, sink=0.036, taper=0.09)

    # 2) Bow mandible sculpted dorsal crown spines, outer cheek bevel rails, and faceted prow collar cuffs
    # (clear of hp_breach_0/1 at s=4.0, Brake0/1 at s=4.76 z=-0.27, AP/AS at s=3.56, and strict tip x=10.50).
    for side, sn in ((1, 'p'), (-1, 's')):
        b_fn = bow_skin(side, 1)

        def _bow_pt(s_, t_, cut_=0.0):
            return Vector(b_fn(s_, blend(BOW, s_), TAU * t_, cut_))

        def _bow_nrm(s_, t_):
            a_ = _bow_pt(s_, t_, 0.0)
            b_ = _bow_pt(s_, t_, 0.02)
            d_ = a_ - b_
            return d_.normalized() if d_.length > 1e-6 else Vector((0.0, 0.0, 1.0))

        # Fore & aft dorsal mandible crown spines split cleanly around hp_breach_0/1 at s=4.0
        for tag, s0, s1, segs in (('fore', 1.15, 3.45, 3), ('aft', 4.55, 6.45, 2)):
            ss = [s0 + (s1 - s0) * i / 10 for i in range(11)]
            m_pts, m_nrm, m_acr, m_hw = [], [], [], []
            for s_ in ss:
                p_ = _bow_pt(s_, 0.25)
                n_ = _bow_nrm(s_, 0.25)
                pa = _bow_pt(s_, 0.18)
                pb = _bow_pt(s_, 0.32)
                acr = (pa - pb)
                hw = max(0.065, min(0.135, acr.length * 0.42))
                m_pts.append(p_)
                m_nrm.append(n_)
                m_acr.append(acr.normalized())
                m_hw.append(hw)
            FS.surface_crown_ridge(K, 'E15_trim_bow_crown_%s_%s' % (tag, sn), m_pts, m_nrm, m_acr, m_hw,
                                   h=0.105, sink=0.038, segments=segs)

        # Outer cheek stepped ledge satin metallic bevel rail (t = 0.09, well above Brake0/1 at z=-0.27)
        cs = [1.05 + 5.30 * i / 10 for i in range(11)]
        ck_pts = [_bow_pt(s_, 0.085) for s_ in cs]
        ck_nrm = [_bow_nrm(s_, 0.085) for s_ in cs]
        ck_up = [(0.0, 0.0, 1.0)] * len(cs)
        FS.seam_bevel_rail(K, 'E15_trim_bow_cheek_%s' % sn, ck_pts, ck_nrm, ck_up,
                           w=0.052, t=0.036, sink=0.036, taper=0.09)

        # Faceted obsidian + satin metallic dorsal prow collar arch inboard of mandible tip (s = 0.75, x <= 9.95);
        # stays strictly on the upper mandible crown/cheeks (t = 0.06..0.44, z > 0.06) so AP/AS el=0 firing lane stays 100% clear.
        ts_cuff = [0.06 + 0.38 * j / 10.0 for j in range(11)]
        cf_pts = [_bow_pt(0.75, t_) for t_ in ts_cuff]
        cf_nrm = [_bow_nrm(0.75, t_) for t_ in ts_cuff]
        cf_acr = [(_bow_pt(0.55, t_) - _bow_pt(0.95, t_)).normalized() for t_ in ts_cuff]
        FS.bevel_curb_rail(K, 'E15_trim_cuff_bow_%s' % sn, cf_pts, cf_nrm, cf_acr,
                           [0.18] * len(ts_cuff), h=0.052, sink=0.030)

    # 3) 3-tier sculpted obsidian + satin metallic pressure-spine transition collars + Drive collar rim crowns.
    def _spine_ring(x_, out):
        s_ = LENGTH / 2.0 - x_
        data = blend(SPINE, s_)
        return [archive_spine(s_, data, TAU * j / 48, -out) for j in range(48)]

    FS.ring_step_collar(K, 'E15_trim_collar_fore', x(9.40), 0.160, _spine_ring, proud=0.145, sink=0.020, clasps=8)
    FS.ring_step_collar(K, 'E15_trim_collar_aft', x(16.40), 0.130, _spine_ring, proud=0.064, sink=0.046, clasps=8)

    # Dual burnished satin metallic rim bevel collars crowning Drive collar's fore & aft edges (clear of YokeP/S mounts)
    for tag, ac0, ac1 in (('fore', -0.96, -0.72), ('aft', 0.72, 0.96)):
        acm = 0.5 * (ac0 + ac1)
        d_rings = []
        for k in range(48):
            th = TAU * k / 48.0
            d_rings.append([
                Vector(drive(th, ac0, 0.014)),
                Vector(drive(th, ac0, -0.024)),
                Vector(drive(th, acm, -0.056)),
                Vector(drive(th, ac1, -0.024)),
                Vector(drive(th, ac1, 0.014)),
            ])
        FS._make_trim_obj(K, 'E15_trim_drive_' + tag, *FS._torus_closed(d_rings), 'etrim')

    # 4) Sculpted dorsal Archive spine crown ridge (s = 9.85..15.95, clear of G1 at 7.5 and well below Guard peels z=1.36)
    # plus signature Eclipse split-diamond monolith dorsal crest on aft spine crown (s = 16.65..17.65, x = -6.15..-7.15).
    sp_ss = [9.85 + 6.05 * i / 14 for i in range(15)]
    sp_pts = [Vector(archive_spine(s_, blend(SPINE, s_), TAU * 0.25, 0.0)) for s_ in sp_ss]
    FS.surface_crown_ridge(
        K, 'E15_trim_crown_spine',
        sp_pts, [(0.0, 0.0, 1.0)] * len(sp_ss), [(0.0, 1.0, 0.0)] * len(sp_ss), [0.165] * len(sp_ss),
        h=0.105, sink=0.038, segments=4,
    )
    FS.stern_crest_monolith(
        K, 'E15_trim_crest_stern',
        x_fore=x(16.65), x_aft=x(17.65), z_sink=0.52, z_deck=0.76, z_peak=1.46,
        scale_y=1.18, corona_gain=0.70,
    )

    # 5) Beveled smoked-glass architectural flank viewbands on mid pressure spine (s = 9.86..11.30, cleanly between
    # Spine collar 0 at 9.40 and Archive pod flare at 11.38; clear of BRIDGE_PORTS, ARCHIVE_SLITS, foreP/S, and breach anchors).
    e15_breach_pts = [Vector(p['pos']) for p in K.points if p.get('kind') == 'breach']
    E15_PORT_CLEAR = 0.078 * LENGTH  # >= 1.638m breach-anchor clearance for lens ports
    for side, sn, t_fl in ((1, 'p', 0.0), (-1, 's', 0.5)):
        g_ss = [9.86 + 1.44 * i / 3 for i in range(4)]
        g_pts = [archive_spine(s_, blend(SPINE, s_), TAU * t_fl, 0.0) for s_ in g_ss]
        g_nrm = [(0.0, float(side), 0.0)] * len(g_ss)
        g_up = [(0.0, 0.0, 1.0)] * len(g_ss)
        FS.glass_band(K, 'E15_fs_mid_%s' % sn, g_pts, g_nrm, g_up, scale=1.08)
        FS.edge_light(K, 'E15_fs_mid_%s_edge' % sn, g_pts, g_nrm, g_up, scale=1.08, corona_gain=0.68)
        p_pts = []
        for i in range(len(g_ss) - 1):
            sm = 0.5 * (g_ss[i] + g_ss[i + 1])
            pm = Vector(archive_spine(sm, blend(SPINE, sm), TAU * t_fl, 0.0))
            if min((pm - bp).length for bp in e15_breach_pts) >= E15_PORT_CLEAR:
                p_pts.append(tuple(pm))
        if p_pts:
            FS.ports(K, 'E15_fs_mid_%s_port' % sn,
                     p_pts, [(0.0, float(side), 0.0)] * len(p_pts),
                     [(-1.0, 0.0, 0.0)] * len(p_pts), [(0.0, 0.0, 1.0)] * len(p_pts), scale=1.08)
        # Archive pod upper-shoulder satin metallic framing bevel rails (s = 11.75..15.95, below ARCHIVE_SLITS at t=0.122/0.378)
        ar_t = 0.045 if side > 0 else 0.455
        ar_ss = [11.75 + 4.15 * i / 8 for i in range(9)]
        ar_pts = [archive_spine(s_, blend(SPINE, s_), TAU * ar_t, 0.0) for s_ in ar_ss]
        ar_nrm = [_out_normal(spine_surface, spine_u(s_), ar_t) for s_ in ar_ss]
        FS.seam_bevel_rail(K, 'E15_trim_bevel_arch_%s' % sn, ar_pts, ar_nrm,
                           [(0.0, 0.0, 1.0)] * len(ar_ss), w=0.058, t=0.040, sink=0.042, taper=0.10)
    K.change('The guard drifts axially around its canted section', 'The oval closes lengthwise without filling the side windows.')
    K.change('Shoes rise out of the guard at the gun seats', 'The rail pairs stay clear of the shade at rest and across traverse.')
    K.change('Both hoop barbettes are faired into solid plate', 'The dark port bezels and smoked bridge panes are cut into the skins.')
    K.change('Archive pod wraps into the aft collar', 'The lower baffles sit in pockets and solid shoes carry the aft hoop roots.')
    K.change('Cheek lips form opposing machined skins', 'The Corona lenses have a real open bore.')
