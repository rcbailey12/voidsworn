extends RefCounted

const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const LOOK := preload("res://render/look.gd")
const SH := preload("res://fx/fx_shaders.gd")
const MAPS := {"sunward_death": ["flash", "core", "smoke", "sparks", "scorch"],
	"glasswright_death": ["flash", "core", "sparks"], "sunward_heavy_hit": ["flash", "core", "scorch"]}
const SUNWARD_PLATES := 12
const CHANNELS := {"atlas": "color", "motion": "flow", "thickness": "thickness"}
const LUMA := Vector3(0.2126, 0.7152, 0.0722)

var fails := 0
var hit_contact := Vector3.INF  # Hull-local point from the volley, independent of the effects it spawns.
var _fault := false
var _hit_origins := {}
var _max_hit_distance := 0.0


func _check(ok: bool, label: String) -> void:
	if not ok:
		print("  FAIL pilot " + label)
		fails += 1


# The headless look bench uses this on the real V16_37 capture row. A ray through
# the projected point must touch a hull triangle, not just its box or convex outline.
func _inside_silhouette(cam: Camera3D, ship, p: Vector3) -> bool:
	if cam.is_position_behind(p): return false
	var screen := cam.unproject_position(p)
	var inv: Transform3D = ship.xf().affine_inverse()
	var origin := inv * cam.project_ray_origin(screen)
	var axis := (inv.basis * cam.project_ray_normal(screen)).normalized()
	return not ship.hull.ray(origin, axis).is_empty()


func _near_hit_contact(ship, local: Vector3) -> bool:
	# Allow movement within one bench tick and a small normal lift, not an offset at ship scale.
	return local.distance_to(hit_contact) <= float(ship.hull.L) * 0.01


func _sample_origin(cam: Camera3D, ship, kind: String, key, p: Vector3, follow := false) -> void:
	if not _hit_origins.has(kind): _hit_origins[kind] = {}
	var seen: Dictionary = _hit_origins[kind]
	if seen.has(key) and (not follow or not seen[key]): return
	var inside := _inside_silhouette(cam, ship, p)
	var local: Vector3 = ship.xf().affine_inverse() * p
	var attached := _near_hit_contact(ship, local)
	_max_hit_distance = maxf(_max_hit_distance, local.distance_to(hit_contact))
	seen[key] = inside and attached
	_check(inside, "%s origin %s projects outside V16_37 at camera %d" % [kind, p, int(cam.r)])
	_check(attached, "%s origin is %.4f hull units from the contact at camera %d" %
		[kind, local.distance_to(hit_contact), int(cam.r)])


func sample_hit_origins(cam: Camera3D, fx: FX, ship) -> void:
	for pic in ship._dmg_root.get_children():
		if not pic is MeshInstance3D or not pic.has_meta("pilot_kind") or pic.is_queued_for_deletion(): continue
		var layer := str(pic.get_meta("fx_picture_kind"))
		if layer not in ["flash", "core"]: continue
		_sample_origin(cam, ship, layer, pic.get_instance_id(), pic.global_position, true)
	for pic in fx.get_children():
		if not pic is MeshInstance3D or pic.get_meta("metal_hit_ejecta", "") != "droplets" or not pic.visible: continue
		_sample_origin(cam, ship, "droplets", Vector2i(pic.get_instance_id(), pic.get_meta("pic_gen")), pic.global_position)
	for row in fx.pools["plate"].particles:
		# POOLS.pack stores tint/heat first, then birth position and time (a0).
		_sample_origin(cam, ship, "plate", Vector2(row[7], row[17]), Vector3(row[4], row[5], row[6]))


func finish_hit_origins(cam: Camera3D, ship) -> bool:
	_check(not _inside_silhouette(cam, ship, ship.to_world(ship.hull.c) + cam.global_basis.x * ship.hull.L * 2.0),
		"off-hull control fails the silhouette check")
	var contact_world: Vector3 = ship.to_world(hit_contact)
	var screen := cam.unproject_position(contact_world)
	var along_ray := contact_world + cam.project_ray_normal(screen) * float(ship.hull.L) * 0.25
	_check(cam.unproject_position(along_ray).distance_to(screen) < 0.05 and _inside_silhouette(cam, ship, along_ray),
		"along-ray control still passes the silhouette check at the same pixel")
	_check(not _near_hit_contact(ship, ship.xf().affine_inverse() * along_ray),
		"along-ray control fails the hull-local contact check")
	for kind in ["flash", "core", "droplets", "plate"]:
		var n: int = _hit_origins.get(kind, {}).size()
		var minimum: int = {"flash": 2, "core": 1, "droplets": 2, "plate": 2}[kind]
		_check(n >= minimum, "camera %d saw only %d %s origins, expected at least %d" % [int(cam.r), n, kind, minimum])
	var plate_times: Array = _hit_origins.get("plate", {}).keys().map(func(key: Vector2): return key.x)
	if plate_times.size() >= 2:
		_check(plate_times.max() - plate_times.min() > 0.10, "camera %d checked plate births from both hit beats" % int(cam.r))
	print("PILOT_HIT_CONTACT %s %s camera %d: %d flashes, %d cores, %d droplets, %d plates, max error %.4f hull units" %
		["PASS" if fails == 0 else "FAIL", ship.hull.code, int(cam.r), _hit_origins.get("flash", {}).size(),
			_hit_origins.get("core", {}).size(), _hit_origins.get("droplets", {}).size(), _hit_origins.get("plate", {}).size(), _max_hit_distance])
	return fails == 0


func _ship(world: Node3D, fx: FX, code: String, faction: String, paint: Material = null, pose := Transform3D.IDENTITY):
	var ship := Node3D.new()
	world.add_child(ship)
	var hull := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(12, 3, 4)
	mesh.subdivide_width = 14
	mesh.material = paint
	hull.mesh = mesh
	hull.transform = pose
	ship.add_child(hull)
	var core := Marker3D.new()
	core.name = "hp_core"
	ship.add_child(core)
	fx.add_ship(code, ship, {"cls": "Cruiser", "faction": faction, "size": 1.0, "meshes": [hull], "cut_on_arrival": false})
	return fx.ship(code)


func _drawn(root: Node, field: String) -> Dictionary:
	var found := {}
	for child in root.get_children():
		if child.has_meta(field) and child is Node3D and child.is_visible_in_tree():
			var key: String = child.get_meta(field)
			_check(not found.has(key), "duplicate " + key)
			found[key] = child
		found.merge(_drawn(child, field), true)
	return found


