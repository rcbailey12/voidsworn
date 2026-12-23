extends SceneTree
# Load the installed ship caches and the raw ship, station and wreck kits. Pass
# additional export folders or GLBs after -- to include not-yet-installed hulls.
# Issue 4372: the maps those caches hold are also proved here. Colour mips average light (a black and white checker lands on
# 188, not 128), data mips average the stored numbers, a roughness map takes up the relief its normal map loses, the three
# never share a pool file, a hull cached before the change rebuilds once, and ShipView reports what it really draws.
const GUARD := preload("res://tools/ci/check_guard.gd")
const ASSETS := preload("res://render/build_assets.gd")
const KIT := preload("res://assets/ships/a4_props.gd")
const SHIP_VIEW := preload("res://render/ship_view.gd")
const REAL_HULL := "res://fx/test/fixtures/C19_51_unbaked.glb.gz"

var failures := 0
var raw := 0
var cached := 0
var shipped := 0


func _init() -> void:
	GUARD.arm(self, "asset_materials_check")
	_run.call_deferred()


func _run() -> void:
	_colour_mips()
	_data_mips()
	_toksvig_mips()
	_block_sizes()
	_pool_keys()
	_resumed_build()
	await _built_ship()
	_scan("res://world/wreckage", ["glb"])
	shipped = raw
	var bytes := FileAccess.get_file_as_bytes(REAL_HULL).decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
	if bytes.is_empty() or doc.append_from_buffer(bytes, REAL_HULL.get_base_dir(), state) != OK:
		_fail("could not import required real hull fixture " + REAL_HULL)
	else:
		_check_glb(doc, state, REAL_HULL)
		print("asset materials real hull fixture: " + REAL_HULL)
	for directory in ["res://assets/ships", "res://assets/hi"]:
		_scan(directory, ["glb"])
	for directory in ["ships", "hi", "hulls", "wreck", "damage"]:
		_scan("res://gen/" + directory, ["scn", "res"])
	if cached > 0:
		for kind in KIT.STATION_KINDS:
			for size in [KIT.LARGE_STATION_SIZE, KIT.LARGE_STATION_SIZE / 3.0]:
				var station := KIT.station(size, 0.0, kind)
				if station != null:
					_scene(station, "station %s size %.1f" % [kind, size])
	for path in OS.get_cmdline_user_args():
		if DirAccess.dir_exists_absolute(path):
			_scan(path, ["glb"])
		elif path.get_extension().to_lower() == "glb" and FileAccess.file_exists(path):
			_glb(path)
		else:
			_fail("no GLB or directory at " + path)
	if shipped == 0:
		_fail("no shipped wreck kit GLBs found")
	if cached == 0:
		print("NOTE: installed ship and station caches absent; the tracked real hull is an unbaked export")
	print("%s asset materials: %d GLBs, %d cached assets, %d failures" % ["PASS" if failures == 0 else "FAIL", raw, cached, failures])
	quit(0 if failures == 0 else 1)


func _scan(path: String, extensions: Array) -> void:
	if not DirAccess.dir_exists_absolute(path):
		return
	for file in DirAccess.get_files_at(path):
		var ext := file.get_extension().to_lower()
		if ext not in extensions:
			continue
		if ext == "glb":
			_glb(path.path_join(file))
		else:
			_cached_asset(path.path_join(file))
	for dir in DirAccess.get_directories_at(path):
		_scan(path.path_join(dir), extensions)


func _glb(path: String) -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
	if ASSETS.append_ship_glb(doc, path, state) != OK:
		_fail("could not import " + path)
		return
	_check_glb(doc, state, path)


func _check_glb(doc: GLTFDocument, state: GLTFState, path: String) -> void:
	raw += 1
	# glTF permits an omitted material. Godot may fill it with a default, so
	# catch missing authored slots before validating what the renderer receives.
	# The six world wreck shapes deliberately get their paint from WorldLiving.
	if path.get_base_dir() != "res://world/wreckage":
		for mesh in state.json.get("meshes", []):
			var surfaces: Array = mesh.get("primitives", [])
			for i in surfaces.size():
				var material := int(surfaces[i].get("material", -1))
				if material < 0 or material >= state.json.get("materials", []).size():
					_fail("%s mesh %s surface %d has no authored material" % [path, str(mesh.get("name", "")), i])
	_scene(doc.generate_scene(state), path)


