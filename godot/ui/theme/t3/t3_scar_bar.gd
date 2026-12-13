extends Control
## Tier 3 kit: a segmented hull or shield bar with scar lag (issue 3808, R578 check 1 "Respond"). Build it with
## T3Kit.scar_bar(); call set_value(v). The fill drops at once; the lost cells stay lit as a scar for SCAR_HOLD, then
## drop in SCAR_DROP. Under Reduce Motion the scar never shows. Cells sit in an engraved groove (the kit's bevel grammar).

const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")

var k := 1.0
var meaning: StringName = &"hull"
var value := 1.0      # what the bar shows now
var scar := 1.0       # the top of the scar (>= value while it lags)
var cells := 10
const SHIELD_SCAR_VALUE := 0.42   # the lost shield's brightness against the live Glacier
const SHIELD_SCAR_SAT := 0.6
var _tween: Tween = null


var _kit_script = null


func _kit():
	if _kit_script == null:
		_kit_script = load("res://ui/theme/t3_kit.gd")
	return _kit_script


func setup(k_: float, meaning_: StringName, value_: float, cells_: int, h: float) -> void:
	k = maxf(0.1, k_)   # never zero: the tick and segment loops step by k
	meaning = meaning_
	value = clampf(value_, 0.0, 1.0)
	scar = value
	cells = maxi(1, cells_)
	custom_minimum_size = Vector2(0, maxi(4, roundi(h * k)))
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func fill_colour() -> Color:
	var K = _kit()
	if meaning == &"shield":
		return K.colour(&"shield")
	return K.colour(&"danger") if value <= 0.3 else K.colour(&"hull")


func scar_colour() -> Color:
	var K = _kit()
	# hull scars burn danger red. A shield scar is a dimmed, desaturated Glacier (about 40% of its value), so the shield
	# you still have always reads brighter than the shield you lost; a thin pale cap marks where it stood (RULEBOOK 9.5).
	if meaning != &"shield":
		return K.colour(&"danger")
	var g: Color = K.colour(&"shield")
	return Color.from_hsv(g.h, g.s * SHIELD_SCAR_SAT, g.v * SHIELD_SCAR_VALUE)


func cap_colour() -> Color:
	return _kit().colour(&"shield").lightened(0.35)


func set_value(v: float, rm = null) -> Tween:
	var K = _kit()
	v = clampf(v, 0.0, 1.0)
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null
	var prev := maxf(value, scar)
	value = v
	if v >= prev or K.reduce_motion_for(self, rm) or not is_inside_tree():
		scar = v
		set_meta("t3_scar", false)
		queue_redraw()
		return null
	scar = prev
	set_meta("t3_scar", true)
	queue_redraw()
	_tween = create_tween()
	_tween.tween_interval(K.SCAR_HOLD)
	_tween.tween_method(func(s: float) -> void:
		scar = s
		queue_redraw(), prev, v, K.SCAR_DROP).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_tween.tween_callback(func() -> void:
		scar = value
		set_meta("t3_scar", false)
		queue_redraw())
	return _tween


func _draw() -> void:
	var K = _kit()
	var r := Rect2(Vector2.ZERO, size)
	var one := float(maxi(1, roundi(k)))
	# engraved groove: dark bed, lit lower lip, shadowed upper lip
	draw_rect(r, K.colour(&"groove"))
	draw_rect(Rect2(0, r.size.y - one, r.size.x, one), Color(K.colour(&"edge_lit"), 0.35))
	draw_rect(Rect2(0, 0, r.size.x, one), Color(0, 0, 0, 0.6))
	var inner := r.grow(-one * 2.0)
	if inner.size.x <= 0.0 or inner.size.y <= 0.0:
		return
	var gap := maxf(1.0, roundf(2.0 * k))
	var cw := (inner.size.x - gap * (cells - 1)) / cells
	var fc := fill_colour()
	var sc := scar_colour()
	for i in cells:
		var x0 := inner.position.x + i * (cw + gap)
		var cell := Rect2(x0, inner.position.y, cw, inner.size.y)
		var a := float(i) / cells
		var b := float(i + 1) / cells
		draw_rect(cell, K.colour(&"track"))
		var f := clampf((value - a) / (b - a), 0.0, 1.0)
		if f > 0.0:
			var fr := Rect2(cell.position, Vector2(cell.size.x * f, cell.size.y))
			draw_rect(fr, fc)
			draw_rect(Rect2(fr.position, Vector2(fr.size.x, one)), Color(1, 1, 1, 0.22))   # lit top edge: a raised cell
		var s0 := clampf((value - a) / (b - a), 0.0, 1.0)
		var s1 := clampf((scar - a) / (b - a), 0.0, 1.0)
		if s1 > s0:
			draw_rect(Rect2(cell.position.x + cell.size.x * s0, cell.position.y, cell.size.x * (s1 - s0), cell.size.y), sc)
	# the shield scar's pale cap: one hairline where the shield stood
	if meaning == &"shield" and scar > value + 0.001:
		var xs := inner.position.x + inner.size.x * scar
		draw_rect(Rect2(xs - one, inner.position.y, one, inner.size.y), cap_colour())