func _mesh(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D:
		return node
	for child in node.get_children():
		var result := _mesh(child)
		if result != null:
			return result
	return null


func _bound_maps(world: Node3D, key: String) -> void:
	var live := _drawn(world, "pilot_kind")
	_check(live.size() == MAPS[key].size(), "%s drew exactly its authored layers" % key)
	for layer in MAPS[key]:
		var kind := "lw_%s_%s" % [layer, key]
		var node := live.get(kind) as MeshInstance3D
		var m := node.material_override as ShaderMaterial if node != null else null
		_check(m != null and node.mesh != null and m.shader != null, kind + " has a drawn quad and shader")
		if m == null or m.shader == null:
			continue
		_check(m.get_shader_parameter("pilot_death_scorch") == (key == PILOT.SUNWARD and layer == "scorch"),
			kind + " keeps the death-only scorch tint off every other layer")
		var uniforms := m.shader.get_shader_uniform_list()
		_check(uniforms.any(func(u): return str(u["name"]) == "pilot_origin"), kind + " shader compiled")
		if _fault and key == PILOT.SUNWARD and layer == "core":
			m.set_shader_parameter("motion", null)
		for uniform in CHANNELS:
			var tex := m.get_shader_parameter(uniform) as Texture2D
			var path := PILOT.DIR + "%s/%s_%s.png" % [kind, kind, CHANNELS[uniform]]
			_check(tex != null and tex.resource_path == path, kind + " unbound or wrong " + uniform)


func _death(root: Node, key: String, code: String, faction: String) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0})
	fx.now = 5.0
	var s = _ship(world, fx, code, faction)
	var p := Vector3(0.0, 1.5, 0.0)
	var frame: Transform3D = s.xf()
	# Exercise the exact Board hook after booking, with the same stock picture type.
	var stock: MeshInstance3D = DEATH.flipbook(fx, p, Vector3.UP, 3.0, "flash", 0.22, Vector3.ZERO, 1.8, "cruiser", s,
		false, true, frame)
	var m := stock.material_override as ShaderMaterial
	m.set_shader_parameter("min_pixels", 30.0)
	m.set_shader_parameter("size_divisor", 1.0)
	m.set_shader_parameter("soft_flash", 0.0)
	LAYERS.mod("flash").death_core(fx, stock, p, 30.0, 1.0, false, Color.WHITE, s)
	_check(not stock.visible, key + " replaces booked stock flash")
	LAYERS.mod("core").big_core(fx, s, p, frame, "cruiser", Vector3.RIGHT, s._dmg_root)
	LAYERS.mod("sparks").core_sparks(fx, s, p, false, "big", Vector3.RIGHT, Vector3.FORWARD)
	DEATH._pilot_death_lip(fx, s, s._dmg_root, p, Vector3.UP, frame)
	LAYERS.mod("debris").death_cloud(fx, DEATH, s, p, Vector3.RIGHT, Vector3.ZERO, false)
	fx.step(0.15)
	_bound_maps(world, key)
	if key == PILOT.SUNWARD:
		var live := _drawn(world, "pilot_kind")
		for layer in ["core", "smoke"]:
			var plume := live.get("lw_%s_%s" % [layer, key]) as MeshInstance3D
			if plume == null: continue
			var gas := plume.material_override as ShaderMaterial
			var shape: Vector2 = gas.get_shader_parameter("pic_shape")
			_check(plume.get_parent() == s._dmg_root and gas.get_shader_parameter("pilot_attached") and shape.y < 0.5
				and float(gas.get_shader_parameter("lifetime")) < 0.5, "Sunward " + layer + " stays small and rides the torn face")
		DEATH._blast(fx, s, p, Vector3.UP, 100.0, Color.WHITE, frame)
		fx.step(0.25)
		_check(not is_instance_valid(fx.get_node_or_null("fx_beat_impact")), "Sunward chain blast leaves no broad haze card")
	var pieces := _drawn(world, "pilot_piece")
	if key == PILOT.GLASS:
		_check(pieces.is_empty() and fx.dstate["debris"].is_empty(), "Glasswright makes no whole-hull debris outside its actual break")
		# Artoo on PR 2826: a cold or empty cut still throws the one fallback shard, never light and smoke alone.
		_check(DEATH._glass_shard_death(s), "Glasswright pilot takes the glass shard route")
		DEATH._spawn_ship_debris(fx, s, p, Vector3.RIGHT, 1, 0.3, 0.0)
		_check(fx.dstate["debris"].is_empty(), "Glasswright plate call with a cut throws nothing generic")
		DEATH._spawn_ship_debris(fx, s, p, Vector3.RIGHT, 1, 0.3, 0.0, true)
		_check(not fx.dstate["debris"].is_empty(), "Glasswright empty-cut fallback still throws one physical shard")
		world.free()
		return
	_check(pieces.size() == SUNWARD_PLATES, key + " drew every authored piece")
	var mean := Vector3.ZERO
	var old_mean := Vector3.ZERO
	var measured := 0
	for spec in PILOT.event(key)["pieces"]:
		var path: String = spec["path"]
		var live: Node3D = pieces.get(path)
		var packed := load(PILOT.DIR + path) as PackedScene
		var reference := packed.instantiate() if packed != null else null
		var expected := _mesh(reference) if reference != null else null
		var actual := _mesh(live) if live != null else null
		var valid := expected != null and actual != null and actual.mesh == expected.mesh \
			and actual.mesh.get_surface_count() == 2 and actual.get_active_material(0) != null \
			and actual.get_active_material(1) != null
		_check(valid, path + " binds its authored mesh, skin and rim")
		if valid:
			var edge := actual.get_active_material(1) as ShaderMaterial
			_check(edge != null and edge.get_shader_parameter("cut_edge") == true, path + " uses a separate cut finish")
			if edge != null:
				var cool: float = edge.get_shader_parameter("cool_seconds")
				_check(is_equal_approx(cool, 3.0), path + " uses the short heat clock")
				_check(edge.get_shader_parameter("born") == 5.0 and edge.shader.code.contains("life * life"),
					path + " takes heat from the effect clock and reaches zero")
			if edge != null:
				var pigment: Vector3 = edge.get_shader_parameter("pigment")
				_check(pigment.dot(LUMA) < 0.045 and edge.get_shader_parameter("rough") >= 0.78,
					path + " has dark, matte cut metal")
				_check(actual.get_active_material(0) == expected.get_active_material(0), path + " keeps its hull skin")
				mean += pigment
				old_mean += _linear_pigment(expected.get_active_material(1))
				measured += 1
		if reference != null:
			reference.free()
	_check(measured == SUNWARD_PLATES, key + " measured every authored material")
	if measured > 0:
		mean /= measured
		old_mean /= measured
		print("PILOT_FINISH Sunward cut linear luma %.3f -> %.3f, ember to zero at 3.0 s" %
			[old_mean.dot(LUMA), mean.dot(LUMA)])
	world.free()


func _linear_pigment(mat: Material) -> Vector3:
	if mat is BaseMaterial3D:
		var c: Color = mat.albedo_color.srgb_to_linear()
		return Vector3(c.r, c.g, c.b)
	return Vector3.ZERO


func _cut_finishes() -> void:
	var metal := DEATH._slag_material({"faction": "voidsworn"})
	var glass := DEATH._slag_material({"faction": "ithar", "cap_kind": DEATH.CAP_GLASS})
	var other := DEATH._slag_material({"faction": "corsair"})
	_check(metal.get_shader_parameter("sunward_cut") == true and other.get_shader_parameter("sunward_cut") != true,
		"shared Sunward cut finish does not touch the other metals")
	var pigment: Vector3 = metal.get_shader_parameter("sun_cut_pigment")
	_check(pigment.dot(LUMA) < 0.045 and DEATH.SEAM_COOL == 3.0, "live Sunward wreck cut is dark and cools in 3 s")
	var seam: Vector3 = glass.get_shader_parameter("glass_seam")
	var fraction: float = glass.get_shader_parameter("glass_glint_fraction")
	_check(seam.dot(LUMA) < 0.18 and is_equal_approx(fraction * DEATH.SEAM_COOL, 0.40),
		"live Glasswright wreck cut is dark glass with a sub-half-second catch")
	_check(not glass.shader.code.contains("hint_screen_texture") and not glass.shader.code.contains("ALPHA =")
		and glass.shader.code.contains("slag_band.x >= 0.68"),
		"Glasswright backing is opaque and matte, without screen projection")
	var outline := PackedVector3Array([Vector3(0, -2, -3), Vector3(0, 2, -3), Vector3(0, 2, 3), Vector3(0, -2, 3)])
	var bounds := AABB(Vector3(0, -2, -3), Vector3(7, 4, 6))
	var cap := {"v": PackedVector3Array(), "n": PackedVector3Array(), "c": PackedColorArray()}
	DEATH._cap_outline(cap, outline, bounds, 0.0001, {"cap_kind": DEATH.CAP_GLASS, "surfs": [], "cap_loops": 0})
	var depth := {}
	for i in cap.c.size():
		var role: Color = cap.c[i]
		var vertex: Vector3 = cap.v[i]
		depth[role] = maxf(depth.get(role, 0.0), vertex.x)
	_check(depth.get(DEATH.CAP_DECK, 0.0) > 0.2 and depth.get(DEATH.CAP_RIB, 0.0) > 0.2
		and depth.get(DEATH.CAP_WALL, 0.0) > depth.get(DEATH.CAP_DECK, 0.0),
		"legacy Glasswright cut builds recessed decks and frames in front of a deeper wall")


