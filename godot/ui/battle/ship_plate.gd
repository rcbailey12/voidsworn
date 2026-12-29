extends Control
## A draw-only ship readout. At rest it shows a team glyph and pips, with no text.

const GS = preload("res://ui/theme/glass_shell.gd")
const PANEL := Color(0.063, 0.078, 0.098, 0.96)   # issue 4302: the console's gunmetal, as the deck's wells
const LOW := Color("#ffab75")
const LOST := Color("#ffb4a3")
const LOST_TRACK := Color("#74382f")
const GAP := 4.0
const PIP_COUNT := 4
const MARKER_INK := Color("#11151b")
const PIP_TRACK := Color("#59616c")
# Issue 4302: an enemy that mends or rises again is a warning, so its tag is amber; your own ships keep repair green.
const REGEN_COL := Color("#ffb380")
const REASSEMBLE_COL := REGEN_COL
const FRIEND_REGEN_COL := Color("#a8f5b8")
const FRIEND_REASSEMBLE_COL := Color("#ddc4ff")
const ACID_COL := Color("#b9f27c")
const FIRE_COL := Color("#ff7c52")

var anchor := Vector2.ZERO
var avoid := Rect2()   # issue 3102: the ship's own hull on screen, kept clear by its plate (compact too since issue 4054 A8)
var wanted := false
var priority := 0
var full := false
var state := {}
var _k := 1.0
var _zoom := 1.0
var _cell_widths := PackedFloat32Array()
var _medium: Font = GS.sheet_medium()
var _num: Font = GS.num()
# Last anchor, hull keep-out, and size actually placed by ship_plate_layer.gd (dirty-skip reference).
var _placed_anchor := Vector2(INF, INF)
var _placed_avoid := Rect2()
var _placed_size := Vector2(-1.0, -1.0)
# Issue 4312: the seat that packing gave this plate, the screen it searched for it, and its place in the order (hud.gd PlatePack).
var _placed_seated := false
var _placed_rect := Rect2()
var _placed_reach := Rect2()
var _placed_id := ""
var _placed_row := 0
var _placed_priority := 0
var _placed_turn := -1
# Live presentation cache for allocation-free per-frame updates from battle.gd (avoids state == data alias trap).
var redraw_count := 0
var _live_init := false
var _base_ref: Dictionary = {}
var _base_sections: Array = []
var _base_sections_sig := 0
var _base_sections_sig_valid := false
var _base_gen_lost := false
var _base_shield_max := -1.0
var _base_hull_regen := 0
var _base_reassembly := false
var _up := false
var _disabled := false
var _crippled := false
var _spent := false
var _shield := -1.0
var _hull_fraction := -1.0
var _odds := -2


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	visible = false


static func _sections_sig(sections: Array) -> int:
	var h := ((2166136261 ^ sections.size()) * 16777619) & 0xFFFFFFFF
	for i in sections.size():
		var part_v: Variant = sections[i]
		if not (part_v is Dictionary):
			h = ((h ^ (hash(part_v) & 0xFFFFFFFF)) * 16777619) & 0xFFFFFFFF
			continue
		var part: Dictionary = part_v
		h = ((h ^ (hash(float(part.get("fraction", 0.0))) & 0xFFFFFFFF)) * 16777619) & 0xFFFFFFFF
		var flags := (1 if bool(part.get("lost", false)) else 0) \
			| (2 if bool(part.get("broken", false)) else 0) \
			| (4 if bool(part.get("disabled", false)) else 0)
		h = ((h ^ flags) * 16777619) & 0xFFFFFFFF
		var cell_v: Variant = part.get("cell", "")
		var cell_h := ((cell_v as String).hash() if cell_v is String else hash(cell_v)) & 0xFFFFFFFF
		h = ((h ^ cell_h) * 16777619) & 0xFFFFFFFF
		h = ((h ^ (hash(float(part.get("hp", -1.0))) & 0xFFFFFFFF)) * 16777619) & 0xFFFFFFFF
		h = ((h ^ (hash(float(part.get("max", -1.0))) & 0xFFFFFFFF)) * 16777619) & 0xFFFFFFFF
		h = ((h ^ (hash(float(part.get("max_hp", -1.0))) & 0xFFFFFFFF)) * 16777619) & 0xFFFFFFFF
		h = ((h ^ (hash(float(part.get("armor", -1.0))) & 0xFFFFFFFF)) * 16777619) & 0xFFFFFFFF
	return h


