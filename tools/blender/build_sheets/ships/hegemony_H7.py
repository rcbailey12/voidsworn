# hegemony_H7: the Picket frigate, the Meridian Directorate Navy's smallest escort (godot/rules/data/tables.json h_picket,
# "Directorate picket", class Frigate, 6.5 world units). Issue 1412. Shape of record: Muse run 3 (PR 1707):
# contrib/muse/design/class_family_hegemony_2026_11/picket_sheet.webp and picket_beauty.webp (copies in
# docs/ship_pipeline/build_sheets/hegemony_H7/concept_*.jpg). Rules: laser F (the Plasma cannon, 2 shots), flak T (Picket
# lasers, 3 shots); ability evasive; no hangar.
# Version 2, the merged Picket (Ryan, Nov 23 2026, R442): "i like the extra detail and additional plates/bumps/lights/ship
# accessories on opus but the shape and detail on astra with the engines, the radiator grills, the deep line cutouts in the
# ship for plates are much better". So the base is Astra's blind build (contrib/codex/picket_astra_1122/hegemony_H7A.py,
# PR 1745): its nine lofted cross-sections, the deep plate-line cuts, the paired nozzle pods, the slatted belly coolers with
# the removable centreline covers, the segmented light races broken at the boarding doors, its joints and insides (R443).
# On top sit the Opus H7 fittings (PR 1716): the bow face armour plates, retro and attitude thrusters, module latch rows
# against the joint collars, deck hatches on the centreline and the raised flak barbette plinth.
# Version 3 (Ryan, Nov 23 2026: the Opus fittings "seem like a different color or like they're patched on randomly"): the
# bright-framed window slits, the drone doors and the dark capacitor louvres are cut; what stays sits on Astra's structure.
# +X bow, +Y port, +Z up. Bow face x = +3.22, nozzle exits x = -3.25.

CODE = 'hegemony_H7'
NAME = 'Picket frigate (Meridian Directorate Navy escort)'
FACTION = 'Meridian Directorate (hegemony)'
CLASS = 'Frigate'
LENGTH = 6.5
GAME = "data.js h_picket (cls 'Frigate', 'Directorate picket'; the Godot rules table godot/rules/data/tables.json carries it); length from godot/render/hull_table.gd CLS_LEN['Frigate'] = 6.5; game folder H7_23 (AI_HULLS hegemony|Frigate)"
BEAUTY = 'docs/ship_pipeline/build_sheets/hegemony_H7/concept_beauty.jpg'
KIT = 'hegemony'
CONCEPT_SHEET = 'docs/ship_pipeline/build_sheets/hegemony_H7/concept_sheet.jpg'
CONCEPT_VIEWS = dict(top=dict(box=(1290, 45, 1700, 1180), largest=True, flip=False, rot=90), side=dict(box=(80, 735, 1100, 950), largest=True, flip=False))
CROPS = [('bow (the blunt face and the casemate)', (380, 620, 1000, 950)), ('midships (the receiver and the barbette)', (650, 380, 1300, 850)),
         ('stern (the taper and the nozzle pods)', (1100, 280, 1600, 700))]
SHEET = dict(version=5, round='Picket v3 dart with the Meridian machined skin and intake', date='2026-12-05', blend='1412-pilot-r5',
             blend_where='Blender 4.5, Cycles CPU build-sheet proof; `build.py hegemony_H7 <out> render` rebuilds it from this file',
             before='Run 4 Picket', before_note='The same dart and fittings, with a separate layer of panels over the hull.',
             during='Run 4 passed the fit check. The geometry probe separately checks the overlapping deck layers that the fit check did not flag.')

