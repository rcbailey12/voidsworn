extends Control
## A draw-only ship readout. At rest it shows a team glyph and pips, with no text.

const GS = preload("res://ui/theme/glass_shell.gd")
const PANEL := Color(0.064, 0.042, 0.032, 0.96)
const LOW := Color("#ffab75")
const LOST := Color("#ffb4a3")
const LOST_TRACK := Color("#74382f")
const GAP := 4.0
const PIP_COUNT := 4
const MARKER_INK := Color("#161411")
const PIP_TRACK := Color("#655e54")

var anchor := Vector2.ZERO
var avoid := Rect2()   # issue 3102: the ship's own hull on screen, kept clear by a full plate
var wanted := false
var priority := 0
var full := false
var state := {}
var _k := 1.0
var _zoom := 1.0
var _cell_widths := PackedFloat32Array()
var _medium: Font = GS.sheet_medium()
var _num: Font = GS.num()


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


func present(data: Dictionary, show_full: bool, distance: float, ui_scale: float) -> void:
	var zoom := lerpf(0.7, 1.0, clampf((distance - 26.0) / 74.0, 0.0, 1.0)) if show_full else 1.0
	if state == data and full == show_full and _zoom == zoom and _k == ui_scale:
		return
	state = data
	full = show_full
	_zoom = zoom
	_k = ui_scale
	if not full:
		var flags := int(state["disabled"]) + int(state["crippled"]) + int(state["spent"])
		var has_odds := int(state.get("odds", -1)) >= 0
		var mh := maxf(_px(19), _row_h(_num, 17) + _px(2)) if has_odds else _px(19)
		size = Vector2(ceilf(_px(50.0 + 12.0 * flags) + _odds_w()), ceilf(mh))
		queue_redraw()
		return
	var parts: Array[Dictionary] = _ordered(state["sections"])
	_cell_widths.clear()
	var w := _px(352)
	if not parts.is_empty():
		for part in parts:
			var cell_w := ceilf(_medium.get_string_size(part["cell"], HORIZONTAL_ALIGNMENT_LEFT, -1, _fs(17)).x) + _px(5)
			_cell_widths.append(cell_w)
		w = maxf(w, _cell_widths[0] + _cell_widths[1] + _cell_widths[2] + _px(12 + GAP * 2))
	var h := _row_h(_medium, 19) + _px(6 + 4 + 5 + 6 + 5)
	if not parts.is_empty():
		h += _row_h(_medium, 17)
	# Issue 3999 (R177, from Arm B): no loss sentences under the plate. Each cell names its outage ("LANCE +1 OFF",
	# "DRIVE HIT"); the sentence with every disabled system is on the pinned card's section tip and the deck's loss tip.
	size = Vector2(ceilf(w), ceilf(h))
	queue_redraw()


# Issue 4030 R2: the plate's cells run the way the ship's card draws its hull. Your ships face right on the deck card
# (ENG | MID | PROW), so their plates read the same; an enemy's card faces left, so its plate stays PROW | MID | ENG.
func _ordered(parts: Array[Dictionary]) -> Array[Dictionary]:
	if not bool(state.get("friend", false)) or parts.size() != 3:
		return parts
	var out: Array[Dictionary] = [parts[2], parts[1], parts[0]]
	return out


func _px(value: float) -> float:
	return value * _k * _zoom


func _fs(value: float) -> int:
	return maxi(1, roundi(maxf(17.0, value * _zoom) * _k))


func _row_h(font: Font, nominal: int) -> float:
	return ceilf(font.get_height(_fs(nominal)))


func _draw() -> void:
	if state.is_empty():
		return
	if not full:
		_draw_marker()
		return
	var bounds := Rect2(Vector2.ZERO, size)
	var is_up: bool = state["up"]
	var edge := GS.MAP_EMBER if is_up else (GS.TEXT3 if state["friend"] else GS.TEXT2)
	draw_rect(bounds, PANEL)
	draw_rect(Rect2(0, 0, maxf(1.0, _px(2)), size.y), Color(edge, 1.0 if is_up else 0.60))
	draw_rect(bounds, Color(edge, 0.32), false, 1.0)
	var x := _px(6)
	var w := size.x - 2.0 * x
	var y := _px(2)
	var name_w := w
	var cap: float = state["shield_max"]
	if cap > 0.0:
		var count := "%d / %d" % [roundi(float(state["shield"])), roundi(cap)]
		var cw := _num.get_string_size(count, HORIZONTAL_ALIGNMENT_LEFT, -1, _fs(17)).x
		if cw + _px(50) < w:
			name_w -= cw + _px(8)
			_word(count, _num, 17, Vector2(x + w - cw, y), cw + 1, GS.GLACIER)
	var name_color := GS.MAP_EMBER if is_up else (GS.NEM if state["nemesis"] else GS.TEXT)
	_word(state["name"], _medium, 19, Vector2(x, y), name_w, name_color)
	y += _row_h(_medium, 19) + _px(2)
	var shield := Rect2(x, y, w, _px(4))
	_bar(shield, float(state["shield"]) / maxf(1.0, cap), GS.GLACIER, GS.SHIELD_TRACK)
	if state["disabled"] or state["generator_lost"]:
		_hatch(shield, GS.GLACIER)
	y += _px(8)
	var parts: Array[Dictionary] = _ordered(state["sections"])
	if parts.is_empty():
		var f: float = state["hull_fraction"]
		_bar(Rect2(x, y, w, _px(6)), f, _hull_bar_color(f), GS.BAR_TRACK)
	else:
		var step_gap := _px(GAP)
		var remaining := w - 2.0 * step_gap
		for cw in _cell_widths:
			remaining -= cw
		var bx := x
		for i in parts.size():
			var part := parts[i]
			var cw := remaining / 3.0 + (_cell_widths[i] if not _cell_widths.is_empty() else 0.0)
			var bar := Rect2(bx, y, cw, _px(6))
			var fraction: float = part["fraction"]
			if part["lost"]:
				draw_rect(bar, LOST_TRACK, false, 1.0)
			else:
				_bar(bar, fraction, _hull_bar_color(fraction), GS.BAR_TRACK)
			var col := LOST if part["lost"] else (LOW if fraction < 1.0 else GS.TEXT2)
			_word(part["cell"], _medium, 17, Vector2(bx, y + _px(7)), cw, col)
			bx += cw + step_gap