func _cached_asset(path: String) -> void:
	cached += 1
	var asset := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if asset is PackedScene:
		_scene(asset.instantiate(), path)
	elif asset is Mesh:
		_mesh(asset, null, path)
	else:
		_fail("could not load mesh or scene " + path)


func _scene(scene: Node, path: String) -> void:
	if scene == null:
		_fail("could not instantiate " + path)
		return
	var meshes := scene.find_children("*", "MeshInstance3D", true, false)
	if scene is MeshInstance3D:
		meshes.push_front(scene)
	if meshes.is_empty():
		_fail(path + " contains no meshes")
	for mi: MeshInstance3D in meshes:
		_mesh(mi.mesh, mi, path + "/" + str(scene.get_path_to(mi)))
	scene.free()


func _mesh(mesh: Mesh, instance: MeshInstance3D, label: String) -> void:
	if mesh == null or mesh.get_surface_count() == 0:
		_fail(label + " has no mesh surfaces")
		return
	for i in mesh.get_surface_count():
		var mat := instance.get_active_material(i) if instance != null else mesh.surface_get_material(i)
		if mat == null or (mat is ShaderMaterial and mat.shader == null):
			_fail("%s surface %d has no usable material" % [label, i])


func _fail(message: String) -> void:
	failures += 1
	printerr("FAIL " + message)


# ---------------------------------------------------------------- issue 4372: mip levels

func _want(ok: bool, what: String) -> void:
	if not ok:
		_fail(what)


func _builder(gen := "") -> ASSETS:
	ASSETS.library_only = true
	var b := ASSETS.new()
	ASSETS.library_only = false
	b.gen_root = gen
	b.shared_tex = true
	return b


func _checker(size: int, a: Color, b: Color, format := Image.FORMAT_RGB8) -> Image:
	var img := Image.create_empty(size, size, false, format)
	for y in size:
		for x in size:
			img.set_pixel(x, y, a if (x + y) % 2 == 0 else b)
	return img


# One level of an image, compressed or not, as its own plain image.
func _level(img: Image, level: int) -> Image:
	var all := img.duplicate() as Image
	if all.is_compressed():
		all.decompress()
	var data := all.get_data()
	var to := all.get_mipmap_offset(level + 1) if level < all.get_mipmap_count() else data.size()
	return Image.create_from_data(maxi(1, all.get_width() >> level), maxi(1, all.get_height() >> level), false,
		all.get_format(), data.slice(all.get_mipmap_offset(level), to))


# The slow, plain answer: average 2 x 2 in floating point light, level by level, and write the sRGB bytes at the end.
func _light_reference(img: Image, levels: int) -> Image:
	var w := img.get_width()
	var h := img.get_height()
	var rows: Array = []
	for y in h:
		for x in w:
			rows.append(img.get_pixel(x, y).srgb_to_linear())
	for level in levels:
		var nw := maxi(1, w >> 1)
		var nh := maxi(1, h >> 1)
		var next: Array = []
		for y in nh:
			for x in nw:
				var x1 := mini(x * 2 + 1, w - 1)
				var y1 := mini(y * 2 + 1, h - 1)
				next.append((rows[y * 2 * w + x * 2] + rows[y * 2 * w + x1] + rows[y1 * w + x * 2] + rows[y1 * w + x1]) * 0.25)
		rows = next
		w = nw
		h = nh
	var out := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var c := (rows[y * w + x] as Color).linear_to_srgb()
			out.set_pixel(x, y, Color8(roundi(c.r * 255.0), roundi(c.g * 255.0), roundi(c.b * 255.0)))   # set_pixel alone rounds down
	return out


# Mean and largest byte error over red, green and blue.
func _error(a: Image, b: Image) -> Vector2:
	var sum := 0.0
	var top := 0
	for y in a.get_height():
		for x in a.get_width():
			var p := a.get_pixel(x, y)
			var q := b.get_pixel(x, y)
			for e: int in [absi(p.r8 - q.r8), absi(p.g8 - q.g8), absi(p.b8 - q.b8)]:
				sum += e
				top = maxi(top, e)
	return Vector2(sum / (3.0 * a.get_width() * a.get_height()), top)


