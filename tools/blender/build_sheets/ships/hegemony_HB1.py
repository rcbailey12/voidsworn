# hegemony_HB1: the Meridian Navy bomber wing craft, the twin-rail carrier (data.js bomber: cls 'Squadron', bombs T; hp 28, sp 5).
# Issue 3910. Concept of record: HB2-B "Twin-Rail Carrier" (Neon, issue 3907, Nano Banana 3; relay-2 pc-out-3907-concepts @ 141c230f),
# copied to docs/ship_pipeline/build_sheets/hegemony_HB1/concept_HB2-B.png with its true-scale compare sheet beside it.
# Why a new shape: Ryan, Dec 13 2026 20:55 UTC, on the craft4 review bakes: "aren't the lighter and the bomber the same for
# meridian" (the first HB1 was the HF1D fighter's wedge half as deep again, issue 1373); 20:58 he asked for three bomber options and
# at 21:14 picked HB2-B. HF1D stays exactly as it is; this file no longer imports it (its own design, the same kit and family finish).
# Designer of record: the Opus builder, the Board the final designer (R205, R233, R236): HB2-B is a base, not a trace.
# Ryan's words that bind (R254, R259): no canopy, no swept aero wings, no tail fins, nothing hung under a hull; drives are nozzle
# clusters inside armoured blocks; each faction its own fighter and bomber (R253); everything is one model, no detail faked in paint.
# Size: docs/playbooks/scale.md, Squadron rows: CLS_LEN['Squadron'] 1.6 long (the same frame as the fighter; the game fits every wing
# craft to one unit length by its x extent, godot/render/squadron_wing.gd _make_craft), so the bomber reads apart by its outline and
# width, not its length. Board call (issue 3910): about 25 percent narrower than the concept (0.65 of the length wide, not 0.86), so it
# stays a wing craft; the channel between the rails keeps the concept's share of the length so the split reads at battle camera.
# +X bow, +Y port, +Z up. The rail bows at x = +0.8, the drive pods' lips at x = -0.8. Every station and size below is a share of
# LENGTH (the U() helper).
import math

CODE = 'hegemony_HB1'
NAME = 'Twin-rail carrier bomber (Hegemony Navy bomber wing craft)'
FACTION = 'Hegemony Navy (hegemony)'
CLASS = 'Squadron'
LENGTH = 1.6   # a plain number: stage 6 reads it without running the sheet (ship.py sheet_length)
GAME = "data.js bomber (cls 'Squadron', the Hegemony wing: hegemony sq 'bomber'); length from godot/render/hull_table.gd CLS_LEN['Squadron'] = 1.6 (the game fits every wing craft to one unit length, godot/render/squadron_wing.gd; docs/playbooks/scale.md)"
BEAUTY = 'docs/ship_pipeline/build_sheets/hegemony_HB1/concept_HB2-B.png'
KIT = 'hegemony'
CONCEPT_SHEET = BEAUTY
# the concept is one three-quarter picture (its true top-down is the compare sheet's row): the nine-cell sheet shows the craft in
# place of the top and side views
CONCEPT_VIEWS = dict(top=dict(box=(170, 50, 1120, 640)), side=dict(box=(170, 50, 1120, 640)))
CROPS = [('bow (the rail bows, their slots, the two muzzles)', (180, 300, 760, 610)), ('midships (the clamped cassette between the rails)', (400, 160, 960, 480)),
         ('stern (the cross brace, its centre block, the rail nozzles)', (560, 50, 1110, 330))]
SHEET = dict(version=2, round='HB2-B rebuild (issue 3910): its own shape, the twin-rail carrier', date='2026-12-13', blend='opus3910', px_per_unit=760,
             view_pad=0.12, label_scale=1.5, bar_units=0.5,
             blend_where='built in the issue 3910 cloud thread (Blender 4.5 bpy wheel, Cycles CPU); `build.py hegemony_HB1 <out> render` rebuilds it from this file',
             before='HB1 v1 (issue 1373)', before_note='The first bomber was the HF1D fighter\'s wedge half as deep again; Ryan could not tell it from the fighter (Dec 13). '
             'v2 is the HB2-B twin-rail carrier he picked.')


def U(v):
    """a share of the craft's length in world units"""
    return v * LENGTH


