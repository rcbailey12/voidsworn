extends SceneTree
# Issue 4332 (Pre-Export-5 P0 Hardening): cap all concurrent threaded scene loads (hulls, beacon, stations,
# terrain, wrecks) below WorkerThreadPool capacity so Forward+ shader compilation on the same pool always
# retains free worker threads.
#   1. prefetch_cap(threads) leaves guaranteed shader-compile headroom across 0..32 thread pools, honors
#      threading/worker_pool/max_threads, and safely bypasses threaded requests when max_threads == 0;
#   2. 24+ unique paths passed to prefetch_ship_scenes() never exceed prefetch_cap() active worker loads at once,
#      automatically refill freed slots as earlier loads complete (even before collect_prefetched), honor
#      promote_prefetched_scene(), and collect every path cleanly;
#   3. still-running retired loads count toward the same in-flight budget so leave-and-reenter never overshoots;
#   4. retire_prefetched_scenes() and StageIn.stop() drop queued paths immediately without starting abandoned loads;
#   5. mixed beacon + terrain + wreck + hull requests share the single cap, prioritize board terrain/beacon ahead
#      of overflow hulls, and drop queued paths cleanly on retire_in_flight() / A4P.retire_pending();
#   6. real sliced Battle loads (_preload_hulls -> _make_views_sliced -> mid-load park_stage -> reset_encounter ->
#      next battle) complete cleanly across default, 4-thread, and 2-thread pools;
#   7. end-to-end Battle with queued .scn hulls under cap=1 witnesses queueing (saw_queued == true) and loads every
#      needed hull on a worker with zero synchronous queued fallbacks (_sync_queued_collects == 0).

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const Board := preload("res://render/board.gd")
const Main := preload("res://main/main.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const HT := preload("res://render/hull_table.gd")
const StageIn := preload("res://render/stage_in.gd")
const SV := preload("res://render/ship_view.gd")
const FX := preload("res://fx/fx.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const LIMIT_MS := 60000


class MainHost extends Main:
	func _ready() -> void:
		set_process(false)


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
	if SV.prefetch_cap() > 0:
		await _test_bounded_queue_24_paths()
		await _test_retired_budget_and_reenter()
		await _test_retire_drops_queued_without_starting()
		await _test_mixed_pool_combined_cap()
		await _test_two_battle_a4p_ownership()
		await _test_campaign_ahead_to_battle_cap()
		await _test_real_sliced_battle_lifecycle()
		await _test_sliced_battle_queued_scn_hulls()
	else:
		_test_zero_thread_bypass()
	loader.open_all()
	A4P.retire_pending()
	SV.drain_build()
	var all_clear := func() -> bool:
		return (FX.retired_count() == 0 and SV.retired_build_count() == 0
			and SV.prefetch_queued_count() == 0 and SV.prefetch_in_flight_count() == 0
			and SV._external_loads.is_empty() and A4P._pending.is_empty()
			and A4P._pending_owners.is_empty() and Battle._detached_thinks.is_empty())
	_check(await _until(all_clear, 20000),
		"zero retired workers or pending prefetches remain at exit")
	ResourceLoader.remove_resource_format_loader(loader)
	StaticCaches.clear_all()
	await process_frame
	print("hull_prefetch_cap_4332_check: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(0 if failures == 0 else 1)


# 1. Cap calculation across simulated thread counts and ProjectSettings max_threads (including explicit 0).
func _test_cap_formula() -> void:
	print("--- 1. prefetch_cap headroom formula ---")
	_check(SV.prefetch_cap(0) == 0, "prefetch_cap(0) == 0")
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
	for t: int in [0, 2, 4, 8, 16]:
		ProjectSettings.set_setting("threading/worker_pool/max_threads", t)
		_check(SV.prefetch_cap() == SV.prefetch_cap(t),
			"prefetch_cap() honors threading/worker_pool/max_threads=%d (%d)" % [t, SV.prefetch_cap()])
	# Explicit 0 must bypass load_threaded_request completely and leave nothing queued or active.
	ProjectSettings.set_setting("threading/worker_pool/max_threads", 0)
	var zero_acc := SV.prefetch_ship_scenes(["res://__cap4332__/zero_guard.held4332"])
	_check(zero_acc.is_empty() and SV.prefetch_queued_count() == 0 and SV.prefetch_in_flight_count() == 0
		and not SV.has_prefetched_scene("res://__cap4332__/zero_guard.held4332"),
		"max_threads=0 bypasses threaded prefetch with zero queued or active loads")
	ProjectSettings.set_setting("threading/worker_pool/max_threads", old_setting)
	SV._prefetch_cap_override = old_override


# Startup max_threads=0 smoke path when Godot starts with 0 worker threads.
func _test_zero_thread_bypass() -> void:
	print("--- 1b. startup max_threads=0 safe bypass ---")
	var path := "res://__cap4332__/startup_zero.held4332"
	var acc := SV.prefetch_ship_scenes([path])
	_check(acc.is_empty() and SV.prefetch_queued_count() == 0 and SV.prefetch_in_flight_count() == 0,
		"startup max_threads=0 returns empty from prefetch_ship_scenes without crashing WorkerThreadPool")
	var old_man = A4P._man
	A4P._man = {"ships": {A4P.BEACON_CODE: {"res": path}}}
	A4P.prefetch_beacon()
	_check(A4P._pending.is_empty(), "startup max_threads=0 skips A4P.prefetch_beacon safely")
	A4P._man = old_man
	var board := Board.new()
	board._request_terrain(path)
	_check(board._terrain_loads.is_empty(), "startup max_threads=0 skips board._request_terrain safely")
	board.free()
	var res := SV.collect_prefetched(path)
	_check(res != null and res.resource_name == "startup_zero.held4332",
		"collect_prefetched falls back cleanly to synchronous load when max_threads=0")


# 2. 24 unique paths respect prefetch_cap(), refill automatically as loads finish, and collect cleanly.
func _test_bounded_queue_24_paths() -> void:
	print("--- 2. bounded queue across 24 unique paths ---")
	loader.reset()
	SV.retire_prefetched_scenes()
	SV.drain_build()
	var cap := SV.prefetch_cap()
	var paths: Array[String] = []
	for i in 24:
		paths.append("res://__cap4332__/b1_%02d.held4332" % i)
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
		retired_paths.append("res://__cap4332__/ret_%02d.held4332" % i)
	var new_paths: Array[String] = []
	for i in 6:
		new_paths.append("res://__cap4332__/new_%02d.held4332" % i)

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
	var first_res := SV.collect_prefetched(new_paths[0])
	_check(first_res != null and first_res.resource_name == new_paths[0].get_file(),
		"collected %s after retired drain" % new_paths[0].get_file())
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
		paths.append("res://__cap4332__/can_%02d.held4332" % i)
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


# 5. Mixed beacon + terrain + wreck + hull loads share one combined cap and drop cleanly on cancel.
func _test_mixed_pool_combined_cap() -> void:
	print("--- 5. mixed beacon + terrain + wreck + hull combined cap ---")
	loader.reset()
	SV.retire_prefetched_scenes()
	SV.drain_build()
	var cap := SV.prefetch_cap()
	var old_man = A4P._man
	var beacon_p := "res://__cap4332__/mix_beacon.held4332"
	var terrain_p1 := "res://__cap4332__/mix_terrain_1.held4332"
	var terrain_p2 := "res://__cap4332__/mix_terrain_2.held4332"
	var wreck_p1 := "res://__cap4332__/mix_wreck_1.held4332"
	var wreck_p2 := "res://__cap4332__/mix_wreck_2.held4332"
	A4P._man = {"ships": {
		A4P.BEACON_CODE: {"res": beacon_p},
		"H8_23": {"res": wreck_p1},
		"V15_37": {"res": wreck_p2},
	}}
	var hull_paths: Array[String] = []
	for i in 10:
		hull_paths.append("res://__cap4332__/mix_hull_%02d.held4332" % i)

	var board := Board.new()
	board.VW = {"units": [
		{"fac": "meridian", "side": "player"},
		{"fac": "sunward", "side": "enemy"},
	]}
	# Request beacon, 10 hulls, 2 priority terrain files, and 2 wreck hulks together.
	A4P.prefetch_beacon()
	var hull_acc := SV.prefetch_ship_scenes(hull_paths)
	board._request_terrain(terrain_p1)
	board._request_terrain(terrain_p2)
	board._request_wreck_hulks()
	var all_paths: Array[String] = [beacon_p, terrain_p1, terrain_p2, wreck_p1, wreck_p2]
	all_paths.append_array(hull_paths)

	for _f in 5:
		await process_frame
	var total_in_flight := 0
	for p in all_paths:
		if ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			total_in_flight += 1
	var snap1 := loader.snapshot()
	_check(A4P._pending.has(beacon_p) and hull_acc.size() == 10 and board._terrain_loads.size() == 2
		and board._wreck_loads.size() == 2,
		"mixed beacon + hulls + terrain + wrecks all accepted (hulls=%d, terrain=%d, wrecks=%d)" % [
			hull_acc.size(), board._terrain_loads.size(), board._wreck_loads.size()])
	_check(total_in_flight <= cap and SV.prefetch_in_flight_count() <= cap and snap1["peak"] <= cap,
		"combined in-flight across beacon+terrain+wrecks+hulls stays <= cap (%d <= %d, peak=%d)" % [
			total_in_flight, cap, snap1["peak"]])
	# Priority terrain files jump ahead of queued overflow hulls.
	if SV.is_prefetch_queued(terrain_p1) and SV.is_prefetch_queued(hull_paths[9]):
		_check(SV._queued_loads.find(terrain_p1) < SV._queued_loads.find(hull_paths[9]),
			"priority terrain path sits ahead of overflow hull in shared queue")
	# Board._any_loading must report true while terrain files are still queued or active.
	_check(board._any_loading(board._terrain_loads), "board._any_loading sees queued/active terrain loads")

	# Cancel queued terrain + wrecks + beacon + hulls mid-flight and confirm zero leaks.
	board.retire_in_flight()
	A4P.retire_pending()
	SV.retire_prefetched_scenes(hull_paths)
	_check(board._terrain_loads.is_empty() and board._wreck_loads.is_empty() and A4P._pending.is_empty()
		and SV.prefetch_queued_count() == 0,
		"retire_in_flight + A4P.retire_pending + retire_prefetched_scenes cleared all queued mixed loads")
	loader.open_all()
	_check(await _until(func() -> bool: return SV.retired_build_count() == 0, 10000),
		"active mixed loads reaped cleanly")
	var snap2 := loader.snapshot()
	_check(snap2["peak"] <= cap and snap2["started"].size() <= cap,
		"mixed cancel never started abandoned queued paths (started=%d <= cap=%d)" % [
			snap2["started"].size(), cap])
	board.free()
	A4P._man = old_man


# 5b. Two-battle transition: old battle exiting after new battle requests beacon/station must not cancel them.
func _test_two_battle_a4p_ownership() -> void:
	print("--- 5b. two-battle per-owner A4P prefetch isolation ---")
	loader.reset()
	SV.retire_prefetched_scenes()
	SV.drain_build()
	var old_man = A4P._man
	var beacon_p := "res://__cap4332__/own_beacon.held4332"
	var station_p := "res://__cap4332__/own_station.held4332"
	A4P._man = {"ships": {A4P.BEACON_CODE: {"res": beacon_p}}}

	var old_b := Battle.new()
	old_b.external = true
	old_b.tips_off = true
	old_b.args = {"quiet": true, "no-tips": true}
	root.add_child(old_b)
	var new_b := Battle.new()
	new_b.external = true
	new_b.tips_off = true
	new_b.args = {"quiet": true, "no-tips": true}
	root.add_child(new_b)

	var old_id := old_b.get_instance_id()
	var new_id := new_b.get_instance_id()
	# Simulate shared station + beacon paths owned by both battles AND tracked in old_b.board._terrain_loads,
	# so old_b.stop_build() -> board.retire_in_flight() -> _drop_terrain_loads() and old_b._exit_tree()
	# both exercise the A4P.has_pending_owner() guard.
	var st_acc := SV.prefetch_ship_scenes([station_p], true)
	_check(st_acc == [station_p], "shared station path queued")
	A4P._add_pending(station_p, old_id)
	A4P._add_pending(station_p, new_id)
	A4P.prefetch_beacon(old_id)
	A4P.prefetch_beacon(new_id)
	old_b.board._request_terrain(station_p)
	old_b.board._request_terrain(beacon_p)
	_check(A4P._pending.has(beacon_p) and A4P._pending.has(station_p)
		and old_b.board._terrain_loads.has(station_p) and old_b.board._terrain_loads.has(beacon_p),
		"new battle co-owns beacon and station while old board tracks both in _terrain_loads")

	# Old battle stops and leaves the tree AFTER new_b requested its props (real quick_battle / stage drop order).
	old_b.stop_build()
	_check(old_b.board._terrain_loads.is_empty()
		and A4P._pending.has(beacon_p) and A4P.has_pending_owner(beacon_p)
		and SV.has_prefetched_scene(beacon_p) and not SV.has_retired_load(beacon_p),
		"old battle stop_build + board.retire_in_flight left new battle's beacon intact")
	_check(A4P._pending.has(station_p) and A4P.has_pending_owner(station_p)
		and SV.has_prefetched_scene(station_p) and not SV.has_retired_load(station_p),
		"old battle stop_build + board.retire_in_flight left co-owned station intact")
	old_b.queue_free()
	await process_frame
	await process_frame
	_check(A4P._pending.has(beacon_p) and A4P.has_pending_owner(beacon_p)
		and SV.has_prefetched_scene(beacon_p) and not SV.has_retired_load(beacon_p),
		"old battle _exit_tree left new battle's beacon prefetch intact and unretired")
	_check(A4P._pending.has(station_p) and A4P.has_pending_owner(station_p)
		and SV.has_prefetched_scene(station_p) and not SV.has_retired_load(station_p),
		"old battle _exit_tree left co-owned station prefetch intact for new battle")

	loader.open_all()
	_check(await _until(func() -> bool:
		return not SV.is_prefetch_pending(beacon_p) and not SV.is_prefetch_pending(station_p), 10000),
		"new battle's beacon and station finished loading on workers")
	var b_res := A4P._collect(beacon_p)
	var s_res := A4P._collect(station_p)
	_check(b_res != null and b_res.resource_name == "own_beacon.held4332"
		and s_res != null and s_res.resource_name == "own_station.held4332"
		and A4P._pending.is_empty() and A4P._pending_owners.is_empty(),
		"new battle collected both props cleanly with zero leftover owners")

	new_b.stop_build()
	new_b.queue_free()
	await process_frame
	A4P._man = old_man


# 5c. Held campaign read-ahead (Main._step_ahead) surviving battle entry stays inside the shared cap.
func _test_campaign_ahead_to_battle_cap() -> void:
	print("--- 5c. campaign read-ahead + battle fleet shared cap & dedup ---")
	loader.reset()
	SV.retire_prefetched_scenes()
	SV.drain_build()
	var cap := SV.prefetch_cap()
	var wreck_p := "res://__cap4332__/ahead_wreck.held4332"
	var hull_paths: Array[String] = [wreck_p]
	for i in (cap + 4):
		hull_paths.append("res://__cap4332__/ahead_hull_%02d.held4332" % i)

	var m := MainHost.new()
	root.add_child(m)
	m.campaign = Node.new()
	m.add_child(m.campaign)
	m.ahead_headless = true
	m.load_ahead([wreck_p])
	m._ahead_from = 0
	m._step_ahead()
	_check(m._ahead_loading == wreck_p and SV._external_loads.has(wreck_p) and SV.prefetch_in_flight_count() == 1,
		"Main._step_ahead tracked active wreck read in ShipView shared budget")

	# Battle starts while campaign wreck read is still IN_PROGRESS; pass both shared wreck_p and distinct hulls.
	var accepted := SV.prefetch_ship_scenes(hull_paths)
	for _f in 5:
		await process_frame
	var distinct_active := {}
	for p in hull_paths:
		if ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			distinct_active[p] = true
	var snap1 := loader.snapshot()
	var expected_distinct_hulls_queued := maxi(0, (cap + 4) - (cap - 1))
	_check(accepted.size() == hull_paths.size(), "all fleet paths accepted alongside active wreck read")
	_check(distinct_active.size() <= cap and SV.prefetch_in_flight_count() <= cap and snap1["peak"] <= cap,
		"campaign wreck + battle fleet combined active <= cap (%d <= %d, sv_count=%d, peak=%d)" % [
			distinct_active.size(), cap, SV.prefetch_in_flight_count(), snap1["peak"]])
	_check(SV.prefetch_queued_count() == expected_distinct_hulls_queued,
		"deduped wreck_p counted once and queued %d overflow hulls (got %d)" % [
			expected_distinct_hulls_queued, SV.prefetch_queued_count()])

	# Release wreck_p and let Main collect it: slot must immediately refill with the next queued hull.
	loader.release(wreck_p)
	_check(await _until(func() -> bool:
		return ResourceLoader.load_threaded_get_status(wreck_p) == ResourceLoader.THREAD_LOAD_LOADED, 10000),
		"campaign wreck finished loading")
	m._step_ahead()
	_check(m._ahead_loading == "" and m._ahead_kept.has(wreck_p) and not SV._external_loads.has(wreck_p),
		"Main collected wreck_p and untracked external load")
	var first_overflow := hull_paths[cap]   # index 0 is wreck_p, 1..cap-1 started initially, cap is first queued
	_check(await _until(func() -> bool: return not SV.is_prefetch_queued(first_overflow), 10000),
		"releasing campaign wreck immediately pumped next queued hull into freed slot")

	loader.open_all()
	_check(await _until(func() -> bool:
		return SV.prefetch_queued_count() == 0 and SV.prefetch_in_flight_count() == 0, 15000),
		"all fleet hulls drained cleanly after campaign read-ahead")
	var collected := 0
	for p in hull_paths:
		var res := SV.collect_prefetched(p)
		if res != null and res.resource_name == p.get_file():
			collected += 1
	var snap2 := loader.snapshot()
	_check(collected == hull_paths.size() and snap2["peak"] <= cap and SV._external_loads.is_empty(),
		"all %d paths collected with peak %d <= cap %d and zero external leaks" % [collected, snap2["peak"], cap])
	m._drop_ahead()
	m.free()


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


# 6. Real sliced Battle load -> mid-load park_stage -> reset_encounter -> next battle.
func _test_real_sliced_battle_lifecycle() -> void:
	print("--- 6. real sliced Battle lifecycle (pool_threads=%d, cap=%d) ---" % [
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

	# Park strictly mid-load (before cover_drop_us > 0), reset, unpark, and load battle 2 to completion.
	b.park_stage()
	_check(b.reset_encounter(), "stage reset after battle 1")
	b.args = {"sliced-load": true, "quality": "high", "no-tips": true, "taa": false}
	b.unpark_stage()
	b.begin_with(_make_api(4333))
	var reached_mid := await _until(func() -> bool:
		return b.load_phase in ["start", "board_build", "board", "world_build", "ships", "after_ships"] and b.cover_drop_us < 0,
		LIMIT_MS)
	var parked_before_cover := b.cover_drop_us < 0
	b.park_stage()
	_check(reached_mid and parked_before_cover and b._preload.is_empty() and SV.prefetch_queued_count() == 0,
		"park_stage() stopped mid-load before cover drop and dropped preloads cleanly")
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


# 7. End-to-end Battle._preload_hulls -> _make_views_sliced with overflow queued .scn hulls in OS temp dir.
func _test_sliced_battle_queued_scn_hulls() -> void:
	print("--- 7. end-to-end Battle sliced load with queued .scn hulls ---")
	var dir_path := OS.get_temp_dir().path_join("vs_cap4332_scn_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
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
	SV._sync_queued_collects = 0
	loader.reset()
	# Hold the single active prefetch slot until _make_views_sliced() begins (load_phase == "ships")
	# so ship 0's .scn hull is still in _queued_loads when the view loop checks it. Reverting
	# is_prefetch_pending() in _make_views_sliced() will immediately increment _sync_queued_collects.
	var blocker := "res://__cap4332__/view_step_blocker.held4332"
	var blocker_acc := SV.prefetch_ship_scenes([blocker])
	_check(blocker_acc == [blocker] and SV.prefetch_in_flight_count() == 1,
		"blocker occupies cap=1 slot before battle starts")

	var b := Battle.new()
	b.stage_mode = true
	b.external = true
	b.softlock_s = 1.0e9
	b.args = {"sliced-load": true, "quality": "high", "no-tips": true, "taa": false}
	root.add_child(b)
	b.begin_with(a)

	var max_in_flight := 0
	var saw_queued := false
	var saw_queued_at_ships := false
	var ships_hold_frames := 0
	var blocker_released := false
	var t0 := Time.get_ticks_msec()
	while b.cover_drop_us < 0 and Time.get_ticks_msec() - t0 < LIMIT_MS:
		max_in_flight = maxi(max_in_flight, SV.prefetch_in_flight_count())
		if SV.prefetch_queued_count() > 0:
			saw_queued = true
		if b.load_phase == "ships" and not blocker_released:
			if SV.prefetch_queued_count() > 0:
				saw_queued_at_ships = true
			ships_hold_frames += 1
			if ships_hold_frames >= 3:
				blocker_released = true
				loader.release(blocker)
		await process_frame
	if not blocker_released:
		loader.release(blocker)
	SV.collect_prefetched(blocker)
	var sync_fallbacks := SV._sync_queued_collects
	_check(b.cover_drop_us > 0 and b.errors.is_empty() and created.size() >= 4,
		"battle with %d distinct .scn hulls loaded under cap=1 (phase=%s, errors=%s)" % [
			created.size(), b.load_phase, str(b.errors)])
	_check(saw_queued and saw_queued_at_ships,
		"real battle load witnessed overflow hulls still queued at _make_views_sliced() entry")
	_check(sync_fallbacks == 0,
		"zero queued hulls fell back to synchronous main-thread load (%d)" % sync_fallbacks)
	_check(max_in_flight <= 1, "peak in-flight hull .scn loads stayed <= 1 (%d)" % max_in_flight)
	_check(b.views.size() == v.get("units", []).size() and b._preload.is_empty()
		and SV.prefetch_queued_count() == 0 and SV.prefetch_in_flight_count() == 0,
		"all %d views built with zero leftover prefetches" % b.views.size())

	b.park_stage()
	b.queue_free()
	await process_frame
	SV._prefetch_cap_override = old_override
	SV._manifest = old_man
	SV.clear_static()
	for p in created:
		DirAccess.remove_absolute(p)
	DirAccess.remove_absolute(dir_path)
