extends Control
## H6-B floating target info layer (R570, issue 3350):
## Stage 1: compact pointer-transparent hover readout beside any hovered ship (hull, shield, best hit %, Click to pin).
## Stage 2: pinned full target card beside one ship with top-down real-silhouette paper-doll,
## latest section damage, clickable PROW/MID/ENG called-shot aiming, and a visible Close button.
## Issue 3999 (Wave 2A, Option B): the SH and HULL meters under the silhouette carry the volley forecast (hatched loss,
## an endpoint pin, the post-volley figure and BREAKS / DESTROYED only when the rules make it certain, EXPECTED or
## POSSIBLE otherwise), and one RETURNS FIRE row shows when this ship's own guns reach where your ship will stand.
## Issue 4030 (Ryan Dec 15: "does the information give the user a meaningful ability to change their decision"): only
## the guns that bear get a row (the rest fold into one quiet line), a plain trait word replaces the SH / ARM marks, and
## armour, evasion and the called-shot cost moved to hover (the hit chances and damage already count them). Every number comes from the battle's
## rules reads (battle.gd _target_info); the card only arranges them.
## Issue 4030 R2 (Ryan: "eng broken is obvious based on the visual. That's exactly what I mean by not repeating info"): no
## section damage line (the cutaway's tint and breach hatch show it, each section's figures are its tip), the called shot
## is one line, and every decision figure (post-volley SH and HULL, each gun's hit chance, the volley) stands in one
## right-hand column, the card's three blocks split by thin rules.

signal close_requested(ship_id: String)
signal called_selected(section_id: String)
signal hover_tip(bb: String, at: Vector2)
signal pin_changed(on: bool)   # issue 4030: the deck makes room while a card is pinned

const GS := preload("res://ui/theme/glass_shell.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")
const Sections := preload("res://ui/battle/ship_section_state.gd")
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
var _los_bar_rect := Rect2()
var rules: Array[float] = []    # issue 4030 R2: the thin block rules' y, card local
var _well_rect := Rect2()
var _doll_band := Rect2()
var _section_plates: Array[Rect2] = []
var shield_arc := {}            # Option 1B: integrated shield arc & SH pill inside the ship visual frame
var hull_footer_rect := Rect2() # Option 1B: compact HULL readout tucked inside the bottom edge of the visual frame
var _hull_arrow := Vector2.ZERO
var called_badge_rect := Rect2() # Option 1B: +crit badge anchored flush to the called section bracket
var weapon_icons: Array[Dictionary] = [] # Option 1B: compact inline weapon trait icons (description on hover)
# Issue 3999 / 4030 R3: meters stays empty under Option 1B (no separate stat bars below the ship frame).
var meters: Array[Dictionary] = []
var warns: Array[Vector2] = []
var forecast := {}

const ROW_H := 26.0          # design px: a weapon row, a meter row and the returns row
const METER_H := 10.0        # design px: a meter's bar
const FIG := 20.0            # design px: a decision figure in the right-hand column (post-volley, hit chance, volley)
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
	var was := pinned_id
	pinned_data = data
	pinned_id = str(data.get("id", ""))
	if was == "":
		pin_changed.emit(true)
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
	warns.clear()
	rules.clear()
	_section_plates.clear()
	weapon_icons.clear()
	shield_arc = {}
	hull_footer_rect = Rect2()
	_hull_arrow = Vector2.ZERO
	called_badge_rect = Rect2()
	_doll_band = Rect2()
	forecast = {}
	close_rect = Rect2()
	section_rects.clear()
	paper_doll_hull_rect = Rect2()
	leader_from = Vector2.ZERO
	leader_to = Vector2.ZERO
	_sync_visibility()
	if was != "":
		hover_tip.emit("", Vector2.ZERO)
		pin_changed.emit(false)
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


