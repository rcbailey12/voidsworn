extends SceneTree
# Issue 4121: Headless regression check for the F9 Playtest Note Box (godot/ui/playtest_notes.gd)
# and its lazy Main mount hook.
# Run: godot --headless --path godot --script res://ui/test/playtest_notes_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const PlaytestNotes := preload("res://ui/playtest_notes.gd")
const MainScript := preload("res://main/main.gd")
const BattleScript := preload("res://scenes/battle/battle.gd")
const Campaign := preload("res://campaign/campaign.gd")
const Provenance := preload("res://tools/picture_provenance.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const StaticCaches := preload("res://render/static_caches.gd")

var fails := 0
var _test_root := ""
var _orig_env_dir := ""


class LogTee extends Logger:
	var file: FileAccess

	func _log_message(message: String, _error: bool) -> void:
		if message.begins_with("[playtest_notes]"):
			file.store_string(message)
			file.flush()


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
	var log_text: RichTextLabel = null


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
	var yard_node = null
	var HULLS := {}
	var TB := {}

	func derive(ship: Dictionary) -> Dictionary:
		var tpl := str(ship.get("tpl", ""))
		var base_hp := float((HULLS.get(tpl, {}) as Dictionary).get("hp", 100))
		var mk := int(ship.get("mk", 1))
		return {"maxHp": int(round(base_hp * (1.0 + 0.2 * float(mk - 1))))}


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


class GreedyBattleInputConsumer extends Node:
	var seen_f9 := 0
	var seen_esc := 0

	func _input(event: InputEvent) -> void:
		if event is InputEventKey and (event as InputEventKey).pressed:
			var ke := event as InputEventKey
			if ke.keycode == KEY_F9:
				seen_f9 += 1
			elif ke.keycode == KEY_ESCAPE:
				seen_esc += 1
			var vp := get_viewport()
			if vp != null:
				vp.set_input_as_handled()


class MockFxClock extends Node:
	var now := 0.0


class MockRulesState extends RefCounted:
	var not_ported := ""


class MockEnemyApi extends RefCounted:
	var phase := "enemy"
	var steps := 0
	var R := MockRulesState.new()

	func step() -> Array:
		steps += 1
		phase = "player"
		return []

	func view() -> Dictionary:
		return {}


class PauseTestBattle extends BattleScript:
	func _ready() -> void:
		pass

	func _process(_dt: float) -> void:
		pass

	func _play_batch(_bt: Dictionary) -> void:
		pass

	func _sync(_v: Dictionary) -> void:
		pass

	func _after_batches() -> void:
		pass

	func _refresh_ui() -> void:
		pass

	func _frame_planning() -> void:
		pass

	func _show_rules_halt() -> bool:
		return false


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
	await _check_battle_pause_safety()
	await _check_save_png_json_markdown_and_second_note()
	await _check_log_continuity()
	_check_campaign_seed_and_debrief()
	_check_battle_evidence()
	await _check_io_error_recovery()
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
	check(m_ok.playtest_notes != null and m_ok.playtest_notes.get_parent() == root and m_ok.playtest_notes.get_index() == root.get_child_count() - 1,
		"PlaytestNotes mounts as the last child of SceneTree.root (after Main) for top _input priority")
	var first_id := m_ok.playtest_notes.get_instance_id() if m_ok.playtest_notes != null else 0
	m_ok._mount_playtest_notes()
	check(m_ok.playtest_notes != null and m_ok.playtest_notes.get_instance_id() == first_id,
		"Main._mount_playtest_notes is idempotent")

	# Opus F3: a node added under Main AFTER mount (like Battle deployment skill pick) that swallows
	# all keys in _input() must NOT steal F9 or Esc from PlaytestNotes.
	var greedy := GreedyBattleInputConsumer.new()
	greedy.name = "GreedyBattleInput"
	greedy.process_mode = Node.PROCESS_MODE_ALWAYS
	m_ok.add_child(greedy)
	await _frames(1)
	root.push_input(_make_key(KEY_F9, true))
	await _frames(2)
	check(m_ok.playtest_notes.is_modal_open() and greedy.seen_f9 == 0,
		"PlaytestNotes receives F9 BEFORE greedy _input consumers mounted later inside Main")
	root.push_input(_make_key(KEY_ESCAPE, true))
	await _frames(2)
	check(not m_ok.playtest_notes.is_modal_open() and greedy.seen_esc == 0 and not paused,
		"PlaytestNotes receives Esc BEFORE greedy _input consumers inside Main and restores unpaused state")

	var pn_ref := weakref(m_ok.playtest_notes)
	m_ok.queue_free()
	await _frames(2)
	check(pn_ref.get_ref() == null or not is_instance_valid(pn_ref.get_ref()),
		"Main._exit_tree cleanly frees root-mounted PlaytestNotes with zero leaked nodes")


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

	# Draft and tag preservation on repeated F9 press + Gemini Medium tag untoggle cleanup.
	te.text = "Keep this draft safe"
	var bug_btn := notes.get_tag_button("Bug")
	bug_btn.button_pressed = true
	await _frames(1)
	check(bug_btn.has_theme_stylebox_override("pressed") and bug_btn.get_theme_color("font_color") == UiF2.EMBER_CORE,
		"toggled tag chip applies active ember stylebox and color")
	bug_btn.button_pressed = false
	await _frames(1)
	check(not bug_btn.has_theme_stylebox_override("pressed")
		and not bug_btn.has_theme_stylebox_override("hover_pressed")
		and not bug_btn.has_theme_color_override("font_hover_color")
		and not bug_btn.has_theme_color_override("font_hover_pressed_color"),
		"untoggled tag chip clears active pressed/hover stylebox and font color overrides cleanly")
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


func _check_battle_pause_safety() -> void:
	# Opus F1: F9 pause must freeze mid-action battle.wait(), battle._await_fx() grace clock,
	# and the enemy turn _runner() loop, then resume cleanly when F9 closes.
	var b := PauseTestBattle.new()
	b.name = "PauseTestBattle"
	b.speed = 1.0
	var fx_clock := MockFxClock.new()
	fx_clock.name = "MockFxClock"
	b.add_child(fx_clock)
	b.gfx = fx_clock
	var enemy_api := MockEnemyApi.new()
	b.api = enemy_api
	root.add_child(b)

	var notes := PlaytestNotes.new()
	notes.name = "PlaytestNotesBattlePause"
	root.add_child(notes)
	await _frames(2)

	# 1. Open F9 (sets tree.paused = true) and verify battle.wait(80ms) does NOT fire early.
	paused = false
	root.push_input(_make_key(KEY_F9, true))
	await _frames(2)
	check(notes.is_modal_open() and paused, "F9 pauses SceneTree during active battle")

	var wait_state := {"done": false}
	var run_wait := func() -> void:
		await b.wait(80.0)
		wait_state["done"] = true
	run_wait.call()
	var t_wait0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t_wait0 < 200:
		await process_frame
	check(not bool(wait_state["done"]), "battle.wait(80ms) stays paused for 200ms while F9 modal is open")

	# 2. Enemy turn loop must NOT launch _think() while paused.
	b._runner()
	for _i in 12:
		await process_frame
	check(enemy_api.steps == 0, "battle._runner() enemy turn loop holds without stepping AI while F9 modal is open")

	# 3. _await_fx() grace deadline (FX_WAIT_GRACE_S = 6.0s) must NOT expire on wall clock while paused.
	fx_clock.now = 0.0
	var fx_state := {"done": false, "ok": false}
	var run_fx := func() -> void:
		fx_state["ok"] = await b._await_fx(0.05)
		fx_state["done"] = true
	run_fx.call()
	var t_fx0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t_fx0 < 6250:
		await process_frame
	check(not bool(fx_state["done"]), "battle._await_fx() does not time out after 6.25s wall-clock pause (grace 6.0s)")

	# 4. Close F9 (Esc -> paused = false): wait(), _await_fx() and enemy _runner() all resume cleanly.
	b.last_progress = 1.0
	root.push_input(_make_key(KEY_ESCAPE, true))
	await _frames(2)
	check(not paused and b.last_progress > 1.0, "closing F9 unpauses SceneTree and refreshes battle.last_progress")
	fx_clock.now = 0.1
	var t_res := Time.get_ticks_msec()
	while (not bool(wait_state["done"]) or not bool(fx_state["done"]) or enemy_api.steps < 1 or b.busy) and Time.get_ticks_msec() - t_res < 2000:
		await process_frame
	check(bool(wait_state["done"]), "battle.wait() completes cleanly after F9 closes")
	check(bool(fx_state["done"]) and bool(fx_state["ok"]), "battle._await_fx() resolves true after F9 closes and FX advances")
	check(enemy_api.steps == 1 and enemy_api.phase == "player" and not b.busy,
		"battle._runner() resumes enemy turn cleanly after F9 closes (steps=%d phase=%s busy=%s)" % [enemy_api.steps, enemy_api.phase, str(b.busy)])

	# 5. Retiring battle while paused breaks _await_fx() immediately without stalling quit/retire.
	paused = true
	fx_clock.now = 0.0
	var retire_fx := {"done": false, "ok": true}
	var run_retire_fx := func() -> void:
		retire_fx["ok"] = await b._await_fx(5.0)
		retire_fx["done"] = true
	run_retire_fx.call()
	await _frames(2)
	b._retire()
	await _frames(3)
	check(bool(retire_fx["done"]) and not bool(retire_fx["ok"]),
		"battle._await_fx() exits immediately when battle retires while paused")
	paused = false

	# 6. Astra B2 / Opus N2: removing a paused Battle node directly from SceneTree while _runner()
	# pause loops are active must exit cleanly with zero null get_tree() script errors.
	var b_rem1 := PauseTestBattle.new()
	b_rem1.name = "PauseRemoveBattleLoop1"
	var rem_api1 := MockEnemyApi.new()
	b_rem1.api = rem_api1
	root.add_child(b_rem1)
	await _frames(1)
	paused = true
	var rem1_done := [false]
	var run_rem1 := func() -> void:
		await b_rem1._runner()
		rem1_done[0] = true
	run_rem1.call()
	await _frames(2)
	root.remove_child(b_rem1)
	await _frames(3)
	check(bool(rem1_done[0]) and not b_rem1.is_inside_tree() and rem_api1.steps == 0,
		"removing paused Battle node while _runner() hold/pause loop is active exits cleanly without null get_tree() error")
	paused = false
	b_rem1.free()

	var b_rem2 := PauseTestBattle.new()
	b_rem2.name = "PauseRemoveBattleLoop2"
	var rem_api2 := MockEnemyApi.new()
	b_rem2.api = rem_api2
	b_rem2._threat_busy = true
	root.add_child(b_rem2)
	await _frames(1)
	paused = false
	var rem2_done := [false]
	var run_rem2 := func() -> void:
		await b_rem2._runner()
		rem2_done[0] = true
	run_rem2.call()
	await _frames(1)
	paused = true
	b_rem2._threat_busy = false
	await _frames(2)
	root.remove_child(b_rem2)
	await _frames(3)
	check(bool(rem2_done[0]) and not b_rem2.is_inside_tree() and rem_api2.steps == 0,
		"removing paused Battle node while _runner() enemy pause loop is active exits cleanly without null get_tree() error")
	paused = false
	b_rem2.free()

	notes.queue_free()
	b.queue_free()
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
		var img := Image.create(320, 240, false, Image.FORMAT_RGBA8)
		img.fill(synthetic_color)
		return img

	# Note 1: F9 -> toggle Bug & Visual -> type text -> Ctrl+Enter.
	root.push_input(_make_key(KEY_F9, true))
	await _frames(2)
	check(notes.is_modal_open(), "F9 opens modal for note 1")
	var sub_lbl := notes.get_card().find_child("ContextSubtitle", true, false) as Label
	check(sub_lbl != null and sub_lbl.text == "Battle | Turn 3 | sunward vs meridian | seed 1001",
		"battle subtitle formats live context cleanly (%s)" % (sub_lbl.text if sub_lbl != null else "null"))
	var k_now := UiScale.k_for(Vector2(1920.0, 1080.0))
	var title_lbl := notes.get_card().find_child("TitleLabel", true, false) as Label
	var err_lbl := notes.get_error_label()
	var note_edit := notes.get_text_edit()
	check(title_lbl != null and title_lbl.get_theme_font("font") == GS.sheet_medium()
		and title_lbl.get_theme_font_size("font_size") == UiScale.px(24.0, k_now),
		"TitleLabel keeps GS.sheet_medium at 24 px via OrdersKit")
	check(sub_lbl != null and sub_lbl.get_theme_font("font") == GS.num()
		and sub_lbl.get_theme_font_size("font_size") == UiScale.px(17.0, k_now),
		"ContextSubtitle keeps GS.num at 17 px via OrdersKit")
	check(note_edit != null and note_edit.get_theme_font("font") == GS.sheet_body()
		and note_edit.get_theme_font_size("font_size") == UiScale.px(18.0, k_now),
		"NoteInput inherits GS.sheet_body from UI-F2 theme and holds 18 px via OrdersKit")
	check(err_lbl != null and err_lbl.get_theme_font("font") == GS.sheet_body()
		and err_lbl.get_theme_font_size("font_size") == UiScale.px(17.0, k_now),
		"ErrorLabel keeps GS.sheet_body at 17 px via OrdersKit")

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
	var toast_title := notes.find_child("ToastTitle", true, false) as Label
	var toast_hint := notes.find_child("ToastHint", true, false) as Label
	check(toast_title != null and toast_title.get_theme_font("font") == GS.sheet_medium()
		and toast_title.get_theme_font_size("font_size") == UiScale.px(18.0, k_now),
		"ToastTitle keeps GS.sheet_medium at 18 px via OrdersKit")
	check(toast_hint != null and toast_hint.get_theme_font("font") == GS.num()
		and toast_hint.get_theme_font_size("font_size") == UiScale.px(17.0, k_now),
		"ToastHint keeps GS.num at 17 px via OrdersKit")

	var session_dir := notes.get_session_dir()
	check(not session_dir.is_empty() and DirAccess.dir_exists_absolute(session_dir), "session folder created lazily on first save")

	# Verify LATEST_SESSION.txt
	var latest_path := _test_root.path_join("LATEST_SESSION.txt")
	check(FileAccess.file_exists(latest_path), "LATEST_SESSION.txt written in notes root")
	var latest_content := FileAccess.get_file_as_string(latest_path).strip_edges()
	check(latest_content == session_dir, "LATEST_SESSION.txt points to active session folder")

	# Verify PNG and provenance sidecar on disk
	var png1_path := session_dir.path_join("note_001.png")
	var prov1_path := png1_path + ".provenance.json"
	check(FileAccess.file_exists(png1_path), "note_001.png saved on disk")
	check(FileAccess.file_exists(prov1_path), "note_001.png.provenance.json stamped by shared Provenance.save_png")
	var prov1 = JSON.parse_string(FileAccess.get_file_as_string(prov1_path))
	check(prov1 is Dictionary and int(prov1.get("schema", 0)) == 1 and prov1.get("picture_name") == "note_001.png" and str(prov1.get("stage", "")) in Provenance.STAGES,
		"note_001.png.provenance.json carries valid provenance schema and stage")
	var loaded_img := Image.load_from_file(png1_path)
	check(loaded_img != null and loaded_img.get_width() == 320 and loaded_img.get_height() == 240,
		"note_001.png loads back with exact 320x240 dimensions")
	if loaded_img != null and not loaded_img.is_empty():
		var px := loaded_img.get_pixel(300, 10)
		check(absf(px.r - synthetic_color.r) < 0.02 and absf(px.g - synthetic_color.g) < 0.02 and absf(px.b - synthetic_color.b) < 0.02,
			"note_001.png pixel data matches captured Image outside bottom-left provenance strip")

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
	var ts_local1 := str((parsed1 as Dictionary).get("timestamp_local", "")) if parsed1 is Dictionary else ""
	check(not ts_local1.is_empty() and md1.contains("## note_001 (%s)" % ts_local1) and not md1.contains("## note_001 | "),
		"notes.md formats note_001 timestamp heading in parentheses without field pipe joiner")
	check(not md1.contains("\u2014") and not md1.contains("\u2013"), "notes.md contains zero em dashes or en dashes")

	# Rapid repeat F9 within 2s while Saved toast is still visible must hide toast BEFORE capture.
	var repeat_toast_visible := [true]
	notes.capture_image_override = func() -> Image:
		repeat_toast_visible[0] = notes.is_toast_visible()
		return null
	check(notes.is_toast_visible(), "Saved toast is still visible immediately before rapid repeat F9")
	root.push_input(_make_key(KEY_F9, true))
	await _frames(2)
	check(not bool(repeat_toast_visible[0]), "repeat F9 hides active Saved toast BEFORE capturing screenshot")
	check(notes.is_modal_open(), "F9 reopens modal for note 2")
	check(notes.get_text_edit().text == "", "new open clears previous draft text")
	check(not notes.get_tag_button("Bug").button_pressed and not notes.get_tag_button("Visual").button_pressed,
		"new open clears previous tag toggles")
	notes.capture_image_override = Callable()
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


func _check_log_continuity() -> void:
	var notes := PlaytestNotes.new()
	notes.capture_image_override = func() -> Image: return Image.create_empty(64, 36, false, Image.FORMAT_RGBA8)
	var source := _test_root.path_join("running.log")
	notes.engine_log_override = source
	var tee := LogTee.new()
	tee.file = FileAccess.open(source, FileAccess.WRITE)
	tee.file.store_string("intact prefix\n".repeat(300))
	OS.add_logger(tee)
	root.add_child(notes)
	await _frames()
	notes.open_note()
	var saved := notes.save_note()
	var dir := notes.get_session_dir()
	var path := dir.path_join("godot.log")
	check(saved.get("ok") == true and FileAccess.file_exists(path), "first note saves the live log")
	tee.file.close()
	DirAccess.remove_absolute(source)
	check(notes._copy_engine_log("source missing") == "godot.log" and notes._log_warning.contains("Kept the previous copy."),
		"a missing source keeps the link to the saved log")
	notes.engine_log_override = _test_root.path_join("unrelated.log")
	check(notes._copy_engine_log("different source") == "" and notes._log_warning.is_empty(),
		"an unrelated missing override has no link or stale warning")
	notes.engine_log_override = source
	tee.file = FileAccess.open(source, FileAccess.WRITE)
	tee.file.store_buffer(FileAccess.get_file_as_bytes(path))
	tee.file.store_string("large clean extension\n".repeat(4000))
	notes.open_note()
	var intact := FileAccess.get_file_as_bytes(path)
	check(intact.size() > 65536 and notes._log_marker_seen and intact.get_string_from_utf8().count(notes._log_marker) == 1,
		"clean growth beyond the tail window preserves the single session banner")

	# Replace the open source between opening and saving so every snapshot still
	# receives its fresh ownership line, just like the sparse Windows log.
	var zeros := PackedByteArray()
	zeros.resize(44211)
	zeros.fill(0)
	tee.file.close()
	tee.file = FileAccess.open(source, FileAccess.WRITE)
	tee.file.store_buffer(zeros)
	tee.file.store_string("impact after rotation\n")
	saved = notes.save_note()
	var record: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("note_002.json")))
	var part := str(record.get("engine_log", ""))
	var tail := FileAccess.get_file_as_bytes(dir.path_join(part))
	check(saved.get("ok") == true and FileAccess.get_file_as_bytes(path) == intact and part == "godot_part_02.log"
		and not tail.has(0) and tail.get_string_from_utf8().begins_with("impact after rotation"),
		"44,211 sparse bytes cannot replace the original and the clean tail is kept")
	check(str(record.get("log_warning")).contains("NUL") and FileAccess.get_file_as_string(dir.path_join("notes.md")).contains(record["log_warning"]),
		"JSON and Markdown both warn about the split log")

	tee.file.store_string("next impact\n")
	notes.open_note()
	saved = notes.save_note()
	check(saved["record"]["engine_log"] == part and not FileAccess.file_exists(dir.path_join("godot_part_03.log"))
		and FileAccess.get_file_as_string(dir.path_join(part)).contains("next impact"),
		"opening and saving again extends the same sparse continuation")
	notes.open_note()
	tail = FileAccess.get_file_as_bytes(dir.path_join(part))
	tee.file.close()
	tee.file = FileAccess.open(source, FileAccess.WRITE)
	tee.file.store_buffer(intact)
	tee.file.store_string("before gap\n")
	tee.file.store_8(0)
	tee.file.store_string("after gap\n")
	saved = notes.save_note()
	var split := FileAccess.get_file_as_bytes(dir.path_join(saved["record"]["engine_log"]))
	check(saved["record"]["engine_log"] == "godot_part_03.log" and FileAccess.get_file_as_bytes(path) == intact and not split.has(0)
		and split.get_string_from_utf8().contains("before gap\nafter gap\n"),
		"even a longer copy with the correct prefix rejects embedded NULs and keeps both lines")

	var expected_part := 4
	for sample in [notes._log_marker + "\nshort\n", "replacement without banner\n".repeat(5000)]:
		notes.open_note()
		tee.file.close()
		tee.file = FileAccess.open(source, FileAccess.WRITE)
		tee.file.store_string(sample)
		saved = notes.save_note()
		var next: Dictionary = saved["record"]
		var name := str(next["engine_log"])
		check(saved["ok"] and FileAccess.get_file_as_bytes(path) == intact and not str(next["log_warning"]).is_empty()
			and name == "godot_part_%02d.log" % expected_part and FileAccess.get_file_as_string(dir.path_join(name)).begins_with(sample)
			and FileAccess.get_file_as_bytes(dir.path_join(part)) == tail, "short or rotated source gets a separate continuation")
		tee.file.store_string("more evidence\n")
		check(notes._copy_engine_log("continued") == name and FileAccess.get_file_as_string(dir.path_join(name)).contains("more evidence"),
			"a clean rotated source grows in its current part")
		expected_part += 1
	OS.remove_logger(tee)
	tee.file.close()
	notes.open_note()
	saved = notes.save_note()
	check(saved["ok"] and saved["record"]["engine_log"] == "godot.log" and FileAccess.get_file_as_bytes(path) == intact
		and not FileAccess.file_exists(path + ".tmp"), "a foreign source cannot supply a continuation or replace the saved log")
	notes.free()

	# A corrupt first capture has no original. A later clean source without
	# a previously captured banner should still clear the warning.
	var first := PlaytestNotes.new()
	first.engine_log_override = source
	root.add_child(first)
	first._ensure_session_dir()
	tee.file = FileAccess.open(source, FileAccess.WRITE)
	tee.file.store_buffer(zeros)
	OS.add_logger(tee)
	check(first._copy_engine_log("first split") == "godot_part_02.log" and first._log_warning.contains("No intact godot.log"),
		"a corrupt first capture does not claim to have kept an original")
	tee.file.close()
	tee.file = FileAccess.open(source, FileAccess.WRITE)
	check(first._copy_engine_log("healthy") == "godot.log" and not first._log_marker_seen and first._log_warning.is_empty(),
		"a healthy copy clears the warning even without a captured banner")
	OS.remove_logger(tee)
	tee.file.close()
	first.free()


