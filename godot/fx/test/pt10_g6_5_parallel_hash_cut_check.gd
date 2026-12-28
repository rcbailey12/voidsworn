extends SceneTree
# Issue 4968 (PT10 G6-5): a pristine cut beside its own disk look-up. In all six factions every arm gives the one-thread cut's
# pieces to the byte, looks on disk once and hands back every lane and helper. So do a battle's own opening cuts, through
# the opening queue under a live fight's CPU budget. A hold makes one side wait for the other, so nothing rests on the
# machine's speed: were the two in line again, the hold would run out and fail. The CI_CHECK_REPORT line says what ran.
# Run:   godot --headless --path godot --script res://fx/test/pt10_g6_5_parallel_hash_cut_check.gd
const GUARD := preload("res://tools/ci/check_guard.gd")
const CANON := preload("res://bench/destruct_canon.gd")
const DEATH := preload("res://fx/fx_death.gd")
const FX := preload("res://fx/fx.gd")
const GATE := preload("res://fx/fx_upload_gate.gd")
const CACHE := DEATH.CUT_CACHE
const HOLDER := 4968   # whose live fight the CPU slots are
# [name, the pool, the hold, whether an entry is on disk]. A hit reads the entry an arm above it left. A miss empties the
# store first, and a battle left on a miss writes no entry, so that arm comes last.
const ARMS := [["one thread, miss", "serial", "", false], ["beside, miss", "", "look", false], ["beside, hit", "", "cut", true],
	["no lane, miss", "taken", "", false], ["no lane, hit", "taken", "", true], ["VS_DESTRUCT_LANES=0, hit", "off", "", true],
	["full pool, miss", "full", "", false], ["full pool, hit", "full", "", true], ["no CPU slot, hit", "busy", "", true],
	["battle left on a hit", "", "left hit", true], ["battle left", "", "leave", false]]
const BESIDE := 24   # look-ups that must run on a helper: six factions, an opening miss and hit and a plain miss and hit
var failures := 0
var beside_runs := 0
var spare := DEATH.cut_lanes(1) > 0   # under four threads there is no lane: then every arm must take the serial order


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
			"cut", "left hit": _until(own_abort.cancelled)
			"leave": battle.cancel()

	# A hit's first step once its pieces are in hand, before they show. No surface can leave the battle there: a quick look-up
	# stops the cut before one is timed.
	func forget_cut_times() -> void:
		super()
		if hold == "left hit": battle.cancel()