func _colour_mips() -> void:
	var b := _builder()
	var checker := _checker(64, Color.WHITE, Color.BLACK)
	var tex := b._compress(checker.duplicate(), false, true).get_image()
	var one := _level(tex, 1)
	var err := _error(one, _light_reference(checker, 1))
	_want(tex.get_format() == Image.FORMAT_BPTC_RGBA and tex.get_mipmap_count() == 6, "colour maps stay BC7 with a full mip chain")
	_want(err.x < 2.0 and one.get_pixel(5, 5).r8 >= 186 and one.get_pixel(5, 5).r8 <= 190,
		"a compressed colour checker averages light: mip 1 reads %d (188 wanted, 128 is the old bug), error %.2f" % [one.get_pixel(5, 5).r8, err.x])
	_want(_error(_level(tex, 0), checker).y == 0.0, "a compressed colour checker keeps mip 0")
	# Every level of a busy colour map against the slow answer: both source formats, an odd size, small (this thread) and
	# large (worker bands).
	for row: Array in [[33, 20, Image.FORMAT_RGB8], [64, 16, Image.FORMAT_RGBA8], [1, 8, Image.FORMAT_RGB8], [320, 256, Image.FORMAT_RGBA8]]:
		var img := Image.create_empty(row[0], row[1], false, row[2])
		for y in int(row[1]):
			for x in int(row[0]):
				var bits := hash(Vector2i(x, y))
				var deep := 1.0 if bits & 1 else 0.06   # half the texels near black, where 8 bit light would fall apart
				img.set_pixel(x, y, Color(((bits >> 1) & 255) / 255.0 * deep, ((bits >> 9) & 255) / 255.0 * deep, ((bits >> 17) & 255) / 255.0 * deep, ((bits >> 24) & 127) / 127.0))
		var mips := ASSETS.linear_light_mips(img)
		var plain := img.duplicate() as Image
		plain.generate_mipmaps()
		var label := "colour map %d x %d" % [row[0], row[1]]
		_want(mips.get_format() == row[2] and mips.get_mipmap_count() == plain.get_mipmap_count()
			and mips.get_data().size() == plain.get_data().size(), label + " keeps its format and the engine's mip layout")
		_want(mips.get_data().slice(0, img.get_data().size()) == img.get_data(), label + " keeps mip 0 byte for byte")
		for level in range(1, mips.get_mipmap_count() + 1):
			var got := _level(mips, level)
			err = _error(got, _light_reference(img, level))
			_want(err.x < 0.05 and err.y <= 1.0, "%s mip %d is the average of light: mean error %.3f, worst %d" % [label, level, err.x, err.y])
			if row[2] == Image.FORMAT_RGBA8:
				var want_a := _level(plain, level)
				for x in got.get_width():
					_want(got.get_pixel(x, 0).a8 == want_a.get_pixel(x, 0).a8, "%s mip %d keeps linear alpha" % [label, level])
	b.free()


func _data_mips() -> void:
	var b := _builder()
	var checker := _checker(64, Color.WHITE, Color.BLACK)
	var tex := b._compress(checker.duplicate(), false, false).get_image()
	var v := _level(tex, 1).get_pixel(5, 5).r8
	_want(v >= 126 and v <= 130, "a data checker averages its numbers: mip 1 reads %d (128 wanted)" % v)
	_want(_error(_level(tex, 0), checker).y == 0.0, "a compressed data checker keeps mip 0")
	b.free()


# Relief one texel and two texels wide, so mip 1 loses the first and mip 2 the second.
func _bumps(size: int, fine := 0.35, broad := 0.35) -> Image:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGB8)
	for y in size:
		for x in size:
			var nx := (fine if (x + y) % 2 == 0 else -fine) + (broad if (x / 2) % 2 == 0 else -broad)
			img.set_pixel(x, y, Color(nx * 0.5 + 0.5, 0.5, sqrt(1.0 - nx * nx) * 0.5 + 0.5))
	return img


func _flat(size: int) -> Image:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGB8)
	img.fill(Color(0.5, 0.5, 1.0))
	return img


func _orm(size: int, rough := 0.2) -> Image:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGB8)
	img.fill(Color(0.9, rough, 0.6))
	return img


