extends SceneTree
## Issue 4799 (Pack 2 v2, slice E2): the boss warning pill, from the rules to the pixels.
##   WORDS   the six Commands, the three cannons, a Glasswright's BREAK RANGE and Seveth's Brace say the words written out below,
##           read off live battles. At every UI scale each word is whole, inside its own segment, 17 px or more and 4.5 to 1
##   SEATS   four windows, five UI scales, two corner heights, eight decks and every pill: it touches no panel, chip, banner, toast,
##           tip card, key, captain's banner or pinned card, and pushes no two of them together. The ship labels keep off it.
##           Taking it away puts all of them back
##   MOUSE   a click on the pill never reaches the board, and one beside it does. The hover says the whole effect and the timing,
##           off the pill and off the pinned card of the ship it is about
##   LAYERS  a cut-in, Cinematic view and a result put it away. A menu stands over it and hides its hover. All of them give it back
##   STATE   a new battle clears it, a new UI scale keeps it, it fades in once, and under Reduce Motion not at all
##   BATTLE  the real battle shows it with the warning's one sound, with no banner and no toast, never before the picture gets there,
##           and takes it away once the Command has struck
##   LOG     no engine or script errors
## Run: godot --headless --path godot --script res://ui/battle/test/threat_pill_check.gd
## Pictures, in a window: ... --script res://ui/battle/test/threat_pill_check.gd -- --proof C:/somewhere/E2_threat_pill.png
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const KIT := preload("res://tools/ci/fuzz_kit.gd")
const API := preload("res://rules/battle_api.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const Hud := preload("res://ui/battle/hud.gd")
const Deck := preload("res://ui/battle/test/deck_fleet_check.gd")
const Pill := preload("res://ui/battle/threat_pill.gd")
const Watch := preload("res://ui/battle/threat_watch.gd")
const Keel := preload("res://ui/battle/icons/keel_icons.gd")
const Comms := preload("res://ui/battle/comms_banner.gd")
const PauseMenu := preload("res://ui/pause_menu.gd")
const PlayLog := preload("res://scenes/battle/play_log.gd")
const Sfx := preload("res://audio/sfx.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Caches := preload("res://render/static_caches.gd")

const WINDOWS: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(1280, 1024), Vector2i(1920, 1080), Vector2i(2560, 1440)]
const SCALES: Array[float] = [0.9, 1.0, 1.1, 1.2, 1.3]
const BRACE_NEXT := "Brace the first ship you move next round. Later ships act after it fires."
const REPAIRS := "Every enemy ship repairs 35% of its hull."
const CANNON := "Before shields and armor. Ships next to the target take half."
# Case: boss's side, your admiral, the round it is read in (3 warns, 4 strikes, 0 is the cannon), then the six lines and the hover.
const CASES := {
	"volley": ["meridian", "vex", 3, "REGISTRY VOLLEY", "ALL SHIPS FIRE", "FIRES IN", "1 ROUND", "COUNTER", "BRACE -40%",
		"Every enemy ship fires a free extra volley at the best target in range, with +25% damage.\n" + BRACE_NEXT],
	"wrath": ["sunward", "vex", 3, "SUNWARD WRATH", "TORPEDOES RELOAD", "FIRES IN", "1 ROUND", "COUNTER", "BRACE -40%",
		"Torpedoes reload at once and every enemy ship deals +45% damage.\n" + BRACE_NEXT],
	"wrath, lone": ["sunward", "vex", 3, "SUNWARD WRATH", "WEAPONS +45%", "FIRES IN", "1 ROUND", "COUNTER", "BRACE -40%",
		"Torpedoes reload at once and every enemy ship deals +45% damage.\n" + BRACE_NEXT],
	"ram": ["hullbreakers", "vex", 3, "BURN AND RAM", "RAM AND CLOSE IN", "FIRES IN", "1 ROUND", "COUNTER", "FIRE NOW",
		"Every enemy ship gains +3 movement and +1 turn, and your fire loses 20 accuracy against them."],
	"ward": ["glasswrights", "vex", 3, "PRISM WARD", "SHIELDS REFILL", "FIRES IN", "1 ROUND", "COUNTER", "FIRE NOW",
		"All enemy shields refill and enemy ships take 50% less hull damage."],
	"archive": ["eclipse", "vex", 3, "RESTORE FROM THE ARCHIVE", "EVERY SHIP REPAIRS", "FIRES IN", "1 ROUND", "COUNTER", "FINISH HURT SHIPS", REPAIRS],
	"regrowth": ["chorus", "vex", 3, "BIO-FLEET REGROWTH", "EVERY SHIP REPAIRS", "FIRES IN", "1 ROUND", "COUNTER", "FINISH HURT SHIPS", REPAIRS],
	"volley now": ["meridian", "vex", 4, "REGISTRY VOLLEY", "ALL SHIPS FIRE", "FIRES", "THIS ROUND", "COUNTER", "BRACE -40%",
		"Every enemy ship fires a free extra volley at the best target in range, with +25% damage.\nBrace this ship now."],
	"volley, no brace": ["meridian", "aelith", 3, "REGISTRY VOLLEY", "ALL SHIPS FIRE", "FIRES IN", "1 ROUND", "COUNTER", "BREAK RANGE",
		"Every enemy ship fires a free extra volley at the best target in range, with +25% damage."],
	"volley, Seveth": ["meridian", "khepra", 3, "REGISTRY VOLLEY", "ALL SHIPS FIRE", "FIRES IN", "1 ROUND", "COUNTER", "BRACE -55%",
		"Every enemy ship fires a free extra volley at the best target in range, with +25% damage.\n" + BRACE_NEXT],
	"cannon, sunward": ["sunward", "vex", 0, "SPINAL CANNON", "38 DMG   3-9 HEXES FORWARD", "READY IN", "2 ROUNDS", "COUNTER", "FLANK REAR", CANNON],
	"cannon, meridian": ["meridian", "vex", 0, "SPINAL CANNON", "38 DMG   3-9 HEXES FORWARD", "READY IN", "1 ROUND", "COUNTER", "FLANK REAR", CANNON],
	"cannon, eclipse": ["eclipse", "vex", 0, "SPINAL CANNON", "38 DMG   3-9 HEXES FORWARD", "CAN FIRE", "ON ACTIVATION", "COUNTER", "FLANK REAR", CANNON]}
const FLEETS := {"sunward": ["penitent", "harrow"], "glasswrights": ["i_song", "i_blade"], "eclipse": ["d_harvester", "d_jackal"]}
const ESCORT := {"sunward": "harrow", "hullbreakers": "c_raider", "glasswrights": "i_blade", "eclipse": "d_jackal", "chorus": "b_spitter", "meridian": "h_interdictor"}
const BANNED := ["\u2013", "\u2014"]
const LONG_TOAST := "Reinforcements: Ashfall Breaker, Ashfall Cutter, Ashfall Hulk and two wings of strike craft join the enemy line next round."
const FOE := {"id": "e0", "name": "Hollow Verse", "side": "enemy", "cls": "Dreadnought", "code": "C14s_23", "hp": 40.0, "maxHp": 56.0, "sh": [10, 12, 14, 9],
	"shp": 45.0, "shMax": 80.0, "arm": 20, "ev": 10, "sections": [], "called": {}, "weapon_odds": [], "hit": 54}
const AIM := "Destroy the enemy command ship. You cannot retreat."
const KEY := [["Nebula", "#b07cff", "Ships inside are 15 points harder to hit."], ["Debris", "#d4bf86", "Ships inside are 10 points harder to hit."],
	["Asteroids", "#f28f3d", "Ships can cross for 1 extra movement point. Blocks line of fire."]]
const SECTIONS := 7


class ErrorSink extends Logger:
	var errors: Array[String] = []

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, _error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		errors.append("%s:%d %s: %s (%s)" % [file, line, function, rationale, code])   # warnings too: an unknown icon is only one


# The board: it hears each click the HUD lets through.
class Behind extends Node:
	var clicks := 0

	func _unhandled_input(e: InputEvent) -> void:
		clicks += int(e is InputEventMouseButton and e.pressed)


# What the pause menu reads from main.gd.
class StandInMain extends Node:
	var settings := {"reduce_motion": true}
	var playtest_notes = null
	func _note_up() -> bool: return false


class Heard extends Sfx:
	var asked: Array = []
	var hud

	func play(cue: String, _o := {}) -> void:
		if cue == "ui_alert":
			asked.append(hud.watch_rect().has_area() and hud.threat_pill.info["kind"] == &"command")   # was the pill up by then


class Stand extends Battle.ShipView:
	func set_selected(_on: bool, _col := Color.WHITE) -> void: pass
	func set_targeted(_on: bool, _col := Color.WHITE) -> void: pass
	func is_targeted() -> bool: return true


# The real battle, rules, HUD and refresh. Only the ship models are stand-ins (deck_feed_check.gd does the same).
class Bare extends Battle:
	func _ready() -> void: set_process(false)
	func _overlay() -> void: pass
	func _clear_overlay() -> void: pass
	func _frame_planning() -> void: pass

	func _sync(view: Dictionary) -> void:
		V = view
		_v_rev += 1
		_index_view()
		for u in V["units"]:
			if not views.has(u["id"]):
				var stand := Stand.new()
				stand.process_mode = Node.PROCESS_MODE_DISABLED
				views[u["id"]] = stand
				add_child(stand)


var K := KIT.new("threat_pill", "res://ui/battle/test/threat_pill_check.gd")
var infos := {}   # case: what read() said
var sink := ErrorSink.new()
var failures := 0
var faults: Array[String] = []
var sections := 0
var item_ms := Time.get_ticks_msec()


func _init() -> void:
	GUARD.arm(self, "threat_pill_check")
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if not ok:
		faults.append(what)


func _item(id: String, what: String) -> void:
	sections += 1
	if faults.is_empty():
		print("PASS %s: %s [%.1f s]" % [id, what, (Time.get_ticks_msec() - item_ms) / 1000.0])
	else:
		failures += 1
		print("FAIL %s: %s (%d faults; first: %s)" % [id, what, faults.size(), "; ".join(faults.slice(0, 4))])
	faults.clear()
	item_ms = Time.get_ticks_msec()


func _run() -> void:
	OS.add_logger(sink)
	root.content_scale_size = Vector2i.ZERO
	_check(K.load_rules() == "", "the rules load")
	for id: String in CASES:
		infos[id] = _read(id)
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--proof":
		await _proof(args[1])
		quit(1 if failures else 0)
		return
	_words()
	await _seats()
	await _mouse()
	await _layers()
	await _state()
	await _battle()
	Caches.clear_all()
	_check(sink.errors.is_empty() and K._faults.take() == "", "%s" % [sink.errors.slice(0, 3)])
	_item("LOG", "no engine or script errors")
	if sections != SECTIONS:
		failures += 1
		print("FAIL: %d of %d sections ran" % [sections, SECTIONS])
	OS.remove_logger(sink)
	K.close()
	print("threat pill check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures else 0)


# ---------------------------------------------------------------- what the rules say

func _boss_spec(fac: String, admiral: String) -> Dictionary:
	var R = K.R
	var boss: String = R.HULLS.keys().filter(func(id): return R.HULLS[id].get("fac") == fac and R.jt(R.HULLS[id].get("boss")))[0]
	return {"seed": 4799, "kind": "boss", "fac": fac, "enemies": [boss, ESCORT[fac]], "admiral": admiral, "fleet": FLEETS[R.ADMIRALS[admiral]["fac"]]}


# The boss gives its warning through the rules' own clock, as in round 3 of a real fight.
static func _warn(R) -> void:
	R.B["cmdENext"] = null
	R.B["cmdEUsed"] = false
	R.B["round"] = 3
	R.bossCmdTick()


func _read(id: String) -> Dictionary:
	var row: Array = CASES[id]
	var spec: Dictionary = _boss_spec(str(row[0]), str(row[1]))
	if id == "wrath, lone":
		spec["enemies"] = [(spec["enemies"] as Array)[0]]
	K.deal(spec)
	if row[2] == 0:   # no Command to announce, so the cannon is the threat. Its three clocks: two rounds, one, and loaded
		K.R.B["cmdENext"] = null
		K.boss()["abCd"] = int(row[6].get_slice(" ", 0)) if row[5] == "READY IN" else 0
	else:
		_warn(K.R)
		K.R.B["round"] = row[2]
	return Watch.read(K.R, "", true)


func _hover(id: String) -> String:
	var row: Array = CASES[id]
	return row[9] + ("\nSpinal cannon   %s\n3-9 hexes forward" % ("NO TARGET YET" if row[0] == "sunward" else "CAN FIRE ON ACTIVATION") if row[2] and row[0] in ["sunward", "meridian", "eclipse"] else "")


# ---------------------------------------------------------------- WORDS

func _luminance(c: Color) -> float:
	var part := func(v: float) -> float: return v / 12.92 if v <= 0.03928 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * part.call(c.r) + 0.7152 * part.call(c.g) + 0.0722 * part.call(c.b)


func _contrast(a: Color, b: Color) -> float:
	return (maxf(_luminance(a), _luminance(b)) + 0.05) / (minf(_luminance(a), _luminance(b)) + 0.05)


func _corners(r: Rect2) -> Array:
	return [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]


func _words() -> void:
	_check(Pill.layout({}, 1.0).is_empty(), "no threat, no pill")
	var scales := {}
	for size in WINDOWS:
		for sc in SCALES:
			UiScale.set_player(sc)
			scales[UiScale.k_for(Vector2(size))] = true
	for id: String in CASES:
		var row: Array = CASES[id]
		var info: Dictionary = infos[id]
		for k: float in scales:
			var free := Pill.layout(info, k)
			for room: float in [INF, free["size"].x - 1.0, 480.0 * k]:
				var at := "%s, k %.3f, room %.0f" % [id, k, room]
				var spec := Pill.layout(info, k, room)
				_check(spec == Pill.layout(info, k, room), "%s: the same answer twice" % at)
				var ids := [&"threat", &"when", &"counter"]
				if info.has("cannon"):
					ids.append(&"cannon")
					var extra: Dictionary = spec.segments.back()
					_segment(extra, ["", ""], k, at)
					_check(extra.lines[0].text == "SPINAL CANNON" and extra.lines[1].text == ("NO TARGET YET" if row[0] == "sunward" else "CAN FIRE ON ACTIVATION"), at + ": separate cannon")
				_check(spec["size"].y == roundf(56.0 * k) and spec["segments"].map(func(s): return s["id"]) == ids, "%s: all threats in one line" % at)
				var said := []
				for i in 3:
					_segment(spec["segments"][i], [["#ff5530", "#170805"], ["", ""], ["#59d6a8", "#07120e"]][i], k, at)
					said += spec["segments"][i]["lines"].map(func(l): return l["text"])
				_check(said == row.slice(3, 9), "%s says %s" % [at, said])
				if room < free["size"].x and room != INF:
					_check(spec["size"].x < free["size"].x, "%s: a tight line draws the words smaller" % at)
				var icons: Array = spec["segments"].map(func(s): return s["icons"].map(func(i): return i["id"]))
				var want := [["crown", info.icon], [], [info.counter_icon]]
				if info.has("cannon"): want.append(["nova"])
				_check(icons == want or (info.has("cannon") and room < free.size.x and icons == [[], [], [], []]), "%s: glyphs or compact pair (%s)" % [at, icons])
				if id == "wrath, lone":
					if room == INF:
						_check(icons == [["crown", "focus"], [], ["brace"], ["nova"]], "%s: lone wrath wide icons (%s)" % [at, icons])
					elif is_equal_approx(room, 480.0 * k):
						_check(icons == [[], [], [], []], "%s: lone wrath compact icons (%s)" % [at, icons])
		var pill := Pill.new()
		pill.info = info
		_check(pill.words() == _hover(id), "%s: the hover says '%s'" % [id, pill.words()])
		for dash: String in BANNED:
			_check(not (str(info) + pill.words()).contains(dash), "%s: no long dash" % id)
		pill.free()
	var escorted: Dictionary = infos["wrath"]
	var lone: Dictionary = infos["wrath, lone"]
	_check(str(escorted.get("icon", "")) == "torpedo" and str(escorted.get("fact", "")) == "TORPEDOES RELOAD", "escorted wrath fact: %s" % [escorted])
	_check(str(lone.get("icon", "")) == "focus" and str(lone.get("fact", "")) == "WEAPONS +45%", "lone wrath fact: %s" % [lone])
	_check(scales.size() >= 14, "%d UI scales" % scales.size())
	# A longer word makes its own segment wider and no other.
	var short: Array = Pill.layout(infos["ward"], 1.0)["segments"]
	var long: Array = Pill.layout(infos["archive"], 1.0)["segments"]
	_check(long[0]["box"].size.x > short[0]["box"].size.x + 40.0 and long[2]["box"].size.x > short[2]["box"].size.x + 40.0
		and is_equal_approx(long[1]["box"].size.x, short[1]["box"].size.x), "each segment is as wide as its words")
	UiScale.set_player(1.0)
	_item("WORDS", "%d warnings say the written words, whole and readable, at %d UI scales" % [CASES.size(), scales.size()])


func _segment(s: Dictionary, colours: Array, k: float, at: String) -> void:
	if colours[0] != "":
		_check(s["fill"] == Color(colours[0]) and s["ink"] == Color(colours[1]), "%s: %s is %s on %s" % [at, s["id"], s["ink"].to_html(), s["fill"].to_html()])
	else:
		_check(s["fill"].get_luminance() < 0.05, "%s: the middle is black" % at)
	_check(_contrast(s["fill"], s["ink"]) >= 4.5, "%s: %s reads %.1f to 1" % [at, s["id"], _contrast(s["fill"], s["ink"])])
	var seen: Array[Rect2] = []
	for line: Dictionary in s["lines"]:
		_check(line["px"] >= roundi(17.0 * k), "%s: '%s' is %d px" % [at, line["text"], line["px"]])
		var wide: float = Pill.GS.sheet_name().get_string_size(line["text"], HORIZONTAL_ALIGNMENT_LEFT, -1, line["px"]).x
		_check(line["rect"].size.x >= wide, "%s: '%s' is whole" % [at, line["text"]])
		# The painted letters are capitals and figures, so the ink is the cap height over the baseline.
		seen.append(Rect2(line["rect"].position.x, line["base"].y - line["px"] * 0.75, line["rect"].size.x, line["px"] * 0.75))
	for icon: Dictionary in s["icons"]:
		_check(Keel.glyph(icon["id"]) != null, "%s: icon %s" % [at, icon["id"]])
		seen.append(icon["rect"])
	for i in seen.size():
		for p: Vector2 in _corners(seen[i]):
			_check(Geometry2D.is_point_in_polygon(p, s["shape"]), "%s: %s mark %d is inside its segment (%s)" % [at, s["id"], i, p])
		for j in i:
			_check(not seen[i].intersects(seen[j]), "%s: %s marks %d and %d apart" % [at, s["id"], i, j])


# ---------------------------------------------------------------- SEATS

func _frames(n := 2) -> void:
	for _i in n:
		await process_frame


func _hud(size: Vector2i, sc: float) -> Hud:
	root.size = size
	UiScale.set_player(sc)
	var h := Hud.new()
	root.add_child(h)
	await _frames()
	h.comms_still = true
	_feed(h, false, 5)
	await _frames()
	return h


# A full deck of eight ships. A Hunter and a long objective make both corners taller.
func _feed(h: Hud, tall: bool, guns: int) -> void:
	h.set_info({"foe_name": "Ashfall Hullbreakers", "foe_ships": 4, "heat": 3})
	h.set_hunter({"name": "Vesh the Collector", "title": "Hunter", "ship": "First Claim", "flee": "", "adapted": [], "weak": [], "state": ""} if tall else {})
	h.set_top(12, "Your turn (3 ready)", "Objective: destroy the enemy command ship" + (" and hold the relay for three rounds" if tall else ""), "End ship (Space)", true, false, false, "Win: x")
	h.set_roster(range(8).map(func(i: int) -> Dictionary: return {"id": "p%d" % i, "name": "Noon Kept %d" % i, "cls": "Picket", "code": "C14s_23",
		"hp": 56, "maxHp": 56, "shMax": 55, "shp": 43, "status": "Up", "sel": i == 0, "done": false, "flag": i == 0, "new": false, "danger": 0}))
	h.set_panel({"name": "Noon Kept 0", "cls": "Eclipse cruiser", "side": "player", "flag": true, "hp": 56, "maxHp": 56, "sh": [12, 15, 20, 11],
		"shMax": 80, "shp": 73, "code": "C14s_23", "sections": [], "stats": "", "captain": "", "move": [1, 4], "arm": 20, "turns": 1, "tag": "ACTING",
		"danger": 1, "flags": "", "weapons": Deck.with_specs(range(guns).map(func(i: int) -> Dictionary: return {"i": i, "name": "Sear lance %d" % i, "arc": "F",
			"hit": -1, "kind": "lance", "range": 5, "distance": 4, "why": "fired", "ready": false, "dmg": 0, "cost": "CD 2", "desc": "x"})),
		"orders": [{"text": "Brace (B)", "act": "brace", "on": true, "tip": "x"}, {"text": "Turn left (Q)", "act": "rotl", "on": true},
			{"text": "Turn right (E)", "act": "rotr", "on": true}]})
	h.set_phase("player", "", -1.0, {})
	h.ledger.ensure_layout()


# Everything the pill must keep off, by name.
func _others(h: Hud) -> Dictionary:
	var out := {}
	for part: String in ["turn_r", "menu_r", "foe_r", "rail_r", "ship_r", "weapons_r", "orders_r", "end_r", "log_r"]:
		if h.ledger.get(part).has_area():
			out[part] = h.ledger.get(part)
	for i in h.ledger.blockers.size():
		if not h.ledger.blockers[i] in out.values():
			out["panel %d" % i] = h.ledger.blockers[i]
	for part: Array in [["chip", h.aichip], ["key", h.legend], ["tip card", h.tipcard], ["captain", h.comms], ["round banner", h.banner_lbl], ["toast", h.toast_lbl]]:
		if is_instance_valid(part[1]) and part[1].is_visible_in_tree() and part[1].modulate.a > 0.0 and not (part[1] is Label and part[1].text == ""):
			out[part[0]] = part[1].get_global_rect()
	if h.target_card.pinned_rect().has_area():
		out["pinned card"] = h.target_card.pinned_rect()
	return out


# Which of those cover each other.
func _clashes(others: Dictionary) -> Array:
	var out := []
	var names := others.keys()
	for i in names.size():
		for j in i:
			if others[names[i]].intersects(others[names[j]]):
				out.append([names[j], names[i]])
	return out


# What is up beside the deck in each of the sweep's modes. The banner and the toast also come alone, because each follows the last.
const DECKS := {"bare": [], "crowd": ["chip", "round banner", "toast", "tip card", "captain", "key"], "round": ["round banner", "toast", "key"],
	"toast": ["toast"], "pinned": ["pinned card", "key"], "log": ["key"], "key": ["open key"],
	"all": ["chip", "round banner", "toast", "tip card", "captain", "open key", "pinned card"]}

# The pairs that may meet for a moment in the small square window, in any mode and then in the two that put up everything at once.
# Nothing meets the fleet, the ship or the right rail there, and a crowd without a pinned card meets no group of the deck at all.
const MEET := {"any": [["log_r", "tip card"], ["log_r", "chip"], ["log_r", "round banner"]],
	"crowd": [["log_r", "toast"], ["captain", "round banner"], ["captain", "toast"], ["tip card", "toast"]],
	"all": [["round banner", "pinned card"], ["tip card", "captain"], ["weapons_r", "round banner"], ["weapons_r", "toast"], ["orders_r", "round banner"], ["orders_r", "toast"]]}


func _crowd(h: Hud, parts: Array, size: Vector2) -> void:
	h.set_chip("Enemy fleet moving..." if "chip" in parts else "")
	h.banner("Round 12" if "round banner" in parts else "", Color.WHITE, 60.0)
	h.toast(LONG_TOAST if "toast" in parts else "")
	h.hide_tipcard()
	if "tip card" in parts:
		h.show_tipcard("t4799", "Tactical notice", "Click an enemy beyond weapon range to plan a burn into range before committing.")
	h.comms.clear()
	if "captain" in parts:
		h.comms.enqueue(Comms.Kind.HAIL, {"id": "adm", "name": "Admiral Roderic Vex"}, "The lane is clear and the guns are warm. Hold formation and stay close now.")
	h.comms._process(0.0)
	h.legend_open = "open key" in parts
	var key := "key" in parts or h.legend_open
	h.set_legend("Engagement" if key else "", AIM, KEY if key else [])
	h.unpin_target()
	if "pinned card" in parts:
		h.pin_target(FOE, size * 0.5, Rect2(size * 0.5 - Vector2(40, 40), Vector2(80, 80)))


func _seats() -> void:
	var seen := {"top line": 0, "second line": 0, "tall corner": 0, "crowd": 0, "pinned": 0, "captain moved": 0}
	for size in WINDOWS:
		for sc in SCALES:
			var h := await _hud(size, sc)
			for tall: bool in [false, true]:
				for mode: String in DECKS:
					_feed(h, tall, 7 if mode == "log" else 5)
					_crowd(h, DECKS[mode], Vector2(size))
					h.set_log_preferences(mode != "log", false)
					h.set_watch({})
					await _frames()
					var before := _others(h)
					for id: String in ["archive", "volley, Seveth", "cannon, eclipse"] if mode != "bare" else CASES.keys():
						h.set_watch(infos[id])
						await _frames()
						var at := "%dx%d at %.2f, %s%s, %s" % [size.x, size.y, sc, mode, " and tall" if tall else "", id]
						var r := h.watch_rect()
						_check(r.has_area() and Rect2(Vector2.ZERO, Vector2(size)).encloses(r), "%s: on the screen (%s)" % [at, r])
						var others := _others(h)
						for what: String in others:
							_check(not r.intersects(others[what]), "%s: off the %s (%s, %s)" % [at, what, r, others[what]])
						# In the small square window a tip card or the key may then rest on the Log (issue 4741), and there is no room for
						# every part at once. MEET names each pair that may.
						var tight := size == Vector2i(1280, 1024) and sc > 1.15
						for pair: Array in _clashes(others):
							_check(pair in _clashes(before) or (tight and pair in MEET.any + MEET.get(mode, [])), "%s: it pushes the %s and the %s together" % [at, pair[0], pair[1]])
						for what: String in DECKS[mode]:
							what = what.trim_prefix("open ")
							_check(others.has(what) and Rect2(Vector2.ZERO, Vector2(size)).encloses(others[what]), "%s: the %s still shows, whole" % [at, what])
						var line := r.end.y   # the pill, then the chip, the round banner and the toast, whichever are up
						for what: String in ["chip", "round banner", "toast"]:
							if others.has(what):
								_check(others[what].position.y >= line, "%s: the %s starts under what is above it" % [at, what])
								line = others[what].end.y
						seen["captain moved"] += int(others.get("captain") != before.get("captain"))
						_check(h.label_blockers().has(r), "%s: the ship labels keep off it" % at)
						_check(h.over_ui(r.position + Vector2(9, 9)) and h.over_ui(r.get_center()) and h.over_ui(r.end - Vector2(20, r.size.y * 0.5)), "%s: the pointer on it is on the HUD" % at)
						var under := maxf(maxf(h.ledger.turn_r.end.y, h.ledger.menu_r.end.y), h.ledger.foe_r.end.y)
						seen["top line" if r.position.y < h.ledger.menu_r.end.y else "second line"] += 1
						_check(r.position.y < h.ledger.menu_r.end.y or r.position.y >= under, "%s: on the top line or under both corners (%s)" % [at, r])
						_check(r.position.y < h.ledger.menu_r.end.y or id != "volley, Seveth" or size.x < 1.6 * size.y, "%s: a wide window keeps it on the top line" % at)
					h.set_watch({})
					await _frames()
					_check(_others(h) == before and not h.watch_rect().has_area(), "%dx%d at %.2f, %s: without it all is back in place" % [size.x, size.y, sc, mode])
					seen["tall corner"] += int(tall)
					seen["crowd"] += int(mode == "crowd")
					seen["pinned"] += int(before.has("pinned card"))
			h.free()
	var floors := {"top line": 400, "second line": 6, "tall corner": 80, "crowd": 40, "pinned": 40, "captain moved": 1}
	for what: String in floors:
		_check(seen[what] >= floors[what], "only %d of %s" % [seen[what], what])
	UiScale.set_player(1.0)
	_item("SEATS", "it covers nothing and nothing covers it %s" % seen)


# ---------------------------------------------------------------- MOUSE

func _press(at: Vector2) -> void:
	for down: bool in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = at
		e.global_position = at
		e.pressed = down
		root.push_input(e)
	await _frames()


func _point(at: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = at
	e.global_position = at
	root.push_input(e)
	await _frames()


func _mouse() -> void:
	for size: Vector2i in [Vector2i(1280, 1024), Vector2i(1920, 1080)]:
		for sc: float in [1.0, 1.3]:
			var h := await _hud(size, sc)
			var board := Behind.new()
			root.add_child(board)
			h.set_watch(infos["volley, Seveth"])
			await _frames()
			var r := h.watch_rect()
			var at := "%dx%d at %.2f" % [size.x, size.y, sc]
			for x: float in [0.03, 0.3, 0.5, 0.7, 0.95]:
				await _press(Vector2(r.position.x + r.size.x * x, r.get_center().y))
			_check(board.clicks == 0, "%s: %d of 5 clicks fell through to the board" % [at, board.clicks])
			await _press(Vector2(r.get_center().x, r.end.y + 90.0 * h.k))
			_check(board.clicks == 1, "%s: a click under it is the board's" % at)
			for pinned: bool in [false, true]:   # with the ship it is about picked, its card is open too
				if pinned:
					h.pin_target(FOE, r.get_center() + Vector2(0, 160.0 * h.k), Rect2(r.get_center() + Vector2(-40, 120.0 * h.k), Vector2(80, 80)))
					await _frames()
				r = h.watch_rect()
				h.show_tip("The board's own words.", Vector2(size) * 0.5)
				await _point(r.get_center())
				var says := h.dtip_text.get_parsed_text()
				_check(h.dtip.visible and says == _hover("volley, Seveth"), "%s: the hover says '%s'" % [at, says])
				_check(not h.tip.visible, "%s: the board's hover goes" % at)
				var box := h.dtip.get_global_rect()
				_check(Rect2(Vector2.ZERO, Vector2(size)).encloses(box) and not box.intersects(r), "%s: the hover is whole and off the pill (%s, %s)" % [at, box, r])
				_check(not pinned or (h.target_card.is_pinned() and not box.intersects(h.target_card.pinned_rect())), "%s: the hover is off the pinned card" % at)
				h.set_watch(infos["volley now"])   # the round turned under the pointer
				_check(h.dtip.visible and h.dtip_text.get_parsed_text() == _hover("volley now"), "%s: a new round changes the words in place" % at)
				h.set_watch(infos["volley, Seveth"])
				await _point(Vector2(r.get_center().x, r.end.y + 90.0 * h.k))
				_check(not h.dtip.visible, "%s: the hover goes with the pointer" % at)
			for other: float in [1.1, sc]:   # the pointer is on it when Settings builds the HUD again
				await _point(h.watch_rect().get_center())
				_check(h.dtip.visible, "%s: the hover is up before a rebuild" % at)
				UiScale.set_player(other)
				h._rebuild()
				h.set_watch(infos["volley now"])
				_check(not h.dtip.visible, "%s: a rebuild opens no hover by itself" % at)
				await _frames()
				await _point(Vector2(5, r.end.y + 200.0))
				h.set_watch(infos["volley, Seveth"])
				await _frames()
				_check(not h.dtip.visible, "%s: and none sticks after it" % at)
			await _point(h.watch_rect().get_center())
			h.set_watch({})
			await _frames()
			_check(not h.dtip.visible, "%s: a pill that goes takes its hover along" % at)
			board.clicks = 0
			h.unpin_target()
			await _frames()
			await _press(r.get_center())
			_check(board.clicks == 1 and not h.over_ui(r.get_center()), "%s: with no pill its place is the board's again" % at)
			await _point(Vector2(size) * 0.5)
			h.set_watch(infos["volley"])
			await _frames()
			_check(h.watch_rect().has_area() and not h.dtip.visible, "%s: the next warning opens no hover by itself" % at)
			board.free()
			h.free()
	_item("MOUSE", "clicks stop at the pill and the hover says it all")


# ---------------------------------------------------------------- LAYERS

func _above(top: Node, low: Node) -> bool:   # drawn later: a higher layer, or the same one and later in the tree
	var a: CanvasLayer = top if top is CanvasLayer else (top as Control).get_canvas_layer_node()
	var b: CanvasLayer = (low as Control).get_canvas_layer_node()
	return a.layer > b.layer or (a == b and top.is_greater_than(low))


func _layers() -> void:
	for sc: float in [1.0, 1.3]:
		var h := await _hud(Vector2i(1280, 1024), sc)
		h.set_watch(infos["archive"])
		await _frames()
		var home := h.watch_rect()
		for way: String in ["cut-in", "cinematic", "end"]:
			await _point(home.get_center())
			_check(h.dtip.visible, "%s: the hover is up before it" % way)
			match way:
				"cut-in": h.letterbox(true)
				"cinematic": h.set_cinematic_mode(true)
				"end": h.show_end("Victory", "The enemy command ship is gone.", true)
			_check(not h.watch_rect().has_area(), "%s: the pill goes at once" % way)
			await _frames()
			_check(not h.watch_rect().has_area() and not h.dtip.visible and not h.over_ui(home.get_center()) or way == "end", "%s: the pill and its hover stay away" % way)
			_check(not h.dtip.visible, "%s: no hover over it" % way)
			h.set_watch({})
			h.set_watch(infos["archive"])   # a warning that comes while it plays waits for it to end
			await _frames()
			_check(not h.watch_rect().has_area(), "%s: a warning in the middle of it waits" % way)
			for other: float in [1.1, sc]:
				UiScale.set_player(other)
				h._rebuild()
				await _frames()
				_check(not h.watch_rect().has_area() and h.threat_pill.info == infos["archive"], "%s: a new UI scale in the middle of it keeps the pill away" % way)
			await _point(Vector2(5, home.end.y + 200.0))
			match way:
				"cut-in": h.letterbox(false)
				"cinematic": h.set_cinematic_mode(false)
				"end": h.hide_end()
			await _frames()
			_check(h.watch_rect() == home, "%s: then it is back in its place (%s, %s)" % [way, h.watch_rect(), home])
			h.set_watch(infos["volley"])
			_check(not h.dtip.visible, "%s: with the pointer gone, new words open no hover" % way)
			h.set_watch(infos["archive"])
			await _frames()
		for way: String in ["show_menu", "hold_menu"]:
			var main := StandInMain.new()
			root.add_child(main)
			await _point(home.get_center())
			_check(h.dtip.visible, way + ": the hover is up before it")
			var pause: CanvasLayer = null
			if way == "show_menu":
				h.show_menu("Menu", [["Resume", "menu_close"], ["Quit the game", "quit"]])
			else:
				pause = PauseMenu.open(main, {"pause": true, "exits": []})
				h.hold_menu(pause)
			await _frames()
			_check(not h.dtip.visible, way + ": the hover goes")
			_check(_above(pause if pause != null else h.menu, h.threat_pill), way + ": it stands over the pill")
			await _point(home.get_center() + Vector2(3, 0))
			h.set_watch(infos["volley"])
			await _frames()
			_check(not h.dtip.visible, way + ": no hover comes back under it")
			h.set_watch(infos["archive"])
			if pause != null:
				pause.close()
			else:
				h.hide_menu()
			await _frames(3)
			_check(h.watch_rect() == home and not h.dtip.visible, way + ": Resume finds the pill as it was")
			await _point(Vector2(5, home.end.y + 200.0))
			main.free()
		h.free()
	UiScale.set_player(1.0)
	_item("LAYERS", "cut-ins, Cinematic view, results and menus come first")


# ---------------------------------------------------------------- STATE

func _state() -> void:
	var h := await _hud(Vector2i(1920, 1080), 1.0)
	h.set_watch(infos["volley"])
	_check(h.threat_pill.self_modulate.a == 1.0 and not h.threat_pill.is_processing(), "Reduce Motion: it is simply there")
	h.set_watch({})
	h.comms_still = false
	h.set_watch(infos["volley"])
	_check(h.threat_pill.self_modulate.a == 0.0 and h.watch_rect().has_area() and h.over_ui(h.watch_rect().get_center()), "it fades in, and takes the pointer from the start")
	var last := 0.0
	var falls := 0
	var clock := 0.0
	var limit := Time.get_ticks_msec() + 5000
	while h.threat_pill.is_processing() and Time.get_ticks_msec() < limit:
		h.set_watch(infos["volley"].duplicate())   # the battle hands it over again on every refresh
		h.threat_pill._process(0.02)
		clock += 0.02
		falls += int(h.threat_pill.self_modulate.a < last)
		last = h.threat_pill.self_modulate.a
	_check(last == 1.0 and falls == 0 and clock > 0.25 and clock < 0.36, "one fade of 0.3 s, never back (%.2f s, %d falls)" % [clock, falls])
	h.set_watch(infos["volley now"])
	_check(h.threat_pill.self_modulate.a == 1.0 and h.threat_pill.spec["segments"][1]["lines"][1]["text"] == "THIS ROUND", "a new round changes the words with no new fade")
	for sc: float in [1.3, 0.9]:
		UiScale.set_player(sc)
		h._rebuild()
		_check(h.watch_rect().has_area() and h.threat_pill.info == infos["volley now"] and is_equal_approx(h.watch_rect().size.y, roundf(56.0 * h.k)), "UI scale %.1f: the pill is still there, at the new size" % sc)
		await _frames()
	h.set_watch({})
	h._rebuild()
	await _frames()
	_check(not h.watch_rect().has_area(), "no threat, nothing after a rebuild")
	h.set_watch(infos["archive"])
	await _frames()
	h.reset_encounter()
	_check(not h.watch_rect().has_area() and h.threat_pill.info.is_empty(), "a new battle starts without the last one's warning")
	await _frames()
	UiScale.set_player(1.0)
	h._rebuild()
	await _frames()
	_check(not h.watch_rect().has_area(), "and no rebuild brings it back")
	h.free()
	_item("STATE", "it clears, keeps and fades as it should")


# ---------------------------------------------------------------- BATTLE

func _settle(b: Bare) -> bool:
	var limit := Time.get_ticks_msec() + 20000
	while Time.get_ticks_msec() < limit:
		if not (b.busy or b.thinking or b._threat_busy) and b.batches.is_empty() and b._threat_inputs.is_empty():
			return true
		await process_frame
	return false


func _battle() -> void:
	root.size = Vector2i(1920, 1080)
	var tables := API.TableCache.new()
	for id: String in ["volley", "wrath", "ram", "ward", "archive", "regrowth"]:
		var row: Array = CASES[id]
		var b := Bare.new()
		b.api = API.new()
		_check(b.api.load_rules(API.TABLES_PATH, tables) == "", "rules load")
		b.api.structured_events = true
		b.api.new_battle_scenario({"obj": "rout", "shape": "open", "map": "open", "dep": "line", "sector": 1}.merged(_boss_spec(row[0], row[1])))
		b.api.R.B["terrain"].clear()
		b.api.take_events()
		b.TBL = b._api_tables()
		b.PACE = b.TBL["PACE"]
		b.danger_on = false
		b.threat_on = false
		b.tips_off = true
		b.opening = true
		b.hud = Hud.new()
		b.sfx = Heard.new()
		b.sfx.hud = b.hud
		b.board = Battle.Board.new()
		b.cam = Battle.CamRig.new()
		for part: Node in [b.hud, b.board, b.cam]:
			b.add_child(part)
		root.add_child(b)
		b.plog = PlayLog.new()
		b._sync(b.api.view())
		b._hand_over()
		_check(await _settle(b) and b.sel != "", "%s: the battle reaches your turn" % id)
		var R = b.api.R
		R.B["cmdENext"] = null
		R.B["cmdEUsed"] = true
		b.hud.banner("", Color.WHITE, 0.0)
		b.hud.toast("")
		b._refresh_ui()
		_check(b.hud.threat_pill.info.get("kind", &"cannon") == &"cannon", "%s: no Command announced, none shown" % id)
		b.hud.set_watch({})
		R.events.clear()
		_warn(R)
		var batch: Array = R.events.filter(func(e): return e["t"] in ["log", "command_warning"])
		_check(batch.map(func(e): return e["t"]) == ["log", "command_warning"], "%s: the rules warn once" % id)
		var held := [R.B.hash(), R.rng.rng_s, R.events.size()]
		b.sfx.asked.clear()
		# The rules are done with a batch before the picture starts it, so what is coming in it must not show early.
		b.batches.append({})
		b._refresh_ui()
		_check(b.hud.threat_pill.info.get("kind", &"") != &"command", "%s: a warning in the opening's own events waits for them" % id)
		b.batches.clear()
		b._play_command_batch({"events": [{"t": "round", "round": 3}] + batch, "view": b.api.view()})
		_check(b.busy and b.sfx.asked.is_empty() and b.hud.threat_pill.info.get("kind", &"") != &"command", "%s: no Command on it while the round before it plays" % id)
		var limit := Time.get_ticks_msec() + 20000
		while b.sfx.asked.is_empty() and Time.get_ticks_msec() < limit:
			await process_frame
		_check(b.sfx.asked == [true], "%s: one ui_alert, with the pill already up (%s)" % [id, b.sfx.asked])
		_check(b.hud.threat_pill.words() == _hover(id) and b.hud.watch_rect().has_area(), "%s: the battle's own pill says '%s'" % [id, b.hud.threat_pill.words()])
		_check(b.hud.banner_lbl.text in ["", "ROUND 3"] and b.hud.toast_lbl.text == "", "%s: no banner and no toast repeat it ('%s', '%s')" % [id, b.hud.banner_lbl.text, b.hud.toast_lbl.text])
		_check(b.hud.log_text.get_parsed_text().count("is preparing") == 1, "%s: the log has its line once ('%s')" % [id, b.hud.log_text.get_parsed_text()])
		_check(await _settle(b) and b.hud.threat_pill.words() == _hover(id), "%s: the pill stays when the warning's beat is over" % id)
		_check(b.sfx.asked.size() == 1, "%s: and still one alert" % id)
		b._refresh_ui()
		_check([R.B.hash(), R.rng.rng_s, R.events.size()] == held, "%s: none of it changes the battle" % id)
		# The next batch opens round 4, gives the Command and ends the battle. The pill keeps its word until it has played.
		R.B["round"] = 4
		b._refresh_ui()
		_check(b.hud.threat_pill.info.get("when") == &"now", "%s: next round it says it fires" % id)
		R.B["cmdEUsed"] = true
		b._play_command_batch({"events": [{"t": "round", "round": 5}], "view": b.api.view()})
		_check(b.busy and b.hud.threat_pill.info.get("when") == &"now", "%s: the pill does not give the strike away" % id)
		_check(await _settle(b) and b.hud.threat_pill.info.get("kind", &"") != &"command", "%s: once it has struck the Command is off the pill" % id)
		R.B["over"] = "win"
		b._refresh_ui()
		_check(not b.hud.watch_rect().has_area(), "%s: a battle that is over shows none" % id)
		await create_timer(1.2, false).timeout   # the warning's own beat ends before the battle goes
		b.sfx.free()
		b.free()
	_item("BATTLE", "six real warnings, each with one sound and one pill")


# ---------------------------------------------------------------- the picture

func _shot() -> Image:
	await _frames(4)
	await RenderingServer.frame_post_draw
	var shot := root.get_texture().get_image()
	shot.convert(Image.FORMAT_RGB8)
	return shot


# The top 360 px of the screen for the Volley warning and for the cannon, pixel for pixel.
func _proof(path: String) -> void:
	const Stamp := preload("res://tools/picture_provenance.gd")
	const STRIP := Vector2i(1920, 360)
	var sheet := Image.create(STRIP.x, STRIP.y * 2, false, Image.FORMAT_RGB8)
	RenderingServer.set_default_clear_color(Color("#10141b"))
	DisplayServer.window_set_size(Vector2i(1920, 1080))
	for i in 2:
		var h := await _hud(Vector2i(1920, 1080), 1.0)
		h.set_watch(infos[["volley", "cannon, meridian"][i]])
		var code := Label.new()
		code.text = ["E2-A  Volley warned, 1920x1080, UI scale 1.0", "E2-B  Spinal cannon, 1920x1080, UI scale 1.0"][i]
		code.position = Vector2(700, STRIP.y - 40)
		root.add_child(code)
		var shot: Image = await _shot()
		var r := h.watch_rect()
		for s: Dictionary in h.threat_pill.spec["segments"]:   # the painter against the layout
			var near := shot.get_pixelv(Vector2i(r.position + Vector2(s["lines"][0]["rect"].position.x - 2.0, r.size.y * 0.5)))
			_check(_far(near, s["fill"]) < 0.05, "%s is filled as laid out (%s)" % [s["id"], near.to_html()])
			for line: Dictionary in s["lines"]:
				var ink := 0
				var area := Rect2i(Rect2(r.position + line["rect"].position, line["rect"].size))
				for y in range(area.position.y, area.end.y):
					for x in range(area.position.x, area.end.x):
						ink += int(_far(shot.get_pixel(x, y), s["ink"]) < 0.12)
				_check(ink > area.get_area() / 12, "'%s' is drawn (%d of %d px)" % [line["text"], ink, area.get_area()])
		sheet.blit_rect(shot, Rect2i(Vector2i.ZERO, STRIP), Vector2i(0, STRIP.y * i))
		code.free()
		h.free()
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	_check(Stamp.save_png(sheet, path, "cloud direction check", true) == OK, "the picture is saved")
	_item("PROOF", "%s drawn by %s" % [path, RenderingServer.get_video_adapter_name()])


func _far(a: Color, b: Color) -> float:
	return absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)
