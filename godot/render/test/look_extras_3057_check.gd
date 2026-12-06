extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 3057 (Neon visual audit Dec 6, section 2): do the paint stack's glTF material extras (authored_look, rim_soft; written by
# tools/blender/kits/shared/paint_stack.py) reach render/look.gd on the game's real load path? That path is: the ship glb in
# assets/ships/<CODE>/ -> render/build_assets.gd --ships-only (GLTFDocument + generate_scene, packed to gen/ships/<CODE>.scn)
# -> ShipView loads the .scn -> LOOK.hull(material, faction) reads the material's meta "extras".
# This check runs the real asset builder as its own Godot process into user:// (never the project's gen/), loads each built scene,
# counts materials carrying each flag, and runs LOOK.hull on them.
#
# Two modes:
#   default (GitHub): two fixture hulls made from the T560 turret test glb with the extras two faction stacks write (Sunward:
#     authored_look + rim_soft + rim; Glasswrights: authored_look only, SOFT_RIM False). Fails if the built scene or LOOK.hull
#     loses a flag, or if a material without extras gains one.
#   --ships <folder> [--codes A,B]: real shipped hulls (on Ryan's PC: build\godot\assets\ships). Copies nothing, builds into
#     user://, reads each source glb's own JSON too. Fails if a baked (stack-painted) hull's source glb carries no flag (an export
#     drop), or if any flag in the source glb is missing from the built scene (an import drop).
#   godot --headless --path godot --script res://render/test/look_extras_3057_check.gd [-- --ships <folder> [--codes A,B]]
# Prints LOOK EXTRAS PASS or FAIL; exit 0 only on PASS.

const LOOK := preload("res://render/look.gd")
const FIXTURE := "res://render/test/fixtures/T560_fx/T560_fx.glb"
const FLAGS := ["authored_look", "rim_soft"]
# fixture hulls: code -> [faction, extras on the hull and parts materials]
const FIXTURES := {
	"ZZ3057A": ["voidsworn", {"authored_look": 1, "rim_soft": 1, "rim": 0.03, "rim_tint": 0.2, "ao_light": 0.93}],
	"ZZ3057B": ["ithar", {"authored_look": 1, "rim": 0.04, "rim_tint": 0.1, "ao_light": 0.93}],
}

var fails := 0
var run := ""


func _init() -> void:
	GUARD.arm(self, "look_extras_3057_check", 600.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, what: String) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


static func glb_json(path: String) -> Dictionary:
	var b := FileAccess.get_file_as_bytes(path)
	if b.size() < 20 or b.decode_u32(0) != 0x46546C67 or b.decode_u32(16) != 0x4E4F534A:
		return {}
	var j = JSON.parse_string(b.slice(20, 20 + b.decode_u32(12)).get_string_from_utf8())
	return j if j is Dictionary else {}


# the fixture glb with extras put on its hull and parts materials (the inside material keeps none, as export7 leaves it)
func write_fixture(dst: String, extras: Dictionary) -> void:
	var b := FileAccess.get_file_as_bytes(FIXTURE)
	var n := b.decode_u32(12)
	var j: Dictionary = JSON.parse_string(b.slice(20, 20 + n).get_string_from_utf8())
	for m: Dictionary in j.get("materials", []):
		var nm := str(m.get("name", ""))
		if nm.ends_with("_hull") or nm.ends_with("_parts"):
			m["extras"] = extras.duplicate()
	var js := JSON.stringify(j).to_utf8_buffer()
	while js.size() % 4 != 0:
		js.append(0x20)
	var rest := b.slice(20 + n)
	var head := PackedByteArray()
	head.resize(20)
	head.encode_u32(0, 0x46546C67)
	head.encode_u32(4, 2)
	head.encode_u32(8, 20 + js.size() + rest.size())
	head.encode_u32(12, js.size())
	head.encode_u32(16, 0x4E4F534A)
	DirAccess.make_dir_recursive_absolute(dst.get_base_dir())
	var f := FileAccess.open(dst, FileAccess.WRITE)
	f.store_buffer(head + js + rest)
	f.close()


func build(ships: String, codes: Array) -> Dictionary:
	# the real builder, as tools/recipe/7_export.bat runs it after an install, into this run's own cache
	var gen := run.path_join("gen")
	var src := ships
	if not codes.is_empty():
		# only the named hulls: a folder of links would be platform-specific, so build from a copy of each glb and its maps
		src = run.path_join("ships")
		for code: String in codes:
			var from := ships.path_join(code)
			var to := src.path_join(code)
			DirAccess.make_dir_recursive_absolute(to)
			for fn in DirAccess.get_files_at(from):
				DirAccess.copy_absolute(from.path_join(fn), to.path_join(fn))
	var out := []
	var code := OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script",
		"res://render/build_assets.gd", "--", "--ships-only", "--ships", src, "--gen", gen], out, true)
	var log := "\n".join(out)
	if "SCRIPT ERROR" in log:
		printerr(log)
	check(code == 0 and not "SCRIPT ERROR" in log, "the asset builder ran (--ships-only), exit %d" % code)
	var m = JSON.parse_string(FileAccess.get_file_as_string(gen.path_join("manifest.json")))
	return (m as Dictionary).get("ships", {}) if m is Dictionary else {}


# {material name: extras} for every material in the built scene, plus LOOK.hull's verdict per material
func built_materials(scn: String, faction: String) -> Dictionary:
	var ps = load(scn)
	if not ps is PackedScene:
		return {}
	var root: Node = (ps as PackedScene).instantiate()
	var out := {}
	for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
		if mi.mesh == null:
			continue
		for i in mi.mesh.get_surface_count():
			var m := mi.get_active_material(i)
			if m == null or out.has(m.resource_name):
				continue
			var ex = m.get_meta("extras", {})
			var made: Material = LOOK.hull(m, faction, true)
			out[m.resource_name] = {"extras": ex if ex is Dictionary else {}, "look": made}
	root.free()
	return out


