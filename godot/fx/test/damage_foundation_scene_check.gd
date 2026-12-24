extends SceneTree
# Issue 3550 (Phase 1 playtest gate; #2503 / #3448 follow-up):
# Headless CI driver for res://fx/test/damage_foundation_scene.tscn.
# Verifies:
#   1. Wounded-then-killed v2 transitions keep open wounds intact on live wreck meshes.
#   2. All four legal v2 multi-joint combinations ([], [0], [1], [0, 1]) across factions
#      coexist cleanly in one battle with v1 authored-seam and plain legacy fallback hulls.
#   3. Simultaneous 3-kill overlap in reduced-flashing / low-quality kinematic mode.
#   4. Per-kill kill-frame ms reporting, finite transforms/meshes across all wrecks and
#      debris, zero script/engine/shader errors, and clean teardown (0 orphan nodes,
#      0 leftover nodes, 0 retired workers).

const GUARD := preload("res://tools/ci/check_guard.gd")
const SCENE := preload("res://fx/test/damage_foundation_scene.tscn")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")


class LateCutFX extends FX:
	var gate := Semaphore.new()
	var hold_cuts := false

	func submit_death_cut(work: Callable) -> int:
		if not hold_cuts:
			return super.submit_death_cut(work)
		return super.submit_death_cut(func() -> void:
			gate.wait()
			work.call())


class ErrorSink extends Logger:
	var lock := Mutex.new()
	var errors: Array[String] = []
	var unimported_errors := 0
	var imported_present := true

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_WARNING:
			return
		# In a raw worktree before `godot --import`, missing .godot/imported/*.ctex files emit
		# resource_loader errors while CI always imports assets first (tools/ci/prepare_godot.sh).
		# Never suppress script or shader errors, and never suppress anything when imported assets exist.
		if not imported_present and error_type == ERROR_TYPE_ERROR and (
				file.ends_with("resource_loader.cpp")
				or file.ends_with("compressed_texture.cpp")
				or file.ends_with("resource_format_binary.cpp")
				or rationale.contains("res://.godot/imported/")
				or code.contains("PILOT.draw: missing registry layer")):
			lock.lock()
			unimported_errors += 1
			lock.unlock()
			return
		lock.lock()
		errors.append("%s:%d %s: %s (%s)" % [file, line, function, rationale, code])
		lock.unlock()

	func snapshot() -> Dictionary:
		lock.lock()
		var out := {"errors": errors.duplicate(), "unimported": unimported_errors}
		lock.unlock()
		return out


var failures := 0
var sink := ErrorSink.new()


func _init() -> void:
	GUARD.arm(self, "damage_foundation_scene_check", 180.0)
	sink.imported_present = DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("res://.godot/imported"))
	OS.add_logger(sink)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	if not ok:
		failures += 1
		printerr("damage_foundation_scene_check FAIL: ", msg)


