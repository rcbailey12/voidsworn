extends Control
## H6-B floating target info layer (R570, issue 3350):
## Stage 1: compact hover readout beside any hovered ship (hull, shield, best hit %, Click to pin).
## Stage 2: pinned full target card beside one ship with real-silhouette paper-doll,
## latest section damage, Glacier shield bar (zero circular halos), armour/evasion chips,
## per-weapon hit % bars, clickable PROW/MID/ENG called-shot aiming, and a visible Close button.

signal close_requested(ship_id: String)
signal called_selected(section_id: String)
signal hover_tip(bb: String, at: Vector2)

const GS := preload("res://ui/theme/glass_shell.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")
const Brand := preload("res://ui/battle/brand.gd")
const Campaign := preload("res://campaign/campaign.gd")

const EMBER := GS.MAP_EMBER
const TEXT := GS.TEXT
const TEXT2 := GS.TEXT2
const TEXT3 := GS.TEXT3
const NEM := GS.NEM
const GLACIER := GS.GLACIER
const DMG := GS.HULL_LOW

var k := 1.0
var hover_data := {}
var hover_anchor := Vector2.ZERO
var pinned_data := {}
var pinned_anchor := Vector2.ZERO
var pinned_id := ""

var hover_pill: Control
var pinned_card: Control
var _blockers: Array = []

var f_name: Font
var f_body: Font
var f_med: Font
var f_num: Font

# Exposed for readability & headless tests.
var items: Array[Dictionary] = []
var hits: Array[Dictionary] = []
var close_rect := Rect2()
var section_rects := {}   # "prow" | "mid" | "eng" -> Rect2 in pinned_card local coords
var _hover_hit := -1
var _pressed_act := ""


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
	pinned_card.mouse_exited.connect(func() -> void:
		_hover_hit = -1
		_pressed_act = ""
		pinned_card.mouse_default_cursor_shape = Control.CURSOR_ARROW
		pinned_card.queue_redraw()
		hover_tip.emit("", Vector2.ZERO))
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


func set_hover_ship(data: Dictionary, anchor: Vector2) -> void:
	hover_data = data
	hover_anchor = anchor
	_sync_visibility()
	_rebuild_layout()


func clear_hover() -> void:
	if hover_data.is_empty():
		return
	hover_data = {}
	hover_anchor = Vector2.ZERO
	_sync_visibility()
	queue_redraw()


func set_pinned_ship(data: Dictionary, anchor: Vector2) -> void:
	if data.is_empty():
		unpin()
		return
	pinned_data = data
	pinned_id = str(data.get("id", ""))
	pinned_anchor = anchor
	_sync_visibility()
	_rebuild_layout()


func update_anchors(pinned_at: Vector2, hovered_at: Vector2, blockers: Array, vs: Vector2) -> void:
	if pinned_id != "" and pinned_at.is_finite():
		pinned_anchor = pinned_at
	if not hover_data.is_empty() and hovered_at.is_finite():
		hover_anchor = hovered_at
	_blockers = blockers
	place(blockers, vs)


func unpin() -> void:
	var was := pinned_id
	pinned_data = {}
	pinned_id = ""
	_hover_hit = -1
	_pressed_act = ""
	items.clear()
	hits.clear()
	close_rect = Rect2()
	section_rects.clear()
	_sync_visibility()
	if was != "":
		hover_tip.emit("", Vector2.ZERO)
	queue_redraw()


func is_pinned() -> bool:
	return pinned_id != "" and not pinned_data.is_empty()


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
		hover_pill.visible = not hover_data.is_empty() and (hid == "" or hid != pinned_id)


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
	var gap := px(12)
	var area := Rect2(Vector2(margin, margin), viewport_size - Vector2(margin * 2.0, margin * 2.0))
	var taken: Array = blockers.duplicate()
	if pinned_card != null and pinned_card.visible:
		var pr := _place_rect(pinned_card.size, pinned_anchor, area, taken, gap, true)
		pinned_card.position = pr.position.round()
		taken.append(Rect2(pinned_card.position, pinned_card.size))
	if hover_pill != null and hover_pill.visible:
		var hr := _place_rect(hover_pill.size, hover_anchor, area, taken, gap, false)
		hover_pill.position = hr.position.round()
	queue_redraw()


