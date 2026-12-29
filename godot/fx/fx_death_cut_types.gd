extends RefCounted
## Issue 4249 (Wave B2 of 4239): the death cut's shared types, split out of fx_death.gd with no change in behaviour.
## The cap roles (vertex colour codes the cap and section shaders read), the staging camera's pixel size, and the
## CutWork and CutAbort classes a cut hands between the main thread and its worker lanes. fx_death.gd keeps an alias
## for every name here (DEATH.CutWork, DEATH.CAP_RIB and the rest), so callers and subclasses are unchanged.
## A leaf: it preloads nothing, and never fx_death.gd.


const CAP_METAL := 0


const CAP_GLASS := 1


const CAP_FLESH := 2


const CAP_LIP := Color(0.25, 1.0, 0, 1)


const CAP_LIP_INSET := Color(0.25, 0.30, 0, 1)


const CAP_RIB := Color(0.45, 0, 0, 1)


const CAP_DECK := Color(0.60, 0, 0, 1)


const CAP_WALL := Color(0.75, 0, 0, 1)


const CAP_MACHINERY := Color(0.82, 0, 0, 1)


const CAP_CORE := Color(0.86, 0, 0, 1)


# One pixel at the staging camera (r 170, vertical FOV 45, 1080 lines). The floor holds distant events readable;
# the world extent lets them grow naturally as the player zooms in.
const STAGING_UNITS_PER_PIXEL := 2.0 * 170.0 * tan(PI / 8.0) / 1080.0


class CutWork extends RefCounted:
	var task := -1
	var inputs: Dictionary
	var build_live_meshes := false
	var cover_cut := false   # issue 3038: made by the load cover's hull prep (precompute under_cover with shared_cuts)
	var disk_hit := false   # issue 3990: the pieces came from fx_death_cut_cache.gd (an earlier launch's identical cut)
	var disk_ok := false   # issue 3990: a pristine cover cut (precompute), the only kind the disk reads or keeps
	var use_helpers := true
	var own_meshes := false   # issue 4313: the worker still makes the ship's meshes after the base (run_opening_cut). Set before it starts
	var split_route := "cut"
	var proxy_surfaces_cut := 0   # issue 3080: dense surfaces cut with PROXY.plan_pieces
	# The progress lock publishes the immutable base once the cut, seals and shapes are ready.
	# Optional LOD results are only read after joining the task.
	var pieces: Array
	var base_meshes: Array[ArrayMesh]
	var opening_meshes: Array[ArrayMesh]   # read after join only
	var lod_meshes: Array[ArrayMesh]
	var lods: Array
	var cut_usec := 0
	# Read after joining. Surface stages sum worker time across overlapping surfaces.
	var surface_usec := {"refine": 0, "classify": 0, "pack": 0}
	var envelope_usec := 0
	var seal_usec := 0
	var hulls_usec := 0
	var mesh_usec := 0
	# Issue 4968 (PT10 G6-5): where a cold cut's time goes, in ms, also on the ship's cut job. The key and the envelope can run
	# beside other steps, so these never add up to cut_usec. 0: that step never ran for these pieces.
	const SUB_TIMERS: Array[String] = ["key_ms", "seal_edges_ms", "seal_envelope_ms", "seal_loops_ms", "longest_surface_ms"]
	var key_ms := 0.0
	var seal_edges_ms := 0.0
	var seal_envelope_ms := 0.0
	var seal_loops_ms := 0.0
	var longest_surface_ms := 0.0
	var own_abort: CutAbort   # issue 4968: stops this cut alone, once its stored pieces turn up. Null: no look-up ran beside it
	var _progress_lock := Mutex.new()
	var _stage := "cut queued"
	var _base_ready := false
	var _skip_lods := false
	var _dying := false   # issue 4313: the ship is dead, so its surfaces go to the renderer first
	var _dropped := false   # issue 4313: the ship gave this cut up, so nobody will draw what it has not made yet

	func hurry() -> void:
		_progress_lock.lock()
		_dying = true
		_progress_lock.unlock()

	func dying() -> bool:
		_progress_lock.lock()
		var now := _dying
		_progress_lock.unlock()
		return now

	func drop_meshes() -> void:
		_progress_lock.lock()
		_dropped = true
		_progress_lock.unlock()

	func meshes_dropped() -> bool:
		_progress_lock.lock()
		var now := _dropped
		_progress_lock.unlock()
		return now

	func skip_lods() -> void:
		_progress_lock.lock()
		_skip_lods = true
		_progress_lock.unlock()

	func lods_skipped() -> bool:
		_progress_lock.lock()
		var skipped := _skip_lods
		_progress_lock.unlock()
		return skipped

	func note_proxy_surface() -> void:
		_progress_lock.lock()
		proxy_surfaces_cut += 1
		_progress_lock.unlock()

	func note_surface_times(refine: int, classify: int, pack: int) -> void:
		_progress_lock.lock()
		surface_usec["refine"] = int(surface_usec["refine"]) + refine
		surface_usec["classify"] = int(surface_usec["classify"]) + classify
		surface_usec["pack"] = int(surface_usec["pack"]) + pack
		longest_surface_ms = maxf(longest_surface_ms, float(refine + classify + pack) / 1000.0)
		_progress_lock.unlock()

	# The time since start, from any lane. The last lane to finish a step sets it.
	func note_ms(timer: String, start: int) -> void:
		var ms := float(Time.get_ticks_usec() - start) / 1000.0
		_progress_lock.lock()
		set(timer, maxf(float(get(timer)), ms))
		_progress_lock.unlock()

	# Stored pieces replace a cut stopped part way, so its times go. The key's stays: it was made for them.
	func forget_cut_times() -> void:
		surface_usec = {"refine": 0, "classify": 0, "pack": 0}
		envelope_usec = 0
		seal_usec = 0
		for timer: String in SUB_TIMERS.slice(1):
			set(timer, 0.0)

	func set_stage(value: String) -> void:
		_progress_lock.lock()
		_stage = value
		_progress_lock.unlock()

	func stage() -> String:
		_progress_lock.lock()
		var value := _stage
		_progress_lock.unlock()
		return value

	func publish_base(value: Array, meshes: Array[ArrayMesh]) -> void:
		_progress_lock.lock()
		pieces = value
		base_meshes = meshes
		_base_ready = true
		_stage = "LOD"
		_progress_lock.unlock()

	func publish_lods(levels: Array, meshes: Array[ArrayMesh], elapsed: int) -> void:
		_progress_lock.lock()
		if not _skip_lods:
			lods = levels
			lod_meshes = meshes
		mesh_usec = elapsed
		_stage = "cut ready"
		_progress_lock.unlock()

	func base_ready() -> bool:
		_progress_lock.lock()
		var ready := _base_ready
		_progress_lock.unlock()
		return ready


