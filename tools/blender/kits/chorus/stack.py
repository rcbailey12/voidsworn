"""The Chorus finish: dry shell, weathered bone and wet living tissue."""

import bpy
import numpy as np

from paint3 import math_, mixc, mulc, node, ramp


SCALE = 1.0
# R411 item 3 (RULEBOOK 5.18): the Chorus maps say authored_look, so godot/render/look.gd gives them no READ lift; the tones below
# are the tones the game shows. Ship exteriors Wave 1 (issue 2410): the Chorus is non-metal everywhere (metal 0 in every zone,
# never in the old 0.4 to 0.48 middle); its two-sided split is wet against dry instead: wet dark crevices (roughness about 0.14)
# against dry chalky horn (0.6 to 0.85), and its scale cues are alien (plan section 8 item 1: pores and keratin ridges, never
# round lit windows or glowing slits, never red or magenta flesh on the hull).
AUTHORED_LOOK = True
CONTRAST_PILOT = dict(
    armour=('carapace', 'chitin', 'bone'),
    part_armour=('carapace', 'chitin', 'bone'),
    recess=('flesh', 'flesh2', 'hide', 'maw', 'pore', 'pit', 'carapace_joint'),
    shadow=.52,
    # Gentle neutral organic value support preserving olive-umber hide and weathered horn (zero metal, zero hue band).
    steps=((-.24, -.10), (.12, .26)),
    gains=(.82, 1.02, 1.22),
)
EMISSIVE_ATLAS = True
RECESS_AMBER = (.46, .19, .028)  # linear RGB at unit strength, below the battle glow threshold (0.8)
LAYERS = dict(ao_short=0.013, ao_long=0.045, edge_radius=0.0008, edge_gain=16,
              bump_distance=0.002, bump_strength=0.78)   # R341 round 3 (Neon): the horn grain holds at 1024 and 4096

# Linear RGB light and dark endpoints, with the zone's base roughness.
ZONES = {
    # R341 (Ryan, Nov 19): warm brown hide between the plates, not dark olive; round 3 (Neon): deep wet maroon-umber, well under
    # the horn so the plates separate at camera 170
    'flesh': ((.050, .025, .015), (.016, .008, .004), .20),
    'flesh2': ((.056, .026, .015), (.014, .006, .003), .22),
    'hide': ((.058, .030, .017), (.018, .009, .005), .22),
    'scar': ((.125, .081, .037), (.063, .038, .017), .37),
    'chitin': ((.128, .093, .031), (.060, .040, .013), .63),
    'bone': ((.52, .43, .27), (.26, .19, .10), .61),
    'tissue': ((.152, .076, .038), (.058, .026, .015), .23),
    'maw': ((.029, .019, .007), (.008, .005, .002), .19),
    'pore': ((.018, .013, .005), (.006, .004, .002), .31),
    'pit': ((.014, .009, .005), (.004, .003, .002), .9),   # issue 1291: dark open holes, matte (a wet disc flared white in C13 run J)
    'vein': ((.060, .040, .016), (.024, .016, .007), .23),
    # issue 1373: the spore's gill valleys read as flat yellow bars at the game's Chorus lift (look.gd READ 1.9); a muted
    # blush a step above the chitin keeps R259's "matte, never a glow" (only the spore craft uses this zone)
    'amber': ((.13, .072, .022), (.07, .036, .010), .5),
    # the armour shell: pale weathered horn on the keels and lips down to charred horn at the tucked roots (round 3)
    'carapace': ((.17, .122, .074), (.022, .014, .007), .55),
    'carapace_joint': ((.043, .030, .015), (.018, .010, .005), .22),
    # issue 3451: trailing veils bake into the parts atlas as dark fibrous leathery membrane instead of a plain glTF factor
    'membrane': ((.044, .021, .010), (.018, .008, .004), .93),
}
FALLBACK = 'flesh'
DECALS = ()
GLOW = {
    # R341: the bile light kept to the sac windows and deep in the vents, yellower and lower so no flat lime disc reads
    'bile': ((.52, .78, .06), 2.2),   # round 3 (Neon): the bile slits under the sac caps read as the Chorus at 170
    'bilewet': ((.22, .24, .03), .30),
    # round 3 (Neon): a restrained yellow-green glow at the veils' roots and main ribs, the torn tips stay dark
    'veilroot': ((.45, .68, .06), 1.0),
    'maw_amber': ((.99, .53, .11), 1.5),   # issue 1291: dimmer, so the throat's glow is not a flat orange sign
    'maw_amber_wet': ((.64, .25, .038), .51),
}
GLOW_HULL = ('bile', 'bilewet', 'veilroot')
# Approved, installed B21_11 (chorus_C11) and B22_11 (chorus_C14) pin their accepted zone split and palette (issue 3451).
LOCKED_ZONES = {k: v for k, v in ZONES.items() if k != 'membrane'}
LOCKED_GLOW = dict(GLOW, membrane=((.16, .06, .02), .12))
LOCKED_GLOW_HULL = ('bile', 'bilewet', 'membrane', 'veilroot')


WET = dict(rough=.14, tone=.55)     # a wet crevice: near-mirror wet roughness, the colour darkened toward the zone's shade
KERATIN = dict(scale=110.0, stretch=(.10, 1.0, 1.0), lo=.84, hi=.97, lift=.18, dark=.10)   # fine keratin ridges along the horn
PORE = dict(scale=90.0, lo=.08, hi=.17, gate=(.38, .58), depth=-.40, dark=.80)   # sparse breathing pores in the horn


def _wet(nt, col, shade, rough, wet, target_rough=None):
    """wet crevices against dry horn: where wet is 1 the surface goes wet (low roughness) and darker toward the shade"""
    w_rough = WET['rough'] if target_rough is None else target_rough
    col = mixc(nt, col, shade, math_(nt, 'MULTIPLY', wet, WET['tone']))
    rough = math_(nt, 'ADD', rough, math_(nt, 'MULTIPLY', wet, math_(nt, 'SUBTRACT', w_rough, rough)))
    return col, rough


def _keratin_and_pores(c):
    """issue 2410 scale cues on the horn: fine keratin ridges (thin raised lines a hand's width apart on a 10 unit ship, along
    the growth) and sparse pores (small dark wet pits in patches), both in the normal map as well as the colour, so the light
    shows them at camera 26 and they fall to a fine texture, not noise, at camera 170. Returns (ridges, pores) masks."""
    nt = c.nt; K = KERATIN; Pp = PORE
    ridges = _ridge(c, K['scale'], 2, K['stretch'], 4.7, K['lo'], K['hi'])
    ridges = math_(nt, 'MULTIPLY', ridges, ramp(nt, c.noise(6, 2, .5, w=3.3), .35, .6))
    pores = math_(nt, 'SUBTRACT', 1.0, ramp(nt, _voronoi(c, Pp['scale']), Pp['lo'], Pp['hi']))
    pores = math_(nt, 'MULTIPLY', pores, ramp(nt, c.noise(5, 2, .5, w=6.1), Pp['gate'][0], Pp['gate'][1]))
    return ridges, pores


