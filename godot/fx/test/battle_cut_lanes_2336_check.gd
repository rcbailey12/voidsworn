extends SceneTree
## Run real speculative and fatal cuts in one wounded fleet. Count task entry and exit on the workers so a nested
## low-priority task cannot slip between main-thread frames. High-priority helpers are deliberately not counted.
## Issue 4326: a dying ship's cut that would wait for a low-priority lane runs on one of those helpers' lanes instead. The
## count cannot tell the two apart, so each such move raises the cap by one, and never by more than the shared helper budget.

const GUARD := preload("res://tools/ci/check_guard.gd")
const BATTLE := preload("res://scenes/battle/battle.tscn")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const SHIP := preload("res://fx/fx_ship.gd")


class CutProbe extends RefCounted:
	var gate := Semaphore.new()
	var lock := Mutex.new()
	var active := 0
	var peak := 0
	var finished := 0
	var paused := false

	func run(work: Callable) -> void:
		lock.lock()
		active += 1
		peak = maxi(peak, active)
		var hold := paused
		lock.unlock()
		if hold:
			# If fixture setup fails before opening the gate, quit can still drain these workers.
			var deadline := Time.get_ticks_msec() + 5000
			while not gate.try_wait() and Time.get_ticks_msec() < deadline:
				OS.delay_usec(1000)
		work.call()
		lock.lock()
		active -= 1
		finished += 1
		lock.unlock()

	func sample() -> Vector2i:
		lock.lock()
		var counts := Vector2i(peak, finished)
		lock.unlock()
		return counts

	func pause(value: bool) -> void:
		lock.lock()
		paused = value
		lock.unlock()


class MeasuredFx extends FX:
	var probe := CutProbe.new()
	var submitted := 0

	func submit_death_cut(work: Callable) -> int:
		submitted += 1
		var observer := probe
		return super.submit_death_cut(func() -> void: observer.run(work))


var failures := 0


func _init() -> void:
	GUARD.arm(self, "battle_cut_lanes_2336_check", 45)
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + message)


func _ship(battle: Node3D, fx: MeasuredFx, i: int, mesh: ArrayMesh) -> SHIP:
	var holder := Node3D.new()
	holder.position.x = 23.0 * i
	battle.add_child(holder)
	var hull := MeshInstance3D.new()
	hull.mesh = mesh
	holder.add_child(hull)
	var core := Marker3D.new()
	core.name = "hp_core"
	holder.add_child(core)
	var id := "cut-%d" % i
	fx.add_ship(id, holder, {"faction": "hullbreakers", "cls": "Cruiser", "shielded": false, "cut_on_arrival": false})
	return fx.ship(id)


func _run() -> void:
	var threads := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
	if threads < 0:
		threads = OS.get_processor_count()
	var ratio := float(ProjectSettings.get_setting("threading/worker_pool/low_priority_thread_ratio", 0.3))
	var cap := clampi(int(threads * ratio), 1, maxi(threads - 1, 1))
	var n_ships := maxi(cap + 3, 6)
	var battle := BATTLE.instantiate() as Node3D
	battle.external = true
	battle.args.merge({"nofx": true, "quality": "low"}, true)
	root.add_child(battle)
	var fx := MeasuredFx.new()
	fx.manual = true
	fx.defer_initial_cuts = true
	battle.add_child(fx)
	fx.setup({"quality": "low"})
	var box := BoxMesh.new()
	box.size = Vector3(18.0, 2.0, 6.0)
	box.subdivide_width = 12
	box.subdivide_height = 4
	box.subdivide_depth = 6
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	box.size *= 0.8
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())

	var ships: Array[SHIP] = []
	for i in n_ships:
		var ship := _ship(battle, fx, i, mesh)
		ships.append(ship)
		ship.add_mark(fx, "macro", 1, Vector3(0, 1, 0), Vector3.UP, Vector3.DOWN)
		_check(ship.damage_pending(), "%s queued a wound rebuild" % ship.id)
	while ships.any(func(ship: SHIP) -> bool: return ship.damage_pending()):
		fx.step(0.02)
		await process_frame
	_check(fx.submitted == 0, "wounds settled before the cut wave")
	fx.defer_initial_cuts = false
	fx.probe.pause(true)
	var speculative: Array[DEATH.CutWork] = []
	var fatal: Array[DEATH.CutWork] = []
	for i in n_ships:
		var ship := ships[i]
		if i < n_ships - 2:
			DEATH.precompute(fx, ship, "blast")
			speculative.append(ship.get_meta("cut_work", null))
		else:
			fx.death(ship.id, "blast")
			fatal.append(ship.get_meta("cut_work", null))
	_check(fx.submitted == n_ships, "queued %d cut tasks, including two fatal cuts" % n_ships)
	# Open only after there is a backlog. The task wrapper never captures a battle node.
	fx.probe.pause(false)
	for i in fx.submitted:
		fx.probe.gate.post()
	while fx.probe.sample().y < fx.submitted:
		await process_frame
	var counts := fx.probe.sample()
	print("CUT_LANES_2336 threads=%d cap=%d peak=%d tasks=%d moved=%d" % [threads, cap, counts.x, counts.y, fx.rushed_cuts])
	_check(counts.x > 0 and counts.x <= cap + fx.rushed_cuts, "low-priority FX cut peak %d exceeds pool cap %d and %d moved cuts (or no task ran)" % [counts.x, cap, fx.rushed_cuts])
	_check(fx.rushed_cuts <= mini(fatal.size(), DEATH._cut_lane_budget()), "only fatal cuts move to a helper lane, inside its budget (%d)" % fx.rushed_cuts)
	for cut in speculative:
		_check(cut != null and cut.lods_skipped() and cut.lods.is_empty(), "speculative cuts leave out LOD work")
	for cut in fatal:
		_check(cut != null and not cut.pieces.is_empty(), "fatal cuts prepared their base pieces")
	for frame in 160:
		fx.step(0.05)
		await process_frame
		if fx.wreck_pieces(ships[-1].id) > 0 and fx.wreck_pieces(ships[-2].id) > 0:
			break
	for ship in ships.slice(n_ships - 2):
		_check(fx.wreck_pieces(ship.id) > 0, "%s split into wreck pieces" % ship.id)
	battle.queue_free()
	await process_frame
	while FX.retired_count() > 0:
		await process_frame
	print("battle_cut_lanes_2336_check: %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)
