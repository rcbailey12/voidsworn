extends Control
## H8-1 / H8-5 collapsible split-corner battle HUD deck, left fleet rail, corner plates, and floating log
## (R570, issues 3350 & 3370). Default is H8-1 compact corners; collapse switches to H8-5 micro corners
## with a single-row icon-only orders bar (names and hotkeys on hover).
## layout() builds the exact words, authored frames, silhouettes, icons and hit regions that _draw() paints.

signal act(name: String, arg: Variant)
signal hover_tip(bb: String, at: Vector2)

const GS := preload("res://ui/theme/glass_shell.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")
const Brand := preload("res://ui/battle/brand.gd")
const Campaign := preload("res://campaign/campaign.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const CaptainFace := preload("res://ui/captain_face.gd")

const EMBER := GS.MAP_EMBER
const TEXT := GS.TEXT
const TEXT2 := GS.TEXT2
const TEXT3 := GS.TEXT3
const NEM := GS.NEM
const GLACIER := GS.GLACIER
const DMG := GS.HULL_LOW

# H8-1 (expanded default) and H8-5 (collapsed micro) corner footprints at 1080p design height.
# Scaled from the review's 1376x768 targets (~286x122 / 286x106 / 286x118 -> 1080p) while holding
# RULEBOOK 9.4's 17 px text floor and 20 px glyph floor with the entire bottom center unobstructed.
const H8_1_SHIP_W := 428.0
const H8_1_SHIP_H := 174.0
const H8_1_RIGHT_W := 456.0
const H8_5_SHIP_W := 382.0
const H8_5_SHIP_H := 148.0
const H8_5_RIGHT_W := 388.0

const SHELF_H := H8_1_SHIP_H
const DECK_BOTTOM_PAD := 14.0
const DECK_GAP := 8.0
const COMPACT_MARGIN := 14.0
const MARGIN := 18.0
const RAIL_SLOT_H := 54.0
const RAIL_GAP := 5.0

const ORDER_SLOTS := ["brace", "ability", "rotl", "rotr", "command", "undo",
	"cancel", "ram", "board", "strike", "screen", "hunt", "role", "end", "next"]

var k := 1.0
var top := {}
var info := {}
var nem := {}
var rows: Array = []
var ship := {}
var playing := false   # issue 1708: an event is playing; the bottom deck steps aside until it ends
var target := {}       # kept for target_tip() and weapon odds / confirm verb context
var card := {}
var cmd := {}
var ask := {}
var log_lines: Array = []
var log_enabled := true
var log_collapsed := false
var log_follow_folded := false
var deck_collapsed := false   # false = H8-1 compact corners (default), true = H8-5 micro corners
var phase := {}
var retreat := {}
var detail_bb := ""

var items: Array[Dictionary] = []
var marks: Array[Dictionary] = []
var hits: Array[Dictionary] = []
var sheet_r := Rect2()        # bottom-left active ship card (H8-1 or H8-5)
var ship_r := Rect2()         # alias of bottom-left ship card rect
var weapons_r := Rect2()      # bottom-right upper weapons list panel
var orders_r := Rect2()       # bottom-right lower orders panel
var toggle_r := Rect2()       # deck collapse/expand button rect
var rail_r := Rect2()
var turn_r := Rect2()
var foe_r := Rect2()
var log_r := Rect2()
var comms_slot := Rect2()
var blockers: Array[Rect2] = []
var fleet_fit := {}
var fleet_page := 0
var _fleet_id := ""
var _dirty := true
var _hover := -1
var _pressed := {}

var f_name: Font
var f_body: Font
var f_med: Font
var f_num: Font


func reset_encounter() -> void:
	top = {}
	info = {}
	nem = {}
	rows = []
	ship = {}
	playing = false
	target = {}
	card = {}
	cmd = {}
	ask = {}
	log_lines = []
	phase = {}
	retreat = {}
	detail_bb = ""
	fleet_fit = {}
	fleet_page = 0
	_fleet_id = ""
	_hover = -1
	_pressed = {}
	_clear_layout()
	mark()


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	resized.connect(mark)
	mouse_exited.connect(func() -> void:
		_hover = -1
		queue_redraw()
		hover_tip.emit("", Vector2.ZERO))


func mark() -> void:
	_dirty = true
	queue_redraw()


func px(v: float) -> float:
	return roundf(v * k)


static var _tag_re: RegEx = null   # not GPU: compiled text patterns, built once
static var _key_re: RegEx = null   # not GPU: a compiled text pattern


static func plain(bb: String) -> String:
	if _tag_re == null:
		_tag_re = RegEx.create_from_string("\\[[^\\]]*\\]")
	return _tag_re.sub(bb, "", true).strip_edges()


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


func _text(x: float, y: float, s: String, f: Font, fs: float, col: Color, role := "", edge := false, backing := false) -> float:
	if s == "":
		return 0.0
	var n := int(px(fs))
	var w := _width(s, f, fs)
	var face := "BigShoulders" if f == f_name else ("AzeretMono" if f == f_num else "Barlow")
	items.append({"t": s, "x": x, "y": y, "w": w, "h": _text_h(f, fs), "asc": f.get_ascent(n), "size": fs,
		"f": f, "face": face, "col": col, "role": role, "edge": edge, "backing": backing})
	return w


func _right(x: float, y: float, s: String, f: Font, fs: float, col: Color, role := "") -> float:
	return _text(x - _width(s, f, fs), y, s, f, fs, col, role)


func _lines(s: String, f: Font, fs: float, w: float) -> PackedStringArray:
	var result := PackedStringArray()
	var line := ""
	for word in s.split(" ", false):
		var next := (line + " " + word).strip_edges()
		if not line.is_empty() and _width(next, f, fs) > w:
			result.append(line)
			line = word
		else:
			line = next
	if line != "":
		result.append(line)
	return result


func _paragraph(x: float, y: float, s: String, w: float, count: int, col := TEXT2) -> float:
	var lines := _lines(s, f_body, 17, w)
	for i in mini(count, lines.size()):
		var line := lines[i] + ("..." if i == count - 1 and lines.size() > count else "")
		_text(x, y, _trim(line, f_body, 17, w), f_body, 17, col)
		y += ceilf(_text_h(f_body, 17)) + px(2)
	return y


func item_rect(it: Dictionary) -> Rect2:
	return Rect2(it.x, it.y, it.w, it.h)


func _name(r: Rect2, s: String, fs: float, col := TEXT) -> void:
	var u := s.to_upper()
	while fs > 28 and _width(u, f_name, fs) > r.size.x:
		fs -= 1
	_text(r.position.x, r.position.y, _trim(u, f_name, fs, r.size.x), f_name, fs, col, "name")


func _rect(r: Rect2, col: Color) -> void:
	marks.append({"k": "rect", "r": r, "col": col})


func _line(a: Vector2, b: Vector2, col: Color, w := 1.0) -> void:
	marks.append({"k": "line", "a": a, "b": b, "col": col, "w": maxf(1.0, px(w))})


func _veil(r: Rect2, alpha: float, feather: Vector4) -> void:
	marks.append({"k": "veil", "r": r, "a": alpha, "f": feather})


func _panel(r: Rect2, kind: String, active := false, hit_ref := -1) -> void:
	marks.append({"k": "panel", "r": r, "style": kind, "active": active, "hit": hit_ref})


func _glyph(id: String, p: Vector2, s: float, col := TEXT, action := false) -> void:
	marks.append({"k": "glyph", "id": id, "r": Rect2(p, Vector2.ONE * px(s)), "col": col, "action": action})


func _tex(texture: Texture2D, r: Rect2, col := Color.WHITE) -> void:
	if texture != null:
		marks.append({"k": "tex", "tex": texture, "r": r, "col": col})


func _silhouette(code: String, r: Rect2, col: Color, health: float) -> void:
	if code != "":
		marks.append({"k": "ship", "id": code, "r": r, "col": col, "health": health})


func _hit(r: Rect2, name: String, arg: Variant = null, tip := "", primary := false) -> int:
	if name != "" or tip != "":
		hits.append({"r": r, "act": name, "arg": arg, "tip": tip, "primary": primary})
		return hits.size() - 1
	return -1


func mine_turn() -> bool:
	return str(top.get("turn", "")).begins_with("Your turn") and not enemy_turn()


func enemy_turn() -> bool:
	var kind := str(phase.get("kind", ""))
	return kind == "enemy" or (kind == "" and top.get("turn", "") == "Enemy turn")


func _is_nem(nm: String) -> bool:
	return nm != "" and str(nem.get("name", "")).ends_with(nm)


func _button_data(id: String) -> Dictionary:
	for b in card.get("buttons", []):
		if b.get("act") == id:
			return b
	return {}


static func _without_key(s: String) -> String:
	if _key_re == null:
		_key_re = RegEx.create_from_string("\\s+\\([A-Za-z0-9]+\\)$")
	return _key_re.sub(s, "")


func right_deck_top() -> float:
	ensure_layout()
	var top_y := sheet_r.position.y
	if weapons_r.has_area():
		top_y = minf(top_y, weapons_r.position.y)
	if orders_r.has_area():
		top_y = minf(top_y, orders_r.position.y)
	return top_y


func deck_rects() -> Array[Rect2]:
	ensure_layout()
	var out: Array[Rect2] = []
	if not playing:
		if ship_r.has_area():
			out.append(ship_r)
		if weapons_r.has_area():
			out.append(weapons_r)
		if orders_r.has_area():
			out.append(orders_r)
	return out


func _action() -> Dictionary:
	if not mine_turn() or not ask.is_empty():
		return {}
	var b := _button_data("confirm")
	if bool(b.get("on", false)):
		var label := _without_key(str(b.get("text", "")))
		var gun := str(target.get("gun", ""))
		var glyph := "move" if label.begins_with("Move") else "focus"
		if label.begins_with("Fire") and int(target.get("bearing", 0)) == 1 and gun != "":
			label = "Fire the " + gun
			glyph = Icons.weapon(str(target.get("kind", "")))
		# Only an executable plan has both a live confirm and a plan shortcut row (issue 3737: Confirm plan reads distinct).
		var planned: bool = not str(card.get("keys", "")).is_empty()
		var hint: String = str(card.get("hint", ""))
		return {"label": "Confirm plan" if planned else label, "act": "confirm", "glyph": glyph,
			"planned": planned, "tip": label + "\n" + hint if planned else hint + "\nEsc cancels."}
	var end_b := _button_data("end")
	if bool(end_b.get("on", false)):
		return {"label": _without_key(str(end_b.get("text", "End ship"))), "act": "end", "glyph": "end",
			"tip": str(end_b.get("tip", "Finish this ship's turn (Space)."))}
	if card.is_empty() and bool(top.get("end_on", false)) and top.get("end_text", "") == "End turn":
		return {"label": "End turn", "act": "end", "glyph": "end", "tip": "End your turn; the enemy moves."}
	var next_b := _button_data("next")
	if ship.is_empty() and bool(next_b.get("on", false)):
		return {"label": _without_key(str(next_b.get("text", "Next ship"))), "act": "next", "glyph": "next",
			"tip": str(next_b.get("tip", "Jump to the next ready ship (Tab)."))}
	return {}


func ensure_layout() -> void:
	if _dirty:
		layout()


func _clear_layout() -> void:
	items.clear()
	marks.clear()
	hits.clear()
	blockers.clear()
	comms_slot = Rect2()
	sheet_r = Rect2()
	ship_r = Rect2()
	weapons_r = Rect2()
	orders_r = Rect2()
	toggle_r = Rect2()
	rail_r = Rect2()
	turn_r = Rect2()
	foe_r = Rect2()
	log_r = Rect2()


func layout() -> void:
	if f_name == null:
		var faces := Brand.keel_faces()
		f_name = faces[0]
		f_body = faces[1]
		f_med = faces[2]
		f_num = faces[3]
	_clear_layout()
	# A startup or headless control can be too small even for the compact deck.
	var vs := size
	var min_width := px(640)
	if vs.x < min_width or vs.y < px(H8_1_SHIP_H + 80.0):
		vs = Vector2(1920, 1080) * k
	var compact := vs.x < px(1440)
	var pad := px(COMPACT_MARGIN if compact else MARGIN)
	var top_y := px(14 if compact else 18)
	var bottom_pad := px(DECK_BOTTOM_PAD)
	var usable := vs.x - 2.0 * pad

	# Compute H8-1 (default) or H8-5 (collapsed) split-corner footprints.
	var want_ship_w := px(H8_5_SHIP_W if deck_collapsed else H8_1_SHIP_W)
	var want_ship_h := px(H8_5_SHIP_H if deck_collapsed else H8_1_SHIP_H)
	var want_right_w := px(H8_5_RIGHT_W if deck_collapsed else H8_1_RIGHT_W)
	if compact:
		var max_side := floorf((usable - px(24)) * 0.48)
		want_ship_w = minf(want_ship_w, max_side)
		want_right_w = minf(want_right_w, max_side)

	var deck_bottom := vs.y - bottom_pad
	ship_r = Rect2(pad, deck_bottom - want_ship_h, want_ship_w, want_ship_h)
	sheet_r = ship_r   # kept while hidden too: tips, toasts, and camera framing stay clear of the bottom deck

	var rail_w := clampf(vs.x * (0.21 if compact else 0.145), px(224), px(268))
	if ask.get("kind") == "skill_target":
		_rect(Rect2(Vector2.ZERO, vs), GS.INK)
		_prompt(pad, top_y, minf(px(420), usable * 0.45))
		_fleet_rail(pad, top_y + px(210), rail_w, vs.y - top_y - px(230))
		_hover = hit_at(get_local_mouse_position()) if is_inside_tree() else -1
		_dirty = false
		return

	var foe_w := minf(px(430), usable * 0.45)
	turn_r = _turn_block(Rect2(pad, top_y, rail_w, 0))
	foe_r = _top_right(Rect2(vs.x - pad - foe_w, top_y, foe_w, 0))

	if playing and not enemy_turn():
		# issue 1708: while a player move or volley plays, the bottom deck steps aside so the scene has the screen.
		_log(vs.x - pad, ship_r.position.y - px(10), minf(px(480), usable * 0.52))
		_place_comms_slot(pad, top_y, rail_w, ship_r.position.y, vs)
		_hover = hit_at(get_local_mouse_position()) if is_inside_tree() else -1
		_dirty = false
		return

	# Reserve room above the ship card for captain trait / section losses so the left rail never overlaps them.
	var left_above := _left_strip_reserve(want_ship_w)
	var rail_y := turn_r.end.y + px(8)
	var rail_max_h := maxf(px(90), ship_r.position.y - left_above - rail_y - px(8))
	if not rows.is_empty():
		rail_r = _fleet_rail(pad, rail_y, rail_w, rail_max_h)
	else:
		fleet_fit = {"shown": 0, "total": 0}

	_place_comms_slot(pad, top_y, rail_w, ship_r.position.y - left_above, vs)

	# Bottom-left Ship Card (H8-1 or H8-5).
	if not ship.is_empty():
		_ship_card(ship_r)
		blockers.append(ship_r)
	else:
		# Empty ship state (e.g. "Pick a ship" or bare HUD fixture): keep ship_r valid without covering the board.
		var empty_say := plain(str(card.get("say", "")))
		if empty_say != "":
			_panel(ship_r, "deck")
			_paragraph(ship_r.position.x + px(12), ship_r.position.y + px(12), empty_say, ship_r.size.x - px(24), 4, TEXT2)
			blockers.append(ship_r)

	# Bottom-right stack: Orders panel snapped to bottom edge, Weapons panel stacked cleanly above it.
	var right_x := vs.x - pad - want_right_w
	if enemy_turn():
		_layout_enemy_right_stack(right_x, deck_bottom, want_right_w)
		var right_top := minf(ship_r.position.y, right_deck_top_raw())
		_log(vs.x - pad, right_top - px(10), minf(px(480), usable * 0.52))
		_ship_losses(ship_r.position.x, ship_r.position.y, ship_r.size.x, usable)
		_captain_card(ship_r.position.x, ship_r.position.y, ship_r.size.x)
		_hover = hit_at(get_local_mouse_position()) if is_inside_tree() else -1
		_dirty = false
		return

	var primary := _action()
	var orders_list: Array[Dictionary] = []
	if mine_turn() and ask.is_empty():
		orders_list = _collect_orders(primary)
	var has_orders_panel := not primary.is_empty() or not orders_list.is_empty() or not ship.is_empty()
	if has_orders_panel:
		var ord_h := _measure_orders_height(want_right_w, primary, orders_list)
		orders_r = Rect2(right_x, deck_bottom - ord_h, want_right_w, ord_h)
		_orders_panel(orders_r, primary, orders_list)
		blockers.append(orders_r)

	var weapons: Array = ship.get("weapons", [])
	if not weapons.is_empty():
		var w_h := _measure_weapons_height(weapons.size())
		var w_bottom := (orders_r.position.y - px(DECK_GAP)) if orders_r.has_area() else deck_bottom
		weapons_r = Rect2(right_x, w_bottom - w_h, want_right_w, w_h)
		_weapons_panel(weapons_r, weapons)
		blockers.append(weapons_r)

	# Floating overlays above the split corners (the bottom center stays 100% open).
	var log_bottom := minf(ship_r.position.y, right_deck_top_raw()) - px(10)
	_log(vs.x - pad, log_bottom, minf(px(480), usable * 0.52))
	_ship_losses(ship_r.position.x, ship_r.position.y, ship_r.size.x, usable)
	_captain_card(ship_r.position.x, ship_r.position.y, ship_r.size.x)
	_status_strip(ship_r.position.x, ship_r.position.y, ship_r.size.x)

	_hover = hit_at(get_local_mouse_position()) if is_inside_tree() else -1
	_dirty = false


func right_deck_top_raw() -> float:
	var top_y := sheet_r.position.y
	if weapons_r.has_area():
		top_y = minf(top_y, weapons_r.position.y)
	if orders_r.has_area():
		top_y = minf(top_y, orders_r.position.y)
	return top_y


func _left_strip_reserve(ship_w: float) -> float:
	var reserve := 0.0
	var losses: PackedStringArray = ship.get("section_losses", PackedStringArray())
	if not losses.is_empty():
		var lrows := PackedStringArray()
		for loss in losses:
			lrows.append_array(_lines(loss, f_body, 17, maxf(ship_w, px(340)) - px(16)))
		var line_h := ceilf(_text_h(f_body, 17)) + px(2)
		reserve += lrows.size() * line_h + px(22)
	var cap = ship.get("captain_data")
	if cap is Dictionary and not cap.is_empty() and not str(cap.get("trait_line", "")).is_empty():
		reserve += px(96)
	return reserve


func _place_comms_slot(pad: float, top_y: float, rail_w: float, left_bottom: float, vs: Vector2) -> void:
	var below_y := (rail_r.end.y if rail_r.has_area() else turn_r.end.y) + px(10)
	var slot_h := px(80)
	if below_y + slot_h + px(8) <= left_bottom:
		comms_slot = Rect2(pad, below_y, minf(px(400), maxf(rail_w, px(300))), slot_h)
	else:
		var beside_x := pad + rail_w + px(14)
		var beside_w := minf(px(400), maxf(px(220), foe_r.position.x - beside_x - px(14)))
		if beside_x + beside_w < vs.x and top_y + slot_h < left_bottom:
			comms_slot = Rect2(beside_x, top_y, beside_w, slot_h)


# ---------------------------------------------------------------- Corner Plates

func _turn_block(r: Rect2) -> Rect2:
	var pad := px(10)
	var x := r.position.x + pad
	var y := r.position.y + px(8)
	var w := r.size.x - pad * 2.0
	var box_mark := marks.size()
	var first_word := items.size()
	_panel(Rect2(), "card")

	_text(x, y, "ROUND %d" % int(top.get("round", 1)), f_body, 17, TEXT2)
	y += ceilf(_text_h(f_body, 17)) + px(1)

	var turn := str(top.get("turn", ""))
	if enemy_turn():
		turn = "ENEMY TURN"
	elif mine_turn():
		turn = "YOUR TURN"
	else:
		turn = turn.to_upper()
	var turn_fs := 28.0 if rows.is_empty() else 30.0
	while turn_fs > 28.0 and _width(turn, f_name, turn_fs) > w:
		turn_fs -= 1.0
	_text(x, y, _trim(turn, f_name, turn_fs, w), f_name, turn_fs, EMBER if mine_turn() else TEXT, "name")
	y += ceilf(_text_h(f_name, turn_fs)) + px(1)

	var count := ""
	var tip := ""
	if mine_turn():
		var live := 0
		var waiting := PackedStringArray()
		var threatened := PackedStringArray()
		for row in rows:
			if row.get("status") == "Lost":
				continue
			live += 1
			if row.get("status") in ["Ready", "Up", "Acting"]:
				waiting.append(str(row.get("name", "")))
				if int(row.get("danger", 0)) > 0:
					threatened.append(waiting[-1])
		if live > 0:
			count = "%d of %d ships to act" % [waiting.size(), live]
			tip = "Still to act: %s. Tab jumps to the next." % ", ".join(waiting) if not waiting.is_empty() else "Every ship has acted."
			if not threatened.is_empty():
				tip += "\nThe enemy can reach these first: %s." % ", ".join(threatened)
	elif enemy_turn():
		var seg := plain(str(phase.get("text", ""))).split("  %s  " % char(183))
		if seg.size() > 1:
			count = seg[2] if seg.size() >= 4 else seg[1]
			tip = count + (" (%s)" % seg[3] if seg.size() >= 5 else "") + "\nEnter or Space hurries the enemy's turn."
	if count != "":
		var cw := _text(x, y, _trim(count, f_body, 17, w), f_body, 17, TEXT2)
		_hit(Rect2(x, y, cw, ceilf(_text_h(f_body, 17)) + px(2)), "", null, tip)
		y += ceilf(_text_h(f_body, 17)) + px(4)

	if enemy_turn() and float(phase.get("p", -1)) >= 0.0:
		_line(Vector2(x, y), Vector2(x + w, y), GS.SHEET_HAIR, 2.0)
		_line(Vector2(x, y), Vector2(x + w * clampf(float(phase.p), 0.0, 1.0), y), TEXT2, 2.0)
		y += px(6)

	var obj := plain(str(top.get("objective", "")))
	if obj != "":
		y = _paragraph(x, y, obj, w, 2, TEXT2)

	var box_w := r.size.x
	if rows.is_empty():
		var content_r := _fit_corner(Rect2(r.position, Vector2(r.size.x, y - r.position.y)), first_word)
		if content_r.size.x > 0.0:
			box_w = minf(r.size.x, ceilf(content_r.end.x - r.position.x + pad))
	var bounds := Rect2(r.position.x, r.position.y, box_w, ceilf(y - r.position.y + px(6)))
	marks[box_mark].r = bounds
	blockers.append(bounds)
	if not ask.is_empty():
		_prompt(bounds.end.x + px(14), r.position.y, minf(px(380), maxf(r.size.x, px(320))))
	return bounds


func _prompt(x: float, y0: float, w: float) -> void:
	var pad := px(12)
	var box_mark := marks.size()
	_panel(Rect2(), "card")
	var ix := x + pad
	var iw := w - pad * 2.0
	var y := y0 + px(10)
	_name(Rect2(ix, y, iw, px(34)), str(ask.get("n", "")), 28)
	y += px(36)
	y = _paragraph(ix, y, str(ask.get("q", "")), iw, 4, TEXT) + px(6)
	var i := 0
	for o in ask.get("opts", []):
		i += 1
		var b := Rect2(ix, y, iw, px(32))
		var hi := _hit(b, "ask", str(o.get("id", "")), str(o.get("d", "")))
		_panel(b, "btn", false, hi)
		_text(ix + px(10), y + px(5), str(i), f_num, 17, EMBER)
		_text(ix + px(34), y + px(5), _trim(str(o.get("n", "")), f_med, 18, iw - px(42)), f_med, 18, TEXT)
		y += px(36)
	var bounds := Rect2(x, y0, w, ceilf(y - y0 + px(8)))
	marks[box_mark].r = bounds
	blockers.append(bounds)


func _top_right(r: Rect2) -> Rect2:
	var pad := px(12)
	var xr := r.end.x - pad
	var y := r.position.y + px(10)
	var box_mark := marks.size()
	var first_word := items.size()
	_panel(Rect2(), "card")

	var faction := str(info.get("foe_name", ""))
	var menu_w := _width("Menu", f_med, 18) + px(16)
	var menu_h := px(28)
	var menu_r := Rect2(xr - menu_w, y, menu_w, menu_h)
	var menu_hi := _hit(menu_r, "menu", null, "Settings, Controls, view options, retreat and quit.")
	_panel(menu_r, "btn", false, menu_hi)
	_text(menu_r.position.x + px(8), menu_r.position.y + roundf((menu_h - _text_h(f_med, 18)) * 0.5), "Menu", f_med, 18, TEXT)

	var left_edge := menu_r.position.x - px(8)
	if bool(retreat.get("on", false)):
		var disabled := bool(retreat.get("off", false))
		var ret_w := _width("Retreat", f_med, 18) + px(16)
		var ret_r := Rect2(left_edge - ret_w, y, ret_w, menu_h)
		var ret_hi := _hit(ret_r, "" if disabled else "retreat", null, "Review the cost before you retreat. Esc cancels.")
		_panel(ret_r, "btn_disabled" if disabled else "btn", false, ret_hi)
		_text(ret_r.position.x + px(8), ret_r.position.y + roundf((menu_h - _text_h(f_med, 18)) * 0.5), "Retreat", f_med, 18, TEXT3 if disabled else TEXT, "join" if disabled else "")
		left_edge = ret_r.position.x - px(10)

	var has_wide_content := faction != "" or not nem.is_empty()
	if faction != "":
		var n := int(info.get("foe_ships", 0))
		var header_txt := faction.to_upper()
		var room := maxf(px(120), left_edge - (r.position.x + pad))
		var fs := 30.0
		while fs > 28.0 and _width(header_txt, f_name, fs) > room:
			fs -= 1.0
		_text(r.position.x + pad, y - px(2), _trim(header_txt, f_name, fs, room), f_name, fs, TEXT, "name")
		y += maxi(int(menu_h), int(ceilf(_text_h(f_name, fs)))) + px(4)

		var sub_x := r.position.x + pad
		var ships_txt := "%s, %d ship%s" % [faction, n, "" if n == 1 else "s"]
		var hw := 0.0
		if int(info.get("heat", -1)) >= 0:
			var hnum := str(clampi(int(info.heat), 0, 9))
			hw = _right(xr, y, hnum, f_num, 17, TEXT)
			hw += px(6) + _right(xr - hw - px(6), y, "Threat", f_body, 17, TEXT3, "join")
			_hit(Rect2(xr - hw - px(4), y - px(2), hw + px(8), px(25)), "", null, str(info.get("heat_tip", "Threat: the run's difficulty level, up to 9.")))
			hw += px(14)
		_text(sub_x, y, _trim(ships_txt, f_med, 17, xr - sub_x - hw), f_med, 17, TEXT2)
		y += ceilf(_text_h(f_med, 17)) + px(4)
	else:
		y += menu_h + px(4)
		if int(info.get("heat", -1)) >= 0:
			var hnum := str(clampi(int(info.heat), 0, 9))
			var hw := _right(xr, y, hnum, f_num, 17, TEXT)
			hw += px(6) + _right(xr - hw - px(6), y, "Threat", f_body, 17, TEXT3, "join")
			_hit(Rect2(xr - hw - px(4), y - px(2), hw + px(8), px(25)), "", null, str(info.get("heat_tip", "Threat: the run's difficulty level, up to 9.")))
			y += ceilf(_text_h(f_body, 17)) + px(4)

	if not nem.is_empty():
		var dw := _right(xr, y, "Hover for details", f_body, 17, TEXT3, "join") + px(10)
		var nw := _width("Hunter", f_med, 18) + px(8)
		var nm := str(nem.get("name", ""))
		if str(nem.get("state", "")) != "":
			nm += " (%s)" % str(nem.state)
		var avail := maxf(px(60), r.size.x - pad * 2.0 - dw - nw)
		var used := _right(xr - dw, y, _trim(nm, f_med, 18, avail), f_med, 18, TEXT)
		_right(xr - dw - used - px(8), y, "Hunter", f_med, 18, NEM)
		_hit(Rect2(xr - dw - used - nw, y - px(2), dw + used + nw + px(4), px(26)), "", null, _nem_tip())
		y += ceilf(_text_h(f_med, 18)) + px(4)

	var content_r := _fit_corner(Rect2(r.position, Vector2(r.size.x, y - r.position.y)), first_word)
	var left_x := minf(content_r.position.x - pad, r.position.x) if has_wide_content else maxf(r.position.x, content_r.position.x - pad - px(8))
	var bounds := Rect2(left_x, r.position.y, r.end.x - left_x, ceilf(y - r.position.y + px(6)))
	marks[box_mark].r = bounds
	blockers.append(bounds)
	return bounds


func _fit_corner(r: Rect2, first_word: int) -> Rect2:
	var left := r.end.x
	var right := r.position.x
	for i in range(first_word, items.size()):
		var word := item_rect(items[i])
		left = minf(left, word.position.x)
		right = maxf(right, word.end.x)
	return Rect2(left, r.position.y, maxf(0.0, right - left), r.size.y)


func _nem_tip() -> String:
	var s := "[b]%s[/b]" % str(nem.get("name", ""))
	if str(nem.get("ship", "")) != "":
		s += "\nAboard the %s." % str(nem.ship)
	if str(nem.get("flee", "")) != "":
		s += " " + str(nem.flee)
	for a in nem.get("adapted", []):
		s += "\nAdapted: %s%s" % [str(a[1]).trim_suffix("."), (" (%s)." % str(a[2])) if str(a[2]) != "" else "."]
	var weak: Array = nem.get("weak", [])
	if weak.is_empty():
		s += "\nWeakness: not found yet."
	for w in weak:
		s += "\nWeakness: %s (%s)." % [str(w[1]).trim_suffix("."), str(w[0]).to_lower()]
	return s


# ---------------------------------------------------------------- Left Fleet Rail

func _fleet_rail(x: float, y: float, w: float, max_h: float) -> Rect2:
	var count := rows.size()
	if count == 0:
		fleet_fit = {"shown": 0, "total": 0}
		return Rect2()
	var pad := px(10)
	var head_h := px(24)
	var slot_h := px(RAIL_SLOT_H)
	var gap := px(RAIL_GAP)
	var avail_slots_h := maxf(slot_h * 2.0 + gap, max_h - pad * 2.0 - head_h - px(6))
	var capacity := maxi(2, int((avail_slots_h + gap) / (slot_h + gap)))
	var n := mini(count, capacity)

	var selected := ""
	for i in count:
		if bool(rows[i].get("sel", false)):
			selected = str(rows[i].get("id", ""))
			if selected != _fleet_id:
				fleet_page = int(floorf(float(i) / n))
			break
	_fleet_id = selected
	var last_page := int(ceilf(float(count) / n)) - 1
	fleet_page = clampi(fleet_page, 0, last_page)
	var paged := last_page > 0
	var shown := mini(n, count - fleet_page * n)

	var total_h := pad * 2.0 + head_h + px(6) + shown * slot_h + maxi(0, shown - 1) * gap
	var bounds := Rect2(x, y, w, ceilf(total_h))
	_panel(bounds, "card")
	blockers.append(bounds)

	var ix := x + pad
	var iw := w - pad * 2.0
	var hy := y + pad
	_text(ix, hy, "YOUR FLEET", f_med, 17, TEXT2)
	if paged:
		var pg_txt := "%d/%d" % [fleet_page + 1, last_page + 1]
		var next_r := Rect2(ix + iw - px(24), hy - px(2), px(24), px(24))
		var prev_r := Rect2(next_r.position.x - px(28), hy - px(2), px(24), px(24))
		var prev_on := fleet_page > 0
		var next_on := fleet_page < last_page
		_glyph("back", prev_r.position + Vector2(px(2), px(2)), 20, TEXT if prev_on else TEXT3)
		_glyph("next", next_r.position + Vector2(px(2), px(2)), 20, TEXT if next_on else TEXT3)
		_hit(prev_r, "fleet_page" if prev_on else "", -1, "Previous fleet page (%s)." % pg_txt)
		_hit(next_r, "fleet_page" if next_on else "", 1, "Next fleet page (%s)." % pg_txt)
		_right(prev_r.position.x - px(6), hy, pg_txt, f_num, 17, TEXT2)

	var sy := hy + head_h + px(4)
	for i in shown:
		var row: Dictionary = rows[fleet_page * n + i]
		_fleet_slot(Rect2(ix, sy, iw, slot_h), row)
		sy += slot_h + gap

	fleet_fit = {"shown": shown, "total": count, "page": fleet_page, "pages": last_page + 1}
	return bounds


func _fleet_slot(r: Rect2, row: Dictionary) -> void:
	var st := str(row.get("status", ""))
	var done := bool(row.get("done", false))
	var sel := bool(row.get("sel", false)) or st == "Acting"
	var col := TEXT2 if done else TEXT
	var hp := float(row.get("hp", 0))
	var max_hp := maxf(1.0, float(row.get("maxHp", 1)))
	var h := _ratio(hp, max_hp)
	var hull_col := (DMG if h < 0.35 else col) if st != "Lost" else TEXT2
	var hull := "Lost" if st == "Lost" else Campaign.hull_text(hp)

	var tip := "%s\n%s. %s." % [str(row.get("name", "")), str(row.get("cls", "")), st]
	if st != "Lost":
		tip += " Hull %s / %s." % [Campaign.hull_text(hp), Campaign.hull_text(max_hp)]
		if float(row.get("shMax", 0)) > 0.0:
			tip += " Shield pool %d / %d." % [int(row.get("shp", 0)), int(row.shMax)]
		if int(row.get("danger", 0)) > 0:
			tip += "\nThe enemy can reach it first (%d guns)." % int(row.danger)
		if bool(row.get("new", false)):
			tip += "\nArrived this round."
	if bool(row.get("flag", false)):
		tip += "\nYour flagship."
	var pickable: bool = st != "Lost" and not enemy_turn() and (ask.get("kind") != "skill_target" or not row.get("sel", false))
	var hi := _hit(r, "pick" if pickable else "", row.get("id"), tip + "\nClick to pick it." if pickable else tip)
	_panel(r, "fleet_active" if sel else "fleet", sel, hi)

	var ix := r.position.x + px(8)
	var sil_w := minf(px(60), r.size.x * 0.28)
	_silhouette(str(row.get("code", "")), Rect2(ix, r.position.y + px(7), sil_w, px(23)), col, h)
	_fleet_bars(ix, r.position.y + px(35), sil_w, row, h, col)

	var tx := ix + sil_w + px(8)
	var fw := _width(hull, f_num, 17)
	var name_room := maxf(px(40), r.end.x - tx - fw - px(14))
	_text(tx, r.position.y + px(5), _trim(str(row.get("name", "")), f_med, 17, name_room), f_med, 17, col)
	_right(r.end.x - px(8), r.position.y + px(5), hull, f_num, 17, hull_col)
	var st_col := EMBER if st in ["Acting", "Up"] else TEXT2
	_text(tx, r.position.y + px(26), _trim(st, f_body, 17, r.end.x - tx - px(10)), f_body, 17, st_col)


func _fleet_bars(x: float, y: float, w: float, row: Dictionary, h: float, col: Color) -> void:
	_bar(Rect2(x, y, w, px(4)), _ratio(float(row.get("shp", 0)), float(row.get("shMax", 0))), GLACIER, GS.SHIELD_TRACK)
	_bar(Rect2(x, y + px(6), w, px(4)), h, col, Color(DMG, 0.25))


# ---------------------------------------------------------------- Bottom-Left Ship Card (H8-1 & H8-5)

func _ship_card(r: Rect2) -> void:
	_panel(r, "deck")
	var pad_x := px(8 if deck_collapsed else 10)
	var pad_y := px(7 if deck_collapsed else 8)
	var x := r.position.x + pad_x
	var y := r.position.y + pad_y
	var w := r.size.x - pad_x * 2.0

	# One-line header: ship name left | hull and Glacier shield right.
	var hp := float(ship.get("hp", 0))
	var mx := maxf(1.0, float(ship.get("maxHp", 1)))
	var sh_max := float(ship.get("shMax", 0))
	var shp := float(ship.get("shp", 0))
	var hull_col := DMG if _ratio(hp, mx) < 0.35 else TEXT

	var head_h := px(30)
	var num_y := y + roundf((head_h - _text_h(f_num, 17)) * 0.5)
	var right_cursor := x + w

	# Shield readout (Glacier) + Hull readout via _integrity() so all Glacier shield drawing stays in shield helpers.
	var sh_used := _integrity_header(right_cursor, num_y, shp, sh_max)
	if sh_used > 0.0:
		right_cursor -= sh_used + px(8)
	var hp_txt := "%s/%s" % [Campaign.hull_text(hp), Campaign.hull_text(mx)]
	var hp_w := _right(right_cursor, num_y, hp_txt, f_num, 17, hull_col, "figure")
	hp_w += _header_icon(right_cursor - hp_w, num_y, "hull_mark", hull_col)
	right_cursor -= hp_w + px(8)

	var nm := str(ship.get("name", ""))
	var name_w := maxf(px(72), right_cursor - x)
	_name(Rect2(x, y, name_w, head_h), nm, 28, NEM if _is_nem(nm) else TEXT)

	# Bottom bar strip: Glacier shield bar left | MOVE label + authored pips right.
	var strip_h := px(22)
	var strip_y := r.end.y - pad_y - strip_h
	var mv_used := _draw_move_strip(x + w, strip_y, strip_h)
	var bar_w := maxf(px(64), w - mv_used - px(10))
	_integrity(Rect2(x, strip_y, bar_w, strip_h), shp, sh_max, _routed_tag(ship.get("routed", [])))

	# Recessed paper-doll well between header and bottom strip (zero circular shield halos).
	var well_y := y + head_h + px(4)
	var well_h := maxf(px(46), strip_y - px(6) - well_y)
	var well_r := Rect2(x, well_y, w, well_h)
	_panel(well_r, "well")

	var secs: Array = ship.get("sections", [])
	if deck_collapsed:
		_ship_well_h8_5(well_r, secs)
	else:
		_ship_well_h8_1(well_r, secs)

	_hit(r, "", null, detail_bb + _captain_hover())


func _integrity_header(right_x: float, y: float, shp: float, sh_max: float) -> float:
	if sh_max <= 0.0:
		return 0.0
	var sh_txt := "%d / %d" % [roundi(shp), roundi(sh_max)]
	var w := _right(right_x, y, sh_txt, f_num, 17, GLACIER, "shield")
	return w + _header_icon(right_x - w, y, "shield_mark", GLACIER)


# Authored hull or shield mark just left of a header number, on both deck states, so the numbers never stand bare.
func _header_icon(num_left: float, y: float, id: String, col: Color) -> float:
	var ic_sz := 16.0 if deck_collapsed else 20.0
	var ic_x := num_left - px(ic_sz) - px(4)
	var ic_y := roundf(y + (_text_h(f_num, 17) - px(ic_sz)) * 0.5)
	_glyph(id, Vector2(ic_x, ic_y), ic_sz, col)
	return px(ic_sz) + px(4)


func _integrity(bar_area: Rect2, shp: float, sh_max: float, tag := "") -> void:
	if sh_max <= 0.0:
		return
	# issue 1446 (R246): the routed side, in the shield colour at the 17 px floor, right after the shield bar
	if tag != "":
		var shown := _trim(tag, f_med, 17, bar_area.size.x - px(64) - px(8))
		if shown != "":
			var tw := _width(shown, f_med, 17)
			_text(bar_area.end.x - tw, roundf(bar_area.position.y + (bar_area.size.y - _text_h(f_med, 17)) * 0.5), shown, f_med, 17, GLACIER, "shield")
			bar_area.size.x -= tw + px(8)
	var bar_h := px(10)
	var bar_y := roundf(bar_area.get_center().y - bar_h * 0.5)
	var frac := _ratio(shp, sh_max)
	var track_r := Rect2(bar_area.position.x, bar_y, bar_area.size.x, bar_h)
	_panel(track_r, "shield_track")
	if frac > 0.0:
		var fill_w := maxf(px(4), roundf(track_r.size.x * frac))
		_panel(Rect2(track_r.position.x, track_r.position.y, fill_w, track_r.size.y), "shield_fill", false, -1)


func _draw_move_strip(right_x: float, y: float, h: float) -> float:
	var mv: Array = ship.get("move", [])
	if ship.get("side") != "player" or mv.size() < 2:
		return 0.0
	var m_left := maxi(0, int(mv[0]))
	var m_cur := maxi(m_left, int(mv[1]))
	var m_base := maxi(m_cur, int(ship.get("base_speed", m_cur)))
	var total_pips := clampi(m_base, 1, 7)
	var pip_w := px(16 if deck_collapsed else 18)
	var pip_h := px(14 if deck_collapsed else 15)
	var pip_gap := px(3 if deck_collapsed else 4)
	var strip_w := total_pips * pip_w + maxi(0, total_pips - 1) * pip_gap
	var px0 := right_x - strip_w
	var py0 := roundf(y + (h - pip_h) * 0.5)
	for i in total_pips:
		var pr := Rect2(px0 + i * (pip_w + pip_gap), py0, pip_w, pip_h)
		var ptex: Texture2D
		if i < m_left:
			ptex = H5.theme_tex("pip_move_lit")
		elif i < m_cur:
			ptex = H5.theme_tex("pip_move_empty")
		else:
			ptex = H5.theme_tex("pip_move_crippled")
		_tex(ptex, pr)
	var lbl_y := roundf(y + (h - _text_h(f_med, 17)) * 0.5)
	var lbl_w := _right(px0 - px(6), lbl_y, "MOVE", f_med, 17, TEXT2)
	return strip_w + px(6) + lbl_w


func _ship_well_h8_1(well_r: Rect2, secs: Array) -> void:
	var doll_r := Rect2(well_r.position.x + px(8), well_r.position.y + px(4),
		well_r.size.x - px(16), maxf(px(38), well_r.size.y - px(8)))
	marks.append({
		"k": "paper_doll",
		"r": doll_r,
		"code": str(ship.get("code", "")),
		"sections": secs,
		"flip": false,
	})
	if secs.is_empty():
		return
	# Labels sit inside the hull silhouette, at each zone's own centre (same placement as the H6-B card).
	var doll := H5.paper_doll(str(ship.get("code", "")), false)
	if doll.is_empty():
		return
	var img_r := _doll_image_rect(doll_r, doll)
	var hf: Rect2 = doll.get("hull_frac", Rect2(0.05, 0.1, 0.9, 0.8))
	var hull_r := Rect2(img_r.position + img_r.size * hf.position, img_r.size * hf.size)
	var zrects: Dictionary = doll.get("zone_rects", {})
	var zcenters: Dictionary = doll.get("zone_centers", {})
	var zsolid: Dictionary = doll.get("zone_solid", {})
	var keys := ["eng", "mid", "prow"]
	var sec_idx := [2, 1, 0]
	var lh := _text_h(f_med, 17)
	for i in 3:
		var zk: String = keys[i]
		var si: Dictionary = secs[sec_idx[i]] if sec_idx[i] < secs.size() else {}
		var lost := bool(si.get("lost", false))
		var zr: Rect2
		if zrects.has(zk):
			var zf: Rect2 = zrects[zk]
			zr = Rect2(img_r.position + img_r.size * zf.position, img_r.size * zf.size)
		else:
			var zw := hull_r.size.x / 3.0
			zr = Rect2(hull_r.position.x + zw * i, hull_r.position.y, zw, hull_r.size.y)
		var c := zr.get_center()
		if zcenters.has(zk):
			c = img_r.position + img_r.size * (zcenters[zk] as Vector2)
		var lab: String = ["ENG", "MID", "PROW"][i]
		var lw := _width(lab, f_med, 17)
		var min_lx := maxf(hull_r.position.x + px(3), zr.position.x + px(2))
		var max_lx := minf(hull_r.end.x - lw - px(3), zr.end.x - lw - px(2))
		var lx := roundf(clampf(c.x - lw * 0.5, min_lx, maxf(min_lx, max_lx)))
		var min_ly := hull_r.position.y + px(1)
		var max_ly := hull_r.end.y - lh - px(1)
		var ly := roundf(clampf(c.y - lh * 0.5, min_ly, maxf(min_ly, max_ly)))
		# Solid intact or damaged hull: dark ink straight on the tinted silhouette.
		# Broken or too-thin hull: light text on the authored section_plate inset (never a code-drawn box).
		var plate := lost or not bool(zsolid.get(zk, false))
		_text(lx, ly, lab, f_med, 17, TEXT if plate else H5.SEC_INK, "section", false, plate)


func _doll_image_rect(bounds: Rect2, doll: Dictionary) -> Rect2:
	var aspect := float(doll.get("aspect", 3.0))
	var draw_w := bounds.size.x
	var draw_h := draw_w / maxf(0.5, aspect)
	if draw_h > bounds.size.y:
		draw_h = bounds.size.y
		draw_w = draw_h * aspect
	return Rect2(bounds.get_center() - Vector2(draw_w, draw_h) * 0.5, Vector2(draw_w, draw_h))


func _ship_well_h8_5(well_r: Rect2, secs: Array) -> void:
	# H8-5 micro ship well: 3 section-status plates (ENG / MID / PROW) on the left + compact paper-doll right.
	var pad := px(6)
	var ix := well_r.position.x + pad
	var iy := well_r.position.y + pad
	var iw := well_r.size.x - pad * 2.0
	var ih := well_r.size.y - pad * 2.0
	var blocks_w := roundf(iw * 0.48)
	var gap := px(4)
	var cell_w := floorf((blocks_w - gap * 2.0) / 3.0)
	var labels := ["ENG", "MID", "PROW"]
	var sec_idx := [2, 1, 0]
	for i in 3:
		var cr := Rect2(ix + i * (cell_w + gap), iy, cell_w, ih)
		var si: Dictionary = secs[sec_idx[i]] if sec_idx[i] < secs.size() else {"fraction": 1.0, "lost": false}
		var lost := bool(si.get("lost", false))
		var frac := clampf(float(si.get("fraction", 1.0)), 0.0, 1.0)
		var tint := H5.SEC_BROKEN_EDGE if lost else (H5.SEC_INTACT if frac >= 0.999 else H5.SEC_DAMAGED_BG.lerp(H5.SEC_DAMAGED, clampf(frac, 0.2, 1.0)))
		marks.append({"k": "section_tile", "r": cr, "col": tint, "lost": lost})
		var lw := _width(labels[i], f_med, 17)
		var lx := roundf(cr.get_center().x - lw * 0.5)
		var ly := roundf(cr.get_center().y - _text_h(f_med, 17) * 0.5)
		# The tile is light authored metal tinted by state, so intact and damaged take dark ink; broken is hatched dark.
		_text(lx, ly, labels[i], f_med, 17, TEXT if lost else H5.SEC_INK, "section", lost)

	var doll_x := ix + blocks_w + px(8)
	var doll_r := Rect2(doll_x, iy, maxf(px(40), well_r.end.x - pad - doll_x), ih)
	marks.append({
		"k": "paper_doll",
		"r": doll_r,
		"code": str(ship.get("code", "")),
		"sections": secs,
		"flip": false,
	})


# ---------------------------------------------------------------- Bottom-Right Upper: Weapons List (H8-1 & H8-5)

func _measure_weapons_height(count: int) -> float:
	var pad_y := px(6 if deck_collapsed else 8)
	var row_h := maxf(ceilf(_text_h(f_med, 17)) + px(6 if deck_collapsed else 10), px(28 if deck_collapsed else 33))
	return ceilf(pad_y * 2.0 + float(maxi(1, count)) * row_h)


func _weapons_panel(r: Rect2, weapons: Array) -> void:
	_panel(r, "deck")
	var pad_x := px(8 if deck_collapsed else 10)
	var pad_y := px(6 if deck_collapsed else 8)
	var x := r.position.x + pad_x
	var y := r.position.y + pad_y
	var w := r.size.x - pad_x * 2.0
	var h := r.size.y - pad_y * 2.0
	var count := weapons.size()
	var step := floorf(h / maxf(1.0, float(count)))
	var mine: bool = ship.get("side") == "player" and mine_turn() and ask.is_empty()

	for i in count:
		var gun: Dictionary = weapons[i]
		if i > 0:
			_line(Vector2(x, y), Vector2(x + w, y), Color(GS.SHEET_HAIR, 0.55), 1.0)
		var hit_v := int(gun.get("hit", -1))
		var why := str(gun.get("why", ""))
		var dist := int(gun.get("distance", -1))
		var max_dist := int(gun.get("range", 1))
		var active := bool(gun.get("armed", false))
		var is_flak := str(gun.get("kind", "")) == "flak"
		var is_best := hit_v >= 0 and int(gun.get("i", -1)) == int(target.get("gun_index", -2))

		var col := TEXT if hit_v >= 0 or (dist < 0 and bool(gun.get("ready", false))) else TEXT2
		var cy := y + step * 0.5
		var ty := roundf(cy - _text_h(f_med, 17) * 0.5)

		var arc_id := Icons.arc(str(gun.get("arc", "T")))
		var ic_sz := 20.0
		_glyph(arc_id, Vector2(x, roundf(cy - px(ic_sz) * 0.5)), ic_sz, EMBER if active else col)

		var right_used := 0.0
		if why == "offline":
			right_used = _right(x + w, ty, "OFFLINE", f_num, 17, TEXT3, "join")
		elif why.begins_with("reloading "):
			right_used = _right(x + w, ty, "CD " + why.get_slice(" ", 1), f_num, 17, TEXT2)
		elif why == "fired":
			right_used = _right(x + w, ty, "FIRED", f_num, 17, TEXT3, "join")
		elif is_flak:
			right_used = _right(x + w, ty, "Defense", f_num, 17, TEXT2)
		elif hit_v >= 0:
			var seg_w := px(6 if deck_collapsed else 8)
			var seg_h := px(10)
			var seg_gap := px(2)
			var bar_w := 5.0 * seg_w + 4.0 * seg_gap
			var bar_x := x + w - bar_w
			var bar_y := roundf(cy - seg_h * 0.5)
			var lit := clampi(roundi(float(hit_v) / 20.0), 0, 5)
			var tex_lit := H5.theme_tex("odds_seg_ember" if (is_best or active) else "odds_seg_lit")
			var tex_empty := H5.theme_tex("odds_seg_empty")
			for s_i in 5:
				_tex(tex_lit if s_i < lit else tex_empty, Rect2(bar_x + s_i * (seg_w + seg_gap), bar_y, seg_w, seg_h))
			var pct_fs := 17.0 if (deck_collapsed or count > 4) else 18.0
			var pct_y := roundf(cy - _text_h(f_num, pct_fs) * 0.5)
			var pct_w := _right(bar_x - px(6), pct_y, "%d%%" % hit_v, f_num, pct_fs, EMBER if (is_best or active) else TEXT)
			right_used = bar_w + px(6) + pct_w
		elif dist > max_dist or why == "out of range":
			right_used = _right(x + w, ty, "OUT OF RANGE", f_num, 17, TEXT2)
		elif why == "no enemy in arc" or why == "out of arc":
			right_used = _right(x + w, ty, "OUT OF ARC", f_num, 17, TEXT2)
		elif why == "line blocked":
			right_used = _right(x + w, ty, "BLOCKED", f_num, 17, TEXT2)
		elif dist >= 0 and why not in ["", "ready"]:
			right_used = _right(x + w, ty, "NO SHOT", f_num, 17, TEXT2)
		else:
			right_used = _right(x + w, ty, "READY", f_num, 17, TEXT2)

		var nm := str(gun.get("name", ""))
		var name_x := x + px(ic_sz) + px(6)
		var name_room := maxf(px(40), w - (px(ic_sz) + px(6)) - right_used - px(8))
		_text(name_x, ty, _trim(nm, f_med, 17, name_room), f_med, 17, EMBER if active else col)

		var tip := nm + ": " + plain(str(gun.get("desc", "")))
		if dist >= 0 and not is_flak:
			tip += "\nTarget %d hexes away%s." % [dist, "" if hit_v >= 0 or why == "" else ": " + why]
		if int(gun.get("dmg", -1)) >= 0:
			tip += "\nExpected about %d damage at %d%% to hit." % [int(gun.dmg), hit_v]
		if str(gun.get("cost", "")) != "":
			tip += "\n" + ("Free: it can fire every round." if gun.cost == "free" else "Cooldown: %s rounds before it fires again." % str(gun.cost).trim_prefix("CD "))
		if str(gun.get("arc_tip", "")) != "":
			tip += "\n" + str(gun.arc_tip)
		var wi := int(gun.get("i", 0))
		if is_flak:
			tip += "\nPoint defense: it fires on its own at incoming torpedoes and strike craft in range. It never aims at a ship."
		elif mine:
			tip += "\nClick or press %d to fire this gun alone%s." % [wi + 1, " (armed now)" if active else ""]
		_hit(Rect2(x, y, w, step), "arm" if mine and not is_flak else "", wi, tip)
		y += step


# ---------------------------------------------------------------- Bottom-Right Lower: Orders Panel (H8-1 & H8-5)

func _measure_orders_height(panel_w: float, primary: Dictionary, orders: Array[Dictionary]) -> float:
	var pad_y := px(8 if deck_collapsed else 10)
	var primary_h := px(40 if deck_collapsed else 44)
	var total := pad_y * 2.0 + primary_h
	if _keys_line(primary, panel_w - px(8 if deck_collapsed else 10) * 2.0) != "":
		total += px(4) + ceilf(_text_h(f_body, 17))
	var gap := px(5)
	if not orders.is_empty():
		var rows_n := _order_row_count(panel_w - pad_y * 2.0, orders.size())
		var cell_h := px(40 if deck_collapsed else 36)
		total += px(6) + rows_n * cell_h + maxi(0, rows_n - 1) * gap
	if _ship_footer(primary):
		total += px(6) + px(34)
	return ceilf(total)


# Issue 3737 (Tier 1A) in the H8 deck: on H8-1 End ship and Next ship always sit in one fixed footer row with their
# quiet Space and Tab keys, so a plan never moves them; H8-5 keeps them in the icon row unless a plan is open.
func _ship_footer(primary: Dictionary) -> bool:
	return not deck_collapsed or str(primary.get("act", "")) == "confirm"


func _order_row_count(inner_w: float, count: int) -> int:
	if count <= 0:
		return 0
	if deck_collapsed:
		var max_cols := maxi(4, mini(8, int(floorf((inner_w + px(4)) / px(44)))))
		return ceili(float(count) / float(max_cols))
	var cols := 3 if count <= 9 else 4
	return maxi(1, ceili(float(count) / float(cols)))


func _orders_panel(r: Rect2, primary: Dictionary, orders: Array[Dictionary]) -> void:
	_panel(r, "deck")
	var pad_x := px(8 if deck_collapsed else 10)
	var pad_y := px(8 if deck_collapsed else 10)
	var ix := r.position.x + pad_x
	var iy := r.position.y + pad_y
	var iw := r.size.x - pad_x * 2.0
	var primary_h := px(40 if deck_collapsed else 44)

	# Top row: Primary ember action button + compact H8-1/H8-5 collapse toggle on the top-right corner.
	var tog_w := px(34 if deck_collapsed else 38)
	toggle_r = Rect2(ix + iw - tog_w, iy, tog_w, primary_h)
	var tog_tip := "Expand deck (H8-1)\nShow labelled order buttons and the full ship diagram. Saved in settings." if deck_collapsed else \
		"Compact deck (H8-5)\nSwitch orders to a single icon row with names and hotkeys on hover. Saved in settings."
	var tog_hi := _hit(toggle_r, "deck_collapse", null, tog_tip)
	_panel(toggle_r, "btn", false, tog_hi)
	var tog_ic := 20.0
	_glyph("deck_expand" if deck_collapsed else "deck_collapse",
		Vector2(roundf(toggle_r.get_center().x - px(tog_ic) * 0.5), roundf(toggle_r.get_center().y - px(tog_ic) * 0.5)),
		tog_ic, TEXT)

	var act_w := maxf(px(80), iw - tog_w - px(6))
	var act_r := Rect2(ix, iy, act_w, primary_h)
	var footer := _ship_footer(primary)
	var p_act := str(primary.get("act", ""))
	# Classic End turn (and any order the footer does not carry) stays the big action
	var in_footer := footer and p_act in ["end", "next"] and bool(_button_data(p_act).get("on", false))
	if not primary.is_empty() and not in_footer:
		_action_box(act_r, primary)
	else:
		# Nothing to confirm yet: a recessed well says how to start a plan (End ship waits in its fixed footer slot).
		_panel(act_r, "well")
		var say := "Click a hex to move or an enemy to aim" if mine_turn() and ask.is_empty() else ""
		if say != "":
			var sl := _trim(say, f_body, 17, act_w - px(16))
			_text(roundf(act_r.get_center().x - _width(sl, f_body, 17) * 0.5), roundf(act_r.get_center().y - _text_h(f_body, 17) * 0.5),
				sl, f_body, 17, TEXT2, "action_hint")

	var cur_y := iy + primary_h + px(4)
	var keys_line := _keys_line(primary, iw)
	if keys_line != "":
		var kw := _width(keys_line, f_body, 17)
		var kx := roundf(ix + maxf(0.0, (iw - kw) * 0.5))
		_text(kx, cur_y, keys_line, f_body, 17, TEXT2, "keys")
		cur_y += ceilf(_text_h(f_body, 17)) + px(4)
	else:
		cur_y += px(2)

	var show_foot := footer
	var confirming := str(primary.get("act", "")) == "confirm"
	var foot_h := px(34)
	var foot_y := r.end.y - pad_y - foot_h
	var grid_h := maxf(px(36), (foot_y - px(6) if show_foot else r.end.y - pad_y) - cur_y)

	if not orders.is_empty():
		_paint_orders_grid(Rect2(ix, cur_y, iw, grid_h), orders)

	if show_foot:
		var half_w := floorf((iw - px(6)) * 0.5)
		for i in 2:
			var fid := "end" if i == 0 else "next"
			var fb := _button_data(fid)
			if bool(fb.get("on", false)):
				var fr := Rect2(ix + i * (half_w + px(6)), foot_y, half_w, foot_h)
				var raw_txt := str(fb.text)
				var tip_head := raw_txt if "(" in raw_txt else ("%s (%s)" % [raw_txt, "Space" if fid == "end" else "Tab"])
				var tip_body := str(fb.get("tip", ""))
				_order_button(fr, {
					"act": fid, "label": _without_key(raw_txt), "on": true, "glyph": fid,
					"tip": tip_head + ("\n" + tip_body if tip_body != "" else ""),
					"active": false, "cooldown": 0, "key": "Space" if fid == "end" else "Tab", "quiet": confirming,
				}, false)


# The plan's key row (issue 1589 / 3001 UX07): at the 17 px floor; a short form when the full one does not fit.
func _keys_line(primary: Dictionary, room: float) -> String:
	if str(primary.get("act", "")) != "confirm":
		return ""
	var keys := plain(str(card.get("keys", "")))
	if keys == "" or _width(keys, f_body, 17) <= room:
		return keys
	return "Enter go · Backspace undo · Esc clear"


## Kept as a public helper for truth_pass_test.gd (which exercises the Command hover region directly).
func _orders(x: float, y: float, w: float, h: float, primary: Dictionary) -> void:
	var orders := _collect_orders(primary)
	if not orders.is_empty():
		_paint_orders_grid(Rect2(x, y, w, h), orders)


func _paint_orders_grid(r: Rect2, orders: Array[Dictionary]) -> void:
	var gap := px(5)
	if deck_collapsed:
		# H8-5: single horizontal row of icon-only beveled buttons (wraps only if > 8 orders at once).
		var max_cols := maxi(4, mini(8, int(floorf((r.size.x + gap) / px(44)))))
		var rows_n := ceili(float(orders.size()) / float(max_cols))
		var row_h := floorf((r.size.y - gap * float(rows_n - 1)) / float(rows_n))
		var idx := 0
		for row_i in rows_n:
			var remain := orders.size() - idx
			var cols_here := mini(remain, max_cols)
			var cell_w := floorf((r.size.x - gap * float(cols_here - 1)) / float(cols_here))
			for col_i in cols_here:
				var br := Rect2(r.position.x + col_i * (cell_w + gap), r.position.y + row_i * (row_h + gap), cell_w, row_h)
				_order_button(br, orders[idx], true)
				idx += 1
		return

	# H8-1: compact 3-column grid (4 columns only when > 9 orders) with inline icon + label.
	var cols := 3 if orders.size() <= 9 else 4
	var rows_n := maxi(1, ceili(float(orders.size()) / float(cols)))
	var cell_w := floorf((r.size.x - gap * float(cols - 1)) / float(cols))
	var cell_h := floorf((r.size.y - gap * float(rows_n - 1)) / float(rows_n))
	for i in orders.size():
		var col_i := i % cols
		var row_i := floori(float(i) / float(cols))
		var br := Rect2(r.position.x + col_i * (cell_w + gap), r.position.y + row_i * (cell_h + gap), cell_w, cell_h)
		_order_button(br, orders[i], false)


func _action_box(r: Rect2, a: Dictionary) -> void:
	var hi := _hit(r, a.act, null, str(a.tip), true)
	# Issue 3737: an executable plan is the one filled ember button; any other confirm (or the H8-5 End ship) is a
	# raised button in ember ink, so Confirm plan always outranks it.
	var planned: bool = bool(a.get("planned", false))
	if str(a.act) == "confirm":
		marks.append({"k": "action", "r": r, "planned": planned})
	_panel(r, "ember" if planned else "btn", false, hi)
	var fs := 28.0 if deck_collapsed else 30.0
	var lab := str(a.label).to_upper()
	while fs > 28.0 and _width(lab, f_name, fs) > r.size.x - px(16):
		fs -= 1.0
	lab = _trim(lab, f_name, fs, r.size.x - px(16))
	var lw := _width(lab, f_name, fs)
	_text(roundf(r.get_center().x - lw * 0.5), roundf(r.get_center().y - _text_h(f_name, fs) * 0.5), lab, f_name, fs, GS.ON_EMBER if planned else EMBER, "action")


# The single-letter hotkey an order names in its "(B)" tip head, for its keycap; "" when it has none.
static func _order_key(tip_head: String) -> String:
	var open := tip_head.rfind("(")
	var close := tip_head.rfind(")")
	if open < 0 or close != open + 2:
		return ""
	return tip_head.substr(open + 1, 1).to_upper()


func _collect_orders(primary: Dictionary) -> Array[Dictionary]:
	var by_slot := {}
	if not card.is_empty():
		for o in ship.get("orders", []):
			var id := str(o.act)
			if not bool(o.get("on", false)) and id in ["ram", "board"]:
				continue
			var original := str(o.get("text", ""))
			var label := _without_key(original)
			var key := str(o.get("ability", id))
			if key == "focus":
				label = "Focus"
			elif key == "reload":
				label = "Reload"
			elif id == "rotl":
				label = "Turn L"
				key = "turn_left"
			elif id == "rotr":
				label = "Turn R"
				key = "turn_right"
			var tip_head := original
			if id == "brace" and not ("(" in tip_head):
				tip_head = "Brace (B)"
			elif id == "rotl" and not ("(" in tip_head):
				tip_head = "Turn left (Q)"
			elif id == "rotr" and not ("(" in tip_head):
				tip_head = "Turn right (E)"
			var body := str(o.get("tip", ""))
			var slot := str(o.get("arg")) if id == "stance" else id
			by_slot[slot] = {
				"act": id, "arg": o.get("arg"), "on": bool(o.get("on", false)), "label": label,
				"tip": tip_head + ("\n" + body if body != "" else ""),
				"glyph": key if id in ["rotl", "rotr"] else Icons.order(key),
				"active": bool(o.get("active", false)), "cooldown": int(o.get("cooldown", 0)),
				"key": "Q" if id == "rotl" else ("E" if id == "rotr" else _order_key(tip_head)),
			}
	if bool(cmd.get("available", false)) or bool(cmd.get("ready", false)):
		var cmd_name := str(cmd.get("label", "Command"))
		var tip := "%s (C)\nYour Admiral's Command, once per battle: %s." % [cmd_name, cmd_name]
		var details := str(cmd.get("tip", ""))
		if details != "":
			tip += "\n" + details
		if cmd.get("ready", false):
			tip += "\nPress the order twice to give it (click or use C)."
		by_slot["command"] = {
			"act": "command", "label": cmd_name,
			"on": bool(cmd.get("ready", false)), "glyph": Icons.order(str(cmd.get("id", "command"))),
			"tip": tip, "active": bool(cmd.get("active", false)), "cooldown": 0,
		}
	for id in ["undo", "cancel"]:
		var b := _button_data(id)
		if bool(b.get("on", false)):
			var raw := str(b.text)
			var hk := "Backspace" if id == "undo" else "Esc"
			var head := raw if "(" in raw else "%s (%s)" % [raw, hk]
			var body := str(b.get("tip", "Take back the last step." if id == "undo" else "Cancel the current plan."))
			by_slot[id] = {
				"act": id, "label": "Undo" if id == "undo" else _without_key(raw), "on": true, "glyph": id,
				"tip": head + ("\n" + body if body != "" else ""), "active": false, "cooldown": 0,
			}
	var p_act := str(primary.get("act", ""))
	if not _ship_footer(primary):
		for id in ["end", "next"]:
			if id == p_act:
				continue
			var b := _button_data(id)
			if bool(b.get("on", false)):
				var raw := str(b.text)
				var hk := "Space" if id == "end" else "Tab"
				var head := raw if "(" in raw else "%s (%s)" % [raw, hk]
				var body := str(b.get("tip", ""))
				by_slot[id] = {
					"act": id, "label": _without_key(raw), "on": true, "glyph": id,
					"tip": head + ("\n" + body if body != "" else ""), "active": false, "cooldown": 0,
				}
	var out: Array[Dictionary] = []
	for slot in ORDER_SLOTS:
		if by_slot.has(slot):
			out.append(by_slot[slot])
	return out


func _order_button(r: Rect2, o: Dictionary, icon_only: bool) -> void:
	var enabled := bool(o.on)
	var active := bool(o.get("active", false))
	var cooldown := int(o.get("cooldown", 0))
	var label := str(o.label)
	var tip := str(o.get("tip", ""))
	if cooldown > 0:
		label = "%d rd" % cooldown
		tip += "\nCooldown: %d round%s remaining." % [cooldown, "" if cooldown == 1 else "s"]
	var hi := _hit(r, str(o.act) if enabled else "", o.get("arg"), tip)
	var style := "btn_active" if active else ("btn" if enabled else "btn_disabled")
	_panel(r, style, active, hi)

	var col := EMBER if active else (TEXT if enabled else TEXT3)
	var ic_sz := 20.0
	if icon_only:
		var gx := roundf(r.get_center().x - px(ic_sz) * 0.5)
		var gy := roundf(r.get_center().y - px(ic_sz) * 0.5)
		_glyph(str(o.glyph), Vector2(gx, gy), ic_sz, col)
		return

	if bool(o.get("quiet", false)) and enabled and not active:
		col = TEXT2   # issue 3737: with a plan open, End ship and Next ship step down a weight
	var pad := px(5)
	var gy := roundf(r.get_center().y - px(ic_sz) * 0.5)
	_glyph(str(o.glyph), Vector2(r.position.x + pad, gy), ic_sz, col)
	var tx := r.position.x + pad + px(ic_sz) + px(4)
	var room := maxf(px(16), r.end.x - tx - px(4))
	var ty := roundf(r.get_center().y - _text_h(f_med, 17) * 0.5)
	# Issue 3737: the quiet Azeret Mono shortcut sits at the right of its own command on the label's baseline.
	var key := str(o.get("key", "")) if cooldown <= 0 else ""
	if key != "":
		var kw := _width(key, f_num, 17)
		if _width(label, f_med, 17) + px(8) + kw <= room:
			var baseline: float = ty + f_med.get_ascent(int(px(17)))
			_text(r.end.x - px(7) - kw, baseline - f_num.get_ascent(int(px(17))), key, f_num, 17, TEXT2, "key")
			room -= kw + px(8)
	_text(tx, ty, _trim(label, f_med, 17, room), f_med, 17, col, "join" if col == TEXT3 else "")


# ---------------------------------------------------------------- Enemy Turn Right Stack

func _layout_enemy_right_stack(right_x: float, deck_bottom: float, right_w: float) -> void:
	var actor_h := px(142)
	orders_r = Rect2(right_x, deck_bottom - actor_h, right_w, actor_h)
	_panel(orders_r, "deck")
	_enemy_actor(Rect2(orders_r.position.x + px(10), orders_r.position.y + px(8), orders_r.size.x - px(20), orders_r.size.y - px(16)))
	blockers.append(orders_r)

	if not ship.is_empty():
		var paused_h := px(136)
		weapons_r = Rect2(right_x, orders_r.position.y - px(DECK_GAP) - paused_h, right_w, paused_h)
		_panel(weapons_r, "deck")
		_enemy_paused_orders(Rect2(weapons_r.position.x + px(10), weapons_r.position.y + px(8), weapons_r.size.x - px(20), weapons_r.size.y - px(16)))
		blockers.append(weapons_r)


func _enemy_paused_orders(r: Rect2) -> void:
	if ship.is_empty():
		return
	var x := r.position.x
	var y := r.position.y
	var w := r.size.x
	_text(x, y, _trim("Guns and orders on hold", f_med, 17, w), f_med, 17, TEXT3, "enemy_paused")
	var guns: Array = ship.get("weapons", [])
	var max_gun_rows := 2
	var shown_guns := mini(guns.size(), max_gun_rows * 2)
	for i in shown_guns:
		var g: Dictionary = guns[i]
		var cell := Vector2(x + (i % 2) * w * 0.5, y + px(24 + floori(i * 0.5) * 24))
		if cell.y + px(20) > r.end.y:
			break
		_glyph(Icons.arc(str(g.get("arc", "T"))), cell, 20, TEXT3)
		_text(cell.x + px(24), cell.y, _trim(str(g.get("name", "")), f_body, 17, w * 0.5 - px(28)), f_body, 17, TEXT3, "enemy_paused_gun")
	var gun_rows := mini(max_gun_rows, ceili(float(shown_guns) / 2.0))
	var labels := PackedStringArray(["End ship", "Next ship"])
	for o in ship.get("orders", []):
		var id := str(o.get("act", ""))
		if id in ["ram", "board"]:
			continue
		var label := _without_key(str(o.get("text", "")))
		var ability := str(o.get("ability", ""))
		# Same words as the H8 orders panel (_collect_orders), not the old KEEL ones.
		if id == "rotl":
			label = "Turn L"
		elif id == "rotr":
			label = "Turn R"
		elif ability == "reload":
			label = "Reload"
		elif ability == "focus":
			label = "Focus"
		labels.append(label)
	var order_y := y + px(28 + gun_rows * 24)
	var cols := 2 if w < px(280) else 3
	for i in labels.size():
		var row_y := order_y + px(floori(float(i) / cols) * 22)
		if row_y + px(22) > r.end.y:
			break
		_text(x + float(i % cols) * w / cols, row_y,
			_trim(labels[i], f_body, 17, w / cols - px(6)), f_body, 17, TEXT3, "enemy_paused_order")


func _enemy_actor(r: Rect2) -> void:
	var actor: Dictionary = phase.get("actor", {})
	var who := str(actor.get("name", ""))
	var x := r.position.x
	var y := r.position.y
	var w := r.size.x
	var room := w - _width("Enemy turn:  is acting", f_name, 28)
	var heading := "Enemy turn" if who == "" else "Enemy turn: %s is acting" % _trim(who, f_name, 28, room)
	_text(x, y, _trim(heading, f_name, 28, w), f_name, 28, TEXT, "enemy_actor_heading")
	if who == "":
		return
	_text(x, y + px(34), _trim(str(actor.get("cls", "")), f_body, 18, w), f_body, 18, TEXT2, "enemy_actor_class")
	var weapons: PackedStringArray = actor.get("weapons", PackedStringArray())
	var armed_with := "Weapons: " + ", ".join(weapons) if not weapons.is_empty() else "No ship weapons"
	var firing := str(actor.get("firing", ""))
	var weapons_y := y + px(60)
	if firing != "":
		_text(x, y + px(60), _trim("Last fired: " + firing, f_body, 19, w), f_body, 19, TEXT, "enemy_actor_firing")
		weapons_y = y + px(86)
	for line in _lines(armed_with, f_body, 17, w).slice(0, 2):
		if weapons_y + px(20) > r.end.y:
			break
		_text(x, weapons_y, _trim(line, f_body, 17, w), f_body, 17, TEXT2, "enemy_actor_weapons")
		weapons_y += px(22)


# ---------------------------------------------------------------- Floating Strips Above Corners (Captain / Losses / Status / Log)

func _captain_card(x: float, deck_y: float, ship_w: float) -> void:
	var cap = ship.get("captain_data")
	if not cap is Dictionary or cap.is_empty():
		return
	var trait_line := str(cap.get("trait_line", ""))
	if trait_line.is_empty():
		return
	var width := minf(px(400), maxf(ship_w, px(260)))
	var face := px(44)
	var copy_w := width - face - px(28)
	if copy_w < px(60):
		return
	var call := str(cap.get("callsign", ""))
	var full_name := str(cap.get("full_name", "Captain"))
	var trait_lines := _lines(trait_line, f_body, 17, copy_w)
	var line_count := mini(2, maxi(1, trait_lines.size()))
	var title_h := ceilf(_text_h(f_med, 18))
	var line_h := ceilf(_text_h(f_body, 17)) + px(2)
	var card_h := maxf(px(80), ceilf(px(16) + title_h + px(2) + float(line_count) * line_h + px(4)))
	var card_r := Rect2(x, deck_y - card_h - px(8), width, card_h)
	for _i in blockers.size():
		var old_y := card_r.position.y
		for blocker in blockers:
			if card_r.intersects(blocker):
				card_r.position.y = minf(card_r.position.y, blocker.position.y - card_r.size.y - px(6))
		if is_equal_approx(old_y, card_r.position.y):
			break
	if card_r.position.y < px(8):
		return
	_panel(card_r, "card")
	marks.append({"k": "portrait", "id": "captain", "r": Rect2(card_r.position + Vector2(px(8), roundf((card_h - face) * 0.5)), Vector2.ONE * face),
		"tex": CaptainFace.captain(cap)})
	var tx := card_r.position.x + face + px(18)
	var ty := card_r.position.y + px(8)
	_text(tx, ty, _trim(call if not call.is_empty() else full_name, f_med, 18, copy_w), f_med, 18, TEXT)
	_paragraph(tx, ty + title_h + px(2), trait_line, copy_w, 2)
	var tip := full_name + (" / " + call if not call.is_empty() else "")
	_hit(card_r, "", null, tip + "\n" + trait_line)
	blockers.append(card_r)


func _captain_hover() -> String:
	var cap = ship.get("captain_data")
	if not cap is Dictionary or cap.is_empty() or str(cap.get("trait_line", "")) != "":
		return ""
	var call := str(cap.get("callsign", ""))
	return "\nCaptain %s%s. No captain perk yet." % [str(cap.get("full_name", "Captain")), (" / " + call) if call != "" else ""]


func _ship_losses(x: float, deck_y: float, ship_w: float, usable: float) -> void:
	var losses: PackedStringArray = ship.get("section_losses", PackedStringArray())
	if losses.is_empty():
		return
	var width := minf(usable, maxf(ship_w, px(340)))
	var lrows := PackedStringArray()
	for loss in losses:
		lrows.append_array(_lines(loss, f_body, 17, width - px(16)))
	var line_h := ceilf(_text_h(f_body, 17)) + px(2)
	var strip := Rect2(x, deck_y - lrows.size() * line_h - px(20), width, lrows.size() * line_h + px(14))
	for _i in blockers.size():
		var old_y := strip.position.y
		for blocker in blockers:
			if strip.intersects(blocker):
				strip.position.y = minf(strip.position.y, blocker.position.y - strip.size.y - px(6))
		if is_equal_approx(old_y, strip.position.y):
			break
	if strip.position.y < px(8):
		return
	_panel(strip, "card")
	blockers.append(strip)
	for i in lrows.size():
		_text(x + px(8), strip.position.y + px(6) + i * line_h, lrows[i], f_body, 17, TEXT)
	_hit(strip, "", null, detail_bb)


func _status_strip(x: float, deck_y: float, w: float) -> void:
	var fl := plain(str(ship.get("flags", "")))
	var say := ""
	var tip := ""
	if plain(str(card.get("keys", ""))) != "":
		say = plain(str(card.get("say", "")))
		tip = plain(str(card.get("hint", ""))) + ("\n" + fl if fl != "" else "")
	else:
		say = fl
		tip = fl + ("\n" + keyword_tip(fl) if keyword_tip(fl) != "" else "")
	if say == "":
		return
	var text_w := minf(w, px(420))
	var strip_h := ceilf(_text_h(f_body, 17)) + px(12)
	var sr := Rect2(x, deck_y - strip_h - px(6), text_w, strip_h)
	for _i in blockers.size():
		var old_y := sr.position.y
		for b in blockers:
			if sr.intersects(b):
				sr.position.y = minf(sr.position.y, b.position.y - sr.size.y - px(6))
		if is_equal_approx(old_y, sr.position.y):
			break
	if sr.position.y < (rail_r.end.y + px(6) if rail_r.has_area() else turn_r.end.y + px(6)):
		return
	for b in blockers:
		if sr.intersects(b):
			return
	_panel(sr, "card")
	_text(sr.position.x + px(10), sr.position.y + px(5), _trim(say, f_body, 17, text_w - px(20)), f_body, 17, TEXT2)
	_hit(sr, "", null, tip)
	blockers.append(sr)


func _log(right: float, bottom: float, w: float) -> void:
	log_r = Rect2()
	if not log_enabled:
		return
	var entries := log_lines.slice(maxi(0, log_lines.size() - (1 if log_collapsed else 3)))
	var latest := _lines(str(entries[-1]), f_body, 17, w - px(24)) if not log_collapsed and not entries.is_empty() else PackedStringArray()
	var wrapped := latest.size() > 1
	var h := px(31 if log_collapsed else (145 if wrapped else 119))
	log_r = Rect2(right - w, bottom - h, w, h)
	if foe_r.has_area() and log_r.position.y < foe_r.end.y + px(8):
		log_r.position.y = foe_r.end.y + px(8)
	var x := log_r.position.x + px(12)
	var y := log_r.position.y + px(5)
	_veil(log_r.grow_individual(px(9), px(7), px(9), px(7)), Brand.KEEL_LOG_VEIL, Vector4.ONE * px(9))
	var lw := _text(x, y, "Log", f_med, 17, TEXT, "log", true)
	if not log_follow_folded:
		_glyph("expand" if log_collapsed else "collapse", Vector2(right - px(30), y), 20, TEXT)
	for i in entries.size():
		var tx := x + (lw + px(14) if log_collapsed else 0.0)
		var ty := y if log_collapsed else y + px(28 + i * 26)
		var col := TEXT if i == entries.size() - 1 else TEXT2
		var entry := str(entries[i])
		var room := right - tx - px(41 if log_collapsed else 12)
		if wrapped and i == entries.size() - 1:
			_text(tx, ty, _trim(latest[0], f_body, 17, room), f_body, 17, col, "log", true)
			var tail := " ".join(latest.slice(1))
			if _width(tail, f_body, 17) > room:
				while not tail.is_empty() and _width("..." + tail, f_body, 17) > room:
					tail = tail.substr(1).strip_edges()
				tail = "..." + tail
				_hit(Rect2(tx, ty, right - tx, px(49)), "", null, entry)
			_text(tx, ty + px(24), tail, f_body, 17, col, "log", true)
			continue
		var caption := _trim(entry, f_body, 17, room)
		_text(tx, ty, caption, f_body, 17, col, "log", true)
		if not log_collapsed and caption != entry:
			_hit(Rect2(tx, ty, right - tx, px(25)), "", null, entry)
	var log_tip := "Expand the battle log." if log_collapsed else "Collapse the battle log."
	if log_collapsed and not entries.is_empty():
		log_tip = str(entries[-1]) + "\n" + log_tip
	if not log_follow_folded:
		_hit(Rect2(log_r.position, Vector2(w, px(29))), "log_collapse", null, log_tip + " L opens the full history.")
	blockers.append(log_r)


# ---------------------------------------------------------------- Shared Readout Helpers (kept for tests & tips)

static func _routed_tag(sides) -> String:
	if not (sides is Array) or (sides as Array).is_empty():
		return ""
	var words := ["fore", "stbd", "aft", "port"]
	var names := PackedStringArray()
	for q in sides:
		names.append(words[int(q)])
	return "/".join(names) + " routed"


static func _ratio(value: float, cap: float) -> float:
	return clampf(value / cap, 0.0, 1.0) if cap > 0.0 else 0.0


func _bar(r: Rect2, f: float, col: Color, track: Color) -> void:
	_rect(r, track)
	if f > 0.0:
		_rect(Rect2(r.position, Vector2(r.size.x * f, r.size.y)), col)


static func keyword_tip(line: String) -> String:
	var out := PackedStringArray()
	var keywords := {
		"Braced": "Braced: the ship takes 40% less hull damage until its next turn. A braced ship does not turn or fire. A Sunward ship also covers one adjacent ally facing the same way.",
		"On fire": "On fire: its shields falter and it can no longer repair itself.",
		"focusing its fire": "Focus fire: the enemy fleet favors this ship when it picks targets.",
		"Fired": "Firing ends movement. Glasswright ships alone can keep some movement after firing."}
	for kw in keywords:
		if line.contains(kw):
			out.append(keywords[kw])
	return "\n".join(out)


func _target_tip() -> String:
	var hp := float(target.get("hp", 0))
	var s := "%s\nHull %s / %s" % [str(target.get("name", "")), Campaign.hull_text(hp), Campaign.hull_text(target.get("maxHp", 0))]
	var defenses := str(target.get("defenses", ""))
	if defenses != "":
		s += ", " + defenses
	s += "."
	if float(target.get("shMax", 0)) > 0.0:
		var sh: Array = target.get("sh", [0, 0, 0, 0])
		var parts := PackedStringArray()
		var words := ["prow", "starboard", "rear", "port"]
		var routed: Array = target.get("routed", [])
		for i in mini(sh.size(), 4):
			parts.append("%s %d%s" % [words[i], int(sh[i]), " (routed)" if i in routed else ""])
		s += "\nShield pool %d of %d. Sides catch: %s." % [int(target.get("shp", 0)), int(target.shMax), ", ".join(parts)]
		if bool(target.get("struck_routed", false)):
			s += "\nThis volley hits its %s side, where it routed power: that side catches more, but each hit drains the pool 30%% faster." % words[int(target.get("quad", 0))]
	if str(target.get("line", "")) != "":
		s += "\n" + plain(str(target.line))
	return s


# ---------------------------------------------------------------- Drawing

func _hit_fill(hit: Dictionary) -> Color:
	if hit.get("act", "") == "":
		return Color.TRANSPARENT
	var pressed: bool = _pressed.get("act") == hit.act and _pressed.get("arg") == hit.arg
	if hit.primary:
		return EMBER.lerp(TEXT, 0.24) if pressed else EMBER.lerp(TEXT, 0.10)
	return Color(TEXT, 0.20 if pressed else 0.10)


func _draw() -> void:
	ensure_layout()
	var hovered := hits[_hover] if _hover >= 0 and _hover < hits.size() else {}
	var hr := Rect2(hovered.get("r", Rect2()))
	var fill := _hit_fill(hovered)
	var primary: bool = hovered.get("primary", false)

	for m in marks:
		match m.k:
			"veil":
				_paint_veil(m.r, m.a, m.f)
			"panel":
				_paint_panel(m)
			"rect":
				draw_rect(m.r, m.col)
			"line":
				draw_line(m.a, m.b, m.col, m.w)
			"glyph":
				draw_texture_rect(Icons.glyph(m.id), m.r, false, m.col)
			"tex":
				draw_texture_rect(m.tex, m.r, false, m.col)
			"ship":
				_paint_silhouette(m)
			"paper_doll":
				_paint_paper_doll(m)
			"section_tile":
				_paint_section_tile(m)
			"portrait":
				draw_texture_rect(m.tex, m.r, false)

	if not primary and fill.a > 0.0 and not _hovered_has_panel():
		draw_rect(hr, fill)

	for it in items:
		var p := Vector2(it.x, it.y + it.asc)
		if bool(it.get("backing", false)):
			var bg_r := Rect2(it.x - px(4), it.y - px(1), it.w + px(8), it.h + px(2))
			draw_style_box(H5.section_plate_box(), bg_r)
		if bool(it.edge):
			draw_string_outline(it.f, p, it.t, HORIZONTAL_ALIGNMENT_LEFT, -1, int(px(it.size)), int(maxf(2.0, px(3))), Brand.KEEL_TEXT_EDGE)
		draw_string(it.f, p, it.t, HORIZONTAL_ALIGNMENT_LEFT, -1, int(px(it.size)), it.col)


func _hovered_has_panel() -> bool:
	if _hover < 0:
		return false
	for m in marks:
		if m.k == "panel" and int(m.get("hit", -1)) == _hover:
			return true
	return false


func _paint_panel(m: Dictionary) -> void:
	var r: Rect2 = m.r
	var style: String = m.style
	var hi := int(m.get("hit", -1))
	var is_hov := hi >= 0 and hi == _hover
	var is_prs := false
	if hi >= 0 and hi < hits.size():
		var h: Dictionary = hits[hi]
		is_prs = _pressed.get("act") == h.act and _pressed.get("arg") == h.arg
	match style:
		"deck":
			draw_style_box(H5.deck_box(), r)
		"well":
			draw_style_box(H5.well_box(), r)
		"card":
			draw_style_box(H5.card_box(), r)
		"ember":
			var st := "pressed" if is_prs else ("hover" if is_hov else "normal")
			draw_style_box(H5.ember_box(st), r)
		"btn":
			var st := "pressed" if is_prs else ("hover" if is_hov else "normal")
			draw_style_box(H5.btn_box(st), r)
		"btn_active":
			var st := "pressed" if is_prs else ("hover" if is_hov else "active")
			draw_style_box(H5.btn_box(st), r)
		"btn_disabled":
			draw_style_box(H5.btn_box("disabled"), r)
		"shield_track":
			draw_style_box(H5.shield_bar_track_box(), r)
		"shield_fill":
			draw_style_box(H5.shield_bar_fill_box(), r)
		"fleet", "fleet_active":
			draw_style_box(H5.fleet_slot_box(style == "fleet_active"), r)
			if is_hov and hi >= 0 and str(hits[hi].act) != "":
				draw_rect(r, Color(TEXT, 0.14 if is_prs else 0.08))


func _paint_section_tile(m: Dictionary) -> void:
	var r: Rect2 = m.r
	if bool(m.get("lost", false)):
		var hatch := H5.theme_tex("breach_hatch")
		if hatch != null:
			draw_texture_rect(hatch, r, true)
		else:
			draw_rect(r, Color("#260e0d"))
		draw_rect(r, H5.SEC_BROKEN_EDGE, false, maxf(1.5, px(1.5)))
	else:
		var plate := H5.theme_tex("section_tile")
		if plate != null:
			draw_texture_rect(plate, r, false, m.col)
		else:
			draw_rect(r, m.col)


func _paint_paper_doll(m: Dictionary) -> void:
	var bounds: Rect2 = m.r
	var doll := H5.paper_doll(str(m.code), bool(m.flip))
	if doll.is_empty():
		return
	var hull_r := _doll_image_rect(bounds, doll)

	# Zero circular shield halos: shields read via the horizontal Glacier bar below the well.
	var secs: Array = m.sections
	var zones: Dictionary = doll.get("zones", {})
	var broken: Dictionary = doll.get("broken", {})
	var keys := ["prow", "mid", "eng"]
	for i in 3:
		var zk: String = keys[i]
		var sinfo: Dictionary = secs[i] if i < secs.size() else {"fraction": 1.0, "lost": false}
		var lost := bool(sinfo.get("lost", false))
		var frac := clampf(float(sinfo.get("fraction", 1.0)), 0.0, 1.0)
		if lost:
			var btex: Texture2D = broken.get(zk)
			if btex != null:
				draw_texture_rect(btex, hull_r, false)
		else:
			var ztex: Texture2D = zones.get(zk)
			if ztex != null:
				var col := H5.SEC_INTACT if frac >= 0.999 else H5.SEC_DAMAGED_BG.lerp(H5.SEC_DAMAGED, clampf(frac, 0.2, 1.0))
				draw_texture_rect(ztex, hull_r, false, col)


func _paint_silhouette(m: Dictionary) -> void:
	var tex := Icons.silhouette(m.id)
	if tex == null:
		return
	var bounds: Rect2 = m.r
	var source := tex.get_size()
	var fit := source * minf(bounds.size.x / source.x, bounds.size.y / source.y)
	var r := Rect2(bounds.get_center() - fit * 0.5, fit)
	var missing := 1.0 - float(m.health)
	if missing > 0.0:
		var cut := source.x * missing
		draw_texture_rect_region(tex, Rect2(r.position, Vector2(fit.x * missing, fit.y)), Rect2(0, 0, cut, source.y), Color(DMG, 0.7))
		if missing < 1.0:
			draw_texture_rect_region(tex, Rect2(r.position + Vector2(fit.x * missing, 0), Vector2(fit.x * (1.0 - missing), fit.y)), Rect2(cut, 0, source.x - cut, source.y), m.col)
	else:
		draw_texture_rect(tex, r, false, m.col)


static func _strength(r: Rect2, f: Vector4, at: Vector2) -> float:
	if not r.has_point(at):
		return 0.0
	var a := minf(clampf((at.x - r.position.x) / maxf(f.x, 0.001), 0.0, 1.0), clampf((r.end.x - at.x) / maxf(f.z, 0.001), 0.0, 1.0))
	var b := minf(clampf((at.y - r.position.y) / maxf(f.y, 0.001), 0.0, 1.0), clampf((r.end.y - at.y) / maxf(f.w, 0.001), 0.0, 1.0))
	return minf(a, b)


func _paint_veil(r: Rect2, alpha: float, f: Vector4) -> void:
	var xs := [r.position.x, r.position.x + f.x, r.end.x - f.z, r.end.x]
	var ys := [r.position.y, r.position.y + f.y, r.end.y - f.w, r.end.y]
	for i in 3:
		for j in 3:
			if xs[i + 1] <= xs[i] or ys[j + 1] <= ys[j]:
				continue
			var points := PackedVector2Array([Vector2(xs[i], ys[j]), Vector2(xs[i + 1], ys[j]), Vector2(xs[i + 1], ys[j + 1]), Vector2(xs[i], ys[j + 1])])
			var cols := PackedColorArray()
			for p in points:
				var a := _strength(r.grow(0.001), f, p)
				cols.append(Color(0, 0, 0, alpha * a))
			draw_polygon(points, cols)


func dark_at(p: Vector2) -> float:
	var keep := 1.0
	for m in marks:
		if m.k == "veil":
			keep *= 1.0 - float(m.a) * _strength(m.r, m.f, p)
		elif m.k == "panel" and Rect2(m.r).has_point(p):
			keep *= 1.0 - Brand.KEEL_VEIL
	return 1.0 - keep


func _has_point(p: Vector2) -> bool:
	ensure_layout()
	if (not playing and sheet_r.has_point(p)) or log_r.has_point(p) or hit_at(p) >= 0:
		return true
	for b in blockers:
		if b.has_point(p):
			return true
	return false


func hit_at(p: Vector2) -> int:
	for i in range(hits.size() - 1, -1, -1):
		if Rect2(hits[i].r).has_point(p):
			return i
	return -1


func _gui_input(e: InputEvent) -> void:
	ensure_layout()
	if e is InputEventMouseMotion:
		if (e.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			_pressed = {}
		_hover = hit_at(e.position)
		var h := hits[_hover] if _hover >= 0 and _hover < hits.size() else {}
		mouse_default_cursor_shape = CURSOR_POINTING_HAND if h.get("act", "") != "" else CURSOR_ARROW
		hover_tip.emit(str(h.get("tip", "")), Rect2(h.get("r", Rect2())).position)
		queue_redraw()
	elif e is InputEventMouseButton:
		accept_event()
		if e.button_index == MOUSE_BUTTON_LEFT:
			_pressed = {}
			queue_redraw()
		if not e.pressed:
			return
		if not playing and e.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and rail_r.has_point(e.position):
			fleet_page += -1 if e.button_index == MOUSE_BUTTON_WHEEL_UP else 1
			mark()
			return
		if e.button_index == MOUSE_BUTTON_LEFT:
			var i := hit_at(e.position)
			if i < 0:
				return
			var h := hits[i]
			if h.act == "":
				return
			_pressed = h
			if h.act == "fleet_page":
				fleet_page += int(h.arg)
				mark()
			else:
				act.emit(h.act, h.arg)


# Issue 3111 run 2 (Dec 5 verified list item 10): the big number beside the volley's total damage covers every bearing gun,
# so with guns at different odds it shows their range ("53-82%"), and the tip lists each gun's own chance.
static func odds_text(target: Dictionary) -> String:
	var hi := int(target.get("hit", 0))
	var lo := int(target.get("hit_lo", hi))
	return "%d%%" % hi if lo >= hi or int(target.get("bearing", 0)) <= 1 else "%d-%d%%" % [lo, hi]


static func odds_tip(target: Dictionary) -> String:
	var bearing := int(target.get("bearing", 0))
	var gun := str(target.get("gun", ""))
	if bearing <= 1:
		return "%d%% to hit%s." % [int(target.get("hit", 0)), " with " + gun if gun != "" else ""]
	var bits: Array = []
	for g in target.get("per_gun", []):
		bits.append("%s %d%%" % [str(g[0]), int(g[1])])
	return "To hit: %s. Damage is the expected total of all %d bearing guns." % [", ".join(bits), bearing]
