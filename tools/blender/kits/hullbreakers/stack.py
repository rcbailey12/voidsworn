# The Ashfall Hullbreakers paint stack for ships built from a build sheet (issue 601). Written once for the faction's kit and
# used by every Hullbreaker sheet ship (R218; RULEBOOK 0.9, R225: one home per fact). The machinery is shared and has no look
# (tools/blender/kits/shared/paint_stack.py); everything that looks like the Hullbreakers is here.
#
# The method (ships.md section 0 item 2, R96 Q1, binding): procedural layers driven by masks baked from the ship's own geometry
# (ambient occlusion, edges), a trim sheet and decals. Colours are SAMPLED from the accepted concept; the concept picture is never
# projected onto the ship. No downloaded asset: the trim sheet and the decal atlas are drawn by this file (own work dedicated CC0,
# written into the job's textures folder with their licence lines, RULEBOOK 5.13).
#
# The faction (docs/playbooks/factions.md): soot black, rust, dried-blood red, patches of trophy colour (dark grey salvaged metal,
# R274; violet Eclipse plate), dim red running lights. Never clean symmetry, bright light or fresh paint. Lore round 8: the
# Hullbreakers run dark. The game lifts this faction's albedo by 1.25 at the battle camera (R227, godot/render/look.gd): the
# lift lives in the game, not here, so these colours are the concept's own read under the game's light without it.
#
# Where each colour zone sits on a ship is the build sheet's decision (its materials soot, rust, iron, blood, pale, violet, ...);
# this file says what each zone is made of.
import os, sys, json, math
from copy import deepcopy
import numpy as np
import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, '..', '..', '..', '..'))
SHARED = os.path.normpath(os.path.join(HERE, '..', 'shared'))
if SHARED not in sys.path: sys.path.insert(0, SHARED)
from paint_colors import LIGHT_GAIN, battle_lift, lin as _lin

# Ship exteriors Wave 1 step 3 (issue 2409, plan contrib/opus/plans/ship_exteriors_plan.md): the Hullbreaker bake is an authored
# look. godot/render/look.gd keeps an authored material's own albedo, so the faction's READ battle lift (1.25, its one home there)
# no longer reaches a rebaked hull; the paint carries it instead (LIFT below), so a rebaked hull keeps today's approved brightness
# (R426, the darker Hullbreaker red) while every installed hull not yet rebaked keeps its READ row. Lights and glows are colours of
# light, not paint, and keep the plain conversion (_lin). Insides are not authored (they keep the game's lift and R420 roles).
AUTHORED_LOOK = True
BEVEL_NORMAL = False
CONTRAST_PILOT = dict(
    # Keep salvaged grey (pale) and violet Eclipse trophy plates out of the value flow.
    armour=('soot', 'iron', 'rust', 'blood', 'brass_strap', 'iron_weld'),
    part_armour=('soot', 'iron', 'rust', 'blood', 'slit_frame', 'brass_strap', 'iron_weld'),
    recess=('soot2', 'dark', 'bell'),
    shadow=.46,
    warp=.045,
    # Gentle neutral prow-to-stern value support preserving brick red, dried blood, soot, and trophy colours.
    steps=((-.22, -.10), (.12, .26)),
    gains=(.82, 1.00, 1.22),
    # Salvaged quilt finish: per-plate value & matte-vs-oily roughness contrast, heavy seams, chipped metal edges.
    plate_val=.42,
    module_val=.18,
    plate_rough=.20,
    plate_metal=.08,
    metal_bounds={
        'soot': (.02, .10), 'rust': (.02, .10), 'blood': (.02, .10),
        'iron': (.80, .95), 'slit_frame': (.80, .95),
        'brass_strap': (.82, .94), 'iron_weld': (.84, .95),
    },
    seam_relief_boost=1.20,
    seam_dark_boost=1.06,
    seam_rough_add=.20,
    wear_boost=1.68,
    edge_glint=.68,
    macro_edge_radius=.0050,
    macro_edge_gain=22.0,
    grime_boost=1.34,
    ao_boost=1.09,
    recess_rough_add=.16,
)
LIFT = battle_lift('corsair')


def lin(srgb, **k):
    """paint albedo: the sRGB show-tone with the battle lift baked in (authored look, above)"""
    return tuple(min(1.0, v * LIFT) for v in _lin(srgb, **k))

# ------------------------------------------------------------------------------------------------------------ concept colours
# Sampled from contrib/muse/design/concept_round8_2026_11/corsair_A16_beauty.jpg (the accepted A16 concept; corsair_A.jpg is
# the same palette): k-means of the hull pixels in the box x 90 to 1650, y 60 to 1000 (the escort excluded), separately for all
# mid-tone pixels, the reddish pixels (r over g above 1.35), the violet pixels and the dark pixels (luminance 8 to 35). sRGB, as
# lit in the picture: (shadow or low tone, lit tone). sample_concept() below repeats it.
CONCEPT = dict(
    soot=((18, 20, 23), (41, 39, 43)),          # the dark cool plate that is most of the hull (dark clusters 48 and 27 percent)
    soot2=((10, 12, 15), (29, 29, 32)),         # the darker soot plate
    iron=((24, 25, 29), (58, 55, 60)),          # iron plate and belts: dark gunmetal (the dark and low mid-tone clusters)
    rust=((44, 20, 16), (98, 44, 31)),          # the rust plate: dark brick red (the red clusters, blue held under green: never pink)
    blood=((58, 20, 18), (100, 28, 24)),        # dried-blood red plate and bands
    pale=((52, 51, 52), (88, 85, 84)),          # Hegemony grey plate, weathered dark (pass 5); the trophy layer lays trophy_grey over most of it (R252, R274)
    violet=((57, 29, 53), (110, 78, 140)),      # violet Eclipse trophy plate (violet clusters)
    steel=((20, 21, 24), (52, 50, 56)),         # gun metal, machinery: dark, its bare edges carry the light
    rust_streak=((34, 15, 11), (84, 40, 26)),   # rust run-off and blooms: the deep red-brown dark cluster, brick, not pink
    bare=((120, 110, 111), (170, 157, 151)),    # worn bare metal on edges (the lit grey clusters)
    grime=((10, 9, 9), (20, 17, 16)),           # soot and grime
    red_plate=((54, 20, 15), (90, 34, 22)),     # the brick and blood red plates scattered among the dark ones (red clusters)
    gunmetal=((34, 35, 40), (72, 70, 76)),      # the grey gun-metal plates of the patchwork (mid-tone clusters 52, 52, 59 and 72, 67, 77)
    scrape=((112, 106, 102), (165, 156, 150)),  # bare steel scrape plates (the lit grey clusters)
    # issue 651: the weathered pale violet of an Eclipse trophy plate (the sheet zone lilac, first on A20's violet bell housing).
    # A16's beauty has too few such pixels, so it is sampled from the A20 beauty (class_family_corsair_2026_11/corsair_A20_beauty.jpg):
    # k-means (4) of the violet pixels (b over g above 1.4, r over g above 1.1, b over r above 0.9, luminance over 30) of the whole
    # picture, the two lighter clusters (the darker two, (35, 30, 49) and (47, 42, 68), are the violet zone's own shadow tones)
    lilac=((74, 65, 98), (105, 93, 135)),
    # issue 726 (R252, Ryan Nov 14 2026: the trophy patches read big and pale like the A20 concept): the big pale Hegemony grey
    # and violet Eclipse trophy plates of the A20 beauty. k-means (4) of the whole picture's pale pixels (saturation under 0.16,
    # brightest channel 95 to 235): (104, 102, 102) 37 percent, (132, 128, 127) 21, (165, 162, 158) 22, (189, 187, 183) 21; the
    # darkest is the plates' shadow side, so the pair is the second cluster and the mean of the two lightest. Violet the same
    # way (blue over green above 1.15, blue at least 0.95 of red, brightest channel over 55): (51, 50, 67) 23 percent, (74, 72, 94)
    # 20, (96, 91, 121) 32, (116, 110, 142) 25; the pair is a little under the third cluster and the fourth.
    # R274 (Ryan, Nov 15 2026 18:50 CST: "those should be a global rule for all of the bigger paler patches too. The white looks
    # unfinished"): the grey trophy plates are dark grey salvaged metal, not pale. Was trophy_pale ((132, 128, 127), (177, 174, 170)).
    # Sampled the same way from the two concepts Ryan pointed at, k-means (4) of their grey pixels (saturation under 0.16, brightest
    # channel 45 to 170): KB1C-C (squadron_concepts_2026_11/hullbreakers/round_3/KB1CC.jpg, the name label left out) (56, 51, 49) 31
    # percent, (78, 70, 68) 33, (110, 99, 96) 19, (150, 136, 132) 17; A20 (56, 56, 56) 20, (83, 82, 82) 35, (110, 108, 108) 28,
    # (151, 148, 145) 17. The darkest cluster is the plates' shadow and the lightest their worn edges and highlights; the pair is the
    # mean of the second clusters and the mean of the third: clearly lighter than the soot plate (41, 39, 43), never white or chalky.
    trophy_grey=((80, 76, 75), (110, 104, 102)),
    trophy_violet=((88, 84, 112), (116, 110, 142)),
)


# The shared lin() defaults keep the game's battle lift uncompensated for this palette.


def pair(k):
    lo, hi = CONCEPT[k]; return lin(lo), lin(hi)


