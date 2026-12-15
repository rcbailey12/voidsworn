extends Control
## H6-B floating target info layer (R570, issue 3350):
## Stage 1: pointer-transparent hover readout (hull, shield, best hit %, current click verb).
## Stage 2: pinned full target card beside one ship with top-down real-silhouette paper-doll,
## latest section damage, Glacier shield bar (zero circular halos), plate armour / labelled evasion chips,
## per-weapon hit % bars or labelled true reasons, clickable PROW/MID/ENG called-shot aiming, and a visible Close button.

signal close_requested(ship_id: String)
signal called_selected(section_id: String)
signal hover_tip(bb: String, at: Vector2)

const GS := preload("res://ui/theme/glass_shell.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")
const Brand := preload("res://ui/battle/brand.gd")
const Campaign := preload("res://campaign/campaign.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")

const EMBER := GS.MAP_EMBER
const TEXT := GS.TEXT
const TEXT2 := GS.TEXT2
const TEXT3 := GS.TEXT3
const NEM := GS.NEM
const GLACIER := GS.GLACIER
const DMG := GS.HULL_LOW
const QUAD_WORDS := ["Prow", "Starboard", "Rear", "Port"]

var k := 1.0
var hover_data := {}
var hover_anchor := Vector2.ZERO
var hovered_ship_rect := Rect2()
var pinned_data := {}
var pinned_anchor := Vector2.ZERO
var pinned_ship_rect := Rect2()
var pinned_id := ""

var hover_pill: Control
var pinned_card: Control
var _blockers: Array = []
var _pointer_over_card := false

var f_name: Font
var f_body: Font
var f_med: Font
var f_num: Font

# Exposed for readability & headless tests.
var items: Array[Dictionary] = []
var hits: Array[Dictionary] = []
var close_rect := Rect2()
var section_rects := {}         # "prow" | "mid" | "eng" -> Rect2 in pinned_card local coords
var paper_doll_hull_rect := Rect2()
var leader_from := Vector2.ZERO
var leader_to := Vector2.ZERO
var _hover_hit := -1
var _pressed_act := ""
var _weapon_rows_y := 0.0
var forecast_bars: Array[Dictionary] = []
var _hatch_mask: ImageTexture
var _warning := Rect2()
var _marks: Array[Dictionary] = []
var _los_bar_rect := Rect2()
var _well_rect := Rect2()
var _arm_rect := Rect2()
var _ev_rect := Rect2()


func _init() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _ready() -> void:
	_ensure_fonts()
	hover_pill = Control.new()
	hover_pill.name = "H6BHoverReadout"
	hover_pill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hover_pill.visible = false
	hover_pill.draw.connect(_draw_hover_pill)
	add_child(hover_pill)

	pinned_card = Control.new()
	pinned_card.name = "H6BPinnedCard"
	pinned_card.mouse_filter = Control.MOUSE_FILTER_STOP
	pinned_card.visible = false
	pinned_card.draw.connect(_draw_pinned_card)
	pinned_card.gui_input.connect(_on_pinned_gui_input)
	pinned_card.mouse_entered.connect(func() -> void:
		_pointer_over_card = true
		_sync_visibility()
		queue_redraw())
	pinned_card.mouse_exited.connect(func() -> void:
		_pointer_over_card = false
		_hover_hit = -1
		_pressed_act = ""
		pinned_card.mouse_default_cursor_shape = Control.CURSOR_ARROW
		pinned_card.queue_redraw()
		_sync_visibility()
		hover_tip.emit("", Vector2.ZERO)
		queue_redraw())
	add_child(pinned_card)


func _ensure_fonts() -> void:
	if f_name == null:
		var faces := Brand.keel_faces()
		f_name = faces[0]
		f_body = faces[1]
		f_med = faces[2]
		f_num = faces[3]


func px(v: float) -> float:
	return roundf(v * k)


func _width(s: String, f: Font, fs: float) -> float:
	return f.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, int(px(fs))).x


func _text_h(f: Font, fs: float) -> float:
	return f.get_height(int(px(fs)))


func _trim(s: String, f: Font, fs: float, w: float) -> String:
	if _width(s, f, fs) <= w:
		return s
	var text := s
	while not text.is_empty() and _width(text + "...", f, fs) > w:
		text = text.left(-1).strip_edges()
	return text + "..." if not text.is_empty() else ""


func set_scale_k(new_k: float) -> void:
	k = new_k
	_rebuild_layout()


func set_hover_ship(data: Dictionary, anchor: Vector2, ship_box := Rect2()) -> void:
	hover_data = data
	hover_anchor = anchor
	hovered_ship_rect = ship_box
	_sync_visibility()
	_rebuild_layout()


func clear_hover() -> void:
	if hover_data.is_empty():
		return
	hover_data = {}
	hover_anchor = Vector2.ZERO
	hovered_ship_rect = Rect2()
	_sync_visibility()
	queue_redraw()


func set_pinned_ship(data: Dictionary, anchor: Vector2, ship_box := Rect2()) -> void:
	if data.is_empty():
		unpin()
		return
	pinned_data = data
	pinned_id = str(data.get("id", ""))
	pinned_anchor = anchor
	pinned_ship_rect = ship_box
	hover_data = {}
	hover_anchor = Vector2.ZERO
	hovered_ship_rect = Rect2()
	_sync_visibility()
	_rebuild_layout()


func update_anchors(pinned_at: Vector2, hovered_at: Vector2, blockers: Array, vs: Vector2,
		pinned_box := Rect2(), hovered_box := Rect2()) -> void:
	if pinned_id != "" and pinned_at.is_finite():
		pinned_anchor = pinned_at
		if pinned_box.has_area():
			pinned_ship_rect = pinned_box
	if not hover_data.is_empty() and hovered_at.is_finite():
		hover_anchor = hovered_at
		if hovered_box.has_area():
			hovered_ship_rect = hovered_box
	_blockers = blockers
	place(blockers, vs)


func unpin() -> void:
	var was := pinned_id
	pinned_data = {}
	pinned_id = ""
	pinned_ship_rect = Rect2()
	hover_data = {}
	hover_anchor = Vector2.ZERO
	hovered_ship_rect = Rect2()
	_pointer_over_card = false
	_hover_hit = -1
	_pressed_act = ""
	items.clear()
	forecast_bars.clear()
	_marks.clear()
	_warning = Rect2()
	hits.clear()
	close_rect = Rect2()
	section_rects.clear()
	paper_doll_hull_rect = Rect2()
	leader_from = Vector2.ZERO
	leader_to = Vector2.ZERO
	_sync_visibility()
	if was != "":
		hover_tip.emit("", Vector2.ZERO)
	queue_redraw()


func is_pinned() -> bool:
	return pinned_id != "" and not pinned_data.is_empty()


func is_pointer_over_card() -> bool:
	return _pointer_over_card and pinned_card != null and pinned_card.visible


func is_pinned_point(p: Vector2) -> bool:
	return pinned_card != null and pinned_card.visible and pinned_card.get_global_rect().has_point(p)


func pinned_rect() -> Rect2:
	return pinned_card.get_global_rect() if pinned_card != null and pinned_card.visible else Rect2()


func hover_rect() -> Rect2:
	return hover_pill.get_global_rect() if hover_pill != null and hover_pill.visible else Rect2()


func visible_rects() -> Array[Rect2]:
	var out: Array[Rect2] = []
	if pinned_card != null and pinned_card.visible:
		out.append(pinned_card.get_global_rect())
	if hover_pill != null and hover_pill.visible:
		out.append(hover_pill.get_global_rect())
	return out


