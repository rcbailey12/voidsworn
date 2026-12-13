# Ashfall Hullbreakers part shapes (issue 532 round 3; Ryan, Nov 11 21:24 CST, R217: "the engines look like big tubes, the
# weapons look so simple and just tubes"; RULEBOOK 5.15, ships.md 2c).
# Every part is modelled as the thing it is, at the build sheet already, and the real build uses the same builders:
#   engine_bell   a bell with a throat, an inner cone, cooling rings, gimbal struts, a banded housing and a mount collar
#   gun           a turret ring (or a flank sponson plate and ball), a faceted housing, a mantlet on trunnions, breeches,
#                 barrels with recoil sleeves, muzzle brakes and dark bores
#   claw_arm      an articulated grabber arm: shoulder hinge on a bracket, box segments, knuckles, rams, a forked pincer
#   launch_tube   a tube with depth, a thick (optionally hooded) lip, a dark bore and clamp bands; optional grille
#   rocket_rack   a framed box of cells, each a short tube with a rocket nose set back in it, on a trunnion yoke and ring
# Pure geometry: mathutils only, no bpy, scale free (sizes are parameters), so the build-sheet kit (world units) and the
# recipe kit (normalised units) both call it. Each builder returns a Part: a list of components (name, role, material,
# verts, faces) in a local frame, plus fit data (pivots, exits, cones) for the fit check (tools/blender/build_sheets/clash.py).
# Local frame of every part: +X forward (the aim, or the engine's thrust direction), +Y left, +Z up (the mount normal).
# Roles: 'mount' parts may sit into the hull (rings, collars, plates, saddles); every other role must stay clear of it.
# 'turn' (turret guns only, R219): the pieces that turn about the ring centre; the caller parents them to a pivot.
# Materials are names; the caller maps them: steel, dark, soot, iron, rust, glow, ember, brass, warhead, dish.
import math
from mathutils import Vector, Matrix


class Part:
    def __init__(self, kind):
        self.kind = kind
        self.comps = []   # dict(name, role, mat, verts, faces)
        self.fit = {}     # local-frame fit data, transformed by place()

    def add(self, name, role, mat, vf):
        v, f = vf
        self.comps.append(dict(name=name, role=role, mat=mat, verts=[Vector(p) for p in v], faces=f))

    def extend(self, other, prefix=''):
        for c in other.comps:
            c = dict(c); c['name'] = prefix + c['name']; self.comps.append(c)

    def transform(self, M):
        R = M.to_3x3()
        for c in self.comps:
            c['verts'] = [M @ v for v in c['verts']]
        def tr(val):
            if isinstance(val, dict):
                return {k: tr(x) for k, x in val.items()}
            if isinstance(val, list):
                return [tr(x) for x in val]
            if isinstance(val, tuple) and len(val) == 2 and val[0] in ('p', 'd'):
                return ('p', M @ Vector(val[1])) if val[0] == 'p' else ('d', (R @ Vector(val[1])).normalized())
            return val
        self.fit = tr(self.fit)
        return self


def P(v):
    """a point in the fit data (moved by place)"""
    return ('p', Vector(v))


def D(v):
    """a direction in the fit data (turned by place)"""
    return ('d', Vector(v))


def frame(origin, fwd, up):
    """matrix taking the local frame (+X fwd, +Z up) to the world"""
    f = Vector(fwd).normalized(); u = Vector(up)
    u = (u - f * u.dot(f)).normalized() if (u - f * u.dot(f)).length > 1e-6 else f.orthogonal().normalized()
    l = u.cross(f).normalized()
    M = Matrix(((f.x, l.x, u.x, 0), (f.y, l.y, u.y, 0), (f.z, l.z, u.z, 0), (0, 0, 0, 1)))
    M.translation = Vector(origin)
    return M


# ---------------------------------------------------------------------------------------------------- primitives
def revolve(profile, n=24, closed=False, cap0=False, cap1=False, phase=0.0, axis='X'):
    """surface of revolution about the local X axis. profile: [(x, r)]; closed joins the last ring to the first (a solid
    with an inner and an outer wall); cap0 / cap1 close the first / last ring with a fan."""
    V, F = [], []
    for (x, r) in profile:
        for i in range(n):
            a = 2 * math.pi * i / n + phase
            V.append((x, r * math.cos(a), r * math.sin(a)))
    k = len(profile)
    for j in range(k - 1 + (1 if closed else 0)):
        j2 = (j + 1) % k
        for i in range(n):
            a, b = j * n + i, j * n + (i + 1) % n
            c, d = j2 * n + (i + 1) % n, j2 * n + i
            F.append((a, b, c, d))
    if cap0:
        c0 = len(V); V.append((profile[0][0], 0, 0))
        for i in range(n):
            F.append((c0, (i + 1) % n, i))
    if cap1:
        c1 = len(V); V.append((profile[-1][0], 0, 0)); o = (k - 1) * n
        for i in range(n):
            F.append((c1, o + i, o + (i + 1) % n))
    if axis == 'Z':
        V = [(-z, y, x) for (x, y, z) in V]  # local X -> +Z (a vertical revolve)
    return V, F


def prism(sections):
    """a closed loft through cross-sections [(x, [(y, z), ...])], all with the same point count, capped at both ends"""
    V, F = [], []
    n = len(sections[0][1])
    for x, ring in sections:
        for (y, z) in ring:
            V.append((x, y, z))
    for j in range(len(sections) - 1):
        for i in range(n):
            a, b = j * n + i, j * n + (i + 1) % n
            F.append((a, b, b + n, a + n))
    F.append(tuple(range(n))[::-1]); o = (len(sections) - 1) * n; F.append(tuple(range(o, o + n)))
    return V, F


def octa(hw, hh, ch, yo=0.0, zo=0.0):
    ch = min(ch, hw * 0.95, hh * 0.95)
    return [(yo + hw, zo + hh - ch), (yo + hw - ch, zo + hh), (yo - hw + ch, zo + hh), (yo - hw, zo + hh - ch),
            (yo - hw, zo - hh + ch), (yo - hw + ch, zo - hh), (yo + hw - ch, zo - hh), (yo + hw, zo - hh + ch)]


def block(x0, x1, hw, hh, ch=0.0, yo=0.0, zo=0.0, taper=1.0, ztaper=1.0):
    """an octagonal-section block from x0 to x1; the x1 end shrinks by taper (width) and ztaper (height)"""
    return prism([(x0, octa(hw, hh, ch, yo, zo)), (x1, octa(hw * taper, hh * ztaper, ch * min(taper, ztaper), yo, zo))])


def moved(vf, M):
    v, f = vf
    return [tuple(M @ Vector(p)) for p in v], f


def ring_band(x, r, w, t, n=24):
    """a raised band around a cylinder of radius r at station x: width w, standing t proud"""
    return revolve([(x - w / 2, r - 0.01), (x - w / 2, r + t), (x + w / 2, r + t), (x + w / 2, r - 0.01)], n, closed=True)


# ---------------------------------------------------------------------------------------------------- engine
def engine_bell(r_exit, body_len, bell_len=None, body_r=None, throat=0.55, rings=3, struts=4, nose='dome', seg=28):
    """an engine pod: exhaust leaves along -X. Origin at the centre of the bell's exit plane.
    body: a banded housing forward of the throat, a domed or flat nose, a mount collar at the front of the housing;
    throat: the narrow neck between housing and bell; bell: a flared shell with a lip, an inner wall that glows ember toward
    the throat, an inner cone (the plug) pointing aft, cooling rings on the outside, gimbal struts from housing to bell."""
    p = Part('engine')
    bl = bell_len or r_exit * 1.25
    br = body_r or r_exit * 0.92
    rt = r_exit * throat
    t = max(0.02, r_exit * 0.05)          # bell wall
    xt = bl                               # throat station (forward of the exit plane)
    # bell shell: outer from the throat aft to the exit, lip, inner back to the throat (one closed revolve)
    k = 7
    outer = [(xt - (xt * i / k), rt + (r_exit - rt) * (i / k) ** 1.6) for i in range(k + 1)]
    inner = [(x, max(rt - t, r - t)) for (x, r) in reversed(outer)]
    lip = [(-t * 0.6, r_exit + t * 0.9), (-t * 0.6, r_exit - t * 0.4)]
    prof = outer + lip + inner[1:]
    p.add('bell', 'body', 'steel', revolve(prof, seg, closed=True))
    # ember lining just inside the inner wall, brightest at the throat
    lin = [(x, max(0.01, r - t * 1.3)) for (x, r) in reversed(outer)][: k - 1]
    p.add('lining', 'body', 'ember', revolve(lin, seg))
    p.add('throat_glow', 'body', 'glow', revolve([(xt - t * 2, 0.001), (xt - t * 2, rt - t * 1.2)], seg))
    # the inner cone (plug), from the throat aft to 55 percent of the bell
    p.add('cone', 'body', 'dark', revolve([(xt - t, rt * 0.62), (xt * 0.45, rt * 0.34), (xt * 0.32, 0.001)], 16))
    # cooling rings on the bell
    for i in range(rings):
        f = (i + 1) / (rings + 1)
        x = xt * (1 - f); r = rt + (r_exit - rt) * f ** 1.6
        p.add('cool%d' % i, 'body', 'iron', ring_band(x, r + t * 0.3, max(0.04, r_exit * 0.08), max(0.03, r_exit * 0.07), seg))
    # throat neck and the housing
    neck = [(xt - t, rt + t * 0.5), (xt + r_exit * 0.12, rt + t * 0.5), (xt + r_exit * 0.28, br * 0.86), (xt + r_exit * 0.34, br)]
    xf = xt + body_len
    house = neck + [(xf - br * 0.25, br), (xf - br * 0.12, br * 0.93)]
    if nose == 'dome':
        house += [(xf - br * 0.02, br * 0.72), (xf + br * 0.08, br * 0.42), (xf + br * 0.12, 0.001)]
    else:
        house += [(xf, br * 0.9), (xf, 0.001)]
    p.add('housing', 'mount', 'soot', revolve(house, seg, cap0=True))
    # housing bands and the mount collar (a heavier band at the front)
    nb = max(1, int(body_len / (br * 0.9)))
    for i in range(nb):
        x = xt + r_exit * 0.34 + (body_len - r_exit * 0.34 - br * 0.3) * (i + 0.5) / nb
        p.add('band%d' % i, 'mount', 'iron', ring_band(x, br, max(0.05, br * 0.12), max(0.03, br * 0.06), seg))
    p.add('collar', 'mount', 'iron', ring_band(xf - br * 0.35, br, max(0.08, br * 0.22), max(0.05, br * 0.1), seg))
    # gimbal struts from the housing to the bell's second ring
    for i in range(struts):
        a = 2 * math.pi * (i + 0.5) / struts
        c, s = math.cos(a), math.sin(a)
        f = 2 / (rings + 1); x1 = xt * (1 - f); r1 = rt + (r_exit - rt) * f ** 1.6 + t
        a0 = Vector((xt + r_exit * 0.45, br * 0.97 * c, br * 0.97 * s)); a1 = Vector((x1, r1 * c, r1 * s))
        p.add('strut%d' % i, 'mount', 'steel', rod(a0, a1, max(0.025, r_exit * 0.05), 8))  # gimbal struts belong to the mount
    p.fit = dict(exit=P((0, 0, 0)), axis=D((-1, 0, 0)), radius=r_exit + t, front=P((xf, 0, 0)), body_r=br,
                 shape='circle', width=2.0 * r_exit, height=2.0 * r_exit, aspect=1.0,
                 recess=bl * 0.46, inner_r=rt)
    return p


