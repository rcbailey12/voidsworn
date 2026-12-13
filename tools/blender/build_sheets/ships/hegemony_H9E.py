"""Spineguard, the Directorate cruiser. +X bow, +Y port, +Z deck."""

from ships.hegemony_H8 import offset_loop, tube

CODE = 'hegemony_H9E'
NAME = 'H9E Spineguard | Vanguard cruiser'
FACTION = 'Meridian Directorate (hegemony)'
CLASS = 'Cruiser'
LENGTH = 14.5
GAME = 'data.js h_vanguard (Godot rules table), Cruiser length and H9_23 from hull_table.gd'
KIT = 'hegemony'
BEAUTY = 'docs/ship_pipeline/build_sheets/hegemony_H9E/concept_beauty.png'
CONCEPT_SHEET = 'docs/shots/issue-2094-codex/vanguard_sheet_e.png'
CONCEPT_VIEWS = dict(top=dict(box=(114, 187, 565, 354), largest=True, flip=False),
                     side=dict(box=(114, 418, 565, 549), largest=True, flip=False))
SHEET = dict(version=2, round='2094 run 5', date='2026-11-27', blend='built from recipe sheet')

BOW = LENGTH / 2
STERN = -LENGTH / 2
TRANSOM = STERN + 0.41
JOINTS = (0.55, -3.35)
HOOPS = (4.65, 1.27, -0.42, -2.32)  # The second clamp sits aft of the lance sweep envelope.
SHELL = 0.15
BORE_ROOT = 6.30  # the trench's back wall (issue 3807)
BORE_Z = 0.74
TRENCH = dict(w=1.30, h=0.74)  # the emitter trench mouth in the bow face, Cordon's 1.1 by 0.6 at cruiser scale
BOW_FACE = BOW - 0.065  # the bow face; the mouth's trim frame stands proud to the bow
BLOCK_FLARE = (6.00, 6.30)  # the spinal jacket flares into the bow block between these stations
BLOCK_SHOULDER = 6.86  # the block's full section runs to here, then its corners chamfer to the face
BLOCK_HALF = 1.10
BLOCK_UP = 0.74  # the block's deck stands a little above the jacket
BLOCK_BELLY = -0.55  # its flat belly continues the saddle's at the nose
JACKET_Z = 0.73
JACKET_SECTION = (0.85, 0.70, 0.32)
HOOP_HALF_LENGTH = 0.30
SADDLE_SEAT = 0.62  # Compress the buried half so neither clamp nor jacket cuts into the rooms.

# Station, half beam, deck, belly. One saddle closes the space below the gun.
KEYS = (
    (6.63, 0.99, 0.29, -0.54),
    (6.29, 1.21, 0.35, -0.71),
    (4.78, 1.86, 0.50, -0.86),
    (2.72, 2.52, 0.65, -1.04),
    (1.80, 2.52, 0.65, -1.04),
    (-0.78, 1.80, 0.61, -0.93),
    (-1.75, 1.80, 0.61, -0.89),
    (-3.20, 2.12, 0.73, -0.86),
    (-4.47, 2.30, 0.84, -0.80),
    (-6.54, 2.30, 0.84, -0.80),
    (TRANSOM, 2.18, 0.78, -0.72),
)
SECTIONS = [(x, w, w, b, d, 0.0, 0.0, 0.0) for x, w, d, b in KEYS]


def section(x):
    for a, b in zip(KEYS, KEYS[1:]):
        if a[0] >= x >= b[0]:
            t = (a[0] - x) / (a[0] - b[0])
            return tuple(p + (q - p) * t for p, q in zip(a[1:], b[1:]))
    return (KEYS[0] if x > KEYS[0][0] else KEYS[-1])[1:]


def ring(x):
    w, d, b = section(x)
    half = [(0, d), (w - 0.32, d), (w, d - 0.28),
            (w, b + 0.32), (w - 0.35, b), (0, b)]
    return [(x, y, z) for y, z in half + [(-y, z) for y, z in reversed(half[1:-1])]]


def stations(hi, lo):
    """Keep the authored corners when subdividing the surface for strips and panels."""
    return sorted({hi, lo, *(row[0] for row in KEYS if lo < row[0] < hi)}, reverse=True)


def octagon(HP, x, w, h, chamfer, z, lower_scale=1):
    return [(x, y, z + (p * lower_scale if p < 0 else p)) for y, p in HP.octa(w, h, chamfer)]


def annulus(HP, profiles, z=0, lower_scale=1):
    """A closed swept octagon. Profiles go along the exterior, then back through the bore."""
    verts = [v for profile in profiles for v in octagon(HP, *profile, z, lower_scale)]
    faces = []
    for i in range(len(profiles)):
        a, b = 8 * i, 8 * ((i + 1) % len(profiles))
        faces.extend((a + j, a + (j + 1) % 8, b + (j + 1) % 8, b + j) for j in range(8))
    return verts, faces