# Astra's loft (station x, half beam, deck height), stern first. The last two strips turn in to show the drive pods; every
# lower chine ends on the same belly datum.
STATIONS = [
    (-2.89, .87, .31), (-2.38, 1.06, .35), (-1.65, 1.135, .38),
    (-.52, 1.15, .38), (.38, 1.145, .36), (1.12, 1.06, .32),
    (1.92, .88, .26), (2.59, .68, .20), (3.22, .465, .15),
]
SOLE = -.33
SEAMS = (-1.76, 1.57)
SHELL = .041
FACE = 3.22
BARB = (-.81, .08, .36)          # the flak barbette plinth: x, height, radius
BAND = .09                      # half width of each dark segment collar
REGISTER = (-2.66, -2.10, -1.31, -.40, .14, .71, 1.31, 1.98, 2.42)
INTAKE_START = 2.63
INTAKE_DEPTH = .068


def station(x):
    for a, b in zip(STATIONS, STATIONS[1:]):
        if x <= b[0]:
            u = max(0, (x - a[0]) / (b[0] - a[0]))
            return tuple(a[i] + u * (b[i] - a[i]) for i in (1, 2))
    return STATIONS[-1][1:]


def deck_z(x):
    return station(x)[1]


def ring(x):
    w, z = station(x)
    return [(x, y, h) for y, h in (
        (-.83*w, z), (.83*w, z), (w, .036), (w, -.09),
        (.87*w, SOLE + .055), (.77*w, SOLE), (-.77*w, SOLE),
        (-.87*w, SOLE + .055), (-w, -.09), (-w, .036))]


def face_point(x, j, u, depth=0.):
    from mathutils import Vector
    pts = ring(x)
    a, b = (Vector(pts[i]) for i in (j, (j+1) % len(pts)))
    normal = Vector((0., a.z-b.z, b.y-a.y)).normalized()
    return a.lerp(b, u) - normal*depth


def facet(x, side, frac=.5):
    """a point on the upper facet (deck edge to the flank band) at x, frac 0 at the deck edge, and its outward normal"""
    from mathutils import Vector
    w, z = station(x)
    ya, za, yb, zb = .83*w, z, w, .036
    p = Vector((x, side*(ya + (yb-ya)*frac), za + (zb-za)*frac))
    n = Vector((0, side*(za-zb), yb-ya)).normalized()
    return p, n


def frame(K, name, x, width, inside):
    """A transverse frame with a clear passage all the way through."""
    outer = [(y * .93, z * .89) for _, y, z in ring(x)]
    inner = [(y * .83, z * .75) for y, z in outer]
    n = len(outer)
    verts = [(u, y, z) for u in (x-width/2, x+width/2)
             for loop in (outer, inner) for y, z in loop]
    faces = []
    for i in range(n):
        j = (i + 1) % n
        faces.extend([(i, j, 2*n+j, 2*n+i), (n+j, n+i, 3*n+i, 3*n+j),
                      (j, i, n+i, n+j), (2*n+i, 2*n+j, 3*n+j, 3*n+i)])
    return K._obj(name, verts, faces, 'frame', inside=inside)


def engraving(face):
    """Rectangular cutters in the loft chart: station x and fraction across this face."""
    cuts = []

    def slot(x0, x1, u0, u1, wall_x, wall_u, depth, material='dark'):
        cuts.append(((x0, x0+wall_x, x1-wall_x, x1), (u0, u0+wall_u, u1-wall_u, u1), depth, material))

    if face in (2, 8):  # the vertical race gets no other dressing
        return cuts
    lanes = (.23, .77) if face in (0, 5) else (.5,)
    lip = .008 if face in (0, 5) else .025
    for a, b in zip((-2.83, SEAMS[0]+BAND, SEAMS[1]+BAND), (SEAMS[0]-BAND, SEAMS[1]-BAND, 2.55)):
        for u in lanes:
            slot(a, b, u-lip, u+lip, .018, lip*.65, .014)
    for x in REGISTER:
        slot(x-.017, x+.017, .055, .945, .010, .025, .014)
    if face in (0, 1, 9):
        # Paired counterbores sit at sheet edges, not in randomly divided cells.
        for x in (-2.68, -2.12, -1.34, -.38, .17, .74, 1.28, 1.95, 2.38):
            for u in ((.16, .84) if face == 0 else (.35, .65)):
                dx, du = .027, .017 if face == 0 else .045
                slot(x-dx, x+dx, u-du, u+du, .010, du*.55, .010, 'hmetal')
    if face in (0, 1, 9):
        # Access ways run along the paired systems trays, on repeatable
        # frames and clear of the centreline fittings. The cut has a
        # contrasting steel return and a dark floor, not a painted grille.
        paths = ((.29, .41), (.59, .71)) if face == 0 else ((.24, .76),)
        for x in (-1.46, -.24, .56, 2.13):
            for u0, u1 in paths:
                slot(x-.125, x+.125, u0, u1, .028, .027, .022)
    if face == 0:
        # The bow's open field window, at frigate scale. Its milled floor
        # carries the chilled intake contacts, ahead of the hatch and above
        # the unchanged plasma bores. Neither light projects onto the roof.
        slot(INTAKE_START, 3.12, .21, .79, .070, .085, INTAKE_DEPTH, 'dark')
    return cuts