def rod(a, b, r, n=8, r1=None):
    a, b = Vector(a), Vector(b); d = b - a; L = d.length
    M = frame(a, d, d.orthogonal())
    return moved(revolve([(0, r), (L, r if r1 is None else r1)], n, cap0=True, cap1=True), M)


def _rivet_stud(a, b, r):
    """Watertight 4-sided domed rivet/bolt stud from a to b (5 verts, 6 tris vs rod(..., 6)'s 24 tris).

    Replaces over-subdivided 6-sided capped cylinders on sub-pixel rivets and bolt heads while
    keeping a closed solid for outward normal recalculation and crisp specular bevel facets.
    """
    a, b = Vector(a), Vector(b); d = b - a
    if d.length < 1e-9:
        return [], []
    n = d.normalized()
    u = n.orthogonal().normalized() * r
    v = n.cross(u).normalized() * r
    V = [tuple(a - u), tuple(a - v), tuple(a + u), tuple(a + v), tuple(b)]
    F = [(0, 1, 4), (1, 2, 4), (2, 3, 4), (3, 0, 4), (3, 2, 1, 0)]
    return V, F


# ---------------------------------------------------------------------------------------------------- guns
def barrel(L, cal, brake=True, sleeve=0.32, seg=14):
    """one barrel along +X from x=0 (the breech face of the mantlet): a recoil sleeve, a taper, a muzzle brake, a dark bore"""
    p = Part('barrel')
    xs = L * sleeve
    prof = [(0, cal * 1.55), (xs, cal * 1.55), (xs + cal * 0.4, cal * 1.05), (L * 0.93, cal * 0.92)]
    if brake:
        # brake: a squared block wider than the barrel, then the muzzle face ring around the bore
        prof += [(L * 0.93, cal * 0.92), (L * 0.93, cal * 1.45), (L, cal * 1.45), (L, cal * 0.62)]
    else:
        prof += [(L, cal * 1.15), (L, cal * 0.62)]
    prof += [(L - cal * 1.6, cal * 0.62)]
    p.add('tube', 'body', 'steel', revolve(prof, seg, cap0=True, cap1=False, phase=math.pi / seg))
    p.add('bore', 'body', 'dark', revolve([(L - cal * 1.6, 0.001), (L - cal * 1.6, cal * 0.63)], seg))
    if brake:
        # brake vents: two dark slots on each side of the brake block
        for s in (1, -1):
            for j in range(2):
                x0 = L * 0.93 + (L * 0.07) * (0.18 + j * 0.45); x1 = x0 + L * 0.07 * 0.28
                p.add('vent%d%d' % (j, s > 0), 'body', 'dark', block(x0, x1, cal * 0.12, cal * 0.5, 0, yo=s * cal * 1.4))
    # clamp ring at the end of the sleeve
    p.add('clamp', 'body', 'iron', ring_band(xs - cal * 0.4, cal * 1.55, cal * 0.5, cal * 0.18, seg))
    return p


def gun(barrels=2, cal=0.12, blen=2.0, size=1.0, mount='turret', pitch=0.0, variant=0, seg=20):
    """a gun mount. Origin on the hull surface at the mount centre; local +Z the mount normal; local +X the rest aim
    projected into the mount plane; the barrels then elevate by pitch about the trunnions.
    mount 'turret': a turret ring with a bolt ring, a faceted housing with a sloped glacis and a rear bustle, a mantlet on
    trunnions, a breech block behind each barrel inside a breech housing that shows through the bustle sides.
    mount 'casemate': a flank sponson: an armoured octagonal plate on the hull, a box housing standing out from it with a
    sloped face, a ball mantlet in the face, the breeches inside, barrels out of the ball.
    variant: salvage detail differs between matched pairs (a patch plate, a missing bolt ring segment, a borrowed hood)."""
    s = size
    p = Part('gun')
    W = 0.62 * s * (1 + 0.28 * (barrels - 1))   # housing width
    Lh = 0.95 * s                               # housing length
    H = 0.5 * s                                  # housing height
    if mount == 'turret':
        rr = max(W, Lh) * 0.62
        p.add('ring', 'mount', 'iron', revolve([(-0.25 * s, rr * 1.04), (0.1 * s, rr * 1.04), (0.1 * s, rr * 0.9), (0.16 * s, rr * 0.86),
                                               (0.16 * s, 0.001)], seg, cap0=True, axis='Z'))
        p.add('boltring', 'mount', 'steel', revolve([(0.0, rr * 1.04), (0.0, rr * 1.12), (0.07 * s, rr * 1.12), (0.07 * s, rr * 1.04)],
                                                    seg, closed=True, axis='Z'))
        z0 = 0.16 * s
        zc = z0 + H / 2
        # housing: octagonal sections, glacis forward, a bustle aft
        secs = [(-Lh * 0.62, octa(W * 0.42, H * 0.42, H * 0.14, 0, zc - H * 0.06)),
                (-Lh * 0.45, octa(W * 0.48, H * 0.5, H * 0.16, 0, zc)),
                (Lh * 0.18, octa(W * 0.5, H * 0.5, H * 0.18, 0, zc)),
                (Lh * 0.42, octa(W * 0.44, H * 0.3, H * 0.12, 0, zc - H * 0.2))]
        p.add('housing', 'body', 'soot', prism(secs))
        # roof hatch and a vision block, salvage plate on one variant
        p.add('hatch', 'body', 'iron', moved(revolve([(0, W * 0.16), (0.05 * s, W * 0.16), (0.05 * s, 0.001)], 12, axis='Z'),
                                              Matrix.Translation((-Lh * 0.2, W * 0.18, zc + H * 0.5))))
        p.add('vision', 'body', 'dark', block(Lh * 0.05, Lh * 0.2, W * 0.12, H * 0.06, 0, yo=-W * 0.2, zo=zc + H * 0.5))
        if variant % 2:
            p.add('patch', 'body', 'rust', block(-Lh * 0.4, -Lh * 0.05, 0.02 * s, H * 0.3, 0, yo=W * 0.5, zo=zc + H * 0.05))
        mx = Lh * 0.42; mz = zc - H * 0.06
        mantlet_r = H * 0.42
        trunnion = Vector((mx - mantlet_r * 0.3, 0, mz))
    else:
        # casemate: an armoured plate on the hull (local +Z out of the flank), a box housing standing out from it, the ball
        # in the housing's OUTER face; pitch is the train out from the hull axis (90 = straight out), so the breeches run
        # back into the housing, never into the hull
        pw = Lh * 1.3; ph = W * 1.25
        p.add('plate', 'mount', 'iron', moved(block(-0.25 * s, 0.06 * s, pw * 0.5, ph * 0.5, ph * 0.18),
                                              Matrix.Rotation(-math.pi / 2, 4, 'Y') @ Matrix.Rotation(math.pi / 2, 4, 'X')))
        z0 = 0.06 * s; zo = z0 + 0.62 * s
        sl = 0.1 * s
        hs = [(-Lh * 0.5, [(W * 0.5, z0), (W * 0.5, zo - sl), (W * 0.4, zo), (-W * 0.4, zo), (-W * 0.5, zo - sl), (-W * 0.5, z0)]),
              (Lh * 0.5, [(W * 0.5, z0), (W * 0.5, zo - sl), (W * 0.4, zo), (-W * 0.4, zo), (-W * 0.5, zo - sl), (-W * 0.5, z0)])]
        V_, F_ = prism(hs)
        # bevel the fore and aft ends: pull the outer face in
        V_ = [(x * (1 - 0.18 * max(0.0, (z - z0) / (zo - z0))), y, z) for (x, y, z) in V_]
        p.add('housing', 'body', 'soot', (V_, F_))
        if variant % 2:
            p.add('patch', 'body', 'rust', block(-Lh * 0.4, -Lh * 0.05, W * 0.3, 0.015 * s, 0, zo=zo + 0.01 * s))
        mantlet_r = 0.26 * s * (1 + 0.12 * (barrels - 1))
        trunnion = Vector((0, 0, zo - mantlet_r * 0.35))
    # the mantlet: a ball (casemate) or a curved shield on the trunnions (turret), turning with the elevation
    E = Matrix.Translation(trunnion) @ Matrix.Rotation(-math.radians(pitch), 4, 'Y')
    if mount == 'turret':
        mw = W * 0.82
        shield = revolve([(-mw / 2, mantlet_r * 0.95), (-mw / 2 + 0.03 * s, mantlet_r), (mw / 2 - 0.03 * s, mantlet_r),
                          (mw / 2, mantlet_r * 0.95)], 18, cap0=True, cap1=True)
        shield = ([(y, x, z) for (x, y, z) in shield[0]], shield[1])   # axis along local Y (the trunnion axis)
        p.add('mantlet', 'body', 'iron', moved(shield, E))
        for sgn in (1, -1):
            p.add('trunnion%d' % (sgn > 0), 'body', 'steel', moved(rod((0, sgn * mw / 2, 0), (0, sgn * (mw / 2 + 0.06 * s), 0), mantlet_r * 0.45, 12), E))
    else:
        ball = []
        k = 9
        for i in range(k + 1):
            a = -math.pi / 2 + math.pi * i / k
            ball.append((mantlet_r * math.sin(a), max(0.001, mantlet_r * math.cos(a))))
        p.add('mantlet', 'body', 'iron', moved(revolve(ball, 18), E))
        p.add('collar', 'body', 'steel', moved(ring_band(-mantlet_r * 0.35, mantlet_r * 0.9, mantlet_r * 0.35, mantlet_r * 0.18, 18), E))
    # breeches (inside the housing, the back blocks show at the bustle) and barrels from the mantlet face
    muzzles = []
    for i in range(barrels):
        off = (i - (barrels - 1) / 2) * cal * 3.6
        bx0 = mantlet_r * 0.55
        p.add('breech%d' % i, 'body', 'steel', moved(block(-mantlet_r * 1.6, -mantlet_r * 0.2, cal * 1.9, cal * 1.7, cal * 0.5, yo=off), E))
        b = barrel(blen, cal, brake=True)
        for c in b.comps:
            p.add('b%d_%s' % (i, c['name']), c['role'], c['mat'], moved((c['verts'], c['faces']), E @ Matrix.Translation((bx0, off, 0))))
        muzzles.append(P(E @ Vector((bx0 + blen, off, 0))))
    if mount == 'turret':
        # R219 (Ryan, Nov 11): turret guns turn to face their target. Everything above the ring turns about the mount
        # normal through the ring centre (role 'turn'); the ring and bolt ring stay fixed to the hull (role 'mount').
        for c in p.comps:
            if c['role'] == 'body':
                c['role'] = 'turn'
    pivot = Vector((0, 0, trunnion.z))
    p.fit = dict(pivot=P(pivot), trunnion=P(trunnion), muzzles=muzzles, reach=bx0 + blen + trunnion.x,
                 aim=D(E.to_3x3() @ Vector((1, 0, 0))), up=D((0, 0, 1)), mount=mount, radius=max(W, Lh) * 0.6)
    return p


