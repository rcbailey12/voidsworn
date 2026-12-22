extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 1438: main/export_ship_check.gd, the ship part of main.gd --check-export, on fixtures in user:// (GitHub has no
# gen folder and no export). It must pass a painted, complete row and fail each way a package can lose ship files:
# a missing damage scene, a scene whose texture file is gone, an unpainted ship, a mesh row that is not a mesh, and a
# source ship GLB left in the package. Issue 3081 adds a source ship picture (map or preview) left in the package, and a
# gen resource outside the manifest rows (a station scene) whose texture is gone; the micro-detail maps stay allowed.
#   godot --headless --path godot --script res://main/test/export_ship_check_test.gd
# Prints EXPORT_SHIP_CHECK PASS or FAIL; exit 0 only on PASS.

const Main := preload("res://main/main.gd")
const CHECK := preload("res://main/export_ship_check.gd")
const GRAPH := preload("res://main/ship_export_graph.gd")

var fails := 0


func _init() -> void:
	GUARD.arm(self, "export_ship_check_test")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, what: String) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func _scene(path: String, tex_path: String) -> void:
	var root := Node3D.new()
	root.name = "Ship"
	var mi := MeshInstance3D.new()
	mi.name = "Hull"
	mi.mesh = BoxMesh.new()
	if tex_path != "":
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = load(tex_path)
		mi.mesh.surface_set_material(0, mat)
	root.add_child(mi)
	mi.owner = root
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	check(ResourceSaver.save(ps, path) == OK, "fixture written: " + path.get_file())


func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()


func _has(arr: Array, part: String) -> bool:
	for s in arr:
		if str(s).contains(part):
			return true
	return false


# Issue 3949: build_assets records T2 alongside the fleet, while the station installers can write scenes directly.
func _check_stations(dir: String, good: Dictionary, tex: String) -> void:
	var gen := dir + "/gen_station"
	var cache := gen + "/ships/"
	var manifest := gen + "/manifest.json"
	DirAccess.make_dir_recursive_absolute(cache)
	var package := good.duplicate(true)
	_scene(cache + "ZZA.scn", tex)
	package.ships.ZZA.res = cache + "ZZA.scn"
	for code in ["station_T2", "station_outpost"]:
		var path: String = cache + code + ".scn"
		_scene(path, tex)
		package.ships[code] = {"res": path}
		_write(manifest, JSON.stringify(package))
		var result := CHECK.check(manifest, dir + "/ships")
		check(result.fails.is_empty(), "painted %s passes without a fleet entry: %s" % [code, result.fails])

	package.ships.erase("station_outpost")
	_scene(cache + "station_T2_debris.scn", tex)
	_scene(cache + "station_rig.scn", tex)
	_write(manifest, JSON.stringify(package))
	var r := CHECK.check(manifest, dir + "/ships")
	check(r.fails.is_empty(), "directly installed outpost, debris and rig pass: " + str(r.fails))
	package.ships.station_T2.res = cache + "ZZA.scn"
	_write(manifest, JSON.stringify(package))
	r = CHECK.check(manifest, dir + "/ships")
	check(_has(r.fails, "expected station scene"), "a station row pointing at a fleet ship fails: " + str(r.fails))
	package.ships.station_T2.res = cache + "station_T2.scn"
	_write(manifest, JSON.stringify(package))
	_scene(cache + "station_outpost.scn", "")
	r = CHECK.check(manifest, dir + "/ships")
	check(_has(r.fails, "station_outpost.scn") and _has(r.fails, "no painted surface"),
		"an unpainted directly installed outpost fails: " + str(r.fails))
	_scene(cache + "station_outpost.scn", tex)

	_scene(cache + "station_unknown.scn", tex)
	r = CHECK.check(manifest, dir + "/ships")
	check(r.fails == ["unexpected generated ship file: " + cache + "station_unknown.scn"],
		"an unlisted file in gen/ships fails: " + str(r.fails))
	package.ships.station_unknown = {"res": cache + "station_unknown.scn"}
	_scene(cache + "ROGUE.scn", tex)
	package.ships.ROGUE = {"res": cache + "ROGUE.scn"}
	_write(manifest, JSON.stringify(package))
	r = CHECK.check(manifest, dir + "/ships")
	check(r.fails.has("unexpected generated ship: station_unknown") and r.fails.has("unexpected generated ship: ROGUE"),
		"unknown station and ship rows fail: " + str(r.fails))


