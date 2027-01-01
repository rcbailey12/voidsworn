extends RefCounted
## Issue 3990 (Moonshot Phase 2, Lane 1): the load cover's pristine death cuts, kept on disk between launches, so a fresh
## game's first battle takes each hull's cut from the last launch instead of cutting it again. fx_death.gd's session store
## (issue 3038) still serves repeats inside one launch; this is the layer under it, with fx_shield_cache.gd's contract: a
## SHA-256 key over everything the cut reads, a keyed checksum, size caps with oldest-first eviction, atomic writes and an
## off switch for checks. It runs on the cut worker (fx_death.gd _run_cut), never on the main thread, so hashing a hull's
## geometry costs a frame nothing. It holds plain data only: the pieces name their materials by index (fx_death.gd
## _swap_piece_mats) and anything with an Object, RID or Callable in it is never written or keyed.

const DIRECTORY := "user://death_cuts"
const USED_INDEX := "used.json"   # Windows freezes file atimes, so LRU recency lives here (as world_bake.gd)
# The code fingerprint covers the cut scripts across exports. Bump for a layout or input change outside those scripts.
const VERSION := "2"
const MAX_BYTES := 512 * 1024 * 1024         # one entry (uncompressed cap; dense 4K hulls compress cleanly on disk)
const BASE_MAX_BYTES := MAX_BYTES            # legacy 96 MiB ceiling retired (issue 5341)
const MAX_CACHE_BYTES := 8192 * 1024 * 1024  # 8 GiB folder cap; least-recently-used entries go first
const COMP_MAGIC := 0x32434456               # "VDC2" little-endian compressed entry header
const COMP_HEADER_BYTES := 16                # u32 magic + u32 compression mode + s64 uncompressed byte size
const COMP_MODE := FileAccess.COMPRESSION_ZSTD
# Both cut routes, the death cutter's preloads and this file. Board debris also chooses its own seeds and paint slots.
const CODE := ["res://fx/fx_death.gd", "res://fx/fx_death_cut_cache.gd", "res://fx/fx_death_cut_types.gd",
	"res://fx/fx_death_plan_math.gd", "res://fx/fx_death_section.gd", "res://fx/fx_death_peel.gd",   # issue 4249 leaves
	"res://fx/fx_death_tears.gd", "res://fx/fx_death_caps.gd", "res://fx/fx_death_leash.gd",   # issue 4253 leaves
	"res://fx/fx_shaders.gd", "res://fx/fx_layers.gd",
	"res://fx/fx_pool.gd", "res://fx/fx_hull.gd", "res://render/hull_table.gd", "res://fx/fx_breach.gd",
	"res://fx/fx_wounds_flag.gd", "res://fx/faction_look.gd", "res://fx/fx_damage_plume.gd", "res://fx/weapon_weight.gd",
	"res://fx/layers/debris.gd", "res://fx/fx_death_beats.gd", "res://fx/fx_destruct_labels.gd", "res://fx/layers/rupture.gd",
	"res://fx/layers/pilot.gd", "res://fx/layers/meridian.gd", "res://fx/fx_fragments.gd", "res://fx/fx_destruct_proxy.gd",
	"res://fx/fx_death_vfx.gd", "res://fx/breakup_profile.gd", "res://world/hull_debris.gd", "res://rules/faction_ids.gd",
	"res://render/stage_in.gd", "res://render/look.gd", "res://fx/fx_upload_gate.gd", "res://audio/death_audio.gd"]

# Checks only (as fx_shield_cache.gd off, issue 3197): true makes every cut a miss and reads and writes nothing, so a
# check sees a cold cut. VS_DEATH_CUT_DISK=0 does the same for a whole run (the PC load clock's before).
static var off := false
static var directory := DIRECTORY   # not GPU: a folder path; checks point it at a scratch folder
static var file_limit := MAX_BYTES:   # not GPU: checks can lower the active per-entry cap
	get:
		return mini(file_limit, MAX_BYTES if pass4_enabled() else BASE_MAX_BYTES)
