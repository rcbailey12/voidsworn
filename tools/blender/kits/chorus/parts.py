# The Chorus (`chorus`) part shapes (issue 623, the C10 and C11 build sheets; RULEBOOK 4.5: every faction its own kit, only
# invisible plumbing shared, from tools/blender/kits/shared/geom.py).
# The faction sheet (docs/playbooks/factions.md, The Chorus) and the lore (contrib/opus/compute/lore_bible_r8.md 5.3, 5.5):
# grown, not built: ridges, pores, veins, glowing sacs, tendrils, brood sacs and regrowing scar tissue; no panels, no pipes, no
# metal, no eyes, no face, no legs, no grub segments; dark olive flesh, ochre bone and chitin, bile yellow-green light from
# inside. "Guns sit in throats, spines and sacs: a weapon is an organ." Engines: "no nozzles. Pulsing vents or trailing
# membranes with a yellow-green glow." No shields; they win by regrowth and mass.
# Ryan's part rules hold for every type (R217, R218, R221, R224): every part reads as what it is, carries the hull's detail
# density (pores, creases, growth lines, rings and folds stand in for the plate steps and rivets of a built ship), and has a job.
#   throat       (bioplasma, the Spine volley, slot F; fixed) a bile spitter: a muscular root grown out of the head, rolled
#                fold lips (folded, C10) or a flared rim (flared, C11), an inner sphincter, a ring of chitin spines (the
#                spines it spits), a dark bore and a glowing bile gland at its back
#   gun          tendril (Boarding tendrils, slot T): a crown of hooked tendrils from a sphincter on a muscle mound (turns),
#                or a mane rooted along a crest (fixed); spores (Spore cloud, slot T): a hanging spore gland: a neck collar,
#                a veined sac, a forward spout ending in a rosette of pores (turns)
#   engine_bell  the pulse vent: a muscular cone grown into the hull, radial folds, a sphincter mouth, a dark throat with
#                bile glow deep in it, and trailing membrane veils (membrane) or glowing filaments (filament); no nozzle
#   thruster     a siphon: a puckered jet pore on a muscle collar (attitude)
#   sac          a bile or regrowth sac: a socket of wrinkled tissue, the sac, creases, surface veins, glow windows
#   brood_sac    the hangar: a brood sac with a birth slit between lip rolls (spore swarms are born from it)
#   spine_blade  a bone blade: transition tissue collar, a raked blade with growth lines and a serrated edge
#   chitin       an ochre chitin scute: a domed plate, a raised rim, growth lines
#   plate_slab   (the hull's surface layer, called by the sheet kit) a callus pad of hide with sense pores, never a panel
#   hull detail  welt (ridges, fold rolls), vein, pore, scar (patch and knit): (verts, faces) the ship lays on its own hull
# Local frame of every part: +X forward (the aim, or the vent's thrust direction), +Y left, +Z up (the mount normal).
# Roles: 'mount' may sit into the hull (roots, collars, sockets, grown-in folds); every other role must stay clear of it;
# 'turn' turns with a turret (R219).
# Materials (mapped by tools/blender/build_sheets/kit.py MATS): flesh, flesh2, hide, scar, chitin, bone, bile, bilewet, maw,
# membrane, pore, tissue.
import math
import os
import sys
from mathutils import Vector, Matrix

sys.path.insert(0, os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'shared')))
from geom import Part, P, D, frame, revolve, prism, moved, rod  # noqa: E402,F401
import geom  # noqa: E402

# R226: the part kinds that are machines (never across a seam). Organs that fire or drive are machines; sacs, blades, scutes,
# veins and the hide are structure and tear.
MACHINES = ('gun', 'spinal', 'engine', 'thruster')
SMOOTH = True   # grown parts are smooth shaded (the sheet kit reads it)

SUBPARTS = {
    'throat': ['root', 'fold|lip', 'sphincter', 'tooth', 'bore', 'gland'],
    'tendril': ['root', 'sphincter', 'stalk', 'ring', 'barb', 'pore'],
    'mane': ['root', 'crest', 'stalk', 'ring', 'barb'],
    'drape': ['root', 'knot', 'stalk', 'ring', 'tip'],
    'spore': ['root', 'sac', 'vein', 'spout', 'pore'],
    'engine': ['root', 'fold', 'sphincter', 'throat', 'glow', 'membrane|filament'],
    'thruster': ['collar', 'lip', 'bore'],
    'sac': ['root', 'sac', 'crease', 'vein', 'glow'],
    'brood': ['root', 'sac', 'crease', 'slit', 'lip', 'vein'],
    'launch': ['root', 'lip', 'crease', 'bore', 'glow'],
    'spine': ['collar', 'blade', 'growth', 'edge'],
    'knoll': ['dome', 'roll', 'pore'],
    'spine_bed': ['knoll', 'spine', 'knollp'],
    'chitin': ['plate', 'rim', 'growth'],
    'plate': ['pad', 'pore'],
    'hull': ['ridge', 'fold', 'pore'],
    'welt': ['welt'],
    'vein': ['vein', 'branch'],
    'pore': ['rim', 'pit'],
    'scar': ['patch', 'knit'],
    'wound': ['channel', 'lip', 'tissue'],
}

WEAPONS = {
    'bioplasma': dict(
        name='Spine volley', rules='data.js bioplasma (Bile spray): 2 shots, 10 damage, range 4; Chorus trait spines (strips armour)',
        lore='Lore 5.5: "spines that strip armour"; 5.10 weapons: Spine volley, Bile spray. Battle effect (fx_weapons.gd, spine): '
             'wobbling globs that splash and corrode.',
        design='A throat, not a barrel: a muscular root grown out of the head, the mouth closed by rolled fold lips (C10) or a '
               'flared rim (C11), an inner sphincter that squeezes the shot, a ring of chitin spines round the bore (the spines '
               'it spits inside each glob of bile), a dark bore and a glowing bile gland at its back. Fixed forward: the head '
               'turns, not the throat.'),
    'tendril': dict(
        name='Boarding tendrils', rules='data.js tendril: 2 shots, 11 damage, range 1, pierce 0.5; Chorus trait acid (hull hits '
                                        'leave acid through shields and armour)',
        lore='Lore 5.5: "boarding tendrils, acid that eats through shields and armour". Battle effect (tendril): an organic lash.',
        design='Hooked tendrils, each a tapering muscle with raised grip rings, a chitin barb at its tip and acid pores behind '
               'the barb, rooted in a sphincter on a muscle mound: a crown that leans toward its prey (C10, turns) or a mane '
               'along a crest of the back (C11, fixed; a mane reaches every way at once).'),
    'spores': dict(
        name='Spore cloud', rules='data.js spores (Spore drifts): 3 shots, 4 damage, range 2; flak (x3 against squadrons)',
        lore='Lore 5.10: Spore cloud. Battle effect (spores): soft airbursts of spores.',
        design='A spore gland, not a flak gun: a sac hanging from a neck collar under the belly, veined, its spout curling '
               'forward to a rosette of pores that puff the cloud; it swings on its neck to face the craft.'),
}


def detail_ok(kind, names):
    return geom.detail_ok(SUBPARTS, kind, names)


# ------------------------------------------------------------------------------------------------ geometry helpers
def _noise(seed):
    """a smooth deterministic lump field on the unit sphere: sum of a few sine waves"""
    import random
    r = random.Random(seed)
    waves = [(Vector((r.uniform(-1, 1), r.uniform(-1, 1), r.uniform(-1, 1))).normalized() * r.uniform(2.0, 5.5), r.uniform(0, 6.28),
              r.uniform(0.3, 1.0)) for _ in range(6)]
    tot = sum(w[2] for w in waves)

    def f(v):
        return sum(a * math.sin(k.dot(v) + ph) for k, ph, a in waves) / tot
    return f


def blob(rx, ry, rz, centre=(0, 0, 0), nu=24, nv=14, seed=0, amp=0.06, squash=None):
    """a lumpy ellipsoid (uv sphere displaced by a smooth noise along its normal). squash(z) -> radius scale by height"""
    nf = _noise(seed)
    V = [(centre[0], centre[1], centre[2] - rz)]
    for j in range(1, nv):
        th = math.pi * j / nv - math.pi / 2
        for i in range(nu):
            ph = 2 * math.pi * i / nu
            u = Vector((math.cos(th) * math.cos(ph), math.cos(th) * math.sin(ph), math.sin(th)))
            k = 1 + amp * nf(u)
            s = squash(u.z) if squash else 1.0
            V.append((centre[0] + rx * u.x * k * s, centre[1] + ry * u.y * k * s, centre[2] + rz * u.z * k))
    V.append((centre[0], centre[1], centre[2] + rz))
    F = [(0, 1 + (i + 1) % nu, 1 + i) for i in range(nu)]
    for j in range(nv - 2):
        for i in range(nu):
            a = 1 + j * nu + i; b = 1 + j * nu + (i + 1) % nu
            F.append((a, b, b + nu, a + nu))
    top = len(V) - 1; o = 1 + (nv - 2) * nu
    F += [(o + i, o + (i + 1) % nu, top) for i in range(nu)]
    return V, F


def _frames(pts):
    """parallel-transport frames along a polyline: (tangent, normal, binormal) per point"""
    pts = [Vector(p) for p in pts]
    T = []
    for i in range(len(pts)):
        d = pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)]
        T.append(d.normalized() if d.length > 1e-9 else Vector((1, 0, 0)))
    N = [T[0].orthogonal().normalized()]
    for i in range(1, len(pts)):
        n = N[-1] - T[i] * N[-1].dot(T[i])
        N.append(n.normalized() if n.length > 1e-9 else T[i].orthogonal().normalized())
    B = [t.cross(n) for t, n in zip(T, N)]
    return pts, T, N, B


def tube(pts, radii, n=8, cap0=True, cap1=True, flat=1.0, up=None):
    """a tube swept along pts with a radius per point; flat < 1 squashes the section along the binormal (a welt)"""
    pts, T, N, B = _frames(pts)
    if up is not None:
        # a fixed up for welts lying on a surface: N points away from the surface
        N = []; B = []
        for i, t in enumerate(T):
            u = Vector(up[i] if isinstance(up, list) else up)
            nv_ = (u - t * u.dot(t)); nv_ = nv_.normalized() if nv_.length > 1e-9 else t.orthogonal()
            N.append(nv_); B.append(t.cross(nv_))
    V, F = [], []
    for p, nn, bb, r in zip(pts, N, B, radii):
        for k in range(n):
            a = 2 * math.pi * k / n
            V.append(tuple(p + (nn * math.cos(a) + bb * math.sin(a) * flat) * r))
    m = len(pts)
    for j in range(m - 1):
        for k in range(n):
            a, b = j * n + k, j * n + (k + 1) % n
            F.append((a, b, b + n, a + n))
    if cap0:
        F.append(tuple(range(n))[::-1])
    if cap1:
        F.append(tuple(range((m - 1) * n, m * n)))
    return V, F


def welt(pts, normals, w, h, n=6):
    """a raised rounded welt lying on a surface: pts on the surface, normals outward; w wide, h proud (a half tube sunk a little);
    w and h may be lists (one per point) for a fold that swells and fades"""
    pts, T, _, _ = _frames(pts)
    V, F = [], []
    ws = w if isinstance(w, (list, tuple)) else [w] * len(pts)
    hs = h if isinstance(h, (list, tuple)) else [h] * len(pts)
    for p, t, nr, w, h in zip(pts, T, normals, ws, hs):
        nr = Vector(nr); nr = (nr - t * nr.dot(t)).normalized()
        s = t.cross(nr).normalized()
        for k in range(n + 1):
            a = math.pi * k / n
            V.append(tuple(p - nr * h * 0.3 + s * math.cos(a) * w / 2 + nr * math.sin(a) * h * 1.3))
        V.append(tuple(p - nr * h * 0.5))
    m = len(pts); q = n + 2
    for j in range(m - 1):
        for k in range(q):
            a, b = j * q + k, j * q + (k + 1) % q
            F.append((a, b, b + q, a + q))
    F.append(tuple(range(q))[::-1]); F.append(tuple(range((m - 1) * q, m * q)))
    return V, F


def pore(c, nrm, r, depth=None, n=7):
    """a sense or acid pore on a surface: a soft lip round a shallow sunk pit (issue 1291 round D: the old tall rim and deep
    hole read as a dark rivet in game)"""
    c = Vector(c); nrm = Vector(nrm).normalized(); u = nrm.orthogonal().normalized(); w = nrm.cross(u)
    d = depth or r * 0.4
    V = []
    for rr, hh in ((r * 1.7, -0.01), (r * 1.2, r * 0.14), (r * 0.8, r * 0.04), (r * 0.5, -d)):
        for k in range(n):
            a = 2 * math.pi * k / n
            V.append(tuple(c + (u * math.cos(a) + w * math.sin(a)) * rr + nrm * hh))
    V.append(tuple(c - nrm * d * 1.1))
    F = []
    for j in range(3):
        for k in range(n):
            a, b = j * n + k, j * n + (k + 1) % n
            F.append((a, b, b + n, a + n))
    F += [(3 * n + k, 3 * n + (k + 1) % n, 4 * n) for k in range(n)]
    return V, F


def seat_on(V, F):
    """issue 2460 round 3 (the fit check's DRESS test): a pore placed on the ideal ellipsoid floated up to 5 cm off the lumpy
    blob it was meant for. seat(c, u) moves c along its normal u onto the real mesh (V, F); unchanged if nothing is hit."""
    from mathutils.bvhtree import BVHTree
    tree = BVHTree.FromPolygons([tuple(v) for v in V], [tuple(f) for f in F])

    def seat(c, u, reach=0.5):
        c = Vector(c); u = Vector(u).normalized()
        hit = tree.ray_cast(c + u * reach, -u, reach * 2)
        return hit[0] if hit[0] is not None else c
    return seat


def scar(c, nrm, r, seed=0, knits=3):
    """regrowing scar tissue: an irregular raised patch (patch) crossed by knit ridges (knit: the new flesh pulling a wound shut).
    Returns two (verts, faces): patch, knits"""
    import random
    rnd = random.Random(seed)
    c = Vector(c); nrm = Vector(nrm).normalized(); u = nrm.orthogonal().normalized(); w = nrm.cross(u)
    ang = rnd.uniform(0, math.pi); u, w = u * math.cos(ang) + w * math.sin(ang), w * math.cos(ang) - u * math.sin(ang)
    n = 14; ring = []
    for k in range(n):
        a = 2 * math.pi * k / n
        rr = r * (0.75 + 0.35 * rnd.random()) * (1.0 if k % 2 else 0.88)
        ring.append((math.cos(a) * rr * 1.5, math.sin(a) * rr))
    V = [tuple(c - nrm * 0.03 + u * x + w * y) for x, y in ring]
    V += [tuple(c + nrm * r * 0.08 + u * x * 0.8 + w * y * 0.8) for x, y in ring]
    V += [tuple(c + nrm * r * 0.13 + u * x * 0.45 + w * y * 0.45) for x, y in ring]
    V.append(tuple(c + nrm * r * 0.15))
    F = []
    for j in range(2):
        for k in range(n):
            a, b = j * n + k, j * n + (k + 1) % n
            F.append((a, b, b + n, a + n))
    F += [(2 * n + k, 2 * n + (k + 1) % n, 3 * n) for k in range(n)]
    F.append(tuple(range(n))[::-1])
    KV, KF = [], []
    for i in range(knits):
        t = (i + 1) / (knits + 1) * 2 - 1
        a = c + u * t * r * 1.2 + nrm * r * 0.12
        pts = [a - w * r * 0.85, a - w * r * 0.3 + nrm * 0.02, a + w * r * 0.3 + nrm * 0.02, a + w * r * 0.85]
        vv, ff = welt(pts, [nrm] * 4, r * 0.09, r * 0.06, n=4)
        o = len(KV); KV += vv; KF += [tuple(x + o for x in f) for f in ff]
    return (V, F), (KV, KF)


def _add_tube_rings(p, name, pts, radii, every, w, k=1.25, mat='flesh2', role='body', n=8):
    """raised grip rings round a tendril or stalk every `every` points"""
    pts_, T, N, B = _frames(pts)
    for i in range(every, len(pts_) - 1, every):
        r = radii[i] * k
        a = pts_[i] - T[i] * w / 2; b = pts_[i] + T[i] * w / 2
        p.add('%s_%d' % (name, i), role, mat, tube([a, pts_[i], b], [radii[i] * 0.95, r, radii[i] * 0.95], n=n))


# ------------------------------------------------------------------------------------------------ the hull's surface layer
def plate_slab(bot, nrm, t, bevel=0.35, rivets=True, lift=0.0, rr=0.03):
    """one callus pad of hide (the sheet kit's plate layer, Chorus version): never a panel. bot = four corners on the surface,
    nrm = outward normal. The pad is an irregular oval inside the four corners, domed t proud, its edge sunk a little into the
    hide; 'rivets' become one to three sense pores on the pad (the Chorus tastes the dark; it has no eyes). Returns
    (verts, faces) for the pad and the pores."""
    bot = [Vector(q) for q in bot]; nrm = Vector(nrm).normalized()
    mid = sum(bot, Vector()) / 4
    eu = (bot[1] - bot[0] + bot[2] - bot[3]) / 2; ev = (bot[3] - bot[0] + bot[2] - bot[1]) / 2
    seed = int(abs(mid.x * 7919 + mid.y * 104729 + mid.z * 1299709)) % 100000
    import random
    rnd = random.Random(seed)
    n = 8
    V = []
    jit = [0.82 + 0.18 * rnd.random() for _ in range(n)]
    # each pad shifted, sized and turned at random inside its patch, so the hide never shows rows
    mid = mid + eu * rnd.uniform(-0.18, 0.18) + ev * rnd.uniform(-0.18, 0.18)
    ang_ = rnd.uniform(0, math.pi); sc_ = rnd.uniform(0.6, 1.1)
    eu, ev = (eu * math.cos(ang_) + ev * math.sin(ang_)) * sc_, (ev * math.cos(ang_) - eu * math.sin(ang_)) * sc_
    for lay, (sc, hh) in enumerate(((0.5, -0.03), (0.44, t * 0.7), (0.26, t * (1.1 + lift)))):
        for k in range(n):
            a = 2 * math.pi * k / n
            q = mid + eu * (math.cos(a) * sc * jit[k]) + ev * (math.sin(a) * sc * jit[k]) + nrm * hh
            V.append(tuple(q))
    V.append(tuple(mid + nrm * t * (1.2 + lift)))
    F = []
    for j in range(2):
        for k in range(n):
            a, b = j * n + k, j * n + (k + 1) % n
            F.append((a, b, b + n, a + n))
    F += [(2 * n + k, 2 * n + (k + 1) % n, 3 * n) for k in range(n)]
    F.append(tuple(range(n))[::-1])
    RV, RF = [], []
    if rivets:
        npores = int(rnd.random() * 2.4)
        for i in range(npores):
            a = rnd.uniform(0, 6.28); s = rnd.uniform(0.0, 0.22)
            c = mid + eu * math.cos(a) * s + ev * math.sin(a) * s + nrm * t * 0.95
            vv, ff = pore(c, nrm, max(0.018, rr * rnd.uniform(0.7, 1.3)), n=5)
            o = len(RV); RV += vv; RF += [tuple(x + o for x in f) for f in ff]
    return (V, F), (RV, RF)