# ---------------------------------------------------------------------------------------------------- tubes and racks
def launch_tube(r, depth, lip=0.18, hood=0.0, bands=2, grille=False, seg=24, wall=0.14):
    """a launch tube or scoop with real depth. Origin at the centre of the mouth; the tube runs back along -X to the bore floor.
    lip: a thick rolled rim (fraction of r); hood: the upper lip reaches forward further than the lower one (fraction of r),
    a cowl; grille: bars across the mouth set back a little (scoop drums). The bore is dark and deep, never a disc."""
    p = Part('tube')
    t = r * wall
    ro = r + t
    prof = [(-depth, ro), (-r * 0.25, ro), (-r * 0.12, ro + r * lip * 0.6), (0.0, ro + r * lip * 0.55), (r * 0.02, ro), (r * 0.02, r),
            (-depth * 0.92, r)]
    V, F = revolve(prof, seg, cap0=True)
    if hood:
        # pull the mouth forward on the upper half: the cowl
        V = [(x + (hood * r * max(0.0, z / ro) if x > -r * 0.3 else 0.0), y, z) for (x, y, z) in V]
    p.add('tube', 'mount', 'soot', (V, F))
    p.add('bore', 'mount', 'dark', revolve([(-depth * 0.92, 0.001), (-depth * 0.92, r * 1.001), (-depth * 0.35, r * 1.001)], seg))  # inside the tube: sinks with it
    for i in range(bands):
        x = -depth * (0.35 + 0.45 * i / max(1, bands - 1)) if bands > 1 else -depth * 0.5
        p.add('band%d' % i, 'mount', 'iron', ring_band(x, ro, r * 0.22, r * 0.08, seg))
    # R224 and R217 (issue 532: A16's front tubes measured 0.45 of the hull's triangles per square unit and 0.29 of its edge
    # features): the tube carries the hull's detail level. Rings stand inside the bore (stepped liners), a ring of bolts on
    # the lip, and armour stiffeners run along the barrel between the clamp bands.
    tr = r * 0.07
    for i, f in enumerate((0.18, 0.42, 0.68)):
        x = -depth * f
        p.add('ring%d' % i, 'mount', 'iron', revolve([(x - r * 0.06, r + 0.005), (x - r * 0.06, r - tr), (x + r * 0.06, r - tr),
                                                      (x + r * 0.06, r + 0.005)], seg, closed=True))
    nb = max(10, int(seg * 0.75))
    rb = ro + r * lip * 0.3
    for i in range(nb):
        a = 2 * math.pi * (i + 0.5) / nb
        c, sn = math.cos(a), math.sin(a)
        hx = hood * r * max(0.0, sn) if hood else 0.0
        p.add('bolt%d' % i, 'mount', 'iron', _rivet_stud((-r * 0.10 + hx, rb * c, rb * sn), (r * 0.06 + hx, rb * c, rb * sn), r * 0.045))
    for i in range(8):
        a = 2 * math.pi * (i + 0.25) / 8
        c, sn = math.cos(a), math.sin(a)
        p.add('stiff%d' % i, 'mount', 'steel', rod((-depth * 0.97, (ro + r * 0.03) * c, (ro + r * 0.03) * sn),
                                                  (-r * 0.3, (ro + r * 0.03) * c, (ro + r * 0.03) * sn), r * 0.05, 4))
    # each clamp band is bolted: a bolt head between each pair of stiffeners, standing off the band
    for i in range(bands):
        x = -depth * (0.35 + 0.45 * i / max(1, bands - 1)) if bands > 1 else -depth * 0.5
        rr = ro + r * 0.07         # the band stands r * 0.08 proud: each bolt head sits in its top face
        for j in range(8):
            a = 2 * math.pi * (j + 0.75) / 8
            c, sn = math.cos(a), math.sin(a)
            p.add('bolt_b%d_%d' % (i, j), 'mount', 'iron', _rivet_stud((x, rr * c, rr * sn), (x, (rr + r * 0.05) * c, (rr + r * 0.05) * sn), r * 0.05))
    if grille:
        n = 5
        for i in range(n):
            y = -r + 2 * r * (i + 0.5) / n
            h = math.sqrt(max(0.0, r * r - y * y))
            p.add('bar%d' % i, 'body', 'steel', block(-r * 0.3, -r * 0.2, r * 0.05, h, 0, yo=y))
        p.add('hub', 'body', 'steel', revolve([(-r * 0.32, r * 0.22), (-r * 0.18, r * 0.22), (-r * 0.18, 0.001)], 12))
    p.fit = dict(mouth=P((0, 0, 0)), axis=D((1, 0, 0)), radius=r)
    return p


def rocket_rack(rows, cols, cell=0.4, depth=1.8, yoke=True, variant=0, seg=12):
    """a box of launch cells: a welded frame with cell dividers, each cell a short tube with a rocket nose set back in its
    mouth, side cheeks on a trunnion yoke, a slewing ring underneath. Origin: the slewing ring centre on the deck; the cell
    faces point +X. Racks are big and mismatched (factions.md): variant changes the frame plates and the nose colour."""
    p = Part('rack')
    W = cols * cell + cell * 0.35; H = rows * cell + cell * 0.35
    zb = 0.35 * cell + (0.25 * cell if yoke else 0)          # box underside
    zc = zb + H / 2
    # the box, slightly tapered to the back
    p.add('box', 'body', 'soot', prism([(-depth, octa(W * 0.47, H * 0.47, cell * 0.12, 0, zc)),
                                        (-cell * 0.2, octa(W * 0.5, H * 0.5, cell * 0.1, 0, zc))]))
    # front frame: outer bars and dividers, standing proud of the cell faces
    fx0, fx1 = -cell * 0.2, cell * 0.08
    bar = cell * 0.09
    p.add('frame_t', 'body', 'iron', block(fx0, fx1, W / 2, bar, 0, zo=zc + H / 2 - bar))
    p.add('frame_b', 'body', 'iron', block(fx0, fx1, W / 2, bar, 0, zo=zc - H / 2 + bar))
    p.add('frame_l', 'body', 'iron', block(fx0, fx1, bar, H / 2, 0, yo=W / 2 - bar, zo=zc))
    p.add('frame_r', 'body', 'iron', block(fx0, fx1, bar, H / 2, 0, yo=-W / 2 + bar, zo=zc))
    for c in range(1, cols):
        y = -cols * cell / 2 + c * cell
        p.add('div_v%d' % c, 'body', 'steel', block(fx0, fx1 - 0.02 * cell, bar * 0.45, H / 2 - bar, 0, yo=y, zo=zc))
    for r_ in range(1, rows):
        z = zc - rows * cell / 2 + r_ * cell
        p.add('div_h%d' % r_, 'body', 'steel', block(fx0, fx1 - 0.02 * cell, W / 2 - bar, bar * 0.45, 0, zo=z))
    exits = []
    nose_mat = 'warhead' if variant % 2 == 0 else 'brass'
    for r_ in range(rows):
        for c in range(cols):
            y = -cols * cell / 2 + (c + 0.5) * cell
            z = zc - rows * cell / 2 + (r_ + 0.5) * cell
            M = Matrix.Translation((0, y, z))
            rt = cell * 0.36
            # cell tube: lip ring and a dark bore going back, a rocket nose set back inside
            p.add('cell%d%d' % (r_, c), 'body', 'steel', moved(revolve([(-cell * 0.25, rt * 1.18), (0.0, rt * 1.18), (0.0, rt), (-depth * 0.6, rt)],
                                                                         seg), M))
            p.add('bore%d%d' % (r_, c), 'body', 'dark', moved(revolve([(-depth * 0.6, 0.001), (-depth * 0.6, rt), (-cell * 0.35, rt * 1.002)], seg), M))
            p.add('nose%d%d' % (r_, c), 'body', nose_mat, moved(revolve([(-cell * 0.55, rt * 0.82), (-cell * 0.42, rt * 0.8), (-cell * 0.2, rt * 0.45),
                                                                        (-cell * 0.12, 0.001)], seg, cap0=True), M))
            exits.append(dict(pos=P((cell * 0.08, y, z)), axis=D((1, 0, 0)), radius=rt))
    # side cheeks with lightening holes (dark discs), the trunnion yoke and the slewing ring
    for sgn in (1, -1):
        p.add('cheek%d' % (sgn > 0), 'body', 'iron', block(-depth * 0.85, -cell * 0.3, cell * 0.06, H * 0.42, cell * 0.08, yo=sgn * (W / 2 + cell * 0.06), zo=zc))
        p.add('hole%d' % (sgn > 0), 'body', 'dark', moved(revolve([(0, 0.001), (0, cell * 0.28)], 12),
                                                         Matrix.Translation((-depth * 0.5, sgn * (W / 2 + cell * 0.125), zc)) @ Matrix.Rotation(sgn * math.pi / 2, 4, 'Z')))
    if yoke:
        rr = min(W, depth) * 0.42
        p.add('yoke', 'mount', 'steel', block(-depth * 0.75, -depth * 0.2, W * 0.35, (zb + 0.05 * cell) / 2, cell * 0.08, zo=(zb + 0.05 * cell) / 2 - 0.02 * cell))
        p.add('ring', 'mount', 'iron', moved(revolve([(-0.2 * cell, rr), (0.25 * cell, rr), (0.25 * cell, 0.001)], 20, axis='Z', cap0=True),
                                             Matrix.Translation((-depth * 0.48, 0, 0))))
    if variant % 2:
        p.add('salvage', 'body', 'rust', block(-depth * 0.7, -depth * 0.3, W * 0.3, 0.03 * cell, 0, zo=zc + H / 2 + 0.02 * cell))
    p.fit = dict(exits=exits, box=dict(x=(-depth, cell * 0.08), w=W, z=(zb, zb + H)))
    return p


# ---------------------------------------------------------------------------------------------------- R218: every other part type
# Ryan, Nov 11 21:34 CST (R218): "Engines and guns are the reference but we want to carry that through to the whole model."
# Each type below carries the sub-parts that make it read as that thing (ships.md 2c, RULEBOOK 5.16). SUBPARTS names them so a
# sheet can tick each inventory line: present, shaped (built by its kit type), detailed (every sub-part modelled).
# R226 (Board, Nov 12, from R186 'blown apart, never sliced'): the part kinds that are machines. A machine never
# crosses a seam (a cut gun reads as sliced): it rides whole with one piece. Every other kind is structure (plates,
# ribs, rails, hatches, vents, lamps, pipes, openings such as the launch bay) and may tear across a seam. The sheet kit
# stamps each part's objects with part_kind and machine from here; the stage 4 audit reads them (tools/recipe/audit.py).
MACHINES = ('gun', 'spinal', 'rack', 'tube', 'engine', 'thruster', 'claw', 'claw_arm', 'prong', 'antenna', 'dish', 'bow_launcher')

