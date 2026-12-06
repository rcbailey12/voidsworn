extends Control
# One live hull view, two stages.
# C37 A podium (issue 1406): the live flagship in three-quarter light with the battle's Hollow Sun behind it.
# SY-A Gantry (issue 2080): the shipyard bay. Drag to orbit; the last battle's wear shows on the hull.
# With no installed hull, both keep the KEEL silhouette. Reduce motion holds the hull still.
const Ship = preload("res://render/ship_view.gd")
const HT = preload("res://render/hull_table.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const World = preload("res://world/world.gd")
const Look = preload("res://render/look.gd")
const CameraRig = preload("res://render/camera_rig.gd")
const Fx := preload("res://fx/fx.gd")
const TURN_DEG_PER_S := 4.0
const START_YAW := 40.0
const DRIVE_LEVEL := 0.82
const GANTRY_YAW := -23.0
const GANTRY_TURN := 6.0
const ORBIT_REST := 2.5
var code := ""
var installed := false
var spin := true
var _pivot: Node3D
var _vp: SubViewport
var _camera: Camera3D
var _fit_horizontal := 0.0
var _fit_vertical := 0.0
var _gantry := false
var _bounds := AABB()
var _pitch := 18.0
var _dragging := false
var _rest := 0.0
var _fx: Node3D
var _ship_key := ""
var _damage := {}


func setup(C, ship: Dictionary, accent: Color, still := false, gantry := false) -> void:
	if gantry:
		_setup_gantry(C, ship, accent, still)
	# CampaignUI assembles the page off-tree. Wait before using camera or nozzle world transforms.
	elif is_node_ready():
		_build(C, ship, accent, still)
	else:
		ready.connect(_build.bind(C, ship, accent, still), CONNECT_ONE_SHOT)


func _build(C, ship: Dictionary, accent: Color, still: bool) -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	clip_contents = true
	spin = not still
	var tpl := str(ship["tpl"])
	var fac := str(C.factionOfTpl(tpl))
	var cls := str(C.HULLS[tpl].get("cls", "Frigate"))
	var unit := {"id": ship.get("uid", "podium"), "fac": fac, "cls": cls, "tpl": tpl, "facing": 0}
	var path := Ship.hull_path(unit)
	var model: Resource = load(path) if not path.is_empty() and ResourceLoader.exists(path) else null
	installed = model is PackedScene or model is Mesh
	code = HT.code_for(fac, cls)
	if Ship.manifest().get("ships", {}).has(tpl):
		code = tpl
	var length := HT.drawn_length(code, cls)

	var box := SubViewportContainer.new()
	box.stretch = true
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.msaa_3d = Viewport.MSAA_4X
	_vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	box.add_child(_vp)
	var world := World.new()
	_vp.add_child(world)
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.75, 0.78, 0.86)
	e.ambient_light_energy = 0.32
	e.ambient_light_sky_contribution = 0.0
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	world.add_child(env)

	var key := DirectionalLight3D.new()
	key.name = "ThreeQuarterKey"
	key.rotation_degrees = Vector3(-36, 42, 0)
	key.light_color = Color(1.0, 0.91, 0.80)
	key.light_energy = 2.6
	world.add_child(key)
	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-20, -145, 0)
	rim.light_energy = 0.75
	rim.light_color = Color.WHITE.lerp(accent, 0.42)
	world.add_child(rim)

	_pivot = Node3D.new()
	_pivot.name = "FlagshipTurn"
	world.add_child(_pivot)
	var center := Vector3.ZERO
	var footprint := length * 0.52
	var half_height := length * 0.10
	if installed:
		var view := Ship.new()
		_pivot.add_child(view)
		view.setup(unit, Vector3.ZERO)
		# The podium turns as a whole. Battle idle drift and vent puffs do not run here.
		view.set_process(false)
		_light_engines(view)
		center = view.visual_position()
		footprint = Vector2(length * 0.52, view.half_w).length()
		half_height = view.half_h
	else:
		_show_silhouette(HT.code_for(fac, cls), accent)
	_pivot.rotation_degrees.y = START_YAW

	_camera = Camera3D.new()
	world.add_child(_camera)
	# See more of the deck as well as the flank. The old shallow view gains little
	# from filling the stage horizontally once it must leave room for a full turn.
	var eye := center + length * Vector3(0.0, 1.10, 1.45)
	_camera.look_at_from_position(eye, center - Vector3.UP * length * 0.105)
	_camera.current = true
	# Fit the whole turn once. The camera only reframes on resize, so there's no zoom as the ship rolls past.
	var local_center := _camera.to_local(center)
	# The turning footprint sweeps a circle. Fit its projected tangent at the
	# closest height band, rather than leaving room for a sphere around the hull.
	var camera_depth_axis := _camera.basis.z
	var band_depth := -local_center.z - absf(camera_depth_axis.y) * half_height
	var turn_depth := absf(camera_depth_axis.z) * footprint
	_fit_horizontal = footprint / sqrt(band_depth * band_depth - turn_depth * turn_depth) / 0.94
	_fit_vertical = tan(deg_to_rad(13.0))
	for y in [-half_height, half_height]:
		for z in [-footprint, footprint]:
			var extent := _camera.to_local(center + Vector3(0.0, y, z))
			_fit_vertical = maxf(_fit_vertical, absf(extent.y / extent.z) / 0.94)
	resized.connect(_fit_camera)
	_fit_camera()
	# Frame the hole above and past the ship. Its disc may bleed out of the stage, but not into the refit column.
	var star_center := _camera.to_global(length * Vector3(0.69, 0.93, -8.0))
	world.build_hollow_sun_backdrop(e, star_center, length * 0.52 / 15.0)
	if installed and Look.post_fx_opt_in("DOF"): # stays opt in outside the battle (issue 3062)
		# Keep the whole turning hull sharp. The live star is the distant subject of the optional blur.
		var lens := CameraRig.far_dof(-local_center.z, Vector2(footprint, half_height).length())
		lens.dof_blur_far_enabled = true
		_camera.attributes = lens
		if still:
			lens.dof_blur_amount = CameraRig.DOF_AMOUNT
		else:
			create_tween().tween_property(lens, "dof_blur_amount", CameraRig.DOF_AMOUNT, CameraRig.DOF_ENTER_S)
	set_process(installed and spin)


