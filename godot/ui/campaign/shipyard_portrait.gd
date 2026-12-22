extends RefCounted
## Cool drydock-lit 3/4 fleet card portraits and orthographic top-down diagram renders
## from installed ship GLBs (ShipView), with crisp silhouette fallback when no GLB is installed.
## Viewports live as children of the shipyard node and are freed automatically when it closes.

const Ship := preload("res://render/ship_view.gd")
const HT := preload("res://render/hull_table.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const ShipyardDiagram := preload("res://ui/theme/shipyard_diagram.gd")

const MAX_CACHE := 64
static var _snapshot_cache := {}             # cache key -> ImageTexture (cleared in clear_static)
static var _snapshot_lru: Array = []         # not GPU: oldest -> newest cache keys
static var _pending_snapshots: Array = []    # not GPU: pending 1-frame capture jobs
static var _frame_hooked := false


static func cache_key(kind: String, tpl: String, code: String, pixels: Vector2i) -> String:
	return "yard|%s|%s|%s|%s|%dx%d" % [kind, tpl, code, Ship.hull_asset_key(code), pixels.x, pixels.y]


static func get_cached(key: String) -> ImageTexture:
	if not _snapshot_cache.has(key):
		return null
	var idx := _snapshot_lru.find(key)
	if idx >= 0:
		_snapshot_lru.remove_at(idx)
	_snapshot_lru.append(key)
	return _snapshot_cache[key] as ImageTexture


static func put_cached(key: String, tex: ImageTexture, max_entries := MAX_CACHE) -> void:
	if key.is_empty() or tex == null:
		return
	_snapshot_cache[key] = tex
	var idx := _snapshot_lru.find(key)
	if idx >= 0:
		_snapshot_lru.remove_at(idx)
	_snapshot_lru.append(key)
	var cap := maxi(max_entries, 1)
	while _snapshot_lru.size() > cap:
		var victim := str(_snapshot_lru.pop_front())
		_snapshot_cache.erase(victim)


static func cache_size() -> int:
	return _snapshot_cache.size()


static func pending_count() -> int:
	return _pending_snapshots.size()


static func bind_target(art: Dictionary, target: Object) -> void:
	if art.is_empty() or target == null or bool(art.get("cached", false)):
		return
	if art.get("_snapshot_targets") is Array:
		var list: Array = art["_snapshot_targets"]
		for wr in list:
			if wr is WeakRef and (wr as WeakRef).get_ref() == target:
				return
		list.append(weakref(target))


static func _apply_snapshot_targets(targets: Array, old_tex: Texture2D, new_tex: ImageTexture) -> void:
	for wr in targets:
		var obj = (wr as WeakRef).get_ref() if wr is WeakRef else null
		if obj == null or not is_instance_valid(obj):
			continue
		if obj is TextureRect:
			if old_tex == null or (obj as TextureRect).texture == old_tex:
				(obj as TextureRect).texture = new_tex
		elif obj is ShipyardDiagram:
			(obj as ShipyardDiagram).replace_ship_texture(old_tex, new_tex)


static func _node_surviving(n: Node) -> bool:
	if n == null or not is_instance_valid(n):
		return false
	var cur: Node = n
	while cur != null:
		if not is_instance_valid(cur) or cur.is_queued_for_deletion():
			return false
		cur = cur.get_parent()
	return true


static func _find_pending(key: String) -> Dictionary:
	if key.is_empty():
		return {}
	for job in _pending_snapshots:
		if str(job.get("key", "")) != key:
			continue
		var vp_v = (job["vp_ref"] as WeakRef).get_ref() if job.get("vp_ref") is WeakRef else null
		if not (vp_v is SubViewport) or not _node_surviving(vp_v as Node):
			continue
		return job
	return {}


static func _reuse_cached_or_pending(key: String, code: String, target: Object = null) -> Dictionary:
	var cached := get_cached(key)
	if cached != null:
		return {"code": code, "installed": true, "texture": cached, "viewport": null, "cached": true}
	var job := _find_pending(key)
	if job.is_empty():
		return {}
	var vp_v = (job["vp_ref"] as WeakRef).get_ref()
	if not (vp_v is SubViewport) or not _node_surviving(vp_v as Node):
		return {}
	var vp: SubViewport = vp_v as SubViewport
	var targets: Array = job["targets"]
	var art := {
		"code": code,
		"installed": true,
		"texture": vp.get_texture(),
		"viewport": vp,
		"cached": false,
		"_snapshot_targets": targets,
	}
	var arts: Array = job["arts"]
	arts.append(art)
	if target != null:
		bind_target(art, target)
	return art


static func _schedule_snapshot(key: String, vp: SubViewport, art: Dictionary, target: Object = null) -> void:
	var targets: Array = []
	art["_snapshot_targets"] = targets
	if target != null:
		bind_target(art, target)
	_pending_snapshots.append({
		"key": key,
		"vp_ref": weakref(vp),
		"arts": [art],
		"targets": targets,
		"tries": 0,
		"tree_waits": 0,
	})
	if not _frame_hooked:
		_frame_hooked = true
		RenderingServer.frame_post_draw.connect(_on_frame_post_draw)


static func _complete_snapshot_job(job: Dictionary, vtex: Texture2D, tex: ImageTexture) -> void:
	put_cached(str(job["key"]), tex)
	var arts: Array = job.get("arts", [])
	for item in arts:
		if item is Dictionary:
			var art: Dictionary = item
			art["texture"] = tex
			art["viewport"] = null
			art["cached"] = true
			art.erase("_snapshot_targets")
	_apply_snapshot_targets(job["targets"] as Array, vtex, tex)


static func _on_frame_post_draw() -> void:
	var jobs := _pending_snapshots.duplicate()
	var still_pending: Array = []
	for job in jobs:
		var vp = (job["vp_ref"] as WeakRef).get_ref()
		if not (vp is SubViewport) or not _node_surviving(vp as Node):
			continue
		if not (vp as Node).is_inside_tree():
			var waits := int(job.get("tree_waits", 0)) + 1
			if waits < 8:
				job["tree_waits"] = waits
				still_pending.append(job)
			continue
		var vtex: Texture2D = (vp as SubViewport).get_texture()
		var img: Image = null
		if vtex != null and DisplayServer.get_name() != "headless":
			img = vtex.get_image()
		if img == null or img.is_empty():
			var tries := int(job.get("tries", 0)) + 1
			if tries < 4:
				job["tries"] = tries
				still_pending.append(job)
			continue
		var tex := ImageTexture.create_from_image(img)
		_complete_snapshot_job(job, vtex, tex)
		(vp as SubViewport).queue_free()
	_pending_snapshots = still_pending
	if _pending_snapshots.is_empty() and _frame_hooked:
		if RenderingServer.frame_post_draw.is_connected(_on_frame_post_draw):
			RenderingServer.frame_post_draw.disconnect(_on_frame_post_draw)
		_frame_hooked = false


static func clear_static() -> void:
	if _frame_hooked and RenderingServer.frame_post_draw.is_connected(_on_frame_post_draw):
		RenderingServer.frame_post_draw.disconnect(_on_frame_post_draw)
	_frame_hooked = false
	_pending_snapshots.clear()
	_snapshot_cache.clear()
	_snapshot_lru.clear()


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


## Cool-neutral drydock studio lighting for bottom-left fleet cards, on the obsidian groove (Neon r7).
static func make_card_portrait(parent: Node, C, ship: Dictionary, pixels: Vector2i, target: Object = null) -> Dictionary:
	var info := _resolve_installed(C, ship)
	if not info["installed"] or DisplayServer.get_name() == "headless":
		return {"code": info["code"], "installed": false, "texture": null}
	var ckey := cache_key("card", str(ship["tpl"]), str(info["code"]), pixels)
	var hit := _reuse_cached_or_pending(ckey, str(info["code"]), target)
	if not hit.is_empty():
		return hit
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
	e.background_color = UiF2.TROUGH_BG   # cool obsidian #0a0c10, the same groove as the Tier 3 wells (Neon r7)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.30, 0.33, 0.37)   # soft steel ambient, no bronze cast
	e.ambient_light_energy = 0.70
	e.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.environment = e
	world.add_child(env)

	# Cool-neutral drydock studio light: clean white-slate key from overhead, subtle neutral rim for the silhouette.
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-52, 34, 0)
	key.light_color = Color(0.94, 0.96, 1.0)
	key.light_energy = 3.0
	world.add_child(key)

	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-24, -142, 0)
	rim.light_color = Color(0.82, 0.86, 0.92)
	rim.light_energy = 1.05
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
	# The whole ship at any shape of picture: a wide strip keeps the close framing, a squarer one pulls back until the
	# bow and the engines are both in (issue 4299: the offers cut them off).
	camera.size = maxf(view.L * 0.44, view.L * 1.08 * float(pixels.y) / float(pixels.x))
	var center := view.visual_position()
	camera.look_at_from_position(center + Vector3(view.L * 0.42, view.L * 0.62, view.L * 0.88), center)
	camera.current = true
	var art := {"code": info["code"], "installed": true, "texture": vp.get_texture(), "viewport": vp, "cached": false}
	_schedule_snapshot(ckey, vp, art, target)
	return art


## True top-down orthographic render of the installed ship with its bow to the RIGHT, port UP and starboard DOWN, as the
## arc bench draws its cones (shipyard_diagram.gd BOW_SCREEN_RAD, issue 4299).
static func make_topdown(parent: Node, C, ship: Dictionary, pixels: Vector2i, target: Object = null) -> Dictionary:
	var info := _resolve_installed(C, ship)
	if not info["installed"] or DisplayServer.get_name() == "headless":
		return {"code": info["code"], "installed": false, "texture": null}
	var ckey := cache_key("topdown", str(ship["tpl"]), str(info["code"]), pixels)
	var hit := _reuse_cached_or_pending(ckey, str(info["code"]), target)
	if not hit.is_empty():
		return hit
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
	# Looking down -Y with up = -Z maps world +X (bow) to screen RIGHT, +Z (starboard) to DOWN.
	camera.look_at_from_position(center + Vector3(0.0, maxf(10.0, view.L * 2.2), 0.0), center, Vector3.FORWARD)
	camera.current = true
	var art := {"code": info["code"], "installed": true, "texture": vp.get_texture(), "viewport": vp, "cached": false}
	_schedule_snapshot(ckey, vp, art, target)
	return art
