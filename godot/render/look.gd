extends RefCounted
# The battle look (G4): tonemapper, exposure, glow limits, ambient and key/fill balance, and the per-faction hull fix for
# the dark hulls. G2's scene calls LOOK.apply once after building its Environment and lights, and LOOK.hull on each
# hull material; the effects library reads fx_gain from here so effect brightness stays right under the chosen curve.
#
# Calls (vetoable, measured in godot/fx/gallery/README.md "Look"):
#   - Tonemapper: see TONEMAP below and the README for the colour-faithfulness numbers behind the pick.
#   - Exposure fixed (effects add light, they never change exposure: A5 SPEC grammar). No auto exposure.
#   - Glow: threshold 0.8, a tight kernel (levels 1 to 3) plus a little of level 4 (F3), so bright effects bloom and
#     small far ones get a halo, without turning into white blobs.
#   - Dark hulls (Chorus, Deathless): a Fresnel rim in the faction tint plus a small albedo lift, instead of more key light,
#     so they read against black space without washing the others out (A2: "too dark in Godot"; R31 fixed most of it by
#     turning SDFGI off).
#   - Issue 362 (battle camera readability, R157 finding 4): judged at camera 170 at true pixel size on the look bench
#     fleet sheet. Two parts, both on the hulls only (effects and shields are unshaded and never see them):
#     1. READ below: per faction hull material numbers so every faction's lit side sits in one brightness band
#        (docs/shots/look_bench/readability/README.md states the band and the per-ship numbers). The Glasswright hull's
#        burn-out was its own baked glow (emissive map over about a quarter of the hull at strength 4.0, so 1.2 to 2.4
#        linear, above the glow threshold) plus a near-mirror finish; it is capped here in Godot, no rebake.
#     2. A rim light (render/look_rim.gd): a back light from behind the ships as the camera sees them, specular only in
#        effect, on its own render layer that only hull surfaces join, so a dark hull keeps a bright edge against the
#        darkest sky while rocks, planet and board keep their light. Godot's material rim cannot do this on a dark hull:
#        it is multiplied by the albedo (scene_forward_clustered.glsl "diffuse_light *= albedo").
#     Issue 362 left the legacy key and glow threshold alone. R545 moves only the V2 key and keeps the glow threshold.

const KEY_DIR := Vector3(-0.45, -0.70, -0.55)
const V2_KEY_DIR := Vector3(-0.70, -0.246822, -0.70)
const KEY_COL := Color(1.0, 0.96, 0.90)
const FILL_DIR := Vector3(0.6, -0.2, 0.75)
const FILL_COL := Color(0.55, 0.65, 0.85)
const KEY_ENERGY := 2.0
const FILL_SHARE := 0.25

# A battle with a Hollow Sun supplies its seeded world ray. Other scenes keep the calibrated key.
static func sun_direction(landmark := Vector3.ZERO) -> Vector3:
	if not landmark.is_zero_approx():
		return landmark.normalized()
	var sun := _rig_sun()
	var up := key_elevation()
	if is_nan(up) or not ship_look_v2_enabled():
		return sun
	return Vector3(sun.x, 0.0, sun.z).normalized() * cos(up) + Vector3.UP * sin(up)


static func _rig_sun() -> Vector3:
	var sun := -(V2_KEY_DIR if ship_look_v2_enabled() else KEY_DIR).normalized()
	var side := sun_azimuth()
	if is_nan(side) or not ship_look_v2_enabled():
		return sun
	return Vector3(sin(side), 0.0, -cos(side)) * Vector2(sun.x, sun.z).length() + Vector3.UP * sun.y


# Issue 4843 (BLENDER-10X Stage 1B): a lighting and surface trial for one side by side on Ryan's PC, off in play. VS_STAGE1_LIGHT=1
# lays STAGE1 over V2 (needs V2 on), keeps SSIL on at High, leaves STAGE1_FRONT of the camera's front fill and gives Chorus and
# Glasswright hulls their living surfaces (render/look_hull_surface.gd STAGE). AgX and SDR stay as they are.
# STAGE1_SSS: how far light spreads under Chorus skin, in game units, and how fast a step in depth stops it. Godot's own 0.05
# is under a pixel on a ship. Tuning values, not yet judged on the PC.
const STAGE1 := {"shadow_blur": 0.6, "ao_floor": 0.15}
const STAGE1_FRONT := 0.4
const STAGE1_AZIMUTH := 110.0
const STAGE1_SSS := [0.35, 0.01]
static func stage1() -> bool:
	return HULL_SURFACE.stage1()


# VS_SUN_AZIMUTH, 90 to 115 degrees clockwise from the way the battle camera looks at home (90 is screen right, the locked key
# stands at 135), swings the key and the visible Hollow Sun (world_sky.gd place_landmarks) to the side. The key keeps its height,
# R596's 14 degrees. It works alone too. In radians; NAN leaves the Sun where it is. A dead star's disc on the board stays the light.
static func sun_azimuth() -> float:
	var raw := OS.get_environment("VS_SUN_AZIMUTH").strip_edges()
	if raw.is_valid_float() and is_finite(raw.to_float()):
		return deg_to_rad(clampf(raw.to_float(), 90.0, 115.0))
	return deg_to_rad(STAGE1_AZIMUTH) if stage1() else NAN


# Issue 4404: VS_KEY_ELEV, in degrees above the board plane, tips V2's key for a comparison shot and keeps its bearing.
# In radians here; NAN when it is unset, blank or no number, and then the key stays where it is, 14 degrees up
# (R596, superseding 7.48 degrees).
static func key_elevation() -> float:
	var raw := OS.get_environment("VS_KEY_ELEV").strip_edges()
	if not raw.is_valid_float() or not is_finite(raw.to_float()):
		return NAN
	return deg_to_rad(clampf(raw.to_float(), 0.0, 89.0))


# "aces" (the A3 proof's curve), "agx" (Godot 4.7's AgX). See the README for why the default is what it is.
const TONEMAP := "agx"

# effect brightness per curve (fx_gain): ACES in Godot applies an exposure bias of 1.8, so effects are scaled by 1/1.8;
# AgX keeps highlights further from white, so effects need a little more push to read as hot
const FX_GAIN := {"aces": 0.5556, "agx": 0.75}

# Dark-hull fix per faction: [rim amount, rim tint, albedo lift], from the faction look data (fx/faction_looks.json,
# field hull_fix), so a repaint is a data edit
const FLOOK := preload("res://fx/faction_look.gd")
# R590: every faction-keyed table in this file (DETAIL_FACTIONS, SSR_HULLS, READ, V2 read, emit and pbr, the tune file)
# keeps the old stems, because tools/blender/build_sheets/battle_view.py and the detail map files read them. Each entry
# that takes a faction maps it to its stem first, so game ids and stems both work.
const FactionIds := preload("res://rules/faction_ids.gd")
const LOOK_BENT_NORMAL := preload("res://render/look_bent_normal.gd")
const HULL_SURFACE := preload("res://render/look_hull_surface.gd")   # issue 4355: an intact hull may wear a wrapper; the fit works on its source

# Issue 362: per faction hull numbers at the battle camera (tuning values judged by eye on the fleet sheet, RULEBOOK 0.4;
# measured in docs/shots/look_bench/readability/README.md). Where a faction is here, these replace its hull_fix:
#   lift      multiplies the albedo in linear light (hull_fix's lift multiplied the sRGB colour: 1.35 there is about 1.9 here)
#   rim       Godot's material rim and rim tint (it scales with the albedo, so it only helps the mid and pale hulls)
#   emit      multiplies the hull's own baked glow (the glTF emissive strength, 4.0 on every A4 hull)
#   metal     multiplies the metallic map; spec is Godot's specular (0.5 is the default)
#   ao_light  how much baked AO affects direct light under fleet lighting (#1679, on by default since R433)
#   rim_light 0 keeps the faction's hulls off the rim light pair below (issue 1315, Glasswrights; leave it out for 1)
#   detail    the faction whose V2 micro-detail grain the row borrows (leave it out for its own; "station" below only)
# Damaged hulls keep all of these: fx/fx_hull.gd _exterior copies albedo, rim, metallic, specular and emission energy.
# The dark factions (Sunward black iron, Hullbreaker rust, Eclipse violet-black) sit near the band's low end and the pale
# ones (Hegemony, Glasswrights) below its top, so each keeps its own value and colour; the rim light gives the dark ones
# their outline (a first pass that lifted them to the middle turned the rust pink and the Eclipse lavender). Ryan, Nov 12
# (R227): Eclipse darker and Hullbreakers slightly down (4.5 to 2.2, 1.5 to 1.25); 2.2 is the darkest Eclipse lift that keeps
# every Eclipse ship at 100 or more lit on the darkest sky (job F, contrib/opus/reviews/readability_362.md).
const READ := {
	"voidsworn": {"lift": 1.45, "rim": 0.12, "rim_tint": 0.3, "emit": 1.0, "metal": 1.0, "spec": 0.5, "ao_light": 0.5},
	"hegemony": {"lift": 0.4, "rim": 0.08, "rim_tint": 0.2, "emit": 1.0, "metal": 1.0, "spec": 0.5, "ao_light": 0.55},
	"corsair": {"lift": 1.25, "rim": 0.15, "rim_tint": 0.3, "emit": 1.0, "metal": 1.0, "spec": 0.5, "ao_light": 0.45},
	"chorus": {"lift": 1.9, "rim": 0.45, "rim_tint": 0.55, "emit": 1.0, "metal": 1.0, "spec": 0.5, "ao_light": 0.35},
	"ithar": {"lift": 0.4, "rim": 0.1, "rim_tint": 0.25, "emit": 0.15, "metal": 0.4, "spec": 0.3, "rim_light": 0.0, "ao_light": 0.2},
	"deathless": {"lift": 2.2, "rim": 0.4, "rim_tint": 0.5, "emit": 1.0, "metal": 0.7, "spec": 0.5, "ao_light": 0.4},
	# Issue 3986 (Neon R547 on fixed_1214_station, #3245): the neutral orbital station (station_T2 and the outpost from PR
	# 3684 on) is no faction. Its stack bakes final, already dark slate and steel tiles (plate 0.145, edge 0.112, trim
	# 0.072, deck 0.068, gunmetal 0.042, steel_trim 0.58) on the Directorate's authored scale (its gunmetal and bevel
	# alloy match the cruiser's), so they show as baked: lift 1.0, never the Directorate's 0.4 that damps the old pale
	# cream tiles (with V2's 0.95 it multiplied them by 0.38 and crushed T2 to near black, 48.6 to 65.7 percent of cam 26
	# under luma 25). Rim, emit, metal, spec and ao_light stay the Directorate's (the lamps and windows Neon passed keep
	# their light), and the row borrows the brushed alloy grain the station always wore. a4_props.gd station_look()
	# picks it only for a neutral station scene; a Run 3 station and Run 3 debris keep "hegemony".
	"station": {"lift": 1.0, "rim": 0.08, "rim_tint": 0.2, "emit": 1.0, "metal": 1.0, "spec": 0.5, "ao_light": 0.55, "detail": "hegemony"},
}
# The rim light (render/look_rim.gd): energy is its diffuse strength, spec multiplies its specular on top (Light3D
# light_specular), alpha is how far (degrees) it is tipped up from the camera's line of sight, behind the ships. Calibration 2
# (contrib/opus/reviews/readability_362.md): alpha 20 keeps every outline lit (edge 0.93 or more on the darkest sky) while
# the Eclipse fans and the Glasswright Ark stay below the band's top; 30 and 45 lit their flat faces too.
const RIM := {"energy": 0.35, "spec": 8.0, "alpha": 20.0, "color": Color(0.85, 0.9, 1.0), "soft": 0.25}
# soft (issue 601): the share of the rim light's specular a surface painted by a sheet ship's paint stack takes. Those surfaces
# carry real roughness (the stack's roughness floor), and the full spec of 8 flared white on their lips and top edges at the
# close cameras (A16 and A17, PC run out3: rack tops, bell lips, flank streaks); at camera 170 their outline barely changes
# (sandbox probe: edge 37.0 at spec 8, 35.3 at spec 2, 34.1 with no rim light). Such surfaces say so in their glTF material
# extras ("rim_soft", written by the paint stack) and join their own layer, lit by a second rim light with this share of the
# specular; every other hull keeps the full rim light exactly as before.
# Render layer 16: only hull surfaces join it (look_rim.gd marks them), so the rim light lights nothing else. The campaign
# map uses layers 2 to 4 (ui/campaign/map3d.gd); nothing else sets layers.
const RIM_LAYER := 1 << 15
const RIM_SOFT_LAYER := 1 << 14      # issue 601: the stack-painted surfaces (RIM soft); nothing else uses layer 15
const FRONT_LAYER := 1 << 13         # issue 3062: station_T2, hulks and wrecks (look_rim.gd FRONT_PROP_METAS), front fill only
const RIM_SCRIPT := "res://render/look_rim.gd"
# Issue 3062 (taking over issue 3020's last black pockets): the front fill. A shadowless light from just above and behind
# the battle camera, on the hull layers only (look_rim.gd with front set), tinted by the board's landmark. Metal has almost
# no diffuse (albedo x (1 - metallic)), so a recess that faces the camera but neither the key nor the fill (the Corsair
# nozzle cone, O1_37's bays) only shows through specular, and only a light near the camera puts a specular lobe back into
# the camera there; a dark rock pocket in the same place takes its diffuse. share is its energy as a share of the key
# (0.06, raised from 0.045 after Neon r1: the C14s_23 fluted core sat at 4.3 percent; a lit face gains about 6 percent;
# 0.08 after Neon r2: the Hullbreaker and Sunward hulks' matte soot and the wreck field still crushed 2 to 4 times
# control); spec is its Light3D light_specular (1.4 in r2, 1.05 now, so energy x spec stays 0.084 and the hulls'
# highlights do not change: only the diffuse rises);
# alpha tips it up from the camera's line of sight (degrees); tint mixes the landmark's light into the cool fill colour.
# Tuning values for the PC look (black-box share under about 3 percent), RULEBOOK 0.4.
const FRONT := {"share": 0.08, "spec": 1.05, "alpha": 20.0, "tint": 0.5}
# Bench probes only (contrib/opus/reviews/readability_362/): numbers laid over READ and RIM for one run, never saved. The game
# never sets this.
static var tune := {}   # not GPU: look numbers read from json


