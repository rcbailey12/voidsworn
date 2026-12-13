# voidsworn_S10: the Vigil-class cruiser of the Sunward Crusade (data.js penitent, class Cruiser, 14.5 world units). Issue 1157.
# Replaces the old A4 hull V16_37. Shape of record: the accepted concept contrib/muse/design/class_family_sunward_2026_11/
# (vigil_beauty.webp, vigil_sheet.webp; Ryan accepted it Nov 19 2026 14:26 UTC with smaller spires, R331). designs.md's Vigil
# table outranks the pictures (it lists their slips); S8 Daybreak (voidsworn_S8.py) is the family pattern, never copied literally.
# data.js penitent: battery P, battery S, lance F; ability focus; no hangar, no turrets.
# The one thing that outranks the numbers (the Board's brief): at the battle camera it reads as S8's family (black forged iron
# blade, ember spires) and carries the prow lance as ONE emitter set into the bow point, never a big glowing disc, and four
# battery ports a side.
# Spires (R331, Ryan: "can we scale down the giant radiator/orange towers on each ship a bit too?"): about 70 percent of the
# table's heights (tallest 1.2 for the table's 1.7), the same count (5), spaced ember fin slats (the radiator glow='slats' of issue 1158).
# +X bow, +Y port, +Z up. The lance's muzzle face (the point) x = +7.25, the engine exits x = -7.25. Deck line BALL_Z = 0.0.
import math

CODE = 'voidsworn_S10'
NAME = 'Vigil-class cruiser (Sunward Crusade)'
FACTION = 'Sunward Crusade (voidsworn)'
CLASS = 'Cruiser'
LENGTH = 14.5
GAME = "data.js penitent (cls 'Cruiser'); length from godot/render/hull_table.gd CLS_LEN['Cruiser'] = 14.5"
BEAUTY = 'contrib/muse/design/class_family_sunward_2026_11/vigil_beauty.webp'
KIT = 'voidsworn'
CONCEPT_SHEET = 'contrib/muse/design/class_family_sunward_2026_11/vigil_sheet.webp'
# the true views on the Vigil sheet (x0, y0, x1, y1): the top view above (bow LEFT), the side view lower left (bow LEFT)
CONCEPT_VIEWS = dict(top=dict(box=(40, 180, 1900, 600), largest=True, flip=False), side=dict(box=(10, 750, 1330, 1090), largest=True, flip=False))
CROPS = [('bow (the lance point)', (0, 760, 700, 1300)), ('midships (the gun deck)', (500, 300, 1400, 860)), ('stern (spires and engines)', (1000, 0, 1920, 760))]
SHEET = dict(version=1, round='first sheet', date='2026-11-19', blend='opus1157',
             blend_where='built in the issue 1157 cloud copy (bpy 5.3, Cycles CPU); `build.py voidsworn_S10 <out> render` rebuilds it from this file',
             before='First full layout', before_note='The first complete layout from the designs.md table, built with the Sunward kit and run through the fit check.',
             during='The fit check findings are in the table above, in the order the check made them.')

# ---------------------------------------------------------------------------------------------------- the hull section
# The family's blade section (S8): a crowned deck, a deck-edge chamfer, a big upper facet out to the knuckle, the vertical
# broadside band (kt to kb), a lower facet in, a chine chamfer, a flat worked belly (R244: angled facets, never a flat wall).
# (x, hw: half-beam at the knuckle, zt: deck, zb: belly, kt, kb: the broadside band's top and bottom, dw: deck half-width share)
# Widest 2.9 over the hull (3.0 over the gun deck lips) at 68 percent (x -2.6), the stern third, as designs.md asks.
ST = [
    (6.3, 0.42, 0.28, -0.34, 0.0, -0.05, 0.3),
    (5.9, 0.6, 0.39, -0.5, 0.06, -0.1, 0.4),
    (5.2, 0.82, 0.5, -0.64, 0.12, -0.16, 0.48),
    (4.2, 1.08, 0.63, -0.82, 0.19, -0.23, 0.52),
    (3.2, 1.24, 0.7, -0.93, 0.24, -0.27, 0.56),
    (2.3, 1.31, 0.73, -0.98, 0.27, -0.29, 0.58),
    (0.8, 1.35, 0.74, -1.0, 0.28, -0.3, 0.6),
    (-0.8, 1.39, 0.74, -1.0, 0.28, -0.3, 0.6),
    (-2.0, 1.44, 0.75, -1.01, 0.29, -0.31, 0.6),
    (-2.9, 1.45, 0.75, -1.01, 0.29, -0.31, 0.6),
    (-4.0, 1.41, 0.74, -1.0, 0.28, -0.3, 0.6),
    (-5.0, 1.33, 0.71, -0.95, 0.27, -0.29, 0.6),
    (-5.8, 1.23, 0.66, -0.88, 0.25, -0.27, 0.58),
    (-6.45, 1.15, 0.61, -0.81, 0.23, -0.25, 0.58),
]
HULL = [(r[0], r[1], r[1], r[3], r[2], 0.0, 0.0) for r in ST]
CROWN = 0.05       # the deck's crown at the centreline
BWF = 0.58         # the belly's half-width share of hw
SHELL = 0.16       # hull thickness (the solidify shell)
GUN_X = (1.74, 0.435, -0.87, -2.175)   # the four battery ports a side, stations 38 / 47 / 56 / 65 percent (battery: 4 shots)
BALL_Z = 0.0       # the broadside deck line
GUN_S = round(1.2 * LENGTH / 27.0, 3)   # S8's heavy broadside mount scaled to this hull (Ryan, Nov 20: "size it appropriately for the ship size"): 14.5 / 27, then "sliiiiiightly bigger" (x1.2)
PL = dict(size=(0.3, 0.56), thick=(0.02, 0.045))
# Run 21 (Ryan's pick Dec 6 2026 12:37 UTC, Direction A "Forged scale and clinker armour", Neon 3033 sec 5): the hull is
# clad in overlapping chevron lames pointing at the bow, the gun citadel and the raised blocks in lapped clinker courses,
# clamped by a telescoping collar at the spearhead root and one ahead of the drive, with a few dark clean bands at gun and
# spire stations so the scales hold a macro rhythm at camera 170. All of it is kit geometry (the voidsworn kit's
# scale_lames, clinker, collar_band, edge_rail, bronze_ring), never paint.
# Run 22 (Neon's r21 look, the Board's brief; Ryan Dec 6 15:01 UTC: detail first, no triangle cut): the midship citadel
# (the bow collar to x -2.95) is clad in broad lapped clinker courses, two to three a facet with staggered butts and a row
# of domed rivets on each lap; the chevron lames stay on the narrowing spearhead and the stern quarter, fewer and bolder.
# Every lip is part of its own plate (one iron, worn at the edge), never a separate bright steel strip. The collars and the
# clean bands are wider and prouder, a burnished steel band on a dark saddle, so they hold as clean breaks at camera 170.
PL = dict(size=(0.3, 0.56), thick=(0.02, 0.045))
UNIT = 0.72
PITCH = 0.46          # the chevron lames' pitch on the spearhead and stern quarter (run 21: 0.30, a tread at camera 170)
BOW_COLLAR = (3.08, 0.30, 0.09)      # station, width, rise: the spearhead's root at B-1 (2.95)
STERN_COLLAR = (-5.89, 0.26, 0.09)   # just ahead of B-2 (-6.05), aft of the last inspection fitting
CLEAN_BANDS = (1.09, -1.52, -3.40)   # the two gallery stations between the gun pairs, mid spire line
BAND_W = 0.22
BAND_RISE = 0.075
CITADEL = (BOW_COLLAR[0] - BOW_COLLAR[1] / 2, -2.95)   # clinker courses between these stations, lames outside them
CHEEK_PAD = (5.55, BOW_COLLAR[0] + BOW_COLLAR[1] / 2)  # the cheek collar pad under the capacitor housings
NAME_PAD = (5.45, CHEEK_PAD[1])     # the calm hull number plates on the bow broadside band
NAME_SPLIT = 4.30                   # their butt joint (the hull number sits on the forward plate)
BOARD_PAD = (-2.74, -3.30)          # the recessed boarding pad on the broadside band round BOARD0/1
HEAT_PADS = (-2.0, 0.63, 0.40, 0.40)   # x, |y|, length, width: the calm deck plates that carry the heat-shed marks
# the clinker lap: a little prouder than the lames, with fewer, larger domed rivets on every lap seam (they read at cam 26)
LAP = dict(hi=.044, lip_h=.010, rivet_r=.024, rivet_pitch=.24, dome=True, scarf=1.1)   # scarf: slanted inner butt joints
PAD = dict(lo=.016, hi=.022, lip_h=.004, lip_w=.02, over=.0, rivet_r=.024, rivet_pitch=.30, dome=True)
FIT_LIFT = 0.024       # bolt-on fittings sit on the lames (their tops run 0.006 to 0.030 proud, the lips to 0.037)
PLATE_RISE = FIT_LIFT
LIT_LAMPS = (3.3, -4.2)   # two lit frost lamps a side; the rest are small unlit inspection fittings (the Hammer's discipline)
TIP = 7.25


def st_at(x):
    s = sorted(ST, key=lambda r: -r[0])
    if x >= s[0][0]:
        return list(s[0])
    if x <= s[-1][0]:
        return list(s[-1])
    for a, b in zip(s, s[1:]):
        if a[0] >= x >= b[0]:
            t = (a[0] - x) / (a[0] - b[0])
            return [a[i] + (b[i] - a[i]) * t for i in range(len(a))]


def half_ring(x, inset=0.0):
    """the port half of the section at x, deck centre to belly centre: [(y, z)], inset inward by about `inset`"""
    _, hw, zt, zb, kt, kb, dwf = st_at(x)
    hw -= inset; zt -= inset; zb += inset
    dw = max(0.02, hw * dwf - inset * 0.4); bw = max(0.02, hw * BWF - inset * 0.4)
    c = min(0.08, hw * 0.06); c2 = min(0.07, hw * 0.05)
    kt_ = min(kt, zt - 2 * c - 0.01); kb_ = max(kb, zb + 2 * c2 + 0.01)
    return [(0.0, zt + CROWN * min(1.0, hw)), (dw, zt), (dw + c, zt - c), (hw, kt_), (hw, kb_), (bw + c2, zb + c2), (bw, zb), (0.0, zb)]


def ring(x, inset=0.0):
    h = half_ring(x, inset)
    full = h + [(-y, z) for (y, z) in reversed(h[1:-1])]
    return [(x, y, z) for (y, z) in full]


# The B-3 liner relief, the same method as the S8 Daybreak's (voidsworn_S8.py shell_ring and relieve_liner, issue 1059): the
# shell's inner liner is left out from a strip of each lower flank facet down across the belly, over the whole B-1 to B-2 compartment, so when the
# belly peels away no liner is left standing outside its own piece's torn plating (the death seam check). The plating stays
# whole; only the inside lining has the gap.
B3_RELIEF = (0.2, 0.95)   # the strip along each lower flank facet, as fractions from the lower knuckle toward the belly edge
B3_SPAN = (-6.05, 2.95)   # the compartment the peel weakens (B-2 to B-1); within 0.5 of either joint the whole ring is relieved


def shell_ring(x):
    """ring(x) with two extra points on each lower flank facet, the edges of the liner relief strip"""
    half = half_ring(x)
    a, b = half[4:6]
    half[5:5] = [tuple(u + (v - u) * t for u, v in zip(a, b)) for t in B3_RELIEF]
    return [(x, y, z) for y, z in half + [(-y, z) for y, z in reversed(half[1:-1])]]


