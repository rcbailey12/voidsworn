extends SceneTree
# Issue 3197: a rules turn (the bot's move, the enemy's step) runs on Godot's worker pool through battle.gd _think_batch.
# It was queued at low priority, beside death cuts, hull geometry and shield skin bakes, and the pool gives low-priority
# work only a share of its threads (one of four in the cloud). In seed 1000 battle 10 the bot's first move waited behind
# the fleet's effect jobs for over 60 s: the battle softlocked, and the export's bot run overran with "AI thinking".
# This check fills every low-priority lane with slow jobs, then asks a real battle for one rules turn. The turn must
# start and finish in under 1.5 s while the slow jobs still run (each sleeps 4 s, two rounds of them are queued).
# Run: godot --headless --path godot --script res://scenes/battle/test/think_priority_3197_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const FX := preload("res://fx/fx.gd")
const SHIP_VIEW := preload("res://render/ship_view.gd")
const WORLD_BAKE := preload("res://world/world_bake.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

const SLOW_MS := 4000

var failures := 0


func _init() -> void:
	GUARD.arm(self, "think_priority_3197_check", 120.0)
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)
	else:
		print("ok: ", message)


static func _slow() -> void:
	OS.delay_msec(SLOW_MS)


# Issue 4420: leave as the game does (main.gd quit_clean). Four hosted runs aborted (134) after the PASS line, silent, in
# the engine exit. _ready starts a default battle that the second _begin above abandons, so hull and shield jobs can still
# be waiting to be joined here, and quitting one frame after the free left them, the bake threads and every static cache
# to that exit. A worker task or lambda that outlives the GDScript language there is a known cause of this abort (3107).
func _close(b: Node) -> void:
	WORLD_BAKE.begin_shutdown(self)
	b.stop_build()
	b.quitting = true
	b._retire()
	b.queue_free()   # its _exit_tree joins the threat map and hands on a rules step still running
	await process_frame
	await process_frame
	BATTLE.reap_thinks(true)
	STATIC_CACHES.clear_all()   # joins the retired effect, hull and bake work, then drops the shared resources
	for sig in ["frame_pre_draw", "frame_post_draw"]:
		for c: Dictionary in RenderingServer.get_signal_connection_list(sig):
			if (c["callable"] as Callable).is_custom():
				RenderingServer.disconnect(sig, c["callable"])   # a headless run never draws, so these never fire
	await process_frame
	await process_frame
	var left := BATTLE.reap_thinks() + FX.retired_count() + SHIP_VIEW.retired_build_count()
	_check(not is_instance_valid(b) and left == 0, "the battle is gone and no worker job is left at the quit (%d left)" % left)


func _run() -> void:
	var api := API.new()
	var error := api.load_rules()
	if error != "":
		_check(false, error)
		quit(1)
		return
	api.new_battle_scenario("s1", 3197)
	var b := BATTLE.new()
	b.bot = true
	b.cine = "off"
	b.follow = false
	root.add_child(b)
	await b._begin(api)
	for i in 30:
		await process_frame
	# Two jobs per pool thread: whatever share the pool gives low priority, its lanes are full for at least 4 s.
	var slow: Array[int] = []
	for i in OS.get_processor_count() * 2:
		slow.append(WorkerThreadPool.add_task(_slow, false, "slow effect job"))
	await process_frame
	var t0 := Time.get_ticks_msec()
	var started := [-1]
	var batch = await b._think_batch(func() -> Dictionary:
		started[0] = Time.get_ticks_msec()
		return {"events": [], "view": api.view()})
	var took := Time.get_ticks_msec() - t0
	_check(batch is Dictionary, "the rules turn returns its batch")
	var wait_s := "never started" if started[0] < 0 else "after %d ms" % (started[0] - t0)
	_check(started[0] >= 0 and started[0] - t0 < 1500, "the rules turn starts at once behind full low-priority lanes (%s)" % wait_s)
	_check(took < 1500, "the rules turn is back in %d ms, not after the %d ms effect jobs" % [took, SLOW_MS])
	var still := 0
	for tid in slow:
		if not WorkerThreadPool.is_task_completed(tid):
			still += 1
	_check(still > 0, "the slow jobs were still running when the turn came back (%d of %d), so the lanes really were full" % [still, slow.size()])
	for tid in slow:
		WorkerThreadPool.wait_for_task_completion(tid)
	await _close(b)
	print("think_priority_3197_check: %s (turn %d ms)" % ["PASS" if failures == 0 else "FAIL", took])
	quit(0 if failures == 0 else 1)