# ------------------------------------------------------------------------------------------------ the throat (bioplasma)
def spinal(length, r=0.55, style='folded', lip_r=None, rolls=3, teeth=9, seed=0, seg=20, side=1, gland_at=0.72, **kw):
    """the bile spitter (data.js bioplasma, slot F): a throat along +X. Origin at its root on the head (the root and the bore
    run back from there into the hull: mount); the mouth's front at x = length. r: the opening's radius.
    folded (C10): heavy rolled fold lips stacked round the mouth and fold wrinkles running back over the root;
    flared (C11): one wide flared rim rolled outward, the throat wall wrinkled behind it.
    pinch (C14): no lip; pucker folds gather into a small dark point (kw pinch: how far the folds reach).
    Inside: a sphincter ring, a ring of chitin spines leaning in and forward (the spines it spits), a dark bore, and at the
    back of the bore the bile gland glowing yellow-green."""
    p = Part('spinal')
    p.type = 'throat'
    L = length
    lr = lip_r or r * 1.55
    nf = _noise(seed)
    # root: a muscular collar from the hull face to the mouth, swelling behind the lip
    # the root: a muscle collar ringed with wrinkle ridges (mostly inside the head)
    lq = lr * (0.72 if style == 'knoll' else 1.0)   # a knoll's collar stays inside the knoll (C12): its ribs would read as a can
    prof = [(-0.3, lq * 0.82)]
    for j in range(9):
        x_ = -0.3 + (L * 0.8 + 0.3) * (j + 0.5) / 9
        prof += [(x_ - 0.05, lq * 0.86), (x_, lq * 0.92), (x_ + 0.05, lq * 0.86)]
    prof += [(L * 0.8, lq * 0.8), (L * 0.95, r * 1.12), (L * 0.95, r * 0.98), (L * 0.6, r * 0.92), (-0.3, r * 0.9)]
    V, F = revolve(prof, 32, closed=True)
    V = [(x, y * (1 + 0.05 * nf(Vector((x, y, z)).normalized())), z * (1 + 0.05 * nf(Vector((x, z, y)).normalized()))) for (x, y, z) in V]
    p.add('root', 'mount', 'flesh', (V, F))
    if style == 'folded':
        # the rolled fold lips: full rolls stacked round the mouth, each larger and further back, lumpy and twisting, so the
        # mouth sits deep in coiled flesh (the picture's folded mouth); the outer ones grow into the head (mount)
        for i in range(rolls):
            R = r * (1.18 + 0.44 * i); rs = r * (0.36 + 0.08 * i); x0 = L * (1.0 - 0.16 * i)   # each roll further back: a domed lobe
            m = 84
            pts = []; rad = []
            for k in range(m):
                a = 2 * math.pi * k / m + 0.3 * i
                # folded flesh, not a tube: the roll's reach, set-back and thickness all wander round the mouth
                rr = rs * (0.7 + 0.35 * (1 + math.sin(3 * a + 2 * i)) + 0.35 * nf(Vector((math.cos(a * 2 + i), math.sin(a * 3), 0.3 * i))))
                Ra = R * (1 + 0.12 * math.sin(2 * a + 1.3 * i) + 0.07 * math.sin(5 * a + i))
                pts.append(Vector((x0 + r * (0.25 * math.sin(3 * a + 0.7 * i) + 0.1 * math.sin(7 * a) - 0.3) - (0.12 * r if math.sin(a) < -0.3 else 0.0) * i,
                                   Ra * math.cos(a), Ra * math.sin(a) * (1.08 if math.sin(a) > 0 else 0.95))))
                rad.append(rr)
            pts.append(pts[0]); rad.append(rad[0])
            p.add('fold%d' % i, 'body' if i == 0 else 'mount', 'flesh' if i % 2 == 0 else 'flesh2', tube(pts, rad, n=10, cap0=False, cap1=False))
            # sense pores along the roll's outer face
            PV, PF = [], []
            for k in range(1, m, 2):
                q = pts[k]; out = (q - Vector((q.x, 0, 0))).normalized()
                for off in (0.0, 0.9):
                    nn = (out * math.cos(off) + Vector((1, 0, 0)) * math.sin(off)).normalized()
                    vv, ff = pore(q + nn * rad[k] * 0.98, nn, rs * 0.07, n=5)
                    o = len(PV); PV += vv; PF += [tuple(x + o for x in f) for f in ff]
            p.add('foldp%d' % i, 'body' if i == 0 else 'mount', 'pore', (PV, PF))
            # creases across each roll (the coil's wrinkles)
            for k in range(0, m, 3):
                q = pts[k]; ax = (pts[k + 1] - pts[k]).normalized(); out = (q - Vector((q.x, 0, 0))).normalized()
                c = q + out * rad[k] * 0.55 + Vector((rad[k] * 0.6, 0, 0))
                p.add('foldc%d_%d' % (i, k), 'body' if i == 0 else 'mount', 'flesh2', tube([c - ax * rad[k] * 0.1 - out * rad[k] * 0.4, c, c + ax * rad[k] * 0.1 + out * rad[k] * 0.35],
                                                                                         [rs * 0.12, rs * 0.16, rs * 0.1], n=5))
        p.add('lip0', 'body', 'tissue', tube([Vector((L * 1.0 + 0.02, r * 1.0 * math.cos(2 * math.pi * k / 30), r * 1.0 * math.sin(2 * math.pi * k / 30)))
                                              for k in range(31)], [r * 0.1] * 31, n=6, cap0=False, cap1=False))
    elif style == 'flush':
        # a fleshy rimmed hole flush in the face (C11, round 3): one thick lumpy lip round the opening, a few uneven creases
        # across it, the throat going straight back from it; no collar standing out, no ribs, no disc
        m = 72; pts = []; rad = []
        for k in range(m):
            a = 2 * math.pi * k / m
            Ra = r * (1.12 + 0.06 * math.sin(3 * a + seed) + 0.04 * math.sin(7 * a))
            pts.append(Vector((L * 1.0 - r * 0.12 + r * 0.05 * math.sin(2 * a + seed), Ra * math.cos(a), Ra * math.sin(a) * (0.97 if math.sin(a) > 0 else 1.04))))
            rad.append(r * (0.3 + 0.08 * math.sin(4 * a + seed) + 0.06 * nf(Vector((math.cos(a), math.sin(a), 0.4)))))
        pts.append(pts[0]); rad.append(rad[0])
        p.add('lip0', 'mount', 'flesh', tube(pts, rad, n=10, cap0=False, cap1=False))
        import random
        rp = random.Random(seed + 31)
        # pores and small wrinkles over the lip, at the hide's grain (never radial ribs)
        PV, PF = [], []
        for k in range(170):
            kk = rp.randrange(m); q = pts[kk]; rr_ = rad[kk]
            out = (q - Vector((q.x, 0, 0))).normalized(); ang = rp.uniform(-1.2, 1.6)
            nn = (out * math.cos(ang) + Vector((1, 0, 0)) * math.sin(ang)).normalized()
            vv, ff = pore(q + nn * rr_ * 0.98, nn, r * rp.uniform(0.02, 0.035), n=5)
            o = len(PV); PV += vv; PF += [tuple(x + o for x in f) for f in ff]
        p.add('lipp', 'mount', 'pore', (PV, PF))
        for k in range(16):
            a = rp.uniform(0, 2 * math.pi); ln = rp.uniform(0.35, 0.8)
            c0 = pts[int(a / (2 * math.pi) * m) % m]; out = (c0 - Vector((c0.x, 0, 0))).normalized()
            q = [c0 + out * r * 0.05 + Vector((r * 0.3, 0, 0)), c0 + out * r * 0.28 + Vector((r * 0.12, 0, 0)), c0 + out * r * (0.28 + ln * 0.4) - Vector((r * 0.05, 0, 0))]
            p.add('fold%d' % k, 'mount', 'flesh2', tube(q, [r * 0.05, r * 0.06, r * 0.03], n=5, flat=0.6))
        p.add('lipt', 'mount', 'tissue', tube([Vector((L * 1.0 - r * 0.12, r * 0.86 * math.cos(2 * math.pi * k / 40), r * 0.86 * math.sin(2 * math.pi * k / 40)))
                                                for k in range(41)], [r * 0.07] * 41, n=6, cap0=False, cap1=False))
    elif style == 'pinch':
        # a pinch (C14 v3, the Board on the beauty): no ring lip at all; the hull's own folds gather into a small dark
        # puckered point. Pucker folds run in from pinch=R (default 2.4 r) round the mouth, sinking as they reach the hole,
        # darkening to raw tissue and wet maw at the very edge; the sphincter, spines and bore sit inside as for every throat.
        import random
        rp = random.Random(seed + 47)
        RP = kw.get('pinch') or r * 2.4
        for k in range(20):
            a = 2 * math.pi * (k + rp.uniform(-0.3, 0.3)) / 20
            tw = rp.uniform(-0.25, 0.25); ln = rp.uniform(0.7, 1.0)
            pts = []; rad = []
            for j in range(7):
                t = j / 6; rr_ = r * 0.92 + (RP * ln - r * 0.92) * (1 - t)
                aa = a + tw * (1 - t)
                pts.append(Vector((L * 1.0 - r * 0.28 * t * t + r * 0.06 * (1 - t), rr_ * math.cos(aa), rr_ * math.sin(aa))))
                rad.append(r * (0.06 + 0.12 * math.sin(math.pi * (0.15 + 0.7 * (1 - t)))))
            p.add('fold%d' % k, 'mount', 'tissue' if k % 2 else 'flesh2', tube(pts, rad, n=6, flat=0.65))
        # the wet dark edge of the hole: a thin sunk band, never a raised ring
        p.add('lipt', 'mount', 'maw', revolve([(L * 1.0 - r * 0.1, r * 1.12), (L * 1.0 - r * 0.24, r * 0.97), (L * 1.0 - r * 0.42, r * 0.92)], 40))
    elif style == 'gland':
        # a spine gland (C13, the spitter, issue 1154): a knoll of the hull's own flesh with a puckered vent at its crown and
        # short bone spines growing out of the knoll round it (the spines it spits). No mouth, no collar, no rim standing
        # out: the vent's lip is gathered into pucker folds running in to the hole, and the spines lean out of the knoll's
        # skin at uneven lengths and angles. knoll: the knoll's radius (default 2.3 r); spines: how many.
        import random
        rp = random.Random(seed + 43)
        RK = kw.get('knoll') or r * 2.3
        nsp = int(kw.get('spines', 16))
        # the knoll: a lumpy dome whose crown is the vent; its body runs back into the hull (mount)
        kc = L * 0.98 - RK * 0.92
        KV, KF = blob(RK * 0.92, RK * 1.12, RK * 1.08, centre=(kc, 0, 0), nu=30, nv=16, seed=seed + 5, amp=0.1)
        # Ryan (Nov 21, C13 run K: "these are clearly not holes"): the crown is cut open under the lip ring and a bore runs down
        # into the knoll, so the vent is a real opening with depth, never a dark cap on a closed dome
        def _open(f):
            c = [KV[i] for i in f]
            cx = sum(v[0] for v in c) / len(c); cr = sum(math.hypot(v[1], v[2]) for v in c) / len(c)
            return not (cx > kc and cr < r * 0.98)
        # issue 3828 (Neon r3, C13 W3): the knoll's big crown faces that stay round the hole reached in past the crater wall as
        # flat tan wedges; their inner corners are pulled out to the lip, under the lip ring
        KF = [f for f in KF if _open(f)]
        used = {i for f in KF for i in f}
        for i in used:
            x, y, z = KV[i]
            rr_ = math.hypot(y, z)
            if x > kc and 1e-9 < rr_ < r * 1.04:
                KV[i] = (x, y * r * 1.04 / rr_, z * r * 1.04 / rr_)
        p.add('knoll', 'mount', 'flesh', (KV, KF))
        # the puckered lip: a thick lumpy ring sunk a little into the crown, pucker folds gathered into the hole
        m = 60; pts = []; rad = []
        for k in range(m):
            a = 2 * math.pi * k / m
            Ra = r * (1.08 + 0.07 * math.sin(5 * a + seed) + 0.05 * math.sin(9 * a))
            pts.append(Vector((L * 1.0 + r * 0.05 * math.sin(3 * a + seed), Ra * math.cos(a), Ra * math.sin(a))))   # a raised rim over a deep crater
            rad.append(r * (0.25 + 0.06 * math.sin(4 * a + seed) + 0.04 * nf(Vector((math.cos(a), math.sin(a), 0.3)))))
        pts.append(pts[0]); rad.append(rad[0])
        p.add('lip0', 'mount', 'flesh2', tube(pts, rad, n=10, cap0=False, cap1=False))
        # Ryan (Nov 20, C13 run I: "There's no actual holes like the concept"): the vent is a real dark hole.
        # Issue 3451 run 2: build a closed thick-walled folded throat (inner wall + offset outer wall, capped at both
        # ends, zero coplanar duplicate faces) so recalc_face_normals always points the inner throat inward/upward and
        # Cycles AO bakes a dark folded organic throat instead of a distance-0 self-hit black void.
        bp_cup = [
            (L * 1.0 - r * 1.26, r * 0.18),
            (L * 1.0 - r * 1.00, r * 0.42),
            (L * 1.0 - r * 0.64, r * 0.66),
            (L * 1.0 - r * 0.28, r * 0.86),
            (L * 1.0 - r * 0.02, r * 0.98),
            (L * 1.0 - r * 0.02, r * 1.08),
            (L * 1.0 - r * 0.28, r * 1.04),
            (L * 1.0 - r * 0.64, r * 0.88),
            (L * 1.0 - r * 1.00, r * 0.64),
            (L * 1.0 - r * 1.44, r * 0.22),
        ]
        BV, BF = revolve(bp_cup, 28, closed=False, cap0=True, cap1=True)
        # Round the two center cap poles slightly outward from their rings to form a smooth organic floor.
        BV[-2] = (L * 1.0 - r * 1.30, 0.0, 0.0)
        BV[-1] = (L * 1.0 - r * 1.48, 0.0, 0.0)
        BV_out = []
        for (x, y, z) in BV:
            rr_ = math.hypot(y, z)
            if rr_ > 1e-6:
                a_ = math.atan2(z, y)
                w_ = min(1.0, rr_ / (r * 0.35))
                m_ = 1.0 + w_ * (0.08 * math.sin(6 * a_ + seed) + 0.04 * math.sin(11 * a_ - seed))
                BV_out.append((x, y * m_, z * m_))
            else:
                BV_out.append((x, y, z))
        p.add('crater', 'mount', 'pit', (BV_out, BF))
        # issue 3828 (Neon, Dec 13 review bake, C13 W2 seen from above): the crater's floor read as a stark black void, and the
        # first fix (a small mound with a bright cap and seven spokes) left a bare clay pit wall and a black crescent round it
        # (Neon r1, look_3828_chorus_r1.md). The cup is now lined with folded wet tissue from just under the rim down to the
        # floor, its outer face buried in the crater wall so no gap shows, and the folds gather unevenly into a dark sunken
        # funnel pore set off the axis: looking down the vent shows living tissue drawing into a throat, never a hole into
        # nothing and never a symmetric badge.
        def cup_in(x):
            ins = bp_cup[:5]
            for (x0, r0), (x1, r1) in zip(ins, ins[1:]):
                if x0 <= x <= x1:
                    return r0 + (r1 - r0) * (x - x0) / (x1 - x0)
            return ins[0][1] if x < ins[0][0] else ins[-1][1]
        sk = (seed * 0.731) % (2 * math.pi)
        off = (r * 0.11 * math.cos(sk), r * 0.11 * math.sin(sk))     # the funnel sits off the vent axis
        def shaped(V, top, bot, fold=1.0, n_in=None):
            # folds only pull the visible face inward (never through the crater wall); the buried outer face stays round, and
            # only the throat (near the axis) moves off-centre
            out = []
            for k, (x, y, z) in enumerate(V):
                f = min(1.0, max(0.0, (top - x) / (top - bot)))          # 0 at the lining's lip, 1 at the throat
                rr_ = math.hypot(y, z); a_ = math.atan2(z, y)
                w_ = 0.5 + 0.5 * (0.6 * math.sin(5 * a_ + seed) + 0.4 * math.sin(8 * a_ - 2 * seed))
                inner = n_in is None or k < n_in
                m_ = 1.0 - fold * f * 0.22 * w_ if inner else 1.0
                g = max(0.0, 1.0 - rr_ / (r * 0.30)) if not inner else f ** 1.5 * max(0.0, 1.0 - rr_ / (r * 0.60))
                out.append((x, y * m_ + off[0] * g, z * m_ + off[1] * g))
            return out
        # Neon r2: a deep lining still sat in shadow (a black crescent under the review light) and, on W1, under the nose skin
        # that crosses the cup low down. The lining is now a shallow folded bowl that fills the cup from just under the rim:
        # its floor sits high enough to catch the light and to cover anything that crosses the cup below it, and it draws
        # into one small dark throat.
        xt, xf_, xp = L - r * 0.15, L - r * 0.36, L - r * 0.41
        lin_in = [(xt, cup_in(xt) * 0.99), (L - r * 0.24, cup_in(L - r * 0.24) * 0.95), (L - r * 0.31, r * 0.55),
                  (xf_, r * 0.32), (L - r * 0.39, r * 0.16), (xp, r * 0.09), (L - r * 0.54, r * 0.06)]
        lin_out = [(L - r * 0.58, r * 0.05), (L - r * 1.22, r * 0.17), (L - r * 1.0, cup_in(L - r * 1.0) * 1.03),
                   (L - r * 0.64, cup_in(L - r * 0.64) * 1.03), (xt - r * 0.02, cup_in(xt - r * 0.02) * 1.03)]
        LV, LF = revolve(lin_in + lin_out, 48, closed=True)
        p.add('craterf', 'mount', 'tissue', (shaped(LV, xt, xp, n_in=len(lin_in) * 48), LF))
        # the throat: a small dark wet pore just inside the lining's throat
        fu_in = [(L - r * 0.405, r * 0.080), (L - r * 0.46, r * 0.052), (L - r * 0.53, r * 0.035), (L - r * 0.58, r * 0.012)]
        fu_out = [(L - r * 0.57, r * 0.03), (L - r * 0.46, r * 0.062), (L - r * 0.41, r * 0.088)]
        UV_, UF_ = revolve(fu_in + fu_out, 36, closed=True)
        p.add('craterp', 'mount', 'maw', (shaped(UV_, xt, xp, fold=0.6, n_in=len(fu_in) * 36), UF_))
        for k in range(22):
            a = 2 * math.pi * (k + rp.uniform(-0.25, 0.25)) / 22
            ca, sa = math.cos(a), math.sin(a)
            q = [Vector((L * 0.93 - r * 0.55, r * 2.0 * ca, r * 2.0 * sa)), Vector((L * 0.97 - r * 0.12, r * 1.5 * ca, r * 1.5 * sa)),
                 Vector((L * 1.0, r * 1.12 * ca, r * 1.12 * sa))]
            p.add('fold%d' % k, 'mount', 'flesh', tube(q, [r * 0.09, r * 0.13, r * 0.07], n=5, flat=0.6))
        p.add('lipt', 'mount', 'tissue', tube([Vector((L * 0.985 - r * 0.08, r * 0.84 * math.cos(2 * math.pi * k / 40), r * 0.84 * math.sin(2 * math.pi * k / 40)))
                                                for k in range(41)], [r * 0.08] * 41, n=6, cap0=False, cap1=False))
        # the spines: short bone quills growing out of the knoll round the vent (the shot it spits), none across the mouth
        _spine_field(p, Vector((kc, 0, 0)), RK, nsp, r, rp, (26, 72), seed, seat=seat_on(KV, KF),
                     clear=math.asin(min(1.0, r * 1.45 / RK)))
    elif style == 'knoll':
        # a puckered knoll of raw flesh standing out of the prow, a dark vent in its centre and a crown of short thick bone
        # spines round the vent, angled forward (C12, the drone-spawn's spine volley; issue 1153): the spines are the shot
        import random
        rp = random.Random(seed + 41)
        # the head's own end: it carries on the snout's taper (never a cap standing out of it) to a fat puckered lip round a big bore
        # (Board on v3: no straight collar) the head narrows into a waist, then flares into a soft fat lip that rolls in to the bore
        # the root carries on the hull's own taper, so the head runs into the mouth with no step
        # (the root stays inside the head's own flesh, never a rim standing proud of it)
        kp = [(-0.35, lr * 0.62), (L * 0.25, lr * 0.64), (L * 0.6, lr * 0.64), (L * 0.78, lr * 0.71), (L * 0.9, lr * 0.84),
              (L * 0.97, lr * 0.82), (L * 1.0, (lr * 0.8 + r * 1.12) * 0.5), (L * 1.0, r * 1.12)]

        def krad(x_):
            for (xa, ra), (xb, rb) in zip(kp, kp[1:]):
                if xa <= x_ <= xb:
                    return ra + (rb - ra) * (x_ - xa) / max(1e-6, xb - xa)
            return kp[-1][1] if x_ > kp[-1][0] else kp[0][1]
        V, F = revolve(kp + [(L * 0.97, r * 1.0), (L * 0.6, r * 0.95), (-0.25, r * 0.92)], 48, closed=True)
        # puckered: lumps that wander round and along the knoll, never a smooth turned bulb
        V = [(x + 0.05 * L * nf(Vector((x * 3, y, z)).normalized()), y * (1 + 0.14 * nf(Vector((y, z, x * 2)).normalized())),
              z * (1 + 0.14 * nf(Vector((z, x * 2, y)).normalized()))) for (x, y, z) in V]

        def pucker(v):
            # the lip puckers: soft lobes round the mouth, strongest at the lip, gone by the waist
            x, y, z = v; w = max(0.0, min(1.0, (x - L * 0.72) / (L * 0.28))); a = math.atan2(z, y)
            f = 1 + w * (0.09 * math.sin(9 * a + seed) + 0.04 * math.sin(4 * a + 2 * seed))
            return (x - w * 0.06 * L * (1 + math.sin(9 * a + seed)) * 0.5, y * f, z * f)
        V = [pucker(v) for v in V]
        p.add('lip0', 'mount', 'tissue', (V, F))
        # pucker folds: short creases radiating back from the vent over the knoll's face
        for k in range(22):
            a = 2 * math.pi * (k + rp.uniform(-0.25, 0.25)) / 22
            x0_ = L * rp.uniform(0.95, 0.99); x1_ = L * rp.uniform(0.45, 0.72)
            pts = []
            for j in range(6):
                t = j / 5; x_ = x0_ + (x1_ - x0_) * t; aa = a + 0.12 * math.sin(t * 3 + k)
                rr_ = krad(x_) * 1.0
                pts.append(Vector((x_, rr_ * math.cos(aa), rr_ * math.sin(aa))))
            p.add('fold%d' % k, 'mount', 'tissue' if k % 3 else 'flesh2', tube(pts, [r * 0.07, r * 0.1, r * 0.11, r * 0.09, r * 0.07, r * 0.04], n=5, flat=0.6))
        # pores over the knoll
        PV, PF = [], []
        for k in range(120):
            x_ = L * rp.uniform(0.1, 0.9); a = rp.uniform(0, 2 * math.pi); rr_ = krad(x_)
            c = Vector((x_, rr_ * math.cos(a), rr_ * math.sin(a))); nn = Vector((0.3, math.cos(a), math.sin(a))).normalized()
            vv, ff = pore(c, nn, r * rp.uniform(0.05, 0.09), n=5)
            o = len(PV); PV += vv; PF += [tuple(x + o for x in f) for f in ff]
        p.add('lipp', 'mount', 'pore', (PV, PF))
        # the crown: short thick bone spines round the vent, leaning forward and out (the picture's ring of spines)
        ns = kw.get('crown', 10)
        for k in range(ns):
            a = 2 * math.pi * (k + 0.5) / ns + rp.uniform(-0.12, 0.12)
            ca, sa = math.cos(a), math.sin(a)
            # short hooks on the lip, curving forward and in over the bore (the picture's crown, a quarter of a spike's length)
            x_ = L * rp.uniform(0.95, 0.985); rr_ = krad(x_) * 0.94   # set into the lip's rolled face
            out = Vector((0, ca, sa)); lean = math.radians(rp.uniform(35, 50))
            d = (Vector((1, 0, 0)) * math.cos(lean) + out * math.sin(lean)).normalized()
            ln = r * rp.uniform(0.32, 0.4); b = Vector((x_, rr_ * ca, rr_ * sa)) - d * r * 0.08
            pts = [b, b + d * ln * 0.45, b + d * ln * 0.8 + Vector((ln * 0.2, 0, 0)) - out * ln * 0.1, b + d * ln * 0.9 + Vector((ln * 0.45, 0, 0)) - out * ln * 0.3]
            p.add('crown%d' % k, 'body', 'bone', tube(pts, [r * 0.11, r * 0.085, r * 0.045, 0.003], n=7))
            p.add('crownc%d' % k, 'mount', 'tissue', tube([b - d * r * 0.06, b + d * r * 0.07], [r * 0.14, r * 0.12], n=8))
        # issue 3828 (Ryan, Dec 13 15:07 UTC, C12: "close c12s front maw a bit? It looks a bit comical like a weird perfect
        # circle mouth"): soft uneven lobes of the lip's own flesh swell in from the rim, drawing the open mouth in to an
        # irregular lobed opening about two thirds of the bore's old width, never a turned ring. They sit just inside the lip's
        # front (behind lane_from at 1.02 L), so the shot's lane and the hard point are unchanged.
        nl = kw.get('maw_lobes', 7)
        rp = random.Random(seed + 3828)   # its own stream, so nothing drawn before it moves
        a0 = rp.uniform(0, 2 * math.pi)
        for k in range(nl):
            a = a0 + 2 * math.pi * (k + rp.uniform(-0.18, 0.18)) / nl
            ca, sa = math.cos(a), math.sin(a)
            ry = r * rp.uniform(0.22, 0.36) * (1.15 if abs(sa) > 0.7 else 1.0)   # the upper and lower lobes fuller: a wide, low mouth
            rz = r * rp.uniform(0.34, 0.46)
            rx = r * rp.uniform(0.13, 0.17)
            rc = r * rp.uniform(0.86, 0.92)
            cx = L - r * rp.uniform(0.19, 0.24)
            LV, LF = blob(rx, ry, rz, nu=16, nv=10, seed=seed + 300 + k, amp=0.14)
            LV = [(x + cx, (rc + y) * ca - z * sa, (rc + y) * sa + z * ca) for (x, y, z) in LV]
            p.add('mawlobe%d' % k, 'mount', 'tissue' if k % 2 else 'flesh2', (LV, LF))
    else:
        # flared rim: a thick lip rolled outward, with radial creases on its face
        # a rolled lip: the throat wall curls out and back over itself in a fat round roll
        cx_, cr_ = L * 0.95, (lr - r) * 0.5; rc_ = (lr + r) * 0.5
        rim = [(L * 0.6, r * 1.0)] + [(cx_ + cr_ * math.sin(math.pi * k / 10), rc_ - cr_ * math.cos(math.pi * k / 10)) for k in range(11)] + \
              [(cx_ - cr_ * 0.6, lr * 0.98), (L * 0.6, lr * 0.9)]
        V, F = revolve(rim, 64, closed=True)
        # the rim is the head's own flesh rolled outward: it grows out of the head (mount), the hull may wrap round it
        # a lip of flesh, not a ring: lumpy, a little oval, drooping at the bottom
        V = [(x + 0.06 * nf(Vector((x, y, z)).normalized()), y * (1.0 + 0.07 * nf(Vector((y, z, x)).normalized())) * 1.04,
              z * (1.0 + 0.07 * nf(Vector((z, x, y)).normalized())) * (0.96 if z > 0 else 1.06)) for (x, y, z) in V]
        p.add('lip0', 'mount', 'flesh', (V, F))
        # pores over the rim's face and its outer wall
        import random
        rp = random.Random(seed + 17); PV, PF = [], []
        for k in range(140):
            # fine radial wrinkles over the roll, from the throat's edge round to the outer wall (the picture's lip)
            a = 2 * math.pi * k / 140 + rp.uniform(-0.015, 0.015)
            pts = []; nrm_ = []
            for j in range(7):
                ph = math.pi * (0.1 + 0.8 * j / 6)
                x_ = cx_ + cr_ * math.sin(ph); rr_ = rc_ - cr_ * math.cos(ph)
                ndir = Vector((math.sin(ph - math.pi / 2) * -1, -math.cos(ph - math.pi / 2), 0))
                pts.append(Vector((x_, rr_ * math.cos(a), rr_ * math.sin(a))))
                nrm_.append(Vector((math.cos(ph - math.pi / 2) * 0 + (x_ - cx_), (rr_ - rc_) * math.cos(a), (rr_ - rc_) * math.sin(a))).normalized())
            PV_, PF_ = welt(pts, nrm_, r * 0.035, r * 0.02, n=3)
            o = len(PV); PV += PV_; PF += [tuple(x + o for x in f) for f in PF_]
        for k in range(50):
            a = rp.uniform(0, 2 * math.pi); xx = rp.uniform(L * 0.62, L * 0.86)
            c = Vector((xx, lr * 0.97 * math.cos(a), lr * 0.97 * math.sin(a))); nn = Vector((0, math.cos(a), math.sin(a)))
            vv, ff = pore(c, nn, r * rp.uniform(0.025, 0.045), n=5)
            o = len(PV); PV += vv; PF += [tuple(x + o for x in f) for f in ff]
        p.add('lipp', 'mount', 'flesh2', (PV, PF))
        # the throat's lining lit by the gland (the picture's warm glow on the inner wall)
        for k in range(10):
            a = 2 * math.pi * (k + 0.25) / 10
            pts = [Vector((L * 1.03 + 0.01 * j, (r * 1.18 + (lr - r * 1.18) * j / 4) * math.cos(a), (r * 1.18 + (lr - r * 1.18) * j / 4) * math.sin(a)))
                   for j in range(5)]
            p.add('fold%d' % k, 'mount', 'flesh2', tube(pts, [r * 0.05] * 5, n=5, flat=0.7))
        for k in range(12):
            a = 2 * math.pi * (k + 0.5) / 12
            pts = [Vector((L * (0.82 - 0.16 * j), lr * (1.0 - 0.02 * j) * math.cos(a + 0.04 * j), lr * (1.0 - 0.02 * j) * math.sin(a + 0.04 * j))) for j in range(5)]
            p.add('foldw%d' % k, 'mount', 'flesh2', tube(pts, [r * 0.1 * (1 - 0.12 * j) for j in range(5)], n=6, flat=0.6))
    # the sphincter: a muscle ring a little way inside the mouth, with radial wrinkles
    xs = L * (0.9 if style == 'folded' else 0.84)
    srole = 'body' if style == 'folded' else 'mount'   # a flared throat's sphincter sits in the head's flesh
    p.add('sphincter', srole, 'tissue', revolve([(xs - 0.08, r * 0.98), (xs - 0.03, r * 0.84), (xs + 0.04, r * 0.82), (xs + 0.08, r * 0.98)], seg, closed=True))
    for k in range(12):
        a = 2 * math.pi * k / 12
        p.add('sphincterw%d' % k, srole, 'tissue', tube([Vector((xs, r * 0.83 * math.cos(a), r * 0.83 * math.sin(a))),
                                                          Vector((xs - 0.05, r * 0.95 * math.cos(a), r * 0.95 * math.sin(a)))], [r * 0.045, r * 0.03], n=5))
    # the spines: a ring of chitin teeth leaning in and forward from the throat wall
    tz = 0.0 if style == 'folded' else -0.2   # a flared throat keeps its spines deeper, out of the lip
    for k in range(teeth):
        a = 2 * math.pi * (k + 0.5) / teeth
        c, s = math.cos(a), math.sin(a)
        b0 = Vector((L * (0.8 + tz), r * 0.92 * c, r * 0.92 * s)); b1 = Vector((L * (0.86 + tz), r * 0.72 * c, r * 0.72 * s)); b2 = Vector((L * (0.93 + tz), r * 0.55 * c, r * 0.55 * s))
        p.add('tooth%d' % k, 'body' if style == 'folded' else 'mount', 'chitin', tube([b0, b1, b2], [r * 0.07, r * 0.04, r * 0.005], n=5))
    # the bore and the gland: the gland sits deep in the throat; its light falls on the bore's wet wall, brightest at the
    # back and fading to dark tissue at the lip (the glow is down inside, never a disc at the mouth; R228 item 5 in spirit)
    ga = gland_at; gr = 0.32 if style == 'knoll' else 0.45   # a knoll's bore reads dark bow-on: a small gland far down it
    # issue 1291: a gland filling the bore read in game as a flat lit slab behind the teeth (C11's orange "PLA" sign); a
    # smaller gland leaves a dark ring of bore wall round it, so the light reads as deep in the throat
    xg = L * ga
    p.add('bore', 'mount', 'maw', revolve([(xg + r * 0.05, r * 0.7), (xg - r * 0.3, r * 0.6), (0.0, r * 0.5)], seg, cap1=True))
    xl = L * 0.9; bands = (('gland', 0.0, 0.3), ('bilewet', 0.3, 0.62), ('tissue', 0.62, 1.0))
    if style == 'knoll':
        # issue 3828 (Neon, Dec 13 review bake): a lit band down a knoll's bore read bow-on as a bright yellow ring round the
        # gland; the bore stays dark wet maw and the small gland alone carries the light
        bands = (('gland', 0.0, 0.1), ('maw', 0.1, 0.25), ('maw', 0.25, 1.0))
    for mat_, f0, f1 in bands:
        a0 = xg + (xl - xg) * f0; a1 = xg + (xl - xg) * f1
        rad0 = r * (0.7 + 0.25 * f0); rad1 = r * (0.7 + 0.25 * f1)
        p.add('bore%s' % mat_, 'mount', mat_, revolve([(a0, rad0), ((a0 + a1) / 2, (rad0 + rad1) / 2 * 0.985), (a1, rad1)], seg))
    # wet wall wrinkles along the bore, catching the light
    for k in range(16):
        a = 2 * math.pi * (k + 0.5) / 16
        pts = [Vector((xg + (xl - xg) * j / 7, r * (0.69 + 0.25 * j / 7) * math.cos(a + 0.03 * j), r * (0.69 + 0.25 * j / 7) * math.sin(a + 0.03 * j))) for j in range(8)]
        # issue 3828: every third wrinkle used to glow (bilewet); seen down the bore those straight lit tubes read as a yellow
        # crosshair of spokes (C12's maw). The wrinkles are wet tissue only; the light stays in the gland at the back.
        p.add('borew%d' % k, 'mount', 'tissue', tube(pts, [r * 0.045] * 8, n=5, flat=0.6))
    p.add('gland', 'mount', 'bile', blob(r * 0.22, r * gr, r * gr, centre=(xg, 0, 0), nu=20, nv=12, seed=seed + 3, amp=0.1))
    # issue 2460 round 3 (the fit check's DRESS test): the gland hung free in the bore. Six tethers of tissue behind it hold it
    # to the bore wall (hidden behind the gland from the bow)
    for k in range(6):
        a = 2 * math.pi * (k + 0.5) / 6; ca, sa = math.cos(a), math.sin(a)
        p.add('glandt%d' % k, 'mount', 'tissue', tube([Vector((xg - r * 0.05, r * gr * 0.65 * ca, r * gr * 0.65 * sa)), Vector((xg - r * 0.16, r * 0.5 * ca, r * 0.5 * sa)),
                                                       Vector((xg - r * 0.25, r * 0.66 * ca, r * 0.66 * sa))], [r * 0.05, r * 0.045, r * 0.06], n=5))
    if side < 0:
        # the starboard throat is the port one mirrored: its outer fold rolls lie over the top and the outer (starboard) side
        for c in p.comps:
            c['verts'] = [Vector((v.x, -v.y, v.z)) for v in c['verts']]
    # the hard point is the bile gland's face, deep in the throat (on the mesh; the glob leaves from there, issue 623 recipe);
    # the arcs and the firing lane are taken from the mouth
    p.fit = dict(muzzles=[P((xg + r * 0.22, 0, 0))], pivot=P((L * 1.02, 0, 0)), trunnion=P((L * 1.02, 0, 0)), reach=0.3, aim=D((1, 0, 0)), bore=r * 0.7, lane_from=P((L * 1.02, 0, 0)),
                 up=D((0, 0, 1)), mount='spinal', radius=r * 1.15)   # the shot leaves the bore: its lane is the bore's width
    return p


