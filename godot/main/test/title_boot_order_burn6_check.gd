extends SceneTree
# godot --headless --path godot --script res://main/test/title_boot_order_burn6_check.gd
# Issue 4587 (Refs 4366): the title froze for 3.2 to 3.6 s one frame after its first paint. Godot compiles scripts behind
# one lock, and the F9 note box was loaded after the battle read had started, so it waited for every battle script.
# This runs Main's real windowed launch with a made-up first draw and stops the clock where the battle read starts:
#   1. title launch: the note box is in the tree by then;
#   2. title launch: no script at all is loaded on the main thread between that moment and a settled title;
#   3. timing job: its drive script, seconds of compile, is read by a worker across frames and still starts;
#   4. player-path recording: the note box is in the tree by then too;
#   5. a close, or a title that is gone, before that moment starts no battle read.
# The battle read itself is only noted, never started, so nothing here depends on how fast the machine is.

const GUARD := preload("res://tools/ci/check_guard.gd")
const Main := preload("res://main/main.gd")
const DRIVE_SCRIPT := "res://main/load_clock_drive.gd"   # spelled here so this check also parses on an older Main
const DRIVE_ENV := "VS_LOAD_CLOCK_DRIVE"
const SETTLE_FRAMES := 30


class TestMain extends Main:
	var battle_reads := 0
	var notes_up := false        # the note box was in the tree when the battle read started
	var scripts_then: Dictionary = {}
	var list_scripts: Callable
	var quits := 0
	var lose_title := false

	func _wait_for_first_draw() -> bool:
		return true

	func _title_can_draw() -> bool:
		return true

	func _open_session() -> void:
		pass

	func show_title(music_after_draw := false, from_game := false) -> void:
		await super(music_after_draw, from_game)
		if lose_title:
			title.free()

	func _prefetch_battle() -> void:
		battle_reads += 1
		notes_up = is_instance_valid(playtest_notes) and playtest_notes.is_inside_tree()
		if list_scripts.is_valid():
			scripts_then = list_scripts.call()

	func quit_clean(_code := 0, _route := "menu") -> void:
		quits += 1   # the drive gives up at once without VS_LOAD_CLOCK; the check must go on


class StubRecorder extends Node:
	var started := false

	func start(_game: Node) -> void:
		started = true


var failures := 0
var script_paths: PackedStringArray = []


func _init() -> void:
	GUARD.arm(self, "title_boot_order_burn6_check", 90.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, why: String) -> void:
	if ok:
		print("  ok: ", why)
	else:
		failures += 1
		printerr("FAIL: ", why)