# ------------------------------------------------------------------------------------------------------------ the layers
SCALE = 1.0          # every size below is in ship lengths (the recipe's frame: the ship is 1.0 long)
LAYERS = dict(
    ao_short=.004, ao_long=.025, edge_radius=.0022, edge_gain=22.0,      # the masks (issue 1684: wider edge_radius catches deeper 0.42 plate bevels)
    patch_scale=4.0, side_dark=.25, grain_scale=260.0, mottle_scale=40.0, grain=.14,
    rough=.78, metal=.05, wear=1.25, grime=.90, ao_dark=.88,
    rough_floor=.32, mottle_range=.10, rough_grain=.10, coat_roughness=.16,
    # the plate patchwork (issue 601 Board review: the concept's hull is a quilt of small plates, each its own tone): a grid of
    # panels at the concept's plate size, staggered, each panel and each modelled plate picks a family; black seams between them
    patch_big=(.052, .034, .028), patch_small=(.021, .015, .012), patch_over=(.044, .030, .024), patch_over_share=.10,
    patch_region=7.0, patch_seam=.0015, seam_dark=.90,
    # Issue 1684 run 2: lift panel seam relief and normal depth cleanly above the detail floor (was .80 / .0008 / .55)
    # while keeping R228/KF1's rust-weld scavenger look and real geometry bevels (R558)
    panel_relief=1.35,
    bare_roughness=.24, cavity_roughness=.14, scuff_roughness=.22, recess_streaks=1.2,
    # R240 (Ryan, Nov 13 2026): the patchwork is never even or ordered. Cell sizes wander along every axis, roughly two thirds to
    # twice the mean (patch_warp), rows come in bands of about 2.3 whose edges step every few columns (patch_band), and 55 percent of the plates
    # are split once more at a random place (patch_split); shared/paint_stack._grid
    patch_warp=.55, patch_band=2.3, patch_split=.55,
    cavity_pow=2.0, wear_lo=.30, wear_hi=.52,
    scuff=.45, scuff_size=.045,                                           # the trim sheet's scuff tile, 1.2 m across on the barge
    rivets=1, rivet_pitch=.011, rivet_band=(.0012, .0045),               # a rivet every 29 cm, in a band 3 to 12 cm in from each edge
    trim_size=dict(stripes=.03, tread=.02, weld=.03), trim_aspect=dict(stripes=1.0, tread=1.0, weld=4.0),
    streak_scale=4.0, streak_stretch=60.0, rust_blot=26.0,                # rust: long vertical streaks, blotches about 4 percent across
    grime_z=(-.12, -.04), soot_x=(-.50, -.25), soot_aft=.35,              # grime gathers low and soot toward the engines
    wear_scale=70.0, wear_patch=5.0, bump_distance=.0014, bump_strength=.72,
)


def hull_bump_distance(length_world):
    """Keep seam relief legible on 26-unit battle-barges without changing craft or escort bump scale (issue 1684)."""
    if 0 < length_world <= CRAFT_SIZE['max_length'] + 1e-6:
        return LAYERS['bump_distance']
    return LAYERS['bump_distance'] * (1.20 if length_world >= 21.0 else 1.0)
# zone: base pair, then what the layers do to it. rust 0 keeps a trophy plate's own paint clean of new rust (it came off a
# ship that kept it painted); scuff and wear still mark it.
# Wave 1 step 1 (issue 2409): the two-sided PBR split. Every zone is either oily bare salvage iron (metal .80 to .95, rough .30 to
# .45: iron and steel plates, welds, rivets, edging, dishes, brass, the grey trophy metal) or a matte coat or crust (metal .02 to
# .10, rough .74 to .92: the red and blood paint, soot, violet trophy paint, the dark recesses, the sooted engine bells); before,
# everything sat near .15 to .55 with the default at .40. The rust layer (shared stack, step 3) still takes the metal out where
# rust gathers, so an iron plate is oily metal with matte rust crusts in its cavities and runs; edge wear and scrapes expose
# bare metal (metal up to 1, bare_roughness .24) on every zone. Starting values; the pilot picture decides.
ZONES = dict(
    soot=dict(rust=.45, grime=.75, patchwork=1.0, metal=.06, rough=.78),
    soot2=dict(rust=.40, grime=.85, patchwork=1.0, metal=.05, rough=.82),
    iron=dict(rust=.55, metal=.86, rough=.40, wear=1.25, patchwork=1.0),
    rust=dict(rust=.90, rough=.90, metal=.02, patchwork=.6),
    blood=dict(rust=.40, rough=.80, metal=.04, patchwork=.4),
    # R252 (issue 726): the sheet's pale zone (A20's big modelled trophy patches TP1, TP3, TP5 and a share of its plate courses)
    # takes no dark plate families; the trophy layer alone covers most of it (trophy_share) in the big pale and violet trophy
    # plates, so a pale course plate reads pale with its neighbours in a big patch and never as a lone small chalky plate
    # R274: the trophy plates are salvaged metal (dark grey salvaged metal plates), so the pale zone is bare metal (issue 2409:
    # metal .80, was .45 rough .44)
    pale=dict(rust=.20, rough=.42, metal=.80, grime=.70, patchwork=1.0, trophy_share=.65),
    violet=dict(rust=.10, rough=.74, metal=.05),
    lilac=dict(rust=.10, rough=.76, metal=.05),     # issue 651: kept clean of new rust, as violet
    steel=dict(rust=.25, metal=.92, rough=.32, wear=1.30, handling_wear=.45),
    dark=dict(rust=0, grime=.2, wear=.15, scuff=.1, rivets=0, metal=.02, rough=.92),
    dish=dict(rust=.30, metal=.85, rough=.40, scuff=1.0),
    # Wave 1 (issue 2409, Neon audit council Nov 18 rank 8: smoky engines): the bells are crusted with soot, a matte crust over
    # the iron (metal .10, was .35 rough .57), and less edge wear, so their lips stay sooted and dark
    bell=dict(base='steel', rust=.30, metal=.10, rough=.84, wear=.55, grime=1.0),
    warhead=dict(rust=.35, metal=.06, rough=.74, rivets=0),
    brass=dict(rust=.20, metal=.94, rough=.30, rivets=0, handling_wear=.40),
    iron_bay=dict(base='iron', rust=.4, metal=.82, rough=.45, trim=('stripes',), trim_amount=.75),
    # R240: a hangar mouth's rim and torn teeth: worn iron edging, scuffed bright on the edges, no stripes and no plate patchwork
    iron_edge=dict(base='iron', rust=.45, metal=.90, rough=.34, wear=1.3, scuff=1.0, handling_wear=.35),
    # the salvaged slits' framed housings (plating.py, issue 2409): oily iron like the plates under them
    slit_frame=dict(base='iron', rust=.35, metal=.86, rough=.38, wear=1.0, rivets=0),
    # Issue 2916 R2 (Ashfall 3D trim pilot): scorched oxidized salvage brass straps and heavy hammered iron weld/bolt hardware.
    # Strictly oil-darkened industrial bronze/brass (never clean ceremonial gold) and bare-crested weld iron.
    brass_strap=dict(rust=.28, grime=.70, metal=.90, rough=.36, wear=1.15, scuff=.75, rivets=0, handling_wear=.45),
    iron_weld=dict(rust=.32, grime=.58, metal=.92, rough=.30, wear=1.35, scuff=.90, rivets=0, handling_wear=.50),
)
_BASE = dict(soot='soot', soot2='soot2', iron='iron', rust='rust', blood='blood', pale='pale', violet='violet', lilac='lilac', steel='steel',
             dark='grime', dish='bare', warhead='rust', brass='bare', iron_bay='iron', iron_edge='iron', bell='steel', slit_frame='iron',
             brass_strap='bare', iron_weld='bare')
for _k, _z in ZONES.items():
    _lo, _hi = pair(_BASE[_k])
    if _k == 'dish': _lo, _hi = lin((70, 66, 64)), lin((120, 112, 108))
    if _k == 'brass': _lo, _hi = lin((70, 52, 26)), lin((120, 92, 46))
    if _k == 'brass_strap': _lo, _hi = lin((68, 46, 20)), lin((138, 94, 42))
    if _k == 'iron_weld': _lo, _hi = lin((82, 79, 76)), lin((148, 142, 136))
    if _k == 'warhead': _lo, _hi = lin((60, 22, 16)), lin((104, 40, 26))
    _z['lo'], _z['hi'] = _lo, _hi
FALLBACK = 'soot'
MODULE_TONES = dict(body=1.0, repair=.92, machinery=.91)
HULL_FAMILIES = ('body', 'repair')
PART_FAMILIES = dict(engine='machinery', thruster='machinery', gun='machinery', bay='machinery', hangar='machinery')
SURFACE_DUTIES = dict(soot='panel', soot2='recess', iron='panel', rust='panel', blood='band',
                      pale='panel', violet='panel', lilac='panel', steel='machinery', dark='recess',
                      dish='machinery', bell='machinery', warhead='machinery', brass='edge',
                      iron_bay='band', iron_edge='edge', slit_frame='edge',
                      brass_strap='edge', iron_weld='edge')
ZONE_BY_KIND = {('bay', 'iron'): 'iron_bay', ('engine', 'steel'): 'bell', ('engine', 'iron'): 'bell', ('engine', 'soot'): 'bell',
                ('hangar', 'iron'): 'iron_edge'}     # (part kind, sheet zone): a launch bay carries the warning stripes
# R240 (Ryan, Nov 13 2026: "some sort of weird paint pattern in the opening of the carrier"; replaces issue 651's striped hangar
# mouth): a hangar mouth (kind hangar, A20) reads as a dark, deep bay. Its iron rim and torn teeth are worn iron edging (iron_edge:
# no stripes, no patchwork); its fit-out inside is the dark zone like its liner; its few deck lights are the warm lamp glow.
# A parked craft (kind craft) is painted by its sheet zones like any part, and its nozzle glow (ember) joins the engine glow
# surface. A spare engine bell (kind engine
# with no glow or ember of its own: a cold spare, A20) keeps its dark throat dark: the plug cone glows only in a lit engine
# (shared/paint_stack.run).
BARE = lin(CONCEPT['bare'][1])
RUST = lin(CONCEPT['rust_streak'][1]); RUST_DARK = lin(CONCEPT['rust_streak'][0])
GRIME = lin(CONCEPT['grime'][0])
# the patchwork families (a hull zone with patchwork > 0): (share of panels, colour pair). The rest keep the zone's own tones.
# R306: rust and dried blood carry 85 percent of the armour family weight;
# gunmetal and scrapes stay a minority. configure_register supplies the ship's tones.
# a family marked 'small' only takes small plates (pass 5: light grey scrapes are small; the big pale plates are the trophy layer below, R252)
def armour_families(rust, blood, scrape):
    """The R306 balance has one home, shared by hull and part armour."""
    return [(.48, rust), (.37, blood), (.06, pair('gunmetal')), (.015, scrape, 'small')]


PATCH_FAMILIES = armour_families(pair('rust'), pair('blood'), pair('scrape'))