def block_ring(HP, x):
    """The bow block's octagonal section at x (R183 (1)): the spinal jacket flares into a blunt
    armoured block, then the corners chamfer in plan and profile to the bow face."""
    stations = ((BLOCK_FLARE[0], (0.83, 0.68, 0.31, JACKET_Z, SADDLE_SEAT)),
                (BLOCK_FLARE[1], (BLOCK_HALF, BLOCK_UP, 0.30, BORE_Z, (BORE_Z - BLOCK_BELLY) / BLOCK_UP)),
                (BLOCK_SHOULDER, (BLOCK_HALF, BLOCK_UP, 0.30, BORE_Z, (BORE_Z - BLOCK_BELLY) / BLOCK_UP)),
                (BOW_FACE, (BLOCK_HALF - 0.10, BLOCK_UP - 0.04, 0.36, BORE_Z,
                            (BORE_Z - BLOCK_BELLY) / (BLOCK_UP - 0.04))))
    for (xa, a), (xb, b) in zip(stations, stations[1:]):
        if xa <= x <= xb:
            t = (x - xa) / (xb - xa)
            return octagon(HP, x, *(p + (q - p) * t for p, q in zip(a, b)))
    return octagon(HP, x, *(stations[0][1] if x < stations[0][0] else stations[-1][1]))


def in_block(p, pad=0.02):
    """True where a point sits under the bow block, so hull plates there are not laid (hidden waste)."""
    if p.x < BLOCK_FLARE[0] - 0.05:
        return False
    if p.x > BLOCK_FLARE[1]:
        return abs(p.y) < BLOCK_HALF + pad and p.z > BLOCK_BELLY - pad
    t = max(0.0, (p.x - BLOCK_FLARE[0]) / (BLOCK_FLARE[1] - BLOCK_FLARE[0]))
    return abs(p.y) < 0.83 + (BLOCK_HALF - 0.83) * t + pad and p.z > 0.30 + (BLOCK_BELLY - 0.30) * t - pad


def bow(K, HP):
    """Issue 3807: the blunt armoured bow face round a recessed emitter trench, the Cordon (H8),
    Dominion (H10) and Iron Mandate (H4) family bow (R183 (1), factions.md). The spinal jacket
    flares into the bow block, so the Spineguard keeps its spine-gun line."""
    import bpy
    import bmesh
    import kit
    from ships.hegemony_H10 import ion_trench

    xs = (BLOCK_FLARE[0], BLOCK_FLARE[1], BLOCK_SHOULDER, BOW_FACE)
    rings = [block_ring(HP, x) for x in xs]
    ob = K.loft_rings('H9E_bow_block', rings, 'hgrey', grp='hull')
    tw, th, tz = TRENCH['w'] / 2, TRENCH['h'] / 2, BORE_Z
    cutters = [K.box('ion_trench_cutter', BORE_ROOT, BOW + 0.2, -tw, tw, tz - th, tz + th, 'hgrey', grp='hull'),
               # The roof window (R287 run 2, as Cordon and Dominion): the lens reads from above.
               K.box('ion_roof_cutter', BORE_ROOT + 0.20, BOW_FACE - 0.08, -tw + 0.06, tw - 0.06,
                     tz + th - 0.02, 2.2, 'hgrey', grp='hull')]
    for cutter in cutters:
        cut = ob.modifiers.new(cutter.name, 'BOOLEAN')
        cut.operation, cut.solver, cut.object = 'DIFFERENCE', 'EXACT', cutter
        bpy.context.view_layer.objects.active = ob
        bpy.ops.object.modifier_apply(modifier=cut.name)
        bpy.data.objects.remove(cutter, do_unlink=True)
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    ngons = [f for f in bm.faces if len(f.verts) > 4]
    if ngons:
        bmesh.ops.triangulate(bm, faces=ngons)
    bm.to_mesh(ob.data)
    ob.data.update()
    bm.free()
    K.mass('Bow face round the ion trench', ob, 'pale plate',
           note='the jacket flares into a blunt armoured block; the trench is recessed in its face (never a protruding barrel)')
    K.mark('bow_face', 'hull', ['facet', 'step', 'chamfer'])

    # R540/R551: flush machined plates with engraved seams on the block's facets, clear of the
    # roof window and of the saddle the block seats into.
    def keep(p, radius):
        window = abs(p.y) < tw + 0.05 and p.z > tz + th - 0.05 and p.x > BORE_ROOT
        buried = p.x < 6.63 and abs(p.y) < section(p.x)[0] - 0.05 and p.z < section(p.x)[1] + 0.03
        return window or buried

    floors = {}
    plate_rings = [block_ring(HP, BLOCK_FLARE[1] + (BOW_FACE - 0.03 - BLOCK_FLARE[1]) * j / 4) for j in range(5)]
    acc, _ = HP.module_panels(plate_rings, range(8), pv=0.36, gap=0.022, keep=keep, floor_faces=floors,
                              line_returns=True, unit=0.75, service_half_width=.062)
    for material, (v, f) in acc.items():
        if v:
            pob = K._obj(f'H9E_bow_panels_{material}', v, f, material, grp='hull', recalc_normals=False)
            HP.finish_wells(pob, floors[material], kit.mat('dark'))

    # The shoulder band where the jacket meets the block: a trim ring with a dark seam.
    loop = [(y, z) for _, y, z in block_ring(HP, BLOCK_FLARE[1])]
    tube(K, 'H9E_bow_band', BLOCK_FLARE[1] - 0.05, BLOCK_FLARE[1] + 0.05,
         offset_loop(loop, 0.045), offset_loop(loop, -0.04), 'htrim')
    tube(K, 'H9E_bow_bandseam', BLOCK_FLARE[1] - 0.015, BLOCK_FLARE[1] + 0.015,
         offset_loop(loop, 0.058), offset_loop(loop, -0.04), 'hgrey2')

    # The bow face's armour: machined plates round the trench mouth, a lower belt, a trim frame
    # on the mouth (the Cordon pattern at cruiser scale). The frame's face is the ship's bow.
    face = BOW - 0.065
    for k, (y0, y1, z0, z1) in enumerate((
            (-tw - 0.08, tw + 0.08, tz + th + 0.045, tz + th + 0.16),
            (-tw - 0.08, tw + 0.08, tz - th - 0.30, tz - th - 0.045),
            (tw + 0.045, tw + 0.25, tz - th + 0.02, tz + th - 0.02),
            (-tw - 0.25, -tw - 0.045, tz - th + 0.02, tz + th - 0.02),
            (0.04, 0.62, BLOCK_BELLY + 0.14, tz - th - 0.36),
            (-0.62, -0.04, BLOCK_BELLY + 0.14, tz - th - 0.36))):
        K.box(f'H9E_bowplate_{k}', face - 0.02, face + 0.05, y0, y1, z0, z1, 'hpanel', ch=0.015, grp='hull')
    K.box('H9E_bowtrim_t', face, BOW, -tw - 0.04, tw + 0.04, tz + th, tz + th + 0.04, 'htrim', grp='hull')
    K.box('H9E_bowtrim_b', face, BOW, -tw - 0.04, tw + 0.04, tz - th - 0.04, tz - th, 'htrim', grp='hull')
    for side in (1, -1):
        y0, y1 = (tw, tw + 0.04) if side > 0 else (-tw - 0.04, -tw)
        K.box('H9E_bowtrim_' + ('p' if side > 0 else 's'), face, BOW, y0, y1, tz - th, tz + th, 'htrim', grp='hull')

    # The family accelerator (R287, R289): lined walls, nested capacitor rings, the broad blue
    # emitter lens at the back, an inner glow and a muzzle lip, with I1 on the one F slot.
    ion_trench(K, (BORE_ROOT, 0.0, tz), BOW_FACE - BORE_ROOT, TRENCH['w'], TRENCH['h'], coils=4, r=0.29, open_roof=True)


