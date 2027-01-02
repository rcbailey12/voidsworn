extends Node3D
# One ship on the board: its hull (the game's mesh for its faction and class, or the 8K version for a flagship), scaled to
# the class length, turned to its facing, with engine glows, a selection ring, and the animation of its moves.

# the ring under the ship that is up: the Hollow Sun's ember, the battle screen's one accent (#ff8a3a, glass_shell.gd
# MAP_EMBER; issue 271 step 2, lime retired by R191)
const EMBER: Color = LINE_STYLE.ROLE["select"]   # issue 2464: the "select" line style role
const HT := preload("res://render/hull_table.gd")
const FLOOK := preload("res://fx/faction_look.gd")   # issue 1205: the one source for faction colours
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: seeds and asset keys use the old faction ids (stems)
const ATTACH := preload("res://fx/fx_hull.gd")
const CRAFT := preload("res://render/squadron_craft.gd")
const WING := preload("res://render/squadron_wing.gd")
const ALT_BAND := preload("res://render/altitude_band.gd")
const PG := preload("res://render/placeholder_guard.gd")
const ATLAS_STOCK := preload("res://fx/fx_atlas_stock.gd")
const THRUST := preload("res://fx/thrust_profile.gd")   # issue 1582: the six faction movement personalities
const LINE_STYLE := preload("res://render/line_style.gd")   # issue 1582: the drop-line takes the one line style (R362)
const STAGE_IN := preload("res://render/stage_in.gd")
const SILHOUETTE := preload("res://render/ship_silhouette.gd")
const SH := preload("res://fx/fx_shaders.gd")
const SHADER_CACHE := preload("res://render/shader_cache.gd")
const LOOK_BENT_NORMAL := preload("res://render/look_bent_normal.gd")
const HULL_SURFACE := preload("res://render/look_hull_surface.gd")   # issue 4355
const IDLE_MOTION := preload("res://fx/fx_idle.gd")   # issue 3157: station keeping (sway) and its trim jets, on by default
var squad_kind := ""

var u: Dictionary
var hull: Node3D
var hull_pivot: Node3D
var fx_clock: Node:
	set(value):
		fx_clock = value
		_motion_fx_step = -1
		if not squad_kind.is_empty() and is_instance_valid(hull):
			hull.set_process(value == null)
var _motion_fx_step := -1
# Issue 2249: only the visual wing anchor leaves its rules hex.
const GUARD_ORBIT_PERIOD := 16.0
const GUARD_ORBIT_CLEARANCE := 6.0
# Issue 2499 (Ryan, Nov 30 playtest: "they also don't seem to travel or there's a weird rubberbanding issues where there's a
# purple hex that you can click on and shoot at but the squadrons are still back near their other ship"): the orbit drew a
# wing around its carrier wherever its hex was, up to ten hexes away. It now only guards while the wing's hex is next to
# its carrier's (centres under GUARD_REACH apart: one hex is 17.3, two are 30 or more); a wing flown further draws on its
# own hex, where it is clicked and shot.
const GUARD_REACH := 1.5 * HT.HEX_ACROSS
var guard_carrier: Node3D
var guard_has_target := false
var _guard_phase := 0.0
var _guard_attack_until := 0.0
var _wing_away := Vector2(INF, -INF)
var _wing_craft_hidden := false
var _wing_landed := 0; var _wing_gen := 0
var _guard_mix := 0.0
var _guard_world_offset := Vector3.ZERO
var _guard_local_offset := Vector3.ZERO
var L := 10.0
var fac := "meridian"
var code := ""
var ring: MeshInstance3D
var engines: Array = []
var speed_k := 1.0          # the battle's SPEED (Enter or Space hurries a burn already under way)
var cur_yaw := 0.0
var dead := false:
	set(value):
		dead = value
		if dead:
			_move_age = INF
			_critical_hull = false
			if critical_mark != null:
				critical_mark.visible = false
			restore_wing_craft()
			clear_rcs_puffs()
			_clear_silhouette()
var bob_seed := 0.0
var meshes: Array = []
var fade := 1.0
var hull_base := Vector3.ZERO
var hull_lift := 0.0         # fitted hull's height above its rules hex; movement still owns the root
var hull_basis := Basis.IDENTITY # the hull's fitted basis (scale, mirror, yaw fix); bank and pitch are laid over it
# Issue 2471 (RULEBOOK 7.10a): the drawn hull's rest pose, off its rules root. rest_yaw (radians) and rest_shift (the
# root's frame: x along the keel, z across the beam) are the targets the battle solves (render/rest_pose.gd); the hull
# eases to them once settled and back to the rules pose while it moves. The root, ring and marker never take them.
var rest_yaw := 0.0
var rest_shift := Vector3.ZERO
var rest_scale := 1.0      # issue 2471: below 1 only when a turn and slide cannot keep the drawn hull out of a solid hex
var _rest_k := 1.0
var _rest_y := 0.0
var _rest_s := Vector3.ZERO
# R497 (issue 2501): a two-hex ship's rules root is its stern hex (its pivot); the drawn hull sits half a hex forward along
# the keel so it covers its stern and bow hexes, and every turn swings it around the stern as the rules do. Zero otherwise.
var foot_shift := Vector3.ZERO
var _rest_seen := false
var _rest_followers: Array = []   # issue 2471: [node, its hull-local transform] (the fx debris collider)
const REST_EASE := 2.2       # 1/s: how fast the drawn hull settles into, or out of, its rest pose
var a4 := false              # an A4 kit ship (not mirrored)
var tp: Dictionary = {}      # issue 1582: this faction's thrust profile (fx/thrust_profile.gd), set in setup
var _jet_rng := RandomNumberGenerator.new()  # issue 1582: jet roughness, seeded per unit so frames repeat
var hull_source := ""        # issue 1410: which manifest section the drawn hull loaded from ("ships", "hi", "hulls"), "" before setup
var hull_res := ""           # issue 1410: the resource path that loaded (read by render/hull_age.gd; "" for the placeholder block)
var bent_normal_bound := 0   # issue 4341: unique intact hull materials bound to optional Godot 4.5+ bent normal maps

static var _manifest = null
# the cache manifest ShipView reads; a test points it at its own cache (render/test/install_refresh_check.gd, issue 592)
static var manifest_path := "res://gen/manifest.json"


static func manifest() -> Dictionary:
	if _manifest == null:
		_manifest = {}
		if FileAccess.file_exists(manifest_path):
			_manifest = JSON.parse_string(FileAccess.get_file_as_string(manifest_path))
	return _manifest


# The export manifest already fingerprints the authored scene and its maps. Do not reread a GLB on the load path.
static func hull_asset_key(code: String, drawn_path := "") -> String:
	for group in ["ships", "hi", "hulls"]:
		var entry: Dictionary = manifest().get(group, {}).get(code, {})
		var path := str(entry.get("res", ""))
		if path.is_empty() or (not drawn_path.is_empty() and path != drawn_path):
			continue
		var source := str(entry.get("src", ""))
		return "" if source.is_empty() else "%s|%s|%s" % [code, path, source.sha256_text()]
	return ""


# Issue 4372: what this ship really draws, for checks and the bench. Reads only, and reads the textures back, so never call it
# in a fight. "exterior" has one row per different map on the ship outside its built rooms:
# {slot, path, width, height, mips, format}, mips counting the full-size level and format an Image.Format.
func material_diagnostic() -> Dictionary:
	var rows: Array = []
	var seen := {}
	for mi in meshes:
		if not is_instance_valid(mi) or (mi as MeshInstance3D).mesh == null or SILHOUETTE.is_interior_writer_mesh(mi):
			continue
		for i in (mi as MeshInstance3D).mesh.get_surface_count():
			# the paint under a surface wrapper or battle damage
			var m := HULL_SURFACE.source_of((mi as MeshInstance3D).get_active_material(i)) as BaseMaterial3D
			if m == null:
				continue
			for slot in ["albedo_texture", "normal_texture", "orm_texture", "roughness_texture", "metallic_texture", "ao_texture", "emission_texture"]:
				var t := m.get(slot) as Texture2D
				if t == null or seen.has(t):
					continue
				seen[t] = true
				var img := t.get_image()
				if img != null and not img.is_empty():
					rows.append({"slot": slot, "path": t.resource_path, "width": img.get_width(), "height": img.get_height(),
						"mips": img.get_mipmap_count() + 1, "format": img.get_format()})
	return {"code": code, "source": hull_source, "scene": hull_res, "exterior": rows}


# drop the static caches before the engine shuts down (resources held in statics outlive the RenderingServer and crash
# the exit on Windows: PC bot runs ended with an access violation after the summary)
static func clear_static() -> void:
	retire_prefetched_scenes()
	_external_loads.clear()
	_prefetch_cap_override = -1
	_sync_queued_collects = 0
	if not _retired_loads.is_empty() or not _retired_insts.is_empty():
		drain_build()
	_manifest = null
	_look_cache.clear()
	IDLE_MOTION.clear_static()
	_shader_keep.clear()
	_keep_tex = null
	_gt = null
	_sunward_throat_tex = null
	_rcs_mesh = null
	_rcs_mats.clear()
	_critical_hull_mesh_cache = null


# Issue 1434 (Artoo on PR 1445): a battle that leaves mid-build (the title backdrop when the player clicks) must not wait
# on the main thread for its hull loads and worker instances still running. It hands them here: each frame the finished
# ones are collected (a threaded load is got, a worker task is waited for, which is instant once it is complete, and its
# instance is freed). Quit gives the remaining work a bounded drain before the rendering server goes.
const PREFETCH_CAP_MAX := 8   # Issue 4332: leave guaranteed WorkerThreadPool headroom for Vulkan shader compiles
static var _retired_loads: Array = []   # resource paths whose threaded load still runs
static var _retired_insts: Array = []   # {"tid", "out": [instance]}
static var _prefetched_loads := {}      # not GPU: res path -> true, scenes actively in ResourceLoader threaded load
static var _external_loads := {}        # not GPU: res path -> true, active read-ahead/title loads counted in shared cap
static var _queued_loads: Array[String] = []   # Issue 4332: bounded queue shared by hulls, beacon, stations, terrain, and wrecks
static var _prefetch_cap_override := -1   # test hook only: -1 uses _worker_pool_threads()
static var _sync_queued_collects := 0     # test/diagnostic counter: collect_prefetched() calls that bypassed queue to sync load()
static var _reaping := false
static var _pumping := false
static var _exit_hooked := false


static func _worker_pool_threads() -> int:
	var configured := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
	if configured == 0:
		return 0
	if configured > 0:
		return configured
	return maxi(1, OS.get_processor_count())


# Issue 4332: cap simultaneous threaded scene loads (hulls, beacon, stations, terrain, wrecks, and tracked
# external read-ahead/title-kit loads) below WorkerThreadPool capacity so shader compilation on the same pool
# retains free worker threads. Explicit worker_pool/max_threads == 0 returns 0 to bypass load_threaded_request.
static func prefetch_cap(pool_threads := -1) -> int:
	if pool_threads == 0:
		return 0
	if pool_threads < 0:
		var threads := _worker_pool_threads()
		if threads <= 0:
			return 0
		if _prefetch_cap_override > 0:
			return _prefetch_cap_override
		pool_threads = threads
	return clampi(pool_threads / 2, 1, PREFETCH_CAP_MAX)


static func track_external_load(path: String) -> void:
	if path.is_empty():
		return
	if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		_external_loads[path] = true


static func untrack_external_load(path: String) -> void:
	if path.is_empty():
		return
	var had := _external_loads.has(path)
	_external_loads.erase(path)
	if had and not _queued_loads.is_empty():
		pump_prefetched_scenes()


static func prefetch_in_flight_count() -> int:
	var counted := {}
	for p in _prefetched_loads:
		var ps := str(p)
		if ResourceLoader.load_threaded_get_status(ps) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			counted[ps] = true
	for p in _retired_loads:
		var ps := str(p)
		if counted.has(ps):
			continue
		if ResourceLoader.load_threaded_get_status(ps) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			counted[ps] = true
	for p in _external_loads.keys():
		var ps := str(p)
		if ResourceLoader.load_threaded_get_status(ps) != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			_external_loads.erase(ps)
			continue
		counted[ps] = true
	return counted.size()


static func prefetch_queued_count() -> int:
	return _queued_loads.size()


static func is_prefetch_queued(path: String) -> bool:
	return _queued_loads.has(path)


static func is_prefetch_pending(path: String) -> bool:
	if path.is_empty():
		return false
	return _queued_loads.has(path) or ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS


static func _hook_pump() -> void:
	if _pumping or _queued_loads.is_empty():
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	_pumping = true
	if not tree.process_frame.is_connected(_on_prefetch_frame):
		tree.process_frame.connect(_on_prefetch_frame)


static func _unhook_pump() -> void:
	if not _pumping:
		return
	_pumping = false
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.process_frame.is_connected(_on_prefetch_frame):
		tree.process_frame.disconnect(_on_prefetch_frame)


static func _on_prefetch_frame() -> void:
	pump_prefetched_scenes()


# Feed queued scene loads into freed WorkerThreadPool slots without exceeding prefetch_cap().
# Counts both active _prefetched_loads and still-running _retired_loads toward the in-flight budget.
static func pump_prefetched_scenes() -> int:
	if _queued_loads.is_empty():
		_unhook_pump()
		return 0
	var cap := prefetch_cap()
	if cap <= 0:
		_queued_loads.clear()
		_unhook_pump()
		return 0
	var in_flight := prefetch_in_flight_count()
	var started := 0
	while in_flight < cap and not _queued_loads.is_empty():
		var p: String = _queued_loads.pop_front()
		if p.is_empty() or _prefetched_loads.has(p):
			continue
		_retired_loads.erase(p)
		if ResourceLoader.has_cached(p):
			continue
		if not ResourceLoader.exists(p) and not FileAccess.file_exists(p):
			continue
		if ResourceLoader.load_threaded_request(p, "", false) == OK:
			_prefetched_loads[p] = true
			started += 1
			in_flight += 1
	if not _queued_loads.is_empty():
		_hook_pump()
	else:
		_unhook_pump()
	if started > 0:
		_hook_exit()
	return started


static func promote_prefetched_scene(path: String) -> void:
	if path.is_empty():
		return
	var idx := _queued_loads.find(path)
	if idx > 0:
		_queued_loads.remove_at(idx)
		_queued_loads.push_front(path)
		pump_prefetched_scenes()


static func _hook_exit() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and not _exit_hooked and tree.root != null:
		_exit_hooked = true
		tree.root.tree_exiting.connect(_exit_build)


# Keep distinct scene files in flight together within prefetch_cap(). Nested texture loads can deadlock the
# worker pool on a full fleet, and saturating every WorkerThreadPool thread with mesh loads deadlocks
# Forward+ shader compilation on the same pool (issue 4332). Shared by hulls, beacon, stations, terrain, and wrecks.
# Enforces strict single ownership across _prefetched_loads, _queued_loads, and _retired_loads so a
# re-requested path is never stolen by reap_build().
static func prefetch_ship_scenes(paths: Array, priority := false) -> Array[String]:
	if prefetch_cap() <= 0:
		return []
	var accepted: Array[String] = []
	var to_queue: Array[String] = []
	var seen := {}
	for raw in paths:
		var p := str(raw)
		if p.is_empty() or seen.has(p):
			continue
		if _prefetched_loads.has(p):
			_retired_loads.erase(p)
			continue
		if _queued_loads.has(p):
			_retired_loads.erase(p)
			if priority:
				promote_prefetched_scene(p)
			continue
		seen[p] = true
		var was_retired := _retired_loads.has(p)
		_retired_loads.erase(p)
		var st := ResourceLoader.load_threaded_get_status(p)
		if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS or st == ResourceLoader.THREAD_LOAD_LOADED:
			if _external_loads.has(p) and not was_retired:
				# Share the in-flight external task with our own refcount (no extra worker thread, deduplicated in count).
				if ResourceLoader.load_threaded_request(p, "", false) == OK:
					_prefetched_loads[p] = true
					accepted.append(p)
				continue
			_prefetched_loads[p] = true
			accepted.append(p)
			continue
		if was_retired and st == ResourceLoader.THREAD_LOAD_FAILED:
			ResourceLoader.load_threaded_get(p)
		if ResourceLoader.has_cached(p):
			continue
		if not ResourceLoader.exists(p) and not FileAccess.file_exists(p):
			continue
		to_queue.append(p)
		accepted.append(p)
	if not to_queue.is_empty():
		if priority:
			for i in range(to_queue.size() - 1, -1, -1):
				_queued_loads.push_front(to_queue[i])
		else:
			_queued_loads.append_array(to_queue)
		pump_prefetched_scenes()
	if not accepted.is_empty():
		_hook_exit()
	return accepted


static func has_prefetched_scene(path: String) -> bool:
	return _prefetched_loads.has(path) or _queued_loads.has(path)


static func has_retired_load(path: String) -> bool:
	return _retired_loads.has(path)


static func collect_prefetched(path: String) -> Resource:
	if path.is_empty():
		return null
	if _queued_loads.has(path):
		_queued_loads.erase(path)
		_sync_queued_collects += 1
	var owned := _prefetched_loads.has(path) or _retired_loads.has(path)
	_prefetched_loads.erase(path)
	_retired_loads.erase(path)
	var loaded: Resource = null
	if owned and ResourceLoader.load_threaded_get_status(path) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		loaded = ResourceLoader.load_threaded_get(path)
	if loaded == null:
		loaded = load(path)
	if not _queued_loads.is_empty():
		pump_prefetched_scenes()
	elif _pumping:
		_unhook_pump()
	return loaded


static func collect_prefetched_scene(path: String) -> PackedScene:
	return collect_prefetched(path) as PackedScene


static func retire_prefetched_scenes(paths: Array = []) -> void:
	var retire_all := paths.is_empty()
	var targets: Array = _prefetched_loads.keys() if retire_all else paths
	if retire_all:
		_queued_loads.clear()
	else:
		for p_var in targets:
			_queued_loads.erase(str(p_var))
	var still_loading: Array = []
	for p_var in targets:
		var p := str(p_var)
		if not _prefetched_loads.has(p):
			continue
		_prefetched_loads.erase(p)
		var st := ResourceLoader.load_threaded_get_status(p)
		if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			still_loading.append(p)
		elif st != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			ResourceLoader.load_threaded_get(p)
	if not still_loading.is_empty():
		retire_build(still_loading, [])
	if _queued_loads.is_empty():
		_unhook_pump()
	elif not retire_all:
		pump_prefetched_scenes()


static func retire_build(paths: Array, insts: Array) -> void:
	for p in paths:
		var ps := str(p)
		if not _prefetched_loads.has(ps) and not _retired_loads.has(ps):
			_queued_loads.erase(ps)
			_retired_loads.append(ps)
	_retired_insts.append_array(insts)
	if _retired_loads.is_empty() and _retired_insts.is_empty():
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		drain_build()
		return
	if not _reaping:
		_reaping = true
		tree.process_frame.connect(reap_build)
	_hook_exit()


static func _free_inst(e: Dictionary) -> void:
	var out_val: Variant = e.get("out")
	var out_arr: Array = out_val if out_val is Array else []
	var n: Variant = out_arr[0] if not out_arr.is_empty() else null   # a retired debris cut holds data, not a node
	if n is Node and is_instance_valid(n) and (n as Node).get_parent() == null:
		(n as Node).free()


static func reap_build() -> void:
	for p in _retired_loads.duplicate():
		if _prefetched_loads.has(p):
			_retired_loads.erase(p)
			continue
		var st := ResourceLoader.load_threaded_get_status(p)
		if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			continue
		if st != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			ResourceLoader.load_threaded_get(p)
		_retired_loads.erase(p)
	for e in _retired_insts.duplicate():
		var tid := int(e.get("tid", -1))
		if tid < 0 or WorkerThreadPool.is_task_completed(tid):
			if tid >= 0:
				WorkerThreadPool.wait_for_task_completion(tid)
			_free_inst(e)
			_retired_insts.erase(e)
	if _retired_loads.is_empty() and _retired_insts.is_empty() and _reaping:
		_reaping = false
		var tree := Engine.get_main_loop() as SceneTree
		if tree != null and tree.process_frame.is_connected(reap_build):
			tree.process_frame.disconnect(reap_build)
	if not _queued_loads.is_empty():
		pump_prefetched_scenes()


# Issue 4209: never abandon live worker tasks or detached instances after the 2 s warning deadline on shutdown.
# Mirror fx.gd drain_retired(): keep reaping and servicing the RenderingServer until every retired job finishes.
static func drain_build() -> void:
	if not _prefetched_loads.is_empty() or not _queued_loads.is_empty():
		retire_prefetched_scenes()
	var n := retired_build_count()
	if n == 0:
		return
	var t0 := Time.get_ticks_usec()
	var deadline := Time.get_ticks_msec() + 2000
	var warned := false
	while true:
		reap_build()
		if retired_build_count() == 0:
			break
		if not warned and Time.get_ticks_msec() >= deadline:
			warned = true
			push_warning("[load] %d hull build jobs still running at the drain deadline; waiting for them before quit" % retired_build_count())
		RenderingServer.force_sync()
		OS.delay_usec(1000)
	print("[load] quit joined %d of %d retired build jobs in %.1f ms" % [
		n - retired_build_count(), n, (Time.get_ticks_usec() - t0) / 1000.0])


static func retired_build_count() -> int:
	return _retired_loads.size() + _retired_insts.size()


static func _exit_build() -> void:
	drain_build()
	_queued_loads.clear()
	_unhook_pump()
	_prefetched_loads.clear()
	_external_loads.clear()
	_retired_loads.clear()
	_retired_insts.clear()


# issue 1204: battle.gd drops the per-hull look copies when a battle leaves the tree (keys are that battle's materials)
static func clear_look_cache() -> void:
	_keep_shaders()
	_look_cache.clear()
	IDLE_MOTION.clear_window_materials()
	if ResourceLoader.exists("res://render/look.gd"):
		load("res://render/look.gd").clear_fit_cache()   # issue 1777: the per-fit-scale copies of those materials


# Issue 1434 (LOAD5 on the PC: the first Sunward hull of each battle spent 460 to 500 ms in _look). A hull material's
# shader lives only while a material uses it, so clearing the look cache at a battle's end freed every hull shader and
# the next battle compiled them again. One stand-in per shader stays: a copy of the looked material with its textures
# swapped for a 1 pixel one (no hull textures held), kept only when it still maps to the same shader. Cleared at quit.
static var _shader_keep := {}   # shader signature -> stand-in material
static var _keep_tex: Texture2D = null
const SHADER_KEEP_MAX := 96


# Which shader a BaseMaterial3D compiles to is set by its modes, features, flags and which textures it has; the
# colours and numbers are uniforms. Godot gives no shader RID for a BaseMaterial3D (LOAD12: get_shader_rid() is a
# script error), so two materials with the same signature share one shader, and one stand-in keeps it.
static func shader_sig(bm: BaseMaterial3D) -> String:
	return STAGE_IN.shader_sig(bm)


static func _keep_shaders() -> void:
	for m in _look_cache.values():
		var bm := m as BaseMaterial3D
		if bm == null or _shader_keep.size() >= SHADER_KEEP_MAX:
			continue
		var sig := shader_sig(bm)
		if _shader_keep.has(sig):
			continue
		if _keep_tex == null:
			var img := Image.create(1, 1, false, Image.FORMAT_RGBA8)
			img.fill(Color.WHITE)
			_keep_tex = ImageTexture.create_from_image(img)
		var k := bm.duplicate() as BaseMaterial3D
		for t in BaseMaterial3D.TEXTURE_MAX:
			if k.get_texture(t) != null:
				k.set_texture(t, _keep_tex)   # still a texture, so the same shader; no hull texture held
		_shader_keep[sig] = k


static func kept_shader_count() -> int:
	return _shader_keep.size()


func _enter_tree() -> void:
	_warm_ram_outline()
	if _drop_sel or _targeted:
		_update_silhouette()


func _exit_tree() -> void:
	for mesh in _ram_jobs:
		ram_outline(mesh, true)
	_ram_jobs.clear()
	_clear_silhouette(true)
	_free_active_puffs()
	_clear_rcs_puff_pool()
	# The dummy renderer can query instance shader parameters during hull teardown,
	# after a damaged mesh's surface materials have been freed. Detach the render
	# instances first, while their nodes and materials are still alive.
	if DisplayServer.get_name() != "headless" and RenderingServer.get_current_rendering_method() != "dummy":
		return
	for mi in meshes:
		if is_instance_valid(mi):
			(mi as MeshInstance3D).set_base(RID())


static func yaw_of(f) -> float:
	return -deg_to_rad(60.0 * float(f))


# Issue 1434: the hull resource setup() will load for this unit (the same choice: named variant, the unit's own code, then
# the A4 kit ship, the hi model, the plain hull), or "" for a strike wing or a unit with no built hull. The battle asks the
# loader for these on a worker thread as soon as the roster is known, so setup() finds them in the cache.
# issue 1434: true when this resource is an A4 kit ship (setup takes a worker-made instance of it as pre_inst)
static func is_kit_res(path: String) -> bool:
	for k in manifest().get("ships", {}):
		var e = manifest()["ships"][k]
		if e is Dictionary and str(e.get("res", "")) == path:
			return true
	return false


# Issue 4372: use_hi used to skip the max-detail "hi" rows here and in setup. An export has none (every warship ships as a
# "ships" scene and the builder prunes the rest), so the switch chose nothing. The argument stays for its callers.
static func hull_path(unit: Dictionary, _use_hi := true) -> String:
	var fac := str(unit.get("fac", "meridian"))
	if not FLOOK.has(fac):
		fac = "meridian"
	var cls := str(unit.get("cls", "Frigate")) if unit.get("cls") != null else "Frigate"
	if cls == "Squadron" or bool(unit.get("squadron", false)):
		return ""
	var man := manifest()
	var code := HT.template_code(fac, cls, str(unit.get("tpl", "")), man.get("ships", {}))
	if unit.has("code"):
		code = str(unit["code"])
	for k in ["ships", "hi", "hulls"]:
		if man.get(k) is Dictionary and man[k].has(code) and man[k][code] is Dictionary:
			return str(man[k][code].get("res", ""))
	return ""


# Issue 1434 (LOAD15: a Navy fighter wing's setup 0.7 s, its model scene loaded on the main thread): the installed strike
# craft model a squadron unit draws, for the battle's threaded preload; "" for a ship or a procedural craft
static func wing_res(unit: Dictionary) -> String:
	var cls := str(unit.get("cls", "Frigate")) if unit.get("cls") != null else "Frigate"
	if not (cls == "Squadron" or bool(unit.get("squadron", false))):
		return ""
	var fac := str(unit.get("fac", "meridian"))
	if not FLOOK.has(fac):
		fac = "meridian"
	return WING.model_res(fac, CRAFT.kind_for(unit))


# Issue 1434: the battle's sliced build may hand over the A4 hull already instantiated on a worker thread (pre_inst, a
# node not in the tree), and calls setup_begin and setup_end in separate frames when a stretch runs long. setup() runs
# both at once as before. stage_us holds the last setup's time per stage in microseconds (inst, look, fit, rest).
var pre_inst: Node3D = null
# Borrowed during setup only. The battle stage owns these model-specific caches, not the live ship.
var stage_paint: Variant = null
var stage_us := {}
var _end_pending := false
var _rooms_pending := false
var _end_pos := Vector3.ZERO
var _proc_was := true


# unit: a ship from the rules API's view() (id, fac, cls, facing ...)
func setup(unit: Dictionary, world_pos: Vector3, _use_hi := true) -> void:
	setup_begin(unit, world_pos)
	setup_end()


func setup_begin(unit: Dictionary, world_pos: Vector3, _use_hi := true, defer_rooms := false) -> void:
	var t0 := Time.get_ticks_usec()
	stage_us = {}
	_map_scene = null
	_critical_hull = false
	_board_mark_death_at = -1.0
	_board_mark_alpha = 1.0
	_cut_overlay_alpha = 1.0
	if critical_mark != null:
		critical_mark.queue_free()
		critical_mark = null
	u = unit
	fac = str(u.get("fac", "meridian"))
	if not FLOOK.has(fac):
		fac = "meridian"
	tp = THRUST.of(fac)
	_jet_rng.seed = hash("jet|" + str(u.get("id", FactionIds.stem(fac))))
	var cls := str(u.get("cls", "Frigate")) if u.get("cls") != null else "Frigate"
	L = HT.drawn(HT.CLS_LEN.get(cls, 10.0))
	code = HT.template_code(fac, cls, str(u.get("tpl", "")), manifest().get("ships", {}))
	hull_pivot = Node3D.new()
	hull_pivot.name = "hull_pivot"
	add_child(hull_pivot)
	var battle_wing := bool(u.get("squadron", false))
	var squad := cls == "Squadron" or battle_wing
	if squad:
		squad_kind = CRAFT.kind_for(u)
		code = FactionIds.stem(fac) + "|" + squad_kind   # R590: a compound id (asset and cache keys), so it keeps the stem
		L = HT.craft_length()
		var wing_id := str(u.get("id", "wing"))
		bob_seed = float(posmod(hash(wing_id), 10000)) / 1000.0
		hull = WING.new()
		hull.name = "hull"
		hull.calm = calm
		hull_pivot.add_child(hull)
		# Battle units carry the squadron flag; class-only portraits have no hex to patrol.
		if battle_wing:
			_guard_phase = ALT_BAND.seed_of(wing_id) * TAU
			hull.patrol_limit = HT.wing_reach()   # issue 2499: the whole wing under a frigate's length
			hull.patrol_target = 1.0
			hull.max_span = HT.wing_span()   # issue 2499: the whole wing below a frigate, the Chorus swarm too
		hull.setup(fac, squad_kind, L, 6 if fac == "chorus" else 3, bob_seed)
		L = hull.length   # a wider wing draws its craft smaller to fit (squadron_wing.gd max_span)
		stage_us = (hull.stage_us as Dictionary).duplicate()   # issue 1434: the wing's load, instance and finish times
		_collect(hull)
		_ring()
		position = world_pos
		cur_yaw = yaw_of(u.get("facing", 0))
		rotation.y = cur_yaw
		return
	if u.has("code"):
		code = str(u["code"])
	L = HT.drawn_length(code, cls)
	if u.has("code"):
		L = float(u.get("L", L))
	# R497: only a battle unit carries two_hex (the rules view); podiums, benches and backdrops keep the hull centred
	foot_shift = Vector3(HT.HEX_ACROSS * 0.5, 0.0, 0.0) if bool(u.get("two_hex", false)) else Vector3.ZERO
	bob_seed = randf() * 10.0
	hull = Node3D.new()
	hull.name = "hull"
	hull_pivot.add_child(hull)
	hull_source = ""
	hull_res = ""
	var man := manifest()
	var made := false
	# A4's kit ship when it is built (true chirality: no mirror; keeps skin_<n> patches and hp_* hard points for fx)
	if man.has("ships") and man["ships"].has(code):
		if pre_inst != null and is_instance_valid(pre_inst):
			hull.add_child(pre_inst)   # issue 1434: instantiated on a worker from this same resource
			made = true
			a4 = true
		else:
			var ps0 = collect_prefetched_scene(str(man["ships"][code]["res"]))
			if ps0 is PackedScene:
				_map_scene = ps0
				var inst0: Node3D = (ps0 as PackedScene).instantiate()
				hull.add_child(inst0)
				made = true
				a4 = true
		if made:
			hull_source = "ships"
			hull_res = str(man["ships"][code]["res"])
	elif pre_inst != null and is_instance_valid(pre_inst):
		pre_inst.free()   # not this unit's kit ship after all
	pre_inst = null
	if not made and man.has("hi") and man["hi"].has(code):
		var ps = collect_prefetched_scene(str(man["hi"][code]["res"]))
		if ps is PackedScene:
			_map_scene = ps
			var inst: Node3D = (ps as PackedScene).instantiate()
			hull.add_child(inst)
			made = true
			hull_source = "hi"
			hull_res = str(man["hi"][code]["res"])
	if not made and man.has("hulls") and man["hulls"].has(code):
		var mesh = load(man["hulls"][code]["res"])
		if mesh is Mesh:
			var mi := MeshInstance3D.new()
			mi.mesh = mesh
			hull.add_child(mi)
			made = true
			hull_source = "hulls"
			hull_res = str(man["hulls"][code]["res"])
	if not made:
		# no built hull (a copy of the project without gen/): a plain block, as an ArrayMesh like every real hull, since
		# G4's fx reads surface formats and arrays from the ship's meshes (primitive meshes have no surface_get_format)
		var pc := code if code != "" else "%s|%s" % [fac, cls]
		push_error("placeholder hull: %s" % pc)
		PG.note(pc)
		var bm := BoxMesh.new()
		bm.size = Vector3(1, 0.25, 0.35)
		var am := ArrayMesh.new()
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
		var mi := MeshInstance3D.new()
		mi.mesh = am
		hull.add_child(mi)
	_rooms_pending = false
	if defer_rooms:
		_rooms_pending = made and hull_source != "hulls" and not ATTACH.rooms_already_separated(hull)
		if not _rooms_pending:
			_collect(hull)
	else:
		if made and hull_source != "hulls":
			ATTACH.separate_imported_rooms(hull)
		_collect(hull)
	stage_us["inst"] = Time.get_ticks_usec() - t0
	_end_pos = world_pos
	_end_pending = true
	_proc_was = is_processing()
	set_process(false)   # no ring, engines or fit yet: _process waits for setup_end


