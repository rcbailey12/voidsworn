# The Glasswright (`ithar`) paint stack (issue 1183, R337; R333: one home, every Glasswright sheet ship uses it).
#
# What it must show (Ryan, Nov 18 2026: "glass like, so almost reflective", no wear; R337 Nov 19: the approved CD5 concept):
#   pearl   opaque, pearly white to warm champagne ribbons, highly reflective with a soft iridescent sheen, fine silk lines
#           along the ribbon; NO transmission, NO wear, NO grime
#   silver  fine bright silver lines along every ribbon edge
#   mosaic  leaf panels of small faceted cells, saturated amber, violet and green, glowing from inside, dark leading between
#           cells and a few sparkles; the main colour of the ship
#   gem     the round optics and stern lenses: faceted, glowing stones (violet for the drives)
#   tip     the forward lance tips: hot orange points
# Never see-through: every intact-hull material here has Transmission 0, so no interior can show (R337, the drift of 1058
# runs 2 to 6 was reading "glass" as clear glass).
#
# Colours SAMPLED from the approved concept docs/ship_pipeline/build_sheets/ithar_CD5/concept.jpg (k-means, pixels brighter
# than 40, sample_concept() below repeats it), sRGB as lit in the picture:
#   pearl  (250,239,238) 36%, (220,201,207) 21%, (186,166,170) 21%, (151,130,132) 22%   (low saturation, mean above 120)
#   amber  (226,155,88), (173,105,55), (122,60,19)      28% of the lit pixels: the dominant panel colour
#   violet (210,138,222), (155,71,151), (104,29,85)      8%
#   green  (172,200,92), (109,137,51), (66,90,17)       4%
# Panel weights follow those shares, with violet and green lifted so they still read at battle size (amber 55, violet 27,
# green 18). The concept is never projected: colours are numbers here, where each sits is the ship's geometry.
#
# This file builds the Cycles review materials the sheet renders with, and records the same values (LOOK) for the bake and
# the game material (look.gd authored_look, R329: Godot must not override them with older caps).
import math

def srgb(c):
    c = c / 255.0
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def lin(rgb, gain=1.0):
    return tuple(min(1.0, srgb(c) * gain) for c in rgb)


CONCEPT = dict(
    pearl=[(250, 239, 238), (220, 201, 207), (186, 166, 170)],
    amber=[(226, 155, 88), (173, 105, 55), (122, 60, 19)],
    violet=[(210, 138, 222), (155, 71, 151), (104, 29, 85)],
    green=[(172, 200, 92), (109, 137, 51), (66, 90, 17)],
)
# Ryan Nov 21 1:45 PM CT (1415G sheets): "tone down red and amber with a bit more blue and green and purple". Amber drops
# from 55 to 32 and turns golden rather than red; a sapphire blue joins the palette.
PALETTE = ('amber', 'violet', 'green', 'blue')
WEIGHTS = (32, 26, 22, 20)

# The glowing panel colour (PANEL; GLOW below is the bake's list of glowing stone zones): the concept's bright tone pushed to
# full saturation (the panel glows, so it carries its own light). Round 5: emerald, not lime.
PANEL = dict(amber=(0.90, 0.32, 0.02), violet=(0.42, 0.02, 0.95), green=(0.03, 0.55, 0.10), blue=(0.04, 0.28, 1.0))
# Round 5 (outside read, Nov 19: "flat orange, purple and lime gravel"): each panel is lit from behind, so its colour runs
# from a DEEP tone at the lead border to a HOT tone in the middle (parts.mosaic_tint writes the graded colour per vertex).
# Stored light, the seafoam of the faction's data glow #9fffd2 (issue 1415: the fleet hulls' cleft, star torpedo, hangar floor).
LIGHT = (0.35, 1.0, 0.64)
BEAM = (1.0, 0.97, 0.92)          # the lance's white beam core
# Issue 3957 (Neon R547 on #3245, Ryan Dec 14 2026; Ryan Dec 13 on #3904: "glasswrights should be white or silver"): the stern
# drive optics were lilac (0.62/0.78/0.80, 0.42/0.62/0.62, 1.0) and baked into a flat pale-lavender pancake in the game light.
# The drive is white and silver glass now: a cool silver deep lens, a near-white rose-cut face and a warm white bloom.
DRIVE = dict(deep=(0.12, 0.18, 0.26), cut=(0.58, 0.72, 0.88), core=(1.0, 0.97, 0.92))
# Issue 3957: the lances and the shard needles keep the hull's pearl to the tip, with a faint amethyst glass cast toward it
# (at most LANCE_TINT of LANCE_GLASS). The old bake took them to 100% PANEL violet past x 0.48, which baked GL1's and GS1's
# bow shard needles into flat solid purple plastic.
LANCE_GLASS = (0.60, 0.50, 0.88)
LANCE_TINT = 0.14
# Issue 3957 (Neon R547: the CD5 knot's chalk-white value fought the pearl): a mesh tagged gw_knot (weapons.tracking) mixes
# KNOT_MIX toward the warm deep pearl strand tone and keeps half its bright silver line; an untagged mesh reads 0, unchanged.
KNOT_MIX = 0.45
# Warming round (issue 1282, Ryan Nov 20: "put it in, then warm it up"): deep tones lifted so the panel edges glow too.
TONES = dict(amber=((0.46, 0.12, 0.0), (1.0, 0.58, 0.10)),      # Nov 21: golden, less red
             violet=((0.18, 0.01, 0.45), (0.66, 0.14, 1.0)),
             green=((0.01, 0.24, 0.04), (0.24, 0.82, 0.06)),
             blue=((0.01, 0.05, 0.38), (0.12, 0.48, 1.0)))
# The bake marks its materials authored_look (shared paint_stack.py), so godot/render/look.gd keeps these values instead of
# applying the faction's older read caps (R329). No soft-rim mark: the pearl's own shine is the look.
AUTHORED_LOOK = True
CONTRAST_PILOT = dict(
    armour=('gw_pearl', 'gw_lance'),
    part_armour=('gw_pearl', 'gw_lance'),
    recess=('gw_smoke',),
    shadow=.62,
    # Gentle neutral pearl value support keeping I8_37 warm white luminous, glossy, and free of wear or grime.
    steps=((-.24, -.12), (.14, .26)),
    gains=(.88, 1.00, 1.10),
)
SOFT_RIM = False
# Ship exteriors Wave 1 step 1 (issue 2409, plan contrib/opus/plans/ship_exteriors_plan.md): the two-sided PBR split. Every
# Glasswright surface is either on the metal side (the pearl shell 0.65, the silver lines and the lead between the stones 1.0)
# or genuinely not (the glass stones, the drive gems, the smoked lining, all 0.0; the cut drive gem was 0.4 and the dim inside
# fallback 0.2). The pearl stays at R431's approved 0.65: the cloud proof at 0.86 (rev 1) greyed the I8_37 warm white and lost
# its diffuse glow under the key light, so PEARL_METAL and PEARL_LIFT (linear gain on its tones) are the two dials the pilot
# picture in the game light tunes, never a ship-by-ship lift.
PEARL_METAL = 0.65
PEARL_LIFT = 1.0
# Wave 1 step 2 (Ryan, Nov 29 2026: scale cues 1 to 6 with the alien versions, "well detailed and not just lego pieces"): the
# Glasswright cue is fine prism etching cut into the pearl shell. Bands of small triangular prism facets run round every ribbon
# at a fixed pitch along the ship (pitch and band in ship lengths), each band framed by a bevelled groove, so at camera 26 the
# shell reads as worked, cut nacre with a size the eye can count, and at camera 170 the bands sit below a pixel. No sparkle: the
# etched facets are frosted (rougher, as etched glass is), shallow, and change the colour by a hair (rev 1 of the cloud proof
# had glossy facets 11 across in 3 rows, which glinted as white flecks at both cameras). Facets: how many across a ribbon.
# Issue 2440 (Ryan, Nov 30 2026, on the I15_11 pilot: the V2 shell read lumpy and rippled, noisier not richer; he kept the
# live look): the etching's raised facets and bevelled grooves (depth 0.30, groove 0.45) baked into rows of white flecks
# every 4 percent of the ship at camera 26. The etching stays as frost only (the colour hair and the rougher bands, no
# relief): depth and groove 0.
ETCH = dict(pitch=0.040, band=0.34, facets=7.0, rows=2, depth=0.0, groove=0.0, frame=0.12, tint=0.035, rough=0.06)
# The game and the bake read these (one home for the numbers, RULEBOOK 0.9).
LOOK = dict(
    # Round 5: each ribbon is a bundle of fine strands (STRANDS across it), each strand its own pearl tone with a bright
    # silver line between strands, and a facing colour shift (the iridescence) that the review shows and the game's rim
    # approximates. Tones sampled from the concept's pearl clusters.
    # Warming round (issue 1282): champagne like the concept, not lilac grey. Warm strand tones, a gold-to-rose shift.
    # R431 (Ryan Nov 23 2026: "ensure that white material also matches i8_37"): the champagne had drifted gold (the Prism's
    # shell read sRGB 169,156,140 at camera 26, saturation 0.21, against I8_37's 176,162,159 at 0.11). Blue lifted and the
    # iridescence moved off gold, so the pearl reads as I8_37's warm white with a rose and lilac sheen.
    pearl=dict(base=lin((240, 224, 214), PEARL_LIFT), tones=(lin((246, 232, 224), PEARL_LIFT), lin((232, 212, 204), PEARL_LIFT),
                                                         lin((242, 226, 218), PEARL_LIFT), lin((226, 210, 206), PEARL_LIFT)),
               iris=(lin((255, 220, 196)), lin((246, 200, 196)), lin((236, 186, 206)), lin((205, 192, 236))),
               iris_weight=0.45, strands=7.0, line=0.07, metallic=PEARL_METAL, roughness=0.08, game_roughness=0.18, coat=1.0, coat_roughness=0.04,
               thin_film_nm=520.0, transmission=0.0, wear=0.0),
    silver=dict(base=(0.92, 0.91, 0.90), metallic=1.0, roughness=0.10, game_roughness=0.20, transmission=0.0),
    mosaic=dict(emission=3.4, roughness=0.10, coat=0.35, cell_scale=4.2, lead=0.045, sparkle=0.006, facet_tilt=0.45,
                body=0.08, cell_lo=0.55, cell_hi=1.2, lead_rgb=(0.035, 0.026, 0.018), transmission=0.0),
    gem=dict(emission=3.0, roughness=0.06, transmission=0.0),
    # R421/R427 Wave 0 (issue 1743): the smoked inner lining. The back of every mosaic pane, seen only through a cut or a
    # break, is dark smoked glass inside the R420 wall cap (0.11 linear), so the 1763 rooms read at the same exposure and
    # the cut never shows the bright outside mosaic from behind. No glow, no metal; the outside paint is unchanged (R337).
    smoke=dict(base=(0.040, 0.055, 0.060), roughness=0.24, ripple=0.25, transmission=0.0),
    tip=dict(base=(1.0, 0.33, 0.05), emission=9.0),
)


def sample_concept(path):
    """repeat the k-means sampling above (needs numpy and PIL); prints the clusters"""
    import numpy as np
    from PIL import Image
    px = np.asarray(Image.open(path).convert('RGB')).astype(float).reshape(-1, 3)
    px = px[px.mean(1) > 40]
    r, g, b = px.T
    sat = px.max(1) - px.min(1)
    sel = dict(pearl=(sat < 45) & (px.mean(1) > 120), amber=(r > g * 1.25) & (g > b * 1.3) & (sat > 60),
               violet=(b > g * 1.3) & (r > g * 1.1) & (sat > 50), green=(g > r * 1.05) & (g > b * 1.4))
    out = {}
    for name, s in sel.items():
        pts = px[s]
        c = pts[np.random.default_rng(0).choice(len(pts), 3)]
        for _ in range(20):
            a = ((pts[:, None] - c[None]) ** 2).sum(2).argmin(1)
            c = np.array([pts[a == i].mean(0) if (a == i).any() else c[i] for i in range(3)])
        out[name] = dict(share=float(len(pts) / len(px)), clusters=[tuple(int(v) for v in cc) for cc in c])
    return out


# ------------------------------------------------------------------------------------------------ Cycles review materials
def _facets(nt, cells_colour, tilt):
    """each cell tilts its own way: the geometry normal plus the cell's random colour, so cells catch the light one by one
    like cut stones (flat facets, never noise grain)"""
    N, Ln = nt.nodes, nt.links
    geo = N.new('ShaderNodeNewGeometry')
    off = N.new('ShaderNodeVectorMath'); off.operation = 'SUBTRACT'; off.inputs[1].default_value = (0.5, 0.5, 0.5)
    Ln.new(cells_colour, off.inputs[0])
    sc = N.new('ShaderNodeVectorMath'); sc.operation = 'SCALE'; sc.inputs['Scale'].default_value = tilt
    Ln.new(off.outputs[0], sc.inputs[0])
    add = N.new('ShaderNodeVectorMath'); add.operation = 'ADD'
    Ln.new(geo.outputs['Normal'], add.inputs[0]); Ln.new(sc.outputs[0], add.inputs[1])
    nm = N.new('ShaderNodeVectorMath'); nm.operation = 'NORMALIZE'
    Ln.new(add.outputs[0], nm.inputs[0])
    return nm.outputs[0]


def _principled(m):
    nt = m.node_tree
    b = nt.nodes.get('Principled BSDF')
    if b is None:
        b = nt.nodes.new('ShaderNodeBsdfPrincipled')
        nt.links.new(b.outputs[0], nt.nodes.get('Material Output').inputs['Surface'])
    for k in ('Transmission Weight',):
        b.inputs[k].default_value = 0.0
    return b


def _new(name):
    import bpy
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    m.use_nodes = True
    return m


def _m(nt, op, a, b=0.0):
    """one math node; a and b are sockets or numbers"""
    n = nt.nodes.new('ShaderNodeMath'); n.operation = op
    for k, v in enumerate((a, b)):
        if isinstance(v, (int, float)):
            n.inputs[k].default_value = v
        else:
            nt.links.new(v, n.inputs[k])
    return n.outputs[0]


def _mix(nt, a, b, f):
    """colour mix; a, b sockets or rgb tuples, f socket or number"""
    n = nt.nodes.new('ShaderNodeMix'); n.data_type = 'RGBA'
    for sock, v in ((n.inputs['A'], a), (n.inputs['B'], b), (n.inputs['Factor'], f)):
        if isinstance(v, (int, float)):
            sock.default_value = v
        elif isinstance(v, tuple):
            sock.default_value = tuple(v[:3]) + (1,)
        else:
            nt.links.new(v, sock)
    return n.outputs['Result']