# The trophy patches (issue 726; R252, Ryan Nov 14 2026: "agree" that the patch plates read bigger like the A20 concept, not small
# dark plates; R274, Nov 15: dark grey salvaged metal, not pale, "The white looks unfinished"; R240: still uneven, no repeated
# tiles or aligned rows). Over the
# hull's patchwork (hull atlas only) lies one more uneven grid at the concept's trophy plate size (cell in ship lengths, about
# 2.1 by 1.4 units on the 16.5 unit A20, each cell two thirds to twice that by the shared warp, a share split once more); a
# share of its cells, more in some broad regions than others (cluster), takes a trophy colour: dark grey salvaged metal or violet
# Eclipse plate (families, as PATCH_FAMILIES). Seamed trophy cells in the same shell cluster share a family and tone, so the
# patch reads across the sheet's small modelled plates. Each plate picks up a little dirt (the rust, grime, scuffs and
# edge wear of the later layers still mark it), and its own dark seam. share scales with the zone's patchwork amount, so the
# rust and blood zones carry fewer trophy plates and none goes half transparent. A zone with its own trophy_share (the sheet's
# pale zone) takes only the trophy layer, at that share, over its own tones.
TROPHY = dict(cell=(.130, .085, .060), share=.32, cluster=(.45, 1.55), warp=.55, band=2.0, split=.22, seam=.0016,
              dirt=.15, dirt_scale=34.0, gain=1.5,
              families=[(.65, pair('trophy_grey')), (.35, pair('trophy_violet'))])
# gain: the later layers (grime, rust, ambient occlusion, side darkening) take a plate's value down after the patchwork; at gain 1
# the sandbox render of A20 showed the then pale patches at a median value of 141 against the concept's 172 (contrib/opus/tools/
# issue726/measure.py), so the trophy tones are painted lighter by this factor (linear albedo) to read as the concept's.

# Issue 853: the capital pattern made tiny tiles on KB1CC and its edge wear washed
# the grey trophy plates pale. The build contract supplies the sheet's LENGTH.
# Larger ships keep their pattern sizes; R306's colour register applies at every length.
# Issue 3825 (KB1CC detail fail, albedo 0.122 against the 0.160 floor): R299's all rust and dried-blood craft has almost no
# brightness change at plate scale (rust, blood and iron sit at nearly one luminance), so the craft paint reads as flat clay.
# colour_grain lays a hammered tone in the paint (the shared stack's issue 1413 layer, at 150 per length) and pits
# (scale, ramp low, ramp high, amount) sinks small soot-filled corrosion pits into it: dark, never pale specks (R274, R294).
CRAFT_SIZE = dict(max_length=1.6, patches=3.0, trophies=1.5, marks=2.0,
                  trophy_gain=1.0, wear=.18, grey_wear=.18, bump_distance=.004, bump_strength=.95,
                  colour_grain=.36, colour_grain_scale=150., pits=(70.0, .52, .66, .95))
_SHIP_LAYERS = deepcopy(LAYERS)
_SHIP_EDGES = {key: CONTRAST_PILOT[key] for key in ('wear_boost', 'edge_glint')}
_SHIP_TROPHY = deepcopy(TROPHY)
_SHIP_ZONES = deepcopy(ZONES)
_SHIP_BARE = BARE
_SHIP_ZONE_BY_KIND = deepcopy(ZONE_BY_KIND)

# R292, issue 875 run 2: the craft's separate bright-red palette also painted
# its soot skin red. It lost the dark iron and weathered value of the capitals.
# Read the faction palette here too; the sheet owns the mix of real plates.
# Keep real seams instead of subdividing the craft with the capital grid.
CRAFT_PLATES = {name: CONCEPT[name] for name in ('soot', 'soot2', 'rust', 'blood', 'violet')}
CRAFT_PLATES['pale'] = CONCEPT['trophy_grey']
CRAFT_ACTIVE = False

# R306/R307: concept register per ship, in the faction stack. These are sRGB
# targets sampled from each accepted beauty's red, violet and exposed pale
# metal pixels, graded for saturated rust under battle light. review.py records
# the sampling masks and source hashes beside these working colour targets.
# R274 grey trophy metal and R252 trophy cell sizes remain unchanged. Near-white
# belongs to exposed metal and scrapes; the large stolen grey patches stay grey.
CONCEPT_REGISTERS = {
    'A16': dict(rust=((92,17,9),(157,45,34)), blood=((72,15,11),(123,36,38)),
                violet=((64,45,101),(120,83,147)), bare=((165,155,148),(204,194,189))),
    'A17': dict(rust=((100,36,27),(174,69,56)), blood=((67,20,22),(124,43,40)),
                violet=((43,31,50),(62,49,72)), bare=((167,162,157),(204,201,196))),
    'A18': dict(rust=((88,20,11),(159,49,37)), blood=((72,16,12),(130,37,36)),
                violet=((69,47,103),(128,97,163)), bare=((162,154,150),(199,190,187))),
    'A19': dict(rust=((99,36,27),(165,72,61)), blood=((81,26,27),(136,63,64)),
                violet=((99,77,130),(134,109,166)), bare=((154,147,144),(188,182,178))),
    'A20': dict(rust=((84,33,25),(153,62,51)), blood=((69,28,24),(137,62,58)),
                violet=((54,47,73),(115,99,138)), bare=((166,163,159),(190,187,184))),
}


# Wave 1 (issue 2409; Neon audit council, Nov 18 2026 rank 8: "pastel lilac patches"): an Eclipse violet trophy plate is deep,
# stolen violet paint, never a pastel. Every violet tone the stack paints (the lilac and violet zones, the violet trophy family,
# the per-ship registers) is held under VIOLET's value cap and over its saturation floor (HSV of the sRGB show-tone), keeping
# its hue. Rev 2 of the cloud proof (cap .46, floor .40) still read lilac on A19, so the cap is .40 and the floor .48; the
# lit tone of a pair sets one scale for both, so a pair keeps its shadow-to-lit range (violet_pair).
# Issue 3095: value_max .40 is an authored palette value (the deep stolen violet Ryan's council picked), not a cap (R555);
# a tone it darkens prints its before and after value, so a brighter violet is a palette change made in plain sight.
VIOLET = dict(value_max=.40, sat_min=.48)


def deep_violet(rgb, k=1.0):
    """an sRGB violet tone held deep (VIOLET): same hue, value scaled by k, saturation floored"""
    import colorsys
    h, sat, v = colorsys.rgb_to_hsv(*(c / 255.0 for c in rgb))
    r, g, b = colorsys.hsv_to_rgb(h, max(sat, VIOLET['sat_min']), v * k)
    return (round(r * 255), round(g * 255), round(b * 255))


def violet_pair(p):
    """a (shadow, lit) violet pair held deep: both scaled by the one factor that brings the lit tone under the value cap, so
    the pair keeps its own tone range"""
    k = min(1.0, VIOLET['value_max'] / (max(p[-1]) / 255.0))
    if k < 1.0:
        print(f'Hullbreakers violet: lit tone value {max(p[-1]) / 255.0:.3f} set to the palette value {VIOLET["value_max"]:.2f} '
              f'(authored palette value, not a cap; R555)')
    return tuple(deep_violet(c, k) for c in p)


for _k in ('violet', 'lilac', 'trophy_violet'):
    CONCEPT[_k] = violet_pair(CONCEPT[_k])


def configure_register():
    """Rust underpaint and 85 percent red families, with concept colour targets."""
    global BARE, PATCH_FAMILIES
    code = bpy.context.scene.get('r209_sheet', '').removeprefix('corsair_')
    target = dict(CONCEPT_REGISTERS.get(code, CONCEPT_REGISTERS['A16']))
    target['violet'] = violet_pair(target['violet'])
    rust, blood = (tuple(map(lin, target[k])) for k in ('rust', 'blood'))
    for name, tones in (('soot', rust), ('soot2', blood), ('iron', rust),
                        ('rust', rust), ('blood', blood)):
        ZONES[name].update(lo=tones[0], hi=tones[1])
    for name in ('violet', 'lilac'):
        ZONES[name]['lo'], ZONES[name]['hi'] = map(lin, target['violet'])
    # R307 grades the capitals. Keep the craft's accepted, darker chip colour
    # (R292), which prevents bright edge wear washing its small plates grey.
    if not CRAFT_ACTIVE:
        BARE = lin(target['bare'][1])
    families = armour_families(rust, blood, tuple(map(lin, target['bare'])))
    PATCH_FAMILIES = families
    TROPHY['families'] = [(.65, pair('trophy_grey')),
                          (.35, tuple(map(lin, target['violet'])))]