# Issue 2466 / 2655 run 6: sliced room partition after setup_begin so LOD decoding runs on
# a worker thread and surface copies yield within the 50 ms frame budget. Keep the coroutine
# off the view itself: stop_build can free the staged view while a checkpoint is suspended.
static func setup_rooms(sv, checkpoint := Callable(), on_worker := Callable()) -> bool:
	if not is_instance_valid(sv) or sv.is_queued_for_deletion():
		return false
	if not sv._end_pending:
		return true
	if sv._rooms_pending:
		sv._rooms_pending = false
		if sv.hull != null:
			var guarded := Callable()
			if checkpoint.is_valid():
				guarded = func(force: bool, step: String) -> bool:
					var keep: bool = await checkpoint.call(force, step)
					return keep and is_instance_valid(sv) and not sv.is_queued_for_deletion()
			var ok: bool = await ATTACH.separate_imported_rooms_sliced(sv.hull, guarded, on_worker)
			if not ok or not is_instance_valid(sv) or sv.is_queued_for_deletion():
				return false
	if sv.meshes.is_empty() and sv.hull != null:
		sv._collect(sv.hull)
	return true


# the rest of setup: the faction look on every surface, the fit to the hex, the engines and the ring
# Issue 1434 (LOAD5: a first hull's look took up to 500 ms): the sliced load gives the look its own frame. Optional;
# setup_end runs it when this was not called.
var _looked := false


func setup_look(budget_us := -1, seen_shader_sigs = null, paint_ready := Callable()) -> bool:
	if not _end_pending or _looked:
		return true
	if _rooms_pending:
		_rooms_pending = false
		if hull != null:
			ATTACH.separate_imported_rooms(hull)
			_collect(hull)
	var t0 := Time.get_ticks_usec()
	var done := _look_some(budget_us, seen_shader_sigs, paint_ready)
	stage_us["look"] = int(stage_us.get("look", 0)) + Time.get_ticks_usec() - t0
	_looked = done
	return done


func setup_end() -> void:
	if not _end_pending:
		return
	_end_pending = false
	if _rooms_pending:
		_rooms_pending = false
		if hull != null:
			ATTACH.separate_imported_rooms(hull)
			_collect(hull)
	set_process(_proc_was)
	var t0 := Time.get_ticks_usec()
	if not _looked:
		_look()
		stage_us["look"] = Time.get_ticks_usec() - t0
	_looked = false
	var t1 := Time.get_ticks_usec()
	_fit()
	_split_windows()
	_wrap_exteriors()   # before the live hull is remembered, so a ship that stands up again wears the same skin
	var t2 := Time.get_ticks_usec()
	stage_us["fit"] = t2 - t1
	if fac == "eclipse":
		_remember_live_hull()
	_engines()
	_ring()
	position = _end_pos
	cur_yaw = yaw_of(u["facing"])
	rotation.y = cur_yaw
	stage_us["rest"] = Time.get_ticks_usec() - t2


# G4's per-faction hull fix (render/look.gd: rim light and albedo lift for the dark hulls), one material copy per hull
static var _look_cache := {}


func _look() -> void:
	_look_some(-1)


# Issue 1434 (LOAD9: V16_37's 17 surfaces took 450 to 840 ms, all of it assigning the override materials, about 30 to
# 50 ms each on the PC). The sliced load assigns surfaces until budget_us is spent and comes back next frame; -1 does
# them all. True when every surface is done. Timings and counts add up over the calls.
var _look_at := 0   # surfaces done so far, in the order meshes and surfaces are walked


# Issue 4108: when StageIn parallel paint priming is active on an unbaked hull, look ahead across
# upcoming surfaces so the single flush frame publishes up to PAINT_PRIME_CONCURRENCY cold materials
# together and primes them in parallel across worker threads. Never binds surface overrides here.
func _queue_parallel_paint_primes(stager: STAGE_IN, LOOK, after_idx: int, cache: Dictionary) -> void:
	var limit := STAGE_IN.paint_prime_concurrency() - 1
	var queued := 0
	var scan_idx := 0
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			scan_idx += 1
			if scan_idx <= after_idx:
				continue
			if queued >= limit:
				return
			var src: Material = mi.get_active_material(i)
			if src == null or LOOK.is_hull_baked(src, fac):
				continue
			var k := "%d|%s|%s|%s" % [src.get_instance_id(), fac, LOOK.pilot_arm(), LOOK_BENT_NORMAL.cache_key(src)]
			if not cache.has(k):
				cache[k] = LOOK.hull(src, fac, true)
			var mat: Material = cache[k]
			var before := stager.paint_prime_pending_count()
			if not stager.queue_paint_prime(mi, i, mat) and stager.paint_prime_pending_count() > before:
				queued += 1


func _look_some(budget_us: int, seen_shader_sigs = null, paint_ready := Callable()) -> bool:
	if _look_at == 0 and hull != null and not code.is_empty():
		bent_normal_bound = LOOK_BENT_NORMAL.apply_hull_tree(hull, code)
		stage_us["bent_normals"] = bent_normal_bound
		if bent_normal_bound > 0:
			print("[bent_normal] %s: bound %d material(s)" % [code, bent_normal_bound])
	if not ResourceLoader.exists("res://render/look.gd"):
		return true
	var LOOK = load("res://render/look.gd")
	var start := Time.get_ticks_usec()
	var idx := 0
	var did := 0
	var new_sig := false
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			if idx < _look_at:
				idx += 1
				continue
			if budget_us >= 0 and did > 0 and (new_sig or Time.get_ticks_usec() - start >= budget_us):
				return false
			did += 1
			idx += 1
			var src: Material = mi.get_active_material(i)
			if src == null:
				_look_at = idx
				continue
			# Issue 4108 (Ship Pipeline V4): offline-baked hull material matches current LOOK defaults.
			# Skip duplication, mutation, override binding, and cold paint priming completely.
			if LOOK.is_hull_baked(src, fac):
				LOOK.ensure_ao_floor(src)
				_look_at = idx
				if seen_shader_sigs is Dictionary:
					seen_shader_sigs[STAGE_IN._warm_material_key(src)] = true
				stage_us["look_baked_hits"] = int(stage_us.get("look_baked_hits", 0)) + 1
				continue
			var k := "%d|%s|%s|%s" % [src.get_instance_id(), fac, LOOK.pilot_arm(), LOOK_BENT_NORMAL.cache_key(src)]
			var t0 := Time.get_ticks_usec()
			var cache: Dictionary = _look_cache if stage_paint == null else stage_paint["base"]
			var made := not cache.has(k)
			if made:
				cache[k] = LOOK.hull(src, fac, true)
			var t1 := Time.get_ticks_usec()
			var mat: Material = cache[k]
			stage_us["look_new_mats"] = int(stage_us.get("look_new_mats", 0)) + t1 - t0
			if made:
				stage_us["look_counts"] = int(stage_us.get("look_counts", 0)) + 1000
			if paint_ready.is_valid() and not paint_ready.call(mi, i, mat):
				var stager := paint_ready.get_object() as STAGE_IN
				if stager != null and STAGE_IN.parallel_paint_prime_enabled(stager):
					_queue_parallel_paint_primes(stager, LOOK, idx, cache)
				return false   # retry this surface after the pending shader/layout is primed
			_look_at = idx
			var assign_at := Time.get_ticks_usec()
			mi.set_surface_override_material(i, mat)
			var assign_us := Time.get_ticks_usec() - assign_at
			if seen_shader_sigs is Dictionary:
				var sig := STAGE_IN._warm_material_key(mat)
				if not seen_shader_sigs.has(sig):
					seen_shader_sigs[sig] = true
					new_sig = true
			stage_us["look_assign"] = int(stage_us.get("look_assign", 0)) + assign_us
			stage_us["look_worst_assign"] = maxi(int(stage_us.get("look_worst_assign", 0)), assign_us)
			# issue 1434 (LOAD32): a repeat build of C16s_23 spent 864 ms assigning, its first build 111 ms; split the
			# assign time by a material made now or reused from an earlier hull, and by the hull being in the tree or not
			if not made: stage_us["look_assign_reused"] = int(stage_us.get("look_assign_reused", 0)) + assign_us
			if mi.is_inside_tree(): stage_us["look_assign_in_tree"] = int(stage_us.get("look_assign_in_tree", 0)) + assign_us
			stage_us["look_counts"] = int(stage_us.get("look_counts", 0)) + 1   # new * 1000 + surfaces
	# issue 1204: a hull already in the scene gets its rim and fog guard from the shared watcher this frame (a mesh
	# just added is queued once already; touch does not queue it twice)
	var t3 := Time.get_ticks_usec()
	if is_inside_tree():
		load("res://render/mesh_watch.gd").touch(self)
	stage_us["look_touch"] = Time.get_ticks_usec() - t3
	_look_at = 0
	return true


# Issue 4355: the fitted hull and parts paint, drawn by the living hull shader (render/look_hull_surface.gd). The map keeps
# plain materials (campaign/map3d.gd dims and rims them itself) and so do strike craft. Off: main's materials, untouched,
# but for a hull in the faction's micro-materials (issue 4396), which only that shader can draw: wrap() tells them apart.
func _wrap_exteriors() -> void:
	if campaign_map or not squad_kind.is_empty():
		return
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var paint := mi.get_active_material(i)
			var worn := HULL_SURFACE.wrap(paint)
			if worn != paint:
				mi.set_surface_override_material(i, worn)
				stage_us["surface_wraps"] = int(stage_us.get("surface_wraps", 0)) + 1


# LD-12 (issue 4175): the Directorate's window panes become cells of one fixed size on the fitted hull (fx/fx_idle.gd
# split_windows). The cell meshes join the hull's own list, so damage, breaches and the death blackout treat them as hull.
func _split_windows() -> void:
	if fac != IDLE_MOTION.WINDOW_FACTION or not a4:
		return
	var to_view := hull.transform
	meshes.append_array(IDLE_MOTION.split_windows(meshes, func(mi: MeshInstance3D) -> float:
		return (to_view.basis * _rel(mi).basis).get_scale().x))


# Issue 1777 / 4108: the V2 micro-detail grain keeps one size in game units on every hull (look.gd detail_fit).
# Offline-baked hulls at canonical scale skip material duplication and override binding; non-canonical scales still fit.
func _detail_fit(k: float) -> void:
	if not ResourceLoader.exists("res://render/look.gd"):
		return
	var LOOK = load("res://render/look.gd")
	if not LOOK.ship_look_v2_enabled():
		return
	for m in meshes:
		var mi := m as MeshInstance3D
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var mat := mi.get_active_material(i)
			if mat == null:
				continue
			if LOOK.is_detail_fitted(mat, k):
				LOOK.ensure_ao_floor(mat)
				continue
			var fitted_mat: Material = LOOK.fitted(mat, k, null if stage_paint == null else stage_paint["fitted"])
			if fitted_mat != mat or mi.get_surface_override_material(i) != null:
				mi.set_surface_override_material(i, fitted_mat)


func _collect(n: Node) -> void:
	for c in n.get_children():
		if String(c.name).begins_with("fx_"):
			continue
		if c is MeshInstance3D:
			meshes.append(c)
		_collect(c)


# scale the hull so its length along x is the class length, centred, with the mirrored z (see board.gd)
func _fit() -> void:
	var box := AABB()
	var first := true
	for m in meshes:
		var mi := m as MeshInstance3D
		var xf := hull.global_transform.affine_inverse() * mi.global_transform if mi.is_inside_tree() else _rel(mi)
		var bb := xf * mi.get_aabb()
		box = bb if first else box.merge(bb)
		first = false
	# The fixed Iris replaces a projecting lance. Keep the original fitted
	# envelope so the refit does not rescale the hull and every other socket.
	if a4 and fac == "glasswrights":
		for child in hull.find_children("*", "Node3D", true, false):
			var asset := child as Node3D
			var extra: Dictionary = asset.get_meta("extras", {})
			var fit: Array = extra.get("weapon_fit_bounds", [])
			if fit.size() == 6:
				var low := Vector3(fit[0], fit[1], fit[2])
				var high := Vector3(fit[3], fit[4], fit[5])
				if low.is_finite() and high.is_finite() and (high - low).x > 0.0:
					var xf := hull.global_transform.affine_inverse() * asset.global_transform if asset.is_inside_tree() else _rel(asset)
					box = xf * AABB(low, high - low)
					break
	var k := L / maxf(box.size.x, 1e-3)
	var yaw_fix := 0.0
	if HT.AI_HULL_YAW.has(code) and not a4:
		yaw_fix = -PI / 2.0 * float(HT.AI_HULL_YAW[code])
	var c := box.get_center()
	hull.transform = Transform3D(Basis(Vector3.UP, yaw_fix).scaled(Vector3(k, k, k if a4 else -k)), Vector3.ZERO)
	hull.position = -(hull.transform.basis * c)
	_detail_fit(k)
	var variant_lift := 0.0
	if code == str(u.get("tpl", "")):
		variant_lift = float(HT.HULL_LIFT.get(HT.code_for(fac, str(u.get("cls", ""))), 0.0))
	hull_lift = float(HT.HULL_LIFT.get(code, variant_lift))
	hull.position.y += hull_lift
	hull_base = hull.position
	hull_basis = hull.transform.basis
	# beam and height for where the RCS jets sit (the long axis is x)
	var side := box.size.z if is_zero_approx(yaw_fix) else box.size.x
	half_w = clampf(side * k * 0.5, L * 0.05, L * 0.3)
	half_h = clampf(box.size.y * k * 0.5, 0.3, L * 0.2)
	# Clearance uses the full fitted box, not the clamped jet aims.
	flight_half = (Transform3D(hull_basis, Vector3.ZERO) * AABB(-box.size * 0.5, box.size)).size * 0.5


# The ship's visual centre in the board's frame, for camera targets, labels and fallback effects.
# Keep the rules root on its hex so a flown path, revive or hit reaction cannot reset the lift.
func visual_position() -> Vector3:
	return position + Vector3.UP * (hull_lift + band_y) + basis * (_guard_local_offset + _rest_s + foot_shift)


# Issue 2471: set the drawn hull's rest pose. The first one on a ship lands at once (setup, before its effects are keyed);
# later ones ease in from _step_motion.
func set_rest(yaw: float, shift: Vector3, scale := 1.0) -> void:
	rest_yaw = yaw
	rest_shift = Vector3(shift.x, 0.0, shift.z)
	rest_scale = scale
	if not _rest_seen:
		_rest_seen = true
		_rest_y = rest_yaw
		_rest_s = rest_shift
		_rest_k = rest_scale
		_apply_rest_now()


# The drawn hull's settled half extents on the board (its fitted half extents at its rest scale).
func rest_half() -> Vector3:
	return flight_half * rest_scale


# The drawn hull's settled offset from the rules root in the board frame, and its settled drawn yaw.
func rest_offset() -> Vector3:
	return Basis(Vector3.UP, cur_yaw) * (rest_shift + foot_shift)


func rest_position() -> Vector3:
	return position + Vector3.UP * (hull_lift + band_y) + rest_offset()


func rest_heading() -> float:
	return cur_yaw + rest_yaw


# Issue 4312: a ship at rest asks for the same pose every frame, so the last one is kept with the five values it came from.
var _rest_pose := Transform3D.IDENTITY
var _rest_pose_y := NAN
var _rest_pose_k := 1.0
var _rest_pose_c := 0.0
var _rest_pose_s := Vector3.ZERO


func _rest_xf() -> Transform3D:
	var shift := _rest_s + foot_shift   # R497: foot_shift puts a two-hex hull half a hex ahead of its stern
	var centre := hull_lift + band_y
	if _rest_y != _rest_pose_y or _rest_k != _rest_pose_k or centre != _rest_pose_c or shift != _rest_pose_s:
		_rest_pose_y = _rest_y
		_rest_pose_k = _rest_k
		_rest_pose_c = centre
		_rest_pose_s = shift
		_rest_pose = rest_xf(_rest_y, shift, _rest_k, centre)
	return _rest_pose


# Issue 2471: the drawn rest pose as a transform in the hull pivot's frame: a turn about the hull's own centre (on the
# up axis at centre_y, its lift plus band), a slide, and a scale about that centre, so a hull drawn smaller keeps its
# solved height (band and lift never scale). The ghost uses the same transform.
static func rest_xf(yaw: float, shift: Vector3, scale: float, centre_y: float) -> Transform3D:
	return Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3.ONE * scale),
		shift + Vector3.UP * centre_y * (1.0 - scale))


# The debris collider is a sibling of the hull. Keep its hull-local offset through
# every live pose, including the idle roll, heave and breathing scale.
func follow_rest(n: Node3D) -> void:
	if n == null or hull == null or n.get_parent() != hull_pivot:
		return
	_rest_followers.append([n, hull.transform.affine_inverse() * n.transform])


func _sync_rest_followers() -> void:
	if _rest_followers.is_empty():
		return
	var xf := hull.transform
	for i in range(_rest_followers.size() - 1, -1, -1):
		var f: Array = _rest_followers[i]
		if not is_instance_valid(f[0]) or (f[0] as Node).get_parent() != hull_pivot:
			_rest_followers.remove_at(i)
			continue
		(f[0] as Node3D).transform = xf * (f[1] as Transform3D)


func _ease_rest(dt: float) -> void:
	if busy() and glide:
		var r := _gl_rest_at(_gl_base_time(gl_p))
		_rest_y = float(r[0])
		_rest_s = r[1]
		_rest_k = float(r[2])
		return
	if path_dur <= 0.0 and _rest_y == rest_yaw and _rest_k == rest_scale and _rest_s == rest_shift:
		return   # already there
	var ty := 0.0 if busy() else rest_yaw
	var ts := Vector3.ZERO if busy() else rest_shift
	var tk := 1.0 if busy() else rest_scale
	var k := 1.0 - exp(-dt * REST_EASE) if not calm else 1.0
	_rest_y = lerpf(_rest_y, ty, k) if absf(_rest_y - ty) > 0.0005 else ty
	_rest_s = _rest_s.lerp(ts, k) if _rest_s.distance_to(ts) > 0.0005 else ts
	_rest_k = lerpf(_rest_k, tk, k) if absf(_rest_k - tk) > 0.0005 else tk


func _apply_rest_now() -> void:
	if hull == null or not squad_kind.is_empty():
		return
	hull.transform = _rest_xf() * Transform3D(hull_basis, hull_base)
	_sync_rest_followers()


func hold_wing_orbit(until: float) -> void:
	_guard_attack_until = maxf(_guard_attack_until, until)


func hide_wing_craft(from_t: float, until_t: float, now_t := INF, new_volley := true) -> int:
	if squad_kind.is_empty() or not is_instance_valid(hull) or dead or fleeing > 0.0: return 0
	var t := now_t if is_finite(now_t) else (float(fx_clock.now) if is_instance_valid(fx_clock) else -INF)
	if is_finite(t) and _wing_away.y > -INF * 0.5 and t >= _wing_away.y: restore_wing_craft()
	if new_volley: _wing_gen += 1; if _wing_craft_hidden and _wing_landed > 0: _set_wing_craft_hidden(true, true)
	_wing_away = Vector2(from_t, until_t) if new_volley else Vector2(minf(_wing_away.x, from_t), maxf(_wing_away.y, until_t))
	hold_wing_orbit(until_t); if is_finite(t): _sync_wing_craft_visibility(t)
	return _wing_gen
func wing_slot_world(slot: int, dt_ahead := 0.0) -> Vector3:
	if squad_kind.is_empty() or not is_instance_valid(hull): return visual_position()
	var lp: Vector3 = hull.slot_home_local(slot, dt_ahead) if hull.has_method("slot_home_local") else Vector3.ZERO
	return hull.to_global(lp) if hull.is_inside_tree() else visual_position() + lp
func land_wing_craft(slot: int, world_xf: Transform3D, gen := -1) -> void:
	if not _wing_craft_hidden or (gen > 0 and gen != _wing_gen) or squad_kind.is_empty() or not is_instance_valid(hull) or dead or fleeing > 0.0 or slot < 0 or slot >= hull.craft.size(): return
	var n := hull.craft[slot] as Node3D
	if not is_instance_valid(n) or n.visible: return
	n.visible = true; _wing_landed += 1; hull.active = not dead and visible
	if slot < hull.trails.size() and is_instance_valid(hull.trails[slot].get("node", null)): (hull.trails[slot]["node"] as Node3D).visible = true
	if hull.has_method("begin_reform"): hull.begin_reform(slot, world_xf, 0.45)
func restore_wing_craft() -> void:
	_wing_away = Vector2(INF, -INF); _wing_landed = 0; _wing_gen += 1; _set_wing_craft_hidden(false)
	if (dead or fleeing > 0.0) and is_instance_valid(hull) and hull.has_method("clear_reform"): hull.clear_reform()

func _set_wing_craft_hidden(hidden: bool, force := false) -> void:
	if (not force and _wing_craft_hidden == hidden) or squad_kind.is_empty() or not is_instance_valid(hull): return
	_wing_craft_hidden = hidden
	if hidden: _wing_landed = 0; if hull.has_method("clear_reform"): hull.clear_reform()
	for c in hull.craft:
		if is_instance_valid(c): (c as Node3D).visible = not hidden
	if hidden and hull.has_method("clear_trails"): hull.clear_trails()
	for tr in hull.trails:
		if is_instance_valid(tr.get("node", null)): (tr["node"] as Node3D).visible = not hidden
	hull.active = not dead and visible and not hidden

func _sync_wing_craft_visibility(now_t: float) -> void:
	if squad_kind.is_empty() or not is_instance_valid(hull): return
	if dead or fleeing > 0.0 or (_wing_away.y > -INF * 0.5 and now_t >= _wing_away.y):
		restore_wing_craft()
	elif _wing_away.y > -INF * 0.5 and now_t >= _wing_away.x:
		_set_wing_craft_hidden(true)


# Issue 2499: the footprint centre at rest, or at the end of the current glide, in world space. A brisk or segment move
# has no solved end here and returns INF, so nothing guards across it.
func _settled_footprint() -> Vector3:
	if not busy():
		return footprint_position()
	if not glide:
		return Vector3.INF
	var par := get_parent_node_3d()
	var pose := _gl_pose(1.0)
	var at: Vector3 = pose[0] + Basis(Vector3.UP, float(pose[1])) * foot_shift
	return par.global_transform * at if par != null else at


func footprint_position() -> Vector3:
	return to_global(foot_shift)


# Issue 2499: the wing's hex sits next to its carrier's, both where the views are now and on the hexes they settle on (the
# playback hexes), so a carrier flying past a wing, leaving for a hex further away, or still flying in from afar (Artoo on
# PR 2502) never pulls the wing into an orbit; the orbit blends in once the carrier has arrived.
func guarding_carrier() -> bool:
	if not is_instance_valid(guard_carrier):
		return false
	var mine := _settled_footprint()
	var theirs: Vector3 = guard_carrier._settled_footprint()
	if mine == Vector3.INF or theirs == Vector3.INF:
		return false
	var now: Vector3 = guard_carrier.footprint_position() - global_position
	# A wing one hex past the bow is exactly 1.5 hexes from the carrier midpoint.
	var reach := GUARD_REACH + 0.01
	return Vector2(theirs.x - mine.x, theirs.z - mine.z).length() <= reach and Vector2(now.x, now.z).length() <= reach


func _step_guard_orbit(dt: float) -> void:
	var carrier_ok := is_instance_valid(guard_carrier) and not bool(guard_carrier.get("dead")) and guard_carrier.visible
	var has_carrier := carrier_ok and guarding_carrier()
	var flying := busy() or fleeing > 0.0
	if calm or dead or not is_instance_valid(fx_clock):
		_guard_mix = 0.0
		_guard_world_offset = Vector3.ZERO
	elif carrier_ok and not has_carrier and not flying:
		# issue 2499 (Codex sol review, PR 2502): the carrier is no longer next to this wing's hex, so the wing is drawn
		# on its own hex from this frame, where it is clicked and shot (no blend that leaves it beside the old carrier)
		_guard_mix = 0.0
		_guard_world_offset = Vector3.ZERO
	elif has_carrier and not flying and float(fx_clock.now) < _guard_attack_until:
		pass   # let the dive leave the last drawn pose without also circling the carrier
	elif has_carrier and not guard_has_target and not flying and _guard_mix <= 0.0 and guard_carrier.busy():
		pass   # issue 2499 (Codex sol round 2): a new orbit starts only once the carrier has arrived; until then, its own hex
	elif has_carrier and not guard_has_target and not flying:
		_guard_mix = move_toward(_guard_mix, 1.0, dt * 1.6)
		var angle := _guard_phase + float(fx_clock.now) * TAU / GUARD_ORBIT_PERIOD
		var radius := float(guard_carrier.L) * 0.55 + GUARD_ORBIT_CLEARANCE
		var center: Vector3 = guard_carrier.footprint_position() - global_position
		center.y = 0.0
		_guard_world_offset = (center + Vector3(cos(angle), 0.0, sin(angle)) * radius) * smoothstep(0.0, 1.0, _guard_mix)
	else:
		var mix_next := move_toward(_guard_mix, 0.0, dt * 2.5)
		if _guard_mix > 0.0:
			_guard_world_offset *= smoothstep(0.0, 1.0, mix_next) / smoothstep(0.0, 1.0, _guard_mix)
		_guard_mix = mix_next
	_guard_local_offset = global_basis.inverse() * _guard_world_offset


# ---------------------------------------------------------------- issue 1582: altitude band and drop-line
# The battle lifts or lowers the drawn hull for clearance and wing patrol. The root, the ring and the
# footprint marker stay on the rules hex at the plane; a faint drop-line runs from the hull's centre to a small anchor dot
# on the plane, so the hex a hull belongs to stays readable at camera 170. A look only: nothing here reaches the rules.
var band_y := 0.0
var drop: MeshInstance3D
var drop_dot: MeshInstance3D
var drop_hot := 0.0           # 0 resting, 1 hovered or selected (eased)
var drop_hot_target := 0.0
var _drop_sel := false
var _drop_hover := false
const DROP_MIN := 0.9         # a hull closer to the plane than this draws no line (capitals on the plane)
const DROP_A := [0.43, 1.0]   # the line's strength at rest and when hovered or selected, times its line style role's
const DROP_QW := 3.0          # the quad the line is drawn on (world units); the line inside it takes the shared width


# issue 1582: Sunward radiators pulse while the drive burns; other factions hold steady (1.0)
func drive_swell() -> float:
	var dp := float(tp.get("drive_pulse", 0.0))
	if dp <= 0.0 or calm or thrust < 0.3:
		return 1.0
	return 1.0 + dp * sin(_bob_time * 5.5 + bob_seed)


func set_band(y: float) -> void:
	var dy := y - band_y
	band_y = y
	hull_base.y += dy
	if is_instance_valid(hull):
		hull.position.y += dy
		_sync_rest_followers()
	if absf(band_y) >= DROP_MIN and drop == null:   # wings too: they sit highest (Fable, PR 1874 item 2)
		_make_drop()
	_drop_step(0.0)


# Issue 2466: build the real drop-line and anchor-dot meshes before warm-up so their
# shaders warm in ship_warm instead of on the first post-attach altitude band frame.
func prepare_drop() -> void:
	if drop == null:
		_make_drop()
	_draw_drop()


# Drop temporary off-tree warm-up nodes on a capital that prefers y = 0 so an unlifted
# capital still enters the scene with drop == null while keeping the warmed shaders cached.
func release_drop() -> void:
	if drop != null:
		if drop.is_inside_tree():
			drop.queue_free()
		else:
			drop.free()
		drop = null
	if drop_dot != null:
		if drop_dot.is_inside_tree():
			drop_dot.queue_free()
		else:
			drop_dot.free()
		drop_dot = null


func set_hot(on: bool) -> void:
	_drop_hover = on
	drop_hot_target = 1.0 if (_drop_hover or _drop_sel) else 0.0




func _make_drop() -> void:
	# the line takes the one line style (render/line_style.gd, R362): its role colour, core width and pixel floor
	var lm := LINE_STYLE.quad_material()
	lm.set_shader_parameter("qw", DROP_QW)
	lm.set_shader_parameter("max_px", LINE_STYLE.DROP_MAX_PX)   # issue 2464: the pixel ceiling holds after hover too
	lm.set_shader_parameter("col", _drop_col(DROP_A[0]))
	drop = MeshInstance3D.new()
	drop.name = "fx_drop"   # fx_* keeps G4's mesh walk off it
	var q := QuadMesh.new()
	q.size = Vector2(DROP_QW, 1.0)
	drop.mesh = q
	drop.material_override = lm
	drop.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(drop)
	drop_dot = MeshInstance3D.new()
	drop_dot.name = "fx_drop_dot"
	# issue 2464 (RC9): the dot is the line style's anchor dot (DOT_R, held to DOT_MAX_PX on screen, hover included)
	drop_dot.mesh = LINE_STYLE.dot_mesh()
	drop_dot.material_override = LINE_STYLE.dot_material(_drop_col(DROP_A[0]))
	drop_dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(drop_dot)


func _drop_col(a: float) -> Color:
	# your ships' line is the footprint's mint, the enemy's the footprint's violet, so the line reads as the marker's;
	# the colours are line style roles (render/line_style.gd)
	var base: Color = LINE_STYLE.col("drop_ally" if marker_friend == 1 else "drop_enemy" if marker_friend == 0 else "drop_neutral")
	return Color(base, base.a * a * _cut_overlay_alpha)


# Keep the line on the hull as it moves: the hull's centre now (band, bob, a ram trim, a climb over a rock) down or
# up to the plane under the rules root. Billboards about the vertical so it is the same width from any orbit.
func _drop_step(dt: float) -> void:
	if drop == null:
		return
	if drop_hot == 0.0 and drop_hot_target == 0.0 and not drop.visible and not drop_dot.visible and not LINE_STYLE.always_drop:
		return   # at rest and already hidden
	drop_hot = move_toward(drop_hot, drop_hot_target, dt * 5.0) if dt > 0.0 else drop_hot_target
	_draw_drop()


func _draw_drop() -> void:
	if drop == null:
		return
	var on := not dead and visible and not wreck and _cut_overlay_alpha > 0.001
	var top := hull_pivot.transform * hull.position if is_instance_valid(hull_pivot) and is_instance_valid(hull) else Vector3(0, band_y, 0)
	top.x = _guard_local_offset.x
	top.z = _guard_local_offset.z
	var plane := -position.y + 0.05   # the battle plane in this node's frame (a move over a rock lifts the root)
	var h := top.y - plane
	# issue 3067 (R554, RULEBOOK 7.10): hidden at rest, eased in only while hovered, selected or planning (render/line_style.gd)
	var shown := LINE_STYLE.drop_k(drop_hot)
	drop.visible = on and absf(h) >= DROP_MIN * 0.5 and shown > 0.0
	drop_dot.visible = drop.visible
	if not drop.visible:
		return
	var col := _drop_col(lerpf(DROP_A[0], DROP_A[1], drop_hot) * fade * shown)
	var lm := drop.material_override as ShaderMaterial
	lm.set_shader_parameter("col", col)
	lm.set_shader_parameter("wide", 1.0 + drop_hot * 0.6)
	var dm := drop_dot.material_override as ShaderMaterial
	dm.set_shader_parameter("col", col)
	dm.set_shader_parameter("grow", 1.0 + drop_hot * 0.5)
	# the root yaws with the ship; undo it so the quad's face can turn to the camera about the vertical
	var cam := get_viewport().get_camera_3d() if is_inside_tree() else null
	var yaw := 0.0
	if cam != null:
		var to_cam := cam.global_position - global_position
		yaw = atan2(to_cam.x, to_cam.z) - rotation.y
	# the quad's own height axis stretches (not the parent's x), so it never shears with heading (Fable, PR 1874 item 10)
	if _guard_local_offset.is_zero_approx():
		drop.transform = Transform3D(Basis(Vector3.UP, yaw) * Basis.from_scale(Vector3(1.0, absf(h), 1.0)), Vector3(foot_shift.x, plane + h * 0.5, 0))   # R497: under the footprint centre
	else:
		var foot := Vector3(0, plane, 0)
		var along := top - foot
		var eye := to_local(cam.global_position) - (foot + along * 0.5) if cam != null else Vector3.FORWARD
		var side := along.cross(eye).normalized()
		if side.is_zero_approx():
			side = along.cross(Vector3.RIGHT).normalized()
		var face := side.cross(along).normalized()
		drop.transform = Transform3D(Basis(side, along, face), foot + along * 0.5)
	drop_dot.transform = Transform3D(Basis.IDENTITY, Vector3(foot_shift.x if _guard_local_offset.is_zero_approx() else 0.0, plane, 0))   # R497: under a two-hex ship's footprint centre


# the anchor dot's colour and strength now (for the checks)
func drop_dot_color() -> Color:
	return LINE_STYLE.mark_col(drop_dot.material_override) if drop_dot != null else Color(0, 0, 0, 0)


func _rel(n: Node3D) -> Transform3D:
	var xf := n.transform
	var p := n.get_parent()
	while p != null and p != hull:
		if p is Node3D:
			xf = (p as Node3D).transform * xf
		p = p.get_parent()
	return xf


const PILOT_GLOW := 0.3  # fallback sprites at rest, like G4's pilot glow
var nozzle_glows: Array = []
static var _sunward_throat_tex: Texture2D = null


