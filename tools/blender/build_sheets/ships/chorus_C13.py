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
# issue 3938 (Ryan, R547 game light at a9b6d05c: C13 read as "separate items on top of each other", not grown like C10 to C12):
# a broad flared carapace collar grows out of the body round the foot of each dorsal knoll and each flank sac, swept aft,
# folded in lobes, so the dome rises out of the shell instead of standing bare where the bands stop.
# (outer reach as a share of the dome's radius, extra reach aft as a share of that, fold lobes)
# issue 3938 r2: a little less reach, so the armadillo bands still show between the knolls once the skin under each skirt is
# seated (skin_ride)
COLLAR_DORSAL = (1.3, 0.45, 7)
COLLAR_SAC = (1.25, 0.5, 6)


def dome_collar(K, HP, Vector, centre, axis, x0, th0, A, Hd, frac, out_k, sweep, lobes, seed, tuck=0.12, stop=None, own=None):
    """issue 3938: grown_collar round a dome (lateral radius A, height Hd over centre along axis): the inner edge sits frac * A
    above the hull at the dome's foot, just inside the dome's skin there"""
    import math
    c0 = Vector(centre); ax = Vector(axis).normalized()
    u = Vector((1, 0, 0)) - ax * ax.x
    u = u.normalized() if u.length > 1e-4 else ax.orthogonal().normalized()
    v = ax.cross(u)
    zs = []
    for k in range(8):
        a = 2 * math.pi * k / 8
        p_ = c0 + (u * math.cos(a) + v * math.sin(a)) * A * 0.95
        th = math.atan2(p_.z - (_sec(K, p_.x)[3] + _sec(K, p_.x)[4]) / 2, abs(p_.y))
        q, _n = K.hpt(p_.x, th if p_.y >= 0 else math.pi - th)
        zs.append((Vector(q) - c0).dot(ax))
    z_in = min(0.55 * Hd, sum(zs) / len(zs) + frac * A)
    r_in = 0.97 * A * max(0.05, 1 - (z_in / Hd) ** 2) ** 0.5
    return grown_collar(K, HP, Vector, c0, ax, x0, th0, r_in, z_in, A * out_k, sweep=sweep, lobes=lobes, seed=seed, tuck=tuck, stop=stop, own=own)


def organ_stops(K, near=0.07):
    """issue 3938 r2: stop(own) gives a test, true when a point on the skin lies within `near` of an organ other than `own` (its
    group) or of the grown knolls: where a collar's skirt must end, short of the next organ's foot"""
    from mathutils.bvhtree import BVHTree
    V, F, G = [], [], []
    for ob in K.coll.objects:
        if ob.type != 'MESH' or ob.get('inside'):
            continue
        g = ob.get('grp')
        if g == 'hull':
            if not ob.name.startswith('knolls'):
                continue
            g = 'knolls'
        M = ob.matrix_world; o = len(V)
        V += [M @ v.co for v in ob.data.vertices]
        for p in ob.data.polygons:
            F.append(tuple(o + i for i in p.vertices)); G.append(g)
    tree = BVHTree.FromPolygons(V, F)

    def stop(own):
        def test(p):
            return any(G[i] != own for _l, _n, i, _d in tree.find_nearest_range(p, near))
        return test
    return stop


def _sec(K, x):
    import kit as _k
    return _k.sec_at(K.hull_sections, x)


