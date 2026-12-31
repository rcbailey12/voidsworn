# The Sunward Crusade (`voidsworn`) paint stack for ships built from a build sheet (issue 756). Written once for the faction's kit
# and used by every Sunward sheet ship (S8 the Daybreak flagship first; R218; RULEBOOK 0.9, R225: one home per fact). The
# machinery is shared and has no look (tools/blender/kits/shared/paint_stack.py); everything that looks like the Sunward is here.
# The worked examples it follows are the Hullbreaker stack (kits/hullbreakers/stack.py, issue 601) and the Eclipse stack
# (kits/eclipse/stack.py, issue 642).
#
# The method (ships.md section 0 item 2, R96 Q1, binding): procedural layers driven by masks baked from the ship's own geometry
# (ambient occlusion, edges), a trim sheet and decals. Colours are SAMPLED from the accepted concept (S8); the concept picture is
# never projected onto the ship. No downloaded asset: the trim sheet and the decal atlas are drawn by this file (own work
# dedicated CC0, written into the job's textures folder with their licence lines, RULEBOOK 5.13).
#
# The direction is contrib/muse/design/paint_direction_2026_11/sunward.md, approved by Ryan at the swatch review (Nov 14 2026)
# with his rulings (summary.md): frost-white running points on the blade's edge at about 0.72 of the glow threshold; frost
# markings as decals under a 6 percent cap. The faction (docs/playbooks/factions.md): "a black iron blade with burning spires";
# forged, heavy; plate with rivet lines, never rust; black iron, frost-white markings, bright ember; never blue light.
#
# Where each colour zone sits on a ship is the build sheet's decision (the kit's materials siron, siron2, sworn, dark; glow zones
# glow, ember, embar, frost: tools/blender/kits/voidsworn/parts.py MATS); this file says what each is made of.
import os, sys, json, math, re, zlib
from functools import partial
import numpy as np
import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, '..', '..', '..', '..'))
SHARED = os.path.normpath(os.path.join(HERE, '..', 'shared'))
if SHARED not in sys.path: sys.path.insert(0, SHARED)
from paint_colors import LIGHT_GAIN, battle_lift, lin, lin_raw
FACTION = 'voidsworn'
# Ship exteriors Wave 1 step 3 (issue 2410, plan contrib/opus/plans/ship_exteriors_plan.md; R411 item 3, RULEBOOK 5.18): the
# stack's hull and parts maps say authored_look, so godot/render/look.gd gives them no READ lift. The paint is therefore written
# at the tone it must show (lift 1.0), and the game shows the same brightness the lifted paint showed before (Ryan's pick B,
# "today's brightness"). READ_LIFT stays for what still takes the READ row: the legacy A4 coat (bake_existing_atlas never marks
# its maps authored) and the old untrimmed inside fallback. look.gd's voidsworn READ row stays until no unrebaked Sunward hull
# is left (plan Wave 1 step 3).
AUTHORED_LOOK = True
CONTRAST_PILOT = dict(
    armour=('siron', 'sworn'),
    part_armour=('siron', 'sworn', 'siron_gun', 'siron_radiator', 'sworn_gun', 'sworn_radiator'),
    recess=('siron2', 'dark', 'siron2_gun', 'siron2_radiator', 'siron2_engine'),
    shadow=.42,
    # Gentle neutral prow-to-stern value support in forged iron (zero hue shift).
    steps=((-.22, -.10), (.12, .26)),
    gains=(.82, 1.02, 1.24),
    # Forged-iron finish detail: crisp plate value & sheen contrast, chamfered seams, bright forged bevels, deep soot.
    plate_val=.44,
    module_val=.22,
    plate_rough=.18,
    plate_metal=.10,
    metal_bounds={
        'siron': (.50, .68), 'siron_gun': (.50, .68), 'siron_radiator': (.50, .68),
        'sworn': (.84, .95), 'sworn_gun': (.84, .95), 'sworn_radiator': (.84, .95),
    },
    seam_relief_boost=1.65,
    seam_dark_boost=1.08,
    seam_rough_add=.22,
    seam_lip_glint=.38,
    seam_lip_rough=.12,
    seam_lip_height=.20,
    wear_boost=1.70,
    edge_glint=.74,
    macro_edge_radius=.0052,
    macro_edge_gain=24.0,
    grime_boost=1.32,
    ao_boost=1.08,
    recess_rough_add=.16,
)


battle_lift = partial(battle_lift, FACTION)
READ_LIFT = battle_lift()
LIFT = 1.0 if AUTHORED_LOOK else READ_LIFT      # the lift the game puts on this stack's maps (issue780/756 audits read it)

# ------------------------------------------------------------------------------------------------------------ concept colours
# sunward.md section 2: sampled from S8 (contrib/codex/design/concept_round5_2026_11/voidsworn_S8_sheet.jpg) by the chair,
# k-means, 9 clusters, background excluded by corner colour; sample_concept() below repeats the method on the S8 beauty.
# (dark, light) sRGB show-tones: the tone the plate must SHOW in the game at the battle camera, face-on to the key light.
CONCEPT = dict(
    iron=((25, 22, 21), (82, 81, 81)),          # body plates, #191615 / #525151 (hull mid cluster #434242, 24.5 percent)
    iron_shade=((8, 8, 7), (59, 53, 50)),       # recessed fields, #080807 / #3b3532
    # the builder's two plate-family steps inside the iron band (R237: separation by value steps between plate families, never
    # by noise): a darker cast and a slightly brighter cast, both between the iron pair and the shade pair, never the wear tones
    iron_dark=((16, 14, 13), (64, 61, 60)),
    iron_cast=((30, 28, 27), (88, 87, 86)),
    # worked iron (rivets, bands, rims, machinery: the kit's zone sworn): the iron pair's upper half; it differs from the plate by
    # its finish (more metal, smoother), not by a pale colour (sunward.md 4: #656564 to #848382 are wear tones only)
    worked=((30, 28, 27), (88, 87, 86)),
    wear=((101, 101, 100), (132, 131, 130)),    # dulled bright iron at the edges, #656564 to #848382 (S8's lit-edge clusters)
    soot=((8, 8, 7), (20, 18, 17)),             # carbon soot: the iron_shade dark end, never rust streaks
    # Direction A (issue 2851 run 21, Neon 3033 sec 4.3): dark heat-tinted foundry bronze, only on the weapon collars and the
    # spire roots (the kit's zone sbronze); tarnished, never bright gold
    # run 22 (Neon's r21 look: the Sear bezels read as cool grey steel): warmer oil-rubbed bronze, still dark, never gold
    bronze=((46, 28, 12), (142, 94, 46)),
    liner=((13, 11, 10), (26, 21, 18)),         # interior liner #0d0b0a / #1a1512, dark with a faint warm tint
    frost=((231, 244, 255), (231, 244, 255)),   # frost markings (paint, not light): #e7f4ff, the sRGB read of the game accent
)
# The ember colours of S8 (sunward.md 2): the spire bars' deep and hot ends. They colour light (the spires), never paint.
SPIRE_DEEP = (169, 73, 17)      # #a94911, the radiator bar at its root
SPIRE_MID = (218, 111, 21)      # #da6f15
SPIRE_HOT = (252, 171, 59)      # #fcab3b, the bar tip


# Black iron needs no hue boost; compensate only for this faction's battle lift.
lin_read = partial(lin, lift=READ_LIFT)       # paint that still gets the READ lift in game (the legacy coat, the old insides)
lin = partial(lin, lift=LIFT)


# R256 (Ryan, Nov 15 2026, on the painted S8: "Lighten a step") and R258 (Ryan, Nov 15 2026: "the x1.85 column"; issue 781): the
# whole painted map about x1.85 lighter in linear, toward the concept's grey at the battle camera (the S8 already matched the
# concept's median at the fitted camera and read dark only at 34 degrees). Not the lift and not the light (LIFT and LIGHT_GAIN are
# unchanged). CONCEPT above keeps the tones as sampled (sunward.md section 2; the battle median audit reads its iron band); the
# steps below are applied where the tones are painted:
#   WEAR_STEP  the wear tones (edge wear, scuffs and the painted rivet heads all mix toward BARE, the wear pair's light end) times
#              WEAR_STEP in linear, so the bright edges rise with the plates and still read lighter than them (sunward.md 4)
#   IRON_STEP  the iron family (pair()): each tone's brightest channel x moves up as WEAR_FLOOR * (x / WEAR_FLOOR) ** IRON_STEP,
#              WEAR_FLOOR the stepped wear pair's dark end, and its other channels scale with it in linear, so its hue holds: the
#              dark ends rise most, the light ends less, the family order (shade, dark, iron, cast and worked) holds, and every
#              plate stays under the wear tones (sunward.md 4: wear tones only, never plate tones)
# Soot, liner and frost do not move. IRON_STEP 1.0 and WEAR_STEP 1.0 give the sampled tones back.
WEAR_STEP = 1.85
IRON_STEP = .60
IRON_STEP_KEYS = ('iron', 'iron_shade', 'iron_dark', 'iron_cast', 'worked')


def _to_srgb255(c):
    c = np.clip(np.asarray(c, np.float64), 0, 1)
    return tuple(float(v) * 255.0 for v in np.where(c <= .0031308, c * 12.92, 1.055 * c ** (1 / 2.4) - .055))


def wear_tone(srgb):
    """a wear tone (sRGB show-tone) after the R258 wear step, as sRGB floats"""
    return _to_srgb255(np.asarray(lin_raw(srgb)) * WEAR_STEP)


WEAR_FLOOR = float(min(wear_tone(CONCEPT['wear'][0])))


def stepped(srgb):
    """an iron tone (sRGB show-tone) after the R256 and R258 iron step, as sRGB floats"""
    x = float(max(srgb))
    if x <= 0 or x >= WEAR_FLOOR: return tuple(float(c) for c in srgb)
    k = lin_raw((WEAR_FLOOR * (x / WEAR_FLOOR) ** IRON_STEP,))[0] / lin_raw((x,))[0]
    return _to_srgb255(np.asarray(lin_raw(srgb)) * k)


def pair(k, read=False):
    lo, hi = CONCEPT[k]
    if k in IRON_STEP_KEYS: lo, hi = stepped(lo), stepped(hi)
    f = lin_read if read else lin
    return f(lo), f(hi)


# ------------------------------------------------------------------------------------------------------------ the layers
SCALE = 1.0          # every size below is in ship lengths (the recipe's frame: the ship is 1.0 long)
LAYERS = dict(
    ao_short=.004, ao_long=.025, edge_radius=.0018, edge_gain=24.0,
    # Sunward iron stays free of visible grain. The shared satin coat varies in roughness.
    side_dark=.25, grain_scale=260.0, mottle_scale=40.0, grain=0.0,
    rough=.33, metal=.55, wear=1.0, grime=.55, ao_dark=.90, red_tone=0.0,
    rough_floor=.22, bare_roughness=.16, rough_grain=.12, coat_roughness=.18,
    cavity_roughness=.22, scuff_roughness=.30, recess_streaks=1.0, plate_tone_range=.08,
    # R540: panel_nodes owns the fore-to-aft forged courses.
    patch_big=(.070, .038, .028), patch_small=(.030, .018, .014), patch_over=(.060, .036, .026), patch_over_share=.08,
    patch_region=3.0, patch_seam=.0014, seam_dark=.90,
    # R243 (Ryan, Nov 13 2026: "Sunward could have more triangle sleek panels"; a hull's order follows its faction's lore): the
    # Sunward plates are FORGED, not scavenged, so their order is deliberate and stays exact. patch_warp, patch_band and
    # patch_split are 0 and stay 0: the uneven warped grid is the Hullbreakers' opt-in only (R240, PR 682), never "fix" this order
    # into warp. panel_nodes follows modeled plate islands and draws the Sunward pattern on exposed shell fields, so the
    # shared _grid never sees these zeros.
    patch_warp=0, patch_band=0, patch_split=0,
    cavity_pow=1.6, wear_lo=.22, wear_hi=.46,
    scuff=.35, scuff_size=.050,
    rivets=1, rivet_pitch=.011, rivet_band=(.0012, .0040),               # sunward.md 4: rivet lines are the trim, pitch .011
    rivet_set=.0016, rivet_head=.0026,                                    # the painted rivet rows along the plates' long edges
    trim_size=dict(), trim_aspect=dict(),
    streak_scale=4.0, streak_stretch=60.0, rust_blot=26.0,                # never rust (every zone's rust is 0)
    grime_z=(-.12, -.04), soot_x=(-.50, -.30), soot_aft=.30,              # soot gathers low and toward the ember bells
    wear_scale=50.0, wear_patch=3.0, bump_distance=.0008, bump_strength=.50, panel_relief=1.30,
)


