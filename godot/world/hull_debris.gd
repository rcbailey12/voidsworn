extends RefCounted
# Cut actual loaded battle hull arrays. Preserve source UVs, paint and PBR
# materials, seal every torn edge with the same caps used by death wrecks.
const DEATH := preload("res://fx/fx_death.gd")
const CACHE := DEATH.CUT_CACHE
# The shared cache fingerprints the death cutter. Bump this version when this
# script changes its seed layout, surface slots or piece selection.
const ROUTE := "hull_debris_v4"
const LIMIT := 6
static var _cache := {}   # not GPU: geometry only, including integer source slots in place of materials
static var _lock := Mutex.new()

static func clear_static() -> void:
	_lock.lock()
	_cache.clear()
	_lock.unlock()
	# Issue 4051: join the background disk writer so no thread outlives the cache at quit.
	CACHE.flush()


# Issue 4051: the switch for the cold-load pass 4 board-debris route (parallel rupture, early faction start, shared
# readback, background write). VS_COLD_LOAD4=0 puts back the old serial route for A/B timing; the pieces match either way.
static func cold_load4() -> bool:
	return OS.get_environment("VS_COLD_LOAD4") != "0"


# Issue 4051 item 4: one renderer readback per hull surface. The ship's effects already keep its surfaces (fx_ship.gd
# arrays_of, shared through fx.hull_arrays and the stage surface stock), so the debris cut takes the same arrays rather
# than asking the GPU again. Falls back to a direct readback when the ship has no registered effects.
static func _surface_arrays(ship: Node3D, mi: MeshInstance3D, si: int) -> Array:
	if cold_load4() and mi.mesh is ArrayMesh:
		var fxs: Variant = _fx_ship_of(ship)
		if fxs != null:
			return fxs.arrays_of(mi.mesh as ArrayMesh, si, true)
	return mi.mesh.surface_get_arrays(si)


static func _fx_ship_of(ship: Node3D) -> Variant:
	var fx: Variant = ship.get("fx_clock")
	if not (fx is Node) or not is_instance_valid(fx) or not ("ships" in fx):
		return null
	var ships: Variant = fx.get("ships")
	if not (ships is Dictionary):
		return null
	var fxs: Variant = (ships as Dictionary).get(String(ship.name).trim_prefix("ship_"))
	if fxs == null or not (fxs is Object) or not fxs.has_method("arrays_of") or fxs.get("root") != ship:
		return null
	return fxs


# Issue 4051: whether this ship can stand for its faction in gather (a mesh with a triangle surface), without reading
# anything back. The early per-faction start uses it to keep gather's first-ship-per-faction choice exactly.
static func source_ok(ship: Variant) -> bool:
	if not is_instance_valid(ship):
		return false
	for node in ship.get("meshes"):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null: continue
		for i in mi.mesh.get_surface_count():
			if mi.mesh.surface_get_primitive_type(i) == Mesh.PRIMITIVE_TRIANGLES:
				return true
	return false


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


# Issue 4051: everything gather reads from a ship except the surface arrays themselves (each mesh and surface, its
# drawn material and fitted pose). The early start compares this at the end of the build, and cuts again from a fresh
# gather unless nothing changed, so an early cut is always the cut the old route would have made.
static func source_sig(ship: Variant) -> Array:
	var sig: Array = []
	if not is_instance_valid(ship):
		return sig
	var inv: Variant = null if DEATH.DEATH_VFX.lossless_perf2() else ship.global_transform.affine_inverse()
	for node in ship.get("meshes"):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null: continue
		for i in mi.mesh.get_surface_count():
			if mi.mesh.surface_get_primitive_type(i) != Mesh.PRIMITIVE_TRIANGLES: continue
			sig.append([mi.get_instance_id(), mi.mesh.get_instance_id(), i, mi.get_active_material(i), _mesh_pose(ship, mi, inv),
				mi.mesh.surface_get_format(i)])
	return sig


static func gather(ships: Array) -> Array:
	var sources: Array = []
	var seen := {}
	var fitted := DEATH.DEATH_VFX.lossless_perf2()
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
				surfaces.append({"arrays": _surface_arrays(ship, mi, i), "xf": _mesh_pose(ship, mi, inv),
					"mat": mi.get_active_material(i), "fmt": mi.mesh.surface_get_format(i)})
		if surfaces.is_empty(): continue
		seen[faction] = true
		sources.append({"faction": faction, "surfs": surfaces, "placeholder": ship.get("hull_source") == ""})
	return sources


# Issue 2466: spread the renderer surface readbacks across frames during a sliced battle load.
static func gather_sliced(ships: Array, checkpoint: Callable, budget_us := 12000) -> Array:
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
				surfaces.append({"arrays": _surface_arrays(ship, mi, i), "xf": _mesh_pose(ship, mi, inv),
					"mat": mi.get_active_material(i), "fmt": mi.mesh.surface_get_format(i)})
			if not is_instance_valid(ship):
				break
		if surfaces.is_empty(): continue
		seen[faction] = true
		sources.append({"faction": faction, "surfs": surfaces, "placeholder": ship.get("hull_source") == ""})
	return sources

# Missing-asset blocks are cheap and must still exercise the live cutter (issue 3250).
static func _reuse(source: Dictionary) -> bool:
	return DEATH.DEATH_VFX.lossless_perf2() and not source.get("placeholder", false)


