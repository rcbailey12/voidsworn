extends RefCounted
## Issue 3990. Only the immutable, pre-upload result of a pristine cover cut.
## Workers exchange packed arrays and material slots. The current battle supplies paint and plan.

const DIRECTORY := "user://death_cuts"
const VERSION := 1
const MAX_BYTES := 64 * 1024 * 1024
const MAX_CACHE_BYTES := 512 * 1024 * 1024
static var off := false   # not GPU: cold bake switch
static var directory := DIRECTORY   # not GPU: tests use a private scratch directory
static var _algorithm := ""   # not GPU: digest of the cutter scripts
static var _publish := Mutex.new()


# Called on main before submitting any work. Exported projects can carry compiled scripts.
static func algorithm() -> String:
	if _algorithm.is_empty():
		var hashes := PackedStringArray()
		for path: String in ["res://fx/fx_death.gd", "res://fx/fx_destruct_proxy.gd", "res://fx/layers/pilot.gd"]:
			if not FileAccess.file_exists(path):
				var remap := ConfigFile.new()
				if FileAccess.file_exists(path + ".remap") and remap.load(path + ".remap") == OK:
					path = remap.get_value("remap", "path", path + "c")
				else:
					path += "c"
			var hash_text := FileAccess.get_sha256(path)
			if hash_text.is_empty(): return ""
			hashes.append(hash_text)
		_algorithm = str([Engine.get_version_info()["string"], hashes]).sha256_text()
	return _algorithm


static func key_for(snapshot: Array) -> String:
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(var_to_bytes(VERSION))
	# The surface arrays in the snapshot include the actual vertex, attribute and index bytes.
	digest.update(var_to_bytes(snapshot))
	return digest.finish().hex_encode()


static func _checksum(key: String, bytes: PackedByteArray) -> PackedByteArray:
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(key.to_ascii_buffer())
	digest.update(bytes)
	return digest.finish()


static func read_cut(key: String, inputs: Dictionary, mat_count: int) -> Dictionary:
	if off:
		return {}
	var file := FileAccess.open(directory.path_join(key + ".bin"), FileAccess.READ)
	if not is_instance_valid(file):
		return {}
	var size := file.get_length()
	if size <= 32 or size > MAX_BYTES:
		return {}
	var checksum := file.get_buffer(32)
	var bytes := file.get_buffer(size - 32)
	file.close()
	if bytes.size() != size - 32 or checksum != _checksum(key, bytes):
		return {}
	if bytes.size() < 8 or bytes.decode_u32(0) != TYPE_DICTIONARY or bytes.decode_u32(4) != 3:
		return {}
	var decoded: Variant = bytes_to_var(bytes)
	if not decoded is Dictionary:
		return {}
	var entry: Dictionary = decoded
	if entry.size() != 3 or not entry.get("version") is int or int(entry.version) != VERSION or not entry.get("pieces") is Array:
		return {}
	if not entry.get("proxy") is int or int(entry.proxy) < 0 or int(entry.proxy) > (inputs.surfs as Array).size():
		return {}
	var pieces: Array = entry.pieces
	var plan: Dictionary = inputs.plan
	var count := (inputs.seeds as PackedVector3Array).size() if plan.is_empty() else int(plan.n_main) + int(plan.n_frag)
	if pieces.is_empty() or pieces.size() != count:
		return {}
	for value: Variant in pieces:
		if not value is Dictionary or not _piece_ok(value, inputs, mat_count):
			return {}
		var pc: Dictionary = value
		pc.plan = plan
		pc.scorch = plan.get("scorch", [])
	return entry


# Allow only the fields produced by _blank_pieces, _cut_surface, seals and _piece_hulls.
const PIECE_TYPES := {
	"surfs": TYPE_ARRAY, "pts": TYPE_PACKED_VECTOR3_ARRAY, "edge": TYPE_PACKED_VECTOR3_ARRAY,
	"n": TYPE_INT, "organic": TYPE_BOOL, "cap_kind": TYPE_INT, "ragged": TYPE_BOOL, "frag": TYPE_BOOL,
	"authored": TYPE_BOOL, "faction": TYPE_STRING, "L": TYPE_FLOAT, "cen": TYPE_VECTOR3,
	"hull": TYPE_PACKED_VECTOR3_ARRAY, "reach": TYPE_FLOAT, "reach_usec": TYPE_INT,
	"wreck_skin": TYPE_FLOAT, "cut_uv_scale": TYPE_FLOAT, "section_scale": TYPE_FLOAT,
	"boundary_edges": TYPE_INT, "rim_loops": TYPE_INT, "cap_loops": TYPE_INT, "cap_fallbacks": TYPE_INT,
	"cap": TYPE_ARRAY, "lip": TYPE_PACKED_VECTOR3_ARRAY, "sec_sites": TYPE_PACKED_VECTOR3_ARRAY,
	"tell_edges": TYPE_PACKED_VECTOR3_ARRAY, "tell_arrays": TYPE_ARRAY,
}
const SURFACE_TYPES := {
	"arrays": TYPE_ARRAY, "mat": TYPE_INT, "interior": TYPE_BOOL, "fmt": TYPE_INT, "tur": TYPE_INT,
	"skin": TYPE_BOOL, "room_finish": TYPE_BOOL, "kit_detail": TYPE_BOOL, "fixture_lens": TYPE_BOOL,
	"source_slot": TYPE_VECTOR2I, "source_pose": TYPE_TRANSFORM3D,
}