func _fallback_finishes(root: Node) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0})
	var pool = fx.pools["plate"]
	for spec in [["voidsworn", -3.0], ["ithar", 0.0], ["corsair", 0.0]]:
		var faction: String = spec[0]
		var s = _ship(world, fx, "fallback_" + faction, faction)
		var before: int = pool.particles.size()
		var plates: int = fx.dstate["debris"].size()
		LAYERS.mod("debris").death_cloud(fx, DEATH, s, Vector3(0, 1.5, 0), Vector3.RIGHT, Vector3.ZERO, false)
		if faction == "ithar":
			_check(pool.particles.size() == before and fx.dstate["debris"].size() == plates, "Glasswright never adds a generic shard cloud")
			continue
		_check(pool.particles.size() > before, faction + " non-pilot death emits shared fragments")
		for row in pool.particles.slice(before):
			_check(is_equal_approx(row[-1], spec[1]), faction + " fragment carries only its own death finish")
	world.free()


func _hit(root: Node, mode: String, hd: Dictionary, faction: String, expected: bool, look := "macro") -> void:
	OS.set_environment("VS_LAYER_SPLIT", mode)
	LAYERS.reset()
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "reduce_flashing": true})
	fx.now = 5.0
	var s = _ship(world, fx, "hit_fixture", faction)
	var p := Vector3(0.0, 1.5, 0.0)
	var stock: int = fx.pools["stk"].emitted
	var ribbons: int = fx.pools["rib"].emitted
	var curved: int = fx.pools["lsp"].emitted if fx.pools.has("lsp") else 0
	WEAP._impact(fx, look, 3, s, {"p": p, "n": Vector3.UP}, fx.now + 0.05, Color.WHITE, Vector3.DOWN, hd, 1.0, 0.15)
	_check(_drawn(world, "pilot_kind").is_empty(), "hit waits for its own contact time")
	fx.step(0.075)
	for row in fx.pools["plate"].particles:
		_check(is_zero_approx(row[-1]), "hits never use a death finish")
	if expected:
		_bound_maps(world, PILOT.HIT)
	else:
		_check(_drawn(world, "pilot_kind").is_empty(), "no pilot on %s %s %s" % [mode, faction, hd])
	if WEAP._metal_hit(faction):
		var kinds := []
		for child in fx.get_children():
			if child.has_meta("metal_hit_ejecta"):
				kinds.append(child.get_meta("metal_hit_ejecta"))
				var m := (child as MeshInstance3D).material_override as ShaderMaterial
				var vapour: bool = child.get_meta("metal_hit_ejecta") == "vapour"
				var maps := PILOT.bindings(PILOT.HIT, "smoke" if vapour else "sparks")
				_check(not maps.is_empty(), "metal ejecta has its authored maps")
				for uniform in CHANNELS:
					_check(m.get_shader_parameter(uniform) == maps.get(uniform), "metal ejecta binds its own baked " + uniform)
				_check(m.get_shader_parameter("metal_hit_vapour") == vapour, "only the gas layer uses the hot-to-grey finish")
		var label := "%s %s %s" % [mode, faction, look]
		_check("droplets" in kinds, label + " throws authored droplets")
		if look in ["macro", "plasma"] and hd.get("hull", 0.0) >= 25.0:
			_check("vapour" in kinds, label + " has a hot-to-grey gas pass")
			_check(not fx.pools["plate"].particles.is_empty(), label + " throws metal flakes")
		for i in 36: fx.step(0.025)
		_check(fx.pools["stk"].emitted == stock, label + " no analytic line sparks, including the delayed crit")
		_check(fx.pools["rib"].emitted == ribbons, label + " no line ribbons in physical or plasma ejecta")
		_check((fx.pools["lsp"].emitted if fx.pools.has("lsp") else 0) == curved, label + " no curved spark strips")
		for rec in fx.dstate.get("impact_layer_log", []):
			_check(not str(rec[0]).contains("threads") and rec[0] != "lw_impact_gauss_jet", label + " no baked line sparks")
	world.free()


func _missing_hit_droplets(root: Node) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0})
	fx.spr_kinds = {}
	var row: Dictionary = PILOT.event(PILOT.HIT)["maps"]["sparks"]
	var original := row.duplicate()
	for key in ["pixels", "kind"]:
		row[key] = original.pixels + 1 if key == "pixels" else original.kind + "_missing"
		_check(PILOT.bindings(PILOT.HIT, "sparks").is_empty(), "rejects the broken droplet atlas " + key)
		var streaks: int = fx.pools["stk"].emitted
		var ribbons: int = fx.pools["rib"].emitted
		var points := int(fx.spr_kinds.get(SH.TICK_EMBER, 0))
		WEAP._metal_motes(fx, Vector3.ZERO, Vector3.UP, Vector3.UP, 0.0, 1.0, 6, 24.0, "shell", 7)
		_check(int(fx.spr_kinds.get(SH.TICK_EMBER, 0)) == points + 6, "broken droplet atlas falls back to six cooling points")
		_check(fx.pools["stk"].emitted == streaks and fx.pools["rib"].emitted == ribbons,
			"fallback never draws streaks or ribbons")
		row[key] = original[key]
	_check(fx.dstate.has("metal_motes_atlas_warned"), "bad droplet atlas logs a warning")
	world.free()


func _default_atlas_fallback(root: Node) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "reduce_flashing": true})
	var s = _ship(world, fx, "V16_37", "voidsworn")
	var p := Vector3(0.0, 1.5, 0.0)
	var frame: Transform3D = s.xf()
	var hit_maps: Dictionary = PILOT.event(PILOT.HIT)["maps"]
	var death_maps: Dictionary = PILOT.event(PILOT.SUNWARD)["maps"]
	var flash: Dictionary = death_maps["flash"]
	var smoke: Dictionary = hit_maps["smoke"]
	var core: Dictionary = hit_maps["core"]
	death_maps.erase("flash") # Unbound registry row.
	hit_maps["smoke"] = smoke.merged({"kind": "missing_pilot_vapour"}, true)
	hit_maps.erase("core")
	DEATH._core_flash(fx, p, 3.0, 70.0, Color.WHITE, null, Vector3.ZERO, s, "cruiser", frame)
	var stock := fx.get_node_or_null("fx_baked_flash") as MeshInstance3D
	_check(stock != null and stock.visible and _drawn(world, "pilot_kind").is_empty(),
		"unbound default death atlas leaves the stock flash visible")
	fx.spr_kinds = {}
	WEAP._impact(fx, "macro", 3, s, {"p": p, "n": Vector3.UP}, fx.now, Color.WHITE, Vector3.DOWN,
		{"hull": 30.0}, 1.0, 0.15)
	fx.step(0.05)
	_check(is_instance_valid(fx.get_node_or_null("fx_staged_body")),
		"default hit keeps its stock fireball when the pilot core is unbound")
	for node in fx.get_children():
		_check(node.get_meta("metal_hit_ejecta", "") != "vapour", "missing vapour never installs an unbound card")
	_check(int(fx.spr_kinds.get(27, 0)) > 0, "missing default vapour draws the stock metal soot")
	_check(fx.get_node_or_null("fx_staged_flash") != null, "default hit still draws its flash without the vapour atlas")
	death_maps["flash"] = flash
	hit_maps["smoke"] = smoke
	hit_maps["core"] = core
	DEATH._core_flash(fx, p, 3.0, 70.0, Color.WHITE, null, Vector3.ZERO, s, "cruiser", frame)
	_check(_drawn(world, "pilot_kind").has("lw_flash_sunward_death"), "default death binds its authored flash when present")
	print("PILOT_DEFAULT_ATLAS_FALLBACK checked missing vapour, unbound death flash, and restored atlas")
	world.free()


func _hit_surface_fallback(root: Node, has_mesh: bool) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "reduce_flashing": true})
	var s = _ship(world, fx, "hit_surface_fallback", "voidsworn")
	s.root.position = Vector3(8.0, 2.0, -12.0)
	var lp := Vector3(0.0, 1.5, 0.0)
	var label := "probe miss" if has_mesh else "no mesh"
	if has_mesh:
		_check(s.hull.tm != null, label + " keeps a real mesh to probe")
		# Miss the plates and leave no sampled panel for the wider probe to use.
		lp.x = s.hull.box.end.x + 1.0
		s.hull.sp = PackedVector3Array()
		s.hull.sn = PackedVector3Array()
	else:
		s.hull.tm = null
	_check(s.hull.contact_surface(lp, Vector3.UP, true).is_empty(), label + " gives no surface answer")
	var p: Vector3 = s.to_world(lp)
	WEAP._impact(fx, "macro", 3, s, {"p": p, "n": Vector3.UP, "lp": lp, "ln": Vector3.UP},
		fx.now + 0.05, Color.WHITE, Vector3.DOWN, {"hull": 30.0}, 1.0, 0.15)
	fx.step(0.075)
	var flash := fx.get_node_or_null("fx_staged_flash") as MeshInstance3D
	_check(flash != null and flash.is_visible_in_tree() and flash.get_meta("gas_root") == p,
		label + " plays the stock flash at the resolved contact")
	_check(_drawn(world, "pilot_kind").is_empty(), label + " never draws a pilot card")
	world.free()


