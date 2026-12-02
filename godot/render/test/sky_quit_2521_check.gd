extends SceneTree
# Issue 2521: a separate process watches the quit, so a blocked shutdown cannot stop the guard.
const GUARD := preload("res://tools/ci/check_guard.gd")
const SKY_READ := preload("res://render/sky_read.gd")
const SKY := "user://quit.held_sky"
const LIMIT_MS := 10_000
const JOINED := "sky thread joined"


class HeldSkyLoader extends ResourceFormatLoader:
	var entered := Semaphore.new()
	var quit_requested := Semaphore.new()
	var texture := ImageTexture.new()

	func _get_recognized_extensions() -> PackedStringArray:
		return PackedStringArray(["held_sky"])

	func _exists(path: String) -> bool:
		return path == SKY

	func _load(_path: String, _original_path: String, _sub_threads: bool, _cache_mode: int) -> Variant:
		entered.post()
		quit_requested.wait()
		# The read stays in flight as shutdown begins, then finishes without any more main-thread work.
		OS.delay_msec(250)
		return texture


func _init() -> void:
	GUARD.arm(self, "sky_quit_2521_check", 15)
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--sky-quit-child":
		await _quit_with_held_read(args[1])
	else:
		await _watch()


func _watch() -> void:
	var user_dir := ProjectSettings.globalize_path("user://").replace("\\", "/")
	if not user_dir.contains("/godot_checks/xdg/"):
		_fail("use the game check sandbox for the shutdown marker")
		return
	var dir := user_dir.path_join("sky-quit-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		_fail("could not create the child folder")
		return
	var log := dir.path_join("child.log")
	var marker := dir.path_join("joined.txt")
	var start := Time.get_ticks_msec()
	var pid := OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--log-file", log, "--script", get_script().resource_path, "--", "--sky-quit-child", marker])
	if pid <= 0:
		_fail("could not start the child process")
		return
	while true:
		var running := OS.is_process_running(pid)
		if Time.get_ticks_msec() - start >= LIMIT_MS:
			if running:
				OS.kill(pid)
			_fail("child did not exit within %d ms\n%s" % [LIMIT_MS, FileAccess.get_file_as_string(log)])
			return
		if not running:
			break
		await create_timer(0.05).timeout
	var code := OS.get_process_exit_code(pid)
	var details := FileAccess.get_file_as_string(log)
	var joined := FileAccess.file_exists(marker) and FileAccess.get_file_as_string(marker) == JOINED
	if code != 0 or "SCRIPT ERROR" in details or not joined:
		_fail("child exit %d, post-join marker %s\n%s" % [code, "present" if joined else "missing or invalid", details])
		return
	print("PASS: sky_quit_2521_check quit during a held sky read, found the post-join marker, and exited in %d ms (limit %d ms)"
		% [Time.get_ticks_msec() - start, LIMIT_MS])
	quit(0)


func _quit_with_held_read(marker: String) -> void:
	var loader := HeldSkyLoader.new()
	ResourceLoader.add_resource_format_loader(loader)
	SKY_READ.prefetch(SKY, self)
	var deadline := Time.get_ticks_msec() + 3_000
	while not loader.entered.try_wait():
		if Time.get_ticks_msec() >= deadline:
			loader.quit_requested.post()
			_fail("sky read did not enter the held loader")
			return
		await process_frame
	var read := SKY_READ._read
	if not SKY_READ.reading():
		loader.quit_requested.post()
		_fail("sky read was not held on its Thread")
		return
	root.tree_exited.connect(_mark_joined.bind(read, marker), CONNECT_ONE_SHOT)
	print("SKY_QUIT requesting quit while the sky loader is held")
	quit(0)
	loader.quit_requested.post()


func _mark_joined(read: Thread, marker: String) -> void:
	# The production join runs at tree_exiting. Keep the Thread itself: a finished but unjoined
	# Thread still reports is_started(), even if the engine drained the load and the game cleared _read.
	if read.is_started():
		printerr("FAIL: sky Thread was not joined at root exit")
		return
	var file := FileAccess.open(marker, FileAccess.WRITE)
	if file == null:
		printerr("FAIL: could not write the post-join marker")
		return
	file.store_string(JOINED)
	file.close()


func _fail(message: String) -> void:
	printerr("FAIL: sky_quit_2521_check " + message)
	quit(1)
