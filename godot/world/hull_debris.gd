extends RefCounted
# Cut actual loaded battle hull arrays. Preserve source UVs, paint and PBR
# materials, seal every torn edge with the same caps used by death wrecks.
const DEATH := preload("res://fx/fx_death.gd")
const CACHE := DEATH.CUT_CACHE
const FactionIds := preload("res://rules/faction_ids.gd")
const DEAD := preload("res://render/dead_wreck.gd")
# The shared cache fingerprints both this script and the death cutter.
const ROUTE := "hull_debris_v4"
const LIMIT := 6
static var _cache := {}   # not GPU: geometry only, including integer source slots in place of materials
static var _lock := Mutex.new()

static func clear_static() -> void:
	CACHE.flush_writes()
	_lock.lock()
	_cache.clear()
	_lock.unlock()


# Use the fitted hull, before the pivot, rest pose and bob animate it. The
# baseline keeps the ship inverse captured before any sliced readbacks.
static func _mesh_pose(ship: Node3D, mi: MeshInstance3D, inv: Variant) -> Transform3D:
	if inv != null:
		return inv * mi.global_transform
	var hull := ship.get("hull") as Node3D
	if is_instance_valid(hull) and hull.is_ancestor_of(mi) and ship.get("hull_basis") is Basis and ship.get("hull_base") is Vector3:
		var rel := mi.transform
		var parent := mi.get_parent()
		while parent != hull:
			if parent is Node3D:
				rel = parent.transform * rel
			parent = parent.get_parent()
		var base: Vector3 = ship.get("hull_base")
		if OS.get_environment("VS_LOSSLESS_PERF3") != "0":
			var band_y: Variant = ship.get("band_y")
			if (band_y is float or band_y is int) and is_finite(float(band_y)):
				base -= Vector3.UP * float(band_y)
		return Transform3D(ship.get("hull_basis"), base) * rel
	return ship.global_transform.affine_inverse() * mi.global_transform


static func _read_surface(ship: Node3D, mesh: Mesh, si: int, array_reader: Callable) -> Array:
	if array_reader.is_valid() and DEATH.HULL.cold_load4():
		return array_reader.call(ship, mesh, si)
	return mesh.surface_get_arrays(si)


static func gather_one(ship: Node3D, array_reader := Callable()) -> Dictionary:
	if not is_instance_valid(ship):
		return {}
	var fitted := DEATH.DEATH_VFX.lossless_perf2()
	var surfaces: Array = []
	var inv: Variant = null if fitted else ship.global_transform.affine_inverse()
	for node in ship.get("meshes"):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null: continue
		for i in mi.mesh.get_surface_count():
			if mi.mesh.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES: continue
			surfaces.append({"arrays": _read_surface(ship, mi.mesh, i, array_reader), "xf": _mesh_pose(ship, mi, inv),
				"mat": mi.get_active_material(i), "fmt": mi.mesh.surface_get_format(i)})
	if surfaces.is_empty():
		return {}
	return {"faction": str(ship.get("fac")), "surfs": surfaces, "placeholder": ship.get("hull_source") == ""}


static func gather_one_sliced(ship: Node3D, checkpoint: Callable, budget_us := 12000, array_reader := Callable()) -> Dictionary:
	if not is_instance_valid(ship):
		return {}
	var fitted := DEATH.DEATH_VFX.lossless_perf2()
	var surfaces: Array = []
	var inv: Variant = null if fitted else ship.global_transform.affine_inverse()
	var slice_start := Time.get_ticks_usec()
	for node in ship.get("meshes"):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null: continue
		for i in mi.mesh.get_surface_count():
			if mi.mesh.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES: continue
			if checkpoint.is_valid() and Time.get_ticks_usec() - slice_start >= budget_us:
				if not await checkpoint.call():
					return {}
				slice_start = Time.get_ticks_usec()
				if not is_instance_valid(ship) or not is_instance_valid(mi) or mi.mesh == null or i >= mi.mesh.get_surface_count():
					break
			surfaces.append({"arrays": _read_surface(ship, mi.mesh, i, array_reader), "xf": _mesh_pose(ship, mi, inv),
				"mat": mi.get_active_material(i), "fmt": mi.mesh.surface_get_format(i)})
		if not is_instance_valid(ship):
			return {}
	if surfaces.is_empty():
		return {}
	return {"faction": str(ship.get("fac")), "surfs": surfaces, "placeholder": ship.get("hull_source") == ""}


static func gather(ships: Array, array_reader := Callable()) -> Array:
	var sources: Array = []
	var seen := {}
	for ship in ships:
		if not is_instance_valid(ship): continue
		var faction := str(ship.get("fac"))
		if seen.has(faction): continue
		var source := gather_one(ship, array_reader)
		if source.is_empty(): continue
		seen[faction] = true
		sources.append(source)
	return sources