func _compute_doll_layout(band_r: Rect2, code: String) -> Dictionary:
	var doll := H5.paper_doll(code)
	var inner := band_r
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
# Empty when no gun bears. Each row's sh_take and hl_take are the gun's expected shield drain and hull damage (battle.gd
# _target_info); without them the card's exp_shields and exp_hull stand in, with no POSSIBLE.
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
		var after := shp - es
		after = 0.0 if after < 1.0 else roundf(after)
		var word := ""
		if shp > 0.0 and after <= 0.0:
			word = "BREAKS" if sure else "EXPECTED"
		elif shp > 0.0 and sh_all >= shp:
			word = "POSSIBLE"
		out["sh"] = {"now": shp, "max": sh_max, "after": minf(after, shp), "take": es, "word": word}
	var h_after := hp - eh
	h_after = 0.0 if h_after < 1.0 else roundf(h_after)
	var h_word := ""
	if hp > 0.0 and h_after <= 0.0:
		h_word = "DESTROYED" if sure else "EXPECTED"
	elif hp > 0.0 and hl_all >= hp:
		h_word = "POSSIBLE"
	out["hull"] = {"now": hp, "max": maxf(1.0, float(pd.get("maxHp", 1))), "after": minf(h_after, hp), "take": eh, "word": h_word}
	return out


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
	warns.clear()
	rules.clear()
	_section_plates.clear()
	weapon_icons.clear()
	shield_arc = {}
	hull_footer_rect = Rect2()
	_hull_arrow = Vector2.ZERO
	called_badge_rect = Rect2()
	_doll_band = Rect2()
	close_rect = Rect2()
	paper_doll_hull_rect = Rect2()
	_los_bar_rect = Rect2()
	if pinned_data.is_empty():
		return
	var pad := px(12)
	var w := px(520)
	var inner_w := w - pad * 2.0
	var y := pad

	# --- Header Row: Name (left) | Close button (far right)
	var close_sz := px(32)
	close_rect = Rect2(w - pad - close_sz, y + px(2), close_sz, close_sz)
	hits.append({"r": close_rect, "act": "close", "arg": pinned_id,
		"tip": "Close target card (X, Esc, click empty space, or click ship again)"})

	var stats_right := close_rect.position.x - px(14)
	var hp := float(pinned_data.get("hp", 0))
	var mx := maxf(1.0, float(pinned_data.get("maxHp", 1)))
	var sh_max := float(pinned_data.get("shMax", 0))
	var shp := float(pinned_data.get("shp", 0))
	var is_enemy := str(pinned_data.get("side", "enemy")) == "enemy"
	var bearing := int(pinned_data.get("bearing", 0))
	forecast = forecast_for(pinned_data) if is_enemy and bearing > 0 else {}

	var name_w := maxf(px(120), stats_right - pad - px(8))
	var nm := str(pinned_data.get("name", "")).to_upper()
	var name_fs := 30.0
	while name_fs > 26.0 and _width(nm, f_name, name_fs) > name_w:
		name_fs -= 1.0
	var name_col := NEM if bool(pinned_data.get("nem", false)) else TEXT
	_add_item(pad, y, _trim(nm, f_name, name_fs, name_w), f_name, name_fs, name_col, "name")
	hits.append({"r": Rect2(pad, y, name_w, px(38)), "act": "", "arg": null, "tip": _header_tip()})

	y += px(46)

	# --- Option 1B Unified Ship Visual Frame:
	# Shield arc + SH pill (when shMax > 0) | Top-down silhouette with section HP + anchored crit badge | Compact HULL footer.
	var well_x := pad
	var well_y := y
	var well_w := inner_w
	var cur_y := well_y + px(8)

	# 1. Integrated glowing Glacier Shield arc + compact SH pill (skipped when ship has 0 max shield)
	if sh_max > 0.0:
		var sh_fk: Dictionary = forecast.get("sh", {})
		var sh_lab := "SH"
		var sh_fig := "%d/%d" % [roundi(shp), roundi(sh_max)]
		var sh_post := ("%d" % int(sh_fk.after)) if not sh_fk.is_empty() else ""
		var sh_word := str(sh_fk.get("word", "")) if not sh_fk.is_empty() else ""
		var arrow_w := px(T3.MARK_SIZE)
		var sh_lab_w := _width(sh_lab, f_med, 17.0)
		var sh_fig_w := _width(sh_fig, f_num, 17.0)
		var content_w := sh_lab_w + px(6) + sh_fig_w
		if sh_post != "":
			content_w += px(6) + arrow_w + px(6) + _width(sh_post, f_num, 17.0)
		if sh_word != "":
			content_w += px(8) + _width(sh_word, f_med, 17.0)
		var pill_w := minf(well_w - px(20), content_w + px(18))
		var pill_h := ceilf(_text_h(f_num, 17.0)) + px(6)
		var pill_r := Rect2(roundf(well_x + (well_w - pill_w) * 0.5), cur_y, pill_w, pill_h)
		var px_cur := pill_r.position.x + px(9)
		var pty_med := pill_r.position.y + roundf((pill_h - _text_h(f_med, 17.0)) * 0.5)
		var pty_num := pill_r.position.y + roundf((pill_h - _text_h(f_num, 17.0)) * 0.5)
		px_cur += _add_item(px_cur, pty_med, sh_lab, f_med, 17.0, GLACIER, "label", H5.DECK_BASE) + px(6)
		px_cur += _add_item(px_cur, pty_num, sh_fig, f_num, 17.0, GLACIER, "figure", H5.DECK_BASE)
		var sh_arrow := Vector2.ZERO
		if sh_post != "":
			sh_arrow = Vector2(roundf(px_cur + px(6) + arrow_w * 0.5), roundf(pill_r.get_center().y))
			px_cur += px(6) + arrow_w + px(6)
			px_cur += _add_item(px_cur, pty_num, sh_post, f_num, 17.0, GLACIER, "post", H5.DECK_BASE)
		if sh_word != "":
			px_cur += px(8)
			_add_item(px_cur, pty_med, sh_word, f_med, 17.0, GLACIER, "forecast_word", H5.DECK_BASE)
		var arc_top := pill_r.end.y + px(5)
		var arc_sag := px(18)
		var arc_rect := Rect2(well_x + px(26), arc_top, well_w - px(52), arc_sag)
		shield_arc = {
			"show": true,
			"rect": arc_rect,
			"pill_rect": pill_r,
			"now": clampf(shp / maxf(1.0, sh_max), 0.0, 1.0),
			"after": clampf(float(sh_fk.after) / maxf(1.0, sh_max), 0.0, 1.0) if not sh_fk.is_empty() else -1.0,
			"word": sh_word,
			"arrow": sh_arrow,
		}
		var sh_tip := _meter_tip("sh", shp, sh_max) + (_forecast_tip("sh", sh_fk) if not sh_fk.is_empty() else "")
		hits.append({"r": Rect2(well_x + px(4), cur_y - px(2), well_w - px(8), (arc_top + px(10)) - (cur_y - px(2))),
			"act": "", "arg": null, "tip": sh_tip})
		cur_y = arc_top + px(10)

	# 2. Clickable top-down hull silhouette with PROW | MID | ENG + section HP directly inside each slice
	var called: Dictionary = pinned_data.get("called", {})
	var secs_arr: Array = pinned_data.get("sections", [])
	var called_map := {}
	for co in called.get("secs", []):
		called_map[str(co.get("id", ""))] = co
	var can_call := not called.is_empty() and bool(pinned_data.get("can_call", true))

	var code := str(pinned_data.get("code", ""))
	_doll_band = Rect2(well_x + px(8), cur_y, well_w - px(16), px(106))
	var dlay := _compute_doll_layout(_doll_band, code)
	var doll: Dictionary = dlay["doll"]
	var img_r: Rect2 = dlay["img_r"]
	var hull_r: Rect2 = dlay["hull_r"]
	paper_doll_hull_rect = hull_r

	var zrects: Dictionary = doll.get("zone_rects", {})
	var zcenters: Dictionary = doll.get("zone_centers", {})
	var zsolid: Dictionary = doll.get("zone_solid", {})
	var picked_sec := str(called.get("sec", ""))
	var sec_lh := _text_h(f_med, 17.0)
	var sec_hh := _text_h(f_num, 17.0)
	var sec_bottom := {}
	for i in 3:
		var zk: String = Sections.KEYS[i]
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
		var sinfo: Dictionary = secs_arr[i] if i < secs_arr.size() else {}
		var lost := bool(sinfo.get("lost", false))
		var frac := clampf(float(sinfo.get("fraction", 1.0)), 0.0, 1.0)
		var ok := bool(called_map.get(zk, {}).get("ok", not lost))
		var clickable := can_call and ok and not lost
		var lab := zk.to_upper()
		var lw := _width(lab, f_med, 17.0)
		var hp_str := ""
		if sinfo.has("hp") and sinfo.has("max") and int(sinfo["max"]) > 0:
			var sh_i := maxi(0, int(sinfo["hp"]))
			var sm_i := int(sinfo["max"])
			if lost or sh_i <= 0:
				hp_str = "0"
			elif sh_i >= sm_i:
				hp_str = "%d" % sh_i
			else:
				hp_str = "%d/%d" % [sh_i, sm_i]
		var hw := _width(hp_str, f_num, 17.0) if hp_str != "" else 0.0
		var gap_v := px(1)
		var block_w := maxf(lw, hw)
		var block_h := (sec_lh + gap_v + sec_hh) if hp_str != "" else sec_lh

		var center_pt := zr.get_center()
		if zcenters.has(zk):
			var zc: Vector2 = zcenters[zk]
			center_pt = Vector2(img_r.position.x + img_r.size.x * zc.x, img_r.position.y + img_r.size.y * zc.y)
		var min_bx := maxf(hull_r.position.x + px(6), zr.position.x + px(4))
		var max_bx := minf(hull_r.end.x - block_w - px(6), zr.end.x - block_w - px(4))
		var bx := roundf(clampf(center_pt.x - block_w * 0.5, min_bx, maxf(min_bx, max_bx)))
		var fit_hull_y := hull_r.size.y >= block_h + px(4)
		var min_by := maxf(_doll_band.position.y + px(2), hull_r.position.y + px(1)) if fit_hull_y else (_doll_band.position.y + px(2))
		var max_by := minf(_doll_band.end.y - block_h - px(2), hull_r.end.y - block_h - px(1)) if fit_hull_y else (_doll_band.end.y - block_h - px(2))
		var by := roundf(clampf(center_pt.y - block_h * 0.5, min_by, maxf(min_by, max_by)))

		var roomy := block_w + px(12) <= zr.size.x and block_h + px(8) <= zr.size.y
		var use_plate := lost or picked_sec == zk or frac < 0.999 or not bool(zsolid.get(zk, false)) or not roomy
		var lcol: Color
		var hcol: Color
		var lbg: Color
		if picked_sec == zk:
			lcol = EMBER
			hcol = TEXT
			lbg = H5.DECK_BASE
		elif lost:
			lcol = TEXT
			hcol = DMG
			lbg = H5.DECK_BASE
		elif use_plate:
			lcol = TEXT
			hcol = EMBER if frac < 0.999 else TEXT2
			lbg = H5.DECK_BASE
		else:
			lcol = H5.SEC_INK
			hcol = H5.SEC_INK
			lbg = H5.SEC_INTACT

		var plate_r := Rect2(bx - px(5), by - px(2), block_w + px(10), block_h + px(4))
		if use_plate:
			_section_plates.append(plate_r)
		var lx := roundf(bx + (block_w - lw) * 0.5)
		_add_item(lx, by, lab, f_med, 17.0, lcol, "section", lbg, false)
		if hp_str != "":
			var hx := roundf(bx + (block_w - hw) * 0.5)
			_add_item(hx, roundf(by + sec_lh + gap_v), hp_str, f_num, 17.0, hcol, "section_hp", lbg, false)
		sec_bottom[zk] = maxf(zr.end.y, plate_r.end.y)
		var tip := _section_tip(zk, sinfo, called, ok)
		hits.append({"r": zr.merge(plate_r), "act": "called" if clickable else "", "arg": zk, "tip": tip})

	cur_y = maxf(_doll_band.end.y, hull_r.end.y)

	# 3. Called-shot crit badge anchored flush to the bottom edge of the orange called-section bracket (never top-right!)
	if picked_sec != "" and not called.is_empty() and section_rects.has(picked_sec):
		var sr: Rect2 = section_rects[picked_sec]
		var sec_idx := Sections.KEYS.find(picked_sec)
		var picked_info: Dictionary = secs_arr[sec_idx] if sec_idx >= 0 and sec_idx < secs_arr.size() else {}
		var called_label := picked_sec.to_upper()
		if picked_info.has("hp") and picked_info.has("max") and int(picked_info["max"]) > 0:
			called_label = "%s %d/%d" % [picked_sec.to_upper(), int(picked_info["hp"]), int(picked_info["max"])]
		var crit_txt := "+%d%% crit" % int(called.get("crit", 0))
		var bw := _width(crit_txt, f_num, 17.0) + px(14)
		var bh := ceilf(_text_h(f_num, 17.0)) + px(4)
		var bx := roundf(clampf(sr.get_center().x - bw * 0.5, well_x + px(8), well_x + well_w - px(8) - bw))
		var by := roundf(maxf(sr.end.y + px(4), float(sec_bottom.get(picked_sec, sr.end.y)) + px(3)))
		called_badge_rect = Rect2(bx, by, bw, bh)
		_add_item(bx + px(7), by + roundf((bh - _text_h(f_num, 17.0)) * 0.5), crit_txt, f_num, 17.0, EMBER, "called_mod", H5.DECK_BASE)
		hits.append({"r": called_badge_rect, "act": "", "arg": null,
			"tip": "%s: hull hits aim here, +%d%% crit. The -%d%% aim is already in every hit chance." % [
				called_label, int(called.get("crit", 0)), int(called.get("aim", 0))]})
		cur_y = maxf(cur_y, called_badge_rect.end.y) + px(6)
	else:
		cur_y += px(4)

	# 4. Compact HULL readout tucked inside the bottom edge of the same visual frame (zero separate stat bars below!)
	var hull_band_h := px(28)
	hull_footer_rect = Rect2(well_x + px(8), cur_y + px(2), well_w - px(16), hull_band_h)
	var hl_fk: Dictionary = forecast.get("hull", {})
	var hty_med := hull_footer_rect.position.y + roundf((hull_band_h - _text_h(f_med, 17.0)) * 0.5)
	var hty_num := hull_footer_rect.position.y + roundf((hull_band_h - _text_h(f_num, 17.0)) * 0.5)
	var hty_fig := hull_footer_rect.position.y + roundf((hull_band_h - _text_h(f_num, FIG)) * 0.5)
	var hx_cur := hull_footer_rect.position.x + px(4)
	hx_cur += _add_item(hx_cur, hty_med, "HULL", f_med, 17.0, TEXT2, "label", H5.WELL_BASE) + px(8)
	var hull_fig := "%s/%s" % [Campaign.hull_text(hp), Campaign.hull_text(mx)]
	var hull_col := DMG if hp / mx < 0.35 else TEXT
	hx_cur += _add_item(hx_cur, hty_num, hull_fig, f_num, 17.0, hull_col, "figure", H5.WELL_BASE)
	if not hl_fk.is_empty():
		var h_arrow_w := px(T3.MARK_SIZE)
		_hull_arrow = Vector2(roundf(hx_cur + px(6) + h_arrow_w * 0.5), roundf(hull_footer_rect.get_center().y))
		hx_cur += px(6) + h_arrow_w + px(6)
		var h_post_col := DMG if float(hl_fk.after) <= 0.0 else TEXT
		_add_item(hx_cur, hty_fig, "%d" % int(hl_fk.after), f_num, FIG, h_post_col, "post", H5.WELL_BASE)
		var h_word := str(hl_fk.word)
		if h_word != "":
			var wf := f_name if h_word == "DESTROYED" else f_med
			var wy := hull_footer_rect.position.y + roundf((hull_band_h - _text_h(wf, 17.0)) * 0.5)
			_add_right(hull_footer_rect.end.x - px(4), wy, h_word, wf, 17.0, DMG, "forecast_word", H5.WELL_BASE)
	var hull_tip := _meter_tip("hull", hp, mx) + (_forecast_tip("hull", hl_fk) if not hl_fk.is_empty() else "")
	hits.append({"r": hull_footer_rect, "act": "", "arg": null, "tip": hull_tip})

	_well_rect = Rect2(well_x, well_y, well_w, ceilf(hull_footer_rect.end.y + px(6) - well_y))
	y = _well_rect.end.y + px(6)

	var burn_line := str(pinned_data.get("burn_line", ""))
	if burn_line != "":
		_add_item(pad, y + px(2), _trim(burn_line, f_med, 17.0, inner_w), f_med, 17.0, TEXT2)
		y += ceilf(_text_h(f_med, 17.0)) + px(4)

	# --- Weapon rows: list ONLY weapons that can actually fire (no "+N out of arc" line).
	# Trait icon sits inline beside the weapon name; full trait explanation lives on hover tooltip only.
	var wodds: Array = pinned_data.get("weapon_odds", [])
	var fireable: Array[Dictionary] = []
	var idle_reasons := PackedStringArray()
	for wo: Dictionary in wodds:
		if bool(wo.get("ready_fire", int(wo.get("hit", -1)) >= 0)):
			fireable.append(wo)
		else:
			var wlabel_i := str(wo.get("name", ""))
			var reason := str(wo.get("reason", "Cannot fire"))
			var arc_i := str(wo.get("arc", ""))
			var arc_tip_i := (" (Arc: %s)" % arc_i) if arc_i != "" else ""
			idle_reasons.append("%s: %s.%s" % [wlabel_i, reason, arc_tip_i])

	var row_h := px(ROW_H)
	var pct_right := pad + inner_w
	if not fireable.is_empty():
		y = _add_rule(y)
	var ic_sz := px(18)
	var ic_gap := px(4)
	for wo: Dictionary in fireable:
		var wlabel := str(wo.get("name", ""))
		var arc := str(wo.get("arc", ""))
		var arc_tip := ("\nArc: %s." % arc) if arc != "" else ""
		var hit_v := int(wo.get("hit", 0))
		var pct_str := "%d%%" % hit_v
		var is_best := bool(wo.get("best", false)) or bool(wo.get("armed", false))
		var row_icons: Array[String] = []
		var trait_words := PackedStringArray()
		if is_enemy and StringName(str(wo.get("sh_mark", ""))) == T3.MARK_FULL and shp > 0.0:
			row_icons.append("shield_pierce")
			trait_words.append("Pierces shields")
		if is_enemy and StringName(str(wo.get("arm_mark", ""))) == T3.MARK_FULL and int(pinned_data.get("arm", 0)) >= 20:
			row_icons.append("armor_pierce")
			trait_words.append("Ignores armour")
		var icons_w := (float(row_icons.size()) * (ic_sz + ic_gap) + px(6)) if not row_icons.is_empty() else 0.0
		var name_room := maxf(px(120), inner_w - _width(pct_str, f_num, FIG) - px(20) - icons_w)
		var ny := y + roundf((row_h - _text_h(f_med, 17.0)) * 0.5)
		var nw := _add_item(pad, ny, _trim(wlabel, f_med, 17.0, name_room), f_med, 17.0, TEXT, "weapon")
		for idx in row_icons.size():
			var ix := roundf(pad + nw + px(8) + float(idx) * (ic_sz + ic_gap))
			var iy := roundf(y + (row_h - ic_sz) * 0.5)
			weapon_icons.append({"kind": row_icons[idx], "rect": Rect2(ix, iy, ic_sz, ic_sz), "weapon": wlabel})
		_add_right(pct_right, y + roundf((row_h - _text_h(f_num, FIG)) * 0.5), pct_str, f_num, FIG, EMBER if is_best else TEXT, "weapon_pct")
		var tip_w := "%s: %d%% to hit" % [wlabel, hit_v]
		if wo.has("shots") and wo.has("dmg_mult"):
			tip_w += ", %d\u00d7%d" % [wo.shots, wo.dmg_mult]
		tip_w += " (about %d damage)." % int(wo.get("dmg", 0))
		if not trait_words.is_empty():
			tip_w += "\n" + " \u00b7 ".join(trait_words) + "."
		if is_enemy:
			tip_w += _mark_tip(wo)
		var why_txt := str(wo.get("why", ""))
		if why_txt != "":
			tip_w += "\n" + why_txt
		hits.append({"r": Rect2(pad, y, inner_w, row_h), "act": "", "arg": null, "tip": tip_w + arc_tip})
		y += row_h

	# --- Bottom Strip: Expected volley damage (when guns bear) OR LOS / No shot warning badge
	var los_blocked := bool(pinned_data.get("los_blocked", false))
	var los_text := str(pinned_data.get("los_text", ""))
	if is_enemy and bearing > 0:
		var exp_sh := int(pinned_data.get("exp_shields", 0))
		var exp_hl := int(pinned_data.get("exp_hull", 0))
		var total_dmg := exp_sh + exp_hl
		y = _add_rule(y)
		_add_item(pad, y + roundf((row_h - _text_h(f_med, 17.0)) * 0.5), "EXPECTED VOLLEY", f_med, 17.0, TEXT2, "volley")
		_add_right(pad + inner_w, y + roundf((row_h - _text_h(f_num, FIG)) * 0.5), "%d" % total_dmg, f_num, FIG, TEXT, "volley")
		var split := ("%d to shields, %d to hull." % [exp_sh, exp_hl]) if exp_sh > 0 else "All to hull."
		hits.append({"r": Rect2(pad, y, inner_w, row_h), "act": "", "arg": null, "tip": "Expected volley: %d damage. %s\n%s" % [total_dmg, split, _header_tip()]})
		y += row_h

	# --- RETURNS FIRE warning row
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
		y += row_h
	if is_enemy and (los_blocked or (bearing <= 0 and fireable.is_empty())):
		var warn_msg := los_text if los_text != "" else str(pinned_data.get("line", ""))
		if warn_msg == "" and not idle_reasons.is_empty():
			warn_msg = "\n".join(idle_reasons)
		elif warn_msg != "" and not idle_reasons.is_empty():
			warn_msg = _strip_bb(warn_msg) + "\n" + "\n".join(idle_reasons)
		elif warn_msg == "":
			warn_msg = "No line of sight"
		else:
			warn_msg = _strip_bb(warn_msg)
		var bar_h := px(30)
		y += px(6)
		_los_bar_rect = Rect2(pad, y, inner_w, bar_h)
		var text_x := _los_bar_rect.position.x + px(30)
		_add_item(text_x, _los_bar_rect.position.y + roundf((bar_h - _text_h(f_med, 17.0)) * 0.5),
			_trim("Line blocked" if los_blocked else "No shot", f_med, 17.0, inner_w - px(38)), f_med, 17.0, TEXT, "los", H5.LOS_BG)
		hits.append({"r": _los_bar_rect, "act": "", "arg": null, "tip": warn_msg})
		y = _los_bar_rect.end.y + px(4)

	pinned_card.size = Vector2(w, ceilf(y + pad))