def grown_collar(K, HP, Vector, centre, axis, x0, th0, r_in, z_in, r_out, sweep=0.6, lobes=6, sink=0.09, seed=0,
                 tuck=0.1, NA=128, NU=20, bury=0.08, stop=None, own=None):
    """issue 3938: a flared carapace collar grown out of the hull round an organ's foot. The organ's frame: centre, axis (its
    +Z out of the hull). The inner edge rides on the organ at r_in from its axis and z_in up it, tucked `tuck` (a share of
    r_in) into the organ's mount; the skin flares out and down over the hull (K.hpt, its wobble included) and sinks `sink`
    under it at r_out, reaching (1 + sweep) times as far aft. Lobes rise between fold grooves that run down the slope.
    A last row turns `bury` straight down into the body. Returns (V, F, W, E): W and E for mark_ride (issue 3938 r2)."""
    import math
    c0 = Vector(centre); ax = Vector(axis).normalized()
    u = Vector((1, 0, 0)) - ax * ax.x
    u = u.normalized() if u.length > 1e-4 else ax.orthogonal().normalized()
    v = ax.cross(u)
    p_a, _ = K.hpt(x0, th0 + 0.01); p_b, _ = K.hpt(x0, th0 - 0.01)
    t_th = Vector(p_a) - Vector(p_b); rad = max(0.2, t_th.length / 0.02); sg = 1.0 if v.dot(t_th) >= 0 else -1.0
    ph = 0.37 * seed; groove_a = [2 * math.pi * (k + 0.5) / lobes + ph + 0.18 * math.sin(3.1 * k + seed) for k in range(lobes)]

    def hull_at(a, rho):
        q, n_ = K.hpt(x0 + rho * math.cos(a), th0 + sg * rho * math.sin(a) / rad)
        return Vector(q), Vector(n_)

    def reach(a):
        return r_out * (1.0 + sweep * max(0.0, -math.cos(a)) ** 1.5) * (1.0 + 0.07 * math.sin(lobes * a + 1.3 * ph))

    def groove(a):
        d = min(abs(math.atan2(math.sin(a - g), math.cos(a - g))) for g in groove_a)
        return math.exp(-(d / (0.2 * 2 * math.pi / lobes)) ** 2)
    # issue 3938 r2: one more row past the outer edge turns straight down into the body (bury), so the skirt ends buried, never
    # as a free edge; W (ride weight) and E (buried edge) feed skin_ride, which moves the skirt with the grown skin
    # issue 3938 r2 (Neon r1: the sac collars ran up onto the next sac and the belly pods, a ledge and spikes where two met):
    # a bearing's reach stops short of the foot of any other organ (stop(point) is true near one), the stops eased round
    Rj = [reach(2 * math.pi * j / NA) for j in range(NA)]
    if stop is not None:
        cap = []
        for j in range(NA):
            a = 2 * math.pi * j / NA; lo = r_in * 1.2; R0 = Rj[j]; rho = lo
            while rho < R0:
                if stop(hull_at(a, rho)[0]):
                    R0 = max(lo, rho - 0.1); break
                rho += 0.04
            cap.append(R0)
        sm = [sum(cap[(j + k) % NA] for k in range(-5, 6)) / 11 for j in range(NA)]
        Rj = [min(s_, c_ + 0.04) for s_, c_ in zip(sm, cap)]
    rows = [-tuck] + [k / NU for k in range(NU + 1)] + [None]
    V, F, grid, W, E, N = [], [], {}, [], [], []
    for j in range(NA):
        a = 2 * math.pi * j / NA
        dr = u * math.cos(a) + v * math.sin(a)
        p_in = c0 + ax * z_in + dr * r_in
        h0, _n0 = hull_at(a, r_in)
        hz = (p_in - h0).dot(ax)
        fix = p_in - (h0 + ax * hz)
        R = Rj[j]; gv = groove(a); hn = _n0
        for i, s in enumerate(rows):
            if s is None:
                hp, hn = hull_at(a, R)
                q = hp - hn * (sink + bury)
            elif s < 0:
                q = p_in - dr * (r_in * tuck) - ax * (0.25 * r_in * tuck)
            else:
                rho = r_in + (R - r_in) * s
                hp, hn = hull_at(a, rho)
                f = (1 - s) ** 2 * (1 + 1.2 * s)                       # a rounded shoulder at the organ, a long root flare
                lobe = 1.0 + 0.10 * math.sin(lobes * a + ph) - 0.42 * gv * math.sin(math.pi * min(1.0, s * 1.15))
                h = hz * f * lobe - sink * s * s
                d = (ax * (1 - s) + hn * s).normalized()
                q = hp + d * h + fix * (1 - s) ** 2
            grid[(j, i)] = len(V); V.append(tuple(q)); N.append(Vector(hn))
            W.append(0.0 if s is not None and s <= 0 else 1.0 if s is None else min(1.0, s / 0.35) ** 2 * (3 - 2 * min(1.0, s / 0.35)))
            E.append(1.0 if s is None or s >= 1.0 else 0.0)
    if own is not None:
        # issue 3938 r2 (Neon r1, C13 belly: a flat patch of the sac's own low armour plate showed through its collar): where the
        # organ's own skin stands only a little over the skirt (under `over`), the skirt rises to cover it, the rise eased over
        # the grid; where the dome stands well over it the skirt runs on inside the dome, hidden, as drawn
        over = 0.06
        lift = {}
        for j in range(NA):
            for i, s in enumerate(rows):
                lift[(j, i)] = 0.0
                if s is None or s <= 0.1 or s >= 1.0:
                    continue
                q = Vector(V[grid[(j, i)]]); n_ = N[grid[(j, i)]]
                hit = own.ray_cast(q + n_ * (over + 0.02), -n_, over + 0.02)
                if hit[0] is not None:
                    ex = over + 0.02 - hit[3]
                    if 0.0 < ex < over:
                        lift[(j, i)] = ex + 0.015
        for _ in range(4):
            lift = {(j, i): max(l_, 0.25 * (lift.get(((j + 1) % NA, i), 0) + lift.get(((j - 1) % NA, i), 0)
                                            + lift.get((j, i + 1), 0) + lift.get((j, i - 1), 0)))
                    if rows[i] is not None and 0.1 < rows[i] < 1.0 else 0.0 for (j, i), l_ in lift.items()}
        for (j, i), l_ in lift.items():
            if l_ > 0:
                k_ = grid[(j, i)]; V[k_] = tuple(Vector(V[k_]) + N[k_] * l_)
    for j in range(NA):
        for i in range(len(rows) - 1):
            F.append((grid[(j, i)], grid[(j, i + 1)], grid[((j + 1) % NA, i + 1)], grid[((j + 1) % NA, i)]))
    return V, F, W, E


