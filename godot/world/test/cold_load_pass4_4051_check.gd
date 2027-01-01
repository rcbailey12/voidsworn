extends SceneTree
# Issue 4051 (Cold-Load Pass 4): verifies all four lossless pure-code cuts:
# 1. Parallel unplanned board-debris cutting parity, early per-faction start, async disk cache writes,
#    commit-independent cache keys and lifted 96 MiB cap.
# 2. Fast native bulk decode and parallel multi-part hull geometry parity, plus bounded concurrent hull analyses.
# 3. Legacy terrain rock skip when props_world is true, fallback parity when false, and A4P.HULKS prefetch alignment.
# 4. Shared GPU surface readback cache parity (fx_ship / fx_hull / hull_debris) and persistent warm debris keys.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const HULL := preload("res://fx/fx_hull.gd")
const DEATH := preload("res://fx/fx_death.gd")
const CACHE := preload("res://fx/fx_death_cut_cache.gd")
const HD := preload("res://world/hull_debris.gd")
const LIVING := preload("res://world/world_living.gd")
const BOARD := preload("res://render/board.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const BV := preload("res://world/blocker_visuals.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const VIEW := preload("res://render/ship_view.gd")

var failures := 0


class WorkerErrors extends Logger:
	var lock := Mutex.new()
	var errors: Array[String] = []

	func _log_error(function: String, _file: String, _line: int, code: String, rationale: String, _editor_notify: bool,
			error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type != ERROR_TYPE_WARNING:
			lock.lock()
			errors.append("%s: %s (%s)" % [function, rationale, code])
			lock.unlock()


class PublishProbe extends DEATH.CutWork:
	var writes_at_publish := -1

	func publish_base(value: Array, meshes: Array[ArrayMesh]) -> void:
		writes_at_publish = CACHE.count("writes")
		# The packed header records the version in effect on each side of publication.
		CACHE.version += "_published"
		super(value, meshes)


class SourceProbe extends DEATH.CutAbort:
	var tasks := {}

	func cancelled() -> bool:
		var task := WorkerThreadPool.get_caller_task_id()
		if task >= 0:
			_lock.lock()
			tasks[task] = true
			_lock.unlock()
		return super()


class FakeShip extends Node3D:
	var fac := ""
	var code := ""
	var hull_source := "test_hull"
	var meshes: Array = []


class TerrainProbe extends BOARD:
	var picks := []

	func _make_hulk(code: String, faction := "") -> Node3D:
		picks.append([code, faction])
		var hull := MeshInstance3D.new()
		hull.mesh = BoxMesh.new()
		return hull


class FakeWorld extends Node3D:
	var _terr_pts := {"debris": [Vector3.ZERO]}
	var notes: Array = []
	var quality := "high"
	var setting := {"seed": 4051}


func _init() -> void:
	GUARD.arm(self, "cold_load_pass4_4051_check")
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + label)
	if not ok:
		failures += 1
		printerr("FAIL: " + label)


func _make_box_mesh(size: Vector3, sub_w: int, sub_h: int, sub_d: int, compress := false) -> ArrayMesh:
	var box := BoxMesh.new()
	box.size = size
	box.subdivide_width = sub_w
	box.subdivide_height = sub_h
	box.subdivide_depth = sub_d
	var arrays := box.get_mesh_arrays()
	var mesh := ArrayMesh.new()
	var flags := Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES if compress else 0
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.45, 0.5, 0.55)
	mesh.surface_set_material(0, mat)
	return mesh


func _make_dense_multi_surface_mesh() -> ArrayMesh:
	# Surface 0 has 6 * 55 * 55 * 2 = 36,300 tris (> 2 * DEATH.CUT_BLOCK_TRIS = 32,768) to exercise
	# parallel 16k-tri block classification; surfaces 1..3 exercise parallel per-surface dispatch.
	var mesh := ArrayMesh.new()
	var specs := [
		[Vector3(16.0, 4.0, 5.0), 54, 54, 54, false],
		[Vector3(8.0, 2.5, 3.0), 6, 4, 4, false],
		[Vector3(6.0, 3.0, 2.0), 5, 4, 4, true],
		[Vector3(10.0, 1.5, 4.0), 6, 3, 4, false],
	]
	for si in specs.size():
		var sp: Array = specs[si]
		var box := BoxMesh.new()
		box.size = sp[0]
		box.subdivide_width = int(sp[1])
		box.subdivide_height = int(sp[2])
		box.subdivide_depth = int(sp[3])
		var arrays := box.get_mesh_arrays()
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var shift := Vector3(float(si) * 1.3 - 2.0, float(si % 2) * 0.6 - 0.3, float(si) * 0.25 - 0.4)
		for vi in verts.size():
			verts[vi] = verts[vi] + shift
		arrays[Mesh.ARRAY_VERTEX] = verts
		var flags := Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES if bool(sp[4]) else 0
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, flags)
		var mat := StandardMaterial3D.new()
		mat.resource_name = "surf_%d" % si
		mesh.surface_set_material(si, mat)
	return mesh


func _pieces_equal(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		var pa: Dictionary = a[i]
		var pb: Dictionary = b[i]
		if int(pa.get("n", -1)) != int(pb.get("n", -2)):
			return false
		if str(pa.get("faction", "")) != str(pb.get("faction", "")):
			return false
		if (pa.get("pts", PackedVector3Array()) as PackedVector3Array) != (pb.get("pts", PackedVector3Array()) as PackedVector3Array):
			return false
		var ea: PackedVector3Array = pa.get("edge", PackedVector3Array())
		var eb: PackedVector3Array = pb.get("edge", PackedVector3Array())
		if ea != eb:
			return false
		var sa: Array = pa.get("surfs", [])
		var sb: Array = pb.get("surfs", [])
		if sa.size() != sb.size():
			return false
		for j in sa.size():
			var fa: Dictionary = sa[j]
			var fb: Dictionary = sb[j]
			var aa: Array = fa.get("arrays", [])
			var ab: Array = fb.get("arrays", [])
			if aa.size() != ab.size():
				return false
			for slot in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2, Mesh.ARRAY_TANGENT, Mesh.ARRAY_COLOR, Mesh.ARRAY_INDEX]:
				if slot < aa.size() and aa[slot] != ab[slot]:
					return false
		var ca = pa.get("cap")
		var cb = pb.get("cap")
		if (ca == null) != (cb == null):
			return false
		if ca is Array and cb is Array:
			for slot in [Mesh.ARRAY_VERTEX, Mesh.ARRAY_NORMAL, Mesh.ARRAY_TEX_UV]:
				if slot < (ca as Array).size() and (ca as Array)[slot] != (cb as Array)[slot]:
					return false
	return true


func _make_fake_ship(parent: Node3D, fac: String, code: String, mesh: ArrayMesh) -> FakeShip:
	var ship := FakeShip.new()
	ship.fac = fac
	ship.code = code
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	ship.add_child(mi)
	ship.meshes = [mi]
	parent.add_child(ship)
	return ship


func _make_living_with_slots(parent: Node3D, world: FakeWorld, slot_count := 3) -> LIVING:
	var liv := LIVING.new()
	liv.W = world
	parent.add_child(liv)
	var mmi := MultiMeshInstance3D.new()
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = _make_box_mesh(Vector3(1.0, 1.0, 1.0), 1, 1, 1, false)
	mm.instance_count = slot_count
	for i in slot_count:
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY, Vector3(float(i) * 4.0, -2.0, 0.0)))
		mm.set_instance_custom_data(i, Color(0.1, 0.0, 0.0, 0.25))
	mmi.multimesh = mm
	liv.add_child(mmi)
	for i in slot_count:
		liv._wreck_slots.append({
			"mmi": mmi,
			"index": i,
			"xf": Transform3D(Basis.IDENTITY, Vector3(float(i) * 4.0, -2.0, 0.0)),
			"scale": 1.4,
			"axis": Vector3.UP,
			"rate": 0.05,
			"orbiting": false,
		})
	return liv


