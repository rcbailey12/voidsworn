extends Control
## H6-B floating target info layer (R570, issue 3350):
## Stage 1: compact pointer-transparent hover readout beside any hovered ship (hull, shield, best hit %, Click to pin).
## Stage 2: pinned full target card beside one ship with top-down real-silhouette paper-doll,
## latest section damage, Glacier shield bar (zero circular halos), plate armour / labelled evasion chips,
## per-weapon hit % bars or labelled true reasons, clickable PROW/MID/ENG called-shot aiming, and a visible Close button.
## Issue 3999 (Wave 2A, Option B): the SH and HULL meters under the silhouette carry the volley forecast (hatched loss,
## an endpoint pin, the post-volley figure and BREAKS / DESTROYED only when the rules make it certain, EXPECTED or
## POSSIBLE otherwise), each firing row carries shape-coded marks against the shield and the armour, and one RETURNS
## FIRE row shows when this ship's own guns reach where your ship will stand. Every number comes from the battle's
## rules reads (battle.gd _target_info); the card only arranges them.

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
var _los_bar_rect := Rect2()
var _well_rect := Rect2()
var _arm_rect := Rect2()
var _ev_rect := Rect2()
# Issue 3999: what _draw_pinned_card paints beyond text, kept for tests: the meters ({"meaning", "bar", "now", "after",
# "forecast"}), the weapon marks ({"level", "centre", "col", "row", "kind"}), the warning shapes (centres) and the forecast.
var meters: Array[Dictionary] = []
var marks: Array[Dictionary] = []
var warns: Array[Vector2] = []
var forecast := {}
var _pct_right := 0.0

const ROW_H := 26.0          # design px: a weapon row, a meter row and the returns row
const METER_H := 10.0        # design px: a meter's bar
const MARK_COL := 42.0       # design px: one mark column (SH or ARM; wide enough for the ARM head word)
const SURE_HIT := 100        # a hit chance that makes an outcome certain; the rules cap every hit at HIT_CAP 95 today, so in play BREAKS waits on a rules-certain hit
# Issue 3999 (hybrid, from Arm B): the planned spot on screen (hud.wave_ghost_box), Rect2() when none. The card and the
# hover readout keep off it with the target ship's priority, so the plan you are making and the ship you are reading both
# stay in view; when nothing clears everything at a large UI scale, a HUD panel gives way first.
var keep_spot := Rect2()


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
	hits.clear()
	meters.clear()
	marks.clear()
	warns.clear()
	forecast = {}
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
	if keep_spot.has_area():
		all_avoid.append(keep_spot)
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
		if keep_spot.has_area():   # issue 3999: the planned spot weighs like the target: a HUD panel gives way first
			ship_cover += r.intersection(keep_spot).get_area() * 10.0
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
	# Issue 3999: the click's real effect now (battle.gd _click_verb: Aim, Pin or Unpin), never a fixed promise.
	if str(hover_data.get("verb", "")) != "":
		segs.append({"t": "Click: " + str(hover_data.verb), "f": f_body, "fs": 17.0, "col": TEXT2})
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
	hover_pill.draw_style_box(H5.card_box(), r)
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