func present(data: Dictionary, show_full: bool, distance: float, ui_scale: float) -> void:
	var zoom := lerpf(0.7, 1.0, clampf((distance - 26.0) / 74.0, 0.0, 1.0)) if show_full else 1.0
	if not _live_init and full == show_full and _zoom == zoom and _k == ui_scale and state == data:
		if not show_full:
			return
		var sec_v: Variant = data.get("sections")
		var sec_sig := _sections_sig(sec_v as Array) if sec_v is Array else 0
		if _base_sections_sig_valid and _base_sections_sig == sec_sig:
			return
		_base_sections_sig = sec_sig
		_base_sections_sig_valid = true
		state = data.duplicate()
		_apply_layout(show_full, zoom, ui_scale)
		return
	_live_init = false
	if show_full:
		var sec_v2: Variant = data.get("sections")
		_base_sections_sig = _sections_sig(sec_v2 as Array) if sec_v2 is Array else 0
		_base_sections_sig_valid = true
	else:
		_base_sections_sig_valid = false
	# Shallow copy keeps typed Array[Dictionary] sections intact while preventing in-place caller mutations from
	# aliasing state and silently passing state == data on subsequent frames.
	state = data.duplicate()
	_apply_layout(show_full, zoom, ui_scale)


# Allocation-free hot-path presenter for battle._ship_plates(): compares scalar, reference, and (for full plates
# only, since compact pip markers never render sections) section signature fields directly, mutating the plate's
# own state dictionary in place only when a displayed value actually changes.
func present_live(base: Dictionary, up: bool, disabled: bool, crippled: bool, spent: bool,
		shield: float, hull_fraction: float, odds: int, show_full: bool, distance: float, ui_scale: float) -> void:
	var zoom := lerpf(0.7, 1.0, clampf((distance - 26.0) / 74.0, 0.0, 1.0)) if show_full else 1.0
	var sections: Array = base["sections"]
	var gen_lost := bool(base["generator_lost"])
	var shield_max := float(base["shield_max"])
	var hull_regen := int(base.get("hull_regen", 0))
	var reassembly := bool(base.get("reassembly", false))
	if _live_init and is_same(_base_ref, base) and is_same(_base_sections, sections) \
			and state.get("urgent") == base.get("urgent") and state.get("pd") == base.get("pd") and state.get("sync") == base.get("sync") \
			and _base_gen_lost == gen_lost and _base_shield_max == shield_max \
			and _base_hull_regen == hull_regen and _base_reassembly == reassembly \
			and _up == up and _disabled == disabled and _crippled == crippled and _spent == spent \
			and _shield == shield and _hull_fraction == hull_fraction and _odds == odds \
			and full == show_full and _zoom == zoom and _k == ui_scale:
		if not show_full:
			return
		var sec_sig := _sections_sig(sections)
		if _base_sections_sig_valid and _base_sections_sig == sec_sig:
			return
		_base_sections_sig = sec_sig
		_base_sections_sig_valid = true
		_apply_layout(show_full, zoom, ui_scale)
		return
	if not _live_init or not is_same(_base_ref, base):
		state = {
			"name": base["name"],
			"friend": base["friend"],
			"sections": sections,
			"hunter": base["hunter"],
			"shield_max": shield_max,
			"generator_lost": gen_lost,
		}
		if base.has("hull_regen"):
			state["hull_regen"] = hull_regen
		if base.has("reassembly"):
			state["reassembly"] = reassembly
		_base_ref = base
	else:
		state["sections"] = sections
		state["shield_max"] = shield_max
		state["generator_lost"] = gen_lost
		if base.has("hull_regen"):
			state["hull_regen"] = hull_regen
		elif state.has("hull_regen"):
			state.erase("hull_regen")
		if base.has("reassembly"):
			state["reassembly"] = reassembly
		elif state.has("reassembly"):
			state.erase("reassembly")
	# Preserve the distinction between absent status fields and explicit zeroes.
	for key in TACTICAL_FIELDS:
		if base.has(key): state[key] = base[key]
		else: state.erase(key)
	state["up"] = up
	state["disabled"] = disabled
	state["crippled"] = crippled
	state["spent"] = spent
	state["shield"] = shield
	state["hull_fraction"] = hull_fraction
	state["odds"] = odds
	_live_init = true
	_base_sections = sections
	if show_full:
		_base_sections_sig = _sections_sig(sections)
		_base_sections_sig_valid = true
	else:
		_base_sections_sig_valid = false
	_base_gen_lost = gen_lost
	_base_shield_max = shield_max
	_base_hull_regen = hull_regen
	_base_reassembly = reassembly
	_up = up
	_disabled = disabled
	_crippled = crippled
	_spent = spent
	_shield = shield
	_hull_fraction = hull_fraction
	_odds = odds
	_apply_layout(show_full, zoom, ui_scale)


