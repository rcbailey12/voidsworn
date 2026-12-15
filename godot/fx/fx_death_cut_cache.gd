extends RefCounted
## Issue 3990 (Moonshot Phase 2, Lane 1): the load cover's pristine death cuts, kept on disk between launches, so a fresh
## game's first battle takes each hull's cut from the last launch instead of cutting it again. fx_death.gd's session store
## (issue 3038) still serves repeats inside one launch; this is the layer under it, with fx_shield_cache.gd's contract: a
## SHA-256 key over everything the cut reads, a keyed checksum, size caps with oldest-first eviction, atomic writes and an
## off switch for checks. It runs on the cut worker (fx_death.gd _run_cut), never on the main thread, so hashing a hull's
## geometry costs a frame nothing. It holds plain data only: the pieces name their materials by index (fx_death.gd
## _swap_piece_mats) and anything with an Object, RID or Callable in it is never written or keyed.

const DIRECTORY := "user://death_cuts"
# Bump when the cut, the pieces' layout or this file's layout changes. The cut scripts' own bytes and an export's commit
# are in every key too (code_print), so an edited cut or a new build misses on its own; this is the manual backstop.
const VERSION := "1"
const MAX_BYTES := 96 * 1024 * 1024          # one entry (the 4K capitals' pieces run to tens of MB)
const MAX_CACHE_BYTES := 768 * 1024 * 1024   # the whole folder; the oldest entries go first
# Every file the cut runs: fx_death.gd and the scripts it preloads (fx/test/death_cut_disk_3990_check.gd holds this list
# to fx_death.gd's preloads), and this file.
const CODE := ["res://fx/fx_death.gd", "res://fx/fx_death_cut_cache.gd", "res://fx/fx_shaders.gd", "res://fx/fx_layers.gd",
	"res://fx/fx_pool.gd", "res://fx/fx_hull.gd", "res://render/hull_table.gd", "res://fx/fx_breach.gd",
	"res://fx/fx_wounds_flag.gd", "res://fx/faction_look.gd", "res://fx/fx_damage_plume.gd", "res://fx/weapon_weight.gd",
	"res://fx/layers/debris.gd", "res://fx/fx_death_beats.gd", "res://fx/fx_destruct_labels.gd", "res://fx/layers/rupture.gd",
	"res://fx/layers/pilot.gd", "res://fx/layers/meridian.gd", "res://fx/fx_fragments.gd", "res://fx/fx_destruct_proxy.gd",
	"res://fx/fx_death_vfx.gd"]
const BUILD_INFO := "res://build_info.json"

# Checks only (as fx_shield_cache.gd off, issue 3197): true makes every cut a miss and reads and writes nothing, so a
# check sees a cold cut. VS_DEATH_CUT_DISK=0 does the same for a whole run (the PC load clock's before).
static var off := false
static var directory := DIRECTORY   # not GPU: a folder path; checks point it at a scratch folder
static var file_limit := MAX_BYTES   # not GPU: a byte count; checks lower it
static var cache_limit := MAX_CACHE_BYTES   # not GPU: a byte count; checks lower it
static var version := VERSION   # not GPU: text; checks bump it to prove an older entry misses
static var _code_print := ""   # not GPU: the cut code's fingerprint, made once
static var _code_done := false   # not GPU: a flag
static var _code_lock := Mutex.new()   # not GPU: a lock
static var _write_lock := Mutex.new()   # not GPU: a lock (one writer and pruner at a time in this process)
static var _count_lock := Mutex.new()   # not GPU: a lock
static var _counts := {"reads": 0, "hits": 0, "misses": 0, "rejects": 0, "writes": 0, "unkeyed": 0, "cold": 0}   # not GPU: counts for checks and the load clock


static func enabled() -> bool:
	return not off and OS.get_environment("VS_DEATH_CUT_DISK") != "0"


static func count(name: String) -> int:
	_count_lock.lock()
	var n := int(_counts.get(name, 0))
	_count_lock.unlock()
	return n


static func note(name: String) -> void:
	_count_lock.lock()
	_counts[name] = int(_counts.get(name, 0)) + 1
	_count_lock.unlock()


static func reset_counts() -> void:
	_count_lock.lock()
	for k in _counts:
		_counts[k] = 0
	_count_lock.unlock()


