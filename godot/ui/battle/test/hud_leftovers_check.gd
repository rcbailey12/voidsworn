extends SceneTree
## Issue 4741: three things the battle HUD left behind, driven through the real HUD.
##   1. A menu over the battle hides both hover boxes at once: the HUD's own menu (show_menu) and the game's pause menu
##      (hold_menu). A late answer or a new UI scale while it is open brings neither back. After Resume nothing stale
##      returns, and the next question shows its box again.
##   2. Hide Fleet is the player's choice, so a new UI scale or window size keeps the rail folded, or open.
##   3. The Terrain key and a teaching tip card cover no panel, and not each other, wherever the screen has a clear spot for
##      them: 1280x720 to 3840x2160 at 1.3 UI scale with eight ships. A key too tall for any clear spot is cut short and its
##      rows scroll. Where that is too short to read it may rest on the Log, and on the guns only where nothing else is left.
##      A tip card with no clear spot rests on the Log, then on the round or the fleet, and never on Hide Fleet's button or the
##      open key. The key still stands beside the deck where it fits.
##   4. The layouts that broke that rule in review, with the game's own words, and the same with an enemy card pinned.
##   5. The seven row key of a real Breakthrough battle at 1280x1024 and 1.3: Hide Fleet and Show Fleet take their clicks with
##      the key open, and with a tip card up as well. The rows scroll to the last, and the key is whole again as soon as there
##      is room. At 1.4 it still keeps off the fleet.
## Run: godot --headless --path godot --script res://ui/battle/test/hud_leftovers_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const HUD := preload("res://ui/battle/hud.gd")
const Deck := preload("res://ui/battle/test/deck_fleet_check.gd")
const PauseMenu := preload("res://ui/pause_menu.gd")
const UiScale := preload("res://ui/ui_scale.gd")

const HINT := "No route within the movement left, including turns and terrain costs."
const DETAIL := "Brace (B)\nHalves the next hit."
const MOVE_TIP := "Click a blue hex to plan your move, Q or E to turn, and Enter or Space to confirm. Moving 3 or more hexes makes you harder to hit"
const TIP := MOVE_TIP + "."
const SHIPS := 8
const SECTIONS := 5
const WINDOWS: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(1280, 800), Vector2i(1280, 960), Vector2i(1280, 1024), Vector2i(1366, 768),
	Vector2i(1440, 900), Vector2i(1600, 900), Vector2i(1600, 1200), Vector2i(1920, 1080), Vector2i(1920, 1200), Vector2i(2560, 1080),
	Vector2i(2560, 1440), Vector2i(3440, 1440), Vector2i(3840, 2160)]
const TERRAIN := [["Relay (gold hex)", "#ffc759", "Hold it at the end of a round to score."],
	["Ion storm", "#2e8ff5", "Ships inside lose 2 shield at the start of their turn, and shots through it lose 20 Aim."],
	["Debris", "#dbc48f", "Ships inside are harder to hit, and moving through it costs 1 more."],
	["Asteroids, Wreck", "#f28f3d", "Blocks movement and fire."], ["Moonlet (solid)", "#f28f3d", "Blocks movement and fire."]]
# The words the game itself puts on the key and the first tip card (tables.json and battle.gd).
const AIM := "Break their fleet by cutting enemy strength to 35% CP or less."
const NEBULA := ["Nebula", "#b07cff", "Ships inside are 15 points harder to hit."]
const STORM := ["Ion storm", "#2e8ff5", "Ships inside lose 10 shield each turn and aim 10 points worse."]
const DEBRIS := ["Debris", "#d4bf86", "Ships inside are 10 points harder to hit."]
const ASTEROIDS := ["Asteroids", "#f28f3d", "Ships can cross for 1 extra movement point. Blocks line of fire."]
# map_trial_cases.json.gz case 126 (Breakthrough, seed 1006), as battle.gd words it.
const BREAK_AIM := "Get ships off the east edge (a ship that ends its move on a green hex jumps clear), or break their fleet (35% CP or less). Their fleet blocks the way ahead and more close in from behind."
const SOLID := "Blocks movement and line of fire."
const BREAK_ROWS := [["Exit", "#7dff9b", "A ship that ends its move here jumps clear of the battle."], ["Nebula", "#ed8ca6", "Ships inside are 15 points harder to hit."],
	["Moonlet (solid)", "#f28f3d", SOLID], ["Comet nucleus", "#f28f3d", SOLID], ["Solid asteroid mass", "#f28f3d", SOLID], ["Derelict capital", "#f28f3d", SOLID],
	["Planet", "#f28f3d", SOLID]]