# ---------------------------------------------------------------------------------------------------- the rails
# Two armoured rails, split, a channel between them. Each rail's section (port rail, shares of LENGTH): a flat inner wall to the
# channel at y = G with small chamfers, a flat deck, a deck chamfer, the outer flank in three layers (the HF1D family's stepped
# edging, flush and shallow, never a ledge or a wing): the upper plate, a recessed dark machinery band (the concept's dark strip
# along each rail's flank), the lower plate standing furthest out; a belly chamfer and a flat belly. In plan each rail is a blunt
# prong: a deep bevelled bow face, the outer edge running out to the stern third, the stern corners cut. The starboard rail mirrors it.
G = 0.105          # the channel's half-width: each rail's inner wall
# (n, w: the rail's width from its inner wall to the lowest flank layer, zt: deck, zb: belly)
RAIL = [
    (0.500, 0.058, 0.025, -0.022),
    (0.488, 0.070, 0.031, -0.027),
    (0.440, 0.086, 0.035, -0.030),
    (0.350, 0.112, 0.039, -0.033),
    (0.250, 0.140, 0.042, -0.036),
    (0.100, 0.176, 0.045, -0.039),
    (-0.050, 0.206, 0.047, -0.040),
    (-0.120, 0.218, 0.048, -0.041),
    (-0.390, 0.218, 0.048, -0.041),
    (-0.420, 0.208, 0.048, -0.041),
    (-0.455, 0.188, 0.047, -0.040),
]
# the hull table layout.py reads (x, half-beam port, half-beam starboard, belly, deck, 0, 0): both rails as one envelope
HULL = [(r[0] * LENGTH, (G + r[1]) * LENGTH, (G + r[1]) * LENGTH, r[3] * LENGTH, r[2] * LENGTH, 0.0, 0.0) for r in RAIL]
X_END = -0.455     # the rails' stern faces (the drive pods stand proud of them to -0.5)
STEP = 0.0095      # one edging step
CIN = 0.004        # the inner wall's chamfers
SHELL = U(0.0035)
# the rail ridges: (centre y from the inner wall, half-width, height over the deck, toe, full height from, aft end)
RIDGE = (0.058, 0.028, 0.010, 0.300, 0.270, -0.165)
# the cross brace: (half-width, bottom z, height, toe, full height from, aft face)
BRACE = (0.295, 0.039, 0.027, -0.150, -0.175, -0.335)
# the pilot module on the brace: (half-width, height over the brace, toe, full height from, aft face)
PILOT = (0.062, 0.016, -0.160, -0.190, -0.325)
# the bomb cassette: tube pitch, centre height, muzzle station, breech station
CELL, TZ, MUZ, BREECH = 0.078, 0.002, 0.220, -0.440
RO = CELL * 0.45   # a tube's outer half-size (_bomb_cassette below)
ENV = CELL / 2 + RO   # the cassette's half-width
CLAMPS = (0.150, 0.030, -0.250, -0.410)
PV = 0.03          # the module grid's pitch along the craft: rings at an even pitch so seams line up (R243)


def rail_at(n):
    s = RAIL
    if n >= s[0][0]:
        return list(s[0])
    if n <= s[-1][0]:
        return list(s[-1])
    for a, b in zip(s, s[1:]):
        if a[0] >= n >= b[0]:
            t = (a[0] - n) / (a[0] - b[0])
            return [a[i] + (b[i] - a[i]) * t for i in range(4)]


def deck(n):
    """the rails' deck height at station n, world units"""
    return U(rail_at(n)[2])


def rail_half(n, inset=0.0):
    """the port rail's section at n (shares of LENGTH): twelve (y, z) points round the section, inset inward by about inset.
    Edges: 0 inner top chamfer, 1 deck, 2 deck chamfer, 3 upper flank, 4 step in, 5 the recessed machinery band, 6 the ledge
    (faces up), 7 lower flank, 8 belly chamfer, 9 belly, 10 inner bottom chamfer, 11 the inner wall."""
    _, w, zt, zb = rail_at(n)
    gi = G + inset; hw = G + w - inset; zt -= inset; zb += inset
    s = min(STEP, w * 0.08)
    z1 = zt - (zt - zb) * 0.34; z2 = zt - (zt - zb) * 0.66
    c = min(0.006, w * 0.06, (zt - z1) * 0.45); cb = min(0.008, w * 0.07, (z2 - zb) * 0.45)
    ci = min(CIN, (zt - zb) * 0.15)
    return [(gi, zt - ci), (gi + ci, zt), (hw - s - c, zt), (hw - s, zt - c), (hw - s, z1), (hw - 2 * s, z1), (hw - 2 * s, z2), (hw, z2),
            (hw, zb + cb), (hw - cb, zb), (gi + ci, zb), (gi, zb + ci)]


def rail_ring(n, side, inset=0.0):
    return [(U(n), U(side * y), U(z)) for (y, z) in rail_half(n, inset)]


def rail_y(n, z, inset=0.0):
    """the port rail's outer half-beam at height z (shares)"""
    h = rail_half(n, inset)
    best = h[0][0]
    for (y0, z0), (y1, z1) in zip(h[1:10], h[2:10]):
        if min(z0, z1) - 1e-9 <= z <= max(z0, z1) + 1e-9:
            best = max(best, y0, y1) if abs(z1 - z0) < 1e-9 else max(best, y0 + (y1 - y0) * (z - z0) / (z1 - z0))
    return best