# Issue 3999: the pinned card's post-volley forecast, read from the card data alone (never a rules call, so opening or
# hovering the card cannot touch the battle). Where the shield pool and the hull end after the shown volley, and the
# honest word for each:
#   BREAKS / DESTROYED  the end point is 0 and every bearing gun is sure to hit (the rules cap most chances at 95%, so
#                       these are rare by design; they never guess);
#   EXPECTED            the expected end point is 0;
#   POSSIBLE            the expected end point is above 0, but it reaches 0 if every shot lands (each gun's expected
#                       damage divided by its hit chance: an estimate, said as "if every shot lands" in the tip);
#   ""                  no word.
# Empty when no gun bears. Each row's sh_take and hl_take are the gun's expected shield damage and hull damage (battle.gd
# _target_info); without them the card's exp_shields and exp_hull stand in, with no POSSIBLE. Issue 3999 R2: sh_path
# (battle.gd _shield_path: exp, all, loss) sets the shield's end point and POSSIBLE from the pool's own walk, routing drain
# and side catch included; the rows' shield damage stands in only without it.
static func forecast_for(pd: Dictionary) -> Dictionary:
	if int(pd.get("bearing", 0)) <= 0:
		return {}
	var hp := maxf(0.0, float(pd.get("hp", 0)))
	var shp := maxf(0.0, float(pd.get("shp", 0)))
	var sh_max := maxf(0.0, float(pd.get("shMax", 0)))
	var sure := true
	var rows := 0
	var have_take := true
	var es := 0.0
	var eh := 0.0
	var sh_all := 0.0
	var hl_all := 0.0
	for wo: Dictionary in pd.get("weapon_odds", []):
		if not bool(wo.get("ready_fire", int(wo.get("hit", -1)) >= 0)):
			continue
		rows += 1
		var hit := clampi(int(wo.get("hit", 0)), 0, 100)
		sure = sure and hit >= SURE_HIT
		if not (wo.has("sh_take") and wo.has("hl_take")):
			have_take = false
			continue
		es += maxf(0.0, float(wo.sh_take))
		eh += maxf(0.0, float(wo.hl_take))
		if hit > 0:
			sh_all += maxf(0.0, float(wo.sh_take)) * 100.0 / hit
			hl_all += maxf(0.0, float(wo.hl_take)) * 100.0 / hit
	if rows == 0 or not have_take:
		es = maxf(0.0, float(pd.get("exp_shields", 0)))
		eh = maxf(0.0, float(pd.get("exp_hull", 0)))
		sh_all = 0.0
		hl_all = 0.0
		sure = sure and rows > 0
	var out := {"sure": sure}
	if sh_max > 0.0:
		# Issue 3999 R2: with the volley's shield path (battle.gd shield_walk, the rules' own pool walk) the end point is
		# the pool's expected end and POSSIBLE asks whether every shot landing empties it, so a routed side's extra drain
		# (SHIELD_ROUTE_LOSS) and the side's catch limit count; the guns' shield damage alone under-reads the pool's loss.
		var sp: Dictionary = pd.get("sh_path", {})
		var end := shp - es
		var all_empty := sh_all >= shp
		var take := es
		if sp.has("exp") and sp.has("all"):
			end = clampf(float(sp.exp), 0.0, shp)
			all_empty = float(sp.all) <= 0.0
			take = shp - end
		var after := 0.0 if end < 1.0 else roundf(end)
		var word := ""
		if shp > 0.0 and after <= 0.0:
			word = "BREAKS" if sure else "EXPECTED"
		elif shp > 0.0 and all_empty:
			word = "POSSIBLE"
		out["sh"] = {"now": shp, "max": sh_max, "after": minf(after, shp), "take": take, "word": word,
			"drain": maxf(0.0, take - es) if sp.has("exp") else 0.0, "loss": float(sp.get("loss", 0.0))}
	var h_after := hp - eh
	h_after = 0.0 if h_after < 1.0 else roundf(h_after)
	var h_word := ""
	if hp > 0.0 and h_after <= 0.0:
		h_word = "DESTROYED" if sure else "EXPECTED"
	elif hp > 0.0 and hl_all >= hp:
		h_word = "POSSIBLE"
	out["hull"] = {"now": hp, "max": maxf(1.0, float(pd.get("maxHp", 1))), "after": minf(h_after, hp), "take": eh, "word": h_word}
	return out


