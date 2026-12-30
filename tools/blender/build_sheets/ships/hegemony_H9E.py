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
# Issue 3807 run 2: the spine is an armoured canyon between two raised ridges (the Iron Mandate's, IM5), not a jacket on the
# deck. The four old hoop stations become three low bridge decks flush with the ridge tops: a fourth crowded the plant.
BRIDGES = (4.40, 1.10, -2.40)
BRIDGE_LEN = 0.50
RIDGE = 1.15  # the ridge decks (and the closed stern deck), one flat datum
CANYON_FLOOR = 0.40
CANYON_LEDGE = 0.78  # the step halfway up each wall
CANYON_CF = 0.60  # half width of the canyon floor
CANYON_CM = 0.74  # half width at the ledge's outer edge (the upper wall); the lip chamfer opens it to 0.81
CANYON_AFT = -3.95  # the stern deck's fore face closes the canyon
SHELL = 0.15
BH_CANYON_TOP = CANYON_FLOOR - SHELL - 0.04  # interior bulkheads stop under the canyon floor's inner face
BORE_ROOT = 6.30  # the accelerator's rear (issue 3807): the I1 emitter's back seats on the feed manifold here
BORE_Z = 0.72
TRENCH = dict(w=1.30, h=0.70)  # the emitter trench mouth in the bow face, Cordon's 1.1 by 0.6 at cruiser scale
BOW_FACE = BOW - 0.065  # the bow face; the mouth's trim frame stands proud to the bow
# Issue 3955 (Ryan Dec 14: "it just looks like there's a little blue cap at the top of the ship"): no separate bow block. The
# hull and its two ridges run on at the one RIDGE datum to the blunt bow face (IM5's bowframe, hegemony_IM5.py 310 to 363), and
# the canyon runs straight into the ion trench: between FUNNEL_AFT and BORE_ROOT its stepped walls close in to the trench's
# straight lined walls, so the open canyon and the open-roofed accelerator are one channel through the prow.
FUNNEL_AFT = 5.95
TRENCH_NOTCH = ((0.0, CANYON_FLOOR), (TRENCH['w'] / 2, CANYON_FLOOR), (TRENCH['w'] / 2, 0.62), (TRENCH['w'] / 2, 0.86),
                (TRENCH['w'] / 2, RIDGE - 0.07), (TRENCH['w'] / 2 + 0.07, RIDGE))  # the canyon notch's points, in the trench
INTERIOR_FWD = 6.08  # the bow's interior decks stop here, under the canyon floor and aft of the accelerator
MANIFOLD = (6.00, BORE_ROOT - 0.01)  # the accelerator's feed manifold on the canyon floor (its fore face under the emitter's back)
CB1_X = 5.42  # the forward capacitor bank's centre: its bus bars run on into the manifold

