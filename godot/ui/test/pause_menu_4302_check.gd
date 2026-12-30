extends SceneTree
## Issue 4302 (B1): the one pause menu, driven through the real Main and a real campaign by key presses and buttons, at
## 1920x1080 and 2560x1440, each at 1.0, 1.15 and 1.3 UI scale.
##   1. Nothing to pause: no run, the run's setup pages, or a dialog already up. Esc never opens the menu there.
##   2. Idle map, idle shipyard, campaign battle: one Esc opens it, and opening it never changes the run or its save.
##   3. The card fits the window at every size and scale; its buttons are Title Case, inside the card and apart.
##   4. Settings is the title's own component with every one of its rows; in battle it adds the view aids and shows
##      Enemy AI as fixed. A new UI scale takes at once and the keyboard stays on that row.
##   5. How to Play opens the run's help topics, and in battle the battle's own keys first.
##   6. Esc steps back one layer: Key bindings, Settings, menu, game.
##   7. In a battle the menu really pauses: from End ship, and again with an enemy volley in the air, no enemy action, shot,
##      effect or rules step happens behind the menu, Settings, How to Play or an F9 note, and the turn plays on after it.
##   8. An F9 note that is already up keeps the menu shut. Asking for the menu again leaves the one that is up alone, with
##      or without a note over it. Whichever of the two goes first, the game gets back the pause it had before both.
##   9. Save and Quit from a battle returns to the title with the run saved.
##  10. Issue 4407: in battle, and only there, Settings lists every Battle view switch in Title Case and the three Floating
##      Combat Text choices. Each one can be scrolled to at every size, takes at once and is saved for the next battle.
## Run: godot --headless --path godot --script res://ui/test/pause_menu_4302_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const Main := preload("res://main/main.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const Parked := preload("res://render/parked.gd")
const Title := preload("res://main/title.gd")
const PauseMenu := preload("res://ui/pause_menu.gd")
const ModalFocus := preload("res://ui/theme/modal_focus.gd")
const KeyBindings := preload("res://ui/theme/key_bindings.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const HelpDiagrams := preload("res://ui/theme/help_diagrams.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")

const SIZES: Array[Vector2i] = [Vector2i(1920, 1080), Vector2i(2560, 1440)]
const SCALES: Array[float] = [1.0, 1.15, 1.3]
const MINOR_WORDS := ["and", "for", "of", "the", "to", "a"]
const VIEW_ROWS := {"battle_threat": "Threat Map", "battle_danger": "Reach Hatching", "battle_arcs": "Firing Arcs", "ov_ship_rings": "Ship Rings",
	"ov_zones": "Zone Outlines", "ov_terrain": "Terrain Borders", "ov_grid": "Tactical Grid", "ov_plates": "Ship Plates",
	"float_text_mode": "Floating Combat Text", "battle_top": "Top-Down View", "battle_log": "Floating Battle Log"}
const LOOK_S := 0.8   # real seconds each page of the menu stays up in the pause walk; an enemy ship acts well inside it

# the real battle, noting every rules event as it plays: [type, side of the ship acting]
class HeardBattle extends Battle:
	var heard: Array = []

	func _voice_event(e: Dictionary) -> void:
		var id := str(e.get("unit", ""))
		heard.append([str(e["t"]), str(e.get("side", VU.get(id, {}).get("side", "")))])
		super._voice_event(e)

	func shots(side: String) -> int:
		return heard.filter(func(h: Array) -> bool: return h == ["fire", side]).size()

class TestMain extends Main:
	func _ready() -> void:
		pass   # skip the startup and its settings file; everything after it is the real thing

	# the battle's space backdrop takes over a minute to build without a graphics card, and no menu reads it
	func _battle_node(keys: Dictionary, bot := false) -> Node:
		keys["noworld"] = true
		return super._battle_node(keys, bot)

	func _instantiate_battle(backdrop := false) -> Node:
		var node := super._instantiate_battle(backdrop)
		if node != null and not backdrop:
			node.set_script(HeardBattle)
		return node

# the first engine error while it listens: a signal connected twice is one, and it stops nothing by itself
class ErrorLog extends Logger:
	var first := ""

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _editor_notify: bool,
			error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type != ERROR_TYPE_WARNING and first == "":
			first = rationale if rationale != "" else code

var main: TestMain
var fails := 0
var passed := 0


func _init() -> void:
	Guard.arm(self, "pause_menu_4302_check", 150.0)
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


func _esc() -> void:
	for down: bool in [true, false]:
		var e := InputEventKey.new()
		e.keycode = KEY_ESCAPE
		e.physical_keycode = KEY_ESCAPE
		e.pressed = down
		root.push_input(e)
	await _frames(2)


func _menu() -> PauseMenu:
	return main.pause_menu if main._pause_open() else null


func _window(size: Vector2i, scale: float) -> void:
	root.size = size
	main.settings["ui_scale"] = scale
	UiScale.set_player(scale)
	await _frames(3)


func _run() -> void:
	if not ProjectSettings.globalize_path("user://").replace("\\", "/").contains("/godot_checks/xdg/"):
		printerr("FAIL: refusing to write a campaign save outside the game check sandbox")
		quit(1)
		return
	main = TestMain.new()
	main.args.merge({"no-tips": true, "quality": "low"}, true)
	main.settings.merge({"sound": false, "music": false, "quality": "low", "reduce_motion": true, "fullscreen": false}, true)
	root.size = SIZES[0]
	root.add_child(main)
	check(main.open_pause_menu() == null, "nothing to pause before a run exists")
	main.new_run({"new_run": true})
	await _frames(3)
	var c = main.campaign.C
	c.fixed_clock = true
	c.rng.rnd_seed(4302)
	await _nothing_to_pause("the run's own title page")
	c.act("newRunScreen")
	await _nothing_to_pause("the admiral desk")
	c.act("startRun")
	await _nothing_to_pause("the flagship aspect page")
	c.act("pickAspect", c.W["aspOffer"][0])
	await _settle_map()
	check(c.modal_d != null, "the run opens on its first story card")
	await _nothing_to_pause("the story card over the map")
	for _i in 8:   # the opening's cards, answered in turn as a player would
		if c.modal_d == null:
			break
		for a in c.modal_d["acts"]:
			if a[2]:
				c.act(a[0], a[1])
				break
		await _frames(1)
	await _settle_map()
	check(c.page.get("kind") == "map" and c.modal_d == null, "the run is on its map with nothing over it")

	await _place("map", c, false)
	await _dialog_first()
	await _note_first("map")
	await _closed_under_a_note("map")
	var yard: Dictionary = c.RUN["map"]["cols"][0][0].duplicate(true)
	yard["type"] = "shipyard"
	yard.erase("stock")
	c.shipyardScreen(yard)
	await _frames(3)
	check(c.page.get("kind") == "shipyard", "the run is in a shipyard")
	await _place("shipyard", c, false)
	await _note_first("shipyard")
	await _closed_under_a_note("shipyard")

	c.mapScreen()
	c.saveRun()
	await _settle_map()
	var node: Dictionary = c.RUN["map"]["cols"][0][0]
	for n in c.RUN["map"]["cols"][0]:
		if n["type"] == "battle":
			node = n
	c.act("enterNode", node["id"])
	var until := Time.get_ticks_msec() + 45000
	while (not is_instance_valid(main.battle) or main.battle.round_saved == 0 or main.battle.busy or main.battle.warming) and Time.get_ticks_msec() < until:
		await process_frame
	if not is_instance_valid(main.battle) or main.battle.round_saved == 0:
		check(false, "the campaign battle starts and saves its first round")
		_done()
		return
	main.battle._end_opening()
	await _frames(3)
	await _place("battle", c, true)
	await _check_battle_view(main.battle)
	await _enemy_turn(main.battle)
	await _note_first("battle")
	await _menu_asked_again(main.battle)
	await _closed_under_a_note("battle", main.battle)
	await _save_and_quit()
	_done()


func _done() -> void:
	UiScale.set_player(1.0)
	print("pause_menu_4302_check: %d passed, %d failed" % [passed, fails])
	quit(0 if fails == 0 else 1)


func _settle_map() -> void:
	await _frames(3)
	var map = main.campaign.ui.map3d
	while is_instance_valid(map) and map.loading:
		await process_frame
	await _frames(2)


func _nothing_to_pause(where: String) -> void:
	await _frames(2)
	check(main.open_pause_menu() == null and _menu() == null, "%s: there is nothing to pause" % where)


# A dialog already up keeps Esc for itself; the menu waits its turn.
func _dialog_first() -> void:
	var blocker := PanelContainer.new()
	var b := Button.new()
	blocker.add_child(b)
	main.add_child(blocker)
	ModalFocus.attach(blocker, b)
	await _frames(1)
	check(main.open_pause_menu() == null, "map: no pause menu over another open window")
	blocker.free()
	await _frames(1)


func _place(where: String, c, in_battle: bool) -> void:
	var before: String = c.save_text()
	var saved: String = FileAccess.get_file_as_string(c.save_path)
	for size in SIZES:
		for scale in SCALES:
			await _window(size, scale)
			var tag := "%s %dx%d at %.2f" % [where, size.x, size.y, scale]
			await _esc()
			var m := _menu()
			check(m != null, "%s: Esc opens the pause menu" % tag)
			if m == null:
				return
			check(main.open_pause_menu() == m, "%s: a second call returns the menu already open" % tag)
			check(paused == in_battle, "%s: the menu pauses a battle, and only a battle" % tag)
			_check_card(m, tag, in_battle)
			await _check_settings(m, tag, in_battle)
			await _check_help(m, tag, in_battle)
			_check_help_rebinds(m)
			await _esc()
			check(_menu() == null and not ModalFocus.any_open() and not paused, "%s: Esc on the menu returns to the game" % tag)
	await _window(SIZES[0], 1.0)
	await _check_scale_row(where)
	if not in_battle:
		c.flush_async_saves()
		check(c.save_text() == before, "%s: the pause menu never changes the run" % where)
		check(FileAccess.get_file_as_string(c.save_path) == saved, "%s: the pause menu never rewrites the save" % where)


func _check_card(m: PauseMenu, tag: String, in_battle: bool) -> void:
	var view := Rect2(Vector2.ZERO, Vector2(root.size))
	var card := m.card.get_global_rect()
	check(view.encloses(card), "%s: the card is whole on screen (%s)" % [tag, str(card)])
	check(card.get_center().distance_to(view.get_center()) < 3.0, "%s: the card stands in the middle" % tag)
	var words: Array[String] = []
	var last := Rect2()
	for b: Button in m.card.find_children("*", "Button", true, false):
		var r := b.get_global_rect()
		words.append(b.text)
		check(card.encloses(r), "%s: %s is inside the card" % [tag, b.text])
		check(not last.has_area() or r.position.y >= last.end.y, "%s: %s stands clear of the row above" % [tag, b.text])
		check(_title_case(b.text), "%s: \"%s\" is in Title Case" % [tag, b.text])
		check(b.get_theme_font_size("font_size") >= roundi(17.0 * m.k), "%s: %s is not under the 17 px floor" % [tag, b.text])
		last = r
	check(words.slice(0, 3) == ["Resume", "Settings", "How to Play"], "%s: Resume, Settings and How to Play come first (%s)" % [tag, str(words)])
	check(words.has("Save and Quit"), "%s: Save and Quit is on the card (%s)" % [tag, str(words)])
	check(words.has("Quit the Game") == in_battle, "%s: the battle keeps its own exits" % tag)
	check(m.button("Resume").has_focus(), "%s: the keyboard starts on Resume" % tag)


func _title_case(words: String) -> bool:
	for w in words.split(" ", false):
		if not w in MINOR_WORDS and w.left(1) != w.left(1).to_upper():
			return false
	return true


func _keys(panel: Control) -> Dictionary:
	var out := {}
	for n: Control in panel.find_children("*", "Control", true, false):
		if n.has_meta("setting_key"):
			out[str(n.get_meta("setting_key"))] = n
	return out


func _check_settings(m: PauseMenu, tag: String, in_battle: bool) -> void:
	m.button("Settings").pressed.emit()
	await _frames(4)
	check(m.settings is PauseMenu.SettingsDrawer and is_instance_valid(m.settings_panel), "%s: Settings opens in the menu" % tag)
	check(not m.card.visible, "%s: the card steps out while Settings is open" % tag)
	var view := Rect2(Vector2.ZERO, Vector2(root.size))
	check(view.grow(1.0).encloses(m.settings_panel.get_global_rect()), "%s: Settings is whole on screen (%s)" % [tag, str(m.settings_panel.get_global_rect())])
	var rows := _keys(m.settings_panel)
	var missing: Array = []
	for section in Title.SETTINGS_LAYOUT:
		for row in section[2]:
			if not rows.has(str(row[2])):
				missing.append(row[2])
	check(missing.is_empty(), "%s: Settings holds every row the title has (missing %s)" % [tag, str(missing)])
	for key: String in VIEW_ROWS:
		check(rows.has(key) == in_battle, "%s: %s is listed in battle only" % [tag, VIEW_ROWS[key]])
		if rows.has(key):
			check(str((rows[key] as Control).get_parent().get_meta("row_label", "")) == VIEW_ROWS[key] and _title_case(VIEW_ROWS[key]), "%s: %s has its name, in Title Case" % [tag, key])
	var ai: Button = rows["ai"]
	check(ai.disabled == in_battle, "%s: Enemy AI is fixed in battle and free on the map" % tag)
	check(not in_battle or ai.text in ["Veteran", "Standard"] and ai.tooltip_text != "", "%s: the fixed row still shows its value and says why" % tag)
	for b: Button in m.settings_panel.find_children("*", "Button", true, false):
		check(_title_case(b.text), "%s: the Settings button \"%s\" is in Title Case" % [tag, b.text])
	var list := m.settings_panel.find_child("SettingsScroll", true, false) as ScrollContainer
	check(in_battle or list.get_v_scroll_bar().max_value <= list.size.y + 1.0, "%s: the settings fit without scrolling" % tag)
	for key: String in rows:
		var r: Rect2 = (rows[key] as Control).get_global_rect()
		check(r.position.x >= m.settings_panel.global_position.x and r.end.x <= m.settings_panel.get_global_rect().end.x, "%s: %s stays inside the drawer" % [tag, key])
	if in_battle:
		for key: String in VIEW_ROWS:
			var frame := (rows[key] as Control).get_parent().get_parent() as Control
			list.ensure_control_visible(frame)
			await _frames(1)
			check(list.get_global_rect().grow(1.0).encloses(frame.get_global_rect()), "%s: %s can be brought into view whole (%s in %s)" % [tag, VIEW_ROWS[key], str(frame.get_global_rect()), str(list.get_global_rect())])
		list.scroll_vertical = 0
	m.open_key_bindings()
	await _frames(2)
	await _esc()
	check(not is_instance_valid(m.key_bindings_drawer) and is_instance_valid(m.settings_panel), "%s: Esc steps from Key bindings to Settings" % tag)
	await _esc()
	check(not is_instance_valid(m.settings_panel) and m.card.visible and _menu() == m, "%s: Esc steps from Settings to the menu" % tag)
	check(m.button("Settings").has_focus(), "%s: the keyboard is back on Settings" % tag)


func _check_help(m: PauseMenu, tag: String, in_battle: bool) -> void:
	m.button("HowToPlay").pressed.emit()
	await _frames(3)
	check(is_instance_valid(m.help_panel) and not m.card.visible, "%s: How to Play opens in the menu" % tag)
	var view := Rect2(Vector2.ZERO, Vector2(root.size))
	check(view.grow(1.0).encloses(m.help_panel.get_global_rect()), "%s: How to Play is whole on screen" % tag)
	check((m.help_topic == PauseMenu.BATTLE_TOPIC) == in_battle, "%s: the battle's keys come first in battle (%s)" % [tag, m.help_topic])
	var tabs := m.help_panel.find_child("HelpTopics", true, false).find_children("*", "Button", true, false)
	check(tabs.size() == (14 if in_battle else 13) and (tabs[0] as Button).text == ("Battle Controls" if in_battle else "The Run") and (tabs[1] as Button).text == "Field Manual" and (tabs[-1] as Button).text == "Rules Reference", "%s: help tab count and order (%d)" % [tag, tabs.size()])
	var body := m.help_panel.find_child("HelpBody", true, false) as Control
	var said := {}
	for t: Button in tabs:
		t.pressed.emit()
		said[t.text] = " ".join(body.find_children("*", "Label", true, false).filter(func(l): return not l.is_queued_for_deletion()).map(func(l): return l.text))
		check(body.get_child_count() >= 2, "%s: the topic %s has words" % [tag, t.text])
		check(_title_case(t.text), "%s: the topic button \"%s\" is in Title Case" % [tag, t.text])
		if m.help_topic == HelpDiagrams.TOPIC:
			var man: Control = body.find_child("FieldManualUpper", true, false) as Control
			var caps: Array = body.find_children("*", "Label", true, false).filter(func(l: Node) -> bool: return not l.is_queued_for_deletion() and l.has_meta("help_caption")).map(func(l: Node) -> String: return (l as Label).text)
			check(caps == [HelpDiagrams.CAPTION_A1, HelpDiagrams.CAPTION_A2, HelpDiagrams.CAPTION_B1, HelpDiagrams.CAPTION_B2] and man != null and not man.find_children("*", "Control", true, false).any(func(c: Node) -> bool: return (c as Control).focus_mode != Control.FOCUS_NONE or (c as Control).mouse_filter != Control.MOUSE_FILTER_IGNORE), "%s: Field Manual has 4 exact captions and no focus traps (%s)" % [tag, str(caps)])
		elif t.text != "Rules Reference" and m.help_topic != PauseMenu.BATTLE_TOPIC:
			for l: Label in body.get_children().slice(1):
				check(l.text.right(1) in [".", ")"], "%s: a %s paragraph ends with its sentence" % [tag, t.text])
	# Issue 4328: the same keys the battle's own list names. Enter or Space plays a plan; Space or G ends the ship.
	check(str(said.get("Your Turn", "")).contains("press Enter or Space to play the plan"), "%s: Your Turn says Enter or Space plays the plan" % tag)
	check(str(said.get("Keys", "")).contains("Enter or Space plays the whole plan") and str(said.get("Keys", "")).contains("Space or G ends the ship"), "%s: Keys names Enter or Space, and Space or G (%s)" % [tag, said.keys()])
	if tag.ends_with("1920x1080 at 1.30"):
		await _check_help_manual(m, tag, in_battle)
	await _esc()
	check(not is_instance_valid(m.help_panel) and m.card.visible and _menu() == m, "%s: Esc steps from How to Play to the menu" % tag)

func _check_help_manual(m: PauseMenu, tag: String, in_battle: bool) -> void:
	(m._help_tabs[HelpDiagrams.TOPIC] as Button).pressed.emit(); await _frames(3)
	var sc: ScrollContainer = m._help_scroll; var sr: Rect2 = sc.get_global_rect(); var man: Control = m._help_body.find_child("FieldManualUpper", true, false) as Control
	var mod_pd := InputEventKey.new(); mod_pd.keycode = KEY_PAGEDOWN; mod_pd.physical_keycode = KEY_PAGEDOWN; mod_pd.ctrl_pressed = true; mod_pd.pressed = true; root.push_input(mod_pd); await _frames(2)
	check(man != null and man.get_global_rect().position.x >= sr.position.x - 2.0 and man.get_global_rect().end.x <= sr.end.x + 2.0 and sc.get_h_scroll_bar().max_value <= sc.size.x + 2.0 and sc.scroll_vertical == 0, "%s: manual fits well and ignores Ctrl+PageDown" % tag)
	var after_pd := 0; var after_end := 0; var after_pu := 0
	_key(KEY_PAGEDOWN); await _frames(2); after_pd = sc.scroll_vertical; _key(KEY_END); await _frames(2); after_end = sc.scroll_vertical
	var b2: Array = m._help_body.find_children("*", "Label", true, false).filter(func(l: Node) -> bool: return not l.is_queued_for_deletion() and str(l.get_meta("help_caption", "")) == "B2")
	var b2_ok: bool = b2.size() == 1 and sr.grow(2.0).encloses((b2[0] as Control).get_global_rect())
	_key(KEY_PAGEUP); await _frames(2); after_pu = sc.scroll_vertical; _key(KEY_HOME); await _frames(2)
	check(after_pd > 0 and after_end >= after_pd and after_pu < after_end and sc.scroll_vertical == 0 and b2_ok, "%s: PageDown/End/PageUp/Home scroll manual cleanly" % tag)
	var last_tab: Button = m._help_tabs["Rules reference"] as Button; last_tab.grab_focus(); await _frames(2)
	var tab_ok: bool = (m.help_panel.find_child("HelpTopics", true, false) as Control).get_global_rect().grow(2.0).encloses(last_tab.get_global_rect())
	var kept_scale := false; var focus_back := false; var fb: Dictionary = {}
	UiScale.set_player(1.15); m.rebuild(); await _frames(3); kept_scale = is_instance_valid(m.help_panel) and m.help_topic == HelpDiagrams.TOPIC
	UiScale.set_player(1.3); m.rebuild(); await _frames(3); m.close_help(); await _frames(2); focus_back = m.button("HowToPlay").has_focus()
	CampaignUI.help_manual_disabled = true; m.open_help(HelpDiagrams.TOPIC); await _frames(3); fb = m._help_topics()
	check(tab_ok and kept_scale and focus_back and m.help_topic == (PauseMenu.BATTLE_TOPIC if in_battle else PauseMenu.RUN_TOPIC) and not fb.has(HelpDiagrams.TOPIC) and fb.size() == (13 if in_battle else 12) and str(fb["Your turn"]).contains("Flank weapons deal 10%") and str(fb["Firing arcs"]).contains("120 degree front cone") and str(fb["Shields and flanking"]).contains("Stern hits halve armor"), "%s: Pause tab reach, scale rebuild, focus restore, and fallback" % tag)
	CampaignUI.help_manual_disabled = false; m.close_help(); await _frames(2); m.button("HowToPlay").pressed.emit(); await _frames(3)
	check(is_instance_valid(m.help_panel) and m.help_topic == (PauseMenu.BATTLE_TOPIC if in_battle else PauseMenu.RUN_TOPIC), "%s: reopening Help restores default tab" % tag)


# Issue 4328: How to Play follows the player's own keys, and drops Space where Space is another order's.
func _check_help_rebinds(m: PauseMenu) -> void:
	KeyBindings.reset_all()
	KeyBindings.set_binding(&"vs_confirm", KEY_J)
	KeyBindings.set_binding(&"vs_end_ship", KEY_K)
	var topics := m._help_topics()
	check(str(topics["Your turn"]).contains("press J or Space to play the plan"), "help: Your turn follows a new Confirm key")
	check(str(topics["Keys"]).contains("J or Space plays the whole plan") and str(topics["Keys"]).contains("Space or K ends the ship"), "help: Keys follows new Confirm and End ship keys")
	KeyBindings.set_binding(&"vs_threat_map", KEY_SPACE)
	topics = m._help_topics()
	check(str(topics["Keys"]).contains("J plays the whole plan") and str(topics["Keys"]).contains(", K ends the ship"), "help: with Space bound to another order, Keys no longer offers it")
	KeyBindings.reset_all()


# The UI scale row rebuilds the menu at once, on the same row, and saves the choice.
func _check_scale_row(where: String) -> void:
	await _esc()
	var m := _menu()
	if m == null:
		check(false, "%s: the menu opens for the UI scale row" % where)
		return
	m.button("Settings").pressed.emit()
	await _frames(3)
	var old := m.k
	(_keys(m.settings_panel)["ui_scale"] as Button).pressed.emit()
	await _frames(4)
	check(is_equal_approx(float(main.settings["ui_scale"]), 1.15) and is_equal_approx(m.k, old * 1.15), "%s: Large takes at once (k %.2f to %.2f)" % [where, old, m.k])
	check(is_instance_valid(m.settings_panel) and (_keys(m.settings_panel)["ui_scale"] as Control).has_focus(), "%s: the keyboard stays on UI scale" % where)
	await _esc()
	check(_menu() == m and m.card.visible, "%s: one Esc still steps back to the menu after a new scale" % where)
	m.button("Resume").pressed.emit()
	await _frames(2)
	check(_menu() == null, "%s: Resume closes the menu" % where)
	await _window(SIZES[0], 1.0)


func _saved_view() -> Dictionary:
	var got = JSON.parse_string(FileAccess.get_file_as_string("user://battle_opts.json"))
	return got if got is Dictionary else {}


# Issue 4407: the Battle view rows through their real buttons. Each choice reaches the battle and its file at once, one row
# never moves another, the keyboard stays where it was, and a menu opened again shows the same.
func _check_battle_view(b: HeardBattle) -> void:
	await _esc()
	var m := _menu()
	m.button("Settings").pressed.emit()
	await _frames(4)
	var rows := _keys(m.settings_panel)
	for key: String in VIEW_ROWS:
		if not key.begins_with("ov_"):
			continue
		var row := rows[key] as Button
		var others: Dictionary = b._ov.duplicate()
		others.erase(key)
		check(b._ov[key] == true, "Battle view: %s is on until the player turns it off" % VIEW_ROWS[key])
		row.grab_focus()
		row.pressed.emit()
		await _frames(1)
		var left: Dictionary = b._ov.duplicate()
		left.erase(key)
		check(b._ov[key] == false and _saved_view().get(key) == false and left == others, "Battle view: %s takes at once, alone, and is saved" % VIEW_ROWS[key])
		check(row.has_focus() and is_instance_valid(m.settings_panel), "Battle view: the keyboard stays on %s" % VIEW_ROWS[key])
	check(not b.board.show_zones and not b.board.show_terrain and not b.board.show_grid and b.hud.plates_root.plates_off, "Battle view: the board follows the switches behind the menu")
	var text := rows["float_text_mode"] as Button
	var shown: Array = [text.text]
	var kept: Array = [str(b._ov["float_text_mode"])]
	for _i in 3:
		text.pressed.emit()
		await _frames(1)
		shown.append(text.text)
		kept.append(str(_saved_view().get("float_text_mode")))
	check(shown == ["Compact", "Numbers", "Off", "Compact"] and kept == ["compact", "numbers", "off", "compact"], "Battle view: Floating Combat Text steps Compact, Numbers, Off and round again, saved each time (%s, %s)" % [str(shown), str(kept)])
	await _esc()
	m.button("Settings").pressed.emit()
	await _frames(4)
	rows = _keys(m.settings_panel)
	for key: String in VIEW_ROWS:
		if key.begins_with("ov_"):
			check(b._ov[key] == false, "Battle view: %s is still off when Settings opens again" % VIEW_ROWS[key])
			(rows[key] as Button).pressed.emit()
	await _frames(1)
	check(b.board.show_zones and b.board.show_terrain and b.board.show_grid and not b.hud.plates_root.plates_off and b._ov["ov_ship_rings"], "Battle view: every layer comes back")
	# the next start of the game reads the file afresh; an older or spoiled one reads as the defaults, key by key
	b._set_overlay(false, "ov_terrain")
	b._set_overlay("numbers", "float_text_mode")
	Tips._opts = {}
	Tips._opts_loaded = false
	check(Tips.load_overlays() == b._ov and not b._ov["ov_terrain"] and b._ov["float_text_mode"] == "numbers", "Battle view: the choices are there after a restart (%s)" % str(Tips.load_overlays()))
	b._set_overlay(true, "ov_terrain")
	b._set_overlay("compact", "float_text_mode")
	for bad: Dictionary in [{}, {"danger": false}, {"ov_zones": "maybe", "ov_grid": null, "ov_plates": 0.0, "float_text_mode": "loud"}]:
		check(Tips.overlay_opts(bad) == Tips.OVERLAY_DEFAULTS, "Battle view: %s reads as the defaults (%s)" % [str(bad), str(Tips.overlay_opts(bad))])
	check(Tips.overlay_opts({"ov_zones": false, "ov_grid": "x"})["ov_zones"] == false, "Battle view: one bad key never loses a good one")
	await _esc()
	await _esc()
	check(_menu() == null and b.hud.plates_root.visible, "Battle view: the game comes back with its plates")


func _key(code: Key) -> void:
	for down: bool in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = down
		root.push_input(e)


# Astra on PR 4306: the enemy fired four times behind the open menu. Two real pauses in one fight: the moment the enemy's
# turn starts, and the moment an enemy volley leaves its guns.
func _enemy_turn(b: HeardBattle) -> void:
	main._mount_playtest_notes()
	var until := Time.get_ticks_msec() + 45000
	while not b._can_act() and Time.get_ticks_msec() < until:
		await process_frame
	var from := b.heard.size()
	_key(KEY_SPACE)
	while b.api.phase != "enemy" and Time.get_ticks_msec() < until:
		await process_frame
	check(b.api.phase == "enemy", "enemy turn: Space ends the ship and the enemy is up")
	await _paused_walk(b, "enemy turn")
	while b.heard.slice(from).filter(func(h: Array) -> bool: return h == ["activation", "enemy"]).is_empty() and Time.get_ticks_msec() < until:
		await process_frame
	check(b.heard.slice(from).has(["activation", "enemy"]), "enemy turn: the enemy acts once the menu has closed")

	var shots := b.shots("enemy")
	while b.shots("enemy") == shots and not b.ended and Time.get_ticks_msec() < until:
		if b._can_act():
			_key(KEY_SPACE)
		await process_frame
	check(b.shots("enemy") > shots, "enemy volley: an enemy ship opens fire")
	await _paused_walk(b, "enemy volley")
	var heard := b.heard.size()
	while (b.heard.size() == heard or not b._can_act()) and not b.ended and Time.get_ticks_msec() < until:
		await process_frame
	check(b.heard.size() > heard and (b._can_act() or b.ended), "enemy volley: the fight plays on and hands the turn back")

	# the menu gives back the pause it found, not simply "running"
	paused = true
	main.open_pause_menu()
	main.close_pause_menu()
	check(paused, "a game already paused when the menu opens is still paused when it closes")
	paused = false


# Astra on PR 4306: a menu opened over an F9 note gave the pause back in the wrong order, and two Escs left the game stopped
# with nothing open. Run once in a moving game and once in one something else had already paused.
func _note_first(where: String) -> void:
	main._mount_playtest_notes()
	for prior: bool in [false, true]:
		var tag := "%s, %s before the note" % [where, "paused" if prior else "running"]
		paused = prior
		_key(KEY_F9)
		await _frames(2)
		check(main.playtest_notes.is_modal_open() and paused, "%s: F9 opens its note and stops the game" % tag)
		check(main.open_pause_menu() == null and _menu() == null, "%s: no menu opens over the note" % tag)
		if is_instance_valid(main.battle):
			main.battle._open_menu()
			check(_menu() == null and not is_instance_valid(main.battle.hud.menu), "%s: nor by the battle's own way in" % tag)
		await _esc()
		check(not main.playtest_notes.is_modal_open() and _menu() == null, "%s: one Esc closes the note and leaves nothing open" % tag)
		check(paused == prior, "%s: the game is %s again" % [tag, "paused" if prior else "running"])
	paused = false
	# with a "Saved" toast on screen the note stops the game one drawn frame before it shows
	main.playtest_notes._opening = true
	check(main.open_pause_menu() == null and _menu() == null, "%s: no menu opens in the frame before a note shows" % where)
	main.playtest_notes._opening = false


# The menu opened first, with everything that can happen to it after that, in a running game and in one already paused.
# Astra on PR 4306: asking for the menu again closed it (the HUD hid the menu it was about to hold), which let the fight run
# behind an open note and then left the game stopped with nothing open.
func _menu_asked_again(b: HeardBattle) -> void:
	var log := ErrorLog.new()
	OS.add_logger(log)
	for prior: bool in [false, true]:
		var was := "paused" if prior else "running"
		paused = prior
		var m := main.open_pause_menu()
		for _i in 2:
			b._open_menu()
		await _frames(2)
		check(_held(b, m) and main.open_pause_menu() == m, "%s, asked again: the same menu stays up" % was)
		await _esc()
		check(_all_gone(b) and paused == prior, "%s, asked again: one Esc closes it and the game is %s" % [was, was])

		m = main.open_pause_menu()
		await _note_over(b, m)
		await _look(b, _picture(b), "%s, asked again under a note" % was)
		check(_held(b, m) and main.playtest_notes.is_modal_open(), "%s, asked again under a note: the menu and the note both stay up" % was)
		await _esc()
		check(_held(b, m) and not main.playtest_notes.is_modal_open(), "%s, asked again under a note: the first Esc closes the note only" % was)
		await _esc()
		check(_all_gone(b) and paused == prior, "%s, asked again under a note: the second closes the menu and the game is %s" % [was, was])

	paused = false
	OS.remove_logger(log)
	check(log.first == "", "asked again: no engine error (%s)" % log.first)


# Whatever closes the menu from code, a note over it goes too. A battle's menu stops the game and the map's and shipyard's do
# not, but the note always does (Astra on PR 4306: on the map the note stayed up alone, with the game stopped).
func _closed_under_a_note(where: String, b: HeardBattle = null) -> void:
	var log := ErrorLog.new()
	OS.add_logger(log)
	var ways := [["close_pause_menu", main.close_pause_menu], ["the menu itself", func() -> void: main.pause_menu.close()]]
	if b != null:
		ways.append(["the HUD", b.hud.hide_menu])
	for prior: bool in [false, true]:
		var was := "paused" if prior else "running"
		for way: Array in ways:
			var tag := "%s, %s, closed by %s under a note" % [where, was, way[0]]
			paused = prior
			var m = main.open_pause_menu()
			await _note_over(b, m)
			check(m != null and _menu() == m and main.playtest_notes.is_modal_open() and paused, "%s: the menu and the note are both up" % tag)
			way[1].call()
			await _frames(2)
			check(_all_gone(b) and paused == prior, "%s: nothing is left open and the game is %s" % [tag, was])
			await _esc()   # opens the menu again in a running game; a paused one hears no key
			check((_menu() != null) != prior, "%s: Esc is heard again only in a running game" % tag)
			await _esc()
			check(_all_gone(b) and paused == prior, "%s: Esc leaves things as they were" % tag)
			main.playtest_notes.cancel_note()
			main.close_pause_menu()
	paused = false
	OS.remove_logger(log)
	check(log.first == "", "%s, closed under a note: no engine error (%s)" % [where, log.first])


# m stays untyped in these two: with the fault it is already freed, and the check has to say so rather than stop
func _note_over(b: HeardBattle, m) -> void:
	_key(KEY_F9)
	await _frames(2)
	if b != null:
		b._open_menu()
	check(main.open_pause_menu() == m, "a note over the menu: asking again returns the menu already open")
	await _frames(2)


func _held(b: HeardBattle, m) -> bool:
	return is_instance_valid(m) and _menu() == m and b.hud.menu_host == m and is_instance_valid(b.hud.menu) and paused


func _all_gone(b: HeardBattle) -> bool:
	return _menu() == null and not main.playtest_notes.is_modal_open() and not ModalFocus.any_open() \
		and (b == null or not is_instance_valid(b.hud.menu) and b.hud.plates_root.visible)


# Esc, Settings, How to Play and back, with an F9 note on the way: nothing in the fight may move.
func _paused_walk(b: HeardBattle, tag: String) -> void:
	main.settings["reduce_motion"] = false   # the card drops in with its full motion, which has to run in a stopped game
	await _esc()
	var m := _menu()
	check(m != null and paused, "%s: Esc opens the menu and stops the game" % tag)
	if m == null:
		return
	check(not Parked.is_parked(b), "%s: a paused battle does not count as left" % tag)
	var until := Time.get_ticks_msec() + 20000
	while b.thinking and Time.get_ticks_msec() < until:   # an enemy step already being worked out finishes, unplayed
		await process_frame
	var still := _picture(b)
	await _look(b, still, "%s: the menu" % tag)
	check(m.card.get_meta("t3_state", &"") == &"entered", "%s: the menu's own motion plays out (%s)" % [tag, m.card.get_meta("t3_state", &"")])
	main.settings["reduce_motion"] = true
	await _check_settings(m, tag, true)
	m.button("Settings").pressed.emit()
	await _look(b, still, "%s: Settings" % tag)
	await _esc()
	await _check_help(m, tag, true)
	m.button("HowToPlay").pressed.emit()
	await _look(b, still, "%s: How to Play" % tag)
	await _esc()
	_key(KEY_F9)
	await _look(b, still, "%s: an F9 note over the menu" % tag)
	check(main.playtest_notes.is_modal_open(), "%s: F9 opens a note over the menu" % tag)
	await _esc()
	check(not main.playtest_notes.is_modal_open() and _menu() == m and paused, "%s: closing the note leaves the menu up and the game paused" % tag)
	await _look(b, still, "%s: the menu again" % tag)
	await _esc()
	check(_menu() == null and not paused, "%s: closing the menu lets the game run" % tag)


# Everything the enemy could change: events played, batches waiting, the rules' own state, the effects and battle clocks.
func _picture(b: HeardBattle) -> Dictionary:
	return {"events": b.heard.size(), "enemy shots": b.shots("enemy"), "batches": b.batches.size(), "rules": str(b.api.view()).hash(),
		"effects clock": b.gfx.now, "battle clock": b.game_t}


func _look(b: HeardBattle, still: Dictionary, where: String) -> void:
	var until := Time.get_ticks_msec() + int(LOOK_S * 1000.0)
	while Time.get_ticks_msec() < until:
		await process_frame
	var now := _picture(b)
	for part: String in still:
		check(now[part] == still[part], "%s: nothing moves in the fight (%s %s, was %s)" % [where, part, str(now[part]), str(still[part])])


func _save_and_quit() -> void:
	await _esc()
	var m := _menu()
	if m == null:
		check(false, "battle: the menu opens for Save and Quit")
		return
	for b: Button in m.card.find_children("Exit*", "Button", true, false):
		if b.text == "Save and Quit":
			b.pressed.emit()
	var until := Time.get_ticks_msec() + 30000
	while not is_instance_valid(main.title) and Time.get_ticks_msec() < until:
		await process_frame
	check(is_instance_valid(main.title) and main.campaign == null, "battle: Save and Quit returns to the title")
	check(_menu() == null and not ModalFocus.any_open() and not paused, "battle: nothing of the menu is left on the title")
	check(Main.campaign_has_save(), "battle: the run is saved for Continue")
	check(main.open_pause_menu() == null, "the title has no pause menu")
