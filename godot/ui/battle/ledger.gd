extends Control
## H8-1 / H8-5 collapsible split-corner battle HUD deck, left fleet rail, corner plates, and floating log
## (R570, issues 3350 & 3370). Default is H8-1 compact corners; collapse switches to H8-5 micro corners
## with a single-row icon-only orders bar (names and hotkeys on hover).
## layout() builds the exact words, authored frames, silhouettes, icons and hit regions that _draw() paints.

signal act(name: String, arg: Variant)
signal hover_tip(bb: String, at: Vector2, gun: Dictionary)
## Issue 3999: the weapon row under the pointer (its rules index), -1 when none. Hovering never acts; the battle draws that
## gun's fan alone from the ghost.
signal weapon_hover(wi: int)

const GS := preload("res://ui/theme/glass_shell.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")
const Sections := preload("res://ui/battle/ship_section_state.gd")
const Brand := preload("res://ui/battle/brand.gd")
const Campaign := preload("res://campaign/campaign.gd")
const HudModel := preload("res://ui/battle/hud_model.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const CaptainFace := preload("res://ui/captain_face.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const KeyBindings := preload("res://ui/theme/key_bindings.gd")
const DeckBar := preload("res://ui/battle/deck_bar.gd")

const EMBER := GS.MAP_EMBER
const HAIR := T3.MEANING[&"edge"]   # issue 4302: the kit's engraved steel, for every rule on the console
const GOAL := Color("#ffc759")      # the objective's gold, as on the board's relay ring
const TEXT := GS.TEXT
const TEXT2 := GS.TEXT2
const TEXT3 := GS.TEXT3
const HUNTER := GS.HUNTER
const GLACIER := GS.GLACIER
const DMG := GS.HULL_LOW

# H8-1 (expanded default) and H8-5 (collapsed micro) corner footprints at 1080p design height.
# Scaled from the review's 1376x768 targets (~286x122 / 286x106 / 286x118 -> 1080p) while holding
# RULEBOOK 9.4's 17 px text floor and 20 px glyph floor with the entire bottom center unobstructed.
const H8_1_SHIP_W := 428.0
const H8_1_SHIP_H := 174.0
const H8_1_RIGHT_W := 488.0   # issue 3370 run 5: room for two columns of padded orders
const H8_5_SHIP_W := 382.0
const H8_5_SHIP_H := 148.0
const H8_5_RIGHT_W := 388.0

const SHELF_H := H8_1_SHIP_H
const DECK_BOTTOM_PAD := 14.0
# Issue 4302: the bottom panels share their edges (Ship Card | pinned enemy card | Orders deck, the guns on the orders, the
# captain on the Ship Card), so the dock is one console and nothing on the board shows through a slit in it.
const SEAM := 8.0              # the dark backing behind each joint, to either side: it closes the notch of the two cut corners
const LOG_GAP := 10.0          # the floating log to whatever stands under or beside it
const LOG_FEATHER := 16.0      # the log's veil fades out over this much, past the words
const DOCK_GAP := 12.0         # issue 4407: clear air between the Ship Card, the pinned enemy card and the Orders deck
const DOCK_RAISED_GAP := 6.0   # the same above the Ship Card, for a card raised over it: the strips up there sit 6 apart too
const DOCK_SHIP_MAX_H := 224.0 # the tallest the Ship Card grows to share a taller enemy card's top edge
const DOCK_MIN_W := 345.0      # the least width the card's stacked form reads at
const DOCK_CARD_MAX := 1280.0  # the card fills its seat up to here; a wider window (ultrawide) keeps it centred
const COMMS_W := 400.0         # the comms banner's slot
const COMMS_H := 124.0
const COMMS_BESIDE_Y := 200.0  # under a two-line toast, when the slot stands beside the fleet list
const COMPACT_MARGIN := 14.0
const MARGIN := 18.0
const SAFE_W := 2200.0         # issue 4596 (10A): on an ultrawide window the corners sit on a centred band this wide
const COMPACT_W := 1440.0      # a window narrower than this takes the compact deck
const RAIL_SLOT_H := 54.0
const RAIL_GAP := 5.0

# Issue 3370 run 5 (Ryan Dec 13: "the buttons look very odd", "the text in the buttons is really tight"): the ST-3
# command button grammar from the Tier 3 kit. Design px at 1080p; every button keeps real inner padding and one gap.
const CORNER_PAD := 14.0      # issue 4302: a corner plate's words to its frame, sides
const CORNER_TOP := 11.0      # ... and its first and last line
const PANEL_PAD := 12.0       # deck panel edge to its buttons and rows
const HEAD_H := 26.0          # issue 4302: the Orders deck's head strip and the rule between its two groups
const STRENGTH_H := 10.0      # issue 4302: the enemy strength bar
const STRENGTH_CELLS := 12    # it is cut into one cell a CP up to this many
const BTN_H := 42.0           # labelled order and footer buttons (the art keeps a 2 px drop shadow inside the bottom)
const BTN_H_MICRO := 40.0     # H8-5 icon-only orders
const BTN_GAP := 8.0          # between buttons, both ways
const SECTION_GAP := 10.0     # between the action row, the order grid and the footer
const ACTION_H := 48.0        # the action row (comfortable interior inside 9-patch vertical margins)
const ACTION_FS := 21.0       # the action's verb, Barlow Medium (matches Kit.go across the game)
const ACTION_FS_MIN := 17.0   # 17 px floor before falling back to a concise verb
const TOGGLE_W := 32.0        # the collapse control, in the Orders deck's top right corner
const ARMED_H := 60.0         # issue 4073: the armed-gun prompt, two lines in a well
const UNDO_H := 38.0          # issue 4269: H8-5's framed Undo button, on a row of its own above the commit
const TITLE_SMALL := ["a", "an", "and", "at", "by", "for", "from", "in", "of", "on", "or", "the", "to", "with"]
const BTN_PAD := 12.0         # a button's inner left and right padding
const PRIMARY_PAD := 16.0     # the primary's left padding clears its ember bar
const ICON_GAP := 10.0        # icon to label
const KEYCAP_H := 26.0
const KEYCAP_PAD := 6.0       # its digit to its sides
const SHADOW := 2.0           # the raised art's drop shadow at the bottom of its rect
const CAP_MED := 0.68         # cap height over font size (Barlow Medium), to centre words optically in a face
const CAP_NAME := 0.78        # Big Shoulders
const WEAPON_ROW_H := 38.0
const WEAPON_ROW_H_MICRO := 32.0

# Issue 4302: the orders in two groups: what the ship does to the fight, then how you turn it and shape or end its turn.
# In H8-1 each list's orders share rows two at a time, so Turn Left / Turn Right, Undo / Clear Plan and End Ship / Next Ship stay
# pairs (issue 4030). H8-5 sets the same groups as icons with a hairline between them.
const ORDER_GROUPS := [
	{"name": "Tactical", "rows": [["brace", "ability", "command", "ram", "strike", "screen", "hunt", "role"]]},
	{"name": "Turn / Plan", "rows": [["rotl", "rotr"], ["undo", "cancel"], ["end", "next"]]},
]
const GUN_ARC_WORDS := {"P": "Port", "S": "Stbd", "F": "Fore", "A": "Aft", "R": "Aft"}   # issue 4302: tells twin guns apart

var k := 1.0
var top := {}
var info := {}
var hunter := {}
var boss_name := ""
var plan_row := Rect2()
var plan_bottom := 0.0
var plan_compact := false
var plan_folds_log := false
var rows: Array = []
var ship := {}
var ship_doll_hull_rect := Rect2()   # issue 3370 run 4: the H8-1 ship card's hull outline (section labels sit inside it)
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
var range_deck := true:   # the locked BDB-2 deck (deck_bar.gd). Issue 4830 turned it on, and D6 takes the old one away.
	get: return range_deck and not _narrow   # D6: a window under DeckBar.LEAST_W still needs a deck that fits it
var _narrow := false
var most_guns := 0        # ... and the most guns on any ship you picked in this battle, which sets how tall its band is
var fleet_collapsed := false  # issue 4457: YOUR FLEET folded to one row of ship pips; the player's choice, kept between battles
# Issue 4030: while an H6-B target card is pinned it carries the weapons, so the weapon strip steps aside and the Log
# folds to one line (a click opens it for this pin only; the player's Log setting is untouched).
var target_pinned := false
var target_wide := false      # issue 4302: ... in its wide form, which has a row for each gun (hud.gd, from target_card.gd)
var pin_log_open := false
var phase := {}
var retreat := {}
var detail_bb := ""

var items: Array[Dictionary] = []
var marks: Array[Dictionary] = []
var hits: Array[Dictionary] = []
var sheet_r := Rect2()        # bottom-left active ship card (H8-1 or H8-5)
var ship_r := Rect2()         # alias of bottom-left ship card rect
var _ship_base := Rect2()     # ... at its resting height, before it grows to meet a taller enemy card (issue 4407)
var captain_r := Rect2()      # the captain's words, standing on the ship card
var weapons_r := Rect2()      # bottom-right upper weapons list panel
var orders_r := Rect2()       # bottom-right lower orders panel
var end_r := Rect2()
var toggle_r := Rect2()       # deck collapse/expand button rect
var rail_r := Rect2()
var turn_r := Rect2()
var foe_r := Rect2()
var menu_r := Rect2()         # issue 4302: the utility plate over the enemy's (Menu, Retreat)
var strength_r := Rect2()     # issue 4302: the enemy strength bar in the objective block, Rect2() when none
var log_r := Rect2()
var dock_slot := Rect2()      # issue 4269: the pinned enemy card's seat, on the baseline between the two corners
var dock_raised := false      # the window is too narrow for that, so the seat is above the Ship Card (_seat_dock)
var _dock_top := 0.0          # issue 4596: the highest a raised card may reach: under the fleet list's last row and the strips
var _flag_beside := Rect2()   # the lost-section strip, when the status flag has to share its row (_ship_losses)
var dock_card_h := 0.0        # the pinned card's height, from hud.gd
var comms_slot := Rect2()
var blockers: Array[Rect2] = []
var blockers_rev := 0
var fleet_fit := {}
var fleet_page := 0
var fleet_pips: Array[Rect2] = []   # issue 4457: the folded rail's ship pips, in roster order
var _fleet_id := ""
var _fleet_rows := 0
var _dirty := true
var _hover := -1
var _said_gun := {}   # issue 4788: the gun whose card is up, and where the pointer is on it
var _said_at := Vector2.ZERO
var _pressed := {}

var f_name: Font
var f_body: Font
var f_med: Font
var f_num: Font


func reset_encounter() -> void:
	top = {}
	info = {}
	hunter = {}
	boss_name = ""
	plan_bottom = 0.0
	plan_compact = false
	plan_folds_log = false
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
	most_guns = 0
	_hover = -1
	_said_gun = {}
	_said_at = Vector2.ZERO
	_pressed = {}
	_clear_layout()
	mark()


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	resized.connect(mark)
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)
	mouse_exited.connect(func() -> void:
		_hover = -1
		_set_weapon_hover(-1)
		queue_redraw()
		_say_hover({}))


var _weapon_hover := -1


func _set_weapon_hover(wi: int) -> void:
	if wi == _weapon_hover:
		return
	_weapon_hover = wi
	weapon_hover.emit(wi)


func mark() -> void:
	_dirty = true
	queue_redraw()


func px(v: float) -> float:
	return roundf(v * k)


# Issue 4596 (Ryan's pick 10A): the left and right edge every corner panel stands on. On an ultrawide window that is a centred
# band SAFE_W wide, so the Ship Card, the enemy card and the Orders deck stay side by side at any width. The band is never
# narrower than 16:9 of the window's height, so a 16:9 window (or a narrower one) keeps its own edges at every UI scale.
# hud.gd reads this same function for the Log panel, the terrain key and the tip card.
static func safe_band(vs: Vector2, scale_k: float) -> Vector2:
	var band := minf(vs.x, maxf(roundf(SAFE_W * scale_k), ceilf(vs.y * 16.0 / 9.0)))
	var left := floorf((vs.x - band) * 0.5)
	return Vector2(left, left + band)


# Issue 4077: one rounding rule turns a design font size into pixels for every measure and every draw on the deck and the
# target card (fit_action, _width, _text, draw_string), so a label measured to fit is drawn at that same size.
static func font_px(fs: float, scale_k: float) -> int:
	return T3.px(fs, scale_k)


func _fpx(fs: float) -> int:
	return font_px(fs, k)


static var _tag_re: RegEx = null   # not GPU: compiled text patterns, built once
static var _key_re: RegEx = null   # not GPU: a compiled text pattern


static func plain(bb: String) -> String:
	if _tag_re == null:
		_tag_re = RegEx.create_from_string("\\[[^\\]]*\\]")
	return _tag_re.sub(bb, "", true).strip_edges()


func _width(s: String, f: Font, fs: float) -> float:
	return f.get_string_size(s, HORIZONTAL_ALIGNMENT_LEFT, -1, _fpx(fs)).x


func _text_h(f: Font, fs: float) -> float:
	return f.get_height(_fpx(fs))


func _trim(s: String, f: Font, fs: float, w: float) -> String:
	if _width(s, f, fs) <= w:
		return s
	var text := s
	while not text.is_empty() and _width(text + "...", f, fs) > w:
		text = text.left(-1).strip_edges()
	return text + "..." if not text.is_empty() else ""


