extends SceneTree
# Issue 4107 (Wave 5C): behavioral regression test for:
#   1. board.gd _wreck_bits MultiMeshInstance3D batching, 2.0m shadow split (< 2.0m OFF, >= 2.0m ON),
#      mid-battle add_wreck() append, and reset_encounter() cleanup.
#   2. world_living.gd tumbling WreckScrap_* / WreckKit_* 2.0m shadow split (< 2.0m OFF, >= 2.0m ON).
#   3. world_rocks.gd Batch sub-2m decorative dust/pebble shadow pruning while keeping
#      SHADOW_CASTING_SETTING_ON on all large blockers, scorched rocks, and >= 2.0m rocks.
#   4. Major gameplay shadow invariant: ship hull/body/turret meshes (ShipView, excluding UI drop/ring/marker
#      helpers), board hulks, and world blocker asteroids retain SHADOW_CASTING_SETTING_ON.
#   5. main.gd time-sliced 7-ship title backdrop staging across frames, load_rules() error teardown,
#      early-cancel safety, and independent threaded-load drain for cancelled prefetches and planet warmup.

const GUARD := preload("res://tools/ci/check_guard.gd")
const BOARD := preload("res://render/board.gd")
const WORLD := preload("res://world/world.gd")
const LIVING := preload("res://world/world_living.gd")
const ROCKS := preload("res://world/world_rocks.gd")
const BAKE := preload("res://world/world_bake.gd")
const MAIN := preload("res://main/main.gd")
const WING := preload("res://render/squadron_wing.gd")
const SHIP_VIEW := preload("res://render/ship_view.gd")
const StaticCaches := preload("res://render/static_caches.gd")

# The pinned title backdrop: this enemy at this battle seed brings four ships against your three.
const SHOWCASE_FAC := "hullbreakers"
const SHOWCASE_SEED := 4311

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


class FailingApi extends RefCounted:
	func load_rules() -> String:
		return "simulated rules failure"