func _draw_marker() -> void:
	var bounds := Rect2(Vector2.ZERO, size)
	draw_rect(bounds, MARKER_INK)
	draw_rect(bounds, GS.SHEET_HAIR, false, 1.0)
	var dy := (size.y - _px(19.0)) * 0.5
	var team := Vector2(8, 9.5) * _k + Vector2(0, dy)
	if state["friend"]:
		draw_circle(team, _px(3.5), GS.FRIEND, true, -1.0, true)
	else:
		var a := Vector2(_px(4), 0)
		draw_colored_polygon(PackedVector2Array([team + a, team + a.orthogonal(), team - a, team - a.orthogonal()]), GS.FOE)
	var hull: float = state["hull_fraction"]
	_pips(5.0, hull, _hull_bar_color(hull), dy)
	var cap: float = state["shield_max"]
	_pips(11.0, float(state["shield"]) / cap if cap > 0.0 else 0.0, GS.GLACIER, dy)
	# Shape, not just colour: offline bolt, crippled cross and spent check. They can all show together.
	var x := 50.0
	if state["disabled"]:
		_mark_glyph(x, [Vector2(5, 4), Vector2(1, 10), Vector2(6, 10), Vector2(2, 15)], GS.TEXT, dy)
		x += 12.0
	if state["crippled"]:
		_mark_glyph(x, [Vector2(1, 6), Vector2(8, 13)], LOST, dy)
		_mark_glyph(x, [Vector2(8, 6), Vector2(1, 13)], LOST, dy)
		x += 12.0
	if state["spent"]:
		_mark_glyph(x, [Vector2(1, 9), Vector2(4, 12), Vector2(9, 6)], GS.TEXT2, dy)
		x += 12.0
	# Issue 3111 run 2 (R560, Ryan: "a way to make that clear in the arcs/UI hit percentages"): while you plan, an enemy your
	# ready guns can hit carries the best gun's chance on its marker; the hover breaks it down.
	if int(state.get("odds", -1)) >= 0:
		var oy := roundf((size.y - _row_h(_num, 17)) * 0.5)
		_word("%d%%" % int(state["odds"]), _num, 17, Vector2(_px(x + 2.0), oy), _odds_w(), GS.MAP_EMBER)


func _odds_w() -> float:
	if int(state.get("odds", -1)) < 0: return 0.0
	return ceilf(_num.get_string_size("%d%%" % int(state["odds"]), HORIZONTAL_ALIGNMENT_LEFT, -1, _fs(17)).x) + _px(6)


func _pips(y: float, fraction: float, col: Color, dy := 0.0) -> void:
	for i in PIP_COUNT:
		var p := Rect2(Vector2(16 + 8 * i, y) * _k + Vector2(0, dy), Vector2(6, 3) * _k)
		_bar(p, clampf(fraction * PIP_COUNT - i, 0.0, 1.0), col, PIP_TRACK)


func _mark_glyph(x: float, vertices: Array[Vector2], col: Color, dy := 0.0) -> void:
	var line := PackedVector2Array()
	for v in vertices:
		line.append((Vector2(x, 0) + v) * _k + Vector2(0, dy))
	draw_polyline(line, col, maxf(1.0, _px(1.5)), true)


func _hull_bar_color(fraction: float) -> Color:
	return GS.HULL_LOW if fraction < 0.35 else GS.TEXT


func _word(value: String, font: Font, nominal: int, at: Vector2, width: float, col: Color) -> void:
	var fs := _fs(nominal)
	draw_string(font, at + Vector2(0, font.get_ascent(fs)), value, HORIZONTAL_ALIGNMENT_LEFT, width, fs, col)


func _bar(r: Rect2, fraction: float, col: Color, track: Color) -> void:
	draw_rect(r, track)
	if fraction > 0.0:
		draw_rect(Rect2(r.position, Vector2(r.size.x * minf(1.0, fraction), r.size.y)), col)


func _hatch(r: Rect2, col: Color) -> void:
	var x := r.position.x
	while x + r.size.y <= r.end.x:
		draw_line(Vector2(x, r.end.y), Vector2(x + r.size.y, r.position.y), Color(col, 0.65), 1.0)
		x += maxf(3.0, _px(5))