def machined_skin(K):
    """Cut one continuous skin chart, rather than stack panels over a second deck."""
    import bmesh
    from kit import mat
    from mathutils import Vector

    verts, faces, finish, index = [], [], [], {}
    n = len(ring(FACE))
    cutters = [engraving(j) for j in range(n)]
    bands = {s+d for s in SEAMS for d in (-BAND, -.062, -.022, .022, .062, BAND)}
    # Share station cuts across chines, and weld each chart's boundary to its neighbour.
    xs = sorted({round(x, 7) for x in ({x for x, _, _ in STATIONS} | bands
                                       | {x for cuts in cutters for a, _, _, _ in cuts for x in a})})

    def vertex(key, p):
        if key not in index:
            index[key] = len(verts)
            verts.append(tuple(p))
        return index[key]

    def mesh_face(ids, material):
        faces.append(tuple(ids))
        finish.append(material)

    def ramp(t, limits):
        a, b, c, d = limits
        return max(0., min(1., (t-a)/(b-a), (d-t)/(d-c)))

    def milling(x, u, cuts):
        return max(((depth * min(ramp(x, a), ramp(u, b)), depth, material) for a, b, depth, material in cuts),
                   default=(0., 0., 'hgrey'))

    def band_depth(x, u):
        d = min(abs(x-s) for s in SEAMS)
        return .012 * max(0., min(1., (BAND-d)/.028, u/.055, (1-u)/.055))

    stern = []
    outer = ring(FACE)
    bore = [(-.265, .070), (.265, .070), (.275, .060), (.275, -.125), (.265, -.14),
            (.245, -.14), (-.245, -.14), (-.265, -.14), (-.275, -.125), (-.275, .060)]
    for j, cuts in enumerate(cutters):
        k = (j+1) % n
        us = sorted({round(u, 7) for u in ({0., .055, .945, 1.} | {u for _, b, _, _ in cuts for u in b})})
        # Each surface region is cut only toward the hull. The outer corners
        # stay on the original loft, including the flat sole and the dart tip.
        ids = []
        for x in xs:
            ids.append([vertex((x, round((j+u) % n, 8)),
                               face_point(x, j, u, max(milling(x, u, cuts)[0], band_depth(x, u)))) for u in us])
        for i, (a, b) in enumerate(zip(xs, xs[1:])):
            x = (a+b)/2
            active_band = next((abs(x-s) for s in SEAMS if abs(x-s) < BAND), None)
            for q, (c, d) in enumerate(zip(us, us[1:])):
                u = (c+d)/2
                depth, floor, material = milling(x, u, cuts)
                if active_band is not None:
                    material = 'dark' if active_band < .022 else ('hmetal' if active_band > .062 else 'hgrey2')
                elif depth < .003:
                    material = 'hgrey'
                elif .011 < floor < INTAKE_DEPTH and depth < floor - .001:
                    material = 'hmetal'
                elif floor == INTAKE_DEPTH and depth < floor - .001:
                    material = 'hgrey2'
                mesh_face((ids[i][q], ids[i+1][q], ids[i+1][q+1], ids[i][q+1]), material)
        stern.extend(ids[0][:-1])
        a, b = (Vector((FACE, *bore[i])) for i in (j, k))
        inner = [vertex(('mouth', round((j+u) % n, 8)), a.lerp(b, u)) for u in us]
        for q in range(len(us)-1):
            mesh_face((ids[-1][q], inner[q], inner[q+1], ids[-1][q+1]), 'hgrey')
    mesh_face(stern, 'hgrey2')
    # The existing Meridian stack keys its short-range metal wear by the
    # panel mesh name. Here it follows the actual engraved edges on one skin.
    ob = K._obj('H7_dart_panels_skin', verts, faces, 'hgrey', recalc_normals=False)
    slots = {'hgrey': 0}
    for zone in ('hgrey2', 'dark', 'hmetal'):
        slots[zone] = len(ob.data.materials)
        ob.data.materials.append(mat(zone))
    for poly, zone in zip(ob.data.polygons, finish):
        poly.material_index = slots[zone]
    # The rectangular tool paths share a station grid. Dissolve the flat
    # grid edges between matching finishes, keeping every cut and lip.
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.dissolve_limit(bm, angle_limit=.0025, verts=list(bm.verts), edges=list(bm.edges),
                             delimit={'MATERIAL'})
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()
    # Let the kit finish this continuous milled skin without touching the
    # separately finished break collars or the recessed blue bow intake.
    finish_faces = ob.data.attributes.new('meridian_milled_skin', 'FLOAT', 'FACE')
    finish_faces.data.foreach_set('value', [
        float(p.center.x < INTAKE_START and all(abs(p.center.x - x) >= BAND for x in SEAMS))
        for p in ob.data.polygons
    ])
    skin = ob.modifiers.new('shell', 'SOLIDIFY')
    skin.thickness = SHELL
    skin.offset = -1
    return ob


