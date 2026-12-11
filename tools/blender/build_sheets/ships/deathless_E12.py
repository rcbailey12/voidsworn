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
SHEET = dict(version=6, round='ZC-H2 Split-Arch Magnetic Couplers (issue 3518)', date='2026-12-09', blend='issue-3518 (ZC-H2 split-arch magnetic couplers, base and turreted variant)',
             alt_cameras=dict(fwd='best ring overlap (forward of the starboard beam, high): the ring layout lines up, the bells cannot show'),
             before='First full layout', before_note='The first complete E12 layout, built with the Eclipse kit and run through the check before any fix.',
             during='While designing, the check also caught (and the design fixed): the sentry twin sweeping through the block roof thrusters (moved forward), a roof hatch on a '
                    'thruster, the block\'s green lights inside the stern arcs (raised), and the heat panels touching the outer engine housings (moved forward).' + ' ' + 'R221 weapon rebuild (this sheet): the new null cannons, null spire and corona arc emitter checked at zero on their first full run, with the new LANE test and the emitter\'s own firing lane.')

XC, AR, BR, WR = 0.97, 6.5, 4.07, 1.4    # the ring: centre x, outer semi-axes (along, across), radial depth
ZR, HR = 0.15, 0.42                      # the ring plane (on the spine's axis, issue 618: the core shows above and below it) and its depth
ZS = 0.15                                # the spine axis
# ZC-H2 Split-Arch Magnetic Couplers (Ryan's pick Dec 9 2026, issue #3510 / #3518):
# Replaces R207's eight industrial truss girders with eight sculpted split crescent arches
# (spine half-arch + crescent-flared ring inner-lip half-arch + opposing faceted lock-claw jaws
# bridged by parallel cold violet-white authored magnetic lock filaments), plus six outer ring
# arc-to-arc magnetic lock couplers (keeping the forward bow firing mouth completely open) and
# a sculpted central core equatorial gyro-band.
FRAME_GIVE = 6.2    # degrees: bay frames cleared where the crescent half-arch root grips the arc's inner floor lip
STRUTS = [('fore', 48.0, 48.0), ('centre', 77.0, 77.0), ('centre', 103.5, 98.0), ('aft', 131.0, 130.0)]
ARCS_T = [('fore', 15.0, 62.0), ('centre', 66.0, 104.0), ('aft', 108.0, 146.0), ('stern', 150.0, 168.0)]   # parametric angle, from the bow to port
RING_GAPS = [
    # (id_num, fore_arc, t_fore, aft_arc, t_aft, r_lo, r_hi)
    # Bow mouth (-15..+15) stays completely open; stern arcs seat directly into the stern block.
    # R3 stays on r 0.08..0.38 so every claw and filament sits cleanly aft of B-2 (-3.4..-3.9) on both sides.
    (1, 'fore', 62.0, 'centre', 66.0, 0.08, 0.44),
    (2, 'centre', 104.0, 'aft', 108.0, 0.08, 0.44),
    (3, 'aft', 146.0, 'stern', 150.0, 0.08, 0.38),
]
SPLIT_ARCH_GAP = 0.34   # world units: deliberate floating air gap between opposing lock-claw emitter faces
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

    hull = K.hull(HULL, 'shade2', shell=0.12, plates=dict(PL, seed=51, inv='spine_plates'))
    K.mass('Hull: the stern block and the aft spine', hull, 'deep violet plate', note='a faceted box, chamfered on every long edge, stepping down to the spine through a neck face (issue 618)')
    K.mass('Block roof step', K.loft('E12_roofstep', [(-3.95, 0.34, 0.34, 0.6, 0.92, 0.08, 0.0), (-4.2, 0.42, 0.42, 0.6, 0.98, 0.1, 0.0), (-5.75, 0.42, 0.42, 0.6, 0.98, 0.1, 0.0),
                                                     (-5.95, 0.34, 0.34, 0.6, 0.93, 0.08, 0.0)], 'shade2', plates=dict(PL, seed=53, faces=[0, 1, 2, 3], size=(0.2, 0.4))),
           'deep violet plate', note='a raised plate step on the block roof, the sentry on it')
    K.mass('Block flank cheeks', K.loft('E12_cheeks', [(-3.95, 0.72, 0.72, -0.26, 0.4, 0.08, 0.08), (-4.15, 0.78, 0.78, -0.3, 0.44, 0.08, 0.08), (-5.75, 0.8, 0.8, -0.3, 0.44, 0.08, 0.08)], 'shade2',
                                        plates=dict(PL, seed=54, faces=[6, 7, 0, 2, 3, 4], size=(0.2, 0.4))), 'deep violet plate', note='armour cheeks on the block flanks, the lights in them')
    K.mass('Block neck face', K.loft('E12_neckface', [(-2.9, 0.38, 0.38, -0.24, 0.47, 0.1, 0.08), (-3.05, 0.47, 0.47, -0.3, 0.52, 0.12, 0.1)], 'shade2',
                                     plates=dict(PL, seed=55, faces=[0, 1, 2, 7], size=(0.18, 0.3))), 'deep violet plate', note='the stepped neck face where the spine enters the block, the green light panel on it')
    K.mark('stern_block', 'tier', ['face', 'roof', 'opening'])
    fore = K.loft('E12_spine_fore', [(5.35, 0.17, 0.17, ZS - 0.15, ZS + 0.15, 0.05, 0.05), (4.9, 0.18, 0.18, ZS - 0.16, ZS + 0.16, 0.05, 0.05),
                                     (1.82, 0.18, 0.18, ZS - 0.16, ZS + 0.16, 0.05, 0.05)], 'shade2', plates=dict(PL, seed=52, inv='spine_plates'))
    K.mass('Spine, fore', fore, 'deep violet plate', note='the plated beam from the core to the emitter')
    # spine collars where fittings meet it (the steps)
    for i, x in enumerate((5.0, 2.25, -0.75, -1.95)):
        K.loft('E12_collar%d' % i, [(x + 0.1, 0.25, 0.25, ZS - 0.22, ZS + 0.22, 0.07, 0.07), (x - 0.1, 0.25, 0.25, ZS - 0.22, ZS + 0.22, 0.07, 0.07)], 'shade2')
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
            ob = K.loft_rings('E12_arc_%s_%s' % (nm, 'p' if side > 0 else 's'), rings, 'shade2',
                              plates=dict(PL, seed=60 + narc, faces=[6, 7, 0] if side > 0 else [0, 7, 6], size=(0.25, 0.5), inv='arc_plates'))
            # Match E15 Gatehouse's upper-armour value ladder at real geometric edges:
            # dusk violet on the top crown, deep satin violet on outer walls, near-black on the belly.
            crown_j, belly_j = (6, 0) if side > 0 else (0, 6)
            ob.data.materials.append(_k.mat('violet'))
            ob.data.materials.append(_k.mat('shade'))
            for fi, poly in enumerate(ob.data.polygons):
                if fi >= n * len(sec):
                    break
                fj = fi % len(sec)
                if fj == crown_j:
                    poly.material_index = 1
                elif fj == belly_j:
                    poly.material_index = 2
            # One smoked inspection bezel sits in the crown of each arc, away from the rim light.
            ob['eclipse_band_bezel'] = ((n // 2) * len(sec) + crown_j, .69 if side > 0 else .31)
            K.mass('Arc, %s %s' % (nm, 'port' if side > 0 else 'starboard'), ob, 'deep violet plate', note='box-section shade arc, the inner bay open')
            # the corona line along the outer rim (dimmed to E15's restrained violet rim level)
            K.strip('E12_corona_%s_%s' % (nm, 'p' if side > 0 else 's'), [(*ring_pt(t, 0.02), zt + 0.002) for t in ts], w=0.034, t=0.022)['corona_gain'] = 0.65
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

    # ---------------- Eclipse Sculptural 3D Trim & FS-deathless Viewbands (Issue #2916 R2) ----------------
    # Raises Eclipse trim to Sunward #2910's sculptural 3D craftsmanship bar on top of Gatehouse plating (#3374),
    # ZC-H2 split-arch magnetic couplers (#3518), and EW-1 teardrop weapon hoods (#3495), strictly R372 violet-only:
    #   1. Deeper beveled smoked-glass outer-wall viewbands with cantilevered brow hoods, angled mullions, hairline
    #      violet under-brow corona, and sleek recessed lozenge bay ports (clear of breach anchors)
    #   2. Sculpted segmented obsidian-violet dorsal crown ridges + outer rim curb bevels + faceted ring-tip end-caps
    #   3. Faceted satin dark-violet metallic (etrim) bevel rails and segmented step collars on Gatehouse seams & neck
    #   4. Signature Eclipse split-diamond faceted monolith stern dorsal crest vane + swept neck crest spine
    import importlib.util as _ilu, os as _os
    _sp = _ilu.spec_from_file_location('eclipse_identity', _os.path.join(_os.path.dirname(_os.path.abspath(_k.HP.__file__)), 'identity.py'))
    FS = _ilu.module_from_spec(_sp); _sp.loader.exec_module(FS)
    FS.ensure_materials()
    zg = zb + 0.175
    # Ports use the lens glow zone (part surface in baked export), so skip any port within 0.075 * LENGTH of a breach anchor.
    breach_slots = ((40.0, 'prow', 'port'), (-85.0, 'mid', 'stbd'), (95.0, 'mid', 'port'), (-135.0, 'eng', 'stbd'))
    breach_at = [Vector((*ring_pt(t, 0.3), zt + 0.01)) for t, _, _ in breach_slots]
    PORT_CLEAR = 0.075 * LENGTH
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        for nm, t0, t1 in ARCS_T:
            # Trim outer wall viewband cleanly clear of sculpted ring-tip end-caps at bow (15 deg) and stern (168 deg).
            vt0 = t0 + (2.5 if nm == 'fore' else 0.4)
            vt1 = t1 - (2.5 if nm == 'stern' else 0.4)
            n = max(4, int((vt1 - vt0) / 4.8))
            ts = [side * (vt0 + (vt1 - vt0) * i / n) for i in range(n + 1)]
            pts, nrms = [], []
            for t in ts:
                x, y = ring_pt(t, 0.0)
                a_, b_ = AR, BR
                nrms.append(tuple(Vector(((x - XC) / a_ ** 2, y / b_ ** 2, 0.0)).normalized()))
                pts.append((x, y, zg))
            ups = [(0.0, 0.0, 1.0)] * len(pts)
            tag = 'E12_fs_%s_%s' % (nm, sn)
            FS.glass_band(K, tag, pts, nrms, ups)
            FS.edge_light(K, tag + '_edge', pts, nrms, ups)
            # One sleek recessed architectural lozenge violet port centered inside each mullion bay
            mids = [tuple(Vector(a).lerp(Vector(b), 0.5)) for a, b in zip(pts, pts[1:])]
            mn = [tuple(Vector(a).lerp(Vector(b), 0.5).normalized()) for a, b in zip(nrms, nrms[1:])]
            mtang = [tuple((Vector(b) - Vector(a)).normalized()) for a, b in zip(pts, pts[1:])]
            keep = [k for k, m in enumerate(mids) if min((Vector(m) - b).length for b in breach_at) >= PORT_CLEAR]
            FS.ports(K, tag + '_port', [mids[k] for k in keep], [mn[k] for k in keep],
                     tangents=[mtang[k] for k in keep], ups=[(0.0, 0.0, 1.0)] * len(keep))

            # Sculpted obsidian-violet dorsal crown spine ridge + outer rim bevel rail framing the Gatehouse crown plates
            FS.crown_ridge(K, 'E12_trim_crown_%s_%s' % (nm, sn), ring_pt, side, t0, t1, zt,
                           segments=3 if nm != 'stern' else 2,
                           pad_deg=2.6 if nm in ('fore', 'stern') else 1.4)
            FS.outer_rim_bevel(K, 'E12_trim_rim_%s_%s' % (nm, sn), ring_pt, side, t0, t1, zt,
                               pad_lo=2.8 if nm == 'fore' else 2.2,
                               pad_hi=2.8 if nm == 'stern' else 2.2)
        # Matching faceted obsidian-violet + metallic collar end-caps on the bow mouth tips and stern docking tips
        FS.ring_tip_cap(K, 'E12_trim_cap_bow_%s' % sn, ring_pt, side, 15.0, 17.6, zb, zt, extend_deg=1.35)
        FS.ring_tip_cap(K, 'E12_trim_cap_stern_%s' % sn, ring_pt, side, 166.8, 164.4, zb, zt,
                        extend_deg=0.55, r_inner=0.34, lift_scale=0.36)

    # Faceted metallic step collars, Gatehouse seam bevel rails, and signature Eclipse stern & neck dorsal crest vanes
    def _hull_sec(x_):
        s_ = _k.sec_at(HULL, x_)
        return tuple(s_[1:7])

    _neck_secs = [(-2.9, 0.38, 0.38, -0.24, 0.47, 0.1, 0.08), (-3.05, 0.47, 0.47, -0.3, 0.52, 0.12, 0.1)]

    def _neck_sec(x_):
        s_ = _k.sec_at(_neck_secs, x_)
        return tuple(s_[1:7])

    FS.step_collar(K, 'E12_trim_collar_neck', -2.975, 0.082, _neck_sec, proud=0.044, sink=0.036)
    FS.step_collar(K, 'E12_trim_collar_waist', -3.76, 0.086, _hull_sec, proud=0.046, sink=0.038)
    FS.step_collar(K, 'E12_trim_collar_aft', -5.94, 0.084, _hull_sec, proud=0.042, sink=0.036)
    for i, x_c in enumerate((5.0, 2.25, -0.75, -1.95)):
        FS.spine_collar_trim(K, 'E12_trim_spcollar_%d' % i, x_c)

    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        # Roofstep cornice bevel rail framing the upper Gatehouse deck (outboard of H1 hatches and G1 turret)
        r_pts = [(-4.02, side * 0.34, 0.90), (-4.22, side * 0.40, 0.955), (-5.73, side * 0.40, 0.955), (-5.88, side * 0.34, 0.91)]
        r_nrm = [(0.0, side * 0.65, 0.76)] * len(r_pts)
        r_up = [(0.0, -side * 0.76, 0.65)] * len(r_pts)
        FS.seam_bevel_rail(K, 'E12_trim_bevel_roof_%s' % sn, r_pts, r_nrm, r_up, w=0.036, t=0.024, sink=0.024)
        # Main stern-block upper flank chamfer bevel rail (aft of Q1 thruster)
        u_pts = [(-4.60, side * 0.60, 0.72), (-5.82, side * 0.60, 0.72)]
        FS.seam_bevel_rail(K, 'E12_trim_bevel_upper_%s' % sn, u_pts,
                           [(0.0, side * 0.707, 0.707)] * 2, [(0.0, -side * 0.707, 0.707)] * 2,
                           w=0.042, t=0.026, sink=0.026)
        # Cheek armor upper seam bevel rail (tucked cleanly beneath L0..2 flank lights at z >= 0.389)
        cu_pts = [(-4.02, side * 0.75, 0.345), (-4.18, side * 0.785, 0.345), (-5.72, side * 0.80, 0.345)]
        FS.seam_bevel_rail(K, 'E12_trim_bevel_cheeku_%s' % sn, cu_pts,
                           [(0.0, side, 0.0)] * 3, [(0.0, 0.0, 1.0)] * 3, w=0.030, t=0.022, sink=0.024)
        # Cheek armor lower chamfer seam bevel rail (stopping cleanly ahead of V1 flank vent at x <= -5.45)
        cl_pts = [(-4.02, side * 0.695, -0.225), (-4.18, side * 0.74, -0.26), (-5.36, side * 0.755, -0.26)]
        FS.seam_bevel_rail(K, 'E12_trim_bevel_cheekl_%s' % sn, cl_pts,
                           [(0.0, side * 0.707, -0.707)] * 3, [(0.0, side * 0.707, 0.707)] * 3, w=0.032, t=0.022, sink=0.032)
        # Hexagonal turret saddle plinth flank bevel rails (strictly below T1/T2 turret sweep z >= 0.49)
        for si, sx in enumerate((3.2, -1.35)):
            s_pts = [
                (sx + 0.76, side * 0.25, ZS + 0.13),
                (sx + 0.42, side * 0.505, ZS + 0.15),
                (sx - 0.42, side * 0.505, ZS + 0.15),
                (sx - 0.76, side * 0.25, ZS + 0.13),
            ]
            s_nrm = [
                (0.55, side * 0.76, 0.34),
                (0.18, side * 0.90, 0.40),
                (-0.18, side * 0.90, 0.40),
                (-0.55, side * 0.76, 0.34),
            ]
            s_up = [(0.0, 0.0, 1.0)] * 4
            FS.seam_bevel_rail(K, 'E12_trim_bevel_sad%d_%s' % (si + 1, sn), s_pts, s_nrm, s_up, w=0.032, t=0.022, sink=0.024)

    # Signature Eclipse split-diamond faceted monolith dorsal crest vane (aft of G1, clear of 30 deg firing cone)
    # plus low-profile swept faceted neck crest spine bridging the neck collar into the roofstep prow.
    FS.stern_crest_monolith(K, 'E12_trim_crest_stern', x_fore=-5.64, x_aft=-6.24, z_sink=0.72, z_deck=0.95, z_peak=1.54)
    FS.neck_crest_spine(K, 'E12_trim_crest_neck', _hull_sec, x_fore=-3.06, x_aft=-3.96, z_max=1.01)

    K.mark('fs_glass', 'belt', ['band', 'plate'], fid='fs_glass')
    K.mark('fs_ports', 'lamp', ['housing', 'lens'], fid='fs_ports')

    # ---------------- ZC-H2 Split-Arch Magnetic Couplers (Ryan's pick Dec 9 2026, issue #3510 / #3518) ----------------
    # Replaces R207's eight industrial truss girders with eight sculpted satin dark violet-obsidian split crescent arches
    # (spine half-arch + flared crescent ring inner-lip half-arch + opposing faceted lock-claw jaws), bridged across a
    # deliberate floating air gap by three parallel cold violet-white authored magnetic lock filaments. Also adds six
    # matching outer ring arc-to-arc magnetic lock couplers across the side/aft segment gaps (keeping the forward bow
    # firing mouth completely open) and a sculpted dark-violet equatorial collar with restrained violet-white gyro-band
    # hugging the central armoured reactor core.
    def spine_y(x):
        if x > 1.8:
            return 0.18
        return abs(K.surf(x, 1, ZS))

    def _apply_gatehouse_ladder(ob):
        """Match Gatehouse value ladder on machined hull lofts: violet top crown, shade2 flanks, shade belly."""
        ob.data.materials.append(_k.mat('violet'))
        ob.data.materials.append(_k.mat('shade'))
        ob.data.update()
        for poly in ob.data.polygons:
            if poly.normal.z > 0.65:
                poly.material_index = 1
            elif poly.normal.z < -0.65:
                poly.material_index = 2

    def _arch_ring(centre, side_v, up_v, hw, hh_bot, hh_top, rib_hw=0.055, rib_h=0.022):
        """12-point stepped-crown arch section: raised chamfered dorsal spine rib flanked by bevelled crescent wings."""
        rw = min(rib_hw, hw * 0.46)
        rt = min(rw * 0.42, rib_h * 0.8)
        sh = hh_top - rib_h
        ct = min(hw * 0.28, max(0.014, sh * 0.45))
        cb = min(hw * 0.38, hh_bot * 0.58)
        pts = [
            (hw, sh - ct),
            (hw - ct, sh),
            (rw + rt, sh),
            (rw, hh_top),
            (-rw, hh_top),
            (-rw - rt, sh),
            (-hw + ct, sh),
            (-hw, sh - ct),
            (-hw, -hh_bot + cb),
            (-hw + cb, -hh_bot),
            (hw - cb, -hh_bot),
            (hw, -hh_bot + cb),
        ]
        return [centre + side_v * s_ + up_v * z_ for s_, z_ in pts]

    def _oct_ring(centre, tangent, side_v, up_v, hw, hh_bot, hh_top, ch_t=None, ch_b=None):
        """Chamfered 8-point section ring perpendicular to tangent."""
        ct = min(hw * 0.45, hh_top * 0.65) if ch_t is None else min(ch_t, hw * 0.45, hh_top * 0.8)
        cb = min(hw * 0.45, hh_bot * 0.65) if ch_b is None else min(ch_b, hw * 0.45, hh_bot * 0.8)
        pts = [
            (hw, hh_top - ct), (hw - ct, hh_top), (-hw + ct, hh_top), (-hw, hh_top - ct),
            (-hw, -hh_bot + cb), (-hw + cb, -hh_bot), (hw - cb, -hh_bot), (hw, -hh_bot + cb),
        ]
        return [centre + side_v * s_ + up_v * z_ for s_, z_ in pts]

    def _segmented_filament(a, b, r, segs=4, sides=6):
        """Authored closed hexagonal filament prism subdivided axially into segs so breakup seams split it cleanly."""
        a, b = Vector(a), Vector(b)
        d = b - a
        L = d.length
        ax = d.normalized()
        up = Vector((0, 0, 1))
        if abs(ax.dot(up)) > 0.9:
            up = Vector((1, 0, 0))
        u = ax.cross(up).normalized()
        v = u.cross(ax).normalized()
        V, F = [], []
        for s_i in range(segs + 1):
            p = a + ax * (L * s_i / segs)
            for k_ in range(sides):
                ang = 2.0 * math.pi * k_ / sides + math.pi / sides
                V.append(tuple(p + (u * math.cos(ang) + v * math.sin(ang)) * r))
        for s_i in range(segs):
            for k_ in range(sides):
                i0 = s_i * sides + k_
                i1 = s_i * sides + (k_ + 1) % sides
                F.append((i0, i1, i1 + sides, i0 + sides))
        F.append(tuple(range(sides))[::-1])
        o_end = segs * sides
        F.append(tuple(range(o_end, o_end + sides)))
        return V, F

    def _merge_vfs(vfs):
        V, F = [], []
        for vv, ff in vfs:
            o = len(V)
            V.extend(vv)
            F.extend(tuple(idx + o for idx in f) for f in ff)
        return V, F

    def _claw_jaws(name, origin, axis_out, side_v, up_v, hw, hh_bot, hh_top, jaw_len=0.075, embed=0.055):
        """Sculpted faceted dark-violet obsidian lock-claw housing with twin side prongs and recessed emitter throat."""
        # Twin angled cheek prongs framing the parallel magnetic lock filaments on +/- side_v
        parts = []
        for sgn in (1.0, -1.0):
            rings = []
            # Embedded root inside arch head -> outer faceted claw tip tapering inward toward gap
            for u_, s_off, s_hw, h_b, h_t in (
                (-embed, sgn * hw * 0.72, hw * 0.34, hh_bot * 0.96, hh_top * 0.96),
                (0.00,   sgn * hw * 0.80, hw * 0.32, hh_bot * 1.04, hh_top * 1.04),
                (jaw_len * 0.55, sgn * hw * 0.76, hw * 0.24, hh_bot * 0.84, hh_top * 0.84),
                (jaw_len, sgn * hw * 0.66, hw * 0.14, hh_bot * 0.46, hh_top * 0.46),
            ):
                c = origin + axis_out * u_ + side_v * s_off
                rings.append(_oct_ring(c, axis_out, side_v, up_v, s_hw, h_b, h_t, ch_t=s_hw * 0.35, ch_b=s_hw * 0.35))
            # Build closed loft for this prong
            vv = [tuple(q) for r_ in rings for q in r_]
            nv = len(rings[0])
            ff = []
            for ri in range(len(rings) - 1):
                for j_ in range(nv):
                    a0, b0 = ri * nv + j_, ri * nv + (j_ + 1) % nv
                    ff.append((a0, b0, b0 + nv, a0 + nv))
            ff.append(tuple(range(nv))[::-1])
            o_ = (len(rings) - 1) * nv
            ff.append(tuple(range(o_, o_ + nv)))
            parts.append((vv, ff))
        # Central faceted emitter bar recessed slightly behind the cheek prongs, where the filaments seat.
        # Back cap offset by +0.012 from -embed so no coplanar fringe exists against the cheek prongs.
        bar_rings = []
        for u_, s_hw, h_b, h_t in (
            (-embed + 0.012, hw * 0.72, hh_bot * 0.74, hh_top * 0.74),
            (jaw_len * 0.28, hw * 0.62, hh_bot * 0.58, hh_top * 0.58),
        ):
            c = origin + axis_out * u_
            bar_rings.append(_oct_ring(c, axis_out, side_v, up_v, s_hw, h_b, h_t, ch_t=h_t * 0.35, ch_b=h_b * 0.35))
        vv = [tuple(q) for r_ in bar_rings for q in r_]
        nv = len(bar_rings[0])
        ff = [(j_, (j_ + 1) % nv, (j_ + 1) % nv + nv, j_ + nv) for j_ in range(nv)]
        ff.append(tuple(range(nv))[::-1])
        ff.append(tuple(range(nv, 2 * nv)))
        parts.append((vv, ff))
        V, F = _merge_vfs(parts)
        ob = K._obj(name, V, F, 'shade2', grp='hull')
        _apply_gatehouse_ladder(ob)
        # Assign gunv to the central recessed emitter bar (last part)
        ob.data.materials.append(_k.mat('gunv'))
        bar_face_start = len(F) - len(ff)
        for fi in range(bar_face_start, len(F)):
            ob.data.polygons[fi].material_index = 3
        return ob

    arc_bounds = {nm: (t0, t1) for nm, t0, t1 in ARCS_T}
    K._zc_h2_couplers = []

    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        for i, (nm, t_sp, t_arc) in enumerate(STRUTS):
            fid = 'S%d%s' % (i + 1, sn)
            xs, _ys = ring_pt(side * t_sp, 0.96)
            xa, ya = ring_pt(side * t_arc, 0.96)
            # Spine anchor embedded 0.07 inside spine hull; ring anchor embedded into arc floor flange at r=0.92..1.00
            p_spine = Vector((xs, side * (spine_y(xs) - 0.07), ZS))
            p_arc = Vector((xa, ya, zb + tp * 0.5))
            span_v = p_arc - p_spine
            L = span_v.length
            dir_v = span_v.normalized()
            up_v = Vector((0.0, 0.0, 1.0))
            side_v = up_v.cross(dir_v).normalized()
            # Ensure side_v points roughly +X (bowward) for clean symmetric left/right math
            if side_v.x < 0:
                side_v = -side_v
            up_ortho = dir_v.cross(side_v).normalized()
            if up_ortho.z < 0:
                up_ortho = -up_ortho

            # Deliberate split-arch air gap centered at 45% of span (generous sweeping crescent buttress on ring side)
            u_mid = 0.45
            u_gap0 = u_mid - (SPLIT_ARCH_GAP * 0.5) / L
            u_gap1 = u_mid + (SPLIT_ARCH_GAP * 0.5) / L

            def arch_z(u_):
                return p_spine.z * (1.0 - u_) + p_arc.z * u_ + 0.042 * math.sin(math.pi * u_)

            def arch_pt(u_):
                q = p_spine.lerp(p_arc, u_)
                q.z = arch_z(u_)
                return q

            # 1) Spine half-arch: sculpted collar flare at spine -> sleek tapering satin dark-violet arm -> faceted claw head
            in_steps = 10
            in_rings = []
            for k_ in range(in_steps + 1):
                s_ = k_ / in_steps
                u_ = s_ * u_gap0
                c = arch_pt(u_)
                # Concave flare at spine root (hw 0.155 -> 0.095 neck -> stepped 0.165 lock-claw collar head)
                root_flare = 0.060 * ((1.0 - s_) ** 2.5)
                head_flare = 0.070 * (max(0.0, (s_ - 0.68) / 0.32) ** 1.45)
                cuff_bump = 0.016 if 0.82 <= s_ <= 0.94 else 0.0
                hw = 0.095 + root_flare + head_flare + cuff_bump
                hh_top = 0.082 + 0.038 * ((1.0 - s_) ** 2.2) + 0.024 * (max(0.0, (s_ - 0.68) / 0.32) ** 1.4) + cuff_bump * 0.6
                hh_bot = 0.072 + 0.032 * ((1.0 - s_) ** 2.2) + 0.020 * (max(0.0, (s_ - 0.68) / 0.32) ** 1.4) + cuff_bump * 0.5
                in_rings.append(_arch_ring(c, side_v, up_ortho, hw, hh_bot, hh_top, rib_hw=0.052, rib_h=0.022))
            arch_in_name = 'E12_arch_in_%s' % fid
            ob_in = K.loft_rings(arch_in_name, in_rings, 'shade2', grp='hull')
            _apply_gatehouse_ladder(ob_in)

            tip_in = arch_pt(u_gap0)
            claw_in_name = 'E12_claw_in_%s' % fid
            _claw_jaws(claw_in_name, tip_in, dir_v, side_v, up_ortho, hw=0.165, hh_bot=0.092, hh_top=0.104, jaw_len=0.084)

            # 2) Outer ring half-arch: wide concave-swept crescent buttress hugging the curved arc inner floor lip
            t0_a, t1_a = arc_bounds[nm]
            dt_max = min(7.6, t_arc - (t0_a + 1.3), (t1_a - 1.3) - t_arc)
            out_steps = 12
            out_rings = []
            for k_ in range(out_steps + 1):
                s_ = k_ / out_steps   # 0 at lock-claw head (u_gap1), 1 at deep ring floor root (u=1.025)
                u_ = u_gap1 + (1.025 - u_gap1) * s_
                c = arch_pt(min(u_, 1.0))
                if u_ > 1.0:
                    # Embed smoothly 0.06 into the solid arc floor plate (r=0.92..1.00, clear of r=0.80 pipe)
                    c = Vector((*ring_pt(side * t_arc, 0.915), zb + tp * 0.5))
                # Sweeping concave crescent buttress curve toward the ring lip
                crescent = s_ ** 2.25
                head_flare = 0.070 * (max(0.0, (0.30 - s_) / 0.30) ** 1.45)
                cuff_bump = 0.016 if 0.06 <= s_ <= 0.16 else 0.0
                # Blend from straight lock-claw section to arc-conforming curved crescent wings at the ring lip
                dt_now = dt_max * crescent
                if dt_now > 0.25:
                    r_now = 1.02 - 0.105 * (s_ ** 1.4)
                    r_now = max(0.915, min(1.0, r_now)) if s_ > 0.72 else 1.0
                    p_lo = Vector((*ring_pt(side * (t_arc - dt_now), r_now), c.z))
                    p_hi = Vector((*ring_pt(side * (t_arc + dt_now), r_now), c.z))
                    wing_vec = p_hi - p_lo
                    hw = max(0.095 + head_flare + cuff_bump, wing_vec.length * 0.5)
                    # Blend centre slightly toward true chord midpoint of the curved arc lip
                    chord_mid = (p_lo + p_hi) * 0.5
                    c = c.lerp(chord_mid, crescent * 0.75)
                    local_side = wing_vec.normalized()
                    if local_side.dot(side_v) < 0:
                        local_side = -local_side
                else:
                    hw = 0.095 + head_flare + cuff_bump
                    local_side = side_v
                # Height steps cleanly into the arc floor flange at the root (zb .. zb+tp+0.062) so zero metal hangs in air
                hh_bot = 0.072 + 0.020 * (max(0.0, (0.30 - s_) / 0.30) ** 1.4) + cuff_bump * 0.5
                hh_top = 0.082 + 0.024 * (max(0.0, (0.30 - s_) / 0.30) ** 1.4) + 0.026 * (s_ ** 1.7) + cuff_bump * 0.6
                if s_ > 0.78:
                    # Clamp belly tightly to arc floor zb so the crescent seats flush on the floor lip
                    t_lip = (s_ - 0.78) / 0.22
                    z_bot = (c.z - hh_bot) * (1.0 - t_lip) + (zb + 0.002) * t_lip
                    z_top = (c.z + hh_top) * (1.0 - t_lip) + (zb + tp + 0.062) * t_lip
                    c.z = 0.5 * (z_bot + z_top)
                    hh_bot = c.z - z_bot
                    hh_top = z_top - c.z
                rib_w = 0.052 + 0.048 * (s_ ** 1.6)
                out_rings.append(_arch_ring(c, local_side, up_ortho, hw, hh_bot, hh_top, rib_hw=rib_w, rib_h=0.024))
            arch_out_name = 'E12_arch_out_%s' % fid
            ob_out = K.loft_rings(arch_out_name, out_rings, 'shade2', grp='hull')
            _apply_gatehouse_ladder(ob_out)

            tip_out = arch_pt(u_gap1)
            claw_out_name = 'E12_claw_out_%s' % fid
            _claw_jaws(claw_out_name, tip_out, -dir_v, side_v, up_ortho, hw=0.165, hh_bot=0.092, hh_top=0.104, jaw_len=0.084)

            # 3) Three tight, parallel, razor-crisp cold violet-white authored magnetic lock filaments seated directly into both emitter bars
            fil_a = tip_in - dir_v * 0.008
            fil_b = tip_out + dir_v * 0.008
            fil_parts = []
            for f_off, f_z, f_rad in ((0.0, 0.012, 0.0115), (0.068, -0.004, 0.0095), (-0.068, -0.004, 0.0095)):
                off = side_v * f_off + up_ortho * f_z
                fil_parts.append(_segmented_filament(fil_a + off, fil_b + off, f_rad, segs=4, sides=6))
            V_f, F_f = _merge_vfs(fil_parts)
            fil_name = '%s_filament' % fid
            ob_fil = K._obj(fil_name, V_f, F_f, 'corona', grp=fid, role='mount')
            ob_fil['corona_gain'] = 0.95
            ob_fil['part_kind'] = 'strut'
            ob_fil['machine'] = 0
            K.features.append(dict(
                id=fid, kind='strut',
                what='ZC-H2 split-arch magnetic lock coupler, %.2f gap' % SPLIT_ARCH_GAP,
                count=1, pos=tuple(fil_a), end=tuple(fil_b), aim=None,
                src='designed',
                note='split crescent arch (%s + %s) with opposing lock-claws and 3 parallel violet-white filaments to %s %s arc' % (
                    arch_in_name, arch_out_name, nm, 'port' if side > 0 else 'starboard'),
                inv=['struts'],
            ))
            K.built.append(dict(id=fid, kind='strut', inv=['struts'], shaped=True, detailed=True,
                                subs=['arch_in', 'arch_out', 'claw', 'filament']))
            K._zc_h2_couplers.append(dict(
                id=fid, kind='split_arch', side=sn, arc=nm,
                arch_in=arch_in_name, arch_out=arch_out_name,
                claw_in=claw_in_name, claw_out=claw_out_name,
                filament=fil_name,
                spine_host='E12_spine_fore' if xs > 1.0 else 'deathless_E12_hull',
                arc_host='E12_arc_%s_%s' % (nm, sn),
                gap_a=tuple(tip_in), gap_b=tuple(tip_out),
                fil_a=tuple(fil_a), fil_b=tuple(fil_b),
            ))

    # ---------------- Outer Ring Arc-to-Arc Magnetic Lock Couplers (bow mouth stays completely open) ----------------
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        for g_num, nm_a, t_a, nm_b, t_b, r_lo, r_hi in RING_GAPS:
            fid = 'R%d%s' % (g_num, sn)
            r_mid = 0.5 * (r_lo + r_hi)
            z_mid = 0.5 * (zb + zt) + 0.03
            p_fore = Vector((*ring_pt(side * t_a, r_mid), z_mid))
            p_aft = Vector((*ring_pt(side * t_b, r_mid), z_mid))
            gap_dir = (p_aft - p_fore).normalized()
            # Radial vector across the ring crown from outer rim (r_lo) toward inner crown (r_hi)
            p_out = Vector((*ring_pt(side * (0.5 * (t_a + t_b)), r_lo), z_mid))
            p_inn = Vector((*ring_pt(side * (0.5 * (t_a + t_b)), r_hi), z_mid))
            rad_v = (p_inn - p_out)
            rad_span = rad_v.length
            rad_v.normalize()
            up_v = Vector((0.0, 0.0, 1.0))
            # Orthogonalize rad_v against gap_dir so claws sit cleanly square across the gap
            rad_v = (rad_v - gap_dir * rad_v.dot(gap_dir)).normalized()
            up_ortho = gap_dir.cross(rad_v).normalized()
            if up_ortho.z < 0:
                up_ortho = -up_ortho

            claw_hw = rad_span * 0.50
            hh_top = (zt - z_mid) + 0.010
            hh_bot = (z_mid - (zb + 0.05))

            claw_f_name = 'E12_ringclaw_%s_fore' % fid
            claw_a_name = 'E12_ringclaw_%s_aft' % fid
            _claw_jaws(claw_f_name, p_fore, gap_dir, rad_v, up_ortho, hw=claw_hw, hh_bot=hh_bot, hh_top=hh_top, jaw_len=0.088, embed=0.075)
            _claw_jaws(claw_a_name, p_aft, -gap_dir, rad_v, up_ortho, hw=claw_hw, hh_bot=hh_bot, hh_top=hh_top, jaw_len=0.088, embed=0.075)

            # Three parallel razor-crisp cold violet-white magnetic lock filaments seated directly into both arc-to-arc emitter bars
            fil_a = p_fore - gap_dir * 0.008
            fil_b = p_aft + gap_dir * 0.008
            fil_parts = []
            spread = claw_hw * 0.42
            for f_off, f_z, f_rad in ((0.0, 0.025, 0.013), (spread, 0.010, 0.0105), (-spread, 0.010, 0.0105)):
                off = rad_v * f_off + up_ortho * f_z
                fil_parts.append(_segmented_filament(fil_a + off, fil_b + off, f_rad, segs=4, sides=6))
            V_rf, F_rf = _merge_vfs(fil_parts)
            fil_name = '%s_filament' % fid
            ob_rf = K._obj(fil_name, V_rf, F_rf, 'corona', grp=fid, role='mount')
            ob_rf['corona_gain'] = 0.95
            ob_rf['part_kind'] = 'strut'
            ob_rf['machine'] = 0
            K.features.append(dict(
                id=fid, kind='strut',
                what='ZC-H2 outer ring arc-to-arc magnetic lock coupler',
                count=1, pos=tuple(fil_a), end=tuple(fil_b), aim=None,
                src='designed',
                note='opposing lock-claws and 3 parallel violet-white filaments locking %s to %s %s arc' % (
                    nm_a, nm_b, 'port' if side > 0 else 'starboard'),
                inv=['arcs'],
            ))
            K._zc_h2_couplers.append(dict(
                id=fid, kind='ring_gap', side=sn, arc_a=nm_a, arc_b=nm_b,
                claw_in=claw_f_name, claw_out=claw_a_name,
                filament=fil_name,
                host_a='E12_arc_%s_%s' % (nm_a, sn),
                host_b='E12_arc_%s_%s' % (nm_b, sn),
                fil_a=tuple(fil_a), fil_b=tuple(fil_b),
            ))

    # ---------------- the core, caged at the ring's centre ----------------
    K.core('C1', (XC, 0.0, ZS), 0.85, inv='core', part=_k.HP.reactor_core(0.85),
           note='R289: faceted reactor, cooling rings and hot seams behind three courses of shade armour; about a quarter peeks through; the spine enters its hubs')
    if 'C1_reactor_ecore' in K.coll.objects:
        K.coll.objects['C1_reactor_ecore']['core_gain'] = 0.65
    if 'C1_body_corona' in K.coll.objects:
        K.coll.objects['C1_body_corona']['corona_gain'] = 0.65

    # Central core equatorial gyro-band (ZC-H2 concept): crisp sculpted dark-violet obsidian collar hugging
    # the equatorial gimbal ring (x = XC) with a restrained cold violet-white authored equatorial band,
    # keeping R289's armoured core petals intact and clear of the core hub collars.
    from mathutils import Matrix as _Mat
    core_xf = _Mat.Translation((XC, 0.0, ZS))
    gyro_profile = [
        (-0.072, 0.802), (-0.072, 0.884), (-0.052, 0.904), (-0.025, 0.904),
        (-0.021, 0.888), (0.021, 0.888), (0.025, 0.904), (0.052, 0.904),
        (0.072, 0.884), (0.072, 0.802),
    ]
    gc_v, gc_f = _k.HP.moved(_k.HP.revolve(gyro_profile, 36, closed=True), core_xf)
    ob_gc = K._obj('E12_core_gyro_collar', gc_v, gc_f, 'shade2', grp='C1', role='body')
    ob_gc['part_kind'] = 'core'
    ob_gc['machine'] = 0
    _apply_gatehouse_ladder(ob_gc)
    band_profile = [(-0.020, 0.885), (-0.020, 0.916), (0.020, 0.916), (0.020, 0.885)]
    gb_v, gb_f = _k.HP.moved(_k.HP.revolve(band_profile, 36, closed=True), core_xf)
    ob_gb = K._obj('E12_core_gyro_band', gb_v, gb_f, 'corona', grp='C1', role='body')
    ob_gb['part_kind'] = 'core'
    ob_gb['machine'] = 0
    ob_gb['corona_gain'] = 0.85

    # ---------------- weapons, by data.js slot ----------------
    # issue 618 (the Board's R224 pick): bulkier saddles, the concept's long hexagonal platforms: a wide sloped lower plinth
    # (1.7 long, 1.04 across, twice the sheet's footprint) under a stepped upper deck the turret stands on
    for i, (x, nm) in enumerate(((3.2, 'fore'), (-1.35, 'aft'))):
        sad = K.loft('E12_saddle%d' % (i + 1), [(x + 0.85, 0.2, 0.2, ZS - 0.06, ZS + 0.2, 0.08, 0.0), (x + 0.42, 0.52, 0.52, ZS - 0.1, ZS + 0.3, 0.17, 0.04),
                                                 (x - 0.42, 0.52, 0.52, ZS - 0.1, ZS + 0.3, 0.17, 0.04), (x - 0.85, 0.2, 0.2, ZS - 0.06, ZS + 0.2, 0.08, 0.0)],
                     'shade2', plates=dict(PL, seed=80 + i, faces=[0, 1, 2, 3], size=(0.2, 0.35)))
        K.mass('Saddle, %s battery' % nm, sad, 'deep violet plate', note='the long hexagonal plinth the battery stands on')
        sad2 = K.loft('E12_saddle%d_deck' % (i + 1), [(x + 0.58, 0.24, 0.24, ZS + 0.22, ZS + 0.4, 0.06, 0.0), (x + 0.32, 0.38, 0.38, ZS + 0.22, ZS + 0.46, 0.09, 0.0),
                                                       (x - 0.32, 0.38, 0.38, ZS + 0.22, ZS + 0.46, 0.09, 0.0), (x - 0.58, 0.24, 0.24, ZS + 0.22, ZS + 0.4, 0.06, 0.0)],
                      'shade2', plates=dict(PL, seed=84 + i, faces=[0, 1, 2, 3], size=(0.16, 0.3)))
        K.mass('Saddle deck, %s battery' % nm, sad2, 'deep violet plate', note='the stepped upper deck of the saddle, the turret on it')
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
    K.colour('cold violet-white corona line and magnetic lock filaments', 7.2, -5.6, 'arc outer rims, split-arch couplers, ring lock gaps and core gyro-band')
    K.colour('core light', 1.8, 0.2, 'the caged core')
    K.colour('emitter corona', 6.4, 6.2, 'the bow lens')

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
    for i, (t, sec, side) in enumerate(breach_slots):
        x, y = ring_pt(t, 0.3)
        K.point('breach', 'hp_breach_%d' % i, (x, y, zt + 0.01), side=side, section=sec, note='on a shade arc')
    K.rcs_from_thrusters()
    # issue 618: the boarding origins the game contract needs (HARDPOINTS.md: one a side, mid hull): the centre arcs' outer
    # walls, where the reclaim swarms leave the open bays
    for i, t in enumerate((85.0, -85.0)):
        x, y = ring_pt(t, 0.0)
        K.point('board', 'hp_board_%d' % i, (x, y, ZR), side='port' if t > 0 else 'stbd')

    # ---------- changed from the picture (designer's decisions, R207) ----------
    K.change('Eclipse sculptural 3D trim pilot (issue 2916 R2, Sunward #2910 craftsmanship bar, 100% faceted obsidian-violet)',
             'sculpted segmented obsidian-violet dorsal crown ridges and outer rim curb bevels on all 8 crescent arcs, faceted bow/stern ring-tip end-caps, deeper beveled smoked-glass outer-wall viewbands with cantilevered brow hoods, angled geometric mullions, hairline violet under-brow corona and recessed lozenge bay ports, machined satin dark-violet metallic (etrim) bevel rails and segmented step collars along Gatehouse seams and neck transitions, and a signature split-diamond faceted monolith stern dorsal crest vane plus swept neck crest spine')
    K.change('ZC-H2 Split-Arch Magnetic Couplers replace R207 industrial truss girders (issue 3510 / 3518, Ryan Dec 9 2026)',
             'eight sculpted satin dark violet-obsidian split crescent arches (spine root + crescent-flared arc inner-lip root + opposing faceted lock-claw jaws bridged across a 0.30 air gap by three parallel cold violet-white authored filaments), six matching outer ring arc-to-arc magnetic lock couplers (forward bow firing mouth kept completely open), and a sculpted central core equatorial gyro-band')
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

