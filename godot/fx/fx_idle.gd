extends RefCounted
# Issue 3157 (R474 redo of issues 1685 and 2048): ship idle motion that reads at camera 170, on by default (Ryan Dec 7 2026).
# Ryan, Nov 29 2026, on the old faction glow pieces: "hard to tell what I'm looking at. A couple of lights?" So the motion
# now comes from the ship itself (one-model rule, R558), in two parts:
# 1. Station keeping (sway): the whole drawn hull drifts, heaves, rolls, pitches and yaws a little on its station, slow and
#    sized to the hull (capitals heavy and slow, small hulls livelier), with a per-faction character. render/ship_view.gd
#    lays it over the rest pose only while the ship is at rest (it fades out for a move and back after) and fires the
#    hull's own manoeuvring jets (the same RCS pieces a move uses, fx/thrust_profile.gd) at each turn of the drift, so the
#    jets visibly hold the ship on station. Reduce motion holds the hull still and fires nothing.
# 2. Running lights (LD-12, issue 4175): the hull's own lamp fixtures (the kit's lamp parts, its lamp surfaces and its lit
#    hull trim) nearest its extremities (bow, stern, mast, the two sides) swell in a per-faction rhythm and the faction's own
#    colour. Every lamp on every ship is LAMP_SIZE across, two on an escort, three on a cruiser and four on a capital, so a
#    big hull reads as massive and never as a scaled-up small one. No ship carries red and green aircraft lights. A hull
#    with no lamp fixtures shows none (Neon r3: lamps placed by rays read as stickers or floated off curved hulls). One
#    batch per ship (one draw call, SH.IDLE_MOTION), hung under the damage root so it rides the hull; no per-frame CPU work.
# 3. Windows (LD-12, issue 4175): the Directorate's long lit panes are split into window cells of one fixed size
#    (split_windows below), built once per hull when render/ship_view.gd has fitted it.
# Comfort (RULEBOOK 6.2, checked by fx/test/idle_motion_check.gd and idle_layers_2048_check.gd): every lamp sits under the
# flash counter's brightness line, none lasts under MIN_LIFE, one ship starts at most MAX_STARTS_PER_S a second, and the
# whole thing spends no counted flash. Reduce flashing makes the lamps longer, dimmer and slower; Reduce motion stops the
# sway and keeps only the Directorate's mast lamp.
# Colours come from fx/faction_looks.json (fac["damage_glow"], Hegemony fac["weapon"]), the one faction colour file.

const POOLS := preload("res://fx/fx_pool.gd")
const SH := preload("res://fx/fx_shaders.gd")
const HT := preload("res://render/hull_table.gd")

# Issue 3157 (RULEBOOK 6.9a): signed-off RTX 5080 Cycles OPTIX atlases bound to SH.IDLE_MOTION.
const LAMP_ATLAS_PATH := "res://fx/atlases/combat/wpn_impact_energy_core/wpn_impact_energy_core_color.png"
const LAMP_THICK_PATH := "res://fx/atlases/combat/wpn_impact_energy_core/wpn_impact_energy_core_thickness.png"
const HEAT_ATLAS_PATH := "res://fx/atlases/weapons/lw_muzzle_heat/lw_muzzle_heat_color.png"
const RING_ATLAS_PATH := "res://fx/atlases/combat/shield_impact_ripple/shield_impact_ripple_color.png"

const KIND := 18                 # comfort class: soft lift, sin(pi t) envelope, never a peak
const LAYERS_PER_SPOT := 2       # lamp core (layer 0) + its soft halo (layer 1), one pulse window
const FLASH_I_LINE := 4.0        # fx.gd FLASH_I: the intensity a short sprite would have to reach to count as a flash
const MAX_I := 3.0               # the brightest lamp (well under the counter's line)
const MIN_LIFE := 0.5            # no pulse is shorter than this many seconds (the sin envelope rises for half of it)
const MAX_STARTS_PER_S := 2.0    # most pulses one ship starts in a second (the W3C limit is three flashes a second)
const SOFT_LIFE := 1.6           # Reduce flashing: every life is this many times longer ...
const SOFT_I := 0.6              # ... and every brightness this share, sizes kept
const SOFT_PERIOD := 1.4         # ... and every gap this many times longer, so the start rate falls
const MAX_SPRITES := 8           # most lamps one ship carries (the batch is one draw call)

const STYLE_ID := {
	"meridian": 0,
	"sunward": 1,
	"hullbreakers": 2,
	"glasswrights": 3,
	"eclipse": 4,
	"chorus": 5,
}

# LD-12 (issue 4175): one lamp size for the whole fleet, in world units, and how many lamps each hull class carries. The
# shader keeps its 10 px comfort floor, so a lamp still shows as a dim point at camera 170.
const LAMP_SIZE := 0.24
const LAMP_LIFT := 0.4   # how far a lamp stands off its face, as a share of LAMP_SIZE
const VIEWS := 6         # camera directions a lamp's seat is tried against
const LAMP_COUNT := {"small": 2, "cruiser": 3, "capital": 4}   # by HT.fx_band: escorts, cruisers, capitals

# Running lights. lights: where the lamps sit by how many the class carries, in blink order (bow, stern, mast, port, stbd,
# port_fore, port_aft, stbd_fore, stbd_aft; port is -z, starboard +z in the hull frame). life and period in seconds. i:
# brightness. order: "seq" spaces the lamps evenly through the period in the listed order (a chase), "pairs" lights the list
# two by two together, "scatter" hashes each lamp's start and length (an uneven, rough flicker). still: the one lamp
# Reduce motion keeps. Eclipse hulls carry no lamps (LAMPLESS); its row only drives the shader bench's stand-ins.
const MOTIONS := {
	"meridian": {"name": "lamp_breath", "label": "even steel-blue lamp breath", "lights": {2: ["mast", "stern"],
		3: ["port", "stbd", "mast"], 4: ["port", "stbd", "mast", "stern"]},
		"life": 5.0, "period": 6.4, "i": 2.0, "order": "pairs", "still": "mast"},
	"sunward": {"name": "furnace_beacons", "label": "slow furnace beacons", "lights": {2: ["bow", "stern"],
		3: ["mast", "port", "stbd"], 4: ["bow", "port", "stbd", "stern"]},
		"life": 1.8, "period": 4.2, "i": 2.6, "order": "seq"},
	"hullbreakers": {"name": "rough_lamps", "label": "rough sputtering lamps", "lights": {2: ["bow", "stern"],
		3: ["bow", "port", "stbd"], 4: ["bow", "port", "stbd", "stern"]},
		"life": 0.8, "period": 3.4, "i": 3.0, "order": "scatter"},
	"glasswrights": {"name": "prism_chase", "label": "prism glint chase, bow to stern", "lights": {2: ["bow", "stern"],
		3: ["bow", "mast", "stern"], 4: ["bow", "port", "stbd", "stern"]},
		"life": 0.9, "period": 3.0, "i": 3.0, "order": "seq"},
	"eclipse": {"name": "null_pulse", "label": "slow violet null pulse", "lights": {2: ["port", "stbd"],
		3: ["port", "stbd", "stern"], 4: ["port_fore", "stbd_fore", "port_aft", "stbd_aft"]},
		"life": 2.4, "period": 5.6, "i": 2.0, "order": "pairs"},
	"chorus": {"name": "flank_glow", "label": "breathing flank glow", "lights": {2: ["bow", "stern"],
		3: ["port_fore", "stbd_fore", "stern"], 4: ["port_fore", "stbd_fore", "port_aft", "stbd_aft"]},
		"life": 3.0, "period": 5.0, "i": 2.0, "order": "pairs"},
}

