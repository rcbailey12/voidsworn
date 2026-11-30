extends SceneTree
# Issue 2336: replace real battle scenes while a cut is still on a worker.
# The external CI timeout also fails this check if the main thread stops pumping frames.

const GUARD := preload("res://tools/ci/check_guard.gd")
const BATTLE := preload("res://scenes/battle/battle.tscn")
const DEATH := preload("res://fx/fx_death.gd")
const FX := preload("res://fx/fx.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const WAIT_MS := 10000


class HeldCut extends DEATH.CutAbort:
	var entered := Semaphore.new()
	var resume := Semaphore.new()
	var held := false

	func cancelled() -> bool:
		if not held:
			held = true
			entered.post()
			resume.wait()
		return super.cancelled()


var failures := 0


func _init() -> void:
	GUARD.arm(self, "battle_rebuild_2336_check", 90)
	_run.call_deferred()


func _check(ok: bool, why: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + why)


func _battle() -> Node3D:
	var battle := BATTLE.instantiate() as Node3D
	battle.external = true
	battle.args["quality"] = "low"
	root.add_child(battle)
	battle.gfx.manual = true
	battle.gfx.defer_initial_cuts = true
	return battle


func _ship(battle: Node3D, effects: FX) -> SHIP:
	var hull := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(18.0, 2.5, 6.0)
	box.subdivide_width = 24
	hull.mesh = box
	var ship_root := Node3D.new()
	battle.add_child(ship_root)
	ship_root.add_child(hull)
	var core := Marker3D.new()
	core.name = "hp_core"
	ship_root.add_child(core)
	effects.add_ship("target", ship_root, {"faction": "corsair", "cls": "Cruiser", "shielded": true})
	return effects.ship("target")


func _run() -> void:
	var battle := _battle()
	for i in 4:
		var effects: FX = battle.gfx
		var ship := _ship(battle, effects)
		var abort := HeldCut.new()
		effects.cut_abort = abort
		DEATH.precompute(effects, ship, "blast", true)
		var tid: int = ship.get_meta("cut_task", -1)
		var cut: DEATH.CutWork = ship.get_meta("cut_work", null)
		var deadline := Time.get_ticks_msec() + WAIT_MS
		var entered := abort.entered.try_wait()
		while not entered and Time.get_ticks_msec() < deadline:
			await process_frame
			entered = abort.entered.try_wait()
		_check(entered and tid >= 0 and not WorkerThreadPool.is_task_completed(tid), "cycle %d has a running cut" % i)
		# Change the same viewport setting as scene_gate without starting the GPU.
		root.scaling_3d_scale = 2.0 if i % 2 == 0 else 1.0
		battle.queue_free()
		await process_frame
		_check(not is_instance_valid(battle) and FX.retired_count() > 0, "cycle %d releases without joining the held cut" % i)
		battle = _battle()
		abort.resume.post()
		var reaped := await _reap()
		_check(reaped and abort.cancelled() and cut != null and cut.pieces.is_empty(),
			"cycle %d reaps the aborted cut without publishing a mesh" % i)
		print("battle_rebuild_2336_check: rebuilt %d/4, pending=%d" % [i + 1, FX.retired_count()])
	await _finish_cut(battle)
	battle.queue_free()
	await process_frame
	_check(await _reap(), "the last battle also reaps its remaining jobs before quit")
	print("battle_rebuild_2336_check: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(0 if failures == 0 else 1)


func _reap() -> bool:
	var deadline := Time.get_ticks_msec() + WAIT_MS
	while FX.retired_count() > 0 and Time.get_ticks_msec() < deadline:
		await process_frame
	return FX.retired_count() == 0


# A one-piece cut keeps an unbroken dense surface, so a worker LOD must survive
# and make it through the same budgeted upload that installs a real wreck.
func _finish_cut(battle: Node3D) -> void:
	var effects: FX = battle.gfx
	var ship := _ship(battle, effects)
	var plane := PlaneMesh.new()
	plane.subdivide_width = 24
	plane.subdivide_depth = 24
	var arrays := plane.get_mesh_arrays()
	var cut := DEATH.CutWork.new()
	cut.inputs = {"seeds": PackedVector3Array([Vector3.ZERO]), "faction": "corsair", "sites": false, "surfs": [
		{"arrays": arrays, "xf": Transform3D.IDENTITY, "mat": StandardMaterial3D.new()},
		{"arrays": arrays, "xf": Transform3D(Basis.IDENTITY, Vector3.UP), "mat": StandardMaterial3D.new()}]}
	cut.task = effects.submit_death_cut(DEATH._run_cut.bind(cut, effects.cut_abort, false))
	ship.set_meta("cut_task", cut.task)
	ship.set_meta("cut_work", cut)
	ship.set_meta("cut_job", {})
	var deadline := Time.get_ticks_msec() + WAIT_MS
	while not DEATH.finish_precompute(effects, ship) and Time.get_ticks_msec() < deadline:
		await process_frame
	var job: Dictionary = ship.get_meta("cut_job")
	var levels: Array = job.get("lods", [])
	var has_lods: bool = levels.size() == 1 and levels[0].size() == 2 and not levels[0][0].is_empty() and not levels[0][1].is_empty()
	_check(has_lods, "the finished worker returns both LOD index sets")
	effects._build_death_pieces(0)
	_check(not job.get("built", false) and int(job.get("upload_surface", 0)) == 1,
		"one expired main-thread slice uploads only the first surface")
	var partial: ArrayMesh = job.get("upload_mesh")
	for i in 4:
		effects._build_death_pieces(0)
	var meshes: Array = job.get("meshes", [])
	var pieces: Array = job.get("out", [])
	var surfaces := 2 + int(not pieces.is_empty() and pieces[0].has("cap"))
	var built: bool = job.get("built", false) and partial != null and meshes.size() == 1 and meshes[0] == partial \
		and partial.get_surface_count() == surfaces
	_check(built, "later slices install one complete mesh without uploading the first surface again")
	if built and has_lods:
		for si in 2:
			var data := RenderingServer.mesh_get_surface(partial.get_rid(), si)
			var uploaded: Array = data.get("lods", [])
			_check(uploaded.size() == levels[0][si].size(), "surface %d receives all worker LODs" % si)
