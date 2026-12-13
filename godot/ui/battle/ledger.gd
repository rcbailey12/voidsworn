extends Control
## KEEL: two corner clusters, a decision shelf, and a floating battle log.
## layout() builds the exact words, art, and hit regions that _draw() uses.

signal act(name: String, arg: Variant)
signal hover_tip(bb: String, at: Vector2)

const GS := preload("res://ui/theme/glass_shell.gd")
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
const SHELF_H := 248.0
const FLEET_H := 49.0
const FLEET_SLOT_W := 84.0
const FLEET_PAGING_W := 59.0
const COMPACT_MARGIN := 20.0
const MARGIN := 40.0
const ORDER_SLOTS := ["brace", "ability", "turn", "ram", "board", "command",
	"strike", "screen", "hunt", "role", "undo", "cancel"]

var k := 1.0
var top := {}
var info := {}
var nem := {}
var rows: Array = []
var ship := {}
var playing := false   # issue 1708 (Ryan, Nov 22): an event is playing; the bottom sheet steps aside until it ends
var target := {}
var card := {}
var cmd := {}
var ask := {}
var log_lines: Array = []
var log_enabled := true
var log_collapsed := false
var log_follow_folded := false
var phase := {}
var retreat := {}
var detail_bb := ""

var items: Array[Dictionary] = []
var marks: Array[Dictionary] = []
var hits: Array[Dictionary] = []
var sheet_r := Rect2()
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


static var _tag_re: RegEx = null   # not GPU: compiled text patterns, built once (issue 1437 item 9)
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


func _text(x: float, y: float, s: String, f: Font, fs: float, col: Color, role := "", edge := false) -> float:
	if s == "":
		return 0.0
	var n := int(px(fs))
	var w := _width(s, f, fs)
	var face := "BigShoulders" if f == f_name else ("AzeretMono" if f == f_num else "Barlow")
	items.append({"t": s, "x": x, "y": y, "w": w, "h": _text_h(f, fs), "asc": f.get_ascent(n), "size": fs,
		"f": f, "face": face, "col": col, "role": role, "edge": edge})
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
	marks.append({"k": "line", "a": a, "b": b, "col": col, "w": maxf(1, px(w))})


func _veil(r: Rect2, alpha: float, feather: Vector4) -> void:
	marks.append({"k": "veil", "r": r, "a": alpha, "f": feather})


func _glyph(id: String, p: Vector2, s: float, col := TEXT, action := false) -> void:
	marks.append({"k": "glyph", "id": id, "r": Rect2(p, Vector2.ONE * px(s)), "col": col, "action": action})


func _silhouette(code: String, r: Rect2, col: Color, health: float) -> void:
	if code != "":
		marks.append({"k": "ship", "id": code, "r": r, "col": col, "health": health})


func _hit(r: Rect2, name: String, arg: Variant = null, tip := "", primary := false) -> void:
	if name != "" or tip != "":
		hits.append({"r": r, "act": name, "arg": arg, "tip": tip, "primary": primary})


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
		# Only an executable plan has both a live confirm and a plan shortcut row.
		var planned: bool = not str(card.get("keys", "")).is_empty()
		var hint: String = str(card.get("hint", ""))
		return {"label": "Confirm plan" if planned else label, "act": "confirm", "glyph": glyph,
			"planned": planned, "tip": label + "\n" + hint if planned else hint + "\nEsc cancels."}
	if card.is_empty() and bool(top.get("end_on", false)) and top.get("end_text", "") == "End turn":
		return {"label": "End turn", "act": "end", "glyph": "end", "tip": "End your turn; the enemy moves."}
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
	log_r = Rect2()


func layout() -> void:
	if f_name == null:
		var faces := Brand.keel_faces()
		f_name = faces[0]; f_body = faces[1]; f_med = faces[2]; f_num = faces[3]
	_clear_layout()
	# A startup or headless control can be too small even for the compact shelf.
	var vs := size
	var min_width := 2 * px(COMPACT_MARGIN) + px(FLEET_SLOT_W) + px(FLEET_PAGING_W)
	if vs.x < min_width or vs.y < px(SHELF_H):
		vs = Vector2(1920, 1080) * k
	var compact := vs.x < px(1510)
	var pad := px(COMPACT_MARGIN if compact else MARGIN)
	var top_y := px(32 if not compact else 16)
	var usable := vs.x - 2 * pad
	var turn_w := minf(px(435), usable * 0.43)
	var shelf_y := vs.y - px(SHELF_H)
	sheet_r = Rect2(0, shelf_y, vs.x, vs.y - shelf_y)   # kept while hidden too: tips and toasts still place above it
	if ask.get("kind") == "skill_target":
		_rect(Rect2(Vector2.ZERO, vs), GS.INK)
		_prompt(pad, top_y, turn_w)
		_fleet(pad, vs.y - px(FLEET_H), usable)
		_hover = hit_at(get_local_mouse_position()) if is_inside_tree() else -1
		_dirty = false
		return
	var foe_w := minf(px(470), usable * 0.49)
	_turn_block(Rect2(pad, top_y, turn_w, 0))
	_top_right(Rect2(vs.x - pad - foe_w, top_y, foe_w, 0))
	if playing and not enemy_turn():
		# issue 1708: while a player move or volley plays, the whole bottom sheet (ship, guns, odds, orders, fleet)
		# leaves so the scene has the screen; the log stays where it was, and the sheet pops back when the event ends
		_log(vs.x - pad, shelf_y - px(12), minf(px(540), usable * 0.58))
		_hover = hit_at(get_local_mouse_position()) if is_inside_tree() else -1
		_dirty = false
		return   # no blocker either (Neon on PR 1709): clicks and camera drags reach the scene while the sheet is away
	_veil(sheet_r, Brand.KEEL_VEIL, Vector4(0, px(17), 0, 0))
	blockers.append(sheet_r)
	var y := shelf_y + px(28)
	var gap := px(15 if compact else 22)
	var room := usable - gap * 3
	var foot := vs.y - px(FLEET_H)
	if enemy_turn():
		var half := (usable - gap * 2) * 0.5
		var mine_w := half * (0.49 if compact else 0.52)
		_ship_block(Rect2(pad, y, mine_w, foot - y), compact)
		_enemy_paused_orders(Rect2(pad + mine_w + gap, y, half - mine_w, foot - y))
		_enemy_actor(Rect2(pad + half + gap * 2, y, half, foot - y))
		_fleet(pad, foot, usable)
		_log(vs.x - pad, shelf_y - px(12), minf(px(540), usable * 0.58))
		_hover = hit_at(get_local_mouse_position()) if is_inside_tree() else -1
		_dirty = false
		return
	var ship_w := room * (0.245 if compact else 0.325)
	var gun_w := room * 0.248
	# issue 3225 item 7: the weapon column widens (out of the ship block's spare room) until every gun name fits whole
	var gun_need := _gun_need()
	if gun_need > gun_w:
		var extra := minf(gun_need - gun_w, maxf(0.0, ship_w - room * 0.245))
		gun_w += extra
		ship_w -= extra
	var target_w := room * (0.235 if compact else 0.187)
	var action_w := room - ship_w - gun_w - target_w
	var gun_x := pad + ship_w + gap
	var target_x := gun_x + gun_w + gap
	var action_x := target_x + target_w + gap
	_ship_block(Rect2(pad, y, ship_w, foot - y), compact)
	_ship_losses(pad, shelf_y, ship_w, usable)
	var after_guns := _guns(gun_x, y, gun_w)
	var after_odds := _target_block(target_x, y, target_w, compact)
	_status(gun_x, maxf(after_guns, after_odds) + px(3), gun_w + gap + target_w, foot)
	var primary := _action()
	# Issue 3540: keep the action text below the 17 px top veil feather and the plan key hint clear of the orders grid,
	# without shrinking the 56 px action (docs/playbooks/screens.md "One box per screen") or the plan's dedicated key row.
	var action_y := shelf_y + px(11)
	if not primary.is_empty():
		_action_box(Rect2(action_x, action_y, action_w, px(56)), primary)
		# issue 1589 (Ryan, Nov 22; Artoo on PR 1643): an open plan's keys get their own row under the action, so no
		# odds or status height can push them off the sheet
		var keys := plain(str(card.get("keys", "")))
		if keys != "" and str(primary.get("act", "")) == "confirm":
			# issue 3001 (UX07): at the 17 px floor like every other word on the sheet (it was 16)
			var kl: String = keys if _width(keys, f_body, 17) <= action_w else "Enter go · Backspace undo · Esc clear"
			_text(roundf(action_x + (action_w - _width(kl, f_body, 17)) * 0.5), action_y + px(57), kl, f_body, 17, TEXT2, "keys")
	if mine_turn() and ask.is_empty():
		# The orders always start under the plan key row (reserved even when no plan is open, so they never jump),
		# 2 px clear of it at every scale.
		_orders(action_x, roundf(action_y + px(57) + _text_h(f_body, 17) + px(2)), action_w, foot, primary)
	_fleet(pad, foot, usable)
	_log(vs.x - pad, shelf_y - px(12), minf(px(540), usable * 0.58))
	_captain_card(pad, shelf_y, ship_w)
	_hover = hit_at(get_local_mouse_position()) if is_inside_tree() else -1
	_dirty = false


