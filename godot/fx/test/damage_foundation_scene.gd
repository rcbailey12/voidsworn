extends Node3D
# Issue 3550 (Phase 1 playtest gate; #2503 / #3448 follow-up):
# Dedicated deterministic damage foundation test scene covering:
#   1. Wounded-then-killed transitions (settled open wound across an opening v2 joint,
#      off-joint wound plus aft cut, and deferred wound rebuild mid-tell) proving existing
#      open wounds remain intact and unsealed on the final wreck meshes.
#   2. Multi-joint breakup combinations across v2-labelled hulls (all four legal joint
#      combinations: none [], forward [0], aft [1], both [0, 1]) across factions, coexisting
#      in the same battle with v1 authored-seam and plain legacy fallback hulls.
#   3. Per-kill frame-time timing measurement (death_call_ms, kill_frame_ms, split_wall_ms,
#      overlap kill-frame ms, peak_step_ms) plus finite transform/vertex audits and clean teardown.
#
# Capture-ready: open res://fx/test/damage_foundation_scene.tscn directly or run:
#   godot --path godot res://fx/test/damage_foundation_scene.tscn -- [--glb <v2.glb>] [--out <dir>] [--mode <all|wounded|combos|coexist|overlap>]
# CI headless verification runs through res://fx/test/damage_foundation_scene_check.gd.

const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const HULL := preload("res://fx/fx_hull.gd")
const LABELS := preload("res://fx/fx_destruct_labels.gd")
const ROOT := preload("res://tools/ci/world_root.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

const V2_FIXTURE := "res://fx/test/fixtures/destruct_v2_fixture.glb.gz"
const FIXED_DT := 1.0 / 60.0
const SPLIT_TIMEOUT_MS := 25000
const SANITY_KILL_MS_MAX := 10000.0
const SEED_BASE := 35502026

@onready var stage_camera: Camera3D = $StageCamera
@onready var battle_stage: Node3D = $BattleStage

var failures := 0
var failure_messages: Array[String] = []
var _quiet_checks := false
var kill_records: Array[Dictionary] = []
var overlap_records: Array[Dictionary] = []
var peak_step_ms := 0.0
var checked_nodes := 0
var checked_meshes := 0
var checked_vertices := 0


func _ready() -> void:
	if is_instance_valid(stage_camera):
		stage_camera.look_at(Vector3.ZERO, Vector3.UP)
	# When launched standalone as the current scene, execute the full suite automatically.
	if get_tree() != null and get_tree().current_scene == self:
		_run_standalone.call_deferred()


func _run_standalone() -> void:
	var opts := _parse_cli_args(OS.get_cmdline_user_args())
	var summary := await run_suite(opts)
	print_summary(summary)
	await teardown_stage()
	FX.clear_static()
	STATIC_CACHES.clear_all()
	await get_tree().process_frame
	get_tree().quit(1 if failures > 0 else 0)


func _parse_cli_args(args: PackedStringArray) -> Dictionary:
	var opts := {
		"v2_glb": V2_FIXTURE,
		"out_dir": "",
		"mode": "all",
	}
	var i := 0
	while i < args.size():
		match args[i]:
			"--glb":
				if i + 1 < args.size():
					opts["v2_glb"] = args[i + 1]
					i += 1
			"--out":
				if i + 1 < args.size():
					opts["out_dir"] = args[i + 1]
					i += 1
			"--mode":
				if i + 1 >= args.size() or args[i + 1].begins_with("--"):
					opts["mode"] = ""
					return opts
				opts["mode"] = args[i + 1]
				i += 1
		i += 1
	return opts


func _check(ok: bool, msg: String) -> void:
	if not ok:
		failures += 1
		failure_messages.append(msg)
		if not _quiet_checks:
			printerr("damage_foundation_scene FAIL: ", msg)


func _load_glb(path: String) -> Node3D:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var source := path.replace("\\", "/")
	if source.ends_with(".gz"):
		var raw := FileAccess.get_file_as_bytes(source)
		if raw.is_empty():
			return null
		var bytes := raw.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
		if bytes.is_empty() or doc.append_from_buffer(bytes, source.get_base_dir(), state) != OK:
			return null
	elif doc.append_from_file(source, state) != OK:
		return null
	return doc.generate_scene(state) as Node3D


func _configure_capture_environment(out_dir: String) -> void:
	if out_dir.is_empty() or DisplayServer.get_name() == "headless":
		return
	DirAccess.make_dir_recursive_absolute(out_dir)
	if get_node_or_null("CaptureEnv") == null:
		var we := WorldEnvironment.new()
		we.name = "CaptureEnv"
		var env := Environment.new()
		env.background_mode = Environment.BG_COLOR
		env.background_color = Color(0.02, 0.025, 0.035)
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = Color(0.22, 0.25, 0.30)
		env.ambient_light_energy = 0.7
		we.environment = env
		add_child(we)


func _maybe_capture(out_dir: String, shot_name: String) -> void:
	if out_dir.is_empty() or DisplayServer.get_name() == "headless":
		return
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if img == null:
		_check(false, "capture %s returned null image" % shot_name)
		return
	var stage := "cloud direction check" if preload("res://tools/picture_provenance.gd").capture_is_direction_check() else "pre-merge capture"
	var err: Error = preload("res://tools/picture_provenance.gd").save_png(img, out_dir.path_join(shot_name + ".png"), stage)
	_check(err == OK, "capture %s save_png failed (err=%d)" % [shot_name, err])


func _make_battle_world(tag: String, quality: String, reduce_flashing: bool, seed_offset: int) -> Dictionary:
	var world := Node3D.new()
	world.name = "Battle_" + tag
	battle_stage.add_child(world)
	var fx = FX.new()
	fx.name = "FX_" + tag
	world.add_child(fx)
	fx.manual = true
	# Issue 3212: Godot's headless dummy MeshStorage RID_Owner is not thread-safe under
	# concurrent multi-kill worker ArrayMesh uploads; route headless uploads via main thread
	# while keeping worker mesh uploads enabled in windowed runs.
	fx.async_shield_skins = DisplayServer.get_name() == "headless"
	fx.setup({
		"quality": quality,
		"camera": stage_camera if is_instance_valid(stage_camera) else null,
		"shake": 0.0,
		"reduce_flashing": reduce_flashing,
		"seed": SEED_BASE + seed_offset,
	})
	return {"world": world, "fx": fx}


func _teardown_battle(battle: Dictionary, ship_ids: Array) -> void:
	var fx = battle.get("fx")
	var world := battle.get("world") as Node3D
	if is_instance_valid(fx):
		for id in ship_ids:
			fx.clear_wreck(String(id))
			fx.remove_ship(String(id), true)
		fx.release(true)
	if is_instance_valid(world):
		if world.get_parent() != null:
			world.get_parent().remove_child(world)
		world.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	var wait_frames := 0
	while FX.retired_count() > 0 and wait_frames < 300:
		await get_tree().process_frame
		wait_frames += 1
	_check(FX.retired_count() == 0, "battle teardown drained all retired worker jobs (%d left)" % FX.retired_count())


func teardown_stage() -> void:
	if is_instance_valid(battle_stage):
		for child in battle_stage.get_children():
			battle_stage.remove_child(child)
			child.queue_free()
	var env_node := get_node_or_null("CaptureEnv")
	if is_instance_valid(env_node):
		remove_child(env_node)
		env_node.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame


func _spawn_v2_ship(fx, world: Node3D, glb_path: String, id: String, at: Vector3, faction: String,
		cls := "Cruiser", legal_override: Variant = null) -> Variant:
	var scene := _load_glb(glb_path)
	if scene == null:
		_check(false, "%s: failed to load v2 GLB %s" % [id, glb_path])
		return null
	HULL.separate_imported_rooms(scene)
	if legal_override is Array:
		for node in [scene] + scene.find_children("*", "Node3D", true, false):
			var ex = node.get_meta("extras", {})
			if ex is Dictionary and ex.has("voidsworn_destruct"):
				var con: Dictionary = ex["voidsworn_destruct"]
				if con.has("v2") and con["v2"] is Dictionary:
					con["v2"]["legal"] = (legal_override as Array).duplicate(true)
	var holder := ROOT.hold(world, scene, 20.0)
	holder.name = "ship_" + id
	holder.position = at
	fx.add_ship(id, holder, {"faction": faction, "cls": cls, "size": 1.0, "cut_on_arrival": false})
	var s = fx.ship(id)
	_check(s != null, "%s: registered with fx" % id)
	if s == null:
		return null
	_check(not s.hull.destruct_v2.is_empty(), "%s: destruct_v2 payload reached hull reader" % id)
	_check(not s.hull.destruct_faces.is_empty(), "%s: destruct_faces cached on hull reader" % id)
	_check(s.meshes.all(func(mi: Node3D) -> bool: return not str(mi.name).begins_with("joint_")),
		"%s: hidden joint faces excluded from live hull meshes" % id)
	return s


func _spawn_v1_authored_ship(fx, world: Node3D, id: String, at: Vector3, faction: String,
		cls := "Cruiser", cut_on_arrival := false) -> Variant:
	var holder := Node3D.new()
	holder.name = "ship_" + id
	world.add_child(holder)
	holder.position = at
	var mi := MeshInstance3D.new()
	mi.name = "v1_hull_mesh"
	var am := ArrayMesh.new()
	var box := BoxMesh.new()
	box.size = Vector3(20.0, 3.0, 5.0)
	box.subdivide_width = 19
	box.subdivide_height = 3
	box.subdivide_depth = 5
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	var ext_mat := StandardMaterial3D.new()
	ext_mat.resource_name = "v1_fallback_hull"
	am.surface_set_material(0, ext_mat)
	var deck := BoxMesh.new()
	deck.size = Vector3(18.0, 0.25, 4.0)
	deck.subdivide_width = 15
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, deck.get_mesh_arrays())
	var int_mat := StandardMaterial3D.new()
	int_mat.resource_name = "v1_inside_0"
	int_mat.set_meta("fx_authored_interior", true)
	am.surface_set_material(1, int_mat)
	mi.mesh = am
	holder.add_child(mi)
	holder.set_meta("voidsworn_destruct", {
		"version": 1,
		"interior_materials": ["v1_inside_0"],
		"seams": [
			{"p": [-4.0, 0.0, 0.0], "n": [1.0, 0.0, 0.0]},
			{"p": [4.0, 0.0, 0.0], "n": [1.0, 0.0, 0.0]},
		],
	})
	HULL.separate_imported_rooms(holder)
	fx.add_ship(id, holder, {"faction": faction, "cls": cls, "size": 1.0, "cut_on_arrival": cut_on_arrival})
	var s = fx.ship(id)
	_check(s != null and s.hull.authored and s.hull.destruct_v2.is_empty(),
		"%s: v1 authored fallback has seams and no destruct_v2" % id)
	return s


