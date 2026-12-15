"""GP1, the Glasswright prism (data.js i_song, Cruiser). Issue 1415, Ryan's Nov 16 pick Step 3
(contrib/muse/design/glasswright_family_2026_11/cruiser.md): two parallel pane hulls side by side, joined by curved glass
bridges, stored light glowing in the cleft between them; one lens point at each bow (the two pulsars), a lens blister on top
amidships (the turret), a white bloom at each stern. Ryan likes the parallel read: the hulls are never merged.

Built in the R337 finish on the shared Glasswright kit (tools/blender/kits/ithar: parts.py, stack.py, hull.py). This hull is
the paned one of the family: since R431 (Ryan Nov 23 2026) broad flush pearl panels make the shell, as on I8_37, and the
thick lens panes show in the leaf-shaped seams between them.
Nothing is see-through. Replaces the Nov 1 hull I15_11 (R368).
  python THIS_FILE review TEMP_OUT
  python THIS_FILE layout TEMP_OUT docs/ship_pipeline/build_sheets/ithar_GP1
"""
import math
from pathlib import Path
import sys

sys.dont_write_bytecode = True
ROOT = Path(__file__).resolve().parents[4]
CODE = 'ithar_GP1'
SHORT = 'GP1 Prism'
NAME = 'Glasswright prism GP1'
PICK = 'Step 3'
FACTION = 'The Glasswrights (ithar)'
CLASS = 'Cruiser'
LENGTH = 14.5
GAME_SHIP = 'i_song'
GAME = 'data.js i_song (Cruiser); CLS_LEN Cruiser = 14.5, SHIP_K 1.6 = 23.2 on the board'
BEAUTY = 'contrib/muse/design/glasswright_family_2026_11/img/cruiser_prism_s3.webp'
SHEET = dict(version=1, round='R337 / issue 1415', date='2026-11-20', stage='blockout + paint preview')
CAMERA = dict(az=58.0, el=42.0, roll=-8.0, scale=33.0)
CLOSE = dict(daz=-12, del_=6, scale=0.45, target=(0.0, 0, 0.03))
COMPARE_NOTE = ['Two parallel pane hulls joined by two arched bridges; seafoam stored light on the inner flanks.',
                'Opaque (R337): a pearl shell of flush panels, glowing panes in the seams (R431). Lens points at both bows, blister on top.']
SIDE_NOTE = 'Two hulls, each about 6.5 to 1, side by side; the bridges arch above the cleft.'
INSIDE_NOTE = 'Each hull: two shaped glass decks, open annealed frames and three braided light cores, cut at both break lines.'

XS, XB = -6.55, 6.15          # each pod's stern and bow
YP = 1.72                     # pod centre line, port (+) and starboard (-)
R = 1.30                      # pod radius at the widest
S = (LENGTH / 26.0) ** 0.7
BRIDGES = (-2.7, 2.2)
# A bridge interior names one of these mesh enclosures via room_skin_bridge.
# The silver edges and seafoam strips under the arches are exterior fittings.
BRIDGE_ENCLOSURES = dict(zip((f'{CODE}_bridge_aft', f'{CODE}_bridge_fwd'), BRIDGES))


def hk(name):
    import importlib.util
    key = 'ithar_' + name
    if key not in sys.modules:
        spec = importlib.util.spec_from_file_location(key, ROOT / 'tools/blender/kits/ithar' / (name + '.py'))
        mod = importlib.util.module_from_spec(spec); sys.modules[key] = mod; spec.loader.exec_module(mod)
    return sys.modules[key]


def radius(x):
    t = min(1.0, max(0.0, (x - XS) / (XB - XS)))
    body = max(0.0, math.sin(math.pi * min(1.0, t * 0.78 + 0.11))) ** 0.45      # long, full, rounded at the stern
    nose = 1.0 - 0.80 * max(0.0, (t - 0.80) / 0.20) ** 1.6                        # drawn to the bow lens collar
    stern = 1.0 - 0.32 * max(0.0, (0.06 - t) / 0.06) ** 1.4
    return max(0.04, R * body * nose * stern)


def pod(side):
    def skin(x, a, inset=0.0):
        r = max(0.02, radius(x) - inset)
        return (x, side * YP + r * math.cos(a), 0.86 * r * math.sin(a))
    return skin




