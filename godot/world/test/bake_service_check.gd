extends SceneTree
# Issue 2024. Run headless for queue, disk and close checks. Run with the
# Forward+ renderer and -- --require-compute for GPU readback parity as well.
# A Compatibility window exercises the actual canvas fallback instead.

const GUARD := preload("res://tools/ci/check_guard.gd")
const BAKE := preload("res://world/world_bake.gd")
const PLANET := preload("res://world/world_planet.gd")
const WORLD := preload("res://world/world.gd")
const SMALL := Vector2i(16, 8)
const PARITY_SIZE := Vector2i(256, 128)

class GateBake extends BAKE:
	var gate_key := ""
	var fail_key := ""
	var mock_board_key := ""
	var mock_bc7_support := false
	var gate := Semaphore.new()
	var entered := Semaphore.new()
	var hold_replies := false
	var interrupt_strip := false
	var strips := 0

	func _collect_finished() -> void:
		if not hold_replies:
			super._collect_finished()


	func _work(work: Dictionary, worker: Worker) -> Dictionary:
		if work.key == fail_key: return {}
		if work.key == gate_key:
			entered.post()
			while not _should_stop() and not gate.try_wait(): OS.delay_msec(1)
			if _should_stop(): return {}
		if work.key == mock_board_key:
			return _mip_result(bake_fixture(work.size), "baked", {}, false, work.get("bc7", false))
		return super._work(work, worker)

	func _supports_bc7() -> bool:
		return mock_bc7_support

	func _dispatch_strip(worker: Worker, pipeline: RID, uniforms: RID, y: int, size: Vector2i) -> int:
		var elapsed := super._dispatch_strip(worker, pipeline, uniforms, y, size)
		if interrupt_strip:
			_mutex.lock()
			strips += 1
			_mutex.unlock()
			entered.post()
			while not _should_stop(): OS.delay_msec(1)
		return elapsed

	static func bake_fixture(size: Vector2i) -> Array[Image]:
		var maps: Array[Image] = []
		for format in BOARD_FORMATS:
			var img := Image.create(size.x, size.y, false, format)
			img.fill(Color(0.42, 0.5, 0.1, 0.8))
			img.generate_mipmaps()
			maps.append(img)
		return maps

# Headless substitutes pixels only at the compute and canvas boundaries.
# Both workers must enter compute before either can leave.
class ParallelBake extends BAKE:
	var entered := Semaphore.new()
	var release := Semaphore.new()
	var raster := false
	var reject_second := false
	var fail_device := Semaphore.new()
	var drawing := 0

	func _init() -> void:
		worker_count = 2

	func _display_renderer() -> String:
		return "gl_compatibility" if raster else "forward_plus"

	func _create_local_device() -> RenderingDevice:
		return null

	func _compute(worker: Worker, code: String, params: Dictionary, size: Vector2i, board: bool, half_float := false) -> Dictionary:
		entered.post()
		if reject_second and worker.id == 1:
			while not _should_stop() and not fail_device.try_wait(): OS.delay_msec(1)
			if _should_stop(): return {}
			return super._compute(worker, code, params, size, board, half_float)
		while not _should_stop() and not release.try_wait(): OS.delay_msec(1)
		if _should_stop(): return {}
		return {"maps": _pixels(params, size), "stages": {}}

	func _canvas(_code: String, params: Dictionary, size: Vector2i, _job: Dictionary = {}) -> Image:
		drawing += 1
		await get_tree().process_frame
		drawing -= 1
		return _pixels(params, size)

	static func _pixels(params: Dictionary, size: Vector2i) -> Image:
		var image := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
		image.fill(Color.RED if params.pass_id == 0 else Color.BLUE)
		return image


# Exercise the same ownership decision as the device path with two workers
# racing a cold shader. Keep the first in compute until the second redirects.
class AffinityBake extends ParallelBake:
	var redirected := Semaphore.new()

	func _compute(worker: Worker, code: String, params: Dictionary, size: Vector2i, board: bool, half_float := false) -> Dictionary:
		var transfer := _claim_pipeline(worker, code)
		if not transfer.is_empty():
			redirected.post()
			return transfer
		return super._compute(worker, code, params, size, board, half_float)


class WarmBake extends ParallelBake:
	func _compute(worker: Worker, code: String, params: Dictionary, size: Vector2i, board: bool, half_float := false) -> Dictionary:
		_claim_pipeline(worker, _compute_source(code, params, size, board, half_float).code)
		if params.pass_id == 1: return {"failure": "shader"}
		return {"maps": _pixels(params, size)}