const FULL_TIP := MOVE_TIP + ", and Brace trades firing for less hull damage."
const FOE := {"id": "e0", "name": "Hollow Verse", "side": "enemy", "cls": "Cruiser", "code": "C14s_23", "hp": 40.0, "maxHp": 56.0, "sh": [10, 12, 14, 9],
	"shp": 45.0, "shMax": 80.0, "arm": 20, "ev": 10, "sections": [], "called": {}, "weapon_odds": [], "hit": 54}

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
	await _check_tight()
	await _check_long_key()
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
		"danger": 1, "flags": "", "weapons": Deck.with_specs(range(guns).map(func(i: int) -> Dictionary: return {"i": i, "name": "Sear lance %d" % i, "arc": "F",
			"hit": -1, "kind": "lance", "range": 5, "distance": 4, "why": "fired", "ready": false, "dmg": 0, "cost": "CD 2", "desc": "x"})),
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

# Issue 4830: Hide Fleet belongs to the old deck, which stays until D6. A new HUD starts on the live one.
func _old_deck(h: HUD) -> void:
	h.ledger.range_deck = false
	h.ledger.mark()
	h.ledger.ensure_layout()


func _check_fold() -> void:
	for folded: bool in [true, false]:
		var h := await _hud(Vector2i(1920, 1080), 1.0)
		var strip: Rect2 = h.ledger.rail_r
		h.ledger.fleet_collapsed = true   # a fold saved with the old deck
		h.ledger.mark()
		h.ledger.ensure_layout()
		check(h.ledger.rail_r == strip and strip.has_area() and not h.ledger.hits.any(func(hit: Dictionary) -> bool: return str(hit.act) == "fleet_collapse"),
			"the live strip has no fold, and a saved one changes nothing (%s)" % h.ledger.rail_r)
		h.ledger.fleet_collapsed = false
		_old_deck(h)
		var what := "Hide Fleet" if folded else "an open rail"
		if folded:
			var button: Array = h.ledger.hits.filter(func(hit: Dictionary) -> bool: return str(hit.act) == "fleet_collapse")
			check(button.size() == 1, "the rail has one Hide Fleet button")
			if button.is_empty():
				return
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
		_old_deck(h)
		_rail_is(h, folded, what + " after a new UI scale")
		# A window change comes through the HUD's own frame clock, a moment after the size settles.
		old = h.ledger
		root.size = Vector2i(2560, 1440)
		var until := Time.get_ticks_msec() + 5000
		while h.ledger == old and Time.get_ticks_msec() < until:
			await process_frame
		check(h.ledger != old, what + ": a new window size built the deck again")
		_old_deck(h)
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
	for case: Array in WINDOWS.map(func(size: Vector2i) -> Array: return [size, true]) + WINDOWS.map(func(size: Vector2i) -> Array: return [size, false]):
		var size: Vector2i = case[0]
		var h := await _hud(size, 1.3)
		if not case[1]:
			_old_deck(h)
		var L = h.ledger
		var screen := Rect2(Vector2.ZERO, Vector2(size))
		h.set_legend("Relay", "Hold it to win.", TERRAIN)
		for left: Rect2 in [L.turn_r, L.rail_r]:   # each on its own: a small card asked onto it goes elsewhere
			var small_card := Vector2(60, 40)
			var seat: Vector2 = h._clear_of_deck(left.get_center() - small_card * 0.5, small_card, Rect2())
			check(screen.encloses(Rect2(seat, small_card)) and not left.intersects(Rect2(seat, small_card)), "%s: a card asked onto %s goes elsewhere (%s)" % [size, left, seat])
		for guns: int in [0, 2, 5]:
			_feed(h, guns)
			for small: bool in [false, true] if not case[1] else [false]:
				h.set_deck_collapsed(small)
				for open: bool in [false, true]:
					h.legend_open = open
					h._draw_legend()
					await _frames()
					var key: Rect2 = h.legend.get_global_rect()
					var at := "%dx%d, %d guns, %s deck, %s key %s" % [size.x, size.y, guns, "live" if case[1] else ("icon" if small else "full"), "open" if open else "short", key]
					check(L.fleet_fit.total == SHIPS and L.rail_r.has_area() and L.turn_r.has_area() and h.legend.visible, at + ": the round, the fleet and the key are up")
					_keeps_clear(h, key, Rect2(), ["log"], at)
					_key_reads(h, at)
					if not case[1] and [L.weapons_r, L.orders_r, L.log_r].any(func(r: Rect2) -> bool: return r.has_area() and key.end.x <= r.position.x and key.end.y > r.position.y):
						beside += 1
					h.show_tipcard("move", "Moving and facing", TIP)
					await _frames()
					var card: Rect2 = h.tipcard.get_global_rect()
					if case[1]:   # the live deck's key may go round the card
						key = h.legend.get_global_rect()
						_keeps_clear(h, key, card, ["log"], "%s, then %s beside the tip card %s" % [at, key, card])
						_key_reads(h, at + ", beside the tip card", card)
					_keeps_clear(h, card, key, ["log"] if case[1] else ["log", "round", "fleet"], "%s, tip card %s" % [at, card])
					_tip_gives_way(h, card, key, "%s, tip card %s" % [at, card])
					if open and not case[1]:
						L.fleet_collapsed = true
						L.mark()
						await _frames()
						key = h.legend.get_global_rect()
						card = h.tipcard.get_global_rect()
						_keeps_clear(h, key, Rect2(), ["log"], at + ", fleet folded")
						_keeps_clear(h, card, key, ["log", "ship", "enemy"], "%s, fleet folded, tip card %s" % [at, card])
						_tip_gives_way(h, card, key, "%s, fleet folded, tip card %s" % [at, card])
						L.fleet_collapsed = false
						L.mark()
					h.hide_tipcard()
		h.queue_free()
		await _frames()
	check(beside >= 8, "the key had to stand beside the deck in some windows, so that seat was tested (%d)" % beside)
	finished += 1