func _sync_visibility() -> void:
	if pinned_card != null:
		pinned_card.visible = is_pinned()
	if hover_pill != null:
		var hid := str(hover_data.get("id", ""))
		hover_pill.visible = not hover_data.is_empty() and not _pointer_over_card and (hid == "" or hid != pinned_id)


func _rebuild_layout() -> void:
	_ensure_fonts()
	if hover_pill != null and hover_pill.visible:
		hover_pill.size = _measure_hover_pill()
		hover_pill.queue_redraw()
	if pinned_card != null and pinned_card.visible:
		_layout_pinned_card()
		pinned_card.queue_redraw()
	var vs := get_viewport_rect().size if is_inside_tree() else Vector2(1920, 1080) * k
	if vs.x < 100.0 or vs.y < 100.0:
		vs = Vector2(1920, 1080) * k
	place(_blockers, vs)
	queue_redraw()


func place(blockers: Array, viewport_size: Vector2) -> void:
	_blockers = blockers
	var margin := px(10)
	var gap := px(14)
	var area := Rect2(Vector2(margin, margin), viewport_size - Vector2(margin * 2.0, margin * 2.0))
	var taken: Array = blockers.duplicate()
	if pinned_card != null and pinned_card.visible:
		var pr := _place_rect(pinned_card.size, pinned_anchor, pinned_ship_rect, area, taken, gap, true)
		pinned_card.position = pr.position.round()
		taken.append(Rect2(pinned_card.position, pinned_card.size))
		_update_leader_endpoints(Rect2(pinned_card.position, pinned_card.size), pinned_anchor, pinned_ship_rect)
	else:
		leader_from = Vector2.ZERO
		leader_to = Vector2.ZERO
	if hover_pill != null and hover_pill.visible:
		var hr := _place_rect(hover_pill.size, hover_anchor, hovered_ship_rect, area, taken, gap, false)
		hover_pill.position = hr.position.round()
	queue_redraw()


func _effective_ship_keepout(anchor: Vector2, ship_box: Rect2, prefer_right: bool) -> Rect2:
	var min_w := px(116 if prefer_right else 88)
	var min_h := px(84 if prefer_right else 64)
	if ship_box.has_area():
		var grown := ship_box.grow(px(14 if prefer_right else 10))
		if grown.size.x < min_w or grown.size.y < min_h:
			var sz := Vector2(maxf(min_w, grown.size.x), maxf(min_h, grown.size.y))
			return Rect2(grown.get_center() - sz * 0.5, sz)
		return grown
	return Rect2(anchor - Vector2(min_w, min_h) * 0.5, Vector2(min_w, min_h))


func _place_rect(sz: Vector2, anchor: Vector2, ship_box: Rect2, area: Rect2, taken: Array, gap: float, prefer_right: bool) -> Rect2:
	var a := anchor
	if a == Vector2.ZERO:
		a = area.get_center()
	var keep := _effective_ship_keepout(a, ship_box, prefer_right)
	var candidates: Array[Vector2] = []
	if prefer_right:
		candidates = [
			Vector2(keep.end.x + gap, a.y - sz.y * 0.45),
			Vector2(keep.position.x - sz.x - gap, a.y - sz.y * 0.45),
			Vector2(a.x - sz.x * 0.5, keep.position.y - sz.y - gap),
			Vector2(a.x - sz.x * 0.5, keep.end.y + gap),
			Vector2(keep.position.x - sz.x - gap, keep.position.y - sz.y * 0.25),
			Vector2(keep.position.x - sz.x - gap, keep.end.y - sz.y * 0.75),
			Vector2(keep.end.x + gap, keep.position.y - sz.y * 0.25),
			Vector2(keep.end.x + gap, keep.end.y - sz.y * 0.75),
			Vector2(keep.position.x - sz.x - gap, keep.position.y - sz.y - gap),
			Vector2(keep.end.x + gap, keep.position.y - sz.y - gap),
			Vector2(keep.position.x - sz.x - gap, keep.end.y + gap),
			Vector2(keep.end.x + gap, keep.end.y + gap),
		]
	else:
		candidates = [
			Vector2(a.x - sz.x * 0.5, keep.position.y - sz.y - gap),
			Vector2(keep.end.x + gap, a.y - sz.y * 0.5),
			Vector2(keep.position.x - sz.x - gap, a.y - sz.y * 0.5),
			Vector2(a.x - sz.x * 0.5, keep.end.y + gap),
			Vector2(keep.position.x - sz.x - gap, keep.position.y - sz.y - gap),
			Vector2(keep.end.x + gap, keep.position.y - sz.y - gap),
		]
	var all_avoid: Array = taken.duplicate()
	all_avoid.append(keep)
	var expanded: Array[Vector2] = candidates.duplicate()
	# Always generate candidates snapped directly clear of every blocker and keepout (handles stacked blockers like shelf + floating log).
	for b: Rect2 in all_avoid:
		expanded.append(Vector2(a.x - sz.x * 0.5, b.position.y - sz.y - gap))
		expanded.append(Vector2(a.x - sz.x * 0.5, b.end.y + gap))
		expanded.append(Vector2(b.position.x - sz.x - gap, a.y - sz.y * 0.5))
		expanded.append(Vector2(b.end.x + gap, a.y - sz.y * 0.5))
		expanded.append(Vector2(b.position.x - sz.x - gap, b.position.y - sz.y - gap))
		expanded.append(Vector2(b.end.x + gap, b.position.y - sz.y - gap))
	# Two passes of shifting any colliding candidate around the blocker it touches.
	var wave: Array[Vector2] = expanded.duplicate()
	for _pass in 2:
		var next_wave: Array[Vector2] = []
		for base_p in wave:
			var c := _clamp_to(base_p, sz, area)
			var cr := Rect2(c, sz)
			for b: Rect2 in all_avoid:
				if cr.grow(gap * 0.4).intersects(b):
					var shifts: Array[Vector2] = [
						Vector2(c.x, b.position.y - sz.y - gap),
						Vector2(c.x, b.end.y + gap),
						Vector2(b.position.x - sz.x - gap, c.y),
						Vector2(b.end.x + gap, c.y),
					]
					for sp in shifts:
						expanded.append(sp)
						if _pass == 0:
							next_wave.append(sp)
		wave = next_wave
	var best_pos := Vector2.ZERO
	var best_cost := INF
	var least_pos := Vector2.ZERO
	var least_penalty := INF
	var least_dist := INF
	for raw_p in expanded:
		var p := _clamp_to(raw_p, sz, area)
		var r := Rect2(p, sz)
		var ship_cover := r.intersection(keep).get_area()
		if ship_box.has_area():
			ship_cover += r.intersection(ship_box).get_area() * 10.0
		var hud_cover := 0.0
		for b: Rect2 in taken:
			hud_cover += r.grow(gap * 0.2).intersection(b).get_area()
		var dist := r.get_center().distance_to(a)
		if ship_cover <= 0.01 and hud_cover <= 0.01:
			if dist < best_cost:
				best_cost = dist
				best_pos = p
		else:
			# Strongly prioritize clearing the target ship and its brackets over every other overlap.
			var pen := ship_cover * 100.0 + hud_cover
			if pen < least_penalty or (is_equal_approx(pen, least_penalty) and dist < least_dist):
				least_penalty = pen
				least_dist = dist
				least_pos = p
	return Rect2(best_pos if best_cost < INF else least_pos, sz)


func _clamp_to(p: Vector2, sz: Vector2, area: Rect2) -> Vector2:
	var max_x := maxf(area.position.x, area.end.x - sz.x)
	var max_y := maxf(area.position.y, area.end.y - sz.y)
	return Vector2(clampf(p.x, area.position.x, max_x), clampf(p.y, area.position.y, max_y))


