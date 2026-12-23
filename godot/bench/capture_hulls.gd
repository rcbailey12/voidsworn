extends SceneTree
# Issue 2386. The bench and the CPU-only capture probe use this same pre-draw lookup.
const MANIFEST := "res://gen/manifest.json"
const SECTIONS := ["ships", "hi", "hulls"]


static func read_manifest(path: String) -> Dictionary:
	var data = JSON.parse_string(FileAccess.get_file_as_string(path)) if FileAccess.file_exists(path) else null
	return data if data is Dictionary else {}


static func built_section(man: Dictionary, code: String, prefix := "res://") -> String:
	for section in SECTIONS:
		var entries = man.get(section, {})
		var row = entries.get(code, {}) if entries is Dictionary else {}
		var path := str(row.get("res", "")) if row is Dictionary else ""
		if not path.begins_with("res://gen/") or path.contains(".."):
			continue
		var full := prefix.path_join(path.trim_prefix("res://"))
		if ResourceLoader.exists(full):
			var file := FileAccess.open(full, FileAccess.READ)
			if file != null and file.get_length() > 0:
				return section
	return ""


# Build proof must use the exact checked export, not a base hull or an older cache row.
static func build_export_sha(man: Dictionary, code: String, source: String) -> String:
	if not RegEx.create_from_string("^[A-Za-z0-9_][A-Za-z0-9_-]*$").search(code):
		return ""
	if built_section(man, code) != "ships":
		return ""
	var row: Dictionary = man["ships"][code]
	if row["res"] != "res://gen/ships/%s.scn" % code:
		return ""
	var stamps = JSON.parse_string(str(row.get("src", "{}")))
	var file := code + ".glb"
	var stamp = stamps.get(file, []) if stamps is Dictionary else []
	if not stamp is Array or stamp.size() != 3:
		return ""
	var path := source.path_join(code).path_join(file)
	var sha := FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""
	return sha if sha == str(stamp[2]) else ""


static func needed(table: Dictionary, cfg: Dictionary, part: String, only: PackedStringArray,
		canon := Callable()) -> Array:
	if part == "sky_hdr":
		return []
	if part in ["fleet", "props"]:
		return table.values()
	if not canon.is_valid():
		# Load only in the game project. The standalone probe supplies the pinned map below.
		var FactionIds = load("res://rules/faction_ids.gd")
		canon = FactionIds.canon
	var codes := {table.get("sunward|Frigate", "sunward|Frigate"): true} # the warm-up ship
	if part == "all":
		for code in table.values():
			codes[code] = true
	for row in cfg.get("rows", []):
		if not only.is_empty() and not only.has(str(row.get("id", ""))):
			continue
		var near: Array = row.get("near", [])
		for spec in [row.get("att", ["sunward", "Cruiser"]), row.get("tgt", ["eclipse", "Cruiser"]), near if near.size() >= 4 else []]:
			if spec.size() >= 2 and spec[1] != "Squadron": # wings have their own procedural fallback
				var key := "%s|%s" % [canon.call(spec[0]), spec[1]]
				codes[table.get(key, key)] = true
	return codes.keys()


# Dec 1 2026 (Board): read the AI_HULLS literal from the pinned hull table's text instead of loading the script. Since
# PR 2481 hull_table.gd preloads res:// scripts (a4_props.gd, rules.gd); a pinned checkout loaded by path from outside its
# own project cannot resolve them, so the script failed to compile and its constant map had no AI_HULLS (look bench
# "hull preflight" on main 397eb53e). Pinned checkouts only: pack mode still loads the script (Artoo, PR 2551).
static func read_ai_hulls(path: String) -> Dictionary:
	var text := FileAccess.get_file_as_string(path)
	# Match the declaration by tokens (any spacing, optional Dictionary type), not one exact spelling (Codex sol, PR 2551).
	var decl := RegEx.create_from_string("(?m)^\\s*const\\s+AI_HULLS\\s*(?::\\s*Dictionary(?:\\[[^\\]]*\\])?\\s*)?:?=\\s*\\{")
	var found := decl.search(text)
	if found == null:
		return {}
	var open := found.get_end() - 1
	# Match the declaration's own closing brace on any line layout, skipping braces inside quoted strings (Codex sol, PR 2551).
	var depth := 0
	var close := -1
	var quote := ""
	var i := open
	while i < text.length():
		var ch := text[i]
		if quote != "":
			if ch == "\\":
				i += 1
			elif ch == quote:
				quote = ""
		elif ch == "\"" or ch == "'":
			quote = ch
		elif ch == "#":
			var eol := text.find("\n", i)
			if eol < 0:
				break
			i = eol
		elif ch == "{":
			depth += 1
		elif ch == "}":
			depth -= 1
			if depth == 0:
				close = i
				break
		i += 1
	if close < 0:
		return {}
	var expr := Expression.new()
	if expr.parse(strip_comments(text.substr(open, close + 1 - open))) != OK:
		return {}
	var value = expr.execute()
	return value if value is Dictionary and not expr.has_execute_failed() else {}


# Drop # comments outside quoted strings so Expression sees only the literal.
static func strip_comments(src: String) -> String:
	var out := ""
	var quote := ""
	var i := 0
	while i < src.length():
		var ch := src[i]
		if quote != "":
			out += ch
			if ch == "\\" and i + 1 < src.length():
				i += 1
				out += src[i]
			elif ch == quote:
				quote = ""
		elif ch == "\"" or ch == "'":
			quote = ch
			out += ch
		elif ch == "#":
			var eol := src.find("\n", i)
			if eol < 0:
				break
			i = eol
			continue
		else:
			out += ch
		i += 1
	return out