# Station keeping. period: the base sway in seconds (each axis runs at its own ratio of it, so the motion never loops
# visibly). drift, heave, surge: how far the hull wanders across the beam, up and down, and along the keel, as a share of
# its drawn length. roll, pitch, yaw: degrees. rough: a second, faster wobble laid over it (0 smooth, 1 rough).
# trim: the strength of the station-keeping jet fired at each turn of the drift (the move jets' own scale, 1 = a move's).
# breath: the hull swells by this share (the Chorus only: a living ship).
# A small hull takes the full amount; a capital (SIZE_BIG long) takes CAPITAL_K of the angles and a slower period.
# A capital class (the battle's level set: render/altitude_band.gd PLANE and carriers, battle.gd _bank_limit) never rolls
# at rest (RULEBOOK 7.5: capitals stay level; Board, Dec 7, after Neon's r1 look found 0.9 to 2.8 degrees).
# Every number is a tuning value chosen by eye at camera 170 (RULEBOOK 7.7).
const SWAY := {
	# Meridian Directorate: disciplined, small and exact; crisp trims on a steady beat
	"meridian": {"period": 9.0, "drift": 0.05, "heave": 0.03, "surge": 0.02, "roll": 2.0, "pitch": 0.8, "yaw": 1.2,
		"rough": 0.0, "trim": 0.55, "breath": 0.0},
	# Sunward Crusade: ponderous industrial weight, a long slow wallow, chunky trims
	"sunward": {"period": 13.0, "drift": 0.04, "heave": 0.03, "surge": 0.012, "roll": 2.6, "pitch": 1.3, "yaw": 0.9,
		"rough": 0.0, "trim": 0.7, "breath": 0.0},
	# Ashfall Hullbreakers: rough and restless, a jittery wander and frequent kicks
	"hullbreakers": {"period": 7.5, "drift": 0.045, "heave": 0.03, "surge": 0.02, "roll": 3.2, "pitch": 1.4, "yaw": 1.8,
		"rough": 0.6, "trim": 0.65, "breath": 0.0},
	# The Glasswrights: graceful, a long elegant figure-of-eight float; light glint trims
	"glasswrights": {"period": 11.0, "drift": 0.05, "heave": 0.035, "surge": 0.02, "roll": 3.6, "pitch": 1.0, "yaw": 1.4,
		"rough": 0.0, "trim": 0.45, "breath": 0.0},
	# Eclipse: eerie and nearly still, a slow yaw creep and float, hardly a trim
	"eclipse": {"period": 15.0, "drift": 0.025, "heave": 0.03, "surge": 0.01, "roll": 0.8, "pitch": 0.5, "yaw": 1.6,
		"rough": 0.0, "trim": 0.35, "breath": 0.0},
	# The Chorus: a swimming undulation (roll and pitch out of step) and a slow breath of the whole body
	"chorus": {"period": 8.5, "drift": 0.04, "heave": 0.035, "surge": 0.02, "roll": 2.8, "pitch": 1.8, "yaw": 1.0,
		"rough": 0.15, "trim": 0.5, "breath": 0.012},
}
const SIZE_SMALL := 8.0          # drawn length that takes the full sway
const SIZE_BIG := 26.0           # drawn length that takes CAPITAL_K of the angles and CAPITAL_SLOW of the pace
const CAPITAL_K := 0.45
const CAPITAL_SLOW := 1.45
const TRIM_GAP := 1.1            # seconds: the least gap between two station-keeping jet bursts on one ship


# The one switch. VS_IDLE_MOTION=1 (or true) turns it on for a run, 0 or false forces it off; otherwise the project
# setting rendering/effects/idle_motion (on by default, Ryan Dec 7 2026).
static func enabled() -> bool:
	var v := OS.get_environment("VS_IDLE_MOTION")
	if not v.is_empty():
		return v == "1" or v.to_lower() == "true"
	return bool(ProjectSettings.get_setting("rendering/effects/idle_motion", false))


enum Lamp { HEALTHY, WARNING, LOST, PATCHED }


static func working_fleet_enabled() -> bool:
	return OS.get_environment("VS_WORKING_FLEET").to_lower() not in ["0", "false"]


static func motion_of(faction: String) -> Dictionary:
	return MOTIONS.get(faction, {})


# How many running lamps a hull class carries (LD-12). `h` is the ship's hull analysis; a bare list of lamps with no hull
# is read as a capital's, so every listed light is tried.
static func lamp_count(h) -> int:
	return int(LAMP_COUNT[h.fx_band()]) if h != null else int(LAMP_COUNT["capital"])


# The named lights of a motion for that many lamps, in blink order.
static func lights_of(m: Dictionary, count: int) -> Array:
	return (m.get("lights", {}) as Dictionary).get(count, [])


static func sway_of(faction: String) -> Dictionary:
	return SWAY.get(faction, SWAY["meridian"])