static func nozzle_float(extras: Dictionary, nozzle: Node3D, key: String, fallback: float) -> float:
	var raw: Variant = extras.get(key)
	if raw is float or raw is int:
		var fv := float(raw)
		if is_finite(fv) and absf(fv) <= 1e30:
			return fv
	raw = nozzle.get_meta(key, fallback)
	if raw is float or raw is int:
		var mv := float(raw)
		if is_finite(mv) and absf(mv) <= 1e30:
			return mv
	return fallback


# Issue 3140 (RULEBOOK 6.9a): shared RTX 5080 Cycles-baked Sunward recessed furnace-throat texture
# (tightly cropped to tile (0, 1)'s [0.22..0.78] circular coal-bed silhouette; zero img.set_pixel sprites).
static func sunward_throat_texture() -> Texture2D:
	if _sunward_throat_tex != null:
		return _sunward_throat_tex
	var atlas := load("res://fx/atlases/weapons/lw_muzzle_heat/lw_muzzle_heat_color.png") as Texture2D
	if atlas == null:
		return null
	var tw := float(atlas.get_width()) * 0.25
	var th := float(atlas.get_height()) * 0.25
	var region := AtlasTexture.new()
	region.atlas = atlas
	region.region = Rect2(tw * 0.22, th + th * 0.22, tw * 0.56, th * 0.56)
	_sunward_throat_tex = region
	return _sunward_throat_tex


func _build_sunward_nozzle_glows() -> void:
	_build_nozzle_glows()


func _build_nozzle_glows() -> void:
	for raw_g in nozzle_glows:
		if is_instance_valid(raw_g):
			(raw_g as Node).queue_free()
	nozzle_glows.clear()
	if not is_instance_valid(hull) or not is_instance_valid(hull_pivot):
		return
	var tex := sunward_throat_texture()
	if tex == null or tex.get_width() <= 0:
		return
	var tpal := THRUST.throat_palette(fac)
	var default_shape := str(tpal.get("shape", "circle"))
	var parked_col: Color = tpal["parked_col"]
	var nozzles := hull.find_children("hp_eng*", "Node3D", true, false)
	for node in nozzles:
		var nozzle := node as Node3D
		if nozzle == null or String(nozzle.name).begins_with("fx_"):
			continue
		var xf_pivot: Transform3D = hull.transform * _rel(nozzle)
		if not xf_pivot.is_finite():
			continue
		var k: float = (-xf_pivot.basis.z).length()
		if not is_finite(k) or k <= 1e-6:
			continue
		var scale_k: float = k
		var extras_raw: Variant = nozzle.get_meta("extras", {})
		var extras: Dictionary = extras_raw as Dictionary if extras_raw is Dictionary else {}
		var radius: float = nozzle_float(extras, nozzle, "radius", 0.0) * k
		if not is_finite(radius) or radius < 0.0:
			radius = 0.0
		var raw_shape: Variant = extras.get("shape")
		if not (raw_shape is String or raw_shape is StringName):
			raw_shape = nozzle.get_meta("shape", "")
		var shape := String(raw_shape).strip_edges().to_lower() if (raw_shape is String or raw_shape is StringName) else ""
		if not ATTACH.VALID_NOZZLE_SHAPES.has(shape):
			shape = default_shape
		var nz_w: float = nozzle_float(extras, nozzle, "width", 0.0) * k
		var nz_h: float = nozzle_float(extras, nozzle, "height", 0.0) * k
		var inner_r: float = nozzle_float(extras, nozzle, "inner_r", 0.0) * k
		if not is_finite(inner_r) or inner_r <= 0.0:
			inner_r = (minf(nz_w, nz_h) * 0.45 if (shape == "rect" and nz_w > 0.0 and nz_h > 0.0) else radius * 0.50)
		var recess: float = nozzle_float(extras, nozzle, "recess", -1.0) * k
		if not is_finite(recess) or recess < 0.0:
			recess = radius * (0.25 if (shape == "optic" or shape == "vent") else 0.44)
		var diameter: float = clampf(inner_r * 1.9, L * 0.016, maxf(L * 0.016, minf(radius * 1.48, L * 0.062) if radius > 0.0 else L * 0.036))
		var inset_k: float = 0.35 if (shape == "optic" or shape == "vent") else 0.40
		var inset: float = minf(recess * inset_k, L * 0.012) if radius > 0.0 else 0.0
		var px_size: float = (diameter / scale_k) / float(tex.get_width())
		var local_pos := Vector3(0.0, 0.0, inset / scale_k)
		if not is_finite(px_size) or px_size <= 0.0 or not local_pos.is_finite():
			continue
		if nozzle.is_inside_tree() and not (nozzle.global_transform * local_pos).is_finite():
			continue
		var glow := Sprite3D.new()
		# Only the unshaded billboard. The authored bell and surrounding armour still cast.
		glow.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		glow.name = "fx_nozzle_throat_" + str(nozzle.name)
		glow.texture = tex
		glow.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		glow.shaded = false
		glow.transparent = true
		glow.no_depth_test = false
		glow.render_priority = 0
		# Parent directly under hp_eng* so the throat inherits hull bob, rest_xf and _guard_local_offset with zero drift;
		# compensate pixel_size and local +Z recess for the nozzle's inherited hull scale k (local -Z points out of the bell).
		glow.pixel_size = px_size
		glow.set_meta("base_pixel_size", glow.pixel_size)
		glow.set_meta("throat_shape", shape)
		glow.modulate = parked_col
		glow.position = local_pos
		nozzle.add_child(glow)
		nozzle_glows.append(glow)


func _engines() -> void:
	var col: Color = FLOOK.engine(fac)
	var n := 2 if L < 20.0 else 3
	for i in n:
		var s := Sprite3D.new()
		s.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		s.texture = _glow_tex()
		s.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		s.modulate = Color(col.r * 2.2, col.g * 2.2, col.b * 2.2, 1.0)
		s.shaded = false
		s.transparent = true
		s.no_depth_test = false
		s.render_priority = 1
		var zoff := (float(i) - (n - 1) * 0.5) * L * 0.09
		s.position = Vector3(-L * 0.52, hull_lift, zoff) + foot_shift
		hull_pivot.add_child(s)
		engines.append(s)
	_build_sunward_nozzle_glows()
	set_fallback_drive(0.0)


# The campaign token flies as a parent formation and feeds its burn here directly.
func set_fallback_drive(burn: float) -> void:
	_drive_drawn = not fx_engines
	var b := clampf(burn, 0.0, 1.0)
	var level := lerpf(PILOT_GLOW, 1.0, b)
	# Issue 3140: hulls with authored hp_eng* bells hide detached floating fallback stern dots and instead light the
	# faction-matched recessed throat glows seated inside the real bells; legacy/box meshes without hp_eng keep PILOT_GLOW.
	var parked_sunward := fac == "sunward" and b <= 0.01
	var has_authored_bells := not nozzle_glows.is_empty()
	for e: Sprite3D in engines:
		var hide_dot := fx_engines or dead or parked_sunward or has_authored_bells
		e.visible = not hide_dot
		e.pixel_size = L * 0.0014 * level
		e.modulate.a = 0.0 if (parked_sunward or has_authored_bells) else level
	var tpal := THRUST.throat_palette(fac)
	var parked_col: Color = tpal["parked_col"]
	var burn_col: Color = tpal["burn_col"]
	for raw_g in nozzle_glows:
		if not is_instance_valid(raw_g):
			continue
		var g := raw_g as Sprite3D
		if g == null:
			continue
		g.visible = not fx_engines and not dead
		var base_px := float(g.get_meta("base_pixel_size", g.pixel_size))
		g.pixel_size = base_px * lerpf(1.0, 1.24, b)
		g.modulate = parked_col.lerp(burn_col, b)


static var _gt: Texture2D = null


static func _glow_tex() -> Texture2D:
	if _gt != null:
		return _gt
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y in 64:
		for x in 64:
			var d := Vector2(x - 31.5, y - 31.5).length() / 31.5
			var a := clampf(exp(-d * d * 5.0) + exp(-d * d * 30.0), 0.0, 1.0)
			img.set_pixel(x, y, Color(1, 1, 1, a))
	_gt = ImageTexture.create_from_image(img)
	return _gt


func _highlight_inner_radius() -> float:
	# Map3D includes the hidden ring mesh in each stop's projected bounds.
	# Fit single-cell battle selections without resizing campaign stops.
	return 8.6 if not campaign_map and foot_shift.x == 0.0 else maxf(8.6, L * 0.56)


func _footprint_radius() -> float:
	return maxf(7.4, L * 0.5)


const TWO_HEX_MARK_R := 7.15
const TWO_HEX_HIGHLIGHT_R := 7.4


func _ring() -> void:
	SILHOUETTE.warm_shaders()
	ring = MeshInstance3D.new()
	ring.name = "fx_ring"  # fx_* names keep G4's mesh walk (fx_ship._find_meshes, A4 ships) off the footprint and marker
	# issue 2464 (RC9): a flat band under the shared marker law (render/line_style.gd), not its own torus
	ring.mesh = _two_hex_marker(true, TWO_HEX_HIGHLIGHT_R) if foot_shift.x > 0.0 else LINE_STYLE.mark_ring(_highlight_inner_radius() + 0.3)
	ring.material_override = LINE_STYLE.mark_material(EMBER)
	ring.position = Vector3(foot_shift.x, hull_lift - 0.3, 0.0)   # R497: centred on a two-hex ship's whole footprint
	ring.visible = false
	ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ring)


# the footprint under every ship (B1 markers): a mint ring under yours, a broken violet hex under the enemy's
const CRITICAL_HULL_COL := Color("#f0eade")
static var _critical_hull_mesh_cache: ArrayMesh = null
var marker: MeshInstance3D
var critical_mark: MeshInstance3D
var marker_friend := -1
var _critical_hull := false
var _cut_overlay_alpha := 1.0
var _board_mark_alpha := 1.0
var _board_mark_death_at := -1.0
var _ring_col := EMBER
var _silhouette: SILHOUETTE = null
var _targeted := false
var _target_col: Color = LINE_STYLE.ROLE["target"]


static func _critical_hull_mesh() -> ArrayMesh:
	if _critical_hull_mesh_cache != null:
		return _critical_hull_mesh_cache
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var uv := Vector2(0.5, 0.0)
	# Two short solid ivory bars with staggered, torn inner ends and a dark gap, centered on the local mark origin.
	var l := [Vector3(-1.55, 0.0, -0.82), Vector3(-0.10, 0.0, -0.82), Vector3(-0.36, 0.0, -0.12), Vector3(-0.18, 0.0, 0.58), Vector3(-1.55, 0.0, 0.58)]
	var r := [Vector3(0.24, 0.0, -0.58), Vector3(1.55, 0.0, -0.58), Vector3(1.55, 0.0, 0.82), Vector3(0.10, 0.0, 0.82), Vector3(0.36, 0.0, 0.12)]
	for v in [l[0], l[1], l[2], l[0], l[2], l[4], l[2], l[3], l[4], r[0], r[1], r[4], r[1], r[2], r[4], r[2], r[3], r[4]]:
		st.set_uv(uv)
		st.add_vertex(v)
	_critical_hull_mesh_cache = st.commit()
	return _critical_hull_mesh_cache


static func _ray_hits_box(ray_from: Vector3, ray_to: Vector3, box_center: Vector3, box_basis: Basis, box_half: Vector3) -> bool:
	var inv := box_basis.transposed()
	var o := inv * (ray_from - box_center)
	var d := inv * (ray_to - box_center) - o
	var tmin := 0.0
	var tmax := 0.999
	for i in 3:
		if absf(d[i]) < 1e-6:
			if o[i] < -box_half[i] or o[i] > box_half[i]: return false
		else:
			var t1 := (-box_half[i] - o[i]) / d[i]
			var t2 := (box_half[i] - o[i]) / d[i]
			tmin = maxf(tmin, minf(t1, t2))
			tmax = minf(tmax, maxf(t1, t2))
			if tmin > tmax: return false
	return tmin <= tmax and tmax >= 0.0 and tmin < 0.999


const _CRIT_CORNERS: Array[Vector2] = [
	Vector2(-1.55, -0.82), Vector2(-0.10, -0.82), Vector2(-1.55, 0.58), Vector2(-0.18, 0.58),
	Vector2(0.24, -0.58), Vector2(1.55, -0.58), Vector2(0.10, 0.82), Vector2(1.55, 0.82),
]


static func _critical_box_occludes(cam_pos: Vector3, base_world: Vector3, rx: Vector3, rz: Vector3,
		box_center: Vector3, box_basis: Basis, box_half: Vector3) -> bool:
	for c in _CRIT_CORNERS:
		if _ray_hits_box(cam_pos, base_world + rx * c.x + rz * c.y, box_center, box_basis, box_half):
			return true
	return false


func _ensure_critical_mark() -> void:
	if critical_mark != null:
		return
	critical_mark = MeshInstance3D.new()
	critical_mark.name = "fx_critical_mark"
	critical_mark.mesh = _critical_hull_mesh()
	var mat := LINE_STYLE.mark_material(CRITICAL_HULL_COL)
	_color_critical_mark(mat)
	critical_mark.material_override = mat
	critical_mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	critical_mark.visible = false
	add_child(critical_mark)


func _sync_critical_mark_pose() -> void:
	if critical_mark == null:
		return
	var in_tree := is_inside_tree()
	var vp := get_viewport() if in_tree else null
	var cam := vp.get_camera_3d() if vp != null else null
	var cam_ok := cam != null and is_instance_valid(cam) and cam.is_inside_tree()
	var rx := Vector3.RIGHT
	if cam_ok:
		var cx := Vector3(cam.global_basis.x.x, 0.0, cam.global_basis.x.z)
		if cx.length_squared() > 1e-6:
			rx = cx.normalized()
	var rz := Vector3(-rx.z, 0.0, rx.x)
	var parent_b := global_basis if in_tree else Basis(Vector3.UP, rotation.y)
	var u := Vector3(parent_b.x.x, 0.0, parent_b.x.z)
	u = u.normalized() if u.length_squared() > 1e-6 else Vector3.RIGHT
	# Smooth near-edge shift relative to the true footprint center (foot_shift), clear of angled hulls and Fold/Cover.
	var s2 := -2.0 * u.dot(rx) * u.dot(rz)
	var a2 := minf(absf(s2) / 0.8660254, 1.0)
	var ox: float
	var oz: float
	if foot_shift.x > 0.0:
		ox = s2 * 2.85
		oz = 6.00
	elif s2 >= 0.0:
		ox = s2 * 2.83
		oz = 5.72 - a2 * 0.97
	else:
		ox = s2 * 3.12
		oz = 5.72 - a2 * 1.18
	var foot_local := Vector3(foot_shift.x, hull_lift - 0.25, 0.0)
	var foot_world := to_global(foot_local) if in_tree else position + parent_b * foot_local
	var base_world := foot_world + rx * ox + rz * oz
	var mark_pos := base_world
	var mark_scale := 1.0
	var box_half := rest_half()
	if box_half.x > 0.01 and box_half.y > 0.01 and box_half.z > 0.01:
		var cam_pos := cam.global_position if cam_ok else base_world + Vector3(0.0, cos(0.98), sin(0.98)) * 170.0
		var box_local := foot_shift + _rest_s
		var box_center := (to_global(box_local) if in_tree else position + parent_b * box_local) + Vector3.UP * (hull_lift + band_y)
		var box_basis := Basis(Vector3.UP, (global_rotation.y if in_tree else rotation.y) + _rest_y)
		if _critical_box_occludes(cam_pos, base_world, rx, rz, box_center, box_basis, box_half):
			var top_y := box_center.y + box_half.y + 0.35
			var v := cam_pos - base_world
			if v.y > 0.5 and top_y > base_world.y:
				var t := clampf((top_y - base_world.y) / v.y, 0.0, 0.45)
				mark_pos = base_world + v * t
				if not cam_ok or cam.projection == Camera3D.PROJECTION_PERSPECTIVE:
					mark_scale = 1.0 - t
	var mark_basis := Basis(rx, Vector3.UP, rz).scaled(Vector3.ONE * mark_scale)
	if critical_mark.is_inside_tree():
		critical_mark.global_transform = Transform3D(mark_basis, mark_pos)
	else:
		var pxf := global_transform if in_tree else Transform3D(parent_b, position)
		critical_mark.transform = pxf.affine_inverse() * Transform3D(mark_basis, mark_pos)


func _color_critical_mark(mat: ShaderMaterial) -> void:
	var col := CRITICAL_HULL_COL
	col.a *= _cut_overlay_alpha * _board_mark_alpha
	mat.set_shader_parameter("col", col)


func critical_mark_color() -> Color:
	return LINE_STYLE.mark_col(critical_mark.material_override) if critical_mark != null else Color(0, 0, 0, 0)


func has_critical_hull() -> bool:
	return _critical_hull


func set_critical_hull(on: bool) -> void:
	if not on and not _critical_hull:
		return
	var want := on and marker_friend != 0 and squad_kind.is_empty() and not campaign_map and not dead and not wreck and fleeing <= 0.0
	if _critical_hull == want:
		if not want and critical_mark != null:
			critical_mark.visible = false
		return
	_critical_hull = want
	if want:
		_ensure_critical_mark()
		_sync_critical_mark_pose()
		_color_critical_mark(critical_mark.material_override)
	if critical_mark != null:
		var won_mark := (marker != null and marker.visible) or (ring != null and ring.visible)
		critical_mark.visible = want and won_mark and _board_mark_alpha > 0.0


func set_marker(friend: bool) -> void:
	if not friend:
		set_critical_hull(false)
	if marker_friend == int(friend):
		return
	marker_friend = int(friend)
	if marker != null:
		marker.queue_free()
	marker = MeshInstance3D.new()
	marker.name = "fx_marker"
	# issue 2464 (RC9): the band's shape here, its width and colour from the shared marker law (render/line_style.gd)
	var r0 := _footprint_radius()
	if foot_shift.x > 0.0:   # R497: a two-hex ship's footprint covers both its hexes
		marker.mesh = _two_hex_marker(friend)
	else:
		marker.mesh = LINE_STYLE.mark_ring(r0 - 0.25, 48) if friend else LINE_STYLE.mark_broken_hex(r0 + 0.35)
		# One occupied cell, even for a battleship. Leave room for the neighbouring
		# selection at peak pulse: 7.4 + (8.6 + 0.6) * 1.07 < HT.HEX_ACROSS.
		# mark_radius reads this same transform for crossings during a move.
		var fit := 7.4 / maxf(r0, 0.1)
		marker.scale = Vector3(fit, 1.0, fit)
	var m := LINE_STYLE.mark_material(Color.WHITE)
	_color_marker(m)
	marker.material_override = m
	marker.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	marker.position = Vector3(foot_shift.x, hull_lift - 0.25, 0.0)
	add_child(marker)


# R497 (issue 2501): a two-hex ship's footprint covers its stern hex (the root) and its bow hex (one hex along +x): yours is
# a capsule around both hex centres, an enemy's the two hexes' outline with each side broken in the middle (the shared
# side left out). The same marker law as every other ship (issue 2464): band pieces, width and colour from line_style.gd.
func _two_hex_marker(friend: bool, radius := TWO_HEX_MARK_R) -> ArrayMesh:
	var half := HT.HEX_ACROSS * 0.5
	if friend:
		var pts := PackedVector3Array()
		for i in 25:   # stern half circle, then bow half circle
			var a := PI * 0.5 + PI * i / 24.0
			pts.append(Vector3(-half, 0, 0) + Vector3(cos(a), 0, sin(a)) * radius)
		for i in 25:
			var a := -PI * 0.5 + PI * i / 24.0
			pts.append(Vector3(half, 0, 0) + Vector3(cos(a), 0, sin(a)) * radius)
		return LINE_STYLE.mark_closed_band(pts)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var r0 := _footprint_radius_one() + 0.35
	for hex in [[Vector3(-half, 0, 0), 5], [Vector3(half, 0, 0), 2]]:
		for i in 6:
			if i == int(hex[1]):
				continue
			var a: Vector3 = hex[0] + Vector3(cos(deg_to_rad(60.0 * i + 30.0)), 0, sin(deg_to_rad(60.0 * i + 30.0))) * r0
			var b: Vector3 = hex[0] + Vector3(cos(deg_to_rad(60.0 * (i + 1) + 30.0)), 0, sin(deg_to_rad(60.0 * (i + 1) + 30.0))) * r0
			for seg in [[0.0, 0.38], [0.62, 1.0]]:
				LINE_STYLE.mark_band_into(st, a.lerp(b, seg[0]), a.lerp(b, seg[1]))
	return st.commit()


func _footprint_radius_one() -> float:   # one hex's footprint radius (a cruiser fills its own hex)
	return 7.4 + 1.25


func _color_marker(mat: ShaderMaterial) -> void:
	var col := LINE_STYLE.col("footprint_ally" if marker_friend == 1 else "footprint_enemy")
	col.a *= _cut_overlay_alpha * _board_mark_alpha
	mat.set_shader_parameter("col", col)


func _color_ring(mat: ShaderMaterial) -> void:
	var col := _ring_col
	col.a *= _cut_overlay_alpha * _board_mark_alpha
	mat.set_shader_parameter("col", col)


# the colour and strength the footprint and the selection ring show now (for the battle and the checks)
func marker_color() -> Color:
	return LINE_STYLE.mark_col(marker.material_override) if marker != null else Color(0, 0, 0, 0)


func ring_color() -> Color:
	return LINE_STYLE.mark_col(ring.material_override) if ring != null else Color(0, 0, 0, 0)


func set_cut_overlay_alpha(alpha: float) -> void:
	if _cut_overlay_alpha == alpha:
		return
	_cut_overlay_alpha = alpha
	if ring != null:
		_color_ring(ring.material_override)
	if marker != null:
		_color_marker(marker.material_override)
	if critical_mark != null:
		_color_critical_mark(critical_mark.material_override)
	_draw_drop()
	_sync_silhouette_state()


func start_board_mark_death_fade(now: float) -> void:
	_board_mark_death_at = now


func step_board_mark_alpha(now: float, zoom_alpha: float) -> void:
	var death_alpha := 1.0
	if dead:
		death_alpha = 0.0 if _board_mark_death_at < 0.0 else 1.0 - smoothstep(0.0, 0.40, now - _board_mark_death_at)
	var alpha := zoom_alpha * death_alpha
	if alpha != _board_mark_alpha:
		_board_mark_alpha = alpha
		if ring != null and ring.material_override is ShaderMaterial:
			_color_ring(ring.material_override)
		if marker != null:
			_color_marker(marker.material_override)
		if critical_mark != null:
			_color_critical_mark(critical_mark.material_override)
	if alpha <= 0.0:
		if ring != null:
			ring.visible = false
		if marker != null:
			marker.visible = false
		if critical_mark != null:
			critical_mark.visible = false


var wreck := false
var _live_hull_poses := {}
var _live_hull_meshes := {}


# Take the fitted, painted pose before FX can replace meshes, surface paint or turret poses.
func _remember_live_hull() -> void:
	var nodes: Array[Node] = [hull]
	while not nodes.is_empty():
		var node: Node = nodes.pop_back()
		if node is Node3D:
			_live_hull_poses[node] = node.transform
		nodes.append_array(node.get_children())
	for m: MeshInstance3D in meshes:
		var surfaces: Array[Material] = []
		for i in m.get_surface_override_material_count():
			surfaces.append(m.get_surface_override_material(i))
		_live_hull_meshes[m] = [m.mesh, m.material_override, m.material_overlay, surfaces]


# Death effects own the hull replacement. Keep its root on the board throughout.
func die(as_wreck: bool) -> void:
	dead = true
	wreck = as_wreck
	_critical_hull = false
	_targeted = false
	_clear_silhouette()
	path_dur = 0.0
	glide = false
	thrust = 0.0
	if marker != null:
		marker.visible = false
	if critical_mark != null:
		critical_mark.visible = false
	ring.visible = false
	for e in engines:
		(e as Sprite3D).visible = false
	for raw_g in nozzle_glows:
		if is_instance_valid(raw_g):
			var g := raw_g as Sprite3D
			if g != null:
				g.visible = false
	if as_wreck:
		hull.rotation.z = 0.22
		hull.rotation.x = 0.08
		for m in meshes:
			var gi := m as GeometryInstance3D
			var mat := StandardMaterial3D.new()
			mat.albedo_color = Color(0.07, 0.065, 0.06)
			mat.roughness = 0.9
			mat.metallic = 0.3
			gi.material_override = mat
	else:
		# Without FX, the battle's fallback flash replaces the hull immediately.
		visible = false


# a Deathless wreck standing up again: back to its own materials, lights and markers
func revive() -> void:
	dead = false
	_board_mark_death_at = -1.0
	wreck = false
	_critical_hull = false
	if critical_mark != null:
		critical_mark.visible = false
	visible = true
	if hull_pivot != null:
		hull_pivot.transform = Transform3D.IDENTITY
	hull.transform = Transform3D(hull_basis, hull_base)
	_sway_last = {}
	_sway_v = Vector3.ZERO
	position.y = 0.0
	for node in _live_hull_poses:
		if is_instance_valid(node):
			node.transform = _live_hull_poses[node]
	_sync_rest_followers()
	for part in meshes:
		if not is_instance_valid(part) or part.is_queued_for_deletion():
			continue
		var m: MeshInstance3D = part
		if _live_hull_meshes.has(m):
			var saved: Array = _live_hull_meshes[m]
			m.mesh = saved[0]
			m.material_override = saved[1]
			m.material_overlay = saved[2]
			for i in saved[3].size():
				m.set_surface_override_material(i, saved[3][i])
		else:
			m.material_override = null
			m.material_overlay = null
		m.transparency = 0.0
		m.visible = true
	for e in engines:
		(e as Sprite3D).visible = not fx_engines and not (fac == "sunward" and not nozzle_glows.is_empty())
	for raw_g in nozzle_glows:
		if is_instance_valid(raw_g):
			var g := raw_g as Sprite3D
			if g != null:
				g.visible = not fx_engines
	if marker != null:
		marker.visible = true


var fleeing := 0.0


func flee() -> void:
	dead = true
	_critical_hull = false
	_targeted = false
	_clear_silhouette()
	fleeing = 0.001
	if marker != null:
		marker.visible = false
	if critical_mark != null:
		critical_mark.visible = false
	ring.visible = false


func set_selected(on: bool, col := EMBER) -> void:   # the ship that is up: ember (issue 271; lime retired, R191)
	_drop_sel = on
	drop_hot_target = 1.0 if (_drop_hover or _drop_sel) else 0.0
	ring.visible = has_highlight() and not dead and _board_mark_alpha > 0.0
	_ring_col = col
	_color_ring(ring.material_override)
	ring.rotation.y = 0.0 if foot_shift.x > 0.0 else -rotation.y
	_update_silhouette()


func set_targeted(on: bool, col: Color = LINE_STYLE.ROLE["target"]) -> void:
	_targeted = on
	_target_col = col
	_update_silhouette()


func is_targeted() -> bool:
	return _targeted


func has_silhouette() -> bool:
	return _silhouette != null and _silhouette.is_attached()


func silhouette_proxy() -> SILHOUETTE:
	return _silhouette


func sync_silhouette() -> void:
	_update_silhouette()


static func warm_silhouette_shaders() -> Array[Shader]:
	return SILHOUETTE.warm_shaders()