# Every panel on show, by name.
func _panels(h: HUD, also: Rect2) -> Dictionary:
	var L = h.ledger
	var all := {"round": L.turn_r, "fleet": L.rail_r, "guns": L.weapons_r, "orders": L.orders_r, "log": L.log_r, "enemy": L.foe_r, "menu": L.menu_r,
		"ship": L.ship_r if not L.range_deck else Rect2(), "right rail": L.end_r, "target": h.target_card.pinned_rect(), "key": also, "fleet button": _fleet_button(h)}
	for what: String in all.keys():
		if not (all[what] as Rect2).has_area():
			all.erase(what)
	return all


# Tries the part on every fourth row of the screen, past one panel after another, so the answer owes nothing to the HUD's search.
func _has_clear_spot(h: HUD, size: Vector2, also: Rect2, but: Array = []) -> bool:
	var by_name := _panels(h, also)
	var panels := by_name.keys().filter(func(what: String) -> bool: return not what in but).map(func(what: String) -> Rect2: return by_name[what])
	for y in range(0, root.size.y - int(size.y) + 1, 4):
		var part := Rect2(Vector2(0, y), size)
		while part.end.x <= root.size.x:
			var hit := panels.filter(func(r: Rect2) -> bool: return r.intersects(part))
			if hit.is_empty():
				return true
			part.position.x = (hit[0] as Rect2).end.x
	return false


func _keeps_clear(h: HUD, part: Rect2, also: Rect2, may_cover: Array, what: String) -> void:
	check(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(part), what + ": whole on screen")
	var panels := _panels(h, also)
	var under := panels.keys().filter(func(panel: String) -> bool: return (panels[panel] as Rect2).intersects(part))
	check(under.all(func(panel: String) -> bool: return panel in may_cover), "%s: covers %s, and only %s may be covered" % [what, under, may_cover])
	if not under.is_empty():
		check(not _has_clear_spot(h, part.size, also), "%s: covers %s with a clear spot on the screen" % [what, under])


# A tip card gives panels up in this order, and only when no spot clear of the rest is left.
func _tip_gives_way(h: HUD, card: Rect2, key: Rect2, what: String) -> void:
	var panels := _panels(h, key)
	var under := panels.keys().filter(func(panel: String) -> bool: return (panels[panel] as Rect2).intersects(card))
	var given: Array = []
	for step: Array in [[], ["log"], ["round", "fleet"], ["ship", "enemy"], ["guns", "menu", "target"]]:
		given = given + step
		if under.any(func(panel: String) -> bool: return not panel in given):
			check(not _has_clear_spot(h, card.size, key, given), "%s: covers %s with a spot that covers no more than %s" % [what, under, given])