func _toksvig_mips() -> void:
	var b := _builder()
	var orm := _orm(64)
	var bumpy := b._compress(orm.duplicate(), false, false, _bumps(64)).get_image()
	var flat := b._compress(orm.duplicate(), false, false, _flat(64)).get_image()
	var alone := b._compress(orm.duplicate(), false, false).get_image()
	var rough: Array = []
	for level in 5:
		var p := _level(bumpy, level).get_pixel(1, 1)
		rough.append(p.g)
		_want(absf(p.r - 0.9) < 0.02 and absf(p.b - 0.6) < 0.02, "Toksvig mip %d leaves AO and metal alone: %s" % [level, p])
		_want(absf(_level(flat, level).get_pixel(1, 1).g - 0.2) < 0.01, "a flat normal map leaves mip %d roughness at 0.20" % level)
	print("asset materials Toksvig roughness by mip: ", rough)
	_want(absf(rough[0] - 0.2) < 0.01, "Toksvig leaves mip 0 roughness at 0.20: %.3f" % rough[0])
	_want(rough[1] > 0.2 and rough[2] > 0.35 and rough[3] > 0.35, "lost relief turns into roughness: %s" % [rough])
	_want(rough[1] < rough[2] - 0.05 and rough[3] >= rough[2] - 0.01 and rough[3] < 0.95, "roughness rises level by level: %s" % [rough])
	_want(flat.get_data() == alone.get_data(), "a flat normal map gives exactly the plain data mips")
	# The transfer itself: mip 1 of a pure texel checker has a known average.
	var pure := ASSETS.toksvig_mips(orm, _bumps(64, 0.6, 0.0))
	_want(absf(_level(pure, 1).get_pixel(3, 3).g - ASSETS.toksvig_roughness(0.2, 0.8)) < 0.012, "normals tilted 0.6 both ways average to length 0.8")
	_want(is_equal_approx(ASSETS.toksvig_roughness(0.2, 0.8), sqrt(0.04 + 0.25)) and ASSETS.toksvig_roughness(0.7, 1.0) == 0.7
		and ASSETS.toksvig_roughness(0.9, 0.1) == 1.0, "the Toksvig transfer keeps, raises and caps roughness")
	# Maps of different sizes, and a map big enough for the worker bands.
	_uneven_shapes(b)
	for row: Array in [[32, 64], [64, 32], [512, 512], [32, 128]]:
		var mips := ASSETS.toksvig_mips(_orm(row[0]), _bumps(row[1]))
		_want(_level(mips, 0).get_data() == _orm(row[0]).get_data(), "ORM %d with normal %d keeps mip 0" % row)
		_want(_level(mips, 3).get_pixel(1, 1).g > 0.35, "ORM %d with normal %d still roughens" % row)
	var small := ASSETS.toksvig_mips(_orm(64), _bumps(16))
	_want(absf(_level(small, 2).get_pixel(1, 1).g - 0.2) < 0.01 and _level(small, 4).get_pixel(1, 1).g > 0.35,
		"a small normal map only counts once its own detail averages away")
	var noisy := Image.create_empty(256, 256, false, Image.FORMAT_RGB8)
	for y in 256:
		for x in 256:
			var bits := hash(Vector2i(y, x))
			noisy.set_pixel(x, y, Color8(bits & 255, (bits >> 8) & 255, (bits >> 16) & 255))
	var plain := noisy.duplicate() as Image
	plain.generate_mipmaps()
	var made := ASSETS.toksvig_mips(noisy, _bumps(256))
	for level in range(1, made.get_mipmap_count() + 1):
		var got := _level(made, level).get_data()
		var was := _level(plain, level).get_data()
		var ok := got.size() == was.size()
		for i in mini(got.size(), was.size()):
			ok = ok and (got[i] >= was[i] if i % 3 == 1 else got[i] == was[i])
		_want(ok, "Toksvig mip %d never smooths, and only touches roughness" % level)
	# Two materials share one ORM map and one normal map. Headless textures hand out their live image, so a pass that
	# compressed it in place would feed the second material a spoiled source.
	var orm_tex := ImageTexture.create_from_image(orm)
	var bump_tex := ImageTexture.create_from_image(_bumps(64))
	var flat_tex := ImageTexture.create_from_image(_flat(64))
	var mats: Array = []
	var done := {}
	for relief: Texture2D in [flat_tex, bump_tex, bump_tex]:
		var m := StandardMaterial3D.new()
		m.normal_enabled = true
		m.normal_texture = relief
		m.roughness_texture = orm_tex
		m.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
		m.metallic_texture = orm_tex
		m.ao_texture = orm_tex
		_want(b._compress_material(m, done), "the builder compresses a shared ORM material")
		mats.append(m)
	_want(mats[0].roughness_texture.get_image().get_data() == flat.get_data() and mats[1].roughness_texture.get_image().get_data() == bumpy.get_data(),
		"one ORM map with two normal maps gives each material its own roughness mips")
	_want(mats[1].roughness_texture == mats[2].roughness_texture and mats[1].ao_texture == mats[1].roughness_texture
		and mats[1].metallic_texture == mats[1].roughness_texture, "AO, roughness and metal in one image stay one texture")
	_want(mats[1].normal_texture.get_image().get_format() == Image.FORMAT_RGTC_RG, "the paired normal map is still BC5")
	b.free()
	var big := _orm(1024)
	var t0 := Time.get_ticks_msec()
	ASSETS.linear_light_mips(big)
	var t1 := Time.get_ticks_msec()
	ASSETS.toksvig_mips(big, _flat(1024))
	print("asset materials 1024 map: colour mips %d ms, Toksvig mips %d ms" % [t1 - t0, Time.get_ticks_msec() - t1])


