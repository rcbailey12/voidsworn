# Issue 1654 (R405) & Issue 4099 (Wave 3B): Godot is the only rules source.
# godot/rules/data/tables.json holds all shared and battle tables; godot/campaign/data/campaign_tables.json is a
# strictly disjoint overlay holding only the 16 campaign-only tables. After an edit, reseal their checksums:
#   godot --headless --path godot --script res://rules/tools/reseal_tables.gd            (writes both files)
#   godot --headless --path godot --script res://rules/tools/reseal_tables.gd -- check   (changes nothing; exit 1 if stale)
# Keep the authored order and put each table entry on its own line (issue 2380), and reject any overlapping keys.
extends SceneTree
const TablesLoader = preload("res://rules/tables_loader.gd")
const JSM = preload("res://rules/jsm.gd")
const FILES = [TablesLoader.RULES_TABLES_PATH, TablesLoader.CAMPAIGN_TABLES_PATH]

func _compact(value: Variant) -> String:
	if value is Dictionary:
		var fields := PackedStringArray()
		for key in value:
			fields.append(JSM.jstr(key) + ":" + _compact(value[key]))
		return "{" + ",".join(fields) + "}"
	if value is Array:
		var items := PackedStringArray()
		for item in value:
			items.append(_compact(item))
		return "[" + ",".join(items) + "]"
	if value is float and value == floor(value) and absf(value) < 9007199254740992.0:
		return str(int(value))
	if value is String:
		return JSM.jstr(value)
	return JSON.stringify(value, "", false, true)

func _layout(doc: Dictionary) -> String:
	var lines := PackedStringArray(["{"])
	for key in doc:
		if key != "tables":
			lines.append("  " + JSM.jstr(key) + ": " + _compact(doc[key]) + ",")
	lines.append('  "tables": {')
	var blocks := PackedStringArray()
	for name in doc["tables"]:
		var table: Variant = doc["tables"][name]
		var rows := PackedStringArray()
		if table is Dictionary:
			for key in table:
				rows.append(JSM.jstr(key) + ": " + _compact(table[key]))
		elif table is Array:
			for item in table:
				rows.append(_compact(item))
		var body := _compact(table) if rows.is_empty() else (
			("[" if table is Array else "{") + "\n      " + ",\n      ".join(rows) + "\n    " + ("]" if table is Array else "}"))
		blocks.append("    " + JSM.jstr(name) + ": " + body)
	lines.append(",\n".join(blocks))
	lines.append_array(PackedStringArray(["  }", "}", ""]))
	return "\n".join(lines)

func _init() -> void:
	var check_only := OS.get_cmdline_user_args().has("check")
	var bad := 0
	var parsed := {}
	var raw_text := {}
	for path in FILES:
		var txt := FileAccess.get_file_as_string(path)
		var j = JSON.parse_string(txt)
		if not (j is Dictionary) or not (j.get("tables") is Dictionary) or not (j.get("sha256") is String):
			printerr("FAIL: cannot read ", path); bad += 1; continue
		parsed[path] = j
		raw_text[path] = txt
	if parsed.size() == 2:
		var overlap := TablesLoader.find_overlap(parsed[FILES[0]]["tables"], parsed[FILES[1]]["tables"])
		if not overlap.is_empty():
			printerr("FAIL: duplicate table keys between ", FILES[0], " and ", FILES[1], ": ", ", ".join(overlap))
			bad += 1
	if bad == 0:
		for path in FILES:
			var j: Dictionary = parsed[path]
			var txt: String = raw_text[path]
			var sum: String = TablesLoader.seal(TablesLoader.decode(j["tables"]))
			var old := str(j["sha256"])
			j["sha256"] = sum
			var formatted := _layout(j)
			if formatted == txt.replace("\r\n", "\n"):
				print("  ", path, ": checksum and layout current"); continue
			if check_only:
				var reason := "checksum is stale" if sum != old else "layout is stale"
				printerr("FAIL: ", path, " ", reason, " (run reseal_tables.gd without 'check')"); bad += 1; continue
			var f := FileAccess.open(path, FileAccess.WRITE)
			if f == null:
				printerr("FAIL: cannot write ", path); bad += 1; continue
			f.store_string(formatted)
			var err := f.get_error()
			f.close()
			if err != OK:
				printerr("FAIL: cannot write ", path, ": ", error_string(err)); bad += 1; continue
			if sum == old:
				print("  ", path, ": formatted, checksum unchanged")
			else:
				print("  ", path, ": resealed ", old.substr(0, 12), " -> ", sum.substr(0, 12))
	print("FAIL: reseal tables" if bad else "PASS: reseal tables")
	quit(1 if bad else 0)
