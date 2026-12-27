extends SceneTree
## Issue 4320 (Refs 4255; ruling R593): no button wears a letter or a named key, and Enter and Space confirm the same thing.
## Real screens, real key events, headless.
##   1. No button prints Enter, Space, Backspace, Esc, Tab or a letter: map, shipyard, every choice dialog, hold, briefing,
##      loss record, Career, rename dialog, pause menu, Settings, the F9 note and the battle console, both decks. The number
##      keys stay: 1 up on the choices and the armed gun's own. The keys are still on the hovers.
##   2. Outside battle Enter, the number pad's Enter and Space each jump, buy and take a choice.
##      In the shipyard only the order the keyboard holds names Enter or Space on its hover, also on a hover already open.
##   3. Space typed in a name or a note is a letter there: it confirms nothing and ends no ship.
##   4. The stop's name stands alone on the map, at 1920x1080 and 2560x1440, at 1.0, 1.15 and 1.3.
##   5. In battle each key plays a planned move, a shot, a ram and an armed Command, and hurries an enemy turn. With nothing
##      planned Space and G end the ship and Enter does not. A second Space within half a second never ends the next one.
##   6. Issue 4328: a highlighted map button takes its own Enter and Space and never jumps; a numbered battle choice follows
##      the number it prints, whatever the weapon keys are; Space just after an armed Command runs out ends no ship.
## Run: godot --headless --path godot --script res://ui/test/keycap_trim_4320_check.gd -- map|screens|battle  (none: all three)

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const View := preload("res://campaign/campaign_view.gd")
const Story := preload("res://story/story.gd")
const PauseMenu := preload("res://ui/pause_menu.gd")
const Notes := preload("res://ui/playtest_notes.gd")
const BattleScene := preload("res://scenes/battle/battle.tscn")
const KeyBindings := preload("res://ui/theme/key_bindings.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const SIZES := [Vector2i(1920, 1080), Vector2i(2560, 1440)]
const SCALES := [1.0, 1.15, 1.3]
const SCRATCH_PREFS := "user://keycap_trim_4320_check.json"
const NAMED := ["enter", "return", "space", "spacebar", "backspace", "bksp", "esc", "escape", "tab", "delete", "ctrl+enter"]
const CONFIRMS := [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]
const GONE := "your fleet is here"

# what the pause menu asks of the game that holds it
class Host extends Node:
	var settings := {"reduce_motion": true}
	var playtest_notes = null
	func _note_up() -> bool:
		return false

var C: Campaign
var ui: CampaignUI
var story: Node
var b   # the battle
var checks := 0
var fails := 0


func _init() -> void:
	CampaignUI.prefs_path = SCRATCH_PREFS
	Guard.arm(self, "keycap_trim_4320_check", 420.0)
	_run.call_deferred()


func _finalize() -> void:
	if FileAccess.file_exists(SCRATCH_PREFS):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SCRATCH_PREFS))


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		print("FAIL: " + what)


func _frames(n := 4) -> void:
	for _i in n:
		await process_frame


func _tap(code: Key, settle := 5) -> void:
	for down: bool in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.unicode = 32 if code == KEY_SPACE else 0
		e.pressed = down
		root.push_input(e, true)
		await process_frame
	await _frames(settle)


func _name(code: Key) -> String:
	return OS.get_keycode_string(code)


# ---------------------------------------------------------------- the sweep

# Whether these words on a button are a key: a named one or a single letter, alone, in brackets or after a double space.
static func _is_key(words: String) -> bool:
	var said := words.strip_edges()
	if said.to_lower() in NAMED or (said.length() == 1 and said.to_upper() != said.to_lower()):
		return true
	for part: String in [said.get_slice("(", 1).get_slice(")", 0) if said.contains("(") else "", said.get_slice("  ", said.get_slice_count("  ") - 1) if said.contains("  ") else "",
			said.get_slice("[", 1).get_slice("]", 0) if said.contains("[") else ""]:
		var one := part.strip_edges()
		if one.to_lower() in NAMED or (one.length() == 1 and one.to_upper() != one.to_lower()):
			return true
	return false


func _buttons(top: Node) -> Array:
	return top.find_children("*", "BaseButton", true, false).filter(func(n): return n.is_visible_in_tree() and not n.is_queued_for_deletion())


# Every word on the buttons under top that names a key, as "button: word".
func _worn(top: Node) -> Array:
	var out := []
	for button: BaseButton in _buttons(top):
		var words := [button.text] if button is Button else []
		for l in button.find_children("*", "Label", true, false):
			if l.is_visible_in_tree():
				words.append(l.text)
		for w: String in words:
			if _is_key(w):
				out.append("%s: %s" % [button.name, w])
	return out


func _bare(top: Node, at: String, least := 1) -> void:
	var worn := _worn(top)
	check(_buttons(top).size() >= least, "%s: it has buttons to read (%d)" % [at, _buttons(top).size()])
	check(worn.is_empty(), "%s: no button wears a letter or a named key (%s)" % [at, str(worn)])


