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
SHEET = dict(version=8, round='Picket v3 dart plated bow to stern, plates fitted to every fitting, dark framed collars', date='2026-12-06', blend='1412-pilot-r8',
             blend_where='Blender 4.5, Cycles CPU build-sheet proof; `build.py hegemony_H7 <out> render` rebuilds it from this file',
             before='Run 7 Picket', before_note='Flush plates midships, but the bow, fin and stern shredded into crumbs round padded keep-out circles, glossy trim plates baked black, and the collars read as pale blue stripes.',
             during='Run 8 passed the fit check, the stage 4 audit, the sheet contract, check_export and the death seam check in the cloud.')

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
COLLAR = (.026, .084)            # run 8: the framed trim collars either side of each seam (from, to), inside the band
REGISTER = (-2.66, -2.10, -1.31, -.40, .14, .71, 1.31, 1.98, 2.42)
INTAKE_X = (2.63, 3.10)          # run 7: the recessed ion intake through the bow deck, aft and forward walls
INTAKE_U = .58                   # its width as a fraction of the deck face
INTAKE_DEPTH = .072
PANEL_PITCH = .32                # the flush plate register, a little finer than the Cordon's .36 on the smaller hull
PLATE_TOP = .008                 # run 8: the plate caps' rise over the skin (module_panels rise at unit .68); deck fittings sit on it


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
    # The two forward rings pass below the recessed intake.
    outer = [(y * .93, z * (.60 if x >= SEAMS[1] and z > 0 else .89)) for _, y, z in ring(x)]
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


def intake_outline(x):
    """the half width of the bow intake opening at station x (a fixed fraction of the deck, so it tapers with the dart)"""
    return INTAKE_U * .83 * station(x)[0]


def machined_skin(K):
    """The plain pressure hull under the plates: one loft with the module collars grooved in and the intake opened through.
    Run 7: the deck and flank finish comes from real flush plates laid on this skin (HP.module_panels, as H8 and H10), not
    from cuts in a dissolved skin, so nothing here is milled except the two collar grooves."""
    from kit import mat
    from mathutils import Vector

    verts, faces, finish, index = [], [], [], {}
    n = len(ring(FACE))
    bands = {s+d for s in SEAMS for d in (-BAND, -.062, -.022, .022, .062, BAND)}
    xs = sorted({round(x, 7) for x in ({x for x, _, _ in STATIONS} | bands | set(INTAKE_X))})
    # the deck face is cut at the intake's sides so the opening is a clean hole in the grid, never a carved notch
    lip = .5 - INTAKE_U / 2

    def vertex(key, p):
        if key not in index:
            index[key] = len(verts)
            verts.append(tuple(p))
        return index[key]

    def mesh_face(ids, material):
        faces.append(tuple(ids))
        finish.append(material)

    def band_depth(x, u):
        d = min(abs(x-s) for s in SEAMS)
        return .012 * max(0., min(1., (BAND-d)/.028, u/.055, (1-u)/.055))

    stern = []
    bore = [(-.265, .070), (.265, .070), (.275, .060), (.275, -.125), (.265, -.14),
            (.245, -.14), (-.245, -.14), (-.265, -.14), (-.275, -.125), (-.275, .060)]
    for j in range(n):
        k = (j+1) % n
        us = sorted({0., .055, .945, 1.} | ({round(lip, 7), round(1-lip, 7), .25, .75} if j == 0 else {.5}))
        ids = []
        for x in xs:
            ids.append([vertex((x, round((j+u) % n, 8)), face_point(x, j, u, band_depth(x, u))) for u in us])
        for i, (a, b) in enumerate(zip(xs, xs[1:])):
            x = (a+b)/2
            active_band = next((abs(x-s) for s in SEAMS if abs(x-s) < BAND), None)
            for q, (c, d) in enumerate(zip(us, us[1:])):
                u = (c+d)/2
                if j == 0 and INTAKE_X[0] < x < INTAKE_X[1] and lip < u < 1-lip:
                    continue        # the intake opening: the well below carries the floor and walls
                material = 'hgrey'
                if active_band is not None:
                    # run 8: the whole groove is dark; the framed htrim collar tubes (collars()) sit on its shoulders, as on H8
                    material = 'dark'
                mesh_face((ids[i][q], ids[i+1][q], ids[i+1][q+1], ids[i][q+1]), material)
        stern.extend(ids[0][:-1])
        a, b = (Vector((FACE, *bore[i])) for i in (j, k))
        inner = [vertex(('mouth', round((j+u) % n, 8)), a.lerp(b, u)) for u in us]
        for q in range(len(us)-1):
            mesh_face((ids[-1][q], inner[q], inner[q+1], ids[-1][q+1]), 'hgrey')
    mesh_face(stern, 'hgrey2')
    ob = K._obj('H7_dart_skin', verts, faces, 'hgrey', recalc_normals=False)
    slots = {'hgrey': 0}
    for zone in ('hgrey2', 'dark'):
        slots[zone] = len(ob.data.materials)
        ob.data.materials.append(mat(zone))
    for poly, zone in zip(ob.data.polygons, finish):
        poly.material_index = slots[zone]
    skin = ob.modifiers.new('shell', 'SOLIDIFY')
    skin.thickness = SHELL
    skin.offset = -1
    return ob


