extends Control
## Tier 3 kit: a vertical ladder of calibration ticks for the inner edge of a recess (issue 3891, the Admiral Desk's
## starting fleet well; R578 check 2, restrained Hollow Sun calibration ticks). Engraved like the divider's ticks: a lit
## line with a cut shadow beside it, a short tick every HEX_STEP / 3 and a long one at each end and in the middle,
## with a hairline spine on the edge. Build it with T3Kit.calibration_edge().

var k := 1.0
var side := 1   # 1: the ticks point right (a left edge); -1: they point left (a right edge)
var _kit_script = null


func _kit():
	if _kit_script == null:
		_kit_script = load("res://ui/theme/t3_kit.gd")
	return _kit_script


func setup(k_: float, height: float, side_: int) -> void:
	k = maxf(0.1, k_)
	side = 1 if side_ >= 0 else -1
	custom_minimum_size = Vector2(maxi(6, roundi(9.0 * k)), maxi(12, roundi(height * k)))
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var K = _kit()
	var one: float = float(maxi(1, roundi(K.HAIRLINE * k)))
	var x0 := 0.0 if side > 0 else size.x - one
	var lit: Color = Color(K.colour(&"edge_lit"), 0.55)
	var rest: Color = Color(K.colour(&"edge"), 0.85)
	draw_rect(Rect2(x0, 0, one, size.y), rest)                                  # the spine
	draw_rect(Rect2(x0 + one * side, 0, one, size.y), Color(0, 0, 0, 0.45))    # its cut shadow
	var step: float = maxf(3.0, K.HEX_STEP * k / 3.0)
	var n := int(floor(size.y / step))
	var top := (size.y - float(n) * step) * 0.5
	for i in n + 1:
		var y := roundf(top + float(i) * step)
		var major := i == 0 or i == n or i == n / 2
		var len_ := size.x if major else size.x * 0.45
		var x := x0 if side > 0 else size.x - len_
		draw_rect(Rect2(x, y, len_, one), lit if major else rest)
		draw_rect(Rect2(x, y + one, len_, one), Color(0, 0, 0, 0.4))