func _tips(top: Node) -> String:
	return "\n".join(_buttons(top).map(func(n): return n.tooltip_text))


# The digits printed under top, in order down the tree.
func _digits(top: Node) -> Array:
	return top.find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree() and l.text.length() == 1 and l.text.is_valid_int()).map(func(l): return int(l.text))


# The sweep itself must see each way a key was once printed, and let the numbers and the plain words by.
func _check_sweep() -> void:
	for bad: String in ["Enter", " Esc ", "C", "Cancel (Esc)", "Save Note (Ctrl+Enter)", "Close  Esc", "Command [C]", "Bksp"]:
		check(_is_key(bad), "the sweep sees \"%s\"" % bad)
	for good: String in ["1", "6", "Back", "Jump", "Take Rite", "Buy (2 left)", "Compare: On", "Escort", "Oath Lance  F6"]:
		check(not _is_key(good), "the sweep lets \"%s\" by" % good)
	var host := Control.new()
	root.add_child(host)
	var capped := Button.new()
	capped.text = "Back"
	capped.add_child(T3.keycap("Esc", 1.0))
	host.add_child(capped)
	await _frames(1)
	check(_worn(host).size() == 1, "the sweep sees a keycap inside a button")
	host.free()


# ---------------------------------------------------------------- the campaign

func _open_ui() -> void:
	ui = CampaignUI.new()
	ui.use_3d_map = true
	root.add_child(ui)
	story = Story.new()
	story.name = "Story"
	story.C = C
	story.career.persist = false
	root.add_child(story)
	ui.bind(C)
	ui.teaching.disabled = true
	await _frames()


func _new_run(run_seed := 4320) -> void:
	C.META = C.defaultMeta()
	C.META["admirals"]["vex"] = true
	C.META["opts"]["playtestAll"] = false
	C.seed_rng(run_seed)
	C.newRun("vex", "sunward")
	C.RUN["credits"] = 999
	C.modal_d = null


func _state() -> String:
	return C.save_text() + str(C.rng.rng_s) + str(C.UID)


func _resize(size: Vector2i, scale: float) -> void:
	root.size = size
	UiScale.set_player(scale)
	ui._rescale()
	await _frames()


func _stand_at(col: int) -> void:
	var stop: Dictionary = C.RUN["map"]["cols"][col][0]
	C.RUN["pos"] = stop["id"]
	stop["done"] = 1
	C.mapScreen()
	ui.render()
	await _frames()
	var t0 := Time.get_ticks_msec()
	while ui.map3d.loading and Time.get_ticks_msec() - t0 < 60000:
		await process_frame
	ui.map3d._settle_arrival()
	await _frames(8)


func _all_words(top: Node) -> String:
	return " ".join(top.find_children("*", "Label", true, false).map(func(l): return l.text)).to_lower()


func _check_map() -> void:
	for size: Vector2i in SIZES:
		for scale: float in SCALES:
			await _resize(size, scale)
			_new_run(101)
			await _stand_at(1)
			var at := "%dx%d at %.2f, map" % [size.x, size.y, scale]
			_bare(ui, at, 4)
			check(not _all_words(ui).contains(GONE), at + ": nothing says the fleet is here")
			var words: Rect2 = ui.map3d.here_caption_rect
			var line := GS.sheet_medium().get_string_size(View.here_name(C), HORIZONTAL_ALIGNMENT_LEFT, -1, int(21 * ui.k))
			var held: Rect2 = ui.map3d.place_marks.get("here", Rect2())
			check(words.has_area() and absf(words.size.x - line.x) <= 2.0 and words.size.y <= line.y + 1.0, "%s: the stop's name stands alone on one line (%s for %s)" % [at, words, line])
			check(held.has_area() and not words.intersects(held) and not ui.map3d.mark_corners(ui.k).any(func(q): return q.intersects(words)), "%s: clear of its ivory brackets (%s, %s)" % [at, words, held])
			check(not ui.map3d._icon_hits.values().any(func(r): return r.intersects(words)) and not ui.map3d._caption_hits.values().any(func(r): return r.intersects(words)),
				"%s: and of every icon and every other name (%s)" % [at, words])
			var bar: Control = ui.page_box.find_child("MapStatusBar", true, false)
			check(bar != null and bar in ui.map3d.chrome, at + ": the status bar keeps the stop name clear")
			check(Rect2(Vector2.ZERO, Vector2(size)).encloses(words) and not ui.map3d.chrome.any(func(c): return c.is_visible_in_tree() and c.get_global_rect().intersects(words)),
				"%s: whole, and clear of the page's controls (%s)" % [at, words])
	await _resize(SIZES[0], 1.0)
	# a digit picks a route, and each of the three keys jumps to it
	for key: Key in CONFIRMS:
		_new_run(101)
		await _stand_at(1)
		await _tap(KEY_1)
		check(ui.picked != "", "map: 1 picks the first route")
		var to: String = str(ui.picked)
		await _tap(key)
		await _frames(4)
		check(ui.map3d._flight_id == to or ui.map3d._queued_jump or str(C.RUN.get("pos")) == to or str(C.RUN.get("curNode")) == to or C.modal_d != null, "map: %s jumps to it (%s)" % [_name(key), to])
		await _tap(KEY_SPACE)   # Space also skips the flight
		await _frames(10)
	await _check_map_focus()


