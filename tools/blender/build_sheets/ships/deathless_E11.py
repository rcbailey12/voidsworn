# deathless_E11: The Unsetting, the Eclipse flagship (class Tomb-ark, 28.0 world units). Issue 532, Eclipse build sheets.
# Accepted picture: contrib/muse/design/concept_round8c_2026_11/deathless_E11_beauty.jpg and _sheet.jpg (R206).
# data.js d_boss: gauss T, gauss T, doom F, flak T; ability nova (the spinal shell); no hangar.
# Designer of record: Opus (R205, R207). The concept guides; it is not traced.
# Measured off the 8c sheet's true views (the top view sets the scale, 1607 px = 28 units; the side view its own): the
# crescent 10.8 across, its back at 39 percent; horns at the prow; the body 4.6 to 4.9 wide behind the crescent, tapering to
# about 3.8 at the band collar (75 percent) and flaring again at the stern feathers; the body about 3.6 deep, the batteries
# raising it to 5.6 at the turrets; hull length to beam 5.7 and length to height 7.0 (median over the middle 60 percent).
# +X bow, +Y port, +Z up. Prow (horn tips) x = +14.0, engine exits x = -14.0. The projector's axis z = -0.45.
import math

CODE = 'deathless_E11'
NAME = 'The Unsetting (Eclipse flagship)'
FACTION = 'Eclipse (deathless)'
CLASS = 'Tomb-ark'
LENGTH = 28.0
GAME = "data.js d_boss (cls 'Tomb-ark'); length from godot/render/hull_table.gd CLS_LEN['Tomb-ark'] = 28.0 (drawn x SHIP_K 1.6 = 44.8 on the board)"
BEAUTY = 'contrib/muse/design/concept_round8c_2026_11/deathless_E11_beauty.jpg'
KIT = 'eclipse'
CONCEPT_SHEET = 'contrib/muse/design/concept_round8c_2026_11/deathless_E11_sheet.jpg'
# the true views on the 8c sheet (x0, y0, x1, y1), bow on the right; the escort is a separate shape and is left out
CONCEPT_VIEWS = dict(top=dict(box=(139, 23, 1747, 670), largest=True, flip=True), side=dict(box=(143, 704, 1824, 1079), largest=True, flip=True))
CROPS = [('bow (crescent and projector)', (900, 300, 1920, 1100)), ('midships (batteries)', (450, 60, 1250, 620)), ('stern (engines and feathers)', (0, 20, 760, 560))]
SHEET = dict(version=3, round='third sheet (R221 weapons, pass 2)', date='2026-11-12', blend='opus532e\\w\\w3',
             before='First full layout', before_note='The first complete E11 layout, built with the Eclipse kit and run through the check before any fix.',
             during='While designing, the check also caught (and the design fixed): deck hatches and the core port sunk in the curved tier, the belt lights inside the belt, '
                    'heat panels covered by the stern feathers (moved forward of the band collar), the aft flak twin sweeping through deck hatches (moved to the deck edge), '
                    'and, after the crescent was raised over the nose, the fore twin\'s barrels striking the tier when trained aft (the tier now starts behind its sweep).' + ' ' + 'R221 weapon rebuild (this sheet): the new null cannons, shredders and corona arc emitter checked at zero on their first full run, with the new LANE test and the emitter\'s own firing lane.')

# D22-HYBRID: the approved mesh packets, one plain list of names so stale_bakes.feeds() traces every one of them
HYBRID_FILES = ('d22_hybrid/install.py', 'd22_hybrid/surface.py', 'd22_hybrid/D22_23.json', 'd22_hybrid/hull.npz',
                'd22_hybrid/crescent.npz', 'd22_hybrid/machines.npz', 'd22_hybrid/interior.npz')

PEXP = (2.8, 2.3)   # the oval section: flatter over the deck, round in the flanks and belly
# (x, half-beam port, half-beam starboard, bottom, top, -, -): the body, nose first (the nose sits inside the crescent's root)
HULL = [
    (5.6, 1.3, 1.3, -1.3, 0.5, 0, 0),
    (4.7, 1.7, 1.7, -1.6, 0.85, 0, 0),
    (3.5, 2.15, 2.15, -1.9, 1.35, 0, 0),
    (2.0, 2.38, 2.38, -2.05, 1.95, 0, 0),
    (-2.0, 2.3, 2.3, -2.05, 1.95, 0, 0),
    (-5.6, 2.1, 2.1, -1.95, 1.85, 0, 0),
    (-7.0, 1.88, 1.88, -1.82, 1.72, 0, 0),
    (-8.4, 1.92, 1.92, -1.85, 1.76, 0, 0),
    (-9.4, 1.75, 1.75, -1.94, 1.86, 0, 0),
    (-10.2, 1.42, 1.42, -2.0, 1.92, 0, 0),
    (-10.8, 1.1, 1.1, -2.0, 1.92, 0, 0),
    (-11.4, 0.76, 0.76, -1.93, 1.85, 0, 0),   # issue 618: the body ends 0.9 sooner and narrows in plan to the nozzle stack's own
                                              # width (its height kept, so the side view holds): the fins grip the stack and every
                                              # nozzle stands 2.6 clear behind it, seen past the flanks from the beauty camera
]
PL = dict(keep3d=True, size=(0.32, 0.75), thick=(0.03, 0.09), skip=0.07, stack=0.35, mats={'violet': 5, 'mauve': 4, 'shade2': 2, 'lilac': 1})

# the crescent: two ellipses in plan (d = distance aft of the prow, y to port), the outer through the horn tips and the back,
# the inner through the horn tips and the inner wall
CO, AO, BO = 5.168, 5.932, 5.4   # outer: centre d, semi-axis along the length, half-width (back at d 11.1, 39.6 percent)
CI, AI, BI = 2.983, 4.217, 3.75   # inner (its back, the inner wall, at d 7.2: the band is 3.9 deep at the root, as the plan; 1.65 wide at the sides, between the plan's 1.3 and the beauty's)
PHI_H = math.degrees(math.acos((0.0 - CO) / AO))   # the horn tip on the outer ellipse
PSI_H = math.degrees(math.acos((0.0 - CI) / AI))
Z0 = -0.2                        # the projector axis
ZC = 0.3                         # the crescent's root plane (it rides up over the body's nose, the concept's plan and profile)


def cres(phi_deg, u):
    """a point across the crescent at outer angle phi (0 = the back, + to port), u = 0 inner edge, 1 outer edge: (x, y)"""
    ph = math.radians(phi_deg); ps = math.radians(phi_deg * PSI_H / PHI_H)
    xo, yo = 14.0 - (CO + AO * math.cos(ph)), BO * math.sin(ph)
    xi, yi = 14.0 - (CI + AI * math.cos(ps)), BI * math.sin(ps)
    return xi + (xo - xi) * u, yi + (yo - yi) * u


def cz(phi_deg, u):
    """the lower blade's top and bottom at (phi, u): thick at the inner wall, knife-thin at the rim, drooping to the horns"""
    f = min(1.0, abs(phi_deg) / PHI_H)
    zc = ZC - 1.6 * f ** 1.3
    # issue 618 (the Board's massing round): one thick band, its outer wall carrying thickness far round the horns
    h_in = 0.2 + 1.0 * (1 - f) ** 0.7
    h_out = 0.12 + 0.6 * (1 - f) ** 0.8
    th = h_in * (1 - u) + h_out * u
    return zc - 0.4 * th, zc + 0.6 * th


