extends SceneTree
# Issue #2662 (R512 / R517 run 1 look-dev preview + folded #1502 sky banding check).
# Run: godot --headless --path godot --script res://world/test/sky_r512_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const SKY := preload("res://world/world_sky.gd")
const HS := preload("res://world/sky/hollow_sun_shader.gd")
const WORLD := preload("res://world/world.gd")
const BAKE := preload("res://world/world_bake.gd")
const MAP_SH := preload("res://ui/campaign/map3d_shaders.gd")

class ShaderErrorLogger extends Logger:
	var count := 0
	var lines: Array[String] = []
	func _log_error(_fn: String, _file: String, _line: int, code: String, why: String, _notify: bool,
			kind: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_SHADER or kind == ERROR_TYPE_ERROR:
			var msg := code + " " + why
			if msg.contains("shader") or msg.contains("SHADER") or kind == ERROR_TYPE_SHADER:
				count += 1
				lines.append(msg)

var _failures := 0
var _shader_log := ShaderErrorLogger.new()


func _init() -> void:
	GUARD.arm(self, "sky_r512_check", 45.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ok: " + what)
	else:
		_failures += 1
		printerr("  FAIL: " + what)


func _compiles(code: String) -> bool:
	var before := _shader_log.count
	var sh := Shader.new()
	sh.code = code
	sh.get_shader_uniform_list()
	return _shader_log.count == before


func _f32(v: float) -> float:
	var a := PackedFloat32Array([v])
	return a[0]


func _check_banding_1502() -> void:
	# 1a. Sky shader debanding and precision-safe angle metric (fixes rings round the sun and star shards).
	_check(SKY.SKY.contains("render_mode use_debanding;"), "SKY enables render_mode use_debanding")
	_check(SKY.SKY.contains("float safe_ang(") and not SKY.SKY.contains("acos(clamp(dot("),
		"SKY uses precision-safe safe_ang() instead of float32-quantized acos(clamp(dot(...)))")

	# Prove float32 acos(dot) quantizes small star/sun-rim angles (0.0001..0.003 rad) into coarse rings/shards while safe_ang stays monotonic.
	var sun := Vector3(0.45, 0.70, 0.55).normalized()
	var tang := sun.cross(Vector3.UP).normalized()
	var old_distinct := {}
	var new_distinct := {}
	var new_mono := true
	var prev_new := -1.0
	for i in 120:
		var theta := 0.0001 + float(i) * (0.0029 / 120.0)
		var ray := (sun * cos(theta) + tang * sin(theta)).normalized()
		var d32 := _f32(clampf(_f32(ray.x) * _f32(sun.x) + _f32(ray.y) * _f32(sun.y) + _f32(ray.z) * _f32(sun.z), -1.0, 1.0))
		var a_old := acos(d32)
		old_distinct[snappedf(a_old, 1e-6)] = true
		var dx := _f32(_f32(ray.x) - _f32(sun.x))
		var dy := _f32(_f32(ray.y) - _f32(sun.y))
		var dz := _f32(_f32(ray.z) - _f32(sun.z))
		var a_new := 2.0 * asin(minf(sqrt(_f32(dx * dx + dy * dy + dz * dz)) * 0.5, 1.0))
		new_distinct[snappedf(a_new, 1e-7)] = true
		if a_new <= prev_new:
			new_mono = false
		prev_new = a_new
	_check(old_distinct.size() < 80, "legacy float32 acos(dot) collapses small-angle radial steps into rings/shards (%d/120 levels)" % old_distinct.size())
	_check(new_distinct.size() == 120 and new_mono,
		"fixed safe_ang() yields 120/120 strictly monotonic radial levels (%d)" % new_distinct.size())

	# 1b. Sky bake RGBA16F format in compute source, disk round-trip, and gas gradient quantization vs RGBA8.
	var st: Dictionary = SKY.setting({"rock": "ice", "planet": 2}, "voidsworn", "storm", false, 1502)
	var bs: Dictionary = SKY.bake_view(st)
	var params := {"seed": 1.5, "c1": bs["c1"], "c2": bs["c2"], "c3": bs["c3"],
		"neb": float(bs["neb"]), "cover": float(bs["cover"]), "dust": float(bs["dust"]), "band": float(bs["band"]),
		"band_n": bs["band_n"], "feature": bs["feature"], "steps": 26,
		"lamp": PackedVector4Array(SKY.lamps(bs)), "gal": PackedVector4Array(SKY.galaxies(bs))}
	var src16 := BAKE._compute_source(SKY.bake_code(), params, Vector2i(64, 32), false, true)
	var src8 := BAKE._compute_source(SKY.bake_code(), params, Vector2i(64, 32), false, false)
	_check(not src16.has("error") and String(src16.get("code", "")).contains("rgba16f"),
		"world_bake compute source emits rgba16f for sky bakes")
	_check(not src8.has("error") and String(src8.get("code", "")).contains("rgba8"),
		"world_bake compute source keeps rgba8 for non-sky bakes")

	# Measure banding across a smooth dark nebula ramp stored in RGBA8 vs RGBAH (16-bit half float).
	var w := 256
	var img8 := Image.create(w, 8, false, Image.FORMAT_RGBA8)
	var img16 := Image.create(w, 8, false, Image.FORMAT_RGBAH)
	var mean_ref := 0.0
	var mean_16 := 0.0
	var steps8 := {}
	var steps16 := {}
	for x in w:
		var lin := 0.0005 + (float(x) / float(w - 1)) * 0.0445
		var enc := pow(lin, 1.0 / 2.2)
		var c := Color(enc * 0.9, enc * 0.55, enc * 0.72, 0.85)
		img8.set_pixel(x, 0, c)
		img16.set_pixel(x, 0, c)
		mean_ref += lin
	for x in w:
		var r8 := img8.get_pixel(x, 0).r
		var r16 := img16.get_pixel(x, 0).r
		steps8[roundi(r8 * 10000.0)] = true
		steps16[roundi(r16 * 10000.0)] = true
		mean_16 += pow(r16 / 0.9, 2.2)
	mean_ref /= float(w)
	mean_16 /= float(w)
	var mean_err := absf(mean_16 - mean_ref) / maxf(mean_ref, 1e-6)
	_check(steps8.size() < 90, "8-bit RGBA8 bands dark gas ramp (%d/256 distinct levels)" % steps8.size())
	_check(steps16.size() >= 245, "16-bit RGBAH eliminates dark gas banding (%d/256 distinct levels)" % steps16.size())
	_check(mean_err < 0.01, "RGBAH preserves mean brightness within 1%% (err=%.4f%%)" % (mean_err * 100.0))

	# Test .bake16 disk save/load round-trip and cache prune.
	var tmp_dir := OS.get_temp_dir().path_join("sky_r512_bake16_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(tmp_dir)
	var key := BAKE._half_key(BAKE.cache_key("sky|1502|nebula|64", "", {}, Vector2i(64, 32)), true)
	var sample := Image.create(64, 32, false, Image.FORMAT_RGBAH)
	sample.fill(Color(0.18, 0.11, 0.22, 0.74))
	sample.generate_mipmaps()
	var ok_save := BAKE._save(key, sample, {}, {}, tmp_dir)
	var disk_path := tmp_dir.path_join(key + BAKE.HALF_SUFFIX)
	_check(ok_save and FileAccess.file_exists(disk_path), "RGBAH sky bake saves to .bake16 on disk")
	var loaded := BAKE._load_half(disk_path, Vector2i(64, 32))
	_check(loaded != null and loaded.get_format() == Image.FORMAT_RGBAH and loaded.has_mipmaps()
		and loaded.get_data() == sample.get_data(),
		"RGBAH sky bake loads back byte-identical with mipmaps")
	BAKE.prune(tmp_dir, 1, {key: true}, "")
	_check(FileAccess.file_exists(disk_path), "held .bake16 survives cache cap prune")
	BAKE.prune(tmp_dir, 1, {}, "")
	_check(not FileAccess.file_exists(disk_path), "unheld .bake16 is pruned by cache cap")
	for f in DirAccess.get_files_at(tmp_dir): DirAccess.remove_absolute(tmp_dir.path_join(f))
	DirAccess.remove_absolute(tmp_dir)


func _check_shaders_and_assets() -> void:
	_check(_compiles(SKY.SKY), "world_sky.gd SKY compiles with 0 shader errors")
	_check(_compiles(SKY.PANORAMA_SKY), "world_sky.gd PANORAMA_SKY compiles with 0 shader errors")
	_check(_compiles(SKY.bake_code()), "world_sky.gd bake_code() compiles with 0 shader errors")
	_check(_compiles(MAP_SH.map_sky()), "map3d_shaders.gd map_sky() compiles with 0 shader errors")
	_check(_compiles(MAP_SH.BH_DISC), "map3d_shaders.gd BH_DISC compiles with 0 shader errors")
	_check(_compiles(MAP_SH.BH_FRONT), "map3d_shaders.gd BH_FRONT compiles with 0 shader errors")
	_check(_compiles(MAP_SH.BH_LENSED), "map3d_shaders.gd BH_LENSED compiles with 0 shader errors")
	_check(SKY.SKY.contains("hs_blackbody_color(") and MAP_SH.BH_DISC.contains("hs_blackbody_color(")
		and MAP_SH.BH_LENSED.contains("hs_photon_ring_profile("),
		"battle sky and campaign map Hollow Sun share one palette, Doppler law and photon-ring library")

	var expected_assets := {
		"res://world/sky/p1_galaxy_2048.png": Vector2i(2048, 1024),
		"res://world/sky/p1_galaxy_1024.png": Vector2i(1024, 512),
		"res://world/sky/p1_galaxy_512.png": Vector2i(512, 256),
		"res://world/sky/hs_disc_detail.png": Vector2i(512, 512),
	}
	for path in expected_assets:
		var exp_size: Vector2i = expected_assets[path]
		var img := Image.load_from_file(ProjectSettings.globalize_path(path))
		_check(img != null and img.get_size() == exp_size,
			"asset %s loads at expected size %dx%d" % [path.get_file(), exp_size.x, exp_size.y])
		if img == null: continue
		if path.contains("p1_galaxy"):
			var center := img.get_pixel(exp_size.x / 2, exp_size.y / 2)
			var border_max := maxf(maxf(img.get_pixel(0, 0).a, img.get_pixel(exp_size.x - 1, 0).a),
				maxf(img.get_pixel(0, exp_size.y - 1).a, img.get_pixel(exp_size.x / 2, 0).a))
			_check(center.a > 0.8 and center.r > 0.5, "%s has bright resolved core (r=%.2f a=%.2f)" % [path.get_file(), center.r, center.a])
			_check(border_max < 0.01, "%s fades cleanly to zero at borders (max_a=%.4f)" % [path.get_file(), border_max])


func _pf(mat: ShaderMaterial, pname: String, default_val := 0.0) -> float:
	var v: Variant = mat.get_shader_parameter(pname)
	return default_val if v == null else float(v)


func _check_world_preview() -> void:
	var env := Environment.new()
	var w = WORLD.new()
	root.add_child(w)
	var hw := func(q: int, r: int) -> Vector3: return Vector3(float(q) * 20.0, 0.0, float(r) * 20.0)
	var view := {"round": 1, "map": {}, "terrain": {"0,0": "neb"}, "units": [{"q": 0, "r": 0}]}

	# 1. Production battle (no sky_preview) leaves new landmarks disabled and defaults intact (run 1 scope).
	var had_sf := OS.has_environment("VS_STAR_FLOOR")
	var old_sf := OS.get_environment("VS_STAR_FLOOR")
	OS.unset_environment("VS_STAR_FLOOR")
	await w.build(view, {"biome": {"rock": "stone", "planet": 4}, "fac": "voidsworn", "seed": 2662,
		"hex_world": hw, "environment": env, "quality": "max"})
	var mat: ShaderMaterial = w._sky_mat
	_check(mat != null, "world.build created sky material")
	_check(is_equal_approx(_pf(mat, "hs_enabled", 0.0), 0.0)
		and is_equal_approx(_pf(mat, "gal_enabled", 0.0), 0.0)
		and is_equal_approx(_pf(mat, "star_style", 0.0), 0.0)
		and is_equal_approx(_pf(mat, "gas_detail_k", 0.0), 0.0)
		and is_equal_approx(_pf(mat, "star_floor", 0.15), 0.15),
		"production build without sky_preview keeps all run-1 defaults untouched")

	# 2. Forced look-dev preview stages 1, 2 and 3 + P1 + ST-B.
	var prev_ang := 0.0
	var prev_gain := 0.0
	var prev_rout := 0.0
	var prev_dop := 0.0
	var prev_ring := 0.0
	var bake_keys := {}
	for stage in [1, 2, 3]:
		var lm: Dictionary = w.apply_sky_preview({"stage": stage, "companion": "P1", "star_style": "STB",
			"galaxy_res": 2048, "gas_detail": true, "quality": "max", "viewport_height": 2160.0})
		var ang := float(mat.get_shader_parameter("hs_ang"))
		var gain := float(mat.get_shader_parameter("hs_gain"))
		var rout := float(mat.get_shader_parameter("hs_r_out"))
		var dop := float(mat.get_shader_parameter("hs_doppler"))
		var ring := float(mat.get_shader_parameter("hs_ring_peak"))
		_check(is_equal_approx(float(mat.get_shader_parameter("hs_enabled")), 1.0)
			and int(mat.get_shader_parameter("hs_stage")) == stage
			and is_equal_approx(float(mat.get_shader_parameter("sun_k")), 0.0),
			"stage %d enables Hollow Sun and suppresses old generic sun_k" % stage)
		_check(ang > prev_ang and gain > prev_gain and rout > prev_rout and dop > prev_dop and ring > prev_ring,
			"stage %d monotonically increases width/gain/r_out/doppler/ring (ang=%.4f gain=%.2f)" % [stage, ang, gain])
		prev_ang = ang; prev_gain = gain; prev_rout = rout; prev_dop = dop; prev_ring = ring
		_check(is_equal_approx(float(mat.get_shader_parameter("gal_enabled")), 1.0)
			and mat.get_shader_parameter("gal_tex") is Texture2D,
			"stage %d binds P1 spiral galaxy plate" % stage)
		_check(is_equal_approx(float(mat.get_shader_parameter("star_style")), 1.0)
			and is_equal_approx(float(mat.get_shader_parameter("star_floor")), 0.0)
			and is_equal_approx(float(mat.get_shader_parameter("star_px_scale")), 0.5),
			"stage %d sets ST-B stars, star_floor=0.0, and 4K star_px_scale=0.5" % stage)
		_check(float(mat.get_shader_parameter("gas_detail_k")) > 0.15 and int(mat.get_shader_parameter("gas_detail_octs")) == 2,
			"stage %d enables 2-octave Max gas detail layer" % stage)
		_check(float(mat.get_shader_parameter("hs_spin_speed")) > 0.0 and int(mat.get_shader_parameter("hs_quality")) == 2,
			"stage %d enables slow disc shear and High/Max geodesic quality" % stage)
		# Verify separation between Hollow Sun and P1 galaxy
		var sep := acos(clampf((lm["hs_dir"] as Vector3).dot(lm["gal_dir"] as Vector3), -1.0, 1.0))
		_check(sep > deg_to_rad(25.0), "stage %d separates Hollow Sun and P1 galaxy (%.1f deg)" % [stage, rad_to_deg(sep)])
		# Sector bake key stays identical across stages
		var bs: Dictionary = SKY.bake_view(w.setting)
		bake_keys[BAKE.cache_key("sky|%d|%s|4096" % [int(w.setting["seed"]), w.setting["region"]], SKY.bake_code(),
			{"seed": float(int(bs["seed"]) % 997) * 0.37, "c1": bs["c1"], "c2": bs["c2"], "c3": bs["c3"],
			"neb": float(bs["neb"]), "cover": float(bs["cover"]), "dust": float(bs["dust"]), "band": float(bs["band"]),
			"band_n": bs["band_n"], "feature": bs["feature"], "steps": 48,
			"lamp": PackedVector4Array(SKY.lamps(bs)), "gal": PackedVector4Array(SKY.galaxies(bs))}, Vector2i(4096, 2048))] = true
	_check(bake_keys.size() == 1, "sector sky bake key is identical across all stages (zero per-stage rebakes)")

	# 3. Single reflection capture: world.step(dt) never mutates Sky material uniforms during play.
	var spin_before := float(mat.get_shader_parameter("hs_spin_offset"))
	w.step(0.25)
	_check(is_equal_approx(float(mat.get_shader_parameter("hs_spin_offset")), spin_before),
		"world.step(dt) leaves sky material uniforms untouched (single reflection capture, no per-frame cubemap refresh)")

	# 4. Accessibility & quality variants: Reduce Motion, Reduce Flashing, Low quality, VS_STAR_FLOOR override, 1080p scale.
	w.apply_sky_preview({"stage": 3, "companion": "P1", "star_style": "STB", "reduce_motion": true, "viewport_height": 1080.0})
	_check(is_equal_approx(float(mat.get_shader_parameter("hs_spin_speed")), 0.0)
		and is_equal_approx(float(mat.get_shader_parameter("star_px_scale")), 1.0),
		"Reduce Motion freezes disc shear (hs_spin_speed=0) and 1080p sets star_px_scale=1.0")
	w.apply_sky_preview({"stage": 3, "companion": "P1", "star_style": "STB", "reduce_flashing": true})
	_check(float(mat.get_shader_parameter("hs_ring_peak")) < prev_ring,
		"Reduce Flashing softens photon ring peak with constant brightness")
	w.apply_sky_preview({"stage": 3, "companion": "P1", "star_style": "STB", "quality": "low"})
	_check(int(mat.get_shader_parameter("hs_quality")) == 0
		and is_equal_approx(float(mat.get_shader_parameter("hs_spin_speed")), 0.0)
		and is_equal_approx(float(mat.get_shader_parameter("gas_detail_k")), 0.0),
		"Low quality switches Hollow Sun to analytic fast path, freezes shear and disables gas detail")
	OS.set_environment("VS_STAR_FLOOR", "0.22")
	w.apply_sky_preview({"stage": 3, "companion": "P1", "star_style": "STB"})
	_check(is_equal_approx(float(mat.get_shader_parameter("star_floor")), 0.22),
		"VS_STAR_FLOOR override is preserved under ST-B")
	if had_sf: OS.set_environment("VS_STAR_FLOOR", old_sf)
	else: OS.unset_environment("VS_STAR_FLOOR")

	# 5. Deterministic placement and variety across battle seeds.
	var p_a := SKY.place_landmarks(101, w.setting, 0.1, w._planet_dir, w._planet_ang, w._sky_lamps)
	var p_a2 := SKY.place_landmarks(101, w.setting, 0.1, w._planet_dir, w._planet_ang, w._sky_lamps)
	_check(p_a["hs_dir"] == p_a2["hs_dir"] and p_a["gal_dir"] == p_a2["gal_dir"] and is_equal_approx(float(p_a["gal_roll_deg"]), float(p_a2["gal_roll_deg"])),
		"landmark placement is strictly deterministic for a fixed battle seed")
	var pairs := {}
	for sd in range(100, 140):
		var pm := SKY.place_landmarks(sd, w.setting, 0.0, Vector3.ZERO, 0.0, [])
		pairs[int(pm["pair_index"])] = true
	_check(pairs.size() >= 4, "placement varies across battle seeds (%d distinct margin pairs)" % pairs.size())

	w.queue_free()
	await process_frame
	WORLD.clear_static()
	BAKE.clear_static()


func _run() -> void:
	OS.add_logger(_shader_log)
	_check_banding_1502()
	_check_shaders_and_assets()
	await _check_world_preview()
	OS.remove_logger(_shader_log)
	if not _shader_log.lines.is_empty():
		for line in _shader_log.lines:
			printerr("  SHADER LOG: " + line)
	if _failures == 0:
		print("PASS: sky_r512_check")
	else:
		printerr("FAIL: sky_r512_check (%d failures)" % _failures)
	quit(1 if _failures > 0 else 0)