static var cache_limit := MAX_CACHE_BYTES   # not GPU: a byte count; checks lower it
static var version := VERSION   # not GPU: text; checks bump it to prove an older entry misses
static var _code_print := ""   # not GPU: the cut code's fingerprint, made once
static var _code_done := false   # not GPU: a flag
static var _code_lock := Mutex.new()   # not GPU: a lock
static var _write_lock := Mutex.new()   # not GPU: a lock (one writer and pruner at a time in this process)
static var _count_lock := Mutex.new()   # not GPU: a lock
static var _counts := {"reads": 0, "hits": 0, "misses": 0, "rejects": 0, "writes": 0, "unkeyed": 0, "cold": 0}   # not GPU: counts for checks and the load clock
static var _async_lock := Mutex.new()   # not GPU: guards the background disk-write queue and task ids
static var _async_queue: Array[Dictionary] = []   # not GPU: plain cache payloads queued for background write
static var _async_pending_keys := {}   # not GPU: cache keys currently queued or writing on the background worker
static var _async_task := -1   # not GPU: active background write worker task id
static var _async_reap_ids: Array[int] = []   # not GPU: completed background write task ids waiting to be joined
static var _write_order := {}   # not GPU: entry path -> its turn among this launch's writes; fallback when used.json is missing
static var _write_turn := 0   # not GPU: the last turn given
static var _lru_last := 0   # not GPU: monotonic ms-scale access stamp persisted in used.json (guarded by _write_lock)
static var _async_seq := 0   # not GPU: monotonic temp filename sequence counter


static func enabled() -> bool:
	return not off and OS.get_environment("VS_DEATH_CUT_DISK") != "0"


static func pass4_enabled() -> bool:
	return OS.get_environment("VS_COLD_LOAD4") != "0"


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
	flush_writes()
	_count_lock.lock()
	for k in _counts:
		_counts[k] = 0
	_count_lock.unlock()


# The cut code as built: the bytes of every CODE script (.gd in the editor; in an export the file its .remap names, or
# the .gdc beside it), made once. Unrelated commits or .exe rebuilds that do not touch the cut scripts keep valid disk
# entries alive (issue 4051). "" turns the disk off for the launch, as does any CODE script that cannot be read.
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
		# Fail closed (Astra R1 on issue 3990): a build missing any cut script could hold an edited cut under an unchanged
		# print, so the disk is off unless every CODE script was read.
		_code_print = digest.finish().hex_encode() if found == CODE.size() else ""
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


static func _compress_raw(raw: PackedByteArray) -> PackedByteArray:
	if raw.is_empty():
		return PackedByteArray()
	var compressed := raw.compress(COMP_MODE)
	if compressed.is_empty():
		return PackedByteArray()
	var out := PackedByteArray()
	out.resize(COMP_HEADER_BYTES)
	out.encode_u32(0, COMP_MAGIC)
	out.encode_u32(4, COMP_MODE)
	out.encode_s64(8, raw.size())
	out.append_array(compressed)
	return out


static func encode_entry(data: Variant) -> PackedByteArray:
	return _compress_raw(var_to_bytes(data))


static func _declared_orig_size(bytes: PackedByteArray) -> int:
	if bytes.size() <= COMP_HEADER_BYTES:
		return 0
	if bytes.decode_u32(0) != COMP_MAGIC or bytes.decode_u32(4) != COMP_MODE:
		return 0
	return bytes.decode_s64(8)


static func unpack(bytes: PackedByteArray, max_file: int = -1) -> Variant:
	var cap := file_limit if max_file < 0 else max_file
	var orig_size := _declared_orig_size(bytes)
	if orig_size <= 0 or orig_size > cap:
		return null
	var raw := bytes.slice(COMP_HEADER_BYTES).decompress(orig_size, COMP_MODE)
	if raw.size() != orig_size:
		return null
	return bytes_to_var(raw)


# The entry's bytes, made on the cut worker or background write worker (nothing mutates the plain payload). Empty when
# the payload is not plain data or is over the per-file cap: such a cut stays in the session store only.
static func pack(key: String, payload: Dictionary) -> PackedByteArray:
	return _pack_with(key, payload, version, file_limit)


