extends SceneTree

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const VFX := preload("res://fx/fx_death_vfx.gd")
const HD := preload("res://world/hull_debris.gd")
const VIEW := preload("res://render/ship_view.gd")
const CACHE := HD.CACHE
const STATIC_CACHES := preload("res://render/static_caches.gd")
const SWITCH := "VS_LOSSLESS_PERF2"
var failures := 0


func _init() -> void:
	GUARD.arm(self, "lossless_perf_4039_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok: failures += 1


func _warm(fx, factions: Array, expected: Array, normal := false) -> void:
	fx.dstate.erase("death_vfx_atlases")
	fx.dstate.erase("core_atlases")
	for i in factions.size():
		fx.ships[i] = {"faction": factions[i]}
	var mats := VFX.warm_mats(fx)
	fx.ships.clear()
	_check_maps(fx, expected, str(factions))
	var modes := {}
	for m in mats:
		modes[m.get_shader_parameter("use_normal_map")] = true
	_check(modes.has(false) and modes.has(true) == normal, "core material paths for %s" % [factions])


func _check_maps(fx, expected: Array, label: String) -> void:
	var paths: Dictionary = fx.dstate["death_vfx_atlases"]
	var count := 0
	var valid := true
	for asset in VFX.ASSETS:
		var spec := VFX.spec(asset)
		if not expected.is_empty() and spec.faction not in expected: continue
		for channel in spec.channels:
			count += 1
			valid = valid and paths.get(VFX.tex_path(asset, channel)) is Texture2D
	_check(valid and count == paths.size(), "%s loads exactly %d death maps" % [label, count])


func _warmup() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "max"})
	fx.warmup_batch = 0
	await fx.warmup(cam, 0)
	var paths: Dictionary = fx.dstate.get("production_atlases", {})
	var only_zero := fx.warmed and paths.size() == 12
	for path: String in paths:
		only_zero = only_zero and path.contains("/rebake/s0/") and paths[path] is Texture2D
	_check(only_zero, "all four gameplay routes loaded seed zero only")
	_warm(fx, ["sunward", "hullbreakers", "hullbreakers"], ["sunward", "hullbreakers"])
	_warm(fx, ["meridian", "chorus"], ["meridian", "chorus", "sunward"], true)
	_warm(fx, ["glasswrights", "eclipse"], ["glasswrights", "eclipse", "sunward"], true)
	await fx.warmup_delta(cam, {"factions": ["chorus"]}, 0)
	_check_maps(fx, ["glasswrights", "eclipse", "sunward", "chorus"], "kept stage with both Chorus cards")
	_warm(fx, ["hullbreakers"], ["hullbreakers"])
	await fx.warmup_delta(cam, {"factions": ["glasswrights"]}, 0)
	_check_maps(fx, ["hullbreakers", "glasswrights", "sunward"], "kept stage with Glasswright ship and station")
	_warm(fx, ["unknown"], ["sunward"])
	# Issue 4212: the unscoped gallery holds normal mapped cores too, so it warms both draw paths (fx_death_vfx warm_factions).
	_warm(fx, [], [], true)
	_check(VFX.warm_mats(null).is_empty(), "texture preload needs no FX owner")
	_check(fx.late_shader_count() == 0, "switching factions used the warmed shader")
	OS.set_environment(SWITCH, "0")
	_warm(fx, ["hullbreakers"], [], true)   # switch off: the unscoped gallery, both draw paths (issue 4212)
	fx.release(false)
	world.free()
	FX.clear_static()


func _source(faction: String) -> Dictionary:
	var box := BoxMesh.new()
	box.subdivide_width = 11
	box.subdivide_depth = 3
	var paint := StandardMaterial3D.new()
	var surfs := []
	for x in [-0.55, 0.55]:
		surfs.append({"arrays": box.get_mesh_arrays(), "xf": Transform3D(Basis.IDENTITY, Vector3(x, 0, 0)),
			"mat": paint, "fmt": 0})
	return {"faction": faction, "surfs": surfs}


func _joined_helpers() -> bool:
	var ids = HD.DEATH.take_cut_helper_ids()
	if ids == null: return false
	for id in ids:
		WorkerThreadPool.wait_for_task_completion(id)
	return true


# The board starts the cut on a worker, which in turn joins any hull tasks.
func _worker_cut(sources: Array) -> Array:
	var chunks := []
	var task := WorkerThreadPool.add_task(func(): chunks.append_array(HD.cut(sources)))
	WorkerThreadPool.wait_for_task_completion(task)
	return chunks