const TACTICAL_FIELDS := ["urgent", "pd", "sync"]
const FOLDED := 1
const ACID := 2
const FIRE := 4
const MARKED := 8
const LETHAL := 16
const FOLDED_GLYPH: Array[Vector2] = [Vector2(1.0, 5.0), Vector2(8.0, 5.0), Vector2(1.0, 14.0), Vector2(8.0, 14.0), Vector2(1.0, 5.0)]
const ACID_GLYPH: Array[Vector2] = [Vector2(4.5, 3.0), Vector2(7.5, 10.0), Vector2(7.0, 13.5), Vector2(4.5, 15.0), Vector2(2.0, 13.5), Vector2(1.5, 10.0), Vector2(4.5, 3.0)]
const FIRE_GLYPH: Array[Vector2] = [Vector2(0.5, 12.0), Vector2(3.0, 3.0), Vector2(5.5, 9.5), Vector2(8.5, 5.5), Vector2(9.0, 12.5), Vector2(6.0, 15.0), Vector2(2.0, 15.0), Vector2(0.5, 12.0)]
const MARKED_GLYPH: Array[Vector2] = [Vector2(0.0, 9.0), Vector2(4.0, 5.0), Vector2(8.0, 9.0), Vector2(4.0, 13.0), Vector2(0.0, 9.0)]


static func urgent_glyph_spec(urgent: int) -> Dictionary:
	if (urgent & FOLDED) != 0 and (urgent & LETHAL) == 0:
		return {"kind": "folded", "points": FOLDED_GLYPH, "color": GS.TEXT}
	if (urgent & ACID) != 0:
		return {"kind": "acid", "points": ACID_GLYPH, "color": ACID_COL}
	if (urgent & FIRE) != 0:
		return {"kind": "fire", "points": FIRE_GLYPH, "color": FIRE_COL}
	if (urgent & FOLDED) != 0:
		return {"kind": "folded", "points": FOLDED_GLYPH, "color": LOST}
	if (urgent & MARKED) != 0:
		return {"kind": "marked", "points": MARKED_GLYPH, "color": LOST}
	return {}