func _leader_points(card_r: Rect2, anchor: Vector2, ship_box: Rect2) -> Array[Vector2]:
	if anchor == Vector2.ZERO or card_r.has_point(anchor):
		return []
	var target_pt := anchor
	if ship_box.has_area():
		var card_c := card_r.get_center()
		target_pt = Vector2(
			clampf(card_c.x, ship_box.position.x, ship_box.end.x),
			clampf(card_c.y, ship_box.position.y, ship_box.end.y))
	var edge_pt := Vector2(
		clampf(target_pt.x, card_r.position.x + px(14), card_r.end.x - px(14)),
		clampf(target_pt.y, card_r.position.y + px(14), card_r.end.y - px(14)))
	# Snap edge_pt onto the nearest outer edge of card_r facing target_pt.
	var dx_l := absf(target_pt.x - card_r.position.x)
	var dx_r := absf(target_pt.x - card_r.end.x)
	var dy_t := absf(target_pt.y - card_r.position.y)
	var dy_b := absf(target_pt.y - card_r.end.y)
	if target_pt.x < card_r.position.x:
		edge_pt.x = card_r.position.x
	elif target_pt.x > card_r.end.x:
		edge_pt.x = card_r.end.x
	elif target_pt.y < card_r.position.y:
		edge_pt.y = card_r.position.y
	elif target_pt.y > card_r.end.y:
		edge_pt.y = card_r.end.y
	else:
		var m := minf(minf(dx_l, dx_r), minf(dy_t, dy_b))
		if m == dx_l: edge_pt.x = card_r.position.x
		elif m == dx_r: edge_pt.x = card_r.end.x
		elif m == dy_t: edge_pt.y = card_r.position.y
		else: edge_pt.y = card_r.end.y
	var d := edge_pt.distance_to(target_pt)
	if d < px(4) or d > px(1600):
		return []
	return [edge_pt, target_pt]


func _update_leader_endpoints(card_r: Rect2, anchor: Vector2, ship_box: Rect2) -> void:
	var pts := _leader_points(card_r, anchor, ship_box)
	if pts.size() == 2:
		leader_from = pts[0]
		leader_to = pts[1]
	else:
		leader_from = Vector2.ZERO
		leader_to = Vector2.ZERO


func _draw() -> void:
	# Subtle crisp leader line tying the floating readout/card to its ship anchor.
	if hover_pill != null and hover_pill.visible and hover_anchor != Vector2.ZERO:
		_draw_leader(hover_pill.get_rect(), hover_anchor, hovered_ship_rect, Color(TEXT2, 0.55))
	if pinned_card != null and pinned_card.visible and pinned_anchor != Vector2.ZERO:
		_draw_leader(pinned_card.get_rect(), pinned_anchor, pinned_ship_rect, Color(EMBER, 0.72))


func _draw_leader(card_r: Rect2, anchor: Vector2, ship_box: Rect2, col: Color) -> void:
	var pts := _leader_points(card_r, anchor, ship_box)
	if pts.size() != 2:
		return
	draw_line(pts[0], pts[1], Color(GS.INK, 0.85), maxf(2.5, px(3.5)))
	draw_line(pts[0], pts[1], col, maxf(1.2, px(1.6)))


# ---------------------------------------------------------------- Stage 1: Hover Readout

func _hover_segments() -> Array[Dictionary]:
	var segs: Array[Dictionary] = []
	if hover_data.is_empty():
		return segs
	var nm := str(hover_data.get("name", "")).to_upper()
	var is_nem := bool(hover_data.get("nem", false))
	segs.append({"t": nm, "f": f_med, "fs": 17.0, "col": NEM if is_nem else TEXT})
	var hp := float(hover_data.get("hp", 0))
	var mx := maxf(1.0, float(hover_data.get("maxHp", 1)))
	var hull_col := DMG if hp / mx < 0.35 else TEXT
	segs.append({"t": "HULL %s/%s" % [Campaign.hull_text(hp), Campaign.hull_text(mx)], "f": f_num, "fs": 17.0, "col": hull_col})
	var sh_max := float(hover_data.get("shMax", 0))
	if sh_max > 0.0:
		var shp := float(hover_data.get("shp", 0))
		segs.append({"t": "SH %d/%d" % [roundi(shp), roundi(sh_max)], "f": f_num, "fs": 17.0, "col": GLACIER})
	var best_hit := int(hover_data.get("best_hit", -1))
	if str(hover_data.get("side", "")) == "enemy":
		if best_hit >= 0:
			segs.append({"t": "BEST %d%%" % best_hit, "f": f_num, "fs": 17.0, "col": EMBER})
		elif str(hover_data.get("no_shot", "")) != "":
			segs.append({"t": str(hover_data.get("no_shot", "")), "f": f_med, "fs": 17.0, "col": TEXT2})
	var verb := str(hover_data.get("verb", "Pin"))
	if verb != "":
		segs.append({"t": verb, "f": f_med, "fs": 17.0, "col": EMBER})
	return segs


func _measure_hover_pill() -> Vector2:
	var segs := _hover_segments()
	var sep_w := _width("  ·  ", f_body, 17.0)
	var total_w := px(26)
	for i in segs.size():
		if i > 0:
			total_w += sep_w
		total_w += _width(segs[i].t, segs[i].f, segs[i].fs)
	var h := ceilf(_text_h(f_med, 17.0)) + px(18)
	return Vector2(ceilf(total_w), maxf(px(38), h))


func _draw_hover_pill() -> void:
	if hover_data.is_empty():
		return
	var r := Rect2(Vector2.ZERO, hover_pill.size)
	hover_pill.draw_style_box(T3.frame_box(T3.UTILITY, k), r)
	var segs := _hover_segments()
	var sep := "  ·  "
	var sep_w := _width(sep, f_body, 17.0)
	var x := px(13)
	var cy := r.size.y * 0.5
	for i in segs.size():
		if i > 0:
			var sy := roundf(cy - _text_h(f_body, 17.0) * 0.5) + f_body.get_ascent(int(px(17.0)))
			hover_pill.draw_string(f_body, Vector2(x, sy), sep, HORIZONTAL_ALIGNMENT_LEFT, -1, int(px(17.0)), TEXT3)
			x += sep_w
		var sg := segs[i]
		var f: Font = sg.f
		var fs := int(px(float(sg.fs)))
		var y := roundf(cy - f.get_height(fs) * 0.5) + f.get_ascent(fs)
		hover_pill.draw_string(f, Vector2(x, y), sg.t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, sg.col)
		x += _width(sg.t, f, float(sg.fs))


# ---------------------------------------------------------------- Stage 2: Pinned Target Card

func _add_item(x: float, y: float, s: String, f: Font, fs: float, col: Color, role := "",
		bg := H5.DECK_BASE, plate := false) -> float:
	if s == "":
		return 0.0
	var n := int(px(fs))
	var w := _width(s, f, fs)
	var face := "BigShoulders" if f == f_name else ("AzeretMono" if f == f_num else "Barlow")
	items.append({"t": s, "x": x, "y": y, "w": w, "h": _text_h(f, fs), "asc": f.get_ascent(n), "size": fs,
		"f": f, "face": face, "col": col, "role": role, "bg": bg, "plate": plate})
	return w


func _add_right(x: float, y: float, s: String, f: Font, fs: float, col: Color, role := "",
		bg := H5.DECK_BASE, plate := false) -> float:
	return _add_item(x - _width(s, f, fs), y, s, f, fs, col, role, bg, plate)


