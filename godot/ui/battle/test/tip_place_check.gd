extends SceneTree
## Issue 3763 (Neon's look at d7110691, RULEBOOK 9.4): the enemy hover tip must not cover the Terrain key or a ship
## plate. The exact Battle 1 round 1 layout at 2560x1377, UI scale 1.275, hovering the top-right enemy
## "Hullbreaker recovery tender": the tip landed at (1944,285 469x222), 61x12 px over the Terrain key.

const Hud := preload("res://ui/battle/hud.gd")
const Ledger := preload("res://ui/battle/ledger.gd")
const Guard := preload("res://tools/ci/check_guard.gd")

const K := 1.275
var failures := 0


func _init() -> void:
	Guard.arm(self, "tip_place_check")
	_run.call_deferred()


func s(v: float) -> float:
	return float(int(round(v * K)))


func _check(ok: bool, message: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + message)
	if not ok:
		failures += 1


func _cover(r: Rect2, avoid: Array) -> float:
	var total := 0.0
	for cr: Rect2 in avoid:
		total += r.intersection(cr).get_area()
	return total


func _run() -> void:
	var vs := Vector2(2560, 1377)
	var size := Vector2(469, 222)
	var col := Vector2(s(Hud.M), maxf(s(Hud.M) + s(200), vs.x - s(Hud.M)))
	var gap := s(8)
	var t := s(8)
	var low := vs.y - s(Ledger.SHELF_H) - size.y - gap
	var legend := Rect2(2352, 191, 142, 106)
	var plate := Rect2(2105, 517, 455, 140)   # the tender's nameplate (y 517..657)
	# the HUD's own blockers at 2560x1377 (a bare hud.gd measured headless: the two top corners and the unacted set;
	# the shelf is the sheet, which _place_tip drops) and the three small squadron chips Neon's crop shows around the
	# tender's plate (read off look_3755_ui_r1_crop_1.png to about 5 px; with them main's code put the tip at
	# (1944,285), 732 px^2 over the key, exactly as Neon measured)
	var avoid: Array = [legend, plate, Rect2(51, 41, 77, 76), Rect2(2453, 41, 56, 46), Rect2(1820, 894, 689, 152),
		Rect2(2352, 515, 63, 28), Rect2(2160, 652, 62, 30), Rect2(2500, 663, 56, 28)]
	# the cursor that put main's tip at x 1944 (1944 = cursor x - 469 - 23)
	var at := Vector2(2436, 470)
	var q: Vector2 = Hud.tip_spot(at, size, col, t, low, gap, s(18), avoid)
	var r := Rect2(q, size)
	print("tip at (%d,%d %dx%d); Terrain key %s; plate %s" % [q.x, q.y, size.x, size.y, legend, plate])
	_check(r.intersection(legend).get_area() <= 0.0, "the tip does not cover the Terrain key (%.0f px^2)"
		% r.intersection(legend).get_area())
	_check(r.intersection(plate).get_area() <= 0.0, "the tip does not cover the tender's plate (%.0f px^2)"
		% r.intersection(plate).get_area())
	_check(_cover(r, avoid) <= 0.0, "the tip covers no blocker at all (%.0f px^2 over %d blockers)"
		% [_cover(r, avoid), avoid.size()])
	_check(q.x >= col.x and q.x + size.x <= col.y and q.y >= t and q.y <= maxf(t, low),
		"the tip stays inside the middle column and above the shelf")
	_check(absf(q.x - 1873.0) <= 2.0, "the tip steps left of the Terrain key, about x 1873 (got %d)" % q.x)
	# open board: nothing near, so the tip stays at the cursor offset as before
	var at2 := Vector2(900, 400)
	var q2: Vector2 = Hud.tip_spot(at2, size, col, t, low, gap, s(18), avoid)
	_check(q2 == (at2 + Vector2(s(18), s(18))).round(), "on an open board the tip keeps its spot beside the cursor")
	# mirror: a blocker right of a left-side tip, still clear
	var at3 := Vector2(300, 470)
	var block3 := Rect2(at3.x + s(18) + 400, 400, 200, 120)
	var plate3 := Rect2(0, 517, 500, 140)
	var q3: Vector2 = Hud.tip_spot(at3, size, col, t, low, gap, s(18), [block3, plate3])
	_check(_cover(Rect2(q3, size), [block3, plate3]) <= 0.0,
		"a left-side tip with a blocker on its right finds a clear spot")
	print("tip_place_check: %d failed" % failures)
	quit(1 if failures > 0 else 0)
