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
	print("PASS sliced geometry and seeded samples match inline" if ok else "FAIL sliced geometry or seeded samples differ")
	quit(0 if ok else 1)
