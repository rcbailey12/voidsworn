# Issue 4099 (Tech Debt Wave 3B): canonical single-source loader for Godot game tables.
# godot/rules/data/tables.json is the sole source of truth for all shared and battle tables.
# godot/campaign/data/campaign_tables.json is a strictly disjoint overlay carrying only the 18 campaign-only tables.
# Both files verify their SHA-256 seals and decode #d:<hex16> doubles identically through JSM.
extends RefCounted

const JSM = preload("res://rules/jsm.gd")

const RULES_TABLES_PATH := "res://rules/data/tables.json"
const CAMPAIGN_TABLES_PATH := "res://campaign/data/campaign_tables.json"


static func decode(v: Variant) -> Variant:
	if v is Dictionary:
		var d: Dictionary = v
		var o := {}
		for k in d.keys():
			o[k] = decode(d[k])
		return o
	if v is Array:
		var src: Array = v
		var a := []
		for x in src:
			a.append(decode(x))
		return a
	if v is String:
		var s: String = v
		if s.begins_with("#d:"):
			return JSM.from_hex64(s.substr(3))
	return v


static func seal(tables: Dictionary) -> String:
	return JSM.sha256(JSM.canon(tables, "t", {}, true))


static func find_overlap(rules_tables: Dictionary, campaign_tables: Dictionary) -> PackedStringArray:
	var overlap := PackedStringArray()
	for k in campaign_tables.keys():
		if rules_tables.has(k):
			overlap.append(str(k))
	overlap.sort()
	return overlap


static func parse_and_verify_source(path: String, source: String, kind: String = "rules", require_required_list: bool = false) -> Dictionary:
	var json := JSON.new()
	if json.parse(source) != OK:
		return {"ok": false, "error": "invalid JSON in " + path}
	var j: Variant = json.data
	if not (j is Dictionary):
		return {"ok": false, "error": "invalid %s table envelope in %s" % [kind, path]}
	var doc: Dictionary = j
	var raw_tables: Variant = doc.get("tables")
	var expected_sha: Variant = doc.get("sha256")
	if not (raw_tables is Dictionary) or not (expected_sha is String):
		return {"ok": false, "error": "invalid %s table envelope in %s" % [kind, path]}
	var raw_dict: Dictionary = raw_tables
	if require_required_list:
		var req: Variant = doc.get("required")
		if not (req is Array) or (req as Array).is_empty():
			return {"ok": false, "error": "tables.json has no required-table list. Restore the required array and run rules/tools/reseal_tables.gd"}
		var missing := PackedStringArray()
		for n in (req as Array):
			if not (n is String):
				return {"ok": false, "error": "invalid required-table list in " + path}
			if not raw_dict.has(n):
				missing.append(str(n))
		if not missing.is_empty():
			return {"ok": false, "error": "tables missing from " + path + ": " + " ".join(missing)}
	var tables: Dictionary = decode(raw_dict)
	var sum := seal(tables)
	var sha_str: String = expected_sha
	if sum != sha_str:
		var prefix := "campaign table checksum differs: " if kind == "campaign" else "table checksum differs: "
		return {"ok": false, "error": prefix + sum + " vs " + sha_str}
	return {"ok": true, "tables": tables, "sha256": sum, "raw": doc}


static func parse_and_verify_file(path: String, kind: String = "rules", require_required_list: bool = false) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"ok": false, "error": "cannot read " + path}
	var source := file.get_as_text()
	file.close()
	return parse_and_verify_source(path, source, kind, require_required_list)


static func load_rules(path: String = RULES_TABLES_PATH) -> Dictionary:
	return parse_and_verify_file(path, "rules", true)


static func load_campaign_merged(campaign_path: String = CAMPAIGN_TABLES_PATH, rules_path: String = RULES_TABLES_PATH, required_tables: Array = []) -> Dictionary:
	var camp_res := parse_and_verify_file(campaign_path, "campaign", false)
	if not bool(camp_res["ok"]):
		return camp_res
	var rules_res := parse_and_verify_file(rules_path, "rules", true)
	if not bool(rules_res["ok"]):
		return rules_res
	var rules_tables: Dictionary = rules_res["tables"]
	var campaign_tables: Dictionary = camp_res["tables"]
	var overlap := find_overlap(rules_tables, campaign_tables)
	if not overlap.is_empty():
		return {"ok": false, "error": "duplicate table keys between %s and %s: %s" % [rules_path, campaign_path, ", ".join(overlap)]}
	var merged: Dictionary = rules_tables.duplicate(false)
	for k in campaign_tables.keys():
		merged[k] = campaign_tables[k]
	if not required_tables.is_empty():
		var missing := PackedStringArray()
		for n in required_tables:
			if not merged.has(n):
				missing.append(str(n))
		if not missing.is_empty():
			return {"ok": false, "error": "campaign tables missing: " + ", ".join(missing)}
	return {
		"ok": true,
		"tables": merged,
		"rules_tables": rules_tables,
		"campaign_tables": campaign_tables,
		"rules_sha256": str(rules_res["sha256"]),
		"campaign_sha256": str(camp_res["sha256"]),
	}
