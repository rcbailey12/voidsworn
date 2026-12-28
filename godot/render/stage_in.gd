extends RefCounted
const SKEEP := preload("res://render/shader_keep.gd")
const Parked := preload("res://render/parked.gd")   # issue 4274: left for good, not just paused by an F9 note
# Issue 1434 (LOAD22): a mesh's first draw makes its pipelines ("mesh" pipelines, up to 40 ms each on a cold profile),
# so a load that adds a station and its 34 debris pieces, or a battle's effect pools, pays all of them in one draw (the
# title backdrop's 852 ms warm and 1651 ms cold frames). While a sliced load runs, every new mesh under `root` is put on
# a render layer no camera or light draws, and a few meshes with unseen materials are given their layers back after
# each draw. Meshes whose materials and vertex formats were already given back return at once, since they make no new
# pipelines. The battle drains the queue while its camera is pulled back over the whole board (scenes/battle/battle.gd
# _warmup), so each mesh's first draw is in view, and stops watching before the effect warm-up, which spreads its own.
#
# Only the instance ids are held; a mesh freed while waiting simply drops out. The rim watcher changes
# the saved layers, not the staging mask, so it cannot make a waiting painted mesh draw early.

const BIT := 1 << 19          # render layer 20: never drawn by the battle camera or its lights
const META := &"stage_in_layers"
const MAX_STEP := 16          # most new-material meshes given back in one frame
const SLOW_MS := 200.0        # a draw that showed new meshes and took longer than this drops the count back to one
const QUICK_MS := 60.0        # a draw that showed new meshes and took less than this raises it by one

var root: Node = null
var active := false
var paused := false           # true while the effect warm-up runs (it spreads its own meshes)
var step := 1                 # new-material meshes given back after the next draw (LOAD23: starting at 2 and growing on
                              # empty draws let all four effect pools out at once, 36 pipelines in a 1.3 s title frame)
var max_step := MAX_STEP
var cam: Camera3D = null      # Artoo on PR 1445: a new material comes back only on a mesh the camera sees, so it is drawn
var draining := false         # in the drain (camera pulled back over the board) every waiting mesh may come back
var _fresh_last := 0          # new-material meshes the last draw showed for the first time
var given := 0                # meshes given back so far (the load bench reads it)
var waiting_peak := 0
var late := 0                 # meshes still waiting when the drain's 10 s ran out (0: it finished)
var _queue: Array = []        # instance ids, oldest first
var _seen := {}               # material and format key -> true, already given back once
var _pre_us := 0
var _draw_ms := 0.0
var _warmed := {}            # shader variant, vertex layout and pass, local to this build
var _warmed_instances := {}  # instance id -> layout/material key, consumed on release
var _warm_vp: SubViewport = null
var _warm_mi: MeshInstance3D = null
var _warm_vp_key := ""
const PAINT_PRIME_MIN := 4    # issue 4108: bounded parallel paint-prime concurrency (4 to 6 workers)
const PAINT_PRIME_MAX := 6

var _primed_paint := {}      # shader and vertex layout -> worker completed
var _pending_paint_queue: Array[Dictionary] = []   # queued cold shader/layout jobs, oldest first
var _pending_paint_keys := {}   # key -> true, queued or in-flight paint primes
var _active_paint_tasks := {}   # key -> {"tid": int, "work": Dictionary}, concurrent worker pool tasks
var _completed_paint_sigs: Array[String] = []   # shader keys of recently completed sibling worker primes
var _prefetched_scenes: Array[String] = []   # ship .scn paths queued via prefetch_ship_scenes
var parallel_paint_override := -1   # -1 auto (ship_warm_enabled), 0 serial, 1 parallel (tests)
var paint_prime_worker := Callable()   # optional test hook overriding _bake_one_paint_prime (headless DummyRenderer)


static func ship_warm_enabled() -> bool:
	return DisplayServer.get_name() != "headless" and RenderingServer.get_current_rendering_method() == "forward_plus"


static func paint_prime_concurrency() -> int:
	return clampi(OS.get_processor_count() / 2, PAINT_PRIME_MIN, PAINT_PRIME_MAX)


static func parallel_paint_prime_enabled(stager: RefCounted = null) -> bool:
	if stager != null and int(stager.get("parallel_paint_override")) >= 0:
		return int(stager.get("parallel_paint_override")) == 1
	return ship_warm_enabled()


func _reap_completed_paint_tasks() -> void:
	if _active_paint_tasks.is_empty():
		return
	for key in _active_paint_tasks.keys():
		var entry: Dictionary = _active_paint_tasks[key]
		var tid := int(entry["tid"])
		if WorkerThreadPool.is_task_completed(tid):
			var err := WorkerThreadPool.wait_for_task_completion(tid)
			_active_paint_tasks.erase(key)
			_pending_paint_keys.erase(key)
			if err == OK:
				_primed_paint[key] = true
				var work: Dictionary = entry.get("work", {})
				var mat := work.get("mat") as Material
				if mat != null:
					var sig := _warm_material_key(mat)
					if not _completed_paint_sigs.has(sig):
						_completed_paint_sigs.append(sig)


func take_completed_paint_sigs() -> Array[String]:
	_reap_completed_paint_tasks()
	if _completed_paint_sigs.is_empty():
		return []
	var out := _completed_paint_sigs.duplicate()
	_completed_paint_sigs.clear()
	return out


func paint_prime_callable(work: Dictionary) -> Callable:
	if paint_prime_worker.is_valid():
		return paint_prime_worker.bind(work)
	return _bake_one_paint_prime.bind(work)


