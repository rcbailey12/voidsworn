# chorus_C14: the brood-sac, the Chorus carrier (class Carrier, 16.5 world units). Issue 1155.
# Accepted picture: contrib/muse/design/class_family_chorus_2026_11/chorus_C14_brood_sac_v11.jpg and chorus_C14_brood_sac_sheet_v5.jpg
# (issue 631, Ryan accepted Nov 13 2026); designs.md governs where a picture differs.
# data.js b_brood (Chorus brood-sac): bioplasma F, spores T; ability launch, hangar 3; regen 6; speed 2; no shields.
# Designer of record: Opus (R205, R207). The concept guides; it is not traced. Built and judged from the WHOLE pictures first (R229).
# Measured off the v5 sheet's true views (side view bow LEFT, plan bow DOWN, front view): the sac is as long as it is wide in plan
# (about 545 by 540 px with the rim openings, the body alone about 470 wide) and two thirds as tall as long in profile (435 by
# 290 px); the front is blunt, skin folds creased in toward one puckered mouth; five launch openings on thick necks stand round
# the rim (one on the back aft, a pair high on the aft shoulders, a pair low on the forward flanks: the front view's five round
# the axis, the plan's five round the disc); a sunk honeycomb of pores on the upper front, off the centre line; a fringe of teardrop sacs
# under the belly; the membranes stream from the stern, nearly as long again as the body in the picture (cut to about 0.4 of it).
# +X bow, +Y port, +Z up. Throat lip x = +6.2, vent mouths x = -5.15, membrane tips about x = -10.3.
import math

CODE = 'chorus_C14'
NAME = 'The brood-sac (Chorus carrier)'
FACTION = 'The Chorus (chorus)'
CLASS = 'Carrier'
LENGTH = 16.5
GAME = "data.js b_brood (cls 'Carrier'); length from godot/render/hull_table.gd CLS_LEN['Carrier'] = 16.5"
BEAUTY = 'contrib/muse/design/class_family_chorus_2026_11/chorus_C14_brood_sac_v11.jpg'
KIT = 'chorus'
CONCEPT_SHEET = 'contrib/muse/design/class_family_chorus_2026_11/chorus_C14_brood_sac_sheet_v5.jpg'
# the sheet's true side view (bow LEFT) and its plan, drawn with the bow DOWN: turned 90 degrees clockwise to bow left (turn -90)
CONCEPT_VIEWS = dict(top=dict(box=(20, 40, 590, 680), largest=True, flip=False, rot=-90), side=dict(box=(605, 120, 1180, 700), largest=True, flip=False))
CROPS = [('bow (the front folds and the spine pore)', (605, 200, 900, 560)), ('midships (the openings and the pore patch)', (760, 120, 1060, 640)),
         ('stern (membranes)', (950, 20, 1600, 560))]
SHEET = dict(version=8, round='round G on the shared kit (grown skin, armadillo bands, flat sac caps; issues 1155 and 1291)', date='2026-11-20', blend='opus1155\\chorus_C14',
             before='First full layout', before_note='The first complete C14 layout with the Chorus kit, run through the check before any fix.')

PEXP = (2.1, 2.0)    # a domed back, a round belly: a sac, no flat face anywhere
WOBBLE = (0.16, 3.3)  # folded, scarred, uneven flesh
# the sac: blunt at the front, widest just aft of the middle, a rounded back, the stern drawn in to the vents
# (x, half-beam port, half-beam starboard, belly, back)
KEY = [
    (5.75, 1.55, 1.55, -1.25, 1.35),
    (5.2, 3.0, 3.0, -2.35, 2.45),
    (4.3, 3.85, 3.85, -2.95, 3.0),
    (3.0, 4.35, 4.35, -3.25, 3.35),
    (1.3, 4.6, 4.6, -3.35, 3.55),
    (-0.5, 4.55, 4.55, -3.25, 3.55),
    (-2.1, 4.15, 4.15, -2.95, 3.3),
    (-3.4, 3.3, 3.3, -2.35, 2.75),
    (-4.4, 2.15, 2.15, -1.55, 1.95),
    (-4.95, 1.2, 1.2, -0.85, 1.15),
    (-5.15, 0.75, 0.75, -0.5, 0.75),
]


def dense(key, step=0.3):
    out = []
    for i in range(len(key) - 1):
        a, b = key[i], key[i + 1]
        p0 = key[max(0, i - 1)]; p3 = key[min(len(key) - 1, i + 2)]
        n = max(1, int(round((a[0] - b[0]) / step)))
        for k in range(n):
            t = k / n
            row = []
            for c in range(5):
                P0, P1, P2, P3 = p0[c], a[c], b[c], p3[c]
                row.append(0.5 * ((2 * P1) + (-P0 + P2) * t + (2 * P0 - 5 * P1 + 4 * P2 - P3) * t * t + (-P0 + 3 * P1 - 3 * P2 + P3) * t ** 3))
            out.append(tuple(row) + (0, 0))
    out.append(tuple(key[-1]) + (0, 0))
    return out


HULL = dense(KEY, step=0.09)   # issue 1291: fine stations, so the folds grown into the skin hold their shape
PL = dict(size=(0.5, 1.05), thick=(0.02, 0.05), skip=0.15, stack=0.0, mats={'flesh': 5, 'hide': 3, 'flesh2': 2, 'scar': 0.3},
          rivet_mat='pore', subs=['pad', 'pore'], rivets=True, rr=0.035)
FACE_D = 0.32         # the front: a low dome of flesh over the hull's front section, the throat flush at its centre
R_THROAT = 0.42       # the spine pore: a small dark pinch where the folds meet, no ring lip (Board v2 note 1); one modest weapon (designs.md)
# the five launch openings (hangar 3): (id, station x, section angle, lean along x); the front view's five round the axis
MOUTHS = (('L1', -3.6, math.pi / 2, -0.36),         # on the back at the stern, leaning aft
          ('L2', -1.8, 0.34, -0.3), ('L3', -1.8, math.pi - 0.34, -0.3),    # high on the aft shoulders
          ('L4', 2.85, 0.06, 0.3), ('L5', 2.85, math.pi - 0.06, 0.3))          # on the rim at the forward corners (all five read from above)
R_MOUTH = 1.05        # as big as the beauty's (Board v1 note 3), on taller necks with fat round lips
NECK = 0.8           # short necks: fat round rings close to the rim (Board v2 note 5)
# the honeycomb field round the spore patch (Board v1 note 4): on the upper front, about a fifth of the top, sunk in a raised rim
# (centre station x, centre section angle, half length along x, half width across in world units); the patch turns at its front
FIELD = (2.55, math.pi / 2 + 0.12, 1.75, 2.35)
PATCH = (-0.45, math.pi / 2 + 0.08, 0.62)   # G1 on the solid dorsal ridge aft of the field and B-2
# the teardrop sacs under the belly (spore feed and regrowth flesh): (station, section angle on the port side, radius)
# Board v1 note 5: bigger, longer teardrops in a fringe low on the belly's edge, so they hang below the outline at the beauty camera
# Board v3 note 1: one clear row of long pale teardrops hanging well below the hull, spaced apart, each on a long thin neck
SACS = ((3.85, -1.0, 0.4), (2.8, -0.96, 0.46), (1.75, -1.04, 0.5), (0.7, -0.96, 0.52), (-0.35, -1.04, 0.52),
        (-1.4, -0.96, 0.52), (-2.45, -1.04, 0.5), (-3.5, -0.98, 0.46), (-4.45, -1.06, 0.4))