# Issue 3999: the SH and HULL meters under the silhouette, one 26 px line each: the label and its figure, the bar, and
# when a volley is shown its post-volley figure and word. The bar, its hatch and its pin are drawn from `meters`.
func _layout_meters(pad: float, y: float, inner_w: float, hp: float, mx: float, sh_max: float) -> float:
	meters.clear()
	var row_h := px(ROW_H)
	var ty := roundf((row_h - _text_h(f_num, 17.0)) * 0.5)
	var lab_w := maxf(_width("HULL", f_med, 17.0), _width("SH", f_med, 17.0)) + px(8)
	var fig_w := maxf(_width("%s/%s" % [Campaign.hull_text(mx), Campaign.hull_text(mx)], f_num, 17.0),
		_width("%d/%d" % [int(sh_max), int(sh_max)], f_num, 17.0)) + px(10)
	# The right column holds the forecast: "→ 11" in the mono face, then its word.
	var post_w := 0.0
	var word_w := 0.0
	for key in ["sh", "hull"]:
		var fk: Dictionary = forecast.get(key, {})
		if fk.is_empty():
			continue
		post_w = maxf(post_w, _width("%d" % int(fk.after), f_num, 17.0))
		if str(fk.word) != "":
			word_w = maxf(word_w, _width(str(fk.word), f_name if str(fk.word) == "DESTROYED" else f_med, 17.0))
	var arrow_w := px(T3.MARK_SIZE)
	var right_w := (arrow_w + px(6) + post_w + (px(8) + word_w if word_w > 0.0 else 0.0) + px(10)) if not forecast.is_empty() else 0.0
	var bar_x := pad + lab_w + fig_w
	var bar_w := maxf(px(80), inner_w - lab_w - fig_w - right_w)
	var lines: Array = []
	if sh_max > 0.0:
		lines.append("sh")
	lines.append("hull")
	for key in lines:
		var is_sh: bool = key == "sh"
		var now := float(pinned_data.get("shp", 0)) if is_sh else hp
		var top := float(sh_max) if is_sh else mx
		var label: String = "SH" if is_sh else "HULL"
		_add_item(pad, y + ty, label, f_med, 17.0, GLACIER if is_sh else TEXT2, "label")
		var fig := ("%d/%d" % [int(now), int(top)]) if is_sh else ("%s/%s" % [Campaign.hull_text(now), Campaign.hull_text(top)])
		_add_right(bar_x - px(10), y + ty, fig, f_num, 17.0, GLACIER if is_sh else TEXT, "figure")
		var bar := Rect2(bar_x, roundf(y + (row_h - px(METER_H)) * 0.5), bar_w, px(METER_H))
		var fk: Dictionary = forecast.get(key, {})
		var m := {"key": key, "meaning": &"shield" if is_sh else &"danger", "bar": bar,
			"now": clampf(now / maxf(1.0, top), 0.0, 1.0), "after": -1.0, "word": ""}
		var tip := _meter_tip(key, now, top)
		if not fk.is_empty():
			m.after = clampf(float(fk.after) / maxf(1.0, top), 0.0, 1.0)
			m.word = str(fk.word)
			var rx := bar.end.x + px(10)
			m["arrow"] = Vector2(roundf(rx + arrow_w * 0.5), roundf(y + row_h * 0.5))
			var post_col := GLACIER if is_sh else (DMG if float(fk.after) <= 0.0 else TEXT)
			_add_item(rx + arrow_w + px(6), y + ty, "%d" % int(fk.after), f_num, 17.0, post_col, "post")
			if m.word != "":
				var wf := f_name if m.word == "DESTROYED" else f_med
				var wy := y + roundf((row_h - _text_h(wf, 17.0)) * 0.5)
				_add_right(pad + inner_w, wy, m.word, wf, 17.0, DMG if not is_sh else GLACIER, "forecast_word")
			tip += _forecast_tip(key, fk)
		meters.append(m)
		hits.append({"r": Rect2(pad, y, inner_w, row_h), "act": "", "arg": null, "tip": tip})
		y += row_h
	return y + px(6)