func _paint_prime_work(mi: MeshInstance3D, surface: int, mat: Material) -> Dictionary:
	var mesh := mi.mesh as ArrayMesh
	if mesh == null or mi.skin != null or mesh.get_blend_shape_count() > 0 \
			or not mat is BaseMaterial3D or mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES:
		return {}
	var fmt := mesh.surface_get_format(surface)
	var key := "%s:%d" % [_warm_material_key(mat), fmt]
	if _primed_paint.has(key):
		return {"ready": true, "key": key}
	if _pending_paint_keys.has(key) or _active_paint_tasks.has(key):
		return {"queued": true, "key": key}
	var proxy := _triangle(fmt)
	if proxy == null:
		return {"ready": true, "key": key}
	return {"key": key, "mat": mat, "surface": RenderingServer.mesh_get_surface(proxy.get_rid(), 0), "fmt": fmt}


# Enqueue a cold shader/layout job without blocking other distinct cold surfaces on this ship.
# Returns true when the surface is already primed (or needs no prime), false while queued/in-flight.
func queue_paint_prime(mi: MeshInstance3D, surface: int, mat: Material) -> bool:
	_reap_completed_paint_tasks()
	var info := _paint_prime_work(mi, surface, mat)
	if info.is_empty() or bool(info.get("ready", false)):
		return true
	if bool(info.get("queued", false)):
		return false
	var key := str(info["key"])
	var fmt := int(info["fmt"])
	var work := {"key": key, "mat": info["mat"], "surface": info["surface"]}
	_pending_paint_queue.append(work)
	_pending_paint_keys[key] = true
	SKEEP.event("hold ship paint %s surface %d (%s fmt %x)" % [mi.name, surface, _warm_shader_name(mat), fmt])
	return false


# An off-tree MeshInstance3D still has renderer geometry. Binding an unseen override there can
# queue Forward+'s whole Surface pipeline batch in the next draw (cold run 6, I15_11 skin 0).
# Hold that bind until a tiny material-bearing mesh has run the engine's Mesh precompile on a
# worker. Shader alone is not a budget key: I15_11's turret reuses the gem shader in a new layout.
func paint_surface_ready(mi: MeshInstance3D, surface: int, mat: Material, seen_shader_sigs = null) -> bool:
	var ready := true
	_reap_completed_paint_tasks()
	var mesh := mi.mesh as ArrayMesh
	if mesh != null and mi.skin == null and mesh.get_blend_shape_count() == 0 \
			and mat is BaseMaterial3D and mesh.surface_get_primitive_type(surface) == Mesh.PRIMITIVE_TRIANGLES:
		var fmt := mesh.surface_get_format(surface)
		var key := "%s:%d" % [_warm_material_key(mat), fmt]
		if not _primed_paint.has(key):
			if not parallel_paint_prime_enabled(self) and not _pending_paint_queue.is_empty():
				ready = false
			else:
				ready = queue_paint_prime(mi, surface, mat)
	if seen_shader_sigs is Dictionary and not _completed_paint_sigs.is_empty():
		for sig in _completed_paint_sigs:
			seen_shader_sigs[sig] = true
		_completed_paint_sigs.clear()
	return ready


func take_paint_prime() -> Dictionary:
	_reap_completed_paint_tasks()
	if _pending_paint_queue.is_empty():
		return {}
	var work: Dictionary = _pending_paint_queue.pop_front()
	_pending_paint_keys.erase(str(work["key"]))
	return work


func finish_paint_prime(key: String) -> void:
	_primed_paint[key] = true
	_pending_paint_keys.erase(key)


# Dispatch queued paint-prime jobs from the main thread across a bounded pool of 4 to 6 concurrent
# worker tasks. Returns the count of still-pending plus still-active paint-prime jobs.
func pump_paint_primes(max_concurrent := -1) -> int:
	_reap_completed_paint_tasks()
	var cap := paint_prime_concurrency() if max_concurrent < 0 else clampi(max_concurrent, 0, PAINT_PRIME_MAX)
	while _active_paint_tasks.size() < cap and not _pending_paint_queue.is_empty():
		var work: Dictionary = _pending_paint_queue.pop_front()
		var key := str(work["key"])
		var tid := WorkerThreadPool.add_task(paint_prime_callable(work), true, "ship paint prime")
		_active_paint_tasks[key] = {"tid": tid, "work": work}
	return _active_paint_tasks.size() + _pending_paint_queue.size()


func paint_prime_active_count() -> int:
	_reap_completed_paint_tasks()
	return _active_paint_tasks.size()


func paint_prime_pending_count() -> int:
	_reap_completed_paint_tasks()
	return _active_paint_tasks.size() + _pending_paint_queue.size()


func drain_paint_primes(timeout_ms := 2000, max_concurrent := -1) -> bool:
	var deadline := Time.get_ticks_msec() + maxi(timeout_ms, 1)
	while pump_paint_primes(max_concurrent) > 0:
		if Time.get_ticks_msec() >= deadline:
			cancel_paint_primes()
			return false
		OS.delay_usec(1000)
	return true


# Cancel unstarted paint primes and retire any still-running workers cleanly so teardown never leaks tasks.
func cancel_paint_primes() -> void:
	_pending_paint_queue.clear()
	_pending_paint_keys.clear()
	_completed_paint_sigs.clear()
	if _active_paint_tasks.is_empty():
		return
	var retired: Array = []
	for key in _active_paint_tasks.keys():
		var entry: Dictionary = _active_paint_tasks[key]
		var tid := int(entry["tid"])
		if WorkerThreadPool.is_task_completed(tid):
			WorkerThreadPool.wait_for_task_completion(tid)
		else:
			retired.append({"tid": tid, "out": []})
	_active_paint_tasks.clear()
	if not retired.is_empty():
		load("res://render/ship_view.gd").retire_build([], retired)