# Issue 2466: spread the renderer surface readbacks across frames during a sliced battle load.
static func gather_sliced(ships: Array, checkpoint: Callable, budget_us := 12000, array_reader := Callable()) -> Array:
	var sources: Array = []
	var seen := {}
	var fitted := DEATH.DEATH_VFX.lossless_perf2()
	var slice_start := Time.get_ticks_usec()
	for ship in ships:
		if not is_instance_valid(ship): continue
		var faction := str(ship.get("fac"))
		if seen.has(faction): continue
		var surfaces: Array = []
		var inv: Variant = null if fitted else ship.global_transform.affine_inverse()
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
				surfaces.append({"arrays": _read_surface(ship, mi.mesh, i, array_reader), "xf": _mesh_pose(ship, mi, inv),
					"mat": mi.get_active_material(i), "fmt": mi.mesh.surface_get_format(i)})
			if not is_instance_valid(ship):
				break
		if surfaces.is_empty(): continue
		seen[faction] = true
		sources.append({"faction": faction, "surfs": surfaces, "placeholder": ship.get("hull_source") == ""})
	return sources

static func cut_source(source: Dictionary, abort: DEATH.CutAbort = null, share_lanes := false) -> Array:
	var enabled := DEATH.DEATH_VFX.lossless_perf2()
	var out: Array = []
	var reuse: bool = enabled and not bool(source.get("placeholder", false))
	_cut_one(source, abort, reuse, out, share_lanes)
	if not is_same(abort, null) and abort.cancelled():
		return []
	return out


static func cut(sources: Array, abort: DEATH.CutAbort = null) -> Array:
	var enabled := DEATH.DEATH_VFX.lossless_perf2()
	var results: Array[Array] = []
	for source in sources:
		results.append([])
	var multi := enabled and sources.size() > 1 and not DEATH.cut_serial
	var pass4 := CACHE.pass4_enabled()
	var parallel := multi and pass4 and WorkerThreadPool.get_caller_task_id() >= 0
	var run := func(i: int) -> void:
		if not is_same(abort, null) and abort.cancelled():
			return
		var source: Dictionary = sources[i]
		# Missing-asset blocks still exercise the live cutter (issue 3250).
		var reuse := enabled and not bool(source.get("placeholder", false))
		_cut_one(source, abort, reuse, results[i], parallel)
	if parallel:
		DEATH.run_load_batch(run, sources.size(), "board debris hull")
	elif multi and not pass4 and Thread.is_main_thread():
		# Baseline joins one high-priority task per source. Never join child tasks from a pool worker.
		var tasks: Array[int] = []
		for i in sources.size():
			if not is_same(abort, null) and abort.cancelled(): break
			tasks.append(WorkerThreadPool.add_task(run.bind(i), true, "board debris hull"))
		for task in tasks:
			WorkerThreadPool.wait_for_task_completion(task)
	else:
		for i in sources.size():
			run.call(i)
	if not is_same(abort, null) and abort.cancelled(): return []
	var chunks: Array = []
	for part in results:
		chunks.append_array(part)
	return chunks