func _compute_doll_layout(well_r: Rect2, code: String, flip_x: bool, has_shields: bool) -> Dictionary:
	var doll := H5.paper_doll(code, flip_x)
	var doll_h := well_r.size.y - (px(44) if has_shields else px(14))
	var inner := Rect2(well_r.position.x + px(8), well_r.position.y + px(6), well_r.size.x - px(16), doll_h)
	var aspect := float(doll.get("aspect", 3.0))
	var draw_w := inner.size.x
	var draw_h := draw_w / maxf(0.5, aspect)
	if draw_h > inner.size.y:
		draw_h = inner.size.y
		draw_w = draw_h * aspect
	var img_r := Rect2(inner.get_center() - Vector2(draw_w, draw_h) * 0.5, Vector2(draw_w, draw_h))
	var hf: Rect2 = doll.get("hull_frac", Rect2(0.05, 0.1, 0.9, 0.8))
	var hull_r := Rect2(
		img_r.position.x + img_r.size.x * hf.position.x,
		img_r.position.y + img_r.size.y * hf.position.y,
		img_r.size.x * hf.size.x,
		img_r.size.y * hf.size.y)
	return {"doll": doll, "img_r": img_r, "hull_r": hull_r}


# The rule preview is an expectation. Even a rounded zero cannot promise a hit.
func _forecast_bar(y: float, x: float, width: float, shield: bool) -> float:
	var current := float(pinned_data.get("shp" if shield else "hp", 0))
	var capacity := maxf(1, float(pinned_data.get("shMax" if shield else "maxHp", 1)))
	var loss := int(pinned_data.get("exp_shields" if shield else "exp_hull", 0))
	var after := maxf(0.0, current - loss)
	var col := GLACIER if shield else TEXT
	var label := "SHIELD" if shield else "HULL"
	var left := "%s %s/%s" % [label, Campaign.hull_text(current), Campaign.hull_text(capacity)]
	var outcome := "Expected %s" % Campaign.hull_text(after)
	if current > 0.0 and after <= 0.0:
		outcome = "Possible break · 0" if shield else "Expected DESTROYED · 0"
	_add_item(x, y, left, f_num, 17, col, "forecast_now")
	_add_right(x + width, y, outcome, f_num, 17, GLACIER if shield else EMBER, "forecast_after")
	var track := Rect2(x, y + ceilf(_text_h(f_num, 17)) + px(4), width, px(10))
	var pin := track.position.x + roundf(width * clampf(after / capacity, 0, 1))
	var end := track.position.x + roundf(width * clampf(current / capacity, 0, 1))
	forecast_bars.append({"track": track, "pin": pin, "end": end, "shield": shield, "after": after})
	hits.append({"r": Rect2(x, y, width, track.end.y - y + px(4)), "act": "", "arg": null, "tip": _header_tip()})
	return track.end.y + px(8)


# Convert the authored red breach pattern into an alpha mask once per card, so
# the same cuts carry Glacier on shields and ember on hull.
func _breach_mask() -> ImageTexture:
	if _hatch_mask == null:
		var mask := H5._hatch().duplicate() as Image
		for y in mask.get_height():
			for x in mask.get_width():
				var alpha := inverse_lerp(38.0, 125.0, mask.get_pixel(x, y).r * 255.0)
				mask.set_pixel(x, y, Color(Color.WHITE, clampf(alpha, 0, 1)))
		_hatch_mask = ImageTexture.create_from_image(mask)
	return _hatch_mask


func _draw_forecast() -> void:
	for bar in forecast_bars:
		var track: Rect2 = bar.track
		pinned_card.draw_style_box(H5.shield_bar_track_box() if bar.shield else H5.well_box(), track)
		if bar.pin > track.position.x:
			pinned_card.draw_rect(Rect2(track.position, Vector2(bar.pin - track.position.x, track.size.y)), GLACIER if bar.shield else TEXT)
		if bar.end > bar.pin and _breach_mask() != null:
			var cut := Rect2(bar.pin, track.position.y, bar.end - bar.pin, track.size.y)
			pinned_card.draw_texture_rect(_hatch_mask, cut, true, GLACIER if bar.shield else EMBER)
		var p := Vector2(bar.pin, track.position.y - px(3))
		pinned_card.draw_line(p, p + Vector2.DOWN * (track.size.y + px(6)), TEXT, px(2))
	for mark in _marks:
		var c: Vector2 = mark.center
		var radius := px(7)
		var dx := Vector2.RIGHT * radius
		var dy := Vector2.DOWN * radius
		var col: Color = mark.col
		match mark.shape:
			"O", "X":
				var origin := c - Vector2(_width(mark.shape, f_num, 17), _text_h(f_num, 17)) * 0.5
				origin.y += f_num.get_ascent(int(px(17)))
				pinned_card.draw_string(f_num, origin.round(), mark.shape, HORIZONTAL_ALIGNMENT_LEFT, -1, int(px(17)), col)
			"triangle":
				pinned_card.draw_polyline(PackedVector2Array([c - dy, c + dy - dx, c + dy + dx, c - dy]), col, px(2), true)
	if _warning.has_area():
		var warn := H5.icon_tex("warn")
		if warn != null:
			pinned_card.draw_texture_rect(warn, _warning, false, GS.BLOOD)


static func effect_mark(amount: float, other: float) -> String:
	return "X" if amount <= 0 else ("O" if amount >= other else "triangle")