func _jumping() -> bool:
	return ui.map3d._flight_id != "" or ui.map3d._queued_jump or bool(ui.map3d.get("_flying")) or C.RUN.get("curNode") != null or C.modal_d != null


func _map_button(named: String) -> Button:
	var found := ui.find_child(named, true, false)
	var b: Button = found if found is Button else (found.get_meta("button", null) if found != null else null)
	check(b != null and b.is_visible_in_tree() and not b.disabled, "map: %s is there to press" % named)
	if b != null:
		b.grab_focus()
	return b


# Issue 4328: what the keyboard has highlighted is what Enter and Space press.
func _check_map_focus() -> void:
	for key: Key in CONFIRMS:
		var at := "map, %s on a highlighted" % _name(key)
		for named: String in ["MapKey", "FleetRefits", "HideFleet"]:
			_new_run(101)
			await _stand_at(1)
			await _tap(KEY_1)
			var fold: bool = ui.fleet_hidden
			check(not _jumping() and ui.picked != "", "%s %s: a route is picked and nothing flies yet" % [at, named])
			if _map_button(named) == null:
				continue
			await _tap(key, 8)
			check(not _jumping(), "%s %s: it does not jump" % [at, named])
			match named:
				"MapKey":
					check(ui._overlay == "key", "%s Map Key opens the map key (%s)" % [at, ui._overlay])
					ui._close_overlay()
				"FleetRefits":
					check(C.page.get("kind") == "fleet", "%s Refits opens the fleet (%s)" % [at, C.page.get("kind")])
				"HideFleet":
					check(ui.fleet_hidden != fold, "%s Hide Fleet folds the fleet" % at)
					ui._store_fleet_hidden(fold)
		# the Jump button and a route's own row still fly
		for named: String in ["JumpAction", "Route1"]:
			_new_run(101)
			await _stand_at(1)
			await _tap(KEY_1)
			if _map_button(named) == null:
				continue
			await _tap(key)
			check(_jumping(), "%s %s: it jumps" % [at, named])
			await _tap(KEY_SPACE)
	# a number pressed after a toolbar button takes the keyboard with it, also for the route already picked
	for again: bool in [false, true]:
		_new_run(101)
		await _stand_at(1)
		if again:
			await _tap(KEY_1)
		if _map_button("MapKey") != null:
			await _tap(KEY_1)
			await _tap(KEY_ENTER)
			check(ui._overlay == "" and _jumping(), "map: Map Key highlighted, then 1, then Enter flies route 1 (%s)" % ("picked before" if again else "a new pick"))
		await _tap(KEY_SPACE)


func _yard() -> Yard:
	C.shipyardScreen({"id": "SY-4320", "type": "shipyard", "col": 1})
	ui.render()
	await _frames(8)
	for child in ui.page_box.get_children():
		if child is Yard and not child.is_queued_for_deletion():
			return child
	return null


func _check_yard() -> void:
	_new_run()
	var yard := await _yard()
	check(yard != null, "the shipyard opens")
	if yard == null:
		return
	for tab: String in ["broker", "drydock"]:
		yard._set_tab(tab)
		if tab == "drydock":
			var fit := yard._offers.hexes.filter(func(b): return not b.disabled and C.canFitModule(yard.selected, b.get_meta("offer_hex", {}).get("mod")))
			check(not fit.is_empty(), "a compatible refit is available")
			fit[0].pressed.emit()
		await _frames(6)
		var orders := _buttons(yard).filter(func(n): return n.get_meta("press_act", "") in Yard.PURCHASES and not n.disabled)
		check(orders.size() >= 2, "shipyard, %s: orders are on sale (%d)" % [tab, orders.size()])
		for o in orders.slice(0, 2):
			o.grab_focus()
			await _frames(2)
			_bare(yard, "shipyard, %s, an order picked" % tab)
			var named := _buttons(yard).filter(func(n): return n.tooltip_text.contains("Enter or Space"))
			check(named == [o] and (o.tooltip_text.contains(" for ") if tab == "broker" else o.tooltip_text.begins_with(o.text)), "shipyard, %s: only the picked order's hover names Enter and Space (%s)" % [tab, str(named.map(func(n): return n.tooltip_text))])
	_bare(ui, "shipyard", 6)
	await _check_open_hover(yard)
	for key: Key in CONFIRMS:
		_new_run()
		C.RUN["cpCap"] = 90
		yard = await _yard()
		yard._set_tab("broker")
		await _frames(6)
		var orders := _buttons(yard).filter(func(n): return n.get_meta("press_act", "") == "buyHull" and not n.disabled)
		check(not orders.is_empty(), "shipyard: a hull is for sale")
		if orders.is_empty():
			continue
		var ships: int = C.RUN["fleet"].size()
		orders[0].grab_focus()
		await _tap(key)
		check(C.RUN["fleet"].size() == ships + 1 and int(C.RUN["credits"]) < 999, "shipyard: %s buys the picked hull, once (%d ships, was %d)" % [_name(key), C.RUN["fleet"].size(), ships])


