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
	part.mesh = mesh
	part.position = Vector3(1, 2, 3)
	ship.add_child(part)
	root.add_child(ship)
	var checks := [0]
	var cancel := func() -> bool:
		checks[0] += 1
		await process_frame
		return false
	var aborted := HULL.new()
	var cancelled: Dictionary = await aborted.begin_geometry(ship, [part], 1, cancel)
	var ok: bool = checks[0] == 1 and cancelled.is_empty()
	var sliced := func() -> bool:
		checks[0] += 1
		await process_frame
		return true
	for seed_value in [1, 2]:   # the second build hits the geometry cache but must sample its own points
		var direct := HULL.new()
		direct.analyse(ship, [part], seed_value)
		var worker := HULL.new()
		worker.cache_geometry = true
		var build: Dictionary = await worker.begin_geometry(ship, [part], seed_value, sliced)
		while not WorkerThreadPool.is_task_completed(build["tid"]):
			await process_frame
		worker.analyse(ship, [part], seed_value, build)
		ok = ok and worker.tri_count == 12 and worker.tri_count == direct.tri_count
		ok = ok and worker.sp == direct.sp and worker.sn == direct.sn and worker.ssec == direct.ssec
		ok = ok and worker.bow == direct.bow and worker._rng.state == direct._rng.state
	ok = ok and checks[0] == 2   # only the uncached build reads the mesh
	ship.free()
	print("PASS sliced geometry and seeded samples match inline" if ok else "FAIL sliced geometry or seeded samples differ")
	quit(0 if ok else 1)