# Issue 1679 (R433, Ryan Nov 23): fleet lighting (AO light on every hull, sky reflection gradient) is on by default.
# VS_FLEET_LIGHTING=0 turns it off, only for before/after comparisons. Set before any hull materials are cached.
# Ship Look V2 (issue 1777) needs it, so a check that forces V2 on forces it on too.
static func fleet_lighting_enabled() -> bool:
	return OS.get_environment("VS_FLEET_LIGHTING") != "0" or v2_force == 1


# Issue 1777 (Ship Exteriors V2, RULEBOOK 3.14 law 6): the one switch for the whole V2 ship look. On by default since Ryan
# approved the before and after sheets (Nov 23 2026, R426); VS_SHIP_LOOK_V2=0 turns it off (the old look, for A/B
# captures and a quick way back). The bench and the checks may set `v2_force`. Set before any hull materials are cached.
static var v2_force := -1   # -1 follows the launch option, 0 off, 1 on (checks and bench only)
static func ship_look_v2_enabled() -> bool:
	if v2_force >= 0:
		return v2_force == 1
	return OS.get_environment("VS_SHIP_LOOK_V2") != "0"


# What V2 changes, in one place (tuning values judged by eye on the six-faction sheets, RULEBOOK 0.4):
#   key, fill     a low, strong sun and a much weaker opposing fill, without increasing the key's specular budget
#   ambient       flat ambient share of the key; the space reflections (world.gd, the #1679 sky lobes) carry shadow-side
#                 readability, so the flat fill can drop and shadows deepen
#   shadow floor  issue 3020 (Neon sweep 2, FIX FIRST): R545's first numbers (ambient 0.00362, fill 0.00681: about 1 percent
#                 of the key between them) crushed the shadow side to #000000 on the O1_37 station, Meridian turret wells,
#                 the Corsair stern and charred the Glasswright pearl. The floor is now about 7 percent of the key (old
#                 look: 35 percent), so the shade falls to a cool grey that still reads as shade. The cool fill comes from
#                 almost straight opposite the key and lifts the turned-away hemisphere; the ambient is the only light in
#                 a cast shadow on a sunward face (turret wells, slots), so it carries the larger share. Baked AO and SSAO
#                 still darken it in the recesses, so they stay darker than the faces around them. Probe:
#                 render/test/shadow_floor_probe.gd (docs/shots/issue-3020/README.md has its numbers).
#   shadow_blur   the key's shadow filter radius (Godot default 1.0): softens the jagged grazing terminator on broad hulls
#   normal_bias   the key light's shadow normal bias (was 2.0, which floated every turret and rib shadow off its deck;
#                 R545's 0.22 left a sawtooth terminator on O1_37's sunlit ridge under the grazing key, so run 2 of issue
#                 3020 takes 0.4: still a fifth of the old value, so contact shadows stay on the decks)
#   bias          the key light's depth bias, raised a little with the lower normal bias to keep acne off the plated hulls
#   ssao          issue 3020 r2: SSAO stacked on the baked AO (and the per-faction ao_light_affect) multiplied deep
#                 recesses (the Corsair nozzle cone, O1_37's overhangs and bays) to #000000; intensity 1.6 drops to 1.0,
#                 and the detail pass (Godot's default 0.5) to 0.2, which drew the wormy mottling on the station's
#                 shadowed rock once the floor lifted. The baked AO still carries the recess depth.
#   shade_spec    issue 3020 r2: metal has almost no diffuse (albedo x (1 - metallic)), so the flat ambient floor of run 1
#                 left shadowed metal (the Corsair nozzle: 24 percent #000000) black. This cool radiance on the turned-away
#                 side of the sky reflections lifts shadowed metal through its specular, and leaves the lit side alone.
#                 Run 5: every direction keeps world_sky.gd's fleet_shade_min share of it (straight up included).
#   ao_floor      issue 3020 r3: the lowest value a hull's baked AO texture can reach. In Godot 4 the AO texture scales the
#                 ambient light and the sky reflections at full strength (ao_light_affect only sets its share of the direct
#                 light), and O1_37's AO map bakes 0 in its deepest pockets, so those pockets and the Corsair nozzle cone
#                 stayed #000000 under any ambient or specular floor. A floor of 0.3 keeps the recesses clearly darker than
#                 the faces around them without ever reaching pure black. ao_floor() applies it. Run 5: 0.4, because the
#                 PC look at 0.3 (pc-out-3020r4) still held black in O1_37's deepest non-metal pockets (the overhang fold,
#                 the upper-right bay) and showed no washed-out recess on any faction; it only moves texels the map bakes
#                 dark (AO 0 becomes 0.4, AO 0.5 becomes 0.7, open faces stay 1).
#   rim_spec      the rim light's specular (was 8.0: the wet white streaks on beveled decks, S8, S9, S10)
#   emit          per faction, multiplies the baked hull glow on top of READ emit, so the hot accents (Sunward ember spires,
#                 engine bells, core slits, Directorate bays, Eclipse corona) clear the 0.8 glow threshold; Glasswrights
#                 stay at READ (their glow is capped on purpose, issue 362)
#   detail        per faction micro-detail layer (godot/assets/ships/detail/, made by
#                 contrib/opus/tools/issue1777/make_detail_maps.py): normal relief plus a colour grain, on object-space
#                 triplanar UVs so every hull gets the same grain size whatever its atlas
#   tiles         grain tiles per game unit: "faction_tiles" for a hull (tiles_of), "tiles" for the torn plate finish that
#                 fx_hull.gd bind_plate lays on the metal factions. Issue 4169 (issue 3065 Layer 1): these were one 0.9, a
#                 1.1 unit tile that drew its features under a pixel at camera 26 and repeated 13 times along a cruiser.
#                 One tile is now 4 to 5 units and make_detail_maps.py reads the row below to draw 0.04 to 0.15 unit marks.
const V2 := {
	"key": 6.9, "key_spec": 1.0, "ambient": 0.04, "fill": 0.032,
	"normal_bias": 0.4, "bias": 0.08, "shadow_blur": 1.6, "rim_spec": 2.2,
	# issue 3020 r2: [SSAO intensity, SSAO detail] (legacy 1.6 and Godot's 0.5) and the cool specular floor (linear sky
	# radiance on the side turned away from the sun, world_sky.gd fleet_shade_floor)
	"ssao": [1.0, 0.2], "shade_spec": [0.10, 0.13, 0.17],
	"ao_floor": 0.4,   # issue 3020 r3 (0.3), r5 (0.4)
	"rim_energy": 0.32, "rim_soft_energy": 0.75,
	# R545: neutral runtime gains, including on authored atlases. No colour or texture change.
	# [diffuse lift, material rim gain, specular gain, direct-light AO floor]
	"read": {
		"voidsworn": [1.43, 0.60, 0.66, 0.72],
		"hegemony": [0.95, 0.62, 0.72, 0.60],
		"corsair": [1.00, 0.65, 0.74, 0.62],
		"chorus": [0.92, 0.52, 0.66, 0.68],
		"ithar": [0.52, 0.0, 0.24, 0.55],
		"deathless": [1.78, 0.62, 0.65, 0.72],
		# issue 3986: the neutral station shows its baked albedo (1.0: no damper; the Directorate's authored hulls take
		# 0.95) with the Directorate's rim, specular and AO floor. A tuning value for the PC look, RULEBOOK 0.4.
		"station": [1.0, 0.62, 0.72, 0.60],
	},
	# Issue 4977: the specular gain an authored hull (authored_look 1) takes instead of read[2]. At 1.0 the glTF's 0.5 reflects 4
	# percent head on; read[2] left Glasswright glass and pearl at 0.23 percent. Chorus and the station are not listed and keep
	# read[2]. No authored hull takes the read[3] floor: its AO light is as painted. Tuning values for the PC look (RULEBOOK 0.4).
	"authored_spec": {"voidsworn": 0.90, "hegemony": 0.90, "corsair": 0.90, "ithar": 1.0, "deathless": 0.90},
	# pearl_glow_cap: the 3062 timing bench measures it lifted (mode pearl_free, tune v2 pearl_glow_cap 8.0); a cap on
	# glow costs no frame time, so it stays only for a look reason Neon names (R556)
	"pearl_glow_cap": 0.86, "chorus_membrane_glow": 0.12,
	# station (issue 3986): the Directorate's, so the station's windows and docking lamps glow as Neon passed them
	"emit": {"voidsworn": 1.6, "hegemony": 1.35, "corsair": 1.3, "chorus": 1.25, "ithar": 1.0, "deathless": 1.45, "station": 1.35},
	"tiles": 0.22,
	"faction_tiles": {"voidsworn": 0.222, "hegemony": 0.238, "corsair": 0.2, "chorus": 0.208, "ithar": 0.25, "deathless": 0.23},
	# the key light's shadow reach (battle.gd, each frame): the camera's distance to its focus plus the farthest board hex
	# from that focus plus a margin, at least the floor. Fable's review of the standard (H12): a plain clamp of cam_r x 1.8
	# at 420 dropped shadows off the far board once the camera pulled past r 233
	"reach": [96.0, 12.0],   # [floor, margin]; keep board coverage, spend less on empty space at close range
	# Godot 4.7 material channels per faction (Ryan's engine audit, PR 1781), judged on the sheets; damaged hulls keep them
	# (fx_hull.gd EXTERIOR). aniso: anisotropy (along the glTF tangents); coat/coat_rough: clearcoat; sss: subsurface
	# scattering strength; back: backlight colour (light through thin membranes). Refraction is
	# allowed (R555). A refracting hull moves to the transparent pass, where beams and shields are not in the screen copy
	# and sorting can break (Fable H12), so a refracting surface ships only after a capture with beams, shields and wounds
	# in frame passes Neon's look. Chorus has no SSS: a screen-space pass for nothing visible at camera
	# 170 (same review); backlight and coat carry it. Anisotropy is wired but
	# 0 for Sunward and the Directorate: with no flow map it follows the glTF tangents, which run every way across a baked
	# atlas, and the cloud probe (contrib/opus/tools/issue1777/README.md) showed blotchy smeared highlights instead of a
	# brushed sheen. It needs a direction the hull's look carries (an authored flow map, #1778) before it goes on.
	"pbr": {
		"voidsworn": {"aniso": 0.0},
		"hegemony": {"aniso": 0.0},
		"corsair": {},
		# issue 3018 run 2: authored_coat 0 keeps the coat off hulls whose paint stack bakes its own roughness (Neon look
		# r1b: the scalar coat ignored the satin ORM and drew wet-plastic streaks and blue-white latex on the shadow flank)
		"chorus": {"coat": 0.35, "coat_rough": 0.35, "authored_coat": 0.0, "back": [0.30, 0.10, 0.08]},
		"ithar": {"coat": 0.08, "coat_rough": 0.42, "metal_k": 0.60},   # metal_k: legacy hulls only (issue 4977)
		"deathless": {"coat": 0.25, "coat_rough": 0.2},
	},
}


# Issue 3020 r2: the cool specular floor the sky reflections add on the side turned away from the sun (zero when V2 is
# off, so the legacy look is unchanged).
static func shade_spec_floor() -> Vector3:
	if not ship_look_v2_enabled():
		return Vector3.ZERO
	var c: Array = v2_of("shade_spec")
	return Vector3(float(c[0]), float(c[1]), float(c[2]))


# Issue 3020 r3: a floor under the baked AO texture, so a deep pocket keeps some ambient and sky reflection (see V2
# "ao_floor"). Godot's StandardMaterial3D reads AO as dot(texture, ao_texture_channel); the channel mask gets 1 - floor on
# the AO channel and the floor on alpha (1 on these opaque RGB maps), so AO becomes floor + (1 - floor) x AO with no
# texture copy. The mask lives on the material's RenderingServer copy, so a duplicate() of the result loses it while the
# copied "look_ao_floor" meta still says floored (issue 3020 r4: LOOK.fitted() did exactly that on every ShipView hull, so
# the PC never drew the floor): copy a hull material with hull_copy(), never a bare duplicate(). fx_hull.gd's damaged hull
# reads the "look_ao_floor" meta instead. "look_ao_floor_id" holds the instance id of the material the mask was set on, so
# ao_floor_held() can tell a floored material from a copy of one even on the dummy renderer. ORMMaterial3D reads AO without
# a mask and is left as it is. A no-op when V2 is off, the floor is 0 or the material has no AO texture.
static func ao_floor(m: BaseMaterial3D) -> void:
	if m == null or m is ORMMaterial3D or not m.ao_enabled or m.ao_texture == null or not ship_look_v2_enabled():
		return
	if m.ao_texture_channel == BaseMaterial3D.TEXTURE_CHANNEL_ALPHA:
		return   # AO in alpha: no constant channel left to carry the floor
	var f := clampf(float(v2_of("ao_floor")), 0.0, 1.0)
	if f <= 0.0:
		return
	RenderingServer.material_set_param(m.get_rid(), "ao_texture_channel", ao_floor_mask(m.ao_texture_channel, f))
	m.set_meta("look_ao_floor", f)
	m.set_meta("look_ao_floor_id", m.get_instance_id())


