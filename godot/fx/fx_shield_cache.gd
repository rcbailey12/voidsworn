extends RefCounted
## Optional local cache of unposed fitted shield surfaces. The hull and its pose
## still decide the live mesh and hit collider in fx_ship.gd.

const CAGE := preload("res://fx/fx_shield_cage.gd")
const DIRECTORY := "user://shield_skins"
# Bump when the bake or the file layout changes. Old entries are never selected.
const VERSION := "2"
# Issue 4108 (Ship Pipeline V4): offline pre-baked shield cage ArrayMeshes in gen/shields/<code>.res.
const PREBAKE_VER := 1
const PREBAKE_CACHE_LIMIT := 64
const MAX_BYTES := 32 * 1024 * 1024
const MAX_CACHE_BYTES := 128 * 1024 * 1024
# Checks only (issue 3197): true makes every skin a cache miss and writes nothing, so a check sees a cold bake.
static var off := false
static var _prebaked_arrays := {}   # not GPU: prebaked path|stamp|shape -> CPU mesh arrays (PackedVector3Array/PackedInt32Array)


static func prebaked_path_for(hull_res: String, code: String) -> String:
	if hull_res.is_empty() or code.is_empty():
		return ""
	var ships_dir := hull_res.get_base_dir()
	if ships_dir.get_file() != "ships":
		return ""
	return ships_dir.get_base_dir().path_join("shields/%s.res" % code)


static func prebake_tag(shape: String) -> String:
	return "%d|%s" % [PREBAKE_VER, shape]


static func save_prebaked(path: String, mesh_or_arrays: Variant, src_stamp: String, shape: String) -> bool:
	if path.is_empty():
		return false
	var mesh: ArrayMesh = null
	if mesh_or_arrays is ArrayMesh:
		mesh = mesh_or_arrays as ArrayMesh
	elif mesh_or_arrays is Array:
		var arrays := mesh_or_arrays as Array
		if arrays.size() != Mesh.ARRAY_MAX:
			return false
		var built: Array = []
		if finish_shield_geometry(arrays, built).is_empty() or built.is_empty():
			return false
		mesh = built[0] as ArrayMesh
	if mesh == null or mesh.get_surface_count() != 1:
		return false
	var surf := mesh.surface_get_arrays(0)
	if surf.size() != Mesh.ARRAY_MAX:
		return false
	var vertices = surf[Mesh.ARRAY_VERTEX]
	var normals = surf[Mesh.ARRAY_NORMAL]
	var indices = surf[Mesh.ARRAY_INDEX]
	if not (vertices is PackedVector3Array) or not (normals is PackedVector3Array) or not (indices is PackedInt32Array):
		return false
	if vertices.is_empty() or vertices.size() != normals.size() or indices.is_empty() or indices.size() % 3 != 0:
		return false
	var dir_abs := ProjectSettings.globalize_path(path.get_base_dir())
	DirAccess.make_dir_recursive_absolute(dir_abs)
	mesh.set_meta("shield_bake_ver", PREBAKE_VER)
	mesh.set_meta("shield_shape_tag", shape)
	mesh.set_meta("shield_src_stamp", src_stamp)
	var tmp := path.get_base_dir().path_join("tmp_%d_%d_%s" % [OS.get_process_id(), Time.get_ticks_usec(), path.get_file()])
	if ResourceSaver.save(mesh, tmp, 0) != OK:
		if FileAccess.file_exists(tmp):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return false
	var tmp_abs := ProjectSettings.globalize_path(tmp)
	var dst_abs := ProjectSettings.globalize_path(path)
	var bak_path := path + ".bak"
	var bak_abs := ProjectSettings.globalize_path(bak_path)
	var has_bak := false
	if FileAccess.file_exists(path):
		if FileAccess.file_exists(bak_path):
			DirAccess.remove_absolute(bak_abs)
		if DirAccess.rename_absolute(dst_abs, bak_abs) != OK:
			if FileAccess.file_exists(tmp):
				DirAccess.remove_absolute(tmp_abs)
			return false
		has_bak = true
	if DirAccess.rename_absolute(tmp_abs, dst_abs) != OK:
		if has_bak and FileAccess.file_exists(bak_path):
			DirAccess.rename_absolute(bak_abs, dst_abs)
		if FileAccess.file_exists(tmp):
			DirAccess.remove_absolute(tmp_abs)
		return false
	if has_bak and FileAccess.file_exists(bak_path):
		DirAccess.remove_absolute(bak_abs)
	# Evict any stale in-process prebake cache entries for this path.
	var prefix := path + "|"
	for k in _prebaked_arrays.keys():
		if String(k).begins_with(prefix):
			_prebaked_arrays.erase(k)
	return true