class TestMain extends MAIN:
	var allow_showcase := false
	var fail_rules := false
	# Issue 4311: the live title rolls its enemy, map and fleet, and some enemy fleets are smaller. Pin all three rolls.
	func _instantiate_battle(backdrop := false) -> Node:
		var sc := super._instantiate_battle(backdrop)
		if sc != null and backdrop:
			var facs := showcase_factions()
			_showcase_i = facs.find(SHOWCASE_FAC) + facs.size() - 1   # next_showcase_fac steps on by one
			seed(SHOWCASE_SEED)
			sc.args["seed"] = SHOWCASE_SEED
		return sc
	func _ready() -> void:
		pass
	func _showcase_wanted() -> bool:
		return allow_showcase and str(settings.get("quality", "max")) != "low"
	func _new_showcase_api(api_res: Script) -> Object:
		if fail_rules:
			return FailingApi.new()
		return super._new_showcase_api(api_res)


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
	_test_chorus_squadron_shadows()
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
	var bits_shadow_off := 0
	var bits_shadow_on := 0
	var split_exact := true
	var hulk_meshes := 0
	var hulk_shadows_on := 0
	for node in board.props.find_children("*", "GeometryInstance3D", true, false):
		var gi := node as GeometryInstance3D
		if gi.has_meta("wreck_bit"):
			if gi is MultiMeshInstance3D:
				var mmi := gi as MultiMeshInstance3D
				mmi_batches += 1
				var cnt := mmi.multimesh.instance_count if mmi.multimesh != null else 0
				mmi_instances += cnt
				if mmi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
					bits_shadow_off += cnt
				elif mmi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
					bits_shadow_on += cnt
				else:
					split_exact = false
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

	for batch in board._wreck_bit_batches.values():
		var mmi: MultiMeshInstance3D = batch.get("mmi") as MultiMeshInstance3D
		if not is_instance_valid(mmi) or mmi.multimesh == null:
			split_exact = false
			continue
		var want_shadow := mmi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		for xf: Transform3D in batch.get("xfs", []):
			var sz: float = LIVING.scrap_world_size(mmi.multimesh.mesh, xf.basis.get_scale())
			if want_shadow != (sz >= LIVING.SCRAP_SHADOW_MIN_SIZE):
				split_exact = false

	_check(unbatched_bits == 0 and mmi_batches > 0,
		"board _wreck_bits are 100%% MultiMeshInstance3D batched (unbatched=%d, batches=%d, instances=%d)" % [unbatched_bits, mmi_batches, mmi_instances])
	_check(mmi_instances >= hulk_count * 2 + debris_count * 4 and mmi_batches < mmi_instances / 2,
		"board _wreck_bits collapse %d instances into %d MultiMesh batches" % [mmi_instances, mmi_batches])
	_check(split_exact and bits_shadow_off > 0 and bits_shadow_on > 0,
		"board _wreck_bits split cleanly at %.1fm (< 2m off=%d, >= 2m on=%d)" % [LIVING.SCRAP_SHADOW_MIN_SIZE, bits_shadow_off, bits_shadow_on])
	_check(hulk_meshes > 0 and hulk_shadows_on == hulk_meshes,
		"all board hulk meshes retain SHADOW_CASTING_SETTING_ON (%d/%d)" % [hulk_shadows_on, hulk_meshes])

	# Mid-battle add_wreck() appends 2 instances to the batched MultiMeshes with exact 2.0m shadow split and zero unbatched nodes.
	var before_total := mmi_instances
	board.add_wreck("late_kill", 0, 0, true, "sunward")
	var after_unbatched := 0
	var after_total := 0
	var after_split_ok := true
	for node in board.props.find_children("*", "GeometryInstance3D", true, false):
		var gi := node as GeometryInstance3D
		if gi.has_meta("wreck_bit"):
			if gi is MultiMeshInstance3D:
				after_total += (gi as MultiMeshInstance3D).multimesh.instance_count
			else:
				after_unbatched += 1
	for batch in board._wreck_bit_batches.values():
		var mmi: MultiMeshInstance3D = batch.get("mmi") as MultiMeshInstance3D
		var want_shadow := is_instance_valid(mmi) and mmi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		for xf: Transform3D in batch.get("xfs", []):
			if want_shadow != LIVING.scrap_casts_shadow(mmi.multimesh.mesh, xf.basis.get_scale()):
				after_split_ok = false
	_check(after_unbatched == 0 and after_total == before_total + 2 and after_split_ok,
		"mid-battle add_wreck() appends 2 size-split batched instances cleanly (%d -> %d)" % [before_total, after_total])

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

	var scrap_off_batches := 0
	var scrap_on_batches := 0
	var scrap_off_inst := 0
	var scrap_on_inst := 0
	var scrap_split_ok := true
	var max_shadow_on_size := 0.0
	if w._living != null:
		for child in w._living.get_children():
			if child is MultiMeshInstance3D and (child.name.begins_with("WreckScrap_") or child.name.begins_with("WreckKit_")):
				var mmi := child as MultiMeshInstance3D
				var cnt := mmi.multimesh.instance_count if mmi.multimesh != null else 0
				var min_sz := float(mmi.get_meta("wreck_min_size", 0.0))
				var max_sz := float(mmi.get_meta("wreck_max_size", 0.0))
				if mmi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
					scrap_off_batches += 1
					scrap_off_inst += cnt
					if max_sz >= LIVING.SCRAP_SHADOW_MIN_SIZE:
						scrap_split_ok = false
				elif mmi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
					scrap_on_batches += 1
					scrap_on_inst += cnt
					max_shadow_on_size = maxf(max_shadow_on_size, max_sz)
					if min_sz < LIVING.SCRAP_SHADOW_MIN_SIZE:
						scrap_split_ok = false
				else:
					scrap_split_ok = false
	_check(scrap_split_ok and scrap_off_batches > 0 and scrap_on_batches > 0 and max_shadow_on_size >= 4.0,
		"world_living scraps split at %.1fm (< 2m off: %d batches/%d inst; >= 2m on: %d batches/%d inst, max=%.1fm)" % [
			LIVING.SCRAP_SHADOW_MIN_SIZE, scrap_off_batches, scrap_off_inst, scrap_on_batches, scrap_on_inst, max_shadow_on_size])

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


