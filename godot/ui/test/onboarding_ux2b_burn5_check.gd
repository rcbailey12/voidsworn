extends SceneTree
## Issue 4565 (Refs 4366), headless:
##   1. The new run desk recommends no faction: no "Recommended First Fleet" badge on any profile, and six equal tabs (issue 4575).
##   2. The Hunter clock card waits for the Hunter strip, and the first jump counts the first map card as read.
##   3. The flagship's starting pick is a loadout. "Refit" is only a ship module.
##   4. How to Play says what losing costs, what the Hunter does and how to abandon a run. The abandon question, its button and
##      Save and Quit say what is kept, and the run really pays it.
##   5. Every sector flagship stop says there is no retreat, on the map's own card from any distance and in the route's words.
##   6. The map legend shows both of the Hunter's diamonds, in one cell.
##   Each screen fits four windows at two UI scales, works from real key events, and drawing it changes no run, profile or
##   dice (RULEBOOK 9.9). No engine ERROR line in the whole run (only "placeholder hull" is expected).
## Run: godot --headless --path godot --script res://ui/test/onboarding_ux2b_burn5_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const View := preload("res://campaign/campaign_view.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const SIZES := [Vector2i(1024, 768), Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440)]
const SCALES := [1.0, 1.3]
# The map's teaching cards and its legend meet in 4:3 and 5:4 windows at Large and Larger, so these go further (review round 1).
const CARD_SIZES := [Vector2i(1024, 768), Vector2i(1280, 720), Vector2i(1280, 1024), Vector2i(1920, 1080), Vector2i(2560, 1440)]
const CARD_SCALES := [1.0, 1.15, 1.3]
const BADGE := "Recommended First Fleet"
const NO_RETREAT := "You cannot retreat."
const TOPIC := "Losing and the Hunter"

# The engine's own errors do not change the exit code, so the check counts them. Same one exception as check_godot_log.sh.
class ErrorLog extends Logger:
	var seen: Array[String] = []

	func _log_error(function: String, _file: String, _line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _script_backtraces: Array) -> void:
		var words := rationale if rationale != "" else code
		if error_type != Logger.ERROR_TYPE_WARNING and not words.begins_with("placeholder hull: "): seen.append("%s: %s" % [function, words])


var errors := ErrorLog.new()
var C: Campaign
var ui: CampaignUI
var checks := 0
var fails := 0