func _run() -> void:
	await process_frame
	var orphans_before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var nodes_before := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))

	var scene := SCENE.instantiate()
	_check(scene != null, "damage_foundation_scene.tscn instantiated cleanly")
	if scene == null:
		quit(1)
		return
	root.add_child(scene)
	await process_frame

	var cli_opts: Dictionary = scene._parse_cli_args(OS.get_cmdline_user_args())
	var summary: Dictionary = await scene.run_suite(cli_opts)
	scene.print_summary(summary)

	var scene_failures := int(summary.get("failures", 1))
	_check(scene_failures == 0, "damage foundation scene reported %d failure(s)" % scene_failures)
	_check(int(summary.get("v2_kills", 0)) >= 9,
		"expected at least 9 timed v2 labelled kills (got %d)" % int(summary.get("v2_kills", 0)))
	_check(int(summary.get("v1_kills", 0)) >= 2,
		"expected at least 2 timed v1 fallback kills (got %d)" % int(summary.get("v1_kills", 0)))
	_check(int(summary.get("checked_nodes", 0)) > 0 and int(summary.get("checked_meshes", 0)) > 0 and int(summary.get("checked_vertices", 0)) > 0,
		"finite audit scanned wreck nodes, meshes and vertices")

	# Codex review regression probes: _live_wreck_skin_matches_pieces must reject a missing expected live piece
	# and must reject + include in the wound-ray test any extra unexpected live WreckHull surface.
	_verify_strict_live_wreck_guards(scene)

	# Issue 4237 regression probe: v2 label splits on pilot-paint factions (Sunward, Glasswrights)
	# finishing right before paint_cap must finish budgeted piece uploads instead of discarding to "none".
	await _verify_late_pilot_cut_upload(scene)

	await scene.teardown_stage()
	root.remove_child(scene)
	scene.queue_free()
	scene = null
	for _i in 4:
		await process_frame
	FX.clear_static()
	STATIC_CACHES.clear_all()
	for _i in 2:
		await process_frame

	var orphans_after := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var nodes_after := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var retired_after := FX.retired_count()
	var sink_snap := sink.snapshot()
	var engine_errors: Array = sink_snap["errors"]
	var unimported_skipped := int(sink_snap["unimported"])

	_check(orphans_after == 0 and orphans_after <= orphans_before,
		"teardown left zero orphan nodes (before=%d after=%d)" % [orphans_before, orphans_after])
	_check(nodes_after <= nodes_before,
		"teardown left no leaked scene nodes (before=%d after=%d)" % [nodes_before, nodes_after])
	_check(retired_after == 0,
		"teardown drained all retired worker jobs (remaining=%d)" % retired_after)
	_check(engine_errors.is_empty(),
		"zero script/engine/shader errors during run (%d: %s)" % [
			engine_errors.size(), "; ".join(engine_errors.slice(0, 5))])

	print("damage_foundation_scene: teardown orphans_before=%d orphans_after=%d nodes_before=%d nodes_after=%d retired=%d engine_errors=%d imported_assets=%s unimported_skipped=%d" % [
		orphans_before, orphans_after, nodes_before, nodes_after, retired_after, engine_errors.size(), str(sink.imported_present), unimported_skipped])
	if failures == 0:
		print("CI_CHECK_REPORT: kill_frame_ms=max:%.2f avg:%.2f overlap3:%.2f peak_step_ms=%.2f v2=%d v1=%d orphans=%d" % [
			float(summary["max_kill_frame_ms"]),
			float(summary["avg_kill_frame_ms"]),
			float(summary["overlap3_kill_frame_ms"]),
			float(summary["peak_step_ms"]),
			int(summary["v2_kills"]),
			int(summary["v1_kills"]),
			orphans_after,
		])
	print("damage_foundation_scene_check: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures > 0 else 0)


func _verify_strict_live_wreck_guards(scene: Node) -> void:
	var saved_failures: int = int(scene.failures)
	var saved_msgs: Array = scene.failure_messages.duplicate()
	scene._quiet_checks = true
	var tri_arr := []
	tri_arr.resize(Mesh.ARRAY_MAX)
	tri_arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-1.0, -1.0, 0.0), Vector3(1.0, -1.0, 0.0), Vector3(0.0, 1.0, 0.0),
	])
	tri_arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
	var blocker_arr := []
	blocker_arr.resize(Mesh.ARRAY_MAX)
	blocker_arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-0.5, -0.5, 0.0), Vector3(0.5, -0.5, 0.0), Vector3(0.0, 0.5, 0.0),
	])
	blocker_arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
	var pieces := [
		{"surfs": [{"skin": true, "arrays": tri_arr}]},
		{"surfs": [{"skin": true, "arrays": tri_arr}]},
	]

	# Case 1: Missing expected live piece 1 MUST fail.
	var n0 := Node3D.new()
	n0.set_meta("piece_i", 0)
	var mi0 := MeshInstance3D.new()
	mi0.name = "WreckHull"
	var m0 := ArrayMesh.new()
	m0.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, tri_arr)
	mi0.mesh = m0
	n0.add_child(mi0)
	scene.failures = 0
	var _faces_missing: PackedVector3Array = scene._live_wreck_skin_matches_pieces({"nodes": [n0]}, pieces, "guard_missing_piece")
	_check(int(scene.failures) > 0, "strict live wreck guard rejects missing expected live wreck piece")

	# Case 2: Extra live surface blocking the wound ray MUST fail AND feed triangles to the ray check.
	var n1 := Node3D.new()
	n1.set_meta("piece_i", 1)
	var mi1 := MeshInstance3D.new()
	mi1.name = "WreckHull"
	var m1 := ArrayMesh.new()
	m1.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, tri_arr)
	m1.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, blocker_arr)
	mi1.mesh = m1
	n1.add_child(mi1)
	scene.failures = 0
	var faces_extra: PackedVector3Array = scene._live_wreck_skin_matches_pieces({"nodes": [n0, n1]}, pieces, "guard_extra_surface")
	_check(int(scene.failures) > 0, "strict live wreck guard rejects extra unexpected live WreckHull surface")
	_check(faces_extra.size() == 9, "strict live wreck guard includes extra live surface triangles in ray-check faces (got %d verts)" % faces_extra.size())

	# Case 3 (Codex r2 regression): Same-count replacement inside an expected non-skin slot with an otherwise
	# unobstructed ray MUST fail guard AND feed the blocking triangle into _ray_passes_open_wound, while matching
	# authored interior geometry stays out of the skin-ray test.
	var open_skin_arr := []
	open_skin_arr.resize(Mesh.ARRAY_MAX)
	open_skin_arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(3.0, -1.0, 0.0), Vector3(4.0, -1.0, 0.0), Vector3(3.5, 1.0, 0.0),
	])
	open_skin_arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
	var interior_arr := []
	interior_arr.resize(Mesh.ARRAY_MAX)
	interior_arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-0.5, -0.5, 0.0), Vector3(0.5, -0.5, 0.0), Vector3(0.0, 0.5, 0.0),
	])
	interior_arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
	var shifted_interior_arr := []
	shifted_interior_arr.resize(Mesh.ARRAY_MAX)
	shifted_interior_arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-0.6, -0.6, 0.02), Vector3(0.6, -0.6, 0.02), Vector3(0.0, 0.6, 0.02),
	])
	shifted_interior_arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
	var hole = scene.BREACH.Ent.new()
	hole.c = Vector3.ZERO
	hole.n = Vector3(0.0, 0.0, 1.0)
	hole.R = 0.6
	hole.cut = 0.4
	var pieces_ns := [
		{"surfs": [{"skin": true, "arrays": open_skin_arr}, {"skin": false, "arrays": interior_arr}]},
	]
	var n_match := Node3D.new()
	n_match.set_meta("piece_i", 0)
	var mi_match := MeshInstance3D.new()
	mi_match.name = "WreckHull"
	var m_match := ArrayMesh.new()
	m_match.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, open_skin_arr)
	m_match.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, interior_arr)
	mi_match.mesh = m_match
	n_match.add_child(mi_match)
	scene.failures = 0
	var faces_match: PackedVector3Array = scene._live_wreck_skin_matches_pieces({"nodes": [n_match]}, pieces_ns, "guard_matching_interior")
	_check(int(scene.failures) == 0, "matching authored non-skin surface passes strict guard (failures=%d)" % int(scene.failures))
	_check(faces_match.size() == 3, "matching authored non-skin surface stays out of skin-ray faces (got %d verts)" % faces_match.size())
	_check(scene._ray_passes_open_wound(faces_match, hole), "open wound ray passes when authored non-skin surface matches expected output")

	var n_bad_ns := Node3D.new()
	n_bad_ns.set_meta("piece_i", 0)
	var mi_bad_ns := MeshInstance3D.new()
	mi_bad_ns.name = "WreckHull"
	var m_bad_ns := ArrayMesh.new()
	m_bad_ns.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, open_skin_arr)
	m_bad_ns.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, shifted_interior_arr)
	mi_bad_ns.mesh = m_bad_ns
	n_bad_ns.add_child(mi_bad_ns)
	scene.failures = 0
	var faces_bad_ns: PackedVector3Array = scene._live_wreck_skin_matches_pieces({"nodes": [n_bad_ns]}, pieces_ns, "guard_replaced_nonskin")
	_check(int(scene.failures) > 0, "strict live wreck guard rejects same-count replacement in non-skin surface slot")
	_check(faces_bad_ns.size() == 6, "mismatched non-skin surface triangles are fed into wound-ray faces (got %d verts)" % faces_bad_ns.size())
	_check(not scene._ray_passes_open_wound(faces_bad_ns, hole), "wound-sealing triangle in replaced non-skin slot blocks open-wound ray")

	n0.free()
	n1.free()
	n_match.free()
	n_bad_ns.free()
	scene._quiet_checks = false
	scene.failures = saved_failures
	scene.failure_messages = saved_msgs


