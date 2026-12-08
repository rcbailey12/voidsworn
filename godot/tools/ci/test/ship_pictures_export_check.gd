extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 3081: evaluate the Windows filter against the resource graph of this checkout. CI has the tracked preview
# and detail pictures; run the same check with the installed ship files and warm gen cache before the PC export.
# The built game's --check-export checks the actual package, including imports and manifest scene loads.
#   godot --headless --path godot --script res://tools/ci/test/ship_pictures_export_check.gd
# Prints SHIP_PICTURES_EXPORT PASS or FAIL; exit 0 only on PASS.

const PRESETS := "res://export_presets.cfg"
const SHIPS := preload("res://main/export_ship_check.gd")
const SHIP_MANIFEST := "res://assets/ships/manifest.json"
const DETAIL_DIR := "res://assets/ships/detail"
# Pictures the game loads by path outside the ship folders: they must stay in the package.
const KEEP := ["res://fx/textures/beam_flow.png", "res://fx/textures/hot_tail.png", "res://fx/textures/lit_flake.png"]

var fails := 0


func _init() -> void:
	GUARD.arm(self, "ship_pictures_export_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, what: String) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


# The Windows preset's exclude patterns, split the way the exporter splits them.
static func exclude_patterns(path := PRESETS) -> PackedStringArray:
	var cf := ConfigFile.new()
	if cf.load(path) != OK:
		return PackedStringArray()
	var out := PackedStringArray()
	for sec in cf.get_sections():
		if sec.begins_with("preset.") and not sec.ends_with(".options") and str(cf.get_value(sec, "platform", "")) == "Windows Desktop":
			for f in str(cf.get_value(sec, "exclude_filter", "")).split(","):
				if f.strip_edges() != "":
					out.append(f.strip_edges())
	return out


# Godot's EditorExportPlatform::_edit_files_with_filter: a file goes when any pattern matches its full path or the
# path without res://.
static func excluded(path: String, patterns: PackedStringArray) -> bool:
	var bare := path.trim_prefix("res://")
	for f in patterns:
		if path.matchn(f) or bare.matchn(f):
			return true
	return false


func _run() -> void:
	var pats := exclude_patterns()
	check(not pats.is_empty(), "read %d Windows preset exclusions" % pats.size())

	# the exporter's matching, on paths the preset must and must not take
	check(excluded("res://assets/ships/ZZ1_23/ZZ1_23.glb", pats), "a source ship GLB is left out")
	check(not excluded("res://assets/ships/manifest.json", pats), "the ship manifest stays (the wing selector reads it)")
	check(not excluded("res://assets/ships/a4_props.gd", pats), "a4_props.gd stays")

	# The manifest names build-input GLBs even in a checkout without the installed fleet.
	var m = JSON.parse_string(FileAccess.get_file_as_string(SHIP_MANIFEST)) if FileAccess.file_exists(SHIP_MANIFEST) else null
	var ships: Dictionary = m.get("ships", {}) if m is Dictionary and m.get("ships") is Dictionary else {}
	check(ships.size() > 0, "the ship manifest lists %d ships" % ships.size())
	var named := 0
	var kept: Array = []
	for code in ships:
		var files = ships[code].get("files", {}) if ships[code] is Dictionary else {}
		if not (files is Dictionary):
			continue
		for f in files:
			var p := "res://assets/ships/%s/%s" % [code, f]
			if not str(f).ends_with(".glb"):
				continue
			named += 1
			if not excluded(p, pats):
				kept.append(p)
	check(named > 0 and kept.is_empty(), "all %d manifest GLBs are excluded; packed: %s" % [named, str(kept)])

	var graph := {}
	var roots := SHIPS.resource_roots("res://").filter(func(p: String) -> bool: return not excluded(p, pats))
	SHIPS.collect_dependencies(roots, graph)
	var needed := SHIPS.referenced_ship_pictures(graph)
	var missing_sources := needed.keys().filter(func(p: String) -> bool: return not FileAccess.file_exists(p))
	check(missing_sources.is_empty(), "referenced ship picture sources exist; missing: %s" % str(missing_sources))
	if not missing_sources.is_empty():
		print("note: if the cache is stale, refresh it with render/build_assets.gd -- --ships-only and recheck")
	var dropped_deps := needed.keys().filter(func(p: String) -> bool: return excluded(p, pats))
	check(dropped_deps.is_empty(), "%d referenced ship pictures stay; wrongly excluded: %s" % [needed.size(), str(dropped_deps)])
	var src_files: Array = []
	SHIPS.files_under(SHIPS.SHIP_SOURCES, src_files)
	# The editor enumerates source files, not stale .import sidecars left by older ship builds.
	var unused := src_files.filter(func(p: String) -> bool:
		return SHIPS.ship_picture(p) and FileAccess.file_exists(p) and not needed.has(p))
	var packed := unused.filter(func(p: String) -> bool: return not excluded(p, pats))
	check(not unused.is_empty() and packed.is_empty(),
		"%d unreferenced ship pictures stay out; add exact exclusions for: %s" % [unused.size(), str(packed)])
	if not DirAccess.dir_exists_absolute("res://gen"):
		print("note: gen not installed, checked tracked resources only")

	# the micro-detail maps render/look.gd loads by path, and other pictures the game loads
	var detail: Array = []
	SHIPS.files_under(DETAIL_DIR, detail)
	detail = detail.filter(func(p: String) -> bool: return p.get_extension().to_lower() in SHIPS.PICTURES)
	var lost := (detail + KEEP).filter(func(p: String) -> bool: return excluded(p, pats))
	check(detail.size() >= 12 and lost.is_empty(), "all %d micro-detail maps and %d other game pictures stay; left out: %s" % [detail.size(), KEEP.size(), str(lost)])

	print("SHIP_PICTURES_EXPORT " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)
