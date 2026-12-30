# The Eclipse (`deathless`) paint stack for ships built from a build sheet (issue 642). Written once for the faction's kit and
# used by every Eclipse sheet ship (E11 the flagship, E12 the ring cruiser, and the next; R218; RULEBOOK 0.9, R225: one home per
# fact). The machinery is shared and has no look (tools/blender/kits/shared/paint_stack.py); everything that looks like the
# Eclipse is here. The worked example it follows is the Hullbreaker stack (tools/blender/kits/hullbreakers/stack.py, issue 601).
#
# The method (ships.md section 0 item 2, R96 Q1, binding): procedural layers driven by masks baked from the ship's own geometry
# (ambient occlusion, edges), a trim sheet and decals. Colours are SAMPLED from the accepted concepts; the concept picture is
# never projected onto the ship. No downloaded asset: the trim sheet and the decal atlas are drawn by this file (own work
# dedicated CC0, written into the job's textures folder with their licence lines, RULEBOOK 5.13).
#
# The faction (docs/playbooks/factions.md, Eclipse): a black shade with a thin ring of violet fire at its edge. Dark
# violet-black plates, a thin corona along the rim of every shade plate (the sheet's corona strips), and a small bright core
# seen through gaps. No green on the hull and no light pooled in hollows, ribs or sockets.
# never flame: engines are an eclipse ring of pale light. Machine bodies in a system they made dark: clean machined plate,
# ancient, dulled, never rust.
#
# THE BATTLE LIFT (R227). The game multiplies an Eclipse hull's albedo by its battle lift (godot/render/look.gd READ deathless
# lift, 2.2: Ryan, "a bit darker for eclipse") so the dark ships keep their outline on the darkest sky. The lift lives in the game
# and is not baked in here, but it is so large for this faction that a colour taken straight from the concept reads lavender or
# grey in the game (the first lift pass "turned the Eclipse lavender", look.gd's note). So every colour below is the tone the
# ship must SHOW under the game's light at the lift, and lin() divides it by the light gain and by the lift, read from look.gd
# (its one home), never copied here. Unpainted, E11 and E12 rendered glowing white in the game (bake none plus the lift).
# Issue 2408 (ship exteriors Wave 1): the stack is now an authored look, so the game no longer applies the lift to its hulls and
# lin() divides by the light gain only; the lift is read for the legacy A4 recoat alone (GAME_LIFT below).
#
# Where each colour zone sits on a ship is the build sheet's decision (its materials shade, shade2, violet, mauve, lilac, gunv,
# steel, iron, dark; glow zones corona, ecore, lens: tools/blender/build_sheets/kit.py MATS); this file says what each is made of.
import os, sys, json, math
from functools import partial
import numpy as np
import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, '..', '..', '..', '..'))
SHARED = os.path.normpath(os.path.join(HERE, '..', 'shared'))
if SHARED not in sys.path: sys.path.insert(0, SHARED)
if os.path.dirname(SHARED) not in sys.path: sys.path.insert(0, os.path.dirname(SHARED))
from paint_colors import LIGHT_GAIN, battle_lift, lin, lin_raw
FACTION = 'deathless'


# Gatehouse r20 (issue 1423) is the faction finish. The old hulls keep their
# outlines, fittings and light locations. Only the surface machining and coat change.
GATEHOUSE_FINISH = dict(
    rim_ports=True,
    panel_cut_relief=1.65,
    grain_around=600,
    grain_along=120,
    brush=0.6,
    trace=0.2,
    trace_band=(0.56, 0.7),
    trace_relief=0.4,
    peen=(900, 0.16, 0.05),
    r20_lattice=True,
    edge_groove=(0.0015, 0.0055, 0.85, 0.45),
    corona=dict(base=0.75, arc=0.35, hot=0.6, breaks=(-0.2, -0.1), rim_mix=0.85),
    zones=dict(
        shade=dict(rough=0.38, metal=0.18),
        shade2=dict(rough=0.4, metal=0.3),
        violet=dict(rough=0.4, metal=0.3),
        mauve=dict(rough=0.3, metal=0.38),
        gunv=dict(patchwork=1.0, rough=0.38, metal=0.84, wear=0.35),
        bell=dict(base='shade', rough=0.42, metal=0.3, wear=0.2),
        steel=dict(wear=0.35, rough=0.38),
    ),
    extras=dict(coat=0.0),
    layers=dict(bare_roughness=0.42, wear=0.28, coat_roughness=0.15),
)


def _ship_finish():
    """Resolve the faction finish with any reviewed ship-specific overrides."""
    path = os.environ.get('R209_SHIP', '').strip()
    overrides = {}
    if path:
        try:
            with open(path, encoding='utf-8') as src:
                overrides = json.load(src).get('eclipse_finish') or {}
        except (OSError, ValueError):
            pass
    finish = {**GATEHOUSE_FINISH, **overrides}
    for key in ('extras', 'layers', 'corona'):
        finish[key] = {**GATEHOUSE_FINISH[key], **overrides.get(key, {})}
    zones = overrides.get('zones', {})
    finish['zones'] = {zone: {**GATEHOUSE_FINISH['zones'].get(zone, {}), **zones.get(zone, {})}
                       for zone in dict.fromkeys((*GATEHOUSE_FINISH['zones'], *zones))}
    return finish


SHIP_FINISH = _ship_finish()


battle_lift = partial(battle_lift, FACTION)
# Ship exteriors Wave 1 (issue 2408, plan contrib/opus/plans/ship_exteriors_plan.md Wave 1 step 3; R411 item 3, RULEBOOK 5.18):
# the Eclipse stack is an authored look. Its baked materials carry authored_look = 1, so godot/render/look.gd keeps their values
# and no longer multiplies them by the READ deathless row (lift 2.2, metal 0.7). The calibration moves into the bake: every
# colour below is still the tone the plate must SHOW, but lin() no longer divides it by the 2.2 lift, so the albedo itself is
# 2.2 times the old baked one and the hull shows exactly what PR 2316's brightness fix showed (Muse: recalibrate before the
# lift retires, so that fix is not undone). The READ row stays in look.gd for every installed Eclipse hull not yet rebaked.
# GAME_LIFT is that row's lift: the legacy A4 recoat (bake_existing_atlas) writes images into hulls that are NOT authored, so
# the game still lifts them, and its colours keep dividing by it (legacy_panel_colour below swaps them in).
AUTHORED_LOOK = True
CONTRAST_PILOT = dict(
    armour=('shade', 'shade2', 'violet', 'mauve', 'lilac'),
    part_armour=('shade', 'shade2', 'violet', 'mauve', 'lilac'),
    recess=('dark', 'bell', 'gunv', 'iron'),
    shadow=.35,
    # Gentle neutral prow-to-stern value support for the opt-in contrast pilot.
    steps=((-.24, -.10), (.12, .26)),
    gains=(.80, 1.02, 1.24),
    # Monolith slab finish: high slab value & sheen contrast, sharp hairline relief, tight cool violet-metal bevels.
    plate_val=.60,
    module_val=.22,
    plate_rough=.18,
    plate_metal=.06,
    metal_bounds={z: (.15, .35) for z in ('shade', 'shade2', 'violet', 'mauve', 'lilac')},
    seam_relief_boost=1.65,
    seam_dark_boost=1.04,
    seam_rough_add=.20,
    seam_lip_glint=.22,
    seam_lip_rough=.10,
    seam_lip_height=.16,
    wear_boost=1.45,
    edge_glint=.50,
    macro_edge_radius=.0028,
    macro_edge_gain=22.0,
    grime_boost=1.0,
    ao_boost=1.18,
    recess_rough_add=.18,
)
GAME_LIFT = battle_lift()
LIFT = 1.0 if AUTHORED_LOOK else GAME_LIFT
# The game material values the READ row used to set, written into the authored materials' glTF extras (look.gd reads rim,
# rim_tint and ao_light from them on an authored surface). The dark Eclipse keeps its outline on the darkest sky through this
# rim (R227); without it the authored default (0.08, 0.15) would drop the outline.
# shared/paint_stack.py copies them onto the hull and parts materials where it sets authored_look.
# Keep the outline lift, but do not tint exposed band edges with the light colour.
AUTHORED_EXTRAS = dict(rim=.40, rim_tint=0.0, ao_light=.40)
# Baked coat wins over the game's faction clearcoat on authored exports.
AUTHORED_EXTRAS.update(SHIP_FINISH.get('extras', {}))