static func read_prebaked(path: String, expected_stamp: String, expected_shape: String) -> Array:
	if off or path.is_empty() or expected_shape.is_empty():
		return []
	var cache_key := "%s|%s|%s" % [path, expected_stamp, expected_shape]
	if _prebaked_arrays.has(cache_key):
		var hit: Array = _prebaked_arrays[cache_key]
		_prebaked_arrays.erase(cache_key)
		_prebaked_arrays[cache_key] = hit
		return hit
	if not ResourceLoader.exists(path) and not FileAccess.file_exists(path):
		return []
	var res = ResourceLoader.load(path, "ArrayMesh", ResourceLoader.CACHE_MODE_IGNORE)
	var mesh := res as ArrayMesh
	if mesh == null or mesh.get_surface_count() != 1:
		return []
	if not mesh.has_meta("shield_bake_ver") or int(mesh.get_meta("shield_bake_ver")) != PREBAKE_VER:
		return []
	if not mesh.has_meta("shield_shape_tag") or str(mesh.get_meta("shield_shape_tag")) != expected_shape:
		return []
	if not expected_stamp.is_empty() and (not mesh.has_meta("shield_src_stamp") or str(mesh.get_meta("shield_src_stamp")) != expected_stamp):
		return []
	var raw := mesh.surface_get_arrays(0)
	if raw.size() != Mesh.ARRAY_MAX:
		return []
	var vertices = raw[Mesh.ARRAY_VERTEX]
	var normals = raw[Mesh.ARRAY_NORMAL]
	var indices = raw[Mesh.ARRAY_INDEX]
	if not (vertices is PackedVector3Array) or not (normals is PackedVector3Array) or not (indices is PackedInt32Array):
		return []
	if vertices.is_empty() or vertices.size() != normals.size() or indices.is_empty() or indices.size() % 3 != 0:
		return []
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	out[Mesh.ARRAY_VERTEX] = vertices
	out[Mesh.ARRAY_NORMAL] = normals
	out[Mesh.ARRAY_INDEX] = indices
	if _prebaked_arrays.size() >= PREBAKE_CACHE_LIMIT:
		_prebaked_arrays.erase(_prebaked_arrays.keys()[0])
	_prebaked_arrays[cache_key] = out
	return out


static func clear_prebaked_cache() -> void:
	_prebaked_arrays.clear()


# Issue 4108: shared shield cage/fitted skin geometry baker, kept free of scene/FX preloads
# so build_assets.gd can run headless before Godot's --import step.
static func bake_shield_skin(box: AABB, faces: PackedVector3Array, cage = null) -> Array:
	return finish_shield_geometry(bake_shield_geometry(box, faces, Callable(), cage))