static func _pack_with(key: String, payload: Dictionary, ver: String, max_file: int) -> PackedByteArray:
	if key.length() != 64 or not valid_payload(payload):
		return PackedByteArray()
	var raw := var_to_bytes([ver, key, payload])
	if raw.is_empty() or raw.size() > max_file:
		return PackedByteArray()
	var bytes := _compress_raw(raw)
	if bytes.is_empty() or bytes.size() + 32 > max_file:
		return PackedByteArray()
	return bytes


# Writes one packed entry: a temp file renamed into place (never a half-written entry under a key), then the folder is
# held under its cap. False when nothing was written.
static func write(key: String, bytes: PackedByteArray) -> bool:
	if not enabled():
		return false
	_flush_key(key)
	return _write_with(key, bytes, directory, file_limit, cache_limit)


static func _write_with(key: String, bytes: PackedByteArray, dir_path: String, max_file: int, max_cache: int) -> bool:
	if key.length() != 64 or bytes.is_empty() or bytes.size() + 32 > max_file or _declared_orig_size(bytes) > max_file:
		return false
	_write_lock.lock()
	var ok := _write_locked(key, bytes, dir_path, max_cache)
	_write_lock.unlock()
	if ok:
		note("writes")
	return ok


# Issue 4051: offload pack + atomic disk write from battle-load wait paths onto a single serialized background worker.
# Captures the current cache settings at enqueue time and deduplicates in-flight keys. Call flush_writes() on teardown.
static func write_async(key: String, payload: Dictionary) -> bool:
	if not enabled() or key.length() != 64 or payload.is_empty():
		return false
	if not pass4_enabled():
		return write(key, pack(key, payload))
	_async_lock.lock()
	if _async_pending_keys.has(key):
		_async_lock.unlock()
		return true
	_async_pending_keys[key] = true
	_async_queue.append({
		"key": key,
		"payload": payload,
		"directory": directory,
		"file_limit": file_limit,
		"cache_limit": cache_limit,
		"version": version,
	})
	if _async_task < 0:
		_async_task = WorkerThreadPool.add_task(_drain_async_writes, false, "death cut disk write")
	_async_lock.unlock()
	return true


static func _write_async_item(item: Dictionary) -> void:
	var item_key: String = item["key"]
	var item_payload: Dictionary = item["payload"]
	var item_ver: String = item["version"]
	var item_dir: String = item["directory"]
	var item_file_limit: int = item["file_limit"]
	var item_cache_limit: int = item["cache_limit"]
	var bytes := _pack_with(item_key, item_payload, item_ver, item_file_limit)
	if not bytes.is_empty():
		_write_with(item_key, bytes, item_dir, item_file_limit, item_cache_limit)
	_async_lock.lock()
	_async_pending_keys.erase(item_key)
	_async_lock.unlock()


# Called under _async_lock. Only the main thread collects these IDs, even for completed tasks.
static func _retire_writer_locked() -> void:
	_async_reap_ids.append(_async_task)
	_async_task = -1


static func _drain_async_writes() -> void:
	var tid := WorkerThreadPool.get_caller_task_id()
	while true:
		_async_lock.lock()
		if tid != _async_task:
			# A pool caller already drained the queue inline and retired this task before it ran.
			_async_lock.unlock()
			return
		if _async_queue.is_empty():
			_retire_writer_locked()
			_async_lock.unlock()
			return
		var item: Dictionary = _async_queue.pop_front()
		_async_lock.unlock()
		_write_async_item(item)


# Read-your-own-writes barrier for a single key: zero wait when key is not in flight; if still queued, writes it
# inline so worker callers can never deadlock on a saturated WorkerThreadPool.
static func _flush_key(key: String) -> void:
	while true:
		_async_lock.lock()
		if not _async_pending_keys.has(key):
			_async_lock.unlock()
			return
		var found := -1
		for i in _async_queue.size():
			var queued: Dictionary = _async_queue[i]
			if str(queued["key"]) == key:
				found = i
				break
		if found >= 0:
			var item: Dictionary = _async_queue[found]
			_async_queue.remove_at(found)
			_async_lock.unlock()
			_write_async_item(item)
			return
		_async_lock.unlock()
		OS.delay_usec(500)