func _hit_survives_shield_break_kill(root: Node) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "reduce_flashing": true})
	var s = _ship(world, fx, "dying_hit", "voidsworn")
	var p := Vector3(0.0, 1.5, 0.0)
	var at: float = fx.now
	WEAP._impact(fx, "macro", 3, s, {"p": p, "n": Vector3.UP, "lp": p, "ln": Vector3.UP, "through": {}, "breaking": true},
		at, Color.WHITE, Vector3.DOWN, {"hull": 30.0, "crit": true}, 1.0, 0.15)
	fx.step(0.04)
	_check(_drawn(world, "pilot_kind").is_empty(), "heavy hit still waits for the shield-break beat")
	fx.death(s.id, "big", {"contact": p})
	while fx.now < at + WEAP.BREAK_HULL_BEAT + 0.03: fx.step(0.01)
	var cards := _drawn(s._dmg_root, "pilot_kind")
	for kind in ["flash", "core", "scorch"]:
		_check(cards.has("lw_%s_sunward_heavy_hit" % kind), "heavy hit still draws its %s on the dying hull" % kind)
	_check(not fx.pools["plate"].particles.is_empty(), "heavy hit still throws plate debris when the target dies during the beat")
	print("PILOT_SHIELD_BREAK checked heavy flash, fireball, scorch and debris after a kill during the beat")
	world.free()


func _hit_survives_target_removal(root: Node, before_impact: bool) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "reduce_flashing": true})
	fx.check_radius = true
	fx.surface_origins = []
	var s = _ship(world, fx, "removed_hit", "voidsworn")
	var hull_root: Node3D = s.root
	hull_root.transform = Transform3D(Basis(Vector3.FORWARD, 0.3), Vector3(8.0, 2.0, -12.0))
	var lp := Vector3(0.5, 1.5, 0.0)
	var frame: Transform3D = s.xf()
	var hint: Vector3 = s.to_world(lp + Vector3.UP * 0.15)
	var n: Vector3 = s.dir_world(Vector3.UP)
	var at: float = fx.now + WEAP.BREAK_HULL_BEAT
	WEAP._impact(fx, "macro", 3, s, {"p": hint, "n": n, "through": {}, "breaking": true},
		fx.now, Color.WHITE, -n, {"hull": 30.0, "crit": true}, 1.0, 0.15)
	if before_impact:
		fx.step(0.04)
		_check(_drawn(world, "pilot_kind").is_empty(), "removed target fixture still waits for the shield-break beat")
	else:
		hull_root.position.x += 4.0
		var saw_core := false
		while fx.now < at + 0.03:
			# Scheduled beats read the pose before this step applies the ship's reaction.
			var pre_step: Transform3D = s.xf()
			fx.step(0.01)
			if not saw_core and s._dmg_root.has_node("lw_core_sunward_heavy_hit"):
				frame = pre_step
				saw_core = true
		_check(saw_core, "the fireball lands on the moved hull before it is removed")
	var p := frame * lp
	var normal := (frame.basis * Vector3.UP).normalized()
	var label := "removed before impact" if before_impact else "removed before crit"
	hull_root.position.x += 10.0 # This pose was never seen by the hit.
	fx.remove_ship(s.id)
	hull_root.free()
	while fx.now < at + 0.03: fx.step(0.01)
	if before_impact:
		var cards := _drawn(fx, "pilot_kind")
		for kind in ["flash", "core"]:
			var card: MeshInstance3D = cards.get("lw_%s_sunward_heavy_hit" % kind)
			_check(card != null and card.global_position.is_equal_approx(p), label + " keeps the detached " + kind + " at the hull contact")
		_check(not cards.has("lw_scorch_sunward_heavy_hit"), label + " does not stamp scorch without a hull")
	while fx.now < at + WEAP.CRIT_BEAT + 0.03: fx.step(0.01)
	var crit_found := false
	for card in fx.get_children():
		if card.get_meta("pilot_kind", "") != "lw_flash_sunward_heavy_hit": continue
		var mat := (card as MeshInstance3D).material_override as ShaderMaterial
		if not is_equal_approx(float(mat.get_shader_parameter("born")), at + WEAP.CRIT_BEAT): continue
		crit_found = card.global_position.is_equal_approx(p) and (mat.get_shader_parameter("tear_normal") as Vector3).is_equal_approx(normal)
	_check(crit_found, label + " keeps the crit's original contact point and normal")
	var counts := {}
	for origin in fx.surface_origins:
		_check((origin[2] as Vector3).is_equal_approx(lp), label + " keeps the local origin for " + origin[1])
		counts[origin[1]] = counts.get(origin[1], 0) + 1
	_check(counts.get("hit flash", 0) == 2 and counts.get("hit fireball", 0) == 1
		and counts.get("hit puff", 0) >= 2 and counts.get("hit debris", 0) > 0,
		label + " records both beats on the saved hull frame")
	world.free()


func _paint_hold_cap(root: Node, faction: String, prebuilt: bool, allow_upload := true) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0})
	var s = _ship(world, fx, "slow_" + faction, faction, StandardMaterial3D.new())
	DEATH.precompute(fx, s)
	if s.has_meta("cut_task"):
		fx.join_death_cut(s.get_meta("cut_task"), Time.get_ticks_msec() + 2000)
	DEATH.finish_precompute(fx, s)
	var job: Dictionary = s.get_meta("cut_job", {})
	if prebuilt: fx.finish_death_pieces_now(s, job)
	_check(job.get("out") is Array and job.get("built", false) == prebuilt, faction + " starts with the intended upload state")
	fx.death(s.id, "big")
	var due: float = s.get_meta("death_split")
	fx._later.clear() # Isolate the split from the tell's independent callbacks and power-down work.
	s.set_meta("death_power_queue", [{}]) # Paint cannot finish, even with a large frame budget.
	fx.now = due
	DEATH._break_up_when_ready(fx, s, "big", Color.WHITE, due + 2.5)
	_check(not s.has_meta("death_hidden"), faction + " still gives wreck paint a grace period at the due time")
	for i in range(1, 5):
		# Four slow ticks reach the exact cutoff. Uploads have a normal frame slice, never an instant drain.
		if allow_upload: fx._build_death_pieces(Time.get_ticks_usec() + FX.LIVE_MESH_BUDGET)
		fx.now = due + i * 0.0625
		fx._run_later()
	_check(s.has_meta("death_hidden") and (fx.wreck_pieces(s.id) > 0) == allow_upload and not job.get("paint_ready", false),
		faction + " releases at due + 0.25 s, using only meshes already uploaded")
	_check(allow_upload or not job.get("built", false), "paint cap never drains a stalled upload")
	print("PILOT_PAINT_CAP %s prebuilt=%s upload=%s delay=%.2f s" % [faction, prebuilt, allow_upload, fx.now - due])
	world.free()


func _late_cut_upload(root: Node) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "low", "unit": 1.0})
	var s = _ship(world, fx, "late_upload", "voidsworn", StandardMaterial3D.new())
	DEATH.precompute(fx, s)
	fx.death(s.id, "big")
	var job: Dictionary = s.get_meta("cut_job", {})
	var due: float = s.get_meta("death_split")
	fx._later.clear()
	fx.now = due + DEATH.WRECK_PAINT_GRACE + 0.01
	if s.has_meta("cut_task"): fx.join_death_cut(s.get_meta("cut_task"), Time.get_ticks_msec() + 2000)
	DEATH._break_up_when_ready(fx, s, "big", Color.WHITE, due + 2.5)
	_check(job.get("out") is Array and not job.get("built", false) and not s.has_meta("death_hidden"),
		"a cut delivered after the paint cap still gets budgeted upload frames")
	for i in 12: fx.step(1.0 / 60.0)
	_check(s.has_meta("death_hidden") and fx.wreck_pieces(s.id) > 0, "late upload lays its real wreck after the queue builds it")
	world.free()