def joint_inlays(K):
    # The Meridian paint stack reads the physical bandseam parts as the joints.
    # These runners sit inside the collar grooves, never on the skin plane.
    def inlay(face, x0, x1, u0, u1, depth):
        return [face_point(x, face, u, depth) for x, u in ((x0, u0), (x1, u0), (x1, u1), (x0, u1))]

    for i, x in enumerate(SEAMS):
        verts, faces = [], []
        for face in range(len(ring(x))):
            top = inlay(face, x-.018, x+.018, .055, .945, .008)
            start = len(verts)
            a, b, _, d = top
            inset = (b-a).cross(d-a).normalized() * .009
            verts.extend(top + [p-inset for p in top])
            faces.extend(tuple(start+i for i in q) for q in ((0, 1, 2, 3), (7, 6, 5, 4),
                         (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)))
        K._obj('H7_bandseam_%d' % i, verts, faces, 'dark', recalc_normals=False)


def offset_loop(pts, d):
    """a closed (y, z) loop moved out by d along each vertex's bisector (H8 and H10's helper)"""
    import math
    n = len(pts)
    cy = sum(p[0] for p in pts) / n
    cz = sum(p[1] for p in pts) / n
    out = []
    for i in range(n):
        p0, p1, p2 = pts[i - 1], pts[i], pts[(i + 1) % n]
        nrm = []
        for a, b in ((p0, p1), (p1, p2)):
            ey, ez = b[0] - a[0], b[1] - a[1]
            L = math.hypot(ey, ez) or 1.0
            ny, nz = ez / L, -ey / L
            if (ny * (p1[0] - cy) + nz * (p1[1] - cz)) < 0:
                ny, nz = -ny, -nz
            nrm.append((ny, nz))
        my, mz = nrm[0][0] + nrm[1][0], nrm[0][1] + nrm[1][1]
        L = math.hypot(my, mz) or 1.0
        my, mz = my / L, mz / L
        cosh = max(.35, my * nrm[0][0] + mz * nrm[0][1])
        out.append((p1[0] + my * d / cosh, p1[1] + mz * d / cosh))
    return out


def collars(K):
    """Run 8 (Neon, look 1412 r7 item 3): each module joint is a dark charcoal structural band like H8 and H10: two framed
    steel trim collars proud of the skin either side of the dark groove and its seam runner, not broad pale shoulders."""
    for i, s in enumerate(SEAMS):
        loop = [(y, z) for _, y, z in ring(s)]
        for k, (a, b) in enumerate(((s + COLLAR[0], s + COLLAR[1]), (s - COLLAR[1], s - COLLAR[0]))):
            outer, inner = offset_loop(loop, .024), offset_loop(loop, -.018)
            n = len(loop)
            V = [(a, y, z) for y, z in outer] + [(b, y, z) for y, z in outer] + [(a, y, z) for y, z in inner] + [(b, y, z) for y, z in inner]
            F = []
            for q in range(n):
                r = (q + 1) % n
                F += [(q, r, n + r, n + q), (2 * n + r, 2 * n + q, 3 * n + q, 3 * n + r), (r, q, 2 * n + q, 2 * n + r), (n + q, n + r, 3 * n + r, 3 * n + q)]
            K._obj('H7_collar_%d_%d' % (i, k), V, F, 'htrim', grp='hull')