def build(K):
    import kit as _k
    from mathutils import Vector

    def surf(x, side, z):
        return K.surf(x, side, z)

    hull = K.hull(HULL, 'violet', shell=0.22, plates=dict(PL, seed=11, inv=['body_plates']), rounded=True, pexp=PEXP)
    K.mass('Hull: the oval body', hull, 'Eclipse violet plate', note='widest behind the crescent, waisted at the band collar, flaring at the stern')
    K.mark('body', 'hull', ['bevel', 'step', 'overhang'])

    # ---------------- the crescent shade: a lower blade, an upper layer, a root layer; a corona line on every rim ----------------
    N = 72
    phis = [-PHI_H + 2 * PHI_H * i / N for i in range(N + 1)]
    US = (0.0, 0.33, 0.66, 1.0)
    rings = []
    for ph in phis:
        bot = []; top = []
        for u in US:
            x, y = cres(ph, u); zb, zt = cz(ph, u)
            bot.append((x, y, zb)); top.append((x, y, zt))
        rings.append(bot + top[::-1])
    K.mass('Crescent lower blade', K.loft_rings('E11_crescent_blade', rings, 'violet',
                                                plates=dict(PL, seed=21, faces=[0, 1, 2, 3, 4, 5, 6, 7], size=(0.3, 0.65), stride=2, inv='crescent_plates')),
           'Eclipse violet and mauve plate', note='a broad brim: 1.2 thick at the inner wall, 0.6 at the back rim, thin at the horns; it falls 1.6 from the root to the horns')
    # issue 618 (the Board's massing round, against the whole concept): one thick tiered band, not two thin blades with a gap.
    # The upper layer is the broad outer band, flush with the blade's outer wall (so the rim is one thick wall) over the outer
    # 62 percent of the width, to 140 degrees either side; the inner 38 percent is the stepped inner layer close against it,
    # a step down at U_S; the root layer sits on the broad band over the root
    PHI_U, U_S = 140.0, 0.38

    def t_up(ph):
        return max(0.08, 0.34 * (1 - min(1.0, abs(ph) / PHI_U) ** 2) ** 0.5)
    up_rings = []
    for i in range(N + 1):
        ph = -PHI_U + 2 * PHI_U * i / N
        t = t_up(ph)
        bot = []; top = []
        for u in (U_S, (U_S + 1.0) / 2, 1.0):
            x, y = cres(ph, u); zb, zt = cz(ph, u)
            bot.append((x, y, zt - 0.02)); top.append((x, y, zt + t - (0.045 if u == 1.0 else 0.0)))
        up_rings.append(bot + top[::-1])
    K.mass('Crescent upper layer', K.loft_rings('E11_crescent_upper', up_rings, 'mauve',
                                                plates=dict(PL, seed=22, faces=[2, 3, 4, 5], size=(0.3, 0.6), stride=2, inv='crescent_plates')),
           'mauve plate', note='the broad outer band, flush with the outer wall, to 140 degrees either side; the inner layer steps down inside it')
    PHI_R, U_R0, U_R1 = 64.0, 0.5, 0.85
    r_rings = []
    for i in range(N // 2 + 1):
        ph = -PHI_R + 2 * PHI_R * i / (N // 2)
        f = abs(ph) / PHI_R
        t0 = t_up(ph)
        t = max(0.04, 0.2 * (1 - f ** 2) ** 0.5)
        bot = []; top = []
        for u in (U_R0, (U_R0 + U_R1) / 2, U_R1):
            x, y = cres(ph, u); zb, zt = cz(ph, u)
            bot.append((x, y, zt + t0 - 0.02)); top.append((x, y, zt + t0 + t - (0.05 if u in (U_R0, U_R1) else 0.0)))
        r_rings.append(bot + top[::-1])
    K.mass('Crescent root layer', K.loft_rings('E11_crescent_root', r_rings, 'violet',
                                               plates=dict(PL, seed=23, faces=[2, 3, 4, 5], size=(0.3, 0.55), stride=2, inv='crescent_plates')),
           'violet plate', note='the third, shortest layer on the broad band over the root')
    # corona lines (factions.md: a thin cold line along the rim of every shade plate): the band's outer rim and the inner rim
    K.strip('E11_corona_rim', [(*cres(ph, 1.0), cz(ph, 1.0)[1] + (t_up(ph) - 0.045 if abs(ph) <= PHI_U else 0.0) + 0.005) for ph in phis], w=0.034, t=0.025)
    inner = []
    for ph in phis:
        x, y = cres(ph, 0.0)
        inner.append((x + 0.04, y, cz(ph, 0.0)[1] + 0.005))
    K.strip('E11_corona_inner', inner, w=0.032, t=0.022)
    K.mark('crescent', 'shade', ['band', 'layer', 'corona', 'plate'])
    K.mark('crescent_plates', 'plate', ['slab', 'step', 'bevel', 'fastener'])

    # ---------------- the corona arc projector (doom F), out of the crescent's inner wall ----------------
    K.spinal('A1', (5.1, 0.0, Z0), 7.56, r=0.66, collar_r=1.02, collar_len=3.2, block_len=1.6, block_r=0.84, slot='F', weapon='doom',
             inv='projector', note='the corona arc emitter on the axis, through the crescent: a capacitor column ending in a crown of electrode horns round a black shade disc; the spinal shell (nova) fires from it')
    K.seat('A1', 'E11_crescent_blade', 'the emitter runs out through the crescent\'s inner wall: its breech plate courses are seated in the blade',
           ['breech%d_plate_%s' % (i, m) for i in (0, 1) for m in ('mauve', 'violet', 'shade2')])
    import bpy as _bpy
    for nm_, ob_, col_ in (('Projector breech collars', 'A1_mount_mauve', 'mauve and violet'), ('Projector shaft', 'A1_body_violet', 'violet and mauve'), ('Projector muzzle block', 'A1_body_mauve', 'mauve')):
        K.mass(nm_, _bpy.data.objects[ob_], col_, note='a part of the kit projector, counted as its own mass')

    # ---------------- the body: the neck brow, dorsal tiers, flank belt, skirt, band collar ----------------
    def tier(name, x0, x1, hw0, hw1, lift, seed):
        # a layered plate tier lying on the deck: a rounded section following the hull's top, sloped at both ends
        secs = []
        for x, k in ((x0, 0.0), (x0 - 0.7, 1.0), (x1 + 0.6, 1.0), (x1, 0.0)):
            zt_ = K.deck_z(x, 0.0); hw = hw0 + (hw1 - hw0) * (x0 - x) / (x0 - x1)
            secs.append((x, hw * (0.75 + 0.25 * k), hw * (0.75 + 0.25 * k), zt_ - 0.45, zt_ + lift * (0.25 + 0.75 * k), 0, 0))
        return K.loft(name, secs, 'mauve', rounded=True, pexp=(3.2, 2.0), plates=dict(PL, seed=seed, faces=list(range(0, 12)), size=(0.3, 0.6), inv='body_plates'))
    K.mass('Dorsal tier', tier('E11_tier1', -0.2, -5.5, 1.45, 1.25, 0.26, 31), 'mauve plate',
           note='the layered plate tier along the spine (the concept\'s raised plate rows), a quarter unit proud')
    def tier_z(x, y):
        # the dorsal tier's rounded top at (x, y): its section is (hw, deck - 0.45 .. deck + 0.26), deck exponent 3.2
        hw = 1.45 + (1.25 - 1.45) * (-0.2 - x) / 5.3; zt_ = K.deck_z(x, 0.0); zb_, zt2 = zt_ - 0.45, zt_ + 0.26
        return (zb_ + zt2) / 2 + (zt2 - zb_) / 2 * max(0.0, 1 - (abs(y) / hw) ** 3.2) ** (1 / 3.2)
    # Issue 3830 (Neon look_3245_colab_1213 crop eclipse_02: "two dorsal twin turrets perched on narrow stalks"; issue 3820 item 1):
    # the round drums under T1 and T2 read as stalks under the wide hoods. Each is now an EW-1 hull-fused teardrop barbette, as on
    # E15: a wide C1 concave-flared blister grown out of the deck (T1) or tier 1 (T2), longer aft, rising to a round lip the
    # turret's own foot sits on, at the drum's old top height, so T1 still fires aft over T2's muzzles.
    def host_z(x_, y_):
        z_ = K.deck_z(x_, y_)
        if -5.5 <= x_ <= -0.2 and abs(y_) < 1.2:
            z_ = max(z_, tier_z(x_, y_))
        return z_

    # Issue 3830 (Neon look_3830_eclipse_r1: "smooth featureless clay cones on a ribbed deck"): the barbette's skin is cut, not
    # painted. Three machined course grooves ring it at even heights and eight etched seams run up it (paired edge samples so
    # each cut has crisp walls), the same cut-in language as the deck's ribs and E15's Gatehouse courses; the lip stays clean
    # for the turret's foot. Kit band registers do not help here: the loft quads are smaller than one Gatehouse course.
    BARB_GROOVES = (.27, .49, .71)          # course grooves, as a share of the barbette's height
    BARB_SEAMS = 8                          # etched seams up the flanks
    BARB_CUT, BARB_HALF = .034, .011        # groove depth and half width (sheet units, share of height for the courses)

    def teardrop_barbette(name, cx, z_top, r_top, rx_f, rx_a, ry, tail_taper=.40, n=48):
        prof = [(0.00, 1.00, True, 0.), (0.02, 1.00, False, 0.), (0.16, 0.76, False, 0.), (0.34, 0.50, False, 0.),
                (0.56, 0.27, False, 0.), (0.78, 0.10, False, 0.), (1.00, 0.00, False, 0.)]
        fl_of = lambda sh: next(f0 + (f1 - f0) * (sh - s0) / (s1 - s0) for (s0, f0, _, _), (s1, f1, _, _) in zip(prof, prof[1:])
                                if s0 <= sh <= s1)
        for g in BARB_GROOVES:
            prof += [(g - BARB_HALF, fl_of(g - BARB_HALF), False, 0.), (g, fl_of(g), False, BARB_CUT),
                     (g + BARB_HALF, fl_of(g + BARB_HALF), False, 0.)]
        prof.sort(key=lambda r: r[0])
        seam_at = [math.pi / BARB_SEAMS + 2 * math.pi * k / BARB_SEAMS for k in range(BARB_SEAMS)]
        # a seam centre that lands on a ring sample replaces it (Artoo: a second vertex there made zero-area quads)
        angs = sorted([(2 * math.pi * j / n, 0) for j in range(n)
                       if all(abs(math.remainder(2 * math.pi * j / n - a, 2 * math.pi)) > 1e-6 for a in seam_at)] +
                      [(a + e * .016, 1 if e == 0 else 0) for a in seam_at for e in (-1, 0, 1)])
        rings = []
        for s_h, fl, buried, cut in prof:
            rxf, rxa, ryt = (r_top + (r - r_top) * fl for r in (rx_f, rx_a, ry))
            ring = []
            for ang, seam in angs:
                c, sn = math.cos(ang), math.sin(ang)
                d = cut + (BARB_CUT * .8 if seam and .04 < s_h < .9 else 0.)
                if c >= 0:
                    ex, ey = rxf * c, ryt * sn
                else:
                    ex, ey = rxa * c, ryt * (1 - tail_taper * fl * (-c) ** 1.32) * sn
                k = max(0., 1 - d / max(math.hypot(ex, ey), 1e-6))       # cut straight in toward the barbette's axis
                px, dy = cx + ex * k, ey * k
                zs = host_z(px, dy)
                zt_ = zs - .14 if buried else min(z_top - .012, zs - .008) + (z_top - min(z_top - .012, zs - .008)) * s_h ** .85
                ring.append((px, dy, zt_))
            rings.append(ring)
        ob = K.loft_rings(name, rings, 'violet')
        for f_ in ob.data.polygons:
            f_.use_smooth = True
        ob.data.set_sharp_from_angle(angle=math.radians(38))
        return ob
    K.mass('Barbette, fore battery', teardrop_barbette('E11_barb1', 2.4, 2.10, .66, 1.25, 2.05, 1.12),
           'violet plate', note='EW-1 hull-fused teardrop barbette grown out of the deck (issue 3830), lip at the old drum top: the fore battery fires aft over the tier and the aft battery\'s muzzles')
    K.mass('Barbette, aft battery', teardrop_barbette('E11_barb2', -2.2, 2.85, .68, 1.30, 1.15, 1.10, tail_taper=.25),
           'violet plate', note='EW-1 hull-fused teardrop barbette grown out of tier 1 (issue 3830) that superfires the aft battery over the fore one')
    K.mark('dorsal_tiers', 'tier', ['face', 'roof', 'opening'])
    K.mass('Flank belt', K.band('E11_belt', [2.8, 2.0, -2.0, -5.6, -6.7], -0.05, 0.4, 0.12, 'gunv',
                                plates=dict(PL, seed=41, size=(0.5, 1.1), thick=(0.07, 0.16), skip=0.12, stack=0.5, mats={'lilac': 4, 'mauve': 3, 'violet': 1}, inv='belts'), k=3),
           'grey-mauve armour boxes', note='a raised strake at mid height, both flanks')
    K.mass('Lower skirt', K.band('E11_skirt', [2.6, 2.0, -2.0, -5.6, -6.7], -1.6, -0.45, 0.07, 'violet',
                                 plates=dict(PL, seed=42, size=(0.28, 0.4), thick=(0.04, 0.1), stack=0.1, inv='skirt')),
           'deep violet tall plates', note='tall narrow plates hanging below the belt')
    K.mark('belts', 'belt', ['band', 'plate']); K.mark('skirt', 'belt', ['band', 'plate'])
    bc = [(x, h + 0.2, h + 0.2, zb - 0.2, zt + 0.2, 0, 0) for (x, h, zb, zt) in ((-6.95, 1.88, -1.82, 1.72), (-7.25, 1.89, -1.83, 1.73),
                                                                                 (-7.65, 1.9, -1.84, 1.74), (-7.95, 1.91, -1.84, 1.75))]
    K.mass('Band collar', K.loft('E11_band', bc, 'gunv', rounded=True, pexp=PEXP,
                                 plates=dict(PL, seed=43, size=(0.28, 0.32), thick=(0.06, 0.12), stack=0.0, skip=0.0, mats={'mauve': 3, 'lilac': 2, 'violet': 2}, inv='band_collar')),
           'violet gunmetal with segmented blocks', note='the heavy band ring at 77 percent')
    K.mark('band_collar', 'belt', ['band', 'plate'])

    # ---------------- the stern feathers: three rows of eight swept shade blades ----------------
    import kit as kk
    nf = 0
    # issue 618: the last row ends at the hull's end (was 0.6 past the old end), so the stacked nozzles stand clear behind the feathers
    # issue 2460 round 2 (Ryan's Nov 30 playtest, the Archive-ship: "back paneling merged"): the blades crossed each other (64
    # blade-on-blade crossings) and the hull plating poked up through them; no hull plate is laid under a blade (keep-outs).
    # Round 3 (Neon's review; the fit check's CROSS test found 37 crossings left): each row's root is bedded in the hull and only
    # its tail lifts, just enough to clear the row behind it, that row's step plates included; each blade is at most 86 percent
    # of the actual distance to its neighbours round the hull at that station (the hull is a 2.5 : 1 oval, so equal angles are
    # not equal spacing). The blades are one layered set (K.no_cross): no blade or step passes through another unit.
    ROWS = [(-8.2, 2.0), (-9.4, 2.0), (-10.6, 0.8)]
    FS = (0.0, 0.175, 0.35, 0.525, 0.7, 0.85, 1.0)    # blade sections (0, 0.35 and 0.7 carry the step plate)
    TH0, RISE, CLEAR, BED = 0.08, 0.04, 0.015, -0.01

    def ring_pts(x, row):
        """the 12 blade roots of a row at station x: (point on the hull, outward normal, tangent, width cap from neighbours)"""
        s_ = kk.sec_at(HULL, x); ring_ = kk._round_sec(s_[1], s_[2], s_[3], s_[4], 0.0, 96, *PEXP); zc = (s_[3] + s_[4]) / 2
        out = []
        for k in range(12):
            a = math.radians(15 + 30 * k + (15 if row == 1 else 0))
            best = min(range(96), key=lambda i: abs(math.atan2(ring_[i][1] - zc, ring_[i][0]) - math.atan2(math.sin(a), math.cos(a))))
            p0 = Vector((x, ring_[best][0], ring_[best][1])); p1 = Vector((x, ring_[(best + 1) % 96][0], ring_[(best + 1) % 96][1]))
            out.append([p0, Vector((0, p0.y, p0.z - zc)).normalized(), (p1 - p0).normalized()])
        for k in range(12):
            out[k].append(0.86 * min((out[k][0] - out[k - 1][0]).length, (out[k][0] - out[(k + 1) % 12][0]).length))
        return out

    def blade(row, k, lifts_, rings_):
        """one blade's sections and its step plate's rings, for the lifts at FS"""
        sec = []
        for j, f in enumerate(FS):
            p0, nrm, tang, cap = rings_[j][k]
            w = min(1.04 * (1 - f) + 0.34 * f, cap); th = TH0 * (1 - 0.5 * f)
            c = p0 + nrm * lifts_[j]
            sec.append([c - tang * w / 2, c + tang * w / 2, c + tang * w / 2 * 0.92 + nrm * th, c - tang * w / 2 * 0.92 + nrm * th])
        ss = [sec[0], sec[2], sec[4]]
        mid = [(q[0] + q[1]) / 2 for q in ss]
        nr = [(q[3] - q[0]).normalized() for q in ss]
        step = [[mid[j] + (ss[j][1] - ss[j][0]) * 0.22 * sg + nr[j] * (0.08 * (1 - 0.17 * j) + dz) for sg, dz in ((-1, 0), (1, 0), (0.9, 0.05), (-0.9, 0.05))]
                for j in range(3)]
        return sec, step

    def cloud(secs):
        """points over a row's blades and steps, densely along x (the loft is linear between sections)"""
        pts = []
        for rs in secs:
            for a_, b_ in zip(rs, rs[1:]):
                for q in range(7):
                    t = q / 6
                    pts += [u.lerp(v, t) for u, v in zip(a_, b_)]
        return pts
    # the rows are laid aft first: each blade's lift at a section is the highest point of the row behind it (blade or step)
    # under its footprint between its neighbouring sections, plus CLEAR, and never below the bedded root's sweep
    built_ = {}
    behind = []
    for row in reversed(range(len(ROWS))):
        x0, L = ROWS[row]; xs_ = [x0 - L * f for f in FS]
        rings_ = [ring_pts(x, row) for x in xs_]
        mine = []
        for k in range(12):
            lk = []
            for j, f in enumerate(FS):
                p0, nrm, tang, cap = rings_[j][k]
                w = min(1.04 * (1 - f) + 0.34 * f, cap)
                need = BED + RISE * f * f
                lo_, hi_ = xs_[min(len(FS) - 1, j + 1)] - 0.02, xs_[max(0, j - 1)] + 0.02
                for q in behind:
                    if lo_ <= q.x <= hi_ and abs((q - p0).dot(tang)) <= w / 2 + 0.04:
                        need = max(need, (q - p0).dot(nrm) + CLEAR)
                lk.append(need)
            sec, step = blade(row, k, lk, rings_)
            built_[(row, k)] = (sec, step, rings_)
            mine += [sec, step]
        behind = cloud(mine)
    for row, (x0, L) in enumerate(ROWS):
        for k in range(12):
            sec, step, rings_ = built_[(row, k)]
            for j in range(len(FS)):
                p0, _, _, cap = rings_[j][k]
                K.keepouts.append((p0.copy(), min(1.04 * (1 - FS[j]) + 0.34 * FS[j], cap) / 2))   # no hull plate under the blade
            ob = K.no_cross(K.loft_rings('E11_feather_%d_%d' % (row, k), sec, ['violet', 'mauve', 'shade2'][(row + k) % 3]), 'feathers', '%d_%d' % (row, k))
            # the thickness step: a narrower second plate on each blade's root half (sections at f 0, 0.35 and 0.7)
            K.no_cross(K.loft_rings('E11_feather_step_%d_%d' % (row, k), step, 'shade2'), 'feathers', '%d_%d' % (row, k))
            K.built.append(dict(id='feather_%d_%d' % (row, k), kind='feather', inv=['feathers'], shaped=True, detailed=True, subs=['blade', 'step']))
            nf += 1
            if k in (0, 3, 6, 9):
                K.mass('Feather row %d, blade %d' % (row + 1, k + 1), ob, 'violet blade', note='swept shade blade, lifting aft')
        # a step plate along each row's root (the thickness step where the next row overlaps)

    # ---------------- batteries, by data.js slot ----------------
    K.gun('T1', (2.4, 0.0, 2.1), 0, 5, barrels=2, cal=0.13, blen=2.0, size=1.35, slot='T', weapon='gauss', inv='main_guns',
          note='fore null cannon: EW-1 shrouded twin rail pair on a hull-fused teardrop barbette behind the crescent')
    K.gun('T2', (-2.2, 0.0, 2.85), 0, 3, barrels=2, cal=0.13, blen=2.0, size=1.35, slot='T', weapon='gauss', inv='main_guns', variant=1,
          note='aft null cannon, superfiring over T1; far enough aft that T1 fires aft over its muzzles')
    K.gun('F1', (-6.4, 0.0, K.deck_z(-6.4, 0.0)), 0, 12, barrels=2, cal=0.075, blen=1.1, size=0.85, slot='T', weapon='flak', inv='flak',
          note='null shredder: a fan of five needle rails, aft on the deck')
    # R241 (issue 676): the belly shredder F2 is cut: a second five-needle shredder on flak's 3 shots left each mount silent on some volleys

    # ---------------- deck and flank fittings ----------------
    K.corewin('CW1', (-3.75, 0.0, tier_z(-3.75, 0.0) - 0.01), (0, 0, 1), 0.34, inv='core_port', note='the core\'s light through a hex port in tier 1')
    K.hatchbox('HB1', (-4.6, 0.0, tier_z(-4.6, 0.0) - 0.02), 0.9, 0.5, 0.4, inv='shade_gen', note='raised deck housing (the shade generator) on tier 1')
    def deck_n(x, y):
        from mathutils import Vector as V_
        return tuple(V_((0, -(K.deck_z(x, y + 0.02) - K.deck_z(x, y - 0.02)) / 0.04, 1)).normalized())
    K.hatch('H1', (-6.1, 1.35, K.deck_z(-6.1, 1.35) + 0.04), deck_n(-6.1, 1.35), 0.32, inv='hatches', note='deck hatch aft, port')
    K.hatch('H2', (-6.1, -1.35, K.deck_z(-6.1, -1.35) + 0.04), deck_n(-6.1, -1.35), 0.32, inv='hatches', note='deck hatch aft, starboard')
    K.hatch('H3', (-3.2, 0.9, -1.97), (0, 0, -1), 0.4, inv='hatches', note='belly hatch, port')
    K.hatch('H4', (-3.2, -0.9, -1.97), (0, 0, -1), 0.4, inv='hatches', note='belly hatch, starboard')
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        K.thruster('Q1' + sn, (1.6, surf(1.6, side, 0.95), 0.95), K.surf_n(1.6, side, 0.95), inv='bow_thrusters', note='neck flank')
        for i, x in enumerate((2.6, 0.6, -1.4, -3.4)):
            z = 0.62
            K.lamp('L%d%s' % (i, sn), (x, surf(x, side, z), z), K.surf_n(x, side, z), inv='lamps', note='corona strip light over the belt', up=(1, 0, 0))
        K.vent('V1' + sn, (-6.0, max(surf(-5.6, side, 1.05), surf(-6.4, side, 1.05), key=abs) + 0.03 * side, 1.05), K.surf_n(-6.0, side, 1.05), 0.7, 0.32, slats=4,
               inv='vents', note='heat slot panel over the belt, ahead of the band collar')
        K.thruster('Q2' + sn, (-7.5, side * 2.1, 0.0), (0, side, 0), inv='stern_thrusters', note='on the band collar')

    # ---------------- engines: three stacked ----------------
    # issue 618 (the Board's massing round): three big nozzles stacked one over another, filling the stern's height (the
    # concept's side view and beauty), each a third of it, standing 2.6 clear behind the hull and its feathers
    for i, (z, nm) in enumerate(((1.35, 'upper'), (-0.04, 'centre'), (-1.43, 'lower'))):
        K.engine('E%d' % (i + 1), (-14.0, 0.0, z), 0.5, 2.14, bell=1.2, body_r=0.62, rings=3, nose='flat', inv='engines',
                 src='picture', note='%s engine of the stack' % nm)

    # ---------------- colour zones ----------------
    K.colour('Eclipse violet and mauve plate, violet-black shade (paint stage)', 14.0, -14.0, 'whole hull')
    K.colour('green-white corona line', 14.0, 2.9, 'every crescent rim')
    K.colour('core light', -3.0, -3.5, 'the core port')
    K.colour('pale grey-green weathering (paint)', 9.0, 6.0, 'inner crescent face')

    # ---------------- sculptural 3D Eclipse trim (Issue #2916 R2 fleet rollout, R372 violet-only) ----------------
    from eclipse import identity as FS
    FS.ensure_materials()

    # 1) Monumental sculpted obsidian-violet crown ridges + rim curbs along both bow crescent wings & root arch.
    def _cres_upper_pt(ph, u):
        x_, y_ = cres(ph, u)
        _, zt_ = cz(ph, u)
        t_ = t_up(ph)
        # Linear top profile matching E11_crescent_upper (drops 0.045 at u=1.0)
        drop = 0.045 * max(0.0, (u - 0.5 * (U_S + 1.0)) / max(1e-6, 1.0 - 0.5 * (U_S + 1.0)))
        return Vector((x_, y_, zt_ + t_ - drop))

    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        # Broad dorsal segmented crown spine along each crescent wing (phi = 34..130 deg, u = 0.62)
        phis_w = [side * (34.0 + 96.0 * i / 16) for i in range(17)]
        w_pts, w_nrm, w_acr, w_hw = [], [], [], []
        for ph in phis_w:
            p0 = _cres_upper_pt(ph, 0.50)
            p1 = _cres_upper_pt(ph, 0.74)
            pm = 0.5 * (p0 + p1)
            acr = (p1 - p0)
            hw = max(0.11, acr.length * 0.42)
            acr_n = acr.normalized()
            pa = _cres_upper_pt(ph + side * 1.5, 0.62)
            pb = _cres_upper_pt(ph - side * 1.5, 0.62)
            tang = (pa - pb).normalized()
            nrm = tang.cross(acr_n)
            if nrm.z < 0:
                nrm = -nrm
            nrm.normalize()
            w_pts.append(pm)
            w_nrm.append(nrm)
            w_acr.append(acr_n)
            w_hw.append(hw)
        FS.surface_crown_ridge(K, 'E11_trim_crown_cres_%s' % sn, w_pts, w_nrm, w_acr, w_hw, h=0.170, sink=0.052, segments=4)

        # Outer-rim armored bevel curb framing the outer corona line (phi = 16..134 deg, u = 0.90)
        phis_o = [side * (16.0 + 118.0 * i / 18) for i in range(19)]
        o_pts, o_nrm, o_acr, o_hw = [], [], [], []
        for ph in phis_o:
            p0 = _cres_upper_pt(ph, 0.84)
            p1 = _cres_upper_pt(ph, 0.95)
            pm = 0.5 * (p0 + p1)
            acr = (p1 - p0).normalized()
            pa = _cres_upper_pt(ph + side * 1.5, 0.90)
            pb = _cres_upper_pt(ph - side * 1.5, 0.90)
            nrm = (pa - pb).normalized().cross(acr)
            if nrm.z < 0:
                nrm = -nrm
            nrm.normalize()
            o_pts.append(pm)
            o_nrm.append(nrm)
            o_acr.append(acr)
            o_hw.append(0.105)
        FS.bevel_curb_rail(K, 'E11_trim_rim_cres_%s' % sn, o_pts, o_nrm, o_acr, o_hw, h=0.072, sink=0.040)

        # Inner step-edge armored bevel curb framing the inner crescent terrace (phi = 66..132 deg, u = 0.43)
        phis_i = [side * (66.0 + 66.0 * i / 12) for i in range(13)]
        i_pts, i_nrm, i_acr, i_hw = [], [], [], []
        for ph in phis_i:
            p0 = _cres_upper_pt(ph, 0.39)
            p1 = _cres_upper_pt(ph, 0.48)
            pm = 0.5 * (p0 + p1)
            acr = (p1 - p0).normalized()
            pa = _cres_upper_pt(ph + side * 1.5, 0.43)
            pb = _cres_upper_pt(ph - side * 1.5, 0.43)
            nrm = (pa - pb).normalized().cross(acr)
            if nrm.z < 0:
                nrm = -nrm
            nrm.normalize()
            i_pts.append(pm)
            i_nrm.append(nrm)
            i_acr.append(acr)
            i_hw.append(0.088)
        FS.bevel_curb_rail(K, 'E11_trim_inner_cres_%s' % sn, i_pts, i_nrm, i_acr, i_hw, h=0.064, sink=0.038)

        # Faceted obsidian + satin metallic prow collar cuff inboard of each crescent horn tip (x <= 13.7, preserves model_length)
        def _blade_ring(ph):
            bot_, top_ = [], []
            for u in US:
                x_, y_ = cres(ph, u)
                zb_, zt_ = cz(ph, u)
                bot_.append((x_, y_, zb_))
                top_.append((x_, y_, zt_))
            return bot_ + top_[::-1]
        FS.prow_collar_cuff(K, 'E11_trim_cuff_horn_%s' % sn,
                            _blade_ring(side * 135.0), _blade_ring(side * 139.0), _blade_ring(side * 143.0),
                            lift=0.044, sink=0.032)

    # Crescent root-arch segmented crown ridges flanking the central prow monolith crest (well below T1 base z=2.1)
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        phis_r = [side * (16.0 + 40.0 * i / 8) for i in range(9)]
        r_pts, r_nrm, r_acr, r_hw = [], [], [], []
        for ph in phis_r:
            u_m = 0.5 * (U_R0 + U_R1)
            x_, y_ = cres(ph, u_m)
            _, zt_ = cz(ph, u_m)
            t0_ = t_up(ph)
            tr_ = max(0.04, 0.2 * (1.0 - (abs(ph) / PHI_R) ** 2) ** 0.5)
            p0 = Vector((*cres(ph, U_R0 + 0.04), zt_ + t0_ + tr_))
            p1 = Vector((*cres(ph, U_R1 - 0.04), zt_ + t0_ + tr_))
            r_pts.append(Vector((x_, y_, zt_ + t0_ + tr_)))
            r_nrm.append(Vector((0.0, 0.0, 1.0)))
            r_acr.append((p1 - p0).normalized())
            r_hw.append(0.165)
        FS.surface_crown_ridge(K, 'E11_trim_crown_root_%s' % sn, r_pts, r_nrm, r_acr, r_hw, h=0.130, sink=0.048, segments=2)

    # 2) Signature flagship Eclipse split-diamond monolith dorsal crest seated 100% flush atop E11_crescent_root
    # (x = 4.76..3.80, centered on U_R0..U_R1 root plateau z_top=1.35; peaks at z=2.03 strictly below T1 base z=2.10).
    FS.stern_crest_monolith(
        K, 'E11_trim_crest_prow',
        x_fore=4.76, x_aft=3.80, z_sink=1.02, z_deck=1.35, z_peak=2.03,
        scale_y=1.22, corona_gain=0.72,
    )

    # 3) Twin 3-tier sculpted obsidian + satin metallic band-collar crowns framing E11_band fore/aft edges
    # (framing Q2p/s thrusters at x=-7.5 cleanly in the armored channel between them, clear of F1 at x=-6.4).
    def _band_ring(x_, out):
        s_ = _k.sec_at(HULL, x_)
        hw = s_[1] + 0.20 + out
        zb_ = s_[3] - 0.20 - out
        zt_ = s_[4] + 0.20 + out
        return [(x_, y_, z_) for (y_, z_) in _k._round_sec(hw, hw, zb_, zt_, 0.0, 48, *PEXP)]

    FS.ring_step_collar(K, 'E11_trim_collar_bandf', -7.02, 0.115, _band_ring, proud=0.102, sink=0.065, clasps=8)
    FS.ring_step_collar(K, 'E11_trim_collar_banda', -7.94, 0.088, _band_ring, proud=0.102, sink=0.065, clasps=8)

    # 4) Flagship-scale beveled smoked-glass flank galleries (with angled mullions, hairline violet corona, and breach-cleared
    # recessed violet ports) mounted along E11_belt (z=0.175, cleanly below L0..L3, Q1, V1, and hp_board), plus seam bevel rails.
    breach_check_pts = [
        Vector((8.5, 3.6, -0.3)), Vector((8.0, -3.9, -0.35)), Vector((11.0, 2.6, -1.0)),
        Vector((-0.9, -1.4, 2.0)), Vector((-3.8, 1.3, 1.98)), Vector((0.9, -2.4, 0.5)),
        Vector((-9.3, 1.78, 0.9)), Vector((-10.2, -1.42, -0.9)),
    ]
    PORT_CLEAR = 0.078 * LENGTH  # 2.184m minimum breach-anchor clearance for lens ports

    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        for tag, x_start, x_end, n_st in (('fore', 2.05, -1.35, 6), ('aft', -2.55, -5.95, 6)):
            g_xs = [x_start + (x_end - x_start) * i / n_st for i in range(n_st + 1)]
            g_pts = [(x_, surf(x_, side, 0.175) + side * 0.145, 0.175) for x_ in g_xs]
            g_nrm = [(0.0, float(side), 0.0)] * len(g_xs)
            g_up = [(0.0, 0.0, 1.0)] * len(g_xs)
            FS.glass_band(K, 'E11_fs_%s_%s' % (tag, sn), g_pts, g_nrm, g_up, scale=1.44)
            FS.edge_light(K, 'E11_fs_%s_%s_edge' % (tag, sn), g_pts, g_nrm, g_up, scale=1.44, corona_gain=0.70)
            p_pts, p_nrm, p_tan, p_up = [], [], [], []
            for i in range(n_st):
                xm = 0.5 * (g_xs[i] + g_xs[i + 1])
                pm = Vector((xm, surf(xm, side, 0.175) + side * 0.145, 0.175))
                if min((pm - bp).length for bp in breach_check_pts) >= PORT_CLEAR:
                    p_pts.append(tuple(pm))
                    p_nrm.append((0.0, float(side), 0.0))
                    p_tan.append((-1.0, 0.0, 0.0))
                    p_up.append((0.0, 0.0, 1.0))
            if p_pts:
                FS.ports(K, 'E11_fs_%s_%s_port' % (tag, sn), p_pts, p_nrm, p_tan, p_up, scale=1.44)
        # Dorsal tier flank bevel rails (framing E11_tier1 shoulders cleanly clear of T1/T2/CW1/HB1)
        t_xs = [-0.95, -2.10, -3.25, -4.40, -4.90]
        t_pts = []
        for x_ in t_xs:
            hw_t = 1.45 + (1.25 - 1.45) * (-0.2 - x_) / 5.3
            t_pts.append((x_, side * (hw_t * 0.88), tier_z(x_, hw_t * 0.88)))
        FS.seam_bevel_rail(K, 'E11_trim_bevel_tier_%s' % sn, t_pts,
                           [(0.0, side * 0.65, 0.76)] * len(t_xs),
                           [(0.0, -side * 0.76, 0.65)] * len(t_xs),
                           w=0.064, t=0.044, sink=0.048, taper=0.12)
        # Lower skirt framing bevel rail (upper & lower skirt borders along mid hull)
        sk_xs = [2.20, 0.50, -1.50, -3.80, -6.10]
        sk_pts = [(x_, surf(x_, side, -0.52) + side * 0.065, -0.52) for x_ in sk_xs]
        sk_nrm = [K.surf_n(x_, side, -0.52) for x_ in sk_xs]
        FS.seam_bevel_rail(K, 'E11_trim_bevel_skirt_%s' % sn, sk_pts, sk_nrm,
                           [(0.0, 0.0, 1.0)] * len(sk_xs), w=0.062, t=0.042, sink=0.045, taper=0.12)

    # Machined satin metallic lip collars round the top of the E11_barb1 and E11_barb2 teardrop barbettes, just under the
    # turret feet (issue 3830: the barbettes' round lips; the drums they used to wrap are gone)
    for b_tag, bx, b_rad, bz in (('barb1', 2.40, 0.69, 2.02), ('barb2', -2.20, 0.71, 2.77)):
        def _barb_ring(z_, out, _bx=bx, _br=b_rad):
            rr = _br + out
            return [(_bx + rr * math.cos(2.0 * math.pi * k / 24), rr * math.sin(2.0 * math.pi * k / 24), z_) for k in range(24)]
        r_in0 = [Vector(p) for p in _barb_ring(bz - 0.075, -0.055)]
        r_in1 = [Vector(p) for p in _barb_ring(bz + 0.075, -0.055)]
        r_o0 = [Vector(p) for p in _barb_ring(bz - 0.075, 0.025)]
        r_om = [Vector(p) for p in _barb_ring(bz, 0.058)]
        r_o1 = [Vector(p) for p in _barb_ring(bz + 0.075, 0.025)]
        FS._make_trim_obj(K, 'E11_trim_collar_' + b_tag,
                          *FS._torus_closed([[r_in0[k], r_o0[k], r_om[k], r_o1[k], r_in1[k]] for k in range(24)]), 'etrim')

    # ---------- INSIDE: decks, frames, archive vaults, dark decks, the core (factions.md: inside, archive vaults, dark decks, the core's light) ----------
    def deck(name, z, x0, x1, inset=0.3):
        secs = []
        for x in (x0, (2 * x0 + x1) / 3, (x0 + 2 * x1) / 3, x1):
            hw = abs(surf(x, 1, z)) - inset
            secs.append((x, max(hw, 0.3), max(hw, 0.3), z - 0.04, z + 0.04, 0, 0))
        K.loft('in_deck_' + name, secs, 'darkdeck', inside=True)
        K.inside.append(dict(kind='deck', name=name, z=z, x=(x1, x0)))
    deck('lower', -0.95, 4.6, -11.0); deck('main', 0.3, 4.7, -11.0); deck('upper', 1.2, 3.0, -10.7)
    for i, x in enumerate((4.3, 2.2, -0.4, -3.0, -5.5, -7.5, -9.8, -11.0)):
        s = _k.sec_at(HULL, x)
        K.loft('in_bh_F%d' % i, [(x + 0.05, s[1] - 0.3, s[2] - 0.3, s[3] + 0.3, s[4] - 0.3, 0, 0), (x - 0.05, s[1] - 0.3, s[2] - 0.3, s[3] + 0.3, s[4] - 0.3, 0, 0)],
               'frame', inside=True, rounded=True, pexp=PEXP)
        K.inside.append(dict(kind='bulkhead', name='F%d' % i, x=x))
    K.room('capacitor_bank', 'magazine', 2.3, 4.5, -0.9, 0.9, -0.9, 0.2, note='corona arc capacitors behind the projector\'s breech')
    K.room('fore_magazine', 'magazine', 1.8, 3.4, -0.7, 0.7, 0.4, 1.15, note='under the fore battery')
    K.room('archive_vault_fore', 'archive', -0.3, 2.1, -1.5, 1.5, -0.9, 0.25, note='archive vaults: the Starwrights\' stored selves')
    K.room('aft_magazine', 'magazine', -2.2, -0.4, -0.7, 0.7, 0.4, 1.15, note='under the aft battery')
    K.room('dark_decks', 'darkdeck', -2.9, -0.5, -1.4, 1.4, 0.4, 1.15, note='dark decks: machine crew stations, unlit')
    K.room('core', 'ecore', -5.3, -3.1, -1.1, 1.1, -0.9, 1.15, note='the core of trapped light (hp_core); its port opens on the deck')
    K.room('archive_vault_aft', 'archive', -7.3, -5.6, -1.2, 1.2, -0.9, 0.25, note='archive vaults')
    K.room('shade_machinery', 'machinery', -7.3, -5.6, -1.0, 1.0, 0.4, 1.15, note='shade generators and the band collar\'s drives')
    K.room('flak_magazine', 'magazine', -1.8, -0.2, -0.7, 0.7, -1.5, -1.0, note='the shredder magazine, hoisting aft to F1')
    K.room('engine_room', 'engroom', -10.6, -9.9, -0.7, 0.7, -0.9, 1.15, note='engine room and the three drives\' feeds')
    K.armour('crescent (shade layers)', 0.6, 'three layers, thickest at the inner wall; the rims knife-thin')
    K.armour('dorsal tiers and barbettes', 0.4, '')
    K.armour('flank belt', 0.3, 'over the vaults and magazines')
    K.armour('belly and skirt', 0.25, '')
    K.armour('stern feathers', 0.15, 'thinnest; they peel first')
    # issue 618 (R226): B-1 kinks aft round the projector's breech collars (A1 runs from 4.5), so the projector rides whole with the bow
    seam_reach = 2 * max(max(s[1], s[2]) for s in HULL)
    K.break_line('B-1', 5.2, 'the crescent root seam: the shade and the projector tear away from the neck, opening the capacitor bank',
                 path=[(5.5, seam_reach), (5.5, 1.6), (4.3, 1.05), (4.1, 0.3), (4.35, -0.4), (4.15, -1.05), (5.4, -1.6), (5.4, -seam_reach)])
    K.break_line('B-2', -7.5, 'at the band collar: the stern (feathers and drives) tears away, opening the engine room and the aft vault',
                 path=[(-8.02, 2.5), (-8.02, 1.9), (-7.4, 1.1), (-7.95, 0.2), (-7.2, -0.7), (-8.02, -1.8), (-8.02, -2.5)])   # issue 618 (R226): aft of the collar thrusters Q2
    K.break_line('B-3', 0.0, 'the dorsal tiers peel off band by band along their base, taking the batteries, laying the dark decks bare',
                 path=[(1.3, 1.72), (-0.8, 1.62), (-2.6, 1.76), (-4.2, 1.62), (-5.4, 1.7)], kind='long')   # issue 618: through the tiers, clear of the upper deck (1.2) and its torn edge
    # issue 618: the game's longitudinal seam is one level plane over its compartment (RECIPE.md, format version 1); B-4 lies at 0.9,
    # over the projector's collars (top 0.74, R226) and through the crescent's root, where the upper and root layers sit on the blade
    K.break_line('B-4', 9.0, 'the crescent\'s upper layers peel from the lower blade at the root, band by band, over the projector',
                 path=[(5.8, 0.9), (7.5, 0.92), (9.5, 0.9), (11.0, 0.88), (12.5, 0.9)], kind='long')
    K.inside.append(dict(kind='note', name='insides', note='Full interiors throughout the hull (R215), hidden until a piece breaks. Eclipse breaks in layers (factions.md): shade plates peel band by band, then the body behind is bare; deaths blow it apart unevenly, a ragged bite where the core goes (R186).'))
    K.point('core', 'hp_core', (-4.2, 0, 0.1))
    # eight breach anchors on the shade bands (Tomb-ark base 8, Eclipse +0): prow 3, mid 3, engine 2, alternating sides
    for i, (x, y, z, sec, side) in enumerate([(8.5, 3.6, -0.3, 'prow', 'port'), (8.0, -3.9, -0.35, 'prow', 'stbd'), (11.0, 2.6, -1.0, 'prow', 'port'),
                                              (-0.9, -1.4, 2.0, 'mid', 'stbd'), (-3.8, 1.3, 1.98, 'mid', 'port'), (0.9, -2.4, 0.5, 'mid', 'stbd'),
                                              (-9.3, 1.78, 0.9, 'eng', 'port'), (-10.2, -1.42, -0.9, 'eng', 'stbd')]):
        K.point('breach', 'hp_breach_%d' % i, (x, y, z), side=side, section=sec, note='on a shade band')
    K.rcs_from_thrusters()
    # issue 618: the boarding origins the game contract needs (HARDPOINTS.md: one a side, mid hull): the flanks over the belt,
    # between the strip lights, where the reclaim swarms leave the dark decks
    K.point('board', 'hp_board_0', (-2.4, surf(-2.4, 1, 0.95), 0.95), side='port'); K.point('board', 'hp_board_1', (-2.4, surf(-2.4, -1, 0.95), 0.95), side='stbd')

    # ---------- changed from the picture (designer's decisions, R207) ----------
    K.change('Three big engines stacked one over another, each about a third of the stern\'s height, standing 2.6 behind the hull, which ends 0.9 sooner and narrows in plan round them (issue 618, the Board\'s massing round)', 'the side view and the beauty show three big bells stacked filling the stern; the sheet\'s diamond of four read small and hid behind the feathers, whose last row now ends at the hull\'s end')
    K.change('Engines are eclipse rings, not flame', 'factions.md: "no flaming bells. An eclipse ring of pale light": each bell has a black shade disc with a thin pale green-white ring inside its lip')
    K.change('Batteries by data.js slot', 'd_boss carries gauss T twice, doom F and flak T: the two big mounts are the null cannons (the aft one superfires on a barbette), the projector is the corona arc, the small aft mount is the null shredder')
    K.change('Belly shredder F2 cut; the deck shredder F1 is the whole flak slot', 'R241 (Ryan, Nov 13 2026: "all ships should have weapons that match their actual weapons in game"; issue 676 weapon-match check): flak fires 3 shots a volley and each shredder has five needle muzzles, so two shredders took turns and each fell silent on some volleys; one shredder fires on every volley. The board is flat, so the belly added no cover the game uses')
    K.change('B-1 runs on past both flanks to twice the body half-beam', 'issue 676 PC destruction proof: without F2 the hull bounds change; a path ending near the flank let the main deck, forward frame and liner tear at different places from their plating (23 triangles outside their piece). Extending the existing end stations keeps the plan kink while aligning the tear through the hull depth')
    K.change('Weapons built from the lore, not the picture\'s generic turrets (R221)', 'Ryan: "their turrets look the same as hullbreakers"; the picture draws box turrets with round twin barrels. The null cannons are rail guns (slim round rail pairs with banded collars) firing through the slot of a thin arched crescent shade, the shredders fans of needle rails, all in the hull\'s curved, layered, banded language (pass 2: "super blocky"), the projector an arc emitter with a crown of electrode horns round the crest\'s black disc (tools/blender/kits/eclipse/README.md)')
    K.change('The green hexagon on the deck is the core port, not a gun', 'the faction\'s green is the trapped core seen through gaps; the flak slot is the small twin')
    K.change('The crescent is one thick tiered band: the broad outer band flush with a thick outer wall, the inner layer stepped down close inside it, the root layer on the band (issue 618, the Board\'s massing round)', 'judged against the whole concept: the sheet\'s thin blade with a raised inner ribbon read as two thin blades with a wide gap between them; the concept is one broad plated band with a stepped inner layer close against it')
    K.change('The crescent is three stacked layers with a corona line on each rim', 'factions.md: broad layered plates, the green a thin line on every shade rim; the concept shows two stepped bands and a lip; the layers are also how it breaks (band by band)')
    K.change('Low round drums under both batteries, slimmed to the turret feet (R221 pass 2)', 'so the fore twin clears the tier when it trains aft and fires aft over the aft twin\'s muzzles, and the aft twin fires over the fore one (the fit check found both)')
    K.change('Attitude thrusters, deck and belly hatches, corona strip lights, heat panels added', 'a ship in space needs thrusters; the picture shows no underside')
    K.change('B-1 kinks aft round the projector\'s breech collars (to 4.1 on the axis); B-2 runs aft of the collar thrusters at the flanks (issue 618)', 'R226: a machine never crosses a seam; the projector and the thrusters ride whole with one piece')
    K.change('B-3 (the dorsal tiers\' peel) raised to about 1.7, through the tiers (issue 618)', 'at 1.45 the game\'s torn peel plane reached the upper deck\'s edge (1.2) and left 15 deck triangles past the torn plating (death_seam_check); at 1.7 it still takes the tiers and the batteries')
    K.change('B-4 (the crescent layers\' peel) is a level plane at 0.9 over the bow compartment (issue 618)', 'the game\'s longitudinal seam is one level plane (RECIPE.md, format version 1); at 0.9 it clears the projector\'s collars and peels the root and upper layers off the blade')
    K.change('Two boarding origins on the flanks over the belt, between the strip lights (issue 618)', 'the game contract needs one a side on the mid hull (HARDPOINTS.md)')
    K.change('The projector\'s hard point is its lens, at the crest\'s centre (issue 618)', 'the horns\' meeting point ahead of it is open space, which the export check refuses as off the mesh; the arc leaves from the lens')
    K.change('Plate courses on the projector\'s collars, column and head, and stiffener rings on the engine bells (issue 618)', 'R224 measured on the build: the projector was 0.44 of the hull\'s triangles and 0.33 of its edges per square unit, the engines 0.68 of its edges; the kit now lays plates at the hull\'s plate size, so a big part keeps the density')
    K.open_item('The belly under the skirt is designed here; the picture does not show the underside')

    K.change('The crescent band is 1.65 wide at its sides', 'the plan of record (the 8c sheet\'s top view) gives 1.3, the beauty reads broader; the band sits between the two so the beauty\'s fat brim reads without losing the plan')
    # ---------- the fit report's fix column: every finding on the first full layout (/tmp before/deathless_E11_fit.json, kept in fit_report.md) ----------
    K.fix('Stern feathers crossing each other and pierced by the hull plating (issue 2460 round 2, Ryan\'s Nov 30 playtest: the back panelling read as merged)',
          'blades narrowed to 86 percent of their row\'s spacing so neighbours never meet; each aft row rides on the row ahead; no hull plate laid under a blade (64 blade crossings and 110 plate piercings before, 17 resting contacts after)')
    K.fix('Thrusters Q1 and Q2 sat at 45 degrees to every hull line (the playtest\'s "diagonal pieces stuck on")', 'kit.py thruster: the quad\'s long axis now runs along the ship on every hull (was an arbitrary roll)')
    K.fix('F1 (aft flak twin) intersecting HB1 (the deck housing), and sweeping through it from bearing -30 to 30', 'the housing made shorter (0.5) and moved forward to 4.6 aft of amidships; the twin moved aft to 6.4, so its barrels clear the housing at every bearing')
    K.fix('T1 (fore twin) firing aft blocked by T2\'s plinth at bearings 175 and -175', 'T2 moved aft (to 57 percent) and T1 raised on a low round drum, so T1\'s highest line passes over T2\'s muzzles; both twins carry 2.0 barrels')

    # D22-HYBRID: every record above stays (guns, pivots, engines, seams, rooms, hard points). The approved meshes replace the
    # construction meshes last. numpy loads only inside that step, so plain Python can still read this sheet's records.
    import importlib.util
    from pathlib import Path
    root = Path(__file__).resolve().parent
    for dependency in HYBRID_FILES:
        if not (root / dependency).is_file():
            raise FileNotFoundError(root / dependency)
    spec = importlib.util.spec_from_file_location('d22_install', root / HYBRID_FILES[0])
    hybrid = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(hybrid)
    hybrid.install(K, kk)