func _installed_mesh_sigs(liv: LIVING) -> Array:
	var out := []
	var holder := liv.get_node_or_null("HullDebris")
	if holder == null:
		return out
	for pivot in holder.get_children():
		for child in pivot.get_children():
			if child is MeshInstance3D and (child as MeshInstance3D).mesh != null:
				var m := (child as MeshInstance3D).mesh as ArrayMesh
				var surf_sigs := []
				for si in m.get_surface_count():
					var arr := m.surface_get_arrays(si)
					surf_sigs.append([arr[Mesh.ARRAY_VERTEX], arr[Mesh.ARRAY_NORMAL], arr[Mesh.ARRAY_INDEX]])
				out.append(surf_sigs)
	return out


func _fixture_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


# Reload a private copy so each launch fingerprints from scratch. Redirect
# both files into this test's folder without changing the running project.
func _launch_key(inputs: Dictionary, cutter: String, build: String) -> String:
	var script := GDScript.new()
	var src := FileAccess.get_file_as_string("res://fx/fx_death_cut_cache.gd")
	script.source_code = src.replace("res://build_info.json", build).replace("res://world/hull_debris.gd", cutter)
	if script.reload() != OK:
		return ""
	return script.call("key_for", inputs)


func _keys() -> void:
	_check(CACHE.CODE.has("res://world/hull_debris.gd"), "1C: fingerprint includes the board debris cutter")
	var inputs := {"mesh": PackedVector3Array([Vector3.ONE]), "seed": 71}
	var path := CACHE.directory.path_join("cutter.gd").replace("\\", "/")
	var build := CACHE.directory.path_join("build_info.json").replace("\\", "/")
	_fixture_text(path, "first")
	_fixture_text(build, JSON.stringify({"commit": "abc", "source_diff_sha256": "one"}))
	var before := _launch_key(inputs, path, build)
	_fixture_text(build, JSON.stringify({"commit": "def", "source_diff_sha256": "two"}))
	_check(not before.is_empty() and before == _launch_key(inputs, path, build), "export commit change preserves the cut")
	_fixture_text(path, "other")
	var after := _launch_key(inputs, path, build)
	_check(not after.is_empty() and before != after, "board debris script byte edit invalidates key")
	DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(build)
	_check(_launch_key(inputs, path, build).is_empty(), "missing cutter disables reuse")
	var key := CACHE.key_for(inputs)
	inputs.mesh[0].x += 0.01
	_check(key != CACHE.key_for(inputs), "mesh edit invalidates key")
	inputs.mesh[0] = Vector3.ONE
	inputs.seed += 1
	_check(key != CACHE.key_for(inputs), "cut parameter invalidates key")


func _large_entry(entry: Dictionary) -> void:
	var key := CACHE.key_for({"large": true})
	var padding := PackedByteArray()
	padding.resize(192 * 1024 * 1024)
	entry = entry.duplicate(true)
	entry.pieces[0].plan = {"fixture": padding}
	var bytes := CACHE.pack(key, entry)
	_check(not bytes.is_empty() and bytes.size() < padding.size() and CACHE.write(key, bytes) and CACHE.read(key) == entry,
		"over 192 MiB round-trips compressed with checksum and schema checks")
	OS.set_environment("VS_COLD_LOAD4", "0")
	_check(CACHE.file_limit == CACHE.MAX_BYTES and CACHE.BASE_MAX_BYTES == CACHE.MAX_BYTES
		and CACHE.read(key) == entry and CACHE.write(key, bytes),
		"1C: legacy 96 MiB ceiling retired; baseline keeps %d MiB cap" % (CACHE.MAX_BYTES >> 20))
	OS.set_environment("VS_COLD_LOAD4", "1")
	_check(CACHE.file_limit == CACHE.MAX_BYTES, "1C: Pass 4 keeps the %d MiB cap" % (CACHE.MAX_BYTES >> 20))
	CACHE.file_limit = 96 * 1024 * 1024
	_check(CACHE.read(key).is_empty() and not CACHE.write(key, bytes),
		"explicit per-entry cap rejects the 192 MiB uncompressed entry on both paths")
	CACHE.file_limit = bytes.size() + 31
	_check(CACHE.read(key).is_empty() and not CACHE.write(key, bytes), "size cap counts checksum on both paths")
	CACHE.file_limit = CACHE.MAX_BYTES
	DirAccess.remove_absolute(CACHE.path_for(key))


func _worker_flush(payload: Dictionary) -> void:
	var key := CACHE.key_for({"worker": 1})
	var other := CACHE.key_for({"worker": 2})
	var result := []
	var task := WorkerThreadPool.add_task(func() -> void:
		CACHE.write_async(key, payload)
		CACHE.write_async(other, payload)
		var own := CACHE.read(key)
		CACHE.flush_writes()
		CACHE.reap_writes()
		result.append(own == payload and CACHE.read(other) == payload and CACHE.pending_writes() == 0)
	, true, "nested cache flush")
	WorkerThreadPool.wait_for_task_completion(task)
	_check(result == [true] and CACHE._async_task < 0 and not CACHE._async_reap_ids.is_empty(),
		"1C: worker flush finishes both keys and leaves writer IDs for main")
	CACHE.flush_writes()
	_check(CACHE._async_reap_ids.is_empty(), "1C: main joins every deferred writer")
	OS.set_environment("VS_COLD_LOAD4", "0")
	var sync := CACHE.write_async(key, payload)
	_check(sync and CACHE._async_task < 0 and CACHE._async_reap_ids.is_empty() and CACHE.read(key) == payload,
		"1C: baseline cache write is synchronous")
	OS.set_environment("VS_COLD_LOAD4", "1")


func _publish_order(surfs: Array) -> void:
	for mode in ["0", "1"]:
		OS.set_environment("VS_COLD_LOAD4", mode)
		CACHE.reset_counts()
		var work := PublishProbe.new()
		work.cover_cut = true
		work.disk_ok = true
		work.skip_lods()
		work.inputs = {"surfs": surfs, "sites": false, "plan": {},
			"seeds": PackedVector3Array([Vector3.LEFT, Vector3.RIGHT * (1.0 + float(mode))])}
		var version := CACHE.version
		var key := DEATH._disk_key(work)
		var task := WorkerThreadPool.add_task(DEATH._run_cut.bind(work, DEATH.CutAbort.new(), true), true)
		WorkerThreadPool.wait_for_task_completion(task)
		CACHE._async_lock.lock()
		var background := CACHE._async_task >= 0 or not CACHE._async_reap_ids.is_empty()
		CACHE._async_lock.unlock()
		FX.drain_retired()
		CACHE.version = version if mode == "0" else version + "_published"
		var packed_in_order := not CACHE.read(key).is_empty()
		CACHE.version = version
		_check(packed_in_order and work.writes_at_publish == 0 and CACHE.count("writes") == 1 and background == (mode == "1"),
			"1C: " + ("pack, publish, synchronous write" if mode == "0" else "publish, background pack and write"))