# The cut code as built: the bytes of every CODE script (.gd in the editor; in an export the file its .remap names, or
# the .gdc beside it) and an export's commit (res://build_info.json, as battle_api.gd snapshot_fingerprint does), made
# once. "" turns the disk off for the launch.
static func code_print() -> String:
	_code_lock.lock()
	if not _code_done:
		_code_done = true
		var digest := HashingContext.new()
		digest.start(HashingContext.HASH_SHA256)
		var found := 0
		for p: String in CODE:
			var path := script_file(p)
			if path.is_empty():
				continue
			var bytes := FileAccess.get_file_as_bytes(path)
			digest.update(var_to_bytes([path, bytes.size()]))
			if not bytes.is_empty():
				digest.update(bytes)
			found += 1
		if FileAccess.file_exists(BUILD_INFO):
			var info = JSON.parse_string(FileAccess.get_file_as_string(BUILD_INFO))
			if info is Dictionary:
				digest.update(var_to_bytes([str(info.get("commit", "")), str(info.get("source_diff_sha256", ""))]))
		_code_print = digest.finish().hex_encode() if found > 0 else ""
	var out := _code_print
	_code_lock.unlock()
	return out


# The file one CODE script is built as, or "" when there is none: the .gd itself in the editor; in an export the file
# its .remap names (an export can keep only "<script>.gd.remap" pointing at a compiled copy elsewhere, Arm B on issue
# 3990), else the .gdc beside it.
static func script_file(p: String) -> String:
	if FileAccess.file_exists(p):
		return p
	var remap := p + ".remap"
	if FileAccess.file_exists(remap):
		var cfg := ConfigFile.new()
		if cfg.load(remap) == OK:
			var to := str(cfg.get_value("remap", "path", ""))
			if not to.is_empty() and FileAccess.file_exists(to):
				return to
	var gdc := p.get_basename() + ".gdc"
	return gdc if FileAccess.file_exists(gdc) else ""


# The key for one cut: VERSION, the engine, the cut code and every input the cut reads, as fx_death.gd _cut_key gives
# them (the hull's surface arrays and snapped poses, seeds, plan, warp, faction, L, cause, seams and samples, and which
# surfaces share a material). "" when any of it is not plain data (a live wound, say): such a cut never touches the disk.
static func key_for(cut_key: Dictionary) -> String:
	var code := code_print()
	if code.is_empty():
		return ""
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(var_to_bytes([version, Engine.get_version_info()["string"], code]))
	if not _feed(digest, cut_key):
		note("unkeyed")
		return ""
	return digest.finish().hex_encode()


# Streams a value into the digest, typed and sized, packed arrays as their raw bytes (no whole copy of the geometry).
# False on anything that is not plain data.
static func _feed(digest: HashingContext, v: Variant) -> bool:
	var t := typeof(v)
	match t:
		TYPE_ARRAY:
			var a: Array = v
			digest.update(var_to_bytes([t, a.size(), a.get_typed_builtin()]))
			for e in a:
				if not _feed(digest, e):
					return false
		TYPE_DICTIONARY:
			var d: Dictionary = v
			digest.update(var_to_bytes([t, d.size(), d.get_typed_key_builtin(), d.get_typed_value_builtin()]))
			for k in d:
				if not _feed(digest, k) or not _feed(digest, d[k]):
					return false
		TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_FLOAT32_ARRAY, \
				TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_VECTOR2_ARRAY, TYPE_PACKED_VECTOR3_ARRAY, TYPE_PACKED_COLOR_ARRAY, \
				TYPE_PACKED_VECTOR4_ARRAY:
			var bytes: PackedByteArray = v if t == TYPE_PACKED_BYTE_ARRAY else v.to_byte_array()
			digest.update(var_to_bytes([t, bytes.size()]))
			if not bytes.is_empty():
				digest.update(bytes)
		TYPE_OBJECT, TYPE_RID, TYPE_CALLABLE, TYPE_SIGNAL:
			return false
		_:
			digest.update(var_to_bytes(v))
	return true


# True when the value holds plain data only (no Object, RID, Callable or Signal anywhere in it).
static func pure(v: Variant) -> bool:
	match typeof(v):
		TYPE_ARRAY:
			for e in (v as Array):
				if not pure(e):
					return false
		TYPE_DICTIONARY:
			var d: Dictionary = v
			for k in d:
				if not pure(k) or not pure(d[k]):
					return false
		TYPE_OBJECT, TYPE_RID, TYPE_CALLABLE, TYPE_SIGNAL:
			return false
	return true


# The entry's bytes, made on the cut worker before the pieces are published (nothing else reads them yet). Empty when
# the payload is not plain data or is over the per-file cap: such a cut stays in the session store only.
static func pack(key: String, payload: Dictionary) -> PackedByteArray:
	if key.length() != 64 or not valid_payload(payload):
		return PackedByteArray()
	var bytes := var_to_bytes([version, key, payload])
	if bytes.size() + 32 > file_limit:
		return PackedByteArray()
	return bytes