# Build deduplicated temporary warm proxies for every distinct (vertex_format, mirrored)
# pair on this ship's exterior hull (Pass 1 writer + Pass 2 reader) and interior writer-only
# meshes so StageIn.warm_meshes() compiles all stencil pipelines under the load cover.
# Surfaces with custom vertex channels that StageIn skips are warmed via a compatible
# reduced-format stand-in triangle (vertex, normal, tangent, compress flag), and the
# uncompressed plain writer stand-in is always included for runtime fx_damage_inside meshes.
func prepare_silhouette_warm_nodes() -> Array[MeshInstance3D]:
	const REDUCED_MASK := (Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL
		| Mesh.ARRAY_FORMAT_TANGENT | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
	var out: Array[MeshInstance3D] = []
	var seen := {}
	var saw_exterior := false
	for raw in meshes:
		var is_ext := SILHOUETTE.is_exterior_mesh(raw)
		var is_int := not is_ext and SILHOUETTE.is_interior_writer_mesh(raw)
		if not is_ext and not is_int:
			continue
		var mi := raw as MeshInstance3D
		var mesh := mi.mesh
		var mirrored := STAGE_IN._is_mirrored(mi, self)
		var key_prefix := ("int:" if is_int else "ext:") + ("m:" if mirrored else "n:")
		if mesh is ArrayMesh:
			var am := mesh as ArrayMesh
			var all_supported := true
			var surf_fmts: Array[int] = []
			for si in am.get_surface_count():
				if am.surface_get_primitive_type(si) != Mesh.PRIMITIVE_TRIANGLES:
					continue
				var fmt := am.surface_get_format(si)
				surf_fmts.append(fmt)
				if not STAGE_IN._triangle_supported(fmt):
					all_supported = false
			if all_supported:
				var added_real := false
				for fmt in surf_fmts:
					var k := key_prefix + str(fmt)
					if not seen.has(k):
						seen[k] = true
						added_real = true
				if added_real:
					var warm := SILHOUETTE.make_warm_proxy(mesh, is_int)
					if mirrored:
						warm.scale = Vector3(1.0, 1.0, -1.0)
					out.append(warm)
					if not is_int:
						saw_exterior = true
			else:
				for fmt in surf_fmts:
					var eff_fmt := fmt if STAGE_IN._triangle_supported(fmt) else ((fmt & REDUCED_MASK) | Mesh.ARRAY_FORMAT_VERTEX)
					var k := key_prefix + str(eff_fmt)
					if seen.has(k):
						continue
					seen[k] = true
					var tri := STAGE_IN._triangle(eff_fmt, 0)
					if tri == null:
						continue
					var warm := SILHOUETTE.make_warm_proxy(tri, is_int)
					if mirrored:
						warm.scale = Vector3(1.0, 1.0, -1.0)
					out.append(warm)
					if not is_int:
						saw_exterior = true
		else:
			var k := key_prefix + str(mesh.get_instance_id())
			if not seen.has(k):
				seen[k] = true
				var warm := SILHOUETTE.make_warm_proxy(mesh, is_int)
				if mirrored:
					warm.scale = Vector3(1.0, 1.0, -1.0)
				out.append(warm)
				if not is_int:
					saw_exterior = true
	if not saw_exterior:
		out.append(SILHOUETTE.make_warm_proxy(null, false))
	# Always include the uncompressed plain writer stand-in so runtime fx_damage_inside
	# (always uncompressed, even when authored interior_rooms are compressed) never misses warmup.
	out.append(SILHOUETTE.make_warm_proxy(null, true))
	return out


static func release_silhouette_warm_nodes(nodes: Array) -> void:
	for raw in nodes:
		if is_instance_valid(raw) and raw is Node:
			var n := raw as Node
			if n.get_parent() != null:
				n.get_parent().remove_child(n)
			if not n.is_queued_for_deletion():
				n.free()


func _update_silhouette() -> void:
	var want := (_drop_sel or _targeted) and not dead and not wreck and fleeing <= 0.0
	if not want:
		_clear_silhouette()
		return
	var active_col: Color = _target_col if _targeted else _ring_col
	var active_fade := clampf(_cut_overlay_alpha * fade, 0.0, 1.0)
	var active_vis := visible and active_fade > 0.001
	if _silhouette == null:
		_silhouette = SILHOUETTE.new()
		_silhouette.attach(meshes, active_col, calm, active_fade, active_vis, self)
	else:
		_silhouette.set_tint(active_col)
		_silhouette.sync(meshes, active_vis, active_fade, calm, self)


func _sync_silhouette_state() -> void:
	if _silhouette == null:
		return
	if dead or wreck or fleeing > 0.0 or (not _drop_sel and not _targeted):
		_clear_silhouette()
		return
	var active_fade := clampf(_cut_overlay_alpha * fade, 0.0, 1.0)
	_silhouette.sync(meshes, visible and active_fade > 0.001, active_fade, calm, self)


func _clear_silhouette(exiting := false) -> void:
	if _silhouette != null:
		_silhouette.detach(exiting)
		_silhouette = null


func has_highlight() -> bool:
	# Keep the activation request so the ring returns when the enemy comes to rest.
	return _drop_sel and not (marker_friend == 0 and busy())


# Battle owns arbitration between neighbours. Keep the requested highlight so
# a suppressed mark comes back as soon as the ships move clear of one another.
func set_mark_visibility(footprint: bool, highlight: bool) -> void:
	var vis_alpha := _board_mark_alpha > 0.0
	marker.visible = footprint and vis_alpha
	ring.visible = highlight and vis_alpha
	if critical_mark != null:
		var show_crit := _critical_hull and not dead and not wreck and fleeing <= 0.0 and (marker.visible or ring.visible)
		if critical_mark.visible != show_crit:
			critical_mark.visible = show_crit
			if show_crit:
				_sync_critical_mark_pose()


func mark_radius(highlight: bool) -> float:
	var mark := ring if highlight else marker
	var radius := _highlight_inner_radius() + 0.6 if highlight else _footprint_radius()   # the ring band's outer edge (issue 2464)
	var basis := mark.global_basis
	return radius * maxf(basis.x.length(), basis.z.length())


# Use the rules cells for a two-hex mark's keepout, not a wide circle centred on its stern or across its beam.
func mark_cells() -> PackedVector2Array:
	var stern := global_position
	var cells := PackedVector2Array([Vector2(stern.x, stern.z)])
	if foot_shift.x > 0.0:
		var bow := to_global(foot_shift * 2.0)
		cells.append(Vector2(bow.x, bow.z))
	return cells


# One continuous burn along a path (fx3d.js animPath): position keys on a Hermite curve over the path length, facing keys
# eased between, altitude keys for climbing over rocks or diving under ships; the whole path takes dur seconds.
# keys: [{s, pos: Vector3}] and yaws: [{s, yaw}] and alts: [{s, y}], S the path length.
var path_keys: Array = []
var path_yaws: Array = []
var path_alts: Array = []
var path_S := 1.0
var path_dur := 0.0
var path_t := 0.0
var _tans: Array = []


# Movement: brisk (and strike craft): the earlier motion, eased along the whole path with the facing eased between keys
func play_path(keys: Array, yaws: Array, alts: Array, S: float, dur: float, opts := {}) -> void:
	_handoff_move_pose()
	rest_yaw = 0.0   # issue 2471: the old hex's rest pose ends with the move
	rest_shift = Vector3.ZERO
	rest_scale = 1.0
	mass = clampf(float(opts.get("mass", 0.5)), 0.0, 1.0)
	cinematic = false
	glide = false
	segs = []
	_prev_pos = position
	path_keys = keys
	path_yaws = yaws
	path_alts = alts
	path_S = maxf(S, 0.001)
	path_dur = maxf(dur, 0.05)
	path_t = 0.0
	_tans = []
	for i in keys.size():
		var a: Dictionary = keys[maxi(0, i - 1)]
		var b: Dictionary = keys[mini(keys.size() - 1, i + 1)]
		var ds := maxf(0.001, float(b.s) - float(a.s))
		var tn: Vector3 = (b.pos - a.pos) / ds
		if i == 0 or i == keys.size() - 1:
			tn = Vector3.ZERO
		_tans.append(tn)


func _pos_at(x: float) -> Vector3:
	var i := 0
	while i < path_keys.size() - 2 and x > float(path_keys[i + 1].s):
		i += 1
	var A: Dictionary = path_keys[i]
	var Bk: Dictionary = path_keys[mini(i + 1, path_keys.size() - 1)]
	var ds := maxf(0.001, float(Bk.s) - float(A.s))
	var t := clampf((x - float(A.s)) / ds, 0.0, 1.0)
	if (Bk.pos - A.pos).length() < 1e-4:
		return A.pos
	var t2 := t * t
	var t3 := t2 * t
	return (2 * t3 - 3 * t2 + 1) * A.pos + (t3 - 2 * t2 + t) * ds * _tans[i] + (-2 * t3 + 3 * t2) * Bk.pos + (t3 - t2) * ds * _tans[mini(i + 1, _tans.size() - 1)]


static func _key_at(arr: Array, x: float, field: String) -> float:
	if arr.is_empty():
		return 0.0
	var i := 0
	while i < arr.size() - 2 and x > float(arr[i + 1].s):
		i += 1
	var A: Dictionary = arr[i]
	var Bk: Dictionary = arr[mini(i + 1, arr.size() - 1)]
	if Bk == A:
		return float(A[field])
	var t := clampf((x - float(A.s)) / maxf(0.001, float(Bk.s) - float(A.s)), 0.0, 1.0)
	var e := t * t * (3.0 - 2.0 * t)
	return float(A[field]) + (float(Bk[field]) - float(A[field])) * e


# burning: the move itself. The battle waits on this.
func burning() -> bool:
	return path_dur > 0.0


# busy: G2 is steering this node (a move under way) and writes its position and yaw itself. G4's hit reactions read
# this (fx_ship._react_step) and add their yaw kick and drift only while it is false.
func busy() -> bool:
	return path_dur > 0.0


# ---------------------------------------------------------------- spaceship motion (R50 round 2, "Movement: cinematic")
# Ryan, Oct 27: "The movement should be how they actually move. Thrusters for sideways, turning that makes sense."
# The rules move a ship in steps that never change its heading (ahead, sidestep, back off) and turn it in place, so a
# move plays as segments, each from rest to rest:
#   - a turn: the hull rotates about its centre on an RCS couple (bow jets one way, stern jets the other) that starts the
#     spin and a counter-couple that stops it; a heavier hull spends more of its time building and bleeding the spin;
#   - a run: the hull slides along a smooth curve through the hexes with its heading fixed.
# Every thruster follows the hull's real acceleration in its own frame: the main drive lights only while it pushes the
# ship ahead on a forward run; braking and backing off use the forward-facing retro jets at the bow; stopping a back-off
# uses small aft jets, never the main drive; sideways pushes use lateral jets in matched bow and stern pairs. No banking.
# (That is the old segments mode, now a debug flag; the default flown move is play_glide below, issue 505.)
var mass := 0.5
var cinematic := true
var thrust := 0.0             # main drive 0..1, only while it is actually pushing; the battle feeds G4's engine level
var segs: Array = []
var seg_i := 0
var seg_t := 0.0
var fx_engines := false:       # G4 draws the engines at the real nozzles: the old guessed glows stay hidden
	set(value):
		fx_engines = value
		if fx_engines:
			for raw_e in engines:
				if is_instance_valid(raw_e):
					var es := raw_e as Sprite3D
					if es != null:
						es.visible = false
			for raw_g in nozzle_glows:
				if is_instance_valid(raw_g):
					var gs := raw_g as Sprite3D
					if gs != null:
						gs.visible = false
# Synchronous ShipView loads (headless battles, reinforcements, map formations) do not
# pin their PackedScene in battle._stage_models. Keep the scene alive with its view so
# room-partitioned repeat hulls reuse the same resource, meshes, room partitions, BVH
# geometry and shield keys, and release everything automatically when the view frees.
var _map_scene: PackedScene
var campaign_map := false     # the map moves the formation and feeds the drive; ships only drift at rest
var half_w := 1.0             # half the hull's beam and height (from the fitted box), to aim the jets (issue 370)
var half_h := 0.6
var _attach_pose_inverse := Transform3D.IDENTITY
var _attach_band_y := 0.0
var attach = null:            # issue 370: the attach point service for this hull (fx/fx_hull.gd), set by fx_ship.setup
	set(value):
		attach = value
		if value != null:
			_attach_pose_inverse = _jet_hull_pose().affine_inverse()
			_attach_band_y = band_y
			_warm_ram_outline()
var _prev_pos := Vector3.ZERO
var _vel := Vector3.ZERO
var _acc := Vector3.ZERO
var _prev_yaw := 0.0
var _yaw_v := 0.0
var _yaw_a := 0.0
var _puff_cd := {}
var _idle_time := 0.0
var _bob_time := 0.0
# Issue 3157 (R474 redo): station keeping behind VS_IDLE_MOTION / rendering/effects/idle_motion (fx/fx_idle.gd sway), read
# once per ship. _sway_mix fades the sway in after a move settles and out when the next one starts; _sway_last and _sway_v
# find each turn of the drift, where a trim jet fires.
var idle_sway := IDLE_MOTION.enabled()
var _sway_mix := 0.0
var _sway_last := {}
var _sway_v := Vector3.ZERO
var _trim_cool := 0.0
var _sway_level := -1         # 1 for a capital class (no roll at rest, RULEBOOK 7.5), read on first use
var _station: Station         # issue 4312: this hull's own terms of the sway
var _drive_drawn := true      # false once the fallback glows were set while G4 draws the engines: they stay hidden


# Issue 4312: IDLE_MOTION.sway() for one hull, with its per-hull terms worked out once and only the parts a parked ship
# draws (the slide along and across, the yaw and the breath). Each term multiplies in sway()'s own order, so the numbers
# are the same ones; render/test/perf_4312_check.gd holds the two together.
class Station:
	var fac: String
	var seed_v: float
	var length: float
	var trim: float
	var off := Vector3.ZERO   # no heave: battle stations stay level (issue 4025)
	var yaw := 0.0
	var breath := 1.0
	var _w: float
	var _ph: float
	var _rough: float
	var _surge: float
	var _drift: float
	var _yaw: float
	var _ang: float
	var _breath: float

	func _init(faction: String, seed_value: float, drawn: float) -> void:
		fac = faction
		seed_v = seed_value
		length = drawn
		var m := IDLE_MOTION.sway_of(faction)
		var big := clampf((drawn - IDLE_MOTION.SIZE_SMALL) / (IDLE_MOTION.SIZE_BIG - IDLE_MOTION.SIZE_SMALL), 0.0, 1.0)
		_ang = lerpf(1.0, IDLE_MOTION.CAPITAL_K, big)
		_w = TAU / (float(m["period"]) * lerpf(1.0, IDLE_MOTION.CAPITAL_SLOW, big))
		_ph = seed_value * 1.618
		_rough = float(m["rough"])
		_surge = float(m["surge"])
		_drift = float(m["drift"])
		_yaw = float(m["yaw"])
		_breath = float(m["breath"])
		trim = float(m["trim"])

	func solve(t: float) -> void:
		var a := t * _w
		var drift := sin(a + _ph)
		var turn := sin(a * 0.47 + _ph * 2.1)
		if _rough != 0.0:
			drift += _rough * 0.35 * sin(a * 3.1 + _ph * 2.3)
			turn += _rough * 0.3 * sin(a * 1.9 + _ph)
		off = Vector3(sin(a * 0.61 + _ph * 2.9) * _surge * length, 0.0, drift * _drift * length)
		yaw = deg_to_rad(turn * _yaw * _ang)
		if _breath != 0.0:
			breath = 1.0 + _breath * sin(a * 0.9 + _ph * 0.5)


static func _drift_gain(level: bool) -> float:
	return 0.25 if level else 0.5


# Issue 3157: battle.gd adds this reach to the fitted box to cover station keeping.
func idle_reach() -> Vector3:
	if not idle_sway or not squad_kind.is_empty() or campaign_map or calm or flight_half == Vector3.ZERO:
		return Vector3.ZERO
	var cls := str(u.get("cls", ""))
	var level := cls in ALT_BAND.PLANE or cls == "Carrier"
	var reach := IDLE_MOTION.reach(fac, L, level, flight_half)
	# Keep the turn and breathing envelope, but reserve only the drift we draw.
	var sway := IDLE_MOTION.sway_of(fac)
	var unused := L * (1.0 - _drift_gain(level))
	reach.x -= float(sway["surge"]) * unused
	reach.z -= float(sway["drift"]) * (1.0 + float(sway["rough"]) * 0.35) * unused
	reach.y = flight_half.y * float(sway["breath"])
	return reach


var _jets_hp_only := false    # set only while a station-keeping trim fires: authored hp_rcs nozzles only (Neon r3)
var trim_jets := 0            # station-keeping trim jets that found an authored nozzle (the clip bench counts them)
var trim_asked := 0           # station-keeping trim jets asked for, one per distinct nozzle of a burst (placed = trim_jets)
var _trim_burst := {}         # the authored nozzles one trim burst has already fired (a pair's two aims may find one nozzle)
const RCS_PUFF_POOL_CAP := 32 # issue 5381 (G4-5 Part 2): per-ship parked RCS puff MeshInstance3D cap
var puffs: Array = []
var _rcs_puff_pool: Array = []
var _rcs_puff_seq := 0
var last_puff_rcs: Dictionary = {}
var puff_emitted_count := 0
var puff_fallback_count := 0
var _thrust_spark_sink := Callable()


# segments: [{"kind": "turn", "a0", "a1", "w"} | {"kind": "run", "pts": [Vector3 incl. height], "yaw", "w"}]; dur is the
# whole move's time (the B2 pace), shared out by weight
func play_moves(segments: Array, dur: float, opts := {}) -> void:
	_handoff_move_pose()
	rest_yaw = 0.0   # issue 2471: the old hex's rest pose ends with the move
	rest_shift = Vector3.ZERO
	rest_scale = 1.0
	mass = clampf(float(opts.get("mass", 0.5)), 0.0, 1.0)
	cinematic = true
	glide = false
	var tot := 0.0
	for sg in segments:
		tot += float(sg["w"])
	segs = []
	for sg in segments:
		var g: Dictionary = sg.duplicate()
		g["T"] = maxf(dur * float(g["w"]) / maxf(tot, 1e-4), 0.02)
		if g["kind"] == "run":
			_prep_run(g)
			var pts: Array = g["pts"]
			var net: Vector3 = (pts[-1] as Vector3) - (pts[0] as Vector3)
			net.y = 0.0
			g["dir_l"] = (Basis(Vector3.UP, float(g["yaw"])).inverse() * net).normalized() if net.length() > 0.01 else Vector3(1, 0, 0)
			# the settle: a slight overshoot, about 4% of the hull's length (never more than 2.5% of the run)
			g["settle"] = 0.0 if bool(g.get("flip", false)) else minf(0.025, (0.04 * L + 0.4) / float(g["len"]))
		else:
			g["settle"] = 0.03
		segs.append(g)
	seg_i = 0
	seg_t = 0.0
	path_dur = maxf(dur, 0.05)
	path_yaws = []
	_prev_pos = position
	_vel = Vector3.ZERO
	_acc = Vector3.ZERO
	_prev_yaw = cur_yaw
	_yaw_v = 0.0
	_yaw_a = 0.0


# a run's curve: Catmull-Rom through its hexes, sampled by arc length
func _prep_run(g: Dictionary) -> void:
	var pts: Array = g["pts"]
	var n_seg := maxi(pts.size() - 1, 0)
	var is_round := g.has("round")
	var segs_pre: Array = []
	segs_pre.resize(n_seg)
	var has_y := false
	for p in pts:
		if not is_zero_approx((p as Vector3).y):
			has_y = true
			break
	if is_round:
		var rounds: Dictionary = g["round"]
		var weave: Dictionary = g.get("weave", {})
		var ends: Dictionary = g.get("weave_ends", {})
		for i in n_seg:
			var p0: Vector3 = pts[maxi(i - 1, 0)]
			var p1: Vector3 = pts[i]
			var p2: Vector3 = pts[i + 1]
			var p3: Vector3 = pts[mini(i + 2, pts.size() - 1)]
			var first := 0.42 if rounds.has(i) else 0.0
			var last := 0.58 if rounds.has(i + 1) else 1.0
			var a := p1.lerp(p2, first)
			var b := p1.lerp(p2, last)
			var has_weave := weave.has(i) or weave.has(i + 1)
			var w_c0 := Vector3.ZERO
			var w_c1 := Vector3.ZERO
			if has_weave:
				var enter := (p2 - p0) * (0.5 * (last - first)) if weave.has(i) else b - a
				var leave := (p3 - p1) * (0.5 * (last - first)) if weave.has(i + 1) else b - a
				var chord := Vector2(b.x - a.x, b.z - a.z).length()
				if ends.has(i):
					enter = (ends[i] as Vector3) * chord
				if ends.has(i + 1):
					leave = (ends[i + 1] as Vector3) * chord
				w_c0 = b - 2.0 * enter
				w_c1 = a + 2.0 * leave
			var flat_y := p1.y == p2.y
			var yc0 := 0.0
			var yc1 := 0.0
			if not flat_y:
				var chord_y := Vector2(p2.x - p1.x, p2.z - p1.z).length()
				yc0 = p2.y - 2.0 * chord_y * _height_slope(pts, i)
				yc1 = p1.y + 2.0 * chord_y * _height_slope(pts, i + 1)
			segs_pre[i] = [first, last, 1.0 / maxf(last - first, 1e-6), a, b, has_weave, w_c0, w_c1,
				p1.lerp(p0, 0.42), p1, p2, p2.lerp(p3, 0.42), flat_y, p1.y, p2.y, yc0, yc1]
	else:
		var sharp: Dictionary = g.get("sharp", {})
		var drift: Vector3 = g.get("drift", Vector3.ZERO)
		for i in n_seg:
			var p0: Vector3 = pts[maxi(i - 1, 0)]
			var p1: Vector3 = pts[i]
			var p2: Vector3 = pts[i + 1]
			var p3: Vector3 = pts[mini(i + 2, pts.size() - 1)]
			if sharp.has(i):
				p0 = p1
			if sharp.has(i + 1):
				p3 = p2
			if i == 0:
				p0 -= drift * 2.0
			if i == pts.size() - 2:
				p3 -= drift * 2.0
			segs_pre[i] = [p0, p1, p2, p3]
	g["is_round"] = is_round
	g["seg"] = segs_pre
	g["has_y"] = has_y
	var total_pts := n_seg * 16 + 1
	var smp := PackedVector3Array()
	var cum := PackedFloat32Array()
	smp.resize(total_pts)
	cum.resize(total_pts)
	var prev: Vector3 = pts[0]
	smp[0] = prev
	cum[0] = 0.0
	var acc := 0.0
	var idx := 1
	for i in n_seg:
		var seg: Array = segs_pre[i]
		for k in range(1, 17):
			var q := _run_point_pre(is_round, seg, k / 16.0)
			acc += q.distance_to(prev)
			cum[idx] = acc
			smp[idx] = q
			prev = q
			idx += 1
	g["smp"] = smp
	g["cum"] = cum
	g["len"] = maxf(acc, 1e-4)


static func _run_point_pre(is_round: bool, seg: Array, t: float) -> Vector3:
	if is_round:
		var first: float = seg[0]
		var last: float = seg[1]
		var q: Vector3
		if t < first:
			var e := 0.5 + t / 0.84
			var p1: Vector3 = seg[9]
			var a: Vector3 = seg[3]
			q = (seg[8] as Vector3).lerp(p1, e).lerp(p1.lerp(a, e), e)
		elif t > last:
			var e := (t - last) / 0.84
			var p2: Vector3 = seg[10]
			q = (seg[4] as Vector3).lerp(p2, e).lerp(p2.lerp(seg[11] as Vector3, e), e)
		else:
			var u: float = (t - first) * float(seg[2])
			var a: Vector3 = seg[3]
			var b: Vector3 = seg[4]
			if bool(seg[5]):
				q = a.cubic_interpolate(b, seg[6] as Vector3, seg[7] as Vector3, u)
			else:
				q = a.lerp(b, u)
		q.y = float(seg[13]) if bool(seg[12]) else cubic_interpolate(float(seg[13]), float(seg[14]), float(seg[15]), float(seg[16]), t)
		return q
	var p0: Vector3 = seg[0]
	var p1: Vector3 = seg[1]
	var p2: Vector3 = seg[2]
	var p3: Vector3 = seg[3]
	var t2 := t * t
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t2 * t)


static func _run_point(g: Dictionary, i: int, t: float) -> Vector3:
	if g.has("seg"):
		return _run_point_pre(bool(g["is_round"]), (g["seg"] as Array)[i], t)
	var pts: Array = g["pts"]
	var p0: Vector3 = pts[maxi(i - 1, 0)]
	var p1: Vector3 = pts[i]
	var p2: Vector3 = pts[i + 1]
	var p3: Vector3 = pts[mini(i + 2, pts.size() - 1)]
	if g.has("round"):
		var rounds: Dictionary = g["round"]
		var y := _run_height(pts, i, t)
		var first := 0.42 if rounds.has(i) else 0.0
		var last := 0.58 if rounds.has(i + 1) else 1.0
		var a := p1.lerp(p2, first)
		var b := p1.lerp(p2, last)
		var q: Vector3
		if t < first:
			var e := 0.5 + t / 0.84
			q = p1.lerp(p0, 0.42).lerp(p1, e).lerp(p1.lerp(a, e), e)
		elif t > last:
			var e := (t - last) / 0.84
			q = b.lerp(p2, e).lerp(p2.lerp(p2.lerp(p3, 0.42), e), e)
		else:
			var u := (t - first) / (last - first)
			var weave: Dictionary = g.get("weave", {})
			if weave.has(i) or weave.has(i + 1):
				# Keep the residual LEG_PULL weave smooth without treating it as a turn.
				var enter := (p2 - p0) * (0.5 * (last - first)) if weave.has(i) else b - a
				var leave := (p3 - p1) * (0.5 * (last - first)) if weave.has(i + 1) else b - a
				var ends: Dictionary = g["weave_ends"]
				var chord := Vector2(b.x - a.x, b.z - a.z).length()
				if ends.has(i):
					enter = (ends[i] as Vector3) * chord
				if ends.has(i + 1):
					leave = (ends[i + 1] as Vector3) * chord
				q = a.cubic_interpolate(b, b - 2.0 * enter, a + 2.0 * leave, u)
			else:
				q = a.lerp(b, u)
		q.y = y
		return q
	# issue 1581: a knot where the hull comes to rest (a corner it turns at, a reversal, a hard bend) is a true corner:
	# the curve runs in along the last chord and out along the next, so it never swings wide (and skids) round it
	var sharp: Dictionary = g.get("sharp", {})
	if sharp.has(i):
		p0 = p1
	if sharp.has(i + 1):
		p3 = p2
	if i == 0:
		p0 -= g.get("drift", Vector3.ZERO) * 2.0
	if i == pts.size() - 2:
		p3 -= g.get("drift", Vector3.ZERO) * 2.0
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * t + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t * t + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t * t * t)


static func _height_slope(pts: Array, k: int) -> float:
	if k == 0 or k == pts.size() - 1:
		return 0.0
	var a: Vector3 = pts[k] - pts[k - 1]
	var b: Vector3 = pts[k + 1] - pts[k]
	if a.y * b.y <= 0.0:
		return 0.0
	# A shared slope at each knot, limited by the gentler of its two legs.
	return 2.0 / (maxf(Vector2(a.x, a.z).length(), 0.001) / a.y + maxf(Vector2(b.x, b.z).length(), 0.001) / b.y)


static func _run_height(pts: Array, i: int, t: float) -> float:
	var a: Vector3 = pts[i]
	var b: Vector3 = pts[i + 1]
	if a.y == b.y:
		return a.y
	var chord := Vector2(b.x - a.x, b.z - a.z).length()
	return cubic_interpolate(a.y, b.y, b.y - 2.0 * chord * _height_slope(pts, i),
		a.y + 2.0 * chord * _height_slope(pts, i + 1), t)


static func _curve_at(g: Dictionary, d: float) -> Vector3:
	var cum: PackedFloat32Array = g["cum"]
	var smp: PackedVector3Array = g["smp"]
	if d <= 0.0:
		return smp[0]
	var lo := 0
	var hi := cum.size() - 1
	if d >= cum[hi]:
		return smp[hi]
	while hi - lo > 1:
		var mid := (lo + hi) >> 1
		if cum[mid] < d:
			lo = mid
		else:
			hi = mid
	var span := maxf(cum[hi] - cum[lo], 1e-5)
	var f := clampf((d - cum[lo]) / span, 0.0, 1.0)
	if bool(g.get("smooth", false)):
		return _run_point_pre(bool(g["is_round"]), (g["seg"] as Array)[lo >> 4], (float(lo & 15) + f) * 0.0625)
	return smp[lo].lerp(smp[hi], f)


# Easing (Ryan, R55: "the stop is kind of sudden"): every segment thrusts up, coasts, then brakes for as long as it
# thrust up, eased both ways (sine ramps: speed and spin build and bleed smoothly, nothing snaps to rest), and ends in a
# small settle, a slight overshoot that the jets correct. A heavier hull has less thrust for its mass, so its ramps
# take more of the segment.
const SETTLE_T := 0.14        # the settle's share of a segment


func _ta() -> float:
	return lerpf(0.34, 0.44, mass)


func _ramp(p: float) -> float:
	var ta := _ta()
	var vmax := 1.0 / (1.0 - ta)
	if p < ta:
		return vmax * (p * 0.5 - ta / (2.0 * PI) * sin(PI * p / ta))
	if p > 1.0 - ta:
		var q := 1.0 - p
		return 1.0 - vmax * (q * 0.5 - ta / (2.0 * PI) * sin(PI * q / ta))
	return vmax * (ta * 0.5 + (p - ta))


# the fraction covered at time fraction p, the settle included (it can pass 1 for a moment: the overshoot)
func _ease(g: Dictionary, p: float) -> float:
	var d := float(g.get("settle", 0.0))
	if d <= 0.0:
		return _ramp(p)
	var pm := 1.0 - SETTLE_T
	if p < pm:
		return (1.0 + d) * _ramp(p / pm)
	var q := (p - pm) / SETTLE_T
	return 1.0 + d * (1.0 - q * q * (3.0 - 2.0 * q))


# which burn a segment is in at time fraction p: ["up" | "coast" | "down" | "settle", how far through it]
func _phase(g: Dictionary, p: float) -> Array:
	var pm := 1.0 - SETTLE_T if float(g.get("settle", 0.0)) > 0.0 else 1.0
	if p >= pm:
		return ["settle", (p - pm) / maxf(1.0 - pm, 1e-4)]
	var r := p / pm
	var ta := _ta()
	if r < ta:
		return ["up", r / ta]
	if r > 1.0 - ta:
		return ["down", (r - (1.0 - ta)) / ta]
	return ["coast", 0.0]


func _seg_step(dt: float) -> void:
	var dts := dt / maxf(speed_k, 0.05)   # Enter or Space hurries a move already under way
	seg_t += dts
	while seg_i < segs.size() and seg_t >= float(segs[seg_i]["T"]):
		seg_t -= float(segs[seg_i]["T"])
		_seg_pose(segs[seg_i], 1.0)
		seg_i += 1
	if seg_i >= segs.size():
		path_dur = 0.0
		segs = []
		thrust = 0.0
		_vel = Vector3.ZERO
		_acc = Vector3.ZERO
		_yaw_v = 0.0
		_yaw_a = 0.0
		return
	var g: Dictionary = segs[seg_i]
	_seg_pose(g, seg_t / float(g["T"]))
	# the hull's real motion, in animation time (the wings' lag reads it)
	var v := (position - _prev_pos) / maxf(dts, 1e-4)
	_acc = _acc.lerp((v - _vel) / maxf(dts, 1e-4), 0.5)
	_vel = v
	_prev_pos = position
	var yv := angle_difference(_prev_yaw, cur_yaw) / maxf(dts, 1e-4)
	_yaw_a = lerpf(_yaw_a, (yv - _yaw_v) / maxf(dts, 1e-4), 0.5)
	_yaw_v = yv
	_prev_yaw = cur_yaw
	_thrusters(g, seg_t / float(g["T"]), dts)


func _seg_pose(g: Dictionary, p: float) -> void:
	if g["kind"] == "turn":
		var f := _ease(g, p) if p < 1.0 else 1.0
		cur_yaw = float(g["a0"]) + angle_difference(float(g["a0"]), float(g["a1"])) * f
		rotation.y = cur_yaw
	elif bool(g.get("flip", false)):
		_flip_pose(g, p)
	else:
		var f := _ease(g, p) if p < 1.0 else 1.0
		position = _curve_at(g, float(g["len"]) * f)
		cur_yaw = float(g["yaw"])
		rotation.y = cur_yaw


# Flip and burn (R55 test, --flip-burn: straight runs of 3+ hexes on cruisers and bigger): burn out, flip end for end on
# the turning jets while coasting, burn the main drive to brake, then flip back to the end heading at rest.
const FLIP := [0.26, 0.22, 0.26]   # shares of the run: burn out, flip, brake burn (the rest is the flip back)


static func _spin_ease(x: float) -> float:
	return 0.5 - 0.5 * cos(PI * clampf(x, 0.0, 1.0))


func _flip_pose(g: Dictionary, p: float) -> void:
	var a: float = FLIP[0]
	var f: float = FLIP[1]
	var b: float = FLIP[2]
	var v := 1.0 / (a * 0.5 + f + b * 0.5)
	var s := 1.0
	if p < a:
		s = v * (p * 0.5 - a / (2.0 * PI) * sin(PI * p / a))
	elif p < a + f:
		s = v * (a * 0.5 + (p - a))
	elif p < a + f + b:
		var q := a + f + b - p
		s = 1.0 - v * (q * 0.5 - b / (2.0 * PI) * sin(PI * q / b))
	position = _curve_at(g, float(g["len"]) * clampf(s, 0.0, 1.0))
	var base := float(g["yaw"])
	var yaw := base
	if p >= 1.0:
		yaw = base
	elif p >= a + f + b:
		yaw = base + PI + PI * _spin_ease((p - a - f - b) / (1.0 - a - f - b))
	elif p >= a + f:
		yaw = base + PI
	elif p >= a:
		yaw = base + PI * _spin_ease((p - a) / f)
	cur_yaw = yaw
	rotation.y = cur_yaw


# The thrusters follow the burn the segment is in, so the jets fire through the whole of each burn: the push is along
# the direction of travel while speed builds and against it while it bleeds (and back and forth in the settle). In the
# ship's frame: a push ahead is the main drive on a forward run's thrust-up, aft jets otherwise (stopping a back-off,
# the settle); a push astern is the bow's retro jets; a push to the side is a matched pair of side jets. A turn's spin
# builds and bleeds on the bow and stern jets (the couple).
func _thrusters(g: Dictionary, p: float, dts: float) -> void:
	for k in _puff_cd.keys():
		_puff_cd[k] = float(_puff_cd[k]) - dts
	thrust = 0.0
	var ph: Array = _phase(g, p)
	var kph := String(ph[0])
	var x := float(ph[1])
	var k := clampf(sin(PI * x), 0.35, 1.0)
	if g["kind"] == "turn":
		var rot := signf(angle_difference(float(g["a0"]), float(g["a1"])))
		match kph:
			"up": _emit("couple", _couple_puffs.bind(rot, k))
			"down": _emit("couple", _couple_puffs.bind(-rot, k))
			"settle": _emit("couple", _couple_puffs.bind(-rot if x < 0.5 else rot, 0.4))
		return
	if bool(g.get("flip", false)):
		_flip_thrusters(p)
		return
	var dl: Vector3 = g.get("dir_l", Vector3(1, 0, 0))   # the direction of travel in the ship's frame
	var push := Vector3.ZERO
	var kk := k
	match kph:
		"up": push = dl
		"down": push = -dl
		"settle":
			push = -dl if x < 0.5 else dl
			kk = 0.45
	if push == Vector3.ZERO:
		return
	if push.x > 0.3:
		if kph == "up" and dl.x > 0.3:
			thrust = clampf(sin(PI * x) * 1.1, 0.0, 1.0)              # the main drive pushes the ship ahead
		else:
			_emit("aft", _aft_puffs.bind(kk))                         # stopping a back-off, the settle: aft jets
	elif push.x < -0.3:
		_emit("retro", _retro_puffs.bind(kk))                         # braking or backing off: the bow's retro jets
	if absf(push.z) > 0.3:
		_emit("side", _side_puffs.bind(signf(push.z), kk))


func _flip_thrusters(p: float) -> void:
	var a: float = FLIP[0]
	var f: float = FLIP[1]
	var b: float = FLIP[2]
	if p < a:
		thrust = clampf(sin(PI * p / a) * 1.1, 0.0, 1.0)            # burn out
	elif p < a + f:
		var q := (p - a) / f
		_emit("couple", _couple_puffs.bind(1.0 if q < 0.5 else -1.0, clampf(sin(PI * fmod(q * 2.0, 1.0)), 0.4, 1.0)))
	elif p < a + f + b:
		thrust = clampf(sin(PI * (p - a - f) / b) * 1.1, 0.0, 1.0)  # the main drive brakes, the ship end for end
	else:
		var q := (p - a - f - b) / (1.0 - a - f - b)
		_emit("couple", _couple_puffs.bind(1.0 if q < 0.5 else -1.0, clampf(sin(PI * fmod(q * 2.0, 1.0)), 0.4, 1.0)))


func _emit(kind: String, f: Callable) -> void:
	if float(_puff_cd.get(kind, 0.0)) > 0.0:
		return
	_puff_cd[kind] = 0.06
	f.call()