# cage: true bakes the issue 3061 cage, false the old fitted shell, null whichever the setting picks (CAGE.on()).
static func bake_shield_geometry(box: AABB, faces: PackedVector3Array, abort_check: Callable = Callable(), cage = null) -> Array:
	# R303: offset sampled hull surfaces, rather than stretching a sphere from the
	# core. Uniform cells along the whole hull preserve waists and open ring holes.
	# Only the outside of the offset volume is meshed, never interior armour skins.
	# Issue 3061 (R554): the cage is the same offset, further out (CAGE.CLEARANCE), on a coarser grid, with its distance
	# field blurred so the offsets of separate parts merge into one rounded cage, then the mesh smoothed.
	var is_cage: bool = CAGE.on() if cage == null else bool(cage)
	if abort_check.is_valid() and bool(abort_check.call()):
		return []
	var surface := TriangleMesh.new()
	if not surface.create_from_faces(faces):
		return []
	var length := maxf(box.size.x, 0.1)
	var cross_span := maxf(minf(box.size.y, box.size.z), 0.05)
	var step := maxf(length / 128.0, minf(length / 96.0, cross_span / 12.0))
	var gap := maxf(cross_span * 0.08, step * 1.5)
	if is_cage:
		var g := CAGE.grid(box)
		step = g.x
		gap = g.y
	var margin := gap + step * 3.0
	var origin := box.position - Vector3.ONE * margin
	var size := Vector3i((box.size + Vector3.ONE * margin * 2.0) / step) + Vector3i.ONE * 2
	var stride := Vector3i(1, size.x, size.x * size.y)
	var field := PackedFloat32Array()
	field.resize(size.x * size.y * size.z)
	field.fill(pow(gap / step + 2.0, 2.0))
	var sampled := PackedByteArray()
	sampled.resize(field.size())
	# Each sweep visits every intersection, including the inside edge of a ring.
	# The three axes also sample faces edge-on to either of the other two sweeps.
	for axis in 3:
		var u := (axis + 1) % 3
		var v := (axis + 2) % 3
		var direction := Vector3.ZERO
		direction[axis] = 1.0
		for a in size[u]:
			if abort_check.is_valid() and bool(abort_check.call()):
				return []
			for b in size[v]:
				var start := origin
				start[u] += a * step
				start[v] += b * step
				for crossing in 128:
					var hit := surface.intersect_ray(start, direction)
					if hit.is_empty(): break
					var at: Vector3 = hit["position"]
					var p := (at - origin) / step
					var cell := Vector3i(p).clamp(Vector3i.ZERO, size - Vector3i.ONE)
					var sample_i := cell.x + cell.y * stride.y + cell.z * stride.z
					if sampled[sample_i] == 0:
						sampled[sample_i] = 1
						_shield_sample(field, size, stride, p, gap / step + 1.5)
					start = at + direction * step * 0.04
	var threshold := (gap / step) * (gap / step)
	var raw := PackedFloat32Array()
	if is_cage:
		# masts, aerials and barrels the rays slipped between still push the cage out
		for p in CAGE.corner_samples(faces, origin, step, size, stride, sampled):
			_shield_sample(field, size, stride, p, gap / step + 1.5)
		if abort_check.is_valid() and bool(abort_check.call()):
			return []
		raw = CAGE.smooth_field(field, size, stride)
		threshold = gap / step   # the field now holds smoothed linear distances
	# Signed distance to the sampled surface. Flood from empty space, filling only
	# sealed cavities. A ring's through-hole remains connected to outside space.
	for i in field.size():
		if (i & 1023) == 0 and abort_check.is_valid() and bool(abort_check.call()):
			return []
		var value := field[i] - threshold
		# Keep crossings away from exact grid corners, where float rounding can
		# collapse distinct edge vertices into zero-area triangles.
		field[i] = value if absf(value) > 0.001 else (0.001 if value >= 0.0 else -0.001)
	var outside := PackedByteArray()
	outside.resize(field.size())
	var queue := PackedInt32Array([0])
	outside[0] = 1
	var head := 0
	while head < queue.size():
		if (head & 1023) == 0 and abort_check.is_valid() and bool(abort_check.call()):
			return []
		var i := queue[head]
		head += 1
		var cell := Vector3i(i % size.x, (i / size.x) % size.y, i / stride.z)
		for axis in 3:
			for sign_i in [-1, 1]:
				if cell[axis] + sign_i < 0 or cell[axis] + sign_i >= size[axis]: continue
				var j: int = i + stride[axis] * sign_i
				if outside[j] == 0 and field[j] > 0.0:
					outside[j] = 1
					queue.append(j)
	for i in field.size():
		if (i & 1023) == 0 and abort_check.is_valid() and bool(abort_check.call()):
			return []
		if outside[i] == 0 and field[i] > 0.0: field[i] = -threshold
	# Marching tetrahedra share every edge vertex, including cell diagonals. This
	# removes the ambiguous saddle faces that can leave seams at thin hull details.
	var plane := stride.z
	var row := stride.y
	var corners := PackedInt32Array([0, 1, row, row + 1, plane, plane + 1, plane + row, plane + row + 1])
	var cases := _shield_cases(corners)
	var vertices := PackedVector3Array()
	var indices := PackedInt32Array()
	var shared := {}
	var quad := PackedInt32Array([0, 0, 0, 0])
	for z in range(size.z - 1):
		if abort_check.is_valid() and bool(abort_check.call()):
			return []
		for y in range(size.y - 1):
			var start := y * row + z * plane
			for x in range(size.x - 1):
				var base := start + x
				var mask := 0
				for k in 8:
					if field[base + corners[k]] <= 0.0:
						mask |= 1 << k
				for polygon in cases[mask]:
					var edges: Array[Vector2i] = polygon[0]
					for i in edges.size():
						var edge := edges[i]
						quad[i] = _shield_vertex(base + edge.x, base + edge.y, field, size, stride, origin, step, shared, vertices)
					_shield_face(quad[0], quad[1], quad[2], polygon[1], vertices, indices)
					if edges.size() == 4:
						_shield_face(quad[0], quad[2], quad[3], polygon[1], vertices, indices)
	if indices.is_empty():
		return []
	if is_cage:
		if abort_check.is_valid() and bool(abort_check.call()):
			return []
		vertices = CAGE.smooth_mesh(vertices, indices)
		CAGE.push_out(vertices, raw, size, stride, origin, step, gap / step * CAGE.FLOOR)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_INDEX] = indices
	return arrays