static func _fields_ok(row: Dictionary, types: Dictionary, required: Array) -> bool:
	if not row.has_all(required):
		return false
	for name: Variant in row:
		if not name is String or typeof(row[name]) != int(types.get(name, -1)):
			return false
	return true


static func _piece_ok(pc: Dictionary, inputs: Dictionary, mat_count: int) -> bool:
	if not _fields_ok(pc, PIECE_TYPES, ["surfs", "pts", "edge", "n", "organic", "cap_kind", "ragged",
			"frag", "authored", "faction", "L", "cen", "hull", "reach"]):
		return false
	if str(pc.faction) != str(inputs.faction) or float(pc.L) != float(inputs.L) or int(pc.n) < 0 \
			or bool(pc.organic) != bool(inputs.organic) or bool(pc.authored) != bool(inputs.authored) \
			or bool(pc.ragged) != bool(inputs.ragged) or int(pc.cap_kind) != int(inputs.cap_kind) \
			or not (pc.cen as Vector3).is_finite() or not is_finite(float(pc.reach)):
		return false
	if pc.has("cap") and not _mesh_ok(pc.cap, false):
		return false
	if pc.has("tell_edges") != pc.has("tell_arrays"):
		return false
	if pc.has("tell_arrays"):
		var tell: Array = pc.tell_arrays
		if (pc.tell_edges as PackedVector3Array).size() % 2 != 0 or (not tell.is_empty() and not _mesh_ok(tell, true)):
			return false
	for value: Variant in pc.surfs:
		if not value is Dictionary:
			return false
		var sd: Dictionary = value
		if not _fields_ok(sd, SURFACE_TYPES, ["arrays", "mat", "interior", "fmt", "tur", "skin"]):
			return false
		if int(sd.mat) < 0 or int(sd.mat) >= mat_count or not _mesh_ok(sd.arrays, true):
			return false
		if sd.has("source_slot") != sd.has("source_pose"):
			return false
		if sd.has("source_slot"):
			var slot: Vector2i = sd.source_slot
			if slot.x < 0 or slot.y < 0 or not (sd.source_pose as Transform3D).is_finite():
				return false
	return true


static func _mesh_ok(arrays: Array, indexed: bool) -> bool:
	if arrays.size() != Mesh.ARRAY_MAX or not arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:
		return false
	var count := (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	if count == 0 or (not indexed and count % 3 != 0):
		return false
	for point: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
		if not point.is_finite(): return false
	for i in range(1, Mesh.ARRAY_MAX):
		var a: Variant = arrays[i]
		if is_same(a, null):
			if i == Mesh.ARRAY_INDEX and indexed:
				return false
			continue
		match i:
			Mesh.ARRAY_NORMAL:
				if not a is PackedVector3Array or (a as PackedVector3Array).size() != count: return false
			Mesh.ARRAY_TANGENT:
				if not a is PackedFloat32Array or (a as PackedFloat32Array).size() != 4 * count: return false
			Mesh.ARRAY_COLOR:
				if not a is PackedColorArray or (a as PackedColorArray).size() != count: return false
			Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2:
				if not a is PackedVector2Array or (a as PackedVector2Array).size() != count: return false
			Mesh.ARRAY_INDEX:
				if not indexed or not a is PackedInt32Array: return false
				var indices: PackedInt32Array = a
				if indices.is_empty() or indices.size() % 3 != 0: return false
				for index: int in indices:
					if index < 0 or index >= count: return false
			_:
				return false
	return true


# The caller already copied each piece and replaced its materials with slots.
static func write_cut(key: String, pieces: Array, proxy: int) -> void:
	if off or pieces.is_empty():
		return
	for pc: Dictionary in pieces:
		pc.erase("plan")
		pc.erase("scorch")
	var bytes := var_to_bytes({"version": VERSION, "pieces": pieces, "proxy": proxy})
	if bytes.size() + 32 > MAX_BYTES or DirAccess.make_dir_recursive_absolute(directory) != OK:
		return
	var path := directory.path_join(key + ".bin")
	var temp := "%s.%d.%d.tmp" % [path, OS.get_process_id(), OS.get_thread_caller_id()]
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if not is_instance_valid(file):
		return
	var written := file.store_buffer(_checksum(key, bytes)) and file.store_buffer(bytes)
	file.flush()
	written = written and file.get_error() == OK and file.get_length() == bytes.size() + 32
	file.close()
	# Each worker writes independently. Serialize only replacement and oldest-first eviction.
	_publish.lock()
	if not written or DirAccess.rename_absolute(temp, path) != OK:
		DirAccess.remove_absolute(temp)
	else:
		_prune_dir(directory, path, MAX_CACHE_BYTES)
	_publish.unlock()


static func _prune_dir(folder: String, keep: String, limit: int) -> void:
	var dir := DirAccess.open(folder)
	if not is_instance_valid(dir):
		return
	var entries: Array[Array] = []
	var total := 0
	for name in dir.get_files():
		if name.length() != 68 or not name.ends_with(".bin") or not name.get_basename().is_valid_hex_number() or dir.is_link(name):
			continue
		var path := folder.path_join(name)
		var size := FileAccess.get_size(path)
		if size <= 0: continue
		total += size
		if path != keep:
			entries.append([FileAccess.get_modified_time(path), path, size])
	if total <= limit: return
	entries.sort_custom(func(a: Array, b: Array) -> bool:
		return str(a[1]) < str(b[1]) if int(a[0]) == int(b[0]) else int(a[0]) < int(b[0]))
	for entry in entries:
		if total <= limit: break
		if DirAccess.remove_absolute(entry[1]) == OK:
			total -= int(entry[2])