func _init() -> void:
	OS.add_logger(errors)
	Guard.arm(self, "onboarding_ux2b_burn5_check", 180.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		print("FAIL: " + what)


func _frames(n := 4) -> void:
	for _i in n: await process_frame


func _resize(size: Vector2i, scale: float) -> void:
	root.size = size
	UiScale.set_player(scale)
	ui._rescale()
	if ui.teaching.hud != null: ui.teaching._resize()   # the cards take the new scale too, whether or not the window changed
	ui._dirty = true
	await _frames()


# A real key through the viewport: down, then up.
func _tap(code: Key) -> void:
	for down: bool in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = down
		root.push_input(e)
		await process_frame
	await _frames()


# The run, the save, the profile, the dice and the id counter, as text (as map_readonly_test.gd reads them).
func _state() -> String:
	return JSON.stringify([C.RUN, C.SAVED_RUN, C.META]) + "|" + str(C.rng.rng_s) + "|" + str(C.UID)


# Draws the open page twice more. Nothing may change.
func _draws_clean(tag: String) -> void:
	var before := _state()
	ui.render()
	await _frames(2)
	ui.render()
	await _frames(2)
	check(_state() == before, tag + ": drawing it changes no run, save, profile or dice")


func _run() -> void:
	root.size = SIZES[2]
	root.content_scale_size = Vector2i.ZERO
	C = Campaign.new()
	check(C.load_tables() == "", "the campaign tables load")
	C.persist_on = false
	C.fixed_clock = true
	C.teaching_tips = false
	ui = CampaignUI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(C)
	ui.teaching.disabled = true
	ui.map3d.intel = MapIntel.new(C)
	await _frames()
	await _first_fleet()
	await _tips()
	await _abandon()
	await _flagship_stop()
	for size: Vector2i in SIZES:
		for scale: float in SCALES: await _grid(size, scale)
	await _map_cards()
	await _planted()
	UiScale.set_player(1.0)
	ui.queue_free()
	await _frames()
	StaticCaches.clear_all()
	check(errors.seen.is_empty(), "%d engine errors, first: %s" % [errors.seen.size(), errors.seen.slice(0, 1)])
	OS.remove_logger(errors)
	print("onboarding_ux2b_burn5_check: %d checks, %d failed" % [checks, fails])
	quit(1 if fails > 0 else 0)


func _profile(finished: Variant) -> void:
	C.page = {"kind": "title", "data": {}, "acts": []}   # no page may draw between two runs
	C.RUN = null
	C.SAVED_RUN = null
	C.modal_d = null
	C.META = C.migrateMeta(C.defaultMeta())
	C.META["opts"]["playtestAll"] = false
	if finished == null: C.META["stats"].erase("finishedRuns")
	else: C.META["stats"]["finishedRuns"] = finished
	C.picked_faction = "sunward"
	C.rng.rnd_seed(4565)


func _new_run(admiral := "vex", fac := "sunward") -> void:
	_profile(0)
	C.newRun(admiral, fac)
	C.modal_d = null


func _labels(top: Node) -> Array:
	return top.find_children("*", "Label", true, false).filter(func(l: Label) -> bool: return l.is_visible_in_tree() and not l.is_queued_for_deletion())


func _reading(top: Node, words: String) -> Array:
	return _labels(top).filter(func(l: Label) -> bool: return l.text == words)


func _button(top: Node, act: String) -> Button:
	var found := top.find_children("*", "Button", true, false).filter(
		func(b: Button) -> bool: return b.get_meta("press_act", "") == act and not b.is_queued_for_deletion())
	return found[0] if found.size() == 1 else null


# "" when the control is whole: on the screen, as big as its words need, every line shown, and inside its scroll box.
func _fault(n: Control) -> String:
	if not n.is_visible_in_tree(): return "hidden"
	var r := n.get_global_rect()
	if not Rect2(Vector2.ZERO, root.get_visible_rect().size).grow(1.0).encloses(r): return "off screen %s" % r
	var need := n.get_combined_minimum_size()
	if n.size.x + 1.0 < need.x or n.size.y + 1.0 < need.y: return "smaller than its words %s < %s" % [n.size, need]
	if n is Label and n.get_visible_line_count() < n.get_line_count(): return "%d of %d lines" % [n.get_visible_line_count(), n.get_line_count()]
	var up := n.get_parent()
	while up is Control:
		if up is ScrollContainer and not up.get_global_rect().grow(1.0).encloses(r): return "cut by its scroll box %s" % r
		up = up.get_parent()
	return ""


func _fits(n: Control, tag: String) -> void:
	check(n != null, tag + " is there")
	if n == null: return
	var fault := _fault(n)
	check(fault == "", "%s fits: %s" % [tag, fault])


# ---------------------------------------------------------------- 1: no recommended first fleet

func _tabs() -> Array:
	return ui.page_box.find_child("FactionTabs", true, false).get_children()


func _tab(fac: String) -> Button:
	return _tabs().filter(func(b: Button) -> bool: return b.get_meta("press_arg", "") == fac)[0]


func _desk() -> void:
	C.act("newRunScreen")
	await _frames()


# Neither the words, in any label or hover, nor the badge's node.
func _badge_free(tag: String) -> void:
	var said := ui.page_box.find_children("*", "Control", true, false).filter(func(n: Control) -> bool:
		return not n.is_queued_for_deletion() and (BADGE.to_lower() in (str(n.get("text")) + " " + n.tooltip_text).to_lower() or n.name == "FirstFleetBadge"))
	check(said.is_empty(), tag + ": no badge recommends a first fleet")


func _first_fleet() -> void:
	await _resize(SIZES[2], 1.0)
	# [a name, finished runs, wins, losses]
	for row: Array in [["a new profile", 0, 0, 0], ["one finished run", 1, 0, 1], ["five finished runs", 5, 2, 3],
			["an uncounted new profile", null, 0, 0], ["an uncounted old profile with a win", null, 1, 0], ["an uncounted old profile with a loss", null, 0, 1]]:
		_profile(row[1])
		C.META["stats"]["wins"] = row[2]
		C.META["stats"]["losses"] = row[3]
		await _desk()
		_badge_free(row[0])
	for how: String in ["abandon", "loss"]:
		_new_run()
		C.RUN["stats"] = {"battles": 2, "elites": 0, "bosses": 0, "kills": 5, "lost": 1}
		C.endRun(false, how == "abandon")
		C.RUN = null
		await _desk()
		_badge_free("after a real " + how)
	# The keys move and pick along the tabs.
	_profile(0)
	await _desk()
	var other := str(_tabs()[1].get_meta("press_arg", ""))
	_tab("sunward").grab_focus()
	await _tap(KEY_RIGHT)
	check(_tab(other).has_focus(), "Right moves from Sunward's tab to the next")
	await _tap(KEY_ENTER)
	check(C.picked_faction == other, "Enter picks it")
	_badge_free("another faction picked")
	_tab("sunward").grab_focus()
	await _tap(KEY_SPACE)
	check(C.picked_faction == "sunward", "Space picks Sunward's tab")


func _check_desk(tag: String) -> void:
	for fac: String in ["sunward", "meridian"]:
		_profile(0)
		await _desk()
		C.act("pickFaction", fac)
		await _frames()
		var at := "%s, %s picked" % [tag, fac]
		_badge_free(at)
		var tabs := _tabs()
		check(tabs.size() == 6, at + ": six faction tabs")
		var wide := tabs.map(func(b: Button) -> float: return b.size.x)
		check(wide.max() - wide.min() <= 1.0, "%s: no tab is wider than another %s" % [at, wide])
		var tall := tabs.map(func(b: Button) -> float: return b.size.y)
		check(tall.min() == tall.max(), at + ": every tab is the same height")
		for i in tabs.size():
			_fits(tabs[i], "%s: tab %d" % [at, i + 1])
			for l: Label in _labels(tabs[i]):
				check(l.get_visible_line_count() == l.get_line_count() and tabs[i].get_global_rect().grow(1.0).encloses(l.get_global_rect()), "%s: \"%s\" is whole in its tab" % [at, l.text])
			if i > 0: check(tabs[i].get_global_rect().position.x >= tabs[i - 1].get_global_rect().end.x, "%s: tabs %d and %d stand apart" % [at, i, i + 1])
		await _draws_clean(at + ", the desk")


# ---------------------------------------------------------------- 2: the teaching cards

# The tip options in memory only: nothing seen, nothing off.
func _fresh_tips() -> void:
	Tips._opts = {"tips": {"start": true, "turns": true}, "tipsOff": false}
	Tips._opts_loaded = true
	Tips._opts_migrate = false
	ui.teaching._dismiss("test", false)
	ui.teaching.screen = ""
	ui.teaching.shown_on_screen = false
	ui.teaching.disabled = false


func _read(id: String) -> bool:
	return Tips.load_opts()["tips"].has(id)


func _strip() -> Control:
	var found := ui.page_box.find_children("HunterStrip", "", true, false).filter(func(n: Control) -> bool: return n.is_visible_in_tree() and not n.is_queued_for_deletion())
	return found[0] if found.size() == 1 else null


# A new visit to the map, with the Hunter quiet or one jump from meeting the fleet. Each visit may open one card.
func _map(strike: bool, battles := 0) -> void:
	if ui.teaching.current == "": ui.teaching.screen = ""
	C.RUN["hunterStrike"] = strike
	C.RUN["stats"]["battles"] = battles
	C.mapScreen()
	C.modal_d = null
	ui._dirty = true
	await _frames()


func _tips() -> void:
	await _resize(SIZES[2], 1.0)
	_new_run()
	_fresh_tips()
	await _map(false)
	check(ui.teaching.current == "c_map", "a first map opens the map card (%s)" % ui.teaching.current)
	# "Got it" after a win: the clock is not on screen yet, so its card waits.
	await _map(false, 1)
	ui.teaching._action("tip_ok", "c_map")
	await _frames()
	check(_strip() == null and ui.teaching.current == "" and _read("c_map"), "Got it with no Hunter strip leaves the clock card waiting (%s)" % ui.teaching.current)
	await _map(false, 2)
	check(_strip() == null and ui.teaching.current == "" and not _read("c_clock"), "wins alone never teach a clock that is not on screen (%s)" % ui.teaching.current)
	await _map(true, 0)
	check(_strip() != null and not ui.hunter_strip_shown() and ui.teaching.current == "", "the name can precede the clock and its lesson")
	await _map(true, 2)
	check(_strip() != null and ui.hunter_strip_shown() and ui.teaching.current == "c_clock", "the bar brings the clock card (%s)" % ui.teaching.current)
	ui.teaching._action("tip_ok", "c_clock")
	check(_read("c_clock"), "Got it reads the clock card")
	# The strip and both cards together: Got it on the first brings the second.
	_fresh_tips()
	await _map(true, 1)
	check(ui.teaching.current == "c_map", "the map card is still first")
	ui.teaching._action("tip_ok", "c_map")
	await _frames()
	check(ui.teaching.current == "c_clock", "Got it with the strip on screen goes on to the clock (%s)" % ui.teaching.current)
	# M4: the first jump is as good as "Got it". Leaving the map any other way is not.
	_new_run()
	_fresh_tips()
	await _map(false)
	C.act("fleetScreen")
	await _frames()
	check(ui.teaching.current == "" and not _read("c_map"), "the Fleet page is not a jump: the map card is still unread")
	await _map(false)
	check(ui.teaching.current == "c_map", "and it comes back")
	C.act("enterNode", C.availableNodes()[0])
	await _frames()
	check(C.jt(C.RUN["pos"]) and ui.teaching.current != "c_map" and _read("c_map"), "the first jump reads the map card (%s)" % ui.teaching.current)
	await _map(true, 1)
	check(_strip() != null and ui.teaching.current == "c_clock", "the next map with the strip teaches the clock, with no Got it pressed (%s)" % ui.teaching.current)
	# With tips off nothing is written for the player.
	_new_run()
	_fresh_tips()
	Tips._opts["tipsOff"] = true
	await _map(false)
	C.act("enterNode", C.availableNodes()[0])
	await _frames()
	check(ui.teaching.current == "" and not _read("c_map"), "tips off: a jump marks no card")
	_fresh_tips()
	ui.teaching.disabled = true


# ---------------------------------------------------------------- 4: abandon, by its real keys

func _abandon() -> void:
	await _resize(SIZES[2], 1.0)
	for keys: Array in [[KEY_ENTER], [KEY_SPACE], [KEY_ESCAPE], [KEY_TAB, KEY_ENTER], [KEY_TAB, KEY_SPACE]]:
		_new_run()
		C.RUN["stats"] = {"battles": 4, "elites": 1, "bosses": 0, "kills": 12, "lost": 1}
		C.SAVED_RUN = C.clone(C.RUN)
		C.RUN = null
		var renown := float(C.META["renown"])
		var mastery := float(C.z0(C.META["mastery"].get("vex")))
		var tag := " then ".join(PackedStringArray(keys.map(func(code: Key) -> String: return OS.get_keycode_string(code))))
		await _desk()
		check(C.modal_d != null and C.modal_d["kind"] == "abandon", tag + ": New Run over a saved run asks first")
		var keep := _button(ui.modal_box, "closeModal")
		check(keep != null and keep.has_focus() and keep.text == "Keep It", tag + ": it opens on Keep It")
		for code: Key in keys: await _tap(code)
		if keys.size() == 1:
			check(C.modal_d == null and C.SAVED_RUN != null and float(C.META["renown"]) == renown, tag + " keeps the run")
		else:
			var go := _button(ui.modal_box, "abandonRun")
			check(go != null and go.has_focus() and C.SAVED_RUN != null and C.META["renown"] == renown, tag + ": a tap keeps the run")
			var hold := T3.hold_of(go)
			hold.manual = true
			for down in [true, false]:
				var key := InputEventKey.new()
				key.keycode = keys.back()
				key.physical_keycode = key.keycode
				key.pressed = down
				Input.parse_input_event(key)
				Input.flush_buffered_events()
				if down:
					for i in 50: hold.advance(0.02)
			check(C.SAVED_RUN == null and C.page["kind"] == "end", tag + " abandons it")
			check(float(C.META["renown"]) > renown and float(C.z0(C.META["mastery"].get("vex"))) > mastery, tag + ": the Renown and mastery it earned are kept, as the box says")


func _check_abandon(tag: String) -> void:
	_new_run()
	C.SAVED_RUN = C.clone(C.RUN)
	C.RUN = null
	await _desk()
	for words: String in ["ABANDON THE CURRENT RUN?", "This ends the run. You keep the Renown and mastery it earned.", "Hold Abandon Run to confirm."]:
		var found := _reading(ui.modal_box, words)
		_fits(found[0] if found.size() == 1 else null, "%s: \"%s\"" % [tag, words])
	var go := _button(ui.modal_box, "abandonRun")
	_fits(go, tag + ": the abandon button")
	_fits(_button(ui.modal_box, "closeModal"), tag + ": Keep It")
	check(go != null and go.text == "Abandon Run" and go.has_meta("destructive"), "%s: it reads Abandon Run and looks destructive" % tag)
	await _draws_clean(tag + ", the abandon question")
	C.modal_d = null
	C.SAVED_RUN = null


# ---------------------------------------------------------------- 3: the loadout

func _check_loadout(tag: String) -> void:
	_profile(0)
	await _desk()
	C.act("startRun")
	await _frames()
	var said := _labels(ui.page_box).map(func(l: Label) -> String: return l.text)
	check("CHOOSE ITS LOADOUT" in said and said.any(func(t: String) -> bool: return t.begins_with("One loadout for the whole ")), "%s: the page asks for a loadout" % tag)
	var go: Button = ui.page_box.find_child("LaunchButton", true, false)
	check(go.disabled and go.atr(go.text) == "Pick a Loadout to Launch", "%s: the button waits for a loadout (%s)" % [tag, go.atr(go.text)])
	# The cards' own names come from the tables (one is the "Spearhead Refit"); the page's own words are the ones checked.
	var names: Array = C.ASPECTS.values().map(func(a: Dictionary) -> String: return str(a["n"]))
	check(not said.any(func(t: String) -> bool: return t.to_lower().contains("refit") and t not in names) and not go.text.to_lower().contains("refit"), tag + ": the flagship page never calls the pick a refit")
	_fits(go, tag + ": the launch button")
	for l: Label in _labels(ui.page_box).filter(func(n: Label) -> bool: return n.text.to_lower().contains("loadout")): _fits(l, "%s: \"%s\"" % [tag, l.text.left(30)])
	await _draws_clean(tag + ", the flagship page")
	await _tap(KEY_ENTER)
	go = ui.page_box.find_child("LaunchButton", true, false)
	check(ui.aspect_pick != "" and not go.disabled and go.text.begins_with("Launch with "), "%s: Enter picks the highlighted loadout (%s)" % [tag, go.text])
	C.RUN = null
	C.SAVED_RUN = null


# ---------------------------------------------------------------- 4: How to Play

# The page's words in reading order. A long paragraph is several labels.
func _said() -> String:
	return " ".join(PackedStringArray(_labels(ui.page_box).map(func(l: Label) -> String: return l.text)))


func _check_help(tag: String) -> void:
	_profile(0)
	ui._help_topic = "The run"
	C.act("help")
	await _frames()
	var run_words := _said()
	check(run_words.contains("A lost hull is gone for the run. Its captain may escape and take your next ship.") and not run_words.contains("stays lost"), tag + ": help no longer says every captain is lost")
	var tab: Button = ui.page_box.find_child(CampaignUI._help_tab_name(TOPIC), true, false)
	check(tab != null and tab.text == TOPIC, tag + ": the topic has its button")
	if tab == null: return
	check(not CampaignUI.HELP.any(func(entry: Array) -> bool: return str(entry[1]).contains("flagship Refit")), "help calls the flagship's pick a loadout")
	tab.grab_focus()
	await _tap(KEY_ENTER)
	check(ui._help_topic == TOPIC, tag + ": Enter opens it")
	var body := _said()
	for words: String in ["forces a retreat. Your fleet lives. The run ends only when your last ship falls.", "A retreat costs each ship 10% hull, moves the Hunter clock and puts you back one stop. You cannot retreat from a sector flagship.",
			"One Hunter can meet you once in each sector.", "a full clock can bring that meeting forward.", "To abandon a run, choose Save and Quit, then New Run on the title screen. You keep the Renown and mastery"]:
		check(body.contains(words), "%s: the topic says \"%s\"" % [tag, words])
	for b: Button in ui.page_box.find_children("Help_*", "Button", true, false): _fits(b, "%s: topic %s" % [tag, b.text])
	for l: Label in _labels(ui.page_box): _fits(l, "%s: \"%s\"" % [tag, l.text.left(30)])
	await _draws_clean(tag + ", How to Play")


# ---------------------------------------------------------------- 5: no retreat from a sector flagship

func _flagship_stop() -> void:
	await _resize(SIZES[2], 1.0)
	_new_run()
	await _map(false)
	var boss: Dictionary = C.RUN["map"]["cols"].back()[0]
	var before := _state()
	for enc: String in ["rout", "ambush"]:
		boss["enc"] = enc
		var row := View.stop(C, boss)
		check(str(row["objective"]).ends_with(" " + NO_RETREAT) and str(row["objective"]).count(NO_RETREAT) == 1, "%s flagship: the route's words end with it: %s" % [enc, row["objective"]])
	boss.erase("enc")
	check(str(View.stop(C, boss)["objective"]).ends_with(" " + NO_RETREAT), "a flagship stop from an old save says it too")
	boss["enc"] = "rout"
	before = _state()
	# The stop card on the map, still a whole sector away.
	check(not C.availableNodes().has(boss["id"]), "the flagship is not the next jump")
	check(_card(boss).contains(NO_RETREAT), "the map's stop card says it from the first stop: " + _card(boss))
	for col: Array in C.RUN["map"]["cols"]:
		for n: Dictionary in col:
			if n["type"] != "boss": check(not JSON.stringify(View.stop(C, n)).contains(NO_RETREAT), "stop %s (%s) does not say it" % [n["id"], n["type"]])
	check(_state() == before, "reading the stops changes no run, profile or dice")
	boss["done"] = true
	check(not _card(boss).contains(NO_RETREAT), "a beaten flagship's card does not say it")
	boss.erase("done")
	# The rules agree: no retreat here, and a retreat everywhere else.
	for kind: String in ["battle", "elite", "boss"]:
		C.B = {"campaign": true, "cfg": {"kind": kind}}
		check(C.can_retreat() == (kind != "boss"), "rules: %s, retreat %s" % [kind, "is refused" if kind == "boss" else "is offered"])
	C.B = null
	# One jump away: the route row's hover and Route details say it too.
	var last: Dictionary = C.RUN["map"]["cols"][-2][0]
	C.RUN["pos"] = last["id"]
	last["done"] = true
	await _map(false, 3)
	check(ui._routes.size() == 1 and ui._routes[0]["id"] == boss["id"] and ui._detail_text(ui._routes[0]).contains(NO_RETREAT), "the route to the flagship says it")
	var details := ui._route_details()
	check(details.find_children("*", "Label", true, false).any(func(l: Label) -> bool: return l.text.contains(NO_RETREAT)), "Route details says it")
	details.free()


func _card(n: Dictionary) -> String:
	ui.map3d._fill_card(n)
	return "\n".join(PackedStringArray(ui.map3d.card_box.find_children("*", "Label", true, false).filter(func(l: Label) -> bool: return not l.is_queued_for_deletion()).map(func(l: Label) -> String: return l.text)))


# ---------------------------------------------------------------- 6: the map page

func _check_marks(legend: Control, tag: String) -> void:
	var said := _labels(legend).map(func(l: Label) -> String: return l.text)
	check(said.slice(-2) == ["Hunter", "Maybe"], "%s: the legend ends with both Hunter marks (%s)" % [tag, said])
	check(GS.STOP_WORDS.values().all(func(w: String) -> bool: return w in said) and said.size() == GS.STOP_WORDS.size() + 2, "%s: and still names every stop once" % tag)
	_fits(legend, tag + ": the legend")
	for l: Label in _labels(legend): _fits(l, "%s: legend \"%s\"" % [tag, l.text])
	var marks := legend.find_child("HunterMarks", true, false) as Control
	check(marks != null, tag + ": the two marks share one cell")
	if marks != null:
		var sure: Control = marks.find_child("HunterSure", true, false)
		var maybe: Control = marks.find_child("HunterMaybe", true, false)
		var row: Array = [sure, _reading(marks, "Hunter")[0], maybe, _reading(marks, "Maybe")[0]]
		for i in range(1, row.size()):
			check(row[i].get_global_rect().position.x >= row[i - 1].get_global_rect().end.x and absf(row[i].get_global_rect().get_center().y - row[0].get_global_rect().get_center().y) <= 2.0,
				"%s: solid, Hunter, hollow, Maybe stand in one line (%d)" % [tag, i])

func _check_map(tag: String) -> void:
	_new_run()
	await _map(true, 1)
	var links: Control = ui.page_box.find_child("MapLinks", true, false)
	var key := links.find_child("MapKey", true, false) as Button
	var legend := key.get_node("StopLegend") as Control
	_fits(key, tag + ": the key")
	if legend.is_visible_in_tree():
		_check_marks(legend, tag)
		check(key.get_global_rect().encloses(legend.get_global_rect()), tag + ": the marks belong to the key")
	else:
		check(key.text == "Map Key" and key.focus_mode == Control.FOCUS_ALL, tag + ": compact key")
	var column: Control = ui.page_box.find_child("OrdersSheet", true, false)
	var bar: Control = ui.page_box.find_child("MapStatusBar", true, false)
	_fits(bar, tag + ": the status bar")
	check(not bar.get_global_rect().intersects(links.get_global_rect()) and not key.get_global_rect().intersects(column.get_global_rect()), tag + ": the links clear the bar and column")
	var quits := links.find_children("SaveandQuit", "Button", true, false)
	check(quits.size() == 1 and quits[0].tooltip_text == "Your run is saved. Continue it from the title.", tag + ": Save and Quit says the run is kept")
	# The clock card and the strip it points at are both whole.
	_fresh_tips()
	Tips._opts["tips"]["c_map"] = true
	ui.render()
	await _frames(6)
	check(ui.teaching.current == "c_clock", "%s: the clock card is up (%s)" % [tag, ui.teaching.current])
	if ui.teaching.current == "c_clock":
		var card: Control = ui.teaching.hud.tipcard
		_fits(card, tag + ": the clock card")
		_fits(_strip(), tag + ": the Hunter strip")
		check(_strip() != null and not card.get_global_rect().intersects(_strip().get_global_rect()), tag + ": the card does not cover the Hunter strip")
		var clock: Control = ui.page_box.find_child("MapStatusBar", true, false).find_child("HunterClock", true, false)
		_fits(clock, tag + ": the clock")
		check(clock != null and not card.get_global_rect().intersects(clock.get_global_rect()), tag + ": the card clears the clock")
		ui.teaching._dismiss("test", false)
	ui.teaching.disabled = true
	await _draws_clean(tag + ", the map")


func _grid(size: Vector2i, scale: float) -> void:
	var tag := "%dx%d at %.2f" % [size.x, size.y, scale]
	await _resize(size, scale)
	await _check_desk(tag)
	await _check_loadout(tag)
	await _check_help(tag)
	await _check_abandon(tag)
	await _check_map(tag)


# ---------------------------------------------------------------- 2 and 6 together: a map card never covers the legend

func _check_card(id: String, tag: String) -> void:
	check(ui.teaching.current == id, "%s: %s is up (%s)" % [tag, id, ui.teaching.current])
	if ui.teaching.current != id: return
	var card: Control = ui.teaching.hud.tipcard
	var legend: Control = ui.page_box.find_child("MapKey", true, false)
	_fits(card, "%s: %s" % [tag, id])
	check(legend.is_visible_in_tree() and not card.get_global_rect().intersects(legend.get_global_rect()),
		"%s: %s keeps clear of the legend (%s, %s)" % [tag, id, card.get_global_rect(), legend.get_global_rect()])
	var links: Control = ui.page_box.find_child("MapLinks", true, false)
	check(not card.get_global_rect().intersects(links.get_global_rect()), "%s: %s keeps clear of the map links" % [tag, id])


func _map_cards() -> void:
	for who: Array in [["vex", "sunward"], ["matriarch", "chorus"]]:
		for size: Vector2i in CARD_SIZES:
			for scale: float in CARD_SCALES:
				var tag := "%s, %dx%d at %.2f" % [who[1], size.x, size.y, scale]
				await _resize(size, scale)
				_new_run(who[0], who[1])
				_fresh_tips()
				await _map(true, 1)
				_check_card("c_map", tag)
				ui.teaching._action("tip_ok", "c_map")
				await _frames()
				_check_card("c_clock", tag)
		# A card that is already up moves with the window, there and back.
		for size: Vector2i in [CARD_SIZES[0], CARD_SIZES[3], CARD_SIZES[2]]:
			await _resize(size, 1.3)
			_check_card("c_clock", "%s, resized to %dx%d" % [who[1], size.x, size.y])
		# Off the map there is no legend, so nothing holds the card down.
		check(ui.stop_legend_rect().has_area() if ui.has_method("stop_legend_rect") else false, who[1] + ": the page knows where its legend is")
		C.act("fleetScreen")
		await _frames()
		check(not ui.stop_legend_rect().has_area() if ui.has_method("stop_legend_rect") else false, who[1] + ": the Fleet page has no legend")
	ui.teaching._dismiss("test", false)
	ui.teaching.disabled = true


# The fit test must see a label cut short and one pushed off the window. It uses the desk's own RANGE label.
func _planted() -> void:
	await _resize(SIZES[1], 1.3)
	_profile(0)
	await _desk()
	var found := _reading(ui.page_box, "RANGE")
	check(found.size() == 1, "the plant has its label")
	if found.size() != 1: return
	var label: Label = found[0]
	check(_fault(label) == "", "the plant starts whole")
	label.text = "RANGE ".repeat(60)
	check(_fault(label) != "", "planted: a label longer than its room is caught")
	label.text = "RANGE"
	label.global_position.x = root.size.x - 20.0
	check(_fault(label) != "", "planted: a label off the window is caught")
