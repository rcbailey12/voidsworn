extends Control
## Tier 3 kit: a tick divider (issue 3808, R578 check 2). An engraved groove (dark cut over a lit lip, the kit's bevel)
## with ticks every HEX_STEP and a major tick every third, echoing the board's hex spacing. Utility dividers are the
## groove alone with no ticks: familiar and quiet. A fine divider (ST-4 headings, issue 3892) cuts six short ticks into
## every hex step, the sixth lit, like a machined scale.

var k := 1.0
var style: StringName = &"identity"
var fine := false


var _kit_script = null


func _kit():
	if _kit_script == null:
		_kit_script = load("res://ui/theme/t3_kit.gd")
	return _kit_script


func setup(k_: float, style_: StringName, fine_ := false) -> void:
	k = maxf(0.1, k_)   # never zero: the tick and segment loops step by k
	style = style_
	fine = fine_
	custom_minimum_size = Vector2(0, maxi(3, roundi((10.0 if style == &"identity" else (8.0 if fine else 3.0)) * k)))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var K = _kit()
	var one: float = float(maxi(1, roundi(K.HAIRLINE * k)))
	var y := roundf(size.y * 0.5) - one
	draw_rect(Rect2(0, y, size.x, one), Color(0, 0, 0, 0.75))
	draw_rect(Rect2(0, y + one, size.x, one), Color(K.colour(&"edge"), 0.9))
	if fine:
		_draw_fine(K, one, y)
		return
	if style != &"identity":
		return
	var step: float = K.HEX_STEP * k
	var minor := roundf(2.0 * k)
	var major := roundf(4.0 * k)
	var i := 0
	var x := step
	while x < size.x - step * 0.5:
		var h := major if i % 3 == 2 else minor
		var col: Color = (K.colour(&"edge_lit") if i % 3 == 2 else K.colour(&"edge"))
		draw_rect(Rect2(roundf(x), y - h, one, h), Color(col, 0.85))
		draw_rect(Rect2(roundf(x) + one, y - h, one, h), Color(0, 0, 0, 0.5))   # shadow side: the tick is cut in
		i += 1
		x += step


func _draw_fine(K, one: float, y: float) -> void:
	var step: float = K.HEX_STEP * k / 6.0
	var minor := maxf(2.0, roundf(3.0 * k))
	var major := maxf(3.0, roundf(4.0 * k))
	var i := 1
	var x := step
	while x < size.x - step * 0.5:
		var lit := i % 6 == 0
		var h := major if lit else minor
		draw_rect(Rect2(roundf(x), y - h, one, h), Color(K.colour(&"edge_lit") if lit else K.colour(&"edge"), 0.8 if lit else 0.7))
		draw_rect(Rect2(roundf(x) + one, y - h, one, h), Color(0, 0, 0, 0.45))   # shadow side: the tick is cut in
		i += 1
		x += step
