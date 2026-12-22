extends RefCounted
## Issue 4313: how many bytes of new mesh the worker lanes may hand the renderer in one frame of a live fight.
##
## A worker's add_surface_from_arrays packs its buffers on the worker, but the upload itself is only queued there: the main
## thread runs it inside its next RenderingServer call. Two rebuilt hulls landing in one frame therefore stopped whichever
## effects span made that call for 15 to 60 ms (pools, lights, smoke, ships or weap_death, a different one every run).
## enter() lets a worker queue its next surface once this frame has room. It never runs on the main thread, never changes
## a mesh, and never holds a worker that nobody will let go:
##   closed    no live fight is stepping (load cover, capture, headless, a parked or released battle): no wait at all
##   stopped   the job was cancelled (quit, retire, a new cut): returns at once, and the caller drops its work as before
##   stale     no step for STALE_US (a paused tree, a stalled main thread): returns
##   MAX_WAIT  one surface never waits longer than this
## A dying hull's surfaces go before every other waiting one. Workers call this, so it keeps to typed operators (issue 3499).

const FRAME_BYTES := 4 << 20
const POLL_US := 500
const STALE_US := 400_000
const MAX_WAIT_US := 400_000
const MAX_DEBT := 3   # frames of share one overdraft can cost the surfaces behind it

static var frame_bytes := FRAME_BYTES   # the checks lower it
static var _lock := Mutex.new()
static var _owner := 0      # the instance id of the fx whose steps refill the frame, 0 when closed
static var _left := 0
static var _stamp := 0
static var _dying := 0      # dying hulls' surfaces waiting now
static var _surfaces := 0
static var _bytes := 0
static var _waits := 0
static var _waited_us := 0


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


# Wait for this frame's room, then take it. Returns the microseconds waited.
static func enter(bytes: int, stopped: Callable, dying := false) -> int:
	if Thread.is_main_thread():
		return 0
	var from := Time.get_ticks_usec()
	var waiting := false
	while true:
		var halt: bool = stopped.is_valid() and stopped.call()
		_lock.lock()
		var t := Time.get_ticks_usec()
		var free := _owner == 0 or t - _stamp > STALE_US or t - from > MAX_WAIT_US
		if halt or free or (_left > 0 and (dying or _dying == 0)):
			if waiting and dying:
				_dying -= 1
			if not halt:
				_left = maxi(_left - bytes, -MAX_DEBT * frame_bytes)
				_surfaces += 1
				_bytes += bytes
			if waiting:
				_waits += 1
				_waited_us += t - from
			_lock.unlock()
			return t - from
		if not waiting:
			waiting = true
			if dying:
				_dying += 1
		_lock.unlock()
		OS.delay_usec(POLL_US)
	return 0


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


# What passed since the last call: surfaces, bytes, how many waited and for how long in all.
static func take_counts() -> Dictionary:
	_lock.lock()
	var out := {"surfaces": _surfaces, "bytes": _bytes, "waits": _waits, "waited_us": _waited_us, "dying": _dying}
	_surfaces = 0
	_bytes = 0
	_waits = 0
	_waited_us = 0
	_lock.unlock()
	return out