def configure_size(length=None):
    """Select craft pattern sizes from the sheet length; reset before every bake."""
    global BARE, CRAFT_ACTIVE, BEVEL_NORMAL
    length = float(bpy.context.scene.get('r209_length_world', 0) if length is None else length)
    LAYERS.clear(); LAYERS.update(deepcopy(_SHIP_LAYERS))
    CONTRAST_PILOT.update(_SHIP_EDGES)
    TROPHY.clear(); TROPHY.update(deepcopy(_SHIP_TROPHY))
    ZONES.clear(); ZONES.update(deepcopy(_SHIP_ZONES))
    ZONE_BY_KIND.clear(); ZONE_BY_KIND.update(deepcopy(_SHIP_ZONE_BY_KIND))
    BARE = _SHIP_BARE
    craft = 0 < length <= CRAFT_SIZE['max_length'] + 1e-6
    CRAFT_ACTIVE = craft
    # C19_51 is the A16 sheet. Keep its donor colours, seam relief and oily metal bounds.
    stage1 = not craft and os.environ.get('R209_STAGE1') == '1' and bpy.context.scene.get('r209_sheet') == 'corsair_A16'
    BEVEL_NORMAL = stage1
    if stage1:
        CONTRAST_PILOT.update(wear_boost=.65, edge_glint=.18)
        LAYERS.update(grain_scale=120., grain=.04, wear=.55)
        # The ordinary bake reads a zone's wear before the layer default.
        for zone in ZONES.values():
            if 'wear' in zone:
                zone['wear'] = min(zone['wear'], LAYERS['wear'])
    ENGINE_GLOW.clear(); ENGINE_GLOW.update(deepcopy(_ENGINE_GLOW_BASE))
    if not craft:      # issue 3954: a ship's running lamp lenses bake graded into the engine map (LENS); a craft keeps flat lights
        ENGINE_GLOW.update(SHIP_GLOW)
    if craft:
        for key in ('patch_big', 'patch_small', 'patch_over'):
            LAYERS[key] = tuple(v * CRAFT_SIZE['patches'] for v in LAYERS[key])
        TROPHY['cell'] = tuple(v * CRAFT_SIZE['trophies'] for v in TROPHY['cell'])
        TROPHY['gain'] = CRAFT_SIZE['trophy_gain']
        for key in ('scuff_size', 'rivet_pitch'):
            LAYERS[key] *= CRAFT_SIZE['marks']
        for key in ('mottle_scale', 'rust_blot', 'wear_scale'):
            LAYERS[key] /= CRAFT_SIZE['marks']
        LAYERS['wear'] = CRAFT_SIZE['wear']
        ZONES['pale']['wear'] = CRAFT_SIZE['grey_wear']
        # Real plate faces, with no extra shader tiles, scrapes or trophy grid.
        # Pale is the sheet's name for its few salvaged dark grey plates.
        LAYERS.update(scuff=.55,
                      ao_dark=.88, side_dark=.25, ao_short=.006, ao_long=.035,
                      edge_radius=.0020, wear_lo=.26, wear_hi=.50,
                      # issue 1517 (Nov 21): the capital bump read flat at craft size (KF1 normal relief 1.05 deg against
                      # the 3.5 floor; Ryan: "it looks unfinished"), so the craft's pitting, scuffs and rivets press deeper
                      bump_distance=CRAFT_SIZE['bump_distance'], bump_strength=CRAFT_SIZE['bump_strength'],
                      colour_grain=CRAFT_SIZE['colour_grain'], colour_grain_scale=CRAFT_SIZE['colour_grain_scale'])
        for name, zone in ZONES.items():
            if name == 'dark':
                continue
            zone.update(patchwork=0.0,
                        scuff=.28, wear=CRAFT_SIZE['wear'], grime=.48, rust=.32)
            zone.pop('trophy_share', None)
            if name in CRAFT_PLATES:
                zone['lo'], zone['hi'] = map(lin, CRAFT_PLATES[name])
                zone.update(metal=.05, rough=.80)      # issue 2409: painted craft plate is a matte coat (was metal .25)
                if name != 'pale':
                    # R292: dirt in physical seams, chipped rims and broad
                    # weathered tone changes, with the faction's own colours.
                    # R274 grey trophy tones, wear and share stay unchanged.
                    zone.update(wear=.90, scuff=.65, grime=.85,
                                rust=_SHIP_ZONES[name].get('rust', .4), patchwork=1.0)
            elif name in ('iron', 'iron_bay', 'iron_edge', 'steel', 'bell'):
                zone['lo'], zone['hi'] = pair('iron')
                zone.update(metal=.84, rough=.44, grime=.85, wear=.65, scuff=.50,     # issue 2409: bare iron (was .45/.68)
                            patchwork=1.0)
        # Bright bare-metal wear was washing small armour plates grey.
        BARE = lin((100, 91, 82))
        # craft.py authors the bomb collar and bore in soot2, the same sheet
        # zone used by red armour. Keep this machinery's dark iron assignment.
        ZONE_BY_KIND[('launcher', 'soot2')] = 'iron_edge'
    configure_register()
    print('[853] Hullbreaker paint size:', 'craft' if craft else 'ship', 'sheet length', length, flush=True)
    return craft


def panel_nodes(c, col, amount, families=None, cells=None):
    """Physical craft wear, or the capital patchwork and trophy clusters.

    Returns the colour and seam mask through the shared stack's panel hook.
    """
    from types import SimpleNamespace
    from paint_stack import node, math_, mixc, mulc, ramp, salvaged_patchwork, repair_cluster, _grid, _seams
    if CRAFT_ACTIVE:
        # The craft already has real plate islands. Use the panel-layer entry
        # point for physical wear only, never the shader's tile/trophy grids.
        # Broad paint loss exposes iron; broken bright chips follow actual
        # convex rims. Ordinary wear alone was almost invisible on these faces.
        nt = c.nt
        loss = math_(nt, 'MULTIPLY', ramp(nt, c.noise(24, 3, .65), .46, .66), .60)
        iron = mixc(nt, *pair('iron'), ramp(nt, c.noise(12, 2), .3, .7))
        col = mixc(nt, col, iron, loss)
        # issue 3825: soot-filled corrosion pits (CRAFT_SIZE pits), the craft's texel-scale brightness change
        p_scale, p_lo, p_hi, p_amount = CRAFT_SIZE['pits']
        pits = math_(nt, 'MULTIPLY', ramp(nt, c.noise(p_scale, 4, .7), p_lo, p_hi), p_amount)
        col = mixc(nt, col, GRIME, pits)
        edge = c.bevel_edge(.0045, 24.0)
        chips = math_(nt, 'MULTIPLY', edge, ramp(nt, c.noise(115, 2, .7), .43, .60), clamp=True)
        chips = math_(nt, 'MULTIPLY', chips, ramp(nt, c.noise(11, 2), .32, .64), clamp=True)
        col = mixc(nt, col, lin(CONCEPT['bare'][0]), chips)
        return col, None
    T = TROPHY; nt = c.nt
    own = ZONES.get(_zone_of(nt), {}).get('trophy_share') if cells is None else None
    if own is None:
        col, seam = salvaged_patchwork(c, SimpleNamespace(LAYERS=LAYERS, PATCH_FAMILIES=PATCH_FAMILIES), col, amount, families, cells)
    else:
        seam = None; amount = own / T['share'] if T['share'] else 0.0
    if cells is not None or not T['share']:      # parts keep the plain patchwork
        return col, seam
    LT = dict(LAYERS, patch_warp=T['warp'], patch_band=T['band'], patch_split=T['split'], patch_seam=T['seam'])
    tid, tco = _grid(c, T['cell'], 113.0, (.017, .009, .006), LT)
    wn = node(nt, 'ShaderNodeTexWhiteNoise', noise_dimensions='3D'); nt.links.new(tid, wn.inputs['Vector'])
    _, family, tone, cluster = repair_cluster(c, tid)
    clo, chi = T['cluster']
    local = math_(nt, 'MULTIPLY', T['share'] * amount,
                  math_(nt, 'ADD', clo, math_(nt, 'MULTIPLY', cluster, chi - clo)))
    on = math_(nt, 'LESS_THAN', wn.outputs['Value'], local)
    r = family
    tcol = None; lo = 0.0
    for share, (flo, fhi) in T['families']:
        g = T.get('gain', 1.0); fam = mixc(nt, tuple(min(1.0, v * g) for v in flo), tuple(min(1.0, v * g) for v in fhi), tone)
        if tcol is None: tcol = fam
        else: tcol = mixc(nt, tcol, fam, math_(nt, 'GREATER_THAN', r, lo))
        lo += share
    dirt = ramp(nt, c.noise(T['dirt_scale'], 4, .6), .40, .75)
    tcol = mulc(nt, tcol, math_(nt, 'SUBTRACT', 1, math_(nt, 'MULTIPLY', dirt, T['dirt'])))
    col = mixc(nt, col, tcol, on)
    if getattr(c, 'plate_rand', None) is not None:
        c.plate_rand = math_(nt, 'ADD', math_(nt, 'MULTIPLY', c.plate_rand, math_(nt, 'SUBTRACT', 1, on)),
                             math_(nt, 'MULTIPLY', wn.outputs['Value'], on))
    tseam = _seams(c, SimpleNamespace(LAYERS=LT), tco)
    tseam = math_(nt, 'MULTIPLY', tseam, on)
    seam = tseam if seam is None else math_(nt, 'MAXIMUM', math_(nt, 'MULTIPLY', seam, math_(nt, 'SUBTRACT', 1, on)), tseam, clamp=True)
    return col, seam


def _zone_of(nt):
    """the zone of the material this node tree belongs to (the shared stack names it ps_<zone>_<group>)"""
    for m in bpy.data.materials:
        if m.node_tree is not None and m.node_tree == nt:
            return m.name[3:].rsplit('_', 1)[0] if m.name.startswith('ps_') else m.name
    return ''

# glowing zones keep their own emissive surface: engine throat and bell lining in the faction's engine colour, running lights
# in its accent (godot/fx/faction_looks.json corsair, the game's one home for them); dim, never bright (factions.md)
GLOW = ('glow', 'ember', 'light', 'lamp', 'slit_a', 'slit_b', 'slit_c')     # lamp: the warm deck lights inside a hangar mouth (R240)
# Issue 4404: the micro material slot of every zone, as micro_libs.json maps it (tools/recipe/make_micro_libs.py). None is a
# light. Only an "atlas": 2 ship reads this.
MICRO_BY_ZONE = {zone: slot for slot, zones in {
    0: 'blood rust violet lilac',  # rolled oxide
    1: 'steel iron iron_edge iron_bay iron_weld pale',  # bare plate
    2: 'soot soot2 dark bell',  # scorched iron
    3: 'brass brass_strap dish warhead slit_frame',  # salvage panel
    None: 'glow ember light lamp slit_a slit_b slit_c',  # lights
}.items() for zone in zones.split()}
# slit_a to slit_c: the salvaged slits' lenses (plating.py, issue 2409; SLITS below)
# engine throat and bell lining (R228 item 5, Board review of the PC run: the bells were filled with a flat peach disc): the throat
# a hot red-orange deep in the bell, the lining a dimmer deep red toward the lip, so the dark rim and lip read; never blown out
# Ryan, Nov 12 19:16 CST: "more variation to the engine glow so it's not so uniform, just disc color". The throat and lining
# carry an emission map (shared/paint_stack.bake_engine_glow): a hot core grading out to deeper red and orange, uneven hot spots,
# soot streaks out from the axis, the lining dark toward the lip. R308: every engine
# on one ship shares its colour, strength and normalized pattern. The plume is the game's.
# Board, pass 5 review: the core sits IN THE CENTRE of the throat, and the plug cone there glows hottest (never black); each
# engine shares its core reach and hot spots; the lining glows dimly near the
# throat and is dark at the lip. Bigger bells enlarge the pattern, not its strength.
ENGINE_GLOW = dict(ramp=[(0.0, (.08, .006, .002)), (.25, (.45, .04, .010)), (.50, (.90, .15, .030)), (.72, (1.0, .38, .08)),
                         (.88, (1.0, .62, .25)), (1.0, (1.0, .88, .60))],
                   core_reach=(.55, 1.8), lining_gain=.32, lining_falloff=3.0, hotspot_scale=700.0, hotspot=(.56, .70),
                   hotspot_gain=.35, streaks=14.0, soot=(.44, .66), soot_gain=.80, bright=(.55, 1.15), hue_shift=.30, strength=1.15,
                   plug=('dark',))      # the engine part's own zone(s) that are the plug cone: glow with the throat