# ------------------------------------------------------------------------------------------------------------ concept colours
# Sampled from the accepted concepts contrib/muse/design/concept_round8c_2026_11/deathless_E11_beauty.jpg (box x 40 to 1900,
# y 40 to 1180) and deathless_E12_beauty.jpg (box x 180 to 1960, y 60 to 1000): k-means of the plate pixels (luminance 14 to 200)
# and dark pixels (6 to 30). sample_concept() ignores the old glow. Only the plates are sampled from the concept. sRGB, as lit.
#   E12 plates (dark to light): (12,15,25) 29%, (25,24,38) 21%, (43,36,60) 17%, (61,51,82) 14%, (84,76,108) 9%, (115,107,137) 6%
#   E11 plates: (22,17,22) 24%, (42,32,40) 18%, (64,51,61) 13%, (93,76,87) 11%, (124,103,115) 12%, (154,136,143) 11%, (188,172,177) 9%
# The hue is the concepts' (violet: blue over red over green; E11's mauve plates a redder violet), the lightness is set by the
# faction sheet, not by the pictures' lighting: E11's lit plates at 124 to 188 are the lavender grey Ryan ruled out, so every
# tone here sits in the concepts' lower half (E12's 12 to 84, E11's 22 to 93), scaled to read dark violet-black under the lift.
# (low tone, lit tone): the tone the plate should SHOW in the game at the battle camera, face-on to the key light.
# Pass 2 (Ryan, Nov 13 2026 11:06 CST, on E11_paint_full.jpg: "Not a ton of details elsewhere, it looks like grainy paint almost.
# Everything kind of blends together"): separation by value steps between plates and plate families, not by noise. Near-black
# heat-shield plates, a deep violet, a lighter dusk violet, a few cool dark gunmetal plates (factions.md "Colours" lists only the
# violet-black plates, so no bronze: the gunmetal is the plates' own metal, kept cool and dark), and brighter worn edges.
CONCEPT = dict(
    shade=((7, 6, 11), (18, 15, 26)),           # near-black heat-shield plate (E12's darkest plates 12,15,25, held down)
    shade2=((10, 8, 16), (23, 17, 34)),        # deep violet plate (E12 25,24,38 to 43,36,60)
    violet=((16, 11, 26), (40, 29, 62)),        # dusk violet plate, the lighter step (E12 43,36,60 and 61,51,82)
    mauve=((16, 11, 19), (38, 28, 44)),         # dusty mauve plate (E11 42,32,40 and 64,51,61, darkened: E11's redder violet)
    lilac=((24, 20, 30), (58, 49, 68)),         # weathered pale plate (E11 64,51,61 and 93,76,87 held well down: never lavender)
    gunmetal=((16, 16, 21), (38, 38, 47)),      # a few cool dark gunmetal plates, the plates' own metal (small share)
    gunv=((14, 12, 18), (36, 32, 44)),          # violet gunmetal: frames, rails, collars, the machines
    steel=((18, 16, 22), (44, 40, 52)),         # machinery metal (the gun cores, the core cage hubs)
    iron=((11, 9, 14), (26, 22, 32)),           # the sheet's flush fasteners on the plates
    bare=((76, 68, 92), (124, 112, 144)),      # worn edges on rims and plate lips: the machined metal under the dark coat
    grime=((5, 4, 7), (10, 8, 12)),             # the dark of seams and deep recesses (the concepts' darkest 3,7,10 to 17,12,17)
    sglass=((5, 3, 10), (15, 9, 24)),          # smoked violet glass in backed, recessed port bezels
    etrim=((24, 20, 34), (62, 54, 84)),        # sculpted satin dark-violet metallic trim alloy (bevel rails, collars, mullions)
    eobs=((9, 7, 16), (24, 18, 38)),           # faceted obsidian-violet crown armor (ridges, brow hoods, crest monoliths)
)
# AgX and the warm key take colour out of dark tones: the first preview (sandbox, game light, lift 2.2) showed the shade plates
# as a neutral grey-violet (median hull pixel at the beauty camera saturation 0.22 against the E12 concept's 0.57). So the albedo
# carries the hue a little stronger than the tone it must show: its distance from its own grey is scaled by SAT.
SAT = 2.6


_legacy_lin = partial(lin, lift=GAME_LIFT, saturation=SAT)
lin = partial(lin, lift=LIFT, saturation=SAT)


def pair(k):
    lo, hi = CONCEPT[k]; return lin(lo), lin(hi)


# ------------------------------------------------------------------------------------------------------------ the layers
SCALE = 1.0          # every size below is in ship lengths (the recipe's frame: the ship is 1.0 long)
LAYERS = dict(
    ao_short=.004, ao_long=.025, edge_radius=.0014, edge_gain=24.0,
    # Clean plate faces get their value from the zone, panel breaks and real
    # light. The bake still exports occlusion separately in ORM.
    side_dark=0.0, grain_scale=260.0, mottle_scale=40.0, grain=0.0, mottle_range=0.0,
    rough=.36, metal=.22, wear=0.0, grime=0.0, ao_dark=0.0, parts_ao_dark=0.0, red_tone=0.0,
    rough_floor=.25, bare_roughness=.22, rough_grain=0.0,
    scuff_roughness=.24,
    cavity_pow=1.6, wear_lo=.16, wear_hi=.38,
    scuff=0.0, scuff_size=.050,
    rivets=0,                                                        # counterbores are part of the mesh
    trim_size=dict(), trim_aspect=dict(),
    streak_scale=4.0, streak_stretch=60.0, rust_blot=26.0,                # no rust on the Eclipse (every zone's rust is 0)
    grime_z=(-.12, -.04), soot_x=(-.50, -.30), soot_aft=.10,              # a little grime low and toward the engines; no soot (no flame)
    wear_scale=40.0, wear_patch=3.0, bump_distance=.0008, bump_strength=.50, panel_relief=1.20,
    # issue 783 (Ryan, Nov 15 2026 07:02 CST, R256: "let's make sure that the paint actually is even on each side, it's not
    # consistent now"): the paint mirrors across the centre line. Every pattern reads the ship's position folded to the port side
    # (x, |y|, z), the starboard marks
    # are the port marks mirrored and the top mark sits on the centre line; the corona line's arcs and breaks mirror too. The
    # engine rings keep their own pattern each (item 4 below): an engine is not a port and starboard pair of plates.
    mirror=True, parts_patchwork=1.0,
)
# pass 2: the shade plates, the body behind them and the machinery differ in finish, not only colour: the shades a matte heat
# shield, the body a satin metal, the machines (guns, engines, saddles, rails) a brighter worked metal.
# Wave 1 step 1 (issue 2408, the two-sided PBR split; plan starting target "satin violet composite 0.15 to 0.35 with dark metal
# bus channels"): every zone used to sit near the 0.4 middle (and the game cut it by READ metal 0.7). Now the coated plates are
# genuinely not metal (a satin composite, 0.15 to 0.32) and the machinery, rails and fasteners, the dark bus channels the plates
# are hung on, are genuinely metal (0.86 to 0.92). Bare worn edges reach about 0.9 and over through the shared wear layer
# (metal + wear x (1 - metal)). These are final values: an authored surface skips the READ metal factor.
ZONES = dict(
    shade=dict(rust=0, patchwork=1.0, rough=.37, metal=.15),
    shade2=dict(rust=0, patchwork=1.0, rough=.32, metal=.20),
    violet=dict(rust=0, patchwork=.9, rough=.29, metal=.32),
    mauve=dict(rust=0, patchwork=.7, rough=.31, metal=.28),
    lilac=dict(rust=0, patchwork=.6, rough=.34, metal=.24),
    gunv=dict(rust=0, patchwork=.58, metal=.88, rough=.27),
    steel=dict(rust=0, patchwork=.44, metal=.92, rough=.23, wear=1.40, scuff=.08, handling_wear=.55),
    iron=dict(rust=0, metal=.86, rough=.30, rivets=0, scuff=.05, handling_wear=.40),
    dark=dict(rust=0, grime=.2, wear=.10, scuff=.05, rivets=0, metal=.05, rough=.92),
    bell=dict(base='gunv', rust=0, metal=.18, rough=.59, wear=.6, grime=.7),     # engine bells and housings stay matte (a coat)
    sglass=dict(rust=0, patchwork=0, metal=0, rough=.33, wear=0, grime=0, scuff=0, rivets=0),
    # FS-deathless (issue 2916 run 3, Ryan Dec 5 2026 01:52 UTC "Build those three"): the smoked glass set in the arcs' lower
    # band (identity.py glass_band): near black violet, very smooth and not metal, so it reads as dark glass by its sharp
    # reflection of the key light, never by a painted tone
    esmoke=dict(rust=0, grime=.05, wear=.05, scuff=.03, rivets=0, patchwork=0, metal=.04, rough=.07),
    # Issue 2916 R2 sculptural 3D trim zones (identity.py): satin dark-violet metallic bevel alloy and faceted obsidian-violet crown armor.
    etrim=dict(rust=0, grime=.18, wear=1.35, scuff=.05, handling_wear=.40, patchwork=.25, metal=.90, rough=.21),
    eobs=dict(rust=0, grime=.25, wear=.85, scuff=.04, patchwork=.35, metal=.40, rough=.22),
)
# The satin coat from the reviewed E15 r20 bake.
FRAME_COAT_LAYERS = dict(
    side_dark=.18, grain=.015, mottle_range=.05, wear=1.25, grime=.50, ao_dark=.78, parts_ao_dark=.70,
    rough_floor=.30, rough_grain=.10, coat_roughness=.15, cavity_roughness=.20, recess_streaks=1.25,
    patch_big=(.090, .060, .050), patch_small=(.040, .026, .022), patch_over=(.110, .070, .060), patch_over_share=.06,
    patch_region=3.0, patch_seam=.0020, seam_dark=.95, scuff=.08, rivet_pitch=.016, rivet_band=(.0015, .0045),
)
FRAME_COAT_ZONES = dict(
    shade=dict(rust=0, grime=.50, patchwork=1.0, rough=.49, metal=.15),
    shade2=dict(rust=0, grime=.55, patchwork=1.0, rough=.43, metal=.20),
    violet=dict(rust=0, grime=.50, patchwork=.9, rough=.35, metal=.32),
    mauve=dict(rust=0, grime=.50, patchwork=.7, rough=.37, metal=.28),
    lilac=dict(rust=0, grime=.60, patchwork=.6, rough=.40, metal=.24),
    gunv=dict(rust=0, metal=.88, rough=.27, wear=1.42, handling_wear=.45),
    steel=dict(rust=0, metal=.92, rough=.23, wear=1.40, handling_wear=.55),
)
LAYERS.update(FRAME_COAT_LAYERS)
ZONES.update({k: dict(z) for k, z in FRAME_COAT_ZONES.items()})
LAYERS.update(SHIP_FINISH['layers'])
CONTRAST_PILOT.update(SHIP_FINISH.get('contrast', {}))
_BASE = dict(shade='shade', shade2='shade2', violet='violet', mauve='mauve', lilac='lilac', gunv='gunv', steel='steel', iron='iron',
             dark='grime', bell='gunv', sglass='sglass', esmoke='grime', etrim='etrim', eobs='eobs')