func _place_rect(sz: Vector2, anchor: Vector2, area: Rect2, taken: Array, gap: float, prefer_right: bool) -> Rect2:
	var a := anchor
	if a == Vector2.ZERO:
		a = area.get_center()
	var offset := px(36 if prefer_right else 26)
	var candidates: Array[Vector2] = []
	if prefer_right:
		candidates = [
			Vector2(a.x + offset, a.y - sz.y * 0.45),
			Vector2(a.x - sz.x - offset, a.y - sz.y * 0.45),
			Vector2(a.x - sz.x * 0.5, a.y - sz.y - offset),
			Vector2(a.x - sz.x * 0.5, a.y + offset),
		]
	else:
		candidates = [
			Vector2(a.x - sz.x * 0.5, a.y - sz.y - offset),
			Vector2(a.x + offset, a.y - sz.y * 0.5),
			Vector2(a.x - sz.x - offset, a.y - sz.y * 0.5),
			Vector2(a.x - sz.x * 0.5, a.y + offset),
		]
	# Also generate shifted candidates clear of each blocker that intersects.
	var best_pos := Vector2.ZERO
	var best_cost := INF
	var least_pos := Vector2.ZERO
	var least_cover := INF
	var expanded: Array[Vector2] = candidates.duplicate()
	for base_p in candidates:
		var c := _clamp_to(base_p, sz, area)
		var cr := Rect2(c, sz)
		for b: Rect2 in taken:
			if cr.grow(gap * 0.5).intersects(b):
				expanded.append(Vector2(c.x, b.position.y - sz.y - gap))
				expanded.append(Vector2(c.x, b.end.y + gap))
				expanded.append(Vector2(b.position.x - sz.x - gap, c.y))
				expanded.append(Vector2(b.end.x + gap, c.y))
	for raw_p in expanded:
		var p := _clamp_to(raw_p, sz, area)
		var r := Rect2(p, sz)
		var cover := 0.0
		for b: Rect2 in taken:
			cover += r.grow(gap * 0.25).intersection(b).get_area()
		var dist := r.get_center().distance_to(a)
		if cover <= 0.01:
			if dist < best_cost:
				best_cost = dist
				best_pos = p
		elif cover < least_cover or (is_equal_approx(cover, least_cover) and dist < best_cost):
			least_cover = cover
			least_pos = p
	return Rect2(best_pos if best_cost < INF else least_pos, sz)


func _clamp_to(p: Vector2, sz: Vector2, area: Rect2) -> Vector2:
	var max_x := maxf(area.position.x, area.end.x - sz.x)
	var max_y := maxf(area.position.y, area.end.y - sz.y)
	return Vector2(clampf(p.x, area.position.x, max_x), clampf(p.y, area.position.y, max_y))


func _draw() -> void:
	# Subtle crisp leader line tying the floating readout/card to its ship anchor.
	if hover_pill != null and hover_pill.visible and hover_anchor != Vector2.ZERO:
		_draw_leader(hover_pill.get_rect(), hover_anchor, Color(TEXT2, 0.55))
	if pinned_card != null and pinned_card.visible and pinned_anchor != Vector2.ZERO:
		_draw_leader(pinned_card.get_rect(), pinned_anchor, Color(EMBER, 0.65))


func _draw_leader(card_r: Rect2, anchor: Vector2, col: Color) -> void:
	if card_r.has_point(anchor):
		return
	var edge_pt := Vector2(
		clampf(anchor.x, card_r.position.x + px(16), card_r.end.x - px(16)),
		clampf(anchor.y, card_r.position.y + px(16), card_r.end.y - px(16)))
	if edge_pt.distance_to(anchor) < px(8) or edge_pt.distance_to(anchor) > px(360):
		return
	draw_line(edge_pt, anchor, Color(GS.INK, 0.8), maxf(2.0, px(3)))
	draw_line(edge_pt, anchor, col, maxf(1.0, px(1.5)))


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
	segs.append({"t": "%s/%s" % [Campaign.hull_text(hp), Campaign.hull_text(mx)], "f": f_num, "fs": 17.0, "col": hull_col})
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
	segs.append({"t": "Click to pin", "f": f_body, "fs": 17.0, "col": TEXT2})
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