SAC_HANG = (5.2, 4.4, 5.6, 4.6, 5.4, 4.5, 5.5, 4.7, 5.0)   # each sac's length as a share of its radius: long necks, uneven drop
SIPHONS = ((0.6, -0.6, 0.3), (-3.1, -0.5, 0.27))
VENTS = ((0.0, 0.62, 0.2, 2, (0, 0, 1)), (0.55, 0.05, 0.19, 3, (0, 1, 0.1)), (-0.55, 0.05, 0.19, 3, (0, -1, 0.1)), (0.0, -0.5, 0.17, 2, (0, 0, -1)))
# issue 3956 (Ryan, Dec 14, R547 at fixed_1214_chorus3: "it doesn't look like the parts are fully grown or integrated out ... just
# emerging or placed on top and then covered with a ring"): the issue 3938 collar shoulders round the launch necks, the broad
# fold round the honeycomb and the skin_ride that flattened the bands under them (the smooth dark-olive patch) are gone, and
# so are the fat rolled lips (the donut rings). Each launch sphincter is a low grown opening: its neck is cut to MOUTH_NECK
# and the hull's own skin swells round it (MOUTH_K wide, MOUTH_LIFT over the neck's shoulder) before grow() bands it, so the
# one striated hide runs up to the closed six-lobe door, which sits recessed a little under the skin's edge
MOUTH_NECK, MOUTH_LIFT = 0.34, 0.02
MOUTH_PLATEAU, MOUTH_W = 1.3, 1.7   # the skin holds the rim's height out to this share of the mouth's radius, then eases down over MOUTH_W
MOUTH_XFADE = (-4.2, -4.5)   # the swelling round L1 fades out aft over these stations, clear of B-3 and the vents' mounts
# the honeycomb's rim is a lip of the hull's own skin: (peak height, its distance out from the field's edge, the fall beyond
# it), lobed, wide on the flanks and narrow fore and aft (as the issue 3938 fold it replaces). It rises from RIM_START out,
# clear of the outermost pores' rims, and peaks where the old welt ran (0.28 out)
RIM = (0.13, 0.28, 0.55)
RIM_START = 0.06


def _ease(t):
    t = max(0.0, min(1.0, t))
    return t * t * (3 - 2 * t)


def _out_dir(_k, K, p):
    """issue 3956: the hull section's outward direction at a point (from the section's centre line): smooth over the skin"""
    from mathutils import Vector
    s_ = _k.sec_at(K.hull_sections, p.x)
    d = Vector((0.0, p.y, p.z - (s_[3] + s_[4]) / 2))
    return d.normalized() if d.length > 1e-9 else Vector((0.0, 0.0, 1.0))


def mouth_frames(K):
    """issue 3956: each launch opening's (id, centre, axis, seed), as the openings are built"""
    from mathutils import Vector
    out = []
    for k_, (fid, x, th, lean) in enumerate(MOUTHS):
        pos, nrm = K.hpt(x, th, out=-0.05)
        out.append((fid, Vector(pos), (Vector(nrm) + Vector((lean, 0, 0))).normalized(), 3 + 5 * k_))
    return out


def mouth_lift(p, centre, ax, seed, reach=1.6):
    """issue 3956: how far the swelled skin round a launch sphincter moves a point p of the skin along the mouth's axis: toward
    the rim's height (the cut neck's shoulder, MOUTH_LIFT over it) fully inside MOUTH_PLATEAU of the mouth's radius, easing
    out (cosine) over MOUTH_W, the width lobed a little round the mouth so the swelling is uneven; faded out aft of L1 over
    MOUTH_XFADE. Only outward (0 elsewhere)."""
    import math
    from mathutils import Vector
    top = MOUTH_NECK * 0.96 + MOUTH_LIFT; r0 = R_MOUTH * MOUTH_PLATEAU
    d = p - centre; t = d.dot(ax); lat = d - ax * t; rho = lat.length
    if abs(t) > reach or rho > r0 + 1.3 * MOUTH_W:
        return 0.0
    u = Vector((1, 0, 0)) - ax * ax.x
    u = u.normalized() if u.length > 1e-4 else ax.orthogonal().normalized()
    v = ax.cross(u)
    a = math.atan2(lat.dot(v), lat.dot(u))
    w_ = MOUTH_W * (1.0 + 0.16 * math.sin(3 * a + seed) + 0.08 * math.sin(5 * a + 2.1 * seed))
    f = 1.0 if rho <= r0 else math.cos(0.5 * math.pi * min(1.0, (rho - r0) / w_)) ** 2
    f *= 1.0 - _ease((MOUTH_XFADE[0] - p.x) / (MOUTH_XFADE[0] - MOUTH_XFADE[1]))
    return max(0.0, (top - t) * f)


def swell_mouths(K, frames):
    """issue 3956: the hull's own skin swells round every launch sphincter (mouth_lift) before grow() bands it, so the striated
    hide runs unbroken up to each rim. The skin turned away from a mouth's axis (by the section's own outward direction, which
    turns smoothly, never the lumpy skin's vertex normals) stays. Returns {id: (vertices moved, greatest rise)}."""
    import kit as _k
    body = K.coll.objects[K.code + '_hull']
    M = body.matrix_world; Mi = M.inverted()
    out = {}
    for fid, c0, ax, seed in frames:
        moved, rise = 0, 0.0
        for vt in body.data.vertices:
            p = M @ vt.co
            dt = mouth_lift(p, c0, ax, seed)
            if dt <= 0:
                continue
            dt *= _ease((_out_dir(_k, K, p).dot(ax) - 0.15) / 0.35)   # eased off over the body's side turned away from the mouth
            if dt > 1e-5:
                vt.co = Mi @ (p + ax * dt); moved += 1; rise = max(rise, dt)
        body.data.update()
        out[fid] = (moved, rise)
    return out


def grow_snapshot(K, store):
    """issue 3956: call before plates.armadillo. The armour's finish then runs this first, so the skin is copied just before the
    kit's grow() moves it (grow_relax reads the copy)"""
    finish = K.finish

    def finish_then_snapshot():
        finish()
        body = K.coll.objects[K.code + '_hull']
        store['before'] = [v.co.copy() for v in body.data.vertices]
    K.finish = finish_then_snapshot


def grow_relax(K, store, zone, iters=6, lam=0.5):
    """issue 3956: call after plates.armadillo. The kit's grow() recesses the bands into the skin cell by cell, and where a
    cell is held off by a fitting next to one that is not, its recess stops in a stair step: on the swelled skin round the
    launch mouths and the honeycomb's rim that read as jagged shards. Inside `zone` (weight 0 to 1 at each skin point, taken
    before grow()) grow()'s own move of each skin vertex is relaxed toward its neighbours' (iters passes of lam), so the
    steps ease into slopes; the bands keep their depth and lips, and nothing is put back to the skin before grow(). Sheet
    only (R584): the kit's grow() is untouched. Prints a RELAX line: vertices relaxed and the greatest change."""
    finish = K.finish

    def finish_then_relax():
        finish()
        from mathutils import Vector
        body = K.coll.objects[K.code + '_hull']; me = body.data; M = body.matrix_world
        before = store['before']
        if len(before) != len(me.vertices):
            raise ValueError('%s: the hull changed its vertices in grow(); the relax cannot follow it' % K.code)
        W = [zone(M @ b) for b in before]
        D = [v.co - b for v, b in zip(me.vertices, before)]
        nb = [[] for _ in me.vertices]
        for e in me.edges:
            a_, b_ = e.vertices; nb[a_].append(b_); nb[b_].append(a_)
        idx = [i for i, w in enumerate(W) if w > 0 and nb[i]]
        D0 = list(D)
        for _ in range(iters):
            new = {}
            for i in idx:
                avg = sum((D[j] for j in nb[i]), Vector()) / len(nb[i])
                new[i] = D[i] + (avg - D[i]) * (lam * W[i])
            for i, d in new.items():
                D[i] = d
        worst = 0.0
        for i in idx:
            me.vertices[i].co = before[i] + D[i]; worst = max(worst, (D[i] - D0[i]).length)
        me.update()
        print('RELAX %s: %d skin vertices relaxed, greatest change %.3f' % (K.code, len(idx), worst), flush=True)
    K.finish = finish_then_relax