# Issue 4108 / 4332: enqueue distinct ship .scn paths for bounded threaded prefetching.
func prefetch_ship_scenes(paths: Array) -> Array[String]:
	var started: Array[String] = load("res://render/ship_view.gd").prefetch_ship_scenes(paths)
	for p in started:
		if not _prefetched_scenes.has(p):
			_prefetched_scenes.append(p)
	return started


func pump_prefetched_scenes() -> int:
	return load("res://render/ship_view.gd").pump_prefetched_scenes()


func forget_prefetched_scenes(paths: Array) -> void:
	for p_var in paths:
		_prefetched_scenes.erase(str(p_var))


static func _bake_one_paint_prime(work: Dictionary) -> void:
	var mat: Material = work["mat"]
	var raw: Dictionary = (work["surface"] as Dictionary).duplicate()
	raw["material"] = mat.get_rid()
	var rid := RenderingServer.mesh_create_from_surfaces([raw])
	RenderingServer.free_rid(rid)


# Called on a worker after a frame let BaseMaterial3D publish its final shader. No scene nodes,
# live geometry, or nested WorkerThreadPool waits on this thread. Godot's Forward+ mesh creation
# waits for its pipelines when called from a worker, so a later proxy draw does not race this compile.
# Bounded sibling tasks are dispatched on the main thread via pump_paint_primes().
static func bake_paint_prime(work: Dictionary) -> void:
	_bake_one_paint_prime(work)


# Forward+ prepares surface pipelines even outside a camera's layers. Present a tiny triangle with
# the real vertex layout, shadow mesh layout and material before the real mesh enters the scenario.
func warm_meshes(host: Node3D, nodes: Array, label: String, keep_going := Callable(), lit := false,
		step_frame := Callable(), key_light: DirectionalLight3D = null, root_node: Node3D = null) -> bool:
	if not ship_warm_enabled():
		return true
	# Directional shadow culling also checks the drawing camera's mask in Godot 4.7. Use
	# a private viewport whose camera and light both see layer 20. The live camera and
	# shadow atlas never see these triangles, and regular stage-in stays untouched.
	var reuse_vp := lit and active
	var viewport: SubViewport
	var warm: MeshInstance3D
	var cleanup: Node
	var tree := host.get_tree()
	for source in nodes:
		var mi := source as MeshInstance3D
		var mesh := (mi.mesh if mi != null else source) as Mesh
		var array_mesh := mesh as ArrayMesh
		var prim_mesh := mesh as PrimitiveMesh
		if (array_mesh == null and prim_mesh == null) or (mi != null and mi.skin != null):
			continue
		if array_mesh != null and array_mesh.get_blend_shape_count() > 0:
			continue
		var cast_shadow := (mi.cast_shadow if mi != null else GeometryInstance3D.SHADOW_CASTING_SETTING_ON) if lit else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var gi_mode := mi.gi_mode if mi != null else GeometryInstance3D.GI_MODE_STATIC
		var overlay := mi.material_overlay if mi != null else null
		var mirrored := _is_mirrored(mi, root_node)
		var surf_count := array_mesh.get_surface_count() if array_mesh != null else 1
		var mi_warmed := 0
		for surface in surf_count:
			var fmt := 0
			if array_mesh != null:
				if array_mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES:
					continue
				fmt = array_mesh.surface_get_format(surface)
			else:
				var raw := RenderingServer.mesh_get_surface(prim_mesh.get_rid(), 0)
				if int(raw.get("primitive", -1)) != Mesh.PRIMITIVE_TRIANGLES:
					continue
				fmt = int(raw.get("format", 0))
			var mat := mi.get_active_material(surface) if mi != null else mesh.surface_get_material(surface)
			if mat == null:
				continue
			var shadow_fmt := _shadow_format(array_mesh, surface) if array_mesh != null and cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF else 0
			var key := "%s:%s:%d:%d:%d:%d:%s:%s" % [_warm_material_key(mat), _warm_material_key(overlay), fmt, shadow_fmt,
				cast_shadow, gi_mode, mirrored, lit]
			if _warmed.has(key):
				mi_warmed += 1
				continue
			var proxy := _triangle(fmt, shadow_fmt)
			if proxy == null:
				continue
			if warm == null:
				if reuse_vp:
					viewport = _ensure_warm_viewport(host, key_light)
					warm = _warm_mi
				else:
					# The next ship can share every pipeline with a previous one.
					viewport = _warm_viewport(host, key_light, cam) if lit else null
					warm = MeshInstance3D.new()
					warm.name = "PipelineWarm"
					warm.layers = BIT
					warm.set_meta(&"pipeline_warm", true)
					var parent: Node = viewport if viewport != null else host
					parent.add_child(warm)
					cleanup = viewport if viewport != null else warm
			var s := 0.5 if lit else 0.001
			warm.scale = Vector3(s, s, -s if mirrored else s)
			warm.cast_shadow = cast_shadow
			warm.gi_mode = gi_mode
			warm.mesh = proxy
			warm.material_override = mat
			warm.material_overlay = overlay
			if viewport != null:
				viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
			SKEEP.event("%s warm %s surface %d/%d (%s fmt %x shadow %x cast %d)" % [
				label, mi.name if mi != null else mesh.resource_name, surface, surf_count,
				_warm_shader_name(mat), fmt, shadow_fmt, cast_shadow])
			var continued := true
			if step_frame.is_valid():
				continued = await step_frame.call()
			else:
				await tree.process_frame
			if (not continued or not is_instance_valid(warm) or not is_instance_valid(host) or Parked.is_parked(host)
					or host.is_queued_for_deletion() or (keep_going.is_valid() and not keep_going.call())):
				if is_instance_valid(cleanup):
					cleanup.queue_free()
				elif reuse_vp:
					_drop_warm_viewport()
				return false
			_warmed[key] = true
			mi_warmed += 1
		# Issue 2655 run 6: once every surface of a staged ship mesh is warmed in _warm_viewport,
		# mark that instance so off-screen ships (such as D20_23) release immediately
		# on attach+1 instead of staying held on layer 20 until pull_back.
		if mi != null and surf_count > 0 and mi_warmed == surf_count:
			_mark_warmed_mesh(mi)
	if cleanup != null:
		cleanup.queue_free()
	elif reuse_vp and is_instance_valid(_warm_mi):
		_warm_mi.mesh = null
		_warm_mi.material_override = null
		_warm_mi.material_overlay = null
	return true