def field(side):
    hl = hk('hull')
    # R431 round 3 (Ryan Nov 23: the white "more detailed and wrapping", like I8_37): the Ark's own spiralling field
    return hl.i8_field(XB - XS, sign=side, start=0.15)


def light(side):
    """seafoam stored light on the pod's inner flank, facing the cleft, between the bridges"""
    def f(x, a):
        inner = max(0.0, -side * math.cos(a) - 0.55) / 0.45
        span = max(0.0, min(1.0, (x - (BRIDGES[0] - 1.2)) / 1.0, ((BRIDGES[1] + 1.2) - x) / 1.0))
        return inner ** 1.2 * span
    return f


def bridge_centre(x, y):
    u = y / YP
    return x, 0.25 + 0.72 * max(0, 1 - u * u) ** 0.8


def bridge_skins(objects, scale=1.0):
    from room_skin_check import BridgeSkin
    return {name: BridgeSkin(objects[name], lambda y, x=x: bridge_centre(x, y), scale)
            for name, x in BRIDGE_ENCLOSURES.items()}


def bridge(K, hl, x, name):
    """an arched glass bridge from pod to pod: a flattened oval tube rising over the cleft, pearl over a mosaic underside,
    a silver line along each edge"""
    pts, rads = [], []
    for i in range(41):
        u = -1 + 2 * i / 40
        y = u * YP
        _, z = bridge_centre(x, y)
        # Turn the ends into both pods instead of grazing their upper skins.
        taper = max(0., (abs(u) - .36) / .64)
        pts.append((x, y, z - .26 * taper ** 2))
    sec = lambda xx, a, i: None
    vv, ff = [], []
    n, m = len(pts), 28
    for i, p in enumerate(pts):
        u = -1 + 2 * i / 40
        wx = 0.55 + 0.25 * u * u            # flares where it grows into each pod
        tz = 0.20 + 0.10 * u * u
        for j in range(m):
            a = j * hl.TAU / m
            vv.append((p[0] + wx * math.cos(a), p[1], p[2] + tz * math.sin(a)))
    for i in range(n - 1):
        for j in range(m):
            a_, b_ = i * m + j, i * m + (j + 1) % m
            ff.append((a_, b_, b_ + m, a_ + m))
    ob = K._obj(name, vv, ff, 'gw_pearl', smooth=True)
    ob['contact_hosts'] = f'{CODE}_port_pane_hull {CODE}_stbd_pane_hull'
    ob.data.attributes.new('gw_across', 'FLOAT', 'POINT'); ob.data.attributes.new('gw_along', 'FLOAT', 'POINT')
    ob.data.attributes['gw_across'].data.foreach_set('value', [math.cos(j * hl.TAU / m) for i in range(n) for j in range(m)])
    ob.data.attributes['gw_along'].data.foreach_set('value', [i / (n - 1) for i in range(n) for j in range(m)])
    for sgn in (-1, 1):
        edge = [(p[0] + sgn * (0.56 + 0.25 * (-1 + 2 * i / 40) ** 2), p[1], p[2] + 0.02) for i, p in enumerate(pts)]
        K._obj(name + ('_silver_f' if sgn > 0 else '_silver_a'), *hl.tube_mesh(edge, [0.030 * S] * n, 6), 'gw_silver', smooth=True)
    # a row of seafoam panes under the arch, the stored light the bridge carries between the hulls
    under = [(p[0], p[1], p[2] - (0.20 + 0.10 * (-1 + 2 * i / 40) ** 2) * 0.92) for i, p in enumerate(pts)][4:-4]
    K._obj(name + '_light', *hl.tube_mesh(under, [0.09] * len(under), 10), 'gw_light', smooth=True)
    return ob