def joint_and_intake_inlays(K):
    # The Meridian paint stack reads the physical bandseam parts as the joints.
    # These runners sit inside the milled grooves, never on the skin plane.
    def inlay(face, x0, x1, u0, u1, depth):
        return [face_point(x, face, u, depth) for x, u in ((x0, u0), (x1, u0), (x1, u1), (x0, u1))]

    def seated(name, sheets, zone, thickness):
        verts, faces = [], []
        for top in sheets:
            start = len(verts)
            a, b, _, d = top
            inset = (b-a).cross(d-a).normalized() * thickness
            verts.extend(top + [p-inset for p in top])
            faces.extend(tuple(start+i for i in q) for q in ((0, 1, 2, 3), (7, 6, 5, 4),
                         (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)))
        K._obj(name, verts, faces, zone, recalc_normals=False)

    for i, x in enumerate(SEAMS):
        sheets = [inlay(face, x-.018, x+.018, .055, .945, .008) for face in range(len(ring(x)))]
        seated('H7_bandseam_%d' % i, sheets, 'dark', .009)
    for i, (x0, x1) in enumerate(((2.81, 2.845), (2.91, 2.945))):
        for side, (u0, u1) in enumerate(((.32, .48), (.52, .68))):
            seated('H7_intake_lens_%d_%d' % (i, side), [inlay(0, x0, x1, u0, u1, INTAKE_DEPTH-.006)], 'hblue', .011)