func _enemy_paused_orders(r: Rect2) -> void:
	if ship.is_empty():
		return
	var x := r.position.x
	var y := r.position.y
	_text(x, y, _trim("Guns and orders on hold", f_med, 17, r.size.x), f_med, 17, TEXT3, "enemy_paused")
	var guns: Array = ship.get("weapons", [])
	var gun_rows := ceili(guns.size() / 2.0)
	for i in guns.size():
		var g: Dictionary = guns[i]
		var cell := Vector2(x + (i % 2) * r.size.x * 0.5, y + px(26 + floori(i * 0.5) * 22))
		_glyph(Icons.weapon(str(g.get("kind", ""))), cell, 20, TEXT3)
		_text(cell.x + px(24), cell.y, _trim(str(g.get("name", "")), f_body, 17, r.size.x * 0.5 - px(28)), f_body, 17, TEXT3, "enemy_paused_gun")
	var labels := PackedStringArray(["End ship", "Next ship"])
	for o in ship.get("orders", []):
		var id := str(o.get("act", ""))
		if id == "rotr" or id in ["ram", "board"]:
			continue
		var label := _without_key(str(o.get("text", "")))
		var ability := str(o.get("ability", ""))
		if id == "rotl":
			label = "Turn"
		elif ability == "reload":
			label = "Reload"
		elif ability == "focus":
			label = "Focus fire"
		labels.append(label)
	var order_y := y + px(31 + gun_rows * 22)
	var cols := 2 if r.size.x < px(240) else 3
	for i in labels.size():
		var row_y := order_y + px(floori(float(i) / cols) * 22)
		if row_y + px(22) > r.end.y:
			break
		_text(x + float(i % cols) * r.size.x / cols, row_y,
			_trim(labels[i], f_body, 17, r.size.x / cols - px(9)), f_body, 17, TEXT3, "enemy_paused_order")


func _enemy_actor(r: Rect2) -> void:
	var actor: Dictionary = phase.get("actor", {})
	var who := str(actor.get("name", ""))
	var x := r.position.x
	var y := r.position.y
	var room := r.size.x - _width("Enemy turn:  is acting", f_name, 28)
	var heading := "Enemy turn" if who == "" else "Enemy turn: %s is acting" % _trim(who, f_name, 28, room)
	_line(Vector2(x - px(12), y), Vector2(x - px(12), r.end.y - px(8)), GS.LINE, 1)
	_text(x, y, _trim(heading, f_name, 28, r.size.x), f_name, 28, TEXT, "enemy_actor_heading")
	if who == "":
		return
	_text(x, y + px(37), _trim(str(actor.get("cls", "")), f_body, 18, r.size.x), f_body, 18, TEXT2, "enemy_actor_class")
	var weapons: PackedStringArray = actor.get("weapons", PackedStringArray())
	var armed_with := "Weapons: " + ", ".join(weapons) if not weapons.is_empty() else "No ship weapons"
	var firing := str(actor.get("firing", ""))
	var weapons_y := y + px(68)
	if firing != "":
		_text(x, y + px(68), _trim("Last fired: " + firing, f_body, 20, r.size.x), f_body, 20, TEXT, "enemy_actor_firing")
		weapons_y = y + px(99)
	for line in _lines(armed_with, f_body, 17, r.size.x).slice(0, 2):
		_text(x, weapons_y, _trim(line, f_body, 17, r.size.x), f_body, 17, TEXT2, "enemy_actor_weapons")
		weapons_y += px(22)


func _turn_block(r: Rect2) -> void:
	var x := r.position.x
	var y := r.position.y
	var w := r.size.x
	var patch := marks.size()
	var first_word := items.size()
	_veil(Rect2(), Brand.KEEL_VEIL, Vector4(px(16), px(12), px(23), px(20)))
	_text(x, y, "Round %d" % int(top.get("round", 1)), f_body, 18, TEXT2)
	y += px(26)
	var turn := str(top.get("turn", ""))
	if enemy_turn():
		turn = "Enemy turn"
	elif mine_turn():
		turn = "Your turn"
	var tw := _text(x, y, turn, f_med, 23, EMBER if mine_turn() else TEXT)
	var cx := x + tw + px(18)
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
	var cw := _text(cx, y + px(4), _trim(count, f_body, 17, x + w - cx), f_body, 17, TEXT2)
	if cw > 0:
		_hit(Rect2(cx, y, cw, px(28)), "", null, tip)
	y += px(34)
	if enemy_turn() and float(phase.get("p", -1)) >= 0.0:
		_line(Vector2(x, y), Vector2(x + w, y), GS.SHEET_HAIR, 2)
		_line(Vector2(x, y), Vector2(x + w * clampf(float(phase.p), 0, 1), y), TEXT2, 2)
		y += px(7)
	y = _paragraph(x, y, plain(str(top.get("objective", ""))), w, 2)
	var bounds := Rect2(x, r.position.y, w, y - r.position.y)
	if not enemy_turn() or float(phase.get("p", -1)) < 0.0:
		bounds = _fit_corner(bounds, first_word)
	marks[patch].r = Rect2(bounds.position - Vector2(px(16), px(12)), bounds.size + Vector2(px(39), px(32)))
	blockers.append(bounds)
	# Allow the full two-line objective and enemy progress strip so comms do not move when either changes.
	var comms_y := r.position.y + px(26 + 34 + 7 + 15) + 2 * (ceilf(_text_h(f_body, 17)) + px(2))
	if comms_y + px(80) <= sheet_r.position.y:
		comms_slot = Rect2(x, comms_y, minf(px(420), w), px(80))
	if not ask.is_empty():
		_prompt(x, y + px(22), w)