# Issue 4355: the fitted BaseMaterial3D under an intact hull's wrapper (render/look_hull_surface.gd); anything else as it is.
static func _unwrapped(m: Material) -> Material:
	return HULL_SURFACE.source_of(m) if HULL_SURFACE.is_wrapped(m) else m


# Issue 3020 r4: true when this very material carries the floored AO mask (not a copy that only kept the meta).
static func ao_floor_held(m: Material) -> bool:
	m = _unwrapped(m)
	return m != null and m.has_meta("look_ao_floor") and m.get_meta("look_ao_floor_id", 0) == m.get_instance_id()


# Issue 3020 r4: the one way to copy a hull material after hull() ran. A duplicate() keeps the meta but drops the AO floor's
# RenderingServer mask, so the copy drops the stale floor metas and takes the floor again (only when its source had it).
static func hull_copy(m: BaseMaterial3D) -> BaseMaterial3D:
	if m == null:
		return null
	var c := m.duplicate() as BaseMaterial3D
	for meta in m.get_meta_list():
		c.set_meta(meta, m.get_meta(meta))
	if c.has_meta("look_ao_floor"):
		c.remove_meta("look_ao_floor")
		c.remove_meta("look_ao_floor_id")
		ao_floor(c)
	return c


# The AO channel mask with the floor folded in (also used by fx_hull.gd for the damaged hull shader).
static func ao_floor_mask(channel: int, f: float) -> Vector4:
	var w := Vector4.ZERO
	if channel < 3:
		w[channel] = 1.0 - f
	elif channel == BaseMaterial3D.TEXTURE_CHANNEL_GRAYSCALE:
		w = Vector4(1.0, 1.0, 1.0, 0.0) * ((1.0 - f) / 3.0)
	else:
		return Vector4(0.0, 0.0, 0.0, 1.0)   # AO in alpha: the plain mask (ao_floor skips it)
	w.w = f
	return w


static func shadow_reach(cam_r: float, board_far: float) -> float:
	var k: Array = v2_of("reach")
	return maxf(cam_r + board_far + float(k[1]), float(k[0]))


# Issue 4209: hysteresis around 130 so hovering near the threshold never thrashes shadow cascades.
const SHADOW_ZOOM_OVERVIEW_R := 134.0
const SHADOW_ZOOM_CLOSE_R := 126.0


# Reach also includes board extent, so only the camera radius decides the cascade budget.
static func apply_shadow_zoom(light: DirectionalLight3D, cam_r: float, low: bool) -> void:
	var was_two := light.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	var overview := cam_r > SHADOW_ZOOM_CLOSE_R if was_two else cam_r >= SHADOW_ZOOM_OVERVIEW_R
	var two := low or overview
	var mode := DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS if two else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	var blend := not overview and ship_look_v2_enabled()
	# In two-split mode the first boundary is the only one. Keep it just ahead of the tactical focus.
	var split := 0.45 if two else 0.10
	if light.directional_shadow_mode != mode:
		light.directional_shadow_mode = mode
	if not is_equal_approx(light.directional_shadow_split_1, split):
		light.directional_shadow_split_1 = split
	if light.directional_shadow_blend_splits != blend:
		light.directional_shadow_blend_splits = blend


# A capture can pin the Sun at zenith or nadir, where the usual up vector is parallel to the ray.
# Issue 3062 (Neon r1, Dec 7): the sky's Hollow Sun sits about 6 degrees under the board plane (world_sky.gd
# place_landmarks: the camera looks down, so a Sun in the frame is below the horizon), and a key aimed straight at it lit
# every hull from below (dark decks). The key keeps the Sun's bearing, so shadows still fall away from the Sun on screen,
# and never comes from lower than V2's grazing angle above the plane (R545). The reflection lobe keeps the true Sun.
static func aim_key(key: DirectionalLight3D, landmark := Vector3.ZERO) -> void:
	var ray := key_toward(landmark)
	var up := Vector3.RIGHT if absf(ray.y) > 0.999 else Vector3.UP
	key.basis = Basis.looking_at(-ray, up)


# The legacy halo and the independent fog-only light retain R545's original scattering.
static func sky_sun_direction() -> Vector3:
	return -KEY_DIR.normalized()


# Fog ignores light cull masks. Keep the fog-only light aligned to the board's live landmark
# direction and colour (issue 3129 N2), independently of the grazing hull key. This source neither
# lights meshes nor spends a shadow map.
static func align_fog_key(parent: Node, sun_dir := Vector3.ZERO, sun_col := KEY_COL) -> void:
	if parent == null:
		return
	var fog_key := parent.get_node_or_null("LookFogKey") as DirectionalLight3D
	if fog_key == null:
		return
	var ray := sun_dir.normalized() if sun_dir.length() > 0.001 else sky_sun_direction()
	var up := Vector3.RIGHT if absf(ray.y) > 0.999 else Vector3.UP
	fog_key.basis = Basis.looking_at(-ray, up)
	fog_key.light_color = sun_col


static func apply_fog_key(parent: Node, enabled: bool, sun_dir := Vector3.ZERO, sun_col := KEY_COL) -> void:
	var fog_key := parent.get_node_or_null("LookFogKey") as DirectionalLight3D
	if enabled and ship_look_v2_enabled() and RenderingServer.get_current_rendering_method() == "forward_plus":
		if fog_key == null:
			fog_key = DirectionalLight3D.new()
			fog_key.name = "LookFogKey"
			fog_key.light_energy = KEY_ENERGY
			fog_key.light_cull_mask = 0
			fog_key.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
			parent.add_child(fog_key)
		align_fog_key(parent, sun_dir, sun_col)
		fog_key.show()
	elif fog_key != null:
		fog_key.hide()


# ---------------------------------------------------------------- the board's landmark light (issue 3062, R554 item 2)
# Ryan, Dec 6 2026 (R554): the key and rim follow the board's landmark, and the ships reflect the real battle sky. One
# calibrated rig still lights every board: the key keeps V2's strength, specular budget and shadow, the fill keeps its
# share, the rim keeps its energy. Only where the light comes from, and its colour, follow the landmark:
#   deadstar  the Hollow Sun sits on the board (rules.gd puts the well near the middle), so one sun direction would light
#             half the fleet from the wrong side. The disc becomes the key: amber, at the key's strength on the "ref_hexes"
#             ring. "dir_share" of the disc's light is a directional light aimed from the disc as seen on that ring
#             (look_disc_key.gd, LookDiscKey), which casts the board's shadows with the key's cascades; the rest stays on
#             the disc's own omni (world.gd dead_star) with no shadow, a gentle falloff ("decay") so ships near the well
#             read warmer (Neon blocker 2, Dec 6: a cube shadow over the whole board was 15 times coarser than the
#             cascades and took a slot of the positional atlas #3063's blast shadows share). The directional key (aimed at
#             the sky's Hollow Sun) keeps "sky_share" of the key's strength with no shadow, so a hull's camera side,
#             turned from the disc, still shows its shape. The well sits under the board plane, so LookDiscKey keeps the
#             disc's bearing but comes from V2's grazing angle just above the plane (long shadows, the low angle R545 gave
#             the V2 key): aimed from the well itself it lit the hulls from below (Neon r1 blocker 2, Dec 7). The true
#             direction to the disc ("disc_dir") still places the disc's band in the reflections.
#   planet    a planet fills part of the sky (the backdrop planet) or the board (a planet map): the fill and its bounce
#             come from that planet, in its own colour ("fill_mix" of the way from the cool fill), at the same strength.
#   open      neither: the calibrated key (aimed at the sky's Hollow Sun, world.gd _configure_sky) and fill, as before.
# The rim light (look_rim.gd) takes "rim_mix" of the landmark's colour and turns up to "rim_turn" degrees toward it, so
# a hull's bright edge sits on the landmark's side when the landmark is behind the ships. Reflections: "refl" below.
# Never an albedo change: hull materials are untouched. Probe: render/test/landmark_light_probe.gd.
const LANDMARK := {
	"deadstar": {"col": Color(1.0, 0.68, 0.40), "ref_hexes": 5.0, "decay": 0.5, "reach_k": 1.6, "sky_share": 0.22,
		"dir_share": 0.8, "rim_col": Color(1.0, 0.66, 0.38), "rim_mix": 0.6, "rim_turn": 35.0},
	"planet": {"fill_mix": 0.65, "rim_mix": 0.3, "rim_turn": 25.0},
	"open": {"rim_mix": 0.0, "rim_turn": 0.0},
}
const HEX_W := 17.3205   # one hex across in world units (board.gd HS * sqrt 3)
const DISC_KEY_SCRIPT := "res://render/look_disc_key.gd"

# The board's positional (cube) shadow budget, shared by every OmniLight3D that casts (Neon blocker 2, Dec 6). A light
# that casts a cube shadow joins CUBE_SHADOW_GROUP while it casts; #3063's blast lights ask cube_shadows_left() first.
# The dead-star disc spends none (its shadows are LookDiscKey's cascades).
const CUBE_SHADOW_MAX := 2
const CUBE_SHADOW_GROUP := "vs_cube_shadow"


static func cube_shadows_left(tree: SceneTree) -> int:
	var used := 0
	if tree != null:
		for n in tree.get_nodes_in_group(CUBE_SHADOW_GROUP):
			var o := n as OmniLight3D
			if o != null and o.is_visible_in_tree() and o.shadow_enabled and o.omni_shadow_mode == OmniLight3D.SHADOW_CUBE:
				used += 1
	return maxi(CUBE_SHADOW_MAX - used, 0)

# Reflections (world_sky.gd, the cubemap pass only, so specular only: the ambient is a flat colour and never samples the
# sky, so the diffuse stays dark). sky_gain lifts the real sky the reflection probe already draws (baked nebula, the sky's
# Hollow Sun disc, the P1 galaxy) over the #1679 gradient; planet_k is the backdrop planet's disc (lit side) and well_k the
# dead-star disc's warm band, which are meshes the probe cannot see, so the sky pass draws them at their real bearing.
const REFL := {"sky_gain": 1.6, "planet_k": 0.55, "well_k": 0.9, "well_col": Color(1.0, 0.58, 0.28)}

# The battle starfield about 1.5 stops dimmer (R554; moved from issue 3067). RULEBOOK 10.11's 400 star centres stay:
# dimmer, not fewer. Scales the star layers and the embedded lamp stars, never the gas, galaxy or Hollow Sun.
const STAR_DIM := 0.3536   # 2 ^ -1.5


static func landmark_kind(deadstar: bool, has_planet: bool) -> String:
	if deadstar:
		return "deadstar"
	return "planet" if has_planet else "open"


static func landmark_of(kind: String) -> Dictionary:
	var d: Dictionary = (LANDMARK.get(kind, LANDMARK["open"]) as Dictionary).duplicate()
	d.merge((tune.get("landmark", {}) as Dictionary).get(kind, {}), true)
	return d


static func refl_of() -> Dictionary:
	var d: Dictionary = REFL.duplicate()
	d.merge(tune.get("refl", {}), true)
	return d


# Godot 4's omni falloff (scene_forward_clustered light code, get_omni_attenuation): a window to zero at the range times
# distance to the minus decay.
static func omni_falloff(d: float, reach: float, decay: float) -> float:
	var nd := pow(d / maxf(reach, 0.001), 4.0)
	nd = maxf(1.0 - nd, 0.0)
	return nd * nd * pow(maxf(d, 0.0001), -decay)


# The disc light's energy so its light on the reference ring equals the calibrated key's.
static func disc_key_energy(key_e: float, ref_d: float, reach: float, decay: float) -> float:
	return key_e / maxf(omni_falloff(ref_d, reach, decay), 1e-6)


static func key_energy() -> float:
	return float(v2_of("key")) if ship_look_v2_enabled() else KEY_ENERGY


# The fill's colour on a planet board: the planet's own colour at the cool fill's brightness, fill_mix of the way.
static func planet_fill_colour(planet_col: Color, mix := -1.0) -> Color:
	var k := float(landmark_of("planet").get("fill_mix", 0.65)) if mix < 0.0 else mix
	var lum := planet_col.get_luminance()
	var want := FILL_COL.get_luminance()
	var c := planet_col * (want / maxf(lum, 0.001)) if lum > 0.001 else FILL_COL
	c.a = 1.0
	return FILL_COL.lerp(c, clampf(k, 0.0, 1.0))