def relieve_liner(hull, shell, stations):
    """leave the liner out along the relief strip (exterior plating untouched), as S8 does"""
    import bpy
    strip = hull.vertex_groups.new(name='B3_relief')
    liner = hull.vertex_groups.new(name='inner_shell')
    shell.shell_vertex_group = liner.name
    ring_size = len(hull.data.vertices) // len(stations)
    port = range(5, 10)        # from the strip's top edge down the lower facet and across the belly to its centre line
    flanks = sorted({*port, *(ring_size - j for j in port)})
    lo, hi = B3_SPAN
    vs = []
    for i, x in enumerate(stations):
        if lo - 0.25 <= x <= lo + 0.5 or hi - 0.5 <= x <= hi + 0.25:
            vs.extend(i * ring_size + j for j in range(ring_size))
        elif lo < x < hi:
            vs.extend(i * ring_size + j for j in flanks)
    strip.add(vs, 1.0, 'REPLACE')
    tree = bpy.data.node_groups.new('S10 B-3 liner clearance', 'GeometryNodeTree')
    for direction in ('INPUT', 'OUTPUT'):
        tree.interface.new_socket(name='Geometry', in_out=direction, socket_type='NodeSocketGeometry')
    source = tree.nodes.new('NodeGroupInput'); output = tree.nodes.new('NodeGroupOutput')
    remove = tree.nodes.new('GeometryNodeDeleteGeometry'); remove.domain = 'FACE'
    both = tree.nodes.new('ShaderNodeMath'); both.operation = 'MULTIPLY'
    for i, group in enumerate((strip, liner)):
        w = tree.nodes.new('GeometryNodeInputNamedAttribute'); w.data_type = 'FLOAT'; w.inputs['Name'].default_value = group.name
        tree.links.new(w.outputs['Attribute'], both.inputs[i])
    full = tree.nodes.new('ShaderNodeMath'); full.operation = 'GREATER_THAN'; full.inputs[1].default_value = 0.99
    tree.links.new(both.outputs[0], full.inputs[0])
    tree.links.new(full.outputs[0], remove.inputs['Selection'])
    tree.links.new(source.outputs['Geometry'], remove.inputs['Geometry'])
    tree.links.new(remove.outputs['Geometry'], output.inputs['Geometry'])
    hull.modifiers.new('B-3 liner relief', 'NODES').node_group = tree


def hw_at(x, z, inset=0.0):
    """the section's half-width at height z (port side), inset by `inset`: 0 when z is outside"""
    h = half_ring(x, inset)
    best = 0.0
    for (y0, z0), (y1, z1) in zip(h, h[1:]):
        if min(z0, z1) - 1e-6 <= z <= max(z0, z1) + 1e-6:
            if abs(z1 - z0) < 1e-6:
                best = max(best, y0, y1)
            else:
                best = max(best, y0 + (y1 - y0) * (z - z0) / (z1 - z0))
    return best


def deck_surface(x, y, top=True):
    """the hull's outer surface height at (x, y) on the port half's deck or belly polyline (y taken as |y|)"""
    h = half_ring(min(x, ST[0][0]))
    pts = h[:4] if top else h[4:][::-1]
    y = abs(y)
    for (ya, za), (yb, zb) in zip(pts, pts[1:]):
        if min(ya, yb) <= y <= max(ya, yb) and abs(yb - ya) > 1e-6:
            return za + (zb - za) * (y - ya) / (yb - ya)
    return pts[-1][1]


# issue 3829: the two bow blades (the concept's mandibles over and under the maw), as (x, half width, thickness, base z)
# from their roots on the deck and the belly to their points. Forward of the hull's face (x 6.3) they stand free with flat
# inner faces (the upper's underside at 0.31, the lower's top at -0.36), clear of the lance's bronze throat (top 0.25,
# bottom -0.29) and of its firing lane; aft of it they rest on the hull, their keels sunk into the plating.
UPPER_BLADE = [(5.45, 0.17, 0.15, None), (5.9, 0.24, 0.17, None), (6.3, 0.30, 0.17, 0.31), (6.66, 0.27, 0.15, 0.315),
               (6.98, 0.19, 0.10, 0.325), (7.27, 0.11, 0.06, 0.335), (7.55, 0.008, 0.012, 0.35)]
LOWER_BLADE = [(5.55, 0.16, 0.13, None), (5.95, 0.22, 0.14, None), (6.3, 0.27, 0.15, -0.36), (6.66, 0.24, 0.13, -0.37),
               (6.94, 0.17, 0.09, -0.385), (7.2, 0.09, 0.05, -0.40), (7.45, 0.006, 0.01, -0.41)]
# Neon's r1 look (Ryan's ask: "matches concept and hides the cannon"): the blades run on well past the maw, as in the
# concept, so the bow's point is now the upper blade's tip at 7.55 (the hull box grew from 7.257; stack.VIGIL_BOX follows)
# issue 3829 (Neon's r1 look: the throat stood ahead of the nose with open gaps above and below): the maw's socket, an
# armoured frame between the two blades from inside the hull's face to just behind the bronze lip, so the throat sits flush
# inside the prow and only the lip's bead stands proud (x back, x front, half width back, half width front, z low, z high)
MAW_SOCKET = (6.22, 6.62, 0.40, 0.35, -0.365, 0.315)


def bow_blades(K, LZ, plate_jobs):
    """issue 3829: the upper and lower forged blades of the Vigil's hooded bow maw: diamond-backed wedges in the hull's black
    iron, clad in the spearhead's chevron lames, edged in gold-bronze rails with seated rivets; one solid each with the hull
    (rooted in its plating), never a bolt-on"""
    import kit as _k
    from mathutils import Vector
    HP = _k.HP
    for tag, rows, up in (('upper', UPPER_BLADE, 1), ('lower', LOWER_BLADE, -1)):
        rings = []
        for x, w, t, zb in rows[::-1]:   # bow first, as scale_lames reads its rings
            if zb is None:   # on the hull: the base follows the deck (or belly) centre, the edges rest on the facets
                zc = deck_surface(x, 0.0, up > 0) - 0.01 * up
                ze = deck_surface(x, w, up > 0) - 0.012 * up
                keel = 0.10
            else:
                zc = ze = zb
                keel = 0.10 if x < 6.25 else 0.0   # flat inner faces wherever the lance's throat runs under them
            # ring order: port edge, port shoulder, ridge, starboard shoulder, starboard edge, starboard keel, port keel
            pts = [(w, ze), (w * 0.55, zc + up * t * 0.72), (0.0, zc + up * t), (-w * 0.55, zc + up * t * 0.72), (-w, ze),
                   (-w * 0.45, zc - up * keel), (w * 0.45, zc - up * keel)]
            if up < 0:
                pts = pts[::-1]
            rings.append([(x, y, z) for y, z in pts])
        ob = K.loft_rings('S10_mandible_%s' % tag, rings, 'siron')
        K.mass('Bow blade, %s' % tag, ob, 'black iron plate',
               note='the hooded maw\'s %s blade: a forged wedge rooted in the hull, running past the lance\'s throat to the point' % tag)
        # the spearhead's chevron lames on its outer faces (the four faces from edge to edge over the ridge)
        plate_jobs.append(('mandible%s' % tag[0], 'lames', rings, dict(faces=[0, 1, 2, 3] if up > 0 else [3, 4, 5, 6], pitch=0.22,
                                                                    mats=('siron',), seed=70 + (up > 0), angle=24,
                                                                    inv='bow_plates', closed=False, cheek=True)))
        # gold-bronze edge rails along both blade edges, from the hull to the point
        for side in (1, -1):
            pts = [(x, side * w * 1.0, (deck_surface(x, w, up > 0) - 0.012 * up) if zb is None else zb) for x, w, t, zb in rows]
            V, F = [], []   # K.rib's bars without its 0.45 keep-outs (they would strip the spearhead's own lames)
            for a_, b_ in zip(pts, pts[1:]):
                vv, ff = HP.rod(Vector(a_), Vector(b_), 0.0175, 4)
                o = len(V); V += vv; F += [tuple(i + o for i in f) for f in ff]
            K._obj('S10_mandible_%s_trim_%s' % (tag, 'p' if side > 0 else 's'), V, F, 'sun_gold', grp='hull')


def maw_socket(K, LZ, r, plate_jobs):
    """issue 3829: the maw's armoured socket (MAW_SOCKET): a tapered, chamfered black iron frame round the lance's throat, one
    solid with the hull's face and the two blades it joins, clad on its flanks and chamfers in the spearhead's chevron lames
    and bronze-studded round its front face"""
    import kit as _k
    xb, xf, wb, wf, zl, zh = MAW_SOCKET
    ri, n, c = r * 1.10, 32, 0.13   # bore just outside the throat's bronze bands (ro + 0.05 r) and the lip's bead (1.08 ro)

    def octagon(w):   # port wall, port-top chamfer, top, stbd-top chamfer, stbd wall, stbd-bottom chamfer, bottom, port-bottom
        return [(w, zl + c), (w, zh - c), (w - c, zh), (-w + c, zh), (-w, zh - c), (-w, zl + c), (-w + c, zl), (w - c, zl)]

    def outer(w, a):   # the ray from the bore's centre at angle a out to the octagon
        cy, cz = math.cos(a), math.sin(a)
        best = 9.0
        pts = octagon(w)
        for (y0, z0), (y1, z1) in zip(pts, pts[1:] + pts[:1]):
            ey, ez = y1 - y0, z1 - z0
            den = cy * ez - cz * ey
            if abs(den) < 1e-9:
                continue
            t = ((y0) * ez - (z0 - LZ) * ey) / den
            u = ((y0) * cz - (z0 - LZ) * cy) / den
            if t > 0 and -1e-6 <= u <= 1 + 1e-6:
                best = min(best, t)
        return best * cy, LZ + best * cz

    V, F = [], []
    for x, w in ((xb, wb), (xf, wf)):
        for i in range(n):
            y, z = outer(w, math.tau * (i + 0.5) / n)
            V.append((x, y, z))
        for i in range(n):
            a = math.tau * (i + 0.5) / n
            V.append((x, ri * math.cos(a), LZ + ri * math.sin(a)))
    ob_, ib_, of_, if_ = 0, n, 2 * n, 3 * n
    for i in range(n):
        j = (i + 1) % n
        F.append((of_ + i, of_ + j, if_ + j, if_ + i))      # front face
        F.append((ob_ + j, ob_ + i, ib_ + i, ib_ + j))      # back face
        F.append((ob_ + i, ob_ + j, of_ + j, of_ + i))      # outer walls
        F.append((ib_ + j, ib_ + i, if_ + i, if_ + j))      # bore wall
    ob = K._obj('S10_maw_socket', V, F, 'siron2', grp='hull')
    K.mass('Maw socket', ob, 'black iron plate', note='the hooded maw\'s socket: the throat sits flush inside the prow between the blades')
    # the spearhead's chevron lames on its flanks and chamfers (the top and bottom sit under the blades)
    rings = [[(x, y, z) for y, z in octagon(w)] for x, w in ((xf, wf), (xb, wb))]
    plate_jobs.append(('mawsocket', 'lames', rings, dict(faces=[0, 1, 3, 4, 5, 7], pitch=0.16, mats=('siron',), seed=73, angle=24,
                                                        inv='bow_plates', closed=True, cheek=True)))
    studs = []
    rr = (ri + min(wf, zh - LZ, LZ - zl)) * 0.5
    for i in range(12):
        a = math.tau * (i + 0.5) / 12
        studs.append(_k.HP._stud((xf + 0.004, rr * math.cos(a), LZ + rr * math.sin(a)), (1, 0, 0), 0.016))
    V, F = [], []
    for v_, f_ in studs:
        o = len(V); V += v_; F += [tuple(q + o for q in f) for f in f_]
    K._obj('S10_maw_socket_studs', V, F, 'sbronze', grp='hull')


def deck_z(x, y):
    _, hw, zt, zb, kt, kb, dwf = st_at(x)
    dw = hw * dwf
    return zt + CROWN * min(1.0, hw) * max(0.0, 1 - abs(y) / dw)