# The hull's station-keeping pose at time t: {off (Vector3 in the hull pivot's frame: x along the keel, y up, z across
# the beam), roll (about the keel), pitch (about the beam), yaw (about up), all radians, scale (1 + breath)}. seed is the
# ship's own (ShipView.bob_seed, 0 to 10), so a fleet never sways together. L is the drawn length. level: a capital
# class, whose roll is zero (RULEBOOK 7.5).
static func sway(faction: String, t: float, seed_v: float, length: float, level := false) -> Dictionary:
	var m := sway_of(faction)
	var big := clampf((length - SIZE_SMALL) / (SIZE_BIG - SIZE_SMALL), 0.0, 1.0)
	var ang_k := lerpf(1.0, CAPITAL_K, big)
	var w := TAU / (float(m["period"]) * lerpf(1.0, CAPITAL_SLOW, big))
	var ph := seed_v * 1.618
	var rough := float(m["rough"])
	# each axis at its own ratio of the base pace; the rough wobble is a faster pair of sines, never noise (no pops)
	var drift := sin(t * w + ph) + rough * 0.35 * sin(t * w * 3.1 + ph * 2.3)
	var heave := sin(t * w * 1.37 + ph * 1.9) + rough * 0.3 * sin(t * w * 2.7 + ph * 0.7)
	var surge := sin(t * w * 0.61 + ph * 2.9)
	var roll := sin(t * w * 0.83 + ph * 0.4) + rough * 0.4 * sin(t * w * 2.3 + ph * 3.1)
	var pitch := sin(t * w * 1.13 + ph * 1.3 + (PI * 0.5 if faction == "chorus" else 0.0))
	var yaw := sin(t * w * 0.47 + ph * 2.1) + rough * 0.3 * sin(t * w * 1.9 + ph)
	if faction == "glasswrights":
		# a figure of eight: the heave runs at twice the drift's pace, locked to it
		heave = sin(2.0 * (t * w + ph))
	var lin := length
	return {
		"off": Vector3(surge * float(m["surge"]) * lin, heave * float(m["heave"]) * lin, drift * float(m["drift"]) * lin),
		"roll": 0.0 if level else deg_to_rad(roll * float(m["roll"]) * ang_k),
		"pitch": deg_to_rad(pitch * float(m["pitch"]) * ang_k),
		"yaw": deg_to_rad(yaw * float(m["yaw"]) * ang_k),
		"scale": 1.0 + float(m["breath"]) * sin(t * w * 0.9 + ph * 0.5),
	}


# Issue 3157 (Artoo 7466349926): the most the drawn hull can reach past its solved rest box while it sways, as extra half
# extents (x along the keel, y up, z across the beam), for a box `half`. The battle's clearance adds it (battle.gd
# _flight_half), so a rest pose or a flight path cleared by the solver stays clear while the hull wanders.
static func reach(faction: String, length: float, level: bool, half: Vector3) -> Vector3:
	var m := sway_of(faction)
	var big := clampf((length - SIZE_SMALL) / (SIZE_BIG - SIZE_SMALL), 0.0, 1.0)
	var ang_k := lerpf(1.0, CAPITAL_K, big)
	var rough := float(m["rough"])
	# each axis's largest swing (the sines in sway() at their peaks, the rough wobble added)
	var yaw := deg_to_rad(float(m["yaw"]) * ang_k * (1.0 + rough * 0.3))
	var pitch := deg_to_rad(float(m["pitch"]) * ang_k)
	var roll := 0.0 if level else deg_to_rad(float(m["roll"]) * ang_k * (1.0 + rough * 0.4))
	var grow := 1.0 + float(m["breath"])
	# Artoo 7475601418: bound the whole rotated box on all three axes. For angles this small every entry of the rotation
	# grows with each angle, so the box turned by all three at their peaks bounds every pose in between.
	var r := Basis(Vector3.UP, yaw) * Basis(Vector3(0, 0, 1), pitch) * Basis(Vector3.RIGHT, roll)
	var turned := Vector3(
		absf(r.x.x) * half.x + absf(r.y.x) * half.y + absf(r.z.x) * half.z,
		absf(r.x.y) * half.x + absf(r.y.y) * half.y + absf(r.z.y) * half.z,
		absf(r.x.z) * half.x + absf(r.y.z) * half.y + absf(r.z.z) * half.z) * grow
	var heave_k := 2.0 if faction == "glasswrights" else 1.0 + rough * 0.3   # the Glasswright heave is a single full sine
	var moved := Vector3(float(m["surge"]) * length, float(m["heave"]) * length * heave_k,
		float(m["drift"]) * length * (1.0 + rough * 0.35))
	return (turned - half).max(Vector3.ZERO) + moved


# A plating point: a ray straight down onto the top of the hull at a share of its length ahead of (+) or behind (-) the
# middle, and a share of its width to starboard. {} when the ray misses.
static func _top(h, along: float, across := 0.0) -> Dictionary:
	var x: float = h.box.position.x + h.L * (0.5 + along)
	var z: float = h.c.z + h.W * across
	return h.surface(Vector3(x, h.c.y, z), Vector3.UP)


# The kits' lamp surfaces, by their exported material names (issue 3157 run 6: read from cloud bakes and exports of H10_23,
# V17_37, I16_11 and D22_23 with the kits' own stack.py; Neon idle r5 found 4 of 6 capitals dark when only the first two
# were listed). Hullbreakers p3_light (their red running lamps, R228), Chorus chorus_light_bile, Sunward p3_frost (the frost
# running points on the blade's edge, voidsworn stack.py), Directorate p3_hwin (the window slits; its strips are the running
# lights, below), Glasswrights ithar_glow_gw_light and the gw_gem stones (the lit stones on mounts, capsules and eyes; the
# light stones alone sit on the fore half of I16_11, the amber gems reach aft).
const LAMP_MATERIALS := ["p3_light", "chorus_light_bile", "p3_frost", "p3_hwin", "ithar_glow_gw_light",
	"ithar_glow_gw_gem_amber", "ithar_glow_gw_gem_violet", "ithar_glow_gw_gem_green"]