func _meter_tip(key: String, now: float, top: float) -> String:
	if key == "hull":
		var s := "Hull %s of %s." % [Campaign.hull_text(now), Campaign.hull_text(top)]
		var def := str(pinned_data.get("defenses", ""))
		return s + ((" " + def + ".") if def != "" else "")
	# R177: the side catch that sat in the well moved here.
	var s := "Shield pool %d of %d." % [int(now), int(top)]
	if now <= 0.0:
		return s + " Shields down."
	var sh: Array = pinned_data.get("sh", [0, 0, 0, 0])
	var quad := int(pinned_data.get("quad", -1))
	if quad >= 0 and quad < mini(sh.size(), 4):
		s += "\n%s shield catches %d." % [QUAD_WORDS[quad], int(sh[quad])]
	var routed: Array = pinned_data.get("routed", [])
	if not routed.is_empty():
		var names := PackedStringArray()
		for q in routed:
			if int(q) >= 0 and int(q) < 4:
				names.append(QUAD_WORDS[int(q)])
		s += "\nPower routed to: %s." % ", ".join(names)
	return s


func _forecast_tip(key: String, fk: Dictionary) -> String:
	var what := "shield pool" if key == "sh" else "hull"
	var s := "\nAfter the volley: %d (about %d to the %s)." % [int(fk.after), roundi(float(fk.take)), what]
	if key == "sh" and float(fk.get("drain", 0.0)) >= 1.0:
		s += "\nA hit on a routed side drains %d%% more from the pool." % roundi(float(fk.get("loss", 0.0)) * 100.0)
	match str(fk.word):
		"BREAKS":
			s += "\nBREAKS: every gun is sure to hit, so the shields go down."
		"DESTROYED":
			s += "\nDESTROYED: every gun is sure to hit, so the ship is destroyed."
		"EXPECTED":
			s += "\nEXPECTED: on average the %s reaches 0; misses can save it." % what
		"POSSIBLE":
			s += "\nPOSSIBLE: the %s reaches 0 if every shot lands." % what
	return s


const MARKS_TIP := "Marks: how each gun does against this ship.\nSH: full circle passes the shield, triangle partly, cross is stopped.\nARM: full circle ignores the armour, triangle is partly cut, cross is cut hard."


func _mark_tip(wo: Dictionary) -> String:
	var s := ""
	var sh_t := str(wo.get("sh_tip", ""))
	var arm_t := str(wo.get("arm_tip", ""))
	if sh_t != "":
		s += "\nvs shield: " + sh_t
	if arm_t != "":
		s += "\nvs armour: " + arm_t
	return s