def hull_bump_distance(length_world):
    """Give battleship-sized Sunward hulls more relief."""
    # The bake uses a unit-length hull, so the capital's long armour fields
    # otherwise read too flat. Hearth passed with the base depth. Keep that
    # depth below the battleship band and on older bakes with no sheet length.
    return LAYERS['bump_distance'] * (1.28 if length_world >= 21.0 else 1.0)


# Grime is carbon soot (GRIME below), with rust 0 everywhere. Recesses keep a rougher coat than exposed iron.
# Ship exteriors Wave 1 step 1 (issue 2410): a two-sided PBR split, nothing left in the old 0.4 to 0.48 "painted clay" middle.
# Ryan's pick B (Nov 29 2026, plan section 8 item 3 and the section 10 cloud proof): today's brightness, the body iron a little
# metallic (about 0.55), the worked iron (bands, rims, bolts, brass machinery) bare and bright-metal (about 0.90, rough 0.22), the
# bare worn edges 0.16 rough; the recessed fields and the soot are coated and sooty, so genuinely not metal. The 0.80 to 0.92
# all-over forged iron of 1778 is the rejected option C and is not used.
_Z = dict(
    siron=dict(rust=0, grime=.55, patchwork=1.0, rough=.33, metal=.55, wear=1.08),
    siron2=dict(rust=0, grime=.70, patchwork=.8, rough=.62, metal=.12, wear=.48),
    sworn=dict(rust=0, grime=.45, patchwork=1.0, rough=.22, metal=.90, wear=1.32, handling_wear=.50),
    dark=dict(rust=0, grime=.2, wear=.10, scuff=.05, rivets=0, metal=0.0, rough=.92),
    sbronze=dict(rust=0, grime=.50, patchwork=1.0, rough=.34, metal=.86, wear=.95),
    sun_bronze=dict(rust=0, grime=.42, wear=.54, patchwork=1.0, rough=.41, metal=.88, rivets=0, handling_wear=.50),
    sun_gold=dict(rust=0, grime=.30, wear=.58, patchwork=1.0, rough=.26, metal=.92, rivets=0, handling_wear=.50),
)
_BASE = dict(siron='iron', siron2='iron_shade', sworn='worked', dark='soot', sbronze='bronze')
_FORGED_ACCENTS = {
    'sun_bronze': ((94, 58, 30), (174, 116, 60)),
    'sun_gold': ((104, 68, 34), (186, 134, 68)),
}
# sunward.md 3 grime by place: gun decks .60, spire roots .20 (heat burns them cleaner), bells .30. A part kind's plates take
# their own zone (ZONE_BY_KIND, read by the shared bake): the guns' ports and mantlets, the radiator spires' sockets and posts,
# the engine bells' drums and housings.
_BY_KIND = dict(gun=.60, radiator=.20, engine=.30)
ZONES = dict(_Z)
ZONE_BY_KIND = {}
for _kind, _g in _BY_KIND.items():
    for _zn in ('siron', 'siron2', 'sworn'):
        _nz = f'{_zn}_{_kind}'; ZONES[_nz] = dict(_Z[_zn], grime=_g); _BASE[_nz] = _BASE[_zn]
        ZONE_BY_KIND[(_kind, _zn)] = _nz
for _k, _z in ZONES.items():
    _z['lo'], _z['hi'] = (tuple(lin(c) for c in _FORGED_ACCENTS[_k])
                           if _k in _FORGED_ACCENTS else pair(_BASE[_k]))
# the legacy A4 coat keeps its READ-lifted tones (its maps are not authored, so the game still lifts them)
ZONES['siron_legacy'] = dict(_Z['siron']); _BASE['siron_legacy'] = 'iron'
ZONES['siron_legacy']['lo'], ZONES['siron_legacy']['hi'] = pair('iron', read=True)
FALLBACK = 'siron'
MODULE_TONES = dict(body=1.0, dark_cast=.94, worked=1.02)
HULL_FAMILIES = ('body', 'dark_cast')
PART_FAMILIES = dict(gun='worked', engine='worked', radiator='worked')
SURFACE_DUTIES = dict(siron='panel', siron2='recess', sworn='band', dark='recess', sbronze='band',
                      sun_bronze='band', sun_gold='edge')
for (_kind, _zone), _part_zone in ZONE_BY_KIND.items():
    SURFACE_DUTIES[_part_zone] = dict(siron='machinery', siron2='recess', sworn='edge')[_zone]
BARE = lin(wear_tone(CONCEPT['wear'][1]))   # the wear tone, dulled bright iron (the shared wear and scuff layers and the
#                                              rivet heads mix toward it), after the R258 wear step
GRIME = lin(CONCEPT['soot'][0])       # carbon soot
RUST = RUST_DARK = GRIME              # read by the shared rust layer only where a zone has rust, and no Sunward zone has

# The A4 sheets already carry livery, panel seams and rivets in a single atlas.
LEGACY_FINISH_ZONE = 'siron_legacy'
LEGACY_ALBEDO_BLEND = .64
LEGACY_COAT = dict(rough=.24, metal=.55, wear=1.32, handling_wear=.40, rivets=0, normal_strength=.85)


def legacy_paint_mesh(obj):
    """Keep hidden damage skins that share the exterior UVs out of the bake."""
    return obj.get('kind') not in ('breach_skin', 'ram_skin')


def legacy_panel_colour(c, colour):
    """Step the iron values by connected piece while keeping the installed livery."""
    from paint_stack import math_, mulc, node, ramp

    nt = c.nt
    luma = node(nt, 'ShaderNodeRGBToBW')
    nt.links.new(colour, luma.inputs[0])
    value = luma.outputs[0]
    iron = math_(nt, 'MULTIPLY', ramp(nt, value, .007, .019), ramp(nt, value, .24, .10))
    step = math_(nt, 'MULTIPLY', c.geo.outputs['Random Per Island'], LAYERS['plate_tone_range'])
    return mulc(nt, colour, math_(nt, 'ADD', 1, math_(nt, 'MULTIPLY', iron, step)))


def authored_panel_mesh(obj):
    """The sheet's forged plates are disconnected mesh islands."""
    return '_plates_' in obj.name


def _zone_of(nt):
    """the zone of the material this node tree belongs to (the shared stack names it ps_<zone>_<group>)"""
    for m in bpy.data.materials:
        if m.node_tree is not None and m.node_tree == nt:
            return m.name[3:].rsplit('_', 1)[0] if m.name.startswith('ps_') else m.name
    return ''


def panel_nodes(c, col, amount, families=None, cells=None):
    """R540: fore-to-aft iron courses and rivet rows, no checkerboard or over-plates."""
    from paint_stack import node, math_, mixc, mulc, ramp, surface_line
    nt = c.nt
    n = node(nt, 'ShaderNodeSeparateXYZ')
    nt.links.new(c.geo.outputs['Normal'], n.inputs[0])
    deck = ramp(nt, math_(nt, 'SUBTRACT', math_(nt, 'ABSOLUTE', n.outputs[2]),
                          math_(nt, 'ABSOLUTE', n.outputs[1])), -.12, .12)
    width = cells[0][1] if cells else .026
    d_y, seam_y = surface_line(c, c.y, width, .0016, axis=1, phase=.5)
    d_z, seam_z = surface_line(c, c.z, width * .8, .0016, axis=2, phase=.5)

    def on_facet(top, flank):
        return math_(nt, 'ADD', math_(nt, 'MULTIPLY', top, deck),
                     math_(nt, 'MULTIPLY', flank, math_(nt, 'SUBTRACT', 1, deck)))

    seam = laid_line = on_facet(seam_y, seam_z)
    d = on_facet(d_y, d_z)
    # Recessed welds between long lengths, not equal rows of transverse panel edges.
    _, splice = surface_line(c, c.x, .22, .0012, axis=0, phase=.5)
    seam = math_(nt, 'MAXIMUM', seam, math_(nt, 'MULTIPLY', splice, .55))
    dx, _ = surface_line(c, c.x, LAYERS['rivet_pitch'], LAYERS['rivet_set'], phase=.5)
    dv = math_(nt, 'SUBTRACT', d, .0035)
    rr = math_(nt, 'SQRT', math_(nt, 'ADD', math_(nt, 'MULTIPLY', dx, dx), math_(nt, 'MULTIPLY', dv, dv)))
    hr = LAYERS['rivet_head'] / 2
    head = math_(nt, 'SUBTRACT', 1, ramp(nt, rr, hr * .55, hr))
    ring = math_(nt, 'MULTIPLY', ramp(nt, rr, hr * .55, hr),
                 math_(nt, 'SUBTRACT', 1, ramp(nt, rr, hr, hr * 1.6)))
    seam = math_(nt, 'MAXIMUM', seam, math_(nt, 'MULTIPLY', ring, .55))
    if cells is None:
        plates = node(nt, 'ShaderNodeAttribute', attribute_type='GEOMETRY',
                      attribute_name='ps_authored_panels').outputs['Fac']
        exposed = math_(nt, 'SUBTRACT', 1, plates)
        seam = math_(nt, 'MULTIPLY', seam, exposed)
        # Shallow lengthwise tooling remains on modeled strakes, without
        # drawing a second coat of dark seams or repeating the rivets.
        rolled = math_(nt, 'MULTIPLY', laid_line, math_(nt, 'MULTIPLY', plates, .55))
        c.seam_normal = math_(nt, 'MULTIPLY', math_(nt, 'MAXIMUM', seam, rolled), amount, clamp=True)
        head = math_(nt, 'MULTIPLY', head, exposed)
        island = c.geo.outputs['Random Per Island']
        shade = math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', 1, island), LAYERS['plate_tone_range'])
        col = mulc(nt, col, math_(nt, 'SUBTRACT', 1, math_(nt, 'MULTIPLY', plates, shade)))
        c.plate_rand = island
    col = mixc(nt, col, BARE, math_(nt, 'MULTIPLY', head, .30))
    return col, math_(nt, 'MULTIPLY', seam, amount, clamp=True)


# Sunward recipe codes whose sheets still call forged_plates: they keep the old finish (painted rivets). Issue 3794: the bomber
# SB4 moved to forged scale (its old strakes could not reach the detail floor, 0.204 albedo and 1.16 deg relief at 4096);
# the fighter SF3 keeps its strakes, which read better on the thin blade than forged scale did (0.165 in the cloud bake).
OLD_STRAKES = frozenset(('voidsworn_SF3',))
# Issue 3794: the old finish carries the forged finish's hammered tone in the iron (colour_grain, issue 3155 run 2), at a
# finer scale than the capitals' 75 because a strike craft's plates fill far more of its unit length; SF3 0.213 to 0.226 in
# the cloud 2048 bake. Its painted rivets stay. Issue 3829: deeper (0.30 to 0.45) once the half-sun plaque left SF3's deck,
# because cloud 4096 read 0.235, too thin a margin over the 0.230 floor for a GPU bake (2048: 0.232 to 0.246).
# Issue 4574: calmed from 0.45 to 0.11 with the rest of the fleet (CALM below); today's Sunward albedo floor is 0.060.
OLD_STRAKES_TONE = dict(colour_grain=.11, colour_grain_scale=150.)

# Issue 4574 (Ryan's Option C pick, about 75 percent less weathering): the plate step, the coat's roughness variation and the
# soot on the body iron. The hammered tone (colour_grain) is set per ship size in for_ship. V16_37 keeps its approved finish.
CALM = dict(span=.08, coat_roughness=.05, grime=dict(siron=.14, siron_gun=.15))


def _calm_zones():
    """A copy of ZONES with the calm grime; the module's own table keeps the approved Vigil's values."""
    return {**ZONES, **{zone: dict(ZONES[zone], grime=grime) for zone, grime in CALM['grime'].items()}}


def _hammer_lights():
    """Bake-only point sources in the length-one recipe frame. No ambient fill."""
    def pool(x, y, z, watts, reach):
        return dict(position=(x / 21., y / 21., z / 21.), color=(1., .26, .046),
                    energy=watts, radius=.0016, cutoff=reach / 21.)

    # Just outboard of each gallery brow, grazing the adjacent gun collar.
    lights = [pool(x, y, .69, .00065, .56) for x, y in
              ((2.37, 2.91), (-.42, 3.04), (1.03, -2.97), (-1.97, -3.12))]
    for side in (-1, 1):
        lights.append(pool(3.78, side * .51, 1.18, .00018, .29))  # command blister
        for x in (-4.83, -6.78):
            lights.append(pool(x, side * .65, 1.26, .00045, .47))  # hearth to radiator roots
    # Inside each bell, above the central plug and clear of the four diagonal vanes.
    for y, r in ((0, .725), (-1.53, .62), (1.53, .62)):
        lights.append(pool(-10.494 + .66 * r, y, -.10 + .40 * r, .00030, .39))
    return tuple(lights)


VIGIL_CODES = frozenset(('V16_37', 'vs_penitent_g', 'vs_penitent_l'))
_HULL_NUMBER_CODE = {'V16_37': 'V16', 'vs_penitent_g': 'V16', 'vs_penitent_l': 'V16'}