func _run() -> void:
	# the real title reads and may write the player's files, so only in a throwaway profile
	var user := ProjectSettings.globalize_path("user://").replace("\\", "/").to_lower()
	var temp := OS.get_temp_dir().replace("\\", "/").simplify_path().trim_suffix("/").to_lower()
	if not user.contains("/godot_checks/xdg/") and not user.begins_with(temp + "/"):
		printerr("FAIL: refusing to use settings outside a temporary profile")
		quit(1)
		return
	RenderingServer.render_loop_enabled = false   # only this check emits a draw
	_find_scripts("res://")
	check(script_paths.size() > 100 and script_paths.has(Main.PLAYTEST_NOTES_SCRIPT), "the project's scripts are listed (%d)" % script_paths.size())
	check(not ResourceLoader.has_cached(Main.PLAYTEST_NOTES_SCRIPT), "the note box is not compiled with Main, so it cannot slow the first paint")
	check(not ResourceLoader.has_cached(DRIVE_SCRIPT), "the drive script is not compiled with Main")
	await _title_launch()
	await _title_launch_with_drive()
	await _player_path_launch()
	await _no_read_after("a close", func(main: TestMain) -> void: main.quitting = true)
	await _no_read_after("a lost title", func(main: TestMain) -> void: main.lose_title = true)
	print("%s: title_boot_order_burn6_check (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures else 0)


func _title_launch() -> void:
	var main := await _launch(func(m: TestMain) -> void: m.list_scripts = _cached_scripts)
	check(main.battle_reads == 1, "title: the battle read starts once behind the title (got %d)" % main.battle_reads)
	check(main.notes_up, "title: the F9 note box is up before the battle read starts")
	check(is_instance_valid(main.playtest_notes) and main.playtest_notes.get_parent() == root
		and main.playtest_notes.get_index() == root.get_child_count() - 1, "title: the note box still sits last under the root, ahead of the title for keys")
	var late: Array = _cached_scripts().keys().filter(func(path: String) -> bool: return not main.scripts_then.has(path))
	check(main.scripts_then.size() > 10 and late.is_empty(), "title: no script is loaded on the main thread after the battle read starts (%d late: %s)" % [late.size(), str(late.slice(0, 8))])
	await _drop(main)


func _title_launch_with_drive() -> void:
	OS.set_environment(DRIVE_ENV, "quick:1")
	var main := TestMain.new()
	root.add_child(main)
	await _draw()
	while main.title == null:
		await process_frame
	var frames_before := Engine.get_process_frames()
	RenderingServer.frame_post_draw.emit()
	while main.battle_reads == 0 and Engine.get_process_frames() < frames_before + 60:
		await process_frame
	# a main-thread load would have the drive in the tree in the very frame of the battle read
	check(main.battle_reads == 1 and not main.has_node("LoadClockDrive"), "timing job: the drive does not hold up the frame that starts the battle read")
	var deadline := Time.get_ticks_msec() + 60000
	while main.quits == 0 and Time.get_ticks_msec() < deadline:
		await process_frame
	OS.unset_environment(DRIVE_ENV)
	check(main.has_node("LoadClockDrive") and main.quits == 1, "timing job: the drive is still added and started once it is read")
	await _drop(main)


func _player_path_launch() -> void:
	var recorder := StubRecorder.new()
	var main := await _launch(func(m: TestMain) -> void:
		m.player_path = recorder
		m.add_child(recorder))
	check(main.battle_reads == 1 and main.notes_up, "player path: the F9 note box is up before the battle read starts")
	check(recorder.started, "player path: the recorder still starts")
	await _drop(main)


func _no_read_after(what: String, arrange: Callable) -> void:
	var main := TestMain.new()
	root.add_child(main)
	if what == "a close":
		# close between the title's first paint and the frame that starts the battle read
		await _draw()
		while main.title == null:
			await process_frame
		arrange.call(main)
		await _draw()
	else:
		arrange.call(main)
		await _draw()
		await _settle(main)
	check(main.battle_reads == 0, "%s before the battle read: no read starts" % what)
	main.quitting = false
	await _drop(main)


func _launch(arrange: Callable) -> TestMain:
	var main := TestMain.new()
	arrange.call(main)
	root.add_child(main)
	await _draw()
	await _settle(main)
	return main


# Let the launch run to its next wait for a draw, then give it one.
func _draw() -> void:
	for i in 3:
		await process_frame
	RenderingServer.frame_post_draw.emit()
	for i in 3:
		await process_frame


func _settle(main: TestMain) -> void:
	var deadline := Time.get_ticks_msec() + 60000
	while main.title == null and main.player_path == null and not main.lose_title and Time.get_ticks_msec() < deadline:
		await process_frame   # the title waits for the campaign host read
	await _draw()
	for i in SETTLE_FRAMES:
		await process_frame


func _drop(main: TestMain) -> void:
	if main._host_reading:
		while main._host_still_reading():
			await process_frame
		ResourceLoader.load_threaded_get(Main.HOST_SCRIPT)
		main._host_reading = false
	if is_instance_valid(main.playtest_notes):
		main.playtest_notes.queue_free()
	main.queue_free()
	for i in 3:
		await process_frame


func _cached_scripts() -> Dictionary:
	var out := {}
	for path in script_paths:
		if ResourceLoader.has_cached(path):
			out[path] = true
	return out


func _find_scripts(dir: String) -> void:
	for file in DirAccess.get_files_at(dir):
		if file.ends_with(".gd"):
			script_paths.append(dir.path_join(file))
	for sub in DirAccess.get_directories_at(dir):
		if not sub.begins_with("."):
			_find_scripts(dir.path_join(sub))