# Issue 4054 B4: a log line too long for its row keeps its result (after the first ": ", such as "24 hull, critical.")
# and trims the names before it instead, so the damage it did never falls off the end.
func _trim_keep_tail(s: String, f: Font, fs: float, w: float) -> String:
	if _width(s, f, fs) <= w:
		return s
	var cut := s.find(": ")
	if cut <= 0:
		return _trim(s, f, fs, w)
	var head := s.left(cut)
	var tail := s.substr(cut)
	var tail_w := _width(tail, f, fs)
	if tail_w <= w * 0.72:
		var short_head := _trim(head, f, fs, w - tail_w)
		if short_head != "":
			return short_head + tail
	# A longer result is the attack log's "<clauses>." with an optional " <system>!" after it (rules.gd). Its damage and
	# critical clauses are reserved first and always kept whole; as room runs out the other clauses (point defense) go,
	# then the system words shorten, and the names before it trim, keeping at least a quarter of the row.
	var body := tail.substr(2)
	var stop := body.find(". ")
	var result := body.left(stop) if stop >= 0 else body.trim_suffix(".")
	var sys := body.substr(stop + 2) if stop >= 0 else ""
	var figures := PackedStringArray()
	var others := PackedStringArray()
	for clause in result.split(", "):
		if _figure_clause(clause): figures.append(clause)
		else: others.append(clause)
	if figures.is_empty():
		return _trim(s, f, fs, w)   # prose (Contact: ...) trims at the end as before
	var front_min := minf(_width(head + ":", f, fs), maxf(_width("...", f, fs), w * 0.25))
	var core := ", ".join(figures) + "."
	var sys_tail := (" " + sys) if sys != "" else ""
	var ends: Array[String] = [", ".join(others + figures) + "." + sys_tail, core + sys_tail]
	var sys_room := w - front_min - _width(" " + core + " ", f, fs)
	var short_sys := _trim(sys, f, fs, sys_room) if sys != "" and sys_room > 0.0 else ""
	if short_sys != sys and short_sys.length() < 8:
		short_sys = ""   # a stub ("E...") says nothing: the names take that room instead
	ends.append(core + ((" " + short_sys) if short_sys != "" else ""))
	for end in ends:
		var end_w := _width(" " + end, f, fs)
		if end_w > w - front_min:
			continue
		var front := head + ":" if _width(head + ": " + end, f, fs) <= w else _trim(head, f, fs, w - end_w)
		var line := (front if front != "" else "...") + " " + end
		if _width(line, f, fs) <= w:
			return line
	var bare := "... " + core
	if _width(bare, f, fs) <= w:
		return bare
	return core if _width(core, f, fs) <= w else _trim(s, f, fs, w)   # too narrow for the mark: the figures alone


# The attack log's result clauses that carry what the shot did: hull and shield damage, criticals, or a clean miss.
static func _figure_clause(c: String) -> bool:
	return c.ends_with(" hull") or c.ends_with(" to shields") or c == "critical" or c.ends_with(" criticals") \
		or c == "no damage" or c == "all shots miss"


func _text(x: float, y: float, s: String, f: Font, fs: float, col: Color, role := "", edge := false, backing := false) -> float:
	if s == "":
		return 0.0
	var n := _fpx(fs)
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
	if _width(u, f_name, fs) <= r.size.x:
		_text(r.position.x, r.position.y, u, f_name, fs, col, "name")
		return
	# Issue 4128 (#007): step down cleanly to Barlow Medium title case before trimming so real ship names read whole.
	var med_fs := 21.0
	while med_fs > 17.0 and _width(s, f_med, med_fs) > r.size.x:
		med_fs -= 1.0
	var ny := r.position.y + roundf((r.size.y - _text_h(f_med, med_fs)) * 0.5)
	_text(r.position.x, ny, _trim(s, f_med, med_fs, r.size.x), f_med, med_fs, col, "name")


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


func _is_hunter(nm: String) -> bool:
	return nm != "" and str(hunter.get("name", "")).ends_with(nm)


func _button_data(id: String) -> Dictionary:
	for b in card.get("buttons", []):
		if b.get("act") == id:
			return b
	return {}


static func _without_key(s: String) -> String:
	if _key_re == null:
		_key_re = RegEx.create_from_string("\\s+\\([^()]+\\)$")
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
		if end_r.has_area():
			out.append(end_r)
	return out


func _action() -> Dictionary:
	if not mine_turn() or not ask.is_empty():
		return {}
	var b := _button_data("confirm")
	if bool(b.get("on", false)):
		var label := _without_key(str(b.get("text", "")))
		var glyph := "move" if label.begins_with("Move") else "focus"
		if label.begins_with("Fire "):
			glyph = Icons.weapon(str(target.get("kind", "")))
		# The plan state selects the filled style. Only battle.gd knows the whole plan, including other targets.
		var planned := bool(card.get("planned", false))
		var hint: String = str(card.get("hint", ""))
		return {"label": label, "act": "confirm", "glyph": glyph,
			"planned": planned, "tip": "%s (%s)\n%s" % [label, KeyBindings.confirm_keys(), "\n".join([hint, str(card.get("consequence", ""))]).strip_edges()]}
	# While a targeting mode owns the click, do not replace Fire with End ship under the pointer.
	var cancel := _button_data("cancel")
	if bool(cancel.get("on", false)) and bool(cancel.get("primary", false)):
		return {"label": _without_key(str(cancel.text)), "act": "cancel", "glyph": "cancel",
			"tip": _titled(str(cancel.text), "Esc", str(cancel.get("tip", "")))}
	var end_b := _button_data("end")
	if bool(end_b.get("on", false)):
		return {"label": _without_key(str(end_b.get("text", "End ship"))), "act": "end", "glyph": "end",
			"tip": _titled(str(end_b.get("text", "End ship")), KeyBindings.end_ship_keys(), str(end_b.get("tip", "")))}
	if card.is_empty() and bool(top.get("end_on", false)) and top.get("end_text", "") == "End turn":
		return {"label": "End turn", "act": "end", "glyph": "end", "tip": _titled("End turn", KeyBindings.end_ship_keys(), "The enemy moves.")}
	var next_b := _button_data("next")
	# A spent ship can fill the panel while others are ready. The range deck then leads on, as it does with no ship picked.
	if (ship.is_empty() or range_deck) and bool(next_b.get("on", false)):
		return {"label": _without_key(str(next_b.get("text", "Next ship"))), "act": "next", "glyph": "next",
			"tip": _titled(str(next_b.get("text", "Next ship")), KeyBindings.key_label(&"vs_next_ship"), str(next_b.get("tip", "")))}
	return {}


