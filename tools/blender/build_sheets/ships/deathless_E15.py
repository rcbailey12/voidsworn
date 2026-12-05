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
SHEET = dict(version=5, round='Gatehouse pilot r9', date='2026-12-05', blend='recipe stage 4')

TAU = 2 * math.pi
CANT = math.radians(24)


def x(s):
    return LENGTH / 2 - s


def stepped(count, lip=.035):
    """Equal face courses with beveled, recessed joins, including the seam at a closed wrap."""
    samples = [(0, 1)]
    for n in range(count):
        samples.append(((n + 2 * lip) / count, 0))
        samples.append(((n + .33) / count, 0))
        samples.append(((n + .67) / count, 0))
        samples.append(((n + 1 - 2 * lip) / count, 0))
        samples.append(((n + 1 - lip) / count, 1))
        if n + 1 < count:
            samples.append(((n + 1 + lip) / count, 1))
    return samples


def closed_loft(K, name, rings, material, inside=False):
    """One welded ring, with no cap or duplicated seam at the end of the sweep."""
    n = len(rings[0])
    vertices = [p for section in rings for p in section]
    faces = [(i*n+j, i*n+(j+1)%n, ((i+1)%len(rings))*n+(j+1)%n, ((i+1)%len(rings))*n+j)
             for i in range(len(rings)) for j in range(n)]
    return K._obj(name, vertices, faces, material, inside=inside, smooth=True)


def recess_finish(ob, cuts):
    """Finish the groove floor dark and its cut shoulders as honed metal."""
    from kit import mat

    floor = len(ob.data.materials)
    ob.data.materials.append(mat('dark'))
    shoulder = len(ob.data.materials)
    ob.data.materials.append(mat('lilac'))
    for face in ob.data.polygons:
        if len(face.vertices) != 4:
            continue  # The end caps are not part of a machined course.
        lowered = sum(cuts[i] for i in face.vertices)
        if lowered:
            face.material_index = floor if lowered == 4 else shoulder


def guard(theta, across, inset=0):
    """A canted bow section swept fore and aft into an oval in plan, not a tilted planar washer."""
    c, h = math.cos(theta), math.sin(theta)
    y, z = (2.62 - inset) * c, (1.77 - inset) * h
    s = 10.625 + 3.36 * h + across * (1.32 + .09 * h * h)
    aft = max(0, (h-.44)/.56)
    drop = 1.62 * aft * aft * (3-2*aft)
    crown = .30 * math.exp(-((h-.47)/.32)**2)
    return x(s), y * math.cos(CANT) + z * math.sin(CANT), (
        .36 - y * math.sin(CANT) + z * math.cos(CANT) + crown - drop)


def drive(theta, across, inset=0):
    y = (2.16 - inset) * math.cos(theta)
    z = (1.25 - inset) * math.sin(theta)
    return x(18.35 + .50*z + .325*across), y, z


def band(K, name, point, courses, strips, depth):
    """Groove floors and their shoulders are part of the band's solid skin."""
    rails = stepped(strips) + [(1, 1)]
    wrap = stepped(courses)
    # Finish the closed course on both sides of its groove before welding back to t=0.
    segments, cut_masks = [], []
    for t, cut in wrap:
        theta = TAU * t
        face = [point(theta, 2*u-1, .033 * max(cut, g)) for u, g in rails]
        root = [point(theta, 2*u-1, depth - .018 * max(cut, g)) for u, g in reversed(rails)]
        segments.append(face + root)
        cut_masks.extend(max(cut, g) for _, g in rails + rails[::-1])
    ob = closed_loft(K, name, segments, 'violet')
    recess_finish(ob, cut_masks)
    K.mass(name, ob, 'violet machined plate over dark cut floors')
    K.mark(name, 'ring', ['closed liner', 'recessed seams', 'band edges'])
    return ob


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
BOW = [(0, .12, .065, 1.00, .275), (.45, .60, .13, 1.04, .268), (1.3, .87, .20, 1.13, .282),
       (2.4, 1.00, .27, 1.22, .284), (3.3, 1.01, .32, 1.30, .22), (4.5, .97, .34, 1.38, .09),
       (5.9, .75, .32, 1.30, .03), (7, .36, .20, 1.19, .025)]


