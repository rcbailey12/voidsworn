extends RefCounted
## Warm drydock-lit 3/4 fleet card portraits and orthographic top-down diagram renders
## from installed ship GLBs (ShipView), with crisp silhouette fallback when no GLB is installed.
## Viewports live as children of the shipyard node and are freed automatically when it closes.

const Ship := preload("res://render/ship_view.gd")
const HT := preload("res://render/hull_table.gd")


static func _resolve_installed(C, ship: Dictionary) -> Dictionary:
	var hull: Dictionary = C.HULLS[ship["tpl"]]
	var fac: String = str(C.factionOfTpl(ship["tpl"]))
	var cls: String = str(hull["cls"])
	var code: String = HT.code_for(fac, cls)
	var manifest: Dictionary = Ship.manifest()
	if manifest.get("ships", {}).has(ship["tpl"]):
		code = str(ship["tpl"])
	var installed: bool = cls == "Squadron"
	for kind in ["ships", "hi", "hulls"]:
		if manifest.get(kind, {}).has(code) and ResourceLoader.exists(manifest[kind][code]["res"]):
			installed = load(manifest[kind][code]["res"]) != null
			if installed:
				break
	return {"code": code, "fac": fac, "cls": cls, "installed": installed}


## R3A / R6 warm overhead amber-bronze drydock lighting for bottom-left fleet cards.
static func make_card_portrait(parent: Node, C, ship: Dictionary, pixels: Vector2i) -> Dictionary:
	var info := _resolve_installed(C, ship)
	if not info["installed"] or DisplayServer.get_name() == "headless":
		return {"code": info["code"], "installed": false, "texture": null}
	var vp := SubViewport.new()
	vp.size = pixels
	vp.own_world_3d = true
	vp.transparent_bg = false
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	parent.add_child(vp)

	var world := Node3D.new()
	vp.add_child(world)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color("#14100b")
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.34, 0.26, 0.18)
	e.ambient_light_energy = 0.72
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	world.add_child(env)

	# Warm overhead gantry key + soft bronze fill (restores R3A drydock card look)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-52, 34, 0)
	key.light_color = Color(1.0, 0.78, 0.50)
	key.light_energy = 3.1
	world.add_child(key)

	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-24, -142, 0)
	rim.light_color = Color(0.95, 0.64, 0.34)
	rim.light_energy = 1.15
	world.add_child(rim)

	var view := Ship.new()
	world.add_child(view)
	view.setup({"id": ship["uid"], "fac": info["fac"], "cls": info["cls"], "tpl": ship["tpl"], "facing": 0}, Vector3.ZERO)
	view.set_process(false)
	if view.ring != null:
		view.ring.visible = false

	var camera := Camera3D.new()
	world.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.size = view.L * 0.44
	var center := view.visual_position()
	camera.look_at_from_position(center + Vector3(view.L * 0.42, view.L * 0.62, view.L * 0.88), center)
	camera.current = true
	return {"code": info["code"], "installed": true, "texture": vp.get_texture(), "viewport": vp}


## True top-down orthographic render of the installed ship with bow pointing LEFT (-X on screen),
## Starboard UP, and Port DOWN, matching Shipyard R6's tactical diagram.
static func make_topdown(parent: Node, C, ship: Dictionary, pixels: Vector2i) -> Dictionary:
	var info := _resolve_installed(C, ship)
	if not info["installed"] or DisplayServer.get_name() == "headless":
		return {"code": info["code"], "installed": false, "texture": null}
	var vp := SubViewport.new()
	vp.size = pixels
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	parent.add_child(vp)

	var world := Node3D.new()
	vp.add_child(world)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color.TRANSPARENT
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.50, 0.42, 0.34)
	e.ambient_light_energy = 0.95
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	world.add_child(env)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-72, 25, 0)
	key.light_color = Color(1.0, 0.88, 0.70)
	key.light_energy = 2.9
	world.add_child(key)

	var view := Ship.new()
	world.add_child(view)
	view.setup({"id": ship["uid"], "fac": info["fac"], "cls": info["cls"], "tpl": ship["tpl"], "facing": 0}, Vector3.ZERO)
	view.set_process(false)
	if view.ring != null:
		view.ring.visible = false

	var camera := Camera3D.new()
	world.add_child(camera)
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.keep_aspect = Camera3D.KEEP_WIDTH
	camera.size = view.L * 1.03
	var center := view.visual_position()
	# Looking down -Y with up = +Z maps world +X (bow) to screen LEFT, +Z (starboard) to UP.
	camera.look_at_from_position(center + Vector3(0.0, maxf(10.0, view.L * 2.2), 0.0), center, Vector3.BACK)
	camera.current = true
	return {"code": info["code"], "installed": true, "texture": vp.get_texture(), "viewport": vp}
