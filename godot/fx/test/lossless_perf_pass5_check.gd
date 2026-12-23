extends "res://fx/test/lossless_perf_pass4_check.gd"
# Issue 4313: combat hitches and the load, with nothing drawn differently. The pass 4 fleets play one seeded fight again,
# one set up under VS_LOSSLESS_PERF5=0 (the older paths) and one with the default, and everything the renderer takes from
# them is compared after every step. A beam's particles are compared while the shader draws them: the default leaves the
# unborn and the burnt out ones where they are. Then each part on its own: the layer scripts and the weapon table that no
# longer load in the fight, the upload gate, the worker lanes, the power-down text, the warm-up's pace and what it draws,
# and the shield colliders. Then the gate with the game's own workers at it (reviews of PR 4315): a wound's rebuild, a cut
# under way and an opening cut, each held at a full gate while its ship is hit, killed, cancelled or given up; two capitals
# killed at once on a live clock, with every worker lane and with one; and a first battle's load cover, which must never
# close it. A pool of 2 to 4 threads (the hosted runners) has one low-priority lane, so a second cut there is not at the
# gate but queued behind the first. Since issue 4326 a dying hull's cut takes a helper lane then, if the pool has one: 4
# threads do, 2 do not. Every wait here ends by the clock, and one that ran out is a failure.