def skin(K, name, stations, layout, tiles, shell, material='shade2', cheek=False):
    """Wrap the exterior in face-following cuts instead of laying a second grid on the skin."""
    a, b = stations[0][0], stations[-1][0]
    crossings = stepped(tiles[0], .033) + [(1, 1)]
    around = stepped(tiles[1], .058)
    rings, cut_masks = [], []
    for u, cut in crossings:
        s = a + (b - a)*u
        data = blend(stations, s)
        depth = .033 * min(1, (s + .20)/.90) if cheek else .033
        rings.append([layout(s, data, TAU * t, depth*max(cut, g)) for t, g in around])
        cut_masks.extend(max(cut, g) for _, g in around)
    ob = K.loft_rings(name, rings, material)
    recess_finish(ob, cut_masks)
    for face in ob.data.polygons:
        face.use_smooth = len(face.vertices) == 4
    if cheek:
        # A constant normal offset folds the thin tips through themselves.
        # Taper the liner with the cheek's real local section instead.
        liner = []
        for i in range(1, 34):
            s = a + (b-a)*i/34
            width, height, centre, gap = data = blend(stations, s)
            depth = min(shell, width*.55, height*.60)
            liner.append([layout(s, data, t*TAU/32, depth) for t in range(32)])
        K.loft_rings(name + ' liner', liner, 'dark')
    else:
        mod = ob.modifiers.new('skin', 'SOLIDIFY')
        mod.thickness, mod.offset = shell, -1
    K.mass(name, ob, material + ' machined plate over dark cut floors')
    return ob


def spine_skin(s, data, t, cut):
    w, low, high = data
    c, h = math.cos(t), math.sin(t)
    return x(s), math.copysign(abs(c)**.72, c) * max(.01, w-cut), (
        (high+low)/2 + math.copysign(abs(h)**.78, h)*max(.01, (high-low)/2-cut))


def bow_skin(side, upper):
    def place(s, data, t, cut):
        width, height, centre, gap = data
        c, h = math.cos(t), math.sin(t)
        y = centre + (width - cut) * c
        z = gap + height + (height-cut)*h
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

    # The spine, hoop and the twin cheek pairs are separately serviceable, closed armour masses.
    skin(K, 'Hull pressure spine', SPINE, spine_skin, (13, 8), .18)
    for side, letter in ((1, 'P'), (-1, 'S')):
        for upper, label in ((1, 'shade'), (-1, 'sole')):
            skin(K, letter + ' bow ' + label, BOW, bow_skin(side, upper), (8, 8), .22, 'violet', cheek=True)
    band(K, 'Guard hoop', guard, 22, 3, .28)
    band(K, 'Drive collar', drive, 24, 3, .16)

    for side, letter in ((1, 'P'), (-1, 'S')):
        # The four truss ends ride the belt's underside and the enclosed pressure spine.
        for end, s, theta in (('fore', 7.9, -1.10 if side > 0 else -2.13),
                              ('aft', 14.7, 1.06 if side > 0 else 2.08)):
            target = guard(theta, -.33 if end == 'fore' else .32, .15)
            mount_strut(K, end + letter, (x(s), side*.94, -.18 if end == 'fore' else .25),
                        target, w=.34, r=.055, inv='guard_roots')
        mount_strut(K, 'Yoke' + letter, (x(17.9), side*.46, -.62),
                    drive(-1.20 if side > 0 else -math.pi+1.20, 0, .13), w=.28,
                    r=.05, inv='drive_yoke')

    # Fit the bearings onto the sloped belt while keeping the pivot upright for full traverse.
    for letter, theta in (('P', .78), ('S', 2.57)):
        p = Vector(guard(theta, -.29, .027))
        base = p + Vector((0, 0, .57 if letter == 'P' else .31))
        K.cyl('Faired bearing ' + letter, p - Vector((0, 0, .17)), base,
              .39, 'violet', r1=.28, n=36)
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
          .32, 'violet', r1=.24, n=32)
    K.gun('G1', (x(7.50), 0, 1.03), 0, barrels=2, cal=.047, blen=.64, size=.57,
          slot='T', weapon='gsentry', inv='null_spire')

    for i, side in enumerate((1, -1)):
        K.engine('E%d' % i, (x(21), side*1.30, 0), .71, 2.85, bell=1,
                 body_r=.66, rings=3, nose='flat', inv='twin_bells',
                 kw=dict(seg=36, machined=True), note='Cut bell courses and rolled lip')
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
                ('eng', (x(18.8), .54, 1.21) if side > 0 else (x(15.8), -.97, .60)))):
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
    K.colour('Dark violet machined metal', x(0), x(21), 'spine, shades, collar and fittings')
    K.change('The guard drifts axially around its canted section', 'The oval closes lengthwise without filling the side windows.')
    K.change('Shoes rise out of the guard at the gun seats', 'The rail pairs stay clear of the shade at rest and across traverse.')
    K.change('Cheek lips form opposing machined skins', 'The Corona lenses have a real open bore.')
