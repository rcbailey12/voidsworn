# deathless_E12: Eclipse zenith, the ring cruiser (class Cruiser, 14.5 world units). Issue 532, Eclipse build sheets.
# Accepted picture: contrib/muse/design/concept_round8c_2026_11/deathless_E12_beauty.jpg and _sheet.jpg (R206).
# data.js d_harvester: gauss T, gauss T, doom F, gsentry T; ability reclaim; no hangar.
# Designer of record: Opus (R205, R207). R207: "Where there are gaps like eclipse rings not all having structural
# connections ... you should build differently": every arc gets its own truss struts.
# Measured off the 8c sheet's plan (1259 px = 14.5 units): the ring an oval about 13 long and 8.1 wide, widest at 43 to
# 50 percent, broken at the bow (the emitter fires through the gap) and at the stern (the engine block); the arcs about 1.4
# deep; the core caged at the ring's centre; the stern block about 2.8 wide; hull length to beam 1.9; the whole ship low
# (the ring flat, the spine thin), the stern block and the core the tallest masses.
# +X bow, +Y port, +Z up. Bow (the fore arcs' tips) x = +7.25, engine exits x = -7.25.
import math

CODE = 'deathless_E12'
NAME = 'Eclipse zenith (the ring cruiser)'
FACTION = 'Eclipse (deathless)'
CLASS = 'Cruiser'
LENGTH = 14.5
GAME = "data.js d_harvester (cls 'Cruiser'); length from godot/render/hull_table.gd CLS_LEN['Cruiser'] = 14.5 (drawn x SHIP_K 1.6 = 23.2 on the board)"
BEAUTY = 'contrib/muse/design/concept_round8c_2026_11/deathless_E12_beauty.jpg'
KIT = 'eclipse'
CONCEPT_SHEET = 'contrib/muse/design/concept_round8c_2026_11/deathless_E12_sheet.jpg'
CONCEPT_VIEWS = dict(top=dict(box=(116, 40, 1376, 770), largest=False, flip=True), side=dict(box=(100, 850, 1395, 1080), largest=False, flip=True))
CROPS = [('bow (fore arcs, emitter, fore battery)', (1150, 40, 2000, 1000)), ('midships (core and centre arcs)', (620, 40, 1300, 1000)),
         ('stern (engine block, aft arcs)', (150, 200, 780, 900))]
SHEET = dict(version=5, round='R289 armoured reactor (issue 877)', date='2026-11-16', blend='issue-877 (rebuilt base and turreted variant)',
             alt_cameras=dict(fwd='best ring overlap (forward of the starboard beam, high): the ring layout lines up, the bells cannot show'),
             before='First full layout', before_note='The first complete E12 layout, built with the Eclipse kit and run through the check before any fix.',
             during='While designing, the check also caught (and the design fixed): the sentry twin sweeping through the block roof thrusters (moved forward), a roof hatch on a '
                    'thruster, the block\'s green lights inside the stern arcs (raised), and the heat panels touching the outer engine housings (moved forward).' + ' ' + 'R221 weapon rebuild (this sheet): the new null cannons, null spire and corona arc emitter checked at zero on their first full run, with the new LANE test and the emitter\'s own firing lane.')

XC, AR, BR, WR = 0.97, 6.5, 4.07, 1.4    # the ring: centre x, outer semi-axes (along, across), radial depth
ZR, HR = 0.15, 0.42                      # the ring plane (on the spine's axis, issue 618: the core shows above and below it) and its depth
ZS = 0.15                                # the spine axis
# the struts (R207, issue 2460): (arc, spine angle, angle where the end grips the arc's floor lip); the bay frame nearest each
# strut end gives way to the strut's end lug, which takes its place as that bay's cross member
FRAME_GIVE = 3.0    # degrees: a bay frame this close to a strut end is left out (the lug is 0.36 wide)
STRUTS = [('fore', 48.0, 48.0), ('centre', 77.0, 77.0), ('centre', 103.0, 101.0), ('aft', 130.0, 130.0)]
ARCS_T = [('fore', 15.0, 62.0), ('centre', 66.0, 104.0), ('aft', 108.0, 146.0), ('stern', 150.0, 168.0)]   # parametric angle, from the bow to port
# the stern spine and block, one loft (x, half-beam port, starboard, bottom, top, top chamfer, bottom chamfer): the hull.
# Issue 618 (the Board's R224 pick): the block is the concept's faceted box, chamfered at every long edge, its front a short
# stepped neck face (the green light panel) then a facet wedge into the full block, never the long round cone of the sheet.
HULL = [
    (0.12, 0.18, 0.18, ZS - 0.16, ZS + 0.16, 0.05, 0.05),   # issue 618: seated in the bigger core's aft hub, clear of its equator gimbal
    (-2.7, 0.2, 0.2, ZS - 0.17, ZS + 0.17, 0.05, 0.05),
    (-2.95, 0.42, 0.42, -0.3, 0.52, 0.12, 0.1),
    (-3.7, 0.68, 0.68, -0.6, 0.82, 0.22, 0.18),
    (-5.95, 0.72, 0.72, -0.62, 0.84, 0.24, 0.2),
    (-6.3, 0.68, 0.68, -0.55, 0.76, 0.22, 0.18),
]   # issue 618, the Board's massing round: the plan beam 1.44 (was 3.0), the concept's pod about a third of the ring's half-height across; the side height kept
PEXP = None         # the block's section is the chamfered octagon (issue 618); the sheet's rounded box read as a cone
PL = dict(keep3d=True, size=(0.2, 0.45), thick=(0.04, 0.1), skip=0.06, stack=0.5, mats={'shade2': 5, 'violet': 3, 'shade': 3, 'mauve': 1})