def _spine_field(p, c, RK, nsp, r, rp, th_deg, seed, axis=None, seat=None, clear=0.0):
    """short bone spines out of a knoll of radius RK centred at c (issue 1154): each a tapering shaft with a knuckle knob at
    its tip and a collar of raw tissue at its root, uneven lengths and leans, between th_deg degrees off the knoll's axis
    (local +X unless axis), plus sense pores between them. Every piece is grown into the knoll (mount). seat: seat_on() of the
    knoll's mesh, so a pore lands on the lumpy knoll and not on the ideal sphere (issue 2460 round 3)."""
    ax = Vector(axis or (1, 0, 0)).normalized(); u0 = ax.orthogonal().normalized(); v0 = ax.cross(u0)
    PV, PF = [], []
    for k in range(nsp):
        a = 2 * math.pi * (k + rp.uniform(-0.35, 0.35)) / nsp
        th = math.radians(rp.uniform(*th_deg))
        u = ax * math.cos(th) + (u0 * math.cos(a) + v0 * math.sin(a)) * math.sin(th)
        base = c + u * RK * 0.97
        d = (u + Vector((rp.uniform(-0.2, 0.2), rp.uniform(-0.2, 0.2), rp.uniform(-0.2, 0.2)))).normalized()
        ln = r * rp.uniform(0.55, 1.35); w0 = r * rp.uniform(0.1, 0.15)
        p.add('spine%d' % k, 'mount', 'bone', tube([base - d * w0 * 2, base + d * ln * 0.45, base + d * ln], [w0, w0 * 0.75, w0 * 0.45], n=6))
        p.add('spinek%d' % k, 'mount', 'bone', blob(w0 * 0.9, w0 * 0.75, w0 * 0.75, centre=tuple(base + d * ln), nu=8, nv=5, seed=seed + k, amp=0.2))
        p.add('spinec%d' % k, 'mount', 'tissue', blob(w0 * 2.2, w0 * 2.2, w0 * 2.2, centre=tuple(base), nu=10, nv=6, seed=seed + 50 + k, amp=0.2))
        for _ in range(2):
            th2 = th + rp.uniform(-0.3, 0.3); a2 = a + rp.uniform(-0.4, 0.4)
            n2 = ax * math.cos(th2) + (u0 * math.cos(a2) + v0 * math.sin(a2)) * math.sin(th2)
            q = c + n2 * RK
            vv, ff = pore(seat(q, n2, RK * 0.3) if seat else q, n2, r * rp.uniform(0.04, 0.08), n=6)
            if th2 < clear:
                continue   # issue 3828 (Neon r2/r3): a pore this near the crown sat on the lip or in the vent (drawn, not kept)
            o = len(PV); PV += vv; PF += [tuple(x + o for x in f) for f in ff]
    p.add('knollp', 'mount', 'pore', (PV, PF))


def knoll(rk, seed=0, armour=False):
    """a knoll of grown flesh (issue 1154, the spitter's lumpy back): a lumpy dome half sunk into the hull (local +Z out of the
    hull), a few wrinkle rolls round its foot and pores over it. Structure: it tears with the hull. armour (R341, the whole
    body armoured): a smooth dome with no pores, for the shell to drape over (plates.armour(drape=...)), as a pangolin's
    scales ride over its shoulders."""
    import random
    rp = random.Random(seed)
    p = Part('knoll')
    # a blister rising out of the flesh, not a ball sitting on it: low and wide, its foot skinned into the hull by the rolls
    ax, ay, az = rk * rp.uniform(1.05, 1.3), rk * rp.uniform(0.95, 1.15), rk * 0.62
    DV, DF = blob(ax, ay, az, centre=(0, 0, 0), nu=24, nv=12, seed=seed, amp=0.04 if armour else 0.12)
    p.add('dome', 'mount', 'flesh', (DV, DF))
    seat_dome = seat_on(DV, DF)
    for k in range(3):
        a0 = rp.uniform(0, 2 * math.pi); pts = []
        for j in range(9):
            a = a0 + 1.6 * j / 8
            pts.append(Vector((rk * 1.12 * math.cos(a), rk * 1.02 * math.sin(a), rk * (0.08 + 0.05 * math.sin(3 * a)))))
        p.add('roll%d' % k, 'mount', 'flesh2', tube(pts, [rk * 0.06, rk * 0.1, rk * 0.12, rk * 0.12, rk * 0.12, rk * 0.12, rk * 0.12, rk * 0.1, rk * 0.05], n=6))
    PV, PF = [], []
    for k in range(0 if armour else 24):
        a = rp.uniform(0, 2 * math.pi); th = rp.uniform(0.3, 1.3)
        n_ = Vector((math.cos(th) * math.cos(a), math.cos(th) * math.sin(a), math.sin(th)))
        vv, ff = pore(seat_dome(Vector((n_.x * rk * 1.15, n_.y * rk * 1.05, n_.z * rk * 0.62)), n_, rk * 0.4), n_, rk * rp.uniform(0.02, 0.035), n=10)
        o = len(PV); PV += vv; PF += [tuple(x + o for x in f) for f in ff]
    if PV:
        p.add('pore', 'mount', 'pore', (PV, PF))
    p.fit = dict(radius=rk)
    return p


def spine_bed(rk, spines=14, seed=0):
    """the spine bed (issue 1154): a knoll studded with growing bone spines, where a spitter regrows the spines it has spat
    (regrow). Local +Z out of the hull. Structure, not a weapon: it fires nothing."""
    import random
    rp = random.Random(seed + 9)
    p = Part('spine_bed')
    KV, KF = blob(rk * 1.05, rk, rk * 0.9, centre=(0, 0, 0), nu=28, nv=14, seed=seed, amp=0.1)
    p.add('knoll', 'mount', 'flesh', (KV, KF))
    _spine_field(p, Vector((0, 0, 0)), rk * 0.92, spines, rk * 0.42, rp, (5, 62), seed, axis=(0, 0, 1), seat=seat_on(KV, KF))
    p.fit = dict(radius=rk)
    return p


# ------------------------------------------------------------------------------------------------ tendrils and spore glands
def _tendril(p, name, root, d0, length, r0, seed, curl=1.0, role='turn', rings=True, n=7, k=18, sweep=None):
    """one hooked tendril from root along d0 (a unit direction), curling at its end; adds stalk, rings, barb and acid pores.
    sweep: an extra direction the tendril bends toward along its length (a mane streaming aft). Returns the tip."""
    import random
    rnd = random.Random(seed)
    d = Vector(d0).normalized()
    side = d.cross(Vector((0, 0, 1)))
    side = side.normalized() if side.length > 1e-6 else Vector((0, 1, 0))
    bend = d.cross(side).normalized()   # toward which the tip curls
    if rnd.random() < 0.5:
        bend = -bend
    pts = []; rad = []
    pos = Vector(root); h = length / k
    ax = side   # a positive turn about `side` curls the tendril up and over, never down into the hull
    for i in range(k + 1):
        t = i / k
        pts.append(pos.copy()); rad.append(r0 * (1 - 0.85 * t ** 1.3) + 0.004)
        ang = curl * 2.4 * t ** 2.2 + 0.1 * math.sin(t * 7 + seed)
        dd = Matrix.Rotation(ang, 3, ax) @ Vector(d0).normalized()
        if sweep:
            # a mane streams: it bends aft along its length and waves side to side
            dd = (dd + Vector(sweep) * t * 1.2 + side * 0.35 * t * math.sin(t * 9 + seed)).normalized()
        pos = pos + dd * h
    p.add('stalk%s' % name, role, 'flesh' if seed % 3 else 'flesh2', tube(pts, rad, n=n, cap0=False))
    if rings:
        _add_tube_rings(p, 'ring%s' % name, pts, rad, 2, r0 * 0.3, k=1.18, mat='flesh2', role=role, n=n)
    # the barb: a hooked chitin claw at the tip
    pts2, T, N, B = _frames(pts)
    tip = pts2[-1]; tt = T[-1]; bn = N[-1]
    hook = [tip - tt * r0 * 0.5, tip + tt * r0 * 1.2, tip + tt * r0 * 2.2 + bn * r0 * 1.0, tip + tt * r0 * 2.4 + bn * r0 * 2.0]
    p.add('barb%s' % name, role, 'chitin', tube(hook, [r0 * 0.32, r0 * 0.28, r0 * 0.16, 0.003], n=5))
    # acid pores just behind the barb
    for j, ii in enumerate((k - 2, k - 4)):
        q = pts2[ii]; nn = N[ii] if j == 0 else B[ii]
        p.add('pore%s%d' % (name, j), role, 'bilewet', pore(q + nn * rad[ii] * 0.85, nn, rad[ii] * 0.42, n=6))
    return tip


