extends SceneTree
# Issue 2738: send F8 and Z through a real board's input path using a disposable profile.

const GUARD := preload("res://tools/ci/check_guard.gd")
const BOARD := preload("res://render/board.gd")
const BL := preload("res://world/board_look.gd")
const API := preload("res://rules/battle_api.gd")
const DEV := "VS_BOARD_LOOK_DEV"
const OVERRIDE := "VS_BOARD_LOOK"

var failures := 0


func _init() -> void:
	GUARD.arm(self, "board_look_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> bool:
	if not ok:
		failures += 1
		printerr("FAIL: " + message)
	return ok


func _key(code: Key) -> void:
	for pressed in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.pressed = pressed
		root.push_input(event)


func _saved_look() -> String:
	var cf := ConfigFile.new()
	if cf.load(BL.CFG) != OK:
		return ""
	return str(cf.get_value("board", "look", ""))


func _player(api: API, original: String) -> void:
	OS.unset_environment(DEV)
	OS.unset_environment(OVERRIDE)
	BL.look = ""
	var board := BOARD.new()
	root.add_child(board)
	await board.build(api)
	var opened := BL.current()
	_check(opened == "cine" and board._look_btn.visible, "player opens cine with Grid visible despite the old today file")
	_key(KEY_F8)
	var after_f8 := BL.current()
	_check(after_f8 == opened and not board._toast.visible, "player F8 changes neither the look nor the toast")
	_key(KEY_Z)
	var grid_on: bool = BL.tactical and BL.spec()["grid"] == "tactical" and board._look_btn.button_pressed
	_key(KEY_Z)
	var grid_off: bool = not BL.tactical and BL.spec()["grid"] == "holo" and not board._look_btn.button_pressed
	_check(grid_on and grid_off, "player Z toggles the full grid and its button both ways")
	BL.set_look("living")
	_check(FileAccess.get_file_as_string(BL.CFG) == original, "player inputs and look setter leave the old file untouched")
	OS.set_environment(OVERRIDE, "holo")
	BL.look = ""
	var with_override := BL.current()
	_check(with_override == "cine", "the trial environment override alone cannot change the player look")
	print("player opened=%s after_F8=%s Z_on=%s Z_off=%s saved=%s with_override=%s" %
		[opened, after_f8, grid_on, grid_off, _saved_look(), with_override])
	board.free()


func _developer(api: API) -> void:
	OS.set_environment(DEV, "1")
	OS.unset_environment(OVERRIDE)
	BL.look = ""
	_check(BL.current() == "today", "developer mode reads the old today file")
	BL.set_look("living", false)
	_check(BL.current() == "living" and _saved_look() == "today", "explicit bench look changes memory only")
	OS.set_environment(OVERRIDE, "cine")
	BL.look = ""
	var board := BOARD.new()
	root.add_child(board)
	await board.build(api)
	_check(BL.current() == "cine" and _saved_look() == "today", "developer environment override wins without saving")
	var cycle: Array[String] = []
	var saved: Array[String] = []
	var reloaded := ""
	for expected in ["today", "holo", "living", "cine"]:
		_key(KEY_F8)
		cycle.append(BL.current())
		saved.append(_saved_look())
		_check(cycle.back() == expected and saved.back() == expected, "developer F8 selects and saves " + expected)
		if expected == "living":
			OS.unset_environment(OVERRIDE)
			BL.look = ""
			reloaded = BL.current()
			_check(reloaded == "living", "developer startup reads the saved living look back from disk")
	_check(board._toast.visible and board._look_btn.visible, "developer cycle shows its toast and returns to the cine Grid button")
	print("developer F8 cycle=%s saved=%s reloaded=%s" % [cycle, saved, reloaded])
	board.free()


func _run() -> void:
	var profile := ProjectSettings.globalize_path("user://").replace("\\", "/")
	if not _check(profile.contains("/godot_checks/xdg/"), "use a disposable game check profile for board_look.cfg"):
		quit(1)
		return
	var api := API.new()
	var error := api.load_rules()
	if not _check(error.is_empty(), error):
		quit(1)
		return
	api.new_battle_scenario("s1", 1001)
	var legacy := ConfigFile.new()
	legacy.set_value("board", "look", "today")
	legacy.set_value("board", "fixture", "must stay untouched in player mode")
	var args := OS.get_cmdline_user_args()
	if not args.has("developer"):
		if _check(legacy.save(BL.CFG) == OK, "could not write the disposable player fixture"):
			await _player(api, FileAccess.get_file_as_string(BL.CFG))
	if not args.has("player"):
		if _check(legacy.save(BL.CFG) == OK, "could not write the disposable developer fixture"):
			await _developer(api)
	print("board_look_check: " + ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(0 if failures == 0 else 1)