def strands(nt, across, along, px=None):
    """the fine strands of a pearl ribbon: (strand colour, height 0..1, silver line mask 0..1). A strand wanders a little
    along the ribbon; neighbours take different pearl tones; a bright silver line runs between every two strands.
    px (issue 3926): a socket with gw_across's change per bake texel (bake_footprint), so a line thinner than LINE_MIN_PX
    texels is drawn that wide and as much lighter (strand_line is the same sum in numpy); None keeps the authored line."""
    L = LOOK['pearl']
    n = L['strands']
    wander = _m(nt, 'MULTIPLY', _m(nt, 'SINE', _m(nt, 'ADD', _m(nt, 'MULTIPLY', along, 19.0), _m(nt, 'MULTIPLY', across, 2.3))), 0.28)
    s = _m(nt, 'ADD', _m(nt, 'MULTIPLY', _m(nt, 'ADD', across, 1.0), n * 0.5), wander)
    fr = _m(nt, 'FRACT', s)
    idx = _m(nt, 'FLOOR', s)
    h = _m(nt, 'FRACT', _m(nt, 'MULTIPLY', _m(nt, 'SINE', _m(nt, 'MULTIPLY', idx, 12.9898)), 43758.5453))
    t = L['tones']
    col = _mix(nt, _mix(nt, t[0], t[1], _m(nt, 'GREATER_THAN', h, 0.55)), _mix(nt, t[2], t[3], _m(nt, 'GREATER_THAN', h, 0.30)),
               _m(nt, 'LESS_THAN', h, 0.45))
    height = _m(nt, 'POWER', _m(nt, 'MAXIMUM', _m(nt, 'SINE', _m(nt, 'MULTIPLY', fr, math.pi)), 0.0), 0.5)
    edge = _m(nt, 'MINIMUM', fr, _m(nt, 'SUBTRACT', 1.0, fr))
    if px is None:
        line = _m(nt, 'SUBTRACT', 1.0, _m(nt, 'MINIMUM', _m(nt, 'DIVIDE', edge, L['line']), 1.0))
    else:
        # half-width in strands: the authored L['line'], or LINE_MIN_PX texels where that is wider (at most half a strand),
        # flat-topped with the authored ramp and lightened to keep its silver per unit length (strand_line)
        hw = _m(nt, 'MINIMUM', _m(nt, 'MAXIMUM', _m(nt, 'MULTIPLY', px, n * 0.5 * LINE_MIN_PX), L['line']), 0.5)
        amp = _m(nt, 'DIVIDE', L['line'], _m(nt, 'SUBTRACT', _m(nt, 'MULTIPLY', hw, 2.0), L['line']))
        ramp_ = _m(nt, 'MINIMUM', _m(nt, 'MAXIMUM', _m(nt, 'DIVIDE', _m(nt, 'SUBTRACT', hw, edge), L['line']), 0.0), 1.0)
        line = _m(nt, 'MULTIPLY', amp, ramp_)
    return col, height, line


# Issue 2964 run 11 (Neon look on pc-out-2964r10): with the dark margin fringe gone, the satin pearl read flat and chalky
# on I16_11's wide ribbons and lance root (albedo contrast 0.018 against the 0.020 floor). Real nacre is layered: each strand
# carries fine streaks along its length that take a slightly deeper or brighter tone, and the strands differ a little more
# from their neighbours. NACRE sets those (colour only; the relief stays as issue 2440 left it).
NACRE = dict(streaks=46.0, along=2.2, deep=lin((188, 172, 174), PEARL_LIFT), bright=lin((252, 242, 236), PEARL_LIFT),
             streak_gain=1.0, strand_gain=0.40, silver=(0.80, 0.82, 0.86), silver_gain=0.55)


# Issue 3836 (GL1 at 0.016 against the 0.020 albedo floor on Colab's 4096 bake): the strands and NACRE streaks are sized
# across each ribbon (gw_across), so on a narrow-ribboned ship like the GL1 lancet they fall under one texel of the 1024
# measure and average out, and kit parts (torpedo cradle, shard mount) carry no gw_across at all, so their pearl baked one
# flat tone (0.001). Round 2 (Neon FIX FIRST on 4189a310, contrib/neon/reviews/look_3836_pearl_r1.md): no isotropic
# blotches and no darkened frost. Round 3 (Neon r2 on 05d2a9d9: ship-x streaks cut obliquely across curved canes on GV2,
# GW4 and GA1): the satin shell's nacre gets streaks drawn along each ribbon's own length (RIBBON_STREAK, gw_along and
# gw_across; round 4, Neon r3: few cells along and more across, so they run parallel to the ribbon and stay over a texel), plus faint fine streaks along the ship (STREAK,
# tone 0.3) that also reach kit parts without the ribbon attributes; both held off combed canes (keep, R572). The frost
# bands go milky (toward NACRE bright, never darker), lose their prism pits on G3s (R572) and frost as one even band with
# no facet dots (the dotted facet mask baked rows of dark flecks into the roughness), and their pitch follows the
# ship's world length (ETCH pitch was set on the 26-unit Ark), clamped to FROST_PITCH. The silver wire (gw_silver) was one
# flat bright tone; its existing twist noise now shades it a little along each wire. Cloud 2048 x4 on GL1: 0.019 to 0.028.
RIBBON_STREAK = dict(across=3.0, along=2.0, tone=1.0, detail=2.0)     # noise cells across the -1..1 width, and along 0..1
STREAK = dict(across=170.0, along=4.0, tone=0.3, detail=2.0)
SILVER_TWIST_TONE = 0.5         # the silver wire's twist tone, down to 0.70 of its base at the darkest turn
FROST_SATIN_ROUGH = 0.5          # share of the frost's added roughness on the satin shell's even band
FROST_PITCH = dict(ref_length=26.0, lo=0.040, hi=0.12)


def frost_pitch():
    """the etched frost band pitch in ship lengths: ETCH pitch on the 26-unit Ark, the same world spacing on smaller
    hulls, clamped to FROST_PITCH lo..hi"""
    try:
        import bpy
        length = float(bpy.context.scene.get('r209_length_world', 0))
    except Exception:
        length = 0.0
    if length <= 0:
        return ETCH['pitch']
    F = FROST_PITCH
    return min(F['hi'], max(F['lo'], ETCH['pitch'] * F['ref_length'] / length))


def ribbon_streaks(c, across, along, keep):
    """streaks drawn along each ribbon's own length (gw_along 0..1, gw_across -1..1), so the grain follows curved canes
    (-0.5..0.5, times keep); zero on a surface without the ribbon attributes (kit parts read gw_along and gw_across 0)"""
    from paint3 import node
    nt = c.nt
    R = RIBBON_STREAK
    v = node(nt, 'ShaderNodeCombineXYZ')
    nt.links.new(_m(nt, 'MULTIPLY', along, R['along']), v.inputs[0])
    nt.links.new(_m(nt, 'MULTIPLY', across, R['across']), v.inputs[1])
    nt.links.new(_m(nt, 'MULTIPLY', c.x, 3.0), v.inputs[2])            # neighbouring ribbons at one station differ a little
    n = node(nt, 'ShaderNodeTexNoise'); n.inputs['Scale'].default_value = 1.0; n.inputs['Detail'].default_value = R['detail']
    n.inputs['Roughness'].default_value = 0.5; nt.links.new(v.outputs[0], n.inputs['Vector'])
    has = _m(nt, 'GREATER_THAN', _m(nt, 'ADD', _m(nt, 'ABSOLUTE', across), _m(nt, 'ABSOLUTE', along)), 1e-4)
    return _m(nt, 'MULTIPLY', _m(nt, 'MULTIPLY', _spread(nt, n.outputs['Fac']), keep), has)


def cane_streaks(c, keep):
    """fine streaks running along the ship (-0.5..0.5, times keep): long in x, narrow round the hull"""
    from paint3 import node
    nt = c.nt
    mp = node(nt, 'ShaderNodeMapping'); nt.links.new(c.pos, mp.inputs['Vector'])
    mp.inputs['Scale'].default_value = (STREAK['along'], STREAK['across'], STREAK['across'])
    n = node(nt, 'ShaderNodeTexNoise'); n.inputs['Scale'].default_value = 1.0; n.inputs['Detail'].default_value = STREAK['detail']
    n.inputs['Roughness'].default_value = 0.5; nt.links.new(mp.outputs[0], n.inputs['Vector'])
    return _m(nt, 'MULTIPLY', _spread(nt, n.outputs['Fac']), keep)


def nacre(nt, col, across, along, line):
    """satin pearl colour with nacre streaks along each strand and a cool silver edge line (NACRE)"""
    from paint3 import node
    N = NACRE
    xyz = node(nt, 'ShaderNodeCombineXYZ')
    nt.links.new(_m(nt, 'MULTIPLY', across, N['streaks']), xyz.inputs[0])
    nt.links.new(_m(nt, 'MULTIPLY', along, N['along']), xyz.inputs[1])
    fine = node(nt, 'ShaderNodeTexNoise'); fine.inputs['Scale'].default_value = 1.0; fine.inputs['Detail'].default_value = 3.0
    fine.inputs['Roughness'].default_value = 0.55
    nt.links.new(xyz.outputs[0], fine.inputs['Vector'])
    st = _spread(nt, fine.outputs['Fac'])                                    # -0.5..0.5 streaks along the strand
    strand = _m(nt, 'SUBTRACT', _m(nt, 'FRACT', _m(nt, 'MULTIPLY', _m(nt, 'SINE', _m(nt, 'MULTIPLY', _m(nt, 'FLOOR',
                _m(nt, 'MULTIPLY', _m(nt, 'ADD', across, 1.0), LOOK['pearl']['strands'] * 0.5)), 78.233)), 43758.5453)), 0.5)
    v = _m(nt, 'ADD', _m(nt, 'MULTIPLY', st, N['streak_gain']), _m(nt, 'MULTIPLY', strand, N['strand_gain']))
    col = _mix(nt, col, N['deep'], _m(nt, 'MAXIMUM', _m(nt, 'MULTIPLY', v, -2.0), 0.0))
    col = _mix(nt, col, N['bright'], _m(nt, 'MAXIMUM', _m(nt, 'MULTIPLY', v, 2.0), 0.0))
    return _mix(nt, col, N['silver'], _m(nt, 'MULTIPLY', line, N['silver_gain']))


# Issue 2964 run 11: the crowns of upward pearl ribbons are banked toward the ship's up in their shading normals
# (hull.crown_normals), so the 7.5 degree battle key lights them from any heading. The detail normal's grain is held under
# that margin there: on a crown it keeps CROWN_GRAIN of its strength, full again on the shoulders (paint_stack bump_strength).
CROWN_GRAIN = 0.25


# Issue 2964 run 12 (Neon look on pc-out-2964r11: black-and-white dalmatian speckle along every upper ribbon edge of I8_37).
# The edges are the silver lines (gw_silver) and the pearl walls that hull.relax_ribbon_normals leans toward the crown. The
# silver's twist noise swung its roughness from 0 to 0.45 at full metal, so under the battle key and the near-black sky it
# read as mirror-black blots beside grey ones; on the leaned walls the full pearl grain flipped texels across the key.
# The silver keeps one satin roughness with a faint twist (SILVER_SATIN, SILVER_ROUGH_SPREAD) and a SILVER_GRAIN share of its
# detail normal; the pearl grain also fades to CROWN_GRAIN wherever the shading normal leans more than LEAN_FADE degrees off
# the true face (the walls and rounded lips), whichever way the face points.
SILVER_SATIN = 0.30
SILVER_ROUGH_SPREAD = 0.06
SILVER_GRAIN = 0.30
LEAN_FADE = (12.0, 30.0)


def bump_strength(c, zone, strength):
    """the detail normal's strength socket for a zone: pearl and lance grain fades on upward crowns (CROWN_GRAIN) and on
    leaned walls (LEAN_FADE); the silver lines keep SILVER_GRAIN of theirs"""
    from paint3 import node
    nt = c.nt
    if zone in ('gw_silver', 'cd5_silver'):
        k = node(nt, 'ShaderNodeMath', operation='MULTIPLY'); k.inputs[0].default_value = strength
        k.inputs[1].default_value = SILVER_GRAIN
        return k.outputs[0]
    if zone not in ('gw_pearl', 'gw_lance'):
        return None
    geo = node(nt, 'ShaderNodeNewGeometry')
    sep = node(nt, 'ShaderNodeSeparateXYZ'); nt.links.new(geo.outputs['Normal'], sep.inputs[0])
    up = node(nt, 'ShaderNodeMapRange', clamp=True); nt.links.new(sep.outputs[2], up.inputs[0])
    up.inputs[1].default_value = math.cos(math.radians(45.0)); up.inputs[2].default_value = math.cos(math.radians(15.0))
    up.inputs[3].default_value = strength; up.inputs[4].default_value = strength * CROWN_GRAIN
    lean = node(nt, 'ShaderNodeVectorMath', operation='DOT_PRODUCT')
    nt.links.new(geo.outputs['Normal'], lean.inputs[0]); nt.links.new(geo.outputs['True Normal'], lean.inputs[1])
    wall = node(nt, 'ShaderNodeMapRange', clamp=True); nt.links.new(lean.outputs['Value'], wall.inputs[0])
    wall.inputs[1].default_value = math.cos(math.radians(LEAN_FADE[1])); wall.inputs[2].default_value = math.cos(math.radians(LEAN_FADE[0]))
    wall.inputs[3].default_value = strength * CROWN_GRAIN; wall.inputs[4].default_value = strength
    both = node(nt, 'ShaderNodeMath', operation='MINIMUM')
    nt.links.new(up.outputs[0], both.inputs[0]); nt.links.new(wall.outputs[0], both.inputs[1])
    return both.outputs[0]


def pearl(name='gw_pearl', tint=None):
    """opaque reflective pearl ribbon made of fine strands with silver lines (attributes gw_along, gw_across from
    parts.Ribbon) and a facing colour shift (iridescence)"""
    L = LOOK['pearl']
    m = _new(name); nt = m.node_tree; N, Ln = nt.nodes, nt.links
    b = _principled(m)
    base = tint or L['base']
    b.inputs['Coat Weight'].default_value = L['coat']
    b.inputs['Coat Roughness'].default_value = L['coat_roughness']
    if 'Thin Film Thickness' in b.inputs:
        b.inputs['Thin Film Thickness'].default_value = L['thin_film_nm']
        b.inputs['Thin Film IOR'].default_value = 1.8
    across = N.new('ShaderNodeAttribute'); across.attribute_name = 'gw_across'
    along = N.new('ShaderNodeAttribute'); along.attribute_name = 'gw_along'
    col, height, line = strands(nt, across.outputs['Fac'], along.outputs['Fac'])
    # iridescence: the colour shifts gold -> rose -> lilac -> aqua as the surface turns from the eye
    lw = N.new('ShaderNodeLayerWeight'); lw.inputs['Blend'].default_value = 0.45
    ramp = N.new('ShaderNodeValToRGB'); cr = ramp.color_ramp
    iris = L['iris']
    cr.elements[0].position = 0.15; cr.elements[0].color = tuple(iris[0]) + (1,)
    cr.elements[1].position = 0.85; cr.elements[1].color = tuple(iris[3]) + (1,)
    for pos, c in ((0.38, iris[1]), (0.62, iris[2])):
        e = cr.elements.new(pos); e.color = tuple(c) + (1,)
    # the strand phase shifts the colour band too, so neighbouring strands shimmer differently
    ph = _m(nt, 'FRACT', _m(nt, 'ADD', lw.outputs['Facing'], _m(nt, 'MULTIPLY', height, 0.18)))
    Ln.new(ph, ramp.inputs['Fac'])
    irisw = _m(nt, 'MULTIPLY', _m(nt, 'POWER', lw.outputs['Facing'], 0.8), L['iris_weight'])
    col = _mix(nt, col, ramp.outputs['Color'], irisw)
    col = _mix(nt, col, (0.97, 0.96, 0.95), line)
    knot = N.new('ShaderNodeAttribute'); knot.attribute_name = 'gw_knot'    # issue 3957: see KNOT_MIX
    col = _mix(nt, col, L['tones'][3], _m(nt, 'MULTIPLY', knot.outputs['Fac'], KNOT_MIX))
    Ln.new(col, b.inputs['Base Color'])
    Ln.new(_m(nt, 'ADD', L['metallic'], _m(nt, 'MULTIPLY', line, 1 - L['metallic'])), b.inputs['Metallic'])
    Ln.new(_m(nt, 'SUBTRACT', L['roughness'], _m(nt, 'MULTIPLY', line, 0.04)), b.inputs['Roughness'])
    bump = N.new('ShaderNodeBump'); bump.inputs['Strength'].default_value = 0.35; bump.inputs['Distance'].default_value = 0.02
    Ln.new(_m(nt, 'SUBTRACT', height, _m(nt, 'MULTIPLY', line, 0.4)), bump.inputs['Height'])
    Ln.new(bump.outputs['Normal'], b.inputs['Normal'])
    m.diffuse_color = tuple(base) + (1,)
    return m