static func finish_shield_geometry(arrays: Array, out_mesh: Array = []) -> Array:
	if arrays.is_empty():
		return []
	var raw := ArrayMesh.new()
	raw.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var st := SurfaceTool.new()
	st.create_from(raw, 0)
	st.generate_normals()
	var committed := st.commit()
	if out_mesh != null:
		out_mesh.clear()
		out_mesh.append(committed)
	return committed.surface_get_arrays(0)


static func _shield_cases(offsets: PackedInt32Array) -> Array[Array]:
	# Every cell uses the same six tetrahedra. Keep their edge order and winding
	# while doing the inside/outside classification only once per corner mask.
	var corners := [Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(1, 1, 0),
		Vector3(0, 0, 1), Vector3(1, 0, 1), Vector3(0, 1, 1), Vector3(1, 1, 1)]
	var tetrahedra := [[0, 1, 3, 7], [0, 3, 2, 7], [0, 2, 6, 7], [0, 6, 4, 7], [0, 4, 5, 7], [0, 5, 1, 7]]
	var cases: Array[Array] = []
	for mask in 256:
		var polygons := []
		for tet in tetrahedra:
			var inside: Array[int] = []
			var air: Array[int] = []
			for k in tet:
				if mask & (1 << k):
					inside.append(k)
				else:
					air.append(k)
			if inside.is_empty() or air.is_empty():
				continue
			var outward := Vector3.ZERO
			for k in air:
				outward += corners[k] / air.size()
			for k in inside:
				outward -= corners[k] / inside.size()
			var edges: Array[Vector2i] = []
			if inside.size() == 2:
				edges = [Vector2i(offsets[inside[0]], offsets[air[0]]), Vector2i(offsets[inside[0]], offsets[air[1]]),
					Vector2i(offsets[inside[1]], offsets[air[1]]), Vector2i(offsets[inside[1]], offsets[air[0]])]
			else:
				var one := inside[0] if inside.size() == 1 else air[0]
				for other in (air if inside.size() == 1 else inside):
					edges.append(Vector2i(offsets[one], offsets[other]))
			polygons.append([edges, outward])
		cases.append(polygons)
	return cases


static func _shield_vertex(a: int, b: int, field: PackedFloat32Array, size: Vector3i, stride: Vector3i, origin: Vector3, step: float, shared: Dictionary, vertices: PackedVector3Array) -> int:
	var key := mini(a,b) * field.size() + maxi(a,b)
	if shared.has(key): return shared[key]
	var pa := Vector3(a % size.x, (a / size.x) % size.y, a / stride.z)
	var pb := Vector3(b % size.x, (b / size.x) % size.y, b / stride.z)
	var t := clampf(field[a] / (field[a] - field[b]), 0.0, 1.0)
	var index := vertices.size()
	shared[key] = index
	vertices.append(origin + pa.lerp(pb,t) * step)
	return index


static func _shield_face(a: int, b: int, c: int, outward: Vector3, vertices: PackedVector3Array, indices: PackedInt32Array) -> void:
	# Godot front faces wind clockwise.
	indices.append(a)
	if (vertices[c] - vertices[a]).cross(vertices[b] - vertices[a]).dot(outward) < 0.0:
		indices.append(c)
		indices.append(b)
	else:
		indices.append(b)
		indices.append(c)


