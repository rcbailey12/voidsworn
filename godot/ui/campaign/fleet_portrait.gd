extends RefCounted
# One still render per template, shared by the manifest strips and the workspace.
const Ship = preload("res://render/ship_view.gd")
const HT = preload("res://render/hull_table.gd")
const Look = preload("res://render/look.gd")

# Share the battle tone curve and cool ambient without changing the global shadow
# filter or running screen-space passes for every small transparent card.
static func preview_environment() -> Environment:
	var env := Environment.new()
	Look.apply(env, null, null, {"quality": "high"})
	env.ambient_light_sky_contribution = 0.0
	env.glow_enabled = false
	return env

static func make(parent: Node, C, ship: Dictionary, pixels: Vector2i, live := false) -> Dictionary:
	var hull = C.HULLS[ship["tpl"]]
	var fac = C.factionOfTpl(ship["tpl"]); var cls = str(hull["cls"])
	var code = HT.code_for(fac, cls); var manifest = Ship.manifest()
	if manifest.get("ships", {}).has(ship["tpl"]): code = str(ship["tpl"])
	var installed: bool = cls == "Squadron"
	for kind in ["ships", "hi", "hulls"]:
		if manifest.get(kind, {}).has(code) and ResourceLoader.exists(manifest[kind][code]["res"]):
			# Existence alone is not enough: missing texture dependencies can make a scene unloadable.
			installed = load(manifest[kind][code]["res"]) != null
			if installed: break
	if not installed: return {"code": code, "installed": false, "texture": null}
	var vp = SubViewport.new(); vp.size = pixels; vp.own_world_3d = true
	vp.transparent_bg = true
	vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE if live else SubViewport.UPDATE_ONCE
	parent.add_child(vp)
	var world = Node3D.new(); vp.add_child(world)
	var env = WorldEnvironment.new(); var e := preview_environment()
	e.background_mode = Environment.BG_COLOR; e.background_color = Color.TRANSPARENT
	env.environment = e; world.add_child(env)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-48, -30, 0)
	key.light_color = Look.KEY_COL
	key.light_energy = 2.5
	world.add_child(key)
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-24, 135, 0)
	fill.light_color = Look.FILL_COL
	fill.light_energy = 0.75
	fill.light_specular = 0.3
	world.add_child(fill)
	var view = Ship.new(); world.add_child(view)
	view.setup({"id": ship.get("uid", "portrait"), "fac": fac, "cls": cls, "tpl": ship["tpl"], "facing": 0}, Vector3.ZERO)
	view.set_process(false)
	if view.ring != null: view.ring.visible = false
	var camera = Camera3D.new(); world.add_child(camera)
	_frame(vp, camera, _visible_bounds(view))
	camera.current = true
	return {"code": code, "installed": true, "texture": vp.get_texture(), "viewport": vp}

static func _visible_bounds(view: Ship) -> AABB:
	# ShipView collects hull meshes before adding markers and engine effects.
	# Walk local transforms since the ledger can be assembled off-tree.
	var bounds := AABB()
	var world := view.get_parent()
	for mi: MeshInstance3D in view.meshes:
		if mi.mesh == null or mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY: continue
		var xf := Transform3D.IDENTITY
		var node: Node = mi
		while node != null and node != world:
			if node is Node3D:
				if not node.visible: break
				xf = node.transform * xf
			node = node.get_parent()
		if node != world: continue
		var box := xf * mi.get_aabb()
		bounds = bounds.merge(box) if bounds.has_surface() else box
	return bounds

static func _frame(vp: SubViewport, camera: Camera3D, bounds: AABB) -> void:
	var center := bounds.get_center()
	var axes := Basis.looking_at(Vector3(-0.35, -0.9, -0.9).normalized(), Vector3.UP)
	var half := Vector3.ZERO
	for i in 8:
		var offset := bounds.get_endpoint(i) - center
		half = half.max((axes.transposed() * offset).abs())
	camera.transform = Transform3D(axes, center + axes.z * (half.z + 1.0))
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	_resize(vp, camera, half)
	vp.size_changed.connect(_resize.bind(vp, camera, half))

static func _resize(vp: SubViewport, camera: Camera3D, half: Vector3) -> void:
	if not is_instance_valid(camera) or not is_instance_valid(vp): return
	var aspect := float(maxi(1, vp.size.x)) / maxi(1, vp.size.y)
	camera.size = maxf(0.01, maxf(half.y, half.x / aspect) * 2.0 / 0.90)