# Independent of the placement ray and the cached sample cloud. Measure the nearest point on the
# mesh triangles, including triangle edges, so overlapping silhouettes cannot hide a detached root.
func _distance_to_hull(faces: PackedVector3Array, p: Vector3) -> float:
	var best := INF
	for i in range(0, faces.size(), 3):
		var a := faces[i]
		var b := faces[i + 1]
		var c := faces[i + 2]
		var n := (b - a).cross(c - a).normalized()
		if n == Vector3.ZERO: continue
		var q := p - n * (p - a).dot(n)
		if (b - a).cross(q - a).dot(n) >= 0.0 and (c - b).cross(q - b).dot(n) >= 0.0 and (a - c).cross(q - c).dot(n) >= 0.0:
			best = minf(best, p.distance_to(q))
		else:
			best = minf(best, p.distance_to(Geometry3D.get_closest_point_to_segment(p, a, b)))
			best = minf(best, p.distance_to(Geometry3D.get_closest_point_to_segment(p, b, c)))
			best = minf(best, p.distance_to(Geometry3D.get_closest_point_to_segment(p, c, a)))
	return best


func _surface_sequence(root: Node, code: String, faction: String) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "death_story": "strain"})
	fx.surface_origins = []
	var s = _ship(world, fx, code, faction, StandardMaterial3D.new(), Transform3D(Basis(Vector3.FORWARD, 0.24), Vector3(2, 3, -1)))
	s.root.position = Vector3(8.0, 0.0, -12.0)
	var faces: PackedVector3Array = s.hull.tm.get_faces()
	var ray: Dictionary = s.hull.ray(s.hull.c + Vector3.UP * s.hull.L, Vector3.DOWN)
	var contact: Vector3 = ray.p
	var detached: Vector3 = contact + Vector3.UP * 0.10 * s.hull.L
	var limit: float = s.hull.L * 0.001
	var negative := _distance_to_hull(faces, detached)
	_check(negative > limit, faction + " off-hull origin on the same incoming ray must fail")
	if faction == "voidsworn":
		var before: int = fx.pools["rib"].emitted
		WEAP._impact(fx, "macro", 3, s, {"p": s.to_world(detached), "n": Vector3.UP}, fx.now, Color.WHITE,
			Vector3.DOWN, {"hull": 30.0, "crit": true}, 1.0, 0.15)
		for i in 60: fx.step(1.0 / 60.0)
		_check(fx.pools["rib"].emitted == before and not fx.dstate.get("heat_pools", {}).has(s.id), "pilot wound uses no ribbon or legacy heat jet")
	DEATH.precompute(fx, s)
	if s.has_meta("cut_task"): fx.join_death_cut(s.get_meta("cut_task"), Time.get_ticks_msec() + 3000)
	DEATH.finish_precompute(fx, s)
	fx.death(code, "big", {"contact": detached})
	for i in 300: fx.step(1.0 / 60.0)
	var counts := {}
	var far := 0.0
	for entry in fx.surface_origins:
		var d := _distance_to_hull(faces, entry[2])
		far = maxf(far, d)
		counts[entry[1]] = counts.get(entry[1], 0) + 1
		_check(d <= limit, "%s %s misses hull by %.4f (limit %.4f)" % [faction, entry[1], d, limit])
	var expected := ["death flash", "death fireball", "death vent", "death debris"]
	if faction == "voidsworn": expected.append_array(["death puff", "hit flash", "hit fireball", "hit puff", "hit debris", "hit vent"])
	for kind in expected: _check(counts.has(kind), "%s logs the %s origin" % [faction, kind])
	print("PILOT_SURFACE %s origins=%d max=%.5f margin=%.5f negative=%.5f %s" % [faction, fx.surface_origins.size(), far, limit, negative, counts])
	world.free()


func _ordnance_debris(fx: FX, pose: Transform3D, contact: Vector3, limit: float, first: int, label: String) -> int:
	var plate: Array = fx.pools["plate"].particles
	var inv := pose.affine_inverse()
	var far := 0.0
	for i in range(first, plate.size()):
		var row: PackedFloat32Array = plate[i]
		var origin := inv * Vector3(row[4], row[5], row[6])
		far = maxf(far, origin.distance_to(contact))
	_check(plate.size() > first and far <= limit,
		"%s physical debris must start at the wound (%d pieces, max %.5f, limit %.5f)" % [label, plate.size() - first, far, limit])
	print("ORDNANCE_DEBRIS %s pieces=%d max=%.5f margin=%.5f" % [label, plate.size() - first, far, limit])
	return plate.size()


func _ordnance_surface(root: Node, look: String, detach: bool, glance := false) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "reduce_flashing": true})
	fx.surface_origins = []
	fx.dstate["hit_logging"] = true
	# Glass ricochets throw physical shards instead of the metal target's spark motes.
	var s = _ship(world, fx, look, "ithar" if glance else "voidsworn", StandardMaterial3D.new(),
		Transform3D(Basis(Vector3.FORWARD, 0.24), Vector3(2, 3, -1)))
	var faces: PackedVector3Array = s.hull.tm.get_faces()
	var ray: Dictionary = s.hull.ray(s.hull.c + Vector3.UP * s.hull.L, Vector3.DOWN)
	var contact: Vector3 = ray.p
	var bad_point := contact + Vector3.UP * 0.10 * float(s.hull.L)
	var limit: float = s.hull.L * 0.001
	_check(_distance_to_hull(faces, bad_point) > limit, look + " fixture starts off the hull")
	var at := 0.5
	var tg := {"p": s.to_world(bad_point), "n": s.dir_world(Vector3.UP), "lp": bad_point, "ln": Vector3.UP}
	var hd := {"hull": 0.0, "armorFraction": 1.0} if glance else {"hull": 30.0, "crit": true}
	var shield_beat := at
	if look == "rockets" and not glance:
		tg["through"] = s.shield_point(s.to_world(bad_point + Vector3.UP * 30.0), contact)
		tg["breaking"] = true
		hd["shield"] = 10.0
		shield_beat -= WEAP.BREAK_HULL_BEAT
	WEAP._impact(fx, look, 3, s, tg, shield_beat, Color.WHITE, Vector3.DOWN, hd, 1.0, 0.0)
	fx.now = at - 0.01
	fx._run_later()
	_check(fx.surface_origins.is_empty() and fx.pools["plate"].particles.is_empty(), look + " waits for contact")
	# The hull has moved a full ship width since aim. The burst must use the new hull pose, not the stale world aim.
	s.root.position += Vector3(8.0, 2.0, -12.0)
	s.root.rotation.y = 0.61
	fx.now = at
	fx._run_later()
	if glance:
		_ordnance_debris(fx, s.xf(), contact, limit, 0, look + " ricochet")
		world.free()
		return
	fx.now = at + 0.04
	fx._run_later()
	var inv: Transform3D = s.xf().affine_inverse()
	for name in ["fx_staged_flash", "fx_staged_body", "fx_weapon_impact"]:
		var pic := fx.get_node_or_null(name) as MeshInstance3D
		_check(pic != null and (inv * pic.global_position).distance_to(contact) <= limit, look + " draws " + name + " at the live wound")
	var burst_pieces := _ordnance_debris(fx, s.xf(), contact, limit, 0, look + " burst")
	fx.now = at + 0.11
	fx._run_later()
	var puffs: Array = s._dmg_root.get_children().filter(func(n): return n.get_meta("metal_hit_ejecta", "") == "vapour")
	_check(puffs.size() == 1, look + " has exactly one hull-attached puff")
	_check(fx.get_children().all(func(n): return n.get_meta("metal_hit_ejecta", "") != "vapour"),
		look + " has no detached vapour")
	var puff: MeshInstance3D = puffs[0] if not puffs.is_empty() else null
	if puff != null:
		var mat := puff.material_override as ShaderMaterial
		var extent: float = mat.get_shader_parameter("extent")
		var life: float = mat.get_shader_parameter("lifetime")
		var drift: Vector3 = mat.get_shader_parameter("velocity")
		_check((inv * puff.global_position).distance_to(contact) <= limit, look + " smoke starts at the wound")
		_check(extent <= s.hull.L * 0.18 + limit and life <= 1.9 and drift.length() * life <= extent * 0.35,
			look + " smoke remains compact and drifts less than one third of its width")
	# Check the late debris against a different hull pose than the original burst.
	s.root.position += Vector3(-2.0, 3.0, 4.0)
	s.root.rotation.y -= 0.28
	fx.now = at + WEAP.CRIT_BEAT + 0.16
	fx._run_later()
	_ordnance_debris(fx, s.xf(), contact, limit, burst_pieces, look + " critical")
	if puff != null:
		_check((s.xf().affine_inverse() * puff.global_position).distance_to(contact) <= limit, look + " smoke follows the moving hull")
	var gas: Array = fx.dstate.get("hit_log", []).filter(func(e): return e.what == "gas")
	_check(gas.size() == 1, look + " has no smoke sheets or extra crit haze")
	var counts := {}
	var far := 0.0
	for entry in fx.surface_origins:
		var point: Vector3 = entry[2]
		if detach and entry[1] == "hit flash": point = bad_point
		var d := _distance_to_hull(faces, point)
		far = maxf(far, d)
		counts[entry[1]] = counts.get(entry[1], 0) + 1
		_check(d <= limit, "%s %s misses hull by %.4f (limit %.4f)" % [look, entry[1], d, limit])
	for kind in ["hit pop", "hit flash", "hit fireball", "hit contact core", "hit puff", "hit debris", "hit vent", "hit heat"]:
		_check(counts.has(kind), "%s logs the %s origin" % [look, kind])
	fx.now = at + 2.0
	fx._run_later()
	if puff != null: _check(puff.is_queued_for_deletion(), look + " smoke retires within two seconds of impact")
	print("ORDNANCE_SURFACE %s origins=%d max=%.5f margin=%.5f %s" % [look, fx.surface_origins.size(), far, limit, counts])
	world.free()