func _fit_camera() -> void:
	if size.x > 0.0 and size.y > 0.0:
		var aspect := size.x / size.y
		_camera.fov = rad_to_deg(2.0 * atan(maxf(_fit_vertical, _fit_horizontal / aspect)))


func _light_engines(view: Ship) -> void:
	# A4 glows sit at the authored engine exits, never on a fin or on an edited hull material.
	# Legacy hulls keep the battle renderer's stern glows.
	view.set_fallback_drive(DRIVE_LEVEL)
	var nozzles := view.hull.find_children("hp_eng*", "Node3D", true, false)
	if nozzles.is_empty() or view.engines.is_empty():
		return
	var template: Sprite3D = view.engines[0]
	for node in nozzles:
		var nozzle := node as Node3D
		var glow := template.duplicate() as Sprite3D
		glow.name = "EngineGlow_" + str(nozzle.name)
		var out := -nozzle.global_basis.z
		var extras: Dictionary = nozzle.get_meta("extras", {})
		var radius := float(extras.get("radius", nozzle.get_meta("radius", 0.0))) * out.length()
		var diameter := clampf(radius * 2.8, view.L * 0.032, view.L * 0.09)
		glow.pixel_size = diameter / float(glow.texture.get_width())
		view.add_child(glow)
		glow.global_position = nozzle.global_position + out.normalized() * diameter * 0.10
	for engine: Sprite3D in view.engines:
		engine.hide()


func _show_silhouette(hull_code: String, accent: Color) -> void:
	var tex := Kit.silhouette(hull_code)
	if tex == null:
		return
	var tr := TextureRect.new()
	tr.texture = tex
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.modulate = Color(accent.lerp(GS.TEXT3, 0.45), 0.6)
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(tr)
	tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tr.anchor_top = 0.30
	tr.anchor_bottom = 0.93
	tr.offset_left = 24
	tr.offset_right = -24


