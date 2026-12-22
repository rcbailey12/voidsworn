extends SceneTree
# Issue 4332 (Pre-Export-5 P0 Hardening): cap concurrent threaded hull scene loads below WorkerThreadPool capacity
# so Forward+ Vulkan shader compilation (which shares the same pool) always has free worker threads.
#   1. prefetch_cap(threads) leaves guaranteed shader-compile headroom across 1..32 thread pools and honors
#      threading/worker_pool/max_threads;
#   2. 24+ unique paths passed to prefetch_ship_scenes() never exceed prefetch_cap() active worker loads at once,
#      automatically refill freed slots as earlier loads complete (even before collect_prefetched), honor
#      promote_prefetched_scene(), and collect every path cleanly;
#   3. still-running retired loads count toward the same in-flight budget so leave-and-reenter never overshoots;
#   4. retire_prefetched_scenes() and StageIn.stop() drop queued paths immediately without starting abandoned loads;
#   5. real sliced Battle loads (_preload_hulls -> _make_views_sliced -> park_stage -> reset_encounter -> next battle)
#      complete cleanly across default, 4-thread, and 2-thread pools with zero leaked prefetches or retired jobs.

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const HT := preload("res://render/hull_table.gd")
const StageIn := preload("res://render/stage_in.gd")
const SV := preload("res://render/ship_view.gd")
const FX := preload("res://fx/fx.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const LIMIT_MS := 60000


class HeldLoader extends ResourceFormatLoader:
	var mutex := Mutex.new()
	var current_loading := 0
	var peak_loading := 0
	var started_paths: Array[String] = []
	var released := {}
	var release_all := false

	func reset() -> void:
		mutex.lock()
		current_loading = 0
		peak_loading = 0
		started_paths.clear()
		released.clear()
		release_all = false
		mutex.unlock()

	func release(path: String) -> void:
		mutex.lock()
		released[path] = true
		mutex.unlock()

	func release_many(paths: Array) -> void:
		mutex.lock()
		for p in paths:
			released[str(p)] = true
		mutex.unlock()

	func open_all() -> void:
		mutex.lock()
		release_all = true
		mutex.unlock()

	func snapshot() -> Dictionary:
		mutex.lock()
		var out := {
			"current": current_loading,
			"peak": peak_loading,
			"started": started_paths.duplicate(),
		}
		mutex.unlock()
		return out

	func _is_open(path: String) -> bool:
		mutex.lock()
		var ok := release_all or released.has(path)
		mutex.unlock()
		return ok

	func _get_recognized_extensions() -> PackedStringArray:
		return PackedStringArray(["held4332"])

	func _exists(path: String) -> bool:
		return path.ends_with(".held4332")

	func _load(path: String, _original: String, _sub_threads: bool, _cache_mode: int) -> Variant:
		mutex.lock()
		current_loading += 1
		if current_loading > peak_loading:
			peak_loading = current_loading
		if not started_paths.has(path):
			started_paths.append(path)
		mutex.unlock()
		var t0 := Time.get_ticks_msec()
		while not _is_open(path) and Time.get_ticks_msec() - t0 < 15000:
			OS.delay_msec(2)
		mutex.lock()
		current_loading -= 1
		mutex.unlock()
		var res := Curve.new()
		res.resource_name = path.get_file()
		return res


var failures := 0
var loader := HeldLoader.new()


func _init() -> void:
	GUARD.arm(self, "hull_prefetch_cap_4332_check", 180)
	ResourceLoader.add_resource_format_loader(loader, true)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ok: ", what)
	else:
		failures += 1
		printerr("FAIL: ", what)


func _until(done: Callable, limit_ms := LIMIT_MS) -> bool:
	var t0 := Time.get_ticks_msec()
	while not done.call():
		if Time.get_ticks_msec() - t0 > limit_ms:
			return false
		await process_frame
	return true


func _run() -> void:
	_test_cap_formula()
	await _test_bounded_queue_24_paths()
	await _test_retired_budget_and_reenter()
	await _test_retire_drops_queued_without_starting()
	await _test_real_sliced_battle_lifecycle()
	await _test_sliced_battle_queued_scn_hulls()
	loader.open_all()
	SV.drain_build()
	var all_clear := func() -> bool:
		return (FX.retired_count() == 0 and SV.retired_build_count() == 0
			and SV.prefetch_queued_count() == 0 and SV.prefetch_in_flight_count() == 0
			and Battle._detached_thinks.is_empty())
	_check(await _until(all_clear, 20000),
		"zero retired workers or pending prefetches remain at exit")
	ResourceLoader.remove_resource_format_loader(loader)
	StaticCaches.clear_all()
	await process_frame
	print("hull_prefetch_cap_4332_check: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(0 if failures == 0 else 1)


# 1. Cap calculation across simulated thread counts and ProjectSettings max_threads.
func _test_cap_formula() -> void:
	print("--- 1. prefetch_cap headroom formula ---")
	_check(SV.prefetch_cap(1) == 1, "prefetch_cap(1) == 1")
	var expected := {2: 1, 4: 2, 6: 3, 8: 4, 12: 6, 16: 8, 24: 8, 32: 8}
	for t: int in [2, 4, 6, 8, 12, 16, 24, 32]:
		var cap := SV.prefetch_cap(t)
		var headroom := t - cap
		_check(cap == int(expected[t]) and cap >= 1 and cap <= t / 2 and headroom >= 1,
			"prefetch_cap(%d) == %d (headroom %d)" % [t, cap, headroom])
		if t >= 8:
			_check(headroom >= 4, "prefetch_cap(%d) leaves >= 4 free threads (%d)" % [t, headroom])
		if t >= 16:
			_check(headroom >= 8 and cap <= SV.PREFETCH_CAP_MAX,
				"prefetch_cap(%d) leaves >= 8 free threads and respects PREFETCH_CAP_MAX" % t)
	var old_setting = ProjectSettings.get_setting("threading/worker_pool/max_threads", -1)
	var old_override := SV._prefetch_cap_override
	SV._prefetch_cap_override = -1
	for t: int in [2, 4, 8, 16]:
		ProjectSettings.set_setting("threading/worker_pool/max_threads", t)
		_check(SV.prefetch_cap() == SV.prefetch_cap(t),
			"prefetch_cap() honors threading/worker_pool/max_threads=%d (%d)" % [t, SV.prefetch_cap()])
	ProjectSettings.set_setting("threading/worker_pool/max_threads", old_setting)
	SV._prefetch_cap_override = old_override


# 2. 24 unique paths respect prefetch_cap(), refill automatically as loads finish, and collect cleanly.
func _test_bounded_queue_24_paths() -> void:
	print("--- 2. bounded queue across 24 unique paths ---")
	loader.reset()
	SV.retire_prefetched_scenes()
	SV.drain_build()
	var cap := SV.prefetch_cap()
	var paths: Array[String] = []
	for i in 24:
		paths.append("user://cap4332_b1_%02d.held4332" % i)
	# Include duplicates and an empty path to verify deduplication and roster order preservation.
	var raw: Array = ["", paths[0]]
	raw.append_array(paths)
	raw.append(paths[5])
	var accepted := SV.prefetch_ship_scenes(raw)
	_check(accepted == paths, "prefetch_ship_scenes accepted all 24 distinct paths in roster order (%d)" % accepted.size())
	_check(SV.prefetch_queued_count() == 24 - cap,
		"queued count is 24 - cap (%d == %d)" % [SV.prefetch_queued_count(), 24 - cap])
	_check(SV.prefetch_in_flight_count() <= cap,
		"in-flight count <= cap (%d <= %d)" % [SV.prefetch_in_flight_count(), cap])

	# Wait until at least 1 active slot enters HeldLoader, then hold for a few frames.
	# Godot's WorkerThreadPool bounds low-priority ResourceLoader tasks below cap on larger pools,
	# so check both ResourceLoader in-flight count == cap and HeldLoader peak <= cap.
	var entered := await _until(func() -> bool:
		return loader.snapshot()["started"].size() >= 1, 10000)
	for _f in 5:
		await process_frame
	var snap1 := loader.snapshot()
	var active_first := 0
	for i in cap:
		if ResourceLoader.load_threaded_get_status(paths[i]) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			active_first += 1
	_check(entered and active_first == cap and snap1["started"].size() <= cap and snap1["peak"] <= cap,
		"exactly %d paths in ResourceLoader while held (active=%d, loader_started=%d, peak=%d)" % [
			cap, active_first, snap1["started"].size(), snap1["peak"]])
	for i in range(cap, 24):
		var p: String = paths[i]
		_check(SV.is_prefetch_queued(p) and SV.is_prefetch_pending(p) and SV.has_prefetched_scene(p),
			"queued path %d reports queued/pending/owned" % i)
		if i > cap + 1:
			break   # check a representative sample cleanly without log spam
	_check(not snap1["started"].has(paths[23]), "tail path 23 has not started yet")

	# Promote the tail path (paths[23]) to the front of the queue, then release 1 active path without collecting it.
	SV.promote_prefetched_scene(paths[23])
	_check(SV._queued_loads[0] == paths[23], "promote_prefetched_scene moved path 23 to front of queue")
	loader.release(paths[0])
	var promoted_requested := await _until(func() -> bool:
		return not SV.is_prefetch_queued(paths[23]), 10000)
	var snap2 := loader.snapshot()
	var p23_st := ResourceLoader.load_threaded_get_status(paths[23])
	_check(promoted_requested and (p23_st == ResourceLoader.THREAD_LOAD_IN_PROGRESS or p23_st == ResourceLoader.THREAD_LOAD_LOADED)
		and SV.is_prefetch_queued(paths[cap]) and snap2["peak"] <= cap and SV.prefetch_in_flight_count() <= cap,
		"releasing 1 uncollected load refilled the slot with promoted path 23 ahead of path %d (peak=%d <= %d)" % [
			cap, snap2["peak"], cap])
	_check(ResourceLoader.load_threaded_get_status(paths[0]) == ResourceLoader.THREAD_LOAD_LOADED,
		"paths[0] stayed LOADED while slot refilled without requiring collect_prefetched first")

	# Release the rest of the first wave (paths[1..cap-1] + paths[23]), verify the next wave starts automatically.
	var wave1: Array = []
	for i in range(1, cap):
		wave1.append(paths[i])
	wave1.append(paths[23])
	loader.release_many(wave1)
	var expected_queued := maxi(0, 24 - (cap * 2 + 1))
	var wave2_queued := await _until(func() -> bool:
		return SV.prefetch_queued_count() <= expected_queued, 10000)
	var snap3 := loader.snapshot()
	_check(wave2_queued and snap3["peak"] <= cap and SV.prefetch_in_flight_count() <= cap,
		"second wave filled freed slots automatically within cap (queued=%d <= %d, peak=%d <= %d)" % [
			SV.prefetch_queued_count(), expected_queued, snap3["peak"], cap])

	# Release all remaining paths and drain queue completely via automatic process_frame pumping.
	loader.open_all()
	var all_done := await _until(func() -> bool:
		return SV.prefetch_queued_count() == 0 and SV.prefetch_in_flight_count() == 0, 15000)
	var snap4 := loader.snapshot()
	_check(all_done and snap4["started"].size() == 24 and snap4["peak"] <= cap,
		"all 24 paths finished with peak concurrency %d <= %d" % [snap4["peak"], cap])

	var collected := 0
	for p in paths:
		var res := SV.collect_prefetched(p)
		if res != null and res.resource_name == p.get_file() and not SV.has_prefetched_scene(p):
			collected += 1
	_check(collected == 24 and SV.retired_build_count() == 0 and not SV._pumping,
		"all 24 paths collected cleanly and pump disconnected (%d/24)" % collected)


# 3. Still-running retired loads count toward the active in-flight cap.
func _test_retired_budget_and_reenter() -> void:
	print("--- 3. retired loads count toward in-flight cap ---")
	loader.reset()
	var cap := SV.prefetch_cap()
	var retired_paths: Array[String] = []
	for i in cap:
		retired_paths.append("user://cap4332_ret_%02d.held4332" % i)
	var new_paths: Array[String] = []
	for i in 6:
		new_paths.append("user://cap4332_new_%02d.held4332" % i)

	var started_ret := SV.prefetch_ship_scenes(retired_paths)
	_check(started_ret.size() == cap, "started %d paths to retire" % cap)
	_check(await _until(func() -> bool: return loader.snapshot()["started"].size() >= 1, 10000),
		"retired batch entered loader before retire")
	SV.retire_prefetched_scenes(retired_paths)
	_check(SV.retired_build_count() == cap and SV.prefetch_in_flight_count() == cap,
		"retired loads occupy all %d in-flight slots" % cap)

	# Immediately request 6 new paths for the next battle: NONE may start while retired loads fill the cap.
	var accepted_new := SV.prefetch_ship_scenes(new_paths)
	for _f in 5:
		await process_frame
	var snap1 := loader.snapshot()
	_check(accepted_new == new_paths and SV.prefetch_queued_count() == 6 and snap1["peak"] <= cap
		and ResourceLoader.load_threaded_get_status(new_paths[0]) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE,
		"re-enter battle queued all 6 paths while %d retired loads filled cap (peak=%d)" % [cap, snap1["peak"]])

	# Release 1 retired load -> reap_build() + pump must immediately request new_paths[0] without exceeding cap.
	loader.release(retired_paths[0])
	var first_new_requested := await _until(func() -> bool:
		return not SV.is_prefetch_queued(new_paths[0]), 10000)
	var snap2 := loader.snapshot()
	var n0_st := ResourceLoader.load_threaded_get_status(new_paths[0])
	_check(first_new_requested and (n0_st == ResourceLoader.THREAD_LOAD_IN_PROGRESS or n0_st == ResourceLoader.THREAD_LOAD_LOADED)
		and SV.prefetch_queued_count() == 5 and snap2["peak"] <= cap and SV.prefetch_in_flight_count() <= cap,
		"freeing 1 retired load requested new_paths[0] within cap (queued=%d, peak=%d <= %d)" % [
			SV.prefetch_queued_count(), snap2["peak"], cap])

	loader.open_all()
	var retired_clear := func() -> bool:
		return (SV.retired_build_count() == 0 and SV.prefetch_queued_count() == 0
			and SV.prefetch_in_flight_count() == 0)
	_check(await _until(retired_clear, 15000),
		"retired and new loads all finished cleanly")
	for p in new_paths:
		var res := SV.collect_prefetched(p)
		_check(res != null and res.resource_name == p.get_file(), "collected %s after retired drain" % p.get_file())
		break   # spot-check first, collect all below
	for i in range(1, new_paths.size()):
		SV.collect_prefetched(new_paths[i])
	_check(SV.retired_build_count() == 0 and not SV._pumping, "zero retired loads left after re-enter drain")


# 4. retire_prefetched_scenes() / StageIn.stop() drop queued paths without ever starting them.
func _test_retire_drops_queued_without_starting() -> void:
	print("--- 4. retire drops queued paths without starting abandoned loads ---")
	loader.reset()
	var cap := SV.prefetch_cap()
	var paths: Array[String] = []
	for i in (cap + 8):
		paths.append("user://cap4332_can_%02d.held4332" % i)
	var stager := StageIn.new()
	var accepted := stager.prefetch_ship_scenes(paths)
	_check(accepted.size() == cap + 8 and SV.prefetch_queued_count() == 8,
		"StageIn queued 8 overflow paths above cap %d" % cap)
	_check(await _until(func() -> bool: return loader.snapshot()["started"].size() >= 1, 10000)
		and SV.prefetch_in_flight_count() == cap,
		"initial %d paths active in ResourceLoader before cancel" % cap)

	stager.stop()
	_check(SV.prefetch_queued_count() == 0 and not SV._pumping,
		"StageIn.stop() cleared queued paths and disconnected pump immediately")
	var queued_leaked := 0
	for i in range(cap, paths.size()):
		var p: String = paths[i]
		if SV.has_prefetched_scene(p) or SV.has_retired_load(p) \
				or ResourceLoader.load_threaded_get_status(p) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			queued_leaked += 1
	_check(queued_leaked == 0, "zero cancelled queued paths remain owned or active in ResourceLoader")

	loader.open_all()
	_check(await _until(func() -> bool: return SV.retired_build_count() == 0, 10000),
		"active cancelled loads reaped cleanly")
	for _f in 3:
		await process_frame
	var snap := loader.snapshot()
	var abandoned_started := 0
	for i in range(cap, paths.size()):
		if snap["started"].has(paths[i]):
			abandoned_started += 1
	_check(abandoned_started == 0 and snap["started"].size() == cap,
		"zero cancelled queued paths ever entered ResourceLoader (%d abandoned started)" % abandoned_started)


func _scenario(seed_val: int) -> Dictionary:
	return {
		"seed": seed_val, "sector": 1, "admiral": "vex",
		"fleet": ["penitent", "harrow", "warden"], "fac": "hullbreakers",
		"obj": "rout", "shape": "open", "map": "belt", "dep": "line", "kind": "battle", "undo": true,
	}


func _make_api(seed_val: int) -> API:
	var a := API.new()
	a.load_rules()
	a.structured_events = true
	a.new_battle_scenario(_scenario(seed_val), seed_val)
	return a


# 5. Real sliced Battle load -> park_stage mid-load -> reset_encounter -> next battle.
func _test_real_sliced_battle_lifecycle() -> void:
	print("--- 5. real sliced Battle lifecycle (pool_threads=%d, cap=%d) ---" % [
		SV._worker_pool_threads(), SV.prefetch_cap()])
	var b := Battle.new()
	b.stage_mode = true
	b.external = true
	b.softlock_s = 1.0e9
	b.args = {"sliced-load": true, "quality": "high", "no-tips": true, "taa": false}
	root.add_child(b)

	# Battle 1: full sliced load.
	b.begin_with(_make_api(4332))
	var ok1 := await _until(func() -> bool: return b.cover_drop_us > 0, LIMIT_MS)
	_check(ok1 and not b.views.is_empty() and b._preload.is_empty()
		and SV.prefetch_queued_count() == 0 and SV.prefetch_in_flight_count() == 0,
		"battle 1 sliced load completed cleanly (%d views, phase=%s)" % [b.views.size(), b.load_phase])

	# Park mid-load on a second start, reset, unpark, and load battle 2 to completion.
	b.park_stage()
	_check(b.reset_encounter(), "stage reset after battle 1")
	b.args = {"sliced-load": true, "quality": "high", "no-tips": true, "taa": false}
	b.unpark_stage()
	b.begin_with(_make_api(4333))
	var reached_mid := await _until(func() -> bool:
		return b.load_phase in ["board_build", "board", "world_build", "ships", "after_ships"] or b.cover_drop_us > 0,
		LIMIT_MS)
	b.park_stage()
	_check(reached_mid and b._preload.is_empty() and SV.prefetch_queued_count() == 0,
		"park_stage() dropped preloads and queued prefetches cleanly")
	_check(b.reset_encounter(), "stage reset after mid-load park")
	b.args = {"sliced-load": true, "quality": "high", "no-tips": true, "taa": false}
	b.unpark_stage()
	b.begin_with(_make_api(4334))
	var ok2 := await _until(func() -> bool: return b.cover_drop_us > 0, LIMIT_MS)
	_check(ok2 and not b.views.is_empty() and b._preload.is_empty()
		and SV.prefetch_queued_count() == 0 and SV.prefetch_in_flight_count() == 0,
		"battle 2 sliced load completed cleanly after mid-load park (%d views)" % b.views.size())

	b.park_stage()
	b.queue_free()
	await process_frame


func _write_dummy_hull_scene(path: String, label: String) -> bool:
	var root_n := Node3D.new()
	root_n.name = label
	var mi := MeshInstance3D.new()
	mi.name = label + "_mesh"
	var box := BoxMesh.new()
	box.size = Vector3(1.0, 0.3, 0.4)
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mi.mesh = am
	root_n.add_child(mi)
	mi.owner = root_n
	var ps := PackedScene.new()
	var ok := ps.pack(root_n) == OK and ResourceSaver.save(ps, path) == OK
	root_n.free()
	return ok


# 6. End-to-end Battle._preload_hulls -> _make_views_sliced with overflow queued .scn hulls.
func _test_sliced_battle_queued_scn_hulls() -> void:
	print("--- 6. end-to-end Battle sliced load with queued .scn hulls ---")
	var dir_path := "user://cap4332_scn"
	DirAccess.make_dir_recursive_absolute(dir_path)
	var scen := {
		"seed": 4335, "sector": 1, "admiral": "vex",
		"fleet": ["penitent", "harrow", "warden", "penitent"],
		"enemies": ["c_raider", "h_picket", "b_drone", "d_jackal"],
		"fac": "hullbreakers", "obj": "rout", "shape": "open", "map": "belt",
		"dep": "line", "kind": "battle", "undo": true,
	}
	var a := API.new()
	a.load_rules()
	a.structured_events = true
	a.new_battle_scenario(scen, 4335)
	var v: Dictionary = a.view()
	var old_man = SV._manifest
	var old_override := SV._prefetch_cap_override
	var ships := {}
	var created: Array[String] = []
	for u in v.get("units", []):
		if bool(u.get("squadron", false)) or str(u.get("cls", "")) == "Squadron":
			continue
		var fac := str(u.get("fac", "meridian"))
		var cls := str(u.get("cls", "Frigate"))
		var code := HT.template_code(fac, cls, str(u.get("tpl", "")), {})
		if code.is_empty() or ships.has(code):
			continue
		var scn_path := dir_path.path_join("%s.scn" % code)
		if _write_dummy_hull_scene(scn_path, code):
			ships[code] = {"res": scn_path}
			created.append(scn_path)
	SV._manifest = {"ships": ships}
	SV._prefetch_cap_override = 1

	var b := Battle.new()
	b.stage_mode = true
	b.external = true
	b.softlock_s = 1.0e9
	b.args = {"sliced-load": true, "quality": "high", "no-tips": true, "taa": false}
	root.add_child(b)
	b.begin_with(a)

	var max_in_flight := 0
	var saw_queued := false
	var t0 := Time.get_ticks_msec()
	while b.cover_drop_us < 0 and Time.get_ticks_msec() - t0 < LIMIT_MS:
		max_in_flight = maxi(max_in_flight, SV.prefetch_in_flight_count())
		if SV.prefetch_queued_count() > 0:
			saw_queued = true
		await process_frame
	_check(b.cover_drop_us > 0 and b.errors.is_empty() and created.size() >= 4,
		"battle with %d distinct .scn hulls loaded under cap=1 (phase=%s, errors=%s)" % [
			created.size(), b.load_phase, str(b.errors)])
	_check(max_in_flight <= 1, "peak in-flight hull .scn loads stayed <= 1 (%d)" % max_in_flight)
	_check(b.views.size() == v.get("units", []).size() and b._preload.is_empty()
		and SV.prefetch_queued_count() == 0 and SV.prefetch_in_flight_count() == 0,
		"all %d views built with zero leftover prefetches (saw_queued=%s)" % [b.views.size(), str(saw_queued)])

	b.park_stage()
	b.queue_free()
	await process_frame
	SV._prefetch_cap_override = old_override
	SV._manifest = old_man
	for p in created:
		DirAccess.remove_absolute(p)
	DirAccess.remove_absolute(dir_path)