# A battle left after so many more looks at its abort.
class Leaver extends DEATH.CutAbort:
	var looks := 0

	func cancelled() -> bool:
		looks -= 1
		return looks < 0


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
	var lanes_were := OS.get_environment("VS_DESTRUCT_LANES")
	OS.set_environment("VS_DESTRUCT_LANES", "")
	_slot_waits()
	for faction: String in ["sunward", "meridian", "hullbreakers", "chorus", "glasswrights", "eclipse"]:
		var miss: Array = await _opening(faction, false)
		var hit: Array = await _opening(faction, true)
		var want := PackedByteArray()
		for arm: Array in ARMS: want = _arm("%s, %s" % [faction, arm[0]], miss[0], arm[1], arm[2], arm[3], want)
		_check(miss[1] == want and hit[1] == want, "%s: both opening cuts are the one-thread pieces, to the byte" % faction)
		_left_mid_hash(faction, miss[0])
	if lanes_were.is_empty(): OS.unset_environment("VS_DESTRUCT_LANES")
	else: OS.set_environment("VS_DESTRUCT_LANES", lanes_were)
	_check(beside_runs == BESIDE or OS.get_processor_count() < 4, "four threads or more: %d of %d look-ups ran beside their cut" % [beside_runs, BESIDE])
	print("CI_CHECK_REPORT: a lane to spare: %s, %d of %d look-ups ran on a helper beside their cut" % [spare, beside_runs, BESIDE])
	_forget()
	DirAccess.remove_absolute(CACHE.directory)
	CACHE.directory = CACHE.DIRECTORY
	preload("res://render/static_caches.gd").clear_all()
	print("PT10_G6_5_PARALLEL_HASH_CUT %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures else 0)


func _forget() -> void:
	for path: String in CACHE.entries(): DirAccess.remove_absolute(path)


func _live(on: bool) -> void:
	if on: GATE.refill(HOLDER)
	else: GATE.open(HOLDER)
	DEATH.live_fight = on


# A helper with no CPU slot asks until one is free, or until the batch is over: then it has nothing left to run.
func _slot_waits() -> void:
	for freed: bool in [true, false]:
		_live(true)
		GATE._cpu_active = GATE.held_limit()
		var batch := DEATH.CutBatch.new()
		var ran: Array[int] = []
		var item := func(i: int) -> void: ran.append(i)
		var task := WorkerThreadPool.add_task(func() -> void: batch.help(item, 1, true), true)
		OS.delay_msec(5)
		var early := ran.size()
		if freed:
			GATE._cpu_active = 0
		else:
			batch.run(item, 1)
			batch.close()
		WorkerThreadPool.wait_for_task_completion(task)
		_check(early == 0 and ran.size() == 1 and batch.helper_items == int(freed), "a helper waits for its CPU slot, %s" % ("then works" if freed else "and leaves with the batch"))
		GATE._cpu_active = 0
		_live(false)


# A battle left while the key is made: no further surface is hashed, and nothing is read.
func _left_mid_hash(faction: String, inputs: Dictionary) -> void:
	var surf: Dictionary = inputs["surfs"][0]
	for looks: int in [1, 2]:
		var work := DEATH.CutWork.new()
		work.inputs = inputs.merged({"surfs": [surf, surf]}, true)
		work.cover_cut = true
		work.disk_ok = true
		work.skip_lods()
		var left := Leaver.new()
		left.looks = looks
		var look := DEATH.DiskLook.new()
		CACHE.reset_counts()
		DEATH._look_on_disk(work, left, look)
		_check(look.key.is_empty() == (looks == 1) and left.looks == -1 and CACHE.count("reads") == 0,
			"%s: left after %d of two surfaces, the look-up stops there and reads nothing" % [faction, looks])


# The cut a battle makes of its opening fleet once the cover is gone (precompute's opening way, then fx.gd's queue), with
# the fight live and the session store empty as in a new launch. Returns its inputs and its pieces.
func _opening(faction: String, stored: bool) -> Array:
	var label := "%s, opening queue, %s" % [faction, "hit" if stored else "miss"]
	DEATH.clear_static()
	if not stored: _forget()
	CACHE.reset_counts()
	var place := Node3D.new()
	root.add_child(place)
	var made: Array = CANON.synthetic_ship(place, 100, false, true, faction)
	var fx = made[0]
	DEATH.precompute(fx, made[1], "blast", true, {}, false, true)
	var entry: Dictionary = fx._opening_queue[0]
	var plain: DEATH.CutWork = entry["cut"]
	var work := Probe.new()
	for field: String in ["inputs", "cover_cut", "disk_ok", "use_helpers", "build_live_meshes"]: work.set(field, plain.get(field))
	work.skip_lods()
	if spare: work.hold = "cut" if stored else "look"
	entry["cut"] = work
	_live(true)
	fx.cover_warm_done()
	fx._step_opening_cuts()
	while work.task >= 0 and not WorkerThreadPool.is_task_completed(work.task): OS.delay_msec(1)
	var helped := int(DEATH.take_cut_helper_work().get("death cut disk look-up", 0))
	beside_runs += helped
	FX.drain_retired()
	var got := _plain(work)
	while fx._opening_live:
		fx._step_opening_cuts()
		await process_frame
	_live(false)
	_check(work.held and DEATH._lanes_in_use == 0 and FX.retired_count() == 0, label + ": no wait ran out, and every lane and helper is back")
	_check(helped == int(spare) and is_same(work.own_abort, null) != spare and not work.use_helpers, label + ": a helper looks, the geometry keeps to one thread")
	_check(not fx.cut_abort.cancelled() and work.disk_hit == stored and work.sealed != stored and CACHE.count("reads") == 1
		and CACHE.count("hits") == int(stored) and CACHE.entries().size() == 1, label + ": one look-up, one entry, and only a hit stops the cut")
	var job: Dictionary = made[1].get_meta("cut_job", {})
	_check(job["disk_cut"] == stored and job["cut_usec"] > 0 and job["key_ms"] > 0.0
		and work.SUB_TIMERS.slice(1).all(func(timer: String) -> bool: return (job[timer] > 0.0) != stored), label + ": the sub-timers are on the ship's job")
	fx.release(false)
	place.queue_free()
	await process_frame
	return [work.inputs, got]


func _plain(work: DEATH.CutWork) -> PackedByteArray:
	var plain: Array = DEATH._swap_piece_mats(work.pieces, DEATH._cut_mats(work.inputs), true)
	for pc: Dictionary in plain: pc.erase("reach_usec")
	return var_to_bytes(plain)


func _arm(label: String, inputs: Dictionary, pool: String, hold: String, stored: bool, want: PackedByteArray) -> PackedByteArray:
	var beside := spare and pool in ["", "full"]
	var work := Probe.new()
	work.inputs = inputs
	work.cover_cut = true
	work.disk_ok = true
	work.skip_lods()
	work.hold = hold if beside else ""
	if not stored: _forget()
	if CACHE.entries().size() != int(stored):   # said here, not after a 20 s wait for a hit that cannot come
		_check(false, label + ": the store starts with its entry on a hit, empty on a miss")
		return want
	CACHE.reset_counts()
	DEATH.take_cut_helper_work()
	DEATH.cut_serial = pool == "serial"
	OS.set_environment("VS_DESTRUCT_LANES", "0" if pool == "off" else "")
	var taken := 0
	while pool == "taken" and DEATH.take_cut_lane(): taken += 1
	if pool == "busy":
		_live(true)
		GATE._cpu_active = GATE.held_limit()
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
	if pool == "busy":
		GATE._cpu_active = 0
		_live(false)
	FX.drain_retired()   # joins the helper's task and lands the entry
	_check(work.held and lanes == 0 and FX.retired_count() == 0, label + ": no wait ran out, and every lane and helper is back")
	if work.hold in ["leave", "left hit"]:
		_check(work.battle.cancelled() and work.disk_hit == stored and CACHE.count("hits") == int(stored), label + ": left with%s stored pieces in hand" % ("" if stored else "out"))
		_check(not work.base_ready() and not work.sealed and CACHE.entries().size() == int(stored), label + ": the cut stops, shows nothing and writes nothing")
		_check(not work.own_abort.publish_base(work, [], [] as Array[ArrayMesh]), label + ": its own abort shows nothing either")
		return want
	beside_runs += helped
	_check(is_same(work.own_abort, null) != beside and helped == int(beside and pool == ""), label + ": the look-up ran where it should")
	_check(not work.battle.cancelled() and (not beside or work.own_abort.cancelled() == stored)
		and work.sealed == (not stored or (beside and pool == "full")), label + ": only a hit stops it, never through the battle's abort")
	_check(work.disk_hit == stored and CACHE.count("reads") == 1 and CACHE.count("hits") == int(stored) and CACHE.entries().size() == 1,
		label + ": one look-up, one entry")
	var ms: Array = work.SUB_TIMERS.map(func(timer: String) -> float: return work.get(timer))
	_check(ms[0] > 0.0 and ms.slice(1).all(func(v: float) -> bool: return (v > 0.0) != stored), label + ": sub-timers %s" % [ms])
	var got := _plain(work)
	_check(work.base_ready() and got.size() > 4096 and (pool == "serial" or got == want), label + ": the one-thread pieces, to the byte")
	return got