def spine(K, HP):
    import kit
    from mathutils import Vector

    def profile(x):
        return octagon(HP, x, *JACKET_SECTION, JACKET_Z, SADDLE_SEAT)

    aft = [octagon(HP, -3.38, 0.77, 0.49, 0.25, 0.65),
           octagon(HP, -3.95, 0.66, 0.14, 0.12, 0.65)]
    ob = K.loft_rings('H9E_spinal_jacket', [profile(6.20), profile(-2.84), *aft], 'hgrey2', grp='hull')
    K.mass('Spinal jacket', ob, 'pale plate', note='faceted panelled jacket that tapers down into the saddle')

    # The jacket uses the same two-size machined plate relief as the saddle, on five
    # exposed facets. The structural hoop seats interrupt the plate rows.
    ends = [(BLOCK_FLARE[0] - 0.04, HOOPS[0] + HOOP_HALF_LENGTH)]
    ends += [(hi - HOOP_HALF_LENGTH, lo + HOOP_HALF_LENGTH) for hi, lo in zip(HOOPS, HOOPS[1:])]
    ends += [(HOOPS[-1] - HOOP_HALF_LENGTH, -2.84)]
    for i, (hi, lo) in enumerate(ends):
        n = max(1, round((hi - lo) / 0.45))
        rings = [profile(hi + (lo - hi) * j / n) for j in range(n + 1)]
        if i == len(ends) - 1:
            rings.extend(aft)
        floors = {}
        acc, _ = HP.module_panels(rings, (0, 1, 2, 3, 7), pv=0.36, gap=0.022, t_big=0.047, t_small=0.031,
                                  floor_faces=floors, line_returns=True, unit=0.75, service_half_width=.062)
        for material, (v, f) in acc.items():
            if v:
                ob = K._obj(f'H9E_jacket_panels_{i}_{material}', v, f, material, grp='hull', recalc_normals=False)
                HP.finish_wells(ob, floors[material], kit.mat('dark'))
        for j in (1, 2):
            x0, y, z = profile(hi)[j]
            normal = Vector((0, y, z - JACKET_Z)).normalized()
            K.strip(f'H9E_jacket_rail_{i}_{j}', [(x0, y, z), (lo, y, z)], w=0.07, t=0.045,
                    normals=[normal] * 2, m='htrim', grp='hull')

    # Each hoop is one octagonal clamp with a recessed race between its bevelled
    # shoulders. Keep the lit contacts below the rim and off the edge breaks.
    rim = (1.12, 1.00, 0.40)
    race = (1.065, 0.94, 0.37)
    for i, x in enumerate(HOOPS, 1):
        end, inner = (0.96, 0.83, 0.35), (0.80, 0.66, 0.30)
        half_profile = ((HOOP_HALF_LENGTH, end), (0.22, rim), (0.09, rim), (0.061, race))
        profiles = [(x + d, *p) for d, p in half_profile]
        profiles += [(x - d, *p) for d, p in reversed(half_profile)]
        profiles += [(x - HOOP_HALF_LENGTH, *inner), (x + HOOP_HALF_LENGTH, *inner)]
        v, f = annulus(HP, profiles, JACKET_Z, SADDLE_SEAT)
        K._obj(f'H9E_capacitor_hoop_{i}', v, f, 'htrim', grp='hull')
        K.fitting(f'C{i}', 'armoured capacitor hoop', (x, 0, JACKET_Z + rim[1]), note='raised clamp with recessed contacts')
        loop = [Vector(p) for p in octagon(HP, x, *race, JACKET_Z, SADDLE_SEAT)]
        for j, t0, t1 in ((0, 0.18, 0.82), (1, 0.31, 0.69), (2, 0.18, 0.82),
                          (3, 0.62, 0.94), (7, 0.06, 0.38)):
            a, b = loop[j], loop[(j + 1) % 8]
            normal = (b - a).cross(Vector((1, 0, 0))).normalized()
            K.strip(f'H9E_hoop_contact_{i}_{j}', [a.lerp(b, t0) - normal * 0.004, a.lerp(b, t1) - normal * 0.004],
                    w=0.07, t=0.014, normals=[normal] * 2, m='hblue', grp='hull')


