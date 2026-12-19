extends RefCounted
# One still render per template, shared by the manifest strips and the workspace.
const Ship = preload("res://render/ship_view.gd")
const HT = preload("res://render/hull_table.gd")
const Look = preload("res://render/look.gd")

const MAX_CACHE := 64
static var _snapshot_cache := {}             # cache key -> ImageTexture (cleared in clear_static)
static var _snapshot_lru: Array = []         # not GPU: oldest -> newest cache keys
static var _pending_snapshots: Array = []    # not GPU: pending 1-frame capture jobs
static var _frame_hooked := false


static func cache_key(tpl: String, code: String, pixels: Vector2i) -> String:
	return "fleet|%s|%s|%s|%dx%d" % [tpl, code, Ship.hull_asset_key(code), pixels.x, pixels.y]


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
		if obj != null and is_instance_valid(obj) and obj is TextureRect:
			if old_tex == null or (obj as TextureRect).texture == old_tex:
				(obj as TextureRect).texture = new_tex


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

# Share the battle tone curve and cool ambient without changing the global shadow
# filter or running screen-space passes for every small transparent card.
static func preview_environment() -> Environment:
	var env := Environment.new()
	Look.apply(env, null, null, {"quality": "high"})
	env.ambient_light_sky_contribution = 0.0
	env.glow_enabled = false
	return env

static func make(parent: Node, C, ship: Dictionary, pixels: Vector2i, live := false, target: Object = null) -> Dictionary:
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
	# Issue 1542: 1-frame ImageTexture snapshot cache on real GPU renderers (headless keeps synchronous SubViewport for shipyard_gantry_test.gd).
	var use_cache := (not live) and DisplayServer.get_name() != "headless"
	var ckey := cache_key(str(ship["tpl"]), str(code), pixels) if use_cache else ""
	if use_cache:
		var hit := _reuse_cached_or_pending(ckey, str(code), target)
		if not hit.is_empty():
			return hit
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
	var art := {"code": code, "installed": true, "texture": vp.get_texture(), "viewport": vp, "cached": false}
	if use_cache:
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
