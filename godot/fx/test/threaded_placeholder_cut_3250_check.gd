extends SceneTree
## Issue 3250: repeat concurrent threaded death cuts on the five seed-361
## placeholder hulls (V16_37, V15_37, V14_23, C16s_23, C13s_23) where hp_core
## is missing and ships fall back to placeholder blocks.
##
## Verifies:
## 1. _section_faces discards invalid triangles as whole triples without
##    shifting subsequent triangle boundaries.
## 2. Cold concurrent multi-worker DEATH._cut waves across all five placeholder
##    hulls with >= 2 genuinely parked barrier workers (before any serial
##    warmup) survive with zero crashes or errors.
## 3. Repeated board-debris worker cuts through DEBRIS.cut (the world_living
##    _cut_chunks -> hull_debris.gd -> DEATH._cut -> _run_cut_batch ->
##    _seal_loops -> _cap_outline -> _section_kit -> _section_recess ->
##    SectionFit.point path) execute real cut work on helper lanes (not merely
##    joined idle task IDs).
## 4. Every hull produces recessed cap backing geometry (confirming
##    _section_recess and SectionFit.point ran), finite vertex/normal/UV data,
##    zero leftover _seal scratch state, zero leaked cut lanes, exact parity
##    with serial cuts, and zero Godot errors through full teardown.

const GUARD := preload("res://tools/ci/check_guard.gd")
const DEATH := preload("res://fx/fx_death.gd")
const DEBRIS := preload("res://world/hull_debris.gd")
const VIEW := preload("res://render/ship_view.gd")

const HULLS := [
	["V16_37", "sunward", "Cruiser"],
	["V15_37", "sunward", "Destroyer"],
	["V14_23", "sunward", "Frigate"],
	["C16s_23", "hullbreakers", "Carrier"],
	["C13s_23", "hullbreakers", "Frigate"],
]
const CONCURRENT_WAVES := 10
const DEBRIS_ROUNDS := 10


class ErrorSink extends Logger:
	var lock := Mutex.new()
	var errors: Array[String] = []

	func _log_error(function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_WARNING:
			return
		var msg := rationale if rationale != "" else code
		if msg.begins_with("placeholder hull:"):
			return
		lock.lock()
		errors.append("%s:%d %s: %s" % [file, line, function, msg])
		lock.unlock()


var failures := 0
var sink := ErrorSink.new()


func _init() -> void:
	GUARD.arm(self, "threaded_placeholder_cut_3250_check", 60)
	OS.add_logger(sink)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if not ok:
		failures += 1
		printerr("threaded placeholder cut: FAIL: " + msg)


func _pool_threads() -> int:
	var cores := OS.get_processor_count()
	var cap := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
	var pool := cores if cap <= 0 else cap
	return mini(pool, HULLS.size())


func _await_parked(ready_sem: Semaphore, go_sem: Semaphore, n: int, label: String) -> bool:
	var parked := 0
	var deadline := Time.get_ticks_msec() + 20000
	while parked < n and Time.get_ticks_msec() < deadline:
		if ready_sem.try_wait():
			parked += 1
		else:
			OS.delay_msec(1)
	go_sem.post(n)
	_check(parked >= 2 and parked == n, "%s barrier: %d of %d workers parked within 20 s (need >= 2)" % [label, parked, n])
	return parked >= 2 and parked == n


func _test_section_faces_whole_triangle() -> void:
	var verts := PackedVector3Array([
		Vector3(0.0, 0.0, 0.0),
		Vector3(1.0, 0.0, 0.0),
		Vector3(0.0, 1.0, 0.0),
		Vector3(2.0, 0.0, 0.0),
		Vector3(3.0, 0.0, 0.0),
		Vector3(2.0, 1.0, 0.0),
	])
	# Tri 0 valid, tri 1 has out-of-range index 99, tri 2 has negative index -1,
	# tri 3 valid, plus a trailing incomplete pair (0, 1).
	var idx := PackedInt32Array([0, 1, 2, 0, 99, 2, -1, 4, 5, 3, 4, 5, 0, 1])
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_INDEX] = idx
	var faces := PackedVector3Array()
	DEATH._section_faces({"arrays": arr}, faces, null)
	_check(faces.size() == 6, "_section_faces drops whole invalid triangles and incomplete tail (got %d verts, expected 6)" % faces.size())
	if faces.size() == 6:
		var tri0_ok := faces[0] == verts[0] and faces[1] == verts[1] and faces[2] == verts[2]
		var tri1_ok := faces[3] == verts[3] and faces[4] == verts[4] and faces[5] == verts[5]
		_check(tri0_ok and tri1_ok, "_section_faces keeps subsequent triangle boundaries aligned after dropping bad triangle")