# Issue 4030 R2: a thin rule between the card's blocks (state, guns, outcome), with even room above and below.
func _add_rule(y: float) -> float:
	rules.append(roundf(y + px(6)))
	return y + px(12)


func _arc_point(rect: Rect2, t: float) -> Vector2:
	var x := lerpf(rect.position.x, rect.end.x, t)
	var u := (t - 0.5) * 2.0
	var y := rect.position.y + rect.size.y * (u * u)
	return Vector2(x, y)


func _sample_arc(rect: Rect2, t0: float, t1: float, steps: int) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var n := maxi(2, steps)
	for i in range(n + 1):
		var t := lerpf(t0, t1, float(i) / float(n))
		pts.append(_arc_point(rect, t))
	return pts


func _draw_shield_arc(sa: Dictionary) -> void:
	if not bool(sa.get("show", false)):
		return
	var rect: Rect2 = sa["rect"]
	var now_f := clampf(float(sa.get("now", 0.0)), 0.0, 1.0)
	var after_raw := float(sa.get("after", -1.0))
	var after_f := clampf(after_raw, 0.0, now_f) if after_raw >= 0.0 else now_f
	# Subtle recessed track spanning the full shield dome
	pinned_card.draw_polyline(_sample_arc(rect, 0.0, 1.0, 36), Color(GLACIER, 0.22), maxf(1.5, px(2.0)), true)
	# Glowing solid Glacier fill for remaining shield after hit
	if after_f > 0.005:
		var seg_steps := maxi(6, int(ceil(after_f * 36.0)))
		var keep_pts := _sample_arc(rect, 0.0, after_f, seg_steps)
		pinned_card.draw_polyline(keep_pts, Color(GLACIER, 0.20), maxf(6.0, px(8.0)), true)
		pinned_card.draw_polyline(keep_pts, Color(GLACIER, 0.42), maxf(3.5, px(4.5)), true)
		pinned_card.draw_polyline(keep_pts, GLACIER, maxf(2.0, px(2.4)), true)
	# Dashed dimmed Glacier segment for projected shield loss
	if now_f - after_f > 0.005:
		var dash_t := 0.036
		var gap_t := 0.024
		var cur := after_f
		var loss_col := Color(GLACIER, 0.58)
		var loss_w := maxf(2.0, px(2.4))
		while cur < now_f - 0.004:
			var nxt := minf(now_f, cur + dash_t)
			pinned_card.draw_polyline(_sample_arc(rect, cur, nxt, 4), loss_col, loss_w, true)
			cur = nxt + gap_t
	# Integrated compact SH pill cradling the apex of the shield arc
	var pill_r: Rect2 = sa["pill_rect"]
	if pill_r.has_area():
		pinned_card.draw_rect(pill_r, H5.DECK_BASE, true)
		pinned_card.draw_rect(pill_r, Color(GLACIER, 0.55), false, maxf(1.0, px(1.2)))
	var arrow_pt: Vector2 = sa.get("arrow", Vector2.ZERO)
	if arrow_pt != Vector2.ZERO:
		_draw_arrow(arrow_pt, GLACIER)