# Issue 4051: one faction's cut on its own, for the early start (world_living.gd begin_ship_debris). The pieces land in
# out exactly as cut() would put that source's part, so the board gets the same chunks in the same order. Its task is
# polled and collected on the main thread, never waited from inside another pool task: Godot returns ERR_BUSY without
# waiting when a task waits on one that may sit lower on its own thread's stack.
static func cut_source(source: Dictionary, abort: DEATH.CutAbort, out: Array) -> void:
	_cut_one(source, abort, _reuse(source), out)


static func cut(sources: Array, abort: DEATH.CutAbort = null) -> Array:
	var chunks: Array = []
	for part in cut_parts(sources, abort):
		chunks.append_array(part)
	return chunks


# Issue 4051: cut()'s pieces kept per source (one array each, in source order), so the board can put early parts in
# their roster places. [] when abandoned.
static func cut_parts(sources: Array, abort: DEATH.CutAbort = null) -> Array:
	var enabled := DEATH.DEATH_VFX.lossless_perf2()
	var results := []
	var tasks: Array[int] = []
	for si in sources.size():
		var source: Dictionary = sources[si]
		if abort != null and abort.cancelled(): break
		var part := []
		results.append(part)
		var reuse := _reuse(source)
		if enabled and sources.size() > 1:
			tasks.append(WorkerThreadPool.add_task(_cut_one.bind(source, abort, reuse, part), true, "board debris hull"))
		else:
			_cut_one(source, abort, reuse, part)
	for task in tasks:
		WorkerThreadPool.wait_for_task_completion(task)
	if abort != null and abort.cancelled(): return []
	return results


static func _cut_one(source: Dictionary, abort: DEATH.CutAbort, reuse: bool, out: Array) -> void:
	var surfs: Array = source.surfs
	var key := ""
	if reuse:
		# Hash all packed attributes in order. Only the key snaps the fitted
		# pose to KEY_SNAP. The cutter uses the original transforms.
		var inputs := []
		for sd: Dictionary in surfs:
			if abort != null and abort.cancelled(): return
			var row := DEATH._key_surf(sd)
			row.mat = inputs.size()
			inputs.append(row)
		var cut_key := {"route": ROUTE, "faction": source.faction, "surfs": inputs}
		if cold_load4():
			# Issue 4051: the export commit left the cache key, so this script's own bytes join it (its seed layout,
			# surface slots and piece choice); ROUTE stays the manual backstop.
			cut_key["script"] = CACHE.file_print("res://world/hull_debris.gd")
		key = CACHE.key_for(cut_key)
	var pieces := []
	if not key.is_empty():
		_lock.lock()
		pieces = _cache.get(key, [])
		_lock.unlock()
		if pieces.is_empty() and CACHE.enabled():
			var entry := CACHE.read(key)
			if entry.get("route") == ROUTE and entry.get("mat_count") == surfs.size():
				pieces = entry.pieces
				_remember(key, pieces)
	if pieces.is_empty():
		if abort != null and abort.cancelled(): return
		var box := AABB()
		var first := true
		var cut_surfs := []
		for sd: Dictionary in surfs:
			if abort != null and abort.cancelled(): return
			var vertices: PackedVector3Array = sd.xf * sd.arrays[Mesh.ARRAY_VERTEX]
			for p in vertices:
				if first: box = AABB(p, Vector3.ZERO); first = false
				else: box = box.expand(p)
			# The cut can drop empty surfaces. Preserve the original paint slot.
			var row := sd.duplicate() if reuse else sd
			if reuse: row.mat = cut_surfs.size()
			cut_surfs.append(row)
		var seeds := PackedVector3Array()
		for j in 4:
			seeds.append(box.position + box.size * Vector3((j + 0.5) / 4.0, 0.5, 0.5))
		# Issue 4051: let the death cutter run this unplanned rupture's surfaces and dense triangle blocks on helper lanes.
		# It merges them in surface and block order, so the pieces match the one-thread cut exactly.
		for pc in DEATH._cut({"surfs": cut_surfs, "seeds": seeds, "parallel_rupture": cold_load4()}, abort):
			if pc.n > 0:
				pc["faction"] = source.faction
				pieces.append(pc)
		if abort != null and abort.cancelled(): return
		if not key.is_empty() and not pieces.is_empty() and CACHE.pure(pieces):
			_remember(key, pieces)
			if CACHE.enabled():
				var payload := {"route": ROUTE, "mat_count": surfs.size(), "pieces": pieces,
					"proxy_surfaces_cut": 0, "cut_usec": 0, "hulls_usec": 0}
				if cold_load4():
					# Issue 4051: pack and write on the background writer, off the battle load's wait.
					CACHE.write_later(key, payload)
				else:
					CACHE.write(key, CACHE.pack(key, payload))
	if not reuse:
		out.append_array(pieces)
		return
	# build_mesh owns the piece and surface dictionaries. Geometry stays shared.
	var mats := surfs.map(func(sd: Dictionary): return sd.mat)
	out.append_array(DEATH._swap_piece_mats(pieces, mats, false))


static func _remember(key: String, pieces: Array) -> void:
	_lock.lock()
	if _cache.size() >= LIMIT and not _cache.has(key):
		_cache.erase(_cache.keys()[0])
	_cache[key] = pieces
	_lock.unlock()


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
