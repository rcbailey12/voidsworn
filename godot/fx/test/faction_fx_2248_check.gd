extends SceneTree
const RUPTURE := preload("res://fx/layers/rupture.gd")

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const PLUME := preload("res://fx/fx_damage_plume.gd")
const LOOK := preload("res://fx/faction_look.gd")
const SPECIAL := preload("res://fx/fx_special.gd")
const SH := preload("res://fx/fx_shaders.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const ROOT := preload("res://tools/ci/world_root.gd")
const A16_FIXTURE := "res://fx/test/fixtures/C19_51_unbaked.glb.gz"

# The cold face pigments on main at 061f6268. The seam's heat is a separate input.
const MAIN_CAP := {"eclipse": Vector3(0.16, 0.12, 0.21), "hullbreakers": Vector3(0.35, 0.105, 0.065)}
const LUMA := Vector3(0.2126, 0.7152, 0.0722)

var failures := 0
var world: Node3D
var fx: FX


func _init() -> void:
	GUARD.arm(self, "faction_fx_2248_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("  PASS " if ok else "  FAIL ") + message)
	if not ok:
		failures += 1


func _setup() -> void:
	world = Node3D.new()
	root.add_child(world)
	fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "death_story": "on", "shake": 0.0})
	fx.dstate["wreck_fate_force"] = "hulk"   # issue 4135: no battle here to anchor the hex, and this reads the late wreck


func _end() -> void:
	fx.release()
	world.free()


func _ship(faction: String, cls: String):
	var body := Node3D.new()
	world.add_child(body)
	var core := Marker3D.new()
	core.name = "hp_core"
	body.add_child(core)
	var part := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 4, 6)
	box.subdivide_width = 19
	box.subdivide_height = 3
	box.subdivide_depth = 5
	part.mesh = box
	part.material_override = StandardMaterial3D.new()
	body.add_child(part)
	fx.add_ship("T", body, {"faction": faction, "cls": cls, "meshes": [part], "shielded": false})
	var ship = fx.ship("T")
	ship.wounds_v2 = true
	return ship


func _rgb(col) -> Vector3:
	return Vector3(col.r, col.g, col.b) if col is Color else col


func _sprite_count(pool_name: String, kind: int, colour: Color) -> int:
	var pool: POOLS.Pool = fx.pools[pool_name]
	var found := 0
	for i in range(0, pool.pending.size(), POOLS.STRIDE * pool.vpp):
		var rgb := Vector3(pool.pending[i + 12], pool.pending[i + 13], pool.pending[i + 14])
		if int(pool.pending[i + 18]) == kind and rgb.is_equal_approx(_rgb(colour)):
			found += 1
	return found


func _check_split_vent() -> void:
	_setup()
	var ship = _ship("glasswrights", "Frigate")
	fx.reduce_flashing = true # No ignition to mask the opaque grey cone on main.
	fx.spr_kinds = {}
	DEATH._split_vent(fx, ship, ship.hull.c, Vector3.UP)
	_check(ship.has_meta("death_vent_style") and not fx.spr_kinds.has(SH.VENT_JET)
		and not fx.spr_kinds.has(27) and _sprite_count("spr", 16, ship.fac.damage_glow) == 0,
		"Glasswright split vent throws no soot jet and no loose glints, even with ignition refused (R546)")
	_end()


func _check_bay() -> void:
	_setup()
	var ship = _ship("glasswrights", "Carrier")
	fx.spr_kinds = {}
	SPECIAL.bay(fx, ship, Vector3.ZERO, Vector3.UP, Vector3.RIGHT, fx.now)
	_check(_sprite_count("spr", 16, ship.fac.damage_glow) == 2 and not fx.spr_kinds.has(27),
		"Glasswright bay releases stored-light glints from both rails instead of smoke")
	_end()