func _draw_pinned_card() -> void:
	if pinned_data.is_empty():
		return
	var r := Rect2(Vector2.ZERO, pinned_card.size)
	pinned_card.draw_style_box(H5.card_box(), r)

	var pad := px(12)
	var inner_w := r.size.x - pad * 2.0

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

	# Unified Ship Visual Frame: recessed well, shield arc, paper-doll silhouette, section plates, crit badge, hull footer.
	pinned_card.draw_style_box(H5.well_box(), _well_rect)
	_draw_shield_arc(shield_arc)
	_draw_paper_doll(_doll_band)
	for pr: Rect2 in _section_plates:
		if pr.has_area():
			pinned_card.draw_style_box(H5.section_plate_box(), pr)
	if called_badge_rect.has_area():
		pinned_card.draw_rect(called_badge_rect, H5.DECK_BASE, true)
		pinned_card.draw_rect(called_badge_rect, EMBER, false, maxf(1.2, px(1.4)))
	if hull_footer_rect.has_area():
		var hline_y := roundf(hull_footer_rect.position.y - px(2))
		pinned_card.draw_line(Vector2(_well_rect.position.x + px(8), hline_y),
			Vector2(_well_rect.end.x - px(8), hline_y), Color(TEXT3, 0.30), maxf(1.0, px(1)))
		if _hull_arrow != Vector2.ZERO:
			_draw_arrow(_hull_arrow, T3.colour(&"text_quiet"))

	# Inline weapon trait icons (e.g. shield pierce / armour pierce; explanations live on hover tooltip).
	for wi: Dictionary in weapon_icons:
		var itex := H5.trait_icon(str(wi.kind))
		if itex != null:
			pinned_card.draw_texture_rect(itex, wi.rect, false, Color.WHITE)

	# RETURNS FIRE warning shape.
	for wp: Vector2 in warns:
		T3.draw_warn(pinned_card, wp, k)

	# Thin block divider rules.
	for ry: float in rules:
		pinned_card.draw_line(Vector2(pad, ry), Vector2(pad + inner_w, ry), Color(TEXT3, 0.45), maxf(1.0, px(1)))

	# LOS warning strip background + icon.
	if _los_bar_rect.has_area():
		pinned_card.draw_style_box(H5.los_box(), _los_bar_rect)
		var warn_ic := H5.icon_tex("warn")
		if warn_ic != null:
			var ws := px(18)
			pinned_card.draw_texture_rect(warn_ic, Rect2(_los_bar_rect.position.x + px(8), _los_bar_rect.position.y + roundf((_los_bar_rect.size.y - ws) * 0.5), ws, ws), false, TEXT)

	# Draw all text items on top.
	for it in items:
		var p := Vector2(float(it.x), float(it.y) + float(it.asc))
		var fs := int(px(float(it.size)))
		pinned_card.draw_string(it.f, p, it.t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, it.col)