# The scene's fill light: the battle's one plain DirectionalLight3D beside the key (apply() aims it). The rim lights
# carry a script and the fog key a name, so neither is taken for it.
static func fill_of(key: DirectionalLight3D) -> DirectionalLight3D:
	var parent := key.get_parent() if key != null else null
	if parent == null:
		return null
	for c in parent.get_children():
		if c is DirectionalLight3D and c != key and c.get_script() == null and not String(c.name).begins_with("Look"):
			return c as DirectionalLight3D
	return null


# Toward the key's source for a sky Sun direction (aim_key): the Sun itself when it is at least V2's grazing angle up,
# else its bearing at that angle.
static func key_toward(landmark := Vector3.ZERO) -> Vector3:
	var ray := sun_direction(landmark)
	return ray if ray.y >= graze_up() else graze_dir(ray)


# Toward a light that grazes the board from just above it: the bearing of `flat` on the board plane, tipped up to V2's
# grazing elevation (14 degrees, R596), so the light falls on the decks (Neon r1 blocker 2: the dead-star disc and the
# sky's Hollow Sun both sit under the plane, and aimed from there they lit hulls from below).
static func graze_up() -> float:
	var up := key_elevation()   # issue 4404: a trial elevation lifts the low suns with the key
	if not is_nan(up):
		return sin(up)
	return absf(V2_KEY_DIR.normalized().y)


# Issue 3062 (Neon r2 blocker 2): a fill source direction raised to at least the calibrated fill's elevation (FILL_DIR,
# about 11.8 degrees above the board plane), keeping its flat bearing. A source already higher is left alone.
static func fill_up(src: Vector3) -> Vector3:
	var floor_y := -FILL_DIR.normalized().y
	var s := src.normalized()
	if s.y >= floor_y:
		return s
	var h := Vector3(s.x, 0.0, s.z)
	h = h.normalized() if h.length() > 0.001 else Vector3(-FILL_DIR.x, 0.0, -FILL_DIR.z).normalized()
	return (h * sqrt(1.0 - floor_y * floor_y) + Vector3.UP * floor_y).normalized()


static func graze_dir(flat: Vector3) -> Vector3:
	var h := Vector3(flat.x, 0.0, flat.z)
	h = h.normalized() if h.length() > 0.001 else -Vector3(V2_KEY_DIR.x, 0.0, V2_KEY_DIR.z).normalized()
	var up := graze_up()
	return (h * sqrt(1.0 - up * up) + Vector3.UP * up).normalized()


# Points the scene's lights at the board's landmark. `ctx`: kind, and for deadstar "disc" (the well's OmniLight3D),
# "well" (its position), "board_c" (the board's centre) and "board_far" (the farthest board point from the well); for
# planet "planet_dir" (toward the planet, from the board) and "planet_col". Safe to call again on a kept stage: every
# light is set whatever the last board was. Returns what it did, for the probe.
static func landmark_rig(key: DirectionalLight3D, ctx: Dictionary) -> Dictionary:
	var kind := String(ctx.get("kind", "open"))
	var L := landmark_of(kind)
	var out := {"kind": kind}
	var fill := fill_of(key)
	var key_e := key_energy()
	var share := clampf(float(L.get("sky_share", 0.0)), 0.0, 1.0) if kind == "deadstar" else 1.0
	if key != null:
		key.visible = share > 0.0
		key.light_energy = key_e * share
		key.shadow_enabled = kind != "deadstar"   # LookDiscKey casts the dead-star board's shadows
		out["key_dir"] = key.global_transform.basis.z if key.is_inside_tree() else key.transform.basis.z
		out["key_share"] = share
	if fill != null:
		var fdir := FILL_DIR.normalized()
		var fcol := FILL_COL
		if kind == "planet" and ctx.get("planet_dir") is Vector3 and not (ctx["planet_dir"] as Vector3).is_zero_approx():
			var to_planet: Vector3 = (ctx["planet_dir"] as Vector3).normalized()
			# Issue 3020's floor needs the fill from almost straight opposite the key (it lifts the turned-away
			# hemisphere). The planet's bounce keeps that: a planet on the key's side is mirrored across the plane square
			# to the key, then the source sits halfway between that and straight opposite the key.
			var to_key: Vector3 = (out.get("key_dir", -KEY_DIR) as Vector3).normalized()
			var far := to_planet
			if to_planet.dot(to_key) > 0.0:
				far = to_planet - 2.0 * to_planet.dot(to_key) * to_key
			var src := (far.normalized() - to_key).normalized() if (far.normalized() - to_key).length() > 0.001 else -to_key
			# Neon r2 blocker 2: a planet under the horizon put the source 15 degrees below the board, so the fill lit
			# undersides and the hulks' upper flanks crushed. Keep its bearing; never lower than the calibrated fill.
			src = fill_up(src)
			fdir = -src   # the fill shines from the planet's side, away from the key, toward the board
			fcol = planet_fill_colour(ctx.get("planet_col", FILL_COL))
		var up := Vector3.RIGHT if absf(fdir.y) > 0.999 else Vector3.UP
		fill.transform = Transform3D(Basis.looking_at(fdir, up), Vector3.ZERO)
		fill.light_color = fcol
		out["fill_dir"] = -fdir   # toward the fill's source, like key_dir
		out["fill_col"] = fcol
	var disc := ctx.get("disc") as OmniLight3D
	if kind == "deadstar" and disc != null:
		var reach := float(ctx.get("board_far", 200.0)) * float(L["reach_k"])
		var ref_d := float(L["ref_hexes"]) * HEX_W
		disc.light_color = L["col"]
		disc.omni_range = reach
		disc.omni_attenuation = float(L["decay"])
		var dir_share := clampf(float(L.get("dir_share", 0.0)), 0.0, 1.0)
		disc.light_energy = disc_key_energy(key_e * (1.0 - share) * (1.0 - dir_share), ref_d, reach, float(L["decay"]))
		disc.light_specular = float(v2_of("key_spec")) if ship_look_v2_enabled() else 1.0
		disc.light_volumetric_fog_energy = 0.0 if ship_look_v2_enabled() else 1.0   # the fog keeps LookFogKey's light
		disc.shadow_enabled = false   # Neon blocker 2: LookDiscKey's cascades carry the shadows
		if disc.is_in_group(CUBE_SHADOW_GROUP):
			disc.remove_from_group(CUBE_SHADOW_GROUP)
		var well: Vector3 = ctx.get("well", disc.global_position if disc.is_inside_tree() else disc.position)
		var bc: Vector3 = ctx.get("board_c", Vector3.ZERO)
		# a point on the reference ring, on the board plane, on the board centre's side of the well; with the well at the
		# board centre, the ring point opposite the sky's Hollow Sun, so the disc's light keeps the sky key's bearing (one
		# shadow direction on the board; the old fallback, +X, missed the bench ship by 41 degrees, Neon r1)
		var sky_to: Vector3 = out.get("key_dir", -KEY_DIR)
		var out_dir := Vector3(bc.x - well.x, 0.0, bc.z - well.z)
		if out_dir.length() <= 1.0:
			out_dir = Vector3(-sky_to.x, 0.0, -sky_to.z)
		out_dir = out_dir.normalized() if out_dir.length() > 0.001 else Vector3.RIGHT
		var ring := Vector3(well.x, 0.0, well.z) + out_dir * ref_d
		out["disc_dir"] = (well - ring).normalized()   # toward the disc, as seen from the reference ring (reflections)
		out["key_dir"] = graze_dir(-out_dir)   # the disc's bearing at V2's grazing angle, from above the plane
		var dk := disc_key(key)
		if dk != null:
			var kd: Vector3 = out["key_dir"]
			dk.transform = Transform3D(Basis.looking_at(-kd, Vector3.UP if absf(kd.y) < 0.999 else Vector3.RIGHT), Vector3.ZERO)
			dk.light_color = L["col"]
			dk.light_energy = key_e * (1.0 - share) * dir_share
			dk.light_specular = disc.light_specular
			dk.light_volumetric_fog_energy = 0.0 if ship_look_v2_enabled() else 1.0
			dk.shadow_enabled = dk.light_energy > 0.0
			dk.set("low", ctx.get("quality", "max") == "low")
			for p in ["shadow_bias", "shadow_normal_bias", "shadow_blur", "directional_shadow_mode",
					"directional_shadow_split_1", "directional_shadow_split_2", "directional_shadow_split_3",
					"directional_shadow_fade_start",
					"directional_shadow_blend_splits", "directional_shadow_max_distance"]:
				dk.set(p, key.get(p))
			dk.visible = dk.light_energy > 0.0
			out["disc_key_energy"] = dk.light_energy
			out["disc_key_shadow"] = dk.shadow_enabled
		out["key_e_ring"] = disc.light_energy * omni_falloff(ref_d, reach, float(L["decay"])) + float(out.get("disc_key_energy", 0.0))
		out["disc_energy"] = disc.light_energy
		out["disc_shadow"] = disc.shadow_enabled
	elif key != null and key.get_parent() != null:
		var dk_off := key.get_parent().get_node_or_null("LookDiscKey") as DirectionalLight3D
		if dk_off != null:
			dk_off.visible = false
			dk_off.shadow_enabled = false
	var rim := key.get_parent().get_node_or_null("LookRim") if key != null and key.get_parent() != null else null
	var rim_soft := key.get_parent().get_node_or_null("LookRimSoft") if key != null and key.get_parent() != null else null
	var rim_col: Color = L.get("rim_col", RIM["color"])
	if kind == "planet":
		rim_col = planet_fill_colour(ctx.get("planet_col", FILL_COL), 1.0).lerp(Color.WHITE, 0.35)
	var lm_pos: Vector3 = ctx.get("well", Vector3.INF) if kind == "deadstar" else Vector3.INF
	var lm_dir: Vector3 = ctx.get("planet_dir", Vector3.ZERO) if kind == "planet" else Vector3.ZERO
	for r in [rim, rim_soft]:
		if r != null and r.has_method("set_landmark"):
			r.call("set_landmark", rim_col, float(L.get("rim_mix", 0.0)), float(L.get("rim_turn", 0.0)), lm_pos, lm_dir)
	# issue 3062: the front fill takes the landmark's light (the disc's amber or the planet's hue), never turned
	var front := key.get_parent().get_node_or_null("LookFront") if key != null and key.get_parent() != null else null
	if front != null and front.has_method("set_landmark"):
		var front_col: Color = L.get("col", FILL_COL) if kind == "deadstar" else (out.get("fill_col", FILL_COL) as Color)
		front.call("set_landmark", front_col, float(front_of()["tint"]) if kind != "open" else 0.0, 0.0)
		out["front_col"] = (front as Light3D).light_color
	if rim != null:
		out["rim_col"] = (rim as Light3D).light_color
		out["rim_turn"] = float(L.get("rim_turn", 0.0))
	var sun_col: Color = KEY_COL
	if kind == "deadstar":
		sun_col = L.get("col", KEY_COL)
	elif kind == "planet":
		sun_col = KEY_COL.lerp(ctx.get("planet_col", out.get("fill_col", FILL_COL)), 0.35)
	out["sun_col"] = sun_col
	if key != null and key.get_parent() != null:
		align_fog_key(key.get_parent(), out.get("key_dir", sky_sun_direction()), sun_col)
	return out


# Issue 1777: the faction's native Godot material channels (V2 "pbr").
static func _pbr_channels(m: BaseMaterial3D, faction: String, authored := false) -> void:
	faction = FactionIds.stem(faction)
	var p: Dictionary = (v2_of("pbr") as Dictionary).get(faction, {})
	var coat := float(p.get("authored_coat", p.get("coat", 0.0))) if authored else float(p.get("coat", 0.0))
	var coat_rough := float(p.get("coat_rough", 0.3))
	# issue 1423 run 16: an authored surface may carry its own clearcoat in its glTF extras (coat, coat_rough), baked by its
	# paint stack with the roughness it was tuned against (E15: none, so the faction coat stops drawing a grey crown cap and
	# white bevel dashes over its baked roughness). Surfaces without it keep the faction values.
	var extras = m.get_meta("extras", {})
	var own_coat: bool = authored and extras is Dictionary and (extras as Dictionary).has("coat")
	if own_coat:
		coat = float(extras["coat"])
		coat_rough = float((extras as Dictionary).get("coat_rough", coat_rough))
	if not authored:   # issue 4977: authored silver keeps the metal it was painted with
		m.metallic *= float(p.get("metal_k", 1.0))
	if float(p.get("aniso", 0.0)) > 0.0:
		m.anisotropy_enabled = true
		m.anisotropy = float(p["aniso"])
	if coat > 0.0:
		m.clearcoat_enabled = true
		m.clearcoat = coat
		m.clearcoat_roughness = coat_rough
	elif own_coat:
		# an explicit baked zero also clears a coat the imported or copied material already carries (Artoo on PR 3104)
		m.clearcoat_enabled = false
	if float(p.get("sss", 0.0)) > 0.0:
		m.subsurf_scatter_enabled = true
		m.subsurf_scatter_strength = float(p["sss"])
	var back: Array = p.get("back", [])
	if back.size() >= 3:
		m.backlight_enabled = true
		m.backlight = Color(float(back[0]), float(back[1]), float(back[2]))

