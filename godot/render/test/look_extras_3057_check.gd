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
#     authored_look + rim_soft + rim; Glasswrights: authored_look only, SOFT_RIM False) and one negative hull whose key survives
#     with value 0 (Artoo, PR 3060). Fails if the built scene or LOOK.hull loses a flag or an authored value, if a material
#     without extras gains one, or if the negative hull is not caught.
#   --ships <folder> [--codes A,B]: real shipped hulls (on Ryan's PC: build\godot\assets\ships). Copies nothing, builds into
#     user://, reads each source glb's own JSON too. Fails if a baked (stack-painted) hull's source glb carries no flag (an export
#     drop), if authored_look is present but not 1, if the built scene has fewer authored or rim_soft materials than the source
#     (an import drop), or if LOOK.hull does not draw a flagged material with its authored rim, ao_light and soft rim mark.
#   godot --headless --path godot --script res://render/test/look_extras_3057_check.gd [-- --ships <folder> [--codes A,B]]
# Prints LOOK EXTRAS PASS or FAIL; exit 0 only on PASS.

const LOOK := preload("res://render/look.gd")
const FIXTURE := "res://render/test/fixtures/T560_fx/T560_fx.glb"
const FLAGS := ["authored_look", "rim_soft"]
# fixture hulls: code -> [faction, extras on the hull and parts materials]
const FIXTURES := {
	"ZZ3057A": ["voidsworn", {"authored_look": 1, "rim_soft": 1, "rim": 0.03, "rim_tint": 0.2, "ao_light": 0.93}],
	# issue 4977: under the faction's 0.55 floor, so it passes only when LOOK.hull lets an authored value stand
	"ZZ3057B": ["ithar", {"authored_look": 1, "rim": 0.04, "rim_tint": 0.1, "ao_light": 0.25}],
	# Artoo on PR 3060: the negative case. The key survives but its value is not 1, so look.gd's authored branch is off;
	# consumer_problems() must name it, so a real hull in that state can never pass.
	"ZZ3057C": ["voidsworn", {"authored_look": 0, "rim_soft": 1, "rim": 0.03, "rim_tint": 0.2, "ao_light": 0.93}],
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


# look.gd's own test for the authored branch (hull(): ex.get("authored_look", 0) == 1), never a bare has()
static func authored_on(ex: Dictionary) -> bool:
	return ex.get("authored_look", 0) == 1


func active(mats: Dictionary) -> int:
	var n := 0
	for k in mats:
		if authored_on(mats[k]["extras"]):
			n += 1
	return n


# The extras look.gd reads off a hull material (hull(): authored_look, rim, rim_tint, ao_light, rim_soft).
const LOOK_KEYS := ["authored_look", "rim_soft", "rim", "rim_tint", "ao_light"]


# What went wrong for one painted material, judged against WANT, the extras put in (the fixture's input, or the source glb's
# own material extras by name), never against what the import kept (Artoo, PR 3060 on d2c43d06): EX, the built scene's
# extras, must keep every look key of WANT at its value, and LOOK, the material LOOK.hull made, must be drawn from WANT:
# authored_look == 1 turns the authored branch on, its rim (times the V2 READ response) and ao_light are WANT's, rim_soft sets
# the soft rim mark. Empty when the material is drawn as its paint stack meant.
static func consumer_problems(want: Dictionary, ex: Dictionary, look: BaseMaterial3D, faction: String) -> Array:
	var out := []
	for k in LOOK_KEYS:
		if want.has(k) and (not ex.has(k) or not is_equal_approx(float(ex[k]), float(want[k]))):
			out.append("%s %s in, %s built" % [k, str(want[k]), str(ex.get(k, "missing"))])
	if want.has("rim_soft") and not look.has_meta("look_rim_soft"):
		out.append("rim_soft in but LOOK.hull set no soft rim mark")
	if not want.has("authored_look"):
		return out
	if not authored_on(want):
		out.append("authored_look is %s, not 1: look.gd ignores the authored values" % str(want["authored_look"]))
		return out
	var resp: Array = (LOOK.v2_of("read") as Dictionary).get(faction, []) if LOOK.ship_look_v2_enabled() else []
	var rim := float(want.get("rim", 0.08)) * (float(resp[1]) if not resp.is_empty() else 1.0)
	if not is_equal_approx(look.rim, rim):
		out.append("LOOK.hull rim %.4f, authored %.4f" % [look.rim, rim])
	if LOOK.fleet_lighting_enabled() and want.has("ao_light"):
		var ao := float(want["ao_light"])   # issue 4977: no faction floor over an authored value
		if not is_equal_approx(look.ao_light_affect, ao):
			out.append("LOOK.hull ao_light %.3f, authored %.3f" % [look.ao_light_affect, ao])
	return out


func fixture_run() -> void:
	var ships := run.path_join("fixture_ships")
	for code: String in FIXTURES:
		write_fixture(ships.path_join(code).path_join(code + ".glb"), FIXTURES[code][1])
	var man := build(ships, [])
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
			var probs := consumer_problems(want, ex, look, faction)
			if authored_on(want):
				check(probs.is_empty(), "%s %s: LOOK.hull takes the authored values (%s)" % [code, nm, "; ".join(probs) if probs else "rim %.4f, ao_light %.3f" % [look.rim, look.ao_light_affect]])
			else:
				check(probs.size() == 1 and "not 1" in str(probs[-1]), "%s %s: a kept key with value %s is caught as inactive (%s)" % [code, nm, str(want["authored_look"]), "; ".join(probs)])
		check(painted >= 2, "%s: hull and parts materials found (%d)" % [code, painted])
		print("     %s %s: %d materials, authored_look 1 on %d, rim_soft on %d" % [code, faction, mats.size(), active(mats), count(mats, "rim_soft")])

	# Artoo on PR 3060 (d2c43d06): an import that keeps authored_look 1 but loses rim and ao_light must fail. Plant it on a
	# built Sunward material: its extras cut down to authored_look 1 alone, then LOOK.hull as the game calls it.
	var a_code := "ZZ3057A"
	if man.has(a_code):
		var ps = load(str(man[a_code]["res"]))
		var root: Node = (ps as PackedScene).instantiate()
		var planted := false
		for mi: MeshInstance3D in root.find_children("*", "MeshInstance3D", true, false):
			for i in mi.mesh.get_surface_count():
				var m := mi.get_active_material(i)
				if planted or m == null or not m.resource_name.ends_with("_hull"):
					continue
				var lost := m.duplicate() as BaseMaterial3D
				lost.set_meta("extras", {"authored_look": 1, "rim_soft": 1})
				var look := LOOK.hull(lost, "voidsworn", true) as BaseMaterial3D
				var probs := consumer_problems(FIXTURES[a_code][1], lost.get_meta("extras"), look, "voidsworn")
				var named := "; ".join(probs)
				check("rim 0.03 in" in named and "ao_light 0.93 in" in named and "LOOK.hull rim" in named,
					"a lost rim and ao_light under a kept authored_look 1 is caught (%s)" % named)
				planted = true
		root.free()
		check(planted, "the lost-value case was planted")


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
		var src_on := 0
		var src_ex := {}
		for m: Dictionary in src.get("materials", []):
			var mex: Dictionary = m.get("extras", {})
			src_ex[str(m.get("name", ""))] = mex
			for flag in FLAGS:
				if mex.has(flag):
					src_flags[flag] = int(src_flags.get(flag, 0)) + 1
			if authored_on(mex):
				src_on += 1
			elif mex.has("authored_look"):
				check(false, "%s %s: the source glb has authored_look %s, not 1 (export)" % [code, str(m.get("name", "")), str(mex["authored_look"])])
		if baked:
			check(src_on > 0 or src_flags.has("rim_soft"), "%s: the stack-painted source glb carries authored_look 1 or rim_soft (export)" % code)
		if not man.has(code):
			check(false, "%s: built into the ship cache" % code)
			continue
		if faction == "":
			faction = "hegemony"   # a hull the repo manifest does not list: LOOK.hull's own fallback faction
		var mats := built_materials(str(man[code]["res"]), faction)
		for flag in FLAGS:
			check(count(mats, flag) >= int(src_flags.get(flag, 0)), "%s: %s on %d source materials, %d built" % [code, flag, int(src_flags.get(flag, 0)), count(mats, flag)])
		check(active(mats) >= src_on, "%s: authored_look 1 on %d source materials, %d built" % [code, src_on, active(mats)])
		for nm: String in mats:
			var ex: Dictionary = mats[nm]["extras"]
			var want: Dictionary = src_ex.get(nm, {})
			if want.has("authored_look") or want.has("rim_soft") or ex.has("authored_look") or ex.has("rim_soft"):
				check(src_ex.has(nm), "%s %s: the built material is named in the source glb" % [code, nm])
				var probs := consumer_problems(want, ex, mats[nm]["look"] as BaseMaterial3D, faction)
				check(probs.is_empty(), "%s %s: LOOK.hull draws it as authored (%s)" % [code, nm, "; ".join(probs) if probs else "ok"])
		print("     %s %s baked=%s: %d materials, authored_look 1 on %d, rim_soft on %d" % [code, faction, baked, mats.size(), active(mats), count(mats, "rim_soft")])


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