def viewport(K, HP, fid, x, side, slope):
    # Keep the kit's glass and mullions, but seat them in one low, bevelled frame
    # that beds into the flank. The panes sit proud of the saddle skin and recessed inside the sash.
    w, h = 0.33, 0.065
    part = HP.slit(w, h, depth=0.042, pane=0.006)
    part.comps = [c for c in part.comps if c['name'] in ('glass', 'mullion')]
    for comp in part.comps:
        if comp['name'] == 'mullion':
            for v in comp['verts']:
                v.x *= 0.94  # Lap onto the glass without a coincident edge face.
                if v.z < 0:
                    v.z -= 0.004
    profiles = ((-0.025, 0.223, 0.081, 0.027), (0.004, 0.223, 0.081, 0.027),
                (0.034, 0.189, 0.055, 0.017), (0.034, 0.164, 0.032, 0.010),
                (0.005, 0.155, 0.026, 0.008), (-0.025, 0.155, 0.026, 0.008))
    verts = [(-z, y, depth) for depth, hw, hh, chamfer in profiles for y, z in HP.octa(hw, hh, chamfer)]
    faces = []
    for i in range(len(profiles)):
        a, b = i * 8, (i + 1) % len(profiles) * 8
        faces.extend((a + j, a + (j + 1) % 8, b + (j + 1) % 8, b + j) for j in range(8))
    part.add('sash', 'mount', 'htrim', (verts, faces))
    K._surface_part(fid, part, (x, side * section(x)[0], -0.19), (slope, side, 0), (0, 0, 1),
                    'windows', 'recessed crew viewport', 'slit', 'designed', 'kit panes in a bevelled flank sash',
                    aperture=0.5)


def fittings(K, HP):
    for i, y in enumerate((1.92, -1.92), 1):
        x = 2.43
        deck = section(x)[1]
        K.cyl(f'H9E_lance_seat_{i}', (x, y, deck - 0.02), (x, y, deck + 0.20), 0.55,
              'hgrey2', r1=0.51, n=8, grp='hull')
        K.gun(f'T{i}', (x, y, deck + 0.325), 0, barrels=2, cal=0.085, blen=0.49,
              size=0.72, slot='T', weapon='turbo', inv='lance', note='one of the rules-listed Plasma lances')
    # The rectangular exhaust check tests each opening against its own rim.
    for i, y in enumerate((1.50, 0.50, -0.50, -1.50), 1):
        K.engine(f'E{i}', (STERN + 0.02, y, -0.02), 0.30, 0.70, bell=1.0, body_r=0.40,
                 kw=dict(w=0.74, h=0.62), inv='engines', note='rectangular blue-white nozzle in the transom row')
    x = -5.36
    K.organ('A1', HP.antenna(0.15, L=1.05, t=0.22), (x, 0, section(x)[1]), (0, 0, 1),
            kind='antenna', inv='sensor_fin', what='one low sensor fin')
    for side, tag in ((1, 'p'), (-1, 's')):
        x = -5.37
        w = section(x)[0]
        K._surface_part('D' + tag, HP.bay(0.37, 1.09), (x, side * w, 0.25), (0, side, 0), (1, 0, 0),
                        'drone_doors', 'flush drone doors', 'bay', 'picture', 'one hangar, mirrored exit doors')
        K.point('bay', 'hp_bay_' + tag, (x, side * (w + 0.064), 0.25), dir=(0, side, 0))
        x = 5.93
        tf = K.thruster('Q' + tag, (x, side * section(x)[0], -0.12), (0.40, side * 0.92, 0),
                        inv='thrusters', r=0.10)
        for i, x in enumerate((1.27, -3.79), 1):
            slope = -0.28 if i == 1 else 0.14
            viewport(K, HP, f'W{i}{tag}', x, side, slope)
        x = -4.58
        K.vent('V1' + tag, (x, side * 0.84, section(x)[1]), (0, 0, 1), 0.27, 0.52, inv='vents')
        # The forward shoulders beside the jacket: capacitor cooling louvres and a service hatch, as on Cordon's block.
        x = 3.85
        K.vent('V3' + tag, (x, side * 1.50, section(x)[1]), (0, 0, 1), 0.22, 0.36, inv='vents')
        x = 5.30
        K.hatch(f'H3{tag}', (x, side * 1.18, section(x)[1]), (0, 0, 1), 0.30, 0.24, inv='hatches')
        x = -1.26
        K.vent('V2' + tag, (x, side * 0.80, section(x)[2]), (0, 0, -1), 0.26, 0.51, inv='vents')
        for i, j in enumerate(JOINTS, 1):
            x = j - 0.24
            K.organ(f'L{i}{tag}', HP.latch(n=3, pitch=0.16, w=0.12), (x, side * 1.22, section(x)[1]),
                    (0, 0, 1), kind='latch', inv='latches', what='recessed joint latch row')
        K.point('rcs', 'hp_rcs_' + tag, tf['pos'], side='port' if side > 0 else 'stbd',
                mouths=tf.get('mouths'), mouth_dir=tf.get('mouth_dir'), radius=tf.get('bore_radius'))
        K.point('board', 'hp_board_' + tag, (-1.50, side * section(-1.50)[0], 0), side='port' if side > 0 else 'stbd')
        for i, x in enumerate(JOINTS, 1):
            # Alternate the lip of each joint so the middle module has anchors too.
            anchor = x + 0.17 * (1 if side > 0 else -1)
            region = ('prow' if i == 1 else 'mid') if side > 0 else ('mid' if i == 1 else 'eng')
            K.point('breach', f'hp_breach_{i}{tag}', (anchor, side * section(anchor)[0], -0.16),
                    side='port' if side > 0 else 'stbd', section=region)
    for i, (x, direction) in enumerate(((-6.42, 1), (3.6, -1)), 1):
        z = section(x)[1 if direction > 0 else 2]
        K.hatch(f'H{i}', (x, 0, z), (0, 0, direction), 0.43, 0.34, inv='hatches')