func _prompt(x: float, y0: float, w: float) -> void:
	var patch := marks.size()
	_veil(Rect2(), Brand.KEEL_VEIL, Vector4(px(12), px(12), px(16), px(14)))
	_name(Rect2(x, y0, w, px(36)), str(ask.get("n", "")), 30)
	var y := _paragraph(x, y0 + px(38), str(ask.get("q", "")), w, 4, TEXT) + px(7)
	var i := 0
	for o in ask.get("opts", []):
		i += 1
		var b := Rect2(x, y, w, px(32))
		_text(x, y + px(4), str(i), f_num, 18, EMBER)
		_text(x + px(32), y + px(3), _trim(str(o.get("n", "")), f_med, 19, w - px(32)), f_med, 19, TEXT)
		_hit(b, "ask", str(o.get("id", "")), str(o.get("d", "")))
		y += px(34)
	var bounds := Rect2(x, y0, w, y - y0)
	marks[patch].r = Rect2(bounds.position - Vector2(px(12), px(12)), bounds.size + Vector2(px(28), px(26)))
	blockers.append(bounds)


func _top_right(r: Rect2) -> void:
	var xr := r.end.x
	var y := r.position.y
	var patch := marks.size()
	var first_word := items.size()
	_veil(Rect2(), Brand.KEEL_VEIL, Vector4(px(25), px(12), px(14), px(20)))
	var mw := _right(xr, y, "Menu", f_med, 19, TEXT2)
	_hit(Rect2(xr - mw - px(6), y - px(5), mw + px(12), px(30)), "menu", null, "Settings, Controls, view options, retreat and quit.")
	if bool(retreat.get("on", false)):
		var rx := xr - mw - px(24)
		var disabled := bool(retreat.get("off", false))
		var rw := _right(rx, y, "Retreat", f_med, 19, TEXT3 if disabled else TEXT, "join" if disabled else "")
		_hit(Rect2(rx - rw - px(4), y - px(5), rw + px(8), px(30)), "" if disabled else "retreat", null, "Review the cost before you retreat. Esc cancels.")
	y += px(36)
	var hw := 0.0
	if int(info.get("heat", -1)) >= 0:
		hw = _right(xr, y, str(clampi(int(info.heat), 0, 9)), f_num, 18, TEXT)
		hw += px(8) + _right(xr - hw - px(8), y, "Threat", f_body, 18, TEXT3, "join")
		_hit(Rect2(xr - hw - px(4), y - px(3), hw + px(8), px(27)), "", null, str(info.get("heat_tip", "Threat: the run's difficulty level, up to 9.")))
		hw += px(20)
	var faction := str(info.get("foe_name", ""))
	if faction != "":
		var n := int(info.get("foe_ships", 0))
		_right(xr - hw, y, _trim("%s, %d ship%s" % [faction, n, "" if n == 1 else "s"], f_med, 19, r.size.x - hw), f_med, 19, TEXT)
		y += px(30)
	if not nem.is_empty():
		var dw := _right(xr, y, "Hover for details", f_body, 17, TEXT3, "join") + px(13)
		var nw := _width("Hunter", f_med, 19) + px(11)
		var nm := str(nem.get("name", ""))
		if str(nem.get("state", "")) != "":
			nm += " (%s)" % str(nem.state)
		var used := _right(xr - dw, y, _trim(nm, f_med, 19, r.size.x - dw - nw), f_med, 19, TEXT)
		_right(xr - dw - used - px(11), y, "Hunter", f_med, 19, NEM)
		_hit(Rect2(xr - dw - used - nw, y - px(3), dw + used + nw + px(4), px(28)), "", null, _nem_tip())
		y += px(24)
	var bounds := _fit_corner(Rect2(r.position, Vector2(r.size.x, y - r.position.y)), first_word)
	marks[patch].r = Rect2(bounds.position - Vector2(px(25), px(12)), bounds.size + Vector2(px(39), px(32)))
	blockers.append(bounds)


func _fit_corner(r: Rect2, first_word: int) -> Rect2:
	var left := r.end.x
	var right := r.position.x
	for i in range(first_word, items.size()):
		var word := item_rect(items[i])
		left = minf(left, word.position.x)
		right = maxf(right, word.end.x)
	return Rect2(left, r.position.y, right - left, r.size.y)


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


func _captain_card(x: float, shelf_y: float, ship_w: float) -> void:
	var cap = ship.get("captain_data")
	if not cap is Dictionary or cap.is_empty():
		return
	var width := minf(px(420), ship_w)
	var face := px(48)
	var copy_w := width - face - px(30)
	if copy_w < px(60):
		return
	var call := str(cap.get("callsign", ""))
	var full_name := str(cap.get("full_name", "Captain"))
	var trait_line := str(cap.get("trait_line", ""))
	# issue 3225 item 4: no perk, no floating card; the captain's name stays on the ship name's hover (_captain_hover)
	if trait_line.is_empty():
		return
	var card_r := Rect2(x, shelf_y - px(98), width, px(86))
	# Attach to the existing selected-ship shelf. If its ST-A loss strip is present, stack above that strip.
	for i in blockers.size():
		var old_y := card_r.position.y
		for blocker in blockers:
			if card_r.intersects(blocker):
				card_r.position.y = minf(card_r.position.y, blocker.position.y - card_r.size.y - px(5))
		if is_equal_approx(old_y, card_r.position.y):
			break
	if card_r.position.y < comms_slot.end.y + px(8):
		return
	_veil(card_r, Brand.KEEL_VEIL, Vector4(0, px(5), px(12), px(5)))
	marks.append({"k": "portrait", "id": "captain", "r": Rect2(card_r.position + Vector2(0, px(19)), Vector2.ONE * face),
		"tex": CaptainFace.captain(cap)})
	var tx := x + face + px(10)
	var ty := card_r.position.y + px(7)
	_text(tx, ty, _trim(call if not call.is_empty() else full_name, f_med, 19, copy_w), f_med, 19, TEXT)
	var trait_y := ty + ceilf(_text_h(f_med, 19)) + px(2)
	_paragraph(tx, trait_y, trait_line, copy_w, 2)
	var tip := full_name + (" / " + call if not call.is_empty() else "")
	_hit(card_r, "", null, tip + "\n" + trait_line)
	blockers.append(card_r)