func urgent_tags() -> PackedStringArray:
	var tags := PackedStringArray()
	var status := int(state.get("urgent", 0))
	if status & FOLDED: tags.append("FOLDED")
	var tick := "ACID" if status & ACID else ("FIRE" if status & FIRE else "")
	if tick != "": tags.insert(0 if status & LETHAL else tags.size(), tick)
	if status & MARKED: tags.append("MARKED")
	if state.get("pd", 0) > 0: tags.append("PD %d" % state.pd)
	if state.get("sync", 0) > 0: tags.append("SYNC +%d%%" % state.sync)
	return tags.slice(0, 2)


func _has_regen() -> bool:
	return int(state.get("hull_regen", 0)) > 0 or bool(state.get("reassembly", false))


func _regen_tag() -> String:
	var hr := int(state.get("hull_regen", 0))
	var re := bool(state.get("reassembly", false))
	if hr > 0 and re:
		return "+%d/rd · RISES" % hr
	if hr > 0:
		return "+%d/rd" % hr
	if re:
		return "RISES"
	return ""


func _regen_color() -> Color:
	return _rise_col() if bool(state.get("reassembly", false)) and int(state.get("hull_regen", 0)) <= 0 else _mend_col()


func _mend_col() -> Color:
	return FRIEND_REGEN_COL if bool(state.get("friend", false)) else REGEN_COL


func _rise_col() -> Color:
	return FRIEND_REASSEMBLE_COL if bool(state.get("friend", false)) else REASSEMBLE_COL


# Right-aligned header segments as [text, Color] pairs so shield counts stay glacier cyan,
# hull regeneration takes its side's colour (_mend_col), and Eclipse RISES always shows even with shields.
func _header_segments() -> Array:
	var segs: Array = []
	var cap: float = float(state.get("shield_max", 0.0))
	var hr := int(state.get("hull_regen", 0))
	var re := bool(state.get("reassembly", false))
	if cap > 0.0:
		segs.append(["%d / %d" % [roundi(float(state.get("shield", 0.0))), roundi(cap)], GS.GLACIER])
		if hr > 0:
			segs.append([" · ", GS.TEXT2])
			segs.append(["+%d" % hr, _mend_col()])
		if re:
			segs.append([" · ", GS.TEXT2])
			segs.append(["RISES", _rise_col()])
	else:
		if hr > 0:
			segs.append(["+%d/rd" % hr, _mend_col()])
		if re:
			if hr > 0:
				segs.append([" · ", GS.TEXT2])
			segs.append(["RISES", _rise_col()])
	return segs


func _segments_width(segs: Array) -> float:
	var total := 0.0
	for seg in segs:
		total += _num.get_string_size(str(seg[0]), HORIZONTAL_ALIGNMENT_LEFT, -1, _fs(17)).x
	return total