# Issue 4175: nine installed hulls carry none of the surfaces above, so they showed no running lights at all. These are the
# lit fixtures those hulls do have (read from the installed scenes), used only where LAMP_MATERIALS leaves a light unfilled,
# so a hull that already had lamps keeps them. Hullbreakers (all five hulls): the salvaged slit lenses and the carrier's
# bay lamps; their red running lamps now bake into the engine glow map (issue 3954), so no hull exports p3_light. Chorus
# (B21_11): the two amber bow maws and the lit tail membrane. Glasswrights (I15_11, I16_11, I8_37): the prism trim lenses
# and the drive crystals.
const LAMP_FALLBACK := {
	"hullbreakers": ["p3_slit_a", "p3_slit_b", "p3_slit_c", "p3_lamp"],
	"chorus": ["chorus_light_maw_amber", "chorus_light_membrane"],
	"glasswrights": ["ithar_glow_gw_prism_lens", "ithar_glow_gw_crystal"],
}
# A hull with lamps on one end only (I16_11's are all on its drive) seats the lights it still owes on real hardware that
# carries a lamp on any ship: the boarding collars, then the thruster housings. Never on a hull with no lamps of its own.
const LAMP_SEATS := ["board", "rcs"]
const SPOTS_META := &"idle_spots"   # on the hull analysis: the lamp spots already found for it
const SIDE_MIN := 0.12           # a fixture answers a named light when it sits this far that way (share of the hull's half size)
const SIDE_MIN_FALLBACK := 0.5   # the same for a fallback fixture: an outer drive crystal on the stern is not a side lamp
# A glow surface marked as the hull's own lit trim (glTF material extras ps_glow and hull_surface, paint_stack GLOW_HULL):
# the Directorate's blue strip line ("the strips are the running lights", hegemony stack.py). The export names it
# p3_glow_hull or <CODE>_glow, so it is found by its marks, not its name. Only the Directorate: the Chorus hull glows carry
# the same marks (bile, membrane) and keep their one lamp surface, chorus_light_bile (Neon idle r5 passed them), and the
# Eclipse carry no running lamps by their kit rule (eclipse stack.py, R233; Board Dec 7 2026 on run 6): their corona line
# stays as it is and they show no idle lamps.
const LAMP_TRIM_MARKS := ["ps_glow", "hull_surface"]
const LAMP_TRIM_FACTIONS := ["meridian"]
const LAMPLESS := ["eclipse"]   # factions whose kit carries no running lamps (R233): no idle lamps, by design
const LAMP_CELL := 0.015                                     # lamp vertices this share of the hull length apart are one lamp
const SPOT_GAP := 0.06                                       # two running-light spots never sit closer than this share of the length
# where each named light looks for a lamp: the fixture furthest along this direction (hull frame, port is -z)
const LIGHT_DIR := {"bow": Vector3(1, 0, 0), "stern": Vector3(-1, 0, 0), "mast": Vector3(0.25, 1, 0),
	"port": Vector3(0, 0.15, -1), "stbd": Vector3(0, 0.15, 1), "port_fore": Vector3(0.6, 0, -1), "port_aft": Vector3(-0.6, 0, -1),
	"stbd_fore": Vector3(0.6, 0, 1), "stbd_aft": Vector3(-0.6, 0, 1)}


# Every lamp fixture on the hull, each {p, n, tier} (tier 0 the kit's lamps, 1 LAMP_FALLBACK) in the hull analysis frame
# (root-local): nodes the kit marks as lamps (extras part_kind "lamp", names lamp_* or *_body_light) and each connected
# patch of a lamp-material surface. fx_ship reads it once per ship; an empty list means the hull has no lamps and gets no
# running lights.
static func lamp_points(root: Node3D, meshes: Array, length: float, faction := "") -> Array:
	var out: Array = []
	if root == null:
		return out
	var inv := root.global_transform.affine_inverse()
	for nd in root.find_children("*", "Node3D", true, false):
		if nd is Light3D:
			continue
		var ex = nd.get_meta("extras") if nd.has_meta("extras") else {}
		var nm := str(nd.name).to_lower()
		if (ex is Dictionary and ex.get("part_kind") == "lamp") or nm.begins_with("lamp_") or nm.contains("_body_light"):
			var pos: Vector3 = (nd as Node3D).global_position
			if nd is MeshInstance3D and (nd as MeshInstance3D).mesh != null:
				pos = (nd as MeshInstance3D).to_global((nd as MeshInstance3D).mesh.get_aabb().get_center())
			out.append({"p": inv * pos, "n": Vector3.ZERO, "tier": 0})
	var cell := maxf(length * LAMP_CELL, 0.01)
	for mi in meshes:
		if not is_instance_valid(mi) or not (mi is MeshInstance3D) or not ((mi as MeshInstance3D).mesh is ArrayMesh):
			continue
		if (mi as MeshInstance3D).has_meta(WINDOW_META):
			continue   # the window cells sit on panes that are read already
		var mesh := (mi as MeshInstance3D).mesh as ArrayMesh
		var xf: Transform3D = inv * (mi as MeshInstance3D).global_transform
		for si in mesh.get_surface_count():
			var mat := (mi as MeshInstance3D).get_active_material(si)
			if mat != null and mat.has_meta("fx_hull_source"):
				mat = mat.get_meta("fx_hull_source")
			var tier := lamp_tier(mat, faction)
			if tier < 0:
				tier = lamp_tier(mesh.surface_get_material(si), faction)
				if tier < 0:
					continue
			var arr := mesh.surface_get_arrays(si)
			var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var ns = arr[Mesh.ARRAY_NORMAL]
			var groups := {}
			for vi in vs.size():
				var p: Vector3 = xf * vs[vi]
				var key := Vector3i((p / cell).floor())
				if not groups.has(key):
					groups[key] = [Vector3.ZERO, Vector3.ZERO, 0]
				var g: Array = groups[key]
				g[0] += p
				if ns is PackedVector3Array and vi < (ns as PackedVector3Array).size():
					g[1] += xf.basis * (ns as PackedVector3Array)[vi]
				g[2] += 1
			for g in groups.values():
				out.append({"p": (g[0] as Vector3) / float(g[2]), "n": (g[1] as Vector3), "tier": tier})
	return out


# 0 for a kit lamp surface, 1 for one of the faction's fallback fixtures, -1 for anything else.
static func lamp_tier(mat: Material, faction: String) -> int:
	if is_lamp_material(mat, faction):
		return 0
	return 1 if mat != null and base_name(mat) in (LAMP_FALLBACK.get(faction, []) as Array) else -1


# A material's exported name without Blender's copy number (p3_frost.001).
static func base_name(mat: Material) -> String:
	var nm := mat.resource_name
	var dot := nm.rfind(".")
	return nm.substr(0, dot) if dot > 0 and nm.substr(dot + 1).is_valid_int() else nm


# A lamp surface: a kit lamp material (LAMP_MATERIALS, a Blender ".001" copy too) or, for LAMP_TRIM_FACTIONS, a glow marked
# as the hull's own lit trim.
static func is_lamp_material(mat: Material, faction := "") -> bool:
	if mat == null:
		return false
	if base_name(mat) in LAMP_MATERIALS:
		return true
	if not (faction in LAMP_TRIM_FACTIONS):
		return false
	var ex = mat.get_meta("extras") if mat.has_meta("extras") else {}
	if not (ex is Dictionary):
		return false
	for k in LAMP_TRIM_MARKS:
		if int((ex as Dictionary).get(k, 0)) != 1:
			return false
	return true


