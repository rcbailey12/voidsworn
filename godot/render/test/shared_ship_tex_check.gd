extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 4043 Pass 3B: proves the lossless shared ship texture pool (gen/tex/) and superseded gen/hi/ pruning in
# render/build_assets.gd, using isolated folders in user:// (never touching res://gen or res://assets/ships):
#   1. Two distinct ships sharing identical interior/ORM/normal maps write ONE shared .res per unique map in gen/tex/,
#      both .scn files list those .res paths in ResourceLoader.get_dependencies(), loading both scenes returns the exact
#      same Texture2D instance (tex_a == tex_b), and compressed BC7/BC5 format + decompressed pixels match
#      VS_SHARED_SHIP_TEX=0 100 percent.
#   2. Repainting one ship writes its new .res and _prune_stale_tex() removes the orphaned .res while keeping still-shared
#      .res files (and skips pruning on failed imports).
#   3. _build_hi() skips and _prune_superseded_hi() prunes a superseded gen/hi/ scene + manifest entry while preserving an
#      un-superseded gen/hi/ entry, reversible with VS_PRUNE_SUPERSEDED_HI=0.
#   4. export_ship_check.check(...) passes with 0 failures on the generated gen/ cache containing gen/tex/*.res.
#   godot --headless --path godot --script res://render/test/shared_ship_tex_check.gd
# Prints SHARED SHIP TEX PASS or FAIL; exit 0 only on PASS.

const CHECK := preload("res://main/export_ship_check.gd")
const GRAPH := preload("res://main/ship_export_graph.gd")
const HT := preload("res://render/hull_table.gd")
const FIXTURE_GLB := "res://render/test/fixtures/T560_fx/T560_fx.glb"

var fails := 0
var run := ""


func _init() -> void:
	GUARD.arm(self, "shared_ship_tex_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, what: String) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func _run_builder(gen_dir: String, ships_dir: String, extra: Array = [], env_overrides: Dictionary = {}) -> Dictionary:
	var saved := {}
	for k in env_overrides:
		saved[k] = [OS.has_environment(k), OS.get_environment(k)]
		var val = env_overrides[k]
		if val == null:
			OS.unset_environment(k)
		else:
			OS.set_environment(k, str(val))
	var args: Array = ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script",
		"res://render/build_assets.gd", "--", "--gen", gen_dir, "--ships", ships_dir] + extra
	var out := []
	var rc := OS.execute(OS.get_executable_path(), args, out, true)
	for k in saved:
		if saved[k][0]:
			OS.set_environment(k, saved[k][1])
		else:
			OS.unset_environment(k)
	var log := "\n".join(out)
	var script_err := "SCRIPT ERROR" in log
	if script_err:
		printerr(log)
	return {"rc": rc, "log": log, "script_err": script_err}


func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	return parsed if parsed is Dictionary else {}


func _write_json(path: String, data: Dictionary) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(JSON.stringify(data, "  "))
	f.close()


func _make_pattern_image(w: int, h: int, base: Color, accent: Color, with_alpha := false) -> Image:
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8 if with_alpha else Image.FORMAT_RGB8)
	for y in h:
		for x in w:
			var t := float((x * 7 + y * 13) % 16) / 15.0
			var c := base.lerp(accent, t)
			if with_alpha:
				c.a = 0.5 if ((x + y) % 4 == 0) else 1.0
			img.set_pixel(x, y, c)
	return img


func _make_normal_image(w: int, h: int) -> Image:
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGB8)
	for y in h:
		for x in w:
			var nx := 0.5 + 0.25 * sin(float(x) * 0.7)
			var ny := 0.5 + 0.25 * cos(float(y) * 0.7)
			img.set_pixel(x, y, Color(nx, ny, 0.95, 1.0))
	return img


func _save_png(path: String, img: Image) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_buffer(img.save_png_to_buffer())
	f.close()


