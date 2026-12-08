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
var _bay_world: Node3D
var _bay_root: Node3D
var _bay_side := 0.0
var _bay_top := 0.0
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
	_bay_world = world
	_build_gantry(world)
	# Issue 3136 r2 (Neon look r1): the battle sky behind the bay, built once the bay is on screen (the sky bake needs the
	# tree). The page builds off-tree, so wait for it.
	var run: Dictionary = C.RUN if C.RUN is Dictionary else {}
	if world.is_node_ready():
		_bay_sky(world, e, run)
	else:
		world.ready.connect(_bay_sky.bind(world, e, run), CONNECT_ONE_SHOT)
	_frame()
	resized.connect(_frame)
	if ship.has("hp"):
		_install_damage(world, view, ship, float(C.derive(ship)["maxHp"]))
	set_process(spin or _fx != null)


func _bay_sky(world, e: Environment, run: Dictionary) -> void:
	# The sky's Hollow Sun sits up and to the right of the hull at the resting pitch, behind the open gantry top.
	var tilt := deg_to_rad(_pitch)
	var forward := -Vector3(0.0, sin(tilt), cos(tilt))
	var right := forward.cross(Vector3.UP).normalized()
	var up := right.cross(forward)
	var sun_dir := (forward + right * 0.2 + up * 0.15).normalized()
	world.build_bay_sky(e, run, sun_dir, 0.0)
	# Star and sun sizes follow this lens: the sky's pixel angle is set for the battle's 45 degree view, and the bay's
	# 30 degree view drew every star half again too big (Neon: "snowstorm" stars).
	if e.sky != null and e.sky.sky_material is ShaderMaterial and is_instance_valid(_camera):
		(e.sky.sky_material as ShaderMaterial).set_shader_parameter("px", deg_to_rad(_camera.fov) / 1080.0)


## Captures check this after the wait: the bay's sky nebula map is installed (a failed bake leaves the player-facing
## fallback sky, which must not pass as a capture of the real one).
func sky_installed() -> bool:
	if _vp == null: return false
	for child in _vp.get_children():
		if child is World and child._sky_mat != null:
			return float(child._sky_mat.get_shader_parameter("has_neb")) > 0.5
	return false


## Captures wait on this: the bay's sky nebula is still baking.
func sky_pending() -> bool:
	if _vp == null: return false
	for child in _vp.get_children():
		if child is World and int(child.pending_bakes) > 0: return true
	return false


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
	# Issue 3136 r3 (Neon r2b): a wide bay column (PR 3229, 1044x771) moved the camera in until the overhead left the
	# picture. The pull-back now stops at a 1.05 wide frame, which still lets the hull fill the bay (the gantry test's 60%),
	# and the gantry is rebuilt to that frame: wider, and its overhead lower, so the frame stays in view at any width.
	var aspect := size.x / maxf(size.y, 1.0)
	var fit := clampf(aspect, BAY_ASPECT, BAY_FIT_MAX)
	var distance := framing_distance(_bounds, fit, _camera.fov, _pitch)
	var side := BAY_SIDE * maxf(aspect, BAY_ASPECT) / fit
	var top := BAY_TOP * BAY_ASPECT / fit
	if is_instance_valid(_bay_world) and (absf(side - _bay_side) > 0.2 or absf(top - _bay_top) > 0.1):
		_build_gantry(_bay_world, side, top)
	var tilt := deg_to_rad(_pitch)
	_camera.near = distance * 0.01
	_camera.far = distance * 12.0
	_camera.look_at_from_position(_bounds.get_center() + Vector3(0, sin(tilt), cos(tilt)) * distance, _bounds.get_center())


const BAY_KIT_PATH := "res://assets/shipyard/shipyard_bay_kit.glb"
const BAY_SHIP := 5.2   # the hull's length in the campaign map's shipyard (map3d.gd _hull(.., "Cruiser", 5.2))
const BAY_ASPECT := 0.816   # the bay view's portrait shape the frame was composed for (611x749)
const BAY_SIDE := 3.0   # half width of the gantry at that shape, in map units
const BAY_TOP := 3.1   # height of the overhead above the hull's centre at that shape
const BAY_FIT_MAX := 1.05   # the widest frame the camera pulls back for; wider bays widen the gantry instead

static var _bay_kit_cache := {}


static func clear_static() -> void:
	_bay_kit_cache.clear()