# Station, half beam, deck, belly: the lower hull envelope (interior decks and frames read it; the hull's top is RIDGE).
# Issue 3955: the prow stations carry the ridges on to the bow face, wide enough for a ridge deck beside the trench's lip.
KEYS = (
    (BOW_FACE, 1.22, 0.29, -0.50),
    (6.63, 1.32, 0.29, -0.57),
    (6.29, 1.42, 0.35, -0.69),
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


def keys(x):
    for a, b in zip(KEYS, KEYS[1:]):
        if a[0] >= x >= b[0]:
            t = (a[0] - x) / (a[0] - b[0])
            return tuple(p + (q - p) * t for p, q in zip(a[1:], b[1:]))
    return (KEYS[0] if x > KEYS[0][0] else KEYS[-1])[1:]


def section(x):
    """half beam, deck (the ridge tops), belly"""
    w, _, b = keys(x)
    return w, RIDGE, b


def in_canyon(x):
    return x >= CANYON_AFT


def notch(x):
    """the canyon's port half-profile at x: the floor, the lower wall, the ledge, the upper wall, the lip. Forward of FUNNEL_AFT
    the ledge turns into the wall and the walls close in to the trench's (TRENCH_NOTCH), reached at BORE_ROOT (issue 3955)"""
    lip = CANYON_CM + 0.07
    canyon = ((0, CANYON_FLOOR), (CANYON_CF, CANYON_FLOOR), (CANYON_CF, CANYON_LEDGE), (CANYON_CM, CANYON_LEDGE),
              (CANYON_CM, RIDGE - 0.07), (lip, RIDGE))
    t = max(0.0, min(1.0, (x - FUNNEL_AFT) / (BORE_ROOT - FUNNEL_AFT)))
    return [(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t) for a, b in zip(canyon, TRENCH_NOTCH)]


def ring(x):
    """The hull section. In the canyon (port half from the floor's centre outward): the floor, the lower wall, the ledge, the
    upper wall, the lip chamfer, the ridge deck, the deck-edge chamfer, the flank, the chine chamfer, the belly; in the prow the
    canyon's notch becomes the trench's (notch). Aft of it the closed stern section with the deck at the ridge datum. Ring
    edges: canyon 5/14 ridge decks, 6/8/11/13 chamfers, 9/10 belly, 0 to 3 and 16 to 19 the canyon; closed 0/9 deck, 1/3/6/8
    chamfers, 4/5 belly."""
    w, d, b = section(x)
    outer = [(w - 0.32, d), (w, d - 0.28), (w, b + 0.32), (w - 0.35, b)]
    if in_canyon(x):
        half = [*notch(x), *outer, (0, b)]
    else:
        half = [(0, d), *outer, (0, b)]
    return [(x, y, z) for y, z in half + [(-y, z) for y, z in reversed(half[1:-1])]]


def wind_offset(loop, d):
    """offset a (y, z) section loop outward by d from its winding, so the canyon walls move the right way"""
    import kit
    return kit.HP.load_identity()._offset_loop_2d(loop, d, winding_outward=True)


def loft_closed(K, name, rings, m, grp='hull'):
    """a solid through section rings, its ends capped by real triangles (the canyon section is concave; IM5's loft_closed)"""
    from mathutils import Vector
    from mathutils.geometry import tessellate_polygon
    n = len(rings[0])
    V = [tuple(v) for r in rings for v in r]
    F = []
    for i in range(len(rings) - 1):
        for j in range(n):
            a, b = i * n + j, i * n + (j + 1) % n
            F.append((a, b, b + n, a + n))
    for k, r in ((0, rings[0]), (len(rings) - 1, rings[-1])):
        o = k * n
        for t in tessellate_polygon([[Vector((0.0, v[1], v[2])) for v in r]]):
            t = tuple(o + q for q in t)
            a_, b_, c_ = (Vector(V[q]) for q in t)
            if ((b_ - a_).cross(c_ - a_).x < 0) == (k == 0):
                t = t[::-1]
            F.append(t)
    return K._obj(name, V, F, m, grp=grp)


def stations(hi, lo):
    """Keep the authored corners when subdividing the surface for strips and panels."""
    return sorted({hi, lo, *(row[0] for row in KEYS if lo < row[0] < hi)}, reverse=True)


def bow(K, HP):
    """Issue 3955: the blunt armoured bow face round a recessed emitter trench, the Cordon (H8), Dominion (H10) and Iron
    Mandate (IM5) family bow (R183 (1), factions.md), now part of the hull: the two ridges and the flanks run on to the bow
    face at the one RIDGE datum (IM5's bowframe), and the open canyon runs straight into the open-roofed trench, whose
    accelerator seats on a feed manifold that the forward capacitor bank and the power trunks plug into. Never a protruding
    barrel, never a separate block on the nose."""
    from ships.hegemony_H10 import ion_trench

    tw, th, tz = TRENCH['w'] / 2, TRENCH['h'] / 2, BORE_Z
    face = BOW_FACE
    bottom = KEYS[0][3]
    # The muzzle's lintel: a short bridge across the trench's mouth, its top flush with the ridge decks (never above them),
    # so the bow face frames the mouth as on Cordon and Dominion while the roof stays open behind it.
    lintel = K.box('H9E_bow_lintel', face - 0.12, face, -tw - 0.06, tw + 0.06, tz + th, RIDGE, 'hgrey', ch=0.01, grp='hull')
    K.mass('Bow face round the ion trench', lintel, 'pale plate',
           note='the hull\'s own blunt bow face (the ridges and flanks run to it); this lintel bridges the trench mouth flush with the ridge decks, the roof open behind it')
    K.mark('bow_face', 'hull', ['facet', 'step', 'chamfer'])

    # The bow face's armour: machined plates round the trench mouth and a trim frame on the mouth
    # (the Cordon pattern at cruiser scale). The frame's face is the ship's bow. Below the mouth
    # (Neon's run 1 look: no blank proud slabs) two recessed intake grilles in flush seamed panels.
    for k, (y0, y1, z0, z1) in enumerate((
            (-tw - 0.08, tw + 0.08, tz - th - 0.30, tz - th - 0.045),
            (tw + 0.045, tw + 0.25, tz - th + 0.02, tz + th - 0.02),
            (-tw - 0.25, -tw - 0.045, tz - th + 0.02, tz + th - 0.02))):
        K.box(f'H9E_bowplate_{k}', face - 0.02, face + 0.05, y0, y1, z0, z1, 'hpanel', ch=0.015, grp='hull')
    ID = HP.load_identity()
    zc = (bottom + 0.10 + tz - th - 0.34) / 2
    seams = {'hgrey': ([], []), 'hpanel': ([], [])}
    for side in (1, -1):
        ID.recessed_louver_bank(K, 'H9E_bow_grille_%s' % ('p' if side > 0 else 's'), (face, side * 0.34, zc),
                                (0.0, 1.0, 0.0), (1.0, 0.0, 0.0), 0.48, 0.20, slats=6, depth=0.040, sink=0.024,
                                slat_deg=32.0, spine=False, scale=1.0)
        # issue 3955: the prow is the hull's full width now, so the face's cheeks outside the mouth's side plates carry
        # flush seamed plates too (Neon's run 1 look: no blank face)
        w_face = KEYS[0][1]
        cheeks = ((tw + 0.29, w_face - 0.07, 0.36, 0.80), (tw + 0.29, w_face - 0.07, -0.12, 0.32), (0.68, w_face - 0.10, -0.40, -0.16))
        for k, (y0, y1, z0, z1) in enumerate(((0.05, 0.63, zc + 0.15, tz - th - 0.34), (0.05, 0.63, bottom + 0.10, zc - 0.15), *cheeks)):
            ya, yb = sorted((side * y0, side * y1))
            mat = 'hpanel' if k % 2 else 'hgrey'
            v, f = HP.panel_slab([(face, ya, z0), (face, yb, z0), (face, yb, z1), (face, ya, z1)], (1, 0, 0), 0.016, sink=0.012)
            o = len(seams[mat][0])
            seams[mat][0].extend(v)
            seams[mat][1].extend(tuple(o + i for i in q) for q in f)
    for mat, (v, f) in seams.items():
        K._obj(f'H9E_bow_seamplates_{mat}', v, f, mat, grp='hull')
    K.box('H9E_bowtrim_t', face, BOW, -tw - 0.04, tw + 0.04, tz + th, tz + th + 0.04, 'htrim', grp='hull')
    K.box('H9E_bowtrim_b', face, BOW, -tw - 0.04, tw + 0.04, tz - th - 0.04, tz - th, 'htrim', grp='hull')
    for side in (1, -1):
        y0, y1 = (tw, tw + 0.04) if side > 0 else (-tw - 0.04, -tw)
        K.box('H9E_bowtrim_' + ('p' if side > 0 else 's'), face, BOW, y0, y1, tz - th, tz + th, 'htrim', grp='hull')

    # The accelerator's feed manifold: the trench's back is open to the canyon, so the emitter seats on a machined manifold
    # on the canyon floor; the capacitor bank's bus bars and the two power trunks run into its aft face (IM5 item 4: the
    # canyon's plant feeds the cannon). A trim collar and a blue charge strip read it as the cannon's breech from above.
    m0, m1 = MANIFOLD
    K.box('H9E_ion_manifold', m0, m1, -0.55, 0.55, CANYON_FLOOR - 0.02, tz + 0.26, 'hgrey2', ch=0.05, grp='hull')
    K.box('H9E_ion_manifold_collar', m0 + 0.07, m0 + 0.12, -0.57, 0.57, CANYON_FLOOR - 0.02, tz + 0.28, 'htrim', ch=0.02, grp='hull')
    K.strip('H9E_ion_manifold_charge', [(m0 - 0.004, 0.30, tz + 0.15), (m0 - 0.004, -0.30, tz + 0.15)],
            w=0.035, t=0.012, normals=[(-1, 0, 0)] * 2, m='hblue', grp='hull')
    for k, y in enumerate((0.094, -0.094)):
        # the bank's own bus bars (capbank: rod at 0.18 of its width, at its cap height) carried on from its fore terminal
        # block's face (CB1_X + 0.485) into the manifold
        K.cyl(f'H9E_ion_busbar_{k}', (CB1_X + 0.487, y, CANYON_FLOOR + 0.295), (m0 + 0.06, y, CANYON_FLOOR + 0.295), 0.035,
              'hmetal', n=6, grp='hull')
    K.fitting('IM1', 'ion accelerator feed manifold', ((m0 + m1) / 2, 0, CANYON_FLOOR),
              note='the emitter\'s seat at the canyon\'s fore end: the capacitor bus bars and power trunks enter its aft face')

    # The family accelerator (R287, R289): lined walls, nested capacitor rings, the broad blue
    # emitter lens at the back, an inner glow and a muzzle lip, with I1 on the one F slot.
    ion_trench(K, (BORE_ROOT, 0.0, tz), BOW_FACE - BORE_ROOT, TRENCH['w'], TRENCH['h'], coils=4, r=0.29, open_roof=True)


LEDGE_ENDS = []  # where the coolant lines dive into the ledges: the ledge plates leave room for their collars


def canyon(K, HP):
    """Issue 3807 run 2: the Iron Mandate's spine (IM5 items 2 to 4) at cruiser scale. Three low bridge decks across the
    canyon, tops flush with the ridges; the canyon plant on its floor and ledges, each machine whole in one module, the
    trunks and lines coupled short of every module band and bridge."""
    import kit
    from mathutils import Vector
    top = RIDGE
    bot = CANYON_LEDGE - 0.02
    span = CANYON_CM + 0.06  # the bridge ends bed into the upper walls, under the lip chamfer
    for i, xc in enumerate(BRIDGES, 1):
        x0, x1 = xc - BRIDGE_LEN / 2, xc + BRIDGE_LEN / 2
        sec = [(x1, top), (x0, top), (x0, top - 0.16), (x0 + 0.12, bot), (x1 - 0.12, bot), (x1, top - 0.16)]
        ob = K.loft_rings(f'H9E_bridge_{i}', [[(x, y, z) for x, z in sec] for y in (span, -span)], 'hgrey', grp='hull')
        K.mass(f'Bridge deck {i}', ob, 'pale plate',
               note='a low armoured bridge across the canyon, its top flush with the ridge decks (never above them), its underside chamfered')
        for sg in (1, -1):
            xf = x1 if sg > 0 else x0
            K.box(f'H9E_bridgetrim_{i}{"f" if sg > 0 else "a"}', xf - (0.015 if sg > 0 else 0.03), xf + (0.03 if sg > 0 else 0.015),
                  -span + 0.03, span - 0.03, top - 0.11, top - 0.065, 'htrim', grp='hull')
            K.strip(f'H9E_bridgeblue_{i}{"f" if sg > 0 else "a"}', [(xf, span - 0.08, top - 0.14), (xf, -span + 0.08, top - 0.14)],
                    w=0.035, t=0.014, normals=[(sg, 0, 0)] * 2, m='hblue', grp='hull')
        for k, y in enumerate((0.30, -0.30)):
            K.box(f'H9E_bridgegirder_{i}{k}', x0 + 0.14, x1 - 0.14, y - 0.06, y + 0.06, bot - 0.08, bot + 0.01, 'hgrey2', grp='hull')
        # flush top plates in the hull's two-size register, engraved seams between them
        tops = {'hgrey': ([], []), 'hpanel': ([], [])}
        nx, ny = 2, 4
        for a in range(nx):
            for b in range(ny):
                xa = x0 + 0.03 + (BRIDGE_LEN - 0.06) * a / nx + 0.012
                xb = x0 + 0.03 + (BRIDGE_LEN - 0.06) * (a + 1) / nx - 0.012
                ya = -span + 0.06 + (2 * span - 0.12) * b / ny + 0.012
                yb = -span + 0.06 + (2 * span - 0.12) * (b + 1) / ny - 0.012
                mat = 'hpanel' if (a + b) % 3 == 1 else 'hgrey'
                v, f = HP.panel_slab([(xa, ya, top), (xb, ya, top), (xb, yb, top), (xa, yb, top)], (0, 0, 1),
                                     0.02 if mat == 'hgrey' else 0.014, sink=0.012)
                o = len(tops[mat][0])
                tops[mat][0].extend(v)
                tops[mat][1].extend(tuple(o + q for q in face) for face in f)
        for mat, (v, f) in tops.items():
            K._obj(f'H9E_bridge_{i}_plates_{mat}', v, f, mat, grp='hull')
        K.fitting(f'B{i}', 'low bridge deck', (xc, 0, top), note='flush with the ridge tops, a crossing corridor inside')

    # The plant (IM5 item 4): the ion cannon's two capacitor banks forward feeding the trench, the reactor's heat exchanger
    # midships, armoured power trunks along the floor, coolant lines on the ledges.
    def organ(fid, part, x, what, kind, note, inv):
        K.organ(fid, part, (x, 0.0, CANYON_FLOOR), (0, 0, 1), fwd=(1, 0, 0), inv=inv, what=what, kind=kind, note=note)
    organ('CB1', HP.capbank(3, 1.05, 0.52, 0.30), CB1_X, 'capacitor bank (3 cells)', 'capbank',
          'the ion cannon\'s charge bank behind the accelerator: three identical cells, its bus bars run on into the feed manifold', 'capbanks')
    organ('CB2', HP.capbank(3, 0.95, 0.52, 0.30), 2.75, 'capacitor bank (3 cells)', 'capbank',
          'the ion cannon\'s second charge bank, between the forward bridges, on the power trunks', 'capbanks')
    organ('HX1', HP.exchanger(0.85, 0.52, 0.48, 7), -0.70, 'heat exchanger', 'exchanger',
          'the reactor\'s coolant exchanger: its heat leaves the hull in the open canyon', 'exchangers')

    def dive(pts, floor_a, floor_b=None):
        # each end bends down through a 45 degree knee into the deck (IM5, issue 2460: no run ends in mid-air)
        (xa, y, za), (xb, _, zb) = pts[0], pts[-1]
        s_ = 1.0 if xa > xb else -1.0
        fb = floor_a if floor_b is None else floor_b
        k = min(za - floor_a, zb - fb) * 0.5
        return [(xa, y, floor_a - 0.02), (xa, y, za - k), (xa - s_ * k, y, za),
                (xb + s_ * k, y, zb), (xb, y, zb - k), (xb, y, fb - 0.02)]

    bands = [j for j in JOINTS if in_canyon(j)]
    # Issue 3955: the trunks run forward to the accelerator's feed manifold and dive into the floor at its aft face, so the
    # power visibly reaches the cannon; the floor lights stop short of the manifold, the ledge lines where the ledge turns.
    ends = [MANIFOLD[0] - 0.07] + sorted(bands, reverse=True) + [CANYON_AFT + 0.15]
    k = 0
    for a, b in zip(ends, ends[1:]):
        xa, xb = (a - 0.24 if a in bands else a), (b + 0.24 if b in bands else b)
        if xa - xb < 0.6:
            continue
        for side in (1, -1):
            K.pipe('PT%d%s' % (k, 'p' if side > 0 else 's'),
                   dive([(xa, side * 0.44, CANYON_FLOOR + 0.12), (xb, side * 0.44, CANYON_FLOOR + 0.12)], CANYON_FLOOR),
                   r=0.06, sunk=True, inv='trunks',
                   note='armoured power trunk: the reactor\'s power forward to the ion cannon, coupled at each module band')
            K.features[-1]['what'] = 'power trunk, %.1f long' % (xa - xb)
        k += 1
    stops = sorted([(j - 0.24, j + 0.24) for j in bands] + [(xc - BRIDGE_LEN / 2 - 0.10, xc + BRIDGE_LEN / 2 + 0.10) for xc in BRIDGES])
    runs, x_ = [], CANYON_AFT + 0.15
    for a, b in stops:
        if a > x_ + 0.5:
            runs.append((x_, a))
        x_ = max(x_, b)
    if FUNNEL_AFT - 0.12 > x_ + 0.5:
        runs.append((x_, FUNNEL_AFT - 0.12))
    zl = CANYON_LEDGE + 0.11
    LEDGE_ENDS[:] = [x for run in runs for x in run]
    for k, (a, b) in enumerate(runs):
        for side in (1, -1):
            K.pipe('CL%d%s' % (k, 'p' if side > 0 else 's'),
                   dive([(b, side * 0.63, zl), (a, side * 0.63, zl)], CANYON_LEDGE),
                   r=0.03, sunk=True, inv='coolant_lines',
                   note='coolant line on the canyon ledge: the exchanger\'s loop out to the ridges\' plant rooms')
            K.features[-1]['what'] = 'coolant line, %.1f long' % (b - a)
    # implant-blue floor lights along the foot of each wall (the canyon's glow from above, IM5's blue-lit spine),
    # broken at the module bands like the flank lines
    for k, (a, b) in enumerate(zip([MANIFOLD[0] - 0.04] + ends[1:], ends[1:])):
        xa, xb = (a - 0.20 if a in bands else a), (b + 0.20 if b in bands else b + 0.05)
        for side in (1, -1):
            K.strip('H9E_canyonblue_%d%s' % (k, 'p' if side > 0 else 's'),
                    [(xa, side * (CANYON_CF - 0.035), CANYON_FLOOR - 0.004), (xb, side * (CANYON_CF - 0.035), CANYON_FLOOR - 0.004)],
                    w=0.04, t=0.016, normals=[(0, 0, 1)] * 2, m='hblue', grp='hull')
    # the engine room's control windows on the stern deck's fore face, overlooking the canyon
    for k, y in enumerate((0.26, -0.26)):
        K.slit('WC%d' % (k + 1), (CANYON_AFT + 0.012, y, (CANYON_LEDGE + RIDGE) / 2 - 0.02), (1, 0, 0), 0.30, 0.10,
               inv='windows', note='a control window of the engine room, overlooking the canyon')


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


def check_gunship(K):
    # variants.build calls this after the sheet. T3 must exist before finish_shell lays its plates.
    if any(p['kind'] == 'bay' for p in K.points):
        raise ValueError('Vector has no hangar')
    if [f['id'] for f in K.fitdata if f.get('slot') == 'T' and f['kind'] == 'gun'] != ['T1', 'T2', 'T3']:
        raise ValueError('Vector needs three plasma lances in slot order')


VARIANTS = {'h_vanguard_g': check_gunship}


def fittings(K, HP):
    gunship = K.variant == 'h_vanguard_g'
    for i, y in enumerate((1.92, -1.92), 1):
        x = 2.43
        deck = section(x)[1]
        K.cyl(f'H9E_lance_seat_{i}', (x, y, deck - 0.02), (x, y, deck + 0.20), 0.55,
              'hgrey2', r1=0.51, n=8, grp='hull')
        K.gun(f'T{i}', (x, y, deck + 0.325), 0, barrels=2, cal=0.085, blen=0.49,
              size=0.72, slot='T', weapon='turbo', inv='lance', note='one of the rules-listed Plasma lances')
    if gunship:
        # Same sleeve and supported ring as the forward pair. Give the plates a real keep-out.
        x = -5.36
        deck = section(x)[1]
        K.cyl('H9E_lance_seat_3', (x, 0, deck - 0.06), (x, 0, deck + 0.20), 0.55,
              'hgrey2', r1=0.51, n=8, grp='hull')
        K.gun('T3', (x, 0, deck + 0.325), 0, barrels=2, cal=0.085, blen=0.49,
              size=0.72, slot='T', weapon='turbo', inv='lance', note='Vector aft Plasma lance')
    # The rectangular exhaust check tests each opening against its own rim.
    for i, y in enumerate((1.50, 0.50, -0.50, -1.50), 1):
        K.engine(f'E{i}', (STERN + 0.02, y, -0.02), 0.30, 0.70, bell=1.0, body_r=0.40,
                 kw=dict(w=0.74, h=0.62), inv='engines', note='rectangular blue-white nozzle in the transom row')
    x = -5.36
    K.organ('A1', HP.antenna(0.15, L=1.05, t=0.22), (x, 1.405 if gunship else 0, section(x)[1]), (0, 0, 1),
            kind='antenna', inv='sensor_fin', what='one low sensor fin')
    for side, tag in ((1, 'p'), (-1, 's')):
        if not gunship:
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
        # Module bands go round the whole section, the canyon included (IM5 item 10).
        loop = [(y, z) for _, y, z in ring(x)]
        for j, (lo, hi) in enumerate(((x - 0.13, x - 0.036), (x + 0.036, x + 0.13))):
            tube(K, f'H9E_band_{i}_{j}', lo, hi, wind_offset(loop, 0.066), wind_offset(loop, -0.09), 'htrim')
        tube(K, f'H9E_bandseam_{i}', x - 0.038, x + 0.038,
             wind_offset(loop, 0.026), wind_offset(loop, -0.044), 'hgrey2')
    edges = (7.20, *JOINTS, TRANSOM)  # issue 3955: the forward light runs on along the prow's flank to near the bow face
    for i, (hi, lo) in enumerate(zip(edges, edges[1:]), 1):
        for side in (1, -1):
            if i == 3:
                # Reserve the same service break on Vector's sealed flanks.
                flank_light(K, '3a', side, hi - 0.145, -4.74)
                flank_light(K, '3b', side, -6.00, lo + 0.23)
            else:
                flank_light(K, i, side, hi - (0.25 if i == 1 else 0.145), lo + 0.145)
    span = CANYON_CM + 0.09

    def keep(p, radius):
        # Reserve the trench and the funnel into it (its liners and the feed manifold sit there), the bridges and every
        # kit mount before laying plate courses.
        bridge = p.z > CANYON_LEDGE - 0.12 and abs(p.y) < span and any(
            abs(p.x - xc) < BRIDGE_LEN / 2 + 0.04 for xc in BRIDGES)
        collar = (abs(abs(p.y) - 0.63) < 0.09 and abs(p.z - CANYON_LEDGE) < 0.06
                  and any(abs(p.x - x) < 0.10 + radius * 0.6 for x in LEDGE_ENDS))
        gutter = CANYON_AFT < p.x < FUNNEL_AFT and CANYON_CF - 0.09 < abs(p.y) < CANYON_CF + 0.01 and p.z < CANYON_FLOOR + 0.04
        trench = p.x > FUNNEL_AFT - 0.06 and abs(p.y) < CANYON_CM + 0.10 and p.z < RIDGE - 0.03
        lintel = p.x > BOW_FACE - 0.16 and abs(p.y) < TRENCH['w'] / 2 + 0.10
        return (trench or lintel or bridge or collar or gutter
                or any((p - c).length < r + radius * 0.6 for c, r in K.keepouts))

    canyon_groups = (('deck', (5, 14)), ('flank', (6, 8, 11, 13)), ('belly', (9, 10)),
                     ('canyon', (0, 1, 2, 3, 16, 17, 18, 19)))
    closed_groups = (('deck', (0, 9)), ('flank', (1, 3, 6, 8)), ('belly', (4, 5)))
    segments = (('1', BOW_FACE, JOINTS[0], 0.03, 0.15, canyon_groups),
                ('2', JOINTS[0], JOINTS[1], 0.15, 0.15, canyon_groups),
                ('3a', JOINTS[1], CANYON_AFT, 0.15, 0.02, canyon_groups),
                ('3b', CANYON_AFT - 0.001, TRANSOM, 0.02, 0.15, closed_groups))
    for tag_m, hi, lo, pad_hi, pad_lo, groups in segments:
        a, b = hi - pad_hi, lo + pad_lo
        steps = max(1, int((a - b) / 0.45))
        grid = set(stations(a, b))
        grid.update(a - j * (a - b) / steps for j in range(1, steps))
        grid.update(x for x in (FUNNEL_AFT, BORE_ROOT) if b < x < a)   # the funnel's ends: the plates follow the loft's corners
        rings = [ring(x) for x in sorted(grid, reverse=True)]
        for tag, faces in groups:
            # R540/R551: the H7 and H8 register, with milled service slots whose dark
            # floors and return walls are cut into the plate, never a decal; the canyon walls too.
            floors = {}
            acc, _ = HP.module_panels(rings, faces, pv=0.32, keep=keep, unit=0.74,
                                      floor_faces=floors, line_returns=True)
            for material, (verts, faces_) in acc.items():
                if verts:
                    ob = K._obj(f'H9E_{tag}_{tag_m}_panels_{material}', verts, faces_, material, grp='hull',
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
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        # Saddle deck-edge chine rails (broken at JOINTS and clear of T1/T2 turrets & H3 hatches).
        ID.chamfer_rail(
            K, 'H9E_fs_rail_deck_%s' % sn, TRANSOM + 0.36, BOW_FACE - 0.14, list(JOINTS),
            [(2.43, 0.96), (5.30, 0.32)],
            lambda x, s=side: surf_deck(x, s * (section(x)[0] - 0.32 - 0.075)),
            step=0.22, w=0.115, h=0.042, sink=0.026, inlay=True, saddles=True,
            saddle_pitch=1.08, band_clear=0.20, min_run=0.36,
            cap_max=0.088, saddle_len=0.068, stud_r=0.0115, saddle_min_len=0.40,
        )
        # Upper flank bevel rails (clear of T1/T2 overhang, Q thrusters, and Dp/Ds drone bay doors).
        ID.chamfer_rail(
            K, 'H9E_fs_rail_flank_%s' % sn, TRANSOM + 0.36, BOW_FACE - 0.16, list(JOINTS),
            [(2.43, 0.90), (5.93, 0.38), (-5.37, 0.68)],
            lambda x, s=side: surf_bevel(x, s, upper=True, frac=0.58)[:2],
            step=0.22, w=0.095, h=0.036, sink=0.024, inlay=True, saddles=True,
            saddle_pitch=1.10, band_clear=0.20, min_run=0.34,
            cap_max=0.075, saddle_len=0.058, stud_r=0.010, saddle_min_len=0.38,
        )
        # Lower flank chine rails.
        ID.chamfer_rail(
            K, 'H9E_fs_rail_chine_%s' % sn, TRANSOM + 0.36, BOW_FACE - 0.16, list(JOINTS), [],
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
        if side < 0 or K.variant != 'h_vanguard_g':  # Vector uses the port recess for its sensor.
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
            K, 'H9E_fs_collar_%d' % i, jx, lp, clamp_indices=(6, 14, 9, 11), winding_outward=True,
            # Leave the first joint's projected port breach at x=0.623 clear.
            crown_out=0.096, base_in=0.048, strap=(0.042, 0.062 if i == 0 else 0.122), lip=(0.030, 0.048),
            bevel_x=0.012, clamp_x=0.138, clamp_w=0.092, clamp_out=0.020, clamp_in=0.010,
            stud_r=0.015, stud_h=0.013,
        )

    # 3b. Machined transom shoulder collar (strictly inside hull x extents).
    ID.shoulder_collar(
        K, 'H9E_fs_shoulder_stern', TRANSOM + 0.04, TRANSOM + 0.16,
        [(y, z) for _, y, z in ring(TRANSOM + 0.04)], [(y, z) for _, y, z in ring(TRANSOM + 0.16)],
        base_out=0.038, crown_out=0.062, sink=-0.024,
    )
    # 3c. Stern command deck armor frame, aft registry plate and flank registry plates.
    p_cmd, n_cmd = surf_deck(-5.36, 1.405 if K.variant == 'h_vanguard_g' else 0.0)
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
            ('bow',  6.62, -0.26, 0.56, 3),   # issue 3955: the prow's flank, now the hull's own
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
        if K.variant != 'h_vanguard_g':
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
                            (JOINTS[1] - 0.09, JOINTS[0] - 0.09, INTERIOR_FWD)):
        K.deck(name + '_main', -0.23, lo, hi, inset=0.50)
        K.deck(name + '_service', -0.43, lo, hi, inset=0.59)
        for i, t in enumerate((0.08, 0.50, 0.92)):
            x = lo + (hi - lo) * t
            # under the canyon the frame stops below the floor's inner face, never up through the plant (Neon r2)
            top = BH_CANYON_TOP if x >= CANYON_AFT - 0.10 else None
            K.bulkhead(f'{name}_{i}', x, inset=0.35, t=0.10, zmax=top)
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
    store, kind = ('lance_magazine', 'magazine') if K.variant == 'h_vanguard_g' else ('drone_handling', 'hold')
    K.room(store, kind, -5.58, -4.03, -1.24, 1.24, -0.15, 0.29)
    K.point('core', 'hp_core', (-1.68, 0, -0.52))
    K.armour('saddle', SHELL, 'inward shell and dark liner, behind the plate grid')
    K.armour('canyon walls and floor', SHELL, 'the canyon floor carries the plant; its walls shield it')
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
    # Issue 3807 run 2: one hull in two lofts that meet at the canyon's aft end: the canyon section from the bow face (issue
    # 3955: the prow is the hull's own, its notch the trench) to the stern deck's fore face, then the closed stern section. Stations every 0.5 or less keep the faces near square
    # for the game's death cut (memory: long sliver faces stop it splitting).
    def stations_every(hi, lo, step=0.5):
        xs = {hi, lo, *(row[0] for row in KEYS if lo < row[0] < hi), *(x for x in (FUNNEL_AFT, BORE_ROOT) if lo < x < hi)}
        n = max(1, round((hi - lo) / step))
        xs.update(hi - (hi - lo) * j / n for j in range(1, n))
        return sorted(xs, reverse=True)
    for name, hi, lo, offset in (('H9E_saddle', BOW_FACE, CANYON_AFT, 0.0), ('H9E_stern', CANYON_AFT, TRANSOM, -0.0005)):
        shell = loft_closed(K, name, [ring(x + (offset if x == hi else 0.0)) for x in stations_every(hi, lo)], 'hgrey')
        md = shell.modifiers.new('shell', 'SOLIDIFY')
        md.thickness, md.offset, md.use_rim = SHELL, -1, True
    K.mass('Armoured saddle', K.coll.objects['H9E_saddle'], 'pale module plate',
           note='two raised armoured ridges with the canyon cut between them (IM5), run on at one datum to the blunt bow face with the ion trench between them; wide shoulders, pinched waist, an armoured flat belly')
    K.mass('Stern module', K.coll.objects['H9E_stern'], 'pale module plate',
           note='the closed stern section: its deck on the ridge datum, its fore face the canyon\'s aft wall, a solid transom')
    canyon(K, HP)
    bow(K, HP)
    fittings(K, HP)
    finish_shell(K, HP)
    meridian_trim(K, HP)
    interior(K)
    for name in HP.METALLIC:
        kit.mat(name).node_tree.nodes['Principled BSDF'].inputs['Metallic'].default_value = 0.35
    K.colour('Pale steel-grey', BOW, STERN, 'even hull panel grid')
    K.colour('Steel-blue trim', BOW, STERN, 'joint rings, bridge bands and drive lips')
    K.colour('Implant-blue', BOW, STERN, 'interrupted flank line, recessed contacts and drive throats')
    K.change('3807 run 1: the protruding octagonal bow collar and round bore become a blunt armoured bow block with the ion cannon in a recessed emitter trench',
             'R183 (1) and Neon\'s #3751 audit: Cordon, Dominion and Iron Mandate all carry the trench in a blunt bow face; the block is the canyon\'s mouth')
    K.change('3807 run 2: the raised spinal jacket and its four hoops on the deck become an armoured canyon between two raised ridges, with three low bridge decks flush with the ridge tops and the ion cannon\'s plant on its floor',
             'Ryan Dec 13: the spine did not fit how the Iron Mandate works (IM5 items 2 to 4, 10); a fourth bridge crowded the plant, so three')
    K.change('3955: the separate bow block (narrower than the hull, a hair above the ridges, its aft wall closing the canyon) is gone; the hull and both ridges run on at the one ridge datum to the blunt bow face, the canyon closes in to the open-roofed ion trench, and the forward capacitor bank and power trunks feed the accelerator through a manifold at its back',
             'Ryan Dec 14: "it just looks like there\'s a little blue cap at the top of the ship", and "ensure that the change to spineguard still matches how the other ships in meridian function with the ion cannon": the same ion_trench, I1 slot and blunt bow face as H8, H10 and IM5, with IM5\'s bowframe')
    K.change('Flatten the deep keel and segment the light line.', 'Picket and Cordon set the faceted belly and panel language.')
    if K.variant == 'h_vanguard_g':
        K.change('Use the aft magazine for T3. Move the sensor to port.', 'Vector trades its hangar for a third lance.')
    else:
        K.change('Add launch origins to the two flush flank doors.', 'Both serve the one hangar already in the Vanguard rules.')
    K.fix('2094 run 6: the saddle and jacket plates were bare raised tiles with no milled detail, unlike Picket H7 and Cordon H8',
          '3122 run 1: the same R540/R551 register as H7 and H8: milled service slots and counterbores with dark well floors and return walls cut into each plate')
    K.fix('2094 run 6: the 0.74 wide nozzles sat on a 1.0 pitch, so a doubled test mouth landed on its neighbour lip and the stage 7 self-test passed a broken export (failed on main too)',
          '3122: restored 0.74 by 0.62 rectangular mouths on a 1.00 pitch, in one flat row of four filling the transom')

    # Keep the live kit's weapon, seam and point registration. The approved
    # geometry already carries ribs, double decks, liner and machined fittings.
    import importlib.util
    from pathlib import Path
    # Literal relative paths let stale_bakes trace both receiver packets.
    root = Path(__file__).resolve().parent
    files = ('h9_hybrid/install.py', 'h9_hybrid/surface.py', 'h9_hybrid/fittings.py',
             'h9_hybrid/H9_23.npz', 'h9_hybrid/H9_23.json',
             'h9_hybrid/h_vanguard_g.npz', 'h9_hybrid/h_vanguard_g.json')
    for dependency in files:
        if not (root / dependency).is_file():
            raise FileNotFoundError(root / dependency)
    path = root / files[0]
    spec = importlib.util.spec_from_file_location('h9_install', path)
    hybrid = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(hybrid)
    hybrid.install(K, kit)