class CutAbort extends RefCounted:
	var _lock := Mutex.new()
	var _cancelled := false
	var _battle: CutAbort   # issue 4968: a cut's own abort also stops with its battle's, and never cancels that one

	func _init(battle: CutAbort = null) -> void:
		_battle = battle

	func cancel() -> void:
		_lock.lock()
		_cancelled = true
		_lock.unlock()

	func cancelled() -> bool:
		_lock.lock()
		var stopped := _cancelled
		_lock.unlock()
		return stopped or (not is_same(_battle, null) and _battle.cancelled())

	# Issue 5021: the stop question for a queued job. This Callable holds the abort to the end of the job, as CutTurn.run
	# holds its turn (issue 4335). One of cancelled itself keeps no reference: the abort was freed under the worker asking.
	func stop_check() -> Callable:
		return is_cancelled.bind(self)

	static func is_cancelled(abort: CutAbort) -> bool:
		return abort.cancelled()

	# A cancellation during the final mesh upload must win before the base becomes visible.
	func publish_base(work: CutWork, pieces: Array, meshes: Array[ArrayMesh]) -> bool:
		_lock.lock()
		var publish := not cancelled()   # its battle's cancel counts too
		if publish:
			work.publish_base(pieces, meshes)
		_lock.unlock()
		return publish

	# The last LOD upload can outlive cancellation. Keep the published base untouched.
	func publish_lods(work: CutWork, levels: Array, meshes: Array[ArrayMesh], elapsed: int) -> void:
		_lock.lock()
		if not cancelled():
			work.publish_lods(levels, meshes, elapsed)
		_lock.unlock()
