extends RefCounted
# Issue 1434 (LOAD14: each new Shader resource compiled again on the main thread when a battle, the title backdrop or a
# squadron built its materials: the board's grid shaders 0.2 to 0.3 s, a Navy fighter wing 0.7 s, the effects shaders
# 0.6 s at every title). One Shader per source code for the whole session, so the second battle reuses the first one's
# compiled shader. Materials stay per object (their uniforms are their own); only the shared code is kept.
# GPU-holding static: render/static_caches.gd clears it before the engine exits.

const DEFAULT_BANK_DIR := "res://gen/shaders"

static var _keep := {}   # shader code -> Shader
# issue 1434 (LOAD17: a 796 ms title draw with 0 pipelines, so shader source work, not pipelines): the load bench turns
# watch on and reads made each frame, so a long draw names the new shaders the frame before it made (not GPU: text)
static var watch := false
static var made: Array = []
static var seen := {}   # issue 1434 (LOAD19): every code hash made this launch -> where, for the bench's launch-to-launch check
# Issue 1542: offline-exported Vulkan shader bank lookup (res://gen/shaders/index.json + s_<sha256_16>.gdshader).
static var _bank_dir: String = DEFAULT_BANK_DIR
static var _bank_index := {}   # not GPU: shader id ("s_<sha256_16>") -> full 64-char sha256 hex
static var _bank_loaded := false
static var _bank_enabled := true
static var bank_hits := 0
static var bank_misses := 0
# Issue 4174 (Phase 5B): what each miss was, so a bank gap names itself instead of moving a bare counter. The game keeps
# the safe inline Shader.new() fallback; a controlled test sets on_miss and fails on the row it is handed.
const MISS_LOG_MAX := 256
const OWN_FILES := ["shader_keep.gd", "shader_cache.gd"]   # never the caller a miss names
static var misses: Array[Dictionary] = []   # not GPU: text rows {hash, id, label, path, reason, phase, caller, frame, ms}
static var phase := "boot"   # what the game was doing (fx.gd _set_warm_phase: boot, cover, stage_delta, battle, arrival)
static var on_miss := Callable()   # (row: Dictionary), tests only


static func shader_hash(code: String) -> String:
	return code.sha256_text()


static func shader_id(code: String) -> String:
	return "s_" + shader_hash(code).left(16)


static func set_bank_dir(dir: String) -> void:
	_bank_dir = dir
	_bank_index.clear()
	_bank_loaded = false


static func set_bank_enabled(on: bool) -> void:
	_bank_enabled = on
	if not on:
		_bank_index.clear()
		_bank_loaded = false


static func _ensure_bank_index() -> void:
	if _bank_loaded:
		return
	_bank_loaded = true
	_bank_index.clear()
	if not _bank_enabled or _bank_dir.is_empty():
		return
	var idx_path := _bank_dir.path_join("index.json")
	if not FileAccess.file_exists(idx_path):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(idx_path))
	if not (parsed is Dictionary):
		return
	var shaders = parsed.get("shaders", {})
	if not (shaders is Dictionary):
		return
	for id in shaders:
		var row = shaders[id]
		if row is Dictionary and row.get("sha256") is String:
			_bank_index[str(id)] = str(row["sha256"])
		elif row is String:
			_bank_index[str(id)] = str(row)


# issue 1434 (LOAD33c: 919 ms cold and 713 ms warm title frames in "start", no pipelines, render cpu 450 to 1090 ms):
# render-side changes a frame made (a new sky, a nebula map, a viewport AA change), named on the bench's row for that
# draw beside the new shaders. Only while the bench watches.
static func event(what: String) -> void:
	if watch:
		made.append("(event) " + what)


static func set_phase(p: String) -> void:
	phase = p


# label: what the source is, for a miss row ("wreck paint copy ..."); fx_hull.gd shared_shader passes its own.
static func of(code: String, label := "") -> Shader:
	var s: Shader = _keep.get(code)
	if s != null:
		return s
	var found := _from_bank(code)
	s = found.get("shader")
	if s != null:
		bank_hits += 1
	else:
		bank_misses += 1
		_note_miss(found, label)
		s = Shader.new()
		s.code = code
	_keep[code] = s
	_note(code)
	return s


