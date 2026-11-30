extends SceneTree
## Issue 2336: quit must end every retired worker job. Godot cannot abandon a WorkerThreadPool task: one still queued or
## running when the quit drain gives up runs on after the script languages are gone and the process never exits (the CI
## death_kill_check hang, "21 jobs still running at the drain deadline"). This retires a slow job that ignores the
## abort token, longer than the drain deadline, then quits; the runner's time limit fails the check if quit hangs.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")


func _init() -> void:
	GUARD.arm(self, "quit_retired_2336_check", 30)
	_run.call_deferred()


static func _slow(ms: int) -> void:
	var end := Time.get_ticks_msec() + ms
	while Time.get_ticks_msec() < end:
		OS.delay_usec(500)


func _run() -> void:
	var holder := Node.new()
	root.add_child(holder)
	var tids: Array = []
	for i in 2:
		tids.append(WorkerThreadPool.add_task(_slow.bind(FX.WORKER_DRAIN_MS + 500), false, "quit_retired_2336 slow job"))
	FX._retire(tids, [])
	await process_frame
	if FX.retired_count() != 2:
		printerr("FAIL: quit_retired_2336_check expected 2 retired jobs, found %d" % FX.retired_count())
		quit(1)
		return
	print("PASS: quit_retired_2336_check retired 2 slow jobs; quitting (a hang here is the failure)")
	quit(0)