func _sources() -> Array:
	# Force the missing-manifest placeholder path even when real hull GLBs are installed locally.
	var prev_manifest: Variant = VIEW._manifest
	VIEW._manifest = {}
	var sources: Array = []
	for hull: Array in HULLS:
		var view := VIEW.new()
		root.add_child(view)
		view.setup({"id": hull[0], "fac": hull[1], "cls": hull[2], "facing": 0}, Vector3.ZERO)
		# Gather one hull at a time because DEBRIS.gather keeps only the first ship per faction.
		var gathered := DEBRIS.gather([view])
		if view.code == hull[0] and view.hull_source.is_empty() and gathered.size() == 1:
			sources.append(gathered)
		view.free()
	VIEW._manifest = prev_manifest
	return sources


func _debris_job_for(source: Dictionary) -> Dictionary:
	var box := AABB()
	var first := true
	var surfs: Array = source["surfs"]
	for sd: Dictionary in surfs:
		var xf: Transform3D = sd["xf"]
		var s_arr: Array = sd["arrays"]
		var raw_verts: PackedVector3Array = s_arr[Mesh.ARRAY_VERTEX]
		var verts: PackedVector3Array = xf * raw_verts
		for p in verts:
			if first:
				box = AABB(p, Vector3.ZERO)
				first = false
			else:
				box = box.expand(p)
	var seeds := PackedVector3Array()
	for j in 4:
		seeds.append(box.position + box.size * Vector3((float(j) + 0.5) / 4.0, 0.5, 0.5))
	return {"surfs": surfs, "seeds": seeds}


func _cut_direct(source: Dictionary, abort: DEATH.CutAbort) -> Array:
	var chunks: Array = []
	var job := _debris_job_for(source)
	for pc: Dictionary in DEATH._cut(job, abort):
		if int(pc["n"]) > 0:
			pc["faction"] = source["faction"]
			chunks.append(pc)
	return chunks


func _cuts_debris(sources: Array) -> Array:
	var cuts: Array = []
	var abort := DEATH.CutAbort.new()
	for hull_sources: Array in sources:
		cuts.append(DEBRIS.cut(hull_sources, abort))
	return cuts


func _drain_helpers() -> int:
	var count := 0
	var helpers: Variant = DEATH.take_cut_helper_ids()
	if helpers is Array:
		for tid in (helpers as Array):
			var id := int(tid)
			while not WorkerThreadPool.is_task_completed(id):
				await process_frame
			WorkerThreadPool.wait_for_task_completion(id)
			count += 1
	return count


func _merge_work(dst: Dictionary, src: Dictionary) -> void:
	for k: String in src:
		dst[k] = int(dst.get(k, 0)) + int(src[k])


func _has_recess(pieces: Array) -> bool:
	for pc: Dictionary in pieces:
		if not pc.has("cap"):
			continue
		var cap: Array = pc["cap"]
		var tags: PackedColorArray = cap[Mesh.ARRAY_COLOR]
		for tag: Color in tags:
			# The backing wall tag is emitted by _section_recess after SectionFit.point runs.
			if is_equal_approx(tag.r, DEATH.CAP_WALL.r) and is_equal_approx(tag.b, 0.88):
				return true
	return false


