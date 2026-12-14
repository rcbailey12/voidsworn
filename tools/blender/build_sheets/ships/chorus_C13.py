# chorus_C13: the spitter, the Chorus destroyer (class Destroyer, 9.5 world units). Issue 1154, from the accepted concept of
# issue 631 (Ryan accepted it Nov 13 2026). Accepted pictures: contrib/muse/design/class_family_chorus_2026_11/
# chorus_C13_spitter_v7.jpg (beauty) and chorus_C13_spitter_sheet_v1.jpg (top, side and bow-on views, bow LEFT); designs.md
# governs where a picture differs.
# data.js b_spitter (Chorus spitter): bioplasma T, bioplasma F, torp F; ability regrow; regen 4; no shields; size 0.6.
# Designer of record: Opus (R205, R207). The concept guides; it is not traced. Built and judged from the WHOLE pictures first (R229).
# Read off the sheet (bow LEFT; about 125 px a unit on the top and side views): the body is 7.6 nose to vents, broad in the
# middle (widest at 55 percent), short at the tail, the trailing membranes on to the full 9.5; a rounded nose bulb with the
# prow gland in it; a lumpy back of knolls, two of them carrying vents; round bile sacs along the lower flanks and smaller
# sacs hanging under the belly. Length to beam 2.8 overall (C11 is 2.5, C10 5.2: the family's broad short hunter, smallest
# of the three).
# +X bow, +Y port, +Z up. Nose x = +4.75, vent mouths x = -2.95, membrane tips about x = -4.75.
import math

CODE = 'chorus_C13'
NAME = 'The spitter (Chorus destroyer)'
FACTION = 'The Chorus (chorus)'
CLASS = 'Destroyer'
LENGTH = 9.5
GAME = "data.js b_spitter (cls 'Destroyer'); length from godot/render/hull_table.gd CLS_LEN['Destroyer'] = 9.5"
BEAUTY = 'contrib/muse/design/class_family_chorus_2026_11/chorus_C13_spitter_v7.jpg'
KIT = 'chorus'
CONCEPT_SHEET = 'contrib/muse/design/class_family_chorus_2026_11/chorus_C13_spitter_sheet_v1.jpg'
CONCEPT_VIEWS = dict(top=dict(box=(20, 60, 1270, 660), largest=True, flip=False), side=dict(box=(20, 700, 1270, 1240), largest=True, flip=False))
CROPS = [('bow (the prow gland)', (100, 650, 1000, 1250)), ('midships (dorsal glands and sacs)', (550, 100, 1450, 1050)),
         ('stern (spine bed and membranes)', (1150, 30, 1920, 900))]
SHEET = dict(version=2, round='shaping pass v2 (issue 1154, the Board on v1)', date='2026-11-19', blend='opus1154\\chorus_C13',
             before='First full layout', before_note='The first complete C13 layout with the Chorus kit, run through the check before any fix.')

PEXP = (2.0, 1.85)    # round over the back, round in the belly: no flat faces (the family's rule from PR 628)
WOBBLE = (0.12, 3.4)  # lumpier than C11: the spitter is the scarred, asymmetric one
# (x, half-width port, half-width starboard, z bottom, z top): a rounded nose bulb, a slight waist behind it, broad in the
# middle, short at the tail; port a little fuller than starboard (asymmetric, as the picture)
KEY = [
    (4.4, 0.42, 0.41, -0.52, 0.12),
    (4.1, 0.68, 0.66, -0.72, 0.36),
    (3.5, 0.8, 0.76, -0.82, 0.52),
    (2.7, 1.0, 0.95, -0.97, 0.74),
    (1.7, 1.26, 1.2, -1.15, 1.02),
    (0.6, 1.42, 1.35, -1.28, 1.24),
    (-0.5, 1.45, 1.38, -1.3, 1.28),
    (-1.5, 1.3, 1.24, -1.2, 1.15),
    (-2.25, 0.98, 0.94, -0.92, 0.88),
    (-2.75, 0.66, 0.63, -0.62, 0.6),
    (-3.0, 0.45, 0.44, -0.42, 0.42),
]


def dense(key, step=0.32):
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


HULL = dense(KEY, step=0.06)   # issue 1291: fine stations, so the folds grown into the skin hold their shape
# the glands: (id, slot, mouth point, aim, opening radius, knoll radius, spines)
GLAND_R = 0.25
GLANDS = (
    ('W1', 'F', (4.52, 0.02, 0.02), (0.92, 0.0, 0.38), 0.25, 0.5, 14),     # the prow gland, low in the nose bulb behind its round front
    ('W2', 'T', (1.75, 0.2, 1.48), (0.3, 0.12, 0.95), GLAND_R, 0.62, 16),  # the fore dorsal knoll
    ('W3', 'T', (-0.1, -0.26, 1.72), (0.0, -0.1, 0.99), GLAND_R, 0.68, 16),  # the great dorsal knoll amidships (aimed straight up: the stage 4 audit refuses a gun aimed backward)
)
# bile sacs on the lower flanks: (x, section angle, radius) per side; port and starboard differ (asymmetric)
SACS = {1: ((2.5, -0.55, 0.4), (1.2, -0.32, 0.7), (-0.45, -0.52, 0.68), (-1.85, -0.3, 0.48)),
        -1: ((2.3, -0.4, 0.44), (0.75, -0.58, 0.7), (-0.85, -0.32, 0.62), (-2.1, -0.6, 0.38))}