# Apply the Gatehouse zone values and any ship-specific adjustments.
for _k, _o in SHIP_FINISH.get('zones', {}).items():
    ZONES[_k] = {**ZONES[_k], **_o}
    # issue 1423 run 17: a zone override may name another concept colour (E15's bells take the near-black shade, not gunv)
    if 'base' in _o:
        _BASE[_k] = _o['base']
for _k, _z in ZONES.items():
    _z['lo'], _z['hi'] = pair(_BASE[_k])
FALLBACK = 'shade'
MODULE_TONES = dict(body=1.0, shaded=.96, machinery=.98)
HULL_FAMILIES = ('body', 'shaded')
PART_FAMILIES = dict(engine='machinery', thruster='machinery', gun='machinery')
SURFACE_DUTIES = dict(shade='panel', shade2='panel', violet='panel', mauve='band', lilac='band',
                      gunv='machinery', steel='edge', iron='edge', dark='recess', bell='machinery', sglass='recess', esmoke='recess',
                      etrim='edge', eobs='band')
ZONE_BY_KIND = {('engine', 'gunv'): 'bell', ('engine', 'shade'): 'bell', ('engine', 'shade2'): 'bell'}
BARE = lin(CONCEPT['bare'][1])
GRIME = lin(CONCEPT['grime'][0])
RUST = RUST_DARK = GRIME          # read by the shared rust layer only where a zone has rust, and no Eclipse zone has
LEGACY_FINISH_ZONE = 'violet'
LEGACY_ALBEDO_BLEND = .76
# The A4 relief is much stronger than the sheet's. Soften its fine ridges
# while keeping the seam shapes and giving clean faces a lower satin sheen.
LEGACY_COAT = dict(rough=.24, metal=.46, wear=1.45, handling_wear=.40, normal_strength=.76)


def legacy_paint_mesh(obj):
    """The damage overlays can share UVs with the intact hull."""
    return obj.get('kind') not in ('breach_skin', 'ram_skin')


def legacy_panel_colour(c, colour):
    """Pull ordinary violet faces towards one base while keeping dark joints and brighter livery bands."""
    from paint_stack import node, math_, mixc, ramp

    # issue 2408: an A4 recoat is not an authored surface, so the game still lifts it by GAME_LIFT; its wear and grime tones
    # divide by that lift, as before the authored look. Only bake_existing_atlas calls this (one legacy ship per process).
    global BARE, GRIME, RUST, RUST_DARK
    BARE = _legacy_lin(CONCEPT['bare'][1])
    GRIME = RUST = RUST_DARK = _legacy_lin(CONCEPT['grime'][0])
    nt = c.nt
    luma = node(nt, 'ShaderNodeRGBToBW')
    nt.links.new(colour, luma.inputs[0])
    value = luma.outputs[0]
    above_joints = ramp(nt, value, .004, .010)
    below_bands = ramp(nt, value, .033, .016)
    weight = math_(nt, 'MULTIPLY', above_joints, below_bands)
    return mixc(nt, colour, lin_raw((27, 20, 34)), math_(nt, 'MULTIPLY', weight, .66))


def for_ship(code):
    """Apply the resolved finish to the seven Wave 4 combat outputs, including their fitted variants."""
    from pathlib import Path
    from types import SimpleNamespace
    if os.environ.get('R209_LOOK_VARIANT') or os.environ.get('R209_PAINT_VARIANT'):
        return None
    stem = Path(os.environ.get('R209_SHIP', '')).stem
    if (stem, code) not in (('deathless_E11', 'D22_23'), ('deathless_E12', 'D21_23'),
                            ('deathless_E12_turreted', 'd_harvester_t'), ('deathless_E13', 'D9_23'),
                            ('deathless_E13_sentinel', 'd_scythe_s'), ('deathless_E14', 'D20_23'),
                            ('deathless_E14_guard', 'd_jackal_h')):
        return None
    # Apply after Gatehouse, leaving the explicit corona controls and frame lattice intact.
    layers = dict(LAYERS, rough_floor=102 / 255, bare_roughness=158 / 255, rough_grain=.018,
                  coat_roughness=.028, cavity_roughness=.060, scuff=.045, wear=.20)
    zones = {name: dict(z) for name, z in ZONES.items()}
    for name, (rough, metal) in {
        'shade': (.64, .29), 'shade2': (.66, .29), 'violet': (.62, .29), 'mauve': (.64, .29),
        'lilac': (.66, .29), 'eobs': (.68, .29), 'gunv': (.70, .24), 'bell': (.74, .22),
        'dark': (.72, .05), 'steel': (.68, .92), 'iron': (.68, .86), 'etrim': (.68, .90),
        'sglass': (.42, .0), 'esmoke': (.42, .04),
    }.items():
        z = zones[name]
        z.update(rough=rough, metal=metal, wear=min(z.get('wear', .20), .20))
        if 'scuff' in z:
            z['scuff'] = min(z['scuff'], .045)
    extras = dict(rim=.018, rim_tint=.86, ao_light=.74, coat=0.)
    return SimpleNamespace(**{**globals(), 'LAYERS': layers, 'ZONES': zones, 'AO_FLOOR': 87 / 255,
                              'AUTHORED_EXTRAS': extras,
                              'BASE_COLOR_FACTOR': {'hull': (0.189, 0.128, 0.258), 'parts': (0.207, 0.154, 0.285)}})