func _layout_pinned_card() -> void:
	items.clear()
	forecast_bars.clear()
	_marks.clear()
	_warning = Rect2()
	hits.clear()
	section_rects.clear()
	close_rect = Rect2()
	paper_doll_hull_rect = Rect2()
	_los_bar_rect = Rect2()
	if pinned_data.is_empty():
		return
	var pad := px(12)
	var w := px(520)
	var inner_w := w - pad * 2.0
	var y := pad
	var is_enemy := str(pinned_data.get("side", "enemy")) == "enemy"
	var bearing := int(pinned_data.get("bearing", 0))
	var forecast := is_enemy and bearing > 0

	# --- Header Row: Name (left) | Labelled Hull & Shield (right) | Pin + Close button (far right)
	var close_sz := px(32)
	close_rect = Rect2(w - pad - close_sz, y + px(2), close_sz, close_sz)
	hits.append({"r": close_rect, "act": "close", "arg": pinned_id,
		"tip": "Close target card (X, Esc, click empty space, or click ship again)"})

	var stats_right := close_rect.position.x - px(26)
	var hp := float(pinned_data.get("hp", 0))
	var mx := maxf(1.0, float(pinned_data.get("maxHp", 1)))
	var hp_num := "%s / %s" % [Campaign.hull_text(hp), Campaign.hull_text(mx)]
	var hull_col := DMG if hp / mx < 0.35 else TEXT
	var hp_total_w := 0.0
	if forecast:
		hp_total_w = _add_right(stats_right, y + px(8), "PINNED", f_num, 17, EMBER, "label")
	else:
		var hp_nw := _add_right(stats_right, y - px(1), hp_num, f_num, 17.0, hull_col, "figure")
		var hp_lw := _add_right(stats_right - hp_nw - px(6), y - px(1), "HULL", f_med, 17.0, TEXT2, "label")
		hp_total_w = hp_nw + px(6) + hp_lw

	var sh_max := float(pinned_data.get("shMax", 0))
	var sh_total_w := 0.0
	if sh_max > 0.0 and not forecast:
		var shp := float(pinned_data.get("shp", 0))
		var sh_num := "%d / %d" % [roundi(shp), roundi(sh_max)]
		var sh_nw := _add_right(stats_right, y + px(20), sh_num, f_num, 17.0, GLACIER, "shield")
		var sh_lw := _add_right(stats_right - sh_nw - px(6), y + px(20), "SH", f_med, 17.0, GLACIER, "label")
		sh_total_w = sh_nw + px(6) + sh_lw
	var fig_w := maxf(hp_total_w, sh_total_w)

	var name_w := maxf(px(120), stats_right - fig_w - pad - px(10))
	var nm := str(pinned_data.get("name", "")).to_upper()
	var name_fs := 30.0
	while name_fs > 26.0 and _width(nm, f_name, name_fs) > name_w:
		name_fs -= 1.0
	var name_col := NEM if bool(pinned_data.get("nem", false)) else TEXT
	_add_item(pad, y, _trim(nm, f_name, name_fs, name_w), f_name, name_fs, name_col, "name")
	hits.append({"r": Rect2(pad, y, name_w, px(38)), "act": "", "arg": null, "tip": _header_tip()})

	y += px(46)

	# --- Middle Row: Left clickable top-down paper-doll well | Right Armour/Evasion chips + Called modifiers
	var chip_col_w := px(158)
	var well_w := inner_w - chip_col_w - px(10)
	var well_h := px(134)
	_well_rect = Rect2(pad, y, well_w, well_h)
	var chip_x := _well_rect.end.x + px(10)

	var called: Dictionary = pinned_data.get("called", {})
	var secs_arr: Array = pinned_data.get("sections", [])
	var order := ["prow", "mid", "eng"] if is_enemy else ["eng", "mid", "prow"]
	var called_map := {}
	for co in called.get("secs", []):
		called_map[str(co.get("id", ""))] = co
	var can_call := not called.is_empty() and bool(pinned_data.get("can_call", true))
	var sec_by_key := {}
	for i in mini(secs_arr.size(), 3):
		sec_by_key[["prow", "mid", "eng"][i]] = secs_arr[i]

	var has_shields := sh_max > 0.0 and not forecast
	var code := str(pinned_data.get("code", ""))
	var dlay := _compute_doll_layout(_well_rect, code, is_enemy, has_shields)
	var doll: Dictionary = dlay["doll"]
	var img_r: Rect2 = dlay["img_r"]
	var hull_r: Rect2 = dlay["hull_r"]
	paper_doll_hull_rect = hull_r

	var zrects: Dictionary = doll.get("zone_rects", {})
	var zcenters: Dictionary = doll.get("zone_centers", {})
	var zsolid: Dictionary = doll.get("zone_solid", {})
	var picked_sec := str(called.get("sec", ""))
	var sec_lh := _text_h(f_med, 17.0)
	for i in 3:
		var zk: String = order[i]
		var zr: Rect2
		if zrects.has(zk):
			var zf: Rect2 = zrects[zk]
			zr = Rect2(
				img_r.position.x + img_r.size.x * zf.position.x,
				img_r.position.y + img_r.size.y * zf.position.y,
				img_r.size.x * zf.size.x,
				img_r.size.y * zf.size.y)
		else:
			var zw := hull_r.size.x / 3.0
			zr = Rect2(hull_r.position.x + zw * i, hull_r.position.y, zw, hull_r.size.y)
		section_rects[zk] = zr
		var sinfo: Dictionary = sec_by_key.get(zk, {})
		var lost := bool(sinfo.get("lost", false))
		var frac := clampf(float(sinfo.get("fraction", 1.0)), 0.0, 1.0)
		var ok := bool(called_map.get(zk, {}).get("ok", not lost))
		var clickable := can_call and ok and not lost
		var lab := zk.to_upper()
		var lw := _width(lab, f_med, 17.0)
		var center_pt := zr.get_center()
		if zcenters.has(zk):
			var zc: Vector2 = zcenters[zk]
			center_pt = Vector2(img_r.position.x + img_r.size.x * zc.x, img_r.position.y + img_r.size.y * zc.y)
		# Clamp label strictly inside its hull zone and inside the outer hull outline (never overhanging!). Issue 3370
		# run 5 (Neon r4 note 1): 6 px clear of the outline, so a tapering prow never touches the first letter.
		var min_lx := maxf(hull_r.position.x + px(6), zr.position.x + px(4))
		var max_lx := minf(hull_r.end.x - lw - px(6), zr.end.x - lw - px(4))
		var lx := roundf(clampf(center_pt.x - lw * 0.5, min_lx, maxf(min_lx, max_lx)))
		var min_ly := hull_r.position.y + px(1)
		var max_ly := hull_r.end.y - sec_lh - px(1)
		var ly := roundf(clampf(center_pt.y - sec_lh * 0.5, min_ly, maxf(min_ly, max_ly)))

		# A word that cannot sit in its zone with that room gets its dark plate, so it never rides a silhouette edge.
		var roomy := lw + px(12) <= zr.size.x
		var use_plate := lost or picked_sec == zk or not bool(zsolid.get(zk, false)) or not roomy
		var lcol: Color
		var lbg: Color
		if picked_sec == zk:
			lcol = EMBER
			lbg = H5.DECK_BASE
		elif lost:
			lcol = TEXT
			lbg = H5.DECK_BASE
		elif use_plate:
			lcol = TEXT
			lbg = H5.DECK_BASE
		else:
			lcol = H5.SEC_INK
			lbg = H5.SEC_INTACT if frac >= 0.999 else H5.SEC_DAMAGED_BG.lerp(H5.SEC_DAMAGED, clampf(frac, 0.2, 1.0))
		_add_item(lx, ly, lab, f_med, 17.0, lcol, "section", lbg, use_plate)
		var tip := _section_tip(zk, sinfo, called, ok)
		hits.append({"r": zr, "act": "called" if clickable else "", "arg": zk, "tip": tip})

	# Glacier shield bar readout directly under the silhouette (R570: zero circles or shield halos).
	if has_shields:
		var shp := float(pinned_data.get("shp", 0))
		var sh_arr: Array = pinned_data.get("sh", [])
		var q_idx := clampi(int(pinned_data.get("quad", 0)), 0, 3)
		var side_catch := int(sh_arr[q_idx]) if q_idx < sh_arr.size() else (int(sh_arr[0]) if sh_arr.size() > 0 else 0)
		var side_word: String = QUAD_WORDS[q_idx] if q_idx < QUAD_WORDS.size() else "Prow"
		var sh_label := ""
		if shp <= 0.0:
			sh_label = "Shields down"
		elif side_catch > 0:
			sh_label = "%s shield catches %d" % [side_word, side_catch]
		else:
			sh_label = "Shield pool %d/%d" % [roundi(shp), roundi(sh_max)]
		sh_label = _trim(sh_label, f_num, 17.0, well_w - px(16))
		var sh_lw := _width(sh_label, f_num, 17.0)
		var sh_lx := roundf(_well_rect.get_center().x - sh_lw * 0.5)
		var sh_ly := _well_rect.end.y - px(40)
		_add_item(sh_lx, sh_ly, sh_label, f_num, 17.0,
			GLACIER if shp > 0.0 else TEXT2, "shield", H5.WELL_BASE)

	# Right column: Labelled Plate Armour & Evasion chips + Called-shot aim/crit pills (or class summary).
	var chip_h := px(34)
	_arm_rect = Rect2(chip_x, y, chip_col_w, chip_h)
	var arm_val := int(pinned_data.get("arm", 0))
	var chip_ty := roundf((chip_h - _text_h(f_num, 17.0)) * 0.5)
	_add_item(_arm_rect.position.x + px(32), _arm_rect.position.y + chip_ty, "ARM", f_med, 17.0, TEXT2, "label")
	_add_right(_arm_rect.end.x - px(10), _arm_rect.position.y + chip_ty, "%d%%" % arm_val, f_num, 17.0, TEXT, "figure")
	hits.append({"r": _arm_rect, "act": "", "arg": null, "tip": "Armour: reduces hull damage taken by %d%%." % arm_val})

	_ev_rect = Rect2(chip_x, y + chip_h + px(6), chip_col_w, chip_h)
	var ev_val := int(pinned_data.get("ev", 0))
	_add_item(_ev_rect.position.x + px(32), _ev_rect.position.y + chip_ty, "EVD", f_med, 17.0, TEXT2, "label")
	_add_right(_ev_rect.end.x - px(10), _ev_rect.position.y + chip_ty, str(ev_val), f_num, 17.0, TEXT, "figure")
	hits.append({"r": _ev_rect, "act": "", "arg": null, "tip": "Evasion: subtracts %d from incoming weapon hit chance." % ev_val})

	var mod_y := _ev_rect.end.y + px(8)
	var mod_step := ceilf(_text_h(f_num, 17.0)) + px(2)
	if not called.is_empty():
		var aim_cost := int(called.get("aim", 0))
		var crit_bonus := int(called.get("crit", 0))
		var mod_col := EMBER if picked_sec != "" else TEXT2
		_add_item(chip_x, mod_y, "-%d%% AIM" % aim_cost, f_num, 17.0, mod_col, "called_mod")
		if picked_sec != "":
			_add_right(chip_x + chip_col_w, mod_y, picked_sec.to_upper(), f_med, 17.0, EMBER, "called_mod")
		else:
			# Issue 3370 run 4 (Neon r3): before a section is picked the cost needs its name, not bare numbers.
			_add_right(chip_x + chip_col_w, mod_y, "CALLED", f_med, 17.0, TEXT2, "called_mod")
			_add_right(chip_x + chip_col_w, mod_y + mod_step, "SHOT", f_med, 17.0, TEXT2, "called_mod")
		_add_item(chip_x, mod_y + mod_step, "+%d%% CRIT" % crit_bonus, f_num, 17.0, mod_col, "called_mod")
		hits.append({"r": Rect2(chip_x, mod_y, chip_col_w, mod_step * 2.0), "act": "", "arg": null,
			"tip": "Called shot: hull hits target the chosen section (-%d%% aim, +%d%% crit). Click PROW, MID, or ENG on the hull; click again to clear." % [aim_cost, crit_bonus]})
	else:
		var cls_txt := str(pinned_data.get("cls", ""))
		if cls_txt != "":
			_add_item(chip_x, mod_y, _trim(cls_txt, f_med, 17.0, chip_col_w), f_med, 17.0, TEXT2, "meta")
		var dmg_state := "Damaged hull" if str(pinned_data.get("damage_summary", "")) != "" else "Hull intact"
		_add_item(chip_x, mod_y + mod_step, _trim(dmg_state, f_body, 17.0, chip_col_w), f_body, 17.0,
			DMG if str(pinned_data.get("damage_summary", "")) != "" else TEXT2, "meta")

	y = _well_rect.end.y + px(10)
	if forecast:
		if sh_max > 0.0:
			y = _forecast_bar(y, pad, inner_w, true)
		y = _forecast_bar(y, pad, inner_w, false)

	# --- Latest Section Damage Strip (when any section has taken damage or broken)
	var dmg_sum := str(pinned_data.get("damage_summary", ""))
	if dmg_sum != "":
		_add_item(pad, y, _trim(dmg_sum, f_num, 17.0, inner_w), f_num, 17.0, DMG, "damage")
		hits.append({"r": Rect2(pad, y, inner_w, px(24)), "act": "", "arg": null, "tip": "Damage: " + dmg_sum})
		y += ceilf(_text_h(f_num, 17.0)) + px(6)

	var burn_line := str(pinned_data.get("burn_line", ""))
	if burn_line != "":
		_add_item(pad, y, _trim(burn_line, f_med, 17.0, inner_w), f_med, 17.0, TEXT2)
		y += ceilf(_text_h(f_med, 17.0)) + px(6)

	# --- Per-Weapon Rows (ONE place for all active-ship weapons: hit % + odds bar OR labelled true reason)
	var wodds: Array = pinned_data.get("weapon_odds", [])
	var hit_x := pad + inner_w - px(118)
	var sh_x := pad + inner_w - px(76)
	var hull_x := pad + inner_w - px(24)
	if forecast and not wodds.is_empty():
		var total := int(pinned_data.get("exp_shields", 0)) + int(pinned_data.get("exp_hull", 0))
		_add_item(pad, y, "Expected volley: %d dmg" % total, f_num, 17, TEXT, "volley")
		_add_right(hit_x, y, "HIT", f_med, 17, TEXT2, "column")
		_add_item(sh_x - _width("SH", f_med, 17) * 0.5, y, "SH", f_med, 17, GLACIER, "column")
		_add_item(hull_x - _width("HULL", f_med, 17) * 0.5, y, "HULL", f_med, 17, TEXT2, "column")
		y += px(26)
	_weapon_rows_y = y
	if not wodds.is_empty():
		var row_h := px(26)
		for i in wodds.size():
			var wo: Dictionary = wodds[i]
			var cy := y + i * row_h
			var arc := str(wo.get("arc", ""))
			var wlabel := str(wo.get("name", ""))
			if arc != "":
				wlabel += " (%s)" % arc
			var ready_fire := bool(wo.get("ready_fire", int(wo.get("hit", -1)) >= 0))
			if ready_fire:
				var hit_v := int(wo.get("hit", 0))
				var pct_str := "%d%%" % hit_v
				var pct_w := _width(pct_str, f_num, 17.0)
				var bar_total := px(54)
				var name_room := hit_x - pad - pct_w - bar_total - px(12)
				var is_best := bool(wo.get("best", false)) or bool(wo.get("armed", false))
				_add_item(pad, cy, _trim(wlabel, f_med, 17.0, name_room), f_med, 17.0, TEXT, "weapon")
				_add_right(hit_x, cy, pct_str, f_num, 17.0, EMBER if is_best else TEXT, "weapon_pct")
				if wo.has("shield") and wo.has("hull"):
					var mid := cy + _text_h(f_num, 17) * 0.5
					_marks.append({"center": Vector2(sh_x, mid), "shape": effect_mark(wo.shield, wo.hull), "col": GLACIER})
					_marks.append({"center": Vector2(hull_x, mid), "shape": effect_mark(wo.hull, wo.shield), "col": EMBER if is_best else TEXT})
				var tip_w := "%s: %d%% to hit" % [str(wo.get("name", "")), hit_v]
				if wo.has("shots") and wo.has("dmg_mult"):
					tip_w += ", %d\u00d7%d" % [wo.shots, wo.dmg_mult]
				tip_w += " (about %d damage)." % int(wo.get("dmg", 0))
				if wo.has("shield") and wo.has("hull"):
					tip_w += "\nExpected %.1f shield, %.1f hull. Circle: half or more. Triangle: less than half. X: none." % [wo.shield, wo.hull]
				var why_txt := str(wo.get("why", ""))
				if why_txt != "":
					tip_w += "\n" + why_txt
				hits.append({"r": Rect2(pad, cy, inner_w, row_h), "act": "", "arg": null, "tip": tip_w})
			else:
				var reason := str(wo.get("reason", "Cannot fire"))
				var short := reason.get_slice(" (", 0)
				var rw := _width(short, f_body, 17.0)
				var name_room := maxf(px(100), inner_w - rw - px(14))
				_add_item(pad, cy, _trim(wlabel, f_med, 17.0, name_room), f_med, 17.0, TEXT2, "weapon")
				_add_right(pad + inner_w, cy, _trim(short, f_body, 17.0, inner_w - name_room - px(8)),
					f_body, 17.0, TEXT2, "weapon_reason")
				hits.append({"r": Rect2(pad, cy, inner_w, row_h), "act": "", "arg": null,
					"tip": "%s: %s." % [str(wo.get("name", "")), reason]})
		y += wodds.size() * row_h + px(6)

	# A return shot is independent of whether our own guns bear.
	var reply: Dictionary = pinned_data.get("returns_fire", {})
	if not reply.is_empty():
		var row_h := px(32)
		_warning = Rect2(pad, y + px(3), px(18), px(18))
		var title_w := _add_item(pad + px(24), y, "RETURNS FIRE", f_med, 17, GS.BLOOD, "returns_fire")
		var pct_w := _add_right(w - pad, y, "%d%%" % reply.hit, f_num, 17, TEXT, "return_hit")
		_add_right(w - pad - pct_w - px(10), y, _trim(reply.name, f_med, 17, inner_w - title_w - pct_w - px(50)), f_med, 17, TEXT, "return_gun")
		hits.append({"r": Rect2(pad, y, inner_w, row_h), "act": "", "arg": null,
			"tip": "%s can reach the ghost from here next turn. Best hit chance: %d%%." % [reply.name, reply.hit]})
		y += row_h
	var los_blocked := bool(pinned_data.get("los_blocked", false))
	var los_text := str(pinned_data.get("los_text", ""))
	if is_enemy and (los_blocked or (bearing <= 0 and wodds.is_empty())):
		var warn_msg := los_text if los_text != "" else str(pinned_data.get("line", "No line of sight"))
		if warn_msg == "":
			warn_msg = "No line of sight"
		warn_msg = _strip_bb(warn_msg)
		var bar_h := px(30)
		_los_bar_rect = Rect2(pad, y, inner_w, bar_h)
		var text_x := _los_bar_rect.position.x + px(30)
		_add_item(text_x, _los_bar_rect.position.y + roundf((bar_h - _text_h(f_med, 17.0)) * 0.5),
			"Line blocked" if los_blocked else "No shot", f_med, 17.0, TEXT, "los", H5.LOS_BG)
		hits.append({"r": _los_bar_rect, "act": "", "arg": null, "tip": warn_msg})
		y = _los_bar_rect.end.y + px(8)

	# Issue 3370 run 5 (Ryan Dec 13: "the over explaining via text. Esc and x to close"): no close-how-to footer. The X
	# button shows how to close; its tip names Esc, empty space and a second click.
	pinned_card.size = Vector2(w, ceilf(y + px(4)))