# The captain line for the ship name's hover when the shelf shows no captain card (no perk yet).
func _captain_hover() -> String:
	var cap = ship.get("captain_data")
	if not cap is Dictionary or cap.is_empty() or str(cap.get("trait_line", "")) != "":
		return ""
	var call := str(cap.get("callsign", ""))
	return "\nCaptain %s%s. No captain perk yet." % [str(cap.get("full_name", "Captain")), (" / " + call) if call != "" else ""]


func _ship_block(r: Rect2, compact: bool) -> void:
	var x := r.position.x
	var y := r.position.y
	if ship.is_empty():
		return   # issue 3225 item 3: the status line already says "Pick a ship: click one of yours or press Tab."
	var nm := str(ship.get("name", ""))
	var left := r.size.x if compact else r.size.x * 0.52
	var bars_x := x if compact else x + left + px(14)
	var bars_w := r.end.x - bars_x
	_name(Rect2(x, y, left, px(41)), nm, 36, NEM if _is_nem(nm) else TEXT)
	var cls := str(ship.get("cls", ""))
	_text(x, y + px(43), _trim(cls, f_body, 18, left), f_body, 18, TEXT2)
	_hit(Rect2(x, y, left, px(65)), "", null, detail_bb + _captain_hover())
	var mv: Array = ship.get("move", [])
	if ship.get("side") == "player" and mv.size() == 2:
		_glyph("move", Vector2(x, y + px(69)), 20, TEXT2)
		_text(x + px(28), y + px(67), "Move %d / %d" % [int(mv[0]), int(mv[1])], f_num, 17, TEXT2)
	var hp := float(ship.get("hp", 0))
	var mx := float(ship.get("maxHp", 1))
	var h := _ratio(hp, mx)
	var shape := Rect2(bars_x, y, bars_w, px(42)) if not compact else Rect2(x + left * 0.62, y + px(64), left * 0.38, px(27))
	_silhouette(str(ship.get("code", "")), shape, TEXT, h)
	if not compact:
		_hit(shape, "", null, detail_bb)
	var yy := y + px(95 if compact else 54)
	_integrity(bars_x, yy, bars_w, "Shield", float(ship.get("shp", 0)), float(ship.get("shMax", 0)), true, _routed_tag(ship.get("routed", [])))
	_integrity(bars_x, yy + px(43), bars_w, "Hull", hp, mx, false)
	_hit(Rect2(bars_x, yy, bars_w, px(82)), "", null, detail_bb)


func _ship_losses(x: float, shelf_y: float, ship_w: float, usable: float) -> void:
	var losses: PackedStringArray = ship.get("section_losses", PackedStringArray())
	if losses.is_empty():
		return
	var width := minf(usable, maxf(ship_w, px(380)))
	var rows := PackedStringArray()
	for loss in losses:
		rows.append_array(_lines(loss, f_body, 17, width - px(12)))
	var line_h := ceilf(_text_h(f_body, 17)) + px(2)
	var strip := Rect2(x - px(8), shelf_y - rows.size() * line_h - px(18), width + px(16), rows.size() * line_h + px(18))
	_veil(strip, Brand.KEEL_VEIL, Vector4(0, px(9), px(9), 0))
	blockers.append(strip)
	for i in rows.size():
		_text(x, strip.position.y + px(12) + i * line_h, rows[i], f_body, 17, TEXT)
	_hit(strip, "", null, detail_bb)


# issue 1446: "stbd routed" for the KEEL shield readout (quad order prow, starboard, rear, port)
static func _routed_tag(sides) -> String:
	if not (sides is Array) or (sides as Array).is_empty():
		return ""
	var words := ["fore", "stbd", "aft", "port"]   # short, so the tag fits beside the numbers (the ship tip spells them out)
	var names := PackedStringArray()
	for q in sides:
		names.append(words[int(q)])
	return "/".join(names) + " routed"


static func _ratio(value: float, cap: float) -> float:
	return clampf(value / cap, 0, 1) if cap > 0 else 0.0


func _integrity(x: float, y: float, w: float, label: String, value: float, cap: float, shield: bool, tag := "") -> void:
	var col := GLACIER if shield else (DMG if value < cap - 0.5 else TEXT)
	_glyph("shield" if shield else "hull", Vector2(x, y), 20, col)
	var lw := _text(x + px(27), y, label, f_med, 17, TEXT2)
	var numbers := "%s / %s" % [Campaign.hull_text(value), Campaign.hull_text(cap)] if cap > 0 else "None"
	_right(x + w, y, numbers, f_num, 17, col, "shield" if shield else "figure")
	if tag != "":
		# issue 1446 (R246): the routed side, in the shield colour, between the label and the numbers
		var room := w - px(27) - lw - px(8) - _width(numbers, f_num, 17) - px(8)
		var shown := _trim(tag, f_med, 17, room)
		if room > px(24) and shown != "":
			var tx := x + px(27) + lw + px(8)
			_text(tx, y, shown, f_med, 17, GLACIER, "shield")
	_bar(Rect2(x, y + px(24), w, px(9)), _ratio(value, cap), GLACIER if shield else TEXT, GS.SHIELD_TRACK if shield else Color(DMG, 0.25))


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


func _status(x: float, y: float, w: float, foot: float) -> void:
	var fl := plain(str(ship.get("flags", "")))
	if plain(str(card.get("keys", ""))) != "":   # issue 1589: an open plan says what it does (its keys sit under the action)
		var plan_say := plain(str(card.get("say", "")))
		if y + px(23) > foot:
			return
		var plan_end := _paragraph(x, y, plan_say, w, mini(2, int((foot - y) / (ceilf(_text_h(f_body, 17)) + px(2)))))
		_hit(Rect2(x, y, w, plan_end - y), "", null, plain(str(card.get("hint", ""))) + ("\n" + fl if fl != "" else ""))
		return
	var say := fl if fl != "" else plain(str(card.get("say", "")))
	if say == "" or y + px(23) > foot:
		return
	var def := keyword_tip(fl)
	if fl != "":
		var id := "focus" if "focusing" in fl else ("brace" if "Braced" in fl else "battery")
		_glyph(id, Vector2(x, y), 20, TEXT2)
		x += px(28)
		w -= px(28)
	var end := _paragraph(x, y, say, w, mini(2, int((foot - y) / (ceilf(_text_h(f_body, 17)) + px(2)))))
	_hit(Rect2(x, y, w, end - y), "", null, say + ("\n" + def if def != "" else ""))