# ---------------------------------------------------------------- flown movement (issue 505; R76 read by its purpose, R189)
# Ryan, Nov 11: "I don't want things to look jerky ... Thrusters should be involved when it makes sense on braking and
# turns. Same with shuffle, it should make sense in space with how they would fly." So a move is flown, never steered:
#   - the hull slides along one smooth curve through the rules' hexes (same route, same end hex), its speed built and
#     bled on eased ramps; a bigger hull takes longer (mass runs past 1 for dreadnoughts, titans and arks);
#   - the heading is flown on its own, separately from the path: every rules turn is a spin at the ship's own rate,
#     started by one pair of turning jets and stopped by the opposite pair. A turn before the run is flown first and the
#     hull sets off as the nose comes round (point, then burn); a turn at a corner is centred on the hull's passage there
#     (a big one brings the hull to rest while it swings); the final facing starts while the hull brakes and finishes
#     after. Sidesteps and back-offs keep the heading: the hull slides on side or retro jets. Soft corners bank;
#   - every light has a cause (_glide_thrusters): the main drive from forward acceleration (a hard burn to gain speed, a
#     low hot glow while coasting), retro jets at the bow while it slows, side jets while it is pushed sideways, aft jets
#     to stop a back-off. Every jet level ramps; nothing switches on or off in one frame.
# steps: [{"kind": "turn", "yaw": target (unwrapped), "w"} | {"kind": "move", "p": Vector3 (height included), "w"}], w in
# hexes of the move's time (one hex at cruise is one unit); unit_s the seconds a unit takes (the battle's pace), opts.cap
# the longest a move may take. path_dur is the move's length once set up. Every number below is a tuning value chosen by
# eye from the issue 505 strips, not a limit.
var glide := false
var _ram_run := false
var _ram_gap := Callable()
var _ram_offset := Vector3.ZERO
var _ram_contact := Vector3.ZERO
var _ram_hit_at := INF
var _ram_jobs: Array[TriangleMesh] = []
const RAM_RETURN := 0.420
const MOVE_BLEND := 0.18   # seconds to ease out a previous glide or rejoin live trim after firing
var _move_age := INF   # negative seconds left in flight, then seconds since arrival
var _move_unit := 0.0
var _move_push := 0.0
var _move_exit := 0.0
var _move_base := Transform3D.IDENTITY
var _move_frame := Transform3D.IDENTITY
var _move_drawn := Vector2.ZERO   # travel in world units, yaw in radians
var _move_from := Vector2.ZERO
var _move_blend := 0.0
var _move_fade_only := false
var _move_hold_until := -INF
var _move_lock_age := 0.0
var _move_locked_base := Transform3D.IDENTITY
var _move_locked_frame := Transform3D.IDENTITY
var gl_final_yaw := 0.0
var gl_motion_time := 0.0
var gl_ds: PackedFloat32Array = PackedFloat32Array()   # distance along the curve on an even time grid (motion time)
var gl_dtg := 1.0 / 60.0      # that grid's step, in units
var gl_tm0 := 0.0             # when the motion starts on the move's timeline (units)
var gl_turns: Array = []      # [{"t0", "t1", "d"}]: a spin of d radians over timeline units t0..t1
var gl_T := 1.0               # the move's timeline length (units); p in 0..1 runs it in dur seconds
var gl_yaw0 := 0.0
var gl_ta := 0.3
var gl_p := 0.0
var gl_vpk := 0.0             # this move's peak speed, forward acceleration and spin acceleration (per p), for the jets
var gl_apk := 0.0
var gl_yapk := 0.0
var gl_hexd := 1.0
var _gl_run := {}
var _gl_cum := PackedFloat32Array()
var _gl_cum_idx := 0
var _gl_smp := PackedVector3Array()
var _gl_seg: Array = []
var _gl_sharp_d := PackedFloat32Array()
var _gl_powered := PackedByteArray()
var _gl_len := 1e-4
var _gl_is_round := false
var _gl_has_y := false
# what the drive and the jets are doing now (0..1; side and turn signed), for captures and the speed trace
var jet_retro := 0.0
var jet_side := 0.0
var jet_aft := 0.0
var jet_turn := 0.0
var jet_lift := 0.0           # issue 1581: dorsal or ventral jets lifting the hull over a rock or easing it under a ship
var drive_cold := false       # issue 1581: the main drive is off (a slide, a back-off, braking): the battle feeds it cold
var gl_ign_u := 0.0           # the ignition beat on the timeline (units) before gl_tm0; 0 for a move on thrusters
var gl_thr_only := false
var gl_nose_first := false
var gl_vypk := 0.0            # this move's hardest vertical push (for the lift jets)
var nod := 0.0                # the trim nod now (radians, about the beam; laid on the hull node, never the root)
var bank := 0.0
var flight_half := Vector3.ZERO
var gl_bank_limit := 0.0
var gl_cv0 := 0.0             # R554: the nose flies only its own spin before this distance (a gentle opening turn; 0: none)
var gl_cv1 := INF             # R554: the nose flies only its own spin after this distance (a gentle final turn; INF: none)
var gl_off0 := {}             # R554: the opening turn's sideways path offset (see _gl_turn_offset)
var gl_off1 := {}             # R554: the closing turn's
var gl_clearance := PackedFloat32Array()
var gl_clear_lead := 0.0
var gl_clear_clock := PackedFloat64Array()
var gl_end_band := 0.0
var gl_end_rest_yaw := 0.0         # issue 2471: the rest pose to settle into at the end of the glide
var gl_end_rest_shift := Vector3.ZERO
var gl_end_rest_scale := 1.0
var gl_start_rest_scale := 1.0
var gl_start_rest_yaw := 0.0       # the rest pose the glide leaves from (it eases out over the first quarter)
var gl_start_rest_shift := Vector3.ZERO
var elev := 0.0               # issue 1581: a ramming ship's height trim toward its target (eased; world units)
var elev_target := 0.0
# Reduce motion: no idle drift or bob, no nod, half the ignition beat (the battle sets it per
# view; a campaign map view keeps false, its own policy, OpenAI review F6).
var calm := false:
	set(value):
		calm = value
		if calm:
			_cancel_move_pose()
		if not squad_kind.is_empty() and is_instance_valid(hull) and "calm" in hull: hull.calm = calm
		if _silhouette != null:
			_silhouette.set_reduce_motion(calm)
var _ign_t := -1.0            # issue 1581: seconds since this move's ignition beat began (-1 before it), a timed flash
var jet_count := 0            # puffs fired by this ship (frame cost evidence)
const MASS_MAX := 1.4         # the size scale runs past 1 for the biggest hulls (issue 505 item 5; battle.gd MOVE_SK_MAX)
const GL_TR := [1.0, 1.75]    # units to build cruise speed from rest, escort and battleship (extended past 1 by mass)
                              # (issue 1581: escorts 0.7 to 1.0, so a frigate or cruiser visibly burns up to speed and
                              # brakes instead of snapping to speed and gliding on a dim drive)
const GL_SPIN := 2.4          # a turn step's weight to units of the move's timeline (the motion's own ramps add as much)
# Issue 1581 (Ryan Nov 21, "faster and like sliding on ice"): turn, then burn, then turn. The heading and the travel no
# longer overlap enough to skid the hull sideways (Nov 21 clips: 8 to 24 degrees off the nose at move start and end).
const GL_LEAD := 0.95         # a turn before the run: this share of the spin is flown before the drive lights
const GL_DWELL := 0.4         # a big turn at a corner (two steps or more): the hull rests this share of the spin there
const GL_DWELL_NF := 0.9      # share of a sharp nose-first spin flown at rest
# R554 (Ryan, Dec 6 2026, issue 3066): a gentle bend is flown as one curve, never a stop and a pivot. A course bend at a corner up to GL_CURVE_MAX is rounded at the corner pace (60 degrees, and the 90 degree
# junction between a diagonal leg and a straight one); a turn of up to GL_CURVE_END at either end of the move is flown as
# the hull sets off or settles (it leaves along its old nose and arrives along the rules' final facing, Hermite curves
# inside the start and end hexes). The sharp 120 to 180 degree reversals still bring the hull to rest and pivot.
const GL_CURVE_MAX := PI * 91.0 / 180.0
const GL_CURVE_END := PI / 3.0 + 0.002
const GL_START_CREEP := 0.15   # the opening turn's pace (hexes per unit) until its nose is nearly round
const GL_START_ROUND := PI / 18.0   # 10 degrees: the hull creeps until its nose is this close to the run's heading
const GL_END_LEFT := 0.75      # the closing spin never starts with more than this share of a hex left to run
const GL_END_FIT := 0.85       # the closing spin starts this share of its own length before the hull stops
const GL_NOSE_BLEND := 0.3    # hexes over which a nose-first follow hands over to an end turn's held spin
const GL_OFF_EASE := 2.0      # hexes over which an end turn's small sideways step is taken up along the run
const GL_IGNITE := [0.10, 0.28]   # issue 1581: the drive flares this many seconds before the hull breaks inertia
const GL_COAST := 0.15        # the drive while coasting under way (battle level about 0.6 of 2): hot, never dark
const TRIM_LIMIT := 1.2       # degrees, included in the battle's fitted clearance envelope
const TRIM_SPEED := 10.0      # vertical world units per second at normal playback
const GL_NOD := [1.0, 2.0]    # degrees of axial trim nod on a hard ignition or stop
const JET_ON := 0.18          # a jet fires above this level; its puffs carry the level, so they fade in and out
const PUFF_MIN := 2.4         # issue 521: the smallest jet in a flown move, in world units (a frigate's jets read at r 170)
const PUFF_MIN_ESCORT := 3.4  # issue 1581: an escort's jets start bigger and brighter (Nov 21 audit: faint at r 170)
const JET_K := 10.0           # how fast a jet level follows its push (1/s): short ramps, never one-frame switches


func play_glide(steps: Array, unit_s: float, opts := {}) -> void:
	_handoff_move_pose()
	cinematic = true
	glide = true
	segs = []
	path_yaws = []
	prepare_glide(steps, unit_s, opts, bool(opts.get("charge", false)))
	_ram_gap = opts.get("ram_gap", Callable())
	_ram_hit_at = INF
	_ram_offset = Vector3.ZERO
	gl_p = 0.0
	bank = 0.0
	var seconds := gl_T * unit_s if gl_clear_clock.is_empty() else gl_clear_clock[-1]
	path_dur = float(opts.get("duration", clampf(seconds, 0.05, float(opts.get("cap", 7.0)))))
	path_dur *= float(opts.get("time_scale", 1.0))
	if _move_age != INF:
		# Retire the old carry by the top of the next gather or ram coil.
		_move_blend = minf(MOVE_BLEND, path_dur * 0.4)
		if gl_ign_u > 0.0:
			_move_blend = minf(_move_blend, gl_ign_u * path_dur / (gl_T + 2.0 * gl_clear_lead))
	if not (calm or _ram_run or campaign_map) and squad_kind.is_empty() and is_instance_valid(hull):
		if _move_age == INF:
			_move_base = hull.transform
		_move_fade_only = false
		_move_age = -path_dur
		_move_unit = path_dur / (gl_T + 2.0 * gl_clear_lead)
		_move_exit = 1.0
		if gl_motion_time > 0.0 and (gl_thr_only or _gl_powered[-1] == 0 or gl_ign_u == 0.0):
			# A back-off carries astern. A slide carries only its forward component.
			var pts: Array = _gl_run["pts"]
			var leg: Vector3 = pts[-1] - pts[-2]
			leg.y = 0.0
			_move_exit = leg.normalized().dot(Basis(Vector3.UP, gl_final_yaw).x)
	_prev_pos = position
	_vel = Vector3.ZERO
	_acc = Vector3.ZERO
	_prev_yaw = cur_yaw
	_yaw_v = 0.0
	_yaw_a = 0.0
	thrust = 0.0
	jet_retro = 0.0
	jet_side = 0.0
	jet_aft = 0.0
	jet_turn = 0.0
	jet_lift = 0.0
	drive_cold = false
	_ign_t = -1.0
	# Only playback needs these peaks. Keep the 241-point calibration: narrow lift
	# peaks on a ram fit between the points of a coarser grid and change puff timing.
	gl_vpk = 0.0
	gl_apk = 0.0
	gl_yapk = 0.0
	gl_vypk = 0.0
	var scan_vacc := not gl_clearance.is_empty() or _gl_has_y
	for k in 241:
		var pk := k / 240.0
		var fo := _gl_force(pk)
		gl_vpk = maxf(gl_vpk, (fo[0] as Vector3).length())
		gl_apk = maxf(gl_apk, (fo[1] as Vector3).length())
		gl_yapk = maxf(gl_yapk, absf(_gl_yaw_acc(pk)))
		if scan_vacc:
			gl_vypk = maxf(gl_vypk, absf(_gl_vacc(pk)))


# Build the same timed geometry on a detached view for preview and on the live view for playback.
func prepare_glide(steps: Array, unit_s: float, opts: Dictionary, drive_through := false) -> void:
	mass = clampf(float(opts.get("mass", 0.5)), 0.0, MASS_MAX)
	gl_thr_only = bool(opts.get("thrusters", false))
	var nf := bool(opts.get("nose_first", false))
	gl_nose_first = nf and not gl_thr_only
	gl_bank_limit = deg_to_rad(float(opts.get("bank_degrees", 0.0)))
	# R554 (godot-battle 7.5): capitals and carriers stay level; frigates, destroyers and cruisers bank as before
	var cls := str(u.get("cls", "")) if u.get("cls") != null else ""
	if cls in ALT_BAND.PLANE or cls == "Carrier":
		gl_bank_limit = 0.0
	gl_cv0 = 0.0
	gl_cv1 = INF
	gl_off0 = {}
	gl_off1 = {}
	gl_clearance = PackedFloat32Array()
	gl_clear_clock.clear()
	gl_clear_lead = 0.0
	gl_end_band = float(opts.get("end_band", band_y))
	gl_end_rest_yaw = float(opts.get("rest_yaw", 0.0))
	gl_end_rest_shift = opts.get("rest_shift", Vector3.ZERO)
	gl_end_rest_scale = float(opts.get("rest_scale", 1.0))
	gl_start_rest_yaw = _rest_y
	gl_start_rest_shift = _rest_s
	gl_start_rest_scale = _rest_k
	rest_yaw = 0.0
	rest_shift = Vector3.ZERO
	rest_scale = 1.0
	var p0 := Vector3(position.x, 0.0, position.z)
	# 1. the curve's points; the spins (consecutive turn steps) with the point they turn at
	var pts: Array = [p0]
	var powered := PackedByteArray()
	var corners := {}
	var cross := {}
	var groups: Array = []    # {"k": point index, "w": weight, "d": radians}
	var la := cur_yaw
	var last_turn := false
	for st in steps:
		if st["kind"] == "turn":
			var a1 := float(st["yaw"])
			if not last_turn:
				groups.append({"k": pts.size() - 1, "w": 0.0, "d": 0.0, "n": 0.0, "ws": 0.0})
			groups[-1]["ws"] = float(groups[-1]["ws"]) + float(st["w"])
			groups[-1]["n"] = float(groups[-1]["n"]) + maxf(absf(angle_difference(la, a1)) / (PI / 3.0), 0.5)
			groups[-1]["d"] = float(groups[-1]["d"]) + angle_difference(la, a1)
			# the spin lasts as long as its net angle needs at this ship's rate (the rules' route can turn one way and
			# back inside one group: +60, -60, +60 is flown as one 60 degree spin, not a slow 180 degree crawl)
			groups[-1]["w"] = float(groups[-1]["ws"]) / float(groups[-1]["n"]) * (0.0 if absf(float(groups[-1]["d"])) < 0.01 else maxf(absf(float(groups[-1]["d"])) / (PI / 3.0), 0.5))
			la = a1
			last_turn = true
		else:
			pts.append(st["p"])
			if bool(st.get("cross", false)):
				cross[pts.size() - 1] = true
			if st.has("corner_angle"):
				corners[pts.size() - 1] = st["corner_angle"]
			powered.append(0 if bool(st.get("slide", false)) else 1)
			last_turn = false
	var cross_pts: Array = []
	if pts.size() > 1:
		# issue 4137: the battle marks a crossed enemy hull with a dive; the route goes over its top instead (even if raised)
		for k in range(1, pts.size() - 1):
			if cross.has(k) or (pts[k] as Vector3).y < 0.0:
				var over: Vector3 = pts[k]
				over.y = ALT_BAND.over_height(over, opts.get("clear_half", Vector3.ZERO), band_y + hull_lift, opts.get("obstacles", []))
				pts[k] = over
				cross_pts.append(over)
		var last: Vector3 = pts[-1]
		last.y = gl_end_band - band_y
		pts[-1] = last
	var n_pts := pts.size()
	# 2. the curve and its speed limits: cruise everywhere, slower at a corner (by how far the course or the heading
	#    swings there), zero at the ends, where the course reverses and where a big turn is flown at a corner
	var run := {"pts": pts, "smooth": true, "round": {}, "weave": {}, "weave_ends": {}, "powered": powered, "bank_ranges": []}
	_gl_run = run
	var hexd := 0.0
	for i in n_pts - 1:
		hexd += Vector2((pts[i + 1] as Vector3).x - (pts[i] as Vector3).x, (pts[i + 1] as Vector3).z - (pts[i] as Vector3).z).length()
	hexd = maxf(hexd / maxf(n_pts - 1, 1), 1.0)   # the hex spacing: the cruise speed is one hex a unit
	gl_hexd = hexd
	var tr := lerpf(GL_TR[0], GL_TR[1], mass)   # units to build cruise speed from rest
	var amax := hexd / tr
	var ns := (n_pts - 1) * 16 + 1
	var vl := PackedFloat32Array()
	vl.resize(ns)
	for i in ns:
		vl[i] = hexd
	vl[0] = 0.0
	vl[ns - 1] = 0.0
	var dwell_at := {}        # point index -> units the hull rests there while a big turn swings it
	for k in range(1, n_pts - 1):
		var din: Vector3 = (pts[k] as Vector3) - (pts[k - 1] as Vector3)
		var dout: Vector3 = (pts[k + 1] as Vector3) - (pts[k] as Vector3)
		din.y = 0.0
		dout.y = 0.0
		var r := 1.0
		var bend := 0.0
		var side_leg := powered[k - 1] != 1 or powered[k] != 1
		if nf and not corners.has(k):
			run["weave"][k] = true
		if corners.has(k) or (not nf and din.length() > 0.01 and dout.length() > 0.01):
			bend = float(corners[k]) if corners.has(k) else din.angle_to(dout)
			if bend > GL_CURVE_MAX or (side_leg and bend > 0.6):
				r = 0.0
		for g in groups:
			if int(g["k"]) == k:
				if absf(float(g["d"])) > GL_CURVE_MAX or (side_leg and absf(float(g["d"])) > 0.15):
					r = 0.0
				if r == 0.0:
					dwell_at[k] = float(g["w"]) * GL_SPIN * (GL_DWELL_NF if nf else GL_DWELL)
		if r > 0.0 and not side_leg and bend > 0.04 and not (opts.get("charge", false) and k == n_pts - 2):
			run["round"][k] = true
			var corner := float(opts.get("corner_pace", lerpf(0.65, 0.32, clampf(mass, 0.0, 1.0))))
			r = lerpf(1.0, corner, clampf(bend / (PI / 3.0), 0.0, 1.0))
			# R554: a 90 degree bend is rounded too, a little slower than a 60 degree one
			r *= lerpf(1.0, 0.75, clampf((bend - PI / 3.0) / (PI / 6.0), 0.0, 1.0))
			for j in range(k * 16 - 6, k * 16 + 7):
				vl[j] = minf(vl[j], hexd * r)
		# issue 1581: a heavy hull heaves over or under an obstacle slower than it cruises (a frigate swoops at speed)
		if absf((pts[k] as Vector3).y) > 0.01:
			r = minf(r, lerpf(1.0, 0.7, clampf(mass / 1.25, 0.0, 1.0)))
		vl[k * 16] = minf(vl[k * 16], hexd * r)
	var sharp := {}
	for k in range(1, n_pts - 1):
		if vl[k * 16] <= 0.0:
			sharp[k] = true
	# The end of a diagonal points along the leg, not the last off-centre chord.
	var begin_leg := 1
	while run["weave"].has(begin_leg):
		begin_leg += 1
	if begin_leg > 1:
		var dir: Vector3 = pts[begin_leg] - pts[0]
		dir.y = 0.0
		run["weave_ends"][0] = dir.normalized()
	var end_leg := n_pts - 2
	while run["weave"].has(end_leg):
		end_leg -= 1
	if end_leg < n_pts - 2:
		var dir: Vector3 = pts[-1] - pts[end_leg]
		dir.y = 0.0
		run["weave_ends"][n_pts - 1] = dir.normalized()
	# R554: a gentle turn at either end of an engine-flown move is flown, not pivoted at rest. The nose flies its own
	# spin (never past the run's heading or the final facing; Neon on 3066 r4: no S-wiggle) and the hull moves along its
	# nose while it swings: it creeps off as the opening spin starts and is under way once the nose is nearly round, and
	# the closing spin starts while it brakes into the last hex. The small sideways step that leaves is taken up along
	# the run (_gl_turn_offset), so the hexes, the end point and the facing stay exact (7.4).
	var curve_start := false
	var curve_end := false
	if n_pts > 1 and not gl_thr_only and not opts.get("wing", false):
		for g in groups:
			var gd := float(g["d"])
			if absf(gd) < 0.02 or absf(gd) > GL_CURVE_END:
				continue
			if int(g["k"]) == 0 and powered[0] == 1:
				var lead: Vector3 = run["weave_ends"][0] if run["weave_ends"].has(0) else (pts[1] as Vector3) - (pts[0] as Vector3)
				lead.y = 0.0
				if lead.length() > 1e-4 and lead.normalized().dot(Vector3(cos(cur_yaw + gd), 0, -sin(cur_yaw + gd))) > 0.95:
					curve_start = true
			elif int(g["k"]) == n_pts - 1 and powered[n_pts - 2] == 1 and not opts.get("charge", false) and not _weaves(pts, n_pts - 4, n_pts - 2):
				# (a run that weaves through off-centre hexes into its end keeps the plain trail spin: its course still
				# swings under the nose there, so the closing turn waits for the stop as before)
				var tail: Vector3 = run["weave_ends"][n_pts - 1] if run["weave_ends"].has(n_pts - 1) else (pts[n_pts - 1] as Vector3) - (pts[n_pts - 2] as Vector3)
				tail.y = 0.0
				if tail.length() > 1e-4 and tail.normalized().dot(Vector3(cos(la - gd), 0, -sin(la - gd))) > 0.95:
					curve_end = true
	_prep_run(run)
	var cum: PackedFloat32Array = run["cum"]
	# Only playback carries speed through contact. Keep the order preview's original clock.
	_ram_run = drive_through and cum[-1] > 1e-4
	for k in run["round"]:
		run["bank_ranges"].append(Vector2(cum[int(k) * 16 - 7], cum[int(k) * 16 + 7]))
	var ta_curve := clampf(lerpf(0.3, 0.45, mass), 0.3, 0.5)
	var su0 := 0.0
	var gd0 := 0.0
	for g in groups:
		if curve_start and int(g["k"]) == 0:
			su0 = float(g["w"]) * GL_SPIN
			gd0 = float(g["d"])
	var sharp_d := PackedFloat32Array()
	for k in sharp:
		sharp_d.append(cum[int(k) * 16])
	run["sharp_d"] = sharp_d
	_gl_cum = cum
	_gl_cum_idx = 0
	_gl_smp = run["smp"]
	_gl_seg = run["seg"]
	_gl_sharp_d = sharp_d
	_gl_powered = powered
	_gl_len = float(run["len"])
	_gl_is_round = bool(run["is_round"])
	_gl_has_y = bool(run["has_y"]) or not is_zero_approx(gl_end_band - band_y)
	# 3. the speed profile, leg by leg (a reversal of course or a big turn splits the move: the hull comes to rest there)
	var cuts: Array = [0]
	for k in range(1, n_pts - 1):
		if vl[k * 16] <= 0.0:
			cuts.append(k * 16)
	cuts.append(ns - 1)
	var hold_mid := {}        # point index -> motion time (units) at the middle of its rest
	var vl_base := vl
	# the drive's lighting beat before the hull moves (issue 1581), as the timeline below sets it: the opening spin of a
	# flown start runs from the order, so the nose is already coming round when the hull breaks inertia
	gl_ta = ta_curve
	var ign_pre := 0.0
	if curve_start:
		ign_pre = lerpf(GL_IGNITE[0], GL_IGNITE[1], clampf(mass / 1.25, 0.0, 1.0)) * float(tp.get("ign", 1.0)) * (0.5 if calm else 1.0) / maxf(unit_s, 1e-3)
	# R554: the opening turn is crept along (GL_START_CREEP) until its nose is within GL_START_ROUND of the run's
	# heading, so the hull is under way only along its nose and the sideways step it leaves stays small
	var d_slow := hexd * 0.06
	var d_out := 0.0
	# (a short run has less room to take up the sideways step, so its nose comes further round first)
	var round_open := GL_START_ROUND * clampf(float(cum[ns - 1]) / hexd - 1.0, 0.4, 1.0)
	var want_open := 1.0 - round_open / maxf(absf(gd0), 1e-3)
	for pass_i in 16:
		vl = vl_base.duplicate()
		if curve_start:
			for j in ns:
				if float(cum[j]) < d_slow:
					vl[j] = minf(vl[j], hexd * GL_START_CREEP)
		gl_ds = PackedFloat32Array()
		hold_mid = {}
		if n_pts > 1 and float(cum[ns - 1]) > 1e-4:
			for ci in cuts.size() - 1:
				var leg := _gl_leg(cum, vl, int(cuts[ci]), int(cuts[ci + 1]), amax, tr)
				var off: float = gl_ds[gl_ds.size() - 1] if gl_ds.size() > 0 else 0.0
				for i in range(0 if gl_ds.is_empty() else 1, leg.size()):
					gl_ds.append(off + leg[i])
				var kc := int(cuts[ci + 1]) / 16
				if dwell_at.has(kc) and ci < cuts.size() - 2:
					var nh := maxi(int(round(float(dwell_at[kc]) / gl_dtg)), 1)
					hold_mid[kc] = (gl_ds.size() - 1 + nh * 0.5) * gl_dtg
					var dlast: float = gl_ds[gl_ds.size() - 1]
					for i in nh:
						gl_ds.append(dlast)
		if not curve_start or want_open <= 0.0 or d_slow >= float(cum[ns - 1]):
			break
		# (the creep lasts until the nose is nearly round: the first sample where the hull picks up past its creep, on the
		# spin's clock; the profile's smoothing starts that a little before d_slow)
		var i_out := gl_ds.size() - 1
		for i in gl_ds.size() - 1:
			if gl_ds[i] > hexd * 0.01 and (gl_ds[i + 1] - gl_ds[i]) / gl_dtg > hexd * GL_START_CREEP * 1.15:
				i_out = i
				break
		d_out = gl_ds[i_out]
		if _spin((ign_pre + i_out * gl_dtg) / maxf(su0, 1e-3)) >= want_open:
			break
		d_slow *= 1.3
	var t_motion := float(maxi(gl_ds.size() - 1, 0)) * gl_dtg
	# 4. the timeline: the heading is flown on its own. A spin before the first run, then the motion once the nose is
	#    nearly round; spins at a corner centred on the hull's passage (or its rest) there; a spin after the last run
	#    starting while the hull still brakes. Each spin runs at the ship's own turn-in-place rate.
	gl_ta = clampf(lerpf(0.3, 0.45, mass), 0.3, 0.5)
	gl_turns = []
	var lead_u := 0.0
	var lead_d := 0.0
	for g in groups:
		if int(g["k"]) == 0 and n_pts > 1:
			lead_u = float(g["w"]) * GL_SPIN
			lead_d = absf(float(g["d"]))
	gl_tm0 = 0.0
	if lead_u > 0.0 and not curve_start:
		# issue 1581: turn, then burn. The drive lights once GL_LEAD of the opening spin is flown (a nose within about 3
		# degrees of a 60 degree turn's heading), so the hull never sets off sideways off its nose
		var want := maxf(float(opts.get("lead", GL_LEAD)), 1.0 - deg_to_rad(3.0) / maxf(lead_d, 0.001))
		var lo := 0.0
		var hi := 1.0
		for _i in 24:
			var mid := (lo + hi) * 0.5
			if _spin(mid) < want:
				lo = mid
			else:
				hi = mid
		gl_tm0 = lead_u * clampf(hi, 0.35, 0.98)
	# issue 1581: the ignition beat. A drive-flown move lights its nozzles for a moment (0.10 s on an escort to 0.28 s on a
	# dreadnought) before the hull breaks inertia; Reduce motion halves it, a move on thrusters has none
	gl_ign_u = 0.0
	# only when the first push is along the nose (a back-off or a slide sets off on its jets, the drive stays dark)
	var h0 := cur_yaw
	for g in groups:
		if int(g["k"]) == 0:
			h0 += float(g["d"])
	var d01: Vector3 = (pts[1] as Vector3) - (pts[0] as Vector3) if n_pts > 1 else Vector3.ZERO
	d01.y = 0.0
	var along := d01.normalized().dot(Vector3(cos(h0), 0, -sin(h0))) if d01.length() > 1e-4 else 0.0
	if curve_start:
		along = 1.0   # R554: the hull sets off along its old nose
	if n_pts > 1 and not opts.get("wing", false) and not gl_thr_only and t_motion > 0.0 and along > 0.9:
		# issue 1582: each faction spools its drive its own way (Sunward lags, Hullbreakers kick, Eclipse is all but instant)
		gl_ign_u = lerpf(GL_IGNITE[0], GL_IGNITE[1], clampf(mass / 1.25, 0.0, 1.0)) * float(tp.get("ign", 1.0)) * (0.5 if calm else 1.0) / maxf(unit_s, 1e-3)
		if _ram_run and not calm:
			gl_ign_u = maxf(gl_ign_u, 0.12 / maxf(unit_s, 1e-3))
		gl_tm0 += gl_ign_u
	var t_end := gl_tm0 + t_motion
	# Start aiming during the last quarter of the final brake. _gl_pose limits how far
	# the nose can leave the tangent while the hull still carries way.
	var brake := gl_ds.size() - 2
	var last_speed := 0.0
	for i in range(gl_ds.size() - 2, -1, -1):
		var v := gl_ds[i + 1] - gl_ds[i]
		if v + 0.0001 < last_speed:
			break
		brake = i
		last_speed = v
	var t_trail0 := gl_tm0 + lerpf(t_motion, maxf(brake, 0) * gl_dtg, 0.25)
	var t_cursor := 0.0   # (rotation only: spins one after another)
	for g in groups:
		var k := int(g["k"])
		var su := float(g["w"]) * GL_SPIN
		if n_pts == 1:
			gl_turns.append({"t0": t_cursor, "t1": t_cursor + su, "d": float(g["d"])})
			t_cursor += su
		elif k == 0 and curve_start:
			# R554: the opening spin starts with the order, at the ship's own turn-in-place pace, while the drive lights and
			# the hull creeps off along its nose (Neon on 3066 r1: no pause before the move)
			gl_turns.append({"t0": 0.0, "t1": su, "d": float(g["d"])})
			gl_off0 = {"t0": 0.0, "t1": su, "d": float(g["d"]), "yaw": cur_yaw + float(g["d"])}
		elif k == 0:
			gl_turns.append({"t0": 0.0, "t1": su, "d": float(g["d"])})
		elif k == n_pts - 1 and curve_end:
			# R554: the closing spin starts while the hull brakes into its last hex (no later than the plain trail spin), so
			# it is nearly done as the hull comes to rest (Neon on 3066 r4: no end creep)
			# (timed to finish as the hull stops, but never begun with more than GL_END_LEFT of a hex still to run)
			var te := minf(t_trail0, maxf(t_end - su * GL_END_FIT, gl_tm0 + _gl_time_at(maxf(float(cum[ns - 1]) - hexd * GL_END_LEFT, 0.0))))
			gl_turns.append({"t0": te, "t1": te + su, "d": float(g["d"])})
			gl_off1 = {"t0": te, "t1": te + su, "d": float(g["d"]), "yaw": la - float(g["d"])}
		elif k == n_pts - 1:
			gl_turns.append({"t0": t_trail0, "t1": t_trail0 + su, "d": float(g["d"])})
		else:
			var tc := gl_tm0 + (float(hold_mid[k]) if hold_mid.has(k) else _gl_time_at(float(cum[mini(k * 16, ns - 1)])))
			gl_turns.append({"t0": maxf(tc - su * 0.5, 0.0), "t1": maxf(tc - su * 0.5, 0.0) + su, "d": float(g["d"])})
	gl_T = maxf(t_end, 1e-3)
	for t in gl_turns:
		gl_T = maxf(gl_T, float(t["t1"]))
	# R554: the hull moves along its nose while an end spin swings it; the sideways step that leaves is taken up along
	# the run, never past a corner the run rounds or pivots at
	if not gl_off0.is_empty() or not gl_off1.is_empty():
		var d_hi := float(cum[ns - 1])
		var d_lo := 0.0
		for k in range(1, n_pts - 1):
			if run["round"].has(k) or sharp.has(k):
				d_hi = minf(d_hi, float(cum[k * 16 - 8]))
				d_lo = maxf(d_lo, float(cum[k * 16 + 8]))
		# (the nose holds its spin through the take-up on a straight run; where the run weaves through off-centre hexes the
		# nose follows that weave as before once its spin is done)
		var weave_d: Array = []
		for k in run["weave"]:
			if _weaves(pts, int(k), int(k)):
				weave_d.append(float(cum[int(k) * 16]))
		if not gl_off0.is_empty():
			gl_off0["from"] = d_out
			gl_off0 = _gl_build_offset(gl_off0, true, d_hi)
			gl_cv0 = float(gl_off0["e1"])
			var spun := float((gl_off0["d"] as PackedFloat32Array)[-1])
			for wd: float in weave_d:
				if wd > spun and wd < gl_cv0:
					gl_cv0 = spun
		if not gl_off1.is_empty():
			gl_off1 = _gl_build_offset(gl_off1, false, d_lo)
			gl_cv1 = float(gl_off1["e0"])
			for wd: float in weave_d:
				if wd > gl_cv1 and wd < float(gl_off1["e1"]):
					gl_cv1 = float(gl_off1["e1"])
	gl_yaw0 = cur_yaw
	gl_final_yaw = la
	gl_motion_time = t_motion
	var obstacles: Array = opts.get("obstacles", [])
	if not obstacles.is_empty() or _gl_has_y:
		var ram_at := gl_tm0 + _gl_time_at(float(cum[maxi(0, ns - 17)])) if opts.get("charge", false) else INF
		var half: Vector3 = opts.get("clear_half", Vector3.ZERO)
		var centre := band_y + hull_lift
		var clear_obs: Array = ALT_BAND.mark_over_only(obstacles, cross_pts, half) if not cross_pts.is_empty() and not obstacles.is_empty() else obstacles
		var clearance := ALT_BAND.clearance_profile(_gl_clear_pose, gl_T, half, centre, clear_obs, ram_at, _gl_clear_pos,
			ALT_BAND.FLOOR_BAND - band_y)
		gl_clearance = clearance["height"]
		gl_clear_lead = float(clearance["lead"])
		if not gl_clearance.is_empty():
			gl_end_band = maxf(band_y + gl_clearance[-1], minf(band_y, ALT_BAND.FLOOR_BAND))
			# Give only the steep parts more time. A shared clock for the hull, rest
			# pose, jets and preview keeps both axes inside the same swept slice.
			var dt := (gl_T + 2.0 * gl_clear_lead) * unit_s / (gl_clearance.size() - 1)
			gl_clear_clock.append(0.0)
			for i in range(1, gl_clearance.size()):
				var dy := (gl_clearance[i] - gl_clearance[i - 1]) / TRIM_SPEED
				gl_clear_clock.append(gl_clear_clock[-1] + sqrt(dt * dt + dy * dy))


