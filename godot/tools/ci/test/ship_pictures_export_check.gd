extends SceneTree
# Issue 3081: check the Windows preset and export a tiny project with the actual ship picture plugin.
#   godot --headless --path godot --script res://tools/ci/test/ship_pictures_export_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const GRAPH := preload("res://main/ship_export_graph.gd")
const ADDON := "addons/ship_picture_export/"
const PRESETS := "res://export_presets.cfg"
const SHIP_MANIFEST := "res://assets/ships/manifest.json"
const DETAIL_DIR := "res://assets/ships/detail"
const KEEP := ["res://fx/textures/beam_flow.png", "res://fx/textures/hot_tail.png", "res://fx/textures/lit_flake.png"]
const FIXTURE_SHIP := "res://assets/ships/export_fixture_3081/"
const DAMAGE := "res://gen/damage/export_fixture_3081_damage.scn"
const WRECK := "res://gen/wreck/export_fixture_3081_wreck.scn"

var fails := 0


func _init() -> void:
	GUARD.arm(self, "ship_pictures_export_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, what: String) -> bool:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1
	return ok


func _check_preset(pats: PackedStringArray) -> void:
	check(not GRAPH.excluded(SHIP_MANIFEST, pats), "the ship manifest stays")
	check(not GRAPH.excluded("res://assets/ships/a4_props.gd", pats), "a4_props.gd stays")

	var m = JSON.parse_string(FileAccess.get_file_as_string(SHIP_MANIFEST))
	var ships: Dictionary = m.get("ships", {}) if m is Dictionary and m.get("ships") is Dictionary else {}
	var named := 0
	var kept: Array = []
	for code in ships:
		var files = ships[code].get("files", {}) if ships[code] is Dictionary else {}
		if not (files is Dictionary):
			continue
		for f in files:
			if not str(f).ends_with(".glb"):
				continue
			named += 1
			var p := "res://assets/ships/%s/%s" % [code, f]
			if not GRAPH.excluded(p, pats):
				kept.append(p)
	check(named > 0 and kept.is_empty(), "all %d manifest GLBs are excluded; packed: %s" % [named, str(kept)])

	var detail: Array = []
	GRAPH.files_under(DETAIL_DIR, detail)
	detail = detail.filter(func(p: String) -> bool: return p.get_extension().to_lower() in GRAPH.PICTURES)
	var lost := (detail + KEEP).filter(func(p: String) -> bool: return GRAPH.excluded(p, pats))
	check(detail.size() >= 12 and lost.is_empty(), "all %d micro-detail maps and %d other game pictures stay; left out: %s" % [detail.size(), KEEP.size(), str(lost)])


func _child(project: String, args: PackedStringArray) -> bool:
	var output: Array = []
	var rc := OS.execute(OS.get_executable_path(), PackedStringArray(["--headless", "--path", project]) + args, output, true)
	var log := "".join(output)
	# Windows sandbox startup can deny the CA store. None of these fixture steps uses the network.
	var ok := rc == 0 and not log.replace("ERROR: Failed to read the root certificate store.", "").contains("ERROR:")
	return check(ok, "%s (exit %d)%s" % [" ".join(args), rc, "" if ok else "\n" + log])


func _write(path: String, content: String) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	return check(f != null and f.store_string(content), "wrote " + path.get_file())


func _fixture(preset: ConfigFile) -> void:
	# CI has no installed gen files or export templates. A pack-only export still uses the real exporter.
	var scratch := OS.get_temp_dir().path_join("ship_picture_export_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var project := scratch.path_join("project")
	for dir in [ADDON, "main", FIXTURE_SHIP.trim_prefix("res://"), "gen/damage", "gen/wreck", "fixture/test"]:
		if not check(DirAccess.make_dir_recursive_absolute(project.path_join(dir)) == OK, "created " + dir):
			return
	for rel in [ADDON + "plugin.cfg", ADDON + "plugin.gd", "main/ship_export_graph.gd"]:
		if not check(DirAccess.copy_absolute("res://" + rel, project.path_join(rel)) == OK, "copied " + rel):
			return
	if not _write(project.path_join("project.godot"), """config_version=5
[application]
config/name="ShipPictureExportFixture"
[editor_plugins]
enabled=%s
[rendering]
renderer/rendering_method="gl_compatibility"
""" % var_to_str(ProjectSettings.get_setting("editor_plugins/enabled", PackedStringArray()))):
		return
	preset.set_value("preset.0.options", "shader_baker/enabled", false)
	if not check(preset.save(project.path_join("export_presets.cfg")) == OK, "copied the Windows preset"):
		return

	var jpg := Image.create_empty(4, 4, false, Image.FORMAT_RGB8)
	jpg.fill(Color.ORANGE)
	for name in ["damage.jpg", "wreck.jpg", "duplicate.jpg"]:
		if not check(jpg.save_jpg(project.path_join(FIXTURE_SHIP.trim_prefix("res://") + name)) == OK, "created " + name):
			return

	# Save native binary scenes after import, just as the real ship builder does. A scene the preset excludes
	# references the duplicate, so the test also catches a scan that treats excluded files as roots.
	var builder := """extends SceneTree

func _initialize() -> void:
	for row in %s:
		var sprite := Sprite2D.new()
		sprite.texture = load(row[1]) as Texture2D
		var scene := PackedScene.new()
		var ok := sprite.texture != null and scene.pack(sprite) == OK and ResourceSaver.save(scene, row[0]) == OK
		sprite.free()
		if not ok:
			quit(1)
			return
	quit()
""" % str([[DAMAGE, FIXTURE_SHIP + "damage.jpg"], [WRECK, FIXTURE_SHIP + "wreck.jpg"],
		["res://fixture/test/ignored.scn", FIXTURE_SHIP + "duplicate.jpg"]])
	if not _write(project.path_join("fixture/test/build.gd"), builder):
		return
	var pack := scratch.path_join("fixture.pck")
	if not _child(project, ["--import"]) or not _child(project, ["--script", "res://fixture/test/build.gd"]):
		return
	if not _child(project, ["--export-pack", "Windows Desktop", pack]):
		return

	var receipt := FileAccess.get_file_as_string(pack.get_basename() + ".ship-picture-excludes.txt")
	check(receipt == "# 1 unreferenced ship pictures excluded\n" + FIXTURE_SHIP + "duplicate.jpg",
		"export receipt lists exactly the unreferenced duplicate")
	if not check(ProjectSettings.load_resource_pack(pack, false), "mounted the fixture PCK"):
		return
	for row in [[DAMAGE, "damage.jpg"], [WRECK, "wreck.jpg"]]:
		var scene := ResourceLoader.load(row[0]) as PackedScene
		var sprite := scene.instantiate() as Sprite2D if scene else null
		check(sprite != null and sprite.texture != null and sprite.texture.resource_path == FIXTURE_SHIP + row[1],
			row[0] + " loads with its imported JPG in the PCK")
		if sprite != null:
			sprite.free()
	check(not ResourceLoader.exists(FIXTURE_SHIP + "duplicate.jpg")
		and not FileAccess.file_exists(FIXTURE_SHIP + "duplicate.jpg.import")
		and not FileAccess.file_exists(FIXTURE_SHIP + "duplicate.jpg"), "unreferenced duplicate JPG is absent from the PCK")


func _run() -> void:
	var preset := ConfigFile.new()
	if check(preset.load(PRESETS) == OK, "read the Windows export preset"):
		_check_preset(str(preset.get_value("preset.0", "exclude_filter", "")).split(",", false))
		_fixture(preset)
	print("SHIP_PICTURES_EXPORT " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)
