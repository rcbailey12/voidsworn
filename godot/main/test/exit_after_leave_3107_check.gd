extends SceneTree
# Issue 3107: the real game, headless, plays one Quick battle through the load clock drive (main/load_clock_drive.gd),
# goes back to the title and quits. It must exit 0. Before the fix it aborted (134) every run: main.gd's leave timer
# left a one-shot lambda on RenderingServer.frame_pre_draw that a headless game never fires, and the engine freed it
# after the GDScript language at exit. The check also proves no lambda is left on either RenderingServer frame signal.

const LIMIT_MS := 240000

var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	# the child is the real game: it writes the settings and profile, so only inside the check sandbox
	if not ProjectSettings.globalize_path("user://").replace("\\", "/").contains("/godot_checks/xdg/"):
		printerr("FAIL: refusing to run the game outside the game check sandbox")
		quit(1)
		return
	var dir := ProjectSettings.globalize_path("user://exit-3107-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	DirAccess.make_dir_recursive_absolute(dir)
	var log := dir.path_join("child.log")
	OS.set_environment("VS_LOAD_CLOCK", dir.path_join("clock.jsonl"))
	OS.set_environment("VS_LOAD_CLOCK_DRIVE", "quick:1")
	var pid := OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--log-file", log])
	OS.unset_environment("VS_LOAD_CLOCK")
	OS.unset_environment("VS_LOAD_CLOCK_DRIVE")
	if pid <= 0:
		_check(false, "the game process starts")
		_end()
		return
	var deadline := Time.get_ticks_msec() + LIMIT_MS
	while OS.is_process_running(pid):
		if Time.get_ticks_msec() >= deadline:
			OS.kill(pid)
			_check(false, "the game finished within %d s" % (LIMIT_MS / 1000))
			break
		await create_timer(0.1).timeout
	var code := OS.get_process_exit_code(pid)
	var text := FileAccess.get_file_as_string(log)
	_check("[loadclock] drive done: 1 battles timed" in text, "the drive played one battle and went back to the title")
	_check("[main] quit: frame signal lambdas 0" in text, "no lambda is left on RenderingServer's frame signals at the quit")
	_check(code == 0, "the game exits 0 after leaving a battle (got %d)" % code)
	if failures > 0:
		var lines := text.split("\n")
		printerr("\n".join(lines.slice(maxi(0, lines.size() - 25))))
	_end()


func _end() -> void:
	if failures == 0: print("exit after leave 3107 check: ok")
	quit(1 if failures > 0 else 0)


func _check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", what)
