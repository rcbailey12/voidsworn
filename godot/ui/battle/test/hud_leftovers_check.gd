extends SceneTree
## Issue 4741: three things the battle HUD left behind, driven through the real HUD.
##   1. A menu over the battle hides both hover boxes at once: the HUD's own menu (show_menu) and the game's pause menu
##      (hold_menu). A late answer or a new UI scale while it is open brings neither back. After Resume nothing stale
##      returns, and the next question shows its box again.
##   2. Hide Fleet is the player's choice, so a new UI scale or window size keeps the rail folded, or open.
##   3. The Terrain key never covers the round block, the fleet rail or the Orders deck, from 1280x720 to 3840x2160 at 1.3
##      UI scale with eight ships, and it still stands beside the deck wherever the window has room for it. A teaching tip
##      card shares that seat rule: never on the Orders deck, and at 16:9 or wider clear of the open key as well.
## Run: godot --headless --path godot --script res://ui/battle/test/hud_leftovers_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const HUD := preload("res://ui/battle/hud.gd")
const PauseMenu := preload("res://ui/pause_menu.gd")
const UiScale := preload("res://ui/ui_scale.gd")

const HINT := "No route within the movement left, including turns and terrain costs."
const DETAIL := "Brace (B)\nHalves the next hit."
const TIP := "Click a blue hex to plan your move, Q or E to turn, and Enter or Space to confirm. Moving 3 or more hexes makes you harder to hit."
const SHIPS := 8
const SECTIONS := 3
const WINDOWS: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(1280, 800), Vector2i(1280, 960), Vector2i(1280, 1024), Vector2i(1366, 768),
	Vector2i(1440, 900), Vector2i(1600, 900), Vector2i(1600, 1200), Vector2i(1920, 1080), Vector2i(1920, 1200), Vector2i(2560, 1080),
	Vector2i(2560, 1440), Vector2i(3440, 1440), Vector2i(3840, 2160)]
# At 1.3 the full gun list leaves an open key no clear spot at all in these three (the check proves that), so there it may
# rest on the guns. The round, the fleet and the Orders deck stay clear even then.
const NO_ROOM: Array[Vector2i] = [Vector2i(1280, 960), Vector2i(1280, 1024), Vector2i(1600, 1200)]
const TERRAIN := [["Relay (gold hex)", "#ffc759", "Hold it at the end of a round to score."],
	["Ion storm", "#2e8ff5", "Ships inside lose 2 shield at the start of their turn, and shots through it lose 20 Aim."],
	["Debris", "#dbc48f", "Ships inside are harder to hit, and moving through it costs 1 more."],
	["Asteroids, Wreck", "#f28f3d", "Blocks movement and fire."], ["Moonlet (solid)", "#f28f3d", "Blocks movement and fire."]]

var fails := 0
var passed := 0
var finished := 0


# What PauseMenu reads from main.gd.
class StandInMain extends Node:
	var settings := {"reduce_motion": true}
	var playtest_notes = null
	func _note_up() -> bool: return false