def shell(K):
    K.hull_sections = [(x, w, w, SOLE, z, .07, .07) for x, w, z in reversed(STATIONS)]
    K.mass('Hull: the three-module dart', machined_skin(K), 'chamfered pressure hull')
    joint_and_intake_inlays(K)
    for side in (-1, 1):
        runs = [(-2.876, SEAMS[0]-BAND), (SEAMS[0]+BAND, -.15), (.19, SEAMS[1]-BAND), (SEAMS[1]+BAND, FACE-.014)]
        for i, (a, b) in enumerate(runs):
            xs = [a] + [x for x, _, _ in STATIONS if a < x < b] + [b]
            pts = [(x, side*(station(x)[0]+.003), -.028) for x in xs]
            normal = [(0, side, 0)] * len(xs)
            K.strip('race_%s_%d' % (side, i), pts, .081, .008, normal, 'htrim')
            K.strip('light_%s_%d' % (side, i), [(x, y+side*.009, z) for x, y, z in pts], .023, .004, normal, 'hblue')
    K.mark('dart', 'hull', ['facet', 'step', 'chamfer'])
    K.mark('blue_line', 'band', ['band', 'seam', 'strip'])
    K.box('H7_casemate_backplate', 2.915, 2.935, -.285, .285, -.155, .086, 'hgrey2', ch=.01, grp='hull')
    for k, (y0, y1, z0, z1) in enumerate(((-.3, .3, .085, .13), (-.3, .3, -.29, -.165))):
        K.box('H7_bowplate_%d' % k, FACE - .005, FACE + .022, y0, y1, z0, z1, 'hgrey', ch=.008, grp='hull')
    K.mark('bow_face', 'hull', ['facet', 'step', 'chamfer'])
    K.mark('module_bands', 'band', ['band', 'seam', 'strip'])
    K.mark('bow_intake', 'hull', ['facet', 'step', 'chamfer', 'opening'])
    for inv in ('deck_panels', 'flank_panels', 'belly_panels'):
        K.mark(inv, 'plate', ['panel', 'seam', 'module'])