# Issue 4328: every looped music key the player reads (music_player.gd) must name a track the package has.
func _check_music(dir: String) -> void:
	var at := dir + "/music_refs"
	DirAccess.make_dir_recursive_absolute(at + "/music")
	var row := {"file": "zz.ogg"}
	_write(at + "/music/music.json", JSON.stringify({"tracks": {"zz": row}, "title": "zz", "map": "zz", "battle": "zz", "stings": "zz", "factions": "zz"}))
	var good := {"tracks": {"zz": row}, "pairs": {"a": ["zz", "zz"]}, "map_loops": {"1": "zz"}, "title_loop": "zz", "yard_loop": ["zz"]}
	for key in ["", "pairs", "map_loops", "title_loop", "yard_loop"]:
		var stems := good.duplicate(true)
		if key != "":
			stems[key] = "no_such_track"
		_write(at + "/music/stem_pairs.json", JSON.stringify(stems))
		var bad := []
		Main._check_audio(at, bad)
		var refs := bad.filter(func(s): return str(s).begins_with("invalid music track reference"))
		if key == "":
			check(refs.is_empty(), "sound music references pass: " + str(refs))
		else:
			check(refs == ["invalid music track reference: no_such_track"], "a %s naming a track that is not there fails: %s" % [key, str(refs)])


