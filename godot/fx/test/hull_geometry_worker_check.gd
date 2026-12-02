extends SceneTree
# Issue 2466: a sliced load can leave mid-readback, and moving the sample pass
# off the main thread must not change attachment points or their RNG stream.
const GUARD := preload("res://tools/ci/check_guard.gd")
const HULL := preload("res://fx/fx_hull.gd")

class Fixture extends Node3D:
	var code := "worker_fixture"
	var hull_res := "worker_fixture"


func _init() -> void:
	GUARD.arm(self, "hull_geometry_worker_check")
	_run.call_deferred()


func _run() -> void:
	var ship := Fixture.new()
	var part := MeshInstance3D.new()
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	part.mesh = mesh
	part.set_meta("room_partition_bounds", mesh.get_aabb())
	part.position = Vector3(1, 2, 3)
	ship.add_child(part)
	root.add_child(ship)
	var checks := [0]
	var cancel := func() -> bool:
		checks[0] += 1
		await process_frame
		return checks[0] < 2
	var aborted := HULL.new()
	var cancelled: Dictionary = await aborted.begin_geometry(ship, [part], 1, true, cancel)
	var ok: bool = checks[0] == 2 and cancelled.is_empty()
	var sliced := func() -> bool:
		checks[0] += 1
		await process_frame
		return true
	var shared_bvh: TriangleMesh
	for seed_value in [1, 2, 1]:   # full geometry, then new-seed samples, then a complete cache hit
		var direct := HULL.new()
		direct.analyse(ship, [part], seed_value)
		var worker := HULL.new()
		worker.cache_geometry = true
		var build: Dictionary = await worker.begin_geometry(ship, [part], seed_value, true, sliced)
		var tid: int = build["tid"]
		if shared_bvh == null:
			ok = ok and build.has("result") and tid >= 0
		elif seed_value == 2:
			ok = ok and build.has("samples") and tid >= 0
		else:
			ok = ok and not build.has("samples") and tid < 0
		while tid >= 0 and not WorkerThreadPool.is_task_completed(tid):
			await process_frame
		var sample_set: Dictionary
		if build.has("samples"):
			sample_set = build["samples"][0]
		elif build.has("result"):
			sample_set = build["result"][0]["sample_sets"][seed_value]
		else:
			sample_set = build["geo"]["sample_sets"][seed_value]
		worker.analyse(ship, [part], seed_value, build)
		if shared_bvh == null:
			shared_bvh = worker.tm
		ok = ok and worker.tm == shared_bvh and worker.tri_count == 24 and worker.tri_count == direct.tri_count
		ok = ok and worker.sp == direct.sp and worker.sn == direct.sn and worker.ssec == direct.ssec
		ok = ok and worker.mounts == direct.mounts and worker.bow == direct.bow
		var fresh_contact := RandomNumberGenerator.new()
		fresh_contact.seed = seed_value
		ok = ok and worker._rng.state == sample_set["aim_state"] and worker._rng.state == direct._rng.state
		ok = ok and worker._contact_rng.state == fresh_contact.state
	ok = ok and checks[0] == 4   # only the cancelled attempt and the geometry miss checkpoint the surfaces
	ship.free()

	# Issue 2466: raw mesh_get_surface byte decode on the worker matches surface_get_arrays
	# for compressed u16, uncompressed u16, non-indexed, and >65535-vertex u32 surfaces.
	var t_decode0 := Time.get_ticks_usec()
	for cfg in [
		[0, true, 16],
		[Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES, true, 16],
		[Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES, false, 18],
		[Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES, true, 70000],
	]:
		var flags: int = cfg[0]
		var indexed: bool = cfg[1]
		var n: int = cfg[2]
		var verts := PackedVector3Array()
		var norms := PackedVector3Array()
		var tangs := PackedFloat32Array()
		var uvs := PackedVector2Array()
		verts.resize(n)
		norms.resize(n)
		tangs.resize(n * 4)
		uvs.resize(n)
		for i in n:
			verts[i] = Vector3(float(i % 97) * 0.13 - 5.0, float((i / 97) % 83) * 0.17 - 3.0, float(i / 8000) * 0.21 - 1.0)
			norms[i] = Vector3.UP
			tangs[i * 4] = 1.0
			tangs[i * 4 + 3] = 1.0
			uvs[i] = Vector2(0.25, 0.75)
		var arr := []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = verts
		arr[Mesh.ARRAY_NORMAL] = norms
		arr[Mesh.ARRAY_TANGENT] = tangs
		arr[Mesh.ARRAY_TEX_UV] = uvs
		if indexed:
			arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, n - 1])
		var am := ArrayMesh.new()
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, flags)
		var raw := RenderingServer.mesh_get_surface(am.get_rid(), 0)
		var packed := HULL._pack_raw_geometry_surface(raw)
		if packed.is_empty():
			ok = false
			continue
		var ref_arr := am.surface_get_arrays(0)
		var ref_v: PackedVector3Array = ref_arr[Mesh.ARRAY_VERTEX]
		var ref_i: PackedInt32Array = ref_arr[Mesh.ARRAY_INDEX] if ref_arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		var dec_v := HULL._decode_raw_vertices(packed)
		var dec_i := HULL._decode_raw_indices(packed)
		ok = ok and not packed.is_empty() and dec_v.size() == ref_v.size() and dec_i == ref_i
		for j in [0, 1, 2, n / 2, n - 1]:
			if j < dec_v.size():
				ok = ok and dec_v[j].distance_to(ref_v[j]) < 1e-4

	# Muse FIX 1 (issue 2655 run 5): unsupported format/attribute flags are rejected and
	# _read_geometry_surface falls back cleanly to surface_get_arrays.
	var dyn_mesh := ArrayMesh.new()
	dyn_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays(), [], {}, Mesh.ARRAY_FLAG_USE_DYNAMIC_UPDATE)
	var dyn_raw := RenderingServer.mesh_get_surface(dyn_mesh.get_rid(), 0)
	ok = ok and HULL._pack_raw_geometry_surface(dyn_raw).is_empty()
	var fb_surfs: Array = []
	HULL._read_geometry_surface([dyn_mesh, fb_surfs, 0, 0, false, false])
	var dyn_ref := dyn_mesh.surface_get_arrays(0)
	ok = ok and fb_surfs.size() == 1 and fb_surfs[0][1] is PackedVector3Array \
		and fb_surfs[0][1] == dyn_ref[Mesh.ARRAY_VERTEX] and fb_surfs[0][2] == dyn_ref[Mesh.ARRAY_INDEX]

	var good_mesh := ArrayMesh.new()
	good_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays(), [], {}, Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
	var good_raw := RenderingServer.mesh_get_surface(good_mesh.get_rid(), 0)
	ok = ok and not HULL._pack_raw_geometry_surface(good_raw).is_empty()
	for bad_bit in [
		Mesh.ARRAY_FLAG_USE_2D_VERTICES,
		Mesh.ARRAY_FLAG_USE_DYNAMIC_UPDATE,
		Mesh.ARRAY_FLAG_USES_EMPTY_VERTEX_ARRAY,
		Mesh.ARRAY_FLAG_USE_8_BONE_WEIGHTS,
		Mesh.ARRAY_FORMAT_BONES,
		Mesh.ARRAY_FORMAT_WEIGHTS,
		1 << 31,
	]:
		var mutated := good_raw.duplicate()
		mutated["format"] = int(good_raw["format"]) | bad_bit
		ok = ok and HULL._pack_raw_geometry_surface(mutated).is_empty()
	var bad_ver := good_raw.duplicate()
	bad_ver["format"] = int(good_raw["format"]) & ~(RenderingServer.ARRAY_FLAG_FORMAT_VERSION_MASK << RenderingServer.ARRAY_FLAG_FORMAT_VERSION_SHIFT)
	ok = ok and HULL._pack_raw_geometry_surface(bad_ver).is_empty()
	var bad_vb := good_raw.duplicate()
	bad_vb["vertex_data"] = (good_raw["vertex_data"] as PackedByteArray).slice(0, 8)
	ok = ok and HULL._pack_raw_geometry_surface(bad_vb).is_empty()

	# Import the turret test ship and the tracked C19_51 game-hull export with generated LODs.
	# Also check installed I15_11 when present. Match surface arrays and round-trip one LOD per surface.
	var checked_hulls: Array[String] = []
	var checked_counts := [0, 0]   # [surfaces, lod_surfaces]
	var check_hull_node := func(label: String, hull_node: Node) -> bool:
		var hull_ok := true
		var found_surfs := 0
		for nd in hull_node.find_children("*", "MeshInstance3D", true, false):
			var mi := nd as MeshInstance3D
			var am := mi.mesh as ArrayMesh
			if am == null:
				continue
			for si in am.get_surface_count():
				found_surfs += 1
				var raw := RenderingServer.mesh_get_surface(am.get_rid(), si)
				var packed := HULL._pack_raw_geometry_surface(raw)
				if packed.is_empty():
					hull_ok = false
					continue
				var ref_arr := am.surface_get_arrays(si)
				var ref_v: PackedVector3Array = ref_arr[Mesh.ARRAY_VERTEX]
				var ref_i: PackedInt32Array = ref_arr[Mesh.ARRAY_INDEX] if ref_arr[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
				var dec_v := HULL._decode_raw_vertices(packed)
				var dec_i := HULL._decode_raw_indices(packed)
				if dec_v.size() != ref_v.size() or dec_i != ref_i:
					hull_ok = false
					continue
				for vi in dec_v.size():
					if dec_v[vi].distance_to(ref_v[vi]) >= 1e-4:
						hull_ok = false
						break
				var raw_lods: Array = raw.get("lods", [])
				if not raw_lods.is_empty():
					var lod_info := HULL._surface_lods(am, si)
					if not bool(lod_info["ok"]) or (lod_info["lods"] as Dictionary).size() != raw_lods.size():
						hull_ok = false
					else:
						# Verify decoded LOD 0 indices against surface_get_arrays vertex array and round-trip.
						var edge0 := float((raw_lods[0] as Dictionary).get("edge_length", 0.0))
						var lod_idx: PackedInt32Array = (lod_info["lods"] as Dictionary).get(edge0, PackedInt32Array())
						if lod_idx.size() < 3 or lod_idx.size() % 3 != 0 or (not ref_i.is_empty() and lod_idx.size() >= ref_i.size()):
							hull_ok = false
						var tri_valid := false
						for ti in range(0, lod_idx.size(), 3):
							var a := lod_idx[ti]
							var b := lod_idx[ti + 1]
							var c := lod_idx[ti + 2]
							if a < 0 or b < 0 or c < 0 or a >= ref_v.size() or b >= ref_v.size() or c >= ref_v.size():
								hull_ok = false
								break
							if not (ref_v[a].is_finite() and ref_v[b].is_finite() and ref_v[c].is_finite()):
								hull_ok = false
								break
							if a != b and b != c and a != c:
								tri_valid = true
						if not tri_valid:
							hull_ok = false
						var rt := ArrayMesh.new()
						rt.add_surface_from_arrays(am.surface_get_primitive_type(si), ref_arr, [], lod_info["lods"], am.surface_get_format(si) & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES)
						var rt_lods: Array = RenderingServer.mesh_get_surface(rt.get_rid(), 0).get("lods", [])
						if rt_lods.size() != raw_lods.size() or (rt_lods[0] as Dictionary).get("index_data", PackedByteArray()) != (raw_lods[0] as Dictionary).get("index_data", PackedByteArray()):
							hull_ok = false
						checked_counts[1] += 1
		if found_surfs == 0:
			hull_ok = false
		checked_counts[0] += found_surfs
		checked_hulls.append("%s(%d)" % [label, found_surfs])
		return hull_ok

	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	var t560_path := ProjectSettings.globalize_path("res://render/test/fixtures/T560_fx/T560_fx.glb")
	if doc.append_from_file(t560_path, st) == OK:
		for m in st.get_meshes():
			m.get_mesh().generate_lods(60.0, 25.0, [])
		var t560_scene := doc.generate_scene(st)
		ok = ok and bool(check_hull_node.call("T560_fx", t560_scene))
		t560_scene.free()
	else:
		ok = false
	const C19_FIXTURE := "res://fx/test/fixtures/C19_51_unbaked.glb.gz"
	var c19_bytes := FileAccess.get_file_as_bytes(C19_FIXTURE).decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	var c19_doc := GLTFDocument.new()
	var c19_st := GLTFState.new()
	if not c19_bytes.is_empty() and c19_doc.append_from_buffer(c19_bytes, C19_FIXTURE.get_base_dir(), c19_st) == OK:
		for m in c19_st.get_meshes():
			m.get_mesh().generate_lods(60.0, 25.0, [])
		var c19_scene := c19_doc.generate_scene(c19_st)
		if c19_scene != null:
			ok = bool(check_hull_node.call("C19_51", c19_scene)) and ok
			c19_scene.free()
		else:
			ok = false
	else:
		ok = false
	if ResourceLoader.exists("res://gen/ships/I15_11.scn"):
		var ps := load("res://gen/ships/I15_11.scn") as PackedScene
		if ps != null:
			var inst := ps.instantiate()
			ok = ok and bool(check_hull_node.call("I15_11", inst))
			inst.free()
		else:
			ok = false

	# Muse FIX 2 (issue 2655 run 5): per-LOD stride assertion handles >65536-vertex u32 LODs and
	# rejects mismatched stride, out-of-range indices, or non-triangle LOD byte counts.
	var big_vc := 65537
	var big_v := PackedVector3Array()
	big_v.resize(big_vc)
	for bi in big_vc:
		big_v[bi] = Vector3(float(bi % 257), float(bi / 257), 0.0)
	var big_arr := []
	big_arr.resize(Mesh.ARRAY_MAX)
	big_arr[Mesh.ARRAY_VERTEX] = big_v
	big_arr[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 65536])
	var big_lod_in := PackedInt32Array([0, 1, 65536])
	var big_mesh := ArrayMesh.new()
	big_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, big_arr, [], {1.0: big_lod_in}, 0)
	var big_lod_out := HULL._surface_lods(big_mesh, 0)
	ok = ok and bool(big_lod_out["ok"]) and (big_lod_out["lods"] as Dictionary).get(1.0, PackedInt32Array()) == big_lod_in
	var big_raw := RenderingServer.mesh_get_surface(big_mesh.get_rid(), 0)
	# Mismatched stride: u16-sized LOD (6 bytes) on a >65536-vertex u32 surface must fail.
	var bad_lod_stride := big_raw.duplicate(true)
	bad_lod_stride["lods"] = [{"edge_length": 1.0, "index_data": PackedByteArray([0, 0, 1, 0, 2, 0])}]
	ok = ok and not bool(HULL._decode_surface_lods(bad_lod_stride)["ok"])
	# Out-of-range vertex index in LOD (e.g. u16 buffer misread as u32 or corrupted index) must fail.
	var bad_lod_oob := big_raw.duplicate(true)
	var oob_bytes := PackedByteArray()
	oob_bytes.resize(12)
	oob_bytes.encode_u32(0, 0)
	oob_bytes.encode_u32(4, 1)
	oob_bytes.encode_u32(8, big_vc)
	bad_lod_oob["lods"] = [{"edge_length": 1.0, "index_data": oob_bytes}]
	ok = ok and not bool(HULL._decode_surface_lods(bad_lod_oob)["ok"])
	ok = ok and checked_counts[0] >= 5 and checked_counts[1] >= 1
	var decode_ms := (Time.get_ticks_usec() - t_decode0) / 1000.0

	print("PASS sliced geometry and seeded samples match inline (hulls=%s, surfs=%d, lod_surfs=%d, decode_checks=%.1f ms)" % [
		",".join(PackedStringArray(checked_hulls)), checked_counts[0], checked_counts[1], decode_ms] if ok else "FAIL sliced geometry or seeded samples differ")
	quit(0 if ok else 1)