func _check_campaign_seed_and_debrief() -> void:
	var c := Campaign.new()
	check(c.load_tables().is_empty(), "campaign tables load")
	c.fixed_clock = true
	c.playtest_default = true
	c.seed_rng(0xfedcba98)
	c.newRun("sekhmar", "eclipse")
	c.rnd()
	c.RUN["sector"] = 3
	c.saveRun()
	c.load_save_text(c.save_text())
	check(c.rng.rng_u32() != 0xfedcba98 and c.RUN.get("seed") == 0xfedcba98 and c.SAVED_RUN.get("seed") == 0xfedcba98,
		"launch seed survives campaign draws and save round trip")
	var host := {"C": c, "opts": {"seed": 123, "continue": true}}
	c.show_page("shipyard", {}, [])
	var yard: Dictionary = PlaytestNotes._collect_campaign_context(host)["context"]
	check(yard["seed"] == 0xfedcba98 and yard["faction"] == "eclipse", "shipyard uses saved launch seed over host options")
	c.SAVED_RUN.erase("seed")
	c.load_save_text(c.save_text())
	var legacy := PlaytestNotes._collect_campaign_context({"C": {"RUN": c.SAVED_RUN}, "opts": host["opts"]})
	check(c.SAVED_RUN.get("fac") == "eclipse" and legacy["context"]["seed"] == null, "legacy save loads without a guessed seed")
	c.picked_faction = "sunward"
	c.picked_admiral = "vex"
	c.endRun(false)
	var ctx: Dictionary = PlaytestNotes._collect_campaign_context(host)["context"]
	check(c.RUN == null and ctx["subscreen"] == "end" and ctx["faction"] == "eclipse" and ctx["admiral"] == "sekhmar"
		and ctx["sector"] == 3 and ctx["seed"] == 0xfedcba98 and not ctx["fleet"].is_empty()
		and ctx["fleet"][0]["tpl"] == c.page["data"]["run"]["fleet"][0]["tpl"], "Debrief retains Umbra's finished Eclipse run")


