extends RefCounted
# Cut actual loaded battle hull arrays. Preserve source UVs, paint and PBR
# materials, seal every torn edge with the same caps used by death wrecks.
const DEATH := preload("res://fx/fx_death.gd")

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
		sources.append({"faction": faction, "surfs": surfaces})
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
		sources.append({"faction": faction, "surfs": surfaces})
	return sources

static func cut(sources: Array, abort: DEATH.CutAbort = null) -> Array:
	var chunks: Array = []
	for source in sources:
		if abort != null and abort.cancelled():
			return []
		var box := AABB()
		var first := true
		for sd in source.surfs:
			var vertices: PackedVector3Array = sd.xf * sd.arrays[Mesh.ARRAY_VERTEX]
			for p in vertices:
				if first: box = AABB(p, Vector3.ZERO); first = false
				else: box = box.expand(p)
		var seeds := PackedVector3Array()
		for j in 4:
			seeds.append(box.position + box.size * Vector3((j + 0.5) / 4.0, 0.5, 0.5))
		for pc in DEATH._cut({"surfs": source.surfs, "seeds": seeds}, abort):
			if pc.n > 0:
				pc["faction"] = source.faction
				chunks.append(pc)
	return chunks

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