func _ordnance_shield(root: Node, look: String) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0, "reduce_flashing": true})
	fx.surface_origins = []
	var s = _ship(world, fx, look, "voidsworn")
	var from := Vector3.UP * 30.0
	var hd := {"shield": 10.0, "hull": 0.0, "section": "mid"}
	var tg := WEAP._target(fx, s, s.to_world(s.hull.c), from, true, hd, -1, 1.0, {}, null, {}, true, true)
	WEAP._impact(fx, look, 3, s, tg, fx.now, Color.WHITE, Vector3.DOWN, hd, 1.0, 0.0)
	var rows: PackedFloat32Array = fx.pools["spr"].pending
	var p := Vector3(rows[4], rows[5], rows[6]) if rows.size() >= 7 else Vector3.INF
	var faces: PackedVector3Array = s.hull.tm.get_faces()
	_check(p.is_equal_approx(tg["p"]) and _distance_to_hull(faces, s.xf().affine_inverse() * p) > s.hull.L * 0.001,
		look + " pops on the raised shield, not the hull")
	_check(fx.surface_origins.is_empty() and fx.pools["plate"].particles.is_empty(), look + " shield block makes no hull wound")
	world.free()


func _luma(arr: Array, mat: ShaderMaterial, image: Image) -> Vector2:
	var points: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var uv: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV]
	var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var paint: Color = mat.get_shader_parameter("hull_albedo")
	paint = paint.srgb_to_linear()
	var sum := Vector2.ZERO
	for i in range(0, idx.size(), 3):
		var a := idx[i]
		var b := idx[i + 1]
		var c := idx[i + 2]
		var area := (points[b] - points[a]).cross(points[c] - points[a]).length() * 0.5
		var at := (uv[a] + uv[b] + uv[c]) / 3.0
		var texel := image.get_pixel(int(fposmod(at.x, 1.0) * image.get_width()), int(fposmod(at.y, 1.0) * image.get_height())).srgb_to_linear()
		var colour := paint * texel
		sum += Vector2(Vector3(colour.r, colour.g, colour.b).dot(LUMA) * area, area)
	return sum