func _geometry_valid(pieces: Array) -> bool:
	if pieces.is_empty():
		return false
	var total_cap_loops := 0
	for pc: Dictionary in pieces:
		if pc.has("_seal"):
			return false
		total_cap_loops += int(pc.get("cap_loops", 0))
		var pc_surfs: Array = pc["surfs"]
		for sd: Dictionary in pc_surfs:
			var arr: Array = sd["arrays"]
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			for v in verts:
				if not v.is_finite():
					return false
			for vi in idx:
				if vi < 0 or vi >= verts.size():
					return false
		if pc.has("cap"):
			var cap: Array = pc["cap"]
			var cv: PackedVector3Array = cap[Mesh.ARRAY_VERTEX]
			var cn: PackedVector3Array = cap[Mesh.ARRAY_NORMAL]
			var cuv: PackedVector2Array = cap[Mesh.ARRAY_TEX_UV]
			if cv.is_empty() or cn.size() != cv.size() or cuv.size() != cv.size():
				return false
			for i in cv.size():
				if not cv[i].is_finite() or not cn[i].is_finite() or not cuv[i].is_finite():
					return false
	return total_cap_loops > 0


func _finish() -> void:
	DEATH.cut_serial = false
	var stray_helpers: Variant = DEATH.take_cut_helper_ids()
	if stray_helpers is Array:
		for tid in (stray_helpers as Array):
			WorkerThreadPool.wait_for_task_completion(int(tid))
	DEATH.take_cut_helper_work()
	VIEW.clear_static()
	# Remove logger only after all teardown/cleanup completes so teardown errors fail the check.
	OS.remove_logger(sink)
	sink.lock.lock()
	var errs := sink.errors.duplicate()
	sink.lock.unlock()
	for e in errs:
		_check(false, "Godot error logged: " + e)
	if failures == 0:
		quit(0)
	else:
		printerr("threaded placeholder cut: FAIL (%d failure(s))" % failures)
		quit(1)