# Writes one packed entry: a temp file renamed into place (never a half-written entry under a key), then the folder is
# held under its cap. False when nothing was written.
static func write(key: String, bytes: PackedByteArray) -> bool:
	if not enabled() or key.length() != 64 or bytes.is_empty() or bytes.size() + 32 > file_limit:
		return false
	_write_lock.lock()
	var ok := _write_locked(key, bytes)
	_write_lock.unlock()
	if ok:
		note("writes")
	return ok


static func _write_locked(key: String, bytes: PackedByteArray) -> bool:
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		return false
	var path := _path(key)
	# The process, the writing thread and the clock: no two writers ever share a temp name (Arm B on issue 3990).
	var temp := "%s.%d.%d.%d.tmp" % [path, OS.get_process_id(), OS.get_thread_caller_id(), Time.get_ticks_usec()]
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if file == null:
		return false
	var written := file.store_buffer(_checksum(key, bytes)) and file.store_buffer(bytes)
	file.flush()
	# A full disk or a short write is caught here, before the rename could publish a partial entry under the key.
	written = written and file.get_error() == OK and file.get_length() == bytes.size() + 32
	file.close()
	if not written or DirAccess.rename_absolute(temp, path) != OK:
		DirAccess.remove_absolute(temp)
		return false
	prune(path)
	return true


# The payload written for this key, or {} (a miss) when there is none or it fails any check: size, checksum, version,
# key or shape. Never an error line: a bad entry is a miss, and the cut runs as it would have with no disk at all.
static func read(key: String) -> Dictionary:
	if not enabled() or key.length() != 64:
		return {}
	note("reads")
	var path := _path(key)
	if not FileAccess.file_exists(path):
		note("misses")
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		note("misses")
		return {}
	var length := file.get_length()
	if length <= 32 or length > file_limit:
		file.close()
		note("rejects")
		return {}
	var checksum := file.get_buffer(32)
	var bytes := file.get_buffer(length - 32)
	file.close()
	if checksum.size() != 32 or bytes.size() != length - 32 or checksum != _checksum(key, bytes):
		note("rejects")
		return {}
	var data = bytes_to_var(bytes)
	if not data is Array or (data as Array).size() != 3 or typeof(data[0]) != TYPE_STRING or data[0] != version \
			or typeof(data[1]) != TYPE_STRING or data[1] != key or not data[2] is Dictionary or not valid_payload(data[2]):
		note("rejects")
		return {}
	note("hits")
	return data[2]


# The shape fx_death.gd needs back: pieces whose surfaces carry triangle arrays fit to upload and a material index
# inside mat_count, the split route and the cut's own numbers, all plain data. The checksum already proves the bytes
# are the ones written; this proves they still make a mesh the engine takes (Arm B on issue 3990): every point finite,
# every attribute array one entry per vertex, every triangle index inside the vertex list. A bad entry is a miss.
static func valid_payload(p: Dictionary) -> bool:
	if not (p.get("pieces") is Array) or (p["pieces"] as Array).is_empty() or typeof(p.get("route")) != TYPE_STRING \
			or typeof(p.get("mat_count")) != TYPE_INT or typeof(p.get("proxy_surfaces_cut")) != TYPE_INT \
			or typeof(p.get("cut_usec")) != TYPE_INT or typeof(p.get("hulls_usec")) != TYPE_INT:
		return false
	var mat_count: int = p["mat_count"]
	for pc in p["pieces"]:
		if not pc is Dictionary or not _piece_ok(pc, mat_count):
			return false
	return pure(p)


# One piece: its surfaces, and when present its centre, reach, collision hull points, seal (cap) and seam tell.
static func _piece_ok(pc: Dictionary, mat_count: int) -> bool:
	if not (pc.get("surfs") is Array):
		return false
	if pc.has("cen") and not (pc["cen"] is Vector3 and (pc["cen"] as Vector3).is_finite()):
		return false
	if pc.has("reach") and not (typeof(pc["reach"]) in [TYPE_FLOAT, TYPE_INT] and is_finite(float(pc["reach"]))):
		return false
	if pc.has("hull") and not (pc["hull"] is PackedVector3Array and _finite_points(pc["hull"])):
		return false
	if pc.has("cap") and not (pc["cap"] is Array and arrays_ok(pc["cap"])):
		return false
	# seam tells: [] when the piece has no seam edge (layers/pilot.gd seam_arrays), else an indexed strip
	if pc.has("tell_arrays") and not (pc["tell_arrays"] is Array and ((pc["tell_arrays"] as Array).is_empty() or arrays_ok(pc["tell_arrays"]))):
		return false
	for sd in pc["surfs"]:
		if not sd is Dictionary or typeof(sd.get("mat")) != TYPE_INT or int(sd["mat"]) < 0 or int(sd["mat"]) >= mat_count:
			return false
		if sd.has("source_pose") and not (sd["source_pose"] is Transform3D and (sd["source_pose"] as Transform3D).is_finite()):
			return false
		if not (sd.get("arrays") is Array) or not arrays_ok(sd["arrays"]):
			return false
	return true