const GATE := preload("res://fx/fx_upload_gate.gd")
const PACE := preload("res://fx/fx_warm_pace.gd")
const DEATH := preload("res://fx/fx_death.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const WEIGHT := preload("res://fx/weapon_weight.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const SWITCH5 := "VS_LOSSLESS_PERF5"
const FIGHT := 96   # steps: both kills and eleven volleys
const LAYER_FILES := ["layers/flash.gd", "layers/core.gd", "layers/debris.gd", "layers/muzzle.gd", "layers/body.gd", "layers/trail.gd",
	"layers/impact.gd", "layers/shield.gd", "layers/scorch.gd", "fx_combat_vfx.gd", "fx_shield_cage.gd"]

const HOLD_US := 600_000_000   # how long a full gate holds a worker here: only the check lets it go, on however busy a PC
const HOLDER := 4313   # whose live fight the held gate is
const PATIENCE_MS := 20_000   # for workers to get somewhere. The first wait to run out has failed the check: the rest get 1 s

var beam_seen := 0
var beam_stale := 0
var patience := PATIENCE_MS
var crew: Node3D   # the effects node whose workers are waited for, for the log


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	cam = Camera3D.new()
	cam.position = Vector3(0, 90, 110)
	world.add_child(cam)
	cam.look_at(Vector3.ZERO)
	cam.current = true
	_check_resident()
	_check_pace()
	await _check_gate()
	_check_crowd()
	_check_lanes()
	_check_shields()
	await _check_breach_worker()
	await _check_killed_at_the_gate()
	await _check_opening_cut()
	await _check_live_deaths()
	await _check_cover()
	await _check_arrival()
	var old := _side("0", 4313)
	var new := _side("", 4313)
	_check(not old.fx.perf5 and new.fx.perf5, "VS_LOSSLESS_PERF5=0 takes the older paths, the default the new ones")
	_check_weapon_table(old.fx, new.fx)
	_check_power_text(new.fx)
	_check_kill_arrays(new)
	_check_fight(old, new)
	_check(not DEATH.live_fight and not GATE.live(), "a fight stepped by hand never holds a worker or a lane")
	for side: Fleet in [old, new]:
		side.fx.release(false)
		side.place.queue_free()
	await process_frame
	await _check_warmup()
	world.queue_free()
	await process_frame
	FX.clear_static()
	STATIC_CACHES.clear_all()
	_check(DEATH._power_codes == [{}, {}] and not DEATH.live_fight, "the power-down text goes with the other static caches")
	print("LOSSLESS_PERF_PASS5 failures=%d" % failures)
	quit(1 if failures else 0)


func _effects(flag: String, seed: int, place: Node3D) -> Node3D:
	if flag.is_empty():
		OS.unset_environment(SWITCH5)
	else:
		OS.set_environment(SWITCH5, flag)
	var fx := super._effects("", seed, place)
	OS.unset_environment(SWITCH5)
	return fx


# ---------------------------------------------------------------- what the fight no longer loads

# Loading fx.gd brings the layers with it. The first hit used to load and parse them, 50 to 400 ms each on the main thread.
func _check_resident() -> void:
	var missing := LAYER_FILES.filter(func(file): return not ResourceLoader.has_cached("res://fx/" + file))
	_check(missing.is_empty(), "every layer script a hit asks for is resident before the first shot %s" % [missing])


func _check_weapon_table(old, new) -> void:
	WEIGHT._weapons.clear()
	old._warm_hull_adapters()
	var before := WEIGHT._weapons.size()
	new._warm_hull_adapters()
	var after := WEIGHT._weapons.duplicate()
	WEIGHT._weapons.clear()
	WEIGHT._load()
	_check(before == 0 and after.size() > 20 and after == WEIGHT._weapons, "the load cover reads the weapon weights, the same %d as the first shot would" % after.size())


# ---------------------------------------------------------------- the warm-up's pace

func _check_pace() -> void:
	var pace := PACE.new(2)
	var sizes := []
	for us in [9000, 9000, 9000, 9000]:
		pace.note(us)
		sizes.append(pace.size)
	_check(sizes == [4, 8, 16, 16], "quick frames double the batch up to its limit %s" % [sizes])
	pace.note(PACE.QUICK_US * 3)
	_check(pace.size == 2, "a slow frame, new pipelines, puts it back to the caller's batch")
	var steady := PACE.new(2)
	for i in 3:
		steady.note(200_000)
	_check(steady.size == 16, "a slow scene still counts as quick when every frame is the same length")
	var fixed := PACE.new(3, false)
	fixed.note(1000)
	_check(fixed.size == 3 and [fixed.added(), fixed.added(), fixed.added()] == [false, false, true], "with growth off each frame takes the caller's batch")


# ---------------------------------------------------------------- the upload gate

class Lane extends RefCounted:
	var order: Array[String] = []
	var lock := Mutex.new()
	var halt := false
	var dead := false

	func stopped() -> bool:
		lock.lock()
		var now := halt
		lock.unlock()
		return now

	func stop() -> void:
		lock.lock()
		halt = true
		lock.unlock()

	func pass_one(name: String, bytes: int, dying: bool) -> void:
		var passed_on: bool = GATE.enter(bytes, stopped, func() -> bool: return dying or is_dead())
		lock.lock()
		order.append(name if passed_on else name + " dropped")
		lock.unlock()

	func is_dead() -> bool:
		lock.lock()
		var now := dead
		lock.unlock()
		return now

	func die() -> void:
		lock.lock()
		dead = true
		lock.unlock()

	func passed() -> Array[String]:
		lock.lock()
		var now := order.duplicate()
		lock.unlock()
		return now


func _start(lane: Lane, name: String, bytes: int, dying := false) -> Thread:
	var thread := Thread.new()
	thread.start(lane.pass_one.bind(name, bytes, dying))
	return thread


# Until the lane passed `count` surfaces.
func _until(lane: Lane, count: int) -> void:
	_asleep_until("%d surfaces through the gate" % count, func() -> bool: return lane.passed().size() >= count)


# Until so many surfaces wait, so many of them dying hulls'.
func _until_counts(waiting: int, dying: int) -> bool:
	return _asleep_until("%d at the gate, %d of them dying" % [waiting, dying], func() -> bool:
		GATE._lock.lock()
		var now := GATE._waiting == waiting and GATE._dying == dying
		GATE._lock.unlock()
		return now)


# The main thread only sleeps here, never touches the renderer: the headless one cannot make meshes on two threads at once.
# The limit is far past what any of it takes on a loaded PC. Whatever runs into it fails the check, with what it waited for
# and where the gate and every cut and wound stood.
func _asleep_until(what: String, ready: Callable) -> bool:
	var from := Time.get_ticks_msec()
	while not ready.call():
		if Time.get_ticks_msec() - from >= patience:
			_check(false, "%s within %d ms (gate: %s; work: %s; %d of %d pool threads take cuts)"
				% [what, patience, _gate_now(), _work_now(), _cut_workers(), _pool_threads()])
			patience = 1000
			return false
		OS.delay_msec(1)
	return true


func _gate_now() -> String:
	GATE._lock.lock()
	var now := "owner %d, left %d, waiting %d, dying %d, passed %d, forced %d" % [GATE._owner, GATE._left, GATE._waiting,
		GATE._dying, GATE._surfaces, GATE._forced]
	GATE._lock.unlock()
	return now


func _work_now() -> String:
	var rows: Array[String] = []
	if is_instance_valid(crew):
		for id: String in crew.ships:
			var ship = crew.ships[id]
			var cut: DEATH.CutWork = ship.get_meta("cut_work", null)
			if cut != null:
				rows.append("%s's cut, task %d, at '%s'" % [id, cut.task, cut.stage()])
			if ship.damage_pending():
				rows.append("%s's wound, task %d" % [id, ship._dmg_task])
	return ", ".join(rows) if not rows.is_empty() else "none"


func _until_waiting(dying: int) -> void:
	_asleep_until("%d dying at the gate" % dying, func() -> bool:
		GATE._lock.lock()
		var now: int = GATE._dying
		GATE._lock.unlock()
		return now == dying)


func _check_gate() -> void:
	var never := func() -> bool: return false
	GATE.take_counts()
	GATE.frame_bytes = 1000
	GATE.max_held = 8   # these lanes are threads of their own, not the pool's
	var lane := Lane.new()
	var threads: Array[Thread] = [_start(lane, "a", 1 << 30), _start(lane, "b", 1 << 30)]
	_until(lane, 2)
	_check(lane.passed().size() == 2 and GATE.take_counts()["waits"] == 0, "with no live fight nothing waits, whatever its size")
	_join(threads)
	# One frame's share. The main thread keeps refilling with nothing, so the gate is live but the frame stays full.
	# Its own limits (0.4 s) would let the held ones through on a PC that stalls that long, so they are put off until below.
	GATE.stale_us = HOLD_US
	GATE.max_wait_us = HOLD_US
	lane = Lane.new()
	GATE.refill(77)
	_check(GATE.live() and GATE.enter(1 << 30, never) and not GATE.enter(1, func() -> bool: return true) and GATE._left == 1000,
		"the main thread never waits and takes no share, and still hears that its job was stopped")
	threads = [_start(lane, "first", 1500)]
	_until(lane, 1)
	threads.append(_start(lane, "late", 700))
	OS.delay_msec(20)
	var held := lane.passed()
	threads.append(_start(lane, "dying", 1800, true))
	_until_waiting(1)
	GATE.refill(77)   # 500 left: the dying hull's surface takes it, the older one still waits
	_until(lane, 2)
	OS.delay_msec(20)
	var second := lane.passed()
	GATE.refill(77)
	GATE.refill(77)
	_until(lane, 3)
	_check(held == ["first"], "a surface past the frame's share waits for the next frame %s" % [held])
	_check(second == ["first", "dying"] and lane.passed() == ["first", "dying", "late"],
		"a dying hull's surface goes before one that waited longer %s" % [lane.passed()])
	_join(threads)
	# Cancelled: at once, in no frame's share, and it leaves no dying mark behind.
	GATE.frame_bytes = 1
	GATE.refill(78)
	lane = Lane.new()
	threads = [_start(lane, "fill", 1 << 20)]
	_until(lane, 1)
	var left: int = GATE._left
	threads.append(_start(lane, "cancelled", 10, true))
	_until_waiting(1)
	lane.stop()
	_until(lane, 2)
	_join(threads)
	var after := GATE.take_counts()
	_check(lane.passed() == ["fill", "cancelled dropped"] and GATE._left == left and after["dying"] == 0 and after["waiting"] == 0,
		"a cancelled job is told to drop its surface at once, is charged nothing and gives its place back")
	# A ship that dies while its surface waits moves up from there.
	lane = Lane.new()
	var other := Lane.new()
	GATE.refill(78)
	threads = [_start(other, "older", 10), _start(lane, "killed", 10)]
	var both := _until_counts(2, 0)
	lane.die()
	var moved := _until_counts(2, 1)
	for i in 3:
		GATE.refill(78)
	GATE.refill(78)   # the debt is paid: room for one
	_until(lane, 1)
	_check(both and moved and lane.passed() == ["killed"] and other.passed().is_empty(), "a hull that dies in the queue goes before one that waited longer")
	GATE.open(78)
	_join(threads)
	GATE.stale_us = GATE.STALE_US
	GATE.max_wait_us = GATE.MAX_WAIT_US
	# A fight that ends, or simply stops stepping, holds nobody.
	for how: String in ["another battle's end", "its own end", "a stalled clock"]:
		GATE.refill(79)
		lane = Lane.new()
		threads = [_start(lane, "fill", 1 << 20)]
		_until(lane, 1)
		threads.append(_start(lane, "held", 10))
		GATE.take_counts()
		if how == "another battle's end":
			GATE.open(5)
			_check(GATE.live(), "a battle opens only its own gate")
		elif how == "its own end":
			GATE.open(79)
		_until(lane, 2)
		_join(threads)
		_check(lane.passed().size() == 2 and GATE.take_counts()["forced"] == int(how != "its own end"),
			"a waiting worker is let go by %s, and a limit's work is counted" % ("the wait's own limit" if how == "another battle's end" else how))
		GATE.open(79)
	GATE.frame_bytes = GATE.FRAME_BYTES
	GATE.max_held = GATE.held_limit()
	GATE.take_counts()
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	var arrays := box.get_mesh_arrays()
	_check(GATE.bytes_of(arrays) == 24 * 28 + 36 * 4 and GATE.bytes_of([]) == 0, "a surface is charged its vertices and its index")
	await process_frame


func _join(threads: Array[Thread]) -> void:
	for thread in threads:
		thread.wait_to_finish()


# A surface on every thread of the pool, at a full gate. Half of them wait and the others go through, so work the main thread
# stops for still finds a thread: with all of them asleep there, only the step that never comes could wake them.
func _check_crowd() -> void:
	_hold_gate()
	GATE.max_held = GATE.held_limit()
	var threads := _pool_threads()
	var tasks: Array[int] = []
	for i in threads:
		tasks.append(WorkerThreadPool.add_task(func() -> void: GATE.enter(10), true))
	var others := WorkerThreadPool.add_group_task(func(_i: int) -> void: pass, threads, -1, true)
	var held: int = GATE.held_limit()
	var free := _asleep_until("half the pool at the gate and other work done", func() -> bool:
		GATE._lock.lock()
		var settled: bool = GATE._waiting == held and GATE._forced == threads - held
		GATE._lock.unlock()
		return settled and WorkerThreadPool.is_group_task_completed(others))
	GATE.open(HOLDER)
	for task in tasks:
		WorkerThreadPool.wait_for_task_completion(task)
	WorkerThreadPool.wait_for_group_task_completion(others)
	_check(free and held < threads, "a full gate holds %d of the pool's %d threads and leaves the rest to other work" % [held, threads])
	_free_gate()


# ---------------------------------------------------------------- the game's own workers at the gate

func _pool_threads() -> int:
	var threads := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
	return OS.get_processor_count() if threads < 0 else threads


# How many cuts the pool runs at once: Godot keeps low-priority work to this share of its threads. 4 of 16, 1 of 4 or 2.
func _cut_workers() -> int:
	var threads := _pool_threads()
	var share := float(ProjectSettings.get_setting("threading/worker_pool/low_priority_thread_ratio", 0.3))
	return clampi(int(threads * share), 1, maxi(threads - 1, 1))


# A live fight's frame with nothing left in it, and `room` bytes of the next: whatever a worker wants to hand over waits.
func _hold_gate(room := 0) -> void:
	GATE.frame_bytes = 1
	GATE.stale_us = HOLD_US
	GATE.max_wait_us = HOLD_US
	GATE.max_held = _pool_threads()   # nothing here stops for other work of the pool. _check_crowd has the real limit
	GATE.refill(HOLDER)
	GATE._lock.lock()
	GATE._left = room
	GATE._lock.unlock()
	GATE.take_counts()


# Whoever holds it, the check or a battle whose deaths stalled: nothing is torn down with a worker still held.
func _free_gate() -> void:
	GATE.open(GATE._owner)
	DEATH.live_fight = GATE.live()   # a battle that ended while the check held its gate left it to the holder
	GATE.frame_bytes = GATE.FRAME_BYTES
	GATE.stale_us = GATE.STALE_US
	GATE.max_wait_us = GATE.MAX_WAIT_US
	GATE.max_held = GATE.held_limit()


# A few unshielded box hulls whose workers make their meshes, as they do on a screen.
func _hulls(flag: String, seed: int, rows: Array) -> Fleet:
	var side := Fleet.new()
	side.place = Node3D.new()
	world.add_child(side.place)
	side.fx = _effects(flag, seed, side.place)
	side.fx.warmed = true
	side.fx.worker_meshes = true
	crew = side.fx
	for i in rows.size():
		_add(side, _hull(side, rows[i][0], rows[i][1], rows[i][2]), Vector3(i * 30.0, 0, 0))
	return side


func _end_hulls(side: Fleet) -> void:
	side.fx.release(true)
	side.place.queue_free()
	await process_frame


# A hole blown in the hull, asked for as a hit asks for it. Returns the rebuild now on its worker.
func _hurt(side: Fleet, id: String, x := 0.0) -> BREACH.RebuildWork:
	var ship = side.fx.ship(id)
	ship._marks.append(BREACH.hole(ship.hull, Vector3(x, 1.2, 0), Vector3.UP, 1.1, 0.5, 0.2, 3.0 + x, BREACH.S_BLAST))
	ship._dmg_request(side.fx)
	return ship._dmg_job["work"]


# What a finished rebuild hands the renderer: [hull and plate surfaces, their bytes, with the walls and lips, their bytes].
func _rebuild_size(out: Dictionary) -> Array[int]:
	var size: Array[int] = [0, 0, 0, 0]
	var sources: Array = (out["mesh_src"] as Dictionary).values()
	for plate: Dictionary in out.get("plates", []):
		sources.append(plate["src"])
	for source: Array in sources:
		for entry: Array in source:
			size[0] += 1
			size[1] += GATE.bytes_of(entry[0])
	size[2] = size[0]
	size[3] = size[1]
	for key in ["inside_a", "skin_a"]:
		if out[key] != null:
			size[2] += 1
			size[3] += GATE.bytes_of(out[key])
	return size


# The worker's result as it was when the job ended, also when the ship no longer takes it.
class SeenRebuild extends BREACH.RebuildWork:
	var seen := {}

	func publish(result: Dictionary) -> void:
		seen = result
		super.publish(result)


func _check_breach_worker() -> void:
	var side := _hulls("", 11, [["hit", "sunward", "Cruiser"]])
	var ship = side.fx.ship("hit")
	_hold_gate()
	var work := _hurt(side, "hit")
	var task: int = ship._dmg_task
	var held := _until_counts(1, 0)
	_check(held and GATE.take_counts()["surfaces"] == 0 and not WorkerThreadPool.is_task_completed(task), "a wound's rebuild waits at a full gate on its worker")
	GATE.open(HOLDER)
	_asleep_until("the freed rebuild done", func() -> bool: return WorkerThreadPool.is_task_completed(task))
	var counts := GATE.take_counts()
	var size := _rebuild_size(work.out)
	_check(size[2] == size[0] + 2 and work.out["inside"] != null and work.out["skin"] != null and [counts["surfaces"], counts["bytes"]] == [size[2], size[3]],
		"and every surface it makes is charged there once, the hull's, the walls' and the lips' (%d of %d, %d bytes of %d)"
		% [counts["surfaces"], size[2], counts["bytes"], size[3]])
	ship.flush_damage(side.fx)
	size = _rebuild_size(ship._dmg_job["out"])   # the plate it threw is gone from the next one
	# The same wound again, cancelled while its walls wait: room for the hull's surfaces and no more.
	for at: String in ["hull", "walls"]:
		var job: Dictionary = ship._dmg_job.duplicate()
		var seen := SeenRebuild.new()
		job["work"] = seen
		ship._dmg_job = job
		_hold_gate(size[1] if at == "walls" else 0)
		ship._dmg_task = ship._submit_breach(seen, job)
		var again: int = ship._dmg_task
		held = _until_counts(1, 0)
		var passed: int = GATE.take_counts()["surfaces"]
		ship.cancel_damage()
		var ended := _asleep_until("the rebuild cancelled at its %s done" % at, func() -> bool: return WorkerThreadPool.is_task_completed(again))
		counts = GATE.take_counts()
		_check(held and ended and passed == (size[0] if at == "walls" else 0) and counts["surfaces"] == 0 and seen.out.is_empty()
			and not seen.seen.has("meshes") and seen.seen.get("inside") == null and seen.seen.get("skin") == null,
			"a rebuild cancelled while its %s wait makes no wall and no lip and is charged for none (%s)" % [at, [held, ended, passed, counts["surfaces"], seen.seen.keys()]])
		GATE.open(HOLDER)
		ship.wait_damage(side.fx, Time.get_ticks_msec() + 20000)
	_free_gate()
	await _end_hulls(side)


# Two ships killed while a worker of theirs waits at the gate: one with a wound's rebuild there, one with a cut.
func _check_killed_at_the_gate() -> void:
	var side := _hulls("", 12, [["wounded", "sunward", "Battleship"], ["cutting", "hullbreakers", "Battleship"], ["given_up", "meridian", "Battleship"]])
	var fx = side.fx
	var ship = fx.ship("wounded")
	_hold_gate()
	var work := _hurt(side, "wounded")
	var task: int = ship._dmg_task
	var held := _until_counts(1, 0)
	fx.death("wounded", "blast")
	var ended := _asleep_until("the dead ship's rebuild done", func() -> bool: return WorkerThreadPool.is_task_completed(task))
	var counts := GATE.take_counts()
	_check(held and ended and counts["surfaces"] == 0 and counts["waiting"] == 0 and not work.out.is_empty() and not work.out.has("meshes"),
		"a ship killed while its wound waits at a full gate frees the worker, with the wound's arrays and no mesh")
	for i in 3:
		fx.step(DT)
	var job: Dictionary = ship.get_meta("cut_job", {})
	var cut: DEATH.CutWork = ship.get_meta("cut_work", null)
	_check(ship.cut_matches_damage(job) and work.out["surfs"][0] != null and job["surfs"][0]["arrays"] == work.out["surfs"][0] and cut != null and cut.dying(),
		"its death cut starts at once, from the hull with that wound in it")
	_check(_until_counts(1, 1), "and waits as a dying hull's")
	GATE.open(HOLDER)
	_check(_finish_death(fx, ship) == "cut", "and breaks the ship up")
	# A cut begun while the ship still flew: it waits in the ordinary queue until the ship dies.
	ship = fx.ship("cutting")
	_hold_gate()
	DEATH.precompute(fx, ship)
	var before := _until_counts(1, 0)
	fx.death("cutting", "blast")
	_check(before and _until_counts(1, 1), "a cut waiting there when its ship is killed moves up with it")
	GATE.open(HOLDER)
	_check(_finish_death(fx, ship) == "cut", "and breaks that ship up")
	# A cut the ship gives up (a lance kill cuts along the beam instead) leaves the gate to the new one. Given up under way, it
	# waits at the gate. Given up in the line, no lane has begun it yet.
	ship = fx.ship("given_up")
	for way: String in ["under way", "in the line"]:
		var in_line := way == "in the line"
		var hog := LaneHog.new(_cut_workers() if in_line else 0)
		_hold_gate()
		DEATH.precompute(fx, ship)
		var lost: int = ship.get_meta("cut_task", -1)
		cut = ship.get_meta("cut_work", null)
		before = lost >= 0 and _until_counts(0 if in_line else 1, 0) and (cut.stage() == "cut queued") == in_line
		fx.discard_ship_cut(ship)
		var queued := not _cut_ended(fx, lost)
		hog.leave()
		ended = _asleep_until("the cut given up %s done" % way, func() -> bool: return _cut_ended(fx, lost))
		counts = GATE.take_counts()
		_check(before and ended and counts["surfaces"] == 0 and counts["waiting"] == 0 and (queued or not in_line),
			"a cut the ship gave up %s makes no more meshes (%s)" % [way, [before, queued, ended, counts["surfaces"], counts["waiting"]]])
		_check(fx.finish_death_cut(lost) and not fx._death_cut_tasks.has(lost) and _cut_ended(fx, lost),
			"and still counts as done once its task is joined (%s)" % way)
	_free_gate()
	await _end_hulls(side)


# Issue 4351: giving a cut up joins its task at once if the worker is already done, and the pool then knows no such id. Only
# the main thread joins and forgets cuts, so one still on the list is safe to ask about here.
func _cut_ended(fx, tid: int) -> bool:
	return not fx._death_cut_tasks.has(tid) or WorkerThreadPool.is_task_completed(tid)


# Step a killed ship until it breaks up. The main thread sleeps while its workers run. Returns the route its pieces took.
func _finish_death(fx, ship) -> String:
	var job: Dictionary = ship.get_meta("cut_job", {})
	for i in 600:
		if ship.has_meta("death_hidden") or not _asleep_until("%s's cut done or at the gate, step %d of its death" % [ship.id, i],
			func() -> bool: return _workers_rest(fx)):
			break
		fx.step(DT)
	return str(job.get("split_route", "")) if ship.has_meta("death_hidden") and job.get("built", false) else "never"


# Every cut is done, or waits at a gate with nothing left for it this frame, or is queued behind those that do. Counting the
# queued ones as if they could be at the gate slept out every step's whole limit on a pool with one lane for cuts.
func _workers_rest(fx, lanes := _cut_workers()) -> bool:
	var left := 0
	for tid: int in fx._death_cut_tasks:
		left += int(not WorkerThreadPool.is_task_completed(tid))
	GATE._lock.lock()
	var stuck: bool = GATE._owner != 0 and GATE._left <= 0 and GATE._waiting >= mini(left, lanes)
	GATE._lock.unlock()
	return left == 0 or stuck


# Low-priority tasks that keep so many of the cuts' lanes until they are told to leave. The pool starts them before any cut
# submitted after them.
class LaneHog extends RefCounted:
	var tasks: Array[int] = []
	var _gone := Semaphore.new()

	func _init(count: int) -> void:
		for i in count:
			tasks.append(WorkerThreadPool.add_task(_gone.wait))

	func leave() -> void:
		for task in tasks:
			_gone.post()
		for task in tasks:
			WorkerThreadPool.wait_for_task_completion(task)
		tasks.clear()


# The opening cut goes to its worker as the cover leaves, and the ship is killed while that worker waits to hand over its
# first piece. The worker stays the one maker of the wreck's meshes.
func _check_opening_cut() -> void:
	var side := _hulls("", 13, [["early", "sunward", "Battleship"]])
	var fx = side.fx
	var ship = fx.ship("early")
	DEATH.precompute(fx, ship, "blast", true, {}, false, true)
	fx.cover_warm_done()
	_hold_gate()
	fx._step_opening_cuts()
	var job: Dictionary = ship.get_meta("cut_job", {})
	var cut: DEATH.CutWork = ship.get_meta("cut_work", null)
	var held := cut != null and _until_counts(1, 0) and cut.base_ready()
	fx.death("early", "blast")
	var moved := _until_counts(1, 1)
	for i in 20:
		fx.step(DT)
	var built_early: int = (job.get("meshes", []) as Array).size() + int(job.has("upload_mesh"))
	_check(held and moved and built_early == 0, "a ship killed while its opening cut waits at the gate builds no piece on the main thread (%s)" % [[held, moved, built_early]])
	GATE.open(HOLDER)
	var route := _finish_death(fx, ship)
	_asleep_until("the opening cut done", func() -> bool: return _workers_rest(fx))
	var surfaces := 0
	for piece: Dictionary in cut.pieces:
		surfaces += DEATH._piece_surface_count(piece)
	var worn: Array = job.get("meshes", [])
	var own := worn.size() == cut.pieces.size() and cut.opening_meshes.size() == cut.pieces.size()
	for i in worn.size():
		own = own and is_same(worn[i], cut.opening_meshes[i])
	_check(route == "cut" and own and surfaces > 0 and GATE.take_counts()["surfaces"] == surfaces,
		"and the wreck is the worker's %d meshes, each uploaded once (%d surfaces)" % [cut.opening_meshes.size(), surfaces])
	_free_gate()
	await _end_hulls(side)


# What the main thread does, with this frame's share kept back until it is done and then room for one surface, whatever its
# size: the headless renderer cannot make meshes on two threads at once, neither a worker's beside main's nor two workers'.
# The workers have it while the main thread sleeps, so how busy the PC is changes nothing.
func _apart(work: Callable) -> void:
	GATE._lock.lock()
	GATE._left -= 1 << 40
	GATE._lock.unlock()
	work.call()
	GATE._lock.lock()
	GATE._left = mini(GATE._left + (1 << 40), 1)
	GATE._lock.unlock()


# Two capitals killed in one step of a paced fight, the gate live and its frame so small that a wreck takes many: on the
# older path, then on the default with every lane this pool gives cuts, then with one, where the second cut can only start
# when the first has handed everything over.
func _check_live_deaths() -> void:
	var seen := {}
	for arm: Array in [["before", "0", _cut_workers()], ["after", "", _cut_workers()], ["one lane", "", 1]]:
		var flag: String = arm[1]
		var lanes: int = arm[2]
		var hog := LaneHog.new(_cut_workers() - lanes)
		var side := _hulls(flag, 14, [["one", "sunward", "Battleship"], ["two", "hullbreakers", "Battleship"]])
		var fx = side.fx
		fx.pace = 1
		fx.async_shield_skins = flag == "0"   # the arm with no gate to wait at makes its meshes on the main thread
		GATE.frame_bytes = 3000
		GATE.stale_us = HOLD_US
		GATE.max_wait_us = HOLD_US
		HULL.reset_late()
		fx.step(DT)
		var live: bool = GATE.live()
		GATE.take_counts()
		var row := {"broke": {}, "ready": {}, "pieces": {}, "route": {}}
		_apart(func() -> void:
			for id in ["one", "two"]:
				fx.death(id, "blast"))
		for step in 600:
			if not _asleep_until("both cuts done, at the gate or queued, step %d of two deaths (%s)" % [step, arm[0]],
				func() -> bool: return _workers_rest(fx, lanes)):
				break
			_apart(fx.step.bind(DT))
			for id: String in ["one", "two"]:
				var ship = fx.ship(id)
				var job: Dictionary = ship.get_meta("cut_job", {})
				if job.get("built", false) and not row["ready"].has(id):
					row["ready"][id] = step
					row["pieces"][id] = (job["meshes"] as Array).size()
					row["route"][id] = job["split_route"]
				if ship.has_meta("death_hidden") and not row["broke"].has(id):
					row["broke"][id] = step
			if row["broke"].size() == 2:
				break
		row["late"] = HULL.late_shader_names()
		row["gate"] = GATE.take_counts()
		seen[arm[0]] = [live, row]
		_free_gate()
		hog.leave()
		await _end_hulls(side)
	print("DEATHS at once: %s" % [seen])
	var old: Dictionary = seen["before"][1]
	_check(not seen["before"][0], "the older path has no gate")
	for name: String in ["after", "one lane"]:
		var new: Dictionary = seen[name][1]
		_check(seen[name][0] and new["gate"]["waits"] > 4 and new["gate"]["forced"] == 0,
			"two capitals killed at once queue for their uploads, and no limit forces one through (%s)" % name)
		_check(new["broke"].size() == 2 and [new["broke"], new["pieces"], new["route"], new["late"]] == [old["broke"], old["pieces"], old["route"], []],
			"and still break up on the older path's step into the same pieces, with no late shader (%s)" % name)
	# The battle left, or the game quit, while a live wound and both wrecks wait there, or as many of them as have a lane. A cut
	# that moved to a helper lane (issue 4326) leaves an empty turn in the queue, one more task to let go. The older paths
	# (VS_LOSSLESS_PERF6=0) move none.
	var cuts := mini(_cut_workers() + (DEATH._cut_lane_budget() if WEAP.lossless_perf6() else 0), 2)
	for how: String in ["parked", "released"]:
		var side := _hulls("", 17, [["one", "sunward", "Battleship"], ["two", "hullbreakers", "Battleship"], ["hit", "meridian", "Cruiser"]])
		var fx = side.fx
		fx.pace = 1
		fx.step(DT)
		_hold_gate()
		_hurt(side, "hit")
		for id in ["one", "two"]:
			fx.death(id, "blast")
		var held := _until_counts(1 + cuts, cuts)
		var tasks: Array = fx._death_cut_tasks.keys() + [fx.ship("hit")._dmg_task]
		var moved: int = fx.rushed_cuts
		var from := Time.get_ticks_msec()
		if how == "parked":
			fx.park_encounter()
		else:
			fx.release(true)
		var left := Time.get_ticks_msec() - from
		var done := _asleep_until("every worker of a battle %s let go" % how, func() -> bool:
			return GATE.take_counts()["waiting"] == 0 and _retired_done())
		_check(held and done and tasks.size() == 3 + moved and moved >= cuts - _cut_workers() and not DEATH.live_fight == not GATE.live(),
			"a battle %s with %d uploads waiting lets every worker go, the queued cut's too (%d ms on the main thread)" % [how, 1 + cuts, left])
		_free_gate()
		await _end_hulls(side)
		FX.drain_retired()


# Every job an ended battle left to the reaper. The ones it joined itself have no task left to ask about.
func _retired_done() -> bool:
	return FX._retired.all(func(entry: Dictionary) -> bool:
		return entry["tids"].all(func(tid: int) -> bool: return WorkerThreadPool.is_task_completed(tid)))


# ---------------------------------------------------------------- the load cover

# On a screen a battle's effects are paced from their first step, long before the fight. None of the load's steps may close
# the gate or take a lane from its cuts.
func _check_cover() -> void:
	var side := _hulls("", 15, [["first", "sunward", "Battleship"]])
	var fx = side.fx
	fx.pace = 1
	var wrong := []
	for state in 8:
		fx.warmed = state & 1 != 0
		fx._cover_warm_done = state & 2 != 0
		fx.prep_running = state & 4 != 0
		fx.step(DT)
		if GATE.live() != (state == 3) or DEATH.live_fight != (state == 3):
			wrong.append([fx.warmed, fx._cover_warm_done, fx.prep_running, GATE.live(), DEATH.live_fight])
	_check(wrong.is_empty(), "the gate is live only once the warm-up, the cover's roster and the hull prep are all over %s" % [wrong])
	fx._pace_workers(false)
	# a first battle, as its scene finds the node: nothing warmed yet
	fx.warmed = false
	fx._cover_warm_done = true
	fx.prep_running = false
	fx.defer_initial_cuts = true
	var seen := {"frames": 0, "live": 0, "prep": 0}
	var sample := func() -> void:
		fx.step(0.0)
		seen["frames"] += 1
		seen["prep"] += int(fx.prep_running)
		seen["live"] += int(GATE.live() or DEATH.live_fight)
	process_frame.connect(sample)
	await fx.prepare_battle_hulls(true)
	await process_frame
	process_frame.disconnect(sample)
	_check(seen["prep"] > 0 and seen["live"] == 0, "a first battle's hull prep runs with every lane and no gate %s" % [seen])
	fx.warmed = true
	fx.step(DT)
	_check(GATE.live() and DEATH.live_fight, "and its fight has both")
	fx.reset_encounter()
	_check(not GATE.live() and not DEATH.live_fight, "a stage reset for its next battle, never parked, gives both back at once")
	fx._cover_warm_done = true
	fx.step(DT)
	_check(GATE.live() and DEATH.live_fight, "and has them again in that fight")
	# another battle's fight starts before this one is let go: the lanes follow the gate, not whoever spoke last
	var next := _hulls("", 16, [["second", "sunward", "Frigate"]])
	next.fx.pace = 1
	next.fx.step(DT)
	fx.release(false)
	_check(GATE.live() and DEATH.live_fight, "letting an older battle go leaves the newer one's gate and lanes as they are")
	next.fx.release(false)
	_check(not GATE.live() and not DEATH.live_fight, "and the last one gives both back")
	for left: Fleet in [side, next]:
		left.place.queue_free()
	await process_frame


# A reinforcement on a hull the battle has not met brings its scrap with it. One on a known hull has nothing to bring, also
# when the hull prep left that scrap unread (render/test/shader_arrival_prewarm_4174_check.gd counts its steps).
func _check_arrival() -> void:
	var side := _hulls("", 18, [["met", "sunward", "Battleship"], ["fresh", "sunward", "Battleship"]])
	var fx = side.fx
	fx.stage_warm.note(fx.stage_warm.plan({"met": fx.ship("met")}, WEAP.munition_kits(), fx._pilot_card_sigs(), str(fx.quality)))
	var left := []
	for id in ["met", "fresh"]:
		var ship = fx.ship(id)
		left.append(PILOT.scrap_steps_left(fx, ship))
		fx.warm_arrival(ship)
		for i in 1200:
			if not fx.arrivals_pending():
				break
			await process_frame
		left.append(PILOT.scrap_steps_left(fx, ship))
	_check(left[0] > 0 and left[1] == left[0] and left[2] > 0 and left[3] == 0, "an arrival warms the scrap of a hull new to the battle, and only then %s" % [left])
	await _end_hulls(side)


func _check_lanes() -> void:
	DEATH.live_fight = false
	var idle: int = DEATH._cut_lane_budget()
	DEATH.live_fight = true
	var live: int = DEATH._cut_lane_budget()
	DEATH.live_fight = false
	var threads := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
	if threads < 0:
		threads = OS.get_processor_count()
	_check(live == maxi(idle - threads / DEATH.LIVE_SPARE, 0) and DEATH._cut_lane_budget() == idle,
		"a live fight's cuts leave the main thread and the renderer room: %d lanes of %d" % [live, idle])


# ---------------------------------------------------------------- the kill frame

func _check_power_text(fx) -> void:
	var ship = fx.ship("sunward0")
	var source := (ship.meshes[0] as MeshInstance3D).get_active_material(0)
	var damage: ShaderMaterial = fx.hull_damage_template(source, ship.hull.L, false)
	for strain: bool in [false, true]:
		var a := damage.duplicate() as ShaderMaterial
		var b := damage.duplicate() as ShaderMaterial
		DEATH.power_material(a, strain)
		DEATH.power_material(b, strain)
		_check(a.shader == b.shader and a.shader.code == DEATH.power_code(damage.shader.code, strain),
			"the power-down shader (strain %s) is the text the patches make, and is made once" % strain)


# The triangles a kill cuts are in hand before it: every hull surface, and the hidden joint strips of a labelled hull.
func _check_kill_arrays(side: Fleet) -> void:
	var fx = side.fx
	var ship = fx.ship("sunward2")
	var face := MeshInstance3D.new()
	var strip := ArrayMesh.new()
	strip.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	face.mesh = strip
	face.visible = false
	var kept := [ship.hull.destruct_v2, ship.hull.destruct_faces]
	ship.hull.destruct_v2 = {"joint_faces": []}
	ship.hull.destruct_faces = {"cap_0": face}
	var key := [strip.get_instance_id(), 0]
	var cold: bool = not ship._arr_cache.has(key)
	fx._warm_cut_arrays(ship)
	_check(cold and ship._arr_cache.has(key) and ship._arr_cache[key] == strip.surface_get_arrays(0), "a labelled hull's joint strips are read before the kill")
	ship.hull.destruct_v2 = kept[0]
	ship.hull.destruct_faces = kept[1]
	var own := (ship.meshes[0] as MeshInstance3D).mesh as ArrayMesh
	_check(ship.current_arrays(ship.meshes[0], 0, true) == own.surface_get_arrays(0), "the cut's own surfaces are what the renderer holds")
	ship._arr_cache.erase(key)
	face.free()


# ---------------------------------------------------------------- the shield colliders

# The older build: the triangles read back from the skin, then the tree. Both poses, plain and the kept stage's hull space.
func _check_shields() -> void:
	var ball := SphereMesh.new()
	ball.radius = 7.0
	ball.height = 9.0
	ball.radial_segments = 40
	ball.rings = 20
	# and a sliver no entry ray meets, whose maps fall back to its own tips
	var sliver := []
	sliver.resize(Mesh.ARRAY_MAX)
	sliver[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3(8.1, 0.7, 0.9), Vector3(8.101, 0.702, 0.903), Vector3(10, 2.3, 4.1)])
	sliver[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.RIGHT, Vector3.BACK, Vector3.LEFT])
	sliver[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 1, 2, 3])
	var offset := Vector3(0.37, -1.21, 2.043)
	var jobs: Array[Dictionary] = []
	var wanted := []
	for stock: bool in [false, true]:
		for shape: String in ["ball", "ball without an index", "sliver"]:
			var given: Array = sliver if shape == "sliver" else ball.get_mesh_arrays()
			if shape == "ball without an index":
				var flat := SurfaceTool.new()
				flat.create_from_arrays(given)
				flat.deindex()
				given = flat.commit_to_arrays()
			var skin: ArrayMesh = SHIP._translated_shield_skin(given, offset)
			var solid := TriangleMesh.new()
			solid.create_from_faces(skin.get_faces())
			var bounds := skin.get_aabb()
			var points: PackedVector3Array = Transform3D(Basis.IDENTITY, offset) * (given[Mesh.ARRAY_VERTEX] as PackedVector3Array)
			if stock:
				solid = TriangleMesh.new()
				solid.create_from_faces(Transform3D(Basis.IDENTITY, -offset) * skin.get_faces())
				bounds.position -= offset
				points = given[Mesh.ARRAY_VERTEX]
			wanted.append([solid.get_faces(), SHIP.shield_contacts(solid, bounds, points, given[Mesh.ARRAY_NORMAL])])
			jobs.append(SHIP.shield_solid_job(skin, given, offset, stock))
	DEATH.run_load_batch(SHIP.solve_shield_job.bind(jobs), jobs.size(), "shield colliders")
	var bad := []
	for i in jobs.size():
		var got: TriangleMesh = jobs[i]["solid"]
		if got.get_faces().to_byte_array() != (wanted[i][0] as PackedVector3Array).to_byte_array():
			bad.append([i, "collider"])
		if var_to_bytes(jobs[i]["contacts"]) != var_to_bytes(wanted[i][1]) or (wanted[i][1] as Array).size() != 6:
			bad.append([i, "contacts"])
	var tips: PackedVector3Array = Transform3D(Basis.IDENTITY, offset) * (sliver[Mesh.ARRAY_VERTEX] as PackedVector3Array)
	_check((wanted[2][1] as Array).any(func(map): return map[0].size() == 1 and tips.has(map[0][0])), "the sliver takes a map from its own tip")
	_check(bad.is_empty(), "colliders and contact maps solved on workers match the older build to the byte %s" % [bad])