# The key is whole, or cut to scroll only where no clear spot could hold it whole. It rests on the Log only where no clear spot
# is tall enough to read it in, and on the guns only where the Log's room is too short to scroll in as well.
func _key_reads(h: HUD, what: String, card := Rect2()) -> void:
	var key: Rect2 = h.legend.get_global_rect()
	var scroll: ScrollContainer = h.legend.get_child(0)
	var frame: Vector2 = h.legend.get_theme_stylebox("panel").get_minimum_size()
	var rows: Vector2 = (scroll.get_child(0) as Control).get_combined_minimum_size()
	var whole := Vector2(rows.x + frame.x, minf(rows.y + frame.y, floorf(root.size.y * HUD.LEGEND_MAX_SHARE)))
	var read := Vector2(key.size.x, minf(HUD.LEGEND_READ * h.k, whole.y))
	var least := Vector2(key.size.x, minf(HUD.LEGEND_MIN * h.k, whole.y))
	var air := Vector2.ONE * 20.0 * h.k
	check((scroll.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_AUTO) == (rows.y > scroll.size.y + 0.5), what + ": the rows scroll when they are cut, and only then")
	if key.size.y < whole.y - 1.0:
		check(not _has_clear_spot(h, whole, card), "%s: cut to %.0f px with a clear spot for all %.0f" % [what, key.size.y, whole.y])
		check(key.size.y >= least.y - 1.0, "%s: cut to %.0f px, under its least, %.0f" % [what, key.size.y, least.y])
	if h.ledger.log_r.intersects(key):
		check(not _has_clear_spot(h, read + air, card), what + ": on the Log with a clear spot tall enough to read it in")
	if h.ledger.weapons_r.intersects(key):
		check(not _has_clear_spot(h, least + air, card, ["log"]), what + ": on the guns with a spot off them tall enough to scroll in")


# ---------------------------------------------------------------- 4. the tight layouts from review

func _check_tight() -> void:
	# The key takes the clear spot and leaves the Log and the first gun in the open. The tip card then has none, and stays off the key.
	await _tight(Vector2i(1280, 1024), 1.3, 5, [DEBRIS, ASTEROIDS], false, [], ["round", "fleet"])
	# The tip card takes the clear spot under the open key. The Log step in _layout once left it on the key here.
	var seats := await _tight(Vector2i(1920, 1200), 1.3, 2, [STORM, DEBRIS, ASTEROIDS], false, [], [])
	check(not seats[0].intersects(seats[1].grow(8.0)), "with room for it, there is air between the open key and the tip card (%s)" % [seats])
	# A pinned enemy card is a panel like any other.
	await _tight(Vector2i(1440, 900), 1.3, 5, [NEBULA, STORM, DEBRIS, ASTEROIDS], true, [], [])
	# Too little room for any of it: Fire, End ship, the round and the fleet stay in the open even so, and the tip card stays off the key.
	await _tight(Vector2i(1024, 768), 1.4, 2, [NEBULA] + TERRAIN, true, ["guns", "log", "target"], ["round", "fleet", "target"])
	# The Log step in _layout once put this tip card back on the open key. It leaves the guns and Hide Fleet's button in the open.
	await _tight(Vector2i(1280, 800), 1.4, 2, BREAK_ROWS, false, ["log"], ["log", "enemy"])
	# Issue 4830: the same windows over the live deck. The key and the tip card may rest on the Log there, and never on the fleet,
	# the guns, the orders or the right rail. The tip card crosses a pinned card before any of them, as it may beside the old deck.
	for case: Array in [[Vector2i(1280, 1024), 1.3, 5, [DEBRIS, ASTEROIDS], false], [Vector2i(1920, 1200), 1.3, 2, [STORM, DEBRIS, ASTEROIDS], false],
			[Vector2i(1440, 900), 1.3, 5, [NEBULA, STORM, DEBRIS, ASTEROIDS], true], [Vector2i(1024, 768), 1.4, 2, [NEBULA] + TERRAIN, true],
			[Vector2i(1280, 800), 1.4, 2, BREAK_ROWS, false]]:
		await _tight(case[0], case[1], case[2], case[3], case[4], ["log"], ["log", "round", "enemy", "target"], true)
	finished += 1