def gun(barrels=2, cal=0.12, blen=2.0, size=1.0, mount='turret', pitch=0.0, variant=0, seg=6, weapon='tendril', count=14,
        spread=1.0, seed=0, mane_len=0.0, mane_drop=0.0, drape=None, patch=0.0, compact=False):
    """a Chorus weapon organ, built from what it is (WEAPONS). Origin on the hull at the mount centre, +Z the mount normal,
    +X the rest aim. tendril: a crown of `count` hooked tendrils `blen` long from a sphincter on a muscle mound (turns);
    with mane_len > 0 a mane: the tendrils rooted along a crest mane_len long (fixed, mount 'spinal' in the fit check).
    spores: a spore gland hanging from its neck (the belly), its spout curling forward to a rosette of pores (turns)."""
    p = Part('gun')
    s = size
    if weapon == 'tendril' and drape:
        # the drape (C12, issue 1153): a low mound of knotted muscle holding a few heavy tendrils, cables of flesh with blunt
        # rounded tips and no claws, lying back over the hull and down its flanks at rest (fixed: they reach every way at once).
        # drape: one path per tendril in the mount's frame (the ship lays each on its own hull), with its root radius.
        p.type = 'drape'
        import random
        rnd = random.Random(seed + 13)
        R = 0.42 * s
        # Issue 3451: fuller solid root mound + inner core under the knot cords closes the dorsal
        # skybox pinholes seen at close range on B19_11 without changing the draped silhouette.
        p.add('root', 'mount', 'flesh', blob(R * 1.62, R * 1.42, R * 0.72, centre=(0, 0, -0.05), nu=30, nv=14, seed=seed, amp=0.10))
        p.add('rootc', 'mount', 'flesh', blob(R * 1.05, R * 0.95, R * 0.42, centre=(0, 0, R * 0.24), nu=24, nv=10, seed=seed + 3, amp=0.06))
        # the knot: thick muscle cords looping over the mound, the tendrils' roots twisted together
        for k in range(9):
            a0 = rnd.uniform(0, 2 * math.pi); sw = rnd.uniform(1.2, 2.4)
            pts = []
            for j in range(7):
                t = j / 6; a = a0 + sw * t
                rr = R * (0.35 + 0.95 * math.sin(math.pi * t) * rnd.uniform(0.85, 1.0))
                pts.append(Vector((rr * math.cos(a) * 1.15, rr * math.sin(a), R * (0.40 - 0.28 * (rr / R) ** 2) + R * 0.04)))
            p.add('knot%d' % k, 'mount', 'flesh2' if k % 2 else 'flesh', tube(pts, [R * 0.12, R * 0.17, R * 0.2, R * 0.2, R * 0.17, R * 0.13, R * 0.09], n=7, flat=0.75))
        tips = []; tops = []
        for i, d in enumerate(drape):
            pts = [Vector(q) for q in d['pts']]; r0 = d['r']
            n_ = len(pts)
            rad = [r0 * (1.0 - 0.28 * (j / (n_ - 1)) ** 1.4) * (1 + 0.06 * math.sin(j * 1.9 + i)) for j in range(n_)]
            p.add('stalk%02d' % i, 'body', 'flesh' if i % 2 else 'flesh2', tube(pts, rad, n=10, cap0=True, cap1=False))
            _add_tube_rings(p, 'ring%02d' % i, pts, rad, 3, r0 * 0.28, k=1.12, mat='flesh2', role='body', n=10)
            # the blunt tip: a rounded swollen end with a recessed dark sense pore seated on its outer tip
            tp = pts[-1]; tt = (pts[-1] - pts[-2]).normalized()
            TV, TF = blob(rad[-1] * 1.18, rad[-1] * 1.12, rad[-1] * 1.12, centre=tuple(tp + tt * rad[-1] * 0.35), nu=14, nv=9, seed=seed + i, amp=0.08)
            p.add('tip%02d' % i, 'body', 'flesh', (TV, TF))
            p.add('pore%02d' % i, 'body', 'pore', pore(seat_on(TV, TF)(tp + tt * rad[-1] * 1.47, tt, rad[-1] * 0.65), tt, rad[-1] * 0.22, n=6))
            tips.append(tp); tops.append(pts[min(2, n_ - 1)])
        pivot = Vector((0, 0, R * 0.62))
        # the lash leaves from the knot's top, where every tendril rises from the mound
        mz = [Vector((R * 0.5 * math.cos(2 * math.pi * k / max(1, barrels)), R * 0.5 * math.sin(2 * math.pi * k / max(1, barrels)), R * 0.62)) for k in range(max(1, barrels))]
        p.fit = dict(pivot=P(pivot), trunnion=P(pivot), muzzles=[P(m) for m in mz], reach=max((t - pivot).length for t in tips),
                     aim=D((1, 0, 0)), up=D((0, 0, 1)), mount='spinal', radius=R * 1.55)
        return p
    if weapon == 'tendril' and mane_len <= 0:
        p.type = 'tendril'
        R = 0.42 * s
        if compact:
            # Issue 3551 (Ryan Dec 10, Option B): low-profile armored ventral grappling socket with
            # short, coiled/hooked armored chitin prongs hugging the socket collar (zero upright plant tuft
            # or flailing whips sticking into space). Clears curved belly across 360 deg turret sweep.
            p.add('root', 'mount', 'carapace',
                  blob(R * 1.48, R * 1.16, R * 0.44, centre=(-0.06 * R, 0, 0.02 * R), nu=28, nv=12, seed=seed, amp=0.06))
            # Ribbed sculpted chitin collar buttresses anchoring the grappling socket into the keel.
            for k in range(6):
                a = 2 * math.pi * k / 6
                pts = [
                    Vector((R * 0.82 * math.cos(a), R * 0.72 * math.sin(a), R * 0.40)),
                    Vector((R * 1.38 * math.cos(a), R * 1.12 * math.sin(a), R * 0.04)),
                ]
                p.add('rootr%d' % k, 'mount', 'carapace', tube(pts, [R * 0.14, R * 0.18], n=6, flat=0.70))
            # Armored chitin forward cowl lip arching tightly over the socket rim.
            cpts = [Vector((R * 0.65 - 0.30 * R * ((j - 3) / 3.0) ** 2, R * 0.86 * (j - 3) / 3.0,
                            R * 0.34 - 0.14 * R * ((j - 3) / 3.0) ** 2)) for j in range(7)]
            cnrms = [Vector((0.30, 0.35 * (j - 3) / 3.0, 1.0)).normalized() for j in range(7)]
            p.add('rootc', 'mount', 'carapace', welt(cpts, cnrms, R * 0.34, R * 0.16, n=6))
            zt = R * 0.46
            # Recessed muscular sphincter collar + dark inner grappling orifice (turns with prongs).
            p.add('sphincter', 'turn', 'tissue',
                  revolve([(zt - 0.04 * R, R * 0.74), (zt + 0.12 * R, R * 0.70), (zt + 0.18 * R, R * 0.50),
                           (zt + 0.08 * R, R * 0.34), (zt - 0.04 * R, R * 0.36)], 24, closed=True, axis='Z'))
            p.add('bore', 'turn', 'maw',
                  revolve([(zt + 0.06 * R, R * 0.35), (zt - 0.05 * R, R * 0.24), (zt - 0.12 * R, 0.002)], 16, axis='Z'))
            n_prongs = max(4, min(8, count))
            tips = []
            for i in range(n_prongs):
                a = 2 * math.pi * (i + 0.5) / n_prongs
                ca, sa = math.cos(a), math.sin(a)
                out_v = Vector((ca, sa, 0.0))
                tan_v = Vector((-sa, ca, 0.0))
                # Short heavy armored curved grappling prong emerging from the sphincter, arching low
                # and curling tightly inward-and-tangentially like a retracted predatory claw.
                p0 = Vector((R * 0.48 * ca, R * 0.48 * sa, zt + 0.02 * R))
                p1 = p0 + out_v * (R * 0.28) + tan_v * (R * 0.06) + Vector((0, 0, R * 0.24))
                p2 = p0 + out_v * (R * 0.52) + tan_v * (R * 0.18) + Vector((0, 0, R * 0.40))
                p3 = p0 + out_v * (R * 0.42) + tan_v * (R * 0.30) + Vector((0, 0, R * 0.52))
                p4 = p0 + out_v * (R * 0.16) + tan_v * (R * 0.32) + Vector((0, 0, R * 0.56))
                pts = [p0, p1, p2, p3, p4]
                r0 = max(cal * 0.72, R * 0.16)
                rads = [r0, r0 * 0.88, r0 * 0.70, r0 * 0.48, r0 * 0.24]
                p.add('stalk%02d' % i, 'turn', 'carapace', tube(pts, rads, n=7, cap0=True))
                _add_tube_rings(p, 'ring%02d' % i, pts, rads, 1, r0 * 0.32, k=1.20, mat='chitin', role='turn', n=7)
                # Hooked calcified chitin/bone grappling barb curled tight at the prong tip.
                tt = (p4 - p3).normalized()
                in_dir = (-out_v * 0.75 + Vector((0, 0, -0.35))).normalized()
                barb_pts = [p4 - tt * (r0 * 0.2), p4 + tt * (r0 * 0.65) + in_dir * (r0 * 0.25),
                            p4 + tt * (r0 * 1.05) + in_dir * (r0 * 0.85)]
                p.add('barb%02d' % i, 'turn', 'bone', tube(barb_pts, [r0 * 0.30, r0 * 0.18, 0.004], n=5))
                # Matte recessed acid pore seated behind the barb (no neon glow flare).
                p.add('pore%02d' % i, 'turn', 'pore', pore(p3 + out_v * (rads[3] * 0.80), out_v, rads[3] * 0.44, n=6))
                tips.append(barb_pts[-1])
            pivot = Vector((0, 0, zt + 0.26 * R))
            reach = max((t - pivot).length for t in tips)
            step = max(1, len(tips) // max(1, barrels))
            p.fit = dict(pivot=P(pivot), trunnion=P(pivot),
                         muzzles=[P(t) for t in tips[::step][:max(1, barrels)]],
                         reach=reach, aim=D((1, 0, 0)), up=D((0, 0, 1)), mount=mount, radius=R * 1.48)
            return p
        p.add('root', 'mount', 'flesh', blob(R * 1.9, R * 1.9, R * 0.7, centre=(0, 0, -0.05), nu=28, nv=12, seed=seed, amp=0.08))
        for k in range(12):
            a = 2 * math.pi * k / 12
            pts = [Vector((R * 0.7 * math.cos(a), R * 0.7 * math.sin(a), R * 0.55)), Vector((R * 1.3 * math.cos(a), R * 1.3 * math.sin(a), R * 0.42)),
                   Vector((R * 1.8 * math.cos(a), R * 1.8 * math.sin(a), R * 0.12))]
            p.add('rootw%d' % k, 'mount', 'flesh2', tube(pts, [R * 0.09, R * 0.1, R * 0.06], n=5, flat=0.6))
        zt = R * 0.62
        p.add('sphincter', 'turn', 'tissue', revolve([(zt - 0.02, R * 0.95), (zt + 0.1 * s, R * 0.92), (zt + 0.16 * s, R * 0.7), (zt + 0.1 * s, R * 0.5), (zt, R * 0.5)],
                                                     24, closed=True, axis='Z'))
        tips = []
        import random
        rnd = random.Random(seed + 11)
        for i in range(count):
            a = 2 * math.pi * (i + 0.5 * (i % 2)) / count
            ring = 0.62 if i % 2 else 0.32
            root = Vector((R * ring * math.cos(a), R * ring * math.sin(a), zt + 0.05 * s))
            el = math.radians(rnd.uniform(58, 78) if i % 2 == 0 else rnd.uniform(46, 64))
            d0 = Vector((math.cos(a) * math.cos(el) * spread, math.sin(a) * math.cos(el) * spread, math.sin(el)))
            Ln = blen * rnd.uniform(0.7, 1.05)
            # the tips curl outward and over (the picture's crown), the roots rise steeply so no curl comes back to the hide
            tips.append(_tendril(p, 't%02d' % i, root, d0, Ln, cal * rnd.uniform(0.85, 1.15), seed * 100 + i, curl=-rnd.uniform(0.45, 0.75)))
        pivot = Vector((0, 0, zt + 0.1 * s))
        reach = max((t - pivot).length for t in tips)
        p.fit = dict(pivot=P(pivot), trunnion=P(pivot), muzzles=[P(t) for t in tips[::max(1, len(tips) // barrels)][:max(1, barrels)]],
                     reach=reach, aim=D((1, 0, 0)), up=D((0, 0, 1)), mount=mount, radius=R * 1.9)
        return p
    if weapon == 'tendril':
        # the mane (C11): a crest of muscle along the back, the tendrils rooted in rows along it, streaming up and aft
        p.type = 'mane'
        if compact:
            # Issue 3551 (Ryan Dec 10): tamed low-slung armored aft-swept grappling crest hugging the stern
            # carapace slope smoothly behind the dorsal spike row (organic curved tapered barbs, zero hair broom
            # or flat comb silhouette).
            Lm = mane_len; W = 0.25 * s
            sec = []
            for i in range(17):
                t = i / 16; x = -Lm * t
                k_ = math.sin(math.pi * (0.08 + 0.84 * t)) ** 0.55
                # Armored ridge mount spans deep into the hull (-0.34*s) up to the barb roots (+0.18*s) so
                # the crest sits flush on the sculpted stern carapace with zero floating gap or body-hull clash.
                sec.append((x, [(W * k_ * math.cos(a),
                                 (0.18 * s + W * 0.65 * k_) * max(0.0, math.sin(a)) ** 0.75 - 0.34 * s * (1.0 - max(0.0, math.sin(a))) - mane_drop * t)
                                for a in [math.pi * j / 15 for j in range(16)]]))
            V, F = prism([(x, [(y, z) for (y, z) in ring]) for x, ring in sec])
            p.add('root', 'mount', 'flesh', (V, F))
            p.add('crest', 'mount', 'tissue',
                  welt([Vector((-Lm * t, 0, (0.14 * s + W * 0.55 * math.sin(math.pi * (0.08 + 0.84 * t)) ** 0.55) - mane_drop * t))
                        for t in [j / 16 for j in range(17)]], [Vector((0, 0, 1))] * 17, W * 0.52, 0.06 * s))
            n_barbs = max(6, count)
            tips = []
            for i in range(n_barbs):
                t = i / max(1, n_barbs - 1)
                tx = 0.08 + 0.78 * t
                x = -Lm * tx
                sg = 1 if i % 2 else -1
                # Organic staggered pair width tapering smoothly into the stern spine.
                y = sg * W * (0.18 * (1.0 - 0.55 * t))
                crest_z = 0.14 * s + W * 0.45 * math.sin(math.pi * (0.08 + 0.84 * tx)) ** 0.55 - mane_drop * tx
                z_root = max(crest_z, -mane_drop * tx + 0.21 * s)
                # Graceful organically arching, progressively shorter & flatter swept barbs continuing the dorsal taper.
                el = math.radians(22.0 * (1.0 - 0.58 * t) + (2.5 if i % 2 == 0 else -2.0))
                az = math.radians(180.0 + sg * (16.0 - 10.0 * t))
                d0 = Vector((math.cos(az) * math.cos(el), math.sin(az) * math.cos(el), math.sin(el))).normalized()
                Ln = blen * (1.10 - 0.48 * (t ** 0.85))
                r0 = cal * (1.26 - 0.40 * t)
                k_seg = 14
                pts = []; rads = []
                pos = Vector((x, y, z_root))
                h_step = Ln / k_seg
                slope_z = -mane_drop / max(0.5, Lm)
                for j in range(k_seg + 1):
                    u = j / k_seg
                    pts.append(pos.copy())
                    rads.append(r0 * (1.0 - 0.86 * (u ** 1.15)) + 0.006)
                    # Curved organic arch: rises gently off the crest then arcs sleekly aft along the tail slope.
                    arch_z = 0.18 * (1.0 - 1.9 * u) * (1.0 - 0.45 * t) + slope_z * 0.25 * u
                    wiggle_y = sg * (0.08 * math.sin(math.pi * u) - 0.05 * u * u)
                    dd = (d0 + Vector((-0.75 * u, wiggle_y, arch_z))).normalized()
                    pos = pos + dd * h_step
                p.add('stalkm%02d' % i, 'body', 'carapace', tube(pts, rads, n=7, cap0=True))
                _add_tube_rings(p, 'ringm%02d' % i, pts, rads, 4, r0 * 0.30, k=1.18, mat='chitin', role='body', n=7)
                pts2, T_f, N_f, _B_f = _frames(pts)
                tp = pts2[-1]; tt = T_f[-1]; bn = N_f[-1]
                hook = [tp - tt * r0 * 0.30, tp + tt * r0 * 0.95, tp + tt * r0 * 1.65 + Vector((0, 0, -r0 * 0.35))]
                p.add('barbm%02d' % i, 'body', 'bone', tube(hook, [r0 * 0.30, r0 * 0.18, 0.004], n=5))
                p.add('porem%02d' % i, 'body', 'pore', pore(pts2[-3] + bn * rads[-3] * 0.80, bn, rads[-3] * 0.38, n=6))
                tips.append(hook[-1])
            pivot = Vector((-Lm * 0.38, 0, W * 0.68 - 0.08 * s - mane_drop * 0.38 + 0.64 * s))
            p.fit = dict(pivot=P(pivot), trunnion=P(pivot),
                         muzzles=[P(t) for t in sorted(tips, key=lambda v: -v.z)[:max(1, barrels)]],
                         reach=max((t - pivot).length for t in tips), aim=D((1, 0, 0)), up=D((0, 0, 1)),
                         mount='spinal', radius=W * 1.45)
            return p
        Lm = mane_len; W = 0.32 * s
        sec = []
        for i in range(17):
            t = i / 16; x = -Lm * t
            k_ = math.sin(math.pi * (0.06 + 0.88 * t)) ** 0.6
            sec.append((x, [(W * k_ * math.cos(a) * (1 + 0.08 * math.sin(i * 1.7 + j)), (W * 0.85 * k_) * max(0.0, math.sin(a)) ** 0.8 - 0.25 * s - mane_drop * t)
                            for j, a in enumerate([math.pi * j / 15 for j in range(16)])]))
        V, F = prism([(x, [(y, z) for (y, z) in ring]) for x, ring in sec])
        p.add('root', 'mount', 'flesh', (V, F))
        p.add('crest', 'mount', 'tissue', welt([Vector((-Lm * t, 0, W * 0.85 * math.sin(math.pi * (0.06 + 0.88 * t)) ** 0.6 - 0.25 * s - mane_drop * t)) for t in [j / 16 for j in range(17)]],
                                                [Vector((0, 0, 1))] * 17, W * 0.55, 0.06 * s))
        import random
        rnd = random.Random(seed + 7)
        tips = []
        for i in range(count):
            t = (i + 0.5) / count
            x = -Lm * (0.05 + 0.9 * t)
            sg = 1 if i % 2 else -1
            y = sg * W * rnd.uniform(0.1, 0.55)
            z = max(W * 0.85 * math.sin(math.pi * (0.06 + 0.88 * (0.05 + 0.9 * t))) ** 0.6 - 0.25 * s, 0.06) + 0.02 - mane_drop * (0.05 + 0.9 * t) - abs(y) * 0.3
            el = math.radians(rnd.uniform(30, 52))
            az = math.radians(180 + sg * rnd.uniform(12, 62))
            d0 = Vector((math.cos(az) * math.cos(el) * 0.75, math.sin(az) * math.cos(el) * 1.2, math.sin(el)))
            tips.append(_tendril(p, 'm%02d' % i, Vector((x, y, z)), d0, blen * rnd.uniform(0.75, 1.1), cal * rnd.uniform(0.8, 1.15), seed * 100 + i,
                                 curl=rnd.uniform(-0.25, 0.35), role='body', n=6, k=18, sweep=(-0.6, sg * 0.2, -0.15)))
        pivot = Vector((-Lm * 0.5, 0, W * 0.85 - 0.25 * s - mane_drop * 0.5 + 0.8 * s))
        for c in p.comps:
            if c['role'] == 'turn':
                c['role'] = 'body'
        p.fit = dict(pivot=P(pivot), trunnion=P(pivot), muzzles=[P(t) for t in sorted(tips, key=lambda v: -v.z)[:max(1, barrels)]],
                     reach=max((t - pivot).length for t in tips), aim=D((1, 0, 0)), up=D((0, 0, 1)), mount='spinal', radius=W * 1.5)
        return p
    if weapon == 'spores' and patch > 0:
        return spore_patch(patch, barrels=barrels, seed=seed, mount=mount)
    # ---- spores: the spore gland
    p.type = 'spore'
    R = 0.45 * s
    if compact:
        # Issue 3551 r2: low-profile armored chitin spore-turret pod seated on a ribbed socket collar
        # instead of a pendulous spherical bulb hanging on a thin stalk (clears curved belly across 360 deg).
        p.add('root', 'mount', 'carapace', blob(R * 1.12, R * 1.02, R * 0.56, centre=(0, 0, 0.02 * R), nu=24, nv=10, seed=seed, amp=0.07))
        # Ribbed chitin socket collar anchoring the turning pod to the hull belly.
        for k in range(6):
            a = 2 * math.pi * k / 6
            pts = [Vector((R * 0.68 * math.cos(a), R * 0.64 * math.sin(a), R * 0.44)),
                   Vector((R * 1.08 * math.cos(a), R * 0.98 * math.sin(a), R * 0.08))]
            p.add('rootr%d' % k, 'mount', 'carapace', tube(pts, [R * 0.14, R * 0.17], n=6, flat=0.72))
        neck = [Vector((0, 0, R * 0.48)), Vector((0.02 * s, 0, R * 0.76)), Vector((0.03 * s, 0, R * 1.02))]
        p.add('rootn', 'turn', 'carapace', tube(neck, [R * 0.62, R * 0.58, R * 0.64], n=14))
        cz = R * 1.10
        # Elongated swept-aft armored carapace turret housing (flattened against belly, zero ball read).
        p.add('sac', 'turn', 'carapace', blob(R * 1.18, R * 0.80, R * 0.46, centre=(-0.08 * R, 0, cz), nu=28, nv=14, seed=seed + 1, amp=0.05))
        # Two overlapping shingled chitin armor cowl ridges over the turning turret housing.
        for ci, (cx_, w_, h_) in enumerate(((0.16 * R, R * 0.66, R * 0.16), (-0.36 * R, R * 0.56, R * 0.15))):
            pts = [Vector((cx_ - 0.10 * R * abs(j - 3) / 3.0, w_ * (j - 3) / 3.0, cz + R * 0.36 - 0.12 * R * ((j - 3) / 3.0) ** 2))
                   for j in range(7)]
            nrms = [Vector((0.20, 0.35 * (j - 3) / 3.0, 1.0)).normalized() for j in range(7)]
            p.add('cowl%d' % ci, 'turn', 'carapace', welt(pts, nrms, R * 0.32, h_, n=6))
        import random
        rnd = random.Random(seed + 5)
        for k in range(4):
            a = 2 * math.pi * (k + 0.5) / 4
            pts = [Vector((-0.08 * R + R * 1.12 * math.cos(th) * math.cos(a),
                           R * 0.76 * math.cos(th) * math.sin(a),
                           cz + R * 0.43 * math.sin(th)))
                   for th in (-0.20 + 1.00 * j / 5.0 for j in range(6))]
            p.add('vein%d' % k, 'turn', 'vein', tube(pts, [R * 0.036] * 6, n=5, flat=0.7))
        # Sleek forward-curled armored spore spout ending in a pore rosette.
        sp = [Vector((R * 0.42, 0, cz + R * 0.18)), Vector((R * 0.96, 0, cz + R * 0.36)),
              Vector((R * 1.42, 0, cz + R * 0.40)), Vector((R * 1.72, 0, cz + R * 0.30))]
        p.add('spout', 'turn', 'carapace', tube(sp, [R * 0.30, R * 0.25, R * 0.23, R * 0.26], n=12, cap1=False))
        mz = sp[-1]
        p.add('spoutlip', 'turn', 'tissue', moved(revolve([(-0.02, R * 0.18), (0.03, R * 0.29), (0.06, R * 0.26), (0.02, R * 0.15)], 14, closed=True),
                                                  frame(mz, (sp[-1] - sp[-2]).normalized(), (0, 0, 1))))
        dirv = (sp[-1] - sp[-2]).normalized()
        u = dirv.orthogonal().normalized(); w = dirv.cross(u)
        muzzles = []
        for k in range(6):
            a = 2 * math.pi * k / 6
            c = mz + dirv * 0.03 + (u * math.cos(a) + w * math.sin(a)) * R * 0.15
            p.add('pore%d' % k, 'turn', 'bilewet', pore(c, dirv, R * 0.05, n=6))
            muzzles.append(c)
        p.add('pore6', 'turn', 'bile', pore(mz + dirv * 0.04, dirv, R * 0.07, n=6))
        pivot = Vector((0, 0, cz))
        p.fit = dict(pivot=P(pivot), trunnion=P(pivot), muzzles=[P(m) for m in muzzles[:max(1, barrels)]],
                     reach=(mz - pivot).length + 0.1, aim=D((1, 0, 0)), up=D((0, 0, 1)), mount=mount, radius=R * 1.20)
        return p
    p.add('root', 'mount', 'flesh', blob(R * 0.85, R * 0.85, R * 0.55, centre=(0, 0, 0.0), nu=20, nv=10, seed=seed, amp=0.1))
    neck = [Vector((0, 0, 0.2 * s)), Vector((0.02 * s, 0, R * 0.6)), Vector((0.05 * s, 0, R * 1.0))]
    p.add('rootn', 'turn', 'flesh2', tube(neck, [R * 0.55, R * 0.45, R * 0.5], n=12))
    cz = R * 1.0 + R * 0.95
    p.add('sac', 'turn', 'flesh', blob(R * 1.05, R * 1.0, R * 1.1, centre=(0.05 * s, 0, cz), nu=24, nv=14, seed=seed + 1, amp=0.07))
    import random
    rnd = random.Random(seed + 5)
    for k in range(5):
        a = 2 * math.pi * (k + rnd.random() * 0.3) / 5
        pts = []
        for j in range(7):
            th = -0.9 + 1.9 * j / 6
            rr = R * 1.06
            pts.append(Vector((0.05 * s + rr * math.cos(th) * math.cos(a + 0.12 * math.sin(j)), rr * math.cos(th) * math.sin(a + 0.12 * math.sin(j)),
                               cz + R * 1.12 * math.sin(th))))
        p.add('vein%d' % k, 'turn', 'bilewet', tube(pts, [R * 0.045] * 7, n=5, flat=0.7))
    # the spout: from the sac's far side curling forward, a rosette of pores at its mouth
    sp = [Vector((0.05 * s + R * 0.35, 0, cz + R * 0.85)), Vector((0.05 * s + R * 0.85, 0, cz + R * 1.15)), Vector((0.05 * s + R * 1.3, 0, cz + R * 1.2)),
          Vector((0.05 * s + R * 1.65, 0, cz + R * 1.05))]
    p.add('spout', 'turn', 'flesh2', tube(sp, [R * 0.34, R * 0.3, R * 0.27, R * 0.3], n=12, cap1=False))
    mz = sp[-1]
    p.add('spoutlip', 'turn', 'tissue', moved(revolve([(-0.02, R * 0.22), (0.03, R * 0.34), (0.06, R * 0.3), (0.02, R * 0.18)], 14, closed=True),
                                              frame(mz, (sp[-1] - sp[-2]).normalized(), (0, 0, 1))))
    dirv = (sp[-1] - sp[-2]).normalized()
    u = dirv.orthogonal().normalized(); w = dirv.cross(u)
    muzzles = []
    for k in range(6):
        a = 2 * math.pi * k / 6
        c = mz + dirv * 0.03 + (u * math.cos(a) + w * math.sin(a)) * R * 0.17
        p.add('pore%d' % k, 'turn', 'bilewet', pore(c, dirv, R * 0.06, n=6))
        muzzles.append(c)
    p.add('pore6', 'turn', 'bile', pore(mz + dirv * 0.04, dirv, R * 0.08, n=6))
    pivot = Vector((0, 0, cz))
    p.fit = dict(pivot=P(pivot), trunnion=P(pivot), muzzles=[P(m) for m in muzzles[:max(1, barrels)]], reach=(mz - pivot).length + 0.1,
                 aim=D((1, 0, 0)), up=D((0, 0, 1)), mount=mount, radius=R * 1.15)
    return p


# ------------------------------------------------------------------------------------------------ the pulse vent (engine)
VEIL_ROOT = 0.22   # share of a veil's length from the vent that glows (R341 round 3, Neon: the Chorus read at camera 170)
VEIL_RIB = 0.45    # share of each rib's length from the vent (the root part of the rib)
# issue 3828 (Neon, Dec 13 review bake, C12 stern): the glowing (veilroot) rib roots read as straight bright yellow spokes
# fanning out of the vents (Ryan, Dec 3: avoid the bright green-yellow ichor; Nov 20: "a yellow random strip near the tail").
# The rib roots are dark wet sinew veins in the veil now; the light stays deep in the vent (the 'bile' glow blob).
VEIL_RIB_ZONE = 'sinew'


def _used(V, F):
    """(V, F) keeping only the vertices the faces use, re-indexed"""
    keep = sorted({v for f in F for v in f})
    idx = {v: n for n, v in enumerate(keep)}
    return [V[v] for v in keep], [tuple(idx[v] for v in f) for f in F]


def engine_bell(r_exit, body_len, bell_len=None, body_r=None, throat=0.6, rings=3, nose='flat', seg=24, trail='membrane',
                trails=3, trail_len=None, out_dir=None, seed=0, veil=1.0, fan=0.75, splay=22.0, clean_veil=False):
    """the pulse vent (no nozzle): exhaust leaves along -X; origin at the centre of the vent's mouth.
    root: a muscular cone running forward body_len into the hull (mount); fold: radial folds round the mouth; sphincter: the
    muscle ring that squeezes each pulse; throat: the dark funnel; glow: bile light deep in it. trail: 'membrane' veils (C10)
    or 'filament' strands with glowing nodes (C11), rooted on the rim and splayed away from the ship's axis (out_dir, a
    direction in the local Y-Z plane) so they never hang in a neighbour's jet."""
    p = Part('engine')
    br = body_r or r_exit * 1.35
    nf = _noise(seed)
    prof = [(-0.04, r_exit * 1.02), (r_exit * 0.25, r_exit * 1.28), (r_exit * 0.9, br), (body_len * 0.6, br * 1.05), (body_len, br * 0.9),
            (body_len + br * 0.25, 0.001)]
    V, F = revolve(prof, seg, cap0=False)
    V = [(x, y * (1 + 0.06 * nf(Vector((x, y, z)).normalized())), z * (1 + 0.06 * nf(Vector((z, x, y)).normalized()))) for (x, y, z) in V]
    p.add('root', 'mount', 'flesh', (V, F))
    for k in range(rings * 4):
        a = 2 * math.pi * k / (rings * 4)
        pts = [Vector((-0.02, r_exit * 1.05 * math.cos(a), r_exit * 1.05 * math.sin(a))), Vector((r_exit * 0.35, r_exit * 1.32 * math.cos(a + 0.05), r_exit * 1.32 * math.sin(a + 0.05))),
               Vector((r_exit * 0.95, br * 1.02 * math.cos(a + 0.1), br * 1.02 * math.sin(a + 0.1)))]
        p.add('fold%d' % k, 'mount', 'flesh2', tube(pts, [r_exit * 0.09, r_exit * 0.11, r_exit * 0.05], n=5, flat=0.6))
    p.add('sphincter', 'body', 'tissue', revolve([(0.04, r_exit * 1.04), (-0.05, r_exit * 0.98), (-0.06, r_exit * 0.8), (0.03, r_exit * 0.72), (0.08, r_exit * 0.9)],
                                                 seg, closed=True))
    p.add('throat', 'body', 'maw', revolve([(0.04, r_exit * 0.74), (r_exit * 0.5, r_exit * 0.55), (r_exit * 1.0, r_exit * 0.3)], seg, cap1=True))
    p.add('glow', 'body', 'bile', blob(r_exit * 0.28, r_exit * 0.42, r_exit * 0.42, centre=(r_exit * 0.8, 0, 0), nu=12, nv=8, seed=seed + 1, amp=0.1))
    tl = trail_len or r_exit * 6
    od = Vector(out_dir or (0, 0, 1)); od.x = 0.0
    od = od.normalized() if od.length > 1e-6 else Vector((0, 0, 1))
    import random
    rnd = random.Random(seed + 9)
    for i in range(trails):
        a0 = math.atan2(od.z, od.y) + (i - (trails - 1) / 2) * fan
        rv = Vector((0, math.cos(a0), math.sin(a0)))
        sp = math.radians(splay + 6 * rnd.random())
        if trail == 'veil' and clean_veil:
            # Issue 3451 run 2: one continuous watertight manifold veil sheet with real tapered thickness along
            # true local surface normals, organic dark ribs sculpted into the sheet (no piercing membranew tubes,
            # no open j=jr split that flips normals under recalc), layered splay so adjacent petals do not slice
            # through each other, and glowing root veins riding cleanly outside the top surface (zero crossings).
            # Gated by clean_veil so locked B22_11 (C14) has zero drift.
            m, q = 24, 13
            fan_eff = max(fan, 0.76 if trails >= 3 else 1.10)
            a_v = math.atan2(od.z, od.y) + (i - (trails - 1) / 2) * fan_eff
            rv_v = Vector((0, math.cos(a_v), math.sin(a_v)))
            layer = (1.0 if (i % 2) else -1.0) if trails > 1 else 0.0
            sp_v = math.radians(splay + layer * 10.5 + 2.5 * rnd.random())
            wv0 = rv_v.cross(Vector((1, 0, 0))).normalized()
            ph = rnd.uniform(0, 6.3)
            grid = []
            nvs = []
            us = [k / (q - 1) - 0.5 for k in range(q)]
            rib_us = (-1.0 / 3.0, 0.0, 1.0 / 3.0)
            for j in range(m + 1):
                t = j / m
                tw = 0.35 * t * t + 0.12 * math.sin(t * 3.0 + ph) * t
                wv = (wv0 * math.cos(tw) + rv_v * math.sin(tw)).normalized()
                nv = wv.cross(Vector((-1, 0, 0))).normalized()
                c = rv_v * r_exit * (0.95 + 0.14 * (i % 2)) + Vector((-tl * t, 0, 0)) + rv_v * tl * t * math.tan(sp_v) \
                    + wv0 * 0.08 * tl * math.sin(t * 4.2 + ph) * t + rv_v * 0.06 * tl * math.sin(t * 5.5 + 2 * ph) * t
                w = veil * r_exit * 1.95 * (0.08 + 0.92 * math.sin(math.pi * min(1.0, 0.05 + 0.75 * t)) ** 1.6) * (1 + 0.12 * math.sin(t * 9 + i))
                row = []
                for u in us:
                    cup = 0.16 * w * (u * u * 4 - 1) * (0.4 + 0.6 * t)
                    edge = 0.06 * w * math.sin(t * 13 + (u + 0.5) * 4.2 + ph) * (abs(u) * 2) ** 2
                    row.append(c + wv * (u * w) + nv * (cup + edge))
                grid.append(row)
                nvs.append(nv)
            sn = []
            for j in range(m + 1):
                j0 = max(0, j - 1)
                j1 = min(m, j + 1)
                nrow = []
                for k in range(q):
                    k0 = max(0, k - 1)
                    k1 = min(q - 1, k + 1)
                    du = grid[j][k1] - grid[j][k0]
                    dv = grid[j1][k] - grid[j0][k]
                    n = du.cross(dv)
                    if n.length > 1e-9:
                        n.normalize()
                        if n.dot(nvs[j]) < 0:
                            n = -n
                    else:
                        n = nvs[j].copy()
                    nrow.append(n)
                sn.append(nrow)
            V, F = [], []
            top_pts = []
            for j in range(m + 1):
                t = j / m
                th_base = max(0.015, r_exit * 0.13) * (1.0 - 0.32 * t)
                trow = []
                for k, u in enumerate(us):
                    edge_taper = 0.45 + 0.55 * (1.0 - (2.0 * u) ** 2)
                    rib_bump = 0.0
                    for q_, ur in enumerate(rib_us):
                        d_u = (u - ur) / 0.07
                        rib_bump += r_exit * (0.055 if q_ == 1 else 0.032) * (1.0 - 0.55 * t) * math.exp(-d_u * d_u)
                    pt_top = grid[j][k] + sn[j][k] * (th_base * edge_taper + rib_bump)
                    V.append(tuple(pt_top))
                    trow.append(pt_top)
                top_pts.append(trow)
            for j in range(m + 1):
                t = j / m
                th_base = max(0.015, r_exit * 0.13) * (1.0 - 0.32 * t)
                for k, u in enumerate(us):
                    edge_taper = 0.45 + 0.55 * (1.0 - (2.0 * u) ** 2)
                    rib_bump = 0.0
                    for q_, ur in enumerate(rib_us):
                        d_u = (u - ur) / 0.07
                        rib_bump += r_exit * (0.025 if q_ == 1 else 0.015) * (1.0 - 0.55 * t) * math.exp(-d_u * d_u)
                    V.append(tuple(grid[j][k] - sn[j][k] * (th_base * edge_taper + rib_bump)))
            nb = (m + 1) * q
            for j in range(m):
                for k in range(q - 1):
                    a, b, c_, d_ = j * q + k, j * q + k + 1, (j + 1) * q + k + 1, (j + 1) * q + k
                    F.append((a, b, c_, d_))
                    F.append((nb + d_, nb + c_, nb + b, nb + a))
                for k in (0, q - 1):
                    a, d_ = j * q + k, (j + 1) * q + k
                    F.append((a, d_, nb + d_, nb + a) if k == 0 else (d_, a, nb + a, nb + d_))
            for j in (0, m):
                for k in range(q - 1):
                    a, b = j * q + k, j * q + k + 1
                    F.append((b, a, nb + a, nb + b) if j == 0 else (a, b, nb + b, nb + a))
            p.add('membrane%d' % i, 'body', 'membrane', (V, F))
            # Glowing root veins riding cleanly on the outer top surface of the sculpted rib ridges (zero crossings).
            jv = max(2, int(round(m * VEIL_RIB)))
            clear_v = max(0.0035, r_exit * 0.028)
            for q_, kk in enumerate((2, 6, 10)):
                rad = [r_exit * (0.044 if q_ == 1 else 0.028) * (1.0 - 0.55 * j / m) for j in range(jv + 1)]
                up_v = [sn[j][kk] for j in range(jv + 1)]
                pts = [top_pts[j][kk] + sn[j][kk] * (rad[j] + clear_v) for j in range(jv + 1)]
                p.add('membranev%d_%d' % (i, q_), 'body', VEIL_RIB_ZONE, tube(pts, rad, n=4, flat=0.65, up=up_v))
            continue
        if trail == 'veil':
            # a veil (C12, issue 1153): a thin, wide, flowing sheet from the rim that fans out, cups across its width and curls
            # and waves along its length, fraying narrower at its end; never a straight stiff blade
            m, q = 24, 7; V, F = [], []
            wv0 = rv.cross(Vector((1, 0, 0))).normalized()
            ph = rnd.uniform(0, 6.3)
            tops = []
            for j in range(m + 1):
                t = j / m
                tw = 0.8 * t * t + 0.25 * math.sin(t * 3.0 + ph) * t   # the sheet twists as it flows
                wv = (wv0 * math.cos(tw) + rv * math.sin(tw)).normalized(); nv = wv.cross(Vector((-1, 0, 0))).normalized()
                c = rv * r_exit * 0.95 + Vector((-tl * t, 0, 0)) + rv * tl * t * math.tan(sp) \
                    + wv0 * 0.16 * tl * math.sin(t * 4.2 + ph) * t + rv * 0.12 * tl * math.sin(t * 5.5 + 2 * ph) * t
                w = veil * r_exit * 2.2 * (0.12 + 0.88 * math.sin(math.pi * min(1.0, 0.05 + 0.75 * t)) ** 1.5) * (1 + 0.18 * math.sin(t * 9 + i))
                row = []
                for k in range(q):
                    u = k / (q - 1) - 0.5
                    cup = 0.22 * w * (u * u * 4 - 1) * (0.4 + 0.6 * t)   # cupped across its width
                    edge = 0.12 * w * math.sin(t * 17 + k * 2.1 + ph) * (abs(u) * 2) ** 2   # rippled edges
                    row.append(c + wv * (u * w) + nv * (cup + edge))
                tops.append((row, nv))
            th = 0.008
            for row, nv in tops:
                for pt in row:
                    V.append(tuple(pt + nv * th))
            for row, nv in tops:
                for pt in row:
                    V.append(tuple(pt - nv * th))
            nb = (m + 1) * q
            jr = max(1, int(round(m * VEIL_ROOT)))   # R341 round 3 (Neon): the root rows glow, the torn tips stay dark
            FR = []
            for j in range(m):
                Fj = FR if j < jr else F
                for k in range(q - 1):
                    a, b, c_, d_ = j * q + k, j * q + k + 1, (j + 1) * q + k + 1, (j + 1) * q + k
                    Fj.append((a, b, c_, d_)); Fj.append((nb + d_, nb + c_, nb + b, nb + a))
                for k in (0, q - 1):
                    a, d_ = j * q + k, (j + 1) * q + k
                    Fj.append((a, d_, nb + d_, nb + a) if k == 0 else (d_, a, nb + a, nb + d_))
            for j in (0, m):
                for k in range(q - 1):
                    a, b = j * q + k, j * q + k + 1
                    (FR if j == 0 else F).append((b, a, nb + a, nb + b) if j == 0 else (a, b, nb + b, nb + a))
            p.add('membrane%d' % i, 'body', 'membrane', _used(V, F))
            # issue 1291 (Ryan, Nov 20: "a yellow random strip near the tail"): the root rows of the veil sheet were one flat
            # glowing lime band (a glTF glow is a single factor, it cannot fade along the veil), so they stay dark membrane
            # now; the light at the root comes from the thin glowing ribs below and the bile deep in the vent
            p.add('membraner%d' % i, 'body', 'membrane', _used(V, FR))
            # veins of light along the veil: lit from the root, fading into the dark membrane toward the torn end
            for q_, kk in enumerate((1, 3, 5)):
                pts = [Vector(V[j * q + kk]) for j in range(m + 1)]
                rad = [r_exit * (0.06 if q_ == 1 else 0.035) * (1 - 0.6 * j / m) for j in range(m + 1)]
                jv = max(2, int(round(m * VEIL_RIB)))
                p.add('membranev%d_%d' % (i, q_), 'body', VEIL_RIB_ZONE, tube(pts[:jv + 1], rad[:jv + 1], n=4))
                p.add('membranew%d_%d' % (i, q_), 'body', 'membrane', tube(pts[jv:], rad[jv:], n=4))
            continue
        if trail == 'membrane':
            # a veil: a thin, wavy, tapering strip from the rim, splaying out at 22 to 28 degrees from the axis
            m = 20; V, F = [], []
            wv = rv.cross(Vector((1, 0, 0))).normalized()
            for j in range(m + 1):
                t = j / m
                c = rv * r_exit * 0.95 + Vector((-tl * t, 0, 0)) + rv * tl * t * math.tan(sp) + wv * 0.1 * tl * math.sin(t * 5 + i) * t + rv * 0.06 * tl * math.sin(t * 7 + 2 * i) * t
                w = veil * r_exit * 2.2 * (0.55 + 0.45 * math.sin(math.pi * (0.15 + 0.85 * t))) * (1 - 0.6 * t) * (1 + 0.15 * math.sin(t * 9 + i))
                th = 0.012 + 0.02 * (1 - t)
                for q in (c - wv * w / 2, c + wv * w / 2, c + wv * w / 2 + rv * th, c - wv * w / 2 + rv * th):
                    V.append(tuple(q))
            for j in range(m):
                for k in range(4):
                    a, b = j * 4 + k, j * 4 + (k + 1) % 4
                    F.append((a, b, b + 4, a + 4))
            F.append((3, 2, 1, 0)); o = m * 4; F.append((o, o + 1, o + 2, o + 3))
            p.add('membrane%d' % i, 'body', 'membrane', (V, F))
            # a vein of light along the veil's middle
            for q_, f_ in enumerate((0.2, 0.5, 0.8)):
                pts = [Vector(V[j * 4]).lerp(Vector(V[j * 4 + 1]), f_) + rv * 0.02 for j in range(m + 1)]
                rad = [r_exit * (0.05 if q_ == 1 else 0.03) * (1 - 0.6 * j / m) for j in range(m + 1)]
                jv = max(2, int(round(m * VEIL_RIB)))   # R341 round 3: the ribs glow from the root, dark toward the tip
                p.add('membranev%d_%d' % (i, q_), 'body', VEIL_RIB_ZONE, tube(pts[:jv + 1], rad[:jv + 1], n=4))
                p.add('membranew%d_%d' % (i, q_), 'body', 'membrane', tube(pts[jv:], rad[jv:], n=4))
        else:
            for f in range(3):
                b0 = rv * r_exit * 0.95 + rv.cross(Vector((1, 0, 0))).normalized() * (f - 1) * r_exit * 0.28
                pts = []
                for j in range(13):
                    t = j / 12
                    pts.append(b0 + Vector((-tl * t * (0.85 + 0.1 * f), 0, 0)) + rv * tl * t * math.tan(sp + 0.05 * f) + Vector((0, 0, 0.05 * tl * math.sin(t * 6 + f + i) * t)))
                p.add('filament%d_%d' % (i, f), 'body', 'membrane', tube(pts, [r_exit * 0.07 * (1 - 0.8 * j / 12) + 0.004 for j in range(13)], n=5, cap0=False))
                for j in (3, 7):
                    p.add('filamentn%d_%d_%d' % (i, f, j), 'body', 'bile', blob(r_exit * 0.12, r_exit * 0.12, r_exit * 0.12, centre=tuple(pts[j]), nu=8, nv=5, seed=j))
    p.fit = dict(exit=P((0, 0, 0)), axis=D((-1, 0, 0)), radius=r_exit * 1.05, front=P((body_len, 0, 0)), body_r=br,
                 shape='vent', width=2.0 * r_exit, height=2.0 * r_exit, aspect=1.0,
                 recess=r_exit * 0.55, inner_r=r_exit * 0.48)
    return p


THRUSTER_LONG = 'x'   # the siphon's muscle collar is longest along local x (the sheet kit lays it along the ship, issue 2460)


def thruster(r=0.3, nozzles=3):
    """a siphon (local +Z out): a muscle collar, a puckered lip and a dark bore; it squirts to turn the body"""
    p = Part('thruster')
    p.add('collar', 'mount', 'flesh', blob(r * 1.2, r * 1.0, r * 0.45, centre=(0, 0, 0.0), nu=18, nv=8, seed=int(r * 100), amp=0.08))
    p.add('lip', 'body', 'tissue', revolve([(r * 0.38, r * 0.55), (r * 0.55, r * 0.5), (r * 0.6, r * 0.32), (r * 0.5, r * 0.22), (r * 0.36, r * 0.3)], 14, closed=True, axis='Z'))
    for k in range(8):
        a = 2 * math.pi * k / 8
        p.add('lipw%d' % k, 'body', 'flesh2', tube([Vector((r * 0.3 * math.cos(a), r * 0.3 * math.sin(a), r * 0.6)), Vector((r * 0.62 * math.cos(a), r * 0.62 * math.sin(a), r * 0.45))],
                                                   [r * 0.05, r * 0.04], n=5))
    p.add('bore', 'mount', 'maw', revolve([(r * 0.56, r * 0.25), (r * 0.2, r * 0.15), (0.0, 0.001)], 14, axis='Z'))
    p.fit = dict(out=D((0, 0, 1)), mouths=[P((0.0, 0.0, r * 0.58))], bore_radius=r * 0.25)
    return p


# ------------------------------------------------------------------------------------------------ sacs, blades, scutes
def sac(r, h=None, seed=0, glow=3, creases=2, veins=5, kind='sac', slit=0.0, rim=1.0, pores=None, hang=1.0, armour=False, window='slit'):
    """a sac grown out of the hull (local +Z out of the hull): root, a socket of wrinkled tissue (mount); sac, the bulge (mount:
    it grows into the hull); crease, creases across it; vein, veins over it; glow, windows where the bile shows through.
    kind 'brood' adds the birth slit (slit: its length as a share of the sac) between two lip rolls (lip): a launch opening for
    the spore swarms. Fit: the slit's aperture along +Z. armour (R341): no creases or veins (the armour caps lie over the sac's
    shoulders, plates.dome_caps) and the bile windows gathered at the open crown. window 'slit' (issue 1291): the bile shows
    only in narrow slits, never a round lit window (a flat lime disc in game), and the veins are dark blood vessels. It is
    the default for every Chorus sac (Ryan, Nov 20, on C10's pods: "what are the random yellow circles on the pods? Looks odd");
    window 'round' (the old lit windows and glowing veins) is kept only for a sheet that asks for it."""
    p = Part(kind)
    h = h or r * 1.1
    if armour:
        creases = veins = 0
    cz = h - r * 1.0
    # hang > 1: a pendulous lobe, swelling away from the body and narrowing to a soft neck where it grows out
    SV, SF = blob(r, r * 0.96, r * 1.0, centre=(0, 0, cz), nu=40, nv=24, seed=seed, amp=0.15 if window == 'slit' else 0.06,
                  squash=(lambda uz: 1.0 if uz >= 0 else max(0.5, 1.0 - (hang - 1.0) * 1.1 * uz * uz)) if hang > 1 else None)
    has_pore = window == 'slit' and glow
    pr = r * (0.2 if armour else 0.17)
    if has_pore:
        # Ryan (Nov 21: "these are clearly not holes"): the crown is cut open and a bore runs down into the sac (below)
        SF = [f for f in SF if not (sum(SV[i][2] for i in f) / len(f) > cz and max(math.hypot(SV[i][0], SV[i][1]) for i in f) < pr * 0.95)]
        ring_v = [v for v in SV if v[2] > cz and pr * 0.8 < math.hypot(v[0], v[1]) < pr * 1.4]
        top_z = sum(v[2] for v in ring_v) / max(1, len(ring_v)) if ring_v else cz + r
    p.add('sac', 'mount', 'flesh', (SV, SF))
    # the root: a broad swelling where the sac grows out of the body, so it reads as a bulge of the flank, not a ball stuck on
    p.add('rootf', 'mount', 'flesh', blob(r * (0.85 if hang > 1 else 1.1), r * (0.8 if hang > 1 else 1.05), r * (0.55 if hang > 1 else 0.3), centre=(0, 0, 0.0), nu=28, nv=10, seed=seed + 7, amp=0.08))
    # the socket: wrinkle rolls round the base, where the sac meets the hull (z about 0)
    for k in range(3):
        zz = 0.02 + r * 0.07 * (2 - k)
        R = (max(0.05, r * r - (cz - zz) ** 2) ** 0.5 + r * 0.06 * (k + 1)) * rim
        if hang > 1:
            uz_ = max(-1.0, min(0.0, (zz - cz) / r)); R *= max(0.5, 1.0 - (hang - 1.0) * 1.1 * uz_ * uz_)
        m = 36
        pts = [Vector((R * math.cos(2 * math.pi * j / m), R * math.sin(2 * math.pi * j / m), zz + 0.03 * math.sin(j * 1.7 + k))) for j in range(m + 1)]
        p.add('root%d' % k, 'mount', 'flesh2' if k % 2 else 'flesh', tube(pts, [r * (0.09 - 0.015 * k)] * (m + 1), n=6, cap0=False, cap1=False))
    import random
    rnd = random.Random(seed + 3)
    thb = math.asin(max(-1.0, min(1.0, -cz / r))) + 0.14   # the lowest latitude on the sac that is clear of the hull
    if hang > 1:
        thb += 0.55   # a hanging sac leans into the body near its neck: keep the surface detail to its free lobe
    # creases: shallow grooves read as a pair of welts with a dark line between (the concept's "smile" creases)
    for i in range(creases):
        th0 = max(thb + 0.1, rnd.uniform(-0.5, 0.1) + i * 0.35); a0 = rnd.uniform(-0.6, 0.6) + (math.pi if i % 2 else 0)
        pts = []; nrm = []
        for j in range(9):
            a = a0 + (j - 4) * 0.16
            th = th0 + 0.12 * math.sin(j * 0.7)
            u = Vector((math.cos(th) * math.cos(a), math.cos(th) * math.sin(a), math.sin(th)))
            pts.append(Vector((r * u.x, r * 0.96 * u.y, cz + r * u.z)) + u * 0.01); nrm.append(u)
        cw, ch = (r * 0.07, r * 0.014) if window == 'slit' else (r * 0.06, r * 0.035)   # issue 1291: a crease in the skin, not a pipe on it
        p.add('crease%d' % i, 'body', 'flesh2', welt(pts, nrm, cw, ch, n=4))
        p.add('creasel%d' % i, 'body', 'maw', welt([q - nn * r * 0.005 for q, nn in zip(pts, nrm)], nrm, r * 0.02, r * 0.02, n=3))
    for i in range(veins):
        a0 = 2 * math.pi * i / veins + rnd.uniform(-0.3, 0.3)
        pts = []; nrm = []
        for j in range(8):
            th = max(thb, -0.35) + (1.1 - max(0.0, thb + 0.35)) * j / 7
            a = a0 + 0.25 * math.sin(j * 0.9 + i)
            u = Vector((math.cos(th) * math.cos(a), math.cos(th) * math.sin(a), math.sin(th)))
            pts.append(Vector((r * u.x, r * 0.96 * u.y, cz + r * u.z))); nrm.append(u)
        if window == 'slit':   # issue 1291: a dark blood vessel lying in the skin, low and thin (raised welts read as worms)
            p.add('vein%d' % i, 'body', 'vein', welt(pts, nrm, r * 0.022, r * 0.01, n=4))
        else:
            p.add('vein%d' % i, 'body', 'flesh2' if i % 2 else 'bilewet', welt(pts, nrm, r * 0.045, r * 0.03, n=4))
    if window == 'slit' and glow:
        # Ryan (Nov 20, on C13 run I): "There's no actual holes like the concept" and "the same weird yellow circle or patch on
        # the sacs": a slit-window sac shows no lit bile at all. Its crown carries one dark pore, a real hole like the concept's
        # bulbs: a dark pit sunk in the skin with a rolled lip of flesh round it
        top = Vector((0, 0, top_z))
        BV, BF = revolve([(top.z + r * 0.02, pr * 1.02), (top.z - r * 0.12, pr * 0.85), (top.z - r * 0.32, pr * 0.6), (top.z - r * 0.48, pr * 0.25),
                          (top.z - r * 0.52, 0.001)], 20, axis='Z')
        p.add('pore_pit', 'body', 'pit', (BV, [tuple(reversed(f)) for f in BF] + list(BF)))
        ring = [Vector((pr * 1.05 * math.cos(2 * math.pi * k / 28), pr * 1.05 * math.sin(2 * math.pi * k / 28), top.z + r * 0.01)) for k in range(29)]
        p.add('pore_lip', 'body', 'flesh2', tube(ring, [r * 0.05] * 29, n=6, cap0=False, cap1=False))
        glow = 0
    for i in range(glow):
        a = 2 * math.pi * (i + 0.3) / max(1, glow); th = max(thb + 0.05, rnd.uniform(-0.2, 0.6))
        if armour:
            th = rnd.uniform(1.28, 1.42)   # inside the caps' open crown
        u = Vector((math.cos(th) * math.cos(a), math.cos(th) * math.sin(a), math.sin(th)))
        c = Vector((r * u.x, r * 0.96 * u.y, cz + r * u.z))
        gs = (r * 0.2, r * 0.018, r * 0.02) if window == 'slit' else (r * 0.24, r * 0.035, r * 0.03) if armour else (r * 0.13, r * 0.09, r * 0.035)   # a narrow bile slit (round 3)
        p.add('glow%d' % i, 'body', 'bile', moved(blob(*gs, nu=10, nv=5, seed=i), frame(c, u.orthogonal(), u)))
    # pores over the sac's skin (it breathes the swarm's air), at the hull's grain, seated on the lumpy skin itself
    seat_sac = seat_on(SV, SF)
    npo = pores if pores is not None else int(18 * r * r * (1 if armour else 4))
    V, F = [], []
    for i in range(npo):
        a = rnd.uniform(0, 2 * math.pi); th = rnd.uniform(1.25, 1.45) if armour else rnd.uniform(thb + 0.05, 1.35)
        u = Vector((math.cos(th) * math.cos(a), math.cos(th) * math.sin(a), math.sin(th)))
        c = seat_sac(Vector((r * u.x, r * 0.96 * u.y, cz + r * u.z)), u, r * 0.3)
        vv, ff = pore(c, u, r * rnd.uniform(0.018, 0.032), n=10)
        o = len(V); V += vv; F += [tuple(q + o for q in f) for f in ff]
    p.add('pore', 'body', 'pore', (V, F))
    if kind == 'brood':
        # the birth slit along the sac's crown, between two lip rolls
        sl = r * slit
        for sg in (1, -1):
            pts = []; nrm = []
            for j in range(9):
                t = (j - 4) / 4
                u = Vector((t * sl / r, sg * 0.1 * (1 - t * t) + sg * 0.05, 1.0)).normalized()
                pts.append(Vector((r * u.x, r * 0.96 * u.y, cz + r * u.z))); nrm.append(u)
            p.add('lip%d' % (sg > 0), 'body', 'tissue', welt(pts, nrm, r * 0.13, r * 0.08, n=5))
        pts = [Vector(((j - 4) / 4 * sl, 0, cz + r * 1.0 + 0.02)) for j in range(9)]
        p.add('slit', 'body', 'maw', welt(pts, [Vector((0, 0, 1))] * 9, r * 0.09, r * 0.03, n=4))
        p.add('slitg', 'body', 'bile', welt([q + Vector((0, 0, 0.01)) for q in pts[2:7]], [Vector((0, 0, 1))] * 5, r * 0.03, r * 0.03, n=3))
        p.fit = dict(exit=P((0, 0, cz + r * 1.05)), axis=D((0, 0, 1)), radius=r)
    else:
        p.fit = dict(top=P((0, 0, cz + r)), radius=r)
    return p


def armoured_pod(r, length=None, height=None, width=None, seed=0, kind='brood', dorsal_sign=0,
                 slit=0.55, glow=2, window='slit', mat_core='flesh', sleek=False):
    """Streamlined, elongated, swept-aft, hull-hugging armored chitin brood/ventral pod (issue 3551 r2).

    Replaces dangling spherical ornament sacs with a predatory hull-hugging organic launch cradle
    or ventral reserve pod partially sheathed across its upper/forward face by overlapping sculpted
    3D chitin armor shoulder-hoods and a ribbed chitin socket-collar.

    Local frame: +X bow (forward), -X stern (aft), +Z outward along hull flank normal,
    dorsal_sign * +Y toward dorsal back (-1 on port flank, +1 on starboard flank, 0 symmetric belly).
    """
    import random
    rnd = random.Random(seed + 19)
    p = Part(kind)
    L = length or r * (2.35 if sleek else 2.65)
    H = height or r * (0.76 if sleek else 0.86)
    W = width or r * (0.76 if sleek else 0.86)
    x_fore = 0.42 * L
    x_aft = -0.58 * L
    nf = _noise(seed + 7)

    def pod_profile(s):
        """Streamlined swept-aft longitudinal envelope (s=0 armored prow, s=1 sleek swept-aft fairing)."""
        s_c = max(0.0, min(1.0, s))
        # Predatory armored prow nose rising into mid-pod carapace, tapering cleanly into a long swept-aft tail rib.
        rise = math.sin(math.pi * (s_c ** 0.80)) ** 0.78
        taper = 1.0 - 0.48 * (s_c ** 1.38)
        w_s = W * rise * taper
        h_s = H * rise * (1.0 - 0.36 * (s_c ** 1.30))
        return w_s, h_s

    def pod_pt(s, a, lift=0.0):
        """Point on the streamlined armored pod surface for s in [0,1], cross-section angle a."""
        w_s, h_s = pod_profile(s)
        ca, sa = math.cos(a), math.sin(a)
        # Subtle faceted armor contour on exposed outer shell (sa > 0), deeply buried root (sa <= 0).
        facet = 1.0 + (0.055 * math.cos(4.0 * a) - 0.03 * math.sin(2.0 * a) if sa > 0 else 0.0)
        x0 = x_fore + (x_aft - x_fore) * s
        # Swept-aft rake along outward height so pod leans predatorily back instead of drooping.
        z_out = max(0.0, sa) * h_s * facet
        z_in = min(0.0, sa) * (0.34 * H * max(0.25, math.sin(math.pi * s) ** 0.45))
        z = z_out + z_in
        y = ca * w_s * facet
        # Slight upward/dorsal tuck near the hull root so flank pods hug the curved hull cleanly.
        if dorsal_sign:
            y += dorsal_sign * 0.08 * W * (1.0 - max(0.0, sa)) * math.sin(math.pi * s)
        x = x0 - 0.24 * z_out
        if lift != 0.0:
            n_est = Vector((-0.14 * max(0.0, sa), ca / max(1e-5, W), max(-0.4, sa) / max(1e-5, H))).normalized()
            v = Vector((x, y, z)) + n_est * lift
            return v
        n_amp = 0.022 * (1.0 - abs(2.0 * s - 1.0)) * max(0.0, sa)
        nval = nf(Vector((s * 2.0 - 1.0, ca, sa)).normalized())
        return Vector((x, y + ca * r * n_amp * nval, z + max(0.0, sa) * r * n_amp * nval))

    # 1. Core hull-hugging swept-aft pod mesh (role='mount', mat=mat_core -> upgraded by grow_sac_chitin).
    is_reserve = kind != 'brood'
    if is_reserve:
        # Place the reserve-pod vent at the proudest mid-pod crest region cleanly clear of both
        # the hull belly and the cowls: on the exposed outer-lower flank for flank/keel-rim pods
        # (dorsal_sign != 0), or centered between twin lateral cheek-shields on symmetric belly
        # pods (dorsal_sign == 0).
        if dorsal_sign < 0:
            s_pore, a_pore = 0.45, 0.35 * math.pi
        elif dorsal_sign > 0:
            s_pore, a_pore = 0.45, 0.65 * math.pi
        else:
            s_pore, a_pore = 0.46, 0.50 * math.pi
        c_pore = pod_pt(s_pore, a_pore)
        t_s = pod_pt(min(0.98, s_pore + 0.02), a_pore) - pod_pt(max(0.02, s_pore - 0.02), a_pore)
        t_a = pod_pt(s_pore, a_pore + 0.04) - pod_pt(s_pore, a_pore - 0.04)
        n_pore = t_a.cross(t_s)
        if n_pore.dot(Vector((0.0, math.cos(a_pore), max(0.2, math.sin(a_pore))))) < 0.0:
            n_pore = -n_pore
        n_pore.normalize()
        u_pore = Vector((1.0, 0.0, 0.0)) - n_pore * n_pore.x
        if u_pore.length < 1e-4:
            u_pore = n_pore.orthogonal()
        u_pore.normalize()
        w_pore = n_pore.cross(u_pore).normalized()
        r_bore = r * (0.088 if sleek else 0.105)
        # Fit the shell aperture tightly under the collar crest (r_bore * 1.54 sits well clear of
        # the inner throat r_bore * 1.02 and deeply inside the collar outer skirt r_bore * 2.18,
        # even after grow_sac_chitin shifts pod vertices).
        r_cut = r_bore * 1.54

    nu, nv = (32, 36) if is_reserve else (24, 28)
    s_vals = [i / nu for i in range(1, nu)]
    a_vals = [2.0 * math.pi * j / nv for j in range(nv)]
    if is_reserve:
        # Locally refine (s, a) spacing around the vent so clipped boundary chords hug the circle cleanly.
        s_extra = [0.5 * (s_vals[i] + s_vals[i + 1]) for i in range(len(s_vals) - 1)
                   if abs(0.5 * (s_vals[i] + s_vals[i + 1]) - s_pore) < 0.14]
        s_vals = sorted(s_vals + s_extra)
        a_extra = []
        for j in range(nv):
            a0 = a_vals[j]
            a1 = a_vals[(j + 1) % nv] + (2.0 * math.pi if j + 1 == nv else 0.0)
            am = (0.5 * (a0 + a1)) % (2.0 * math.pi)
            da = abs((am - a_pore + math.pi) % (2.0 * math.pi) - math.pi)
            if da < 0.38:
                a_extra.append(am)
        a_vals = sorted(a_vals + a_extra)
    n_s, n_a = len(s_vals), len(a_vals)
    SV = [tuple(Vector((x_fore + 0.02 * L, 0.0, -0.06 * H)))]
    for s in s_vals:
        for a in a_vals:
            SV.append(tuple(pod_pt(s, a)))
    SV.append(tuple(Vector((x_aft - 0.04 * L, 0.0, -0.10 * H))))
    SF = [(0, 1 + (j + 1) % n_a, 1 + j) for j in range(n_a)]
    for i in range(n_s - 1):
        for j in range(n_a):
            a_ = 1 + i * n_a + j
            b_ = 1 + i * n_a + (j + 1) % n_a
            SF.append((a_, b_, b_ + n_a, a_ + n_a))
    tip_i = len(SV) - 1
    o_last = 1 + (n_s - 1) * n_a
    SF += [(o_last + j, o_last + (j + 1) % n_a, tip_i) for j in range(n_a)]

    if is_reserve:
        # Cut a clean circular aperture at rho == r_cut on the vent hemisphere by clipping local
        # triangles along exact edge-circle intersections (shared cut vertices, zero T-junctions,
        # zero exterior gap beside the collar).
        pts_s = [Vector(v) for v in SV]
        z_min = -0.25 * r
        r_near = max(r_cut * 3.5, 0.45 * r)

        def _proj_pore(vi):
            d = pts_s[vi] - c_pore
            return d.dot(u_pore), d.dot(w_pore), d.dot(n_pore)

        def _is_in_cut(vi):
            px, py, pz = _proj_pore(vi)
            return pz > z_min and (px * px + py * py) < (r_cut - 1e-6) ** 2

        kept_faces = []
        local_tris = []
        for f in SF:
            ps = [_proj_pore(vi) for vi in f]
            near = (max(pz for _, _, pz in ps) > z_min
                    and min(px * px + py * py for px, py, _ in ps) < r_near * r_near)
            if not near:
                kept_faces.append(f)
            elif len(f) == 3:
                local_tris.append(f)
            else:
                for k in range(1, len(f) - 1):
                    local_tris.append((f[0], f[k], f[k + 1]))

        chord_mid = {}

        def _chord_split(vi_u, vi_v):
            key = (vi_u, vi_v) if vi_u < vi_v else (vi_v, vi_u)
            if key in chord_mid:
                return chord_mid[key]
            if _is_in_cut(vi_u) or _is_in_cut(vi_v):
                chord_mid[key] = None
                return None
            x0, y0, z0 = _proj_pore(vi_u)
            x1, y1, z1 = _proj_pore(vi_v)
            if max(z0, z1) <= z_min:
                chord_mid[key] = None
                return None
            dx, dy = x1 - x0, y1 - y0
            seg2 = dx * dx + dy * dy
            if seg2 <= 1e-12:
                chord_mid[key] = None
                return None
            t = -(x0 * dx + y0 * dy) / seg2
            if t <= 0.02 or t >= 0.98:
                chord_mid[key] = None
                return None
            mx, my = x0 + t * dx, y0 + t * dy
            if mx * mx + my * my >= (r_cut - 1e-6) ** 2:
                chord_mid[key] = None
                return None
            idx = len(pts_s)
            pts_s.append(pts_s[vi_u].lerp(pts_s[vi_v], t))
            chord_mid[key] = idx
            return idx

        split_tris = []
        for a, b, c in local_tris:
            mab = _chord_split(a, b)
            mbc = _chord_split(b, c)
            mca = _chord_split(c, a)
            if mab is None and mbc is None and mca is None:
                split_tris.append((a, b, c))
            elif mab is not None and mbc is None and mca is None:
                split_tris.extend([(a, mab, c), (mab, b, c)])
            elif mab is None and mbc is not None and mca is None:
                split_tris.extend([(a, b, mbc), (a, mbc, c)])
            elif mab is None and mbc is None and mca is not None:
                split_tris.extend([(a, b, mca), (mca, b, c)])
            elif mab is not None and mbc is not None and mca is None:
                split_tris.extend([(a, mab, c), (mab, b, mbc), (mab, mbc, c)])
            elif mab is not None and mbc is None and mca is not None:
                split_tris.extend([(a, mab, mca), (mab, b, c), (mab, c, mca)])
            elif mab is None and mbc is not None and mca is not None:
                split_tris.extend([(a, b, mbc), (a, mbc, mca), (mca, mbc, c)])
            else:
                split_tris.extend([(a, mab, mca), (mab, b, mbc), (mca, mbc, c), (mab, mbc, mca)])

        edge_cut = {}

        def _clip_edge(vi_in, vi_out):
            key = (vi_in, vi_out)
            if key in edge_cut:
                return edge_cut[key]
            x0, y0, _ = _proj_pore(vi_in)
            x1, y1, _ = _proj_pore(vi_out)
            dx, dy = x1 - x0, y1 - y0
            A = dx * dx + dy * dy
            B = 2.0 * (x0 * dx + y0 * dy)
            C = x0 * x0 + y0 * y0 - r_cut * r_cut
            if A <= 1e-14:
                edge_cut[key] = vi_out
                return vi_out
            disc = max(0.0, B * B - 4.0 * A * C)
            t = max(0.0, min(1.0, (-B + math.sqrt(disc)) / (2.0 * A)))
            if t >= 1.0 - 1e-4:
                edge_cut[key] = vi_out
                return vi_out
            idx = len(pts_s)
            pts_s.append(pts_s[vi_in].lerp(pts_s[vi_out], t))
            edge_cut[key] = idx
            return idx

        for a, b, c in split_tris:
            ins = [_is_in_cut(a), _is_in_cut(b), _is_in_cut(c)]
            n_in = sum(ins)
            if n_in == 0:
                kept_faces.append((a, b, c))
            elif n_in == 3:
                continue
            elif n_in == 2:
                if not ins[0]:
                    v0, v1, v2 = b, c, a
                elif not ins[1]:
                    v0, v1, v2 = c, a, b
                else:
                    v0, v1, v2 = a, b, c
                p0 = _clip_edge(v0, v2)
                p1 = _clip_edge(v1, v2)
                if p0 != p1 and p0 != v2 and p1 != v2:
                    kept_faces.append((p0, p1, v2))
            else:
                if ins[0]:
                    v0, v1, v2 = a, b, c
                elif ins[1]:
                    v0, v1, v2 = b, c, a
                else:
                    v0, v1, v2 = c, a, b
                p1 = _clip_edge(v0, v1)
                p2 = _clip_edge(v0, v2)
                if p1 != v1 and p1 != v2 and v1 != v2:
                    kept_faces.append((p1, v1, v2))
                if p2 != p1 and p2 != v2 and p1 != v2:
                    kept_faces.append((p2, p1, v2))

        remap = {}
        new_sv, new_sf = [], []
        for f in kept_faces:
            nf_ = []
            for vi in f:
                nv_i = remap.get(vi)
                if nv_i is None:
                    nv_i = len(new_sv)
                    remap[vi] = nv_i
                    new_sv.append(tuple(pts_s[vi]))
                nf_.append(nv_i)
            new_sf.append(tuple(nf_))
        SV, SF = new_sv, new_sf

    p.add('sac', 'mount', mat_core, (SV, SF))

    # 2. Ribbed sculpted chitin socket-collar gripping the hull-pod junction.
    m_ring = 36
    collar_pts = []
    for j in range(m_ring + 1):
        ang = 2.0 * math.pi * j / m_ring
        s_r = 0.5 - 0.47 * math.cos(ang)
        w_s, _ = pod_profile(s_r)
        sgn = 1.0 if math.sin(ang) >= 0.0 else -1.0
        xc = x_fore + (x_aft - x_fore) * s_r
        yc = sgn * (w_s * 1.02 + 0.06 * r) * abs(math.sin(ang)) ** 0.72
        zc = 0.04 * H + 0.03 * H * math.cos(4.0 * ang)
        collar_pts.append(Vector((xc, yc, zc)))
    # Ensure a mount_flesh root always exists when mat_core != 'flesh' (e.g. C14 K.mass lookup).
    p.add('root0', 'mount', 'flesh' if mat_core != 'flesh' else 'carapace',
          tube(collar_pts, [r * (0.11 if sleek else 0.13)] * (m_ring + 1), n=8, cap0=False, cap1=False))
    # Radiating chitin socket rib-buttresses seated cleanly along the hull-root collar flange (zero poking tips).
    n_ribs = 6 if sleek else 8
    for k in range(n_ribs):
        ang = 2.0 * math.pi * (k + 0.5) / n_ribs
        s_r = 0.5 - 0.42 * math.cos(ang)
        if dorsal_sign and ((dorsal_sign < 0 and math.sin(ang) > 0.35) or (dorsal_sign > 0 and math.sin(ang) < -0.35)):
            rib_rad = r * 0.055
        else:
            rib_rad = r * (0.075 if sleek else 0.090)
        a_base = 0.04 * math.pi if math.sin(ang) >= 0 else 0.96 * math.pi
        a_mid = 0.14 * math.pi if math.sin(ang) >= 0 else 0.86 * math.pi
        a_end = 0.24 * math.pi if math.sin(ang) >= 0 else 0.76 * math.pi
        p_foot = pod_pt(s_r, a_base, lift=0.01 * r)
        p_foot.z = -0.05 * H
        p_mid = pod_pt(s_r, a_mid, lift=0.025 * r)
        p_top = pod_pt(max(0.08, min(0.92, s_r - 0.03)), a_end, lift=-0.01 * r)
        p.add('root_rib%d' % k, 'mount', 'carapace', tube([p_foot, p_mid, p_top], [rib_rad * 1.10, rib_rad * 0.90, rib_rad * 0.45], n=6, flat=0.70))

    # 3. Overlapping sculpted 3D chitin armor shoulder-hoods (closed thick shingled cowl shields)
    # wrapping solidly over the upper/dorsal, outer and forward face of the pod.
    if dorsal_sign < 0:
        # Port flank: dorsal is -Y (a=pi), outer crest is +Z (a=pi/2), launch slit sits proud at a~0.32*pi.
        a_start, a_end = (0.48 if is_reserve else 0.39) * math.pi, 1.15 * math.pi
    elif dorsal_sign > 0:
        # Starboard flank: dorsal is +Y (a=0), outer crest is +Z (a=pi/2), launch slit sits proud at a~0.68*pi.
        a_start, a_end = -0.15 * math.pi, (0.52 if is_reserve else 0.61) * math.pi
    else:
        # Symmetric belly keel pod: armored chitin carapace wrapping forward and lateral arches.
        a_start, a_end = -0.06 * math.pi, 1.06 * math.pi

    if is_reserve and dorsal_sign == 0:
        # Four shingled armor courses: full prow hood, twin symmetrical lateral cheek-shields
        # framing the open mid-ventral vent aperture at (s=0.46, a=0.50*pi), and a full aft hood.
        cowl_specs = (
            ('cowl0', 0.02, 0.28, 0.092, -0.06 * math.pi, 1.06 * math.pi),
            ('cowl1p', 0.22, 0.52, 0.108, -0.06 * math.pi, 0.33 * math.pi),
            ('cowl1s', 0.22, 0.52, 0.108, 0.67 * math.pi, 1.06 * math.pi),
            ('cowl2p', 0.42, 0.72, 0.102, -0.06 * math.pi, 0.33 * math.pi),
            ('cowl2s', 0.42, 0.72, 0.102, 0.67 * math.pi, 1.06 * math.pi),
            ('cowl3', 0.66, 0.97, 0.082, -0.06 * math.pi, 1.06 * math.pi),
        )
    else:
        cowl_specs = (
            ('cowl0', 0.02, 0.34, 0.092, a_start, a_end),
            ('cowl1', 0.24, 0.56, 0.108, a_start, a_end),
            ('cowl2', 0.46, 0.78, 0.102, a_start, a_end),
            ('cowl3', 0.68, 0.97, 0.082, a_start, a_end),
        )
    for cname, s0, s1, thick_k, ca0, ca1 in cowl_specs:
        cu, cv = 8, 12
        row = cv + 1
        CV, CF = [], []
        t_cowl = r * thick_k * (0.85 if sleek else 1.0)
        for under in (False, True):
            for i in range(cu + 1):
                al = i / cu
                s_cur = s0 + (s1 - s0) * al
                # Crisp shingled ramp: tucked forward root (al=0) rises to thick overhanging beveled rear lip (al=1).
                lip_rise = 0.22 + 1.08 * (al ** 1.30)
                for j in range(row):
                    v_frac = j / cv
                    edge = 2.0 * v_frac - 1.0
                    a_cur = ca0 + (ca1 - ca0) * v_frac
                    # Sharp armored keel ridge + twin flanking bevel ribs along each cowl shield.
                    keel = (1.0 - abs(edge)) ** 1.45 + 0.35 * math.exp(-((abs(edge) - 0.52) / 0.16) ** 2)
                    edge_taper = 1.0 - 0.50 * (edge ** 4)
                    # Swept scalloped trailing rim.
                    s_eff = min(0.98, max(0.02, s_cur + 0.055 * al * (1.0 - edge * edge)))
                    if under:
                        off = -0.025 * r + 0.32 * t_cowl * (al ** 1.6) * edge_taper
                    else:
                        off = (0.32 * t_cowl * (al ** 1.6) + t_cowl * lip_rise * (0.68 + 0.52 * keel)) * edge_taper
                    pt = pod_pt(s_eff, a_cur, lift=off)
                    CV.append(tuple(pt))
        sheet = row * (cu + 1)
        for i in range(cu):
            for j in range(cv):
                v_i = i * row + j
                top_f = (v_i, v_i + 1, v_i + row + 1, v_i + row)
                CF.append(top_f)
                CF.append(tuple(q + sheet for q in reversed(top_f)))
        rim = (list(range(row)) + list(range(2 * row - 1, sheet, row)) +
               list(range(sheet - 2, sheet - row - 1, -1)) + list(range(sheet - 2 * row, 0, -row)))
        for qa, qb in zip(rim, rim[1:] + rim[:1]):
            CF.append((qb, qa, qa + sheet, qb + sheet))
        p.add(cname, 'mount', 'carapace', (CV, CF))

    # 4. Recessed tension creases and subtle veins on the exposed outer muscular face (mount-bound so
    # hull-hugging geometry never triggers false hull clashes on tight flanks).
    seat_pod = seat_on(SV, SF)
    a_exp = (0.28 * math.pi if dorsal_sign < 0 else 0.72 * math.pi if dorsal_sign > 0 else 0.50 * math.pi)
    s_strip_lo, s_strip_hi = (0.62, 0.84) if (is_reserve and dorsal_sign != 0) else ((0.14, 0.30) if is_reserve else (0.26, 0.72))
    for i in range(2):
        pts, nrm = [], []
        for j in range(7):
            s_c = s_strip_lo + (s_strip_hi - s_strip_lo) * j / 6.0
            a_c = a_exp + (0.08 if i == 0 else -0.06) * (1.0 if dorsal_sign >= 0 else -1.0)
            q = pod_pt(s_c, a_c)
            nn = Vector((-0.10, math.cos(a_c) / max(1e-5, W), max(0.15, math.sin(a_c)) / max(1e-5, H))).normalized()
            pts.append(seat_pod(q, nn, r * 0.25))
            nrm.append(nn)
        p.add('crease%d' % i, 'mount', 'flesh2', welt(pts, nrm, r * 0.052, r * 0.014, n=4))
    for i in range(3):
        pts, nrm = [], []
        a_v = a_exp + (i - 1) * 0.11
        for j in range(7):
            s_c = s_strip_lo + (s_strip_hi - s_strip_lo) * j / 6.0
            q = pod_pt(s_c, a_v + 0.03 * math.sin(j * 1.1 + i))
            nn = Vector((-0.10, math.cos(a_v) / max(1e-5, W), max(0.15, math.sin(a_v)) / max(1e-5, H))).normalized()
            pts.append(seat_pod(q, nn, r * 0.25))
            nrm.append(nn)
        p.add('vein%d' % i, 'mount', 'vein', welt(pts, nrm, r * 0.020, r * 0.010, n=4))

    # 5. Functional birth slit (kind='brood', hangar 3) or recessed open vent aperture (kind='sac').
    if kind == 'brood':
        # Predatory recessed launch-bay birth slit tucked cleanly beneath the overhanging armor cowl.
        a_slit = 0.36 * math.pi if dorsal_sign < 0 else (0.64 * math.pi if dorsal_sign > 0 else 0.50 * math.pi)
        n_slit = Vector((-0.12, math.cos(a_slit) * 0.62, math.sin(a_slit) * 0.96)).normalized()
        s_lo, s_hi = 0.24, 0.60
        slit_pts, slit_nrms = [], []
        for j in range(9):
            t = j / 8.0
            s_j = s_lo + (s_hi - s_lo) * t
            q = pod_pt(s_j, a_slit)
            slit_pts.append(seat_pod(q, n_slit, r * 0.30))
            slit_nrms.append(n_slit)
        # Paired muscular launch-bay lips framing the dark recessed birth slit.
        for sg in (1, -1):
            lpts, lnrms = [], []
            for j in range(9):
                t = (j - 4) / 4.0
                s_j = s_lo + (s_hi - s_lo) * (j / 8.0)
                a_lip = a_slit + sg * (0.068 * (1.0 - 0.65 * t * t) + 0.024)
                q = pod_pt(s_j, a_lip)
                nn = Vector((-0.12, math.cos(a_lip) * 0.62, math.sin(a_lip) * 0.96)).normalized()
                lpts.append(seat_pod(q, nn, r * 0.30))
                lnrms.append(nn)
            p.add('lip%d' % (sg > 0), 'body', 'tissue', welt(lpts, lnrms, r * 0.10, r * 0.056, n=5))
        p.add('slit', 'body', 'maw', welt([q + n_slit * (0.016 * r) for q in slit_pts], slit_nrms, r * 0.082, r * 0.026, n=4))
        p.add('slitg', 'body', 'bile', welt([q + n_slit * (0.023 * r) for q in slit_pts[2:7]], slit_nrms[2:7], r * 0.026, r * 0.024, n=3))
        exit_c = slit_pts[4] + n_slit * (0.08 * r)
        p.fit = dict(exit=P(exit_c), axis=D(n_slit), radius=r * 0.60)
    else:
        # Real open recessed vent aperture cut into the pod core, clear of all cowls, creases, and veins:
        # closed thick rolled collar ring ('pore_lip') framing a closed watertight recessed throat cup ('glow0').
        c_vent = c_pore + n_pore * (0.042 * r)
        m_vent = frame(c_vent, u_pore, n_pore)
        lip_prof = [
            (-0.125 * r, r_bore * 2.18),
            ( 0.000 * r, r_bore * 2.02),
            ( 0.046 * r, r_bore * 1.48),
            ( 0.024 * r, r_bore * 1.02),
            (-0.085 * r, r_bore * 0.98),
            (-0.135 * r, r_bore * 1.52),
        ]
        p.add('pore_lip', 'body', 'flesh2', moved(revolve(lip_prof, n=16, closed=True, axis='Z'), m_vent))
        cup_prof = [
            (-0.155 * r, r_bore * 0.88),
            (-0.138 * r, r_bore * 1.18),
            (-0.072 * r, r_bore * 1.18),
            (-0.072 * r, r_bore * 0.96),
            (-0.104 * r, r_bore * 0.86),
            (-0.126 * r, r_bore * 0.46),
        ]
        pit_mat = 'bile' if (glow and window != 'slit') else 'pit'
        p.add('glow0', 'body', pit_mat, moved(revolve(cup_prof, n=14, cap0=True, cap1=True, axis='Z'), m_vent))
        p.fit = dict(top=P(pod_pt(0.45, 0.5 * math.pi)), radius=r * 0.85,
                     vent=P(c_vent), vent_axis=D(n_pore), vent_radius=r_bore)
    return p


def spine_blade(h, w, t=None, rake=25.0, teeth=5, growth=4, seed=0):
    """a bone blade (local +Z out of the hull, +X forward; it rakes aft): collar, the transition tissue it grows out of (mount);
    blade, a thin curved shard; growth, raised growth lines along its faces; edge, a serrated cutting edge on its front."""
    import random
    rnd = random.Random(seed)
    t = t or w * 0.22
    p = Part('spine')
    p.add('collar', 'mount', 'tissue', blob(w * 0.75, t * 2.6, h * 0.16, centre=(0, 0, 0.0), nu=18, nv=8, seed=seed, amp=0.15))
    rk = math.radians(rake)
    k = 8
    secs = []
    for j in range(k + 1):
        s = j / k
        z = h * s
        xc = -math.tan(rk) * z - 0.08 * h * s * s
        ww = w * (1 - 0.82 * s ** 1.2) + 0.01
        tt = t * (1 - 0.8 * s) + 0.004
        secs.append((xc, z, ww, tt))
    V, F = [], []
    for xc, z, ww, tt in secs:
        for (dx, dy) in ((ww / 2, 0), (0.15 * ww, tt / 2), (-ww / 2, tt * 0.3), (-ww / 2, -tt * 0.3), (0.15 * ww, -tt / 2)):
            V.append((xc + dx, dy, z))
    n = 5
    for j in range(k):
        for q in range(n):
            a, b = j * n + q, j * n + (q + 1) % n
            F.append((a, b, b + n, a + n))
    F.append(tuple(range(n))[::-1]); F.append(tuple(range(k * n, (k + 1) * n)))
    p.add('blade', 'body', 'bone', (V, F))
    for g in range(growth):
        s = (g + 1) / (growth + 1) * 0.85
        j = s * k; j0 = int(j); f = j - j0
        a = secs[j0]; b = secs[min(j0 + 1, k)]
        xc = a[0] + (b[0] - a[0]) * f; z = a[1] + (b[1] - a[1]) * f; ww = a[2] + (b[2] - a[2]) * f; tt = a[3] + (b[3] - a[3]) * f
        for sg in (1, -1):
            pts = [Vector((xc + ww * (0.42 - 0.84 * q / 4), sg * tt * (0.48 - 0.1 * abs(q - 2) / 2), z - 0.02 * h * math.sin(q))) for q in range(5)]
            p.add('growth%d%d' % (g, sg > 0), 'body', 'chitin', tube(pts, [h * 0.012] * 5, n=4))
    for q in range(teeth):
        s = (q + 0.6) / (teeth + 0.4) * 0.9
        j = s * k; j0 = int(j); f = j - j0
        a = secs[j0]; b = secs[min(j0 + 1, k)]
        xc = a[0] + (b[0] - a[0]) * f; z = a[1] + (b[1] - a[1]) * f; ww = a[2] + (b[2] - a[2]) * f
        base = Vector((xc + ww / 2 - 0.01, 0, z))
        p.add('edge%d' % q, 'body', 'bone', tube([base - Vector((0, 0, h * 0.03)), base + Vector((ww * 0.18, 0, h * 0.04)), base + Vector((ww * 0.28, 0, h * 0.1))],
                                                 [t * 0.4, t * 0.25, 0.003], n=4))
    p.fit = dict(top=P((secs[-1][0], 0, h)), radius=w)
    return p


def chitin(w, l, t=0.06, growth=3, seed=0):
    """an ochre chitin scute (local +Z out, +X along its length): plate, a domed overlapping plate; rim, its raised edge;
    growth, concentric growth lines"""
    p = Part('chitin')
    n = 16
    def ring(sc, hh):
        return [(l / 2 * sc * math.cos(2 * math.pi * k / n) * (1.1 if math.cos(2 * math.pi * k / n) > 0 else 0.9), w / 2 * sc * math.sin(2 * math.pi * k / n), hh)
                for k in range(n)]
    lay = [ring(1.0, -0.03), ring(0.97, t * 0.6), ring(0.8, t * 1.0), ring(0.5, t * 1.35), ring(0.2, t * 1.5)]
    V = [v for r_ in lay for v in r_] + [(0, 0, t * 1.55)]
    F = []
    for j in range(len(lay) - 1):
        for k in range(n):
            a, b = j * n + k, j * n + (k + 1) % n
            F.append((a, b, b + n, a + n))
    c = len(V) - 1; o = (len(lay) - 1) * n
    F += [(o + k, o + (k + 1) % n, c) for k in range(n)]
    F.append(tuple(range(n))[::-1])
    p.add('plate', 'mount', 'chitin', (V, F))
    rimpts = [Vector(v) + Vector((0, 0, 0.005)) for v in ring(0.92, t * 0.85)]
    p.add('rim', 'body', 'bone', tube(rimpts + [rimpts[0]], [t * 0.28] * (n + 1), n=5, cap0=False, cap1=False))
    for g in range(growth):
        sc = 0.72 - 0.18 * g; hh = t * (1.08 + 0.12 * g)
        pts = [Vector(v) for v in ring(sc, hh)]
        p.add('growth%d' % g, 'body', 'chitin', tube(pts + [pts[0]], [t * 0.12] * (n + 1), n=4, cap0=False, cap1=False))
    p.fit = dict(top=P((0, 0, t * 1.5)), radius=max(w, l) / 2)
    return p


ENGINE_WHAT = 'pulse vent, mouth %.1f across'


def gun_what(part, kind):
    """the feature table's words for a weapon organ"""
    t = getattr(part, 'type', '')
    n = sum(1 for c in part.comps if c['name'].startswith('stalk'))
    return {'tendril': 'crown of %d hooked tendrils (turns)' % n, 'mane': 'mane of %d hooked tendrils (fixed)' % n,
            'drape': 'knot of %d heavy blunt tendrils draped over the hull (fixed)' % n,
            'spore': 'spore patch, a honeycomb of pores (turns)' if getattr(part, 'patch', False) else 'spore gland, pore rosette (swings on its neck)'}.get(t, kind)


def bone_crest(length, h, w=None, knuckles=3, seed=0, jagged=0.0):
    """a knuckled bone crest (local +Z out of the hull, +X along the crest): collar, the raw tissue it grows from (mount);
    blade, a thick bony ridge whose top rises and falls in knuckles; edge, the knuckle knobs on the ridge; growth, growth
    ridges across its flanks. Uneven by design: no two crests alike (the bladeback's back, issue 623)."""
    import random
    rnd = random.Random(seed)
    w = w or h * 0.55
    p = Part('spine')
    p.add('collar', 'mount', 'tissue', blob(length * 0.58, w * 0.95, h * 0.18, centre=(0, 0, 0.0), nu=24, nv=8, seed=seed, amp=0.18))
    k = 18
    peaks = sorted(rnd.uniform(-0.38, 0.38) for _ in range(knuckles))
    hts = [rnd.uniform(0.6, 1.0) for _ in range(knuckles)]

    jag = [rnd.uniform(-1, 1) for _ in range(k + 1)]

    def top(t):
        # the ridge line: knuckle humps over a base, broken by jagged notches, falling to the ends
        x = (t - 0.5)
        v = 0.5 + sum(0.5 * hk * math.exp(-((x - pk) / 0.13) ** 2) for pk, hk in zip(peaks, hts))
        j = jag[min(k, int(t * k + 0.5))] * jagged
        return h * max(0.12, min(1.05, v + j)) * math.sin(math.pi * t) ** 0.4
    secs = []
    for j in range(k + 1):
        t = j / k
        x = -length / 2 + length * t
        zt = top(t) + 0.02
        ww = w * (0.55 + 0.45 * math.sin(math.pi * t) ** 0.6)
        ring = []
        for q in range(10):
            a = math.pi * q / 9
            # a thick base narrowing to a rounded bony ridge
            yy = ww / 2 * math.cos(a) * (1 - 0.65 * math.sin(a) ** 2)
            zz = zt * math.sin(a) ** 0.8 - 0.06
            ring.append((yy, zz))
        secs.append((x, ring))
    V, F = prism(secs)
    V = [(x, y * (1 + 0.12 * math.sin(7 * x + seed)), z) for (x, y, z) in V]
    p.add('blade', 'body', 'bone', (V, F))
    for i, pk in enumerate(peaks):
        t = pk + 0.5
        # The centre of the blade runs between equal-height vertices 4 and 5.
        # Interpolate the built sections, leaving half a knob radius in the bone.
        j = int(t * k)
        z0, z1 = (secs[s][1][4][1] for s in (j, j + 1))
        ridge = z0 + (z1 - z0) * (t * k - j)
        p.add('edge%d' % i, 'body', 'bone', blob(w * 0.22, w * 0.2, h * 0.12, centre=(length * pk, 0, ridge + h * 0.06), nu=12, nv=8, seed=seed + i, amp=0.2))
    for g in range(int(length / 0.12)):
        t = (g + 0.5) * 0.12 / length
        x = -length / 2 + length * t; zt = top(t)
        if zt < h * 0.15:
            continue
        ww = w * (0.55 + 0.45 * math.sin(math.pi * t) ** 0.6)
        for sg in (1, -1):
            pts = [Vector((x, sg * ww / 2 * math.cos(a) * (1 - 0.65 * math.sin(a) ** 2) * 1.02, zt * math.sin(a) ** 0.8 - 0.06)) for a in (0.15, 0.6, 1.1)]
            p.add('growth%d%d' % (g, sg > 0), 'body', 'chitin', tube(pts, [h * 0.018] * 3, n=4))
    p.fit = dict(top=P((0, 0, h)), radius=length / 2)
    return p


# ------------------------------------------------------------------------------------------------ squadron craft (issue 793)
# The Chorus spore swarm, chorus_CS1BA2 (data.js spore: sporeb T, "Acid sacs", 2 shots; R253: each faction its own craft; R259:
# CS1B-A2, the sealed gills, sleek: "the closed-hull Chorus direction is much better"; nothing open, no exposed fluid). A craft is
# about a seventeenth of the Ninefold Maw's length, so every size below comes from the arguments (no fixed world sizes), and it
# stays bold and simple. Ryan (R254): no canopy, no swept aero wings, no tail fins, nothing hung under a hull.
MATS = {
    'amber': ((0.14, 0.075, 0.02), 0),      # the sealed sacs' acid seen through the thinnest skin: a matte translucent blush, never a glow
}
MACHINES = MACHINES + ('launcher',)   # an acid sac fires: it rides whole with one piece (R226), as the throats and vents do
SUBPARTS['acid_sac'] = ['root', 'sac', 'band', 'blush', 'sphincter', 'pucker']
WEAPONS['sporeb'] = dict(
    name='Acid sacs', rules='data.js sporeb (Spore burst): 2 shots, 10 damage, range 1 (k sq), pierce 0.6, crit 8, x0.3 against squadrons; Chorus trait acid',
    lore='Lore 5.5: acid that eats through shields and armour; the swarm is grown, not built. Battle look: acid.',
    design=('Two sealed gill bladders, one per flank (CS1B-A2): each a long low swell of the flank, closed skin over it, raised gill '
            'bands across it in a slow rhythm, a muted matte amber blush in the shallow valleys between the bands (never an open '
            'groove, never a glow), and at its front a closed muscular sphincter, puckered shut, that squeezes the burst out. Fixed: '
            'the swarm turns onto its prey on a strafing run, as a bomber does.'))


SUBPARTS['bow_launcher'] = ['root', 'sphincter', 'bore', 'fold']
WEAPONS['torp'] = dict(
    name='Seed pod', rules='Godot b_spitter slot 2, torp F (#1988)',
    lore='The Chorus grows a single seed in a muscular pocket below the spine gland.',
    design='Swept chin, puckered annular lip, deep umber throat and radiating folds.')


def bow_launcher():
    """Spitter seed pocket. Local +X leaves the mouth at the origin."""
    part = Part('launcher')
    part.type = 'bow_launcher'
    steps = 64

    def contour(name, mat, profile, lobes, ripple):
        # Follow the outside forward, roll over the lip, then return down the
        # inside. Every section is annular, with no face spanning the mouth.
        verts, faces = [], []
        for j, (x, radius, lift) in enumerate(profile):
            for i in range(steps):
                a = math.tau * i / steps
                flute = math.cos(lobes * a + 2.7 * x) + 0.32 * math.sin(3 * a)
                r = radius * (1 + ripple * flute)
                verts.append((x + ripple * 0.11 * flute, r * math.cos(a), lift + r * math.sin(a)))
                m, n = j * steps, ((j + 1) % len(profile)) * steps
                h = (i + 1) % steps
                faces.append((m + i, m + h, n + h, n + i))
        part.add(name, 'mount', mat, (verts, faces))

    contour('root', 'flesh', [
        (-.94, .065, .11), (-.81, .158, .10), (-.65, .217, .057), (-.48, .243, .022),
        (-.32, .248, 0), (-.175, .225, 0), (-.085, .204, 0), (-.048, .178, 0),
        (-.059, .15, 0), (-.19, .141, 0), (-.45, .14, 0), (-.56, .08, .012),
        (-.79, .035, .085)], 9, .038)
    contour('sphincter', 'tissue', [
        (-.115, .168, 0), (-.073, .197, 0), (-.031, .19, 0), (-.006, .167, 0),
        (0, .145, 0), (-.017, .128, 0), (-.057, .121, 0), (-.105, .134, 0)], 9, .065)
    contour('bore', 'pit', [
        (-.52, .105, 0), (-.42, .156, 0), (-.072, .159, 0), (-.047, .131, 0),
        (-.108, .116, 0), (-.20, .124, 0), (-.31, .116, 0), (-.42, .107, 0),
        (-.49, .067, 0)], 9, .025)
    part.add('fundus', 'mount', 'pit', blob(.093, .143, .143, centre=(-.525, 0, 0), amp=.026))
    for i in range(9):
        a = i * math.tau / 9
        points = [Vector((x, r * math.cos(a - .3*x), lift + r * math.sin(a - .3*x)))
                  for x, r, lift in ((-.70, .173, .074), (-.54, .234, .034), (-.36, .25, .01),
                                     (-.23, .245, 0), (-.15, .226, 0), (-.068, .185, 0))]
        part.add('fold%d' % i, 'mount', 'flesh2', tube(points, [.009, .023, .032, .030, .024, .009], n=10))
    part.fit = dict(exits=[dict(pos=P((0, 0, 0)), axis=D((1, 0, 0)), radius=.10)])
    return part


def rocket_rack(rows, cols, cell, depth, variant=0):
    """the Chorus acid sac (data.js sporeb). The sheet kit's K.launcher asks every faction kit for rocket_rack(rows, cols, cell,
    depth); the Chorus answer is no rack but a sealed gill bladder lying along the upper flank: cell is its width across the
    flank, depth its length running back from the mouth, variant (side, tilt, bulge): its side (+1 port, -1 starboard), the
    angle of its outward axis above the horizontal (degrees: the flank's own normal there), and how far it swells out of its
    axis (world units; the ship file adds the hull's own curve). Local +X the firing direction, origin at the closed
    sphincter's centre at the bladder's front. Every piece is mount: the bladder is a swell of the flank and grows into it."""
    p = Part('launcher')
    p.type = 'acid_sac'
    if isinstance(variant, (tuple, list)):
        side, tilt, bulge = variant
    else:
        side, tilt, bulge = (1 if (variant or 1) > 0 else -1), 0.0, cell * 0.5
    side = 1 if side > 0 else -1
    ph = math.radians(tilt)
    o_ = Vector((0, side * math.cos(ph), math.sin(ph)))        # out of the flank
    t_ = Vector((0, -side * math.sin(ph), math.cos(ph)))       # across the flank, toward the back
    w_ = cell * 0.5
    rz = w_
    L = depth
    cx = -L * 0.5
    nf = _noise(7 + (side > 0))

    def S(a, th):
        """a point on the bladder: a along its length (0 front, 1 back), th round its axis (0 = straight out of the flank)"""
        x = cx + (0.5 - a) * L
        k = max(0.0, 1 - (2 * a - 1) ** 2) ** 0.55
        k = k * (1 - 0.12 * a)
        return Vector((x, 0, 0)) + (o_ * (bulge * math.cos(th)) + t_ * (w_ * math.sin(th))) * k

    # the bladder: a long low ellipsoid, a little fuller forward, lumpy
    nu, nv = 28, 18
    V = []
    for j in range(nv + 1):
        a = j / nv
        for i in range(nu):
            th = 2 * math.pi * i / nu
            q = S(a, th)
            if 0 < j < nv:
                xq = q.x; q = q * (1 + 0.03 * nf(Vector((a, math.cos(th), math.sin(th))))); q.x = xq
            V.append(tuple(q))
    F = []
    for j in range(nv):
        for i in range(nu):
            a_, b_ = j * nu + i, j * nu + (i + 1) % nu
            F.append((a_, b_, b_ + nu, a_ + nu))
    p.add('sac', 'mount', 'flesh', (V, F))
    # the root: a soft roll of flesh where the bladder swells out of the flank (its inner rim)
    for k_, thr in enumerate((math.pi * 0.6, -math.pi * 0.6)):
        pts = [S(a, thr) for a in [0.06 + 0.88 * i / 16 for i in range(17)]]
        p.add('root%d' % k_, 'mount', 'flesh2', tube(pts, [rz * 0.08] * len(pts), n=6))
    # the gill bands: raised rounded bands across the outer side, fewer and longer, following the bladder's taper
    nb = 6
    for b in range(nb):
        a = 0.12 + 0.74 * b / (nb - 1)
        ths = [-math.pi * 0.55 + math.pi * 1.1 * i / 12 for i in range(13)]
        pts = [S(a - 0.025 * th / math.pi, th) for th in ths]   # each band leans a little aft toward the back, following the swell
        nrm = [((q - Vector((q.x, 0, 0))).normalized() if (q - Vector((q.x, 0, 0))).length > 1e-9 else o_) for q in pts]
        p.add('band%d' % b, 'mount', 'flesh2' if b % 2 else 'flesh', welt(pts, nrm, L * 0.04, bulge * 0.22, n=5))
    # the valleys between the bands: a muted amber blush through the thinnest skin (colour only, laid just on the surface)
    for b in range(nb - 1):
        a = 0.12 + 0.74 * (b + 0.5) / (nb - 1)
        ths = [-math.pi * 0.35 + math.pi * 0.7 * i / 8 for i in range(9)]
        pts = [S(a, th) for th in ths]
        nrm = [((q - Vector((q.x, 0, 0))).normalized() if (q - Vector((q.x, 0, 0))).length > 1e-9 else o_) for q in pts]
        # issue 3828 (Neon, Dec 13): the amber blush read as flat ochre paint stripes (clay-sausage tubes, R523); the valleys are
        # the bladder's own darker hide between the gill bands now (flesh2), no colour band
        p.add('blush%d' % b, 'mount', 'flesh2', welt(pts, nrm, L * 0.05, bulge * 0.05, n=4))
    # issue 3828 (Board, Dec 13): the sealed gills themselves. In each valley between the gill bands, fine closed gill lamellae run
    # across the bladder: thin raised folds of hide with a dark wet slit sunk between each pair (sealed, nothing open), so the
    # bladder carries the hull's grain instead of a smooth tube (the bladders were the craft's flattest skin, albedo 0.031)
    for b in range(nb - 1):
        a0_ = 0.12 + 0.74 * b / (nb - 1); a1_ = 0.12 + 0.74 * (b + 1) / (nb - 1)
        nl_ = 7
        for j in range(nl_):
            a = a0_ + (a1_ - a0_) * (j + 0.5 + 0.5) / (nl_ + 1)
            ths = [-math.pi * 0.42 + math.pi * 0.84 * i / 10 for i in range(11)]
            pts = [S(a - 0.012 * th / math.pi + 0.004 * math.sin(3 * th + j + b), th) for th in ths]
            nrm = [((q - Vector((q.x, 0, 0))).normalized() if (q - Vector((q.x, 0, 0))).length > 1e-9 else o_) for q in pts]
            hh = [bulge * (0.07 + 0.03 * math.sin(2.3 * i + j)) for i in range(11)]
            p.add('lamella%d_%d' % (b, j), 'mount', 'flesh', welt(pts, nrm, L * 0.010, hh, n=4))
            if j < nl_ - 1:
                a2 = a + (a1_ - a0_) * 0.5 / (nl_ + 1)
                pts2 = [S(a2 - 0.012 * th / math.pi, th) for th in ths[1:-1]]
                nrm2 = [((q - Vector((q.x, 0, 0))).normalized() if (q - Vector((q.x, 0, 0))).length > 1e-9 else o_) for q in pts2]
                p.add('gillslit%d_%d' % (b, j), 'mount', 'maw', welt(pts2, nrm2, L * 0.005, bulge * 0.06, n=3))
    # issue 3828 (Board, Dec 13: CS1BA2 albedo contrast 0.043 sat on the 0.040 floor; the bladders were the flattest skin at 0.031):
    # breathing pores across the bladder's outer skin between the gill bands, small dark pits with soft lips (real geometry,
    # never paint), in the craft's own scale
    import random
    rpp = random.Random(57 + (side > 0))
    PVb, PFb = [], []
    for k in range(240):
        a = rpp.uniform(0.08, 0.92); th = rpp.uniform(-math.pi * 0.62, math.pi * 0.62)
        q = S(a, th); nq = (q - Vector((q.x, 0, 0)))
        if nq.length < 1e-9:
            continue
        vv, ff = pore(q, nq.normalized(), w_ * rpp.uniform(0.045, 0.075), n=11)   # Neon r2: round soft rims, never hex nuts
        o = len(PVb); PVb += vv; PFb += [tuple(x + o for x in f) for f in ff]
    p.add('pores', 'mount', 'pore', (PVb, PFb))
    # the sphincter: the bladder's front closes in a puckered muscle knot (nothing open, no exposed fluid). Issue 3828 (Neon, Dec
    # 13 review bake): the old ring standing upright at the bladder's tip with six straight folds across it read as a small spoked
    # wagon wheel. Now a soft lumpy knot of the bladder's own tissue grown over its nose, shallow pucker creases lying on the
    # knot's face and drawing in to a small dark closed pore: grown, never a wheel.
    rs = min(w_, bulge) * 0.55
    kc = Vector((-rs * 0.30, 0, 0))
    krx, kry, krz = rs * 0.52, rs * 0.78, rs * 0.72
    p.add('sphincter', 'mount', 'tissue', blob(krx, kry, krz, centre=tuple(kc), nu=18, nv=12, seed=11 + (side > 0), amp=0.12))
    rp_ = random.Random(31 + (side > 0))
    for k in range(9):
        a = 2 * math.pi * (k + rp_.uniform(-0.2, 0.2)) / 9
        pts = []
        for jj in range(5):
            t = math.radians(14 + 13 * jj) * rp_.uniform(0.92, 1.05)
            u = Vector((math.cos(t), math.sin(t) * math.cos(a + 0.05 * jj), math.sin(t) * math.sin(a + 0.05 * jj)))
            pts.append(kc + Vector((krx * u.x, kry * u.y, krz * u.z)) * 1.0)
        p.add('pucker%d' % k, 'mount', 'flesh2', tube(pts, [rs * 0.035, rs * 0.06, rs * 0.065, rs * 0.05, rs * 0.03], n=5, flat=0.55))
    PVk, PFk = pore(kc + Vector((krx * 0.99, 0, 0)), Vector((1, 0, 0)), rs * 0.13, n=8)
    p.add('puckerc', 'mount', 'maw', (PVk, PFk))
    p.fit = dict(exits=[dict(pos=P((rs * 0.35, 0.0, 0.0)), axis=D((1, 0, 0)), radius=rs * 0.4)])   # the burst leaves through the pucker's centre
    return p


def craft_vent(r, body_len, seed=0):
    """one orifice of the craft's muscle-ringed orifice cluster (the drive: no nozzle): exhaust along -X, origin at the mouth's
    centre. root: a muscle cone running forward into the hull (mount); fold: radial muscle folds round the mouth; sphincter: the
    muscle ring that squeezes each pulse; membrane: an inner iris of membrane; throat: the dark funnel; glow: bile light deep
    in it (the drive's pulse, yellow-green)."""
    p = Part('engine')
    nf = _noise(seed)
    br = r * 1.4
    prof = [(-r * 0.12, r * 1.05), (r * 0.3, r * 1.3), (r * 0.9, br), (body_len * 0.7, br * 1.02), (body_len, br * 0.85), (body_len + br * 0.2, 0.0001)]
    V, F = revolve(prof, 16, cap0=False)
    V = [(x, y * (1 + 0.06 * nf(Vector((x, y, z)).normalized())), z * (1 + 0.06 * nf(Vector((z, x, y)).normalized()))) for (x, y, z) in V]
    p.add('root', 'mount', 'flesh', (V, F))
    for k in range(8):
        a = 2 * math.pi * k / 8
        pts = [Vector((-r * 0.1, r * 1.08 * math.cos(a), r * 1.08 * math.sin(a))), Vector((r * 0.3, r * 1.32 * math.cos(a + 0.06), r * 1.32 * math.sin(a + 0.06))),
               Vector((r * 0.85, br * 1.0 * math.cos(a + 0.1), br * 1.0 * math.sin(a + 0.1)))]
        p.add('fold%d' % k, 'mount', 'flesh2', tube(pts, [r * 0.1, r * 0.12, r * 0.06], n=5))
    p.add('sphincter', 'body', 'tissue', revolve([(r * 0.05, r * 1.04), (-r * 0.12, r * 0.98), (-r * 0.14, r * 0.8), (r * 0.02, r * 0.72), (r * 0.1, r * 0.9)], 16, closed=True))
    p.add('membrane', 'body', 'membrane', revolve([(r * 0.2, r * 0.74), (r * 0.32, r * 0.5)], 16))
    p.add('throat', 'body', 'maw', revolve([(r * 0.3, r * 0.52), (r * 0.6, r * 0.42), (r * 1.0, r * 0.25)], 16, cap1=True))
    p.add('glow', 'body', 'bile', blob(r * 0.2, r * 0.3, r * 0.3, centre=(r * 0.82, 0, 0), nu=10, nv=6, seed=seed + 1, amp=0.1))
    p.fit = dict(exit=P((0, 0, 0)), axis=D((-1, 0, 0)), radius=r * 1.05, front=P((body_len, 0, 0)), body_r=br,
                 shape='vent', width=2.0 * r, height=2.0 * r, aspect=1.0,
                 recess=r * 0.55, inner_r=r * 0.45)
    return p


_base_engine_bell = engine_bell


def engine_bell(r_exit, body_len, bell_len=None, body_r=None, throat=0.6, rings=3, nose='flat', seg=24, trail='membrane',
                trails=3, trail_len=None, out_dir=None, seed=0, craft=False, veil=1.0, fan=0.75, splay=22.0, clean_veil=False):
    """the pulse vent (above); craft=True (issue 793): one orifice of a craft's orifice cluster, craft_vent (sizes from r_exit)"""
    if craft:
        return craft_vent(r_exit, body_len, seed=seed)
    return _base_engine_bell(r_exit, body_len, bell_len=bell_len, body_r=body_r, throat=throat, rings=rings, nose=nose, seg=seg, trail=trail,
                             trails=trails, trail_len=trail_len, out_dir=out_dir, seed=seed, veil=veil, fan=fan, splay=splay, clean_veil=clean_veil)


# ------------------------------------------------------------------------------------------------ issue 1155 (C14, the brood-sac)
def spore_patch(R, barrels=3, seed=0, mount='turret', seated=False):
    """the spore cloud (data.js spores, slot T) as a ragged patch of pores on the back (C14, the brood-sac carrier; its accepted
    concept: "on top of the sac is a ragged patch of pores"). Origin on the hull at the patch centre, +Z the mount normal.
    root: a low ragged mound of hide the patch grows in (mount); sac: the spore mass, a low dome turning on the mound (turn:
    it leans the cloud toward the craft); spout: raised honeycomb walls round the bigger pores; pore: the pits; vein: dim bile
    veins between them. The three biggest pores are the muzzles (3 shots a volley, one pore each)."""
    import random
    p = Part('gun')
    p.type = 'spore'
    p.patch = True
    rnd = random.Random(seed + 41)
    root_height = R * (0.32 if seated else 0.3)
    p.add('root', 'mount', 'carapace' if seated else 'flesh', blob(R * 1.35, R * 1.15, root_height, centre=(0, 0, -0.02), nu=40, nv=12, seed=seed, amp=0.2))
    rx, ry, rz = R, R * 0.86, R * (0.32 if seated else 0.2)
    cz = R * (0.33 if seated else 0.34)   # the pore mass sits down inside the mound, not on top of it
    p.add('sac', 'turn', 'carapace' if seated else 'flesh2', blob(rx, ry, rz, centre=(0, 0, cz), nu=44, nv=18, seed=seed + 1, amp=0.0))

    def at(a, ph):
        n = Vector((math.cos(ph) * math.cos(a) / rx, math.cos(ph) * math.sin(a) / ry, math.sin(ph) / rz)).normalized()
        return Vector((rx * math.cos(ph) * math.cos(a), ry * math.cos(ph) * math.sin(a), cz + rz * math.sin(ph))), n
    pits = []
    tries = 0
    while len(pits) < 120 and tries < 6000:
        tries += 1
        a = rnd.uniform(0, 2 * math.pi); ph = math.asin(rnd.uniform(0.28, 0.995))
        # ragged: bigger pits toward the middle, a broken edge where the patch frays into the hide
        rr = R * rnd.uniform(0.03, 0.1) * (1.6 - 0.9 * math.cos(ph))
        c, n = at(a, ph)
        if any((c - q).length < (rr + qr) * 1.12 for q, _, qr in pits):
            continue
        pits.append((c, n, rr))
    PV, PF, SV, SF = [], [], [], []
    for c, n, rr in pits:
        vv, ff = pore(c, n, rr, depth=rr * 1.2, n=7)
        o = len(PV); PV += vv; PF += [tuple(x + o for x in f) for f in ff]
        if rr > R * 0.07:
            u = n.orthogonal().normalized(); w = n.cross(u)
            ring = [c + n * rr * 0.12 + (u * math.cos(2 * math.pi * j / 12) + w * math.sin(2 * math.pi * j / 12)) * rr * 1.18 for j in range(13)]
            vv, ff = tube(ring, [rr * 0.22] * 13, n=5, cap0=False, cap1=False)
            o = len(SV); SV += vv; SF += [tuple(x + o for x in f) for f in ff]
    p.add('pore', 'turn', 'pore', (PV, PF))
    FV, FF = [], []
    for k in range(70):
        a = rnd.uniform(0, 2 * math.pi); u = rnd.uniform(1.02, 1.3)
        zz = root_height * max(0.0, 1 - (u / 1.35) ** 2) ** 0.5 - 0.02
        c = Vector((R * u * math.cos(a), R * 0.86 * u * math.sin(a), zz))
        vv, ff = pore(c, Vector((math.cos(a) * 0.4, math.sin(a) * 0.4, 1)).normalized(), R * rnd.uniform(0.02, 0.05), n=6)
        o = len(FV); FV += vv; FF += [tuple(x + o for x in f) for f in ff]
    p.add('rootp', 'mount', 'pore', (FV, FF))   # the patch frays into the hide: a ragged edge of loose pores
    p.add('spout', 'turn', 'tissue', (SV, SF))
    for k in range(7):
        a0 = 2 * math.pi * k / 7 + rnd.uniform(-0.2, 0.2)
        pts = []; nrm = []
        for j in range(8):
            c, n = at(a0 + 0.18 * math.sin(j + k), 0.25 + 0.12 * j)
            pts.append(c + n * 0.005); nrm.append(n)
        p.add('vein%d' % k, 'turn', 'bilewet', welt(pts, nrm, R * 0.035, R * 0.02, n=4))
    big = sorted(pits, key=lambda q: -q[2])[:max(1, barrels)]
    pivot = Vector((0, 0, cz))
    # The flush seat emits at the pore lip. The old deep muzzle would trace
    # back through the fixed cradle when the turning organ sits this low.
    muzzles = [P(c + n * rr * (0.28 if seated else -1.3)) for c, n, rr in big]
    p.fit = dict(pivot=P(pivot), trunnion=P(pivot), muzzles=muzzles, reach=R * 1.05,
                 aim=D((1, 0, 0.18 if seated else 0)), up=D((0, 0, 1)), mount=mount, radius=R * 1.3)
    return p


def door_lobes(r, z, n=6, seed=0, open_=0.0, thick=None):
    """the lobed flesh door over a launch mouth (issue 1543; Ryan, Nov 21 2026: "a flesh door in sections with the opening
    spreading from the middle", closed between launches, plain flesh). n fleshy lobes, each a thick wedge from a hinge on the
    mouth's inner rim (radius r, height z, local +Z out of the mouth) to the centre, domed a little and puckered along the
    seams, so the closed door reads as a star seam of flesh. open_: 0 closed, 1 fully open (each lobe turned about its hinge,
    folded down into the bore against its wall, about 100 degrees). Returns one dict per lobe: verts, faces, hinge (point), axis (the hinge line, the
    turning axis: a negative turn about it opens the lobe), in the mouth's own frame."""
    nf = _noise(seed + 17)
    th = thick if thick is not None else r * 0.24
    NU, NV = 9, 9
    gap = 0.008                       # the seam between lobes (radians, each side): closed tight, no light through
    out = []
    for k in range(n):
        a0 = 2 * math.pi * k / n + gap; a1 = 2 * math.pi * (k + 1) / n - gap; am = (a0 + a1) / 2
        hinge = Vector((r * math.cos(am), r * math.sin(am), z))
        axis = Vector((-math.sin(am), math.cos(am), 0.0))            # tangent: a negative turn folds the tip down into the bore
        def pt(u, v, top):
            # u 0 at the rim .. 1 at the centre; v 0..1 across the lobe
            a = a0 + (a1 - a0) * v
            rr = r * (1.0 - u) * (1.0 + 0.04 * math.sin(3 * a + seed)) + r * 0.012
            edge = math.sin(math.pi * v) ** 0.6                       # thin at the seams: puckered, not a flat cut
            tip = (1.0 - u) ** 0.35                                   # thin at the centre where the lobes meet
            dome = r * 0.14 * math.sin(math.pi * (0.25 + 0.75 * u)) * edge
            w = 1.0 + 0.25 * nf(Vector((math.cos(a), math.sin(a), u)).normalized())
            h = th * edge * tip * w * 0.5
            zz = z + dome - r * 0.05 * u * u + (h if top else -h)
            return Vector((rr * math.cos(a), rr * math.sin(a), zz))
        V = []
        for top in (True, False):
            for i in range(NU + 1):
                for j in range(NV + 1):
                    V.append(pt(i / NU, j / NV, top))
        idx = lambda t, i, j: t * (NU + 1) * (NV + 1) + i * (NV + 1) + j
        F = []
        for i in range(NU):
            for j in range(NV):
                F.append((idx(0, i, j), idx(0, i + 1, j), idx(0, i + 1, j + 1), idx(0, i, j + 1)))
                F.append((idx(1, i, j), idx(1, i, j + 1), idx(1, i + 1, j + 1), idx(1, i + 1, j)))
        for i in range(NU):            # the two seam sides
            F.append((idx(0, i, 0), idx(1, i, 0), idx(1, i + 1, 0), idx(0, i + 1, 0)))
            F.append((idx(0, i, NV), idx(0, i + 1, NV), idx(1, i + 1, NV), idx(1, i, NV)))
        for j in range(NV):            # the rim end and the tip end
            F.append((idx(0, 0, j), idx(0, 0, j + 1), idx(1, 0, j + 1), idx(1, 0, j)))
            F.append((idx(0, NU, j), idx(1, NU, j), idx(1, NU, j + 1), idx(0, NU, j + 1)))
        if open_:
            # opening: each lobe folds down into the bore against its wall, tip first, so the hole spreads from the middle
            # and no lobe stands up past the lip like a tooth (Ryan Nov 21: "random teeth inside look odd")
            M = Matrix.Translation(hinge) @ Matrix.Rotation(-math.radians(100) * open_, 4, axis) @ Matrix.Translation(-hinge)
            V = [M @ v for v in V]
        out.append(dict(verts=[tuple(v) for v in V], faces=F, hinge=tuple(hinge), axis=tuple(axis)))
    return out


def launch_mouth(r, depth, neck=None, seed=0, lip=1.0, flare=1.0, door=0, door_open=0.0, grown=False):
    """a launch opening of the hangar (C14, the brood-sac carrier; data.js hangar 3): local +Z out of the hull. root: a neck of
    flesh rising out of the body and flaring into it at the base (mount); lip: one thick rolled lip of flesh round the mouth,
    lumpy, never a ring; crease: creases across the lip and stretch wrinkles down the neck; bore: a deep dark wet chamber,
    nothing in it (Ryan: no pods shown); glow: a dim warm bile light deep at the bottom. lip: the rolled lip's thickness as a
    share of the default (C14 v2: 1.45, a fat round lip standing off the body); flare: how far the neck's foot spreads into
    the body, as a share of the default (C14 v2: 0.6, so five openings fit round the rim). Fit: the opening along +Z."""
    import random
    p = Part('launch')
    rnd = random.Random(seed + 5)
    nf = _noise(seed)
    H = neck if neck is not None else r * 1.0
    fl = lambda k: r * (1.36 + (k - 1.36) * flare)
    prof = [(-r * 1.0, fl(2.15)), (-r * 0.35, fl(1.95)), (H * 0.25, fl(1.6)), (H * 0.7, fl(1.42)), (H * 0.96, r * 1.36),
            (H * 0.96, r * 1.0), (H * 0.55, r * 0.98), (H * 0.1, r * 0.96)]
    V, F = revolve(prof, 48, closed=True, axis='Z')
    V = [(x * (1 + 0.06 * nf(Vector((x, y, 0.3)).normalized())), y * (1 + 0.06 * nf(Vector((y, x, 0.7)).normalized())), z) for (x, y, z) in V]
    p.add('root', 'mount', 'carapace' if grown else 'flesh', (V, F))
    # the lip: a fat rolled lip, lumpy and a little uneven round the mouth
    m = 72; pts = []; rad = []
    for k in range(m):
        a = 2 * math.pi * k / m
        Ra = r * (0.93 + 0.27 * lip + 0.05 * math.sin(3 * a + seed) + 0.035 * math.sin(7 * a + 2 * seed))
        pts.append(Vector((Ra * math.cos(a), Ra * math.sin(a), H + r * 0.06 * math.sin(2 * a + seed))))
        rad.append(r * (0.27 * lip + 0.05 * math.sin(4 * a + seed) + 0.04 * nf(Vector((math.cos(a), math.sin(a), 0.5)))))
    if grown:
        # A toroidal lip has no ends. Sweep around the periodic centreline with
        # shared vertices at the join, including its normals, not twin open rings.
        V, F = [], []
        n = 16
        for j, (pt, radius) in enumerate(zip(pts, rad)):
            tangent = (pts[(j + 1) % m] - pts[j - 1]).normalized()
            up = Vector((0, 0, 1))
            across = tangent.cross(up).normalized()
            up = across.cross(tangent)
            for k in range(n):
                a = 2 * math.pi * k / n
                V.append(tuple(pt + radius * (up * math.cos(a) + across * math.sin(a))))
            for k in range(n):
                a, b = j * n + k, j * n + (k + 1) % n
                c, d = (j + 1) % m * n + k, (j + 1) % m * n + (k + 1) % n
                F.append((a, b, d, c))
        p.add('lip', 'body', 'flesh', (V, F))
    else:
        pts.append(pts[0]); rad.append(rad[0])
        p.add('lip', 'body', 'flesh', tube(pts, rad, n=10, cap0=False, cap1=False))
    # creases over the lip (fine radial wrinkles from the inner edge over the roll) and stretch wrinkles down the neck
    for k in range(44):
        kk = int(k * m / 44 + rnd.uniform(-0.4, 0.4)) % m
        c0 = pts[kk]; out = Vector((c0.x, c0.y, 0)).normalized(); rr = rad[kk]
        arc = [c0 - out * rr * 0.75 + Vector((0, 0, rr * 0.5)), c0 + Vector((0, 0, rr * 1.0)), c0 + out * rr * 0.8 + Vector((0, 0, rr * 0.55))]
        p.add('crease%d' % k, 'body', 'flesh2', tube(arc, [r * 0.035, r * 0.045, r * 0.03], n=5, flat=0.6))
    for k in range(18):
        a = 2 * math.pi * (k + rnd.uniform(-0.3, 0.3)) / 18
        q = []
        for j in range(6):
            t = j / 5
            zz = H * 0.85 - (H * 0.85 + r * 0.55) * t
            rr_ = r * (1.38 + 0.6 * flare * t * t) + r * 0.02
            q.append(Vector((rr_ * math.cos(a + 0.05 * math.sin(j + k)), rr_ * math.sin(a + 0.05 * math.sin(j + k)), zz)))
        p.add('neckcrease%d' % k, 'mount', 'carapace' if grown else 'flesh2', tube(q, [r * 0.05 * (1 - 0.4 * j / 5) for j in range(6)], n=5, flat=0.6))
    # the bore: a deep dark chamber below the lip, the wet wall wrinkled, a dim warm glow at its floor and nothing in it
    D_ = depth
    # issue 1291 (Ryan Nov 21): matte dark 'pit', so the open bore reads as a hole and never flares like a lit cap
    BV, BF = revolve([(H * 0.1, r * 0.96), (-D_ * 0.45, r * 0.9), (-D_ * 0.85, r * 0.72), (-D_, r * 0.4)], 40, cap1=True, axis='Z')
    p.add('bore', 'mount', 'pit', (BV, list(BF) + [tuple(reversed(f)) for f in BF]))   # both faces: seen from the mouth, never culled
    # Ryan (Nov 21): the ridges down the bore read as "random teeth inside"; the wall stays smooth
    p.add('boreg', 'mount', 'pit', revolve([(-D_ * 0.8, r * 0.76), (-D_ * 0.92, r * 0.6), (-D_ * 0.99, r * 0.42)], 40, axis='Z'))
    if door:
        # issue 1543: a lobed flesh door just inside the lip, closed. Each lobe is its own 'door' piece carrying its hinge
        # (point and turning axis, in the part's frame); the build kit writes each as its own object with the hinge in world
        # space (kit.py emit) and the export hangs it on a hinge node the game turns (export7.py, HARDPOINTS.md "Doors").
        # door_open is for a still preview only (0 closed, 1 open); the game opens the door, never the build.
        for k, lb in enumerate(door_lobes(r * 0.97, H - r * 0.08, n=int(door), seed=seed, open_=door_open)):
            p.add('door%d' % k, 'door', 'flesh', (lb['verts'], lb['faces']))
            p.comps[-1]['hinge'] = lb['hinge']; p.comps[-1]['axis'] = lb['axis']; p.comps[-1]['centre'] = (0.0, 0.0, lb['hinge'][2])
    p.fit = dict(exit=P((0, 0, H + r * 0.1)), axis=D((0, 0, 1)), radius=r, floor=P((0, 0, -D_)))
    return p