def own_skin(K, grp):
    """issue 3938 r2: a BVH of one organ's outside meshes (its group), for grown_collar's own"""
    from mathutils.bvhtree import BVHTree
    V, F = [], []
    for ob in K.coll.objects:
        if ob.type == 'MESH' and not ob.get('inside') and ob.get('grp') == grp:
            o = len(V); V += [ob.matrix_world @ v.co for v in ob.data.vertices]
            F += [tuple(o + i for i in p.vertices) for p in ob.data.polygons]
    return BVHTree.FromPolygons(V, F) if F else None


def collar_mesh(parts):
    """issue 3938: the collars merged into one sheet (one hull detail); with their ride weights and buried-edge flags"""
    V, F, W, E = [], [], [], []
    for (v_, f_, w_, e_) in parts:
        o = len(V); V += v_; F += [tuple(x + o for x in f) for f in f_]; W += w_; E += e_
    return V, F, W, E


def skin_snapshot(K, store):
    """issue 3938 r2 (Neon r1 at 9dc79978: collar and rim skirts floated over the recessed C1+A3b skin, black undercut gaps,
    spikes and jagged cut edges). The kit's grow() moves the hull skin after the sheet is built (scute troughs and lips, sac
    shoulders), so a skirt laid on K.hpt is left where the skin used to be. Call before plates.armadillo: the armour finish
    then runs this one first, and the skin is copied just before grow() moves it (skin_ride puts it back under the skirts)."""
    finish = K.finish

    def finish_then_snapshot():
        finish()
        body = K.coll.objects[K.code + '_hull']
        store['before'] = [body.matrix_world @ v.co for v in body.data.vertices]
        store['faces'] = [tuple(p.vertices) for p in body.data.polygons]
    K.finish = finish_then_snapshot