func _animated_pose() -> void:
	var ship := VIEW.new()
	root.add_child(ship)
	ship.set_process(false)
	ship.fac = "hullbreakers"
	ship.hull_source = "ships"
	ship.hull_pivot = Node3D.new()
	ship.add_child(ship.hull_pivot)
	ship.hull = Node3D.new()
	ship.hull_pivot.add_child(ship.hull)
	ship.hull_basis = Basis.from_scale(Vector3(3, 1, 1))
	ship.hull_base = Vector3(0.5, 1, 0)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file("res://render/test/fixtures/T560_fx/T560_fx.glb", state) != OK:
		_check(false, "load the T560 hull")
		ship.free()
		return
	var mount := doc.generate_scene(state) as Node3D
	ship.hull.add_child(mount)
	mount.transform = Transform3D(Basis(Vector3.RIGHT, 0.2), Vector3(0.25, 0, 0))
	ship._collect(ship.hull)
	var mi := ship.meshes[0] as MeshInstance3D
	ship.hull.transform = Transform3D(ship.hull_basis, ship.hull_base)
	var first := HD.gather([ship])
	_check(first[0].surfs[0].xf == ship.hull.transform * ship._rel(mi), "fitted pose includes nested mesh transforms")
	var cold := _worker_cut(first)
	_joined_helpers()
	_check(not cold.is_empty() and HD._cache.size() == 1, "animated hull cut cached")
	if cold.is_empty() or HD._cache.size() != 1:
		ship.free()
		return
	var kept: Array = HD._cache.values()[0]
	var before := var_to_bytes(kept)
	ship.global_transform = Transform3D(Basis(Vector3.UP, 0.8), Vector3(26, 5, -23))
	ship.hull_pivot.rotation.y = -0.4
	ship.hull.transform = Transform3D(Basis(Vector3.RIGHT, 0.12), Vector3(-1, 0.3, 2)) * ship.hull.transform
	OS.set_environment(SWITCH, "0")
	_check(HD.gather([ship])[0].surfs[0].xf == ship.global_transform.affine_inverse() * mi.global_transform,
		"disabled switch keeps the animated board pose")
	OS.set_environment(SWITCH, "1")
	CACHE.reset_counts()
	var warm := _worker_cut(HD.gather([ship]))
	_check(warm == cold and CACHE.count("reads") == 0 and not _joined_helpers()
		and is_same(warm[0].surfs[0].arrays, kept[0].surfs[0].arrays) and kept[0].has("cap") and is_same(warm[0].cap, kept[0].cap),
		"motion hits memory and shares the cached surface and cap arrays")
	var a := HD.build_mesh(cold[0])
	var b := HD.build_mesh(warm[0])
	_check(a.get_surface_count() > 0 and a.get_surface_count() == b.get_surface_count()
		and CACHE.pure(kept) and before == var_to_bytes(kept), "two mesh builds leave cached geometry and slots unchanged")
	HD.clear_static()
	var sliced := await HD.gather_sliced([ship], func():
		await process_frame
		ship.global_position.x += 4
		ship.hull.position.y += 0.45
		return true, 0)
	_check(sliced == first, "sliced gather ignores movement during a frame yield")
	sliced[0].surfs[0].xf.origin.x += 0.000001
	var disk := _worker_cut(sliced)
	_check(CACHE.count("hits") == 1 and CACHE.count("writes") == 0 and not _joined_helpers()
		and is_same(disk[0].surfs[0].arrays, HD._cache.values()[0][0].surfs[0].arrays)
		and before == var_to_bytes(HD._cache.values()[0]), "sliced pose with sub-snap noise hits disk without recutting")
	mi.reparent(ship)
	_check(HD.gather([ship])[0].surfs[0].xf == ship.global_transform.affine_inverse() * mi.global_transform,
		"meshes outside the fitted hull keep their ship-relative pose")
	ship.free()