# ---------------------------------------------------------------- the same fight

func _state(side: Fleet) -> Dictionary:
	var out := super._state(side)
	var fx = side.fx
	var rows := []
	for key in fx.pools:
		var pool = fx.pools[key]
		rows.append([key, pool.emitted] if key == "plate" else [key, pool.emitted, pool.head])
	out["pools"] = _hash(rows)   # without the uploads: fewer is the point
	rows = []
	for beam: Dictionary in fx.dstate.get("beam_poses", []):
		rows.append([beam["from"], beam["dir"], beam["length"], beam["contact"]["p"], beam["end"]])
		for part: Dictionary in beam["particles"]:
			var p: PackedFloat32Array = part["data"]
			var ribbon: bool = part["role"] == "ribbon"
			var age: float = fx.now - (p[0] if ribbon else p[7])
			var drawn: bool = age >= -0.001 and age <= (p[1] if ribbon else p[11]) + 0.001   # the shader's own test
			rows.append([part["slot"], p] if drawn else [part["slot"]])
			beam_seen += int(drawn)
			beam_stale += int(not drawn)
	out["beams"] = _hash(rows)
	return out


func _check_fight(old: Fleet, new: Fleet) -> void:
	var first := {}
	var shot := 0
	var cuts := {}
	for step in FIGHT:
		for side: Fleet in ([old, new] if step % 2 == 0 else [new, old]):
			_move(side, (step + 1) * DT)
			if step % 9 == 0:
				for k in 3:
					_volley(side, shot + k)
			if step in [48, 66]:
				var id: String = {48: "sunward0", 66: "chorus2"}[step]
				side.fx.death(id, "blast")
				var killed = side.fx.ship(id)
				var cut: Variant = killed.get_meta("cut_work") if killed.has_meta("cut_work") else null   # none yet while a wound rebuilds
				if cut != null:
					cuts.get_or_add("old" if side == old else "new", []).append([cut.lods_skipped(), cut.dying()])
				side.fx.anchor_wreck(id, side.fx.ship(id).root.global_position, 8.0)
			_settle(side.fx)
			side.fx.step(DT)
			_settle(side.fx)
		if step % 9 == 0:
			shot += 3
		var a := _state(old)
		var b := _state(new)
		for key in a:
			if not first.has(key) and a[key] != b[key]:
				first[key] = step
	_check(first.is_empty(), "%d steps of a 24-ship fight match in clock, rng, buffers, lights, cards, uniforms, hulls, wrecks and drawn beams (first differences %s)"
		% [FIGHT, first])
	_check(beam_seen > 100 and beam_stale > 100, "the fight has beam particles on screen and off it (%d and %d)" % [beam_seen, beam_stale])
	var sent := [0, 0]
	for key in ["spr", "smk", "rng", "dst", "rib", "nlance", "arc"]:
		if old.fx.pools.has(key):
			sent[0] += old.fx.pools[key].uploads
			sent[1] += new.fx.pools[key].uploads
	_check(sent[1] <= sent[0], "leaving the unseen ones alone never sends more buffer regions, %d for %d" % [sent[1], sent[0]])
	_check(cuts.has("new") and cuts["new"].all(func(row): return row == [true, true]) and cuts["old"].all(func(row): return row == [false, true]),
		"a dying hull's cut goes first and uploads its pieces once %s" % [cuts])