# Build a minimal valid two-material GLB (hull material using unique albedo + shared ORM/normal, interior material using
# shared interior albedo + shared normal) by cloning geometry from the fixture GLB.
func _write_ship_glb(path: String, unique_albedo_uri: String, shared_inside_uri: String, shared_normal_uri: String, shared_orm_uri: String) -> void:
	var original := FileAccess.get_file_as_bytes(FIXTURE_GLB)
	var binary_start := 20 + original.decode_u32(12)
	var json: Dictionary = JSON.parse_string(original.slice(20, binary_start).get_string_from_utf8())
	json["images"] = [
		{"uri": unique_albedo_uri},
		{"uri": shared_inside_uri},
		{"uri": shared_normal_uri},
		{"uri": shared_orm_uri},
	]
	json["textures"] = [{"source": 0}, {"source": 1}, {"source": 2}, {"source": 3}]
	json["materials"] = [
		{
			"name": "hull_ext",
			"pbrMetallicRoughness": {
				"baseColorTexture": {"index": 0},
				"metallicRoughnessTexture": {"index": 3},
				"metallicFactor": 0.4,
				"roughnessFactor": 0.6,
			},
			"occlusionTexture": {"index": 3},
			"normalTexture": {"index": 2},
		},
		{
			"name": "hull_inside",
			"pbrMetallicRoughness": {
				"baseColorTexture": {"index": 1},
				"metallicRoughnessTexture": {"index": 3},
				"metallicFactor": 0.3,
				"roughnessFactor": 0.7,
			},
			"normalTexture": {"index": 2},
		},
	]
	# Point at least two primitives/meshes at materials 0 and 1 so both survive into the packed scene.
	var meshes: Array = json.get("meshes", [])
	var assigned := 0
	for mesh_def: Dictionary in meshes:
		for prim: Dictionary in mesh_def.get("primitives", []):
			prim["material"] = assigned % 2
			assigned += 1
	if assigned < 2 and meshes.size() > 0:
		var prims: Array = meshes[0]["primitives"]
		var dup_prim: Dictionary = (prims[0] as Dictionary).duplicate(true)
		dup_prim["material"] = 1
		prims.append(dup_prim)
	var chunk := JSON.stringify(json).to_utf8_buffer()
	while chunk.size() % 4 != 0:
		chunk.append(32)
	var binary := original.slice(binary_start)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_32(0x46546C67)
	f.store_32(2)
	f.store_32(20 + chunk.size() + binary.size())
	f.store_32(chunk.size())
	f.store_32(0x4E4F534A)
	f.store_buffer(chunk)
	f.store_buffer(binary)
	f.close()


func _list_res_files(dir_path: String) -> Array:
	var da := DirAccess.open(dir_path)
	if da == null:
		return []
	var out := []
	for f in da.get_files():
		if f.ends_with(".res"):
			out.append(f)
	out.sort()
	return out


func _scene_materials(scn_path: String) -> Dictionary:
	var ps := ResourceLoader.load(scn_path, "PackedScene", ResourceLoader.CACHE_MODE_REUSE) as PackedScene
	if ps == null:
		return {}
	var inst := ps.instantiate()
	var mats := {}
	for n in inst.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var bm := mi.get_active_material(s) as BaseMaterial3D
			if bm != null and bm.resource_name != "":
				mats[bm.resource_name] = bm
	inst.free()
	return mats


func _dep_paths(scn_path: String) -> Array:
	var out := []
	for d in ResourceLoader.get_dependencies(scn_path):
		out.append(GRAPH.dep_path(str(d)))
	return out


func _images_match(a: Image, b: Image) -> bool:
	if a == null or b == null:
		return false
	if a.get_format() != b.get_format() or a.has_mipmaps() != b.has_mipmaps():
		return false
	if a.get_width() != b.get_width() or a.get_height() != b.get_height():
		return false
	if a.get_data() != b.get_data():
		return false
	var da := a.duplicate() as Image
	var db := b.duplicate() as Image
	if da.is_compressed():
		da.decompress()
	if db.is_compressed():
		db.decompress()
	for y in da.get_height():
		for x in da.get_width():
			if not da.get_pixel(x, y).is_equal_approx(db.get_pixel(x, y)):
				return false
	return true


func _write_dummy_scene(path: String, tex_path: String) -> void:
	var r := Node3D.new()
	r.name = "HiShip"
	var mi := MeshInstance3D.new()
	mi.name = "Hull"
	mi.mesh = BoxMesh.new()
	if tex_path != "":
		var mat := StandardMaterial3D.new()
		mat.albedo_texture = load(tex_path)
		mi.mesh.surface_set_material(0, mat)
	r.add_child(mi)
	mi.owner = r
	var ps := PackedScene.new()
	ps.pack(r)
	r.free()
	ResourceSaver.save(ps, path)