SUBPARTS = {
    'engine': ['housing', 'collar', 'band', 'bell', 'lining', 'throat_glow', 'cone', 'cool', 'strut'],
    'gun': ['ring|plate', 'housing', 'mantlet', 'breech', 'tube', 'clamp', 'bore', 'vent'],
    'tube': ['tube', 'bore', 'band', 'ring', 'bolt', 'stiff'],
    'rack': ['box', 'frame', 'div', 'cell', 'nose', 'bore', 'cheek', 'yoke', 'ring'],
    'dish': ['bowl', 'rib', 'feed', 'strut', 'yoke', 'post', 'base'],
    'claw': ['hinge', 'arm', 'joint', 'ram', 'finger'],
    'claw_arm': ['bracket', 'hinge', 'plate', 'pin', 'arm', 'rivet', 'ram', 'joint', 'wrist', 'finger'],
    'prong': ['knuckle', 'blade', 'spine', 'joint', 'hook'],
    'chain': ['link', 'lug'],
    'hatch': ['rim', 'door', 'seam', 'hinge'],
    'hatchbox': ['frame', 'lid', 'rib'],
    'vent': ['frame', 'slat'],
    'lamp': ['housing', 'hood', 'lens'],
    'thruster': ['block', 'nozzle'],
    'antenna': ['base', 'mast', 'whip', 'pod'],
    'pipe': ['run', 'flange'],
    'bay': ['rim', 'leaf', 'seam', 'hinge', 'ram', 'frame', 'stiff', 'rail', 'bracket', 'rivet'],
    'bow_launcher': ['plate', 'housing', 'tube', 'bore', 'band', 'nose', 'bolt'],
    'hangar': ['rim', 'tooth', 'door', 'stiff', 'rail', 'bracket', 'lrail', 'beam', 'lamp', 'inner', 'rib'],
    'hangar_open': ['rim', 'tooth', 'lrail', 'beam', 'lamp', 'inner', 'rib'],     # issue 668: a hangar mouth with no door leaves (doors=False)
    'craft': ['fuselage', 'canopy', 'wing', 'nozzle', 'glow', 'barrel', 'skid', 'patch'],
    'slit': ['frame', 'glass'],
    'plate': ['slab', 'step', 'bevel', 'rivet'],
    'patch': ['slab', 'lift', 'rivet'],
    'hull': ['bevel', 'step', 'overhang'],
    'tier': ['face', 'roof', 'opening'],
    'rib': ['rib'],
    'pylon': ['web', 'plate'],
}


def detail_ok(kind, names):
    """True when every sub-part of a kit type is among the component names (prefix match; 'a|b' means either)"""
    need = SUBPARTS.get(kind, [])
    return all(any(any(n.split('_')[-1].startswith(alt) or n.startswith(alt) for n in names) for alt in req.split('|')) for req in need)


def dish(r, depth=None, ribs=6, post=0.9, seg=24):
    """a listening dish: a base plate, a post, a yoke, a shallow bowl with a rolled rim and radial ribs behind it, a feed horn
    on three struts. Origin at the base on the deck; the bowl faces +X (tilted by the caller)."""
    p = Part('dish')
    d = depth or r * 0.32
    h = r * post
    p.add('base', 'mount', 'iron', block(-r * 0.32, r * 0.32, r * 0.3, r * 0.05, r * 0.06, zo=r * 0.05))
    p.add('post', 'body', 'steel', rod((0, 0, r * 0.06), (0, 0, h), r * 0.09, 10))
    c = Vector((r * 0.05, 0, h))
    p.add('yoke', 'body', 'steel', block(-r * 0.12, r * 0.1, r * 0.22, r * 0.08, r * 0.03, zo=h))
    # bowl: a paraboloid shell with thickness and a rolled rim
    k = 8
    outer = [(c.x + d * (i / k) ** 2 * 0 + d * (1 - (1 - i / k) ** 2) * 0, 0) for i in range(1)]
    prof = []
    for i in range(k + 1):
        rr = r * i / k
        prof.append((c.x + 0.12 * r + d * (rr / r) ** 2, max(0.001, rr)))
    rim = [(prof[-1][0] + r * 0.03, r * 1.03), (prof[-1][0] - r * 0.02, r * 1.04)]
    back = [(x - r * 0.04, rr) for (x, rr) in reversed(prof)]
    V, F = revolve(prof + rim + back, seg)
    V = [(x, y, z + h) for (x, y, z) in V]
    p.add('bowl', 'body', 'dish', (V, F))
    for i in range(ribs):
        # ribs run on the back of the bowl, following its curve, out to a rim lug
        a = 2 * math.pi * i / ribs
        e = Vector((0, math.cos(a), math.sin(a)))
        pts = [Vector((c.x + 0.12 * r + d * f * f - r * 0.07, 0, h)) + e * (r * f) for f in (0.15, 0.45, 0.75, 1.0)]
        for j, (q0, q1) in enumerate(zip(pts, pts[1:])):
            p.add('rib%d%d' % (i, j), 'body', 'steel', rod(q0, q1, r * 0.03, 6))
    tip = Vector((c.x + 0.12 * r + r * 0.75, 0, h))
    p.add('feed', 'body', 'steel', rod(tip - Vector((r * 0.12, 0, 0)), tip, r * 0.07, 10, r1=r * 0.1))
    for i in range(3):
        a = 2 * math.pi * i / 3 + 0.5
        e = Vector((0, math.cos(a), math.sin(a)))
        p.add('strut%d' % i, 'body', 'steel', rod(Vector((c.x + 0.12 * r + d * 0.7, 0, h)) + e * r * 0.82, tip - Vector((r * 0.1, 0, 0)), r * 0.018, 5))
    p.fit = dict(face=P((c.x + 0.12 * r + d, 0, h)), axis=D((1, 0, 0)), radius=r)
    return p


def _knuckle(pts, i, R, gap=0.01):
    """issue 2460 (sol round 3): the setbacks (start, end) that keep segment i's armour plate clear of its neighbours' at the
    bends. pts runs from the hinge (origin first) through every knuckle; R is the plate's reach from the arm's axis. Where two
    segments meet at angle a, anything within R of the axes sweeps R * tan(a / 2) past the knuckle."""
    def ang(j):
        if j < 1 or j + 1 >= len(pts):
            return 0.0
        u, v = pts[j] - pts[j - 1], pts[j + 1] - pts[j]
        if u.length < 1e-6 or v.length < 1e-6:
            return 0.0
        return u.angle(v)
    return (R * math.tan(min(ang(i), 2.6) / 2) + gap if i > 0 else 0.0,
            R * math.tan(min(ang(i + 1), 2.6) / 2) + gap)


def _plate_span(L, a, b, s0, s1, keep=0.2):
    """an armour plate from L*a to L*b, held back s0 from the segment's start and s1 from its end, never shorter than keep*L"""
    x0, x1 = max(L * a, s0), min(L * b, L - s1)
    if x1 - x0 < L * keep:
        m = (x0 + x1) / 2; x0, x1 = m - L * keep / 2, m + L * keep / 2
    return x0, x1


def claw(hinge_r, segs, w=0.45, fingers=3, ram=True):
    """a boarding claw or grapple. segs: points (local) from the hinge (origin) out to the wrist; the last segment ends in a
    hand of hooked fingers. Sub-parts: hinge drum with end caps, armoured arm segments (tapered, bevelled), joint drums, a
    piston ram along the first segment, hooked fingers (two or three blades curling inward)."""
    p = Part('claw')
    p.add('hinge', 'mount', 'iron', moved(revolve([(-w * 0.65, hinge_r * 0.9), (-w * 0.6, hinge_r), (w * 0.6, hinge_r), (w * 0.65, hinge_r * 0.9),
                                                   (w * 0.65, 0.001)], 16, cap0=True), Matrix.Rotation(math.pi / 2, 4, 'Z')))
    prev = Vector((0, 0, 0)); pts = [Vector(q) for q in segs]
    th = w * 0.36
    for i, q in enumerate(pts):
        d = q - prev; L = d.length
        if L < 1e-6:
            continue
        k0 = 1.0 - 0.35 * i / len(pts); k1 = 1.0 - 0.35 * (i + 1) / len(pts)
        M = frame(prev, d, (0, 1, 0) if abs(d.normalized().y) < 0.9 else (1, 0, 0))
        # arm segment: an octagonal box tapering along its length (local frame: X along the arm, Z = across, Y = sideways)
        p.add('arm%d' % i, 'body', 'steel', moved(prism([(0.0, octa(w * 0.5 * k0, th * k0, th * 0.35)), (L, octa(w * 0.5 * k1, th * k1, th * 0.3))]), M))
        s0, s1 = _knuckle([Vector((0, 0, 0))] + pts, i, math.hypot(th * k0 * 0.55 + th * 0.5, w * 0.52 * k0))
        xa, xb = _plate_span(L, 0.15, 0.8, s0, s1)
        p.add('armplate%d' % i, 'body', 'soot', moved(block(xa, xb, w * 0.52 * k1, th * 0.5, th * 0.15, zo=th * k0 * 0.55), M))
        if i < len(pts) - 1:
            p.add('joint%d' % i, 'body', 'iron', moved(revolve([(-w * 0.55, th * 1.1 * k1), (w * 0.55, th * 1.1 * k1)], 14, cap0=True, cap1=True),
                                                       Matrix.Translation(q) @ Matrix.Rotation(math.pi / 2, 4, 'Z')))
        if i == 0 and ram:
            a0 = M @ Vector((L * 0.1, 0, th * 1.6)); a1 = M @ Vector((L * 0.8, 0, th * 1.2))
            p.add('ram_cyl', 'body', 'iron', rod(a0, a0.lerp(a1, 0.55), th * 0.32, 10))
            p.add('ram_rod', 'body', 'steel', rod(a0.lerp(a1, 0.5), a1, th * 0.18, 8))
        prev = q
    # the hand: fingers from the wrist, each two blades bending inward to a hook
    d = (pts[-1] - (pts[-2] if len(pts) > 1 else Vector((0, 0, 0)))).normalized()
    side = Vector((0, 1, 0)) if abs(d.y) < 0.9 else Vector((1, 0, 0))
    out = d.cross(side).normalized()
    for f in range(fingers):
        sp = (f - (fingers - 1) / 2) * w * 0.38
        a = pts[-1] + side * sp
        b = a + d * w * 0.9 + out * w * 0.35
        c = b + d * w * 0.45 - out * w * 0.45
        for j, (u0, u1, t0, t1) in enumerate(((a, b, 0.16, 0.12), (b, c, 0.12, 0.02))):
            M = frame(u0, u1 - u0, side)
            L = (u1 - u0).length
            p.add('finger%d%d' % (f, j), 'body', 'steel', moved(prism([(0.0, octa(w * t0, w * 0.1, w * 0.03)), (L, octa(max(0.005, w * t1), w * 0.06, 0.0))]), M))
    p.fit = dict(tip=P(pts[-1] + d * w * 1.2))
    return p


