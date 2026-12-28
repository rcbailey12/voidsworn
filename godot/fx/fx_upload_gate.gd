extends RefCounted
## Issue 4313: how many bytes of new mesh the worker lanes may hand the renderer in one frame of a live fight.
##
## A worker's add_surface_from_arrays packs its buffers on the worker, but the upload itself is only queued there: the main
## thread runs it inside its next RenderingServer call. Two rebuilt hulls landing in one frame therefore stopped whichever
## effects span made that call for 15 to 60 ms (pools, lights, smoke, ships or weap_death, a different one every run).
## enter() lets a worker queue its next surface once this frame has room. It never waits on the main thread, never changes
## a mesh, and never holds a worker that nobody will let go:
##   closed    no live fight is stepping (load cover, capture, headless, a parked or released battle): no wait at all
##   stopped   nobody wants the mesh now (quit, retire, a new cut, a dead ship's wound): false at once, and the caller must
##             drop the surface, because no frame's share was charged for it
##   stale     no step for stale_us (a paused tree, a stalled main thread): let through, and counted as forced
##   max wait  upload wait caps at max_wait_us (a worker that gave up its live CPU slot still waits to reacquire one)
##   crowded   max_held workers wait already, half the pool's threads: likewise. A wound's rebuild and a cut wait on
##             different lanes, so on a small pool they could hold every thread between them, and the main thread stops for
##             some of that pool's work (culling, a hole's cut) before the step that would let them go
## A dying hull's surfaces go before every other waiting one, also when it dies while they wait. Workers call this, so it
## keeps to typed operators (issue 3499).

const FRAME_BYTES := 1 << 20   # issue 4928 (G4-1): 1 MB live upload share (MAX_DEBT=3 -> 3 MB max overdraft)
const POLL_US := 500
const STALE_US := 400_000
const MAX_WAIT_US := 400_000
const MAX_DEBT := 3   # frames of share one overdraft can cost the surfaces behind it

static var frame_bytes := FRAME_BYTES   # the checks lower it, and lengthen both waits so a loaded PC cannot open the gate
static var stale_us := STALE_US
static var max_wait_us := MAX_WAIT_US
static var max_held := held_limit()
static var _lock := Mutex.new()
static var _owner := 0      # the instance id of the fx whose steps refill the frame, 0 when closed
static var _left := 0
static var _stamp := 0
static var _waiting := 0    # surfaces waiting now
static var _dying := 0      # and the dying hulls' among them
static var _surfaces := 0
static var _bytes := 0
static var _waits := 0
static var _waited_us := 0
static var _forced := 0     # let through with no room, by one of the three limits
static var _cpu_active := 0
static var _cpu_urgent_wait := 0
static var _cpu_peak := 0
static var _cpu_holders := {}   # not GPU: integer thread ids holding a live CPU worker slot


# 8 of 16 threads, one more than a fight can bring here (4 cut lanes and BREACH_REBUILD_CAP wounds). 2 of 4.
static func held_limit() -> int:
	var threads := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
	if threads < 0:
		threads = OS.get_processor_count()
	return maxi(threads / 2, 1)


# One step of the live fight: this frame may take FRAME_BYTES more. An overdraft (one surface may pass the line, so a big
# one always goes) is paid back first.
static func refill(owner: int) -> void:
	_lock.lock()
	_left = frame_bytes if _owner != owner else mini(_left + frame_bytes, frame_bytes)
	_owner = owner
	_stamp = Time.get_ticks_usec()
	_lock.unlock()


# The fight stopped stepping live (parked, released, or its clock became manual). Another battle's gate is left alone.
static func open(owner: int) -> void:
	_lock.lock()
	if _owner == owner:
		_owner = 0
	_lock.unlock()


static func live() -> bool:
	_lock.lock()
	var on := _owner != 0
	_lock.unlock()
	return on


static func has_room() -> bool:
	_lock.lock(); var ok := _owner == 0 or _left > 0; _lock.unlock(); return ok

static func cpu_stats(reset_peak := false) -> Vector3i:
	_lock.lock()
	var out := Vector3i(_cpu_active, _cpu_urgent_wait, _cpu_peak)
	if reset_peak: _cpu_peak = _cpu_active
	_lock.unlock()
	return out

# Issue 4928 (G4-1): unified live-fight CPU slot shared by breaches, cuts, hurry lanes, sub-helpers and scrap (<= 50% cores).
static func cpu_slot(urgent := false, stopped := Callable(), dying := Callable(), wait := true) -> int:
	if Thread.is_main_thread(): return 0
	var tid: int = OS.get_thread_caller_id()
	var cap := held_limit()
	var queued := false
	while true:
		var halt: bool = stopped.is_valid() and stopped.call()
		var first: bool = urgent or (dying.is_valid() and dying.call())
		_lock.lock()
		if _owner == 0 or halt or _cpu_holders.has(tid):
			if queued: _cpu_urgent_wait -= 1
			_lock.unlock(); return 0
		if _cpu_active < cap and (first or _cpu_urgent_wait == 0):
			if queued: _cpu_urgent_wait -= 1
			_cpu_holders[tid] = true; _cpu_active += 1
			if _cpu_active > _cpu_peak: _cpu_peak = _cpu_active
			_lock.unlock(); return 1
		if not wait:
			_lock.unlock(); return -1
		if first and not queued:
			queued = true; _cpu_urgent_wait += 1
		_lock.unlock()
		OS.delay_usec(POLL_US)
	return 0

