extends SceneTree
## Issue 4051 (Cold-Load Pass 4): the four lossless cold-load cuts.
## 1. The board-debris rupture cut on helper lanes (surfaces and dense triangle blocks) gives the serial cut's pieces,
##    byte for byte, and its helpers really did work.
## 2. The death-cut disk key no longer reads an export commit but still changes with the cut version, the inputs and
##    the caller script's own print; entries over the cap are refused; the background writer lands entries atomically
##    and flush() joins it with nothing left queued.
## 3. The native vertex and index decode matches the element-by-element decode exactly, and several hull geometry
##    builds at once (high priority) match serial builds and stop cleanly when cancelled.
## 4. The board skips the rock library when the world draws the rocks and keeps it otherwise; the hulk prefetch names
##    the hulls the board can draw.
## 5. The debris readback goes through the ship's shared surface arrays (one read per surface), the early-start
##    signature sees a changed material, a shared warm-key set carries across stages and clear_static empties it.

const GUARD := preload("res://tools/ci/check_guard.gd")
const DEATH := preload("res://fx/fx_death.gd")
const CACHE := preload("res://fx/fx_death_cut_cache.gd")
const DEBRIS := preload("res://world/hull_debris.gd")
const HULL := preload("res://fx/fx_hull.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const BOARD := preload("res://render/board.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const LIVING := preload("res://world/world_living.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const SCRATCH := "user://cold_load4_4051_cuts"

var failures := 0


class FakeFx extends Node:
	var ships := {}


class FakeFxShip extends RefCounted:
	var root: Node3D = null
	var reads := 0
	var calls := 0
	var cache := {}

	func arrays_of(am: ArrayMesh, si: int, _warm := false) -> Array:
		calls += 1
		var key := [am.get_instance_id(), si]
		if not cache.has(key):
			reads += 1
			cache[key] = am.surface_get_arrays(si)
		return cache[key]


class FakeShip extends Node3D:
	var fx_clock: Node = null
	var meshes: Array = []
	var fac := "hegemony"
	var hull_source := "ships"
	var hull: Node3D = null
	var hull_basis := Basis.IDENTITY
	var hull_base := Vector3.ZERO
	var band_y := 0.0


func _init() -> void:
	GUARD.arm(self, "cold_load_pass4_4051_check", 120)
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("cold load pass 4: FAIL: " + label)


# A dense subdivided plate (two surfaces of it pass the 32768-triangle block split) and a small box.
func _arrays(dense: bool, offset: Vector3) -> Array:
	var arrays: Array
	if dense:
		var plane := PlaneMesh.new()
		plane.size = Vector2(9.0, 3.0)
		plane.subdivide_width = 129
		plane.subdivide_depth = 129
		arrays = plane.get_mesh_arrays()
	else:
		var box := BoxMesh.new()
		box.size = Vector3(2.0, 1.2, 1.6)
		box.subdivide_width = 6
		box.subdivide_depth = 3
		arrays = box.get_mesh_arrays()
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	for i in v.size():
		v[i] += offset + Vector3(0.0, sin(v[i].x * 1.7) * 0.3, 0.0)
	arrays[Mesh.ARRAY_VERTEX] = v
	return arrays


func _source(faction: String, placeholder: bool) -> Dictionary:
	var surfs: Array = []
	var specs := [[true, Vector3(0.0, 0.0, 0.0)], [false, Vector3(3.0, 0.4, 0.0)], [false, Vector3(-3.0, -0.3, 0.5)]]
	for i in specs.size():
		var arrays := _arrays(bool(specs[i][0]), specs[i][1])
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		surfs.append({"arrays": arrays, "xf": Transform3D(Basis(Vector3.UP, 0.2 * i), Vector3(0.1 * i, 0.0, 0.0)),
			"mat": i, "fmt": mesh.surface_get_format(0)})
	return {"faction": faction, "surfs": surfs, "placeholder": placeholder}


func _collect_helpers() -> void:
	var ids: Variant = DEATH.take_cut_helper_ids()
	if ids is Array:
		for tid in ids:
			WorkerThreadPool.wait_for_task_completion(int(tid))


func _cut_on_worker(sources: Array) -> Array:
	var out := [[]]
	var tid := WorkerThreadPool.add_task(func() -> void: out[0] = DEBRIS.cut(sources, null), false, "4051 debris cut")
	WorkerThreadPool.wait_for_task_completion(tid)
	_collect_helpers()
	return out[0]


func _test_parallel_cut() -> void:
	var sources := [_source("hegemony", true), _source("corsair", true)]
	DEATH.take_cut_helper_work()
	DEATH.cut_serial = true
	var serial := _cut_on_worker(sources)
	DEATH.cut_serial = false
	DEATH.take_cut_helper_work()
	var parallel := _cut_on_worker(sources)
	var work := DEATH.take_cut_helper_work()
	_check(not serial.is_empty(), "serial board cut made pieces")
	_check(serial.size() == parallel.size(), "same piece count serial %d parallel %d" % [serial.size(), parallel.size()])
	_check(var_to_bytes(serial) == var_to_bytes(parallel), "parallel rupture pieces match the serial cut byte for byte")
	var lanes := DEATH.cut_lanes(4)
	print("cold load pass 4: %d serial pieces, helper work %s, lane budget %d" % [serial.size(), str(work), lanes])
	if lanes > 0:
		var items := int(work.get("death cut surfaces", 0)) + int(work.get("death cut triangles", 0))
		_check(items > 0, "rupture cut ran surface or triangle work on helper lanes (%s)" % str(work))
	var edges_ok := true
	for pc: Dictionary in parallel:
		if (pc["edge"] as PackedVector3Array).size() > 64:
			edges_ok = false
	_check(edges_ok, "every piece keeps at most 64 edge sites")
	# The old route (switch off) still makes the same pieces.
	OS.set_environment("VS_COLD_LOAD4", "0")
	var old := _cut_on_worker(sources)
	OS.set_environment("VS_COLD_LOAD4", "1")
	_check(var_to_bytes(old) == var_to_bytes(parallel), "VS_COLD_LOAD4=0 cut matches the new route")
	# The early start (world_living.gd): one faction cut on its own task while the board cut takes the rest; the main
	# thread polls both, collects both ids and puts the parts in roster order. Same chunks as the one-job cut, every run.
	var all_same := true
	for round in 4:
		var early_part: Array = []
		var early_tid := WorkerThreadPool.add_task(DEBRIS.cut_source.bind(sources[1], null, early_part), false, "4051 early")
		var job_parts := [[]]
		var tid := WorkerThreadPool.add_task(func() -> void: job_parts[0] = DEBRIS.cut_parts([sources[0]], null), false, "4051 job")
		while not WorkerThreadPool.is_task_completed(tid) or not WorkerThreadPool.is_task_completed(early_tid):
			OS.delay_msec(1)
		WorkerThreadPool.wait_for_task_completion(tid)
		WorkerThreadPool.wait_for_task_completion(early_tid)
		_collect_helpers()
		var joined: Array = []
		joined.append_array((job_parts[0] as Array)[0])
		joined.append_array(early_part)
		if var_to_bytes(joined) != var_to_bytes(parallel):
			all_same = false
	_check(all_same, "early per-faction cut joined in roster order gives the same chunks in every round")


func _test_cache() -> void:
	_check(CACHE.MAX_BYTES >= 192 * 1024 * 1024, "per-entry cap lifted to 192 MiB")
	var source_text := FileAccess.get_file_as_string("res://fx/fx_death_cut_cache.gd")
	_check(not source_text.contains("const BUILD_INFO") and not source_text.contains("info.get(\"commit\""),
		"cut cache key no longer reads the export commit")
	var base := {"route": "r", "faction": "hegemony", "surfs": [{"v": PackedVector3Array([Vector3.ONE])}], "script": "a"}
	var k0 := CACHE.key_for(base)
	_check(k0.length() == 64 and k0 == CACHE.key_for(base.duplicate(true)), "key is stable for the same inputs")
	var mesh_change := base.duplicate(true)
	mesh_change["surfs"] = [{"v": PackedVector3Array([Vector3(1.0, 1.0, 1.0001)])}]
	var param_change := base.duplicate(true)
	param_change["faction"] = "corsair"
	var script_change := base.duplicate(true)
	script_change["script"] = "b"
	_check(CACHE.key_for(mesh_change) != k0, "a mesh change misses")
	_check(CACHE.key_for(param_change) != k0, "a cut parameter change misses")
	_check(CACHE.key_for(script_change) != k0, "a caller script print change misses")
	var was_version := CACHE.version
	CACHE.version = "4051-bump"
	_check(CACHE.key_for(base) != k0, "a cut version bump misses")
	CACHE.version = was_version
	var print_a := CACHE.file_print("res://world/hull_debris.gd")
	_check(print_a.length() == 64 and print_a != CACHE.file_print("res://fx/fx_hull.gd"), "script prints are per file")
	# Background writer against a scratch folder.
	var was_dir := CACHE.directory
	CACHE.directory = SCRATCH
	CACHE.off = false
	DirAccess.make_dir_recursive_absolute(SCRATCH)
	for f in DirAccess.get_files_at(SCRATCH):
		DirAccess.remove_absolute(SCRATCH.path_join(f))
	DEBRIS.clear_static()
	CACHE.reset_counts()
	var source := _source("ithar", false)
	var first := _cut_on_worker([source])
	_check(not first.is_empty(), "a keyed board cut made pieces")
	CACHE.flush()
	_check(CACHE.pending_writes() == 0, "flush leaves nothing queued")
	_check(CACHE.count("writes") == 1, "the background writer landed one entry (writes %d)" % CACHE.count("writes"))
	var tmp_left := 0
	var bins := 0
	for f in DirAccess.get_files_at(SCRATCH):
		if f.ends_with(".tmp"): tmp_left += 1
		if f.ends_with(".bin"): bins += 1
	_check(tmp_left == 0 and bins == 1, "one entry on disk and no temp file (bins %d, tmp %d)" % [bins, tmp_left])
	# A cold session (store cleared) reads it back and makes the same chunks.
	DEBRIS.clear_static()
	CACHE.reset_counts()
	var again := _cut_on_worker([source])
	_check(CACHE.count("hits") == 1, "the saved cut is a disk hit (hits %d)" % CACHE.count("hits"))
	_check(var_to_bytes(again) == var_to_bytes(first), "the disk hit gives the same chunks")
	# Over the cap: refused, nothing written, no thread left running.
	CACHE.file_limit = 1024
	CACHE.reset_counts()
	CACHE.write_later("f".repeat(64), {"route": "x", "mat_count": 0, "pieces": [], "proxy_surfaces_cut": 0, "cut_usec": 0, "hulls_usec": 0})
	CACHE.flush()
	_check(CACHE.count("writes") == 0 and CACHE.pending_writes() == 0, "an entry over the cap is refused cleanly")
	CACHE.file_limit = CACHE.MAX_BYTES
	for f in DirAccess.get_files_at(SCRATCH):
		DirAccess.remove_absolute(SCRATCH.path_join(f))
	DirAccess.remove_absolute(SCRATCH)
	CACHE.directory = was_dir
	DEBRIS.clear_static()


func _packed(v: PackedVector3Array, idx: PackedInt32Array, wide: bool) -> Dictionary:
	var vb := v.to_byte_array()
	var nt := PackedByteArray()
	nt.resize(v.size() * 4)   # a normal stream after the positions, as the renderer lays it out
	vb.append_array(nt)
	var ib := PackedByteArray()
	ib.resize(idx.size() * (4 if wide else 2))
	for i in idx.size():
		if wide: ib.encode_u32(i * 4, idx[i])
		else: ib.encode_u16(i * 2, idx[i])
	return {"vertex_data": vb, "index_data": ib, "vertex_count": v.size(), "index_count": idx.size(), "compressed": false, "aabb": AABB()}


func _test_decode() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4051
	for wide in [false, true]:
		var n := 70000 if wide else 900
		var v := PackedVector3Array()
		v.resize(n)
		for i in n:
			v[i] = Vector3(rng.randf_range(-50.0, 50.0), rng.randf_range(-5.0, 5.0), rng.randf_range(-1e-3, 1e-3))
		var idx := PackedInt32Array()
		idx.resize(n * 3)
		for i in idx.size():
			idx[i] = rng.randi_range(0, n - 1)
		var packed := _packed(v, idx, wide)
		OS.set_environment("VS_COLD_LOAD4", "0")
		var v_old := HULL._decode_raw_vertices(packed)
		var i_old := HULL._decode_raw_indices(packed)
		OS.set_environment("VS_COLD_LOAD4", "1")
		var v_new := HULL._decode_raw_vertices(packed)
		var i_new := HULL._decode_raw_indices(packed)
		_check(v_new == v_old and v_new == v, "native vertex decode matches (%s indices)" % ("32-bit" if wide else "16-bit"))
		_check(i_new == i_old and i_new == idx, "native index decode matches (%s)" % ("32-bit" if wide else "16-bit"))


func _geometry_input(seed_v: int, shift: float) -> Dictionary:
	var arrays := _arrays(false, Vector3(shift, 0.0, 0.0))
	var v: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var surf := [0, _packed(v, idx, false), PackedInt32Array(), false, false]
	var box := AABB(Vector3(shift - 1.0, -1.0, -1.0), Vector3(2.0, 2.0, 2.0))
	return {"parts": [[0, Transform3D.IDENTITY, [surf], false]], "need_fixed_bvh": false, "code": "T%d" % seed_v,
		"stb_z": 1.0, "box": box, "sample_seed": seed_v, "turrets": [], "muzzles": [], "need_core": true}


func _geo_bytes(geo: Dictionary) -> PackedByteArray:
	if geo.is_empty():
		return PackedByteArray()
	var sets: Dictionary = geo["sample_sets"]
	return var_to_bytes([geo["faces"], geo["ranges"].size(), geo["nozzles"], geo.get("fallback_core"), sets.keys(),
		(sets.values()[0] as Dictionary)["points"], (sets.values()[0] as Dictionary)["normals"]])


func _test_concurrent_geometry() -> void:
	var serial: Array = []
	for k in 4:
		serial.append(_geo_bytes(HULL._build_geometry(_geometry_input(11 + k, float(k) * 0.37))))
	_check(HULL.geometry_primed and HULL.samples_primed, "one alone-run primes the geometry and sampling paths")
	var outs: Array = []
	var tids: Array = []
	var cancels: Array = []
	for k in 4:
		var out := [{}]
		var cancel := HULL.GeometryCancel.new()
		outs.append(out)
		cancels.append(cancel)
		tids.append(HULL._queue_geometry(_geometry_input(11 + k, float(k) * 0.37), out, cancel))
	for tid in tids:
		WorkerThreadPool.wait_for_task_completion(int(tid))
	var same := true
	for k in 4:
		if _geo_bytes(outs[k][0]) != serial[k]:
			same = false
	_check(same, "four concurrent high-priority hull geometry builds match serial builds")
	# A cancelled build stops and is collected like a retired one: no result, no hang.
	var out_c := [{}]
	var cancel_c := HULL.GeometryCancel.new()
	cancel_c.stop()
	var tid_c := HULL._queue_geometry(_geometry_input(99, 0.0), out_c, cancel_c)
	WorkerThreadPool.wait_for_task_completion(tid_c)
	_check((out_c[0] as Dictionary).is_empty(), "a cancelled geometry build returns nothing")


func _test_board() -> void:
	var board = BOARD.new()
	var man := {"rocks": {"R1": {"set": "RST", "res": "res://gen/rocks/R1.res"}, "R2": {"set": "ICE", "res": "res://gen/rocks/R2.res"}}}
	board.props_world = false
	_check(board._wants_rock_library(), "the board's own rocks keep the rock library")
	_check(board._rock_paths(man) == ["res://gen/rocks/R1.res"], "rock paths follow the biome set")
	board.props_world = true
	_check(not board._wants_rock_library(), "the world's rocks skip the rock library request and load")
	OS.set_environment("VS_COLD_LOAD4", "0")
	_check(board._wants_rock_library(), "VS_COLD_LOAD4=0 keeps the old rock request")
	OS.set_environment("VS_COLD_LOAD4", "1")
	board.VW = {"units": [{"fac": "chorus"}, {"fac": "ithar"}]}
	var codes: Array = board._hulk_prefetch_codes()
	_check(codes == A4P.HULKS["chorus"] + A4P.HULKS["ithar"], "hulk prefetch names the battle factions' hulls (%s)" % str(codes))
	board.VW = {"units": []}
	var every: Array = []
	for fac in A4P.HULKS:
		every.append_array(A4P.HULKS[fac])
	_check(board._hulk_prefetch_codes() == every, "with no factions every faction's hull is read ahead")
	board.free()


func _test_readback_and_warm() -> void:
	var fx := FakeFx.new()
	root.add_child(fx)
	var ship := FakeShip.new()
	ship.name = "ship_7"
	ship.fx_clock = fx
	root.add_child(ship)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _arrays(false, Vector3.ZERO))
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _arrays(false, Vector3(2.0, 0.0, 0.0)))
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	ship.add_child(mi)
	ship.meshes = [mi]
	var fxs := FakeFxShip.new()
	fxs.root = ship
	fx.ships["7"] = fxs
	var first := DEBRIS.gather([ship])
	var second := DEBRIS.gather([ship])
	_check(fxs.calls == 4 and fxs.reads == 2, "debris readback uses the ship's shared arrays: one read per surface (calls %d reads %d)" % [fxs.calls, fxs.reads])
	_check(var_to_bytes(first[0]["surfs"][0]["arrays"]) == var_to_bytes(mesh.surface_get_arrays(0)), "shared arrays equal a direct readback")
	_check(is_same(first[0]["surfs"][1]["arrays"], second[0]["surfs"][1]["arrays"]), "a second gather reuses the same arrays")
	# The real effects ship keeps one read per surface across callers too.
	var real := SHIP.new()
	var a1: Array = real.arrays_of(mesh, 0)
	var a2: Array = real.arrays_of(mesh, 0, true)
	_check(is_same(a1, a2), "fx_ship arrays_of reads a surface once")
	# The early-start signature: same ship and state match, a changed material does not.
	var sig := DEBRIS.source_sig(ship)
	_check(sig == DEBRIS.source_sig(ship) and sig.size() == 2, "the early-start signature is stable")
	mi.set_surface_override_material(1, StandardMaterial3D.new())
	_check(DEBRIS.source_sig(ship) != sig, "a changed material invalidates an early cut")
	_check(DEBRIS.source_ok(ship), "a mesh ship can stand for its faction")
	# Persistent warm keys: two stages share one set, and clear_static empties the kept one.
	var keys := {"k1": true}
	var s1 := STAGE_IN.new()
	var s2 := STAGE_IN.new()
	s1.share_warmed(keys)
	s2.share_warmed(keys)
	_check(is_same(s1._warmed, s2._warmed) and s2._warmed.has("k1") and s2.new_warms == 0, "a second battle's stage sees the first one's warm keys")
	LIVING._debris_warmed["k2"] = true
	LIVING._debris_warm_quality = "max"
	LIVING.clear_static()
	_check(LIVING._debris_warmed.is_empty() and LIVING._debris_warm_quality == "", "clear_static drops the kept debris warm keys")
	ship.queue_free()
	fx.queue_free()


func _run() -> void:
	OS.set_environment("VS_COLD_LOAD4", "1")
	_test_parallel_cut()
	_test_cache()
	_test_decode()
	_test_concurrent_geometry()
	_test_board()
	_test_readback_and_warm()
	CACHE.flush()
	await process_frame
	if failures == 0:
		print("cold load pass 4: PASS")
	quit(1 if failures > 0 else 0)