# The bottom button's hover: its verb and its keys, then what it does (R593: the button wears no key, so this names it).
static func _titled(words: String, keys: String, tip: String) -> String:
	return "%s (%s)" % [_without_key(words), keys] + ("
" + tip if tip != "" else "")


func ensure_layout() -> void:
	if _dirty:
		layout()


func _clear_layout() -> void:
	items.clear()
	marks.clear()
	hits.clear()
	blockers.clear()
	blockers_rev += 1
	comms_slot = Rect2()
	sheet_r = Rect2()
	ship_r = Rect2()
	captain_r = Rect2()
	weapons_r = Rect2()
	orders_r = Rect2()
	end_r = Rect2()
	toggle_r = Rect2()
	rail_r = Rect2()
	turn_r = Rect2()
	foe_r = Rect2()
	plan_row = Rect2()
	menu_r = Rect2()
	strength_r = Rect2()
	log_r = Rect2()
	dock_slot = Rect2()
	fleet_pips.clear()


func layout() -> void:
	plan_compact = false   # the first pass reads the plan's effect afresh
	_lay_out()
	# Fold the log first. Only borrow the compact deck if one line still hits the diagram. The range deck lowers the line instead.
	plan_folds_log = plan_bottom > 0 and plan_bottom > stack_top()
	var folded_top := log_r.end.y - px(31) if log_r.has_area() else right_deck_top_raw()
	plan_compact = plan_folds_log and plan_bottom > folded_top
	if plan_folds_log:
		var deck := deck_collapsed
		var folded := log_collapsed
		deck_collapsed = deck or plan_compact
		log_collapsed = true
		_lay_out()
		deck_collapsed = deck
		log_collapsed = folded
	_back_seams()
	if not _said_gun.is_empty():   # the row under a still pointer may be another ship's gun now, or none
		var i := hit_at(_said_at)
		var h := hits[i] if i >= 0 else {}
		if h.get("gun", {}) != _said_gun:
			_say_hover(h)


# Issue 4302: a dark strip behind every joint of a corner's own stack (guns on orders, captain on ship), under all the
# panels (first in the paint order). The enemy card stands clear of both corners (issue 4407), so it has no joint to back.
func _back_seams() -> void:
	if range_deck or (playing and not enemy_turn()):
		return
	var s := px(SEAM)
	var backs: Array[Rect2] = []
	if weapons_r.has_area() and orders_r.has_area():
		backs.append(Rect2(orders_r.position.x, orders_r.position.y - s, orders_r.size.x, s * 2.0))
	if captain_r.has_area() and ship_r in blockers:
		backs.append(Rect2(captain_r.position.x, captain_r.end.y - s, captain_r.size.x, s * 2.0))
	for back in backs:
		marks.push_front({"k": "rect", "r": back, "col": H5.WELL_BASE})


func _lay_out() -> void:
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
	_narrow = vs.x < px(DeckBar.LEAST_W)
	# The 1 settles 1024x768 at 1.0x, where the two are equal, on the compact deck. The range deck has one margin at every width.
	var compact := not range_deck and vs.x < px(COMPACT_W) + 1.0
	var pad := px(COMPACT_MARGIN if compact else MARGIN)
	var top_y := px(14 if compact else 18)
	var bottom_pad := px(DECK_BOTTOM_PAD)
	var safe := safe_band(vs, k)
	var left := safe.x + pad
	var right := safe.y - pad
	var usable := right - left

	# Compute H8-1 (default) or H8-5 (collapsed) split-corner footprints.
	var want_ship_w := px(H8_5_SHIP_W if deck_collapsed else H8_1_SHIP_W)
	var want_ship_h := px(H8_5_SHIP_H if deck_collapsed else H8_1_SHIP_H)
	var want_right_w := px(H8_5_RIGHT_W if deck_collapsed else H8_1_RIGHT_W)
	var primary := _action()
	# Only widen the compact stack when doing so saves a weapon name at the 17 px floor.
	var label := str(primary.get("label", ""))
	if deck_collapsed and label.begins_with("Fire "):
		var need := _width(title_case(label), f_med, ACTION_FS_MIN)
		need += 2.0 * (px(PANEL_PAD) + px(BTN_PAD)) + px(TOGGLE_W) + px(BTN_GAP)
		if need <= px(H8_1_RIGHT_W):
			want_right_w = maxf(want_right_w, need)
	if compact:
		var max_side := floorf((usable - px(24)) * 0.48)
		want_ship_w = minf(want_ship_w, max_side)
		want_right_w = minf(want_right_w, max_side)

	var deck_bottom := vs.y - bottom_pad
	ship_r = Rect2(left, deck_bottom - want_ship_h, want_ship_w, want_ship_h)
	_ship_base = ship_r
	var right_x := right - want_right_w
	_seat_dock(right_x, usable)
	# Issue 4407: the Ship Card grows up to the top edge of the enemy card beside it. One way only: the card's seat keeps
	# the Ship Card's resting height, so the card never reads the height it caused.
	if target_pinned and not dock_raised and dock_card_h > 0.0:
		ship_r.size.y = clampf(dock_card_h, want_ship_h, px(DOCK_SHIP_MAX_H))
		ship_r.position.y = deck_bottom - ship_r.size.y
	sheet_r = ship_r   # kept while hidden too: tips, toasts, and camera framing stay clear of the bottom deck

	var rail_w := minf(usable * 0.36, clampf((safe.y - safe.x) * (0.22 if compact else 0.16), px(276), px(312)))
	if ask.get("kind") == "skill_target":
		_rect(Rect2(Vector2.ZERO, vs), GS.INK)
		_prompt(left, top_y, minf(px(420), usable * 0.45))
		rail_r = _fleet_rail(left, top_y + px(210), rail_w, vs.y - top_y - px(230))
		_hover = hit_at(get_local_mouse_position()) if is_inside_tree() else -1
		_dirty = false
		return

	var foe_w := minf(px(430), usable * 0.45)
	turn_r = _turn_block(Rect2(left, top_y, rail_w, 0))
	foe_r = _top_right(Rect2(right - foe_w, top_y, foe_w, 0))

	if range_deck:
		DeckBar.lay(self, vs, left, right)
		_hover = hit_at(get_local_mouse_position()) if is_inside_tree() else -1
		_dirty = false
		return

	if playing and not enemy_turn():
		# issue 1708: while a player move or volley plays, the bottom deck steps aside so the scene has the screen.
		_log(right, ship_r.position.y - px(LOG_GAP), minf(px(480), usable * 0.52))
		_place_comms_slot(safe, pad, top_y, rail_w, _strips_floor())
		_hover = hit_at(get_local_mouse_position()) if is_inside_tree() else -1
		_dirty = false
		return

	# Reserve room above the ship card for captain trait / section losses so the left rail never overlaps them.
	var left_above := _left_strip_reserve(want_ship_w)
	var rail_y := turn_r.end.y + px(8)
	var left_end := _strips_floor() - left_above
	var rail_max_h := maxf(px(90), left_end - rail_y - px(8))
	var rail_least := 0.0 if rows.is_empty() else px(44) if fleet_collapsed else px(24) + px(24) + px(6) + px(RAIL_SLOT_H)
	_dock_top = rail_y + ceilf(rail_least) + px(8) + left_above
	if not rows.is_empty():
		rail_r = _fleet_rail(left, rail_y, rail_w, rail_max_h)
	else:
		fleet_fit = {"shown": 0, "total": 0}

	_place_comms_slot(safe, pad, top_y, rail_w, left_end)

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
	if enemy_turn():
		_layout_enemy_right_stack(right_x, deck_bottom, want_right_w)
		_seat_dock(right_x, usable)
		var right_top := minf(ship_r.position.y, right_deck_top_raw())
		_log(right, right_top - px(LOG_GAP), minf(px(480), usable * 0.52))
		_ship_losses(ship_r.position.x, _strips_floor(), ship_r.size.x, usable)
		_captain_card(ship_r.position.x, ship_r.position.y, ship_r.size.x)
		_hover = hit_at(get_local_mouse_position()) if is_inside_tree() else -1
		_dirty = false
		return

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
	# Issue 4302: the pinned card's wide form lists every gun with its odds, so the deck's own list steps aside. The stacked
	# form (a larger UI scale) has no rows, so there the list stays.
	if not weapons.is_empty() and not (target_pinned and target_wide):
		var w_h := _measure_weapons_height(weapons.size())
		var w_bottom := orders_r.position.y if orders_r.has_area() else deck_bottom
		weapons_r = Rect2(right_x, w_bottom - w_h, want_right_w, w_h)
		_weapons_panel(weapons_r, weapons)
		blockers.append(weapons_r)
	_seat_dock(right_x, usable)

	# Floating overlays above the split corners (the bottom centre is the pinned enemy card's: dock_slot).
	var log_bottom := minf(ship_r.position.y, right_deck_top_raw()) - px(LOG_GAP)
	_log(right, log_bottom, minf(px(480), usable * 0.52))
	_ship_losses(ship_r.position.x, _strips_floor(), ship_r.size.x, usable)
	_captain_card(ship_r.position.x, ship_r.position.y, ship_r.size.x)
	_status_strip(ship_r.position.x, _strips_floor(), ship_r.size.x)

	_hover = hit_at(get_local_mouse_position()) if is_inside_tree() else -1
	_dirty = false


# Issue 4269: the pinned enemy card's seat: between the two corners, on their baseline. A narrow window at a large UI scale
# has no room there, so the seat moves up over the Ship Card, left of the guns and orders, which stack higher. Only when
# that is too narrow as well does it cross the window, above both corners. DOCK_GAP parts it from the decks beside it (4407).
func _seat_dock(right_x: float, usable: float) -> void:
	var gap := px(DOCK_GAP)
	var base := _ship_base
	dock_slot = Rect2(base.end.x + gap, base.position.y, right_x - base.end.x - gap * 2.0, base.size.y)
	dock_raised = dock_slot.size.x < px(DOCK_MIN_W)
	if not dock_raised:
		return
	var width := right_x - gap - base.position.x
	var low := base.position.y
	if width < px(DOCK_MIN_W):
		width = usable
		low = minf(low, right_deck_top_raw())
	dock_slot = Rect2(base.position.x, low - px(DOCK_RAISED_GAP) - base.size.y, width, base.size.y)


# The room a card on the raised seat takes; none while it sits on the baseline. It stands in the left column, so the fleet
# rail ends above it, the strips over the Ship Card move onto it, the captain's words wait on the Ship Card's hover and
# the Log keeps to its right.
func _raised_card() -> Rect2:
	if not dock_raised or not target_pinned:
		return Rect2()
	return Rect2(dock_slot.position.x, dock_slot.end.y - dock_card_h, dock_slot.size.x, dock_card_h)


# The height a card on the raised seat has. It reads nothing from the card, so the card can fit itself to it.
func dock_room() -> float:
	return dock_slot.end.y - _dock_top if dock_raised else INF


# The pinned card on the baseline between the corners, by the height hud.gd last read from it; none while it is raised.
func docked_card() -> Rect2:
	if dock_raised or not target_pinned or dock_card_h <= 0.0:
		return Rect2()
	var width := minf(dock_slot.size.x, px(DOCK_CARD_MAX))
	return Rect2(roundf(dock_slot.get_center().x - width * 0.5), dock_slot.end.y - dock_card_h, width, dock_card_h)


# What the strips over the Ship Card stand on: the card itself, or an enemy card raised onto it.
func _strips_floor() -> float:
	var raised := _raised_card()
	return raised.position.y if raised.has_area() else ship_r.position.y


func stack_top() -> float:
	return log_r.position.y if log_r.has_area() else right_deck_top_raw()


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
			lrows.append_array(_lines(loss_head(loss), f_body, 17, maxf(ship_w, px(340)) - px(16)))
		var line_h := ceilf(_text_h(f_body, 17)) + px(2)
		reserve += lrows.size() * line_h + px(22)
	if range_deck or _raised_card().has_area():
		return reserve + (_status_strip_h() + px(6) if plain(str(ship.get("flags", ""))) != "" else 0.0)
	var cap = ship.get("captain_data")
	if cap is Dictionary and not cap.is_empty() and not str(cap.get("trait_line", "")).is_empty():
		reserve += px(96)
	return reserve


func _place_comms_slot(safe: Vector2, pad: float, top_y: float, rail_w: float, left_bottom: float) -> void:
	# Issue 4328: the full 400 px, tall enough for three lines, so every admiral's name and hail shows whole.
	var below_y := _left_column_end() + px(8 if range_deck else 10)
	var slot := Rect2(safe.x + pad, below_y, minf(px(COMMS_W), safe.y - safe.x - 2.0 * pad), px(COMMS_H))
	if slot.end.y + px(8) <= _comms_floor(slot, left_bottom):
		comms_slot = slot
		return
	# A long fleet list fills the column, so the banner stands beside the list, under the toasts and the round banner.
	slot.position.x = safe.x + pad + rail_w + px(14)
	slot.size.x = minf(px(COMMS_W), maxf(px(220), foe_r.position.x - slot.position.x - px(14)))
	slot.position.y = minf(maxf(turn_r.end.y + px(8), px(COMMS_BESIDE_Y)), _comms_floor(slot, left_bottom) - slot.size.y - px(8))
	if slot.end.x < safe.y and slot.position.y >= top_y:
		comms_slot = slot


# How low the comms banner may reach: the strips over the Ship Card, a docked enemy card taller than it, or the range deck's Log.
func _comms_floor(slot: Rect2, left_bottom: float) -> float:
	var card := docked_card()
	if range_deck and log_r.end.x > slot.position.x and log_r.position.x < slot.end.x: left_bottom = minf(left_bottom, log_r.position.y)
	if card.has_area() and card.position.x < slot.end.x and card.end.x > slot.position.x:
		return minf(left_bottom, card.position.y)
	return left_bottom


# ---------------------------------------------------------------- Corner Plates

func _turn_block(r: Rect2) -> Rect2:
	var pad := px(CORNER_PAD)
	var x := r.position.x + pad
	var y := r.position.y + px(CORNER_TOP)
	var w := r.size.x - pad * 2.0
	var box_mark := marks.size()
	var first_word := items.size()
	_panel(Rect2(), "card")

	var on_rail := range_deck and not enemy_turn()   # the right rail shows the round and the count, so neither shows twice
	if not on_rail:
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
	y += ceilf(_text_h(f_name, 30)) + px(1)   # issue 4054 A8 (from arm B): a title shrunk to fit keeps the 30 px line, so nothing below moves

	var count := ""
	var tip := ""
	if mine_turn() and not on_rail:
		var to_act := _to_act()
		count = to_act[0]
		tip = to_act[1]
	elif enemy_turn():
		var seg := plain(str(phase.get("text", ""))).split("  %s  " % char(183))
		if seg.size() > 1:
			count = seg[2] if seg.size() >= 4 else seg[1]
			tip = count + (" (%s)" % seg[3] if seg.size() >= 5 else "") + "\n%s hurries the enemy's turn." % KeyBindings.confirm_keys()
	if count != "":
		var cw := _text(x, y, _trim(count, f_body, 17, w), f_body, 17, TEXT2)
		_hit(Rect2(x, y, cw, ceilf(_text_h(f_body, 17)) + px(2)), "", null, tip)
		y += ceilf(_text_h(f_body, 17)) + px(4)
	elif not rows.is_empty() and not on_rail:
		y += ceilf(_text_h(f_body, 17)) + px(4)   # issue 4054 A8: the count line keeps its room on every turn

	if enemy_turn() and float(phase.get("p", -1)) >= 0.0:
		_line(Vector2(x, y), Vector2(x + w, y), HAIR, 2.0)
		_line(Vector2(x, y), Vector2(x + w * clampf(float(phase.p), 0.0, 1.0), y), TEXT2, 2.0)
	if (not rows.is_empty() and not on_rail) or (enemy_turn() and float(phase.get("p", -1)) >= 0.0):
		# Issue 4054 A8: the panel keeps the divider's room on your turn too, so the fleet list below never jumps 6 px.
		y += px(6)

	var obj := plain(str(top.get("objective", "")))
	if obj != "":
		var obj_y0 := y
		y = _objective_block(x, y, obj, w)
		var obj_rule := plain(str(top.get("objective_rule", "")))
		if obj_rule != "":
			_hit(Rect2(x, obj_y0, w, maxf(1.0, y - obj_y0)), "", null, obj + "\n" + obj_rule)

	var box_w := r.size.x
	if rows.is_empty():
		var content_r := _fit_corner(Rect2(r.position, Vector2(r.size.x, y - r.position.y)), first_word)
		if content_r.size.x > 0.0:
			box_w = minf(r.size.x, ceilf(content_r.end.x - r.position.x + pad))
	var bounds := Rect2(r.position.x, r.position.y, box_w, ceilf(y - r.position.y + px(CORNER_TOP - 2.0)))
	marks[box_mark].r = bounds
	blockers.append(bounds)
	if not ask.is_empty():
		_prompt(bounds.end.x + px(14), r.position.y, minf(px(380), maxf(r.size.x, px(320))))
	return bounds


# Your ships still to act: the short count and its tip. The turn block and the range deck's rail both show it.
func _to_act() -> PackedStringArray:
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
	if live == 0:
		return ["", ""]
	# Issue 3999 (R177, from Arm B): the short count on the deck; its words lead the tip.
	var tip := "%d of %d ships to act.\n" % [waiting.size(), live]
	tip += "Still to act: %s. %s jumps to the next." % [", ".join(waiting), KeyBindings.key_label(&"vs_next_ship")] if not waiting.is_empty() else "Every ship has acted."
	if not threatened.is_empty():
		tip += "\nThe enemy can reach these first: %s." % ", ".join(threatened)
	return ["%d / %d to act" % [waiting.size(), live], tip]   # issue 4054 B1: a / b


# Issue 4269: battle.gd's objective sentence as rows: the goal first, then its counters, then the other way to win.
# "Objective: hold the relay unopposed 1/3 (them 0/3), or break their fleet" reads
# "Hold the relay unopposed 1/3" / "Them 0/3" / "Or break their fleet".
static func objective_rows(obj: String) -> PackedStringArray:
	var goal := obj.trim_prefix("Objective:").strip_edges()
	var out := PackedStringArray()
	var other := ", or break their fleet"
	var or_break := goal.ends_with(other)
	if or_break:
		goal = goal.trim_suffix(other)
	var counters := ""
	var at := goal.rfind(" (")
	if at > 0 and goal.ends_with(")"):
		counters = goal.substr(at + 2).trim_suffix(")").replace(", ", " \u00b7 ")
		goal = goal.left(at)
		if not counters.contains(" "):
			counters = "Progress " + counters
	elif goal.contains(" \u00b7 "):
		counters = goal.substr(goal.find(" \u00b7 ") + 3)
		goal = goal.left(goal.find(" \u00b7 "))
	for part: String in [goal, counters, "or break their fleet" if or_break else ""]:
		if part != "":
			out.append(part.left(1).to_upper() + part.substr(1))
	return out


# Every row wraps in full: no row of the objective is ever trimmed, whatever the UI scale.
# Issue 4302 (A8): where breaking the enemy fleet wins, its strength is a bar under that row, not a sentence of CP figures:
# red for what is left, a gold mark where the fleet breaks. The exact CP stay in the block's tip.
func _objective_block(x: float, y: float, obj: String, w: float) -> float:
	var strength: Dictionary = info.get("strength", {})
	var parts := objective_rows(obj)
	if not strength.is_empty() and parts.size() > 0 and parts[0] == "Break fleet":
		parts = PackedStringArray(["Break their fleet"])
	for i in parts.size():
		for line in _lines(parts[i], f_med if i == 0 else f_body, 17, w):
			_text(x, y, line, f_med if i == 0 else f_body, 17, TEXT if i == 0 else TEXT2, "objective")
			y += ceilf(_text_h(f_body, 17)) + px(2)
	if not strength.is_empty():
		strength_r = Rect2(x, y + px(4), w, px(STRENGTH_H))
		marks.append({"k": "strength", "r": strength_r, "now": float(strength.now), "start": float(strength.start), "breaks": float(strength.breaks)})
		y = strength_r.end.y + px(4)
	return y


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
		var b := Rect2(ix, y, iw, px(BTN_H))
		var hi := _hit(b, "ask", str(o.get("id", "")), str(o.get("d", "")))
		_panel(b, "btn", false, hi)
		var bcy := y + (b.size.y - px(SHADOW)) * 0.5
		var by := _centred_y(bcy, f_med, 18, CAP_MED)
		_keycap(ix + px(BTN_PAD) + px(KEYCAP_H), by + f_med.get_ascent(_fpx(18)), str(i))
		_text(ix + px(BTN_PAD) + px(KEYCAP_H) + px(ICON_GAP), by, _trim(title_case(str(o.get("n", ""))), f_med, 18, iw - px(BTN_PAD) * 2.0 - px(KEYCAP_H) - px(ICON_GAP)), f_med, 18, TEXT)
		y += px(BTN_H) + px(BTN_GAP)
	var bounds := Rect2(x, y0, w, ceilf(y - y0 + px(8)))
	marks[box_mark].r = bounds
	blockers.append(bounds)


# Issue 4302: Menu and Retreat act on the game, not on the enemy, so they have a plate of their own in the corner and the
# enemy's block stands under it. That block is its faction, how many ships it has left and the Hunter when he is here; the
# run's threat level (nothing to do with the Threat map) is its tip.
func _top_right(r: Rect2) -> Rect2:
	menu_r = _menu_plate(r)
	r.position.y = menu_r.end.y + px(8)
	var pad := px(CORNER_PAD)
	var xr := r.end.x - pad
	var y := r.position.y + px(CORNER_TOP - 2.0)
	var faction := str(info.get("foe_name", ""))
	if faction == "" and hunter.is_empty() and boss_name == "":
		return menu_r
	var box_mark := marks.size()
	var first_word := items.size()
	_panel(Rect2(), "card")
	var tip_hit := _hit(Rect2(r.position, Vector2.ONE), "", null, _foe_tip(faction))

	if faction != "":
		var n := int(info.get("foe_ships", 0))
		var header_txt := faction.to_upper()
		var room := xr - r.position.x - pad
		var fs := 30.0
		while fs > 24.0 and _width(header_txt, f_name, fs) > room:
			fs -= 1.0
		var shown_head := _trim(header_txt, f_name, fs, room)
		_right(xr, y, shown_head, f_name, fs, TEXT, "name")
		y += ceilf(_text_h(f_name, fs)) + px(2)

		# Issue 4054 B4: the faction is named once. The header above says it, so the line under it is the count alone,
		# unless a narrow deck cut the header short; then this line keeps the whole name.
		var ships_txt := "%d ship%s" % [n, "" if n == 1 else "s"]
		if shown_head != header_txt:
			ships_txt = "%s, %s" % [faction, ships_txt]
		_right(xr, y, _trim(ships_txt, f_med, 17, room), f_med, 17, TEXT2)
		y += ceilf(_text_h(f_med, 17)) + px(4)

	var line_h := ceilf(_text_h(f_med, 18)) + px(4)
	if boss_name != "":
		var label_w := _width("Sector boss", f_med, 18) + px(8)
		var room := r.size.x - 2 * pad - label_w - px(24)
		var used := _right(xr, y, _trim(boss_name, f_med, 18, room), f_med, 18, TEXT)
		_right(xr - used - px(8), y, "Sector boss", f_med, 18, TEXT2)
		var x := xr - used - label_w - px(24)
		_glyph("crown", Vector2(x, y), 20)
		plan_row = Rect2(x, y - px(2), xr - x, line_h)
		_hit(plan_row, "plan", null, boss_name + "\nOpen Battle Plan.")
		y += line_h

	if not hunter.is_empty():
		var nw := _width("Hunter", f_med, 18) + px(8)
		var base_nm := str(hunter.get("name", ""))
		var state := str(hunter.get("state", ""))
		var suffix := " (%s)" % state if state != "" else ""
		var avail := maxf(px(60), r.size.x - pad * 2.0 - nw)
		var shown := _trim(base_nm, f_med, 18, avail)
		if suffix != "":
			var suf_w := _width(suffix, f_med, 18)
			var trimmed := _trim(base_nm, f_med, 18, maxf(0.0, avail - suf_w))
			if not trimmed.is_empty() and _width(trimmed + suffix, f_med, 18) > avail:
				trimmed = _trim(base_nm, f_med, 18, maxf(0.0, avail - suf_w - px(2)))
			shown = (trimmed + suffix) if not trimmed.is_empty() else _trim(suffix.strip_edges(), f_med, 18, avail)
		var used := _right(xr, y, shown, f_med, 18, TEXT)
		_right(xr - used - px(8), y, "Hunter", f_med, 18, HUNTER)
		var row := Rect2(xr - used - nw, y - px(2), used + nw, line_h)
		var live := state == ""
		if live and boss_name == "": plan_row = row
		_hit(row, "plan" if live else "", null, _hunter_tip())
		y += line_h

	var content_r := _fit_corner(Rect2(r.position, Vector2(r.size.x, y - r.position.y)), first_word)
	if plan_row.has_area(): content_r = content_r.merge(plan_row)
	var left_x := minf(content_r.position.x - pad, menu_r.position.x)
	var bounds := Rect2(left_x, r.position.y, r.end.x - left_x, ceilf(y - r.position.y + px(CORNER_TOP - 4.0)))
	marks[box_mark].r = bounds
	if tip_hit >= 0:
		hits[tip_hit].r = bounds
	blockers.append(bounds)
	return bounds


func _foe_tip(faction: String) -> String:
	var lines := PackedStringArray()
	if faction != "":
		var n := int(info.get("foe_ships", 0))
		lines.append("%s: %d ship%s left." % [faction, n, "" if n == 1 else "s"])
	if int(info.get("heat", -1)) >= 0:
		lines.append(str(info.get("heat_tip", "Threat: the run's difficulty level, up to 9.")))
	return "\n".join(lines)


# The utility plate in the corner of the screen: [ Retreat ] [ Menu ], kit command buttons with their words centred on
# the face (issue 3370 run 5).
func _menu_plate(r: Rect2) -> Rect2:
	var pad := px(7)
	var btn_h := px(34)
	var y := r.position.y + pad
	var word_y := _centred_y(y + (btn_h - px(SHADOW)) * 0.5, f_med, 18, CAP_MED)
	var box_mark := marks.size()
	_panel(Rect2(), "card")
	var word_w := _width("Menu", f_med, 18)
	var menu_w := word_w + px(BTN_PAD) * 2.0
	var menu_btn := Rect2(r.end.x - pad - menu_w, y, menu_w, btn_h)
	# Esc steps back through an open plan or an armed gun before it opens the menu, so the hover names it only when it does.
	var hi := _hit(menu_btn, "menu", null, "Menu" if _esc_steps_back() else "Menu (Esc)")
	_panel(menu_btn, "btn", false, hi)
	_text(menu_btn.position.x + px(BTN_PAD), word_y, "Menu", f_med, 18, TEXT)
	var left := menu_btn.position.x
	if bool(retreat.get("on", false)):
		var disabled := bool(retreat.get("off", false))
		var ret_w := _width("Retreat", f_med, 18) + px(BTN_PAD) * 2.0
		var ret_r := Rect2(left - px(BTN_GAP) - ret_w, y, ret_w, btn_h)
		var ret_hi := _hit(ret_r, "" if disabled else "retreat", null, "Shows the cost first.")
		_panel(ret_r, "btn_disabled" if disabled else "btn", false, ret_hi)
		_text(ret_r.position.x + px(BTN_PAD), word_y, "Retreat", f_med, 18, TEXT3 if disabled else TEXT, "join" if disabled else "")
		left = ret_r.position.x
	var bounds := Rect2(left - pad, r.position.y, r.end.x - left + pad, btn_h + pad * 2.0)
	marks[box_mark].r = bounds
	blockers.append(bounds)
	return bounds


func _esc_steps_back() -> bool:
	return not _armed().is_empty() or (card.get("buttons", []) as Array).any(func(b) -> bool: return str(b.get("act", "")) == "cancel")


func _fit_corner(r: Rect2, first_word: int) -> Rect2:
	var left := r.end.x
	var right := r.position.x
	for i in range(first_word, items.size()):
		var word := item_rect(items[i])
		left = minf(left, word.position.x)
		right = maxf(right, word.end.x)
	return Rect2(left, r.position.y, maxf(0.0, right - left), r.size.y)


func _hunter_tip() -> String:
	var s := "[b]%s[/b]" % str(hunter.get("name", ""))
	if str(hunter.get("ship", "")) != "":
		s += "\nAboard the %s." % str(hunter.ship)
	if str(hunter.get("flee", "")) != "":
		s += " " + str(hunter.flee)
	for a in hunter.get("adapted", []):
		s += "\nAdapted: %s%s" % [str(a[1]).trim_suffix("."), (" (%s)." % str(a[2])) if str(a[2]) != "" else "."]
	var weak: Array = hunter.get("weak", [])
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
	# Choosing an ally for a skill needs the names, so that picker always shows the whole rail.
	var picking: bool = ask.get("kind") == "skill_target"
	if fleet_collapsed and not picking:
		return _fleet_strip(Rect2(x, y, w, px(44)))
	var pad := px(12)
	var head_h := px(24)
	var slot_h := px(RAIL_SLOT_H)
	var gap := px(RAIL_GAP)
	var least := 1 if _raised_card().has_area() else 2   # rows; the rest are a page away
	var capacity := maxi(least, int((max_h - pad * 2.0 - head_h - px(6) + gap) / (slot_h + gap)))
	var n := mini(count, capacity)

	var selected := ""
	for i in count:
		if bool(rows[i].get("sel", false)):
			selected = str(rows[i].get("id", ""))
			if selected != _fleet_id or (_fleet_rows > 0 and n != _fleet_rows):   # a new pick, or a page of another length
				fleet_page = int(floorf(float(i) / n))
			break
	_fleet_id = selected
	_fleet_rows = n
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
	var head_end := ix + px(10) + _text(ix + px(2), hy, "YOUR FLEET", f_med, 17, TEXT2)
	var right := ix + iw if picking else _fleet_toggle(ix + iw, hy + px(10))
	if paged:
		var pg_txt := "%d / %d" % [fleet_page + 1, last_page + 1]
		var next_r := Rect2(right - px(24), hy - px(2), px(24), px(24))
		var prev_r := Rect2(next_r.position.x - px(28), hy - px(2), px(24), px(24))
		var prev_on := fleet_page > 0
		var next_on := fleet_page < last_page
		_glyph("back", prev_r.position + Vector2(px(2), px(2)), 20, TEXT if prev_on else TEXT3)
		_glyph("next", next_r.position + Vector2(px(2), px(2)), 20, TEXT if next_on else TEXT3)
		_hit(prev_r, "fleet_page" if prev_on else "", -1, "Previous fleet page (%s)." % pg_txt)
		_hit(next_r, "fleet_page" if next_on else "", 1, "Next fleet page (%s)." % pg_txt)
		if prev_r.position.x - px(6) - _width(pg_txt, f_num, 17) >= head_end:   # both arrows' tips name the page too
			_right(prev_r.position.x - px(6), hy, pg_txt, f_num, 17, TEXT2)

	var sy := hy + head_h + px(4)
	for i in shown:
		var row: Dictionary = rows[fleet_page * n + i]
		_fleet_slot(Rect2(ix, sy, iw, slot_h), row)
		sy += slot_h + gap

	fleet_fit = {"shown": shown, "total": count, "page": fleet_page, "pages": last_page + 1}
	return bounds


# Issue 4457 (Playtest 9 note 013): the rail's fold control, ending at `right`. Returns where the header's room ends.
func _fleet_toggle(right: float, cy: float) -> float:
	var r := Rect2(right - px(TOGGLE_W), roundf(cy - px(14)), px(TOGGLE_W), px(28))
	var hi := _hit(r, "fleet_collapse", null, "Show Fleet" if fleet_collapsed else "Hide Fleet")
	_panel(r, "btn", false, hi)
	_glyph("collapse" if fleet_collapsed else "expand",   # the rail hangs from the top: down opens it, up folds it away
		Vector2(roundf(r.get_center().x - px(10)), roundf(r.get_center().y - px(SHADOW) * 0.5 - px(10))), 20, TEXT)
	return r.position.x - px(8)


# Issue 4457: the folded rail, one row: its name, a pip a ship and the control that opens it. A pip fills with the ship's
# hull: ember is the ship that is up, bone can still act, grey is done, and a lost ship is an empty box struck through.
# Every pip still picks its ship and carries the row's whole hover, so no ship is out of reach (RULEBOOK 9.14).
func _fleet_strip(r: Rect2) -> Rect2:
	_panel(r, "card")
	blockers.append(r)
	var hy := r.position.y + px(12)   # the title and the button stand exactly where the open rail has them
	var cy := hy + px(10)
	var x := r.position.x + px(12) + px(2)
	x += _text(x, hy, "YOUR FLEET", f_med, 17, TEXT2) + px(12)
	var cell := minf(px(20), (_fleet_toggle(r.end.x - px(12), cy) - x) / rows.size())
	var pip := Vector2(maxf(2.0, floorf(cell * 0.75)), px(18))
	for row: Dictionary in rows:
		var hull := _ratio(float(row.get("hp", 0)), maxf(1.0, float(row.get("maxHp", 1))))
		var up: bool = row.get("sel", false) or row.get("status") == "Acting"
		var box := Rect2(Vector2(roundf(x), roundf(cy - pip.y * 0.5)), pip)
		_hit(Rect2(x, r.position.y, cell, r.size.y), "pick" if _pickable(row) else "", row.get("id"), _fleet_tip(row))
		_rect(box, TEXT3)
		_rect(box.grow(-1.0), T3.colour(&"groove"))
		if row.get("status") == "Lost":
			_line(Vector2(box.position.x, box.end.y), Vector2(box.end.x, box.position.y), DMG, 2.0)
		elif hull > 0.0:
			var fill := maxf(px(3), roundf(pip.y * hull))
			_rect(Rect2(box.position.x, box.end.y - fill, pip.x, fill), EMBER if up else (TEXT3 if row.get("done", false) else TEXT))
		fleet_pips.append(box)
		x += cell
	fleet_fit = {"shown": rows.size(), "total": rows.size(), "page": 0, "pages": 1}
	return r


func _pickable(row: Dictionary) -> bool:
	return row.get("status") != "Lost" and not enemy_turn() and (ask.get("kind") != "skill_target" or not row.get("sel", false))


func _fleet_tip(row: Dictionary) -> String:
	var st := str(row.get("status", ""))
	var tip := "%s\n%s. %s." % [str(row.get("name", "")), str(row.get("cls", "")), st]
	if st != "Lost":
		tip += " Hull %s / %s." % [Campaign.hull_text(float(row.get("hp", 0))), Campaign.hull_text(maxf(1.0, float(row.get("maxHp", 1))))]
		if float(row.get("shMax", 0)) > 0.0:
			tip += " Shield pool %d / %d." % [int(row.get("shp", 0)), int(row.shMax)]
		if not enemy_turn() and st in ["Acting", "Up"] and row.has("move"):
			tip += " Moves left: %d." % int(row.move)
		if int(row.get("danger", 0)) > 0:
			# Issue 3999 (from Arm B): the count is distinct enemies (battle _danger_at), never guns.
			tip += "\nEnemies in reach next turn: %d." % int(row.danger)
		if bool(row.get("new", false)):
			tip += "\nArrived this round."
	if bool(row.get("flag", false)):
		if range_deck and ask.get("kind") != "skill_target":
			return "Flagship\n" + tip
		tip += "\nYour flagship."
	return tip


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

	var hi := _hit(r, "pick" if _pickable(row) else "", row.get("id"), _fleet_tip(row))
	_panel(r, "fleet_active" if sel else "fleet", sel, hi)

	var ix := r.position.x + px(FLEET_ROW_INSET)   # issue 4054 A8: clear of the orange selection stripe
	var sil_w := minf(px(48), r.size.x * 0.21)
	_silhouette(str(row.get("code", "")), Rect2(ix, r.position.y + px(7), sil_w, px(23)), col, h)
	_fleet_bars(ix, r.position.y + px(35), sil_w, row, h, col)

	var tx := ix + sil_w + px(6)
	var hull_f := f_med if st == "Lost" else f_num   # a word, not a figure
	var fw := _width(hull, hull_f, 17)
	var name_room := maxf(px(40), r.end.x - tx - fw - px(12))
	_text(tx, r.position.y + px(5), _trim(str(row.get("name", "")), f_med, 17, name_room), f_med, 17, col)
	_right(r.end.x - px(8), r.position.y + px(5), hull, hull_f, 17, hull_col)
	# Issue 4357: only an exception prints a word (Done, Lost). The frame and ember stripe already mark the ship that is up
	# or acting, and the hover names every state. The name keeps its line either way, so nothing moves when a ship is done.
	if st not in DEFAULT_STATUS:
		_text(tx, r.position.y + px(26), _trim(st, f_body, 17, r.end.x - tx - px(10)), f_body, 17, TEXT2)


const DEFAULT_STATUS: Array[String] = ["Up", "Ready", "Acting"]
const FLEET_ROW_INSET := 14.0   # design px from a fleet row's left edge to its silhouette and bars (was 8)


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

	var nm := str(ship.get("name", ""))
	var hp_spaced := "%s / %s" % [Campaign.hull_text(hp), Campaign.hull_text(mx)]
	var sh_spaced_w := (_width("%d / %d" % [roundi(shp), roundi(sh_max)], f_num, 17) + px(24) + px(8)) if sh_max > 0.0 else 0.0
	# Issue 4054 B1, 4128 and 4302: both figures read "a / b". They close up to "a/b" together, never one alone, and only
	# when the ship's name would otherwise be cut even at 17 px.
	var tight := _width(nm, f_med, 17) > w - sh_spaced_w - _width(hp_spaced, f_num, 17) - px(24) - px(8)
	# Shield readout (Glacier) + Hull readout via _integrity() so all Glacier shield drawing stays in shield helpers.
	var sh_used := _integrity_header(right_cursor, num_y, shp, sh_max, tight)
	if sh_used > 0.0:
		right_cursor -= sh_used + px(8)
	var hp_txt := hp_spaced.replace(" ", "") if tight else hp_spaced
	var hp_w := _right(right_cursor, num_y, hp_txt, f_num, 17, hull_col, "figure")
	hp_w += _header_icon(right_cursor - hp_w, num_y, "hull_mark", hull_col)
	right_cursor -= hp_w + px(8)

	var name_w := maxf(px(72), right_cursor - x)
	_name(Rect2(x, y, name_w, head_h), nm, 28, HUNTER if _is_hunter(nm) else TEXT)

	# Bottom bar strip: Glacier shield bar left | MOVE label + authored pips right.
	var strip_h := px(22)
	var strip_y := r.end.y - pad_y - strip_h
	var mv_used := _draw_move_strip(x + w, strip_y, strip_h)
	# Issue 4054 B4: the Glacier shield bar and the MOVE pips are two readouts, so a hairline with air on both sides
	# parts them instead of the bar running into the MOVE word.
	var split := px(22) if mv_used > 0.0 and sh_max > 0.0 else px(10)
	var bar_w := maxf(px(64), w - mv_used - split)
	if split > px(10):
		var sx := roundf(x + bar_w + split * 0.5)
		_line(Vector2(sx, strip_y + px(3)), Vector2(sx, strip_y + strip_h - px(3)), HAIR, 1.0)
	_integrity(Rect2(x, strip_y, bar_w, strip_h), shp, sh_max)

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


func _integrity_header(right_x: float, y: float, shp: float, sh_max: float, tight := false) -> float:
	if sh_max <= 0.0:
		return 0.0
	var sh_txt := ("%d/%d" if tight else "%d / %d") % [roundi(shp), roundi(sh_max)]
	var w := _right(right_x, y, sh_txt, f_num, 17, GLACIER, "shield")
	return w + _header_icon(right_x - w, y, "shield_mark", GLACIER)


# Authored hull or shield mark just left of a header number, on both deck states, so the numbers never stand bare.
func _header_icon(num_left: float, y: float, id: String, col: Color) -> float:
	var ic_sz := 20.0   # the readability floor for glyphs (ledger_readability_test)
	var ic_x := num_left - px(ic_sz) - px(4)
	var ic_y := roundf(y + (_text_h(f_num, 17) - px(ic_sz)) * 0.5)
	_glyph(id, Vector2(ic_x, ic_y), ic_sz, col)
	return px(ic_sz) + px(4)


func _integrity(bar_area: Rect2, shp: float, sh_max: float) -> void:
	if sh_max <= 0.0:
		return
	var bar_h := px(10)
	var bar_y := roundf(bar_area.get_center().y - bar_h * 0.5)
	var frac := _ratio(shp, sh_max)
	# Issue 4302: the bar says what it is, in the same quiet label as MOVE across from it.
	var lead := _text(bar_area.position.x, roundf(bar_area.get_center().y - _text_h(f_med, 17) * 0.5), "SH", f_med, 17, TEXT2, "shield_label") + px(8)
	var track_r := Rect2(bar_area.position.x + lead, bar_y, bar_area.size.x - lead, bar_h)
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
	_ship_well_silhouette(well_r, secs)


func _ship_well_h8_5(well_r: Rect2, secs: Array) -> void:
	# Issue 4128 (#003): merge the 3 duplicate square PROW | MID | ENG section tiles directly into the 3-section
	# paper-doll silhouette on both H8-1 and H8-5 so section state, damage tint, breach hatch and labels read in one place.
	_ship_well_silhouette(well_r, secs)


func _ship_well_silhouette(well_r: Rect2, secs: Array) -> void:
	var pad_x := px(6 if deck_collapsed else 8)
	var pad_y := px(3 if deck_collapsed else 4)
	var doll_r := Rect2(well_r.position.x + pad_x, well_r.position.y + pad_y,
		well_r.size.x - pad_x * 2.0, maxf(px(36), well_r.size.y - pad_y * 2.0))
	marks.append({
		"k": "paper_doll",
		"r": doll_r,
		"code": str(ship.get("code", "")),
		"sections": secs,
	})
	ship_doll_hull_rect = Rect2()
	if secs.is_empty():
		return
	# Labels sit inside the hull silhouette, at each zone's own centre (same placement as the H6-B card).
	var doll := H5.paper_doll(str(ship.get("code", "")))
	if doll.is_empty():
		return
	var img_r := _doll_image_rect(doll_r, doll)
	var hf: Rect2 = doll.get("hull_frac", Rect2(0.05, 0.1, 0.9, 0.8))
	var hull_r := Rect2(img_r.position + img_r.size * hf.position, img_r.size * hf.size)
	ship_doll_hull_rect = hull_r
	var zrects: Dictionary = doll.get("zone_rects", {})
	var zcenters: Dictionary = doll.get("zone_centers", {})
	var zsolid: Dictionary = doll.get("zone_solid", {})
	var lh := _text_h(f_med, 17)
	var prev_end_x := -INF
	for i in 3:
		var zk: String = Sections.KEYS[i]
		var si: Dictionary = secs[i] if i < secs.size() else {}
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
		var lab: String = Sections.CELLS[i]
		var lw := _width(lab, f_med, 17)
		var min_lx := maxf(hull_r.position.x + px(3), zr.position.x + px(2))
		var max_lx := minf(hull_r.end.x - lw - px(3), zr.end.x - lw - px(2))
		var lx := roundf(clampf(c.x - lw * 0.5, min_lx, maxf(min_lx, max_lx)))
		if prev_end_x > -INF and lx < prev_end_x + px(4):
			lx = minf(roundf(prev_end_x + px(4)), floorf(well_r.end.x - lw - px(4)))
		var min_ly := hull_r.position.y + px(1) if hull_r.size.y >= lh + px(2) else well_r.position.y + px(2)
		var max_ly := hull_r.end.y - lh - px(1) if hull_r.size.y >= lh + px(2) else well_r.end.y - lh - px(2)
		var ly := roundf(clampf(c.y - lh * 0.5, min_ly, maxf(min_ly, max_ly)))
		# Solid intact or damaged hull: dark ink straight on the tinted silhouette.
		# Broken or too-thin hull: light text on the authored section_plate inset (never a code-drawn box).
		var plate := lost or not bool(zsolid.get(zk, false)) or (lw + px(8) > zr.size.x) or (lh + px(2) > hull_r.size.y)
		_text(lx, ly, lab, f_med, 17, TEXT if plate else H5.SEC_INK, "section", false, plate)
		prev_end_x = lx + lw


func _doll_image_rect(bounds: Rect2, doll: Dictionary) -> Rect2:
	var aspect := float(doll.get("aspect", 3.0))
	var draw_w := bounds.size.x
	var draw_h := draw_w / maxf(0.5, aspect)
	if draw_h > bounds.size.y:
		draw_h = bounds.size.y
		draw_w = draw_h * aspect
	return Rect2(bounds.get_center() - Vector2(draw_w, draw_h) * 0.5, Vector2(draw_w, draw_h))


# ---------------------------------------------------------------- Bottom-Right Upper: Weapons List (H8-1 & H8-5)

func _weapon_row_h() -> float:
	return maxf(ceilf(_text_h(f_med, 17)) + px(12), px(WEAPON_ROW_H_MICRO if deck_collapsed else WEAPON_ROW_H))


func _measure_weapons_height(count: int) -> float:
	var pad_y := px(6 if deck_collapsed else 8)
	return ceilf(pad_y * 2.0 + float(maxi(1, count)) * _weapon_row_h())


# Issue 3370 run 5: the weapon rows are an ST-3 list (words on the deck face, hairline rules between rows) with real
# side padding; a row you can fire lifts into a command button on hover, and the armed gun sits in the engaged button.
func _weapons_panel(r: Rect2, weapons: Array) -> void:
	_panel(r, "deck")
	var pad_x := px(10 if deck_collapsed else 14)
	var pad_y := px(6 if deck_collapsed else 8)
	var x := r.position.x + pad_x
	var y := r.position.y + pad_y
	var w := r.size.x - pad_x * 2.0
	var h := r.size.y - pad_y * 2.0
	var count := weapons.size()
	var step := floorf(h / maxf(1.0, float(count)))
	var mine: bool = ship.get("side") == "player" and mine_turn() and ask.is_empty()
	var rule_inset := px(4)
	var sides := gun_sides(weapons)

	for i in count:
		var gun: Dictionary = weapons[i]
		var hit_v := int(gun.get("hit", -1))
		var why := str(gun.get("why", ""))
		var dist := int(gun.get("distance", -1))
		var max_dist := int(gun.get("range", 1))
		var active := bool(gun.get("armed", false))
		var is_flak := str(gun.get("kind", "")) == "flak"
		var is_best := hit_v >= 0 and int(gun.get("i", -1)) == int(target.get("gun_index", -2))
		var nm := str(gun.get("name", ""))
		var side := sides[i]
		var wi := int(gun.get("i", 0))

		var tip := nm + ("" if side == "" else ", " + side) + ": " + plain(str(gun.get("desc", "")))
		if dist >= 0 and not is_flak:
			tip += "\nTarget %d hexes away%s." % [dist, "" if hit_v >= 0 or why == "" else ": " + why]
		if hit_v == 0 and why != "":
			tip += "\n" + why
		elif int(gun.get("dmg", -1)) >= 0:
			tip += "\nExpected about %d damage at %d%% to hit." % [int(gun.dmg), hit_v]
		if str(gun.get("cost", "")) != "":
			tip += "\n" + ("Free: it can fire every round." if gun.cost == "free" else "Cooldown: %s rounds before it fires again." % str(gun.cost).trim_prefix("CD "))
		if str(gun.get("arc_tip", "")) != "":
			tip += "\n" + str(gun.arc_tip)
		var in_volley := bool(gun.get("in_volley", false))
		var excluded := bool(gun.get("excluded", false))
		if is_flak:
			tip += "\nPoint defense: it fires on its own at incoming rockets and wings in range. It never aims at a ship."
		elif mine and in_volley:
			tip += "\nIn this volley. Click to remove from volley."
		elif mine and excluded:
			tip += "\nRemoved from this volley. Click to add back to volley."
		elif mine:
			# Issue 3999 (R177): the true verb. A click arms the gun (the next target aims it alone); it never fires.
			var key := _weapon_key(wi)
			var pick := "Click or press " + key if key != "" else "Click"
			tip += "\n" + pick + (" again for all guns." if active else " to aim this gun alone.")
		# The row's lift sits between the hairline rules, a little wider than the words.
		var row_r := Rect2(x - px(6), y + px(2), w + px(12), step - px(4))
		var row_act := ""
		if mine and not is_flak:
			row_act = "toggle_weapon" if (in_volley or excluded) else "arm"
		var hi := _hit(row_r, row_act, wi, tip)
		hits[hi]["gun"] = HudModel.gun_hover(gun, row_act)
		if not is_flak:
			hits[hi]["wrow"] = wi
		_panel(row_r, "row_active" if active else "row", active, hi)
		if i > 0 and not active and not bool(weapons[i - 1].get("armed", false)):
			_line(Vector2(x + rule_inset, y), Vector2(x + w - rule_inset, y), Color(HAIR, 0.55), 1.0)

		var col := TEXT2 if excluded else (TEXT if hit_v >= 0 or (dist < 0 and bool(gun.get("ready", false))) else TEXT2)
		var cy := y + step * 0.5
		var ty := roundf(cy - _text_h(f_med, 17) * 0.5)
		var in_x := x + (px(6) if active else 0.0)   # the engaged button's rim never touches the icon
		var in_w := w - (px(12) if active else 0.0)

		var arc_id := Icons.arc(str(gun.get("arc", "T")))
		var ic_sz := 20.0
		_glyph(arc_id, Vector2(in_x, roundf(cy - px(ic_sz) * 0.5)), ic_sz, EMBER if active else col)

		var right_used := 0.0
		var rx := in_x + in_w
		if why == "offline":
			right_used = _right(rx, ty, "OFFLINE", f_med, 17, TEXT3, "join")
		elif why.begins_with("reloading "):
			right_used = _right(rx, roundf(cy - _text_h(f_num, 17) * 0.5), why.get_slice(" ", 1), f_num, 17, TEXT2) + px(5)
			right_used += _right(rx - right_used, ty, "CD", f_med, 17, TEXT2)   # issue 4457: words in Barlow, figures in mono
		elif why == "fired":
			right_used = _right(rx, ty, "FIRED", f_med, 17, TEXT3, "join")
		elif is_flak:
			right_used = _right(rx, ty, "Defense", f_med, 17, TEXT2)
		elif excluded:
			right_used = _right(rx, ty, "OFF", f_med, 17, TEXT2)
		elif hit_v >= 0:
			var seg_w := px(6 if deck_collapsed else 8)
			var seg_h := px(10)
			var seg_gap := px(2)
			var bar_w := 5.0 * seg_w + 4.0 * seg_gap
			var bar_x := rx - bar_w
			var bar_y := roundf(cy - seg_h * 0.5)
			var lit := clampi(roundi(float(hit_v) / 20.0), 0, 5)
			var tex_lit := H5.theme_tex("odds_seg_ember" if (is_best or active) else "odds_seg_lit")
			var tex_empty := H5.theme_tex("odds_seg_empty")
			for s_i in 5:
				_tex(tex_lit if s_i < lit else tex_empty, Rect2(bar_x + s_i * (seg_w + seg_gap), bar_y, seg_w, seg_h))
			var pct_fs := 17.0 if (deck_collapsed or count > 4) else 18.0
			var pct_y := roundf(cy - _text_h(f_num, pct_fs) * 0.5)
			var pct_w := _right(bar_x - px(8), pct_y, "%d%%" % hit_v, f_num, pct_fs, EMBER if (is_best or active) else TEXT)
			right_used = bar_w + px(8) + pct_w
		elif dist > max_dist or why == "out of range":
			right_used = _right(rx, ty, "OUT OF RANGE", f_med, 17, TEXT2)   # issue 4054 A9: words in the label face, never mono
		elif why == "no enemy in arc" or why == "out of arc":
			right_used = _right(rx, ty, "OUT OF ARC", f_med, 17, TEXT2)
		elif why == "line blocked":
			right_used = _right(rx, ty, "BLOCKED", f_med, 17, TEXT2)
		elif dist >= 0 and why not in ["", "ready"]:
			right_used = _right(rx, ty, "NO SHOT", f_med, 17, TEXT2)
		else:
			right_used = _right(rx, ty, "READY", f_med, 17, TEXT2)

		var name_x := in_x + px(ic_sz) + px(ICON_GAP)
		var name_room := maxf(px(40), in_w - (px(ic_sz) + px(ICON_GAP)) - right_used - px(12))
		var side_w := _width(side, f_med, 17) + px(8) if side != "" else 0.0
		var shown_w := _text(name_x, ty, _trim(nm, f_med, 17, name_room - side_w), f_med, 17, EMBER if active else col)
		if side != "":
			_text(name_x + shown_w + px(8), ty, side, f_med, 17, TEXT2, "gun_side")
		y += step


# Issue 4302: twin guns share a name ("Sear battery" twice), so each says which way it points. "" for a gun whose name is
# its own, and for twins that point the same way.
static func gun_sides(weapons: Array) -> PackedStringArray:
	var out := PackedStringArray()
	for gun: Dictionary in weapons:
		var twins := weapons.filter(func(o: Dictionary) -> bool: return str(o.get("name", "")) == str(gun.get("name", "")))
		var word := str(GUN_ARC_WORDS.get(str(gun.get("arc", "")).to_upper(), ""))
		out.append(word if twins.any(func(o: Dictionary) -> bool: return str(o.get("arc", "")) != str(gun.get("arc", ""))) else "")
	return out


# ---------------------------------------------------------------- Bottom-Right Lower: Orders Panel (H8-1 & H8-5)
# Issue 4030 (Ryan Dec 15: visual clarity): one structure on both decks, read top to bottom, the commit last.
#   H8-1:  [ the first group's name                                                              collapse chevron ]
#          [ the armed-gun prompt while one gun is armed (issue 4073, plan or not), else the Teaching tips prompt with no plan ]
#          [ Tactical orders in a two-column grid: icon, label; a lone order spans both columns, so no
#            cell is ever empty ]
#          [ a rule named Turn / Plan (issue 4302) ]
#          [ Turn Left / Turn Right, Undo / Clear Plan, End Ship / Next Ship: each pair shares a row ]
#          [ the plan's warning line ]
#          [ the plan's verb (Move Here, Fire 2 Guns, Move and Fire ...) or End Ship ]
#   H8-5:  the same with icon-only orders (the armed-gun prompt too): the two groups share a
#          row with a hairline between them, or take a row each when one is too short; the chevron ends the first row.
# The bottom row is what Enter or Space commits; with a plan open End Ship steps into the grid as a quiet order.

# Issue 4073 (Ryan's Playtest 4, Dec 17 2026: a weapon row armed one gun with no word on screen): the gun armed from its
# row or keys 1 to 6 (battle.gd _card_info "armed"), {} when none. Its prompt shows on both decks, over an open plan
# too, until the gun is aimed.
func _armed() -> Dictionary:
	if not mine_turn() or not ask.is_empty():
		return {}
	return card.get("armed", {})


static func _weapon_key(index: int) -> String:
	var act := KeyBindings.weapon_action(index)
	return KeyBindings.keycap_for(act) if act != &"" else ""


# The orders panel's top row: the armed-gun prompt, else none.
func _prompt_h() -> float:
	return 0.0 if _armed().is_empty() else px(ARMED_H) + px(SECTION_GAP)


func _cell_h() -> float:
	return px(BTN_H_MICRO if deck_collapsed else BTN_H)


# The grid's rows, each a list of orders. In H8-1 two to a row, and an empty list stands for the rule between the groups.
# In H8-5 both groups fit one icon row, or each fills rows of its own; the first row is `first_w` wide.
func _order_rows(first_w: float, orders: Array[Dictionary]) -> Array:
	var out: Array = []
	var cols := _micro_cols(first_w)
	if deck_collapsed and orders.size() <= cols:
		return [orders] if not orders.is_empty() else []
	for group: Dictionary in ORDER_GROUPS:
		if not deck_collapsed and not out.is_empty() and _group_of(orders, group) > 0:
			out.append([])
		for slots: Array in (_flat_rows(group) if deck_collapsed else group.rows):
			var present := orders.filter(func(o: Dictionary) -> bool: return str(o.get("slot", "")) in slots)
			var per_row := cols if deck_collapsed else 2
			for i in range(0, present.size(), per_row):
				out.append(present.slice(i, i + per_row))
	return out


static func _flat_rows(group: Dictionary) -> Array:
	var all: Array = []
	for slots: Array in group.rows:
		all.append_array(slots)
	return [all]


static func _group_of(orders: Array[Dictionary], group: Dictionary) -> int:
	var slots: Array = _flat_rows(group)[0]
	return orders.filter(func(o: Dictionary) -> bool: return str(o.get("slot", "")) in slots).size()


# H8-1's head names the first group that has an order; "Orders" when only the commit is there.
func _head_name(orders: Array[Dictionary]) -> String:
	for group: Dictionary in ORDER_GROUPS:
		if _group_of(orders, group) > 0:
			return str(group.name)
	return "Orders"


func _rows_h(rws: Array) -> float:
	var h := px(BTN_GAP) * maxf(0.0, rws.size() - 1.0)
	for row: Array in rws:
		h += px(HEAD_H) if row.is_empty() else _cell_h()
	return h


# H8-5 only: the first thing in the panel gives the chevron its corner. With no icons and no prompt that is the action row.
func _micro_first_w(iw: float) -> float:
	return iw - px(TOGGLE_W) - px(BTN_GAP)


# The commit block at the bottom: H8-5's Undo while a plan is open, then the action row.
func _commit_h(primary: Dictionary) -> float:
	return px(ACTION_H) + (px(UNDO_H) + px(6) if _undo_in_commit(primary) else 0.0)


func _measure_orders_height(panel_w: float, primary: Dictionary, orders: Array[Dictionary]) -> float:
	var pad := px(PANEL_PAD)
	var iw := panel_w - pad * 2.0
	var total := pad * 2.0 + _commit_h(primary) + _prompt_h()
	if not deck_collapsed:
		total += px(HEAD_H) + px(4)
	var rws := _order_rows(_grid_first_w(iw), orders)
	if not rws.is_empty():
		total += _rows_h(rws) + px(SECTION_GAP)
	return ceilf(total)


func _grid_first_w(iw: float) -> float:
	return _micro_first_w(iw) if deck_collapsed else iw


func _micro_cols(inner_w: float) -> int:
	return maxi(4, mini(8, int(floorf((inner_w + px(BTN_GAP)) / px(45)))))


func _orders_panel(r: Rect2, primary: Dictionary, orders: Array[Dictionary]) -> void:
	_panel(r, "deck")
	var pad := px(PANEL_PAD)
	var gap := px(BTN_GAP)
	var ix := r.position.x + pad
	var iw := r.size.x - pad * 2.0
	var cur_y := r.position.y + pad

	# Issue 4302: the collapse chevron sits in the panel's top right corner on both decks, never beside the commit. On the
	# icon deck an armed gun's prompt opens above it, so it keeps its place on screen.
	var tog_w := px(TOGGLE_W)
	var armed_p := _armed()
	var bare := deck_collapsed and orders.is_empty()   # only the action row is there to hold it
	if not deck_collapsed:
		_text(ix, roundf(cur_y + (px(HEAD_H) - _text_h(f_med, 17)) * 0.5), _head_name(orders), f_med, 17, TEXT2, "orders_group")
		toggle_r = Rect2(ix + iw - tog_w, cur_y, tog_w, px(HEAD_H))
		cur_y += px(HEAD_H) + px(4)
	if not armed_p.is_empty():
		_armed_row(Rect2(ix, cur_y, iw, px(ARMED_H)), armed_p)
		cur_y += px(ARMED_H) + px(SECTION_GAP)

	var commit_y := r.end.y - pad - _commit_h(primary)
	if deck_collapsed and not bare:
		toggle_r = Rect2(ix + iw - tog_w, cur_y, tog_w, _cell_h())
	if not orders.is_empty():
		_paint_orders_grid(Rect2(ix, cur_y, iw, maxf(_cell_h(), commit_y - px(SECTION_GAP) - cur_y)), orders, _grid_first_w(iw))

	cur_y = commit_y
	if _undo_in_commit(primary):
		_undo_row(Rect2(ix, cur_y, iw, px(UNDO_H)), _button_data("undo"))
		cur_y += px(UNDO_H) + px(6)

	var act_h := px(ACTION_H)
	if bare:
		toggle_r = Rect2(ix + iw - tog_w, cur_y, tog_w, act_h)
	if not primary.is_empty():
		_action_box(Rect2(ix, cur_y, iw - (tog_w + gap if bare else 0.0), act_h), primary)
	var tog_tip := "Full deck" if deck_collapsed else \
		"Compact deck"
	var tog_hi := _hit(toggle_r, "deck_collapse", null, tog_tip)
	_panel(toggle_r, "row", false, tog_hi)   # quiet at rest; it lifts into a button under the pointer
	var tog_ic := 20.0
	var tcy := toggle_r.position.y + (toggle_r.size.y - px(SHADOW)) * 0.5
	_glyph("deck_expand" if deck_collapsed else "deck_collapse",
		Vector2(roundf(toggle_r.get_center().x - px(tog_ic) * 0.5), roundf(tcy - px(tog_ic) * 0.5)), tog_ic, TEXT2)


# Issue 4073 / 4990: the armed-gun prompt, a recessed well of two lines. "<Gun> armed" in ember with the gun's number
# and "All Guns" on the right (a click there, or the key, arms every gun again), then what to do: "Click enemy in arc to
# aim". Never "click again": a second click on an aimed enemy fires.
func _armed_row(r: Rect2, a: Dictionary) -> void:
	_panel(r, "well")
	var in_x := r.position.x + px(12)
	var in_r := r.end.x - px(12)
	var lh := ceilf(_text_h(f_med, 17))
	var gap := px(2)
	var y1 := roundf(r.position.y + (r.size.y - lh * 2.0 - gap) * 0.5)
	var y2 := y1 + lh + gap
	var hint := "Click enemy in arc to aim"
	var word := "All Guns"
	var word_w := _width(word, f_med, 17)
	var key := _weapon_key(int(a.i))
	var badge := key.is_valid_int()   # the gun's number shows (R593); a gun the player put on a letter says it on the hover
	var group_w := word_w + (px(8) + px(KEYCAP_H) if badge else 0.0)
	var help_r := r
	if range_deck:
		help_r.end.x = in_r - group_w - px(4)
	_hit(help_r, "", null, "%s fires alone. All Guns resets." % a.name)
	_hit(Rect2(in_r - group_w - px(4), r.position.y, group_w + px(8), r.size.y * 0.5 + px(2)), "arm", int(a.get("i", -1)),
		"All Guns%s\nAim with every free gun that bears on the next target." % ((" (%s)" % key) if key != "" else ""))
	_text(in_r - word_w, y1, word, f_med, 17, TEXT, "key_word")
	if badge:
		_keycap(in_r - word_w - px(8), y1 + f_med.get_ascent(_fpx(17)), key)
	var head_room := in_r - group_w - px(ICON_GAP) - in_x
	var gun := _trim(str(a.name), f_med, 17, head_room - _width(" armed", f_med, 17))
	_text(in_x, y1, gun + " armed", f_med, 17, EMBER, "armed")
	_text(in_x, y2, _trim(hint, f_body, 17, in_r - in_x), f_body, 17, TEXT2, "armed_hint")


# The row above the action row while a plan is open: on H8-5, where the orders are icons, the plan's one Undo is a framed
# button here (issue 4269) and leaves the icon row; H8-1 keeps it in the grid. What firing costs ("Ends movement. Can't undo
# fire.") left the deck for Confirm's hover (issue 4407, _action).
func _undo_in_commit(primary: Dictionary) -> bool:
	return deck_collapsed and not range_deck and str(primary.get("act", "")) == "confirm" and bool(_button_data("undo").get("on", false))


func _undo_row(r: Rect2, undo: Dictionary) -> void:
	var w := px(BTN_PAD) * 2.0 + _width("Undo", f_med, 17)
	var ur := Rect2(r.end.x - w, r.position.y, w, r.size.y)
	var hi := _hit(ur, "undo", null, "Undo (%s)\n%s" % [KeyBindings.key_label(&"vs_undo"), str(undo.get("tip", "Take back the plan's last step."))])
	_panel(ur, "btn", false, hi)
	_text(ur.position.x + px(BTN_PAD), _centred_y(r.position.y + (r.size.y - px(SHADOW)) * 0.5, f_med, 17, CAP_MED), "Undo", f_med, 17, TEXT, "key_word")


## Kept as a public helper for truth_pass_test.gd (which exercises the Command hover region directly).
func _orders(x: float, y: float, w: float, h: float, primary: Dictionary) -> void:
	var orders := _collect_orders(primary)
	if not orders.is_empty():
		_paint_orders_grid(Rect2(x, y, w, h), orders)


func _paint_orders_grid(r: Rect2, orders: Array[Dictionary], first_w := -1.0) -> void:
	var gap := px(BTN_GAP)
	if first_w < 0.0:
		first_w = r.size.x
	var rws := _order_rows(first_w, orders)
	if rws.is_empty():
		return
	var rules_n := rws.count([])
	var row_h := minf(_cell_h(), floorf((r.size.y - gap * float(rws.size() - 1) - px(HEAD_H) * rules_n) / float(rws.size() - rules_n)))
	var y := r.position.y
	# H8-1 cells share one column width, so a lone order spans the row.
	for row_i in rws.size():
		var row: Array = rws[row_i]
		if row.is_empty():
			_group_rule(Rect2(r.position.x, y, r.size.x, px(HEAD_H)), str(ORDER_GROUPS[1].name))
			y += px(HEAD_H) + gap
			continue
		var n := row.size()
		var split := _split_at(row) if deck_collapsed else 0   # H8-5: the first order of the second group in a shared row
		var width := (first_w if row_i == 0 else r.size.x) - (gap if split > 0 else 0.0)
		var cell_w := floorf((width - gap * float(n - 1)) / float(n))
		var x := r.position.x
		for col_i in n:
			if split > 0 and col_i == split:
				_line(Vector2(x, y + px(5)), Vector2(x, y + row_h - px(7)), HAIR)
				x += gap
			_order_button(Rect2(x, y, cell_w, row_h), row[col_i], deck_collapsed)
			x += cell_w + gap
		y += row_h + gap


static func _split_at(row: Array) -> int:
	var second: Array = _flat_rows(ORDER_GROUPS[1])[0]
	for i in row.size():
		if str(row[i].get("slot", "")) in second:
			return i
	return 0


# Issue 4302: the engraved rule between the two groups, named at its left end.
func _group_rule(r: Rect2, name: String) -> void:
	var w := _text(r.position.x, roundf(r.get_center().y - _text_h(f_med, 17) * 0.5), name, f_med, 17, TEXT2, "orders_group")
	var y := roundf(r.get_center().y + px(1))
	_line(Vector2(r.position.x + w + px(10), y), Vector2(r.end.x, y), HAIR)


# The y of a word's top so its capitals sit optically centred at cy (a face's middle, above the art's drop shadow).
func _centred_y(cy: float, f: Font, fs: float, cap: float) -> float:
	return roundf(cy + px(fs) * cap * 0.5 - f.get_ascent(_fpx(fs)))


# A numeral pill whose right edge is at x_right, its digit's baseline on `baseline` (issue 3737: it shares its label's
# baseline). Numbers only (R593): a prompt's answers and the armed gun's own. No button wears a letter or a named key; its hover says it.
func _keycap(x_right: float, baseline: float, digit: String) -> void:
	var tw := _width(digit, f_num, 17)
	var cap_h := px(KEYCAP_H)
	var cap_w := maxf(px(KEYCAP_H), tw + px(KEYCAP_PAD) * 2.0)
	# the face (above the 3.6 px front lip) centres on the digit
	var cap_mid := baseline - px(17) * 0.38
	var face_h := cap_h - px(3)
	var cap_r := Rect2(roundf(x_right - cap_w), roundf(cap_mid - face_h * 0.5), roundf(cap_w), cap_h)
	_panel(cap_r, "keycap")
	_text(roundf(cap_r.get_center().x - tw * 0.5), baseline - f_num.get_ascent(_fpx(17)), digit, f_num, 17, TEXT2, "key")


func _action_box(r: Rect2, a: Dictionary) -> void:
	var hi := _hit(r, a.act, null, str(a.tip), true)
	# Issue 3737: an executable plan is the one filled ember button; any other confirm (or the H8-5 End ship) is the
	# ember-barred primary in ember ink, so the plan's commit always outranks it.
	var planned: bool = bool(a.get("planned", false))
	if str(a.act) == "confirm":
		marks.append({"k": "action", "r": r, "planned": planned})
	_panel(r, "ember" if planned else "primary", false, hi)
	var cy := r.position.y + (r.size.y - px(SHADOW)) * 0.5
	var left := r.position.x + px(BTN_PAD if planned else PRIMARY_PAD)
	var room := r.end.x - px(BTN_PAD) - left
	var fit := fit_action(title_case(str(a.label)), room, f_med, k)
	var lab := _trim(str(fit.t), f_med, fit.fs, room)
	var lw := ceilf(_width(lab, f_med, fit.fs))
	var lx := clampf(roundf(r.get_center().x - lw * 0.5), left, maxf(left, floorf(left + room - lw)))
	_text(lx, _centred_y(cy, f_med, fit.fs, CAP_MED), lab, f_med, fit.fs, GS.ON_EMBER if planned else EMBER, "action")


# Issue 4269: the commit's verb in Title Case ("Fire Null Cannon", "Move and Fire"). A weapon keeps its own capitals and the
# small joining words stay lower case.
static func title_case(s: String) -> String:
	var words := s.split(" ")
	for i in words.size():
		if i == 0 or words[i] not in TITLE_SMALL:
			words[i] = words[i].left(1).to_upper() + words[i].substr(1)
	return " ".join(words)


# Issue 4073, 4077 & 4128: step Barlow Medium down to the 17 px floor so the action verb sits cleanly inside its 9-patch
# margins without crowding, then fall back to Fire 1 Gun if one weapon's name is still too wide.
static func fit_action(label: String, room: float, font: Font, scale_k: float) -> Dictionary:
	for fs in range(int(ACTION_FS), int(ACTION_FS_MIN) - 1, -1):
		if ceilf(font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_px(fs, scale_k)).x) <= floorf(room):
			return {"t": label, "fs": float(fs)}
	var low := label.to_lower()
	if low.begins_with("fire the ") or (low.begins_with("fire ") and low != "fire 1 gun" and not low.ends_with(" guns")):
		return {"t": "Fire 1 Gun", "fs": ACTION_FS}
	return {"t": label, "fs": ACTION_FS_MIN}


