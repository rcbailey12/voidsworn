extends "res://ui/campaign/shipyard_portrait.gd"
# One still render per template, shared by the manifest strips and the workspace.
# The snapshot cache, the pending captures and the hull lookup are the shipyard portrait's own (issue 4503).


# On the static_caches.gd list by name, so it says so itself. Statics are shared with the parent: this clears both.
static func clear_static() -> void:
	super.clear_static()


# Share the battle tone curve and cool ambient without changing the global shadow
# filter or running screen-space passes for every small transparent card.
static func preview_environment() -> Environment:
	var env := Environment.new()
	Look.apply(env, null, null, {"quality": "high"})
	env.ambient_light_sky_contribution = 0.0
	env.glow_enabled = false
	return env

static func _portrait_msaa(parent: Node = null) -> Viewport.MSAA:
	if RenderingServer.get_current_rendering_method() == "gl_compatibility":
		return Viewport.MSAA_DISABLED
	var tree: SceneTree = parent.get_tree() if parent != null and parent.is_inside_tree() else Engine.get_main_loop() as SceneTree
	var q := "max"
	if tree != null and tree.root != null:
		var shell := tree.root.get_node_or_null("Main")
		if shell != null and "settings" in shell and shell.settings is Dictionary:
			q = str(shell.settings.get("quality", "max")).to_lower()
	match q:
		"low": return Viewport.MSAA_DISABLED
		"medium": return Viewport.MSAA_2X
		_: return Viewport.MSAA_4X


static func fleet_cache_key(tpl: String, code: String, pixels: Vector2i, msaa: Viewport.MSAA) -> String:
	var base := cache_key("fleet", tpl, code, pixels)
	return base if msaa == Viewport.MSAA_4X else "%s|msaa%d" % [base, int(msaa)]


static func make(parent: Node, C, ship: Dictionary, pixels: Vector2i, live := false, target: Object = null) -> Dictionary:
	var info := _resolve_code(C, ship)
	var code: String = info["code"]
	var msaa := _portrait_msaa(parent)
	# Issue 4588: look for a finished picture before loading the hull.
	var ckey := "" if live else fleet_cache_key(str(ship["tpl"]), code, pixels, msaa)
	if not live:
		var hit := _reuse_cached_or_pending(ckey, code, target)
		if not hit.is_empty():
			return hit
	var built := _load_installed(code)
	if built == null and info["cls"] != "Squadron": return {"code": code, "installed": false, "texture": null}
	var vp = SubViewport.new(); vp.size = pixels; vp.own_world_3d = true
	vp.msaa_3d = msaa
	vp.transparent_bg = true
	vp.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE if live else SubViewport.UPDATE_ONCE
	parent.add_child(vp)
	var world = Node3D.new(); vp.add_child(world)
	var env = WorldEnvironment.new(); var e := preview_environment()
	env.environment = e; world.add_child(env)
	var key := DirectionalLight3D.new()
	world.add_child(key)
	var fill := DirectionalLight3D.new()
	world.add_child(fill)
	Look.apply_ship_stage_env(e, key, fill, -30.0)   # issue 4440: one rig on every ship picture
	_apply_card_sky(e, Color.TRANSPARENT)
	var view = Ship.new(); world.add_child(view)
	view.setup({"id": ship.get("uid", "portrait"), "fac": info["fac"], "cls": info["cls"], "tpl": ship["tpl"], "facing": 0}, Vector3.ZERO)
	view.set_process(false)
	if view.ring != null: view.ring.visible = false
	var camera = Camera3D.new(); world.add_child(camera)
	_frame(vp, camera, _visible_bounds(view))
	camera.current = true
	var art := {"code": code, "installed": true, "texture": vp.get_texture(), "viewport": vp, "cached": false}
	# Issue 1542: 1-frame ImageTexture snapshot on real GPU renderers (headless keeps the live SubViewport for shipyard_gantry_test.gd).
	if not live and DisplayServer.get_name() != "headless":
		_schedule_snapshot(ckey, vp, art, target)
	return art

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