func _ensure_warm_viewport(host: Node3D, key_light: DirectionalLight3D) -> SubViewport:
	var vp_key := _warm_viewport_key(host, key_light, cam)
	if is_instance_valid(_warm_vp) and is_instance_valid(_warm_mi) and _warm_vp.get_parent() == host and _warm_vp_key == vp_key:
		return _warm_vp
	_drop_warm_viewport()
	_warm_vp = _warm_viewport(host, key_light, cam)
	_warm_vp_key = vp_key
	_warm_mi = MeshInstance3D.new()
	_warm_mi.name = "PipelineWarm"
	_warm_mi.layers = BIT
	_warm_mi.set_meta(&"pipeline_warm", true)
	_warm_vp.add_child(_warm_mi)
	return _warm_vp


func _drop_warm_viewport() -> void:
	if is_instance_valid(_warm_mi):
		_warm_mi.mesh = null
		_warm_mi.material_override = null
		_warm_mi.material_overlay = null
	if is_instance_valid(_warm_vp):
		_warm_vp.queue_free()
	_warm_vp = null
	_warm_mi = null
	_warm_vp_key = ""


func _mark_warmed_mesh(mi: MeshInstance3D) -> void:
	if mi != null and is_instance_valid(mi):
		_warmed_instances[mi.get_instance_id()] = _key(mi)


static func _warm_decals_enabled() -> bool:
	if not ResourceLoader.exists("res://render/look.gd"):
		return false
	var look = load("res://render/look.gd")
	return look != null and look.has_method("post_fx_enabled") and bool(look.post_fx_enabled("DECALS"))


static func _host_has_spot_light(host: Node3D) -> bool:
	return host != null and is_instance_valid(host) and not host.find_children("*", "SpotLight3D", true, false).is_empty()


static func _warm_viewport_key(host: Node3D, key_light: DirectionalLight3D, battle_cam: Camera3D) -> String:
	var source := host.get_viewport()
	var env := battle_cam.environment if (battle_cam != null and battle_cam.environment != null) else host.get_world_3d().environment
	return "%d:%d:%d:%s:%d:%.3f:%s:%s:%d:%d:%s:%d:%s:%s" % [
		host.get_instance_id(), source.msaa_3d, source.screen_space_aa, source.use_taa,
		source.scaling_3d_mode, source.scaling_3d_scale, source.transparent_bg, source.use_debanding,
		source.positional_shadow_atlas_size,
		env.get_instance_id() if env != null else 0,
		key_light.shadow_enabled if key_light != null else true,
		key_light.directional_shadow_mode if key_light != null else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS,
		_warm_decals_enabled(), _host_has_spot_light(host)]