def skin_ride(K, store, names, d0=0.08, fade=0.3, foot=0.16):
    """issue 3938 r2: call after plates.armadillo. Once grow() has moved the skin, the skin round each named sheet's buried
    edge goes back to where it was when the sheet was laid (the snapshot), fading out over `fade` past the edge, as the kit's
    own keep-out fades its recess round a fitting; under the rest of the skirt (within `foot` of it) the skin keeps every
    inward move (the scute troughs, hidden by the skirt) but gives up any outward one. So each skirt meets the skin it was
    drawn on: the outer edge stays buried, no scute trough opens a black gap under it, no scute lip or sac shoulder pokes
    through it in steps, the scutes ease into the collar's root, and the bands keep their relief everywhere else. The
    sheet's own vertices with a 'ride' weight above zero are the skirt, those flagged 'rim' its buried edge.
    Sheet only (R584): the kit's grow() is untouched. Prints RIDE lines: skin vertices put back, the buried edge's depth
    under the final skin (positive is buried), and skirt vertices that stood over the skin and went under it."""
    finish = K.finish

    def finish_then_ride():
        finish()
        from mathutils import Vector, kdtree
        from mathutils.bvhtree import BVHTree
        body = K.coll.objects[K.code + '_hull']
        before, faces = store['before'], store['faces']
        me_b = body.data; bw = body.matrix_world; binv = bw.inverted()
        after = [bw @ v.co for v in me_b.vertices]
        if len(after) != len(before):
            raise ValueError('%s: the hull changed its vertices in grow(); the collars cannot seat on it' % K.code)
        sheets, skirt, rim = [], [], []
        for ob in list(K.coll.objects):
            if ob.type != 'MESH' or not any(ob.name.startswith(n) for n in names) or 'ride' not in ob.data.attributes:
                continue
            me = ob.data
            W = [d.value for d in me.attributes['ride'].data]; E = [d.value for d in me.attributes['rim'].data]
            P = [ob.matrix_world @ v.co for v in me.vertices]
            me.attributes.remove(me.attributes['ride']); me.attributes.remove(me.attributes['rim'])
            sheets.append((ob.name, P, W, E, ob))
            skirt += [p for p, w in zip(P, W) if w > 0]
            rim += [p for p, e in zip(P, E) if e > 0.5]
        if not skirt:
            return

        def tree_of(pts):
            kd = kdtree.KDTree(len(pts))
            for i, p in enumerate(pts):
                kd.insert(p, i)
            kd.balance()
            return kd
        kd_s, kd_r = tree_of(skirt), tree_of(rim)
        t0 = BVHTree.FromPolygons(before, faces)
        back = 0
        for v, b, a in zip(me_b.vertices, before, after):
            if (a - b).length < 1e-6:
                continue
            _co, _i, dr = kd_r.find(b)
            t = min(1.0, max(0.0, (dr - d0) / fade))
            w = 1.0 - t * t * (3 - 2 * t)
            _co, _i, ds = kd_s.find(b)
            if ds < foot:
                _l, n0, _f, _d = t0.find_nearest(b)
                if n0 is not None and (a - b).dot(n0) > 0:
                    w = 1.0
            if w > 0:
                v.co = binv @ (a + (b - a) * w); back += 1
        me_b.update()
        t1 = BVHTree.FromPolygons([bw @ v.co for v in me_b.vertices], faces)

        def height(tree, p):
            loc, nrm, _i, _d = tree.find_nearest(p)
            return (p - loc).dot(nrm) if loc is not None else 0.0
        for name, P, W, E, ob in sheets:
            # a buried edge left within 0.02 of the final skin (beside another organ's foot) goes down to 0.03 under it
            me = ob.data; inv = ob.matrix_world.inverted(); pushed = 0
            for v, p, e in zip(me.vertices, P, E):
                if e > 0.5:
                    loc, nrm, _i, _d = t1.find_nearest(p)
                    if loc is not None and (p - loc).dot(nrm) > -0.02:
                        v.co = inv @ (p - nrm * ((p - loc).dot(nrm) + 0.03)); pushed += 1
            me.update()
            P1 = [ob.matrix_world @ v.co for v in me.vertices]
            H0 = [height(t0, p) for p in P]; H1 = [height(t1, p) for p in P1]
            edge = [(-h, p) for h, e, p in zip(H1, E, P1) if e > 0.5]
            under = sum(1 for h0, h1, w in zip(H0, H1, W) if w > 0 and h0 > 0.004 and h1 < -0.004)
            shallow = [q for q in edge if q[0] < 0.01]
            worst = min(edge, key=lambda q: q[0])
            print('RIDE %s: %d vertices, skin put back %d, buried edge depth %.3f to %.3f (%d of %d under 0.01, shallowest at %s), went under %d, edge pushed down %d'
                  % (name, len(P), back, worst[0], max(q[0] for q in edge), len(shallow), len(edge),
                     tuple(round(c, 2) for c in worst[1]), under, pushed), flush=True)
    K.finish = finish_then_ride