func _swap(root: Node, faction: String) -> void:
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "high", "unit": 1.0})
	var img := Image.create_empty(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.4, 0.25, 0.17) if faction == "voidsworn" else Color(0.12, 0.56, 0.76))
	img.fill_rect(Rect2i(4, 0, 4, 8), Color(0.22, 0.14, 0.09) if faction == "voidsworn" else Color(0.48, 0.14, 0.57))
	var texture := ImageTexture.create_from_image(img)
	var paint := StandardMaterial3D.new()
	paint.albedo_texture = texture
	if faction == "ithar":
		paint.emission_enabled = true
		paint.emission_texture = texture
		paint.emission_energy_multiplier = 2.0
		paint.clearcoat_enabled = true
		paint.clearcoat = 0.6
		paint.clearcoat_roughness = 0.08
	var pose := Transform3D(Basis(Vector3.UP, 0.09), Vector3(0.2, 0.0, 0.0))
	var s = _ship(world, fx, "swap_" + faction, faction, paint, pose)
	var last_hit := pose * Vector3(-3.0, 1.5, 0.8)
	var kill_contact := pose * Vector3(3.0, 1.5, -0.8)
	var live: MeshInstance3D = s.meshes[0]
	if faction == "ithar":
		DEATH.precompute(fx, s)
		if s.has_meta("cut_task"):
			fx.join_death_cut(s.get_meta("cut_task"), Time.get_ticks_msec() + 2000)
		DEATH.finish_precompute(fx, s)
		fx.finish_death_pieces_now(s, s.get_meta("cut_job", {}))
		_check(bool(s.get_meta("cut_job", {}).get("built", false)), "Glasswright fixture has a cut built before death")
		s.set_meta("last_hit", [last_hit, Vector3.DOWN, fx.now - 6.0])
		_check(DEATH._glass_tell_origin(fx, s) != last_hit, "Glasswright ignores six-second-old hits")
		s.set_meta("last_hit", [last_hit, Vector3.DOWN, fx.now])
		s.set_meta("death_kill", {"contact": Vector3.INF})
		_check(DEATH._glass_tell_origin(fx, s) == last_hit, "Glasswright uses a fresh hit when the kill contact is invalid")
	fx.death(s.id, "big", {"contact": kill_contact} if faction == "ithar" else {})
	# A different live material value from the template makes resetting the paint at the swap a real test failure.
	var powered := live.get_active_material(0) as ShaderMaterial
	if powered != null:
		powered.set_shader_parameter("hull_albedo", Color(0.68, 0.78, 0.83))
		powered.set_shader_parameter("fx_weather", 0.25 if faction == "voidsworn" else 0.0)
	if s.has_meta("cut_task"):
		fx.join_death_cut(s.get_meta("cut_task"), Time.get_ticks_msec() + 2000)
	var before: ShaderMaterial
	var saw_seams := false
	var paint_ahead := false
	var peak_cpu := 0
	var swap_cpu := 0
	var swap_paint := 0
	fx.prof_take()
	for i in 180:
		if live.visible: before = live.get_active_material(0) as ShaderMaterial
		fx.step(1.0 / 60.0)
		var prof := fx.prof_take()
		peak_cpu = maxi(peak_cpu, int(prof.get("frame_cpu", 0)))
		if not live.visible:
			swap_cpu = int(prof.get("frame_cpu", 0))
			swap_paint = int(prof.get("piece_wreck_paint", 0))
			break
		paint_ahead = paint_ahead or s.get_meta("cut_job", {}).get("paint_ready", false)
		if s.has_meta("death_tell_mesh"):
			var tell := s.get_meta("death_tell_mesh") as MeshInstance3D
			saw_seams = is_instance_valid(tell) and tell.is_visible_in_tree() and tell.mesh.get_surface_count() == 1
	var job: Dictionary = s.get_meta("cut_job", {})
	_check(not live.visible and before != null and job.get("built", false), faction + " swaps a textured hull into built wrecks")
	_check(paint_ahead and swap_paint == 0, faction + " prepares wreck paint before the breakup frame")
	print("PILOT_SWAP_CPU %s peak fx step %d us, swap %d us, swap paint preparation %d us" % [faction, peak_cpu, swap_cpu, swap_paint])
	if before != null and job.get("built", false):
		var intact := _luma(live.mesh.surface_get_arrays(0), before, img)
		var wreck := Vector2.ZERO
		var glass_faces := 0
		if faction == "ithar":
			var span: Variant = before.get_shader_parameter("glass_web_span")
			var uniforms := before.shader.get_shader_uniform_list()
			_check(uniforms.any(func(u): return str(u["name"]) == "glass_web_span") and
				span is Vector2 and span.y > 0.0 and before.get_shader_parameter("hull_emission") == texture,
				"Glasswright cracks sample the pane dye on the intact hull")
			var crack := before.get_shader_parameter("glass_crack") as Texture2D
			_check(crack != null and crack.resource_path == DEATH.GLASS_CRACK,
				"Glasswright binds the authored fracture mask on intact panes")
			_check(before.get_shader_parameter("glass_web_hit") == kill_contact and
				is_equal_approx(float(before.get_shader_parameter("glass_web_time")), 1.38) and
				float(before.get_shader_parameter("glass_web_reach")) > 0.5,
				"Glasswright seam glints travel away from the kill contact instead of a fresh older hit")
		for geo: ArrayMesh in job["meshes"]:
			for si in geo.get_surface_count():
				var finish := geo.surface_get_material(si) as ShaderMaterial
				if faction == "ithar" and finish != null and finish.get_shader_parameter("cap_kind") == DEATH.CAP_GLASS:
					glass_faces += 1
					_check(finish.get_shader_parameter("glass_seam") == PILOT.SEAM_GLASS and
						is_equal_approx(float(finish.get_shader_parameter("glass_glint_fraction")) * DEATH.SEAM_COOL, PILOT.GLINT_SECONDS),
						"Glasswright installs the tinted cut with a brief rim glint")
				if finish == null or not finish.shader.code.contains("uniform vec4 hull_albedo"): continue
				_check(finish.shader == before.shader, faction + " reuses the live hull shader at breakup")
				_check(finish.get_shader_parameter("wreck_part_space") and
					(finish.get_shader_parameter("wreck_to_part") as Transform3D).is_equal_approx(pose.affine_inverse()),
					faction + " keeps original part-space detail on the moved vertices")
				_check(finish.get_shader_parameter("hull_color") == texture, faction + " retains the living hull's albedo texture")
				_check(finish.get_shader_parameter("fx_weather") == before.get_shader_parameter("fx_weather"), faction + " retains wear")
				_check((finish.get_shader_parameter("death_glass_pigment") == true) == (faction == "ithar"),
					faction + " only Glasswright keeps unpowered pane pigment")
				if faction == "ithar":
					_check(finish.get_shader_parameter("hull_emission") == texture
						and is_equal_approx(float(finish.get_shader_parameter("hull_coat")), 0.6),
						"Glasswright keeps the pane dye mask and clearcoat on the cut surface")
					_check(finish.get_shader_parameter("glass_web_span") == Vector2.ZERO,
						"Glasswright keeps pane cracks off the released pieces")
				wreck += _luma(geo.surface_get_arrays(si), finish, img)
		if faction == "ithar":
			_check(glass_faces > 0, "Glasswright fracture exposes tinted cut faces")
		var intact_mean := intact.x / maxf(intact.y, 0.001)
		var wreck_mean := wreck.x / maxf(wreck.y, 0.001)
		var delta := absf(wreck_mean / maxf(intact_mean, 0.001) - 1.0)
		_check(intact_mean > 0.01 and wreck.y > 0.0 and delta <= 0.10, faction + " wreck luma is within 10% of the previous frame")
		print("PILOT_SWAP %s mean linear paint luma %.4f -> %.4f (%.2f%%)" % [faction, intact_mean, wreck_mean, delta * 100.0])
	if faction == "voidsworn":
		_check(saw_seams and not s.has_meta("death_tell_mesh"), "Sunward shows the shared cut edges before release and clears the tell on swap")
	else:
		var plan: Dictionary = job.get("plan", {})
		_check(int(plan.get("n_frag", -1)) == 3 and plan.get("chips", {}).is_empty(), "Glasswright cuts three broad panes instead of chip sheets")
		_check(not fx.dstate["wrecks"].is_empty(), "Glasswright installs a wreck")
		if not fx.dstate["wrecks"].is_empty():
			var wreck: Dictionary = fx.dstate["wrecks"][0]
			var releases: Array = wreck["cut_events"]
			_check(releases.size() == 1, "only one Glasswright section releases on the breakup frame")
			_glass_scrap(world, fx, s, wreck)
			while fx.now < 2.5: fx.step(1.0 / 60.0)
			_glass_cut_overlaps(world, wreck, true)
			_check(releases.size() >= 2 and float(releases[1]["t"]) - float(releases[0]["t"]) >= 0.20,
				"the next Glasswright section follows at least 0.20 s later")
			var births := []
			for frag in wreck["frags"]:
				if frag.has_meta("glass_cap"):
					var cap: ShaderMaterial = frag.get_meta("glass_cap")
					if wreck["heat_births"].has(cap): births.append(wreck["heat_births"][cap])
			births.sort()
			_check(births.size() >= 2 and float(births[1]) - float(births[0]) >= 0.12,
				"Glasswright shard rim glints start as the shards leave in steps")
			print("PILOT_GLASS_STAGING section releases %s, shard glints %s" % [releases, births])
			while fx.now < 7.0: fx.step(1.0 / 60.0)
			_glass_cut_overlaps(world, wreck, false)
	world.free()


func _draw_hits_cut(draw: VisualInstance3D, hull: MeshInstance3D, tri: PackedVector3Array) -> bool:
	if draw is Decal and (draw.cull_mask & hull.layers) == 0: return false
	if draw.get_meta("fx_picture_kind", "") == "split_gas":
		# These cards are posed in the shader. Check the skin plane rather than the
		# unposed QuadMesh bounds.
		var mat := (draw as MeshInstance3D).material_override as ShaderMaterial
		if mat == null: return true
		var normal: Variant = mat.get_shader_parameter("split_skin_normal")
		var axis: Variant = mat.get_shader_parameter("axis_local")
		return not normal is Vector3 or not axis is Vector3 or normal.length_squared() < 0.99 or axis.dot(normal) <= 0.0
	var box: AABB = AABB(-draw.size * 0.5, draw.size) if draw is Decal else draw.get_aabb().grow(0.025)
	var poly := draw.global_transform.affine_inverse() * tri
	# Clip the triangle against the projection box. A centroid test misses a
	# small glyph that crosses a corner of a large backing triangle.
	for axis in 3:
		for side in [-1.0, 1.0]:
			var edge: float = box.position[axis] if side < 0.0 else box.end[axis]
			var clipped := PackedVector3Array()
			for i in poly.size():
				var a := poly[i - 1]
				var b := poly[i]
				var da: float = side * (a[axis] - edge)
				var db: float = side * (b[axis] - edge)
				if (da > 0.0) != (db > 0.0): clipped.append(a.lerp(b, da / (da - db)))
				if db <= 0.0: clipped.append(b)
			if clipped.is_empty(): return false
			poly = clipped
	return true