func _test_item1_parallel_debris_and_cache() -> void:
	# 1A: Parallel unplanned DEATH._cut on dense multi-surface mesh matches cut_serial bit-for-bit
	var dense := _make_dense_multi_surface_mesh()
	var cut_surfs := []
	for si in dense.get_surface_count():
		cut_surfs.append({
			"arrays": dense.surface_get_arrays(si),
			"xf": Transform3D.IDENTITY,
			"mat": dense.surface_get_material(si),
			"fmt": dense.surface_get_format(si),
		})
	var seeds := PackedVector3Array([
		Vector3(-6.0, 0.0, 0.0),
		Vector3(-2.0, 0.0, 0.0),
		Vector3(2.0, 0.0, 0.0),
		Vector3(6.0, 0.0, 0.0),
	])
	# Include a mirrored, non-indexed surface in the same cut.
	var loose := []
	loose.resize(Mesh.ARRAY_MAX)
	loose[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-1, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0)])
	cut_surfs.append({"arrays": loose, "xf": Transform3D(Basis.from_scale(Vector3(-1, 1, 1)), Vector3.UP), "mat": 4, "fmt": 0})
	var job := {"surfs": cut_surfs, "seeds": seeds}
	var prev_serial := DEATH.cut_serial
	var serial_res := []
	DEATH.cut_serial = true
	var t_ser := WorkerThreadPool.add_task(func():
		serial_res.append(DEATH._cut(job, null, false))
	, true, "test serial unplanned cut")
	WorkerThreadPool.wait_for_task_completion(t_ser)
	FX.reap_retired()
	DEATH.take_cut_helper_work()
	var par_res := []
	DEATH.cut_serial = false
	var t_par := WorkerThreadPool.add_task(func():
		par_res.append(DEATH._cut(job, null, false))
	, true, "test parallel unplanned cut")
	WorkerThreadPool.wait_for_task_completion(t_par)
	FX.drain_retired()
	var helper_work := DEATH.take_cut_helper_work()
	DEATH.cut_serial = prev_serial
	_check(serial_res.size() == 1 and par_res.size() == 1 and not (serial_res[0] as Array).is_empty(), "1A: unplanned dense multi-surface cut produced pieces")
	_check(_pieces_equal(serial_res[0], par_res[0]), "1A: parallel unplanned cut matches cut_serial bit-for-bit (including edge order and caps)")
	# Small CI pools may reserve all their remaining workers for the main cut and low-priority work.
	if DEATH.cut_lanes(2) == 2:
		_check(int(helper_work.get("death cut surfaces", 0)) > 0 and int(helper_work.get("death cut triangles", 0)) > 0, "1A: unplanned cut ran both parallel surface and 16k-tri helper batches (%s)" % [helper_work])
	_check(DEATH._lanes_in_use == 0, "1A: zero cut lanes leaked after parallel unplanned cut (helper_work=%s)" % [helper_work])

	# 1B: HD.cut parallel parity + early per-faction board-debris start + teardown
	var source := {"faction": "glasswrights", "surfs": cut_surfs, "placeholder": true}
	var cuts := []
	for mode in ["0", "1"]:
		OS.set_environment("VS_COLD_LOAD4", mode)
		var task := WorkerThreadPool.add_task(func() -> void: cuts.append(HD.cut([source])), true)
		WorkerThreadPool.wait_for_task_completion(task)
		FX.drain_retired()
	_check(cuts.size() == 2 and cuts[0].size() == 4 and cuts[0].any(func(pc): return pc.edge.size() == 64)
		and var_to_bytes(cuts[0]) == var_to_bytes(cuts[1]), "1A: A/B exact dense debris, mirrored winding and first 64 edge sites")
	var root_node := Node3D.new()
	root.add_child(root_node)
	var ship_a := _make_fake_ship(root_node, "sunward", "V_TEST_4051", _make_box_mesh(Vector3(14.0, 3.0, 4.5), 6, 4, 4, true))
	var ship_b := _make_fake_ship(root_node, "meridian", "H_TEST_4051", _make_box_mesh(Vector3(12.0, 2.6, 4.0), 5, 4, 4, false))

	var prev_cache_dir := CACHE.directory
	var prev_file_lim := CACHE.file_limit
	var prev_cache_lim := CACHE.cache_limit
	var test_cache_dir := OS.get_temp_dir().path_join("debris4051_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_absolute(test_cache_dir) != OK:
		_check(false, "private disk cache directory")
		root_node.free()
		return
	CACHE.directory = test_cache_dir
	CACHE.file_limit = CACHE.MAX_BYTES
	CACHE.cache_limit = CACHE.MAX_CACHE_BYTES
	CACHE.flush_writes()
	CACHE.reset_counts()
	HD.clear_static()

	var ships_pair := [ship_a, ship_b]
	var srcs := HD.gather(ships_pair)
	# Force real cuts in all three runs, even when the previous run produced the same keys.
	var prev_off := CACHE.off
	CACHE.off = true
	DEATH.cut_serial = true
	var chunks_ser := HD.cut(srcs)
	DEATH.cut_serial = false
	HD.clear_static()
	OS.set_environment("VS_COLD_LOAD4", "0")
	var chunks_base := HD.cut(srcs)
	FX.drain_retired()
	HD.clear_static()
	OS.set_environment("VS_COLD_LOAD4", "1")
	var chunks_par := []
	var t_hd := WorkerThreadPool.add_task(func():
		chunks_par.append(HD.cut(srcs))
	, true, "test hd cut")
	WorkerThreadPool.wait_for_task_completion(t_hd)
	DEATH.cut_serial = prev_serial
	FX.drain_retired()
	CACHE.off = prev_off
	_check(not chunks_ser.is_empty() and chunks_par.size() == 1 and _pieces_equal(chunks_ser, chunks_base)
		and _pieces_equal(chunks_base, chunks_par[0]), "1A: serial, baseline and Pass 4 debris match bit-for-bit in source order")
	# Session hits need no cutting or sealing, so only source dispatch can produce task IDs.
	OS.set_environment("VS_COLD_LOAD4", "0")
	var probe := SourceProbe.new()
	var hits := HD.cut(srcs, probe)
	_check(probe.tasks.size() == srcs.size() and _pieces_equal(hits, chunks_base),
		"1A: baseline main thread joins one task per source and keeps source order")
	for mode in ["0", "1"]:
		OS.set_environment("VS_COLD_LOAD4", mode)
		var task := WorkerThreadPool.add_task(HD.cut.bind(srcs), true)
		WorkerThreadPool.wait_for_task_completion(task)
		var expected := DEATH.cut_lanes(1) if mode == "1" else 0
		_check(FX.retired_count() == expected, "1A: VS_COLD_LOAD4=%s worker submits %d extra source helpers" % [mode, expected])
		FX.drain_retired()

	# Early per-faction start produces identical installed debris meshes and order as batch use_ship_debris
	var fake_world := FakeWorld.new()
	root_node.add_child(fake_world)
	HD.clear_static()
	OS.set_environment("VS_COLD_LOAD4", "0")
	var liv_batch := _make_living_with_slots(root_node, fake_world, 4)
	liv_batch.use_ship_debris(ships_pair)
	while liv_batch.debris_pending():
		await process_frame
	var sigs_batch := _installed_mesh_sigs(liv_batch)
	OS.set_environment("VS_COLD_LOAD4", "1")

	HD.clear_static()
	var liv_early := _make_living_with_slots(root_node, fake_world, 4)
	var q1 := liv_early.queue_ship_debris_faction(ship_a)
	var q2 := liv_early.queue_ship_debris_faction(ship_b)
	var q_dup := liv_early.queue_ship_debris_faction(ship_a)
	liv_early.use_ship_debris(ships_pair)
	while liv_early.debris_pending():
		await process_frame
	var sigs_early := _installed_mesh_sigs(liv_early)
	_check(q1 and q2 and not q_dup, "1B: queue_ship_debris_faction queues once per faction and deduplicates repeats")
	_check(not sigs_batch.is_empty() and sigs_batch == sigs_early, "1B: early per-faction debris start matches batch order and geometry bit-for-bit")

	# Early teardown while faction jobs are in flight leaves zero leaks
	HD.clear_static()
	var liv_abort := _make_living_with_slots(root_node, fake_world, 2)
	liv_abort.queue_ship_debris_faction(ship_a)
	liv_abort.queue_ship_debris_faction(ship_b)
	root_node.remove_child(liv_abort)
	liv_abort.free()
	FX.drain_retired()
	_check(DEATH._lanes_in_use == 0, "1B: aborting early faction debris jobs on exit leaks zero cut lanes")

	# 1C: Async disk writer + atomic temp/rename + dedup + commit-free cache key + lifted 96 MiB cap
	var cache_src := FileAccess.get_file_as_string("res://fx/fx_death_cut_cache.gd")
	_check(not cache_src.contains("BUILD_INFO") and not cache_src.contains("source_diff_sha256"), "1C: cache code_print drops git/export commit dependency")
	var cp1 := CACHE.code_print()
	_check(cp1.length() == 64 and cp1 == CACHE.code_print(), "1C: cache code_print returns deterministic 64-hex script-content digest")
	_check(CACHE.MAX_BYTES >= 256 * 1024 * 1024 and CACHE.MAX_CACHE_BYTES >= 1024 * 1024 * 1024, "1C: cache entry cap lifted safely above 96 MiB (%d MiB)" % (CACHE.MAX_BYTES / (1024 * 1024)))

	var test_key := CACHE.key_for({"route": HD.ROUTE, "probe": "4051_async_disk_test"})
	var clean_piece: Dictionary = (chunks_ser[0] as Dictionary).duplicate(true)
	clean_piece.erase("cap_mat")
	for si in (clean_piece["surfs"] as Array).size():
		(clean_piece["surfs"][si] as Dictionary)["mat"] = 0
	var payload := {
		"route": HD.ROUTE,
		"mat_count": 1,
		"pieces": [clean_piece],
		"proxy_surfaces_cut": 0,
		"cut_usec": 0,
		"hulls_usec": 0,
	}
	CACHE.write_async(test_key, payload)
	CACHE.write_async(test_key, payload)   # duplicate enqueue while in flight
	CACHE.flush_writes()
	_check(CACHE.pending_writes() == 0, "1C: flush_writes drains all pending background writes")
	var abs_dir := ProjectSettings.globalize_path(test_cache_dir)
	var leftover_tmp := 0
	var d := DirAccess.open(abs_dir)
	if d != null:
		d.list_dir_begin()
		var fname := d.get_next()
		while fname != "":
			if fname.ends_with(".tmp"):
				leftover_tmp += 1
			fname = d.get_next()
		d.list_dir_end()
	_check(leftover_tmp == 0, "1C: atomic write leaves zero .tmp files behind")
	var read_back := CACHE.read(test_key)
	_check(not read_back.is_empty() and CACHE.pack(test_key, read_back) == CACHE.pack(test_key, payload), "1C: async disk write reads back byte-identical payload")

	_worker_flush(payload)
	_publish_order(srcs[0].surfs)
	_keys()
	_large_entry(payload)

	# Clean up scratch cache directory and restore defaults
	if d != null:
		d.list_dir_begin()
		var fn2 := d.get_next()
		while fn2 != "":
			if not d.current_is_dir():
				DirAccess.remove_absolute(abs_dir.path_join(fn2))
			fn2 = d.get_next()
		d.list_dir_end()
		DirAccess.remove_absolute(abs_dir)
	CACHE.directory = prev_cache_dir
	CACHE.file_limit = prev_file_lim
	CACHE.cache_limit = prev_cache_lim
	CACHE.flush_writes()
	HD.clear_static()
	root_node.queue_free()
	await process_frame


func _arrived(signal_count: Semaphore, count: int) -> bool:
	var deadline := Time.get_ticks_msec() + 10000
	while count > 0 and Time.get_ticks_msec() < deadline:
		if signal_count.try_wait():
			count -= 1
		else:
			OS.delay_msec(1)
	return count == 0


# Park every pool thread. Each parent must finish both batches before any
# thread may take a queued helper. Release the gates on timeout as well.
func _saturated_batches() -> void:
	var box := BoxMesh.new()
	var arrays := box.get_mesh_arrays()
	var surf := [0, arrays[Mesh.ARRAY_VERTEX], arrays[Mesh.ARRAY_INDEX], false, false]
	var xf := Transform3D(Basis.IDENTITY, Vector3.RIGHT)
	var input := {"parts": [[0, Transform3D.IDENTITY, [surf], false], [1, xf, [surf], false]],
		"need_fixed_bvh": false, "need_core": true, "code": "pool4051", "stb_z": 1.0, "sample_seed": 4051,
		"box": box.get_aabb().merge(xf * box.get_aabb()),
		"turrets": [{"xf": Transform3D(Basis.IDENTITY, Vector3.UP * 3.0), "lo": -60.0, "hi": 60.0,
			"name": "probe", "id": "test", "blocked": []}],
		"muzzles": [{"tur": 0, "lp": Vector3.RIGHT, "lf": Vector3.RIGHT, "ex": {}}]}
	var sources := []
	for faction in ["glasswrights", "chorus"]:
		sources.append({"faction": faction, "placeholder": true,
			"surfs": [{"arrays": arrays, "xf": xf, "mat": 0, "fmt": 0}]})
	FX.drain_retired()
	FX._watch_retired()
	DEATH.take_cut_helper_work()
	var sink := WorkerErrors.new()
	OS.add_logger(sink)
	var pool := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
	if pool <= 0:
		pool = OS.get_processor_count()
	var parents := mini(2, pool)
	var ready := Semaphore.new()
	var start := Semaphore.new()
	var done := Semaphore.new()
	var release := Semaphore.new()
	var results: Array[Dictionary] = []
	var tasks: Array[int] = []
	for i in pool:
		var parent := i < parents
		var sample := input.duplicate(true) if parent else {}
		var out := {}
		if parent:
			results.append(out)
		tasks.append(WorkerThreadPool.add_task(func() -> void:
			ready.post()
			if parent:
				start.wait()
				out["geo"] = HULL._build_geometry(sample, null, DEATH.run_load_batch)
				out["chunks"] = HD.cut(sources)
				done.post()
			release.wait()
		, true, "4051 pool saturation"))
	var parked := _arrived(ready, pool)
	for i in parents:
		start.post()
	var finished := _arrived(done, parents)
	var queued := FX.retired_count()
	for i in pool:
		release.post()
	var joined := true
	for task in tasks:
		var err := WorkerThreadPool.wait_for_task_completion(task)
		joined = joined and err == OK
	FX.drain_retired()
	OS.remove_logger(sink)
	_check(parked and finished and joined and sink.errors.is_empty(),
		"2B: both batches finished with no free threads (parents=%d, errors=%s)" % [parents, sink.errors])
	_check((DEATH.cut_lanes(1) == 0 or queued > 0) and DEATH.take_cut_helper_work().is_empty()
		and DEATH._lanes_in_use == 0 and FX.retired_count() == 0, "2B: main reaped late helpers without running any batch item twice")
	var geo := HULL._build_geometry(input)
	var chunks := HD.cut(sources)
	for i in results.size():
		var out := results[i]
		_check(not chunks.is_empty() and _pieces_equal(chunks, out.get("chunks", []))
			and out.has("geo") and out.geo.faces == geo.faces and out.geo.turrets == geo.turrets
			and out.geo.sample_sets == geo.sample_sets, "2B: parent %d matches serial hull, first rigid turret and both debris sources" % i)


# A mixed hull bypasses Mesh.get_faces snapping so a single ULP in the compressed decode is observable.
func _test_hull_waves(ship: Node3D, parts: Array, cap: int) -> void:
	var fx := FX.new()
	var old := []
	OS.set_environment("VS_COLD_LOAD4", "0")
	_check(BATTLE._max_hull_analyses() == 1, "2B: A/B switch restores a single hull in flight")
	for i in cap:
		var prepared := await SHIP.begin_hull_analysis(fx, ship, "probe%d" % i, false, parts)
		old.append(prepared.analysis._join_geometry(prepared.geometry))
	_check(fx.hull_arrays.is_empty(), "2B: baseline reads original raw surfaces")
	OS.set_environment("VS_COLD_LOAD4", "1")
	var exact := true
	var max_error := 0.0
	for wave in 10:
		var jobs := []
		for i in cap:
			var prepared := await SHIP.begin_hull_analysis(fx, ship, "probe%d" % i, false, parts)
			jobs.append(prepared)
		for i in cap:
			var work: Dictionary = jobs[i]
			var geo: Dictionary = work.analysis._join_geometry(work.geometry)
			var expected: Dictionary = old[i]
			exact = exact and work.geometry.tid >= 0 and geo.faces.to_byte_array() == expected.faces.to_byte_array() \
				and geo.ranges == expected.ranges and geo.sample_sets == expected.sample_sets \
				and geo.nozzles == expected.nozzles and geo.get("fallback_core") == expected.get("fallback_core")
			for j in mini(geo.faces.size(), expected.faces.size()):
				max_error = maxf(max_error, geo.faces[j].distance_to(expected.faces[j]))
	_check(exact and max_error == 0.0, "2B: 10 waves x %d nested hull workers, A/B exact faces, ranges and samples (max=%.6f)" % [cap, max_error])
	_check(DEATH.cut_lanes(1) == 0 or FX.retired_count() > 0, "2B: live hull analysis submits part helpers when lanes exist")
	FX.drain_retired()
	var read_ok := fx.hull_arrays.size() == 2
	for mi: MeshInstance3D in parts:
		var mesh := mi.mesh as ArrayMesh
		var compressed := (mesh.surface_get_format(0) & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES) != 0
		read_ok = read_ok and fx.hull_arrays.has([mesh.get_instance_id(), 0]) != compressed
	_check(read_ok, "2B: shared geometry reads only uncompressed surfaces, compressed vertices use raw worker decode")

	var battle := BATTLE.new()
	for i in cap:
		var prepared := await SHIP.begin_hull_analysis(fx, ship, "cancel%d" % i, false, parts)
		battle._hull_analyses.append({"analysis": prepared})
	var abandoned := battle._hull_analyses.duplicate()
	battle._retire_hull_analysis()
	FX.drain_retired()
	_check(battle._hull_analyses.is_empty() and FX.retired_count() == 0 and VIEW.retired_build_count() == 0
		and abandoned.all(func(row): return row.analysis.geometry.cancel.stopped()), "2B: retire every outstanding analysis")
	battle.free()
	fx.free()


func _test_item2_native_decode_and_concurrent_hull() -> void:
	# 2A: Native bulk vertex/index/LOD decode matches surface_get_arrays bit-for-bit
	var m_comp := _make_box_mesh(Vector3(12.3, 4.7, 6.1), 4, 3, 2, true)
	var arr_c := m_comp.surface_get_arrays(0)
	var raw_c: Dictionary = RenderingServer.mesh_get_surface(m_comp.get_rid(), 0)
	var pack_c := HULL._pack_raw_geometry_surface(raw_c)
	var dec_v_c := HULL._decode_raw_vertices(pack_c)
	var dec_i_c := HULL._decode_raw_indices(pack_c)
	var ref_u16 := PackedVector3Array()
	var vb_c: PackedByteArray = pack_c["vertex_data"]
	var vcnt_c: int = pack_c["vertex_count"]
	var aabb_c: AABB = pack_c["aabb"]
	ref_u16.resize(vcnt_c)
	for vi in vcnt_c:
		var o := vi * 8
		ref_u16[vi] = Vector3(
			float(vb_c.decode_u16(o)) * (aabb_c.size.x / 65535.0) + aabb_c.position.x,
			float(vb_c.decode_u16(o + 2)) * (aabb_c.size.y / 65535.0) + aabb_c.position.y,
			float(vb_c.decode_u16(o + 4)) * (aabb_c.size.z / 65535.0) + aabb_c.position.z
		)
	_check(dec_v_c.to_byte_array() == ref_u16.to_byte_array(), "2A: compressed positions are byte-exact against the original double arithmetic")
	_check(dec_i_c == arr_c[Mesh.ARRAY_INDEX], "2A: bulk u16 index decode matches surface_get_arrays bit-for-bit")

	# Odd-length u16 index buffer (9 indices = 3 tris) + u16 LOD
	var extremes := PackedInt32Array([1, 65535, 32768, 4, 0, 5, 2, 0, 19])
	var packed16 := PackedByteArray()
	packed16.resize(extremes.size() * 2)
	for i in extremes.size():
		packed16.encode_u16(i * 2, extremes[i])
	_check(HULL._decode_raw_indices({"index_count": extremes.size(), "index_data": packed16}) == extremes,
		"2A: odd u16 index buffer preserves the full unsigned range in both word halves")
	var odd_arr := []
	odd_arr.resize(Mesh.ARRAY_MAX)
	odd_arr[Mesh.ARRAY_VERTEX] = PackedVector3Array([
		Vector3(-2, -1, -1), Vector3(2, -1, -1), Vector3(0, 2, -1),
		Vector3(0, 0, 2), Vector3(2, 2, 2),
	])
	odd_arr[Mesh.ARRAY_NORMAL] = PackedVector3Array([
		Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP,
	])
	odd_arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 1, 3, 2, 2, 3, 4])
	var m_odd := ArrayMesh.new()
	m_odd.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, odd_arr, [], {1.5: PackedInt32Array([0, 1, 2])}, Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
	var raw_o: Dictionary = RenderingServer.mesh_get_surface(m_odd.get_rid(), 0)
	var pack_o := HULL._pack_raw_geometry_surface(raw_o)
	var dec_i_o := HULL._decode_raw_indices(pack_o)
	var dec_l_o := HULL._decode_surface_lods(raw_o)
	var lods_o: Dictionary = dec_l_o.get("lods", {})
	_check(dec_i_o == odd_arr[Mesh.ARRAY_INDEX], "2A: bulk odd-count u16 index decode handles trailing index cleanly")
	_check(bool(dec_l_o.get("ok", false)) and lods_o.size() == 1 and (lods_o.values()[0] as PackedInt32Array) == PackedInt32Array([0, 1, 2]), "2A: bulk u16 LOD index decode matches")

	# Uncompressed float32 vertices + >65535 u32 indices + u32 LOD
	var big_v := PackedVector3Array()
	big_v.resize(65600)
	for i in big_v.size():
		big_v[i] = Vector3(float(i % 257) * 0.1, float((i / 257) % 16) * 0.2, float(i / 4112) * 0.3)
	var big_i := PackedInt32Array([0, 1, 2, 65534, 65535, 65536, 65597, 65598, 65599])
	var big_arr := []
	big_arr.resize(Mesh.ARRAY_MAX)
	big_arr[Mesh.ARRAY_VERTEX] = big_v
	big_arr[Mesh.ARRAY_INDEX] = big_i
	var m_big := ArrayMesh.new()
	m_big.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, big_arr, [], {2.0: PackedInt32Array([65536, 65598, 65599])}, 0)
	var raw_b: Dictionary = RenderingServer.mesh_get_surface(m_big.get_rid(), 0)
	var pack_b := HULL._pack_raw_geometry_surface(raw_b)
	var dec_v_b := HULL._decode_raw_vertices(pack_b)
	var dec_i_b := HULL._decode_raw_indices(pack_b)
	var dec_l_b := HULL._decode_surface_lods(raw_b)
	var lods_b: Dictionary = dec_l_b.get("lods", {})
	_check(dec_v_b == big_v, "2A: bulk uncompressed float32 vertex decode matches bit-for-bit")
	_check(dec_i_b == big_i, "2A: bulk u32 index decode (>65535 verts) matches bit-for-bit")
	_check(bool(dec_l_b.get("ok", false)) and lods_b.size() == 1 and (lods_b.values()[0] as PackedInt32Array) == PackedInt32Array([65536, 65598, 65599]), "2A: bulk u32 LOD decode matches")

	# 2B: Multi-part parallel worker _build_geometry matches serial analyse() bit-for-bit
	var ship_root := Node3D.new()
	root.add_child(ship_root)
	var parts: Array = []
	for p in 4:
		var mi := MeshInstance3D.new()
		mi.name = "part_%d" % p
		mi.mesh = _make_box_mesh(Vector3(6.0 + p * 1.5, 2.0 + p * 0.3, 3.0 + p * 0.4), 5, 4, 4, p % 2 == 0)
		mi.transform = Transform3D(Basis.from_euler(Vector3(0.05 * p, 0.1 * p, -0.04 * p)), Vector3((p - 1.5) * 4.0, (p % 2) * 0.5, 0.0))
		ship_root.add_child(mi)
		parts.append(mi)

	HULL.clear_static()
	_check(not HULL.analysis_primed and BATTLE._max_hull_analyses() == 1, "2B: first geometry and sample run is serialized")
	var h_ser := HULL.new()
	h_ser.code = "PASS4_PARITY_SER"
	h_ser.analyse(ship_root, parts, 4051)

	HULL.clear_static()
	var h_par := HULL.new()
	h_par.code = "PASS4_PARITY_PAR"
	var geom: Dictionary = await h_par.begin_geometry(ship_root, parts, 4051, true)
	while int(geom.get("tid", -1)) >= 0 and not WorkerThreadPool.is_task_completed(int(geom["tid"])):
		await process_frame
	h_par.analyse(ship_root, parts, 4051, geom)

	_check(h_par.tri_count == h_ser.tri_count and h_par.tm.get_faces() == h_ser.tm.get_faces(), "2B: parallel multi-part faces match serial bit-for-bit")
	_check(h_par.bvh_ranges.size() == h_ser.bvh_ranges.size(), "2B: parallel multi-part BVH ranges count matches serial")
	var ranges_ok := h_par.bvh_ranges.size() == h_ser.bvh_ranges.size()
	for ri in mini(h_par.bvh_ranges.size(), h_ser.bvh_ranges.size()):
		var ra: Dictionary = h_par.bvh_ranges[ri]
		var rb: Dictionary = h_ser.bvh_ranges[ri]
		if int(ra["start"]) != int(rb["start"]) or int(ra["count"]) != int(rb["count"]) or int(ra["surface"]) != int(rb["surface"]):
			ranges_ok = false
			break
	_check(ranges_ok, "2B: parallel multi-part BVH range offsets match serial exactly")
	_check(h_par.sp == h_ser.sp and h_par.sn == h_ser.sn and h_par.ssec == h_ser.ssec, "2B: parallel multi-part surface samples match serial bit-for-bit")
	_check(h_par.box.is_equal_approx(h_ser.box) and h_par.bow.is_equal_approx(h_ser.bow), "2B: parallel multi-part bounds and bow match serial")

	# Bounded concurrent hull analysis cap in battle.gd
	var cap: int = BATTLE._max_hull_analyses()
	_check(cap >= 2 and cap <= 4, "2B: battle._max_hull_analyses() is bounded in 2..4 (got %d)" % cap)
	_saturated_batches()

	parts[0].mesh = _make_box_mesh(Vector3(4.012345, 1.23456, 2.01234), 23, 1, 1, true)
	for mi: MeshInstance3D in parts:
		mi.set_meta("room_partition_bounds", mi.mesh.get_aabb())
	await _test_hull_waves(ship_root, parts, cap)
	FX.drain_retired()
	HULL.clear_static()
	ship_root.queue_free()
	await process_frame