func _layout_pinned_card() -> void:
	items.clear()
	hits.clear()
	section_rects.clear()
	meters.clear()
	marks.clear()
	warns.clear()
	close_rect = Rect2()
	paper_doll_hull_rect = Rect2()
	_los_bar_rect = Rect2()
	if pinned_data.is_empty():
		return
	var pad := px(12)
	var w := px(520)
	var inner_w := w - pad * 2.0
	var y := pad

	# --- Header Row: Name (left) | Labelled Hull & Shield (right) | Pin + Close button (far right)
	var close_sz := px(32)
	close_rect = Rect2(w - pad - close_sz, y + px(2), close_sz, close_sz)
	hits.append({"r": close_rect, "act": "close", "arg": pinned_id,
		"tip": "Close target card (X, Esc, click empty space, or click ship again)"})

	# Issue 3999 (R177): the hull and shield figures moved from this header to the SH and HULL meters below the
	# silhouette, so each number shows once, beside its forecast.
	var stats_right := close_rect.position.x - px(26)
	var hp := float(pinned_data.get("hp", 0))
	var mx := maxf(1.0, float(pinned_data.get("maxHp", 1)))
	var sh_max := float(pinned_data.get("shMax", 0))
	var name_w := maxf(px(120), stats_right - pad - px(10))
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

	var is_enemy := str(pinned_data.get("side", "enemy")) == "enemy"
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

	var code := str(pinned_data.get("code", ""))
	# Issue 3999: the Glacier bar left the well for the SH meter, so the silhouette takes the well's full height.
	var dlay := _compute_doll_layout(_well_rect, code, is_enemy, false)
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
		# Issue 3999 (R177): the class only; "Hull intact" / "Damaged hull" left the surface (the silhouette's tints,
		# the HULL meter and the Damage line show it, and the header tip still says it).
		var cls_txt := str(pinned_data.get("cls", ""))
		if cls_txt != "":
			_add_item(chip_x, mod_y, _trim(cls_txt, f_med, 17.0, chip_col_w), f_med, 17.0, TEXT2, "meta")

	y = _well_rect.end.y + px(10)

	# --- Issue 3999: the SH and HULL meters. Now, with the volley's forecast when guns bear: hatched loss, the pin, the
	# post-volley figure and its word (forecast_for: certain words only when every bearing gun is sure to hit).
	var bearing := int(pinned_data.get("bearing", 0))
	forecast = forecast_for(pinned_data) if is_enemy and bearing > 0 else {}
	y = _layout_meters(pad, y, inner_w, hp, mx, sh_max)

	# --- Latest Section Damage Strip (when any section has taken damage or broken)
	var dmg_sum := str(pinned_data.get("damage_summary", ""))
	if dmg_sum != "":
		# Issue 3999 (R177, from Arm B): the "Damage:" label moved to the line's tip; the red figures name it.
		_add_item(pad, y, _trim(dmg_sum, f_num, 17.0, inner_w), f_num, 17.0, DMG, "damage")
		hits.append({"r": Rect2(pad, y, inner_w, ceilf(_text_h(f_num, 17.0))), "act": "", "arg": null, "tip": "Damage: " + dmg_sum})
		y += ceilf(_text_h(f_num, 17.0)) + px(6)

	var burn_line := str(pinned_data.get("burn_line", ""))
	if burn_line != "":
		_add_item(pad, y, _trim(burn_line, f_med, 17.0, inner_w), f_med, 17.0, TEXT2)
		y += ceilf(_text_h(f_med, 17.0)) + px(6)

	# --- Per-Weapon Rows (ONE place for all active-ship weapons: hit % + odds bar OR labelled true reason)
	var wodds: Array = pinned_data.get("weapon_odds", [])
	var any_ready := wodds.any(func(wo) -> bool: return bool(wo.get("ready_fire", int(wo.get("hit", -1)) >= 0)))
	var row_h := px(ROW_H)
	var marks_w := px(MARK_COL) * 2.0 if any_ready and is_enemy else 0.0
	var pct_right := pad + inner_w - marks_w
	_pct_right = pct_right
	if any_ready and is_enemy:
		# Issue 3999: one quiet head row names the columns the marks sit in (SH in the shield colour, shields only).
		var head_y := y + roundf((row_h - _text_h(f_med, 17.0)) * 0.5)
		_add_item(pad, head_y, "WEAPON", f_med, 17.0, TEXT2, "label")
		_add_right(pct_right, head_y, "HIT", f_med, 17.0, TEXT2, "label")
		_add_item(roundf(pct_right + (px(MARK_COL) - _width("SH", f_med, 17.0)) * 0.5), head_y, "SH", f_med, 17.0, GLACIER, "label")
		_add_item(roundf(pct_right + px(MARK_COL) + (px(MARK_COL) - _width("ARM", f_med, 17.0)) * 0.5), head_y, "ARM", f_med, 17.0, TEXT2, "label")
		hits.append({"r": Rect2(pad, y, inner_w, row_h), "act": "", "arg": null, "tip": MARKS_TIP})
		y += row_h
	_weapon_rows_y = y
	if not wodds.is_empty():
		for i in wodds.size():
			var wo: Dictionary = wodds[i]
			var cy := y + i * row_h
			var arc := str(wo.get("arc", ""))
			# Issue 3999 (R177): the arc letter left the row label for its hover tip.
			var wlabel := str(wo.get("name", ""))
			var arc_tip := ("\nArc: %s." % arc) if arc != "" else ""
			var ready_fire := bool(wo.get("ready_fire", int(wo.get("hit", -1)) >= 0))
			if ready_fire:
				var hit_v := int(wo.get("hit", 0))
				var pct_str := "%d%%" % hit_v
				var pct_w := _width(pct_str, f_num, 17.0)
				var bar_total := px(54)
				var name_room := maxf(px(120), inner_w - marks_w - pct_w - bar_total - px(12))
				var is_best := bool(wo.get("best", false)) or bool(wo.get("armed", false))
				_add_item(pad, cy, _trim(wlabel, f_med, 17.0, name_room), f_med, 17.0, TEXT, "weapon")
				_add_right(pct_right, cy, pct_str, f_num, 17.0, EMBER if is_best else TEXT, "weapon_pct")
				var tip_w := "%s: %d%% to hit" % [str(wo.get("name", "")), hit_v]
				if wo.has("shots") and wo.has("dmg_mult"):
					tip_w += ", %d\u00d7%d" % [wo.shots, wo.dmg_mult]
				tip_w += " (about %d damage)." % int(wo.get("dmg", 0))
				if is_enemy:
					tip_w += _mark_tip(wo)
				var why_txt := str(wo.get("why", ""))
				if why_txt != "":
					tip_w += "\n" + why_txt
				hits.append({"r": Rect2(pad, cy, inner_w, row_h), "act": "", "arg": null, "tip": tip_w + arc_tip})
				if is_enemy:
					var mid_y := cy + _text_h(f_num, 17.0) * 0.5
					for col_i in 2:
						var lv := StringName(str(wo.get("sh_mark" if col_i == 0 else "arm_mark", "")))
						if lv in [T3.MARK_FULL, T3.MARK_PART, T3.MARK_STOP]:
							marks.append({"level": lv, "row": i, "kind": "sh" if col_i == 0 else "arm",
								"centre": Vector2(roundf(pct_right + px(MARK_COL) * (col_i + 0.5)), roundf(mid_y)),
								"col": T3.mark_colour(lv)})
			else:
				var reason := str(wo.get("reason", "Cannot fire"))
				# Issue 3999 (R177, from Arm B): the row says the reason in short ("Out of range", "Reloading"); its
				# figures ("16 hexes, range 5", the turns left) stay in the row's tip with the full reason.
				var short := reason.get_slice(" (", 0)
				var rw := _width(short, f_body, 17.0)
				var name_room := maxf(px(100), inner_w - rw - px(14))
				_add_item(pad, cy, _trim(wlabel, f_med, 17.0, name_room), f_med, 17.0, TEXT2, "weapon")
				_add_right(pad + inner_w, cy, _trim(short, f_body, 17.0, inner_w - name_room - px(8)),
					f_body, 17.0, TEXT2, "weapon_reason")
				hits.append({"r": Rect2(pad, cy, inner_w, row_h), "act": "", "arg": null,
					"tip": "%s: %s.%s" % [str(wo.get("name", "")), reason, arc_tip]})
		y += wodds.size() * row_h + px(6)

	# --- Bottom Strip: Expected volley damage (when guns bear) OR LOS warning badge (when blocked)
	var los_blocked := bool(pinned_data.get("los_blocked", false))
	var los_text := str(pinned_data.get("los_text", ""))
	if is_enemy and bearing > 0:
		# Issue 3999 (R177): the total only. Its shield and hull split moved onto the SH and HULL meters (hatch, pin
		# and figure) and into this line's tip; "all to hull" became the SH marks.
		var exp_sh := int(pinned_data.get("exp_shields", 0))
		var exp_hl := int(pinned_data.get("exp_hull", 0))
		var total_dmg := exp_sh + exp_hl
		var bar_h := px(ROW_H)
		_add_item(pad, y, "Expected volley: %d dmg" % total_dmg, f_num, 17.0, TEXT, "volley")
		var split := ("%d to shields, %d to hull." % [exp_sh, exp_hl]) if exp_sh > 0 else "All to hull."
		hits.append({"r": Rect2(pad, y, inner_w, bar_h), "act": "", "arg": null, "tip": "Expected volley: %d damage. %s\n%s" % [total_dmg, split, _header_tip()]})
		y += bar_h + px(6)

	# --- Issue 3999: RETURNS FIRE, only when this ship's own guns (ready on its next turn) reach where your ship will
	# stand (the ghost, else its hex): the warning shape and colour together, its best gun, hit chance and damage.
	var ret: Dictionary = pinned_data.get("returns", {})
	if is_enemy and not ret.is_empty():
		var ret_y := y + roundf((row_h - _text_h(f_med, 17.0)) * 0.5)
		var wx := pad + px(T3.MARK_SIZE) * 0.5
		warns.append(Vector2(roundf(wx), roundf(ret_y + _text_h(f_med, 17.0) * 0.5)))
		var lw := _add_item(pad + px(T3.MARK_SIZE) + px(8), ret_y, "RETURNS FIRE", f_med, 17.0, DMG, "returns")
		var fig := "%s %d%%" % [str(ret.get("gun", "")), int(ret.get("hit", 0))]
		if int(ret.get("dmg", 0)) > 0:
			fig += " \u00b7 \u2212%d" % int(ret.get("dmg", 0))
		var fig_room := inner_w - px(T3.MARK_SIZE) - px(8) - lw - px(14)
		_add_right(pad + inner_w, ret_y, _trim(fig, f_num, 17.0, fig_room), f_num, 17.0, TEXT, "returns")
		var more := int(ret.get("guns", 1))
		hits.append({"r": Rect2(pad, y, inner_w, row_h), "act": "", "arg": null,
			"tip": "Returns fire: on its next turn its %s can reach where your ship will stand: %d%% hit chance, about %d damage%s." % [
				str(ret.get("gun", "")), int(ret.get("hit", 0)), int(ret.get("dmg", 0)),
				(" and %d more gun%s bear" % [more - 1, "" if more == 2 else "s"]) if more > 1 else ""]})
		y += row_h + px(6)
	if is_enemy and (los_blocked or (bearing <= 0 and wodds.is_empty())):
		var warn_msg := los_text if los_text != "" else str(pinned_data.get("line", "No line of sight"))
		if warn_msg == "":
			warn_msg = "No line of sight"
		warn_msg = _strip_bb(warn_msg)
		var bar_h := px(30)
		_los_bar_rect = Rect2(pad, y, inner_w, bar_h)
		var text_x := _los_bar_rect.position.x + px(30)
		# Issue 3999 (R177, from Arm B): two words on the bar; the full reason (what blocks the line, or why no gun
		# bears) is the bar's tip.
		_add_item(text_x, _los_bar_rect.position.y + roundf((bar_h - _text_h(f_med, 17.0)) * 0.5),
			_trim("Line blocked" if los_blocked else "No shot", f_med, 17.0, inner_w - px(38)), f_med, 17.0, TEXT, "los", H5.LOS_BG)
		hits.append({"r": _los_bar_rect, "act": "", "arg": null, "tip": warn_msg})
		y = _los_bar_rect.end.y + px(8)

	# Issue 3370 run 5 (Ryan Dec 13: "the over explaining via text. Esc and x to close"): no close-how-to footer. The X
	# button shows how to close; its tip names Esc, empty space and a second click.
	pinned_card.size = Vector2(w, ceilf(y + px(4)))