def machinery(K):
    import math
    from kit import HP
    K.gun('bow', (2.94, 0, -.035), 0, 0, slot='F', weapon='laser', barrels=2, cal=.052, fixed=True, inv='casemate',
          part=HP.casemate(.28, w=.55, h=.21, cal=.052, out=.025),
          note='the Plasma cannon (laser F, 2 shots): two short bores in a lined recess in the blunt bow face')
    K.features[-1]['what'] = 'plasma cannon, twin casemate in the bow face (fixed)'
    # Opus: a low eight-sided plinth under the flak turret
    bx, bh, br = BARB
    zd = deck_z(bx)
    oct_ = [(bx + br*math.cos(math.pi/8 + k*math.pi/4), br*math.sin(math.pi/8 + k*math.pi/4)) for k in range(8)]
    pv, pf = HP._poly_prism(oct_, zd - .04, zd + bh, inset=.03)
    K.mass('Flak barbette plinth', K._obj('H7_barbette', pv, pf, 'hgrey2', grp='hull'), 'recessed grey', note='the low faceted barbette the Picket lasers turn on')
    pv, pf = HP._poly_prism([(bx + (x-bx)*1.02, y*1.02) for (x, y) in oct_], zd + bh*.4, zd + bh*.6)
    K._obj('H7_barbetteband', pv, pf, 'htrim', grp='hull')
    K.mark('barbette', 'tier', ['face', 'roof', 'opening'], fid='barbette_plinth')
    K.gun('dorsal', (bx, 0, zd + bh), 0, 5, slot='T', weapon='flak', barrels=3, cal=.035, blen=.25, size=.75, inv='barbette',
          note='the Picket lasers (flak T, 3 shots over 3 emitters) on the raised dorsal barbette')
    K._surface_part('receiver', HP.antenna(.12, L=.38, t=.075), (1.10, 0, deck_z(1.10)+.008), (0, 0, 1), (1, 0, 0),
                    'sensor_fin', 'low swept sensor', 'antenna', 'picture', 'the one low sensor receiver, ahead of the barbette')
    for i, side in enumerate((-1, 1)):
        sn = 'p' if side > 0 else 's'
        y = side * .485
        K.engine('drive'+str(i), (-3.25, y, -.004), .245, .65, bell=1, kw=dict(w=.50, h=.49, vane_start=.15), inv='engines',
                 note='rectangular nozzle pod seated in the stern')
        K.features[-1]['what'] = 'engine, rectangular nozzle 0.50 x 0.49'
        K.vent('intake'+str(i), (-2.35, y, deck_z(-2.35)+.019), (0, 0, 1), .27, .45, slats=6, inv='vents', note='drive feed louvre')
        K.hatch('transfer'+str(i), (.02, side*station(.02)[0], -.035), (0, side, 0), .21, .19, inv='hatches',
                note='boarding door: the waist light breaks round it')
        for j, x in enumerate((-2.22, -1.17, .02, 1.10, 2.12)):
            K.vent('cooler%d_%d' % (i, j), (x, side*station(x)[0]*.49, SOLE-.015), (0, 0, -1), .19, .32, slats=5, inv='coolers',
                   note='slatted cooler cassette on the belly')
        K.thruster('Q1'+sn, (FACE+.004, side*.395, -.035), (1, 0, 0), inv='thrusters', r=.05,
                   note='retro thruster on the bow face beside the casemate (lore 3.4; the evasive burn)')
        K.features[-1]['what'] = 'retro thruster, two rectangular nozzles'
        for q, x in (('Q2', 2.3), ('Q3', -2.6)):
            p, nrm = facet(x, side, .5)
            K.thruster(q+sn, tuple(p + nrm*.004), tuple(nrm), inv='thrusters', r=.08, note='attitude thruster on the upper facet')
            K.features[-1]['what'] = 'attitude thruster, two rectangular nozzles'
        # the latch rows sit against each joint collar and run along it, so they read as part of the joint, not scattered
        for k, xs in enumerate(SEAMS):
            for d in (.12, -.12):
                x = xs + d
                K.organ('LW%d%s%s' % (k, sn, 'f' if d > 0 else 'a'), HP.latch(n=3, pitch=.12, w=.07), (x, side*.42, deck_z(x)+.004), (0, 0, 1),
                        fwd=(1, 0, 0), inv='latches', what='module latch row (3 clamps)', kind='latch', note='locks two hull modules together across the joint')
    K.hatch('H1', (2.45, 0, deck_z(2.45)+.004), (0, 0, 1), .26, .2, inv='hatches', note='deck hatch over the cannon room')
    K.hatch('H2', (.3, 0, deck_z(.3)+.004), (0, 0, 1), .26, .2, inv='hatches', note='deck hatch to the control deck')
    K.hatch('H3', (-2.55, 0, deck_z(-2.55)+.004), (0, 0, 1), .26, .2, inv='hatches', note='deck hatch to the drive room')
    # A flat, bolted race cover between the paired heat exchangers (Astra).
    for j, (a, b) in enumerate(((-2.65, -1.80), (-1.72, -.61), (-.57, .53), (.57, 1.53), (1.61, 2.48))):
        K.box('belly_spine_'+str(j), a, b, -.115, .115, SOLE-.032, SOLE+.01, 'htrim', ch=.022)
        for side in (-1, 1):
            K.box('sole_runner_%d_%d' % (j, side), a+.035, b-.035, side*.095-.012, side*.095+.012, SOLE-.041, SOLE-.026, 'hmetal', ch=.004)
    K.mark('belly_floor', 'hull', ['facet', 'step', 'chamfer'])