def silver(name='gw_silver'):
    L = LOOK['silver']
    m = _new(name); b = _principled(m)
    b.inputs['Base Color'].default_value = tuple(L['base']) + (1,)
    b.inputs['Metallic'].default_value = L['metallic']
    b.inputs['Roughness'].default_value = L['roughness']
    m.diffuse_color = tuple(L['base']) + (1,)
    return m


# Ryan Nov 21: the colours intermixed, "either as the individual tiles or more as streaks among others". The core's
# marbled colour field (parts.MIX 'marble') gives the veins; on top, about a third of the tiles take another palette
# colour of their own, so neighbouring tiles mix inside every vein (as the Nov 16 picks' stained glass does).
# R431 (Ryan Nov 23): I8_37's leaves are one colour each, so no tile swaps outside the old marble mix.
import os as _os
TILE_SWAP = 0.26 if _os.environ.get('GW_MIX', 'blocks') == 'marble' else 0.0


def tile_swap(nt, tint, cell_colour, glow):
    """tint (colour socket) with TILE_SWAP of the cells recoloured: the cell's own random picks whether it swaps (red) and
    to which palette colour (green), graded deep to hot by glow like the core. Returns a colour socket."""
    N, Ln = nt.nodes, nt.links
    sep = N.new('ShaderNodeSeparateColor'); Ln.new(cell_colour, sep.inputs[0])
    ramps = []
    for which in (0, 1):
        rp = N.new('ShaderNodeValToRGB'); rp.color_ramp.interpolation = 'CONSTANT'
        els = rp.color_ramp.elements
        cols = [TONES[c][which] for c in PALETTE]
        tot = float(sum(WEIGHTS))
        els[0].position = 0.0; els[0].color = tuple(cols[0]) + (1,)
        els[1].position = WEIGHTS[0] / tot; els[1].color = tuple(cols[1]) + (1,)
        acc = WEIGHTS[0] + WEIGHTS[1]
        for c, w in zip(cols[2:], WEIGHTS[2:]):          # any number of palette colours
            e = els.new(acc / tot); e.color = tuple(c) + (1,); acc += w
        Ln.new(sep.outputs[1], rp.inputs['Fac']); ramps.append(rp)
    gp = N.new('ShaderNodeMath'); gp.operation = 'POWER'; gp.inputs[1].default_value = 1.5
    Ln.new(glow, gp.inputs[0])
    other = N.new('ShaderNodeMix'); other.data_type = 'RGBA'
    Ln.new(gp.outputs[0], other.inputs['Factor']); Ln.new(ramps[0].outputs['Color'], other.inputs['A'])
    Ln.new(ramps[1].outputs['Color'], other.inputs['B'])
    pick = N.new('ShaderNodeMath'); pick.operation = 'LESS_THAN'; pick.inputs[1].default_value = TILE_SWAP
    Ln.new(sep.outputs[0], pick.inputs[0])
    out = N.new('ShaderNodeMix'); out.data_type = 'RGBA'
    Ln.new(pick.outputs[0], out.inputs['Factor']); Ln.new(tint, out.inputs['A']); Ln.new(other.outputs['Result'], out.inputs['B'])
    return out.outputs['Result']


# The silver lattice on blown glass (identity.apply_ribbons lays its coordinates): diagonal lines u + v and u - v whole, in
# units of the lattice, u = gw_along_cell with a shallow curl, v = gw_around_cell. Each (from, to) is a smoothstep from 1
# to 0 over that distance: the lead (metal, no glow) to each side of a line and round a crossing, and the raised crown.
SILVER_GRID = dict(curl=.021, lead=(.034, .061), junction=(.115, .145), crown=(.0, .069), crown_junction=(.01, .16),
                   crown_junction_k=.65, mask=(.36, .64))


def _silver_grid(nt, px=None):
    """Shared Cycles and atlas field. Unmarked glass contributes zero.
    px (issue 3926 round 2): the Vector socket of the bake copy's FOOTPRINT_LATTICE face attribute (bake_footprint: the
    change per bake texel of the lattice's u and v), so a lattice line thinner than LINE_MIN_PX texels each side is drawn
    that wide and lightened to keep the panel's cover of lead and crown (GRID_COVER; silver_grid is the same sum in numpy).
    None keeps the authored lattice."""
    G = SILVER_GRID

    def attr(name):
        a = nt.nodes.new('ShaderNodeAttribute')
        a.attribute_name = name
        return a.outputs['Fac']

    def op(kind, a, b=0.):
        return _m(nt, kind, a, b)

    def falloff(d, inner, outer):
        n = nt.nodes.new('ShaderNodeMapRange')
        n.interpolation_type = 'SMOOTHSTEP'
        n.inputs[1].default_value, n.inputs[2].default_value = inner, outer
        n.inputs[3].default_value, n.inputs[4].default_value = 1., 0.
        nt.links.new(d, n.inputs[0])
        return n.outputs[0]

    u, v = attr('gw_along_cell'), attr('gw_around_cell')
    # A shallow curl has zero displacement at every half-period crossing.
    u = op('ADD', u, op('MULTIPLY', G['curl'], op('SINE', op('MULTIPLY', u, 12.566370614))))
    def distance(t):
        return op('ABSOLUTE', op('SUBTRACT', t, op('ROUND', t)))
    a, b = distance(op('ADD', u, v)), distance(op('SUBTRACT', u, v))
    if px is not None:
        # the larger change per texel of u + v and u - v, k^2 |du|^2 + 2 k |du.dv| + |dv|^2, at the curl's steepest
        # stretch of u (k): one width over the whole face, never under LINE_MIN_PX, so GRID_COVER holds there exactly
        k = 1. + G['curl'] * 12.566370614
        sep = nt.nodes.new('ShaderNodeSeparateXYZ'); nt.links.new(px, sep.inputs[0])
        g = op('SQRT', op('ADD', op('ADD', op('MULTIPLY', sep.outputs[0], k * k), op('MULTIPLY', sep.outputs[2], 2. * k)),
                          sep.outputs[1]))
        wide = op('MULTIPLY', g, LINE_MIN_PX / G['lead'][1])   # how many times the lead's outer edge must widen
        s = op('MAXIMUM', op('MINIMUM', wide, GRID_S_MAX), 1.)
        fade = op('MINIMUM', op('MAXIMUM', op('MULTIPLY', op('SUBTRACT', wide, GRID_S_MAX), 1. / GRID_S_MAX), 0.), 1.)
        a, b = op('DIVIDE', a, s), op('DIVIDE', b, s)
    edge = op('MINIMUM', a, b)
    rose = op('ADD', a, b)
    mask = falloff(op('SUBTRACT', 1., attr('gw_lattice')), *G['mask'])
    lead = op('MAXIMUM', falloff(edge, *G['lead']), falloff(rose, *G['junction']))
    crown = op('ADD', falloff(edge, *G['crown']), op('MULTIPLY', G['crown_junction_k'], falloff(rose, *G['crown_junction'])))
    if px is not None:
        def even(x, cover):
            # lightened by the widened field's cover (alpha s + beta s^2) against the authored one, then past GRID_S_MAX
            # eased to that authored cover, the lattice's own mean
            al, be = cover
            kept = op('MULTIPLY', x, op('DIVIDE', al + be, op('MULTIPLY', s, op('ADD', al, op('MULTIPLY', be, s)))))
            return op('ADD', kept, op('MULTIPLY', fade, op('SUBTRACT', al + be, kept)))
        lead, crown = even(lead, GRID_COVER['lead']), even(crown, GRID_COVER['crown'])
    return op('MULTIPLY', mask, lead), op('MULTIPLY', mask, crown)


def _lead_finish(nt, col, rough, metal, emission, px=None):
    lead, height = _silver_grid(nt, px)
    glass = _m(nt, 'SUBTRACT', 1., lead)
    rough = _m(nt, 'ADD', _m(nt, 'MULTIPLY', glass, rough), _m(nt, 'MULTIPLY', .18, lead))
    return (_mix(nt, col, LOOK['silver']['base'], lead), height, rough,
            _m(nt, 'MAXIMUM', metal, lead), _mix(nt, emission, (0., 0., 0.), lead))


def mosaic(name='gw_mosaic'):
    """glowing stained-glass cells: tint and glow from the core's gw_tint / gw_glow attributes; dark leading between cells;
    each cell its own brightness and facet tilt; rare sparkles. Opaque."""
    L = LOOK['mosaic']
    m = _new(name); nt = m.node_tree; N, Ln = nt.nodes, nt.links
    b = _principled(m)
    b.inputs['Roughness'].default_value = L['roughness']
    b.inputs['Coat Weight'].default_value = L['coat']
    b.inputs['Coat Roughness'].default_value = 0.03
    b.inputs['Metallic'].default_value = 0.0
    tint = N.new('ShaderNodeAttribute'); tint.attribute_name = 'gw_tint'
    glow = N.new('ShaderNodeAttribute'); glow.attribute_name = 'gw_glow'
    tc = N.new('ShaderNodeTexCoord')
    cells = N.new('ShaderNodeTexVoronoi'); cells.voronoi_dimensions = '3D'; cells.inputs['Scale'].default_value = L['cell_scale']
    edges = N.new('ShaderNodeTexVoronoi'); edges.voronoi_dimensions = '3D'; edges.feature = 'DISTANCE_TO_EDGE'
    edges.inputs['Scale'].default_value = L['cell_scale']
    Ln.new(tc.outputs['Object'], cells.inputs['Vector']); Ln.new(tc.outputs['Object'], edges.inputs['Vector'])
    # per-cell brightness (round 5: a narrower spread, so the panel reads as one lit leaf, not gravel)
    cr = N.new('ShaderNodeMapRange'); cr.inputs['To Min'].default_value = L['cell_lo']; cr.inputs['To Max'].default_value = L['cell_hi']
    sep = N.new('ShaderNodeSeparateColor')
    Ln.new(cells.outputs['Color'], sep.inputs['Color']); Ln.new(sep.outputs['Red'], cr.inputs['Value'])
    lead = N.new('ShaderNodeMapRange'); lead.inputs['From Min'].default_value = L['lead'] * 0.5
    lead.inputs['From Max'].default_value = L['lead']
    Ln.new(edges.outputs['Distance'], lead.inputs['Value'])  # 0 on the leading, 1 inside a cell
    # issue 2964 run 13: a blown gather's core (gw_blown 1) has no leading (molten marbled glass, not cells)
    blown = N.new('ShaderNodeAttribute'); blown.attribute_name = 'gw_blown'
    lead_open = N.new('ShaderNodeMath'); lead_open.operation = 'MAXIMUM'
    Ln.new(lead.outputs['Result'], lead_open.inputs[0]); Ln.new(blown.outputs['Fac'], lead_open.inputs[1])
    lead = type('L', (), {'outputs': {'Result': lead_open.outputs[0]}})()
    k = N.new('ShaderNodeMath'); k.operation = 'MULTIPLY'
    Ln.new(cr.outputs['Result'], k.inputs[0]); Ln.new(lead.outputs['Result'], k.inputs[1])
    k2 = N.new('ShaderNodeMath'); k2.operation = 'MULTIPLY'
    Ln.new(k.outputs[0], k2.inputs[0]); Ln.new(glow.outputs['Fac'], k2.inputs[1])
    col = N.new('ShaderNodeMix'); col.data_type = 'RGBA'; col.blend_type = 'MULTIPLY'; col.inputs['Factor'].default_value = 1.0
    tint = type('T', (), {'outputs': {'Color': tile_swap(nt, tint.outputs['Color'], cells.outputs['Color'], glow.outputs['Fac'])}})()
    Ln.new(tint.outputs['Color'], col.inputs['A'])
    # base colour: the tint, darkened on the leading
    dark = N.new('ShaderNodeMix'); dark.data_type = 'RGBA'
    dark.inputs['B'].default_value = tuple(L['lead_rgb']) + (1,)  # dark leading between the cells (metal, so it glints)
    inv = N.new('ShaderNodeMath'); inv.operation = 'SUBTRACT'; inv.inputs[0].default_value = 1.0
    Ln.new(lead.outputs['Result'], inv.inputs[1])
    Ln.new(inv.outputs[0], dark.inputs['Factor'])
    Ln.new(inv.outputs[0], b.inputs['Metallic'])  # the leading is metal
    deep = N.new('ShaderNodeMix'); deep.data_type = 'RGBA'; deep.blend_type = 'MULTIPLY'; deep.inputs['Factor'].default_value = 1.0
    deep.inputs['B'].default_value = (L['body'],) * 3 + (1,)  # a deep body colour: the glow, not the lit surface, carries the hue
    Ln.new(tint.outputs['Color'], deep.inputs['A']); Ln.new(deep.outputs['Result'], dark.inputs['A'])
    Ln.new(dark.outputs['Result'], b.inputs['Base Color'])
    Ln.new(tint.outputs['Color'], b.inputs['Emission Color'])
    # sparkle: a few small cells far brighter
    sp = N.new('ShaderNodeTexVoronoi'); sp.voronoi_dimensions = '3D'; sp.inputs['Scale'].default_value = L['cell_scale'] * 3.1
    Ln.new(tc.outputs['Object'], sp.inputs['Vector'])
    sps = N.new('ShaderNodeSeparateColor'); Ln.new(sp.outputs['Color'], sps.inputs['Color'])
    spr = N.new('ShaderNodeMapRange'); spr.inputs['From Min'].default_value = 1 - L['sparkle']; spr.inputs['To Max'].default_value = 2.5
    spr.clamp = True
    Ln.new(sps.outputs['Green'], spr.inputs['Value'])
    tot = N.new('ShaderNodeMath'); tot.operation = 'ADD'
    Ln.new(k2.outputs[0], tot.inputs[0]); Ln.new(spr.outputs['Result'], tot.inputs[1])
    st = N.new('ShaderNodeMath'); st.operation = 'MULTIPLY'; st.inputs[1].default_value = L['emission']
    Ln.new(tot.outputs[0], st.inputs[0]); Ln.new(st.outputs[0], b.inputs['Emission Strength'])
    # facets: each cell tilts a little, so the cells catch the light separately
    base, relief, rough, metal, glow_col = _lead_finish(
        nt, dark.outputs['Result'], L['roughness'], inv.outputs[0], tint.outputs['Color'])
    for value, slot in zip((base, rough, metal, glow_col), ('Base Color', 'Roughness', 'Metallic', 'Emission Color')):
        Ln.new(value, b.inputs[slot])
    bump = N.new('ShaderNodeBump')
    bump.inputs['Distance'].default_value = .00045
    Ln.new(relief, bump.inputs['Height'])
    Ln.new(_facets(nt, cells.outputs['Color'], L['facet_tilt']), bump.inputs['Normal'])
    Ln.new(bump.outputs['Normal'], b.inputs['Normal'])
    m.diffuse_color = (0.9, 0.45, 0.1, 1)
    return m