def frame_finish(c, col, amount, finish):
    """Issue 1423 run 11 (E15): the finish follows each part's own frame, not world X. The skin carries
    ps_frame = (distance along the part, distance around it, 1) in ship lengths. A fine brushed grain runs
    along each part's length (streaks across the around direction only), so a canted hoop is brushed round its own arc and the
    spine and blades along theirs. The seams and the broad bands are the sheet's own cut geometry; no lattice is painted.
    Returns (colour, seam, has, relief). Has is 1 where the skin carries ps_frame and 0 elsewhere."""
    from paint_stack import node, math_, mulc, mixc, ramp
    nt = c.nt
    # issue 1423 run 15: a zone may change the finish (recipe json "zone_finish": {"gunv": {...}}): E15's hoop crown (gunv) takes
    # no etched hairlines, since any run of parallel lines round its crown reads as rings (Neon, runs 12 and 13)
    finish = {**finish, **finish.get('zone_finish', {}).get(getattr(c, 'zone', None), {})}
    attr = node(nt, 'ShaderNodeAttribute', attribute_type='GEOMETRY', attribute_name='ps_frame')
    f = node(nt, 'ShaderNodeSeparateXYZ'); nt.links.new(attr.outputs['Vector'], f.inputs[0])
    along, around, has = f.outputs[0], f.outputs[1], f.outputs[2]
    v = node(nt, 'ShaderNodeCombineXYZ')
    nt.links.new(math_(nt, 'MULTIPLY', along, finish.get('grain_along', 14.0)), v.inputs[0])
    nt.links.new(math_(nt, 'MULTIPLY', around, finish.get('grain_around', 260.0)), v.inputs[1])
    n = node(nt, 'ShaderNodeTexNoise'); n.inputs['Scale'].default_value = 1.0; n.inputs['Detail'].default_value = 3.0
    n.inputs['Roughness'].default_value = .55; nt.links.new(v.outputs[0], n.inputs['Vector'])
    # noise sits mostly near its middle: stretch it so the brushing reads as clear light and dark streaks
    brush = math_(nt, 'SUBTRACT', ramp(nt, n.outputs['Fac'], .36, .64), .5)
    col = mulc(nt, col, math_(nt, 'ADD', 1, math_(nt, 'MULTIPLY', brush, amount * finish.get('brush', 1.1))))
    # the deeper honing traces of the brushing: a thin share of the streaks, cut a hair into the plate
    lo, hi = finish.get('trace_band', (.62, .74))
    seam = math_(nt, 'MULTIPLY', ramp(nt, n.outputs['Fac'], lo, hi), amount * finish.get('trace', .45), clamp=True)
    # thin etched hairlines running the part's length (constant distance around it), two offset pitches so they never
    # space evenly; they never cross the part, so no lattice forms with the sheet's cut seams
    hair = finish.get('hairline')
    # issue 1423 run 13: the traces keep their colour but carry only trace_relief of their depth into the normal (1 when unset),
    # so a smooth crown never bakes the brushing as concentric grooves under the key light
    relief = math_(nt, 'MULTIPLY', seam, finish.get('trace_relief', 1.0))
    if hair:
        from paint_stack import surface_line
        pitch, width = hair
        d1, h1 = surface_line(c, around, pitch, width, phase=.21)
        d2, h2 = surface_line(c, around, pitch * 1.618, width * .8, phase=.67)
        lines = math_(nt, 'MAXIMUM', h1, h2)
        cut = finish.get('hairline_cut')
        if cut:
            # issue 1423 run 16 (Neon on pc-out-1423r15: the colour-only lines read as painted pinstripes and woodgrain at cam 26;
            # one-model rule): each etched line is a real V groove cut into the plate. Its depth falls straight from the line's
            # centre to its lips (vee), so the normal bake gives it a lit wall and a shaded wall and the light draws the line.
            # Only a thin floor at the very bottom of the cut darkens (floor: its share of the half width; tone: how much), the
            # grime and shadow a real cut holds, never a painted stripe.
            # The cut is narrower than the old painted line (width: its half width in ship lengths): a fine engraving.
            # Its lips carry a hair of burnished bare metal (lip), the bright burr a cutter leaves, so the line reads as a cut
            # edge catching light beside its shadowed floor, not as a dark stripe laid on the plate.
            cw = cut.get('width', width)
            d = math_(nt, 'MINIMUM', d1, math_(nt, 'MULTIPLY', d2, 1 / .8))
            lines = math_(nt, 'SUBTRACT', 1, math_(nt, 'DIVIDE', d, cw), clamp=True)
            cut_floor = ramp(nt, lines, 1 - cut.get('floor', .35), 1.0)
            cut_lip = math_(nt, 'MULTIPLY', ramp(nt, d, cw * .55, cw), math_(nt, 'SUBTRACT', 1, ramp(nt, d, cw, cw * 1.7)))
        brk = finish.get('hairline_break')
        if brk:
            # Run 12 (Neon on pc-out-1423r11: the unbroken hairlines baked as concentric "vinyl" fluting on the hoop crown and
            # pinstripes down the blades): each etched line runs in short dashes that start and stop along the part, each line
            # on its own pattern (the noise also reads the distance around), so no run of parallel grooves forms.
            scale, lo, hi = brk
            bv = node(nt, 'ShaderNodeCombineXYZ')
            nt.links.new(math_(nt, 'MULTIPLY', along, scale), bv.inputs[0])
            nt.links.new(math_(nt, 'MULTIPLY', around, 1.0 / max(pitch, 1e-4)), bv.inputs[1])
            bn = node(nt, 'ShaderNodeTexNoise'); bn.inputs['Scale'].default_value = 1.0; bn.inputs['Detail'].default_value = 1.0
            nt.links.new(bv.outputs[0], bn.inputs['Vector'])
            brk_fac = ramp(nt, bn.outputs['Fac'], lo, hi)
            lines = math_(nt, 'MULTIPLY', lines, brk_fac)
        lines = math_(nt, 'MULTIPLY', lines, amount, clamp=True)
        tone = finish.get('hairline_tone')
        if cut:
            # the breaks (hairline_break) and the finish amount fade the floor and lip with the cut
            fade = math_(nt, 'MULTIPLY', brk_fac, amount, clamp=True) if brk else amount
            col = mulc(nt, col, math_(nt, 'SUBTRACT', 1, math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', cut_floor, fade), cut.get('tone', .4))))
            col = mixc(nt, col, BARE, math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', cut_lip, fade), cut.get('lip', 0.0)))
            relief = math_(nt, 'MAXIMUM', relief, math_(nt, 'MULTIPLY', lines, cut.get('relief', .6)))
            lines = math_(nt, 'MULTIPLY', lines, 0.0)
        elif tone is not None:
            # issue 1423 run 15: the etched lines run unbroken along the part as a quiet value step in the colour alone (tone:
            # how much darker the line's floor is), never through the seam channel, so they neither go black (the seam's
            # darkening) nor change the roughness or relief that drew rings in the crown's highlight. They follow each part's
            # own length (R540 Eclipse language, thin etched lines) and replace the broken dashes Neon called black ticks.
            col = mulc(nt, col, math_(nt, 'SUBTRACT', 1, math_(nt, 'MULTIPLY', lines, tone)))
            lines = math_(nt, 'MULTIPLY', lines, 0.0)
        seam = math_(nt, 'MAXIMUM', seam, lines)
        # the etched lines are colour and only a share of the relief (hairline_relief, 1 when unset), so the crown's light
        # never catches a stack of grooves
        relief = math_(nt, 'MAXIMUM', relief, math_(nt, 'MULTIPLY', lines, finish.get('hairline_relief', 1.0)))
    eg = finish.get('edge_groove')
    if eg:
        # issue 1423 run 16: a machined border groove inset from every crease of the plate (its edges, the bevel shoulders, the
        # crisp blade edges), the line a cutter leaves where a machined face is framed. It follows the part's own structure, so
        # its value comes from the shape, never from evenly spaced stripes laid across the plate. near, far: the groove's inner
        # and outer offset from the crease in ship lengths (read from the geometry by two bevel samples); tone: how much darker
        # its floor; depth: its share of the relief (a real cut in the normal).
        near, far, etone, edepth = eg
        band = math_(nt, 'SUBTRACT', c.bevel_edge(far, 30.0), c.bevel_edge(near, 30.0), clamp=True)
        band = math_(nt, 'MULTIPLY', band, amount, clamp=True)
        col = mulc(nt, col, math_(nt, 'SUBTRACT', 1, math_(nt, 'MULTIPLY', band, etone)))
        relief = math_(nt, 'MAXIMUM', relief, math_(nt, 'MULTIPLY', band, edepth))
    peen = finish.get('peen')
    if peen:
        # issue 1423 run 13: a fine even peened texture, the same scale along and around the part, so the detail floor's relief and
        # colour contrast come from a satin machined surface with no direction (it never lines up into rings on a curved crown)
        scale, tone, depth = peen
        pv = node(nt, 'ShaderNodeCombineXYZ')
        nt.links.new(math_(nt, 'MULTIPLY', along, scale), pv.inputs[0])
        nt.links.new(math_(nt, 'MULTIPLY', around, scale), pv.inputs[1])
        pn = node(nt, 'ShaderNodeTexNoise'); pn.inputs['Scale'].default_value = 1.0; pn.inputs['Detail'].default_value = 2.0
        pn.inputs['Roughness'].default_value = .5; nt.links.new(pv.outputs[0], pn.inputs['Vector'])
        dots = ramp(nt, pn.outputs['Fac'], .38, .62)
        col = mulc(nt, col, math_(nt, 'ADD', 1, math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', dots, .5), amount * tone)))
        relief = math_(nt, 'ADD', relief, math_(nt, 'MULTIPLY', dots, amount * depth), clamp=True)
    return col, seam, has, relief


def panel_nodes(c, col, amount, families=None, cells=None):
    """Follow the part frame and the relief cut into its skin, never a projected register."""
    from paint_stack import math_, mixc, node
    nt = c.nt
    keep_lattice = SHIP_FINISH.get('r20_lattice')
    if keep_lattice:
        lattice_col, lattice_seam = _lattice(c, col, amount, cells)
    own_col, own_seam, has, own_relief = frame_finish(c, col, amount, SHIP_FINISH)
    if SHIP_FINISH.get('panel_cut_relief'):
        cut = node(nt, 'ShaderNodeAttribute', attribute_type='GEOMETRY', attribute_name='ps_panel_cut')
        machined = math_(nt, 'MULTIPLY', cut.outputs['Fac'], amount * SHIP_FINISH['panel_cut_relief'])
        own_relief = math_(nt, 'MAXIMUM', own_relief, machined)
    if keep_lattice:
        # Gatehouse r20 fallback on unframed pieces (where ps_frame z == 0).
        rest = math_(nt, 'MULTIPLY', lattice_seam, math_(nt, 'SUBTRACT', 1, has))
        seam = math_(nt, 'ADD', rest, math_(nt, 'MULTIPLY', own_seam, has))
        c.seam_normal = math_(nt, 'ADD', rest, math_(nt, 'MULTIPLY', own_relief, has))
        return mixc(nt, lattice_col, own_col, has), seam
    c.seam_normal = math_(nt, 'MULTIPLY', own_relief, has)
    return mixc(nt, col, own_col, has), math_(nt, 'MULTIPLY', own_seam, has)


def _lattice(c, col, amount, cells=None):
    """Gatehouse r20 ship-frame fallback for unframed pieces."""
    from paint_stack import math_, mulc, surface_line
    nt = c.nt
    pitch = cells[0][0] * 2.5 if cells else .082
    _, cut = surface_line(c, c.x, pitch, HAIRLINE['width'], axis=0, phase=.5)
    _, front = surface_line(c, c.x, pitch, HAIRLINE['width'] * .8, axis=0, phase=.6)
    _, rear = surface_line(c, c.x, pitch, HAIRLINE['width'] * .8, axis=0, phase=.4)
    fine = math_(nt, 'MAXIMUM', front, rear)
    seam = math_(nt, 'MAXIMUM', cut, math_(nt, 'MULTIPLY', fine, HAIRLINE['depth']))
    # Fine honing marks repeat in the direction of the etches. Each polished
    # trace has a darker return beside it, so the finish gains local detail
    # without broad paint bands, a new hue, or a raised edge in the height map.
    _, burnish = surface_line(c, c.x, .014, .0028, axis=0, phase=.55)
    _, dull = surface_line(c, c.x, .014, .0028, axis=0, phase=.26)
    sheen = math_(nt, 'SUBTRACT', burnish, math_(nt, 'MULTIPLY', dull, .68))
    col = mulc(nt, col, math_(nt, 'ADD', 1, math_(nt, 'MULTIPLY', sheen, amount * 1.25)))
    c.plate_rand = math_(nt, 'MULTIPLY', math_(nt, 'PINGPONG', math_(nt, 'DIVIDE', c.x, pitch), 1.0), .6)
    return col, math_(nt, 'MULTIPLY', seam, amount, clamp=True)


HAIRLINE = dict(width=.00165, depth=.74)


# ------------------------------------------------------------------------------------------------------------ the light
# Every light shares one emission map (shared/paint_stack.bake_engine_glow, the export's
# CODE_glow surface and CODE_glow_emission.jpg): the engine rings, the corona line on every shade rim, the corona strip lights,
# the gun shades' rims, the core and the arc emitter's lens. A flat emissive colour read as neon paint (Ryan, Nov 13 11:06 CST:
# "that green looks so plain and stark, just like neon paint"), so each kind of light is drawn on the map:
#   the corona line (round 3, R243): the faint ring of a real eclipse. Thin at rest: brightest along the middle of the strip and
#     falling softly to its edges and sides (into the plate edge, never a hard band), and the bright core of it widens only in the
#     brighter arcs. Its brightness varies along its length (brighter arcs, dimmer stretches, a few short breaks where plates
#     overlap); violet even at the brightest arcs, deeper violet where dim. R243: the soft profile and extra brightness
#     keep the same thin strip readable at camera 170; brighter arcs cross the game's glow threshold.
#   the core and the lens: violet with a slightly lighter centre, never a white blob (PR 643, issue 1422 run 2).
#   the engine ring: as below.
# Only the hull's corona trim material is marked hull_surface (GLOW_HULL). Engine rings, core and lens use an unmarked
# material sharing the map, so every part surface still participates in breach clearance.
GLOW = ('corona', 'ecore', 'lens')
GLOW_STRENGTH = dict(corona=1.05, ecore=1.35, lens=1.25)     # only for a glow surface the map does not hold (none on E11, E12)
GLOW_HULL = ('corona',)
# Issue 4404: the micro material slot of every zone, as micro_libs.json maps it (tools/recipe/make_micro_libs.py). None is a
# light. Only an "atlas": 2 ship reads this.
MICRO_BY_ZONE = {zone: slot for slot, zones in {
    0: 'shade shade2 sglass esmoke',  # polished obsidian
    1: 'gunv steel iron etrim',  # satin black alloy
    2: 'violet mauve lilac',  # violet inlay
    3: 'dark bell eobs',  # matte recess
    None: 'corona ecore lens',  # lights
}.items() for zone in zones.split()}
CORONA = dict(base=1.0, arc=1.1, arc_scale=9.0, arc_band=(.48, .78), breaks_scale=26.0, breaks=(.20, .25), rest_width=.75,
              arc_width=.50, hot=1.25)
# Gatehouse r20 holds the corona to a thin violet line instead of a bright white stripe.
CORONA.update(SHIP_FINISH.get('corona', {}))
CORE = dict(edge=.9, falloff=2.0, hot_radius=.18)


def faction_look():
    p = os.path.join(REPO, 'godot', 'fx', 'faction_looks.json')
    with open(p, encoding='utf-8') as src:
        d = json.load(src)
    return d.get(FACTION) or d.get('factions', {}).get(FACTION)


def death_fire(f):
    """R546 (issue 2886): the death block no longer carries fire and fire_mid; damage_glow is the one shared core hue.
    fire_mid is damage_glow; fire is damage_glow lifted toward white, matching the old hot colour."""
    glow = f['damage_glow']
    return tuple(c + .55 * (1 - c) for c in glow), tuple(glow)


def core_hot_colour(f):
    # A small step toward the damage glow lifts the centre without washing out the rim violet.
    return tuple(rim + .25 * (glow - rim) for rim, glow in zip(f['death']['rim'], f['damage_glow']))


def glow_material(zone, hull=False):
    m = bpy.data.materials.new(f'p3_{zone}_hull' if hull else f'p3_{zone}'); m.use_nodes = True
    b = m.node_tree.nodes['Principled BSDF']
    # Fallback for a surface not on the emission map. Faction colours are already linear RGB.
    col = faction_look()['death']['rim']
    b.inputs['Base Color'].default_value = (col[0] * .05, col[1] * .05, col[2] * .05, 1); b.inputs['Roughness'].default_value = .6
    b.inputs['Emission Color'].default_value = (*col, 1); b.inputs['Emission Strength'].default_value = GLOW_STRENGTH.get(zone, 1.0)
    m['ps_glow'] = 1; m['rim_soft'] = 1
    if hull: m['hull_surface'] = 1
    return m


def glow_vertex(o):
    """the per-vertex inputs of a light that is not an engine ring (shared bake_engine_glow calls this): colour attribute ps_glow
    R the place across a corona strip (0 and 1 its two edges, 0.5 its middle), G the light's own random, B the distance from a
    core's centre over its radius; float attribute ps_kind 1 a corona line, 2 the core or the lens, 3 a faceted reactor.
    The reactor uses R for seam heat: cool face centres, hot face boundaries (R289). The sheet's rim strips
    (kit.strip) are four vertices per station: the base edges and the top edges, left, right, right, left."""
    me = o.data; z = me.materials[0].name if me.materials else ''
    # Both attributes are made first and only then looked up again by name and written in one call each. Adding an attribute
    # reallocates the mesh's attribute storage, so a handle taken before it (the first fix of pass 2 wrote ps_glow through one)
    # points at freed memory: Blender 5.3 survived it, Blender 4.5 on Ryan's PC crashed later in the bake
    # (EXCEPTION_ACCESS_VIOLATION in tbbmalloc or ucrtbase, issue 642, E11_E12_PAINT_642 and 642b).
    if me.color_attributes.get('ps_glow') is None: me.color_attributes.new('ps_glow', 'FLOAT_COLOR', 'POINT')
    if me.attributes.get('ps_kind') is None: me.attributes.new('ps_kind', 'FLOAT', 'POINT')
    rnd = (sum(ord(c) for c in o.name) * 0.61803) % 1.0
    W = [o.matrix_world @ v.co for v in me.vertices]
    n = len(W); col = np.zeros((n, 4), np.float32); col[:, 1] = rnd
    if z == 'corona':
        strip = o.get('role') == 'hull' and n % 4 == 0 and n >= 8
        col[:, 0] = np.tile(np.array((0.0, 1.0, 1.0, 0.0), np.float32), n // 4 + 1)[:n] if strip else 0.5
        # issue 1423 run 13: B is the share of the corona light a line gives up (1 - the object's corona_gain, 0 when unset), so a
        # sheet can dim one line (E15's hoop rims) without dimming the engine exit rings that share the ship's settings
        col[:, 2] = min(1.0, max(0.0, 1.0 - float(o.get('corona_gain', 1.0))))
        kind = 4.0 if o.get('rim_port') else 1.0
        if o.get('role') == 'hull': o['ps_close'] = 'rim'
    else:
        c = sum(W, W[0] * 0) / n; ext = [max(v[k] for v in W) - min(v[k] for v in W) for k in range(3)]
        thin = ext.index(min(ext)) if max(ext) > 2.5 * min(ext) else 2       # a flat port: across its face; a sphere: round its top
        R = max(math.hypot(*[(v - c)[k] for k in range(3) if k != thin]) for v in W) or 1.0
        col[:, 0] = 0.5
        col[:, 2] = [min(1.0, math.hypot(*[(v - c)[k] for k in range(3) if k != thin]) / R) for v in W]
        kind = 2.0
        if z == 'ecore' and o.get('role') == 'reactor':
            degree = np.zeros(n, np.int32)
            for edge in me.edges:
                for index in edge.vertices: degree[index] += 1
            # reactor_core makes a four-edge centre in each flat facet; shared boundary
            # vertices meet more edges. Heat is interpolated over those actual facets.
            col[:, 0] = np.where(degree == 4, .18, 1.0)
            col[:, 2] = min(1.0, max(0.0, 1.0 - float(o.get('core_gain', 1.0))))
            kind = 3.0
        if z == 'ecore': o['ps_close'] = 'core'
    me.color_attributes['ps_glow'].data.foreach_set('color', col.ravel())
    me.attributes['ps_kind'].data.foreach_set('value', np.full(n, kind, np.float32))


# The engine (Ryan, Nov 12, on the Hullbreaker engines: "more variation to the engine glow so it's not so uniform, just disc
# color"; factions.md: no flaming bells, an eclipse ring of pale light). The sheet's engine is a bell with a thin corona ring just
# inside the lip round a black shade disc set back (tools/blender/kits/eclipse/parts.py engine_bell): an eclipse seen end on. The
# ring is bright round most of its circle, brighter on its inner edge (the light leaking round the disc), with uneven hot spots
# and dim gaps (each engine its own pattern), each engine its own brightness and its own tint (paler, or warmer toward the
# accent), in the game's Eclipse engine colour. The disc stays the dark zone. The game's moving plume sits on top; no flame.
ENGINE_GLOW = dict(zones=('corona',), kind='engine', disc=('corona',), plug=(), extra_zones=('corona', 'ecore', 'lens'), res_frac=.5,
                   pale=.25, accent=(0.0, .35), bright=(.45, 1.15), hotspot_scale=7.0, hotspot=(.40, .72), hotspot_gain=.90,
                   gaps=(.30, .55), gap_dark=.90, inner_gain=.35, norm=.32, strength=1.6, base=(.008, .006, .012))


def engine_glow_nodes(nt, r, e, d, a, tc, H):
    """the emission colour of every light on the map (H: the shared node helpers, and kind: 0 engine ring, 1 corona line, 2 core)"""
    E = ENGINE_GLOW; f = faction_look()
    eng = [float(c) for c in f['engine']]; acc = [float(c) for c in (f.get('accent') or f['engine'])]
    pale = [c + (1 - c) * E['pale'] for c in eng]
    math_, ramp, mixc, node, mulc = H['math_'], H['ramp'], H['mixc'], H['node'], H['mulc']
    e2 = math_(nt, 'FRACT', math_(nt, 'MULTIPLY', e, 7.31))
    col = mixc(nt, tuple(pale), tuple(acc), math_(nt, 'ADD', E['accent'][0], math_(nt, 'MULTIPLY', e2, E['accent'][1] - E['accent'][0])))
    # round the ring: hot spots and dim gaps by the angle, each engine its own pattern (W = the engine's random)
    av = node(nt, 'ShaderNodeCombineXYZ'); nt.links.new(math_(nt, 'COSINE', math_(nt, 'MULTIPLY', a, 2 * math.pi)), av.inputs[0])
    nt.links.new(math_(nt, 'SINE', math_(nt, 'MULTIPLY', a, 2 * math.pi)), av.inputs[1]); nt.links.new(math_(nt, 'MULTIPLY', e, 23.0), av.inputs[2])
    hn = node(nt, 'ShaderNodeTexNoise'); hn.noise_dimensions = '4D'; hn.inputs['Scale'].default_value = E['hotspot_scale']
    hn.inputs['Detail'].default_value = 3; hn.inputs['Roughness'].default_value = .55
    nt.links.new(av.outputs[0], hn.inputs['Vector']); nt.links.new(math_(nt, 'MULTIPLY', e, 11.0), hn.inputs['W'])
    heat = math_(nt, 'ADD', .75, math_(nt, 'MULTIPLY', ramp(nt, hn.outputs['Fac'], E['hotspot'][0], E['hotspot'][1]), E['hotspot_gain']))
    gn = node(nt, 'ShaderNodeTexNoise'); gn.noise_dimensions = '4D'; gn.inputs['Scale'].default_value = E['hotspot_scale'] * .6
    gn.inputs['Detail'].default_value = 2
    nt.links.new(av.outputs[0], gn.inputs['Vector']); nt.links.new(math_(nt, 'ADD', math_(nt, 'MULTIPLY', e, 5.0), 3.3), gn.inputs['W'])
    heat = math_(nt, 'MULTIPLY', heat, math_(nt, 'SUBTRACT', 1, math_(nt, 'MULTIPLY', ramp(nt, gn.outputs['Fac'], E['gaps'][1], E['gaps'][0]), E['gap_dark'])))
    heat = math_(nt, 'MULTIPLY', heat, math_(nt, 'ADD', 1.0, math_(nt, 'MULTIPLY', ramp(nt, r, .97, .90), E['inner_gain'])))
    heat = math_(nt, 'MULTIPLY', heat, math_(nt, 'ADD', E['bright'][0], math_(nt, 'MULTIPLY', e, E['bright'][1] - E['bright'][0])))
    ring = mulc(nt, col, math_(nt, 'MULTIPLY', heat, E['norm'], clamp=True))
    # the corona line: brighter arcs and dimmer stretches along it (noise on the ship's own position), a few short breaks, a soft
    # falloff from the middle of the strip to its edges; the bright middle widens only where the arc is bright
    # issue 783: the arcs and breaks read the position folded to the port side, so each port line matches its starboard twin
    C = CORONA; sp_ = node(nt, 'ShaderNodeSeparateXYZ'); nt.links.new(tc.outputs['Object'], sp_.inputs[0])
    fo = node(nt, 'ShaderNodeCombineXYZ'); nt.links.new(sp_.outputs[0], fo.inputs[0]); nt.links.new(sp_.outputs[2], fo.inputs[2])
    nt.links.new(math_(nt, 'ABSOLUTE', sp_.outputs[1]), fo.inputs[1]); pos = fo.outputs[0] if LAYERS.get('mirror') else tc.outputs['Object']
    an = node(nt, 'ShaderNodeTexNoise'); an.inputs['Scale'].default_value = C['arc_scale']; an.inputs['Detail'].default_value = 2
    an.inputs['Roughness'].default_value = .5; nt.links.new(pos, an.inputs['Vector'])
    arc = ramp(nt, an.outputs['Fac'], C['arc_band'][0], C['arc_band'][1])
    bn = node(nt, 'ShaderNodeTexNoise'); bn.inputs['Scale'].default_value = C['breaks_scale']; bn.inputs['Detail'].default_value = 1
    nt.links.new(pos, bn.inputs['Vector'])
    brk = ramp(nt, bn.outputs['Fac'], C['breaks'][0], C['breaks'][1])          # 0 in a short break, 1 elsewhere
    across = math_(nt, 'SUBTRACT', 1, math_(nt, 'POWER', math_(nt, 'ABSOLUTE', math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', r, .5), 2.0)), 2.0))
    width = math_(nt, 'ADD', C['rest_width'], math_(nt, 'MULTIPLY', arc, C['arc_width'] - C['rest_width']))
    prof = math_(nt, 'POWER', math_(nt, 'MAXIMUM', across, 0.0), width)
    lh = math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', math_(nt, 'ADD', C['base'], math_(nt, 'MULTIPLY', arc, C['arc'])), prof), brk)
    # Cap intensity before scaling RGB so the emission map cannot clip the blue first and bleach the rim.
    arc_colour = math_(nt, 'MULTIPLY', arc, prof)
    if C.get('rim_mix'):
        # issue 1423 run 15: a ship may hold its lines nearer the saturated rim violet everywhere (Neon on pc-out-1423r14: E15's
        # dim stretches read pale grey-violet and broke into dots at cam 170)
        arc_colour = math_(nt, 'MAXIMUM', arc_colour, float(C['rim_mix']))
    line = mulc(nt, mixc(nt, death_fire(f)[1], tuple(f['death']['rim']), arc_colour),
                math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', lh, C['hot'], clamp=True), math_(nt, 'SUBTRACT', 1, d)))
    core_edge, core_hot = tuple(f['death']['rim']), core_hot_colour(f)
    k = math_(nt, 'POWER', ramp(nt, d, CORE['hot_radius'], 0.0), CORE['falloff'])
    core = mulc(nt, mixc(nt, core_edge, core_hot, k), math_(nt, 'ADD', CORE['edge'], math_(nt, 'MULTIPLY', k, 1 - CORE['edge'])))
    kd = H['kind']
    out = mixc(nt, ring, line, math_(nt, 'GREATER_THAN', kd, .5))
    out = mixc(nt, out, core, math_(nt, 'GREATER_THAN', kd, 1.5))
    heat = math_(nt, 'POWER', r, 2.5)
    reactor = mulc(nt, mixc(nt, core_edge, core_hot, heat),
                   math_(nt, 'MULTIPLY', math_(nt, 'ADD', .28, math_(nt, 'MULTIPLY', heat, .72)),
                         math_(nt, 'SUBTRACT', 1, d)))
    out = mixc(nt, out, reactor, math_(nt, 'GREATER_THAN', kd, 2.5))
    if SHIP_FINISH.get('rim_ports'):
        # A recessed observation port uses just the faction rim violet, without the corona's hot white arcs.
        port = mixc(nt, (0.0, 0.0, 0.0), core_edge, math_(nt, 'MULTIPLY', .48, math_(nt, 'SUBTRACT', 1, d)))
        out = mixc(nt, out, port, math_(nt, 'GREATER_THAN', kd, 3.5))
    return out


# ------------------------------------------------------------------------------------------------------------ insides
# An inside seen from outside reads as the dark inner liner (R99 Q1), never a room colour from outside: the Eclipse liner is a
# dark violet-black (their dark decks), a faint tint per room so a broken ship's spaces are not all one; the core keeps its light.
INSIDE_BASE = (.010, .008, .014)
INSIDE_TINT = .20
# Interior Kit V2 (issue 1743, R416 Layer 3) under R420 (Ryan, Nov 22; contrib/opus/plans/global_cohesion_standard.md 3):
# deep obsidian-violet monolithic vaults in satin dark alloy, hairline violet-white bus rails from faction_looks.json
# (deathless death.fire), the core in the same violet as outside; zero green from archive or ecore, zero rust (factions.md, Eclipse:
# archive vaults, dark decks). Each zone takes its role's colour here, inside the shared budgets of
# tools/blender/kits/shared/interior_trim.py; the values match the 1741 breach interior.
FAC_KEY = 'eclipse'
INSIDE_ROLES = None      # from godot/fx/faction_looks.json "interior" (one table for Blender and the game), on first use
_TRIMS = None


def inside_trims():
    global _TRIMS, INSIDE_ROLES
    import interior_trim
    if INSIDE_ROLES is None:
        INSIDE_ROLES = interior_trim.roles_for(FAC_KEY, {})
    if _TRIMS is None:
        _TRIMS = dict(main=dict(style='panels', seed=1746, panel=8, split=0.3, var=0.1, grime=0.15, grille=0.1, conduit_rows=1, metal=0.3,
                    rough=(0.28, 0.55), relief=5.0, tones=((1.0, 0.9, 1.1), (0.86, 0.8, 0.96)),
                    strip=dict(rgb=death_fire(faction_look())[0], every=4, strength=interior_trim.faction_interior(FAC_KEY)['strip'])))
    return _TRIMS


def CORE_LIGHT():
    import interior_trim
    t = interior_trim.faction_interior(FAC_KEY)
    return (tuple(t.get('core_rgb') or core_hot_colour(faction_look())), t['core_strength'])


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
        if em > 0:      # the core: its own violet light stays (the bright bite when the ship breaks)
            # Match the baked core's hot colour from faction_looks.json (R416, issues 1743 and 1422).
            col = core_hot_colour(faction_look())
            b.inputs['Emission Color'].default_value = (*col, 1); b.inputs['Emission Strength'].default_value = em
    mx = max(rgb) or 1
    b.inputs['Base Color'].default_value = tuple(INSIDE_BASE[i] * (1 - INSIDE_TINT + INSIDE_TINT * rgb[i] / mx) for i in range(3)) + (1,)
    b.inputs['Roughness'].default_value = .9; b.inputs['Metallic'].default_value = .2
    m['ps_inside'] = 1
    return m


# ------------------------------------------------------------------------------------------------------------ running lights
# The builder's call (issue 642; R207, R233: the Board reviews it): the Eclipse carry NO added running lamps. The red lamps are a
# Hullbreaker rule (R228 item 4); a row of coloured points along the flanks reads as a navy's or a pirate's ship, and the Eclipse
# are machines in a system they made dark (lore 7.1): their only lights are the corona (the thin violet line on every shade
# rim, which already marks the outline and the heading at the battle camera), the core seen through its port, the pale engine
# rings and the sheet's own lights over the belts. RUNNING_LIGHTS is None: the stack adds no lamps. A ship with machined
# observation ports, such as E15, declares them in its recipe for the standing light check.
RUNNING_LIGHTS = None


# ------------------------------------------------------------------------------------------------------------ decals
# Placed by rule on each ship's own surfaces (shared/paint_stack.place_decals): x is the station from the bow (0) to the stern (1),
# z the height band on the side, a top decal searches the deck at y. Eclipse marks are machine-cut and faint, a slightly paler
# violet than the plate, never a bright colour: the eclipse sigil (a black disc in a thin ring, the faction's one mark), a line of
# archive glyphs (the ship's index in the archive, its own from the game code) and band ticks on the shade bands. The concepts
# show none at their scale: the builder's design, written on each sheet.
DECAL_CELLS = 2      # 2 x 2: 0 the eclipse sigil, 1 archive glyphs, 2 band ticks, 3 unused
DECALS = [
    dict(name='eclipse sigil', cell=0, face='top', x=(.52, .56, .60, .48, .64), y=(0.0, .02, -.02), w=.040, h=.040, alpha=.85, min_facing=.9),
    dict(name='archive glyphs', cell=1, face='side', x=(.40, .45, .50, .55, .35), z=(.40, .70), w=.060, h=.014, alpha=.80),
    dict(name='band ticks', cell=2, face='side', x=(.70, .66, .74, .62), z=(.35, .65), w=.030, h=.016, alpha=.75),
]
DECAL_RGB = (74, 64, 92)      # the mark's tone in the game: a paler violet than the plate, dulled (lin() as every colour)


def ship_code():
    p = os.environ.get('R209_SHIP', '')
    code = (json.load(open(p)).get('game_code') if p and os.path.exists(p) else '') or 'D00'
    return code.split('_')[0]


def _srgb(lin_rgb):
    c = np.clip(np.asarray(lin_rgb, np.float64), 0, 1)
    return np.where(c <= .0031308, c * 12.92, 1.055 * c ** (1 / 2.4) - .055)


def decal_atlas(res=1024, code=None):
    """the decal atlas, RGBA in 0..1 (sRGB colour, the albedo it paints), row 0 at the top; drawn here (own work). The glyph
    line is the ship's own (seeded by its game code), so no two ships of the faction carry the same index"""
    code = code or ship_code()
    c = res // 2; A = np.zeros((res, res, 4), np.float32)
    rng = np.random.default_rng(sum(ord(ch) * (k + 5) for k, ch in enumerate(code)) + 642)
    mark = _srgb(lin(DECAL_RGB)); ink = _srgb(lin(CONCEPT['grime'][0]))
    y, x = np.mgrid[0:c, 0:c]; u = x / c; v = y / c

    def put(cell, mask, col):
        cx, cy = cell % 2, cell // 2; sl = (slice(cy * c, cy * c + c), slice(cx * c, cx * c + c))
        a = A[sl]; m = mask.astype(np.float32) * (0.8 + 0.2 * rng.random(mask.shape))
        a[..., :3] = np.where(m[..., None] > 0, col, a[..., :3]); a[..., 3] = np.maximum(a[..., 3], m)
    # 0 the eclipse sigil: a black disc inside a thin ring, the ring broken at one point (the light escaping)
    r = np.hypot(u - .5, v - .5); ang = np.arctan2(v - .5, u - .5)
    ring = (r > .36) & (r < .41) & ~((ang > -1.75) & (ang < -1.39))
    put(0, ring, mark); put(0, r < .30, ink)
    # 1 archive glyphs: a line of small ring and bar glyphs, the ship's own sequence
    g = np.zeros((c, c), bool); n = 9; cw = .9 / n
    for k in range(n):
        x0 = .05 + k * cw; cxk = x0 + cw * .45; kind = int(rng.integers(0, 4))
        rr = np.hypot((u - cxk) / (cw * .40), (v - .5) / .30)
        if kind == 0: g |= (rr > .70) & (rr < 1.0)
        elif kind == 1: g |= (np.abs(u - cxk) < cw * .08) & (np.abs(v - .5) < .30)
        elif kind == 2: g |= ((rr > .70) & (rr < 1.0) & (v < .5)) | ((np.abs(v - .5) < .04) & (np.abs(u - cxk) < cw * .40))
        else: g |= (rr < .45)
    put(1, g, mark)
    # 2 band ticks: thin parallel ticks, the shade band's index
    t = np.zeros((c, c), bool); nt_ = int(rng.integers(3, 6))
    for k in range(nt_): t |= (np.abs(u - (.15 + k * .16)) < .03) & (np.abs(v - .5) < .34)
    put(2, t, mark)
    # wear: the marks are old; patches gone
    holes = np.kron(rng.random((res // 16, res // 16)) < .14, np.ones((16, 16))) > 0
    A[..., 3] *= np.where(holes, .3, 1.0)
    return A


# ------------------------------------------------------------------------------------------------------------ the trim sheet
def _tile_noise(n, k, rng):
    g = rng.random((k, k)); up = np.kron(g, np.ones((n // k, n // k)))
    for _ in range(3): up = (up + np.roll(up, 1, 0) + np.roll(up, -1, 0) + np.roll(up, 1, 1) + np.roll(up, -1, 1)) / 5
    return (up - up.min()) / (up.max() - up.min() + 1e-9)


def trim_sheet():
    """Fine machining scratches for the handling-wear finish."""
    rng = np.random.default_rng(642)
    T = {}
    n = 512; m = np.zeros((n, n), np.float32)
    for _ in range(160):
        L = rng.uniform(20, 180); th = rng.normal(0, .08) + (math.pi / 2 if rng.random() < .3 else 0)
        x0, y0 = rng.uniform(0, n, 2); s = rng.uniform(.25, .7)
        for t in np.linspace(0, 1, int(L)):
            xi = int(x0 + math.cos(th) * L * t) % n; yi = int(y0 + math.sin(th) * L * t) % n
            m[yi, xi] = max(m[yi, xi], s)
    m = np.maximum(m, (_tile_noise(n, 32, rng) > .93) * .35)
    T['scuffs'] = np.dstack([np.stack([np.full((n, n), .6)] * 3, -1), m])
    return T


def _sheet_image(rows, width=512):
    out = []
    for k, a in rows.items():
        h, w = a.shape[:2]; reps = int(math.ceil(width / w)); out.append(np.tile(a, (1, reps, 1))[:, :width])
    return np.concatenate(out, 0)


def write_textures(folder, rows, decals):
    """the trim sheet and decal atlas into the job's textures folder, with their licence lines (standing.py licences)"""
    import struct, zlib

    def png(path, a):
        a = (np.clip(a, 0, 1) * 255).astype(np.uint8); h, w = a.shape[:2]
        raw = b''.join(b'\x00' + a[i].tobytes() for i in range(h))
        def chunk(t, d): return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d) & 0xffffffff)
        open(path, 'wb').write(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 6, 0, 0, 0)) + chunk(b'IDAT', zlib.compress(raw, 6)) + chunk(b'IEND', b''))
    png(os.path.join(folder, 'eclipse_trim.png'), _sheet_image(rows))
    png(os.path.join(folder, 'eclipse_decals.png'), decals)
    src = 'own work, drawn by tools/blender/kits/eclipse/stack.py and dedicated CC0 (no downloaded asset)'
    lines = [dict(file='eclipse_trim.png', source=src, licence='CC0', used='trim sheet: machining scratches (rows: ' + ', '.join(rows) + ')'),
             dict(file='eclipse_decals.png', source=src, licence='CC0', used='decal atlas: eclipse sigil, archive glyphs, band ticks')]
    lp = os.path.join(os.path.dirname(folder.rstrip('/\\')), 'licences.json')
    old = json.load(open(lp, encoding='utf-8')).get('textures', []) if os.path.exists(lp) else []
    keep = [r for r in old if r.get('file') not in {l['file'] for l in lines}]
    json.dump(dict(textures=keep + lines), open(lp, 'w', encoding='utf-8'), indent=1)
    return lines


def sample_concept():
    """Sample plates and recesses (needs Pillow). The concept's retired glow is not a palette source."""
    from PIL import Image
    out = {}
    for ship, (x0, y0, x1, y1) in (('E11', (40, 40, 1900, 1180)), ('E12', (180, 60, 1960, 1000))):
        p = os.path.join(REPO, 'contrib', 'muse', 'design', 'concept_round8c_2026_11', f'deathless_{ship}_beauty.jpg')
        im = np.asarray(Image.open(p).convert('RGB')).astype(np.float32)[y0:y1, x0:x1].reshape(-1, 3); L = im.mean(1)
        rng = np.random.default_rng(1)

        def km(X, k):
            X = X[rng.choice(len(X), min(40000, len(X)), replace=False)]; C = X[rng.choice(len(X), k, replace=False)]
            for _ in range(40):
                a = ((X[:, None] - C[None]) ** 2).sum(2).argmin(1); C = np.array([X[a == j].mean(0) if (a == j).any() else C[j] for j in range(k)])
            return [(tuple(int(v) for v in C[j]), round(float((a == j).mean()), 3)) for j in np.argsort(C.mean(1))]
        armour = im[:, 1] <= np.maximum(im[:, 0], im[:, 2])
        out[ship] = dict(plate=km(im[armour & (L > 14) & (L < 200)], 8), dark=km(im[armour & (L > 6) & (L < 30)], 4))
    return out