func _guns(x: float, y: float, w: float) -> float:
	var weapons: Array = ship.get("weapons", [])
	var step := px(24 if weapons.size() > 4 else 36)
	var mine: bool = ship.get("side") == "player" and mine_turn() and ask.is_empty()
	for gun in weapons:
		var hit_v := int(gun.get("hit", -1))
		var why := str(gun.get("why", ""))
		var dist := int(gun.get("distance", -1))
		var max_dist := int(gun.get("range", 1))
		var active := bool(gun.get("armed", false))
		var col := TEXT if hit_v >= 0 or (dist < 0 and bool(gun.get("ready", false))) else TEXT2
		# Point defense never aims at a ship. Offline, spent and reload states also take priority over target range.
		var is_flak := str(gun.get("kind", "")) == "flak"
		var result := "Ready"
		if why == "offline":
			result = "Offline"
		elif why.begins_with("reloading "):
			result = "CD " + why.get_slice(" ", 1)
		elif why == "fired":
			result = "Fired"
		elif is_flak:
			result = "Defense"
		elif hit_v >= 0:
			result = "%d%%" % hit_v
		elif dist > max_dist:
			result = "Out"
		elif why not in ["", "ready"]:
			result = "No shot" if dist >= 0 else why.capitalize()
		var rw := maxf(_width(result, f_num, 17), px(46))
		var band_w := clampf(w * 0.25, px(40), px(170))
		var band_x := x + w - rw - band_w - px(19)
		var arc_x := band_x - px(53)
		var cy := y + step * 0.5
		var ty := roundf(cy - _text_h(f_med, 17) * 0.5)
		_glyph(Icons.weapon(str(gun.get("kind", ""))), Vector2(x, cy - px(10)), 20, EMBER if active else col)
		var nm := str(gun.get("name", ""))
		_text(x + px(29), ty, _trim(nm, f_med, 17, arc_x - x - px(31)), f_med, 17, col)
		_glyph("arc", Vector2(arc_x, cy - px(10)), 20, col)
		_text(arc_x + px(22), ty, str(gun.get("arc", "")), f_num, 17, col)
		_range_band(band_x, cy, band_w, max_dist, dist, col, hit_v >= 0)
		_right(x + w, ty, result, f_num, 17, EMBER if hit_v >= 0 and int(gun.get("i", -1)) == int(target.get("gun_index", -2)) else col)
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
		# Artoo on PR 1873: flak never fires at a ship (rules canFire refuses it); it shoots down torpedoes and strike craft
		# on its own, so its row offers no arm action
		if is_flak:
			tip += "\nPoint defense: it fires on its own at incoming torpedoes and strike craft in range. It never aims at a ship."
		elif mine:
			tip += "\nClick or press %d to fire this gun alone%s." % [wi + 1, " (armed now)" if active else ""]
		_hit(Rect2(x, y, w, step), "arm" if mine and not is_flak else "", wi, tip)
		y += step
	return y


# The weapon column width that shows the longest gun name untrimmed (the same layout sums as _guns).
func _gun_need() -> float:
	var widest := 0.0
	for gun in ship.get("weapons", []):
		widest = maxf(widest, _width(str(gun.get("name", "")), f_med, 17))
	if widest <= 0.0:
		return 0.0
	var rw := maxf(maxf(_width("Defense", f_num, 17), _width("No shot", f_num, 17)), px(46))
	var fixed := rw + px(19) + px(53) + px(31) + 1.0
	# band_w = w * 0.25 clamped to 40..170 px: solve w - band_w - fixed >= widest for each piece of the clamp
	var w := maxf(widest + fixed + px(40), (widest + fixed) / 0.75)
	if w * 0.25 > px(170):
		w = widest + fixed + px(170)
	return ceilf(w)


func _range_band(x: float, y: float, w: float, cap: int, dist: int, col: Color, can_fire: bool) -> void:
	_line(Vector2(x, y), Vector2(x + w, y), col)
	for xx in [x, x + w]:
		_line(Vector2(xx, y - px(4)), Vector2(xx, y + px(4)), col)
	if dist < 0:
		return
	var dx := x + w * clampf(float(dist - 1) / maxf(1, cap - 1), 0, 1)
	if dist > cap:
		dx = x + w + px(9)
	marks.append({"k": "diamond", "p": Vector2(dx, y), "s": px(5), "col": EMBER if can_fire else col})


func _target_block(x: float, y: float, w: float, compact: bool) -> float:
	if target.is_empty():
		return y
	var nm := str(target.get("name", ""))
	var col := NEM if bool(target.get("nem", false)) or _is_nem(nm) else TEXT
	var called: Dictionary = target.get("called", {})
	var opts := _called_opts(called) if not called.is_empty() else []
	var called_w := _called_w(opts)
	var two_rows := not opts.is_empty() and called_w > w
	# Issue 1404: a Burn and fire plan names the burn in the header; issue 2033: the called-shot pick sits beside it.
	var burn_line := str(target.get("burn_line", ""))
	var header := "Target"
	if burn_line != "":
		var full := str(target.get("line", burn_line))
		header = full if _width(full, f_body, 17) <= w else burn_line
	var head_col := TEXT3 if burn_line == "" else TEXT2
	var head_role := "join" if burn_line == "" else ""
	if opts.is_empty() or _width(header, f_body, 17) + px(14) + called_w <= w:
		_text(x, y, _trim(header, f_body, 17, w), f_body, 17, head_col, head_role)
		if not opts.is_empty():
			_called_row(x + w - called_w, y, called, opts)
	else:
		if burn_line != "":
			_text(x, y, _trim(header, f_body, 17, w), f_body, 17, head_col, head_role)
			y += px(22)
		if two_rows:
			_called_row(x, y, called, opts.slice(0, 2))
			y += px(22)
			_called_row(x, y, called, opts.slice(2))
		else:
			_called_row(x, y, called, opts)
	_name(Rect2(x, y + px(22), w, px(33)), nm, 30, col)
	var name_y := y if opts.is_empty() else y + px(21)
	_hit(Rect2(x, name_y, w, y + px(54) - name_y), "", null, _target_tip())
	var bearing := int(target.get("bearing", 0))
	if bearing <= 0:
		return _paragraph(x, y + px(61), plain(str(target.get("line", ""))), w, 3)
	var yy := y + px(58)
	var ow := _text(x, yy, odds_text(target), f_num, 34, EMBER, "focus")
	var shield := int(target.get("exp_shields", 0))
	var hull := int(target.get("exp_hull", 0))
	var summary := "About %d damage" % (shield + hull)
	if shield == 0:
		summary += ", all to hull"
	var wrap_hull := shield == 0 and _width(summary, f_num, 17) > w
	if wrap_hull:
		summary = summary.trim_suffix(", all to hull")
	var cost := "-%d to hit, +%d crit" % [int(called.get("aim", 0)), int(called.get("crit", 0))]
	var cost_inline := not opts.is_empty() and (compact or two_rows)
	var inline := not compact and not cost_inline and ow + px(12) + _width(summary, f_num, 17) <= w
	if cost_inline:
		var cost_x := ow + px(8)
		if _width(cost, f_body, 17) > w - cost_x:
			cost = "-%d aim, +%d crit" % [int(called.get("aim", 0)), int(called.get("crit", 0))]
		_text(x + cost_x, yy + px(12), _trim(cost, f_body, 17, w - cost_x), f_body, 17, TEXT if called.get("sec", "") != "" else TEXT2)
	if not (two_rows and shield > 0):
		_text(x + (ow + px(12) if inline else 0.0), yy + px(12 if inline else 41), _trim(summary, f_num, 17, w), f_num, 17, TEXT)
	var by := yy + px(41 if inline else 67)
	if shield > 0:
		if two_rows:
			by = yy + px(41)
		_glyph("shield", Vector2(x, by), 20, GLACIER)
		var sw := _text(x + px(24), by, "%d to shields" % shield, f_num, 17, GLACIER, "shield")
		var hx := x + sw + px(35)
		var split := "%d to hull" % hull
		if hx + px(24) + _width(split, f_num, 17) > x + w:
			hx = x
			by += px(23)
		_glyph("hull", Vector2(hx, by), 20)
		_text(hx + px(24), by, split, f_num, 17, TEXT)
		by += px(23)
	else:
		if wrap_hull:
			_text(x, by, "All to hull", f_num, 17, TEXT)
			by += px(23)
		else:
			by = yy + px(68 if not inline else 40)
	var tip := odds_tip(target)
	_hit(Rect2(x, yy, w, by - yy), "", null, tip + "\n" + _target_tip() + ("\n" + _called_tip(called) if cost_inline else ""))
	if not opts.is_empty() and not cost_inline:
		var picked := str(called.get("sec", ""))
		var say := ("Priority section" if picked == "" else _called_name(opts, picked)) + ": " + cost
		_text(x, by, _trim(say, f_body, 17, w), f_body, 17, TEXT if picked != "" else TEXT2)
		_hit(Rect2(x, by, w, px(23)), "", null, _called_tip(called))
		by += px(23)
	return by