def gem(name, colour, strength=None, metallic=0.0, cut=False):
    """a faceted glowing stone: the optics and the stern lenses. Opaque; facets from coarse cells."""
    L = LOOK['gem']
    m = _new(name); nt = m.node_tree; N, Ln = nt.nodes, nt.links
    b = _principled(m)
    b.inputs['Base Color'].default_value = tuple(colour) + (1,)
    b.inputs['Emission Color'].default_value = tuple(colour) + (1,)
    b.inputs['Emission Strength'].default_value = strength or L['emission']
    b.inputs['Roughness'].default_value = L['roughness']
    b.inputs['Metallic'].default_value = metallic
    b.inputs['Coat Weight'].default_value = 1.0
    tc = N.new('ShaderNodeTexCoord')
    v = N.new('ShaderNodeTexVoronoi'); v.voronoi_dimensions = '3D'; v.inputs['Scale'].default_value = 7.0
    Ln.new(tc.outputs['Object'], v.inputs['Vector'])
    if cut:
        # a cut stone: each flat facet faces its own way, so each glows its own strength (light from inside the stone)
        lw = N.new('ShaderNodeLayerWeight'); lw.inputs['Blend'].default_value = 0.5
        # (Facing is 0 face-on, 1 at grazing: tilted facets glow brightest, the table facet stays a deep window)
        pw = N.new('ShaderNodeMath'); pw.operation = 'POWER'; pw.inputs[1].default_value = 0.7
        Ln.new(lw.outputs['Facing'], pw.inputs[0])
        ms = N.new('ShaderNodeMapRange'); ms.inputs['To Min'].default_value = strength or L['emission']
        ms.inputs['To Max'].default_value = 2.6
        Ln.new(pw.outputs[0], ms.inputs['Value']); Ln.new(ms.outputs['Result'], b.inputs['Emission Strength'])
    else:
        Ln.new(_facets(nt, v.outputs['Color'], 0.9), b.inputs['Normal'])
    m.diffuse_color = tuple(colour) + (1,)
    return m


def tip(name='gw_tip'):
    L = LOOK['tip']
    m = _new(name); b = _principled(m)
    b.inputs['Base Color'].default_value = tuple(L['base']) + (1,)
    b.inputs['Emission Color'].default_value = tuple(L['base']) + (1,)
    b.inputs['Emission Strength'].default_value = L['emission']
    m.diffuse_color = tuple(L['base']) + (1,)
    return m


def lance_pearl(name='gw_lance', pearl_needles=False):
    """the lances: pearl at the root shading to violet toward the tip (object x 0..10 in the lance's own frame)"""
    tint = LANCE_GLASS if pearl_needles else PANEL['violet']
    m = pearl(name)
    nt = m.node_tree; N, Ln = nt.nodes, nt.links
    b = nt.nodes.get('Principled BSDF')
    ramp_in = [l for l in nt.links if l.to_socket == b.inputs['Base Color']][0].from_socket
    tc = N.new('ShaderNodeTexCoord'); sep = N.new('ShaderNodeSeparateXYZ')
    Ln.new(tc.outputs['Object'], sep.inputs['Vector'])
    mr = N.new('ShaderNodeMapRange'); mr.inputs['From Min'].default_value = 2.0; mr.inputs['From Max'].default_value = 9.5
    Ln.new(sep.outputs['X'], mr.inputs['Value'])
    mix = N.new('ShaderNodeMix'); mix.data_type = 'RGBA'
    mix.inputs['B'].default_value = tuple(tint) + (1,)
    cap = N.new('ShaderNodeMath'); cap.operation = 'MULTIPLY'; cap.inputs[1].default_value = LANCE_TINT if pearl_needles else 1.0
    Ln.new(mr.outputs['Result'], cap.inputs[0])
    Ln.new(cap.outputs[0], mix.inputs['Factor']); Ln.new(ramp_in, mix.inputs['A'])
    Ln.new(mix.outputs['Result'], b.inputs['Base Color'])
    em = N.new('ShaderNodeMath'); em.operation = 'MULTIPLY'; em.inputs[1].default_value = 0.25 if pearl_needles else 1.2
    Ln.new(mr.outputs['Result'], em.inputs[0]); Ln.new(em.outputs[0], b.inputs['Emission Strength'])
    b.inputs['Emission Color'].default_value = tuple(tint) + (1,)
    return m


def smoke(name='gw_smoke'):
    """the smoked inner lining of the mosaic panes (LOOK['smoke']): dark glass, no glow, no metal"""
    L = LOOK['smoke']
    m = _new(name)
    b = _principled(m)
    b.inputs['Base Color'].default_value = tuple(L['base']) + (1,)
    b.inputs['Roughness'].default_value = L['roughness']
    b.inputs['Metallic'].default_value = 0.0
    m.diffuse_color = tuple(L['base']) + (1,)
    return m


def setup(kit, pearl_needles=False):
    """register every Glasswright material with the sheet kit (kit.MATS / kit.mat) and build their node trees"""
    made = {
        'gw_pearl': pearl(), 'gw_silver': silver(), 'gw_mosaic': mosaic(), 'gw_tip': tip(), 'gw_lance': lance_pearl(pearl_needles=pearl_needles),
        'gw_gem_amber': gem('gw_gem_amber', PANEL['amber']), 'gw_gem_violet': gem('gw_gem_violet', PANEL['violet']),
        'gw_gem_green': gem('gw_gem_green', PANEL['green']),
        'gw_prism_lens': gem('gw_prism_lens', PANEL['violet'], .22),
        # the grown optic's root: the same stone, dimmer, so the lens reads as the bright point on it
        'gw_root_amber': gem('gw_root_amber', PANEL['amber'], 0.7), 'gw_root_violet': gem('gw_root_violet', PANEL['violet'], 0.7),
        'gw_root_green': gem('gw_root_green', PANEL['green'], 0.7),
        # issue 3957: white and silver drive glass (DRIVE), no longer lilac
        'gw_drive': gem('gw_drive', (0.62, 0.42, 1.0), 0.45),
        'gw_drive_cut': gem('gw_drive_cut', (0.78, 0.62, 1.0), 0.25, metallic=0.0, cut=True),   # issue 2409: glass, not metal (was 0.4)
        'gw_drive_core': gem('gw_drive_core', (0.80, 0.62, 1.0), 0.9),   # warming round: dimmer, violet, not white
        'gw_reflector': gem('gw_reflector', DRIVE['deep'], 0.45),
        'gw_crystal': gem('gw_crystal', DRIVE['cut'], 0.25, metallic=0.0, cut=True),   # issue 2409: glass, not metal (was 0.4)
        'gw_white_core': gem('gw_white_core', DRIVE['core'], 2.1),
        # stored light (the data glow #9fffd2): a star torpedo's body, a hangar lens floor (issue 1415)
        'gw_light': gem('gw_light', LIGHT, 1.4),
        # the lance's beam core (faction sheet: the prism lance is stored light let out, a white core with a rainbow fringe)
        'gw_beam': gem('gw_beam', BEAM, 2.6),
        'gw_smoke': smoke(),
    }
    for name, m in made.items():
        kit.MATS[name] = (tuple(m.diffuse_color[:3]), 0)
    return made


# ------------------------------------------------------------------------------------------- the bake (recipe stage 5, stack)
# The shared machinery (tools/blender/kits/shared/paint_stack.py) bakes albedo, ORM and a detail normal for the hull and parts
# atlases from surface_layers(), and with EMISSIVE_ATLAS the hull's emission atlas too (issue 1183: the mosaic glows in the
# game). The glowing stones are their own emissive surfaces (GLOW, glow_material). No wear, no grime, no trim sheet, no decals.
# The bake runs on the contract's scene, scaled to length one, so pattern sizes are per ship length here.
SCALE = 1.0
EMISSIVE_ATLAS = True
EMISSIVE_STRENGTH = 2.1          # the atlas holds emission / this (8-bit maps clip at 1); the material multiplies it back
#                                  (warming round: 1.6 to 2.1 with the mosaic at 3.4, so the atlas clips no more and the game
#                                  panels glow about a third brighter)
CELLS_PER_LENGTH = 109.0         # LOOK mosaic cell_scale (4.2 per world unit) on a 26-unit Ark, as in the review
# Strike craft (issue 1373, Nov 21): at 109 cells per length a 1.6-unit craft's cells fall to a few texels of its 1024 atlas,
# so the W4b bomber's wide lobes read as pastel noise, not stained glass. Craft take fewer, bigger cells (scene length <= 1.6).
CRAFT_CELLS_PER_LENGTH = 45.0
# Ryan Nov 21 6:18 PM CT (issue 1373, GV2/GW4 in game): "a little more saturation ... just a bit, nothing crazy"; 8:29 PM CT:
# "Maybe do the same on the big ships too". Every Glasswright hull, craft and capitals alike: the marble reads pale at game
# range, so the stone colours get a gentle push (once, in the shared mosaic).
SATURATION = 1.25

# R431 (Ryan, Nov 23 2026, on I8_37 against I15_11: "the top is how we want it to look across the board"): every Glasswright
# hull was a pearl shell with the stained glass only in the seams and openings, capped at 0.42 bare gw_mosaic from above or the
# battle camera. R555 (Ryan Dec 6 2026, for the blown-glass B "drawn cane" pick) removed that cap: hull.mosaic_share is still
# measured and printed on every review as a report line (the reference I8_37 / CD5 shows about 0.35), and nothing fails on it.


def cells_per_length():
    try:
        import bpy
        length = float(bpy.context.scene.get('r209_length_world', 0))
    except Exception:
        length = 0.0
    return CRAFT_CELLS_PER_LENGTH if 0 < length <= 1.6 + 1e-6 else CELLS_PER_LENGTH
LAYERS = dict(ao_short=.009, ao_long=.026, edge_radius=.0004, edge_gain=14, bump_distance=.0032, bump_strength=1.0)
# Issue 2964 run 9 (Neon look on pc-out-2964r8): the ribbons' edges baked a black stipple that stayed black under the
# unshadowed muzzle light. The islands sat about one texel apart at 4096 (margin .0003), so filtering and mipmaps pulled the
# neighbouring pane's dark leading and the black fill onto the pearl edge, and texels starting inside a crossing baked AO 0.
# Pad every island by UV_PAD_PX texels of the bake size on each side (tools/blender/kits/shared/paint_stack.py unwrap),
# then dilate every albedo and ORM texel the bake left unwritten from the baked texels around it (fill_unbaked: the whole
# gap, and the slivers too thin to own a texel), and floor the baked AO so no texel reaches 0 (checked by
# tools/recipe/bake_margin_check.py). Cloud bake of the Ark at 4096: hull islands' share 0.23 to 0.17 (bake_margin_check.py).
# Run 10 (Neon r9 look): at 8 the packer left I16_11's 3,808 hull islands 6 texels apart (wanted 8), and at 10 still 7.
# Pack with 12 and keep checking for 8 (bake_margin_check.py --pad 8): the packer's ADD margin falls short of its
# nominal texels on a crowded atlas, so the extra four keep every ship at a true 8 or more.
UV_PAD_PX = 12
AO_FLOOR = 0.4
# Issue 3926 (found on PR 3845: black specks on the stained glass and rows of dark dots on the dorsal pearl of GL1, GS1,
# CD5 and GA1 at 4096, in the same places at x4 and x16, absent at 2048). Two painted lines were thinner than one bake
# texel. The bake averages the shader over each texel's own square, so a line under a texel wide bakes as dark as the
# share of the texel it covers: dark where it runs inside one texel row, half that where it straddles two. Along a shallow
# line that alternates every few texels, a row of dots; on the Voronoi network only the junctions and the stretches that
# lie along the grid survive, black dashes. Measured on the installed GL1 (I11_37): the hull atlas holds 0.22 UV per ship
# length, about 900 texels per length at 4096, so
#   the mosaic leading (LOOK mosaic lead 0.045 of a cell each side of the edge, at cells_per_length() 109) is 0.37 texel
#     each side: the glow goes out on it, so the emission atlas bakes the network as black dashes and junction dots;
#   the strands' silver line (LOOK pearl line 0.07 of a strand each side, 7 strands across a ribbon about 0.028 lengths
#     at its widest, tapering to nothing at the tips) is 0.25 texel each side or less: its metal 1.0, cooler silver and
#     G3s ridge bake as dotted rows along every ribbon.
# At 2048 both cover half as much of a texel again and fade under the eye, which is why only 4096 showed them.
# The fix is the line's own filter (line_widen): a line whose half-width is under LINE_MIN_PX texels of its own atlas is
# drawn LINE_MIN_PX wide and lightened to keep its darkness per unit length, so every box average, mip level and
# detail_check's 1024 measure keeps the line's mean, and it bakes as one continuous line. On a GL1 panel at 4096
# (line_filter_selftest.py, a box-filtered bake of Blender's Voronoi): the darkest lead texel goes from 1.00 to 0.42 and
# the lead's darkness along its own edges from a 0.31 spread (dashes) to 0.06; the strand line's from 0.24 to 0.07,
# its dots' contrast from 0.196 to 0.038. One texel each side is the narrowest that bakes continuous: at 0.75 the lead
# still varied 0.13 along its edges; at 1.5 it shaded a third of each cell and softened the 1024 view (detail_check's
# 7 x 7 local contrast) by 30 percent (1.0: 15 percent, the panel's mean unchanged). bake_footprint() reads the texel of
# the atlas each zone bakes into; outside a paint_stack bake (the review materials, debris scraps) the authored widths
# stand, and a line already wider than LINE_MIN_PX texels (a big ship's leading, a wide ribbon) is unchanged.
LINE_MIN_PX = 1.0
FOOTPRINT_ACROSS = 'gw_px_across'   # face attribute on the bake copy: gw_across's change per texel of its atlas
# The leading is a dense network: about 18 percent of a panel lies under it. Widened, its bands overlap at the junctions
# and fill the smallest cells, so lightening by the widening factor alone would take 11 percent of the lead off GL1's
# glass at 4096 and 26 percent at 2048. lead_band darkens the band back by the share of the panel it covers (lead_cover),
# from the distance to the nearest face of Blender's 3D Voronoi (randomness 1) at a point in a cell: P(d < x) =
# 1 - (1 - x / c)^k with LEAD_CDF (c, k), within 0.002 to a third of a cell (the self-test measures it, and under Blender
# re-measures it on Cycles' own Voronoi: within 0.005). A plane through the cells shows the same share (the area of a
# slice is the volume it cuts), so the panel keeps the authored share of lead at any bake size.
LEAD_CDF = (0.475, 2.75)
# Round 2 (Astra 6.3 on PR 4071): that Voronoi leading never draws on a current hull. identity.apply_ribbons lays gw_blown 1
# on every Glasswright core, and open_glass = max(lead, gw_blown), so the glass's leading is the silver lattice
# (_silver_grid, SILVER_GRID). Measured on the GL1 hull atlas at 4096 (gw_px_lattice on GL1_H_bake): its lead's dark core
# (0.034 of a lattice unit) is 0.59 texel each side at the median, and the whole line (0.061) under one texel each side on
# 26 percent of the blown glass: the bow and stern tapers, where the around coordinate crowds (the lines there are about
# half a texel each side). There the lead's metal 1, silver and no glow bake as black dashes and crossing dots, and the
# crown's ridge as speckled normals. The lattice takes the same filter: its distance field widens s times, one s per face,
# so the lead's outer edge is LINE_MIN_PX texels on u + v and u - v at the curl's steepest stretch, and lead and crown are
# lightened by GRID_COVER: a panel's cover of the widened lattice is alpha s + beta s^2 (the lines grow as s, their
# crossings as s^2; exact without the curl, within 0.1 percent for the lead and 0.7 percent for the crown with it; the
# self-test re-measures both). Past GRID_S_MAX the next cell's crossing would meet this one's (0.16 s > 0.5), so the
# lattice eases to its own mean by twice that, where a cell is under three texels and no line can be drawn.
FOOTPRINT_LATTICE = 'gw_px_lattice'  # face attribute on the bake copy: |du|^2, |dv|^2, |du.dv| per texel of its atlas
GRID_COVER = dict(lead=(0.18968, -0.005067), crown=(0.13584, 0.005556))
GRID_S_MAX = 3.0