func _collect_orders(primary: Dictionary) -> Array[Dictionary]:
	var by_slot := {}
	if not card.is_empty():
		for o in ship.get("orders", []):
			var id := str(o.act)
			if not bool(o.get("on", false)) and id in ["ram"]:
				continue
			var original := str(o.get("text", ""))
			var label := _without_key(original)
			var key := str(o.get("ability", id))
			if key == "focus":
				label = "Focus"
			elif key == "reload":
				label = "Reload"
			elif id == "rotl":
				label = "Turn Left"
				key = "turn_left"
			elif id == "rotr":
				label = "Turn Right"
				key = "turn_right"
			var tip_head := original
			var order_key := _order_key(id)
			if id == "brace" and not ("(" in tip_head):
				tip_head = "Brace (%s)" % order_key
			elif id == "ability" and not ("(" in tip_head):
				tip_head = "%s (%s)" % [original, order_key]
			elif id == "rotl" and not ("(" in tip_head):
				tip_head = "Turn left (%s)" % order_key
			elif id == "rotr" and not ("(" in tip_head):
				tip_head = "Turn right (%s)" % order_key
			var body := str(o.get("tip", ""))
			var slot := str(o.get("arg")) if id == "stance" else id
			var spare := ""
			if id == "stance" and o.has("spares"):
				var count := "∞" if int(o.spares) >= 99 else str(o.spares)
				body += "\nSpare wings · " + count
				if o.get("active", false): spare = count
			by_slot[slot] = {
				"act": id, "arg": o.get("arg"), "on": bool(o.get("on", false)), "label": label, "spare": spare,
				"tip": tip_head + ("\n" + body if body != "" else ""),
				"glyph": key if id in ["rotl", "rotr"] else Icons.order(key),
				"active": bool(o.get("active", false)), "cooldown": int(o.get("cooldown", 0)),
				"key": order_key,
			}
	if bool(cmd.get("available", false)) or bool(cmd.get("ready", false)):
		var cmd_name := str(cmd.get("label", "Command"))
		var cmd_key := KeyBindings.keycap_for(&"vs_command")
		var is_reserve := bool(cmd.get("reserve", false))
		var tip := ("%s (%s)\nReserve Signal Key: second use of %s at Power 1." if is_reserve else "%s (%s)\nYour Admiral's Command, once per battle: %s.") % [cmd_name, cmd_key, cmd_name]
		var details := str(cmd.get("tip", ""))
		if details != "":
			tip += "\n" + details
		if cmd.get("ready", false):
			tip += "\nPress it twice to give the order."
		by_slot["command"] = {
			"act": "command", "label": cmd_name,
			"on": bool(cmd.get("ready", false)), "glyph": Icons.order(str(cmd.get("id", "command"))),
			"tip": tip, "active": bool(cmd.get("active", false)), "cooldown": 0, "key": cmd_key,
		}
	for id in ["undo", "cancel"]:
		if id == primary.get("act", "") or (id == "undo" and _undo_in_commit(primary)):
			continue
		var b := _button_data(id)
		if bool(b.get("on", false)):
			var label := "Undo" if id == "undo" else _without_key(str(b.text))
			var hk := KeyBindings.key_label(&"vs_undo") if id == "undo" else "Esc"
			var head := "%s (%s)" % [label, hk]
			var body := str(b.get("tip", "Take back the last step." if id == "undo" else "Cancel the current plan."))
			by_slot[id] = {
				"act": id, "label": label, "on": true, "glyph": id,
				"tip": head + ("\n" + body if body != "" else ""), "active": false, "cooldown": 0, "key": hk,
			}
	var p_act := str(primary.get("act", ""))
	for id in ["end", "next"]:
		if id == p_act:
			continue
		var b := _button_data(id)
		if bool(b.get("on", false)):
			var raw := str(b.text)
			var hk := KeyBindings.keycap_for(&"vs_end_ship") if id == "end" else KeyBindings.keycap_for(&"vs_next_ship")
			var head := "%s (%s)" % [_without_key(raw), KeyBindings.end_ship_keys() if id == "end" else hk]
			var body := str(b.get("tip", ""))
			by_slot[id] = {
				"act": id, "label": _without_key(raw), "on": true, "glyph": id,
				"tip": head + ("\n" + body if body != "" else ""), "active": false, "cooldown": 0, "key": hk,
				"quiet": p_act == "confirm",
			}
	var out: Array[Dictionary] = []
	for group: Dictionary in ORDER_GROUPS:
		for slot in _flat_rows(group)[0]:
			if by_slot.has(slot):
				by_slot[slot]["slot"] = slot
				out.append(by_slot[slot])
	return out


