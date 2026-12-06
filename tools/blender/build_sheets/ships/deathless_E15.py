"""The approved E15-E Gatehouse, built in Blender's +X bow, +Y port, +Z up frame."""

import math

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
SHEET = dict(version=7, round='Gatehouse pilot r15', date='2026-12-06', blend='recipe stage 4')

TAU = 2 * math.pi
CANT = math.radians(24)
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
                 floor_at=None):
    """Plates take their band's coat; the floor of a cut is the dark recess and its two cut walls are bare honed
    steel, so each seam reads as a thin lit line beside a dark one, carried only by the cut's own faces."""
    from kit import mat

    slots = {}
    for m in list(mats) + ['dark', 'steel']:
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
        if floored:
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


def guard(theta, across, inset=0):
    """A canted bow section swept fore and aft into an oval in plan, not a tilted planar washer."""
    c, h = math.cos(theta), math.sin(theta)
    y, z = (2.62 - inset) * c, (1.77 - inset) * h
    s = 10.625 + 3.36 * h + across * (1.32 + .09 * h * h)
    # Run 11: the aft crown no longer drops onto the spine; the hoop stands free with an air gap all round.
    aft = max(0, (h-.44)/.56)
    drop = HOOP_DROP * aft * aft * (3-2*aft)
    crown = .30 * math.exp(-((h-.47)/.32)**2)
    return x(s), y * math.cos(CANT) + z * math.sin(CANT), (
        .36 - y * math.sin(CANT) + z * math.cos(CANT) + crown - drop)


def drive(theta, across, inset=0):
    y = (2.16 - inset) * math.cos(theta)
    z = (1.25 - inset) * math.sin(theta)
    return x(18.35 + .50*z + .325*across), y, z


def band(K, name, point, cross_seams, along_seams, depth, mats, wrap_base=120, bevel=0.0, across_scale=1.32):
    """A closed machined band (guard hoop, drive collar): long plates around the loop, crossed by a few named
    seams, with etched lines and recessed edge courses running along it. Its back face is the plain liner.
    bevel (run 13): a rounded chamfer of that size on the band's four long corners (both side walls, face and liner),
    four stations a quarter turn apart, so the key light rolls round the edge instead of filling a flat side wall
    (the white tab behind TS on the hoop). across_scale converts a ship-scale size to the band's across."""
    wrap = courses(cross_seams, wrap_base, closed=True)
    rails = courses(along_seams, 10)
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
    segments = []
    for t, cut_t, _ in wrap:
        theta = TAU * t
        segments.append([point(theta, 2*u-1, max(cut_t, ins) if k < nf else ins)
                         for k, (u, ins, _, _) in enumerate(profile)])
    ob = closed_loft(K, name, segments, mats[0])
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
                 cut_rows=[d for _, d, _ in wrap], cut_cols=[r[3] for r in profile])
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


def seated_corona(K, cross_seams, wrap_base=88):
    """One closed corona ring per edge course: four vertices per hoop station (base left, base right, top right, top left, as
    kit.strip writes them for the glow bake), on exactly the stations of the band's own wrap. guard() is affine in (across,
    inset) at each station, so the ring's base stays CORONA_SEAT above the flat course floor everywhere and its lit top stays
    BAND - CORONA_SEAT - CORONA_T (a hair) below the plate face: inside the groove, never through a plate."""
    wrap = courses(cross_seams, wrap_base, closed=True)
    for u, tag in zip(CORONA_COURSES, ('fore', 'aft')):
        lo, hi = 2 * (u - CORONA_HALF) - 1, 2 * (u + CORONA_HALF) - 1
        base, top = BAND - CORONA_SEAT, BAND - CORONA_SEAT - CORONA_T
        V = []
        for t, _, _ in wrap:
            th = TAU * t
            V += [guard(th, lo, base), guard(th, hi, base), guard(th, hi, top), guard(th, lo, top)]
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
        depth = ETCH * 1.2 * k
        if inside and d >= 1:
            depth = ETCH * .45          # the cover's own face, a step below the band
        if depth > best:
            best = depth
        floor = floor or k >= .999
    return best, floor