_ENGINE_GLOW_BASE = deepcopy(ENGINE_GLOW)   # issue 3954: configure_size resets to this and adds SHIP_GLOW on a ship bake
GLOW_STRENGTH = dict(glow=.9, ember=.035)    # the running lights' strength is LIGHT_STRENGTH (below)
GLOW_TINT = dict(glow=(1.0, .45, .30), ember=(.60, .18, .12))   # times the faction's engine colour: redder, never peach


def faction_look():
    p = os.path.join(REPO, 'godot', 'fx', 'faction_looks.json')
    d = json.load(open(p, encoding='utf-8'))
    return d.get('corsair') or d.get('factions', {}).get('corsair')


def glow_material(zone):
    if zone == 'lamp': return lamp_material()
    if zone in SLITS['tints']: return slit_material(zone)
    f = faction_look(); col = f['accent'] if zone == 'light' else f['engine']
    # the engine throat is the ship's glow surface (export7 names the first p3_glow material CODE_glow); the bell lining and the
    # running lights are their own emissive surfaces
    m = bpy.data.materials.new('p3_glow' if zone == 'glow' else f'p3_{zone}'); m.use_nodes = True
    b = m.node_tree.nodes['Principled BSDF']
    base = .03 if zone == 'light' else .08
    b.inputs['Base Color'].default_value = (col[0] * base, col[1] * base, col[2] * base, 1); b.inputs['Roughness'].default_value = .6
    if zone == 'light': col = [c * LIGHT_GAIN for c in _lin(LIGHT_RGB)]   # _lin() divides by the light gain; the lens wants the colour itself
    elif zone in GLOW_TINT: col = [c * k for c, k in zip(col, GLOW_TINT[zone])]
    b.inputs['Emission Color'].default_value = (*col, 1); b.inputs['Emission Strength'].default_value = LIGHT_STRENGTH if zone == 'light' else GLOW_STRENGTH.get(zone, 2.0)
    return m


# ------------------------------------------------------------------------------------------------------------ insides
# An inside seen from outside, through an opening or a gap, reads as the dark inner liner (R99 Q1), never the sheet's room
# colour (the PC run of A16 showed the deck, hold and hangar colours through the hull, Nov 12). Each room keeps its own material,
# so the game still knows its insides (export7 lists them as interior materials), in the liner's dark, a faint tint per room so a
# broken ship's spaces are not all one; the reactor core keeps its light.
INSIDE_BASE = (.035, .028, .022)
INSIDE_TINT = .55  # R416 interior cohesion note (Refs #1684, Refs #1741): richer baked room contrast through breaches/wrecks
# Interior Kit V2 (issue 1743, R416 Layer 3) under R420 (Ryan, Nov 22; contrib/opus/plans/global_cohesion_standard.md 3):
# dark oil-stained scavenged steel, mismatched plates, rust and soot pockets (theirs alone), sparse dim red-orange cage lamps
# (factions.md, Hullbreakers: scavenged frames, loot holds; never bright light). Each zone takes its role's colour here, inside
# the shared budgets of tools/blender/kits/shared/interior_trim.py; the values match the 1741 breach interior.
FAC_KEY = 'hullbreakers'
INSIDE_ROLES = None      # from godot/fx/faction_looks.json "interior" (one table for Blender and the game), on first use
_TRIMS = None


def inside_trims():
    global _TRIMS, INSIDE_ROLES
    import interior_trim
    if INSIDE_ROLES is None:
        INSIDE_ROLES = interior_trim.roles_for(FAC_KEY, {})
    if _TRIMS is None:
        _TRIMS = dict(main=dict(style='panels', seed=1745, panel=7, split=0.85, var=0.3, grime=0.45, grille=0.25, conduit_rows=3, metal=0.3,
                    rough=(0.55, 0.92), relief=7.0, rust=0.35, tones=((1.0, 0.95, 0.9), (0.72, 0.7, 0.68), (1.15, 1.0, 0.85)),
                    strip=dict(rgb=(1.0, 0.3, 0.08), every=7, strength=interior_trim.faction_interior(FAC_KEY)['strip'])))
    return _TRIMS


def CORE_LIGHT():
    import interior_trim
    t = interior_trim.faction_interior(FAC_KEY)
    return (tuple(t.get('core_rgb') or (1.0, 0.55, 0.18)), t['core_strength'])


def inside_material(room, trim=False):
    """trim: the insides carry the Interior Kit V2 UVs, so the zone takes its role's colour and trim from INSIDE_ROLES (R420; the
    kit's zone colour and light are never read, only the core keeps its light)"""
    if trim:
        import interior_trim
        trims = inside_trims()
        return interior_trim.role_material(f'ps_inside_{room}', FAC_KEY, room, INSIDE_ROLES, trims, core=CORE_LIGHT())
    src = bpy.data.materials.get(room); m = bpy.data.materials.new(f'ps_inside_{room}'); m.use_nodes = True
    b = m.node_tree.nodes['Principled BSDF']; rgb = (1, 1, 1)
    if src is not None and src.use_nodes and src.node_tree.nodes.get('Principled BSDF'):
        sb = src.node_tree.nodes['Principled BSDF']; rgb = tuple(sb.inputs['Base Color'].default_value)[:3]
        em = sb.inputs['Emission Strength'].default_value
        if em > 0:      # the core: its own light stays (it is the missing bite's glow when the ship breaks)
            b.inputs['Emission Color'].default_value = sb.inputs['Emission Color'].default_value; b.inputs['Emission Strength'].default_value = em
    mx = max(rgb) or 1
    b.inputs['Base Color'].default_value = tuple(INSIDE_BASE[i] * (1 - INSIDE_TINT + INSIDE_TINT * rgb[i] / mx) for i in range(3)) + (1,)
    b.inputs['Roughness'].default_value = .9; b.inputs['Metallic'].default_value = .2
    m['ps_inside'] = 1
    return m


# ------------------------------------------------------------------------------------------------------------ running lights
# R228 item 4 as the Board corrected it (Nov 12 2026, review of pass 2): the concept's lights are small deep-red lamps, points of
# light, "visible as small red points at battle size; brightness, not size, carries the read".
# Issue 3954 (Ryan on the R547 bake, Dec 14 2026: "We should fix those running lights ... it is so much less detailed it makes
# the rest of the thing look unfinished"; Neon at 86c761ac): the stack's own pass (shared paint_stack.add_running_lights) laid a
# flat round lens on a thin iron disc, 0.0115 of the length across (0.30 units on A16), on deck and flank faces beside the
# sheets' own lamps; in game light those read as flat traffic-cone orange stickers on all five ships (346 to 3,184 px a ship).
# The pass is retired, as the other faction stacks have none: the running lights are the sheets' own recessed lamps
# (identity.running_lamp, issue 2916: a bevelled iron collar sunk into the plate, a dark recess cup, four hex bolts, an armoured
# brow hood and a faceted domed lens), and on a ship each lens bakes a graded glow (LENS below) instead of one flat colour.
# No lights.json is written; the standing light check passes with none declared (tools/recipe/standing.py check_lights).
RUNNING_LIGHTS = None
# the flat 'light' surface (glow_material): a running-light lens off the engine map, a craft's gun bores (corsair_KB1CC)
LIGHT_RGB = (196, 30, 20)   # #c41e14, the lens colour (sRGB), deep red, never salmon
LIGHT_STRENGTH = 1.4        # linear red channel 0.55 x 1.4 = 0.77: lit, under the game's 0.8 glow threshold (no halo)
# Issue 3954: a ship's running lamp lenses bake into the engine glow map (SHIP_GLOW: ENGINE_GLOW kind and extra_zones, set per
# bake in configure_size), drawn by engine_glow_nodes: a small hot amber-red core on the lens axis grading out through deep
# red to a near-black rim under the bezel (ramp position: 0 the axis, 1 the lens edge), each lamp a little brighter or dimmer
# than the next (spread). Deep red, never salmon or orange (R228 item 4): the first proof's amber body (run 1, .46/.155/.04
# core) read orange in the export render. Map values are linear, times ENGINE_GLOW strength 1.15; the hottest core times the
# game's corsair emit gain (godot/render/look.gd V2 emit 1.3) is 0.44 x 1.15 x 1.10 x 1.3 = 0.72, under the 0.8 glow
# threshold (no halo).
# Craft keep the flat p3_light surface: a launched craft's nozzle glow goes dark until ignition and its bore lights must not
# (godot/fx/fx_weapons.gd _dark_nozzle darkens only the engine map).
LENS = dict(ramp=[(0.0, (.44, .110, .025)), (.25, (.40, .068, .015)), (.55, (.22, .024, .006)), (.85, (.07, .006, .002)),
                  (1.0, (.035, .003, .001))],
            spread=(.85, 1.10))
SHIP_GLOW = dict(kind='engine', extra_zones=('glow', 'ember', 'light'))


def _flat_light():
    """the flat 'light' surface's emission (glow_material), as an engine map value"""
    return [min(1.0, c * LIGHT_GAIN * LIGHT_STRENGTH / ENGINE_GLOW['strength']) for c in _lin(LIGHT_RGB)]


def _throat_inputs(o):
    """the per-vertex inputs the shared bake (paint_stack.bake_engine_glow) gives a glow or ember part of its own group, for one
    that is not an engine (a parked craft's nozzles): with SHIP_GLOW the shared bake hands it to glow_vertex instead, and this
    keeps its drawing exactly as before. Returns (ps_glow, ps_glow_pos) rows for o's vertices."""
    import paint_stack as PS
    key = o.get('grp') or o.name.split('_')[0]
    members = [m for m in bpy.context.scene.objects if m.type == 'MESH' and m.get('part_kind') != 'engine'
               and (m.get('grp') or m.name.split('_')[0]) == key and PS.glow_zone(m) in ('glow', 'ember')]
    if o not in members: members.append(o)
    disc = [m for m in members if PS.glow_zone(m) in ENGINE_GLOW.get('disc', ('glow',))]
    Dv = [m.matrix_world @ v.co for m in (disc or members) for v in m.data.vertices]
    W = [m.matrix_world @ v.co for m in members for v in m.data.vertices]
    cy = (min(v.y for v in Dv) + max(v.y for v in Dv)) / 2
    cz = (min(v.z for v in Dv) + max(v.z for v in Dv)) / 2
    rmax = max(math.hypot(v.y - cy, v.z - cz) for v in Dv) or 1.0
    x0 = min(v.x for v in W); x1 = max(v.x for v in W)
    rnd = float(np.random.default_rng(601).random())
    is_disc = o in disc; col = []; pos = []
    for v in o.data.vertices:
        w = o.matrix_world @ v.co
        r = min(1.0, math.hypot(w.y - cy, w.z - cz) / rmax) if is_disc else 1.0
        d = 1.0 if is_disc else (w.x - x0) / max(x1 - x0, 1e-6)
        dy, dz = w.y - cy, w.z - cz
        ang = 0.0 if math.hypot(dy, dz) < rmax * 1e-7 else (math.atan2(dz, dy) / (2 * math.pi)) % 1.0
        col.append((r, rnd, d, ang)); pos.append((dy / rmax * .025, dz / rmax * .025, d * .025, 1.0))
    return np.array(col, np.float32), np.array(pos, np.float32)


