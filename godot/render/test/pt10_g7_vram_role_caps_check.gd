extends SceneTree
# Issue 4929. Real compressed maps on narrow 4K strips keep the CI cost small.
const GUARD := preload("res://tools/ci/check_guard.gd")
const BUILD := preload("res://render/build_assets.gd")
var failed := false


func _init() -> void:
	GUARD.arm(self, "pt10_g7_vram_role_caps_check", 180.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if not ok:
		failed = true
		printerr("FAIL: ", what)


func _run() -> void:
	BUILD.library_only = true
	var b := BUILD.new()
	BUILD.library_only = false
	b.shared_tex = true
	b.gen_root = "user://g7_%d" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute(b.gen_root.path_join("tex"))
	var paint := Image.create_empty(4096, 16, false, Image.FORMAT_RGB8)
	var relief := paint.duplicate() as Image
	var orm := paint.duplicate() as Image
	orm.fill(Color(0.9, 0.2, 0.6))
	for y in 16:
		for x in 4096:
			paint.set_pixel(x, y, Color.WHITE if x % 4 == 0 and y % 4 == 0 else Color.BLACK)
			relief.set_pixel(x, y, Color(0.8 if x % 2 else 0.2, 0.5, 0.9))
	var source := ORMMaterial3D.new()
	source.albedo_texture = ImageTexture.create_from_image(paint)
	source.normal_enabled = true
	source.normal_texture = ImageTexture.create_from_image(relief)
	source.orm_texture = ImageTexture.create_from_image(orm)
	source.emission_enabled = true
	source.emission_texture = source.albedo_texture
	var reference := BUILD.toksvig_mips(orm, relief)
	_check(reference.get_data()[reference.get_mipmap_offset(1) + 1] > 100, "fixture has real normal variance")
	reference.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_GENERIC)
	var full_paint := b._compress(paint.duplicate()).get_image()
	var full_normal := b._compress(relief.duplicate(), true).get_image()
	for pool in [null, {}]:
		var cache := {}
		for role: Array in [["V17_37_hull", 4096], ["V17_37_parts.001", 2048], ["V17_37_inside_0", 1024]]:
			var mat := source.duplicate() as ORMMaterial3D
			mat.resource_name = role[0]
			_check(b._compress_material(mat, cache, pool), "compress " + mat.resource_name)
			var albedo := mat.albedo_texture.get_image()
			var normal := mat.normal_texture.get_image()
			var data := mat.orm_texture.get_image()
			var light := mat.emission_texture.get_image().duplicate() as Image
			_check(albedo.get_width() == role[1] and normal.get_size() == albedo.get_size(), mat.resource_name + " cap")
			_check(albedo.get_format() == Image.FORMAT_BPTC_RGBA and normal.get_format() == Image.FORMAT_RGTC_RG, "BC7 and BC5")
			if role[1] == 4096:
				_check(albedo.get_data() == full_paint.get_data() and normal.get_data() == full_normal.get_data(), "unchanged hull bytes")
			if role[1] == 2048:
				_check(full_paint.get_data_size() + full_normal.get_data_size() - albedo.get_data_size() - normal.get_data_size() == 2 * 4096 * 16, "BC7 + BC5 drop one level each")
			_check(data.get_size() == normal.get_size() and data.has_mipmaps(), "ORM matches normal footprint")
			var mip := 0 if role[1] == 4096 else (1 if role[1] == 2048 else 2)
			_check(data.get_data() == reference.get_data().slice(reference.get_mipmap_offset(mip)),
				"%s keeps every BC7 byte from Toksvig mip %d onward" % [mat.resource_name, mip])
			light.decompress()
			var side := 2 if role[1] >= 2048 else 1
			_check(light.get_size() == Vector2i(1024, 4) * side, mat.resource_name + " emission cap")
			var energy := 0.0
			for y in side:
				for x in side:
					energy += light.get_pixel(x, y).srgb_to_linear().r
			_check(absf(energy / (side * side) - 0.0625) < 0.005, "one lit texel per source 4x4 keeps its energy")
	var small := StandardMaterial3D.new()
	for label: String in ["inside_panels_0", "interior", "H10_23_glow"]:
		small.resource_name = label
		_check(BUILD.ship_map_cap(small, "albedo_texture") == 1024, label)
	small.resource_name = "H10_23_hull"
	for prop: String in ["metallic_texture", "ao_texture", "roughness_texture"]:
		_check(BUILD.ship_map_cap(small, prop) == 4096, prop)
	small.set_meta("extras", {"ps_inside": 1})
	_check(BUILD.ship_map_cap(small, "normal_texture") == 1024, "Stage 7 room metadata")
	small.resource_name = "E15_inside_fixture"
	small.albedo_texture = ImageTexture.create_from_image(paint.get_region(Rect2i(0, 0, 256, 16)))
	_check(b._compress_material(small, {}) and small.albedo_texture.get_size() == Vector2(256, 16), "no fixture upscale")
	var strip := paint.get_region(Rect2i(0, 0, 4096, 4))
	_check(b._compress(strip, false, true, null, 1024).get_image().get_size() == Vector2i(1024, 1), "one-texel mip side")
	_refresh(b, source.albedo_texture)
	b.free()
	_anchors()
	print("PT10 G7 role caps ", "FAIL" if failed else "PASS")
	quit(1 if failed else 0)