# Every order that has a key names it on its hover, on both decks (R593).
const ORDER_ACTIONS := {
	"brace": &"vs_brace",
	"ability": &"vs_ability",   # issue 4054 B4: H, never F (camera focus)
	"rotl": &"vs_turn_left",
	"rotr": &"vs_turn_right",
	"ram": &"vs_ram",
}


static func _order_key(id: String) -> String:
	return KeyBindings.keycap_for(ORDER_ACTIONS[id]) if ORDER_ACTIONS.has(id) else ""


func _order_button(r: Rect2, o: Dictionary, icon_only: bool) -> void:
	var enabled := bool(o.on)
	var active := bool(o.get("active", false))
	var cooldown := int(o.get("cooldown", 0))
	var label := title_case(str(o.label))   # issue 4302 (A2): every button on the console is in Title Case
	var tip := str(o.get("tip", ""))
	if cooldown > 0:
		label = "%d rd" % cooldown
		tip += "\nCooldown: %d round%s remaining." % [cooldown, "" if cooldown == 1 else "s"]
	var hi := _hit(r, str(o.act) if enabled else "", o.get("arg"), tip)
	var quiet := bool(o.get("quiet", false)) and enabled and not active
	var is_primary := bool(o.get("primary", false)) and enabled and not active
	var style := "btn_active" if active else ("primary" if is_primary else ("btn" if enabled else "btn_disabled"))
	_panel(r, style, active, hi)

	var col := EMBER if active else (TEXT if enabled else TEXT3)
	if quiet:
		col = TEXT2   # issue 3737: with a plan open, End ship and Next ship step down a weight
	var ic_sz := 20.0
	var cy := r.position.y + (r.size.y - px(SHADOW)) * 0.5   # the face's middle, above the drop shadow
	if icon_only:
		_glyph(str(o.glyph), Vector2(roundf(r.get_center().x - px(ic_sz) * 0.5), roundf(cy - px(ic_sz) * 0.5)), ic_sz, col)
		return

	var left := r.position.x + px(PRIMARY_PAD if is_primary else BTN_PAD)
	_glyph(str(o.glyph), Vector2(left, roundf(cy - px(ic_sz) * 0.5)), ic_sz, col)
	var tx := left + px(ic_sz) + px(ICON_GAP)
	var ty := _centred_y(cy, f_med, 18, CAP_MED)
	var baseline := ty + f_med.get_ascent(_fpx(18))
	var right := r.end.x - px(8)
	var spare := str(o.get("spare", ""))
	if spare != "":
		var sw := _width(spare, f_num, 17)
		if right - tx >= _width(label, f_med, 18) + px(8) + sw:
			_text(right - sw, baseline - f_num.get_ascent(_fpx(17)), spare, f_num, 17, col)
			right -= sw + px(8)
	_text(tx, ty, _trim(label, f_med, 18, maxf(px(16), right - tx)), f_med, 18, col, "join" if col == TEXT3 else "")


