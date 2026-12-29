extends SceneTree
# Refs #5000. Exercise the real round scatter, muzzle layer, lights and pooled pictures.
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const HULL := preload("res://fx/fx_hull.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const DEBRIS := preload("res://fx/layers/debris.gd")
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
var high_power := {}


# Both mounts fire across a rolled deck. A pop displaced along the target line still clips the deck.
class PDHull extends HULL:
	var fitted := false

	func uses_fitted_weapon(_slot: int, _weapon: String) -> bool:
		return fitted

	func guns(_slot: int, _weapon: String, _target: Vector3, _n: int, _bow := false, _exact := false) -> Array:
		return [{"p": Vector3.ZERO, "n": Vector3.RIGHT, "tur": 0, "arrive": turret_clock}]

	func turret_release(_k: int, _last: float) -> void:
		pass


func _init() -> void:
	GUARD.arm(self, "flak_airburst_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		print("FAIL ", message)


func _warm(fx: FX) -> void:
	var factions := FX.LW_BOOK.FACTION_LOOKS.keys()
	FX.ATLAS_STOCK.set_active_factions(factions)
	# Exercise loadout-scoped warmup, including both Eclipse mounts.
	var guns := []
	for row: Array in CASES:
		guns.append([row[0], "flak", row[1] if row[1] in ["spores", "gsentry"] else "flak"])
	FX.LW_BOOK.warm_request(fx, [], guns)
	FX.LW_BOOK.warm_collect(fx)
	var maps := DEBRIS.motes_paths_for(factions)
	for path: String in maps:
		FX.ATLAS_STOCK.fetch(path, maps[path])
	FX.PILOT.bindings(FX.PILOT.HIT, "sparks")
	for kind: String in ["flash", "cool"]:
		WEAP._weapon_burst_material(fx, kind)


func _burst(fx: FX, row: Array, draws: int) -> void:
	var ship := FX.SHIP.new()
	ship.faction = row[0]
	var look: String = row[1]
	var route := "%s/%s" % [ship.faction, look]
	var rounds: int = row[3]
	var label := "%s %s %s calm=%s" % [ship.faction, look, fx.quality, fx.reduce_flashing]
	var col := WEAP.FLOOK.weapon(ship.faction)
	var rhythm := RandomNumberGenerator.new()
	rhythm.seed = 5
	var old_widths: Array[float] = []
	var widths: Array[float] = []
	var powers: Array[float] = []
	WEAP.note_force(fx, WEAP.WW.fire(look if look in ["spores", "gsentry"] else "flak"))
	for pulse: Dictionary in WEAP._volley_pattern(rhythm, rounds):
		old_widths.append(1.7 * FX.LW_BOOK.size(fx) * float(pulse["size"]) * fx.unit)
	rhythm.seed = 5
	var expected := RandomNumberGenerator.new()
	expected.state = fx.rng.state
	for i in rounds * draws:
		expected.randf()
	var end := WEAP._flak(fx, look, START, -START.normalized(), Vector3.ZERO, fx.now, col, 1.0, 1.0, rhythm, 1.0, ship)
	_check(fx.rng.state == expected.state, label + " keeps main's RNG state")
	var pool: FRAGMENTS.Pool = fx.pools["plate"]
	_check(pool.particles.size() == (3 * rounds if ship.faction == "sunward" else 0), label + " only Sunward adds solid chips")
	for chip: PackedFloat32Array in pool.particles:
		var axis := START.direction_to(Vector3(chip[4], chip[5], chip[6]))
		var velocity := Vector3(chip[8], chip[9], chip[10])
		_check(chip[0] >= 0.95 and chip[1] > 0.45 and chip[2] < 0.2 and chip[3] > 0.8
			and chip[16] >= 0.32 and absf(chip[15]) >= 8.0 and velocity.normalized().dot(axis) > 0.75,
			label + " hot brass chips spin forward")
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
				var tint: Vector3 = mat.get_shader_parameter("weapon_tint")
				widths.append(float(mat.get_shader_parameter("extent")))
				powers.append(intensity)
				_check(float(mat.get_shader_parameter("min_pixels")) >= 72.0 and tint[tint.min_axis_index()] >= 0.86,
					label + " battle zoom keeps a white core")
				_check(intensity >= (1.39 if fx.reduce_flashing else 2.79) and intensity <= (1.9 if fx.reduce_flashing else 3.8)
					and intensity < FX.FLASH_I, label + " bright crack below flash threshold")
				_check(is_equal_approx(life, 0.10), label + " short crack")
			elif kind == "wburst|cool":
				_check(is_equal_approx(life, 0.30) and float(mat.get_shader_parameter("opacity")) < 0.3, label + " thin wisp")
	_check(counts.get(row[2], 0) == rounds and counts.get("wgas|lw_impact_glints", 0) == rounds, label + " crack and splinters per round")
	widths.sort()
	old_widths.sort()
	powers.sort()
	var full: Array = high_power.get(route, [])
	for i in mini(rounds, widths.size()):
		_check(widths[i] >= 4.0 * old_widths[i] and widths[i] <= 5.0 * old_widths[i], label + " close crack width")
		if fx.reduce_flashing:
			_check(i < full.size() and is_equal_approx(powers[i] * 2.0, full[i]), label + " exact half power")
	if fx.quality == "high" and not fx.reduce_flashing:
		high_power[route] = powers
	_check(counts.get("wburst|cool", 0) == int(ship.faction == "chorus"), label + " only one Chorus wisp")
	fx.step(end + 0.6 - fx.now)
	_check(fx.pictures().live == 0 and fx._lev.is_empty() and pool.particles.is_empty(), label + " pictures, chips and lights clear by 0.6 s")
	for i in 3:
		WEAP._flak(fx, look, START, -START.normalized(), Vector3.ZERO, fx.now, col, 1.0, 1.0, rhythm, 1.0, ship, true)
	_check(fx._lev.size() == 3, label + " three shots on target book three muzzle lights")
	fx.step(1.0)


func _pd(fx: FX, fitted: bool, faction: String, depth: float) -> void:
	var label := "%s PD fitted=%s cam%d" % [faction, fitted, depth]
	var defender := FX.SHIP.new()
	var hull := PDHull.new()
	hull.fitted = fitted
	hull.tm = TriangleMesh.new()
	hull.sp.append(Vector3.ZERO)
	hull.sn.append(Vector3.RIGHT)
	defender.hull = hull
	defender.faction = faction
	defender.root = Node3D.new()
	fx.add_child(defender.root)
	defender.root.position = START
	defender.root.rotation.z = 1.2 if fitted else 0.8
	var normal := defender.dir_world(Vector3.RIGHT)
	fx.camera.position = START + Vector3.BACK * depth
	var expected := RandomNumberGenerator.new()
	expected.state = fx.rng.state
	if fitted:
		expected.randf()
	WEAP.pd_defender_cue(fx, defender, START + Vector3.FORWARD * 35.0)
	_check(fx.rng.state == expected.state, label + " keeps PD RNG")
	fx.step(0.10)
	var kinds := []
	for node: MeshInstance3D in fx.find_children("*", "MeshInstance3D", true, false):
		if node.visible:
			kinds.append(node.get_meta("pic_key", ""))
			if kinds.back() == "wgas|lw_muzzle_pop":
				var mat := node.material_override as ShaderMaterial
				var tint: Vector3 = mat.get_shader_parameter("weapon_tint")
				var intensity: float = mat.get_shader_parameter("intensity")
				var offset := node.global_position - START
				var width := maxf(float(mat.get_shader_parameter("extent")),
					float(mat.get_shader_parameter("min_pixels")) * depth * tan(PI / 8.0) / 540.0)
				_check(width >= 0.59 and offset.dot(normal) > width * 0.50 + 0.06 and offset.length() < width * 0.75
					and offset.normalized().dot(normal) > 0.999,
					label + " full pop clears the rolled deck and stays at the gun")
				_check(tint.z >= 0.95 and tint.y > 0.25 and tint.y < 0.5 and tint.x < 0.12
					and is_equal_approx(intensity, 0.9 if fx.reduce_flashing else 1.8), label + " cold blue-white pop")
	_check(kinds.count("wgas|lw_muzzle_pop") == 1 and kinds.count("wburst|cool") == 3, label + " one pop and three puffs")
	fx.step(0.7)
	defender.root.free()


func _run() -> void:
	for mode: int in [0, 1, 2, 3]:
		var fx := FX.new()
		root.add_child(fx)
		fx.manual = true
		fx.setup({"quality": ["low", "high", "max", "high"][mode], "reduce_flashing": mode == 3, "director": false, "seed": 5000})
		_warm(fx)
		var layers: Dictionary = fx.dstate["weapon_atlases"].duplicate()
		var bursts: Dictionary = fx.dstate["death_atlases"].duplicate()
		var loads := FX.ATLAS_STOCK.blocking()
		for row: Array in CASES:
			_burst(fx, row, int(row[5]) - 1 if mode == 3 else int(row[4 + mode]))   # calm skips the muzzle ring
		fx.camera = Camera3D.new()
		fx.add_child(fx.camera)
		fx.camera.fov = 45.0
		for faction: String in FX.LW_BOOK.FACTION_LOOKS:
			for depth: float in [26.0, 170.0]:
				_pd(fx, false, faction, depth)
				_pd(fx, true, faction, depth)
		_check(layers == fx.dstate["weapon_atlases"] and bursts == fx.dstate["death_atlases"]
			and loads == FX.ATLAS_STOCK.blocking() and not fx.dstate.has("lw_missing"), "zero uncached flak and PD atlas loads")
		fx.release()
		fx.free()
		await process_frame
	CACHES.clear_all()
	print("flak_airburst_check: ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)