const DETAIL_DIR := "res://assets/ships/detail/"
const MM_DETAIL_DIR := DETAIL_DIR + "mm_trial/"
const DETAIL_FACTIONS := ["voidsworn", "hegemony", "corsair", "chorus", "ithar", "deathless"]
const MM_TRIAL := preload("res://render/mm_trial.gd")
static var _detail := {}   # grain path -> [grain texture, normal texture, detail share]
static var _pilot_tex_cache := {}   # issue 4125 pilot Arms C/D metallic F0 lift texture cache (cleared in clear_static)
static var pilot_arm_override := ""   # issue 4125: optional bench/test override ("", "A", "B", "C", "D")
static var _baking_hull := false   # issue 4125: true only inside offline bake_hull_material()


# Issue 1204: the detail maps and fitted hull materials are GPU resources held in statics; dropped before quit
# (render/static_caches.gd).
static func clear_static() -> void:
	_detail.clear()
	_fit_cache.clear()
	_pilot_tex_cache.clear()
	_micro.clear()


# Issue 4125: optional pilot arm for the H9_23 / H10_23 lighting benchmark ("A", "B", "C", "D"; "" = default Wave A).
static func pilot_arm() -> String:
	var raw := pilot_arm_override if not pilot_arm_override.is_empty() else OS.get_environment("VS_PILOT_ARM")
	var arm := raw.strip_edges().to_upper()
	return arm if arm in ["A", "B", "C", "D"] else ""


# The fitted copies are keyed by one battle's look materials; ShipView.clear_look_cache drops them with its own cache at
# the end of each battle, so a run does not pin old battles' materials (Antigravity audit, PR 1786).
static func clear_fit_cache() -> void:
	_fit_cache.clear()


static func v2_of(key: String):
	var t: Dictionary = tune.get("v2", {})
	if t.has(key):
		return t[key]
	if key == "key_spec" and pilot_arm() in ["A", "B", "C"]:
		return 0.70
	if STAGE1.has(key) and stage1() and not _baking_hull:   # issue 4843: a bake always holds the shipped look
		return STAGE1[key]
	return V2[key]


# Issue 4169: grain tiles per game unit for a faction's hulls. Takes a game id, a stem or "station" (which wears the
# Directorate's grain, READ "detail"). The opt-in mm_trial maps were drawn for the old 0.9. A bench tune of v2 "tiles"
# still moves every faction at once, so one tune file can put the old scale back for a comparison.
const TRIAL_TILES := 0.9
static func tiles_of(faction: String) -> float:
	var t: Dictionary = tune.get("v2", {})
	if t.has("tiles"):
		return float(t["tiles"])
	if MM_TRIAL.enabled():
		return TRIAL_TILES
	return _default_tiles(FactionIds.stem(faction), v2_of("faction_tiles"))


static func _default_tiles(stem: String, table: Dictionary) -> float:
	return float(table.get(str((READ.get(stem, {}) as Dictionary).get("detail", stem)), V2["tiles"]))


# The faction's grain, normal and blend share, or [] when the faction has none.
static func detail_maps(faction: String) -> Array:
	faction = FactionIds.stem(faction)
	if not faction in DETAIL_FACTIONS:
		return []
	if MM_TRIAL.enabled():
		return _load_detail_pair(MM_DETAIL_DIR + faction, faction)
	return _load_detail_pair(DETAIL_DIR + faction)


# Issue 4396 (Refs #4366): the faction's micro-material arrays [colour and roughness, normal and cavity], a layer per material slot,
# or [] when they are not baked (the hull keeps its grain). Missing or broken arrays are reported once per faction, not once per
# surface. Built by render/build_assets.gd bake_micro_arrays(), never by Godot's layered importer.
const MICRO_LAYERS := 5   # four of the faction's own materials, then the fasteners all six share
static var micro_dir := "res://gen/tex/"   # not GPU: a check may point it at its own bake
static var _micro := {}   # asset stem -> [Texture2DArray, Texture2DArray] or [] (cleared in clear_static)
static func micro_arrays(faction: String) -> Array:
	faction = FactionIds.stem(faction)
	if _micro.has(faction):
		return _micro[faction]
	var pair := []
	for part in ["a", "n"]:
		var path := "%smicro_%s_%s.res" % [micro_dir, faction, part]
		var t := load(path) as Texture2DArray if ResourceLoader.exists(path) else null
		if t == null or t.get_layers() != MICRO_LAYERS:
			push_error("LOOK: no micro-materials for %s (%s is missing or unusable), so its hulls keep the plain grain. Run the asset build." % [faction, path])
			pair = []
			break
		pair.append(t)
	_micro[faction] = pair
	return pair


static func _load_detail_pair(prefix: String, trial_faction := "") -> Array:
	if not _detail.has(prefix):
		var g := prefix + "_grain.png"
		var n := prefix + "_n.png"
		var grain: Texture2D
		var normal: Texture2D
		if trial_faction.is_empty():
			grain = load(g) as Texture2D if ResourceLoader.exists(g) else null
			normal = load(n) as Texture2D if ResourceLoader.exists(n) else null
		else:
			grain = MM_TRIAL.load_tile(trial_faction, g)
			normal = MM_TRIAL.load_tile(trial_faction, n)
		_detail[prefix] = [grain, normal, _alpha_of(grain)] if grain != null and normal != null else []
	return _detail[prefix]


# The grain's alpha (the layer's share), read once per faction.
static func _alpha_of(t: Texture2D) -> float:
	var img := t.get_image() if t != null else null
	if img == null:
		return 0.0
	if img.is_compressed():
		img.decompress()
	return img.get_pixel(0, 0).a


# Issue 4440: where a legacy hull's plating turns from one axis to the next, the triplanar grain drew two or three tiles over
# each other in a wide band, which read as coarse mottling. A sharper blend keeps one tile per face. A hull wearing its micro-materials
# (micro_lib: 1, arrays present) keeps the soft blend it was tuned on. The grain's size and strength stay as they are: "faction_tiles" also
# drives make_detail_maps.py and make_micro_libs.py. Set at load as well as in the bake, so no baked hull goes stale.
const GRAIN_BLEND := 4.0
const LEGACY_GRAIN_BLEND := 10.0
static func _grain_blend(m: BaseMaterial3D) -> void:
	# An offline bake may run before the arrays exist, so it takes the file's word and ensure_ao_floor() asks again at load.
	var micro := HULL_SURFACE._opts_in(m) and (_baking_hull or not HULL_SURFACE._micro(m).is_empty())
	m.uv2_triplanar_sharpness = GRAIN_BLEND if micro else LEGACY_GRAIN_BLEND


# Issue 1777: lay the faction's micro-detail on a hull material. Godot's detail layer mixes the detail normal in by the
# grain's alpha (a), which would flatten the baked relief by that share; the normal scale is raised by 1 / (1 - a) so the
# baked relief keeps its full depth and the micro relief rides on top. Tiles are per object-space unit here; ShipView
# rescales them per hull once it knows the hull's fitted scale (detail_fit).
static func _detail_layer(m: BaseMaterial3D, faction: String, maps_override: Array = []) -> void:
	var maps := maps_override if not maps_override.is_empty() else detail_maps(faction)
	if maps.is_empty():
		return
	var grain := maps[0] as Texture2D
	var a := float(maps[2])   # one constant alpha per grain map stores the detail layer's share
	m.detail_enabled = true
	m.detail_blend_mode = BaseMaterial3D.BLEND_MODE_MUL
	m.detail_uv_layer = BaseMaterial3D.DETAIL_UV_2
	m.detail_albedo = grain
	m.detail_normal = maps[1]
	m.uv2_triplanar = true
	m.uv2_world_triplanar = false
	_grain_blend(m)
	m.uv2_scale = Vector3.ONE * tiles_of(faction)
	if not m.normal_enabled:
		m.normal_enabled = true   # no baked normal map: Godot's flat default sits under the detail
	m.normal_scale = m.normal_scale / maxf(1.0 - a, 0.2)
	m.set_meta("look_detail", faction)


# Issue 1777: the hull material for one fitted scale. ShipView's look cache shares one material per glb material and
# faction, but two ships from one glb can be fitted at different lengths, and the grain scale lives on the material; so
# each fitted scale gets its own copy (cached, so ships of one size still share). A material with no detail layer is
# returned as it is. The Board audit of PR 1786 found the clash.
static var _fit_cache := {}   # "material id|k" -> material (cleared in clear_static)
static func fitted(m: Material, k: float, stage_paint: Variant = null) -> Material:
	if HULL_SURFACE.is_wrapped(m):
		return HULL_SURFACE.wrap(fitted(HULL_SURFACE.source_of(m), k, stage_paint))   # issue 4355
	var b := m as BaseMaterial3D
	if b == null or not b.detail_enabled or not b.has_meta("look_detail"):
		return m
	if is_detail_fitted(b, k):
		ensure_ao_floor(b)
		return b
	var key := "%d|%.3f|%s|%s" % [m.get_instance_id(), absf(k), pilot_arm(), LOOK_BENT_NORMAL.cache_key(m)]
	var cache: Dictionary = _fit_cache if stage_paint == null else stage_paint
	if not cache.has(key):
		var c := hull_copy(b)   # issue 3020 r4: keeps the AO floor (a bare duplicate() dropped it on every ShipView hull)
		detail_fit(c, k)
		if c.has_meta("look_baked_k"):
			c.set_meta("look_baked_k", absf(k))
		cache[key] = c
	return cache[key]


# Issue 1777: after ShipView fits a hull (scale k from object space to game units), keep the grain the same size in game
# units on every hull. Only materials that carry the detail layer change.
static func detail_fit(m: Material, k: float) -> void:
	var b := _unwrapped(m) as BaseMaterial3D
	if b == null or not b.detail_enabled or not b.has_meta("look_detail"):
		return
	b.uv2_scale = Vector3.ONE * tiles_of(str(b.get_meta("look_detail"))) * absf(k)
	if HULL_SURFACE.is_wrapped(m):
		HULL_SURFACE.refit(m, b)   # issue 4355


static func read_of(faction: String) -> Dictionary:
	faction = FactionIds.stem(faction)
	var r: Dictionary = (READ.get(faction, {}) as Dictionary).duplicate()
	var t: Dictionary = tune.get("read", {})
	if t.has(faction):
		r.merge(t[faction], true)
	if t.has("*") and not r.is_empty():
		var g: Dictionary = t["*"]
		if g.has("lift_k"):
			r["lift"] = float(r.get("lift", 1.0)) * float(g["lift_k"])
	return r


# Issue 3062: the dead-star board's shadow light (look_disc_key.gd), a sibling of the key, made once and reused.
static func disc_key(key: DirectionalLight3D) -> DirectionalLight3D:
	if key == null or key.get_parent() == null:
		return null
	var dk := key.get_parent().get_node_or_null("LookDiscKey") as DirectionalLight3D
	if dk == null:
		dk = DirectionalLight3D.new()
		dk.set_script(load(DISC_KEY_SCRIPT))
		dk.name = "LookDiscKey"
		key.get_parent().add_child(dk)
	dk.set("key", key)
	return dk


static func front_of() -> Dictionary:
	var r := FRONT.duplicate()
	r.merge(tune.get("front", {}), true)
	return r


static func rim_of() -> Dictionary:
	var r := RIM.duplicate()
	if ship_look_v2_enabled():
		r["spec"] = float(v2_of("rim_spec"))
		r["energy"] = float(v2_of("rim_energy"))
		r["soft_energy"] = float(v2_of("rim_soft_energy"))
	r.merge(tune.get("rim", {}), true)
	return r


# Issue 1262: the cheaper 4K Max items (ssil, underlay, cards) can be switched back to the old way for the
# before and after timing and pictures: VS_1262_OLD=all or a comma list. Capture only; never set in play.
static func perf_old(item: String) -> bool:
	var v := OS.get_environment("VS_1262_OLD")
	return v != "" and (v == "all" or item in v.split(","))


static func msaa_for_quality(quality: String) -> Viewport.MSAA:
	match quality:
		"low": return Viewport.MSAA_DISABLED
		"high": return Viewport.MSAA_2X
		_: return Viewport.MSAA_4X


# Issue 3062 (R554 item 8): the post effects Ryan approved (POST_FX_APPROVED: the LUT grade, close-up depth of field, selective
# SSR, the capital death shockwave) go on by default in Forward+ once their PC look passes (Neon blocker 8, Dec 6: the
# OPUS3062_LIGHT sheets show each on and off, and its timing run measures each). Until then only the LUT, on as before,
# is in POST_FX_ON; the flip is the one line "const POST_FX_ON := POST_FX_APPROVED". A flag in POST_FX_ON turns off with
# VS_BATTLE_<flag>=0; any other turns on with =1. The dead-star lens (LENSING) and terrain scorch (DECALS) were not in
# what Ryan saw: they stay opt in until he picks.
const POST_FX_APPROVED := ["LUT", "DOF", "SSR", "SHOCKWAVE"]
const POST_FX_ON := POST_FX_APPROVED


# Issue 4977: the engine's own numbers. Max ran 0.45 and 0.25, which made tight polished bevels duller there than on High.
const ROUGHNESS_LIMITER_AMOUNT := 0.25
const ROUGHNESS_LIMITER_LIMIT := 0.18


