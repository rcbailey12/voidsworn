extends SceneTree

const API := preload("res://rules/battle_api.gd")
const MapGen := preload("res://rules/map_gen.gd")
const Battle := preload("res://scenes/battle/battle.tscn")
const Rig := preload("res://render/camera_rig.gd")
const World := preload("res://world/world.gd")
const Look := preload("res://render/look.gd")
const Guard := preload("res://tools/ci/check_guard.gd")
const SEEDS := 102
var failures := 0


func _init() -> void:
	Guard.arm(self, "pt10_hollow_sun_5cab_check", 150.0)
	OS.set_environment("VS_WORLD_PREVIEW", "1")
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	if not ok:
		if failures < 18: printerr("FAIL ", label)
		failures += 1


func _scenario(sd: int, sector: int, arena: String) -> Dictionary:
	return {"seed": sd, "sector": sector, "admiral": "vex", "fleet": ["penitent", "harrow", "warden"],
		"fac": "meridian", "kind": "fight", "obj": "rout", "shape": "deadstar", "map": "open",
		"dep": "line", "arena": arena}


func _maps() -> void:
	var api := API.new()
	_check(api.load_rules() == "", "load rules")
	var r = api.R
	for arena in ["strip", "square", "round"]:
		var offsets := {}
		var before := failures
		for i in SEEDS:
			var cfg := _scenario(4100 + i, 2 + i % 2, arena)
			api.new_battle_scenario(cfg)
			var label := "%s seed %s" % [arena, cfg.seed]
			if r.B == null or r.B.map.id != "12" or r.B.map.arena != arena:
				_check(false, label + " missing requested well or arena")
				continue
			var m: Dictionary = r.B.map
			var p := MapGen._cell(m.deadstar)
			offsets[p] = true
			_check(MapGen._cloud_distance(p - MapGen.CENTER) == 2 and r.B.well == m.deadstar, label + " off-center gravity")
			var holes: Array = m.holes.filter(func(h): return h.kind == "deadstar")
			var valid: bool = holes.size() == 1 and holes[0].cells.size() == 19
			for d in MapGen._disk(2):
				var h := p + d
				valid = valid and [h.x, h.y] in holes[0].cells and r.SOLID.has(MapGen._key(r, h))
			for d in MapGen._disk(3):
				if MapGen._cloud_distance(d) == 3:
					valid = valid and r.onBoard(p.x + d.x, p.y + d.y)
			_check(valid, label + " exact hole surrounded by navigable hexes")
			for u in r.alive():
				_check(r.jt(u.get("isSq")) or r.hdist(u, m.deadstar) > r.WELL_PULL, label + " outside opening pull")
				for h in r.footOf(u):
					_check(r.hdist(h, m.deadstar) >= 5, label + " two clear rings around each deployed foot")
			_check(r.B.spawnCleared == 0 and MapGen.validate(r), label + " pads, sanctuaries and both capital routes")
			if i == 0:
				api.new_battle_scenario(cfg)
				_check(r.B.map.get("deadstar") == m.deadstar, label + " repeatable")
		_check(offsets.size() > 1, arena + " varies with seed")
		print(arena, " ", SEEDS, " seeds, ", offsets.size(), " positions, failures ", failures - before)


func _opening(b) -> void:
	var cam: Camera3D = b.cam
	var frame: Dictionary = b.hud.battle_frame(true)
	var size := root.get_visible_rect().size
	var bounds := Rect2(size * Vector2(0.16, 0.13), size * Vector2(0.64, 0.67)).intersection(frame.area)
	var clear := Rig.clear_regions(bounds, frame.covers)
	var c: Vector3 = b.world.well_position()
	var uv := (cam.unproject_position(c) - bounds.position) / bounds.size
	print("Opening ", uv, " radius ", b.cam.r, " at ", size)
	_check(b.opening and b.opening_framed and b._fits_open(b._opening_points(), clear), "opening keeps both fleets and objectives clear")
	_check(absf(absf(uv.x - 0.5) - 1.0 / 6.0) < 0.065, "well near a tactical third")
	var body: Dictionary = b.world._dead_star_body
	var radius := float(body.materials.disc.get_shader_parameter("r_out"))
	var fits := true
	for i in 48:
		var ray := Vector3.RIGHT.rotated(Vector3.UP, TAU * i / 48.0)
		fits = fits and cam.sees_clear(body.tilt.to_global(ray * radius), clear)
		fits = fits and cam.sees_clear(c + cam.basis * Vector3(ray.x, ray.z, 0) * body.core_r * 1.62, clear)
	_check(fits, "disc, photon ring and lensed arcs inside HUD margins")


