extends RefCounted
# Cut actual loaded battle hull arrays. Preserve source UVs, paint and PBR
# materials, seal every torn edge with the same caps used by death wrecks.
const DEATH := preload("res://fx/fx_death.gd")
const CACHE := DEATH.CUT_CACHE
const DIRECTORY := "user://cache/hull_debris_v1/"
const VERSION := 1
const LIMIT := 16
static var _cache := {}   # not GPU: geometry only, including integer source slots in place of materials
static var _lock := Mutex.new()

static func clear_static() -> void:
	_lock.lock()
	_cache.clear()
	_lock.unlock()

static func gather(ships: Array) -> Array:
	var sources: Array = []
	var seen := {}
	for ship in ships:
		if not is_instance_valid(ship): continue
		var faction := str(ship.get("fac"))
		if seen.has(faction): continue
		var surfaces: Array = []
		var inv: Transform3D = ship.global_transform.affine_inverse()
		for node in ship.get("meshes"):
			var mi := node as MeshInstance3D
			if mi == null or mi.mesh == null: continue
			for i in mi.mesh.get_surface_count():
				if mi.mesh.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES: continue
				surfaces.append({"arrays": mi.mesh.surface_get_arrays(i), "xf": inv * mi.global_transform,
					"mat": mi.get_active_material(i), "fmt": mi.mesh.surface_get_format(i)})
		if surfaces.is_empty(): continue
		seen[faction] = true
		sources.append({"faction": faction, "surfs": surfaces, "placeholder": ship.get("hull_source") == ""})
	return sources


# Issue 2466: spread the renderer surface readbacks across frames during a sliced battle load.
static func gather_sliced(ships: Array, checkpoint: Callable, budget_us := 12000) -> Array:
	var sources: Array = []
	var seen := {}
	var slice_start := Time.get_ticks_usec()
	for ship in ships:
		if not is_instance_valid(ship): continue
		var faction := str(ship.get("fac"))
		if seen.has(faction): continue
		var surfaces: Array = []
		var inv: Transform3D = ship.global_transform.affine_inverse()
		for node in ship.get("meshes"):
			var mi := node as MeshInstance3D
			if mi == null or mi.mesh == null: continue
			for i in mi.mesh.get_surface_count():
				if mi.mesh.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES: continue
				if checkpoint.is_valid() and Time.get_ticks_usec() - slice_start >= budget_us:
					if not await checkpoint.call():
						return []
					slice_start = Time.get_ticks_usec()
					if not is_instance_valid(ship) or not is_instance_valid(mi) or mi.mesh == null or i >= mi.mesh.get_surface_count():
						break
				surfaces.append({"arrays": mi.mesh.surface_get_arrays(i), "xf": inv * mi.global_transform,
					"mat": mi.get_active_material(i), "fmt": mi.mesh.surface_get_format(i)})
			if not is_instance_valid(ship):
				break
		if surfaces.is_empty(): continue
		seen[faction] = true
		sources.append({"faction": faction, "surfs": surfaces, "placeholder": ship.get("hull_source") == ""})
	return sources

static func cut(sources: Array, abort: DEATH.CutAbort = null) -> Array:
	var enabled := DEATH.DEATH_VFX.lossless_perf2()
	var results := []
	var tasks: Array[int] = []
	for source: Dictionary in sources:
		if abort != null and abort.cancelled(): break
		var part := []
		results.append(part)
		# Missing-asset blocks are cheap and must still exercise the live cutter (issue 3250).
		var reuse: bool = enabled and not source.get("placeholder", false)
		if enabled and sources.size() > 1:
			tasks.append(WorkerThreadPool.add_task(_cut_one.bind(source, abort, reuse, part), true, "board debris hull"))
		else:
			_cut_one(source, abort, reuse, part)
	for task in tasks:
		WorkerThreadPool.wait_for_task_completion(task)
	if abort != null and abort.cancelled(): return []
	var chunks: Array = []
	for part in results:
		chunks.append_array(part)
	return chunks


