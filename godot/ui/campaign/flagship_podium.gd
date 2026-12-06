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
var _env: Environment
var _key: DirectionalLight3D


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
	if installed and Look.post_fx_enabled("DOF"):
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
	# Issue 3136: the bay sits in the game's own sky under the battle's lights, not a flat colour box under flat ambient.
	var world = World.new(); _vp.add_child(world)
	var env = WorldEnvironment.new(); var e = Environment.new()
	env.environment = e; world.add_child(env)
	var key = DirectionalLight3D.new(); key.name = "BayKey"; world.add_child(key)
	var fill = DirectionalLight3D.new(); fill.name = "BayFill"; world.add_child(fill)
	Look.apply(e, key, fill, {"quality": "high"})
	_env = e
	_key = key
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
	# Issue 3136 (Neon, PR 3149): a docked ship's drives are cold. ShipView's guessed stern glows are HDR billboards
	# placed by hull length, not at the nozzles, and the battle glow bloomed them into a white flare off the stern.
	# The hull's own baked nozzle emission stays.
	view.fx_engines = true
	for glow: Sprite3D in view.engines:
		glow.hide()
	_bounds = _mesh_bounds(view)
	_pivot.rotation_degrees.y = GANTRY_YAW
	var L = float(view.L)
	var camera = Camera3D.new(); world.add_child(camera)
	camera.fov = 30.0; camera.keep_aspect = Camera3D.KEEP_HEIGHT
	camera.look_at_from_position(Vector3(0, L * 0.55, L * 1.9), Vector3(0, -L * 0.04, 0)); camera.current = true
	_camera = camera
	_build_gantry(world)
	world.build_hollow_sun_backdrop(e, _bounds.get_center() + _bounds.get_longest_axis_size() * Vector3(1.6, 2.6, -9.0), _bounds.get_longest_axis_size() * 0.4 / 15.0)
	# The bay looks through a narrow lens, so the backdrop's stars read large and dense behind the frame: thin them.
	if e.sky != null and e.sky.sky_material is ShaderMaterial:
		(e.sky.sky_material as ShaderMaterial).set_shader_parameter("star_k", 0.5)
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


const MapSystem := preload("res://ui/campaign/map3d_system.gd")
const MapProps := preload("res://ui/campaign/map3d_props.gd")
const BAY_SHIP := 5.2   # the hull's length in the campaign map's shipyard (map3d.gd _hull(.., "Cruiser", 5.2))


