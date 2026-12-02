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

	print("PASS sliced geometry and seeded samples match inline" if ok else "FAIL sliced geometry or seeded samples differ")
	quit(0 if ok else 1)
