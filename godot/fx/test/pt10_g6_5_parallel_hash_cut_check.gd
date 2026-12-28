extends SceneTree
# Issue 4968 (PT10 G6-5): a pristine cut beside its own disk look-up. In all six factions every arm gives the one-thread cut's
# pieces to the byte, looks on disk once and hands back every lane and helper. A hold makes one side wait for the other, so
# nothing rests on the machine's speed: were the two in line again, the hold would run out and fail.
# Run:   godot --headless --path godot --script res://fx/test/pt10_g6_5_parallel_hash_cut_check.gd
const GUARD := preload("res://tools/ci/check_guard.gd")
const CANON := preload("res://bench/destruct_canon.gd")
const DEATH := preload("res://fx/fx_death.gd")
const FX := preload("res://fx/fx.gd")
const CACHE := DEATH.CUT_CACHE
# [name, the pool, the hold, whether an entry is on disk]
const ARMS := [["one thread, miss", "serial", "", false], ["beside, miss", "", "look", false], ["beside, hit", "", "cut", true],
	["no lane, miss", "taken", "", false], ["no lane, hit", "taken", "", true], ["VS_DESTRUCT_LANES=0, hit", "off", "", true],
	["full pool, miss", "full", "", false], ["full pool, hit", "full", "", true], ["battle left", "", "leave", false]]
var failures := 0
var spare := DEATH.cut_lanes(1) > 0   # a small runner may have no lane: then every arm must take the serial order


class Probe extends DEATH.CutWork:
	var hold := ""
	var battle := DEATH.CutAbort.new()
	var sealed := false
	var held := true

	func _until(done: Callable) -> void:
		for i in 20000:
			if done.call(): return
			OS.delay_msec(1)
		held = false   # 20 s

	func note_ms(timer: String, start: int) -> void:
		super(timer, start)
		sealed = sealed or timer == "seal_loops_ms"
		if hold == "look" and timer == "key_ms": _until(func() -> bool: return seal_loops_ms > 0.0)

	func note_surface_times(refine: int, classify: int, pack: int) -> void:
		super(refine, classify, pack)
		match hold:
			"look": _until(func() -> bool: return key_ms > 0.0)
			"cut": _until(own_abort.cancelled)
			"leave": battle.cancel()


func _init() -> void:
	GUARD.arm(self, "pt10_g6_5_parallel_hash_cut_check", 220.0)
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + label)
	failures += int(not ok)


func _run() -> void:
	DEATH._init_dirs()
	FX._watch_retired()
	CACHE.directory = "user://pt10_g6_5_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	for faction: String in ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"]:
		var place := Node3D.new()
		root.add_child(place)
		var made: Array = CANON.synthetic_ship(place, 100, false, true, faction)
		DEATH.precompute(made[0], made[1], "blast", true, {})
		var cut: DEATH.CutWork = made[1].get_meta("cut_work", null)
		while not DEATH.finish_precompute(made[0], made[1]): await process_frame
		var job: Dictionary = made[1].get_meta("cut_job", {})
		_check(job["cut_usec"] > 0 and not job["disk_cut"] and cut.SUB_TIMERS.all(func(timer: String) -> bool: return job[timer] > 0.0),
			"%s: a ship's cover cut puts all five sub-timers on its job, beside cut_usec" % faction)
		made[0].release(false)
		place.queue_free()
		await process_frame
		var want := PackedByteArray()
		for arm: Array in ARMS: want = _arm("%s, %s" % [faction, arm[0]], cut.inputs, arm[1], arm[2], arm[3], want)
	_forget()
	DirAccess.remove_absolute(CACHE.directory)
	CACHE.directory = CACHE.DIRECTORY
	preload("res://render/static_caches.gd").clear_all()
	print("PT10_G6_5_PARALLEL_HASH_CUT %s (%d failures, a lane to spare: %s)" % ["PASS" if failures == 0 else "FAIL", failures, spare])
	quit(1 if failures else 0)


func _forget() -> void:
	for path: String in CACHE.entries(): DirAccess.remove_absolute(path)


func _arm(label: String, inputs: Dictionary, pool: String, hold: String, stored: bool, want: PackedByteArray) -> PackedByteArray:
	var beside := spare and pool in ["", "full"]
	var work := Probe.new()
	work.inputs = inputs
	work.cover_cut = true
	work.disk_ok = true
	work.skip_lods()
	work.hold = hold if beside else ""
	if not stored: _forget()
	CACHE.reset_counts()
	DEATH.take_cut_helper_work()
	DEATH.cut_serial = pool == "serial"
	OS.set_environment("VS_DESTRUCT_LANES", "0" if pool == "off" else "")
	var taken := 0
	while pool == "taken" and DEATH.take_cut_lane(): taken += 1
	# A full pool: every thread but the cut's sleeps, so none can begin the look-up and the cut's worker must make it.
	var wake := Semaphore.new()
	var tasks: Array[int] = []
	for i in (OS.get_processor_count() - 1 if pool == "full" else 0): tasks.append(WorkerThreadPool.add_task(wake.wait, true))
	WorkerThreadPool.wait_for_task_completion(WorkerThreadPool.add_task(DEATH._run_cut.bind(work, work.battle, false), true))
	var lanes: int = DEATH._lanes_in_use - taken
	var helped := int(DEATH.take_cut_helper_work().get("death cut disk look-up", 0))
	wake.post(tasks.size() + 1)
	for tid in tasks: WorkerThreadPool.wait_for_task_completion(tid)
	for i in taken: DEATH.free_cut_lane()
	DEATH.cut_serial = false
	FX.drain_retired()   # joins the helper's task and lands the entry
	_check(work.held and lanes == 0 and FX.retired_count() == 0, label + ": no wait ran out, and every lane and helper is back")
	if work.hold == "leave":
		_check(not work.base_ready() and not work.sealed and CACHE.entries().is_empty(), label + ": the cut stops and writes nothing")
		return want
	_check(is_same(work.own_abort, null) != beside and helped == int(beside and pool == ""), label + ": the look-up ran where it should")
	_check(not work.battle.cancelled() and (not beside or work.own_abort.cancelled() == stored)
		and work.sealed == (not stored or (beside and pool == "full")), label + ": only a hit stops it, never through the battle's abort")
	_check(work.disk_hit == stored and CACHE.count("reads") == 1 and CACHE.count("hits") == int(stored) and CACHE.entries().size() == 1,
		label + ": one look-up, one entry")
	var ms: Array = work.SUB_TIMERS.map(func(timer: String) -> float: return work.get(timer))
	_check(ms[0] > 0.0 and ms.slice(1).all(func(v: float) -> bool: return (v > 0.0) != stored), label + ": sub-timers %s" % [ms])
	var plain: Array = DEATH._swap_piece_mats(work.pieces, DEATH._cut_mats(inputs), true)
	for pc: Dictionary in plain: pc.erase("reach_usec")
	var got := var_to_bytes(plain)
	_check(work.base_ready() and got.size() > 4096 and (pool == "serial" or got == want), label + ": the one-thread pieces, to the byte")
	return got
