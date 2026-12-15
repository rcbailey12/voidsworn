extends SceneTree
# Issue 3990. Exercise the real worker, upload, material rebinding and battle skip decision.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const CACHE := preload("res://fx/fx_death_cut_cache.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const ROOT := preload("res://tools/ci/world_root.gd")
var failures := 0
var world: Node3D
var cam: Camera3D


func _init() -> void:
	GUARD.arm(self, "load_speed_3990_check", 120)
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	print(("PASS " if ok else "FAIL ") + label)
	if not ok: failures += 1


func _fx() -> FX:
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"quality": "low", "seed": 3990, "camera": cam})
	fx.defer_initial_cuts = true
	return fx


func _ship(fx: FX, id: String, faction: String, weapon: String, change := false) -> Node3D:
	var holder := Node3D.new()
	world.add_child(holder)
	var core := Node3D.new()
	core.name = "hp_core"
	holder.add_child(core)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(12, 2, 3)
	box.subdivide_width = 15
	box.subdivide_depth = 4
	box.subdivide_height = 3
	var arrays := box.get_mesh_arrays()
	if change:
		var pts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		pts[5].y -= 0.1
		arrays[Mesh.ARRAY_VERTEX] = pts
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, StandardMaterial3D.new())
	mi.mesh = mesh
	holder.add_child(mi)
	fx.add_ship(id, holder, {"meshes": [mi], "cls": "Cruiser", "size": 1.0, "faction": faction,
		"shielded": false, "weapons": [{"kind": weapon, "id": weapon}]})
	return holder


func _cut(change := false, damaged := false) -> Dictionary:
	DEATH.clear_static()
	var fx := _fx()
	var holder := _ship(fx, "ship", "voidsworn", "battery", change)
	var s = fx.ship("ship")
	if damaged: s.damage_revision += 1
	var before: int = fx.rng.state
	DEATH.precompute(fx, s, "blast", true, {})
	while not DEATH.finish_precompute(fx, s):
		await process_frame
	var job: Dictionary = s.get_meta("cut_job", {})
	var geo: Array = []
	var own := true
	if job.get("partitioned", false):
		DEATH.build_pieces(fx, s, job, -1)
		for pc: Dictionary in job.out:
			geo.append([pc.n, pc.cen, pc.hull, pc.pts, pc.edge, pc.reach, pc.get("cap"), pc.get("lip"),
				pc.get("tell_arrays"), pc.get("tell_edges"), pc.get("sec_sites"), pc.plan, pc.scorch])
			for sd: Dictionary in pc.surfs:
				geo.append([sd.arrays, sd.fmt, sd.get("source_pose")])
				own = own and sd.mat == s.meshes[0].get_active_material(0)
		for mesh: ArrayMesh in job.meshes:
			for i in mesh.get_surface_count():
				geo.append(mesh.surface_get_arrays(i))
	var result := {"hit": job.get("disk_cut", false), "geo": geo, "own": own, "rng": fx.rng.state,
		"unchanged": fx.rng.state == before, "built": job.get("built", false), "cut_us": job.get("cut_usec", -1)}
	fx.release(false)
	fx.free()
	holder.free()
	return result


func _put(path: String, bytes: PackedByteArray) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(bytes)
	f.close()


func _signed(key: String, value: Variant) -> PackedByteArray:
	var bytes := var_to_bytes(value)
	return CACHE._checksum(key, bytes) + bytes


func _disk() -> void:
	var cold := await _cut()
	var files := DirAccess.get_files_at(CACHE.directory)
	_check(not cold.hit and cold.built and not cold.geo.is_empty() and files.size() == 1, "cold cover cut writes one entry")
	if files.size() != 1: return
	var key := files[0].get_basename()
	var path := CACHE.directory.path_join(files[0])
	var good := FileAccess.get_file_as_bytes(path)
	var hit := await _cut()
	_check(hit.hit and hit.cut_us == 0 and hit.built and hit.own and hit.geo == cold.geo,
		"empty RAM hits disk without cutting, identical pieces, seams, meshes and current paint")
	_check(cold.unchanged and hit.unchanged and hit.rng == cold.rng, "cold and hit leave fx.rng untouched")
	var corrupt := good.duplicate()
	corrupt[-1] ^= 1
	var checksum := good.duplicate()
	checksum[0] ^= 1
	var wrong: Dictionary = bytes_to_var(good.slice(32))
	wrong.version += 1
	var bad := {"corrupt": corrupt, "truncated": good.slice(0, 29), "checksum": checksum,
		"version": _signed(key, wrong), "wrong type": _signed(key, ["piece"])}
	wrong.version = CACHE.VERSION
	var surface: Dictionary = wrong.pieces[0].surfs[0]
	surface.arrays[Mesh.ARRAY_INDEX][0] = -1
	bad["invalid triangle"] = _signed(key, wrong)
	wrong.pieces[0].surfs = [42]
	bad["invalid surface"] = _signed(key, wrong)
	for label: String in bad:
		_put(path, bad[label])
		var rebuilt := await _cut()
		var retry := await _cut()
		_check(not rebuilt.hit and rebuilt.geo == cold.geo and retry.hit and retry.geo == cold.geo,
			label + " misses, rebuilds and hits cleanly")
	CACHE.off = true
	var bypass := await _cut()
	_put(path, corrupt)
	await _cut()
	_check(not bypass.hit and bypass.geo == cold.geo and FileAccess.get_file_as_bytes(path) == corrupt,
		"off skips both reads and writes")
	CACHE.off = false
	_put(path, good)
	var damaged := await _cut(false, true)
	_check(not damaged.hit and DirAccess.get_files_at(CACHE.directory).size() == 1, "damaged cuts bypass disk")
	var changed := await _cut(true)
	_check(not changed.hit and DirAccess.get_files_at(CACHE.directory).size() == 2, "one changed vertex misses")
	var other := CACHE.directory.path_join("unrelated.bin")
	_put(other, PackedByteArray([1]))
	CACHE._prune_dir(CACHE.directory, path, good.size())
	_check(DirAccess.get_files_at(CACHE.directory).size() == 2 and FileAccess.file_exists(other)
		and FileAccess.get_file_as_bytes(path) == good, "cap evicts old entries and preserves unrelated files")