# Issue 2033 (AAA item 7): the priority pick. "Any" fires as before; Weapons, Midship or Engines send every hit of the
# pick to that section, at the aim cost the rules' table sets (shown in the odds). A destroyed section cannot be called.
const CALLED_GAP := 12.0


func _called_opts(c: Dictionary) -> Array:
	return [{"id": "", "name": "Any", "ok": true}] + (c.get("secs", []) as Array)


func _called_name(opts: Array, id: String) -> String:
	for o in opts:
		if str(o.id) == id:
			return str(o.name)
	return id


func _called_w(opts: Array) -> float:
	var w := 0.0
	for o in opts:
		w += _width(str(o.name), f_med, 17) + px(CALLED_GAP)
	return maxf(0.0, w - px(CALLED_GAP))


func _called_tip(c: Dictionary) -> String:
	return ("Priority section: hull hits damage the section you call, and critical hull hits damage its system. "
		+ "It costs %d to hit and adds %d to the critical chance. Destroying the section costs the ship its forward guns (Weapons), "
		+ "its flank guns and shield generator (Midship) or its speed (Engines). Any fires as usual.") % [int(c.get("aim", 0)), int(c.get("crit", 0))]


func _called_row(x: float, y: float, c: Dictionary, opts: Array) -> void:
	var picked := str(c.get("sec", ""))
	var mine := mine_turn() and ask.is_empty()
	var h := ceilf(_text_h(f_med, 17))
	for o in opts:
		var id := str(o.id)
		var ok := bool(o.get("ok", true))
		var on := id == picked
		var lab := str(o.name)
		var lw := _width(lab, f_med, 17)
		_text(x, y, lab, f_med, 17, EMBER if on else (TEXT if ok else TEXT3), "" if ok or on else "join")
		if on:
			_rect(Rect2(x, y + h, lw, px(2)), EMBER)
		var tip := _called_tip(c) if id == "" else ("%s: hull hits damage this section (-%d to hit, +%d crit)." % [lab, int(c.get("aim", 0)), int(c.get("crit", 0))] if ok else "%s: already destroyed." % lab)
		_hit(Rect2(x - px(4), y - px(2), lw + px(8), h + px(6)), "called" if mine and ok else "", id, tip)
		x += lw + px(CALLED_GAP)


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


func _action_box(r: Rect2, a: Dictionary) -> void:
	var planned: bool = a.get("planned", false)
	var ink: Color = GS.ON_EMBER if planned else EMBER
	marks.append({"k": "action", "r": r, "planned": planned})
	var fs := 32.0
	var lab := str(a.label).to_upper()
	while fs > 28 and _width(lab, f_name, fs) > r.size.x - px(64):
		fs -= 1
	lab = _trim(lab, f_name, fs, r.size.x - px(64))
	var start := roundf(r.get_center().x - (_width(lab, f_name, fs) + px(35)) * 0.5)
	_glyph(str(a.glyph), Vector2(start, r.get_center().y - px(12)), 24, ink, true)
	_text(start + px(35), roundf(r.get_center().y - _text_h(f_name, fs) * 0.5), lab, f_name, fs, ink, "action")
	_hit(r, a.act, null, str(a.tip), true)


func _orders(x: float, y: float, w: float, foot: float, primary: Dictionary) -> void:
	var orders := {}
	var turn := {}
	if not card.is_empty():
		for o in ship.get("orders", []):
			var id := str(o.act)
			if id in ["rotl", "rotr"]:
				turn[id] = bool(o.get("on", false))
				continue
			if not bool(o.get("on", false)) and id in ["ram", "board"]:
				continue
			var original := str(o.get("text", ""))
			var label := _without_key(original)
			var key := str(o.get("ability", id))
			if key == "focus":
				label = "Focus fire"
			elif key == "reload":
				label = "Reload"   # Council 13 (issue 1401): "Reload torpedoes" was cut off in its order cell; the hover keeps the full name
			var slot := str(o.get("arg")) if id == "stance" else id
			orders[slot] = {"act": id, "arg": o.get("arg"), "on": o.get("on", false), "label": label,
				"tip": original + "\n" + str(o.get("tip", "")), "glyph": Icons.order(key),
				"active": bool(o.get("active", false)), "cooldown": int(o.get("cooldown", 0))}
	if not turn.is_empty():
		orders["turn"] = {"act": "turn", "left": turn.get("rotl", false), "right": turn.get("rotr", false)}
	if bool(cmd.get("available", false)) or bool(cmd.get("ready", false)):
		var tip := "Your Admiral's Command, once per battle: %s." % str(cmd.get("label", "Command"))
		var details := str(cmd.get("tip", ""))
		if details != "": tip += "\n" + details
		if cmd.get("ready", false): tip += "\nPress the order twice to give it (click or use C)."
		orders["command"] = {"act": "command", "label": str(cmd.get("label", "Command")), "on": bool(cmd.get("ready", false)), "glyph": Icons.order(str(cmd.get("id", "command"))),
			"tip": tip, "active": cmd.get("active", false)}
	for id in ["undo", "cancel"]:
		var b := _button_data(id)
		if bool(b.get("on", false)):
			orders[id] = {"act": id, "label": _without_key(str(b.text)), "on": true, "glyph": id, "tip": b.get("tip", "Cancel the current plan.")}
	# Council 13: unavailable orders leave their cells empty. The two ship controls are always just above the fleet.
	var footer_y := foot - px(28)
	var cols := 3
	var dy := floorf((footer_y - y) / (float(ORDER_SLOTS.size()) / cols))
	var cell_w := w / cols
	for i in ORDER_SLOTS.size():
		var o: Dictionary = orders.get(ORDER_SLOTS[i], {})
		if o.is_empty():
			continue
		var r := Rect2(x + float(i % cols) * cell_w, y + floorf(float(i) / cols) * dy, cell_w, dy)
		if o.act == "turn":
			_turn_order(r, o)
		else:
			_order(r, o, 20)
	for i in 2:
		var id := "end" if i == 0 else "next"
		var b := _button_data(id)
		if bool(b.get("on", false)):
			_ship_order(Rect2(x + i * w * 0.5, footer_y, w * 0.5, px(26)), b, not primary.is_empty())


