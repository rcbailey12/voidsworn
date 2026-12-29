extends SceneTree
# Issue 5018: verify build_assets.gd uses Image.COMPRESS_SOURCE_SRGB for srgb colour/emissive maps,
# keeps linear BC7 for data maps and micro_rough_mips, keeps BC5 (RGTC_RG) for normal maps,
# and isolates srgb=true vs srgb=false in pool_key() and _pooled().
const GUARD := preload("res://tools/ci/check_guard.gd")
const BUILD := preload("res://render/build_assets.gd")

var fails := 0


func _init() -> void:
	GUARD.arm_strict(self, "pbr_compress_srgb_check", 120.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, what: String) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


func _color_fixture(size: int) -> Image:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGB8)
	for y in size:
		for x in size:
			var hi := (x + y) % 2 == 0
			var r := mini(255, (20 + x * 3) if hi else (4 + y))
			var g := mini(255, (14 + y * 3) if hi else (2 + x))
			var b := mini(255, (40 + ((x + y) * 2)) if hi else 6)
			img.set_pixel(x, y, Color8(r, g, b))
	return img


func _normal_fixture(size: int) -> Image:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGB8)
	for y in size:
		for x in size:
			var n := Vector3(sin(x * 0.4) * 0.5, cos(y * 0.3) * 0.5, 1.0).normalized()
			img.set_pixel(x, y, Color(n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5))
	return img


func _amber_emissive_fixture(size: int) -> Image:
	var img := Image.create_empty(size, size, false, Image.FORMAT_RGB8)
	for y in size:
		for x in size:
			img.set_pixel(x, y, Color8(40 + x * 6, x * 3 + y * 2, 0))
	return img


func _wipe(dir: String) -> void:
	if not DirAccess.dir_exists_absolute(dir):
		return
	for sub in DirAccess.get_directories_at(dir):
		_wipe(dir.path_join(sub))
	for file in DirAccess.get_files_at(dir):
		DirAccess.remove_absolute(dir.path_join(file))
	DirAccess.remove_absolute(dir)


