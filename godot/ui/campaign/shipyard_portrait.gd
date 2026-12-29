extends RefCounted
## Cool drydock-lit 3/4 fleet card portraits and orthographic top-down diagram renders
## from installed ship GLBs (ShipView), with crisp silhouette fallback when no GLB is installed.
## Viewports live as children of the shipyard node and are freed automatically when it closes.
## fleet_portrait.gd extends this script, so both share one snapshot cache and one list of pending captures (issue 4503).

const Ship := preload("res://render/ship_view.gd")
const HT := preload("res://render/hull_table.gd")
const Look := preload("res://render/look.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const ShipyardDiagram := preload("res://ui/theme/shipyard_diagram.gd")

const MAX_CACHE := 128                       # 64 shipyard and 64 fleet pictures, in one cache
static var _snapshot_cache := {}             # cache key -> ImageTexture (cleared in clear_static)
static var _snapshot_lru: Array = []         # not GPU: oldest -> newest cache keys
static var _pending_snapshots: Array = []    # not GPU: pending 1-frame capture jobs
static var _pins := {}                       # not GPU: top-down cache key -> {weapon slot: [Vector2, ...]} (issue 4760)
static var _frame_hooked := false
static var _card_sky: Sky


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
		_pins.erase(victim)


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
		return {"code": code, "installed": true, "texture": cached, "viewport": null, "cached": true, "pins": _pins_for(key)}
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
		"pins": _pins_for(key),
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
	_pins.clear()
	_card_sky = null


## Names the picture's hull without loading it, so a cached picture costs no scene load (issue 4588).
static func _resolve_code(C, ship: Dictionary) -> Dictionary:
	var hull: Dictionary = C.HULLS[ship["tpl"]]
	var fac: String = str(C.factionOfTpl(ship["tpl"]))
	var cls: String = str(hull["cls"])
	var code: String = HT.code_for(fac, cls)
	var manifest: Dictionary = Ship.manifest()
	if manifest.get("ships", {}).has(ship["tpl"]):
		code = str(ship["tpl"])
	return {"code": code, "fac": fac, "cls": cls}


## The built hull, or null. Up to 120 MB, so ask only after the picture cache has missed, and hold the result until
## ShipView.setup returns: setup then finds the same scene in Godot's resource cache and does not read it a second time.
static func _load_installed(code: String) -> Resource:
	var manifest: Dictionary = Ship.manifest()
	for kind in ["ships", "hi", "hulls"]:
		if manifest.get(kind, {}).has(code) and ResourceLoader.exists(manifest[kind][code]["res"]):
			# Existence alone is not enough: missing texture dependencies can make a scene unloadable.
			var built: Resource = load(manifest[kind][code]["res"])
			if built != null:
				return built
	return null


## One static cubemap for both sets of cards. In the panorama, 0 is overhead and 0.5 is the horizon.
## Both card cameras catch the broad warm band on deck, with a dark break before the cool horizon rim.
## Finish every roughness level on the first draw, since a snapshot has no second frame.
static func _apply_card_sky(env: Environment, background: Color) -> void:
	env.background_mode = Environment.BG_COLOR
	env.background_color = background
	if not Look.fleet_lighting_enabled(): return
	if _card_sky == null:
		var ramp := Gradient.new()
		ramp.offsets = PackedFloat32Array([0.0, 0.16, 0.26, 0.33, 0.42, 0.49, 0.58, 1.0])
		ramp.colors = PackedColorArray([Color("29354a"), Color("45546b"), Color("d0c6b6"), Color("938e86"),
			Color("1b2330"), Color("7196c5"), Color("263346"), Color("101420")])
		var strip := GradientTexture2D.new()
		strip.width = 4
		strip.height = 128
		strip.fill_to = Vector2.DOWN
		strip.gradient = ramp
		var mat := PanoramaSkyMaterial.new()
		mat.panorama = strip
		_card_sky = Sky.new()
		_card_sky.sky_material = mat
		_card_sky.radiance_size = Sky.RADIANCE_SIZE_128
		_card_sky.process_mode = Sky.PROCESS_MODE_QUALITY
	env.sky = _card_sky
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY


## The shared ship stage rig (issue 4440) under a picture's own background, in place of two private Filmic setups.
static func add_stage(world: Node3D, background: Color, yaw_deg: float) -> void:
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	world.add_child(env)
	var key := DirectionalLight3D.new()
	world.add_child(key)
	var fill := DirectionalLight3D.new()
	world.add_child(fill)
	Look.apply_ship_stage_env(env.environment, key, fill, yaw_deg)
	_apply_card_sky(env.environment, background)


## Bottom-left fleet cards, on the obsidian groove (Neon r7), lit as the ship is in battle.
static func make_card_portrait(parent: Node, C, ship: Dictionary, pixels: Vector2i, target: Object = null) -> Dictionary:
	var info := _resolve_code(C, ship)
	var ckey := cache_key("card", str(ship["tpl"]), str(info["code"]), pixels)
	var hit := _reuse_cached_or_pending(ckey, str(info["code"]), target)
	if not hit.is_empty():
		return hit
	if DisplayServer.get_name() == "headless":
		return {"code": info["code"], "installed": false, "texture": null}
	var built := _load_installed(info["code"])
	if built == null and info["cls"] != "Squadron":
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
	add_stage(world, UiF2.TROUGH_BG, 34.0)   # cool obsidian #0a0c10, the same groove as the Tier 3 wells (Neon r7)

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


# A copy, so a caller that edits its pins cannot change the next visit's.
static func _pins_for(key: String) -> Dictionary:
	return (_pins.get(key, {}) as Dictionary).duplicate(true)


## Where each gun sits on the top-down picture (issue 4760): {weapon slot: [Vector2, ...]}, 0..1 from its top left corner.
## Reads the hull's hp_w<slot>_<gun>_<arc>_<n> points (docs/ship_pipeline/HARDPOINTS.md) along the camera's axes: +X (bow) is right
## and +Z (starboard) is down. guns is derive(ship)["weapons"]. Exact slot+weapon matches claim their mounts first; remaining
## unpinned guns on shared variants may claim unclaimed mounts of the same weapon id (exact arc first, then any arc), never
## stealing another weapon's mount or double-claiming a mount (which would cross leaders). Unmatched guns get an outline pin.
## With no guns: every point, as named. hull_code is the model's code: the Daybreak's second deck turret is filed under the
## first one's slot (fx_hull.gd gun_slot). A muzzle past the edge of the picture has its pin just inside that edge.
static func pins_of(root: Node3D, center: Vector3, span: float, aspect: float = 0.5, guns: Array = [], hull_code := "") -> Dictionary:
	var out := {}
	var pattern := RegEx.create_from_string("^hp_w(\\d+)_([A-Za-z0-9_]+)_([FTPS])_\\d+$")   # fx_hull.gd HP_RE "gun"
	var mounts := {}   # mount_slot -> {"weapon": String, "arc": String, "pts": Array[Vector2]}
	var order: Array[int] = []
	for node: Node3D in (root.find_children("hp_w*", "Node3D", true, false) if root != null else []):
		var found := pattern.search(String(node.name))
		if found == null:
			continue
		var slot := Ship.ATTACH.gun_slot(hull_code, node.get_meta("extras", {}), found.get_string(1).to_int())
		# A turret's points turn with it, so place each through all its parents. This is global_transform, which Godot refuses
		# while the page is not in the tree yet.
		var at := node.transform
		var up := node.get_parent_node_3d()
		while up != null:
			at = up.transform * at
			up = up.get_parent_node_3d()
		var uv := Vector2(0.5 + (at.origin.x - center.x) / span, 0.5 + (at.origin.z - center.z) / (span * aspect)).clampf(0.01, 0.99)
		if guns.is_empty():
			if not out.has(slot):
				out[slot] = [] as Array[Vector2]
			(out[slot] as Array[Vector2]).append(uv)
			continue
		if not mounts.has(slot):
			mounts[slot] = {"weapon": found.get_string(2), "arc": found.get_string(3), "pts": [] as Array[Vector2]}
			order.append(slot)
		var slot_mount: Dictionary = mounts[slot]
		(slot_mount["pts"] as Array[Vector2]).append(uv)
	if not guns.is_empty():
		order.sort()
		var claimed := {}
		# Pass 1: exact slot and weapon id.
		for gi in guns.size():
			var gun: Dictionary = guns[gi]
			if mounts.has(gi):
				var exact_mount: Dictionary = mounts[gi]
				if str(exact_mount["weapon"]) == str(gun.get("id", "")):
					out[gi] = (exact_mount["pts"] as Array[Vector2]).duplicate()
					claimed[gi] = true
		# Pass 2: unclaimed mounts of the same weapon id (exact arc first, then any arc).
		for exact_arc: bool in [true, false]:
			for ri in guns.size():
				if out.has(ri):
					continue
				var rem_gun: Dictionary = guns[ri]
				var wid := str(rem_gun.get("id", ""))
				var warc := str(rem_gun.get("arc", ""))
				var pts: Array[Vector2] = []
				for ms: int in order:
					if claimed.has(ms):
						continue
					var mount: Dictionary = mounts[ms]
					if str(mount["weapon"]) != wid:
						continue
					if exact_arc and str(mount["arc"]) != warc:
						continue
					pts.append_array(mount["pts"] as Array[Vector2])
					claimed[ms] = true
				if not pts.is_empty():
					out[ri] = pts
	return ShipyardDiagram.fill_pins(guns, out)


## True top-down orthographic render of the installed ship with its bow to the RIGHT, port UP and starboard DOWN, as the
## arc bench draws its cones (shipyard_diagram.gd BOW_SCREEN_RAD, issue 4299). "pins" holds every gun's place on it.
static func make_topdown(parent: Node, C, ship: Dictionary, pixels: Vector2i, target: Object = null) -> Dictionary:
	var info := _resolve_code(C, ship)
	var ckey := cache_key("topdown", str(ship["tpl"]), str(info["code"]), pixels)
	var guns: Array = C.derive(ship)["weapons"]
	if not _pins.has(ckey):
		_pins[ckey] = pins_of(null, Vector3.ZERO, 1.0, 0.5, guns)   # outline pins, until the hull below is read
	var hit := _reuse_cached_or_pending(ckey, str(info["code"]), target)
	if not hit.is_empty():
		return hit
	if DisplayServer.get_name() == "headless":
		return {"code": info["code"], "installed": false, "texture": null, "pins": _pins_for(ckey)}
	var built := _load_installed(info["code"])
	if built == null and info["cls"] != "Squadron":
		return {"code": info["code"], "installed": false, "texture": null, "pins": _pins_for(ckey)}
	var vp := SubViewport.new()
	vp.size = pixels
	vp.own_world_3d = true
	vp.transparent_bg = true
	vp.msaa_3d = Viewport.MSAA_4X
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	parent.add_child(vp)

	var world := Node3D.new()
	vp.add_child(world)
	add_stage(world, Color.TRANSPARENT, 25.0)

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
	_pins[ckey] = pins_of(view.hull, center, camera.size, float(pixels.y) / float(pixels.x), guns, str(info["code"]))
	var art := {"code": info["code"], "installed": true, "texture": vp.get_texture(), "viewport": vp, "cached": false,
		"pins": _pins_for(ckey)}
	_schedule_snapshot(ckey, vp, art, target)
	return art