# ---------------------------------------------------------------- Enemy Turn Right Stack

func _layout_enemy_right_stack(right_x: float, deck_bottom: float, right_w: float) -> void:
	var actor_h := px(142)
	orders_r = Rect2(right_x, deck_bottom - actor_h, right_w, actor_h)
	_panel(orders_r, "deck")
	_enemy_actor(Rect2(orders_r.position.x + px(10), orders_r.position.y + px(8), orders_r.size.x - px(20), orders_r.size.y - px(16)))
	blockers.append(orders_r)
	# Issue 4030 R2: no greyed "Orders paused" box above it. The actor card already says whose turn it is; a panel of
	# guns and orders that cannot be used gave the player nothing to decide and covered the board.


func _enemy_actor(r: Rect2) -> void:
	var actor: Dictionary = phase.get("actor", {})
	var who := str(actor.get("name", ""))
	var x := r.position.x
	var y := r.position.y
	var w := r.size.x
	var full_heading := "Enemy turn" if who == "" else "Enemy turn: %s is acting" % who
	if _width(full_heading, f_name, 28) <= w:
		_text(x, y, full_heading, f_name, 28, TEXT, "enemy_actor_heading")
	else:
		var med_fs := 21.0
		while med_fs > 17.0 and _width(full_heading, f_med, med_fs) > w:
			med_fs -= 1.0
		var hy := y + roundf((px(30) - _text_h(f_med, med_fs)) * 0.5)
		_text(x, hy, _trim(full_heading, f_med, med_fs, w), f_med, med_fs, TEXT, "enemy_actor_heading")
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
	if not cap is Dictionary or cap.is_empty() or _raised_card().has_area():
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
	var card_r := Rect2(x, deck_y - card_h, width, card_h)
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
	if is_equal_approx(card_r.end.y, deck_y):
		captain_r = card_r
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
	if not cap is Dictionary or cap.is_empty():
		return ""
	var trait_line := str(cap.get("trait_line", ""))
	if trait_line != "" and not range_deck and not _raised_card().has_area():
		return ""   # the captain's card is on the deck
	var call := str(cap.get("callsign", ""))
	return "\nCaptain %s%s. %s" % [str(cap.get("full_name", "Captain")), (" / " + call) if call != "" else "", trait_line if trait_line != "" else "No captain perk yet."]