def glow_vertex(o):
    """shared bake_engine_glow calls this for every light on the map that is not an engine part (ship bakes, SHIP_GLOW). Writes
    the colour attribute ps_glow and the float ps_kind: 1 a running lamp's lens (R its distance from the lens axis, 0 to 1 at
    its edge; G the lamp's own random), 2 any other 'light' surface (the flat light colour), 0 a glow or ember part that is not
    an engine (the shared throat drawing, with the inputs the shared bake gave it: _throat_inputs)"""
    import paint_stack as PS
    me = o.data; n = len(me.vertices); zone = PS.glow_zone(o)
    # every attribute is made first and only then looked up again by name (adding one moves the mesh's attribute storage; a
    # handle taken before it crashed Blender 4.5 on Ryan's PC, issue 642)
    for name in ('ps_glow', 'ps_glow_pos'):
        if me.color_attributes.get(name) is None: me.color_attributes.new(name, 'FLOAT_COLOR', 'POINT')
    if me.attributes.get('ps_kind') is None: me.attributes.new('ps_kind', 'FLOAT', 'POINT')
    pos = np.zeros((n, 4), np.float32); pos[:, 3] = 1.0
    if zone in ('glow', 'ember'):
        kind = 0.0; col, pos = _throat_inputs(o)
    else:
        lamp = o.get('part_kind') == 'lamp'
        kind = 1.0 if lamp else 2.0
        col = np.zeros((n, 4), np.float32); col[:, 1] = (sum(ord(c) for c in o.name) * 0.61803) % 1.0
        if lamp and n >= 3:
            # the lens axis: its vertices' direction of least spread (a domed lens is wide across and shallow along it)
            W = np.array([tuple(o.matrix_world @ v.co) for v in me.vertices], np.float64)
            q = W - W.mean(0); ax = np.linalg.eigh(q.T @ q)[1][:, 0]
            rad = np.linalg.norm(q - np.outer(q @ ax, ax), axis=1)
            col[:, 0] = rad / max(float(rad.max()), 1e-9)
    me.color_attributes['ps_glow'].data.foreach_set('color', np.ascontiguousarray(col, np.float32).ravel())
    me.color_attributes['ps_glow_pos'].data.foreach_set('color', np.ascontiguousarray(pos, np.float32).ravel())
    me.attributes['ps_kind'].data.foreach_set('value', np.full(n, kind, np.float32))


def engine_glow_nodes(nt, r, e, d, a, tc, H):
    """the emission colour of every light on the engine map: kind 0 the shared throat drawing (unchanged: a craft bake is that
    alone), 1 a running lamp's graded lens (LENS), 2 the flat light colour"""
    import paint_stack as PS
    throat = PS._throat_glow(nt, ENGINE_GLOW, r, e, d, a, tc, H['noise'])
    if not ENGINE_GLOW.get('kind'):
        return throat
    math_, mixc = H['math_'], H['mixc']
    cr = H['node'](nt, 'ShaderNodeValToRGB')
    for i_, (p, c) in enumerate(LENS['ramp']):
        el = cr.color_ramp.elements[i_] if i_ < 2 else cr.color_ramp.elements.new(p)
        el.position = p; el.color = (*c, 1)
    nt.links.new(r, cr.inputs[0])
    gain = math_(nt, 'ADD', LENS['spread'][0], math_(nt, 'MULTIPLY', e, LENS['spread'][1] - LENS['spread'][0]))
    lens = H['mulc'](nt, cr.outputs[0], gain)
    out = mixc(nt, throat, lens, math_(nt, 'GREATER_THAN', H['kind'], .5))
    return mixc(nt, out, tuple(_flat_light()), math_(nt, 'GREATER_THAN', H['kind'], 1.5))
# R240: the few deck lights inside a hangar mouth are warm, not the running-light red: a dim amber, small, at uneven depths
LAMP_RGB = (232, 150, 74)   # #e8964a (sRGB): warm amber
LAMP_STRENGTH = .9          # linear red channel 0.80 x 0.9 = 0.72: lit, under the game's 0.8 glow threshold (no halo)


# ------------------------------------------------------------------------------------------------------------ salvaged slits
# Wave 1 step 2 scale cue (Ryan, Nov 29 2026 19:42 UTC, call F, R472: "dim, mismatched salvaged slits with a brightness cap
# enforced in the kit (their Never list bans bright light)", never a clean lit window cluster). plating.py cuts them into a few
# flank plates: each a framed housing in bevelled oily iron, a recess with a dark back wall, and a narrow lens set deep in it.
# They never line up: sizes, tilt, spacing and colour differ, and some are dead (no light). Each tint below is (sRGB, strength);
# a lit lens's brightest linear channel times its strength sits under CAP (well under the running lights' 0.77 and the
# game's 0.8 glow threshold, so a slit never blooms). R555 (Ryan Dec 6 2026): CAP is a look guide; slit_material warns on a
# tint over it (slit_warnings) and builds it anyway, never refuses it.
SLITS = dict(cap=.32, tints=dict(slit_a=((214, 120, 52), .34),     # dim salvage amber
                                 slit_b=((170, 46, 24), .40),      # dull red, an old warship's battle lamp
                                 slit_c=((150, 138, 96), .26)),    # a tired yellow-white work lamp, the dimmest
             # the plater (plating.py): share of flank plates offered one, the ship's most, the dead share, sizes in world units,
             # and the least spacing between two (world units); a slit anything covers is never built (plating.place_slits)
             share=1.0, most=14, dead=.30, length=(.10, .24), height=(.022, .040), frame=(.010, .016), depth=(.012, .022),
             tilt=6.0, flank_nz=.45, spacing=.45, clear_points=.05)


def slit_brightness(zone):
    rgb, k = SLITS['tints'][zone]
    return max(_lin(rgb)) * LIGHT_GAIN * k


def slit_warnings(zones=None):
    """R555: the slit lenses over the SLITS cap, as warning lines for the sheet (a look number, never a fail)"""
    return [f'WARNING: hullbreakers slit {z} at {slit_brightness(z):.3f} is over the {SLITS["cap"]} brightness guide (R472; judge by eye)'
            for z in (zones or SLITS['tints']) if slit_brightness(z) > SLITS['cap']]


def slit_material(zone):
    """one salvaged slit lens (SLITS): emissive, dim, about the kit's guide (a brighter tint is built, with a warning)"""
    rgb, k = SLITS['tints'][zone]
    for w in slit_warnings([zone]): print('[hullbreakers stack]', w, flush=True)
    m = bpy.data.materials.new(f'p3_{zone}'); m.use_nodes = True
    b = m.node_tree.nodes['Principled BSDF']; col = [c * LIGHT_GAIN for c in _lin(rgb)]
    b.inputs['Base Color'].default_value = (col[0] * .04, col[1] * .04, col[2] * .04, 1); b.inputs['Roughness'].default_value = .5
    b.inputs['Emission Color'].default_value = (*col, 1); b.inputs['Emission Strength'].default_value = k
    m['ps_glow'] = 1      # issue 2431: a glow surface of the stack (the surface check read p3_slit_a as unpainted without it)
    return m


def lamp_material():
    m = bpy.data.materials.new('p3_lamp'); m.use_nodes = True
    b = m.node_tree.nodes['Principled BSDF']; col = [c * LIGHT_GAIN for c in _lin(LAMP_RGB)]
    b.inputs['Base Color'].default_value = (col[0] * .03, col[1] * .03, col[2] * .03, 1); b.inputs['Roughness'].default_value = .6
    b.inputs['Emission Color'].default_value = (*col, 1); b.inputs['Emission Strength'].default_value = LAMP_STRENGTH
    return m


# ------------------------------------------------------------------------------------------------------------ decals
# Placed by rule on each ship's own surfaces (shared/paint_stack.place_decals): x is the station from the bow (0) to the stern
# (1), searched in that order; z the height band on the side (0 the keel, 1 the top); a top decal searches the deck at y.
# Hullbreaker marks are crude, painted by hand in the field and half worn off. The kill tallies and the clan mark are the
# builder's design (the concept shows none at its scale): see the build sheet's "Changed from the picture".
DECAL_CELLS = 2      # the atlas is 2 x 2 cells: 0 clan mark, 1 hull code, 2 kill tallies, 3 warning chevrons
DECALS = [
    dict(name='hull code', cell=1, face='side', x=(.22, .26, .30, .34), z=(.45, .70), w=.050, h=.025, alpha=.85),
    dict(name='clan mark', cell=0, face='top', x=(.30, .34, .38, .42), y=(0.0, .03, -.03), w=.050, h=.050, alpha=.80, min_facing=.9),
    dict(name='kill tallies', cell=2, face='side', x=(.62, .58, .66, .54), z=(.50, .78), w=.040, h=.020, alpha=.80),
    dict(name='warning chevrons', cell=3, face='side', x=(.08, .11, .14), z=(.35, .65), w=.030, h=.015, alpha=.70),
    # Wave 1 step 2 scale cue (issue 2409): a small stencilled hull number low on the stern quarter, half the size of the bow
    # code, so the eye has a second, smaller mark to size the ship by (same stencil cell, same hand-painted wear)
    dict(name='stern number', cell=1, face='side', x=(.80, .84, .76, .88), z=(.30, .55), w=.026, h=.013, alpha=.75),
]


def _disc(h, w, cx, cy, r):
    y, x = np.mgrid[0:h, 0:w]; return np.hypot(x - cx, y - cy) <= r


# stencil glyphs for the hull code, as segments on a cell 0..1 wide and tall: a=top b=top right c=bottom right d=bottom
# e=bottom left f=top left g=middle (a seven-segment stencil; C, S and the digits are all a game code needs)
_SEG = {'0': 'abcdef', '1': 'bc', '2': 'abged', '3': 'abgcd', '4': 'fgbc', '5': 'afgcd', '6': 'afgedc', '7': 'abc', '8': 'abcdefg',
        '9': 'abcdfg', 'C': 'afed', 'S': 'afgcd', 'H': 'fbgec', 'V': 'fbedc', 'D': 'abcdef', 'E': 'afged'}