def claw_arm(segs, w=0.42, hook=1.0, fork=0.45, rivets=4):
    """an articulated boarding grabber arm (R229, Ryan Nov 12 on A17: "the front claws or grabbers ... are more like 4
    independent prongs"): the concept's arms are jointed machines, not blades. Origin at the shoulder hinge (axis across
    the ship, local Y); segs: local points from the shoulder through each knuckle to the wrist. Sub-parts: a shoulder
    hinge drum between two hinge plates on a mounting bracket; armoured box segments (tapered, bevelled) with a bolted top
    plate; a knuckle at every joint (drum, side hinge plates, pin caps); a hydraulic ram (cylinder and rod) across each
    joint; a forked pincer at the wrist, two hooked fingers that curl toward hook (+1 down, -1 up) in the arm's plane."""
    p = Part('claw_arm')
    th = w * 0.36
    rh = th * 1.35
    pts = [Vector((0, 0, 0))] + [Vector(q) for q in segs]
    # shoulder: bracket behind the hinge (the mount), the hinge drum, a plate on each side with a pin cap
    p.add('bracket', 'mount', 'iron', block(-rh * 2.2, -rh * 0.2, w * 0.75, rh * 1.05, rh * 0.3))
    p.add('hinge', 'mount', 'iron', moved(revolve([(-w * 0.62, rh * 0.85), (-w * 0.58, rh), (w * 0.58, rh), (w * 0.62, rh * 0.85)], 16, cap0=True, cap1=True),
                                          Matrix.Rotation(math.pi / 2, 4, 'Z')))
    for s_ in (1, -1):
        p.add('plate_s%d' % (s_ > 0), 'mount', 'steel', block(-rh * 1.3, rh * 1.1, w * 0.06, rh * 1.25, rh * 0.25, yo=s_ * w * 0.7))
        p.add('pin_s%d' % (s_ > 0), 'mount', 'steel', rod((0, s_ * w * 0.76, 0), (0, s_ * w * 0.86, 0), rh * 0.45, 8))
    n = len(pts) - 1
    for i in range(n):
        a, b = pts[i], pts[i + 1]
        d = b - a; L = d.length
        if L < 1e-6:
            continue
        k0 = 1.0 - 0.3 * i / n; k1 = 1.0 - 0.3 * (i + 1) / n
        M = frame(a, d, (0, 0, 1) if abs(d.normalized().z) < 0.9 else (1, 0, 0))
        p.add('arm%d' % i, 'body', 'steel', moved(prism([(rh * 0.6, octa(w * 0.45 * k0, th * k0, th * 0.4)), (L - rh * 0.5, octa(w * 0.42 * k1, th * k1, th * 0.35))]), M))
        s0, s1 = _knuckle(pts, i, math.hypot(th * k0 * 0.95 + th * 0.22, w * 0.4 * k0))
        xa, xb = _plate_span(L, 0.18, 0.78, s0, s1)
        p.add('armplate%d' % i, 'body', 'soot', moved(block(xa, xb, w * 0.4 * k1, th * 0.22, th * 0.08, zo=th * k0 * 0.95), M))
        for j in range(rivets):
            x = L * (0.24 + 0.48 * j / max(1, rivets - 1))
            for s_ in (1, -1):
                p.add('rivet%d%d%d' % (i, j, s_ > 0), 'body', 'iron', moved(_rivet_stud((x, s_ * w * 0.3 * k1, th * k0 * 1.12), (x, s_ * w * 0.3 * k1, th * k0 * 1.22), th * 0.13), M))
        # the ram: a cylinder on the segment's top, its rod reaching back across the joint behind it
        r0 = M @ Vector((-rh * 0.4, 0, th * k0 * 1.9)); r1 = M @ Vector((L * 0.62, 0, th * k1 * 1.35))
        p.add('ram_cyl%d' % i, 'body', 'iron', rod(r0.lerp(r1, 0.42), r1, th * 0.36, 10))
        p.add('ram_rod%d' % i, 'body', 'steel', rod(r0, r0.lerp(r1, 0.46), th * 0.2, 8))
        p.add('ram_lug%d' % i, 'body', 'steel', moved(block(L * 0.55, L * 0.7, th * 0.3, th * 0.45, th * 0.08, zo=th * k1 * 1.05), M))
        if i < n - 1:
            rk = rh * k1
            p.add('joint%d' % i, 'body', 'iron', moved(revolve([(-w * 0.55, rk * 0.9), (-w * 0.5, rk), (w * 0.5, rk), (w * 0.55, rk * 0.9)], 14, cap0=True, cap1=True),
                                                       Matrix.Translation(b) @ Matrix.Rotation(math.pi / 2, 4, 'Z')))
            for s_ in (1, -1):
                p.add('kplate%d%d' % (i, s_ > 0), 'body', 'steel', moved(block(-rk * 1.2, rk * 1.2, w * 0.05, rk * 1.1, rk * 0.3, yo=s_ * w * 0.6), Matrix.Translation(b)))
                p.add('kpin%d%d' % (i, s_ > 0), 'body', 'steel', rod(b + Vector((0, s_ * w * 0.64, 0)), b + Vector((0, s_ * w * 0.74, 0)), rk * 0.4, 8))
    # the pincer: a wrist block and two hooked fingers forking in the arm's vertical plane
    d = (pts[-1] - pts[-2]).normalized()
    up = Vector((0, 0, 1)) - d * d.z; up = up.normalized() if up.length > 1e-6 else Vector((1, 0, 0))
    side = d.cross(up).normalized()
    Mw = frame(pts[-1], d, up)
    p.add('wrist', 'body', 'iron', moved(block(-th * 0.6, th * 0.8, w * 0.34, th * 0.95, th * 0.3), Mw))
    for f, sg in enumerate((1, -1)):
        a = pts[-1] + d * th * 0.7 + up * sg * th * 0.6
        b = a + d * w * fork * 2.0 + up * sg * w * fork * 0.55
        c = b + d * w * 0.75 - up * sg * w * 0.5 + up * (-hook) * w * 0.18
        e = c - up * sg * w * 0.32 + d * w * 0.06
        for j, (u0, u1, t0, t1) in enumerate(((a, b, 0.2, 0.16), (b, c, 0.16, 0.1), (c, e, 0.1, 0.02))):
            M = frame(u0, u1 - u0, side)
            L = (u1 - u0).length
            p.add('finger%d%d' % (f, j), 'body', 'steel', moved(prism([(0.0, octa(w * 0.16, w * t0 * 0.8, w * 0.03)), (L, octa(w * 0.12, max(0.005, w * t1 * 0.8), 0.0))]), M))
    p.fit = dict(tip=P(pts[-1] + d * w * 2.4))
    return p


def chain(pts, link=0.32, r=0.05):
    """a chain of real links between lugs (taut: nothing hangs in space). Links alternate 90 degrees."""
    p = Part('chain')
    pts = [Vector(q) for q in pts]
    k = 0
    for a, b in zip(pts, pts[1:]):
        d = b - a; L = d.length; n = max(1, int(L / (link * 0.78)))
        for i in range(n):
            c = a + d * ((i + 0.5) / n)
            up = d.orthogonal() if k % 2 == 0 else d.cross(d.orthogonal())
            M = frame(c, d, up)
            # an oval link: a closed ring of 8 rods around a stadium
            ring = []
            for j in range(10):
                t = 2 * math.pi * j / 10
                ring.append(Vector((math.cos(t) * link * 0.5, 0, math.sin(t) * link * 0.28)))
            V, F = [], []
            for j in range(10):
                vv, ff = rod(ring[j], ring[(j + 1) % 10], r, 5)
                o = len(V); V += vv; F += [tuple(x + o for x in f) for f in ff]
            p.add('link%d' % k, 'mount', 'iron', moved((V, F), M)); k += 1
    for j, q in enumerate((pts[0], pts[-1])):
        p.add('lug%d' % j, 'mount', 'steel', block(q.x - 0.18, q.x + 0.18, 0.16, 0.16, 0.05, yo=q.y, zo=q.z))
    return p


def hatch(w, h, round_=False, wheel=True):
    """a hatch on a surface (local +Z out of the surface): a raised rim, a door set a little proud with a seam around it,
    two hinge knuckles, a hand wheel on round hatches."""
    p = Part('hatch')
    if round_:
        r = w / 2
        p.add('rim', 'mount', 'iron', revolve([(-0.03, r * 1.18), (0.06, r * 1.18), (0.06, r * 1.02), (-0.03, r * 1.02)], 20, closed=True, axis='Z'))
        p.add('seam', 'body', 'dark', revolve([(0.0, r * 1.02), (0.0, r * 0.98)], 20, axis='Z'))
        p.add('door', 'body', 'steel', revolve([(0.01, r * 0.96), (0.05, r * 0.96), (0.07, r * 0.8), (0.07, 0.001)], 20, axis='Z'))
        if wheel:
            p.add('wheel', 'body', 'iron', moved(revolve([(0.0, r * 0.42), (0.02, r * 0.42), (0.02, r * 0.34), (0.0, r * 0.34)], 14, closed=True), Matrix.Translation((0, 0, 0.1)) @ Matrix.Rotation(-math.pi / 2, 4, 'Y')))
        hx = r
    else:
        p.add('rim', 'mount', 'iron', prism([(-0.03, octa(w / 2 + 0.06, h / 2 + 0.06, 0.05)), (0.05, octa(w / 2 + 0.06, h / 2 + 0.06, 0.05))]) if False else
              block(-0.03, 0.05, w / 2 + 0.07, h / 2 + 0.07, 0.06))
        p.add('seam', 'body', 'dark', block(0.05, 0.055, w / 2 + 0.01, h / 2 + 0.01, 0.04))
        p.add('door', 'body', 'steel', block(0.05, 0.1, w / 2 - 0.02, h / 2 - 0.02, 0.05, taper=0.96, ztaper=0.96))
        hx = w / 2
        # local X is out of the surface for blocks: rotate so the block axis is +Z
        for c in p.comps:
            c['verts'] = [Vector((-v.z, v.y, v.x)) for v in c['verts']]
    for s in (1, -1):
        p.add('hinge%d' % (s > 0), 'body', 'iron', rod((-hx * 0.9, s * hx * 0.45, 0.06), (-hx * 0.9, s * hx * 0.15, 0.06), 0.05, 8))
    return p


def hatchbox(w, l, h, fins=0):
    """a raised framed box on the deck: a frame block, an inset lid, side ribs; fins adds slanted armour blades on top
    (A16's armoured vent housing). Origin on the deck; +X forward."""
    p = Part('hatchbox')
    p.add('frame', 'mount', 'soot', block(-l / 2, l / 2, w / 2, h / 2, h * 0.25, zo=h / 2 - 0.05, taper=0.92, ztaper=0.9))
    p.add('lid', 'body', 'iron', block(-l * 0.38, l * 0.32, w * 0.36, 0.04, 0.03, zo=h * 0.95))
    p.add('lidseam', 'body', 'dark', block(-l * 0.4, l * 0.34, w * 0.38, 0.02, 0.02, zo=h * 0.92))
    for i in range(3):
        x = -l * 0.35 + l * 0.35 * i
        for s in (1, -1):
            p.add('rib%d%d' % (i, s > 0), 'body', 'steel', block(x - 0.04, x + 0.04, 0.035, h * 0.36, 0.0, yo=s * (w / 2 + 0.01), zo=h * 0.5))
    for i in range(fins):
        y = (i - (fins - 1) / 2) * w * 0.42
        p.add('fin%d' % i, 'body', 'soot', prism([(-l * 0.35, [(y + 0.08, h), (y - 0.08, h), (y - 0.08, h + 0.05), (y + 0.08, h + 0.05)]),
                                                  (l * 0.4, [(y + 0.08, h), (y - 0.08, h), (y - 0.08, h + h * 1.2), (y + 0.08, h + h * 1.2)])]))
    return p