def flank_light(K, module, side, hi, lo):
    # Fit a shallow channel into the flank. The metal lips follow the local
    # hull stations and stand proud of the blue lens, not the other way round.
    xs = stations(hi, lo)
    center = -0.03
    for sign in (-1, 1):
        profile = ((0.025, -0.018), (0.069, -0.018), (0.069, 0.004),
                   (0.047, 0.028), (0.034, 0.028), (0.025, 0.008))
        rings = [[(x, side * (section(x)[0] + depth), center + sign * z) for z, depth in profile]
                 for x in xs]
        K.loft_rings(f'H9E_light_rim_{module}_{side}_{sign}', rings, 'htrim', grp='hull')
    pts = [(x, side * (section(x)[0] - 0.012), center) for x in stations(hi - 0.022, lo + 0.022)]
    K.strip(f'H9E_line_{module}_{side}', pts, w=0.062, t=0.024, normals=[(0, side, 0)] * len(pts),
            m='hblue', grp='hull')


def finish_shell(K, HP):
    import kit
    for i, x in enumerate(JOINTS, 1):
        loop = [(y, z) for _, y, z in ring(x)]
        for j, (lo, hi) in enumerate(((x - 0.13, x - 0.036), (x + 0.036, x + 0.13))):
            tube(K, f'H9E_band_{i}_{j}', lo, hi, offset_loop(loop, 0.066), offset_loop(loop, -0.09), 'htrim')
        tube(K, f'H9E_bandseam_{i}', x - 0.038, x + 0.038,
             offset_loop(loop, 0.026), offset_loop(loop, -0.044), 'hgrey2')
    edges = (KEYS[0][0], *JOINTS, TRANSOM)
    for i, (hi, lo) in enumerate(zip(edges, edges[1:]), 1):
        for side in (1, -1):
            if i == 3:
                # Break the aft blue waist race cleanly around the Dp/Ds drone bay doors at x = -5.37.
                flank_light(K, '3a', side, hi - 0.145, -4.74)
                flank_light(K, '3b', side, -6.00, lo + 0.23)
            else:
                flank_light(K, i, side, hi - (0.25 if i == 1 else 0.145), lo + 0.145)
        steps = int((hi - lo) / 0.45)
        grid = set(stations(hi - 0.15, lo + 0.15))
        grid.update(hi - 0.15 - j * (hi - lo - 0.30) / steps for j in range(1, steps))
        rings = [ring(x) for x in sorted(grid, reverse=True)]

        def keep(p, radius):
            # Reserve the spine's saddle and every kit mount before laying plate courses.
            return (abs(p.y) < 0.90 and -4.00 < p.x and p.z > 0.12 or in_block(p)
                    or any((p - c).length < r + radius * 0.6 for c, r in K.keepouts))

        for tag, faces in (('deck', (0, 9)), ('flank', (1, 3, 6, 8)), ('belly', (4, 5))):
            # R540/R551: the H7 and H8 register, with milled service slots whose dark
            # floors and return walls are cut into the plate, never a decal.
            floors = {}
            acc, _ = HP.module_panels(rings, faces, pv=0.32, keep=keep, unit=0.74,
                                      floor_faces=floors, line_returns=True)
            for material, (verts, faces_) in acc.items():
                if verts:
                    ob = K._obj(f'H9E_{tag}_{i}_panels_{material}', verts, faces_, material, grp='hull',
                                recalc_normals=False)
                    HP.finish_wells(ob, floors[material], kit.mat('dark'))


