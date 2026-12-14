"""GA1, the Glasswright aperture (data.js i_carrier, Carrier). Issue 1415, Ryan's Nov 16 pick V1
(contrib/muse/design/glasswright_family_2026_11/carrier.md): the CD5 leaf scaled up to carrier size, one dominant axis, the
hangar carried as two lens bays grown into the flanks with clear launch decks, a bow lance on the centreline (the
pulsar), a lens blister on top amidships (the turret), a soft white bloom at the stern optic.

Built in the R337 finish on the shared Glasswright kit (tools/blender/kits/ithar: parts.py, stack.py, hull.py): opaque
reflective pearl ribbons with silver edges over glowing amber, violet and green mosaic. Nothing is see-through: each hangar
lens is a shallow well in the mosaic core with a floor of seafoam stored light. Replaces the Nov 1 hull I16_11 (R368).
  python THIS_FILE review TEMP_OUT
  python THIS_FILE layout TEMP_OUT docs/ship_pipeline/build_sheets/ithar_GA1
"""
import math
from pathlib import Path
import sys

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[4]
CODE = 'ithar_GA1'
SHORT = 'GA1 Aperture'
NAME = 'Glasswright aperture GA1'
PICK = 'V1'
FACTION = 'The Glasswrights (ithar)'
CLASS = 'Carrier'
LENGTH = 16.5
GAME_SHIP = 'i_carrier'
GAME = 'data.js i_carrier (Carrier); CLS_LEN Carrier = 16.5, SHIP_K 1.6 = 26.4 on the board'
BEAUTY = 'contrib/muse/design/glasswright_family_2026_11/img/carrier_aperture_v1.webp'
SHEET = dict(version=1, round='R337 / issue 1415', date='2026-11-20', stage='blockout + paint preview')
CAMERA = dict(az=64.0, el=36.0, roll=-10.0, scale=32.0)
CLOSE = dict(daz=-8, del_=4, scale=0.42, target=(-0.06, 0.12, 0.0))
COMPARE_NOTE = ['The CD5 leaf at carrier size: pearl ribbons over glowing panels, a hangar lens in each flank.',
                'Opaque (R337): each hangar lens is a shallow well floored with stored light, silver launch guides.']
SIDE_NOTE = 'One broad leaf, about 3.2 to 1; the hangar lens sits mid-flank, the turret blister on the crown.'
INSIDE_NOTE = 'Two shaped glass decks, open annealed frames and three braided light cores, cut at all three break lines.'

XS, XB = -7.75, 6.95
W = 2.55
S = (LENGTH / 26.0) ** 0.7
BAY = dict(x=-0.6, len=6.4, hgt=1.95, depth=1.05)   # round 2 (Ryan Nov 21): deep openings, as the pick
TURRET_X = -2.6
LANCE_X = XB - 0.75


def hk(name):
    from importlib import import_module
    kits = str(ROOT / 'tools/blender/kits')
    if kits not in sys.path:
        sys.path.insert(0, kits)
    return import_module('ithar.' + name)


def width(x):
    t = min(1.0, max(0.0, (x - XS) / (XB - XS)))
    leaf = max(0.0, math.sin(math.pi * t ** 1.12)) ** 0.62
    stern = 1.20 * math.exp(-((x - XS - 1.05) / 1.05) ** 2)      # the broad stern shoulders round the big stern optic
    return 0.06 + W * leaf + stern


def height(x):
    return 0.50 * width(x) + 0.25


def flow_phase(x):
    return 0.16 * x + 0.42 * math.sin(x * 0.35)


def base_skin(x, a, inset=0.0):
    w = max(0.03, width(x) - inset)
    h = max(0.03, height(x) - inset)
    folded = math.atan2(math.sin(a), abs(math.cos(a)))
    ridge = 4 * (folded - flow_phase(x))
    flow = 1.0 + 0.12 * math.cos(ridge) + 0.03 * math.cos(2 * ridge)
    return (x, w * math.cos(a), h * math.sin(a)), flow