static func apply_roughness_limiter(active: bool) -> void:
	if active:
		RenderingServer.screen_space_roughness_limiter_set_active(true, ROUGHNESS_LIMITER_AMOUNT, ROUGHNESS_LIMITER_LIMIT)
	else:
		var def_en := bool(ProjectSettings.get_setting("rendering/anti_aliasing/screen_space_roughness_limiter/enabled", true))
		var def_amt := float(ProjectSettings.get_setting("rendering/anti_aliasing/screen_space_roughness_limiter/amount", 0.25))
		var def_lim := float(ProjectSettings.get_setting("rendering/anti_aliasing/screen_space_roughness_limiter/limit", 0.18))
		RenderingServer.screen_space_roughness_limiter_set_active(def_en, def_amt, def_lim)


static func post_fx_enabled(flag: String, display_name: Callable = DisplayServer.get_name,
		rendering_method: Callable = RenderingServer.get_current_rendering_method) -> bool:
	var value := OS.get_environment("VS_BATTLE_" + flag)
	return (value != "0" if flag in POST_FX_ON else value == "1") \
		and display_name.call() != "headless" \
		and rendering_method.call() == "forward_plus"


# Issue 3062 (Artoo on PR 3089): the battle defaults above are for the battle. A screen outside it (the flagship podium's
# far DoF) keeps the old opt-in default until it has its own look proof: on only with VS_BATTLE_<flag>=1.
static func post_fx_opt_in(flag: String, display_name: Callable = DisplayServer.get_name,
		rendering_method: Callable = RenderingServer.get_current_rendering_method) -> bool:
	return OS.get_environment("VS_BATTLE_" + flag) == "1" \
		and display_name.call() != "headless" \
		and rendering_method.call() == "forward_plus"


const BATTLE_LUTS := {
	"frontier": "res://assets/luts/frontier.png",
	"nebula": "res://assets/luts/nebula.png",
	"world": "res://assets/luts/world.png",
	"boneyard": "res://assets/luts/boneyard.png",
	"deep": "res://assets/luts/deep.png",
	"deadstar": "res://assets/luts/deadstar.png",
}
# issue 3018 run 2: Chorus left with its coat; a satin authored shell has nothing for SSR to mirror
# Issue 3062 (R555, R556: measure then raise): the 3062 timing bench measures SSR on every faction and at 64 steps
# (bench/battle_post_fx_bench.gd modes ssr_all and ssr_64, through tune "ssr_hulls" and "ssr_steps"); the measured ms
# and VRAM go beside these two lines, and whatever fits 12.5 ms and 16 GB stays.
# Issue 4977: so every metal and glass fleet reflects on Max, at 64 steps. Each measured 0.19 ms p50 over the baseline
# (contrib/neon/reviews/look_3062_light_r2.md). Chorus stays out.
const SSR_HULLS := ["voidsworn", "hegemony", "corsair", "ithar", "deathless"]
const MAX_SSR_STEPS := 64
const CINEMA_SSR_ENTER_R := 60.0
const CINEMA_SSR_EXIT_R := 68.0

const SSIL_RADIUS := 2.2
const SSIL_INTENSITY := 1.1
const SSIL_CALM_INTENSITY := 0.55
const SSIL_SHARPNESS := 0.96
const SSIL_NORMAL_REJECTION := 1.0
const SSIL_BLUR_PASSES := 3
const SSIL_FADE_FROM := 180.0
const SSIL_FADE_TO := 420.0
const SSIL_RAMP_S := 0.15
const SSIL_CALM_RAMP_S := 0.35
const SSAO_WITH_SSIL := 0.75


static func ssil_quality() -> int:
	return RenderingServer.ENV_SSIL_QUALITY_HIGH if stage1() else RenderingServer.ENV_SSIL_QUALITY_MEDIUM   # issue 4843


static func configure_ssil_quality() -> void:
	RenderingServer.environment_set_ssil_quality(
		ssil_quality(),
		true,
		0.5,
		SSIL_BLUR_PASSES,
		SSIL_FADE_FROM,
		SSIL_FADE_TO
	)


static func warm_ssil_begin(env: Environment, quality: String, require_forward_plus := true) -> Dictionary:
	if env == null or quality != "max" or env.ssil_enabled:
		return {}
	if require_forward_plus and RenderingServer.get_current_rendering_method() != "forward_plus":
		return {}
	var saved := {
		"ssil_enabled": env.ssil_enabled,
		"ssil_intensity": env.ssil_intensity,
		"ssao_intensity": env.ssao_intensity,
	}
	env.ssil_enabled = true
	env.ssil_intensity = SSIL_INTENSITY
	env.ssao_intensity = SSAO_WITH_SSIL
	return saved


static func warm_ssil_end(env: Environment, saved: Dictionary) -> void:
	if env == null or saved.is_empty():
		return
	env.ssil_enabled = bool(saved.get("ssil_enabled", false))
	env.ssil_intensity = float(saved.get("ssil_intensity", SSIL_INTENSITY))
	env.ssao_intensity = float(saved.get("ssao_intensity", 1.0))


static func step_battle_ssil(env: Environment, quality: String, cinema: bool, hot_fracture: bool, weight: float, dt: float,
		reduce_flashing := false, rendering_method: Callable = RenderingServer.get_current_rendering_method) -> float:
	if env == null or quality != "max":
		if env != null and env.ssil_enabled:
			env.ssil_enabled = false
		return 0.0
	var always := cinema or perf_old("ssil") or stage1()
	var allow: bool = always or (hot_fracture and str(rendering_method.call()) == "forward_plus")
	var target := 1.0 if allow else 0.0
	var ramp_s := SSIL_CALM_RAMP_S if reduce_flashing else SSIL_RAMP_S
	var next_w := target if always else move_toward(weight, target, maxf(dt, 0.0) / ramp_s)
	var want_on := next_w > 0.001
	if env.ssil_enabled != want_on:
		env.ssil_enabled = want_on
	if want_on:
		var peak_i := SSIL_CALM_INTENSITY if reduce_flashing else SSIL_INTENSITY
		env.ssil_intensity = peak_i * next_w
	var base_ssao := float((v2_of("ssao") as Array)[0]) if ship_look_v2_enabled() else 1.6
	env.ssao_intensity = lerpf(base_ssao, SSAO_WITH_SSIL, next_w)
	return next_w


static func cinema_ssr_close(cam_r: float, was_close: bool) -> bool:
	return cam_r < CINEMA_SSR_EXIT_R if was_close else cam_r < CINEMA_SSR_ENTER_R


# The close Cinema view once added Meridian. It is always listed now (issue 4977), so the two view flags change nothing.
static func ssr_hulls(_cinema := false, _close_focus := false) -> Array:
	return tune.get("ssr_hulls", SSR_HULLS)


static func ssr_steps() -> int:
	return int(tune.get("ssr_steps", MAX_SSR_STEPS))


static func battle_lut(region: String) -> Texture3D:
	return load(BATTLE_LUTS.get(region, BATTLE_LUTS["frontier"])) as Texture3D


static func battle_grade(env: Environment, region: String) -> void:
	env.adjustment_color_correction = battle_lut(region) if post_fx_enabled("LUT") else null
	env.adjustment_enabled = env.adjustment_color_correction != null


static func battle_ssr(env: Environment, quality: String, units: Array, cinema := false, close_focus := false,
		display_name: Callable = DisplayServer.get_name,
		rendering_method: Callable = RenderingServer.get_current_rendering_method) -> void:
	if env == null:
		return
	# The half_size project setting (on by default) only picks the resolution, never whether SSR runs (issue 4977).
	var use_ssr: bool = post_fx_enabled("SSR", display_name, rendering_method) and ssr_candidate(quality, units, cinema, close_focus)
	if use_ssr != env.ssr_enabled:
		env.ssr_enabled = use_ssr
	if use_ssr and env.ssr_max_steps != ssr_steps():
		env.ssr_max_steps = ssr_steps()


static func ssr_candidate(quality: String, units: Array, cinema := false, close_focus := false) -> bool:
	if quality != "max":
		return false
	var hulls: Array = []
	for f in ssr_hulls(cinema, close_focus):
		hulls.append(FactionIds.stem(f))   # R590: the list and the tune may name stems or game ids
	# Issue 4337 (Pilot A): keep Max-quality SSR steady across the entire battle so killing or routing
	# the last ship that reflects never flips SSR off mid-battle; authored hull roughness stays untouched.
	for unit in units:
		if FactionIds.stem(unit.get("fac", "")) in hulls and not unit.get("squadron", false):
			return true
	return false


static func _agx_curve(env: Environment) -> void:
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.0
	env.tonemap_agx_white = 12.0
	env.tonemap_agx_contrast = 1.25


# r10 lighting pass: a slightly cool ambient against the warm key, so shadow sides read as depth, not flat grey
static func _cool_ambient(env: Environment, key_e: float) -> void:
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.86, 0.9, 1.0)
	env.ambient_light_energy = (float(v2_of("ambient")) if ship_look_v2_enabled() else 0.25) * key_e


# Issue 4440 (Playtest 9 note 016): the one light rig for a ship shown outside battle (shipyard cards and arc bench, flagship
# podium, fleet portraits, map miniatures), so a hull wears the same material on every screen: battle's AgX curve, ambient,
# key colour and energy, with the key at R596's grazing 14 degrees above the deck. yaw_deg turns the key about the ship, so
# each screen keeps its own lit side (0 lights it from +Z, behind a camera that looks down -Z). These stages have no sky
# reflections or rim lights, so the fill from the far side is stronger than battle's.
const STAGE_FILL := 0.75
const STAGE_FILL_UP := 24.0   # degrees above the deck
static func apply_ship_stage_env(env: Environment, key: DirectionalLight3D = null, fill: DirectionalLight3D = null, yaw_deg := 34.0) -> void:
	_agx_curve(env)
	_cool_ambient(env, key_energy())
	if key != null:
		key.rotation_degrees = Vector3(-rad_to_deg(asin(graze_up())), yaw_deg, 0.0)
		key.light_color = KEY_COL
		key.light_energy = key_energy()
	if fill != null:
		fill.rotation_degrees = Vector3(-STAGE_FILL_UP, yaw_deg + 180.0, 0.0)
		fill.light_color = FILL_COL
		fill.light_energy = STAGE_FILL
		fill.light_specular = 0.3


static func apply(env: Environment, key: DirectionalLight3D, fill: DirectionalLight3D, opts := {}) -> void:
	var tm := String(opts.get("tonemap", TONEMAP))
	var q := String(opts.get("quality", "max"))
	var v2 := ship_look_v2_enabled()
	var key_e := float(opts.get("key", v2_of("key") if v2 else KEY_ENERGY))
	if tm == "agx":
		_agx_curve(env)
	else:
		env.tonemap_mode = Environment.TONE_MAPPER_ACES
		env.tonemap_exposure = 1.0
		env.tonemap_white = 8.0
	_fx_gain(FX_GAIN.get(tm, 0.5556))
	_cool_ambient(env, key_e)
	env.glow_enabled = true
	env.glow_hdr_threshold = 0.8
	env.glow_hdr_scale = 2.0
	env.glow_intensity = 0.6
	env.glow_strength = 1.0
	env.glow_bloom = 0.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	# F3 (effects at distance): a little of the wider level 4 (and a touch more of level 3), so a small bright effect far
	# out gets a soft halo a few pixels wider than itself and reads; the tight levels 1 and 2 still carry the shape
	for lv in 7:
		env.set_glow_level(lv, [0.0, 0.6, 1.0, 0.6, 0.25, 0.0, 0.0][lv])
	env.ssao_enabled = q == "max"
	var cinema := bool(opts.get("cinema", false)) and q == "max"
	var ssil_always := q == "max" and (cinema or perf_old("ssil") or stage1())
	if stage1():   # issue 4843
		RenderingServer.sub_surface_scattering_set_quality(RenderingServer.SUB_SURFACE_SCATTERING_QUALITY_HIGH)
		RenderingServer.sub_surface_scattering_set_scale(STAGE1_SSS[0], STAGE1_SSS[1])
	# Issue 4125: half-res SSIL is configured with fade 180/420 on Max; always on in Cinema (or VS_1262_OLD=ssil),
	# and ramped on during hot fractures in standard Max (battle.gd). SSAO drops from 1.0 to 0.75 while SSIL is active.
	env.ssil_enabled = ssil_always
	if q == "max":
		configure_ssil_quality()
		env.ssil_radius = SSIL_RADIUS
		env.ssil_intensity = SSIL_INTENSITY
		env.ssil_sharpness = SSIL_SHARPNESS
		env.ssil_normal_rejection = SSIL_NORMAL_REJECTION
		env.ssao_radius = 1.2
		var base_ssao := float((v2_of("ssao") as Array)[0]) if v2 else 1.6
		env.ssao_intensity = SSAO_WITH_SSIL if (ssil_always and v2) else base_ssao
		env.ssao_detail = float((v2_of("ssao") as Array)[1]) if v2 else 0.5
		env.ssr_enabled = false
		env.sdfgi_enabled = false
	if key != null:
		key.position = Vector3.ZERO
		aim_key(key)
		key.light_color = KEY_COL
		key.light_energy = key_e
		key.light_volumetric_fog_energy = 0.0 if v2 else 1.0
		key.light_specular = float(v2_of("key_spec")) if v2 else 1.0
		key.shadow_enabled = true
		# Smooth the stippled self-shadows on the densely plated painted hulls.
		# Issue 1777 and R545: V2 tightens it so turrets, spires and ribs cast contact shadows onto the decks.
		key.shadow_normal_bias = float(v2_of("normal_bias")) if v2 else 2.0
		key.shadow_bias = float(v2_of("bias")) if v2 else 0.1
		key.shadow_blur = float(v2_of("shadow_blur")) if v2 else 1.0
		# issue 1437 (item 8): Low takes the cheaper soft filter and two splits; Max and High keep today's
		var low := q == "low"
		RenderingServer.directional_soft_shadow_filter_set_quality(RenderingServer.SHADOW_QUALITY_SOFT_LOW if low else RenderingServer.SHADOW_QUALITY_SOFT_HIGH)
		# Concentrate three cascades in the near half and reserve the fade for the far edge.
		key.directional_shadow_split_2 = 0.20
		key.directional_shadow_split_3 = 0.48
		key.directional_shadow_fade_start = 0.95
		apply_shadow_zoom(key, 0.0, low)
	if fill != null:
		fill.transform = Transform3D(Basis.looking_at(FILL_DIR.normalized(), Vector3.UP), Vector3.ZERO)
		fill.light_color = FILL_COL
		fill.light_energy = (float(v2_of("fill")) if v2 else FILL_SHARE) * key_e
		fill.light_volumetric_fog_energy = KEY_ENERGY * FILL_SHARE / fill.light_energy if v2 and fill.light_energy > 0.0 else 1.0
		fill.shadow_enabled = false
	if key != null and bool(opts.get("rim", true)):
		rim_light(key)