func _draw_pinned_card() -> void:
	if pinned_data.is_empty():
		return
	var r := Rect2(Vector2.ZERO, pinned_card.size)
	pinned_card.draw_style_box(H5.card_box(), r)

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

	# Issue 3999: the SH and HULL meters. Track, fill to now, then the forecast's hatched loss and its pin.
	for m: Dictionary in meters:
		var bar: Rect2 = m.bar
		var is_sh: bool = m.key == "sh"
		pinned_card.draw_style_box(H5.shield_bar_track_box(), bar)
		var now_w := roundf(bar.size.x * float(m.now))
		if now_w >= 1.0:
			var fill := Rect2(bar.position, Vector2(maxf(px(4), now_w), bar.size.y))
			if is_sh:
				pinned_card.draw_style_box(H5.shield_bar_fill_box(), fill)
			else:
				T3.draw_fill(pinned_card, fill, T3.colour(&"hull") if float(m.now) > 0.3 else T3.colour(&"danger"), k)
		if float(m.after) >= 0.0:
			# The hull's loss is the authored breach hatch (the same art as a broken section); the shield's is Glacier stripes.
			# Half size per k step (8 px stripes at 1080p), snapped so the theme cache holds a few sizes, never one per k.
			var hatch: Texture2D = null if is_sh else H5.theme_tex("breach_hatch", maxf(0.5, snappedf(0.5 * k, 0.5)), false)
			T3.draw_forecast(pinned_card, bar, float(m.now), float(m.after), m.meaning, k, hatch)
			if m.has("arrow"):
				_draw_arrow(m.arrow, T3.colour(&"text_quiet"))

	# Issue 3999: effect marks (shape first, colour repeats it) and the RETURNS FIRE warning shape.
	for mk: Dictionary in marks:
		T3.draw_mark(pinned_card, mk.centre, mk.level, k)
	for wp: Vector2 in warns:
		T3.draw_warn(pinned_card, wp, k)

	# Per-weapon segmented odds bars (for firing rows).
	var wodds: Array = pinned_data.get("weapon_odds", [])
	if not wodds.is_empty():
		var row_h := px(ROW_H)
		var seg_lit := H5.theme_tex("odds_seg_ember")
		var seg_empty := H5.theme_tex("odds_seg_empty")
		for i in wodds.size():
			var wo: Dictionary = wodds[i]
			if not bool(wo.get("ready_fire", int(wo.get("hit", -1)) >= 0)):
				continue
			var cy := _weapon_rows_y + i * row_h
			var pct := clampi(int(wo.get("hit", 0)), 0, 100)
			var pct_w := _width("%d%%" % pct, f_num, 17.0)
			var bar_x := _pct_right - pct_w - px(52)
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