def for_ship(code):
    """Forged scale's finish (2851 r22, Ryan's R547 OK Dec 6 2026) for every Sunward hull: the modeled lames and courses
    carry the shading, so no painted rivets, the hammered grain and the interlocking light and dark plates (issue 3155: an
    approval gated to one hull never rolls out, the 3018 lesson). Only the Vigil's decal stations stay its own (they aim at
    its calm plates). Unknown or missing codes keep the plain stack, and so do the hulls still built with the old straight
    strakes (OLD_STRAKES: their geometry has no lames, so they keep their painted rivets until they are rebuilt; Artoo on
    PR 3159)."""
    from functools import partial
    from types import SimpleNamespace

    if not code:
        return None
    if code in OLD_STRAKES:
        return SimpleNamespace(**{**globals(), 'ZONES': _calm_zones(),
                                  'LAYERS': dict(LAYERS, **OLD_STRAKES_TONE, coat_roughness=CALM['coat_roughness'])})

    # run 22 (Neon's r21 look: the relief floor passed by 0.004 deg): a deeper, broader hammered and rolled breakup in the
    # Vigil's iron (the grain layer's normal only; no colour, no seams), so grazing light breaks up on the broad plates
    # issue 3155 run 2: a hammered tone in the iron itself at the hammer-blow scale (colour_grain, the Navy's 1413 layer, at
    # a scale the 1024 detail check resolves; the finer 320 grain stays the relief), so a broad forged plate is never one
    # flat value. Real forging variation, no painted seams or rivets.
    layers = dict(LAYERS, grain=.80, grain_scale=320., rivets=0, scuff=.24, scuffs_on_edges=True,
                  parts_patchwork=1.0, colour_grain=.06, colour_grain_scale=75.,
                  coat_roughness=CALM['coat_roughness'])
    panels, zones = partial(vigil_panel_nodes, span=CALM['span']), _calm_zones()
    if code == 'voidsworn_SB4':
        # issue 3794: the bomber's lames are cut at craft size (forged_scale min_scale), so its plates are a large share of
        # its length; the same hammered tone at a finer scale and a little deeper (0.229 to 0.24 in the cloud 2048 bake);
        # issue 3829: deeper again (0.32 to 0.46), cloud 4096 read 0.243, thin over the 0.230 floor (2048: 0.261)
        # issue 4574: calmed from 0.46 to 0.12
        layers = dict(layers, **dict(OLD_STRAKES_TONE, colour_grain=.12))
    if code in VIGIL_CODES:
        # the approved Vigil (2851 r22/r23, R547) keeps its recipe exactly: it passes the floor without the lift (0.246),
        # and the lift showed as a faint mottle in the no-drift crops (Artoo on b99ed299; board/1207/3155r2)
        # issue 4574: the calm coat and grime are undone here too, so its paint does not move
        layers = dict(layers, colour_grain=0., coat_roughness=LAYERS['coat_roughness'])
        panels = partial(vigil_panel_nodes, span=.08, seat=.58, lip_gain=.12)
        zones = ZONES
    # Only a named Wave 4 production recipe gets this profile. Keep the legacy code-only look.
    from pathlib import Path
    stem = Path(os.environ.get('R209_SHIP', '')).stem
    if (not (os.environ.get('R209_LOOK_VARIANT') or os.environ.get('R209_PAINT_VARIANT'))
            and (stem, code) in (('voidsworn_S10', 'V16_37'), ('voidsworn_S10_gunship', 'vs_penitent_g'),
                        ('voidsworn_S10_lance', 'vs_penitent_l'), ('voidsworn_S11', 'V15_37'),
                        ('voidsworn_V18', 'V18_51'), ('voidsworn_S8', 'V1b_r_23'),
                        ('voidsworn_S9O', 'V14_23'))):
        # The reference's 43-byte bare specks are not a safe floor for broad iron or exposed wear.
        layers.update(rough_floor=113 / 255, bare_roughness=113 / 255, rough_grain=.035,
                      coat_roughness=0., mottle_range=0.)
        zones = {name: dict(z) for name, z in zones.items()}
        for name, z in zones.items():
            if name == 'siron' or name.startswith('siron_'):
                z['rough'] = (149 if name == 'siron_engine' else 135) / 255
            elif name == 'siron2' or name.startswith('siron2_'):
                z['rough'] = .66
            elif name == 'sworn' or name.startswith('sworn_'):
                z.update(rough=137 / 255, metal=.84)
            elif name in ('sbronze', 'sun_bronze', 'sun_gold'):
                z['rough'] = .46
        # Use this sheet's glow objects. The Hammer light array is tied to the anchor geometry.
        return SimpleNamespace(**{**globals(), 'LAYERS': layers, 'ZONES': zones, 'panel_nodes': panels,
                                  'hull_bump_distance': lambda _: .0014, 'AO_FLOOR': 71 / 255,
                                  'BEVEL_NORMAL': True, 'EMISSIVE_ATLAS': True, 'PARTS_EMISSIVE_ATLAS': True,
                                  'BASE_COLOR_FACTOR': {'hull': (0.25, 0.25, 0.25), 'parts': (0.31, 0.31, 0.31)},
                                  'DECALS': vigil_decals() if code in VIGIL_CODES else DECALS})
    pilot = {}
    if code == 'V17_37' and os.environ.get('R209_STAGE1') == '1':
        pilot.update(BEVEL_NORMAL=True, EMISSIVE_ATLAS=True, PARTS_EMISSIVE_ATLAS=True, SELF_LIGHTS=_hammer_lights())
    return SimpleNamespace(**{**globals(), **pilot, 'LAYERS': layers, 'ZONES': zones, 'panel_nodes': panels,
                              'hull_bump_distance': lambda _: .0014,
                              'DECALS': vigil_decals() if code in VIGIL_CODES else DECALS})


# Run 22 (Neon's r21 look): on the Vigil the hull number sat across two lame steps and the heat-shed marks across a band.
# Run 23 adds the half-sun crest (below).
# The sheet now carries calm plates for them (voidsworn_S10.py NAME_PAD, HEAT_PADS); these stations aim the two rules at those
# plates, as shares of the hull's own box (x from the bow, z up the side) and y in ship lengths, the way place_decals reads
# them. Measured on the run 22 build: hull box x 6.312 to -6.454, z -1.150 to 1.159, ship 14.485 long.
VIGIL_DECAL_AT = {
    # (run 23's half-sun crest station is gone: issue 3829 models the insignia, warm_shell._sun_plaque)
    'hull number': dict(x=(.112, .104, .120, .098, .126), z=(.478, .500)),
    'heat-shed marks port': dict(x=(.651, .648, .654), y=(.0435, .0430, .0440)),
    'heat-shed marks starboard': dict(x=(.651, .648, .654), y=(-.0435, -.0430, -.0440)),
}


# Issue 3829: the Vigil's two bow blades run past the old hull face to the point, so its hull box now reaches x 7.257 (it was
# 6.312; the stern stays -6.454). place_decals reads x as a share of that box, so every Vigil station is carried over to the
# new box unchanged in the world: x_new = (7.257 - (6.312 - x_old * 12.766)) / 13.711.
VIGIL_BOX_OLD = (6.312, -6.454)
VIGIL_BOX = (7.557, -6.454)


def _vigil_x(x):
    (a0, b0), (a1, b1) = VIGIL_BOX_OLD, VIGIL_BOX
    return round((a1 - (a0 - x * (a0 - b0))) / (a1 - b1), 4)


def vigil_decals():
    out = []
    for r in DECALS:
        r = dict(r, **VIGIL_DECAL_AT.get(r['name'], {}))
        out.append(dict(r, x=tuple(_vigil_x(x) for x in r['x'])))
    return out


def vigil_panel_nodes(c, col, amount, families=None, cells=None, span=.28, seat=.86, lip_gain=.22):
    """Keep the satin iron values and shade only modeled plates and recesses."""
    from paint_stack import node, math_, mixc, mulc, ramp

    nt = c.nt
    plates = node(nt, 'ShaderNodeAttribute', attribute_type='GEOMETRY',
                  attribute_name='ps_authored_panels').outputs['Fac']
    island = c.geo.outputs['Random Per Island']
    # A small value change per real plate, not alternating blocks of paint (issue 3155 run 2: .08 to .16; issue 2910 r2:
    # .24 with crisper bevel lip and deeper soot seat so Hearth's wide carrier flanks hold forged contrast above 0.245+)
    step = math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', island, .5), span)
    col = mulc(nt, col, math_(nt, 'ADD', 1, math_(nt, 'MULTIPLY', plates, step)))
    # Darken occluded seats and expose a little bare iron on the actual cut
    # lips. Broad plate faces keep the same value and get no painted seam.
    # Run 20 (Neon's r19 look): the bare-iron lip was a pale halo round every light strake, so the courses read as
    # separate plaques; a thinner lip and darker seats let the light and dark strakes interlock like the Hammer's.
    cavity = ramp(nt, c.ao, .97, .82)
    lip = math_(nt, 'MULTIPLY', ramp(nt, c.edge, .30, .75), math_(nt, 'SUBTRACT', 1, cavity))
    col = mixc(nt, col, BARE, math_(nt, 'MULTIPLY', lip, lip_gain * amount))
    cavity = math_(nt, 'MULTIPLY', cavity, seat * amount)   # deeper carbon-soot seats under each lap and flute
    col = mixc(nt, col, GRIME, cavity)
    return col, None


# ------------------------------------------------------------------------------------------------------------ the light
# sunward.md 5. Nothing on the intact ship crosses the game's 0.8 glow threshold (godot/render/look.gd): the values below are the
# brightest linear channel of each light's emission colour times its strength, read as absolute values against 0.8, the way
# the Hullbreaker lamps are written (0.77). Colours are the game's (godot/fx/faction_looks.json voidsworn engine and accent) and
# S8's ember samples; never blue light (no Sunward emissive has blue over green: the stack checks it, emissive_audit()).
THRESHOLD = 0.8
BELL_PEAK = .75        # the bell throats, deep-set so the bloom stays contained (sunward.md 5: about 0.75)
SPIRE_PEAK = .78       # the spire bar tips, just under the threshold (sunward.md 5: about 0.78)
FROST_PEAK = .72       # the frost running points on the blade's edge (Ryan at the swatch review: about 0.72)
WINDOW_PEAK = .62      # the ember window slits of the command deck (the builder's call: under the spires, never a second line)
VENT_PEAK = .45        # the heat louvres' ember recess (dim)
BORE_PEAK = .66        # the gun bores, turret lenses and turret radiator fins (ember deep in the bore)
# Every light but the frost points and the slits and louvres shares one emission map (shared/paint_stack.bake_engine_glow): the
# bell throat and lining (kind 0, the shared throat drawing in the game's engine colour), the spire fins (kind 1: deep at the
# root to hot at the tip, each spire its own) and the gun bores and lenses (kind 2). The map is baked at final brightness and
# the surface carries strength 1.0, so the map's brightest pixel is the light's brightest channel.
GLOW = ('glow', 'ember', 'embar', 'frost', 'sun_window', 'sun_tip')
GLOW_HULL = ('sun_window',)
# Issue 4404: the micro material slot of every zone, as micro_libs.json maps it (tools/recipe/make_micro_libs.py). None is a
# light. Only an "atlas": 2 ship reads this.
MICRO_BY_ZONE = {zone: slot for slot, zones in {
    0: 'siron siron2 siron_legacy dark siron_gun siron_engine siron_radiator siron2_gun siron2_engine siron2_radiator',  # forged iron
    2: 'sbronze sun_bronze sun_gold',  # brushed brass
    3: 'sworn sworn_gun sworn_engine sworn_radiator',  # heat dark steel
    None: 'glow ember embar frost sun_window sun_tip',  # lights
}.items() for zone in zones.split()}


def faction_look():
    p = os.path.join(REPO, 'godot', 'fx', 'faction_looks.json')
    d = json.load(open(p, encoding='utf-8'))
    return d.get(FACTION) or d.get('factions', {}).get(FACTION)


def _peak(col, peak):
    """a light colour scaled so its brightest channel is peak"""
    m = max(col) or 1.0; return tuple(float(c) * peak / m for c in col)


def frost_rgb():
    """the frost running point's colour: the game's voidsworn accent (0.8, 0.9, 1.0) with its blue held to its green, because
    the faction never shows blue light (factions.md; sunward.md 5 asks the builder to verify no blue over green; the kit's own
    frost row does the same). The point reads cool white, the ship's only cool light"""
    a = [float(c) for c in faction_look()['accent']]
    return (a[0], a[1], min(a[2], a[1]))


def ember_rgb():
    return tuple(float(c) for c in faction_look()['engine'])