def facet_pt(x, side, f):
    """a point on the upper facet at share f from the deck-edge chamfer (0) to the knuckle (1), and its outward normal"""
    from mathutils import Vector
    h = half_ring(x)
    (y0, z0), (y1, z1) = h[2], h[3]
    p = Vector((x, side * (y0 + (y1 - y0) * f), z0 + (z1 - z0) * f))
    n = Vector((0, side * (z0 - z1), (y1 - y0))).normalized()
    return p, n


def lower_pt(x, side, f):
    """a point on the lower facet at share f from the knuckle (0) to the chine (1), and its outward normal"""
    from mathutils import Vector
    h = half_ring(x)
    (y0, z0), (y1, z1) = h[4], h[5]
    p = Vector((x, side * (y0 + (y1 - y0) * f), z0 + (z1 - z0) * f))
    n = Vector((0, side * (z0 - z1), -(y0 - y1))).normalized()
    if n.z > 0:
        n = Vector((0, n.y, -n.z))
    return p, n


def build(K):
    import bpy
    import kit as _k
    from mathutils import Vector, Matrix
    HP = _k.HP
    for k_, v_ in getattr(HP, 'MATS', {}).items():   # the Sunward colour zones live in the faction kit (tools/blender/kits/voidsworn)
        _k.MATS.setdefault(k_, v_)
    for lens in ('vigil_lamp', 'vigil_core'):
        _k.MATS[lens] = ((0.05, 0.044, 0.035), 0)  # stage 5 supplies the mapped light, never a flat emissive swatch
    K.hull_sections = [(r[0], r[1], r[1], r[3], r[2], 0.0, 0.0) for r in ST]
    K.hull_rounded = False
    xs = sorted({r[0] for r in ST} | {x / 4 for x in range(-25, 26)}, reverse=True)
    hull = K.loft_rings(CODE + '_hull', [shell_ring(x) for x in xs], 'siron')
    md = hull.modifiers.new('shell', 'SOLIDIFY'); md.thickness = SHELL; md.offset = -1; md.use_rim = True
    relieve_liner(hull, md, xs)
    K.mass('Hull: the blade', hull, 'black iron plate',
           note='a long faceted blade: crowned deck, big upper facets, the broadside band, lower facets, a flat worked belly; widest (2.9) at the stern third')
    K.mark('blade', 'hull', ['facet', 'step', 'chamfer'])
    # Run 21 (Direction A): the loft's own 0.25 rings carry the lames, so every lame bends with the hull between stations.
    # Bays run between the collars and the clean bands; each bay is cut into whole lames (R551: no slivers at a band).
    skin = [ring(x) for x in xs]
    cuts = sorted([(BOW_COLLAR[0], BOW_COLLAR[1]), (STERN_COLLAR[0], STERN_COLLAR[1])] + [(x, BAND_W) for x in CLEAN_BANDS],
                  reverse=True)

    def bays_between(x0, x1, bands):
        out, fore = [], x0
        for c, w in bands:
            if x1 < c < x0:
                out.append((fore, c + w / 2 - 0.01))
                fore = c - w / 2 + 0.01
        out.append((fore, x1))
        return [(a_, b_) for a_, b_ in out if a_ - b_ > 0.05]

    def clip(bays, x0, x1):
        """the bays cut to the run x0 (fore) to x1 (aft)"""
        return [(min(a_, x0), max(b_, x1)) for a_, b_ in bays if a_ > x1 + .05 and b_ < x0 - .05]

    def skin_between(x0, x1):
        """the skin's rings from x0 (fore) to x1 (aft), with a ring at each end"""
        return [ring(x0)] + [ring(x) for x in xs if x0 > x > x1] + [ring(x1)]
    BAYS = bays_between(TIP, -TIP, cuts)
    collars = [c for c in cuts if c[0] in (BOW_COLLAR[0], STERN_COLLAR[0])]
    STEP_BAYS = [(min(a_, 4.0), max(b_, -5.4)) for a_, b_ in BAYS if a_ > -5.4 and b_ < 4.0]
    GUN_DECK = (2.55, -2.95)   # the gun deck lips run between these stations
    CF, CA = CITADEL
    SF = STERN_COLLAR[0] - STERN_COLLAR[1] / 2      # the stern collar's fore edge
    # the clinker courses break at every band edge and leave the band itself bare (the band clads it)
    band_edges = [e for x in CLEAN_BANDS for e in (x + BAND_W / 2, x - BAND_W / 2)]
    band_skip = [(x + BAND_W / 2, x - BAND_W / 2) for x in CLEAN_BANDS]
    BOW_LAMES = clip(BAYS, TIP, CF + .01)
    AFT_LAMES = clip(BAYS, CA, -TIP)
    # (name, kind, rings, options): kind 'lames' (scale_lames) or 'clinker'; RECESS fills below with the true recesses
    # the dorsal trunk and the spine block stand on the deck's centreline: no lames under them (UNDER: centre, radius, half length)
    UNDER = [(Vector((4.7, 0, deck_z(4.7, 0))), 0.2, 1.5), (Vector((1.35, 0, deck_z(1.35, 0))), 0.3, 1.85),
             (Vector((-3.65, 0, deck_z(-3.65, 0))), 0.34, 2.3)]
    # the deck keeps its chevrons bow to stern (Ryan liked them), at a bolder pitch; the heat-shed plates stand on them
    plate_jobs = [('deck', 'lames', skin, dict(faces=[0, 13], pitch=0.5, mats=('siron',), bays=BAYS, angle=18, seed=11,
                                                inv='deck_plates', under=UNDER)),
                  # upper flank: lames on the spearhead ahead of the cheek pad and aft of the stern collar; between them
                  # three lapped courses, fitted round the reactor louvres (they end at each louvre's frame, never a bare
                  # slab: the aft vent bay, Neon's r21 note)
                  ('upper', 'lames', skin, dict(faces=[2, 11], pitch=PITCH, mats=('siron',), angle=30, seed=12,
                                                 inv='flank_plates', bays=clip(BAYS, TIP, CHEEK_PAD[0] + .02) + clip(BAYS, SF - .26, -TIP))),
                  ('upperc', 'clinker', skin_between(CF, SF), dict(faces=[2, 11], length=1.1, courses=3,
                                                                   mats=('siron',), seed=12, inv='flank_plates', spec=LAP,
                                                                   stations=band_edges, skip=band_skip, accent_mat='sun_gold')),
                  ('lower', 'lames', skin, dict(faces=[4, 9], pitch=PITCH, mats=('siron',), angle=30, seed=14,
                                                 inv='flank_plates', bays=BOW_LAMES + AFT_LAMES)),
                  ('lowerc', 'clinker', skin_between(CF, CA), dict(faces=[4, 9], length=1.1, courses=3, mats=('siron',), seed=14,
                                                                   inv='flank_plates', spec=LAP, stations=band_edges, skip=band_skip)),
                  # the broadside band: lames at the point, the hull number plates, the gun citadel's courses, the boarding
                  # pad, lames aft (the band face has no clean bands: the lips and ports are its breaks)
                  ('bandfa', 'lames', skin, dict(faces=[3, 10], pitch=PITCH, mats=('siron',), seed=13, angle=30, inv='flank_plates',
                                                  bays=clip(bays_between(TIP, -TIP, collars), TIP, NAME_PAD[0] + .02) +
                                                       clip(bays_between(TIP, -TIP, collars), BOARD_PAD[1] - .02, -TIP))),
                  ('namepad', 'clinker', skin_between(*NAME_PAD), dict(faces=[3, 10], length=1.1, courses=1, mats=('siron2',),
                                                                      seed=18, inv='flank_plates', spec=PAD, stations=[NAME_SPLIT],
                                                                      clear=False)),
                  ('band', 'clinker', skin_between(CF, BOARD_PAD[0]),
                   dict(faces=[3, 10], length=0.62, courses=2, mats=('siron',), seed=13, inv='flank_plates', spec=LAP,
                        stations=[GUN_DECK[0]] + [(a_ + b_) / 2 for a_, b_ in zip(GUN_X, GUN_X[1:])], accent_mat='sun_gold')),
                  ('boardpad', 'clinker', skin_between(*BOARD_PAD), dict(faces=[3, 10], length=0.6, courses=1, mats=('siron2',),
                                                                        seed=19, inv='boarding', spec=PAD, clear=False)),
                  # the belly outside the armour step keeps its lames; beside the step a single lapped course
                  ('hull_v', 'lames', skin, dict(faces=[6, 7], pitch=0.5, mats=('siron2',), angle=16, seed=15, inv='belly_plates',
                                                  bays=[(min(a_, TIP), max(b_, 4.0)) for a_, b_ in BAYS if a_ > 4.0] +
                                                       [(min(a_, -5.4), b_) for a_, b_ in BAYS if b_ < -5.4])),
                  ('hull_vp', 'clinker', skin_between(4.0, -5.4), dict(faces=[6], length=1.1, courses=1, mats=('siron2',), seed=16,
                                                                      inv='belly_plates', vrange=(0.0, 0.3), spec=LAP)),
                  ('hull_vs', 'clinker', skin_between(4.0, -5.4), dict(faces=[7], length=1.1, courses=1, mats=('siron2',), seed=17,
                                                                      inv='belly_plates', vrange=(0.7, 1.0), spec=LAP))]
    RECESS = []
    CHEEK_RECESS = []   # the cheek louvres stand on the housings: they cut only the housings' own lames

    # ---------------- the bow: the spearhead runs into the Oath lance's muzzle collar (one emitter in the point) ----------------
    LZ = -0.02   # the point's height (mid height: a blade, never a stem)
    # issue 3829 (Neon's Dec 13 look; Ryan: "add those blades over the front cannon too so it matches concept and hides the
    # cannon a bit"): the lance no longer runs out to the point as a banded pipe. Its bronze throat sits just ahead of the
    # hull's face (MAW_X) and two forged blades, the concept's upper and lower mandibles, run on past it to the point, so the
    # emitter glows from a hooded maw between them. The blades stay above and below the lance's firing lane and keep its
    # whole slot F arc open to the sides (the fit check's ARC and LANE).
    MAW_X = 6.66   # the bore (1.7 x depth deep) must open ahead of the hull's front face at 6.3, or that face caps the ember
    K.spinal('L1', (5.75, 0.0, LZ), MAW_X - 5.75, r=0.25, point=(0.5, 0.47, 0.72), depth=0.2, maw=True, slot='F', weapon='lance',
             inv='lance', note='the Oath lance (lance F, 1 shot): one emitter in a hooded maw at the point: a forged bronze throat set back between the two bow blades, a deep bore with bronze focusing rings and a wide ember glow at its back')
    K.features[-1].update(what='oath lance, one emitter in the hooded bow maw (fixed)', route='hand-built')
    bow_blades(K, LZ, plate_jobs)
    maw_socket(K, LZ, 0.25, plate_jobs)
    # the dorsal ridge (the Board, rev 2: the concept's strongest line): a raised, plated armoured spine from the lance housing to
    # the spire block, so the top view reads as a blade with a keel. Its forward run to station 30 percent is the lance's power
    # trunk (designs.md); aft of it the ridge carries the reactor's feeds on to the spine block.
    RX = (6.2, 6.0, 5.4, 4.5, 3.6, 2.6, 1.4, 0.4, -0.3, -0.5)

    def ridge_hw(x):
        return 0.12 + 0.16 * min(1.0, (6.2 - x) / 3.0)

    tr = []
    for x in RX:
        z0 = deck_z(x, 0.0) - 0.03
        k = 0.0 if x in (RX[0], RX[-1]) else 1.0
        hgt = (0.08 + 0.12 * min(1.0, (6.2 - x) / 2.5)) * min(1.0, (x + 0.5) / 1.2 + 0.4)   # it steps down before the command slits
        w = ridge_hw(x)
        tr.append([(x, w + 0.06, z0), (x, w + 0.06, z0 + (0.4 + 0.2 * k) * hgt), (x, w * 0.6, z0 + hgt * (0.3 + 0.7 * k) + 0.02),
                   (x, -w * 0.6, z0 + hgt * (0.3 + 0.7 * k) + 0.02), (x, -w - 0.06, z0 + (0.4 + 0.2 * k) * hgt), (x, -w - 0.06, z0)])
    K.mass('Dorsal ridge (the lance power trunk forward)', K.loft_rings('S10_trunk', tr, 'siron2'), 'darker iron',
           note='a raised armoured spine from the lance to the spire block; forward of station 30 percent it is the lance\'s power trunk (designs.md)')
    plate_jobs.append(('ridge', 'clinker', tr, dict(faces=[1, 2, 3], length=0.5, courses=1, mats=('siron2', 'siron'), seed=27, inv='trunk_plates',
                                                    closed=False, spec=LAP)))
    for i, x in enumerate([5.7 - j * 0.62 for j in range(11)]):
        if x < -0.3:
            break
        hz = deck_z(x, 0.0) - 0.03
        hgt = (0.08 + 0.12 * min(1.0, (6.2 - x) / 2.5)) * min(1.0, (x + 0.5) / 1.2 + 0.4)
        w = ridge_hw(x) + 0.07
        K.rib('S10_trunkband_%d' % i, [(x, w, hz + 0.01), (x, w * 0.62, hz + hgt + 0.055), (x, -w * 0.62, hz + hgt + 0.055), (x, -w, hz + 0.01)], w=0.06, t=0.05, m='sun_gold')
    K.mark('trunk', 'spine', ['block', 'step', 'slit'])
    # the paired cheek housings: the lance's capacitor banks on the upper facets either side of the ridge (the faction's "one
    # heavy pair at the bow" in form, designs.md chair ruling)
    for side, nm in ((1, 'port'), (-1, 'starboard')):
        rs = []
        x0, x1 = 5.4, 3.3
        for x in [x0 + (x1 - x0) * i / 6 for i in range(7)]:
            a, n = facet_pt(x, side, 0.12); b, _ = facet_pt(x, side, 0.62)
            taper = min(1.0, (x0 - x) / 0.7) * min(1.0, (x - x1) / 0.35 + 0.4)
            o = 0.13 * max(0.2, taper)
            rs.append([tuple(a - n * 0.02), tuple(a + n * o), tuple(b + n * o * 0.7), tuple(b - n * 0.02)] if side > 0 else
                      [tuple(b - n * 0.02), tuple(b + n * o * 0.7), tuple(a + n * o), tuple(a - n * 0.02)])
        ob = K.loft_rings('S10_cheek_%s' % nm[0], rs, 'siron2')
        K.mass('Lance capacitor housing, %s' % nm, ob, 'darker iron', note='an armoured capacitor bank on the upper facet, one of the paired cheek housings')
        # run 21: the capacitor cowl wears its own small chevron lames
        plate_jobs.append(('cheek%s' % nm[0], 'lames', rs, dict(faces=[1], pitch=0.3, mats=('siron',), seed=20 + (side > 0) * 5,
                                                                angle=28, inv='bow_plates', closed=False, cheek=True)))
        for k in range(3):
            x = 5.0 - k * 0.55
            p, n = facet_pt(x, side, 0.37)
            K.vent('C%d%s' % (k + 1, nm[0]), tuple(p + n * 0.13 * min(1.0, (5.4 - x) / 0.7)), tuple(n), 0.34, 0.16, slats=4, inv='cheek_vents',
                   note='a capacitor bank\'s heat louvre on the cheek housing')
            CHEEK_RECESS.append((p + n * 0.13 * min(1.0, (5.4 - x) / 0.7), 0.18, 0.09))
    # run 22 (Neon's r21 look): the housings stand on one clean riveted cheek collar pad that clads the whole upper facet
    # from the spearhead lames back to the bow collar, instead of lames chopped round them (and the run 20 skirts it replaces)
    plate_jobs.append(('cheekpad', 'clinker', skin_between(*CHEEK_PAD), dict(faces=[2, 11], length=2.4, courses=1, mats=('siron2',),
                                                                       seed=60, inv='bow_plates', spec=PAD, clear=False)))
    K.mark('spearhead', 'hull', ['facet', 'step', 'chamfer'])

    # ---------------- the broadside band: the gun deck lips and four Sear battery ports a side ----------------
    XL0, XL1 = 2.55, -2.95
    LIP_OUT = 0.14   # run 19: a deeper shelf, like the Hammer's crown and sill, so it shades the casemate wall

    def lip_ring(x, out, zz, side):
        _, hw, zt, zb, kt, kb, dwf = st_at(x)
        # run 20: the outer faces are 0.08 deep, so they carry a riveted strake like the Hammer's crown and sill
        if zz == 0:
            pts = [(hw - 0.04, kt + 0.09), (hw + out, kt + 0.02), (hw + out, kt - 0.06), (hw - 0.04, kt - 0.06)]
        else:
            pts = [(hw - 0.04, kb + 0.06), (hw + out, kb + 0.06), (hw + out, kb - 0.02), (hw - 0.04, kb - 0.09)]
        return [(x, side * y, z) for (y, z) in (pts if side > 0 else pts[::-1])]
    # the lip's plating breaks midway between the battery ports, so each strake spans one gun bay
    LIP_X = [XL0 - 0.25] + [(a + b) / 2 for a, b in zip(GUN_X, GUN_X[1:])] + [XL1 + 0.25]
    for side, nm in ((1, 'port'), (-1, 'starboard')):
        for lip, zz in (('upper', 0), ('lower', 1)):
            xl = [XL0, XL0 - 0.25] + [XL0 - 0.25 - (XL0 - 0.25 - XL1 - 0.25) * i / 8 for i in range(1, 9)] + [XL1]
            rs = [lip_ring(x, 0.0 if i in (0, len(xl) - 1) else LIP_OUT, zz, side) for i, x in enumerate(xl)]
            ob = K.loft_rings('S10_lip_%s_%s' % (lip, nm[0]), rs, 'siron2')
            K.mass('Gun deck %s lip, %s' % (lip, nm), ob, 'darker iron', note='the armoured shelf over (under) the battery ports; its ends are angled')
            # plate the shelf's top, its outer face and its underside, as the Hammer plates its crown and sill (run 20)
            plate_jobs.append(('lip_%s_%s' % (lip, nm[0]), 'clinker', [lip_ring(x, LIP_OUT, zz, side) for x in LIP_X],
                               dict(faces=[0, 1, 2], length=0.65, courses=1, mats=('siron',), seed=50 + zz + (side > 0) * 2,
                                    inv='lip_plates', closed=False, clear=False, stations=LIP_X, spec=LAP)))
    K.mark('gun_deck', 'belt', ['band', 'plate'])
    for side in (1, -1):
        sn = 'P' if side > 0 else 'S'
        for i, x in enumerate(GUN_X):
            hw = st_at(x)[1]
            K.gun('%s%d' % (sn, i + 1), (x, side * (hw - 0.04), BALL_Z), 90 * side, 0.0, barrels=1, cal=0.115 * GUN_S, blen=0.72 * GUN_S, size=GUN_S, mount='casemate',
                  normal=(0, side, 0), slot=sn, weapon='battery', inv='broadside',
                  note='%s battery port %d of 4 (Sear battery, battery %s)' % ('port' if side > 0 else 'starboard', i + 1, sn))
            RECESS.append((Vector((x, side * (hw - 0.04), BALL_Z)), 0.32))   # the collar: 0.63 across

    # ---------------- the spine block and the spire line (5 spires, R331: about 70 percent of the table's heights) ----------------
    SPX = (-1.35, -5.95)
    sp = []
    for x in (SPX[0], SPX[0] - 0.03, -2.2, -3.6, -5.0, SPX[1] + 0.25, SPX[1]):
        z0 = deck_z(x, 0.0) - 0.05
        k = 0.0 if x == SPX[1] else 1.0   # a vertical forward face for the command slits
        hwb = 0.4 * (0.85 + 0.15 * k)
        sp.append([(x, hwb, z0), (x, hwb, z0 + 0.13 + 0.12 * k), (x, hwb - 0.06, z0 + 0.21 + 0.13 * k), (x, -hwb + 0.06, z0 + 0.21 + 0.13 * k),
                   (x, -hwb, z0 + 0.13 + 0.12 * k), (x, -hwb, z0)])
    spine = K.loft_rings('S10_spine', sp, 'siron2')
    SPZ = deck_z(-3.6, 0.0) - 0.05 + 0.34   # the spine block's top: the spire roots stand on it
    K.mass('Spine block (the spire line\'s base)', spine, 'darker iron',
           note='a forged block along the centreline aft; the spires stand on it, and it snaps off with them (B-4)')
    # The .03 window land belongs to the first course, not a separate sliver.
    # run 20 (recipe 1.4 item 5): two horizontal strake courses on each side wall, broader strakes on the top
    plate_jobs.append(('spine', 'clinker', sp[:1] + sp[2:], dict(faces=[0, 4], length=0.75, courses=2, mats=('siron2', 'siron'), seed=31,
                                                                inv='spine_plates', spec=LAP)))
    plate_jobs.append(('spinetop', 'clinker', sp[:1] + sp[2:], dict(faces=[2], length=0.75, courses=2, mats=('siron2',), seed=32,
                                                                   inv='spine_plates', spec=LAP)))
    # two forged tie braces a side tie the spine block's skirt into the aft deck (the Hammer's cradle braces)
    for side, sn in ((1, 'P'), (-1, 'S')):
        for i, x in enumerate((-2.7, -4.85), 1):
            z0 = deck_z(x, 0.0) - 0.05
            a_, b_ = (x, side * 0.39, z0 + 0.17), (x, side * 0.74, deck_z(x, 0.74) + 0.004)
            br = K.cyl('SPBRACE%s%d' % (sn, i), a_, b_, 0.045, 'sun_bronze', n=6, grp='SPBRACE%s%d' % (sn, i))
            br['part_kind'] = 'strut'
            br['machine'] = 0
            K.features.append(dict(id='SPBRACE%s%d' % (sn, i), kind='strut', what='Solid forged tie', count=1, pos=a_, end=b_,
                                   src='designed', note='ties the spine block skirt into the aft deck'))
    # the command deck: ember slits in the spine block's stepped forward face (station 60 percent in the table; the face is at 59)
    for i, y in enumerate((-0.22, 0.0, 0.22)):
        K.slit('W%d' % (i + 1), (SPX[0] + 0.004, y, deck_z(SPX[0], 0.0) - 0.05 + 0.19), (1, 0, 0), 0.1, 0.04, inv='bridge_slits',
               note='command deck window, ember-lit, in the spine block\'s face')
        RECESS.append((Vector((SPX[0], y, deck_z(SPX[0], 0.0) - 0.05 + 0.19)), 0.08))
    K.mark('spine', 'spine', ['block', 'step', 'slit'])
    # five radiator spires at stations 66 / 71 / 76 / 81 / 86 percent (rev 2: one tight row), tallest (1.2) in the middle, each its own profile;
    # lit fin slats spaced wider and reaching less far, about half the old lit area (R331; the same radiator glow='slats' as S8's issue 1158)
    SPIRES = [(-2.33, 0.8, 0), (-3.05, 1.02, 3), (-3.77, 1.2, 2), (-4.49, 1.0, 1), (-5.21, 0.78, 0)]   # rev 2: one tight row (the Board)
    PROF = ('blade', 'stepped', 'twin', 'raked')
    SC = 0.6   # the kit's radiator scale= (issue 1156): built at flagship detail, shrunk by SC, the same call as Warden's spires
    for i, (x, h, prof) in enumerate(SPIRES):
        L = 0.62
        part = HP.radiator(h, L, profile=prof, spread=SC * (0.2 + 0.42 * (h / SC) / 2.6), seed=i, scale=SC, glow='slats')   # S8's R331 spires (issue 1158)
        K.organ('R%d' % (i + 1), part, (x, 0.0, SPZ), (0, 0, 1), fwd=(1, 0, 0), inv='spires', what='radiator spire, %.2f tall, profile %s' % (h, PROF[prof]),
                kind='radiator', note='sheds the reactor\'s heat: spaced ember fin slats between iron posts (R331)')
        K.mass('Radiator spire R%d (%s, %.2f tall)' % (i + 1, PROF[prof], h), bpy.data.objects['R%d_body_embar' % (i + 1)], 'ember fin slats on iron',
               note='one of the five spires of the spire line')

    # ---------------- the stern: two ember bells, 1.2 across, offsets 0.8 ----------------
    # the drum's buried front stops 0.04 aft of B-2 (-6.05): stage 4's audit fails any part crossing a break line (Nov 19 PC run)
    for side in (1, -1):
        K.engine('E%d' % (1 if side > 0 else 2), (-7.2, side * 0.8, -0.12), 0.6, 0.42, bell=1.0, body_r=0.52, rings=3,
                 inv='engines', note='%s main engine: a riveted drum deep-set in the stern, a deep bell, ember lining and plug' % ('port' if side > 0 else 'starboard'))
        RECESS.append((Vector((-7.2, side * 0.8, -0.12)), 0.62, 1.15))   # the drum, aft of B-2 only

    # ---------------- the belly: an armour step ----------------
    belly = []
    for x, kk in ((4.0, 0.0), (3.4, 1.0), (2.3, 1.0), (0.8, 1.0), (-0.8, 1.0), (-2.0, 1.0), (-2.9, 1.0), (-4.0, 1.0), (-5.0, 1.0), (-5.4, 0.0)):
        _, hw, zt, zb, kt, kb, dwf = st_at(x)
        bw = hw * BWF - 0.15
        belly.append([(x, bw, zb + 0.01), (x, bw - 0.07 * kk, zb - 0.08 * kk), (x, -bw + 0.07 * kk, zb - 0.08 * kk), (x, -bw, zb + 0.01)])
    K.mass('Belly armour step', K.loft_rings('S10_belly', belly, 'siron2'), 'darker iron', note='a second forged layer under the gun deck and the reactor')
    # the step's ramps carry lapped courses; its flat bottom two lapped courses under the citadel (run 22: the r21 single
    # chevron ribbon read as a tread) and bolder chevrons fore and aft of it, the apex on the centreline
    plate_jobs.append(('bellyramp', 'clinker', belly, dict(faces=[0, 2], length=1.1, courses=1, mats=('siron2',), seed=41,
                                                           inv='belly_plates', closed=False, spec=LAP)))
    plate_jobs.append(('belly', 'lames', belly, dict(faces=[1], pitch=0.5, mats=('siron2',), angle=20, seed=42,
                                                     inv='belly_plates', closed=False, bays=[(4.0, CF), (CA, -5.4)])))
    plate_jobs.append(('bellyc', 'clinker', belly, dict(faces=[1], length=1.1, courses=2, mats=('siron2',), seed=43,
                                                        inv='belly_plates', closed=False, spec=LAP, stations=[CF, CA],
                                                        skip=[(4.0, CF), (CA, -5.4)])))

    # ---------------- fittings ----------------
    rcs_thrusters = {}
    for side in (1, -1):
        sn = 'p' if side > 0 else 's'
        p, n = lower_pt(5.6, side, 0.45)
        rcs_thrusters[('bow', side)] = K.thruster('Q1' + sn, tuple(p), tuple(n), r=0.2, inv='thrusters', note='bow attitude thruster on the lower facet')
        RECESS.append((p, 0.24, 0.2))   # the thruster block: 0.4 long
        p, n = facet_pt(-5.2, side, 0.6)
        rcs_thrusters[('stern', side)] = K.thruster('Q2' + sn, tuple(p), tuple(n), r=0.2, inv='thrusters', note='stern attitude thruster on the upper facet')
        RECESS.append((p, 0.2, 0.05))   # run 22: the courses stop at the thruster block, no bare slab round it
        for i, x in enumerate((-3.0, -3.8, -4.6)):
            p, n = facet_pt(x, side, 0.5)
            K.vent('V%d%s' % (i + 1, sn), tuple(p), tuple(n), 0.5, 0.22, slats=5, inv='vents', note='reactor heat louvre over the reactor room')
            RECESS.append((p, 0.0, 0.13, 0.27))   # run 22: the louvre's own box (0.22 along, 0.5 across): the courses end at its frame
        for i, x in enumerate(((GUN_X[0] + GUN_X[1]) / 2, (GUN_X[2] + GUN_X[3]) / 2)):
            hw = st_at(x)[1]
            K.slit('G%d%s' % (i + 1, sn), (x, side * (hw + 0.004 + PLATE_RISE), BALL_Z), (0, side, 0), 0.14, 0.045, inv='gallery_slits',
                   note='a gun gallery\'s ember slit between two ports')
            RECESS.append((Vector((x, side * hw, BALL_Z)), 0.1))   # run 21: the slit's frame sits in a cut in the courses
        for i, x in enumerate((5.0, 4.1, 3.3, -1.9, -3.6, -4.2, -5.7)):   # run 21: -3.4 moved to -3.6, off the clean band
            p, n = lower_pt(x, side, 0.1) if x > 3 else facet_pt(x, side, 0.06)
            if x in LIT_LAMPS:
                K.lamp('L%d%s' % (i + 1, sn), tuple(p + n * (0.006 + PLATE_RISE)), tuple(n), inv='lamps', note='frost-white running point on the blade\'s edge')
                continue
            part = HP.lamp(0.055)
            next(c for c in part.comps if c['name'] == 'lens')['mat'] = 'dark'
            K._surface_part('L%d%s' % (i + 1, sn), part, tuple(p + n * (0.004 + PLATE_RISE)), tuple(n), (0, 0, 1) if abs(n.z) < 0.7 else (1, 0, 0),
                            'inspection_fittings', 'Unlit inspection fitting', 'lamp', 'designed',
                            'a small hooded fitting with a dark lens (run 19: only two lit lamps a side, as on the Hammer)')
    for i, (x, y) in enumerate(((2.55, 0.62), (2.55, -0.62), (-0.9, 0.66), (-0.9, -0.66))):
        K.hatch('H%d' % (i + 1), (x, y, deck_z(x, y) + 0.04 + FIT_LIFT), (0, -0.05 * (1 if y > 0 else -1), 1), 0.26, round_=True, inv='hatches', note='deck hatch')
    for i, (x, y) in enumerate(((1.5, 0.36), (1.5, -0.36), (-3.4, 0.36), (-3.4, -0.36))):
        K.hatch('H%d' % (i + 5), (x, y, st_at(x)[3] - 0.08 - 0.02 - PLATE_RISE - 0.022), (0, 0, -1), 0.28, round_=True, inv='hatches', note='belly hatch on the armour step')
    K.hatchbox('HB1', (-0.2, 0.6, deck_z(-0.2, 0.6) + PLATE_RISE + 0.015), 0.34, 0.46, 0.16, inv='lift_heads', note='the hoist head over the gun deck: shells up from the shell rooms')
    # run 22: two calm forged deck plates beside the spine block carry the heat-shed marks (Neon's r21 look: the marks
    # straddled a band and a lame step); a dark plate standing just proud of the lames, bevelled, a domed rivet at each corner
    hx_, hy_, hl_, hw_ = HEAT_PADS
    for side in (1, -1):
        V_, F_ = [], []
        y0, y1 = side * (hy_ - hw_ / 2), side * (hy_ + hw_ / 2)
        x0, x1 = hx_ + hl_ / 2, hx_ - hl_ / 2
        bev = .018
        for (xa, xb, ya, yb, h) in ((x0, x1, y0, y1, -.02), (x0, x1, y0, y1, .062 - bev),
                                    (x0 - side * 0 - bev, x1 + bev, y0 + side * bev, y1 - side * bev, .062)):
            for (x_, y_) in ((xa, ya), (xb, ya), (xb, yb), (xa, yb)):
                V_.append((x_, y_, deck_z(x_, y_) + h))
        for r_ in range(2):
            o_ = r_ * 4
            for q in range(4):
                F_.append((o_ + q, o_ + (q + 1) % 4, o_ + 4 + (q + 1) % 4, o_ + 4 + q))
        F_.append((8, 9, 10, 11)); F_.append((3, 2, 1, 0))
        K._obj('S10_heatpad_%s' % 'ps'[side < 0], V_, F_, 'siron2', grp='hull')
        studs = [HP._dome6((x_, y_, deck_z(x_, y_) + .062), (0, 0, 1), .022)
                 for x_ in (x0 - .05, x1 + .05) for y_ in (y0 + side * .05, y1 - side * .05)]
        K._obj('S10_heatpad_%s_rivets' % 'ps'[side < 0], *HP._join(studs), 'sworn', grp='hull')
    K.built.append(dict(id='S10_heatpad', kind='plate', type='plate', inv=['deck_plates'], shaped=True, detailed=True,
                        subs=['slab', 'bevel', 'rivet']))

    # ---------------- colour zones ----------------
    K.colour('black iron plate, frost-white markings (paint stage)', TIP, -TIP, 'whole hull')
    K.colour('ember glow (radiator slats, engine throats, window slits, the lance lens)', TIP, -TIP, 'the spires, the bells, the slits, the lens')
    K.colour('frost-white running points', TIP, -TIP, 'the blade\'s edges')
    K.colour('no rust anywhere, no blue light', TIP, -TIP, 'factions.md Never')

    # ---------------- INSIDE: iron decks, the gun crews' galleries, frames, the reactor, the lance's capacitor room ----------------
    IN = SHELL + 0.04
    B1, B2 = 2.95, -6.05     # the transverse seams (the spearhead's root, the engine section)
    PEEL = -0.75             # B-3's level: the belly plating peels away under the gun deck

    def deck_slab(name, z, x0, x1, inset=0.02, n=6):
        rs = []
        for x in [x0 + (x1 - x0) * i / n for i in range(n + 1)]:
            hw = hw_at(x, z, IN) - inset
            rs.append([(x, hw, z - 0.025), (x, hw, z + 0.025), (x, -hw, z + 0.025), (x, -hw, z - 0.025)])
        K.loft_rings('in_deck_' + name, rs, 'deck', inside=True)
        K.inside.append(dict(kind='deck', name=name, z=z, x=(x1, x0)))

    def frame_at(name, x, zr=None, record=True):
        """a frame ring inside the skin at station x; zr: the heights it keeps, so a frame never straddles a peel plane"""
        ho = half_ring(x, IN); hi = half_ring(x, IN + 0.16)
        fo = ho + [(-y, z) for (y, z) in reversed(ho[1:-1])]
        fi = hi + [(-y, z) for (y, z) in reversed(hi[1:-1])]
        n = len(fo); pts = []
        for kk in range(n):
            a_, b_ = kk, (kk + 1) % n
            for j in range(6):
                t0 = j / 6
                pts.append(((fo[a_][0] + (fo[b_][0] - fo[a_][0]) * t0, fo[a_][1] + (fo[b_][1] - fo[a_][1]) * t0),
                            (fi[a_][0] + (fi[b_][0] - fi[a_][0]) * t0, fi[a_][1] + (fi[b_][1] - fi[a_][1]) * t0)))
        bands = zr or [(-99.0, 99.0)]
        m = len(pts)
        V = [(x + d, y, z) for pair in pts for d in (0.04, -0.04) for y, z in pair]
        keep = [any(all(lo_ <= z <= hi_ for pair in (pts[k], pts[(k + 1) % m]) for _, z in pair)
                    for lo_, hi_ in bands) for k in range(m)]
        F = []
        # Weld neighboring wedges into one collar. End walls belong only at
        # the ends of a partial collar, not between every pair of wedges.
        for k in range(m):
            if not keep[k]:
                continue
            a, b = 4 * k, 4 * ((k + 1) % m)
            F += [(a, b, b + 1, a + 1), (a + 3, b + 3, b + 2, a + 2),
                  (a, a + 2, b + 2, b), (b + 1, b + 3, a + 3, a + 1)]
            if not keep[k - 1]:
                F.append((a + 1, a + 3, a + 2, a))
            if not keep[(k + 1) % m]:
                F.append((b, b + 2, b + 3, b + 1))
        if F:
            used = sorted({i for face in F for i in face})
            remap = {old: new for new, old in enumerate(used)}
            V, F = [V[i] for i in used], [tuple(remap[i] for i in face) for face in F]
            K._obj('in_bh_' + name, V, F, 'frame', inside=True)
            if record:
                K.inside.append(dict(kind='bulkhead', name=name.split('_')[0], x=x))

    def room(name, kind, x0, x1, z0, z1, ymax=None, note=''):
        w = min(hw_at(x, z, IN) for x in (x0, x1, (x0 + x1) / 2) for z in (z0, z1)) - 0.03
        if ymax is not None:
            w = min(w, ymax)
        K.room(name, kind, min(x0, x1), max(x0, x1), -w, w, z0, z1, note=note)

    def side_room(name, kind, x0, x1, z0, z1, y_in, note=''):
        for side in (1, -1):
            w = min(hw_at(x, z, IN) for x in (x0, x1, (x0 + x1) / 2) for z in (z0, z1)) - 0.03
            ya, yb = (y_in, w) if side > 0 else (-w, -y_in)
            K.room('%s_%s' % (name, 'p' if side > 0 else 's'), kind, min(x0, x1), max(x0, x1), ya, yb, z0, z1, note=note)
    def hull_braces(name, x, z_lo, z_hi, y_in):
        """forged radial web gussets bridging internal decks and bays directly into the inner hull skin (clear of B-3)"""
        V, F = [], []
        for side in (1, -1):
            y_out_lo = hw_at(x, z_lo, IN) - 0.025
            y_out_hi = hw_at(x, z_hi, IN) - 0.025
            y_out = min(y_out_lo, y_out_hi)
            if y_out <= y_in + 0.05:
                continue
            ya, yb = (y_in, y_out) if side > 0 else (-y_out, -y_in)
            o = len(V)
            for dx_ in (-0.045, 0.045):
                for y_ in (ya, yb):
                    for z_ in (z_lo, z_hi):
                        V.append((x + dx_, y_, z_))
            F += [
                (o + 0, o + 1, o + 3, o + 2), (o + 4, o + 6, o + 7, o + 5),
                (o + 0, o + 2, o + 6, o + 4), (o + 1, o + 5, o + 7, o + 3),
                (o + 0, o + 4, o + 5, o + 1), (o + 2, o + 3, o + 7, o + 6),
            ]
        if F:
            K._obj('in_bh_' + name, V, F, 'frame', inside=True)

    def reactor_cradles():
        """forged lower pedestals, upper tie piers, and lateral saddles anchoring the reactor barrel to the decks and webs"""
        V, F = [], []

        def add_box(x0_, x1_, y0_, y1_, z0_, z1_):
            o = len(V)
            for x_ in (x0_, x1_):
                for y_ in (y0_, y1_):
                    for z_ in (z0_, z1_):
                        V.append((x_, y_, z_))
            F.extend([
                (o + 0, o + 1, o + 3, o + 2), (o + 4, o + 6, o + 7, o + 5),
                (o + 0, o + 2, o + 6, o + 4), (o + 1, o + 5, o + 7, o + 3),
                (o + 0, o + 4, o + 5, o + 1), (o + 2, o + 3, o + 7, o + 6),
            ])

        for rx in (-3.88, -4.23, -4.57, -4.92):
            add_box(rx - 0.045, rx + 0.045, -0.22, 0.22, -0.36, -0.17)
            add_box(rx - 0.04, rx + 0.04, -0.15, 0.15, 0.09, 0.34)
            for side in (1, -1):
                ya, yb = (0.19, 0.72) if side > 0 else (-0.72, -0.19)
                add_box(rx - 0.04, rx + 0.04, ya, yb, -0.13, 0.04)
        if F:
            K._obj('in_bh_reactor_cradles', V, F, 'frame', inside=True)

    def spine_conduits():
        """segmented longitudinal spine power trunks, overhead pipes, mezzanine catwalks, and vertical tie stanchions
        (all strictly above PEEL + 0.35 inside B2..B1 and segmented <= 0.42u along X so death cuts tear cleanly)"""
        VF, FF = [], []
        VM, FM = [], []
        VD, FD = [], []

        def add_seg_box(V_, F_, x0_, x1_, y0_, y1_, z0_, z1_, max_seg=0.40):
            if x1_ <= x0_ + 1e-4 or y1_ <= y0_ + 1e-4 or z1_ <= z0_ + 1e-4:
                return
            ns = max(1, int(math.ceil((x1_ - x0_) / max_seg)))
            for k in range(ns):
                xa = x0_ + (x1_ - x0_) * k / ns
                xb = x0_ + (x1_ - x0_) * (k + 1) / ns
                o = len(V_)
                for x_ in (xa, xb):
                    for y_ in (y0_, y1_):
                        for z_ in (z0_, z1_):
                            V_.append((x_, y_, z_))
                F_.extend([
                    (o + 0, o + 1, o + 3, o + 2), (o + 4, o + 6, o + 7, o + 5),
                    (o + 0, o + 2, o + 6, o + 4), (o + 1, o + 5, o + 7, o + 3),
                    (o + 0, o + 4, o + 5, o + 1), (o + 2, o + 3, o + 7, o + 6),
                ])

        # Longitudinal overhead and deck-side conduit runs flanking the central gun-deck passage (x = -3.50..+2.82)
        for side in (1, -1):
            for (yc, zc, hy, hz) in (
                (0.11, 0.28, 0.024, 0.024),
                (0.145, 0.22, 0.020, 0.020),
                (0.125, -0.28, 0.026, 0.024),
                (0.47, 0.25, 0.024, 0.024),
                (0.47, -0.25, 0.024, 0.024),
            ):
                ya, yb = (yc - hy, yc + hy) if side > 0 else (-yc - hy, -yc + hy)
                add_seg_box(VM, FM, -3.52, 2.82, ya, yb, zc - hz, zc + hz)
            # Bow conduit trunks feeding the lance capacitor room behind B-1 (x = 3.16..5.30)
            for zc in (0.18, -0.02, -0.28):
                yc = 0.22
                w_safe = min(hw_at(5.30, zc, IN), hw_at(3.16, zc, IN)) - 0.08
                if w_safe > 0.14:
                    yc = min(yc, w_safe - 0.03)
                    ya, yb = (yc - 0.022, yc + 0.022) if side > 0 else (-yc - 0.022, -yc + 0.022)
                    add_seg_box(VM, FM, 3.16, 5.30, ya, yb, zc - 0.022, zc + 0.022)
            # Aft coolant & plenum feeder trunks spanning reactor through engine room (x = -5.85..-3.55)
            for (yc, zc) in ((0.44, 0.26), (0.52, -0.26), (0.34, 0.48)):
                w_safe = min(hw_at(-5.85, zc, IN), hw_at(-3.55, zc, IN)) - 0.08
                if w_safe > yc + 0.03:
                    ya, yb = (yc - 0.025, yc + 0.025) if side > 0 else (-yc - 0.025, -yc + 0.025)
                    add_seg_box(VM, FM, -5.85, -3.55, ya, yb, zc - 0.025, zc + 0.025)
            # Multi-level intermediate mezzanine catwalk decks at z = 0.01 between gun deck and upper deck
            # so a broken midship cavity unmistakably reads as multi-tier warship structure.
            for (xa, xb, y_in, y_out) in (
                (1.10, 2.78, 0.16, 0.48),
                (-0.55, 0.98, 0.16, 0.48),
                (-3.05, -0.70, 0.16, 0.48),
                (-3.50, -3.14, 0.16, 0.72),
            ):
                ya, yb = (y_in, y_out) if side > 0 else (-y_out, -y_in)
                add_seg_box(VD, FD, xa, xb, ya, yb, -0.012, 0.022, max_seg=0.40)

        # Transverse passage ceiling cross-ribs, vertical stanchions, and spine deck cross-beams
        for x in (2.72, 2.30, 1.85, 1.40, 0.95, 0.50, 0.05, -0.40, -0.85, -1.30, -1.75, -2.20, -2.65, -3.10, -3.48):
            # Overhead rib beam spanning the central passage & bays
            add_seg_box(VF, FF, x - 0.032, x + 0.032, -0.50, 0.50, 0.285, 0.345)
            # Lower deck cross-rib across the passage floor
            add_seg_box(VF, FF, x - 0.030, x + 0.030, -0.50, 0.50, -0.345, -0.295)
            # Vertical stanchions framing the central corridor and supporting the mezzanine catwalks
            for side in (1, -1):
                for yc in (0.145, 0.475):
                    ya, yb = (yc - 0.024, yc + 0.024) if side > 0 else (-yc - 0.024, -yc + 0.024)
                    add_seg_box(VF, FF, x - 0.028, x + 0.028, ya, yb, -0.34, 0.34)
        # Vertical power-riser columns linking the gun deck through the upper deck to the dorsal trunk
        for x in (2.35, 1.45, 0.55, -0.35, -1.25, -2.15, -3.05, -3.95, -4.85):
            for side in (1, -1):
                w_up = hw_at(x, 0.56, IN) - 0.07
                if w_up > 0.24:
                    yc = min(0.32, w_up - 0.04)
                    ya, yb = (yc - 0.028, yc + 0.028) if side > 0 else (-yc - 0.028, -yc + 0.028)
                    add_seg_box(VM, FM, x - 0.028, x + 0.028, ya, yb, 0.37, 0.58)
        if FF:
            K._obj('in_bh_spine_ribs', VF, FF, 'frame', inside=True)
        if FM:
            K._obj('in_bh_spine_conduits', VM, FM, 'machinery', inside=True)
        if FD:
            K._obj('in_bh_mid_mezzanine', VD, FD, 'deck', inside=True)

    def corridor_lamps():
        """localized warm amber emergency bulkhead sconces & recessed conduit lamps facing fore/aft/upward
        at key stations so broken cavities show crisp warm internal illumination at cam 26 and cam 170"""
        import kit as _kit
        _kit.MATS.setdefault('vigil_lamp', ((1.0, 0.36, 0.08), 0.34))
        VH, FH = [], []
        VL, FL = [], []

        def add_sconce(cx, cy, cz, u, n, hx, hy, depth):
            c = Vector((cx, cy, cz))
            u = Vector(u).normalized()
            n = Vector(n).normalized()
            v = n.cross(u).normalized()
            corners = ((-1, -1), (1, -1), (1, 1), (-1, 1))
            def loop(ax, ay, az):
                return [tuple(c + u * (a * ax) + v * (b * ay) + n * az) for a, b in corners]
            # Iron bezel
            oh = len(VH)
            VH.extend(loop(hx, hy, 0.0) + loop(hx * 0.90, hy * 0.88, depth))
            FH.append((oh + 3, oh + 2, oh + 1, oh + 0))
            for ii in range(4):
                jj = (ii + 1) % 4
                FH.append((oh + ii, oh + jj, oh + 4 + jj, oh + 4 + ii))
            # Proud warm diffuser lens (quad faces only -> clean 0..1 diffuser UV in interior_kit.py)
            ol = len(VL)
            VL.extend(loop(hx * 0.72, hy * 0.56, depth * 0.45) + loop(hx * 0.72, hy * 0.56, depth * 1.25))
            for ii in range(4):
                jj = (ii + 1) % 4
                FL.append((ol + ii, ol + jj, ol + 4 + jj, ol + 4 + ii))
            FL.append((ol + 4, ol + 5, ol + 6, ol + 7))

        # Fore- and aft-facing bulkhead sconces flanking the central spine & machinery bays (visible straight into B-1 / B-2 breaks)
        for x in (2.68, 1.95, 1.20, 0.45, -0.30, -1.05, -1.80, -2.55, -3.38, -4.15, -4.95):
            for side in (1, -1):
                for face_x in (1, -1):
                    # Gun deck bulkhead sconce at upper-mid height
                    add_sconce(x + face_x * 0.036, side * 0.30, 0.14, (0, 1, 0), (face_x, 0, 0), 0.068, 0.034, 0.020)
                # Side gallery wall lamp tilted slightly upward for cam 26 / cam 170 top-oblique views
                if hw_at(x, 0.16, IN) > 0.76:
                    add_sconce(x, side * 0.66, 0.16, (1, 0, 0), (0, -side * 0.85, 0.52), 0.085, 0.032, 0.020)
            # Overhead corridor strip lamp under the upper deck slab facing down/fore-aft
            add_sconce(x, 0.0, 0.33, (0, 1, 0), (0, 0, -1), 0.075, 0.035, 0.018)
            # Upper deck bulkhead sconce visible when dorsal hull is torn
            if hw_at(x, 0.50, IN) > 0.38:
                for side in (1, -1):
                    add_sconce(x + 0.035, side * 0.24, 0.49, (0, 1, 0), (1, 0, 0), 0.055, 0.026, 0.016)
        # Bow capacitor & stores aft-facing sconces visible when the bow separates at B-1
        for x in (3.30, 4.10, 4.85):
            for side in (1, -1):
                if hw_at(x, 0.18, IN) > 0.32:
                    add_sconce(x - 0.035, side * 0.20, 0.18, (0, 1, 0), (-1, 0, 0), 0.058, 0.028, 0.018)
                if hw_at(x, -0.34, IN) > 0.30:
                    add_sconce(x - 0.035, side * 0.18, -0.34, (0, 1, 0), (-1, 0, 0), 0.052, 0.026, 0.016)
        if FH:
            K._obj('in_bh_corridor_lamp_bezels', VH, FH, 'frame', inside=True)
        if FL:
            K._obj('in_bh_corridor_lamps', VL, FL, 'vigil_lamp', inside=True)

    # decks: the bow deck (the lance's capacitor room over it), the gun deck and the upper deck between the seams, clear of both
    deck_slab('bow', -0.1, 5.5, 3.1)
    deck_slab('upper', 0.36, 2.86, -5.9); deck_slab('gun', -0.36, 2.86, -3.52, inset=0.04)
    deck_slab('main_aft', -0.36, -3.52, -5.9)
    for i, x in enumerate((5.4, 4.7, 3.95, 3.25, 2.75, 2.05, 1.35, 0.65, -0.05, -0.75, -1.45, -2.15, -2.85, -3.45, -4.10, -4.75, -5.35, -5.85)):
        if B2 < x < B1:   # the whole B-1 to B-2 compartment the peel weakens: the frames stop well above it
            frame_at('F%d_upper' % i, x, zr=[(PEEL + 0.35, 99.0)])
        else:
            frame_at('F%d' % i, x)
    # Structural radial tie webs, spine conduits, mezzanine catwalks, and reactor cradles anchoring midship galleries,
    # upper bays, and reactor to the inner hull skin (all strictly above PEEL + 0.35 inside B2..B1).
    for i, x in enumerate((2.45, 1.75, 1.05, 0.35, -0.35, -1.05, -1.75, -2.45, -3.15)):
        hull_braces('web_mid_%d' % i, x, -0.32, 0.32, 0.72)
    for i, x in enumerate((-3.75, -4.35, -4.95, -5.55)):
        hull_braces('web_react_%d' % i, x, -0.34, 0.30, 0.68)
    for i, x in enumerate((2.40, 1.50, 0.60, -0.30, -1.20, -2.10, -3.00, -3.90, -4.80)):
        hull_braces('web_up_%d' % i, x, 0.38, 0.54, 0.50)
    reactor_cradles()
    spine_conduits()
    corridor_lamps()
    room('lance_capacitors', 'machinery', 5.4, 3.15, -0.04, 0.42, note='the Oath lance\'s capacitor room: the trunk\'s charge banks behind the emitter')
    room('bow_stores', 'hold', 5.2, 3.15, -0.6, -0.15, note='bow stores and the bow thrusters\' feeds')
    side_room('gun_gallery', 'gallery', 2.82, -3.1, -0.31, 0.3, 0.78, note='the gun crews\' galleries behind the ports, ember-lit: the old manual gun deck (lore 2.5)')
    for suffix, y0, y1 in (('p', 0.5, 0.74), ('s', -0.74, -0.5)):
        K.room('shell_rooms_' + suffix, 'magazine', -3.05, 2.80, y0, y1, -0.3, 0.08, note='the battery shell room inboard of the gun gallery')
    room('gun_deck_passage', 'crew', 2.82, -3.1, -0.31, 0.3, ymax=0.13, note='long centre passage between the crew bays')
    # Fill forward and aft midship core bays right up to B-1 (2.95) and the reactor bulkhead (-3.6) so no hollow air void opens.
    K.room('capacitor_bank_p', 'machinery', 1.05, 2.80, 0.16, 0.46, -0.31, 0.30, note='forward gunnery capacitor banks and targeting relays behind B-1')
    K.room('fire_plot', 'bridge', -0.55, 1.00, 0.16, 0.46, -0.31, 0.30, note='the broadside plotting room (no AI: plotted by hand)')
    K.room('crew_port_aft', 'crew', -3.10, -0.60, 0.16, 0.46, -0.31, 0.30, note='port gun crews\' ready bay and damage-control lockers')
    K.room('fwd_hoist_s', 'bridge', 1.05, 2.80, -0.46, -0.16, -0.31, 0.30, note='forward hoist director and fire-control bay behind B-1')
    K.room('shell_hoist_s', 'machinery', -0.65, 1.00, -0.46, -0.16, -0.31, 0.30, note='midship hydraulic shell-hoist machinery and power relays')
    K.room('crew_mid', 'crew', -3.10, -0.70, -0.46, -0.16, -0.31, 0.30, note='crew berths alongside the passage')
    # Bridge the aft midship transfer bay (-3.55..-3.12) directly into the reactor compartment.
    K.room('conduit_aft_p', 'machinery', -3.55, -3.12, 0.16, 0.78, -0.31, 0.30, note='port reactor feeder bus and power distribution manifold')
    K.room('conduit_aft_s', 'machinery', -3.55, -3.12, -0.78, -0.16, -0.31, 0.30, note='starboard reactor feeder bus and power distribution manifold')
    K.room('aft_bulkhead_watch', 'crew', -3.55, -3.12, -0.14, 0.14, -0.31, 0.30, note='aft bulkhead watch lock between midship passage and reactor')
    room('upper_rooms', 'crew', 2.82, -1.2, 0.4, 0.62, note='the gunners\' mess and the chalk wall where the names go up before launch')
    room('command', 'bridge', -1.4, -2.2, 0.4, 0.62, note='the command deck under the spine block\'s slits')
    room('plenum', 'machinery', -2.3, -5.7, 0.4, 0.62, note='the heat plenum feeding the spire line')
    room('reactor', 'core', -3.6, -5.2, -0.34, 0.3, ymax=0.75, note='the reactor: its heat goes up through the plenum into the spires (hp_core)')
    side_room('coolant', 'machinery', -3.6, -5.2, -0.34, 0.28, 0.82, note='coolant pumps either side of the reactor')
    room('engine_room', 'engroom', -5.35, -5.9, -0.34, 0.3, note='the engine room and the two drives\' feeds')
    K.armour('upper facets and deck', 0.16, 'forged plate over the galleries')
    K.armour('broadside band and lips', 0.2, 'the gun deck face, the heaviest belt')
    K.armour('spearhead', 0.22, 'solid forged layers toward the point round the lance')
    K.armour('belly and armour step', 0.16, '')
    K.armour('spine block', 0.14, 'it snaps off with the spires')
    # seams (factions.md "How it breaks": along the gun decks, the hull splits lengthwise between deck rows; the spire line snaps
    # off as one piece; R226: no machine on a seam; a long seam stays inside one transverse compartment)
    reach = 2 * max(r[1] for r in ST)
    K.break_line('B-1', B1, 'the spearhead tears from the gun deck at its root, the lance and its capacitor room going with it',
                 path=[(B1, reach), (B1, 0.8), (3.1, 0.3), (2.85, -0.2), (3.02, -0.7), (B1, -reach)])
    K.break_line('B-2', B2, 'the engine section tears from the reactor section, behind the spire line',
                 path=[(B2, reach), (-6.0, 0.9), (-6.12, 0.3), (-6.02, -0.3), (-6.1, -0.9), (B2, -reach)])
    K.break_line('B-3', 0.0, 'under the gun deck: the belly plating peels away below the galleries and their shell rooms',
                 path=[(2.6, PEEL), (1.0, PEEL + 0.02), (-0.8, PEEL - 0.02), (-2.2, PEEL + 0.01), (-3.3, PEEL)], kind='long')
    K.break_line('B-4', -3.6, 'the spire line snaps off as one piece, the spine block tearing along its root',
                 path=[(-1.4, SPZ - 0.2), (-2.8, SPZ - 0.21), (-4.4, SPZ - 0.2), (-5.9, SPZ - 0.21)], kind='long')
    K.inside.append(dict(kind='note', name='insides', note='Full interiors throughout the hull (R215), hidden until a piece breaks: iron decks, ember-lit gun galleries, frames, the reactor, the lance\'s capacitor room. Sunward breaks along the gun decks (factions.md); deaths blow it apart unevenly (R186).'))
    K.point('core', 'hp_core', (-4.4, 0, -0.25))
    # four breach anchors (Cruiser base 4, Sunward +0), in the contract's layout for 4 (hardpoints.breach_layout: prow port,
    # mid starboard, mid port, eng starboard), each on open plating. Stage 7 (export7.py authored) needs each one 0.03 ship
    # lengths (0.43) clear of every part within 0.04 lengths of where it is placed, and 0.05 lengths (0.72) from the anchors
    # before it measured in x and height only. R540: move the port prow anchor down
    # to the lower cheek where the new strakes leave clearance from the battery.
    for i, (x, z, sec, side) in enumerate(((4.57, BALL_Z - 0.67, 'prow', 1), (0.2, BALL_Z - 0.45, 'mid', -1), (1.0, BALL_Z + 0.15, 'mid', 1),
                                           (-3.5, BALL_Z - 0.3, 'eng', -1))):
        K.point('breach', 'hp_breach_%d' % i, (x, side * hw_at(x, z), z), side='port' if side > 0 else 'stbd', section=sec, note='on open side plating')
    for i, side in enumerate((1, -1)):
        p, n = lower_pt(5.6, side, 0.45)
        t_bow = rcs_thrusters.get(('bow', side)) or {}
        K.point('rcs', 'hp_rcs_%d' % i, tuple(p), side='port' if side > 0 else 'stbd',
                mouths=t_bow.get('mouths'), mouth_dir=t_bow.get('mouth_dir'), radius=t_bow.get('bore_radius'))
        p, n = facet_pt(-5.2, side, 0.6)
        t_stern = rcs_thrusters.get(('stern', side)) or {}
        K.point('rcs', 'hp_rcs_%d' % (i + 2), tuple(p), side='port' if side > 0 else 'stbd',
                mouths=t_stern.get('mouths'), mouth_dir=t_stern.get('mouth_dir'), radius=t_stern.get('bore_radius'))
        hw = st_at(-3.0)[1]
        K.point('board', 'hp_board_%d' % i, (-3.0, side * hw, BALL_Z), side='port' if side > 0 else 'stbd')
        # run 19: the boarding point is a real hatch in a forged round collar (the Hammer's cue), not bare plating
        bp, bn = Vector((-3.0, side * hw, BALL_Z)), Vector((0, side, 0))
        # run 22: the collar seats on a recessed riveted pad (BOARD_PAD, plated above) instead of burying a lame's lip;
        # its hidden inner shank ties through the 0.16 hull shell to the relieved midship inner liner (contact_check)
        collar = K.cyl('board_collar_%d' % i, tuple(bp - bn * 0.17), tuple(bp + bn * 0.05), 0.19, 'siron2', r1=0.172, n=16, grp='hull')
        K.mass('Boarding collar %s' % ('port' if side > 0 else 'starboard'), collar, 'forged flank flange')
        K.hatch('BOARD%d' % i, tuple(bp + bn * 0.05), tuple(bn), 0.27, 0.22, inv='boarding',
                note='the boarding hatch at hp_board, seated in its collar')

    for m_ in getattr(HP, 'METALLIC', ()):
        if m_ in bpy.data.materials:
            bpy.data.materials[m_].node_tree.nodes['Principled BSDF'].inputs['Metallic'].default_value = 0.3
    # Run 21 (Direction A): the lames and courses are cut only by true recesses (RECESS: the guns, louvres, thrusters, the
    # drums, the gallery slits, the boarding collars and the cheek housings' footprint), in their own lane, never dropped
    # whole; bolt-on fittings (lamps, hatches, the hoist head, braces, spire roots) sit on the lames, FIT_LIFT proud.
    for nm_, kind, rs_, spec in plate_jobs:
        clear = ((CHEEK_RECESS if spec.get('cheek') else RECESS) if spec.get('clear', True) else []) + spec.get('under', [])
        # run 22: every lip is part of its own plate; the lames carry no rivets (they were sub-pixel at camera 26), the
        # lapped courses a row of larger domed rivets on every lap seam
        common = dict(mats=spec['mats'], closed=spec.get('closed', True), seed=spec['seed'], clear=clear, merge_lips=True,
                      spec=spec.get('spec'))
        if kind == 'lames':
            acc, (LV, LF), (RV, RF), laid = HP.scale_lames(rs_, spec['faces'], spec['pitch'], bays=spec.get('bays'),
                                                           angle=spec.get('angle', 26), vrange=spec.get('vrange'), rivets=False,
                                                           **common)
        else:
            acc, (LV, LF), (RV, RF), laid = HP.clinker(rs_, spec['faces'], spec['length'], spec['courses'],
                                                       stations=spec.get('stations'), vrange=spec.get('vrange'),
                                                       splits=spec.get('splits'), skip=spec.get('skip', ()),
                                                       accent_mat=spec.get('accent_mat'), **common)
        for m_, (V_, F_) in acc.items():
            if V_:
                K._obj('S10_%s_plates_%s' % (nm_, m_), V_, F_, m_, grp='hull')
        if LV:
            K._obj('S10_%s_lips' % nm_, LV, LF, 'sworn', grp='hull')
        if RV:
            K._obj('S10_%s_rivets' % nm_, RV, RF, 'sworn', grp='hull')
        K.built.append(dict(id='S10_%s_plates' % nm_, kind='lame' if kind == 'lames' else 'plate', type='plate', inv=[spec['inv']],
                            shaped=True, detailed=laid > 0, subs=['slab', 'step', 'bevel', 'rivet']))

    # the collars (telescoping, steel over a dark saddle) and the dark clean bands (one riveted strap): transverse breaks
    run_top = [8, 9, 10, 11, 12, 13, 0, 1, 2, 3, 4, 5]
    for tag, (cx, cw, crise), faces in (('bow', BOW_COLLAR, run_top), ('stern', STERN_COLLAR, list(range(14)))):
        tiers, (RV, RF) = HP.collar_band(ring, cx, cw, crise, faces, tiers=2, rivet_r=.022, rivet_pitch=.15, dome=True)
        for t_, (V_, F_) in enumerate(tiers):
            K._obj('S10_collar_%s_%d' % (tag, t_), V_, F_, ('siron2', 'sun_gold')[t_], grp='hull')
        K._obj('S10_collar_%s_rivets' % tag, RV, RF, 'sworn', grp='hull')
        K.built.append(dict(id='S10_collar_%s' % tag, kind='band', type='plate', inv=['collars'], shaped=True, detailed=True,
                            subs=['saddle', 'band', 'rivet']))
    for i, cx in enumerate(CLEAN_BANDS):
        # run 22: a burnished band on a wide dark saddle, its dark borders the recess either side (cam 170 macro breaks)
        for tag, faces in (('top', [11, 12, 13, 0, 1, 2]), ('lowp', [4, 5]), ('lows', [8, 9])):
            tiers, (RV, RF) = HP.collar_band(ring, cx, BAND_W, BAND_RISE, faces, tiers=2, rivet_r=.022, rivet_pitch=.15, dome=True)
            K._obj('S10_band%d_%s' % (i, tag), *tiers[0], 'siron2', grp='hull')
            K._obj('S10_band%d_%s_cap' % (i, tag), *tiers[1], 'sun_gold', grp='hull')
            K._obj('S10_band%d_%s_rivets' % (i, tag), RV, RF, 'sworn', grp='hull')
        K.built.append(dict(id='S10_band%d' % i, kind='band', type='plate', inv=['collars'], shaped=True, detailed=True,
                            subs=['saddle', 'band', 'rivet']))
    # riveted steel rails down the deck edge and the chine chamfers, bow to stern
    for face in (1, 12, 5, 8):
        (V_, F_), (RV, RF) = HP.edge_rail(skin, face, 6.3, -6.45, rivet_r=.02, rivet_pitch=.34, dome=True)
        K._obj('S10_rail_%d' % face, V_, F_, 'sun_gold', grp='hull')
        K._obj('S10_rail_%d_rivets' % face, RV, RF, 'sworn', grp='hull')
    # foundry bronze (Direction A, restrained): a bezel round each battery port and a collar at each spire root
    for side in (1, -1):
        for i, x in enumerate(GUN_X):
            hw = st_at(x)[1]
            K._obj('S10_portbezel_%s%d' % ('ps'[side < 0], i + 1),
                   *HP.bronze_ring((x, side * hw, BALL_Z), (0, side, 0), 0.325, 0.385, 0.034, up=(0, 0, 1), reach=0.2),
                   'sbronze', grp='hull')
    # each spire's root socket (0.67 long, 0.46 across) is clamped by a bronze cheek plate on either flank
    for i, (x, h, prof) in enumerate(SPIRES):
        for sgn in (1, -1):
            y0 = sgn * 0.235
            K._obj('S10_spirecollar_%d%s' % (i + 1, 'ps'[sgn < 0]),
                   *HP._wbox(x - 0.29, x + 0.29, min(y0, y0 + sgn * 0.045), max(y0, y0 + sgn * 0.045), SPZ - 0.02, SPZ + 0.075),
                   'sbronze', grp='hull')

    # ---------- changed from the picture (designer's decisions, R207, R233, R236) ----------
    K.change('The bow is one spearhead point carrying the Oath lance in a heavy forged round collar (about a third of the concept\'s opening): one emitter in the point, a dark bore, a small ember lens deep inside',
             'designs.md: "the beauty\'s spearhead reads as a shallow fork around the emitter (build one point, emitter in its face)"; the Board\'s brief: one emitter set into the bow point, never a big glowing disc')
    K.change('Four battery ports a side in one row at 38 / 47 / 56 / 65 percent, not the pictures\' two rows of three',
             'data.js battery fires 4 shots a volley, one port per shot (designs.md table, the family battery pattern on S8; R241 SPLIT rule); the ports are big with heavy proud collars and ember gallery slits between them (Board rev 1 note)')
    K.change('Five spires, not seven, about 70 percent of the table\'s heights (tallest 1.2 over the spine block, against 1.7), set close in one tight row at 66 to 86 percent, ember in the slats (the shared radiator from issue 1158), so the spire is not a whole lit tower',
             'designs.md table (5 spires); Ryan, Nov 19 2026 (R331): "can we scale down the giant radiator/orange towers on each ship a bit too?"; the ember shows in the slats, not as a whole lit tower')
    K.change('The paired cheek housings on the upper facets either side of the lance trunk are the lance\'s capacitor banks',
             'designs.md chair ruling: the faction\'s "one heavy pair at the bow" is met in form by the emitter and its paired cheek housings')
    K.change('The two engines are bells on short riveted drums (1.2 across, offsets 0.8), glowing ember, no flame plume',
             'designs.md table; in game the bells glow ember and the game draws the plume (ships.md 0.2 (5))')
    K.change('No deck turrets: the crowned deck stays clean except the power trunk, one hoist head and four hatches',
             'data.js penitent has no turret slot (designs.md: "the crowned deck stays clean"; R241: no decorative weapons)')
    K.change('The hull is widest at the stern third (2.9, 3.0 over the gun deck lips, at 68 percent); with the battery ports, their proud collars and short barrels the outline reaches 4.15 at the guns (the barrels kept short so the ports read as deep round openings, as the concept draws them)',
             'designs.md: beam 3.0 at about 68 percent; factions.md: widest at the stern third')
    K.change('A raised plated dorsal ridge runs from the lance back to the spine block, tapering low before the command slits',
             'the concept\'s strongest line (the Board\'s rev 1 note); it is the lance\'s power trunk, and it ends low so the bridge slits keep their view')
    K.change('Attitude thrusters, deck and belly hatches, a hoist head, heat louvres, ember slits, frost running points and a belly armour step added',
             'a ship in space needs thrusters and access; the reactor needs louvres; the pictures show no underside; every part has a job (R221)')
    K.change('Transverse breaks at the spearhead root (30 percent) and behind the spire line (B-2); the gun deck peel and the spire line peel sit in the one compartment between',
             'factions.md "How it breaks" (lengthwise between deck rows, the spire line as one piece); the build contract keeps every long seam inside one transverse compartment, and the spire line overlaps the gun deck stations on this hull')
    K.change('B-3 peels the belly plating below the gun deck, the liner is relieved along that seam and at both joints, frames between the breaks stop above it, and the keel deck and ballast tanks are gone',
             'the first peel sat on the sloped lower hull and tore through the liner and the rooms behind it, so the death check found 411 inside faces on the outer hull; the S8 liner relief and a clear belly bring that to 0')
    K.change('The gun crew bays open onto a centre passage. Room boxes give way to forged plates, bulkhead throats, machinery and service looms inside the original shell',
             'INT-SUN (issue 2966): a cut or breach shows through the same physical rooms, not a filled-in section')
    K.change('The battery ports are S8\'s heavy broadside mount (forged surround, ball mantlet, a real barrel) scaled to the hull (14.5 / 27, then 1.2 times on Ryan\'s "slightly bigger")',
             'Ryan, Nov 20 2026: the concept\'s open tube ports read as torpedo tubes in game; he picked S8\'s gun mounts "sized appropriately for the ship size", which also ties the Vigil to S8\'s family')
    K.open_item('The belly is designed here; the concept shows no underside')
    K.open_item('Frost-white markings are paint (the Sunward stack), not modelled; the half-sun is the sculpted crest alone here: the deck has no clear panel for the modelled plaque (kit warm_shell, issue 3829)')


INV_NOTES = {}