func _init() -> void:
	Guard.arm(self, "hud_leftovers_check", 90.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
	else:
		fails += 1
		print("FAIL: " + what)


func _frames(n := 2) -> void:
	for _i in n:
		await process_frame


func _run() -> void:
	await _check_menus()
	await _check_fold()
	await _check_key()
	UiScale.set_player(1.0)
	check(finished == SECTIONS, "every section ran to its end (%d of %d)" % [finished, SECTIONS])
	print("hud_leftovers_check: %d passed, %d failed" % [passed, fails])
	quit(1 if fails > 0 else 0)


func _hud(size: Vector2i, scale: float) -> HUD:
	root.size = size
	UiScale.set_player(scale)
	var h := HUD.new()
	root.add_child(h)
	await _frames()
	_feed(h, 5)
	return h


func _feed(h: HUD, guns: int) -> void:
	h.set_info({"foe_name": "the Glasswrights", "foe_ships": 4, "heat": 3})
	h.set_top(1, "Your turn (3 ready)", "Objective: break their fleet", "End ship (Space)", true, false, false, "Win: x")
	h.set_roster(range(SHIPS).map(func(i: int) -> Dictionary: return {"id": "p%d" % i, "name": "Noon Kept %d" % i, "cls": "Picket", "code": "C14s_23",
		"hp": 56, "maxHp": 56, "shMax": 55, "shp": 43, "status": "Up", "sel": i == 0, "done": false, "flag": i == 0, "new": false, "danger": 0}))
	h.set_panel({"name": "Noon Kept 0", "cls": "Eclipse cruiser", "side": "player", "flag": true, "hp": 56, "maxHp": 56, "sh": [12, 15, 20, 11],
		"shMax": 80, "shp": 73, "code": "C14s_23", "sections": [], "stats": "", "captain": "", "move": [1, 4], "arm": 20, "turns": 1, "tag": "ACTING",
		"danger": 1, "flags": "", "weapons": range(guns).map(func(i: int) -> Dictionary: return {"i": i, "name": "Sear lance %d" % i, "arc": "F",
			"hit": -1, "kind": "lance", "range": 5, "distance": 4, "why": "fired", "ready": false, "dmg": 0, "cost": "CD 2", "desc": "x"}),
		"orders": [{"text": "Brace (B)", "act": "brace", "on": true, "tip": "x"}, {"text": "Turn left (Q)", "act": "rotl", "on": true},
			{"text": "Turn right (E)", "act": "rotr", "on": true}]})
	h.set_card({"name": "Noon Kept 0", "cls": "x", "flag": true, "tag": "ACTING", "more": "", "steps": [], "hint": "x", "say": "x", "planned": true,
		"aim": false, "teach": false, "buttons": [{"text": "Fire 2 guns (Enter)", "act": "confirm", "on": true, "primary": true},
			{"text": "Clear plan (Esc)", "act": "cancel", "on": true}, {"text": "Next ship (Tab)", "act": "next", "on": true, "big": true},
			{"text": "End ship (Space)", "act": "end", "on": true, "big": true}]})
	h.set_phase("player", "", -1.0, {})
	h.ledger.ensure_layout()


# ---------------------------------------------------------------- 1. the hover boxes behind a menu

# The two ways the battle asks for words: battle.gd calls show_tip, and a deck button sends the deck's own signal.
func _ask_tip(h: HUD) -> void:
	h.show_tip(HINT, Vector2(root.size) * 0.5)


func _ask_detail(h: HUD) -> void:
	h.ledger.hover_tip.emit(DETAIL, h.ledger.orders_r.position)


func _check_menus() -> void:
	for way: String in ["show_menu", "hold_menu"]:
		var h := await _hud(Vector2i(1920, 1080), 1.0)
		var main := StandInMain.new()
		root.add_child(main)
		_ask_tip(h)
		_ask_detail(h)
		check(h.tip.visible and h.dtip.visible, way + ": both hover boxes show over the open battle")
		var pause: CanvasLayer = null
		if way == "show_menu":
			h.show_menu("Menu", [["Resume", "menu_close"], ["Quit the game", "quit"]])
		else:
			pause = PauseMenu.open(main, {"pause": true, "exits": []})
			h.hold_menu(pause)
		check(not h.tip.visible, way + ": the route hint goes as the menu opens")
		check(not h.dtip.visible, way + ": the deck's hover box goes as the menu opens")
		_ask_tip(h)
		check(not h.tip.visible, way + ": a late route hint stays hidden under the menu")
		_ask_detail(h)
		check(not h.dtip.visible, way + ": a late deck hover stays hidden under the menu")
		h.target_card.hover_tip.emit(DETAIL, Vector2(root.size) * 0.5)
		check(not h.dtip.visible, way + ": a late target card hover stays hidden under the menu")
		# What battle.gd and the pause menu each do when UI scale changes in Settings.
		var before := h.k
		UiScale.set_player(1.3)
		h._rebuild()
		if pause != null:
			pause.rebuild("ui_scale")
		await _frames(3)
		check(h.k > before and h._menu_up(), way + ": the HUD took the new UI scale with the menu still open")
		check(not h.tip.visible and not h.dtip.visible, way + ": a new UI scale brings neither box back")
		_ask_tip(h)
		_ask_detail(h)
		await _frames()
		check(not h.tip.visible and not h.dtip.visible, way + ": late words stay hidden at the new UI scale")
		if pause != null:
			pause.close()   # Resume
		else:
			h.hide_menu()
		await _frames()
		check(not h._menu_up() and not h.tip.visible and not h.dtip.visible, way + ": Resume leaves no stale box on the board")
		_ask_tip(h)
		check(h.tip.visible and h.tip_text.get_parsed_text() == HINT, way + ": after Resume the pointer's next move shows the hint again")
		_ask_detail(h)
		check(h.dtip.visible, way + ": after Resume a deck button shows its words again")
		main.queue_free()
		h.queue_free()
		await _frames()
	finished += 1


# ---------------------------------------------------------------- 2. Hide Fleet

func _check_fold() -> void:
	for folded: bool in [true, false]:
		var h := await _hud(Vector2i(1920, 1080), 1.0)
		var what := "Hide Fleet" if folded else "an open rail"
		if folded:
			var button: Array = h.ledger.hits.filter(func(hit: Dictionary) -> bool: return str(hit.act) == "fleet_collapse")
			check(button.size() == 1, "the rail has one Hide Fleet button")
			var press := InputEventMouseButton.new()
			press.button_index = MOUSE_BUTTON_LEFT
			press.pressed = true
			press.position = Rect2(button[0].r).get_center()
			h.ledger._gui_input(press)
		_rail_is(h, folded, what + " at the start")
		var old: Control = h.ledger
		UiScale.set_player(1.3)
		h._rebuild()
		check(h.ledger != old, what + ": a new UI scale built the deck again")
		_rail_is(h, folded, what + " after a new UI scale")
		# A window change comes through the HUD's own frame clock, a moment after the size settles.
		old = h.ledger
		root.size = Vector2i(2560, 1440)
		var until := Time.get_ticks_msec() + 5000
		while h.ledger == old and Time.get_ticks_msec() < until:
			await process_frame
		check(h.ledger != old, what + ": a new window size built the deck again")
		_rail_is(h, folded, what + " after a new window size")
		h.queue_free()
		await _frames()
	finished += 1


func _rail_is(h: HUD, folded: bool, what: String) -> void:
	var L = h.ledger
	L.ensure_layout()
	var strip: bool = L.fleet_pips.size() == SHIPS and L.rail_r.size.y <= 50.0 * h.k
	check(L.fleet_collapsed == folded and strip == folded, "%s: the rail is %s (%s, %d pips)" % [what, "one folded row" if folded else "open", L.rail_r, L.fleet_pips.size()])


# ---------------------------------------------------------------- 3. the Terrain key

func _check_key() -> void:
	var beside := 0
	for size: Vector2i in WINDOWS:
		var h := await _hud(size, 1.3)
		var L = h.ledger
		var screen := Rect2(Vector2.ZERO, Vector2(size))
		h.set_legend("Relay", "Hold it to win.", TERRAIN)
		for left: Rect2 in [L.turn_r, L.rail_r]:   # each on its own: a small card asked onto it goes elsewhere
			var small_card := Vector2(60, 40)
			var seat: Vector2 = h._clear_of_deck(left.get_center() - small_card * 0.5, small_card, Rect2())
			check(screen.encloses(Rect2(seat, small_card)) and not left.intersects(Rect2(seat, small_card)), "%s: a card asked onto %s goes elsewhere (%s)" % [size, left, seat])
		for guns: int in [0, 5]:
			_feed(h, guns)
			for small: bool in [false, true]:
				h.set_deck_collapsed(small)
				for open: bool in [false, true]:
					h.legend_open = open
					h._draw_legend()
					await _frames()
					var key: Rect2 = h.legend.get_global_rect()
					var at := "%dx%d, %d guns, %s deck, %s key %s" % [size.x, size.y, guns, "icon" if small else "full", "open" if open else "short", key]
					check(L.fleet_fit.total == SHIPS and L.rail_r.has_area() and L.turn_r.has_area() and h.legend.visible, at + ": the round, the fleet and the key are up")
					check(not key.intersects(L.turn_r), "%s: clear of the round block %s" % [at, L.turn_r])
					check(not key.intersects(L.rail_r), "%s: clear of the fleet rail %s" % [at, L.rail_r])
					check(screen.encloses(key), at + ": whole on screen")
					var deck: Array = [L.weapons_r, L.orders_r, L.log_r].filter(func(r: Rect2) -> bool: return r.has_area())
					check(not key.intersects(L.orders_r), "%s: clear of the Orders deck %s" % [at, L.orders_r])
					if size in NO_ROOM and guns == 5 and open and not small:
						check(not HUD.clear_tip_position(key.position, key.size, screen, deck + [L.turn_r, L.rail_r, L.foe_r, L.menu_r], 0.0).is_finite(),
							at + ": this window has no clear spot, so the key may rest on the guns")
					else:
						check(not deck.any(func(r: Rect2) -> bool: return r.intersects(key)), "%s: clear of the deck %s" % [at, deck])
						beside += int(deck.any(func(r: Rect2) -> bool: return key.end.x <= r.position.x and key.end.y > r.position.y))
					h.show_tipcard("move", "Moving and facing", TIP)
					await _frames()
					var card: Rect2 = h.tipcard.get_global_rect()
					check(screen.encloses(card) and not card.intersects(L.orders_r), "%s: a tip card %s is on screen and off the Orders deck %s" % [at, card, L.orders_r])
					if size.x * 9 >= size.y * 16:
						var others: Array = deck + [L.turn_r, L.rail_r, h.legend.get_global_rect()]
						check(not others.any(func(r: Rect2) -> bool: return r.intersects(card)), "%s: a tip card %s is clear of the key and every panel %s" % [at, card, others])
					h.hide_tipcard()
		h.queue_free()
		await _frames()
	check(beside >= 8, "the key had to stand beside the deck in some windows, so that seat was tested (%d)" % beside)
	finished += 1