def round_cut(K, centre, axis, radius, reach=1.0):
    """issue 3956: open_hull cuts whole skin faces, so the skin's edge round a launch mouth steps along the faces; with no
    rolled lip over it any more, the steps showed. The edge vertices (on one face only) within 1.6 radius of the axis move
    out across it to the circle of `radius`, so the swelled skin ends in a clean round rim over the sphincter's throat.
    Returns the number of edge vertices moved."""
    from mathutils import Vector
    body = K.coll.objects[K.code + '_hull']; me = body.data
    M = body.matrix_world; Mi = M.inverted()
    c0 = Vector(centre); ax = Vector(axis).normalized()
    faces_of = {}
    for f in me.polygons:
        for k in f.edge_keys:
            faces_of[k] = faces_of.get(k, 0) + 1
    edge_v = {v for k, n in faces_of.items() if n == 1 for v in k}
    moved = 0
    for i in edge_v:
        p = M @ me.vertices[i].co; d = p - c0; t = d.dot(ax); lat = d - ax * t
        if abs(t) > reach or lat.length > 1.6 * radius or lat.length < 1e-6:
            continue
        me.vertices[i].co = Mi @ (c0 + ax * t + lat.normalized() * radius); moved += 1
    me.update()
    return moved


def rim_lip(K, field, sec_at):
    """issue 3956: the honeycomb's raised rim, sculpted into the hull's own skin (no separate fold sheet): skin just outside
    the field's lobed edge rises in a rounded lip (RIM) and falls away into the body, outward from the section's centre, before
    grow() bands it, so the striated carapace runs up to the pore bed's edge. Returns (vertices moved, greatest rise)."""
    import math
    from mathutils import Vector
    import kit as _k_
    fx, ft, fl, fw = field
    hgt, peak, fall = RIM
    body = K.coll.objects[K.code + '_hull']
    M = body.matrix_world; Mi = M.inverted()
    moved, rise = 0, 0.0
    for vt in body.data.vertices:
        p = M @ vt.co
        if abs(p.x - fx) > fl + 1.5:
            continue
        s_ = sec_at(K.hull_sections, p.x); zc = (s_[3] + s_[4]) / 2; hz = (s_[4] - s_[3]) / 2
        th = math.atan2((p.z - zc) / hz, p.y / (s_[1] if p.y >= 0 else s_[2]))   # the section angle K.hpt takes
        rad = max(2.5, s_[4])
        uu = p.x - fx; vv = rad * math.atan2(math.sin(th - ft), math.cos(th - ft))
        if abs(vv) > fw + 1.5:
            continue
        a = math.atan2(vv / fw, uu / fl)
        rr_ = 1.0 + 0.06 * math.sin(5 * a + 1) + 0.04 * math.sin(11 * a)
        e = math.hypot(uu / (fl * rr_), vv / (fw * rr_))
        dist = (e - 1.0) * math.hypot(fl * math.cos(a), fw * math.sin(a)) * rr_   # how far outside the field's edge
        wide = 0.32 + 0.78 * math.sin(a) ** 2 * (1.0 + 0.18 * math.sin(3 * a + 0.7))
        if math.cos(a) < 0:
            wide = min(wide, 0.30 + 0.75 * math.sin(a) ** 2)   # narrow aft, clear of G1's seat
        lobe = 0.75 + 0.25 * math.cos(9 * a + 0.4) + 0.08 * math.sin(4 * a)
        if dist <= RIM_START or dist >= peak + fall * wide:
            continue
        if dist < peak:
            h = _ease((dist - RIM_START) / (peak - RIM_START))
        else:
            q = (dist - peak) / (fall * wide); h = 1 - q * q * (3 - 2 * q)
        h *= hgt * lobe
        if h > 1e-5:
            n_ = _out_dir(_k_, K, p)   # the section's outward direction: smooth, where the lumpy skin's own normals are not
            vt.co = Mi @ (p + n_ * h); moved += 1; rise = max(rise, h)
    body.data.update()
    return moved, rise


