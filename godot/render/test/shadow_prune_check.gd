extends SceneTree
# Issue 4107 (Wave 5C): behavioral regression test for:
#   1. board.gd _wreck_bits MultiMeshInstance3D batching, SHADOW_CASTING_SETTING_OFF,
#      mid-battle add_wreck() append, and reset_encounter() cleanup.
#   2. world_living.gd tumbling WreckScrap_* / WreckKit_* SHADOW_CASTING_SETTING_OFF.
#   3. world_rocks.gd Batch sub-2m decorative dust/pebble shadow pruning while keeping
#      SHADOW_CASTING_SETTING_ON on all large blockers, scorched rocks, and >= 2.0m rocks.
#   4. Major gameplay shadow invariant: ships (ShipView), board hulks, and world blocker
#      asteroids retain SHADOW_CASTING_SETTING_ON.
#   5. main.gd time-sliced 6-ship title backdrop staging across frames plus early-cancel
#      safety (Play/_clear and Low/restart_showcase at every staging slice) with zero errors or orphans.

const GUARD := preload("res://tools/ci/check_guard.gd")
const BOARD := preload("res://render/board.gd")
const WORLD := preload("res://world/world.gd")
const ROCKS := preload("res://world/world_rocks.gd")
const BAKE := preload("res://world/world_bake.gd")
const MAIN := preload("res://main/main.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const HS := 10.0
const HW := 17.320508


class StubRules extends RefCounted:
	var v := {}
	var w := {}
	func view() -> Dictionary:
		return v
	func world_info() -> Dictionary:
		return w


class StubTitle extends CanvasLayer:
	var revealed := 0
	var covered := 0
	func reveal_showcase() -> void:
		revealed += 1
	func cover_showcase() -> void:
		covered += 1


class TestMain extends MAIN:
	var allow_showcase := false
	func _ready() -> void:
		pass
	func _showcase_wanted() -> bool:
		return allow_showcase and str(settings.get("quality", "max")) != "low"


class ErrSpy extends Logger:
	var count := 0
	var first: Array[String] = []
	func _log_error(fn: String, file: String, line: int, code: String, why: String, _notify: bool,
			kind: int, _bt: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_SCRIPT or kind == ERROR_TYPE_SHADER:
			count += 1
			if first.size() < 5:
				first.append("%s (%s:%d) %s" % [why if why != "" else code, file.get_file(), line, fn])


var failures := 0
var _err_spy := ErrSpy.new()
var _tmp_dir := OS.get_temp_dir().path_join("shadow_prune_check_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])


func _init() -> void:
	GUARD.arm(self, "shadow_prune_check", 120.0)
	OS.set_environment("VS_WORLD_PREVIEW", "1")
	OS.set_environment("VS_WORLD_CACHE", _tmp_dir.path_join("bakes"))
	BAKE._spirv_dir_override = _tmp_dir.path_join("spirv")
	OS.add_logger(_err_spy)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ok: " + what)
	else:
		failures += 1
		printerr("  FAIL: " + what)


static func _hw(q: float, r: float) -> Vector3:
	return Vector3(HW * (q + r / 2.0), 0.0, 1.5 * HS * r)


static func _rm_tree(path: String) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for d in DirAccess.get_directories_at(path):
		_rm_tree(path.path_join(d))
	for f in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(f))
	DirAccess.remove_absolute(path)


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(_tmp_dir.path_join("bakes"))
	DirAccess.make_dir_recursive_absolute(_tmp_dir.path_join("spirv"))

	await _test_board_wreck_bits_and_hulks()
	await _test_world_living_and_rocks()
	_test_rock_batch_threshold()
	await _test_title_backdrop_time_slicing_and_ship_shadows()

	StaticCaches.clear_all()
	BAKE._spirv_dir_override = ""
	OS.remove_logger(_err_spy)
	_check(_err_spy.count == 0, "zero script or shader errors during check (%s)" % str(_err_spy.first))
	_rm_tree(_tmp_dir)
	if failures == 0:
		print("PASS: decorative shadow pruning, _wreck_bits MultiMesh batching, major shadows, and title backdrop time-slicing")
	else:
		printerr("FAIL: shadow_prune_check (%d failures)" % failures)
	quit(0 if failures == 0 else 1)


func _test_board_wreck_bits_and_hulks() -> void:
	var hexes := []
	var terrain := {}
	var hulk_count := 0
	var debris_count := 0
	for q in range(-5, 6):
		for r in range(-5, 6):
			if absi(q + r) <= 5:
				hexes.append({"q": q, "r": r})
				var k := "%d,%d" % [q, r]
				if hulk_count < 25 and (q + r) % 2 == 0 and (q != 0 or r != 0):
					terrain[k] = "hulk"
					hulk_count += 1
				elif debris_count < 10 and (q - r) % 3 == 0 and (q != 0 or r != 0) and not terrain.has(k):
					terrain[k] = "debris"
					debris_count += 1
	var rules := StubRules.new()
	rules.v = {
		"hexes": hexes,
		"terrain": terrain,
		"units": [
			{"id": "p1", "side": "player", "fac": "sunward", "q": 0, "r": 0},
			{"id": "e1", "side": "enemy", "fac": "meridian", "q": 1, "r": 0},
		],
		"map": {},
	}
	rules.w = {"seed": 4107, "biome": {"rock": "stone", "planet": 0}}
	var board: Node3D = BOARD.new()
	board.props_world = false
	root.add_child(board)
	await board.build(rules)

	var unbatched_bits := 0
	var mmi_batches := 0
	var mmi_instances := 0
	var all_bits_shadow_off := true
	var hulk_meshes := 0
	var hulk_shadows_on := 0
	for node in board.props.find_children("*", "GeometryInstance3D", true, false):
		var gi := node as GeometryInstance3D
		if gi.has_meta("wreck_bit"):
			if gi is MultiMeshInstance3D:
				var mmi := gi as MultiMeshInstance3D
				mmi_batches += 1
				mmi_instances += mmi.multimesh.instance_count if mmi.multimesh != null else 0
				if mmi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
					all_bits_shadow_off = false
			else:
				unbatched_bits += 1
		elif gi is MeshInstance3D and not gi.has_meta("hole_debris"):
			# Board hulks (fallback or A4P) live under board.props without wreck_bit meta.
			var p: Node = gi
			var is_hulk := gi.has_meta("hulk_faction") or gi.has_meta("wreck_fallback_faction")
			while not is_hulk and p != null and p != board.props:
				if p.has_meta("hulk_faction") or p.has_meta("wreck_fallback_faction") or p.name.begins_with("Hulk"):
					is_hulk = true
				p = p.get_parent()
			if is_hulk:
				hulk_meshes += 1
				if gi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
					hulk_shadows_on += 1

	_check(unbatched_bits == 0 and mmi_batches > 0,
		"board _wreck_bits are 100%% MultiMeshInstance3D batched (unbatched=%d, batches=%d, instances=%d)" % [unbatched_bits, mmi_batches, mmi_instances])
	_check(mmi_instances >= hulk_count * 2 + debris_count * 4 and mmi_batches < mmi_instances / 2,
		"board _wreck_bits collapse %d instances into %d MultiMesh batches" % [mmi_instances, mmi_batches])
	_check(all_bits_shadow_off, "all board _wreck_bits MultiMesh batches set SHADOW_CASTING_SETTING_OFF")
	_check(hulk_meshes > 0 and hulk_shadows_on == hulk_meshes,
		"all board hulk meshes retain SHADOW_CASTING_SETTING_ON (%d/%d)" % [hulk_shadows_on, hulk_meshes])

	# Mid-battle add_wreck() appends 2 instances to the batched MultiMeshes with zero unbatched nodes.
	var before_total := mmi_instances
	board.add_wreck("late_kill", 0, 0, true, "sunward")
	var after_unbatched := 0
	var after_total := 0
	var after_shadow_off := true
	for node in board.props.find_children("*", "GeometryInstance3D", true, false):
		var gi := node as GeometryInstance3D
		if gi.has_meta("wreck_bit"):
			if gi is MultiMeshInstance3D:
				after_total += (gi as MultiMeshInstance3D).multimesh.instance_count
				if gi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
					after_shadow_off = false
			else:
				after_unbatched += 1
	_check(after_unbatched == 0 and after_total == before_total + 2 and after_shadow_off,
		"mid-battle add_wreck() appends 2 batched shadow-off instances cleanly (%d -> %d)" % [before_total, after_total])

	board.reset_encounter()
	_check(board._wreck_bit_batches.is_empty(), "board.reset_encounter() clears _wreck_bit_batches cleanly")
	board.queue_free()
	await process_frame
	await process_frame


func _test_world_living_and_rocks() -> void:
	var w: WORLD = WORLD.new()
	root.add_child(w)
	var view := {
		"round": 1,
		"units": [
			{"id": "p1", "side": "player", "fac": "sunward", "q": -3, "r": 0},
			{"id": "e1", "side": "enemy", "fac": "hullbreakers", "q": 3, "r": 0},
		],
		"terrain": {
			"-1,0": "debris", "1,0": "debris", "0,1": "debris",
			"-2,1": "rock", "2,-1": "rock", "0,-2": "rock",
		},
		"map": {},
	}
	var opts := {
		"biome": {"rock": "stone", "planet": 0},
		"hex_world": _hw,
		"quality": "max",
		"seed": 41071,
	}
	await w.build(view, opts)

	var scrap_count := 0
	var scrap_shadow_off := 0
	if w._living != null:
		for child in w._living.get_children():
			if child is MultiMeshInstance3D and (child.name.begins_with("WreckScrap_") or child.name.begins_with("WreckKit_")):
				scrap_count += 1
				if (child as MultiMeshInstance3D).cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
					scrap_shadow_off += 1
	_check(scrap_count > 0 and scrap_shadow_off == scrap_count,
		"world_living tumbling WreckScrap/WreckKit MultiMeshes disable shadows (%d/%d off)" % [scrap_shadow_off, scrap_count])

	# Verify world blocker asteroids keep SHADOW_CASTING_SETTING_ON while small dust/pebble batches drop shadows.
	var rock_shadow_on := 0
	var rock_shadow_off := 0
	for child in w.find_children("*", "MultiMeshInstance3D", true, false):
		var mmi := child as MultiMeshInstance3D
		if mmi.get_parent() == w._living:
			continue
		if mmi.material_override is ShaderMaterial and (mmi.material_override as ShaderMaterial).shader != null \
				and (mmi.material_override as ShaderMaterial).shader.code.contains("rock_radius"):
			if mmi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
				rock_shadow_on += mmi.multimesh.instance_count
			elif mmi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				rock_shadow_off += mmi.multimesh.instance_count
	_check(rock_shadow_on > 0, "world large asteroid blocker batches retain SHADOW_CASTING_SETTING_ON (%d instances)" % rock_shadow_on)
	_check(rock_shadow_off > 0, "world decorative dust/pebble rock batches disable shadow casting (%d instances)" % rock_shadow_off)

	w.queue_free()
	await process_frame
	await process_frame


func _test_rock_batch_threshold() -> void:
	var batch := ROCKS.Batch.new()
	var mat := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = "shader_type spatial;\ninstance uniform float rock_radius = 1.0;\nuniform bool scanned = false;\nuniform float shape_k = 0.0;\nuniform float tumble_k = 0.0;\nvoid fragment() { ALBEDO = vec3(0.5); }\n"
	mat.shader = sh
	mat.set_shader_parameter("shape_k", 0.0)
	mat.set_shader_parameter("tumble_k", 0.0)
	var box := BoxMesh.new()
	var mesh_of := func(_name: String) -> Mesh: return box

	# Decorative sub-2m rocks (non-scorch): MUST drop shadows.
	batch.add("scan_00", mat, true, Transform3D(Basis.from_scale(Vector3.ONE * 1.1), Vector3(1, 0, 0)), Vector3.UP, 0.1, 0.11, false)
	batch.add("frag_00_lo", mat, true, Transform3D(Basis.from_scale(Vector3.ONE * 1.85), Vector3(2, 0, 0)), Vector3.UP, 0.1, 0.22, false)
	# Major rocks & blockers (>= 2.0m or scorch): MUST keep SHADOW_CASTING_SETTING_ON.
	batch.add("frag_01_lo", mat, true, Transform3D(Basis.from_scale(Vector3.ONE * 2.1), Vector3(3, 0, 0)), Vector3.UP, 0.1, 0.33, false)
	batch.add("scan_00", mat, true, Transform3D(Basis.from_scale(Vector3.ONE * 6.8), Vector3(4, 0, 0)), Vector3.UP, 0.1, 0.44, false)
	batch.add("scan_00", mat, true, Transform3D(Basis.from_scale(Vector3.ONE * 6.8), Vector3(5, 0, 0)), Vector3.UP, 0.1, 0.55, true)
	batch.add("frag_02_lo", mat, true, Transform3D(Basis.from_scale(Vector3.ONE * 1.4), Vector3(6, 0, 0)), Vector3.UP, 0.1, 0.66, true)

	var host := Node3D.new()
	root.add_child(host)
	var total := batch.build(host, mesh_of)
	var on_inst := 0
	var off_inst := 0
	for child in host.get_children():
		var mmi := child as MultiMeshInstance3D
		if mmi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
			on_inst += mmi.multimesh.instance_count
		elif mmi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			off_inst += mmi.multimesh.instance_count
	_check(total == 6 and off_inst == 2 and on_inst == 4,
		"ROCKS.Batch prunes sub-2m non-scorch pebbles (off=%d) and keeps >= 2m / scorched blockers ON (on=%d)" % [off_inst, on_inst])
	host.free()


func _test_title_backdrop_time_slicing_and_ship_shadows() -> void:
	var main := TestMain.new()
	root.add_child(main)
	main.title = StubTitle.new()
	main.add_child(main.title)
	main.allow_showcase = true
	main.settings["quality"] = "high"

	# 1. Complete staged build of the 6-ship title backdrop across multiple frames.
	await main._start_showcase()
	var sc = main.showcase
	_check(main.showcase_stage_slices >= 4,
		"title 6-ship backdrop stages across multiple frame slices (slices=%d)" % main.showcase_stage_slices)
	_check(sc != null and is_instance_valid(sc) and sc.showcase_ready and sc.views.size() >= 5,
		"title backdrop finishes ready with full fleet (views=%d)" % (sc.views.size() if is_instance_valid(sc) else 0))

	# Verify 100% of ship hull meshes in the 6-ship backdrop retain SHADOW_CASTING_SETTING_ON.
	var ship_meshes := 0
	var ship_shadows_on := 0
	if is_instance_valid(sc):
		for sv in sc.views.values():
			if not is_instance_valid(sv):
				continue
			for mi in sv.find_children("*", "MeshInstance3D", true, false):
				var m := mi as MeshInstance3D
				if m.mesh == null or not m.visible:
					continue
				# Skip transparent shield domes/glow overlays if any; check opaque hull geometry.
				if m.name.to_lower().contains("shield") or m.name.to_lower().contains("glow") or m.name.to_lower().contains("plume"):
					continue
				ship_meshes += 1
				if m.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
					ship_shadows_on += 1
	_check(ship_meshes >= 5 and ship_shadows_on == ship_meshes,
		"all ship hull meshes keep SHADOW_CASTING_SETTING_ON (%d/%d)" % [ship_shadows_on, ship_meshes])

	main._clear()
	await process_frame
	await process_frame
	await process_frame

	# 2. Early cancellation at every staging slice offset (Play/_clear and Low/restart_showcase).
	var orphans_before := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	for offset in [0, 1, 2, 3]:
		# Case A: Play/Continue clicked early (_clear).
		main.title = StubTitle.new()
		main.add_child(main.title)
		main.allow_showcase = true
		main.settings["quality"] = "high"
		main._start_showcase()
		for _f in offset:
			await process_frame
		main._clear()
		for _w in 6:
			await process_frame
		_check(main.showcase == null and main._staging_showcase == null,
			"early _clear() at slice offset %d cancels staged title backdrop cleanly" % offset)

		# Case B: switched Graphics to Low mid-staging (restart_showcase).
		main.title = StubTitle.new()
		main.add_child(main.title)
		main.allow_showcase = true
		main.settings["quality"] = "high"
		main._start_showcase()
		for _f in offset:
			await process_frame
		main.settings["quality"] = "low"
		main.restart_showcase()
		for _w in 6:
			await process_frame
		_check(main.showcase == null and main._staging_showcase == null,
			"early restart_showcase() -> Low at slice offset %d cancels staged title backdrop cleanly" % offset)
		main._clear()
		await process_frame
		await process_frame

	var orphans_after := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	_check(orphans_after <= orphans_before,
		"early backdrop cancellation across all slice offsets leaks zero orphan nodes (before=%d after=%d)" % [orphans_before, orphans_after])

	main.queue_free()
	await process_frame
	await process_frame