# Seats the key and the tip card, then reads both where the whole layout pass left them, its Log step included.
func _tight(size: Vector2i, scale: float, guns: int, rows: Array, pinned: bool, key_may: Array, tip_may: Array, live := false) -> Array[Rect2]:
	var h := await _hud(size, scale)
	if not live:
		_old_deck(h)
	_feed(h, guns)
	h.set_deck_collapsed(false)
	if pinned:
		h.pin_target(FOE, Vector2(size) * 0.5, Rect2(Vector2(size) * 0.5, Vector2(140, 84) * h.k))
	h.legend_open = true
	h.set_legend("Engagement", AIM, rows)
	h.show_tipcard("move", "Moving and facing", FULL_TIP)
	await _frames(4)
	var key: Rect2 = h.legend.get_global_rect()
	var card: Rect2 = h.tipcard.get_global_rect()
	var at := "%dx%d at %.1f, %d guns, %d rows%s" % [size.x, size.y, scale, guns, rows.size(), ", enemy card pinned" if pinned else ""] + (", live deck" if live else "")
	check(h.legend.visible and h.tipcard.visible and h.target_card.pinned_rect().has_area() == pinned, at + ": the key, the tip card and the pin are as asked")
	_keeps_clear(h, key, Rect2(), key_may, "%s, key %s" % [at, key])
	_key_reads(h, at)
	_keeps_clear(h, card, key, tip_may, "%s, tip card %s" % [at, card])
	_tip_gives_way(h, card, key, "%s, tip card %s" % [at, card])
	await _frames(1)
	check(h.legend.get_global_rect() == key and h.tipcard.get_global_rect() == card, at + ": both stay where they were a frame later")
	h.queue_free()
	await _frames()
	return [key, card]


# ---------------------------------------------------------------- 5. the seven row key

# A real click, through the window, so whatever is on top takes it.
func _click(at: Vector2, button := MOUSE_BUTTON_LEFT) -> void:
	for pressed: bool in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = button
		e.position = at
		e.global_position = at
		e.pressed = pressed
		root.push_input(e)
	await _frames(3)


func _fleet_button(h: HUD) -> Rect2:
	for hit: Dictionary in h.ledger.hits:
		if str(hit.act) == "fleet_collapse":
			return hit.r
	return Rect2()


# That battle's own HUD: six ships, a carrier up with two guns, three wing orders, a Command and no plan, and a Log whose last
# line wraps. PANELS holds where the real battle seats each panel, so a fixture that drifts from it fails by name.
const PANELS := {"round": Rect2(17, 17, 340, 242), "fleet": Rect2(17, 269, 340, 499), "guns": Rect2(680, 413, 583, 114), "orders": Rect2(680, 527, 583, 480),
	"log": Rect2(671, 222, 592, 179), "enemy": Rect2(934, 87, 329, 98), "menu": Rect2(1164, 17, 99, 60), "ship": Rect2(17, 793, 528, 214)}


func _feed_breakthrough(h: HUD, guns := 2) -> void:
	_feed(h, guns)
	h.set_info({"foe_name": "Meridian Directorate", "foe_ships": 6, "heat": -1, "heat_tip": "", "strength": {"breaks": 5, "now": 16, "start": 16}})
	h.set_command("Fire for effect", true, true, false, "Every ship fires a free extra volley.", false)
	h.set_roster((h._last["set_roster"][0] as Array).slice(0, 6))
	h.set_top(1, "Your turn (6 ready)", "Objective: get 3 ships off the east edge (0/3), or break their fleet", "End ship (Space or G)", true, false, false, "Win: x")
	var ship: Dictionary = (h._last["set_panel"][0] as Dictionary).duplicate(true)
	ship.orders = [{"text": "Brace (B)", "act": "brace", "on": true, "active": false}, {"text": "Ram (X)", "act": "ram", "on": false, "active": false},
		{"text": "Wings: strike", "act": "stance", "arg": "strike", "on": false, "active": true, "spares": 2},
		{"text": "Wings: screen", "act": "stance", "arg": "screen", "on": true, "active": false, "spares": 2},
		{"text": "Wings: hunt", "act": "stance", "arg": "hunt", "on": true, "active": false, "spares": 2},
		{"text": "Turn left (Q)", "act": "rotl", "on": true}, {"text": "Turn right (E)", "act": "rotr", "on": true}]
	h.set_panel(ship)
	var card: Dictionary = (h._last["set_card"][0] as Dictionary).duplicate(true)
	card.planned = false
	card.buttons = [{"text": "Brace (B)", "act": "brace", "on": true}, {"text": "Next ship (Tab)", "act": "next", "on": true, "big": true},
		{"text": "End ship (Space or G)", "act": "end", "on": true, "big": true, "primary": true}]
	h.set_card(card)
	for line: String in ["Vector cruiser's wings: Screen.", "Directorate picket intercepts with Picket lasers at Bomber wing (Pale Sentinel): all shots miss.",
			"Bomber wing (Pale Sentinel) fires Bomb payload at Cordon destroyer: 7 to shields, 9 hull."]:
		h.add_log(line, "s")
	h.set_legend("Breakthrough", BREAK_AIM, BREAK_ROWS)
	h.ledger.ensure_layout()