# The lamp spots for a faction, each {p, n} in the hull frame, in blink order, as many as the hull's class carries: for each
# named light the hull's lamp fixture furthest that way, each fixture used once and no two spots closer than SPOT_GAP of the
# hull length (run 6: one Glasswright stone split into two cells lit as bow and mast). A light takes a kit lamp on its own
# side first, then a fallback fixture, then a seat on real hardware (LAMP_SEATS); a light still dark takes whatever fixture
# is left. May be fewer than the class carries; empty means the ship has no lamps (nothing is drawn, nothing is faked on
# bare armour). Reduce motion (still) keeps only the Directorate's mast lamp.
static func spots(h, m: Dictionary, still: bool, lamps: Array = []) -> Array:
	if lamps.is_empty():
		return []
	var names := lights_of(m, lamp_count(h))
	if still and m.has("still"):
		names = [m["still"]]
	# where the lamps sit never changes on a fitted hull, and damage rebuilds the batch in battle, so each answer is kept
	var key := hash([names, lamps, h.L, h.c]) if h != null else 0
	if h != null and h.has_meta(SPOTS_META) and (h.get_meta(SPOTS_META) as Dictionary).has(key):
		return h.get_meta(SPOTS_META)[key]
	var centre: Vector3 = h.c if h != null else Vector3.ZERO
	var half: Vector3 = (Vector3(h.L, h.H, h.W) * 0.5).max(Vector3.ONE * 1e-3) if h != null else Vector3.ONE * 0.5
	var gap := SPOT_GAP * (float(h.L) if h != null else 1.0)
	var pool := lamps.duplicate()
	if h != null:
		for k in LAMP_SEATS.size():
			for hp in (h.points as Dictionary).get(LAMP_SEATS[k], []):
				pool.append({"p": hp["p"], "n": hp["f"], "tier": 2 + k})
	var picked := {}   # light index -> its fixture
	for any_side in [false, true]:
		for i in names.size():
			if picked.has(i):
				continue
			var d: Vector3 = (LIGHT_DIR.get(String(names[i]), Vector3.UP) as Vector3).normalized()
			var best := {}
			var best_v := -INF
			var best_tier := 99
			for lamp in pool:
				var rel: Vector3 = (lamp["p"] as Vector3) - centre
				var tier := int(lamp.get("tier", 0))
				if not any_side and (rel / half).dot(d) < (SIDE_MIN_FALLBACK if tier == 1 else SIDE_MIN):
					continue
				var v := rel.dot(d)
				if tier > best_tier or (tier == best_tier and v <= best_v):
					continue
				var near := false
				for s in picked.values():
					if ((s["p"] as Vector3) - (lamp["p"] as Vector3)).length() < gap:
						near = true
						break
				if near:
					continue
				best = lamp
				best_v = v
				best_tier = tier
			if not best.is_empty():
				picked[i] = best
	var out: Array = []
	for i in names.size():
		if not picked.has(i):
			continue
		var n: Vector3 = picked[i]["n"]
		if n.length() < 1e-4:
			n = (picked[i]["p"] as Vector3) - centre
		var d: Vector3 = (LIGHT_DIR.get(String(names[i]), Vector3.UP) as Vector3).normalized()
		out.append(_seat(h, picked[i]["p"], n.normalized() if n.length() > 1e-6 else Vector3.UP, d))
	if h != null:
		if not h.has_meta(SPOTS_META):
			h.set_meta(SPOTS_META, {})
		h.get_meta(SPOTS_META)[key] = out
	return out


# A fixture's point is the middle of its faces, which can lie inside the fixture or behind the plating round it, where the
# hull hides the lamp whole. So the lamp sits on the outermost face nearest that point: of the fixture's own facing, the
# light's side, straight up and the flanks, the nearest face that most battle views reach, else the nearest face at all.
static func _seat(h, p: Vector3, n: Vector3, d: Vector3) -> Dictionary:
	var best := {"p": p, "n": n}
	if h == null:
		return best
	var flank := Vector3(0.0, 0.0, 1.0 if p.z >= h.c.z else -1.0)
	var end := Vector3(1.0 if p.x >= h.c.x else -1.0, 0.0, 0.0)
	var best_cost := INF
	for out: Vector3 in [n, d, Vector3.UP, flank, end, (Vector3.UP + flank).normalized(), (Vector3.UP + end).normalized()]:
		var face: Dictionary = h.surface(p, out)
		if face.is_empty():
			continue
		var cost := (face["p"] as Vector3).distance_to(p)
		if cost >= best_cost:
			continue
		cost += 0.0 if _seen(h, face) >= VIEWS / 2 else float(h.L)
		if cost < best_cost - 1e-4:
			best_cost = cost
			best = face
	return best


# How many of VIEWS directions round the ship, at the battle camera's slant, see a lamp sitting on this face.
static func _seen(h, face: Dictionary) -> int:
	var from: Vector3 = (face["p"] as Vector3) + (face["n"] as Vector3) * LAMP_SIZE * LAMP_LIFT
	var clear := 0
	for k in VIEWS:
		if h.ray(from, Vector3(0.0, 1.0, 1.0).rotated(Vector3.UP, TAU * float(k) / float(VIEWS))).is_empty():
			clear += 1
	return clear