# one leg's distance along the curve on the time grid (from rest to rest between samples i0 and i1): cruise one hex a
# unit under the limits vl, accel-limited both ways (forward and backward passes), then the speed through a box filter
# twice over zero padding (the total distance is kept), so every push builds and fades instead of switching on and off
func _gl_leg(cum: PackedFloat32Array, vl: PackedFloat32Array, i0: int, i1: int, amax: float, tr: float) -> PackedFloat32Array:
	var n := i1 - i0 + 1
	var v := PackedFloat32Array()
	v.resize(n)
	for i in n:
		v[i] = vl[i0 + i]
	v[0] = 0.0
	var impact := _ram_run and i1 == cum.size() - 1
	v[n - 1] = gl_hexd if impact else 0.0
	for i in range(1, n):
		v[i] = minf(v[i], sqrt(v[i - 1] * v[i - 1] + 2.0 * amax * (float(cum[i0 + i]) - float(cum[i0 + i - 1]))))
	for i in range(n - 2, -1, -1):
		v[i] = minf(v[i], sqrt(v[i + 1] * v[i + 1] + 2.0 * amax * (float(cum[i0 + i + 1]) - float(cum[i0 + i]))))
	var ts := PackedFloat32Array()
	ts.resize(n)
	ts[0] = 0.0
	for i in range(1, n):
		var ds := float(cum[i0 + i]) - float(cum[i0 + i - 1])
		ts[i] = ts[i - 1] + (2.0 * ds / maxf(v[i] + v[i - 1], 1e-4) if ds > 1e-6 else 0.0)
	var t_raw: float = ts[n - 1]
	var dtg := gl_dtg
	var box := maxi(int(round(0.3 * tr / dtg)), 1)
	var pad := 2 * box + 2
	var m := int(ceil(t_raw / dtg)) + 1
	var vel := PackedFloat32Array()
	vel.resize(m + 2 * pad)
	var j := 0
	var d_prev := 0.0
	var d0 := float(cum[i0])
	var leg_len := float(cum[i1]) - d0
	for gi in m:
		var t := minf(gi * dtg, t_raw)
		while j < n - 2 and ts[j + 1] < t:
			j += 1
		var span := maxf(ts[mini(j + 1, n - 1)] - ts[j], 1e-6)
		var d := float(cum[i0 + j]) - d0 + (float(cum[i0 + mini(j + 1, n - 1)]) - float(cum[i0 + j])) * clampf((t - ts[j]) / span, 0.0, 1.0)
		if gi > 0:
			vel[pad + gi - 1] = (d - d_prev) / dtg
		d_prev = d
	# Continue through the fractional last sample and both filters. Cut at the
	# filter delay (box - 1), before any zero padding can brake the ram.
	if impact:
		for i in range(pad + m - 2, vel.size()):
			vel[i] = v[-1]
	for _pass in 2:
		var acc := 0.0
		var out := PackedFloat32Array()
		out.resize(vel.size())
		for i in vel.size():
			acc += vel[i]
			if i >= box:
				acc -= vel[i - box]
			out[i] = acc / box
		vel = out
	var first := vel.size()
	var last := -1
	for i in vel.size():
		if vel[i] > 1e-5:
			first = mini(first, i)
			last = i
	var res := PackedFloat32Array()
	res.append(0.0)
	if impact:
		last = pad + m - 2 + box - 1
	if last < first or leg_len <= 1e-5:
		return res
	var dsum := 0.0
	for i in range(first, last + 1):
		dsum += vel[i] * dtg
		res.append(dsum)
	var kd := leg_len / maxf(dsum, 1e-6)
	for i in res.size():
		res[i] = res[i] * kd
	return res


# motion time (units) at which the hull has gone d along the curve
func _gl_time_at(d: float) -> float:
	var lo := 0
	var hi := gl_ds.size() - 1
	if hi <= 0:
		return 0.0
	if d >= gl_ds[hi]:
		return hi * gl_dtg
	while hi - lo > 1:
		var mid := (lo + hi) >> 1
		if gl_ds[mid] < d:
			lo = mid
		else:
			hi = mid
	var span := maxf(gl_ds[hi] - gl_ds[lo], 1e-6)
	return (lo + clampf((d - gl_ds[lo]) / span, 0.0, 1.0)) * gl_dtg


func _gl_dist(t: float) -> float:
	var n := gl_ds.size()
	if n == 0:
		return 0.0
	var x := t / gl_dtg
	if x <= 0.0:
		return gl_ds[0]
	if x >= n - 1:
		return gl_ds[n - 1]
	var i := int(x)
	# a smooth read between grid points (Catmull-Rom), so the second difference the jets read is not stepped
	var f := x - i
	var a: float = gl_ds[maxi(i - 1, 0)]
	var b: float = gl_ds[i]
	var c: float = gl_ds[mini(i + 1, n - 1)]
	var e: float = gl_ds[mini(i + 2, n - 1)]
	if _ram_run and i == n - 2:
		e = 2.0 * c - b
	var d := 0.5 * ((2.0 * b) + (-a + c) * f + (2.0 * a - 5.0 * b + 4.0 * c - e) * f * f + (-a + 3.0 * b - 3.0 * c + e) * f * f * f)
	return clampf(d, b, c)


# Map elapsed time to the fractional sweep index. Harmonic means of the two
# adjacent speeds keep the clock monotone and continuous through each knot.
func _clear_index(p: float) -> float:
	var last := gl_clear_clock.size() - 1
	var t := clampf(p, 0.0, 1.0) * gl_clear_clock[last]
	var i := clampi(gl_clear_clock.bsearch(t) - 1, 0, last - 1)
	var dt := gl_clear_clock[i + 1] - gl_clear_clock[i]
	if dt <= 0.0:
		return float(i)
	var a := 2.0 * dt / (gl_clear_clock[i + 1] - gl_clear_clock[i - 1]) if i > 0 else 1.0
	var b := 2.0 * dt / (gl_clear_clock[i + 2] - gl_clear_clock[i]) if i + 1 < last else 1.0
	return i + cubic_interpolate(0.0, 1.0, 1.0 - 2.0 * a, 2.0 * b, (t - gl_clear_clock[i]) / dt)


func _gl_base_time(p: float) -> float:
	if not gl_clear_clock.is_empty():
		p = _clear_index(p) / (gl_clear_clock.size() - 1)
	return clampf(p * (gl_T + 2.0 * gl_clear_lead) - gl_clear_lead, 0.0, gl_T)


func _gl_pose(p: float) -> Array:
	var pose := _gl_base_pose(_gl_base_time(p))
	if not gl_clearance.is_empty():
		var pos: Vector3 = pose[0]
		pos.y = _gl_height(p)
		pose[0] = pos
	return pose


func glide_preview() -> PackedVector3Array:
	var points := PackedVector3Array()
	var count := maxi(ceili((gl_T + 2.0 * gl_clear_lead) * 60.0), 2)
	for i in count + 1:
		points.append(_gl_pose(float(i) / count)[0])
	return points


# Issue 2471: the drawn hull's rest pose during a glide (t on the glide clock, 0..gl_T): it leaves the old hex's rest
# pose over the first quarter and settles into the new one over the last, so the drawn hull never snaps.
func _gl_rest_at(t: float) -> Array:
	var u := clampf(t / maxf(gl_T, 1e-3), 0.0, 1.0)
	var out := 1.0 - smoothstep(0.0, 0.25, u)
	var into := smoothstep(0.75, 1.0, u)
	return [gl_start_rest_yaw * out + gl_end_rest_yaw * into, gl_start_rest_shift * out + gl_end_rest_shift * into,
		1.0 + (gl_start_rest_scale - 1.0) * out + (gl_end_rest_scale - 1.0) * into]


# The pose the clearance solver sweeps: the glide's rules pose plus the drawn rest pose at that moment, and the drawn
# scale (below 1 only while a hull drawn smaller to clear a solid hex eases in or out).
func _gl_clear_pose(t: float) -> Array:
	var tm := t - gl_tm0
	var distance := _gl_dist(tm)
	var pos: Vector3 = _gl_curve_at(distance) if gl_ds.size() > 0 else (_gl_smp[0] if not _gl_smp.is_empty() else (_gl_run["pts"][0] as Vector3))
	if gl_ds.is_empty():
		pos.y = lerpf(0.0, gl_end_band - band_y, smoothstep(0.0, gl_T, t))
	var byaw := gl_yaw0
	for tn in gl_turns:
		byaw += float(tn["d"]) * _spin((t - float(tn["t0"])) / maxf(float(tn["t1"]) - float(tn["t0"]), 1e-4))
	if (gl_nose_first or gl_cv0 > 0.0 or gl_cv1 < INF) and gl_ds.size() > 1:
		byaw = _gl_nose(byaw, distance, tm)
	var u := clampf(t / maxf(gl_T, 1e-3), 0.0, 1.0)
	var out := 1.0 - smoothstep(0.0, 0.25, u)
	var into := smoothstep(0.75, 1.0, u)
	var shift := gl_start_rest_shift * out + gl_end_rest_shift * into + foot_shift   # R497: a two-hex hull is drawn half a hex ahead of its stern
	if shift.x != 0.0 or shift.z != 0.0:
		var cy := cos(byaw)
		var sy := sin(byaw)
		pos.x += cy * shift.x + sy * shift.z
		pos.z += -sy * shift.x + cy * shift.z
	pos.y += shift.y
	return [pos, byaw + gl_start_rest_yaw * out + gl_end_rest_yaw * into,
		1.0 + (gl_start_rest_scale - 1.0) * out + (gl_end_rest_scale - 1.0) * into]


# Fast position-only query for AltitudeBand broadphase (skips _gl_turns and _gl_nose when far from obstacles).
# Returns [unshifted_pos, shift_bound, scale, max_turn_rate] where shift_bound >= |(rest_shift(t) + foot_shift)_xz|
# and max_turn_rate (rad/s, or INF to fall back to PI) bounds |d(yaw)/dt| across any 45 Hz slice touching t.
func _gl_clear_pos(t: float) -> Array:
	var tm := t - gl_tm0
	var has_motion := gl_ds.size() > 0
	var dist := _gl_dist(tm) if has_motion else 0.0
	var pos: Vector3 = _gl_curve_at(dist) if has_motion else (_gl_smp[0] if not _gl_smp.is_empty() else (_gl_run["pts"][0] as Vector3))
	if not has_motion:
		pos.y = lerpf(0.0, gl_end_band - band_y, smoothstep(0.0, gl_T, t))
	var u := clampf(t / maxf(gl_T, 1e-3), 0.0, 1.0)
	var out := 1.0 - smoothstep(0.0, 0.25, u)
	var into := smoothstep(0.75, 1.0, u)
	var rshift := gl_start_rest_shift * out + gl_end_rest_shift * into
	pos.y += rshift.y + foot_shift.y
	var shift_bound := Vector2(rshift.x, rshift.z).length() + Vector2(foot_shift.x, foot_shift.z).length()
	var scale := 1.0 + (gl_start_rest_scale - 1.0) * out + (gl_end_rest_scale - 1.0) * into
	return [pos, shift_bound, scale, _gl_turn_rate_bound(t, tm)]


# Conservative upper bound on |d(yaw)/dt| (rad/s) across [t - 0.03, t + 0.03] (wider than any 45 Hz slice dt <= 0.0223).
# Returns INF (clamped to PI in AltitudeBand) whenever _gl_nose could bend the heading.
func _gl_turn_rate_bound(t: float, tm: float) -> float:
	const PAD_T := 0.03
	var rate := 0.0
	var vmax := 1.0 / maxf(1.0 - gl_ta, 0.1)
	for tn in gl_turns:
		var t0 := float(tn["t0"])
		var t1 := float(tn["t1"])
		if t >= t0 - PAD_T and t <= t1 + PAD_T:
			rate += absf(float(tn["d"])) * vmax / maxf(t1 - t0, 1e-4)
	if gl_start_rest_yaw != 0.0 or gl_end_rest_yaw != 0.0:
		rate += maxf(absf(gl_start_rest_yaw), absf(gl_end_rest_yaw)) * 6.0 / maxf(gl_T, 1e-3)
	if (gl_cv0 > 0.0 or gl_cv1 < INF) and gl_ds.size() > 1:
		# R554: an end turn's path is offset and its nose handed over to the follow: bound it like any bent heading
		var ec := gl_hexd * (0.012 + GL_NOSE_BLEND)
		if _gl_dist(tm - PAD_T) - ec < gl_cv0 or _gl_dist(tm + PAD_T) + ec > gl_cv1:
			return INF
	if not gl_nose_first or gl_ds.size() <= 1:
		return rate
	if not _gl_is_round:
		return INF
	var e := gl_hexd * 0.012
	var d_lo := _gl_dist(tm - PAD_T) - e
	var d_hi := _gl_dist(tm + PAD_T) + e
	if d_lo <= 0.0 or d_hi >= _gl_len:
		return INF
	for sd in _gl_sharp_d:
		if sd >= d_lo and sd <= d_hi:
			return INF
	var s_lo := _gl_seg_at(d_lo)
	var s_hi := _gl_seg_at(d_hi)
	if s_lo != s_hi or s_lo < 0 or s_lo >= _gl_seg.size():
		return INF
	if _gl_powered[s_lo] == 0:
		return rate
	var seg: Array = _gl_seg[s_lo]
	if bool(seg[5]):
		return INF
	var seg_base := s_lo * 16
	var first_idx := seg_base + ceili(float(seg[0]) * 16.0)
	var last_idx := seg_base + floori(float(seg[1]) * 16.0)
	if first_idx >= last_idx or d_lo <= _gl_cum[first_idx] or d_hi >= _gl_cum[last_idx]:
		return INF
	var h := 2.0 * gl_dtg
	var inv := 1.0 / (2.0 * h * maxf(gl_hexd, 1e-4))
	if (_gl_dist(tm - PAD_T + h) - _gl_dist(tm - PAD_T - h)) * inv < 0.40:
		return INF
	if (_gl_dist(tm + h) - _gl_dist(tm - h)) * inv < 0.40:
		return INF
	if (_gl_dist(tm + PAD_T + h) - _gl_dist(tm + PAD_T - h)) * inv < 0.40:
		return INF
	return rate + deg_to_rad(4.0) / PAD_T


func _gl_seg_at(d: float) -> int:
	var last := _gl_cum.size() - 1
	if last < 16 or d < 0.0 or d > _gl_cum[last]:
		return -1
	var lo := _gl_cum_idx
	if lo >= last:
		lo = last - 1
	if _gl_cum[lo] > d:
		if lo > 0 and _gl_cum[lo - 1] <= d:
			lo -= 1
		else:
			lo = 0
	var hi: int
	if lo + 1 <= last and _gl_cum[lo + 1] >= d:
		hi = lo + 1
	elif lo + 2 <= last and _gl_cum[lo + 2] >= d:
		lo += 1
		hi = lo + 1
	else:
		hi = last
		while hi - lo > 1:
			var mid := (lo + hi) >> 1
			if _gl_cum[mid] < d:
				lo = mid
			else:
				hi = mid
	return lo >> 4


func _gl_curve_at(d: float) -> Vector3:
	if d <= 0.0:
		return _gl_smp[0]
	var last := _gl_cum.size() - 1
	if d >= _gl_cum[last]:
		return _gl_smp[last]
	var lo := _gl_cum_idx
	if lo >= last:
		lo = last - 1
	if _gl_cum[lo] > d:
		if lo > 0 and _gl_cum[lo - 1] <= d:
			lo -= 1
		else:
			lo = 0
	var hi: int
	if lo + 1 <= last and _gl_cum[lo + 1] >= d:
		hi = lo + 1
	elif lo + 2 <= last and _gl_cum[lo + 2] >= d:
		lo += 1
		hi = lo + 1
	else:
		hi = last
		while hi - lo > 1:
			var mid := (lo + hi) >> 1
			if _gl_cum[mid] < d:
				lo = mid
			else:
				hi = mid
	_gl_cum_idx = lo
	var span := maxf(_gl_cum[hi] - _gl_cum[lo], 1e-5)
	var f := clampf((d - _gl_cum[lo]) / span, 0.0, 1.0)
	var p := _run_point_pre(_gl_is_round, _gl_seg[lo >> 4], (float(lo & 15) + f) * 0.0625)
	if not gl_off0.is_empty() and d < float(gl_off0["e1"]):
		p += _gl_off_at(gl_off0, d)
	if not gl_off1.is_empty() and d > float(gl_off1["e0"]):
		p += _gl_off_at(gl_off1, d)
	return p


func _gl_base_pose(t: float) -> Array:
	# the travel runs on its own clock from gl_tm0 (it is not stretched over the spins: a turn first, then the burn)
	var distance := _gl_dist(t - gl_tm0)
	var pos: Vector3 = _gl_curve_at(distance) if gl_ds.size() > 0 else (_gl_smp[0] if not _gl_smp.is_empty() else (_gl_run["pts"][0] as Vector3))
	if gl_ds.is_empty():
		pos.y = lerpf(0.0, gl_end_band - band_y, smoothstep(0.0, gl_T, t))
	var yaw := gl_yaw0
	for tn in gl_turns:
		yaw += float(tn["d"]) * _spin((t - float(tn["t0"])) / maxf(float(tn["t1"]) - float(tn["t0"]), 1e-4))
	if (gl_nose_first or gl_cv0 > 0.0 or gl_cv1 < INF) and gl_ds.size() > 1:
		yaw = _gl_nose(yaw, distance, t - gl_tm0)
	return [pos, yaw]


# Keep the nose on the flown tangent at speed. Near rest the authored turn takes over.
# Side and retro legs keep their authored heading all the way through.
func _gl_nose(yaw: float, dist: float, tm: float) -> float:
	if dist < gl_cv0 or dist > gl_cv1:
		# R554: through a gentle end turn the nose is its own spin: it never swings past the run's heading or the final
		# facing, and the hull's course follows it (_gl_build_offset)
		return yaw
	if not gl_nose_first:
		return yaw
	# (the follow below fades in after an end turn's held spin and out before one, over a short stretch, so the nose
	# never jumps between them where the run weaves)
	var k := 1.0
	if gl_cv0 > 0.0:
		k = smoothstep(gl_cv0, gl_cv0 + GL_NOSE_BLEND * gl_hexd, dist)
	if gl_cv1 < INF:
		k = minf(k, 1.0 - smoothstep(gl_cv1 - GL_NOSE_BLEND * gl_hexd, gl_cv1, dist))
	if k <= 0.0:
		return yaw
	return yaw + angle_difference(yaw, _gl_follow(yaw, dist, tm)) * k


# issue 1581: the nose on a nose-first run follows the flown tangent at speed (a 2 degree dead band; near rest the
# authored turn takes over)
func _gl_follow(yaw: float, dist: float, tm: float) -> float:
	var h := 2.0 * gl_dtg
	var sp := (_gl_dist(tm + h) - _gl_dist(tm - h)) / (2.0 * h) / maxf(gl_hexd, 1e-4)
	# Blend the final facing into the slow end of the brake, not just the last few frames.
	var w := smoothstep(0.0, 0.30, sp)
	if w <= 0.0:
		return yaw
	if not _gl_powered_at(dist):
		return yaw
	var lo := 0.0
	var hi := _gl_len
	for sd in _gl_sharp_d:
		if sd <= dist:
			lo = maxf(lo, sd)
		else:
			hi = minf(hi, sd)
	var e := gl_hexd * 0.012
	var tg := _gl_curve_at(minf(dist + e, hi)) - _gl_curve_at(maxf(dist - e, lo))
	if Vector2(tg.x, tg.z).length_squared() < 1e-8:
		return yaw
	var a := angle_difference(yaw, atan2(-tg.z, tg.x))
	# A powered leg can retrace its own hexes. Arc speed stays positive even
	# when the tangent points astern. Fade steering from one facing off to
	# abeam so only the timed spin turns the nose while backing up.
	w *= 1.0 - smoothstep(PI / 3.0, PI / 2.0, absf(a))
	return yaw + (a - clampf(a, -deg_to_rad(2.0), deg_to_rad(2.0))) * w


# R554: an end turn's path offset. The motion is sampled on its own grid: while the end spin swings the nose, the hull
# moves along the nose (its course is the nose's heading, measured from the run's heading), and the sideways and along-run
# step that leaves is taken up at a shallow angle (_ease_flat): an opening turn's from where the hull picks up past its
# creep to GL_OFF_EASE hexes past the spin, a closing turn's from GL_OFF_EASE hexes before its spin to the end point (so
# the move still ends exactly on its hex). The table holds [distance, along, sideways] per motion sample.
func _gl_build_offset(o: Dictionary, opening: bool, d_lim: float) -> Dictionary:
	var t0 := float(o["t0"])
	var t1 := maxf(float(o["t1"]), t0 + 1e-4)
	var gd := float(o["d"])
	var yaw := float(o["yaw"])
	var u := Vector3(cos(yaw), 0.0, -sin(yaw))
	var dd := PackedFloat32Array()
	var aa := PackedFloat32Array()
	var yy := PackedFloat32Array()
	var len_ := float(_gl_cum[_gl_cum.size() - 1])
	# the nose's heading off the run (radians) at a motion sample
	var th := func(i: int) -> float:
		var p := _spin((gl_tm0 + i * gl_dtg - t0) / (t1 - t0))
		return -gd * (1.0 - p) if opening else gd * p
	var n_s := gl_ds.size()
	if opening:
		var i1 := n_s - 1
		for i in n_s:
			if gl_tm0 + i * gl_dtg >= t1:
				i1 = i
				break
		var a := 0.0
		var y := 0.0
		dd.append(0.0)
		aa.append(0.0)
		yy.append(0.0)
		for i in range(1, i1 + 1):
			var step := gl_ds[i] - gl_ds[i - 1]
			var m := (float(th.call(i)) + float(th.call(i - 1))) * 0.5
			a += step * (cos(m) - 1.0)
			y += step * sin(m)
			dd.append(gl_ds[i])
			aa.append(a)
			yy.append(y)
		# (the step is taken up from where the hull picks up past its creep, while the nose finishes its swing, to
		# GL_OFF_EASE hexes past the spin's end)
		var ds1 := gl_ds[i1]
		var e1 := minf(ds1 + GL_OFF_EASE * gl_hexd, maxf(d_lim, ds1 + 0.25 * gl_hexd))
		e1 = minf(e1, len_)
		var e0 := clampf(float(o.get("from", ds1)), 0.0, ds1)
		return {"d": dd, "a": aa, "y": yy, "u": u, "e0": e0, "e1": maxf(e1, e0 + 1e-4), "open": true}
	var i0 := n_s - 1
	for i in n_s:
		if gl_tm0 + i * gl_dtg >= t0:
			i0 = i
			break
	# integrate back from the end point (the hull arrives there exactly)
	var a := 0.0
	var y := 0.0
	var rd := PackedFloat32Array([gl_ds[n_s - 1]])
	var ra := PackedFloat32Array([0.0])
	var ry := PackedFloat32Array([0.0])
	for i in range(n_s - 1, i0, -1):
		var step := gl_ds[i] - gl_ds[i - 1]
		var m := (float(th.call(i)) + float(th.call(i - 1))) * 0.5
		a -= step * (cos(m) - 1.0)
		y -= step * sin(m)
		rd.append(gl_ds[i - 1])
		ra.append(a)
		ry.append(y)
	rd.reverse()
	ra.reverse()
	ry.reverse()
	var e1 := gl_ds[i0]
	var e0 := maxf(e1 - GL_OFF_EASE * gl_hexd, minf(d_lim, e1 - 0.25 * gl_hexd))
	e0 = maxf(e0, 0.0)
	return {"d": rd, "a": ra, "y": ry, "u": u, "e0": minf(e0, e1 - 1e-4), "e1": e1, "open": false, "end": gl_ds[n_s - 1]}


# a real bend in the run's chords at any point k0..k1 (an off-centre weave, not a straight run of hex centres)
static func _weaves(pts: Array, k0: int, k1: int) -> bool:
	for k in range(maxi(k0, 1), mini(k1, pts.size() - 2) + 1):
		var w_in: Vector3 = (pts[k] as Vector3) - (pts[k - 1] as Vector3)
		var w_out: Vector3 = (pts[k + 1] as Vector3) - (pts[k] as Vector3)
		w_in.y = 0.0
		w_out.y = 0.0
		if w_in.length() > 1e-4 and w_out.length() > 1e-4 and w_in.angle_to(w_out) > 0.05:
			return true
	return false


# 0 to 1 with the flattest top slope that still starts and ends at rest (a sine ramp over the first and last quarter, a
# steady slope between): an end turn's sideways step is taken up at the shallowest course angle the run allows
func _ease_flat(x: float) -> float:
	const R := 0.25
	if x <= 0.0:
		return 0.0
	if x >= 1.0:
		return 1.0
	if x > 0.5:
		return 1.0 - _ease_flat(1.0 - x)
	var w := 0.5 * (x - R / PI * sin(PI * x / R)) if x < R else R * 0.5 + (x - R)
	return w / (1.0 - R)


func _gl_off_at(o: Dictionary, d: float) -> Vector3:
	var e0 := float(o["e0"])
	var e1 := float(o["e1"])
	var dd: PackedFloat32Array = o["d"]
	var aa: PackedFloat32Array = o["a"]
	var yy: PackedFloat32Array = o["y"]
	var a := 0.0
	var y := 0.0
	if bool(o["open"]):
		if d >= e1:
			return Vector3.ZERO
		if d >= dd[dd.size() - 1]:
			a = aa[aa.size() - 1]
			y = yy[yy.size() - 1]
		else:
			var j := clampi(dd.bsearch(d, true), 1, dd.size() - 1)
			var f := clampf((d - dd[j - 1]) / maxf(dd[j] - dd[j - 1], 1e-6), 0.0, 1.0)
			a = lerpf(aa[j - 1], aa[j], f)
			y = lerpf(yy[j - 1], yy[j], f)
		if d > e0:
			var k := _ease_flat((d - e0) / (e1 - e0))
			a -= aa[aa.size() - 1] * k
			y -= yy[yy.size() - 1] * k
	else:
		if d <= e0:
			return Vector3.ZERO
		if d <= dd[0]:
			a = aa[0]
			y = yy[0]
		else:
			var j := clampi(dd.bsearch(d, true), 1, dd.size() - 1)
			var f := clampf((d - dd[j - 1]) / maxf(dd[j] - dd[j - 1], 1e-6), 0.0, 1.0)
			a = lerpf(aa[j - 1], aa[j], f)
			y = lerpf(yy[j - 1], yy[j], f)
		# (taken up from e0 right to the end point, through the closing swing too, at the shallowest angle)
		var k := 1.0 - _ease_flat((d - e0) / maxf(float(o["end"]) - e0, 1e-4))
		a -= aa[0] * k
		y -= yy[0] * k
	var u: Vector3 = o["u"]
	return u * a + Vector3(u.z, 0.0, -u.x) * y


func _gl_powered_at(dist: float) -> bool:
	var k := 0
	var n := _gl_powered.size()
	while k + 1 < n and dist > _gl_cum[(k + 1) * 16]:
		k += 1
	return k < n and _gl_powered[k] == 1


# a spin over its window: the couple builds the spin over gl_ta of it (a heavier hull longer), it coasts, the
# counter-couple bleeds it over the same share (sine ramps: the spin never snaps on or off)
func _spin(x: float) -> float:
	if x <= 0.0:
		return 0.0
	if x >= 1.0:
		return 1.0
	var ta := gl_ta
	var vmax := 1.0 / (1.0 - ta)
	if x < ta:
		return vmax * (x * 0.5 - ta / (2.0 * PI) * sin(PI * x / ta))
	if x > 1.0 - ta:
		var q := 1.0 - x
		return 1.0 - vmax * (q * 0.5 - ta / (2.0 * PI) * sin(PI * q / ta))
	return vmax * (ta * 0.5 + (x - ta))


# pose, velocity and acceleration (per unit of move time fraction), yaw rate and yaw acceleration at p
func _gl_deriv(p: float) -> Array:
	var e := 1.0 / 400.0
	var a0: Array = _gl_pose(maxf(p - e, 0.0))
	var a1: Array = _gl_pose(p)
	var a2: Array = _gl_pose(minf(p + e, 1.0))
	var v: Vector3 = ((a2[0] as Vector3) - (a0[0] as Vector3)) / (2.0 * e)
	var ac: Vector3 = ((a2[0] as Vector3) - 2.0 * (a1[0] as Vector3) + (a0[0] as Vector3)) / (e * e)
	v.y = 0.0
	ac.y = 0.0
	var yv := (float(a2[1]) - float(a0[1])) / (2.0 * e)
	var ya := (float(a2[1]) - 2.0 * float(a1[1]) + float(a0[1])) / (e * e)
	return [a1, v, ac, yv, ya]

# the hull's velocity and acceleration (timeline units) for the jets: from the smooth speed profile along the path (its
# first and second differences over a few grid steps) and the bend of the curve, not from the second difference of the
# position (that carries the curve's arc-length ripple and lit the jets at random while cruising)
func _gl_force(p: float) -> Array:
	if gl_ds.size() < 2:
		return [Vector3.ZERO, Vector3.ZERO]
	var tm := _gl_base_time(p) - gl_tm0
	var h := 3.0 * gl_dtg
	var s0 := _gl_dist(tm - h)
	var s1 := _gl_dist(tm)
	var s2 := _gl_dist(tm + h)
	if _ram_run and tm + h > gl_motion_time:
		# A centred difference clamped to the last sample invents a brake at impact.
		s2 += (tm + h - gl_motion_time) * (gl_ds[-1] - gl_ds[-2]) / gl_dtg
	var sp := (s2 - s0) / (2.0 * h)
	var spp := (s2 - 2.0 * s1 + s0) / (h * h)
	if sp == 0.0 and spp == 0.0:
		return [Vector3.ZERO, Vector3.ZERO]
	var dl := gl_hexd * 0.12
	var t0 := _gl_tan(clampf(s1 - dl, 0.0, _gl_len))
	var t1 := _gl_tan(clampf(s1, 0.0, _gl_len))
	var t2 := _gl_tan(clampf(s1 + dl, 0.0, _gl_len))
	var bend := (t2 - t0) / (2.0 * dl)
	return [t1 * sp, t1 * spp + bend * sp * sp]


func _gl_tan(d: float) -> Vector3:
	var e := gl_hexd * 0.05
	var v := _gl_curve_at(minf(d + e, _gl_len)) - _gl_curve_at(maxf(d - e, 0.0))
	v.y = 0.0
	return v.normalized() if v.length() > 1e-6 else Vector3.ZERO


func _gl_yaw_acc(p: float) -> float:
	var t := _gl_base_time(p)
	var a := 0.0
	for tn in gl_turns:
		var w := maxf(float(tn["t1"]) - float(tn["t0"]), 1e-4)
		var x := (t - float(tn["t0"])) / w
		if x > 0.0 and x < 1.0:
			var ta := gl_ta
			var vmax := 1.0 / (1.0 - ta)
			# the spin's acceleration (per unit of its window, squared): a sine pulse up over ta, down over the last ta
			if x < ta:
				a += float(tn["d"]) * vmax * 0.5 * PI / ta * sin(PI * x / ta) / (w * w)
			elif x > 1.0 - ta:
				a -= float(tn["d"]) * vmax * 0.5 * PI / ta * sin(PI * (1.0 - x) / ta) / (w * w)
	return a


func _gl_height(p: float) -> float:
	if not gl_clearance.is_empty():
		var x := _clear_index(p)
		var i := mini(int(x), gl_clearance.size() - 2)
		# Monotone cubic tangents keep the jets and nose smooth without overshooting a safe slice.
		var a := gl_clearance[i]
		var b := gl_clearance[i + 1]
		var left := a - gl_clearance[maxi(i - 1, 0)]
		var right := gl_clearance[mini(i + 2, gl_clearance.size() - 1)] - b
		var d := b - a
		var m0 := 2.0 * left * d / (left + d) if left * d > 0.0 else 0.0
		var m1 := 2.0 * right * d / (right + d) if right * d > 0.0 else 0.0
		return Vector3(0.0, cubic_interpolate(a, b, b - 2.0 * m0, a + 2.0 * m1, x - i), 0.0).y
	if not _gl_has_y:
		return 0.0
	var t := _gl_base_time(p)
	if gl_ds.is_empty():
		return Vector3(0.0, lerpf(0.0, gl_end_band - band_y, smoothstep(0.0, gl_T, t)), 0.0).y
	return _gl_curve_at(_gl_dist(t - gl_tm0)).y


# the hull's vertical acceleration (timeline units) at p: what the dorsal and ventral jets push against over an obstacle
func _gl_vacc(p: float) -> float:
	if gl_clearance.is_empty() and not _gl_has_y:
		return 0.0
	var e := 1.0 / 240.0
	var y0 := _gl_height(maxf(p - e, 0.0))
	var y1 := _gl_height(p)
	var y2 := _gl_height(minf(p + e, 1.0))
	return (y2 - 2.0 * y1 + y0) / (e * e)