func _check_long_key() -> void:
	# A panel that ends above the bounds does not lend its foot to the clear column under it.
	var column: float = HUD.clear_height(40.0, Rect2(10, 10, 100, 100), [Rect2(0, -40, 60, 20)], 0.0)
	check(column == 100.0, "the clear column stays inside its bounds (%.0f of 100 px)" % column)
	var h := await _hud(Vector2i(1280, 1024), 1.3)
	_old_deck(h)   # PANELS and Hide Fleet are the old deck's
	_feed_breakthrough(h)
	await _frames(3)
	var panels := _panels(h, Rect2())
	for what: String in PANELS:
		check((panels.get(what, Rect2()) as Rect2).is_equal_approx(PANELS[what]), "the fixture seats its %s where the real battle does (%s, not %s)" % [what, panels.get(what), PANELS[what]])
	await _click(h.legend.get_global_rect().get_center())
	var key: Rect2 = h.legend.get_global_rect()
	var at := "Breakthrough at 1280x1024 and 1.3, key %s" % key
	check(h.legend_open, at + ": a click opens it")
	_keeps_clear(h, key, Rect2(), ["log"], at)
	_key_reads(h, at)
	# Cut, and still of use: the words and the first row show, the wheel moves the rows, and the last one can be reached.
	var scroll: ScrollContainer = h.legend.get_child(0)
	var rows: Control = scroll.get_child(0)
	check(rows.get_child_count() == BREAK_ROWS.size() + 1 and rows.size.y > scroll.size.y, at + ": its seven rows are more than it can show at once")
	check(key.size.y >= HUD.LEGEND_READ * h.k and scroll.get_global_rect().grow(1.0).encloses((rows.get_child(1) as Control).get_global_rect()), at + ": the first row shows before any scroll")
	await _click(key.get_center(), MOUSE_BUTTON_WHEEL_DOWN)
	check(scroll.scroll_vertical > 0 and h.legend_open, at + ": the wheel scrolls it and leaves it open")
	for _i in 40:
		await _click(key.get_center(), MOUSE_BUTTON_WHEEL_DOWN)
	check(scroll.get_global_rect().grow(1.0).encloses((rows.get_child(-1) as Control).get_global_rect()), at + ": the wheel reaches the last row")
	# A tip card beside it: clear of the key and the deck, and its own button takes a click.
	h.show_tipcard("move", "Moving and facing", FULL_TIP)
	await _frames(3)
	var card: Rect2 = h.tipcard.get_global_rect()
	_keeps_clear(h, card, h.legend.get_global_rect(), ["round", "fleet"], "%s, tip card %s" % [at, card])
	_tip_gives_way(h, card, h.legend.get_global_rect(), "%s, tip card %s" % [at, card])
	var acts: Array = []
	var listen := func(act: String, arg: Variant) -> void: acts.append([act, arg])
	h.action.connect(listen)
	# The clicks from review: with both up, one point folds the fleet and shows it again, and the tip card is still there.
	var button := _fleet_button(h).get_center()
	for folded: bool in [true, false, true, false]:
		await _click(button)
		var both := "%s, tip card up, %s Fleet clicked" % [at, "Hide" if folded else "Show"]
		check(h.ledger.fleet_collapsed == folded and h.legend_open, both + ": one click does it and leaves the key open")
		check(acts.is_empty() and h.tipcard != null and h.tipcard.visible, "%s: the tip card is still up (%s)" % [both, acts])
		check(_fleet_button(h).has_point(button), both + ": the button stands where it did")
		_keeps_clear(h, h.legend.get_global_rect(), Rect2(), ["log"], both + ", key")
		_keeps_clear(h, h.tipcard.get_global_rect(), h.legend.get_global_rect(), ["log"] if folded else ["round", "fleet"], both + ", tip card")
		_tip_gives_way(h, h.tipcard.get_global_rect(), h.legend.get_global_rect(), both)
	check(h.legend.get_global_rect() == key and h.tipcard.get_global_rect() == card, at + ": both are back in their seats")
	var got_it: Array = h.tipcard.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.text.to_lower() == "got it")
	check(got_it.size() == 1, at + ": the tip card has its button")
	if got_it.size() == 1:
		await _click((got_it[0] as Button).get_global_rect().get_center())
	check(acts == [["tip_ok", "move"]], "%s: a click on Got it reaches the tip card (%s)" % [at, acts])
	h.action.disconnect(listen)
	h.hide_tipcard()
	await _frames(3)
	# The click from review: one press folds the fleet, and the key stays open.
	check(h.legend.get_global_rect() == key, "%s: back in its seat with the tip card gone (%s)" % [at, h.legend.get_global_rect()])
	await _click(_fleet_button(h).get_center())
	check(h.ledger.fleet_collapsed and h.legend_open, at + ": one click on Hide Fleet folds the fleet and leaves the key open")
	# More room, so a taller key. Then fewer rows, and a bigger window: whole again each time.
	check(h.legend.size.y > key.size.y + 1.0, "%s: it grows into the room the folded fleet leaves (%.0f px)" % [at, h.legend.size.y])
	_key_reads(h, at + ", fleet folded")
	await _click(_fleet_button(h).get_center())
	check(not h.ledger.fleet_collapsed and h.legend.get_global_rect() == key, "%s: Show Fleet puts both back (%s)" % [at, h.legend.get_global_rect()])
	h.set_legend("Engagement", AIM, [DEBRIS])
	await _frames(3)
	_is_whole(h, at + ", then one row")
	h.set_legend("Breakthrough", BREAK_AIM, BREAK_ROWS)
	await _frames(3)
	check(h.legend.size.y < _rows_height(h) - 1.0, at + ": cut again with its seven rows back")
	UiScale.set_player(1.0)
	root.size = Vector2i(1920, 1080)
	h._rebuild()
	await _frames(3)
	_is_whole(h, "the same key at 1920x1080 and 1.0")
	var fresh := await _hud(Vector2i(1920, 1080), 1.0)
	_feed_breakthrough(fresh)
	fresh.legend_open = true
	fresh._draw_legend()
	await _frames(3)
	check(h.legend.get_global_rect() == fresh.legend.get_global_rect(), "the same key at 1920x1080 and 1.0 stands where a new one does (%s and %s)" % [h.legend.get_global_rect(), fresh.legend.get_global_rect()])
	h.queue_free()
	fresh.queue_free()
	await _frames()
	# One UI scale larger there is less room still. The Log goes first, then a full gun list, and never Menu or the fleet.
	for guns: int in [2, 5]:
		var tight := await _hud(Vector2i(1280, 1024), 1.4)
		_feed_breakthrough(tight, guns)
		tight.legend_open = true
		tight._draw_legend()
		await _frames(3)
		at = "Breakthrough at 1280x1024 and 1.4, %d guns, key %s" % [guns, tight.legend.get_global_rect()]
		_keeps_clear(tight, tight.legend.get_global_rect(), Rect2(), ["log"] if guns == 2 else ["guns", "log"], at)
		_key_reads(tight, at)
		# With a panel over the whole screen no seat is clear, so a part has to cover something. It still keeps off these three.
		var L = tight.ledger
		L.blockers.append(Rect2(Vector2.ZERO, Vector2(root.size)))
		for left: Rect2 in [L.turn_r, L.rail_r, L.orders_r]:
			var part := Vector2(60, 40)
			var seat := Rect2(tight._clear_of_deck(left.get_center() - part * 0.5, part, Rect2()), part)
			check(not [L.turn_r, L.rail_r, L.orders_r].any(func(r: Rect2) -> bool: return r.intersects(seat)), "%s: with no clear spot at all, a part asked onto %s goes elsewhere (%s)" % [at, left, seat])
		# A tip card as well: off Orders, the open key and Hide Fleet's button.
		var open_key: Rect2 = tight.legend.get_global_rect()
		var keep: Array = [L.orders_r, open_key, _fleet_button(tight)]
		for left: Rect2 in keep:
			var part := Vector2(60, 40)
			var seat := Rect2(tight._clear_of_deck(left.get_center() - part * 0.5, part, open_key), part)
			check(not keep.any(func(r: Rect2) -> bool: return r.intersects(seat)), "%s: with no clear spot at all, a tip card asked onto %s goes elsewhere (%s)" % [at, left, seat])
		# One as tall as the screen, with room for it over the fleet alone: it covers the button before the open key.
		var beside := Rect2(Vector2(L.rail_r.end.x, 0), Vector2(root.size) - Vector2(L.rail_r.end.x, 0))
		var tower := Vector2(200, root.size.y - 20)
		var on_fleet := Rect2(tight._clear_of_deck(beside.get_center(), tower, beside), tower)
		check(not on_fleet.intersects(beside) and Rect2(Vector2.ZERO, Vector2(root.size)).encloses(on_fleet), "%s: a tip card that fits over the fleet alone goes there (%s)" % [at, on_fleet])
		L.blockers.pop_back()
		tight.queue_free()
		await _frames()
	var m7: Array = [["Nebula", "#ed8ca6", "", {"kinds": ["neb"], "solid": false}], ["Debris", "#d4bf86", "", {"kinds": ["debris"], "solid": false}],
		["Ion storm", "#2e8ff5", "", {"kinds": ["storm"], "solid": false}], ["Asteroids, Wreck", "#f28f3d", "", {"kinds": ["rock", "hulk"], "solid": false, "cross_mode": "all_ordinary"}],
		["Wreck", "#f28f3d", "", {"kinds": ["hulk"], "solid": false, "cross_mode": "mixed"}], ["Moonlet (solid)", "#f28f3d", "", {"kinds": ["moon"], "solid": true}],
		["Derelict capital", "#f28f3d", "", {"kinds": ["hulk"], "solid": true}]]
	for cfg: Array in [[Vector2i(1280, 800), 1.4], [Vector2i(1280, 1024), 1.3]]:
		var sz: Vector2i = cfg[0]; var mh: HUD = await _hud(sz, float(cfg[1])); _old_deck(mh); _feed_breakthrough(mh)
		mh.legend_open = true; mh.set_legend("Breakthrough", BREAK_AIM, m7); mh.show_tipcard("move", "Moving and facing", FULL_TIP); await _frames(4)
		var mkey: Rect2 = mh.legend.get_global_rect(); var mtip: Rect2 = mh.tipcard.get_global_rect()
		var ms: ScrollContainer = mh.legend.get_child(0); var mv: Control = ms.get_child(0); var mt: String = "mapped 7-row %dx%d@%.1f" % [sz.x, sz.y, float(cfg[1])]
		check(mkey.size.y <= floorf(float(sz.y) * HUD.LEGEND_MAX_SHARE) + 1.0 and mv.get_combined_minimum_size().x <= ms.size.x + 1.0 and Rect2(Vector2.ZERO, Vector2(sz)).encloses(mkey) and not mkey.intersects(mtip), "%s: <=60%% height, no overflow, clear of tipcard (%s)" % [mt, str(mkey)])
		for _i in 60: await _click(mkey.get_center(), MOUSE_BUTTON_WHEEL_DOWN)
		check(ms.scroll_vertical > 0 and ms.get_global_rect().grow(1.0).encloses((mv.get_child(-1) as Control).get_global_rect()), "%s: wheel scroll reaches row 7" % mt)
		var fb: Vector2 = _fleet_button(mh).get_center()
		await _click(fb); check(mh.ledger.fleet_collapsed and mh.legend_open, "%s: fold fleet keeps key open" % mt)
		await _click(fb); check(not mh.ledger.fleet_collapsed and mh.legend.get_global_rect() == mkey and mh.tipcard.get_global_rect() == mtip, "%s: unfold restores key and tipcard rects" % mt)
		mh.pin_target(FOE, Vector2(sz) * 0.5, Rect2(Vector2(sz) * 0.5, Vector2(140, 84) * mh.k)); await _frames(4)
		var pkey: Rect2 = mh.legend.get_global_rect(); var pin_r: Rect2 = mh.target_card.pinned_rect()
		check(pin_r.has_area() and not pkey.intersects(pin_r) and not pkey.intersects(mh.tipcard.get_global_rect()) and pkey.size.y <= floorf(float(sz.y) * HUD.LEGEND_MAX_SHARE) + 1.0, "%s: clear of pinned target and tipcard (%s vs %s)" % [mt, str(pkey), str(pin_r)])
		mh.queue_free(); await _frames()
	finished += 1


# The key's height with every row in sight.
func _rows_height(h: HUD) -> float:
	return (h.legend.get_child(0).get_child(0) as Control).get_combined_minimum_size().y + h.legend.get_theme_stylebox("panel").get_minimum_size().y


func _is_whole(h: HUD, what: String) -> void:
	var scroll: ScrollContainer = h.legend.get_child(0)
	check(absf(h.legend.size.y - _rows_height(h)) <= 1.0 and scroll.vertical_scroll_mode == ScrollContainer.SCROLL_MODE_DISABLED, "%s: whole, with no scroll (%.0f of %.0f px)" % [what, h.legend.size.y, _rows_height(h)])