# Every scheduled lamp of a ship, as rows {p, n, t (start offset, 0 to period), life, period, i, s0, s1, col, kind,
# style, layers, still}: the table and the comfort check both read these. `seed_v` is the ship's own hash (its phase,
# so a fleet does not blink together); `softened` is Reduce flashing, `still` is Reduce motion.
static func rows(h, faction: String, fac: Dictionary, seed_v: int, softened: bool, still: bool, lamps: Array = [], sections: Array = []) -> Array:
	var m := motion_of(faction)
	if m.is_empty() or h == null or (faction in LAMPLESS and not sections.is_empty()):
		return []
	var sp := spots(h, m, still, lamps)
	var out: Array = []
	var life: float = float(m["life"]) * (SOFT_LIFE if softened else 1.0)
	var period: float = float(m["period"]) * (SOFT_PERIOD if softened else 1.0)
	var bright: float = minf(float(m["i"]) * (SOFT_I if softened else 1.0), MAX_I)
	var col: Color = fac["weapon"] if faction == "meridian" else fac["damage_glow"]
	var style_id: int = int(STYLE_ID.get(faction, 0))
	var order := String(m.get("order", "seq"))
	# hash the seed again: ship ids that differ only in their last character hash to neighbouring numbers, which kept a
	# fleet blinking almost together (issue 3157)
	var phase0 := float(posmod(hash(seed_v), 9973)) / 9973.0 * period
	var n := mini(sp.size(), MAX_SPRITES)
	for j in n:
		# Keep the original spot indices and phases. A fault may skip a beat but can never add a start.
		var state := Lamp.HEALTHY
		if not sections.is_empty():
			state = sections[h.section_of(sp[j]["p"].x)]
		if state == Lamp.LOST:
			continue
		var off: float
		var l := life
		match order:
			"scatter":
				# an uneven sputter: each lamp at a hashed offset, each its own length from 0.7 to 1.0 of the life
				var hs := float(posmod(hash("%d|%d" % [seed_v, j]), 1000)) / 1000.0
				off = fmod(phase0 + (float(j) + hs * 0.6) * period / float(maxi(n, 1)), period)
				l = life * (0.7 + 0.3 * float(posmod(hash("l%d|%d" % [seed_v, j]), 1000)) / 1000.0)
			"pairs":
				off = fmod(phase0 + float(j / 2) * period / float(maxi((n + 1) / 2, 1)), period)
			_:
				off = fmod(phase0 + float(j) * period / float(maxi(n, 1)), period)
		var tint := col
		if faction == "glasswrights":
			# a faint rainbow walk along the chase (the Glasswrights' rainbow edge), kept pale
			tint = col.lerp(Color.from_hsv(fmod(0.52 + 0.13 * float(j), 1.0), 0.45, 1.0), 0.5)
		var intensity := bright
		var cycle := period
		if state == Lamp.WARNING:
			cycle *= 2.0
			l *= 1.35
			intensity *= 0.55
			tint = tint.lerp(fac["damage_glow"], 0.7).darkened(0.12)
		elif state == Lamp.PATCHED:
			intensity *= 0.82
			l *= 1.15
			tint = tint.lerp(fac["damage_glow"], 0.35).lightened(0.12)
		var normal: Vector3 = (sp[j]["n"] as Vector3).normalized()
		# stood off the face it sits on, so the hull does not cut the lamp in half
		var pos: Vector3 = (sp[j]["p"] as Vector3) + normal * LAMP_SIZE * LAMP_LIFT
		out.append({"p": pos, "n": normal, "t": off, "life": minf(l, cycle * 0.95), "period": cycle, "i": intensity,
			"s0": LAMP_SIZE, "s1": LAMP_SIZE, "col": tint, "kind": KIND, "style": style_id, "layers": LAYERS_PER_SPOT, "still": still})
		if Lamp.LOST in sections:
			# Preserve the remaining fixtures' shader seeds and slot fractions when a row drops out.
			out[-1]["spot"] = j
			out[-1]["total"] = n
	return out


# What the comfort check measures from rows: the most pulses one ship starts inside any one-second window, the brightest and the shortest.
# Issue 2025 (Artoo 7125579753): this is the worst case of simultaneous starts, not the average rate (the sum of 1 / period),
# which hides sprites that start together. A window is worst when it opens on a start, so each start is tried as the opening.
# Every row of a ship shares one period, so a horizon of the longest period sees the whole pattern; rows with different periods
# are scanned for WORST_WINDOW_HORIZON seconds.
const WORST_WINDOW_HORIZON := 120.0
const WINDOW_EPS := 1e-9

static func _starts_in_window(r: Array, open: float) -> int:
	# starts t + k * period, for every whole k, that fall in [open, open + 1)
	var n := 0
	for row in r:
		var period := float(row["period"])
		var t := float(row["t"])
		n += int(ceil((open + 1.0 - t) / period - WINDOW_EPS)) - int(ceil((open - t) / period - WINDOW_EPS))
	return n


static func worst_starts_per_s(r: Array) -> int:
	var longest := 0.0
	for row in r:
		longest = maxf(longest, float(row["period"]))
	if longest <= 0.0:
		return 0
	var horizon := longest if _same_period(r) else WORST_WINDOW_HORIZON
	var worst := 0
	for row in r:
		var period := float(row["period"])
		var k := 0
		while float(row["t"]) + float(k) * period < horizon:
			worst = maxi(worst, _starts_in_window(r, float(row["t"]) + float(k) * period))
			k += 1
	return worst


static func _same_period(r: Array) -> bool:
	for row in r:
		if not is_equal_approx(float(row["period"]), float(r[0]["period"])):
			return false
	return true


static func stats(r: Array) -> Dictionary:
	var max_i := 0.0
	var min_life := INF
	for row in r:
		max_i = maxf(max_i, float(row["i"]))
		min_life = minf(min_life, float(row["life"]))
	return {"sprites": r.size(), "starts_per_s": float(worst_starts_per_s(r)), "max_i": max_i, "min_life": min_life}


# Build the ship's layered batch under `parent` (its damage root). Returns {} (nothing built) when the ship has no motion;
# else {node, mat, rows, motion, layers, particles}. `fx` supplies the shared IDLE_MOTION material and the clock.
static func build(fx, parent: Node3D, h, faction: String, fac: Dictionary, seed_v: int, softened: bool, still: bool, lamps: Array = [], sections: Array = [], epoch := -INF) -> Dictionary:
	var r := rows(h, faction, fac, seed_v, softened, still, lamps, sections)
	if r.is_empty():
		return {}
	var b := POOLS.Batch.new()
	var total := maxf(float(r.size()), 1.0)
	var j := 0
	for row in r:
		var p: Vector3 = row["p"]
		var n: Vector3 = row["n"]
		var c: Color = row["col"]
		var life := float(row["life"])
		var period := float(row["period"])
		var t: float = (fx.now if epoch == -INF else epoch) - period + float(row["t"])
		var style_f := float(row["style"])
		var still_f := 1.0 if bool(row["still"]) else 0.0
		var spot := float(row.get("spot", j))
		var slot_f := spot / float(row.get("total", total))
		var s0 := float(row["s0"])
		var s1 := float(row["s1"])
		var bright := float(row["i"])
		# Layer 0: the lamp's hot core.
		b.add(POOLS.quad_shape(), POOLS.pack(Vector4(p.x, p.y, p.z, t),
			Vector4(n.x, n.y, n.z, life), Vector4(c.r, c.g, c.b, bright),
			Vector4(s0, s1, 0.0, fmod(spot * 0.137, 0.99)),
			Vector4(period, style_f, still_f, slot_f)))
		# Layer 1: the lamp's soft halo, in the same pulse window (no extra flash starts).
		b.add(POOLS.quad_shape(), POOLS.pack(Vector4(p.x, p.y, p.z, t),
			Vector4(n.x, n.y, n.z, life), Vector4(c.r, c.g, c.b, bright * 0.35),
			Vector4(s0 * 1.4, s1 * 1.6, 1.0, fmod(spot * 0.137 + 0.5, 0.99)),
			Vector4(period, style_f, still_f, slot_f)))
		j += 1
	var holder := Node3D.new()
	holder.name = "fx_idle"
	parent.add_child(holder)
	var material := lamp_material(fx)
	b.build(material, holder, "fx_idle_sprites")
	return {"node": holder, "mat": material, "rows": r, "motion": String(motion_of(faction)["name"]),
		"layers": LAYERS_PER_SPOT, "particles": b.particle_count}