# One surface's arrays (Mesh.ARRAY_MAX of them) as add_surface_from_arrays takes them for triangles: a non-empty vertex
# list of finite points; normals, colours and both UV sets one per vertex, tangents four floats per vertex; and either a
# non-empty index list in threes with every index inside the vertex list, or (no index list) whole triangles of
# vertices. Any other array (custom channels, bones, weights) is never made by the cut, so it fails the entry.
static func arrays_ok(arrays: Array) -> bool:
	if arrays.size() != Mesh.ARRAY_MAX or not arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:
		return false
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var count := verts.size()
	if count == 0 or not _finite_points(verts):
		return false
	for i in range(1, Mesh.ARRAY_MAX):
		var a: Variant = arrays[i]
		if typeof(a) == TYPE_NIL:
			if i == Mesh.ARRAY_INDEX and count % 3 != 0:
				return false
			continue
		match i:
			Mesh.ARRAY_NORMAL:
				if not a is PackedVector3Array or (a as PackedVector3Array).size() != count:
					return false
			Mesh.ARRAY_TANGENT:
				var n := (a as PackedFloat32Array).size() if a is PackedFloat32Array \
					else ((a as PackedFloat64Array).size() if a is PackedFloat64Array else -1)
				if n != 4 * count:
					return false
			Mesh.ARRAY_COLOR:
				if not a is PackedColorArray or (a as PackedColorArray).size() != count:
					return false
			Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2:
				if not a is PackedVector2Array or (a as PackedVector2Array).size() != count:
					return false
			Mesh.ARRAY_INDEX:
				if not a is PackedInt32Array:
					return false
				var indices: PackedInt32Array = a
				if indices.is_empty() or indices.size() % 3 != 0:
					return false
				for index in indices:
					if index < 0 or index >= count:
						return false
			_:
				return false
	return true


static func _finite_points(points: PackedVector3Array) -> bool:
	for v in points:
		if not v.is_finite():
			return false
	return true


# Holds the folder under cache_limit, oldest first (by modified time, then name), never removing `keep` or anything
# that is not a finished entry of this cache (a temp file of a write in flight, a stray file).
static func prune(keep: String) -> void:
	var dir := DirAccess.open(directory)
	if dir == null:
		return
	var entries: Array[Array] = []
	var total := 0
	for name in dir.get_files():
		if not _entry_name(name) or dir.is_link(name):   # never follow a link out of the folder (Arm B on issue 3990)
			continue
		var path := directory.path_join(name)
		var size := FileAccess.get_size(path)
		if size <= 0:
			continue
		total += size
		if path != keep:
			entries.append([FileAccess.get_modified_time(path), path, size])
	if total <= cache_limit:
		return
	entries.sort_custom(func(a: Array, b: Array) -> bool:
		return a[1] < b[1] if a[0] == b[0] else a[0] < b[0])
	for entry in entries:
		if total <= cache_limit:
			break
		if DirAccess.remove_absolute(entry[1]) == OK:
			total -= int(entry[2])


static func entries() -> PackedStringArray:
	var out := PackedStringArray()
	var dir := DirAccess.open(directory)
	if dir == null:
		return out
	for name in dir.get_files():
		if _entry_name(name):
			out.append(directory.path_join(name))
	return out


static func path_for(key: String) -> String:
	return _path(key)


static func _entry_name(name: String) -> bool:
	return name.length() == 68 and name.ends_with(".bin") and name.get_basename().is_valid_hex_number()


static func _path(key: String) -> String:
	return directory.path_join(key + ".bin")


static func checksum(key: String, bytes: PackedByteArray) -> PackedByteArray:
	return _checksum(key, bytes)


static func _checksum(key: String, bytes: PackedByteArray) -> PackedByteArray:
	var digest := HashingContext.new()
	digest.start(HashingContext.HASH_SHA256)
	digest.update(key.to_ascii_buffer())
	if not bytes.is_empty():
		digest.update(bytes)
	return digest.finish()