def mark_ride(ob, W, E):
    """issue 3938 r2: the per-vertex skirt weight (0 on the organ) and buried-edge flag skin_ride reads (and removes)"""
    if ob is None:
        return
    for nm, vals in (('ride', W), ('rim', E)):
        a = ob.data.attributes.new(nm, 'FLOAT', 'POINT'); a.data.foreach_set('value', [float(x) for x in vals])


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
    if grown:
        # issue 3938: the grown collars round the dorsal knolls (W2, W3 and the spine bed SB1) and the flank sacs, laid before
        # the bands so the shell breaks round each collar's foot and the collar carries the carapace up onto its dome
        cparts = []
        stops = organ_stops(K)
        for fid, slot, mouth, aim, r, rk, ns in GLANDS:
            if slot != 'T':
                continue   # W1 sits in the nose bulb (its issue 3828 r4 pass stays as it is)
            a = Vector(aim).normalized(); L_ = 0.95
            c_ = Vector(mouth) - a * L_ + a * (L_ * 0.98 - rk * 0.92)   # the knoll's centre (parts.spinal, style 'gland')
            th_ = math.atan2(c_.z - sum(_k.sec_at(HULL, c_.x)[3:5]) / 2, abs(c_.y))
            cparts.append(dome_collar(K, HP, Vector, c_, a, c_.x, th_ if c_.y >= 0 else math.pi - th_, rk * 1.1, rk * 0.92, 0.30,
                                      COLLAR_DORSAL[0], COLLAR_DORSAL[1], COLLAR_DORSAL[2], seed=int(fid[1:]), stop=stops(fid)))
        sb_pos, sb_nrm = K.hpt(-1.55, math.pi / 2 + 0.18, out=-0.12)
        cparts.append(dome_collar(K, HP, Vector, sb_pos, sb_nrm, -1.55, math.pi / 2 + 0.18, 0.58 * 1.02, 0.58 * 0.9, 0.28,
                                  COLLAR_DORSAL[0] * 0.95, COLLAR_DORSAL[1], COLLAR_DORSAL[2], seed=7, stop=stops('SB1')))
        for side in (1, -1):
            for i, (x, th, rr) in enumerate(SACS[side]):
                pos, nrm = K.hpt(x, side_th(th, side), out=0.0)
                cparts.append(dome_collar(K, HP, Vector, pos, nrm, x, side_th(th, side), rr * 1.12, rr * 1.12 * 0.98, 0.30,
                                          COLLAR_SAC[0], COLLAR_SAC[1], COLLAR_SAC[2], seed=20 + 2 * i + (side > 0), tuck=0.16,
                                          stop=stops('S%d%s' % (i + 1, 'p' if side > 0 else 's')),
                                          own=own_skin(K, 'S%d%s' % (i + 1, 'p' if side > 0 else 's'))))
        cv, cf, cw, ce = collar_mesh(cparts)   # the folds are sculpted into the collar; a dark seam line laid in them read as a crack
        mark_ride(K.hull_detail('grown_collar_carapace', (cv, cf), 'carapace', inv='skin_folds', kind='welt', subs=['welt']), cw, ce)
        ride = {}
        skin_snapshot(K, ride)
        K.change('Grown carapace collars round the dorsal knolls (W2, W3, the spine bed) and the eight flank sacs: broad flared shoulders swept aft, '
                 'folded in lobes, growing out of the body up onto each dome; the bands break round their feet',
                 'issue 3938 (Ryan, R547 game light at a9b6d05c): C13 read as separate items stuck on top of each other, not grown together like C10 to C12; '
                 'the domes stood bare where the armadillo bands stopped. Built in this sheet only (R584): the shared Chorus kit is untouched, so the approved C11, C12 and CS1BA2 stay current')
    plates.armadillo(K, _k, 3.75, -2.35, seed=1343, band=0.46, lap=1.45, thick=0.075, keep=('grown_collar',) if grown else (),
                     note='armadillo bands of grown chitin wrapping the body down to the keel, lips aft; broken round the glands, spine bed, sacs and siphons; hide rolled at the edges')
    if grown:
        skin_ride(K, ride, ('grown_collar',))
        K.change('The collar skirts end in a buried root turned down into the body, and the skin round each buried edge is seated back on the skin the collar was drawn on (skin_ride), the scutes easing into the collar root; each collar stops short of the next organ\'s foot',
                 'issue 3938 r2 (Neon r1 at 9dc79978): the kit\'s grow() recessed the skin after the collars were laid, so their outer edges floated over scute troughs (black undercut gaps, paper-thin edges) and ran up onto the next sac and the belly pods (spikes, jagged cut edges). Sheet only (R584)')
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
    K.organ_room('bile_main', 'gland', (1.1, 0.0, -0.8), (1.1, 0.75, 0.35), note='the main bile store, fed by the flank sacs', seed=6)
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
            crowns=((3.81, .28, 1.38, .94), (1.07, .32, 1.15, .87),
                    (-2.18, .32, 1.27, .89)))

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
