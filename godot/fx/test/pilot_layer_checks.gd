extends RefCounted

const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const LAYERS := preload("res://fx/fx_layers.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const MAPS := {"sunward_death": ["flash", "core", "smoke", "sparks", "scorch"],
	"glasswright_death": ["flash", "core", "sparks"], "sunward_heavy_hit": ["flash", "core", "smoke", "sparks", "scorch"]}
const PIECES := {"sunward_death": 12, "glasswright_death": 24}
const CHANNELS := {"atlas": "color", "motion": "flow", "thickness": "thickness"}

var fails := 0
var _fault := false


func _check(ok: bool, label: String) -> void:
	if not ok:
		print("  FAIL pilot " + label)
		fails += 1


func _ship(world: Node3D, fx: FX, code: String, faction: String):
	var ship := Node3D.new()
	world.add_child(ship)
	var hull := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(12, 3, 4)
	hull.mesh = mesh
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
	LAYERS.mod("core").big_core(fx, s, p, frame, "cruiser", Vector3.RIGHT)
	LAYERS.mod("sparks").core_sparks(fx, s, p, false, "big", Vector3.RIGHT, Vector3.FORWARD)
	LAYERS.mod("scorch").death_lip(fx, s, s._dmg_root, p, Vector3.UP, frame)
	LAYERS.mod("debris").death_cloud(fx, DEATH, s, p, Vector3.RIGHT, Vector3.ZERO, false)
	fx.step(0.15)
	_bound_maps(world, key)
	var pieces := _drawn(world, "pilot_piece")
	_check(pieces.size() == PIECES[key], key + " drew every authored piece")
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
		if reference != null:
			reference.free()
	world.free()


func _hit(root: Node, mode: String, hd: Dictionary, faction: String, expected: bool) -> void:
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
	WEAP._impact(fx, "macro", 3, s, {"p": p, "n": Vector3.UP}, fx.now + 0.05, Color.WHITE, Vector3.DOWN, hd, 1.0, 0.0)
	_check(_drawn(world, "pilot_kind").is_empty(), "hit waits for its own contact time")
	fx.step(0.06)
	if expected:
		_bound_maps(world, PILOT.HIT)
	else:
		_check(_drawn(world, "pilot_kind").is_empty(), "no pilot on %s %s %s" % [mode, faction, hd])
	world.free()


func run(root: Node, unbound: bool) -> int:
	_fault = unbound
	var old := OS.get_environment("VS_LAYER_SPLIT")
	OS.set_environment("VS_LAYER_SPLIT", "all")
	LAYERS.reset()
	_death(root, PILOT.SUNWARD, "V16_37", "voidsworn")
	_death(root, PILOT.GLASS, "I15_11", "ithar")
	_hit(root, "all", {"hull": 30.0}, "voidsworn", true)
	_hit(root, "all", {"hull": 2.0}, "voidsworn", false)
	_hit(root, "all", {"hull": 30.0}, "ithar", false)
	_hit(root, "all", {"hull": 30.0, "fatal": true}, "voidsworn", false)
	_hit(root, "off", {"hull": 30.0}, "voidsworn", false)
	OS.set_environment("VS_LAYER_SPLIT", old)
	LAYERS.reset()
	print("PILOT_LAYER_ATLAS %s: 13 live flipbooks, 36 fracture pieces, %d failures" %
		["PASS" if fails == 0 else "FAIL", fails])
	return fails