func _verify_late_pilot_cut_upload(scene: Node) -> void:
	for spec in [
		["late_sunward_1f", "sunward", -0.016, [[2, 3], [0, 1]]],
		["late_sunward_3f", "sunward", -0.05, [[2, 3], [0, 1]]],
		["late_glass_1f", "glasswrights", -0.016, [[3], [2], [0, 1]]],   # issue 4382: its seed rolls a three-way break
	]:
		var label: String = spec[0]
		var fac: String = spec[1]
		var offset: float = spec[2]
		var want: Array = spec[3]
		var world := Node3D.new()
		world.name = "Battle_" + label
		scene.battle_stage.add_child(world)
		var fx := LateCutFX.new()
		fx.name = "FX_" + label
		world.add_child(fx)
		fx.manual = true
		fx.async_shield_skins = true
		fx.setup({
			"quality": "high",
			"camera": scene.stage_camera if is_instance_valid(scene.stage_camera) else null,
			"shake": 0.0,
			"reduce_flashing": false,
			"seed": 35502900,
		})
		var s = scene._spawn_v2_ship(fx, world, scene.V2_FIXTURE, label, Vector3.ZERO, fac, "Cruiser")
		_check(s != null, "%s: spawned v2 ship for late pilot upload regression probe" % label)
		if s == null:
			await scene._teardown_battle({"world": world, "fx": fx}, [label])
			continue
		for _i in 2:
			fx.step(1.0 / 60.0)
			await process_frame
		var j0: Dictionary = s.hull.seams[0]
		var p_j0: Vector3 = j0["at"]
		p_j0.z += s.hull.W * 0.25
		p_j0.x = DEATH._break_x(j0, p_j0.z)
		var winfo: Dictionary = scene._wound_ship_at(fx, s, p_j0, 0.09, true, label)
		s.set_meta("last_hit", [winfo["hit"]["p"], Vector3.DOWN, fx.now])
		fx.hold_cuts = true
		fx.death(s.id, "cut", {"weapon": "lance"})
		var job: Dictionary = s.get_meta("cut_job", {})
		var paint_cap: float = DEATH._wreck_paint_deadline(s)
		var release_at: float = paint_cap + offset
		var released := false
		var deadline := Time.get_ticks_msec() + 15000
		while Time.get_ticks_msec() < deadline and not s.has_meta("death_hidden"):
			if not released and fx.now + (1.0 / 60.0) >= release_at:
				released = true
				fx.gate.post()
				while s.has_meta("cut_task") and not WorkerThreadPool.is_task_completed(int(s.get_meta("cut_task"))):
					OS.delay_msec(1)
			fx.step(1.0 / 60.0)
			await process_frame
		if not released:
			fx.gate.post()
		var route := String(s.get_meta("death_split_route", ""))
		var pieces: Array = job.get("out", []) if job.get("out") is Array else []
		var got_groups: Array = pieces.map(func(pc: Dictionary) -> Array: return pc.get("segments", []))
		_check(s.has_meta("death_hidden"), "%s: late pilot cut finished breakup" % label)
		_check(route == "labels", "%s: late pilot cut kept v2 labels route (got '%s', cut_ready_at=%.4f, paint_cap=%.4f, fb='%s')" % [
			label, route, float(job.get("cut_ready_at", -1.0)), paint_cap, String(s.get_meta("death_cut_fallback_stage", ""))])
		_check(got_groups == want, "%s: late pilot cut preserved exact segment groups (got %s)" % [label, str(got_groups)])
		_check(fx.wreck_pieces(s.id) == want.size(), "%s: late pilot cut spawned %d live wreck pieces (got %d)" % [label, want.size(), fx.wreck_pieces(s.id)])
		await scene._teardown_battle({"world": world, "fx": fx}, [s.id])