func _spawn_v1_legacy_ship(fx, world: Node3D, id: String, at: Vector3, faction: String, cls := "Cruiser") -> Variant:
	var holder := Node3D.new()
	holder.name = "ship_" + id
	world.add_child(holder)
	holder.position = at
	var mi := MeshInstance3D.new()
	mi.name = "legacy_box_mesh"
	var box := BoxMesh.new()
	box.size = Vector3(18.0, 3.0, 5.0)
	box.subdivide_width = 15
	box.subdivide_depth = 5
	mi.mesh = box
	mi.set_surface_override_material(0, StandardMaterial3D.new())
	holder.add_child(mi)
	fx.add_ship(id, holder, {"faction": faction, "cls": cls, "size": 1.0, "cut_on_arrival": false})
	var s = fx.ship(id)
	_check(s != null and not s.hull.authored and s.hull.destruct_v2.is_empty(),
		"%s: plain legacy v1 hull stays unauthored fallback" % id)
	return s


# A live flush can return with work pending after its short drain deadline.
# Settle the fixture before sampling the skin, including any queued rebuild.
func _settle_damage(fx, s) -> void:
	var deadline := Time.get_ticks_msec() + SPLIT_TIMEOUT_MS
	while s.damage_pending():
		if not FX.worker_ready_before(s._dmg_task, deadline):
			_check(false, "%s: timed out waiting for wound rebuild" % s.id)
			return
		s.flush_damage(fx)


func _wound_ship_at(fx, s, probe_local: Vector3, radius_frac: float, flush_now: bool, label: String) -> Dictionary:
	var hit: Dictionary = s.hull.ray(probe_local + Vector3.UP * 30.0, Vector3.DOWN)
	_check(not hit.is_empty(), "%s: wound ray hit outer plating" % label)
	if hit.is_empty():
		return {}
	var hole: BREACH.Ent = BREACH.place_hole(s.hull, hit["p"], hit["n"], s.hull.L * radius_frac, fx.now + 1.0, s.faction)
	_check(hole.has_cut() and not hole.thin_shear, "%s: place_hole opened a real Wounds V2 cut" % label)
	var clean := _skin_snapshot(s, false)
	s._ents[1].append(hole)
	s._dmg_request(fx)
	var damaged := {}
	if flush_now:
		_settle_damage(fx, s)
		damaged = _skin_snapshot(s, true)
		_check(clean != damaged, "%s: wound rebuild modified hull plating triangles" % label)
		_check(_ray_passes_open_wound(_skin_faces_from_ship(s), hole),
			"%s: open wound cavity has no outer plating blocking its centre" % label)
	return {
		"hit": hit,
		"hole": hole,
		"clean": clean,
		"damaged": damaged,
	}


func _step_fx(fx) -> float:
	var t0 := Time.get_ticks_usec()
	fx.step(FIXED_DT)
	var ms := float(Time.get_ticks_usec() - t0) / 1000.0
	peak_step_ms = maxf(peak_step_ms, ms)
	return ms


func _timed_kill(fx, s, cause: String, kill_info: Dictionary) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	fx.death(s.id, cause, kill_info)
	var death_call_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	_step_fx(fx)
	var kill_frame_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	return {
		"id": s.id,
		"faction": s.faction,
		"cause": cause,
		"start_usec": t0,
		"death_call_ms": death_call_ms,
		"kill_frame_ms": kill_frame_ms,
	}


func _wait_for_splits(fx, ships: Array, start_usecs: Dictionary) -> Dictionary:
	var split_ms := {}
	var deadline := Time.get_ticks_msec() + SPLIT_TIMEOUT_MS
	while Time.get_ticks_msec() < deadline:
		_step_fx(fx)
		await get_tree().process_frame
		for s in ships:
			if not split_ms.has(s.id) and s.has_meta("death_split_route") and s.has_meta("death_hidden"):
				var t0: int = int(start_usecs.get(s.id, Time.get_ticks_usec()))
				split_ms[s.id] = snappedf(float(Time.get_ticks_usec() - t0) / 1000.0, 0.01)
		if split_ms.size() == ships.size():
			break
	return split_ms