func _check_battle_evidence() -> void:
	var ship := RefCounted.new()
	ship.set_meta("last_hit", [Vector3.ZERO, Vector3.UP, 31.25])
	ship.set_meta("death_start", 31.5)
	ship.set_meta("death_split", 32.0)
	var shots := {}
	for i in 25:
		shots[str(i)] = i
	var battle := {
		"V": {"obj": {"type": "hold", "score": 2}, "units": [{"id": "s1", "tpl": "harrow", "facing": 4, "q": 2, "r": 3}]},
		"hover": Vector2i(2, 3), "views": {"s1": {"code": "A16"}, "s2": {"code": "D21_23"}},
		"_cut_plate_target": "s2", "game_t": 40.0, "kill_hold_until": 42.5, "shot_at": shots,
		"gfx": {"now": 32.25, "ships": {"s2": ship}}, "cam_director": {"last_shot_cut_end": -INF},
	}
	var ctx: Dictionary = JSON.parse_string(JSON.stringify(PlaytestNotes._collect_battle_context(battle)))
	check(ctx["units"][0]["tpl"] == "harrow" and ctx["units"][0]["facing"] == 4 and ctx["objective"]["kind"] == "hold"
		and ctx["objective"]["state"]["score"] == 2 and ctx["hovered_hull_code"] == "A16" and ctx["camera_target_hull_code"] == "D21_23",
		"battle JSON preserves hull codes, facing, template and objective progress")
	var events: Array = ctx["recent_events"]
	check(events.size() == 20 and events[-3]["kind"] == "impact" and events[-3]["fx_at"] == 31.25
		and events[-2]["kind"] == "death_start" and events[-1]["fx_at"] == 32 and ctx["kill_hold_until"] == 42.5
		and ctx["last_shot_cut_end"] == null and ctx["fx_now"] == 32.25, "battle JSON keeps bounded FX history and separate kill camera clock")