static func pending_writes() -> int:
	_async_lock.lock()
	var n := _async_pending_keys.size()
	_async_lock.unlock()
	return n


# Non-blocking join of completed background write worker task IDs (called each frame by FX.reap_retired).
static func reap_writes() -> void:
	if WorkerThreadPool.get_caller_task_id() >= 0 or OS.get_thread_caller_id() != OS.get_main_thread_id():
		return
	_async_lock.lock()
	if _async_reap_ids.is_empty():
		_async_lock.unlock()
		return
	var ready: Array[int] = []
	var keep: Array[int] = []
	for tid in _async_reap_ids:
		if WorkerThreadPool.is_task_completed(tid):
			ready.append(tid)
		else:
			keep.append(tid)
	_async_reap_ids = keep
	_async_lock.unlock()
	for tid in ready:
		WorkerThreadPool.wait_for_task_completion(tid)


# Pool callers must not join tasks (ERR_BUSY), or wait for an idle writer that cannot start on a full pool.
# Drain inline, wait for any in-progress keys, then leave the ID for the main thread to collect.
static func flush_writes() -> void:
	var can_join := WorkerThreadPool.get_caller_task_id() < 0 and OS.get_thread_caller_id() == OS.get_main_thread_id()
	while true:
		_async_lock.lock()
		if not _async_queue.is_empty():
			var item: Dictionary = _async_queue.pop_front()
			_async_lock.unlock()
			_write_async_item(item)
			continue
		if not _async_pending_keys.is_empty():
			_async_lock.unlock()
			OS.delay_usec(500)
			continue
		if _async_task >= 0:
			_retire_writer_locked()
		if not can_join or _async_reap_ids.is_empty():
			_async_lock.unlock()
			return
		var to_join := _async_reap_ids
		_async_reap_ids = []
		_async_lock.unlock()
		for tid in to_join:
			WorkerThreadPool.wait_for_task_completion(tid)


static func _next_seq() -> int:
	_async_lock.lock()
	_async_seq += 1
	var seq := _async_seq
	_async_lock.unlock()
	return seq


static func _read_used_locked(dir_path: String) -> Dictionary:
	var dir := DirAccess.open(dir_path)
	if is_same(dir, null) or not dir.file_exists(USED_INDEX) or dir.is_link(USED_INDEX):
		return {}
	var text := FileAccess.get_file_as_string(dir_path.path_join(USED_INDEX))
	if text.is_empty():
		return {}
	var parser := JSON.new()
	if parser.parse(text) != OK or not (parser.data is Dictionary):
		return {}
	var out := {}
	for k in (parser.data as Dictionary):
		var v: Variant = (parser.data as Dictionary)[k]
		if typeof(k) == TYPE_STRING and (k as String).length() == 64 and typeof(v) in [TYPE_INT, TYPE_FLOAT] \
				and is_finite(float(v)) and int(v) > 0:
			out[k] = int(v)
	return out


static func _write_used_locked(dir_path: String, used: Dictionary) -> void:
	var path := dir_path.path_join(USED_INDEX)
	var temp := "%s.%d.%d.%d.%d.tmp" % [path, OS.get_process_id(), OS.get_thread_caller_id(), Time.get_ticks_usec(), _next_seq()]
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if is_same(file, null):
		return
	var written := file.store_string(JSON.stringify(used))
	file.flush()
	written = written and file.get_error() == OK
	file.close()
	if not written or DirAccess.rename_absolute(temp, path) != OK:
		DirAccess.remove_absolute(temp)


static func _next_stamp_locked(used: Dictionary) -> int:
	var floor_val := _lru_last
	for v in used.values():
		floor_val = maxi(floor_val, int(v))
	var stamp := maxi(int(Time.get_unix_time_from_system() * 1000.0) + 1, floor_val + 1)
	_lru_last = stamp
	return stamp