# Normal maps of another shape than their ORM map, against a plain sum over the box each texel covers.
func _uneven_shapes(b: ASSETS) -> void:
	var stripes := Image.create_empty(64, 4, false, Image.FORMAT_RGB8)
	for y in 4:
		for x in 64:
			stripes.set_pixel(x, y, Color((0.6 if x % 2 == 0 else -0.6) * 0.5 + 0.5, 0.5, 0.9))
	var turned := stripes.duplicate() as Image
	turned.rotate_90(CLOCKWISE)
	for y in 64:
		for x in 4:
			turned.set_pixel(x, y, Color(0.5, (0.6 if y % 2 == 0 else -0.6) * 0.5 + 0.5, 0.9))
	for relief: Image in [stripes, turned]:
		var got := b._compress(_orm(64), false, false, relief).get_image()
		for level in 7:
			var g := _level(got, level).get_pixel(0, 0).g8
			_want(absi(g - (51 if level == 0 else 137)) <= 2, "64 x 64 ORM with a %d x %d striped normal: mip %d green %d" % [relief.get_width(), relief.get_height(), level, g])
	for shape: Array in [[64, 64, 96, 96], [64, 64, 96, 24], [64, 32, 32, 128], [32, 64, 48, 16], [64, 64, 48, 96]]:
		var relief := Image.create_empty(shape[2], shape[3], false, Image.FORMAT_RGB8)
		for y in int(shape[3]):
			for x in int(shape[2]):
				var bits := hash(Vector2i(x, y))
				relief.set_pixel(x, y, Color8(64 + (bits & 127), 64 + ((bits >> 7) & 127), 200))
		var orm := Image.create_empty(shape[0], shape[1], false, Image.FORMAT_RGB8)
		orm.fill(Color(0.9, 0.2, 0.6))
		var mips := ASSETS.toksvig_mips(orm, relief)
		for level in range(1, 4):
			var got := _level(mips, level)
			var worst := 0
			for y in got.get_height():
				for x in got.get_width():
					worst = maxi(worst, absi(got.get_pixel(x, y).g8 - roundi(ASSETS.toksvig_roughness(0.2, _box_normal(relief, x, y, got.get_width(), got.get_height()).length()) * 255.0)))
			_want(worst <= 1, "ORM %d x %d with normal %d x %d, mip %d is the box average: worst %d" % (shape + [level, worst]))


# Where a side has no more normals than the level has texels, the texel takes the one under its middle.
func _box_normal(relief: Image, x: int, y: int, w: int, h: int) -> Vector3:
	var nw := relief.get_width()
	var nh := relief.get_height()
	var box := Rect2(x * float(nw) / w, y * float(nh) / h, float(nw) / w, float(nh) / h)
	if nw <= w:
		box = Rect2(floorf(box.get_center().x), box.position.y, 1.0, box.size.y)
	if nh <= h:
		box = Rect2(box.position.x, floorf(box.get_center().y), box.size.x, 1.0)
	var sum := Vector3.ZERO
	for ny in range(floori(box.position.y), ceili(box.end.y - 0.0001)):
		for nx in range(floori(box.position.x), ceili(box.end.x - 0.0001)):
			var p := relief.get_pixel(nx, ny)
			var n := Vector2(p.r8 / 127.5 - 1.0, p.g8 / 127.5 - 1.0)
			sum += Vector3(n.x, n.y, sqrt(maxf(0.0, 1.0 - n.length_squared()))) * box.intersection(Rect2(nx, ny, 1.0, 1.0)).get_area()
	return sum / box.get_area()