func _battle(sector: int, star: bool) -> float:
	var b = Battle.instantiate()
	b.external = true
	b.tips_off = true
	b.args.merge({"quality": "high", "nofx": true})
	root.add_child(b)
	var cfg := _scenario(4110, sector, "round")
	if not star:
		cfg.shape = "open"
		cfg.noStar = true
	b.start_scenario(cfg)
	while b.warming or b.busy:
		await process_frame
	var w = b.world
	var sky: ShaderMaterial = w._sky_mat
	var enabled := float(sky.get_shader_parameter("hs_enabled"))
	print("Sector ", sector, " well ", star, " hs_enabled ", enabled, " core ", w.well_radius())
	_check(enabled == (0.0 if star and sector == 3 else 1.0), "sky twin / horizon progression")
	_check(w.has_player_sky() and int(sky.get_shader_parameter("hs_stage")) == sector, "live player sky retains the sector")
	var radius: float = w.well_radius()
	if star:
		var disc: OmniLight3D = w._disc_light
		var body: Dictionary = w._dead_star_body
		var mats: Dictionary = body.materials
		var local := sector == 2
		var well: Vector3 = w.well_position()
		_check(Vector3(well.x, 0.0, well.z).is_equal_approx(b.board.well_c), "art sits under the playable well")
		_check(disc.global_position.is_equal_approx(w.well_position()) and disc.light_energy > 0.0, "live well light")
		for light in [disc, b.get_node("LookDiscKey"), b.get_node("LookRim")]:
			var col: Color = light.light_color
			_check(col.b > col.r if local else col.r > col.b, "sector %d light %s" % [sector, light.name])
		for mat in [mats.disc, mats.disc_soft, mats.lens] + mats.haze:
			if mat == null: continue
			_check(mat.get_shader_parameter("remnant") == local, "sector %d plasma palette" % sector)
		if mats.lens != null:
			_check(mats.lens.get_shader_parameter("hull_floor") == -10.0, "lens excludes pixels at hull height")
			if local:
				var ring = mats.lens.get_shader_parameter("ring_col")
				_check(ring is Vector3 and ring.z > ring.x, "blue photon ring")
		var expected := 27.0 if local else 42.0
		_check(is_equal_approx(radius, expected) and is_equal_approx(body.core.mesh.radius, expected), "sector size versus legacy")
		_check(is_equal_approx(well.y, -40.35 if local else -56.1), "playable well depth")
		_check(body.tilt.rotation_degrees.is_equal_approx(Vector3(-12, 0, 6)), "playable disc tilt")
		_check(is_equal_approx(mats.disc.get_shader_parameter("r_out"), expected * 3.8), "disc scales with the core")
		_check(w.well_position().y + radius <= -10.0, "core stays below ring-three keels")
		for mesh in body.tilt.get_children():
			var edge := float(mesh.material_override.get_shader_parameter("r_out"))
			var basis: Basis = mesh.global_basis
			var top: float = mesh.global_position.y + edge * Vector2(basis.x.y, basis.z.y).length()
			_check(top <= -10.0, "disc and haze below ring-three keels")
		_opening(b)
	else:
		_check(radius == 0.0, "ordinary board has no local well")
	b.queue_free()
	await process_frame
	return radius


