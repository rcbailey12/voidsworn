extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 1232: the first capital kill of a session froze the game and could lose its pieces. Checks on A16 (C19_51):
#   1. the side by side cut gives the one-thread pieces, and a due split finishes a partial upload on the same frame;
#   2. a cold kill: A16 arrives after the battle has started and dies 6 frames later, before its cut is ready, with the
#      cut released at 2.70 s of effect time. It must still break into pieces (the hull holds its tell until the
#      cut is done; it used to pop with no pieces at 2.67 s), before 3.5 s;
#   3. a stuck cut holds the death (and so the kill camera and the turn) no longer than DEATH.cold_cut_wall of real time.
# The ship: the GLB path after "--", else the installed res://assets/ships/C19_51/C19_51.glb, else the unpainted fixture
# (the same fixture death_seam_check.gd uses and keeps fresh). After the GLB path, pass true or false from main's
# held_past_split on that same fixture to check for a regression. CI does not have a paired result from main.
const FX := preload("res://fx/fx.gd")
const ROOT := preload("res://tools/ci/world_root.gd")
const DEATH := preload("res://fx/fx_death.gd")
const FIXTURE := "res://fx/test/fixtures/C19_51_unbaked.glb.gz"
const INSTALLED := "res://assets/ships/C19_51/C19_51.glb"
var failures := 0


class ColdFX extends FX:
	var gate := Semaphore.new()
	var submitted := false

	func submit_death_cut(work: Callable) -> int:
		if submitted:
			return super.submit_death_cut(work)
		submitted = true
		return super.submit_death_cut(func() -> void:
			gate.wait()
			work.call())


func _init() -> void:
	GUARD.arm(self, "cold_kill_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, why: String) -> void:
	if not ok:
		failures += 1
		push_error(why)


func _load_ship(world: Node3D) -> Node3D:
	var args := OS.get_cmdline_user_args()
	var path: String = args[0] if not args.is_empty() else (INSTALLED if FileAccess.file_exists(INSTALLED) else FIXTURE)
	var bytes := FileAccess.get_file_as_bytes(path)
	if path.ends_with(".gz"): bytes = bytes.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if bytes.is_empty() or doc.append_from_buffer(bytes, path.get_base_dir(), state) != OK: return null
	var ship: Node3D = doc.generate_scene(state)
	# Issues 1309 and 1355: rooted the way the game roots it (tools/ci/world_root.gd), at world size
	var holder := ROOT.hold(world, ship)
	print("COLD_KILL ship ", path)
	return holder


func _fx(world: Node3D, fx = FX.new()) -> Node:
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "camera": null, "shake": 0.0})
	return fx


func _signature(pieces: Array) -> String:
	var out: Array = []
	for pc in pieces:
		var surfs: Array = []
		for sd in pc["surfs"]:
			surfs.append([hash(sd["arrays"][Mesh.ARRAY_VERTEX]), hash(sd["arrays"][Mesh.ARRAY_INDEX]), hash(sd["arrays"][Mesh.ARRAY_NORMAL])])
		out.append([surfs, hash(pc["pts"]), int(pc["n"]), hash(str(pc.get("caps", null))), hash(str(pc.get("cap_fallbacks", 0)))])
	return str(hash(str(out)))