static func _cut_one(source: Dictionary, abort: DEATH.CutAbort, reuse: bool, out: Array, share_lanes := false) -> void:
	var surfs: Array = source["surfs"]
	var faction: String = source["faction"]
	var key := ""
	if reuse:
		# Hash all packed attributes in order. Only the key snaps the fitted
		# pose to KEY_SNAP. The cutter uses the original transforms.
		var inputs := []
		for sd: Dictionary in surfs:
			if not is_same(abort, null) and abort.cancelled(): return
			var row := DEATH._key_surf(sd)
			row["mat"] = inputs.size()
			inputs.append(row)
		var key_in := {"route": ROUTE, "faction": FactionIds.stem(faction), "surfs": inputs}   # R590: stem key
		for field: String in ["seeds", "warp"]:   # only when the source sets them, so every older key still hits
			if source.has(field): key_in[field] = source[field]
		key = CACHE.key_for(key_in)
	var pieces := []
	if not key.is_empty():
		_lock.lock()
		pieces = _cache.get(key, [])
		_lock.unlock()
		if pieces.is_empty() and CACHE.enabled():
			var entry := CACHE.read(key)
			if str(entry.get("route", "")) == ROUTE and int(entry.get("mat_count", -1)) == surfs.size():
				pieces = entry["pieces"]
				_remember(key, pieces)
	if pieces.is_empty():
		if not is_same(abort, null) and abort.cancelled(): return
		var box := AABB()
		var first := true
		var cut_surfs := []
		for sd: Dictionary in surfs:
			if not is_same(abort, null) and abort.cancelled(): return
			var sd_xf: Transform3D = sd["xf"]
			var sd_arrays: Array = sd["arrays"]
			var sd_verts: PackedVector3Array = sd_arrays[Mesh.ARRAY_VERTEX]
			var vertices: PackedVector3Array = sd_xf * sd_verts
			for p in vertices:
				if first: box = AABB(p, Vector3.ZERO); first = false
				else: box = box.expand(p)
			# The cut can drop empty surfaces. Preserve the original paint slot.
			var row: Dictionary = sd.duplicate() if reuse else sd
			if reuse: row["mat"] = cut_surfs.size()
			cut_surfs.append(row)
		# Issue 4136: a source may place its own pieces ("seeds", as shares of the hull's box) and tear them along waved
		# lines ("warp", DEATH._waves), so a big hulk breaks into uneven chunks (RULEBOOK 6.5).
		var shares: PackedVector3Array = source.get("seeds", PackedVector3Array())
		if shares.is_empty():
			for j in 4:
				shares.append(Vector3((float(j) + 0.5) / 4.0, 0.5, 0.5))
		var seeds := PackedVector3Array()
		for share: Vector3 in shares:
			seeds.append(box.position + box.size * share)
		for pc: Dictionary in DEATH._cut({"surfs": cut_surfs, "seeds": seeds, "warp": source.get("warp", [])}, abort, share_lanes):
			if int(pc["n"]) > 0:
				pc["faction"] = faction
				pieces.append(pc)
		if not is_same(abort, null) and abort.cancelled(): return
		if not key.is_empty() and not pieces.is_empty() and CACHE.pure(pieces):
			var payload := {}
			if CACHE.enabled():
				payload = {"route": ROUTE, "mat_count": surfs.size(), "pieces": pieces,
					"proxy_surfaces_cut": 0, "cut_usec": 0, "hulls_usec": 0}
			var background := not payload.is_empty() and CACHE.pass4_enabled()
			if not payload.is_empty() and not background:
				CACHE.write(key, CACHE.pack(key, payload))
			_remember(key, pieces)
			if background:
				CACHE.write_async(key, payload)
	if not reuse:
		out.append_array(pieces)
		return
	# build_mesh owns the piece and surface dictionaries. Geometry stays shared.
	var mats := surfs.map(func(sd: Dictionary): return sd["mat"])
	out.append_array(DEATH._swap_piece_mats(pieces, mats, false))


static func _remember(key: String, pieces: Array) -> void:
	_lock.lock()
	if _cache.size() >= LIMIT and not _cache.has(key):
		_cache.erase(_cache.keys()[0])
	_cache[key] = pieces
	_lock.unlock()


# `band` is the paint's luminance band (DEAD.SCRAP_BAND for the field's small chunks). A chunk cut from a hulk that is
# already dimmed passes `dim` 1.
static func build_mesh(chunk: Dictionary, band := DEAD.SCRAP_BAND, dim := DEAD.DEAD_DIM) -> ArrayMesh:
	# Old field wrecks share the combat cut geometry. Only change the new
	# materials on these chunks, never the source ship or a live death effect.
	var faction := String(chunk.get("faction", ""))
	chunk["organic"] = faction == "chorus"
	chunk["cap_kind"] = DEATH.CAP_FLESH if faction == "chorus" else (DEATH.CAP_GLASS if faction == "glasswrights" else DEATH.CAP_METAL)
	var mesh := DEATH._piece_mesh(chunk, true)
	for si in mesh.get_surface_count():
		var mat := mesh.surface_get_material(si)
		if mat != null and mat == chunk.get("cap_mat"):   # the torn face, made just now for this chunk alone
			mat.set_shader_parameter("heat", 0.0)
			mat.set_shader_parameter("interior_light", Vector3.ZERO)
			DEAD.chill(mat, faction, band)
			continue
		# Issue 4136: an inside surface still wears the live ship's own material here, lamps and all. Every surface gets
		# a cold copy, so none of that light reaches the debris and the ship keeps its own.
		var src: Material = mat.get_meta("fx_hull_source") if mat != null and mat.has_meta("fx_hull_source") else mat
		var dead := DEAD.cold_shared(mat, faction, band, 1.0 if DEAD.is_dead_material(src) else dim)
		if dead is ShaderMaterial:
			dead.set_shader_parameter("fx_power", 0.0)
			dead.set_shader_parameter("interior_light", Vector3.ZERO)
		if dead.has_meta("fx_hull_source"):
			dead.set_meta("fx_hull_source", DEAD.cold_shared(src, faction, band, dim))
		mesh.surface_set_material(si, dead)
	return mesh