func _check_io_error_recovery() -> void:
	# Astra B1 + Gemini High: I/O failures must keep modal open, preserve draft/tags/image,
	# display inline error, never truncate existing notes.md, and allow clean retry after recovery.
	var io_base := _test_root.path_join("io_err_test")
	DirAccess.make_dir_recursive_absolute(io_base)
	var saved_env := OS.get_environment("PLAYTEST_NOTES_DIR")

	# 1. Unwritable notes root (colliding regular file at PLAYTEST_NOTES_DIR).
	var blocked_root := io_base.path_join("blocked_root_file")
	var bf := FileAccess.open(blocked_root, FileAccess.WRITE)
	bf.store_string("not a dir")
	bf.close()
	OS.set_environment("PLAYTEST_NOTES_DIR", blocked_root)

	var notes := PlaytestNotes.new()
	notes.name = "PlaytestNotesIoErr"
	root.add_child(notes)
	await _frames(1)

	notes.capture_image_override = func() -> Image:
		var img := Image.create(320, 240, false, Image.FORMAT_RGBA8)
		img.fill(Color(0.3, 0.7, 0.4, 1.0))
		return img

	notes.open_note()
	await _frames(2)
	notes.get_text_edit().text = "Preserve draft on I/O failure"
	notes.get_tag_button("Bug").button_pressed = true
	var res_dir_fail := notes.save_note()
	await _frames(1)
	var err_lbl := notes.get_error_label()
	check(not bool(res_dir_fail.get("ok", true)) and notes.is_modal_open() and notes.get_note_count() == 0,
		"unwritable notes root keeps modal open and does not increment note count")
	check(notes.get_text_edit().text == "Preserve draft on I/O failure" and notes.get_tag_button("Bug").button_pressed,
		"unwritable notes root keeps draft text and selected tags intact")
	check(err_lbl != null and err_lbl.visible and notes.get_error_text().contains("Could not save note"),
		"unwritable notes root displays inline error inside modal card")

	# Clear obstacle by pointing PLAYTEST_NOTES_DIR to a writable folder and retry -> succeeds as note_001!
	var good_root := io_base.path_join("writable_root")
	OS.set_environment("PLAYTEST_NOTES_DIR", good_root)
	var res_dir_ok := notes.save_note()
	await _frames(2)
	check(bool(res_dir_ok.get("ok", false)) and not notes.is_modal_open() and notes.get_note_count() == 1,
		"retry after fixing unwritable root succeeds cleanly as note_001")
	var sess_dir := notes.get_session_dir()
	var md_path := sess_dir.path_join("notes.md")
	var md_before := FileAccess.get_file_as_string(md_path)
	check(FileAccess.file_exists(sess_dir.path_join("note_001.png")) and FileAccess.file_exists(sess_dir.path_join("note_001.json")),
		"retry after root failure writes preserved screenshot and note_001.json")

	# 2. Colliding directory at note_002.json -> keeps modal open, rolls back note_002.png, preserves notes.md.
	var collide_json := sess_dir.path_join("note_002.json")
	DirAccess.make_dir_recursive_absolute(collide_json)
	notes.open_note()
	await _frames(2)
	notes.get_text_edit().text = "Retry after json collision"
	notes.get_tag_button("Visual").button_pressed = true
	var res_json_fail := notes.save_note()
	await _frames(1)
	check(not bool(res_json_fail.get("ok", true)) and notes.is_modal_open() and notes.get_note_count() == 1,
		"JSON write failure keeps modal open and does not advance note index")
	check(notes.get_text_edit().text == "Retry after json collision" and notes.get_tag_button("Visual").button_pressed,
		"JSON write failure keeps draft text and tags intact")
	check(not FileAccess.file_exists(sess_dir.path_join("note_002.png")) and FileAccess.get_file_as_string(md_path) == md_before,
		"JSON write failure leaves no orphan PNG and preserves existing notes.md byte-for-byte")
	DirAccess.remove_absolute(collide_json)
	var res_json_ok := notes.save_note()
	await _frames(2)
	check(bool(res_json_ok.get("ok", false)) and not notes.is_modal_open() and notes.get_note_count() == 2,
		"retry after removing note_002.json obstacle succeeds as note_002")
	check(FileAccess.file_exists(sess_dir.path_join("note_002.png")) and FileAccess.file_exists(sess_dir.path_join("note_002.json")),
		"retry after JSON obstacle writes note_002.png and note_002.json cleanly")

	# 3. Colliding directory at notes.md in a fresh session -> fails cleanly, keeps draft, rolls back note_001.json, retry succeeds.
	var notes_md_test := PlaytestNotes.new()
	notes_md_test.name = "PlaytestNotesMdErr"
	root.add_child(notes_md_test)
	await _frames(1)
	var md_sess := io_base.path_join("md_collision_sess")
	DirAccess.make_dir_recursive_absolute(md_sess)
	notes_md_test._notes_root = io_base
	notes_md_test._session_name = "md_collision_sess"
	notes_md_test._session_dir = md_sess
	var collide_md := md_sess.path_join("notes.md")
	DirAccess.make_dir_recursive_absolute(collide_md)
	notes_md_test.open_note()
	await _frames(2)
	notes_md_test.get_text_edit().text = "Retry after notes.md obstacle"
	var res_md_fail := notes_md_test.save_note()
	await _frames(1)
	check(not bool(res_md_fail.get("ok", true)) and notes_md_test.is_modal_open() and notes_md_test.get_note_count() == 0,
		"notes.md write failure keeps modal open and does not increment note count")
	check(not FileAccess.file_exists(md_sess.path_join("note_001.json")) and notes_md_test.get_error_text().contains("notes.md"),
		"notes.md failure rolls back partial note_001.json and reports notes.md in inline error")
	DirAccess.remove_absolute(collide_md)
	var res_md_ok := notes_md_test.save_note()
	await _frames(2)
	check(bool(res_md_ok.get("ok", false)) and not notes_md_test.is_modal_open() and notes_md_test.get_note_count() == 1,
		"retry after clearing notes.md obstacle succeeds cleanly")

	# 4. Astra B1 / Opus N1: provenance sidecar collision must NOT quit Godot, must clean up any partial PNG,
	# keep modal open with draft/tags/_pending_image intact and inline error visible, and allow clean retry.
	var notes_prov_test := PlaytestNotes.new()
	notes_prov_test.name = "PlaytestNotesProvErr"
	root.add_child(notes_prov_test)
	await _frames(1)
	var prov_color := Color(0.7, 0.25, 0.6, 1.0)
	notes_prov_test.capture_image_override = func() -> Image:
		var img := Image.create(320, 240, false, Image.FORMAT_RGBA8)
		img.fill(prov_color)
		return img
	var prov_sess := io_base.path_join("prov_collision_sess")
	DirAccess.make_dir_recursive_absolute(prov_sess)
	notes_prov_test._notes_root = io_base
	notes_prov_test._session_name = "prov_collision_sess"
	notes_prov_test._session_dir = prov_sess
	var prov_png_path := prov_sess.path_join("note_001.png")
	var collide_prov := prov_png_path + ".provenance.json"
	DirAccess.make_dir_recursive_absolute(collide_prov)

	notes_prov_test.open_note()
	await _frames(2)
	notes_prov_test.get_text_edit().text = "Retry after provenance sidecar collision"
	notes_prov_test.get_tag_button("Visual").button_pressed = true
	var res_prov_fail := notes_prov_test.save_note()
	await _frames(1)
	var prov_err_lbl := notes_prov_test.get_error_label()
	check(not bool(res_prov_fail.get("ok", true)) and not str(res_prov_fail.get("error", "")).is_empty(),
		"provenance sidecar failure returns ok=false with error without exiting Godot")
	check(not FileAccess.file_exists(prov_png_path) and not FileAccess.file_exists(prov_sess.path_join("note_001.json"))
		and not FileAccess.file_exists(prov_sess.path_join("notes.md")) and DirAccess.dir_exists_absolute(collide_prov),
		"provenance sidecar failure cleans up stray note_001.png without deleting colliding directory")
	check(notes_prov_test.is_modal_open() and notes_prov_test.get_note_count() == 0
		and notes_prov_test.get_text_edit().text == "Retry after provenance sidecar collision"
		and notes_prov_test.get_tag_button("Visual").button_pressed
		and notes_prov_test._pending_image != null and not notes_prov_test._pending_image.is_empty(),
		"provenance sidecar failure keeps modal open with draft, tags and pending image intact")
	check(prov_err_lbl != null and prov_err_lbl.visible and notes_prov_test.get_error_text().contains("Could not save note"),
		"provenance sidecar failure displays inline error inside modal")

	DirAccess.remove_absolute(collide_prov)
	var res_prov_ok := notes_prov_test.save_note()
	await _frames(2)
	check(bool(res_prov_ok.get("ok", false)) and not notes_prov_test.is_modal_open() and notes_prov_test.get_note_count() == 1,
		"retry after removing colliding .provenance.json directory succeeds cleanly")
	var retried_img := Image.load_from_file(prov_png_path)
	var retried_prov = JSON.parse_string(FileAccess.get_file_as_string(collide_prov))
	var retried_json = JSON.parse_string(FileAccess.get_file_as_string(prov_sess.path_join("note_001.json")))
	var retried_md := FileAccess.get_file_as_string(prov_sess.path_join("notes.md"))
	check(retried_img != null and retried_img.get_width() == 320 and retried_img.get_height() == 240,
		"retry after provenance failure writes valid 320x240 note_001.png")
	check(retried_prov is Dictionary and int(retried_prov.get("schema", 0)) == 1 and retried_prov.get("picture_name") == "note_001.png",
		"retry after provenance failure writes valid note_001.png.provenance.json")
	check(retried_json is Dictionary and retried_json.get("id") == "note_001" and retried_json.get("screenshot") == "note_001.png"
		and retried_json.get("text") == "Retry after provenance sidecar collision" and retried_json.get("tags") == ["Visual"],
		"retry after provenance failure writes valid note_001.json with preserved draft and tags")
	check(retried_md.contains("note_001") and retried_md.contains("![note_001](note_001.png)")
		and retried_md.contains("Retry after provenance sidecar collision"),
		"retry after provenance failure writes valid notes.md entry")

	var bad_stage_img := Image.create(320, 240, false, Image.FORMAT_RGBA8)
	var bad_stage_path := prov_sess.path_join("bad_stage.png")
	var bad_stage_err := Provenance.save_png(bad_stage_img, bad_stage_path, "invalid stage", false, false)
	check(bad_stage_err != OK and not FileAccess.file_exists(bad_stage_path),
		"non-fatal provenance save_png returns non-OK on invalid stage without exiting Godot")

	OS.set_environment("PLAYTEST_NOTES_DIR", saved_env)
	notes.queue_free()
	notes_md_test.queue_free()
	notes_prov_test.queue_free()
	await _frames(2)