func _find_wreck(fx, id: String) -> Dictionary:
	for w in fx.dstate.get("wrecks", []):
		if String(w.get("id", "")) == id:
			return w
	return {}


func _record_kill_timing(rec: Dictionary, route: String, combo_label: String, piece_count: int, split_wall_ms: float) -> void:
	var entry := {
		"id": String(rec["id"]),
		"faction": String(rec["faction"]),
		"cause": String(rec["cause"]),
		"route": route,
		"combo": combo_label,
		"pieces": piece_count,
		"death_call_ms": snappedf(float(rec["death_call_ms"]), 0.01),
		"kill_frame_ms": snappedf(float(rec["kill_frame_ms"]), 0.01),
		"split_wall_ms": snappedf(split_wall_ms, 0.01),
	}
	kill_records.append(entry)
	var call_ok := is_finite(float(rec["death_call_ms"])) and float(rec["death_call_ms"]) >= 0.0 and float(rec["death_call_ms"]) < SANITY_KILL_MS_MAX
	var frame_ok := is_finite(float(rec["kill_frame_ms"])) and float(rec["kill_frame_ms"]) >= 0.0 and float(rec["kill_frame_ms"]) < SANITY_KILL_MS_MAX
	var split_ok := is_finite(split_wall_ms) and split_wall_ms >= 0.0
	_check(call_ok and frame_ok and split_ok,
		"%s: kill timing values are finite and bounded (call=%.2fms frame=%.2fms split=%.2fms)" % [
			entry["id"], float(rec["death_call_ms"]), float(rec["kill_frame_ms"]), split_wall_ms])
	print("damage_foundation_scene: kill id=%s faction=%s route=%s combo=%s pieces=%d death_call_ms=%.2f kill_frame_ms=%.2f split_wall_ms=%.2f" % [
		entry["id"], entry["faction"], entry["route"], entry["combo"], entry["pieces"],
		entry["death_call_ms"], entry["kill_frame_ms"], entry["split_wall_ms"]])


func _skin_faces_from_ship(s) -> PackedVector3Array:
	var out := PackedVector3Array()
	var inv: Transform3D = s.root.global_transform.affine_inverse()
	for mi: MeshInstance3D in s.meshes:
		if not is_instance_valid(mi) or mi.mesh == null:
			continue
		var xf: Transform3D = inv * mi.global_transform
		for si in mi.mesh.get_surface_count():
			var mat: Material = mi.mesh.surface_get_material(si)
			if mat == null or not str(mat.resource_name).ends_with("_hull"):
				continue
			var arr: Array = s.current_arrays(mi, si, true)
			if arr.is_empty():
				continue
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			for i in idx:
				out.append(xf * verts[i])
	return out


func _skin_snapshot(s, for_cut: bool, poses := {}) -> Dictionary:
	var out := PackedVector3Array()
	var inv: Transform3D = s.root.global_transform.affine_inverse()
	for mi: MeshInstance3D in s.meshes:
		if not is_instance_valid(mi) or mi.mesh == null:
			continue
		var xf: Transform3D = poses[mi] if poses.has(mi) else inv * mi.global_transform
		for si in mi.mesh.get_surface_count():
			var mat: Material = mi.mesh.surface_get_material(si)
			if mat == null or not str(mat.resource_name).ends_with("_hull"):
				continue
			var arr: Array = s.current_arrays(mi, si, for_cut)
			if arr.is_empty():
				continue
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			for i in idx:
				out.append(xf * verts[i])
	return _triangle_keys(out)