func _run() -> void:
	check(GRAPH.dep_path("uid://abc::Texture2D::res://assets/ships/A16_23/A16_23_base.jpg") ==
		"res://assets/ships/A16_23/A16_23_base.jpg", "dep_path reads the path out of a uid dependency")
	check(GRAPH.dep_path("res://a.jpg") == "res://a.jpg", "dep_path keeps a plain path")

	var dir := "user://export_ship_check_%d" % Time.get_ticks_usec()
	DirAccess.make_dir_recursive_absolute(dir + "/ships/ZZA")
	var img := Image.create(4, 4, false, Image.FORMAT_RGB8)
	img.fill(Color(0.8, 0.4, 0.1))
	var tex := dir + "/paint.res"
	var gone_tex := dir + "/gone.res"
	check(ResourceSaver.save(ImageTexture.create_from_image(img), tex) == OK, "fixture texture written")
	check(ResourceSaver.save(ImageTexture.create_from_image(img), gone_tex) == OK, "fixture texture 2 written")
	_scene(dir + "/zza.scn", tex)
	_scene(dir + "/zza_wreck.scn", tex)
	_scene(dir + "/plain.scn", "")
	_scene(dir + "/lost.scn", gone_tex)
	DirAccess.remove_absolute(gone_tex)
	var mesh := dir + "/box.tres"
	check(ResourceSaver.save(BoxMesh.new(), mesh) == OK, "fixture mesh written")
	# issue 3081: gen folders beside the manifest rows; gen_ok holds a station scene with its texture, gen_bad one without
	DirAccess.make_dir_recursive_absolute(dir + "/gen_ok")
	DirAccess.make_dir_recursive_absolute(dir + "/gen_bad")
	var gone2 := dir + "/gone2.res"
	check(ResourceSaver.save(ImageTexture.create_from_image(img), gone2) == OK, "fixture texture 3 written")
	_scene(dir + "/gen_ok/station_zz.scn", tex)
	_scene(dir + "/gen_bad/station_zz.scn", gone2)
	DirAccess.remove_absolute(gone2)
	var gen := dir + "/gen_ok"

	# 1. a complete package: painted ship and wreck, a hull mesh, no source GLB
	CHECK.WING.ship_manifest_path = dir + "/installed.json"
	CHECK.WING.ship_cache_dir = gen + "/ships"
	var installed := {"ships": {"ZZA": {"files": {"ZZA.glb": {}, "ZZA_wreck.glb": {}}}}}
	_write(CHECK.WING.ship_manifest_path, JSON.stringify(installed))
	var good := {"version": 3, "complete": true, "ships": {"ZZA": {"res": dir + "/zza.scn", "wreck": dir + "/zza_wreck.scn"}}, "hulls": {"ZZA": {"res": mesh}}}
	_write(dir + "/good.json", JSON.stringify(good))
	# the micro-detail maps the game loads (render/look.gd) are not source pictures
	DirAccess.make_dir_recursive_absolute(dir + "/ships/detail/mm_trial")
	_write(dir + "/ships/detail/zz_grain.png", "png")
	_write(dir + "/ships/detail/mm_trial/zz_n.png.import", "[remap]")
	var r: Dictionary = CHECK.check(dir + "/good.json", dir + "/ships", gen)
	check(r["fails"].is_empty(), "a complete package passes: " + str(r["fails"]))
	check(_has(r["notes"], "ships 1 (each painted), damage 0, wreck 1") and _has(r["notes"], "hulls 1"),
		"the counts note names what loaded: " + str(r["notes"]))
	check(_has(r["notes"], "other gen resources with every dependency packed: 1"), "the station scene in gen is checked: " + str(r["notes"]))
	# 1b. issue 4101: gen/hulls/* shadowed by gen/ships/* must stay excluded; unshadowed hulls still require packing.
	var shadowed := good.duplicate(true)
	shadowed["hulls"] = {"ZZA": {"res": gen + "/hulls/ZZA.res"}}
	_write(dir + "/shadowed.json", JSON.stringify(shadowed))
	r = CHECK.check(dir + "/shadowed.json", dir + "/ships", gen)
	check(r["fails"].is_empty() and _has(r["notes"], "shadowed excluded 1"),
		"a shadowed gen/hulls mesh excluded from the package passes: " + str(r))
	DirAccess.make_dir_recursive_absolute(gen + "/hulls")
	check(ResourceSaver.save(BoxMesh.new(), gen + "/hulls/ZZA.res") == OK, "leaked shadowed hull fixture written")
	r = CHECK.check(dir + "/shadowed.json", dir + "/ships", gen)
	check(_has(r["fails"], "shadowed hull mesh shipped: " + gen + "/hulls/ZZA.res"),
		"a shadowed gen/hulls mesh leaked into the package fails: " + str(r["fails"]))
	DirAccess.remove_absolute(gen + "/hulls/ZZA.res")
	var unshadowed := shadowed.duplicate(true)
	unshadowed["hulls"]["ZZU"] = {"res": gen + "/hulls/ZZU.res"}
	_write(dir + "/unshadowed.json", JSON.stringify(unshadowed))
	r = CHECK.check(dir + "/unshadowed.json", dir + "/ships", gen)
	check(_has(r["fails"], "hulls/ZZU") and _has(r["fails"], "not in the package"),
		"an unshadowed missing gen/hulls mesh still fails: " + str(r["fails"]))
	_check_stations(dir, good, tex)

	for key in ["ships", "complete", "next_ship", "empty"]:
		var partial := good.duplicate(true)
		match key:
			"next_ship": partial[key] = "ZZB"
			"empty": partial.ships = {}
			_: partial.erase(key)
		_write(dir + "/partial.json", JSON.stringify(partial))
		r = CHECK.check(dir + "/partial.json", dir + "/ships", gen)
		check(not r.fails.is_empty(), "reject invalid generation: " + key)
	installed.ships.ZZA.files["ZZA_damage.glb"] = {}
	installed.ships.ZZB = {"files": {"ZZB.glb": {}}, "cls": "Squadron", "faction": "test", "wing_role": "fighter"}
	_write(CHECK.WING.ship_manifest_path, JSON.stringify(installed))
	r = CHECK.check(dir + "/good.json", dir + "/ships", gen)
	check(_has(r.fails, "missing installed ship: ZZB") and _has(r.fails, "wing test|fighter missing generated model"),
		"a partial fleet and missing wing model both fail")
	check(_has(r.fails, "missing required damage"), "a dropped damage row fails")
	var wing := good.duplicate(true)
	wing.ships.ZZB = {"res": dir + "/zza.scn"}
	_write(dir + "/wing.json", JSON.stringify(wing))
	r = CHECK.check(dir + "/wing.json", dir + "/ships", gen)
	check(_has(r.fails, "wing test|fighter model") and _has(r.fails, "ZZB.scn"), "a missing selector scene fails even with its row")
	installed.ships.ZZA.files.erase("ZZA_damage.glb")
	installed.ships.erase("ZZB")
	_write(CHECK.WING.ship_manifest_path, JSON.stringify(installed))

	# 2. the same package with a source GLB left in it
	_write(dir + "/ships/ZZA/ZZA_wreck.glb", "glTF")
	r = CHECK.check(dir + "/good.json", dir + "/ships", gen)
	check(_has(r["fails"], "source ship glb shipped: " + dir + "/ships/ZZA/ZZA_wreck.glb"), "a shipped source GLB fails: " + str(r["fails"]))
	DirAccess.remove_absolute(dir + "/ships/ZZA/ZZA_wreck.glb")

	# 2b. issue 3081: source ship pictures left in the package (a map as the source file, a map as its import, a preview)
	DirAccess.make_dir_recursive_absolute(dir + "/ships/previews")
	_write(dir + "/ships/ZZA/ZZA_base.jpg", "jpg")
	_write(dir + "/ships/ZZA/ZZA_orm.png.import", "[remap]")
	_write(dir + "/ships/previews/ZZA.jpg", "jpg")
	r = CHECK.check(dir + "/good.json", dir + "/ships", gen)
	var pf: Array = r["fails"]
	check(_has(pf, "source ship picture shipped: " + dir + "/ships/ZZA/ZZA_base.jpg"), "a shipped source map fails: " + str(pf))
	check(_has(pf, "source ship picture shipped: " + dir + "/ships/ZZA/ZZA_orm.png"), "a shipped map import fails under its source name: " + str(pf))
	check(_has(pf, "source ship picture shipped: " + dir + "/ships/previews/ZZA.jpg"), "a shipped preview fails: " + str(pf))
	check(pf.size() == 3 and not _has(pf, "detail"), "exactly three picture fails, none for the micro-detail maps: " + str(pf))
	for f in ["/ships/ZZA/ZZA_base.jpg", "/ships/ZZA/ZZA_orm.png.import", "/ships/previews/ZZA.jpg"]:
		DirAccess.remove_absolute(dir + f)

	# A wreck can get its picture through an external material not in gen. The import must stay, but the adjacent
	# unreferenced import must still fail. Hold a cached texture to stand in for the imported picture in this fixture.
	var pic := dir + "/ships/ZZA/ZZA_base.jpg"
	var imported := ImageTexture.create_from_image(img)
	imported.take_over_path(pic)
	_write(pic + ".import", "[remap]")
	var material := dir + "/wreck_paint.tres"
	_write(material, '[gd_resource type="StandardMaterial3D" load_steps=2 format=3]\n\n' +
		'[ext_resource type="Texture2D" path="%s" id="1"]\n\n' % pic +
		'[resource]\nalbedo_texture = ExtResource("1")\n')
	var wreck_dir := dir + "/gen_wreck/wreck"
	DirAccess.make_dir_recursive_absolute(wreck_dir)
	_write(wreck_dir + "/zza.tscn", '[gd_scene load_steps=3 format=3]\n\n' +
		'[ext_resource type="Material" path="%s" id="1"]\n\n' % material +
		'[sub_resource type="BoxMesh" id="BoxMesh"]\nmaterial = ExtResource("1")\n\n' +
		'[node name="Wreck" type="MeshInstance3D"]\nmesh = SubResource("BoxMesh")\n')
	r = CHECK.check(dir + "/good.json", dir + "/ships", wreck_dir.get_base_dir())
	check(r["fails"].is_empty() and _has(r["notes"], "referenced ship picture imports loaded: 1"),
		"a ship picture referenced through a wreck material stays: " + str(r))
	imported.resource_path = ""
	DirAccess.remove_absolute(pic + ".import")
	r = CHECK.check(dir + "/good.json", dir + "/ships", wreck_dir.get_base_dir())
	check(_has(r["fails"], "missing dependencies") and _has(r["fails"], pic),
		"a missing picture in a wreck's external material fails: " + str(r["fails"]))

	# 2c. issue 3081: a gen scene outside the manifest rows whose texture is gone
	r = CHECK.check(dir + "/good.json", dir + "/ships", dir + "/gen_bad")
	check(_has(r["fails"], "gen " + dir + "/gen_bad/station_zz.scn: missing dependencies") and _has(r["fails"], "gone2.res"),
		"a gen scene with a lost texture fails: " + str(r["fails"]))

	# 3. each way a row can break
	installed.ships.ZZA.files.erase("ZZA_wreck.glb")
	for code in ["ZZB", "ZZC"]:
		installed.ships[code] = {"files": {code + ".glb": {}}}
	_write(CHECK.WING.ship_manifest_path, JSON.stringify(installed))
	var bad := {
		"version": 3, "complete": true,
		"ships": {
			"ZZA": {"res": dir + "/zza.scn", "damage": dir + "/no_such_damage.scn"},
			"ZZB": {"res": dir + "/plain.scn"},
			"ZZC": {"res": dir + "/lost.scn"},
		},
		"rocks": {"ZZR": {"res": dir + "/zza.scn"}},
		"sky": dir + "/no_sky.png",
		"field": dir + "/no_field.json",
	}
	_write(dir + "/bad.json", JSON.stringify(bad))
	r = CHECK.check(dir + "/bad.json", dir + "/ships", gen)
	var f: Array = r["fails"]
	check(_has(f, "ships/ZZA damage") and _has(f, "not in the package"), "a missing damage scene fails")
	check(_has(f, "ships/ZZB res") and _has(f, "no painted surface"), "an unpainted ship fails")
	check(_has(f, "ships/ZZC res") and _has(f, "missing dependencies") and _has(f, "gone.res"), "a scene whose texture is gone fails")
	check(_has(f, "rocks/ZZR") and _has(f, "not a mesh"), "a rock row that is not a mesh fails")
	check(_has(f, "sky ") and _has(f, "field "), "a missing sky and field fail")
	check(f.size() == 6, "exactly six fails, one per break: " + str(f))

	# 4. no manifest at all
	r = CHECK.check(dir + "/none.json", dir + "/ships", gen)
	check(_has(r["fails"], "missing or unreadable"), "a missing gen manifest fails")

	# CI has the runtime catalogs and imports but no generated fleet. Test those gates separately.
	var runtime := Main.check_runtime_assets()
	check(runtime.is_empty(), "all runtime assets load: " + str(runtime))
	# Keep both color maps and all but one other channel. A color-only check would pass.
	var standins := []
	for kind in ["impact", "muzzle"]:
		DirAccess.make_dir_recursive_absolute(dir.path_join(kind))
		for channel in ["color", "flow", "thickness"]:
			if kind == "muzzle" and channel == "flow":
				continue
			var standin := ImageTexture.create_from_image(img)
			standin.take_over_path(dir.path_join("%s/%s_%s.png" % [kind, kind, channel]))
			standins.append(standin)
	for suffix in ["", "_lw_impact", "_lw_muzzle", "_lw_shield", "_lw_trail"]:
		_write(dir + "/bake_manifest" + suffix + ".json", '{"source":"fixture"}')
	var missing := []
	Main._check_weapons(dir, missing)
	check(missing.size() == 1 and _has(missing, "muzzle_flow.png"), "a single missing flow channel fails: " + str(missing))
	standins.clear()
	Main._check_weapons(dir, missing)
	Main._check_audio(dir, missing)
	for file in ["muzzle_flow.png", "impact_thickness.png", "music/music.json", "stem_pairs.json", "cues.json", "clips/index.json"]:
		check(_has(missing, file), "missing runtime asset fails: " + file)

	_check_music(dir)

	print("EXPORT_SHIP_CHECK " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)