def ion_intake(K):
    """Run 7: the bow intake as a real recessed ion intake, the H8 and H10 trench parts at frigate scale and seen from above:
    a lined well through the deck, a broad blue lens in a trim bezel on its aft wall, three U-shaped capacitor bands across it
    with recessed blue field contacts between them, a dim blue bus low on each wall and a machined lip on the forward wall.
    The lens and field contacts take the same emission and the same graded ion lens bake as the H8 and H10 trench (ion_lens)."""
    import bpy
    import kit
    from mathutils import Vector
    x0, x1 = INTAKE_X
    D = INTAKE_DEPTH

    def top(x):
        return deck_z(x) - SHELL * .5

    def floor(x):
        return deck_z(x) - D

    def hw(x):
        return intake_outline(x)

    def quad_box(name, x_a, x_b, f_lo, f_hi, f_y, zone, grp='hull'):
        """a box between stations x_a and x_b whose y half width and z range follow the well (f_y(x) -> (y0, y1))"""
        V = []
        for x in (x_a, x_b):
            y0, y1 = f_y(x)
            z0, z1 = f_lo(x), f_hi(x)
            V += [(x, y0, z0), (x, y1, z0), (x, y1, z1), (x, y0, z1)]
        F = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
        return K._obj(name, V, F, zone, grp=grp)

    # the well: floor and four walls, a closed liner from the skin's rim down, its outer faces inside the hull
    t = .012
    quad_box('H7_intake_floor', x0 - t, x1 + t, lambda x: floor(x) - t, floor, lambda x: (-hw(x) - t, hw(x) + t), 'dark')
    for side in (-1, 1):
        quad_box('H7_intake_wall_%d' % (side > 0), x0, x1, floor, top,
                 (lambda x, s=side: (hw(x), hw(x) + t) if s > 0 else (-hw(x) - t, -hw(x))), 'hgrey2')
    quad_box('H7_intake_wall_aft', x0 - t, x0, floor, top, lambda x: (-hw(x) - t, hw(x) + t), 'hgrey2')
    quad_box('H7_intake_wall_fwd', x1, x1 + t, floor, top, lambda x: (-hw(x) - t, hw(x) + t), 'hgrey2')
    # the emitter on the aft wall: a machined back block, a trim bezel, the broad lens; the lens faces the bow
    quad_box('H7_intake_emitter', x0, x0 + .040, floor, lambda x: floor(x) + D * .78, lambda x: (-hw(x) * .86, hw(x) * .86), 'hmetal')
    bez = lambda x: (-hw(x) * .80, hw(x) * .80)
    quad_box('H7_intake_bezel', x0 + .040, x0 + .052, lambda x: floor(x) + D * .06, lambda x: floor(x) + D * .70, bez, 'htrim')
    lens = quad_box('H7_intake_lens', x0 + .040, x0 + .060, lambda x: floor(x) + D * .14, lambda x: floor(x) + D * .62,
                    lambda x: (-hw(x) * .68, hw(x) * .68), 'hblue')
    glow = [lens]
    # the capacitor bands: U frames across the well (floor bar and two wall bars), a recessed field contact ahead of each
    for i, xc in enumerate((x0 + .15, x0 + .27, x0 + .39)):
        a, b = xc - .016, xc + .016
        quad_box('H7_intake_band%d_floor' % i, a, b, floor, lambda x: floor(x) + .014, lambda x: (-hw(x), hw(x)), 'hmetal')
        for side in (-1, 1):
            quad_box('H7_intake_band%d_%d' % (i, side > 0), a, b, floor, lambda x: top(x) - .010,
                     (lambda x, s=side: (hw(x) - .022, hw(x)) if s > 0 else (-hw(x), -hw(x) + .022)), 'hmetal')
        # run 8 (Neon item 5): each contact fills the floor up to the next band, so the well reads as one glowing pool
        # crossed by dark capacitor bands rather than three thin stripes; no wall bus bars (the port one showed as a sliver)
        nxt = (x0 + .27, x0 + .39, x1 - .036)[i] - .016
        glow.append(quad_box('H7_intake_field%d' % i, b + .004, nxt - .004, floor, lambda x: floor(x) + .006,
                             lambda x: (-hw(x) + .024, hw(x) - .024), 'hlining'))
    glow.append(quad_box('H7_intake_pool', x0 + .062, x0 + .15 - .020, floor, lambda x: floor(x) + .006,
                         lambda x: (-hw(x) * .80, hw(x) * .80), 'hlining'))
    quad_box('H7_intake_lip', x1 - .030, x1, lambda x: top(x) - .022, top, lambda x: (-hw(x), hw(x)), 'htrim')
    # R287 run 2 (as ion_trench): the light is part of the design. The same emission as the H8 and H10 lens and contacts.
    for zone, rgb, strength in (('hblue', (0.02, 0.16, 1.0), 4.0), ('hlining', (0.004, 0.09, 1.0), 2.2)):
        src = kit.mat(zone)
        light = bpy.data.materials.get('IN_' + zone)
        if light is None:
            light = src.copy()
            light.name = 'IN_' + zone
            b = light.node_tree.nodes['Principled BSDF']
            b.inputs['Base Color'].default_value = (0.001, 0.004, 0.015, 1)
            b.inputs['Emission Color'].default_value = (*rgb, 1)
            b.inputs['Emission Strength'].default_value = strength
        for ob in glow:
            if ob.data.materials[0] == src:
                ob.data.materials[0] = light
                ob['emissive_zone'] = zone
                ob['ion_lens'] = 1
    K.keepouts.append((Vector(((x0 + x1) / 2, 0, deck_z((x0 + x1) / 2))), .05))