def skin(K, name, stations, layout, seams, shell, mats, cheek=False, base=(64, 64), covers=(), mirror=None):
    """Long machined plates that follow the hull's length and curves: a few transverse seams, longitudinal
    band courses around it, thin etched lines and a few inset covers. seams = (along, around), each
    [(centre, half width, depth)]; covers as cover_cut."""
    a, b = stations[0][0], stations[-1][0]
    # The covers' edges join the sampling (depth 0 adds points, never a cut of its own).
    along = courses(list(seams[0]) + [(v, c[4], 0) for c in covers for v in c[:2]], base[0])
    around = courses(list(seams[1]) + [(v, c[5], 0) for c in covers for v in c[2:4]], base[1], closed=True)
    rings, floors = [], []
    for u, cut_u, _ in along:
        s = a + (b - a)*u
        data = blend(stations, s)
        fade = min(1, (s + .20)/.90) if cheek else 1
        ring, row = [], []
        for t, cut_t, _ in around:
            cover, on_floor = cover_cut(u, t, covers)
            ring.append(layout(s, data, TAU * t, fade * max(cut_u, cut_t, cover)))
            row.append(on_floor)
        rings.append(ring)
        floors.append(row)
    ob = K.loft_rings(name, rings, mats[0])
    fa, fr = ring_frame(rings, [a + (b - a) * u for u, _, _ in along], mirror=mirror)
    frame(ob, fa, fr)
    finish_faces(ob, along, around, mats, [f for _, _, f in along], [f for _, _, f in around],
                 lambda i, j: region(around[j][0], seams[1]), cut_rows=[d for _, d, _ in along],
                 cut_cols=[d for _, d, _ in around], floor_at=lambda i, j: floors[i][j])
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