# Both looping fixtures and one-shot mount repairs use the faction's baked optical profile.
static func lamp_material(fx) -> ShaderMaterial:
	var material: ShaderMaterial = fx.mat(SH.IDLE_MOTION, 1)
	material.set_shader_parameter("lamp_atlas", load(LAMP_ATLAS_PATH))
	material.set_shader_parameter("lamp_thick", load(LAMP_THICK_PATH))
	material.set_shader_parameter("heat_atlas", load(HEAT_ATLAS_PATH))
	material.set_shader_parameter("ring_atlas", load(RING_ATLAS_PATH))
	return material


# ---------------------------------------------------------------- windows (LD-12, issue 4175)

# The Directorate kit lights its windows as whole panes (p3_hwin and p3_hwin_hull): one glowing bar, longer on a bigger
# ship, so a super-dreadnought read as a frigate scaled up. Here each pane goes dark and carries a row of real window cells
# in front of its glass, every cell CELL_SIZE on every class. The dark pane between the cells is the mullion. Which rooms
# are lit, dimmed or dark comes from where the cell sits on the hull, so a ship looks the same every time it is built.
# The cells use copies of the pane's own material (no new shader) and are ordinary hull meshes, so a breach cuts them, a hit
# dims them and the Directorate's breaker blackout puts them out with the rest of the hull.
const WINDOW_MATERIALS := ["p3_hwin", "p3_hwin_hull"]
const WINDOW_FACTION := "meridian"
const WINDOW_META := &"hull_windows"
const CELL_SIZE := Vector2(0.16, 0.055)   # along the pane, across it, in world units
const MULLION := 0.018           # the least dark bar between two cells
const CELL_LIFT := 0.002         # how far a cell sits in front of its glass
const PANE_MIN := Vector2(0.9, 0.4)   # a pane smaller than this share of a cell is a hairline marker, not a window
const CELL_PEAK := 0.72          # brightest linear channel of a lit room: under the 0.8 glow threshold (look.gd), so no halo
const CELL_DIM := 0.34           # a room with its lights low
const PANE_DARK := 0.012         # the glass behind the cells, and every dark room
const ROOMS_LIT := 58            # of 100 rooms this many are lit ...
const ROOMS_DIM := 22            # ... and this many dimmed; the rest are dark
const WINDOW_CACHE_MAX := 24
static var _window_meshes := {}   # "source mesh | drawn scale" -> cell mesh (not per battle: the hull geometry cache keys on it)
static var _window_mats := {}     # source material -> [lit, dim, dark]


static func clear_window_materials() -> void:
	_window_mats.clear()


static func clear_static() -> void:
	_window_mats.clear()
	_window_meshes.clear()


static func is_window_material(mat: Material) -> bool:
	return mat is BaseMaterial3D and base_name(mat) in WINDOW_MATERIALS


# Split every window pane of a fitted hull. `scale_of` gives a mesh's drawn scale (world units per mesh unit). Returns the new
# meshes, each a child of the mesh its panes sit on, for the view's own mesh list. A mesh that already carries its cells (a
# second call, or a copy of a split hull) is left as it is.
static func split_windows(meshes: Array, scale_of: Callable) -> Array:
	var out: Array = []
	for raw in meshes:
		var mi := raw as MeshInstance3D
		if mi == null or not (mi.mesh is ArrayMesh) or mi.has_meta(WINDOW_META) or _has_cells(mi):
			continue
		var panes := PackedInt32Array()
		for si in mi.mesh.get_surface_count():
			if is_window_material(mi.get_active_material(si)):
				panes.append(si)
		if panes.is_empty():
			continue
		var k := float(scale_of.call(mi))
		if k <= 0.0:
			continue
		var key := "%d|%.4f" % [mi.mesh.get_instance_id(), k]
		if not _window_meshes.has(key):
			if _window_meshes.size() >= WINDOW_CACHE_MAX:
				_window_meshes.erase(_window_meshes.keys()[0])
			_window_meshes[key] = _window_mesh(mi.mesh as ArrayMesh, panes, k)
		var cells: ArrayMesh = _window_meshes[key]
		if cells.get_surface_count() == 0:
			continue
		var lit := _window_paint(mi.get_active_material(panes[0]) as BaseMaterial3D)
		for si in panes:
			mi.set_surface_override_material(si, _window_paint(mi.get_active_material(si) as BaseMaterial3D)[2])
		var node := MeshInstance3D.new()
		node.name = "hull_windows"
		node.mesh = cells
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.set_meta(WINDOW_META, true)
		for si in cells.get_surface_count():
			node.set_surface_override_material(si, lit[1 if cells.surface_get_name(si) == "dim" else 0])
		mi.add_child(node)
		out.append(node)
	return out


static func _has_cells(mi: MeshInstance3D) -> bool:
	for child in mi.get_children():
		if child.has_meta(WINDOW_META) and not child.is_queued_for_deletion():
			return true
	return false


# [lit, dim, dark] copies of a pane's material: only its emission strength differs, so all three share its shader.
static func _window_paint(src: BaseMaterial3D) -> Array:
	var id := src.get_instance_id()
	if not _window_mats.has(id):
		var lin := src.emission.srgb_to_linear()
		var top := maxf(maxf(lin.r, lin.g), maxf(lin.b, 1e-4))
		var made: Array = []
		for peak in [CELL_PEAK, CELL_DIM, PANE_DARK]:
			var m := src.duplicate() as BaseMaterial3D
			m.emission_energy_multiplier = float(peak) / top
			made.append(m)
		_window_mats[id] = made
	return _window_mats[id]


