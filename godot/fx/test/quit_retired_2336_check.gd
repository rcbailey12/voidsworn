extends SceneTree
## Issue 2336: quit must end every retired worker job. Godot cannot abandon a WorkerThreadPool task: one still queued or
## running when the quit drain gives up runs on after the script languages are gone and the process never exits (the CI
## death_kill_check hang, "21 jobs still running at the drain deadline").
## A child Godot retires two slow jobs that ignore the abort token. Their countdown starts only when the child quits,
## and each runs longer than the drain deadline. After the FX drain (the root's tree_exited follows the tree_exiting
## drain hook), the child writes how many jobs had finished. The parent passes only on exit 0 and "2/2" in that marker,
## within its own time limit, so an early-returning drain fails instead of exiting 0 (Codex sol, PR 2357 7294541460).

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const JOBS := 2
const LIMIT_MS := 25_000


class SlowJobs extends RefCounted:
	var lock := Mutex.new()
	var quit_ms := 0
	var finished := 0

	func run(ms: int) -> void:
		# Wait for shutdown, then outlast the drain deadline from that moment.
		var start := 0
		while start == 0:
			lock.lock()
			start = quit_ms
			lock.unlock()
			OS.delay_usec(500)
		var end := maxi(start, Time.get_ticks_msec()) + ms
		while Time.get_ticks_msec() < end:
			OS.delay_usec(500)
		lock.lock()
		finished += 1
		lock.unlock()

	func begin_quit() -> void:
		lock.lock()
		quit_ms = Time.get_ticks_msec()
		lock.unlock()

	func count() -> int:
		lock.lock()
		var n := finished
		lock.unlock()
		return n


var _jobs: SlowJobs
var _marker := ""


func _init() -> void:
	GUARD.arm(self, "quit_retired_2336_check", 40)
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--quit-child":
		await _child(args[1])
	else:
		await _watch()


func _watch() -> void:
	var dir := ProjectSettings.globalize_path("user://quit-retired-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		_fail("could not create the child folder")
		return
	var log := dir.path_join("child.log")
	var marker := dir.path_join("drained.txt")
	var deadline := Time.get_ticks_msec() + LIMIT_MS
	var pid := OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--log-file", log, "--script", get_script().resource_path, "--", "--quit-child", marker])
	if pid <= 0:
		_fail("could not start the child process")
		return
	while OS.is_process_running(pid):
		if Time.get_ticks_msec() >= deadline:
			OS.kill(pid)
			_fail("child still running after %d ms: quit hung on retired jobs. %s" % [LIMIT_MS, _tail(log)])
			return
		await create_timer(0.05).timeout
	var code := OS.get_process_exit_code(pid)
	var details := FileAccess.get_file_as_string(log)
	var drained := FileAccess.get_file_as_string(marker).strip_edges() if FileAccess.file_exists(marker) else "missing"
	if code != 0 or "SCRIPT ERROR" in details or drained != "%d/%d" % [JOBS, JOBS]:
		_fail("child exit %d, jobs finished before the drain returned: %s. %s" % [code, drained, _tail(log)])
		return
	print("quit_retired_2336_check: PASS (quit waited for %s retired jobs, each slower than the %d ms drain deadline)"
		% [drained, FX.WORKER_DRAIN_MS])
	quit(0)


func _child(marker: String) -> void:
	_marker = marker
	_jobs = SlowJobs.new()
	var tids: Array = []
	for i in JOBS:
		tids.append(WorkerThreadPool.add_task(_jobs.run.bind(FX.WORKER_DRAIN_MS + 500), false, "quit_retired_2336 slow job"))
	FX._retire(tids, [])
	await process_frame
	if FX.retired_count() != JOBS:
		printerr("FAIL: quit_retired_2336_check expected %d retired jobs, found %d" % [JOBS, FX.retired_count()])
		_jobs.begin_quit()
		quit(1)
		return
	# FX hooks the root's tree_exiting; tree_exited comes after it, so this sees what the drain left.
	root.tree_exited.connect(_after_drain)
	_jobs.begin_quit()
	quit(0)


func _after_drain() -> void:
	var f := FileAccess.open(_marker, FileAccess.WRITE)
	if f != null:
		f.store_string("%d/%d" % [_jobs.count(), JOBS])
		f.close()


func _tail(path: String) -> String:
	var lines := FileAccess.get_file_as_string(path).strip_edges().split("\n")
	return "\n" + "\n".join(lines.slice(maxi(0, lines.size() - 15)))


func _fail(message: String) -> void:
	print("quit_retired_2336_check: FAIL " + message)
	quit(1)