# issue 1581: the turning jets as a share of each spin's own push (not of the move's hardest one), so the small last turn
# of a move still opens with one crisp pair and is killed by the opposite pair (Nov 21 audit: faint puffs at r 170).
# A spin under about 10 degrees fires softer.
func _gl_turn_level(p: float) -> float:
	var t := _gl_base_time(p)
	var lv := 0.0
	for tn in gl_turns:
		var w := maxf(float(tn["t1"]) - float(tn["t0"]), 1e-4)
		var x := (t - float(tn["t0"])) / w
		if x <= 0.0 or x >= 1.0:
			continue
		var d := float(tn["d"])
		var k := clampf(absf(d) / 0.35, 0.45, 1.0) * signf(d)
		var ta := gl_ta
		if x < ta:
			lv += k * sin(PI * x / ta)
		elif x > 1.0 - ta:
			lv -= k * sin(PI * (1.0 - x) / ta)
	return clampf(lv, -1.0, 1.0)


func _glide_step(dt: float) -> void:
	var dts := dt / maxf(speed_k, 0.05)   # Enter or Space hurries a move already under way
	gl_p = minf(gl_p + dts / path_dur, 1.0)
	if gl_p >= 1.0:
		if _ram_run:
			thrust = 0.95
			drive_cold = false
			jet_retro = 0.0
			jet_aft = 0.0
		position = _gl_run["pts"][-1]
		position.y = 0.0
		set_band(gl_end_band)
		cur_yaw = gl_final_yaw
		rotation.y = cur_yaw
		path_dur = 0.0
		glide = false
		rest_yaw = gl_end_rest_yaw   # issue 2471: the rest pose the battle solved for the end hex (eases in)
		rest_shift = gl_end_rest_shift
		rest_scale = gl_end_rest_scale
		_vel = Vector3.ZERO
		_acc = Vector3.ZERO
		_yaw_v = 0.0
		_yaw_a = 0.0
		return
	var d: Array = _gl_deriv(gl_p)
	position = (d[0] as Array)[0]
	cur_yaw = float((d[0] as Array)[1])
	rotation.y = cur_yaw
	_vel = (d[1] as Vector3) / path_dur
	_acc = (d[2] as Vector3) / (path_dur * path_dur)
	_yaw_v = float(d[3]) / path_dur
	_yaw_a = float(d[4]) / (path_dur * path_dur)
	_prev_pos = position
	_prev_yaw = cur_yaw
	if squad_kind.is_empty():
		_glide_thrusters(d, dts)


# The drive and the jets, from the forces on the hull (+x is the bow). All in the ship's own frame, each as a share of
# this move's hardest push, each level eased (JET_K) so nothing lights or dies in one frame:
#   main drive: forward push while the hull is not backing (a hard burn), and a low hot glow while it coasts;
#   retro jets at the bow: backward push (braking, or setting off on a back-off);
#   aft jets: forward push while the hull backs (stopping a back-off; the main drive stays low);
#   side jets, a matched bow and stern pair: sideways push (slides, the drift at a dogleg);
#   turning jets, bow one way and stern the other: spin acceleration (one pair starts a turn, the opposite pair stops it).
func _glide_thrusters(d: Array, dts: float) -> void:
	for k in _puff_cd.keys():
		_puff_cd[k] = float(_puff_cd[k]) - dts
	var yw := float((d[0] as Array)[1])
	var bow := Vector3(cos(yw), 0, -sin(yw))
	var stb := Vector3(sin(yw), 0, cos(yw))       # the ship's +z
	var fo := _gl_force(gl_p)
	var v: Vector3 = fo[0]
	var a: Vector3 = fo[1]
	var ak := 1.0 / maxf(gl_apk, 1e-4)
	var fwd := a.dot(bow) * ak
	_move_push = clampf(fwd, -1.0, 1.0)
	var lat := a.dot(stb) * ak
	var v_fwd := v.dot(bow) / maxf(gl_vpk, 1e-4)
	var backing := v_fwd < -0.05
	var turn := _gl_turn_level(gl_p)
	var e := 1.0 - exp(-dts * JET_K)
	# issue 1581, main drive discipline: the drive pushes only along the nose. A push more than about 20 degrees off it (a
	# one-hex sidestep, the forward half of a diagonal slide) is the aft jets' work, and a move flown on thrusters never
	# lights the drive (Nov 21 clips: a dreadnought's one-hex sidestep fired the drive at 0.49 sliding 60 degrees off-nose)
	var align := a.dot(bow) / maxf(a.length(), 1e-5)
	var on_nose := 0.0 if (backing or gl_thr_only) else smoothstep(0.86, 0.96, align)
	var burn := clampf(fwd, 0.0, 1.0) * on_nose
	var tm := _gl_base_time(gl_p)
	# the ignition beat: the nozzles flare before the hull moves (the motion starts at gl_tm0). A timed flash, started on
	# the first frame that reaches its window and played for its own length, so no frame rate or hurry can step over it
	# (OpenAI review F5)
	var ign_s := gl_ign_u / maxf(gl_T + 2.0 * gl_clear_lead, 1e-4) * path_dur
	if gl_ign_u > 0.0 and _ign_t < 0.0 and tm > gl_tm0 - gl_ign_u:
		_ign_t = 0.0
	elif _ign_t >= 0.0:
		_ign_t += dts
	var igniting := _ign_t >= 0.0 and _ign_t < maxf(ign_s, 0.06)
	if igniting:
		burn = maxf(burn, 0.85 * smoothstep(0.0, 0.65 * maxf(ign_s, 0.06), _ign_t + dts))
	var braking := fwd < -0.08 and not backing
	# the coast glow follows the forward part of the speed: a ship sliding sideways, backing or braking is not coasting
	# on its drive (issue 1581: braking cuts the drive cold, so no bright core or trail lingers while the retros fire)
	# (OpenAI review F9: the coast glow reads the velocity's direction, not the push's, which is undefined at cruise)
	var v_align := v.dot(bow) / maxf(v.length(), 1e-5)
	var coast := 0.0 if (braking or gl_thr_only or backing) else GL_COAST * smoothstep(0.0, 0.3, maxf(v_fwd, 0.0)) * smoothstep(0.86, 0.96, v_align)
	var want := maxf(burn, coast)
	if _ram_run and tm >= gl_tm0:
		want = maxf(want, 0.80)
	thrust = lerpf(thrust, want, 1.0 - exp(-dts * (8.0 if want > thrust else (14.0 if braking else 5.0))))
	drive_cold = want <= 0.0 and thrust < 0.08 and not igniting
	# retro jets flash in fast at the start of braking (issue 1581), then follow the push
	var rw := clampf(-fwd, 0.0, 1.0)
	jet_retro = lerpf(jet_retro, rw, (1.0 - exp(-dts * 18.0)) if rw > jet_retro else e)
	jet_aft = lerpf(jet_aft, clampf(fwd, 0.0, 1.0) * (1.0 - on_nose) if not igniting else 0.0, e)
	if _ram_run:
		var left := (1.0 - gl_p) * path_dur * speed_k
		thrust = maxf(thrust, 0.95 * smoothstep(0.0, 0.18, 0.48 - left))
		if left <= 0.30 + 1e-6:
			drive_cold = false
			jet_retro = 0.0
			jet_aft = 0.0
	# fewer, clearer jets: while the turning pair works, the side pair stays quiet
	jet_side = lerpf(jet_side, clampf(lat, -1.0, 1.0) * (1.0 - clampf(absf(turn), 0.0, 1.0)), e)
	jet_turn = lerpf(jet_turn, turn, 1.0 - exp(-dts * 16.0))
	# issue 1581: dorsal and ventral jets lift the hull over a rock or ease it under a ship, and catch it again
	var vy := _gl_vacc(gl_p) / gl_vypk if gl_vypk > 1e-4 else 0.0
	jet_lift = lerpf(jet_lift, clampf(vy, -1.0, 1.0), e)
	# The trim nod is independent of the roll into a moving bend.
	var hard := clampf(fwd, -1.0, 1.0) * maxf(on_nose, 1.0 if braking else 0.0)
	var nk := deg_to_rad(lerpf(GL_NOD[0], GL_NOD[1], clampf(mass / 1.25, 0.0, 1.0)))
	var trim := hard * nk * 0.6
	if not gl_clearance.is_empty():
		var rise := (_gl_height(gl_p + 0.01) - _gl_height(gl_p - 0.01)) / (0.02 * path_dur)
		trim = clampf(trim * 0.35 + deg_to_rad(1.0) * rise / TRIM_SPEED, -deg_to_rad(TRIM_LIMIT), deg_to_rad(TRIM_LIMIT))
	nod = 0.0 if calm else lerpf(nod, trim, 1.0 - exp(-dts * 3.0))
	var bank_target := 0.0
	var distance := _gl_dist(tm - gl_tm0)
	var can_bank := not calm and not gl_thr_only and not backing and gl_bank_limit > 0.0 and _gl_powered_at(distance)
	if can_bank and v_fwd > 0.05:
		for span: Vector2 in _gl_run["bank_ranges"]:
			# Only rounded junctions between two powered legs get a roll.
			if distance >= span.x and distance <= span.y:
				var bend := a.dot(Vector3(-v.z, 0.0, v.x).normalized())
				bank_target = gl_bank_limit * clampf(bend / maxf(gl_hexd * 0.3, 0.01), -1.0, 1.0)
				break
	bank = lerpf(bank, bank_target * smoothstep(0.05, 0.25, v_fwd), e) if can_bank else 0.0


func _emit_glide_jets() -> void:
	if jet_retro > JET_ON:
		_emit_jet("retro", _retro_puffs.bind(jet_retro))
	if jet_aft > JET_ON:
		_emit_jet("aft", _aft_puffs.bind(jet_aft))
	if absf(jet_side) > JET_ON:
		_emit_jet("side", _side_puffs.bind(signf(jet_side), absf(jet_side)))
	if absf(jet_turn) > JET_ON:
		_emit_jet("couple", _couple_puffs.bind(signf(jet_turn), absf(jet_turn)))
	if absf(jet_lift) > JET_ON:
		_emit_jet("lift", _jets.bind("lift", signf(jet_lift), absf(jet_lift)))


# a jet under way is a stream of puffs: one every 0.07 s (a capital's every 0.1 s, longer and bigger)
func _emit_jet(kind: String, f: Callable) -> void:
	if float(_puff_cd.get(kind, 0.0)) > 0.0:
		return
	# keep the fraction of the interval this frame overshot, so the stream's rate does not depend on the frame rate
	# (OpenAI review F5); a jet that was idle starts fresh
	var iv := lerpf(0.07, 0.1, clampf(mass / MASS_MAX, 0.0, 1.0))
	_puff_cd[kind] = maxf(float(_puff_cd.get(kind, 0.0)), -iv) + iv
	f.call()


func snap_to(p: Vector3, yaw: float) -> void:
	_cancel_move_pose()
	_ram_run = false
	_ram_gap = Callable()
	_ram_hit_at = INF
	_ram_offset = Vector3.ZERO
	path_dur = 0.0
	rest_yaw = 0.0   # issue 2471: a new hex or facing needs a new rest pose (the battle solves it next)
	rest_shift = Vector3.ZERO
	rest_scale = 1.0
	glide = false
	bank = 0.0
	segs = []
	path_yaws = []
	_yaw_v = 0.0
	position = p
	_prev_pos = p
	cur_yaw = yaw
	rotation.y = yaw
	if critical_mark != null:
		_sync_critical_mark_pose()
	restore_wing_craft()


# ---------------------------------------------------------------- RCS jets: short directional cone jets on the hull
# (cone jets stay anchored to their hull nozzle as the ship moves and turns)
# Issue 370 (R150, RULEBOOK 6.7): each jet starts on the ship. The spot each one is named by below (a station along the
# length, a side, from the fitted box) only aims: the attach point service (fx/fx_hull.gd jet) gives the authored hp_rcs
# nearest it, else the plating a ray finds on that side at that station, else no puff (logged and counted). Before
# this, the puff sat at the box spot itself, which on the barge and other hulls that do not fill their box is empty space.
func _couple_puffs(sgn: float, k: float) -> void:
	_jets("couple", sgn, k)


func _retro_puffs(k: float) -> void:
	_jets("retro", 1.0, k)


func _aft_puffs(k: float) -> void:
	_jets("aft", 1.0, k)


func _side_puffs(sgn: float, k: float) -> void:
	_jets("side", sgn, k)


func _jets(kind: String, sgn: float, k: float) -> void:
	# A side push can resolve both aims to the same installed pod.
	var fired := {}
	for j in jet_aims(kind, sgn, L, half_w, half_h):
		_puff(_jet_aim_in_view(j[0]), j[1], k * float(j[3]), j[2], fired)


func _jet_aim_in_view(aim: Vector3) -> Vector3:
	return aim + foot_shift + Vector3.UP * hull_lift


# Every movement jet, one row each: [aim, gas direction, the side it vents from, strength], in this node's frame.
# One source for the jets and for the attach check (fx/test/attach_check.gd walks every row).
static func jet_aims(kind: String, sgn: float, l: float, hw: float, hh: float) -> Array:
	match kind:
		"couple":
			# a positive yaw acceleration needs the bow pushed to -z and the stern to +z: the bow's +z jet and the stern's -z jet
			var bx := l * 0.4
			return [[Vector3(bx, 0.2, hw * sgn), Vector3(0, 0, sgn), Vector3(0, 0, sgn), 1.0],
				[Vector3(-bx, 0.2, -hw * sgn), Vector3(0, 0, -sgn), Vector3(0, 0, -sgn), 1.0]]
		"retro":
			var bx := l * 0.5
			return [[Vector3(bx, 0.2, hw * 0.45), Vector3(1, 0, 0.25), Vector3(1, 0, 0), 1.0],
				[Vector3(bx, 0.2, -hw * 0.45), Vector3(1, 0, -0.25), Vector3(1, 0, 0), 1.0]]
		"aft":
			var bx := -l * 0.48
			return [[Vector3(bx, hh * 0.6, hw * 0.7), Vector3(-1, 0, 0.2), Vector3(-1, 0, 0), 0.8],
				[Vector3(bx, hh * 0.6, -hw * 0.7), Vector3(-1, 0, -0.2), Vector3(-1, 0, 0), 0.8]]
		"side":
			# pushing the hull to +z vents gas to -z from the jets on that side, a matched pair at bow and stern (no spin)
			return [[Vector3(l * 0.36, 0.2, -hw * sgn), Vector3(0, 0, -sgn), Vector3(0, 0, -sgn), 1.0],
				[Vector3(-l * 0.36, 0.2, -hw * sgn), Vector3(0, 0, -sgn), Vector3(0, 0, -sgn), 1.0]]
		"lift":
			# issue 1581: pushing the hull up vents gas down from a ventral pair at bow and stern (down: a dorsal pair)
			return [[Vector3(l * 0.3, -hh * sgn, 0), Vector3(0, -sgn, 0), Vector3(0, -sgn, 0), 1.0],
				[Vector3(-l * 0.3, -hh * sgn, 0), Vector3(0, -sgn, 0), Vector3(0, -sgn, 0), 1.0]]
	return []


# The attach point service for this hull: fx_ship.setup hands over its own; a ShipView with no effects system makes one.
func _attach_hull():
	if attach == null and not meshes.is_empty():
		var service := ATTACH.new()
		service.code = code
		service.formation = not squad_kind.is_empty()
		service.analyse(self, meshes, hash(code))
		attach = service
	return attach


func _jet_hull_pose() -> Transform3D:
	var pose := hull.transform if is_instance_valid(hull) else Transform3D.IDENTITY
	return hull_pivot.transform * pose if is_instance_valid(hull_pivot) else pose


func _jet_motion() -> Transform3D:
	# From analysis space to the live hull, including band changes, bank, nod, bob and hit reactions.
	return _jet_hull_pose() * _attach_pose_inverse


func _jet_analysed_hit(aim: Vector3, out: Vector3, want_dir := Vector3.ZERO) -> Dictionary:
	var a = _attach_hull()
	if a == null:
		return {}
	aim.y += _attach_band_y
	var o := out.normalized()
	var through := aim - o * (aim - (a.core as Vector3)).dot(o)
	var h: Dictionary = a.jet(aim, through, o, want_dir, _jets_hp_only)
	if _jets_hp_only and String(h.get("src", "")) != "hp":
		return {}   # issue 3157: a station-keeping trim fires only from an authored nozzle, never a ray onto armour
	return h


func _jet_analysed_point(aim: Vector3, out: Vector3) -> Vector3:
	var h := _jet_analysed_hit(aim, out)
	return Vector3.INF if h.is_empty() else h["p"]


# Where the jet starts on the live hull, in this ShipView's frame, or INF for none.
func jet_point(aim: Vector3, out: Vector3) -> Vector3:
	var p := _jet_analysed_point(aim, out)
	return p if p == Vector3.INF else _jet_motion() * p


# Issue 3140: exact physical RCS bore origins in this ShipView's live frame (modeled hp_rcs_* mouths when exported).
func jet_bore_origins(aim: Vector3, out: Vector3, dir := Vector3.ZERO) -> Array[Vector3]:
	var want_dir := dir if dir != Vector3.ZERO else out
	var hit := _jet_analysed_hit(aim, out, want_dir)
	if hit.is_empty():
		return []
	var a = _attach_hull()
	var allow_fallback: bool = (a == null) or not bool(a.rcs_mouths_authored)
	var emit_dir := rcs_emit_dir(hit, hit.get("lateral_dir", want_dir), allow_fallback)
	if emit_dir == Vector3.ZERO:
		return []
	var origins := rcs_bore_origins(fac, hit, emit_dir, L, allow_fallback)
	if origins.is_empty():
		return []
	var motion := _jet_motion()
	if not motion.is_finite():
		return []
	var live: Array[Vector3] = []
	for origin in origins:
		var live_p: Vector3 = motion * origin
		var world_p: Vector3 = to_global(live_p) if is_inside_tree() else live_p
		if not live_p.is_finite() or not world_p.is_finite():
			return []
		live.append(live_p)
	return live


static var _rcs_mesh: ArrayMesh = null
static var _rcs_mats: Dictionary = {}   # int jet_kind -> shared ShaderMaterial


# Shared axial ribbon strip (VERTEX.x in 0..1 along jet axis, VERTEX.y in -0.5..0.5 across width) for SH.RCS_JET.
static func _rcs_quad_mesh() -> ArrayMesh:
	if _rcs_mesh != null:
		return _rcs_mesh
	var segs := 4
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	for i in segs + 1:
		var s := float(i) / float(segs)
		verts.append(Vector3(s, -0.5, 0.0))
		verts.append(Vector3(s, 0.5, 0.0))
	for i in segs:
		var q := i * 2
		idx.append_array(PackedInt32Array([q, q + 1, q + 3, q, q + 3, q + 2]))
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	_rcs_mesh = ArrayMesh.new()
	_rcs_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_rcs_mesh.custom_aabb = AABB(Vector3(-32, -32, -32), Vector3(64, 64, 64))
	return _rcs_mesh


# Shared ShaderMaterial per RCS jet_kind; per-puff parameters go through instance uniforms.
static func _rcs_jet_mat(kind: int) -> ShaderMaterial:
	var mat := _rcs_mats.get(kind) as ShaderMaterial
	if mat != null:
		return mat
	mat = ShaderMaterial.new()
	mat.shader = SHADER_CACHE.for_code(SH.RCS_JET)
	mat.render_priority = 1
	mat.set_shader_parameter("jet_kind", float(kind))
	if kind == 0:
		# Issue 3140 (RULEBOOK 6.9a): bind RTX 5080 Mantaflow pressurized vent flipbooks for authored RCS gas bores.
		mat.set_shader_parameter("rcs_atlas", load("res://fx/atlases/death/cruiser/vent_color.png"))
		mat.set_shader_parameter("rcs_thick", load("res://fx/atlases/death/cruiser/vent_thickness.png"))
	else:
		# Issue 4154: kinds 1 to 3 are one faction each, and each plays its own authored burst.
		var burst_of: String = THRUST.OWN_FIELDS[kind - 1]
		mat.set_shader_parameter("rcs_atlas", ATLAS_STOCK.fetch(THRUST.rcs_fields(burst_of), burst_of))
	_rcs_mats[kind] = mat
	return mat


# Issue 3140: fallback local twin-bore offset vector pair used ONLY for older pre-export GLBs lacking hp_rcs_* extras.mouths.
static func sunward_rcs_bore_offsets(out_local: Vector3, hull_len: float) -> Array[Vector3]:
	var o := out_local.normalized() if out_local.length() > 1e-5 else Vector3(0.0, 0.0, 1.0)
	var axis := Vector3(1.0, 0.0, 0.0) - o * o.x
	if axis.length() < 0.3:
		axis = Vector3(0.0, 0.0, 1.0) - o * o.z
	axis = axis.normalized()
	var half_sep := clampf(hull_len * 0.0065, 0.06, 0.22)
	return [-axis * half_sep, axis * half_sep]


static func finite_unit_dir(v: Vector3) -> Vector3:
	if not v.is_finite():
		return Vector3.ZERO
	var vl := v.length()
	if not is_finite(vl) or vl <= 1e-5:
		return Vector3.ZERO
	var vn := v / vl
	return vn if vn.is_finite() else Vector3.ZERO


# Issue 3140: shared physical RCS bore emission axis gate for all 6 factions across movement (_puff) and recoil (fx_ship._emit_recoil_rcs).
# When hit carries an exported mouth_dir, only emit if the physical bore aligns with want_dir (dot > 0.25), and ALWAYS
# emit strictly along mouth_dir (0 deg off the modeled bore); otherwise return Vector3.ZERO to skip cross-bore fire.
# A modeled mount (hit.has("mouths")) or fresh export (allow_legacy_fallback == false) requires a usable non-zero
# mouth_dir; missing or zero-length mouth_dir returns Vector3.ZERO instead of falling back to fallback_d.
static func rcs_emit_dir(hit: Dictionary, want_dir: Vector3, allow_legacy_fallback := true) -> Vector3:
	var fallback_d := want_dir.normalized() if (want_dir.is_finite() and is_finite(want_dir.length()) and want_dir.length() > 1e-5) else Vector3(0.0, 0.0, 1.0)
	var raw_mdir: Variant = hit.get("mouth_dir")
	if raw_mdir is Vector3:
		var mdir := raw_mdir as Vector3
		var mlen := mdir.length()
		if mdir.is_finite() and is_finite(mlen) and mlen > 1e-5:
			var mn := mdir / mlen
			if mn.is_finite() and mn.dot(fallback_d) > 0.25:
				return mn
			return Vector3.ZERO
	if hit.has("mouths") or hit.has("mouth_dir") or not allow_legacy_fallback:
		return Vector3.ZERO
	return fallback_d


static func sunward_rcs_emit_dir(hit: Dictionary, want_dir: Vector3, allow_legacy_fallback := true) -> Vector3:
	return rcs_emit_dir(hit, want_dir, allow_legacy_fallback)


# Issue 3140: shared physical RCS bore origin resolver across all 6 factions for movement (_puff) and recoil (_emit_recoil_rcs).
# Every exported mouth emits at its own location, including Eclipse's three slots.
static func rcs_bore_origins(fac_id: String, hit: Dictionary, out_local: Vector3, hull_len: float,
		allow_legacy_fallback := true) -> Array[Vector3]:
	var fid := fac_id.to_lower()
	var raw_mouths: Variant = hit.get("mouths")
	if raw_mouths is Array and not (raw_mouths as Array).is_empty():
		var origins: Array[Vector3] = []
		var all_finite := true
		for raw_m in (raw_mouths as Array):
			if raw_m is Vector3 and (raw_m as Vector3).is_finite():
				origins.append(raw_m as Vector3)
			else:
				all_finite = false
				break
		if all_finite and not origins.is_empty():
			return origins
		return []
	if hit.has("mouths") or hit.has("mouth_dir") or not allow_legacy_fallback:
		return []
	var base_p: Vector3 = hit.get("p", Vector3.ZERO) as Vector3
	if not base_p.is_finite():
		return []
	if fid == "sunward":
		var offsets := sunward_rcs_bore_offsets(out_local, hull_len)
		var fallback: Array[Vector3] = []
		for off in offsets:
			fallback.append(base_p + off)
		return fallback
	var legacy: Array[Vector3] = [base_p]
	return legacy


# Issue 3140: paired physical RCS bore {p, d} resolver across all 6 factions. Preserves per-bore modeled splayed axes
# from extras.mouth_dirs (e.g. Hullbreaker 4-bell quads splayed ~26.6 deg off pod normal) with strict finiteness and
# non-zero length guards falling back cleanly to the pod's out_local axis.
static func rcs_bore_samples(fac_id: String, hit: Dictionary, out_local: Vector3, hull_len: float,
		allow_legacy_fallback := true) -> Array[Dictionary]:
	var origins := rcs_bore_origins(fac_id, hit, out_local, hull_len, allow_legacy_fallback)
	if origins.is_empty():
		return []
	var base_d := finite_unit_dir(out_local)
	if base_d == Vector3.ZERO:
		return []
	var raw_mdirs: Variant = hit.get("mouth_dirs")
	var use_per_bore := (raw_mdirs is Array) and (raw_mdirs as Array).size() == origins.size()
	var samples: Array[Dictionary] = []
	for bi in origins.size():
		var bd := base_d
		if use_per_bore:
			var cand_raw: Variant = (raw_mdirs as Array)[bi]
			if cand_raw is Vector3:
				var cand := finite_unit_dir(cand_raw as Vector3)
				if cand != Vector3.ZERO:
					bd = cand
		samples.append({"p": origins[bi], "d": bd})
	return samples


# Issue 3140: shared RCS sizing contract for movement turns (_puff) and weapon/hit recoil (fx_ship._rcs).
static func rcs_jet_spec(fac_id: String, hull_len: float, strength: float, active_move: bool,
		mk := 0.0, esc := 0.0, use_glide := false, rough := 1.0, station_k := 0.55, bore_count_override := 0, vent_radius := 0.0) -> Dictionary:
	var fid := fac_id.to_lower()
	var prof: Dictionary = THRUST.of(fid)
	var style := str(prof.get("style", "gas"))
	var k := maxf(strength, lerpf(strength, 0.6, esc))
	var fk := float(prof.get("size", 1.0)) * rough
	var jet_len := clampf(hull_len * lerpf(0.16, 0.24, mk) * fk, lerpf(PUFF_MIN, PUFF_MIN_ESCORT, esc) if use_glide else 1.4,
		maxf(lerpf(4.8, 7.6, mk), PUFF_MIN_ESCORT * 1.4) * maxf(fk, 1.0)) * (0.65 + 0.35 * k)
	if not active_move:  # station-keeping puffs are smaller than a movement jet (issue 3157: 0.8 with idle_sway so trims read)
		jet_len *= station_k
	var w_root := jet_len * (0.20 if style == "gas" else 0.28)
	var w_tip := jet_len * (0.58 if style == "gas" else (0.48 if style == "glint" else 0.52))
	var alpha := minf(0.88 * k + esc * 0.16, 1.15)
	if style == "pulse":
		alpha = minf(0.68 * k + 0.22, 0.95)
	elif style == "ripple":
		alpha = minf(0.62 * k + 0.18, 0.80)
	var base_life := lerpf(lerpf(0.22, 0.32, mk), 0.28, esc) if use_glide else 0.22
	var life := base_life * float(prof.get("life", 1.0)) * rough
	if style == "glint":
		life = 0.32
	elif style == "ripple" and vent_radius > 0.0:
		# Size the pulse from its own slot even on capital ships, with a visible minimum floor.
		w_tip = minf(w_tip, maxf(vent_radius * 6.0, 0.72))
	var bore_count := 1
	if fid == "sunward":
		# Compact high-pressure single-bore compressed-gas jet; Sunward blocks emit two real jets at physical twin bore origins.
		jet_len = minf(jet_len, maxf(hull_len * 0.125, 1.15))
		w_root = jet_len * 0.14
		w_tip = jet_len * 0.28
		alpha = minf(0.74 * k + esc * 0.10, 0.90)
		bore_count = bore_count_override if bore_count_override > 0 else 2
	elif fid == "meridian":
		# Meridian Directorate: crisp precision twin-port compressed-gas clusters from modeled rectangular ports.
		jet_len = minf(jet_len, maxf(hull_len * 0.135, 1.25))
		w_root = jet_len * 0.18
		w_tip = jet_len * 0.38
		alpha = minf(0.76 * k + esc * 0.10, 0.92)
		bore_count = bore_count_override if bore_count_override > 0 else 2
	elif fid == "hullbreakers":
		# Ashfall Hullbreakers: coarse industrial 4-port splayed mini-bell clusters with punchier width.
		bore_count = bore_count_override if bore_count_override > 0 else 4
		var w_scale := 0.78 if bore_count >= 4 else 1.0
		jet_len = minf(jet_len, maxf(hull_len * 0.145, 1.30))
		w_root = jet_len * 0.16 * w_scale
		w_tip = jet_len * 0.34 * w_scale
		alpha = minf(0.72 * k + esc * 0.10, 0.88)
	return {"len": jet_len, "w_root": w_root, "w_tip": w_tip, "alpha": alpha, "life": life,
		"style": style, "bore_count": bore_count, "fk": fk, "k": k}


# Issue 2042 / 3140 / 5381: shared directional RCS jet configurator for fresh builds and per-ship pooled reuse.
static func _configure_rcs_jet(mi: MeshInstance3D, fac_id: String, dir: Vector3, length: float, w_root: float, w_tip: float, alpha: float, seed_val: float, pal_in: Dictionary = {}) -> void:
	var pal: Dictionary = pal_in if not pal_in.is_empty() else THRUST.palette(fac_id)
	var core: Color = pal["core"] as Color
	var wash: Color = pal["wash"] as Color
	var kind: int = int(pal["kind"])
	var nd: Vector3 = finite_unit_dir(dir)
	if nd == Vector3.ZERO:
		nd = Vector3(-1.0, 0.0, 0.0)
	var want_mesh: ArrayMesh = _rcs_quad_mesh()
	if mi.mesh != want_mesh:
		mi.mesh = want_mesh
	var want_mat: ShaderMaterial = _rcs_jet_mat(kind)
	if mi.material_override != want_mat:
		mi.material_override = want_mat
	mi.set_instance_shader_parameter("jet_dir", nd)
	mi.set_instance_shader_parameter("meridian_jet", 1.0 if fac_id == "meridian" else 0.0)
	mi.set_instance_shader_parameter("jet_len", maxf(length, 0.1))
	mi.set_instance_shader_parameter("w_root", maxf(w_root, 0.05))
	mi.set_instance_shader_parameter("w_tip", maxf(w_tip, 0.08))
	mi.set_instance_shader_parameter("age_u", 0.0)
	mi.set_instance_shader_parameter("alpha_k", clampf(alpha, 0.0, 2.5))
	mi.set_instance_shader_parameter("jet_seed", seed_val)
	mi.set_instance_shader_parameter("core_col", Vector3(core.r, core.g, core.b))
	mi.set_instance_shader_parameter("wash_col", Vector3(wash.r, wash.g, wash.b))
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = 16.0


# Issue 2042 / 3140: shared directional RCS jet builder tinted from faction_looks.json. Every kind plays an authored flipbook.
static func build_rcs_jet(fac_id: String, dir: Vector3, length: float, w_root: float, w_tip: float, alpha: float, seed_val: float) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	_configure_rcs_jet(mi, fac_id, dir, length, w_root, w_tip, alpha, seed_val)
	return mi


func _free_rcs_puff_node(raw_n: Variant) -> void:
	if not is_instance_valid(raw_n):
		return
	var node := raw_n as Node3D
	if node == null:
		return
	# These jets are top-level. Hide them now rather than waiting for the queued free.
	node.hide()
	if not node.is_queued_for_deletion():
		node.queue_free()


func _can_pool_rcs_puff(node: Variant) -> bool:
	if dead or is_queued_for_deletion() or not is_inside_tree():
		return false
	if not is_instance_valid(node):
		return false
	var mi := node as MeshInstance3D
	if mi == null or mi.is_queued_for_deletion():
		return false
	if not mi.has_meta(&"rcs_puff_pooled"):
		return false
	if not mi.top_level or mi.get_parent() != self:
		return false
	return mi.mesh == _rcs_quad_mesh() and mi.material_override is ShaderMaterial


func _prune_rcs_puff_pool() -> void:
	for i: int in range(_rcs_puff_pool.size() - 1, -1, -1):
		var raw_n: Variant = _rcs_puff_pool[i]
		if not is_instance_valid(raw_n):
			_rcs_puff_pool.remove_at(i)
			continue
		var mi := raw_n as MeshInstance3D
		if mi == null or mi.is_queued_for_deletion():
			_rcs_puff_pool.remove_at(i)
			continue
		if mi.get_parent() != self:
			_rcs_puff_pool.remove_at(i)
			if mi.get_parent() == null:
				mi.queue_free()