func _matches_wing(node: MeshInstance3D, ship) -> bool:
	if node == null or not node.material_override is ShaderMaterial:
		return false
	var mat := node.material_override as ShaderMaterial
	var glow := _rgb(RUPTURE.light_colour(ship.fac.interior))
	var sheath: Vector3
	var power := 0.65
	match ship.faction:
		"chorus":
			sheath = glow * 0.17
			power *= 0.42
		"meridian":
			sheath = glow * 0.18
			power *= 0.38
		"eclipse":
			sheath = glow * 0.095
			power *= 0.35
	return glow.is_equal_approx(mat.get_shader_parameter("colour_core")) \
		and sheath.is_equal_approx(mat.get_shader_parameter("colour_sheath")) \
		and is_equal_approx(power, mat.get_shader_parameter("core_power"))


func _check_hulk(faction: String) -> void:
	_setup()
	var ship = _ship(faction, "Cruiser")
	fx.death("T", "dark")
	fx.step(0.80)
	var vent := (fx.phys_root.find_child("fx_hulk_vent", true, false) as MeshInstance3D)
	var wrecks: Array = fx.dstate.wrecks
	_check(wrecks.size() == 1 and wrecks[0].lights.is_empty(), faction + " leaves an unlit hulk")
	# Issue 4579: Meridian warships break by electric arc discharge; DEATH.dsmoke gates the warship hulk vent to
	# zero even though LOOK.smoke("meridian") stays 0.25 for hits, breaches and strike-craft puffs.
	var share := DEATH.dsmoke(ship)
	_check(is_instance_valid(vent) == (share > 0.0), faction + " hulk vents only when its shared smoke amount is positive")
	if is_instance_valid(vent):
		var mat := vent.material_override as ShaderMaterial
		var length := maxf(ship.hull.L * 0.20, 0.12)
		var reach := length * sqrt(share)
		# Issue 4579 Neon R1: colour_core matches the ship's _plume_glow(), which only equals RUPTURE.light_colour
		# for Meridian and Eclipse under wounds_v2; Sunward and Hullbreakers fall back to fac.damage_glow.
		_check(mat != null and mat.get_shader_parameter("colour_sheath") == _rgb(LOOK.scorch(faction))
			and mat.get_shader_parameter("colour_core") == _rgb(ship._plume_glow())
			and is_zero_approx(float(mat.get_shader_parameter("core_power")))
			and is_equal_approx(float(mat.get_shader_parameter("density")), PLUME.HULK_DENSITY * share)
			and (mat.get_shader_parameter("dimensions") as Vector2).is_equal_approx(Vector2(reach * 0.43, reach)),
			faction + " hulk uses the shared wound-coloured gas and stays cold")
	_end()


func _check_wing(faction: String) -> void:
	_setup()
	var ship = _ship(faction, "Squadron")
	ship.sync(fx, {"hp": 49, "maxHp": 100})
	fx.step(0.20)
	_check(_matches_wing(ship._wing_smoke, ship), faction + " damaged wing keeps its own live sheath and core profile")
	_end()


func _check_api() -> void:
	var api := FileAccess.get_file_as_string("res://fx/API.md")
	_check(api.contains("`tint = Color.TRANSPARENT`") and api.contains("`fac.damage_glow`")
		and api.contains("`profile = Profile.BASE`") and api.contains("wounds, wings and hulks"),
		"FX API documents the optional plume tint, its fallback, its profile and the shared callers")


func _barge() -> Node3D:
	# Pass the installed C19_51 GLB after -- to exercise its painted export too.
	var args := OS.get_cmdline_user_args()
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var result: Error
	if args.is_empty():
		var bytes := FileAccess.get_file_as_bytes(A16_FIXTURE).decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
		if bytes.is_empty():
			return null
		result = doc.append_from_buffer(bytes, A16_FIXTURE.get_base_dir(), state)
	else:
		result = doc.append_from_file(args[0], state)
	if result != OK:
		return null
	var hull: Node3D = doc.generate_scene(state)
	if hull == null:
		return null
	var holder := ROOT.hold(world, hull)
	fx.add_ship("T", holder, {"faction": "hullbreakers", "cls": "Battle-barge", "code": "C19_51", "shielded": false})
	return holder