def grid_widen(px, min_px=None):
    """how many times the silver lattice's distance field widens (under 1: it already holds) for its footprint px, the
    (|du|^2, |dv|^2, |du.dv|) per texel bake_footprint stores: the larger change per texel of u + v and u - v at the curl's
    steepest stretch of u, over the lead's outer edge, times min_px (LINE_MIN_PX)"""
    import numpy as np
    min_px = LINE_MIN_PX if min_px is None else min_px
    guu, gvv, guv = (np.asarray(x, float) for x in px)
    k = 1.0 + SILVER_GRID['curl'] * 12.566370614
    return np.sqrt(guu * (k * k) + guv * (2.0 * k) + gvv) * (min_px / SILVER_GRID['lead'][1])


def silver_grid(u, v, lattice=1.0, px=None, min_px=None):
    """numpy twin of _silver_grid: (lead, crown) at lattice coordinates u (gw_along_cell) and v (gw_around_cell), with
    gw_lattice lattice; px None (the authored lattice) or the (|du|^2, |dv|^2, |du.dv|) per texel bake_footprint stores"""
    import numpy as np
    G = SILVER_GRID

    def fall(d, inner, outer):
        t = np.clip((d - inner) / (outer - inner), 0.0, 1.0)
        return 1.0 - t * t * (3.0 - 2.0 * t)

    u, v = np.asarray(u, float), np.asarray(v, float)
    c = u + G['curl'] * np.sin(u * 12.566370614)
    t1, t2 = c + v, c - v
    a, b = np.abs(t1 - np.floor(t1 + 0.5)), np.abs(t2 - np.floor(t2 + 0.5))
    if px is not None:
        wide = grid_widen(px, min_px)
        s = np.clip(wide, 1.0, GRID_S_MAX)
        fade = np.clip((wide - GRID_S_MAX) / GRID_S_MAX, 0.0, 1.0)
        a, b = a / s, b / s
    edge, rose = np.minimum(a, b), a + b
    lead = np.maximum(fall(edge, *G['lead']), fall(rose, *G['junction']))
    crown = fall(edge, *G['crown']) + G['crown_junction_k'] * fall(rose, *G['crown_junction'])
    if px is not None:
        def even(x, cover):
            al, be = cover
            kept = x * ((al + be) / (s * (al + be * s)))
            return kept + fade * ((al + be) - kept)
        lead, crown = even(lead, GRID_COVER['lead']), even(crown, GRID_COVER['crown'])
    mask = fall(1.0 - np.asarray(lattice, float), *G['mask'])
    return mask * lead, mask * crown


def line_widen(half_px, min_px=None):
    """how many times a painted line widens (1 or more) when its half-width is half_px bake texels: under min_px
    (LINE_MIN_PX) it is drawn min_px wide, and lightened so its darkness per unit length is unchanged.
    An unknown footprint (half_px 0 or less) keeps the authored width."""
    min_px = LINE_MIN_PX if min_px is None else min_px
    if not half_px or half_px <= 0:
        return 1.0
    return max(1.0, float(min_px) / float(half_px))


def lead_cover(a, b):
    """the mean darkness a lead band dark to a and clear at b (Voronoi cells from the edge) lays over a panel: the mean of
    P(d < x) over a..b (LEAD_CDF), so a lead of the same cover reads the same at any distance"""
    c, k = LEAD_CDF

    def integral(x):            # the integral of P(d < t) for t from 0 to x
        inside = min(x, c)
        return inside - c / (k + 1) * (1 - (1 - inside / c) ** (k + 1)) + max(0.0, x - c)
    return (integral(b) - integral(a)) / (b - a)


def lead_band(texel_cells, lead_w=None, min_px=None):
    """the mosaic leading's MapRange (From Min, From Max, To Min) over the Voronoi distance to edge, for a bake texel
    texel_cells Voronoi cells across (0: unknown, the authored band). The authored lead is dark to lead_w / 2 each side of
    the edge and clear at lead_w; widened by line_widen, its darkest point keeps the panel's authored cover (lead_cover)."""
    w = LOOK['mosaic']['lead'] if lead_w is None else lead_w
    s = line_widen(w / texel_cells if texel_cells and texel_cells > 0 else 0.0, min_px)
    if s <= 1.0:
        return w * 0.5, w, 0.0
    return w * 0.5 * s, w * s, 1.0 - lead_cover(w * 0.5, w) / lead_cover(w * 0.5 * s, w * s)


def strand_line(edge, strand_px=0.0, min_px=None):
    """numpy twin of the silver line strands() builds: edge the distance (in strands) to the nearest strand boundary,
    strand_px how many strands one bake texel spans (0: unknown, the authored line, 1 at the boundary falling to 0 at LOOK
    pearl line w). A line thinner than min_px texels each side is drawn that wide (at most half a strand) with a flat top
    and the authored w ramp, and lightened to keep its silver per unit length: w / (2 half-width - w)."""
    import numpy as np
    w = LOOK['pearl']['line']
    min_px = LINE_MIN_PX if min_px is None else min_px
    hw = np.minimum(np.maximum(np.asarray(strand_px, float) * min_px, w), 0.5)
    return w / (2 * hw - w) * np.clip((hw - np.asarray(edge, float)) / w, 0.0, 1.0)


def footprint_arrays(co, uv, tri_verts, tri_loops, res, across_tri=None):
    """one atlas's bake texel from its mesh arrays: (texel edge length in the mesh's own units, and with across_tri the
    across value's change per texel in each triangle, else None). co (V, 3) vertex positions, uv (L, 2) atlas UVs per loop,
    tri_verts and tri_loops (T, 3) each triangle's vertices and loops, res the atlas size in texels, across_tri (T, 3)
    gw_across at each triangle's corners. A triangle with no UV area owns no texel: it counts for nothing and reads 0."""
    import numpy as np
    co = np.asarray(co, float).reshape(-1, 3)
    tv = np.asarray(tri_verts, np.int64).reshape(-1, 3)
    p0, p1, p2 = co[tv[:, 0]], co[tv[:, 1]], co[tv[:, 2]]
    area = 0.5 * np.linalg.norm(np.cross(p1 - p0, p2 - p0), axis=1)
    grad, px_area = _texel_grads(uv, tri_loops, res)
    ok = px_area > 0
    texel = float(np.sqrt(area[ok].sum() / px_area.sum())) if px_area.sum() > 0 else 0.0
    if across_tri is None:
        return texel, None
    return texel, np.hypot(*grad(across_tri).T)


def _texel_grads(uv, tri_loops, res):
    """(grad, texel area) of each triangle of an atlas: grad(vals_tri) turns a value at the triangle corners (T, 3) into
    its change per texel along the atlas's x and y (T, 2), 0 on a triangle with no UV area (which owns no texel)"""
    import numpy as np
    uv = np.asarray(uv, float).reshape(-1, 2) * float(res)
    tl = np.asarray(tri_loops, np.int64).reshape(-1, 3)
    e1, e2 = uv[tl[:, 1]] - uv[tl[:, 0]], uv[tl[:, 2]] - uv[tl[:, 0]]
    det = e1[:, 0] * e2[:, 1] - e1[:, 1] * e2[:, 0]
    ok = np.abs(det) > 1e-12
    safe = np.where(ok, det, 1.0)

    def grad(vals_tri):
        a = np.asarray(vals_tri, float).reshape(-1, 3)
        d1, d2 = a[:, 1] - a[:, 0], a[:, 2] - a[:, 0]
        g = np.stack([(d1 * e2[:, 1] - d2 * e1[:, 1]) / safe, (d2 * e1[:, 0] - d1 * e2[:, 0]) / safe], 1)
        return np.where(ok[:, None], g, 0.0)
    return grad, 0.5 * np.abs(det) * ok


def lattice_arrays(uv, tri_loops, res, along_tri, around_tri):
    """the silver lattice's footprint in each triangle of an atlas: (T, 3) of |du|^2, |dv|^2 and |du.dv| per texel, u the
    lattice's gw_along_cell and v its gw_around_cell at the triangle corners (T, 3), uv and res as footprint_arrays"""
    import numpy as np
    grad, _ = _texel_grads(uv, tri_loops, res)
    gu, gv = grad(along_tri), grad(around_tri)
    return np.stack([(gu * gu).sum(1), (gv * gv).sum(1), np.abs((gu * gv).sum(1))], 1)


def bake_footprint(c):
    """(texel length in the bake copy's own units, the face attribute with gw_across's change per texel or None, the face
    attribute with the silver lattice's footprint (lattice_arrays) or None) for the atlas this zone material bakes into.
    paint_stack bakes each atlas from one joined copy, CELL_G_bake, whose masks image CELL_G_masks sits in the zone's node
    tree (Ctx); anything else (a review material, debris scraps) reads (0.0, None, None) and keeps the authored widths.
    Measured once per bake copy (bake_copy clears its custom properties)."""
    try:
        import bpy
        import numpy as np
    except ImportError:
        return 0.0, None, None
    masks = next((n.image for n in c.nt.nodes if n.type == 'TEX_IMAGE' and n.image is not None
                  and n.image.name.endswith('_masks')), None)
    ob = bpy.data.objects.get(masks.name[:-len('_masks')] + '_bake') if masks is not None else None
    if ob is None or ob.type != 'MESH' or not ob.data.uv_layers or masks.size[0] < 1:
        return 0.0, None, None
    me, res = ob.data, int(masks.size[0])
    if ob.get('gw_px_res') == res:
        return (float(ob['gw_px_texel']), FOOTPRINT_ACROSS if FOOTPRINT_ACROSS in me.attributes else None,
                FOOTPRINT_LATTICE if FOOTPRINT_LATTICE in me.attributes else None)
    me.calc_loop_triangles()
    T = len(me.loop_triangles)
    tv = np.empty(T * 3, np.int64); me.loop_triangles.foreach_get('vertices', tv)
    tl = np.empty(T * 3, np.int64); me.loop_triangles.foreach_get('loops', tl)
    tp = np.empty(T, np.int64); me.loop_triangles.foreach_get('polygon_index', tp)
    co = np.empty(len(me.vertices) * 3, np.float64); me.vertices.foreach_get('co', co)
    uv = np.empty(len(me.loops) * 2, np.float64); me.uv_layers.active.data.foreach_get('uv', uv)

    def corners(name):          # a float attribute at each triangle's corners, or None
        src = me.attributes.get(name)
        if src is None or src.data_type != 'FLOAT' or src.domain not in ('POINT', 'CORNER'):
            return None
        vals = np.empty(len(src.data), np.float64); src.data.foreach_get('value', vals)
        return vals[tv if src.domain == 'POINT' else tl].reshape(-1, 3)
    texel, g = footprint_arrays(co, uv, tv, tl, res, corners('gw_across'))
    P = len(me.polygons)
    _, wt = _texel_grads(uv, tl, 1)                    # each triangle's share of its face's texels
    den = np.bincount(tp, weights=wt, minlength=P)

    def per_face(vals):
        num = np.bincount(tp, weights=vals * wt, minlength=P)
        return np.where(den > 0, num / np.where(den > 0, den, 1.0), 0.0)
    name = None
    if g is not None:
        face = per_face(g)
        at = me.attributes.get(FOOTPRINT_ACROSS) or me.attributes.new(FOOTPRINT_ACROSS, 'FLOAT', 'FACE')
        at.data.foreach_set('value', face.astype(np.float32))
        name = FOOTPRINT_ACROSS
        strand_px = face[(den > 0) & (face > 0)] * LOOK['pearl']['strands'] * 0.5
        wide = float((strand_px * LINE_MIN_PX > LOOK['pearl']['line']).mean()) if strand_px.size else 0.0
        print(f'[3926] {ob.name}: strand line widened on {wide:.0%} of the ribbon faces', flush=True)
    lattice = None
    along, around = corners('gw_along_cell'), corners('gw_around_cell')
    if along is not None and around is not None:
        tri = lattice_arrays(uv, tl, res, along, around)
        face = np.stack([per_face(tri[:, i]) for i in range(3)], 1)
        at = me.attributes.get(FOOTPRINT_LATTICE)
        if at is not None and (at.domain != 'FACE' or at.data_type != 'FLOAT_VECTOR'):
            me.attributes.remove(at); at = None
        at = at or me.attributes.new(FOOTPRINT_LATTICE, 'FLOAT_VECTOR', 'FACE')
        at.data.foreach_set('vector', face.astype(np.float32).ravel())
        lattice = FOOTPRINT_LATTICE
        laid = corners('gw_lattice')
        on = (den > 0) & (np.bincount(tp, weights=laid.mean(1), minlength=P) > 0) if laid is not None else den > 0
        wide = grid_widen(face[on].T)
        share = float((den[on] * (wide > 1)).sum() / den[on].sum()) if on.any() else 0.0
        print(f'[3926] {ob.name}: silver lattice widened on {share:.0%} of its texels '
              f'(up to {float(wide.max()) if wide.size else 0.0:.2f} times)', flush=True)
    ob['gw_px_texel'], ob['gw_px_res'] = texel, res
    print(f'[3926] {ob.name}: bake texel {texel:.6f} units at {res} px', flush=True)
    return texel, name, lattice