func _run() -> void:
	_check(BUILD.TEX_MIP_VER >= 2, "TEX_MIP_VER bumped for sRGB compression invalidation (%d)" % BUILD.TEX_MIP_VER)

	# 1. Verify _compress() outputs for srgb=true, srgb=false, and normal=true.
	BUILD.library_only = true
	var b := BUILD.new()
	BUILD.library_only = false
	var color_img := _color_fixture(64)
	var got_srgb := b._compress(color_img.duplicate(), false, true).get_image()
	var ref_srgb := BUILD.linear_light_mips(color_img.duplicate())
	_check(ref_srgb.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_SRGB) == OK, "reference BC7 sRGB compressed")
	_check(got_srgb.get_format() == Image.FORMAT_BPTC_RGBA and got_srgb.has_mipmaps() and got_srgb.get_mipmap_count() == 6,
		"srgb=true produces mipmapped BC7 (FORMAT_BPTC_RGBA)")
	_check(got_srgb.get_data() == ref_srgb.get_data(), "srgb=true matches COMPRESS_BPTC + COMPRESS_SOURCE_SRGB byte-for-byte")

	var got_lin := b._compress(color_img.duplicate(), false, false).get_image()
	var ref_lin := color_img.duplicate() as Image
	ref_lin.generate_mipmaps()
	_check(ref_lin.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_GENERIC) == OK, "reference BC7 generic compressed")
	_check(got_lin.get_format() == Image.FORMAT_BPTC_RGBA and got_lin.has_mipmaps() and got_lin.get_mipmap_count() == 6,
		"srgb=false produces mipmapped linear BC7 (FORMAT_BPTC_RGBA)")
	_check(got_lin.get_data() == ref_lin.get_data(), "srgb=false matches COMPRESS_BPTC + COMPRESS_SOURCE_GENERIC byte-for-byte")
	_check(got_srgb.get_data() != got_lin.get_data(), "srgb=true and srgb=false produce distinct BC7 payloads on identical input")

	var norm_img := _normal_fixture(64)
	var ref_norm := norm_img.duplicate() as Image
	ref_norm.generate_mipmaps()
	_check(ref_norm.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_NORMAL) == OK, "reference BC5 normal compressed")
	for srgb_flag in [false, true]:
		var got_norm := b._compress(norm_img.duplicate(), true, srgb_flag).get_image()
		_check(got_norm.get_format() == Image.FORMAT_RGTC_RG and got_norm.has_mipmaps() and got_norm.get_data() == ref_norm.get_data(),
			"normal=true (srgb=%s) produces BC5 (RGTC_RG) matching COMPRESS_SOURCE_NORMAL" % str(srgb_flag))

	# 2. Verify red/amber B=0 emissive keeps RGB channel layout under COMPRESS_SOURCE_SRGB (not RG).
	var amber := _amber_emissive_fixture(32)
	_check(amber.detect_used_channels(Image.COMPRESS_SOURCE_SRGB) == Image.USED_CHANNELS_RGB,
		"amber B=0 emissive keeps USED_CHANNELS_RGB under COMPRESS_SOURCE_SRGB")
	_check(amber.detect_used_channels(Image.COMPRESS_SOURCE_GENERIC) == Image.USED_CHANNELS_RG,
		"amber B=0 emissive collapses to USED_CHANNELS_RG under COMPRESS_SOURCE_GENERIC")
	var amber_s3tc_srgb := amber.duplicate() as Image
	_check(amber_s3tc_srgb.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_SRGB) == OK
		and amber_s3tc_srgb.get_format() == Image.FORMAT_DXT1,
		"S3TC fallback with COMPRESS_SOURCE_SRGB keeps RGB DXT1 for B=0 emissive")
	var amber_s3tc_gen := amber.duplicate() as Image
	_check(amber_s3tc_gen.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_GENERIC) == OK
		and amber_s3tc_gen.get_format() == Image.FORMAT_RGTC_RG,
		"S3TC with COMPRESS_SOURCE_GENERIC collapses B=0 emissive to RGTC_RG")
	var amber_bc7 := b._compress(amber.duplicate(), false, true).get_image()
	var amber_ref_srgb := BUILD.linear_light_mips(amber.duplicate())
	var amber_ref_gen := amber_ref_srgb.duplicate() as Image
	_check(amber_ref_srgb.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_SRGB) == OK
		and amber_ref_gen.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_GENERIC) == OK,
		"amber BC7 references compressed with sRGB and generic hints")
	_check(amber_ref_srgb.get_data() != amber_ref_gen.get_data(),
		"amber B=0 gradient produces distinct BC7 bytes for COMPRESS_SOURCE_SRGB vs COMPRESS_SOURCE_GENERIC")
	_check(amber_bc7.get_format() == Image.FORMAT_BPTC_RGBA and amber_bc7.has_mipmaps()
		and amber_bc7.get_data() == amber_ref_srgb.get_data()
		and amber_bc7.get_data() != amber_ref_gen.get_data(),
		"amber emissive _compress(srgb=true) matches COMPRESS_SOURCE_SRGB and differs from COMPRESS_SOURCE_GENERIC")
	var amber_bc7_lin := b._compress(amber.duplicate(), false, false).get_image()
	var amber_lin_ref := amber.duplicate() as Image
	amber_lin_ref.generate_mipmaps()
	_check(amber_lin_ref.compress(Image.COMPRESS_BPTC, Image.COMPRESS_SOURCE_GENERIC) == OK
		and amber_bc7_lin.get_format() == Image.FORMAT_BPTC_RGBA
		and amber_bc7_lin.get_data() == amber_lin_ref.get_data(),
		"amber emissive _compress(srgb=false) matches COMPRESS_SOURCE_GENERIC")

	# 3. Verify pool_key() and _pooled() isolate srgb=true vs srgb=false and leave legacy srgb1 key behind.
	var k_srgb := BUILD.pool_key(color_img, false, true)
	var k_lin := BUILD.pool_key(color_img, false, false)
	var k_norm := BUILD.pool_key(color_img, true, false)
	_check(k_srgb != k_lin and k_srgb != k_norm and k_lin != k_norm,
		"pool_key distinguishes srgb=true (%s), srgb=false (%s), and normal=true (%s)" % [k_srgb, k_lin, k_norm])
	var hc := HashingContext.new()
	hc.start(HashingContext.HASH_SHA256)
	hc.update(("%d|64|64|%d|0|srgb1|" % [BUILD.GEN_VERSION, color_img.get_format()]).to_utf8_buffer())
	hc.update(color_img.get_data())
	var legacy_srgb1 := hc.finish().hex_encode().left(20) + "_c.res"
	_check(k_srgb != legacy_srgb1, "srgb pool_key leaves pre-5018 srgb1 key behind")

	var scratch := OS.get_temp_dir().path_join("vs_pbr_compress_srgb_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	DirAccess.make_dir_recursive_absolute(scratch.path_join("tex"))
	b.gen_root = scratch
	b.shared_tex = true
	var p_srgb := b._pooled(color_img.duplicate(), false, true)
	var p_lin := b._pooled(color_img.duplicate(), false, false)
	_check(p_srgb != null and p_lin != null and p_srgb.resource_path != p_lin.resource_path,
		"_pooled writes distinct pool files for srgb=true and srgb=false on identical pixels")
	if p_srgb != null and p_lin != null:
		_check(p_srgb.get_image().get_data() == got_srgb.get_data() and p_lin.get_image().get_data() == got_lin.get_data(),
			"_pooled payloads match _compress for both srgb=true and srgb=false")

	# 4. Verify _compress_material routes albedo/emission as sRGB BC7, roughness/data as linear BC7, normal as BC5.
	var shared_tex := ImageTexture.create_from_image(color_img)
	var mat := StandardMaterial3D.new()
	mat.resource_name = "T5018_hull"
	mat.albedo_texture = shared_tex
	mat.emission_enabled = true
	mat.emission_texture = shared_tex
	mat.roughness_texture = shared_tex
	mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	mat.normal_enabled = true
	mat.normal_texture = ImageTexture.create_from_image(norm_img)
	var used := {}
	_check(b._compress_material(mat, {}, used), "_compress_material succeeded on pooled material")
	_check(mat.albedo_texture == mat.emission_texture and mat.albedo_texture != mat.roughness_texture,
		"albedo and emission share the sRGB pool texture while roughness gets its own linear pool texture")
	_check(mat.albedo_texture.get_image().get_format() == Image.FORMAT_BPTC_RGBA
		and mat.roughness_texture.get_image().get_format() == Image.FORMAT_BPTC_RGBA
		and mat.normal_texture.get_image().get_format() == Image.FORMAT_RGTC_RG,
		"_compress_material produces BC7 for colour/data and BC5 for normal")
	b.free()
	_wipe(scratch)

	print("PBR COMPRESS SRGB %s" % ("PASS" if fails == 0 else "FAIL: %d" % fails))
	quit(0 if fails == 0 else 1)