func _check_context_collectors() -> void:
	var notes := PlaytestNotes.new()
	root.add_child(notes)

	# 1. Battle pause menu detection + real resolved V["map"]["map"] over cfg["map"]="random".
	var bm := _build_mock_battle_main()
	bm.battle.battle_cfg["map"] = "random"
	bm.battle.V["map"] = {"map": "storm"}
	var menu_panel := PanelContainer.new()
	menu_panel.visible = true
	bm.battle.hud.add_child(menu_panel)
	bm.battle.hud.menu = menu_panel
	var bp := notes.collect_context(bm)
	check(bp.get("screen") == "menu" and bp.get("context", {}).get("menu_context") == "battle_pause",
		"battle pause menu reports screen=menu while keeping battle context")
	check(bp.get("context", {}).get("map") == "storm",
		"battle collector resolves actual map from V.map.map instead of cfg.map=random (%s)" % str(bp.get("context", {}).get("map")))
	check(PlaytestNotes.format_subtitle(str(bp["screen"]), bp["context"]).begins_with("Pause Menu | Battle"),
		"battle pause subtitle names Pause Menu and Battle")
	bm.queue_free()

	# 2. Campaign map & Shipyard context (immutable seed, rng_state, derived max_hp, omitted max_hp, JSON-safe node).
	var cm := MockMain.new()
	var ch := MockCampaignHost.new()
	ch.opts = {}
	var cd := MockCampaignData.new()
	cd.rng = MockRng.new()
	cd.HULLS = {"raider": {"hp": 100}}
	cd.TB = {"ok": true}
	cd.RUN = {
		"fac": "hullbreakers",
		"admiral": "kora",
		"sector": 2,
		"curNode": "n_2_1",
		"credits": 240,
		"cpCap": 14,
		"fleet": [
			{"uid": "s1", "name": "Ash Breaker", "tpl": "raider", "mk": 2, "hp": 90, "mods": [], "cap": {"perks": []}},
			{"uid": "s2", "name": "Unknown Hull", "tpl": "missing_hull", "mk": 1, "hp": 50},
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
	check(cctx.get("seed") == null and int(cctx.get("rng_state", 0)) == 778899,
		"campaign collector never reports mutating rng_s as seed and records rng_state separately")
	check(cctx.get("node") == "n_2_1" and cctx.get("subscreen") == "map" and cctx.get("modal") == "event",
		"campaign collector reads node, subscreen and modal")
	var fleet_list: Array = cctx.get("fleet", [])
	check(fleet_list.size() == 2 and int((fleet_list[0] as Dictionary).get("max_hp", 0)) == 120 and not (fleet_list[1] as Dictionary).has("max_hp"),
		"campaign collector derives max_hp via derive(ship) when available and omits max_hp cleanly when unavailable")
	check(int(cctx.get("resources", {}).get("credits", 0)) == 240,
		"campaign collector reads fleet resources")

	# Immutable seed present in opts + Object yard_node converted to JSON-safe scalar.
	ch.opts = {"seed": 4242}
	cd.RUN.erase("curNode")
	var obj_node := Node.new()
	obj_node.name = "YardStopObject"
	cd.yard_node = obj_node
	var cs_obj := notes.collect_context(cm)
	var cctx_obj: Dictionary = cs_obj.get("context", {})
	var serialized_obj := JSON.stringify(cctx_obj)
	var reparsed_obj = JSON.parse_string(serialized_obj)
	check(int(cctx_obj.get("seed", 0)) == 4242 and cctx_obj.get("node") is String and reparsed_obj is Dictionary,
		"campaign collector preserves immutable opts.seed and serializes Object yard_node cleanly for JSON")
	obj_node.free()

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
	check(PlaytestNotes.format_subtitle(str(tmenu["screen"]), tmenu["context"]) == "Menu | settings",
		"title settings menu subtitle preserves Menu | settings format")
	tm.queue_free()

	# 4. Opus F4: freed Object instances in battle/campaign/title member slots must NOT error on is_instance_valid/is checks.
	var freed_m := MockMain.new()
	var freed_b := MockBattle.new()
	var freed_hud := MockHud.new()
	var dead_menu := PanelContainer.new()
	var dead_end := Control.new()
	var dead_rtl := RichTextLabel.new()
	var dead_cam := Node3D.new()
	freed_hud.menu = dead_menu
	freed_hud.end_block = dead_end
	freed_hud.log_text = dead_rtl
	freed_b.hud = freed_hud
	freed_b.cam = dead_cam
	freed_m.battle = freed_b
	dead_menu.free()
	dead_end.free()
	dead_rtl.free()
	dead_cam.free()
	var freed_b_res := notes.collect_context(freed_m)
	check(freed_b_res.get("screen") == "battle", "freed battle menu/end_block/log_text/cam references collect cleanly without errors")
	freed_hud.free()
	freed_b.free()
	var freed_t := MockTitle.new()
	var dead_sp := PanelContainer.new()
	var dead_kb := Control.new()
	freed_t.settings_panel = dead_sp
	freed_t.key_bindings_drawer = dead_kb
	freed_m.battle = null
	freed_m.title = freed_t
	dead_sp.free()
	dead_kb.free()
	var freed_t_res := notes.collect_context(freed_m)
	check(freed_t_res.get("screen") == "title", "freed title settings_panel/key_bindings_drawer references collect cleanly without errors")
	freed_t.free()
	freed_m.free()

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