func _draw_pinned_card() -> void:
	if pinned_data.is_empty():
		return
	var r := Rect2(Vector2.ZERO, pinned_card.size)
	pinned_card.draw_style_box(T3.frame_box(T3.IDENTITY, k), r)

	var pad := px(12)
	var inner_w := r.size.x - pad * 2.0
	var is_enemy := str(pinned_data.get("side", "enemy")) == "enemy"

	# Pin badge flush beside close button inside the header.
	var pin_tex := H5.icon_tex("pin")
	if pin_tex != null:
		var pin_sz := px(14)
		var pin_pos := Vector2(close_rect.position.x - pin_sz - px(6), roundf(close_rect.get_center().y - pin_sz * 0.5))
		pinned_card.draw_texture_rect(pin_tex, Rect2(pin_pos, Vector2(pin_sz, pin_sz)), false, EMBER)

	# Visible Close button: the Tier 3 kit's ST-3 command button (issue 3370 run 5) + X icon on its face.
	var close_hovered := _hover_hit >= 0 and _hover_hit < hits.size() and str(hits[_hover_hit].act) == "close"
	var close_state := "pressed" if _pressed_act == "close" else ("hover" if close_hovered else "normal")
	pinned_card.draw_style_box(T3.cmd_box("cmd", close_state, k), close_rect)
	var close_tex := H5.icon_tex("close")
	if close_tex != null:
		var ic := px(16)
		var face_c := Vector2(close_rect.get_center().x, close_rect.position.y + (close_rect.size.y - px(2)) * 0.5)
		var ic_r := Rect2((face_c - Vector2(ic, ic) * 0.5).round(), Vector2(ic, ic))
		pinned_card.draw_texture_rect(close_tex, ic_r, false, EMBER if close_hovered else TEXT)

	# Middle row well + top-down paper-doll + right stat chips.
	pinned_card.draw_style_box(H5.well_box(), _well_rect)
	_draw_paper_doll(_well_rect, is_enemy)
	_draw_forecast()

	# Draw Plate Armour and Evasion chips.
	pinned_card.draw_style_box(H5.chip_box(), _arm_rect)
	pinned_card.draw_style_box(H5.chip_box(), _ev_rect)
	var ic_s := px(18)
	var arm_ic := H5.icon_tex("stat_armor")
	if arm_ic != null:
		pinned_card.draw_texture_rect(arm_ic, Rect2(_arm_rect.position.x + px(8), _arm_rect.position.y + roundf((_arm_rect.size.y - ic_s) * 0.5), ic_s, ic_s), false, TEXT)
	var ev_ic := H5.icon_tex("stat_evasion")
	if ev_ic != null:
		pinned_card.draw_texture_rect(ev_ic, Rect2(_ev_rect.position.x + px(8), _ev_rect.position.y + roundf((_ev_rect.size.y - ic_s) * 0.5), ic_s, ic_s), false, TEXT)

	# Per-weapon segmented odds bars (for firing rows).
	var wodds: Array = pinned_data.get("weapon_odds", [])
	if not wodds.is_empty():
		var row_h := px(26)
		var seg_lit := H5.theme_tex("odds_seg_ember")
		var seg_empty := H5.theme_tex("odds_seg_empty")
		for i in wodds.size():
			var wo: Dictionary = wodds[i]
			if not bool(wo.get("ready_fire", int(wo.get("hit", -1)) >= 0)):
				continue
			var cy := _weapon_rows_y + i * row_h
			var pct := clampi(int(wo.get("hit", 0)), 0, 100)
			var pct_w := _width("%d%%" % pct, f_num, 17.0)
			var bar_x := pad + inner_w - px(118) - pct_w - px(52)
			var bar_y := cy + px(6)
			var seg_w := px(7)
			var seg_h := px(10)
			var lit_count := clampi(roundi(float(pct) / 20.0), 0, 5)
			for s_i in 5:
				var sr := Rect2(bar_x + s_i * px(9), bar_y, seg_w, seg_h)
				var stex := seg_lit if s_i < lit_count else seg_empty
				if stex != null:
					pinned_card.draw_texture_rect(stex, sr, false)

	# LOS warning strip background + icon.
	if _los_bar_rect.has_area():
		pinned_card.draw_style_box(H5.los_box(), _los_bar_rect)
		var warn_ic := H5.icon_tex("warn")
		if warn_ic != null:
			var ws := px(18)
			pinned_card.draw_texture_rect(warn_ic, Rect2(_los_bar_rect.position.x + px(8), _los_bar_rect.position.y + roundf((_los_bar_rect.size.y - ws) * 0.5), ws, ws), false, TEXT)

	# Section label inset plates (strictly inside hull outline when needed) + all text items.
	for it in items:
		var p := Vector2(float(it.x), float(it.y) + float(it.asc))
		var fs := int(px(float(it.size)))
		if str(it.role) == "section" and bool(it.get("plate", false)):
			var bg_r := Rect2(float(it.x) - px(3), float(it.y) - px(1), float(it.w) + px(6), float(it.h) + px(2))
			if paper_doll_hull_rect.has_area():
				bg_r = bg_r.intersection(paper_doll_hull_rect)
			if bg_r.has_area():
				pinned_card.draw_style_box(H5.section_plate_box(), bg_r)
		pinned_card.draw_string(it.f, p, it.t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, it.col)