def meridian_trim(K, HP):
    """Issue 2916 R2: Meridian Directorate sculptural 3D trim suite at Cruiser scale (H9_23 Spineguard)."""
    ID = HP.load_identity()
    from mathutils import Vector

    def surf_deck(x, y):
        dx = 0.08
        xa, xb = max(TRANSOM, x - dx), min(KEYS[0][0], x + dx)
        za, zb = section(xa)[1], section(xb)[1]
        n = Vector((-(zb - za) / max(1e-4, xb - xa), 0.0, 1.0)).normalized()
        return Vector((x, y, section(x)[1])), n

    def surf_bevel(x, side, upper=True, frac=0.52):
        dx = 0.08
        xa, xb = max(TRANSOM, x - dx), min(KEYS[0][0], x + dx)

        def pt(xv, fr):
            w, d, b = section(xv)
            if upper:
                ya, za, yb, zb = w - 0.32, d, w, d - 0.28
            else:
                ya, za, yb, zb = w, b + 0.32, w - 0.35, b
            return Vector((xv, side * (ya + (yb - ya) * fr), za + (zb - za) * fr))

        p = pt(x, frac)
        tx = (pt(xb, frac) - pt(xa, frac)).normalized()
        tu = (pt(x, min(1.0, frac + 0.10)) - pt(x, max(0.0, frac - 0.10))).normalized()
        n = tu.cross(tx)
        if n.y * side < 0.0:
            n = -n
        return p, n.normalized(), tx

    def surf_flank(x, side, z):
        dx = 0.08
        xa, xb = max(TRANSOM, x - dx), min(KEYS[0][0], x + dx)
        wa, wb = section(xa)[0], section(xb)[0]
        p = Vector((x, side * section(x)[0], z))
        tx = Vector((xb - xa, side * (wb - wa), 0.0)).normalized()
        n = Vector((0.0, 0.0, 1.0)).cross(tx)
        if n.y * side < 0.0:
            n = -n
        return p, n.normalized(), tx

    # 1. Machined titanium-alloy chamfer bevel rails (saddle deck chines, spinal jacket ridges, flanks, lower chines).
    j_oct = HP.octa(*JACKET_SECTION)
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        # Saddle deck-edge chine rails (broken at JOINTS and clear of T1/T2 turrets & H3 hatches).
        ID.chamfer_rail(
            K, 'H9E_fs_rail_deck_%s' % sn, TRANSOM + 0.36, BLOCK_FLARE[0] - 0.02, list(JOINTS),
            [(2.43, 0.96), (5.30, 0.32)],
            lambda x, s=side: surf_deck(x, s * (section(x)[0] - 0.32 - 0.075)),
            step=0.22, w=0.115, h=0.042, sink=0.026, inlay=True, saddles=True,
            saddle_pitch=1.08, band_clear=0.20, min_run=0.36,
            cap_max=0.088, saddle_len=0.068, stud_r=0.0115, saddle_min_len=0.40,
        )
        # Spinal jacket dorsal ridge chamfer rails cleanly segmented at all 4 capacitor hoops & break joint B-1.
        jy, jz_off = j_oct[1] if side > 0 else j_oct[2]
        jnrm = Vector((0.0, jy, jz_off)).normalized()
        ID.chamfer_rail(
            K, 'H9E_fs_rail_spine_%s' % sn, -2.80, BLOCK_FLARE[0] - 0.04, list(HOOPS), [(j, 0.16) for j in JOINTS],
            lambda x, y_=jy, z_=JACKET_Z + jz_off, n_=jnrm: (Vector((x, y_, z_)), n_),
            step=0.22, w=0.104, h=0.038, sink=0.024, inlay=True, saddles=True,
            saddle_pitch=0.96, band_clear=0.36, min_run=0.34,
            cap_max=0.078, saddle_len=0.060, stud_r=0.011, saddle_min_len=0.38,
        )
        # Upper flank bevel rails (clear of T1/T2 overhang, Q thrusters, and Dp/Ds drone bay doors).
        ID.chamfer_rail(
            K, 'H9E_fs_rail_flank_%s' % sn, TRANSOM + 0.36, 6.18, list(JOINTS),
            [(2.43, 0.90), (5.93, 0.38), (-5.37, 0.68)],
            lambda x, s=side: surf_bevel(x, s, upper=True, frac=0.58)[:2],
            step=0.22, w=0.095, h=0.036, sink=0.024, inlay=True, saddles=True,
            saddle_pitch=1.10, band_clear=0.20, min_run=0.34,
            cap_max=0.075, saddle_len=0.058, stud_r=0.010, saddle_min_len=0.38,
        )
        # Lower flank chine rails.
        ID.chamfer_rail(
            K, 'H9E_fs_rail_chine_%s' % sn, TRANSOM + 0.36, 6.08, list(JOINTS), [],
            lambda x, s=side: surf_bevel(x, s, upper=False, frac=0.50)[:2],
            step=0.24, w=0.092, h=0.034, sink=0.024, inlay=False, saddles=True,
            saddle_pitch=1.22, band_clear=0.20, min_run=0.36,
            cap_max=0.072, saddle_len=0.056, stud_r=0.010, saddle_min_len=0.40,
        )

    # 2. Sculpted recessed 3D louver banks on waist deck, broad stern deck, and upper flank bevels.
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        p_w, n_w = surf_deck(-1.26, side * 1.18)
        ID.recessed_louver_bank(
            K, 'H9E_fs_louver_waist_%s' % sn, p_w, (1.0, 0.0, 0.0), n_w,
            0.94, 0.28, slats=7, depth=0.048, sink=0.026, slat_deg=32.0, spine=True, scale=0.76,
        )
        p_s, n_s = surf_deck(-5.36, side * 1.26)
        ID.recessed_louver_bank(
            K, 'H9E_fs_louver_stern_%s' % sn, p_s, (1.0, 0.0, 0.0), n_s,
            1.16, 0.38, slats=8, depth=0.052, sink=0.028, slat_deg=32.0, spine=True, scale=0.80,
        )
        p_bf, n_bf, t_bf = surf_bevel(4.25, side, upper=True, frac=0.48)
        ID.recessed_louver_bank(
            K, 'H9E_fs_louver_bfwd_%s' % sn, p_bf, t_bf, n_bf,
            0.84, 0.20, slats=6, depth=0.040, sink=0.024, slat_deg=32.0, spine=False, scale=0.70,
        )
        p_bm, n_bm, t_bm = surf_bevel(-1.26, side, upper=True, frac=0.48)
        ID.recessed_louver_bank(
            K, 'H9E_fs_louver_bmid_%s' % sn, p_bm, t_bm, n_bm,
            0.94, 0.20, slats=7, depth=0.040, sink=0.024, slat_deg=32.0, spine=False, scale=0.70,
        )

    # 3a. Twin stepped titanium collar straps, anodized seam lips, and bolted clamps over both hull JOINTS.
    for i, jx in enumerate(JOINTS):
        lp = [(y, z) for _, y, z in ring(jx)]
        ID.stepped_collar_band(
            K, 'H9E_fs_collar_%d' % i, jx, lp, clamp_indices=(1, 9, 4, 6),
            # Leave the first joint's projected port breach at x=0.623 clear.
            crown_out=0.096, base_in=0.048, strap=(0.042, 0.062 if i == 0 else 0.122), lip=(0.030, 0.048),
            bevel_x=0.012, clamp_x=0.138, clamp_w=0.092, clamp_out=0.020, clamp_in=0.010,
            stud_r=0.015, stud_h=0.013,
        )

    # 3b. Machined transom and capacitor-hoop shoulder collars (strictly inside hull x extents).
    ID.shoulder_collar(
        K, 'H9E_fs_shoulder_stern', TRANSOM + 0.04, TRANSOM + 0.16,
        [(y, z) for _, y, z in ring(TRANSOM + 0.04)], [(y, z) for _, y, z in ring(TRANSOM + 0.16)],
        base_out=0.038, crown_out=0.062, sink=-0.024,
    )
    # Brushed-titanium stepped bevel crowns framing the exposed upper arches of all 4 capacitor hoops.
    hoop_rim = (1.12, 1.00, 0.40)
    for i, hx in enumerate(HOOPS):
        hlp = [(y, z) for _, y, z in octagon(HP, hx, *hoop_rim, JACKET_Z, SADDLE_SEAT)]
        for sgn, tag in ((1.0, 'f'), (-1.0, 'a')):
            xa, xb = sorted((hx + sgn * 0.10, hx + sgn * 0.21))
            ID.shoulder_collar(
                K, 'H9E_fs_hoop_%d_%s' % (i, tag), xa, xb, hlp, hlp,
                skip_fn=lambda y, z: z < 0.62,
                base_out=0.022, crown_out=0.042, sink=-0.020,
            )

    # 3c. Stern command deck armor frame, aft registry plate, flank registry plates, and spinal foredeck crest.
    p_cmd, n_cmd = surf_deck(-5.36, 0.0)
    ID.armor_plate_frame(
        K, 'H9E_fs_cmdframe', p_cmd, (1.0, 0.0, 0.0), n_cmd,
        length=1.34, width=0.56, border=0.056, height=0.036, sink=0.022, registry_bars=False, scale=0.76,
    )
    p_aftp, n_aftp = surf_deck(-4.40, 0.0)
    ID.armor_plate_frame(
        K, 'H9E_fs_aftframe', p_aftp, (1.0, 0.0, 0.0), n_aftp,
        length=0.58, width=0.92, border=0.050, height=0.034, sink=0.020, registry_bars=True, scale=0.72,
    )
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        p_reg, n_reg, t_reg = surf_flank(-1.26, side, -0.36)
        ID.armor_plate_frame(
            K, 'H9E_fs_regplate_%s' % sn, p_reg, t_reg, n_reg,
            length=1.08, width=0.25, border=0.040, height=0.028, sink=0.022, registry_bars=True, scale=0.74,
        )
    # Iconic rectilinear Meridian tri-bar crest riding atop the forward spinal jacket deck ahead of HOOPS[0].
    spine_top = JACKET_Z + JACKET_SECTION[1]
    ID.meridian_insignia_crest(
        K, 'H9E_fs_crest', 5.48, 0.0, lambda x, y: spine_top,
        half_x=0.38, half_y=0.46, scale=0.74,
    )

    # 4. Architectural viewport surrounds on W1/W2 + recessed cool-blue flank optical slit galleries.
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        for i, (wx, slope) in enumerate(((1.27, -0.28), (-3.79, 0.14)), 1):
            nrm = Vector((slope, side, 0.0)).normalized()
            ID.dress_window_cluster(
                K, 'H9E_fs_trim_win_W%d%s' % (i, sn),
                (wx, side * section(wx)[0], -0.19), nrm, (0.0, 0.0, 1.0),
                0.33, 0.065, frame_proud=0.036, sink=0.028, lintel_ext=0.072, mullions=False, scale=0.80,
                frame_u=0.052, frame_v=0.062, ru=0.034, rv=0.038,
            )
        for tag, gx, gz, glen, gpanes in (
            ('fwd',  3.45, -0.26, 0.84, 4),
            ('mid', -2.30, -0.26, 0.82, 4),
            ('aft', -4.12,  0.25, 0.52, 3),
        ):
            p_g, n_g, t_g = surf_flank(gx, side, gz)
            ID.recessed_slit_gallery(
                K, 'H9E_fs_gallery_%s_%s' % (tag, sn), p_g, t_g, n_g,
                glen, 0.070, panes=gpanes, depth=0.032, sink=0.022, lintel_ext=0.060, scale=0.76,
            )

    # 5. Restrained cool blue-white naval approach markers (flanking Dp/Ds drone bay doors + bow/stern corners).
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        for k, mx in enumerate((-4.60, -6.12)):
            p_m, n_m, t_m = surf_flank(mx, side, 0.25)
            ID.naval_approach_marker(
                K, 'H9E_fs_marker_bay%d_%s' % (k, sn), p_m, t_m, n_m,
                length=0.14, width=0.048, height=0.026, sink=0.018,
            )
        for tag, mx, yin in (('bow', 5.74, 0.16), ('stern', -6.32, 0.22)):
            p_m, n_m = surf_deck(mx, side * (section(mx)[0] - 0.32 - yin))
            ID.naval_approach_marker(
                K, 'H9E_fs_marker_%s_%s' % (tag, sn), p_m, (1.0, 0.0, 0.0), n_m,
                length=0.18, width=0.048, height=0.026, sink=0.018,
            )


