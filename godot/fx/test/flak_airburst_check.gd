extends SceneTree
# Refs #5000. Exercise the real round scatter, muzzle layer, lights and pooled pictures.
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const CACHES := preload("res://render/static_caches.gd")
const START := Vector3(-28, 3, 14)
# main 9b91222d, k=1, per round: 4 scatter draws, muzzle, spore bolt, old cards and 7 per spark.
# Columns after the round count are the complete Low, High and Max draw counts.
const CASES := [
	["sunward", "flak", "lw_sparks_sunward_heavy_hit", 3, 7, 46, 81],
	["hullbreakers", "flak", "motes_scrap", 3, 7, 46, 81],
	["meridian", "pflak", "motes_machined_steel", 4, 7, 31, 59],
	["glasswrights", "mflak", "motes_crystal", 4, 6, 30, 37],
	["eclipse", "gflak", "motes_obsidian", 4, 7, 31, 59],
	["eclipse", "gsentry", "motes_obsidian", 2, 6, 30, 37],
	["chorus", "spores", "motes_tissue", 4, 8, 32, 60]]
var failures := 0


func _init() -> void:
	GUARD.arm(self, "flak_airburst_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		print("FAIL ", message)


func _burst(fx: FX, row: Array, draws: int) -> void:
	var ship := FX.SHIP.new()
	ship.faction = row[0]
	var look: String = row[1]
	var rounds: int = row[3]
	var label := "%s %s %s calm=%s" % [ship.faction, look, fx.quality, fx.reduce_flashing]
	var col := WEAP.FLOOK.weapon(ship.faction)
	var rhythm := RandomNumberGenerator.new()
	rhythm.seed = 5
	var expected := RandomNumberGenerator.new()
	expected.state = fx.rng.state
	for i in rounds * draws:
		expected.randf()
	var end := WEAP._flak(fx, look, START, -START.normalized(), Vector3.ZERO, fx.now, col, 1.0, 1.0, rhythm, 1.0, ship)
	_check(fx.rng.state == expected.state, label + " keeps main's RNG state")
	_check(fx._lev.size() == 2, label + " one muzzle and one burst light")
	if fx._lev.size() == 2:
		var light: Array = fx._lev[1]
		_check(START.distance_to(fx._lev[0][0]) < 2.0 and START.distance_to(light[0]) > 20.0
			and light.slice(2, 7) == [0.12, 2.4, col, 1, 12.0], label + " steady faction light at the burst")
	var seen := {}
	var counts := {}
	while fx.now < end + 0.1:
		fx.step(1.0 / 60.0)
		for node: MeshInstance3D in fx.find_children("*", "MeshInstance3D", true, false):
			if not node.visible or not node.has_meta("pic_gen"):
				continue
			var key := [node.get_instance_id(), node.get_meta("pic_gen", 0)]
			if seen.has(key):
				continue
			seen[key] = true
			var kind := str(node.get_meta("combat_vfx_asset", node.get_meta("pic_key", "")))
			counts[kind] = int(counts.get(kind, 0)) + 1
			var mat := node.material_override as ShaderMaterial
			var life: float = mat.get_shader_parameter("lifetime")
			if kind == row[2]:
				var axis: Vector3 = mat.get_shader_parameter("tear_normal" if ship.faction == "sunward" else "axis_world")
				var v: Vector3 = mat.get_shader_parameter("velocity")
				_check(axis.dot(START.direction_to(node.global_position)) > 0.999 and v.dot(axis) > 0.0
					and is_equal_approx(life, 0.45), label + " forward splinter cone")
			elif kind == "wgas|lw_impact_glints":
				var intensity: float = mat.get_shader_parameter("intensity")
				_check(intensity > 0.0 and intensity < (2.0 if fx.reduce_flashing else FX.FLASH_I), label + " safe crack intensity")
				_check(is_equal_approx(life, 0.10), label + " short crack")
			elif kind == "wburst|cool":
				_check(is_equal_approx(life, 0.30) and float(mat.get_shader_parameter("opacity")) < 0.3, label + " thin wisp")
	_check(counts.get(row[2], 0) == rounds and counts.get("wgas|lw_impact_glints", 0) == rounds, label + " crack and splinters per round")
	_check(counts.get("wburst|cool", 0) == int(ship.faction == "chorus"), label + " only one Chorus wisp")
	fx.step(end + 0.6 - fx.now)
	_check(fx.pictures().live == 0 and fx._lev.is_empty(), label + " pictures and lights clear by 0.6 s")
	for i in 3:
		WEAP._flak(fx, look, START, -START.normalized(), Vector3.ZERO, fx.now, col, 1.0, 1.0, rhythm, 1.0, ship, true)
	_check(fx._lev.size() == 3, label + " three shots on target book three muzzle lights")
	fx.step(1.0)


func _pd(fx: FX, fitted: bool) -> void:
	var expected := RandomNumberGenerator.new()
	expected.state = fx.rng.state
	if fitted:
		expected.randf()
	WEAP.pd_flak(fx, START, Vector3.ZERO, fx.now, "meridian", fitted)
	_check(fx.rng.state == expected.state, "PD RNG fitted=%s" % fitted)
	fx.step(0.10)
	var kinds := []
	for node: MeshInstance3D in fx.find_children("*", "MeshInstance3D", true, false):
		if node.visible:
			kinds.append(node.get_meta("pic_key", ""))
	_check(kinds.count("wgas|lw_muzzle_pop") == 1 and kinds.count("wburst|cool") == 3, "PD pop and three puffs fitted=%s" % fitted)
	fx.step(0.7)


func _run() -> void:
	for mode: int in [0, 1, 2, 3]:
		var fx := FX.new()
		root.add_child(fx)
		fx.manual = true
		fx.setup({"quality": ["low", "high", "max", "high"][mode], "reduce_flashing": mode == 3, "director": false, "seed": 5000})
		for row: Array in CASES:
			_burst(fx, row, int(row[5]) - 1 if mode == 3 else int(row[4 + mode]))   # calm skips the muzzle ring
		_pd(fx, false)
		_pd(fx, true)
		fx.release()
		fx.free()
		await process_frame
	CACHES.clear_all()
	print("flak_airburst_check: ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)