# ------------------------------------------------------------------------------------ issue 2964 run 13: the blown gather
# Ryan, Dec 6 2026 12:36 UTC: "like blown glass. It shouldn't feel glued on"; 13:06 UTC he picked Direction B, drawn cane
# (Neon 3037). Each pod is one blown body of drawn canes opening in coves onto the marbled core; the two bridges are pulled
# arches out of the pods' dorsal canes; the forward one gathers in the middle and draws up into O1's swan neck; each bow
# draws its canes together into a fluted lance with a rolled mouth for the Iris. One field, one surface, split into the named
# pieces only after it is meshed (kits/ithar/blown_body.py). The hard points, breaks, insides and rooms are unchanged.
BLOWN = True
CANES = 11                    # drawn canes round each pod
CANE_TWIST = 0.17             # radians per unit along the pod (the spiral), opposite hands on the two pods
CANE_FILL = 0.55              # cane width share: coves open on about 0.40 of each pod (Neon 3037, Muse 3043: core share 0.28 to 0.36)
CREST, COVE = 0.05, 0.12      # canes stand this proud of the old skin; coves sink this far (Muse 3043 recess band 0.08 to 0.14)
LANCE_R = 1.13 * 0.25         # the drawn lance's barrel (run 12's rolled flute radius)
MOUTH_R = 0.205               # the mouth's pocket, the Iris's seat
RAKE = 1.2                    # the mouth is cut on a bevel that faces up to the battle camera (weapons.IRIS_RAKE was 2.2)
WAIST = 1.15                  # O1's neck is cut level here, a surface of revolution round the turret's yaw axis
O1_PIVOT, O1_TIP = (2.2, 0.0, 1.36), (2.499, 0.0, 1.36)    # the sheet's turret pivot and muzzle (turret_optic, s=1.15)
NET = 0.022                   # surface net spacing in sheet units
CROWN_NET = 0.007             # O1's crown is meshed again on its own, finer, so its rolled flutes read


def gather_parts(mouth_x):
    bb = hk('blown_body')
    np = bb.np

    def canes(side):
        return bb.Canes(CANES, lambda x, s=side: s * CANE_TWIST * x, start=0.15 if side > 0 else 0.4,
                        seed=1.3 if side > 0 else 4.1, swell=0.38, fill=CANE_FILL,
                        calm=lambda x: np.maximum(bb.ease((x - (XB - 2.4)) / 2.0), 0.7 * bb.ease(((XS + 1.6) - x) / 1.4)))
    pods = [bb.Pod(side * YP, 0.0, radius, XS, XB, canes(side), (mouth_x, side * YP, 0.0, RAKE, MOUTH_R), LANCE_R,
                   lance_from=XB - 1.7, crest=CREST, cove=COVE) for side in (1, -1)]

    def arch(x0, zc, rc, sweep=0.45):
        pts = [(x0 - sweep, 1.40, 0.80), (x0 - 0.55 * sweep, 0.80, zc), (x0, 0.0, zc + 0.03), (x0 - 0.55 * sweep, -0.80, zc),
               (x0 - sweep, -1.40, 0.80)]

        def rad(t):
            u = np.abs(2 * t - 1)
            waist = 0.17
            return np.where(u > 0.5, waist + (0.34 - waist) * bb.ease((u - 0.5) / 0.5) ** 1.3,
                            waist + (rc - waist) * bb.ease((0.5 - u) / 0.5) ** 1.5)
        return bb.Polyline(bb.spline(pts, 10), rad, flat=0.62)
    aft, fwd = arch(BRIDGES[0], 0.95, 0.20), arch(BRIDGES[1], 0.92, 0.23)
    px, py, pz = O1_PIVOT
    neck = bb.Polyline([(px, py, 0.92), (px, py, 1.06), (px, py, 1.22)], lambda t: 0.115 + 0.05 * (1 - bb.ease(t / 0.7)),
                       up=(1, 0, 0))
    swan = bb.Polyline(bb.spline([(px, py, 1.14), (px - 0.02, py, 1.24), (px - 0.14, py, 1.33), (px - 0.28, py, 1.38)], 6),
                       lambda t: 0.115 - 0.01 * t, up=(1, 0, 0))
    tx, ty, tz = O1_TIP

    def barrel(P):
        x = P[:, 0]; rho = np.hypot(P[:, 1] - ty, P[:, 2] - tz); a = np.arctan2(P[:, 2] - tz, P[:, 1] - ty)
        t = np.clip((x - 1.86) / (tx - 1.86), 0, 1)
        r = 0.10 + 0.07 * np.sin(np.pi * np.clip(t * 0.85, 0, 1)) ** 0.8 + 0.015 * t
        fl = 0.24 * r * (0.5 + 0.5 * np.cos(9 * a + 2.5 * t)) ** 1.5   # R1B: the rolled flutes, turning a little to the mouth
        d = rho - (r - fl * bb.ease(t / 0.3))
        d = bb.smax(d, x - tx, 0.02)
        d = bb.smax(d, 1.86 - x, 0.10)
        bore = np.maximum(rho - 0.085, tx - 0.18 - x)
        return bb.smax(d, -bore, 0.015)

    def parts(P):
        return dict(port=pods[0].field(P), stbd=pods[1].field(P), aft=aft.eval(P)[0], fwd=bb.smin(fwd.eval(P)[0], neck.eval(P)[0], 0.12),
                    crown=bb.smin(bb.smin(swan.eval(P)[0], barrel(P), 0.07), neck.eval(P)[0], 0.05))

    def field(P):
        d = parts(P)
        body = bb.smin(np.minimum(d['port'], d['stbd']), d['aft'], 0.28)
        body = bb.smin(body, d['fwd'], 0.28)
        return np.minimum(body, d['crown'])
    def crown_field(P):
        return bb.smax(parts(P)['crown'], WAIST - P[:, 2], 0.0)
    return dict(pods=pods, aft=aft, fwd=fwd, neck=neck, swan=swan, parts=parts, field=field, crown=crown_field)