func _ship_losses(x: float, deck_y: float, ship_w: float, usable: float) -> void:
	_flag_beside = Rect2()
	var losses: PackedStringArray = ship.get("section_losses", PackedStringArray())
	if losses.is_empty():
		return
	var width := minf(usable, maxf(ship_w, px(340)))
	var lrows := PackedStringArray()
	for loss in losses:
		lrows.append_array(_lines(loss_head(loss), f_body, 17, width - px(16)))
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
	# Issue 4457: over a raised card the column can be full. Then this strip is only as wide as its words, and the status
	# flag stands beside it (_status_strip) instead of being dropped.
	if _raised_card().has_area() and not enemy_turn() and plain(str(ship.get("flags", ""))) != "" \
			and strip.position.y - px(6) - _status_strip_h() < _left_column_end() + px(6):
		strip.size.x = 0.0
		for row in lrows:
			strip.size.x = maxf(strip.size.x, ceilf(_width(row, f_body, 17)) + px(16))
		_flag_beside = strip
	_panel(strip, "card")
	blockers.append(strip)
	for i in lrows.size():
		_text(x + px(8), strip.position.y + px(6) + i * line_h, lrows[i], f_body, 17, TEXT)
	_hit(strip, "", null, "\n".join(losses) + ("\n" + detail_bb if detail_bb != "" else ""))


# Issue 3999 (R177, from Arm B): a loss sentence's head for the deck strip ("Mid lost" from "Mid lost: Sear battery,
# shield generator disabled."); the whole sentence, with every disabled system, is the strip's tip.
static func loss_head(loss: String) -> String:
	return loss.get_slice(":", 0).trim_suffix(".")


