extends RefCounted
# Issue 4313: how many warm meshes enter the scene in the next loading frame. The full warm-up drew one whole frame of the
# battle for every two meshes, 233 frames for a 24-ship fight, so most of its time redrew ships already on screen.
#
# The count starts at the caller's batch and doubles after every quick frame. A slow frame (new pipelines being built)
# puts it back to the caller's batch, so a cold pipeline cache still spreads its work the way issue 1434 asked for.
# Which meshes are drawn, and how long they stay up, never changes.
const MOST := 16
const QUICK_US := 50_000   # a frame this short is quick however fast the others were
const QUICK_OVER_BEST := 1.4   # on a slow scene: quick means close to the shortest frame seen

var size := 1
var _base := 1
var _grow := true
var _best_us := 0
var _in_batch := 0
var _frame_us := 0


# grow false keeps the caller's batch for the whole warm-up.
func _init(batch: int, grow := true) -> void:
	_base = maxi(batch, 1)
	size = _base
	_grow = grow
	_frame_us = Time.get_ticks_usec()


# One mesh went in. True when this frame has its share and should be drawn.
func added() -> bool:
	_in_batch += 1
	return _in_batch >= size


# The frame was drawn.
func drawn() -> void:
	var now := Time.get_ticks_usec()
	note(now - _frame_us)
	_frame_us = now


func note(us: int) -> void:
	_in_batch = 0
	if not _grow:
		return
	_best_us = us if _best_us == 0 else mini(_best_us, us)
	if us <= maxi(QUICK_US, int(_best_us * QUICK_OVER_BEST)):
		size = mini(size * 2, maxi(MOST, _base))
	else:
		size = _base