# A forecast arrow drawn as geometry (the HUD's Barlow faces have no arrow glyph): a shaft and a two-stroke head.
func _draw_arrow(c: Vector2, col: Color) -> void:
	var h := px(T3.MARK_SIZE) * 0.5
	var w := T3.wave_stroke(k)
	pinned_card.draw_line(c - Vector2(h * 0.8, 0.0), c + Vector2(h * 0.7, 0.0), col, w, true)
	pinned_card.draw_polyline(PackedVector2Array([c + Vector2(h * 0.2, -h * 0.5), c + Vector2(h * 0.75, 0.0),
		c + Vector2(h * 0.2, h * 0.5)]), col, w, true)


func _draw_paper_doll(well_r: Rect2, flip_x: bool) -> void:
	var code := str(pinned_data.get("code", ""))
	# Issue 3999: the shield bar moved out of the well to the SH meter, so the doll takes the well's full height.
	var dlay := _compute_doll_layout(well_r, code, flip_x, false)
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

	# 2. (Issue 3999: the Glacier shield bar is the SH meter under the well now; R450 one pool, R570 no circle.)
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
	# Issue 3999 R2 (R177 row 5): the header's old "Hull intact" / "Damaged hull" words lead the hull line here.
	var state := "Damaged hull" if str(pinned_data.get("damage_summary", "")) != "" else "Hull intact"
	var s := "%s\n%s: %s / %s" % [str(pinned_data.get("name", "")), state, Campaign.hull_text(hp), Campaign.hull_text(mx)]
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
	if str(pinned_data.get("line", "")) != "":
		s += "\n" + _strip_bb(str(pinned_data.get("line", "")))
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