static func _warm_viewport(host: Node3D, key_light: DirectionalLight3D = null, battle_cam: Camera3D = null) -> SubViewport:
	var source := host.get_viewport()
	var env := battle_cam.environment if (battle_cam != null and battle_cam.environment != null) else host.get_world_3d().environment
	var vp := SubViewport.new()
	vp.size = Vector2i(64, 64)
	vp.world_3d = World3D.new()
	vp.world_3d.environment = env
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	vp.msaa_3d = source.msaa_3d
	vp.screen_space_aa = source.screen_space_aa
	vp.use_taa = source.use_taa
	vp.scaling_3d_mode = source.scaling_3d_mode
	vp.scaling_3d_scale = source.scaling_3d_scale
	vp.transparent_bg = source.transparent_bg
	vp.use_debanding = source.use_debanding
	vp.positional_shadow_atlas_size = source.positional_shadow_atlas_size
	vp.positional_shadow_atlas_16_bits = source.positional_shadow_atlas_16_bits
	vp.positional_shadow_atlas_quad_0 = source.positional_shadow_atlas_quad_0
	vp.positional_shadow_atlas_quad_1 = source.positional_shadow_atlas_quad_1
	vp.positional_shadow_atlas_quad_2 = source.positional_shadow_atlas_quad_2
	vp.positional_shadow_atlas_quad_3 = source.positional_shadow_atlas_quad_3
	vp.mesh_lod_threshold = source.mesh_lod_threshold
	vp.use_hdr_2d = source.use_hdr_2d
	vp.vrs_mode = source.vrs_mode
	host.add_child(vp)
	var camera := Camera3D.new()
	camera.cull_mask = BIT
	camera.environment = env
	camera.position = Vector3(0, 0, 2)
	# Keep the warm triangle inside the clip range: battle_cam.near reaches 15 m at orbit distance,
	# which clipped the proxy at z = 0 behind the near plane and skipped all specialization compiles.
	camera.near = 0.5
	camera.far = 100.0
	if battle_cam != null:
		camera.fov = battle_cam.fov
	vp.add_child(camera)
	camera.make_current()
	var light := DirectionalLight3D.new() if key_light == null else key_light.duplicate(0) as DirectionalLight3D
	light.set_meta(&"pipeline_warm", true)
	light.light_cull_mask = BIT
	light.shadow_caster_mask = BIT
	if key_light == null:
		light.shadow_enabled = true
	vp.add_child(light)
	# Issue 2655 run 6: mirror the battle scene's Forward+ clustered specialization inputs
	# (secondary fill directional light, omni lights from world/fx, decals, and finale spot light)
	# on layer BIT so warmed hulls do not compile extra specializations on first main-camera draw.
	var fill := DirectionalLight3D.new()
	fill.name = "WarmFillLight"
	fill.set_meta(&"pipeline_warm", true)
	fill.light_energy = 0.25
	fill.shadow_enabled = false
	fill.light_cull_mask = BIT
	fill.shadow_caster_mask = BIT
	vp.add_child(fill)
	var omni := OmniLight3D.new()
	omni.name = "WarmOmniLight"
	omni.set_meta(&"pipeline_warm", true)
	omni.light_energy = 0.01
	omni.omni_range = 10.0
	omni.shadow_enabled = false
	omni.light_cull_mask = BIT
	omni.shadow_caster_mask = BIT
	omni.position = Vector3(0, 0, 2)
	vp.add_child(omni)
	if _warm_decals_enabled():
		var decal := Decal.new()
		decal.name = "WarmDecal"
		decal.set_meta(&"pipeline_warm", true)
		decal.cull_mask = BIT
		decal.size = Vector3(2, 2, 2)
		decal.modulate = Color(1, 1, 1, 0.01)
		vp.add_child(decal)
	if _host_has_spot_light(host):
		var spot := SpotLight3D.new()
		spot.name = "WarmSpotLight"
		spot.set_meta(&"pipeline_warm", true)
		spot.light_energy = 0.01
		spot.spot_range = 10.0
		spot.shadow_enabled = false
		spot.light_cull_mask = BIT
		spot.shadow_caster_mask = BIT
		spot.position = Vector3(0, 0, 2)
		vp.add_child(spot)
	return vp


static func _is_mirrored(mi: MeshInstance3D, root_node: Node3D) -> bool:
	if mi == null:
		return false
	var pose := mi.transform
	var parent := mi.get_parent_node_3d()
	while parent != null and parent != root_node:
		pose = parent.transform * pose
		parent = parent.get_parent_node_3d()
	if root_node != null:
		pose = root_node.transform * pose
	return pose.basis.determinant() < 0.0


static func _shadow_format(mesh: ArrayMesh, surface: int) -> int:
	var shadow := mesh.shadow_mesh as ArrayMesh
	if shadow == null or surface >= shadow.get_surface_count():
		return 0
	if shadow.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES:
		return 0
	return shadow.surface_get_format(surface)


static func _triangle_supported(fmt: int) -> bool:
	var supported := (Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TANGENT
		| Mesh.ARRAY_FORMAT_COLOR | Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_TEX_UV2 | Mesh.ARRAY_FORMAT_INDEX)
	# Destruct v2 imports TEXCOORD_2 as a pair of floats in CUSTOM0.
	if ((fmt >> Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT) & Mesh.ARRAY_FORMAT_CUSTOM_MASK) == Mesh.ARRAY_CUSTOM_RG_FLOAT:
		supported |= Mesh.ARRAY_FORMAT_CUSTOM0
	return (fmt & ((1 << Mesh.ARRAY_MAX) - 1) & ~supported) == 0 and (fmt & Mesh.ARRAY_FLAG_USE_2D_VERTICES) == 0


static func warm_keys_for(nodes: Array, lit := false, root_node: Node3D = null) -> Dictionary:
	var keys: Array[String] = []
	var unsupported := 0
	for source in nodes:
		var mi := source as MeshInstance3D
		var mesh := (mi.mesh if mi != null else source) as Mesh
		var array_mesh := mesh as ArrayMesh
		var prim_mesh := mesh as PrimitiveMesh
		if (array_mesh == null and prim_mesh == null) or (mi != null and mi.skin != null):
			continue
		if array_mesh != null and array_mesh.get_blend_shape_count() > 0:
			continue
		var cast_shadow := (mi.cast_shadow if mi != null else GeometryInstance3D.SHADOW_CASTING_SETTING_ON) if lit else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var gi_mode := mi.gi_mode if mi != null else GeometryInstance3D.GI_MODE_STATIC
		var overlay := mi.material_overlay if mi != null else null
		var mirrored := _is_mirrored(mi, root_node)
		var surf_count := array_mesh.get_surface_count() if array_mesh != null else 1
		for surface in surf_count:
			var fmt := 0
			if array_mesh != null:
				if array_mesh.surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES:
					continue
				fmt = array_mesh.surface_get_format(surface)
			else:
				var raw := RenderingServer.mesh_get_surface(prim_mesh.get_rid(), 0)
				if int(raw.get("primitive", -1)) != Mesh.PRIMITIVE_TRIANGLES:
					continue
				fmt = int(raw.get("format", 0))
			var mat := mi.get_active_material(surface) if mi != null else mesh.surface_get_material(surface)
			if mat == null:
				continue
			if not _triangle_supported(fmt):
				unsupported += 1
				continue
			var shadow_fmt := _shadow_format(array_mesh, surface) if array_mesh != null and cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF else 0
			keys.append("%s:%s:%d:%d:%d:%d:%s:%s" % [_warm_material_key(mat), _warm_material_key(overlay), fmt, shadow_fmt,
				cast_shadow, gi_mode, mirrored, lit])
	return {"keys": keys, "unsupported": unsupported}