def bay_q(x, a):
    """the hangar lens ellipse in (x, height): 0 at its middle, 1 at its rim; and the side (+1 port, -1 starboard)"""
    side = 1 if math.cos(a) >= 0 else -1
    z = height(x) * math.sin(a)
    q = ((x - BAY['x']) / (BAY['len'] / 2)) ** 2 + (z / (BAY['hgt'] / 2)) ** 2
    return q, side


def skin(x, a, inset=0.0):
    """the CD5 leaf at carrier scale (broad poured ridges, a flatter section), with a shallow oval well in each flank for the
    hangar lens: smooth walls, a flat floor"""
    p, flow = base_skin(x, a, inset)
    q, side = bay_q(x, a)
    # The rim and floor share the same ellipse. Fade the mosaic's
    # longitudinal ridges in outside the lip, never across the opening.
    depth = min(1., max(0., (1.-q)/.12))
    dent = BAY['depth']*depth*depth*(3.-2.*depth)
    k = min(1., max(0., (q-1.05)/.68))
    flow = 1. + (flow-1.)*k*k*(3.-2.*k)
    y = p[1] * flow - side * dent * abs(math.cos(a))
    return (x, y, p[2] * flow)


def side_land(x, a):
    # Keep authored points on the original poured section. Stage 7 projects
    # those positions onto the finished, framed flank.
    (_, y, z), flow = base_skin(x, a)
    return x, y*flow, z*flow