def mount_strut(K, fid, a, b, *, w, r, inv):
    from kit import HP
    from mathutils import Matrix, Vector

    K.emit(fid, HP.strut(a, b, w, r, machined=True), Matrix.Identity(4), inv, keep=False)
    K.features.append(dict(id=fid, kind='strut', what='truss strut, %.1f long' % (Vector(b) - Vector(a)).length,
                           count=1, pos=tuple(a), end=tuple(b), aim=None, src='designed',
                           note='Machined rail and web seats', inv=[inv]))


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
    spine_around = [(.16, .020, B), (.34, .020, B), (.75, .018, B),
                    (.25, .005, E), (0, .006, E), (.5, .006, E)]
    spine_along = [(.36, .0028, E), (.55, .0045, B), (.74, .0028, E)]
    hu, ht = .03 / 17.2, .03 / 6.0
    spine_covers = [(u0, u1, t0, t1, hu, ht) for u0, u1, t0, t1 in (
        (.40, .50, .44, .48), (.40, .50, .02, .06),            # archive access, port and starboard flanks
        (.60, .70, .19, .23), (.60, .70, .27, .31))]           # drive feed covers either side of the crest etch
    skin(K, 'Hull pressure spine', SPINE, spine_skin, (spine_along, spine_around), .18, ('shade2', 'shade'),
         base=(34, 40), covers=spine_covers, mirror=.25)
    # Two smooth blades: each jaw's upper and lower halves meet in one parting line forward of the root (the BOW gap
    # closes to a hair), and part only at the root, round the Corona lens. One crest etch, no ribbing.
    blade_around = [(.25, .006, E)]
    for side, letter in ((1, 'P'), (-1, 'S')):
        for upper, label in ((1, 'shade'), (-1, 'sole')):
            skin(K, letter + ' bow ' + label, BOW, bow_skin(side, upper), ((), blade_around if upper > 0 else ()), .22,
                 ('shade2',), cheek=True, base=(30, 36))
    # The guard: dark gunmetal, one value step off the spine, standing free of it. Thin corona lines run in its two
    # recessed edge courses, as on the concept and the installed Eclipse rims.
    hoop_seams = [(i / 6 + .03, .003, E) for i in range(6)]
    band(K, 'Guard hoop', guard, hoop_seams,
         [(.07, CORONA_COURSE, B), (.93, CORONA_COURSE, B), (.50, .02, E)], .28, ('gunv',), wrap_base=88,
         bevel=HOOP_BEVEL)
    # Run 12 (Neon look on pc-out-1423r11: white tape clipping through the guard, a white tab behind TS): each corona line is
    # seated on the floor of its recessed edge course, built on the hoop's own stations and its own (across, inset) frame,
    # so it can never cut a plate. A closed ring (no end caps to stack into a tab), narrow, its lit top below the plate face.
    seated_corona(K, hoop_seams)
    band(K, 'Drive collar', drive, [(i / 6, .004, E) for i in range(6)],
         [(.12, .05, B), (.88, .05, B)], .16, ('shade',), wrap_base=64)

    for side, letter in ((1, 'P'), (-1, 'S')):
        # The four truss ends ride the belt's underside and the enclosed pressure spine.
        for end, s, theta in (('fore', 7.9, -1.10 if side > 0 else -2.13),
                              ('aft', 14.7, 1.06 if side > 0 else 2.08)):
            target = guard(theta, -.33 if end == 'fore' else .32, .23)   # run 13: deeper still (foreS poked out at .19)
            mount_strut(K, end + letter, (x(s), side*.94, -.18 if end == 'fore' else .25),
                        target, w=.34, r=.055, inv='guard_roots')
        mount_strut(K, 'Yoke' + letter, (x(17.9), side*.46, -.62),
                    drive(-1.20 if side > 0 else -math.pi+1.20, 0, .13), w=.28,
                    r=.05, inv='drive_yoke')

    # Fit the bearings onto the sloped belt while keeping the pivot upright for full traverse.
    for letter, theta in (('P', 1.6), ('S', 2.57)):
        p = Vector(guard(theta, -.29, .027))
        # Run 11: no tall pedestals stacked into a spire. Both guns ride the hoop's crown a quarter turn apart: the starboard
        # gun on a low saddle, the port gun on a short slim neck that just clears the rising hoop through its traverse.
        base = p + Vector((0, 0, .32 if letter == 'P' else .16))
        K.cyl('Faired bearing ' + letter, p - Vector((0, 0, .17)), base,
              .24 if letter == 'P' else .34, 'gunv', r1=.30 if letter == 'P' else .29, n=36)
        K.gun('T' + letter, base, 0, barrels=1, cal=.087, blen=1.26, size=.72,
              slot='T', weapon='gauss', inv='null_cannons',
              note='Fixed flared saddle, single tracking rail pair')
    for side, letter in ((1, 'P'), (-1, 'S')):
        K.spinal('A' + letter, (x(3.56), side*1.05, 0), 1.20,
                 r=.155, collar_r=.24, collar_len=.38, block_len=.27, block_r=.21,
                 slot='F', weapon='doom', inv='corona_arcs',
                 note='Fixed lens behind open cheeks')
    K.seat('AP', 'P bow shade', 'The port breech flange is bedded in the upper cheek, clear of the lens.',
           ['breech0_plate_mauve'])
    K.cyl('Spire footing', (x(7.50), 0, .83), (x(7.50), 0, 1.03),
          .32, 'gunv', r1=.24, n=32)
    K.gun('G1', (x(7.50), 0, 1.03), 0, barrels=2, cal=.047, blen=.64, size=.57,
          slot='T', weapon='gsentry', inv='null_spire')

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
        # Flush covers and short, baffled ports on the exterior metal.
        K.corewin('Archive_baffle%d' % i, (x(12.9), side*1.226, -.40), (0, side, 0),
                  .19, inv='archive_slits')
        K.vent('Heat_sink%d' % i, (x(16.95), side*1.389, .10), (0, side, 0),
               .45, .25, slats=5, inv='vents')
        K.hatch('Service_dock%d' % i, (x(15.55), side*1.287, -.38), (0, side, 0),
                .31, .23, inv='boarding')
        K.thruster('Brake%d' % i, (x(4.76), side*2.26, -.27), (.45, side*.893, 0),
                   r=.17, inv='brakes')
        name = 'port' if side > 0 else 'stbd'
        K.point('rcs', 'hp_rcs_%d' % i, (x(4.75), side*2.29, -.27), side=name)
        K.point('board', 'hp_board_%d' % i, (x(15.55), side*1.28, -.38), side=name)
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
        K.room('capacitor_bank_' + suffix, 'machinery', x(6.1), x(3.6), lo, hi, .27, .57)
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
    K.break_line('Guard peels', x(11.1), 'Curved side courses peel away between the roots',
                 path=[(x(s), z) for s, z in ((7.1, -.4), (8.6, -.65), (10.0, -.32),
                                                (12.5, .2), (15.1, .12))], kind='long')
    K.colour('Dark gunmetal machined metal, violet only in the lights', x(0), x(21), 'violet-black spine bands, gunmetal mandibles and guard, dark recessed courses')
    K.change('The guard drifts axially around its canted section', 'The oval closes lengthwise without filling the side windows.')
    K.change('Shoes rise out of the guard at the gun seats', 'The rail pairs stay clear of the shade at rest and across traverse.')
    K.change('Cheek lips form opposing machined skins', 'The Corona lenses have a real open bore.')