# {"shader"} on a hit, else {"hash", "id", "path", "reason"}.
static func _from_bank(code: String) -> Dictionary:
	var full_hash := code.sha256_text()
	var id := "s_" + full_hash.left(16)
	var row := {"hash": full_hash, "id": id, "path": _bank_dir.path_join(id + ".gdshader"), "reason": ""}
	if not _bank_enabled:
		row["reason"] = "bank disabled"
		return row
	_ensure_bank_index()
	if _bank_index.is_empty():
		row["reason"] = "no bank index"
	elif not _bank_index.has(id):
		row["reason"] = "not in index"
	elif str(_bank_index[id]) != full_hash:
		row["reason"] = "index hash mismatch"
	elif not ResourceLoader.exists(row["path"]):
		row["reason"] = "shader file missing"
	else:
		var loaded := ResourceLoader.load(row["path"], "Shader") as Shader
		if loaded == null:
			row["reason"] = "shader file did not load"
		elif loaded.code != code:
			row["reason"] = "shader file source differs"
		else:
			row["shader"] = loaded
	return row


static func _note_miss(found: Dictionary, label: String) -> void:
	var row := {"hash": found["hash"], "id": found["id"], "label": label if not label.is_empty() else "unlabelled",
		"path": found["path"], "reason": found["reason"], "phase": phase, "caller": _caller(),
		"frame": Engine.get_process_frames(), "ms": Time.get_ticks_msec()}
	if misses.size() < MISS_LOG_MAX:
		misses.append(row)
	# A checkout with no bank misses on every source by design; only a real bank's gap is worth a log line.
	if not _bank_index.is_empty():
		print("[shader bank] miss: " + miss_line(row))
	if on_miss.is_valid():
		on_miss.call(row)


# The first caller outside the keep itself and fx_hull.gd's shared_shader, then up to three frames above it ("?" in a
# build with no script stack).
static func _caller() -> String:
	var at := PackedStringArray()
	for fr in get_stack():
		var file := str(fr["source"]).get_file()
		if at.is_empty() and (file in OWN_FILES or str(fr["function"]) == "shared_shader"):
			continue
		at.append("%s:%d %s" % [file, int(fr["line"]), str(fr["function"])])
		if at.size() == 4:
			break
	return "?" if at.is_empty() else " < ".join(at)


static func miss_line(row: Dictionary) -> String:
	return "%s | %s | %s | phase %s | from %s | %s" % [row["label"], row["reason"], row["hash"], row["phase"], row["caller"], row["path"]]


static func miss_report() -> String:
	var lines := PackedStringArray()
	for row in misses:
		lines.append(miss_line(row))
	return "\n".join(lines)


# a Shader built elsewhere (fx_hull.gd shared_shader) kept for the session too
static func keep(code: String, s: Shader) -> void:
	if not _keep.has(code):
		_note(code)
	_keep[code] = s


static func _note(code: String) -> void:
	if not watch:
		return
	var at := "?"
	for fr in get_stack().slice(2, 4):
		at = "%s:%d" % [str(fr["source"]).get_file(), int(fr["line"])]
		if not at.begins_with("fx_hull.gd"):
			break
	var h := "%08x" % (code.hash() & 0xffffffff)
	made.append("%s %s" % [at, h])
	seen[h] = at


static func take_made() -> String:
	if made.is_empty():
		return "-"
	var n := made.size()
	var said := ", ".join(PackedStringArray(made.slice(0, 6))) + (" and %d more" % (n - 6) if n > 6 else "")
	made.clear()
	return "%d: %s" % [n, said]


static func has(code: String) -> bool:
	return _keep.has(code)


static func get_kept(code: String) -> Shader:
	return _keep.get(code)


static func kept_codes() -> Array:
	return _keep.keys()


static func clear_static() -> void:
	_keep.clear()
	made.clear()
	seen.clear()
	_bank_index.clear()
	_bank_loaded = false
	_bank_enabled = true
	_bank_dir = DEFAULT_BANK_DIR
	bank_hits = 0
	bank_misses = 0
	misses.clear()
	phase = "boot"
	on_miss = Callable()
