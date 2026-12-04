extends SceneTree
# Issue 1205 (R333): one source for faction colours. hull_table's FAC3D table set engine, weapon and shield colours that
# overrode fx/faction_looks.json (Eclipse all green instead of violet with a green weapon core). This check fails if any
# GDScript under godot/ reads or defines FAC3D again, and proves the colours the old readers now use (fx/faction_look.gd
# engine, weapon, shield) are the json's own, including Eclipse violet and a hit colour for the factions without shields.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FLOOK := preload("res://fx/faction_look.gd")
const HT := preload("res://render/hull_table.gd")
const MAP := preload("res://ui/campaign/map3d_system.gd")
const ORDERS := preload("res://ui/theme/orders_kit.gd")
const CRAFT := preload("res://render/squadron_craft.gd")
const FACS := ["voidsworn", "hegemony", "corsair", "chorus", "ithar", "deathless"]
const PALETTE_READERS := ["res://ui/campaign/map3d_system.gd", "res://render/squadron_craft.gd", "res://render/hull_table.gd"]
var fails := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "faction_colour_source_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		push_error("FACTION COLOUR FAIL: " + message)


func _scan(dir: String, out: Array) -> void:
	for d in DirAccess.get_directories_at(dir):
		if d.begins_with(".") or d == "gen":
			continue
		_scan(dir.path_join(d), out)
	for f in DirAccess.get_files_at(dir):
		if f.ends_with(".gd"):
			out.append(dir.path_join(f))


func _check_local_palettes() -> void:
	# Match faction-keyed values, including arrays or dictionaries split across lines. Geometry and animation tables
	# may still use faction keys, but those entries must not contain colour literals.
	var key := "(?:\"|')(?:%s)(?:\"|')\\s*:\\s*" % "|".join(FACS)
	var literal := "(?:\\b(?:Color(?:8)?|Vector3)\\s*\\(|\\bColor\\.(?:[A-Z_]+|html\\s*\\(|from_\\w+\\s*\\()|[\"']#?[0-9a-fA-F]{6,8}[\"'])"
	var entry := RegEx.create_from_string(key + "(\\[(?:[^\\[\\]]|\\[[^\\[\\]]*\\])*\\]|\\{(?:[^{}]|\\{[^{}]*\\})*\\}|" + literal + ")")
	var colour := RegEx.create_from_string(literal + "|\\[\\s*(?:\\d*\\.\\d+|\\d+)\\s*,\\s*(?:\\d*\\.\\d+|\\d+)\\s*,\\s*(?:\\d*\\.\\d+|\\d+)")
	for path in PALETTE_READERS:
		var source := FileAccess.get_file_as_string(path)
		check(not source.is_empty(), "could not read " + path)
		for hit in entry.search_all(source):
			check(colour.search(hit.get_string(1)) == null, "%s has a local faction colour entry: %s" % [path, hit.get_string()])


func _check_finish(fac: String, src: Dictionary) -> void:
	var finish: Dictionary = src.get("hull_finish", {})
	var base := str(finish.get("base", ""))
	var trim := str(finish.get("trim", ""))
	check(Color.html_is_valid(base) and Color.html_is_valid(trim) and finish.has_all(["metallic", "roughness"]),
		fac + " is missing its hull finish")
	if not Color.html_is_valid(base) or not Color.html_is_valid(trim) or not finish.has_all(["metallic", "roughness"]):
		return
	check(HT.finish(fac) == [base, finish["metallic"], finish["roughness"]], fac + " fallback finish does not match the json")
	var map := MAP.look(fac)
	var accent := ORDERS.faction_accent(fac)
	check(map["text"] == accent and map["light"] == accent, fac + " map accent does not match the front end")
	check(map["base"] == Color.html(base) and map["main"] == Color.html(trim), fac + " map paint does not match the json")
	var system := MAP.new()
	var env := Environment.new()
	system.sky(env, fac, 1)
	var sky := env.sky.sky_material as ShaderMaterial
	for i in 3:
		var rgb: Array = src["nebula"][i]
		check(sky.get_shader_parameter("c%d" % (i + 1)) == Vector3(rgb[0], rgb[1], rgb[2]),
			fac + " map sky does not match the json")
	var node := CRAFT.make(fac, CRAFT.kind_for({"fac": fac}))
	var mesh := (node.get_child(0) as MeshInstance3D).mesh
	check(mesh.get_surface_count() >= 2, fac + " squadron craft is missing base or trim")
	if mesh.get_surface_count() >= 2:
		var skin := mesh.surface_get_material(0) as ShaderMaterial
		var detail := mesh.surface_get_material(1) as ShaderMaterial
		check(skin != null and skin.get_shader_parameter("paint") == Color.html(base), fac + " squadron base does not match the json")
		check(detail != null and detail.get_shader_parameter("paint") == Color.html(trim), fac + " squadron trim does not match the json")
	node.free()


func _run() -> void:
	_check_local_palettes()
	var files: Array = []
	_scan("res://", files)
	check(files.size() > 50, "found only %d scripts under res://" % files.size())
	var word := "FAC" + "3D"   # split so this file does not match itself
	var re := RegEx.create_from_string("\\b" + word + "\\b")
	for p in files:
		var lines := FileAccess.get_file_as_string(p).split("\n")
		var hits: Array = []
		for i in lines.size():
			var code := lines[i]
			var hash_at := code.find("#")
			if hash_at >= 0:
				code = code.substr(0, hash_at)
			if re.search(code) != null:
				hits.append(i + 1)
		check(hits.is_empty(), "%s line(s) %s use %s; read faction colours from fx/faction_look.gd (faction_looks.json)" % [p, hits, word])
	FLOOK.reload()
	var raw = JSON.parse_string(FileAccess.get_file_as_string(FLOOK.PATH))
	check(raw is Dictionary, "cannot read " + FLOOK.PATH)
	if raw is Dictionary:
		for f in FACS:
			check(FLOOK.has(f), "faction_looks.json has no " + f)
			var src: Dictionary = raw.get(f, {})
			_check_finish(f, src)
			var eng = src.get("engine")
			var wpn = src.get("weapon")
			check(eng is Array and FLOOK.engine(f).is_equal_approx(Color(eng[0], eng[1], eng[2])), f + " engine is not the json's")
			check(wpn is Array and FLOOK.weapon(f).is_equal_approx(Color(wpn[0], wpn[1], wpn[2])), f + " weapon is not the json's")
			var sh = src.get("shield")
			var want: Array = sh if sh is Array else wpn
			check(FLOOK.shield(f).is_equal_approx(Color(want[0], want[1], want[2])), f + " shield (or its weapon stand-in) is not the json's")
	var e := FLOOK.engine("deathless")
	var w := FLOOK.weapon("deathless")
	check(e.b > e.g and e.r > e.g, "Eclipse engines are not violet: %s" % e)
	check(w.b > w.g and w.r > w.g, "Eclipse weapons are not violet: %s" % w)
	check(FLOOK.engine("hegemony").b > FLOOK.engine("hegemony").r, "Hegemony engines are not blue (Oct 26 ruling)")
	check(HT.finish("obj") == HT.finish("hegemony") and HT.finish("craft") == HT.finish("hegemony"),
		"generic craft and world objects use the neutral fallback finish")
	var eclipse := Color.html(HT.finish("deathless")[0])
	check(eclipse.b > eclipse.r and eclipse.r > eclipse.g, "Eclipse fallback paint must be violet-black, not green")
	print("faction_colour_source_check: %d scripts, %d checks, %d fails" % [files.size(), checks, fails])
	quit(1 if fails > 0 else 0)