def vent(w, h, slats=5, depth=0.12):
    """a louvre panel on a surface (local +Z out): a frame, slanted slats, a dark recess behind them"""
    p = Part('vent')
    fr = 0.06
    p.add('back', 'mount', 'dark', block(-0.03, 0.01, w / 2, h / 2, 0))
    for (yo, zo, hw, hh) in ((0, h / 2 - fr / 2, w / 2, fr / 2), (0, -h / 2 + fr / 2, w / 2, fr / 2), (w / 2 - fr / 2, 0, fr / 2, h / 2), (-w / 2 + fr / 2, 0, fr / 2, h / 2)):
        p.add('frame', 'mount', 'iron', block(-0.02, depth, hw, hh, 0, yo=yo, zo=zo))
    for i in range(slats):
        z = -h / 2 + fr + (h - 2 * fr) * (i + 0.5) / slats
        p.add('slat%d' % i, 'body', 'steel', prism([(depth * 0.2, [(w / 2 - fr, z - 0.02), (-w / 2 + fr, z - 0.02), (-w / 2 + fr, z + 0.02), (w / 2 - fr, z + 0.02)]),
                                                    (depth * 0.8, [(w / 2 - fr, z + (h - 2 * fr) / slats * 0.35 - 0.02), (-w / 2 + fr, z + (h - 2 * fr) / slats * 0.35 - 0.02),
                                                                   (-w / 2 + fr, z + (h - 2 * fr) / slats * 0.35 + 0.02), (w / 2 - fr, z + (h - 2 * fr) / slats * 0.35 + 0.02)])]))
    for c in p.comps:
        c['verts'] = [Vector((-v.z, v.y, v.x)) for v in c['verts']]
    return p


def lamp(r=0.09, hood=True):
    """a running light (local +Z out of the hull): a squat housing, a hood over the top, a red lens"""
    p = Part('lamp')
    p.add('housing', 'mount', 'iron', revolve([(-0.02, r * 1.5), (r * 0.7, r * 1.5), (r * 0.7, r * 1.1)], 10, axis='Z'))
    p.add('lens', 'body', 'light', revolve([(r * 0.68, r * 1.1), (r * 1.1, r * 0.7), (r * 1.25, 0.001)], 10, axis='Z'))
    if hood:
        p.add('hood', 'body', 'steel', block(r * 0.6, r * 1.5, r * 1.6, 0.012, 0.0, zo=r * 1.55))
        p.comps[-1]['verts'] = [Vector((v.x - r * 0.9, v.y, v.z)) for v in p.comps[-1]['verts']]
    return p


def thruster(r=0.35, nozzles=4):
    """an attitude thruster quad (local +Z out of the hull): a bevelled block, four small bells splayed out"""
    p = Part('thruster')
    p.add('block', 'mount', 'iron', block(-0.25 * r, 0.6 * r, r, r, r * 0.3))
    for c in p.comps:
        c['verts'] = [Vector((-v.z, v.y, v.x + 0.0)) for v in c['verts']]
    mouths = []
    mouth_dirs = []
    for i in range(nozzles):
        a = 2 * math.pi * (i + 0.5) / nozzles
        e = Vector((math.cos(a), math.sin(a), 0))
        o = e * r * 0.5 + Vector((0, 0, r * 0.6))
        d = (e * 0.5 + Vector((0, 0, 1))).normalized()
        M = frame(o, d, Vector((0, 0, 1)).cross(e) if abs(d.z) < 0.99 else Vector((1, 0, 0)))
        p.add('nozzle%d' % i, 'body', 'steel', moved(revolve([(0, r * 0.16), (r * 0.12, r * 0.14), (r * 0.42, r * 0.3), (r * 0.42, r * 0.24), (r * 0.15, r * 0.1)], 10), M))
        mouths.append(P(o + d * (r * 0.42)))
        mouth_dirs.append(D(d))
    p.fit = dict(out=D((0, 0, 1)), mouths=mouths, mouth_dirs=mouth_dirs, bore_radius=r * 0.24)
    return p


def antenna(h, whips=3, pod=True):
    """an antenna array (never a crossbar mast, R185): a base block, a short mast, whips of uneven height, a sensor pod"""
    p = Part('antenna')
    p.add('base', 'mount', 'iron', block(-0.25, 0.25, 0.22, 0.12, 0.05, zo=0.08))
    p.add('mast', 'body', 'steel', rod((0, 0, 0.15), (0, 0, h * 0.45), 0.07, 8))
    for i in range(whips):
        a = 2 * math.pi * i / whips
        o = Vector((math.cos(a) * 0.12, math.sin(a) * 0.12, h * 0.4))
        p.add('whip%d' % i, 'body', 'steel', rod(o, o + Vector((0, 0, h * (0.45 + 0.25 * ((i * 7) % 3) / 2))), 0.025, 6, r1=0.012))
    if pod:
        p.add('pod', 'body', 'iron', moved(revolve([(-0.18, 0.001), (-0.14, 0.11), (0.14, 0.11), (0.18, 0.001)], 10), Matrix.Translation((0.0, 0, h * 0.42))))
    return p


def pipe(pts, r=0.07, flanges=True):
    """a pipe run along the hull: segments, flange rings at each joint and every metre, brackets down to the hull"""
    p = Part('pipe')
    pts = [Vector(q) for q in pts]
    for i, (a, b) in enumerate(zip(pts, pts[1:])):
        p.add('run%d' % i, 'mount', 'steel', rod(a, b, r, 10))
        if flanges:
            n = max(1, int((b - a).length / 1.0))
            for j in range(n + 1):
                c = a.lerp(b, j / n); d = b - a
                p.add('flange%d_%d' % (i, j), 'mount', 'iron', rod(c - d.normalized() * 0.03, c + d.normalized() * 0.03, r * 1.5, 10))
    return p


def bay(w, l, leaves=2):
    """a ventral launch bay door (local +Z out of the hull): a raised rim, door leaves with a centre seam, hinge knuckles"""
    p = Part('bay')
    p.add('rim', 'mount', 'iron', block(-0.04, 0.08, l / 2 + 0.12, w / 2 + 0.12, 0.08))
    for i in range(leaves):
        y0 = -w / 2 + w * i / leaves + 0.03; y1 = -w / 2 + w * (i + 1) / leaves - 0.03
        p.add('leaf%d' % i, 'body', 'steel', block(0.08, 0.12, l / 2 - 0.04, (y1 - y0) / 2, 0.03, yo=(y0 + y1) / 2))
    p.add('seam', 'body', 'dark', block(0.08, 0.1, l / 2 - 0.04, 0.03, 0.0))
    for c in p.comps:
        c['verts'] = [Vector((v.y, v.z, v.x)) for v in c['verts']]
    for i in range(3):
        x = -l / 2 + l * (i + 0.5) / 3
        for s in (1, -1):
            p.add('hinge%d%d' % (i, s > 0), 'body', 'iron', rod((x - 0.2, s * w / 2, 0.12), (x + 0.2, s * w / 2, 0.12), 0.06, 8))
            # the door ram: from the rim, outboard of the hinge, to the leaf
            p.add('ram%d%d' % (i, s > 0), 'body', 'steel', rod((x + 0.28, s * (w / 2 + 0.06), 0.1), (x + 0.28, s * (w / 2 - 0.35), 0.16), 0.035, 6))
    # R224 (issue 532: A16's bay measured 0.18 of the hull's triangles per square unit): frames, rails and inner structure.
    # Each leaf is a framed panel with stiffeners across it; guide rails run the length of both sides on brackets; the rim
    # carries a row of rivets; a transverse frame closes each end of the well.
    for i in range(leaves):
        y0 = -w / 2 + w * i / leaves + 0.03; y1 = -w / 2 + w * (i + 1) / leaves - 0.03; yc = (y0 + y1) / 2; hw = (y1 - y0) / 2
        for s in (1, -1):
            p.add('frame%d%s' % (i, 'a' if s > 0 else 'b'), 'body', 'iron', block(-l / 2 + 0.06, l / 2 - 0.06, 0.05, 0.03, 0.01, yo=yc + s * (hw - 0.07), zo=0.15))
        for k in range(5):
            x = -l / 2 + l * (k + 0.5) / 5
            p.add('stiff%d%d' % (i, k), 'body', 'steel', rod((x, y0 + 0.08, 0.15), (x, y1 - 0.08, 0.15), 0.035, 4))
    for s in (1, -1):
        yr = s * (w / 2 + 0.2)
        p.add('rail%s' % ('a' if s > 0 else 'b'), 'body', 'iron', block(-l / 2 - 0.05, l / 2 + 0.05, 0.05, 0.05, 0.015, yo=yr, zo=0.14))
        for k in range(6):
            x = -l / 2 + l * (k + 0.5) / 6
            p.add('bracket%d%s' % (k, 'a' if s > 0 else 'b'), 'body', 'steel', block(x - 0.06, x + 0.06, 0.07, 0.07, 0.01, yo=yr, zo=0.06))
    for e in (1, -1):
        p.add('endframe%s' % ('a' if e > 0 else 'b'), 'body', 'iron', block(e * (l / 2 - 0.02) - 0.05, e * (l / 2 - 0.02) + 0.05, w / 2 + 0.1, 0.05, 0.015, zo=0.12))
    nr = max(8, int((l + w) / 0.25))
    for k in range(nr):
        f = (k + 0.5) / nr
        for s in (1, -1):
            for (x, y) in (((-l / 2 + l * f), s * (w / 2 + 0.07)), (s * (l / 2 + 0.07), (-w / 2 + w * f))):
                p.add('rivet%d%s%d' % (k, 'a' if s > 0 else 'b', abs(x) > l / 2), 'body', 'iron', _rivet_stud((x, y, 0.08), (x, y, 0.115), 0.025))
    # rotate so +Z is out: the block axis (X) became Z above
    return p


def slit(w, h, depth=0.08):
    """a window or vision slit in a tier face (local +Z out): a frame proud of the face and dark glass set back"""
    p = Part('slit')
    p.add('frame', 'mount', 'iron', block(-0.02, depth, w / 2 + 0.05, h / 2 + 0.05, 0.03))
    p.add('glass', 'body', 'dark', block(depth * 0.4, depth + 0.004, w / 2, h / 2, 0.0))
    for c in p.comps:
        c['verts'] = [Vector((-v.z, v.y, v.x)) for v in c['verts']]
    return p


def plate_slab(bot, nrm, t, bevel=0.42, rivets=True, lift=0.0, rr=0.035):
    """one armour plate on a hull face: bot = the four corners on the surface (world), nrm = outward normal. A slab of
    thickness t with a bold bevelled top edge (bevel as a fraction of t; lifted from 0.25 to 0.42 under issue 1684 for
    crisper physical seam relief), welded 4-sided corner studs; lift raises one corner (a torn patch).
    Returns (verts, faces) lists for the slab and the rivets."""
    bot = [Vector(q) for q in bot]; nrm = Vector(nrm)
    mid = sum(bot, Vector()) / 4
    top = []
    for i, q in enumerate(bot):
        sh = (mid - q).normalized() * min(t * bevel, (mid - q).length * 0.3)
        top.append(q + nrm * (t + (lift if i == 2 else 0.0)) + sh)
    base = [q - nrm * 0.02 for q in bot]
    V = [tuple(q) for q in base + top]
    F = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (1, 2, 6, 5), (2, 3, 7, 6), (3, 0, 4, 7)]
    RV, RF = [], []
    if rivets:
        for i, q in enumerate(top):
            c = q + (mid + nrm * t - q) * 0.16
            vv, ff = _rivet_stud(c - nrm * 0.01, c + nrm * rr * 0.85, rr)
            o = len(RV); RV += vv; RF += [tuple(x + o for x in f) for f in ff]
    return (V, F), (RV, RF)