func _ship_order(r: Rect2, button: Dictionary, confirming: bool) -> void:
	var label: String = _without_key(str(button.text))
	var key: String = "Space" if button.act == "end" else "Tab"
	var ink: Color = TEXT2 if confirming else TEXT
	var x: float = r.position.x
	var y: float = roundf(r.get_center().y - _text_h(f_med, 17) * 0.5)
	var baseline: float = y + f_med.get_ascent(int(px(17)))
	var words: float = _width(label, f_med, 17) + px(8) + _width(key, f_num, 17)
	# In narrow windows give the words priority over the redundant icon.
	if words + px(30) <= r.size.x:
		_glyph(button.act, Vector2(x, roundf(r.get_center().y - px(10))), 20, ink)
		x += px(26)
	x += _text(x, y, label, f_med, 17, ink) + px(8)
	_text(x, baseline - f_num.get_ascent(int(px(17))), key, f_num, 17, TEXT2, "key")
	_hit(r, button.act, null, str(button.get("tip", "")))


func _turn_order(r: Rect2, order: Dictionary) -> void:
	var x := r.position.x
	var y := r.get_center().y - px(10)
	var mid := roundf(r.get_center().x)
	_glyph("turn_left", Vector2(x, y), 20, TEXT if order.left else TEXT3)
	_glyph("turn", Vector2(r.end.x - px(26), y), 20, TEXT if order.right else TEXT3)
	var key_y: float = roundf(r.get_center().y - _text_h(f_num, 17) * 0.5)
	var left: float = x + px(24)
	var right: float = r.end.x - px(30) - _width("E", f_num, 17)
	left += _text(left, key_y, "Q", f_num, 17, TEXT2, "key")
	_text(right, key_y, "E", f_num, 17, TEXT2, "key")
	var turn_w: float = _width("Turn", f_med, 17)
	if right - left >= turn_w + px(8):
		_text((left + right - turn_w) * 0.5, key_y, "Turn", f_med, 17, TEXT2)
	_hit(Rect2(x, r.position.y, mid - x, r.size.y), "rotl" if order.left else "", null, "Turn left. The odds update for the new facing.")
	_hit(Rect2(mid, r.position.y, r.end.x - mid, r.size.y), "rotr" if order.right else "", null, "Turn right. The odds update for the new facing.")


func _order(r: Rect2, o: Dictionary, preferred_size: int) -> void:
	var x := r.position.x
	var enabled := bool(o.on)
	var active := bool(o.get("active", false))
	var col := TEXT if enabled or active else TEXT3
	var cooldown := int(o.get("cooldown", 0))
	var label := str(o.label)
	if cooldown > 0:
		label = "%d %s" % [cooldown, "round" if cooldown == 1 else "rounds"]
	# Give long order names the space before losing words to an ellipsis.
	var icon_size := preferred_size
	if _width(label, f_med, 17) > r.size.x - px(icon_size + 13):
		icon_size = mini(preferred_size, 24)
	var gy := roundf(r.get_center().y - px(icon_size) * 0.5)
	_glyph(str(o.glyph), Vector2(x, gy), icon_size, EMBER if active else col)
	if cooldown > 0:
		marks.append({"k": "arc", "p": Vector2(x, gy) + Vector2.ONE * px(icon_size) * 0.5, "s": px(icon_size) * 0.5, "col": EMBER})
	var room := r.size.x - px(icon_size + 13)
	var label_w := _text(x + px(icon_size + 6), roundf(r.get_center().y - _text_h(f_med, 17) * 0.5), _trim(label, f_med, 17, room), f_med, 17, col, "join" if col == TEXT3 else "")
	if active:
		_rect(Rect2(x, r.end.y - px(3), label_w + px(icon_size + 6), px(2)), EMBER)
	_hit(r, str(o.act) if enabled else "", o.get("arg"), str(o.get("tip", "")))


func _fleet(x: float, y: float, w: float) -> void:
	var count := rows.size()
	if count == 0:
		fleet_fit = {"shown": 0, "total": 0}
		return
	_line(Vector2(x, y), Vector2(x + w, y), GS.SHEET_HAIR)
	var minimum := px(FLEET_SLOT_W)
	var gap := px(8)
	var paging := px(FLEET_PAGING_W)
	var capacity := maxi(1, int((w + gap) / (minimum + gap)))
	if count > capacity:
		capacity = maxi(1, int((w - paging + gap) / (minimum + gap)))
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
	var cell := minf(px(383), floorf((w - (paging if paged else 0.0) + gap) / n) - gap)
	var shown := mini(n, count - fleet_page * n)
	for i in shown:
		var r: Dictionary = rows[fleet_page * n + i]
		_fleet_slot(Rect2(x + (cell + gap) * i, y + px(3), cell, px(FLEET_H - 5)), r)
	if paged:
		for d in [-1, 1]:
			var p := Vector2(x + w - px(56 if d < 0 else 27), y + px(13))
			var enabled: bool = fleet_page + d >= 0 and fleet_page + d <= last_page
			_glyph("back" if d < 0 else "next", p, 20, TEXT if enabled else TEXT3)
			_hit(Rect2(p - Vector2(px(3), px(5)), Vector2(px(26), px(31))), "fleet_page" if enabled else "", d,
				("Previous fleet page" if d < 0 else "Next fleet page") + " (%d of %d)." % [fleet_page + 1, last_page + 1])
	fleet_fit = {"shown": shown, "total": count, "page": fleet_page, "pages": last_page + 1}