static func _cut_one(source: Dictionary, abort: DEATH.CutAbort, reuse: bool, out: Array) -> void:
	var box := AABB()
	var first := true
	var surfs: Array = []
	for sd: Dictionary in source.surfs:
		if abort != null and abort.cancelled(): return
		var vertices: PackedVector3Array = sd.xf * sd.arrays[Mesh.ARRAY_VERTEX]
		for p in vertices:
			if first: box = AABB(p, Vector3.ZERO); first = false
			else: box = box.expand(p)
		# _cut copies mat verbatim but drops empty surfaces. Carry the original slot
		# through that filtering, even when several surfaces share the same paint.
		var row := sd.duplicate() if reuse else sd
		if reuse: row.mat = surfs.size()
		surfs.append(row)
	# The death cut digest includes array types, counts and every vertex (including
	# first/middle/last), index, UV, format and exact transform as well as the bounds.
	var key := CACHE.key_for({"debris": VERSION, "faction": source.faction, "box": box, "surfs": surfs}) if reuse else ""
	var pieces := []
	if not key.is_empty():
		_lock.lock()
		pieces = _cache.get(key, [])
		_lock.unlock()
		if pieces.is_empty():
			pieces = _read(key, surfs.size())
			if not pieces.is_empty(): _remember(key, pieces)
	if pieces.is_empty():
		if abort != null and abort.cancelled(): return
		var seeds := PackedVector3Array()
		for j in 4:
			seeds.append(box.position + box.size * Vector3((j + 0.5) / 4.0, 0.5, 0.5))
		for pc in DEATH._cut({"surfs": surfs, "seeds": seeds}, abort):
			if pc.n > 0:
				pc["faction"] = source.faction
				pieces.append(pc)
		if abort != null and abort.cancelled(): return
		if not key.is_empty() and not pieces.is_empty() and CACHE.pure(pieces):
			_remember(key, pieces)
			_write(key, surfs.size(), pieces)
	if not reuse:
		out.append_array(pieces)
		return
	# build_mesh mutates the returned dictionaries. Never lend it the cached copy.
	for pc: Dictionary in pieces.duplicate(true):
		for sd: Dictionary in pc.surfs:
			sd.mat = source.surfs[sd.mat].mat
		out.append(pc)


static func _remember(key: String, pieces: Array) -> void:
	_lock.lock()
	if _cache.size() >= LIMIT and not _cache.has(key):
		_cache.erase(_cache.keys()[0])
	_cache[key] = pieces
	_lock.unlock()


static func _read(key: String, count: int) -> Array:
	var file := FileAccess.open(DIRECTORY + key + ".bin", FileAccess.READ)
	if file == null: return []
	var size := file.get_length()
	if size <= 36 or size > CACHE.MAX_BYTES: return []
	# Check the length and keyed digest before asking Godot to decode any variant.
	var checksum := file.get_buffer(32)
	if file.get_32() != size - 36 or checksum != CACHE._checksum(key, file.get_buffer(size - 36)):
		return []
	file.seek(32)
	var data = file.get_var(false)
	if not data is Dictionary or data.get("version") != VERSION or data.get("count") != count \
			or not data.get("pieces") is Array or not CACHE.pure(data.pieces):
		return []
	for pc in data.pieces:
		if not pc is Dictionary or not CACHE._piece_ok(pc, count): return []
	return data.pieces


static func _write(key: String, count: int, pieces: Array) -> void:
	if DirAccess.make_dir_recursive_absolute(DIRECTORY) != OK: return
	var data := {"version": VERSION, "count": count, "pieces": pieces}
	var bytes := var_to_bytes(data)
	if bytes.size() + 36 > CACHE.MAX_BYTES: return
	var path := DIRECTORY + key + ".bin"
	var temp := "%s.%d.%d.tmp" % [path, OS.get_process_id(), OS.get_thread_caller_id()]
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null: return
	var written := file.store_buffer(CACHE._checksum(key, bytes)) and file.store_var(data, false)
	file.close()
	if not written or DirAccess.rename_absolute(temp, path) != OK:
		DirAccess.remove_absolute(temp)


static func build_mesh(chunk: Dictionary) -> ArrayMesh:
	# Old field wrecks share the combat cut geometry. Only change the new
	# materials on these chunks, never the source ship or a live death effect.
	var faction := String(chunk.get("faction", ""))
	chunk["organic"] = faction == "chorus"
	chunk["cap_kind"] = DEATH.CAP_FLESH if faction == "chorus" else (DEATH.CAP_GLASS if faction == "ithar" else DEATH.CAP_METAL)
	var mesh := DEATH._piece_mesh(chunk, true)
	for si in mesh.get_surface_count():
		var mat := mesh.surface_get_material(si) as ShaderMaterial
		if mat == null:
			continue
		if mat == chunk.get("cap_mat"):
			mat.set_shader_parameter("heat", 0.0)
		elif mat.has_meta("fx_hull_source"):
			mat.set_shader_parameter("fx_power", 0.0)
		else:
			continue
		mat.set_shader_parameter("interior_light", Vector3.ZERO)
		mat.set_shader_parameter("cold_debris", true)
	return mesh