def prong(length, width, thick, hook=0.35, joints=2, droop=0.0):
    """a jaw prong (round 3b; the Board on R217: "long flat prongs projecting forward from the lower bow like a fork,
    blades with a hooked tip"): a hinge knuckle at the root (origin, axis across the ship), a long flat blade along +X that
    tapers to a hooked tip curling inboard-down, a raised spine ridge along its top, joint knuckles along it. droop bends
    the blade down along its length (units at the tip)."""
    p = Part('prong')
    p.add('knuckle', 'mount', 'iron', moved(revolve([(-width * 0.62, thick * 1.5), (width * 0.62, thick * 1.5)], 16, cap0=True, cap1=True),
                                            Matrix.Rotation(math.pi / 2, 4, 'Z')))
    n = 6
    secs = []
    for i in range(n + 1):
        f = i / n
        x = thick * 1.2 + (length - thick * 1.2) * f
        hw = width * (0.5 - 0.22 * f)
        ht = thick * (1.0 - 0.35 * f)
        z = -droop * f * f
        secs.append((x, octa(hw, ht, ht * 0.45, 0.0, z)))
    p.add('blade', 'body', 'steel', prism(secs))
    sp = [(thick * 1.4 + (length * 0.85) * f, -droop * f * f + thick * (1.0 - 0.35 * f)) for f in (0.0, 0.5, 1.0)]
    for i, ((x0, z0), (x1, z1)) in enumerate(zip(sp, sp[1:])):
        p.add('spine%d' % i, 'body', 'soot', block(x0, x1, width * 0.12, thick * 0.35, 0.0, zo=(z0 + z1) / 2 + thick * 0.25))
    for j in range(joints):
        f = (j + 1) / (joints + 1); x = thick * 1.2 + (length - thick * 1.2) * f
        p.add('joint%d' % j, 'body', 'iron', moved(revolve([(-width * (0.55 - 0.2 * f), thick * 1.2), (width * (0.55 - 0.2 * f), thick * 1.2)], 12, cap0=True, cap1=True),
                                                   Matrix.Translation((x, 0, -droop * f * f)) @ Matrix.Rotation(math.pi / 2, 4, 'Z')))
    # the hook: two short tapering segments turning down and back at the tip
    tip = Vector((length, 0, -droop)); a = tip + Vector((hook * 0.55, 0, -hook * 0.35)); b = a + Vector((-hook * 0.2, 0, -hook * 0.5))
    for k, (u0, u1, t0, t1) in enumerate(((tip - Vector((thick, 0, 0)), a, 0.28, 0.18), (a, b, 0.18, 0.03))):
        M = frame(u0, u1 - u0, (0, 1, 0)); L = (u1 - u0).length
        p.add('hook%d' % k, 'body', 'steel', moved(prism([(0.0, octa(width * t0, thick * 0.6, thick * 0.2)), (L, octa(max(0.005, width * t1), thick * 0.4, 0.0))]), M))
    p.fit = dict(tip=P(a))
    return p


# ---------------------------------------------------------------------------------------------------- issue 633: the class family
# Three parts the Hullbreaker class family (A18 Sniffer, A19 Mauler, A20 Den; issue 633) needs and every later Hullbreaker can use.
def bow_launcher(tubes=1, r=0.14, reach=1.0, w=None, h=None, depth=0.55, variant=0, seg=18):
    """a rocket casemate set IN a bow face (Ryan, Nov 12 on the Mauler: "the two mismatched casemates sit IN the bow face"):
    an armoured plate bolted on the face, a box housing standing out of it with a sloped brow, and launch tubes coming out of
    the housing's front, each a tube with a rolled lip, clamp bands, a dark bore and a rocket nose set back inside it.
    tubes 1: one long tube reaching `reach` ahead of the housing on a brace (the long-barrelled one); tubes 3: a short fat
    cluster of three, banded together (the short and fat one). Origin on the face at the casemate centre; +X out of the face
    (the aim), +Z up, +Y left. Kind bow_launcher: a machine (R226), it rides whole with one piece."""
    p = Part('bow_launcher')
    if tubes == 1:
        offs = [(0.0, 0.0)]
    else:
        offs = [(-r * 1.08, -r * 0.62), (r * 1.08, -r * 0.62), (0.0, r * 1.25)]
    ext = max(abs(y) for y, _ in offs) + r * 1.5; ezt = max(abs(z) for _, z in offs) + r * 1.5
    hw = (w or 2 * ext) / 2; hh = (h or 2 * ezt) / 2
    pw, ph = hw + 0.08, hh + 0.08
    p.add('plate', 'mount', 'iron', block(-0.22, 0.05, pw, ph, ph * 0.22))
    # the housing: an octagonal box out of the plate, its front stepped back under a sloped brow
    p.add('housing', 'body', 'soot', prism([(0.05, octa(hw, hh, hh * 0.2)), (depth * 0.7, octa(hw, hh, hh * 0.22)),
                                            (depth, octa(hw * 0.94, hh * 0.86, hh * 0.24, 0, -hh * 0.1))]))
    p.add('housing_brow', 'body', 'iron', prism([(depth * 0.35, [(hw * 1.02, hh * 0.86), (-hw * 1.02, hh * 0.86), (-hw * 1.02, hh * 1.06), (hw * 1.02, hh * 1.06)]),
                                                 (depth * 1.05, [(hw * 0.98, hh * 0.72), (-hw * 0.98, hh * 0.72), (-hw * 0.98, hh * 0.82), (hw * 0.98, hh * 0.82)])]))
    if variant % 2:
        p.add('housing_patch', 'body', 'rust', block(depth * 0.2, depth * 0.62, 0.012, hh * 0.45, 0, yo=hw + 0.006, zo=-hh * 0.15))
    exits = []
    t = r * 0.16
    x0 = depth - r * 0.6
    L = reach if tubes == 1 else max(r * 1.6, reach)
    for i, (yo, zo) in enumerate(offs):
        M = Matrix.Translation((0, yo, zo))
        xm = depth + L
        prof = [(x0, r + t), (xm - r * 0.35, r + t), (xm - r * 0.25, r + t * 2.2), (xm, r + t * 2.0), (xm + 0.01, r), (x0 + r * 0.4, r)]
        p.add('tube%d' % i, 'body', 'steel', moved(revolve(prof, seg, closed=True), M))
        p.add('bore%d' % i, 'body', 'dark', moved(revolve([(x0 + r * 0.42, 0.001), (x0 + r * 0.42, r * 1.001), (xm - r * 1.2, r * 1.001)], seg), M))
        # the rocket set back in its tube: a warhead nose (salvaged brass on the odd variant)
        p.add('nose%d' % i, 'body', 'brass' if variant % 2 else 'warhead',
              moved(revolve([(xm - r * 1.5, r * 0.82), (xm - r * 1.0, r * 0.8), (xm - r * 0.55, r * 0.42), (xm - r * 0.45, 0.001)], seg, cap0=True), M))
        nb = 2 if L < r * 4 else 3
        for j in range(nb):
            xb = depth + (L - r * 0.6) * (j + 0.5) / nb
            p.add('band%d_%d' % (i, j), 'body', 'iron', moved(ring_band(xb, r + t, r * 0.3, r * 0.12, seg), M))
            for k in range(6):
                a = 2 * math.pi * (k + 0.5) / 6; c, sn = math.cos(a), math.sin(a); rr = r + t + r * 0.1
                p.add('bolt_b%d_%d_%d' % (i, j, k), 'body', 'iron', moved(_rivet_stud((xb, rr * c, rr * sn), (xb, (rr + r * 0.08) * c, (rr + r * 0.08) * sn), r * 0.06), M))
        exits.append(dict(pos=P((xm + 0.01, yo, zo)), axis=D((1, 0, 0)), radius=r))
    if tubes == 1:
        # the long tube's brace: a strut from the housing brow to a clamp collar two thirds out, and a blast collar at the housing
        xc = depth + L * 0.62
        p.add('band_collar', 'body', 'iron', ring_band(depth + r * 0.5, r + t, r * 0.7, r * 0.22, seg))
        p.add('housing_strut', 'body', 'steel', rod((depth * 0.95, 0, hh * 0.78), (xc, 0, r + t * 1.6), r * 0.16, 8))
    else:
        # the cluster's strap: a flat band round all three tubes
        p.add('band_strap', 'body', 'iron', block(depth + r * 0.4, depth + r * 0.9, ext - r * 0.35, ezt - r * 0.4, r * 0.3, zo=0.0))
    # a ring of bolts round the face plate
    nb = 12
    for k in range(nb):
        f = (k + 0.5) / nb; ang = 2 * math.pi * f
        y = (pw - 0.05) * max(-1.0, min(1.0, 1.4 * math.cos(ang))); z = (ph - 0.05) * max(-1.0, min(1.0, 1.4 * math.sin(ang)))
        p.add('bolt%d' % k, 'mount', 'iron', _rivet_stud((0.04, y, z), (0.08, y, z), 0.025))
    p.fit = dict(exits=exits, housing=dict(hw=hw, hh=hh, depth=depth))
    return p