HANGING = ((1.85, 0.25, 0.38), (0.1, -0.22, 0.46), (-1.45, 0.25, 0.4))   # (x, y, radius): sacs hanging under the belly
VENTS = ((0.0, 0.18, 0.16), (0.36, -0.16, 0.14), (-0.36, -0.16, 0.14))  # (y, z, radius) at the stern
# issue 3956 (Ryan, Dec 14, R547 at fixed_1214_chorus3: "I still see the obvious seams and it doesn't look like the parts are
# fully grown or integrated out. It looks like they're just emerging or placed on top and then covered with a ring"): the
# issue 3938 collar sheets laid round each knoll and sac, and the skin_ride that flattened the bands under them, are gone.
# The hull's own skin swells into each organ before grow() bands it, so the one banded hide runs unbroken up every boss.
# dorsal knolls (W2, W3, the spine bed SB1): the skin rides BOSS_LIFT over the knoll (the knoll becomes the boss's core, sunk
# BOSS_TUCK under it away from the vent) and runs down into the body in a smooth fillet BOSS_K wide
BOSS_LIFT, BOSS_K, BOSS_TUCK = 0.035, 0.36, 0.10
# flank sacs: the skin swells into a broad low shoulder round each sac's foot and runs on under its dome, SAC_SINK under the
# sac's skin there: grow() lifts the skin under a sac again (the kit's sac shoulder, up to a fifth of its radius), so the
# skin stays inside the dome and the sac rises cleanly out of the swelling instead of the skin poking through it
SAC_SINK, SAC_K = 0.30, 0.6


def _smax(a, b, k):
    """issue 3956: polynomial smooth maximum of a and b over a blend width k (equal heights rise k / 4)"""
    h = max(0.0, min(1.0, 0.5 + 0.5 * (b - a) / k))
    return a * (1 - h) + b * h + k * h * (1 - h)


def organ_heights(obs, centre, axis, NA=96, step=0.02, reach=3.0, hole=0.0, drop=2.0):
    """issue 3956: the organ's outer surface as a height field over its foot: for each bearing round `axis` (NA of them) and
    each distance from it (every `step`), the height along the axis where a ray straight down the axis first meets the
    organ (obs, world space). Past the organ's edge on a bearing the height falls away `drop` per unit, so a skin blended
    with it eases off instead of stopping at a step. Inside `hole` (the vent's opening) the rim height is held. Returns
    height(point) for a world point, or None past the field."""
    import math
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    V, F = [], []
    for ob in obs:
        o = len(V); V += [ob.matrix_world @ v.co for v in ob.data.vertices]
        F += [tuple(o + i for i in p.vertices) for p in ob.data.polygons]
    tree = BVHTree.FromPolygons(V, F)
    c0 = Vector(centre); ax = Vector(axis).normalized()
    u = ax.orthogonal().normalized(); v = ax.cross(u)
    R = max(((p - c0) - ax * (p - c0).dot(ax)).length for p in V)
    NR = int(R / step) + 2
    top = max((p - c0).dot(ax) for p in V) + 0.5
    grid = []
    for j in range(NA):
        a = 2 * math.pi * j / NA
        dr = u * math.cos(a) + v * math.sin(a)
        row = []
        for i in range(NR):
            loc, nrm, _f, _d = tree.ray_cast(c0 + dr * (i * step) + ax * top, -ax, top + reach)
            row.append(None if loc is None or nrm.dot(ax) <= 0.05 else (loc - c0).dot(ax))
        # hold the rim height across the vent's opening; past the organ's edge the height falls away
        i_in = int(math.ceil(hole / step))
        if hole and i_in < NR and row[i_in] is not None:
            for i in range(i_in):
                row[i] = row[i_in]
        last = max([i for i, h in enumerate(row) if h is not None] or [0])
        for i in range(NR):
            if row[i] is None:
                row[i] = (row[last] if row[last] is not None else -reach) - drop * (i - last) * step
        grid.append(row)

    def height(p):
        d = Vector(p) - c0; t = d.dot(ax); lat = d - ax * t; rho = lat.length
        if rho >= (NR - 1) * step:
            return None
        a = math.atan2(lat.dot(v), lat.dot(u)) % (2 * math.pi)
        fj = a / (2 * math.pi) * NA; j0 = int(fj) % NA; j1 = (j0 + 1) % NA; wj = fj - int(fj)
        fi = rho / step; i0 = int(fi); wi = fi - i0
        return ((grid[j0][i0] * (1 - wi) + grid[j0][i0 + 1] * wi) * (1 - wj)
                + (grid[j1][i0] * (1 - wi) + grid[j1][i0 + 1] * wi) * wj)
    return height