def _bomb_cassette(H, rows, cols, cell, depth):
    """The clamped bomb cassette of the twin-rail Navy bomber (issue 3910, HB2-B, Ryan's pick Dec 13 2026).
    A long dark modular cassette of chamfered octagonal tubes laid side by side, a gunmetal spine between them, a proud machined
    muzzle crown and a steel-blue collar on each tube, an implant-blue ring deep in each bore, the next bomb seated in it, a breech
    block across the back. Local +X the firing direction, +Z up, origin at the centre of the muzzle plane; cell the tube pitch,
    depth how far the tubes run back. The sleeves are mount pieces: the sheet clamps the cassette between its hull rails, so the
    whole run sits in its clamps (a sheet that places it passes its own small keep-out). Kept in this sheet, not the shared
    Meridian kit (R584: a kit edit marks every saved Meridian bake stale); built from the kit's own helpers (H, the kit module)."""
    from mathutils import Matrix
    p = H.Part('launcher')
    p.type = 'bomb_tube'
    ro, ri = cell * 0.45, cell * 0.30          # tube outer and bore half-sizes (octagon half-width)
    cho, chi = ro * 0.42, ri * 0.40
    rm = ri * 1.12                             # the round muzzle mouth on the exit plane: the bomb exit's radius
    ctr = [((i - (cols - 1) / 2) * cell, (j - (rows - 1) / 2) * cell) for j in range(rows) for i in range(cols)]
    hw, hh = cols * cell / 2 - cell / 2 + ro, rows * cell / 2 - cell / 2 + ro   # the cassette's outer envelope
    for k_, (cy, cz) in enumerate(ctr):
        p.add('housing%d' % k_, 'mount', 'hgunmetal', H._octa_ring([
            (-depth, (ro, ro, cho), (ri * 1.06, ri * 1.06, chi)),
            (-cell * 0.05, (ro, ro, cho), (ri * 1.06, ri * 1.06, chi))], yo=cy, zo=cz))
        p.add('bore%d' % k_, 'mount', 'hgrey2', H._octa_ring([
            (-depth * 0.96, (ri * 1.06, ri * 1.06, chi), (ri, ri, chi)),
            (-cell * 0.04, (ri * 1.06, ri * 1.06, chi), (ri, ri, chi))], yo=cy, zo=cz))
        p.add('frame%d' % k_, 'mount', 'hgunmetal', H._octa_ring([
            (-cell * 0.08, (ro * 1.07, ro * 1.07, cho * 1.07), (ri * 1.04, ri * 1.04, chi)),
            (cell * 0.07, (ro * 1.05, ro * 1.05, cho * 1.05), (ri * 1.04, ri * 1.04, chi)),
            (cell * 0.12, (ro * 0.94, ro * 0.94, cho * 0.94), (ri * 1.10, ri * 1.10, chi * 1.1))], yo=cy, zo=cz))
        p.add('collar%d' % k_, 'mount', 'htrim', H._octa_ring([
            (-cell * 0.42, (ro * 1.05, ro * 1.05, cho * 1.05), (ro * 0.97, ro * 0.97, cho * 0.97)),
            (-cell * 0.22, (ro * 1.05, ro * 1.05, cho * 1.05), (ro * 0.97, ro * 0.97, cho * 0.97))], yo=cy, zo=cz))
        # the arming ring just inside the mouth, so the muzzle reads lit from the battle camera
        p.add('ring%d' % k_, 'mount', 'hblue', H._octa_ring([
            (-cell * 0.34, (ri * 0.995, ri * 0.995, chi), (ri * 0.84, ri * 0.84, chi * 0.84)),
            (-cell * 0.16, (ri * 0.995, ri * 0.995, chi), (ri * 0.84, ri * 0.84, chi * 0.84))], yo=cy, zo=cz))
        # the muzzle crown: a round machined titanium ring seated in the octagonal frame, its mouth (radius rm) on the exit plane
        # and a choke behind it, so the bomb leaves through a true open tube (check_export open_bell: rim, throat, clear exit)
        p.add('framecrown%d' % k_, 'mount', 'hbevel', H.moved(H.revolve([
            (0.0, ri * 0.96), (0.0, ri * 1.28), (cell * 0.105, ri * 1.28), (cell * 0.12, ri * 1.22), (cell * 0.12, rm)],
            24, closed=True), Matrix.Translation((0, cy, cz))))
        p.add('back%d' % k_, 'mount', 'dark', H.block(-depth * 0.97, -depth * 0.94, ri * 0.99, ri * 0.99, chi, yo=cy, zo=cz))
        # the next bomb, seated: an octagonal body, a steel-blue arming band and a blunt machined nose with a lens tip
        wn = -cell * 2.2
        p.add('warhead%d' % k_, 'mount', 'hmetal', H.prism([
            (-depth * 0.92, H.octa(ri * 0.82, ri * 0.82, chi * 0.8, cy, cz)),
            (wn - cell * 0.9, H.octa(ri * 0.82, ri * 0.82, chi * 0.8, cy, cz)),
            (wn - cell * 0.35, H.octa(ri * 0.62, ri * 0.62, chi * 0.6, cy, cz)),
            (wn, H.octa(ri * 0.25, ri * 0.25, chi * 0.25, cy, cz))]))
        p.add('warheadband%d' % k_, 'mount', 'htrim', H.block(wn - cell * 1.25, wn - cell * 1.05, ri * 0.86, ri * 0.86, chi * 0.85, yo=cy, zo=cz))
        p.add('warheadlens%d' % k_, 'mount', 'hlens', H.block(wn - cell * 0.02, wn + cell * 0.02, ri * 0.2, ri * 0.2, chi * 0.2, yo=cy, zo=cz))
    if cols > 1:
        # the spine: a gunmetal web between the tubes, top and bottom, so the pair reads as one machined module
        p.add('housingspine', 'mount', 'hgunmetal', H.block(-depth, -cell * 0.6, cell / 2 * (cols - 1), ro * 0.72, ro * 0.12))
    p.add('housingback', 'mount', 'hgunmetal', H.block(-depth * 1.03, -depth * 0.99, hw * 1.02, hh * 1.02, ro * 0.3))
    p.fit = dict(exits=[dict(pos=H.P((cell * 0.12, cy, cz)), axis=H.D((1, 0, 0)), radius=rm) for (cy, cz) in ctr],
                 radius=max(hw, hh) * 1.1, depth=depth)
    return p


