extends Control
# One live hull view, two stages.
# C37 A podium (issue 1406): the live flagship in three-quarter light with the battle's Hollow Sun behind it.
# SY-A Gantry (issue 2080): the shipyard bay. Drag to orbit; the last battle's wear shows on the hull.
# With no installed hull, both keep the KEEL silhouette. Reduce motion holds the hull still.
const Ship = preload("res://render/ship_view.gd")
const HT = preload("res://render/hull_table.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const World = preload("res://world/world.gd")
const Look = preload("res://render/look.gd")
const Portrait = preload("res://ui/campaign/fleet_portrait.gd")
const CameraRig = preload("res://render/camera_rig.gd")
const Fx := preload("res://fx/fx.gd")
const TURN_DEG_PER_S := 4.0
const START_YAW := 40.0
const DRIVE_LEVEL := 0.82
const GANTRY_YAW := -23.0
const GANTRY_TURN := 6.0
const ORBIT_REST := 2.5
const SILHOUETTE_INSET := 24.0
const OUTLINE_INSET_V := 40.0
const BAY_FRAME_LAYER := 1 << 10   # layer 11: bay kit receives light and BayKey shadows, excluded from BaySpot shadow_caster_mask
var code := ""
var installed := false
var spin := true
var _pivot: Node3D
var _vp: SubViewport
var _camera: Camera3D
var _dof_tween: Tween
var _fit_horizontal := 0.0
var _fit_vertical := 0.0
var _fit_depth := 0.0       # how far the hull's middle sits in front of the camera
var _focus_x := -1.0        # px across the stage where the hull stands; below 0 is the stage's middle
var _gantry := false
var _bounds := AABB()
var _pitch := 18.0
var _dragging := false
var _rest := 0.0
var _fx: Node3D
var _ship_key := ""
var _damage := {}
var _env: Environment
var _bay_quality := "max"
var _bay_world: Node3D
var _bay_root: Node3D
var _bay_side := 0.0
var _bay_top := 0.0
var _bay_dirty := true
var _key: DirectionalLight3D
var _fill: DirectionalLight3D
var _softbox: AreaLight3D
var _base_key_energy := 0.0
var _base_fill_energy := 0.0
var _bay_fac := "sunward"
var _bay_kit_id := "industrial"
var _outline: TextureRect
var _silhouette: TextureRect   # the podium's stand-in when no hull model is installed
var _gantry_assets := {} # At most the selected hull and the last offer, held across a swap.


func setup(C, ship: Dictionary, accent: Color, still := false, gantry := false) -> void:
	if gantry:
		show_gantry_ship(C, ship, accent, still)
	# CampaignUI assembles the page off-tree. Wait before using camera or nozzle world transforms.
	elif is_node_ready():
		_build(C, ship, accent, still)
	else:
		ready.connect(_build.bind(C, ship, accent, still), CONNECT_ONE_SHOT)


func _player_settings() -> Dictionary:
	var tree: SceneTree = get_tree() if is_inside_tree() else Engine.get_main_loop() as SceneTree
	var shell: Node = tree.root.get_node_or_null("Main") if tree != null and tree.root != null else null
	return shell.settings if shell != null and "settings" in shell and shell.settings is Dictionary else {}

func _podium_quality() -> String:
	if RenderingServer.get_current_rendering_method() == "gl_compatibility": return "low"
	var preset := str(_player_settings().get("quality", "max")).to_lower()
	return preset if preset in ["low", "medium", "high", "max"] else "max"

func _sync_c37_sky_px() -> void:
	if _gantry or _env == null or _env.sky == null or not (_env.sky.sky_material is ShaderMaterial) or not is_instance_valid(_camera): return
	var vp_h := float(_vp.size.y) if is_instance_valid(_vp) and _vp.size.y > 0 else size.y
	(_env.sky.sky_material as ShaderMaterial).set_shader_parameter("px", deg_to_rad(_camera.fov) / maxf(vp_h, 720.0))

func _apply_c37_quality(quality: String, calm: bool) -> void:
	var hi_q := quality in ["high", "max"]
	if is_instance_valid(_vp): _vp.msaa_3d = Viewport.MSAA_4X if hi_q else (Viewport.MSAA_2X if quality == "medium" else Viewport.MSAA_DISABLED)
	if _env != null:
		_env.glow_enabled = hi_q
		if hi_q:
			_env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN; _env.glow_hdr_threshold = 1.15 if calm else 1.0
			_env.glow_hdr_scale = 2.0; _env.glow_intensity = 0.24 if calm else 0.40
			_env.glow_strength = 0.85 if calm else 0.95; _env.glow_bloom = 0.0
			for lv in 7: _env.set_glow_level(lv, [0.0, 0.55, 0.85, 0.35, 0.0, 0.0, 0.0][lv])
		if _env.sky != null: _env.sky.radiance_size = World.SKY.battle_radiance_size(quality)
	if is_instance_valid(_key):
		_key.shadow_enabled = hi_q
		if hi_q:
			_key.shadow_bias = float(Look.v2_of("bias")); _key.shadow_normal_bias = float(Look.v2_of("normal_bias"))
			_key.shadow_blur = float(Look.v2_of("shadow_blur")); _key.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	if is_instance_valid(_softbox): _softbox.visible = quality != "low"

func refresh_quality() -> void:
	var q := _podium_quality()
	if _gantry:
		if _env != null and is_instance_valid(_key) and is_instance_valid(_fill): _apply_bay_quality(q); _apply_bay_lighting(_bay_fac)
	else: _apply_c37_quality(q, bool(_player_settings().get("reduce_flashing", false)))


func _build(C, ship: Dictionary, accent: Color, still: bool) -> void:
	_stop_dof()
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
	var quality := _podium_quality()
	var calm := bool(_player_settings().get("reduce_flashing", false))

	var box := SubViewportContainer.new()
	box.stretch = true
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_vp = SubViewport.new()
	_vp.own_world_3d = true
	_vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	box.add_child(_vp)
	var world := World.new()
	_vp.add_child(world)
	var env := WorldEnvironment.new()
	var e := Portrait.preview_environment()
	_env = e
	env.environment = e
	world.add_child(env)

	var key := DirectionalLight3D.new()
	key.name = "ThreeQuarterKey"
	world.add_child(key)
	_key = key
	var rim := DirectionalLight3D.new()
	world.add_child(rim)
	Look.apply_ship_stage_env(e, key, rim, 42.0)   # issue 4440: one rig on every ship picture
	rim.shadow_enabled = false
	rim.light_color = Color.WHITE.lerp(accent, 0.42)
	_softbox = _make_studio_softbox(world, Color(1.0, 0.96, 0.90).lerp(accent, 0.15), 1.45, 1.55)
	_apply_c37_quality(quality, calm)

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
	_aim_studio_softbox(center, center + Vector3(length * 0.15, length * 0.72, length * 0.58),
		Vector2(length * 0.95, length * 0.24), length * 3.8)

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
	_fit_depth = -local_center.z
	_fit_vertical = tan(deg_to_rad(13.0))
	for y in [-half_height, half_height]:
		for z in [-footprint, footprint]:
			var extent := _camera.to_local(center + Vector3(0.0, y, z))
			_fit_vertical = maxf(_fit_vertical, absf(extent.y / extent.z) / 0.94)
	if not resized.is_connected(_fit_camera):
		resized.connect(_fit_camera)
	_fit_camera()
	# Frame the hole above and past the ship. Its disc may bleed out of the stage, but not into the refit column.
	var star_center := _camera.to_global(length * Vector3(0.69, 0.93, -8.0))
	world.build_hollow_sun_backdrop(e, star_center, length * 0.52 / 15.0, quality)
	_sync_c37_sky_px()
	if installed and Look.post_fx_opt_in("DOF"): # stays opt in outside the battle (issue 3062)
		# Keep the whole turning hull sharp. The live star is the distant subject of the optional blur.
		var lens := CameraRig.far_dof(-local_center.z, Vector2(footprint, half_height).length())
		lens.dof_blur_far_enabled = true
		_camera.attributes = lens
		if still:
			lens.dof_blur_amount = CameraRig.DOF_AMOUNT
		else:
			_dof_tween = create_tween()
			_dof_tween.tween_property(lens, "dof_blur_amount", CameraRig.DOF_AMOUNT, CameraRig.DOF_ENTER_S)
	set_process(installed and spin)


# Stands the hull over `x` (px across the stage) instead of the stage's middle (issue 4597: ultrawide windows). Below 0 puts it
# back in the middle, which a kept podium needs when its window stops being ultrawide.
func aim_over(x: float) -> void:
	_focus_x = x
	if _camera != null:   # not built yet: the build fits the camera itself
		_fit_camera()


func _ui_k() -> float:
	var vs: Vector2 = get_viewport_rect().size if is_inside_tree() else size
	return UiScale.k_for(vs if vs.y > 0.0 else (size if size.y > 0.0 else Vector2(1920.0, 1080.0)))

func _sync_outline_offsets() -> void:
	if not is_instance_valid(_outline): return
	var k := _ui_k(); var ox := float(UiScale.px(SILHOUETTE_INSET, k)); var oy := float(UiScale.px(OUTLINE_INSET_V, k))
	_outline.offset_left = ox; _outline.offset_right = -ox; _outline.offset_top = oy; _outline.offset_bottom = -oy

func _enter_tree() -> void: _sync_outline_offsets()


func _fit_camera() -> void:
	if size.x > 0.0 and size.y > 0.0:
		var at := clampf(_focus_x, 1.0, size.x - 1.0) if _focus_x >= 0.0 else size.x * 0.5
		var shift := at - size.x * 0.5
		# The turn must fit the nearer side of the stage, so a shifted hull never leaves it.
		var aspect := 2.0 * minf(at, size.x - at) / size.y
		_camera.fov = rad_to_deg(2.0 * atan(maxf(_fit_vertical, _fit_horizontal / aspect)))
		_camera.h_offset = -shift / (size.y * 0.5) * _fit_depth * tan(deg_to_rad(_camera.fov) * 0.5)
		if is_instance_valid(_silhouette):
			var ox := float(UiScale.px(SILHOUETTE_INSET, _ui_k()))
			_silhouette.offset_left = ox + maxf(0.0, shift * 2.0); _silhouette.offset_right = -ox + minf(0.0, shift * 2.0)
		_sync_c37_sky_px()


func _light_engines(view: Ship) -> void:
	# A4 glows sit at the authored engine exits, never on a fin or on an edited hull material.
	# Legacy hulls keep the battle renderer's stern glows.
	view.set_fallback_drive(DRIVE_LEVEL)
	if not _place_nozzle_glows(view, false):
		return
	for engine: Sprite3D in view.engines:
		engine.hide()


func _place_nozzle_glows(view: Ship, sunward_bay: bool) -> bool:
	var nozzles := view.hull.find_children("hp_eng*", "Node3D", true, false)
	if nozzles.is_empty():
		return false
	var sunward: bool = view.fac == "sunward"
	var sunward_tex: Texture2D = Ship.sunward_throat_texture() if sunward else null
	if sunward:
		if sunward_tex == null or sunward_tex.get_width() <= 0:
			return false
		# Hide ShipView's own recessed nozzle glows so podium/gantry owns one single recessed throat sprite per bell.
		for raw_g in view.nozzle_glows:
			if is_instance_valid(raw_g):
				var gs := raw_g as Sprite3D
				if gs != null:
					gs.hide()
	elif view.engines.is_empty():
		return false
	var template: Sprite3D = null if sunward else view.engines[0]
	for node in nozzles:
		var nozzle := node as Node3D
		if nozzle == null or String(nozzle.name).begins_with("fx_"):
			continue
		if not nozzle.global_transform.is_finite():
			continue
		var out := -nozzle.global_basis.z
		var k := out.length()
		if not out.is_finite() or not is_finite(k):
			continue
		var out_dir := out / k if k > 1e-6 else Vector3(-1.0, 0.0, 0.0)
		if not out_dir.is_finite():
			continue
		var extras_raw: Variant = nozzle.get_meta("extras", {})
		var extras: Dictionary = extras_raw as Dictionary if extras_raw is Dictionary else {}
		var radius := Ship.nozzle_float(extras, nozzle, "radius", 0.0) * k
		if not is_finite(radius):
			radius = 0.0
		if sunward:
			# Issue 3140 (RULEBOOK 6.9a): authored RTX 5080 Cycles recessed coal-bed furnace throat inside the bell
			# (strictly inside the dark iron rim, never duplicating _glow_tex or throwing a white HDR stern flare).
			var inner_r := Ship.nozzle_float(extras, nozzle, "inner_r", 0.0) * k
			if not is_finite(inner_r) or inner_r <= 0.0:
				inner_r = radius * 0.50
			var recess := Ship.nozzle_float(extras, nozzle, "recess", -1.0) * k
			if not is_finite(recess) or recess < 0.0:
				recess = radius * 0.44
			var diameter := clampf(inner_r * 1.9, view.L * 0.016, maxf(view.L * 0.016, minf(radius * 1.48, view.L * 0.062) if radius > 0.0 else view.L * 0.036))
			var px_size := diameter / float(sunward_tex.get_width())
			var inset := minf(recess * 0.40, view.L * 0.012) if radius > 0.0 else 0.0
			var target_pos := nozzle.global_position - out_dir * inset
			if not is_finite(px_size) or px_size <= 0.0 or not target_pos.is_finite():
				continue
			var glow := Sprite3D.new()
			glow.name = "EngineGlow_" + str(nozzle.name)
			glow.texture = sunward_tex
			glow.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			glow.shaded = false
			glow.transparent = true
			glow.no_depth_test = false
			glow.pixel_size = px_size
			glow.modulate = Color(0.88, 0.30, 0.06, 0.62) if sunward_bay else Color(0.95, 0.36, 0.08, 0.72)
			glow.render_priority = 0
			glow.visible = true
			view.add_child(glow)
			glow.global_position = target_pos
		else:
			var diameter := clampf(radius * 2.8, view.L * 0.032, view.L * 0.09)
			var px_size := diameter / float(template.texture.get_width())
			var target_pos := nozzle.global_position + out_dir * diameter * 0.10
			if not is_finite(px_size) or px_size <= 0.0 or not target_pos.is_finite():
				continue
			var glow := template.duplicate() as Sprite3D
			glow.name = "EngineGlow_" + str(nozzle.name)
			glow.pixel_size = px_size
			glow.visible = true
			view.add_child(glow)
			glow.global_position = target_pos
	return true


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
	var ox := float(UiScale.px(SILHOUETTE_INSET, _ui_k()))
	tr.offset_left = ox; tr.offset_right = -ox
	_silhouette = tr


func _bay_spot_shadows_on() -> bool:
	return _bay_quality == "max" and RenderingServer.get_current_rendering_method() != "gl_compatibility"


func _apply_bay_quality(quality: String) -> void:
	_bay_quality = quality
	var eff := "low" if RenderingServer.get_current_rendering_method() == "gl_compatibility" else quality
	Look.apply(_env, _key, _fill, {"quality": quality})
	_base_key_energy = _key.light_energy
	_base_fill_energy = _fill.light_energy
	if is_instance_valid(_vp):
		_vp.msaa_3d = Viewport.MSAA_DISABLED if eff == "low" else (Viewport.MSAA_2X if eff == "medium" else Viewport.MSAA_4X)
		_vp.positional_shadow_atlas_size = 4096 if eff == "max" else (2048 if eff == "high" else 0)
	if is_instance_valid(_softbox): _softbox.visible = eff != "low"
	if _env != null and _env.sky != null: _env.sky.radiance_size = World.SKY.battle_radiance_size(eff)
	if is_instance_valid(_bay_world) and _bay_world.has_method("set_bay_sky_quality"): _bay_world.set_bay_sky_quality(eff)
	if is_instance_valid(_bay_root):
		var spot_shadows := _bay_spot_shadows_on()
		for idx in 4:
			var lamp := _bay_root.get_node_or_null("BaySpot_%d" % idx) as SpotLight3D
			if lamp != null: lamp.shadow_enabled = spot_shadows


# Issue 4337 (Pilot A): Godot 4.7 shadowless AreaLight3D studio softbox for smooth strip reflections on the flagship.
func _make_studio_softbox(parent: Node3D, col: Color, energy: float, specular: float) -> AreaLight3D:
	var box := AreaLight3D.new()
	box.name = "PodiumSoftbox"
	box.shadow_enabled = false
	box.area_normalize_energy = true
	box.area_size = Vector2(5.4, 1.35)
	box.area_range = 18.0
	box.area_attenuation = 1.0
	box.light_color = col
	box.light_energy = energy
	box.light_specular = specular
	box.light_volumetric_fog_energy = 0.0
	box.visible = RenderingServer.get_current_rendering_method() != "gl_compatibility"
	parent.add_child(box)
	return box


func _aim_studio_softbox(target: Vector3, from: Vector3, panel_size: Vector2, reach: float) -> void:
	if not is_instance_valid(_softbox):
		return
	var to_ship := target - from
	var dir := to_ship.normalized() if to_ship.length_squared() > 1e-6 else Vector3(0.0, -0.7, -0.7).normalized()
	var up := Vector3.UP if absf(dir.y) < 0.98 else Vector3.FORWARD
	_softbox.area_size = Vector2(maxf(panel_size.x, 0.2), maxf(panel_size.y, 0.1))
	_softbox.area_range = maxf(reach, 1.0)
	_softbox.transform = Transform3D(Basis.looking_at(dir, up), from)


func softbox_light() -> AreaLight3D:
	return _softbox if is_instance_valid(_softbox) else null


func _stop_dof() -> void:
	if _dof_tween != null and _dof_tween.is_valid():
		_dof_tween.kill()
	_dof_tween = null


func _exit_tree() -> void:
	# The desk can detach and reuse this camera before the focus transition finishes.
	if _dof_tween != null and _dof_tween.is_valid() and is_instance_valid(_camera):
		var lens := _camera.attributes as CameraAttributesPractical
		if lens != null and lens.dof_blur_far_enabled:
			lens.dof_blur_amount = CameraRig.DOF_AMOUNT
	_stop_dof()
	if is_queued_for_deletion() and is_instance_valid(_softbox):
		_softbox.queue_free()
		_softbox = null


func _init_bay(run: Dictionary, quality: String) -> void:
	_stop_dof()
	_gantry = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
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
	_softbox = _make_studio_softbox(world, Color(1.0, 0.96, 0.90), 1.65, 1.60)
	_env = e
	_key = key
	_fill = fill
	_apply_bay_quality(quality)
	_bay_world = world
	_pivot = Node3D.new(); world.add_child(_pivot)
	_pivot.rotation_degrees.y = GANTRY_YAW
	_aim_studio_softbox(Vector3.ZERO, Vector3(0.4, 3.2, 2.2), Vector2(5.4, 1.35), 18.0)
	_camera = Camera3D.new(); world.add_child(_camera)
	_camera.fov = 30.0; _camera.keep_aspect = Camera3D.KEEP_HEIGHT
	_camera.current = true
	resized.connect(_frame)
	# The page may be assembled off-tree. The sky bake needs the tree.
	if world.is_node_ready():
		_bay_sky(world, e, run)
	else:
		world.ready.connect(_bay_sky.bind(world, e, run), CONNECT_ONE_SHOT)


# The outgoing page is queued for deletion. Transfer its live viewport before
# that happens. ShipView and Fx tear down render state on tree exit, so retire
# only those children first and let show_gantry_ship install current wear.
func move_gantry(stage: Control) -> void:
	_retire_gantry_ship()
	reparent(stage, false)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _retire_gantry_ship() -> void:
	# Fx._exit_tree retires outstanding jobs without waiting. Keep its view alive until then.
	if is_instance_valid(_fx):
		_fx.free()
		_fx = null
	_ship_key = ""
	_damage = {}
	if is_instance_valid(_outline):
		_outline.free()
	for child in _pivot.get_children():
		child.free()
	_dragging = false


func _gantry_asset(manifest: Dictionary, candidate: bool) -> Resource:
	for kind in ["ships", "hi", "hulls"]:
		if not manifest.get(kind, {}).has(code): continue
		var path: String = manifest[kind][code]["res"]
		if not ResourceLoader.exists(path): continue
		var asset: Resource = _gantry_assets.get(candidate)
		if asset == null or asset.resource_path != path:
			asset = load(path)
		if (asset is Mesh if kind == "hulls" else asset is PackedScene and asset.can_instantiate()):
			_gantry_assets[candidate] = asset
			return asset
	_gantry_assets.erase(candidate)
	return null


func show_gantry_ship(C, ship: Dictionary, accent: Color, still: bool, candidate := false) -> void:
	var fac: String = C.factionOfTpl(ship["tpl"])
	var cls := str(C.HULLS[ship["tpl"]].get("cls", "Frigate"))
	var manifest := Ship.manifest()
	code = HT.template_code(fac, cls, str(ship["tpl"]), manifest.get("ships", {}))
	var next_fac := resolve_bay_faction(C, fac)
	# The map's separate High/Low toggle loses the player's Max preset.
	var shell := get_node_or_null("/root/Main") if is_inside_tree() else null
	var quality := "max"
	if shell != null and "settings" in shell and shell.settings is Dictionary:
		var preset := str(shell.settings.get("quality", "max")).to_lower()
		if preset in ["low", "medium", "high", "max"]: quality = preset
	var changed := _vp == null or _bay_fac != next_fac or _bay_quality != quality
	if _vp == null:
		_init_bay(C.RUN if C.RUN is Dictionary else {}, quality)
	else:
		_retire_gantry_ship()
		if _bay_quality != quality:
			_apply_bay_quality(quality)
	if changed:
		_bay_fac = next_fac
		_bay_kit_id = bay_kit_id_for(next_fac)
		_apply_bay_lighting(next_fac)
		_bay_dirty = true
	spin = not still
	var asset := _gantry_asset(manifest, candidate)
	installed = asset != null
	if not installed:
		_add_outline(fac, cls, accent)
		return
	_vp.get_parent().show()
	# Fit in the same local frame at every yaw, including when changing ships mid-orbit.
	var orbit := _pivot.rotation
	_pivot.rotation = Vector3.ZERO
	var view = Ship.new(); _pivot.add_child(view)
	if asset is PackedScene and manifest.get("ships", {}).get(code, {}).get("res") == asset.resource_path:
		view.pre_inst = asset.instantiate()
	view.setup({"id": ship.get("uid", "podium"), "fac": fac, "cls": cls, "tpl": ship["tpl"], "facing": 0}, Vector3.ZERO)
	if view.ring != null: view.ring.visible = false
	if view.hull_source.is_empty():
		installed = false
		view.free()
		_pivot.rotation = orbit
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
	if fac == "sunward":
		# Issue 3140: banked deep-amber coal-bed inside Sunward bells in the yard (zero white flare, no gray interior).
		_place_nozzle_glows(view, true)
	var bounds := _mesh_bounds(view)
	_pivot.rotation = orbit
	if not _bounds.is_equal_approx(bounds):
		_bounds = bounds
		_bay_dirty = true
	if _bay_dirty: _frame()
	if ship.has("hp") and C != null and C.RUN is Dictionary:
		_install_damage(_bay_world, view, ship, float(C.derive(ship)["maxHp"]))
	set_process(spin or _fx != null)


func _bay_sky(world, e: Environment, run: Dictionary) -> void:
	# Place the sun relative to the resting bay camera.
	var tilt := deg_to_rad(_pitch)
	var forward := -Vector3(0.0, sin(tilt), cos(tilt))
	var right := forward.cross(Vector3.UP).normalized()
	var up := right.cross(forward)
	# Keep the bright disc above the 30 degree lens, with only its limb lighting the opening.
	var sun_dir := (forward + right * tan(deg_to_rad(18.0)) + up * tan(deg_to_rad(23.0))).normalized()
	world.build_bay_sky(e, run, sun_dir, 0.0, _bay_quality)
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
	_vp.get_parent().hide()
	mouse_default_cursor_shape = CURSOR_ARROW
	set_process(false)
	var tex := Kit.silhouette(HT.code_for(fac, cls))
	if tex == null: return
	var tr := TextureRect.new()
	_outline = tr
	tr.texture = tex
	tr.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.modulate = Color(accent.lerp(GS.TEXT3, 0.45), 0.6)
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(tr)
	_sync_outline_offsets()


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
	_sync_outline_offsets()
	if not installed:
		_bay_dirty = true
		return
	if not is_instance_valid(_camera): return
	# Issue 3136 r3 (Neon r2b): a wide bay column (PR 3229, 1044x771) moved the camera in until the overhead left the
	# picture. The pull-back now stops at a 1.05 wide frame, which still lets the hull fill the bay (the gantry test's 60%),
	# and the gantry is rebuilt to that frame: wider, and its overhead lower, so the frame stays in view at any width.
	var aspect := size.x / maxf(size.y, 1.0)
	var fit := clampf(aspect, BAY_ASPECT, BAY_FIT_MAX)
	var distance := framing_distance(_bounds, fit, _camera.fov, _pitch)
	var side := BAY_SIDE * maxf(aspect, BAY_ASPECT) / fit
	var top := BAY_TOP * BAY_ASPECT / fit
	if is_instance_valid(_bay_world) and (_bay_dirty or absf(side - _bay_side) > 0.2 or absf(top - _bay_top) > 0.1):
		_build_gantry(_bay_world, side, top)
	var tilt := deg_to_rad(_pitch)
	_camera.near = distance * 0.01
	_camera.far = distance * 12.0
	_camera.look_at_from_position(_bounds.get_center() + Vector3(0, sin(tilt), cos(tilt)) * distance, _bounds.get_center())


const BAY_KIT_PATH := "res://assets/shipyard/shipyard_bay_kit.glb"
const BAY_KIT_PATHS := {
	"industrial": "res://assets/shipyard/shipyard_bay_kit.glb",
	"chorus": "res://assets/shipyard/shipyard_bay_chorus.glb",
	"eclipse": "res://assets/shipyard/shipyard_bay_eclipse.glb",
	"glasswright": "res://assets/shipyard/shipyard_bay_glasswright.glb",
}
# Issue 3648 (Ryan Dec 11 2026): 4 distinct zero-G orbital shipyard bay kits across 6 factions.
# Industrial steel serves Sunward Crusade, Meridian Directorate, and Ashfall Hullbreakers with distinct
# lighting and palette moods; Chorus, Eclipse, and Glasswrights each load their own zero-G bay GLB.
const FACTION_BAY_PRESETS := {
	"sunward": {
		"kit": "industrial",
		"look_fac": "sunward",
		"variant": "sunward",
		"key_color": Color(1.00, 0.92, 0.80),
		"key_mul": 1.00,
		"fill_color": Color(0.68, 0.60, 0.56),
		"fill_mul": 1.00,
		"ambient_color": Color(0.92, 0.86, 0.80),
		"rim_color": Color(1.00, 0.72, 0.36),
		"rim_mix": 0.42,
		"spot_color": Color(1.00, 0.86, 0.62),
		"spot_alt_color": Color(1.00, 0.86, 0.62),
		"spot_energy": 0.68,
	},
	"meridian": {
		"kit": "industrial",
		"look_fac": "sunward",
		"variant": "meridian",
		"key_color": Color(0.88, 0.95, 1.00),
		"key_mul": 1.02,
		"fill_color": Color(0.46, 0.68, 0.96),
		"fill_mul": 1.15,
		"ambient_color": Color(0.76, 0.88, 1.00),
		"rim_color": Color(0.55, 0.82, 1.00),
		"rim_mix": 0.55,
		"spot_color": Color(0.78, 0.92, 1.00),
		"spot_alt_color": Color(0.78, 0.92, 1.00),
		"spot_energy": 0.66,
		"steel_tint": Color(0.90, 0.96, 1.06),
		"accent_tint": Color(0.74, 0.88, 1.04),
		"beacon_amber": Color(0.38, 0.82, 1.00),
		"beacon_red": Color(0.32, 0.68, 1.00),
	},
	"hullbreakers": {
		"kit": "industrial",
		"look_fac": "sunward",
		"variant": "hullbreakers",
		"key_color": Color(1.00, 0.82, 0.64),
		"key_mul": 0.98,
		"fill_color": Color(0.72, 0.44, 0.30),
		"fill_mul": 1.12,
		"ambient_color": Color(0.88, 0.72, 0.62),
		"rim_color": Color(1.00, 0.50, 0.20),
		"rim_mix": 0.55,
		"spot_color": Color(1.00, 0.68, 0.38),
		"spot_alt_color": Color(1.00, 0.68, 0.38),
		"spot_energy": 0.72,
		"steel_tint": Color(1.04, 0.88, 0.78),
		"accent_tint": Color(1.06, 0.78, 0.56),
		"beacon_amber": Color(1.00, 0.46, 0.10),
		"beacon_red": Color(1.00, 0.22, 0.06),
	},
	"chorus": {
		"kit": "chorus",
		"look_fac": "chorus",
		"variant": "chorus",
		"key_color": Color(1.00, 0.94, 0.78),
		"key_mul": 0.98,
		"fill_color": Color(0.60, 0.58, 0.34),
		"fill_mul": 1.15,
		"ambient_color": Color(0.88, 0.86, 0.68),
		"rim_color": Color(0.88, 0.72, 0.26),
		"rim_mix": 0.48,
		"spot_color": Color(0.94, 0.82, 0.46),
		"spot_alt_color": Color(0.88, 0.74, 0.36),
		"spot_energy": 0.62,
	},
	"eclipse": {
		"kit": "eclipse",
		"look_fac": "eclipse",
		"variant": "eclipse",
		"key_color": Color(0.90, 0.86, 1.00),
		"key_mul": 1.00,
		"fill_color": Color(0.54, 0.42, 0.90),
		"fill_mul": 1.20,
		"ambient_color": Color(0.78, 0.72, 0.96),
		"rim_color": Color(0.72, 0.50, 1.00),
		"rim_mix": 0.60,
		"spot_color": Color(0.76, 0.64, 1.00),
		"spot_alt_color": Color(0.64, 0.48, 1.00),
		"spot_energy": 0.66,
	},
	"glasswrights": {
		"kit": "glasswright",
		"look_fac": "glasswrights",
		"variant": "glasswrights",
		"key_color": Color(1.00, 0.95, 0.86),
		"key_mul": 0.96,
		"fill_color": Color(0.46, 0.82, 0.92),
		"fill_mul": 1.15,
		"ambient_color": Color(0.88, 0.92, 0.96),
		"rim_color": Color(0.96, 0.84, 0.54),
		"rim_mix": 0.38,
		"spot_color": Color(0.96, 0.90, 0.72),
		"spot_alt_color": Color(0.46, 0.92, 0.88),
		"spot_energy": 0.56,
	},
}
const BAY_SHIP := 5.2   # the hull's length in the campaign map's shipyard (map3d.gd _hull(.., "Cruiser", 5.2))
const BAY_ASPECT := 0.816   # the bay view's portrait shape the frame was composed for (611x749)
const BAY_SIDE := 3.0   # half width of the gantry at that shape, in map units
const BAY_TOP := 3.1   # height of the overhead above the hull's centre at that shape
const BAY_FIT_MAX := 1.05   # the widest frame the camera pulls back for; wider bays widen the gantry instead

static var _bay_kit_cache := {}


static func clear_static() -> void:
	_bay_kit_cache.clear()


static func bay_faction_id(fac: String) -> String:
	return fac if FACTION_BAY_PRESETS.has(fac) else "sunward"


static func resolve_bay_faction(C, ship_fac: String) -> String:
	# Issue 3648 (Artoo review): an active campaign shipyard bay belongs to the player's run faction
	# C.RUN["fac"], never morphing when inspecting a captured prize hull. Only fall back to the
	# previewed ship's faction when no active run exists (e.g. front-end faction selection preview).
	if C != null and C is Object:
		var run_val: Variant = C.get("RUN")
		if run_val is Dictionary:
			var run_fac := str((run_val as Dictionary).get("fac", ""))
			if FACTION_BAY_PRESETS.has(run_fac):
				return run_fac
	return bay_faction_id(ship_fac)


static func bay_preset_for(fac: String) -> Dictionary:
	return FACTION_BAY_PRESETS[bay_faction_id(fac)]


static func bay_kit_id_for(fac: String) -> String:
	return str(bay_preset_for(fac)["kit"])


static func bay_kit_path_for(fac: String) -> String:
	return str(BAY_KIT_PATHS[bay_kit_id_for(fac)])


func bay_faction() -> String:
	return _bay_fac


func bay_kit_id() -> String:
	return _bay_kit_id


func set_bay_faction(fac: String) -> void:
	var resolved := bay_faction_id(fac)
	if _bay_fac == resolved: return
	_bay_fac = resolved
	_bay_kit_id = bay_kit_id_for(resolved)
	_apply_bay_lighting(resolved)
	_bay_dirty = true
	if is_instance_valid(_bay_world): _frame()


func _apply_bay_lighting(fac: String) -> void:
	var preset := bay_preset_for(fac)
	if is_instance_valid(_key):
		_key.light_color = preset["key_color"]
		if _base_key_energy > 0.0:
			_key.light_energy = _base_key_energy * float(preset["key_mul"])
	if is_instance_valid(_fill):
		_fill.light_color = preset["fill_color"]
		if _base_fill_energy > 0.0:
			_fill.light_energy = _base_fill_energy * float(preset["fill_mul"])
	if _env != null:
		_env.ambient_light_color = preset["ambient_color"]
	if is_instance_valid(_bay_world):
		var rim_col: Color = preset["rim_color"]
		var rim_mix: float = float(preset["rim_mix"])
		for lname: String in ["LookRim", "LookRimSoft"]:
			var rl := _bay_world.get_node_or_null(lname)
			if rl != null and rl.has_method("set_landmark"):
				rl.call("set_landmark", rim_col, rim_mix, 0.0)
		var fl := _bay_world.get_node_or_null("LookFront")
		if fl != null and fl.has_method("set_landmark"):
			fl.call("set_landmark", preset["fill_color"], rim_mix * 0.65, 0.0)
	if is_instance_valid(_softbox):
		_softbox.light_color = (preset["key_color"] as Color).lerp(Color.WHITE, 0.35)
		_softbox.light_energy = 1.65 * float(preset["key_mul"])


static func _tint_linear_albedo(m: BaseMaterial3D, tint: Color) -> void:
	var c := m.albedo_color.srgb_to_linear()
	var out := Color(c.r * tint.r, c.g * tint.g, c.b * tint.b).linear_to_srgb()
	out.a = m.albedo_color.a
	m.albedo_color = out


static func _apply_industrial_mood(mat: BaseMaterial3D, preset: Dictionary) -> void:
	var nm := mat.resource_name
	if nm == "p3_sun_window" or nm.begins_with("p3_sun_window."):
		return
	if preset.has("beacon_amber") and (nm == "bay_glow_amber" or nm.begins_with("bay_glow_amber.") or nm == "bay_vent_ember" or nm.begins_with("bay_vent_ember.")):
		var c: Color = preset["beacon_amber"]
		mat.albedo_color = c
		mat.emission = c
		return
	if preset.has("beacon_red") and (nm == "bay_glow_red" or nm.begins_with("bay_glow_red.")):
		var c: Color = preset["beacon_red"]
		mat.albedo_color = c
		mat.emission = c
		return
	if nm == "bay_glow_work" or nm.begins_with("bay_glow_work."):
		var c: Color = preset["spot_color"]
		mat.albedo_color = c
		mat.emission = c
		return
	if mat.emission_enabled:
		return
	if preset.has("accent_tint") and (nm.begins_with("bay_bronze") or nm.begins_with("bay_gold")):
		_tint_linear_albedo(mat, preset["accent_tint"])
	elif preset.has("steel_tint"):
		_tint_linear_albedo(mat, preset["steel_tint"])


static func _bay_kit(fac := "sunward") -> Dictionary:
	var resolved := bay_faction_id(fac)
	var preset := bay_preset_for(resolved)
	var kit_id := str(preset["kit"])
	var variant := str(preset["variant"])
	var cache_key := "%s|%s" % [kit_id, variant]
	if _bay_kit_cache.has(cache_key):
		return _bay_kit_cache[cache_key]
	var path := str(BAY_KIT_PATHS[kit_id])
	var scene_root: Node = null
	if ResourceLoader.exists(path):
		var packed := load(path)
		if packed is PackedScene:
			scene_root = (packed as PackedScene).instantiate()
	if scene_root == null and FileAccess.file_exists(path):
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_buffer(FileAccess.get_file_as_bytes(path), "", state) == OK:
			scene_root = doc.generate_scene(state)
	var kit := {}
	if scene_root == null:
		push_error("flagship_podium: missing shipyard bay kit at " + path)
		return kit
	var look_fac := str(preset["look_fac"])
	var has_mood := kit_id == "industrial" and variant != "sunward"
	for node in scene_root.find_children("*", "MeshInstance3D", true, false):
		var src := node as MeshInstance3D
		if src == null or src.mesh == null:
			continue
		var mesh := src.mesh.duplicate() as Mesh
		var mats: Array = []
		for i in mesh.get_surface_count():
			var mat: Material = src.get_active_material(i)
			if mat != null:
				mat = Look.hull(mat, look_fac, true)
				var is_window := mat is BaseMaterial3D and (mat.resource_name == "p3_sun_window" or mat.resource_name.begins_with("p3_sun_window."))
				if mat is BaseMaterial3D:
					var bm := mat as BaseMaterial3D
					if has_mood:
						_apply_industrial_mood(bm, preset)
					bm.set_meta("bay_faction", resolved)
					bm.set_meta("bay_kit_id", kit_id)
					if not is_window and not bm.emission_enabled and (mesh.surface_get_format(i) & Mesh.ARRAY_FORMAT_COLOR) != 0:
						bm.vertex_color_use_as_albedo = true
				mesh.surface_set_material(i, mat)
			mats.append(mat)
		kit[String(src.name)] = {"mesh": mesh, "mats": mats}
	scene_root.free()
	_bay_kit_cache[cache_key] = kit
	return kit


static func _bay_part(parent: Node3D, kit: Dictionary, part_name: String, pos: Vector3, scale_v := Vector3.ONE, basis_v := Basis.IDENTITY) -> MeshInstance3D:
	var entry: Dictionary = kit.get(part_name, {})
	if entry.is_empty():
		return null
	var mi := MeshInstance3D.new()
	mi.name = part_name
	mi.mesh = entry["mesh"]
	mi.layers = BAY_FRAME_LAYER
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	mi.transform = Transform3D(basis_v * Basis.from_scale(scale_v), pos)
	parent.add_child(mi, true)
	return mi


static func _bay_batch_add(batches: Dictionary, part_name: String, pos: Vector3, scale_v := Vector3.ONE, basis_v := Basis.IDENTITY) -> void:
	if not batches.has(part_name):
		batches[part_name] = []
	(batches[part_name] as Array).append(Transform3D(basis_v * Basis.from_scale(scale_v), pos))


static func _bay_flush_batches(parent: Node3D, kit: Dictionary, batches: Dictionary) -> void:
	# Batch repeated authored kit segments (trusses, spines, ribs, joints, walkways) into one MultiMeshInstance3D per part.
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
		# Preserve authored transforms on metadata so headless checks (DummyRenderer) read real instance poses.
		mmi.set_meta("instance_transforms", xfs.duplicate())
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		var rim_none := false
		for m in (entry.get("mats", []) as Array):
			if m is Material and (m as Material).has_meta("look_rim_none"):
				rim_none = true
				break
		mmi.layers = BAY_FRAME_LAYER if rim_none else (BAY_FRAME_LAYER | Look.RIM_SOFT_LAYER)
		parent.add_child(mmi)


static func _bay_span(parent: Node3D, kit: Dictionary, part_name: String, a: Vector3, b: Vector3, width: float, base_w := 0.26, bays := -1, batches: Variant = null) -> void:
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
		if batches is Dictionary:
			_bay_batch_add(batches as Dictionary, part_name, mid, scale_v, basis_v)
		else:
			_bay_part(parent, kit, part_name, mid, scale_v, basis_v)


static func _segment_min_radius_xz(a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var len_sq := ab.length_squared()
	if len_sq < 1e-8:
		return a.length()
	var t := clampf(-a.dot(ab) / len_sq, 0.0, 1.0)
	return (a + ab * t).length()


static func _umbilical_side_target(origin: Vector3, target_y: float, side: float, arm_safe_r: float) -> Vector3:
	# Keep the entire articulated boom centerline outside arm_safe_r so every exported coupler,
	# tendril, petal, and clamp vertex clears the ship's full 360-degree swept yaw cylinder at any aspect.
	var sx := -1.0 if origin.x < 0.0 else 1.0
	var wide_tz := -0.78
	var min_wide_x := sqrt(maxf(0.0, arm_safe_r * arm_safe_r - wide_tz * wide_tz))
	var straight_reach := side - min_wide_x
	if straight_reach >= 0.56:
		var reach := clampf(straight_reach, 0.56, 0.94)
		return Vector3(sx * (side - reach), target_y, wide_tz)
	# Narrow bay aspect: swing the servicing boom aft along the outer clearance envelope instead
	# of reaching into the hull's swept orbit or collapsing into a stub.
	var tx_abs := maxf(2.45, side - 0.36)
	var target_r := arm_safe_r + 0.06
	var tz := minf(origin.z - 0.45, -sqrt(maxf(0.0, target_r * target_r - tx_abs * tx_abs)))
	var orig_xz := Vector2(origin.x, origin.z)
	for _step in 16:
		if _segment_min_radius_xz(orig_xz, Vector2(sx * tx_abs, tz)) >= arm_safe_r:
			break
		tz -= 0.08
	return Vector3(sx * tx_abs, target_y, tz)


func _build_gantry(world: Node3D, side := BAY_SIDE, top := BAY_TOP) -> void:
	# Issue 3648 (refs 3598, 3296, 3245): 4 distinct zero-G orbital shipyard bays selected deterministically
	# from faction id. No gravity turntable plate, floor pedestal, or planetary hoist crane in any bay.
	var resolved_fac := bay_faction_id(_bay_fac)
	var preset := bay_preset_for(resolved_fac)
	var kit_id := str(preset["kit"])
	_bay_fac = resolved_fac
	_bay_kit_id = kit_id
	var kit := _bay_kit(resolved_fac)
	var k := _bounds.get_longest_axis_size() / BAY_SHIP
	if not is_instance_valid(_bay_root):
		_bay_root = Node3D.new()
		_bay_root.name = "ShipyardBayRoot"
		world.add_child(_bay_root)
	else:
		_bay_root.get_node("ShipyardBay").free()
	_bay_side = side
	_bay_top = top
	_bay_dirty = false
	var inv_k := 1.0 / maxf(k, 0.001)
	var ship_center := _bounds.get_center()
	var center_xz := Vector2(ship_center.x, ship_center.z).length()
	var ship_swept_r := Vector2(_bounds.size.x * 0.5, _bounds.size.z * 0.5).length() * inv_k
	for ci in 8:
		var ep := _bounds.get_endpoint(ci)
		ship_swept_r = maxf(ship_swept_r, (Vector2(ep.x, ep.z).length() + center_xz) * inv_k)
	var ship_half_h := (_bounds.size.y * 0.5) * inv_k
	var bay_side := maxf(side, ship_swept_r + 0.26)
	var bay_top := maxf(top, ship_half_h + 1.18)
	var floor_y := minf(-1.72, -(ship_half_h + 1.02))
	_bay_root.set_meta("bay_faction", resolved_fac)
	_bay_root.set_meta("bay_kit_id", kit_id)
	_bay_root.set_meta("bay_kit_path", BAY_KIT_PATHS[kit_id])
	var bay := Node3D.new()
	bay.name = "ShipyardBay"
	bay.position = ship_center
	bay.scale = Vector3.ONE * k
	_bay_root.add_child(bay)
	var spot_side := bay_side
	match kit_id:
		"chorus":
			spot_side = _build_chorus_bay(bay, kit, bay_side, bay_top, floor_y, ship_swept_r, ship_half_h)
		"eclipse":
			spot_side = _build_eclipse_bay(bay, kit, bay_side, bay_top, floor_y, ship_swept_r, ship_half_h)
		"glasswright":
			spot_side = _build_glasswright_bay(bay, kit, bay_side, bay_top, floor_y, ship_swept_r, ship_half_h)
		_:
			_build_industrial_bay(bay, kit, bay_side, bay_top, floor_y, ship_swept_r, ship_half_h)
	_add_bay_spotlights(bay, ship_center, k, spot_side, bay_top, -3.6, preset)
	var softbox_from: Vector3 = bay.transform * Vector3(0.45, bay_top + 0.35, 1.95)
	_aim_studio_softbox(ship_center, softbox_from, Vector2(5.4, 1.35) * k, 16.0 * k)


func _add_bay_spotlights(bay: Node3D, ship_center: Vector3, k: float, spot_side: float, bay_top: float, back: float, preset: Dictionary) -> void:
	var spot_col: Color = preset["spot_color"]
	var spot_alt: Color = preset.get("spot_alt_color", spot_col)
	var spot_energy: float = float(preset["spot_energy"])
	var positions: Array[Vector3] = [
		Vector3(-spot_side, bay_top, back),
		Vector3(spot_side, bay_top, back),
		Vector3(-spot_side, bay_top, 1.2),
		Vector3(spot_side, bay_top, 1.2),
	]
	for idx in positions.size():
		var lamp := _bay_root.get_node_or_null("BaySpot_%d" % idx) as SpotLight3D
		if lamp == null:
			lamp = SpotLight3D.new()
			lamp.name = "BaySpot_%d" % idx
			_bay_root.add_child(lamp)
		lamp.light_color = spot_col if (idx % 2 == 0) else spot_alt
		lamp.light_energy = spot_energy
		lamp.spot_range = 11.5 * k
		lamp.spot_angle = 30.0
		lamp.spot_attenuation = 0.8
		lamp.shadow_enabled = _bay_spot_shadows_on()
		lamp.shadow_caster_mask = 1   # layer 1 (docked hull) only; bay kit on BAY_FRAME_LAYER never occludes its own work lamps
		lamp.shadow_bias = 0.05; lamp.shadow_normal_bias = 1.0
		var from: Vector3 = bay.transform * positions[idx]
		lamp.transform = Transform3D(Basis.looking_at((ship_center - from).normalized(), Vector3.UP), from)


func _build_industrial_bay(bay: Node3D, kit: Dictionary, bay_side: float, bay_top: float, floor_y: float, ship_swept_r: float, ship_half_h: float) -> void:
	# Issue 3598 (refs 3296, 2910, 2924): industrial zero-G orbital drydock kit serving Sunward Crusade,
	# Meridian Directorate, and Ashfall Hullbreakers with distinct faction lighting and palette mood.
	var batches := {}
	var back := -3.6
	var near := 4.6   # outer orbital spine rails run forward toward camera out of the bottom frame
	var mid_y := floor_y + (bay_top - floor_y) * 0.56
	var inner_rail_x := maxf(2.15, bay_side - 0.82)
	# Rear orbital bulkhead space-truss frame: five posts, three horizontal rails, and bolted joints
	for i in 5:
		var x := -bay_side + i * bay_side * 0.5
		_bay_span(bay, kit, "bay_truss_unit", Vector3(x, floor_y, back), Vector3(x, bay_top, back), 0.30, 0.26, 5, batches)
		for jy: float in [floor_y, mid_y, bay_top]:
			var js := Vector3(0.88, 0.70, 0.88) if is_equal_approx(jy, bay_top) else Vector3.ONE * 0.95
			_bay_batch_add(batches, "bay_truss_joint", Vector3(x, jy, back), js)
	for y: float in [floor_y, mid_y, bay_top]:
		_bay_span(bay, kit, "bay_truss_unit", Vector3(-bay_side, y, back), Vector3(bay_side, y, back), 0.26, 0.26, -1, batches)
	# Side orbital frames, overhead cross-girders, and diagonal corner space-frame braces
	for sx in [-1.0, 1.0]:
		_bay_span(bay, kit, "bay_truss_unit", Vector3(sx * bay_side, floor_y, -1.0), Vector3(sx * bay_side, bay_top, -1.0), 0.26, 0.26, 5, batches)
		_bay_span(bay, kit, "bay_truss_unit", Vector3(sx * bay_side, bay_top, back), Vector3(sx * bay_side, bay_top, 1.6), 0.26, 0.26, -1, batches)
		_bay_batch_add(batches, "bay_truss_joint", Vector3(sx * bay_side, bay_top, -1.0), Vector3.ONE * 0.90)
		_bay_batch_add(batches, "bay_truss_joint", Vector3(sx * bay_side, bay_top, 1.2), Vector3.ONE * 0.85)
		_bay_batch_add(batches, "bay_truss_joint", Vector3(sx * bay_side, floor_y, -1.0), Vector3.ONE * 0.90)
		_bay_span(bay, kit, "bay_orbital_brace", Vector3(sx * bay_side, bay_top - 0.65, -1.0), Vector3(sx * (bay_side - 0.65), bay_top, -1.0), 0.16, 0.16, 1, batches)
		_bay_span(bay, kit, "bay_orbital_brace", Vector3(sx * bay_side, floor_y + 0.72, -1.0), Vector3(sx * inner_rail_x, floor_y, -1.0), 0.16, 0.16, 1, batches)
	for z: float in [-1.0, 1.2]:
		_bay_span(bay, kit, "bay_truss_unit", Vector3(-bay_side, bay_top, z), Vector3(bay_side, bay_top, z), 0.22, 0.26, -1, batches)
	# Open zero-G lower perimeter spine rails and flanking tie-beams (wide-open space void directly beneath the ship)
	for sx in [-1.0, 1.0]:
		_bay_span(bay, kit, "bay_keel_rail", Vector3(sx * bay_side, floor_y, back), Vector3(sx * bay_side, floor_y, near), 0.24, 0.26, -1, batches)
		_bay_span(bay, kit, "bay_keel_rail", Vector3(sx * inner_rail_x, floor_y, back), Vector3(sx * inner_rail_x, floor_y, near), 0.22, 0.26, -1, batches)
		for tz: float in [-1.8, -0.2, 1.4, 3.6]:
			_bay_span(bay, kit, "bay_truss_unit", Vector3(sx * bay_side, floor_y, tz), Vector3(sx * inner_rail_x, floor_y, tz), 0.20, 0.26, 1, batches)
			_bay_batch_add(batches, "bay_truss_joint", Vector3(sx * inner_rail_x, floor_y, tz), Vector3.ONE * 0.76)
	_bay_span(bay, kit, "bay_truss_unit", Vector3(-inner_rail_x, floor_y, 3.6), Vector3(inner_rail_x, floor_y, 3.6), 0.20, 0.26, -1, batches)
	# Narrow zero-G perimeter mag-track service strips along rear gallery and outer flanks only.
	# Flank runs butt cleanly edge-to-edge against the rear strip's front edge (zero coplanar corner overlap, R549).
	var flank_mid_x := (bay_side + inner_rail_x) * 0.5
	var flank_w := clampf((bay_side - inner_rail_x) * 0.68, 0.42, 0.58)
	var flank_outer_x := flank_mid_x + flank_w * 0.5
	var back_depth := 0.62
	var back_center_z := back + 0.46
	var back_front_z := back_center_z + back_depth * 0.5
	var back_span_x := flank_outer_x * 2.0
	var nw_back := maxi(1, int(round(back_span_x)))
	var back_seg := back_span_x / float(nw_back)
	for i in nw_back:
		var wx := -flank_outer_x + (float(i) + 0.5) * back_seg
		_bay_batch_add(batches, "bay_walkway_panel", Vector3(wx, floor_y + 0.14, back_center_z), Vector3(back_seg, 1.0, back_depth))
	var flank_span_z := near - back_front_z
	var nw_side := maxi(1, int(round(flank_span_z)))
	var side_seg := flank_span_z / float(nw_side)
	for sx in [-1.0, 1.0]:
		for i in nw_side:
			var wz := back_front_z + (float(i) + 0.5) * side_seg
			_bay_batch_add(batches, "bay_walkway_panel", Vector3(sx * flank_mid_x, floor_y + 0.14, wz), Vector3(flank_w, 1.0, side_seg))
	_bay_flush_batches(bay, kit, batches)
	# Four cantilevered zero-G magnetic mooring pylons anchored to the outer perimeter spine rails,
	# reaching into the edge of the open space abyss below the free-floating ship
	var outrigger_len := clampf(inner_rail_x - 2.20, 0.48, 0.85)
	for sx in [-1.0, 1.0]:
		for pz: float in [-1.80, 1.40]:
			var rail_pt := Vector3(sx * inner_rail_x, floor_y, pz)
			var tip_pt := Vector3(sx * (inner_rail_x - outrigger_len), floor_y, pz)
			var out_basis := Basis.looking_at((tip_pt - rail_pt).normalized(), Vector3.UP)
			_bay_part(bay, kit, "bay_outrigger_arm", rail_pt, Vector3(1.0, 1.0, outrigger_len), out_basis)
			var pylon_pos := Vector3(sx * (inner_rail_x - outrigger_len * 0.94), floor_y + 0.10, pz)
			var to_center := Vector3(-pylon_pos.x, 0.0, -pylon_pos.z).normalized()
			_bay_part(bay, kit, "bay_mooring_pylon", pylon_pos, Vector3.ONE, Basis.looking_at(to_center, Vector3.UP))
	# Plated control towers with Run 3B recessed multi-tone viewports and caged beacons on outboard crowns
	var tower_h := maxf(1.0, bay_top - floor_y - 0.2)
	for sx in [-1.0, 1.0]:
		_bay_part(bay, kit, "bay_control_tower",
			Vector3(sx * (bay_side + 0.45), (bay_top + floor_y - 0.2) * 0.5, back - 0.1),
			Vector3(sx, tower_h / 4.0, 1.0))
		_bay_part(bay, kit, "bay_beacon_red",
			Vector3(sx * (bay_side + 0.62), bay_top - 0.05, back + 0.18),
			Vector3.ONE * 0.88)
	# Maintenance telemetry gallery seated cleanly above the mid-back girder so all Run 3B viewports stay unobstructed
	_bay_part(bay, kit, "bay_service_module", Vector3(-0.9, mid_y + 0.22, back - 0.4))
	for i in 3:
		_bay_part(bay, kit, "bay_roof_plate", Vector3(-bay_side * 0.6 + i * bay_side * 0.6, bay_top + 0.05, back + 0.7))
	# Zero-G rail-mounted robotic orbital welder gantry (clamped to front overhead girder, leaning left away from Hollow Sun)
	var welder_x := clampf(bay_side * 0.29, 0.88, 1.12)
	_bay_part(bay, kit, "bay_welder_gantry", Vector3(welder_x, bay_top, -1.0))
	# Articulated zero-G umbilical booms reaching from overhead, side posts, and lower-rear posts,
	# clamped outside ship_swept_r + 0.38 (guaranteeing >= 0.20 bay units triangle clearance at every yaw and aspect)
	var arm_safe_r := ship_swept_r + 0.38
	var up_origin := Vector3(-clampf(bay_side * 0.39, 1.18, 1.52), bay_top - 0.02, -1.0)
	var up_target := Vector3(-clampf(bay_side * 0.22, 0.68, 0.84), maxf(bay_top - 0.84, ship_half_h + 0.44), -0.32)
	var up_span := up_target - up_origin
	_bay_part(bay, kit, "bay_umbilical_arm", up_origin, Vector3(0.92, 0.92, up_span.length()), Basis.looking_at(up_span.normalized(), Vector3.UP))
	var left_origin := Vector3(-bay_side, 0.22, -1.0)
	var left_span := _umbilical_side_target(left_origin, 0.05, bay_side, arm_safe_r) - left_origin
	_bay_part(bay, kit, "bay_umbilical_arm", left_origin, Vector3(0.92, 0.92, left_span.length()), Basis.looking_at(left_span.normalized(), Vector3.UP))
	var right_origin := Vector3(bay_side, -0.15, -1.0)
	var right_span := _umbilical_side_target(right_origin, -0.02, bay_side, arm_safe_r) - right_origin
	_bay_part(bay, kit, "bay_umbilical_arm", right_origin, Vector3(0.92, 0.92, right_span.length()), Basis.looking_at(right_span.normalized(), Vector3.UP))
	for sx in [-1.0, 1.0]:
		var rear_origin := Vector3(sx * bay_side * 0.5, -0.45, back)
		var rear_tx: float = sx * bay_side * 0.44
		var max_rear_tz := -sqrt(maxf(0.0, arm_safe_r * arm_safe_r - rear_tx * rear_tx))
		var rear_tz := minf(back + 0.72, max_rear_tz)
		var rear_span := Vector3(rear_tx, -0.38, rear_tz) - rear_origin
		if rear_span.length() >= 0.25:
			_bay_part(bay, kit, "bay_umbilical_arm", rear_origin, Vector3(0.85, 0.85, rear_span.length()), Basis.looking_at(rear_span.normalized(), Vector3.UP))
	# Caged running lights seated flush on the top back rail joints so full domes and cage caps sit cleanly inside frame
	for i in 3:
		_bay_part(bay, kit, "bay_beacon_amber",
			Vector3(-bay_side + bay_side * i, bay_top + 0.125, back),
			Vector3(0.72, 0.48, 0.72))
	# Swiveled work floodlight housings aimed at the docked hull
	var flood_heads: Array[Vector3] = [
		Vector3(-bay_side + 0.16, bay_top - 0.88, back + 0.14),
		Vector3(bay_side - 0.16, bay_top - 0.88, back + 0.14),
		Vector3(-bay_side, bay_top - 0.15, 1.2),
		Vector3(bay_side, bay_top - 0.15, 1.2),
	]
	for head_pos: Vector3 in flood_heads:
		var head_dir := (Vector3.ZERO - head_pos).normalized()
		_bay_part(bay, kit, "bay_floodlight", head_pos, Vector3.ONE, Basis.looking_at(head_dir, Vector3.UP))


func _build_chorus_bay(bay: Node3D, kit: Dictionary, bay_side: float, bay_top: float, floor_y: float, ship_swept_r: float, ship_half_h: float) -> float:
	# Chorus Organic Growth Cradle: curved chitin cradle ribs, sweeping overhead organic arches,
	# sinuous nutrient feeder tendrils, bioluminescent amber-olive spore-vein lanterns, zero steel trusses.
	var batches := {}
	var back := -3.6
	var near := 4.4
	var arch_side := maxf(bay_side, ship_swept_r + 0.62)
	var mid_y := floor_y + (bay_top - floor_y) * 0.56
	var arch_cy := (bay_top + floor_y) * 0.5
	var arch_sy := (bay_top - floor_y) * 0.5 / 2.21
	var bridge_sx := arch_side / 3.0
	var tower_h := maxf(1.0, bay_top - floor_y - 0.2)
	# Sweeping chitin cradle ribs arcing around the zero-G berthing envelope
	for az: float in [back, -1.85, -0.35, 1.15]:
		for sx: float in [-1.0, 1.0]:
			var rib_basis := Basis(Vector3.UP, 0.0 if sx > 0.0 else PI)
			_bay_batch_add(batches, "chorus_cradle_rib", Vector3(sx * arch_side, arch_cy, az), Vector3(1.0, arch_sy, 1.0), rib_basis)
	# Overhead curved organic bridge arches spanning the open berthing crown
	for bz: float in [back, -1.0]:
		_bay_part(bay, kit, "chorus_overhead_arch", Vector3(0.0, bay_top - 0.14, bz), Vector3(bridge_sx, 1.0, 1.0))
	# Calcified reef perimeter spines and integrated rear vertical growth ribs rooting the incubator ridge
	for sx: float in [-1.0, 1.0]:
		_bay_span(bay, kit, "chorus_spine_segment", Vector3(sx * arch_side, floor_y, back), Vector3(sx * arch_side, floor_y, near), 0.28, 0.26, -1, batches)
		_bay_span(bay, kit, "chorus_spine_segment", Vector3(sx * arch_side, bay_top - 0.12, back), Vector3(sx * arch_side, bay_top - 0.12, 1.4), 0.26, 0.26, -1, batches)
		_bay_batch_add(batches, "chorus_root_node", Vector3(sx * arch_side, floor_y, back), Vector3.ONE * 0.92)
		_bay_batch_add(batches, "chorus_root_node", Vector3(sx * arch_side, floor_y, -1.0), Vector3.ONE * 0.88)
	for rx_frac: float in [-0.48, 0.10]:
		var rx_post := rx_frac * arch_side
		_bay_span(bay, kit, "chorus_spine_segment", Vector3(rx_post, floor_y, back), Vector3(rx_post, bay_top - 0.10, back), 0.26, 0.26, 5, batches)
		_bay_batch_add(batches, "chorus_root_node", Vector3(rx_post, floor_y, back), Vector3.ONE * 0.88)
		_bay_batch_add(batches, "chorus_root_node", Vector3(rx_post, bay_top - 0.08, back), Vector3.ONE * 0.86)
	_bay_span(bay, kit, "chorus_spine_segment", Vector3(-arch_side, floor_y, back), Vector3(arch_side, floor_y, back), 0.28, 0.26, -1, batches)
	for i in 3:
		_bay_batch_add(batches, "chorus_root_node", Vector3(-arch_side + arch_side * i, bay_top - 0.06, back), Vector3.ONE * 0.92)
	_bay_flush_batches(bay, kit, batches)
	# Tiered brooding anchor columns, spore lanterns, and lower cantilevered bio-polyp mooring blossoms
	var outrigger_len := clampf(arch_side - 2.30, 0.56, 0.90)
	for sx: float in [-1.0, 1.0]:
		var col_basis := Basis(Vector3.UP, 0.0 if sx > 0.0 else PI)
		_bay_part(bay, kit, "chorus_brood_pillar",
			Vector3(sx * (arch_side + 0.45), (bay_top + floor_y - 0.2) * 0.5, back - 0.12),
			Vector3(1.0, tower_h / 4.0, 1.0), col_basis)
		_bay_part(bay, kit, "chorus_spore_lantern",
			Vector3(sx * (arch_side + 0.55), bay_top - 0.08, back + 0.16),
			Vector3.ONE * 0.88)
		for pz: float in [-1.80, 1.35]:
			var rail_pt := Vector3(sx * arch_side, floor_y, pz)
			var tip_pt := Vector3(sx * (arch_side - outrigger_len), floor_y, pz)
			_bay_part(bay, kit, "chorus_tendon_bridge", rail_pt, Vector3(1.0, 1.0, outrigger_len),
				Basis.looking_at((tip_pt - rail_pt).normalized(), Vector3.UP))
			var polyp_pos := Vector3(sx * (arch_side - outrigger_len * 0.92), floor_y + 0.10, pz)
			var to_center := Vector3(-polyp_pos.x, 0.0, -polyp_pos.z).normalized()
			_bay_part(bay, kit, "chorus_bio_polyp", polyp_pos, Vector3.ONE, Basis.looking_at(to_center, Vector3.UP))
	# Rear nutrient incubator ridge, overhead dorsal carapace fronds, crown tending cilia, and spore lanterns
	_bay_part(bay, kit, "chorus_incubator_sac", Vector3(-arch_side * 0.19, mid_y + 0.22, back - 0.18))
	for i in 3:
		_bay_part(bay, kit, "chorus_canopy_frond", Vector3(-arch_side * 0.58 + i * arch_side * 0.58, bay_top + 0.02, back + 0.72))
		var lantern_y := (bay_top + 0.11) if i == 1 else (bay_top + 0.06)
		_bay_part(bay, kit, "chorus_spore_lantern", Vector3(-arch_side + arch_side * i, lantern_y, back), Vector3(0.74, 0.48, 0.74))
	var crown_x := clampf(arch_side * 0.27, 0.88, 1.15)
	_bay_part(bay, kit, "chorus_crown_cilia", Vector3(crown_x, bay_top - 0.02, -1.0))
	# Sinuous nutrient feeder tendrils clamped outside ship_swept_r + 0.38
	var arm_safe_r := ship_swept_r + 0.38
	var up_origin := Vector3(-clampf(arch_side * 0.38, 1.18, 1.52), bay_top - 0.06, -1.0)
	var up_target := Vector3(-clampf(arch_side * 0.22, 0.68, 0.88), maxf(bay_top - 0.84, ship_half_h + 0.44), -0.35)
	var up_span := up_target - up_origin
	_bay_part(bay, kit, "chorus_feeder_tendril", up_origin, Vector3(0.92, 0.92, up_span.length()), Basis.looking_at(up_span.normalized(), Vector3.UP))
	var left_origin := Vector3(-arch_side, 0.22, -1.0)
	var left_span := _umbilical_side_target(left_origin, 0.06, arch_side, arm_safe_r) - left_origin
	_bay_part(bay, kit, "chorus_feeder_tendril", left_origin, Vector3(0.92, 0.92, left_span.length()), Basis.looking_at(left_span.normalized(), Vector3.UP))
	var right_origin := Vector3(arch_side, -0.15, -1.0)
	var right_span := _umbilical_side_target(right_origin, -0.02, arch_side, arm_safe_r) - right_origin
	_bay_part(bay, kit, "chorus_feeder_tendril", right_origin, Vector3(0.92, 0.92, right_span.length()), Basis.looking_at(right_span.normalized(), Vector3.UP))
	for sx: float in [-1.0, 1.0]:
		var rear_origin := Vector3(sx * arch_side * 0.48, -0.45, back)
		var rear_tx: float = sx * arch_side * 0.42
		var max_rear_tz := -sqrt(maxf(0.0, arm_safe_r * arm_safe_r - rear_tx * rear_tx))
		var rear_tz := minf(back + 0.72, max_rear_tz)
		var rear_span := Vector3(rear_tx, -0.36, rear_tz) - rear_origin
		if rear_span.length() >= 0.25:
			_bay_part(bay, kit, "chorus_feeder_tendril", rear_origin, Vector3(0.86, 0.86, rear_span.length()), Basis.looking_at(rear_span.normalized(), Vector3.UP))
	return arch_side


func _build_eclipse_bay(bay: Node3D, kit: Dictionary, bay_side: float, bay_top: float, floor_y: float, ship_swept_r: float, ship_half_h: float) -> float:
	# Eclipse Obsidian Monolith Dock: sharp dark faceted obsidian phase-lock arcs, floating grav-pylons,
	# beveled basalt framing monoliths, suspended alignment rings, and cold violet-indigo corona seams.
	var batches := {}
	var back := -3.6
	var near := 4.4
	var arch_side := maxf(bay_side, ship_swept_r + 0.62)
	var mid_y := floor_y + (bay_top - floor_y) * 0.56
	var arch_cy := (bay_top + floor_y) * 0.5
	var arch_sy := (bay_top - floor_y) * 0.5 / 2.09
	var bridge_sx := arch_side / 3.0
	var tower_h := maxf(1.0, bay_top - floor_y - 0.2)
	# Suspended faceted phase-lock alignment ring arcs
	for az: float in [back, -1.55, 0.85]:
		for sx: float in [-1.0, 1.0]:
			var arc_basis := Basis(Vector3.UP, 0.0 if sx > 0.0 else PI)
			_bay_batch_add(batches, "eclipse_phase_arc", Vector3(sx * arch_side, arch_cy, az), Vector3(1.0, arch_sy, 1.0), arc_basis)
	# Overhead suspended obsidian phase-bridge halos
	for bz: float in [back, -1.0]:
		_bay_part(bay, kit, "eclipse_overhead_ring", Vector3(0.0, bay_top - 0.14, bz), Vector3(bridge_sx, 1.0, 1.0))
	# Hexagonal obsidian perimeter monolith framing bars and hovering octahedral grav-anchor nodes
	for sx: float in [-1.0, 1.0]:
		_bay_span(bay, kit, "eclipse_spine_bar", Vector3(sx * arch_side, floor_y, back), Vector3(sx * arch_side, floor_y, near), 0.26, 0.26, -1, batches)
		_bay_span(bay, kit, "eclipse_spine_bar", Vector3(sx * arch_side, bay_top - 0.12, back), Vector3(sx * arch_side, bay_top - 0.12, 1.4), 0.24, 0.26, -1, batches)
		_bay_batch_add(batches, "eclipse_anchor_node", Vector3(sx * arch_side, floor_y, back), Vector3.ONE * 0.90)
		_bay_batch_add(batches, "eclipse_anchor_node", Vector3(sx * arch_side, floor_y, -1.0), Vector3.ONE * 0.86)
	for rx_frac: float in [-0.48, 0.10]:
		var rx_post := rx_frac * arch_side
		_bay_span(bay, kit, "eclipse_spine_bar", Vector3(rx_post, floor_y, back), Vector3(rx_post, bay_top - 0.10, back), 0.26, 0.26, 5, batches)
		_bay_batch_add(batches, "eclipse_anchor_node", Vector3(rx_post, floor_y, back), Vector3.ONE * 0.88)
		_bay_batch_add(batches, "eclipse_anchor_node", Vector3(rx_post, bay_top - 0.08, back), Vector3.ONE * 0.86)
	_bay_span(bay, kit, "eclipse_spine_bar", Vector3(-arch_side, floor_y, back), Vector3(arch_side, floor_y, back), 0.26, 0.26, -1, batches)
	for i in 3:
		_bay_batch_add(batches, "eclipse_anchor_node", Vector3(-arch_side + arch_side * i, bay_top - 0.06, back), Vector3.ONE * 0.90)
	_bay_flush_batches(bay, kit, batches)
	# Towering beveled obsidian monolith pillars, phase beacons, and floating zero-G grav-pylons
	for sx: float in [-1.0, 1.0]:
		var pil_basis := Basis(Vector3.UP, 0.0 if sx > 0.0 else PI)
		_bay_part(bay, kit, "eclipse_monolith_pillar",
			Vector3(sx * (arch_side + 0.48), (bay_top + floor_y - 0.2) * 0.5, back - 0.12),
			Vector3(1.0, tower_h / 4.0, 1.0), pil_basis)
		_bay_part(bay, kit, "eclipse_phase_beacon",
			Vector3(sx * (arch_side + 0.58), bay_top - 0.08, back + 0.16),
			Vector3.ONE * 0.88)
		for pz: float in [-1.75, 1.35]:
			var pylon_pos := Vector3(sx * (arch_side - 0.72), floor_y + 0.14, pz)
			var to_center := Vector3(-pylon_pos.x, 0.0, -pylon_pos.z).normalized()
			_bay_part(bay, kit, "eclipse_grav_pylon", pylon_pos, Vector3.ONE, Basis.looking_at(to_center, Vector3.UP))
	# Rear Archive telemetry monolith vault, overhead sunshade heat-shield baffles, crown calibrator, and beacons
	_bay_part(bay, kit, "eclipse_archive_vault", Vector3(-arch_side * 0.19, mid_y + 0.22, back - 0.18))
	for i in 3:
		_bay_part(bay, kit, "eclipse_shade_baffle", Vector3(-arch_side * 0.58 + i * arch_side * 0.58, bay_top + 0.02, back + 0.72))
		var beacon_y := (bay_top + 0.11) if i == 1 else (bay_top + 0.06)
		_bay_part(bay, kit, "eclipse_phase_beacon", Vector3(-arch_side + arch_side * i, beacon_y, back), Vector3(0.74, 0.48, 0.74))
	var crown_x := clampf(arch_side * 0.27, 0.88, 1.15)
	_bay_part(bay, kit, "eclipse_crown_projector", Vector3(crown_x, bay_top - 0.02, -1.0))
	# Segmented phase-lock emitter lances clamped outside ship_swept_r + 0.38
	var arm_safe_r := ship_swept_r + 0.38
	var up_origin := Vector3(-clampf(arch_side * 0.38, 1.18, 1.52), bay_top - 0.06, -1.0)
	var up_target := Vector3(-clampf(arch_side * 0.22, 0.68, 0.88), maxf(bay_top - 0.84, ship_half_h + 0.44), -0.35)
	var up_span := up_target - up_origin
	_bay_part(bay, kit, "eclipse_tether_emitter", up_origin, Vector3(0.92, 0.92, up_span.length()), Basis.looking_at(up_span.normalized(), Vector3.UP))
	var left_origin := Vector3(-arch_side, 0.22, -1.0)
	var left_span := _umbilical_side_target(left_origin, 0.06, arch_side, arm_safe_r) - left_origin
	_bay_part(bay, kit, "eclipse_tether_emitter", left_origin, Vector3(0.92, 0.92, left_span.length()), Basis.looking_at(left_span.normalized(), Vector3.UP))
	var right_origin := Vector3(arch_side, -0.15, -1.0)
	var right_span := _umbilical_side_target(right_origin, -0.02, arch_side, arm_safe_r) - right_origin
	_bay_part(bay, kit, "eclipse_tether_emitter", right_origin, Vector3(0.92, 0.92, right_span.length()), Basis.looking_at(right_span.normalized(), Vector3.UP))
	for sx: float in [-1.0, 1.0]:
		var rear_origin := Vector3(sx * arch_side * 0.48, -0.45, back)
		var rear_tx: float = sx * arch_side * 0.42
		var max_rear_tz := -sqrt(maxf(0.0, arm_safe_r * arm_safe_r - rear_tx * rear_tx))
		var rear_tz := minf(back + 0.72, max_rear_tz)
		var rear_span := Vector3(rear_tx, -0.36, rear_tz) - rear_origin
		if rear_span.length() >= 0.25:
			_bay_part(bay, kit, "eclipse_tether_emitter", rear_origin, Vector3(0.86, 0.86, rear_span.length()), Basis.looking_at(rear_span.normalized(), Vector3.UP))
	# Collimated cold-violet inspection projectors aimed at the hull
	var proj_heads: Array[Vector3] = [
		Vector3(-arch_side + 0.20, bay_top - 0.85, back + 0.18),
		Vector3(arch_side - 0.20, bay_top - 0.85, back + 0.18),
		Vector3(-arch_side, bay_top - 0.16, 1.2),
		Vector3(arch_side, bay_top - 0.16, 1.2),
	]
	for head_pos: Vector3 in proj_heads:
		_bay_part(bay, kit, "eclipse_lens_projector", head_pos, Vector3.ONE, Basis.looking_at((Vector3.ZERO - head_pos).normalized(), Vector3.UP))
	return arch_side


func _build_glasswright_bay(bay: Node3D, kit: Dictionary, bay_side: float, bay_top: float, floor_y: float, ship_swept_r: float, ship_half_h: float) -> float:
	# Glasswright Prism Kiln: sculpted Venetian blown-glass kiln arches, faceted prism-lattice alignment ribs,
	# spun crystalline filament tethers, and warm gold-cyan refraction emitters, zero industrial metal girders.
	var batches := {}
	var back := -3.6
	var near := 4.4
	var arch_side := maxf(bay_side, ship_swept_r + 0.62)
	var mid_y := floor_y + (bay_top - floor_y) * 0.56
	var arch_cy := (bay_top + floor_y) * 0.5
	var arch_sy := (bay_top - floor_y) * 0.5 / 2.09
	var bridge_sx := arch_side / 3.0
	var tower_h := maxf(1.0, bay_top - floor_y - 0.2)
	# Swept blown-glass kiln arches with smoothly inset gold & cyan stained prism coves
	for az: float in [back, -1.70, -0.15, 1.15]:
		for sx: float in [-1.0, 1.0]:
			var arch_basis := Basis(Vector3.UP, 0.0 if sx > 0.0 else PI)
			_bay_batch_add(batches, "glass_kiln_arch", Vector3(sx * arch_side, arch_cy, az), Vector3(1.0, arch_sy, 1.0), arch_basis)
	# Overhead curved blown-glass vault bridges spanning the kiln crown
	for bz: float in [back, -1.0]:
		_bay_part(bay, kit, "glass_overhead_vault", Vector3(0.0, bay_top - 0.14, bz), Vector3(bridge_sx, 1.0, 1.0))
	# Twisted prism-lattice perimeter ribs and astrolabe lens junction nodes
	for sx: float in [-1.0, 1.0]:
		_bay_span(bay, kit, "glass_prism_rib", Vector3(sx * arch_side, floor_y, back), Vector3(sx * arch_side, floor_y, near), 0.26, 0.26, -1, batches)
		_bay_span(bay, kit, "glass_prism_rib", Vector3(sx * arch_side, bay_top - 0.12, back), Vector3(sx * arch_side, bay_top - 0.12, 1.4), 0.24, 0.26, -1, batches)
		_bay_batch_add(batches, "glass_lens_node", Vector3(sx * arch_side, floor_y, back), Vector3.ONE * 0.90)
		_bay_batch_add(batches, "glass_lens_node", Vector3(sx * arch_side, floor_y, -1.0), Vector3.ONE * 0.86)
	for rx_frac: float in [-0.48, 0.10]:
		var rx_post := rx_frac * arch_side
		_bay_span(bay, kit, "glass_prism_rib", Vector3(rx_post, floor_y, back), Vector3(rx_post, bay_top - 0.10, back), 0.26, 0.26, 5, batches)
		_bay_batch_add(batches, "glass_lens_node", Vector3(rx_post, floor_y, back), Vector3.ONE * 0.88)
		_bay_batch_add(batches, "glass_lens_node", Vector3(rx_post, bay_top - 0.08, back), Vector3.ONE * 0.86)
	_bay_span(bay, kit, "glass_prism_rib", Vector3(-arch_side, floor_y, back), Vector3(arch_side, floor_y, back), 0.26, 0.26, -1, batches)
	for i in 3:
		_bay_batch_add(batches, "glass_lens_node", Vector3(-arch_side + arch_side * i, bay_top - 0.06, back), Vector3.ONE * 0.90)
	_bay_flush_batches(bay, kit, batches)
	# Fluted blown-glass kiln furnace spires, cut-crystal beacons, and cantilevered prism kiln pylons
	var outrigger_len := clampf(arch_side - 2.30, 0.56, 0.88)
	for sx: float in [-1.0, 1.0]:
		var spire_basis := Basis(Vector3.UP, 0.0 if sx > 0.0 else PI)
		_bay_part(bay, kit, "glass_kiln_spire",
			Vector3(sx * (arch_side + 0.46), (bay_top + floor_y - 0.2) * 0.5, back - 0.12),
			Vector3(1.0, tower_h / 4.0, 1.0), spire_basis)
		_bay_part(bay, kit, "glass_refraction_beacon",
			Vector3(sx * (arch_side + 0.56), bay_top - 0.08, back + 0.16),
			Vector3.ONE * 0.88)
		for pz: float in [-1.75, 1.35]:
			var rail_pt := Vector3(sx * arch_side, floor_y, pz)
			var tip_pt := Vector3(sx * (arch_side - outrigger_len), floor_y, pz)
			_bay_part(bay, kit, "glass_cantilever_cane", rail_pt, Vector3(1.0, 1.0, outrigger_len),
				Basis.looking_at((tip_pt - rail_pt).normalized(), Vector3.UP))
			var pylon_pos := Vector3(sx * (arch_side - outrigger_len * 0.92), floor_y + 0.10, pz)
			var to_center := Vector3(-pylon_pos.x, 0.0, -pylon_pos.z).normalized()
			_bay_part(bay, kit, "glass_kiln_pylon", pylon_pos, Vector3.ONE, Basis.looking_at(to_center, Vector3.UP))
	# Rear arched stained-glass refraction gallery, pearl-nacre reflector vaults, astrolabe crown, and beacons
	_bay_part(bay, kit, "glass_refraction_gallery", Vector3(-arch_side * 0.19, mid_y + 0.22, back - 0.18))
	for i in 3:
		_bay_part(bay, kit, "glass_canopy_lens", Vector3(-arch_side * 0.58 + i * arch_side * 0.58, bay_top + 0.02, back + 0.72))
		var beacon_y := (bay_top + 0.11) if i == 1 else (bay_top + 0.06)
		_bay_part(bay, kit, "glass_refraction_beacon", Vector3(-arch_side + arch_side * i, beacon_y, back), Vector3(0.74, 0.48, 0.74))
	var crown_x := clampf(arch_side * 0.27, 0.88, 1.15)
	_bay_part(bay, kit, "glass_prism_crown", Vector3(crown_x, bay_top - 0.02, -1.0))
	# Braided spun crystalline filament tethers clamped outside ship_swept_r + 0.38
	var arm_safe_r := ship_swept_r + 0.38
	var up_origin := Vector3(-clampf(arch_side * 0.38, 1.18, 1.52), bay_top - 0.06, -1.0)
	var up_target := Vector3(-clampf(arch_side * 0.22, 0.68, 0.88), maxf(bay_top - 0.84, ship_half_h + 0.44), -0.35)
	var up_span := up_target - up_origin
	_bay_part(bay, kit, "glass_filament_tether", up_origin, Vector3(0.92, 0.92, up_span.length()), Basis.looking_at(up_span.normalized(), Vector3.UP))
	var left_origin := Vector3(-arch_side, 0.22, -1.0)
	var left_span := _umbilical_side_target(left_origin, 0.06, arch_side, arm_safe_r) - left_origin
	_bay_part(bay, kit, "glass_filament_tether", left_origin, Vector3(0.92, 0.92, left_span.length()), Basis.looking_at(left_span.normalized(), Vector3.UP))
	var right_origin := Vector3(arch_side, -0.15, -1.0)
	var right_span := _umbilical_side_target(right_origin, -0.02, arch_side, arm_safe_r) - right_origin
	_bay_part(bay, kit, "glass_filament_tether", right_origin, Vector3(0.92, 0.92, right_span.length()), Basis.looking_at(right_span.normalized(), Vector3.UP))
	for sx: float in [-1.0, 1.0]:
		var rear_origin := Vector3(sx * arch_side * 0.48, -0.45, back)
		var rear_tx: float = sx * arch_side * 0.42
		var max_rear_tz := -sqrt(maxf(0.0, arm_safe_r * arm_safe_r - rear_tx * rear_tx))
		var rear_tz := minf(back + 0.72, max_rear_tz)
		var rear_span := Vector3(rear_tx, -0.36, rear_tz) - rear_origin
		if rear_span.length() >= 0.25:
			_bay_part(bay, kit, "glass_filament_tether", rear_origin, Vector3(0.86, 0.86, rear_span.length()), Basis.looking_at(rear_span.normalized(), Vector3.UP))
	# Sculptural hooded optical kiln lamps aimed at the hull
	var lamp_heads: Array[Vector3] = [
		Vector3(-arch_side + 0.20, bay_top - 0.85, back + 0.18),
		Vector3(arch_side - 0.20, bay_top - 0.85, back + 0.18),
		Vector3(-arch_side, bay_top - 0.16, 1.2),
		Vector3(arch_side, bay_top - 0.16, 1.2),
	]
	for head_pos: Vector3 in lamp_heads:
		_bay_part(bay, kit, "glass_kiln_lamp", head_pos, Vector3.ONE, Basis.looking_at((Vector3.ZERO - head_pos).normalized(), Vector3.UP))
	return arch_side


func _install_damage(world: Node3D, view, ship: Dictionary, full: float) -> void:
	if float(ship["hp"]) >= full: return
	_ship_key = str(ship["uid"])
	_damage = damage_snapshot(ship, full)
	_fx = Fx.new()
	_fx.manual = true
	_fx.defer_initial_cuts = true
	world.add_child(_fx)
	_fx.setup({"quality": _bay_quality, "reduce_flashing": true})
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