def swell_hull(K, obs, centre, axis, lift, k, reach=1.2, hole=0.0):
    """issue 3956: the hull's own skin swells into an organ (obs) along its axis: each skin vertex facing out along the axis
    and within `reach` of the organ's centre along it is raised to the smooth maximum (blend width k) of where it lies and
    the organ's surface plus `lift` (negative: the skin stays that far under the organ). Run in build(), before the
    armour's grow() bands the skin, so the bands and striations run up the swelling as one hide. Moves only outward.
    Returns (vertices moved, the greatest rise)."""
    import kit as _k
    from mathutils import Vector
    height = organ_heights(obs, centre, axis, hole=hole)
    body = K.coll.objects[K.code + '_hull']
    M = body.matrix_world; Mi = M.inverted()
    ax = Vector(axis).normalized(); c0 = Vector(centre)
    moved, rise = 0, 0.0
    for vt in body.data.vertices:
        p = M @ vt.co
        t = (p - c0).dot(ax)
        if abs(t) > reach:
            continue
        # the far side of the body, and skin turned away from the organ, stay as they are: eased off by the section's own
        # outward direction, which turns smoothly over the skin (the lumpy skin's vertex normals would leave spikes)
        s_ = _k.sec_at(K.hull_sections, p.x); od = Vector((0.0, p.y, p.z - (s_[3] + s_[4]) / 2))
        w = max(0.0, min(1.0, (od.normalized().dot(ax) - 0.15) / 0.35)) if od.length > 1e-9 else 0.0
        if w <= 0:
            continue
        h = height(p)
        if h is None:
            continue
        nt = t + (_smax(t, h + lift, k) - t) * w * w * (3 - 2 * w)
        if nt > t + 1e-5:
            vt.co = Mi @ (p + ax * (nt - t)); moved += 1; rise = max(rise, nt - t)
    body.data.update()
    return moved, rise


def tuck_core(obs, centre, axis, keep_r, depth):
    """issue 3956: a knoll swallowed by the swelled skin sinks `depth` down its axis, eased in from the vent (inside keep_r of
    the axis it stays, under the lip ring), so no knoll face shows through the bands' troughs over it"""
    import math
    from mathutils import Vector
    c0 = Vector(centre); ax = Vector(axis).normalized()
    for ob in obs:
        M = ob.matrix_world; Mi = M.inverted()
        for vt in ob.data.vertices:
            p = M @ vt.co; d = p - c0; rho = (d - ax * d.dot(ax)).length
            w = max(0.0, min(1.0, (rho - keep_r) / (0.5 * keep_r))) if keep_r > 0 else 1.0
            w = w * w * (3 - 2 * w)
            if w > 0:
                vt.co = Mi @ (p - ax * depth * w)
        ob.data.update()


def grow_snapshot(K, store):
    """issue 3956: call before plates.armadillo. The armour's finish then runs this first, so the skin is copied just before the
    kit's grow() moves it (grow_relax reads the copy). The same pair as chorus_C14's: sheet only (R584)"""
    finish = K.finish

    def finish_then_snapshot():
        finish()
        body = K.coll.objects[K.code + '_hull']
        store['before'] = [v.co.copy() for v in body.data.vertices]
    K.finish = finish_then_snapshot


def grow_relax(K, store, zone, iters=6, lam=0.5):
    """issue 3956: call after plates.armadillo. The kit's grow() recesses the bands into the skin cell by cell, and where a
    cell is held off by an organ next to one that is not, its recess stops in a stair step: with no collar over them any
    more, on the swelled shoulders round the flank sacs those read as jagged shards. Inside `zone` (weight 0 to 1 at each
    skin point, taken before grow()) grow()'s own move of each skin vertex is relaxed toward its neighbours' (iters passes of
    lam), so the steps ease into slopes; the bands keep their depth and lips. The kit's grow() is untouched. Prints a RELAX
    line: vertices relaxed and the greatest change."""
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


