extends SceneTree
# Issue 3107: leaving a battle while the enemy's rules step is thinking must not hold the leave frame on that step
# (it held it about 5.5 s). The battle hands the running step off (battle.gd _detach_think); reap_thinks joins it once it
# completes, and the quit joins any still running. A slow step stands in for the enemy's think here; the bot's commands
# (which may touch the battle) are still waited on.

const Battle := preload("res://scenes/battle/battle.gd")
const API := preload("res://rules/battle_api.gd")
const Hud := preload("res://ui/battle/hud.gd")
const Sfx := preload("res://audio/sfx.gd")
const STEP_MS := 1500

class TestBattle extends Battle:
	func _ready() -> void:
		set_process(false)

var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _battle() -> TestBattle:
	var b := TestBattle.new()
	b.api = API.new()
	var err: String = b.api.load_rules()
	if err != "":
		_check(false, err)
		return null
	b.api.new_battle_scenario("s1")
	b.hud = Hud.new()
	b.sfx = Sfx.new()
	b.board = Battle.Board.new()
	b.cam = Battle.CamRig.new()
	b.add_child(b.hud)
	b.add_child(b.board)
	b.add_child(b.cam)
	root.add_child(b)
	return b


func _run() -> void:
	# 1. Leave while a slow step runs: the leave does not wait for it, and the step is joined once it completes.
	var b := _battle()
	if b == null:
		quit(1)
		return
	var rules = b.api
	var got := ["unset"]
	var think := func() -> void:
		got[0] = await b._think_batch(func() -> Dictionary:
			OS.delay_msec(STEP_MS)
			return {"events": [], "view": rules.view()}, true)
	think.call()
	await process_frame
	_check(b.thinking and b._think_tid >= 0, "the slow step is running on a worker")
	var t0 := Time.get_ticks_msec()
	root.remove_child(b)   # _exit_tree, as the leave runs it
	var held := Time.get_ticks_msec() - t0
	print("leave mid think: _exit_tree took %d ms with a %d ms step running" % [held, STEP_MS])
	_check(held < STEP_MS / 3, "leaving does not wait for the running step (took %d ms)" % held)
	_check(Battle._detached_thinks.size() == 1, "the running step is handed off")
	var t1 := Time.get_ticks_msec()
	while Battle._detached_thinks.size() > 0 and Time.get_ticks_msec() - t1 < STEP_MS * 4:
		await process_frame
	_check(Battle._detached_thinks.is_empty(), "the handed-off step is joined once it completes")
	_check(not process_frame.is_connected(Battle.reap_thinks), "the frame reaper unhooks when nothing is left")
	await process_frame
	_check(got[0] == null, "the left battle's think returns nothing to play")
	b.sfx.free()
	b.free()

	# 2. The quit's blocking join waits out a step still running.
	var b2 := _battle()
	var rules2 = b2.api
	var think2 := func() -> void:
		await b2._think_batch(func() -> Dictionary:
			OS.delay_msec(STEP_MS)
			return {"events": [], "view": rules2.view()}, true)
	think2.call()
	await process_frame
	root.remove_child(b2)
	_check(Battle._detached_thinks.size() == 1, "second step handed off")
	_check(Battle.reap_thinks(true) == 0 and Battle._detached_thinks.is_empty(), "the quit's join leaves no step running")
	await process_frame   # Let _think_batch resume and observe the join before freeing its owner.
	b2.sfx.free()
	b2.free()

	# 3. Any leave that joins the think (a kept stage's park, a rebuilt battle's _begin) hands the enemy step off too, and
	# the battle still reports it running until it is joined, so the campaign waits before it reads the rules.
	var b3 := _battle()
	var rules3 = b3.api
	var think3 := func() -> void:
		await b3._think_batch(func() -> Dictionary:
			OS.delay_msec(STEP_MS)
			return {"events": [], "view": rules3.view()}, true)
	think3.call()
	await process_frame
	t0 = Time.get_ticks_msec()
	b3._join_think()
	_check(Time.get_ticks_msec() - t0 < STEP_MS / 3, "a park's join does not wait for the enemy step")
	_check(b3.recovery_worker_active(), "the handed-off step still counts as running for the campaign's wait")
	t1 = Time.get_ticks_msec()
	while b3.recovery_worker_active() and Time.get_ticks_msec() - t1 < STEP_MS * 4:
		await process_frame
	_check(not b3.recovery_worker_active() and Battle._detached_thinks.is_empty(), "joined, the step no longer counts as running")
	root.remove_child(b3)
	b3.sfx.free()
	b3.free()

	# 4. The bot's commands may touch the battle itself: they are never handed off, the leave waits for them.
	var b4 := _battle()
	var rules4 = b4.api
	var think4 := func() -> void:
		await b4._think_batch(func() -> Dictionary:
			OS.delay_msec(STEP_MS / 3)
			return {"events": [], "view": rules4.view()})
	think4.call()
	await process_frame
	root.remove_child(b4)
	_check(Battle._detached_thinks.is_empty(), "a bot command is joined on exit, not handed off")
	_check(b4._think_tid < 0 and not b4.thinking, "the joined bot command leaves no worker behind")
	await process_frame
	b4.sfx.free()
	b4.free()

	if failures == 0: print("leave mid think 3107 check: ok")
	quit(1 if failures > 0 else 0)