func _draw_paper_doll(well_r: Rect2, flip_x: bool) -> void:
	var code := str(pinned_data.get("code", ""))
	var sh_max := float(pinned_data.get("shMax", 0))
	var shp := float(pinned_data.get("shp", 0))
	var has_shields := sh_max > 0.0 and forecast_bars.is_empty()
	var dlay := _compute_doll_layout(well_r, code, flip_x, has_shields)
	var doll: Dictionary = dlay["doll"]
	if doll.is_empty():
		return
	var img_r: Rect2 = dlay["img_r"]

	# 1. Three hull zones clipped to the ship's top-down real silhouette (intact bone, damaged amber, broken breach hatch).
	# Zero circular shield halos or rings around the target (R570).
	var secs_arr: Array = pinned_data.get("sections", [])
	var zones: Dictionary = doll.get("zones", {})
	var broken: Dictionary = doll.get("broken", {})
	var keys := ["prow", "mid", "eng"]
	for i in 3:
		var zk: String = keys[i]
		var sinfo: Dictionary = secs_arr[i] if i < secs_arr.size() else {"fraction": 1.0, "lost": false}
		var lost := bool(sinfo.get("lost", false))
		var frac := clampf(float(sinfo.get("fraction", 1.0)), 0.0, 1.0)
		if lost:
			var btex: Texture2D = broken.get(zk)
			if btex != null:
				pinned_card.draw_texture_rect(btex, img_r, false)
		else:
			var ztex: Texture2D = zones.get(zk)
			if ztex != null:
				var col := H5.SEC_INTACT if frac >= 0.999 else H5.SEC_DAMAGED_BG.lerp(H5.SEC_DAMAGED, clampf(frac, 0.2, 1.0))
				pinned_card.draw_texture_rect(ztex, img_r, false, col)

	# 2. Authored horizontal Glacier shield bar inside the well (R450: one shared pool, R570: no circle/halo).
	if has_shields:
		var bar_r := Rect2(well_r.position.x + px(10), well_r.end.y - px(16), well_r.size.x - px(20), px(10))
		pinned_card.draw_style_box(H5.shield_bar_track_box(), bar_r)
		if shp > 0.0:
			var sh_frac := clampf(shp / sh_max, 0.0, 1.0)
			var fill_w := maxf(px(6), roundf(bar_r.size.x * sh_frac))
			var fill_r := Rect2(bar_r.position, Vector2(minf(bar_r.size.x, fill_w), bar_r.size.y))
			pinned_card.draw_style_box(H5.shield_bar_fill_box(), fill_r)

	# 3. Hover reticle & active called-shot angular corner brackets tightly framing the hull section.
	var called: Dictionary = pinned_data.get("called", {})
	var picked := str(called.get("sec", ""))
	var ret := H5.theme_tex("reticle_called")
	if _hover_hit >= 0 and _hover_hit < hits.size() and str(hits[_hover_hit].act) == "called":
		var hsec := str(hits[_hover_hit].arg)
		if hsec != picked and ret != null and section_rects.has(hsec):
			var hr: Rect2 = section_rects[hsec]
			pinned_card.draw_texture_rect(ret, hr.grow(px(2)), false, Color(TEXT, 0.6))
	if picked != "" and ret != null and section_rects.has(picked):
		var sr: Rect2 = section_rects[picked]
		pinned_card.draw_texture_rect(ret, sr.grow(px(2)), false, EMBER)


