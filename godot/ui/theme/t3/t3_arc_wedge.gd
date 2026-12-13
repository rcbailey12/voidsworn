extends Control
## Tier 3 kit: an engraved arc wedge (issue 3808, R578 check 2): an annular sector on 60-degree hex steps for firing
## arcs, sectors and facings. Depth is real: a radial shade from the dark inner wall to the lit outer lip, a hairline on
## both rims and cut end caps. lit = the picked or active arc: an ember outer rim and a warmer face.

const SEGS_PER_60 := 12

var k := 1.0
var radius := 60.0
var from_deg := 0.0
var to_deg := 60.0
var lit := false
var depth := 18.0


var _kit_script = null


func _kit():
	if _kit_script == null:
		_kit_script = load("res://ui/theme/t3_kit.gd")
	return _kit_script


func setup(k_: float, radius_: float, a0: float, a1: float, lit_: bool, depth_: float, snap: bool) -> void:
	k = maxf(0.1, k_)   # never zero: the tick and segment loops step by k
	radius = radius_
	from_deg = snappedf(a0, 60.0) if snap else a0
	to_deg = snappedf(a1, 60.0) if snap else a1
	if is_equal_approx(from_deg, to_deg):
		to_deg = from_deg + 60.0
	lit = lit_
	depth = depth_
	var d := roundi(radius * 2.0 * k) + 4
	custom_minimum_size = Vector2(d, d)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _pt(c: Vector2, r: float, deg: float) -> Vector2:
	var a := deg_to_rad(deg - 90.0)
	return c + Vector2(cos(a), sin(a)) * r


func _draw() -> void:
	var K = _kit()
	var c := size * 0.5
	var ro := radius * k
	var ri := maxf(1.0, (radius - depth) * k)
	var segs := maxi(2, int(ceil(absf(to_deg - from_deg) / 60.0 * SEGS_PER_60)))
	var face_in: Color = K.colour(&"groove")
	var face_out: Color = UiF2_face(K)
	if lit:
		face_out = face_out.lerp(K.colour(&"act"), 0.28)
	for i in segs:
		var a0 := lerpf(from_deg, to_deg, float(i) / segs)
		var a1 := lerpf(from_deg, to_deg, float(i + 1) / segs)
		var pts := PackedVector2Array([_pt(c, ri, a0), _pt(c, ro, a0), _pt(c, ro, a1), _pt(c, ri, a1)])
		draw_polygon(pts, PackedColorArray([face_in, face_out, face_out, face_in]))
	var one := maxf(1.0, roundf(k))
	var outer := PackedVector2Array()
	var inner := PackedVector2Array()
	for i in segs + 1:
		var a := lerpf(from_deg, to_deg, float(i) / segs)
		outer.append(_pt(c, ro - one * 0.5, a))
		inner.append(_pt(c, ri + one * 0.5, a))
	draw_polyline(outer, K.colour(&"act") if lit else Color(K.colour(&"edge_lit"), 0.7), one * (2.0 if lit else 1.0), true)
	draw_polyline(inner, Color(0, 0, 0, 0.8), one, true)
	for a in [from_deg, to_deg]:
		draw_line(_pt(c, ri, a), _pt(c, ro, a), Color(K.colour(&"edge"), 0.95), one, true)


func UiF2_face(K) -> Color:
	return K.colour(&"face").lightened(0.10)