def interior(K):
    for name, lo, hi in zip(('stern', 'midships', 'bow'),
                            (TRANSOM + 0.18, JOINTS[1] + 0.09, JOINTS[0] + 0.09),
                            (JOINTS[1] - 0.09, JOINTS[0] - 0.09, 6.28)):
        K.deck(name + '_main', -0.23, lo, hi, inset=0.50)
        K.deck(name + '_service', -0.43, lo, hi, inset=0.59)
        for i, t in enumerate((0.08, 0.50, 0.92)):
            K.bulkhead(f'{name}_{i}', lo + (hi - lo) * t, inset=0.35, t=0.10)
        K.room(name + '_corridor', 'hcorr', lo + 0.13, hi - 0.13, -0.25, 0.25, -0.17, 0.14,
               note='pale crew corridor along the main deck')
        K.room(name + '_emergency', 'hemerg', lo + 0.15, hi - 0.15, -0.055, 0.055, 0.15, 0.18)
        for side, tag in ((1, 'p'), (-1, 's')):
            y0, y1 = sorted((side * 0.39, side * 0.74))
            K.room(name + '_racks_' + tag, 'hrack', lo + 0.25, (lo + hi) / 2, y0, y1, -0.16, 0.10)
    K.room('ion_capacitors', 'machinery', 3.56, 5.63, 0.34, 0.80, -0.16, 0.14)
    K.room('plasma_feed', 'magazine', 1.0, 2.85, -1.20, -0.35, -0.16, 0.20)
    K.room('plasma_distribution', 'magazine', -0.85, 0.30, 0.39, 0.88, -0.62, -0.47)
    K.room('reactor', 'core', -2.39, -0.92, -0.38, 0.38, -0.65, -0.45)
    K.room('engine_room', 'engroom', -6.60, -5.61, -1.08, 1.08, -0.15, 0.29)
    K.room('drone_handling', 'hold', -5.58, -4.03, -1.24, 1.24, -0.15, 0.29)
    K.point('core', 'hp_core', (-1.68, 0, -0.52))
    K.armour('saddle', SHELL, 'inward shell and dark liner, behind the plate grid')
    for i, x in enumerate(JOINTS, 1):
        K.break_line(f'B-{i}', x, 'module ring fails first, then the ragged interior frames tear',
                     path=[(x, 2.65), (x, 1.37), (x + 0.09, 0.59), (x - 0.09, 0.0),
                           (x + 0.07, -0.53), (x, -1.40), (x, -2.65)])