func _check_cap(faction: String) -> void:
	_setup()
	var is_barge := faction == "hullbreakers"
	if is_barge:
		var holder := _barge()
		if holder == null:
			_check(false, "C19_51 loads")
			_end()
			return
		var ship = fx.ship("T")
		_check(ship.hull.authored and ROOT.at_game_size(ship, ROOT.held_length(holder)),
			"C19_51 uses its authored hull at game size")
		# Let the real export finish cutting before starting the death clock, as the look bench does.
		DEATH.precompute(fx, ship, "blast", true)
		var deadline := Time.get_ticks_msec() + 120000
		while not DEATH.finish_precompute(fx, ship) and Time.get_ticks_msec() < deadline:
			await process_frame
			OS.delay_msec(1)
	else:
		_ship(faction, "Cruiser")
	fx.death("T", "blast")
	# Give the actual cut worker time to finish. Then look after the seam has cooled, not at a stand-alone material.
	var cap_count := 0
	var cold_count := 0
	var soot_count := 0
	var darkest_ratio := 1.0
	var brightest_ratio := 0.0
	var deadline := Time.get_ticks_msec() + 10000
	while not bool((fx.ship("T").get_meta("cut_job", {}) as Dictionary).get("built", false)) and fx.dstate.wrecks.is_empty() and Time.get_ticks_msec() < deadline:
		fx.step(1.0 / 60.0)
		await process_frame
		OS.delay_msec(1)
	for i in 18 * 60:   # a big hull's seam glows for up to 14 s from its release (issue 4135)
		fx.step(1.0 / 60.0)
		await process_frame
	for wreck in fx.dstate.wrecks:
		for piece: Node3D in wreck.nodes:
			for mesh: MeshInstance3D in piece.find_children("*", "MeshInstance3D", false, false):
				for i in mesh.mesh.get_surface_count():
					var mat := mesh.get_active_material(i) as ShaderMaterial
					if mat == null or mat.shader.code != DEATH.SLAG:
						continue
					cap_count += 1
					if is_zero_approx(mat.get_shader_parameter("heat")):
						cold_count += 1
					if mat.get_shader_parameter("cold_soot") == true:
						soot_count += 1
					var paint := (mat.get_shader_parameter("interior_cut") as Basis).z
					var ratio := paint.dot(LUMA) / (MAIN_CAP[faction] as Vector3).dot(LUMA)
					darkest_ratio = minf(darkest_ratio, ratio)
					brightest_ratio = maxf(brightest_ratio, ratio)
	_check(cap_count >= 2 and cold_count == cap_count and darkest_ratio > 0.0 and brightest_ratio <= 0.75,
		"%s cold cap pigment is darker than main on all %d released pieces (%.3f to %.3f of main)" %
		[faction, cap_count, darkest_ratio, brightest_ratio])
	_check(cap_count >= 2 and soot_count == (cap_count if is_barge else 0),
		"%s uses the expected cold cap finish (%d of %d active caps with matte soot)" %
		["C19_51" if is_barge else "Eclipse", soot_count, cap_count])
	_end()


func _run() -> void:
	_check_split_vent()
	_check_bay()
	# Issue 4579 Neon R1: include Sunward in the hulk loop so the positive shader-parameter branch
	# (colour_sheath, colour_core, density, dimensions) actually runs now that Meridian and Eclipse both
	# return share == 0.0. Wing smoke stays at Meridian + Eclipse because _matches_wing's sheath table is
	# defined for those two factions only (chorus wings are covered by _check_split_vent).
	for faction in ["sunward", "meridian", "eclipse"]:
		_check_hulk(faction)
	for faction in ["meridian", "eclipse"]:
		_check_wing(faction)
	_check_api()
	for faction in MAIN_CAP:
		await _check_cap(faction)
	FX.clear_static()
	print("FACTION_FX_2248 failures=", failures)
	quit(1 if failures else 0)