func _on_pinned_gui_input(ev: InputEvent) -> void:
	if not pinned_card.visible:
		return
	if ev is InputEventMouseMotion:
		var idx := _hit_at(ev.position)
		if idx != _hover_hit:
			_hover_hit = idx
			var h: Dictionary = hits[idx] if idx >= 0 else {}
			pinned_card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if str(h.get("act", "")) != "" else Control.CURSOR_ARROW
			var tip_txt := str(h.get("tip", ""))
			hover_tip.emit(tip_txt, pinned_card.position + Rect2(h.get("r", Rect2())).position if tip_txt != "" else Vector2.ZERO)
			pinned_card.queue_redraw()
	elif ev is InputEventMouseButton:
		pinned_card.accept_event()
		if ev.button_index != MOUSE_BUTTON_LEFT:
			return
		var idx := _hit_at(ev.position)
		if ev.pressed:
			if idx >= 0:
				var h: Dictionary = hits[idx]
				var act := str(h.get("act", ""))
				_pressed_act = act
				pinned_card.queue_redraw()
				if act == "close":
					var closed_id := pinned_id
					unpin()
					close_requested.emit(closed_id)
				elif act == "called":
					called_selected.emit(str(h.get("arg", "")))
		else:
			_pressed_act = ""
			pinned_card.queue_redraw()


func _hit_at(p: Vector2) -> int:
	for i in range(hits.size() - 1, -1, -1):
		if Rect2(hits[i].r).has_point(p):
			return i
	return -1


func _header_tip() -> String:
	var hp := float(pinned_data.get("hp", 0))
	var mx := float(pinned_data.get("maxHp", 0))
	var s := "%s\nHull %s / %s" % [str(pinned_data.get("name", "")), Campaign.hull_text(hp), Campaign.hull_text(mx)]
	var def := str(pinned_data.get("defenses", ""))
	if def != "":
		s += ", " + def
	s += "."
	if float(pinned_data.get("shMax", 0)) > 0.0:
		var sh: Array = pinned_data.get("sh", [0, 0, 0, 0])
		var words := ["prow", "starboard", "rear", "port"]
		var routed: Array = pinned_data.get("routed", [])
		var parts := PackedStringArray()
		for i in mini(sh.size(), 4):
			parts.append("%s %d%s" % [words[i], int(sh[i]), " (routed)" if i in routed else ""])
		s += "\nShield pool %d of %d. Sides catch: %s." % [int(pinned_data.get("shp", 0)), int(pinned_data.get("shMax", 0)), ", ".join(parts)]
	if str(pinned_data.get("line", "")) != "" and (int(pinned_data.get("bearing", 0)) <= 0 or str(pinned_data.get("burn_line", "")) != ""):
		s += "\n" + _strip_bb(str(pinned_data.get("line", "")))
	if int(pinned_data.get("bearing", 0)) > 0:
		var sh := int(pinned_data.get("exp_shields", 0))
		var hull := int(pinned_data.get("exp_hull", 0))
		s += "\nExpected volley: %d damage" % [sh + hull]
		s += " (%d shield, %d hull)." % [sh, hull] if sh > 0 else ", all to hull."
		var guns := int(pinned_data.bearing)
		s += " %s. Shots can miss. Routing can drain extra shield power." % ("One gun bears" if guns == 1 else "%d guns bear" % guns)
	return s


func _section_tip(zk: String, sinfo: Dictionary, called: Dictionary, ok: bool) -> String:
	var nice := {"prow": "Prow (Weapons)", "mid": "Midship", "eng": "Engines"}.get(zk, zk.to_upper())
	var lost := bool(sinfo.get("lost", false))
	if lost:
		var loss := str(sinfo.get("loss", ""))
		return "%s: already destroyed.%s" % [nice, (" " + loss) if loss != "" else ""]
	var hp_line := ""
	if sinfo.has("hp") and sinfo.has("max"):
		hp_line = " (%d / %d hull)" % [int(sinfo["hp"]), int(sinfo["max"])]
	if called.is_empty() or not ok:
		return "%s%s." % [nice, hp_line]
	return "%s%s: click to aim hull hits here (-%d%% aim, +%d%% crit)." % [nice, hp_line, int(called.get("aim", 0)), int(called.get("crit", 0))]


static var _bb_re: RegEx = null   # not GPU: compiled text pattern


static func _strip_bb(t: String) -> String:
	if _bb_re == null:
		_bb_re = RegEx.create_from_string("\\[[^\\]]*\\]")
	return _bb_re.sub(t, "", true).strip_edges()