# A forecast arrow drawn as geometry (the HUD's Barlow faces have no arrow glyph): a shaft and a two-stroke head.
func _draw_arrow(c: Vector2, col: Color) -> void:
	var h := px(T3.MARK_SIZE) * 0.5
	var w := T3.wave_stroke(k)
	pinned_card.draw_line(c - Vector2(h * 0.8, 0.0), c + Vector2(h * 0.7, 0.0), col, w, true)
	pinned_card.draw_polyline(PackedVector2Array([c + Vector2(h * 0.2, -h * 0.5), c + Vector2(h * 0.75, 0.0),
		c + Vector2(h * 0.2, h * 0.5)]), col, w, true)


func _draw_paper_doll(band_r: Rect2) -> void:
	var code := str(pinned_data.get("code", ""))
	var dlay := _compute_doll_layout(band_r, code)
	var doll: Dictionary = dlay["doll"]
	if doll.is_empty():
		return
	var img_r: Rect2 = dlay["img_r"]

	# 1. Three hull zones clipped to the ship's top-down real silhouette (intact bone, damaged amber, broken breach hatch).
	var secs_arr: Array = pinned_data.get("sections", [])
	var zones: Dictionary = doll.get("zones", {})
	var broken: Dictionary = doll.get("broken", {})
	var keys := Sections.KEYS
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

	# 2. Hover reticle & active called-shot angular corner brackets tightly framing the hull section.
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
	var cls := str(pinned_data.get("cls", ""))
	var s := "%s%s\nHull %s / %s" % [str(pinned_data.get("name", "")), (", " + cls) if cls != "" else "", Campaign.hull_text(hp), Campaign.hull_text(mx)]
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
	s += "\nArmour %d%% (cuts hull damage), evasion %d (cuts hit chance): every hit chance and damage figure here counts both." % [
		int(pinned_data.get("arm", 0)), int(pinned_data.get("ev", 0))]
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