# The look bench and standalone probes build the world without a campaign sector.
func _direct_build(star: bool, stage: int, overrides: Dictionary) -> void:
	var rig := Node3D.new()
	root.add_child(rig)
	var key := DirectionalLight3D.new()
	var fill := DirectionalLight3D.new()
	rig.add_child(key)
	rig.add_child(fill)
	var env := Environment.new()
	Look.apply(env, key, fill)
	# Supply the fog light even on headless renderers without volumetric fog.
	var fog := DirectionalLight3D.new()
	fog.name = "LookFogKey"
	rig.add_child(fog)
	var w := World.new()
	rig.add_child(w)
	var hw := func(q: int, r: int) -> Vector3: return Vector3(q * 17.32 + r * 8.66, 0, r * 15)
	var opts := {"hex_world": hw, "environment": env, "key_light": key, "seed": 7}
	opts.merge(overrides)
	var map := {"deadstar": {"q": 1, "r": 0}} if star else {}
	await w.build({"map": map}, opts)
	var sky: ShaderMaterial = w._sky_mat
	var enabled := float(sky.get_shader_parameter("hs_enabled"))
	var label := "direct build %s well %s" % [overrides, star]
	print(label, " sky stage ", sky.get_shader_parameter("hs_stage"), " hs_enabled ", enabled, " core ", w.well_radius())
	_check(w.has_player_sky() and sky.get_shader_parameter("hs_stage") == stage, label + " sky stage")
	_check(enabled == (0.0 if star and stage == 3 else 1.0), label + " horizon")
	var kind := w._rock_kind
	var rocks := {"rock": w._mat(kind), "hero rock": w._hero_mat(kind)}
	for role in rocks:
		var mat: ShaderMaterial = rocks[role]
		var rock_label := "%s %s" % [label, role]
		var strength = mat.get_shader_parameter("rim_k")
		# Headless builds can return null for unset uniforms. Check the shader default too.
		if not star:
			_check(strength in [null, 0.0] and mat.shader.code.contains("uniform float rim_k = 0.0;"),
				rock_label + " well rim off")
			continue
		var pos = mat.get_shader_parameter("rim_pos")
		_check(pos is Vector3 and pos.is_equal_approx(w.well_position()), rock_label + " rim position")
		_check(strength is float and is_equal_approx(strength, 1.6), rock_label + " rim strength")
		var rim = mat.get_shader_parameter("rim_col")
		if stage == 2:
			var blue := World.REMNANT_LIGHT
			_check(rim is Vector3 and rim.is_equal_approx(Vector3(blue.r, blue.g, blue.b))
				and rim == sky.get_shader_parameter("refl_well_col"), rock_label + " remnant rim matches reflection")
		else:
			_check(rim in [null, Vector3(1.0, 0.6, 0.3)]
				and mat.shader.code.contains("uniform vec3 rim_col = vec3(1.0, 0.6, 0.3);"),
				rock_label + " amber rim default")
	if star:
		var cool := stage == 2
		_check(is_equal_approx(w.well_radius(), 27.0 if cool else 42.0), label + " core radius")
		_check(w._dead_star_body.materials.disc.get_shader_parameter("remnant") == cool, label + " disc palette")
		for light in [w._disc_light, rig.get_node("LookDiscKey"), rig.get_node("LookRim"),
				rig.get_node("LookRimSoft"), rig.get_node("LookFront"), fog]:
			var col: Color = light.light_color
			_check(col.b > col.r if cool else col.r > col.b, label + " light " + str(light.name))
		var reflection: Vector3 = sky.get_shader_parameter("refl_well_col")
		_check(reflection.z > reflection.x if cool else reflection.x > reflection.z, label + " reflection")
		if cool:
			w._disc_light = null
			w._landmark_light(map, hw, true, opts.seed, true)
			_check(fog.light_color.is_equal_approx(World.REMNANT_LIGHT), label + " fog without disc light")
	else:
		_check(w.well_radius() == 0.0, label + " no well")
	rig.queue_free()
	await process_frame


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	await _direct_build(true, 3, {})
	await _direct_build(true, 2, {"sky_stage": 2})
	await _direct_build(false, 1, {})
	var sun := await _battle(3, true)
	var remnant := await _battle(2, true)
	_check(sun > remnant, "the Hollow Sun dwarfs the local remnant")
	await _battle(3, false)
	_maps()
	print("PT10 Hollow Sun 5CAB failures ", failures)
	quit(int(failures > 0))