func _add_item(x: float, y: float, s: String, f: Font, fs: float, col: Color, role := "") -> float:
	if s == "":
		return 0.0
	var n := int(px(fs))
	var w := _width(s, f, fs)
	var face := "BigShoulders" if f == f_name else ("AzeretMono" if f == f_num else "Barlow")
	items.append({"t": s, "x": x, "y": y, "w": w, "h": _text_h(f, fs), "asc": f.get_ascent(n), "size": fs,
		"f": f, "face": face, "col": col, "role": role})
	return w


func _add_right(x: float, y: float, s: String, f: Font, fs: float, col: Color, role := "") -> float:
	return _add_item(x - _width(s, f, fs), y, s, f, fs, col, role)


func _layout_pinned_card() -> void:
	items.clear()
	hits.clear()
	section_rects.clear()
	close_rect = Rect2()
	if pinned_data.is_empty():
		return
	var pad := px(12)
	var w := px(468)
	var inner_w := w - pad * 2.0
	var y := pad

	# --- Header Row: Name (left) | Hull/Shield (right) | Pin + Close button (far right)
	var close_sz := px(32)
	close_rect = Rect2(w - pad - close_sz, y, close_sz, close_sz)
	hits.append({"r": close_rect, "act": "close", "arg": pinned_id,
		"tip": "Close target card (X, Esc, click empty space, or click ship again)"})

	var stats_right := close_rect.position.x - px(26)
	var hp := float(pinned_data.get("hp", 0))
	var mx := maxf(1.0, float(pinned_data.get("maxHp", 1)))
	var hp_text := "%s / %s" % [Campaign.hull_text(hp), Campaign.hull_text(mx)]
	var hull_col := DMG if hp / mx < 0.35 else TEXT
	var hp_w := _add_right(stats_right, y - px(1), hp_text, f_num, 17.0, hull_col, "figure")
	var sh_max := float(pinned_data.get("shMax", 0))
	var sh_w := 0.0
	if sh_max > 0.0:
		var shp := float(pinned_data.get("shp", 0))
		var sh_text := "%d / %d" % [roundi(shp), roundi(sh_max)]
		sh_w = _add_right(stats_right, y + px(19), sh_text, f_num, 17.0, GLACIER, "shield")
	var fig_w := maxf(hp_w, sh_w)

	var name_w := maxf(px(120), stats_right - fig_w - pad - px(12))
	var nm := str(pinned_data.get("name", "")).to_upper()
	var name_fs := 30.0
	while name_fs > 28.0 and _width(nm, f_name, name_fs) > name_w:
		name_fs -= 1.0
	var name_col := NEM if bool(pinned_data.get("nem", false)) else TEXT
	_add_item(pad, y, _trim(nm, f_name, name_fs, name_w), f_name, name_fs, name_col, "name")
	hits.append({"r": Rect2(pad, y, name_w, px(36)), "act": "", "arg": null, "tip": _header_tip()})

	y += px(42)

	# --- Middle Row: Left clickable paper-doll well | Right Armour/Evasion chips + Called modifiers
	var chip_col_w := px(138)
	var well_w := inner_w - chip_col_w - px(10)
	var well_h := px(124)
	var well_r := Rect2(pad, y, well_w, well_h)
	var chip_x := well_r.end.x + px(10)

	# Paper-doll section hitboxes inside well_r (PROW / MID / ENG), keeping room at bottom for Glacier shield bar.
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

	var has_shields := sh_max > 0.0
	var doll_h := well_h - (px(44) if has_shields else px(14))
	var zone_pad_x := px(10)
	var zone_w := (well_w - zone_pad_x * 2.0) / 3.0
	var picked_sec := str(called.get("sec", ""))
	for i in 3:
		var zk: String = order[i]
		var zr := Rect2(well_r.position.x + zone_pad_x + zone_w * i, well_r.position.y + px(6), zone_w, doll_h)
		section_rects[zk] = zr
		var sinfo: Dictionary = sec_by_key.get(zk, {})
		var lost := bool(sinfo.get("lost", false))
		var ok := bool(called_map.get(zk, {}).get("ok", not lost))
		var clickable := can_call and ok and not lost
		var lab := zk.to_upper()
		var lw := _width(lab, f_med, 17.0)
		var lx := roundf(zr.get_center().x - lw * 0.5)
		var ly := roundf(zr.get_center().y - _text_h(f_med, 17.0) * 0.5)
		var lcol := EMBER if picked_sec == zk else (TEXT if not lost else TEXT2)
		_add_item(lx, ly, lab, f_med, 17.0, lcol, "section")
		var tip := _section_tip(zk, sinfo, called, ok)
		hits.append({"r": zr, "act": "called" if clickable else "", "arg": zk, "tip": tip})

	# Glacier shield bar readout directly under the silhouette (R570: zero circles or shield halos).
	if has_shields:
		var shp := float(pinned_data.get("shp", 0))
		var sh_arr: Array = pinned_data.get("sh", [])
		var prow_catch := int(sh_arr[0]) if sh_arr.size() > 0 else 0
		var sh_label := ""
		if shp <= 0.0:
			sh_label = "Shields down"
		elif prow_catch > 0:
			sh_label = "Prow %d" % prow_catch
		else:
			sh_label = "Shield %d/%d" % [roundi(shp), roundi(sh_max)]
		var sh_lw := _width(sh_label, f_num, 17.0)
		var sh_lx := roundf(well_r.get_center().x - sh_lw * 0.5)
		var sh_ly := well_r.end.y - px(40)
		_add_item(sh_lx, sh_ly, sh_label, f_num, 17.0, GLACIER if shp > 0.0 else TEXT2, "shield")

	# Right column: Armor & Evasion icon chips + Called-shot aim/crit pills.
	var chip_h := px(32)
	var arm_r := Rect2(chip_x, y, chip_col_w, chip_h)
	var arm_val := int(pinned_data.get("arm", 0))
	_add_right(arm_r.end.x - px(10), arm_r.position.y + roundf((chip_h - _text_h(f_num, 18.0)) * 0.5),
		"%d%%" % arm_val, f_num, 18.0, TEXT, "figure")
	hits.append({"r": arm_r, "act": "", "arg": null, "tip": "Armour: reduces hull damage taken by %d%%." % arm_val})

	var ev_r := Rect2(chip_x, y + chip_h + px(6), chip_col_w, chip_h)
	var ev_val := int(pinned_data.get("ev", 0))
	_add_right(ev_r.end.x - px(10), ev_r.position.y + roundf((chip_h - _text_h(f_num, 18.0)) * 0.5),
		str(ev_val), f_num, 18.0, TEXT, "figure")
	hits.append({"r": ev_r, "act": "", "arg": null, "tip": "Evasion: subtracts %d from incoming weapon hit chance." % ev_val})

	if not called.is_empty():
		var aim_cost := int(called.get("aim", 0))
		var crit_bonus := int(called.get("crit", 0))
		var mod_col := EMBER if picked_sec != "" else TEXT2
		var mod_y := ev_r.end.y + px(5)
		var mod_step := ceilf(_text_h(f_num, 17.0)) + px(1)
		_add_item(chip_x, mod_y, "-%d%% AIM" % aim_cost, f_num, 17.0, mod_col)
		_add_item(chip_x, mod_y + mod_step, "+%d%% CRIT" % crit_bonus, f_num, 17.0, mod_col)
		hits.append({"r": Rect2(chip_x, mod_y, chip_col_w, mod_step * 2.0), "act": "", "arg": null,
			"tip": "Called shot: hull hits target the chosen section (-%d%% aim, +%d%% crit). Click PROW, MID, or ENG on the hull; click again to clear." % [aim_cost, crit_bonus]})

	y = well_r.end.y + px(8)

	# --- Per-Weapon Hit % Row (for enemy targets with bearing guns)
	var wodds: Array = pinned_data.get("weapon_odds", [])
	var burn_line := str(pinned_data.get("burn_line", ""))
	if burn_line != "":
		_add_item(pad, y, _trim(burn_line, f_med, 17.0, inner_w), f_med, 17.0, TEXT2)
		y += ceilf(_text_h(f_med, 17.0)) + px(6)

	if not wodds.is_empty():
		var cols := mini(2, wodds.size())
		var row_h := px(26)
		var cell_w := (inner_w - px(8) * (cols - 1)) / cols
		for i in wodds.size():
			var wo: Dictionary = wodds[i]
			var cx := pad + (i % cols) * (cell_w + px(8))
			var cy := y + floori(float(i) / cols) * row_h
			var pct_str := "%d%%" % int(wo.get("hit", 0))
			var pct_w := _width(pct_str, f_num, 17.0)
			var bar_w := px(44)
			var name_room := maxf(px(40), cell_w - pct_w - bar_w - px(14))
			var wlabel := _short_weapon_name(str(wo.get("name", "")))
			var is_best := bool(wo.get("best", false)) or bool(wo.get("armed", false))
			_add_item(cx, cy, _trim(wlabel, f_med, 17.0, name_room), f_med, 17.0, TEXT)
			_add_right(cx + cell_w, cy, pct_str, f_num, 17.0, EMBER if is_best else TEXT)
			hits.append({"r": Rect2(cx, cy, cell_w, row_h), "act": "", "arg": null,
				"tip": "%s: %d%% to hit (about %d damage)." % [str(wo.get("name", "")), int(wo.get("hit", 0)), int(wo.get("dmg", 0))]})
		y += ceili(float(wodds.size()) / cols) * row_h + px(6)

	# --- Bottom Strip: LOS / out-of-reach warning badge OR expected volley damage
	var bearing := int(pinned_data.get("bearing", 0))
	var los_blocked := bool(pinned_data.get("los_blocked", false))
	var los_text := str(pinned_data.get("los_text", ""))
	if is_enemy and (los_blocked or bearing <= 0):
		var warn_msg := los_text if los_text != "" else str(pinned_data.get("line", "No weapon bears"))
		if warn_msg == "":
			warn_msg = "No weapon bears"
		warn_msg = _strip_bb(warn_msg)
		var bar_h := px(30)
		var bar_r := Rect2(pad, y, inner_w, bar_h)
		var text_x := bar_r.position.x + px(30)
		_add_item(text_x, bar_r.position.y + roundf((bar_h - _text_h(f_med, 17.0)) * 0.5),
			_trim(warn_msg, f_med, 17.0, inner_w - px(38)), f_med, 17.0, TEXT)
		hits.append({"r": bar_r, "act": "", "arg": null, "tip": warn_msg})
		y = bar_r.end.y + px(8)
	elif is_enemy and bearing > 0:
		var exp_sh := int(pinned_data.get("exp_shields", 0))
		var exp_hl := int(pinned_data.get("exp_hull", 0))
		var total_dmg := exp_sh + exp_hl
		var bar_h := px(26)
		if exp_sh > 0:
			var prefix := "About %d dmg: " % total_dmg
			var pw := _add_item(pad, y, prefix, f_num, 17.0, TEXT2)
			var sh_part := "%d shield" % exp_sh
			var sw := _add_item(pad + pw, y, sh_part, f_num, 17.0, GLACIER, "shield")
			_add_item(pad + pw + sw, y, ", %d hull" % exp_hl, f_num, 17.0, TEXT)
		else:
			_add_item(pad, y, "About %d dmg, all to hull" % total_dmg, f_num, 17.0, TEXT)
		hits.append({"r": Rect2(pad, y, inner_w, bar_h), "act": "", "arg": null, "tip": _header_tip()})
		y += bar_h + px(6)
	else:
		var cls_line := str(pinned_data.get("cls", ""))
		if cls_line != "":
			_add_item(pad, y, _trim(cls_line, f_body, 17.0, inner_w), f_body, 17.0, TEXT2)
			y += ceilf(_text_h(f_body, 17.0)) + px(6)

	# Visible close-path cue strip (R570: X, Esc, empty space, or second click on same ship).
	var close_hint := "Close: X · Esc · click ship or space"
	_add_item(pad, y, _trim(close_hint, f_body, 17.0, inner_w), f_body, 17.0, TEXT2, "close_hint")
	y += ceilf(_text_h(f_body, 17.0)) + px(6)

	pinned_card.size = Vector2(w, ceilf(y + px(2)))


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

	# Visible Close button (authored raised bevel + X icon).
	var close_hovered := _hover_hit >= 0 and _hover_hit < hits.size() and str(hits[_hover_hit].act) == "close"
	var close_state := "pressed" if _pressed_act == "close" else ("hover" if close_hovered else "normal")
	pinned_card.draw_style_box(H5.btn_box(close_state), close_rect)
	var close_tex := H5.icon_tex("close")
	if close_tex != null:
		var ic := px(16)
		var ic_r := Rect2(close_rect.get_center() - Vector2(ic, ic) * 0.5, Vector2(ic, ic))
		pinned_card.draw_texture_rect(close_tex, ic_r, false, EMBER if close_hovered else TEXT)

	# Middle row well + paper-doll + right stat chips.
	var mid_y := pad + px(42)
	var chip_col_w := px(138)
	var well_w := inner_w - chip_col_w - px(10)
	var well_h := px(124)
	var well_r := Rect2(pad, mid_y, well_w, well_h)
	pinned_card.draw_style_box(H5.well_box(), well_r)

	# Draw real-silhouette paper-doll and Glacier shield bar inside well_r (zero circles/rings).
	_draw_paper_doll(well_r, is_enemy)

	# Draw Armor and Evasion chips.
	var chip_x := well_r.end.x + px(10)
	var chip_h := px(32)
	var arm_r := Rect2(chip_x, mid_y, chip_col_w, chip_h)
	var ev_r := Rect2(chip_x, mid_y + chip_h + px(6), chip_col_w, chip_h)
	pinned_card.draw_style_box(H5.chip_box(), arm_r)
	pinned_card.draw_style_box(H5.chip_box(), ev_r)
	var ic_s := px(20)
	var arm_ic := H5.icon_tex("stat_armor")
	if arm_ic != null:
		pinned_card.draw_texture_rect(arm_ic, Rect2(arm_r.position.x + px(8), arm_r.position.y + roundf((chip_h - ic_s) * 0.5), ic_s, ic_s), false, TEXT)
	var ev_ic := H5.icon_tex("stat_evasion")
	if ev_ic != null:
		pinned_card.draw_texture_rect(ev_ic, Rect2(ev_r.position.x + px(8), ev_r.position.y + roundf((chip_h - ic_s) * 0.5), ic_s, ic_s), false, TEXT)

	# Per-weapon segmented odds bars.
	var y_after := well_r.end.y + px(8)
	if str(pinned_data.get("burn_line", "")) != "":
		y_after += ceilf(_text_h(f_med, 17.0)) + px(6)
	var wodds: Array = pinned_data.get("weapon_odds", [])
	if not wodds.is_empty():
		var cols := mini(2, wodds.size())
		var row_h := px(26)
		var cell_w := (inner_w - px(8) * (cols - 1)) / cols
		var seg_lit := H5.theme_tex("odds_seg_ember")
		var seg_empty := H5.theme_tex("odds_seg_empty")
		for i in wodds.size():
			var wo: Dictionary = wodds[i]
			var cx := pad + (i % cols) * (cell_w + px(8))
			var cy := y_after + floori(float(i) / cols) * row_h
			var pct := clampi(int(wo.get("hit", 0)), 0, 100)
			var pct_w := _width("%d%%" % pct, f_num, 17.0)
			var bar_x := cx + cell_w - pct_w - px(50)
			var bar_y := cy + px(6)
			var seg_w := px(7)
			var seg_h := px(10)
			var lit_count := clampi(roundi(float(pct) / 20.0), 0, 5)
			for s_i in 5:
				var sr := Rect2(bar_x + s_i * px(9), bar_y, seg_w, seg_h)
				var stex := seg_lit if s_i < lit_count else seg_empty
				if stex != null:
					pinned_card.draw_texture_rect(stex, sr, false)
		y_after += ceili(float(wodds.size()) / cols) * row_h + px(6)

	# LOS warning strip background + icon.
	var bearing := int(pinned_data.get("bearing", 0))
	var los_blocked := bool(pinned_data.get("los_blocked", false))
	if is_enemy and (los_blocked or bearing <= 0):
		var bar_r := Rect2(pad, y_after, inner_w, px(30))
		pinned_card.draw_style_box(H5.los_box(), bar_r)
		var warn_ic := H5.icon_tex("warn")
		if warn_ic != null:
			var ws := px(18)
			pinned_card.draw_texture_rect(warn_ic, Rect2(bar_r.position.x + px(8), bar_r.position.y + roundf((bar_r.size.y - ws) * 0.5), ws, ws), false, TEXT)

	# Section label high-contrast authored plates + all text items.
	for it in items:
		var p := Vector2(float(it.x), float(it.y) + float(it.asc))
		var fs := int(px(float(it.size)))
		if str(it.role) == "section":
			var bg_r := Rect2(float(it.x) - px(4), float(it.y) - px(1), float(it.w) + px(8), float(it.h) + px(2))
			pinned_card.draw_style_box(H5.section_plate_box(), bg_r)
		pinned_card.draw_string(it.f, p, it.t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, it.col)