GLOW_FLAT = dict(       # the flat lights (no map): name, colour, peak
    glow=('p3_window', lambda: _peak(ember_rgb(), WINDOW_PEAK)),
    ember=('p3_vent', lambda: _peak(ember_rgb(), VENT_PEAK)),
    embar=('p3_bore', lambda: _peak(lin_raw(SPIRE_MID), BORE_PEAK)),
    frost=('p3_frost', lambda: _peak(frost_rgb(), FROST_PEAK)),
    sun_window=('p3_sun_window', lambda: _peak((1., .52, .15), .68)),
    sun_tip=('p3_sun_tip', lambda: _peak((1., .48, .11), .78)),
)

# Armored warship viewport glass finish (smoked obsidian-bronze base, controlled glazing specular/coat) and 5-stop incandescent
# temperature ramp. Linear interpolation between stops guarantees B < G < R and peak <= 0.70 < THRESHOLD at every pixel.
SUN_WINDOW_PEAK = .70
SUN_WINDOW_GLASS = dict(
    base=(.012, .007, .003),
    rough=.15,
    spec=.58,
    coat=.26,
    coat_rough=.06,
)
SUN_WINDOW_RAMP = (
    (0.00, (.026, .008, .0015)),  # deep smoked obsidian-umber recessed glass shadow
    (0.22, (.190, .056, .008)),   # smoldering dark copper-bronze sill and corners
    (0.50, (.520, .210, .028)),   # rich molten honey-amber interior wash
    (0.78, (.680, .435, .115)),   # radiant incandescent warm gold interior light
    (1.00, (.700, .575, .285)),   # glowing pale champagne-ivory ceiling/filament core (<= 0.70, B < G < R)
)
# Issue 3953 (Ryan, Dec 14 2026, on the R547 game-light stills: "the color and approach for the radiators and vents really
# stands out and looks unfinished across all ships. It looks like single note patches of orange and yellow. Fix the sunward
# radiators first"). The spire crown grilles (sun_tip), the heat louvre beds and the turret bustle slots (ember on any part
# that is not an engine bell) and the vision slit glass (glow off an engine) leave the flat one-colour lights (GLOW_FLAT
# p3_sun_tip, p3_vent, p3_window) and join the emission map as
# ps_kind 4, a recessed furnace bed: charred near-black iron at the frame, jamb and fin walls, smouldering cherry-umber a
# little in, deep cherry, ember orange, molten amber at the core of the slot, each bed its own heat and hot spot. The bed's
# face-local coordinates come from glow_vertex (R across the face's short side, B along its long side, G the bed's own
# random), so a small slab and a long crown grade the same way. Linear interpolation between stops keeps B < G < R and the
# brightest channel at FURNACE_PEAK, under the 0.8 glow threshold, at every pixel.
FURNACE_PEAK = .68
FURNACE_RAMP = (
    (0.00, (.008, .0035, .0018)),  # charred black iron at the frame, jamb and fin walls (reads as the base, not as light)
    (0.18, (.050, .010, .0025)),   # smouldering cherry-umber just inside the edges and corners
    (0.40, (.200, .036, .0050)),   # deep cherry red, the recess walls
    (0.64, (.420, .105, .0120)),   # ember orange
    (0.86, (.580, .205, .0260)),   # molten amber-orange (never the pale butter of the old flat vents)
    (1.00, (.680, .300, .0520)),   # the hot core deep in the slot (<= FURNACE_PEAK, B < G < R)
)
# the bed's heat field: edges cool across the short side from EDGE_V[0] of the half-width out, along the long side from
# EDGE_U[0]; GAIN the bed-to-bed spread (the hottest bed reaches the core stop, the coolest GAIN[0] of it); MOTTLE the slow
# unevenness of the heat across one bed, so neighbouring slots never read as identical painted bars
FURNACE = dict(edge_v=(.08, 1.0), edge_u=(.40, 1.0), u_cool=.82, v_pow=1.7, gain=(.74, 1.0), mottle_scale=55.0, mottle=.22,
               hot_shift=.22, hot_gain=.16)
_SUN_WINDOW_PERMS = ((2, 1, 0), (1, 2, 0), (0, 2, 1), (2, 0, 1), (1, 0, 2), (0, 1, 2))
_SUN_WINDOW_TIERS = (0.04, 0.45, 0.85)
_SUN_LAMP_SLOTS = (0.94, 0.44, 0.74, 0.38, 0.96, 0.58, 0.84, 0.40, 0.70, 0.92, 0.50)


def sun_window_pane_seed(tag, pane_idx, panes, is_lamp=False):
    """Deterministic per-pane lighting seed in [0, 1] so neighboring panes and approach lamps always vary in warmth and depth."""
    h_tag = zlib.crc32(str(tag).encode('utf-8')) & 0xFFFFFFFF
    h_pane = zlib.crc32(f'{tag}:{pane_idx}'.encode('utf-8')) & 0xFFFFFFFF
    jitter = (h_pane % 1000) / 1000.0
    if is_lamp or panes <= 1:
        m = re.search(r'(\d+)$', str(tag))
        idx = int(m.group(1)) if m else (h_tag % len(_SUN_LAMP_SLOTS))
        slot = _SUN_LAMP_SLOTS[idx % len(_SUN_LAMP_SLOTS)]
        return float(min(0.98, max(0.12, slot + (jitter - 0.5) * 0.08)))
    perm = _SUN_WINDOW_PERMS[h_tag % len(_SUN_WINDOW_PERMS)]
    tier = perm[pane_idx % len(perm)]
    return float(_SUN_WINDOW_TIERS[tier] + jitter * 0.14)


def glow_material(zone, hull=False):
    """a flat light (no map): the ember window slits (glow on a slit), the heat louvres (ember on a vent), the frost running
    points (frost). Never named p3_glow (export7 names the first p3_glow material the ship's glow surface: the map's)"""
    name, f = GLOW_FLAT.get(zone, ('p3_' + zone, lambda: _peak(ember_rgb(), VENT_PEAK)))
    m = bpy.data.materials.new(name); m.use_nodes = True
    b = m.node_tree.nodes['Principled BSDF']; col = f()
    if zone == 'sun_window':
        b.inputs['Base Color'].default_value = (*SUN_WINDOW_GLASS['base'], 1)
        b.inputs['Roughness'].default_value = SUN_WINDOW_GLASS['rough']
        if 'Specular IOR Level' in b.inputs: b.inputs['Specular IOR Level'].default_value = SUN_WINDOW_GLASS['spec']
        if 'Coat Weight' in b.inputs: b.inputs['Coat Weight'].default_value = SUN_WINDOW_GLASS['coat']
        if 'Coat Roughness' in b.inputs: b.inputs['Coat Roughness'].default_value = SUN_WINDOW_GLASS['coat_rough']
    else:
        base = (.03, .03, .03) if zone == 'frost' else (col[0] * .04, col[1] * .04, col[2] * .04)
        b.inputs['Base Color'].default_value = (*base, 1); b.inputs['Roughness'].default_value = .6
    b.inputs['Emission Color'].default_value = (*col, 1); b.inputs['Emission Strength'].default_value = 1.0
    m['ps_glow'] = 1; m['rim_soft'] = 1; m['ps_peak'] = max(col)
    if hull:
        m['hull_surface'] = 1
    if zone == 'frost': m['ps_close'] = 'frost'
    return m


def _fallback_sun_window_ps_glow(o):
    """Compute per-island pane-local (v_local, seed, u_local, is_lamp) if a sun_window mesh lacks pre-authored ps_glow."""
    me = o.data
    n = len(me.vertices)
    col = np.zeros((n, 4), np.float32)
    if n == 0:
        return col
    W = np.array([tuple(o.matrix_world @ v.co) for v in me.vertices], np.float32)
    is_lamp = bool(o.get('sun_window_lamp')) or o.name.startswith('sun_flight_')
    # Partition vertices into connected mesh islands so multi-pane objects get per-pane local UVs and distinct seeds.
    parent = list(range(n))

    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x

    for poly in me.polygons:
        verts = poly.vertices
        if not verts:
            continue
        r0 = find(verts[0])
        for vi in verts[1:]:
            rv = find(vi)
            if rv != r0:
                parent[rv] = r0
    groups = {}
    for vi in range(n):
        groups.setdefault(find(vi), []).append(vi)
    islands = sorted(groups.values(), key=lambda idxs: float(W[idxs, 0].mean()))
    tag = o.name[:-len('_amber_panes')] if o.name.endswith('_amber_panes') else o.name
    panes = len(islands)
    for pane_idx, idxs in enumerate(islands):
        pts = W[idxs]
        span_x = float(pts[:, 0].max() - pts[:, 0].min())
        span_y = float(pts[:, 1].max() - pts[:, 1].min())
        u_axis = 0 if span_x >= span_y else 1
        u_vals = (pts[:, u_axis] - pts[:, u_axis].min()) / max(float(pts[:, u_axis].max() - pts[:, u_axis].min()), 1e-6)
        v_vals = (pts[:, 2] - pts[:, 2].min()) / max(float(pts[:, 2].max() - pts[:, 2].min()), 1e-6)
        seed = sun_window_pane_seed(tag, pane_idx, panes, is_lamp=is_lamp)
        for k, vi in enumerate(idxs):
            col[vi] = (float(v_vals[k]), seed, float(u_vals[k]), 1.0 if is_lamp else 0.0)
    return col


# issue 3953: the zones drawn as a recessed furnace bed (ps_kind 4) when they sit on any part but an engine bell (the bell's
# ember lining, throat and plug stay the shared throat drawing): the spire crown grilles and craft cap markers (sun_tip), the
# heat louvre beds and the turret bustle slots (ember), and the ember-lit glass of the armoured vision slits and gun sights
# (glow: the Hearth's command slits read as the same flat pale rectangles in Ryan's V18 crop)
FURNACE_ZONES = ('ember', 'sun_tip', 'glow')


def _furnace_vertex(o):
    """issue 3953: the per-vertex inputs of a furnace bed (ps_kind 4). Every face gets its own vertices (the bed's mesh is split
    along every edge, which changes nothing a flat-shaded slab shows), so each face carries coordinates in its own plane: R
    across the face's short side and B along its long side (0..1 over the bed's extent on those axes), G the bed's own random,
    A 0. A bed is one connected island of the object (a louvre's back plate, one bustle slot, one crown grille); its axes are
    the island's principal axes, so a bed set on a slanted facet or a turning turret grades the same as one on a flat deck.
    The coordinates are an affine function of position on each face, so the bake interpolates them exactly and the shader's
    falloff (furnace_nodes) is evaluated per texel, as sun_window_nodes does for a pane"""
    import bmesh
    me = o.data
    MW = o.matrix_world
    bm = bmesh.new(); bm.from_mesh(me)
    bm.verts.ensure_lookup_table(); bm.faces.ensure_lookup_table()
    parent = list(range(len(bm.verts)))

    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x
    for f in bm.faces:
        r0 = find(f.verts[0].index)
        for v in f.verts[1:]:
            rv = find(v.index)
            if rv != r0:
                parent[rv] = r0
    W = np.array([tuple(MW @ v.co) for v in bm.verts], np.float64)
    islands = {}
    for f in bm.faces:
        islands.setdefault(find(f.verts[0].index), []).append(f)
    N3 = MW.to_3x3().inverted_safe().transposed()
    face_uv = {}
    for k, (root, faces) in enumerate(sorted(islands.items(), key=lambda kv: tuple(W[kv[0]]))):
        idx = sorted({v.index for f in faces for v in f.verts})
        P_ = W[idx]
        c = P_.mean(0)
        if len(idx) >= 3:
            _, axes = np.linalg.eigh(np.cov((P_ - c).T) + np.eye(3) * 1e-12)
        else:
            axes = np.eye(3)
        axes = axes.T                                   # rows: the island's principal axes
        proj = (P_ - c) @ axes.T
        lo, ext = proj.min(0), np.maximum(proj.max(0) - proj.min(0), 1e-9)
        seed = (zlib.crc32(f'{o.name}:{k}'.encode('utf-8')) % 10007) / 10007.0
        for f in faces:
            n = np.array(tuple((N3 @ f.normal).normalized()), np.float64)
            a = int(np.argmax(np.abs(axes @ n)))        # the axis the face looks along
            inplane = [i for i in range(3) if i != a]
            lng, sht = sorted(inplane, key=lambda i: -ext[i])
            face_uv[f] = (axes, c, lo, ext, lng, sht, seed)
    bmesh.ops.split_edges(bm, edges=bm.edges[:])
    bm.verts.index_update(); bm.verts.ensure_lookup_table()
    col = np.zeros((len(bm.verts), 4), np.float32)
    for f in bm.faces:
        axes, c, lo, ext, lng, sht, seed = face_uv[f]
        for v in f.verts:
            q = (np.array(tuple(MW @ v.co), np.float64) - c) @ axes.T
            col[v.index] = (float((q[sht] - lo[sht]) / ext[sht]), seed, float((q[lng] - lo[lng]) / ext[lng]), 0.0)
    bm.to_mesh(me); bm.free(); me.update()
    return np.clip(col, 0.0, 1.0)