func _setup_gantry(C, ship: Dictionary, accent: Color, still: bool) -> void:
	# SY-A Gantry (issue 2080): the repair bay. Built at once, as the shipyard and its test expect.
	_gantry = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	spin = not still
	var hull = C.HULLS[ship["tpl"]]
	var fac = C.factionOfTpl(ship["tpl"]); var cls = str(hull.get("cls", "Frigate"))
	code = HT.code_for(fac, cls)
	var manifest = Ship.manifest()
	if manifest.get("ships", {}).has(ship["tpl"]): code = str(ship["tpl"])
	for kind in ["ships", "hi", "hulls"]:
		if manifest.get(kind, {}).has(code) and ResourceLoader.exists(manifest[kind][code]["res"]):
			var asset = load(manifest[kind][code]["res"])
			installed = asset is Mesh if kind == "hulls" else asset is PackedScene
			if installed: break
	if not installed:
		_add_outline(fac, cls, accent)
		return
	var box = SubViewportContainer.new(); box.stretch = true; box.set_anchors_preset(Control.PRESET_FULL_RECT)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE; add_child(box)
	_vp = SubViewport.new(); _vp.own_world_3d = true; _vp.transparent_bg = false; _vp.msaa_3d = Viewport.MSAA_4X
	_vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	box.add_child(_vp)
	var world = Node3D.new(); _vp.add_child(world)
	var env = WorldEnvironment.new(); var e = Environment.new()
	e.background_mode = Environment.BG_COLOR; e.background_color = Color("#0c1016")
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR; e.ambient_light_color = Color(0.75, 0.78, 0.86); e.ambient_light_energy = 0.32
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e; world.add_child(env)
	var key = DirectionalLight3D.new(); key.rotation_degrees = Vector3(-42, -35, 0); key.light_energy = 2.4; key.light_color = Color("#ffc58f"); world.add_child(key)
	var rim = DirectionalLight3D.new(); rim.rotation_degrees = Vector3(-18, 150, 0); rim.light_energy = 1.6; rim.light_color = Color("#9bc0ef")
	world.add_child(rim)
	_pivot = Node3D.new(); world.add_child(_pivot)
	var view = Ship.new(); _pivot.add_child(view)
	view.setup({"id": ship.get("uid", "podium"), "fac": fac, "cls": cls, "tpl": ship["tpl"], "facing": 0}, Vector3.ZERO)
	if view.ring != null: view.ring.visible = false
	if view.hull_source.is_empty():
		installed = false
		remove_child(box)
		box.queue_free()
		_vp = null
		_pivot = null
		_add_outline(fac, cls, accent)
		return
	mouse_default_cursor_shape = CURSOR_DRAG
	view.calm = true  # The gantry owns movement and holds the ship steady while dragged.
	view.set_process(false)
	_bounds = _mesh_bounds(view)
	_pivot.rotation_degrees.y = GANTRY_YAW
	var L = float(view.L)
	var camera = Camera3D.new(); world.add_child(camera)
	camera.fov = 30.0; camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.look_at_from_position(Vector3(0, L * 0.55, L * 1.9), Vector3(0, -L * 0.04, 0)); camera.current = true
	_camera = camera
	_build_gantry(world)
	_frame()
	resized.connect(_frame)
	if ship.has("hp"):
		_install_damage(world, view, ship, float(C.derive(ship)["maxHp"]))
	set_process(spin or _fx != null)


func _add_outline(fac: String, cls: String, accent: Color) -> void:
	var tex := Kit.silhouette(HT.code_for(fac, cls))
	if tex == null: return
	var tr := TextureRect.new()
	tr.texture = tex
	tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.modulate = Color(accent.lerp(GS.TEXT3, 0.45), 0.6)
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tr.offset_left = 24; tr.offset_right = -24; tr.offset_top = 40; tr.offset_bottom = -40
	add_child(tr)


func _mesh_bounds(view) -> AABB:
	var bounds := AABB()
	var first := true
	for m: MeshInstance3D in view.meshes:
		var xf: Transform3D = view.global_transform.affine_inverse() * m.global_transform
		var box := xf * m.get_aabb()
		bounds = box if first else bounds.merge(box)
		first = false
	return AABB(Vector3.ONE * -view.L * 0.5, Vector3.ONE * view.L) if first else bounds


static func framing_distance(bounds: AABB, aspect: float, fov: float, pitch := 18.0) -> float:
	# Fit the yaw envelope, a cylinder around the mesh's horizontal span. Account for
	# the near edge as well as the width and height so the camera does not breathe as it turns.
	var radius := Vector2(bounds.size.x, bounds.size.z).length() * 0.5
	var half_h := bounds.size.y * 0.5
	var sy := sin(deg_to_rad(pitch))
	var cz := cos(deg_to_rad(pitch))
	var slope_y := tan(deg_to_rad(fov) * 0.5) * 0.92
	var slope_x := slope_y * maxf(aspect, 0.1)
	var distance := half_h * sy + radius * Vector2(1.0 / slope_x, cz).length()
	for edge: float in [-1.0, 1.0]:
		distance = maxf(distance, half_h * absf(sy + edge * cz / slope_y) + radius * absf(cz - edge * sy / slope_y))
	return maxf(distance, bounds.get_longest_axis_size() * 0.6)


func _frame() -> void:
	if not is_instance_valid(_camera): return
	var distance := framing_distance(_bounds, size.x / maxf(size.y, 1.0), _camera.fov, _pitch)
	var tilt := deg_to_rad(_pitch)
	_camera.near = distance * 0.01
	_camera.far = distance * 12.0
	_camera.look_at_from_position(_bounds.get_center() + Vector3(0, sin(tilt), cos(tilt)) * distance, _bounds.get_center())