# ---------------------------------------------------------------- what the warm-up draws

# Every look (vertex layout, shader, blend, shadow) that is in the scene when a frame is drawn, for one whole warm-up.
func _warm_looks(flag: String) -> Dictionary:
	var place := Node3D.new()
	world.add_child(place)
	var fleet := Fleet.new()
	fleet.place = place
	fleet.fx = _effects(flag, 9, place)
	var fx = fleet.fx
	_add(fleet, _hull(fleet, "sunward0", "sunward", "Battleship"), Vector3.ZERO)
	_add(fleet, _hull(fleet, "glasswrights0", "glasswrights", "Battleship"), Vector3(30, 0, 0))
	for ship in fx.ships.values():
		while not PILOT.warm_scrap(fx, ship):   # hull prep stocks the scrap before the battle's warm-up draws it
			pass
	var out := {"looks": {}, "frames": 0, "meshes": 0}
	var fresh: Array[GeometryInstance3D] = []
	var added := func(node: Node) -> void:
		if node is GeometryInstance3D and fx.is_ancestor_of(node):
			fresh.append(node)
	out["cover_live"] = 0
	fx.pace = 1   # as on a screen: the gate must stay open through all of it
	var draw := func() -> void:
		fx._pace_workers(fx._fight_live())   # what each step of the battle does
		out["cover_live"] += int(GATE.live() or DEATH.live_fight)
		var before: int = out["meshes"]
		for node in fresh:
			if is_instance_valid(node) and node.is_inside_tree():
				out["meshes"] += 1
				_note_looks(node, out["looks"])
		out["frames"] += int(out["meshes"] > before)   # only those that bring meshes in: the others wait for files
		fresh.clear()
		RenderingServer.frame_post_draw.emit()   # the headless renderer never says so itself
	node_added.connect(added)
	process_frame.connect(draw)
	fx.warmup_batch = 2
	await fx.warmup(cam)
	process_frame.disconnect(draw)
	node_added.disconnect(added)
	out["warmed"] = fx.warmed and fx._dim_veil == null and fx._dim_t0 < 0.0   # the warm dim leaves no card and no dip behind
	out["scrap"] = 0
	out["pairs"] = 0
	for ship in fx.ships.values():
		for pair: Array in PILOT.scrap_draws(fx, ship):
			var layout := int(pair[0]) & (((1 << Mesh.ARRAY_MAX) - 1) | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
			var tail := " %s " % _paint(pair[1])
			out["pairs"] += 1
			out["scrap"] += int(out["looks"].keys().any(func(look: String): return look.contains(tail) and _layout_of(look) == layout))
	out["late"] = HULL.late_shader_names()   # the scrap's own shaders were asked for again just now, as a kill does
	fx.release(false)
	place.queue_free()
	await process_frame
	return out


func _note_looks(node: GeometryInstance3D, looks: Dictionary) -> void:
	var mesh: Mesh = null
	var tag := "mesh"
	if node is MeshInstance3D:
		mesh = (node as MeshInstance3D).mesh
	elif node is MultiMeshInstance3D and (node as MultiMeshInstance3D).multimesh != null:
		mesh = (node as MultiMeshInstance3D).multimesh.mesh
		tag = "multi"
	if mesh == null:
		return
	for si in mesh.get_surface_count():
		var layout := (mesh as ArrayMesh).surface_get_format(si) if mesh is ArrayMesh else -1
		var paint := node.material_override
		if paint == null and node is MeshInstance3D:
			paint = (node as MeshInstance3D).get_active_material(si)
		elif paint == null:
			paint = mesh.surface_get_material(si)
		for skin: Material in [paint, node.material_overlay]:
			while skin != null:
				looks["%s %x %s %d %s" % [tag, layout, _paint(skin), node.cast_shadow, node.transparency > 0.0]] = str(node.name)
				skin = skin.next_pass


# The vertex layout a look was drawn with, without the bits every array mesh carries.
func _layout_of(look: String) -> int:
	return look.get_slice(" ", 1).hex_to_int() & (((1 << Mesh.ARRAY_MAX) - 1) | Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)


func _paint(skin: Material) -> String:
	if skin is ShaderMaterial:
		return str((skin as ShaderMaterial).shader.code.hash())
	var base := skin as BaseMaterial3D
	return "base %d %d %d %s" % [base.transparency, base.shading_mode, base.cull_mode, base.no_depth_test] if base != null else skin.get_class()


func _check_warmup() -> void:
	HULL.reset_late()
	var new: Dictionary = await _warm_looks("")   # first: shaders are shared, and it must make them all itself
	HULL.reset_late()
	var old: Dictionary = await _warm_looks("0")
	var lost: Array = old["looks"].keys().filter(func(look): return not new["looks"].has(look))
	var more: Array = new["looks"].keys().filter(func(look): return not old["looks"].has(look))
	print("WARM before %d frames, %d meshes, %d looks; after %d frames, %d meshes, %d looks; new ones %s" % [old["frames"], old["meshes"],
		old["looks"].size(), new["frames"], new["meshes"], new["looks"].size(), more.map(func(look): return "%s (%s)" % [look, new["looks"][look]])])
	_check(old["warmed"] and new["warmed"] and lost.is_empty() and old["looks"].size() > 50, "the warm-up still draws every look it drew %s" % [lost])
	# never more frames than the fixed batch takes, however slow this PC is today: the pace falls back to that batch
	_check(new["meshes"] >= old["meshes"] and new["frames"] <= old["frames"] + 1, "every mesh comes in within the frames it took before, %d for %d"
		% [new["frames"], old["frames"]])
	_check(more.any(func(look: String): return new["looks"][look] == "DimWarm"), "and the screen dim of a big core flash")
	var strip := "%x %s" % [Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_COLOR | Mesh.ARRAY_FORMAT_TEX_UV
		| Mesh.ARRAY_FORMAT_TANGENT | Mesh.ARRAY_FORMAT_INDEX, ""]
	_check(more.any(func(look: String): return look.contains(strip.strip_edges())), "and the torn face of a label split's joint strips")
	_check(new["scrap"] == new["pairs"] and old["scrap"] < old["pairs"], "and every look of the scrap a big hull throws, %d of %d where %d were drawn before"
		% [new["scrap"], new["pairs"], old["scrap"]])
	_check(new["late"].is_empty(), "no late shader, the scrap's included %s" % [new["late"]])
	_check(new["cover_live"] == 0, "and a warm-up on a screen never closes the upload gate or takes a lane")