def build(K):
    import bpy
    import kit as _k
    from mathutils import Vector
    HP = _k.HP
    for k_, v_ in getattr(HP, 'MATS', {}).items():   # the Hegemony colour zones live in the faction kit (tools/blender/kits/hegemony)
        _k.MATS.setdefault(k_, v_)
    # the envelope the kit's room and deck helpers read: both rails as one section (the outer half-beam, the deck and the belly)
    K.hull_sections = [(U(r[0]), U(G + r[1]), U(G + r[1]), U(r[3]), U(r[2]), 0.0, 0.0) for r in RAIL]
    K.hull_rounded = False
    ns = sorted({0.5, 0.488, 0.47, 0.44} | {round(0.42 - i * PV, 4) for i in range(30) if 0.42 - i * PV > X_END + 0.004} | {X_END, -0.44, -0.42},
                reverse=True)
    plate_jobs = []
    rails = {}
    for side, sg in ((1, 'p'), (-1, 's')):
        rings = [rail_ring(n, side) for n in ns]
        ob = K.loft_rings('%s_hull_%s' % (CODE, sg), rings, 'hgrey')
        md = ob.modifiers.new('shell', 'SOLIDIFY'); md.thickness = SHELL; md.offset = -1; md.use_rim = True
        K.mass('Hull: the %s rail' % ('port' if side > 0 else 'starboard'), ob, 'pale grey module plate',
               note='one armoured rail: a flat inner wall to the channel, a flat deck, the outer flank in three stepped layers, a flat belly; '
                    'a blunt bevelled bow face, widest in the stern third, the stern corners cut')
        rails[sg] = ob
        grid = [r for n, r in zip(ns, rings) if n <= 0.44]
        plate_jobs.append(('rail%s' % sg, grid, dict(faces=[1, 3, 7, 11], inv='rail_panels')))
        plate_jobs.append(('band%s' % sg, grid, dict(faces=[5], inv='rail_panels', mats=('hgrey2', 'hgunmetal'))))
        plate_jobs.append(('belly%s' % sg, grid, dict(faces=[9], inv='belly_panels')))
    for sg in ('p', 's'):
        K.mark('rails', 'hull', ['facet', 'step', 'chamfer'], fid='rail_' + sg)
        K.mark('edging', 'rail', ['facet', 'step', 'strip'], fid='edging_' + sg)

    # ---------------- the rail ridges: a low flat-topped ridge along each rail's deck, into the brace ----------------
    ry, rw, rh, f0, f1, a0 = RIDGE
    xs = [f0, f1] + [round(f1 - PV * i, 4) for i in range(1, 30) if f1 - PV * i > a0] + [a0]

    def ridge_ring(n, k, side):
        zd = rail_at(n)[2]; h = rh * k; c = min(0.005, h * 0.4) if h > 0.002 else 0.0
        yc = G + ry
        pts = [(yc - rw, zd - 0.004), (yc - rw, zd + h - c), (yc - rw + c, zd + h), (yc + rw - c, zd + h), (yc + rw, zd + h - c), (yc + rw, zd - 0.004)]
        return [(U(n), U(side * y), U(z)) for (y, z) in pts]
    for side, sg in ((1, 'p'), (-1, 's')):
        rr = [ridge_ring(n, 0.05 if n == f0 else 1.0, side) for n in xs]
        ob = K.loft_rings('%s_ridge_%s' % (CODE, sg), rr, 'hgrey')
        K.mass('The %s rail ridge' % ('port' if side > 0 else 'starboard'), ob, 'pale grey module plate',
               note='the low flat-topped ridge along the rail\'s deck, a sloped front face, running aft into the cross brace')
        plate_jobs.append(('ridge%s' % sg, rr[1:], dict(faces=[0, 2, 4], inv='rail_panels', closed=False)))
        K.mark('rail_ridges', 'spine', ['facet', 'step', 'strip'], fid='ridge_' + sg)

    # ---------------- the cross brace: the armoured bridge over both rails and the channel ----------------
    bw, bz0, bh, b0, b1, b2 = BRACE

    def brace_ring(n, k):
        h = bh * k; c = min(0.006, h * 0.4) if h > 0.002 else 0.0
        pts = [(-bw, bz0), (-bw, bz0 + h - c), (-bw + c, bz0 + h), (bw - c, bz0 + h), (bw, bz0 + h - c), (bw, bz0)]
        return [(U(n), U(y), U(z)) for (y, z) in pts]
    bx = [b0, b1] + [round(b1 - PV * i, 4) for i in range(1, 10) if b1 - PV * i > b2 + 0.005] + [b2]
    br = [brace_ring(n, 0.08 if n == b0 else 1.0) for n in bx]
    ob = K.loft_rings(CODE + '_brace', br, 'hgrey')
    K.mass('The cross brace', ob, 'pale grey module plate',
           note='the flat armoured bridge across both rails and the channel near the stern: a sloped front face, chamfered top edges; it ties the rails together over the cassette')
    K.mark('cross_brace', 'tier', ['face', 'roof', 'opening'])
    plate_jobs.append(('brace', br[1:], dict(faces=[2], inv='brace_panels', closed=False)))

    pw, ph, p0, p1, p2 = PILOT
    ztop = bz0 + bh

    def pilot_ring(n, k):
        h = ph * k; c = min(0.005, h * 0.4) if h > 0.002 else 0.0
        pts = [(-pw, ztop - 0.004), (-pw, ztop + h - c), (-pw + c, ztop + h), (pw - c, ztop + h), (pw, ztop + h - c), (pw, ztop - 0.004)]
        return [(U(n), U(y), U(z)) for (y, z) in pts]
    px_ = [p0, p1] + [round(p1 - PV * i, 4) for i in range(1, 10) if p1 - PV * i > p2 + 0.005] + [p2]
    pr = [pilot_ring(n, 0.1 if n == p0 else 1.0) for n in px_]
    ob = K.loft_rings(CODE + '_pilotblock', pr, 'hgrey')
    K.mass('The pilot module', ob, 'pale grey module plate', note='the raised block on the brace\'s centre that holds the pilot link; its sloped front face carries the sensor slit')
    K.mark('pilot_module', 'tier', ['face', 'roof', 'opening'])
    plate_jobs.append(('pilot', pr[1:], dict(faces=[0, 2, 4], inv='brace_panels', closed=False)))

    # ---------------- the keel tray: a flat dark tray between the rails' bellies under the cassette's aft half ----------------
    tx = [-0.120] + [round(-0.15 - PV * i, 4) for i in range(0, 12) if -0.15 - PV * i > X_END + 0.004] + [X_END]

    def tray_ring(n):
        zb = rail_at(n)[3]
        y = G + 0.004
        pts = [(-y, zb + 0.001), (-y, zb + 0.009), (y, zb + 0.009), (y, zb + 0.001)]
        return [(U(n), U(a), U(b)) for (a, b) in pts]
    ob = K.loft_rings(CODE + '_cradle', [tray_ring(n) for n in tx], 'hgrey2')
    K.mass('The keel tray', ob, 'recessed dark field', src='designed',
           note='a flat dark tray seated in both rails\' inner walls from the brace aft to the stern: it carries the cassette\'s breech and closes the frame below the brace')
    K.mark('cradle', 'tier', ['face', 'roof', 'opening'])

    # ---------------- module bands: the joints where each rail gives way (factions.md "How it breaks": in modules) ----------------
    def band(tag, n, side, w=0.006, t=0.0026):
        loop = rail_half(n)
        cy = sum(y for y, _ in loop) / len(loop); cz = sum(z for _, z in loop) / len(loop)
        nn = len(loop)
        V, F = [], []
        for x in (n + w / 2, n - w / 2):
            for (y, z) in loop:
                dy, dz = y - cy, z - cz; L_ = math.hypot(dy, dz) or 1.0
                V.append((U(x), U(side * (y + dy / L_ * t)), U(z + dz / L_ * t)))
            for (y, z) in loop:
                V.append((U(x), U(side * y), U(z)))
        for i in range(nn):
            j = (i + 1) % nn
            F.append((i, j, 2 * nn + j, 2 * nn + i))
            F.append((nn + j, nn + i, 3 * nn + i, 3 * nn + j))
            F.append((j, i, nn + i, nn + j))
            F.append((2 * nn + i, 2 * nn + j, 3 * nn + j, 3 * nn + i))
        K._obj('HB1_bandseam_%s%s' % (tag, 'p' if side > 0 else 's'), V, F, 'htrim', grp='hull')
    for tag, n in (('bow', 0.22), ('mid', -0.05), ('stern', -0.37)):
        for side in (1, -1):
            band(tag, n, side)
    K.mark('module_bands', 'band', ['band', 'seam', 'strip'])

    # ---------------- the bomb cassette: two tubes clamped in the channel, fixed forward ----------------
    depth = MUZ - BREECH
    # The cassette is this sheet's own part (_bomb_cassette above), handed to the kit's launcher for this one call; the kit file
    # stays as it is (R584). For the same call the kit counts a launcher as a machine (R226: launchers ride whole with one
    # piece), so the stamps the stage 4 audit and the export read mark the cassette machine=1; no other sheet sees either.
    rack, machines = HP.rocket_rack, HP.MACHINES
    HP.rocket_rack = lambda rows, cols, cell, depth, variant=0: _bomb_cassette(HP, rows, cols, cell, depth)
    HP.MACHINES = tuple(machines) + ('launcher',)
    try:
        K.launcher('BT', (U(MUZ), 0.0, U(TZ)), 1, 2, cell=U(CELL), depth=U(depth), yaw=0.0, pitch=0.0, slot='T', weapon='bombs', inv='bomb_cassette',
                   note='the bomb payload (data.js bombs T, 2 shots): a long dark cassette of two octagonal tubes clamped in the channel between the rails, '
                        'muzzles a quarter back from the bows, fixed forward; the craft turns onto its target')
    finally:
        HP.rocket_rack, HP.MACHINES = rack, machines
    k_bt = len(K.keepouts) - 1   # the cassette sits in the channel, not on a plated face: its keep-out never strips the rails

    # ---------------- the clamps: steel-blue bands round the cassette, each with two arms seated in the rails' inner walls ----------------
    def octa_loop(hw, hh, ch, zo):
        ch = min(ch, hw * 0.9, hh * 0.9)
        return [(hw, zo + hh - ch), (hw - ch, zo + hh), (-hw + ch, zo + hh), (-hw, zo + hh - ch), (-hw, zo - hh + ch), (-hw + ch, zo - hh), (hw - ch, zo - hh),
                (hw, zo - hh + ch)]

    def clamp(k, n, w=0.014, t=0.005):
        outer = octa_loop(ENV + t, RO + t, RO * 0.35, TZ); inner = octa_loop(ENV - 0.002, RO - 0.002, RO * 0.3, TZ)
        m = len(outer)
        V = [(U(x), U(y), U(z)) for x in (n + w / 2, n - w / 2) for (y, z) in outer] + [(U(x), U(y), U(z)) for x in (n + w / 2, n - w / 2) for (y, z) in inner]
        F = []
        for i in range(m):
            j = (i + 1) % m
            F.append((i, j, m + j, m + i))                       # outside
            F.append((2 * m + j, 2 * m + i, 3 * m + i, 3 * m + j))   # inside
            F.append((j, i, 2 * m + i, 2 * m + j))               # fore face
            F.append((m + i, m + j, 3 * m + j, 3 * m + i))       # aft face
        K._obj('HB1_clamp%d_band' % k, V, F, 'htrim', grp='hull')
        for side in (1, -1):
            y0, y1 = ENV + t * 0.5, G + 0.005
            a = [(n + w * 0.36, y0, TZ - 0.009), (n - w * 0.36, y0, TZ - 0.009), (n - w * 0.36, y1, TZ - 0.009), (n + w * 0.36, y1, TZ - 0.009),
                 (n + w * 0.36, y0, TZ + 0.009), (n - w * 0.36, y0, TZ + 0.009), (n - w * 0.36, y1, TZ + 0.009), (n + w * 0.36, y1, TZ + 0.009)]
            V2 = [(U(x), U(side * y), U(z)) for (x, y, z) in a]
            F2 = [(0, 1, 2, 3), (4, 7, 6, 5), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)]
            K._obj('HB1_clamp%d_arm%s' % (k, 'p' if side > 0 else 's'), V2, F2, 'htrim', grp='hull')
    for k, n in enumerate(CLAMPS):
        clamp(k, n)
        K.mark('clamps', 'band', ['band', 'seam', 'strip'], fid='clamp%d' % k)

    # ---------------- the blue line: implant-blue strips along each rail's upper edging step and its ridge's outer foot ----------------
    def blue_run(tag, pts, nrm):
        K.strip('HB1_blue_%s' % tag, [tuple(U(c) for c in p) for p in pts], w=U(0.0022), t=U(0.0009), normals=[nrm] * len(pts), m='hblue', grp='hull')
    for side in (1, -1):
        sg = 'p' if side > 0 else 's'
        xs_ = [0.40 - 0.02 * i for i in range(43) if 0.40 - 0.02 * i > -0.43]
        blue_run('edge' + sg, [(n, side * (rail_half(n)[7][0] - 0.0035), rail_half(n)[7][1] + 0.0002) for n in xs_], (0, 0, 1))
        blue_run('ridge' + sg, [(n, side * (G + ry + rw + 0.0012), rail_at(n)[2] + 0.0035) for n in [f1 - 0.02 * i for i in range(30) if f1 - 0.02 * i > a0 + 0.02]],
                 (0, side, 0))
        # two short strips on the brace's sloped front face, outboard of the pilot module
        za, zb_ = bz0 + bh * 0.08, bz0 + bh
        tt = 0.55
        bxm = b0 + (b1 - b0) * tt; bzm = za + (zb_ - za) * tt
        sl = Vector((b1 - b0, 0, zb_ - za)).normalized(); fn = Vector((-sl.z, 0, sl.x))
        if fn.x < 0:
            fn = -fn
        blue_run('brace' + sg, [(bxm + fn.x * 0.0004, side * y, bzm + fn.z * 0.0004) for y in (0.12, 0.16, 0.20, 0.24)], tuple(fn))
    K.mark('blue_line', 'band', ['band', 'seam', 'strip'], fid='HB1_blue')

    # ---------------- the slits: the bomb-aiming optics in each rail's bow face, the pilot's sensor slit in the module's front ----------------
    def darken(fid):
        for o_ in K.coll.objects:   # the family keeps its slits dark: dark glass, not the kit's lit window (HF1D round 3 notes, R254)
            if o_.get('grp') == fid and o_.type == 'MESH' and o_.data.materials and o_.data.materials[0].name == 'hwin':
                o_.data.materials[0] = _k.mat('dark')
    _, w0, zt0, zb0 = rail_at(0.5)
    for side, fid in ((1, 'W2'), (-1, 'W3')):
        pos = (U(0.5) + U(0.0003), U(side * (G + w0 * 0.44)), U(zb0 + (zt0 - zb0) * 0.58))
        K._surface_part(fid, HP.slit(U(0.032), U(0.010), depth=U(0.004), fr=U(0.0024), back=U(0.001), pane=U(0.0004)), pos, (1, 0, 0), (0, 0, 1),
                        'aim_slits', 'bomb-aiming slit %.3f x %.3f' % (U(0.032), U(0.010)), 'slit', 'picture',
                        'the bomb-aiming optics in the %s rail\'s bow face: dark glass in a machined frame (the concept\'s dark bow slot)' % ('port' if side > 0 else 'starboard'),
                        aperture=U(0.2))
        darken(fid)
        zl = zb0 + (zt0 - zb0) * 0.2
        blue_run('bow' + ('p' if side > 0 else 's'), [(0.5 + 0.0004, side * (G + w0 * 0.30), zl), (0.5 + 0.0004, side * (G + w0 * 0.62), zl)], (1, 0, 0))
    a = Vector((U(p0), 0, U(ztop + ph * 0.1))); b = Vector((U(p1), 0, U(ztop + ph)))
    p = a.lerp(b, 0.55); nrm = Vector((-(b - a).z, 0, (b - a).x)).normalized()
    if nrm.x < 0:
        nrm = -nrm
    K._surface_part('W1', HP.slit(U(0.040), U(0.0055), depth=U(0.004), fr=U(0.0022), back=U(0.001), pane=U(0.0004)), tuple(p + nrm * U(0.0003)), tuple(nrm),
                    (0, 0, 1), 'sensor_slit', 'sensor slit %.3f x %.3f' % (U(0.040), U(0.0055)), 'slit', 'picture',
                    'the pilot\'s sensor slit in the pilot module\'s sloped front face, over the brace: dark glass, no canopy', aperture=U(0.2))
    darken('W1')

    # ---------------- the drives: one rectangular slit in an armoured pod on each rail's stern face ----------------
    WD, HD = 0.112, 0.028
    _, we, zte, zbe = rail_at(X_END)
    for side, fid in ((1, 'E1'), (-1, 'E2')):
        yc = side * (G + we * 0.5 - 0.004)
        zc = (zte + zbe) / 2
        K.engine(fid, (U(-0.5 + 0.003), U(yc), U(zc)), U(HD / 2), U(0.1), bell=1.0, body_r=U(0.05), kw=dict(craft=True, w=U(WD), h=U(HD), cells=2), inv='drives',
                 note='the %s drive: one recessed ion-blue slit on the rail\'s stern face, two cells behind an upright guide vane (the faction\'s flat row of '
                      'rectangular nozzles), in an armoured pod' % ('port' if side > 0 else 'starboard'))
        K.features[-1]['what'] = 'drive, rectangular slit %.2f x %.2f, two cells' % (U(WD), U(HD))

    # ---------------- colour zones ----------------
    K.colour('pale grey module plate, steel-blue trim on the bands, the clamps and the edging (paint stage)', U(0.5), U(-0.5), 'both rails, the brace')
    K.colour('dark gunmetal: the bomb cassette and the keel tray, so the split reads from above', U(MUZ), U(X_END), 'the channel')
    K.colour('implant-blue light: the edging line, the ridges\' feet, the brace front, the cassette\'s bore rings, the drive slits', U(0.4), U(-0.5), 'the blue line')
    K.colour('no warm light, no rust, no canopy glass; the slits stay dark', U(0.5), U(-0.5), 'factions.md Never; Ryan R254; the HF1D family')

    # ---------------- INSIDE: kept small; the build contract needs one, the death effect does not ----------------
    IN = SHELL / LENGTH + 0.003

    def rail_room(name, kind, n0_, n1_, side, note=''):
        y0 = G + IN + 0.002
        y1 = min(rail_half(n_, IN)[5][0] for n_ in (n0_, n1_, (n0_ + n1_) / 2)) - 0.003
        z0 = max(rail_at(n_)[3] for n_ in (n0_, n1_)) + IN + 0.002
        z1 = min(rail_at(n_)[2] for n_ in (n0_, n1_)) - IN - 0.002
        lo, hi = sorted((side * y0, side * y1))
        K.room(name, kind, U(min(n0_, n1_)), U(max(n0_, n1_)), U(lo), U(hi), U(z0), U(z1), note=note)
    for side, sg in ((1, 'p'), (-1, 's')):
        w_ = 'port' if side > 0 else 'starboard'
        rail_room('feed_' + sg, 'magazine', 0.20, 0.07, side, note='the cassette\'s feed and arming cells in the %s rail, behind its clamps' % w_)
        rail_room('reactor_' + sg, 'core', -0.08, -0.26, side, note='the %s drive reactor, white-lit' % w_)
        rail_room('drive_' + sg, 'engroom', -0.34, -0.43, side, note='the %s drive room and the slit\'s feed' % w_)
    K.room('pilot', 'crew', U(-0.315), U(-0.195), U(-0.05), U(0.05), U(bz0 + 0.004), U(ztop + ph - 0.005),
           note='the pilot\'s cell in the brace under the pilot module, behind the sensor slit (a linked crew of one, lore 3)')
    K.armour('rails', SHELL, 'machined plate over both rails')
    K.armour('cross brace', U(0.006), 'over the pilot\'s cell and the cassette\'s breech')
    reach = 0.40
    # R226: the cassette is a machine and rides whole with the aft piece, so across the channel the seam kinks forward of its
    # muzzle crowns (MUZ plus the crown, 0.229) and tears each rail's inner wall on a slant back to the mid bands
    K.break_line('B-1', U(-0.05), 'the craft parts at its mid module bands, kinked forward of the bomb cassette across the channel (Hegemony: in modules; '
                 'only for the recipe\'s records: the game never breaks a craft)',
                 path=[(U(-0.05), U(reach)), (U(-0.05), U(0.2)), (U(-0.044), U(0.15)), (U(-0.056), U(0.118)), (U(0.262), U(0.082)), (U(0.255), U(0.04)),
                       (U(0.265), U(0.0)), (U(0.256), U(-0.04)), (U(0.262), U(-0.082)), (U(-0.054), U(-0.118)), (U(-0.046), U(-0.16)),
                       (U(-0.05), U(-0.2)), (U(-0.05), U(-reach))])
    K.inside.append(dict(kind='note', name='insides', note='A craft: the game shows its death as a spark and hides it (godot/fx/fx_death.gd _wing_death); nothing breaks open. These few rooms are here because the build contract needs an inside (tools/blender/build_sheets/contract.py); they cost few triangles.'))
    K.point('core', 'hp_core', (U(-0.25), 0.0, U(bz0 + bh * 0.5)))

    # ---------- changed from the picture (designer's decisions, R207, R233, R236) ----------
    K.change('Length 1.6 (CLS_LEN Squadron), not the concept\'s 1.75; the same frame as the fighter',
             'the game fits every wing craft to one unit length by its x extent (godot/render/squadron_wing.gd _make_craft) and scale.md gives fighter and bomber '
             'one length; the bomber reads apart by its split outline and its width, not its length')
    K.change('About 25 percent narrower than the concept: 0.65 of its length wide (1.04 at length 1.6), not 0.86',
             'Board call (issue 3910): it stays a wing craft beside the 0.41-wide fighter; the narrowing comes out of the rails, and the channel keeps the '
             'concept\'s share of the length (0.21) so the dark split still reads at about 50 px')
    K.change('The cassette is fixed forward: two tubes clamped in the channel, muzzles a quarter back from the bows, the breech under the brace',
             'data.js bombs T, 2 shots: the craft turns onto its target on a bombing pass (weapon_match FITS bombs: a bomb_tube on a launcher); '
             'two tubes, one bomb each, as the concept shows')
    K.change('Four steel-blue clamps hold the cassette, each a band round both tubes with two arms seated in the rails\' inner walls; the third sits under '
             'the brace, the fourth at the breech', 'the concept\'s segmented clamps; nothing hangs loose (R185), the cassette is visibly held by both rails')
    K.change('A dark keel tray joins the rails\' bellies from the brace aft to the stern', 'the concept shows no underside; the brace alone leaves the frame open '
             'below the stern; dark so the channel still reads dark from above and below the bow stays open')
    K.change('Each rail\'s bow face carries a dark bomb-aiming slit in a machined frame', 'the concept\'s dark recessed slot in each bow face; the cassette '
             'fires where the craft points, so the optics look forward; dark glass like the family\'s other slits')
    K.change('The raised centre block on the brace is the pilot module, with one dark sensor slit in its sloped front face',
             'the concept\'s centre block; no canopy (R254); the family keeps its slits dark')
    K.change('Each rail carries a low flat-topped ridge along its deck into the brace', 'the concept\'s raised plate along each rail\'s top; it carries power '
             'from the reactors forward and gives the deck a second level')
    K.change('Each drive is one rectangular slit split by a guide vane into two cells, in an armoured pod on the rail\'s stern face',
             'factions.md: a flat row of rectangular blue-white nozzles; the owner\'s rule for craft: nozzle clusters inside armoured blocks')
    K.change('Three module bands cross each rail (forward, midships, stern); the craft gives way at the midships bands (B-1), the seam kinked '
             'forward of the cassette across the channel so the cassette rides whole with the aft piece (R226)',
             'factions.md: the Hegemony breaks in modules, at the bands; the paint stack keys its module band on every *_bandseam_* joint')
    K.change('No hatches, lamps, thrusters, drone bays or antennas', 'below what the battle camera shows on a craft; the drives turn the craft; bold and simple')
    K.change('A small inside: feed cells, reactors and drive rooms in the rails, the pilot\'s cell in the brace; one seam (B-1)',
             'the game shows a craft\'s death as a spark and hides it (fx_death.gd _wing_death), so nothing breaks open; the build contract needs an inside and a seam')
    K.change('Its own design file: HB1 no longer builds on HF1D\'s wedge', 'Ryan, Dec 13: the fighter and the old bomber read the same; HF1D is unchanged, the '
             'two share only the kit, the stepped edging and the blue line')

    for m_ in getattr(HP, 'METALLIC', ()):
        if m_ in bpy.data.materials:
            bpy.data.materials[m_].node_tree.nodes['Principled BSDF'].inputs['Metallic'].default_value = 0.35

    # ---------- the flush panel grid, laid last so every mount has claimed its ground (keep-outs) ----------
    def keep(pc, hd):
        n = pc.x / LENGTH; y = abs(pc.y) / LENGTH; z = pc.z / LENGTH
        zd = rail_at(n)[2]
        if abs(y - (G + ry)) < rw + 0.004 and a0 - 0.01 < n < f0 + 0.01 and zd - 0.006 < z < zd + 0.003:
            return True   # the deck under a ridge
        if y < bw + 0.004 and b2 - 0.006 < n < b0 + 0.006 and zd - 0.006 < z < zd + 0.003:
            return True   # the deck under the brace
        if y < pw + 0.004 and p2 - 0.006 < n < p0 + 0.006 and abs(z - ztop) < 0.004:
            return True   # the brace roof under the pilot module
        if abs(y - G) < 0.006 and any(abs(n - c) < 0.014 for c in CLAMPS) and abs(z - TZ) < 0.016:
            return True   # a clamp arm's seat in the inner wall
        return any((pc - c_).length < r_ + hd * 0.6 for i_, (c_, r_) in enumerate(K.keepouts) if i_ != k_bt)
    for nm_, rs_, spec in plate_jobs:
        acc, laid = HP.module_panels(rs_, spec['faces'], pv=U(0.045), t_big=U(0.0019), t_small=U(0.0013), keep=keep, closed=spec.get('closed', True),
                                     gap=U(0.0016), unit=U(0.05), mats=spec.get('mats', ('hgrey', 'hpanel')))
        for m_, (V_, F_) in acc.items():
            if V_:
                K._obj('HB1_%s_panels_%s' % (nm_, m_), V_, F_, m_, grp='hull')
        K.built.append(dict(id='HB1_%s_panels' % nm_, kind='plate', type='plate', inv=[spec['inv']], shaped=True, detailed=laid > 0,
                            subs=['panel', 'seam', 'module']))