func _left_column_end() -> float:
	return rail_r.end.y if rail_r.has_area() and not range_deck else turn_r.end.y


func _status_strip_h() -> float:
	return ceilf(_text_h(f_body, 17)) + px(12)


func _status_strip(x: float, deck_y: float, w: float) -> void:
	# Issue 4128 (#007): only show non-duplicated ship status flags (Braced, On fire, etc.);
	# the consolidated Orders/Target deck already shows the live plan summary.
	var fl := plain(str(ship.get("flags", "")))
	if fl == "":
		return
	var say := fl
	var detail := keyword_tip(fl)
	var tip := fl + ("\n" + detail if detail != "" else "")
	# Keep the full tick description in the tooltip when several flags share one line.
	if ship.has("fire_note") and fl != ship.fire_note:
		say = fl.replace(ship.fire_note, "On fire.")
	var text_w := minf(w, px(420))
	var strip_h := _status_strip_h()
	var sr := Rect2(x, deck_y - strip_h - px(6), text_w, strip_h)
	for _i in blockers.size():
		var old_y := sr.position.y
		for b in blockers:
			if sr.intersects(b):
				sr.position.y = minf(sr.position.y, b.position.y - sr.size.y - px(6))
		if is_equal_approx(old_y, sr.position.y):
			break
	var beside := _flag_beside.has_area()
	if beside:
		var left := _flag_beside.end.x + px(6)
		text_w = minf(_raised_card().end.x - left, px(420))
		sr = Rect2(left, _flag_beside.position.y, text_w, _flag_beside.size.y)
	elif sr.position.y < _left_column_end() + px(6):
		return
	for b in blockers:
		if sr.intersects(b):
			return
	_panel(sr, "card")
	_text(sr.position.x + px(10), sr.position.y + px(6 if beside else 5), _trim(say, f_body, 17, text_w - px(20)), f_body, 17, TEXT2)
	_hit(sr, "", null, tip)
	blockers.append(sr)


func _pin_folds_log() -> bool:
	return target_pinned and not pin_log_open and not log_collapsed


func _log(right: float, bottom: float, w: float) -> void:
	log_r = Rect2()
	if not log_enabled:
		return
	var raised := _raised_card()
	if raised.has_area():
		var beside := right - raised.end.x - px(LOG_GAP + LOG_FEATHER)
		if beside > 0.0:
			w = minf(w, beside)
		else:
			bottom = minf(bottom, raised.position.y - px(LOG_GAP))
	elif docked_card().end.x > right - w:
		bottom = minf(bottom, docked_card().position.y - px(LOG_GAP))   # a card taller than the corner beside it
	var folded := log_collapsed or _pin_folds_log()
	# Issue 4302: a tall deck at a large UI scale leaves less room under the enemy's block, so the log drops its oldest
	# lines, and folds to one when not even that fits, instead of running into the deck. One line is 26 px, the head 41.
	var room_h := bottom - foe_r.end.y - px(8) if foe_r.has_area() else INF
	var shown := 3
	while shown > 1 and px(41 + shown * 26) > room_h:
		shown -= 1
	folded = folded or px(67) > room_h
	var entries := log_lines.slice(maxi(0, log_lines.size() - (1 if folded else shown)))
	var latest := _lines(str(entries[-1]), f_body, 17, w - px(24)) if not folded and not entries.is_empty() else PackedStringArray()
	var wrapped := latest.size() > 1 and px(67 + shown * 26) <= room_h
	var h := px(31 if folded else 41 + (shown + int(wrapped)) * 26)
	# The guns set the bottom edge. A folded log that cannot fit under the enemy goes beside it.
	if room_h < h:
		right = foe_r.position.x - px(LOG_GAP)
		w = minf(px(240), right - maxf(rail_r.end.x, turn_r.end.x) - px(LOG_GAP))
	log_r = Rect2(right - w, bottom - h, w, h)
	var x := log_r.position.x + px(12)
	var y := log_r.position.y + px(5)
	# Issue 4302: a darker veil under every word, feathered wide on the three free sides so no box edge shows; short below,
	# where the next panel starts.
	_veil(log_r.grow_individual(px(LOG_FEATHER), px(LOG_FEATHER), px(LOG_FEATHER), px(LOG_GAP - 1.0)), Brand.KEEL_LOG_VEIL,
		Vector4(px(LOG_FEATHER), px(LOG_FEATHER), px(LOG_FEATHER), px(LOG_GAP - 1.0)))
	var lw := _text(x, y, "Log", f_med, 17, TEXT, "log", true)
	if not log_follow_folded:
		_glyph("expand" if folded else "collapse", Vector2(right - px(30), y), 20, TEXT)
	for i in entries.size():
		var tx := x + (lw + px(14) if folded else 0.0)
		var ty := y if folded else y + px(28 + i * 26)
		var col := TEXT if i == entries.size() - 1 else TEXT2
		var entry := str(entries[i])
		var room := right - tx - px(41 if folded else 12)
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
		var caption := _trim_keep_tail(entry, f_body, 17, room)   # issue 4054 B4: the damage it did stays at the end
		_text(tx, ty, caption, f_body, 17, col, "log", true)
		if not folded and caption != entry:
			_hit(Rect2(tx, ty, right - tx, px(25)), "", null, entry)
	var log_tip := "Expand the battle log." if folded else "Collapse the battle log."
	if folded and not entries.is_empty():
		log_tip = str(entries[-1]) + "\n" + log_tip
	if not log_follow_folded:
		_hit(Rect2(log_r.position, Vector2(w, px(29))), "log_collapse", null, log_tip + " %s opens the full history." % KeyBindings.key_label(&"vs_battle_log"))
	blockers.append(log_r)


# ---------------------------------------------------------------- Shared Readout Helpers (kept for tests & tips)



static func _ratio(value: float, cap: float) -> float:
	return clampf(value / cap, 0.0, 1.0) if cap > 0.0 else 0.0


func _bar(r: Rect2, f: float, col: Color, track: Color) -> void:
	_rect(r, track)
	if f > 0.0:
		_rect(Rect2(r.position, Vector2(r.size.x * f, r.size.y)), col)


static func keyword_tip(line: String) -> String:
	var out := PackedStringArray()
	var keywords := {
		"Braced": "Braced: the ship takes 40% less hull damage at base (more with Brace upgrades, up to 85%) until its next turn. A braced ship does not turn or fire, except that a Juggernaut can still fire after its ram. A Sunward ship also covers one adjacent ally facing the same way.",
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
		for i in mini(sh.size(), 4):
			parts.append("%s %d" % [words[i], int(sh[i])])
		s += "\nShield pool %d of %d. Sides catch: %s." % [int(target.get("shp", 0)), int(target.shMax), ", ".join(parts)]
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
			"part": m.fn.callv([self] + m.args)
			"order": DeckBar.DeckOrders.paint(self, m)
			"arc_rim":
				for i in m.points.size():
					draw_dashed_line(m.points[i - 1], m.points[i], TEXT2, maxf(1.0, 1.2 * k), 6 * k)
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
			"portrait":
				draw_texture_rect(m.tex, m.r, false)
			"strength":
				_paint_strength(m)

	if not primary and fill.a > 0.0 and not _hovered_has_panel():
		draw_rect(hr, fill)
	if has_focus() and plan_row.has_area():
		draw_rect(plan_row.grow(px(2)), TEXT, false, px(2))

	for it in items:
		var p := Vector2(it.x, it.y + it.asc)
		if bool(it.get("backing", false)):
			var bg_r := Rect2(it.x - px(4), it.y - px(1), it.w + px(8), it.h + px(2))
			draw_style_box(H5.section_plate_box(), bg_r)
		if bool(it.edge):
			draw_string_outline(it.f, p, it.t, HORIZONTAL_ALIGNMENT_LEFT, -1, _fpx(it.size), int(maxf(2.0, px(3))), Brand.KEEL_TEXT_EDGE)
		draw_string(it.f, p, it.t, HORIZONTAL_ALIGNMENT_LEFT, -1, _fpx(it.size), it.col)


func _hovered_has_panel() -> bool:
	if _hover < 0:
		return false
	for m in marks:
		if m.k in ["panel", "order"] and int(m.get("hit", -1)) == _hover:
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
			draw_style_box(H5.console_box(k), r)
		"well":
			draw_style_box(H5.recess_box(k), r)
		"card":
			draw_style_box(H5.console_box(k), r)
		# Issue 3370 run 5: every deck button is the Tier 3 kit's ST-3 command button (authored, baked art).
		"ember":
			var st := "pressed" if is_prs else ("hover" if is_hov else "normal")
			draw_style_box(T3.cmd_box("ember", st, k), r)
		"primary":
			var st := "pressed" if is_prs else ("hover" if is_hov else "normal")
			draw_style_box(T3.cmd_box("primary", st, k), r)
		"btn":
			var st := "pressed" if is_prs else ("hover" if is_hov else "normal")
			draw_style_box(T3.cmd_box("cmd", st, k), r)
		"btn_active":
			draw_style_box(T3.cmd_box("cmd", "pressed" if is_prs else "active", k), r)
		"btn_disabled":
			draw_style_box(T3.cmd_box("cmd", "disabled", k), r)
		"row", "row_active":
			# a weapon row: words on the deck face; a row you can fire lifts on hover, the armed gun stays engaged
			var live := hi >= 0 and hi < hits.size() and str(hits[hi].act) != ""
			if live and is_prs:
				draw_style_box(T3.cmd_box("cmd", "pressed", k), r)
			elif style == "row_active":
				draw_style_box(T3.cmd_box("cmd", "active", k), r)
			elif live and is_hov:
				draw_style_box(T3.cmd_box("cmd", "hover", k), r)
		"keycap":
			draw_style_box(T3.keycap_box(k), r)
		"pill":
			draw_style_box(T3.shared_box("t3_pill", k), r)
		"shield_track":
			draw_style_box(H5.shield_bar_track_box(), r)
		"shield_fill":
			draw_style_box(H5.shield_bar_fill_box(), r)
		"fleet", "fleet_active":
			draw_style_box(H5.fleet_slot_box(style == "fleet_active"), r)
			if is_hov and hi >= 0 and str(hits[hi].act) != "":
				draw_rect(r, Color(TEXT, 0.14 if is_prs else 0.08))


# Issue 4302 (A8): the enemy fleet's strength, a recessed bar cut into one cell a CP. What must still go for the fleet to
# break is bright red, what may stay is dim, and a gold tick marks the break point between them.
func _paint_strength(m: Dictionary) -> void:
	var r: Rect2 = m.r
	var start := maxf(1.0, float(m.start))
	var now := clampf(float(m.now) / start, 0.0, 1.0)
	var at := clampf(float(m.breaks) / start, 0.0, 1.0)
	draw_rect(r, T3.colour(&"groove"))
	draw_rect(r.grow(-px(1)), T3.colour(&"track"))
	var inner := r.grow(-px(2))
	draw_rect(Rect2(inner.position, Vector2(inner.size.x * minf(now, at), inner.size.y)), Color(DMG, 0.45))
	if now > at:
		draw_rect(Rect2(inner.position.x + inner.size.x * at, inner.position.y, inner.size.x * (now - at), inner.size.y), DMG)
	if start <= STRENGTH_CELLS:
		for i in range(1, int(start)):
			var cx := roundf(inner.position.x + inner.size.x * i / start)
			draw_line(Vector2(cx, inner.position.y), Vector2(cx, inner.end.y), T3.colour(&"groove"), maxf(1.0, px(2)))
	var bx := roundf(inner.position.x + inner.size.x * at)
	draw_line(Vector2(bx, r.position.y - px(3)), Vector2(bx, r.end.y + px(3)), H5.WELL_BASE, maxf(3.0, px(5)))
	draw_line(Vector2(bx, r.position.y - px(3)), Vector2(bx, r.end.y + px(3)), GOAL, maxf(1.0, px(3)))


func _paint_paper_doll(m: Dictionary) -> void:
	var bounds: Rect2 = m.r
	var doll := H5.paper_doll(str(m.code))
	if doll.is_empty():
		return
	var hull_r := _doll_image_rect(bounds, doll)

	# Zero circular shield halos: shields read via the horizontal Glacier bar below the well.
	var secs: Array = m.sections
	var zones: Dictionary = doll.get("zones", {})
	var broken: Dictionary = doll.get("broken", {})
	var keys := Sections.KEYS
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
	# The range deck reserves the band for the camera only. Each group blocks its own clicks.
	# skill_target draws only its prompt and fleet rail (both in blockers); sheet_r is hidden there.
	var solid: bool = not range_deck and ask.get("kind") != "skill_target"
	if (not playing and solid and sheet_r.has_point(p)) or log_r.has_point(p) or hit_at(p) >= 0:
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


func _say_hover(h: Dictionary) -> void:
	_said_gun = h.get("gun", {})
	hover_tip.emit(str(h.get("tip", "")), Rect2(h.get("r", Rect2())).position, _said_gun)


func _gui_input(e: InputEvent) -> void:
	ensure_layout()
	if e.is_action_pressed("ui_accept") and plan_row.has_area():
		accept_event()
		act.emit("plan", null)
		return
	if e is InputEventMouseMotion:
		if (e.button_mask & MOUSE_BUTTON_MASK_LEFT) == 0:
			_pressed = {}
		_hover = hit_at(e.position)
		var h := hits[_hover] if _hover >= 0 and _hover < hits.size() else {}
		_set_weapon_hover(int(h.get("wrow", -1)))
		mouse_default_cursor_shape = CURSOR_POINTING_HAND if h.get("act", "") != "" else CURSOR_ARROW
		_said_at = e.position
		_say_hover(h)
		queue_redraw()
	elif e is InputEventMouseButton:
		accept_event()
		if has_focus(): release_focus()   # a mouse order leaves Enter and Space to the battle
		if e.button_index == MOUSE_BUTTON_LEFT:
			_pressed = {}
			queue_redraw()
		if not e.pressed:
			return
		if not playing and (range_deck or not fleet_collapsed) and e.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and rail_r.has_point(e.position):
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
			elif h.act == "fleet_collapse":
				fleet_collapsed = not fleet_collapsed
				mark()
			elif h.act == "log_collapse" and target_pinned and not log_collapsed and not plan_folds_log:
				pin_log_open = not pin_log_open
				mark()
				if pin_log_open and plan_bottom > 0.0: act.emit(h.act, h.arg)   # the HUD puts the plan away
			else:
				if h.act == "log_collapse" and (log_collapsed or plan_folds_log): pin_log_open = target_pinned   # the pin does not fold it again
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
	return "To hit: %s. Damage is the expected total of all %d guns in arc." % [", ".join(bits), bearing]