func _fleet_slot(r: Rect2, row: Dictionary) -> void:
	var x := r.position.x
	var y := r.position.y
	var st := str(row.get("status", ""))
	var done := bool(row.get("done", false))
	var col := TEXT2 if done else TEXT
	var hp := float(row.get("hp", 0))
	var h := _ratio(hp, float(row.get("maxHp", 1)))
	var hull_col := (DMG if h < 1.0 else col) if st != "Lost" else TEXT2
	var hull := "Lost" if st == "Lost" else Campaign.hull_text(hp)
	var fw := _width(hull, f_num, 17)
	var wide := r.size.x >= px(205)
	if wide:
		var sw := minf(px(60), r.size.x * 0.18)
		_silhouette(str(row.get("code", "")), Rect2(x, y + px(11), sw, px(19)), col, h)
		var nx := x + sw + px(9)
		var bx := r.end.x - fw - px(95)
		_text(nx, y + px(10), _trim(str(row.get("name", "")), f_med, 17, bx - nx - px(10)), f_med, 17, col)
		_fleet_bars(bx, y + px(14), px(85), row, h, col)
		_right(r.end.x, y + px(9), hull, f_num, 17, hull_col)
	else:
		_text(x, y, _trim(str(row.get("name", "")), f_med, 17, r.size.x - px(2)), f_med, 17, col)
		var sw := minf(px(53), r.size.x * 0.30)
		_silhouette(str(row.get("code", "")), Rect2(x, y + px(24), sw, px(17)), col, h)
		var bx := x + sw + px(5)
		_fleet_bars(bx, y + px(28), maxf(px(4), r.end.x - bx - fw - px(7)), row, h, col)
		_right(r.end.x, y + px(21), hull, f_num, 17, hull_col)
	if bool(row.get("sel", false)) or st == "Acting":
		_rect(Rect2(x, r.end.y - px(1), r.size.x, px(2)), EMBER)
	var tip := "%s\n%s. %s." % [str(row.get("name", "")), str(row.get("cls", "")), st]
	if st != "Lost":
		tip += " Hull %s / %s." % [Campaign.hull_text(hp), Campaign.hull_text(row.get("maxHp", 0))]
		if float(row.get("shMax", 0)) > 0.0:
			tip += " Shield pool %d / %d." % [int(row.get("shp", 0)), int(row.shMax)]
		if int(row.get("danger", 0)) > 0:
			tip += "\nThe enemy can reach it first (%d guns)." % int(row.danger)
		if bool(row.get("new", false)):
			tip += "\nArrived this round."
	if bool(row.get("flag", false)):
		tip += "\nYour flagship."
	var pickable: bool = st != "Lost" and not enemy_turn() and (ask.get("kind") != "skill_target" or not row.get("sel", false))
	_hit(r, "pick" if pickable else "", row.get("id"), tip + "\nClick to pick it." if pickable else tip)


func _fleet_bars(x: float, y: float, w: float, row: Dictionary, h: float, col: Color) -> void:
	_bar(Rect2(x, y, w, px(3)), _ratio(float(row.get("shp", 0)), float(row.get("shMax", 0))), GLACIER, GS.SHIELD_TRACK)
	_bar(Rect2(x, y + px(5), w, px(4)), h, col, Color(DMG, 0.25))


func _log(right: float, bottom: float, w: float) -> void:
	log_r = Rect2()
	if not log_enabled:
		return
	var entries := log_lines.slice(maxi(0, log_lines.size() - (1 if log_collapsed else 3)))
	var latest := _lines(str(entries[-1]), f_body, 17, w - px(24)) if not log_collapsed and not entries.is_empty() else PackedStringArray()
	var wrapped := latest.size() > 1
	var h := px(31 if log_collapsed else (145 if wrapped else 119))
	log_r = Rect2(right - w, bottom - h, w, h)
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
			# If even two lines cannot fit, keep the end where the damage and remaining defenses are reported.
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


func _hit_fill(hit: Dictionary) -> Color:
	if hit.get("act", "") == "":
		return Color.TRANSPARENT
	var pressed: bool = _pressed.get("act") == hit.act and _pressed.get("arg") == hit.arg
	if hit.primary:
		return EMBER.lerp(TEXT, 0.24) if pressed else EMBER.lerp(TEXT, 0.10)
	return Color(TEXT, 0.20 if pressed else 0.10)


func _draw() -> void:
	ensure_layout()
	var hovered := hits[_hover] if _hover >= 0 else {}
	var hr := Rect2(hovered.get("r", Rect2()))
	var fill := _hit_fill(hovered)
	var primary: bool = hovered.get("primary", false)
	for m in marks:
		match m.k:
			"veil": _paint_veil(m.r, m.a, m.f)
			"rect": draw_rect(m.r, m.col)
			"line": draw_line(m.a, m.b, m.col, m.w)
			"diamond":
				var p: Vector2 = m.p
				var d := Vector2.ONE * float(m.s)
				draw_colored_polygon(PackedVector2Array([p - Vector2(0, d.y), p + Vector2(d.x, 0), p + Vector2(0, d.y), p - Vector2(d.x, 0)]), m.col)
			"arc": draw_arc(m.p, m.s, -PI / 2, PI / 4, 12, m.col, maxf(1, px(1.4)), true)
			"glyph":
				var tint: Color = m.col
				if bool(m.action) and primary and hr.encloses(m.r):
					tint = GS.ON_EMBER
				draw_texture_rect(Icons.glyph(m.id), m.r, false, tint)
			"ship": _paint_silhouette(m)
			"portrait": draw_texture_rect(m.tex, m.r, false)
			"action":
				if primary and hr == m.r:
					draw_rect(m.r, fill)
				elif m.planned:
					draw_rect(m.r, EMBER)
				else:
					draw_rect(Rect2(m.r).grow(-maxf(2.0, px(2)) * 0.5), EMBER, false, maxf(2.0, px(2)))
	if not primary and fill.a > 0.0:
		draw_rect(hr, fill)
	for it in items:
		var col: Color = it.col
		if it.role == "action" and primary and hr.encloses(item_rect(it)):
			col = GS.ON_EMBER
		var p := Vector2(it.x, it.y + it.asc)
		if bool(it.edge):
			draw_string_outline(it.f, p, it.t, HORIZONTAL_ALIGNMENT_LEFT, -1, int(px(it.size)), int(maxf(2, px(3))), Brand.KEEL_TEXT_EDGE)
		draw_string(it.f, p, it.t, HORIZONTAL_ALIGNMENT_LEFT, -1, int(px(it.size)), col)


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
			draw_texture_rect_region(tex, Rect2(r.position + Vector2(fit.x * missing, 0), Vector2(fit.x * (1 - missing), fit.y)), Rect2(cut, 0, source.x - cut, source.y), m.col)
	else:
		draw_texture_rect(tex, r, false, m.col)


static func _strength(r: Rect2, f: Vector4, at: Vector2) -> float:
	if not r.has_point(at):
		return 0.0
	var a := minf(clampf((at.x - r.position.x) / maxf(f.x, 0.001), 0, 1), clampf((r.end.x - at.x) / maxf(f.z, 0.001), 0, 1))
	var b := minf(clampf((at.y - r.position.y) / maxf(f.y, 0.001), 0, 1), clampf((r.end.y - at.y) / maxf(f.w, 0.001), 0, 1))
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
	return 1.0 - keep


func _has_point(p: Vector2) -> bool:
	ensure_layout()
	# Only interactive areas, the shelf/log and the corner words take input (issue 1559 item 20: a click on "Round N", the
	# objective or the foe's name planned a move on the board under it). The veils' soft edges past the words are cosmetic.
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
		var h := hits[_hover] if _hover >= 0 else {}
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
		if not playing and e.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and e.position.y >= sheet_r.end.y - px(FLEET_H):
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