static func _touch_used(dir_path: String, key: String) -> void:
	_write_lock.lock()
	if DirAccess.dir_exists_absolute(dir_path):
		var used := _read_used_locked(dir_path)
		used[key] = _next_stamp_locked(used)
		_write_used_locked(dir_path, used)
	_write_lock.unlock()


static func _write_locked(key: String, bytes: PackedByteArray, dir_path: String, max_cache: int) -> bool:
	if DirAccess.make_dir_recursive_absolute(dir_path) != OK:
		return false
	var path := dir_path.path_join(key + ".bin")
	# The process, the writing thread, the clock and a monotonic sequence: no two writers ever share a temp name.
	var temp := "%s.%d.%d.%d.%d.tmp" % [path, OS.get_process_id(), OS.get_thread_caller_id(), Time.get_ticks_usec(), _next_seq()]
	var file := FileAccess.open(temp, FileAccess.WRITE)
	if is_same(file, null):
		return false
	var written := file.store_buffer(_checksum(key, bytes)) and file.store_buffer(bytes)
	file.flush()
	# A full disk or a short write is caught here, before the rename could publish a partial entry under the key.
	written = written and file.get_error() == OK and file.get_length() == bytes.size() + 32
	file.close()
	if not written or DirAccess.rename_absolute(temp, path) != OK:
		DirAccess.remove_absolute(temp)
		return false
	_write_turn += 1
	_write_order[path] = _write_turn
	_prune_in(dir_path, max_cache, path, key)
	return true


# The payload written for this key, or {} (a miss) when there is none or it fails any check: size, checksum, version,
# key or shape. Never an error line: a bad entry is a miss, and the cut runs as it would have with no disk at all.
static func read(key: String) -> Dictionary:
	if not enabled() or key.length() != 64:
		return {}
	_flush_key(key)
	note("reads")
	var dir_path := directory
	var path := dir_path.path_join(key + ".bin")
	if not FileAccess.file_exists(path):
		note("misses")
		return {}
	var file := FileAccess.open(path, FileAccess.READ)
	if is_same(file, null):
		note("misses")
		return {}
	var cap := file_limit
	var length := file.get_length()
	if length <= 32 or length > cap:
		file.close()
		note("rejects")
		return {}
	var checksum := file.get_buffer(32)
	var bytes := file.get_buffer(length - 32)
	file.close()
	if checksum.size() != 32 or bytes.size() != length - 32 or checksum != _checksum(key, bytes):
		note("rejects")
		return {}
	var data: Variant = unpack(bytes, cap)
	if not data is Array or (data as Array).size() != 3 or typeof(data[0]) != TYPE_STRING or data[0] != version \
			or typeof(data[1]) != TYPE_STRING or data[1] != key or not data[2] is Dictionary or not valid_payload(data[2]):
		note("rejects")
		return {}
	_touch_used(dir_path, key)
	note("hits")
	return data[2]


# The shape fx_death.gd needs back: exactly the payload _disk_pack writes (pieces, the split route, the material count and
# the cut's own numbers), every piece in the cut's complete layout (_piece_ok), all plain data. The checksum already
# proves the bytes are the ones written; this proves they still make pieces the breakup and the engine take (Arm B and
# Astra R1 on issue 3990): every field the breakup reads unguarded is there with its type, every number and point
# finite, every attribute array one finite entry per vertex, every triangle index inside the vertex list. A bad entry is
# a miss, and the cut runs live.
const PAYLOAD_KEYS := ["pieces", "route", "mat_count", "proxy_surfaces_cut", "cut_usec", "hulls_usec"]