def interior(K):
    for n, (a, b) in enumerate(zip((-2.80, *SEAMS), (*SEAMS, 2.88))):
        K.deck(str(n), -.145, a+.032, b-.032, inset=.25, t=.034)
    for i, x in enumerate((-2.6, SEAMS[0], -.70, .45, SEAMS[1], 2.51)):
        name = 'F'+str(i + 1)
        frame(K, 'in_bh_'+name, x, .068, True)
        K.inside.append(dict(kind='bulkhead', name=name, x=x))
    for x, room, kind in ((-2.27, 'drive', 'engroom'), (-1.25, 'reactor', 'core'),
                          (-.25, 'control', 'bridge'), (.73, 'sensors', 'hcorr'),
                          (1.88, 'capacitors', 'magazine'), (2.52, 'feed', 'hrack')):
        width = station(x)[0]
        for s in (-1, 1):
            y = s*.52*width
            K.room(room+str(s), kind, x-.18, x+.18, y-.10, y+.10, -.13, .072)
            K.room(room+'_light'+str(s), 'hemerg', x-.16, x+.16, y-.016, y+.016, .145, .158)
    K.armour('belly', SHELL, 'Flat sole, chamfered bilges and replaceable cooler cassettes.')
    for n, (x, side, section) in enumerate(zip(SEAMS, (-1, 1), ('eng', 'prow'))):
        w = station(x)[0]
        K.break_line('ring'+str(n), x, 'Navy module joint at an open transverse frame.',
                     path=[(x, -w), (x+.035, -w*.4), (x-.024, w*.4), (x, w)])
        K.point('breach', 'hp_breach_'+str(n), (x, side*w, -.05), side='P' if side > 0 else 'S', section=section)
    # the note goes after the break lines, so the sheet's break line table stays one table
    K.inside.append(dict(kind='note', name='insides', note='Insides through the hull, hidden until a piece breaks: feed racks and capacitor banks forward, sensors, control and the reactor midships, the drive racks aft, a deck through each module, open frames, blue emergency strips on the racks. The Navy breaks in modules at its joints (factions.md).'))
    for n, side in enumerate((-1, 1)):
        tag = 'P' if side > 0 else 'S'
        K.point('rcs', 'hp_rcs_'+str(n), (FACE+.05, side*.395, -.035), side=tag)
        K.point('board', 'hp_board_'+str(n), (.02, side*station(.02)[0], -.035), side=tag)
    K.point('core', 'hp_core', (-1.25, 0, -.04))


def build(K):
    import kit
    kit.MATS.update(kit.HP.MATS)
    K.hull_rounded = False
    shell(K)
    machinery(K)
    interior(K)
    K.colour('Navy grey and steel-blue trim', -3.25, 3.25, 'outer armour and panel edges')
    K.colour('Implant blue', -2.89, 3.22, 'segmented flank race')
    K.colour('no rust, no warm light, no asymmetry', -3.25, 3.25, 'factions.md Never')
    K.change('The hull, its plate-line cuts, the nozzle pods, the belly coolers and covers, the light races and the joints are Astra\'s blind build (hegemony_H7A, PR 1745)',
             'Ryan, Nov 23 2026 (R442): Astra\'s shape, engines, radiator grills and deep plate-line cutouts are better; R443 adopts the method')
    K.change('The Opus fittings sit on that hull, placed on its structure: bow face plates round the mouth, retro thrusters at the face corners, attitude thrusters on the bevels, latch rows against the joint collars, deck hatches on the centreline and a raised barbette plinth',
             'Ryan, Nov 23 2026 (R442): he likes the extra plates, bumps, lights and accessories of the Opus build; every part has a job (R221)')
    K.change('Flat belly through all three modules', 'Ryan, Nov 22 2026: flatten the speedboat keel into a space hull (rule 4.1)')
    K.change('The armour skin now carries the seams and counterbores itself, at or below the loft datum',
             'R540 and R551: three long deck courses taper with the dart, with cuts on the frame register rather than a patchwork of overlaid plates')
    K.change('A blue-lit intake is milled into the bow above the fixed plasma casemate, with dark segment bands inset at the original break joints',
             'Carry the approved H10_23 family cues at frigate scale with the same kit finish, without changing the outline, cannon, or break paths')
    K.fix('Run 4 panels lay almost on top of the midship deck, including the patch aft of the flak plinth',
          'Remove the second deck layer. The continuous hull mesh now owns the plate caps, seams and counterbores.')
    K.change('Three visible flak emitters on a low eight-sided plinth', 'designs.md: three emitters; the plinth lifts their firing plane over the receiver (R240)')
    K.change('No drone doors, window slits or deck louvres over the capacitors: Astra\'s light races and boarding doors carry the lights and the access',
             'Ryan, Nov 23 2026: the added Opus fittings read as a different colour and patched on at random; fewer, placed with intent (R442 follow-up)')
    K.open_item('Stencil marks and the steel-blue trim tone are paint (the Hegemony stack), not modelled')


INV_NOTES = {}