# One frame as the game runs it: 1/60 of a second of effect time, and at least 1/60 of a second of real time.
func _frame(fx) -> float:
	var t0 := Time.get_ticks_usec()
	fx.step(1.0 / 60.0)
	await process_frame
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	if ms < 16.6: OS.delay_usec(int((16.6 - ms) * 1000.0))
	return ms


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	# 1. the side by side cut equals the one-thread cut
	var ship := _load_ship(world)
	check(ship != null, "A16 loads")
	if ship == null:
		quit(1)
		return
	var fx = _fx(world)
	fx.defer_initial_cuts = true
	fx.add_ship("a16", ship, {"faction": "hullbreakers", "cls": "Battle-barge", "size": 1.22})
	var s = fx.ship("a16")
	check(ROOT.at_game_size(s, ROOT.held_length(s.root)), ROOT.size_note(s, ROOT.held_length(s.root)))
	check(s.hull.authored, "A16's seams reach the hull reader")
	DEATH.precompute(fx, s, "blast", true)
	var job: Dictionary = s.get_meta("cut_job")
	var sig := {}
	var ms := {}
	for serial in [true, false]:
		DEATH.cut_serial = serial
		var copy := job.duplicate()
		var t0 := Time.get_ticks_usec()
		var pieces: Array
		if serial:
			pieces = DEATH._cut(copy)
		else:
			var out := [[]]
			var tid := WorkerThreadPool.add_task(func() -> void: out[0] = DEATH._cut(copy))
			while not WorkerThreadPool.is_task_completed(tid):
				await process_frame
			WorkerThreadPool.wait_for_task_completion(tid)
			pieces = out[0]
		ms[serial] = float(Time.get_ticks_usec() - t0) / 1000.0
		sig[serial] = _signature(pieces)
		check(pieces.size() >= 4, "the cut made its pieces (%d)" % pieces.size())
	DEATH.cut_serial = false
	print("COLD_KILL cut one_thread_ms=%.1f side_by_side_ms=%.1f same_pieces=%s" % [ms[true], ms[false], str(sig[true] == sig[false])])
	check(sig[true] == sig[false], "the side by side cut gives the same pieces as the one-thread cut")
	while not DEATH.finish_precompute(fx, s):
		await process_frame
	# Make the speculative upload stop after one surface, then check both sides of the split time.
	fx._build_death_pieces(0)
	var partial: ArrayMesh = job.get("upload_mesh")
	check(partial != null and int(job.get("upload_surface", 0)) == 1, "a speculative cut uploads one surface in an expired slice")
	fx.death("a16", "big")
	DEATH._break_up_when_ready(fx, s, "big", Color.WHITE, fx.now + 1.0)
	check(not s.has_meta("death_hidden") and (job["meshes"] as Array).is_empty(),
		"a split still ahead leaves the upload to the budget")
	fx.now = s.get_meta("death_split")
	DEATH._break_up_when_ready(fx, s, "big", Color.WHITE, fx.now + 1.0)
	var meshes: Array = job["meshes"]
	var out: Array = job["out"]
	check(out.size() > 1 and meshes.size() == out.size() and meshes[0] == partial
		and not job.has("upload_surface") and fx._piece_builds.is_empty(),
		"the due split completes all remaining pieces from the partial upload and clears the queue entry")
	check(s.has_meta("death_hidden") and fx.wreck_pieces("a16") > 0, "the due split uses the pieces on the same frame")
	fx.remove_ship("a16")
	fx.queue_free()
	ship.queue_free()
	await process_frame
	# 2. the cold kill: arrives after the battle started (defer_initial_cuts off), dies 6 frames later
	ship = _load_ship(world)
	# A paired run measures natural readiness against main. CI always exercises a late cut.
	var args := OS.get_cmdline_user_args()
	var controlled := args.size() <= 1
	DEATH.session_cut_off = controlled
	fx = _fx(world, ColdFX.new() if controlled else FX.new())
	fx.defer_initial_cuts = false
	fx.add_ship("a16", ship, {"faction": "hullbreakers", "cls": "Battle-barge", "size": 1.22})
	s = fx.ship("a16")
	for i in 6:
		await _frame(fx)
	var ready_at_kill: bool = s.has_meta("cut_job") and not s.has_meta("cut_task")
	var t_kill := Time.get_ticks_usec()
	var t_fx: float = fx.now
	fx.death("a16", "big")
	var kill_ms := float(Time.get_ticks_usec() - t_kill) / 1000.0
	var worst := 0.0
	var frames := 0
	while not s.has_meta("death_hidden") and frames < 60 * 15:
		if controlled:
			# Use the same simulated clock for the fallback cap until the worker is released.
			# Section 3 exercises the wall cap independently.
			s.set_meta("death_wall_usec", Time.get_ticks_usec() - int((fx.now - t_fx) * 1e6))
		worst = maxf(worst, await _frame(fx))
		frames += 1
		if controlled and fx.now - t_fx >= 2.70:
			break
	if controlled:
		fx.gate.post()
		check(fx.submitted and not ready_at_kill and not s.has_meta("death_hidden") and s.has_meta("death_cut_wait"),
			"the cold hull holds past 2.67 s while the cut is pending")
		# Freeze effect time while the real worker runs. Let the normal FX step collect
		# and upload its result, so any extra delay after readiness still counts.
		while s.has_meta("cut_task") and not WorkerThreadPool.is_task_completed(s.get_meta("cut_task")):
			await process_frame
		while not s.has_meta("death_hidden") and frames < 60 * 15:
			worst = maxf(worst, await _frame(fx))
			frames += 1
	DEATH.session_cut_off = false
	var hidden_after: float = fx.now - t_fx
	var held_past_split: bool = s.has_meta("death_cut_wait")
	for i in 30:
		worst = maxf(worst, await _frame(fx))
	var pieces := 0
	for wr in fx.dstate.get("wrecks", []):
		if wr.get("id", "") != "a16": continue
		for nd in wr.get("nodes", []):
			if is_instance_valid(nd): pieces += 1
	var outcome := "unresolved" if not s.has_meta("death_hidden") else ("fractured" if pieces > 0 else "fallback (no pieces)")
	print("COLD_KILL kill cut_ready_at_kill=%s kill_frame_ms=%.1f worst_later_frame_ms=%.1f hidden_after=%.2fs held_past_split=%s outcome=%s pieces=%d" % [
		str(ready_at_kill), kill_ms, worst, hidden_after, str(held_past_split), outcome, pieces])
	var wait_note := ""
	if outcome != "fractured" or held_past_split:
		var last: String = s.get_meta("death_cut_fallback_stage", DEATH.cut_wait_stage(s) if outcome != "fractured" else "ready")
		wait_note = ", split_wait=%s final_stage=%s" % [s.get_meta("death_cut_wait_stage", "none"), last]
	check(outcome == "fractured", "the cold kill broke into pieces (%s%s)" % [outcome, wait_note])
	check(hidden_after < 3.5, "the cold kill finished before 3.5 s (hidden_after=%.2fs%s)" % [hidden_after, wait_note])
	if args.size() > 1:
		check(args[1] in ["true", "false"], "the main held_past_split result is true or false")
		check(args[1] == "true" or not held_past_split,
			"the cold kill did not hold past the split deadline when main did not (hidden_after=%.2fs%s)" % [hidden_after, wait_note])
	fx.release()
	ship.visible = false
	# 3. a stuck cut (a worker that never ends): the hull holds no longer than DEATH.cold_cut_wall of real time, then pops,
	#    so the kill camera and the turn, which wait for the core flash, are never held longer than that
	ship = _load_ship(world)
	fx = _fx(world)
	fx.add_ship("a16", ship, {"faction": "hullbreakers", "cls": "Battle-barge", "size": 1.22, "cut_on_arrival": false})
	s = fx.ship("a16")
	fx.step(0.3)
	check(not s.has_meta("cut_job") and not s.has_meta("cut_task"), "a scripted survivor skips its arrival cut")
	DEATH.precompute(fx, s, "blast", true)
	while not DEATH.finish_precompute(fx, s):
		await process_frame
	var gate := Semaphore.new()
	var tid: int = fx.submit_death_cut(func() -> void: gate.wait())
	s.set_meta("cut_task", tid)
	fx.death("a16", "big")
	# Supply elapsed wall time through the death's start timestamp. Run effect time
	# slower so a timeout based on fx.now would fail even on a fast machine.
	var held := 0.0
	for tick in range(1, int((DEATH.cold_cut_wall + 3.0) * 60.0) + 1):
		held = tick / 60.0
		s.set_meta("death_wall_usec", Time.get_ticks_usec() - int(held * 1e6))
		fx.step(1.0 / 90.0)
		if not s.death_core_pending:
			break
		await process_frame
	gate.post()
	print("COLD_KILL stuck_cut held=%.2fs cap=%.1fs core_pending=%s hidden=%s" % [held, DEATH.cold_cut_wall, str(s.death_core_pending), str(s.has_meta("death_hidden"))])
	check(not s.death_core_pending and s.has_meta("death_hidden"), "a stuck cut still ends the death")
	check(held <= DEATH.cold_cut_wall + 0.25, "a stuck cut holds the battle %.2f s, no longer than the %.1f s cap" % [held, DEATH.cold_cut_wall])
	fx.release()
	world.queue_free()
	print("COLD_KILL failures=%d" % failures)
	quit(1 if failures else 0)
