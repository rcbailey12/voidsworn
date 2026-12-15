extends SceneTree
# godot --headless --path godot --script res://world/test/bake_warm_4024_check.gd
# Issue 4024 (Ryan's Dec 15 playtest: the campaign map's planet pair, two maps of one shader, compiled that shader on
# both bake workers at once behind the map's cover, "pipeline: 5631 ms" and "pipeline: 5622 ms", and every map handed
# back 17.5 s after its worker finished):
#   1. the planet pair's two maps share one pipeline variant (the pass is a uniform), so each device compiles it once
#   2. real bakes keep their queue order and go to whichever worker is free (the pair still bakes on both workers at
#      once, as bake_service_check expects); only a warm job is addressed to one worker slot, and a warm job whose slot
#      retired or never started goes to any worker, so it never strands
#   3. warm_pipeline queues one throwaway job per worker slot (never pinned, cached, saved, or marked failed even when
#      the device is missing), refuses while they are queued, skips a worker that already holds the pipeline, and does
#      nothing without a compute renderer
#   4. a hand-back that sat past its worker's finish names the main-thread frame it waited through in its log line
const GUARD := preload("res://tools/ci/check_guard.gd")
const BAKE := preload("res://world/world_bake.gd")
const PL := preload("res://world/world_planet.gd")
const FIXTURE := """shader_type canvas_item;
render_mode unshaded, blend_disabled;
uniform vec2 full_size = vec2(16.0, 8.0);
uniform float strip_y0 = 0.0;
uniform float strip_h = 8.0;
uniform float seed = 0.0;
void fragment() { COLOR = vec4(UV, seed, 1.0); }
"""

class ComputeBake extends BAKE:
	var devices := 0

	func _display_renderer() -> String:
		return "forward_plus"

	func _create_local_device() -> RenderingDevice:
		devices += 1
		return null

var failures := 0


func _init() -> void:
	GUARD.arm(self, "bake_warm_4024_check", 60.0)
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("  ok: " if ok else "  FAIL: ") + message)
	if not ok:
		failures += 1


func _job(key: String, variant: String, urgent := false) -> Dictionary:
	return {"key": key, "compute": true, "variant": variant, "urgent": urgent}


func _warm_job(key: String, variant: String, slot: int) -> Dictionary:
	var job := _job(key, variant)
	job["warm"] = true
	job["warm_worker"] = slot
	return job


func _set_queue(b, jobs: Array) -> void:
	b._queue.clear()
	for j in jobs:
		b._queue.append(j)


func _pick() -> void:
	var b = BAKE.new()
	var w0 := BAKE.Worker.new()
	w0.id = 0
	var w1 := BAKE.Worker.new()
	w1.id = 1
	b._workers.append(w0)
	b._workers.append(w1)
	# the planet pair still bakes on both workers at once
	_set_queue(b, [_job("a", "P"), _job("b", "P")])
	var t0: Dictionary = b._take_locked(w0)
	var t1: Dictionary = b._take_locked(w1)
	_check(t0.get("key") == "a" and t1.get("key") == "b" and w0.variants.has("P") and w1.variants.has("P"),
		"the pair's two maps go to both workers in queue order and each records the pipeline it compiled")
	b._active_keys.clear()
	# a warm job addressed to worker 1 is stepped over by worker 0, which takes the next real job
	_set_queue(b, [_warm_job("w1", "Q", 1), _job("c", "R")])
	var t2: Dictionary = b._take_locked(w0)
	_check(t2.get("key") == "c" and b._queue.size() == 1 and b._queue[0].key == "w1", "a warm job for worker 1 waits for it; worker 0 takes the next real job")
	var t3: Dictionary = b._take_locked(w1)
	_check(t3.get("key") == "w1" and w1.variants.has("Q"), "worker 1 takes its own warm job and records the pipeline")
	b._active_keys.clear()
	# only warm jobs for another slot: the worker sleeps
	_set_queue(b, [_warm_job("w1b", "S", 1)])
	_check(b._take_locked(w0).is_empty() and b._queue.size() == 1, "a worker with only its peer's warm jobs queued sleeps")
	# the slot retired: its warm job goes to anyone
	w1.retired = true
	_check(b._take_locked(w0).get("key") == "w1b", "a warm job whose slot retired goes to the other worker")
	w1.retired = false
	b._active_keys.clear()
	# the slot never started (one worker): anyone takes it
	_set_queue(b, [_warm_job("w5", "T", 5)])
	_check(b._take_locked(w0).get("key") == "w5", "a warm job for a slot that never started goes to any worker")
	b._active_keys.clear()
	# urgent real jobs still lead
	_set_queue(b, [_job("u", "P", true), _job("v", "P")])
	_check(b._take_locked(w1).get("key") == "u", "urgent jobs keep their place at the front")
	b.free()


