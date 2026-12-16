extends SceneTree
# Issue 4043: exercise the real builder, binary scene dependencies and export check in a private cache.
const GUARD := preload("res://tools/ci/check_guard.gd")
const EXPORT := preload("res://main/export_ship_check.gd")
const GRAPH := preload("res://main/ship_export_graph.gd")

var run := "user://shared_ship_tex_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()]
var gen := run.path_join("gen")
var ships := run.path_join("ships")
var fails := 0


func _init() -> void:
	GUARD.arm(self, "shared_ship_tex_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, what: String) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func _texture(color: Color) -> ImageTexture:
	var img := Image.create_empty(16, 16, false, Image.FORMAT_RGB8)
	img.fill(color)
	img.set_pixel(0, 0, Color(0.45, 0.6, 0.9))
	return ImageTexture.create_from_image(img)


func _hull(path: String, color: Color, normal := false) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var root := Node3D.new()
	root.name = path.get_file().get_basename()
	var mesh := MeshInstance3D.new()
	mesh.name = "Hull"
	mesh.mesh = BoxMesh.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = _texture(color)
	if normal:
		mat.normal_enabled = true
		mat.normal_texture = _texture(Color(0.5, 0.5, 1.0))
	mesh.mesh.surface_set_material(0, mat)
	root.add_child(mesh)
	mesh.owner = root
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	check(doc.append_from_scene(root, state) == OK and doc.write_to_filesystem(state, ProjectSettings.globalize_path(path)) == OK,
		"wrote " + path.get_file())
	root.free()


func _build(shared := true, prune := true, full := false, extra := []) -> Dictionary:
	# Child processes inherit these switches. Exercise the actual defaults on the enabled runs.
	OS.unset_environment("VS_SHARED_SHIP_TEX")
	OS.unset_environment("VS_PRUNE_SUPERSEDED_HI")
	if not shared:
		OS.set_environment("VS_SHARED_SHIP_TEX", "0")
	if not prune:
		OS.set_environment("VS_PRUNE_SUPERSEDED_HI", "0")
	var args := ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script",
		"res://render/build_assets.gd", "--", "--repo", run, "--ships", ships, "--gen", gen]
	args.append_array(["--hi", run.path_join("hi")] if full else ["--ships-only"])
	var out := []
	var rc := OS.execute(OS.get_executable_path(), args + extra, out, true)
	var log := "\n".join(out)
	if rc != 0 or "ERROR:" in log:
		printerr(log)
		check(false, "builder exit %d" % rc)
	return JSON.parse_string(FileAccess.get_file_as_string(gen.path_join("manifest.json")))


func _paint(path: String) -> BaseMaterial3D:
	var scene := (ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene).instantiate()
	var mesh := scene.find_children("*", "MeshInstance3D", true, false)[0] as MeshInstance3D
	var mat := mesh.get_active_material(0) as BaseMaterial3D
	scene.free()
	return mat


func _same(a: Texture2D, b: Texture2D, format: Image.Format) -> bool:
	var x := a.get_image()
	var y := b.get_image()
	return x.get_format() == format and y.get_format() == format and x.has_mipmaps() and y.has_mipmaps() \
		and x.get_data() == y.get_data() and x.decompress() == OK and y.decompress() == OK and x.get_data() == y.get_data()


