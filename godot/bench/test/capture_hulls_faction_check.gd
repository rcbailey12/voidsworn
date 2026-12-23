extends SceneTree
# Issue 4362. Compare each frozen recipe with the game lookup, including the warm-up ship.
const GUARD := preload("res://tools/ci/check_guard.gd")
const CAPTURE := preload("res://bench/capture_hulls.gd")
const HT := preload("res://render/hull_table.gd")


func _init() -> void:
	GUARD.arm(self, "capture_hulls_faction_check")
	var rows: Array = CAPTURE.read_manifest("res://bench/look_moments.json").get("rows", [])
	var failures := 0
	if rows.size() < 100:
		print("FAIL: expected at least 100 bench moments, got ", rows.size())
		failures += 1
	for row in rows:
		var expected := {HT.code_for("sunward", "Frigate"): true}
		for spec in [row.get("att", ["sunward", "Cruiser"]), row.get("tgt", ["eclipse", "Cruiser"]), row.get("near", [])]:
			if spec.size() >= 2 and spec[1] != "Squadron":
				expected[HT.code_for(spec[0], spec[1])] = true
		var codes := CAPTURE.needed(HT.AI_HULLS, {"rows": [row]}, "moments", PackedStringArray())
		if expected.has("") or codes.size() != expected.size() or not expected.has_all(codes):
			print("FAIL: ", row.id, " expected ", expected.keys(), " got ", codes)
			failures += 1

	var incomplete := HT.AI_HULLS.duplicate()
	incomplete.erase("sunward|Cruiser")
	var cfg := {"rows": [{"att": ["voidsworn", "Cruiser"]}]}
	var needed := CAPTURE.needed(incomplete, cfg, "moments", PackedStringArray())
	var missing := needed.filter(func(code): return not incomplete.values().has(code))
	if missing != ["sunward|Cruiser"]:
		print("FAIL: missing cruiser must reach preflight as an unresolved canonical key ", missing)
		failures += 1
	print("CAPTURE_HULLS_FACTION rows=%d failures=%d" % [rows.size(), failures])
	quit(1 if failures else 0)