# Ryan Dec 8 16:41 UTC: the etched pearl's dashes and ripple read as pits on the drawn canes; COMBED gives every cane, bridge
# and the crown the drawn lance's smooth combed finish (gw_smooth 1 everywhere, stack.py) as in the Dir B concept
COMBED = True
# Run 14 (Neon r13e FIX FIRST): tuck the pearl/mosaic contour LIP_MARGIN into the flat cove floor past the rolled meniscus
# base so overhanging cane lip walls stay 100% pearl and narrowing coves taper flush via Pod.fuse (no SLIVER x = const wall).
LIP_MARGIN = 0.006


def marble(P, a, seed, gap, depth):
    """the molten marbled core seen in a cove (Ryan Dec 7: colours must mix and play together, never big blocks; deep
    jewel tones as run 12): amber, violet, green and blue glass swirl through each other inside every cove, drawn out a
    little along the canes; each colour runs from a smoked deep tone tucked under the pearl lip to a hot heart in the middle
    of the cove, with a fine mottle like hammered glass. depth: 0 at a cane edge, 1 in the middle of the cove."""
    bb = hk('blown_body'); np = bb.np
    st = hk('stack')
    deep = np.array([st.TONES[n][0] for n in st.PALETTE]); hot = np.array([st.TONES[n][1] for n in st.PALETTE])
    w = np.asarray(st.WEIGHTS, dtype=float); w = w / w.sum()
    m = len(st.PALETTE)
    centres = np.cumsum(w) - 0.5 * w                                 # band centres round a cycle, sized by the weights
    Q = P * np.array([0.45, 1.0, 1.0])                               # drawn out along the canes
    warp = np.stack([bb.value_noise(Q, 0.55, seed + k * 7.3) - 0.5 for k in range(3)], axis=1)
    Q2 = Q + 0.55 * warp                                             # folded currents
    n = 0.78 * bb.value_noise(Q2, 0.6, seed + 31.0) + 0.22 * bb.value_noise(Q2, 0.22, seed + 53.0)
    u = np.mod((n - 0.5) * 1.5 + 0.5 + 0.21 * gap + 0.03 * P[:, 0], 1.0)
    # smooth cyclic blend between neighbouring colours (no hard band edges)
    j = np.searchsorted(centres, u) % m
    i0 = (j - 1) % m
    c0 = centres[i0]; c1 = centres[j]
    span = np.mod(c1 - c0, 1.0); t = np.clip(np.mod(u - c0, 1.0) / np.maximum(span, 1e-6), 0, 1)
    t = (t * t * (3 - 2 * t))[:, None]
    mottle = bb.value_noise(P, 0.045, seed + 77.0)
    heart = np.clip(depth, 0, 1) ** 0.6
    # Ryan Dec 8 03:12 UTC on r13b: "too bright ... giant color blocks". The glass is smoked: the deep tones sink a third of
    # the way to smoke, the hot heart is held low, and the colour itself darkens toward each pearl lip (smoked edges).
    smoke = np.array([0.020, 0.018, 0.026])
    deep = deep + (smoke - deep) * 0.35
    glow = 0.03 + 0.26 * heart * (0.55 + 0.45 * mottle)
    g = (glow ** 1.5)[:, None]
    col = lambda k: deep[k] + (hot[k] - deep[k]) * g
    rgb = (col(i0) * (1 - t) + col(j) * t) * (0.45 + 0.55 * np.sqrt(heart))[:, None]
    return rgb, glow