func _run() -> void:
	var a := ships.path_join("H4_11/H4_11.glb")
	var b := ships.path_join("ZZB/ZZB.glb")
	_hull(a, Color.CORAL)
	_hull(b, Color.CORAL)
	_hull(run.path_join("hi/H4_11.glb"), Color.BLUE)
	_hull(run.path_join("hi/I8_37.glb"), Color.GREEN)
	var m := _build(true, true, true)
	check(not m.hi.has("H4_11") and not FileAccess.file_exists(gen.path_join("hi/H4_11.scn")) and m.hi.has("I8_37"),
		"fresh generation skips only the fallback with an A4 source")
	m = _build(false, false, true)
	check(m.hi.has("H4_11") and m.hi.has("I8_37") and m.ships.ZZB.tex_pool == 0, "both legacy scenes and inline paint with switches off")
	var old: String = m.hi.H4_11.res
	var keep: String = m.hi.I8_37.res
	m = _build()
	check(not m.hi.has("H4_11") and not FileAccess.file_exists(old) and m.hi.has("I8_37") and FileAccess.file_exists(keep),
		"only the superseded fallback and its row are removed")
	var pool := gen.path_join("tex")
	var files := DirAccess.get_files_at(pool)
	check(files.size() == 1 and files[0].length() == 26 and files[0].ends_with("_c.res"), "two hulls write one colour resource")
	var tex := pool.path_join(files[0])
	for row in m.ships.values():
		var deps := []
		for dep in ResourceLoader.get_dependencies(row.res):
			deps.append(GRAPH.dep_path(dep))
		check(row.tex_pool == 1 and row.tex == Array(files) and tex in deps, "manifest and external reference in " + row.res)
	var first := _paint(m.ships.H4_11.res)
	var second := _paint(m.ships.ZZB.res)
	check(first.albedo_texture == second.albedo_texture and first.albedo_texture.resource_path == tex, "identical live texture")
	DirAccess.remove_absolute(tex)
	m = _build()
	check(FileAccess.file_exists(tex), "missing pool file rebuilt despite unchanged source stamps")

	_hull(a, Color.ORANGE, true)
	_hull(b, Color.CORAL, true)
	_hull(ships.path_join("H4_11/H4_11_damage.glb"), Color.BLACK)
	_hull(ships.path_join("H4_11/H4_11_wreck.glb"), Color.WHITE)
	m = _build()
	var painted := _paint(m.ships.H4_11.res)
	var obsolete := painted.albedo_texture.resource_path
	check(obsolete != tex and FileAccess.file_exists(tex), "repaint keeps the other ship's original colour")
	var names := [obsolete.get_file(), painted.normal_texture.resource_path.get_file()]
	for part in ["damage", "wreck"]:
		names.append(_paint(m.ships.H4_11[part]).albedo_texture.resource_path.get_file())
	names.sort()
	check(m.ships.H4_11.tex == names and painted.normal_texture.resource_path.ends_with("_n.res"), "sorted hull, normal, damage and wreck textures")
	_hull(a, Color.PURPLE, true)
	m = _build(true, true, false, ["--max-seconds", "0.000001"])
	check(m.has("next_ship") and FileAccess.file_exists(obsolete), "an incomplete slice keeps stale paint")
	m = _build()
	var shared := _paint(m.ships.H4_11.res)
	check(not FileAccess.file_exists(obsolete) and FileAccess.file_exists(tex) and FileAccess.file_exists(shared.normal_texture.resource_path)
		and shared.normal_texture == _paint(m.ships.ZZB.res).normal_texture, "prune only orphaned paint and retain shared normals")
	EXPORT.WING.ship_manifest_path = run.path_join("package/manifest.json")
	DirAccess.make_dir_recursive_absolute(run.path_join("package"))
	var f := FileAccess.open(EXPORT.WING.ship_manifest_path, FileAccess.WRITE)
	f.store_string(JSON.stringify({"ships": {"H4_11": {"files": {"H4_11.glb": {}}}, "ZZB": {"files": {"ZZB.glb": {}}}}}))
	f.close()
	var result := EXPORT.check(gen.path_join("manifest.json"), run.path_join("package"))
	check(result.fails.is_empty(), "generated package passes export check: " + str(result.fails))
	m = _build(false)
	var inline := _paint(m.ships.H4_11.res)
	check(m.ships.H4_11.tex_pool == 0 and m.ships.H4_11.tex.is_empty() and DirAccess.get_files_at(pool).is_empty(), "switch back to inline paint")
	check(_same(shared.albedo_texture, inline.albedo_texture, Image.FORMAT_BPTC_RGBA), "identical BC7 bytes, mipmaps and pixels")
	check(_same(shared.normal_texture, inline.normal_texture, Image.FORMAT_RGTC_RG), "identical BC5 bytes, mipmaps and pixels")
	print("SHARED SHIP TEX ", "PASS" if fails == 0 else "FAIL")
	quit(0 if fails == 0 else 1)
