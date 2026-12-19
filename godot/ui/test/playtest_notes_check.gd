extends SceneTree
# Issue 4121: Headless regression check for the F9 Playtest Note Box (godot/ui/playtest_notes.gd)
# and its lazy Main mount hook.
# Run: godot --headless --path godot --script res://ui/test/playtest_notes_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const PlaytestNotes := preload("res://ui/playtest_notes.gd")
const MainScript := preload("res://main/main.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

var fails := 0
var _test_root := ""
var _orig_env_dir := ""


class MockCam extends Node3D:
	var a := -1.57
	var b := 0.98
	var r := 165.0
	var t := Vector3(12.5, 0.0, -8.0)
	var topdown := false


class MockHud extends Node:
	var _log_lines: Array = []
	var menu: PanelContainer = null
	var end_block: Control = null


class MockApi extends RefCounted:
	var phase := "player"


class MockBattle extends Node:
	var _report_seed = 1001
	var battle_cfg := {"seed": 1001, "map": "belt", "fac": "meridian", "fac_player": "sunward"}
	var args := {}
	var api = null
	var V := {}
	var VU := {}
	var sel := ""
	var hover := Vector2i(3, -2)
	var cam: Node3D = null
	var hud: Node = null


class MockRng extends RefCounted:
	var rng_s := 778899


class MockCampaignData extends RefCounted:
	var RUN = null
	var META := {"renown": 120}
	var page := {"kind": "map", "data": {}, "acts": []}
	var modal_d = null
	var picked_faction := "hullbreakers"
	var picked_admiral := "kora"
	var rng = null


class MockCampaignHost extends Node:
	var C = null
	var opts := {"seed": 4242}


class MockTitle extends CanvasLayer:
	var first_label := "Continue run"
	var settings_panel: PanelContainer = null
	var key_bindings_drawer: Control = null


class MockMain extends Node:
	var settings := {
		"quality": "max",
		"ui_scale": 1.0,
		"render_scale": 1.0,
		"sound": true,
		"music": true,
		"vsync": true,
		"fps_cap": 0.0,
		"reduce_motion": false,
		"extra_ignored": "nope",
	}
	var battle: Node = null
	var campaign: Node = null
	var title: CanvasLayer = null


class KeyLeakProbe extends Node:
	var leaked_keys: Array[int] = []

	func _unhandled_input(event: InputEvent) -> void:
		if event is InputEventKey and (event as InputEventKey).pressed:
			leaked_keys.append((event as InputEventKey).keycode)


class StubMain extends MainScript:
	func _ready() -> void:
		pass


func _init() -> void:
	Guard.arm(self, "playtest_notes_check", 90.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok:
		fails += 1


func _frames(n := 2) -> void:
	for _i in n:
		await process_frame


static func _make_key(keycode: Key, pressed := true, ctrl := false, shift := false, alt := false, echo := false) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.physical_keycode = keycode
	ev.pressed = pressed
	ev.ctrl_pressed = ctrl
	ev.shift_pressed = shift
	ev.alt_pressed = alt
	ev.echo = echo
	return ev


static func _remove_dir_recursive(dir_path: String) -> void:
	if dir_path.is_empty() or not DirAccess.dir_exists_absolute(dir_path):
		return
	var da := DirAccess.open(dir_path)
	if da == null:
		return
	da.list_dir_begin()
	var name := da.get_next()
	while name != "":
		if name != "." and name != "..":
			var full := dir_path.path_join(name)
			if da.current_is_dir():
				_remove_dir_recursive(full)
			else:
				DirAccess.remove_absolute(full)
		name = da.get_next()
	da.list_dir_end()
	DirAccess.remove_absolute(dir_path)


static func _dir_is_empty(dir_path: String) -> bool:
	if not DirAccess.dir_exists_absolute(dir_path):
		return true
	var da := DirAccess.open(dir_path)
	if da == null:
		return true
	da.list_dir_begin()
	var name := da.get_next()
	while name != "":
		if name != "." and name != "..":
			da.list_dir_end()
			return false
		name = da.get_next()
	da.list_dir_end()
	return true


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	root.content_scale_size = Vector2i.ZERO
	await _frames(2)

	_orig_env_dir = OS.get_environment("PLAYTEST_NOTES_DIR")
	var base_tmp := _orig_env_dir.strip_edges()
	if base_tmp.is_empty():
		base_tmp = ProjectSettings.globalize_path("user://")
	_test_root = base_tmp.path_join("playtest_notes_check_%d_%d" % [OS.get_process_id(), Time.get_ticks_msec()])
	_remove_dir_recursive(_test_root)
	DirAccess.make_dir_recursive_absolute(_test_root)
	OS.set_environment("PLAYTEST_NOTES_DIR", _test_root)

	_check_resolve_notes_root()
	await _check_main_lazy_mount()
	await _check_open_cancel_pause_and_isolation()
	await _check_save_png_json_markdown_and_second_note()
	await _check_context_collectors()
	await _check_responsive_layouts()

	OS.set_environment("PLAYTEST_NOTES_DIR", _orig_env_dir)
	_remove_dir_recursive(_test_root)
	UiScale.set_player(1.0)
	StaticCaches.clear_all()
	await _frames(2)

	print("%s: playtest_notes_check (%d failures)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)


func _check_resolve_notes_root() -> void:
	var fallback := "C:/Users/example/AppData/Roaming/Voidsworn/playtest_notes"
	# 1. Explicit env override wins.
	var r_env := PlaytestNotes.resolve_notes_root_from("C:\\Temp\\custom_notes\\", ["C:/Users/rcbai/Downloads/voidsworn_test/godot"], fallback)
	check(r_env == "C:/Temp/custom_notes", "resolve_notes_root honors PLAYTEST_NOTES_DIR override (%s)" % r_env)

	# 2. Live env override via resolve_notes_root().
	var r_live := PlaytestNotes.resolve_notes_root()
	check(r_live == _test_root.replace("\\", "/"), "live resolve_notes_root returns isolated PLAYTEST_NOTES_DIR (%s)" % r_live)

	# 3. Ancestor walk finds voidsworn_test case-insensitively up to 6 levels.
	var r_exe := PlaytestNotes.resolve_notes_root_from("", ["C:\\Users\\rcbai\\Downloads\\voidsworn_test\\godot"], fallback)
	check(r_exe == "C:/Users/rcbai/Downloads/voidsworn_test/playtest_notes", "resolve_notes_root finds voidsworn_test parent from exe dir (%s)" % r_exe)

	var r_deep := PlaytestNotes.resolve_notes_root_from("", ["C:/a/VoidSworn_Test/b/c/d/e/f"], fallback)
	check(r_deep == "C:/a/VoidSworn_Test/playtest_notes", "resolve_notes_root matches voidsworn_test case-insensitively within 6 parents (%s)" % r_deep)

	var r_too_deep := PlaytestNotes.resolve_notes_root_from("", ["C:/a/voidsworn_test/1/2/3/4/5/6/7"], fallback)
	check(r_too_deep == fallback, "resolve_notes_root stops after 6 parents and uses user:// fallback (%s)" % r_too_deep)

	# 4. Fallback to user://playtest_notes when moved elsewhere.
	var r_fb := PlaytestNotes.resolve_notes_root_from("", ["D:/Games/Voidsworn/bin", "D:/Work/repo/godot"], fallback)
	check(r_fb == fallback, "resolve_notes_root falls back to user://playtest_notes outside voidsworn_test (%s)" % r_fb)


func _check_main_lazy_mount() -> void:
	var m_bot := StubMain.new()
	m_bot.bot_mode = true
	root.add_child(m_bot)
	m_bot._mount_playtest_notes()
	check(m_bot.playtest_notes == null, "Main skips mounting PlaytestNotes in bot_mode")
	m_bot.queue_free()

	var m_exp := StubMain.new()
	m_exp.args = {"check-export": true}
	root.add_child(m_exp)
	m_exp._mount_playtest_notes()
	check(m_exp.playtest_notes == null, "Main skips mounting PlaytestNotes with --check-export")
	m_exp.queue_free()

	var m_ok := StubMain.new()
	root.add_child(m_ok)
	m_ok._mount_playtest_notes()
	await _frames(1)
	check(m_ok.playtest_notes != null and is_instance_valid(m_ok.playtest_notes) and m_ok.playtest_notes.get("main") == m_ok,
		"Main lazily mounts PlaytestNotes with main reference on normal runs")
	var first_id := m_ok.playtest_notes.get_instance_id() if m_ok.playtest_notes != null else 0
	m_ok._mount_playtest_notes()
	check(m_ok.playtest_notes != null and m_ok.playtest_notes.get_instance_id() == first_id,
		"Main._mount_playtest_notes is idempotent")
	m_ok.queue_free()
	await _frames(2)


func _build_mock_battle_main() -> MockMain:
	var m := MockMain.new()
	m.name = "MockMainBattle"
	var b := MockBattle.new()
	b.name = "MockBattle"
	b.api = MockApi.new()
	var cam := MockCam.new()
	cam.name = "MockCam"
	cam.position = Vector3(10.0, 95.0, 110.0)
	cam.rotation_degrees = Vector3(-35.0, 15.0, 0.0)
	b.add_child(cam)
	b.cam = cam
	var hud := MockHud.new()
	hud.name = "MockHud"
	for i in range(25):
		hud._log_lines.append("Log entry %d: broadside volley hit" % (i + 1))
	b.add_child(hud)
	b.hud = hud
	var u1 := {
		"id": "p1", "name": "Harrow One", "tpl": "harrow", "cls": "Cruiser",
		"fac": "sunward", "side": "player", "q": 2, "r": -1,
		"hp": 140, "maxHp": 180, "shp": 45, "shMax": 60, "sh": [15, 15, 15, 0],
		"dead": false, "fled": false,
	}
	var u2 := {
		"id": "e1", "name": "Meridian Spear", "tpl": "spear", "cls": "Frigate",
		"fac": "meridian", "side": "enemy", "q": 5, "r": -2,
		"hp": 0, "maxHp": 70, "shp": 0, "shMax": 20, "sh": [0, 0, 0, 0],
		"dead": true, "fled": false,
	}
	b.V = {
		"round": 3,
		"phase": "player",
		"terrain": {"0,0": "rock", "1,0": "rock", "2,0": "nebula"},
		"units": [u1, u2],
	}
	b.VU = {"p1": u1, "e1": u2}
	b.sel = "p1"
	m.add_child(b)
	m.battle = b
	return m


func _check_open_cancel_pause_and_isolation() -> void:
	var stage := Control.new()
	stage.name = "StageOpenCancel"
	stage.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	stage.process_mode = Node.PROCESS_MODE_ALWAYS
	root.add_child(stage)

	var bg_btn := Button.new()
	bg_btn.name = "BgFocusButton"
	bg_btn.text = "Background Action"
	bg_btn.focus_mode = Control.FOCUS_ALL
	stage.add_child(bg_btn)

	var leak_probe := KeyLeakProbe.new()
	leak_probe.name = "KeyLeakProbe"
	leak_probe.process_mode = Node.PROCESS_MODE_ALWAYS
	stage.add_child(leak_probe)

	var mock_main := _build_mock_battle_main()
	root.add_child(mock_main)

	var notes := PlaytestNotes.new()
	notes.name = "PlaytestNotesTest1"
	notes.main = mock_main
	root.add_child(notes)
	await _frames(2)

	check(not notes.is_processing(), "idle PlaytestNotes has _process disabled (zero per-frame cost)")
	check(notes.layer == 120, "PlaytestNotes mounts on CanvasLayer 120")
	check(notes.process_mode == Node.PROCESS_MODE_ALWAYS, "PlaytestNotes uses PROCESS_MODE_ALWAYS")

	bg_btn.grab_focus()
	await _frames(1)
	check(bg_btn.has_focus(), "background button starts focused before F9")

	# Modified F9 keys must NOT open the modal.
	root.push_input(_make_key(KEY_F9, true, true, false, false))
	root.push_input(_make_key(KEY_F9, true, false, true, false))
	root.push_input(_make_key(KEY_F9, true, false, false, true))
	await _frames(1)
	check(not notes.is_modal_open(), "Ctrl/Shift/Alt+F9 do not open the note box")

	var cap_state := {"calls": 0, "open_during": true}
	notes.capture_image_override = func() -> Image:
		cap_state["calls"] = int(cap_state["calls"]) + 1
		cap_state["open_during"] = notes.is_modal_open()
		var img := Image.create(16, 12, false, Image.FORMAT_RGBA8)
		img.fill(Color(0.9, 0.3, 0.1, 1.0))
		return img

	# Real F9 press opens modal, captures before showing, pauses tree, focuses TextEdit.
	paused = false
	root.push_input(_make_key(KEY_F9, true))
	await _frames(2)
	check(int(cap_state["calls"]) == 1 and not bool(cap_state["open_during"]), "clean screenshot capture runs BEFORE modal becomes visible")
	check(notes.is_modal_open(), "plain F9 opens the Playtest Note modal")
	check(paused, "opening Playtest Note auto-pauses the SceneTree")
	var te := notes.get_text_edit()
	check(te != null and te.has_focus(), "TextEdit is auto-focused on open")

	# Key isolation: battle keys pushed while modal is open must not leak to unhandled_input listeners.
	leak_probe.leaked_keys.clear()
	root.push_input(_make_key(KEY_SPACE, true))
	root.push_input(_make_key(KEY_Q, true))
	await _frames(1)
	check(leak_probe.leaked_keys.is_empty(), "hotkeys do not leak to underlying _unhandled_input while modal is open")

	# Draft and tag preservation on repeated F9 press.
	te.text = "Keep this draft safe"
	var bug_btn := notes.get_tag_button("Bug")
	bug_btn.button_pressed = true
	bug_btn.grab_focus()
	await _frames(1)
	root.push_input(_make_key(KEY_F9, true))
	await _frames(2)
	check(int(cap_state["calls"]) == 1, "repeated F9 does not retake screenshot or overwrite pending capture")
	check(te.text == "Keep this draft safe", "repeated F9 keeps existing draft text intact")
	check(bug_btn.button_pressed, "repeated F9 keeps selected tag chips intact")
	check(te.has_focus(), "repeated F9 refocuses the TextEdit")

	# Esc cancels, restores pause=false, restores prior focus, writes ZERO files/folders.
	root.push_input(_make_key(KEY_ESCAPE, true))
	await _frames(2)
	check(not notes.is_modal_open(), "Esc closes the modal")
	check(not paused, "Esc restores paused = false when game was unpaused")
	check(bg_btn.has_focus(), "Esc restores focus to the previously focused control")
	check(notes.get_session_dir() == "" and _dir_is_empty(_test_root), "cancelling writes zero files and creates no empty session folder")
	check(not notes.is_processing(), "after cancel _process stays disabled")

	# Opening when tree was ALREADY paused restores paused = true on Esc.
	paused = true
	root.push_input(_make_key(KEY_F9, true))
	await _frames(2)
	check(notes.is_modal_open() and paused, "F9 opens cleanly when tree was already paused")
	root.push_input(_make_key(KEY_ESCAPE, true))
	await _frames(2)
	check(not notes.is_modal_open() and paused, "Esc preserves pre-existing paused = true state")
	paused = false

	notes.queue_free()
	mock_main.queue_free()
	stage.queue_free()
	await _frames(2)


func _check_save_png_json_markdown_and_second_note() -> void:
	var mock_main := _build_mock_battle_main()
	root.add_child(mock_main)

	var notes := PlaytestNotes.new()
	notes.name = "PlaytestNotesTest2"
	notes.main = mock_main
	root.add_child(notes)
	await _frames(2)

	var synthetic_color := Color(0.2, 0.5, 0.8, 1.0)
	notes.capture_image_override = func() -> Image:
		var img := Image.create(24, 16, false, Image.FORMAT_RGBA8)
		img.fill(synthetic_color)
		return img

	# Note 1: F9 -> toggle Bug & Visual -> type text -> Ctrl+Enter.
	root.push_input(_make_key(KEY_F9, true))
	await _frames(2)
	check(notes.is_modal_open(), "F9 opens modal for note 1")
	var sub_lbl := notes.get_card().find_child("ContextSubtitle", true, false) as Label
	check(sub_lbl != null and sub_lbl.text == "Battle | Turn 3 | sunward vs meridian | seed 1001",
		"battle subtitle formats live context cleanly (%s)" % (sub_lbl.text if sub_lbl != null else "null"))

	notes.get_tag_button("Bug").button_pressed = true
	notes.get_tag_button("Visual").button_pressed = true
	notes.get_text_edit().text = "  Shield bar clips on narrow width  "
	root.push_input(_make_key(KEY_ENTER, true, true))
	await _frames(2)

	check(not notes.is_modal_open(), "Ctrl+Enter saves and closes modal")
	check(not paused, "Ctrl+Enter restores unpaused state")
	check(notes.get_note_count() == 1, "note counter incremented to 1")
	check(notes.is_toast_visible(), "corner Saved toast shows after saving note #1")
	var toast_panel := notes.find_child("PlaytestToastPanel", true, false) as Control
	check(toast_panel != null and toast_panel.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"Saved toast uses MOUSE_FILTER_IGNORE (non-blocking)")

	var session_dir := notes.get_session_dir()
	check(not session_dir.is_empty() and DirAccess.dir_exists_absolute(session_dir), "session folder created lazily on first save")

	# Verify LATEST_SESSION.txt
	var latest_path := _test_root.path_join("LATEST_SESSION.txt")
	check(FileAccess.file_exists(latest_path), "LATEST_SESSION.txt written in notes root")
	var latest_content := FileAccess.get_file_as_string(latest_path).strip_edges()
	check(latest_content == session_dir, "LATEST_SESSION.txt points to active session folder")

	# Verify PNG on disk
	var png1_path := session_dir.path_join("note_001.png")
	check(FileAccess.file_exists(png1_path), "note_001.png saved on disk")
	var loaded_img := Image.load_from_file(png1_path)
	check(loaded_img != null and loaded_img.get_width() == 24 and loaded_img.get_height() == 16,
		"note_001.png loads back with exact 24x16 dimensions")
	if loaded_img != null and not loaded_img.is_empty():
		var px := loaded_img.get_pixel(4, 4)
		check(absf(px.r - synthetic_color.r) < 0.02 and absf(px.g - synthetic_color.g) < 0.02 and absf(px.b - synthetic_color.b) < 0.02,
			"note_001.png pixel data matches captured Image")

	# Verify JSON on disk
	var json1_path := session_dir.path_join("note_001.json")
	check(FileAccess.file_exists(json1_path), "note_001.json written on disk")
	var parsed1 = JSON.parse_string(FileAccess.get_file_as_string(json1_path))
	check(parsed1 is Dictionary, "note_001.json parses as valid JSON object")
	if parsed1 is Dictionary:
		var d := parsed1 as Dictionary
		check(d.get("id") == "note_001" and int(d.get("index", 0)) == 1, "note_001.json records id and index")
		check(d.get("tags") == ["Bug", "Visual"], "note_001.json records toggled tags in canonical order")
		check(d.get("text") == "Shield bar clips on narrow width", "note_001.json trims and saves note text")
		check(d.get("screenshot") == "note_001.png", "note_001.json links note_001.png")
		check(d.get("screen") == "battle", "note_001.json records battle screen")
		var ws = d.get("window_size", [])
		check(ws is Array and (ws as Array).size() == 2 and int(ws[0]) == 1920 and int(ws[1]) == 1080, "note_001.json records window_size (%s)" % str(ws))
		var s_dict: Dictionary = d.get("settings", {})
		check(s_dict.get("quality") == "max" and not s_dict.has("extra_ignored"), "note_001.json records compact settings subset")
		var ctx: Dictionary = d.get("context", {})
		check(int(ctx.get("seed", 0)) == 1001 and int(ctx.get("turn", 0)) == 3 and ctx.get("phase") == "player",
			"battle context includes seed, turn and phase")
		check(ctx.get("player_faction") == "sunward" and ctx.get("enemy_faction") == "meridian",
			"battle context includes player and enemy factions")
		var sel_u = ctx.get("selected_unit")
		check(sel_u is Dictionary and sel_u.get("id") == "p1" and sel_u.get("code") == "harrow" and int(sel_u.get("shield", 0)) == 45,
			"battle context includes selected_unit details and shield value")
		var hh = ctx.get("hovered_hex", [])
		check(hh is Array and (hh as Array).size() == 2 and int(hh[0]) == 3 and int(hh[1]) == -2, "battle context includes hovered_hex (%s)" % str(hh))
		var cam_d: Dictionary = ctx.get("camera", {})
		check(cam_d.has("position") and cam_d.has("target") and absf(float(cam_d.get("dist", 0.0)) - 165.0) < 0.1,
			"battle context includes camera position, target and distance")
		var units_d: Array = ctx.get("units", [])
		check(units_d.size() == 2 and bool(units_d[0].get("alive")) and not bool(units_d[1].get("alive")),
			"battle context includes compact units array with alive flags")
		var log_d: Array = ctx.get("recent_log", [])
		check(log_d.size() == 20 and str(log_d[0]).begins_with("Log entry 6:") and str(log_d[19]).begins_with("Log entry 25:"),
			"battle context slices recent_log to newest 20 lines")

	# Verify notes.md on note 1
	var md_path := session_dir.path_join("notes.md")
	check(FileAccess.file_exists(md_path), "notes.md created on note 1")
	var md1 := FileAccess.get_file_as_string(md_path)
	check(md1.contains("note_001") and md1.contains("![note_001](note_001.png)") and md1.contains("Bug, Visual") and md1.contains("Shield bar clips on narrow width"),
		"notes.md contains note_001 header, screenshot link, tags and body")
	check(not md1.contains("\u2014") and not md1.contains("\u2013"), "notes.md contains zero em dashes or en dashes")

	# Note 2: headless real capture path (no override -> null image -> screenshot "") + empty text/tags -> "Quick bookmark" via Ctrl+KP_Enter.
	notes.capture_image_override = Callable()
	root.push_input(_make_key(KEY_F9, true))
	await _frames(2)
	check(notes.is_modal_open(), "F9 reopens modal for note 2")
	check(notes.get_text_edit().text == "", "new open clears previous draft text")
	check(not notes.get_tag_button("Bug").button_pressed and not notes.get_tag_button("Visual").button_pressed,
		"new open clears previous tag toggles")
	root.push_input(_make_key(KEY_KP_ENTER, true, true))
	await _frames(2)

	check(not notes.is_modal_open() and notes.get_note_count() == 2, "Ctrl+KP_Enter saves note 2 and increments counter")
	check(notes.get_session_dir() == session_dir, "note 2 reuses the same session folder")
	check(not FileAccess.file_exists(session_dir.path_join("note_002.png")), "headless note 2 skips PNG cleanly without creating an empty file")

	var parsed2 = JSON.parse_string(FileAccess.get_file_as_string(session_dir.path_join("note_002.json")))
	check(parsed2 is Dictionary, "note_002.json parses as valid JSON object")
	if parsed2 is Dictionary:
		var d2 := parsed2 as Dictionary
		check(d2.get("id") == "note_002" and int(d2.get("index", 0)) == 2, "note_002.json increments id and index")
		check(d2.get("text") == "Quick bookmark" and (d2.get("tags") as Array).is_empty(),
			"empty text and empty tags save cleanly as Quick bookmark")
		check(d2.get("screenshot") == "", "headless capture sets screenshot to empty string cleanly")

	var md2 := FileAccess.get_file_as_string(md_path)
	check(md2.contains("note_001") and md2.contains("note_002") and md2.contains("Quick bookmark"),
		"notes.md appends note 2 while preserving note 1")
	check(not md2.contains("\u2014") and not md2.contains("\u2013"), "appended notes.md still contains zero em/en dashes")

	notes.queue_free()
	mock_main.queue_free()
	await _frames(2)


func _check_context_collectors() -> void:
	var notes := PlaytestNotes.new()
	root.add_child(notes)

	# 1. Battle pause menu detection.
	var bm := _build_mock_battle_main()
	var menu_panel := PanelContainer.new()
	menu_panel.visible = true
	bm.battle.hud.add_child(menu_panel)
	bm.battle.hud.menu = menu_panel
	var bp := notes.collect_context(bm)
	check(bp.get("screen") == "menu" and bp.get("context", {}).get("menu_context") == "battle_pause",
		"battle pause menu reports screen=menu while keeping battle context")
	check(PlaytestNotes.format_subtitle(str(bp["screen"]), bp["context"]).begins_with("Pause Menu | Battle"),
		"battle pause subtitle names Pause Menu and Battle")
	bm.queue_free()

	# 2. Campaign map & Shipyard context.
	var cm := MockMain.new()
	var ch := MockCampaignHost.new()
	var cd := MockCampaignData.new()
	cd.rng = MockRng.new()
	cd.RUN = {
		"fac": "hullbreakers",
		"admiral": "kora",
		"sector": 2,
		"curNode": "n_2_1",
		"credits": 240,
		"cpCap": 14,
		"fleet": [
			{"uid": "s1", "name": "Ash Breaker", "tpl": "raider", "mk": 2, "hp": 90, "maxHp": 110},
		],
	}
	cd.page = {"kind": "map", "data": {}, "acts": []}
	cd.modal_d = {"kind": "event", "data": {}, "acts": []}
	ch.C = cd
	cm.add_child(ch)
	cm.campaign = ch

	var cs := notes.collect_context(cm)
	var cctx: Dictionary = cs.get("context", {})
	check(cs.get("screen") == "campaign" and cctx.get("faction") == "hullbreakers" and int(cctx.get("sector", 0)) == 2,
		"campaign collector reads faction and sector")
	check(cctx.get("node") == "n_2_1" and cctx.get("subscreen") == "map" and cctx.get("modal") == "event",
		"campaign collector reads node, subscreen and modal")
	check((cctx.get("fleet") as Array).size() == 1 and int(cctx.get("resources", {}).get("credits", 0)) == 240,
		"campaign collector reads fleet summary and resources")

	cd.page = {"kind": "shipyard", "data": {}, "acts": []}
	cd.modal_d = null
	var sy := notes.collect_context(cm)
	check(sy.get("screen") == "shipyard", "shipyard page resolves screen=shipyard")
	check(PlaytestNotes.format_subtitle(str(sy["screen"]), sy["context"]) == "Shipyard | Sector 2 | hullbreakers",
		"shipyard subtitle formats cleanly")
	cm.queue_free()

	# 3. Title context (plain and settings drawer).
	var tm := MockMain.new()
	var tnode := MockTitle.new()
	tm.add_child(tnode)
	tm.title = tnode
	var ts := notes.collect_context(tm)
	check(ts.get("screen") == "title" and bool(ts.get("context", {}).get("has_save", false)),
		"title collector detects title screen and has_save")
	var sp := PanelContainer.new()
	sp.visible = true
	tnode.add_child(sp)
	tnode.settings_panel = sp
	var tmenu := notes.collect_context(tm)
	check(tmenu.get("screen") == "menu" and tmenu.get("context", {}).get("subscreen") == "settings",
		"title with settings panel reports screen=menu and subscreen=settings")
	tm.queue_free()

	# 4. Null / partial / missing-fields safety (must never crash or emit errors).
	var empty_m := Node.new()
	var u_res := notes.collect_context(empty_m)
	check(u_res.get("screen") == "unknown", "plain Node without battle/campaign/title returns unknown safely")
	empty_m.queue_free()

	var partial_m := MockMain.new()
	var partial_b := Node.new()
	partial_m.battle = partial_b
	var pb_res := notes.collect_context(partial_m)
	check(pb_res.get("screen") == "battle" and pb_res.get("context", {}).get("units") is Array,
		"battle object missing optional fields collects cleanly without errors")
	partial_b.queue_free()
	partial_m.queue_free()

	notes.queue_free()
	await _frames(2)


func _check_responsive_layouts() -> void:
	var cases := [
		[Vector2i(1280, 720), 1.0, "1280x720 Normal"],
		[Vector2i(1920, 1080), 1.0, "1920x1080 Normal"],
		[Vector2i(1920, 1080), 1.3, "1920x1080 Larger"],
		[Vector2i(2560, 1377), 1.0, "2560x1377 Normal"],
	]
	var notes := PlaytestNotes.new()
	notes.name = "PlaytestNotesLayoutCheck"
	root.add_child(notes)
	await _frames(1)

	for entry in cases:
		var sz: Vector2i = entry[0]
		var sc: float = entry[1]
		var label: String = entry[2]
		root.size = sz
		UiScale.set_player(sc)
		await _frames(2)
		notes.open_note()
		await _frames(2)
		var card := notes.get_card()
		var vp_rect := Rect2(Vector2.ZERO, Vector2(sz.x, sz.y))
		var cr := card.get_global_rect()
		var cancel_btn := card.find_child("CancelButton", true, false) as Control
		var save_btn := card.find_child("SaveButton", true, false) as Control
		var fits := vp_rect.grow(1.0).encloses(cr) and cr.size.x >= 280.0 and cr.size.y >= 200.0
		var btns_clear := cancel_btn != null and save_btn != null and not cancel_btn.get_global_rect().grow(-0.5).intersects(save_btn.get_global_rect().grow(-0.5))
		var btns_inside := cancel_btn != null and save_btn != null and cr.grow(1.0).encloses(cancel_btn.get_global_rect()) and cr.grow(1.0).encloses(save_btn.get_global_rect())
		check(fits and btns_clear and btns_inside, "modal layout fits cleanly with zero clipping or button overlap at %s (card %.0fx%.0f)" % [label, cr.size.x, cr.size.y])
		notes.cancel_note()
		await _frames(1)

	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	notes.queue_free()
	await _frames(2)