func _run() -> void:
	var t0 := Time.get_ticks_msec()
	_test_section_faces_whole_triangle()
	if failures > 0:
		_finish()
		return

	var sources := _sources()
	_check(sources.size() == HULLS.size(), "built placeholder sources for all %d hulls (got %d)" % [HULLS.size(), sources.size()])
	if sources.size() != HULLS.size():
		_finish()
		return

	var lane_budget := DEATH.cut_lanes(4)
	var n_barrier := _pool_threads()
	_check(n_barrier >= 2, "worker pool requires >= 2 concurrent threads for barrier contention (got %d)" % n_barrier)
	if n_barrier < 2:
		_finish()
		return

	var serial: Array = []
	var total_concurrent_helpers := 0
	var total_debris_helpers := 0
	var concurrent_work := {}
	var debris_work := {}
	DEATH.take_cut_helper_work()
	DEATH.cut_serial = false

	# Phase 1: concurrent multi-hull barrier waves (wave 0 runs strictly cold before any serial reference).
	for wave in CONCURRENT_WAVES:
		var boxes: Array[Dictionary] = []
		for _i in HULLS.size():
			boxes.append({"pieces": []})
		var abort := DEATH.CutAbort.new()
		var ready_sem := Semaphore.new()
		var go_sem := Semaphore.new()
		var tids: Array[int] = []
		for i in HULLS.size():
			var box: Dictionary = boxes[i]
			var hull_list: Array = sources[i]
			var src_dict: Dictionary = hull_list[0]
			var parked_worker := i < n_barrier
			tids.append(WorkerThreadPool.add_task(func() -> void:
				if parked_worker:
					ready_sem.post()
					go_sem.wait()
				box["pieces"] = _cut_direct(src_dict, abort)
			, parked_worker, "issue 3250 concurrent placeholder cut"))
		var parked := _await_parked(ready_sem, go_sem, n_barrier, "concurrent placeholder wave %d" % (wave + 1))
		for tid in tids:
			while not WorkerThreadPool.is_task_completed(tid):
				await process_frame
			WorkerThreadPool.wait_for_task_completion(tid)
		total_concurrent_helpers += await _drain_helpers()
		_merge_work(concurrent_work, DEATH.take_cut_helper_work())
		if not parked:
			_finish()
			return
		_check(DEATH._lanes_in_use == 0, "concurrent wave %d returned all reserved lanes (%d)" % [wave + 1, DEATH._lanes_in_use])
		if wave == 0:
			DEATH.cut_serial = true
			serial = _cuts_debris(sources)
			DEATH.cut_serial = false
			_check(serial.size() == HULLS.size(), "serial reference cut all %d hulls" % HULLS.size())
		for i in HULLS.size():
			var pieces: Array = boxes[i]["pieces"]
			_check(_has_recess(pieces) and _geometry_valid(pieces) and pieces == serial[i],
				"concurrent wave %d, %s: missing recess, invalid geometry, or mismatch with serial" % [wave + 1, HULLS[i][0]])
			if failures > 0:
				_finish()
				return

	# Phase 2: repeat the exact world_living._cut_chunks -> DEBRIS.cut -> DEATH._cut worker path.
	for attempt in DEBRIS_ROUNDS:
		var result := {"cuts": []}
		var task := WorkerThreadPool.add_task(func() -> void: result["cuts"] = _cuts_debris(sources), false, "board debris cut")
		while not WorkerThreadPool.is_task_completed(task):
			await process_frame
		WorkerThreadPool.wait_for_task_completion(task)
		var helper_count := await _drain_helpers()
		total_debris_helpers += helper_count
		_merge_work(debris_work, DEATH.take_cut_helper_work())
		_check(DEATH._lanes_in_use == 0, "debris round %d returned all reserved lanes (%d)" % [attempt + 1, DEATH._lanes_in_use])
		if lane_budget > 0:
			# Each hull submits both edge and seal helper batches when helper lanes exist.
			_check(helper_count >= 2 * HULLS.size(),
				"debris round %d submitted %d helper batches (expected >= %d)" % [attempt + 1, helper_count, 2 * HULLS.size()])
		var cuts: Array = result["cuts"]
		_check(cuts.size() == HULLS.size(), "debris round %d cut all %d hulls" % [attempt + 1, HULLS.size()])
		for i in mini(cuts.size(), HULLS.size()):
			var pieces: Array = cuts[i]
			_check(_has_recess(pieces) and _geometry_valid(pieces) and pieces == serial[i],
				"debris round %d, %s: missing recess, invalid geometry, or mismatch with serial" % [attempt + 1, HULLS[i][0]])
			if failures > 0:
				_finish()
				return

	var conc_edges := int(concurrent_work.get("death cut edges", 0))
	var conc_seals := int(concurrent_work.get("death cut seals", 0))
	var deb_edges := int(debris_work.get("death cut edges", 0))
	var deb_seals := int(debris_work.get("death cut seals", 0))
	if lane_budget > 0:
		_check(total_concurrent_helpers > 0, "concurrent waves spawned helper lanes (got %d)" % total_concurrent_helpers)
		_check(conc_edges + conc_seals > 0,
			"concurrent waves executed real helper cut work (edges=%d, seals=%d)" % [conc_edges, conc_seals])
		_check(deb_edges > 0 and deb_seals > 0,
			"debris rounds executed real helper cut work in both edge and seal batches (edges=%d, seals=%d)" % [deb_edges, deb_seals])

	var elapsed_s := float(Time.get_ticks_msec() - t0) / 1000.0
	if failures == 0:
		print("threaded placeholder cut: PASS (%d concurrent waves [barrier=%d] + %d debris rounds, %d hulls each, helpers=%d+%d, work=e%d/s%d+e%d/s%d, %.2f s, all recessed seal geometry matches serial)"
			% [CONCURRENT_WAVES, n_barrier, DEBRIS_ROUNDS, HULLS.size(), total_concurrent_helpers, total_debris_helpers,
				conc_edges, conc_seals, deb_edges, deb_seals, elapsed_s])
	_finish()