func _test_item3_terrain_rocks_and_hulk_prefetch() -> void:
	var mock_man := {
		"rocks": {
			"R1": {"set": "RST", "res": "res://mock/rock_1.res"},
			"R2": {"set": "RST", "res": "res://mock/rock_2.res"},
			"R3": {"set": "ICE", "res": "res://mock/rock_ice.res"},
		},
		"ships": {
			"H8_23": {"res": "res://mock/H8_23.scn"},
			"V15_37": {"res": "res://mock/V15_37.scn"},
			"C14s_23": {"res": "res://mock/C14s_23.scn"},
			"D20_23": {"res": "res://mock/D20_23.scn"},
			"B20_11": {"res": "res://mock/B20_11.scn"},
			"B21_11": {"res": "res://mock/B21_11.scn"},
			"I11_37": {"res": "res://mock/I11_37.scn"},
			"I15_11": {"res": "res://mock/I15_11.scn"},
			"O1_37": {"res": "res://mock/O1_37.scn"},
		},
	}
	# Feed actual terrain placement a small stand-in so the test is independent of installed ship assets.
	var draws := []
	var requests := []
	for mode in ["0", "1"]:
		OS.set_environment("VS_COLD_LOAD4", mode)
		var probe := TerrainProbe.new()
		root.add_child(probe)
		probe.props_world = true
		probe.props = Node3D.new()
		probe.add_child(probe.props)
		probe.WI = {"seed": 4051}
		probe.VW = {"terrain": {"0,0": "rock", "1,0": "hulk", "2,0": "debris", "3,0": "hulk", "4,0": "hulk"},
			"map": {"holes": []}, "units": [{"id": "i1", "fac": "glasswrights"}]}
		requests.append(probe._terrain_files_from(mock_man, {"3,0": true}, {}, false))
		probe._terrain(false, {"3,0": true})
		var poses := []
		for child in probe.props.get_children():
			poses.append([child.transform, child.get_meta("wreck_faction", "")])
		draws.append([probe.picks, poses])
		probe.free()
	_check(draws[0][0].size() == 2 and draws[0] == draws[1], "3: A/B exact hulk choices, wreck poses and skipped cells")
	_check(requests[0].has("res://mock/rock_1.res") and not requests[1].has("res://mock/rock_1.res"),
		"3: A/B switch restores legacy rock requests")
	var predicted := []
	for pick in draws[1][0]:
		var scene := "res://mock/%s.scn" % pick[0]
		if not predicted.has(scene):
			predicted.append(scene)
	_check(requests[1] == predicted, "3: prefetch follows the actual ordered hulk picks after intervening debris rolls")
	var b := BOARD.new()
	root.add_child(b)
	b.WI = {"seed": 4051, "biome": {"rock": "stone"}}
	var terrain := {"0,0": "rock", "1,0": "rock"}
	for i in 14:
		terrain["%d,2" % i] = "hulk"
	b.VW = {
		"terrain": terrain,
		"units": [
			{"id": "c1", "fac": "chorus"},
			{"id": "i1", "fac": "glasswrights"},
		],
		"map": {"holes": []},
	}

	b.props_world = true
	var files_world: Array = b._terrain_files_from(mock_man, {}, {}, false)
	var has_rock_world := false
	var has_new_fac_hulk := false
	for p in files_world:
		if str(p).contains("rock_"):
			has_rock_world = true
		if str(p).contains("B20_11") or str(p).contains("B21_11") or str(p).contains("I11_37") or str(p).contains("I15_11"):
			has_new_fac_hulk = true
	_check(not has_rock_world, "3: props_world=true skips all legacy rock library files")
	_check(has_new_fac_hulk, "3: props_world=true prefetches Chorus/Glasswright A4P.HULKS (fixes legacy 4-hulk mismatch)")

	b.VW = {
		"terrain": {"0,0": "rock", "2,2": "hulk"},
		"units": [{"id": "c1", "fac": "chorus"}],
		"map": {"holes": []},
	}
	var rng_expect := RandomNumberGenerator.new()
	rng_expect.seed = 4051
	var expect_code := A4P.pick_hulk(rng_expect.randi(), ["chorus"], "")
	var files_one: Array = b._terrain_files_from(mock_man, {}, {}, false)
	_check(files_one == ["res://mock/%s.scn" % expect_code], "3: props_world=true 1-hulk board prefetches only the exact picked hulk (%s)" % expect_code)

	var hole_cells := [[3, 3], [4, 3]]
	b.VW = {
		"terrain": {"3,3": "hulk", "4,3": "hulk"},
		"units": [{"id": "i1", "fac": "glasswrights"}],
		"map": {"holes": [{"kind": "hulk", "cells": hole_cells}]},
	}
	var hole_code := BV.hole_hulk_code(hole_cells, b.hex_world, b.WI, ["glasswrights"])
	var files_hole: Array = b._terrain_files_from(mock_man, {}, {}, false)
	_check(files_hole == ["res://mock/%s.scn" % hole_code], "3: hulk-hole-only board skips open-hulk prefetch and fetches exact hole hulk (%s)" % hole_code)

	b.VW = {
		"terrain": {},
		"units": [{"id": "i1", "fac": "glasswrights"}],
		"map": {"holes": []},
	}
	var sw := {"i1": [Vector2i(1, 1)]}
	var sw_rng := RandomNumberGenerator.new()
	sw_rng.seed = hash("wreck|i1|1,1")
	var sw_code := A4P.pick_hulk(sw_rng.randi(), ["glasswrights"], "glasswrights")
	var files_sw: Array = b._terrain_files_from(mock_man, {"1,1": true}, sw, false)
	_check(files_sw == ["res://mock/%s.scn" % sw_code], "3: saved_wrecks prefetches exact faction wreck hulk (%s)" % sw_code)

	b.props_world = false
	b.VW = {
		"terrain": {"0,0": "rock", "2,2": "hulk"},
		"units": [{"id": "c1", "fac": "chorus"}],
		"map": {"holes": []},
	}
	var files_legacy: Array = b._terrain_files_from(mock_man, {}, {}, false)
	_check(files_legacy.has("res://mock/rock_1.res") and files_legacy.has("res://mock/rock_2.res") and not files_legacy.has("res://mock/rock_ice.res"), "3: props_world=false preserves exact legacy rock set fallback")
	_check(files_legacy.has("res://mock/B20_11.scn") and files_legacy.has("res://mock/I15_11.scn") and files_legacy.has("res://mock/H8_23.scn"), "3: props_world=false covers all six factions in A4P.HULKS")

	b.props_world = true
	b.props = Node3D.new()
	b.add_child(b.props)
	b.VW = {"terrain": {"0,0": "rock"}, "units": [], "map": {"holes": []}}
	b._terrain(false, {})
	_check(b.rock_meshes.is_empty(), "3: _terrain() with props_world=true skips _rock_lib()")

	var r1 := RandomNumberGenerator.new()
	var r2 := RandomNumberGenerator.new()
	r1.seed = 98765
	r2.seed = 98765
	var b1 := BOARD._roll_hulk_turn(r1)
	var b2 := Basis.from_euler(Vector3(r2.randf_range(-0.5, 0.5), r2.randf() * TAU, r2.randf_range(-0.6, 0.6)))
	_check(b1.is_equal_approx(b2) and r1.state == r2.state, "3: _roll_hulk_turn preserves exact RNG draws and basis")
	var ph1 := 0.0
	var ph2 := 0.0
	var bit_ok := true
	for i in 2:
		var roll := BOARD._roll_wreck_bit(r1, i, 1.25, 1.8, true, ph1)
		ph1 = float(roll["phase"])
		var p2 := r2.randi()
		var s2 := r2.randf_range(1.25, 1.8)
		ph2 += r2.randf() * TAU if i == 0 else PI + r2.randf_range(-0.55, 0.55)
		var rad2 := BOARD.HT.hulk_fit_radius() - s2 - r2.randf_range(0.0, 0.45)
		var off2 := Vector3(cos(ph2) * rad2, r2.randf_range(-1.6, 0.4), sin(ph2) * rad2)
		var eul2 := Vector3(r2.randf() * TAU, r2.randf() * TAU, r2.randf() * TAU)
		if int(roll["pick"]) != p2 or not is_equal_approx(float(roll["s"]), s2) or not (roll["off"] as Vector3).is_equal_approx(off2) or not (roll["euler"] as Vector3).is_equal_approx(eul2):
			bit_ok = false
	_check(bit_ok and r1.state == r2.state, "3: _roll_wreck_bit preserves exact RNG draws and placement")

	b.queue_free()
	await process_frame