func _debris() -> void:
	var sources := [_source("test4039a"), _source("test4039b")]
	HD.clear_static()
	OS.set_environment(SWITCH, "0")
	var serial := HD.cut(sources)
	_check(not serial.is_empty() and serial[0].has("cap") and HD._cache.is_empty(), "serial cut with sealed caps")
	OS.set_environment(SWITCH, "1")
	# Full equality includes the ordered surfaces, every vertex and attribute, caps and metadata.
	var cold := _worker_cut(sources)
	_check(cold == serial, "parallel chunks match serial")
	_check(_joined_helpers() or HD.DEATH.cut_lanes(4) == 0, "cold cuts ran on workers")
	_check(HD._cache.size() == 2 and CACHE.pure(HD._cache), "cache contains only geometry and slots")
	if cold.is_empty() or HD._cache.size() != 2: return
	var keys := HD._cache.keys()
	for key in keys:
		var entry := CACHE.read(key)
		_check(entry.get("pieces") == HD._cache[key] and entry.get("mat_count") == 2, "disk round trip and surface count")
	cold[0].surfs.clear()
	for source in sources:
		for sd in source.surfs:
			sd.mat = StandardMaterial3D.new()
	OS.set_environment(SWITCH, "0")
	serial = HD.cut(sources)
	OS.set_environment(SWITCH, "1")
	var kept: Array = HD._cache[keys[0]]
	_check(HD.cut(sources) == serial and is_same(kept, HD._cache[keys[0]]), "memory hit restores distinct live paints")
	HD.clear_static()
	_check(HD._cache.is_empty(), "clear_static releases all entries")
	CACHE.reset_counts()
	_check(HD.cut(sources) == serial and CACHE.count("hits") == 2 and not _joined_helpers(),
		"disk hit restores live paints and all fields without recutting")
	HD.clear_static()
	var file := FileAccess.open(CACHE.path_for(keys[0]), FileAccess.WRITE)
	if file == null:
		_check(false, "open scratch entry for corruption test")
		return
	file.store_32(123)
	file.close()
	_check(HD.cut(sources) == serial and CACHE.count("rejects") == 1 and not CACHE.read(keys[0]).is_empty(),
		"corrupt disk entry recut in source order")
	var wrong := CACHE.read(keys[0])
	wrong.mat_count = 3
	HD.clear_static()
	_check(CACHE.write(keys[0], CACHE.pack(keys[0], wrong)) and HD.cut(sources) == serial
		and CACHE.read(keys[0]).get("mat_count") == 2, "wrong surface count forces a fresh cut")
	for flag in ["VS_DEATH_CUT_DISK", "off"]:
		HD.clear_static()
		CACHE.reset_counts()
		if flag == "off": CACHE.off = true
		else: OS.set_environment(flag, "0")
		_check(HD.cut(sources) == serial and CACHE.count("reads") == 0 and CACHE.count("writes") == 0
			and HD._cache.size() == 2, "%s disables disk only" % flag)
		CACHE.off = false
		OS.unset_environment("VS_DEATH_CUT_DISK")
	sources[0].surfs[0].arrays[Mesh.ARRAY_VERTEX][1].y += 0.01
	_check(HD.cut(sources) != serial and HD._cache.size() == 3, "unsampled vertex edit misses")
	sources[1].surfs[0].xf.origin.z += 0.25
	var moved := HD.cut(sources)
	OS.set_environment(SWITCH, "0")
	_check(moved == HD.cut(sources) and HD._cache.size() == 4, "transform-only edit matches a fresh serial cut")
	OS.set_environment(SWITCH, "1")
	var abort := HD.DEATH.CutAbort.new()
	abort.cancel()
	_check(HD.cut(sources, abort).is_empty(), "cancelled cut returns no partial chunks")
	# The cuts above can still be on their way to disk with the old budget (PR 4334, shard 7), so they land first.
	CACHE.flush_writes()
	# One more same-sized cut must evict all older files under a one-entry budget.
	CACHE.cache_limit = int(FileAccess.get_size(CACHE.path_for(keys[0])) * 1.25)
	var fresh := HD.cut([_source("test4039c")])
	var files := CACHE.entries()
	_check(not fresh.is_empty() and files.size() == 1 and FileAccess.get_size(files[0]) <= CACHE.cache_limit
		and files[0] == CACHE.path_for(HD._cache.keys().back()), "debris keeps only the newest cut under a one-file budget")
	var last: String = HD._cache.keys().back()
	var pieces: Array = CACHE.read(last).get("pieces", [])
	DirAccess.remove_absolute(CACHE.path_for(last))
	_tied_order(pieces)


func _entry(turn: String) -> String:
	return turn.repeat(64)