# The hover on screen, as drawn. When the keyboard leaves its order, a hover already open closes instead of naming keys that
# would now buy another one, and the next move of the mouse opens it with the right words.
func _check_open_hover(yard: Yard) -> void:
	yard._set_tab("broker")
	await _frames(6)
	var hulls := _buttons(yard).filter(func(n): return n.get_meta("press_act", "") == "buyHull" and not n.disabled)
	check(hulls.size() >= 2, "shipyard hover: two hulls are on sale (%d)" % hulls.size())
	if hulls.size() < 2:
		return
	var delay := float(ProjectSettings.get_setting("gui/timers/tooltip_delay_sec", 0.5)) + 0.3
	for held: int in [0, 1]:   # the pointer on the first hull, the keyboard on it and then on the other
		var told := "shipyard hover, the keyboard %s the order pointed at" % ("on" if held == 0 else "off")
		await _hover(Vector2(2, 2))
		hulls[held].grab_focus()
		await _hover(hulls[0].get_global_rect().get_center())
		await create_timer(delay).timeout
		check(_open_words(hulls[0]) == [hulls[0].tooltip_text] and hulls[0].tooltip_text.contains("Enter or Space") == (held == 0), "%s: it reads %s" % [told, str(_open_words(hulls[0]))])
		hulls[1 - held].grab_focus()
		await _frames(3)
		check(_open_words(hulls[0]).is_empty(), "%s: moving the keyboard closes the old words (%s)" % [told, str(_open_words(hulls[0]))])
		await _hover(hulls[0].get_global_rect().get_center() + Vector2(4, 2))
		await create_timer(delay).timeout
		check(_open_words(hulls[0]) == [hulls[0].tooltip_text] and hulls[0].tooltip_text.contains("Enter or Space") == (held == 1), "%s: then it reads %s" % [told, str(_open_words(hulls[0]))])
	await _hover(Vector2(2, 2))


func _open_words(b: Button) -> Array:
	var words := []
	for up in b.get_children(true):
		if up is Popup and up.visible:
			words.append_array(up.find_children("*", "Label", true, false).map(func(l): return l.text))
	return words