# The PSO needs the vertex layout, not the authored data. Skip unusual formats instead of
# guessing at skin, other custom attributes or 2D layouts. Those meshes still go through stage-in.
static func _triangle(fmt: int, shadow_fmt := 0) -> ArrayMesh:
	if not _triangle_supported(fmt):
		return null
	var a := []
	a.resize(Mesh.ARRAY_MAX)
	# CW winding facing +Z (camera at (0, 0, 2) looking -Z) so CULL_BACK rasterizes front faces.
	a[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3(0, 1, 0.1), Vector3.RIGHT])
	if fmt & Mesh.ARRAY_FORMAT_NORMAL:
		a[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.BACK, Vector3.BACK, Vector3.BACK])
	if fmt & Mesh.ARRAY_FORMAT_TANGENT:
		a[Mesh.ARRAY_TANGENT] = PackedFloat32Array([1, 0, 0, 1, 1, 0, 0, 1, 1, 0, 0, 1])
	if fmt & Mesh.ARRAY_FORMAT_COLOR:
		a[Mesh.ARRAY_COLOR] = PackedColorArray([Color.WHITE, Color.WHITE, Color.WHITE])
	for slot in [Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2]:
		if fmt & (1 << slot):
			a[slot] = PackedVector2Array([Vector2.ZERO, Vector2.DOWN, Vector2.RIGHT])
	var flags := fmt & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
	if fmt & Mesh.ARRAY_FORMAT_CUSTOM0:
		a[Mesh.ARRAY_CUSTOM0] = PackedFloat32Array([0.0, 0.0, 0.0, 0.0, 0.0, 0.0])
		flags |= fmt & (Mesh.ARRAY_FORMAT_CUSTOM_MASK << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	if fmt & Mesh.ARRAY_FORMAT_INDEX:
		a[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a, [], {}, flags)
	if mesh.get_surface_count() != 1:
		return null
	if shadow_fmt != 0:
		var sm := _triangle(shadow_fmt, 0)
		if sm != null:
			mesh.shadow_mesh = sm
	return mesh


static func _warm_material_key(m: Material) -> String:
	if m == null:
		return "-"
	var key := shader_sig(m) if m is BaseMaterial3D else _mat_key(m)
	if m is BaseMaterial3D and m.next_pass != null:
		key += "+" + _warm_material_key(m.next_pass)
	return key


static func _warm_shader_name(m: Material) -> String:
	if m == null:
		return "default"
	if m is ShaderMaterial and m.shader != null:
		return "%s %08x" % [m.resource_name, m.shader.code.hash() & 0xffffffff]
	if not m is BaseMaterial3D:
		return m.get_class()
	var bits := PackedStringArray()
	for f in ["normal", "ao", "emission", "rim", "detail", "anisotropy", "clearcoat", "subsurf_scatter", "backlight"]:
		if m.get(f + "_enabled") == true:
			bits.append(f)
	return "%s [%s] alpha %d fog %d" % [m.resource_name, ",".join(bits), m.transparency, 0 if m.disable_fog else 1]


# Material parameters (including fitted UV scale) don't make pipelines. The modes, features,
# flags and texture presence do. This only deduplicates warm jobs, never replaces live materials.
static func shader_sig(bm: BaseMaterial3D) -> String:
	var p := PackedStringArray([bm.get_class(), str(bm.transparency), str(bm.blend_mode), str(bm.cull_mode),
		str(bm.depth_draw_mode), str(bm.shading_mode), str(bm.diffuse_mode), str(bm.specular_mode), str(bm.texture_filter),
		str(bm.billboard_mode), str(bm.detail_blend_mode), str(bm.detail_uv_layer), str(bm.distance_fade_mode),
		str(bm.alpha_antialiasing_mode), str(bm.emission_operator), str(bm.texture_repeat),
		str(bm.metallic_texture_channel), str(bm.roughness_texture_channel), str(bm.ao_texture_channel),
		str(bm.stencil_mode), str(bm.stencil_flags), str(bm.stencil_compare),
		str(bm.grow), str(bm.proximity_fade_enabled)])
	var bits := ""
	for f in BaseMaterial3D.FEATURE_MAX:
		bits += "1" if bm.get_feature(f) else "0"
	bits += "|"
	for f in BaseMaterial3D.FLAG_MAX:
		bits += "1" if bm.get_flag(f) else "0"
	bits += "|"
	for t in BaseMaterial3D.TEXTURE_MAX:
		bits += "1" if bm.get_texture(t) != null else "0"
	p.append(bits)
	return ",".join(p)


func start(r: Node) -> void:
	root = r
	if active or r == null or not r.is_inside_tree():
		return
	active = true
	var tree := r.get_tree()
	if not tree.node_added.is_connected(_added):
		tree.node_added.connect(_added)
	if not RenderingServer.frame_pre_draw.is_connected(_on_pre):
		RenderingServer.frame_pre_draw.connect(_on_pre)
	if not RenderingServer.frame_post_draw.is_connected(_on_post):
		RenderingServer.frame_post_draw.connect(_on_post)


# Godot 4.7.2 (#121989): changing layers on an in-tree VisualInstance3D while it sits in a
# RenderingServer scenario leaves positional lights' paired-geometry tables out of step
# ("BUG, indexing did not unpair geometries from light." at light exit/free). Stepping the
# instance RID out of its scenario, updating the mask, and stepping back in unpairs and
# re-pairs cleanly without firing node_added, _exit_tree/_enter_tree, or owner churn.
static func set_layers_safe(g: VisualInstance3D, mask: int) -> void:
	if g == null or not is_instance_valid(g) or g.layers == mask:
		return
	if not g.is_inside_tree():
		g.layers = mask
		return
	var world := g.get_world_3d()
	var inst := g.get_instance()
	if world == null or not world.scenario.is_valid() or not inst.is_valid():
		g.layers = mask
		return
	RenderingServer.instance_set_scenario(inst, RID())
	g.layers = mask
	RenderingServer.instance_set_scenario(inst, world.scenario)


static func set_light_masks_safe(light: Light3D, cull_mask: int, shadow_mask := -1) -> void:
	if light == null or not is_instance_valid(light):
		return
	var next_shadow := light.shadow_caster_mask if shadow_mask < 0 else shadow_mask
	if light.light_cull_mask == cull_mask and light.shadow_caster_mask == next_shadow:
		return
	var world := light.get_world_3d() if light.is_inside_tree() else null
	var inst := light.get_instance() if world != null else RID()
	if world != null and world.scenario.is_valid() and inst.is_valid():
		RenderingServer.instance_set_scenario(inst, RID())
		light.light_cull_mask = cull_mask
		light.shadow_caster_mask = next_shadow
		RenderingServer.instance_set_scenario(inst, world.scenario)
	else:
		light.light_cull_mask = cull_mask
		light.shadow_caster_mask = next_shadow


# the battle's camera and key light never draw the staging layer
static func hide_layer_from(cam: Camera3D, lights: Array) -> void:
	if cam != null:
		cam.cull_mask &= ~BIT
	for l in lights:
		if l is Light3D:
			var light := l as Light3D
			set_light_masks_safe(light, light.light_cull_mask & ~BIT, light.shadow_caster_mask & ~BIT)


static func visible_layers(g: GeometryInstance3D) -> int:
	return int(g.get_meta(META)) if g.has_meta(META) and g.layers == BIT else g.layers


static func set_visible_layers(g: GeometryInstance3D, mask: int) -> void:
	if g.has_meta(META) and g.layers == BIT:
		g.set_meta(META, mask)
	else:
		set_layers_safe(g, mask)


static func add_visible_layer(g: GeometryInstance3D, mask: int) -> void:
	set_visible_layers(g, visible_layers(g) | mask)


static func clear_visible_layer(g: GeometryInstance3D, mask: int) -> void:
	set_visible_layers(g, visible_layers(g) & ~mask)


# stop watching new meshes and give every waiting one back now (a load that ends or is stopped)
func stop() -> void:
	_drop_warm_viewport()
	_unhook()
	for id in _queue:
		_give(instance_from_id(id))
	_queue.clear()
	_warmed_instances.clear()
	cancel_paint_primes()
	if not _prefetched_scenes.is_empty():
		load("res://render/ship_view.gd").retire_prefetched_scenes(_prefetched_scenes)
		_prefetched_scenes.clear()
	_primed_paint.clear()
	active = false


# issue 3055 (Artoo on PR 3079): a kept battle stage reuses this stager for every battle of a session, and _seen and
# _warmed name some materials, shaders and particle nodes by instance id. Between battles, drop every key that names an
# object no longer alive, so both tables stay bounded by what still exists (a key of a freed object can never match
# again). Returns how many keys went.
func prune_freed() -> int:
	var dropped := 0
	for pair in [[_seen, true], [_warmed, false]]:
		var table: Dictionary = pair[0]
		for key in table.keys():
			if not _key_alive(String(key), pair[1]):
				table.erase(key)
				dropped += 1
	return dropped


# Debris can share the completed keys without keeping this StageIn or its viewport alive.
static func prune_warm_dict(table: Dictionary) -> int:
	var dropped := 0
	for key in table.keys():
		if not _key_alive(String(key), false):
			table.erase(key)
			dropped += 1
	return dropped


func seen_count() -> int:
	return _seen.size() + _warmed.size()


# a key's object ids: material and shader tokens "m<id>" and "s<id>" (_mat_key; a resource's id is negative), split on
# the key's own separators; in a _seen key, a whole "|" part of digits is a particle node's id (_key). Surface formats
# always follow a ":".
static func _key_alive(key: String, node_parts: bool) -> bool:
	var parts := key.split("|")
	for i in parts.size():
		var part := parts[i]
		if node_parts and i > 0 and part.is_valid_int():
			if not is_instance_id_valid(int(part)):
				return false
			continue
		for tok in part.replace("+", ":").replace(",", ":").split(":"):
			if tok.length() > 1 and (tok[0] == "s" or tok[0] == "m") and tok.substr(1).is_valid_int() \
					and not is_instance_id_valid(int(tok.substr(1))):
				return false
	return true


# give the waiting meshes back over the next draws; returns once all are back, the load was stopped, or 10 s passed (then
# the rest keep coming back a step a draw, never all at once, and the load log says INCOMPLETE)
func drain(tree: SceneTree) -> void:
	if tree.node_added.is_connected(_added):
		tree.node_added.disconnect(_added)
	var t0 := Time.get_ticks_msec()
	var drawn := DisplayServer.get_name() != "headless"
	draining = true
	while not _queue.is_empty() and active and Time.get_ticks_msec() - t0 < 10000:
		await tree.process_frame
		if not drawn:
			_on_post()   # a headless sliced check (--sliced-load) draws nothing: give back a step a frame all the same
	if not active:
		return
	if _queue.is_empty():
		print("[load] stage-in drained: %d meshes given back, at most %d waiting, in %d ms" % [given, waiting_peak, Time.get_ticks_msec() - t0])
		stop()
		return
	# Artoo on PR 1445: a drain past 10 s never gives the rest back in one frame; they keep coming back a step a draw
	# while the battle goes on, and the load line says so
	late = _queue.size()
	print("[load] stage-in INCOMPLETE after %d ms: %d meshes still waiting (given back %d, at most %d waiting); the rest follow a step a draw" % [Time.get_ticks_msec() - t0, late, given, waiting_peak])
	if not drawn:
		stop()


func waiting() -> int:
	return _queue.size()


func _unhook() -> void:
	if root != null and is_instance_valid(root) and root.is_inside_tree():
		var tree := root.get_tree()
		if tree.node_added.is_connected(_added):
			tree.node_added.disconnect(_added)
	if RenderingServer.frame_pre_draw.is_connected(_on_pre):
		RenderingServer.frame_pre_draw.disconnect(_on_pre)
	if RenderingServer.frame_post_draw.is_connected(_on_post):
		RenderingServer.frame_post_draw.disconnect(_on_post)


func _added(n: Node) -> void:
	if root == null or not is_instance_valid(root) or not root.is_ancestor_of(n) or n.has_meta(&"pipeline_warm"):
		return
	if n is Light3D:
		hide_layer_from(null, [n])   # a light added during the load (the world's) never draws a waiting mesh either
		return
	if paused or not (n is GeometryInstance3D):
		return
	var g := n as GeometryInstance3D
	if g.has_meta(META) or g.layers == BIT:
		return   # re-entered while still waiting
	g.set_meta(META, g.layers)
	set_layers_safe(g, BIT)
	_queue.append(g.get_instance_id())
	waiting_peak = maxi(waiting_peak, _queue.size())


func _on_pre() -> void:
	_pre_us = Time.get_ticks_usec()


func _on_post() -> void:
	if not _prefetched_scenes.is_empty():
		pump_prefetched_scenes()
	if _pre_us > 0:
		_draw_ms = (Time.get_ticks_usec() - _pre_us) / 1000.0
	# only a draw that showed new materials says what the next ones may cost
	if _fresh_last > 0:
		if _draw_ms > SLOW_MS:
			step = 1
		elif _draw_ms < QUICK_MS:
			step = mini(max_step, step + 1)
	var fresh := 0
	var keep: Array = []
	for id in _queue:
		var n = instance_from_id(id)
		if n == null or not is_instance_valid(n):
			_warmed_instances.erase(id)
			continue
		var g := n as GeometryInstance3D
		var key := _key(g)
		var warmed: bool = _warmed_instances.get(id, "") == key
		_warmed_instances.erase(id)
		if warmed or _seen.has(key):
			_give(g)
		elif fresh < step and (draining or _in_view(g)):
			fresh += 1
			_seen[key] = true
			_give(g)
		else:
			keep.append(id)
	_queue = keep
	_fresh_last = fresh
	if _queue.is_empty() and late > 0:
		stop()   # a drain that ran past its time has given the last ones back


func _give(n) -> void:
	if n == null or not is_instance_valid(n) or not (n is GeometryInstance3D):
		return
	var g := n as GeometryInstance3D
	if g.has_meta(META):
		if g.layers == BIT:
			set_layers_safe(g, int(g.get_meta(META)))
		g.remove_meta(META)
	given += 1


# what makes a mesh's pipelines: its node type, its materials and its surfaces' vertex formats
static func _key(g: GeometryInstance3D) -> String:
	var parts := PackedStringArray([g.get_class(), _mat_key(g.material_overlay)])
	if g.material_override != null:
		parts.append(_mat_key(g.material_override))
	var mesh: Mesh = null
	if g is MeshInstance3D:
		mesh = (g as MeshInstance3D).mesh
	elif g is MultiMeshInstance3D and (g as MultiMeshInstance3D).multimesh != null:
		mesh = (g as MultiMeshInstance3D).multimesh.mesh
	if mesh != null:
		for i in mesh.get_surface_count():
			var m: Material = null
			if g is MeshInstance3D:
				m = (g as MeshInstance3D).get_active_material(i)
			if m == null:
				m = mesh.surface_get_material(i)
			parts.append("%s:%d" % [_mat_key(m), mesh.surface_get_format(i) if mesh is ArrayMesh else 0])
	else:
		parts.append(str(g.get_instance_id()))   # particles and others: never shared
	return "|".join(parts)


# materials of one shader share their pipelines; a standard material is keyed by itself
static func _mat_key(m: Material) -> String:
	if m == null:
		return "-"
	var k := ""
	if m is ShaderMaterial and (m as ShaderMaterial).shader != null:
		k = "s%d" % (m as ShaderMaterial).shader.get_instance_id()
	else:
		k = "m%d" % m.get_instance_id()
	if m.next_pass != null:
		k += "+" + _mat_key(m.next_pass)
	return k


# a mesh with a material not yet drawn comes back only where the camera will draw it, so the next draw makes its
# pipelines and the same-material meshes after it really find them made (Artoo on PR 1445); without a camera, always
func _in_view(g: GeometryInstance3D) -> bool:
	if cam == null or not is_instance_valid(cam) or not cam.is_inside_tree() or not g.is_inside_tree():
		return true
	var box := g.global_transform * g.get_aabb()
	if box.has_point(cam.global_position):
		return true
	for i in 8:
		if cam.is_position_in_frustum(box.get_endpoint(i)):
			return true
	return cam.is_position_in_frustum(box.get_center())
