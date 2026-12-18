extends RefCounted
# Issue 3157 (R474 redo of issues 1685 and 2048): ship idle motion that reads at camera 170, on by default (Ryan Dec 7 2026).
# Ryan, Nov 29 2026, on the old faction glow pieces: "hard to tell what I'm looking at. A couple of lights?" So the motion
# now comes from the ship itself (one-model rule, R558), in two parts:
# 1. Station keeping (sway): the whole drawn hull drifts, heaves, rolls, pitches and yaws a little on its station, slow and
#    sized to the hull (capitals heavy and slow, small hulls livelier), with a per-faction character. render/ship_view.gd
#    lays it over the rest pose only while the ship is at rest (it fades out for a move and back after) and fires the
#    hull's own manoeuvring jets (the same RCS pieces a move uses, fx/thrust_profile.gd) at each turn of the drift, so the
#    jets visibly hold the ship on station. Reduce motion holds the hull still and fires nothing.
# 2. Running lights: the hull's own lamp fixtures (the kit's lamp parts, its lamp surfaces and its lit hull trim) nearest
#    its extremities (bow, stern, mast, the two sides) blink in a per-faction rhythm. A hull with no lamp fixtures shows
#    none (Neon r3: lamps placed by rays read as stickers or floated off curved hulls). One batch per ship (one draw call,
#    SH.IDLE_MOTION), hung under the damage root so it rides the hull; no per-frame CPU work.
# Comfort (RULEBOOK 6.2, checked by fx/test/idle_motion_check.gd and idle_layers_2048_check.gd): every lamp sits under the
# flash counter's brightness line, none lasts under MIN_LIFE, one ship starts at most MAX_STARTS_PER_S a second, and the
# whole thing spends no counted flash. Reduce flashing makes the lamps longer, dimmer and slower; Reduce motion stops the
# sway and keeps only the Directorate's mast beacon of its strobe sequence.
# Colours come from fx/faction_looks.json (fac["damage_glow"], Hegemony fac["weapon"]), the one faction colour file.

const POOLS := preload("res://fx/fx_pool.gd")
const SH := preload("res://fx/fx_shaders.gd")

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