func _build_gantry(world: Node3D) -> void:
	var span := _bounds.get_longest_axis_size()
	var center := _bounds.get_center()
	var floor_y := _bounds.position.y - span * 0.21
	var ceiling := _bounds.end.y + span * 0.67
	var deck := _finish(Color("#1f2429"), 0.55)
	var steel := _finish(Color("#292e33"), 0.62)
	var rail := _finish(Color("#515258"), 0.44)
	var service := _finish(Color("#835434"), 0.26)
	_slab(world, Vector3(center.x, floor_y, center.z), Vector3(span * 18.0, span * 0.05, span * 16.0), deck)
	for i in range(-5, 6):
		var z := center.z + i * span * 0.34
		_slab(world, Vector3(center.x, floor_y + span * 0.027, z), Vector3(span * 9.0, span * 0.004, span * 0.013), rail)
	for side in [-1.0, 1.0]:
		var x: float = center.x + span * 1.24 * side
		_slab(world, Vector3(x, floor_y + span * 0.028, center.z), Vector3(span * 0.013, span * 0.004, span * 8.0), service)
		for i in range(5):
			var z := center.z - span * (0.58 + i * 0.7)
			_slab(world, Vector3(x, (ceiling + floor_y) * 0.5, z), Vector3(span * 0.09, ceiling - floor_y, span * 0.09), steel)
			_slab(world, Vector3(x * 0.55 + center.x * 0.45, ceiling - span * 0.05, z), Vector3(span * 0.42, span * 0.018, span * 0.065), rail)
		_slab(world, Vector3(x, ceiling, center.z - span), Vector3(span * 0.14, span * 0.10, span * 6.0), steel)
	for i in range(5):
		var z := center.z - span * (0.58 + i * 0.7)
		_slab(world, Vector3(center.x, ceiling, z), Vector3(span * 2.6, span * 0.10, span * 0.09), steel)
	var wash := OmniLight3D.new()
	wash.position = Vector3(center.x - span * 0.4, floor_y + span * 0.24, center.z - span * 0.72)
	wash.light_color = Color("#db9462")
	wash.light_energy = 1.4
	wash.omni_range = span * 2.2
	world.add_child(wash)


static func _finish(tint: Color, metal: float) -> StandardMaterial3D:
	var material := StandardMaterial3D.new()
	material.albedo_color = tint
	material.metallic = metal
	material.roughness = 0.74
	return material


static func _slab(world: Node3D, pos: Vector3, dims: Vector3, material: Material) -> void:
	var box := BoxMesh.new()
	box.size = dims
	box.material = material
	var mesh := MeshInstance3D.new()
	mesh.mesh = box
	mesh.position = pos
	world.add_child(mesh)


func _install_damage(world: Node3D, view, ship: Dictionary, full: float) -> void:
	if float(ship["hp"]) >= full: return
	_ship_key = str(ship["uid"])
	_damage = damage_snapshot(ship, full)
	_fx = Fx.new()
	_fx.manual = true
	_fx.defer_initial_cuts = true
	world.add_child(_fx)
	_fx.setup({"quality": "high", "reduce_flashing": true})
	_fx.add_ship(_ship_key, view, {"faction": view.fac, "cls": view.u["cls"], "shielded": false, "meshes": view.meshes})
	_fx.sync_ship(_ship_key, _damage)


static func damage_snapshot(ship: Dictionary, full: float) -> Dictionary:
	# Older saves and non-combat hull loss have no section history. Show real hull wear without cutting invented holes.
	var sections := {"prow": {}, "mid": {}, "eng": {}}
	var saved = ship.get("yard_sections")
	if saved is Dictionary:
		for key in sections:
			var part = saved.get(key)
			if part is Dictionary and part.get("broken") == true:
				sections[key] = part
	return {"hp": ship["hp"], "maxHp": full, "sec": sections}


func preview_repair(projected: Dictionary = {}) -> void:
	if is_instance_valid(_fx):
		var damage := _damage if projected.is_empty() else damage_snapshot(projected, _damage["maxHp"])
		_fx.sync_ship(_ship_key, damage)


func _gui_input(event: InputEvent) -> void:
	if not _gantry or not installed: return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
		_rest = ORBIT_REST
		accept_event()
	elif event is InputEventMouseMotion and _dragging:
		_pivot.rotation_degrees.y -= event.relative.x * 0.35
		_pitch = clampf(_pitch + event.relative.y * 0.27, 4.0, 44.0)
		_frame()
		accept_event()


func _process(dt: float) -> void:
	if not is_visible_in_tree(): return
	if not _gantry:
		if spin and _pivot != null:
			_pivot.rotation_degrees.y = wrapf(_pivot.rotation_degrees.y + TURN_DEG_PER_S * dt, -180.0, 180.0)
		return
	if _dragging and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_dragging = false
		_rest = ORBIT_REST
	if _fx != null: _fx.step(dt)
	_rest = maxf(0.0, _rest - dt)
	if _pivot != null and spin and not _dragging and _rest == 0.0:
		_pivot.rotation_degrees.y = fposmod(_pivot.rotation_degrees.y + GANTRY_TURN * dt, 360.0)