func _pair_variant() -> void:
	var b = ComputeBake.new()
	var a := PL.warm_params()
	var c := a.duplicate()
	c["pass_id"] = 1
	var ja: Dictionary = b._bake_job(PL.bake_code(), a, Vector2i(64, 32), false)
	var jb: Dictionary = b._bake_job(PL.bake_code(), c, Vector2i(64, 32), false)
	_check(ja["variant"] == jb["variant"] and str(ja["variant"]) != "", "the planet pair's two maps share one pipeline variant")
	_check(BAKE._compute_variant(ja) == ja["variant"], "a compute job records its variant on the worker that takes it")
	b.free()


func _warm() -> void:
	var b := ComputeBake.new()
	b.name = "WorldBakes"
	root.add_child(b)
	await process_frame
	var queued: int = b.warm_pipeline(FIXTURE, {"seed": 1.0})
	_check(queued == clampi(b.worker_count, 1, 2), "warm_pipeline queues one job per worker slot (%d)" % queued)
	_check(b.warm_pipeline(FIXTURE, {"seed": 2.0}) == 0, "a second warm of the same pipeline is refused while its jobs are queued or running")
	var t0 := Time.get_ticks_msec()
	while b._jobs.size() > 0 and Time.get_ticks_msec() - t0 < 10000:
		await process_frame
	_check(b._jobs.is_empty(), "the warm jobs hand back and leave no ticket")
	_check(BAKE._pins.is_empty() and BAKE._cache.is_empty() and b._unsaved.is_empty(), "a warm job pins, caches and saves nothing")
	_check(not b._device_unavailable and b._failed_shaders.is_empty() and b._worker_failed_shaders.is_empty(),
		"a warm that met no device marks no device or shader failed (the real bake recovers on its own path)")
	_check(b.devices >= 1, "the warm reached a worker's device (%d tries)" % b.devices)
	# a worker that already holds the pipeline is skipped
	var variant := str(b._bake_job(FIXTURE, {}, Vector2i(8, 8), false)["variant"])
	b._mutex.lock()
	for w in b._workers:
		w.variants[variant] = true
	b._mutex.unlock()
	_check(b.warm_pipeline(FIXTURE, {"seed": 3.0}) == 0, "workers that already hold the pipeline are not warmed again")
	b.queue_free()
	await process_frame
	BAKE.clear_static()
	var plain = BAKE.new()
	plain.name = "WorldBakes"
	root.add_child(plain)
	await process_frame
	_check(plain.warm_pipeline(FIXTURE, {"seed": 1.0}) == 0 and plain._jobs.is_empty(), "headless (no compute renderer) warms nothing")
	plain.queue_free()
	await process_frame
	BAKE.clear_static()


func _source() -> void:
	var src := FileAccess.get_file_as_string("res://world/world_bake.gd")
	_check(src.contains("main thread frame before the hand-back %d ms") and src.contains("if late > 250"),
		"a hand-back that waited past its worker's finish names the main-thread frame it waited through")
	var main_src := FileAccess.get_file_as_string("res://main/main.gd")
	_check(main_src.contains("warm_bake_pipelines(get_tree())"), "main.gd warms the bake pipelines once the title has painted")


func _run() -> void:
	_pick()
	_pair_variant()
	await _warm()
	_source()
	print("bake_warm_4024_check: %d failures" % failures)
	quit(1 if failures else 0)