# BC7 and BC5 hold blocks of four. Sizes off that grid used to end in a level nobody wrote (63 x 63 decoded to 51, 137, 85).
func _block_sizes() -> void:
	var b := _builder()
	for size: Vector2i in [Vector2i(63, 63), Vector2i(62, 61), Vector2i(3, 5), Vector2i(6, 6), Vector2i(1, 7), Vector2i(2, 2), Vector2i(1, 1), Vector2i(110, 37)]:
		var checker := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGB8)
		var bumps := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGB8)
		for y in size.y:
			for x in size.x:
				checker.set_pixel(x, y, Color.WHITE if (x + y) % 2 == 0 else Color.BLACK)
				bumps.set_pixel(x, y, Color(0.8 if (x + y) % 2 == 0 else 0.2, 0.5, 0.9))
		var orm := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGB8)
		orm.fill(Color(0.9, 0.2, 0.6))
		var made := {"colour": b._compress(checker.duplicate(), false, true).get_image(), "data": b._compress(checker.duplicate(), false, false).get_image(),
			"ORM": b._compress(orm.duplicate(), false, false, bumps).get_image(), "normal": b._compress(bumps.duplicate(), true, false).get_image()}
		for kind: String in made:
			var img: Image = made[kind]
			var label := "%s map %d x %d" % [kind, size.x, size.y]
			_want(img.get_mipmap_count() == int(log(maxf(img.get_width(), img.get_height())) / log(2.0) + 0.001), label + " has every level its size needs")
			for level in range(1, img.get_mipmap_count() + 1):
				var small := _level(img, level)
				for y in small.get_height():
					for x in small.get_width():
						var p := small.get_pixel(x, y)
						# repeated edge texels may tilt an average, never colour it
						var inside := (x + 1) << level <= size.x and (y + 1) << level <= size.y
						var grey := 188.0 / 255.0 if kind == "colour" else 128.0 / 255.0
						var ok := absf(p.r - p.g) < 0.02 and absf(p.g - p.b) < 0.02 and (not inside or absf(p.r - grey) < 0.02)
						if kind == "ORM":
							ok = absf(p.r - 0.9) < 0.03 and absf(p.b - 0.6) < 0.03 and p.g > 0.19 and p.g < 0.8
						elif kind == "normal":
							ok = p.r > 0.15 and p.r < 0.85 and absf(p.g - 0.5) < 0.03
						_want(ok, "%s mip %d holds a clean average: %s" % [label, level, p])
		var top := _level(made["colour"], 0)
		for corner: Vector2i in [Vector2i.ZERO, size - Vector2i.ONE, Vector2i(size.x - 1, 0), size / 2]:
			_want(absi(top.get_pixelv(corner).r8 - checker.get_pixelv(corner).r8) <= 2, "%s keeps mip 0 at %s" % [size, corner])
	var odd := b._compress(_checker(63, Color.WHITE, Color.BLACK), false, true).get_image()
	var last := _level(odd, odd.get_mipmap_count()).get_pixel(0, 0)
	_want(odd.get_mipmap_count() == 6 and absi(last.r8 - 188) <= 3 and absi(last.g8 - 188) <= 3 and absi(last.b8 - 188) <= 3, "a 63 x 63 checker ends on the same grey it starts with: %s" % last)
	for one: Image in [ASSETS.linear_light_mips(_orm(1)), ASSETS.toksvig_mips(_orm(1), _flat(4))]:
		_want(one.get_format() == Image.FORMAT_RGB8 and one.get_data() == _orm(1).get_data(), "a one texel map keeps its format and bytes")
	b.free()