static func valid_payload(p: Dictionary) -> bool:
	if p.size() != PAYLOAD_KEYS.size() or not p.has_all(PAYLOAD_KEYS):
		return false
	if not (p["pieces"] is Array) or (p["pieces"] as Array).is_empty() or typeof(p["route"]) != TYPE_STRING \
			or typeof(p["mat_count"]) != TYPE_INT or typeof(p["proxy_surfaces_cut"]) != TYPE_INT \
			or typeof(p["cut_usec"]) != TYPE_INT or typeof(p["hulls_usec"]) != TYPE_INT:
		return false
	var mat_count: int = p["mat_count"]
	if mat_count < 0 or int(p["proxy_surfaces_cut"]) < 0:
		return false
	for pc in p["pieces"]:
		if not pc is Dictionary or not _piece_ok(pc, mat_count):
			return false
	return pure(p)


# A piece as the cut publishes it: fx_death.gd _blank_pieces makes every PIECE_REQUIRED field (the breakup reads "n",
# "surfs" and "pts" unguarded, _break_up_inner), and the cut's seal, hull, reach, site and tell passes add the
# PIECE_OPTIONAL ones. Any other field fails the entry: the label split's (segments, rooms, label_lips) never reaches the
# disk (precompute's disk_ok excludes a hull with labels), the seal's scratch (_seal) is gone before the pieces are
# published, and the main thread's (materials, shapes, meshes) are never plain data. The kinds: "int", "bool",
# "string", "dict", "number" (finite), "length" (finite, above 0), "count" (an int, 0 or more), "vec3" (finite),
# "points" (every point finite), "marks" (finite Vector4 scorch marks), "arrays" (arrays_ok), "tell" (layers/pilot.gd
# seam_arrays: [] or arrays_ok).
const PIECE_REQUIRED := {"surfs": "surfs", "pts": "points", "edge": "points", "n": "count", "organic": "bool",
	"cap_kind": "int", "ragged": "bool", "frag": "bool", "scorch": "marks", "plan": "dict", "authored": "bool",
	"faction": "string", "L": "length"}
const PIECE_OPTIONAL := {"cen": "vec3", "hull": "points", "reach": "number", "reach_usec": "int", "cap": "arrays",
	"lip": "points", "sec_sites": "points", "section_scale": "number", "boundary_edges": "count", "cap_loops": "count",
	"cap_fallbacks": "count", "rim_loops": "count", "wreck_skin": "number", "cut_uv_scale": "number",
	"tell_edges": "points", "tell_arrays": "tell", "small_open_bay": "bool"}
# A surface row as fx_death.gd _cut_surface writes it. source_slot (the live mesh and surface a Sunward, Glasswright
# or Meridian wreck repaints from) and source_pose (that part's frame) come as a pair: _prepare_wreck_surface reads the pose
# unguarded once it sees the slot. The label split's joint faces (joint_face, joint, other_piece) never reach the disk.
const SURF_REQUIRED := {"arrays": "arrays", "mat": "int", "interior": "bool", "fmt": "int", "tur": "int", "skin": "bool"}
const SURF_OPTIONAL := {"room_finish": "bool", "kit_detail": "bool", "fixture_lens": "bool", "source_slot": "slot",
	"source_pose": "pose"}


static func _piece_ok(pc: Dictionary, mat_count: int) -> bool:
	for k in pc:
		var kind: String = PIECE_REQUIRED.get(k, PIECE_OPTIONAL.get(k, ""))
		if kind.is_empty() or not _field_ok(pc[k], kind):
			return false
	if not pc.has_all(PIECE_REQUIRED.keys()):
		return false
	# the seam tell: layers/pilot.gd seam_arrays(tell_edges), its edges in pairs (fx_death.gd _trace_tell writes both)
	if pc.has("tell_edges") != pc.has("tell_arrays") or (pc.has("tell_edges") and (pc["tell_edges"] as PackedVector3Array).size() % 2 != 0):
		return false
	for sd in pc["surfs"]:
		if not sd is Dictionary or not _surf_ok(sd, mat_count):
			return false
	return true


static func _surf_ok(sd: Dictionary, mat_count: int) -> bool:
	for k in sd:
		var kind: String = SURF_REQUIRED.get(k, SURF_OPTIONAL.get(k, ""))
		if kind.is_empty() or not _field_ok(sd[k], kind):
			return false
	if not sd.has_all(SURF_REQUIRED.keys()) or sd.has("source_slot") != sd.has("source_pose"):
		return false
	return int(sd["mat"]) >= 0 and int(sd["mat"]) < mat_count and int(sd["tur"]) >= -1