func _skin_faces_from_pieces(pieces: Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	for pc in pieces:
		for sd in pc.get("surfs", []):
			if not bool(sd.get("skin", false)):
				continue
			var v: PackedVector3Array = sd["arrays"][Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = sd["arrays"][Mesh.ARRAY_INDEX]
			for i in idx:
				out.append(v[i])
	return out


func _live_wreck_skin_matches_pieces(wreck: Dictionary, pieces: Array, label: String) -> PackedVector3Array:
	var out := PackedVector3Array()
	var expected_skin_surfs := 0
	for pc in pieces:
		for sd in pc.get("surfs", []):
			if bool(sd.get("skin", false)):
				expected_skin_surfs += 1
	var seen_pieces := {}
	var matched_surfs := 0
	var max_vertex_err := 0.0
	for nd in wreck.get("nodes", []):
		if not is_instance_valid(nd):
			_check(false, "%s: wreck node list contains invalid node" % label)
			continue
		var pi: int = int((nd as Node).get_meta("piece_i", -1))
		if pi < 0 or pi >= pieces.size():
			_check(false, "%s: wreck node carries out-of-range piece_i=%d (expected 0..%d)" % [label, pi, pieces.size() - 1])
			continue
		if seen_pieces.has(pi):
			_check(false, "%s: duplicate live wreck node for piece %d" % [label, pi])
			continue
		seen_pieces[pi] = true
		var pc: Dictionary = pieces[pi]
		var surfs: Array = pc.get("surfs", [])
		var wreck_mi := (nd as Node).get_node_or_null("WreckHull") as MeshInstance3D
		if wreck_mi == null or wreck_mi.mesh == null:
			_check(false, "%s: live wreck piece %d missing WreckHull mesh" % [label, pi])
			continue
		var am := wreck_mi.mesh
		var live_surf_count := am.get_surface_count()
		_check(live_surf_count == surfs.size(),
			"%s: live WreckHull piece %d surface count matches expected pieces (%d vs %d)" % [label, pi, live_surf_count, surfs.size()])
		var count := mini(live_surf_count, surfs.size())
		for si in count:
			var is_skin := bool(surfs[si].get("skin", false))
			var arr := am.surface_get_arrays(si)
			if arr.is_empty() or not (arr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
				_check(false, "%s: live WreckHull piece %d surf %d returned invalid vertex arrays" % [label, pi, si])
				continue
			var cpu_arr: Array = surfs[si]["arrays"]
			var cpu_v: PackedVector3Array = cpu_arr[Mesh.ARRAY_VERTEX]
			var cpu_idx: Variant = cpu_arr[Mesh.ARRAY_INDEX]
			var live_v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var live_idx: Variant = arr[Mesh.ARRAY_INDEX]
			var same_count := live_v.size() == cpu_v.size()
			var cpu_has_idx := cpu_idx is PackedInt32Array and not (cpu_idx as PackedInt32Array).is_empty()
			var live_has_idx := live_idx is PackedInt32Array and not (live_idx as PackedInt32Array).is_empty()
			var same_idx := (cpu_has_idx == live_has_idx) and (not cpu_has_idx or (live_idx as PackedInt32Array) == (cpu_idx as PackedInt32Array))
			var surf_err := 0.0
			if same_count:
				for k in live_v.size():
					surf_err = maxf(surf_err, live_v[k].distance_to(cpu_v[k]))
				max_vertex_err = maxf(max_vertex_err, surf_err)
			var surf_matches := same_count and same_idx and surf_err <= 0.005
			_check(surf_matches,
				"%s: live WreckHull piece %d surf %d (%s) matches expected piece (verts %d vs %d, idx_ok=%s, err=%.5f)" % [
					label, pi, si, "skin" if is_skin else "interior", live_v.size(), cpu_v.size(), str(same_idx), surf_err])
			if is_skin:
				matched_surfs += 1
			# Always include live skin triangles in the wound-ray test; keep matching authored interior geometry
			# out of the skin-ray test, but feed any mismatched non-skin replacement triangles into it so a
			# wound-sealing edit in a non-skin slot cannot evade ray occlusion.
			if is_skin or not surf_matches:
				if live_has_idx:
					for k in (live_idx as PackedInt32Array):
						out.append(live_v[k])
				else:
					out.append_array(live_v)
		for extra_si in range(surfs.size(), live_surf_count):
			var extra_arr := am.surface_get_arrays(extra_si)
			if extra_arr.is_empty() or not (extra_arr[Mesh.ARRAY_VERTEX] is PackedVector3Array):
				continue
			var extra_v: PackedVector3Array = extra_arr[Mesh.ARRAY_VERTEX]
			var extra_idx: Variant = extra_arr[Mesh.ARRAY_INDEX]
			if extra_idx is PackedInt32Array and not (extra_idx as PackedInt32Array).is_empty():
				for k in (extra_idx as PackedInt32Array):
					out.append(extra_v[k])
			else:
				out.append_array(extra_v)
	for pi in pieces.size():
		_check(seen_pieces.has(pi), "%s: expected live wreck piece %d is present" % [label, pi])
	_check(expected_skin_surfs > 0 and matched_surfs == expected_skin_surfs and max_vertex_err <= 0.005,
		"%s: live WreckHull uploaded skin matches all expected wounded surfaces within compression tolerance (surfs=%d/%d max_err=%.5f)" % [label, matched_surfs, expected_skin_surfs, max_vertex_err])
	return out


func _ray_passes_open_wound(skin_faces: PackedVector3Array, hole: BREACH.Ent) -> bool:
	if skin_faces.size() < 3:
		return false
	var tm := TriangleMesh.new()
	tm.create_from_faces(skin_faces)
	var ray_from: Vector3 = hole.c + hole.n * maxf(hole.R * 0.5, 0.25)
	var ray_to: Vector3 = hole.c - hole.n * maxf(hole.cut * 0.5, 0.15)
	var hit := tm.intersect_segment(ray_from, ray_to)
	return hit.is_empty()


func _triangle_keys(vertices: PackedVector3Array) -> Dictionary:
	var out := {}
	for i in range(0, vertices.size() - 2, 3):
		var a := vertices[i]
		var b := vertices[i + 1]
		var c := vertices[i + 2]
		if a == b or b == c or c == a:
			continue
		var k: Array = [a, b, c]
		k.sort()
		out[k] = int(out.get(k, 0)) + 1
	return out


func _verify_v2_label_pieces(pieces: Array, expected_groups: Array, expected_faces: Array, label: String,
		check_exact_topology: bool) -> void:
	_check(not pieces.is_empty(), "%s: label split produced pieces" % label)
	if check_exact_topology:
		var got_groups: Array = pieces.map(func(pc: Dictionary) -> Array: return pc.get("segments", []))
		_check(got_groups == expected_groups,
			"%s: segment groups match %s (got %s)" % [label, str(expected_groups), str(got_groups)])
	var found_faces: Array = []
	for pc in pieces:
		_check(not pc.has("cap"), "%s: v2 labelled piece has authored joint faces, never a procedural cap" % label)
		var joint_verts := PackedVector3Array()
		for sd in pc.get("surfs", []):
			if sd.has("joint_face"):
				found_faces.append(String(sd["joint_face"]))
				joint_verts.append_array(sd["arrays"][Mesh.ARRAY_VERTEX])
		var lip: PackedVector3Array = pc.get("lip", PackedVector3Array())
		_check(lip.is_empty() == joint_verts.is_empty() and pc.get("edge") == lip,
			"%s: open v2 piece carries lip and edge samples while closed piece stays empty" % label)
		for v in lip:
			_check(v.is_finite() and joint_verts.has(v), "%s: every lip vertex is finite and on a surviving joint face" % label)
	found_faces.sort()
	if check_exact_topology:
		var want_faces := expected_faces.duplicate()
		want_faces.sort()
		_check(found_faces == want_faces,
			"%s: exposed joint faces match %s (got %s)" % [label, str(want_faces), str(found_faces)])


func _verify_wound_preserved_on_wreck(s, wreck: Dictionary, hole: BREACH.Ent, damaged_keys: Dictionary,
		opened_joint_id: int, expect_joint_clipped: bool, label: String) -> void:
	_check(not wreck.is_empty(), "%s: wreck entry exists in fx.dstate.wrecks" % label)
	if wreck.is_empty():
		return
	var job: Dictionary = s.get_meta("cut_job", {})
	var pieces: Array = job.get("out", []) if job.get("out") is Array else []
	var job_skin_faces := _skin_faces_from_pieces(pieces)
	var job_skin_keys := _triangle_keys(job_skin_faces)
	_check(job_skin_keys == damaged_keys,
		"%s: v2 label split kept every surviving wounded skin triangle without resealing the wound" % label)
	var live_skin_faces := _live_wreck_skin_matches_pieces(wreck, pieces, label)
	_check(live_skin_faces.size() >= 3, "%s: live wreck piece MeshInstance3D nodes hold outer plating triangles" % label)
	_check(_ray_passes_open_wound(live_skin_faces, hole),
		"%s: ray through existing open wound stays unobstructed on live wreck pieces" % label)
	if expect_joint_clipped and opened_joint_id >= 0:
		var baked_tris := 0
		for face in s.hull.destruct_v2.get("joint_faces", []):
			if int(face["joint"]) == opened_joint_id:
				baked_tris += int(face["triangles"])
		var retained_tris := 0
		for pc in pieces:
			for sd in pc.get("surfs", []):
				if sd.has("joint_face") and int(sd.get("joint", -1)) == opened_joint_id:
					retained_tris += (sd["arrays"][Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
		_check(baked_tris > 0 and retained_tris < baked_tris,
			"%s: open joint strip was clipped by the wound (%d/%d tris kept)" % [label, retained_tris, baked_tris])


func _check_node_tree_finite(node: Node, label: String) -> void:
	if not is_instance_valid(node):
		return
	if node is Node3D:
		checked_nodes += 1
		var n3 := node as Node3D
		_check(n3.transform.is_finite(), "%s: %s local transform is finite" % [label, n3.name])
		_check(n3.position.is_finite() and n3.scale.is_finite(), "%s: %s position/scale finite" % [label, n3.name])
		if n3.is_inside_tree():
			_check(n3.global_transform.is_finite(), "%s: %s global transform is finite" % [label, n3.name])
	if node is RigidBody3D:
		var rb := node as RigidBody3D
		_check(rb.linear_velocity.is_finite() and rb.angular_velocity.is_finite(),
			"%s: %s rigid body velocities are finite" % [label, rb.name])
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null and not mi.has_meta("fx_picture_kind") and not mi.has_meta("pic_key"):
			checked_meshes += 1
			_check(mi.mesh.get_aabb().is_finite(), "%s: %s mesh AABB is finite" % [label, mi.name])
			for si in mi.mesh.get_surface_count():
				var arr := mi.mesh.surface_get_arrays(si)
				if arr.is_empty():
					continue
				if arr[Mesh.ARRAY_VERTEX] is PackedVector3Array:
					var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
					for v in verts:
						checked_vertices += 1
						if not v.is_finite():
							_check(false, "%s: %s surf %d contains non-finite vertex" % [label, mi.name, si])
							break
				if arr[Mesh.ARRAY_NORMAL] is PackedVector3Array:
					var norms: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
					for n in norms:
						if not n.is_finite():
							_check(false, "%s: %s surf %d contains non-finite normal" % [label, mi.name, si])
							break
	for child in node.get_children():
		_check_node_tree_finite(child, label)


func _audit_battle_wrecks_and_debris(fx, label: String) -> void:
	for w in fx.dstate.get("wrecks", []):
		var wid := String(w.get("id", "wreck"))
		for nd in w.get("nodes", []):
			_check(is_instance_valid(nd), "%s (%s): wreck piece node is valid" % [label, wid])
			if is_instance_valid(nd):
				_check_node_tree_finite(nd, "%s:%s" % [label, wid])
		for frag in w.get("frags", []):
			if is_instance_valid(frag):
				_check_node_tree_finite(frag, "%s:%s_frag" % [label, wid])
	for body in fx.dstate.get("debris", []):
		if is_instance_valid(body):
			_check_node_tree_finite(body, "%s:debris" % label)
	if is_instance_valid(fx.phys_root):
		_check_node_tree_finite(fx.phys_root, "%s:phys_root" % label)


# Pass 1: Wounded-then-killed v2 transitions (settled cross-joint wound, off-joint wound + aft cut,
# and deferred mid-tell wound rebuild) verifying open wounds survive v2 label breakup intact.
func _run_wounded_kills_pass(glb_path: String, out_dir: String, is_default_fixture: bool) -> void:
	var battle := _make_battle_world("wounded_kills", "high", false, 100)
	var world: Node3D = battle["world"]
	var fx = battle["fx"]
	var ids := ["wk_cross_joint", "wk_off_joint", "wk_deferred"]

	# 1A. Sunward Cruiser: open wound straddling forward joint 0, killed with lance cut along joint 0.
	var s_cross = _spawn_v2_ship(fx, world, glb_path, ids[0], Vector3(-36.0, 0.0, 0.0), "sunward", "Cruiser")
	# 1B. Ashfall Hullbreakers Cruiser: open wound on forward hull (segment 1), killed along aft joint 1.
	var s_off = _spawn_v2_ship(fx, world, glb_path, ids[1], Vector3(0.0, 0.0, 0.0), "hullbreakers", "Cruiser")
	# 1C. Glasswright Cruiser: wound rebuild still pending when death fires (hull drifts/rolls during tell).
	var s_def = _spawn_v2_ship(fx, world, glb_path, ids[2], Vector3(36.0, 0.0, 0.0), "glasswrights", "Cruiser")

	if s_cross == null or s_off == null or s_def == null:
		await _teardown_battle(battle, ids)
		return

	# Settle 2 warmup frames before wounding.
	for _i in 2:
		_step_fx(fx)
		await get_tree().process_frame

	# Wound 1A right across forward joint 0 (off centreline to clear fixture turrets).
	var j0: Dictionary = s_cross.hull.seams[0]
	var p_j0: Vector3 = j0["at"]
	p_j0.z += s_cross.hull.W * 0.25
	p_j0.x = DEATH._break_x(j0, p_j0.z)
	var w_cross := _wound_ship_at(fx, s_cross, p_j0, 0.09, true, "wk_cross_joint")
	s_cross.set_meta("last_hit", [w_cross["hit"]["p"], Vector3.DOWN, fx.now])

	# Wound 1B on forward plating (segment 1, well forward of aft joint 1), then aim lethal hit at aft joint 1.
	var p_fwd := Vector3(s_off.hull.L * 0.24, 0.0, s_off.hull.W * 0.24)
	var w_off := _wound_ship_at(fx, s_off, p_fwd, 0.085, true, "wk_off_joint")
	var j1: Dictionary = s_off.hull.seams[mini(1, s_off.hull.seams.size() - 1)]
	var p_j1: Vector3 = j1["at"]
	p_j1.z += s_off.hull.W * 0.25
	p_j1.x = DEATH._break_x(j1, p_j1.z)
	var hit_j1: Dictionary = s_off.hull.ray(p_j1 + Vector3.UP * 30.0, Vector3.DOWN)
	_check(not hit_j1.is_empty(), "wk_off_joint: aft joint kill probe hit plating")
	s_off.set_meta("last_hit", [hit_j1["p"] if not hit_j1.is_empty() else p_j1, Vector3.DOWN, fx.now])

	await _maybe_capture(out_dir, "01_wounded_pre_kill")

	# Execute kills sequentially on separate frames to measure clean per-kill kill_frame_ms.
	var start_usecs := {}
	var rec_cross := _timed_kill(fx, s_cross, "cut", {"weapon": "lance"})
	start_usecs[s_cross.id] = rec_cross["start_usec"]
	await get_tree().process_frame

	var rec_off := _timed_kill(fx, s_off, "cut", {"weapon": "lance"})
	start_usecs[s_off.id] = rec_off["start_usec"]
	await get_tree().process_frame

	# Submit 1C's wound rebuild immediately before killing it so the rebuild is genuinely
	# in-flight during the death tell (no prior fx.step has fired the 0.02s damage poll).
	var p_def := p_j0
	var w_def := _wound_ship_at(fx, s_def, p_def, 0.09, false, "wk_deferred")
	s_def.set_meta("last_hit", [w_def["hit"]["p"], Vector3.DOWN, fx.now])
	var def_skin_frames := {}
	var def_inv: Transform3D = s_def.root.global_transform.affine_inverse()
	for mi: MeshInstance3D in s_def.meshes:
		def_skin_frames[mi] = def_inv * mi.global_transform
	var def_destruct_pose: Transform3D = s_def.hull.destruct_node.global_transform

	var t_def := Time.get_ticks_usec()
	fx.death(s_def.id, "cut", {"weapon": "lance"})
	var def_call_ms := float(Time.get_ticks_usec() - t_def) / 1000.0
	_check(s_def.damage_pending() and not s_def.has_meta("cut_job"),
		"wk_deferred: v2 split waits for in-flight wound rebuild")
	s_def.set_meta("death_velocity", Vector3(10.0, 0.0, -3.5))
	_step_fx(fx)
	var def_frame_ms := float(Time.get_ticks_usec() - t_def) / 1000.0
	var rec_def := {
		"id": s_def.id,
		"faction": s_def.faction,
		"cause": "cut",
		"start_usec": t_def,
		"death_call_ms": def_call_ms,
		"kill_frame_ms": def_frame_ms,
	}
	start_usecs[s_def.id] = t_def
	var drifted: Transform3D = s_def.hull.destruct_node.global_transform
	_check(not drifted.origin.is_equal_approx(def_destruct_pose.origin),
		"wk_deferred: hull drifted during tell before pending wound flushed")
	_check(s_def.damage_pending(), "wk_deferred: wound rebuild still pending after first drifting frame")
	_settle_damage(fx, s_def)
	_check(not s_def._dmg_death_out.is_empty(),
		"wk_deferred: pending wound handed off cleanly to death snapshot")
	w_def["damaged"] = _skin_snapshot(s_def, true, def_skin_frames)
	_check(w_def["clean"] != w_def["damaged"],
		"wk_deferred: deferred wound rebuild modified skin triangles")

	var split_ms := await _wait_for_splits(fx, [s_cross, s_off, s_def], start_usecs)
	_check(split_ms.size() == 3, "wounded_kills: all three wounded v2 ships completed breakup (%d/3)" % split_ms.size())

	# Step 1.5s post-breakup so pieces drift/tumble and verify transforms/meshes stay finite.
	for _i in 90:
		_step_fx(fx)
		await get_tree().process_frame

	await _maybe_capture(out_dir, "02_wounded_post_breakup")

	var specs := [
		[s_cross, rec_cross, w_cross, [[2, 3], [0, 1]], ["joint_0_s1_s2", "joint_0_s2_s1"], 0, true, "[0]"],
		[s_off, rec_off, w_off, [[3], [2], [0, 1]], ["joint_0_s1_s2", "joint_0_s2_s1", "joint_1_s2_s3", "joint_1_s3_s2"], 1, false, "[0,1]"],
		[s_def, rec_def, w_def, [[2, 3], [0, 1]], ["joint_0_s1_s2", "joint_0_s2_s1"], 0, true, "[0]"],
	]
	for sp in specs:
		var s = sp[0]
		var rec: Dictionary = sp[1]
		var winfo: Dictionary = sp[2]
		var groups: Array = sp[3]
		var faces: Array = sp[4]
		var jid: int = int(sp[5])
		var clip_joint: bool = bool(sp[6])
		var combo_name: String = String(sp[7])
		var route := String(s.get_meta("death_split_route", ""))
		_check(route == "labels", "%s: broke via v2 labels (got '%s', fallback='%s')" % [
			s.id, route, String(s.get_meta("death_cut_fallback_stage", ""))])
		var job: Dictionary = s.get_meta("cut_job", {})
		var pieces: Array = job.get("out", []) if job.get("out") is Array else []
		_verify_v2_label_pieces(pieces, groups, faces, s.id, is_default_fixture)
		var wreck := _find_wreck(fx, s.id)
		_verify_wound_preserved_on_wreck(s, wreck, winfo["hole"], winfo["damaged"], jid, clip_joint, s.id)
		_record_kill_timing(rec, String(s.get_meta("death_split_route", "")), combo_name, pieces.size(), float(split_ms.get(s.id, -1.0)))

	# Verify rim-rooted split gas on the venting Hullbreakers wounded wreck.
	var corsair_wreck := _find_wreck(fx, s_off.id)
	_check(int(corsair_wreck.get("gas_vents", 0)) > 0,
		"wk_off_joint: Hullbreakers wounded v2 split queued rim-rooted split gas vents")

	_audit_battle_wrecks_and_debris(fx, "wounded_kills")
	await _teardown_battle(battle, ids)


# Pass 2: Multi-joint breakup combinations across factions (all four legal joint combinations:
# [], [0], [1], [0, 1] + Chorus v2 rupture) coexisting in ONE battle with v1 authored-seam and
# v1 plain legacy fallback hulls.
func _run_coexistence_and_combos_pass(glb_path: String, out_dir: String, is_default_fixture: bool) -> void:
	var battle := _make_battle_world("coexist_combos", "high", false, 200)
	var world: Node3D = battle["world"]
	var fx = battle["fx"]

	var s_both = _spawn_v2_ship(fx, world, glb_path, "v2_voidsworn_both", Vector3(-60.0, 0.0, -25.0), "sunward", "Cruiser")
	var s_fwd = _spawn_v2_ship(fx, world, glb_path, "v2_hegemony_fwd", Vector3(-20.0, 0.0, -25.0), "meridian", "Cruiser")
	var s_aft = _spawn_v2_ship(fx, world, glb_path, "v2_corsair_aft", Vector3(20.0, 0.0, -25.0), "hullbreakers", "Cruiser")
	var s_none = _spawn_v2_ship(fx, world, glb_path, "v2_deathless_none", Vector3(60.0, 0.0, -25.0), "eclipse", "Cruiser", [[]])
	var s_glass = _spawn_v2_ship(fx, world, glb_path, "v2_ithar_both", Vector3(-40.0, 0.0, 25.0), "glasswrights", "Cruiser")
	var s_chorus = _spawn_v2_ship(fx, world, glb_path, "v2_chorus_rupture", Vector3(0.0, 0.0, 25.0), "chorus", "Cruiser")
	var s_v1_auth = _spawn_v1_authored_ship(fx, world, "v1_authored_corsair", Vector3(40.0, 0.0, 25.0), "hullbreakers", "Cruiser", true)
	var s_v1_plain = _spawn_v1_legacy_ship(fx, world, "v1_legacy_hegemony", Vector3(80.0, 0.0, 25.0), "meridian", "Cruiser")

	var all_ships := [s_both, s_fwd, s_aft, s_none, s_glass, s_chorus, s_v1_auth, s_v1_plain]
	var all_ids := [
		"v2_voidsworn_both", "v2_hegemony_fwd", "v2_corsair_aft", "v2_deathless_none",
		"v2_ithar_both", "v2_chorus_rupture", "v1_authored_corsair", "v1_legacy_hegemony",
	]
	for s in all_ships:
		if s == null:
			await _teardown_battle(battle, all_ids)
			return

	# Verify LABELS.group on the loaded v2 payload for all 4 legal combinations on the default fixture.
	if is_default_fixture:
		var v: Dictionary = s_both.hull.destruct_v2
		_check(LABELS.group(v, []) == [[0, 1, 2, 3]], "v2 graph: [] keeps all four segments in one piece")
		_check(LABELS.group(v, [0]) == [[2, 3], [0, 1]], "v2 graph: [0] splits forward joint, keeping aft pair whole")
		_check(LABELS.group(v, [1]) == [[3], [0, 1, 2]], "v2 graph: [1] splits aft joint, keeping bow whole")
		_check(LABELS.group(v, [0, 1]) == [[3], [2], [0, 1]], "v2 graph: [0, 1] makes 3 pieces and keeps bow sliver attached")

	# Wait for the v1 authored ship's arrival precompute cut so we test precomputed v1 + on-death v2 together.
	var cut_deadline := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < cut_deadline:
		_step_fx(fx)
		await get_tree().process_frame
		if (s_v1_auth.get_meta("cut_job", {}) as Dictionary).get("built", false):
			break
	_check((s_v1_auth.get_meta("cut_job", {}) as Dictionary).get("built", false),
		"v1_authored_corsair: v1 arrival cut precomputed cleanly alongside v2 hulls")
	_check(not s_both.has_meta("cut_job") and not s_both.has_meta("cut_task"),
		"v2_voidsworn_both: v2 hull did not run speculative precompute before kill")

	# Apply wounds to v2 hulls and v1 authored hull prior to kills.
	var j0_pos: Vector3 = s_both.hull.seams[0]["at"]
	j0_pos.z += s_both.hull.W * 0.25
	j0_pos.x = DEATH._break_x(s_both.hull.seams[0], j0_pos.z)
	var j1_pos: Vector3 = s_aft.hull.seams[mini(1, s_aft.hull.seams.size() - 1)]["at"]
	j1_pos.z += s_aft.hull.W * 0.25
	j1_pos.x = DEATH._break_x(s_aft.hull.seams[mini(1, s_aft.hull.seams.size() - 1)], j1_pos.z)

	var w_both := _wound_ship_at(fx, s_both, j0_pos, 0.085, true, "v2_voidsworn_both")
	var w_fwd := _wound_ship_at(fx, s_fwd, j0_pos, 0.085, true, "v2_hegemony_fwd")
	var w_aft := _wound_ship_at(fx, s_aft, j1_pos, 0.085, true, "v2_corsair_aft")
	var w_none := _wound_ship_at(fx, s_none, Vector3(0.0, 0.0, s_none.hull.W * 0.24), 0.085, true, "v2_deathless_none")
	var w_glass := _wound_ship_at(fx, s_glass, j0_pos, 0.085, true, "v2_ithar_both")
	var w_chorus := _wound_ship_at(fx, s_chorus, j0_pos, 0.085, true, "v2_chorus_rupture")

	# Wound the v1 authored ship too so its refreshed cut coexists with v2 label splits.
	s_v1_auth.add_mark(fx, "torp", 3, Vector3(0.0, 1.5, 0.0), Vector3.UP, Vector3.DOWN)
	_settle_damage(fx, s_v1_auth)

	# Aim lethal hits to trigger each specific joint combination naturally.
	s_both.set_meta("last_hit", [w_both["hit"]["p"], Vector3.DOWN, fx.now])
	s_both.set_meta("breakup_force", "three")
	s_fwd.set_meta("last_hit", [w_fwd["hit"]["p"], Vector3.DOWN, fx.now])
	s_aft.set_meta("last_hit", [w_aft["hit"]["p"], Vector3.DOWN, fx.now])
	s_none.set_meta("last_hit", [w_none["hit"]["p"], Vector3.DOWN, fx.now])
	s_glass.set_meta("last_hit", [w_glass["hit"]["p"], Vector3.DOWN, fx.now])
	s_glass.set_meta("breakup_force", "three")
	s_chorus.set_meta("last_hit", [w_chorus["hit"]["p"], Vector3.DOWN, fx.now])

	await _maybe_capture(out_dir, "03_coexist_pre_kill")

	# Kill all 8 ships in the same battle (1 frame apart for crisp per-kill kill_frame_ms).
	var kill_plan := [
		[s_both, "big", {"weapon": "torp"}],
		[s_fwd, "cut", {"weapon": "lance"}],
		[s_aft, "cut", {"weapon": "lance"}],
		[s_none, "big", {"weapon": "torp"}],
		[s_glass, "big", {"weapon": "torp"}],
		[s_chorus, "blast", {"weapon": "tendril"}],
		[s_v1_auth, "blast", {"weapon": "autocannon"}],
		[s_v1_plain, "blast", {"weapon": "battery"}],
	]
	var recs := {}
	var start_usecs := {}
	for kp in kill_plan:
		var s = kp[0]
		var rec := _timed_kill(fx, s, String(kp[1]), kp[2] as Dictionary)
		recs[s.id] = rec
		start_usecs[s.id] = rec["start_usec"]
		await get_tree().process_frame

	var split_ms := await _wait_for_splits(fx, all_ships, start_usecs)
	_check(split_ms.size() == all_ships.size(),
		"coexist_combos: all %d ships finished breakup (%d completed)" % [all_ships.size(), split_ms.size()])

	# Step 2.0s after breakup so Jolt physics, cooling, vents and debris settle.
	for _i in 120:
		_step_fx(fx)
		await get_tree().process_frame

	await _maybe_capture(out_dir, "04_coexist_post_breakup")

	var v2_checks := [
		[s_both, w_both, [[3], [2], [0, 1]], ["joint_0_s1_s2", "joint_0_s2_s1", "joint_1_s2_s3", "joint_1_s3_s2"], 0, true, "[0,1]"],
		[s_fwd, w_fwd, [[3], [2], [0, 1]], ["joint_0_s1_s2", "joint_0_s2_s1", "joint_1_s2_s3", "joint_1_s3_s2"], 0, true, "[0,1]"],
		[s_aft, w_aft, [[3], [2], [0, 1]], ["joint_0_s1_s2", "joint_0_s2_s1", "joint_1_s2_s3", "joint_1_s3_s2"], 1, true, "[0,1]"],
		[s_none, w_none, [[0, 1, 2, 3]], [], -1, false, "[]"],
		[s_glass, w_glass, [[3], [2], [0, 1]], ["joint_0_s1_s2", "joint_0_s2_s1", "joint_1_s2_s3", "joint_1_s3_s2"], 0, true, "[0,1]"],
		[s_chorus, w_chorus, [[2, 3], [0, 1]], ["joint_0_s1_s2", "joint_0_s2_s1"], 0, true, "[0]_chorus"],
	]
	for vc in v2_checks:
		var s = vc[0]
		var winfo: Dictionary = vc[1]
		var groups: Array = vc[2]
		var faces: Array = vc[3]
		var jid: int = int(vc[4])
		var clip_j: bool = bool(vc[5])
		var combo_name: String = String(vc[6])
		var route := String(s.get_meta("death_split_route", ""))
		_check(route == "labels", "%s: v2 hull took label split route (got '%s')" % [s.id, route])
		var job: Dictionary = s.get_meta("cut_job", {})
		var pieces: Array = job.get("out", []) if job.get("out") is Array else []
		_verify_v2_label_pieces(pieces, groups, faces, s.id, is_default_fixture)
		var wreck := _find_wreck(fx, s.id)
		_verify_wound_preserved_on_wreck(s, wreck, winfo["hole"], winfo["damaged"], jid, clip_j, s.id)
		if is_default_fixture and pieces.size() >= 2:
			var has_core := pieces.any(func(pc: Dictionary) -> bool:
				return (pc.get("rooms", []) as Array).any(func(r: Dictionary) -> bool: return String(r.get("role", "")) == "core"))
			var has_mag := pieces.any(func(pc: Dictionary) -> bool:
				return (pc.get("rooms", []) as Array).any(func(r: Dictionary) -> bool: return String(r.get("role", "")) == "magazine"))
			_check(has_core and has_mag, "%s: core and magazine rooms stayed assigned to wreck pieces" % s.id)
		_record_kill_timing(recs[s.id], route, combo_name, pieces.size(), float(split_ms.get(s.id, -1.0)))

	# Verify both v1 fallback hulls took the runtime cut path without interfering with v2 splits.
	for v1_ship in [s_v1_auth, s_v1_plain]:
		var route := String(v1_ship.get_meta("death_split_route", ""))
		_check(route == "cut", "%s: v1 hull took runtime cut fallback (got '%s')" % [v1_ship.id, route])
		var v1_wreck := _find_wreck(fx, v1_ship.id)
		var v1_nodes: Array = v1_wreck.get("nodes", [])
		_check(not v1_wreck.is_empty() and v1_nodes.size() >= 2,
			"%s: v1 fallback left valid wreck pieces (%d)" % [v1_ship.id, v1_nodes.size()])
		_record_kill_timing(recs[v1_ship.id], route, "v1_cut", v1_nodes.size(), float(split_ms.get(v1_ship.id, -1.0)))

	_audit_battle_wrecks_and_debris(fx, "coexist_combos")
	await _teardown_battle(battle, all_ids)


# Pass 3: Simultaneous 3-kill overlap (2 v2 hulls + 1 v1 fallback killed on the SAME frame)
# in reduced-flashing + low-quality kinematic mode to cover overlap kill-frame timing and the
# kinematic wreck path.
func _run_overlap_pass(glb_path: String, out_dir: String, is_default_fixture: bool) -> void:
	var battle := _make_battle_world("overlap_calm", "low", true, 300)
	var world: Node3D = battle["world"]
	var fx = battle["fx"]
	var ids := ["ov_v2_a", "ov_v2_b", "ov_v1_c"]

	var sa = _spawn_v2_ship(fx, world, glb_path, ids[0], Vector3(-30.0, 0.0, 0.0), "sunward", "Cruiser")
	var sb = _spawn_v2_ship(fx, world, glb_path, ids[1], Vector3(0.0, 0.0, 0.0), "eclipse", "Destroyer")
	var sc = _spawn_v1_authored_ship(fx, world, ids[2], Vector3(30.0, 0.0, 0.0), "meridian", "Cruiser", false)
	if sa == null or sb == null or sc == null:
		await _teardown_battle(battle, ids)
		return

	var j0_pos: Vector3 = sa.hull.seams[0]["at"]
	j0_pos.z += sa.hull.W * 0.25
	j0_pos.x = DEATH._break_x(sa.hull.seams[0], j0_pos.z)
	var wa := _wound_ship_at(fx, sa, j0_pos, 0.085, true, "ov_v2_a")
	sa.set_meta("last_hit", [wa["hit"]["p"], Vector3.DOWN, fx.now])
	sa.set_meta("breakup_force", "three")

	var j1_pos: Vector3 = sb.hull.seams[mini(1, sb.hull.seams.size() - 1)]["at"]
	j1_pos.z += sb.hull.W * 0.25
	j1_pos.x = DEATH._break_x(sb.hull.seams[mini(1, sb.hull.seams.size() - 1)], j1_pos.z)
	var wb := _wound_ship_at(fx, sb, j1_pos, 0.085, true, "ov_v2_b")
	sb.set_meta("last_hit", [wb["hit"]["p"], Vector3.DOWN, fx.now])

	# Fire all three deaths on the exact same frame to measure overlap kill-frame ms.
	var t0 := Time.get_ticks_usec()
	fx.death(sa.id, "big", {"weapon": "torp"})
	fx.death(sb.id, "cut", {"weapon": "lance"})
	fx.death(sc.id, "blast", {"weapon": "autocannon"})
	var overlap_calls_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	_step_fx(fx)
	var overlap_frame_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	_check(is_finite(overlap_calls_ms) and is_finite(overlap_frame_ms) and overlap_frame_ms < SANITY_KILL_MS_MAX,
		"overlap_calm: 3-kill overlap frame timing is finite and bounded (%.2f ms)" % overlap_frame_ms)
	overlap_records.append({
		"label": "overlap3_calm_low",
		"calls_ms": snappedf(overlap_calls_ms, 0.01),
		"kill_frame_ms": snappedf(overlap_frame_ms, 0.01),
	})

	var start_usecs := {sa.id: t0, sb.id: t0, sc.id: t0}
	var split_ms := await _wait_for_splits(fx, [sa, sb, sc], start_usecs)
	_check(split_ms.size() == 3, "overlap_calm: all 3 overlapping ships finished breakup (%d/3)" % split_ms.size())

	for _i in 90:
		_step_fx(fx)
		await get_tree().process_frame

	await _maybe_capture(out_dir, "05_overlap_calm_post_breakup")

	_check(String(sa.get_meta("death_split_route", "")) == "labels", "ov_v2_a: took v2 labels in overlap")
	_check(String(sb.get_meta("death_split_route", "")) == "labels", "ov_v2_b: took v2 labels in overlap")
	_check(String(sc.get_meta("death_split_route", "")) == "cut", "ov_v1_c: took v1 cut in overlap")
	var pa: Array = (sa.get_meta("cut_job", {}) as Dictionary).get("out", [])
	var pb: Array = (sb.get_meta("cut_job", {}) as Dictionary).get("out", [])
	_verify_v2_label_pieces(pa, [[3], [2], [0, 1]], ["joint_0_s1_s2", "joint_0_s2_s1", "joint_1_s2_s3", "joint_1_s3_s2"], "ov_v2_a", is_default_fixture)
	_verify_v2_label_pieces(pb, [[3], [0, 1, 2]], ["joint_1_s2_s3", "joint_1_s3_s2"], "ov_v2_b", is_default_fixture)
	_verify_wound_preserved_on_wreck(sa, _find_wreck(fx, sa.id), wa["hole"], wa["damaged"], 0, true, "ov_v2_a")
	_verify_wound_preserved_on_wreck(sb, _find_wreck(fx, sb.id), wb["hole"], wb["damaged"], 1, true, "ov_v2_b")
	_check(fx.flash_log.is_empty(), "overlap_calm: reduce_flashing kept counted flashes at zero (%d)" % fx.flash_log.size())

	_audit_battle_wrecks_and_debris(fx, "overlap_calm")
	await _teardown_battle(battle, ids)


func run_suite(opts := {}) -> Dictionary:
	failures = 0
	failure_messages.clear()
	kill_records.clear()
	overlap_records.clear()
	peak_step_ms = 0.0
	checked_nodes = 0
	checked_meshes = 0
	checked_vertices = 0

	var glb_path := String(opts.get("v2_glb", V2_FIXTURE))
	var out_dir := String(opts.get("out_dir", ""))
	var mode := String(opts.get("mode", "all"))
	var is_default_fixture := glb_path == V2_FIXTURE

	_check(mode in ["all", "wounded", "combos", "coexist", "overlap"], "unknown or missing --mode value: %s" % mode)
	_configure_capture_environment(out_dir)

	if mode == "all" or mode == "wounded":
		await _run_wounded_kills_pass(glb_path, out_dir, is_default_fixture)
		_check(not kill_records.is_empty(), "wounded produced no kill records")
	if mode == "all" or mode == "combos" or mode == "coexist":
		var prior_kills := kill_records.size()
		await _run_coexistence_and_combos_pass(glb_path, out_dir, is_default_fixture)
		_check(kill_records.size() > prior_kills, "combos produced no kill records")
	if mode == "all" or mode == "overlap":
		await _run_overlap_pass(glb_path, out_dir, is_default_fixture)
		_check(not overlap_records.is_empty(), "overlap produced no scenario records")

	var max_kill_ms := 0.0
	var sum_kill_ms := 0.0
	var v2_kills := 0
	var v1_kills := 0
	for rec in kill_records:
		var kms := float(rec["kill_frame_ms"])
		max_kill_ms = maxf(max_kill_ms, kms)
		sum_kill_ms += kms
		if String(rec["route"]) == "labels":
			v2_kills += 1
		elif String(rec["route"]) == "cut":
			v1_kills += 1
	var avg_kill_ms := sum_kill_ms / maxf(float(kill_records.size()), 1.0)
	var overlap3_ms := float(overlap_records[0]["kill_frame_ms"]) if not overlap_records.is_empty() else 0.0

	return {
		"failures": failures,
		"failure_messages": failure_messages.duplicate(),
		"kill_count": kill_records.size(),
		"v2_kills": v2_kills,
		"v1_kills": v1_kills,
		"max_kill_frame_ms": snappedf(max_kill_ms, 0.01),
		"avg_kill_frame_ms": snappedf(avg_kill_ms, 0.01),
		"overlap3_kill_frame_ms": snappedf(overlap3_ms, 0.01),
		"peak_step_ms": snappedf(peak_step_ms, 0.01),
		"checked_nodes": checked_nodes,
		"checked_meshes": checked_meshes,
		"checked_vertices": checked_vertices,
		"kill_records": kill_records.duplicate(true),
		"overlap_records": overlap_records.duplicate(true),
	}


func print_summary(summary: Dictionary) -> void:
	print("damage_foundation_scene: kill_frame_ms=max:%.2f avg:%.2f overlap3:%.2f peak_step_ms=%.2f kills=%d v2_kills=%d v1_kills=%d" % [
		float(summary["max_kill_frame_ms"]),
		float(summary["avg_kill_frame_ms"]),
		float(summary["overlap3_kill_frame_ms"]),
		float(summary["peak_step_ms"]),
		int(summary["kill_count"]),
		int(summary["v2_kills"]),
		int(summary["v1_kills"]),
	])
	print("damage_foundation_scene: finite_audit nodes=%d meshes=%d vertices=%d failures=%d" % [
		int(summary["checked_nodes"]),
		int(summary["checked_meshes"]),
		int(summary["checked_vertices"]),
		int(summary["failures"]),
	])