# Issue 362: the hulls' rim light, a sibling of the key light (one per scene, reused when apply runs again). Returns it,
# or null when the key light is not in a scene yet.
static func rim_light(key: DirectionalLight3D) -> DirectionalLight3D:
	var parent := key.get_parent()
	if parent == null:
		return null
	var l := parent.get_node_or_null("LookRim") as DirectionalLight3D
	if l == null:
		l = DirectionalLight3D.new()
		l.set_script(load(RIM_SCRIPT))
		l.name = "LookRim"
		parent.add_child(l)
	l.call("configure")
	# issue 601: the soft rim light for stack-painted surfaces (dark until one of them is in the scene)
	var s := parent.get_node_or_null("LookRimSoft") as DirectionalLight3D
	if s == null:
		s = DirectionalLight3D.new()
		s.set_script(load(RIM_SCRIPT))
		s.set("soft", true)
		s.name = "LookRimSoft"
		parent.add_child(s)
	s.call("configure")
	# issue 3062: the front fill (see FRONT)
	var f := parent.get_node_or_null("LookFront") as DirectionalLight3D
	if f == null:
		f = DirectionalLight3D.new()
		f.set_script(load(RIM_SCRIPT))
		f.set("front", true)
		f.name = "LookFront"
		parent.add_child(f)
	f.call("configure")
	return l


static func _fx_gain(v: float) -> void:
	if ProjectSettings.has_setting("shader_globals/fx_gain"):
		RenderingServer.global_shader_parameter_set(&"fx_gain", v)
		return
	var FX = load("res://fx/fx.gd")
	FX.register_globals()
	RenderingServer.global_shader_parameter_set(&"fx_gain", v)


# Per-faction hull material fix (StandardMaterial3D or ORMMaterial3D). Returns the material it changed (a copy when
# `copy` is true, so shared materials are not changed for every ship).
static func _lift_albedo(m: BaseMaterial3D, lift: float) -> void:
	if is_equal_approx(lift, 1.0):
		return
	var c := m.albedo_color.srgb_to_linear()
	var lifted := Color(c.r * lift, c.g * lift, c.b * lift).linear_to_srgb()
	lifted.a = m.albedo_color.a
	m.albedo_color = lifted


static func _v2_read(m: BaseMaterial3D, response: Array) -> void:
	if response.is_empty():
		return
	_lift_albedo(m, float(response[0]))
	m.rim *= float(response[1])
	m.metallic_specular *= float(response[2])


# Issue 2910 (Sunward Run 3B): Sunward armored hull windows and Hearth approach lamps export on p3_glow_hull
# (or p3_sun_window) with hull_surface = 1 and ps_glow = 1, baked to final brightness (< 0.80 bloom threshold)
# and smoked glass finish. Preserve that authored finish untouched while leaving p3_glow (engines/spires/bores),
# non-glow hull materials, and all other five factions unchanged.
static func _is_sunward_window(m: BaseMaterial3D, faction: String, ex: Dictionary) -> bool:
	if FactionIds.stem(faction) != "voidsworn":
		return false
	var nm := m.resource_name
	if nm == "p3_glow_hull" or nm.begins_with("p3_glow_hull.") or nm == "p3_sun_window" or nm.begins_with("p3_sun_window."):
		return true
	return ex.get("hull_surface", 0) == 1 and ex.get("ps_glow", 0) == 1


# Issue 2966 polish: Sunward open-bay interior surfaces export at their authored forged-iron linear role albedos
# (baseColorFactor = 2x role albedo against a 0.5-mean detail map). Without this guard, LOOK.hull applied both
# READ.lift (1.45) and V2.read[0] (1.43) = 2.07x and left them on the full exterior rim light, reading pale light-gray.
static func _is_sunward_open_bay_interior(m: BaseMaterial3D, faction: String) -> bool:
	return FactionIds.stem(faction) == "voidsworn" and m.has_meta("fx_open_bay_trim") and bool(m.get_meta("fx_open_bay_trim"))


# Issue 4108 (Ship Pipeline V4): offline LOOK.hull() bake version and export-invariant config hash.
# Bump LOOK_BAKE_VER whenever the baked material contract changes; tuning changes in READ/V2/FLOOK
# shift look_config_hash() without touching raw .png files that are absent from exported Voidsworn.pck
# (detail PNG edits are hashed offline in build_assets.gd:_expected_look_sig()).
const LOOK_BAKE_VER := 2   # 2: authored metal, specular and AO light (issue 4977)
static var _config_hash_cache := {}   # not GPU: faction stem -> sha256 prefix string


static func is_default_look() -> bool:
	return ship_look_v2_enabled() and fleet_lighting_enabled() and tune.is_empty() and not MM_TRIAL.enabled() and pilot_arm() in ["", "D"]


static func look_config_hash(faction: String) -> String:
	var stem := FactionIds.stem(faction)
	if _config_hash_cache.has(stem):
		return str(_config_hash_cache[stem])
	var payload := {
		"v": LOOK_BAKE_VER,
		"fac": stem,
		"read": READ.get(stem, {}),
		"hull_fix": FLOOK.of(stem).get("hull_fix", [0.1, 0.25, 1.0]),
		"v2_read": (V2["read"] as Dictionary).get(stem, []),
		"authored_spec": (V2["authored_spec"] as Dictionary).get(stem, -1.0),
		"v2_emit": (V2["emit"] as Dictionary).get(stem, 1.0),
		"v2_pbr": (V2["pbr"] as Dictionary).get(stem, {}),
		"ao_floor": V2["ao_floor"],
		"tiles": _default_tiles(stem, V2["faction_tiles"]),
		"pearl_glow_cap": V2["pearl_glow_cap"],
		"chorus_membrane_glow": V2["chorus_membrane_glow"],
	}
	if stem == "hegemony":
		payload["metal_f0_lift"] = true
	var h := JSON.stringify(payload, "", true).sha256_text().left(16)
	_config_hash_cache[stem] = h
	return h


static func material_bake_hash(m: BaseMaterial3D, faction: String) -> String:
	var extras: Variant = m.get_meta("extras") if m.has_meta("extras") else {}
	var ex: Dictionary = extras if extras is Dictionary else {}
	var trim := m.has_meta("fx_open_bay_trim") and bool(m.get_meta("fx_open_bay_trim"))
	var key := "%s|%s|%d|%s" % [look_config_hash(faction), m.resource_name,
		1 if trim else 0, JSON.stringify(ex, "", true)]
	return key.sha256_text().left(16)


static func capture_raw(m: BaseMaterial3D) -> Dictionary:
	return {
		"tf": m.texture_filter,
		"df": m.disable_fog,
		"ac": m.albedo_color,
		"at": m.albedo_texture,
		"me": m.metallic,
		"ms": m.metallic_specular,
		"al": m.ao_light_affect,
		"re": m.rim_enabled,
		"r": m.rim,
		"rt": m.rim_tint,
		"ee": m.emission_energy_multiplier,
		"ne": m.normal_enabled,
		"ns": m.normal_scale,
		"ae": m.anisotropy_enabled,
		"a": m.anisotropy,
		"ce": m.clearcoat_enabled,
		"c": m.clearcoat,
		"cr": m.clearcoat_roughness,
		"se": m.subsurf_scatter_enabled,
		"ss": m.subsurf_scatter_strength,
		"be": m.backlight_enabled,
		"b": m.backlight,
		"de": m.detail_enabled,
		"dbm": m.detail_blend_mode,
		"duv": m.detail_uv_layer,
	}


static func restore_raw(m: BaseMaterial3D) -> bool:
	if not m.has_meta("look_raw"):
		return false
	var raw: Variant = m.get_meta("look_raw")
	if not (raw is Dictionary):
		return false
	var d := raw as Dictionary
	m.texture_filter = int(d.get("tf", BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS)) as BaseMaterial3D.TextureFilter
	m.disable_fog = bool(d.get("df", false))
	m.albedo_color = d.get("ac", Color.WHITE)
	if d.has("at"):
		m.albedo_texture = d["at"]
	m.metallic = float(d.get("me", 0.0))
	m.metallic_specular = float(d.get("ms", 0.5))
	m.ao_light_affect = float(d.get("al", 0.0))
	m.rim_enabled = bool(d.get("re", false))
	m.rim = float(d.get("r", 1.0))
	m.rim_tint = float(d.get("rt", 0.5))
	m.emission_energy_multiplier = float(d.get("ee", 1.0))
	m.normal_enabled = bool(d.get("ne", false))
	m.normal_scale = float(d.get("ns", 1.0))
	m.anisotropy_enabled = bool(d.get("ae", false))
	m.anisotropy = float(d.get("a", 0.0))
	m.clearcoat_enabled = bool(d.get("ce", false))
	m.clearcoat = float(d.get("c", 1.0))
	m.clearcoat_roughness = float(d.get("cr", 0.5))
	m.subsurf_scatter_enabled = bool(d.get("se", false))
	m.subsurf_scatter_strength = float(d.get("ss", 0.0))
	m.backlight_enabled = bool(d.get("be", false))
	m.backlight = d.get("b", Color.BLACK)
	m.detail_enabled = bool(d.get("de", false))
	m.detail_blend_mode = int(d.get("dbm", BaseMaterial3D.BLEND_MODE_MIX)) as BaseMaterial3D.BlendMode
	m.detail_uv_layer = int(d.get("duv", BaseMaterial3D.DETAIL_UV_1)) as BaseMaterial3D.DetailUV
	m.detail_albedo = null
	m.detail_normal = null
	m.uv2_triplanar = false
	m.uv2_world_triplanar = false
	m.uv2_triplanar_sharpness = 1.0
	m.uv2_scale = Vector3.ONE
	for meta in ["look_hull", "look_rim_soft", "look_rim_none", "look_detail", "look_ao_floor", "look_ao_floor_id",
			"look_baked_ver", "look_baked_fac", "look_baked_hash", "look_baked_cfg", "look_baked_inputs", "look_baked_k"]:
		if m.has_meta(meta):
			m.remove_meta(meta)
	return true


static func is_hull_baked(mat: Material, faction: String) -> bool:
	var m := _unwrapped(mat) as BaseMaterial3D
	if m == null or not is_default_look():
		return false
	if not m.has_meta("look_baked_ver") or int(m.get_meta("look_baked_ver")) != LOOK_BAKE_VER:
		return false
	var stem := FactionIds.stem(faction)
	if not m.has_meta("look_baked_fac") or str(m.get_meta("look_baked_fac")) != stem:
		return false
	# Fast path: compare cached config hash + raw inputs directly without JSON/SHA-256 on every surface.
	if m.has_meta("look_baked_cfg") and m.has_meta("look_baked_inputs"):
		if str(m.get_meta("look_baked_cfg")) != look_config_hash(stem):
			return false
		var inputs: Variant = m.get_meta("look_baked_inputs")
		if not (inputs is Array) or (inputs as Array).size() != 3:
			return false
		var arr := inputs as Array
		if str(arr[0]) != m.resource_name:
			return false
		var trim := m.has_meta("fx_open_bay_trim") and bool(m.get_meta("fx_open_bay_trim"))
		if bool(arr[1]) != trim:
			return false
		var raw_ex: Variant = m.get_meta("extras") if m.has_meta("extras") else {}
		var ex: Dictionary = raw_ex if raw_ex is Dictionary else {}
		var baked_ex: Variant = arr[2]
		return baked_ex is Dictionary and ex == (baked_ex as Dictionary)
	return m.has_meta("look_baked_hash") and str(m.get_meta("look_baked_hash")) == material_bake_hash(m, stem)


static func is_detail_fitted(mat: Material, k: float) -> bool:
	var b := _unwrapped(mat) as BaseMaterial3D
	if b == null or not b.detail_enabled or not b.has_meta("look_detail"):
		return true
	if not is_default_look() or not b.has_meta("look_baked_k"):
		return false
	return is_equal_approx(float(b.get_meta("look_baked_k")), absf(k))


