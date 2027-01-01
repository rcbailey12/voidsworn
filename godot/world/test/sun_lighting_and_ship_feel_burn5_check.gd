extends SceneTree
# Issue 4557 (Refs #4366, OPUS-BURN-5 CF-2 and CF-3b): one sun for everything in the sky, and one stop for one shot.
#   board planet: two planet battles on one kept stage, their Hollow Suns on opposite sides. Ground, clouds and air all face the
#     battle's own sun, also when the detailed maps only arrive after the sun was placed; so does a stand-in with no maps.
#   backdrop: planet, air, ring and moons show the side the battle's sun is on, in two battles with opposite suns.
#   comets: every tail points away from the battle's sun.
#   dead glow: the Eclipse wound lip and the other steady wound glows go out with fx_power, and fade with a dying hull's lights.
#   back faces: the three both-sided wreck and rock shaders leave the normal Godot already turned alone.
#   hit-stop: a shot that breaks a shield, a hull third or both and hurts the hull freezes the clock once, for the longer of
#     the hit's own stop and the break's 2 frames, booked in the battle's own order.

const GUARD := preload("res://tools/ci/check_guard.gd")
const BOARD := preload("res://render/board.gd")
const DEATH := preload("res://fx/fx_death.gd")
const HULL := preload("res://fx/fx_hull.gd")
const LIV := preload("res://world/world_living.gd")
const LOOK := preload("res://render/look.gd")
const MAP := preload("res://ui/campaign/map3d_shaders.gd")
const NOISE := preload("res://world/world_shaders.gd")
const PL := preload("res://world/world_planet.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const WORLD := preload("res://world/world.gd")

const DT := 1.0 / 60.0
const PLANET_SEEDS := [5, 10]     # both rocky, with the late 8K maps, and suns on opposite sides
const STAND_IN_SEED := 1          # terran: headless bakes no maps, so its stand-in stays
const OPEN_SEEDS := [13, 4]       # a ringed giant with air and three moons, and suns on opposite sides


# What world.gd and board.gd read of the battle: the board and the world stand side by side in it.
class Stage extends Node3D:
	var board: Node3D
	var key: DirectionalLight3D


class StubRules extends RefCounted:
	var v := {}
	var w := {}
	func view() -> Dictionary:
		return v
	func world_info() -> Dictionary:
		return w


# The real effects layer. A freeze is read off its clock, frame by frame, as the player sees it: [when it began, frames].
class RecFX extends "res://fx/fx.gd":
	var freezes: Array = []
	var punches: Array = []
	var held := false
	func step(delta: float) -> void:
		var from: float = now
		super.step(delta)
		var crawls: bool = _speed <= 0.08
		if crawls and held:
			freezes[-1][1] += 1
		elif crawls:
			freezes.append([from, 1])
		held = crawls
	func punch(t: float, amount: float, pos := Vector3.INF) -> void:
		punches.append(amount)
		super.punch(t, amount, pos)


var failures := 0


func _init() -> void:
	GUARD.arm(self, "sun_lighting_and_ship_feel_burn5_check", 120.0)
	OS.set_environment("VS_WORLD_PREVIEW", "1")   # small far bakes: this reads lights, not surfaces
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _run() -> void:
	_wound_glow()
	_back_faces()
	_stops()
	await _backdrop()
	await _board_planet()
	print("sun_lighting_and_ship_feel_burn5_check: %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)


# ---------------------------------------------------------------- the sun

func _hw(q: int, r: int) -> Vector3:
	return Vector3(q * 17.3205 + r * 8.66025, 0, r * 15.0)


func _stage() -> Stage:
	var st := Stage.new()
	root.add_child(st)
	st.key = DirectionalLight3D.new()
	st.add_child(st.key)
	return st


# The battle's order (battle.gd): the key back at its starting pose, then the board from it, then the world and its Hollow Sun.
func _world(st: Stage, seed_v: int, map: Dictionary, biome: Dictionary, quality: String) -> Node3D:
	var hexes: Array = []
	for r in range(-5, 6):
		for q in range(-6, 7):
			hexes.append({"q": q, "r": r})
	var rules := StubRules.new()
	rules.v = {"hexes": hexes, "terrain": {"-6,-5": "", "6,5": ""}, "units": [], "map": map}
	rules.w = {"seed": seed_v}
	LOOK.aim_key(st.key)
	if st.board != null:
		st.board.sun_dir = st.key.global_transform.basis.z
		st.board.build(rules)
	var w: Node3D = WORLD.new()
	st.add_child(w)
	w.build(rules.v, {"hex_world": _hw, "quality": quality, "seed": seed_v, "environment": Environment.new(), "key_light": st.key,
		"fac": "sunward", "biome": biome})
	return w


func _flat(v: Vector3) -> Vector3:
	return Vector3(v.x, 0.0, v.z).normalized()


# Every material under `at` drawn with one of these shaders: [material, the node's position, which shader].
func _lit(at: Node, codes: Dictionary) -> Array:
	var out: Array = []
	for mi: MeshInstance3D in at.find_children("*", "MeshInstance3D", true, false):
		var m := mi.material_override as ShaderMaterial
		if m == null or mi.is_queued_for_deletion():
			continue
		for name: String in codes:
			if m.shader.code == codes[name]:
				out.append([m, mi.global_position, name])
	return out


func _board_planet() -> void:
	print("-- the board planet")
	var codes := {"stand-in": PL.BOARD_SURFACE, "ground": PL.ROCKY_SURFACE, "clouds": PL.ROCKY_CLOUDS, "air": PL.ATMO}
	var st := _stage()
	st.board = BOARD.new()
	st.board.props_world = true
	st.add_child(st.board)
	var suns: Array = []
	for seed_v: int in PLANET_SEEDS + [STAND_IN_SEED]:
		var w := _world(st, seed_v, {"planet": {"q": 0, "r": 0, "R": 2}}, {}, "low")
		var sun: Vector3 = w._sky_landmarks["hs_world"]
		suns.append(_flat(sun))
		var late: bool = st.board.planet_pending
		var before := _lit(st.board.props, codes)
		_check(before.size() >= 2 and before.all(func(row: Array) -> bool: return _faces(row, sun)),
			"seed %d: the planet faces the battle's sun as soon as the sun is placed (%s)" % [seed_v, _names(before, sun)])
		await st.board.wait_planet()
		if seed_v == PLANET_SEEDS[0]:
			_check(late, "seed %d: its maps really arrive after the sun is placed" % seed_v)
		if seed_v != STAND_IN_SEED:
			var after := _lit(st.board.props, codes)
			var kinds := after.map(func(row: Array) -> String: return row[2])
			kinds.sort()
			_check(kinds == ["air", "clouds", "ground"] and after.all(func(row: Array) -> bool: return _faces(row, sun)),
				"seed %d: with the detailed maps in, ground, clouds and air still face it (%s)" % [seed_v, _names(after, sun)])
		w.queue_free()
		st.board.reset_encounter()   # the stage is kept for the next battle
		await process_frame
	_check(suns[0].dot(suns[1]) < -0.7, "the two planet battles have suns on opposite sides (%.2f)" % suns[0].dot(suns[1]))
	st.queue_free()
	await process_frame


# The planet's light comes from the sun's own bearing, from above the board plane as the key does.
func _faces(row: Array, sun: Vector3) -> bool:
	var to: Vector3 = (row[0] as ShaderMaterial).get_shader_parameter("sun")
	return to.y > 0.0 and _flat(to).dot(_flat(sun)) > 0.999


func _names(rows: Array, sun: Vector3) -> String:
	return ", ".join(rows.map(func(row: Array) -> String:
		return "%s %.2f" % [row[2], _flat((row[0] as ShaderMaterial).get_shader_parameter("sun")).dot(_flat(sun))]))


func _backdrop() -> void:
	print("-- the backdrop bodies and the comets")
	var codes := {"body": PL.SPHERE, "air": PL.ATMO, "ring": PL.RING}
	var suns: Array = []
	var turned := 0
	for seed_v: int in OPEN_SEEDS:
		var st := _stage()
		var w := _world(st, seed_v, {}, {"rock": "crystal", "planet": 0}, "high")
		var sun: Vector3 = w._sky_landmarks["hs_world"]
		suns.append(_flat(sun))
		var rows := _lit(w, codes)
		var kinds := {"body": 0, "air": 0, "ring": 0}
		var wrong: Array = []
		for row: Array in rows:
			kinds[row[2]] += 1
			var right: Vector3 = ((row[1] as Vector3) - w._center).cross(Vector3.UP).normalized()
			var to: Vector3 = (row[0] as ShaderMaterial).get_shader_parameter("sun")
			if to.dot(right) * signf(sun.dot(right)) < 0.5:
				wrong.append(row[2])
			turned += int(signf(sun.dot(right)) != signf(LOOK.sky_sun_direction().dot(right)))
		_check(kinds["body"] >= 3 and kinds["air"] == 1 and kinds["ring"] == 1 and wrong.is_empty(),
			"seed %d: planet, moons, air and ring are lit from the sun's side of the sky (%s, wrong %s)" % [seed_v, str(kinds), str(wrong)])
		var tails: Array = w.comet_tails
		_check(not tails.is_empty() and tails.all(func(t: Dictionary) -> bool: return _flat(t["away"]).dot(_flat(sun)) < -0.999),
			"seed %d: %d comet tails point away from the sun (%s)" % [seed_v, tails.size(),
			str(tails.map(func(t: Dictionary) -> float: return snappedf(_flat(t["away"]).dot(_flat(sun)), 0.01)))])
		st.queue_free()
		await process_frame
	_check(suns[0].dot(suns[1]) < -0.7, "the two open battles have suns on opposite sides (%.2f)" % suns[0].dot(suns[1]))
	_check(turned > 0, "the old fixed sun lit %d of these bodies from the wrong side" % turned)


# ---------------------------------------------------------------- the shaders

func _wound_glow() -> void:
	print("-- the wound glow of a dead hull")
	var source := StandardMaterial3D.new()
	source.emission_enabled = true
	source.emission = Color(0.3, 0.2, 0.6)
	var mat: ShaderMaterial = HULL.damage_material(source, Transform3D.IDENTITY, {"count": 0}, 24.0)
	var code: String = mat.shader.code
	_check(not mat.shader.get_shader_uniform_list().is_empty(), "the damaged hull's shader compiles")
	# The lip's own line, worked out for an Eclipse hull at full soot.
	var line := RegEx.create_from_string("EMISSION \\+= interior_light \\* (.*\\(fx_v2 == 5 \\? .*);").search(code)
	var shares: Array = []
	if line != null:
		var share := RegEx.create_from_string("\\(fx_v2 == 5 \\? ([0-9.]+) : [0-9.]+\\)").sub(line.get_string(1), "$1")
		var sum := Expression.new()
		if sum.parse(share, ["fx_soot", "fx_power"]) == OK:
			shares = [1.0, 0.0].map(func(power: float): return sum.execute([1.0, power], null, false))
	_check(shares.size() == 2 and not shares.has(null) and is_equal_approx(shares[0], 0.12) and is_zero_approx(shares[1]),
		"an Eclipse wound lip glows at 0.12 with the power on and not at all with it off (%s)" % str(shares))
	var glows := Array(code.split("\n")).filter(func(l: String) -> bool: return l.contains("EMISSION +=") and l.contains("interior_light"))
	var unpowered := glows.filter(func(l: String) -> bool: return not l.contains("fx_power"))
	_check(glows.size() >= 4 and unpowered.is_empty(), "all %d steady glows round a wound are on the hull's power (%s)" % [glows.size(), str(unpowered)])
	var dying: ShaderMaterial = DEATH.power_material(mat.duplicate() as ShaderMaterial)
	var fading := Array(dying.shader.code.split("\n")).filter(func(l: String) -> bool: return l.contains("(fx_v2 == 5 ?") and l.contains("death_age"))
	_check(fading.size() == 1 and not dying.shader.get_shader_uniform_list().is_empty(), "a dying hull's lip fades with its deck lights")


func _back_faces() -> void:
	print("-- back faces")
	var flip := RegEx.create_from_string("NORMAL\\s*=\\s*-\\s*NORMAL")
	for row: Array in [["the floating wreck scraps", LIV.WRECK_SHADER.replace("%NOISE%", NOISE.NOISE), ""],
			["the map's split wreck", MAP.dead_hull(true), "ALBEDO *= 0.24;"], ["the map's hollow rock", MAP.hollow_rock(), "ALBEDO *= 0.26;"]]:
		var code: String = row[1]
		var shader := Shader.new()
		shader.code = code
		_check(code.contains("cull_disabled") and not shader.get_shader_uniform_list().is_empty(), "%s still draws both sides and compiles" % row[0])
		_check(flip.search(code) == null, "%s leaves the normal Godot already turned alone" % row[0])
		if row[2] != "":
			_check(code.contains("if (!FRONT_FACING) {") and code.contains(row[2]), "%s keeps its darker inside" % row[0])


# ---------------------------------------------------------------- the hit-stop

func _fx() -> RecFX:
	var world := Node3D.new()
	root.add_child(world)
	var fx := RecFX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low"})
	fx.rng.seed = 4557
	return fx


func _hull(fx: RecFX, id: String, at: Vector3, faction: String, shielded: bool) -> void:
	var body := Node3D.new()
	fx.get_parent().add_child(body)
	body.position = at
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(24, 4, 6)
	box.subdivide_width = 11
	box.subdivide_height = 2
	box.subdivide_depth = 3
	mi.mesh = box
	body.add_child(mi)
	fx.add_ship(id, body, {"faction": faction, "cls": "Cruiser", "size": 0.8, "meshes": [mi], "shielded": shielded})


func _done(fx: RecFX) -> void:
	var world := fx.get_parent()
	fx.release()
	world.free()


# One shot on a cruiser, played in the battle's order (battle.gd _at_fx, _land_hit): the volley, then its landing booked on the
# effect clock for the arrival the volley gave. So the hit's impact runs first and its stop waits in the queue behind the
# landing, which breaks the hull third and then the shield. Options: `frame` is one long frame just before the arrival, `slip`
# books the landing a hair early or late (now + (arrival - now) rounds either way), `calm` is both reduce settings.
# Returns [the freezes from the arrival on, when the shared gate was last taken, the camera kicks].
func _shot(weapon: String, faction: String, shielded: bool, hit: Dictionary, breaks: Array, opts := {}) -> Array:
	var fx := _fx()
	fx.reduce_flashing = opts.has("calm")
	fx.reduce_motion = opts.has("calm")
	_hull(fx, "a", Vector3.ZERO, "meridian", false)
	_hull(fx, "b", Vector3(0, 0, 60), faction, shielded)
	fx.step(DT)
	var kind: String = {"hbattery": "battery", "turret": "battery", "gauss": "gauss", "lance": "lance"}.get(weapon, "torp")
	var shield := breaks.has("shield")
	var r := fx.volley("a", kind, "b", {"weapon_id": weapon, "shots": [true], "hits": [hit], "break_k": 0 if shield else -1})
	var at: float = fx.now + float(r["impacts"][0])
	fx.later(fx.now + maxf(float(r["impacts"][0]), 0.0) + float(opts.get("slip", 0.0)), func() -> void:
		for section: String in breaks.filter(func(b: String) -> bool: return b != "shield"):
			fx.section_break("b", section)
		if shield:
			fx.shield_break("b", 0, r["hit_pts"][0]))
	while fx.now + DT < at:
		fx.step(DT)
	fx.step(maxf(float(opts.get("frame", 0.0)), DT))
	while fx.now < at + 0.6:
		fx.step(DT)
	var out := [fx.freezes.map(func(f: Array) -> Array: return [snappedf(float(f[0]) - at, 0.001), f[1]]),
		snappedf(float(fx.dstate.get("pen_stop_at", -INF)) - at, 0.001), fx.punches.duplicate()]
	_done(fx)
	return out


func _stops() -> void:
	print("-- one stop for one shot")
	var ordnance: Array = WEAP.HIT_FEEL["ordnance"]
	var heavy: Array = WEAP.HIT_FEEL["heavy"]
	_check(int(heavy[0]) == 2 and int(heavy[1]) == 3,
		"Issue 5369: HIT_FEEL['heavy'] holds 2-frame non-crit (33 ms) and 3-frame crit (50 ms) stops (%s)" % str(heavy))
	var two := 2   # a break's own stop (issue 4032)
	var bare := {"shield": 0, "hull": 6, "section": "mid", "crit": false}
	var crit := {"shield": 0, "hull": 6, "section": "mid", "crit": true}
	var through := {"shield": 3, "hull": 6, "section": "mid", "crit": false}
	var both := ["mid", "shield"]
	var beat: float = WEAP.BREAK_HULL_BEAT
	# [weapon, target, its shield is up, the hit, what it breaks, options, frames, seconds after the arrival]
	for row: Array in [
			["torp", "sunward", false, bare, ["mid"], {}, ordnance[0], 0.0],
			["torp", "sunward", false, bare, ["mid"], {"slip": -1e-6}, ordnance[0], 0.0],
			["torp", "sunward", false, bare, ["mid"], {"slip": 1e-6}, ordnance[0], 0.0],
			["torp", "sunward", false, bare, ["mid"], {"frame": 0.13}, ordnance[0], 0.0],
			["torp", "sunward", false, crit, ["mid"], {}, ordnance[1], 0.0],
			["htorp", "chorus", false, crit, ["mid"], {}, ordnance[1], 0.0],
			["htorp", "sunward", true, bare, ["mid"], {}, ordnance[0], 0.0],
			["hbattery", "sunward", false, bare, [], {}, 2, 0.0],
			["hbattery", "sunward", false, crit, [], {}, 3, 0.0],
			["hbattery", "sunward", false, bare, ["mid"], {}, maxi(heavy[0], two), 0.0],
			["hbattery", "sunward", false, crit, ["mid"], {}, maxi(heavy[1], two), 0.0],
			["gauss", "eclipse", false, bare, ["mid"], {"slip": 1e-6}, maxi(heavy[0], two), 0.0],
			["torp", "sunward", true, through, ["shield"], {}, ordnance[0], beat],
			["torp", "glasswrights", true, through, both, {}, ordnance[0], beat],
			["torp", "sunward", true, through, ["shield"], {"frame": 0.13}, ordnance[0], beat],
			["torp", "sunward", true, through, ["shield"], {"calm": true}, ordnance[0], beat],
			["hbattery", "sunward", true, through, ["shield"], {}, maxi(heavy[0], two), beat],
			["turret", "sunward", true, {"shield": 1, "hull": 1, "section": "mid", "crit": false}, ["shield"], {}, two, beat]]:
		var got := _shot(row[0], row[1], row[2], row[3], row[4], row[5])
		var late := maxf(float((row[5] as Dictionary).get("frame", 0.0)), DT) + 0.002
		var name := "%s on %s, %s hit, breaks %s %s" % [row[0], row[1], "critical" if row[3]["crit"] else "plain", str(row[4]), str(row[5])]
		_check(got[0].size() == 1 and got[0][0][1] == row[6] and got[0][0][0] >= row[7] - 0.002 and got[0][0][0] < row[7] + late,
			"%s: one freeze of %d frames, %.2f s after the arrival (%s)" % [name, row[6], row[7], str(got[0])])
		_check(absf(got[1] - row[7]) < 0.0015, "%s: the stop belongs to the hull hit (%.3f)" % [name, got[1]])
		if row[0] == "hbattery":
			_check(got[2].has(heavy[2]), "%s: the shell keeps its own small kick (%s)" % [name, str(got[2])])

	# Issue 5369: Ryan Pick 1A stays untouched -- a plain non-crit lance beam adds zero hitstop.
	var lance_got := _shot("lance", "sunward", false, bare, [], {})
	_check(lance_got[0].is_empty(), "non-crit lance beam keeps zero hitstop per Ryan Pick 1A (%s)" % str(lance_got[0]))

	# A break no shot carries (a storm, a special) stops the clock at once; a second one waits its turn like any impact.
	var fx := _fx()
	_hull(fx, "b", Vector3.ZERO, "sunward", true)
	fx.step(DT)
	fx.shield_break("b", 0)
	_check(fx._pauses == [[fx.now, two]], "a lone shield break stops the clock at once, for 2 frames (%s)" % str(fx._pauses))
	fx.section_break("b", "prow")
	_check(fx.punches.size() == 2, "each break keeps its own camera punch (%d)" % fx.punches.size())
	var until: float = fx.now + WEAP.PEN_STOP_GAP + 0.05
	while fx.now < until:
		fx.step(DT)
	_check(fx.freezes.size() == 1 and fx.freezes[0][1] == two, "a hull third that goes with it adds no second stop (%s)" % str(fx.freezes))
	fx.section_break("b", "eng")
	for i in 10:
		fx.step(DT)
	_check(fx.freezes.size() == 2 and fx.freezes[1][1] == two, "a break after the gap stops it again (%s)" % str(fx.freezes))
	_done(fx)