# Running lights. lights: where the lamps sit, in blink order (bow, stern, mast, port, stbd, port_fore, port_aft, stbd_fore,
# stbd_aft; port is -z, starboard +z in the hull frame). life and period in seconds. size: Vector2 of start and end lamp size
# as a share of the hull length (the shader keeps a 10 px floor, so a lamp always shows at camera 170). i: brightness.
# order: "seq" spaces the lamps evenly through the period in the listed order (a strobe chase), "pairs" lights the list
# two by two together, "scatter" hashes each lamp's start and length (an uneven, rough flicker).
const MOTIONS := {
	"meridian": {"name": "nav_strobe", "label": "navigation strobe chase", "lights": ["mast", "port", "stern", "stbd"],
		"life": 0.6, "period": 3.2, "size": Vector2(0.018, 0.024), "i": 3.0, "order": "seq"},
	"sunward": {"name": "furnace_beacons", "label": "slow furnace beacons", "lights": ["mast", "port", "stbd"],
		"life": 1.8, "period": 4.2, "size": Vector2(0.02, 0.028), "i": 2.6, "order": "seq"},
	"hullbreakers": {"name": "rough_lamps", "label": "rough sputtering lamps", "lights": ["bow", "port", "stbd"],
		"life": 0.8, "period": 3.4, "size": Vector2(0.02, 0.026), "i": 3.0, "order": "scatter"},
	"glasswrights": {"name": "prism_chase", "label": "prism glint chase, bow to stern", "lights": ["bow", "mast", "stern"],
		"life": 0.9, "period": 3.0, "size": Vector2(0.016, 0.024), "i": 3.0, "order": "seq"},
	"eclipse": {"name": "null_pulse", "label": "slow violet null pulse", "lights": ["port", "stbd"],
		"life": 2.4, "period": 5.6, "size": Vector2(0.022, 0.03), "i": 2.0, "order": "pairs"},
	"chorus": {"name": "flank_glow", "label": "breathing flank glow", "lights": ["port_fore", "stbd_fore", "port_aft", "stbd_aft"],
		"life": 3.0, "period": 5.0, "size": Vector2(0.022, 0.032), "i": 2.0, "order": "pairs"},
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


# Every lamp fixture on the hull, each {p, n} in the hull analysis frame (root-local): nodes the kit marks as lamps
# (extras part_kind "lamp", names lamp_* or *_body_light) and each connected patch of a lamp-material surface. fx_ship
# reads it once per ship; an empty list means the hull has no lamps and gets no running lights.
static func lamp_points(root: Node3D, meshes: Array, length: float, faction := "") -> Array:
	var out: Array = []
	if root == null:
		return out
	var inv := root.global_transform.affine_inverse()
	for nd in root.find_children("*", "Node3D", true, false):
		if nd is Light3D:
			continue
		var ex = nd.get_meta("extras", {})
		var nm := str(nd.name).to_lower()
		if (ex is Dictionary and ex.get("part_kind") == "lamp") or nm.begins_with("lamp_") or nm.contains("_body_light"):
			var pos: Vector3 = (nd as Node3D).global_position
			if nd is MeshInstance3D and (nd as MeshInstance3D).mesh != null:
				pos = (nd as MeshInstance3D).to_global((nd as MeshInstance3D).mesh.get_aabb().get_center())
			out.append({"p": inv * pos, "n": Vector3.ZERO})
	var cell := maxf(length * LAMP_CELL, 0.01)
	for mi in meshes:
		if not is_instance_valid(mi) or not (mi is MeshInstance3D) or not ((mi as MeshInstance3D).mesh is ArrayMesh):
			continue
		var mesh := (mi as MeshInstance3D).mesh as ArrayMesh
		var xf: Transform3D = inv * (mi as MeshInstance3D).global_transform
		for si in mesh.get_surface_count():
			var mat := (mi as MeshInstance3D).get_active_material(si)
			if mat != null and mat.has_meta("fx_hull_source"):
				mat = mat.get_meta("fx_hull_source")
			if not is_lamp_material(mat, faction):
				mat = mesh.surface_get_material(si)
				if not is_lamp_material(mat, faction):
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
				out.append({"p": (g[0] as Vector3) / float(g[2]), "n": (g[1] as Vector3)})
	return out


# A lamp surface: a kit lamp material (LAMP_MATERIALS, a Blender ".001" copy too) or, for LAMP_TRIM_FACTIONS, a glow marked
# as the hull's own lit trim.
static func is_lamp_material(mat: Material, faction := "") -> bool:
	if mat == null:
		return false
	var nm := mat.resource_name
	var dot := nm.rfind(".")
	if dot > 0 and nm.substr(dot + 1).is_valid_int():
		nm = nm.substr(0, dot)
	if nm in LAMP_MATERIALS:
		return true
	if not (faction in LAMP_TRIM_FACTIONS):
		return false
	var ex = mat.get_meta("extras", {})
	if not (ex is Dictionary):
		return false
	for k in LAMP_TRIM_MARKS:
		if int((ex as Dictionary).get(k, 0)) != 1:
			return false
	return true


# The lamp spots for a faction, each {p, n} in the hull frame, in blink order: for each named light the hull's lamp
# fixture furthest that way, each fixture used once and no two spots closer than SPOT_GAP of the hull length (run 6: one
# Glasswright stone split into two cells lit as bow and mast). May be fewer than the table lists; empty means the ship has no
# lamps (nothing is drawn, nothing is faked on bare armour). Reduce motion (still) keeps only the first lamp of the
# Directorate's strobe chase, steady.
static func spots(h, m: Dictionary, still: bool, lamps: Array = []) -> Array:
	var out: Array = []
	var names: Array = m.get("lights", [])
	if still and String(m.get("order", "")) == "seq" and String(m.get("name", "")) == "nav_strobe":
		names = names.slice(0, 1)
	var used := {}
	var centre: Vector3 = h.c if h != null else Vector3.ZERO
	var gap := SPOT_GAP * (float(h.L) if h != null else 1.0)
	for where in names:
		var d: Vector3 = (LIGHT_DIR.get(String(where), Vector3.UP) as Vector3).normalized()
		var best := -1
		var best_v := -INF
		for i in lamps.size():
			if used.has(i):
				continue
			var near := false
			for s in out:
				if ((s["p"] as Vector3) - (lamps[i]["p"] as Vector3)).length() < gap:
					near = true
					break
			if near:
				continue
			var v := ((lamps[i]["p"] as Vector3) - centre).dot(d)
			if v > best_v:
				best_v = v
				best = i
		if best < 0:
			continue
		used[best] = true
		var n: Vector3 = lamps[best]["n"]
		if n.length() < 1e-4:
			n = (lamps[best]["p"] as Vector3) - centre
		out.append({"p": lamps[best]["p"], "n": n.normalized() if n.length() > 1e-6 else Vector3.UP})
	return out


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
		var s0: float = h.L * float((m["size"] as Vector2).x)
		var s1: float = h.L * float((m["size"] as Vector2).y)
		var normal: Vector3 = (sp[j]["n"] as Vector3).normalized()
		# a hair off the fixture along its normal, so the lamp is not cut by the hull it sits on
		var pos: Vector3 = (sp[j]["p"] as Vector3) + normal * s1 * 0.05
		out.append({"p": pos, "n": normal, "t": off, "life": minf(l, cycle * 0.95), "period": cycle, "i": intensity,
			"s0": s0, "s1": s1, "col": tint, "kind": KIND, "style": style_id, "layers": LAYERS_PER_SPOT, "still": still})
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