def glow_vertex(o):
    """the per-vertex inputs of a light on the map that is not an engine bell (shared bake_engine_glow calls this): colour
    attribute ps_glow R the height up a spire (0 its root, 1 its tip), G the light's own random, B the place out along a fin (0
    at the spire's column, 1 at the fin's edge), A fore and aft along the spire (issue 3953); for sun_window: R pane v_local (0 sill, 1 visor), G per-pane lighting seed,
    B pane u_local (0..1 across each pane), A lamp mode (1 Hearth approach lamp, 0 flank viewport); for a furnace bed (issue
    3953): R across the face's short side, G the bed's random, B along its long side; float attribute ps_kind
    1 a radiator spire's fins, 2 a gun bore, turret lens or turret radiator fin, 3 a Sunward armored window or lamp pane,
    4 a furnace bed (spire crown grille, heat louvre bed, turret bustle slot)"""
    me = o.data
    zone = o.get('emissive_zone') or (me.materials[0].name if me.materials and me.materials[0] is not None else '')
    if zone.split('.')[0] in FURNACE_ZONES and o.get('part_kind') != ENGINE_GLOW['kind']:
        col = _furnace_vertex(o)        # splits the mesh first: the attributes below are made on the split mesh
        if me.color_attributes.get('ps_glow') is None: me.color_attributes.new('ps_glow', 'FLOAT_COLOR', 'POINT')
        if me.attributes.get('ps_kind') is None: me.attributes.new('ps_kind', 'FLOAT', 'POINT')
        me.color_attributes['ps_glow'].data.foreach_set('color', col.ravel())
        me.attributes['ps_kind'].data.foreach_set('value', np.full(len(me.vertices), 4.0, np.float32))
        if o.get('ps_close') is None: o['ps_close'] = 'furnace'
        return
    has_uv = bool(o.get('sun_window_uv')) and me.color_attributes.get('ps_glow') is not None
    # every attribute is made first and only then looked up again by name and written in one call each (adding an attribute
    # moves the mesh's attribute storage; a handle taken before it crashed Blender 4.5 on Ryan's PC, issue 642)
    if me.color_attributes.get('ps_glow') is None: me.color_attributes.new('ps_glow', 'FLOAT_COLOR', 'POINT')
    if me.attributes.get('ps_kind') is None: me.attributes.new('ps_kind', 'FLOAT', 'POINT')
    n = len(me.vertices)
    if zone == 'sun_window':
        if o.get('ps_close') is None: o['ps_close'] = 'window'
        if not has_uv or len(me.color_attributes['ps_glow'].data) != n:
            col = _fallback_sun_window_ps_glow(o)
            me.color_attributes['ps_glow'].data.foreach_set('color', col.ravel())
        me.attributes['ps_kind'].data.foreach_set('value', np.full(n, 3.0, np.float32))
        return
    rnd = (sum(ord(c) for c in o.name) * 0.61803) % 1.0
    col = np.zeros((n, 4), np.float32); col[:, 1] = rnd
    spire = o.get('part_kind') == 'radiator'
    if spire:
        W = np.array([tuple(o.matrix_world @ v.co) for v in me.vertices], np.float32)
        col[:, 0] = (W[:, 2] - W[:, 2].min()) / max(float(W[:, 2].max() - W[:, 2].min()), 1e-6)
        cy = (W[:, 1].max() + W[:, 1].min()) / 2; ry = max(float(np.abs(W[:, 1] - cy).max()), 1e-6)
        col[:, 2] = np.abs(W[:, 1] - cy) / ry          # B: out along the fin from the spire's column (0) to the fin's edge (1)
        # A (issue 3953): fore and aft along the spire (0 aft end, 1 fore end), so the core cools toward its iron posts and a
        # core seen side on (B 1 the whole face, the open-fin carrier stacks) is never one flat orange band
        col[:, 3] = (W[:, 0] - W[:, 0].min()) / max(float(W[:, 0].max() - W[:, 0].min()), 1e-6)
        if o.get('ps_close') is None: o['ps_close'] = 'spire'
    else:
        col[:, 0] = .5
    me.color_attributes['ps_glow'].data.foreach_set('color', col.ravel())
    me.attributes['ps_kind'].data.foreach_set('value', np.full(n, 1.0 if spire else 2.0, np.float32))


def _ramp_to(col, peak, stops):
    """a throat ramp in the game's engine colour, its top at peak: (position, fraction of the top)"""
    top = _peak(col, peak)
    return [(p, tuple(c * k ** g for c, g in zip(top, (1.0, 1.6, 2.4)))) for p, k in stops]


# the bell throat (factions.md: big bells, ember orange, deep-set): the shared throat drawing (shared/paint_stack._throat_glow,
# the Hullbreakers' hot core on the axis, the plug hottest, hot spots, soot streaks, the lining dark toward the lip, each engine
# its own), in the game's Sunward engine colour, its top held to BELL_PEAK
ENGINE_GLOW = dict(kind='engine', zones=('glow', 'ember'), disc=('glow',), plug=(), extra_zones=('embar', 'sun_window', 'ember', 'sun_tip', 'glow'), res_frac=.5,
                   core_reach=(.70, 1.6), lining_gain=.60, lining_falloff=2.0, hotspot_scale=700.0, hotspot=(.56, .70),
                   hotspot_gain=.30, streaks=14.0, soot=(.52, .70), soot_gain=.45, bright=(.70, 1.10), hue_shift=.20, strength=1.0,
                   base=(.02, .012, .008),
                   hull_base=SUN_WINDOW_GLASS['base'], hull_rough=SUN_WINDOW_GLASS['rough'],
                   hull_spec=SUN_WINDOW_GLASS['spec'], hull_coat=SUN_WINDOW_GLASS['coat'],
                   hull_coat_rough=SUN_WINDOW_GLASS['coat_rough'])
# Ryan, Nov 20 2026 on the Warden ("fix ember glow"): the light is the spire's heat core, lit the full height under the iron ribs
# (parts.radiator glow='slats'), so the root keeps .45 of the tip and the old fore-and-aft bar stripes are only a faint
# unevenness, never dark gaps across the core.
# Ryan, Nov 20 2026 13:43 UTC, on the Board card of S8 today beside a brighter mock-up: "A bit brighter". The tip stays at
# SPIRE_PEAK (under the 0.8 glow threshold, no halo); the rest of the core comes up toward it: the root .70 of the tip (was
# .45), the fins cool less toward their edges (.50, was .80), less fin-to-fin flicker (.15, was .30) and less striping (.06,
# was .12). The mean lit level of a spire rises about 1.5 times (.49 to .73 of the peak). Every Sunward spire takes it.
SPIRE = dict(curve=.9, edge=.50, bright=(.94, 1.0), flicker_scale=90.0, flicker=.15, root=.70, bar_pitch=.0045, bar_gap=(.55, .80),
             gap_dark=.06, ends=(.40, 1.0, .62), mottle=(.55, .50, .70), mottle_band=(.24, .64), mottle_scale=(3.3, 2.4))
# issue 3953 (Ryan, Dec 14: "single note patches of orange"): ends, the core's fore-and-aft cooling: from ends[0] of the half
# length out to the end the core loses up to ends[2] of its heat, hottest mid-length, charred toward the iron posts (the slatted
# spires hide most of their core's ends behind the posts, so their front view keeps R347's level); mottle, how far the slow
# heat mottle cools (at its coolest patch) the height-driven colour, the level, and the colour toward dark cherry (the root
# half of a core sits at the deep ember, so the cherry shift is what moves it there), mottle_band the noise range mapped onto
# it, mottle_scale its size fore and aft and up the stack (a few patches per spire)


def node_sep(nt, vec, H):
    """the x (fore and aft) of a position socket"""
    n = H['node'](nt, 'ShaderNodeSeparateXYZ'); nt.links.new(vec, n.inputs[0]); return n.outputs[0]