static func release_cpu() -> void:
	var tid: int = OS.get_thread_caller_id()
	_lock.lock()
	if _cpu_holders.erase(tid): _cpu_active = maxi(_cpu_active - 1, 0)
	_lock.unlock()

static func run_cpu(work: Callable, urgent := false, stopped := Callable(), dying := Callable(), skip_stopped := false) -> void:
	var slot := cpu_slot(urgent, stopped, dying, true)
	var skip: bool = skip_stopped and stopped.is_valid() and stopped.call()
	if not skip: work.call()
	if slot > 0: release_cpu()

# Issue 4928 (G4-1): main-thread uploads share the live frame budget without blocking; preserves _left sentinels.
static func try_take_main(bytes: int, allow_overdraft := false) -> bool:
	_lock.lock()
	var ok := _owner == 0 or _left > 0 or allow_overdraft
	if _owner != 0 and ok:
		var floor_b := -MAX_DEBT * frame_bytes
		if _left >= floor_b: _left = maxi(_left - bytes, floor_b)
		_surfaces += 1; _bytes += bytes
	_lock.unlock()
	return ok


# Wait for this frame's room, then take it. True: queue the surface. False: the job was stopped, before or during the wait.
# Both questions are asked again at every look, so a ship that dies in the queue moves its own surfaces up.
static func enter(bytes: int, stopped := Callable(), dying := Callable()) -> bool:
	if Thread.is_main_thread():
		return not (stopped.is_valid() and stopped.call())
	var from := Time.get_ticks_usec()
	var tid: int = OS.get_thread_caller_id()
	var cap := held_limit()
	var waiting := false
	var ahead := false   # counted in _dying
	var yielded_cpu := false
	var cpu_queued := false
	while true:
		var halt: bool = stopped.is_valid() and stopped.call()
		var first: bool = dying.is_valid() and dying.call()
		_lock.lock()
		var t := Time.get_ticks_usec()
		var room := _owner == 0 or (_left > 0 and (first or _dying == 0))
		var late := t - _stamp > stale_us or t - from > max_wait_us
		var crowded := not waiting and _waiting >= max_held
		var need_cpu := yielded_cpu and _owner != 0 and not _cpu_holders.has(tid)
		var cpu_ok := not need_cpu or (_cpu_active < cap and (first or _cpu_urgent_wait == 0))
		if halt or ((room or late or crowded) and cpu_ok):
			if waiting:
				_waiting -= 1
				_dying -= int(ahead)
				_waits += 1
				_waited_us += t - from
			if cpu_queued: _cpu_urgent_wait -= 1
			if not halt:
				if need_cpu:
					_cpu_holders[tid] = true; _cpu_active += 1
					if _cpu_active > _cpu_peak: _cpu_peak = _cpu_active
				_left = maxi(_left - bytes, -MAX_DEBT * frame_bytes)
				_surfaces += 1
				_bytes += bytes
				_forced += int(not room)
			_lock.unlock()
			return not halt
		if not waiting:
			waiting = true
			_waiting += 1
			if _cpu_holders.erase(tid): _cpu_active = maxi(_cpu_active - 1, 0); yielded_cpu = true
		if first and not ahead:
			ahead = true
			_dying += 1
		var want_u := yielded_cpu and first and (room or late)
		if want_u != cpu_queued:
			cpu_queued = want_u; _cpu_urgent_wait += 1 if want_u else -1
		_lock.unlock()
		OS.delay_usec(POLL_US)
	return false


# About what the renderer stores for one surface's arrays: near enough to share a frame out, never used for a size.
static func bytes_of(arrays: Array) -> int:
	if arrays.size() < Mesh.ARRAY_MAX:
		return 0
	var points: Variant = arrays[Mesh.ARRAY_VERTEX]
	if not points is PackedVector3Array:
		return 0
	var n := (points as PackedVector3Array).size()
	var stride := 12
	if arrays[Mesh.ARRAY_NORMAL] is PackedVector3Array: stride += 4
	if arrays[Mesh.ARRAY_TANGENT] is PackedFloat32Array: stride += 4
	if arrays[Mesh.ARRAY_COLOR] is PackedColorArray: stride += 4
	if arrays[Mesh.ARRAY_TEX_UV] is PackedVector2Array: stride += 8
	if arrays[Mesh.ARRAY_TEX_UV2] is PackedVector2Array: stride += 8
	var total := n * stride
	for slot: int in [Mesh.ARRAY_CUSTOM0, Mesh.ARRAY_CUSTOM1, Mesh.ARRAY_CUSTOM2, Mesh.ARRAY_CUSTOM3]:
		var custom: Variant = arrays[slot]
		if custom is PackedFloat32Array:
			total += (custom as PackedFloat32Array).size() * 4
		elif custom is PackedByteArray:
			total += (custom as PackedByteArray).size()
	var index: Variant = arrays[Mesh.ARRAY_INDEX]
	if index is PackedInt32Array:
		total += (index as PackedInt32Array).size() * 4
	return total


# What passed since the last call (surfaces, bytes, how many waited and for how long in all, how many a limit forced
# through), and what waits now.
static func take_counts() -> Dictionary:
	_lock.lock()
	var out := {"surfaces": _surfaces, "bytes": _bytes, "waits": _waits, "waited_us": _waited_us, "forced": _forced,
		"waiting": _waiting, "dying": _dying}
	_surfaces = 0
	_bytes = 0
	_waits = 0
	_waited_us = 0
	_forced = 0
	_lock.unlock()
	return out