static func _field_ok(v: Variant, kind: String) -> bool:
	match kind:
		"int":
			return typeof(v) == TYPE_INT
		"count":
			return typeof(v) == TYPE_INT and int(v) >= 0
		"bool":
			return typeof(v) == TYPE_BOOL
		"string":
			return typeof(v) == TYPE_STRING
		"dict":
			return typeof(v) == TYPE_DICTIONARY
		"number":
			return typeof(v) in [TYPE_FLOAT, TYPE_INT] and is_finite(float(v))
		"length":
			return typeof(v) in [TYPE_FLOAT, TYPE_INT] and is_finite(float(v)) and float(v) > 0.0
		"vec3":
			return typeof(v) == TYPE_VECTOR3 and (v as Vector3).is_finite()
		"points":
			return typeof(v) == TYPE_PACKED_VECTOR3_ARRAY and _finite_points(v)
		"marks":
			if typeof(v) != TYPE_ARRAY:
				return false
			for m in (v as Array):
				if typeof(m) != TYPE_VECTOR4 or not (m as Vector4).is_finite():
					return false
			return true
		"arrays":
			return typeof(v) == TYPE_ARRAY and arrays_ok(v)
		"tell":
			return typeof(v) == TYPE_ARRAY and ((v as Array).is_empty() or arrays_ok(v))
		"surfs":
			return typeof(v) == TYPE_ARRAY
		"slot":
			return typeof(v) == TYPE_VECTOR2I and (v as Vector2i).x >= 0 and (v as Vector2i).y >= 0
		"pose":
			return typeof(v) == TYPE_TRANSFORM3D and (v as Transform3D).is_finite()
	return false


# One surface's arrays (Mesh.ARRAY_MAX of them) as add_surface_from_arrays takes them for triangles: a non-empty vertex
# list of finite points; normals, colours and both UV sets one finite entry per vertex, tangents four finite floats per
# vertex and only beside normals (with the compressed-attribute flag the engine refuses tangents with no normals, and
# the cut never writes one without the other); and either a non-empty index list in threes with every index inside the
# vertex list, or (no index list) whole triangles of vertices. Any other array (custom channels, bones, weights) is never
# made by the cut, so it fails the entry.
static func arrays_ok(arrays: Array) -> bool:
	if arrays.size() != Mesh.ARRAY_MAX or not arrays[Mesh.ARRAY_VERTEX] is PackedVector3Array:
		return false
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var count := verts.size()
	if count == 0 or not _finite_points(verts):
		return false
	if typeof(arrays[Mesh.ARRAY_TANGENT]) != TYPE_NIL and typeof(arrays[Mesh.ARRAY_NORMAL]) == TYPE_NIL:
		return false
	for i in range(1, Mesh.ARRAY_MAX):
		var a: Variant = arrays[i]
		if typeof(a) == TYPE_NIL:
			if i == Mesh.ARRAY_INDEX and count % 3 != 0:
				return false
			continue
		match i:
			Mesh.ARRAY_NORMAL:
				if not a is PackedVector3Array or (a as PackedVector3Array).size() != count or not _finite_points(a):
					return false
			Mesh.ARRAY_TANGENT:
				if a is PackedFloat32Array:
					if (a as PackedFloat32Array).size() != 4 * count or not _finite_quads((a as PackedFloat32Array).to_byte_array(), count):
						return false
				elif a is PackedFloat64Array:
					if (a as PackedFloat64Array).size() != 4 * count or not _finite_floats(a):
						return false
				else:
					return false
			Mesh.ARRAY_COLOR:
				if not a is PackedColorArray or (a as PackedColorArray).size() != count \
						or not _finite_quads((a as PackedColorArray).to_byte_array(), count):
					return false
			Mesh.ARRAY_TEX_UV, Mesh.ARRAY_TEX_UV2:
				if not a is PackedVector2Array or (a as PackedVector2Array).size() != count or not _finite_uvs(a):
					return false
			Mesh.ARRAY_INDEX:
				if not a is PackedInt32Array:
					return false
				var indices: PackedInt32Array = a
				if indices.is_empty() or indices.size() % 3 != 0 or not _indices_inside(indices, count):
					return false
			_:
				return false
	return true


