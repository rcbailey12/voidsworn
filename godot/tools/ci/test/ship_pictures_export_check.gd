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
const IGNORED := "res://fixture/test/ignored.scn"
const DECOYS := ["fixture/test/stale.jpg", "fixture/test/collision.jpg", "fixture/test/collision_copy.jpg"]
const DUPLICATE := FIXTURE_SHIP + "duplicate.jpg"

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


func _copy(from: String, to: String, rel: String) -> bool:
	return check(DirAccess.copy_absolute(from.path_join(rel), to.path_join(rel)) == OK, "copied " + rel)


func _import_uid(path: String, replacement := "") -> String:
	var config := ConfigFile.new()
	if not check(config.load(path) == OK and config.has_section_key("remap", "uid"), "read import UID in " + path.get_file()):
		return ""
	var uid: String = config.get_value("remap", "uid")
	if not replacement.is_empty():
		config.set_value("remap", "uid", replacement)
		if not check(config.save(path) == OK, "changed import UID in " + path.get_file()):
			return ""
	return uid


func _write_jpgs(project: String) -> bool:
	var jpg := Image.create_empty(4, 4, false, Image.FORMAT_RGB8)
	jpg.fill(Color.ORANGE)
	for name in ["damage.jpg", "wreck.jpg", "duplicate.jpg"]:
		if not check(jpg.save_jpg(project.path_join(FIXTURE_SHIP.trim_prefix("res://") + name)) == OK, "created " + name):
			return false
	for rel in DECOYS:
		if not check(DirAccess.copy_absolute(project.path_join(DUPLICATE.trim_prefix("res://")), project.path_join(rel)) == OK,
				"created " + rel):
			return false
	return true