func _pool_keys() -> void:
	var gen := _scratch("pool")
	DirAccess.make_dir_recursive_absolute(gen.path_join("tex"))
	var b := _builder(gen)
	var img := _orm(16)
	var files := {}
	for row: Array in [["colour", true, null], ["data", false, null], ["ORM with bumps", false, _bumps(16)], ["ORM with other bumps", false, _bumps(16, 0.3)]]:
		var tex := b._pooled(img.duplicate(), false, row[1], row[2])
		var again := b._pooled(img.duplicate(), false, row[1], row[2])
		_want(tex != null and tex == again, "%s: the pool hands the same map back" % row[0])
		if tex != null:
			_want(not files.has(tex.resource_path), "%s has a pool file of its own, not the one for %s" % [row[0], files.get(tex.resource_path, "")])
			files[tex.resource_path] = row[0]
	_want(files.size() == 4 and DirAccess.get_files_at(gen.path_join("tex")).size() == 4, "one image used four ways writes four pool files: %s" % files)
	# The key builders used before: a gamma averaged colour map cached under it must never come back.
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	hc.update(("%d|16|16|%d|0|" % [ASSETS.GEN_VERSION, img.get_format()]).to_utf8_buffer())
	hc.update(img.get_data())
	var old := hc.finish().hex_encode().left(20) + "_c.res"
	_want(ASSETS.pool_key(img, false, true) != old and ASSETS.pool_key(img, false, false, _bumps(16)) != old, "colour and Toksvig maps leave the old pool key")
	_want(ASSETS.pool_key(img, false, false) == old, "a plain data map, whose mips did not change, keeps its pool file")
	b.free()
	_wipe(gen)


func _write_hull(ships: String, code: String) -> void:
	DirAccess.make_dir_recursive_absolute(ships.path_join(code))
	var mat := StandardMaterial3D.new()
	mat.resource_name = code + "_hull"
	mat.albedo_texture = ImageTexture.create_from_image(_checker(64, Color(0.8, 0.7, 0.6), Color(0.1, 0.1, 0.2)))
	mat.normal_enabled = true
	mat.normal_texture = ImageTexture.create_from_image(_bumps(64))
	mat.roughness = 1.0
	mat.roughness_texture = ImageTexture.create_from_image(_orm(64))
	mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	mesh.surface_set_material(0, mat)
	var holder := Node3D.new()
	var mi := MeshInstance3D.new()
	mi.name = code + "_hull"
	mi.mesh = mesh
	holder.add_child(mi)
	mi.owner = holder
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	doc.append_from_scene(holder, state)
	_want(doc.write_to_filesystem(state, ProjectSettings.globalize_path(ships.path_join("%s/%s.glb" % [code, code]))) == OK, "wrote the test hull")
	holder.free()


# A build that ran out of time before issue 4372 left a cursor past ships whose maps are now stale (Astra, PR 4375).
func _resumed_build() -> void:
	var dir := _scratch("resume")
	var codes := ["ZZ4372A", "ZZ4372B", "ZZ4372C"]
	for code: String in codes:
		_write_hull(dir.path_join("ships"), code)
	var b := _builder(dir.path_join("gen"))
	b.ships_base = dir.path_join("ships")
	b.ships_only = true
	b._build_a4_ships()
	var current := func() -> Array:
		return codes.filter(func(c: String) -> bool: return int(b.manifest["ships"][c].get("tex_mip", 0)) == ASSETS.TEX_MIP_VER)
	_want(current.call() == codes and not b.manifest.has("next_ship"), "three hulls build and leave no cursor")
	for code: String in codes:
		b.manifest["ships"][code].erase("tex_mip")
	b.manifest["next_ship"] = codes[1]
	b.max_s = 600.0
	b.t_start = Time.get_ticks_msec()
	b._build_a4_ships()
	_want(current.call() == codes, "an older cursor skips no stale hull: current %s" % [current.call()])
	_want(not b.manifest.has("next_ship") and not b.manifest.has("next_ship_mip") and b.import_failures.is_empty(), "and it clears once all are current")
	# Out of time again after the upgrade: the new cursor is trusted, one hull a slice.
	for code: String in codes:
		b.manifest["ships"][code].erase("tex_mip")
	b.max_s = 0.000001
	for n in 3:
		_want(str(b.manifest.get("next_ship", "")) == ("" if n == 0 else codes[n]), "slice %d starts at %s" % [n, codes[n]])
		b.t_start = Time.get_ticks_msec() - 10
		b._build_a4_ships()
		_want(current.call() == codes.slice(0, n + 1) and b.manifest.has("next_ship") == (n < 2), "slice %d builds one hull: %s" % [n, current.call()])
	# A hull an earlier slice could not build: the scan ends, but never as finished.
	b.manifest["ships"][codes[0]].erase("tex_mip")
	b.manifest["next_ship"] = codes[2]
	b.manifest["next_ship_mip"] = ASSETS.TEX_MIP_VER
	b.max_s = 600.0
	b.t_start = Time.get_ticks_msec()
	b._build_a4_ships()
	_want(b.manifest.get("next_ship") == codes[0] and b.import_failures == [codes[0]], "a hull left stale holds the cursor and fails the run: %s %s" % [b.manifest.get("next_ship"), b.import_failures])
	b.import_failures.clear()
	b._build_a4_ships()
	_want(current.call() == codes and not b.manifest.has("next_ship") and b.import_failures.is_empty(), "the next run repairs it")
	b.free()
	_wipe(dir)