# Offline-baked materials keep meta "look_ao_floor" across serialization, while RenderingServer's
# ao_texture_channel parameter is process-local. Rebind it once per loaded material when needed.
static func ensure_ao_floor(mat: Material) -> void:
	var m := _unwrapped(mat) as BaseMaterial3D
	if m != null and m.detail_enabled and m.has_meta("look_detail"):
		_grain_blend(m)   # issue 4440: hulls baked before it carry the old blend
	if m != null and m.has_meta("look_ao_floor") and not ao_floor_held(m):
		ao_floor(m)


# Offline LOOK.hull() bake entry point for build_assets.gd. Always bakes the canonical shipped V2
# defaults (Arm D) and stores pre-bake scalar properties in meta "look_raw" so runtime fallback
# (V2=0, tune, mm_trial, faction override, or mutated extras) stays lossless for scalar overrides.
# Baked Arm D Meridian textures are canonical and drop "at" from look_raw to avoid pinning
# duplicate 4K VRAM; legacy pilot Arms A/B compare unbaked hulls.
static func bake_hull_material(mat: Material, faction: String, fit_k := -1.0, detail_override: Array = []) -> Material:
	var m := mat as BaseMaterial3D
	if m == null:
		return mat
	var stem := FactionIds.stem(faction)
	if m.has_meta("look_raw"):
		restore_raw(m)
	else:
		m.set_meta("look_raw", capture_raw(m))
	var prev_v2 := v2_force
	var prev_tune := tune
	var prev_arm := pilot_arm_override
	var prev_baking := _baking_hull
	v2_force = 1
	tune = {}
	pilot_arm_override = "D"
	_baking_hull = true
	_hull_apply(m, stem, detail_override)
	if fit_k > 0.0 and m.detail_enabled and m.has_meta("look_detail"):
		detail_fit(m, fit_k)
		m.set_meta("look_baked_k", absf(fit_k))
	elif m.has_meta("look_baked_k"):
		m.remove_meta("look_baked_k")
	if m.has_meta("look_ao_floor_id"):
		m.remove_meta("look_ao_floor_id")
	v2_force = prev_v2
	tune = prev_tune
	pilot_arm_override = prev_arm
	_baking_hull = prev_baking
	var raw_ex: Variant = m.get_meta("extras") if m.has_meta("extras") else {}
	var ex: Dictionary = (raw_ex as Dictionary).duplicate(true) if raw_ex is Dictionary else {}
	var trim := m.has_meta("fx_open_bay_trim") and bool(m.get_meta("fx_open_bay_trim"))
	m.set_meta("look_baked_ver", LOOK_BAKE_VER)
	m.set_meta("look_baked_fac", stem)
	m.set_meta("look_baked_cfg", look_config_hash(stem))
	m.set_meta("look_baked_inputs", [m.resource_name, trim, ex])
	m.set_meta("look_baked_hash", material_bake_hash(m, stem))
	return m


static func hull(mat: Material, faction: String, copy := false) -> Material:
	faction = FactionIds.stem(faction)
	if HULL_SURFACE.is_wrapped(mat):
		return HULL_SURFACE.wrap(hull(HULL_SURFACE.source_of(mat), faction, copy))   # issue 4355
	var m := mat as BaseMaterial3D
	if m == null:
		return mat
	if is_hull_baked(m, faction):
		ensure_ao_floor(m)
		return hull_copy(m) if copy else m
	var arm := pilot_arm()
	if copy or arm in ["A", "B", "C", "D"] or (faction == "hegemony" and ship_look_v2_enabled()):
		var dup := m.duplicate() as BaseMaterial3D
		for meta in m.get_meta_list():
			dup.set_meta(meta, m.get_meta(meta))
		m = dup
	if m.has_meta("look_raw"):
		restore_raw(m)
	_hull_apply(m, faction)
	return m


static func _pilot_sample_channel(px: Color, channel: int) -> float:
	match channel:
		BaseMaterial3D.TEXTURE_CHANNEL_RED: return px.r
		BaseMaterial3D.TEXTURE_CHANNEL_GREEN: return px.g
		BaseMaterial3D.TEXTURE_CHANNEL_BLUE: return px.b
		BaseMaterial3D.TEXTURE_CHANNEL_ALPHA: return px.a
		_: return (px.r + px.g + px.b) / 3.0


static func _pilot_lift_linear_f0(lin: Color, eff_metal: float) -> Color:
	var floor_lin := lerpf(0.10, 0.20, clampf((eff_metal - 0.5) / 0.5, 0.0, 1.0))
	var peak := maxf(lin.r, maxf(lin.g, lin.b))
	if peak >= floor_lin:
		return lin
	var blend := smoothstep(0.5, 0.8, eff_metal)
	var target: Color = lin * (floor_lin / maxf(peak, 0.006)) if peak > 0.004 else Color(floor_lin, floor_lin, floor_lin, lin.a)
	target.r = minf(target.r, 0.25)
	target.g = minf(target.g, 0.25)
	target.b = minf(target.b, 0.25)
	var out := lin.lerp(target, blend)
	out.a = lin.a
	return out


static func _apply_pilot_metal_f0_lift(m: BaseMaterial3D) -> void:
	if m.metallic <= 0.01:
		return
	var alb_tex := m.albedo_texture
	var met_tex: Texture2D = null
	var met_ch := BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	if m is ORMMaterial3D:
		met_tex = (m as ORMMaterial3D).orm_texture
		met_ch = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	elif m is StandardMaterial3D:
		var sm := m as StandardMaterial3D
		met_tex = sm.metallic_texture
		met_ch = sm.metallic_texture_channel
	if alb_tex != null and met_tex != null:
		var cache_key := "%d|%d|%d|%.3f" % [alb_tex.get_instance_id(), met_tex.get_instance_id(), met_ch, m.metallic]
		if _pilot_tex_cache.has(cache_key):
			m.albedo_texture = _pilot_tex_cache[cache_key]
			return
		var aimg := alb_tex.get_image()
		var mimg := met_tex.get_image()
		if aimg == null or mimg == null:
			return
		aimg = aimg.duplicate()
		mimg = mimg.duplicate()
		if aimg.is_compressed(): aimg.decompress()
		if mimg.is_compressed(): mimg.decompress()
		var w := aimg.get_width()
		var h := aimg.get_height()
		var mw := mimg.get_width()
		var mh := mimg.get_height()
		var had_mips := aimg.has_mipmaps()
		var changed := false
		for y in h:
			var my := mini((y * mh) / maxi(h, 1), mh - 1)
			for x in w:
				var mx := mini((x * mw) / maxi(w, 1), mw - 1)
				var eff_m := _pilot_sample_channel(mimg.get_pixel(mx, my), met_ch) * m.metallic
				if eff_m < 0.5:
					continue
				var src := aimg.get_pixel(x, y)
				var lin := src.srgb_to_linear()
				var lifted := _pilot_lift_linear_f0(lin, eff_m)
				if lifted != lin:
					aimg.set_pixel(x, y, lifted.linear_to_srgb())
					changed = true
		if changed:
			if had_mips: aimg.generate_mipmaps()
			var out_tex := ImageTexture.create_from_image(aimg)
			_pilot_tex_cache[cache_key] = out_tex
			m.albedo_texture = out_tex
		else:
			_pilot_tex_cache[cache_key] = alb_tex
		return
	if m.metallic >= 0.5:
		var lin_c := m.albedo_color.srgb_to_linear()
		var lifted_c := _pilot_lift_linear_f0(lin_c, m.metallic)
		m.albedo_color = lifted_c.linear_to_srgb()


static func _apply_pilot_material(m: BaseMaterial3D, faction: String) -> void:
	var stem := FactionIds.stem(faction)
	var arm := pilot_arm()
	if arm == "A":
		return
	if arm == "B":
		if stem == "hegemony":
			m.metallic *= 0.75
		return
	if arm == "C":
		_apply_pilot_metal_f0_lift(m)
		return
	# Default Wave A ("") and Arm D: Ryan-approved metallic F0 lift on Meridian hulls (issue 4125).
	# Only run the per-pixel texture rewrite during offline bake_hull_material() or explicit benchmark
	# override ("C"/"D"); default live runtime ("") never stalls on un-rebaked 4K textures.
	if ship_look_v2_enabled() and stem == "hegemony":
		if _baking_hull or arm == "D":
			_apply_pilot_metal_f0_lift(m)


static func _hull_apply(m: BaseMaterial3D, faction: String, detail_override: Array = []) -> void:
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	# R82 and issue 2466: volumetric fog never shades hulls. Set disable_fog here so
	# staged hulls warm their final shader key instead of NebulaHulls mutating it on attach.
	m.disable_fog = true
	# the rim light (look_rim.gd) finds hull surfaces by this mark; death pieces and damaged hulls carry it on.
	# R590: the mark names the faction by its game id; the look tables below are read by stem.
	m.set_meta("look_hull", FactionIds.canon(faction))
	# issue 601: a surface the paint stack painted says so in its glTF extras; it takes the soft rim light (RIM soft)
	var extras = m.get_meta("extras", {})
	var ex: Dictionary = extras if extras is Dictionary else {}
	var v2 := ship_look_v2_enabled()
	var authored: bool = ex.get("authored_look", 0) == 1
	var response: Array = ((v2_of("read") as Dictionary).get(faction, []) as Array).duplicate() if v2 else []
	var gains: Dictionary = v2_of("authored_spec")
	if authored and response.size() >= 3 and gains.has(faction):   # issue 4977; before Arm B, which sets its own
		response[2] = gains[faction]
	if pilot_arm() == "B" and faction == "hegemony" and response.size() >= 3:
		response[2] = 1.0
	if ex.has("rim_soft"):
		m.set_meta("look_rim_soft", true)
	# issue 1315: READ rim_light 0 keeps a faction's hulls off both rim lights (render/look_rim.gd). The Glasswright pearl is pale
	# and near mirror: the rim's specular 8 flared white on its lips and glow spread it over the stern (PC probe 4: 1290 white
	# stern pixels with the rim, 118 without, 655 with the soft rim). Pale hulls read on black without it.
	var r := read_of(faction)
	if float(r.get("rim_light", 1.0)) <= 0.0:
		m.set_meta("look_rim_none", true)
	if _is_sunward_window(m, faction, ex):
		return
	if _is_sunward_open_bay_interior(m, faction):
		m.set_meta("look_rim_soft", true)
		m.rim_enabled = false
		m.rim = 0.0
		m.metallic_specular = minf(m.metallic_specular, 0.35)
		if fleet_lighting_enabled():
			m.ao_light_affect = maxf(m.ao_light_affect, 0.72)
		return
	if fleet_lighting_enabled():
		var ao_light: float = r.get("ao_light", m.ao_light_affect)
		if authored:   # issue 4977: as authored, with no floor over it, so baked shade never dims the sun on metal
			ao_light = float(ex.get("ao_light", ao_light))
		elif not response.is_empty():
			ao_light = maxf(ao_light, float(response[3]))
		m.ao_light_affect = ao_light
	if v2:
		_detail_layer(m, str(r.get("detail", faction)), detail_override)   # issue 3986: the station borrows the Directorate's grain
		_pbr_channels(m, faction, authored)
		ao_floor(m)   # issue 3020 r3
	if authored:
		m.rim_enabled = true
		m.rim = float(ex.get("rim", 0.08))
		m.rim_tint = float(ex.get("rim_tint", 0.15))
		if v2:
			m.emission_energy_multiplier *= float((v2_of("emit") as Dictionary).get(faction, 1.0))
			# Keep the seam-glass atlas emission as on main. Only cap the separate glow fittings. The Chorus tail
			# membrane stays translucent umber instead of flat cream. Bile, weapons and other FX are untouched.
			if faction == "ithar" and ex.has("ps_glow") and not ex.has("ps_emission"):
				m.emission_energy_multiplier = minf(m.emission_energy_multiplier, float(v2_of("pearl_glow_cap")))
			elif faction == "chorus" and m.resource_name.begins_with("chorus_light_membrane"):
				m.emission_energy_multiplier *= float(v2_of("chorus_membrane_glow"))
			_v2_read(m, response)
		_apply_pilot_material(m, faction)
		return
	if r.is_empty():
		var f: Array = FLOOK.of(faction).get("hull_fix", [0.1, 0.25, 1.0])
		m.rim_enabled = true
		m.rim = float(f[0])
		m.rim_tint = float(f[1])
		if float(f[2]) != 1.0:
			m.albedo_color = Color(m.albedo_color.r * float(f[2]), m.albedo_color.g * float(f[2]), m.albedo_color.b * float(f[2]), m.albedo_color.a)
		_apply_pilot_material(m, faction)
		return
	m.rim_enabled = true
	m.rim = float(r.get("rim", 0.1))
	m.rim_tint = float(r.get("rim_tint", 0.25))
	_lift_albedo(m, float(r.get("lift", 1.0)))
	m.emission_energy_multiplier *= float(r.get("emit", 1.0))
	if v2:
		m.emission_energy_multiplier *= float((v2_of("emit") as Dictionary).get(faction, 1.0))
	m.metallic *= float(r.get("metal", 1.0))
	m.metallic_specular = float(r.get("spec", m.metallic_specular))
	_apply_pilot_material(m, faction)
	_v2_read(m, response)