# The finite checks walk each element (a GDScript loop, on the cut worker, never the main thread). A packed array's own
# == is no NaN test: two PackedFloat32Arrays holding the same NaN compare equal (Godot 4.7.2).
static func _finite_points(points: PackedVector3Array) -> bool:
	for v in points:
		if not v.is_finite():
			return false
	return true


static func _finite_uvs(uvs: PackedVector2Array) -> bool:
	for v in uvs:
		if not v.is_finite():
			return false
	return true


static func _finite_floats(values: Variant) -> bool:
	for f in values:
		if not is_finite(f):
			return false
	return true


# Four float32s per vertex (tangents, colours) viewed as one Vector4 each: a quarter of the loop (the capital's 41.6 MB
# entry, issue 3990). An engine whose Vector4 is not four float32s (a double-precision build) views them at another
# count, so it walks the floats instead.
static func _finite_quads(bytes: PackedByteArray, count: int) -> bool:
	var quads := bytes.to_vector4_array()
	if quads.size() != count:
		return _finite_floats(bytes.to_float32_array())
	for q in quads:
		if not q.is_finite():
			return false
	return true


# Every triangle index inside the vertex list: the lowest and highest of a sorted copy (a native sort, half the cost of
# a GDScript walk over every index).
static func _indices_inside(indices: PackedInt32Array, count: int) -> bool:
	var sorted := indices.duplicate()
	sorted.sort()
	return sorted[0] >= 0 and sorted[sorted.size() - 1] < count


# Holds the folder under cache_limit, least-recently-used first (by used.json stamp, falling back to modified time and
# this launch's write order, then name), never removing `keep` or anything that is not a finished entry of this cache
# (used.json, a temp file of a write in flight, a stray file).
static func prune(keep: String) -> void:
	_write_lock.lock()
	_prune_in(directory, cache_limit, keep)
	_write_lock.unlock()


# Called under _write_lock.
static func _prune_in(dir_path: String, max_cache: int, keep: String, fresh_key: String = "") -> void:
	var dir := DirAccess.open(dir_path)
	if is_same(dir, null):
		return
	var used := _read_used_locked(dir_path)
	var dirty := not fresh_key.is_empty()
	if dirty:
		used[fresh_key] = _next_stamp_locked(used)
	var entries: Array[Array] = []
	var live_keys := {}
	var total := 0
	for name in dir.get_files():
		if not _entry_name(name) or dir.is_link(name):   # never follow a link or touch used.json / stray files
			continue
		var path := dir_path.path_join(name)
		var size := FileAccess.get_size(path)
		if size <= 0:
			continue
		var entry_key := name.get_basename()
		live_keys[entry_key] = true
		total += size
		if path != keep:
			var stamp := int(used.get(entry_key, 0))
			if stamp <= 0:
				stamp = int(FileAccess.get_modified_time(path)) * 1000
			entries.append([stamp, int(_write_order.get(path, 0)), path, size, entry_key])
	if total > max_cache:
		entries.sort_custom(func(a: Array, b: Array) -> bool:
			if a[0] != b[0]:
				return a[0] < b[0]
			return a[1] < b[1] if a[1] != b[1] else a[2] < b[2])
		for entry in entries:
			if total <= max_cache:
				break
			if DirAccess.remove_absolute(entry[2]) == OK:
				_write_order.erase(entry[2])
				live_keys.erase(entry[4])
				used.erase(entry[4])
				total -= int(entry[3])
				dirty = true
	var live_used := {}
	for k in live_keys:
		if used.has(k):
			live_used[k] = used[k]
	if dirty or live_used.size() != used.size():
		_write_used_locked(dir_path, live_used)


static func entries() -> PackedStringArray:
	flush_writes()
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