def blown_build(K, hl):
    """the pods, bridges and O1 crown as one gather (see BLOWN above)"""
    import bpy
    bb = hk('blown_body')
    np = bb.np
    # The contract scales the ship by its sheet length; the lance must not reach past the sheet's own lance tips.
    front = max((o.matrix_world @ __import__('mathutils').Vector(c)).x for o in K.coll.objects if o.type == 'MESH' for c in o.bound_box)
    mouth_x = front - RAKE * (LANCE_R + 0.02) - 0.02
    G = gather_parts(mouth_x)
    verts, quads = bb.mesh_gather(G['field'], (XS - 0.6, -(YP + R + 0.5), -R - 0.2), (front + 0.1, YP + R + 0.5, 1.75), NET)
    bm = bb.to_bmesh(verts, quads)
    pods = G['pods']

    def lip_at(co):
        # Smooth unit-gradient SDF scalar for the pearl/core boundary (Pod.cane_parts + bridge roots): positive on every
        # cane crown, steep lip wall, rolled meniscus, bridge root fillet and rounded stern dome; negative strictly on
        # the flat cove floor. Cut at -LIP_MARGIN so every rolled cane lip and bridge root stays pearl and every
        # narrowing cove tapers flush into the fused canes.
        out = np.ones(len(co))
        d_br = np.minimum(G['aft'].eval(co)[0], G['fwd'].eval(co)[0])
        for pd in pods:
            on = (np.sign(co[:, 1]) == np.sign(pd.yc)) & (co[:, 0] < XB - 0.4)
            if on.any():
                d_core, d_canes = pd.cane_parts(co[on])
                d_pearl = bb.smin(d_canes, d_br[on], 0.12)
                out[on] = np.abs(d_core) - d_pearl
        return out
    bb.cut_contour(bm, lip_at, -LIP_MARGIN, layer='gw_cove')
    cove_tag = bm.faces.layers.int['gw_cove']
    crown, ring_r = bb.cut_ring(bm, O1_PIVOT[:2], WAIST, 0.42)
    rest = [f for f in bm.faces if f not in crown]
    bm.normal_update()
    bm.verts.ensure_lookup_table()
    vco = np.array([tuple(v.co) for v in bm.verts])
    vn = dict(zip(bm.verts, map(tuple, bb.field_normals(G['field'], vco, NET).tolist())))
    collar_cap = bb.cap(bm, rest, O1_PIVOT[:2], WAIST, -0.05)
    for f in collar_cap:
        for v in f.verts:
            vn.setdefault(v, (0.0, 0.0, -1.0))
    # the crown again on its own at CROWN_NET, cut flat at the waist: its rim snapped onto the collar's circle
    px, py, _ = O1_PIVOT
    cv, cq = bb.mesh_gather(G['crown'], (1.55, -0.32, WAIST - 0.03), (2.62, 0.32, 1.62), CROWN_NET)
    low = cv[:, 2] < WAIST + 0.35 * CROWN_NET
    cv[low, 2] = WAIST
    rr = np.hypot(cv[:, 0] - px, cv[:, 1] - py)
    rim = low & (rr > 0.8 * ring_r)
    cv[rim, 0] = px + (cv[rim, 0] - px) * ring_r / rr[rim]
    cv[rim, 1] = py + (cv[rim, 1] - py) * ring_r / rr[rim]
    cbm = bb.to_bmesh(cv, cq)
    cvn = dict(zip(cbm.verts, map(tuple, bb.field_normals(G['crown'], cv, CROWN_NET).tolist())))
    C = np.array([tuple(f.calc_center_median()) for f in rest])
    d = G['parts'](C)
    names = ['port', 'stbd', 'aft', 'fwd']
    own = np.argmin(np.stack([d[n] for n in names]), axis=0)
    groups = {n: [f for f, k in zip(rest, own) if names[k] == n] for n in names}
    groups['fwd'] += collar_cap
    bb.merge_crumbs(groups)
    pod_of = dict(port=G['pods'][0], stbd=G['pods'][1])

    def pocket(P, g):
        if g in pod_of:
            pod = pod_of[g]; mx, my, mz, rake, rr = pod.mouth
            cut = ((P[:, 0] - mx) + rake * (P[:, 2] - mz)) / np.sqrt(1 + rake * rake)
            return (np.hypot(P[:, 1] - my, P[:, 2] - mz) < rr + 0.004) & (cut > -pod.pocket - 0.02)   # not the squashed lance top
        if g == 'crown':
            return (np.hypot(P[:, 1] - O1_TIP[1], P[:, 2] - O1_TIP[2]) < 0.097) & (P[:, 0] > O1_TIP[0] - 0.2)
        return np.zeros(len(P), bool)

    def materials(C, g):
        slot = np.zeros(len(C), dtype=int)
        if g in pod_of:
            on_cove = np.fromiter((f[cove_tag] for f in groups[g]), dtype=bool, count=len(groups[g]))
            slot[on_cove & (C[:, 0] < XB - 0.4)] = 1      # the cove floors: the marbled core
        slot[pocket(C, g)] = 2                                   # the mouths' bores: silver lined
        return slot

    def attrs(P, g):
        n = len(P)
        across, along = np.zeros(n), np.zeros(n)
        tint = np.tile([0.6, 0.6, 0.6, 1.0], (n, 1)); glow = np.zeros(n); smooth = np.zeros(n)
        if g in pod_of:
            pod = pod_of[g]
            _, a = pod.polar(P)
            _, cover, u, k = pod.relief(P[:, 0], a)
            across, along = u, (P[:, 0] - XS) / (pod.mouth[0] - XS)
            gap, depth, _ = pod.canes.gap(P[:, 0], a)
            rgb, glow = marble(P, a, 1.0 if g == 'port' else 2.6, gap, depth)
            smooth = bb.ease((P[:, 0] - pod.lance_from + 0.15) / 0.4)    # the drawn lance: combed glass, no etch (stack.py)
            tint[:, :3] = rgb
        elif g in ('aft', 'fwd'):
            line = G[g]
            _, t, w, u = line.eval(P)
            across, along = np.arctan2(u, w) / np.pi, t
            if g == 'fwd':     # the collar under O1: strands run up the neck
                _, tn, wn, un = G['neck'].eval(P)
                wn = np.arctan2(un, wn) / np.pi
                up = P[:, 2] > 1.0
                across, along = np.where(up, wn, across), np.where(up, tn, along)
        else:
            _, t, w, u = G['swan'].eval(P)
            w = np.arctan2(u, w) / np.pi
            ang = np.arctan2(P[:, 2] - O1_TIP[2], P[:, 1] - O1_TIP[1])
            head = P[:, 0] > 1.9
            # strands run along the barrel and up the neck (across goes once round, the seam under the barrel)
            across = np.where(head, ang / np.pi, w)
            along = np.where(head, 0.5 + (P[:, 0] - 1.86) / 1.2, 0.5 * t)
        if COMBED:
            smooth = np.ones(n)
        return {'gw_across': ('FLOAT', across), 'gw_along': ('FLOAT', along), 'gw_tint': ('COLOR', tint),
                'gw_glow': ('FLOAT', glow), 'gw_blown': ('FLOAT', np.ones(n)), 'gw_smooth': ('FLOAT', smooth)}

    name_of = {
        'port': (f'{CODE}_port_pane_hull', 'gw_pearl', None, ('gw_pearl', 'gw_mosaic', 'gw_silver')),
        'stbd': (f'{CODE}_stbd_pane_hull', 'gw_pearl', None, ('gw_pearl', 'gw_mosaic', 'gw_silver')),
        'aft': (f'{CODE}_bridge_aft', 'gw_pearl', None, ('gw_pearl',)),
        'fwd': (f'{CODE}_bridge_fwd', 'gw_pearl', None, ('gw_pearl',)),
        'crown': (f'{CODE}_O1_crown', 'gw_pearl', 'O1_crown', ('gw_pearl', 'gw_pearl', 'gw_silver')),
    }
    made = bb.objects_from(K, {k: v for k, v in name_of.items() if k != 'crown'}, groups, bm, materials, attrs, vn)
    made.update(bb.objects_from(K, {'crown': name_of['crown']}, {'crown': list(cbm.faces)}, cbm, materials, attrs, cvn))
    bm.free(); cbm.free()
    stack = hk('stack')
    for g in ('port', 'stbd'):
        ob, normals = made[g]
        n = len(ob.data.vertices)
        slots = [p.material_index for p in ob.data.polygons]
        # R421/R427 (issue 1743): the panes' back is the smoked inner lining
        hl.thick_shell(ob, 0.04, centre=False, back=hl.mat_of('gw_smoke'))
        for p, k in zip(ob.data.polygons, slots):      # thick_shell keeps the material list, not each face's slot
            p.material_index = k
        bb.set_normals(ob, normals, n)
        # Room placement reads the pod's inner wall along section rays. The split pod is open where a bridge draws out of
        # it, so the rooms read a closed copy of the pod's own glass (coarser, the same field), made and dropped here.
        pd = pod_of[g]
        side = 1 if g == 'port' else -1
        v2, q2 = bb.mesh_gather(pd.field, (XS - 0.6, side * YP - R - 0.4, -R - 0.3), (front + 0.1, side * YP + R + 0.4, R + 0.3), 0.05)
        tmp = K._obj(f'{CODE}_{g}_room_wall', v2.tolist(), q2.tolist(), 'gw_smoke', recalc_normals=False)
        hl.thick_shell(tmp, 0.04, centre=False)
        hk('rooms').register_skin(K, tmp, pod(side))
        bpy.data.objects.remove(tmp, do_unlink=True)
    for g in ('aft', 'fwd'):
        ob, normals = made[g]
        ob['contact_hosts'] = f'{CODE}_port_pane_hull {CODE}_stbd_pane_hull'
        bb.set_normals(ob, normals)
    crown, normals = made['crown']
    bb.set_normals(crown, normals)
    crown['contact_hosts'] = f'{CODE}_bridge_fwd'
    crown['gw_waist'] = [O1_PIVOT[0], O1_PIVOT[1], WAIST, ring_r]
    K.gw_blown = True
    K.gw_mouths = {('L1' if p.yc > 0 else 'L2'): list(p.mouth) + [MOUTH_R] for p in G['pods']}
    return made