func _test_item4_shared_readback_and_warm_debris() -> void:
	# 4A: Single GPU surface readback via fx_ship shared cache + exact faces_of parity
	var holder := Node3D.new()
	root.add_child(holder)
	var fx := FX.new()
	holder.add_child(fx)
	fx.setup({"quality": "high", "seed": 4051})
	fx.stage_hull_stock = true

	var mesh_comp := _make_box_mesh(Vector3(9.37, 2.83, 4.19), 3, 2, 2, true)
	var mesh_plain := _make_box_mesh(Vector3(7.13, 1.91, 3.47), 2, 2, 2, false)
	var reads := {"count": 0}
	var reader2 := func(m: Mesh, si: int) -> Array:
		var k := [m.get_instance_id(), si]
		if not fx.hull_arrays.has(k):
			reads["count"] = int(reads["count"]) + 1
		return SHIP.read_surface_arrays(fx, holder, m, si, true)
	var reader3 := func(ship: Node3D, m: Mesh, si: int) -> Array:
		var k := [m.get_instance_id(), si]
		if not fx.hull_arrays.has(k):
			reads["count"] = int(reads["count"]) + 1
		return SHIP.read_surface_arrays(fx, ship, m, si, true)

	var fake_ship := _make_fake_ship(holder, "sunward", "V_READ_4051", mesh_comp)
	var a_ship: Array = reader2.call(mesh_comp, 0)
	var v_before := (a_ship[Mesh.ARRAY_VERTEX] as PackedVector3Array).duplicate()
	var faces_cached := HULL.faces_of(fake_ship, fake_ship.meshes, null, {}, reader2)
	var faces_direct := HULL.faces_of(fake_ship, fake_ship.meshes)
	var mi_comp: MeshInstance3D = fake_ship.meshes[0]
	mi_comp.set_meta("room_partition_bounds", mesh_comp.get_aabb())
	var faces_inside_cached := HULL.faces_of(fake_ship, fake_ship.meshes, null, {}, reader2)
	var faces_inside_direct := HULL.faces_of(fake_ship, fake_ship.meshes)
	mi_comp.remove_meta("room_partition_bounds")
	var hd_srcs := HD.gather([fake_ship], reader3)
	_check(int(reads["count"]) == 1, "4A: fx_ship + fx_hull.faces_of + hull_debris.gather share 1 surface readback (got %d)" % int(reads["count"]))
	_check(faces_cached == faces_direct, "4A: cached faces_of(has_inside=false) matches Mesh.get_faces() bit-for-bit on compressed mesh")
	_check(faces_inside_cached == faces_inside_direct, "4A: cached faces_of(has_inside=true) matches direct faces_of bit-for-bit")
	_check((a_ship[Mesh.ARRAY_VERTEX] as PackedVector3Array) == v_before, "4A: faces_of snapping never mutates shared cached vertex arrays")
	_check(not hd_srcs.is_empty(), "4A: hull_debris.gather succeeded through shared array_reader")

	var fake_plain := _make_fake_ship(holder, "meridian", "H_READ_4051", mesh_plain)
	var faces_plain_cached := HULL.faces_of(fake_plain, fake_plain.meshes, null, {}, reader2)
	var faces_plain_direct := HULL.faces_of(fake_plain, fake_plain.meshes)
	_check(faces_plain_cached == faces_plain_direct, "4A: cached faces_of matches Mesh.get_faces() bit-for-bit on uncompressed mesh")

	# 4B: Persistent STAGE_IN warmed debris keys across battles + skip empty yields + render-state key + clear_static()
	LIVING.clear_static()
	var env_node := WorldEnvironment.new()
	var env := Environment.new()
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.glow_enabled = true
	env_node.environment = env
	holder.add_child(env_node)
	var cam := Camera3D.new()
	holder.add_child(cam)
	cam.make_current()

	var fake_world := FakeWorld.new()
	holder.add_child(fake_world)
	holder.add_to_group("battle_loading")
	var chunk_ship := _make_fake_ship(holder, "sunward", "V_WARM_4051", _make_box_mesh(Vector3(10.0, 2.5, 3.5), 4, 3, 3, false))
	var warm_chunks := HD.cut(HD.gather([chunk_ship]))
	_check(not warm_chunks.is_empty(), "4B: prepared debris chunks for persistent warm check")

	var liv1 := _make_living_with_slots(holder, fake_world, 3)
	liv1._chunk_task = WorkerThreadPool.add_task(func(): pass, true, "noop warm 1")
	liv1._chunk_job = {"chunks": warm_chunks}
	liv1._install_chunks()
	while liv1.debris_pending():
		await process_frame
	var sig1 := LIVING._debris_render_sig(liv1)
	var sample_meshes: Array = []
	var built_count: int = 0
	for ch in warm_chunks:
		var sm: ArrayMesh = HD.build_mesh(ch)
		sample_meshes.append(sm)
		if sm.get_surface_count() > 0:
			built_count += 1
	var key_info := LIVING.STAGE_IN.warm_keys_for(sample_meshes, true)
	var warm_keys: Array = key_info["keys"]
	_check(int(key_info["unsupported"]) == 0 and not warm_keys.is_empty(), "4B: StageIn.warm_keys_for computes supported debris keys (%d keys)" % warm_keys.size())
	var expect_cold_paces: int = mini(3, built_count)
	_check(expect_cold_paces > 0 and not liv1._last_debris_chunks_warmed and liv1._last_debris_pacing_yields == expect_cold_paces and liv1._last_debris_install_yields >= expect_cold_paces,
		"4B: cold battle 1 paces each unseen debris join once (pacing=%d, total=%d, expected=%d)" % [liv1._last_debris_pacing_yields, liv1._last_debris_install_yields, expect_cold_paces])
	# Record warmed keys into battle 1's persistent bucket (as StageIn.warm_meshes does on Forward+ GPU)
	var bucket1 := LIVING._debris_warm_bucket(liv1)
	for wk in warm_keys:
		bucket1[wk] = true
	_check(LIVING._debris_warmed.has(sig1) and not (LIVING._debris_warmed[sig1] as Dictionary).is_empty(), "4B: battle 1 records warmed debris keys under render-state signature")

	# Battle 2 with same debris material/shader signature: already warmed, zero redundant pacing yields!
	var liv2 := _make_living_with_slots(holder, fake_world, 3)
	OS.set_environment("VS_COLD_LOAD4", "0")
	var baseline := _make_living_with_slots(holder, fake_world, 3)
	baseline._chunk_task = WorkerThreadPool.add_task(func(): pass, true, "noop baseline")
	baseline._chunk_job = {"chunks": warm_chunks}
	await baseline._install_chunks()
	_check(not baseline._last_debris_chunks_warmed and baseline._last_debris_pacing_yields == built_count + 3 and baseline._last_debris_install_yields >= baseline._last_debris_pacing_yields,
		"4B: baseline keeps per-mesh and per-slot yields despite persisted keys (pacing=%d, total=%d)" % [baseline._last_debris_pacing_yields, baseline._last_debris_install_yields])
	OS.set_environment("VS_COLD_LOAD4", "1")
	var bucket2 := LIVING._debris_warm_bucket(liv2)
	_check(LIVING._all_debris_warmed(sample_meshes, bucket2), "4B: battle 2 recognizes already-warmed debris keys across battles")
	liv2._chunk_task = WorkerThreadPool.add_task(func(): pass, true, "noop warm 2")
	liv2._chunk_job = {"chunks": warm_chunks}
	liv2._install_chunks()
	while liv2.debris_pending():
		await process_frame
	var sigs_warm1: Array = _installed_mesh_sigs(liv1)
	var sigs_warm2: Array = _installed_mesh_sigs(liv2)
	_check(liv2._last_debris_chunks_warmed and liv2._last_debris_pacing_yields == 0 and sigs_warm2.size() == 3 and sigs_warm2 == sigs_warm1,
		"4B: battle 2 uses persisted warm keys with zero redundant pacing yields (warmed=%s, pacing=%d, total=%d, installed=%d)" % [
			liv2._last_debris_chunks_warmed, liv2._last_debris_pacing_yields, liv2._last_debris_install_yields, sigs_warm2.size()])

	# Changing render state changes signature so stale keys are not reused
	env.glow_enabled = false
	var sig2 := LIVING._debris_render_sig(liv2)
	var bucket_changed := LIVING._debris_warm_bucket(liv2)
	_check(sig2 != sig1 and not LIVING._all_debris_warmed(sample_meshes, bucket_changed), "4B: render-state change invalidates warmed debris bucket")

	# clear_static() drops all persisted keys cleanly
	LIVING.clear_static()
	_check(LIVING._debris_warmed.is_empty(), "4B: LIVING.clear_static() clears persisted warm debris records")

	holder.remove_from_group("battle_loading")
	fx.clear_static()
	holder.queue_free()
	await process_frame


func _run() -> void:
	for flag in ["VS_DEATH_CUT_DISK", "VS_LOSSLESS_PERF2", "VS_1767_OLD"]:
		OS.unset_environment(flag)
	OS.set_environment("VS_COLD_LOAD4", "1")
	await _test_item1_parallel_debris_and_cache()
	await _test_item2_native_decode_and_concurrent_hull()
	await _test_item3_terrain_rocks_and_hulk_prefetch()
	await _test_item4_shared_readback_and_warm_debris()
	FX.drain_retired()
	FX.clear_static()
	LIVING.clear_static()
	HD.clear_static()
	HULL.clear_static()
	DEATH.clear_static()
	print("cold_load_pass4_4051_check: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures > 0 else 0)