# A real uncapped GLB build, then resume past its stale row without changing the source.
func _refresh(b: BUILD, paint: Texture2D) -> void:
	b.ships_base = b.gen_root.path_join("input")
	DirAccess.make_dir_recursive_absolute(b.ships_base.path_join("G7"))
	var mat := StandardMaterial3D.new()
	mat.resource_name = "G7_parts"
	mat.albedo_texture = paint
	var root_node := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.mesh = BoxMesh.new()
	mi.mesh.material = mat
	root_node.add_child(mi)
	mi.owner = root_node
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	_check(doc.append_from_scene(root_node, state) == OK and doc.write_to_filesystem(state, ProjectSettings.globalize_path(b._ship_glb("G7"))) == OK, "write GLB")
	root_node.free()
	b.ship_tex_ver = 0
	b._build_a4_ships()
	var old: Dictionary = b.manifest.ships.G7
	b.ship_tex_ver = BUILD.SHIP_TEX_VER
	_check(not b._row_current("G7"), "switching caps invalidates uncapped scene")
	old.tex_v = 1
	_check(not b._row_current("G7"), "previous 2K ORM policy is stale")
	b.manifest.ship_tex_v = 1
	old.erase("tex_v")
	_check(not b._row_current("G7"), "pre-policy scene is stale")
	b.manifest.next_ship = "ZZZ"
	b.manifest.next_ship_mip = BUILD.TEX_MIP_VER
	b.max_s = 600.0
	b._build_a4_ships()
	var row: Dictionary = b.manifest.ships.G7
	_check(b.import_failures.is_empty() and b._row_current("G7") and row.src == old.src and row.tex != old.tex, "refresh cursor and pool key")
	var tex := load(b.gen_root.path_join("tex/" + row.tex[0])) as Texture2D
	_check(tex.get_width() == 2048, "rebuilt scene references capped parts")


# Pass 8 handoffs, unique maps only. V17 has two room sets, two fixtures,
# two exterior emissives and a separate 2K glow. Include both 512 detail tiles.
func _anchors() -> void:
	var maps := ["albedo_texture", "normal_texture", "orm_texture"]
	var mat := StandardMaterial3D.new()
	for code: String in ["V17_37", "H10_23", "E15"]:
		var twin := code == "V17_37"
		var groups := [["hull", 4096, maps], ["parts", 4096, maps], ["glow", 2048 if twin else 4096, ["emission_texture"]],
			["inside_0", 2048, maps + ["emission_texture"]], ["inside_fixture", 256, maps + ["emission_texture"]], ["detail", 512, maps.slice(0, 2)]]
		if twin:
			groups.append_array([["hull", 4096, ["emission_texture"]], ["parts", 4096, ["emission_texture"]],
				["inside_1", 2048, maps], ["inside_fixture", 256, maps + ["emission_texture"]]])
		var before := 0
		var after := 0
		for group: Array in groups:
			mat.resource_name = code + "_" + group[0]
			for prop: String in group[2]:
				var fmt := Image.FORMAT_RGTC_RG if prop == "normal_texture" else Image.FORMAT_BPTC_RGBA
				var size: int = group[1]
				before += Image.create_empty(size, size, true, fmt).get_data_size()
				size = mini(size, BUILD.ship_map_cap(mat, prop))
				after += Image.create_empty(size, size, true, fmt).get_data_size()
		print("%s Pass 8 BC bytes: %d -> %d, saved %d" % [code, before, after, before - after])
		_check(before - after == (112 if twin else 84) * 1024 * 1024, code + " parts, room, glow and emission savings")
