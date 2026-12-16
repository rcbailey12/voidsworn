extends SceneTree
# Issue 4051. Real pool work, synthetic geometry and a private disk directory.
const GUARD := preload("res://tools/ci/check_guard.gd")
const HD := preload("res://world/hull_debris.gd")
const LIVING := preload("res://world/world_living.gd")
const CACHE := HD.CACHE
const DEATH := HD.DEATH
const HULL := preload("res://fx/fx_hull.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const FX := preload("res://fx/fx.gd")
const VIEW := preload("res://render/ship_view.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const BOARD := preload("res://render/board.gd")
const STATIC := preload("res://render/static_caches.gd")

var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "cold_load_pass4_4051_check")
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: " + label)
	else:
		print("PASS: " + label)


func _dense_cut() -> void:
	var box := BoxMesh.new()
	box.subdivide_width = 94
	box.subdivide_depth = 94
	box.subdivide_height = 8
	var arrays := box.get_mesh_arrays()
	var surfaces := []
	for side in [-1, 1]:
		var frame := Transform3D(Basis.from_scale(Vector3(side, 1, 1)), Vector3(0, side, 0))
		surfaces.append({"arrays": arrays, "xf": frame, "mat": side + 1, "fmt": 0})
	var source := {"faction": "ithar", "surfs": surfaces, "placeholder": true}
	DEATH.cut_serial = true
	var serial := HD.cut([source])
	DEATH.cut_serial = false
	DEATH.take_cut_helper_work()
	var result := []
	var tid := WorkerThreadPool.add_task(func(): result.append_array(HD.cut([source])))
	WorkerThreadPool.wait_for_task_completion(tid)
	FX.drain_retired()
	var batches := DEATH.take_cut_helper_work()
	print("helper items ", batches)
	_check((arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size() >= 6 * DEATH.CUT_BLOCK_TRIS
		and serial.size() == 4 and serial.any(func(p): return p.edge.size() == 64)
		and var_to_bytes(serial) == var_to_bytes(result), "dense mirrored surfaces, ordered edge sites, seeds and caps")
	_check(DEATH._lanes_in_use == 0 and FX.retired_count() == 0, "all cut helpers joined")


func _legacy_vertices(raw: Dictionary) -> PackedVector3Array:
	var bytes: PackedByteArray = raw.vertex_data
	var box: AABB = raw.aabb
	var out := PackedVector3Array()
	for i in raw.vertex_count:
		if raw.compressed:
			var p := Vector3.ZERO
			for j in 3:
				p[j] = float(bytes.decode_u16(8 * i + j * 2)) * (box.size[j] / 65535.0) + box.position[j]
			out.append(p)
		else:
			out.append(Vector3(bytes.decode_float(12 * i), bytes.decode_float(12 * i + 4), bytes.decode_float(12 * i + 8)))
	return out


func _geometry() -> void:
	var ship := Node3D.new()
	root.add_child(ship)
	var parts := []
	var expected := PackedVector3Array()
	for flags in [0, Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES]:
		var box := BoxMesh.new()
		box.subdivide_width = 23
		box.size = Vector3(4.012345, 1.23456, 2.01234)
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays(), [], {}, flags)
		var raw := HULL._pack_raw_geometry_surface(RenderingServer.mesh_get_surface(mesh.get_rid(), 0))
		var legacy := _legacy_vertices(raw)
		_check(HULL._decode_raw_vertices(raw).to_byte_array() == legacy.to_byte_array(), "exact positions, flags %d" % flags)
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.position.x = 5.0 * parts.size()
		mi.set_meta("room_partition_bounds", mesh.get_aabb())
		ship.add_child(mi)
		parts.append(mi)
		for i in raw.index_count:
			expected.append(mi.transform * legacy[raw.index_data.decode_u16(i * 2)])
	for stride in [2, 4]:
		var indices := PackedInt32Array([1, 65535, 32768, 4, 0, 5, 2, 0, 19 if stride == 2 else 120000])
		var data := PackedByteArray()
		data.resize(stride * indices.size())
		for i in indices.size():
			if stride == 2: data.encode_u16(i * 2, indices[i])
			else: data.encode_u32(i * 4, indices[i])
		_check(HULL._decode_raw_indices({"index_count": indices.size(), "index_data": data}) == indices,
			"odd count and full range of %d-byte indices" % stride)
	var battle := BATTLE.new()
	var fx := FX.new()
	var work := []
	for i in 3:
		var prepared := await SHIP.begin_hull_analysis(fx, ship, "probe%d" % i, false, parts)
		work.append(prepared)
	for i in work.size():
		var geo: Dictionary = work[i].analysis._join_geometry(work[i].geometry)
		var direct := HULL.new()
		var build := await direct.begin_geometry(ship, parts, hash("probe%d" % i), false)
		_check(geo.faces.to_byte_array() == expected.to_byte_array() and geo.ranges == build.geo.ranges
			and geo.sample_sets == build.geo.sample_sets, "concurrent ship %d keeps legacy faces, ranges and seeded samples" % i)
	for i in 3:
		var prepared := await SHIP.begin_hull_analysis(fx, ship, "cancel%d" % i, false, parts)
		battle._hull_analysis.append({"analysis": prepared})
	var abandoned := battle._hull_analysis.duplicate()
	battle._retire_hull_analysis()
	VIEW.drain_build()
	_check(battle._hull_analysis.is_empty() and VIEW.retired_build_count() == 0 and BATTLE._hull_limit() <= 4
		and abandoned.all(func(row): return row.analysis.geometry.cancel.stopped()), "retire every outstanding analysis")
	battle.free()
	ship.free()
	fx.free()


func _terrain() -> void:
	var board := BOARD.new()
	var path := "res://render/test/fixtures/board_terrain_stub.tres"
	var manifest := {"rocks": {"one": {"set": "RST", "res": path}}, "ships": {}}
	board.VW = {"terrain": {"1,1": "rock"}}
	board.props_world = true
	_check(board._terrain_files_from(manifest).is_empty(), "world rocks queue no legacy requests")
	board.props_world = false
	_check(board._terrain_files_from(manifest) == [path], "legacy board still queues its rock library")
	board.VW.terrain["2,2"] = "hulk"
	board.props_world = true
	var pick := BOARD.A4P.pick_hulk(board._terrain_rng().randi())
	manifest.ships[pick] = {"res": path}
	manifest.ships["H8_23" if pick != "H8_23" else "I15_11"] = {"res": "res://render/board.gd"}
	_check(board._terrain_files_from(manifest) == [path], "single world hulk requests only the seeded scene")
	board.VW.terrain["3,3"] = "hulk"
	manifest.ships = {"I15_11": {"res": path}}
	_check(board._terrain_files_from(manifest) == [path], "hulk prefetch includes Glasswrights even outside roster")
	board.free()


func _fixture_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


# Reload a private copy so each launch fingerprints from scratch. Redirect
# both files into this test's folder without changing the running project.
func _launch_key(inputs: Dictionary, cutter: String, build: String) -> String:
	var script := GDScript.new()
	var src := FileAccess.get_file_as_string("res://fx/fx_death_cut_cache.gd")
	script.source_code = src.replace("res://build_info.json", build).replace(CACHE.CODE[0], cutter)
	if script.reload() != OK:
		return ""
	return script.call("key_for", inputs)


func _keys() -> void:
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
	_check(not after.is_empty() and before != after, "script byte edit invalidates key")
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
	padding.resize(96 * 1024 * 1024)
	entry.pieces[0].plan = {"fixture": padding}
	var bytes := CACHE.pack(key, entry)
	_check(bytes.size() > padding.size() and CACHE.write(key, bytes) and CACHE.read(key) == entry,
		"over 96 MiB round-trips with checksum and schema checks")
	CACHE.file_limit = bytes.size() + 31
	_check(CACHE.read(key).is_empty() and not CACHE.write(key, bytes), "size cap counts checksum on both paths")
	CACHE.file_limit = CACHE.MAX_BYTES
	DirAccess.remove_absolute(CACHE.path_for(key))


func _board_debris() -> void:
	var fx := FX.new()
	var ship := VIEW.new()
	ship.process_mode = Node.PROCESS_MODE_DISABLED
	ship.hull_source = "ships"
	ship.fx_clock = fx
	root.add_child(ship)
	ship.hull = Node3D.new()
	ship.add_child(ship.hull)
	var part := MeshInstance3D.new()
	var mesh := ArrayMesh.new()
	var box := BoxMesh.new()
	box.subdivide_width = 12
	box.size = Vector3(4.0123, 1, 2)
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, StandardMaterial3D.new())
	part.mesh = mesh
	ship.hull.add_child(part)
	ship.meshes.append(part)
	var living := LIVING.new()
	living.W = {"_terr_pts": {"debris": [Vector3.ZERO]}, "notes": []}
	living.process_mode = Node.PROCESS_MODE_DISABLED
	root.add_child(living)
	var started := await living.begin_ship_debris(ship, fx, func(): return true)
	var task: int = living._chunk_jobs[ship.fac].tid
	await living.begin_ship_debris(ship, fx, func(): return true)
	_check(started and living.debris_pending() and living._chunk_jobs[ship.fac].tid == task,
		"first faction source starts early and is queued once")
	var source: Dictionary = HD.gather([ship])[0]
	var reader := SHIP.surface_reader(fx, ship)
	var cached: Array = reader.call(mesh, 0)
	_check(fx.hull_arrays.size() == 1 and is_same(source.surfs[0].arrays, cached)
		and is_same(cached, living._chunk_jobs[ship.fac].source.surfs[0].arrays), "early and final gather share the FX readback")
	var calls := [0]
	var counted := func(am: ArrayMesh, si: int) -> Array:
		calls[0] += 1
		return reader.call(am, si)
	for mixed in [false, true]:
		if mixed: part.set_meta("room_partition_bounds", mesh.get_aabb())
		_check(HULL.faces_of(ship, [part], null, {}, counted) == HULL.faces_of(ship, [part]),
			"cached shield face order matches native, mixed %s" % mixed)
	_check(calls[0] == 2 and cached == mesh.surface_get_arrays(0), "faces reuse the same immutable surface arrays")
	living.use_ship_debris([ship])
	while living.debris_pending():
		await process_frame
	FX.drain_retired()
	var files := CACHE.entries()
	_check(files.size() == 1 and living.has_node("HullDebris") and FX.retired_count() == 0
		and DirAccess.get_files_at(CACHE.directory).size() == 1, "install and flush leave one atomic file and no workers")
	if files.size() == 1:
		var entry := CACHE.read(files[0].get_file().get_basename())
		_check(not entry.is_empty() and CACHE.pure(entry), "background pack keeps plain slots only")
		if not entry.is_empty():
			_large_entry(entry)
	var stage := LIVING._stage_for_debris(living)
	# Headless skips real Forward+ draws. Seed the record a completed draw would publish.
	stage._warmed["fixture:0:0"] = true
	living.free()
	var next := LIVING.new()
	next.process_mode = Node.PROCESS_MODE_DISABLED
	root.add_child(next)
	var second := LIVING._stage_for_debris(next)
	_check(second == stage and second._warmed.has("fixture:0:0"), "second world reuses the completed warm record")
	LIVING.clear_static()
	_check(LIVING._stage_for_debris(next).seen_count() == 0, "clear_static drops the warmed keys")
	next.W = {"_terr_pts": {"debris": [Vector3.ZERO]}, "notes": []}
	await next.begin_ship_debris(ship, fx, func(): return true)
	next.free()
	FX.drain_retired()
	_check(FX.retired_count() == 0, "early leave cancels the cut and joins helpers")
	ship.free()
	fx.free()


func _run() -> void:
	var scratch := OS.get_temp_dir().path_join("debris4051_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_absolute(scratch) != OK:
		quit(1)
		return
	CACHE.directory = scratch
	for flag in ["VS_DEATH_CUT_DISK", "VS_LOSSLESS_PERF2", "VS_1767_OLD"]:
		OS.unset_environment(flag)
	_terrain()
	_keys()
	_dense_cut()
	await _geometry()
	await _board_debris()
	STATIC.clear_all()
	for path in CACHE.entries():
		DirAccess.remove_absolute(path)
	DirAccess.remove_absolute(scratch)
	CACHE.directory = CACHE.DIRECTORY
	await process_frame
	print("cold_load_pass4_4051_check: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)
