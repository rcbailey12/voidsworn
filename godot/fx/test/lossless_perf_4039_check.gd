extends SceneTree

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const VFX := preload("res://fx/fx_death_vfx.gd")
const HD := preload("res://world/hull_debris.gd")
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
	var only_zero := fx.warmed and paths.size() == 21
	for path: String in paths:
		only_zero = only_zero and path.contains("/rebake/s0/") and paths[path] is Texture2D
	_check(only_zero, "all seven gameplay routes loaded seed zero only")
	_warm(fx, ["voidsworn", "corsair", "corsair"], ["voidsworn", "corsair"])
	_warm(fx, ["hegemony", "chorus"], ["hegemony", "chorus", "voidsworn"], true)
	_warm(fx, ["ithar", "deathless"], ["ithar", "deathless", "voidsworn"], true)
	await fx.warmup_delta(cam, {"factions": ["chorus"]}, 0)
	_check_maps(fx, ["ithar", "deathless", "voidsworn", "chorus"], "kept stage with both Chorus cards")
	_warm(fx, ["corsair"], ["corsair"])
	await fx.warmup_delta(cam, {"factions": ["ithar"]}, 0)
	_check_maps(fx, ["corsair", "ithar", "voidsworn"], "kept stage with Glasswright ship and station")
	_warm(fx, ["unknown"], ["voidsworn"])
	_warm(fx, [], [])
	_check(VFX.warm_mats(null).is_empty(), "texture preload needs no FX owner")
	_check(fx.late_shader_count() == 0, "switching factions used the warmed shader")
	OS.set_environment(SWITCH, "0")
	_warm(fx, ["corsair"], [])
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


func _debris() -> void:
	var sources := [_source("test4039a"), _source("test4039b")]
	HD.clear_static()
	OS.set_environment(SWITCH, "0")
	var serial := HD.cut(sources)
	_check(not serial.is_empty() and serial[0].has("cap") and HD._cache.is_empty(), "serial cut with sealed caps")
	OS.set_environment(SWITCH, "1")
	# Full equality includes the ordered surfaces, every vertex and attribute, caps and metadata.
	# world_living starts the board cut on a worker, which in turn joins the hull tasks.
	var cold := []
	var task := WorkerThreadPool.add_task(func(): cold.append_array(HD.cut(sources)))
	WorkerThreadPool.wait_for_task_completion(task)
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
	# One more same-sized cut must evict all older files under a one-entry budget.
	CACHE.cache_limit = FileAccess.get_size(CACHE.path_for(keys[0]))
	var fresh := HD.cut([_source("test4039c")])
	var files := CACHE.entries()
	_check(not fresh.is_empty() and files.size() == 1 and FileAccess.get_size(files[0]) <= CACHE.cache_limit
		and files[0] == CACHE.path_for(HD._cache.keys().back()), "debris keeps only the newest cut under a one-file budget")


func _run() -> void:
	var scratch := OS.get_temp_dir().path_join("lossless4039_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.dir_exists_absolute(scratch) or DirAccess.make_dir_absolute(scratch) != OK:
		_check(false, "claim fresh debris scratch")
		quit(1)
		return
	CACHE.directory = scratch
	OS.unset_environment("VS_DEATH_CUT_DISK")
	OS.unset_environment(SWITCH)
	await _warmup()
	_debris()
	var old := HD._cache.keys()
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
	CACHE.directory = CACHE.DIRECTORY
	CACHE.cache_limit = CACHE.MAX_CACHE_BYTES
	dir = null
	_check(DirAccess.remove_absolute(scratch) == OK, "removed the private debris scratch folder")
	print("lossless perf 4039 failures=%d" % failures)
	quit(1 if failures else 0)