static func _collect_ship_hull_meshes(node: Node, out: Array[MeshInstance3D]) -> void:
	for child in node.get_children():
		var cname := String(child.name)
		var low := cname.to_lower()
		# Exclude ShipView UI drop-line, ring, selection marker, and VFX overlay helpers (fx_*).
		if cname.begins_with("fx_") or low.contains("shield") or low.contains("glow") or low.contains("plume") or low.contains("rcs"):
			continue
		if child is MeshInstance3D:
			var mi := child as MeshInstance3D
			if mi.mesh != null and mi.visible:
				out.append(mi)
		_collect_ship_hull_meshes(child, out)


func _check_craft_shadows(wing: WING, minimum: int) -> void:
	var meshes: Array[MeshInstance3D] = []
	# Start at the craft roots so the wing's trail ribbons cannot satisfy the minimum.
	for craft in wing.craft:
		if craft is MeshInstance3D and craft.mesh != null and craft.visible:
			meshes.append(craft)
		for mi: MeshInstance3D in craft.find_children("*", "MeshInstance3D", true, false):
			if mi.mesh != null and mi.visible:
				meshes.append(mi)
	var off := 0
	for mi in meshes:
		if mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			off += 1
	_check(meshes.size() >= minimum and off == meshes.size(),
		"visible squadron craft meshes keep SHADOW_CASTING_SETTING_OFF (%d/%d)" % [off, meshes.size()])


func _test_chorus_squadron_shadows() -> void:
	var before := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	var sv := SHIP_VIEW.new()
	root.add_child(sv)
	sv.setup({"id": "sq1", "side": "player", "fac": "chorus", "cls": "Squadron",
		"squadron": true, "q": 0, "r": 0}, Vector3.ZERO)
	_check(sv.hull is WING, "Chorus Squadron builds a SquadronWing")
	if sv.hull is WING:
		_check_craft_shadows(sv.hull, 6)
	sv.free()
	_check(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT) <= before,
		"Chorus Squadron leaks zero orphan nodes")