func _fixture(preset: ConfigFile) -> void:
	# CI has no installed gen files or export templates. A pack-only export still uses the real exporter.
	var scratch := OS.get_temp_dir().path_join("ship_picture_export_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	var donor := scratch.path_join("builder")
	var project := scratch.path_join("export")
	var ship_dir := FIXTURE_SHIP.trim_prefix("res://")
	var project_settings := """config_version=5
[application]
config/name="ShipPictureExportFixture"
[rendering]
renderer/rendering_method="gl_compatibility"
[editor_plugins]
enabled=%s
"""
	for p in [donor, project]:
		for dir in [ship_dir, "gen/damage", "gen/wreck", "fixture/test"]:
			if not check(DirAccess.make_dir_recursive_absolute(p.path_join(dir)) == OK, "created " + dir):
				return
		var plugins := PackedStringArray(["res://" + ADDON + "plugin.cfg"]) if p == project \
			else PackedStringArray(["res://fixture/test/plugin.cfg"])
		if not _write(p.path_join("project.godot"), project_settings % var_to_str(plugins)):
			return
	for dir in [ADDON, "main"]:
		if not check(DirAccess.make_dir_recursive_absolute(project.path_join(dir)) == OK, "created " + dir):
			return
	for rel in [ADDON + "plugin.cfg", ADDON + "plugin.gd", "main/ship_export_graph.gd"]:
		if not _copy("res://", project, rel):
			return
	preset.set_value("preset.0.options", "shader_baker/enabled", false)
	if not check(preset.save(project.path_join("export_presets.cfg")) == OK, "copied the Windows preset"):
		return

	if not _write_jpgs(donor):
		return

	# Save compressed binary scenes in the editor, so the saver writes the external JPGs' UIDs too.
	var builder := """@tool
extends EditorPlugin

func _enter_tree() -> void:
	EditorInterface.get_resource_filesystem().filesystem_changed.connect(_build_scenes)

func _build_scenes() -> void:
	var rows := %s
	for row in rows:
		if not ResourceLoader.exists(row[1]):
			return
	EditorInterface.get_resource_filesystem().filesystem_changed.disconnect(_build_scenes)
	for row in rows:
		var sprite := Sprite2D.new()
		sprite.texture = load(row[1]) as Texture2D
		var scene := PackedScene.new()
		var ok := sprite.texture != null and scene.pack(sprite) == OK \
			and ResourceSaver.save(scene, row[0], ResourceSaver.FLAG_COMPRESS) == OK
		sprite.free()
		if not ok:
			push_error("could not build " + row[0])
""" % str([[DAMAGE, FIXTURE_SHIP + "damage.jpg"], [WRECK, FIXTURE_SHIP + "wreck.jpg"], [IGNORED, DUPLICATE]])
	if not _write(donor.path_join("fixture/test/build.gd"), builder) \
			or not _write(donor.path_join("fixture/test/plugin.cfg"), '[plugin]\nname="Builder"\nscript="build.gd"') \
			or not _child(donor, ["--import"]):
		return

	# Warm a separate checkout. The donor's old damage UID now belongs to stale.jpg, not damage.jpg.
	# The two collision JPGs both claim the old wreck UID. The preset excludes the decoys and their UID map entries.
	var damage_uid := _import_uid(donor.path_join(ship_dir + "damage.jpg.import"))
	var wreck_uid := _import_uid(donor.path_join(ship_dir + "wreck.jpg.import"))
	if damage_uid.is_empty() or wreck_uid.is_empty():
		return
	for rel in [ship_dir + "damage.jpg", DUPLICATE.trim_prefix("res://"), DECOYS[0], DECOYS[1]]:
		for suffix in ["", ".import"]:
			if not _copy(donor, project, rel + suffix):
				return
	for row in [[ship_dir + "damage.jpg", ResourceUID.id_to_text(ResourceUID.create_id())], [DECOYS[0], damage_uid],
			[DECOYS[1], wreck_uid]]:
		if _import_uid(project.path_join(row[0] + ".import"), row[1]).is_empty():
			return
	if not _child(project, ["--import"]):
		return
	# Copy the PC-built resources into the warm tree with their import metadata but no .uid files.
	for p in [ship_dir + "wreck.jpg", ship_dir + "wreck.jpg.import", DECOYS[2], DECOYS[2] + ".import",
			DAMAGE.trim_prefix("res://"), WRECK.trim_prefix("res://"), IGNORED.trim_prefix("res://")]:
		if not _copy(donor, project, p):
			return
	if _import_uid(project.path_join(ship_dir + "wreck.jpg.import"), ResourceUID.id_to_text(ResourceUID.create_id())).is_empty() \
			or _import_uid(project.path_join(DECOYS[2] + ".import"), wreck_uid).is_empty() \
			or not _child(project, ["--import"]):
		return

	var probe := """extends SceneTree

func _initialize() -> void:
	for row in %s:
		var deps := ResourceLoader.get_dependencies(row[0])
		var uid := ResourceUID.text_to_id(row[1])
		var resolved := ResourceUID.get_id_path(uid) if ResourceUID.has_id(uid) else ""
		if deps.size() != 1 or deps[0].get_slice("::", 0) != row[1] or deps[0].get_slice("::", 2) != row[2] \
				or ResourceLoader.get_resource_uid(row[2]) == uid or resolved not in row[3] \
				or not ResourceLoader.exists(resolved):
			printerr("FAIL: expected copied scene and conflicting UID path: ", row, " deps: ", deps, " UID path: ", resolved)
			quit(1)
			return
	quit()
""" % str([[DAMAGE, damage_uid, FIXTURE_SHIP + "damage.jpg", ["res://" + DECOYS[0]]],
		[WRECK, wreck_uid, FIXTURE_SHIP + "wreck.jpg", ["res://" + DECOYS[1], "res://" + DECOYS[2]]]])
	var probe_path := scratch.path_join("probe.gd")
	if not _write(probe_path, probe) or not _child(project, ["--script", probe_path]):
		return
	var pack := scratch.path_join("fixture.pck")
	if not _child(project, ["--export-pack", "Windows Desktop", pack]):
		return
	var receipt := FileAccess.get_file_as_string(pack.get_basename() + ".ship-picture-excludes.txt")
	var lines := receipt.split("\n", false)
	check(lines.slice(1) == PackedStringArray([DUPLICATE]), "export receipt drops only the unreferenced duplicate, got " + str(lines))
	var header := receipt.get_slice("\n", 0)
	check(header.begins_with("# 1 unreferenced ship pictures excluded; roots ") and header.get_slice(",", 0).get_slice("roots ", 1).to_int() >= 2
		and header.ends_with(", gen/wreck pictures 1, gen/damage pictures 1, missing generated ship picture sources 0"),
		"receipt counts the export roots and generated ship pictures, got " + header)

	# Use a fresh process so the pack supplies its own UID cache, as in the shipped game.
	var verify := """extends SceneTree

func _initialize() -> void:
	var ok := true
	for row in %s:
		var scene := ResourceLoader.load(row[0]) as PackedScene
		var sprite := scene.instantiate() as Sprite2D if scene else null
		if sprite == null or sprite.texture == null or sprite.texture.resource_path != row[1]:
			printerr("FAIL: ", row[0], " does not load with its intended JPG ", row[1])
			ok = false
		if sprite != null:
			sprite.free()
	var duplicate := %s
	if ResourceLoader.exists(duplicate) or FileAccess.file_exists(duplicate + ".import") or FileAccess.file_exists(duplicate):
		printerr("FAIL: unreferenced picture in pack: ", duplicate)
		ok = false
	quit(0 if ok else 1)
""" % [str([[DAMAGE, FIXTURE_SHIP + "damage.jpg"], [WRECK, FIXTURE_SHIP + "wreck.jpg"]]), var_to_str(DUPLICATE)]
	var verify_path := scratch.path_join("verify.gd")
	if _write(verify_path, verify):
		_child(scratch, ["--main-pack", pack, "--script", verify_path])


func _run() -> void:
	var preset := ConfigFile.new()
	if check(preset.load(PRESETS) == OK, "read the Windows export preset"):
		_check_preset(str(preset.get_value("preset.0", "exclude_filter", "")).split(",", false))
		_fixture(preset)
	print("SHIP_PICTURES_EXPORT " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)
