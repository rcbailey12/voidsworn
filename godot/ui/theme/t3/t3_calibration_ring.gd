extends Control
## Tier 3 kit: restrained Hollow Sun calibration ticks (issue 3808, R578 check 2) for targeting, map jumps and loading.
## A dark core with a hairline corona (the Hollow Sun, never a glow blob) inside a ring of TICKS ticks; the six on the
## hex angles are long. progress 0..1 lights ticks ember clockwise from the top; T3Kit.calibrate() steps it.

const TICKS := 36

var k := 1.0
var radius := 40.0
var progress := 0.0


var _kit_script = null


func _kit():
	if _kit_script == null:
		_kit_script = load("res://ui/theme/t3_kit.gd")
	return _kit_script


func setup(k_: float, radius_: float, progress_: float) -> void:
	k = maxf(0.1, k_)   # never zero: the tick and segment loops step by k
	radius = radius_
	progress = clampf(progress_, 0.0, 1.0)
	var d := roundi(radius * 2.0 * k) + 4
	custom_minimum_size = Vector2(d, d)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func set_progress(p: float) -> void:
	progress = clampf(p, 0.0, 1.0)
	queue_redraw()


func lit_ticks() -> int:
	return int(floor(progress * TICKS + 0.0001))


func _draw() -> void:
	var K = _kit()
	var c := size * 0.5
	var r := radius * k
	var one := maxf(1.0, roundf(k))
	# the Hollow Sun: a dark core, a thin warm corona, one hairline ring
	var core := r * 0.30
	draw_circle(c, core + one * 2.0, Color(K.colour(&"act"), 0.22))
	draw_circle(c, core, Color("#050608"))
	draw_arc(c, core + one * 2.0, 0.0, TAU, 64, Color(K.colour(&"act_core"), 0.55), one, true)
	draw_arc(c, r * 0.62, 0.0, TAU, 96, Color(K.colour(&"edge"), 0.6), one, true)
	var n := lit_ticks()
	for i in TICKS:
		var a := deg_to_rad(i * 360.0 / TICKS - 90.0)
		var major := i % (TICKS / 6) == 0
		var r0 := r * (0.72 if major else 0.80)
		var dir := Vector2(cos(a), sin(a))
		var col: Color = K.colour(&"act") if i < n else (K.colour(&"edge_lit") if major else K.colour(&"edge"))
		draw_line(c + dir * r0, c + dir * r, col, one * (2.0 if major else 1.0), true)
