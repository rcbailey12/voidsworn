extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 3081 (Neon perf Bet A step 1): the game package leaves out the raw ship pictures. Every hull's maps (<CODE>_base.jpg,
# _orm.png, _normal.png, _parts_*, _inside_*, _glow_emission.jpg and the rest) are build input: render/build_assets.gd
# embeds GPU-compressed copies in gen/ships, gen/damage and gen/wreck, so packing the pictures too only doubled them.
# This check reads godot/export_presets.cfg the way the Godot exporter does (each exclude pattern matched, case
# ignored, against the path with and without res://; "*" also crosses folders) and fails when:
#   - a picture named in assets/ships/manifest.json, or a studio preview, would be packed again;
#   - a micro-detail map in assets/ships/detail/ (render/look.gd loads them by path) would be left out;
#   - a source ship GLB would be packed again (issue 1438);
#   - a sample of pictures the game loads elsewhere would be left out.
# The exported build has its own check (main/export_ship_check.gd, run by tools/pc/jobs/g2_export.bat): no source ship
# picture in the package, and every gen resource finds its dependencies.
#   godot --headless --path godot --script res://tools/ci/test/ship_pictures_export_check.gd
# Prints SHIP_PICTURES_EXPORT PASS or FAIL; exit 0 only on PASS.

const PRESETS := "res://export_presets.cfg"
const SHIP_MANIFEST := "res://assets/ships/manifest.json"
const DETAIL_DIR := "res://assets/ships/detail"
const PREVIEW_DIR := "res://assets/ships/previews"
const PICTURES := ["png", "jpg", "jpeg", "webp"]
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


func _files(dir: String, out: Array) -> void:
	var da := DirAccess.open(dir)
	if da == null:
		return
	for f in da.get_files():
		if f.get_extension().to_lower() in PICTURES:
			out.append(dir.path_join(f))
	for d in da.get_directories():
		_files(dir.path_join(d), out)


func _run() -> void:
	var pats := exclude_patterns()
	check(not pats.is_empty(), "the Windows preset's exclude filter reads: " + ", ".join(pats))

	# the exporter's matching, on paths the preset must and must not take
	check(excluded("res://assets/ships/ZZ1_23/ZZ1_23.glb", pats), "a source ship GLB is left out")
	check(excluded("res://assets/ships/ZZ1_23/ZZ1_23_inside_panels_0a1b2c3d_normal.png", pats), "an inside panel normal map is left out")
	check(excluded("res://assets/ships/station_T2/T2_hull_color.png", pats), "a station map is left out")
	check(not excluded("res://assets/ships/manifest.json", pats), "the ship manifest stays (the wing selector reads it)")
	check(not excluded("res://assets/ships/a4_props.gd", pats), "a4_props.gd stays")

	# every picture the tracked ship manifest names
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
			if not (str(f).get_extension().to_lower() in PICTURES or str(f).ends_with(".glb")):
				continue
			named += 1
			if not excluded(p, pats):
				kept.append(p)
	check(named > 0 and kept.is_empty(), "all %d ship maps and GLBs the manifest names are left out; packed: %s" % [named, str(kept.slice(0, 8))])

	# the studio previews (review pictures, never loaded by the game)
	var previews: Array = []
	_files(PREVIEW_DIR, previews)
	var kept_previews := previews.filter(func(p: String) -> bool: return not excluded(p, pats))
	check(previews.size() > 0 and kept_previews.is_empty(), "all %d previews are left out; packed: %s" % [previews.size(), str(kept_previews.slice(0, 8))])

	# the micro-detail maps render/look.gd loads by path, and other pictures the game loads
	var detail: Array = []
	_files(DETAIL_DIR, detail)
	var lost := (detail + KEEP).filter(func(p: String) -> bool: return excluded(p, pats))
	check(detail.size() >= 12 and lost.is_empty(), "all %d micro-detail maps and %d other game pictures stay; left out: %s" % [detail.size(), KEEP.size(), str(lost)])

	print("SHIP_PICTURES_EXPORT " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)
