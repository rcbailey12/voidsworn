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
##   7. Save and Quit from a battle returns to the title with the run saved.
## Run: godot --headless --path godot --script res://ui/test/pause_menu_4302_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const Main := preload("res://main/main.gd")
const Title := preload("res://main/title.gd")
const PauseMenu := preload("res://ui/pause_menu.gd")
const ModalFocus := preload("res://ui/theme/modal_focus.gd")
const UiScale := preload("res://ui/ui_scale.gd")

const SIZES: Array[Vector2i] = [Vector2i(1920, 1080), Vector2i(2560, 1440)]
const SCALES: Array[float] = [1.0, 1.15, 1.3]
const MINOR_WORDS := ["and", "for", "of", "the", "to", "a"]

class TestMain extends Main:
	func _ready() -> void:
		pass   # skip the startup and its settings file; everything after it is the real thing

	# the battle's space backdrop takes over a minute to build without a graphics card, and no menu reads it
	func _battle_node(keys: Dictionary, bot := false) -> Node:
		keys["noworld"] = true
		return super._battle_node(keys, bot)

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
	var yard: Dictionary = c.RUN["map"]["cols"][0][0].duplicate(true)
	yard["type"] = "shipyard"
	yard.erase("stock")
	c.shipyardScreen(yard)
	await _frames(3)
	check(c.page.get("kind") == "shipyard", "the run is in a shipyard")
	await _place("shipyard", c, false)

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
			_check_card(m, tag, in_battle)
			await _check_settings(m, tag, in_battle)
			await _check_help(m, tag, in_battle)
			await _esc()
			check(_menu() == null and not ModalFocus.any_open(), "%s: Esc on the menu returns to the game" % tag)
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
	check(rows.has("battle_threat") == in_battle and rows.has("battle_arcs") == in_battle, "%s: the view aids are listed in battle only" % tag)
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
	check(tabs.size() >= 5, "%s: the help topics are listed (%d)" % [tag, tabs.size()])
	var body := m.help_panel.find_child("HelpBody", true, false) as Control
	for t: Button in tabs:
		t.pressed.emit()
		check(body.get_child_count() >= 2, "%s: the topic %s has words" % [tag, t.text])
		check(_title_case(t.text), "%s: the topic button \"%s\" is in Title Case" % [tag, t.text])
		if t.text != "Rules Reference" and m.help_topic != PauseMenu.BATTLE_TOPIC:
			for l: Label in body.get_children().slice(1):
				check(l.text.right(1) in [".", ")"], "%s: a %s paragraph ends with its sentence" % [tag, t.text])
	await _esc()
	check(not is_instance_valid(m.help_panel) and m.card.visible and _menu() == m, "%s: Esc steps from How to Play to the menu" % tag)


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
	check(_menu() == null and not ModalFocus.any_open(), "battle: nothing of the menu is left on the title")
	check(Main.campaign_has_save(), "battle: the run is saved for Continue")
	check(main.open_pause_menu() == null, "the title has no pause menu")