# Files written in the same second leave oldest first, though their names sort the other way.
func _tied_order(pieces: Array) -> void:
	CACHE.flush_writes()
	CACHE.cache_limit = CACHE.MAX_CACHE_BYTES
	var turns := ["d", "c", "b", "a"]
	var payload := {"pieces": pieces, "route": "cut", "mat_count": 2, "proxy_surfaces_cut": 0, "cut_usec": 0, "hulls_usec": 0}
	var tied := false
	for _i in 20:
		var second := int(Time.get_unix_time_from_system())
		while int(Time.get_unix_time_from_system()) == second:   # start on a fresh second
			OS.delay_msec(1)
		for turn: String in turns.slice(0, 3):
			CACHE.write(_entry(turn), CACHE.pack(_entry(turn), payload))
		var times := turns.slice(0, 3).map(func(turn: String) -> int: return FileAccess.get_modified_time(CACHE.path_for(_entry(turn))))
		tied = times.min() == times.max()
		if tied: break
	var a_bytes := CACHE.pack(_entry("a"), payload)
	CACHE.cache_limit = FileAccess.get_size(CACHE.path_for(_entry("c"))) + FileAccess.get_size(CACHE.path_for(_entry("b"))) + a_bytes.size() + 32
	CACHE.write(_entry("a"), a_bytes)
	var left := Array(CACHE.entries()).map(func(path: String) -> String: return path.get_file().left(1))
	left.sort()
	_check(tied and left == ["a", "b", "c"], "files tied on one second leave in the order they were written %s" % [left])
	for turn: String in turns:
		DirAccess.remove_absolute(CACHE.path_for(_entry(turn)))


# Issue 4339: the headless renderer takes meshes from the main thread only. A live cut's worker leaves them to it.
func _headless_meshes() -> void:
	var source := _source("hullbreakers")
	var work := HD.DEATH.CutWork.new()
	work.build_live_meshes = true
	work.inputs = {"seeds": PackedVector3Array([Vector3.LEFT * 0.5, Vector3.RIGHT * 0.5]), "faction": "hullbreakers", "sites": false, "surfs": source.surfs}
	HD.DEATH._init_dirs()
	var task := WorkerThreadPool.add_task(HD.DEATH._run_cut.bind(work, HD.DEATH.CutAbort.new(), false))
	WorkerThreadPool.wait_for_task_completion(task)
	_check(work.base_ready() and not work.pieces.is_empty() and work.base_meshes.is_empty() and work.lod_meshes.is_empty(),
		"a headless cut's worker makes no mesh")
	var meshes := HD.DEATH._collected_meshes(work.pieces, work.lods)
	var whole := meshes.size() == work.pieces.size()
	for i in meshes.size():
		whole = whole and meshes[i].get_surface_count() == HD.DEATH._piece_surface_count(work.pieces[i])
	_check(whole, "and the main thread makes every piece's surfaces as it collects the cut")


func _run() -> void:
	var scratch := OS.get_temp_dir().path_join("lossless4039_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.dir_exists_absolute(scratch) or DirAccess.make_dir_absolute(scratch) != OK:
		_check(false, "claim fresh debris scratch")
		quit(1)
		return
	CACHE.directory = scratch
	OS.unset_environment("VS_DEATH_CUT_DISK")
	OS.unset_environment(SWITCH)
	# Build the board meshes before the FX warmup starts its late shader watch.
	await _animated_pose()
	var old := HD._cache.keys()
	await _warmup()
	_debris()
	_headless_meshes()
	old.append_array(HD._cache.keys())
	CACHE.off = true
	for i in 6:
		HD.cut([_source("new%d" % i)])
	CACHE.off = false
	_check(HD._cache.size() == 6 and not old.any(func(key): return HD._cache.has(key)), "only the last six entries remain")
	STATIC_CACHES.clear_all()
	_check(HD._cache.is_empty(), "shared shutdown clears debris")
	# Clean only keys from the cuts above. Never adopt files found in a directory scan.
	var dir := DirAccess.open(scratch)
	for key in old:
		var name := str(key) + ".bin"
		if dir.file_exists(name) and not dir.is_link(name):
			dir.remove(name)
	if dir.file_exists(CACHE.USED_INDEX) and not dir.is_link(CACHE.USED_INDEX):
		dir.remove(CACHE.USED_INDEX)
	CACHE.directory = CACHE.DIRECTORY
	CACHE.cache_limit = CACHE.MAX_CACHE_BYTES
	dir = null
	_check(DirAccess.remove_absolute(scratch) == OK, "removed the private debris scratch folder")
	print("lossless perf 4039 failures=%d" % failures)
	quit(1 if failures else 0)