# Surface relief heights (issue 1517, Nov 21: the PC's 1415E atlases measured normal relief 0.2 deg against the 3.5 floor)
# Issue 2440 (Nov 30): the pearl shell is smooth poured nacre. The raised strand ridges (pearl_strand, was a fixed 0.3) and
# silver lines (silver_line, was 0.3) baked into lumps on the shell at camera 26, and the four-octave ripple (pearl_detail 4,
# pearl_ripple 0.6, pearl_rough 0.5) into blotchy shine; the strands and silver lines stay in the colour and metal. Cloud bake
# of I15_11 at 2048: normal relief 4.43 deg (live) to 2.78 deg, over the 0.47 Glasswright floor (tools/recipe/detail_check.py).
RELIEF = dict(pearl_scale=1.0, pearl_ripple=0.25, pearl_detail=1.0, pearl_strand=0.0, silver_line=0.0, tilt=0.6, came=1.0,
              hammer_scale=1.5, hammer=0.8, silver_scale=2.0, silver_twist=0.8,
              lead_rough=0.45, glass_rough=0.30, pearl_rough=0.15, silver_rough=0.50)
ZONES = {z: {} for z in ('gw_pearl', 'gw_silver', 'gw_mosaic', 'gw_lance', 'gw_smoke')}
ZONES.update({z: {} for z in ('cd5_frame', 'cd5_amber', 'cd5_violet', 'cd5_green', 'cd5_clear', 'cd5_silver')})
FALLBACK = 'gw_pearl'
DECALS = ()
GLOW = {
    'gw_gem_amber': (PANEL['amber'], LOOK['gem']['emission']), 'gw_gem_violet': (PANEL['violet'], LOOK['gem']['emission']),
    'gw_gem_green': (PANEL['green'], LOOK['gem']['emission']),
    'gw_prism_lens': (PANEL['violet'], .22),
    'gw_drive': ((0.62, 0.42, 1.0), 0.45), 'gw_drive_cut': ((0.78, 0.62, 1.0), 0.7), 'gw_drive_core': ((0.80, 0.62, 1.0), 0.9),
    'gw_reflector': (DRIVE['deep'], 0.45), 'gw_crystal': (DRIVE['cut'], 0.7), 'gw_white_core': (DRIVE['core'], 2.1),
    'gw_tip': (LOOK['tip']['base'], 4.0),
    'gw_light': (LIGHT, 1.4),
    'gw_beam': (BEAM, 2.6),
}
# Issue 4404: the micro material slot of every zone, as micro_libs.json maps it (tools/recipe/make_micro_libs.py). None is a
# light. Only an "atlas": 2 ship reads this.
MICRO_BY_ZONE = {zone: slot for slot, zones in {
    0: 'gw_pearl cd5_frame cd5_clear',  # pearl glass
    1: 'gw_silver cd5_silver',  # etched silver
    2: 'gw_mosaic cd5_amber cd5_violet cd5_green gw_gem_amber gw_gem_violet gw_gem_green',  # stained glass
    3: 'gw_smoke gw_lance gw_prism_lens',  # frosted crystal
    None: 'gw_drive gw_drive_cut gw_drive_core gw_reflector gw_crystal gw_white_core gw_tip gw_light gw_beam',  # lights
}.items() for zone in zones.split()}


def _attr(nt, name):
    from paint3 import node
    return node(nt, 'ShaderNodeAttribute', attribute_name=name)


def _spread(nt, fac):
    """a noise value stretched to -0.5..0.5 round its middle (Blender noise mostly sits between 0.3 and 0.7)"""
    from paint3 import node
    r = node(nt, 'ShaderNodeMapRange', clamp=True); nt.links.new(fac, r.inputs[0])
    r.inputs[1].default_value = 0.3; r.inputs[2].default_value = 0.7; r.inputs[3].default_value = -0.5; r.inputs[4].default_value = 0.5
    return r.outputs[0]


_REPORTED_LOOK_VARIANTS = set()


def _look_variant():
    """G3s is the kit finish. Named comparisons stay in GP1's private paint root."""
    from pathlib import Path
    variant = _os.environ.get('R209_LOOK_VARIANT', '')
    if not variant:
        return 'G3s'
    if variant not in ('G0', 'G1', 'G2', 'G3', 'G4', 'G5', 'G2s', 'G3s'):
        raise ValueError(f'unknown Glasswright look variant {variant!r}')
    if Path(_os.environ.get('R209_SHIP', '')).name != 'ithar_GP1.json':
        raise ValueError(f'{variant} is only for I15_11 (ithar_GP1)')
    from contrast_pilot import require_preview
    root = _os.environ.get('R209_PAINT_ROOT')
    if not root or _os.environ.get('R209_PAINT_VARIANT'):
        raise ValueError(f'{variant} needs its own preview paint root and no contrast pilot')
    require_preview(root)
    if variant not in _REPORTED_LOOK_VARIANTS:
        print(f'[2878] I15_11 {variant} preview stack', flush=True)
        _REPORTED_LOOK_VARIANTS.add(variant)
    return '' if variant == 'G0' else variant


def _panel_variant(c, variant, tint, glow):
    """Keep the seam positions and coloured leaf field. Change only the glass finish."""
    from paint3 import math_, mixc, node, ramp
    nt = c.nt
    if variant == 'G1':
        # Large, stretched colour currents within the old leaf layout, never random tiles.
        flow = c.noise(8.0, 2, .48, stretch=(.32, 1.15, 1.15), w=3.0)
        hs = node(nt, 'ShaderNodeHueSaturation')
        nt.links.new(math_(nt, 'ADD', .41, math_(nt, 'MULTIPLY', flow, .18)), hs.inputs['Hue'])
        hs.inputs['Saturation'].default_value = SATURATION * .60
        nt.links.new(tint, hs.inputs['Color'])
        return hs.outputs['Color']
    if variant == 'G2':
        # GP1 already has the R441 leaf field. Snap its soft boundary blends to one
        # of the four deep glass hues, using the authored glow only for depth.
        hsv = node(nt, 'ShaderNodeSeparateColor', mode='HSV')
        nt.links.new(tint, hsv.inputs[0])
        hue = hsv.outputs[0]
        palette = (
            (.11, (.34, .105, .013), (.90, .37, .050)),  # amber
            (.43, (.018, .18, .056), (.066, .48, .160)),  # green
            (.70, (.018, .063, .23), (.080, .24, .640)),  # blue
            (.93, (.11, .021, .24), (.38, .083, .670)),   # violet
        )
        depth = ramp(nt, glow, .06, .96)
        color = mixc(nt, *palette[0][1:], depth)
        for (edge, _, _), (_, deep, hot) in zip(palette, palette[1:]):
            # Each next colour replaces everything beyond the preceding hue boundary.
            color = mixc(nt, color, mixc(nt, deep, hot, depth), math_(nt, 'GREATER_THAN', hue, edge))
        return mixc(nt, color, mixc(nt, *palette[0][1:], depth), math_(nt, 'GREATER_THAN', hue, palette[-1][0]))
    hs = node(nt, 'ShaderNodeHueSaturation')
    hs.inputs['Saturation'].default_value = {'G3': SATURATION, 'G4': .75, 'G5': .79}[variant]
    nt.links.new(tint, hs.inputs['Color'])
    return hs.outputs['Color']