def build(K):
    hl = hk('hull')
    gw = hk('parts')
    hl.material_setup(CODE, LENGTH)
    for side, tag in ((1, 'port'), (-1, 'stbd')):
        if not BLOWN:
            skin = pod(side)
            f = field(side)
            core = hl.mosaic_core(K, '%s_%s_pane_hull' % (CODE, tag), skin, XS, XB, f.gap_of, nu=180, nv=120, thick=0.04,
                                  seed=5 if side > 0 else 8)   # R431: no seafoam wash on the inner flank (Ryan Nov 23: it read washed-out white)
            # R431 (Ryan Nov 23): the I8_37 shell from the kit, twelve fine pillowed ribbons that spiral round each pod.
            hl.i8_shell(K, skin, f, XS + 0.15, XB - 0.30, tag, scale=R / 2.6, leaves=12, seed=3 if side > 0 else 7, width=1.6)
        hl.lance(K, 'L%d' % (1 if side > 0 else 2), (XB - 0.22, side * YP, 0.0), 1.55, 0.36,
                 note='One pulsar lance per hull: a grown lens point at the bow on the hull\'s own axis; fixed forward, F arc.',
                 what='grown lens point at the %s bow / pulsar' % tag)
        hl.stern_drive(K, 'E%d' % (1 if side > 0 else 2), (XS + 0.38, side * YP, 0.0), 0.62)
    if BLOWN:
        made = blown_build(K, hl)
        for side, tag in ((1, 'port'), (-1, 'stbd')):
            K.mass('%s pane hull' % tag.capitalize(), made[tag][0], 'one blown gather of drawn pearl canes over a marbled core',
                   note='One of the two parallel hulls, blown as one piece: drawn canes spiral to the bow and close into its lance, '
                        'opening in coves onto molten marbled glass (issue 2964 run 13, Direction B).')
    K.mark('flowing_hull', 'hull', ['bevel', 'step', 'overhang'])
    for i, (name, x) in enumerate(BRIDGE_ENCLOSURES.items()):
        b = K.coll.objects[name] if BLOWN else bridge(K, hl, x, name)
        K.mass('Arched bridge %s' % ('aft' if i == 0 else 'fwd'), b, 'pearl glass bridge between the hulls',
               note='Drawn out of both hulls\' dorsal canes' + (' and gathered up into O1\'s neck.' if i else '.') if BLOWN else
               'Grows out of both hulls; carries a row of stored light under its arch.')
    K.gw_bridges = bridge_skins(K.coll.objects)
    if BLOWN:
        # Register the original socket on the actual swan neck. A second
        # collar and blister here would occupy the same glass as the crown.
        crown = made['crown'][0]
        crown['grp'], crown['role'] = 'O1', 'mount'
        seat = hl.own_part()
        seat.fit = dict(pivot=('p', (0, 0, 0)), reach=.299, radius=.322,
                        muzzles=[('p', (.299, 0, 0))], aim=('d', (1, 0, 0)))
        K.gun('O1', O1_PIVOT, 0, cal=.09 * 1.15, blen=.299, slot='T', weapon='turret',
              part=seat, inv=['optics'], band=(0, 5, 10, 15, 20, 30),
              note='The drawn neck seats the turning hood and cut prism on the bridge.')
        hk('weapons').crown_detail(K, 'O1', K.coll.objects['O1_turret'])
        K.built[-1].update(detailed=True, subs=['grown root', 'pearl hood', 'cut stone'])
    else:
        hl.turret_optic(K, 'O1', O1_PIVOT, 'turret', 'violet', s=1.15)
    breaks = (-4.35, 4.05)
    breach_x = (4.9, 0.3, -5.1)
    for side, tag in ((1, 'port'), (-1, 'stbd')):
        hl.insides(K, lambda x: 0.70 * radius(x), lambda x: 0.60 * radius(x), XS + 0.9, XB - 0.9, breaks, breach_x,
                   decks=(-0.35, 0.25), frames=9, y0=side * YP, tag='_' + tag)
        hk('rooms').rooms(K, lambda x: 0.70 * radius(x), lambda x: 0.60 * radius(x), XS + 0.9, XB - 0.9, breaks, breach_x,
                          decks=(-0.35, 0.25), frames=9, y0=side * YP, tag='_' + tag, heart=side > 0)   # rooms (Ryan, Nov 23)
    K.armour('annealed outer glass', 0.04, 'actual shell thickness; layered blown glass, no armour plates')
    hl.ragged_break(K, 'B1', breaks[0], 2 * (YP + R) + 0.6, 'ragged shatter path through both hulls aft of the aft bridge; the stern optics stay whole')
    hl.ragged_break(K, 'B2', breaks[1], 2 * (YP + R) + 0.6, 'ragged shatter path through both hulls forward of the forward bridge; the bow lances stay whole')
    K.point('core', 'hp_core', (0.0, YP, 0.0))
    for i, (x, side, sec) in enumerate(((breach_x[0], 1, 'prow'), (breach_x[1], -1, 'mid'), (breach_x[2], 1, 'eng'))):
        K.point('breach', 'hp_breach_%d' % i, pod(side)(x, 0.35 if side > 0 else math.pi - 0.35), side='port' if side > 0 else 'stbd', section=sec)
    for i, (x, side) in enumerate(((-3.2, 1), (-3.2, -1), (3.0, 1), (3.0, -1))):
        a = 0.0 if side > 0 else math.pi
        hl.rcs_vent(K, 'hp_rcs_%d' % i, pod(side), x, a, 'port' if side > 0 else 'stbd', radius=0.085)
    for i, (x, side) in enumerate(((-3.2, 1), (3.0, -1))):
        a = 0.0 if side > 0 else math.pi
        K.point('board', 'hp_board_%d' % i, pod(side)(x - 1.0, a), side='port' if side > 0 else 'stbd')
    if BLOWN:
        hk('identity').apply(K, yp=YP, bridges=BRIDGES)
    K.colour('amber, violet, green panes', XB, XS, 'the leaf-shaped seams between the pearl panels; glows from within (R431)')
    K.colour('opaque pearl panels, silver edges', XB, XS, 'eight broad flush panels on each hull (the shell), the bridges')
    K.colour('seafoam stored light', BRIDGES[1] + 0.6, BRIDGES[0] - 0.6, 'a thin row under each bridge only (R431: the inner flanks carry the same coloured glass as the outside)')
    K.colour('soft white bloom', XS + 0.4, XS - 0.4, 'one stern drive optic per hull, no flame')
    K.change('Opaque panes and pearl instead of the sketch\'s clear glass', 'R337 (Ryan, Nov 19): nothing see-through.')
    K.change('Two arched bridges, the turret blister on the crown of the forward one',
             'The sketch\'s curved bridges; a blister on the bridge crown clears both hulls through a full turn (turret T, 360).')
    K.change('Stored light on the hulls\' inner flanks and under the bridges, not a pool in open space',
             'The cleft is open space between two hulls; the glow sits on the glass that faces it.')
    K.change('Each bow lens point is a short drawn-glass lance with a glowing tip on the hull\'s axis',
             'cruiser.md: keep them points, never tubes; one pulsar per hull.')


if __name__ == '__main__':
    hk('hull').main(sys.modules[__name__])