def build(K):
    import kit
    HP = kit.HP
    for name, material in HP.MATS.items():
        kit.MATS.setdefault(name, material)
    K.hull_sections = SECTIONS
    K.hull_rounded = False
    shell = K.loft_rings('H9E_saddle', [ring(row[0]) for row in KEYS], 'hgrey', grp='hull')
    md = shell.modifiers.new('shell', 'SOLIDIFY')
    md.thickness, md.offset, md.use_rim = SHELL, -1, True
    K.mass('Armoured saddle', shell, 'pale module plate',
           note='wide shoulders, pinched waist, solid transom and an armoured flat belly')
    spine(K, HP)
    bow(K, HP)
    fittings(K, HP)
    finish_shell(K, HP)
    meridian_trim(K, HP)
    interior(K)
    for name in HP.METALLIC:
        kit.mat(name).node_tree.nodes['Principled BSDF'].inputs['Metallic'].default_value = 0.35
    K.colour('Pale steel-grey', BOW, STERN, 'even hull panel grid')
    K.colour('Steel-blue trim', BOW, STERN, 'joint rings, capacitor hoops and drive lips')
    K.colour('Implant-blue', BOW, STERN, 'interrupted flank line, recessed contacts and drive throats')
    K.change('Seat the octagonal cannon in the solid saddle.', 'Keep a clear muzzle and four distinct hoops in the Directorate trim.')
    K.change('3807 run 1: the protruding octagonal bow collar and round bore become a blunt armoured bow block with the ion cannon in a recessed emitter trench',
             'R183 (1) and Neon\'s #3751 audit: Cordon, Dominion and Iron Mandate all carry the trench in a blunt bow face; the jacket flares into the block so the spine-gun line stays')
    K.change('Flatten the deep keel and segment the light line.', 'Picket and Cordon set the faceted belly and panel language.')
    K.change('Add launch origins to the two flush flank doors.', 'Both serve the one hangar already in the Vanguard rules.')
    K.fix('2094 run 6: the saddle and jacket plates were bare raised tiles with no milled detail, unlike Picket H7 and Cordon H8',
          '3122 run 1: the same R540/R551 register as H7 and H8: milled service slots and counterbores with dark well floors and return walls cut into each plate')
    K.fix('2094 run 6: the 0.74 wide nozzles sat on a 1.0 pitch, so a doubled test mouth landed on its neighbour lip and the stage 7 self-test passed a broken export (failed on main too)',
          '3122: restored 0.74 by 0.62 rectangular mouths on a 1.00 pitch, in one flat row of four filling the transom')