static func _bay_kit() -> Dictionary:
	if not _bay_kit_cache.is_empty():
		return _bay_kit_cache
	var scene_root: Node = null
	if ResourceLoader.exists(BAY_KIT_PATH):
		var packed := load(BAY_KIT_PATH)
		if packed is PackedScene:
			scene_root = (packed as PackedScene).instantiate()
	elif FileAccess.file_exists(BAY_KIT_PATH):
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_buffer(FileAccess.get_file_as_bytes(BAY_KIT_PATH), "", state) == OK:
			scene_root = doc.generate_scene(state)
	if scene_root == null:
		push_error("flagship_podium: missing shipyard bay kit at " + BAY_KIT_PATH)
		return _bay_kit_cache
	for node in scene_root.find_children("*", "MeshInstance3D", true, false):
		var src := node as MeshInstance3D
		if src == null or src.mesh == null:
			continue
		var mesh := src.mesh.duplicate() as Mesh
		var mats: Array = []
		for i in mesh.get_surface_count():
			var mat: Material = src.get_active_material(i)
			if mat != null:
				mat = Look.hull(mat, "voidsworn", true)
				if mat is BaseMaterial3D and (mesh.surface_get_format(i) & Mesh.ARRAY_FORMAT_COLOR) != 0:
					(mat as BaseMaterial3D).vertex_color_use_as_albedo = true
				mesh.surface_set_material(i, mat)
			mats.append(mat)
		_bay_kit_cache[String(src.name)] = {"mesh": mesh, "mats": mats}
	scene_root.free()
	return _bay_kit_cache


static func _bay_part(parent: Node3D, kit: Dictionary, part_name: String, pos: Vector3, scale_v := Vector3.ONE, basis_v := Basis.IDENTITY) -> MeshInstance3D:
	var entry: Dictionary = kit.get(part_name, {})
	if entry.is_empty():
		return null
	var mi := MeshInstance3D.new()
	mi.name = part_name
	mi.mesh = entry["mesh"]
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mi.transform = Transform3D(basis_v * Basis.from_scale(scale_v), pos)
	parent.add_child(mi, true)
	return mi


static func _bay_batch_add(batches: Dictionary, part_name: String, pos: Vector3, scale_v := Vector3.ONE, basis_v := Basis.IDENTITY) -> void:
	if not batches.has(part_name):
		batches[part_name] = []
	(batches[part_name] as Array).append(Transform3D(basis_v * Basis.from_scale(scale_v), pos))