def hard_layers(c, zone, base, shade, roughness):
    nt = c.nt
    variation = ramp(nt, c.noise(9, 2, .57), .21, .78)
    contact = ramp(nt, c.ao, .98, .67)
    tone = math_(nt, 'ADD', math_(nt, 'MULTIPLY', variation, .30),
                 math_(nt, 'MULTIPLY', contact, .74))
    pits = ramp(nt, c.noise(290, 2, .53), .30, .16)
    height = math_(nt, 'MULTIPLY', pits, -.15)
    fine_marks = c.noise(198, 2, .52, stretch=(1.55, .51, .61))
    fine_marks = ramp(nt, fine_marks, .62, .86)
    if zone == 'carapace':
        progress = node(nt, 'ShaderNodeAttribute', attribute_name='scute_progress').outputs['Fac']
        plate_tone = node(nt, 'ShaderNodeAttribute', attribute_name='scute_tone').outputs['Fac']
        tone = math_(nt, 'ADD', tone, math_(nt, 'MULTIPLY', plate_tone, .26))
        # Scatter fine growth marks near the free edge.
        margin = ramp(nt, progress, .65, .92)
        fine_marks = math_(nt, 'MULTIPLY', fine_marks, margin)
        # R341, the keratin texture: grooves running the length of each scute (a pangolin's striations), growth lines parallel
        # to the free lip, the root dark where it slides under the scute ahead, the lip worn paler
        # (round 2, the Board: coarse and strong enough to read at camera 26; round 3, Neon: the keel crests and lips worn pale,
        # the grooves and roots dark and chalky, the crests waxy)
        crest = node(nt, 'ShaderNodeAttribute', attribute_name='scute_ridge').outputs['Fac']
        grain = ramp(nt, c.noise(50, 2, .4, stretch=(.12, 1.0, 1.0)), .46, .6)
        lines = ramp(nt, math_(nt, 'SINE', math_(nt, 'MULTIPLY', progress, 19.0)), .7, .97)
        lines = math_(nt, 'MULTIPLY', lines, ramp(nt, progress, .2, .55))
        pitted = ramp(nt, c.noise(64, 2, .55), .63, .72)
        root = math_(nt, 'SUBTRACT', 1.0, ramp(nt, progress, .04, .4))
        lip = ramp(nt, progress, .86, .99)
        worn = math_(nt, 'MAXIMUM', ramp(nt, crest, .55, .95), lip)
        tone = math_(nt, 'ADD', tone, math_(nt, 'MULTIPLY', grain, .4))
        tone = math_(nt, 'ADD', tone, math_(nt, 'MULTIPLY', lines, .25))
        tone = math_(nt, 'ADD', tone, math_(nt, 'MULTIPLY', pitted, .4))
        tone = math_(nt, 'ADD', tone, math_(nt, 'MULTIPLY', root, .7))
        tone = math_(nt, 'SUBTRACT', tone, math_(nt, 'MULTIPLY', worn, .75))
        height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', grain, -.32))
        height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', lines, -.14))
        height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', pitted, -.25))
        # waxy 0.32 on the worn crests and lips, chalky 0.75 in the grooves and at the roots
        chalk = math_(nt, 'MAXIMUM', math_(nt, 'MAXIMUM', grain, root), pitted)
        roughness = math_(nt, 'ADD', .32, math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', 1.0, worn), math_(nt, 'ADD', .18, math_(nt, 'MULTIPLY', chalk, .25))))
    tone = math_(nt, 'ADD', tone, math_(nt, 'MULTIPLY', fine_marks, .07), clamp=True)
    height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', fine_marks, .10))
    rough = math_(nt, 'ADD', roughness, math_(nt, 'MULTIPLY', variation, .075))
    col = mixc(nt, base, shade, tone)
    if zone in ('chitin', 'carapace', 'bone'):
        from contrast_pilot import active as contrast_active
        contrast = contrast_active()
        if zone in ('chitin', 'carapace'):
            # issue 2410: keratin ridges and pores on the horn, wet in the contact crevices and the pores, dry on the faces
            ridges, pores = _keratin_and_pores(c)
            col = mixc(nt, col, shade, math_(nt, 'MULTIPLY', pores, PORE['dark']))
            col = mixc(nt, col, base, math_(nt, 'MULTIPLY', ridges, 0.22 if contrast else KERATIN['dark']))
            height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', ridges, KERATIN['lift'] * (1.35 if contrast else 1.0)))
            height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', pores, PORE['depth'] * (1.25 if contrast else 1.0)))
            wet = math_(nt, 'MAXIMUM', ramp(nt, c.ao, .78 if contrast else .72, .38), pores)
            col, rough = _wet(nt, col, shade, rough, wet, target_rough=.10 if contrast else None)
        if contrast:
            # Dry weathered bone highlights on convex horn ridges and distinct per-piece tone (metal 0.0, no wear).
            macro_ridge = math_(nt, 'MAXIMUM', c.edge, c.bevel_edge(.006, 18.0))
            rim = math_(nt, 'MULTIPLY', macro_ridge, ramp(nt, c.ao, .55, .92), clamp=True)
            col = mixc(nt, col, BONE, math_(nt, 'MULTIPLY', rim, .62))
            island = c.geo.outputs['Random Per Island']
            col = mixc(nt, col, shade, math_(nt, 'MULTIPLY', island, .32))
            rough = math_(nt, 'ADD', rough, math_(nt, 'MULTIPLY', rim, .16), clamp=True)
            height = math_(nt, 'MULTIPLY', height, 1.35)
    return col, height, rough, 0.0


# ---------------------------------------------------------------------------------------------------- the grown look
# Issue 1291 (Ryan, Nov 20, on C13 in game: "the flesh just looks like red clay", "none of [the armour] looks right"; he agreed
# the colour: muddy olive-brown hide, dark red veins, bone-to-horn chitin, the yellow-green glow kept). Ryan accepted it in game
# on C13 round G (Nov 20, R349, PR 1308), so it is the family's default: every Chorus ship gets it unless its recipe json says
# "chorus_look": "r341" (C12's first round G trial, opus1291c12a, missed it because the grown look was still opt-in; Ryan
# caught the old skin on its sheet). Linear RGB.
def _look():
    import json, os
    try:
        with open(os.environ.get('R209_SHIP', ''), encoding='utf-8') as f:
            return json.load(f).get('chorus_look', 'grown')
    except (OSError, ValueError):
        return 'grown'


LOOK = _look()
if LOOK == 'grown':
    # issue 1291: the bile light lower, so the sacs' slits and the glands' depths read as a glow, not white streaks in game
    GLOW['bile'] = ((.52, .78, .06), 1.1)
    LOCKED_GLOW['bile'] = ((.52, .78, .06), 1.1)
    # the veils: tan leathery membrane with the warm light faint through it (the concept), not glossy maroon
    LOCKED_GLOW['membrane'] = ((.14, .055, .02), .06)   # round D: kept for locked B21_11/B22_11
    # deeper relief: the hide's creases must read in the light at camera 26, not only in the colour
    LAYERS.update(bump_distance=0.004, bump_strength=1.0)
GROWN = {
    # hide: muddy olive-brown, light and dark ends, base roughness (matte)
    'flesh': ((.112, .085, .046), (.024, .016, .009), .72),
    'flesh2': ((.098, .072, .039), (.020, .013, .007), .68),
    'hide': ((.106, .081, .044), (.022, .015, .008), .72),
    'scar': ((.13, .10, .06), (.05, .036, .02), .55),
    'tissue': ((.105, .052, .030), (.030, .013, .008), .38),   # raw transition tissue round the vents and spine roots: redder, wetter
    'vein': ((.050, .009, .007), (.016, .003, .002), .40),     # dark red blood vessels, never maroon flesh
    'pore': ((.062, .045, .026), (.030, .020, .012), .45),     # round D: a pit in the hide's own colour, never a black rivet
    'maw': ((.030, .012, .007), (.008, .003, .002), .22),
    'pit': ((.016, .007, .005), (.004, .002, .001), .9),
    # chitin grown out of the hide: pale bone on the worn crests and lips to dark horn at the roots
    'carapace': ((.056, .044, .026), (.013, .009, .005), .62),   # round D: darker, nearer the hide, rough
    'chitin': ((.20, .155, .085), (.04, .028, .013), .55),
    'membrane': ((.044, .021, .010), (.018, .008, .004), .93),
}
VEIN_RED = (.045, .007, .006)
FOLD_RED = (.040, .010, .007)   # round D: the wet dark red deep in the folds (the concept's warm shadows)
PAD = (.15, .135, .09)   # the dusty crowns of the hide's pads
BONE = (.22, .18, .115)   # worn chitin at a lip (round D: duller)
MOTTLE = ((.072, .066, .034), (.068, .042, .024), (.036, .028, .018))   # greener, browner, darker patches of the hide


def _voronoi(c, scale, feature='F1', out='Distance'):
    nt = c.nt
    v = node(nt, 'ShaderNodeTexVoronoi', feature=feature)
    v.inputs['Scale'].default_value = scale
    if 'Randomness' in v.inputs:
        v.inputs['Randomness'].default_value = .9
    nt.links.new(c.pos, v.inputs['Vector'])
    return v.outputs[out]


def _ridge(c, scale, detail, stretch, w, lo, hi):
    """thin lines where a noise crosses its middle (wrinkles, veins)"""
    nt = c.nt
    n = c.noise(scale, detail, .55, stretch=stretch, w=w)
    band = math_(nt, 'SUBTRACT', 1.0, math_(nt, 'MULTIPLY', math_(nt, 'ABSOLUTE', math_(nt, 'SUBTRACT', n, .5)), 2.0))
    return ramp(nt, band, lo, hi)


def _recess_glow(c, zone, layers, detail):
    # R411: even the strongest vein or pore pattern needs short-range occlusion to glow.
    if zone in ('vein', 'pore'):
        detail = 1.0
    elif zone not in ('flesh', 'flesh2', 'hide'):
        return layers
    cavity = ramp(c.nt, c.ao, .90, .35)
    glow = math_(c.nt, 'MULTIPLY', cavity, detail)
    amber = mixc(c.nt, (0.0, 0.0, 0.0), RECESS_AMBER, glow)
    return (*layers, amber)


def grown_flesh(c, zone, base, shade, roughness):
    """the hide (issue 1291): elephant-skin creases and a crack network that read at camera 26, pores and fine grain for the
    close-up, dark red veins, broad olive and brown mottling; matte, wet only in the folds and cavities. The relief goes to
    the normal map (height) and the roughness as well as the colour, so the light shows it."""
    nt = c.nt
    folds = ramp(nt, c.noise(38, 3, .64, stretch=(.31, 1.42, 1.42), w=.19), .37, .62)
    recess = ramp(nt, c.ao, .9, .32)
    # wrinkles: two families of long creases (round the body and along it), each strong where a broad noise says so
    turn = ramp(nt, c.noise(5, 2, .5, w=4.2), .4, .6)
    wr_a = _ridge(c, 16.0, 3, (1.0, .32, .32), .37, .62, .93)
    wr_b = _ridge(c, 19.0, 3, (.3, 1.0, 1.0), 1.13, .62, .93)
    wr_c = _ridge(c, 42.0, 2, (1.0, .5, .5), 3.7, .76, .96)
    wr = math_(nt, 'MAXIMUM', math_(nt, 'MULTIPLY', wr_a, turn), math_(nt, 'MULTIPLY', wr_b, math_(nt, 'SUBTRACT', 1.0, turn)))
    wr = math_(nt, 'MAXIMUM', wr, math_(nt, 'MULTIPLY', wr_c, .7))
    fine = _ridge(c, 95.0, 2, (1.0, .45, .45), 2.9, .8, .97)
    # the crack network between the skin's raised pads (an elephant's hide), patchy
    edge = _voronoi(c, 62.0, 'DISTANCE_TO_EDGE')
    cracks = math_(nt, 'SUBTRACT', 1.0, ramp(nt, edge, .0, .07))
    cracks = math_(nt, 'MULTIPLY', cracks, math_(nt, 'MULTIPLY', ramp(nt, c.noise(7, 2, .5, w=1.7), .45, .65), .7))
    veins = _ridge(c, 11.0, 4, (.7, 1.0, 1.0), 2.3, .89, .985)   # round D: wider, so they read in game
    veins = math_(nt, 'MULTIPLY', veins, ramp(nt, c.noise(3, 2, .5, w=5.1), .42, .62))
    pores = math_(nt, 'SUBTRACT', 1.0, ramp(nt, _voronoi(c, 240.0), .04, .16))
    pores = math_(nt, 'MULTIPLY', pores, ramp(nt, c.noise(9, 2, .5, w=2.3), .45, .62))
    grain = c.noise(320, 2, .55)
    cavity = math_(nt, 'MAXIMUM', math_(nt, 'MULTIPLY', folds, .7), math_(nt, 'MULTIPLY', recess, .9))
    dark = math_(nt, 'MAXIMUM', cavity, math_(nt, 'MAXIMUM', math_(nt, 'MULTIPLY', wr, 1.0), math_(nt, 'MULTIPLY', cracks, .45)))
    dark = math_(nt, 'MAXIMUM', dark, math_(nt, 'MULTIPLY', fine, .55))
    # the raised pads between the creases catch the light paler (dust on the crowns)
    pads = math_(nt, 'MULTIPLY', ramp(nt, edge, .05, .2), math_(nt, 'SUBTRACT', 1.0, wr))
    col = mixc(nt, base, shade, dark)
    for k, mc in enumerate(MOTTLE):
        m = ramp(nt, c.noise(3.2 + 1.3 * k, 3, .55, w=.7 + 1.1 * k), .52, .7)
        col = mixc(nt, col, mc, math_(nt, 'MULTIPLY', m, .45))
    col = mixc(nt, col, VEIN_RED, math_(nt, 'MULTIPLY', veins, .95))
    deep = math_(nt, 'MULTIPLY', ramp(nt, folds, .65, .95), ramp(nt, c.ao, .7, .35))
    col = mixc(nt, col, FOLD_RED, math_(nt, 'MULTIPLY', deep, .45))
    from contrast_pilot import active as contrast_active
    contrast = contrast_active()
    col = mixc(nt, col, PAD, math_(nt, 'MULTIPLY', pads, .62 if contrast else .3))
    col = mixc(nt, col, shade, math_(nt, 'MULTIPLY', pores, .88 if contrast else .75))
    height = math_(nt, 'MULTIPLY', folds, -.12)
    height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', wr, -.5))
    height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', cracks, -.12))
    height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', fine, -.08))
    height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', veins, .22))
    height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', pores, -.18))
    height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', grain, .04))
    if contrast:
        height = math_(nt, 'MULTIPLY', height, 1.38)
    # wet only deep in the folds and the cavities (the concept's skin is matte; a wet sheen all over read as glossy clay)
    wet = math_(nt, 'MAXIMUM', math_(nt, 'MULTIPLY', folds, .76 if contrast else .6), ramp(nt, c.ao, .68 if contrast else .55, .2))
    wet = math_(nt, 'MAXIMUM', wet, math_(nt, 'MULTIPLY', deep, .90 if contrast else .8))
    if contrast:
        wet = math_(nt, 'MAXIMUM', wet, math_(nt, 'MULTIPLY', wr, .68))
    wet_min = .08 if contrast else .12
    dry_base = min(.84, roughness + .08) if contrast else roughness
    rough = math_(nt, 'SUBTRACT', dry_base, math_(nt, 'MULTIPLY', wet, max(0.0, dry_base - wet_min)))
    rough = math_(nt, 'ADD', rough, math_(nt, 'MULTIPLY', c.noise(9, 2, .5), .08), clamp=True)
    slits_and_pores = math_(nt, 'MAXIMUM', wr, pores)
    return _recess_glow(c, zone, (col, height, rough, 0.0), slits_and_pores)


def grown_chitin(c, zone, base, shade, roughness):
    """the grown shell (issue 1291): dark horn at the root where it grows out of the hide, paling to bone on the ridges and the
    worn lip, fine growth lines across it and a fibrous grain along it; no blotches (a mottle read as camouflage paint)"""
    nt = c.nt
    progress = node(nt, 'ShaderNodeAttribute', attribute_name='scute_progress').outputs['Fac']
    crest = node(nt, 'ShaderNodeAttribute', attribute_name='scute_ridge').outputs['Fac']
    plate_tone = node(nt, 'ShaderNodeAttribute', attribute_name='scute_tone').outputs['Fac']
    root = math_(nt, 'SUBTRACT', 1.0, ramp(nt, progress, .05, .55))
    pale = math_(nt, 'MAXIMUM', ramp(nt, crest, .45, .9), ramp(nt, progress, .85, .99))
    # round D: the growth lines wander (a noise added to the progress), so they read as grown, not machined
    warp = math_(nt, 'MULTIPLY', c.noise(14, 2, .5), .08)
    lines = ramp(nt, math_(nt, 'SINE', math_(nt, 'MULTIPLY', math_(nt, 'ADD', progress, warp), 41.0)), .62, .97)
    grain = ramp(nt, c.noise(60, 3, .45, stretch=(.15, 1.0, 1.0)), .4, .65)
    pits = math_(nt, 'SUBTRACT', 1.0, ramp(nt, _voronoi(c, 180.0), .03, .12))
    contact = ramp(nt, c.ao, .95, .5)
    dark = math_(nt, 'ADD', math_(nt, 'MULTIPLY', root, .75), math_(nt, 'MULTIPLY', contact, .5))
    dark = math_(nt, 'ADD', dark, math_(nt, 'MULTIPLY', lines, .12))
    dark = math_(nt, 'ADD', dark, math_(nt, 'MULTIPLY', grain, .22))
    from contrast_pilot import active as contrast_active
    contrast = contrast_active()
    dark = math_(nt, 'ADD', dark, math_(nt, 'MULTIPLY', plate_tone, .55 if contrast else .15))
    mott = ramp(nt, c.noise(4.5, 3, .55, w=2.9), .4, .7)
    dark = math_(nt, 'ADD', dark, math_(nt, 'MULTIPLY', mott, .25))
    dark = math_(nt, 'SUBTRACT', dark, math_(nt, 'MULTIPLY', pale, .40 if contrast else .15), clamp=True)
    col = mixc(nt, base, shade, dark)
    col = mixc(nt, col, BONE, math_(nt, 'MULTIPLY', ramp(nt, progress, .82 if contrast else .9, 1.0), .76 if contrast else .3))   # the worn lip pales toward bone
    if contrast:
        # Dry weathered bone highlight on exposed horn rims and dorsal crests (metal 0.0, no metallic wear).
        macro_ridge = math_(nt, 'MAXIMUM', c.edge, c.bevel_edge(.006, 18.0))
        rim = math_(nt, 'MULTIPLY', macro_ridge, ramp(nt, c.ao, .55, .90), clamp=True)
        col = mixc(nt, col, BONE, math_(nt, 'MULTIPLY', rim, .60))
    height = math_(nt, 'ADD', math_(nt, 'MULTIPLY', lines, -.2), math_(nt, 'MULTIPLY', grain, -.18))
    height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', pits, -.15))
    rough = math_(nt, 'ADD', .62 if contrast else .5,
                  math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', 1.0, pale), math_(nt, 'ADD', .12, math_(nt, 'MULTIPLY', grain, .24 if contrast else .2))))
    # issue 2410 scale cues: fine keratin ridges along the growth and sparse pores, raised and pitted in the normal map; the
    # ridges' tops catch the light a little paler, the pores are dark wet pits
    ridges, pores = _keratin_and_pores(c)
    ridges = math_(nt, 'MULTIPLY', ridges, math_(nt, 'SUBTRACT', 1.0, math_(nt, 'MULTIPLY', root, .7)))   # worn off at the root
    col = mixc(nt, col, BONE, math_(nt, 'MULTIPLY', ridges, .38 if contrast else .12))
    col = mixc(nt, col, shade, math_(nt, 'MULTIPLY', pores, PORE['dark']))
    height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', ridges, KERATIN['lift'] * (1.45 if contrast else 1.0)))
    height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', pores, PORE['depth'] * (1.35 if contrast else 1.0)))
    if contrast:
        height = math_(nt, 'MULTIPLY', height, 1.35)
    # wet crevices against dry horn: the root where the scute grows out of the wet hide and slides under the one ahead, the
    # deep contact shadow between scutes and the pores are wet; the faces, crests and lips stay dry and chalky
    wet = math_(nt, 'MULTIPLY', ramp(nt, root, .50 if contrast else .55, .95), ramp(nt, c.ao, .92 if contrast else .9, .55))
    wet = math_(nt, 'MAXIMUM', wet, ramp(nt, c.ao, .72 if contrast else .62, .30))
    wet = math_(nt, 'MAXIMUM', wet, pores)
    col, rough = _wet(nt, col, shade, rough, wet, target_rough=.08 if contrast else None)
    return col, height, rough, 0.0


def _base_layers(c, zone):
    nt = c.nt
    base, shade, roughness = ZONES[zone]
    if LOOK == 'grown' and zone in GROWN:
        base, shade, roughness = GROWN[zone]
        if zone == 'carapace':
            return grown_chitin(c, zone, base, shade, roughness)
        if zone not in ('chitin', 'bone', 'maw', 'pore', 'pit'):
            return grown_flesh(c, zone, base, shade, roughness)
    if zone in ('chitin', 'bone', 'carapace'):
        return hard_layers(c, zone, base, shade, roughness)
    folds = ramp(nt, c.noise(38, 3, .64, stretch=(.31, 1.42, 1.42), w=.19), .37, .62)
    recess = ramp(nt, c.ao, .86, .34)
    dark = math_(nt, 'MAXIMUM', math_(nt, 'MULTIPLY', folds, .75),
                 math_(nt, 'MULTIPLY', recess, .70))
    pores = c.noise(240, 2, .55)
    height = math_(nt, 'ADD', math_(nt, 'MULTIPLY', folds, -.10),
                   math_(nt, 'MULTIPLY', pores, .025))
    rough = math_(nt, 'ADD', roughness, math_(nt, 'MULTIPLY', folds, .05))
    layers = mixc(nt, base, shade, dark), height, rough, 0.0
    return _recess_glow(c, zone, layers, ramp(nt, folds, .65, .95))


_REPORTED_LOOK_VARIANTS = set()


def _look_variant():
    """Issue 3018 run 3: the approved C1+A3b satin stack is the Chorus default
    on every hull. A named look is a private B21_11 comparison: C0 is the old
    finish, A1 to A3 keep the ordinary paint, C1 to C5 are older paint studies."""
    import os
    from pathlib import Path
    import sys
    # The stack-cover self-test loads this file without tools/blender/kits on sys.path (2878 r3 armour bake, A1).
    kits = str(Path(__file__).resolve().parent.parent)
    if kits not in sys.path: sys.path.insert(0, kits)
    from chorus.armour_variants import DEFAULT, preview_variant
    if not os.environ.get('R209_LOOK_VARIANT', ''):
        code = Path(os.environ.get('R209_SHIP', '')).stem
        if code not in _REPORTED_LOOK_VARIANTS:
            print(f'[3018] {code} Chorus default {DEFAULT} satin stack', flush=True)
            _REPORTED_LOOK_VARIANTS.add(code)
        return DEFAULT
    variant = preview_variant()
    if variant == 'C0' or variant in ('A1', 'A2', 'A3'):
        return ''  # The old finish, or geometry only on the ordinary paint graph.
    if variant not in _REPORTED_LOOK_VARIANTS:
        print(f'[2878] B21_11 {variant} preview stack', flush=True)
        _REPORTED_LOOK_VARIANTS.add(variant)
    return 'C1' if variant == 'A3b' else variant


# Crown and root in linear RGB. Even the worn horn stays dark brown, never ivory.
SHELL_VARIANTS = {
    'C1': ((.105, .053, .025), (.019, .008, .004)),
    'C2': ((.148, .089, .049), (.052, .026, .015)),
    'C3': ((.083, .049, .034), (.015, .008, .006)),
    'C4': ((.130, .072, .040), (.029, .013, .008)),
    'C5': ((.068, .044, .034), (.016, .008, .007)),
}
HARD_ZONES = ('carapace', 'chitin', 'bone', 'scar')


def _satin_roughness(nt, dry, damp, wet):
    return math_(nt, 'ADD', dry, math_(nt, 'MULTIPLY', damp, math_(nt, 'SUBTRACT', wet, dry)))


BOW_FIBRE_RADIUS = .45  # ship units: the angular fibre spacing matches the flank grain part way out on the bow dome


def _radial_fibres(c):
    """Fibres that run out from the hull axis (constant along each meridian)."""
    nt = c.nt
    r = math_(nt, 'SQRT', math_(nt, 'ADD', math_(nt, 'ADD', math_(nt, 'MULTIPLY', c.y, c.y),
                                                   math_(nt, 'MULTIPLY', c.z, c.z)), .0025))
    v = node(nt, 'ShaderNodeCombineXYZ')
    nt.links.new(c.x, v.inputs[0])
    nt.links.new(math_(nt, 'MULTIPLY', math_(nt, 'DIVIDE', c.y, r), BOW_FIBRE_RADIUS), v.inputs[1])
    nt.links.new(math_(nt, 'MULTIPLY', math_(nt, 'DIVIDE', c.z, r), BOW_FIBRE_RADIUS), v.inputs[2])
    mp = node(nt, 'ShaderNodeMapping')
    mp.inputs['Scale'].default_value = (.07, 1., 1.)
    nt.links.new(v.outputs[0], mp.inputs['Vector'])
    n = node(nt, 'ShaderNodeTexNoise', noise_dimensions='4D')
    n.inputs['Scale'].default_value = 150
    n.inputs['Detail'].default_value = 2
    n.inputs['Roughness'].default_value = .5
    n.inputs['W'].default_value = 2.3
    nt.links.new(mp.outputs[0], n.inputs['Vector'])
    return ramp(nt, n.outputs['Fac'], .47, .58)


def _end_facing(c):
    """1 where the skin faces fore or aft (the bow dome), 0 on the flanks."""
    nt = c.nt
    nx = node(nt, 'ShaderNodeSeparateXYZ')
    nt.links.new(c.geo.outputs['Normal'], nx.inputs[0])
    facing = ramp(nt, math_(nt, 'ABSOLUTE', nx.outputs[0]), .5, .8)
    # The meridians crowd below a pixel at the very tip; keep the plain
    # grain on that small cap so it does not read as a smooth grey disc.
    r = math_(nt, 'SQRT', math_(nt, 'ADD', math_(nt, 'MULTIPLY', c.y, c.y), math_(nt, 'MULTIPLY', c.z, c.z)))
    return math_(nt, 'MULTIPLY', facing, ramp(nt, r, .06, .2))


LOCKED_SHIP_STEMS = ('chorus_C11', 'chorus_C14')
LOCKED_GAME_CODES = ('B21_11', 'B22_11')

# Issue 3451: unified warm dark-umber satin chitin palette for non-carapace organic zones under C1+A3b.
# Linear RGB (crown/open face, recessed/shade, open-face roughness base, wet-crevice target roughness).
SATIN_ORGAN_ZONES = {
    'flesh': ((.076, .040, .021), (.024, .011, .006), .61, .34),
    'flesh2': ((.064, .033, .017), (.020, .009, .005), .60, .34),
    'hide': ((.074, .039, .020), (.024, .011, .006), .61, .34),
    'tissue': ((.062, .027, .015), (.018, .007, .004), .58, .34),
    'vein': ((.042, .016, .009), (.014, .005, .003), .56, .34),
    'pore': ((.036, .018, .010), (.013, .006, .003), .66, .38),
    'maw': ((.024, .011, .006), (.009, .004, .002), .58, .38),
    'carapace_joint': ((.044, .022, .011), (.016, .007, .004), .60, .34),
    'amber': ((.122, .062, .015), (.046, .020, .006), .76, .76),
}


def _ship_stem():
    import os
    from pathlib import Path
    return Path(os.environ.get('R209_SHIP', '')).stem


def _satin_scutes_locked(c, zone, layers):
    """Exact approved C1+A3b satin stack pinned for installed B21_11 and B22_11."""
    if zone == 'pit':
        return layers[:4]  # Keep open holes matte, not little wet mirrors.
    nt = c.nt
    col, height, rough, metal = layers[:4]
    mottle = ramp(nt, c.noise(13, 3, .58, w=3.7), .33, .69)
    if zone == 'carapace':
        recess = node(nt, 'ShaderNodeAttribute', attribute_name='scute_damp').outputs['Fac']
        wet = ramp(nt, recess, .46, .88)
        grain = ramp(nt, c.noise(60, 3, .45, stretch=(.15, 1., 1.)), .40, .65)
        flecks = ramp(nt, c.noise(165, 2, .53, stretch=(.72, 1., 1.), w=5.1), .42, .63)
        fibres = ramp(nt, c.noise(150, 2, .5, stretch=(.07, 1., 1.), w=2.3), .47, .58)
        fibres = _satin_roughness(nt, fibres, _end_facing(c), _radial_fibres(c))
        ridges, pores = _keratin_and_pores(c)
        col = mixc(nt, (.083, .044, .024), (.100, .057, .030), mottle)
        col = mixc(nt, col, (.047, .024, .013), math_(nt, 'MULTIPLY', grain, .82))
        col = mixc(nt, col, (.045, .022, .012), math_(nt, 'MULTIPLY', fibres, .85))
        col = mixc(nt, col, (.124, .072, .037), math_(nt, 'MULTIPLY', flecks, .34))
        col = mixc(nt, col, (.061, .030, .017), math_(nt, 'MULTIPLY', pores, .38))
        col = mixc(nt, col, (.070, .036, .019), math_(nt, 'MULTIPLY', wet, .28))
        crown = node(nt, 'ShaderNodeAttribute', attribute_name='scute_sac_skin').outputs['Fac']
        tint = node(nt, 'ShaderNodeMixRGB', blend_type='MULTIPLY')
        nt.links.new(crown, tint.inputs[0])
        nt.links.new(col, tint.inputs[1])
        tint.inputs[2].default_value = (.76, .72, .70, 1.)
        mouth = node(nt, 'ShaderNodeAttribute', attribute_name='scute_sac_mouth').outputs['Fac']
        inner = ramp(nt, mouth, .16, .90)
        col = mixc(nt, tint.outputs[0], (.013, .005, .003), inner)
        height = math_(nt, 'MULTIPLY', grain, -.18)
        height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', fibres, -.18))
        height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', ridges, KERATIN['lift']))
        height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', pores, PORE['depth']))
        crest = node(nt, 'ShaderNodeAttribute', attribute_name='scute_ridge').outputs['Fac']
        dry = math_(nt, 'ADD', .66, math_(nt, 'MULTIPLY', mottle, .12))
        dry = math_(nt, 'ADD', dry, math_(nt, 'MULTIPLY', crest, .06))
        dry = math_(nt, 'ADD', dry, math_(nt, 'MULTIPLY', fibres, .16), clamp=True)
        rough = _satin_roughness(nt, dry, ramp(nt, recess, .52, .92), .36)
        rough = _satin_roughness(nt, rough, ramp(nt, mouth, .78, .98), .40)
    elif zone in HARD_ZONES:
        if zone == 'bone':
            cavity = ramp(nt, c.ao, .89, .36)
            broad = ramp(nt, c.noise(8.0, 3, .52, w=3.7), .34, .71)
            tone = math_(nt, 'ADD', math_(nt, 'MULTIPLY', broad, .52), cavity, clamp=True)
            col = mixc(nt, mixc(nt, (.107, .055, .029), (.026, .012, .006), tone), mulc(nt, col, .32), .32)
        dry = math_(nt, 'ADD', .68, math_(nt, 'MULTIPLY', mottle, .16))
        rough = _satin_roughness(nt, dry, ramp(nt, c.ao, .74, .34), .32)
    else:
        dry = math_(nt, 'ADD', .61, math_(nt, 'MULTIPLY', mottle, .15))
        rough = _satin_roughness(nt, dry, ramp(nt, c.ao, .72, .33), .28)
    return col, height, rough, metal


def _satin_scutes(c, zone, layers):
    """Every Chorus hull (issue 3018 run 3, issue 3451 fleet rollout).

    One cohesive wet satin chitin palette across carapace, horn, organs, collars,
    cavities and trailing membrane veils. Installed B21_11 and B22_11 stay pinned
    to _satin_scutes_locked.
    """
    if _ship_stem() in LOCKED_SHIP_STEMS:
        return _satin_scutes_locked(c, zone, layers)
    nt = c.nt
    col, height, rough, metal = layers[:4]
    mottle = ramp(nt, c.noise(13, 3, .58, w=3.7), .33, .69)
    cavity = ramp(nt, c.ao, .86, .34)
    if zone == 'pit':
        # Issue 3451: deep warm-umber folded organic throat, never a pitch-black 0,0,0 void
        # and matte enough that gland bores never flare white.
        folds = ramp(nt, c.noise(48, 3, .60, stretch=(.4, 1.2, 1.2), w=2.7), .32, .68)
        fine = ramp(nt, c.noise(140, 2, .55, stretch=(.5, 1.1, 1.1), w=1.3), .35, .65)
        dark = math_(nt, 'MAXIMUM', math_(nt, 'MULTIPLY', cavity, .72), math_(nt, 'MULTIPLY', folds, .62))
        col = mixc(nt, (.048, .024, .013), (.020, .009, .005), dark)
        col = mixc(nt, col, (.015, .007, .004), math_(nt, 'MULTIPLY', fine, .28))
        height = math_(nt, 'ADD', math_(nt, 'MULTIPLY', folds, -.24), math_(nt, 'MULTIPLY', fine, -.10))
        rough = math_(nt, 'ADD', .84, math_(nt, 'MULTIPLY', folds, .10), clamp=True)
        return col, height, rough, 0.0
    if zone == 'membrane':
        # Issue 3451: baked dark warm translucent umber membrane with fibrous normal relief and
        # uniformly matte roughness (never lowered by c.ao) so curved undersides cannot flare white.
        vein = ramp(nt, c.noise(90, 3, .52, stretch=(.14, 1., 1.), w=4.1), .36, .66)
        fine = ramp(nt, c.noise(210, 2, .55, stretch=(.4, 1., 1.), w=1.7), .35, .65)
        col = mixc(nt, (.044, .021, .010), (.060, .031, .015), mottle)
        dark = math_(nt, 'MAXIMUM', math_(nt, 'MULTIPLY', vein, .60), math_(nt, 'MULTIPLY', cavity, .42))
        col = mixc(nt, col, (.018, .008, .004), dark)
        height = math_(nt, 'ADD', math_(nt, 'MULTIPLY', vein, -.18), math_(nt, 'MULTIPLY', fine, -.08))
        rough = math_(nt, 'ADD', .91, math_(nt, 'MULTIPLY', mottle, .04))
        rough = math_(nt, 'ADD', rough, math_(nt, 'MULTIPLY', vein, .03), clamp=True)
        return col, height, rough, 0.0
    if zone == 'amber':
        # Issue 3484 (R259): spore-craft gill valleys only (no other Chorus ship uses amber).
        # Muted matte translucent amber fluid seen through thin closed skin, cohesive with
        # the dark umber satin palette, zero emission and no AO-driven wetness.
        grain = ramp(nt, c.noise(95, 2, .52, stretch=(.35, 1., 1.), w=3.1), .36, .66)
        sub = ramp(nt, c.noise(28, 3, .55, w=4.7), .34, .68)
        shade = math_(nt, 'MAXIMUM', math_(nt, 'MULTIPLY', cavity, .55), math_(nt, 'MULTIPLY', grain, .45))
        col = mixc(nt, (.122, .062, .015), (.046, .020, .006), shade)
        col = mixc(nt, col, (.142, .076, .020), math_(nt, 'MULTIPLY', sub, .28))
        height = math_(nt, 'MULTIPLY', grain, -.08)
        rough = math_(nt, 'ADD', .76, math_(nt, 'MULTIPLY', mottle, .08))
        rough = math_(nt, 'ADD', rough, math_(nt, 'MULTIPLY', grain, .06), clamp=True)
        return col, height, rough, 0.0
    if zone == 'carapace':
        recess = node(nt, 'ShaderNodeAttribute', attribute_name='scute_damp').outputs['Fac']
        wet = ramp(nt, recess, .46, .88)
        # Less extreme longitudinal stretch than .07/.15 so chitin reads as silky ridged armour,
        # not splintered tree bark or fuzzy felt across broad backs.
        grain = ramp(nt, c.noise(60, 3, .45, stretch=(.28, 1., 1.)), .38, .66)
        flecks = ramp(nt, c.noise(165, 2, .53, stretch=(.72, 1., 1.), w=5.1), .42, .63)
        fibres = ramp(nt, c.noise(135, 2, .5, stretch=(.18, 1., 1.), w=2.3), .45, .60)
        fibres = _satin_roughness(nt, fibres, _end_facing(c), _radial_fibres(c))
        ridges, pores = _keratin_and_pores(c)
        crest = node(nt, 'ShaderNodeAttribute', attribute_name='scute_ridge').outputs['Fac']
        col = mixc(nt, (.078, .041, .022), (.102, .057, .030), mottle)
        col = mixc(nt, col, (.036, .018, .009), math_(nt, 'MULTIPLY', grain, .78))
        col = mixc(nt, col, (.034, .016, .008), math_(nt, 'MULTIPLY', fibres, .68))
        col = mixc(nt, col, (.126, .073, .037), math_(nt, 'MULTIPLY', flecks, .46))
        col = mixc(nt, col, (.112, .064, .033), math_(nt, 'MULTIPLY', ramp(nt, crest, .55, .95), .26))
        col = mixc(nt, col, (.036, .017, .009), math_(nt, 'MULTIPLY', ridges, .34))
        col = mixc(nt, col, (.030, .014, .007), math_(nt, 'MULTIPLY', pores, .62))
        col = mixc(nt, col, (.022, .010, .005), math_(nt, 'MULTIPLY', wet, .58))
        crown = node(nt, 'ShaderNodeAttribute', attribute_name='scute_sac_skin').outputs['Fac']
        tint = node(nt, 'ShaderNodeMixRGB', blend_type='MULTIPLY')
        nt.links.new(crown, tint.inputs[0])
        nt.links.new(col, tint.inputs[1])
        tint.inputs[2].default_value = (.76, .72, .70, 1.)
        mouth = node(nt, 'ShaderNodeAttribute', attribute_name='scute_sac_mouth').outputs['Fac']
        inner = ramp(nt, mouth, .16, .90)
        col = mixc(nt, tint.outputs[0], (.013, .005, .003), inner)
        height = math_(nt, 'MULTIPLY', grain, -.16)
        height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', fibres, -.14))
        height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', ridges, KERATIN['lift'] * 1.15))
        height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', pores, PORE['depth'] * 1.1))
        # Match locked B21_11 satin roughness: dry base 0.66, wet scute troughs 0.36, no AO-driven wet.
        dry = math_(nt, 'ADD', .66, math_(nt, 'MULTIPLY', mottle, .12))
        dry = math_(nt, 'ADD', dry, math_(nt, 'MULTIPLY', crest, .06))
        dry = math_(nt, 'ADD', dry, math_(nt, 'MULTIPLY', fibres, .16), clamp=True)
        rough = _satin_roughness(nt, dry, ramp(nt, recess, .52, .92), .36)
        rough = _satin_roughness(nt, rough, ramp(nt, mouth, .78, .98), .40)
    elif zone in HARD_ZONES:
        # Both bone and chitin stay dark worn umber horn (Ryan Dec 3: no white bone, no ivory barb tips).
        broad = ramp(nt, c.noise(8.0, 3, .52, w=3.7), .34, .71)
        grain = ramp(nt, c.noise(75, 3, .48, stretch=(.22, 1., 1.), w=1.9), .38, .66)
        tone = math_(nt, 'ADD', math_(nt, 'MULTIPLY', broad, .46), cavity, clamp=True)
        if zone in ('bone', 'chitin'):
            col = mixc(nt, (.095, .050, .026), (.024, .011, .005), tone)
            col = mixc(nt, col, (.042, .020, .010), math_(nt, 'MULTIPLY', grain, .38))
        else:
            col = mixc(nt, (.088, .048, .025), (.028, .014, .007), tone)
        dry = math_(nt, 'ADD', .68, math_(nt, 'MULTIPLY', mottle, .16))
        rough = _satin_roughness(nt, dry, ramp(nt, c.ao, .74, .34), .32)
    else:
        # Bring flesh, flesh2, hide, tissue, vein, pore and maw into the warm satin chitin palette.
        hi_col, lo_col, dry_base, wet_rough = SATIN_ORGAN_ZONES.get(
            zone, ((.074, .039, .020), (.024, .011, .006), .61, .34))
        grain = ramp(nt, c.noise(65, 3, .48, stretch=(.30, 1., 1.), w=2.9), .38, .66)
        flecks = ramp(nt, c.noise(160, 2, .52, w=5.1), .40, .64)
        shade = math_(nt, 'MAXIMUM', math_(nt, 'MULTIPLY', cavity, .88), math_(nt, 'MULTIPLY', grain, .64))
        col = mixc(nt, hi_col, lo_col, shade)
        col = mixc(nt, col, mixc(nt, hi_col, (.112, .062, .032), .34), math_(nt, 'MULTIPLY', mottle, .36))
        col = mixc(nt, col, lo_col, math_(nt, 'MULTIPLY', flecks, .42))
        dry = math_(nt, 'ADD', dry_base, math_(nt, 'MULTIPLY', mottle, .14))
        dry = math_(nt, 'ADD', dry, math_(nt, 'MULTIPLY', grain, .06), clamp=True)
        rough = _satin_roughness(nt, dry, ramp(nt, c.ao, .72, .33), wet_rough)
    return col, height, rough, metal


def _variant_layers(c, zone, variant, base_layers):
    if variant == 'C1+A3b':
        return _satin_scutes(c, zone, base_layers)
    nt = c.nt
    col, height, rough, metal = base_layers[:4]
    hard = zone in HARD_ZONES
    cavity = ramp(nt, c.ao, .89, .36)
    folds = ramp(nt, c.noise(36, 3, .62, stretch=(.33, 1.4, 1.4), w=.19), .53, .72)
    broad = ramp(nt, c.noise(8.0, 3, .52, w=3.7), .34, .71)
    if hard:
        crown, root = SHELL_VARIANTS[variant]
        if zone == 'bone':
            crown, root = (.107, .055, .029), (.026, .012, .006)
        if zone == 'carapace':
            progress = node(nt, 'ShaderNodeAttribute', attribute_name='scute_progress').outputs['Fac']
            contact = ramp(nt, progress, .54, .07)
            cavity = math_(nt, 'MAXIMUM', cavity, math_(nt, 'MULTIPLY', contact, .80))
        tone = math_(nt, 'ADD', math_(nt, 'MULTIPLY', broad, .52), cavity, clamp=True)
        # Reuse the old shell's keratin normal; remove its light bone and glossy clear-plastic colour.
        col = mixc(nt, mixc(nt, crown, root, tone), mulc(nt, col, .32), .32)
    if variant == 'C1':
        groove = math_(nt, 'MAXIMUM', cavity, math_(nt, 'MULTIPLY', folds, .45))
        rough = math_(nt, 'ADD', .39, math_(nt, 'MULTIPLY', broad, .17)) if hard else .37
        col, rough = _wet(nt, col, (.017, .008, .005), rough, groove, target_rough=.11)
    elif variant == 'C2':
        # Large, broken patches on both the plates and the hide. Only deep fold intersections shine.
        patches = ramp(nt, c.noise(15, 3, .61, stretch=(.60, 1.2, 1.5), w=1.8), .37, .67)
        mottled = mixc(nt, (.054, .030, .017), (.132, .083, .047), patches)
        col = mixc(nt, col, mottled, .52 if hard else .72)
        height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', patches, .16))
        # Wider dry range: the r1 bake read as flat clay (roughness spread 0.068 under the 0.08 floor).
        dry = math_(nt, 'ADD', .58, math_(nt, 'MULTIPLY', patches, .36))
        fold_depth = math_(nt, 'MULTIPLY', folds, cavity)
        col, rough = _wet(nt, col, (.027, .013, .008), dry, fold_depth, target_rough=.22)
    elif variant == 'C3':
        if hard:
            rough = math_(nt, 'ADD', .46, math_(nt, 'MULTIPLY', broad, .23))
        elif zone in ('flesh', 'flesh2', 'hide', 'tissue', 'vein', 'carapace_joint'):
            vessel = _ridge(c, 14.0, 3, (.58, 1.0, 1.1), 2.8, .83, .97)
            vessel = math_(nt, 'MULTIPLY', vessel, broad)
            tissue = mixc(nt, (.145, .024, .016), (.035, .005, .004), cavity)
            col = mixc(nt, tissue, (.205, .036, .020), .85 if zone == 'vein' else vessel)
            height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', vessel, .25))
            rough = math_(nt, 'SUBTRACT', .32, math_(nt, 'MULTIPLY', cavity, .18))
    elif variant == 'C4' and hard:
        crust = ramp(nt, c.noise(24, 4, .65, w=1.9), .58, .75)
        pits = ramp(nt, _voronoi(c, 105.0), .20, .045)
        scar = _ridge(c, 17.0, 3, (.27, 1.3, 1.2), 8.1, .89, .98)
        scar = math_(nt, 'MULTIPLY', scar, ramp(nt, c.noise(9, 2, .5, w=4.2), .49, .72))
        col = mixc(nt, col, (.17, .086, .044), math_(nt, 'MULTIPLY', crust, .64))
        col = mixc(nt, col, (.021, .009, .006), math_(nt, 'MULTIPLY', pits, .76))
        col = mixc(nt, col, (.115, .039, .025), scar)
        height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', crust, .35))
        height = math_(nt, 'SUBTRACT', height, math_(nt, 'MULTIPLY', pits, .43))
        height = math_(nt, 'ADD', height, math_(nt, 'MULTIPLY', scar, .26))
        rough = math_(nt, 'ADD', rough, math_(nt, 'MULTIPLY', crust, .24), clamp=True)
    elif variant == 'C5':
        pore = ramp(nt, _voronoi(c, 61.0), .135, .047)
        recess = math_(nt, 'MULTIPLY', pore, ramp(nt, cavity, .52, .89))
        if zone not in ('bone', 'chitin', 'maw', 'pit'):
            height = math_(nt, 'SUBTRACT', height, math_(nt, 'MULTIPLY', recess, .26))
            amber = mixc(nt, (.085, .024, .005), (.048, .013, .066), broad)
            return col, height, rough, metal, mulc(nt, amber, recess)
    # The original diffuse pore/vein glow does not carry into these looks.
    return col, height, rough, metal


def _locked_surface_layers(c, zone, _tiles):
    layers = _base_layers(c, zone)
    variant = _look_variant()
    if not variant:
        return layers
    if variant == 'C1+A3b':
        return _satin_scutes_locked(c, zone, layers)
    return _variant_layers(c, zone, variant, layers)


def surface_layers(c, zone, _tiles):
    layers = _base_layers(c, zone)
    variant = _look_variant()
    return _variant_layers(c, zone, variant, layers) if variant else layers


def trim_sheet():
    return {}


def decal_atlas():
    return np.zeros((2, 2, 4), dtype=np.float32)


def write_textures(folder, rows, decals):
    return []


def _glow_material_from(glow_table, zone, hull=False):
    colour, power = glow_table[zone]
    if _look_variant():
        if zone in ('bile', 'bilewet', 'veilroot'):
            colour, power = (.37, .17, .040), min(power, .63)
        elif zone in ('maw_amber', 'maw_amber_wet'):
            colour, power = (.49, .21, .05), min(power, .72)
    material = bpy.data.materials.new(f'chorus_light_{zone}')
    material.use_nodes = True
    bsdf = material.node_tree.nodes.get('Principled BSDF')
    bsdf.inputs['Base Color'].default_value = (*[v * .14 for v in colour], 1)
    bsdf.inputs['Roughness'].default_value = .25
    if LOOK == 'grown' and zone == 'membrane':
        # Kept for locked B21_11/B22_11 only; other Chorus hulls bake membrane into the parts atlas.
        bsdf.inputs['Base Color'].default_value = (.040, .029, .017, 1)
        bsdf.inputs['Roughness'].default_value = .6
    bsdf.inputs['Emission Color'].default_value = (*colour, 1)
    bsdf.inputs['Emission Strength'].default_value = power
    material['ps_glow'] = 1
    material['rim_soft'] = 1
    material['authored_look'] = 1
    if hull:
        material['hull_surface'] = 1
    return material


def glow_material(zone, hull=False):
    return _glow_material_from(GLOW, zone, hull=hull)


def _locked_glow_material(zone, hull=False):
    return _glow_material_from(LOCKED_GLOW, zone, hull=hull)


def for_ship(code):
    """Pin approved, installed B21_11 and B22_11 to their accepted stack so they never drift."""
    if code not in LOCKED_GAME_CODES:
        return None
    from types import SimpleNamespace
    return SimpleNamespace(**{
        **globals(),
        'ZONES': LOCKED_ZONES,
        'GLOW': LOCKED_GLOW,
        'GLOW_HULL': LOCKED_GLOW_HULL,
        'surface_layers': _locked_surface_layers,
        'glow_material': _locked_glow_material,
    })


# Interior Kit V2 (issue 1743, R416 Layer 3) under R420 (Ryan, Nov 22; contrib/opus/plans/global_cohesion_standard.md 3):
# the tissue is deep wet dark crimson-umber (bruised mahogany), wet and never metal, never magenta, never neon lime; the bone
# hoops and struts (bonefr) are dry weathered muted ochre-ivory bone with no glow, kept apart from the flesh trim; light only as
# a few dim olive-amber pores deep in the glands and vats. The kit's organ colours (vat lime 2.0, gland yellow-green, brood
# yellow) are role tags only. Ryan's tissue wording here (Nov 22) replaces factions.md's "never red flesh" for the insides only;
# the hull keeps its olive-brown hide. The values match the 1741 breach interior (faction_looks.json wound).
INSIDE_TRIM_OF = dict(organ='flesh', gland='gland', bone='bone')     # the trim set per role; colours, lights in faction_looks.json
# the Chorus zone roles (no metal rooms) live in interior_trim.FACTION_ZONES['chorus']
_FLESH = dict(style='flesh', seed=1747, cells=170, vein_w=7.0, warp=0.05, relief=5.0, rough=(0.24, 0.46), flesh_tone=(1.0, 0.92, 0.88),
              vein_tone=(0.55, 0.3, 0.26))
INSIDE_TRIMS = dict(flesh=_FLESH,
                    gland=dict(_FLESH, seed=1749, glow=None),      # glow from faction_looks.json on first use
                    bone=dict(style='bone', seed=1750, rough=(0.6, 0.72), relief=4.0, bone_tone=(1.0, 0.94, 0.8)))


def inside_material(zone, trim=False):
    """trim: the insides carry the Interior Kit V2 UVs, so the zone takes its role's colour and trim from INSIDE_ROLES (R420; the
    kit's zone colour and light are never read)"""
    if trim:
        import os, sys
        sh_ = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'shared')
        if sh_ not in sys.path: sys.path.insert(0, sh_)
        import interior_trim
        if INSIDE_TRIMS['gland']['glow'] is None:
            g = interior_trim.faction_interior('chorus')['glow']
            INSIDE_TRIMS['gland']['glow'] = dict(rgb=tuple(g['rgb']), share=g['share'], strength=g['strength'], where='pores')
        m = interior_trim.role_material(f'chorus_inside_{zone}', 'chorus', zone, interior_trim.roles_for('chorus', INSIDE_TRIM_OF), INSIDE_TRIMS)
        m['authored_look'] = 1
        return m
    material = bpy.data.materials[zone].copy()
    material.name = f'chorus_inside_{zone}'
    bsdf = material.node_tree.nodes.get('Principled BSDF')
    colour = bsdf.inputs['Base Color'].default_value
    bsdf.inputs['Base Color'].default_value = tuple(v * .54 for v in colour[:3]) + (1,)
    bsdf.inputs['Roughness'].default_value = .34
    material['ps_inside'] = 1
    material['authored_look'] = 1
    return material