def carrier_shell(K, hl, gw, f, clamp):
    """Twelve continuous runs from the aperture roll to the lance throat."""
    crown = hl.rolled_crown(skin)
    ease = hl._smoothstep

    class Cane(gw.Ribbon):
        def point(self, core, t, v):
            x = self.x0 + (self.x1 - self.x0)*t
            a = self.angle(x, t, v)
            face = math.sqrt(max(0., 1.-v*v))
            # Ease from the ordered lanes to twelve equal flutes around
            # the two collars. Stay outside both the core and the socket.
            aft = ease((XS+1.42-x)/1.44)
            fore = ease((x-XB+1.62)/1.56)
            ring = math.pi/2 + (self.lane-2.5)*math.pi/6
            a += aft*(ring+.254*v-a) + fore*(ring+(.245-.065*ease((x-XB+.18)/.55))*v-a)
            if self.edge_sign:
                b = (x-BAY['x'])/(.5*BAY['len'])
                if abs(b) < 1.19:
                    # A rounded continuation avoids a vertical tangent
                    # where the ellipse rolls away into the waist.
                    q = 1.045-b*b
                    z = .5*BAY['hgt']*math.sqrt(.5*(q+.09+math.hypot(q-.09,.17)))
                    arc = math.acos(z/height(x))
                    edge = math.pi/2 + (self.lane//6)*math.pi + self.edge_sign*arc
                    w = ease((1.19-abs(b))/.40)*(.5+.5*v*self.edge_sign)
                    a += w*(edge-self.angle(x, t, self.edge_sign))

            blend = 1. if self.edge_sign else ease(max(XS+1.65-x, x-XB+1.62)/.74)
            if not blend:
                return super().point(core, t, v)
            _, y, z = core(x, a)
            c, sn = math.cos(a), math.sin(a)
            h = self.lift(t, v)
            if aft:
                u = (x-XS-.70)/1.38
                dome = math.sqrt(max(0., 1.-(u/.85)**2))
                roll = min(.81, .51 + .70*(u+.93))
                # Smooth maximum of the shoulder and its casing.
                def envelope(body, shell):
                    return .5*(body + shell + math.hypot(body-shell, .085))
                y = math.copysign(envelope(abs(y),abs(c)*1.38*max(.93*dome,roll)),c)
                z = math.copysign(envelope(abs(z),abs(sn)*1.38*max(.98*dome,roll)),sn)
                h += aft*((.007+.041*face)*ease(t/.014)-.072*(1.-ease(t/.005))-h)
            if fore:
                u = ease((x-XB+.47)/.67)
                r = .495 + .045*face - .325*ease((x-XB+.15)/.55)
                y += u*(c*r-y)
                z += u*(sn*r-z)
                h *= 1.-u
            point = (x, y+c*h, z+sn*h)
            if blend < 1.:
                return super().point(core, t, v).lerp(point, blend)
            return point

    start, end = XS-.61, XB+.40
    runs = []
    for k in range(f.n):
        def half(t, k=k):
            x = start + t*(end-start)
            return f.half(k, x)*(.80+.20*ease(t/.095))*(1.-.28*ease((t-.92)/.08))

        r = Cane(start, end, f.centre(k), half,
                 lambda t, v: S*(.05+.14*math.sqrt(1.-v*v)*(.5+.5*math.sqrt(math.sin(math.pi*t)))),
                 name=f'ga1_ribbon_{k}', clamp=clamp)
        r.lane = k
        r.edge_sign = {0:-1, 5:1}.get(k % 6, 0)
        runs.append(r)
    hl.lay_ribbons(K, runs, crown, .035*S, .028*S, nu=208, nv=12,
                   inlaid_edges={r.name: (-1,1) for r in runs})


def field():
    # Six ordered lanes on each face. Both the width and the wave shrink
    # with the space left above the launch well. The two faces meet again
    # in the stern glass and the drawn lance throat.
    f = hk('hull').i8_field(XB - XS, start=.2)

    def span(x):
        # A smooth envelope around the lip avoids a corner at each end.
        return 1.34 - .866*math.exp(-((x+.96)/3.92)**2)

    def lane(k, x):
        i = k % 6
        u = (i - 2.5)/2.5
        sway = .13*math.cos(.75*(x-TURRET_X)) + .07*math.cos(1.17*(x-TURRET_X) + i*math.pi)
        return u + sway*(1.-u*u)/.96

    def centre(k):
        def angle(x):
            a = math.pi/2 + span(x)*lane(k, x)
            if k % 6 == 3:
                a += .095 * math.exp(-((x-TURRET_X)/1.35)**2)
            return a if k < 6 else a + math.pi
        return angle

    def half(k, x):
        i = k % 6
        steps = [abs(lane(k, x)-lane(k+j, x)) for j in (-1,1) if 0 <= i+j < 6]
        shoulder = math.exp(-((x-TURRET_X)/1.22)**2) if i == 2 else 0.
        return span(x)*min(.139 + .144*shoulder, (.438 + .27*shoulder)*min(steps))

    f.centre, f.half = centre, half
    return f


def in_bay(p):
    """issue 3957: a sheet point on a hangar well's floor or wall (no window lead is fitted there: it is stored light)"""
    q = ((p[0] - BAY['x']) / (BAY['len'] / 2)) ** 2 + (p[2] / (BAY['hgt'] / 2)) ** 2
    return q < 1.12 and abs(p[1]) > 0.25 * width(p[0])


# issue 3957: identity.apply_ribbons lays no lead here, and identity_selftest counts no window here
LEAD_KEEP_OUT = in_bay


def light(x, a):
    q, side = bay_q(x, a)
    if abs(math.cos(a)) < 0.3:
        return 0.0
    return max(0.0, min(1.0, (1.0 - q) / 0.35))


BAY_CLEAR = 0.16     # issue 3957: the insides stay this far inside each hangar well's floor (the shell is 0.05 of it)


def inside_w(x):
    """the insides' half width. Issue 3957 (Neon R547, Ryan Dec 14: a raw grey bulkhead and deck slab cut across the open
    port hangar): 0.66 * width (about 1.72 at the bay) stood out past the well floor at width - depth (about 1.56), so decks,
    frames and rooms showed in the bay. Across the bay, and 0.5 either side of it, they narrow to the floor less BAY_CLEAR."""
    w = 0.66 * width(x)
    half = BAY['len'] / 2 + 0.5
    d = abs(x - BAY['x'])
    if d >= half + 0.6:
        return w
    k = 1.0 if d <= half else 1.0 - (d - half) / 0.6
    k = k * k * (3 - 2 * k)
    return w + (min(w, width(x) - BAY['depth'] - BAY_CLEAR) - w) * k


def build(K):
    hl = hk('hull')
    gw = hk('parts')
    hl.material_setup(CODE, LENGTH)
    f = field()
    turret_z = max(skin(TURRET_X + 0.3 * i / 6, math.pi / 2 + 0.2 * j / 6)[2] for i in range(-6, 7) for j in range(-6, 7))
    flat = hl.optic_clamp([(TURRET_X, 0.0, 1.5)])

    def clamp(x, p, lift):
        rise = max(0., 1. - ((x - TURRET_X)/1.5)**2)**2 if p[2] > 0 else 0.
        return flat(x, p, lift) + .113*rise*math.exp(-(p[1]/.46)**2)

    core = hl.mosaic_core(K, CODE + '_mosaic_core', skin, XS, XB, f.gap_of, nu=240, nv=160, thick=0.05, seed=2, light=light)
    # The well is blown glass. Suppress cell leading on its floor and walls in
    # both the sheet and production shaders without affecting the exterior panes.
    blown = core.data.attributes.new('gw_blown', 'FLOAT', 'POINT')
    for vertex in core.data.vertices:
        if in_bay(vertex.co):
            blown.data[vertex.index].value = 1.0
    K.mass('Mosaic leaf core', core, 'opaque glowing stained-glass mosaic',
           note='The CD5 leaf at carrier size; two shallow hangar wells floored with stored light; never see-through.')
    K.mark('flowing_hull', 'hull', ['bevel', 'step', 'overhang'])
    # Close the narrow axial gap ahead of the upper deck.
    hk('rooms').end_lining(K, skin, XB - 0.55, 0.025, 160, 'bow_inner_glass')
    carrier_shell(K, hl, gw, f, clamp)
    hl.lance(K, 'L1', (LANCE_X, 0.0, 0.0), 2.05, 0.48,
             note='The bow lance: a drawn-glass waveguide grown from the bow optic on the centreline; fixed forward, F arc.',
             what='drawn-glass bow lance on the centreline / pulsar', collar=0.62)
    hl.turret_optic(K, 'O1', (TURRET_X, 0.0, turret_z + 0.30), 'turret', 'violet', s=1.35,
                    note='The Needle beam: a violet lens blister grown on the crown, 360 degrees.')
    # the hangar lenses: a pearl lip round each well, silver launch guides on the stored-light floor
    for i, side in enumerate((1, -1)):
        a_mid = 0.0 if side > 0 else math.pi
        rim = []
        for j in range(72):
            v = hl.TAU * j / 72
            x = BAY['x'] + 0.5 * BAY['len'] * math.cos(v)
            zt = 0.5 * BAY['hgt'] * math.sin(v)
            a = math.asin(max(-0.95, min(0.95, zt / height(x))))
            a = a if side > 0 else math.pi - a
            rim.append(base_skin(x, a)[0])
        floor = lambda u, w, side=side: (lambda x, zt: (x, side * (width(x) - BAY['depth']) * math.cos(math.asin(max(-0.9, min(0.9, zt / height(x))))), zt))(
            BAY['x'] + 0.45 * BAY['len'] * u, 0.45 * BAY['hgt'] * w)
        hl.lens_bay(K, 'H%d' % (i + 1), rim, floor, side, craft=0, s=1.5, hangar_index=i)
        # Each guide is an uninterrupted arc on the recessed floor. Both
        # ends climb the return into the oval, leaving the launch lane clear.
        for j, w in enumerate((-.66, -.30, .30, .66)):
            for zone, r, rise in (('gw_pearl', .045, .005), ('gw_silver', .019, .044)):
                path = []
                for n in range(161):
                    a = math.pi*n/160
                    x = BAY['x'] + .5*BAY['len']*math.cos(a)
                    z = .5*BAY['hgt']*w*math.sin(a)
                    angle = math.asin(z/height(x))
                    _, y, z = skin(x, angle if side > 0 else math.pi-angle)
                    path.append((x, y+side*rise, z))
                K._obj(f'H{i+1}_guide_{j}_{zone}', *hl.tube_mesh(path, [r]*len(path), 10),
                       zone, smooth=True, grp=f'H{i+1}', role='mount')

    hl.stern_drive(K, 'E1', (XS + 0.70, 0.0, 0.0), 1.38)
    breaks = (-5.45, -4.15, 3.05)
    breach_x = (4.6, 3.6, 1.6, -2.2, -6.0)
    hl.insides(K, inside_w, lambda x: 0.66 * height(x), XS + 1.0, XB - 0.9, breaks, breach_x,
               decks=(-0.35, 0.25), frames=10)
    hk('rooms').rooms(K, inside_w, lambda x: 0.66 * height(x), XS + 1.0, XB - 0.9, breaks, breach_x,
                      decks=(-0.35, 0.25), frames=10)      # the rooms (Ryan, Nov 23): kits/ithar/rooms.py
    K.armour('annealed outer glass', 0.05, 'actual shell thickness; layered blown glass, no armour plates')
    hl.ragged_break(K, 'B1', breaks[0], 2 * W + 2, 'ragged shatter path forward of the stern optic; the drive stays whole')
    hl.ragged_break(K, 'B2', breaks[1], 2 * W + 2, 'ragged shatter path aft of the hangar lenses, forward of the turret blister')
    hl.ragged_break(K, 'B3', breaks[2], 2 * W + 2, 'ragged shatter path forward of the hangar lenses; the bow lance stays whole')
    K.point('core', 'hp_core', (0.6, 0, 0.0))
    for i, (x, side, sec) in enumerate(((breach_x[0], 1, 'prow'), (breach_x[1], -1, 'prow'), (breach_x[2], 1, 'mid'),
                                        (breach_x[3], -1, 'mid'), (breach_x[4], 1, 'eng'))):
        # Seat the aft starboard breach above the continuous launch lip.
        angle = 0.91 if i == 3 else 0.55
        K.point('breach', 'hp_breach_%d' % i, side_land(x, angle if side > 0 else math.pi - angle),
                side='port' if side > 0 else 'stbd', section=sec)
    for i, (x, side) in enumerate(((-5.0, 1), (-5.0, -1), (4.0, 1), (4.0, -1))):
        a = 0.0 if side > 0 else math.pi
        hl.rcs_vent(K, 'hp_rcs_%d' % i, skin, x, a, 'port' if side > 0 else 'stbd', radius=0.10)
    for i, (x, side) in enumerate(((-5.0, 1), (4.0, -1))):
        a = 0.0 if side > 0 else math.pi
        K.point('board', 'hp_board_%d' % i, side_land(x + 0.8, a), side='port' if side > 0 else 'stbd')
    hk('identity').apply_ribbons(K, core, keep_out=LEAD_KEEP_OUT)
    K.colour('opaque pearl ribbons, silver edges', XB, XS, 'twelve ordered ribbons sweep stern to bow')
    K.colour('amber, violet, green mosaic panels', XB, XS, 'the core between the ribbons; glows from within')
    K.colour('seafoam stored light', BAY['x'] + BAY['len'] / 2, BAY['x'] - BAY['len'] / 2, 'the floor of each hangar lens')
    K.colour('soft white bloom', XS + 0.6, XS - 0.6, 'the big stern drive optic, no flame')
    K.change('Opaque pearl ribbons over a glowing mosaic core instead of the sketch\'s clear glass',
             'R337 (Ryan, Nov 19): the Glasswright finish is opaque reflective pearl with glowing stained-glass panels; nothing see-through.')
    K.change('Each hangar lens is a shallow well in the mosaic skin with a pearl lip and a stored-light floor, silver launch guides',
             'carrier.md: lenses grown into the skin, not cut openings or pods; opaque, so the floor is light, not a window.')
    K.change('The sketch\'s extra stern and flank lens rings are left out; one large stern optic carries the bloom',
             'Weapon match (R241): only data.js weapons show as lenses (one pulsar F, one turret T); the rings read as more guns.')
    K.change('Ribbons slide above and below each hangar lens', 'So the lens stays clear and reads as grown into the skin.')


if __name__ == '__main__':
    hk('hull').main(sys.modules[__name__])