func _imported() -> void:
	# A production-style multi-material GLB, with real turrets and different materials each time.
	var expected: Array = []
	for attempt in 2:
		DEATH.clear_static()
		var fx := _fx()
		fx.manual = false   # normal process frames drain prepare_battle_hulls' mesh uploads
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		var path := "res://render/test/fixtures/T560_fx/T560_fx.glb"
		if doc.append_from_file(ProjectSettings.globalize_path(path), state) != OK:
			_check(false, "T560 fixture loads")
			fx.free()
			return
		var holder := ROOT.hold(world, doc.generate_scene(state))
		fx.add_ship("s1", holder, {"faction": "corsair", "cls": "Cruiser", "size": 1.0, "shielded": false})
		_check(await fx.prepare_battle_hulls(), "T560 hull preparation completes")
		var job: Dictionary = fx.ship("s1").get_meta("cut_job", {})
		var geo: Array = []
		for mesh: ArrayMesh in job.meshes:
			for i in mesh.get_surface_count():
				geo.append(mesh.surface_get_arrays(i))
		if attempt == 0:
			expected = geo
		else:
			_check(job.disk_cut and job.built and not expected.is_empty() and geo == expected, "T560 imported hull hits disk with identical uploaded surfaces")
		fx.release(false)
		fx.free()
		holder.free()


func _stage() -> void:
	var fx := _fx()
	fx.stage_hull_stock = true
	var battle := BATTLE.new()
	battle.stage_mode = true
	battle.gfx = fx
	for n in range(1, 5):
		battle.stage_battles = n
		fx.defer_initial_cuts = true
		var fleet := [_ship(fx, "ally", "voidsworn", "lance" if n == 4 else "battery")]
		if n >= 3:
			fleet.append(_ship(fx, "enemy", "corsair", "torp"))
		var skip := battle._stage_warm_known()
		var state: int = fx.rng.state
		if not skip:
			await fx.warmup(cam, 0)
			battle._stage_note_warmed()
		var expected := {"hull": 1, "weapon": 1, "faction": 1}
		if n == 2: expected = {}
		if n == 4: expected = {"weapon": 1}
		_check(fx.warmed and skip == (n == 2) and fx.warmed_new == (n != 2) and fx.warm_counts == expected
			and fx.rng.state == state, "battle %d warms %s, short quiet %s, RNG preserved" % [n, fx.warm_counts, skip])
		if n == 3:
			_check(fx.dstate.has("munition_corsair_rockets") and fx._warm_seen.has(fx.ship("enemy").meshes[0].mesh.get_instance_id())
				and not fx._warm_seen.has(fx.ship("ally").meshes[0].mesh.get_instance_id()), "only new hull draws and new faction kit loads")
		fx.park_encounter()
		for node in fleet: node.free()
		await process_frame
		fx.reset_encounter()
	battle.gfx = null
	battle.free()
	fx.release(false)
	fx.free()


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	cam = Camera3D.new()
	world.add_child(cam)
	cam.current = true
	CACHE.directory = "user://cut_check_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
	DirAccess.make_dir_recursive_absolute(CACHE.directory)
	await _disk()
	await _imported()
	for file in DirAccess.get_files_at(CACHE.directory):
		DirAccess.remove_absolute(CACHE.directory.path_join(file))
	DirAccess.remove_absolute(CACHE.directory)
	CACHE.directory = CACHE.DIRECTORY
	await _stage()
	world.free()
	FX.drain_retired()
	FX.clear_static()
	await process_frame
	print("load_speed_3990_check: %d failures" % failures)
	quit(1 if failures else 0)