func _run() -> void:
	run = "user://shared_ship_tex_check/%d_%d" % [int(Time.get_unix_time_from_system()), Time.get_ticks_usec()]
	var ships_dir := run.path_join("ships")
	var gen_shared := run.path_join("gen_shared")
	var gen_inline := run.path_join("gen_inline")
	var ship_a_dir := ships_dir.path_join("ZZ4043A")
	var ship_b_dir := ships_dir.path_join("ZZ4043B")
	for d in [ship_a_dir, ship_b_dir, gen_shared, gen_inline]:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(d))

	var img_a := _make_pattern_image(32, 32, Color(0.85, 0.2, 0.15), Color(0.55, 0.1, 0.08))
	var img_b := _make_pattern_image(32, 32, Color(0.15, 0.35, 0.85), Color(0.08, 0.18, 0.55))
	var img_shared_inside := _make_pattern_image(32, 32, Color(0.35, 0.4, 0.45), Color(0.65, 0.55, 0.3), true)
	var img_shared_normal := _make_normal_image(32, 32)
	var img_shared_orm := _make_pattern_image(32, 32, Color(0.8, 0.5, 0.2), Color(0.4, 0.8, 0.7))

	_save_png(ship_a_dir.path_join("a_albedo.png"), img_a)
	_save_png(ship_a_dir.path_join("inside.png"), img_shared_inside)
	_save_png(ship_a_dir.path_join("normal.png"), img_shared_normal)
	_save_png(ship_a_dir.path_join("orm.png"), img_shared_orm)

	_save_png(ship_b_dir.path_join("b_albedo.png"), img_b)
	_save_png(ship_b_dir.path_join("inside.png"), img_shared_inside)
	_save_png(ship_b_dir.path_join("normal.png"), img_shared_normal)
	_save_png(ship_b_dir.path_join("orm.png"), img_shared_orm)

	_write_ship_glb(ship_a_dir.path_join("ZZ4043A.glb"), "a_albedo.png", "inside.png", "normal.png", "orm.png")
	_write_ship_glb(ship_a_dir.path_join("ZZ4043A_damage.glb"), "a_albedo.png", "inside.png", "normal.png", "orm.png")
	_write_ship_glb(ship_b_dir.path_join("ZZ4043B.glb"), "b_albedo.png", "inside.png", "normal.png", "orm.png")

	# 1. Build with shared texture pool ON (default) and OFF (VS_SHARED_SHIP_TEX=0)
	var res_shared := _run_builder(gen_shared, ships_dir, ["--ships-only"], {"VS_SHARED_SHIP_TEX": null})
	check(res_shared.rc == 0 and not res_shared.script_err, "shared pool build succeeds without script errors (rc=%d)" % res_shared.rc)

	var res_inline := _run_builder(gen_inline, ships_dir, ["--ships-only"], {"VS_SHARED_SHIP_TEX": "0"})
	check(res_inline.rc == 0 and not res_inline.script_err, "inline fallback build (VS_SHARED_SHIP_TEX=0) succeeds (rc=%d)" % res_inline.rc)

	var pool_files := _list_res_files(gen_shared.path_join("tex"))
	check(pool_files.size() == 5, "gen/tex holds exactly 5 unique .res files for 2 ships (2 unique + 3 shared), got %d: %s" % [pool_files.size(), str(pool_files)])
	var normal_res := pool_files.filter(func(f): return str(f).ends_with("_n.res"))
	var color_res := pool_files.filter(func(f): return str(f).ends_with("_c.res"))
	check(normal_res.size() == 1 and color_res.size() == 4, "1 _n.res normal map and 4 _c.res color/ORM maps in gen/tex")
	check(_list_res_files(gen_inline.path_join("tex")).is_empty(), "VS_SHARED_SHIP_TEX=0 writes no files in gen_inline/tex")

	var man_shared := _read_json(gen_shared.path_join("manifest.json"))
	var row_a: Dictionary = man_shared.get("ships", {}).get("ZZ4043A", {})
	var row_b: Dictionary = man_shared.get("ships", {}).get("ZZ4043B", {})
	check(int(row_a.get("tex_pool", -1)) == 1 and int(row_b.get("tex_pool", -1)) == 1, "manifest records tex_pool=1 for both ships")
	var tex_a: Array = row_a.get("tex", [])
	var tex_b: Array = row_b.get("tex", [])
	var tex_a_sorted := tex_a.duplicate()
	tex_a_sorted.sort()
	check(tex_a.size() == 4 and tex_b.size() == 4 and tex_a == tex_a_sorted, "each ship records 4 sorted unique tex filenames in manifest")
	var shared_names := tex_a.filter(func(f): return tex_b.has(f))
	check(shared_names.size() == 3, "manifest records 3 shared texture filenames common to both ships, got %d" % shared_names.size())

	var man_inline := _read_json(gen_inline.path_join("manifest.json"))
	check(int(man_inline.get("ships", {}).get("ZZ4043A", {}).get("tex_pool", -1)) == 0, "VS_SHARED_SHIP_TEX=0 records tex_pool=0")

	var scn_a := gen_shared.path_join("ships/ZZ4043A.scn")
	var scn_b := gen_shared.path_join("ships/ZZ4043B.scn")
	var deps_a := _dep_paths(scn_a)
	var deps_b := _dep_paths(scn_b)
	for sf in shared_names:
		var expected_path := gen_shared.path_join("tex").path_join(str(sf))
		check(deps_a.has(expected_path) and deps_b.has(expected_path), "both .scn files list shared %s in ResourceLoader.get_dependencies()" % str(sf))
	var inline_deps := _dep_paths(gen_inline.path_join("ships/ZZ4043A.scn"))
	check(inline_deps.filter(func(p): return str(p).contains("/tex/")).is_empty(), "inline .scn has no gen/tex/ dependencies")

	# Load both scenes and verify exact Texture2D instance sharing and 100 percent BC7/BC5 + pixel parity
	var mats_a := _scene_materials(scn_a)
	var mats_b := _scene_materials(scn_b)
	var mats_inline_a := _scene_materials(gen_inline.path_join("ships/ZZ4043A.scn"))
	check(mats_a.has("hull_ext") and mats_a.has("hull_inside") and mats_b.has("hull_ext") and mats_b.has("hull_inside"),
		"both scenes loaded hull_ext and hull_inside materials")
	if mats_a.has("hull_ext") and mats_a.has("hull_inside") and mats_b.has("hull_ext") and mats_b.has("hull_inside") and mats_inline_a.has("hull_ext") and mats_inline_a.has("hull_inside"):
		var ext_a: BaseMaterial3D = mats_a["hull_ext"]
		var in_a: BaseMaterial3D = mats_a["hull_inside"]
		var ext_b: BaseMaterial3D = mats_b["hull_ext"]
		var in_b: BaseMaterial3D = mats_b["hull_inside"]
		var i_ext_a: BaseMaterial3D = mats_inline_a["hull_ext"]
		var i_in_a: BaseMaterial3D = mats_inline_a["hull_inside"]

		check(in_a.albedo_texture != null and in_a.albedo_texture == in_b.albedo_texture, "two ships share exact same Texture2D instance for interior albedo")
		check(ext_a.normal_texture != null and ext_a.normal_texture == ext_b.normal_texture and ext_a.normal_texture == in_a.normal_texture,
			"two ships and both materials share exact same Texture2D instance for normal map")
		check(ext_a.ao_texture != null and ext_a.ao_texture == ext_b.ao_texture and ext_a.ao_texture == ext_a.roughness_texture and ext_a.ao_texture == ext_a.metallic_texture,
			"two ships share exact same Texture2D instance for ORM across ao/roughness/metallic slots")
		check(ext_a.albedo_texture != null and ext_b.albedo_texture != null and ext_a.albedo_texture != ext_b.albedo_texture,
			"distinct hull albedos remain distinct Texture2D instances")

		var img_ext_s := ext_a.albedo_texture.get_image()
		var img_ext_i := i_ext_a.albedo_texture.get_image()
		var img_in_s := in_a.albedo_texture.get_image()
		var img_in_i := i_in_a.albedo_texture.get_image()
		var img_n_s := ext_a.normal_texture.get_image()
		var img_n_i := i_ext_a.normal_texture.get_image()
		var img_o_s := ext_a.ao_texture.get_image()
		var img_o_i := i_ext_a.ao_texture.get_image()

		check(img_ext_s.get_format() == Image.FORMAT_BPTC_RGBA and img_ext_s.has_mipmaps(), "shared albedo is mipmapped BC7 (BPTC_RGBA)")
		check(img_in_s.get_format() == Image.FORMAT_BPTC_RGBA and img_in_s.has_mipmaps(), "shared alpha interior albedo is mipmapped BC7 (BPTC_RGBA)")
		check(img_n_s.get_format() == Image.FORMAT_RGTC_RG and img_n_s.has_mipmaps(), "shared normal map is mipmapped BC5 (RGTC_RG)")
		check(_images_match(img_ext_s, img_ext_i), "shared hull albedo bytes and pixels match VS_SHARED_SHIP_TEX=0 100 percent")
		check(_images_match(img_in_s, img_in_i), "shared interior albedo bytes and pixels match VS_SHARED_SHIP_TEX=0 100 percent")
		check(_images_match(img_n_s, img_n_i), "shared normal map bytes and pixels match VS_SHARED_SHIP_TEX=0 100 percent")
		check(_images_match(img_o_s, img_o_i), "shared ORM map bytes and pixels match VS_SHARED_SHIP_TEX=0 100 percent")
	# Drop live material references so ResourceCache evicts textures before later disk deletion checks.
	mats_a.clear()
	mats_b.clear()
	mats_inline_a.clear()

	# 2. Missing pooled texture invalidates cache; repaint replaces texture and _prune_stale_tex() removes only orphaned .res
	var unique_a_list := tex_a.filter(func(f): return not tex_b.has(f))
	var unique_b_list := tex_b.filter(func(f): return not tex_a.has(f))
	check(unique_a_list.size() == 1 and unique_b_list.size() == 1, "each ship has 1 unique albedo texture in gen/tex")
	var unique_a_file := str(unique_a_list[0])
	var unique_b_file := str(unique_b_list[0])

	DirAccess.remove_absolute(ProjectSettings.globalize_path(gen_shared.path_join("tex").path_join(unique_a_file)))
	var res_repair := _run_builder(gen_shared, ships_dir, ["--ships-only"])
	check(res_repair.rc == 0 and not res_repair.script_err and "[assets] A4 ship ZZ4043A" in res_repair.log and not "[assets] A4 ship ZZ4043B" in res_repair.log,
		"missing pooled .res invalidates and rebuilds only the affected ship")
	check(FileAccess.file_exists(gen_shared.path_join("tex").path_join(unique_a_file)), "missing pooled .res was regenerated")

	var img_a_repainted := _make_pattern_image(32, 32, Color(0.15, 0.85, 0.25), Color(0.05, 0.55, 0.15))
	_save_png(ship_a_dir.path_join("a_albedo.png"), img_a_repainted)
	var res_repaint := _run_builder(gen_shared, ships_dir, ["--ships-only"])
	check(res_repaint.rc == 0 and not res_repaint.script_err and "[assets] A4 ship ZZ4043A" in res_repaint.log,
		"repainted ship rebuilds cleanly")
	var pool_after_repaint := _list_res_files(gen_shared.path_join("tex"))
	check(not FileAccess.file_exists(gen_shared.path_join("tex").path_join(unique_a_file)),
		"_prune_stale_tex removed orphaned old unique texture %s" % unique_a_file)
	check(FileAccess.file_exists(gen_shared.path_join("tex").path_join(unique_b_file)),
		"_prune_stale_tex kept other ship's unique texture %s" % unique_b_file)
	for sf in shared_names:
		check(FileAccess.file_exists(gen_shared.path_join("tex").path_join(str(sf))),
			"_prune_stale_tex kept still-shared texture %s" % str(sf))
	check(pool_after_repaint.size() == 5, "pool count stays 5 after repaint and prune, got %d" % pool_after_repaint.size())

	# Prune safety guard: broken import elsewhere keeps stray .res in gen/tex/
	var stray_tex := gen_shared.path_join("tex/deadbeef000000000000_c.res")
	var sf_handle := FileAccess.open(stray_tex, FileAccess.WRITE)
	sf_handle.store_string("stray")
	sf_handle.close()
	var broken_dir := ships_dir.path_join("ZZ4043BAD")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(broken_dir))
	var bf := FileAccess.open(broken_dir.path_join("ZZ4043BAD.glb"), FileAccess.WRITE)
	bf.store_string("not a glb")
	bf.close()
	var res_guard := _run_builder(gen_shared, ships_dir, ["--ships-only"])
	check(FileAccess.file_exists(stray_tex) and "stale tex prune skipped: imports failed" in res_guard.log,
		"failed import guards _prune_stale_tex from deleting stray .res")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(broken_dir.path_join("ZZ4043BAD.glb")))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(broken_dir))
	var res_clean := _run_builder(gen_shared, ships_dir, ["--ships-only"])
	check(not FileAccess.file_exists(stray_tex) and "removed stale shared tex" in res_clean.log,
		"clean refresh removes stray .res in gen/tex")

	# 3. Superseded gen/hi/ pruning and VS_PRUNE_SUPERSEDED_HI=0 escape hatch
	var hi_dir := gen_shared.path_join("hi")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(hi_dir))
	var hi_sup := hi_dir.path_join("ZZ4043A.scn")
	var hi_keep := hi_dir.path_join("ZZ4043HI_ONLY.scn")
	var keep_tex_path := gen_shared.path_join("tex").path_join(str(shared_names[0]))
	_write_dummy_scene(hi_sup, keep_tex_path)
	_write_dummy_scene(hi_keep, keep_tex_path)
	var man_hi := _read_json(gen_shared.path_join("manifest.json"))
	man_hi["hi"] = {
		"ZZ4043A": {"v": 3, "res": hi_sup},
		"ZZ4043HI_ONLY": {"v": 3, "res": hi_keep},
	}
	_write_json(gen_shared.path_join("manifest.json"), man_hi)

	var res_hi_off := _run_builder(gen_shared, ships_dir, ["--ships-only"], {"VS_PRUNE_SUPERSEDED_HI": "0"})
	var man_hi_off := _read_json(gen_shared.path_join("manifest.json"))
	check(res_hi_off.rc == 0 and FileAccess.file_exists(hi_sup) and FileAccess.file_exists(hi_keep)
		and man_hi_off.get("hi", {}).has("ZZ4043A") and man_hi_off.get("hi", {}).has("ZZ4043HI_ONLY"),
		"VS_PRUNE_SUPERSEDED_HI=0 keeps both superseded and un-superseded gen/hi entries")

	var res_hi_on := _run_builder(gen_shared, ships_dir, ["--ships-only"], {"VS_PRUNE_SUPERSEDED_HI": null})
	var man_hi_on := _read_json(gen_shared.path_join("manifest.json"))
	check(res_hi_on.rc == 0 and not FileAccess.file_exists(hi_sup) and not man_hi_on.get("hi", {}).has("ZZ4043A"),
		"_prune_superseded_hi deletes superseded gen/hi/ZZ4043A.scn and erases manifest.hi entry")
	check(FileAccess.file_exists(hi_keep) and man_hi_on.get("hi", {}).has("ZZ4043HI_ONLY"),
		"_prune_superseded_hi keeps un-superseded gen/hi/ZZ4043HI_ONLY.scn and manifest.hi entry")

	# Also verify _build_hi() skips a superseded HI_FILES code on full build while building when VS_PRUNE_SUPERSEDED_HI=0
	var hi_code := str(HT.HI_FILES.keys()[0])
	var hi_fname := str((HT.HI_FILES[hi_code] as Array)[0])
	var fake_repo := run.path_join("empty_repo")
	var fake_hi_src := run.path_join("hi_src")
	var fake_ships_hi := run.path_join("ships_hi")
	var gen_hi_skip := run.path_join("gen_hi_skip")
	var gen_hi_build := run.path_join("gen_hi_build")
	for d in [fake_repo, fake_hi_src, fake_ships_hi.path_join(hi_code), gen_hi_skip, gen_hi_build]:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(d))
	_save_png(fake_ships_hi.path_join(hi_code).path_join("a_albedo.png"), img_a)
	_save_png(fake_ships_hi.path_join(hi_code).path_join("inside.png"), img_shared_inside)
	_save_png(fake_ships_hi.path_join(hi_code).path_join("normal.png"), img_shared_normal)
	_save_png(fake_ships_hi.path_join(hi_code).path_join("orm.png"), img_shared_orm)
	_write_ship_glb(fake_ships_hi.path_join(hi_code).path_join(hi_code + ".glb"), "a_albedo.png", "inside.png", "normal.png", "orm.png")
	# Put a self-contained GLB (fixture) in fake_hi_src under the HI_FILES filename so _build_hi can import it when enabled.
	var hif := FileAccess.open(fake_hi_src.path_join(hi_fname), FileAccess.WRITE)
	hif.store_buffer(FileAccess.get_file_as_bytes(FIXTURE_GLB))
	hif.close()
	var r_skip := _run_builder(gen_hi_skip, fake_ships_hi, ["--repo", ProjectSettings.globalize_path(fake_repo), "--hi", ProjectSettings.globalize_path(fake_hi_src)],
		{"VS_PRUNE_SUPERSEDED_HI": null})
	check(r_skip.rc == 0 and not r_skip.script_err and not FileAccess.file_exists(gen_hi_skip.path_join("hi/%s.scn" % hi_code))
		and not _read_json(gen_hi_skip.path_join("manifest.json")).get("hi", {}).has(hi_code),
		"_build_hi skips superseded %s when prune_hi is on" % hi_code)
	var r_build := _run_builder(gen_hi_build, fake_ships_hi, ["--repo", ProjectSettings.globalize_path(fake_repo), "--hi", ProjectSettings.globalize_path(fake_hi_src)],
		{"VS_PRUNE_SUPERSEDED_HI": "0"})
	check(r_build.rc == 0 and not r_build.script_err and FileAccess.file_exists(gen_hi_build.path_join("hi/%s.scn" % hi_code))
		and _read_json(gen_hi_build.path_join("manifest.json")).get("hi", {}).has(hi_code),
		"_build_hi builds %s when VS_PRUNE_SUPERSEDED_HI=0" % hi_code)

	# 4. export_ship_check.check(...) passes with 0 failures on the generated gen/ cache with gen/tex/*.res
	var clean_sources := run.path_join("exported_sources")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(clean_sources))
	var installed_path := clean_sources.path_join("manifest.json")
	_write_json(installed_path, {
		"ships": {
			"ZZ4043A": {"files": {"ZZ4043A.glb": {}, "ZZ4043A_damage.glb": {}}},
			"ZZ4043B": {"files": {"ZZ4043B.glb": {}}},
		}
	})
	var man_export := _read_json(gen_shared.path_join("manifest.json"))
	man_export["version"] = 3
	man_export["complete"] = true
	_write_json(gen_shared.path_join("manifest.json"), man_export)

	var prev_manifest := CHECK.WING.ship_manifest_path
	var prev_cache := CHECK.WING.ship_cache_dir
	CHECK.WING.ship_manifest_path = installed_path
	CHECK.WING.ship_cache_dir = gen_shared.path_join("ships")
	var exp_res: Dictionary = CHECK.check(gen_shared.path_join("manifest.json"), clean_sources, gen_shared)
	check(exp_res["fails"].is_empty(), "export_ship_check passes with 0 failures on gen/ with gen/tex/*.res: " + str(exp_res["fails"]))

	# Negative check: deleting one referenced gen/tex/*.res makes export_ship_check report missing dependencies
	var doomed_tex := gen_shared.path_join("tex").path_join(unique_b_file)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(doomed_tex))
	var exp_bad: Dictionary = CHECK.check(gen_shared.path_join("manifest.json"), clean_sources, gen_shared)
	var caught := false
	for fl in exp_bad["fails"]:
		if str(fl).contains("missing dependencies") and str(fl).contains(unique_b_file):
			caught = true
	check(caught, "export_ship_check catches a deleted gen/tex/*.res dependency: " + str(exp_bad["fails"]))

	CHECK.WING.ship_manifest_path = prev_manifest
	CHECK.WING.ship_cache_dir = prev_cache

	print("SHARED SHIP TEX %s (%s)" % ["PASS" if fails == 0 else "FAIL: %d" % fails, ProjectSettings.globalize_path(run)])
	quit(0 if fails == 0 else 1)