def ship_code():
    """the ship's own hull code, from its game code (C19_51 -> C19, C15s_23 -> C15): NOTE 2 of Muse's check of PR 610, a stack
    written once for the faction must not paint one ship's number on the next"""
    import json as _j
    p = os.environ.get('R209_SHIP', '')
    code = (_j.load(open(p)).get('game_code') if p and os.path.exists(p) else '') or 'C00'
    out = ''
    for ch in code.split('_')[0]:           # the class letter and number; a lower-case variant mark (the s of C15s) is not painted
        if ch in _SEG: out += ch
    return out[:4] or 'C00'


def decal_atlas(res=1024, code=None):
    """the decal atlas, RGBA in 0..1, row 0 at the top; drawn here (own work). The hull code is the ship's own, and the random
    marks (tallies, wear) are seeded by it, so no two ships of the faction wear the same marks"""
    code = code or ship_code()
    c = res // 2; A = np.zeros((res, res, 4), np.float32)
    rng = np.random.default_rng(sum(ord(ch) * (k + 7) for k, ch in enumerate(code)) + 601)
    blood = np.array(CONCEPT['blood'][1]) / 255 * 1.1; bone = np.array((176, 166, 150)) / 255; soot = np.array((18, 16, 15)) / 255
    y, x = np.mgrid[0:c, 0:c]; u = x / c; v = y / c
    def put(cell, mask, col):
        cx, cy = cell % 2, cell // 2; sl = (slice(cy * c, cy * c + c), slice(cx * c, cx * c + c))
        a = A[sl]; m = mask.astype(np.float32) * (0.75 + 0.25 * rng.random(mask.shape))
        a[..., :3] = np.where(m[..., None] > 0, col, a[..., :3]); a[..., 3] = np.maximum(a[..., 3], m)
    # 0 the clan mark: a broken ring (the hull they took) torn by three claw slashes
    r = np.hypot(u - .5, v - .5); ang = np.arctan2(v - .5, u - .5)
    ring = (r > .30) & (r < .40) & ~((ang > .35) & (ang < .95))
    slash = np.zeros_like(ring)
    for k in (-1, 0, 1):
        d = np.abs((u - .5 - k * .13) * .94 + (v - .5) * .34)
        slash |= (d < .028 + .02 * (1 - np.abs(v - .5) * 2)) & (np.abs(v - .5) < .44)
    put(0, ring | slash, blood)
    # 1 the hull code: the ship's own code in seven-segment stencil glyphs, with a stencil bridge
    g = np.zeros((c, c), bool)
    def bar(x0, y0, x1, y1): g[int(y0 * c):int(y1 * c), int(x0 * c):int(x1 * c)] = True
    n = len(code); cw = .88 / n; th = min(.07, cw * .28)
    for k, ch in enumerate(code):
        x0 = .06 + k * cw; x1 = x0 + cw * .78; y0, ym, y1 = .25, .50, .75
        for sg in _SEG.get(ch, ''):
            if sg == 'a': bar(x0, y0, x1, y0 + th)
            if sg == 'g': bar(x0, ym - th / 2, x1, ym + th / 2)
            if sg == 'd': bar(x0, y1 - th, x1, y1)
            if sg == 'f': bar(x0, y0, x0 + th, ym)
            if sg == 'e': bar(x0, ym, x0 + th, y1)
            if sg == 'b': bar(x1 - th, y0, x1, ym)
            if sg == 'c': bar(x1 - th, ym, x1, y1)
    g[int(.47 * c):int(.50 * c), :] = False                                                           # the stencil bridge
    put(1, g, bone)
    # 2 kill tallies: rows of four strokes and a slash, scratched in by hand
    t = np.zeros((c, c), bool)
    for row in range(2):
        for grp in range(4):
            x0 = .06 + grp * .23; y0 = .18 + row * .40
            for s in range(4):
                xs = x0 + s * .04 + rng.uniform(-.006, .006); t |= (np.abs(u - xs) < .011) & (v > y0) & (v < y0 + .28)
            t |= (np.abs((u - x0 - .08) * .8 - (v - y0 - .14) * .55) < .012) & (u > x0 - .02) & (u < x0 + .18) & (v > y0) & (v < y0 + .28)
    put(2, t, bone)
    # 3 warning chevrons: soot and bone, faded (a Hullbreaker warning, not a navy's yellow)
    ch = ((np.mod((u * 4 + np.abs(v - .5) * 4), 1.0) < .5) & (np.abs(v - .5) < .42) & (u > .04) & (u < .96))
    put(3, ch, bone * .8)
    put(3, ~ch & (np.abs(v - .5) < .42) & (u > .04) & (u < .96), soot)
    # wear: every mark has bare patches where the paint came off
    holes = np.kron(rng.random((res // 16, res // 16)) < .18, np.ones((16, 16))) > 0
    A[..., 3] *= np.where(holes, .25, 1.0)
    A[..., :3] = lift_srgb(A[..., :3])
    return A


def lift_srgb(rgb):
    """an sRGB image (0..1) with the battle lift baked in (authored look, LIFT at the top), as lin() does for the paint"""
    c = np.where(rgb <= .04045, rgb / 12.92, ((rgb + .055) / 1.055) ** 2.4) * LIFT
    c = np.clip(c, 0, 1)
    return np.where(c <= .0031308, c * 12.92, 1.055 * np.power(c, 1 / 2.4) - .055).astype(np.float32)


# ------------------------------------------------------------------------------------------------------------ the trim sheet
def _tile_noise(n, k, rng):
    """smooth tileable noise, n px, k cells"""
    g = rng.random((k, k)); up = np.kron(g, np.ones((n // k, n // k)))
    for _ in range(3): up = (up + np.roll(up, 1, 0) + np.roll(up, -1, 0) + np.roll(up, 1, 1) + np.roll(up, -1, 1)) / 5
    return (up - up.min()) / (up.max() - up.min() + 1e-9)


def trim_sheet():
    """the faction's trim tiles, each RGBA in 0..1 (alpha is the tile's mask and height): drawn here (own work). Written to the job
    as one trim sheet image, rows top to bottom in this order."""
    # The shared bake asks for trim first, after building the sheet and before
    # masks or materials read LAYERS. Keep size selection inside this faction.
    configure_size()
    rng = np.random.default_rng(209)
    T = {}
    # rivets: one domed rivet head per tile, a dark ring of grime round it
    n = 128; y, x = np.mgrid[0:n, 0:n]; r = np.hypot(x - n / 2, y - n / 2) / (n * .16)
    dome = np.clip(1 - r * r, 0, 1); ring = np.clip(1 - np.abs(r - 1.15) * 3, 0, 1)
    a = np.clip(dome + ring * .5, 0, 1); col = np.stack([.25 + .35 * dome] * 3, -1) * (1 - ring[..., None] * .6)
    T['rivets'] = np.dstack([col, a])
    # scuffs: scratches wiped mostly along the ship, chips, tileable
    n = 512; m = np.zeros((n, n), np.float32)
    for _ in range(260):
        L = rng.uniform(10, 140); th = rng.normal(0, .35) + (math.pi / 2 if rng.random() < .2 else 0)
        x0, y0 = rng.uniform(0, n, 2); w = rng.uniform(.6, 1.8); s = rng.uniform(.3, 1.0)
        for t in np.linspace(0, 1, int(L)):
            xi = int(x0 + math.cos(th) * L * t) % n; yi = int(y0 + math.sin(th) * L * t) % n
            for dx in range(-int(w), int(w) + 1):
                m[yi, (xi + dx) % n] = max(m[yi, (xi + dx) % n], s * (1 - abs(dx) / (w + 1)))
    chips = _tile_noise(n, 64, rng) > .86
    m = np.maximum(m, chips * .7)
    T['scuffs'] = np.dstack([np.stack([np.full((n, n), .6)] * 3, -1), m])
    # stripes: faded bone and soot at 45 degrees (warning marks on a launch bay mouth)
    n = 128; y, x = np.mgrid[0:n, 0:n]; s = (np.mod(x + y, n / 2) < n / 4)
    col = np.where(s[..., None], np.array((150, 140, 124)) / 255, np.array((16, 14, 13)) / 255)
    fade = _tile_noise(n, 8, rng)
    T['stripes'] = np.dstack([col, (.55 + .45 * fade) * (fade > .25)])
    # tread: raised diamonds of deck plate
    n = 128; y, x = np.mgrid[0:n, 0:n]; d = np.abs(np.mod(x + y, 32) - 16) + np.abs(np.mod(x - y, 32) - 16)
    dia = (d < 9).astype(np.float32); T['tread'] = np.dstack([np.stack([.3 + .3 * dia] * 3, -1), dia * .8])
    # weld: a rippled bead along the tile
    n = 128; y, x = np.mgrid[0:n // 4, 0:n]; b = np.clip(1 - np.abs(y - n / 8) / (n / 14), 0, 1) * (.75 + .25 * np.cos(x / n * 2 * math.pi * 12))
    T['weld'] = np.dstack([np.stack([.35 + .3 * b] * 3, -1), b])
    for k_ in T:
        T[k_] = np.dstack([lift_srgb(T[k_][..., :3]), T[k_][..., 3]])
    return T


def _sheet_image(rows, width=512):
    """the rows stacked into one trim sheet (each row resized to the sheet's width by repetition)"""
    out = []
    for k, a in rows.items():
        h, w = a.shape[:2]; reps = int(math.ceil(width / w)); r = np.tile(a, (1, reps, 1))[:, :width]
        out.append(r)
    return np.concatenate(out, 0)


def write_textures(folder, rows, decals):
    """the trim sheet and decal atlas into the job's textures folder, with their licence lines (standing.py licences)"""
    import struct, zlib
    def png(path, a):
        a = (np.clip(a, 0, 1) * 255).astype(np.uint8); h, w = a.shape[:2]
        raw = b''.join(b'\x00' + a[i].tobytes() for i in range(h))
        def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
        open(path, 'wb').write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 6, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw, 6)) + chunk(b'IEND', b''))
    png(os.path.join(folder, 'hullbreakers_trim.png'), _sheet_image(rows))
    png(os.path.join(folder, 'hullbreakers_decals.png'), decals)
    src = 'own work, drawn by tools/blender/kits/hullbreakers/stack.py and dedicated CC0 (no downloaded asset)'
    lines = [dict(file='hullbreakers_trim.png', source=src, licence='CC0', used='trim sheet: rivet rows, scuffs, warning stripes, tread, weld (rows: ' + ', '.join(rows) + ')'),
             dict(file='hullbreakers_decals.png', source=src, licence='CC0', used='decal atlas: clan mark, hull code, kill tallies, warning chevrons')]
    lp = os.path.join(os.path.dirname(folder.rstrip('/\\')), 'licences.json')
    old = json.load(open(lp, encoding='utf-8')).get('textures', []) if os.path.exists(lp) else []
    keep = [r for r in old if r.get('file') not in {l['file'] for l in lines}]
    json.dump(dict(textures=keep + lines), open(lp, 'w', encoding='utf-8'), indent=1)
    return lines


def sample_concept(path=None):
    """repeat the colour sampling above (needs Pillow; Blender's python has it after env.bat): prints the cluster centres"""
    from PIL import Image
    path = path or os.path.join(REPO, 'contrib', 'muse', 'design', 'concept_round8_2026_11', 'corsair_A16_beauty.jpg')
    im = np.asarray(Image.open(path).convert('RGB')).astype(np.float32)[60:1000, 90:1650].reshape(-1, 3)
    rng = np.random.default_rng(1); L = im.mean(1)
    def km(X, k):
        X = X[rng.choice(len(X), min(40000, len(X)), replace=False)]; C = X[rng.choice(len(X), k, replace=False)]
        for _ in range(40):
            a = ((X[:, None] - C[None]) ** 2).sum(2).argmin(1); C = np.array([X[a == j].mean(0) if (a == j).any() else C[j] for j in range(k)])
        return [(tuple(int(v) for v in C[j]), round(float((a == j).mean()), 3)) for j in np.argsort(C.mean(1))]
    return dict(mid=km(im[(L > 35) & (L < 200)], 10), red=km(im[(im[:, 0] > im[:, 1] * 1.35) & (L > 25) & (L < 200)], 6),
                violet=km(im[(im[:, 2] > im[:, 1] * 1.4) & (im[:, 0] > im[:, 1] * 1.1) & (L > 30)], 3), dark=km(im[(L > 8) & (L < 35)], 4))


def _ashfall_rgb(nt, color, gain):
    # Export 7 uses unity factors on textured materials. Put the tint in linear light once.
    from paint3 import node
    mul = node(nt, 'ShaderNodeVectorMath', operation='MULTIPLY')
    nt.links.new(color, mul.inputs[0])
    mul.inputs[1].default_value = gain
    return mul.outputs[0]


def _ashfall_glow(nt, *args):
    return _ashfall_rgb(nt, engine_glow_nodes(nt, *args), (.76, .72, .67))


def _ashfall_layers(profile, c, zone, tiles):
    """Receiver space drives heat and wear. The normal is a real cut, never a softened slab."""
    import paint_stack as ps
    from paint3 import math_, mixc, mulc, node, ramp
    nt = c.nt
    L, z = profile.LAYERS, profile.ZONES[zone]

    def op(kind, a, b):
        return math_(nt, kind, a, b)

    def add(a, b):
        return op('ADD', a, b)

    def mul(a, b):
        return op('MULTIPLY', a, b)

    def blend(a, b, w):
        return add(a, mul(w, op('SUBTRACT', b, a)))

    # Ctx is created after bake_copy joins the group. Use the intact scene position
    # so a different active part or a UV split cannot move the stern protection.
    xyz = node(nt, 'ShaderNodeSeparateXYZ')
    c.wpos = c.pos = c.geo.outputs['Position']
    nt.links.new(c.wpos, xyz.inputs[0])
    c.x, c.y, c.z = xyz.outputs
    mask, = [n.image.name for n in nt.nodes if n.type == 'TEX_IMAGE' and n.image]
    cell, group, tag = mask.rsplit('_', 2)
    if tag != 'masks' or group not in ('H', 'P'):
        raise ValueError('expected a hull or parts mask')
    if group == 'H':
        col = ps.module_finish(c, profile, zone, group, profile.cuts)
    else:
        c.shell_module = 0.
        col = mixc(nt, z['lo'], z['hi'], c.noise(13, 2))
        if SURFACE_DUTIES[zone] == 'machinery':
            col = mulc(nt, col, MODULE_TONES['machinery'])
    seam = None
    if z.get('patchwork') and (group == 'H' or CRAFT_ACTIVE):
        under = col
        col, seam = panel_nodes(c, col, z['patchwork'])
        if CRAFT_ACTIVE:  # The stock craft panel hook also draws bright rim chips.
            col = mixc(nt, under, col, ramp(nt, c.x, -.198, -.192))
    tone = c.noise(20, 2)
    age = getattr(c, 'plate_rand', tone)
    grit = c.noise(L['grain_scale'], 2, .58)
    height = mul(grit, L['grain'])
    bare = z.get('metal', 0) >= .70
    rough = add(.515, add(mul(.091, age), mul(.031, tone))) if bare else (
        add(.69, mul(.058, age)) if zone in ('lilac', 'violet') else
        add(max(.715, z['rough']), add(mul(-.143, age), mul(.052, add(tone, -.5)))))
    metal = add(.71, mul(.093, age)) if bare else min(.10, z['metal'])
    if seam is not None:
        col = mulc(nt, col, add(1., mul(-.70, seam)))
        lip = mul(getattr(c, 'seam_normal', seam), .57)
        lip.node.label = 'NORMAL_PATCHWORK_HEIGHT'
        height = op('SUBTRACT', height, lip)
        rough = add(rough, mul(.10, seam))
    for key in z.get('trim', ()):
        rgb, alpha = c.tile(tiles[key], L['trim_size'][key], L['trim_aspect'][key])
        col = mixc(nt, col, rgb, mul(alpha, z.get('trim_amount', .9)))
        height = add(height, mul(.24, alpha))
    if z.get('rivets', L['rivets']):
        _, alpha = c.tile(tiles['rivets'], L['rivet_pitch'])
        rivet = mul(alpha, c.edge_band(*L['rivet_band']))
        height = add(height, mul(.40, rivet))
        col = mulc(nt, col, add(1., mul(-.38, rivet)))

    # Oxide pools in AO, gravity draws streaks down the flank. Keep forward chips
    # correlated with the *same* scuff and convex masks in all three maps.
    _, scuff = c.tile(tiles['scuffs'], L['scuff_size'])
    aft = ramp(nt, c.x, -.191, -.200)
    streak = ramp(nt, c.noise(3, 3, .55, stretch=(30, 30, 1.6)), .51, .74)
    root = ramp(nt, c.ao, .92, .34)
    soot = mul(aft, add(.20, mul(.48, tone)))
    oxide = mul(z.get('rust', .4), op('MAXIMUM', root, mul(streak, c.side)))
    col = mixc(nt, col, RUST_DARK, oxide)
    col = mixc(nt, col, GRIME, soot)
    col = mulc(nt, col, mul(add(.85, mul(.30, grit)), add(1., mul(-.55, root))))
    height = add(height, mul(-.12, add(scuff, oxide)))
    crust = op('MAXIMUM', oxide, soot)
    rough = add(rough, mul(.13, crust))
    metal = blend(metal, .04, crust)
    chip = mul(mul(ramp(nt, c.edge, .32, .74), ramp(nt, c.x, -.198, -.192)),
               ramp(nt, add(grit, mul(scuff, .52)), .50, .76))
    if group == 'H' and profile.marks:
        col, height, rough = ps.decal_layer(c, col, height, rough, profile.marks,
                                            bpy.data.images[cell + '_decals'], DECAL_CELLS, chip)
    col = mixc(nt, col, BARE, chip)
    metal = op('MINIMUM', blend(metal, .81, chip), add(.845, mul(-.205, aft)))
    rough = blend(rough, L['bare_roughness'], chip)
    # The aft veto is last, including chipped paint, trim, welds and decal ink.
    floor = L['rough_floor'] if bare else blend(.56, L['rough_floor'], chip)
    stern = .893 if zone == 'bell' else .791 if zone in ('iron_weld', 'iron_edge', 'steel') else .701
    rough = op('MINIMUM', .97, op('MAXIMUM', rough, blend(floor, stern, aft)))
    return _ashfall_rgb(nt, col, (.57, .52, .50)), height, rough, metal


def for_ship(code):
    """Ashfall P3 for the six named production receivers. The A16 pilot stays isolated."""
    from functools import partial
    from pathlib import Path
    from types import SimpleNamespace
    if os.environ.get('R209_LOOK_VARIANT') or os.environ.get('R209_PAINT_VARIANT'):
        return None
    stem = Path(os.environ.get('R209_SHIP', '')).stem
    if (stem, code) not in (('corsair_A17', 'C15s_23'), ('corsair_A18', 'C13s_23'),
                            ('corsair_A19', 'C14s_23'), ('corsair_A20', 'C16s_23'),
                            ('corsair_KF1', 'corsair_KF1'), ('corsair_KB1CC', 'corsair_KB1CC')):
        return None
    profile = SimpleNamespace(**globals())
    profile.BEVEL_NORMAL = False
    profile.AO_FLOOR = .12
    profile.AUTHORED_EXTRAS = dict(rim=.006, rim_tint=.58, ao_light=.64, coat=0.)
    profile.engine_glow_nodes = _ashfall_glow
    profile.surface_layers = partial(_ashfall_layers, profile)

    def prepare():
        import paint_stack as ps
        rows = trim_sheet()  # Resets the size, palette, machinery and running lights.
        profile.LAYERS = dict(LAYERS, rough_floor=.50, bare_roughness=.50, edge_radius=.00164,
                              edge_gain=23., grain_scale=120., grain=.04)
        profile.ENGINE_GLOW = dict(ENGINE_GLOW, strength=1.15)
        # The custom surface hook takes only the tile set. Resolve the same projections
        # here, before the shared bake adds the running lamps and joins the mesh.
        hull, parts, _, _ = ps.split()
        profile.marks, _ = ps.place_decals(profile, hull, parts)
        scene = bpy.context.scene
        cuts = scene.get('r209_t_lines', ())
        paths = json.loads(scene.get('r209_t_paths', 'null')) or [None] * len(cuts)
        profile.cuts = list(zip(cuts, paths))
        return rows

    profile.trim_sheet = prepare
    return profile