func _draw_paper_doll(well_r: Rect2, flip_x: bool) -> void:
	var code := str(pinned_data.get("code", ""))
	var doll := H5.paper_doll(code, flip_x)
	if doll.is_empty():
		return
	var sh_max := float(pinned_data.get("shMax", 0))
	var shp := float(pinned_data.get("shp", 0))
	var has_shields := sh_max > 0.0
	var doll_h := well_r.size.y - (px(44) if has_shields else px(14))
	var inner := Rect2(well_r.position.x + px(8), well_r.position.y + px(6), well_r.size.x - px(16), doll_h)
	var aspect := float(doll.get("aspect", 3.0))
	var draw_w := inner.size.x
	var draw_h := draw_w / maxf(0.5, aspect)
	if draw_h > inner.size.y:
		draw_h = inner.size.y
		draw_w = draw_h * aspect
	var hull_r := Rect2(inner.get_center() - Vector2(draw_w, draw_h) * 0.5, Vector2(draw_w, draw_h))

	# 1. Three hull zones clipped to the ship's real silhouette (intact bone, damaged amber, broken breach hatch).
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
				pinned_card.draw_texture_rect(btex, hull_r, false)
		else:
			var ztex: Texture2D = zones.get(zk)
			if ztex != null:
				var col := H5.SEC_INTACT if frac >= 0.999 else H5.SEC_DAMAGED_BG.lerp(H5.SEC_DAMAGED, clampf(frac, 0.2, 1.0))
				pinned_card.draw_texture_rect(ztex, hull_r, false, col)

	# 2. Authored horizontal Glacier shield bar inside the well (R450: one shared pool, R570: no circle/halo).
	if has_shields:
		var bar_r := Rect2(well_r.position.x + px(10), well_r.end.y - px(16), well_r.size.x - px(20), px(10))
		pinned_card.draw_style_box(H5.shield_bar_track_box(), bar_r)
		if shp > 0.0:
			var sh_frac := clampf(shp / sh_max, 0.0, 1.0)
			var fill_w := maxf(px(6), roundf(bar_r.size.x * sh_frac))
			var fill_r := Rect2(bar_r.position, Vector2(minf(bar_r.size.x, fill_w), bar_r.size.y))
			pinned_card.draw_style_box(H5.shield_bar_fill_box(), fill_r)

	# 3. Hover reticle & active called-shot angular corner brackets on clickable sections.
	var called: Dictionary = pinned_data.get("called", {})
	var picked := str(called.get("sec", ""))
	var ret := H5.theme_tex("reticle_called")
	if _hover_hit >= 0 and _hover_hit < hits.size() and str(hits[_hover_hit].act) == "called":
		var hsec := str(hits[_hover_hit].arg)
		if hsec != picked and ret != null and section_rects.has(hsec):
			var hr: Rect2 = section_rects[hsec]
			pinned_card.draw_texture_rect(ret, hr.grow(-px(2)), false, Color(TEXT, 0.55))
	if picked != "" and ret != null and section_rects.has(picked):
		var sr: Rect2 = section_rects[picked]
		pinned_card.draw_texture_rect(ret, sr.grow(-px(2)), false, EMBER)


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


static func _short_weapon_name(full_name: String) -> String:
	var lower := full_name.to_lower()
	if "flank" in lower or "battery" in lower:
		return "Flank"
	if "lance" in lower:
		return "Lance"
	if "torp" in lower:
		return "Torpedo"
	if "flak" in lower:
		return "Flak"
	if "gauss" in lower or "rail" in lower:
		return "Gauss"
	var parts := full_name.split(" ", false)
	return parts[-1].capitalize() if not parts.is_empty() else full_name


static var _bb_re: RegEx = null   # not GPU: compiled text pattern


static func _strip_bb(t: String) -> String:
	if _bb_re == null:
		_bb_re = RegEx.create_from_string("\\[[^\\]]*\\]")
	return _bb_re.sub(t, "", true).strip_edges()