func _pop_rcs_puff_pool(want_mat: ShaderMaterial) -> MeshInstance3D:
	var fallback_idx: int = -1
	for i: int in range(_rcs_puff_pool.size() - 1, -1, -1):
		var raw_n: Variant = _rcs_puff_pool[i]
		if not is_instance_valid(raw_n):
			_rcs_puff_pool.remove_at(i)
			if fallback_idx > i:
				fallback_idx -= 1
			continue
		var mi := raw_n as MeshInstance3D
		if mi == null or mi.is_queued_for_deletion():
			_rcs_puff_pool.remove_at(i)
			if fallback_idx > i:
				fallback_idx -= 1
			continue
		if mi.get_parent() != self:
			_rcs_puff_pool.remove_at(i)
			if fallback_idx > i:
				fallback_idx -= 1
			if mi.get_parent() == null:
				mi.queue_free()
			continue
		if mi.material_override == want_mat:
			_rcs_puff_pool.remove_at(i)
			return mi
		if fallback_idx < 0:
			fallback_idx = i
	if fallback_idx >= 0:
		var fallback_mi: MeshInstance3D = _rcs_puff_pool[fallback_idx] as MeshInstance3D
		_rcs_puff_pool.remove_at(fallback_idx)
		return fallback_mi
	return null


func _take_rcs_puff(fac_id: String, dir: Vector3, length: float, w_root: float, w_tip: float,
		alpha: float, seed_val: float, bore_world: Vector3) -> MeshInstance3D:
	var pal: Dictionary = THRUST.palette(fac_id)
	var kind: int = int(pal["kind"])
	var want_mat: ShaderMaterial = _rcs_jet_mat(kind)
	var mi: MeshInstance3D = _pop_rcs_puff_pool(want_mat)
	if mi == null:
		mi = MeshInstance3D.new()
	_configure_rcs_jet(mi, fac_id, dir, length, w_root, w_tip, alpha, seed_val, pal)
	mi.set_meta(&"rcs_puff_pooled", true)
	if not String(mi.name).begins_with("fx_rcs_puff_"):
		mi.name = "fx_rcs_puff_%d" % _rcs_puff_seq
		_rcs_puff_seq += 1
	mi.top_level = true
	if mi.get_parent() != self:
		mi.position = bore_world
		add_child(mi)
	if is_inside_tree():
		mi.global_position = bore_world
	else:
		mi.position = bore_world
	mi.visible = true
	return mi


func _retire_rcs_puff(raw_n: Variant) -> void:
	if not is_instance_valid(raw_n):
		return
	var node := raw_n as Node3D
	if node == null:
		return
	if _can_pool_rcs_puff(node):
		var mi := node as MeshInstance3D
		mi.hide()
		if _rcs_puff_pool.has(mi):
			return
		if _rcs_puff_pool.size() >= RCS_PUFF_POOL_CAP:
			_prune_rcs_puff_pool()
		if _rcs_puff_pool.size() < RCS_PUFF_POOL_CAP:
			_rcs_puff_pool.append(mi)
			return
	_free_rcs_puff_node(node)


func _clear_rcs_puff_pool() -> void:
	for raw_n: Variant in _rcs_puff_pool:
		if not is_instance_valid(raw_n):
			continue
		var node := raw_n as Node3D
		if node == null:
			continue
		var parent: Node = node.get_parent()
		if parent != null and parent != self:
			continue
		node.hide()
		if not node.is_queued_for_deletion():
			node.queue_free()
	_rcs_puff_pool.clear()


func _free_active_puffs() -> void:
	for raw_pf: Variant in puffs:
		if raw_pf is Dictionary:
			var pf: Dictionary = raw_pf
			_free_rcs_puff_node(pf.get("n"))
	puffs.clear()


func set_thrust_spark_sink(sink: Callable) -> void:
	_thrust_spark_sink = sink


func _puff(aim: Vector3, dir: Vector3, k := 1.0, out := Vector3.ZERO, fired := {}) -> void:
	var style := str(tp.get("style", "gas"))
	if fac == "chorus" and style == "gas":
		return
	if dead or not visible:
		return
	var hit := _jet_analysed_hit(aim, out if out != Vector3.ZERO else dir, dir)
	if _jets_hp_only:
		# issue 3157 run 6: a trim fires each authored nozzle once a burst; the pair's second aim landing on the same
		# nozzle (a hull with one nozzle on that side) is not a second jet and not a dropped one
		if not hit.is_empty():
			var np: Vector3 = hit["p"] as Vector3
			if np.is_finite() and absf(np.x) < 1e5 and absf(np.y) < 1e5 and absf(np.z) < 1e5:
				var key := Vector3i((np * 1000.0).round())
				if _trim_burst.has(key):
					return
				_trim_burst[key] = true
		trim_asked += 1
	if hit.is_empty():
		return
	var nozzle: Vector3 = hit["p"] as Vector3
	if hit.has("mouths"):
		if fired.has(nozzle):
			return
		fired[nozzle] = true
	var a = _attach_hull()
	var allow_fallback: bool = (a == null) or not bool(a.rcs_mouths_authored)
	var emit_dir := dir.normalized() if dir.length() > 1e-5 else Vector3(0.0, 0.0, 1.0)
	if fac == "sunward" or hit.has("mouths") or hit.has("mouth_dir") or not allow_fallback:
		emit_dir = rcs_emit_dir(hit, hit.get("lateral_dir", emit_dir), allow_fallback)
		if emit_dir == Vector3.ZERO:
			return
	var motion := _jet_motion()
	if not motion.is_finite() or not nozzle.is_finite():
		return
	var jet_dir := finite_unit_dir(motion.basis * emit_dir)
	if jet_dir == Vector3.ZERO:
		return
	var world_basis: Basis = global_transform.basis.orthonormalized() if is_inside_tree() else Basis.IDENTITY
	if not world_basis.is_finite():
		return
	var vw := finite_unit_dir(world_basis * jet_dir)
	if vw == Vector3.ZERO:
		return
	var bore_samples: Array[Dictionary] = rcs_bore_samples(fac, hit, emit_dir, L, allow_fallback)
	if bore_samples.is_empty():
		return
	var bore_origins: Array[Vector3] = []
	var bore_dirs: Array[Vector3] = []
	var bore_worlds: Array[Vector3] = []
	var bore_world_dirs: Array[Vector3] = []
	for bs in bore_samples:
		var origin: Vector3 = bs["p"]
		var bore_local_d: Vector3 = bs["d"]
		var live_p: Vector3 = motion * origin
		var world_p: Vector3 = to_global(live_p) if is_inside_tree() else live_p
		if not live_p.is_finite() or not world_p.is_finite():
			return
		var bd_motion := finite_unit_dir(motion.basis * bore_local_d)
		var bd_world := finite_unit_dir(world_basis * bd_motion) if bd_motion != Vector3.ZERO else Vector3.ZERO
		if bd_world == Vector3.ZERO:
			bore_local_d = emit_dir
			bd_world = vw
		bore_origins.append(origin)
		bore_dirs.append(bore_local_d)
		bore_worlds.append(world_p)
		bore_world_dirs.append(bd_world)
	jet_count += 1
	puff_emitted_count += 1
	if _jets_hp_only:
		trim_jets += 1
	if not hit.has("mouths"):
		puff_fallback_count += 1
	last_puff_rcs = {
		"p": nozzle, "bore_origins": bore_origins, "bore_worlds": bore_worlds,
		"bore_dirs": bore_dirs, "bore_world_dirs": bore_world_dirs,
		"from_mouths": hit.has("mouths"), "src": str(hit.get("src", "")), "dir": emit_dir,
		"mouth_dir": hit.get("mouth_dir", Vector3.ZERO), "world_dir": vw,
	}
	if DisplayServer.get_name() == "headless":
		return
	# issue 1581: an escort's movement jets read at r 170: a floor on their strength, brighter and bigger at the nozzle
	var esc := (1.0 - clampf(mass, 0.0, 1.0)) if glide else 0.0
	# issue 1582: the faction's jet (fx/thrust_profile.gd): its gas or light, size, life, spread and roughness
	var jit := float(tp.get("jitter", 0.0))
	var rough := 1.0 + jit * (_jet_rng.randf() * 2.0 - 1.0)
	var mk := clampf(mass / MASS_MAX, 0.0, 1.0) if glide else 0.0
	var spec := rcs_jet_spec(fac, L, k, path_dur > 0.0, mk, esc, glide, rough, 0.8 if idle_sway else 0.55, bore_origins.size(), float(hit.get("r", 0.0)))
	var jet_len: float = float(spec["len"])
	var w_root: float = float(spec["w_root"])
	var w_tip: float = float(spec["w_tip"])
	var alpha: float = float(spec["alpha"])
	var seed_val := _jet_rng.randf()
	var life: float = float(spec["life"])
	for bi: int in bore_origins.size():
		var bore_nozzle: Vector3 = bore_origins[bi]
		var bore_world: Vector3 = bore_worlds[bi]
		var bore_local_d: Vector3 = bore_dirs[bi]
		var bore_world_d: Vector3 = bore_world_dirs[bi]
		var mi: MeshInstance3D = _take_rcs_puff(fac, bore_world_d, jet_len, w_root, w_tip, alpha, fposmod(seed_val + float(bi) * 0.37, 1.0), bore_world)
		# Issue 2042 / 3140: short, crisp directional fade anchored to each real physical bore origin and modeled bore axis.
		puffs.append({"n": mi, "rcs": true, "t": 0.0, "life": life, "style": style,
			"nozzle": bore_nozzle, "out": bore_local_d})


func clear_rcs_puffs() -> void:
	if dead or is_queued_for_deletion() or not is_inside_tree():
		_free_active_puffs()
		_clear_rcs_puff_pool()
		return
	for raw_pf: Variant in puffs:
		if raw_pf is Dictionary:
			var pf: Dictionary = raw_pf
			var raw_n: Variant = pf.get("n")
			if bool(pf.get("rcs", false)):
				_retire_rcs_puff(raw_n)
			else:
				_free_rcs_puff_node(raw_n)
	puffs.clear()


func _puffs_step(dt: float) -> void:
	if (dead or is_queued_for_deletion()) and not _rcs_puff_pool.is_empty():
		_clear_rcs_puff_pool()
	if puffs.is_empty():
		return
	var motion: Transform3D = _jet_motion()
	var motion_ok: bool = motion.is_finite()
	var world_basis: Basis = global_transform.basis.orthonormalized() if is_inside_tree() else Basis.IDENTITY
	var basis_ok: bool = world_basis.is_finite()
	for i: int in range(puffs.size() - 1, -1, -1):
		var pf: Dictionary = puffs[i] as Dictionary
		var next_t: float = float(pf.get("t", 0.0)) + dt
		pf["t"] = next_t
		var life: float = maxf(float(pf.get("life", 0.3)), 1e-4)
		var u: float = clampf(next_t / life, 0.0, 1.0)
		if bool(pf.get("rcs", false)):
			var raw_n: Variant = pf.get("n")
			var valid_n: bool = is_instance_valid(raw_n)
			if dead or next_t >= life or not valid_n:
				if valid_n:
					_retire_rcs_puff(raw_n)
				puffs.remove_at(i)
				continue
			var mi := raw_n as GeometryInstance3D
			if mi == null:
				puffs.remove_at(i)
				continue
			if is_inside_tree():
				var live_p: Vector3 = motion * (pf["nozzle"] as Vector3) if motion_ok else Vector3.INF
				var world_p: Vector3 = to_global(live_p) if (motion_ok and live_p.is_finite()) else Vector3.INF
				var dir_local: Vector3 = finite_unit_dir(motion.basis * (pf["out"] as Vector3)) if motion_ok else Vector3.ZERO
				var dir_world: Vector3 = finite_unit_dir(world_basis * dir_local) if (basis_ok and dir_local != Vector3.ZERO) else Vector3.ZERO
				if not world_p.is_finite() or dir_world == Vector3.ZERO:
					_retire_rcs_puff(mi)
					puffs.remove_at(i)
					continue
				mi.global_position = world_p
				mi.set_instance_shader_parameter("jet_dir", dir_world)
			mi.set_instance_shader_parameter("age_u", u)
			continue
		var sp: Sprite3D = pf["n"] as Sprite3D
		sp.global_position += (pf["v"] as Vector3) * dt * (1.0 - next_t / life)
		sp.pixel_size = float(pf["s"]) * (1.0 + next_t * float(pf["spread"]))
		sp.modulate.a = maxf(0.0, float(pf["a"]) * (1.0 - u))
		if next_t >= life:
			sp.queue_free()
			puffs.remove_at(i)


var live_cpu_trace := Callable()   # set only during the cold-load bench's uncovered draw window


func _process(dt: float) -> void:
	var trace_us := Time.get_ticks_usec() if live_cpu_trace.is_valid() else -1
	var flying := path_dur > 0.0
	if not is_instance_valid(fx_clock):
		_step_motion(dt)
		if trace_us >= 0:
			_trace_motion_cpu(trace_us, flying)
		return
	var frame: int = fx_clock.step_count
	if frame == _motion_fx_step:
		return
	_motion_fx_step = frame
	var elapsed: float = fx_clock.dt
	# Issue 1467: keep a slow frame's motion in steps of at most 1/30 s, with bounded work on a hitch.
	var steps := clampi(ceili(elapsed * 30.0 - 1e-6), 1, 8)
	var h := minf(elapsed, 8.0 / 30.0) / float(steps)
	for i in steps:
		_step_motion(h)
	if not squad_kind.is_empty():
		hull.step(elapsed)
	if trace_us >= 0:
		_trace_motion_cpu(trace_us, flying)


# Issue 3157: a station-keeping trim at each turn of the drift. Where the sway's sideways or yaw speed changes sign, the
# hull is being pushed back the other way: fire that push's own jets (the side pair or the yaw couple, the same pieces a
# move uses) at the faction's trim strength, only from authored hp_rcs nozzles (Neon r3: ray fallbacks put jets through
# decks and turrets). An aim with no authored nozzle at its own end takes the nearest one on its side (run 6), and each
# nozzle fires once a burst. The heave fires nothing: no hull has dorsal or ventral nozzles. One burst per TRIM_GAP at most.
func _sway_trims(station: Station, step: float) -> void:
	_trim_cool = maxf(_trim_cool - step, 0.0)
	if _sway_last.is_empty():
		_sway_last["off"] = station.off
		_sway_last["yaw"] = station.yaw
		return
	if step <= 0.0:
		return
	var o0: Vector3 = _sway_last["off"]
	var v := Vector3(station.off.z - o0.z, 0.0, station.yaw - float(_sway_last["yaw"]))
	_sway_last["off"] = station.off
	_sway_last["yaw"] = station.yaw
	# x is the slide across the beam, z the yaw
	if absf(v.x) >= 1e-7:
		if _sway_v.x != 0.0 and signf(_sway_v.x) != signf(v.x) and _trim_cool <= 0.0:
			_jets_hp_only = true
			_trim_burst.clear()
			_side_puffs(signf(v.x), station.trim * _sway_mix)
			_jets_hp_only = false
			_trim_cool = IDLE_MOTION.TRIM_GAP
		_sway_v.x = v.x
	if absf(v.z) >= 1e-7:
		if _sway_v.z != 0.0 and signf(_sway_v.z) != signf(v.z) and _trim_cool <= 0.0:
			_jets_hp_only = true
			_trim_burst.clear()
			_couple_puffs(signf(v.z), station.trim * _sway_mix)
			_jets_hp_only = false
			_trim_cool = IDLE_MOTION.TRIM_GAP
		_sway_v.z = v.z


func _trace_motion_cpu(start_us: int, flying: bool) -> void:
	var end_us := Time.get_ticks_usec()
	live_cpu_trace.call("ship.%s[%s/%s]" % ["flight" if flying else "idle", u.get("id", ""), code], start_us, end_us)


# The worker only sees CPU triangles and a private result. Convex hulls of batches keep every extreme.
static func _project_ram(mesh: TriangleMesh, result: Array) -> void:
	var points := PackedVector2Array()
	for p: Vector3 in mesh.get_faces():
		points.append(Vector2(p.x, p.z))
		if points.size() == 8192:
			points = Geometry2D.convex_hull(points)
	result[0] = Geometry2D.convex_hull(points)


func _warm_ram_outline() -> void:
	if attach == null or not is_inside_tree() or campaign_map or not squad_kind.is_empty() \
			or (is_instance_valid(fx_clock) and "passive" in fx_clock and fx_clock.passive):  # Title drops its collider.
		return
	var mesh: TriangleMesh = attach.tm
	if mesh == null or mesh.has_meta("ram_outline") or mesh.has_meta("ram_job"):
		return
	var result := [PackedVector2Array()]
	if int(attach.tri_count) > 1000:
		var tid := WorkerThreadPool.add_task(_project_ram.bind(mesh, result))
		mesh.set_meta("ram_job", [tid, result])
		_ram_jobs.append(mesh)
	else:
		_project_ram(mesh, result)
		mesh.set_meta("ram_outline", result[0])


static func ram_outline(mesh: TriangleMesh, exiting := false) -> PackedVector2Array:
	if mesh != null and mesh.has_meta("ram_job"):
		var job: Array = mesh.get_meta("ram_job", [])
		if not exiting and not WorkerThreadPool.is_task_completed(job[0]):
			return PackedVector2Array()
		WorkerThreadPool.wait_for_task_completion(job[0])
		mesh.set_meta("ram_outline", job[1][0])
		mesh.remove_meta("ram_job")
	return mesh.get_meta("ram_outline", PackedVector2Array()) if mesh != null else PackedVector2Array()


# Only the drawn hull reaches past the ruled hex. Hold contact until battle plays the hit.
func _ram_pose() -> Vector3:
	var age := _bob_time - _ram_hit_at
	if calm or age >= RAM_RETURN:
		_ram_hit_at = INF
		return Vector3.ZERO
	if not _ram_run:
		return _ram_contact * (1.0 - smoothstep(0.0, RAM_RETURN, age))
	var seconds := path_dur / maxf(gl_T + 2.0 * gl_clear_lead, 0.001)
	var t := (_gl_base_time(gl_p) - gl_tm0) * seconds
	var coil := minf(0.30, gl_ign_u * seconds)
	var lean := smoothstep(-coil, 0.0, t) if coil > 0.0 else 0.0
	var left := path_dur * (1.0 - gl_p)
	var close_s := clampf((gl_T - gl_tm0) * seconds, 0.001, 0.18)
	var pull := 0.02 * L * lean * (1.0 - smoothstep(0.0, minf(0.15, close_s), t))
	var gap: float = _ram_gap.call() if left < close_s and _ram_gap.is_valid() else 0.0
	var pivot := hull_pivot.basis if is_instance_valid(hull_pivot) else Basis.IDENTITY
	return pivot.inverse() * Vector3.RIGHT * (gap * smoothstep(0.0, 1.0, 1.0 - left / close_s) - pull)


func ram_hit() -> void:
	if not _ram_run:
		return
	_ram_run = false
	_ram_gap = Callable()
	_ram_contact = _ram_offset if is_instance_valid(hull) else Vector3.ZERO
	if _ram_contact != Vector3.ZERO:
		_ram_hit_at = float(fx_clock.now) if is_instance_valid(fx_clock) else _bob_time


# Carry rebound into the frozen hull and part poses before FX splits the wreck.
func ram_death_rebound(ship) -> void:
	if _ram_hit_at == INF or _ram_offset == Vector3.ZERO or not is_instance_valid(fx_clock):
		return
	if not is_instance_valid(hull) or not is_instance_valid(ship) or not ship.has_meta("death_poses"):
		return
	var now := float(fx_clock.now)
	var until := minf(_ram_hit_at + RAM_RETURN, float(ship.get_meta("death_split", INF)) - 0.02)
	var span := until - _ram_hit_at
	var share := clampf((now - _ram_hit_at) / span, 0.0, 1.0) if not calm and span > 0.0 else 1.0
	var remaining := _ram_contact * (1.0 - smoothstep(0.0, 1.0, share))
	var delta := remaining - _ram_offset
	_ram_offset = remaining
	hull.position += delta
	var shift := hull_pivot.basis * delta if is_instance_valid(hull_pivot) else delta
	var motion: Transform3D = ship.get_meta("death_hull_motion", Transform3D.IDENTITY)
	ship.set_meta("death_hull_motion", motion.translated(shift))
	for part: Dictionary in ship.get_meta("death_poses", []):
		part["pose"] = (part["pose"] as Transform3D).translated(shift)
	if remaining == Vector3.ZERO:
		_ram_hit_at = INF
	else:
		fx_clock.later(now + 0.00001, _ram_tick.bind(weakref(self), ship))


static func _ram_tick(ref: WeakRef, ship) -> void:
	var sv = ref.get_ref()
	if is_instance_valid(sv):
		sv.ram_death_rebound(ship)


# Preserve the actual (possibly capped) pose across a change of flight plan.
# A ram or legacy path only fades the old pose, never adds a second gather.
func _handoff_move_pose() -> void:
	_move_from = _move_drawn if _move_age != INF else Vector2.ZERO
	_move_drawn = _move_from
	_move_hold_until = -INF
	_move_fade_only = true
	_move_blend = MOVE_BLEND
	_move_age = INF if _move_from == Vector2.ZERO else 0.0


func hold_move_pose(last: float) -> void:
	if _move_age == INF or glide or _move_fade_only:
		return
	# Freeze trim and station drift with the carry. FireBrace still owns the pivot.
	_move_locked_base = _move_base
	_move_locked_frame = _move_frame
	_move_lock_age = _move_age
	_move_hold_until = maxf(last, _move_hold_until)


func _cancel_move_pose() -> void:
	if _move_age == INF:
		return
	_move_age = INF
	_move_hold_until = -INF
	_move_drawn = Vector2.ZERO
	if is_instance_valid(hull):
		hull.transform = _move_base
		_sync_rest_followers()


# Sample the ignition, brake and turn windows on the glide clock. Keep the unused
# part of the arrival frame so a slow frame cannot delay the return to rest.
func _apply_move_pose(dt: float, bob: Vector3) -> void:
	var release := 1.0
	if _move_hold_until != -INF:
		# Substeps share the same FX timestamp. Count only time past the last shot.
		var elapsed := maxf(0.0, _bob_time - _move_hold_until)
		_move_age = _move_lock_age + elapsed
		release = smoothstep(0.0, MOVE_BLEND, elapsed)
	elif _move_fade_only:
		_move_age += dt / maxf(speed_k, 0.05)
		if _move_age >= _move_blend or path_dur <= 0.0:
			_move_age = INF
			_move_drawn = Vector2.ZERO
			return
	elif glide:
		_move_age = (gl_p - 1.0) * path_dur
	elif _move_age < 0.0:
		_move_age = maxf(0.0, dt + _move_age * maxf(speed_k, 0.05))
	else:
		_move_age += dt
	var profile: Dictionary = THRUST.POSE.get(FactionIds.canon(fac), THRUST.POSE.sunward)
	var settle := clampf(lerpf(0.4, 0.9, mass / MASS_MAX) * float(profile.move_settle), 0.35, 0.9)
	if _move_age >= settle and release == 1.0:
		_move_age = INF
		_move_hold_until = -INF
		_move_drawn = Vector2.ZERO
		return
	_move_base = hull.transform
	_move_frame = _rest_xf().translated_local(bob)
	if release < 1.0:
		_move_base = _move_locked_base if release == 0.0 else _move_locked_base.interpolate_with(_move_base, release)
		_move_frame = _move_locked_frame if release == 0.0 else _move_locked_frame.interpolate_with(_move_frame, release)
	var next := Vector2.ZERO if _move_fade_only else _sample_move_pose(profile, settle)
	if _move_from != Vector2.ZERO:
		var age := _move_age if _move_fade_only else (gl_p * path_dur if glide else _move_blend)
		if age >= _move_blend:
			_move_from = Vector2.ZERO
		else:
			next = _move_from.lerp(next, smoothstep(0.0, _move_blend, age))
	_move_drawn = next
	var pose := _move_base
	if next.y != 0.0:
		var yaw := Basis(Vector3.UP, next.y)
		var centre := _move_frame * (Vector3.UP * (hull_lift + band_y))
		pose.origin = centre + yaw * (pose.origin - centre)
		pose.basis = yaw * pose.basis
	# FireBrace and hits live on the parent. Spend only the remaining travel
	# along the keel and undo the parent's heel so the slide stays level.
	if next.x != 0.0:
		var pivot := hull_pivot.transform if is_instance_valid(hull_pivot) else Transform3D.IDENTITY
		var axis := _move_frame.basis.x.normalized()
		var room := maxf(0.0, 0.04 * L - signf(next.x) * pivot.origin.dot(axis))
		_move_drawn.x = signf(next.x) * minf(absf(next.x), minf(0.025 * L, room))
		pose.origin += pivot.basis.inverse() * (axis * _move_drawn.x)
	hull.transform = pose


func _sample_move_pose(profile: Dictionary, settle: float) -> Vector2:
	var tm := _gl_base_time(gl_p) if glide else gl_T
	var after := maxf(0.0, _move_age)
	var slide := 0.0
	if gl_motion_time > 0.0:
		var start := tm - gl_tm0
		var stop := (start - gl_motion_time) * _move_unit + after
		var ramp := minf(0.28, 0.4 * gl_motion_time * _move_unit)
		var gather := smoothstep(-gl_ign_u, 0.0, start) if gl_ign_u > 0.0 else 0.0
		var lag := lerpf(gather, 0.2 * _move_push, smoothstep(0.0, ramp, start * _move_unit))
		slide = lerpf(-lag * float(profile.gather), _move_exit * float(profile.carry), smoothstep(-ramp, 0.0, stop))
		slide *= smoothstep(0.0, settle, settle - stop)
	var swing := 0.0
	for spin: Dictionary in gl_turns:
		var age := (tm - float(spin.t1)) * _move_unit + after
		var rise := minf(0.20, (float(spin.t1) - float(spin.t0)) * _move_unit * gl_ta)
		if rise > 0.0 and age > -rise and age < settle:
			swing += signf(float(spin.d)) * smoothstep(-rise, 0.0, age) * smoothstep(0.0, settle, settle - age)
	return Vector2(slide * L, deg_to_rad(float(profile.yaw)) * clampf(swing, -1.0, 1.0))


func _step_motion(dt: float) -> void:
	var warship := squad_kind.is_empty()
	if dead:
		path_dur = 0.0
		glide = false
		thrust = 0.0
		bank = 0.0
	if not warship:
		if is_instance_valid(fx_clock):
			_sync_wing_craft_visibility(float(fx_clock.now))
		hull.active = not dead and visible and (not _wing_craft_hidden or _wing_landed > 0)
	if path_dur > 0.0 and glide:
		_glide_step(dt)
	elif thrust + jet_retro + jet_aft + absf(jet_side) + absf(jet_turn) + absf(jet_lift) + absf(nod) + absf(bank) > 0.0 and path_dur <= 0.0:
		# after a flown move the drive and jet levels fade out (no puffs are fired; the last ones fade on their own)
		var k := exp(-dt * JET_K)
		thrust = thrust * k if thrust > 0.01 else 0.0
		jet_retro = jet_retro * k if jet_retro > 0.01 else 0.0
		jet_aft = jet_aft * k if jet_aft > 0.01 else 0.0
		jet_side = jet_side * k if absf(jet_side) > 0.01 else 0.0
		jet_turn = jet_turn * k if absf(jet_turn) > 0.01 else 0.0
		jet_lift = jet_lift * k if absf(jet_lift) > 0.01 else 0.0
		nod = nod * exp(-dt * 2.5) if absf(nod) > 0.0005 else 0.0   # the hull settles back level
		bank = bank * k if not calm and absf(bank) > 0.0005 else 0.0
		drive_cold = false
	elif path_dur > 0.0 and not segs.is_empty():
		_seg_step(dt)
	elif path_dur > 0.0:
		# Movement: brisk (the earlier motion): ease in and out over the whole burn, facing eased between keys
		path_t = minf(path_t + dt / (path_dur * speed_k), 1.0)
		var p := path_t
		var e := p * p * (3.0 - 2.0 * p) * 0.6 + p * 0.4
		var x := path_S * e
		var pos := _pos_at(x)
		pos.y = _key_at(path_alts, x, "y")
		position = pos
		cur_yaw = _key_at(path_yaws, x, "yaw")
		rotation.y = cur_yaw
		thrust = 1.0 if p < 0.3 else 0.3
		if path_t >= 1.0:
			path_dur = 0.0
			thrust = 0.0
	if not warship and hull.patrol_limit > 0.0:
		# Tuck the wing back into its hex before the travel pose stops.
		var progress := gl_p if glide else path_t
		hull.patrol_target = 0.0 if fleeing > 0.0 else (smoothstep(0.72, 1.0, progress) if path_dur > 0.0 else 1.0)
	if fleeing > 0.0:
		fleeing += dt
		position += Vector3(cos(-rotation.y), 0, sin(-rotation.y)) * dt * 60.0 * fleeing
		if fleeing > 1.5:
			visible = false
		if not puffs.is_empty():
			_puffs_step(dt)
		return
	var prior_bob_time := _bob_time
	_bob_time = float(fx_clock.now) if is_instance_valid(fx_clock) else _bob_time + dt
	var fx_dt := maxf(_bob_time - prior_bob_time, 0.0)
	if not warship and (is_instance_valid(guard_carrier) or _guard_mix > 0.0):
		_step_guard_orbit(fx_dt)
	# Let a battle ship settle before it vents a small pair. Each ship has its own cadence.
	if not idle_sway and not campaign_map and not dead and visible and path_dur <= 0.0 and warship:
		_idle_time += fx_dt
		if _idle_time >= lerpf(8.0, 15.0, bob_seed * 0.1):
			var phase := _bob_time + bob_seed
			_side_puffs(1.0 if sin(phase) > 0.0 else -1.0, 0.16)
			_idle_time = 0.0
	else:
		_idle_time = 0.0
	# Issue 4025: keep battle stations level, including wings. Only the campaign map
	# retains the old heave. The drive pulse above modulates light, never height.
	var tt := _bob_time
	var bob := Vector3.ZERO
	if campaign_map and not calm and _guard_mix <= 0.0:
		bob.y = sin(tt * 0.6 + bob_seed) * 0.25
	# Keep the faction's lateral drift, yaw, breathing and trim jets on the effect clock.
	var swaying := false
	if idle_sway and warship and not campaign_map:
		var want := 0.0 if calm or dead or path_dur > 0.0 or not visible else 1.0
		_sway_mix = move_toward(_sway_mix, want, fx_dt / (3.0 if want > _sway_mix else 0.5))
		if _sway_mix > 0.0:
			swaying = true
			if _sway_level < 0:
				var cls := str(u.get("cls", ""))
				_sway_level = 1 if cls in ALT_BAND.PLANE or cls == "Carrier" else 0
			if _station == null or _station.seed_v != bob_seed or _station.length != L or _station.fac != fac:
				_station = Station.new(fac, bob_seed, L)
			_station.solve(tt * 0.72)
			bob += _station.off * _sway_mix * _drift_gain(_sway_level == 1)
			if want > 0.0:
				_sway_trims(_station, fx_dt)
		else:
			_sway_last.clear()
			_sway_v = Vector3.ZERO
	# a ramming ship trims its height toward its target's hull before impact (issue 1581 item 4)
	# issue 4137: the trim never takes the hull below band 0, whatever height the target or a ram left it at
	var trim_floor := minf(ALT_BAND.FLOOR_BAND - band_y, 0.0)
	var trim_to := maxf(elev_target, trim_floor)
	if elev != trim_to:
		elev = maxf(lerpf(elev, trim_to, 1.0 - exp(-dt * 2.2)), trim_floor)
	bob.y += elev
	if not dead and is_instance_valid(hull):
		if not warship:
			hull.position = hull_base + bob + _guard_local_offset
		else:
			_ease_rest(dt)
			var leaning := nod != 0.0 or bank != 0.0
			if not calm and (leaning or swaying):
				# Trim is local to the hull. The parent pivot carries hit reactions for the hull and its attachments.
				# The order is yaw, nod, bank, breath; a part that is still is left out, since it turns nothing.
				var nb := Basis(Vector3.UP, _station.yaw * _sway_mix) if swaying else Basis.IDENTITY
				if leaning:
					nb = nb * Basis(Vector3(0, 0, 1), nod) * Basis(Vector3.RIGHT, bank)
				if swaying and _station.breath != 1.0:
					nb = nb * Basis.from_scale(Vector3.ONE * lerpf(1.0, _station.breath, _sway_mix))
				var centre := Vector3.UP * (hull_lift + band_y)
				hull.transform = _rest_xf() * Transform3D(nb * hull_basis, centre + nb * (hull_base - centre) + bob)
			else:
				# issue 2471: the rest pose turns the drawn hull about its own centre (hull_base centres it) and slides it
				hull.transform = _rest_xf() * Transform3D(hull_basis, hull_base + bob + _guard_local_offset)
			if _move_age != INF:
				_apply_move_pose(dt, bob)
			if _ram_run or _ram_hit_at != INF:
				_ram_offset = _ram_pose()
				hull.position += _ram_offset
		if not _rest_followers.is_empty():
			_sync_rest_followers()
	if not puffs.is_empty():
		_puffs_step(dt)
	if glide and path_dur > 0.0 and warship:
		_emit_glide_jets()
	if not campaign_map and (_drive_drawn or not fx_engines):
		set_fallback_drive(thrust)
	if drop != null:
		_drop_step(dt)
	if _silhouette != null:
		_sync_silhouette_state()
	if is_instance_valid(ring) and ring.visible:
		ring.rotation.y = 0.0 if foot_shift.x > 0.0 else -rotation.y
	if critical_mark != null and critical_mark.visible:
		_sync_critical_mark_pose()