# Every key is "faction|Class" and every value a non-empty hull code; anything else fails closed as a missing table.
static func valid_hulls(table) -> Dictionary:
	if not table is Dictionary or table.is_empty():
		return {}
	for key in table:
		var code = table[key]
		if not key is String or key.get_slice_count("|") != 2 or key.get_slice("|", 0) == "" or key.get_slice("|", 1) == "":
			return {}
		if not code is String or code == "":
			return {}
	return table


func _initialize() -> void:
	var input := OS.get_cmdline_user_args()
	var kind := input[0]
	var target := input[1]
	var packed := kind == "pack"
	if packed and not ProjectSettings.load_resource_pack(target):
		_finish("cannot read the installed game pack; re-export the game")
		return
	var prefix := "res://" if packed else target
	var table := {}
	if packed:
		# A packed game exports scripts as compiled tokens, not text; its mounted dependencies resolve, so load it.
		var hull_script = load("res://render/hull_table.gd")
		if hull_script is Script:
			var found = hull_script.get_script_constant_map().get("AI_HULLS", {})
			table = found if found is Dictionary else {}
	else:
		table = read_ai_hulls(prefix.path_join("render/hull_table.gd"))
	table = valid_hulls(table)
	if table.is_empty():
		_finish("missing hull table; restore the pinned game files")
		return
	var manifest_path := prefix.path_join(MANIFEST.trim_prefix("res://"))
	var man := read_manifest(manifest_path)
	var codes: Array
	if packed:
		# The path starts with Sunward, Directorate and Hullbreakers. Any of their
		# classes and installed variants can be selected by the generated roster.
		codes = []
		for key in table:
			if key.get_slice("|", 0) in ["sunward", "meridian", "hullbreakers"]:
				codes.append(table[key])
		var ships = man.get("ships", {})
		for code in ships if ships is Dictionary else {}:
			if code.get_slice("_", 0) in ["sunward", "meridian", "hullbreakers"]:
				codes.append(code)
		if codes.is_empty():
			_finish("missing hull table; restore the pinned game files")   # no route faction in the pack roster
			return
	else:
		var rows := input[3] if input.size() > 3 else ""
		var cfg := read_manifest(rows)
		if not cfg.get("rows") is Array:
			_finish("missing or unreadable bench moments; restore " + rows)
			return
		# --script runs under an empty scratch res://. FactionIds._static_init() would
		# read its JSON there even if we loaded the script by absolute path.
		var ids := read_manifest(prefix.path_join("rules/data/faction_ids.json"))
		var aliases = ids.get("legacy_to_new")
		if not aliases is Dictionary or aliases.is_empty():
			_finish("missing faction ids; restore the pinned game files")
			return
		var canon := func(id): return aliases.get(id, id)
		var only := input[5].split(",", false) if input.size() > 5 else PackedStringArray()
		codes = needed(table, cfg, input[4], only, canon)
		var clash := _repair(man, manifest_path, prefix, input[2], codes)
		if not clash.is_empty():
			_finish("local hulls differ from the shared build " + ", ".join(clash) + "; restore or rebuild them, nothing was overwritten")
			return
		man = read_manifest(manifest_path)
	var missing := PackedStringArray()
	for code in codes:
		if built_section(man, code, prefix).is_empty():
			missing.append(code)
	if not missing.is_empty():
		var fix := "re-export with the built hulls in the game pack" if packed else "restore the built hulls in " + input[2] + " and retry"
		_finish("missing real hulls " + ", ".join(missing) + "; " + fix)
	else:
		_finish("")


# Returns the codes whose local file exists but differs from the shared build. Those are never
# overwritten or given the shared row, so an older hull cannot pass under the shared metadata.
func _repair(man: Dictionary, manifest_path: String, target: String, source: String, codes: Array) -> PackedStringArray:
	var shared := read_manifest(source.path_join(MANIFEST.trim_prefix("res://")))
	var changed := false
	var clash := PackedStringArray()
	for code in codes:
		if not built_section(man, code, target).is_empty():
			continue
		var section := built_section(shared, code, source)
		if section.is_empty():
			continue
		var row: Dictionary = shared[section][code]
		var rel := str(row["res"]).trim_prefix("res://")
		var dest := target.path_join(rel)
		var local := FileAccess.open(dest, FileAccess.READ)
		var exists := local != null and local.get_length() > 0
		local = null
		if exists and FileAccess.get_sha256(dest) != FileAccess.get_sha256(source.path_join(rel)):
			clash.append("%s (%s)" % [code, rel])
			continue
		if not exists:
			if DirAccess.make_dir_recursive_absolute(dest.get_base_dir()) != OK:
				continue
			if DirAccess.copy_absolute(source.path_join(rel), dest) != OK:
				continue
		if not man.get(section) is Dictionary:
			man[section] = {}
		man[section][code] = row
		changed = true
	if changed and clash.is_empty():
		# Keep the rest of the shared manifest when seeding a fresh cache (rocks,
		# damage, etc.). In a partial cache, keep its existing entries as well.
		for key in shared:
			if not man.has(key):
				man[key] = shared[key]
			elif shared[key] is Dictionary and man[key] is Dictionary:
				man[key].merge(shared[key], false)
		var file := FileAccess.open(manifest_path, FileAccess.WRITE)
		if file != null:
			file.store_string(JSON.stringify(man, "\t"))
	return clash


func _finish(problem: String) -> void:
	print("CAPTURE_PREFLIGHT " + ("OK" if problem.is_empty() else problem.replace("\r", " ").replace("\n", " ")))
	quit(0 if problem.is_empty() else 2)