def build(K):
    import kit as _k
    from mathutils import Vector
    import bpy as _bpy
    import random
    import sys
    if _k._KITS not in sys.path:
        sys.path.append(_k._KITS)
    from chorus import plates, body
    from chorus.armour_variants import active_variant
    grown = active_variant() == 'C1+A3b'
    HP = _k.HP
    rnd = random.Random(1154)
    plates.register(_k)   # the armour shell's materials (R341)

    # issue 1291 (Ryan, Nov 20: a full body rebuild): lumpy fused swellings and deep folds grown into the skin itself (the
    # concept's mass of flesh); calm round the glands' knolls, the spine bed and the siphons
    calm = [(1.6, 1.45, 0.55), (-0.15, 1.8, 0.6), (-1.55, 1.75, 0.5), (3.55, -0.15, 0.5), (3.55, math.pi + 0.15, 0.5),
            (-2.45, 0.35, 0.45), (-2.45, math.pi - 0.35, 0.45)]
    calm += [(x, th if sd > 0 else math.pi - th, rr * 1.6) for sd in (1, -1) for (x, th, rr) in SACS[sd]]   # the sacs are their own bulges
    K.wob_fn = body.field(1291, 4.3, -2.8, swell=26, folds=30, wrinkles=150, sweeps=44, depth=0.19, keep=calm,
                          shell=(3.75, -2.35, plates.WRAP))   # the armadillo shell below: no creases under it
    hull = K.hull(HULL, 'flesh', shell=0.22, rounded=True, pexp=PEXP, n=160, smooth=True, wobble=WOBBLE)
    K.mass('Hull: the broad lumpy body', hull, 'dark olive flesh', note='a rounded nose bulb, broad in the middle, short at the tail')
    K.mark('body', 'hull', ['ridge', 'fold', 'pore'])
    K.mark('hide', 'plate', ['pad', 'pore'])

    def side_th(th, side):
        return th if side > 0 else math.pi - th

    # ---------------- the spine glands (the two spine volleys) ----------------
    for fid, slot, mouth, aim, r, rk, ns in GLANDS:
        a = Vector(aim).normalized(); L_ = 0.95
        root = Vector(mouth) - a * L_
        what = ('the prow gland: a knoll grown into the nose bulb, a puckered vent at its crown, short spines round it; it spits forward' if slot == 'F' else
                'a dorsal spine gland: a puckered vent at the crown of a knoll on the back, short spines out of the knoll round it; it faces up and spits every way')
        K.spinal(fid, tuple(root), L_, r=r, slot=slot, weapon='bioplasma', inv='glands_f' if slot == 'F' else 'glands_t', style='gland', aim=tuple(a),
                 band=(-10, 0, 10, 20) if slot == 'F' else (20, 35, 50, 70), knoll=rk, spines=ns, seed=40 + int(fid[1:]), gland_at=0.5, note=what)
        if grown:
            for suf in ('%s_mount_flesh' % fid, '%s_mount_flesh2' % fid):
                ob_ = _bpy.data.objects.get(suf)
                if ob_ is not None:
                    ob_.data.materials[0] = _k.mat('carapace')
        K.mass('Spine gland %s' % fid, _bpy.data.objects['%s_mount_flesh' % fid], 'flesh knoll', note=what.split(':')[0])
        # R341 (Ryan, Nov 19: close the gaps round the open skin): a ring of scutes round the gland knoll's lower slopes, under
        # its spines; the vent and the spines stay open

    # issue 3828 (Neon r2/r3, W1): the nose skin ran across the prow gland's crater just under its rim, so the bowl showed a
    # strip of hull. Hull vertices inside a crater cup are sunk down the vent axis below the bowl's floor; they all sit inside
    # the knoll, which hides the hull there.
    hv = hull.data.vertices
    Mi = hull.matrix_world.inverted()
    for fid, slot, mouth, aim, r, rk, ns in GLANDS:
        a = (Mi.to_3x3() @ Vector(aim)).normalized(); m = Mi @ Vector(mouth)
        for v in hv:
            q = v.co - m; t = q.dot(a); rr_ = (q - a * t).length
            if -0.70 * r < t < 0.05 * r and rr_ < r * 1.0:
                v.co = v.co - a * (t + 0.80 * r)
    hull.data.update()

    # Seed pod (#1988). The root grows up into the chin. Its cavity stays
    # below the nose skin, clear of the spine sac, W1 teeth and both siphons.
    chin = (4.64, 0, -1.02)
    organ = K.emit('L1', HP.bow_launcher(), HP.frame(chin, (1, 0, 0), (0, 0, 1)), 'seed_pocket', keep=False)
    mouth = organ.fit['exits'][0]
    tip, axis, radius = tuple(mouth['pos'][1]), tuple(mouth['axis'][1]), mouth['radius']
    lane = dict(apex=tip, dir=axis, u=(0, 1, 0), w=(0, 0, 1), hu=radius + .04, hw=radius + .04,
                half=3., length=K.length * .8, what='firing lane')
    aperture = dict(pos=tip, dir=axis, r=radius, length=K.length * .8, cone=4., what='seed pocket',
                    launch_along_bore=True)
    K.fitdata.append(dict(id='L1', kind='launcher', slot='F', lanes=[lane], apertures=[aperture]))
    K.features.append(dict(id='L1', kind='launcher', what='muscular seed pocket below the spine gland',
                           count=1, pos=chin, aim=(0., 0.), slot='F', weapon='torp', src='designed',
                           note='Single seed pod, straight ahead', muzzle=[tip], normal=axis, fixed=True,
                           inv=['seed_pocket']))
    K.change('A recessed seed pocket grows from the chin', 'Godot added a forward torp slot in #1988.')

    # ---------------- the spine bed (regrowth of spent spines) ----------------
    pos, nrm = K.hpt(-1.55, math.pi / 2 + 0.18, out=-0.12)
    K.organ('SB1', HP.spine_bed(0.58, spines=15, seed=7), pos, nrm, fwd=(1, 0, 0), inv='spine_bed', what='spine bed, 1.2 across',
            note='a knoll aft of the glands studded with growing spines: the spent spines regrow here (regrow, regen 4)')
    if grown:
        ob_ = _bpy.data.objects.get('SB1_mount_flesh')
        if ob_ is not None:
            ob_.data.materials[0] = _k.mat('carapace')
    K.mass('Spine bed', _bpy.data.objects['SB1_mount_flesh'], 'flesh knoll', note='the knoll aft of the dorsal glands')
    # the lumps of the back and shoulders: knolls of grown flesh between the glands (the picture's lumpy mass)
    items = []
    # issue 1291: the lumps now grow in the skin (body.field); a few low knolls stay on the shoulders, blended into the carapace under C1+A3b
    for k, (x, th, rr) in enumerate(((2.6, 0.25, 0.42), (0.6, 0.15, 0.5), (-1.0, 0.3, 0.45), (2.3, 2.95, 0.4), (0.1, 2.9, 0.5), (-1.3, 2.8, 0.42))):
        pos, nrm = K.hpt(x, th, out=-rr * (0.55 if grown else 0.45))
        items.append((HP.knoll(rr, seed=70 + k, armour=False), HP.frame(pos, (1, 0, 0), nrm)))
    K.grown_hull('knolls', items, inv='knolls', kind='knoll')
    if grown:
        for suf in ('knolls_flesh', 'knolls_flesh2'):
            ob_ = _bpy.data.objects.get(suf)
            if ob_ is not None:
                ob_.data.materials[0] = _k.mat('carapace')
    K.mass('Back and shoulder knolls', _bpy.data.objects['knolls_flesh'], 'flesh', note='lumps of grown flesh over the back and shoulders')

    # ---------------- the bile sacs (round, along the lower flanks) and the hanging sacs ----------------
    caps = []   # round F (Ryan, Nov 20: armour across the entire body): the shell's caps over the flank sacs, their crowns open
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        for i, (x, th, rr) in enumerate(SACS[side]):
            pos, nrm = K.hpt(x, side_th(th, side), out=0.0)
            fid = 'S%d%s' % (i + 1, sn)
            caps.append(((fid + '_',), tuple(pos), tuple(nrm), rr * 1.12, 1.25, 0.45))
            K.organ(fid, HP.sac(rr * 1.12, h=rr * 1.1, seed=60 + 2 * i + (side > 0), kind='sac', glow=1, rim=0.45, armour=True, window='slit'), pos, nrm, fwd=(1, 0, 0), inv='bile_sacs',
                    what='bile sac, %.1f across' % (2 * rr), note='a round bile sac bulging from the lower flank; it swells before a volley')
            K.mass('Bile sac %d (%s)' % (i + 1, 'port' if side > 0 else 'starboard'), _bpy.data.objects['%s_mount_flesh' % fid], 'flesh dome')
    for a_, b_ in (('S1p', 'S2p'), ('S2p', 'S3p'), ('S3p', 'S4p'), ('S1s', 'S2s'), ('S2s', 'S3s'), ('S3s', 'S4s'), ('S2s', 'H2'), ('S2p', 'H1'), ('S3p', 'H3')):
        K.allow_touch(a_, b_, 'the bile sacs grow in a cluster along the flank, swelling into each other (the picture\'s merged sacs)')
    for i, (x, y, rr) in enumerate(HANGING):
        s = _k.sec_at(HULL, x); zb = s[3]
        th = -math.pi / 2 + (0.2 if y > 0 else -0.2)
        pos, nrm = K.hpt(x, th, out=-0.06)
        fid = 'H%d' % (i + 1)
        if grown:
            # Issue 3551 r2: reshape dangling belly globes into swept-aft hull-hugging armored ventral reserve pods.
            pod_ax = (Vector(nrm) * 0.90 + Vector((-0.16, 0, -0.35))).normalized()
            part = HP.armoured_pod(rr * 1.05, length=rr * 2.35, height=rr * 0.78, width=rr * 0.82,
                                   seed=80 + i, kind='sac', dorsal_sign=0, glow=1, window='slit')
            K.organ(fid, part, pos, pod_ax, fwd=(1, 0, 0), inv='hanging_sacs',
                    what='armored ventral reserve pod, %.1f long' % (2.35 * rr),
                    note='swept-aft hull-hugging armored chitin bile-reserve pod tucked along the ventral keel')
            K.mass('Ventral reserve pod %d' % (i + 1), _bpy.data.objects['%s_mount_flesh' % fid], 'armored chitin pod')
            caps.append(((fid + '_',), tuple(pos), tuple(pod_ax), rr * 1.05, 1.50, 0.30))
        else:
            hang = (Vector(nrm) * 0.4 + Vector((0, 0, -1))).normalized()
            K.organ(fid, HP.sac(rr * 1.1, h=rr * 1.4, seed=80 + i, kind='sac', glow=1, rim=0.45, hang=1.35, creases=5, veins=5, window='slit'), pos, hang, fwd=(1, 0, 0), inv='hanging_sacs',
                    what='hanging sac, %.1f across' % (2 * rr), note='a bile sac hanging under the belly: the spitter\'s deep reserve')
            K.mass('Hanging sac %d' % (i + 1), _bpy.data.objects['%s_mount_flesh' % fid], 'flesh sac')

    # ---------------- siphons ----------------
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        pos, nrm = K.hpt(3.55, side_th(-0.15, side), out=-0.03)
        K.thruster('Q1' + sn, tuple(pos), tuple(nrm), r=0.17, inv='siphons', note='siphon behind the nose: swings the bow')
        pos, nrm = K.hpt(-2.45, side_th(0.35, side), out=-0.03)
        K.thruster('Q2' + sn, tuple(pos), tuple(nrm), r=0.15, inv='siphons', note='siphon aft: swings the stern')

    # ---------------- the vents and their trailing membranes (engines) ----------------
    for k, (y, z, r) in enumerate(VENTS):
        od = (0, 0.2, 1) if k == 0 else (0, 0.6 if y > 0 else -0.6, -0.8)
        K.engine('E%d' % (k + 1), (-3.25, y, z), r, 0.6, bell=1.0, body_r=r * 1.35, inv='vents', src='picture',
                 kw=dict(trail='veil', trails=2, trail_len=1.45, out_dir=od, seed=k + 3, veil=3.0, fan=0.785, splay=26.0, clean_veil=grown),
                 note='pulse vent with two wide trailing veils, fanned away from the stern\'s centre')
    K.mass('Vents', _bpy.data.objects['E1_mount_flesh'], 'flesh', note='three pulse vents at the short stern')

    # ---------------- grown detail on the hull ----------------
    # R341 (Ryan, Nov 19): the whole body is armoured, so the skin folds, the pore fields, the flank veins and the scar patches of
    # v2 are gone: they lay where the scutes now lie. The wet hide shows only in the sockets round the fittings and between scutes.

    # ---------------- the armour shell (R341): banded scutes over the whole body, every fitting in an open socket ----------------
    # issue 1291 (Ryan, Nov 20: "mix of b and c"): an armadillo shell of grown chitin bands over the back and upper flanks,
    # broken round the glands, the spine bed and the siphons, the hide gathered at its edges; and chitin grown into the flesh in
    # small fused clusters on the lower flanks, between the sacs
    # round F (Ryan, Nov 20 07:00 CT: "armor more across the entire ship body, not just at the top"): the bands wrap from the
    # top down both flanks to the edge of the belly (section angle -1.2, about 70 degrees below the beam), and the fused chitin
    # clusters move from the lower flanks to the strip of belly the bands leave open
    # Ryan, Nov 20 4:18 PM CT ("cover the chorus ships in armor almost everywhere"): the bands now wrap to the keel (the kit
    # default plates.WRAP), the belly clusters are gone, and C13 takes the kit's close_gaps like every other hull
    boss_skip = ()
    if grown:
        # issue 3956: the hull's own skin swells into the dorsal knolls (W2, W3, the spine bed SB1) and the eight flank sacs before
        # the armour's grow() bands it, so one banded hide runs unbroken from the body up every boss to the vent's lip; the
        # knolls sink under the swelling (their pores and spine sockets with them) and stop holding the bands off, the vents
        # open straight through the skin under their puckered lips, and the sacs rise out of a broad shoulder of the same skin
        swollen = []
        for fid, slot, mouth, aim, r, rk, ns in GLANDS:
            if slot != 'T':
                continue   # W1 sits in the nose bulb (its issue 3828 r4 pass stays as it is)
            a = Vector(aim).normalized(); L_ = 0.95
            c_ = Vector(mouth) - a * L_ + a * (L_ * 0.98 - rk * 0.92)   # the knoll's centre (parts.spinal, style 'gland')
            core = [_bpy.data.objects['%s_mount_flesh' % fid]]
            swollen.append((fid,) + swell_hull(K, core, c_, a, BOSS_LIFT, BOSS_K, hole=r * 1.1))
            tuck_core(core + [_bpy.data.objects['%s_mount_pore' % fid]], c_, a, r * 1.6, BOSS_TUCK)
            print('[open_hull] %s: %d faces cut' % (fid, K.open_hull(mouth, a, r * 1.08, keep_grp=fid)))
        sb_pos, sb_nrm = K.hpt(-1.55, math.pi / 2 + 0.18, out=-0.12)
        core = [_bpy.data.objects['SB1_mount_flesh']]
        swollen.append(('SB1',) + swell_hull(K, core, sb_pos, sb_nrm, BOSS_LIFT, BOSS_K))
        tuck_core(core + [_bpy.data.objects['SB1_mount_pore']], sb_pos, sb_nrm, 0.0, BOSS_TUCK)
        for side in (1, -1):
            for i, (x, th, rr) in enumerate(SACS[side]):
                fid = 'S%d%s' % (i + 1, 'p' if side > 0 else 's')
                pos, nrm = K.hpt(x, side_th(th, side), out=0.0)
                swollen.append((fid,) + swell_hull(K, [_bpy.data.objects['%s_mount_flesh' % fid]], pos, nrm, -SAC_SINK, SAC_K))
        for fid, n_, rise in swollen:
            print('SWELL %s: %d skin vertices raised, up to %.3f' % (fid, n_, rise), flush=True)
        # the knolls' own skin, pores and spine sockets are under the swelling now: they no longer hold the bands off
        boss_skip = tuple('%s_mount_%s' % (f, m) for f in ('W2', 'W3', 'SB1') for m in ('flesh', 'pore', 'tissue', 'bone'))
        K.change('The body\'s own skin swells into smooth raised bosses round the dorsal vents (W2, W3) and the spine bed, and into broad shoulders under the eight flank sacs, before the armour bands are grown, so the one banded hide runs unbroken up each boss to the vent\'s puckered lip; each vent opens straight through the skin. The separate collar sheets of issue 3938 and the flattened skin under them are gone',
                 'issue 3956 (Ryan, Dec 14, R547 at fixed_1214_chorus3): "I still see the obvious seams ... It looks like they\'re just emerging or placed on top and then covered with a ring instead of being a unified thing". '
                 'Built in this sheet only (R584): the shared Chorus kit is untouched, so the approved C11, C12 and CS1BA2 stay current')
    relax = {}
    if grown:
        grow_snapshot(K, relax)
    plates.armadillo(K, _k, 3.75, -2.35, seed=1343, band=0.46, lap=1.45, thick=0.075, skip=boss_skip,
                     note='armadillo bands of grown chitin wrapping the body down to the keel, lips aft; broken round the glands, spine bed, sacs and siphons; hide rolled at the edges')
    if grown:
        # issue 3956: grow()'s stair steps are relaxed on the swelled shoulder round each flank sac (the knolls keep their
        # bands sharp up to the vents' lips)
        rz = [(Vector(K.hpt(x, side_th(th, sd), out=0.0)[0]), rr * 1.6) for sd in (1, -1) for (x, th, rr) in SACS[sd]]

        def zone(p):
            w = 0.0
            for c, r0 in rz:
                e = max(0.0, min(1.0, ((p - c).length - r0) / 0.5))
                w = max(w, 1.0 - e * e * (3 - 2 * e))
            return w
        grow_relax(K, relax, zone)
    plates.dome_caps(K, _k, caps, seed=1345, flat=True,
                     note='flat grown chitin caps over the flank sacs, two rings of thin plates lying close, the bile slits open at each crown (round G)')

    # ---------------- colour zones ----------------
    K.colour('dark olive flesh, callused olive hide (paint stage)', 4.75, -2.95, 'whole body')
    K.colour('pale ochre bone', 4.7, -2.0, 'the spines of the glands and the spine bed')
    K.colour('raw transition tissue', 4.7, -2.0, 'the vent lips and the spine collars')
    K.colour('bile yellow-green light', 4.7, 0.0, 'deep in the three gland vents')
    K.colour('bile yellow-green light', -2.95, -4.75, 'the vents and the membranes\' roots')
    K.colour('dim bile', 3.0, -2.5, 'the sac windows')
    K.colour('brown keratin scutes over warm brown hide (R341)', 4.45, -2.8, 'the armour shell, belly to back')

    # ---------- INSIDE: flesh, bone and organs ----------
    K.septum('lower', -0.75, 4.1, -2.5)
    K.septum('upper', 0.55, 3.6, -2.4)
    for i, x in enumerate((4.05, 3.35, 2.6, 1.8, 0.95, 0.1, -0.75, -1.6, -2.35)):
        K.hoop('F%d' % i, x)
    K.organ_room('spine_sac_f', 'gland', (3.7, 0.0, -0.1), (0.5, 0.42, 0.36), note='the prow gland\'s spine sac and bile gland: the forward volley\'s magazine', seed=1)
    K.organ_room('spine_sac_t1', 'gland', (2.0, 0.15, 0.95), (0.42, 0.38, 0.28), note='the fore dorsal gland\'s spine sac', seed=2)
    K.organ_room('spine_sac_t2', 'gland', (0.3, -0.2, 1.05), (0.48, 0.42, 0.25), note='the great dorsal gland\'s spine sac', seed=3)
    K.organ_room('ganglion', 'ganglion', (2.9, 0.0, 0.25), (0.42, 0.35, 0.28), note='the Node: the knot of nerve that aims the glands', seed=4)
    K.organ_room('heart_vat', 'vat', (0.7, 0.0, 0.05), (0.75, 0.6, 0.5), note='the heart vat: the core (hp_core), lit bile-green', seed=5)
    K.organ_room('bile_main', 'gland', (1.1, 0.0, -0.74), (1.05, 0.7, 0.3), note='the main bile store, fed by the flank sacs', seed=6)   # issue 3956: lifted 0.06 and trimmed, so grown skin keeps it covered
    for i, (x, sg) in enumerate(((1.0, 1), (-0.75, 1), (0.7, -1), (-1.0, -1))):
        K.organ_room('bile_store_%d' % i, 'gland', (x, sg * 0.82, -0.45), (0.4, 0.28, 0.26), note='the bile store behind a flank sac', seed=10 + i)
    K.organ_room('gut', 'gut', (-0.6, 0.0, -0.3), (1.0, 0.7, 0.45), note='the gut', seed=20)
    K.organ_room('regrowth_p', 'organ', (-1.5, 0.75, 0.45), (0.42, 0.32, 0.26), note='regrowth tissue (regen 4)', seed=21)
    K.organ_room('regrowth_s', 'organ', (-1.5, -0.75, 0.45), (0.42, 0.32, 0.26), note='regrowth tissue', seed=22)
    K.organ_room('pulse_bladder', 'engroom', (-2.25, 0.0, 0.0), (0.45, 0.42, 0.36), note='the pulse bladder: fills and squeezes the three vents (the engine room)', seed=23)
    K.armour('nose bulb and prow gland', 0.32, 'the thickest flesh, over the prow gland\'s root')
    K.armour('back (the dorsal knolls)', 0.28, 'knoll flesh over the spine sacs')
    K.armour('flanks and sacs', 0.2, 'thin over the sacs: they rupture first')
    K.armour('belly', 0.2, '')
    K.armour('stern', 0.18, '')
    # two break lines (Destroyer: 2), torn by the Chorus rule: sacs rupture first, then the body tears open on ragged lines
    K.break_line('B-1', 3.0, 'behind the nose bulb: the prow gland and the nose tear away, opening the spine sac and the Node',
                 path=[(3.3, 6.0), (3.3, 2.2), (2.8, 1.2), (3.2, 0.3), (2.75, -0.7), (3.15, -1.6), (2.85, -6.0)])
    K.break_line('B-2', -1.3, 'behind the great dorsal knoll: the stern tears away through the gut and the regrowth tissue, the aft sacs bursting first',
                 path=[(-1.1, 6.0), (-1.1, 2.4), (-1.55, 1.3), (-1.15, 0.3), (-1.6, -0.8), (-1.2, -2.3), (-1.2, -6.0)])   # 0.35 aft of v2: the stage 4 audit found the great gland W3 across it
    K.inside.append(dict(kind='note', name='insides', note='Flesh, bone and organs through the whole body (R215), hidden until a piece breaks: bone hoops for frames, '
                                                          'membrane septa for decks, organs and chambers that never reach the skin. The Chorus bursts and tears: sacs rupture first, '
                                                          'then the body tears open along ragged lines (R186).'))
    K.point('core', 'hp_core', (0.7, 0.0, 0.05))
    # three breach anchors (Destroyer base 3; the Chorus extra is for the big ones only): prow, mid, engine, alternating sides
    for i, (x, th, sec, side) in enumerate(((3.6, 0.2, 'prow', 1), (0.5, -0.1, 'mid', -1), (-2.72, 0.62, 'eng', 1))):
        pos, nrm = K.hpt(x, side_th(th, side), out=0.02)
        K.point('breach', 'hp_breach_%d' % i, tuple(pos), side='port' if side > 0 else 'stbd', section=sec, note='open hide between the sacs')
    K.rcs_from_thrusters()
    # boarding origins (export7: one port, one starboard on the mid hull): where a boarding party leaves the body
    for i, side in enumerate((1, -1)):
        pos, nrm = K.hpt(1.3, side_th(0.45, side), out=0.02)
        K.point('board', 'hp_board_%d' % i, tuple(pos), side='port' if side > 0 else 'stbd')

    # ---------- changed from the picture (designer's decisions, R207) ----------
    if grown:
        from chorus import identity
        identity.after_armour(K, _k, .66,
            # The narrow eyebrow over W1 and the high strip between the two dorsal glands.
            stations=((3.84, .31, 1.04, .52), (2.58, .46, 1.00, .68),
                      (2.04, .50, .96, .48), (1.51, .48, .99, .45),
                      (1.00, .37, 1.03, .59), (-1.96, .32, .79, .56)),
            # issue 3956 (Ryan, R547 at fixed_1214_chorus3): no dorsal crowns. Their crest shields, horn keels and sinews sat as
            # loose knots on the pleats between the two dorsal vents (the same nubbins as C10's); the swept pleats stay
            crowns=())

    K.change('Colour: bile yellow-green light over dark olive flesh, pale ochre bone', 'R204 and the lore: the colour is fixed in the build; the picture\'s hide is grey-brown with amber light')
    K.change('Three spine glands: one in the nose bulb (bioplasma F) and two on the dorsal knolls (both mounts of bioplasma T)',
             'data.js b_spitter has two bioplasma slots; the picture shows three vents (nose, fore knoll, great knoll). The two dorsal vents share the all-round slot, '
             'two muzzles for its two shots, so each fires on every volley (R241 SPLIT)')
    K.change('The dorsal glands are fixed organs facing up, not turrets', 'the slot is all round (T); a vent at the crown of a knoll spits every way at once, as C11\'s mane reaches '
             'every way (the Board\'s reading of R241 for organs, weapon_match FITS bioplasma: fixed)')
    K.change('Spines only round the three vents and on one spine bed aft of them; the long quills at the stern quarter and under the stern are cut',
             'every part has a job (R221): the spines round a vent are the shot it spits, the bed regrows them; the stern quills had none and would sit in the vents\' wash')
    K.change('Bile sacs: four a side along the lower flank, port and starboard at different sizes, three more hanging under the belly',
             'the picture\'s round sacs; uneven sides keep the asymmetric, scarred read (designs.md); every sac stores bile for the volleys')
    K.change('Three pulse vents with two wide veils each at the short stern (the kit\'s veil trail, shared with C12, R333)', 'factions.md: no nozzles; the picture\'s three glow points and ragged membranes. The veils are cut '
             'to about 1.4 so the ship is 9.5 nose to veil tip, and fanned so none hangs in a neighbour\'s jet')
    K.change('An armour shell of banded overlapping keratin scutes over the whole body; the knolls capped in scute rings; the skin folds, pore fields, '
             'flank veins and scar patches of v2 removed', 'Ryan, Nov 19 (R341): the Chorus armour covers the entire body like a pangolin or armadillo, '
             'minus the spine, maw, engines and weapons; the glands, sacs, siphons, vents and spine bed stand in open sockets')
    K.change('Siphons added, a pair forward and a pair aft', 'a ship in space must turn; the picture shows none')
    K.change('Boarding origins on the upper flanks at x 1.3, though b_spitter carries no tendril', 'the export contract needs one boarding origin a side on every ship (check_export.py); the stinger variant (b_spitter_s, tendril T) is its own job')
    K.change('The four flank bile stores sit deeper (y 0.82, z -0.45, a little smaller)', 'the R341 export death seam check: on the armoured build 34 of their triangles stood outside their piece\'s plating after the break; the sacs above them are unchanged')
    K.open_item('The variant b_spitter_s (Spitter stinger: bioplasma T, tendril T) is not built here; it needs a named variant (ships.md, issue 812)')