func _build_gantry(world: Node3D) -> void:
	# Issue 3136 (Ryan, Dec 6: "shipyard background is still bugged"): the bay is the campaign map's shipyard stop,
	# built from the same kit parts (map3d_props.gd truss, plated modules, floodlights, running lights) in the map's
	# own units and scaled to the hull. The camera looks in from the open front; the structure stands behind, beside
	# and above the hull, and the sky shows through the frame. No floor slab: it filled the view as a flat grey plane.
	var sys = MapSystem.new()
	sys.rng = RandomNumberGenerator.new(); sys.rng.seed = 2080
	sys.q = 1.0
	var props = MapProps.new(sys)
	var k := _bounds.get_longest_axis_size() / BAY_SHIP
	var bay := Node3D.new()
	bay.name = "ShipyardBay"
	bay.position = _bounds.get_center()
	bay.scale = Vector3.ONE * k
	world.add_child(bay)
	# The map draws this frame far off under a dim sun; up close under the battle key it needs a darker steel to hold its value.
	var base := Color(0.2, 0.21, 0.23)
	var accent := Color("#c9893f")
	var frame = props.hull_mat(base, accent, 5.0, 0.0, 0.55)
	var plate = props.hull_mat(base.lerp(Color(0.55, 0.55, 0.56), 0.25), accent, 1.6, 0.12, 0.35)
	var tower = props.hull_mat(base.lerp(Color(0.55, 0.55, 0.56), 0.25), accent, 1.4, 0.35, 0.35)
	var module = props.hull_mat(base, accent, 1.6, 0.3, 0.35)
	var floor_y := -1.7
	var top := 4.6
	var back := -3.6
	var front := -0.6
	var side := 4.4
	# the back gantry: five posts, rails at the deck, mid level and top
	for i in 5:
		var x := -side + i * side * 0.5
		props.truss(bay, Vector3(x, floor_y, back), Vector3(x, top, back), 0.34, frame, 6)
	for y in [floor_y, floor_y + 3.1, top]:
		props.truss(bay, Vector3(-side, y, back), Vector3(side, y, back), 0.3, frame)
	# the side frames and the overhead: posts down each side, longitudinal rails, cross girders over the bay
	for sx in [-1.0, 1.0]:
		for z in [back, (back + front) * 0.5, front]:
			props.truss(bay, Vector3(sx * side, floor_y, z), Vector3(sx * side, top, z), 0.3, frame, 6)
		props.truss(bay, Vector3(sx * side, top, back), Vector3(sx * side, top, front), 0.3, frame)
		props.truss(bay, Vector3(sx * side, floor_y, back), Vector3(sx * side, floor_y, front), 0.3, frame)
	for z in [back + 1.0, front]:
		props.truss(bay, Vector3(-side, top, z), Vector3(side, top, z), 0.26, frame)
	# the slipway under the hull: keel rails back to the gantry and a plated cradle on short trestles
	for sx in [-0.9, 0.9]:
		props.truss(bay, Vector3(sx, floor_y, back), Vector3(sx, floor_y, 0.0), 0.24, frame)
	props.part(bay, props.box(2.6, 0.22, 1.1), plate, Vector3(0, floor_y + 0.55, 0))
	for sx in [-0.9, 0.9]:
		props.truss(bay, Vector3(sx, floor_y, 0), Vector3(sx, floor_y + 0.45, 0), 0.22, frame, 1)
	# built structure, so the yard reads as a facility and not a wireframe: a control tower with lit windows at each
	# end of the back gantry, a service module along it, a catwalk at its foot and plating going onto the frame
	for sx in [-1.0, 1.0]:
		props.part(bay, props.box(0.8, top - floor_y + 0.6, 0.9), tower, Vector3(sx * (side + 0.5), (top + floor_y + 0.6) * 0.5, back))
		props.light(bay, Vector3(sx * (side + 0.5), top + 0.75, back), Color(1.0, 0.3, 0.25), 0.4)
	props.part(bay, props.box(5.6, 0.6, 0.6), module, Vector3(-0.8, floor_y + 3.1, back - 0.45))
	props.part(bay, props.box(side * 2.0, 0.08, 0.7), plate, Vector3(0, floor_y + 0.02, back + 0.45))
	for i in 3:
		props.part(bay, props.box(1.2, 0.06, 0.9), plate, Vector3(-side * 0.6 + i * side * 0.6, top + 0.05, back + 0.6))
	# a crane trolley on the overhead with its hoist down toward the work
	var cx := 1.3
	props.part(bay, props.box(0.5, 0.3, 1.6), props.hull_mat(accent.darkened(0.2), base, 2.5, 0.0, 0.3), Vector3(cx, top - 0.2, (back + front) * 0.5))
	props.beam(bay, Vector3(cx, top - 0.3, (back + front) * 0.5), Vector3(cx, 1.6, (back + front) * 0.5), 0.04, frame)
	# amber running lights along the top rail
	for i in 3:
		props.light(bay, Vector3(-side + side * i, top + 0.18, back), Color(1.0, 0.6, 0.15), 0.35)
	# floodlights on the frame onto the hull, the map's work lights; the lamps sit in world units so their reach is right
	for spot_at: Vector3 in [Vector3(-side, top, back), Vector3(side, top, back), Vector3(-side, top, front), Vector3(side, top, front)]:
		props.light(bay, spot_at, Color(1.0, 0.93, 0.8), 0.55)
		var lamp := SpotLight3D.new()
		lamp.light_color = Color(1.0, 0.9, 0.76)
		lamp.light_energy = 0.6
		lamp.spot_range = 11.0 * k
		lamp.spot_angle = 30.0
		lamp.spot_attenuation = 0.8
		lamp.shadow_enabled = false
		world.add_child(lamp)
		var from: Vector3 = bay.transform * spot_at
		lamp.transform = Transform3D(Basis.looking_at((_bounds.get_center() - from).normalized(), Vector3.UP), from)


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