def hangar_mouth(L, H, depth, slide=1, b=0.16, seed=7, doors=True):
    """the dressing of a flank hangar mouth (issue 633, the Den: "two large, uneven open hangar mouths, dark rectangles framed in
    torn plate with their armoured doors slid open"). The opening itself is the hull's own recess (the sheet leaves the flank
    blocks out over it); this part frames it and fits it out so it reads as a launch bay with depth: a heavy rim round the
    mouth with torn plate teeth on its edges, two armoured door leaves slid clear on guide rails (slide +1 forward, -1 aft),
    launch rails on the floor running in to the back wall, ceiling beams with a dim red lamp, frame ribs on the side walls and
    an inner blast door frame on the back wall (the way through to the hangar decks). Frame: origin at the mouth centre on
    the flank face; +X forward, +Y out of the flank (a port mouth; mirror for starboard), +Z up. Kind hangar: structure (an
    opening, R226), it may tear across a seam. doors=False (issue 668, a mouth in a bow face with no face beside it for the
    leaves to slide onto): no door leaves and no door rails; the rim, teeth and the fit-out inside are the same.
    R240 (Ryan, Nov 13 2026: "some sort of weird paint pattern in the opening of the carrier"): the inside reads as a dark, deep
    bay with a few warm deck lights and worn edging, nothing patterned in it. The fit-out inside is dark (rails, beams, ribs and
    the blast door frame in the dark liner's zone, so no stripes or plates catch the light in there), spaced unevenly, with no
    rail ties (their even ladder read as a pattern); three small warm deck lights (material lamp) sit at uneven depths by the
    floor's edge; only the rim and its torn teeth carry the worn iron edging."""
    import random
    rnd = random.Random(seed)
    p = Part('hangar')
    hl, hh = L / 2, H / 2
    # the rim: four bars proud of the flank, sunk a little into it
    for nm, (x0_, x1_, z0_, z1_) in (('top', (-hl - b, hl + b, hh, hh + b)), ('bot', (-hl - b, hl + b, -hh - b, -hh)),
                                    ('fore', (hl, hl + b, -hh, hh)), ('aft', (-hl - b, -hl, -hh, hh))):
        V, F = block(-0.08, 0.1, (x1_ - x0_) / 2, (z1_ - z0_) / 2, 0.025, yo=(x0_ + x1_) / 2, zo=(z0_ + z1_) / 2)
        p.add('rim_%s' % nm, 'mount', 'iron', ([(y, x, z) for (x, y, z) in V], F))
    # torn plate teeth on the rim's inner edges (ragged, uneven), each a thin slab lapping the opening
    k = 0
    for edge in ('top', 'bot'):
        x = -hl + rnd.uniform(0.05, 0.25)
        while x < hl - 0.2:
            wd = rnd.uniform(0.18, 0.42); dz = rnd.uniform(0.05, 0.16)
            z_in = hh - dz if edge == 'top' else -hh + dz
            z_out = hh + b * 0.6 if edge == 'top' else -hh - b * 0.6
            x1_ = min(hl - 0.05, x + wd)
            V = [(x, 0.1, z_out), (x1_, 0.1, z_out), (x1_ - rnd.uniform(0.0, 0.08), 0.1, z_in), (x + rnd.uniform(0.0, 0.06), 0.1, z_in + (0.03 if edge == 'top' else -0.03))]
            V = V + [(vx, 0.14, vz) for (vx, _, vz) in V]
            F = [(0, 1, 2, 3), (7, 6, 5, 4), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)]
            if edge == 'bot':
                F = [tuple(reversed(f)) for f in F]
            p.add('tooth%d' % k, 'mount', rnd.choice(['soot', 'rust', 'iron']), (V, F)); k += 1
            x = x1_ + rnd.uniform(0.04, 0.2)
    if doors:
        # the two armoured door leaves, slid clear beside the mouth on the flank (outer leaf over the inner), and their rails
        dl = hl + 0.08
        xs = hl + b + 0.04 if slide > 0 else -hl - b - 0.04 - dl
        for i, (y0_, y1_) in enumerate(((0.1, 0.2), (0.22, 0.32))):
            xa = xs + (0.12 * i if slide > 0 else -0.12 * i)
            V, F = block(y0_, y1_, dl / 2, hh + 0.04, 0.03, yo=xa + dl / 2, zo=0.0)
            p.add('door%d' % i, 'mount', 'soot' if i else 'soot2', ([(y, x, z) for (x, y, z) in V], F))
            for j in range(4):
                xj = xa + dl * (j + 0.5) / 4
                V, F = block(y1_, y1_ + 0.05, 0.035, hh * 0.9, 0.0, yo=xj, zo=0.0)
                p.add('stiff%d_%d' % (i, j), 'mount', 'iron', ([(y, x, z) for (x, y, z) in V], F))
            if i == 1:
                # the outer leaf is scrap too (issue 633 round 2: a door leaf read as one big smooth face): patch plates of mixed
                # size and colour bolted over it between the stiffeners, at the hull's plate size
                zz = -hh
                while zz < hh - 0.12:
                    zh = min(hh - zz, rnd.uniform(0.28, 0.6)); xx = xa + 0.06
                    while xx < xa + dl - 0.15:
                        xw = min(xa + dl - xx, rnd.uniform(0.3, 0.75))
                        if rnd.random() < 0.8:
                            V, F = block(y1_, y1_ + rnd.uniform(0.025, 0.06), xw / 2 - 0.03, zh / 2 - 0.03, 0.01, yo=xx + xw / 2, zo=zz + zh / 2)
                            p.add('dplate%d_%d_%d' % (i, int(xx * 100), int(zz * 100)), 'mount', rnd.choice(['soot', 'iron', 'rust', 'soot2', 'pale']),
                                  ([(y, x, z) for (x, y, z) in V], F))
                        xx += xw
                    zz += zh
        xr0 = min(-hl - b, xs) - 0.05; xr1 = max(hl + b, xs + dl + 0.15) + 0.05
        for sg in (1, -1):
            zr = sg * (hh + b + 0.07)
            V, F = block(-0.02, 0.36, (xr1 - xr0) / 2, 0.05, 0.015, yo=(xr0 + xr1) / 2, zo=zr)
            p.add('rail_%d' % (sg > 0), 'mount', 'iron', ([(y, x, z) for (x, y, z) in V], F))
            for j in range(6):
                xj = xr0 + (xr1 - xr0) * (j + 0.5) / 6
                V, F = block(-0.05, 0.3, 0.05, 0.07, 0.01, yo=xj, zo=zr - sg * 0.06)
                p.add('bracket_%d_%d' % (sg > 0, j), 'mount', 'steel', ([(y, x, z) for (x, y, z) in V], F))
    # inside the mouth (R240): dark launch rails on the floor, dark ceiling beams and side wall ribs at uneven spacing, the dark
    # inner blast door frame, and three small warm deck lights at uneven depths by the floor's edge; no ties, no stripes
    for i, xl in enumerate((-hl * rnd.uniform(0.38, 0.5), hl * rnd.uniform(0.4, 0.52))):
        p.add('lrail%d' % i, 'mount', 'dark', block(-depth + 0.05, 0.02, 0.045, 0.04, 0.01, yo=xl, zo=-hh + 0.04))
        p.comps[-1]['verts'] = [Vector((v.y, v.x, v.z)) for v in p.comps[-1]['verts']]
    for j, xb in enumerate((-hl * rnd.uniform(0.6, 0.78), hl * rnd.uniform(-0.12, 0.12), hl * rnd.uniform(0.55, 0.75))):
        V, F = block(-depth + 0.05, 0.0, 0.07, 0.08, 0.02, yo=xb, zo=hh - 0.08)
        p.add('beam%d' % j, 'mount', 'dark', ([(y, x, z) for (x, y, z) in V], F))
    for j, (xs_, ys_) in enumerate(((-1, rnd.uniform(0.12, 0.2)), (1, rnd.uniform(0.38, 0.5)), (-1, rnd.uniform(0.7, 0.8)))):
        xl_ = xs_ * (hl - 0.07)
        p.add('lamp%d' % j, 'mount', 'lamp', block(xl_ - 0.025, xl_ + 0.025, 0.05, 0.018, 0.0, yo=-depth * ys_, zo=-hh + 0.03))
    for sg in (1, -1):
        y_ = -rnd.uniform(0.18, 0.4) * depth
        for j in range(3):
            V, F = block(-0.04, 0.06, 0.05, hh - 0.05, 0.01, yo=y_, zo=0.0)
            p.add('rib_%d_%d' % (sg > 0, j), 'mount', 'dark', ([(sg * (hl - x), y, z) for (x, y, z) in V], F if sg > 0 else [tuple(reversed(f)) for f in F]))
            y_ -= rnd.uniform(0.22, 0.36) * depth
            if y_ < -depth + 0.15: break
    fw, fh = hl * 0.62, hh * 0.72
    for nm, (a0, a1, c0, c1) in (('top', (-fw, fw, fh - 0.1, fh)), ('bot', (-fw, fw, -hh, -hh + 0.1)), ('l', (-fw, -fw + 0.1, -hh, fh)), ('r', (fw - 0.1, fw, -hh, fh))):
        V, F = block(-depth - 0.04, -depth + 0.08, (a1 - a0) / 2, (c1 - c0) / 2, 0.01, yo=(a0 + a1) / 2, zo=(c0 + c1) / 2)
        p.add('inner_%s' % nm, 'mount', 'dark', ([(y, x, z) for (x, y, z) in V], F))
    V, F = block(-depth - 0.02, -depth + 0.03, fw - 0.1, (fh + hh - 0.1) / 2, 0.0, zo=(fh - 0.1 - hh + 0.1) / 2)
    p.add('inner_gap', 'mount', 'dark', ([(y, x, z) for (x, y, z) in V], F))
    p.fit = dict(mouth=P((0, 0, 0)), axis=D((0, 1, 0)), L=L, H=H, depth=depth)
    if not doors:
        p.type = 'hangar_open'     # its own subpart list for the inventory's detail test (no door leaves, no door rails)
    return p


def craft(L=1.6, variant=0, seg=10):
    """a cobbled Hullbreaker fighter (issue 633, the Den: "a cobbled fighter noses out of the forward mouth"; the game's squadron
    is 1.6 long): an octagonal fuselage tapering to the nose, a dark canopy, two mismatched stub wings (one a salvaged plate in
    another colour), a pair of small engine nozzles with a dim glow, two short nose guns, landing skids, a patch plate.
    Origin on the floor under the craft's middle; +X the nose, +Z up. Kind craft: a parked craft, not one of the ship's machines."""
    p = Part('craft')
    s = L / 1.6
    zc = 0.2 * s
    p.add('fuselage', 'body', 'soot', prism([(-0.8 * s, octa(0.12 * s, 0.09 * s, 0.04 * s, 0, zc)), (-0.5 * s, octa(0.17 * s, 0.13 * s, 0.05 * s, 0, zc)),
                                             (0.25 * s, octa(0.16 * s, 0.12 * s, 0.05 * s, 0, zc)), (0.8 * s, octa(0.05 * s, 0.04 * s, 0.015 * s, 0, zc - 0.02 * s))]))
    p.add('canopy', 'body', 'dark', prism([(0.05 * s, octa(0.08 * s, 0.03 * s, 0.015 * s, 0, zc + 0.12 * s)), (0.38 * s, octa(0.05 * s, 0.02 * s, 0.01 * s, 0, zc + 0.1 * s))]))
    for sg, span, m in ((1, 0.62, 'iron'), (-1, 0.5, 'rust' if variant % 2 == 0 else 'pale')):
        V = [(-0.45 * s, sg * 0.14 * s, zc - 0.02 * s), (0.1 * s, sg * 0.14 * s, zc - 0.02 * s), (-0.25 * s, sg * span * s, zc - 0.05 * s), (-0.48 * s, sg * span * s, zc - 0.05 * s)]
        V = V + [(x, y, z + 0.035 * s) for (x, y, z) in V]
        F = [(0, 1, 2, 3), (7, 6, 5, 4), (0, 4, 5, 1), (1, 5, 6, 2), (2, 6, 7, 3), (3, 7, 4, 0)]
        if sg < 0:
            F = [tuple(reversed(f)) for f in F]
        p.add('wing%d' % (sg > 0), 'body', m, (V, F))
    for i, sg in enumerate((1, -1)):
        M = Matrix.Translation((-0.8 * s, sg * 0.07 * s, zc))
        p.add('nozzle%d' % i, 'body', 'steel', moved(revolve([(0.0, 0.045 * s), (-0.08 * s, 0.06 * s), (-0.08 * s, 0.045 * s), (0.0, 0.03 * s)], seg, closed=True), M))
        p.add('glow%d' % i, 'body', 'ember', moved(revolve([(-0.02 * s, 0.001), (-0.02 * s, 0.035 * s)], seg), M))
        p.add('barrel%d' % i, 'body', 'steel', rod((0.3 * s, sg * 0.1 * s, zc - 0.07 * s), (0.72 * s, sg * 0.1 * s, zc - 0.07 * s), 0.018 * s, 6))
    for i, xk in enumerate((-0.4 * s, 0.25 * s)):
        p.add('skid%d' % i, 'mount', 'iron', block(xk - 0.04 * s, xk + 0.04 * s, 0.12 * s, 0.05 * s, 0.01 * s, zo=0.05 * s))
        p.add('skid_leg%d' % i, 'mount', 'steel', block(xk - 0.025 * s, xk + 0.025 * s, 0.03 * s, 0.07 * s, 0.0, zo=0.13 * s))
    p.add('patch', 'body', 'rust' if variant % 2 else 'pale', block(-0.4 * s, -0.15 * s, 0.13 * s, 0.01 * s, 0.0, zo=zc + 0.13 * s))
    p.fit = dict(nose=P((0.8 * s, 0, zc)), axis=D((1, 0, 0)))
    return p