func count(mats: Dictionary, flag: String) -> int:
	var n := 0
	for k in mats:
		if (mats[k]["extras"] as Dictionary).has(flag):
			n += 1
	return n


func fixture_run() -> void:
	var ships := run.path_join("fixture_ships")
	for code: String in FIXTURES:
		write_fixture(ships.path_join(code).path_join(code + ".glb"), FIXTURES[code][1])
	var man := build(ships, [])
	var v2 := LOOK.ship_look_v2_enabled()
	for code: String in FIXTURES:
		var faction: String = FIXTURES[code][0]
		var want: Dictionary = FIXTURES[code][1]
		check(man.has(code), "%s: built into the ship cache" % code)
		if not man.has(code):
			continue
		var mats := built_materials(str(man[code]["res"]), faction)
		var painted := 0
		for nm: String in mats:
			var ex: Dictionary = mats[nm]["extras"]
			var look := mats[nm]["look"] as BaseMaterial3D
			var is_painted := nm.ends_with("_hull") or nm.ends_with("_parts")
			if not is_painted:
				check(ex.is_empty() and not look.has_meta("look_rim_soft"), "%s %s: an unpainted surface gains no flag" % [code, nm])
				continue
			painted += 1
			for flag in FLAGS:
				check(ex.has(flag) == want.has(flag), "%s %s: %s %s in the built scene" % [code, nm, flag, "kept" if want.has(flag) else "absent"])
			check(look.has_meta("look_rim_soft") == want.has("rim_soft"), "%s %s: LOOK.hull %s the soft rim mark" % [code, nm, "sets" if want.has("rim_soft") else "leaves off"])
			# the authored branch: the rim comes from the extras (times the V2 READ response), not the faction's READ row
			var resp: Array = (LOOK.v2_of("read") as Dictionary).get(faction, []) if v2 else []
			var rim := float(want["rim"]) * (float(resp[1]) if not resp.is_empty() else 1.0)
			check(is_equal_approx(look.rim, rim), "%s %s: LOOK.hull takes the authored rim %.4f (got %.4f)" % [code, nm, rim, look.rim])
			if LOOK.fleet_lighting_enabled():
				check(look.ao_light_affect >= 0.93 - 0.0001, "%s %s: LOOK.hull takes the authored ao_light (got %.3f)" % [code, nm, look.ao_light_affect])
		check(painted >= 2, "%s: hull and parts materials found (%d)" % [code, painted])
		print("     %s %s: %d materials, authored_look on %d, rim_soft on %d" % [code, faction, mats.size(), count(mats, "authored_look"), count(mats, "rim_soft")])


func real_run(ships: String, codes: Array) -> void:
	if codes.is_empty():
		for d in DirAccess.get_directories_at(ships):
			if FileAccess.file_exists(ships.path_join(d).path_join(d + ".glb")):
				codes.append(d)
	check(not codes.is_empty(), "shipped hulls found in %s" % ships)
	var man := build(ships, codes)
	var rm = JSON.parse_string(FileAccess.get_file_as_string("res://assets/ships/manifest.json"))
	var repo_ships: Dictionary = (rm as Dictionary).get("ships", {}) if rm is Dictionary else {}
	for code: String in codes:
		var src := glb_json(ships.path_join(code).path_join(code + ".glb"))
		var aex: Dictionary = src.get("asset", {}).get("extras", {})
		var baked := not bool(aex.get("unbaked", false)) and not (src.get("images", []) as Array).is_empty()
		var faction := str(aex.get("faction", repo_ships.get(code, {}).get("faction", "")))
		var src_flags := {}
		for m: Dictionary in src.get("materials", []):
			for flag in FLAGS:
				if (m.get("extras", {}) as Dictionary).has(flag):
					src_flags[flag] = int(src_flags.get(flag, 0)) + 1
		if baked:
			check(not src_flags.is_empty(), "%s: the stack-painted source glb carries authored_look or rim_soft (export)" % code)
		if not man.has(code):
			check(false, "%s: built into the ship cache" % code)
			continue
		var mats := built_materials(str(man[code]["res"]), faction if faction != "" else "hegemony")
		for flag in FLAGS:
			check(count(mats, flag) >= int(src_flags.get(flag, 0)), "%s: %s on %d source materials, %d built" % [code, flag, int(src_flags.get(flag, 0)), count(mats, flag)])
		var soft := 0
		for nm in mats:
			if (mats[nm]["look"] as Material).has_meta("look_rim_soft"):
				soft += 1
		check(soft == count(mats, "rim_soft"), "%s: LOOK.hull marks every rim_soft material (%d of %d)" % [code, soft, count(mats, "rim_soft")])
		print("     %s %s baked=%s: %d materials, authored_look on %d, rim_soft on %d" % [code, faction, baked, mats.size(), count(mats, "authored_look"), count(mats, "rim_soft")])


func _run() -> void:
	run = "user://look_extras_3057/%d" % Time.get_unix_time_from_system()
	DirAccess.make_dir_recursive_absolute(run)
	run = ProjectSettings.globalize_path(run)
	var a := OS.get_cmdline_user_args()
	var ships := ""
	var codes := []
	for i in a.size():
		if a[i] == "--ships" and i + 1 < a.size():
			ships = a[i + 1]
		elif a[i] == "--codes" and i + 1 < a.size():
			codes = Array(a[i + 1].split(",", false))
	if ships == "":
		fixture_run()
	else:
		real_run(ships, codes)
	print("LOOK EXTRAS " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)