def ring_pt(t_deg, r):
    """a point on the ring at parametric angle t (0 = bow, + to port), r = 0 the outer edge, 1 the inner edge: (x, y)"""
    t = math.radians(t_deg)
    a = AR - WR * r; b = BR - WR * r
    return XC + a * math.cos(t), b * math.sin(t)


def build(K):
    import kit as _k
    from mathutils import Vector

    hull = K.hull(HULL, 'shade', shell=0.12, plates=dict(PL, seed=51, inv='spine_plates'))
    K.mass('Hull: the stern block and the aft spine', hull, 'deep violet plate', note='a faceted box, chamfered on every long edge, stepping down to the spine through a neck face (issue 618)')
    K.mass('Block roof step', K.loft('E12_roofstep', [(-3.95, 0.34, 0.34, 0.6, 0.92, 0.08, 0.0), (-4.2, 0.42, 0.42, 0.6, 0.98, 0.1, 0.0), (-5.75, 0.42, 0.42, 0.6, 0.98, 0.1, 0.0),
                                                     (-5.95, 0.34, 0.34, 0.6, 0.93, 0.08, 0.0)], 'violet', plates=dict(PL, seed=53, faces=[0, 1, 2, 3], size=(0.2, 0.4))),
           'violet plate', note='a raised plate step on the block roof, the sentry on it')
    K.mass('Block flank cheeks', K.loft('E12_cheeks', [(-3.95, 0.72, 0.72, -0.26, 0.4, 0.08, 0.08), (-4.15, 0.78, 0.78, -0.3, 0.44, 0.08, 0.08), (-5.75, 0.8, 0.8, -0.3, 0.44, 0.08, 0.08)], 'violet',
                                        plates=dict(PL, seed=54, faces=[6, 7, 0, 2, 3, 4], size=(0.2, 0.4))), 'violet plate', note='armour cheeks on the block flanks, the lights in them')
    K.mass('Block neck face', K.loft('E12_neckface', [(-2.9, 0.38, 0.38, -0.24, 0.47, 0.1, 0.08), (-3.05, 0.47, 0.47, -0.3, 0.52, 0.12, 0.1)], 'violet',
                                     plates=dict(PL, seed=55, faces=[0, 1, 2, 7], size=(0.18, 0.3))), 'violet plate', note='the stepped neck face where the spine enters the block, the green light panel on it')
    K.mark('stern_block', 'tier', ['face', 'roof', 'opening'])
    fore = K.loft('E12_spine_fore', [(5.35, 0.17, 0.17, ZS - 0.15, ZS + 0.15, 0.05, 0.05), (4.9, 0.18, 0.18, ZS - 0.16, ZS + 0.16, 0.05, 0.05),
                                     (1.82, 0.18, 0.18, ZS - 0.16, ZS + 0.16, 0.05, 0.05)], 'shade2', plates=dict(PL, seed=52, inv='spine_plates'))
    K.mass('Spine, fore', fore, 'deep violet plate', note='the plated beam from the core to the emitter')
    # spine collars where fittings meet it (the steps)
    for i, x in enumerate((5.0, 2.25, -0.75, -1.95)):
        K.loft('E12_collar%d' % i, [(x + 0.1, 0.25, 0.25, ZS - 0.22, ZS + 0.22, 0.07, 0.07), (x - 0.1, 0.25, 0.25, ZS - 0.22, ZS + 0.22, 0.07, 0.07)], 'violet')
    K.mark('spine', 'hull', ['bevel', 'step', 'overhang'])
    K.mark('spine_plates', 'plate', ['slab', 'step', 'bevel', 'fastener'])

    # ---------------- the broken shade ring: eight box-section arcs, open on the inside ----------------
    tp, tw = 0.07, 0.1
    zb, zt = ZR - HR / 2, ZR + HR / 2
    narc = 0
    for side in (1, -1):
        for nm, t0, t1 in ARCS_T:
            n = max(4, int((t1 - t0) / 4.5))
            ts = [side * (t0 + (t1 - t0) * i / n) for i in range(n + 1)]
            rings = []
            for t in ts:
                sec = [(0.0, zb), (1.0, zb), (1.0, zb + tp), (tw, zb + tp), (tw, zt - tp), (0.58, zt - tp), (0.58, zt), (0.0, zt)]
                pts = []
                for r, z in sec:
                    x, y = ring_pt(t, r); pts.append((x, y, z))
                rings.append(pts if side > 0 else pts[::-1])
            ob = K.loft_rings('E12_arc_%s_%s' % (nm, 'p' if side > 0 else 's'), rings, 'shade',
                              plates=dict(PL, seed=60 + narc, faces=[6, 7, 0] if side > 0 else [0, 7, 6], size=(0.25, 0.5), inv='arc_plates'))
            K.mass('Arc, %s %s' % (nm, 'port' if side > 0 else 'starboard'), ob, 'deep violet plate', note='box-section shade arc, the inner bay open')
            # the corona line along the outer rim
            K.strip('E12_corona_%s_%s' % (nm, 'p' if side > 0 else 's'), [(*ring_pt(t, 0.02), zt + 0.002) for t in ts], w=0.034, t=0.022)
            # frames across the open bay and the machinery running along it
            nf = max(2, int((t1 - t0) / 7))
            for j in range(nf + 1):
                t = side * (t0 + (t1 - t0) * (j + 0.5) / (nf + 1))
                if any(sn == nm and abs(abs(t) - ta) < FRAME_GIVE for sn, _, ta in STRUTS):
                    continue   # issue 2460: a strut's end lug stands here instead
                fr = []
                for r, z in ((tw, zb + tp), (0.98, zb + tp), (0.98, zb + tp + 0.08), (0.58, zt - tp), (tw, zt - tp)):
                    x, y = ring_pt(t, r); fr.append(Vector((x, y, z)))
                tang = (Vector((*ring_pt(t + 0.5, 0.5), 0)) - Vector((*ring_pt(t - 0.5, 0.5), 0))).normalized()
                K.loft_rings('E12_frame_%s_%s_%d' % (nm, 'p' if side > 0 else 's', j), [[q - tang * 0.03 for q in fr], [q + tang * 0.03 for q in fr]], 'gunv')
            for k_, (r, z, rad, m) in enumerate(((0.35, zb + tp + 0.09, 0.07, 'gunv'), (0.62, zb + tp + 0.07, 0.05, 'mauve'), (0.8, zb + tp + 0.05, 0.035, 'gunv'))):
                pts = [Vector((*ring_pt(side * (t0 + (t1 - t0) * (i + 0.15) / n * 0.9 + 0.5), r), z)) for i in range(n + 1)]
                for i, (a, b) in enumerate(zip(pts, pts[1:])):
                    K.cyl('E12_mach_%s_%s_%d_%d' % (nm, 'p' if side > 0 else 's', k_, i), a, b, rad, m, n=8)
            # tanks between some frames
            for j in range(nf):
                t = side * (t0 + (t1 - t0) * (j + 1.0) / (nf + 1))
                x, y = ring_pt(t, 0.45)
                tang = (Vector((*ring_pt(t + 0.5, 0.45), 0)) - Vector((*ring_pt(t - 0.5, 0.45), 0))).normalized()
                c = Vector((x, y, zb + tp + 0.1))
                K.cyl('E12_tank_%s_%s_%d' % (nm, 'p' if side > 0 else 's', j), c - tang * 0.18, c + tang * 0.18, 0.09, 'lilac', n=10)
            K.built.append(dict(id='arc_%s_%s' % (nm, 'p' if side > 0 else 's'), kind='arc', inv=['arcs'], shaped=True, detailed=True,
                                subs=['channel', 'corona', 'frame', 'machinery', 'plate']))
            narc += 1
    K.mark('arc_plates', 'plate', ['slab', 'step', 'bevel', 'fastener'])

    # ---------------- FS-deathless (issue 2916 run 3): smoked glass, faint edge light and violet ports in the arcs' lower band ----------------
    # Ryan, Dec 5 2026 01:52 UTC: build "violet port rows, faint edge light, smoked glass in the existing bands" as real hull
    # detail. The kit (tools/blender/kits/eclipse/identity.py) draws them; this sheet says where: along each arc's outer wall, in
    # the machined band under the clamp row (the clamps stand from 0.18 to 0.82 of the wall's height), two ports under each clamp.
    import importlib.util as _ilu, os as _os
    _sp = _ilu.spec_from_file_location('eclipse_identity', _os.path.join(_os.path.dirname(_os.path.abspath(_k.HP.__file__)), 'identity.py'))
    FS = _ilu.module_from_spec(_sp); _sp.loader.exec_module(FS)
    zg = zb + 0.012 + FS.GLASS['lip'] + FS.GLASS['h'] / 2
    # The ports are lens glow, a part surface in the baked export, so none may sit near a breach anchor (export check: at
    # least 0.03 of the ship's length from every part). PILOT2916R3 measured 0.026 to 0.028 with every port kept, and a 0.05
    # skip radius still left 0.0295 (the model runs longer than LENGTH and a lens has a radius): skip each port whose centre
    # is within 0.075 of LENGTH of an anchor (the same four anchors as below, on the arc tops).
    BREACH_AT = [Vector((*ring_pt(t, 0.3), zt + 0.01)) for t in (40.0, -85.0, 95.0, -135.0)]
    PORT_CLEAR = 0.075 * LENGTH
    for side in (1, -1):
        for nm, t0, t1 in ARCS_T:
            n = max(4, int((t1 - t0) / 4.5))
            ts = [side * (t0 + (t1 - t0) * i / n) for i in range(n + 1)]
            pts, nrms = [], []
            for t in ts:
                x, y = ring_pt(t, 0.0)
                a_, b_ = AR, BR
                nrms.append(tuple(Vector(((x - XC) / a_ ** 2, y / b_ ** 2, 0.0)).normalized()))
                pts.append((x, y, zg))
            ups = [(0.0, 0.0, 1.0)] * len(pts)
            tag = 'E12_fs_%s_%s' % (nm, 'p' if side > 0 else 's')
            FS.glass_band(K, tag, pts, nrms, ups)
            FS.edge_light(K, tag + '_edge', pts, nrms, ups)
            # two ports a wall face, at its thirds (a row of small lights, under each clamp's two shoulders)
            mids = [tuple(Vector(a).lerp(Vector(b), f)) for a, b in zip(pts, pts[1:]) for f in (1 / 3, 2 / 3)]
            mn = [tuple(Vector(a).lerp(Vector(b), f).normalized()) for a, b in zip(nrms, nrms[1:]) for f in (1 / 3, 2 / 3)]
            keep = [k for k, m in enumerate(mids) if min((Vector(m) - b).length for b in BREACH_AT) >= PORT_CLEAR]
            FS.ports(K, tag + '_port', [mids[k] for k in keep], [mn[k] for k in keep])
    K.mark('fs_glass', 'belt', ['band', 'plate'], fid='fs_glass')
    K.mark('fs_ports', 'lamp', ['housing', 'lens'], fid='fs_ports')

    # ---------------- the struts: every arc on its own truss (R207) ----------------
    def spine_y(x):
        if x > 1.8:
            return 0.18
        return abs(K.surf(x, 1, ZS))
    # issue 2460 (Ryan's Nov 30 playtest: "support beams touching nothing"): the arc is open on the inside, so each strut end,
    # at the old top-rail height (zt - 0.05), hung 0.2 to 0.3 above the floor flange, the only metal at r 0.96. The plan line is
    # kept (the same spine point and arc point at r 0.96); the truss now drops gently from the spine so its centre line lands in
    # the floor plate: the end lug sits across the floor's inner lip in place of that bay's frame, the upper rail over the
    # floor, the lower rail under it. The fit check's STRUT test holds every strut end to hull metal. S3 keeps its spine end at
    # 103 (clear of the core hubs) and meets the centre arc at 101, so its 0.36-wide lug stays inside the arc (which ends at 104).
    for side in (1, -1):
        for i, (nm, t, ta) in enumerate(STRUTS):
            xs, _ys = ring_pt(side * t, 0.96)
            x, y = ring_pt(side * ta, 0.96)
            a = (xs, side * (spine_y(xs) - 0.02), ZS - 0.02)
            b = (x, y, zb + tp / 2)
            K.strut('S%d%s' % (i + 1, 'p' if side > 0 else 's'), a, b, w=0.2, r=0.03, up=(0, 0, 1), src='picture' if nm in ('fore', 'aft') else 'designed',
                    inv='struts', note='truss from the spine to the %s %s arc' % (nm, 'port' if side > 0 else 'starboard'))

    # ---------------- the core, caged at the ring's centre ----------------
    K.core('C1', (XC, 0.0, ZS), 0.85, inv='core', part=_k.HP.reactor_core(0.85),
           note='R289: faceted reactor, cooling rings and hot seams behind three courses of shade armour; about a quarter peeks through; the spine enters its hubs')

    # ---------------- weapons, by data.js slot ----------------
    # issue 618 (the Board's R224 pick): bulkier saddles, the concept's long hexagonal platforms: a wide sloped lower plinth
    # (1.7 long, 1.04 across, twice the sheet's footprint) under a stepped upper deck the turret stands on
    for i, (x, nm) in enumerate(((3.2, 'fore'), (-1.35, 'aft'))):
        sad = K.loft('E12_saddle%d' % (i + 1), [(x + 0.85, 0.2, 0.2, ZS - 0.06, ZS + 0.2, 0.08, 0.0), (x + 0.42, 0.52, 0.52, ZS - 0.1, ZS + 0.3, 0.17, 0.04),
                                                 (x - 0.42, 0.52, 0.52, ZS - 0.1, ZS + 0.3, 0.17, 0.04), (x - 0.85, 0.2, 0.2, ZS - 0.06, ZS + 0.2, 0.08, 0.0)],
                     'violet', plates=dict(PL, seed=80 + i, faces=[0, 1, 2, 3], size=(0.2, 0.35)))
        K.mass('Saddle, %s battery' % nm, sad, 'violet plate', note='the long hexagonal plinth the battery stands on')
        sad2 = K.loft('E12_saddle%d_deck' % (i + 1), [(x + 0.58, 0.24, 0.24, ZS + 0.22, ZS + 0.4, 0.06, 0.0), (x + 0.32, 0.38, 0.38, ZS + 0.22, ZS + 0.46, 0.09, 0.0),
                                                       (x - 0.32, 0.38, 0.38, ZS + 0.22, ZS + 0.46, 0.09, 0.0), (x - 0.58, 0.24, 0.24, ZS + 0.22, ZS + 0.4, 0.06, 0.0)],
                      'mauve', plates=dict(PL, seed=84 + i, faces=[0, 1, 2, 3], size=(0.16, 0.3)))
        K.mass('Saddle deck, %s battery' % nm, sad2, 'mauve plate', note='the stepped upper deck of the saddle, the turret on it')
        if not (K.variant == 'd_harvester_t' and i == 0):
            K.gun('T%d' % (i + 1), (x, 0.0, ZS + 0.46), 0, 4, barrels=2, cal=0.08, blen=1.3, size=0.86, slot='T', weapon='gauss', inv='main_guns',
                  variant=i, note='%s null cannon: twin rail pairs through a crescent shade, on its saddle' % nm)
    K.mark('saddles', 'pylon', ['web', 'plate', 'step'])
    if K.variant != 'd_harvester_t':
        K.spinal('A1', (5.3, 0.0, ZS), 1.05, r=0.24, collar_r=0.4, collar_len=0.45, block_len=0.36, block_r=0.33, slot='F', weapon='doom', inv='emitter',
                 note='the corona arc emitter on the spine head (a crown of electrode horns round a black shade disc), firing through the ring\'s bow gap')
        import bpy as _bpy
        for nm_, ob_, col_ in (('Emitter collars', 'A1_mount_mauve', 'mauve and violet'), ('Emitter shaft', 'A1_body_violet', 'violet and mauve'), ('Emitter block', 'A1_body_mauve', 'mauve')):
            K.mass(nm_, _bpy.data.objects[ob_], col_, note='a part of the kit projector, counted as its own mass')
    K.gun('G1', (-5.1, 0.0, 0.98), 0, 6, barrels=2, cal=0.055, blen=0.8, size=0.62, slot='T', weapon='gsentry', inv='sentry', variant=2,
          note='the null spire: a tall turning spire on the block roof, green sight slits, two needle rails through a shade fin at its head')

    # ---------------- engines: three side by side ----------------
    # issue 618, the Board's massing round: three big round nozzles stacked one over another (the concept's side view), each about
    # a third of the stern's height, filling the block's aft face and standing out 0.95 behind it
    for i, z in enumerate((0.77, 0.07, -0.63)):
        K.engine('E%d' % (i + 1), (-7.25, 0.0, z), 0.26, 0.62, bell=1.18, body_r=0.3, rings=2, nose='flat', inv='engines',
                 src='picture', note=('upper', 'centre', 'lower')[i] + ' engine of the stack')

    # ---------------- block fittings ----------------
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        for j, x in enumerate((-4.62, -4.88, -5.14)):
            K.lamp('L%d%s' % (j, sn), (x, side * 0.735, 0.565), (0, side, 0), inv='block_lights', note='green light panel on the block flank', up=(0, 0, 1))
        for j, x in enumerate((-3.22, -3.42)):
            hw = 0.42 + 0.26 * (-2.95 - x) / 0.75
            K.lamp('LN%d%s' % (j, sn), (x, side * (hw + 0.012), 0.12), (0.33, side * 0.94, 0), inv='block_lights', up=(0, 0, 1),
                   note='green light panel on the neck wedge (the concept\'s lit panel ahead of the block)')
        K.vent('V1' + sn, (-5.62, side * 0.81, -0.16), (0, side, 0), 0.34, 0.22, slats=4, inv='block_vents', note='heat slot panel on the block flank')
        K.hatch('H1' + sn, (-4.45, side * 0.2, 0.985), (0, 0, 1), 0.26, inv='block_hatches', note='hatch on the block roof')
        # issue 618 (R226): aft of the B-2 tear at the block's front (it was on it at 4.0); on the chamfers, normal to them
        K.thruster('Q1' + sn, (-4.3, side * 0.585, 0.72), (0, side * 0.7, 0.7), r=0.2, inv='thrusters', note='block roof chamfer, firing up and out over the ring')
        K.thruster('Q2' + sn, (-4.3, side * 0.6, -0.52), (0, side * 0.7, -0.7), r=0.2, inv='thrusters', note='block belly chamfer, firing down and out')

    # ---------------- colour zones ----------------
    K.colour('deep violet plate, violet-black shade (paint stage)', 7.25, -7.25, 'whole ship')
    K.colour('green-white corona line', 7.2, -5.6, 'every arc\'s outer rim')
    K.colour('core light', 1.8, 0.2, 'the caged core')
    K.colour('emitter green', 6.4, 6.2, 'the bow lens')

    # ---------- INSIDE ----------
    for nm_, z_ in (('block_lower', -0.3), ('block_upper', 0.38)):
        secs = []
        for x in (-4.0, -5.0, -5.95):
            hw = abs(K.surf(x, 1, z_)) - 0.25
            secs.append((x, hw, hw, z_ - 0.04, z_ + 0.04, 0, 0))
        K.loft('in_deck_' + nm_, secs, 'darkdeck', inside=True)
        K.inside.append(dict(kind='deck', name=nm_, z=z_, x=(-5.95, -4.0)))
    for i, x in enumerate((-3.4, -4.4, -5.3, -6.0)):
        s_ = _k.sec_at(HULL, x)
        K.loft('in_bh_F%d' % i, [(x + 0.05, s_[1] - 0.22, s_[2] - 0.22, s_[3] + 0.22, s_[4] - 0.22, s_[5], s_[6]), (x - 0.05, s_[1] - 0.22, s_[2] - 0.22, s_[3] + 0.22, s_[4] - 0.22, s_[5], s_[6])],
               'frame', inside=True)
        K.inside.append(dict(kind='bulkhead', name='F%d' % i, x=x))
    K.room('conduit_aft', 'machinery', -3.2, 0.0, -0.1, 0.1, ZS - 0.09, ZS + 0.09, note='the spine\'s power conduits from the core to the drives')
    K.room('conduit_fore', 'machinery', 2.0, 5.2, -0.1, 0.1, ZS - 0.09, ZS + 0.09, note='conduits to the emitter and the fore battery')
    # Leave the low corner of the B-2 tear clear without moving the cut or its machines.
    K.room('archive_vault', 'archive', -4.0, -3.4, -0.34, 0.34, -0.26, 0.4, note='the archive vault in the block\'s forward taper')
    K.room('dark_decks', 'darkdeck', -4.8, -4.05, -0.4, 0.4, 0.4, 0.6, note='dark decks: machine crew stations')
    K.room('sentry_magazine', 'magazine', -5.8, -4.85, -0.34, 0.34, 0.4, 0.6, note='under the null spire')
    K.room('engine_room', 'engroom', -6.0, -4.4, -0.44, 0.44, -0.45, 0.3, note='engine room and the three drives\' feeds')
    K.room('battery_feeds', 'magazine', 3.0, 3.4, -0.12, 0.12, ZS + 0.18, ZS + 0.38, note='the fore battery\'s feed under its saddle')
    K.inside.append(dict(kind='space', name='core', mat='ecore', x=(XC - 0.55, XC + 0.55), y=(-0.55, 0.55), z=(ZS - 0.55, ZS + 0.55),
                         note='the core of trapped light, caged in the open (hp_core)'))
    K.armour('ring arcs (outer walls and top plates)', 0.14, 'the shade: thickest on the outer wall')
    K.armour('stern block', 0.3, '')
    K.armour('spine', 0.12, 'thin; the ring shades it')
    K.break_line('B-1', XC, 'the spine parts at the core: the cage bursts, the fore spine and the bow arcs tear away (a ragged bite where the core goes)',
                 path=[(XC + 0.4, 0.95), (XC - 0.2, 0.5), (XC + 0.3, 0.0), (XC - 0.3, -0.45)])
    K.break_line('B-2', -3.6, 'the block tears from the spine at its taper, opening the archive vault and the engine room',
                 path=[(-3.4, 0.8), (-3.85, 0.3), (-3.45, -0.15), (-3.9, -0.6)])
    K.inside.append(dict(kind='note', name='insides', note='Eclipse breaks in layers (factions.md): the ring arcs peel away first, band by band, as their struts snap, their open bays spilling frames and machinery; then the bare spine parts at the core and the block tears away. Full interiors throughout (R215), hidden until a piece breaks.'))
    K.point('core', 'hp_core', (XC, 0, ZS))
    # four breach anchors on the shade arcs (Cruiser base 4, Eclipse +0): prow 1, mid 2, engine 1, alternating sides
    # (the FS-deathless ports above keep clear of these four angles: change both together)
    for i, (t, sec, side) in enumerate(((40.0, 'prow', 'port'), (-85.0, 'mid', 'stbd'), (95.0, 'mid', 'port'), (-135.0, 'eng', 'stbd'))):
        x, y = ring_pt(t, 0.3)
        K.point('breach', 'hp_breach_%d' % i, (x, y, zt + 0.01), side=side, section=sec, note='on a shade arc')
    for i, (x, y, z) in enumerate(((-4.3, 0.585, 0.72), (-4.3, -0.585, 0.72), (-4.3, 0.6, -0.52), (-4.3, -0.6, -0.52))):
        K.point('rcs', 'hp_rcs_%d' % i, (x, y, z), side='port' if y > 0 else 'stbd')
    # issue 618: the boarding origins the game contract needs (HARDPOINTS.md: one a side, mid hull): the centre arcs' outer
    # walls, where the reclaim swarms leave the open bays
    for i, t in enumerate((85.0, -85.0)):
        x, y = ring_pt(t, 0.0)
        K.point('board', 'hp_board_%d' % i, (x, y, ZR), side='port' if t > 0 else 'stbd')

    # ---------- changed from the picture (designer's decisions, R207) ----------
    K.change('Every arc has its own truss struts (eight)', 'R207: the picture leaves four of seven arcs floating; the centre arcs get two struts each, clear of the core cage, the stern arcs sit into the block')
    K.change('Eight arcs, the stern pair matched', 'the picture has one stern arc on the starboard side only; matched pairs (factions.md) unless a break is drawn on purpose')
    K.change('The spine slimmed to a rod (0.36 across); the block made compact and low (1.4 tall), its aft face carrying the three bells, standing out 0.95 behind it', 'the Board on the first sheet: the concept\'s spine is a thin rod carrying the fittings, and its three large dark bells are the stern\'s most prominent feature')
    K.change('Three engines stacked one over another, each about a third of the stern\'s height (issue 618, the Board\'s massing round)', 'the concept\'s side view stacks three big round nozzles filling the stern; the sheet\'s row of three read small, and the narrower block (below) cannot carry three across')
    K.change('Engines are eclipse rings, not flame', 'factions.md: "no flaming bells. An eclipse ring of pale light"')
    K.change('Arcs are real box sections, 0.42 deep', 'the side view draws the ring as a line; the beauty shows thick box sections with open bays, which carry frames and machinery')
    K.change('Weapons built from the lore, not the picture\'s generic turrets (R221)', 'Ryan: "their turrets look the same as hullbreakers"; the picture draws box turrets with round twin barrels. The null cannons are rail guns (slim round rail pairs with banded collars) firing through the slot of a thin arched crescent shade, the null spire a tall slim banded sentry spire with needle rails, all in the hull\'s curved, layered, banded language (pass 2: "super blocky"), the emitter a crown of electrode horns round the crest\'s black disc (tools/blender/kits/eclipse/README.md)')
    K.change('Weapons by data.js slot', 'd_harvester: gauss T twice on the spine saddles, doom F the bow emitter, gsentry T the null spire on the block roof (the picture\'s small green-lit turret)')
    K.change('Thrusters, hatches and heat panels added', 'a ship in space needs thrusters; the picture shows no underside')
    K.change('The stern block is a faceted box: chamfered long edges, a stepped neck face where the spine enters (green light panel on its wedge), then a short facet wedge to the full block (issue 618)',
             'the Board\'s R224 pick for the build: the sheet\'s rounded block tapered over 1.4 units and read as a cone at the aft camera; the concept\'s block is a chamfered box that steps down to the spine')
    K.change('The stern block narrowed in plan to 1.44 (was 3.0), its side height kept (issue 618, the Board\'s massing round)', 'judged against the whole concept: its stern pod is about a third of the ring\'s half-height across; the sheet\'s block was twice that')
    K.change('R289: faceted reactor with cooling bands and bright seams, mostly covered by eight ordered shade petals (issue 877)',
             'Ryan: the core looked like a basic green bulb; only about 25 percent should peek out behind armour. The gimbal frame, hubs, core position and insides stay as before; both E12 versions use this kit part')
    K.change('Bulkier saddles: a long hexagonal plinth 1.7 by 1.04 under a stepped upper deck (issue 618)', 'the Board\'s R224 pick for the build: the concept seats each battery on a broad stepped platform; the sheet\'s 1.5 by 0.84 oval pads read thin beside the arcs')
    K.change('The block thrusters sit on the roof and belly chamfers at 4.3 (were at 4.0)', 'R226: at 4.0 they sat on B-2, where the block tears from the spine; a machine rides whole with one piece')
    K.change('Two boarding origins on the centre arcs\' outer walls (issue 618)', 'the game contract needs one a side on the mid hull (HARDPOINTS.md); the reclaim swarms leave the open arc bays')
    K.change('The emitter\'s hard point is its lens, at the crest\'s centre (issue 618)', 'the horns\' meeting point ahead of it is open space, which the export check refuses as off the mesh; the arc leaves from the lens')
    K.open_item('The underside of the block and the ring is designed here; the picture shows no underside')
    # ---------- the fit report's fix column: every finding on the first full layout ----------
    K.fix('E1, E2, E3 bells inside the stern block', 'the block\'s aft face moved forward to 6.65 aft of the bow datum, so the bells stand clear of it')
    K.fix('S1p and S1s (fore struts) into the emitter\'s breech collar', 'the fore struts meet the arcs at 48 degrees and run straight across, clear of the collar')
    K.fix('S3p and S3s (aft centre struts) touching the core\'s hub collars', 'the struts moved to 103 degrees and the spine collar there moved aft, so the lugs clear the hubs')
    K.fix('Every strut\'s outer end hung in the arc\'s open bay, 0.2 to 0.3 above the floor flange (issue 2460, Ryan\'s Nov 30 playtest; the new STRUT test: 8 of 8)',
          'each strut end now lands in the floor flange\'s inner lip on the same plan line, its lug standing in for that bay\'s frame; S3 meets the arc at 101, its lug inside the arc\'s 104 end')
    K.fix('A1 (emitter) collar against the spine-head thrusters Q2p and Q2s', 'the spine-head thrusters removed; all four thrusters sit on the block\'s roof and belly edges')
    K.fix('Q1 and Q2 exhaust cones on the aft and fore arcs and on the fore struts', 'the thrusters fire up and out, and down and out, from the block edges, clear of every arc')


def build_turreted(K):
    from variant_parts import eclipse_arc_turret
    K.gun('A1', (3.2, 0.0, ZS + 0.46), 0, barrels=1, cal=0.24, size=0.86,
          slot='T', weapon='doom', inv='emitter', part=eclipse_arc_turret(),
          note='Turreted zenith only: the existing corona arc on a traverse foot on the fore saddle')
    K.change('Turreted zenith replaces the fore null cannon and fixed bow emitter with a turreted corona arc',
             'data.js d_harvester_t has gauss T, doom T and gsentry T; the aft cannon and stern spire stay')


VARIANTS = {'d_harvester_t': build_turreted}