func _test_title_backdrop_time_slicing_and_ship_shadows() -> void:
	var main := TestMain.new()
	root.add_child(main)
	main.title = StubTitle.new()
	main.add_child(main.title)
	main.allow_showcase = true
	main.settings["quality"] = "high"

	# 1. Complete staged build of the 7-ship title backdrop across multiple frames.
	await main._start_showcase()
	var sc = main.showcase
	_check(main.showcase_stage_slices >= 4,
		"title 7-ship backdrop stages across multiple frame slices (slices=%d)" % main.showcase_stage_slices)
	var fleet: int = sc.api.view()["units"].size() if is_instance_valid(sc) and sc.api != null else 0
	_check(fleet == 7 and str(sc.args["fac"]) == SHOWCASE_FAC, "the pinned title battle has seven ships (%d)" % fleet)
	_check(sc != null and is_instance_valid(sc) and sc.showcase_ready and sc.views.size() == fleet,
		"title backdrop finishes ready with full fleet (views=%d of %d)" % [sc.views.size() if is_instance_valid(sc) else 0, fleet])

	# Verify 100% of actual ship hull / body / turret meshes (including CI placeholder hulls) keep
	# SHADOW_CASTING_SETTING_ON, excluding ShipView's non-hull UI drop-line, ring, and marker helpers.
	var ship_meshes := 0
	var ship_shadows_on := 0
	var ui_helpers_seen := 0
	if is_instance_valid(sc):
		for sv in sc.views.values():
			if not is_instance_valid(sv):
				continue
			for helper_name in ["fx_drop", "fx_drop_dot", "fx_ring", "fx_marker"]:
				if sv.get_node_or_null(helper_name) != null:
					ui_helpers_seen += 1
			var hull_root: Node = sv.get("hull") as Node
			if hull_root == null or not is_instance_valid(hull_root):
				continue
			if hull_root is WING:
				_check_craft_shadows(hull_root, 1)
				continue
			var hull_meshes: Array[MeshInstance3D] = []
			_collect_ship_hull_meshes(hull_root, hull_meshes)
			for m in hull_meshes:
				ship_meshes += 1
				if m.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
					ship_shadows_on += 1
	# Two of the seven showcase units can be squadrons.
	_check(ship_meshes >= 4 and ship_shadows_on == ship_meshes,
		"all ship hull/body/turret meshes keep SHADOW_CASTING_SETTING_ON (%d/%d; UI helpers skipped=%d)" % [ship_shadows_on, ship_meshes, ui_helpers_seen])

	main._clear()
	await process_frame
	await process_frame
	await process_frame

	# 2. Rules load failure inside staged showcase must free sc and reset showcase = null (zero orphans).
	var orphans_fail_before := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	main.title = StubTitle.new()
	main.add_child(main.title)
	main.allow_showcase = true
	main.fail_rules = true
	main.settings["quality"] = "high"
	await main._start_showcase()
	await process_frame
	await process_frame
	var leaked_battles := main.get_children().filter(func(c: Node) -> bool: return c != main.title)
	_check(main.showcase == null and main._staging_showcase == null and leaked_battles.is_empty(),
		"api_inst.load_rules() error frees showcase node and resets showcase = null (leaked=%d)" % leaked_battles.size())
	main.fail_rules = false
	main._clear()
	await process_frame
	await process_frame
	var orphans_fail_after := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	_check(orphans_fail_after <= orphans_fail_before,
		"api_inst.load_rules() failure leaks zero orphan nodes (before=%d after=%d)" % [orphans_fail_before, orphans_fail_after])

	# 3. Cancelled threaded-load drain for both _showcase_prefetches and deferred planet warmup.
	var fix_a := "user://v5c_r2_prefetch_a_%d.tres" % OS.get_process_id()
	var fix_b := "user://v5c_r2_prefetch_b_%d.tres" % OS.get_process_id()
	var res_a := Resource.new()
	var res_b := Resource.new()
	ResourceSaver.save(res_a, fix_a)
	ResourceSaver.save(res_b, fix_b)
	res_a = null
	res_b = null
	var req_a_ok := ResourceLoader.load_threaded_request(fix_a, "", false, ResourceLoader.CACHE_MODE_IGNORE) == OK
	var req_b_ok := ResourceLoader.load_threaded_request(fix_b, "", false, ResourceLoader.CACHE_MODE_IGNORE) == OK
	if req_a_ok:
		main._showcase_prefetches.append(fix_a)
	if req_b_ok:
		main._planet_warmup_path = fix_b
	main._cancel_showcase_staging()
	var drain_deadline := Time.get_ticks_msec() + 5000
	while main.retired_prefetch_count() > 0 and Time.get_ticks_msec() < drain_deadline:
		await process_frame
	await process_frame
	var st_a := ResourceLoader.load_threaded_get_status(fix_a)
	var st_b := ResourceLoader.load_threaded_get_status(fix_b)
	_check(req_a_ok and req_b_ok and main._showcase_prefetches.is_empty() and main._planet_warmup_path == ""
		and main.retired_prefetch_count() == 0
		and st_a != ResourceLoader.THREAD_LOAD_IN_PROGRESS and st_b != ResourceLoader.THREAD_LOAD_IN_PROGRESS,
		"cancelled showcase prefetch and planet warmup threaded loads drain to zero cleanly")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(fix_a))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(fix_b))

	# 4. Early cancellation at every staging slice offset (Play/_clear and Low/restart_showcase).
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
		_check(main.showcase == null and main._staging_showcase == null and main.retired_prefetch_count() == 0,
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
		_check(main.showcase == null and main._staging_showcase == null and main.retired_prefetch_count() == 0,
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