func _apply_layout(show_full: bool, zoom: float, ui_scale: float) -> void:
	full = show_full
	_zoom = zoom
	_k = ui_scale
	if not full:
		var flags := int(state["disabled"] or state["crippled"] or state["spent"] or _has_regen() or not urgent_tags().is_empty())
		var has_odds := int(state.get("odds", -1)) >= 0
		var mh := maxf(_px(19), _row_h(_num, 17) + _px(2)) if has_odds else _px(19)
		size = Vector2(ceilf(_px(50.0 + 12.0 * flags) + _odds_w()), ceilf(mh))
		redraw_count += 1
		queue_redraw()
		return
	var parts: Array[Dictionary] = state["sections"]
	_cell_widths.clear()
	var w := _px(352)
	var nm := str(state.get("name", ""))
	if nm != "":
		var name_need := ceilf(_medium.get_string_size(nm, HORIZONTAL_ALIGNMENT_LEFT, -1, _fs(19)).x) + _px(16)
		var segs := _header_segments()
		if not segs.is_empty():
			name_need += ceilf(_segments_width(segs)) + _px(12)
		w = maxf(w, minf(_px(460), name_need))
	if not parts.is_empty():
		for part in parts:
			var cell_w := ceilf(_medium.get_string_size(part["cell"], HORIZONTAL_ALIGNMENT_LEFT, -1, _fs(17)).x) + _px(5)
			_cell_widths.append(cell_w)
		w = maxf(w, _cell_widths[0] + _cell_widths[1] + _cell_widths[2] + _px(12 + GAP * 2))
	var h := _row_h(_medium, 19) + _px(6 + 4 + 5 + 6 + 5)
	if not parts.is_empty():
		h += _row_h(_medium, 17)
	# Issue 3999 (R177, from Arm B): no loss sentences under the plate. Each cell names its outage ("LANCE +1 OFF",
	# "ENG HIT"); the sentence with every disabled system is on the pinned card's section tip and the deck's loss tip.
	size = Vector2(ceilf(w), ceilf(h))
	redraw_count += 1
	queue_redraw()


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
	var segs := _header_segments()
	if not segs.is_empty():
		var total_w := _segments_width(segs)
		if total_w + _px(50) < w:
			name_w -= total_w + _px(8)
			var sx := x + w - total_w
			for seg in segs:
				var txt := str(seg[0])
				var sw := _num.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, _fs(17)).x
				_word(txt, _num, 17, Vector2(sx, y), sw + 1.0, seg[1] as Color)
				sx += sw
	var name_color := GS.MAP_EMBER if is_up else (GS.HUNTER if state["hunter"] else GS.TEXT)
	_word(state["name"], _medium, 19, Vector2(x, y), name_w, name_color)
	var start := ceilf(_medium.get_string_size(state.name, HORIZONTAL_ALIGNMENT_LEFT, -1, _fs(19)).x) + 6.0 * _k
	var end := minf(name_w, start + 176.0 * _k)
	for tag in urgent_tags():
		var width := ceilf(_medium.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, _fs(17)).x)
		if start + width > end: break
		_word(tag, _medium, 17, Vector2(x + start, y), width, GS.TEXT2)
		start += width + 6.0 * _k
	y += _row_h(_medium, 19) + _px(2)
	var shield := Rect2(x, y, w, _px(4))
	_bar(shield, float(state["shield"]) / maxf(1.0, cap), GS.GLACIER, GS.SHIELD_TRACK)
	if state["disabled"] or state["generator_lost"]:
		_hatch(shield, GS.GLACIER)
	y += _px(8)
	var parts: Array[Dictionary] = state["sections"]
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
	# One state glyph, in urgency order. Keep side, hull, shields and hit chance independent.
	var x := 50.0
	var glyph := urgent_glyph_spec(int(state.get("urgent", 0)))
	if not glyph.is_empty():
		var pts: Array[Vector2] = glyph["points"]
		_mark_glyph(x, pts, glyph["color"] as Color, dy)
		x += 12.0
	elif state["disabled"]:
		_mark_glyph(x, [Vector2(5, 4), Vector2(1, 10), Vector2(6, 10), Vector2(2, 15)], GS.TEXT, dy)
		x += 12.0
	elif state["crippled"]:
		_mark_glyph(x, [Vector2(1, 6), Vector2(8, 13)], LOST, dy)
		_mark_glyph(x, [Vector2(8, 6), Vector2(1, 13)], LOST, dy)
		x += 12.0
	elif state["spent"]:
		_mark_glyph(x, [Vector2(1, 9), Vector2(4, 12), Vector2(9, 6)], GS.TEXT2, dy)
		x += 12.0
	elif state.get("pd", 0) > 0 or state.get("sync", 0) > 0:
		_mark_glyph(x, [Vector2(1, 5), Vector2(4, 12), Vector2(8, 5)], GS.TEXT, dy)
		x += 12.0
	elif _has_regen():
		var rcol := _regen_color()
		_mark_glyph(x, [Vector2(5, 5), Vector2(5, 13)], rcol, dy)
		_mark_glyph(x, [Vector2(1, 9), Vector2(9, 9)], rcol, dy)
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