def sun_window_nodes(nt, r, e, d, a, tc, H):
    """Layered recessed armored warship glass shader (ps_kind = 3.0), scale-independent in pane-local (r=v, e=seed, d=u, a=lamp).
    Shared verbatim by Stage 5 bake_engine_glow and warm_shell preview PBR so close-up proofs match Godot bakes 1:1."""
    node, math_, ramp = H['node'], H['math_'], H['ramp']

    # Pane edge distances: 0 at center, 1 right against iron mullions / embrasure jambs / sill / visor.
    edge_u = math_(nt, 'ABSOLUTE', math_(nt, 'SUBTRACT', math_(nt, 'MULTIPLY', d, 2.0), 1.0))
    edge_v = math_(nt, 'ABSOLUTE', math_(nt, 'SUBTRACT', math_(nt, 'MULTIPLY', r, 2.0), 1.0))

    # Scale-independent interior atmosphere & horizontal deck/console shadow variation in pane-local coordinates.
    pvec = node(nt, 'ShaderNodeCombineXYZ')
    nt.links.new(math_(nt, 'ADD', math_(nt, 'MULTIPLY', d, 2.8), math_(nt, 'MULTIPLY', e, 17.3)), pvec.inputs[0])
    nt.links.new(math_(nt, 'ADD', math_(nt, 'MULTIPLY', r, 2.2), math_(nt, 'MULTIPLY', e, 29.7)), pvec.inputs[1])
    nt.links.new(math_(nt, 'MULTIPLY', e, 13.1), pvec.inputs[2])
    n_soft = H['noise'](pvec.outputs[0], 2.6, 3, .55)

    bvec = node(nt, 'ShaderNodeCombineXYZ')
    nt.links.new(math_(nt, 'ADD', math_(nt, 'MULTIPLY', d, 1.4), math_(nt, 'MULTIPLY', e, 11.7)), bvec.inputs[0])
    nt.links.new(math_(nt, 'ADD', math_(nt, 'MULTIPLY', r, 4.6), math_(nt, 'MULTIPLY', e, 7.3)), bvec.inputs[1])
    nt.links.new(math_(nt, 'MULTIPLY', e, 19.3), bvec.inputs[2])
    n_bar = H['noise'](bvec.outputs[0], 2.2, 2, .45)

    # --- Mode 1: Flank 3-pane armored viewports (a < 0.5) ---
    # Vertical lighting: darkened top tucked under cantilevered bronze blast visor overhang (r > 0.74), glowing warm
    # upper-mid interior light band peeking cleanly beneath the transom bar (r ~ 0.44..0.62), falling through honey-amber
    # into smoldering copper-bronze and deep deck shadow along the lower sill (r -> 0).
    rise = ramp(nt, r, .04, .56)
    visor_shade = math_(nt, 'SUBTRACT', 1.0, math_(nt, 'MULTIPLY', ramp(nt, r, .74, .99), .68))
    v_env = math_(nt, 'MULTIPLY', math_(nt, 'ADD', .14, math_(nt, 'MULTIPLY', rise, .86)), visor_shade)

    # Deterministic per-pane off-center interior overhead sconce / deck lamp pool.
    e_u = math_(nt, 'FRACT', math_(nt, 'ADD', math_(nt, 'MULTIPLY', e, 3.73), .19))
    e_v = math_(nt, 'FRACT', math_(nt, 'ADD', math_(nt, 'MULTIPLY', e, 5.17), .31))
    u_hot = math_(nt, 'ADD', .28, math_(nt, 'MULTIPLY', e_u, .44))
    r_hot = math_(nt, 'ADD', .46, math_(nt, 'MULTIPLY', e_v, .16))
    du_h = math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', d, u_hot), 1.45)
    dv_h = math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', r, r_hot), 1.85)
    dist_h = math_(nt, 'SQRT', math_(nt, 'ADD', math_(nt, 'MULTIPLY', du_h, du_h), math_(nt, 'MULTIPLY', dv_h, dv_h)))
    hotspot = math_(nt, 'SUBTRACT', 1.0, ramp(nt, dist_h, .08, .88))

    # Deep recess mullion/jamb vignette and tight 4-corner pocket shadow.
    jamb_vig = math_(nt, 'SUBTRACT', 1.0, math_(nt, 'MULTIPLY', ramp(nt, edge_u, .45, 1.0), .58))
    eu2 = math_(nt, 'MULTIPLY', edge_u, edge_u)
    ev2 = math_(nt, 'MULTIPLY', edge_v, edge_v)
    corner_vig = math_(nt, 'SUBTRACT', 1.0, math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', eu2, ev2), .35))

    # Subtle lower-deck console/bulkhead shadow bar and interior atmospheric depth so glass feels deeply inhabited.
    low_band = math_(nt, 'SUBTRACT', 1.0, ramp(nt, r, .16, .38))
    console_dip = math_(nt, 'SUBTRACT', 1.0, math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', low_band, ramp(nt, n_bar, .28, .72)), .36))
    atmo_mod = math_(nt, 'ADD', .84, math_(nt, 'MULTIPLY', ramp(nt, n_soft, .22, .78), .28))
    interior_mod = math_(nt, 'MULTIPLY', console_dip, atmo_mod)

    raw_vp = math_(nt, 'ADD', math_(nt, 'MULTIPLY', v_env, .46),
                   math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', hotspot, visor_shade), .62))
    raw_vp = math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', raw_vp, jamb_vig),
                   math_(nt, 'MULTIPLY', corner_vig, interior_mod))
    tier_gain = math_(nt, 'ADD', .24, math_(nt, 'MULTIPLY', e, .94))
    heat_vp = math_(nt, 'MULTIPLY', raw_vp, tier_gain, clamp=True)

    # --- Mode 2: Hearth caged approach lamps (a > 0.5) ---
    # Focused incandescent warm-ivory/champagne-gold filament core inside the central reflector, grading smoothly through
    # warm gold and honey-amber reflector spill into deep copper-umber cage corners, with distinct warmth along the row.
    e_lu = math_(nt, 'FRACT', math_(nt, 'ADD', math_(nt, 'MULTIPLY', e, 4.31), .11))
    u_c = math_(nt, 'ADD', .47, math_(nt, 'MULTIPLY', e_lu, .06))
    dx_l = math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', d, u_c), 1.38)
    dy_l = math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', r, .54), 1.95)
    rad_l = math_(nt, 'SQRT', math_(nt, 'ADD', math_(nt, 'MULTIPLY', dx_l, dx_l), math_(nt, 'MULTIPLY', dy_l, dy_l)))
    core_l = math_(nt, 'SUBTRACT', 1.0, ramp(nt, rad_l, .05, .52))
    bowl_l = math_(nt, 'SUBTRACT', 1.0, ramp(nt, rad_l, .18, 1.24))
    lamp_visor = math_(nt, 'SUBTRACT', 1.0, math_(nt, 'MULTIPLY', ramp(nt, r, .76, 1.0), .54))
    lamp_u_edge = math_(nt, 'SUBTRACT', 1.0, math_(nt, 'MULTIPLY', ramp(nt, edge_u, .58, 1.0), .48))
    lamp_sill = math_(nt, 'SUBTRACT', 1.0, math_(nt, 'MULTIPLY', ramp(nt, math_(nt, 'SUBTRACT', 1.0, r), .72, 1.0), .42))
    flute = math_(nt, 'ADD', .94, math_(nt, 'MULTIPLY', math_(nt, 'SINE', math_(nt, 'MULTIPLY', r, 18.85)), .06))
    lamp_gain = math_(nt, 'ADD', .72, math_(nt, 'MULTIPLY', e, .38))
    raw_lamp = math_(nt, 'ADD', math_(nt, 'MULTIPLY', core_l, .64), math_(nt, 'MULTIPLY', bowl_l, .48))
    raw_lamp = math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', raw_lamp, lamp_visor),
                     math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', lamp_u_edge, lamp_sill), flute))
    heat_lamp = math_(nt, 'MULTIPLY', raw_lamp, lamp_gain, clamp=True)

    is_lamp = math_(nt, 'GREATER_THAN', a, .5)
    heat = math_(nt, 'ADD', heat_vp, math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', heat_lamp, heat_vp), is_lamp), clamp=True)

    cr = node(nt, 'ShaderNodeValToRGB')
    cr.color_ramp.interpolation = 'LINEAR'
    for idx, (pos, col) in enumerate(SUN_WINDOW_RAMP):
        el = cr.color_ramp.elements[idx] if idx < 2 else cr.color_ramp.elements.new(pos)
        el.position = pos
        el.color = (*col, 1.0)
    nt.links.new(heat, cr.inputs['Fac'])
    return cr.outputs['Color']


def configure_sun_window_material(mat):
    """Build the Cycles preview material for sun_window using the exact same sun_window_nodes graph and glass finish as Stage 5."""
    if mat is None:
        return None
    r209 = os.path.normpath(os.path.join(HERE, '..', '..', 'r209'))
    if r209 not in sys.path:
        sys.path.insert(0, r209)
    from paint3 import node, math_, mixc, mulc, ramp
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    outn = node(nt, 'ShaderNodeOutputMaterial')
    bs = node(nt, 'ShaderNodeBsdfPrincipled')
    nt.links.new(bs.outputs[0], outn.inputs[0])
    bs.inputs['Base Color'].default_value = (*SUN_WINDOW_GLASS['base'], 1.0)
    bs.inputs['Metallic'].default_value = 0.0
    bs.inputs['Roughness'].default_value = SUN_WINDOW_GLASS['rough']
    if 'Specular IOR Level' in bs.inputs:
        bs.inputs['Specular IOR Level'].default_value = SUN_WINDOW_GLASS['spec']
    if 'Coat Weight' in bs.inputs:
        bs.inputs['Coat Weight'].default_value = SUN_WINDOW_GLASS['coat']
    if 'Coat Roughness' in bs.inputs:
        bs.inputs['Coat Roughness'].default_value = SUN_WINDOW_GLASS['coat_rough']
    at = node(nt, 'ShaderNodeAttribute', attribute_type='GEOMETRY', attribute_name='ps_glow')
    sp = node(nt, 'ShaderNodeSeparateColor')
    nt.links.new(at.outputs['Color'], sp.inputs[0])
    r, e, d, a = sp.outputs[0], sp.outputs[1], sp.outputs[2], at.outputs['Alpha']
    tc = node(nt, 'ShaderNodeTexCoord')

    def noise(vec, scale, detail=3, rough=.6):
        n = node(nt, 'ShaderNodeTexNoise')
        n.inputs['Scale'].default_value = scale
        n.inputs['Detail'].default_value = detail
        n.inputs['Roughness'].default_value = rough
        nt.links.new(vec, n.inputs['Vector'])
        return n.outputs['Fac']

    H = dict(node=node, math_=math_, ramp=ramp, mixc=mixc, mulc=mulc, noise=noise)
    col = sun_window_nodes(nt, r, e, d, a, tc, H)
    nt.links.new(col, bs.inputs['Emission Color'])
    bs.inputs['Emission Strength'].default_value = ENGINE_GLOW['strength']
    return mat


def furnace_nodes(nt, r, e, d, H):
    """issue 3953: the recessed furnace bed (ps_kind 4) in its own face-local frame (r across the short side, d along the long
    side, e the bed's random): dark at the frame, jambs and fin walls, the heat rising across the slot to a hot core a little off
    centre along it (each bed its own place and heat), a slow mottle so no two slots are the same bar; FURNACE_RAMP colours it"""
    node, math_, ramp = H['node'], H['math_'], H['ramp']
    F = FURNACE
    ev = math_(nt, 'ABSOLUTE', math_(nt, 'SUBTRACT', math_(nt, 'MULTIPLY', r, 2.0), 1.0))
    centre = math_(nt, 'ADD', .5, math_(nt, 'MULTIPLY', math_(nt, 'SUBTRACT', math_(nt, 'FRACT', math_(nt, 'MULTIPLY', e, 7.31)), .5),
                                        F['hot_shift']))
    eu = math_(nt, 'MULTIPLY', math_(nt, 'ABSOLUTE', math_(nt, 'SUBTRACT', d, centre)), 2.0)
    across = math_(nt, 'POWER', math_(nt, 'SUBTRACT', 1.0, ramp(nt, ev, F['edge_v'][0], F['edge_v'][1])), F['v_pow'])
    along = math_(nt, 'SUBTRACT', 1.0, math_(nt, 'MULTIPLY', ramp(nt, eu, F['edge_u'][0], F['edge_u'][1]), F['u_cool']))
    heat = math_(nt, 'MULTIPLY', across, along)
    # the core: a little extra heat where the slot is deepest (the middle of both sides)
    heat = math_(nt, 'ADD', heat, math_(nt, 'MULTIPLY', math_(nt, 'MULTIPLY', heat, heat), F['hot_gain']))
    pv = node(nt, 'ShaderNodeCombineXYZ')
    nt.links.new(math_(nt, 'ADD', math_(nt, 'MULTIPLY', d, 3.1), math_(nt, 'MULTIPLY', e, 17.3)), pv.inputs[0])
    nt.links.new(math_(nt, 'ADD', math_(nt, 'MULTIPLY', r, 1.7), math_(nt, 'MULTIPLY', e, 29.7)), pv.inputs[1])
    nt.links.new(math_(nt, 'MULTIPLY', e, 13.1), pv.inputs[2])
    mott = H['noise'](pv.outputs[0], 1.8, 2, .5)
    heat = math_(nt, 'MULTIPLY', heat, math_(nt, 'SUBTRACT', 1.0, math_(nt, 'MULTIPLY', ramp(nt, mott, .30, .72), F['mottle'])))
    gain = math_(nt, 'ADD', F['gain'][0], math_(nt, 'MULTIPLY', math_(nt, 'FRACT', math_(nt, 'ADD', math_(nt, 'MULTIPLY', e, 3.17), .13)),
                                                 F['gain'][1] - F['gain'][0]))
    heat = math_(nt, 'MULTIPLY', heat, gain, clamp=True)
    cr = node(nt, 'ShaderNodeValToRGB')
    cr.color_ramp.interpolation = 'LINEAR'
    for idx, (pos, col) in enumerate(FURNACE_RAMP):
        el = cr.color_ramp.elements[idx] if idx < 2 else cr.color_ramp.elements.new(pos)
        el.position = pos
        el.color = (*col, 1.0)
    nt.links.new(heat, cr.inputs['Fac'])
    return cr.outputs['Color']


def engine_glow_nodes(nt, r, e, d, a, tc, H):
    """the emission colour of every light on the map (kind 0 bell throat/lining, 1 spire fins, 2 bore/lens, 3 sun_window panes)"""
    import paint_stack as PS
    math_, ramp, mixc, mulc = H['math_'], H['ramp'], H['mixc'], H['mulc']
    E = dict(ENGINE_GLOW, ramp=_ramp_to(ember_rgb(), BELL_PEAK, [(0.0, .02), (.25, .25), (.50, .55), (.75, .82), (1.0, 1.0)]))
    throat = PS._throat_glow(nt, E, r, e, d, a, tc, H['noise'])
    # the spire: deep ember at the root to hot at the tip (sunward.md 5: #a94911 to #fcab3b), each spire its own brightness
    # (never above the tip's peak) and a slow unevenness up the stack; the root never dark (the root .30 of the tip)
    # sunward.md 2: the bar centres hot (spire_hot), the bar sides the deeper spire pair: each fin hottest at the column and
    # cooling out to its edge (d, out along the fin), so the fins read as radiator bars, never flat painted planks (R237)
    S_ = SPIRE; h = math_(nt, 'POWER', r, S_['curve'])
    h = math_(nt, 'MULTIPLY', h, math_(nt, 'SUBTRACT', 1, math_(nt, 'MULTIPLY', ramp(nt, d, .15, 1.0), S_['edge'])))
    # issue 3953: a slow heat mottle along the core (fore and aft, up the stack, each spire its own), so a core seen between
    # the slats or side on is smouldering patches cooler and hotter, never one flat orange band; it cools the colour toward
    # the deep ember and the level with it, without R347's old hard bar striping
    mv = H['node'](nt, 'ShaderNodeCombineXYZ')
    nt.links.new(math_(nt, 'ADD', math_(nt, 'MULTIPLY', a, S_['mottle_scale'][0]), math_(nt, 'MULTIPLY', e, 17.1)), mv.inputs[0])
    nt.links.new(math_(nt, 'ADD', math_(nt, 'MULTIPLY', r, S_['mottle_scale'][1]), math_(nt, 'MULTIPLY', e, 9.7)), mv.inputs[1])
    nt.links.new(math_(nt, 'MULTIPLY', e, 5.3), mv.inputs[2])
    cool = ramp(nt, H['noise'](mv.outputs[0], 1.6, 2, .55), S_['mottle_band'][0], S_['mottle_band'][1])
    h = math_(nt, 'MULTIPLY', h, math_(nt, 'SUBTRACT', 1, math_(nt, 'MULTIPLY', cool, S_['mottle'][0])))
    deep = _peak(lin_raw(SPIRE_DEEP), SPIRE_PEAK); hot = _peak(lin_raw(SPIRE_HOT), SPIRE_PEAK)
    scol = mixc(nt, deep, hot, h)
    cherry = tuple(c * k for c, k in zip(deep, (.78, .42, .30)))      # a cooling patch: the deep ember toward dark cherry
    scol = mixc(nt, scol, cherry, math_(nt, 'MULTIPLY', cool, S_['mottle'][2]))
    lvl = math_(nt, 'ADD', S_['root'], math_(nt, 'MULTIPLY', h, 1 - S_['root']))
    lvl = math_(nt, 'MULTIPLY', lvl, math_(nt, 'ADD', S_['bright'][0], math_(nt, 'MULTIPLY', e, S_['bright'][1] - S_['bright'][0])))
    # the fins are cast as upright ember bars with dark iron gaps between them, fore and aft (S8's radiator bars): the bar
    # centres hottest, the gaps dark, so the fins never read as flat painted planks (R237: "neon paint")
    sx = node_sep(nt, tc.outputs['Object'], H)
    q = math_(nt, 'MULTIPLY', math_(nt, 'ABSOLUTE', math_(nt, 'SUBTRACT', math_(nt, 'FRACT', math_(nt, 'DIVIDE', sx, S_['bar_pitch'])), .5)), 2.0)
    lvl = math_(nt, 'MULTIPLY', lvl, math_(nt, 'SUBTRACT', 1, math_(nt, 'MULTIPLY', ramp(nt, q, S_['bar_gap'][0], S_['bar_gap'][1]), S_['gap_dark'])))
    ea = math_(nt, 'ABSOLUTE', math_(nt, 'SUBTRACT', math_(nt, 'MULTIPLY', a, 2.0), 1.0))
    lvl = math_(nt, 'MULTIPLY', lvl, math_(nt, 'SUBTRACT', 1, math_(nt, 'MULTIPLY', ramp(nt, ea, S_['ends'][0], S_['ends'][1]), S_['ends'][2])))
    lvl = math_(nt, 'MULTIPLY', lvl, math_(nt, 'SUBTRACT', 1, math_(nt, 'MULTIPLY', cool, S_['mottle'][1])))
    fl = H['noise'](tc.outputs['Object'], S_['flicker_scale'], 0, .5)      # fin by fin
    lvl = math_(nt, 'MULTIPLY', lvl, math_(nt, 'SUBTRACT', 1, math_(nt, 'MULTIPLY', ramp(nt, fl, .35, .70), S_['flicker'])), clamp=True)
    spire = mulc(nt, scol, lvl)
    # the bores and lenses: the ember mid tone at its peak, a little uneven per gun
    bore = mulc(nt, mixc(nt, _peak(lin_raw(SPIRE_MID), BORE_PEAK), _peak(lin_raw(SPIRE_MID), BORE_PEAK * .8), e), 1.0)
    win = sun_window_nodes(nt, r, e, d, a, tc, H)
    kd = H['kind']
    out = mixc(nt, throat, spire, math_(nt, 'GREATER_THAN', kd, .5))
    out = mixc(nt, out, bore, math_(nt, 'GREATER_THAN', kd, 1.5))
    out = mixc(nt, out, win, math_(nt, 'GREATER_THAN', kd, 2.5))
    return mixc(nt, out, furnace_nodes(nt, r, e, d, H), math_(nt, 'GREATER_THAN', kd, 3.5))


def emissive_audit(job_dir, cell):
    """sunward.md 5 and 6: nothing on the intact ship over the glow threshold, no blue over green. Reads the baked emission map
    (its brightest pixel times its strength) and every flat light's colour times strength"""
    from PIL import Image
    out = dict(threshold=THRESHOLD, lights={})
    p = os.path.join(job_dir, f'{cell}_engine_emission.png')
    if os.path.exists(p):
        a = np.asarray(Image.open(p).convert('RGB')).astype(np.float64) / 255.0
        a = np.where(a <= .04045, a / 12.92, ((a + .055) / 1.055) ** 2.4) * ENGINE_GLOW['strength']
        lit = a.max(2) > .02
        out['lights']['map'] = dict(max=round(float(a.max()), 4), blue_over_green_px=int(((a[..., 2] > a[..., 1] + 1e-3) & lit).sum()))
    for z, (name, f) in GLOW_FLAT.items():
        c = f(); out['lights'][name] = dict(max=round(max(c), 4), blue_over_green=bool(c[2] > c[1] + 1e-6))
    out['pass'] = all(v['max'] < THRESHOLD for v in out['lights'].values()) and \
        not any(v.get('blue_over_green') or v.get('blue_over_green_px') for v in out['lights'].values())
    return out


# ------------------------------------------------------------------------------------------------------------ insides
# An inside seen from outside reads as the dark inner liner (R99 Q1): sunward.md's liner, dark with a faint warm tint, a faint
# tint per room so a broken ship's spaces are not all one; the reactor core keeps its ember light.
INSIDE_BASE = lin_read(CONCEPT['liner'][1])      # the old untrimmed inside fallback is not authored: the game lifts it
INSIDE_TINT = .18
# Interior Kit V2 (issue 1743, R416 Layer 3) under R420 (Ryan, Nov 22; contrib/opus/plans/global_cohesion_standard.md 3):
# dark forged iron, ash and carbon panel contrast, restrained ember strips, a hot core alone lit (factions.md, Sunward: iron
# corridors, ember-lit; never blue light, never rust). Each zone takes its role's colour here, inside the shared budgets of
# tools/blender/kits/shared/interior_trim.py; the values match the 1741 breach interior (faction_looks.json wound).
FAC_KEY = 'voidsworn'
INSIDE_ROLES = None      # from godot/fx/faction_looks.json "interior" (one table for Blender and the game), on first use
_TRIMS = None


def inside_trims():
    global _TRIMS, INSIDE_ROLES
    import interior_trim
    if INSIDE_ROLES is None:
        INSIDE_ROLES = interior_trim.roles_for(FAC_KEY, {})
    if _TRIMS is None:
        _TRIMS = dict(main=dict(style='panels', seed=1743, panel=8, split=0.4, var=0.28, grime=0.36, grille=0.22, conduit_rows=2, metal=0.72,
                    metal_var=0.18, rough=(0.52, 0.84), relief=8.5, forged=0.45, seam_soot=0.38, ao_dark=0.42,
                    tones=((0.94, 0.90, 0.86), (0.72, 0.70, 0.69), (1.08, 0.94, 0.76)),
                    strip=dict(rgb=tuple(min(1.0, c) for c in ember_rgb()), every=4, strength=interior_trim.faction_interior(FAC_KEY)['strip'])))
    return _TRIMS


def CORE_LIGHT():
    import interior_trim
    t = interior_trim.faction_interior(FAC_KEY)
    return (tuple(t.get('core_rgb') or tuple(ember_rgb())), t['core_strength'])


LAMP_RGB = (1.0, 0.30, 0.06)   # issue 2966 r10: the Vigil's room lamp lenses (see open_bay_material)


def open_bay_material(room):
    """INT-SUN V16_37. Plain walls/decks keep no painted stripes; machinery/conduits keep subtle amber console strips."""
    import interior_trim
    main = {k: v for k, v in inside_trims()['main'].items() if k != 'strip'}
    mach_strip = dict(main, strip=dict(rgb=LAMP_RGB, every=4, strength=0.42, area_fit=True))
    rgb, strength = CORE_LIGHT()
    trims = dict(main=main,
                 machinery=mach_strip,
                 engroom=mach_strip,
                 magazine=mach_strip,
                 # Issue 2966 r10 (Neon look r9: the one lamp seen read as dull beige): the ember's green at 0.6 of
                 # its red turned cream under the game's AgX at R420's 0.25 non-core ceiling; at 0.3 of the red the
                 # same 0.25 draws a deep lamp orange (contrib/opus/tools/issue2908/agx_probe.gd: 135, 73, 5).
                 vigil_lamp=dict(style='fixture', size=256, seed=2966,
                                 glow=dict(rgb=LAMP_RGB, strength=0.34)),
                 vigil_core=dict(style='fixture', size=256, seed=2967,
                                 glow=dict(rgb=tuple(min(1, c) for c in rgb), strength=strength * 0.55)))
    return interior_trim.role_material(f'ps_inside_{room}', FAC_KEY, room, INSIDE_ROLES, trims, core=(rgb, strength))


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
        if em > 0:      # the reactor core: its own light stays (the bright bite when the ship breaks), in the faction's ember
            b.inputs['Emission Color'].default_value = (*ember_rgb(), 1); b.inputs['Emission Strength'].default_value = em
    mx = max(rgb) or 1
    b.inputs['Base Color'].default_value = tuple(INSIDE_BASE[i] * (1 - INSIDE_TINT + INSIDE_TINT * rgb[i] / mx) for i in range(3)) + (1,)
    b.inputs['Roughness'].default_value = .9; b.inputs['Metallic'].default_value = .2
    m['ps_inside'] = 1
    return m


# ------------------------------------------------------------------------------------------------------------ running lights
# The Sunward running points are the sheet's own frost lamps (the kit's lamp: an iron housing and a frost lens, placed on the
# blade's edge by the sheet), painted here as the frost light (FROST_PEAK). The stack adds no lamps of its own and writes no
# lights.json: the red lamps are a Hullbreaker rule (R228 item 4).
RUNNING_LIGHTS = None


# ------------------------------------------------------------------------------------------------------------ decals
# sunward.md 4: frost-white markings are decals only, never a plate family: a spine line, broadside deck row numbers, heat-shed
# marks at the spire roots (the half-sun crest was paint here until issue 3829 modelled it in bronze). Cap: at most 6 percent of
# any visible face (the stack's frost coverage audit measures it on the flat views). Edge wear runs last, over the decals (the
# shared stack's order). Placed by rule on each ship's own surfaces (shared/paint_stack.place_decals): x the station from the bow
# (0) to the stern (1), z the height band on the side, a top decal searches the deck at y. On a top decal the cell's up (its
# top row) points to the bow and w runs across the beam, h along the hull; on a side decal the cell's up is up.
DECAL_CELLS = 3      # 3 x 3: 0 the half-sun crest, 1 the spine line, 2 deck row numbers, 3 heat-shed marks, 4 the hull number,
#                      5 the hatch and lift stencils, 6 the deck-edge frost ticks (cells 7 and 8 are empty)
DECALS = [
    # issue 3829 (Neon's Dec 13 look, the Board's pick): the half-sun crest is no longer paint. It sat as a flat white decal across
    # deck seams beside the sculpted bronze crest (R523, R558); it is now raised bronze on its own deck plate, modelled by the
    # kit (warm_shell._sun_plaque) on every Sunward hull. Atlas cell 0 stays drawn but no rule places it.
    dict(name='spine line', cell=1, face='top', x=(.10, .13, .16, .19, .22, .25, .08, .82, .86), y=(0.0, .004, -.004, .010, -.010), w=.005,
         h=.060, alpha=.80, min_facing=.85, min_room=.5),
    dict(name='deck row numbers', cell=2, face='side', x=(.44, .40, .48, .36, .52, .56), z=(.30, .75), w=.030, h=.011, alpha=.85,
         min_room=.6),
    dict(name='heat-shed marks port', cell=3, face='top', x=(.62, .58, .66, .70, .55), y=(.07, .06, .08, .05, .09, .10), w=.024, h=.016,
         alpha=.80, min_facing=.80, min_room=.6),
    dict(name='heat-shed marks starboard', cell=3, face='top', x=(.62, .58, .66, .70, .55), y=(-.07, -.06, -.08, -.05, -.09, -.10), w=.024,
         h=.016, alpha=.80, min_facing=.80, min_room=.6),
    # Ship exteriors Wave 1 step 2 (issue 2410), scale cue 3 (Ryan's pick, plan section 8 item 1): small stencils and the hull
    # number tell the eye how big the ship is. Frost white, stencil-cut (bridged strokes) and worn like the marks above, all
    # inside the 6 percent frost guide (FROST_CAP; R555: a warning, never a fail). frost_share() measures it; the shared bake does not call it yet (Artoo on PR
    # 2417), so a proof runs it by hand (contrib/opus/tools/issue2410/receipts.py) until the shared stack takes a faction check
    # hook (tools/blender/kits/shared is outside this job). Sizes in ship lengths: on a cruiser
    # 14.5 long the hull number is about 0.4 tall and a stencil line about 0.07, tiny beside a 0.9 plate.
    dict(name='hull number', cell=4, face='side', x=(.16, .20, .13, .24, .28), z=(.40, .80), w=.034, h=.016, alpha=.88,
         min_facing=.85, min_room=.7),
    dict(name='hatch stencils', cell=5, face='side', x=(.50, .46, .54, .42, .60, .66), z=(.25, .70), w=.016, h=.006, alpha=.78,
         min_facing=.85, min_room=.6),
    dict(name='aft stencils', cell=5, face='side', x=(.78, .74, .82, .70), z=(.25, .70), w=.016, h=.006, alpha=.78,
         min_facing=.85, min_room=.6),
    dict(name='deck-edge frost ticks', cell=6, face='top', x=(.36, .40, .44, .32, .48), y=(.05, .06, .04, .07, .08), w=.022,
         h=.004, alpha=.80, min_facing=.85, min_room=.6),
    dict(name='deck-edge frost ticks starboard', cell=6, face='top', x=(.36, .40, .44, .32, .48), y=(-.05, -.06, -.04, -.07, -.08),
         w=.022, h=.004, alpha=.80, min_facing=.85, min_room=.6),
]
FROST_CAP = .06      # R555 (Ryan Dec 6 2026): a look guide, judged by eye; over it is a warning line, never a fail


def frost_share(hull_objs, decal_records):
    """the share of the hull's outside area the frost marks cover (sunward.md: about FROST_CAP): the placed boxes' areas over
    the hull mesh area, both in the recipe frame (the ship one unit long); an upper bound, as a box is never fully inked.
    R555: over the guide is a warning (the 'warning' line), never a fail, so ok is always True"""
    area = 0.0
    for o in hull_objs:
        me = o.data; M = o.matrix_world
        for poly in me.polygons:
            vs = [M @ me.vertices[i].co for i in poly.vertices]
            for k in range(1, len(vs) - 1): area += (vs[k] - vs[0]).cross(vs[k + 1] - vs[0]).length / 2
    inked = sum(d['w'] * d['h'] for d in decal_records)
    return dict(hull_area=round(area, 5), decal_area=round(inked, 5), share=round(inked / max(area, 1e-9), 4), cap=FROST_CAP,
                ok=True, warning=frost_warning(inked / max(area, 1e-9)))


def frost_warning(share):
    """R555: the frost marks' share over FROST_CAP is a look number, so it reads as a warning line for the sheet, never a fail"""
    return f'WARNING: frost marks cover {share:.3f} of the hull, over the {FROST_CAP} guide (judge by eye)' if share >= FROST_CAP else None


# stencil digits (seven strokes, each cut by a stencil bridge), for the hull number
_SEG = {'0': 'abcdef', '1': 'bc', '2': 'abged', '3': 'abgcd', '4': 'fgbc', '5': 'afgcd', '6': 'afgedc', '7': 'abc', '8': 'abcdefg',
        '9': 'abcdfg'}


def _digit(u, v, ch, x0, w, y0, h, t):
    """a stencil digit in the box (x0, y0, w, h) of a cell's (u, v), stroke t, each stroke broken by a bridge at its middle"""
    m = np.zeros(u.shape, bool); x1 = x0 + w; y1 = y0 + h; ym = y0 + h / 2
    def hbar(y): return (np.abs(v - y) < t / 2) & (u > x0 + t * .3) & (u < x1 - t * .3) & (np.abs(u - (x0 + w / 2)) > t * .35)
    def vbar(x, ya, yb): return (np.abs(u - x) < t / 2) & (v > ya + t * .3) & (v < yb - t * .3) & (np.abs(v - (ya + yb) / 2) > t * .35)
    segs = dict(a=lambda: hbar(y0 + t / 2), g=lambda: hbar(ym), d=lambda: hbar(y1 - t / 2), f=lambda: vbar(x0 + t / 2, y0, ym),
                b=lambda: vbar(x1 - t / 2, y0, ym), e=lambda: vbar(x0 + t / 2, ym, y1), c=lambda: vbar(x1 - t / 2, ym, y1))
    for k in _SEG.get(ch, ''): m |= segs[k]()
    return m


def ship_code():
    p = os.environ.get('R209_SHIP', '')
    code = ''
    if p and os.path.exists(p):
        with open(p, encoding='utf-8') as f:
            code = json.load(f).get('game_code') or ''
    code = code or 'V00'
    return _HULL_NUMBER_CODE.get(code, code.split('_')[0])


def _srgb(lin_rgb):
    c = np.clip(np.asarray(lin_rgb, np.float64), 0, 1)
    return np.where(c <= .0031308, c * 12.92, 1.055 * c ** (1 / 2.4) - .055)


def decal_atlas(res=1536, code=None):
    """the decal atlas, RGBA in 0..1 (sRGB colour, the albedo it paints), row 0 at the top; drawn here (own work). Frost white,
    stencilled and worn: never fresh paint. The deck numbers and the wear are seeded by the ship's game code"""
    code = _HULL_NUMBER_CODE.get(code, code) if code else ship_code()
    c = res // DECAL_CELLS; A = np.zeros((res, res, 4), np.float32)
    rng = np.random.default_rng(sum(ord(ch) * (k + 3) for k, ch in enumerate(code)) + 756)
    frost = _srgb(lin(CONCEPT['frost'][1]))
    y, x = np.mgrid[0:c, 0:c]; u = x / c; v = y / c

    def put(cell, mask, col):
        cx, cy = cell % DECAL_CELLS, cell // DECAL_CELLS; sl = (slice(cy * c, cy * c + c), slice(cx * c, cx * c + c))
        a = A[sl]; m = mask.astype(np.float32) * (0.82 + 0.18 * rng.random(mask.shape))
        a[..., :3] = np.where(m[..., None] > 0, col, a[..., :3]); a[..., 3] = np.maximum(a[..., 3], m)
    # 0 the half-sun crest: a half disc on a horizon bar with seven rays (the Sunward's sun at the horizon), rising to the bow
    r = np.hypot(u - .5, v - .66); ang = np.arctan2(.66 - v, u - .5)
    disc = (r < .20) & (v <= .66)
    rays = np.zeros_like(disc)
    for k in range(7):
        t = math.pi * (k + .5) / 7; rays |= (np.abs(ang - t) < .07) & (r > .25) & (r < .42) & (v < .64)
    bar = (np.abs(v - .70) < .022) & (np.abs(u - .5) < .42)
    put(0, disc | rays | bar, frost)
    # 1 the spine line: a long stencilled band along the hull broken into dashes, an arrowhead at the forward end (the top row)
    band = (np.abs(u - .5) < .16) & (v > .16) & (v < .98) & (np.mod(v * 9, 1.0) < .82)
    head = (v > .02) & (v <= .14) & (np.abs(u - .5) < (v - .02) * 2.6)
    put(1, band | head, frost)
    # 2 deck row numbers: the deck's index in Roman strokes between two bracket ticks (I to V, seeded per ship)
    g = np.zeros((c, c), bool); n = int(rng.integers(2, 5))
    g |= (np.abs(u - .08) < .025) & (np.abs(v - .5) < .30); g |= (np.abs(u - .92) < .025) & (np.abs(v - .5) < .30)
    for k in range(n):
        xc = .5 + (k - (n - 1) / 2) * .16; g |= (np.abs(u - xc) < .035) & (np.abs(v - .5) < .26)
    put(2, g, frost)
    # 3 heat-shed marks: three chevrons pointing aft (the bottom rows; the heat leaves the spire roots astern), thin
    h = np.zeros((c, c), bool)
    for k in range(3):
        x0 = .22 + k * .26; h |= (np.abs(np.abs(u - x0) * 1.1 - (.70 - v)) < .045) & (v > .28) & (v < .72) & (np.abs(u - x0) < .17)
    put(3, h, frost)
    # 4 the hull number: the game code's class digits (V16 -> 16), stencil-cut, with a short underline bar and a frame tick
    digits = ''.join(ch for ch in code if ch.isdigit())[-2:] or '00'
    num = np.zeros((c, c), bool); dw, gap = .30, .08; x = .5 - (len(digits) * dw + (len(digits) - 1) * gap) / 2
    for ch in digits:
        num |= _digit(u, v, ch, x, dw, .14, .62, .085); x += dw + gap
    num |= (np.abs(v - .86) < .025) & (np.abs(u - .5) < .40) & (np.mod(u * 10, 1.0) < .85)
    put(4, num, frost)
    # 5 the hatch and lift stencils: two lines of short stencil blocks (the shape of lettering, unreadable at any camera), a
    # boxed arrow and a hazard bracket, the way handling marks sit by a hatch
    st = np.zeros((c, c), bool)
    for row, (y0, nblk) in enumerate(((.22, 6), (.50, 4))):
        xx = .06
        for k in range(nblk):
            wb = .05 + .06 * rng.random(); st |= (u > xx) & (u < xx + wb) & (np.abs(v - y0) < .07) & (np.mod((u - xx) * 60, 1.0) < .8)
            xx += wb + .025
    ax = .80; st |= (np.abs(u - ax) < .12) & (np.abs(v - .36) < .20) & ~((np.abs(u - ax) < .09) & (np.abs(v - .36) < .16))
    st |= (np.abs(u - ax) < .015) & (v > .24) & (v < .48); st |= (np.abs(np.abs(u - ax) - (v - .24)) < .02) & (v < .32)
    st |= (np.abs(v - .80) < .045) & (u > .06) & (u < .62) & (np.mod((u + v) * 9, 1.0) < .5)
    put(5, st, frost)
    # 6 the deck-edge frost ticks: a dashed edge line with a tick at every third dash (a walkway edge seen from far off)
    tk = (np.abs(v - .5) < .12) & (np.mod(u * 7, 1.0) < .62)
    tk |= (np.abs(np.mod(u * 7 / 3, 1.0) - .1) < .03) & (np.abs(v - .5) < .40)
    put(6, tk, frost)
    # wear: the marks are old; patches gone (edge wear eats them further, on the ship)
    holes = np.kron(rng.random((res // 16, res // 16)) < .12, np.ones((16, 16))) > 0
    A[..., 3] *= np.where(holes, .35, 1.0)
    return A


# ------------------------------------------------------------------------------------------------------------ the trim sheet
def _tile_noise(n, k, rng):
    g = rng.random((k, k)); up = np.kron(g, np.ones((n // k, n // k)))
    for _ in range(3): up = (up + np.roll(up, 1, 0) + np.roll(up, -1, 0) + np.roll(up, 1, 1) + np.roll(up, -1, 1)) / 5
    return (up - up.min()) / (up.max() - up.min() + 1e-9)


def trim_sheet():
    """the faction's trim tiles, each RGBA in 0..1 (alpha is the tile's mask and height): drawn here (own work). Forged domed
    rivets (a round head, a thin dark ring), and scuffs wiped along the ship: few, short, never chips of colour"""
    rng = np.random.default_rng(756)
    T = {}
    n = 128; y, x = np.mgrid[0:n, 0:n]; r = np.hypot(x - n / 2, y - n / 2) / (n * .15)
    dome = np.clip(1 - r * r, 0, 1); ring = np.clip(1 - np.abs(r - 1.12) * 3.5, 0, 1)
    a = np.clip(dome + ring * .45, 0, 1); col = np.stack([.28 + .32 * dome] * 3, -1) * (1 - ring[..., None] * .6)
    T['rivets'] = np.dstack([col, a])
    n = 512; m = np.zeros((n, n), np.float32)
    for _ in range(140):
        L = rng.uniform(12, 110); th = rng.normal(0, .18) + (math.pi / 2 if rng.random() < .15 else 0)
        x0, y0 = rng.uniform(0, n, 2); s = rng.uniform(.3, .85)
        for t in np.linspace(0, 1, int(L)):
            xi = int(x0 + math.cos(th) * L * t) % n; yi = int(y0 + math.sin(th) * L * t) % n
            m[yi, xi] = max(m[yi, xi], s); m[yi, (xi + 1) % n] = max(m[yi, (xi + 1) % n], s * .5)
    m = np.maximum(m, (_tile_noise(n, 64, rng) > .93) * .35)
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
    png(os.path.join(folder, 'sunward_trim.png'), _sheet_image(rows))
    png(os.path.join(folder, 'sunward_decals.png'), decals)
    src = 'own work, drawn by tools/blender/kits/voidsworn/stack.py and dedicated CC0 (no downloaded asset)'
    lines = [dict(file='sunward_trim.png', source=src, licence='CC0', used='trim sheet: forged rivets, scuffs (rows: ' + ', '.join(rows) + ')'),
             dict(file='sunward_decals.png', source=src, licence='CC0', used='decal atlas: spine line, deck row numbers, heat-shed marks, hull number, hatch stencils, deck-edge ticks')]
    lp = os.path.join(os.path.dirname(folder.rstrip('/\\')), 'licences.json')
    old = json.load(open(lp, encoding='utf-8')).get('textures', []) if os.path.exists(lp) else []
    keep = [r for r in old if r.get('file') not in {l['file'] for l in lines}]
    json.dump(dict(textures=keep + lines), open(lp, 'w', encoding='utf-8'), indent=1)
    return lines


def sample_concept():
    """repeat the colour sampling of sunward.md section 2 on the S8 beauty (needs Pillow): k-means, 9 clusters, the background
    (pixels near the corner colour) left out; returns the cluster centres and shares, dark to light"""
    from PIL import Image
    p = os.path.join(REPO, 'contrib', 'codex', 'design', 'concept_round5_2026_11', 'voidsworn_S8_beauty.jpg')
    im = np.asarray(Image.open(p).convert('RGB')).astype(np.float32); bg = im[:8, :8].reshape(-1, 3).mean(0)
    X = im.reshape(-1, 3); X = X[np.abs(X - bg).sum(1) > 24]
    rng = np.random.default_rng(1); X = X[rng.choice(len(X), min(60000, len(X)), replace=False)]; C = X[rng.choice(len(X), 9, replace=False)]
    for _ in range(40):
        a = ((X[:, None] - C[None]) ** 2).sum(2).argmin(1); C = np.array([X[a == j].mean(0) if (a == j).any() else C[j] for j in range(9)])
    return [(tuple(int(v) for v in C[j]), round(float((a == j).mean()), 3)) for j in np.argsort(C.mean(1))]