static func _bay_flush_batches(parent: Node3D, kit: Dictionary, batches: Dictionary) -> void:
	# Batch repeated authored kit segments (trusses, joints, keel rails, walkways) into one MultiMeshInstance3D per part.
	for part_name: String in batches:
		var entry: Dictionary = kit.get(part_name, {})
		var xfs: Array = batches[part_name]
		if entry.is_empty() or xfs.is_empty():
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = entry["mesh"]
		mm.instance_count = xfs.size()
		for i in xfs.size():
			mm.set_instance_transform(i, xfs[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = part_name + "_batch"
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		mmi.layers |= Look.RIM_SOFT_LAYER
		parent.add_child(mmi)


static func _bay_span(parent: Node3D, kit: Dictionary, part_name: String, a: Vector3, b: Vector3, width: float, base_w := 0.26, bays := -1, batches: Dictionary = {}) -> void:
	# Tile an authored unit-length member (local -Z along the run) from a to b so diagonal braces stay at true pitch.
	var d := b - a
	var span := d.length()
	if span < 0.01:
		return
	var count := bays if bays > 0 else maxi(1, int(round(span / (width * 2.4))))
	var seg_len := span / float(count)
	var axis := d / span
	var up := Vector3.UP if absf(axis.dot(Vector3.UP)) < 0.94 else Vector3.RIGHT
	var basis_v := Basis.looking_at(axis, up)
	var ws := width / base_w
	var scale_v := Vector3(ws, ws, seg_len)
	for i in count:
		var mid := a.lerp(b, (float(i) + 0.5) / float(count))
		if batches != null and not batches.is_empty() or part_name in ["bay_truss_unit", "bay_keel_rail"]:
			_bay_batch_add(batches, part_name, mid, scale_v, basis_v)
		else:
			_bay_part(parent, kit, part_name, mid, scale_v, basis_v)


func _build_gantry(world: Node3D, side := BAY_SIDE, top := BAY_TOP) -> void:
	# Issue 3296 (R362, RULEBOOK 6.9a): authored Blender bay kit in the Sunward ship finish, placed at the exact
	# layout positions passed in issue 3136 (look_3136_r3.md). No map3d_props.gd BoxMesh truss or slab remains.
	var kit := _bay_kit()
	var k := _bounds.get_longest_axis_size() / BAY_SHIP
	if is_instance_valid(_bay_root):
		_bay_root.free()
	_bay_side = side
	_bay_top = top
	_bay_root = Node3D.new()
	_bay_root.name = "ShipyardBayRoot"
	world.add_child(_bay_root)
	var bay := Node3D.new()
	bay.name = "ShipyardBay"
	bay.position = _bounds.get_center()
	bay.scale = Vector3.ONE * k
	_bay_root.add_child(bay)
	var batches := {}
	var floor_y := -1.7
	var back := -3.6
	var near := 4.6   # the slipway runs on toward the camera and out of the bottom of the frame
	var mid_y := floor_y + (top - floor_y) * 0.56
	# the back gantry: five posts, rails at the deck, mid level and top, with bolted intersection joints
	for i in 5:
		var x := -side + i * side * 0.5
		_bay_span(bay, kit, "bay_truss_unit", Vector3(x, floor_y, back), Vector3(x, top, back), 0.30, 0.26, 5, batches)
		for jy: float in [floor_y, mid_y, top]:
			var js := Vector3(0.88, 0.70, 0.88) if is_equal_approx(jy, top) else Vector3.ONE * 0.95
			_bay_batch_add(batches, "bay_truss_joint", Vector3(x, jy, back), js)
	for y: float in [floor_y, mid_y, top]:
		_bay_span(bay, kit, "bay_truss_unit", Vector3(-side, y, back), Vector3(side, y, back), 0.26, 0.26, -1, batches)
	# the side frames: a post each side at mid bay, the overhead rails running forward over the hull, cross girders
	for sx in [-1.0, 1.0]:
		_bay_span(bay, kit, "bay_truss_unit", Vector3(sx * side, floor_y, -1.0), Vector3(sx * side, top, -1.0), 0.26, 0.26, 5, batches)
		_bay_span(bay, kit, "bay_truss_unit", Vector3(sx * side, top, back), Vector3(sx * side, top, 1.6), 0.26, 0.26, -1, batches)
		_bay_batch_add(batches, "bay_truss_joint", Vector3(sx * side, top, -1.0), Vector3.ONE * 0.90)
		_bay_batch_add(batches, "bay_truss_joint", Vector3(sx * side, top, 1.2), Vector3.ONE * 0.85)
	for z: float in [-1.0, 1.2]:
		_bay_span(bay, kit, "bay_truss_unit", Vector3(-side, top, z), Vector3(side, top, z), 0.22, 0.26, -1, batches)
	# the slipway deck: heavy keel track rails, cross trusses and tiled ribbed walkways so nothing ends in mid air
	var rails := [-side, -0.9, 0.0, 0.9, side]
	if side > 4.2:
		rails.append_array([-(side + 0.9) * 0.5, (side + 0.9) * 0.5])
	for sx: float in rails:
		_bay_span(bay, kit, "bay_keel_rail", Vector3(sx, floor_y, back), Vector3(sx, floor_y, near), 0.24, 0.26, -1, batches)
	for z: float in [back, -1.0, 0.0, 1.4, 3.8]:
		_bay_span(bay, kit, "bay_truss_unit", Vector3(-side, floor_y, z), Vector3(side, floor_y, z), 0.22, 0.26, -1, batches)
	var nw_back := maxi(1, int(round(side * 2.0)))
	var back_seg := (side * 2.0) / float(nw_back)
	for i in nw_back:
		var wx := -side + (float(i) + 0.5) * back_seg
		_bay_batch_add(batches, "bay_walkway_panel", Vector3(wx, floor_y + 0.16, back + 0.5), Vector3(back_seg, 1.0, 0.72))
	var nw_side := maxi(1, int(round(near - back)))
	var side_seg := (near - back) / float(nw_side)
	for sx in [-1.0, 1.0]:
		for i in nw_side:
			var wz := back + (float(i) + 0.5) * side_seg
			_bay_batch_add(batches, "bay_walkway_panel", Vector3(sx * (side - 0.55), floor_y + 0.16, wz), Vector3(0.58, 1.0, side_seg))
	_bay_flush_batches(bay, kit, batches)
	# the cradle: geared turntable with keel chocks and rim lamps on a fluted pedestal and four hydraulic struts,
	# bolted to the armored deck pad over the inner keel rails and center spine
	var keel := -_bounds.size.y * 0.5 / k
	var table_y := keel - 0.07
	var pad_y := floor_y + 0.17
	_bay_part(bay, kit, "bay_deck_pad", Vector3(0.0, pad_y, 0.0))
	_bay_part(bay, kit, "bay_turntable", Vector3(0.0, table_y, 0.0))
	_bay_part(bay, kit, "bay_pedestal", Vector3(0.0, (table_y + pad_y) * 0.5, 0.0), Vector3(1.0, maxf(0.15, table_y - pad_y), 1.0))
	for a in 4:
		var d := Vector3(cos(PI * 0.25 + a * PI * 0.5), 0.0, sin(PI * 0.25 + a * PI * 0.5))
		var foot := Vector3(signf(d.x) * 0.90, pad_y + 0.06, signf(d.z) * 0.75)
		_bay_span(bay, kit, "bay_strut", Vector3(0.0, table_y - 0.08, 0.0) + d * 0.75, foot, 0.10, 0.10, 1)
	# plated control towers with lit windows and caged red beacons mounted on the outboard front roof crown (clear of overhead rails)
	var tower_h := maxf(1.0, top - floor_y - 0.2)
	for sx in [-1.0, 1.0]:
		_bay_part(bay, kit, "bay_control_tower",
			Vector3(sx * (side + 0.45), (top + floor_y - 0.2) * 0.5, back - 0.1),
			Vector3(sx, tower_h / 4.0, 1.0))
		_bay_part(bay, kit, "bay_beacon_red",
			Vector3(sx * (side + 0.62), top - 0.05, back + 0.18),
			Vector3.ONE * 0.88)
	_bay_part(bay, kit, "bay_service_module", Vector3(-0.9, mid_y, back - 0.4))
	for i in 3:
		_bay_part(bay, kit, "bay_roof_plate", Vector3(-side * 0.6 + i * side * 0.6, top + 0.05, back + 0.7))
	# overhead bridge crane trolley, twin hoist cables, and armored docking grapple block (clear of the Hollow Sun)
	var cx := 1.3
	var hoist_top := top - 0.30
	var hoist_bot := top * 0.40
	_bay_part(bay, kit, "bay_crane_trolley", Vector3(cx, top - 0.20, -1.0))
	_bay_part(bay, kit, "bay_hoist_cable", Vector3(cx, (hoist_top + hoist_bot) * 0.5, -1.0), Vector3(1.0, maxf(0.1, hoist_top - hoist_bot), 1.0))
	_bay_part(bay, kit, "bay_crane_hook", Vector3(cx, hoist_bot - 0.08, -1.0))
	# caged amber running lights seated flush on the top back rail joints so full domes and cage caps sit cleanly inside frame
	for i in 3:
		_bay_part(bay, kit, "bay_beacon_amber",
			Vector3(-side + side * i, top + 0.125, back),
			Vector3(0.72, 0.48, 0.72))
	# swiveled work floodlight housings (rear pair bolted to the inner rear corner posts below the overhead cross-girders
	# so no bright lens pokes through the overhead truss lattice) and SpotLight3D beams illuminating the hull
	var flood_heads: Array[Vector3] = [
		Vector3(-side + 0.16, top - 0.88, back + 0.14),
		Vector3(side - 0.16, top - 0.88, back + 0.14),
		Vector3(-side, top - 0.15, 1.2),
		Vector3(side, top - 0.15, 1.2),
	]
	for head_pos: Vector3 in flood_heads:
		var head_dir := (Vector3.ZERO - head_pos).normalized()
		_bay_part(bay, kit, "bay_floodlight", head_pos, Vector3.ONE, Basis.looking_at(head_dir, Vector3.UP))
	for spot_at: Vector3 in [Vector3(-side, top, back), Vector3(side, top, back), Vector3(-side, top, 1.2), Vector3(side, top, 1.2)]:
		var lamp := SpotLight3D.new()
		lamp.light_color = Color(1.0, 0.9, 0.76)
		lamp.light_energy = 0.6
		lamp.spot_range = 11.0 * k
		lamp.spot_angle = 30.0
		lamp.spot_attenuation = 0.8
		lamp.shadow_enabled = false
		_bay_root.add_child(lamp)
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
	_fx.set_engine(_ship_key, 0.0)   # issue 3136 r2 (Neon r1 note 4): a damaged ship in the yard keeps cold drives too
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