def shell(K):
    K.hull_sections = [(x, w, w, SOLE, z, .07, .07) for x, w, z in reversed(STATIONS)]
    K.mass('Hull: the three-module dart', machined_skin(K), 'chamfered pressure hull')
    joint_inlays(K)
    collars(K)
    ion_intake(K)
    for side in (-1, 1):
        runs = [(-2.876, SEAMS[0]-BAND), (SEAMS[0]+BAND, -.19), (.15, SEAMS[1]-BAND), (SEAMS[1]+BAND, FACE-.014)]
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


def slim_latch(n=3, pitch=.10, w=.05):
    """run 7: the Navy latch row (HP.latch) slimmed for the frigate: a low base and low flush clamp heads, not chunky studs"""
    from kit import HP
    p = HP.Part('latch')
    span = (n - 1) * pitch
    p.add('base', 'mount', 'hgrey2', HP._zblock(-w * .9, w * .9, -span / 2 - w * .8, span / 2 + w * .8, -.04, .012, ch=.008))
    for k in range(n):
        y = -span / 2 + pitch * k
        p.add('clamp%d' % k, 'body', 'hgrey2', HP._zblock(-w * .5, w * .5, y - w * .35, y + w * .35, .008, .032, ch=.012))
    return p


def machinery(K):
    import math
    from kit import HP
    from mathutils import Vector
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
    K.keepouts.append((Vector((bx, 0, zd)), br + .02))
    K.mark('barbette', 'tier', ['face', 'roof', 'opening'], fid='barbette_plinth')
    K.gun('dorsal', (bx, 0, zd + bh), 0, 5, slot='T', weapon='flak', barrels=3, cal=.035, blen=.25, size=.75, inv='barbette',
          note='the Picket lasers (flak T, 3 shots over 3 emitters) on the raised dorsal barbette')
    K._surface_part('receiver', HP.antenna(.12, L=.38, t=.075), (1.10, 0, deck_z(1.10)+PLATE_TOP+.008), (0, 0, 1), (1, 0, 0),
                    'sensor_fin', 'low swept sensor', 'antenna', 'picture', 'the one low sensor receiver, ahead of the barbette')
    for i, side in enumerate((-1, 1)):
        sn = 'p' if side > 0 else 's'
        y = side * .485
        K.engine('drive'+str(i), (-3.25, y, -.004), .245, .65, bell=1, kw=dict(w=.50, h=.49, vane_start=.15), inv='engines',
                 note='rectangular nozzle pod seated in the stern')
        K.features[-1]['what'] = 'engine, rectangular nozzle 0.50 x 0.49'
        K.vent('intake'+str(i), (-2.35, y, deck_z(-2.35)+.019), (0, 0, 1), .27, .45, slats=6, inv='vents', note='drive feed louvre')
        K.hatch('transfer'+str(i), (-.02, side*station(-.02)[0], -.035), (0, side, 0), .21, .19, inv='hatches',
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
                K.organ('LW%d%s%s' % (k, sn, 'f' if d > 0 else 'a'), slim_latch(), (x, side*.42, deck_z(x)+PLATE_TOP), (0, 0, 1),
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
    K.rcs_from_thrusters()
    for n, side in enumerate((-1, 1)):
        tag = 'P' if side > 0 else 'S'
        K.point('board', 'hp_board_'+str(n), (-.02, side*station(-.02)[0], -.035), side=tag)
    K.point('core', 'hp_core', (-1.25, 0, -.04))


# run 8 (Neon, look 1412 r7 item 1): the deck is cut into strips that line up with what sits on it, so whole plates stop at
# a hatch, the barbette, the louvres and the intake instead of shredding into crumbs round a padded keep-out circle
DECK_SPLITS = dict(aft=lambda x: (.195, .335, .635), mid=lambda x: (.195, .40), bow=lambda x: (.195, intake_outline(x)))
# and each module's frame stops sit just outside the fore and aft edges of those fittings: aft, the drive room hatch H3
# (-2.70 to -2.40) and the feed louvres (-2.575 to -2.125); midships, the barbette (-1.17 to -.45), the boarding doors
# (-.165 to .125), hatch H2 (.15 to .45) and the receiver (.88 to 1.31); forward, hatch H1 (2.30 to 2.60) and the intake
STOPS = dict(aft=(-2.715, -2.59, -2.385, -2.11), mid=(-1.185, -.81, -.435, -.18, .135, .465, .865, 1.325),
             bow=(1.92, 2.285, 2.615, INTAKE_X[1] + .01))
FIT_GAP = .008


def plate_ring(x, splits):
    """ring(x) with its deck face cut at the given half widths (same surface, more stations across the deck)"""
    pts = ring(x)
    z = pts[0][2]
    cuts = sorted({-c for c in splits} | set(splits))
    return [pts[0]] + [(x, y, z) for y in cuts] + pts[1:]


def plate_skin(name, rings):
    """the loft under one module's plates as a mesh laid out ring by ring (module_panels' skin_mesh), not linked to the scene:
    it is the same surface as the machined skin, cut where the plate strips are"""
    import bpy
    n = len(rings[0])
    me = bpy.data.meshes.new(name)
    me.from_pydata([p for r in rings for p in r], [], [(i*n + j, i*n + (j+1) % n, (i+1)*n + (j+1) % n, (i+1)*n + j)
                                                      for i in range(len(rings) - 1) for j in range(n)])
    me.update()
    return me


def fitting_footprints(K):
    """Every fitting's outer surface: the vertices of each part that lie on or outside the hull section at their station
    (what a plate would collide with), with a box round each part for the ground it covers. Skins, plates, the light races,
    the collars and the latch rows (which sit on the plate tops) are left out."""
    from mathutils import Vector
    from mathutils.kdtree import KDTree
    skip = ('H7_dart_skin', 'H7_collar', 'H7_bandseam', 'race_', 'light_', 'LW', 'receiver')

    def outside(v):
        if not STATIONS[0][0] + .01 < v.x < FACE - .01:
            return False
        pts = [(y, z) for _, y, z in ring(v.x)]
        inside, best = False, 1e9
        for (y0, z0), (y1, z1) in zip(pts, pts[1:] + pts[:1]):
            if (z0 > v.z) != (z1 > v.z) and v.y < y0 + (v.z - z0) * (y1 - y0) / (z1 - z0):
                inside = not inside
            dy, dz = y1 - y0, z1 - z0
            t = max(0., min(1., ((v.y - y0) * dy + (v.z - z0) * dz) / (dy * dy + dz * dz)))
            best = min(best, ((v.y - y0 - t * dy) ** 2 + (v.z - z0 - t * dz) ** 2) ** .5)
        return not inside or best < .012
    pts, boxes = [], []
    for o in K.coll.objects:
        if o.type != 'MESH' or o.name.startswith(skip) or '_panels_' in o.name or (o.get('grp') or '').startswith(('LW', 'receiver')):
            continue
        out = [v for v in (o.matrix_world @ w.co for w in o.data.vertices) if outside(v)]
        if not out:
            continue
        pts += out
        lo = Vector([min(v[i] for v in out) for i in range(3)])
        hi = Vector([max(v[i] for v in out) for i in range(3)])
        boxes.append((lo, hi))
    tree = KDTree(max(1, len(pts)))
    for i, v in enumerate(pts):
        tree.insert(v, i)
    tree.balance()
    return tree, boxes


def plates(K):
    """The deck, flanks and belly from real flush plates, the H8 and H10 way (HP.module_panels over the module's own loft,
    skin_mesh passed): each module its own register between the collars, the cells taper with the dart, engraved seams
    between them, flush fasteners and narrow milled service slots with dark floors and return walls. Laid last, so every
    fitting has claimed its ground. Run 8: the matte small plates (hpanel) as H10, the deck strips and frame stops line up
    with the fittings, and a cell is held back only where a fitting's own surface or ground reaches it."""
    import math
    import bpy
    import kit
    HP = kit.HP
    spans = []
    tree, boxes = fitting_footprints(K)
    lo = STATIONS[0][0]
    modules = (('aft', lo, SEAMS[0] - BAND), ('mid', SEAMS[0] + BAND, SEAMS[1] - BAND), ('bow', SEAMS[1] + BAND, FACE))
    x0, x1 = INTAKE_X
    import surface_layout
    real_rect, cell = surface_layout.rect, {}

    def rect(a, b, c, d):
        # module_panels asks for each cell's outline just before it asks keep() about it: note it, so keep() tests the
        # fittings against the cell itself rather than a circle round its centre
        cell['uv'] = (a, b, c, d)
        return real_rect(a, b, c, d)

    def keep(pc, hd):
        a, b, _, _ = cell['uv']
        hx = (b - a) / 2
        whole = next(((q - p) / 2 for p, q in zip(spans, spans[1:]) if p - 1e-6 <= pc.x <= q + 1e-6), hx)
        if hx < whole * .3:
            return True                  # never a quarter cell: a fitting's margin is a half plate or bare skin, not crumbs
        reach = hd * .6 - .012 * .68
        hy = max(0., reach * reach - hx * hx) ** .5
        if pc.z > 0 and x0 < pc.x < x1 and abs(pc.y) < intake_outline(pc.x):
            return True                                          # the intake opening
        if any(all(b0[i] - .004 < pc[i] < b1[i] + .004 for i in range(3)) for b0, b1 in boxes):
            return True                                          # under a fitting
        for v, _, _ in tree.find_range(pc, reach + FIT_GAP):
            if abs(v.x - pc.x) < hx + FIT_GAP and ((v.y - pc.y) ** 2 + (v.z - pc.z) ** 2) ** .5 < hy + FIT_GAP:
                return True                                      # a fitting's surface reaches into the cell
        return False

    for name, a, b in modules:
        xs = [a, *STOPS[name], b]
        spans = [xs[0]]                  # the whole cells' stops, as module_panels lays them
        for p, q in zip(xs, xs[1:]):
            m = max(1, math.ceil((q - p) / (PANEL_PITCH * 1.45)))
            spans += [p + (q - p) * i / m for i in range(1, m + 1)]
        rings = [plate_ring(x, DECK_SPLITS[name](x)) for x in xs]
        k = len(DECK_SPLITS[name](a))
        deck = tuple(range(0, 2 * k + 2)) + (9 + 2 * k,)
        skin = plate_skin('H7_%s_plate_skin' % name, rings)
        for group, faces in (('deck', deck), ('flank', (3 + 2 * k, 7 + 2 * k)), ('belly', (4 + 2 * k, 5 + 2 * k, 6 + 2 * k))):
            floors = {}
            surface_layout.rect = rect
            try:
                acc, laid = HP.module_panels(rings, faces, pv=PANEL_PITCH, floor_faces=floors, line_returns=True, keep=keep,
                                             unit=.68, skin_mesh=skin)
            finally:
                surface_layout.rect = real_rect
            for m, (V, F) in acc.items():
                if V:
                    obj = K._obj('H7_%s_%s_panels_%s' % (name, group, m), V, F, m, grp='hull', recalc_normals=False)
                    HP.finish_wells(obj, floors[m], kit.mat('dark'))
            K.built.append(dict(id='H7_%s_%s_panels' % (name, group), kind='plate', type='plate', inv=[group + '_panels'],
                                shaped=True, detailed=laid > 0, subs=['panel', 'seam', 'module']))
        bpy.data.meshes.remove(skin)


def meridian_trim(K, HP):
    """Issue 2916 R2: Meridian Directorate sculptural 3D trim suite at Frigate scale (H7_23)."""
    ID = HP.load_identity()
    from mathutils import Vector

    bands = list(SEAMS)

    def surf_deck(x, y):
        dx = 0.05
        xa, xb = max(STATIONS[0][0], x - dx), min(FACE, x + dx)
        za, zb = deck_z(xa), deck_z(xb)
        n = Vector((-(zb - za) / max(1e-4, xb - xa), 0.0, 1.0)).normalized()
        return Vector((x, y, deck_z(x) + PLATE_TOP)), n

    def surf_upper(x, side, frac=0.50):
        dx = 0.04
        xa, xb = max(STATIONS[0][0], x - dx), min(FACE, x + dx)
        pa, _ = facet(xa, side, frac)
        pb, _ = facet(xb, side, frac)
        p, _ = facet(x, side, frac)
        p0, _ = facet(x, side, max(0.0, frac - 0.08))
        p1, _ = facet(x, side, min(1.0, frac + 0.08))
        tx = (pb - pa).normalized()
        tu = (p1 - p0).normalized()
        n = tu.cross(tx)
        if n.y * side < 0.0:
            n = -n
        return p, n.normalized(), tx

    def surf_lower(x, side, frac=0.50):
        dx = 0.04
        xa, xb = max(STATIONS[0][0], x - dx), min(FACE, x + dx)

        def pt(xv, fr):
            w, _ = station(xv)
            ya, za, yb, zb = w, -.09, .87 * w, SOLE + .055
            return Vector((xv, side * (ya + (yb - ya) * fr), za + (zb - za) * fr))

        p = pt(x, frac)
        tx = (pt(xb, frac) - pt(xa, frac)).normalized()
        tu = (pt(x, min(1.0, frac + 0.08)) - pt(x, max(0.0, frac - 0.08))).normalized()
        n = tx.cross(tu)
        if n.y * side < 0.0:
            n = -n
        return p, n.normalized()

    # 1. Machined titanium-alloy chamfer bevel rails (dorsal chines, upper flanks, bow intake coaming, lower chines).
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        ID.chamfer_rail(
            K, 'H7_fs_rail_deck_%s' % sn, -2.54, 3.04, bands, [],
            lambda x, s=side: surf_deck(x, s * (0.83 * station(x)[0] - 0.048)),
            step=0.14, w=0.060, h=0.023, sink=0.016, inlay=True, saddles=True,
            saddle_pitch=0.66, band_clear=0.14, min_run=0.24,
            cap_max=0.046, saddle_len=0.040, stud_r=0.0058, saddle_min_len=0.26,
        )
        ID.chamfer_rail(
            K, 'H7_fs_rail_flank_%s' % sn, -2.74, 3.04, bands,
            [(2.30, 0.24), (-0.02, 0.22), (-2.60, 0.24)],
            lambda x, s=side: surf_upper(x, s, 0.78)[:2],
            step=0.14, w=0.050, h=0.019, sink=0.014, inlay=True, saddles=True,
            saddle_pitch=0.70, band_clear=0.14, min_run=0.22,
            cap_max=0.040, saddle_len=0.035, stud_r=0.0052, saddle_min_len=0.24,
        )
        ID.chamfer_rail(
            K, 'H7_fs_rail_intake_%s' % sn, INTAKE_X[0] - 0.02, INTAKE_X[1] + 0.01, [], [],
            lambda x, s=side: surf_deck(x, s * (intake_outline(x) + 0.046)),
            step=0.10, w=0.044, h=0.018, sink=0.014, inlay=True, saddles=False,
            band_clear=0.05, min_run=0.18, cap_max=0.034,
        )
        ID.chamfer_rail(
            K, 'H7_fs_rail_chine_%s' % sn, -2.72, 2.94, bands, [],
            lambda x, s=side: surf_lower(x, s, 0.52),
            step=0.16, w=0.046, h=0.017, sink=0.014, inlay=False, saddles=True,
            saddle_pitch=0.82, band_clear=0.14, min_run=0.24,
            cap_max=0.038, saddle_len=0.034, stud_r=0.0050, saddle_min_len=0.26,
        )

    # 2. Sculpted recessed 3D louver banks on dorsal deck shoulders (clear of hatches, fin, latches, barbette sweep).
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        for tag, lx, ly, llen, lw, nslat in (
            ('fwd',   0.86, 0.56, 0.50, 0.21, 6),
            ('mid',  -0.14, 0.60, 0.42, 0.20, 5),
            ('stern', -1.32, 0.64, 0.44, 0.20, 5),
        ):
            p, n = surf_deck(lx, side * ly)
            ID.recessed_louver_bank(
                K, 'H7_fs_louver_%s_%s' % (tag, sn), p, (1.0, 0.0, 0.0), n,
                llen, lw, slats=nslat, depth=0.026, sink=0.016, slat_deg=32.0, spine=True, scale=0.44,
            )

    # 3a. Twin stepped titanium collar straps, anodized seam lips, and bolted clamps over both module seams.
    for i, s in enumerate(SEAMS):
        lp = [(y, z) for _, y, z in ring(s)]
        ID.stepped_collar_band(
            K, 'H7_fs_collar_%d' % i, s, lp, clamp_indices=(0, 1, 4, 7),
            crown_out=0.044, base_in=0.016, strap=(0.026, 0.068), lip=(0.018, 0.028),
            bevel_x=0.006, clamp_x=0.072, clamp_w=0.046, clamp_out=0.012, clamp_in=0.004,
            stud_r=0.0075, stud_h=0.007,
        )

    # 3b. Machined prow and stern shoulder collars (strictly inside existing hull x extents & clear of drive mounts).
    ID.shoulder_collar(
        K, 'H7_fs_shoulder_bow', 3.12, 3.185,
        [(y, z) for _, y, z in ring(3.12)], [(y, z) for _, y, z in ring(3.185)],
        base_out=0.016, crown_out=0.028, sink=-0.014,
    )
    ID.shoulder_collar(
        K, 'H7_fs_shoulder_stern', -2.72, -2.65,
        [(y, z) for _, y, z in ring(-2.72)], [(y, z) for _, y, z in ring(-2.65)],
        skip_fn=lambda y, z: abs(y) < 0.84,
        base_out=0.016, crown_out=0.028, sink=-0.014,
    )

    # 3c. Raised command armor frame around receiver fin + upper-facet hull registry plates + foredeck Meridian crest.
    p_cmd, n_cmd = surf_deck(1.10, 0.0)
    ID.armor_plate_frame(
        K, 'H7_fs_cmdframe', p_cmd, (1.0, 0.0, 0.0), n_cmd,
        length=0.58, width=0.28, border=0.036, height=0.022, sink=0.015, registry_bars=False, scale=0.45,
    )
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        p_reg, n_reg, t_reg = surf_upper(0.62, side, 0.46)
        ID.armor_plate_frame(
            K, 'H7_fs_regplate_%s' % sn, p_reg, t_reg, n_reg,
            length=0.52, width=0.135, border=0.022, height=0.018, sink=0.014, registry_bars=True, scale=0.42,
        )
    ID.meridian_insignia_crest(
        K, 'H7_fs_crest', 1.98, 0.0, lambda x, y: deck_z(x) + PLATE_TOP,
        half_x=0.38, half_y=0.68, scale=0.44,
    )

    # 4. Recessed cool-blue flank optical slit galleries along the upper facets (clear of Q2/Q3, seams, boarding doors).
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        for tag, gx, glen, gpanes in (
            ('bow',  1.90, 0.34, 3),
            ('fwd',  1.16, 0.38, 3),
            ('mid', -0.72, 0.44, 4),
        ):
            p_g, n_g, t_g = surf_upper(gx, side, 0.46)
            ID.recessed_slit_gallery(
                K, 'H7_fs_gallery_%s_%s' % (tag, sn), p_g, t_g, n_g,
                glen, 0.044, panes=gpanes, depth=0.022, sink=0.016, lintel_ext=0.038, scale=0.44,
            )

    # 5. Restrained cool blue-white naval approach markers (boarding doors & bow/stern deck shoulders).
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        for k, mx in enumerate((-0.24, 0.20)):
            p_m, n_m, t_m = surf_upper(mx, side, 0.72)
            ID.naval_approach_marker(
                K, 'H7_fs_marker_door%d_%s' % (k, sn), p_m, t_m, n_m,
                length=0.10, width=0.028, height=0.016, sink=0.012,
            )
        for tag, mx, yin in (('bow', 2.92, 0.14), ('stern', -2.66, 0.16)):
            p_m, n_m = surf_deck(mx, side * (0.83 * station(mx)[0] - yin))
            ID.naval_approach_marker(
                K, 'H7_fs_marker_%s_%s' % (tag, sn), p_m, (1.0, 0.0, 0.0), n_m,
                length=0.10, width=0.028, height=0.016, sink=0.012,
            )


def build(K):
    import kit
    kit.MATS.update(kit.HP.MATS)
    K.hull_rounded = False
    shell(K)
    machinery(K)
    interior(K)
    plates(K)
    meridian_trim(K, kit.HP)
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
    K.fix('Run 7: the bow deck, the ground round the intake, hatch H1, the receiver fin and the whole stern deck shredded into stepped tiles and crumbs or lay bare, because the plates were held back by padded circles round every fitting (the casemate and nozzle circles reached over the deck)',
          'Run 8: the deck is cut into strips and frame stops that line up with the hatches, the barbette, the louvres, the doors and the intake; a plate is held back only where a fitting\'s own outer surface reaches it, never as a quarter cell; the plates are laid on the module\'s own loft (skin_mesh), and the receiver and latch rows sit on the plate tops')
    K.fix('Run 7: every fourth plate was glossy trim metal (htrim) that reflected black space and fizzed on its bevels',
          'Run 8: the small plates are the matte naval armour (hpanel), as on H10')
    K.fix('Run 7: the collar shoulders were broad blue-grey hull shade and read as pale painted stripes on the lit flank',
          'Run 8: each joint is a dark groove with two framed steel trim collars proud of the skin either side, the H8 and H10 band')
    K.fix('Run 7: the service wells were wide (0.055) and read as a row of pale blue tiles', 'Run 8: the kit\'s narrow slot (0.030), as on H10')
    K.fix('Run 7: the intake read as three thin stripes with a bright bus sliver on the port wall',
          'Run 8: the field contacts fill the floor between the capacitor bands as one glowing pool; the wall bus bars are gone')
    K.fix('Run 6: the deck read as mottled slate, one dissolved skin with no plate breaks for the finish to step between',
          'Run 7: the deck, flanks and belly are real flush plates (HP.module_panels, the H8 and H10 register) on a plain skin; the Picket-only albedo pass is gone')
    K.fix('Run 6: the bow intake was four flat blue quads that baked to grey slate, with a black notch at the aft corners of its carved well',
          'Run 7: a lined well opened through the skin grid (no carve, no dissolve) holding a lens in a bezel, three capacitor bands and field contacts, lit and baked like the H8 and H10 trench lens')
    K.fix('Run 6: the collar shoulders on bare bright metal flashed silver on the lit flank; the latch rows read as chunky studs',
          'Run 7: the collar shoulders take the hull metal; the latch rows are low flush clamps')
    K.fix('Run 6: the deck access pockets read as glazed blue tiles', 'Run 7: they are gone with the milled skin; the plate register carries milled service slots with dark floors and return walls, as on H8')
    K.fix('Run 4 panels lay almost on top of the midship deck, including the patch aft of the flak plinth',
          'Remove the second deck layer. The continuous hull mesh now owns the plate caps, seams and counterbores.')
    K.change('Three visible flak emitters on a low eight-sided plinth', 'designs.md: three emitters; the plinth lifts their firing plane over the receiver (R240)')
    K.change('No drone doors, window slits or deck louvres over the capacitors: Astra\'s light races and boarding doors carry the lights and the access',
             'Ryan, Nov 23 2026: the added Opus fittings read as a different colour and patched on at random; fewer, placed with intent (R442 follow-up)')
    K.open_item('Stencil marks and the steel-blue trim tone are paint (the Hegemony stack), not modelled')


INV_NOTES = {}