func _glass_cut_overlaps(world: Node3D, wreck: Dictionary, negative: bool) -> void:
	var draws := world.find_children("*", "VisualInstance3D", true, false).filter(func(draw: VisualInstance3D) -> bool:
		return draw.is_visible_in_tree() and (draw is Decal or draw is Label3D or draw is SpriteBase3D
			or (draw is MeshInstance3D and (draw.mesh is QuadMesh or draw.mesh is PlaneMesh))))
	var sample := PackedVector3Array()
	var receiver: MeshInstance3D
	var overlaps := []
	for piece: Node3D in wreck["nodes"] + wreck["frags"]:
		var hull := _mesh(piece)
		if hull == null: continue
		for i in hull.mesh.get_surface_count():
			var mat := hull.get_active_material(i) as ShaderMaterial
			if mat == null or mat.get_shader_parameter("cap_kind") != DEATH.CAP_GLASS: continue
			var arr := hull.mesh.surface_get_arrays(i)
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var colors: PackedColorArray = arr[Mesh.ARRAY_COLOR]
			for k in range(0, verts.size(), 3):
				# Mesh colour channels are stored at 8-bit precision.
				if absf(colors[k].r - DEATH.CAP_WALL.r) > 0.01 or colors[k].g > 0.01: continue
				var tri := hull.global_transform * verts.slice(k, k + 3)
				sample = tri
				receiver = hull
				for draw: VisualInstance3D in draws:
					if not overlaps.has(draw.name) and _draw_hits_cut(draw, hull, tri): overlaps.append(draw.name)
			if hull.material_overlay != null or mat.next_pass != null: overlaps.append(hull.name)
	_check(not sample.is_empty() and overlaps.is_empty(), "Glasswright has backing and no cut-face decal or quad (%s)" % [overlaps])
	if not negative or receiver == null: return
	var decal := Decal.new()
	var quad := MeshInstance3D.new()
	quad.mesh = QuadMesh.new()
	world.add_child(decal)
	world.add_child(quad)
	decal.global_position = (sample[0] + sample[1] + sample[2]) / 3.0
	quad.global_position = decal.global_position
	decal.cull_mask = receiver.layers
	_check(_draw_hits_cut(decal, receiver, sample) and _draw_hits_cut(quad, receiver, sample),
		"cut-face overlap check catches a deliberate projecting decal and coplanar quad")
	decal.cull_mask = 1 << 17   # terrain scorch receivers only
	quad.position += Vector3.ONE * 40.0
	_check(not _draw_hits_cut(decal, receiver, sample) and not _draw_hits_cut(quad, receiver, sample),
		"terrain-only decals and clear quads are not counted as backing overlaps")
	decal.free()
	quad.free()


func _glass_scrap(world: Node3D, fx, ship, wreck: Dictionary) -> void:
	var cast := world.find_child("pilot_glasswright_scrap", true, false) as PILOT.Fracture
	_check(cast != null and cast.born == wreck["t0"], "Glasswright debris begins at the split, before the core")
	if cast == null: return
	var parent := cast.get_parent() as Node3D
	var origin := parent.global_position
	var scale := parent.global_basis.x.length()
	var card_length: float = PILOT.event(PILOT.GLASS)["card_length"]
	var hull_paint := LOOK.hull(StandardMaterial3D.new(), "ithar") as BaseMaterial3D
	_check(hull_paint.disable_fog, "the intact Glasswright hull paint opts out of volumetric fog")
	_check(is_equal_approx(scale * card_length / ship.hull.L, PILOT.SCRAP_LENGTH),
		"Glasswright scrap uses the same hull-relative scale as Sunward")
	var ribs := 0
	var panes := 0
	var sizes := {}
	for row: Dictionary in cast.rows:
		var node: Node3D = row["node"]
		var path: String = node.get_meta("pilot_piece")
		var scene := load(PILOT.DIR + path) as PackedScene
		var reference := scene.instantiate()
		var actual := _mesh(node)
		var finish := actual.get_active_material(0) as StandardMaterial3D
		_check(actual != null and actual.mesh == _mesh(reference).mesh and
			finish != null and actual.get_active_material(1) == finish and not finish.emission_enabled and not finish.clearcoat_enabled,
			"Glasswright scrap uses the bound authored mesh without emission or clearcoat: " + path)
		_check(finish != null and finish.disable_fog == hull_paint.disable_fog,
			"Glasswright scrap uses the same fog policy as the intact hull: " + path)
		var pigment := _linear_pigment(finish)
		_check(node.global_position.is_equal_approx(origin), "Glasswright scraps start at the same break contact")
		if path in PILOT.GLASS_RIBS:
			ribs += 1
			_check(pigment.is_equal_approx(PILOT.PEARL_SHELL * 0.84)
				and is_equal_approx(finish.roughness, PILOT.PEARL_SCRAP_ROUGH) and is_equal_approx(finish.metallic_specular, 0.18),
				"Glasswright lattice keeps a matte pearl finish below the intact shell value")
		else:
			panes += 1
			sizes[row["scale"]] = true
			var authored := _linear_pigment(_mesh(reference).get_active_material(1))
			_check(pigment.normalized().is_equal_approx(authored.normalized())
				and is_equal_approx(maxf(pigment.x, maxf(pigment.y, pigment.z)), PILOT.PANE_SCRAP_VALUE)
				and is_equal_approx(finish.roughness, PILOT.PANE_SCRAP_ROUGH) and is_equal_approx(finish.metallic_specular, 0.18),
				"Glasswright pane keeps its authored tint without exceeding hull value")
		reference.free()
	_check(panes == 18 and ribs == 3 and sizes.size() == 3 and fx.dstate["debris"].is_empty(),
		"Glasswright throws broad panes, small glass shards and three lattice ribs, not generic plates")
	for i in 5: fx.step(1.0 / 60.0)
	cast._process(0.0)
	var visible: Array = cast.get_children().filter(func(n: Node3D): return n.visible)
	_check(visible.size() >= 9 and visible.size() < cast.rows.size() and visible[0].global_position.distance_to(origin) > 0.01,
		"Glasswright debris moves and releases in steps by the first close capture")
	print("PILOT_GLASS_SCRAP panes=%d ribs=%d moving at +0.083 s=%d" % [panes, ribs, visible.size()])


func run(root: Node, unbound: bool) -> int:
	_fault = unbound
	var old := OS.get_environment("VS_LAYER_SPLIT")
	OS.set_environment("VS_LAYER_SPLIT", "all")
	LAYERS.reset()
	_death(root, PILOT.SUNWARD, "V16_37", "voidsworn")
	_death(root, PILOT.GLASS, "I15_11", "ithar")
	_cut_finishes()
	_fallback_finishes(root)
	_hit(root, "all", {"hull": 30.0}, "voidsworn", true)
	_hit(root, "all", {"hull": 30.0, "crit": true}, "voidsworn", true)
	_hit(root, "all", {"hull": 30.0}, "hegemony", false, "plasma")
	_hit(root, "all", {"hull": 30.0}, "corsair", false, "gauss")
	_hit(root, "all", {"hull": 2.0}, "voidsworn", false)
	_hit(root, "all", {"hull": 30.0}, "ithar", false)
	_hit(root, "all", {"hull": 30.0, "fatal": true}, "voidsworn", false)
	_hit(root, "off", {"hull": 30.0}, "voidsworn", true)
	_hit_surface_fallback(root, false)
	_hit_surface_fallback(root, true)
	_hit_survives_shield_break_kill(root)
	_hit_survives_target_removal(root, true)
	OS.set_environment("VS_LAYER_SPLIT", "all")
	LAYERS.reset()
	_hit_survives_target_removal(root, false)
	_hit(root, "off", {"hull": 30.0}, "voidsworn", false, "torp")
	_hit(root, "off", {"hull": 30.0}, "voidsworn", false, "star")
	_missing_hit_droplets(root)
	_default_atlas_fallback(root)
	_swap(root, "voidsworn")
	_swap(root, "ithar")
	_paint_hold_cap(root, "voidsworn", false)
	_paint_hold_cap(root, "ithar", true)
	_paint_hold_cap(root, "voidsworn", false, false)
	_late_cut_upload(root)
	_surface_sequence(root, "V16_37", "voidsworn")
	_surface_sequence(root, "I15_11", "ithar")
	OS.set_environment("VS_LAYER_SPLIT", "all")
	LAYERS.reset()
	for look in ["torp", "rockets"]:
		_ordnance_surface(root, look, "--ordnance-detached" in OS.get_cmdline_user_args())
		_ordnance_surface(root, look, false, true)
		_ordnance_shield(root, look)
	OS.set_environment("VS_LAYER_SPLIT", old)
	LAYERS.reset()
	print("PILOT_LAYER_ATLAS %s: live flipbooks, 12 Sunward plates, real glass cuts, no metal line sparks, two paint swaps, %d failures" %
		["PASS" if fails == 0 else "FAIL", fails])
	return fails