def build(K):
    import kit as _k
    from mathutils import Vector
    import bpy as _bpy
    import random
    import sys
    if _k._KITS not in sys.path:
        sys.path.append(_k._KITS)
    from chorus import plates, body
    from chorus.armour_variants import active_variant, ease
    grown = active_variant() == 'C1+A3b'
    HP = _k.HP
    plates.register(_k)   # the armour's materials

    # issue 1291 (R349, C13 round G accepted Nov 20): lumpy fused swellings and deep folds grown into the skin itself; calm round
    # the creased front, the honeycomb field, the five launch necks, the sacs, the siphons and the vent ring
    calm = [(FIELD[0], FIELD[1], 2.4), (PATCH[0], PATCH[1], 1.0), (-5.0, 0.0, 0.9), (-5.0, math.pi / 2, 0.9), (-5.0, math.pi, 0.9), (-5.0, -math.pi / 2, 0.9)]
    calm += [(x, th, R_MOUTH * 1.6) for (_, x, th, _l) in MOUTHS]
    calm += [(x, th_, r * 1.5) for (x, th, r) in SACS for th_ in (th, math.pi - th)]
    calm += [(x, th_, r * 2.5) for (x, th, r) in SIPHONS for th_ in (th, math.pi - th)]
    K.wob_fn = body.field(1155, 4.6, -5.0, swell=40, folds=46, wrinkles=240, sweeps=60, depth=0.28, height=(0.26, 0.6),
                          size=(0.8, 1.6), keep=calm, shell=(4.3, -4.9, plates.WRAP))   # the armadillo shell below: no creases under it
    hull = K.hull(HULL, 'flesh', shell=0.3, rounded=True, pexp=PEXP, n=200, smooth=True, wobble=WOBBLE)
    K.mass('Hull: the giant sac', hull, 'dark olive flesh', note='as long as it is wide, two thirds as tall: one central chamber of folded flesh')
    K.mark('body', 'hull', ['ridge', 'fold', 'pore'])

    def side_th(th, side):
        return th if side > 0 else math.pi - th

    # ---------------- the front: a low dome with the spine pore flush at its centre (bioplasma F) ----------------
    s0 = _k.sec_at(HULL, HULL[0][0]); xf = s0[0] - 0.04
    hw0, zb0, zt0 = s0[1] * 0.995, s0[3] * 0.995, s0[4] * 0.995
    zc0 = (zb0 + zt0) / 2; hz0 = (zt0 - zb0) / 2
    THR = (0.0, zc0 - 0.05)

    def dome(y, z):
        e = min(1.0, ((abs(y) / hw0) ** 2 + (abs(z - zc0) / hz0) ** 2) ** 0.5)
        return xf + FACE_D * max(0.0, 1 - e * e) ** 0.55
    hx = dome(*THR)

    def face_x(y, z):
        d = math.hypot(y - THR[0], z - THR[1]); w = min(1.0, max(0.0, (d - R_THROAT) / (R_THROAT * 0.8)))
        w = w * w * (3 - 2 * w)
        return hx * (1 - w) + dome(y, z) * w
    NR, NT = 30, 96
    V, F, idx = [], [], {}
    for i in range(NR + 1):
        rho = i / NR
        for j in range(NT):
            t = 2 * math.pi * j / NT; c, sn = math.cos(t), math.sin(t)
            y = rho * hw0 * math.copysign(abs(c) ** (2 / PEXP[0 if sn >= 0 else 1]), c)
            z = zc0 + rho * hz0 * math.copysign(abs(sn) ** (2 / PEXP[0 if sn >= 0 else 1]), sn)
            idx[(i, j)] = len(V); V.append((face_x(y, z), y, z))
    for i in range(NR):
        for j in range(NT):
            q = [idx[(i, j)], idx[(i, (j + 1) % NT)], idx[(i + 1, (j + 1) % NT)], idx[(i + 1, j)]]
            cy = sum(V[k][1] for k in q) / 4; cz_ = sum(V[k][2] for k in q) / 4
            if math.hypot(cy - THR[0], cz_ - THR[1]) < R_THROAT * 1.02:
                continue
            F.append(tuple(q))
    face = K.hull_detail('face', (V, F), 'flesh')
    K.mass('Front: the puckered face', face, 'flesh', note='a low dome of flesh closing the front, the spine pore flush in it')
    L_ = 1.0
    K.spinal('M1', (hx - (L_ - 0.12 * R_THROAT), THR[0], THR[1]), L_, r=R_THROAT, slot='F', weapon='bioplasma', inv='spine_pore', style='pinch',
             lip_r=R_THROAT * 1.2, pinch=R_THROAT * 2.6, teeth=9, seed=14, side=1, gland_at=0.4,
             note='the spine pore: one small fleshy rimmed hole set in the front folds, a dark wet throat, the bile gland glowing deep inside')
    # the front skin (Board v1 note 1): one skin of the hull's own flesh over the face and the front quarter, folded by deep
    # creases that start at the rim and sink in toward the mouth (the beauty's puckered front); grooves cut in, nothing added
    rnd = random.Random(1155)
    # Board v3 note 2: fewer, bigger, uneven lobes (not even pumpkin segments), the folds pulling round toward the mouth
    NCR = 6
    GAPS = (1.45, 0.75, 1.2, 0.85, 1.05, 0.7)   # the lobes' widths round the mouth, as shares of an even split
    creases = []
    a_ = 0.35
    for k in range(NCR):
        creases.append((a_, rnd.uniform(-0.45, 0.45), rnd.uniform(1.7, 1.98), rnd.uniform(0.95, 1.15), rnd.uniform(0.85, 1.25)))
        a_ += 2 * math.pi * GAPS[k] / sum(GAPS)

    def x_back(t):   # where the skin ends behind the front: further forward on top, where the honeycomb field begins
        return 3.65 + 0.75 * max(0.0, math.sin(t)) ** 3
    rho0 = R_THROAT * 1.05 / min(hw0, hz0)
    EYE = (5.38, math.pi / 2 + 0.2, 0.15)   # the small eye-hole above the mouth (x, section angle, radius): a sense pit
    fwd_mouths = [(x, th) for _, x, th, _ in MOUTHS if x > 1.0]
    # issue 3956: the forward openings' necks are cut low and the hull's skin swells round them (mouth_lift); the front skin
    # rides that swelling, so its cheeks still roll into the skin round the forward mouths instead of into a hollow
    fwd_frames = [f_ for f_ in mouth_frames(K) if f_[0] in ('L4', 'L5')] if grown else []

    def skin(s_, t):
        """(point, normal, offset) on the front skin: s_ 0 to 1 over the face from the mouth's lip to its rim, 1 to 2 back over the hull"""
        c, sn = math.cos(t), math.sin(t)
        if s_ < 1.0:
            rho = rho0 + (1 - rho0) * s_
            y = rho * hw0 * math.copysign(abs(c) ** (2 / PEXP[0 if sn >= 0 else 1]), c)
            z = zc0 + rho * hz0 * math.copysign(abs(sn) ** (2 / PEXP[0 if sn >= 0 else 1]), sn)
            q = Vector((face_x(y, z), y, z)); n_ = Vector((1.0, 0.25 * y / hw0, 0.25 * (z - zc0) / hz0)).normalized(); rad = rho * (hw0 + hz0) / 2
        else:
            x = HULL[0][0] - 0.01 - (HULL[0][0] - 0.01 - x_back(t)) * (s_ - 1)
            q, n_ = K.hpt(x, t, out=0.0); q = Vector(q); n_ = Vector(n_); rad = _k.sec_at(HULL, x)[1]
            for _f, c0_, ax_, sd_ in fwd_frames:
                q = q + ax_ * mouth_lift(q, c0_, ax_, sd_)
        # the swell of the cushions (Board v2 note 2): pinched down into the mouth, fat over the face and the front, sinking into
        # the hull at the back edge
        u_ = min(1.0, s_ / 0.7)
        a = 0.02 + 0.5 * u_ * u_ * (3 - 2 * u_)
        if s_ > 1.5:
            a = 0.52 - 0.66 * ease((s_ - 1.5) / 0.5)
        for cx, ct in fwd_mouths:   # the skin gives way round the forward openings' necks
            if s_ > 1.0:
                d = math.hypot(q.x - cx, rad * math.atan2(math.sin(t - ct), math.cos(t - ct)))
                # Roll both cheeks back into the bay shoulder instead of
                # ending in a hard point where the two shapes intersect.
                neck = ease((d - 1.75) / 1.15)
                a = -0.10 + (a + 0.10) * neck
        g = 0.0
        for a0, tw, reach, dep, wk in creases:
            if s_ > reach:
                continue
            fade = ease((reach - s_) / 0.25)
            ang = a0 + tw * s_ * s_ * 0.6 + 0.05 * math.sin(4 * s_ + a0 * 3)
            dw = rad * abs(math.atan2(math.sin(t - ang), math.cos(t - ang)))
            w = rad * 2 * math.pi / 11 * 0.2 * wk   # each lobe a rounded cushion between two deep folds
            g = max(g, dep * fade * math.exp(-(dw / w) ** 2))
        if a > 0:   # each lobe swells by its own amount, so no two match
            a *= 0.6 + 0.4 * (0.5 + 0.3 * math.sin(2 * t + 1.3) + 0.2 * math.sin(3 * t + 0.4))
        off = a - (a + 0.1) * min(1.0, g)
        return q + n_ * off, n_, off
    NS, NT2 = 46, 300
    V, F, grid = [], [], {}
    for i in range(NS + 1):
        s_ = 2.0 * i / NS
        for j in range(NT2):
            q, n_, off = skin(s_, 2 * math.pi * j / NT2)
            grid[(i, j)] = len(V); V.append(tuple(q))
    eye_c, eye_n = K.hpt(EYE[0], EYE[1], out=0.0)
    for i in range(NS):
        for j in range(NT2):
            f = (grid[(i, j)], grid[(i, (j + 1) % NT2)], grid[(i + 1, (j + 1) % NT2)], grid[(i + 1, j)])
            cen = sum((Vector(V[k]) for k in f), Vector()) / 4
            if (cen - Vector(eye_c)).length < EYE[2] * 1.05:
                continue   # the eye-hole goes through the skin
            F.append(f)
    front = K.hull_detail('front_lobes', (V, F), 'carapace' if grown else 'flesh2', inv='front_lobes', kind='welt', subs=['welt'])
    # the folds run dark: a thin wet line down the bottom of every crease
    V, F = [], []
    for a0, tw, reach, dep, wk in creases:
        pts = []; rads = []
        for j in range(30):
            s_ = 0.04 + (reach - 0.2) * j / 29
            ang = a0 + tw * s_ * s_ * 0.6 + 0.05 * math.sin(4 * s_ + a0 * 3)
            q, n_, off = skin(s_, ang); pts.append(q + n_ * 0.01); rads.append(0.035 + 0.035 * math.sin(math.pi * j / 29))
        vv, ff = HP.tube(pts, rads, n=6, flat=0.5)
        o = len(V); V += vv; F += [tuple(x + o for x in f_) for f_ in ff]
    K.hull_detail('front_crease_lines', (V, F), 'maw')
    K.mass('Front folds', front, 'skin folds parted by deep creases', note='creases from the rim sinking in to the spine pore')
    # the eye-hole: a small dark sense pit above the mouth (the beauty's small upper hole); it tastes, it does not see (lore 5.8)
    q, n_, off = skin(1.0 + (HULL[0][0] - EYE[0]) / max(0.01, HULL[0][0] - x_back(EYE[1])), EYE[1])
    ev, ef = HP.pore(q, n_, EYE[2] * 0.8, depth=0.5, n=14)
    K.hull_detail('eye_hole', (ev, ef), 'pore', inv='pore_fields', kind='pore', subs=['rim', 'pit'])
    # pores over the folds (the front's pore field rides on the skin, not under it)
    V, F = [], []
    for _ in range(90):
        s_ = rnd.uniform(0.5, 1.85); t = rnd.uniform(0, 2 * math.pi)
        q, n_, off = skin(s_, t)
        if off < 0.25:
            continue   # on the cushions, never in a fold
        vv, ff = HP.pore(q, n_, rnd.uniform(0.05, 0.09), n=10)
        o = len(V); V += vv; F += [tuple(x + o for x in f_) for f_ in ff]
    K.hull_detail('pores_front', (V, F), 'pore', inv='pore_fields', kind='pore', subs=['rim', 'pit'])

    # ---------------- the honeycomb field and the spore patch (spores T) on the upper front ----------------
    fx, ft, fl, fw = FIELD

    def in_field(x, t, grow=0.0):
        rad = max(2.5, _k.sec_at(HULL, x)[4])
        u = (x - fx) / (fl + grow); v = rad * math.atan2(math.sin(t - ft), math.cos(t - ft)) / (fw + grow)
        return u * u + v * v
    px_, pt_, pr = PATCH
    ppos, pnrm = K.hpt(px_, pt_, out=0.0)
    V, F = [], []
    cells = []
    tries = 0
    while len(cells) < 330 and tries < 20000:
        tries += 1
        x = fx + fl * rnd.uniform(-1, 1); t = ft + rnd.uniform(-1, 1) * fw / max(2.5, _k.sec_at(HULL, fx)[4])
        e = in_field(x, t)
        if e > 1.0:
            continue
        q, n_ = K.hpt(x, t, out=0.01); q = Vector(q)
        rr = rnd.uniform(0.07, 0.2) * (1.25 - 0.6 * e)
        if (q - Vector(ppos)).length < pr * 1.45 + rr:
            continue   # the turning seat and the nearest pore rim must not meet
        if any((q - c).length < (rr + cr) * 1.28 for c, _, cr in cells):
            continue
        cells.append((q, Vector(n_), rr))
    for q, n_, rr in cells:
        vv, ff = HP.pore(q, n_, rr, depth=rr * 1.6, n=9)
        o = len(V); V += vv; F += [tuple(x + o for x in f_) for f_ in ff]
    K.hull_detail('spore_field', (V, F), 'pore', inv='spore_field', kind='pore', subs=['rim', 'pit'])
    # the raised rim of skin round the field, so the field reads sunk into the body
    pts = []; nrms = []; ws = []; hs = []
    for k in range(97):
        a = 2 * math.pi * k / 96
        rr_ = 1.0 + 0.06 * math.sin(5 * a + 1) + 0.04 * math.sin(11 * a)
        x = fx + (fl + 0.28) * rr_ * math.cos(a)
        rad = max(2.5, _k.sec_at(HULL, x)[4]); t = ft + (fw + 0.28) * rr_ * math.sin(a) / rad
        q, n_ = K.hpt(x, t, out=-0.04); pts.append(q); nrms.append(n_)
        ws.append(0.46 + 0.08 * math.sin(3 * a)); hs.append(0.10 + 0.025 * math.sin(4 * a + 2))
    if grown:
        # issue 3956 (Ryan, R547 at fixed_1214_chorus3): the issue 3938 fold sheet round the field and the flattened skin under it
        # read as a smooth dark mud patch round the honeycomb and G1. The rim is a lip of the hull's own skin now, sculpted before
        # grow() bands it: the striated carapace runs straight up to the pore bed's lobed edge
        n_, r_ = rim_lip(K, FIELD, _k.sec_at)
        print('SWELL rim: %d skin vertices raised, up to %.3f' % (n_, r_), flush=True)
    else:
        vv, ff = HP.welt(pts, nrms, ws, hs, n=7)
        K.hull_detail('spore_field_rim', (vv, ff), 'carapace' if grown else 'flesh', inv='body_folds', kind='welt', subs=['welt'])
    g1 = HP.spore_patch(pr, barrels=3, seed=31, seated=grown)
    for c_ in g1.comps:
        if c_['mat'] == 'bilewet':
            # issue 3938 (Neon R547 game light, fixed_1213_chorus6): the patch's seven 'bilewet' veins read as bright yellow
            # squiggles in game light (Ryan, Dec 3: no bright green-yellow ichor). They are dark blood vessels now.
            c_['mat'] = 'vein'
    K.change('The spore turret G1\'s seven veins are dark blood vessels (vein), not lit bile; the honeycomb\'s rim is a lobed lip of the hull\'s own skin, banded like the rest of the shell, not a separate fold or welt',
             'issue 3938 (Neon R547 game light at a9b6d05c: seven bright yellow squiggles on G1; Ryan: the rim sat on top like a separate border); issue 3956 (Ryan, R547 at fixed_1214_chorus3: the 3938 fold and the flattened skin under it read as a smooth mud patch). '
             'In this sheet only (R584): the shared kit\'s spore_patch is untouched, so the approved C11, C12 and CS1BA2 stay current')
    K.gun('G1', tuple(ppos), 0, 0, barrels=3, cal=0.07 if grown else 0.12, blen=0.5, size=1.0, normal=tuple(pnrm), slot='T', weapon='spores', inv='spore_patch',
          part=g1, note='the spore cloud: a low turning organ on solid dorsal carapace, aft of the honeycomb field')
    K.mass('Spore turret', _bpy.data.objects['G1_mount_carapace' if grown else 'G1_mount_flesh'], 'a turning spore cluster with a grown seat',
           note='aft of the pore field, off the centre line')

    # ---------------- the five launch openings (the hangar, hangar 3) ----------------
    for fid, x, th, lean in MOUTHS:
        pos, nrm = K.hpt(x, th, out=-0.05)
        ax = (Vector(nrm) + Vector((lean, 0, 0))).normalized()
        part = HP.launch_mouth(R_MOUTH, 2.2, neck=MOUTH_NECK if grown else NECK, lip=1.5, flare=0.75, seed=int(fid[1]) * 13, door=6, grown=grown)
        if grown:
            # issue 3956: no fat rolled lip (the donut ring), no creases over it and none down the neck: the swelled skin is the
            # sphincter's rim, and the six-lobe door sits recessed under its edge
            part.comps = [c_ for c_ in part.comps if not (c_['name'] == 'lip' or c_['name'].startswith('crease') or c_['name'].startswith('neckcrease'))]
            for c_ in part.comps:
                if c_['name'] == 'root':
                    # only the neck's inner wall still shows (the sphincter's throat, rim to bore): its shoulder and outer
                    # wall sink 0.2 under the swelled skin, so no band trough over them opens onto the old neck
                    for v_ in c_['verts']:
                        q_ = math.hypot(v_.x, v_.y) / R_MOUTH
                        v_.z -= 0.2 * _ease((q_ - 1.03) / 0.17)
        K.organ(fid, part, pos, ax, fwd=(1, 0, 0), inv='launch_mouths', kind='hangar',
                what='launch opening, %.1f across, on a neck of flesh; empty, a dim glow deep inside' % (2 * R_MOUTH),
                note='a spore squadron is born deep in the chamber below and leaves through the mouth', aperture=(2.5, 0.0))
        root = '%s_mount_%s' % (fid, 'carapace' if grown else 'flesh')
        K.mass('Launch opening %s' % fid, _bpy.data.objects[root], 'grown chitin neck and flesh lip', note='thick rolled rim, drawn empty')
    mouth_skip = ()
    if grown:
        # issue 3956: the hull's own skin swells round each launch sphincter up to its rim (the cut neck's shoulder, under the
        # skin), so the striated hide runs unbroken into every mouth; the necks no longer hold the bands off
        for fid, (n_, r_) in swell_mouths(K, mouth_frames(K)).items():
            print('SWELL %s: %d skin vertices raised, up to %.3f' % (fid, n_, r_), flush=True)
        mouth_skip = tuple('%s_mount_carapace' % m[0] for m in MOUTHS)
        K.change('The five launch openings are low grown sphincters: the fat rolled lips, their creases and the neck creases are gone, the necks are cut to %.2f, and the hull\'s own skin swells round each up to its rim before the armour bands are grown, so the striated hide runs unbroken into every mouth and the closed six-lobe door sits recessed under the skin\'s edge. The separate collar shoulders of issue 3938 and the flattened skin under them are gone' % MOUTH_NECK,
                 'issue 3956 (Ryan, Dec 14, R547 at fixed_1214_chorus3): "it doesn\'t look like the parts are fully grown or integrated out ... placed on top and then covered with a ring"; the protruding donut rings and the smooth dark-olive patch. '
                 'Built in this sheet only (R584): the shared Chorus kit is untouched, so the approved C11, C12 and CS1BA2 stay current')

    # ---------------- the ventral keel brood pods (spore feed storage, regrowth flesh) ----------------
    # Issue 3551 r2: under C1+A3b, reshape the 18 long-neck dangling belly globes into a tight row
    # of swept-aft, hull-hugging armored chitin ventral keel-pods tucked cleanly along the belly rim.
    caps = []   # Ryan (Nov 20, "armour the sacs"): each bulb capped, flat round G caps as C12 and C13
    for i, (x, th, r) in enumerate(SACS):
        for side in (1, -1):
            sn = 'p' if side > 0 else 's'
            pos, nrm = K.hpt(x, side_th(th, side), out=-0.05)
            fid = 'S%d%s' % (i + 1, sn)
            if grown:
                pod_ax = (Vector(nrm) * 0.80 + Vector((-0.24, 0, -0.52))).normalized()
                pod = HP.armoured_pod(r, length=r * 1.66, height=r * 1.04, width=r * 0.74,
                                      seed=70 + 2 * i + (side > 0), kind='sac', dorsal_sign=-side,
                                      glow=1, window='slit', mat_core='hide', sleek=True)
                K.organ(fid, pod, pos, pod_ax, fwd=(1, 0, 0), inv='teardrop_sacs',
                        what='armored ventral keel pod, %.1f long' % (1.66 * r),
                        note='swept-aft hull-hugging armored chitin spore-feed pod tucked along the belly rim (regen 6)')
                caps.append(((fid + '_mount_hide',), tuple(pos), tuple(pod_ax), r, 1.65, 0.35))
            else:
                hang = (Vector(nrm) * 0.3 + Vector((0, 0, -1))).normalized()   # straight down, a little out
                sac = HP.sac(r, h=r * SAC_HANG[i], seed=70 + 2 * i + (side > 0), kind='sac', glow=1, hang=3.0, creases=1, veins=2, armour=True)
                for c_ in sac.comps:   # pale smooth teardrops (Board v2 note 4): the bulb in pale hide, nothing standing off it
                    if c_['name'] == 'sac':
                        c_['mat'] = 'hide'
                cz_ = r * SAC_HANG[i] - r
                # the neck: the sac hangs from the belly on a thin soft stalk that swells into the bulb (a teardrop, never a ball floating free)
                sac.add('root_neck', 'mount', 'flesh', HP.tube([Vector((0, 0, -0.05)), Vector((0, 0, cz_ * 0.3)), Vector((0, 0, cz_ * 0.55)), Vector((0, 0, cz_ * 0.75)), Vector((0, 0, cz_ * 0.9)), Vector((0, 0, cz_ - r * 0.2))],
                                                              [r * 0.5, r * 0.24, r * 0.3, r * 0.45, r * 0.68, r * 0.88], n=14))
                # the bare neck under the caps keeps its detail: two veins running down it into the bulb, a crease ring where it swells
                def neck_r(z):   # the stalk's radius at height z (the root_neck profile above)
                    zs = [0.0, cz_ * 0.3, cz_ * 0.55, cz_ * 0.75]; rs = [r * 0.5, r * 0.24, r * 0.3, r * 0.45]
                    for k_ in range(3):
                        if z <= zs[k_ + 1]:
                            u_ = (z - zs[k_]) / max(1e-6, zs[k_ + 1] - zs[k_]); return rs[k_] + (rs[k_ + 1] - rs[k_]) * u_
                    return rs[-1]
                for k_, a_ in enumerate((0.7 + i, 3.9 + i)):
                    pts_ = [Vector((math.cos(a_ + 0.15 * j) * neck_r(cz_ * (0.36 + 0.36 * j / 7)) * 1.02, math.sin(a_ + 0.15 * j) * neck_r(cz_ * (0.36 + 0.36 * j / 7)) * 1.02,
                                    cz_ * (0.36 + 0.36 * j / 7))) for j in range(8)]
                    sac.add('vein%d' % k_, 'body', 'bilewet' if k_ else 'flesh2', HP.tube(pts_, [r * 0.035] * 8, n=5))
                zc_ = cz_ * 0.62
                sac.add('crease0', 'body', 'flesh2', HP.tube([Vector((neck_r(zc_) * math.cos(2 * math.pi * j / 24), neck_r(zc_) * math.sin(2 * math.pi * j / 24), zc_)) for j in range(25)],
                                                        [r * 0.04] * 25, n=5, cap0=False, cap1=False))
                K.organ(fid, sac, pos, hang, fwd=(1, 0, 0), inv='teardrop_sacs',
                        what='teardrop sac, %.1f across' % (2 * r), note='spore feed for the squadrons and regrowth flesh (regen 6), hanging from the belly')
                caps.append(((fid + '_mount_hide',), tuple(Vector(pos) + hang * cz_), tuple(hang), r, 1.75, 0.5))   # the bulb, crown at its foot, the bile slit open
    K.mass('Ventral keel pods' if grown else 'Teardrop sacs', _bpy.data.objects['S3p_mount_flesh'], 'armored keel pods' if grown else 'flesh sacs', note='swept-aft armored ventral pods under the belly rim' if grown else 'a fringe of teardrops under the belly')

    # ---------------- siphons ----------------
    for k, (x, th, r) in enumerate(SIPHONS):
        for side in (1, -1):
            pos, nrm = K.hpt(x, side_th(th, side), out=-0.03)
            K.thruster('Q%d%s' % (k + 1, 'p' if side > 0 else 's'), tuple(pos), tuple(nrm), r=r, inv='siphons',
                       note='siphon %s: swings the %s' % ('forward' if x > 0 else 'aft', 'front' if x > 0 else 'stern'))

    # ---------------- the stern: four pulse vents and their membranes ----------------
    for k, (y, z, r, nt, od) in enumerate(VENTS):
        K.engine('E%d' % (k + 1), (-5.5, y, z), r, 0.9, bell=1.0, body_r=r * 1.35, inv='vents', src='picture',
                 kw=dict(trail='veil', trails=2, trail_len=4.59, veil=3.6, fan=0.785, splay=30.0, out_dir=od, seed=k + 3),   # the family's veils (C12, R333)
                 note='pulse vent with two wide trailing veils lit from within (the family\'s veil, as C12), splayed away from the stern\'s centre')
    K.mass('Vents', _bpy.data.objects['E1_mount_flesh'], 'flesh', note='four pulse vents at the stern, the membranes streaming aft')

    # ---------------- the armour (issue 1291, R349, the C13 round G look on the shared kit) ----------------
    # armadillo bands of grown chitin wrapping the sac down to the keel (plates.WRAP); the creased front, the
    # spine pore and the honeycomb field stay bare; the bands break round the launch necks, the sacs, the siphons and the vents;
    # flat caps over the teardrop sacs
    plates.dome_caps(K, _k, caps, seed=1356, flat=True, counts=(6, 8),
                     note='flat grown chitin caps over the teardrop sacs, two rings of thin plates lying close, the bile slit open at each foot (round G)')
    relax = {}
    if grown:
        grow_snapshot(K, relax)
    plates.armadillo(K, _k, 4.3, -4.9, seed=1355, band=0.72, lap=1.45, thick=0.12,
                     keep=('front_', 'face', 'eye_hole', 'pores_front', 'spore_field'), skip=mouth_skip,
                     note='armadillo bands of grown chitin wrapping the sac down to the keel, lips aft; broken round the creased front, '
                          'the honeycomb field, the five launch necks, the sacs, siphons and vents; hide rolled at the edges')
    if grown:
        frames = mouth_frames(K)
        fx, ft, fl, fw = FIELD

        def zone(p):
            # the swelled skin round each launch mouth, and a band either side of the honeycomb's rim
            w = 0.0
            for _f, c0, ax, _sd in frames:
                d = p - c0; t = d.dot(ax); rho = (d - ax * t).length
                if abs(t) < 1.6:
                    w = max(w, 1.0 - _ease((rho - R_MOUTH * MOUTH_PLATEAU - MOUTH_W) / 0.6))
            s_ = _k.sec_at(HULL, p.x); zc = (s_[3] + s_[4]) / 2; hz = (s_[4] - s_[3]) / 2
            if p.z > zc:
                th = math.atan2((p.z - zc) / hz, p.y / (s_[1] if p.y >= 0 else s_[2]))
                rad = max(2.5, s_[4])
                e = math.hypot((p.x - fx) / fl, rad * math.atan2(math.sin(th - ft), math.cos(th - ft)) / fw)
                w = max(w, 1.0 - _ease(abs(e - 1.2) / 0.5 - 0.6))
            return w
        grow_relax(K, relax, zone)

    # ---------------- colour zones ----------------
    K.colour('dark olive flesh, callused olive hide, dark red veins (paint stage, R349)', 6.2, -5.15, 'whole body')
    K.colour('grown chitin, bone to horn, over olive-brown hide (R349)', 4.3, -4.9, 'the armadillo bands, down to the keel')
    K.colour('raw transition tissue', 3.0, -2.5, 'the lips of the five openings and the spore patch walls')
    K.colour('wet dark maw, dim bile at the floor', 3.0, -2.5, 'inside the five openings')
    K.colour('bile yellow-green light', 6.2, 5.4, 'the spine pore\'s gland')
    K.colour('bile yellow-green light', -5.15, -10.3, 'the vents and the light in the membranes')
    K.colour('dim bile', 4.0, -3.0, 'the sac windows, the pores')

    # ---------- INSIDE: flesh, bone and organs; the hangar is the sac's own chambers ----------
    K.septum('lower', -1.3, 4.8, -4.0)
    K.septum('upper', 1.25, 4.7, -4.1)
    for i, x in enumerate((5.0, 3.5, 2.75, 1.7, -0.3, -1.6, -2.8, -4.3)):   # clear of the three seams (run 8: F3 from 1.0 to 1.7, off B-2)
        K.hoop('F%d' % i, x)
    K.organ_room('spine_gland', 'gland', (4.85, 0.0, -0.1), (0.55, 0.45, 0.45), note='the spine pore\'s bile gland: the shot\'s magazine', seed=1)
    K.organ_room('ganglion', 'ganglion', (4.0, 0.0, 1.9), (0.6, 0.5, 0.38), note='the Node: the knot of nerve that steers the body (no bridge)', seed=2)
    for fid, x, th, lean in MOUTHS:
        pos, nrm = K.hpt(x, th, out=0.0)
        c = Vector(pos) - Vector(nrm) * 2.9
        K.organ_room('brood_%s' % fid, 'brood', tuple(c), (0.85, 0.75, 0.7), note='brood chamber under opening %s: the squadrons grow here (hangar 3)' % fid, seed=10 + int(fid[1]))
    K.organ_room('spore_store', 'gland', (2.7, -0.35, 1.6), (0.8, 0.6, 0.38), note='the spore store under the honeycomb field', seed=20)
    K.organ_room('heart_vat', 'vat', (0.1, 0.0, 0.0), (1.1, 0.95, 0.75), note='the heart vat: the core (hp_core), lit bile-green', seed=21)
    K.organ_room('gut_fore', 'gut', (2.4, 0.0, -2.0), (1.4, 1.2, 0.55), note='the gut: it feeds the brood', seed=22)
    K.organ_room('gut_aft', 'gut', (-1.6, 0.0, -2.0), (1.3, 1.1, 0.5), note='the second stomach', seed=23)
    for i, x in enumerate((0.9, -1.4)):
        for side in (1, -1):
            K.organ_room('feed_%d%s' % (i + 1, 'p' if side > 0 else 's'), 'organ', (x, side * 2.3, -2.0), (0.6, 0.45, 0.4), note='spore feed store over the teardrop sacs', seed=30 + i)
    K.organ_room('regrowth_p', 'organ', (-2.9, 1.5, 0.3), (0.55, 0.4, 0.4), note='regrowth tissue (regen 6)', seed=34)
    K.organ_room('regrowth_s', 'organ', (-2.9, -1.5, 0.3), (0.55, 0.4, 0.4), note='regrowth tissue', seed=35)
    K.organ_room('pulse_bladder', 'engroom', (-4.0, 0.0, 0.05), (0.6, 0.6, 0.5), note='the pulse bladder: fills and squeezes the four vents (the engine room)', seed=36)
    K.armour('front and the spine pore', 0.4, 'the thickest flesh round the throat root')
    K.armour('back and shoulders', 0.3, 'hard chitin hide over the chambers')
    K.armour('flanks and openings', 0.3, 'the necks are thick muscle')
    K.armour('belly and sacs', 0.25, 'thin over the teardrop sacs: they rupture first')
    K.armour('stern', 0.2, '')
    K.break_line('B-1', 4.3, 'behind the front: the front folds tear away, opening the spine gland and the Node',
                 path=[(4.45, 7.0), (4.45, 2.9), (4.1, 1.8), (4.55, 0.7), (4.1, -0.4), (4.5, -1.5), (4.15, -2.6), (4.15, -7.0)])
    # issue 3018 run 8: B-2 ran at x 1.95, through the aft side of the forward launch openings L4 and L5 (their pits reach back
    # to x 1.5, their rings to 1.8), so the split opened a bay ring into a hollow gap with loose flaps (Neon, FINAL3018R7). It
    # now runs at x 1.0: behind the L4/L5 pits and just ahead of the forward siphons Q1 (machines, which may not cross: their
    # bodies end at x 0.93; only their flesh mounts reach on to 1.14), and it only grazes the aft tip of the honeycomb field.
    K.break_line('B-2', 1.0, 'across the middle, just behind the forward openings: the sac tears open through the heart vat\'s front and the gut, the teardrops bursting first',
                 path=[(1.0, 7.0), (1.0, 2.3), (1.08, 1.2), (0.94, 0.0), (1.08, -1.2), (1.0, -2.3), (1.0, -7.0)])
    # issue 3018 run 4: B-3 runs just behind the stern launch opening L1, not under it (it was at x -3.65, through the middle
    # of L1's hole). Under an open mouth no plating lies over the rooms and the liner, so where the tear crossed under the
    # hole they stood outside their own piece (death seam check: 146 inside triangles). Between L1's hole (back to x -4.2)
    # and the vent mounts (from x -4.53) the tear has plating over it all the way across.
    K.break_line('B-3', -4.44, 'at the stern, behind the stern launch opening: the vents and the membranes tear free with the stern cap, opening the pulse bladder\'s aft end',
                 path=[(-4.42, 7.0), (-4.42, 1.5), (-4.48, 0.8), (-4.4, 0.1), (-4.48, -0.6), (-4.43, -1.4), (-4.43, -7.0)])
    K.inside.append(dict(kind='note', name='insides', note='Flesh, bone and organs through the whole body (R215), hidden until a piece breaks: bone hoops for frames, '
                                                          'membrane septa for decks, organs and chambers that never reach the skin; a brood chamber under each opening. '
                                                          'The Chorus bursts and tears: sacs rupture first, then the body tears open along ragged lines (R186).'))
    K.point('core', 'hp_core', (0.1, 0.0, 0.0))
    # seven breach anchors (Carrier base 6, the Chorus +1 on the big ones): front 2, middle 3, stern 2, beside the sacs and folds
    # issue 3018 run 3: the grown shell is sculpted into the skin, not a shell standing proud of it, so the stern starboard anchor
    # (was x -2.8, 0.55) sat too close to the L3 launch neck; it moves lower and a little forward onto open hide
    for i, (x, th, sec, side) in enumerate(((3.45, -0.55, 'prow', 1), (3.3, 0.75, 'prow', -1), (0.2, -0.05, 'mid', 1), (-0.4, -0.4, 'mid', -1),
                                            (-1.3, -0.35, 'mid', 1), (-2.5, -0.35, 'eng', -1), (-3.9, -0.6, 'eng', 1))):
        pos, nrm = K.hpt(x, side_th(th, side), out=0.02)
        K.point('breach', 'hp_breach_%d' % i, tuple(pos), side='port' if side > 0 else 'stbd', section=sec, note='open hide between the folds')
    K.rcs_from_thrusters()
    # launch mouths (hangar 3): one bay point on each opening's floor, launching out along its neck
    for i, (fid, x, th, lean) in enumerate(MOUTHS):
        pos, nrm = K.hpt(x, th, out=-0.05)
        ax = (Vector(nrm) + Vector((lean, 0, 0))).normalized()
        ob = _bpy.data.objects['%s_mount_pit' % fid]
        vs = [ob.matrix_world @ v.co for v in ob.data.vertices]
        floor = min(vs, key=lambda v: (v - (Vector(pos) - ax * 2.2)).length)
        K.point('bay', 'hp_bay_%d' % i, tuple(floor), side='port' if pos[1] > 0.1 else 'stbd' if pos[1] < -0.1 else 'top', note='launch opening %s floor' % fid, dir=tuple(ax))
        for ob in [o for o in _bpy.data.objects if o.get('door_lobe') and o.get('door') == fid]:
            ob['door_bay'] = i      # issue 1543: this opening's door opens when a squadron leaves from hp_bay_<i>
    for i, side in enumerate((1, -1)):
        pos, nrm = K.hpt(0.4, side_th(-0.45, side), out=0.02)
        K.point('board', 'hp_board_%d' % i, tuple(pos), side='port' if side > 0 else 'stbd')

    # Ryan (Nov 21, run H: "There are no actual holes, it's just caps"): the skin and any band are cut open under each launch
    # mouth, so its bore runs down into the body as a real hole instead of stopping on skin or a plate,
    # and the rooms inside are kept clear of the bore (after the armour and the inside rooms)
    for fid, x, th, lean in MOUTHS:
        pos, nrm = K.hpt(x, th, out=-0.05)
        ax = (Vector(nrm) + Vector((lean, 0, 0))).normalized()
        print('[open_hull] %s: %d faces cut' % (fid, K.open_hull(pos, ax, R_MOUTH * 1.05, keep_grp=fid, depth=2.2)))
        if grown:
            print('[round_cut] %s: %d edge vertices on the circle' % (fid, round_cut(K, pos, ax, R_MOUTH * 1.05)))

    # ---------- changed from the picture (designer's decisions, R207) ----------
    if grown:
        from chorus import identity
        identity.after_armour(K, _k, 1.12,
            # Keep the comb and five birth mouths clear. The fan curls below
            # the brood sacs, returning to the shoulder behind the last pair.
            stations=((5.46, .48, -.28, -.62), (3.38, .77, -.51, -.68),
                      (2.56, .76, -.53, -.68), (2.04, .58, -.51, -.69),
                      (.78, .45, .62, -.18), (.22, .58, -.20, -.58),
                      (-.52, .76, -.31, -.60), (-1.31, .77, -.41, -.68),
                      (-3.52, .56, .58, -.45)),
            # issue 3956 (Ryan, R547 at fixed_1214_chorus3): no dorsal crowns. Their crest shields, horn keels and sinews sat
            # as loose clumps in the skin round G1 (the same nubbins as C10's); the swept pleats above stay
            crowns=())

    K.change('The C13 round G look on the shared kit: lumpy swellings and folds grown into the skin (body.field), armadillo bands of grown chitin down to the keel (plates.armadillo, the kit default plates.WRAP), flat caps over the teardrop sacs; the R341 scute shell of v7 retired. The creased front, the spine pore, the honeycomb field and the launch necks stay bare',
             'Ryan, Nov 20 (R349, issue 1291): C13 round G accepted and made the family look; every Chorus ship follows it through the shared kit (R333); Ryan on v5 (Nov 20): "Accept, but armour the sacs"')
    K.change('No modelled hide pads (their pores read as rivets and their edges as panel seams, the Board on v2); the hide\'s grown plates are paint (stage 5). Colour: dark olive flesh with hard chitin hide, bile yellow-green light; the openings dark inside with a dim bile glow at the floor',
             'R204 and the lore: the colour is fixed in the build; the picture renders the family\'s grey-amber anchor palette. R325: hard chitin with a little wet-flesh variety')
    K.change('Five launch openings on necks of flesh, one on the back at the stern, a pair high on the aft shoulders, a pair on the rim at the forward corners',
             'designs.md: five openings round the rim, evenly dispersed with wide stretches of plain flesh; the front view draws them round the axis, '
             'the plan round the disc; placed so each launches clear of every other part (fit check EXIT) and none sits in the vents\' jets. '
             'The job text said two openings; designs.md, the beauty and the sheet all draw five, so five are built (flagged to the Board)')
    K.change('The openings are drawn empty: a deep dark chamber 2.2 deep, a dim glow at its floor, nothing in it; 2.1 across, fat round lips on short necks 0.6 tall close to the rim (the Board on v1 note 3 and v2 note 5)',
             'Ryan, Nov 13: no pods shown; squadron capacity (hangar 3) is an internal fact, a brood chamber under each opening')
    K.change('One spine pore (bioplasma F): a small dark pinch where the front\'s cushioned folds meet, no ring lip; the small hole above it is a sense pit (an eye-hole that tastes)',
             'data.js b_brood has one bioplasma slot: one throat; blockout v3 (the Board on v2, notes 1 and 2): the v2 ring lip read as a porthole, so the mouth is a pinch; the front is rounded cushions between deep dark folds; blockout v4 (the Board on v3, note 2): six lobes, not eleven, uneven in width and swell, the folds curving round toward the mouth')
    K.change('The honeycomb is a sunk field of pores over the upper front (about a fifth of the top) in a raised rim; the spore cloud (spores T) is the ragged cluster at its front that leans toward the craft (a turret)',
             'the weapon-match table puts spores on a turning spore organ, and a turret the size of the field could not turn on a curved body; the three biggest pores fire the three shots of each volley. Blockout v2, the Board\'s note 4')
    K.change('Eighteen pale teardrop sacs in one spaced row low on the belly\'s edge (nine a side), each on a long thin neck that swells into the bulb, hanging well below the hull (blockout v2 note 5, v4 note 1)',
             'designs.md: a row of teardrop sacs, spore feed and regrowth flesh (regen 6); the picture\'s count (about fourteen) does not settle counts')
    K.change('Four pulse vents at the stern, the membranes cut to about 0.4 of the body\'s length',
             'factions.md: no nozzles, pulsing vents or trailing membranes; the picture\'s membranes are nearly as long again as the body, which would make '
             'the sac a small part of a 16.5 ship; cut so the whole ship is 16.5 front to membrane tip')
    K.change('Siphons added, a pair low on the flanks amidships and a pair low aft', 'a ship in space must turn; the picture shows none; siphons, not nozzles')
    K.change('Insides: a brood chamber under each opening, the spore store under the patch, the heart vat, two guts, spore feed stores over the sacs, regrowth tissue and the pulse bladder',
             'R209, R215: flesh, bone and organs through the whole body; the hangar is the body\'s own chambers')
    K.change('The middle tear B-2 runs at x 1.0, just behind the forward launch openings L4 and L5, instead of at x 1.95 through their aft rims; the frame hoop F3 moves from x 1.0 to 1.7, off the tear',
             'issue 3018 run 8 (Neon on FINAL3018R7): the old tear sliced the starboard forward bay ring into a hollow gap with loose flaps; x 1.0 is behind the L4/L5 pits (from x 1.5) and ahead of the siphon bodies Q1 (to x 0.93), the one gap between the forward openings and the siphons; the death seam check passes with the tear forced there')
    K.change('The stern tear B-3 runs at x -4.44, just behind the stern launch opening L1, instead of at x -3.65 through it; the stern piece is the stern cap with the four vents and the membranes',
             'issue 3018 run 4: under L1\'s open hole no plating lies over the insides, so the old tear left 146 inside triangles outside their piece (death seam check, PC final bake FINAL3018R3); L1\'s hole reaches back to x -4.2 and the vent mounts start at x -4.53, so this is the one place the stern tear has plating above it')
    K.change('The saddle runs into the softened front folds and all five bay necks, whose rolled lips have no open ends. G1 sits low on the solid ridge behind the pore field',
             'issue 3018 run 11: remove the stopping-short saddle, sharp cheeks, L1/L2 lip cracks and gun mount over the vents')
    K.open_item('The belly between the sacs is designed here; the sheet has no underside view')