static func _shield_sample(field: PackedFloat32Array, size: Vector3i, stride: Vector3i, p: Vector3, reach: float) -> void:
	var lo := Vector3i(p - Vector3.ONE * reach).max(Vector3i.ZERO)
	var hi := (Vector3i(p + Vector3.ONE * reach) + Vector3i.ONE).min(size - Vector3i.ONE)
	for z in range(lo.z, hi.z + 1):
		for y in range(lo.y, hi.y + 1):
			var start := y * stride.y + z * stride.z
			for x in range(lo.x, hi.x + 1):
				var i := start + x
				field[i] = minf(field[i], Vector3(x,y,z).distance_squared_to(p))


# shape: the bake's shape parameters (fx_shield_cage.shape_tag(), issue 3061); "" is the old fitted shell, whose keys stay
# as they were.
static func key_for(box: AABB, faces: PackedVector3Array, shape := "") -> String:
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(var_to_bytes([VERSION, Engine.get_version_info()["string"], box] + ([shape] if shape != "" else [])))
	digest.update(faces.to_byte_array())
	return digest.finish().hex_encode()


static func read_skin(key: String) -> Array:
	if off:
		return []
	var file := FileAccess.open(_path(key), FileAccess.READ)
	if file == null or file.get_length() < 32 or file.get_length() > MAX_BYTES:
		return []
	var checksum := file.get_buffer(32)
	var bytes := file.get_buffer(file.get_length() - 32)
	if checksum != _checksum(key, bytes):
		return []
	var data = bytes_to_var(bytes)
	if not data is Array or data.size() != Mesh.ARRAY_MAX:
		return []
	var vertices = data[Mesh.ARRAY_VERTEX]
	var normals = data[Mesh.ARRAY_NORMAL]
	var indices = data[Mesh.ARRAY_INDEX]
	if not vertices is PackedVector3Array or not normals is PackedVector3Array or not indices is PackedInt32Array:
		return []
	if vertices.is_empty() or vertices.size() != normals.size() or indices.is_empty() or indices.size() % 3 != 0:
		return []
	return data


static func write_skin(key: String, arrays: Array) -> void:
	if off:
		return
	var bytes := var_to_bytes(arrays)
	if bytes.size() + 32 > MAX_BYTES:
		return
	if DirAccess.make_dir_recursive_absolute(DIRECTORY) != OK:
		return
	var path := _path(key)
	var temp := "%s.%d.%d.tmp" % [path, OS.get_process_id(), Time.get_ticks_usec()]
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		return
	var written := file.store_buffer(_checksum(key, bytes)) and file.store_buffer(bytes)
	file.flush()
	file.close()
	if not written or DirAccess.rename_absolute(temp, path) != OK:
		DirAccess.remove_absolute(temp)
		return
	_prune_dir(DIRECTORY, path, MAX_CACHE_BYTES)


static func _prune_dir(directory: String, keep: String, limit: int) -> void:
	var dir := DirAccess.open(directory)
	if dir == null:
		return
	var entries: Array[Array] = []
	var total := 0
	for name in dir.get_files():
		# Only completed entries named by key_for belong to this cache.
		if name.length() != 68 or not name.ends_with(".bin") or not name.get_basename().is_valid_hex_number():
			continue
		var path := directory.path_join(name)
		var size := FileAccess.get_size(path)
		if size <= 0:
			continue
		total += size
		if path != keep:
			entries.append([FileAccess.get_modified_time(path), path, size])
	if total <= limit:
		return
	entries.sort_custom(func(a: Array, b: Array) -> bool:
		return a[1] < b[1] if a[0] == b[0] else a[0] < b[0])
	for entry in entries:
		if total <= limit:
			break
		if DirAccess.remove_absolute(entry[1]) == OK:
			total -= int(entry[2])


static func _path(key: String) -> String:
	return DIRECTORY.path_join(key + ".bin")


static func _checksum(key: String, bytes: PackedByteArray) -> PackedByteArray:
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(key.to_ascii_buffer())
	digest.update(bytes)
	return digest.finish()