var failures := 0
var folder := OS.get_temp_dir().path_join("bake_service_check_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])


func _init() -> void:
	GUARD.arm(self, "bake_service_check", 90.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if ok: print("  ok: " + what)
	else:
		failures += 1
		printerr("  FAIL: " + what)


# Block only in the harness. _process and deferred attachment cannot run while
# these completions accumulate, and neither is needed by the worker.
func _finished(svc: Node, count: int, limit_ms := 5000) -> Array:
	var until := Time.get_ticks_msec() + limit_ms
	while Time.get_ticks_msec() < until:
		svc._mutex.lock()
		var results: Array = svc._finished.duplicate()
		svc._mutex.unlock()
		if results.size() >= count: return results
		OS.delay_msec(1)
	return []


func _entered(svc: GateBake) -> bool:
	var until := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < until:
		if svc.entered.try_wait(): return true
		OS.delay_msec(1)
	return false


func _save_png(name: String) -> void:
	var key := BAKE.cache_key(name, "", {}, SMALL)
	_check(BAKE._save(key, GateBake.bake_fixture(SMALL)[0], {}, {}, folder), "seeded " + name)


func _start_board(svc: Node, spec: Dictionary, size: Vector2i, got: Array) -> void:
	got.append(await svc.board_maps(spec.key, spec.code, spec.params, size))


func _early() -> void:
	var svc := BAKE.service(self)
	svc.worker_count = 1
	_check(not svc.is_inside_tree(), "service is pending on the first enqueue")
	var a: String = svc.request_bake("a", "", {}, SMALL, 32)
	var worker: Thread = svc._workers[0].thread
	var b: String = svc.request_bake("b", "", {}, SMALL, 32)
	var replies := _finished(svc, 2)
	_check(replies.size() == 2 and not svc.is_inside_tree(), "both jobs finish before the first frame tick")
	if replies.size() == 2:
		_check(replies[0].work.key == a and replies[1].work.key == b, "queued jobs ran back to back in order")
		_check(replies[0].thread_id == replies[1].thread_id and replies[0].thread_id != OS.get_thread_caller_id(),
			"both jobs ran on the same worker thread")
	_check(await svc.result(a) != null and await svc.result(b) != null, "main-thread callers get both results after attach")
	BAKE._stop_worker()
	_check(worker != null and not worker.is_started() and svc._workers.is_empty(), "stop joined the idle worker")
	svc.queue_free()
	await process_frame
	await process_frame


func _queue_and_close() -> void:
	var pending := BAKE.service(self)
	pending.worker_count = 2
	pending.request_bake("a", "", {}, SMALL, 32)
	var pending_workers: Array = pending._workers.duplicate()
	BAKE.clear_static()
	await process_frame
	_check(pending_workers.size() == 2 and pending_workers.all(func(w): return not w.thread.is_started()) and not is_instance_valid(pending) and root.get_node_or_null("WorldBakes") == null,
		"close joins and frees a worker whose service has not attached")

	var svc := GateBake.new()
	svc.name = "WorldBakes"
	root.add_child(svc)
	svc.worker_count = 1 # Keep the only worker occupied to inspect queue ordering.
	svc.gate_key = BAKE.cache_key("a", "", {}, SMALL)
	var active := svc.request_bake("a", "", {}, SMALL, 32)
	_check(_entered(svc), "first job is active")
	var far := svc.request_bake("b", "", {}, SMALL, 32)
	var urgent := svc.request_bake("urgent", "", {}, SMALL, 32, false, true)
	var promoted := svc.request_bake("promoted", "", {}, SMALL, 32)
	svc.request_bake("promoted", "", {}, SMALL, 32, false, true)
	svc.request_bake("a", "", {}, SMALL, 32, false, true)
	svc._mutex.lock()
	var order := svc._queue.map(func(job: Dictionary) -> String: return job.key)
	svc._mutex.unlock()
	_check(order == [urgent, promoted, far], "urgent jobs keep order, promote, and never duplicate an active job")
	var cancelled: Array = []
	_collect(svc, far, cancelled)
	_check(BAKE.drop_waiting(self) == 3 and not BAKE._pins.has(far) and BAKE._pins.has(active),
		"drop_waiting clears waiting jobs and pins, keeping the active job")
	svc.request_bake("b", "", {}, SMALL, 32)
	await process_frame
	await process_frame
	_check(cancelled == [null] and BAKE._pins.has(far), "a dropped waiter cannot unpin a fresh request for the same key")
	var interrupted: Array = []
	_collect(svc, active, interrupted)
	var worker: Thread = svc._workers[0].thread
	BAKE.clear_static()
	await process_frame
	await process_frame
	_check(not worker.is_started() and svc._workers.is_empty() and interrupted == [null], "clear_static joins an active worker and releases its waiter")
	svc.queue_free()
	await process_frame
	await process_frame


func _collect(svc: Node, key: String, got: Array) -> void:
	got.append(await svc.result(key))


func _fallback(m: ShaderMaterial) -> bool:
	return m.get_shader_parameter("tex_a") == null and m.get_shader_parameter("tex_b") == null \
		and m.get_shader_parameter("has_tex") != 1.0


func _planet_pair() -> void:
	var svc := GateBake.new()
	svc.worker_count = 2
	svc.name = "WorldBakes"
	root.add_child(svc)
	var world := WORLD.new()
	world._baker = svc
	root.add_child(world)
	var palette := {"kind": 3, "a": Vector3.RIGHT, "b": Vector3.UP, "c": Vector3.BACK}
	var key := "planet|3|1011|16"
	# The original two cache keys, derived independently of the new request path.
	var params := {"seed": 14.0 * 0.71, "kind": 3, "ca": Vector3.RIGHT, "cb": Vector3.UP, "cc": Vector3.BACK, "pass_id": 0}
	var a := BAKE.cache_key(key + "|a", PLANET.bake_code(), params, SMALL)
	params.pass_id = 1
	var b := BAKE.cache_key(key + "|b", PLANET.bake_code(), params, SMALL)
	var img := Image.create_empty(SMALL.x, SMALL.y, false, Image.FORMAT_RGBA8)
	img.fill(Color.RED)
	_check(BAKE._save(a, img, {}, {}, folder), "seed legacy planet A")
	img.fill(Color.BLUE)
	_check(BAKE._save(b, img, {}, {}, folder), "seed legacy planet B")
	var m := ShaderMaterial.new()
	m.shader = Shader.new()
	m.shader.code = PLANET.SPHERE
	svc.gate_key = b
	world._bake_planet(m, key, palette, 1011, SMALL)
	_check(BAKE._pins.get(a) == 1 and BAKE._pins.get(b) == 1 and _entered(svc),
		"both legacy keys requested and B started before A hand-back")
	_check(_finished(svc, 1).size() == 1, "A completed while B was held")
	await process_frame
	await process_frame
	_check(BAKE.has_cached(a) and not BAKE.has_cached(b) and world.pending_bakes == 1 and _fallback(m),
		"one completed pass leaves the planet entirely on its fallback")
	svc.gate.post()
	await world.wait_ready()
	_check(m.get_shader_parameter("has_tex") == 1.0 and m.get_shader_parameter("tex_a") == BAKE.texture(BAKE.cached(a)) \
		and m.get_shader_parameter("tex_b") == BAKE.texture(BAKE.cached(b)) and BAKE._pins.is_empty(),
		"both legacy maps bind together and release both pins")
	_check(BAKE.cached(a).get_pixel(0, 0) == Color.RED and BAKE.cached(b).get_pixel(0, 0) == Color.BLUE,
		"legacy albedo and packed pixels stay in their original passes")
	world.title_backdrop = true
	var warm := ShaderMaterial.new()
	warm.shader = m.shader
	world._bake_planet(warm, key, palette, 1011, SMALL)
	_check(world.pending_bakes == 0 and warm.get_shader_parameter("has_tex") == 1.0 and BAKE._pins.is_empty() \
		and BAKE.cached_image_count() == 2, "two title cache hits bind immediately and preserve battle maps")
	BAKE.evict_memory(a)
	svc.gate_key = ""
	var mixed := ShaderMaterial.new()
	mixed.shader = m.shader
	await world._bake_planet(mixed, key, palette, 1011, SMALL)
	_check(mixed.get_shader_parameter("has_tex") == 1.0 and not BAKE.has_cached(a) and BAKE.has_cached(b) \
		and BAKE.cached_texture_count() == 1 and BAKE._pins.is_empty(), "title evicts only its new pass on a mixed hit")
	BAKE.clear_static()

	for failed in [a, b]:
		svc.fail_key = failed
		var missing := ShaderMaterial.new()
		missing.shader = m.shader
		await world._bake_planet(missing, key, palette, 1011, SMALL)
		_check(_fallback(missing) and BAKE._pins.is_empty() and BAKE.cached_image_count() == 0 \
			and BAKE._evict_on_unpin.is_empty(), "a failed pass drains its partner without a partial reveal")
	svc.fail_key = ""
	BAKE.clear_static()
	svc.worker_count = 1 # Exercise cancellation of the queued companion.
	svc.gate_key = a
	var retired := ShaderMaterial.new()
	retired.shader = m.shader
	world._bake_planet(retired, key, palette, 1011, SMALL)
	_check(_entered(svc) and BAKE.drop_waiting(self) == 1, "drop queued B while A is active")
	var fresh := svc.request_bake(key + "|b", PLANET.bake_code(), params, SMALL, 16)
	svc.gate.post()
	await world.wait_ready()
	_check(_fallback(retired) and BAKE._pins.size() == 1 and BAKE._pins.get(fresh) == 1,
		"cancelled B cannot bind or unpin a new battle's request for B")
	_check(await svc.result(fresh) != null, "the fresh B is still collectable")
	BAKE.clear_static()

	# A reset can land between service hand-back and the waiters' next frame.
	svc.gate_key = ""
	world._bake_planet(retired, key, palette, 1011, SMALL)
	_check(_finished(svc, 2).size() == 2, "both passes ready for hand-back before reset")
	svc._process(0.0)
	BAKE.clear_static()
	fresh = svc.request_bake(key + "|b", PLANET.bake_code(), params, SMALL, 16)
	await process_frame
	await process_frame
	_check(_fallback(retired) and world.pending_bakes == 0 and BAKE._pins.get(fresh) == 1,
		"reset invalidates completed but uncollected maps without releasing a fresh pin")
	await svc.result(fresh)
	BAKE.clear_static()

	svc.gate_key = a
	for reset in [false, true]:
		world._bake_planet(retired, key, palette, 1011, SMALL)
		_check(_entered(svc), "retire with A active and B queued")
		if reset:
			world.free()
		else:
			root.remove_child(world)
			root.add_child(world)
		svc.gate.post()
		_check(_finished(svc, 2).size() == 2, "both passes finish after title retirement")
		await process_frame
		await process_frame
		_check(_fallback(retired) and BAKE._pins.is_empty() and BAKE._evict_on_unpin.is_empty() \
			and BAKE.cached_texture_count() == 0 and BAKE.cached_image_count() == 0 and BAKE.unsaved_count(self) == 0,
			"retired world leaves no stale binding, pins, textures, images or writes (freed=%s)" % reset)
	var closing := WORLD.new()
	closing._baker = svc
	closing.title_backdrop = true
	root.add_child(closing)
	closing._bake_planet(retired, key, palette, 1011, SMALL)
	_check(_entered(svc), "close with A active and B queued")
	BAKE.begin_shutdown(self)
	await process_frame
	await process_frame
	_check(_fallback(retired) and closing.pending_bakes == 0 and BAKE._pins.is_empty() and BAKE._evict_on_unpin.is_empty(),
		"shutdown drains the active and queued title requests before the worker joins")
	closing.free()
	BAKE.clear_static()
	svc.queue_free()
	await process_frame
	await process_frame


func _both_entered(svc: ParallelBake) -> bool:
	var until := Time.get_ticks_msec() + 5000
	var count := 0
	while count < 2 and Time.get_ticks_msec() < until:
		if svc.entered.try_wait(): count += 1
		else: OS.delay_msec(1)
	return count == 2


func _pair_keys(svc: ParallelBake, prefix: String) -> Array[String]:
	var keys: Array[String] = []
	for i in 2:
		keys.append(svc.request_bake(prefix + str(i), "", {"pass_id": i}, SMALL, 1))
	return keys


func _parallel() -> void:
	var svc := ParallelBake.new()
	svc.name = "WorldBakes"
	root.add_child(svc)
	svc.add_to_group("battle_loading")
	var keys := _pair_keys(svc, "parallel")
	_check(_both_entered(svc), "both compute calls entered before release")
	var duplicate := _pair_keys(svc, "parallel")
	var state := svc.busy_status()
	_check(state.active_keys.size() == 2 and state.queued == 0 and duplicate == keys
		and BAKE._pins.get(keys[0]) == 2 and BAKE._pins.get(keys[1]) == 2, "two active keys coalesce duplicate requests")
	var waiting := svc.request_bake("drop", "", {}, SMALL, 1)
	var cancelled: Array = []
	_collect(svc, waiting, cancelled)
	_check(BAKE.drop_waiting(self) == 1 and not BAKE._pins.has(waiting), "drop only the third, waiting request")
	OS.delay_msec(2) # ensure overlapping windows are visible even on a millisecond clock
	svc.release.post(2)
	var replies := _finished(svc, 2)
	_check(replies.size() == 2, "exactly one completion per key")
	if replies.size() == 2:
		var a: Dictionary = replies[0].work
		var b: Dictionary = replies[1].work
		_check(a.key != b.key and a.worker_id != b.worker_id and replies[0].thread_id != replies[1].thread_id
			and maxi(a.worker_from, b.worker_from) < mini(a.worker_until, b.worker_until),
			"distinct threads overlap: %d [%d,%d] and %d [%d,%d] ms" % [replies[0].thread_id, a.worker_from,
				a.worker_until, replies[1].thread_id, b.worker_from, b.worker_until])
		_check(replies.all(func(r): return r.value.stages.save == "deferred"), "both saves deferred")
	for key in keys:
		var img := await svc.result(key)
		_check(img != null and await svc.result(key) == img, "both callers receive the same image")
	_check(cancelled == [null] and BAKE._pins.is_empty() and BAKE.unsaved_count(self) == 2, "all waiters drain under loading")
	svc.remove_from_group("battle_loading")
	var until := Time.get_ticks_msec() + 5000
	while svc.written < 2 and Time.get_ticks_msec() < until: await process_frame
	_check(svc.written == 2 and svc.write_failed == 0, "two deferred writes finish")
	BAKE.clear_static()
	for key in keys: BAKE.touch(folder, key, 1.0)
	_pair_keys(svc, "parallel")
	for key in keys:
		_check(await svc.result(key) != null and BAKE.last_source(key) == "loaded", "parallel disk hit")
	var used := BAKE._read_used(folder)
	_check(used.get(keys[0], 0) > 1 and used.get(keys[1], 0) > 1, "neither hit stamp overwrites the other")
	BAKE.clear_static()

	# Simulate a working slot 0. Slot 1 takes the real device creation
	# failure path, then its ticket must finish on slot 0 without raster.
	svc.reject_second = true
	svc._has_device = true
	keys = _pair_keys(svc, "retry")
	_check(_both_entered(svc), "both slots entered before second device failure")
	svc.fail_device.post()
	until = Time.get_ticks_msec() + 5000
	while svc._workers[1].thread.is_alive() and Time.get_ticks_msec() < until: OS.delay_msec(1)
	_check(not svc._workers[1].thread.is_alive() and BAKE.drop_waiting(self) == 0 and svc.busy_status().active_keys.size() == 2,
		"an active ticket stays protected while transferring to the surviving worker")
	svc.release.post(2)
	replies = _finished(svc, 2)
	_check(replies.size() == 2 and replies.all(func(r): return r.work.worker_id == 0 and r.value.has("maps")),
		"one healthy worker completes both tickets")
	for key in keys: await svc.result(key)
	_check(not svc._device_unavailable and BAKE._pins.is_empty(), "second device failure preserves compute and pins drain")
	BAKE.clear_static()

	svc.raster = true
	for reset in [false, true]:
		keys = _pair_keys(svc, "canvas" + str(reset))
		_check(_finished(svc, 2).size() == 2, "both workers request raster together")
		svc._process(0.0)
		_check(svc.drawing == 2 and BAKE.drop_waiting(self) == 0, "two independent main-thread canvases are active")
		if reset:
			BAKE.clear_static()
			await process_frame
			await process_frame
			_check(svc.drawing == 0 and svc._workers.is_empty() and not svc.busy_status().busy and BAKE._pins.is_empty(),
				"stale raster callbacks cannot resume a stopped worker")
		else:
			var red := await svc.result(keys[0])
			var blue := await svc.result(keys[1])
			_check(red != null and blue != null and red.get_pixel(0, 0) == Color.RED and blue.get_pixel(0, 0) == Color.BLUE,
				"both canvas replies return to the correct ticket")
			BAKE.clear_static()
	svc.free()


func _warm_pipeline() -> void:
	var code := PLANET.bake_code()
	var params := PLANET.warm_params()
	var svc := WarmBake.new()
	root.add_child(svc)
	if DisplayServer.get_name() == "headless":
		var headless := BAKE.new()
		_check(not headless.warm_pipeline(code, params) and headless._jobs.is_empty(), "no warm job headless")
		headless.free()
	var files := DirAccess.get_files_at(folder)
	for i in 2:
		params.pass_id = i
		_check(svc.warm_pipeline(code, params) and not svc.warm_pipeline(code, params), "queue only one warm per program")
		var replies := _finished(svc, 1)
		_check(replies.size() == 1 and replies[0].work.size == Vector2i(8, 8) and replies[0].value.warmed == (i == 0), "warm reports compute result")
		svc._collect_finished()
		_check(svc._jobs.is_empty() and not svc.warm_pipeline(code, params), "skip an owned pipeline")
		code += "\n"
	_check(BAKE._pins.is_empty() and BAKE._cache.is_empty() and svc._unsaved.is_empty() and DirAccess.get_files_at(folder) == files
		and svc._failed_shaders.is_empty() and svc._worker_failed_shaders.is_empty(), "warm leaves no pins, maps, files or shader failures")
	svc._join_worker()
	svc.free()


func _affinity() -> void:
	var svc := AffinityBake.new()
	svc.name = "WorldBakes"
	root.add_child(svc)
	svc.set_process(false)
	var keys: Array[String] = []
	for i in 2:
		keys.append(svc.request_bake("paired" + str(i), "same program", {"pass_id": i}, SMALL, 1))
	var until := Time.get_ticks_msec() + 5000
	while Time.get_ticks_msec() < until and not svc.redirected.try_wait():
		OS.delay_msec(1)
	svc.release.post(2)
	var replies := _finished(svc, 2)
	_check(replies.size() == 2 and replies[0].work.worker_id == replies[1].work.worker_id
		and replies.any(func(r): return r.work.has("pipeline_variant")), "one device owns both cold passes")
	await process_frame
	await process_frame
	_check(svc._jobs.is_empty(), "worker handback runs even with node processing disabled")
	if svc._jobs.is_empty():
		var a := await svc.result(keys[0])
		var b := await svc.result(keys[1])
		_check(a != null and b != null and a.get_pixel(0, 0) == Color.RED and b.get_pixel(0, 0) == Color.BLUE,
			"pipeline reuse preserves both parameter sets")
	BAKE.clear_static()
	svc.free()


func _parallel_retirement() -> void:
	var palette := {"kind": 3, "a": Vector3.RIGHT, "b": Vector3.UP, "c": Vector3.BACK}
	var before := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	for i in 12:
		var svc := ParallelBake.new()
		svc.name = "WorldBakes"
		root.add_child(svc)
		var world := WORLD.new()
		world._baker = svc
		world.title_backdrop = true
		root.add_child(world)
		var material := ShaderMaterial.new()
		material.shader = Shader.new()
		material.shader.code = PLANET.SPHERE
		world._bake_planet(material, "planet|parallel|16", palette, 1011, SMALL)
		_check(_both_entered(svc) and BAKE._pins.size() == 2, "both title passes in flight")
		var slots := svc._workers.duplicate()
		match i % 4:
			0:
				root.remove_child(world)
				root.add_child(world)
				svc.release.post(2)
				await world.wait_ready()
			1:
				world.free()
				svc.release.post(2)
				_check(_finished(svc, 2).size() == 2, "retired title completes on both workers")
			2: BAKE.clear_static()
			3: BAKE.begin_shutdown(self)
		await process_frame
		await process_frame
		_check(_fallback(material) and BAKE._pins.is_empty() and BAKE._evict_on_unpin.is_empty()
			and BAKE.cached_image_count() == 0 and BAKE.cached_texture_count() == 0 and BAKE.unsaved_count(self) == 0,
			"retirement or reset leaves no binding, pins, maps or writes")
		if is_instance_valid(world): world.free()
		svc.queue_free()
		await process_frame
		_check(not is_instance_valid(svc) and slots.size() == 2 and slots.all(func(w): return not w.thread.is_started() and w.rd == null and w.pipelines.is_empty()),
			"both threads joined and both device caches empty")
	await process_frame
	_check(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT) == before, "repeated teardown leaves no orphan nodes")


func _disk() -> void:
	var svc := GateBake.new()
	svc.name = "WorldBakes"
	root.add_child(svc)
	svc.add_to_group("battle_loading")
	var spec := PLANET.board_job(1, 6)
	var key := BAKE.board_key(spec.key, spec.code, spec.params, SMALL)
	var path := folder.path_join(key + BAKE.BOARD_SUFFIX)
	svc.mock_board_key = key
	var maps: Array = await svc.board_maps(spec.key, spec.code, spec.params, SMALL)
	_check(maps.size() == 3 and not FileAccess.file_exists(path) and svc.written == 0, "all maps arrive without writing during loading")
	svc.remove_from_group("battle_loading")
	var until := Time.get_ticks_msec() + 5000
	while svc.written == 0 and Time.get_ticks_msec() < until: await process_frame
	_check(svc.written == 1 and FileAccess.file_exists(path), "the worker writes one board entry after loading")
	_check(not FileAccess.file_exists(folder.path_join(key + ".png")), "the board never writes PNG")
	BAKE.clear_static()
	svc.mock_board_key = ""
	var warm: Array = await svc.board_maps(spec.key, spec.code, spec.params, SMALL)
	_check(warm.size() == 3 and maps.size() == 3, "the warm worker loads the complete board entry")
	if warm.size() == 3 and maps.size() == 3:
		for i in 3:
			_check(warm[i].get_format() == BAKE.BOARD_FORMATS[i] and warm[i].has_mipmaps() and warm[i].get_data() == maps[i].get_data(),
				"warm map %d preserves format, pixels and mips" % i)
	BAKE.prune(folder, 1, {key: true}, "")
	_check(FileAccess.file_exists(path), "a held board entry survives the cache cap")
	BAKE.prune(folder, 1, {}, "")
	_check(not FileAccess.file_exists(path), "the cap counts and prunes an unheld board entry")
	BAKE.clear_static()
	svc.queue_free()
	await process_frame
	await process_frame


func _compression() -> void:
	if not BAKE._has_bc7_encoder():
		print("  SKIP: fresh BC7 colour bake and compressed cache checks need a build with a BC7 encoder")
		return
	var svc := GateBake.new()
	svc.name = "WorldBakes"
	root.add_child(svc)
	svc.add_to_group("battle_loading")
	var authored := folder.path_join("authored_fixture.png")
	var fixture := GateBake.bake_fixture(SMALL)
	var fixture_file := FileAccess.open(authored, FileAccess.WRITE)
	_check(fixture_file != null and fixture_file.store_buffer(fixture[0].save_png_to_buffer()), "wrote the authored fixture")
	if fixture_file != null: fixture_file.close()
	var spec := PLANET.board_job(1, 6)
	var board_off := BAKE.board_key(spec.key, spec.code, spec.params, SMALL)
	var board_on := BAKE.board_key(spec.key, spec.code, spec.params, SMALL, true)
	var bc7_board_path := folder.path_join(board_on + BAKE.BC7_SUFFIX)
	var colour_off := svc.request_authored(authored, SMALL)
	var relief_off := svc.request_authored(authored, SMALL, true)
	var backdrop := "planet|3|6|16|a"
	var backdrop_off := svc.request_bake(backdrop, "", {}, SMALL, 32)
	var packed_off := svc.request_bake("planet|3|6|16|b", "", {}, SMALL, 32)
	var sky_off := svc.request_bake("sky|6|fixture|16", "", {}, SMALL, 32)
	svc.mock_bc7_support = true
	BAKE.bc7_enabled = true
	var colour_on := svc.request_authored(authored, SMALL)
	var backdrop_on := svc.request_bake(backdrop, "", {}, SMALL, 32)
	var packed_on := svc.request_bake("planet|3|6|16|b", "", {}, SMALL, 32)
	var sky_on := svc.request_bake("sky|6|fixture|16", "", {}, SMALL, 32)
	var relief_on := svc.request_authored(authored, SMALL, true)
	var bc7_colour_path := folder.path_join(colour_on + BAKE.BC7_SUFFIX)
	_check(board_on != board_off and colour_on != colour_off and backdrop_on != backdrop_off,
		"board, authored and backdrop albedo use distinct BC7 keys")
	_check(relief_on == relief_off and packed_on == packed_off and sky_on == sky_off,
		"RockyRelief, packed backdrop data and sky keep their keys")
	svc.mock_bc7_support = false
	_check(not svc._use_bc7(true, SMALL), "unsupported renderers keep the lossless path")
	svc.mock_bc7_support = true
	_check(not svc._use_bc7(true, Vector2i(15, 8)), "unaligned maps keep their dimensions on the lossless path")
	BAKE.bc7_enabled = false
	var colour_bc7 := await svc.result(colour_on)
	var colour_plain := await svc.result(colour_off)
	var relief := await svc.relief_result(relief_on)
	await svc.relief_result(relief_off)
	for key in [backdrop_off, backdrop_on, packed_off, packed_on, sky_off, sky_on]:
		await svc.result(key)
	_check(colour_bc7 != null and colour_bc7.get_format() == Image.FORMAT_BPTC_RGBA and colour_bc7.has_mipmaps()
		and colour_plain != null and colour_plain.get_format() == Image.FORMAT_RGBA8,
		"queued authored work honours its own mode even after the preference changes")
	if colour_bc7 != null:
		var decoded := colour_bc7.duplicate() as Image
		_check(decoded.decompress() == OK and absf(decoded.get_pixel(0, 0).a - 0.8) < 0.02,
			"BC7 albedo retains material alpha")
		BAKE.bc7_enabled = true
		var tex := BAKE.texture(colour_bc7) as ImageTexture
		_check(tex != null and tex.get_format() == Image.FORMAT_BPTC_RGBA and BAKE.authored_texture_resident(authored, SMALL),
			"the main-thread texture path receives BC7 and finds it resident")
		BAKE.bc7_enabled = false
		_check(not BAKE.authored_texture_resident(authored, SMALL), "the BC7 texture does not count as resident with compression off")
	_check(relief != null and relief.height.get_format() == Image.FORMAT_RF and relief.masks.get_format() == Image.FORMAT_RG8,
		"RockyRelief stays in its native height and mask formats")
	var half := Image.create(SMALL.x, SMALL.y, true, Image.FORMAT_RGBAH)
	half.fill(Color(1.5, 0.4, 0.2, 0.6))
	var half_bytes := half.get_data()
	var half_result := BAKE._mip_result(half, "loaded", {}, false, true)
	_check(half_result.maps.get_format() == Image.FORMAT_RGBAH and half_result.maps.get_data() == half_bytes and not half_result.has("save"),
		"the BC7 encoder does not touch half-float pixels")
	BAKE.bc7_enabled = true
	svc.mock_board_key = board_on
	var maps := await svc.board_maps(spec.key, spec.code, spec.params, SMALL)
	_check(maps.size() == 3 and maps[0].get_format() == Image.FORMAT_BPTC_RGBA and maps[0].has_mipmaps(), "board albedo arrives as BC7 with mips")
	if maps.size() == 3:
		for i in [1, 2]:
			_check(maps[i].get_format() == BAKE.BOARD_FORMATS[i] and maps[i].get_data() == fixture[i].get_data(),
				"board map %d stays byte-identical including mips" % i)
	_check(not FileAccess.file_exists(bc7_board_path) and not FileAccess.file_exists(bc7_colour_path), "BC7 disk writes wait for the loading cover")
	svc.remove_from_group("battle_loading")
	var until := Time.get_ticks_msec() + 5000
	while svc.written < 2 and Time.get_ticks_msec() < until: await process_frame
	_check(svc.written == 2 and FileAccess.file_exists(bc7_board_path) and FileAccess.file_exists(bc7_colour_path),
		"the worker writes separate authored and atomic mixed-format board entries")
	BAKE.clear_static()
	_check(BAKE._bc7_encoder_available == null, "clear_static resets the BC7 encoder probe")
	svc.mock_board_key = ""
	BAKE.touch(folder, board_on, 1.0)
	BAKE.touch(folder, colour_on, 1.0)
	var warm := await svc.board_maps(spec.key, spec.code, spec.params, SMALL)
	var warm_colour := await svc.authored(authored, SMALL)
	var used := BAKE._read_used(folder)
	_check(float(used.get(board_on, 0)) > 1.0 and float(used.get(colour_on, 0)) > 1.0, "both BC7 disk hits refresh last use")
	_check(warm_colour != null and colour_bc7 != null and warm_colour.get_format() == Image.FORMAT_BPTC_RGBA
		and warm_colour.has_mipmaps() and warm_colour.get_data() == colour_bc7.get_data(), "warm authored BC7 preserves compressed bytes and mips")
	_check(warm.size() == 3, "warm board loads the complete mixed-format entry")
	if warm.size() == 3 and maps.size() == 3:
		for i in 3:
			_check(warm[i].get_format() == maps[i].get_format() and warm[i].get_data() == maps[i].get_data(),
				"warm board map %d preserves format, bytes and mips" % i)
	BAKE.prune(folder, 1, {board_on: true}, colour_on)
	_check(FileAccess.file_exists(bc7_board_path) and FileAccess.file_exists(bc7_colour_path), "held and fresh BC7 entries survive prune")
	var pruned := BAKE.prune(folder, 1, {}, "")
	_check(pruned.after == 0 and bc7_board_path.get_file() in pruned.removed and bc7_colour_path.get_file() in pruned.removed,
		"BC7 files count toward the disk cap and are pruned when unheld")
	# Feed a fresh raster colour map to the real worker path, with no disk entry to load.
	svc.add_to_group("battle_loading")
	var fresh_key := BAKE.cache_key("bc7-fresh-raster", "", {}, SMALL)
	svc._request(fresh_key, {"size": SMALL, "folder": folder, "bc7": svc._use_bc7(true, SMALL),
		"raster_maps": fixture[0]}, false)
	var fresh := await svc.result(fresh_key)
	_check(fresh != null and fresh.get_format() == Image.FORMAT_BPTC_RGBA and fresh.has_mipmaps(),
		"freshly baked raster colour is FORMAT_BPTC_RGBA with mips")
	BAKE.bc7_enabled = false
	BAKE.clear_static()
	svc.queue_free()
	DirAccess.remove_absolute(authored)
	await process_frame
	await process_frame


func _gpu() -> void:
	var svc := GateBake.new()
	svc.worker_count = 1 # Check reuse of one device and both shader variants.
	svc.name = "WorldBakes"
	root.add_child(svc)
	svc.add_to_group("battle_loading")
	# Let the engine's rendering server tick, but hold all results in the worker mailbox.
	svc.hold_replies = true
	var parity: Array = []
	for look in [[1, 6], [4, 8], [3, 7]]:
		var spec := PLANET.board_job(look[0], look[1])
		var holder: Array = []
		_start_board(svc, spec, PARITY_SIZE, holder)
		var legacy: Array[String] = []
		for pass_id in 3:
			var params: Dictionary = spec.params.duplicate()
			params["pass_id"] = pass_id
			legacy.append(svc.request_bake("legacy|" + spec.key + "|" + str(pass_id), spec.code, params, PARITY_SIZE, 32, pass_id == 2))
		parity.append({"holder": holder, "legacy": legacy, "key": BAKE.board_key(spec.key, spec.code, spec.params, PARITY_SIZE)})
	var replies: Array = []
	var until := Time.get_ticks_msec() + 20000
	while replies.size() < 12 and Time.get_ticks_msec() < until:
		await process_frame
		svc._mutex.lock()
		replies = svc._finished.duplicate()
		svc._mutex.unlock()
	svc.hold_replies = false
	_check(replies.size() == 12, "three board jobs and nine independent legacy passes completed")
	var devices := 0
	var pipelines := 0
	var boards := 0
	for reply in replies:
		var stages: Dictionary = reply.value.get("stages", {})
		if stages.has("device"): devices += 1
		if stages.has("pipeline"): pipelines += 1
		if reply.work.board:
			boards += 1
			_check(int(stages.get("strips", 0)) == 1, "board %s has one dispatch for all three maps" % reply.work.key.left(12))
	_check(devices == 1 and pipelines == 2 and boards == 3, "one device and two shader pipelines serve all twelve bakes")
	for row in parity:
		var old: Array[Image] = []
		for key in row.legacy: old.append(await svc.result(key))
		var maps: Array = row.holder.front() if not row.holder.is_empty() else []
		_check(maps.size() == 3 and not old.has(null), "both paths returned three images for " + row.key.left(12))
		if maps.size() != 3 or old.has(null): continue
		_check(maps[0].get_data() == old[0].get_data() and maps[1].get_data() == old[1].get_data(), "a and b match byte for byte")
		var h: Image = maps[2]
		var now := h.get_data().to_float32_array()
		var was := old[2].get_data().to_float32_array()
		var worst := 0.0
		if now.size() == was.size():
			for i in now.size(): worst = maxf(worst, absf(now[i] - was[i]))
		_check(h.get_format() == Image.FORMAT_RF and now.size() == was.size() and worst <= 1.0 / 65535.0,
			"float relief matches within 1/65535 (max %g)" % worst)
	BAKE.clear_static()
	svc.worker_count = 2
	svc.strips = 0
	svc.interrupt_strip = true
	var spec := PLANET.board_job(4, 8)
	var interrupted: Array = []
	_start_board(svc, spec, Vector2i(512, 512), interrupted)
	_start_board(svc, PLANET.board_job(1, 6), Vector2i(512, 512), interrupted)
	until = Time.get_ticks_msec() + 5000
	var began := 0
	while began < 2 and Time.get_ticks_msec() < until:
		if svc.entered.try_wait(): began += 1
		else: await process_frame
	_check(began == 2, "two compute workers each reached the end of their first strip")
	var slots := svc._workers.duplicate()
	BAKE.clear_static()
	await process_frame
	await process_frame
	_check(slots.size() == 2 and slots.all(func(w): return not w.thread.is_started() and w.rd == null and w.pipelines.is_empty())
		and svc.strips == 2 and interrupted == [[], []], "shutdown stops both at the next strip and frees both devices and pipelines")
	svc.queue_free()
	await process_frame
	await process_frame


func _compatibility() -> void:
	var svc := BAKE.service(self)
	var spec := PLANET.board_job(1, 6)
	var size := Vector2i(64, 32)
	var single: Image = await svc.bake("compat_single", spec.code, spec.params, size, 32)
	var maps: Array = await svc.board_maps(spec.key, spec.code, spec.params, size)
	_check(single != null and maps.size() == 3, "Compatibility returns both a single map and the three-map board")
	if single != null and maps.size() == 3:
		_check(not BAKE._blank(single) and single.get_data() == maps[0].get_data(), "Compatibility preserves the single-map albedo")
		_check(maps[2].get_format() == Image.FORMAT_RF, "Compatibility's third pass still returns float relief")


func _run() -> void:
	var had_override := OS.has_environment("VS_WORLD_CACHE")
	var override := OS.get_environment("VS_WORLD_CACHE")
	OS.set_environment("VS_WORLD_CACHE", folder)
	_save_png("a")
	_save_png("b")
	await _early()
	await _queue_and_close()
	await _parallel()
	await _affinity()
	_warm_pipeline()
	await _parallel_retirement()
	await _planet_pair()
	await _disk()
	await _compression()
	if DisplayServer.get_name() != "headless" and RenderingServer.get_current_rendering_method() != "gl_compatibility":
		await _gpu()
	elif "--require-compute" in OS.get_cmdline_user_args():
		_check(false, "compute parity requires a Forward+ or Mobile window")
	elif DisplayServer.get_name() != "headless":
		await _compatibility()
	else:
		print("  SKIP: GPU parity and canvas fallback need a window")
	BAKE.clear_static()
	if had_override: OS.set_environment("VS_WORLD_CACHE", override)
	else: OS.unset_environment("VS_WORLD_CACHE")
	for name in DirAccess.get_files_at(folder):
		if BAKE._bake_name(name): DirAccess.remove_absolute(folder.path_join(name))
	DirAccess.remove_absolute(folder)
	if failures == 0: print("PASS: bake_service_check")
	else: printerr("FAIL: bake_service_check (%d)" % failures)
	quit(1 if failures else 0)