# The window cells of one hull mesh, in its own space: a "lit" and a "dim" surface in the panes' vertex format. The mesh's
# meta holds the counts {lit, dim, dark, marks}; the marks (hairline panes, redrawn whole) follow the lit cells.
static func _window_mesh(src: ArrayMesh, panes: PackedInt32Array, k: float) -> ArrayMesh:
	var rooms := {"lit": [], "dim": []}
	var marks: Array = []
	var dark := 0
	for si in panes:
		var arr := src.surface_get_arrays(si)
		for face in _pane_faces(arr, k):
			var size: Vector2 = face["size"]
			if size.x < CELL_SIZE.x * PANE_MIN.x or size.y < CELL_SIZE.y * PANE_MIN.y:
				marks.append([face, face["c"], size])
				continue
			var cols := maxi(1, int((size.x + MULLION) / (CELL_SIZE.x + MULLION)))
			var lines := maxi(1, int((size.y + MULLION) / (CELL_SIZE.y + MULLION)))
			for cx in cols:
				for cy in lines:
					var at: Vector3 = (face["c"] as Vector3) + (face["u"] as Vector3) * size.x * ((cx + 0.5) / cols - 0.5) \
						+ (face["v"] as Vector3) * size.y * ((cy + 0.5) / lines - 0.5)
					var room := posmod(hash(Vector3i((at * 50.0).round())), 100)
					if room >= ROOMS_LIT + ROOMS_DIM:
						dark += 1
					else:
						rooms["lit" if room < ROOMS_LIT else "dim"].append([face, at, CELL_SIZE])
	var mesh := ArrayMesh.new()
	var made := {"lit": rooms["lit"].size(), "dim": rooms["dim"].size(), "dark": dark, "marks": marks.size()}
	rooms["lit"].append_array(marks)
	for kind in ["lit", "dim"]:
		if rooms[kind].is_empty():
			continue
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _quads(rooms[kind], src.surface_get_arrays(panes[0]), k), [], {},
			src.surface_get_format(panes[0]) & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
		mesh.surface_set_name(mesh.get_surface_count() - 1, kind)
		mesh.surface_set_material(mesh.get_surface_count() - 1, src.surface_get_material(panes[0]))
	mesh.set_meta(WINDOW_META, made)
	return mesh


# The glass faces of a surface's panes, in world units: {c (middle), n (out), u, v (along, across), size, cw (winding)}. Each
# pane is a thin block; both of its broad faces are returned, because which one shows depends on the hull around it.
static func _pane_faces(arr: Array, k: float) -> Array:
	var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var ns: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX] if arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array(range(vs.size()))
	# join triangles that share a corner (a corner is split where the normals differ, so match by place)
	var ids := {}
	var up := PackedInt32Array()
	var vid := PackedInt32Array()
	vid.resize(vs.size())
	for i in vs.size():
		var at := Vector3i((vs[i] * k * 10000.0).round())
		if not ids.has(at):
			ids[at] = up.size()
			up.append(up.size())
		vid[i] = ids[at]
	for t in range(0, idx.size(), 3):
		for q in [1, 2]:
			up[_top_of(up, vid[idx[t + q]])] = _top_of(up, vid[idx[t]])
	var panes := {}
	for t in range(0, idx.size(), 3):
		var id := _top_of(up, vid[idx[t]])
		if not panes.has(id):
			panes[id] = []
		panes[id].append(t)
	var out: Array = []
	for id in panes:
		var sides: Array = []   # [normal, area, triangles, clockwise]
		for t in panes[id]:
			var a := vs[idx[t]] * k
			var cross := (vs[idx[t + 1]] * k - a).cross(vs[idx[t + 2]] * k - a)
			if cross.length() < 1e-9:
				continue
			var n := cross.normalized()
			var cw := n.dot(ns[idx[t]]) < 0.0
			n = -n if cw else n
			var side := []
			for s in sides:
				if (s[0] as Vector3).dot(n) > 0.99:
					side = s
					break
			if side.is_empty():
				side = [n, 0.0, [], cw]
				sides.append(side)
			side[1] += cross.length() * 0.5
			side[2].append(t)
		sides.sort_custom(func(x: Array, y: Array) -> bool: return x[1] > y[1])
		for s in sides.slice(0, 2):
			if s[1] < sides[0][1] * 0.6 or (s != sides[0] and (s[0] as Vector3).dot(sides[0][0]) > -0.9):
				continue
			var rect := _rect_of(s, vs, idx, k)
			if not rect.is_empty():
				out.append(rect)
	return out


static func _top_of(up: PackedInt32Array, i: int) -> int:
	while up[i] != i:
		i = up[i]
	return i


# The smallest rectangle round one flat face, lined up with one of its edges.
static func _rect_of(side: Array, vs: PackedVector3Array, idx: PackedInt32Array, k: float) -> Dictionary:
	var n: Vector3 = side[0]
	var pts := PackedVector3Array()
	for t in side[2]:
		for q in 3:
			pts.append(vs[idx[t + q]] * k)
	var best := {}
	var least := INF
	for i in pts.size():
		var e := pts[(i / 3) * 3 + (i + 1) % 3] - pts[i]
		e -= n * e.dot(n)
		if e.length() < 1e-5:
			continue
		var u := e.normalized()
		var v := n.cross(u)
		var lo := Vector2.INF
		var hi := -Vector2.INF
		for p in pts:
			var q := Vector2(p.dot(u), p.dot(v))
			lo = lo.min(q)
			hi = hi.max(q)
		var size := hi - lo
		if size.x * size.y >= least - 1e-9:
			continue
		least = size.x * size.y
		var mid := (lo + hi) * 0.5
		if size.y > size.x:
			var along := v
			v = -u
			u = along
			size = Vector2(size.y, size.x)
			mid = Vector2(mid.y, -mid.x)
		best = {"c": u * mid.x + v * mid.y + n * pts[0].dot(n), "n": n, "u": u, "v": v, "size": size, "cw": side[3]}
	return best


# Flat quads ([face, middle, size] in world units) as surface arrays in mesh space, with the same attributes as `like`.
static func _quads(quads: Array, like: Array, k: float) -> Array:
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var t := PackedFloat32Array()
	var ix := PackedInt32Array()
	for q in quads:
		var face: Dictionary = q[0]
		var u: Vector3 = face["u"]
		var w: Vector3 = face["v"]
		var out: Vector3 = face["n"]
		var at: Vector3 = (q[1] as Vector3) + out * CELL_LIFT
		var half: Vector2 = (q[2] as Vector2) * 0.5
		var base := v.size()
		for c in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
			v.append((at + u * half.x * c.x + w * half.y * c.y) / k)
			n.append(out)
			t.append_array([u.x, u.y, u.z, 1.0])
		# u, v and n are right handed, so this order turns anticlockwise seen from in front; the kit's faces say which way to wind
		for corner in ([0, 2, 1, 0, 3, 2] if face["cw"] else [0, 1, 2, 0, 2, 3]):
			ix.append(base + corner)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = n
	arr[Mesh.ARRAY_INDEX] = ix
	if like[Mesh.ARRAY_TANGENT] != null:
		arr[Mesh.ARRAY_TANGENT] = t
	for slot in [Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2]:
		if like[slot] != null:
			var uv := PackedVector2Array()
			uv.resize(v.size())
			uv.fill((like[slot] as PackedVector2Array)[0])
			arr[slot] = uv
	if like[Mesh.ARRAY_COLOR] != null:
		var col := PackedColorArray()
		col.resize(v.size())
		col.fill((like[Mesh.ARRAY_COLOR] as PackedColorArray)[0])
		arr[Mesh.ARRAY_COLOR] = col
	return arr