# The real builder on one small textured hull: its row, a second build of a cache from before issue 4372, and ShipView.
func _built_ship() -> void:
	var root_dir := _scratch("ship")
	var code := "ZZ4372"
	_write_hull(root_dir.path_join("ships"), code)
	var b := _builder(root_dir.path_join("gen"))
	b.ships_base = root_dir.path_join("ships")
	b._build_a4_ships()
	var row: Dictionary = b.manifest["ships"].get(code, {})
	_want(int(row.get("tex_mip", 0)) == ASSETS.TEX_MIP_VER and (row.get("tex", []) as Array).size() == 3, "a built hull records how its mips were made: %s" % row)
	var scene_path := str(row.get("res", ""))
	var stamp := FileAccess.get_file_as_bytes(scene_path)
	b._build_a4_ships()
	_want(b.manifest["ships"][code] == row and FileAccess.get_file_as_bytes(scene_path) == stamp, "a current hull stays as it is")
	(b.manifest["ships"][code] as Dictionary).erase("tex_mip")   # as an older builder left it
	b._build_a4_ships()
	_want(int(b.manifest["ships"][code].get("tex_mip", 0)) == ASSETS.TEX_MIP_VER, "a hull cached with the old mips rebuilds although its source is unchanged")
	b._save_manifest()
	b.free()

	var kept := SHIP_VIEW.manifest_path
	SHIP_VIEW.clear_static()
	SHIP_VIEW.manifest_path = root_dir.path_join("gen/manifest.json")
	var sv := SHIP_VIEW.new()
	get_root().add_child(sv)
	_want(sv.material_diagnostic() == {"code": "", "source": "", "scene": "", "exterior": []}, "the diagnostic is empty before a ship is set up")
	sv.setup({"id": "diag", "fac": "sunward", "cls": "Frigate", "code": code, "facing": 0}, Vector3.ZERO)
	var worn: Array = sv.meshes.map(func(m: MeshInstance3D) -> Material: return m.get_active_material(0))
	var info := sv.material_diagnostic()
	_want(info["code"] == code and info["source"] == "ships" and info["scene"] == scene_path, "the diagnostic names the drawn scene: %s" % info)
	var by_slot := {}
	for r: Dictionary in info["exterior"]:
		by_slot[r["slot"]] = r
	for want: Array in [["albedo_texture", Image.FORMAT_BPTC_RGBA], ["normal_texture", Image.FORMAT_RGTC_RG], ["roughness_texture", Image.FORMAT_BPTC_RGBA]]:
		var r: Dictionary = by_slot.get(want[0], {})
		_want(r.get("width") == 64 and r.get("height") == 64 and r.get("mips") == 7 and r.get("format") == want[1]
			and str(r.get("path", "")).begins_with(root_dir.path_join("gen/tex/")), "the diagnostic reads the %s: %s" % [want[0], r])
	_want(worn == sv.meshes.map(func(m: MeshInstance3D) -> Material: return m.get_active_material(0)), "the diagnostic changes no material")
	_want(SHIP_VIEW.hull_path({"fac": "sunward", "cls": "Frigate", "code": code}) == scene_path
		and SHIP_VIEW.hull_path({"fac": "sunward", "cls": "Frigate", "code": code}, false) == scene_path, "hull_path names the same scene either way")
	sv.free()
	await process_frame
	SHIP_VIEW.clear_static()
	SHIP_VIEW.manifest_path = kept
	_wipe(root_dir)


# A folder of this run's own in the system temp folder; _wipe() removes it.
func _scratch(what: String) -> String:
	return OS.get_temp_dir().path_join("vs_asset_materials_%s_%d_%d" % [what, OS.get_process_id(), Time.get_ticks_usec()])


func _wipe(dir: String) -> void:
	for sub in DirAccess.get_directories_at(dir):
		_wipe(dir.path_join(sub))
	for file in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(file))
	DirAccess.remove_absolute(dir)