func _hover(at: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = at
	e.global_position = at
	root.push_input(e, true)
	await _frames(3)


func _dialog() -> Control:
	for n in ui.modal_box.find_children("CampaignDialog*", "", true, false):
		if not n.is_queued_for_deletion() and n.is_visible_in_tree():
			return n
	return null


func _open_event() -> void:
	for ev: Dictionary in C.EVENTS:
		if ev["o"].size() >= 2 and ev["o"].slice(0, 2).all(func(o): return C.eventOptOk(o) and o.get("r") is Dictionary and not C.jt(o["r"].get("fight"))):
			C.show_event(ev)
			return


func _open_protocols() -> void:
	C.RUN["reward"] = {"kind": "elite", "stage": "pick", "rw": {"k": "boon", "p": "star", "min": 1}}
	C.resumeReward()


func _open_refits() -> void:
	C.W["modOffer"] = ["prow", "cogitator"]
	C.show_modal("mod", {"opts": ["prow", "cogitator"]}, [["takeMod", "prow", 1], ["takeMod", "cogitator", 1]])


func _open_salvage() -> void:
	var node: Dictionary = C.RUN["map"]["cols"][0][0]
	node["rw"] = {"k": "cred"}
	C.RUN["pos"] = node["id"]
	C.RUN["curNode"] = node["id"]
	C.rewardFlow({"cfg": {"kind": "battle", "node": node["id"]}, "kills": 2, "rounds": 4, "lost": [], "xp": [],
		"wrecks": [{"name": "Cinder Tooth", "tpl": "c_reaver", "fac": "hullbreakers", "cp": 2, "cause": "blast", "wk": ["battery"]},
			{"name": "Rust Prayer", "tpl": "c_raider", "fac": "hullbreakers", "cp": 1, "cause": "blast", "wk": ["battery"]}]})


func _check_dialogs() -> void:
	for open: Array in [["briefing", C.introModal, 0], ["event", _open_event, 2], ["protocols", _open_protocols, 3], ["refits", _open_refits, 2], ["salvage", _open_salvage, 2]]:
		for key: Key in CONFIRMS:
			var at := "%s, %s" % [open[0], _name(key)]
			_new_run(5)
			C.mapScreen()
			await _frames()
			open[1].call()
			await _frames(6)
			var opened = C.modal_d
			var box := _dialog()
			check(box != null, at + ": it opens")
			if box == null:
				continue
			_bare(box, at)
			if open[2] > 0:
				var seen := _digits(box)
				check(range(1, open[2] + 1).all(func(i): return i in seen), "%s: its choices keep their numbers (%s)" % [at, str(seen)])
				await _tap(KEY_2)
			await _tap(key)
			check(not is_same(C.modal_d, opened), at + ": the key takes what is lit")
	_new_run(5)
	C.RUN["inventory"] = ["prow", "auspex"]
	C.mapScreen()
	await _frames()
	for act: String in ["showFleet", "help"]:
		if C.has_method("fleetScreen") and act == "showFleet":
			C.fleetScreen("map")
		elif act == "help":
			C.helpScreen()
		ui.render()
		await _frames(6)
		_bare(ui, "the %s page" % ("fleet" if act == "showFleet" else "help"))
	C.modal_d = null


# ---------------------------------------------------------------- Career, the pause menu, the note and the rename

func _check_windows() -> void:
	_new_run()
	C.mapScreen()
	await _frames()
	var career = story.open_career()
	await _frames(6)
	for tab: String in ["records", "medals", "story"]:
		if career.tab_row.has_node(tab):
			career.set_tab(tab)
			await _frames(3)
			_bare(career, "Career, " + tab, 3)
	check(_tips(career).contains("(Esc)"), "Career: Esc is on the Close button's hover")
	await _tap(KEY_ESCAPE)
	check(not is_instance_valid(career) or career.is_queued_for_deletion(), "Career: Esc still closes it")

	# a name being typed owns its Space
	story.open_rename()
	await _frames(6)
	var dialogs := root.find_children("*", "LineEdit", true, false).filter(func(e): return e.is_visible_in_tree())
	check(dialogs.size() == 1 and dialogs[0].has_focus(), "rename: the box has the keyboard")
	if dialogs.size() == 1:
		var edit: LineEdit = dialogs[0]
		var asked: Node = edit
		while asked.get_script() == null:
			asked = asked.get_parent()
		_bare(asked, "rename", 2)
		check(_tips(asked).contains("(Esc)"), "rename: Esc is on the hover")
		var before := _state()
		edit.text = "Dawn"
		edit.caret_column = 4
		await _tap(KEY_SPACE)
		check(is_instance_valid(edit) and edit.is_visible_in_tree() and edit.text == "Dawn " and edit.has_focus(), "rename: Space types a space and saves nothing (\"%s\")" % (edit.text if is_instance_valid(edit) else "closed"))
		check(_state() == before, "rename: and nothing behind the dialog hears it")
		await _tap(KEY_ESCAPE)
	check(root.find_children("*", "LineEdit", true, false).filter(func(e): return e.is_visible_in_tree()).is_empty(), "rename: Esc still closes it")

	var host := Host.new()
	root.add_child(host)
	var menu: PauseMenu = PauseMenu.open(host, {"has": {}, "topics": {}})
	await _frames(4)
	_bare(menu, "pause menu", 3)
	check(menu.button("Resume") != null and menu.button("Resume").tooltip_text == "Resume (Esc)", "pause menu: Resume names Esc on its hover")
	await _tap(KEY_ESCAPE)
	check(not is_instance_valid(menu) or menu.is_queued_for_deletion(), "pause menu: Esc still resumes")
	host.queue_free()
	await _frames(2)


func _check_note(where: String) -> void:
	var notes = Notes.new()
	root.add_child(notes)
	await _frames(2)
	notes.open_note()
	for i in 60:
		await process_frame
		if notes.is_modal_open() and notes.get_text_edit() != null and notes.get_text_edit().has_focus():
			break
	var box: TextEdit = notes.get_text_edit()
	check(box != null and box.has_focus(), where + ": the note has the keyboard")
	if box != null:
		_bare(notes, where + ", note", 2)
		check(_tips(notes).contains("Cancel (Esc)") and _tips(notes).contains("Save Note (Ctrl+Enter)"), where + ": the note's keys are on its hovers")
		var before: String = JSON.stringify(b.api.view())
		box.text = "a"
		box.set_caret_column(1)
		await _tap(KEY_SPACE)
		check(box.text == "a " and box.has_focus(), "%s: Space types a space in the note (\"%s\")" % [where, box.text])
		check(b.batches.is_empty() and not b.busy and JSON.stringify(b.api.view()) == before, where + ": and ends no ship behind it")
	notes.cancel_note()
	await _frames(3)
	notes.free()


# ---------------------------------------------------------------- the battle

func _idle() -> bool:
	return b.api != null and not b.warming and not b.busy and not b.thinking and b.batches.is_empty() and b.api.phase == "player" and not b._threat_busy


func _wait_idle(ms := 30000) -> void:
	var t0 := Time.get_ticks_msec()
	var still := 0
	while still < 10 and Time.get_ticks_msec() - t0 < ms:
		await process_frame
		still = still + 1 if _idle() else 0


# Ship to ship: the last enemy stands `distance` hexes ahead of the first ship, which is up.
# A new battle drops an order that is still held, so no volley is left in the air behind it.
func _face_off(distance := 2) -> String:
	b.start_default()
	b.hold = false
	await _wait_idle()
	var R = b.api.R
	var ship = R.caps("player")[0]
	var foes: Array = R.caps("enemy")
	for foe in foes.slice(1):
		foe["dead"] = true
	R.B["terrain"].clear()
	var dir: Array = R.DIRS[int(ship.facing)]
	foes[0].q = ship.q + distance * dir[0]
	foes[0].r = ship.r + distance * dir[1]
	b.api.version += 1   # the ships moved: nothing worked out before this is true now
	b.V = b.api.view()
	b._index_view()
	b.select(ship.id, "roster")
	await _wait_idle()
	b.handed_t = -1.0
	return str(foes[0].id)


func _click(q: int, r: int) -> void:
	b.hover = Vector2i(q, r)
	b._on_click()


func _events() -> Array:
	return b.batches[0]["events"] if b.batches.size() == 1 else []


# One key press with the playback held, so the order it gave can be read.
func _order(key: Key) -> Array:
	b.hold = true
	await _tap(key, 0)
	for i in 120:
		if not b.batches.is_empty():
			break
		await process_frame
	return _events()


func _step() -> Vector2i:
	for k in b.reach_map:
		var st: Dictionary = b.reach_map[k]
		var me: Dictionary = b.VU[b.sel]
		if (int(st.q) != int(me.q) or int(st.r) != int(me.r)) and b._unit_at(int(st.q), int(st.r)).is_empty():
			return Vector2i(int(st.q), int(st.r))
	return Vector2i(99999, 99999)


func _check_console(tag: String) -> void:
	# Issue 4830: the live deck, then the old one in both its forms until D6.
	for form: String in ["live", "full", "compact"]:
		var L = b.hud.ledger
		var live := form == "live"
		L.range_deck = live
		b.hud.set_deck_collapsed(form == "compact")
		L.mark()
		L.ensure_layout()
		await _frames(1)
		var at := "battle, %s, %s deck" % [tag, form]
		var worn: Array = L.items.filter(func(it): return str(it.t).to_lower().strip_edges() in NAMED or str(it.role) in ["key", "keys", "menu_key"] and not str(it.t).is_valid_int()).map(func(it): return it.t)
		check(worn.is_empty() and not L.items.any(func(it): return str(it.role) == "action" and _is_key(str(it.t))), "%s: no letter or named key on any button (%s)" % [at, str(worn)])
		for pair: Array in [["end", "(Space or G)"], ["next", "Tab"], ["brace", "(B)"], ["confirm", "(Enter or Space)"], ["undo", "(Backspace)"], ["cancel", "(Esc)"]]:
			for hit: Dictionary in L.hits.filter(func(x): return x.act == pair[0]):
				check(str(hit.tip).contains(pair[1]), "%s: %s keeps its key on the hover (%s)" % [at, pair[0], hit.tip])
		var pills: Array = L.items.filter(func(it): return str(it.role) == "key").map(func(it): return str(it.t))
		check(pills == ([str(b.armed + 1)] if b.armed >= 0 and b._card_info().get("armed", {}) != {} else []), "%s: an armed gun shows its number, and only that (%s)" % [at, str(pills)])
		if live:
			var digits: Array = L.items.filter(func(it): return str(it.role) == "gun_key").map(func(it): return str(it.t))
			check(digits == range(1, digits.size() + 1).map(func(i): return str(i)) and digits.size() == mini(6, L.ship.weapons.size()), "%s: the guns wear 1 to 6 and nothing else (%s)" % [at, digits])
			check(L.items.all(func(it): return str(it.t).length() != 1 or str(it.t).is_valid_int()), at + ": no word on the deck is one letter")
			var turns: Array = L.marks.filter(func(m): return m.k == "order" and str(m.icon) in ["turn_left", "turn_right"])
			check(b.VU[b.sel].get("squadron", false) or turns.size() == 2 and turns.all(func(m): return str(L.hits[m.hit].tip).begins_with("Turn ")) and L.items.any(func(it): return it.t == "Turn" and str(it.role) == "deck_word"),
				"%s: two arrows with the word Turn between them, each one's whole order on its hover (%d)" % [at, turns.size()])
		elif form == "full":
			check(["Turn Left", "Turn Right"].all(func(w): return L.items.any(func(it): return str(it.t) == w)) or b.VU[b.sel].get("squadron", false), at + ": the turn orders read as whole words, never as a letter")
	b.hud.set_deck_collapsed(false)
	b.hud.ledger.range_deck = true
	b.hud.ledger.mark()


func _check_battle() -> void:
	KeyBindings.reset_all()
	b = BattleScene.instantiate()
	b.tips_off = true
	b.external = true
	root.add_child(b)
	b.args["scenario"] = "s1"
	b.args["seed"] = 1001
	b.start_default()
	await _wait_idle(120000)
	check(_idle(), "the battle reaches the player's turn")
	if not _idle():
		return
	var ship: String = b.sel
	await _check_console("nothing planned")
	await _check_note("battle")

	# nothing planned: Enter ends nothing, Space and G end the ship
	b.handed_t = -1.0
	await _tap(KEY_ENTER)
	check(not b.api.unit(ship).get("activated", false) and b.batches.is_empty() and not b.busy, "battle, nothing planned: Enter ends no ship")
	for key: Key in [KEY_SPACE, KEY_G]:
		await _face_off(6)
		ship = b.sel
		await _order(key)
		check(bool(b.api.unit(ship).get("activated", false)), "battle, nothing planned: %s ends the ship" % _name(key))
		b.hold = false
		await _wait_idle()

	_check_choice_digits()
	await _check_late_command()

	# just handed over, a second tap of the same key is not an order
	await _face_off(6)
	ship = b.sel
	b.handed_t = Time.get_ticks_msec() / 1000.0
	b._on_key(KEY_SPACE)
	check(not bool(b.api.unit(ship).get("activated", false)) and b.batches.is_empty(), "battle: a Space inside the half second after a hand-over ends no ship")

	for key: Key in [KEY_ENTER, KEY_SPACE]:
		var at := "battle, %s" % _name(key)
		# a move
		var foe := await _face_off(6)
		ship = b.sel
		var spot := _step()
		_click(spot.x, spot.y)
		await _wait_idle()
		check(b.plan != null, at + ": a blue hex plans a move")
		await _check_console("a move planned")
		var events := await _order(key)
		check(events.any(func(e): return e.t == "move" and e.unit == ship) and b.plan == null, at + ": it plays the planned move")
		# the double tap: the ship still has its guns, so a second press right away must not end it
		b.hold = false
		await _wait_idle()
		b.handed_t = maxf(b.handed_t, Time.get_ticks_msec() / 1000.0 - 0.1)
		var acted: bool = b.api.unit(ship).get("activated", false)
		b._on_key(KEY_SPACE)
		check(bool(b.api.unit(ship).get("activated", false)) == acted, at + ": a double tap does not end the ship as well")

		# a shot
		foe = await _face_off(2)
		ship = b.sel
		_click(int(b.VU[foe].q), int(b.VU[foe].r))
		await _wait_idle()
		check(b.target == foe, at + ": a click aims at the enemy")
		await _check_console("a shot planned")
		events = await _order(key)
		check(events.any(func(e): return e.t == "fire") and not bool(b.api.unit(ship).get("dead", false)), at + ": it fires the planned shot")

		# a ram
		foe = await _face_off(2)
		ship = b.sel
		if b._ui(ship).get("ram") is Dictionary:
			await _tap(KEY_X)
			await _wait_idle()
			check(b.mode == "ram", at + ": X arms the ram (%s)" % b.mode)
			events = await _order(key)
			check(events.any(func(e): return str(e.t).contains("ram")), "%s: it rams (%s)" % [at, str(events.map(func(e): return e.t))])
		else:
			check(false, at + ": the fixture has a ram to give")

		# a gun armed with nothing aimed: it says so, and ends nothing
		await _face_off(6)
		ship = b.sel
		await _tap(KEY_1)
		check(b.armed == 0, at + ": 1 arms the first gun")
		await _check_console("a gun armed")
		await _tap(key)
		check(not bool(b.api.unit(ship).get("activated", false)) and b.batches.is_empty(), at + ": with a gun armed and nothing aimed it ends no ship")

		# an armed Command
		await _face_off(6)
		ship = b.sel
		if b.api.can_command():
			await _tap(KEY_C)
			check(b._command_armed(), at + ": C arms the Command")
			await _tap(key)
			await _wait_idle()
			check(not b.api.can_command() and not bool(b.api.unit(ship).get("activated", false)), at + ": it gives the armed Command and ends no ship")
		else:
			check(false, at + ": the fixture has a Command to give")

		# the enemy's turn
		b.skip = false
		var keep = b.api.phase
		b.busy = true
		b._on_key(key)
		check(b.skip, at + ": it hurries what is playing")
		b.busy = false
		check(b.api.phase == keep and not bool(b.api.unit(ship).get("activated", false)), at + ": and gives no order")

	# Space bound to something else is that order's key alone
	await _face_off(6)
	ship = b.sel
	KeyBindings.set_binding(&"vs_threat_map", KEY_SPACE)
	var threat: bool = b.threat_on
	b.handed_t = -1.0
	await _tap(KEY_SPACE)
	check(not KeyBindings.space_is_smart() and b.threat_on != threat and not bool(b.api.unit(ship).get("activated", false)), "battle: Space bound to the threat map only opens the threat map")
	KeyBindings.reset_all()


func _press(code: Key) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = true
	root.push_input(e, true)


func _option(code: Key) -> int:
	var e := InputEventKey.new()
	e.keycode = code
	e.physical_keycode = code
	e.pressed = true
	return b.ask_option_index(e)


# Issue 4328: the prompt prints 1, 2, 3, so those keys mean those rows even when they now belong to other guns.
func _check_choice_digits() -> void:
	KeyBindings.reset_all()
	KeyBindings.set_binding(&"vs_weapon_2", KEY_1)
	KeyBindings.set_binding(&"vs_weapon_1", KEY_2)
	check(KeyBindings.current_key(&"vs_weapon_1") == KEY_2 and KeyBindings.current_key(&"vs_weapon_2") == KEY_1, "choices: the first two weapon keys are swapped")
	var got := [KEY_1, KEY_KP_1, KEY_2, KEY_KP_2, KEY_3].map(func(k): return _option(k))
	check(got == [0, 0, 1, 1, 2], "choices: with them swapped 1 still picks the row marked 1, and 2 the row marked 2 (%s)" % str(got))
	KeyBindings.reset_all()
	KeyBindings.set_binding(&"vs_weapon_2", KEY_J)
	check(_option(KEY_J) == 1 and _option(KEY_2) == 1, "choices: a letter bound to the second gun picks the second row, beside the 2")
	KeyBindings.reset_all()


# Issue 4328: the armed Command runs out after 3 seconds. Space at 2.8 gives it; Space at 3.1 says it is too late.
func _check_late_command() -> void:
	for late: bool in [false, true]:
		var at := "battle, Space %s seconds after C" % ("3.1" if late else "2.8")
		await _face_off(6)
		var ship: String = b.sel
		await _tap(KEY_C)
		check(b.cmd_armed_t > 0.0 and b.api.can_command(), at + ": the Command is armed")
		await _wait_idle()   # an order given while the threat worker runs is only queued, and would be seen too late below
		b.handed_t = -1.0
		b.hud.toast("")
		b.cmd_armed_t = Time.get_ticks_msec() / 1000.0 - (3.1 if late else 2.8)
		_press(KEY_SPACE)   # in the same frame, so a busy PC cannot move the clock
		if not late:
			await _wait_idle()
			check(not b.api.can_command() and not bool(b.api.unit(ship).get("activated", false)), at + ": it gives the Command and ends no ship")
			continue
		check(b.hud.toast_lbl.text.contains("not given in time") and b.hud.toast_lbl.text.contains("Press C"), "%s: it says so (%s)" % [at, b.hud.toast_lbl.text])
		_press(KEY_SPACE)   # the same key, tapped twice
		await _wait_idle()
		check(b.api.can_command() and b.batches.is_empty() and not b.busy and b.sel == ship and not bool(b.api.unit(ship).get("activated", false)), at + ": no Command, and the ship is not ended, on a double tap either")
		b.handed_t = -1.0
		await _order(KEY_SPACE)
		check(bool(b.api.unit(ship).get("activated", false)), at + ": the next Space, with nothing armed, ends the ship")
		b.hold = false
		await _wait_idle()
	# another order in between: the old Command no longer stands in the way of Space
	await _face_off(6)
	var up: String = b.sel
	b.cmd_armed_t = Time.get_ticks_msec() / 1000.0 - 5.0
	var spot := _step()
	_click(spot.x, spot.y)
	await _wait_idle()
	var events := await _order(KEY_SPACE)
	check(events.any(func(e): return e.t == "move" and e.unit == up) and b.cmd_armed_t < 0.0, "battle: a Command long run out never keeps Space from playing a planned move")
	b.hold = false
	await _wait_idle()


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = SIZES[0]
	C = Campaign.new()
	var err: String = C.load_tables()
	if err != "":
		printerr("FAIL: " + err)
		quit(1)
		return
	C.persist_on = false
	C.fixed_clock = true
	C.arcs_on = true
	var asked := OS.get_cmdline_user_args()
	var all := asked.is_empty()
	await _check_sweep()
	if all or "map" in asked or "screens" in asked:
		await _open_ui()
		if all or "map" in asked:
			await _check_map()
		if all or "screens" in asked:
			await _check_yard()
			await _check_dialogs()
			await _check_windows()
		C.modal_d = null
		ui.queue_free()
		story.queue_free()
		await _frames()
		UiScale.set_player(1.0)
	if all or "battle" in asked:
		await _check_battle()
		b.queue_free()
	await _frames()
	StaticCaches.clear_all()
	print("%s: keycap trim 4320: %d of %d checks failed" % ["PASS" if fails == 0 else "FAIL", fails, checks])
	quit(1 if fails > 0 else 0)