def surface_layers(c, zone, tiles, *, receiver=None):
    """(colour, height, roughness, metal[, emission]) node sockets for one zone, read by paint_stack.zone_material"""
    from paint3 import math_, mixc, mulc, node, ramp
    from contrast_pilot import active as contrast_active
    nt = c.nt
    contrast = contrast_active()
    variant = _look_variant()
    satin = variant in ('G2s', 'G3s')
    if satin:
        variant = variant[:-1]  # Panes, lances and glow use the parent graph unchanged.
    zero = math_(nt, 'ADD', 0.0, 0.0)
    if zone in ('gw_pearl', 'gw_lance'):
        L = receiver[0].LOOK['pearl'] if receiver and zone == 'gw_pearl' else LOOK['pearl']
        across, along = _attr(nt, 'gw_across').outputs['Fac'], _attr(nt, 'gw_along').outputs['Fac']
        # the same strands and silver lines as the review material, each line at least LINE_MIN_PX texels (issue 3926)
        px_attr = bake_footprint(c)[1]
        col, height, line = strands(nt, across, along, px=_attr(nt, px_attr).outputs['Fac'] if px_attr else None)
        # issue 2964 run 13d (Neon r13c: pitted lance barrels): a blown gather's drawn lance (gw_smooth 1) is combed glass,
        # so the silver lines, the poured ripple and the prism etching fade out along it (the canes fuse there, and their
        # lines broke into dark dashes); a mesh without the attribute reads 0 and keeps all three
        keep = _m(nt, 'SUBTRACT', 1.0, _attr(nt, 'gw_smooth').outputs['Fac'])
        line = _m(nt, 'MULTIPLY', line, keep)
        knot = _attr(nt, 'gw_knot').outputs['Fac']
        line = _m(nt, 'MULTIPLY', line, _m(nt, 'SUBTRACT', 1.0, _m(nt, 'MULTIPLY', knot, 0.5)))
        col = _mix(nt, col, (0.97, 0.96, 0.95), line)
        col = _mix(nt, col, L['tones'][3], _m(nt, 'MULTIPLY', knot, KNOT_MIX))
        if satin:                   # issue 2964 run 11: nacre streaks on the satin shell and the lance roots alike
            col = nacre(nt, col, across, along, line)
        if zone == 'gw_lance':      # pearl at the root, a faint amethyst glass cast toward the tip (x, length one: 0.19 to 0.48)
            t = node(nt, 'ShaderNodeMapRange', clamp=True); nt.links.new(c.x, t.inputs[0])
            t.inputs[1].default_value = 0.19; t.inputs[2].default_value = 0.48
            # issue 3957: at most LANCE_TINT, never the flat 100% PANEL violet that baked the bow needles into purple plastic
            if _os.path.basename(_os.environ.get('R209_SHIP', '')) in ('ithar_GL1.json', 'ithar_GS1.json'):
                col = mixc(nt, col, LANCE_GLASS, math_(nt, 'MULTIPLY', t.outputs[0], LANCE_TINT))
            else:
                col = mixc(nt, col, PANEL['violet'], t.outputs[0])
        metal = _m(nt, 'ADD', L['metallic'], _m(nt, 'MULTIPLY', line, 1 - L['metallic']))
        # Warming round (issue 1282): the game map is rougher than the review. Godot has no clear coat, so at 0.08 the key
        # light made tiny glints hot enough to bloom into a white halo at camera 170 (PC run W1C, shot q).
        base_rough = 0.13 if (contrast and zone == 'gw_pearl') else L['game_roughness']
        if zone == 'gw_pearl' and variant in ('G4', 'G5'):
            base_rough = .34 if variant == 'G4' else .27
        satin_shell = satin and zone == 'gw_pearl'
        if satin_shell:
            base_rough = .30
        rough = _m(nt, 'SUBTRACT', base_rough, _m(nt, 'MULTIPLY', line, 0.05 if contrast else 0.04))
        # Surface relief (issue 1517 floors, Nov 21): a gentle poured ripple, so the pearl is never a flat clay sheen (issue
        # 2440: the strands and silver lines no longer stand proud of it)
        rip = node(nt, 'ShaderNodeTexNoise'); rip.inputs['Scale'].default_value = cells_per_length() * (.32 if satin_shell else RELIEF['pearl_scale'])
        rip.inputs['Detail'].default_value = 0.0 if satin_shell else RELIEF['pearl_detail']; rip.inputs['Roughness'].default_value = 0.6
        nt.links.new(c.pos, rip.inputs['Vector'])
        h = _m(nt, 'SUBTRACT', height, _m(nt, 'MULTIPLY', line, 0.4))
        h = _m(nt, 'ADD', _m(nt, 'MULTIPLY', h, RELIEF['pearl_strand']),
               _m(nt, 'MULTIPLY', _m(nt, 'MULTIPLY', rip.outputs['Fac'], keep), .065 if satin_shell else RELIEF['pearl_ripple']))
        h = _m(nt, 'ADD', h, _m(nt, 'MULTIPLY', line, RELIEF['silver_line']))
        rough = _m(nt, 'ADD', rough, _m(nt, 'MULTIPLY', _spread(nt, rip.outputs['Fac']), .075 if satin_shell else RELIEF['pearl_rough']))
        if satin_shell:             # issue 3836: fine cane-flow streaks along the ship, never on combed canes (STREAK)
            v = _m(nt, 'ADD', _m(nt, 'MULTIPLY', ribbon_streaks(c, across, along, keep), RIBBON_STREAK['tone']),
                   _m(nt, 'MULTIPLY', cane_streaks(c, keep), STREAK['tone']))
            col = _mix(nt, col, NACRE['deep'], _m(nt, 'MAXIMUM', _m(nt, 'MULTIPLY', v, -2.0), 0.0))
            col = _mix(nt, col, NACRE['bright'], _m(nt, 'MAXIMUM', _m(nt, 'MULTIPLY', v, 2.0), 0.0))
        if contrast:
            # Clean optical depth where ribbons overlap (cool pearl crevice shadow, no wear or grime) plus strand sheen contrast.
            overlap = math_(nt, 'SUBTRACT', 1.0, ramp(nt, c.ao, 0.40, 0.96))
            col = mixc(nt, col, (0.50, 0.48, 0.56), math_(nt, 'MULTIPLY', overlap, 0.34))
            rough = _m(nt, 'ADD', rough, _m(nt, 'MULTIPLY', _m(nt, 'SUBTRACT', 0.5, height), 0.06))
        if zone == 'gw_pearl':     # the scale cue (issue 2409): prism etching on the shell; the lance stays smooth
            eh, emask = etching(nt, c.x, across, etched=variant == 'G3', pitch=frost_pitch() if satin_shell else None,
                               smooth=satin_shell)
            eh, emask = _m(nt, 'MULTIPLY', eh, keep), _m(nt, 'MULTIPLY', emask, keep)
            if satin_shell:
                eh = _m(nt, 'MULTIPLY', eh, 0.0)  # issue 3836 round 2: no prism pits on the satin shell (R572)
            h = _m(nt, 'ADD', h, eh)
            etch_tint = 0.08 if contrast or variant == 'G3' else ETCH['tint']
            etch_rough = 0.14 if contrast or variant == 'G3' else ETCH['rough']
            # issue 3836 round 2: on the satin shell the frost scatters milky (NACRE bright), never darker
            col = _mix(nt, col, NACRE['bright'] if satin_shell else L['iris'][3], _m(nt, 'MULTIPLY', emask, etch_tint))
            rough = _m(nt, 'ADD', rough, _m(nt, 'MULTIPLY', emask, etch_rough * (FROST_SATIN_ROUGH if satin_shell else 1.0)))
            if variant == 'G3':
                h = math_(nt, 'ADD', h, math_(nt, 'MULTIPLY', line, .055 if satin_shell else .16))
            if variant == 'G5':
                contact = ramp(nt, c.ao, .93, .47)
                wear = ramp(nt, c.noise(12, 2, .58, w=4.2), .42, .70)
                grime = math_(nt, 'MULTIPLY', contact, wear)
                scratch = ramp(nt, c.noise(155, 2, .52, stretch=(.14, 1.1, 1.3)), .64, .78)
                scratch = math_(nt, 'MULTIPLY', scratch, wear)
                col = mixc(nt, col, (.30, .23, .20), math_(nt, 'MULTIPLY', grime, .28))
                col = mixc(nt, col, L['base'], math_(nt, 'MULTIPLY', scratch, .25))
                h = math_(nt, 'SUBTRACT', h, math_(nt, 'MULTIPLY', scratch, .12))
                rough = math_(nt, 'ADD', rough, math_(nt, 'ADD', math_(nt, 'MULTIPLY', grime, .13),
                                                      math_(nt, 'MULTIPLY', scratch, .10)))
        rough = math_(nt, 'MAXIMUM', math_(nt, 'MINIMUM', rough, 0.95), 0.06)
        return col, h, rough, metal
    if zone in ('gw_silver', 'cd5_silver'):
        L = LOOK['silver']
        # relief (issue 1517): drawn silver wire, finely twisted, never a smooth tube
        tw = node(nt, 'ShaderNodeTexNoise'); tw.inputs['Scale'].default_value = cells_per_length() * RELIEF['silver_scale']
        tw.inputs['Detail'].default_value = 2.0; nt.links.new(c.pos, tw.inputs['Vector'])
        s_rough = 0.12 if contrast else SILVER_SATIN
        spread = RELIEF['silver_rough'] if contrast else SILVER_ROUGH_SPREAD    # run 12: no mirror-black blots
        # issue 3836 round 2: the drawn wire's twist catches a little darker and brighter along it (SILVER_TWIST_TONE)
        tone = math_(nt, 'MULTIPLY', _spread(nt, tw.outputs['Fac']), SILVER_TWIST_TONE)
        scol = mixc(nt, L['base'], tuple(v * 0.70 for v in L['base']), math_(nt, 'MAXIMUM', math_(nt, 'MULTIPLY', tone, -2.0), 0.0))
        return (scol, math_(nt, 'MULTIPLY', tw.outputs['Fac'], RELIEF['silver_twist']),
                math_(nt, 'ADD', s_rough, math_(nt, 'MULTIPLY', _spread(nt, tw.outputs['Fac']), spread)),
                L['metallic'])
    if zone == 'gw_smoke':      # R421 smoked inner lining: dark glass with a faint poured ripple, no glow, no metal
        L = LOOK['smoke']
        rip = node(nt, 'ShaderNodeTexNoise'); rip.inputs['Scale'].default_value = cells_per_length() * 2.0
        rip.inputs['Detail'].default_value = 3.0; nt.links.new(c.pos, rip.inputs['Vector'])
        return (mixc(nt, L['base'], L['base'], 0.0), math_(nt, 'MULTIPLY', rip.outputs['Fac'], L['ripple']),
                math_(nt, 'ADD', L['roughness'], math_(nt, 'MULTIPLY', _spread(nt, rip.outputs['Fac']), 0.1)), 0.0)
    if zone == 'gw_mosaic':
        L = LOOK['mosaic']
        tint = node(nt, 'ShaderNodeAttribute', attribute_name='gw_tint', attribute_type='GEOMETRY').outputs['Color']
        glow = _attr(nt, 'gw_glow').outputs['Fac']
        cells = node(nt, 'ShaderNodeTexVoronoi', voronoi_dimensions='3D'); cells.inputs['Scale'].default_value = cells_per_length()
        edges = node(nt, 'ShaderNodeTexVoronoi', voronoi_dimensions='3D', feature='DISTANCE_TO_EDGE')
        edges.inputs['Scale'].default_value = cells_per_length()
        nt.links.new(c.pos, cells.inputs['Vector']); nt.links.new(c.pos, edges.inputs['Vector'])
        if variant:
            tint = _panel_variant(c, variant, tint, glow)
        elif not contrast:
            tint = tile_swap(nt, tint, cells.outputs['Color'], glow)
        if not variant and SATURATION != 1.0:
            hs = node(nt, 'ShaderNodeHueSaturation'); hs.inputs['Saturation'].default_value = SATURATION
            nt.links.new(tint, hs.inputs['Color']); tint = hs.outputs['Color']
        sep = node(nt, 'ShaderNodeSeparateColor'); nt.links.new(cells.outputs['Color'], sep.inputs[0])
        bright = node(nt, 'ShaderNodeMapRange'); nt.links.new(sep.outputs[0], bright.inputs[0])
        bright.inputs[3].default_value, bright.inputs[4].default_value = (.78, 1.08) if contrast else (L['cell_lo'], L['cell_hi'])
        lead = node(nt, 'ShaderNodeMapRange', clamp=True); nt.links.new(edges.outputs['Distance'], lead.inputs[0])
        lead_w = L['lead'] * (1.15 if contrast else 1.0)
        # issue 3926: at least LINE_MIN_PX texels each side of the edge, lightened as much (the To Min), never dashes
        band = lead_band(bake_footprint(c)[0] * cells_per_length(), lead_w)
        lead.inputs[1].default_value, lead.inputs[2].default_value, lead.inputs[3].default_value = band
        if band[2] > 0:
            print(f'[3926] gw_mosaic lead {lead_w:.4f} cell drawn {band[1]:.4f} wide, darkest {1 - band[2]:.2f}', flush=True)
        # Issue 2964 run 13 (Neon 3037: the Voronoi leading read as cracked gravel): a blown gather's core (gw_blown 1) is
        # molten marbled glass in a cove, with no leading and a third of the per-cell tilt (run 12's jewel glints, Ryan Dec 7);
        # its colour currents come from gw_tint.
        blown = _attr(nt, 'gw_blown').outputs['Fac']
        open_glass = math_(nt, 'MAXIMUM', lead.outputs[0], blown)
        inner = math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', bright.outputs[0], open_glass), glow)
        if variant:
            # No per-cell emission noise or sparkle. Bounded smooth light through the leaf.
            transmit = {'G1': .85, 'G2': .31, 'G3': .90, 'G4': .045, 'G5': .43}[variant]
            energy = math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', glow, open_glass), transmit / EMISSIVE_STRENGTH)
            if satin and variant == 'G3' and _os.path.basename(_os.environ.get('R209_SHIP', '')) == 'ithar_GP1.json':
                # ORM already carries geometry AO. Keep stored light from filling the same contact shadow.
                # Only the low-AO joins dim; the tint, saturation and open glass stay on G3s.
                contact = ramp(nt, c.ao, .93, .42)
                energy = math_(nt, 'MULTIPLY', energy, math_(nt, 'SUBTRACT', 1., math_(nt, 'MULTIPLY', .42, contact)))
        else:
            sp = node(nt, 'ShaderNodeTexVoronoi', voronoi_dimensions='3D'); sp.inputs['Scale'].default_value = cells_per_length() * 3.1
            nt.links.new(c.pos, sp.inputs['Vector'])
            sps = node(nt, 'ShaderNodeSeparateColor'); nt.links.new(sp.outputs['Color'], sps.inputs[0])
            spark = node(nt, 'ShaderNodeMapRange', clamp=True); nt.links.new(sps.outputs[1], spark.inputs[0])
            spark.inputs[1].default_value = 1 - L['sparkle']; spark.inputs[4].default_value = .45 if contrast else 2.5
            energy = math_(nt, 'MULTIPLY', math_(nt, 'ADD', inner, spark.outputs[0]), L['emission'] / EMISSIVE_STRENGTH)
        emission = mulc(nt, tint, energy)
        body_gain = {'G1': .14, 'G2': .20, 'G3': .12, 'G4': .095, 'G5': .26}.get(variant, L['body'])
        body = mulc(nt, tint, body_gain)
        if variant == 'G4':
            # Dark reflective glass, with most colour in the reflected rim, not its emission.
            # A view-vector mask would bake the UV camera into the texture.
            body = mixc(nt, (.012, .013, .016), body, .68)
        col = mixc(nt, L['lead_rgb'], body, open_glass)      # dark leading between the cells
        metal = math_(nt, 'SUBTRACT', 1.0, open_glass)
        # Surface relief (issue 1517 floors, Nov 21): raised leading between the stones, each stone tilted its own way, and
        # hammered glass in every stone, so the panels catch the light like real stained glass, never a flat print
        ham = node(nt, 'ShaderNodeTexNoise'); ham.inputs['Scale'].default_value = cells_per_length() * RELIEF['hammer_scale']
        ham.inputs['Detail'].default_value = 3.0; ham.inputs['Roughness'].default_value = 0.55
        nt.links.new(c.pos, ham.inputs['Vector'])
        came = math_(nt, 'SUBTRACT', 1.0, open_glass)
        relief_k = 1.28 if contrast else 1.0
        tilt = RELIEF['tilt'] * (.50 if variant in ('G1', 'G2', 'G4') else 1.0)
        h = math_(nt, 'ADD', math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', sep.outputs[1], tilt * relief_k),
                                   math_(nt, 'SUBTRACT', 1.0, math_(nt, 'MULTIPLY', blown, 0.65))),
                  math_(nt, 'MULTIPLY', came, RELIEF['came'] * (1.35 if contrast else 1.0)))
        hammer = RELIEF['hammer'] * (.48 if variant in ('G1', 'G2', 'G4') else 1.0)
        # a blown gather's core (gw_blown 1) keeps a quarter of the hammering: the full grain glinted as white specks in
        # the coves under a low key (Ryan Dec 8 16:41 UTC)
        ham_k = math_(nt, 'SUBTRACT', 1.0, math_(nt, 'MULTIPLY', blown, 0.75))
        h = math_(nt, 'ADD', h, math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', ham.outputs['Fac'], open_glass), ham_k),
                                     hammer * relief_k))
        # the leading is matte; each stone keeps its own sheen, some glossier, some frosted (roughness spread, issue 1517)
        glass_base = 0.075 if contrast else L['roughness']
        if variant:
            glass_base = {'G1': .19, 'G2': .14, 'G3': .16, 'G4': .18, 'G5': .24}[variant]
        lead_r = RELIEF['lead_rough'] + (0.12 if contrast else 0.0)
        glass_spread = RELIEF['glass_rough'] if not variant else .12
        rough = math_(nt, 'ADD', glass_base, math_(nt, 'ADD', math_(nt, 'MULTIPLY', came, lead_r),
                                                   math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', sep.outputs[2], 0.5), glass_spread)))
        if variant == 'G4':
            metal = math_(nt, 'ADD', metal, math_(nt, 'MULTIPLY', open_glass, .52))
        if receiver:
            # Grade the glass before the silver lattice. Only the legacy emission above uses the 2.10 divisor.
            col, emission = _prism_pair(c, col, emission, open_glass, glow, receiver[1])
        # issue 3926 round 2: the silver lattice is the blown glass's leading; each of its lines at least LINE_MIN_PX texels
        grid_px = bake_footprint(c)[2]
        col, ridge, rough, metal, emission = _lead_finish(nt, col, rough, metal, emission,
                                                          px=_attr(nt, grid_px).outputs['Vector'] if grid_px else None)
        h = math_(nt, 'ADD', h, math_(nt, 'MULTIPLY', ridge, RELIEF['came']))
        return col, h, rough, metal, emission
    # inside zones (break-up only) and anything unlisted: a dim pearl-grey glass (issue 2409: glass is not metal, was 0.2)
    return mixc(nt, (0.35, 0.36, 0.40), (0.35, 0.36, 0.40), 0.0), zero, math_(nt, 'ADD', 0.3, 0.0), 0.0


def etching(nt, x, across, etched=False, pitch=None, smooth=False):
    """the prism etching (issue 2409): (height, facet mask 0..1). x is the ship station (length one), across the ribbon's own
    across coordinate (-1..1), so every band runs round the ribbon it is cut in and its facets follow that ribbon's width.
    Each band is ETCH['rows'] rows of small triangular prisms, alternate rows staggered by half a facet; a bevelled groove (the
    band's frame) runs along both edges of the band."""
    E = dict(ETCH, depth=.15, groove=.06) if etched else dict(ETCH)
    if pitch:
        E['pitch'] = pitch
    ph = _m(nt, 'FRACT', _m(nt, 'DIVIDE', x, E['pitch']))                  # 0..1 through one pitch
    inb = _m(nt, 'LESS_THAN', ph, E['band'])                               # inside the etched band
    bt = _m(nt, 'DIVIDE', ph, E['band'])                                   # 0..1 across the band (inside it)
    row = _m(nt, 'FLOOR', _m(nt, 'MULTIPLY', bt, E['rows']))
    rt = _m(nt, 'FRACT', _m(nt, 'MULTIPLY', bt, E['rows']))                # 0..1 inside a row
    s = _m(nt, 'FRACT', _m(nt, 'ADD', _m(nt, 'MULTIPLY', _m(nt, 'ADD', across, 1.0), E['facets'] * 0.5),
                         _m(nt, 'MULTIPLY', _m(nt, 'MODULO', row, 2.0), 0.5)))
    # a triangular prism: the ridge rises from the row's edges to its middle, and its flank tilts with the facet across, so
    # each prism has two cut faces that catch the light one at a time (flat facets, never noise)
    ridge = _m(nt, 'SUBTRACT', 1.0, _m(nt, 'ABSOLUTE', _m(nt, 'SUBTRACT', _m(nt, 'MULTIPLY', rt, 2.0), 1.0)))
    tilt = _m(nt, 'SUBTRACT', 1.0, _m(nt, 'ABSOLUTE', _m(nt, 'SUBTRACT', _m(nt, 'MULTIPLY', s, 2.0), 1.0)))
    facet = _m(nt, 'MINIMUM', ridge, tilt)
    # the frame: a bevelled groove just outside each band edge (V-shaped, E['frame'] of the band wide)
    fw = E['frame'] * E['band']
    d0 = _m(nt, 'ABSOLUTE', _m(nt, 'SUBTRACT', ph, -fw * 0.5))
    d1 = _m(nt, 'ABSOLUTE', _m(nt, 'SUBTRACT', ph, E['band'] + fw * 0.5))
    d2 = _m(nt, 'ABSOLUTE', _m(nt, 'SUBTRACT', ph, 1.0 - fw * 0.5))
    dmin = _m(nt, 'MINIMUM', _m(nt, 'MINIMUM', d0, d1), d2)
    groove = _m(nt, 'MAXIMUM', _m(nt, 'SUBTRACT', 1.0, _m(nt, 'DIVIDE', dmin, fw * 0.5)), 0.0)
    h = _m(nt, 'SUBTRACT', _m(nt, 'MULTIPLY', _m(nt, 'MULTIPLY', facet, inb), E['depth']), _m(nt, 'MULTIPLY', groove, E['groove']))
    if smooth:      # issue 3836 round 2: the band's frost as one even band, no facet dots (the satin shell)
        return h, inb
    return h, _m(nt, 'MULTIPLY', inb, _m(nt, 'SUBTRACT', 1.0, facet))


def trim_sheet():
    return {}


def decal_atlas():
    import numpy as np
    return np.zeros((2, 2, 4), dtype=np.float32)


def write_textures(folder, rows, decals):
    return []


def glow_material(zone, hull=False):
    import bpy
    rgb, power = GLOW[zone]
    if _look_variant() and zone == 'gw_light':
        rgb, power = (.40, .23, .54), .45  # dim amethyst under the bridge, no seafoam
    m = bpy.data.materials.new(f'ithar_glow_{zone}'); m.use_nodes = True
    b = m.node_tree.nodes.get('Principled BSDF')
    b.inputs['Base Color'].default_value = (*(v * 0.3 for v in rgb), 1)
    b.inputs['Roughness'].default_value = 0.18 if zone == 'gw_prism_lens' else 0.08
    b.inputs['Emission Color'].default_value = (*rgb, 1); b.inputs['Emission Strength'].default_value = power
    m['ps_glow'] = 1; m['authored_look'] = 1
    if hull:
        m['hull_surface'] = 1
    return m


# Interior Kit V2 (issue 1743, R416 Layer 3) under R420 (Ryan, Nov 22; contrib/opus/plans/global_cohesion_standard.md 3):
# deep annealed seafoam crystal bulkheads and struts, the same glass as the hull: faceted panes and fine annealing lines with a
# faint seafoam edge light (strength at most 0.6); zero metal, zero soot, zero grime. The amber, green and violet glass layers
# keep only a small shift of their own (at most 15 percent). The values match the 1741 breach interior.
# colours, layer tints and the glow strength live in godot/fx/faction_looks.json "interior" (one table for Blender and the game)
INSIDE_TRIMS = dict(main=dict(style='glass', seed=1748, cells=60, facet=0.12, line_w=2.5, rough=(0.08, 0.28),
                              glow=None))      # from faction_looks.json on first use


def inside_material(zone, trim=False):
    """the interior, seen only in the break-up: layered glass and light, opaque. trim: the insides carry the Interior Kit V2
    UVs, so the zone takes its role's colour and trim from INSIDE_ROLES (R420; the kit's zone colour and light are never read)"""
    import bpy
    src = bpy.data.materials.get(zone)
    if trim:
        import os, sys
        sh_ = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'shared')
        if sh_ not in sys.path: sys.path.insert(0, sh_)
        import interior_trim
        if zone in ('gw_in_frame', 'gw_in_amber', 'gw_in_socket', 'gw_in_violet'):
            interior_trim.wrap_sweeps(zone)
        if INSIDE_TRIMS['main']['glow'] is None:
            g = interior_trim.faction_interior('ithar')['glow']
            INSIDE_TRIMS['main']['glow'] = dict(rgb=tuple(g['rgb']), share=g['share'], strength=g['strength'])
            # Ryan, Nov 24 (pearl glass with glowing colour): the light cores and the rooms' crystals glow in their leaf colour,
            # inside the faction's area light budget (role_material caps the strength)
            for z, c in interior_trim.faction_interior('ithar').get('crystal_glow', {}).items():
                INSIDE_TRIMS[z] = dict(INSIDE_TRIMS['main'], glow=dict(rgb=tuple(c), share=g['share'], fill=0.8, strength=1.0))
            pearl = dict(INSIDE_TRIMS['main'], finish='porcelain', rough=(.16, .38))
            for z in ('deck', 'darkdeck', 'frame', 'gw_in_frame', 'cd5_frame', 'cd5_silver'):
                INSIDE_TRIMS[z] = pearl
            INSIDE_TRIMS['gw_in_socket'] = dict(pearl, finish='gilt', rough=(.23, .48), glow=None)
            INSIDE_TRIMS['gw_in_amber'].update(finish='gilt', rough=(.09, .34))
        t = interior_trim.faction_interior('ithar')
        core = (tuple(t['core_rgb']), t['core_strength']) if 'core_rgb' in t else None   # the rooms' crystal heart (Ryan, Nov 23)
        m = interior_trim.role_material(f'ithar_inside_{zone}', 'ithar', zone, interior_trim.roles_for('ithar', {}), INSIDE_TRIMS,
                                        core=core)
        m['authored_look'] = 1
        return m
    m = src.copy() if src else bpy.data.materials.new(zone)
    m.name = f'ithar_inside_{zone}'; m.use_nodes = True
    b = m.node_tree.nodes.get('Principled BSDF')
    if b is not None:
        b.inputs['Transmission Weight'].default_value = 0.0
    m['ps_inside'] = 1; m['authored_look'] = 1
    return m


def _prism_layer(c, coords, openness, old, weight, deep):
    """P10 continuous hull field, followed by the P11 grade in encoded bytes."""
    from paint3 import math_, mixc, node, ramp
    nt = c.nt

    def op(kind, a, b=None):
        return math_(nt, kind, a, b)

    def mul(a, b):
        return op('MULTIPLY', a, b)

    def total(*terms):
        # A (gain, socket) term is a scaled summand.
        parts = (mul(*v) if isinstance(v, tuple) else v for v in terms)
        value = next(parts)
        for v in parts:
            value = op('ADD', value, v)
        return value

    def mix(a, b, q):
        return total(a, (q, op('SUBTRACT', b, a)))

    def sin(x):
        return op('SINE', x)

    def cos(x):
        return op('COSINE', x)

    def exp(x):
        return op('EXPONENT', x)

    def crest(width, phase):
        return exp(mul(width, total(cos(phase), -1.0)))

    def soft(x, width):
        return mul(width, op('LOGARITHM', total(1.0, exp(mul(1.0 / width, x))), math.e))

    def combine(values, mode='RGB'):
        n = node(nt, 'ShaderNodeCombineColor', mode=mode)
        for i, v in enumerate(values):
            if isinstance(v, float):
                n.inputs[i].default_value = v
            else:
                nt.links.new(v, n.inputs[i])
        return n.outputs[0]

    def split(socket, mode='RGB'):
        n = node(nt, 'ShaderNodeSeparateColor', mode=mode)
        nt.links.new(socket, n.inputs[0])
        return tuple(n.outputs)[:3]

    def luminance(rgb):
        return total(*zip((0.2126, 0.7152, 0.0722), rgb))

    def encode(u):
        v = op('MAXIMUM', 0.0, u)
        return mix(mul(12.92, v), total((1.055, op('POWER', v, 1 / 2.4)), -0.055),
                   op('GREATER_THAN', v, 0.0031308))

    def decode(byte):
        v = mul(1 / 255, byte)
        return mix(mul(1 / 12.92, v), op('POWER', mul(1 / 1.055, total(v, 0.055)), 2.4),
                   op('GREATER_THAN', v, 0.04045))

    # P10 overlaps three waves in hull space. The dye uses the same field with a phase offset.
    x, d, h = coords
    t = 0.11 if deep else 0.0
    a = total((23, x), (137, d), (-67, h), (1.4, sin(total((18, x), (-43, d), (30, h)))),
              (0.48, sin(total((37, x), (43, d)))), t)
    b = total((-62, x), (84, d), (32, h), (1.57, sin(total((15, x), (62, d), (-20, h)))), -0.8 * t)
    p = total((54, x), (219, d), (48, h), (1.27, cos(total((23, x), (-37, d)))), (0.52, sin(b)), 1.4 * t)
    ca, cb, cc = crest(3.3, total(a, -0.48)), crest(6, total(b, 0.37)), crest(8, total(p, -0.42))
    pool = total(207.0, (21, sin(total((17, x), (44, d), (33, h)))), (12, sin(total((36, x), 1.4))))
    hue = total(pool, (54, sin(a)), (32, cos(b)), (17, sin(p)), (ca, total(66.0, (63, sin(total(b, -0.75))))),
                (cb, total(29.0, (24, sin(a)))), (15, cc))
    hue = total(145.0, soft(total(hue, -145.0), 18.0))
    hue = op('SUBTRACT', 402.0, soft(op('SUBTRACT', 402.0, hue), 8.0))
    for center, width, gain in ((354, 43, 31), (211, 25, -14), (252, 22, 9)):
        q = mul(1 / width, total(hue, -center))
        hue = total(hue, (gain, exp(mul(-1.0, mul(q, q)))))

    line = crest(21, total(a, -0.9))
    lace = crest(30, total(p, 1.6, (-0.41, cos(b))))
    hair = crest(38, total(b, -1.25, (0.74, sin(a))))
    fold = crest(10, total(a, -1.3, (0.28, sin(p))))
    hue = total(hue, (12, fold), (-17, hair), (17, lace))
    flare = total((0.26, line), (0.18, cb), (0.23, cc), (0.085, cos(total(a, 0.8))), (0.07, sin(total(b, 1.0))),
                  (0.39, lace), (0.25, hair))
    sat = total(0.960 if deep else 0.989, (-0.044, line), (-0.016, cc), (-0.011, cb), (-0.060, lace), (-0.024, hair))
    hue = op('FRACT', mul(1 / 360, hue))
    chroma = luminance(split(combine((hue, sat, 1.0), 'HSV')))
    if deep:
        power = mul(101.0, mul(total(0.79, (0.27, openness)), total(0.97, flare)))
        peak = op('MINIMUM', 178.0, mul(power, op('POWER', op('DIVIDE', 0.49, op('MAXIMUM', chroma, 0.14)), 0.25)))
    else:
        shoulder = op('DIVIDE', 1.0, total(1.0, exp(mul(22.0, op('SUBTRACT', 0.443, chroma)))))
        target = total(5.35, (12.3, openness), (shoulder, total(34.15, (-1.8, openness))),
                       (flare, total(9.0, (25, openness))))
        peak = op('MINIMUM', 150.0, op('DIVIDE', mul(0.993, target), chroma))

    def unwrap(v):
        # Allow for float error at the 75 degree boundary.
        return total(v, op('LESS_THAN', v, 75 / 360 - 1e-7))

    # Cross the red seam continuously. Preserve the old socket exactly on fully masked areas.
    prior = [mul(1 / 255, op('ROUND', mul(255.0, encode(z)))) for z in split(old)]
    u, s, v = split(combine(prior), 'HSV')
    hh = op('FRACT', mix(unwrap(u), unwrap(hue), weight))
    rgb = split(combine((hh, mix(s, sat, weight), mix(v, mul(1 / 255, peak), weight)), 'HSV'))

    # P11 grades the rounded sRGB bytes once. Keep base colours from crossing Y = 39 on rounding.
    raw = [op('ROUND', mul(255.0, z)) for z in rgb]
    if deep:
        high = op('MAXIMUM', 1.0, op('MAXIMUM', raw[0], op('MAXIMUM', raw[1], raw[2])))
        gain = op('MINIMUM', 1.0, mul(0.80, op('POWER', mul(1 / 150, high), 0.35)))
    else:
        y = luminance(raw)
        gain = total(0.84, (0.16, ramp(nt, y, 24.0, 38.5)), (-0.16, ramp(nt, y, 39.5, 58.0)))
    result = [op('ROUND', mul(z, mix(1.0, gain, weight))) for z in raw]
    if not deep:
        cross = mul(op('SUBTRACT', 1.0, op('LESS_THAN', y, 39.0)), op('LESS_THAN', luminance(result), 39.0))
        result = [mix(z, orig, cross) for z, orig in zip(result, raw)]
    return mixc(nt, old, combine([decode(z) for z in result]), op('GREATER_THAN', weight, 0.0))


def _prism_pair(c, color, emission, opening, glow, code):
    from paint3 import math_, node, ramp
    nt = c.nt
    pos = node(nt, 'ShaderNodeSeparateXYZ')
    nt.links.new(c.geo.outputs['Position'], pos.inputs[0])
    x, side, up = pos.outputs  # Blender to Godot is (x, up, -side). Depth is symmetric.
    depth = math_(nt, 'SQRT', math_(nt, 'ADD', math_(nt, 'MULTIPLY', side, side), 0.000002))
    coords = x, math_(nt, 'SUBTRACT', depth, 0.058), math_(nt, 'SUBTRACT', up, 0.046)
    ao = math_(nt, 'MULTIPLY', c.ao, math_(nt, 'ADD', 0.5, math_(nt, 'MULTIPLY', 0.5, c.aol)))
    openness = ramp(nt, ao, 145 / 255, 237 / 255)
    weight = math_(nt, 'MULTIPLY', opening, ramp(nt, glow, 0.0, 0.04))
    weight = math_(nt, 'MULTIPLY', weight, ramp(nt, x, -0.39, -0.28))
    if code == 'I16_11':  # The carrier marks its seafoam wells as a lattice keep-out.
        weight = math_(nt, 'MULTIPLY', weight, ramp(nt, _attr(nt, 'gw_lattice').outputs['Fac'], 0.6, 1.0))
    # At zero weight retain the legacy sockets, including GP1 contact shadows.
    return (_prism_layer(c, coords, openness, color, weight, False),
            _prism_layer(c, coords, openness, emission, weight, True))


def for_ship(code):
    """The reference CD5 and explicit look comparisons keep their original graphs."""
    from pathlib import Path
    from types import SimpleNamespace

    stem = Path(_os.environ.get('R209_SHIP', '')).stem
    if _os.environ.get('R209_LOOK_VARIANT') or _os.environ.get('R209_PAINT_VARIANT'):
        return None
    if (stem, code) not in (
        ('ithar_GP1', 'I15_11'), ('ithar_GL1', 'I11_37'), ('ithar_GS1', 'I14_23'),
        ('ithar_GA1', 'I16_11'), ('ithar_GV2', 'ithar_GV2'), ('ithar_GW4', 'ithar_GW4'),
    ):
        return None

    profile = SimpleNamespace(**globals())
    profile.PEARL_METAL = 0.0
    profile.LOOK = dict(LOOK, pearl=dict(LOOK['pearl'], metallic=profile.PEARL_METAL))
    profile.EMISSIVE_STRENGTH = 0.85  # Playback only. Do not divide the P10 dye by this value.
    profile.PARTS_EMISSIVE_ATLAS = True
    profile.AO_FLOOR = 0.28
    profile.AUTHORED_EXTRAS = dict(rim=0.08, rim_tint=0.15, ao_light=0.20, coat=0.08, coat_rough=0.36)

    def layers(c, zone, tiles):
        from paint3 import math_, node, ramp
        values = surface_layers(c, zone, tiles, receiver=(profile, code))
        if zone not in ('gw_pearl', 'gw_silver', 'gw_mosaic'):
            return values
        col, h, r, metal = values[:4]
        pos = node(c.nt, 'ShaderNodeSeparateXYZ')
        c.nt.links.new(c.geo.outputs['Position'], pos.inputs[0])
        stern = ramp(c.nt, pos.outputs[0], -0.28, -0.39)
        edge = ramp(c.nt, c.edge, 0.35, 0.74)
        if zone == 'gw_mosaic':
            floor = math_(c.nt, 'ADD', 0.295, math_(c.nt, 'MULTIPLY', metal, 0.36))
            floor = math_(c.nt, 'MAXIMUM', floor, math_(c.nt, 'MULTIPLY', stern, 0.79))
        else:
            floor = 0.655 if zone == 'gw_silver' else math_(c.nt, 'ADD', 0.58, math_(c.nt, 'MULTIPLY', edge, 0.075))
            floor = math_(c.nt, 'MAXIMUM', floor, math_(c.nt, 'MULTIPLY', stern, 0.825))
        r = math_(c.nt, 'ADD', floor, math_(c.nt, 'MULTIPLY', r, 0.065))
        return (col, h, r, metal) + values[4:]

    profile.surface_layers = layers
    return profile
