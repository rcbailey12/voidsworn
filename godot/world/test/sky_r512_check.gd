extends SceneTree
# Issue #2662 (R512 / R517 run 1 look-dev preview + folded #1502 sky banding check).
# Run: godot --headless --path godot --script res://world/test/sky_r512_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const SKY := preload("res://world/world_sky.gd")
const HS := preload("res://world/sky/hollow_sun_shader.gd")
const WS := preload("res://world/world_shaders.gd")
const SHOTS := preload("res://world/stop_sky_shots.gd")
const WORLD := preload("res://world/world.gd")
const LOOK := preload("res://render/look.gd")
const BAKE := preload("res://world/world_bake.gd")
const MAP_SH := preload("res://ui/campaign/map3d_shaders.gd")
const MAP_SYS := preload("res://ui/campaign/map3d_system.gd")
const CAMERA_RIG := preload("res://render/camera_rig.gd")
const HUD := preload("res://ui/battle/hud.gd")
const BOARD := preload("res://render/board.gd")

class LayoutBattle:
	var cam: Camera3D
	var hud: CanvasLayer
	var board: Node3D
	var world := {"_planet_pos": Vector3.ZERO, "_planet_R": 0.0}
	var views := {}
	# The live capture also tests moving ship plates. This fixture tests the real fixed panels.
	func _ship_plates(_size: Vector2, _pointer: Vector2, _show: bool) -> void:
		pass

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
	# The 2,400-pose sweep and scored capture walk can take over a minute on the PC.
	GUARD.arm(self, "sky_r512_check", 120.0)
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


# --- Exact CPU mirror of world_shaders.gd:wvn3 + world_sky.gd:BAKE_BODY for real-setting banding proof ---

func _fract(x: float) -> float:
	return x - floorf(x)


func _wh31(p: Vector3) -> float:
	var q := Vector3(_fract(p.x * 0.1031), _fract(p.y * 0.1031), _fract(p.z * 0.1031))
	var d := q.dot(Vector3(q.z + 31.32, q.y + 31.32, q.x + 31.32))
	q += Vector3(d, d, d)
	return _fract((q.x + q.y) * q.z)


func _wvn3(x: Vector3) -> float:
	var ix := floorf(x.x); var iy := floorf(x.y); var iz := floorf(x.z)
	var fx: float = x.x - ix; var fy: float = x.y - iy; var fz: float = x.z - iz
	fx = fx * fx * (3.0 - 2.0 * fx)
	fy = fy * fy * (3.0 - 2.0 * fy)
	fz = fz * fz * (3.0 - 2.0 * fz)
	var c000 := _wh31(Vector3(ix, iy, iz))
	var c100 := _wh31(Vector3(ix + 1.0, iy, iz))
	var c010 := _wh31(Vector3(ix, iy + 1.0, iz))
	var c110 := _wh31(Vector3(ix + 1.0, iy + 1.0, iz))
	var c001 := _wh31(Vector3(ix, iy, iz + 1.0))
	var c101 := _wh31(Vector3(ix + 1.0, iy, iz + 1.0))
	var c011 := _wh31(Vector3(ix, iy + 1.0, iz + 1.0))
	var c111 := _wh31(Vector3(ix + 1.0, iy + 1.0, iz + 1.0))
	var x00 := lerpf(c000, c100, fx)
	var x10 := lerpf(c010, c110, fx)
	var x01 := lerpf(c001, c101, fx)
	var x11 := lerpf(c011, c111, fx)
	return lerpf(lerpf(x00, x10, fy), lerpf(x01, x11, fy), fz)


func _fbm3n(p: Vector3, oct: int) -> float:
	var a := 0.5
	var s := 0.0
	var q := p
	for k in oct:
		s += a * _wvn3(q)
		q = q * 2.07 + Vector3(3.1, 3.1, 3.1)
		a *= 0.5
	return s


func _eval_bake_body_pixel(d: Vector3, bs: Dictionary, lamps: Array, steps := 12) -> Color:
	var seed_f := float(int(bs["seed"]) % 997) * 0.37
	var c1: Vector3 = bs["c1"]
	var c2: Vector3 = bs["c2"]
	var c3: Vector3 = bs["c3"]
	var neb := float(bs["neb"])
	var cover := float(bs["cover"])
	var dust_k := float(bs["dust"])
	var band := float(bs["band"])
	var band_n: Vector3 = bs["band_n"]
	var feature: Vector3 = bs["feature"]

	# galaxy_band(d, rift) from world_sky.gd:BAKE_BODY
	var y := d.dot(band_n)
	var yc := y / 0.17
	var yw := y / 0.42
	var yr := y / 0.06
	var core := exp(-yc * yc)
	var wide := exp(-yw * yw)
	var cdir := band_n.cross(Vector3(0.31, 0.0, 0.95)).normalized()
	var proj := (d - band_n * y)
	var cen := 0.5 + 0.5 * (proj.normalized().dot(cdir) if proj.length() > 1e-5 else 0.0)
	var clump := _fbm3n(d * 9.0 + Vector3(seed_f * 0.7, seed_f * 0.7, seed_f * 0.7), 3)
	var lum_b := (core * (0.4 + 0.9 * smoothstep(0.35, 0.75, clump)) + wide * 0.18) * (0.6 + 0.9 * cen * cen)
	var rn := _fbm3n(d * 6.0 + Vector3(5.0, seed_f, 1.0), 3)
	var rift := 1.0 - exp(-yr * yr) * smoothstep(0.35, 0.6, rn) * 0.85 - core * smoothstep(0.55, 0.75, rn) * 0.4
	var bg := Vector3(0.55, 0.62, 0.8).lerp(Vector3(1.0, 0.82, 0.6), cen * cen) * lum_b * band * 0.06

	# Ray march matching BAKE_BODY shell [0.55..1.6]
	var col := Vector3.ZERO
	var T := 1.0
	var dt := (1.6 - 0.55) / float(steps)
	for i in steps:
		if T < 0.01: break
		var t := 0.55 + dt * (float(i) + 0.5)
		var p := d * t
		var q := p * 1.6 + Vector3(seed_f, seed_f, seed_f)
		var f := p.normalized().dot(feature)
		var m := _fbm3n(q * 0.55, 3) + 0.38 * smoothstep(0.2, 0.95, f) - 0.2 * (1.0 - cover)
		if m < 0.2: continue
		var mask := smoothstep(0.42, 0.68, m)
		var w := Vector3(_fbm3n(q * 1.1 + Vector3(4.0, 4.0, 4.0), 2),
			_fbm3n(q * 1.1 + Vector3(9.0, 9.0, 9.0), 2),
			_fbm3n(q * 1.1 + Vector3(15.0, 15.0, 15.0), 2)) - Vector3(0.5, 0.5, 0.5)
		var r := q * 1.9 + w * 2.4
		var n := _fbm3n(r, 3)
		var gas := mask * smoothstep(0.38, 0.85, n) * 0.85
		var dn := _fbm3n(r * 1.3 + w * 1.5 + Vector3(21.0, 21.0, 21.0), 3)
		var dst := smoothstep(0.5, 0.72, dn) * smoothstep(0.3, 0.6, m + 0.1) * dust_k
		if gas + dst < 0.002: continue
		var hue := _fbm3n(q * 0.9 + w + Vector3(31.0, 31.0, 31.0), 2)
		var lit := 0.35
		var hot := Vector3.ZERO
		for lv in lamps:
			var l4: Vector4 = lv
			if l4.w <= 0.0: continue
			var lp := Vector3(l4.x, l4.y, l4.z).normalized()
			var dist := p.distance_to(lp)
			var e := l4.w / (1.0 + dist * dist * 26.0)
			lit += e
			hot += c3 * e * exp(-dist * dist * 40.0) * 0.6
		var ec := c2.lerp(c1, smoothstep(0.32, 0.68, hue))
		ec = ec.lerp(c3, smoothstep(0.62, 0.9, gas) * 0.35)
		var em := (ec * lit + hot) * gas * neb
		var sig := gas * 2.2 + dst * 9.0
		var a := 1.0 - exp(-sig * dt * 3.0)
		col += T * (em * dt * 3.0 + c2.lerp(Vector3(0.05, 0.05, 0.05), 0.5) * dst * dt * 0.05)
		T *= 1.0 - a * lerpf(0.35, 1.0, clampf(dst * 3.0, 0.0, 1.0))

	var lum := col.dot(Vector3(0.299, 0.587, 0.114))
	col = Vector3(maxf(lerpf(lum, col.x, 1.45), 0.0), maxf(lerpf(lum, col.y, 1.45), 0.0), maxf(lerpf(lum, col.z, 1.45), 0.0))
	col *= 0.6 + 0.8 * smoothstep(0.0, 0.25, lum)
	var c := col + bg * (T * rift)
	var gr := pow(clampf(c.x, 0.0, 1.0), 1.0 / 2.2)
	var gg := pow(clampf(c.y, 0.0, 1.0), 1.0 / 2.2)
	var gb := pow(clampf(c.z, 0.0, 1.0), 1.0 / 2.2)
	return Color(gr, gg, gb, clampf(T * rift, 0.0, 1.0))


func _check_banding_1502() -> void:
	# 1a. Sky shader debanding and precision-safe angle metric (fixes rings round the sun and star shards).
	_check(SKY.SKY.contains("render_mode use_debanding;"), "SKY enables render_mode use_debanding")
	_check(SKY.SKY.contains("safe_ang(EYEDIR, normalize(sun_dir))") and not SKY.SKY.contains("acos(clamp(dot("),
		"SKY uses precision-safe safe_ang() instead of float32-quantized acos(clamp(dot(...)))")

	# 1b. Evaluate real BAKE_BODY panorama math for nebula_storm and deep_storm into RGBA8 (base) vs RGBAH (fix),
	# plus real SKY sun halo composited over the baked panorama.
	var settings_cases := [
		["nebula_storm", {"rock": "ice", "planet": 2}, "sunward", 1502],
		["deep_storm", {"rock": "carbon", "planet": 6}, "eclipse", 1503],
	]
	for sc in settings_cases:
		var cname: String = sc[0]
		var st: Dictionary = SKY.setting(sc[1], String(sc[2]), "storm", false, int(sc[3]))
		var bs: Dictionary = SKY.bake_view(st)
		var lamps: Array = SKY.lamps(bs)
		var params := {"seed": float(int(bs["seed"]) % 997) * 0.37, "c1": bs["c1"], "c2": bs["c2"], "c3": bs["c3"],
			"neb": float(bs["neb"]), "cover": float(bs["cover"]), "dust": float(bs["dust"]), "band": float(bs["band"]),
			"band_n": bs["band_n"], "feature": bs["feature"], "steps": 26,
			"lamp": PackedVector4Array(lamps), "gal": PackedVector4Array(SKY.galaxies(bs))}
		var src16 := BAKE._compute_source(SKY.bake_code(), params, Vector2i(64, 32), false, true)
		var src8 := BAKE._compute_source(SKY.bake_code(), params, Vector2i(64, 32), false, false)
		_check(not src16.has("error") and String(src16.get("code", "")).contains("rgba16f"),
			"%s compute source emits rgba16f when half_float=true" % cname)
		_check(not src8.has("error") and String(src8.get("code", "")).contains("rgba8"),
			"%s compute source emits rgba8 when half_float=false" % cname)
		_check(String(src8.get("code", "")).contains(SKY.SKY_BAKE_DITHER)
			and not String(src16.get("code", "")).contains(SKY.SKY_BAKE_DITHER)
			and BAKE._bake_target_code(SKY.bake_code(), false) == SKY.bake_code()
			and not BAKE._bake_target_code(SKY.bake_code(), true).contains(SKY.SKY_BAKE_DITHER),
			"%s actual compute and raster keep /255 dither only for RGBA8" % cname)

		# Sample 128 real BAKE_BODY rays sweeping from feature core into dark edge gradient.
		var feat: Vector3 = (bs["feature"] as Vector3).normalized()
		var tang := feat.cross(Vector3.UP)
		if tang.length() < 0.1: tang = feat.cross(Vector3.RIGHT)
		tang = tang.normalized()
		var n_px := 128
		var img8 := Image.create(n_px, 4, false, Image.FORMAT_RGBA8)
		var img16 := Image.create(n_px, 4, false, Image.FORMAT_RGBAH)
		var ref_mean := 0.0
		var mean8 := 0.0
		var mean16 := 0.0
		for i in n_px:
			var ang := float(i) / float(n_px - 1) * 1.15
			var ray := (feat * cos(ang) + tang * sin(ang)).normalized()
			var enc := _eval_bake_body_pixel(ray, bs, lamps, 10)
			# Match Vulkan rgba8 imageStore nearest-even rounding instead of CPU set_pixel floor truncation.
			var enc8 := Color(roundf(enc.r * 255.0) / 255.0, roundf(enc.g * 255.0) / 255.0,
				roundf(enc.b * 255.0) / 255.0, roundf(enc.a * 255.0) / 255.0)
			img8.set_pixel(i, 0, enc8)
			img16.set_pixel(i, 0, enc)
			var lin_ref := pow(enc.r, 2.2) * 0.2126 + pow(enc.g, 2.2) * 0.7152 + pow(enc.b, 2.2) * 0.0722
			ref_mean += lin_ref
		var levels8 := {}
		var levels16 := {}
		for i in n_px:
			var c8 := img8.get_pixel(i, 0)
			var c16 := img16.get_pixel(i, 0)
			var l8 := pow(maxf(c8.r, 0.0), 2.2) * 0.2126 + pow(maxf(c8.g, 0.0), 2.2) * 0.7152 + pow(maxf(c8.b, 0.0), 2.2) * 0.0722
			var l16 := pow(maxf(c16.r, 0.0), 2.2) * 0.2126 + pow(maxf(c16.g, 0.0), 2.2) * 0.7152 + pow(maxf(c16.b, 0.0), 2.2) * 0.0722
			mean8 += l8
			mean16 += l16
			levels8[roundi(c8.r * 4096.0) * 10000 + roundi(c8.g * 4096.0)] = true
			levels16[roundi(c16.r * 4096.0) * 10000 + roundi(c16.g * 4096.0)] = true
		ref_mean /= float(n_px)
		mean8 /= float(n_px)
		mean16 /= float(n_px)
		var lum_err16 := absf(mean16 - ref_mean) / maxf(ref_mean, 1e-5)
		var lum_delta := absf(mean16 - mean8) / maxf(mean8, 1e-5)
		_check(levels8.size() < levels16.size() and levels16.size() >= 115,
			"%s real BAKE_BODY transect: RGBA8 quantizes (%d/128) while RGBAH preserves continuous levels (%d/128)" % [
				cname, levels8.size(), levels16.size()])
		_check(lum_err16 < 0.01 and lum_delta < 0.01,
			"%s real BAKE_BODY mean brightness preserved within 1%% (ref_err=%.4f%%, 8v16=%.3f%%)" % [
				cname, lum_err16 * 100.0, lum_delta * 100.0])

	# 1c. Real SKY sun halo composited over per-ray BAKE_BODY nebula_storm sky:
	# base (RGBA8 panorama + float32 acos(dot)) vs candidate (RGBAH panorama + safe_ang()), strict 1% parity.
	var sun := LOOK.sun_direction(LOOK.sky_sun_direction())
	var stang := sun.cross(Vector3.UP).normalized()
	var st_sun: Dictionary = SKY.setting({"rock": "ice", "planet": 2}, "sunward", "storm", false, 1502)
	var bs_sun: Dictionary = SKY.bake_view(st_sun)
	var lamps_sun: Array = SKY.lamps(bs_sun)
	var halo_img8 := Image.create(120, 2, false, Image.FORMAT_RGBA8)
	var halo_img16 := Image.create(120, 2, false, Image.FORMAT_RGBAH)
	var halo_rays: Array[Vector3] = []
	for i in 120:
		var theta := 0.0004 + float(i) * (0.0036 / 120.0)
		var ray := (sun * cos(theta) + stang * sin(theta)).normalized()
		halo_rays.append(ray)
		var enc := _eval_bake_body_pixel(ray, bs_sun, lamps_sun, 8)
		var enc8 := Color(roundf(enc.r * 255.0) / 255.0, roundf(enc.g * 255.0) / 255.0,
			roundf(enc.b * 255.0) / 255.0, roundf(enc.a * 255.0) / 255.0)
		halo_img8.set_pixel(i, 0, enc8)
		halo_img16.set_pixel(i, 0, enc)
	var old_halo_levels := {}
	var new_halo_levels := {}
	var halo_mean_old := 0.0
	var halo_mean_new := 0.0
	var new_halo_mono := true
	var prev_halo := 1e9
	for i in 120:
		var ray: Vector3 = halo_rays[i]
		var c8 := halo_img8.get_pixel(i, 0)
		var c16 := halo_img16.get_pixel(i, 0)
		var bg8 := pow(maxf(c8.r, 0.0), 2.2) * 0.2126 + pow(maxf(c8.g, 0.0), 2.2) * 0.7152 + pow(maxf(c8.b, 0.0), 2.2) * 0.0722
		var bg16 := pow(maxf(c16.r, 0.0), 2.2) * 0.2126 + pow(maxf(c16.g, 0.0), 2.2) * 0.7152 + pow(maxf(c16.b, 0.0), 2.2) * 0.0722
		var d32 := _f32(clampf(_f32(ray.x) * _f32(sun.x) + _f32(ray.y) * _f32(sun.y) + _f32(ray.z) * _f32(sun.z), -1.0, 1.0))
		var a_old := acos(d32)
		var h_old := bg8 + exp(-a_old * a_old / 0.0012) * 1.2 + 0.002 / (0.001 + a_old * a_old) * 0.12
		old_halo_levels[snappedf(h_old, 1e-6)] = true
		halo_mean_old += h_old
		var dx := _f32(_f32(ray.x) - _f32(sun.x))
		var dy := _f32(_f32(ray.y) - _f32(sun.y))
		var dz := _f32(_f32(ray.z) - _f32(sun.z))
		var a_new := 2.0 * asin(minf(sqrt(_f32(dx * dx + dy * dy + dz * dz)) * 0.5, 1.0))
		var h_new := bg16 + exp(-a_new * a_new / 0.0012) * 1.2 + 0.002 / (0.001 + a_new * a_new) * 0.12
		new_halo_levels[snappedf(h_new, 1e-7)] = true
		halo_mean_new += h_new
		if h_new >= prev_halo:
			new_halo_mono = false
		prev_halo = h_new
	halo_mean_old /= 120.0
	halo_mean_new /= 120.0
	var halo_parity := absf(halo_mean_new - halo_mean_old) / maxf(halo_mean_old, 1e-5)
	_check(old_halo_levels.size() < 95,
		"base RGBA8 + float32 acos(dot) collapses per-ray sun-halo profile into rings (%d/120 levels)" % old_halo_levels.size())
	_check(new_halo_levels.size() == 120 and new_halo_mono,
		"fixed RGBAH + safe_ang() per-ray sun-halo profile is strictly monotonic across 120/120 levels (%d)" % new_halo_levels.size())
	_check(halo_parity < 0.01,
		"per-ray sun-halo mean brightness preserved within 1%% (delta=%.4f%%)" % (halo_parity * 100.0))

	# 1d. Test .bake16 disk save/load round-trip and cache prune.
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


func _shader_uniforms(code: String) -> Array[String]:
	var sh := Shader.new()
	sh.code = code
	var names: Array[String] = []
	for u in sh.get_shader_uniform_list():
		names.append(String(u["name"]))
	return names


func _uses_shared(code: String, calls: Array[String]) -> bool:
	if not code.contains(HS.SHARED_COLOR_LIB):
		return false
	var body := code.replace(HS.SHARED_COLOR_LIB, "")
	for call in calls:
		if not body.contains(call):
			return false
	return true


func _check_shaders_and_assets() -> void:
	var shared_disc := HS.shared_disc_shader(WS.DISC)
	var shared_disc_soft := HS.shared_disc_shader(WS.disc_soft())
	var shared_haze := HS.shared_haze_shader(WS.DISC_HAZE)
	var shared_lens := HS.shared_lens_shader(WS.LENS)

	_check(_compiles(SKY.SKY), "production SKY compiles with 0 shader errors")
	_check(_compiles(SKY.SKY_PREVIEW), "SKY_LOOKDEV variant compiles with 0 shader errors")
	_check(SKY.SKY_PREVIEW.contains("d_sample = hs_background_ray(d,")
		and SKY.SKY_PREVIEW.contains("normalize(axis + (d - axis) * hs_lens_scale(cone_r, shadow_r))")
		and SKY.SKY_PREVIEW.contains("st = star_layer(d_sample,")
		and SKY.SKY_PREVIEW.contains("dot(d, gal_dir) > gal_cos_cone")
		and not SKY.SKY_PREVIEW.contains("dot(d_sample, gal_dir) > gal_cos_cone"),
		"background warp stays local and cannot sample the distant P1 plate")
	_check(SKY.SKY_PREVIEW.contains("has_neb > 0.5 && gas_detail_k > 0.001")
		and SKY.SKY_PREVIEW.contains("preview_veil(d, bank, veil, hs_light")
		and SKY.SKY_PREVIEW.contains("vec3 field = preview_veil_field(p);")
		and SKY.SKY_PREVIEW.find("col = col * near_trans * (1.0 - fore_dust) + near_gas;") > SKY.SKY_PREVIEW.find("col = col * hs_bg_trans"),
		"unbent foreground gas overlays the disc and is off in the Gas Detail A/B")
	_check(not SKY.SKY_PREVIEW.contains("stb_spikes(") and SKY.SKY_PREVIEW.contains("float m = pow(u_mag, 5.0);")
		and SKY.SKY_PREVIEW.contains("float shoulder = 0.032 * m * m"),
		"ST-B keeps round pinpoints with a faint majority and very small bright-star shoulders")
	var prod_uniforms := _shader_uniforms(SKY.SKY)
	var preview_uniforms := _shader_uniforms(SKY.SKY_PREVIEW)
	for pname in ["hs_enabled", "hs_crown", "gal_tex", "gas_detail_k", "nebula_bank_dir", "star_style", "cubemap_probe_encode", "cubemap_probe_rev"]:
		_check(not prod_uniforms.has(pname) and preview_uniforms.has(pname), pname + " is preview-only")
	_check(SKY.SKY_PREVIEW.contains("uniform float cubemap_probe_encode = 0.0;")
		and SKY.SKY_PREVIEW.contains("uniform float cubemap_probe_rev = 0.0;")
		and not SKY.SKY_PREVIEW.contains("TIME"), "preview probe defaults to zero and never reads TIME")
	_check(MAP_SH.map_sky() == SKY.SKY, "campaign map uses the production variant")
	var drifted_disc := WS.DISC.replace("return c * (2.6 - 2.0 * u);", "return c;")
	var drifted_haze := WS.DISC_HAZE.replace("0.1, 0.9, u", "0.2, 0.9, u")
	_check(HS.shared_disc_shader(drifted_disc) == drifted_disc and _compiles(drifted_disc)
		and HS.shared_haze_shader(drifted_haze) == drifted_haze and _compiles(drifted_haze)
		and HS.shared_lens_shader(shared_lens) == shared_lens,
		"failed shader rewrites fall back to the entire base shader, including after a partial match")
	_check(_compiles(SKY.PANORAMA_SKY), "world_sky.gd PANORAMA_SKY compiles with 0 shader errors")
	_check(_compiles(SKY.bake_code()), "world_sky.gd bake_code() compiles with 0 shader errors")
	_check(_compiles(MAP_SH.map_sky()), "map3d_shaders.gd map_sky() compiles with 0 shader errors")
	_check(_compiles(MAP_SH.BH_DISC), "map3d_shaders.gd BH_DISC compiles with 0 shader errors")
	_check(_compiles(MAP_SH.BH_FRONT), "map3d_shaders.gd BH_FRONT compiles with 0 shader errors")
	_check(_compiles(MAP_SH.BH_LENSED), "map3d_shaders.gd BH_LENSED compiles with 0 shader errors")
	_check(_compiles(shared_disc), "podium/dead-star shared_disc_shader(WS.DISC) compiles with 0 shader errors")
	_check(_compiles(shared_disc_soft), "podium/dead-star shared_disc_shader(WS.disc_soft()) compiles with 0 shader errors")
	_check(_compiles(shared_haze), "podium/dead-star shared_haze_shader(WS.DISC_HAZE) compiles with 0 shader errors")
	_check(_compiles(shared_lens), "podium/dead-star shared_lens_shader(WS.LENS) compiles with 0 shader errors")
	# issue 3217 (Neon, look_3068r2): no radial seam where the angle wraps, and no lens border on screen
	for pair in [["DISC", shared_disc], ["DISC_SOFT", shared_disc_soft], ["DISC_HAZE", shared_haze], ["LENS", shared_lens]]:
		var code: String = pair[1]
		_check(code.contains("ring_fbm(") and not code.contains("wfbm(vec2("),
			"%s draws its swirl with ring_fbm (noise on a circle), never flat noise fed the wrapping angle" % pair[0])
	_check(shared_lens.contains("ALPHA = 1.0 - smoothstep(0.7, 1.0, r);"), "the dead-star lens fades out well inside its quad")
	# Artoo on PR 3227: GLSL leaves smoothstep undefined when edge0 >= edge1, so the lens uses rising edges only
	var lens_desc := RegEx.create_from_string("smoothstep\\(\\s*(-?[0-9.]+)\\s*,\\s*(-?[0-9.]+)\\s*,")
	var desc_found := []
	for m in lens_desc.search_all(WS.LENS):
		if float(m.get_string(1)) >= float(m.get_string(2)):
			desc_found.append(m.get_string(0))
	_check(desc_found.is_empty(), "the dead-star lens has no smoothstep with a falling edge pair %s" % str(desc_found))
	_check(shared_lens.contains("float off_screen = smoothstep(-0.08, 0.0, max(out_uv.x, out_uv.y));")
		and shared_lens.contains("max(max(on_disc, on_core), off_screen)") and not shared_lens.contains("suv = mix(suv, SCREEN_UV"),
		"the dead-star lens fades the bent picture to the plain one before a bent pixel leaves the screen, never sliding the sample point")
	_check(shared_lens.contains("float on_core = 1.0 - smoothstep(r_sh_w, r_sh_w * 1.3, d_core);"),
		"the dead-star lens finds its black core by the ray's closest pass, not a depth flip at the limb")
	_check(shared_lens.contains("1.0 - smoothstep(disc_r_solid, disc_reach, rho)") and shared_lens.contains("float plain_w"),
		"the dead-star lens finds the disc from its plane and blends pictures, not sample points (no dotted edge or streaks)")
	_check(_uses_shared(SKY.SKY_PREVIEW, ["hs_apply_doppler(c,", "hs_blackbody_color(temp_u)", "hs_photon_ring_profile(b -"])
		and _uses_shared(MAP_SH.BH_DISC, ["hs_blackbody_color(hs_plasma_temperature(u,", "hs_apply_doppler(c,"])
		and _uses_shared(MAP_SH.BH_LENSED, ["hs_photon_ring_profile(th -", "0.011 / rw", "hs_ring_structure("])
		and _uses_shared(shared_disc, ["hs_blackbody_color(hs_plasma_temperature(u,", "hs_apply_doppler(c,"])
		and _uses_shared(shared_disc_soft, ["hs_blackbody_color(hs_plasma_temperature(u,", "hs_apply_doppler(c,"])
		and _uses_shared(shared_haze, ["hs_blackbody_color(u)", "hs_apply_doppler(c,"])
		and _uses_shared(shared_lens, ["hs_plasma_temperature(u,", "hs_apply_doppler(c,",
			"hs_photon_ring_profile(ts -", "0.011 / fw_ts", "hs_ring_structure("]),
		"render bodies call the shared palette, Doppler and ring, and 3D ring energy is bounded at wide zoom")
	_check(_uses_shared(SKY.SKY_PREVIEW, ["hs_disc_los_speed(axial_impact, r_hit)", "hs_disc_frequency_ratio(dop, hs_doppler)",
			"hs_eval_disc_sample(r_hit, r_isco, r_disc_outer, phi_h, dop, graz, disc_t, hs_quality,", "shift * shift * shift"]),
		"geodesic disc crossings drive the palette shift and cubic beaming from signed orbital motion")

	# Verify actual podium build_hollow_sun_backdrop() binds the shared Hollow Sun shaders.
	var penv := Environment.new()
	var w_pod = WORLD.new()
	root.add_child(w_pod)
	w_pod.build_hollow_sun_backdrop(penv, Vector3(0.0, 0.0, -50.0), 1.0)
	var ds_node := w_pod.get_node_or_null("DeadStar")
	var pod_shader_hits := 0
	var pod_ring_hit := false
	if ds_node != null:
		for child in ds_node.find_children("*", "MeshInstance3D", true, false):
			var mi := child as MeshInstance3D
			if mi.material_override is ShaderMaterial:
				var scode := ((mi.material_override as ShaderMaterial).shader as Shader).code
				if _uses_shared(scode, ["hs_blackbody_color(hs_plasma_temperature(u,", "hs_apply_doppler(c,"]):
					pod_shader_hits += 1
				if _uses_shared(scode, ["float ring = hs_photon_ring_profile("]):
					pod_ring_hit = true
	_check(pod_shader_hits >= 3 and pod_ring_hit,
		"world.build_hollow_sun_backdrop() binds shared Hollow Sun library across podium disc, haze, and lens (%d mats)" % pod_shader_hits)
	_check(is_equal_approx(w_pod.well_radius(), 30.0),
		"dead_star builds a 2x shadow and passes its larger radius to the lens")
	w_pod.queue_free()

	# Verify seeded Campaign Map Sector 3 Hollow Sun fixture builds cleanly with shared Hollow Sun shaders.
	var map_root := Node3D.new()
	root.add_child(map_root)
	var menv := Environment.new()
	var mworld = WORLD.new()
	map_root.add_child(mworld)
	mworld.quality = "high"
	mworld.setting = SKY.setting({"rock": "stone", "planet": 4}, "eclipse", "open", false, 303)
	mworld._make_sky(menv, false)
	var msys = MAP_SYS.new()
	msys.rng = RandomNumberGenerator.new()
	msys.rng.seed = 2662
	msys.q = 1.0
	msys.region = "rim"
	msys.set_sector(3)
	msys.approach_sky(menv)
	var hs_map: Dictionary = msys.hollow_sun(map_root, 5.0)
	var map_hs_root: Node3D = hs_map.get("root", null) as Node3D
	var map_shader_hits := 0
	var map_ring_hit := false
	if map_hs_root != null:
		for child in map_hs_root.find_children("*", "MeshInstance3D", true, false):
			var mi := child as MeshInstance3D
			if mi.material_override is ShaderMaterial:
				var scode := ((mi.material_override as ShaderMaterial).shader as Shader).code
				if _uses_shared(scode, ["hs_blackbody_color(hs_plasma_temperature(u,", "hs_apply_doppler(c,"]):
					map_shader_hits += 1
				if _uses_shared(scode, ["float ring = hs_photon_ring_profile("]):
					map_ring_hit = true
	var map_core: SphereMesh = (map_hs_root.get_child(0) as MeshInstance3D).mesh if map_hs_root != null else null
	_check(map_core != null and is_equal_approx(map_core.radius, 5.0 * float(msys.approach["sun_scale"])),
		"campaign map's built shadow keeps its Run 16 radius (the 2x pick is battle only, map icons stay clear)")
	_check(map_hs_root != null and map_shader_hits >= 3 and map_ring_hit,
		"seeded Map Sector 3 hollow_sun() builds cleanly with shared Hollow Sun library (%d mats)" % map_shader_hits)
	map_root.queue_free()

	# Verify real imported Texture2D resources (mip-chain + uncompressed lossless RGBA8 + clean .import sidecars).
	var expected_assets := {
		"res://world/sky/p1_galaxy_2048.png": [Vector2i(2048, 1024), 10],
		"res://world/sky/p1_galaxy_1024.png": [Vector2i(1024, 512), 9],
		"res://world/sky/p1_galaxy_512.png": [Vector2i(512, 256), 8],
		"res://world/sky/hs_disc_detail.png": [Vector2i(1024, 1024), 10],
	}
	for path in expected_assets:
		var exp_size: Vector2i = expected_assets[path][0]
		var min_mips: int = int(expected_assets[path][1])
		var import_path := ProjectSettings.globalize_path(path + ".import")
		var import_txt := FileAccess.get_file_as_string(import_path)
		_check(import_txt.contains("compress/mode=0") and import_txt.contains("mipmaps/generate=true")
			and import_txt.contains("process/fix_alpha_border=false") and import_txt.contains(".ctex")
			and not import_txt.contains("path.bptc"),
			"import sidecar %s is lossless .ctex with mipmaps and no stale path.bptc" % (path.get_file() + ".import"))
		_check(ResourceLoader.exists(path), "imported resource exists: %s" % path.get_file())
		var tex: Texture2D = ResourceLoader.load(path) as Texture2D
		var img: Image = tex.get_image() if tex != null else null
		_check(tex != null and img != null and Vector2i(tex.get_size()) == exp_size
			and img.get_format() == Image.FORMAT_RGBA8 and img.has_mipmaps() and img.get_mipmap_count() >= min_mips,
			"imported %s is lossless RGBA8 %dx%d with mip-chain (mips=%d)" % [
				path.get_file(), exp_size.x, exp_size.y, img.get_mipmap_count() if img != null else -1])
		if img == null: continue
		if path.contains("p1_galaxy"):
			var center := img.get_pixel(exp_size.x / 2, exp_size.y / 2)
			# Issue 3120: the plate ends in its inscribed ellipse. Its outer glow fades in
			# successive bands inside the ellipse and the rectangular export edge is exactly black.
			var border_peak := 0.0
			var dust_peak := 0.0
			var rings := [0.0, 0.0, 0.0]
			var half_size := Vector2(exp_size - Vector2i.ONE) * 0.5
			for i in 72:
				var round_axis := Vector2.from_angle(TAU * float(i) / 72.0)
				var axis := round_axis / maxf(absf(round_axis.x), absf(round_axis.y))
				var border := img.get_pixelv(Vector2i((Vector2.ONE + axis) * half_size))
				border_peak = maxf(border_peak, maxf(maxf(border.r, border.g), maxf(border.b, border.a)))
				for j in rings.size():
					var c := img.get_pixelv(Vector2i((Vector2.ONE + round_axis * [0.45, 0.60, 0.75][j]) * half_size))
					rings[j] += maxf(c.r, maxf(c.g, c.b)) / 72.0
				for r: float in [0.18, 0.32, 0.49, 0.64]:
					dust_peak = maxf(dust_peak, img.get_pixelv(Vector2i((Vector2.ONE + axis * r) * half_size)).a)
			_check(center.r > 0.7 and center.a < 0.12 and dust_peak > 0.6,
				"%s has a bright core and dust-only alpha with dense lanes (R %.2f, core alpha %.2f, dust peak %.2f)"
				% [path.get_file(), center.r, center.a, dust_peak])
			_check(rings[0] > rings[1] * 1.5 and rings[1] > rings[2] * 1.5 and rings[2] > 0.002 and border_peak == 0.0,
				"%s has a graded outer halo and a near-black export boundary (rings %s, peak %.4f)"
				% [path.get_file(), rings, border_peak])
	var dither := ResourceLoader.load("res://world/sky/hs_dither.png") as Texture2D
	_check(dither != null and Vector2i(dither.get_size()) == Vector2i(32, 32),
		"the Sun's imported blue-noise tile matches the viewport sampling scale")


func _pf(mat: ShaderMaterial, pname: String, default_val := 0.0) -> float:
	var v: Variant = mat.get_shader_parameter(pname)
	return default_val if v == null else float(v)


func _check_world_preview() -> void:
	var env := Environment.new()
	env.volumetric_fog_enabled = true
	env.volumetric_fog_sky_affect = 1.0
	var w = WORLD.new()
	root.add_child(w)
	var hw := func(q: int, r: int) -> Vector3: return Vector3(float(q) * 20.0, 0.0, float(r) * 20.0)
	var view := {"round": 1, "map": {}, "terrain": {"0,0": "neb"}, "units": [{"q": 0, "r": 0}]}

	# 1. Production world build, with no capture overrides, enables RGBA16F HDR sky bake by default (R556, #3539/#1502).
	var had_sf := OS.has_environment("VS_STAR_FLOOR")
	var old_sf := OS.get_environment("VS_STAR_FLOOR")
	var had_hdr := OS.has_environment("VS_SKY_HDR_BAKE")
	var old_hdr := OS.get_environment("VS_SKY_HDR_BAKE")
	OS.unset_environment("VS_STAR_FLOOR")
	OS.unset_environment("VS_SKY_HDR_BAKE")
	await w.build(view, {"biome": {"rock": "stone", "planet": 4}, "fac": "sunward", "seed": 2662,
		"hex_world": hw, "environment": env, "quality": "max"})
	var mat: ShaderMaterial = w._sky_mat
	_check(mat != null, "world.build created sky material")
	_check(w.has_player_sky() and w._sky_preview_cfg.is_empty()
		and int(mat.get_shader_parameter("hs_stage")) == 1
		and is_equal_approx(_pf(mat, "hs_ang"), HS.sky_half_width(1))
		and is_equal_approx(_pf(mat, "star_style"), 1.0)
		and is_zero_approx(_pf(mat, "cubemap_probe_encode"))
		and is_zero_approx(_pf(mat, "star_floor", 0.15))
		and is_zero_approx(env.volumetric_fog_sky_affect)
		and w._sky_hdr_enabled(),
		"ordinary world draws the 2x HS1 and P1 with ST-B and defaults to RGBA16F HDR sky bake")
	OS.set_environment("VS_SKY_HDR_BAKE", "0")
	_check(not w._sky_hdr_enabled(), "VS_SKY_HDR_BAKE=0 forces RGBA8 control arm cleanly")
	OS.unset_environment("VS_SKY_HDR_BAKE")
	_check(not bool(mat.get_shader_parameter("hs_fine_march")) and _pf(mat, "hs_lensing") == 1.0,
		"ordinary world enables background lensing and never selects the diagnostic march")
	_check(WORLD.sky_stage(3.0) == 3 and WORLD.sky_stage("2") == 1 and WORLD.sky_stage(2.75) == 1,
		"presentation accepts saved integral stages and ignores malformed input")
	var player_speed := _pf(mat, "hs_spin_speed")
	w.set_sky_accessibility(true, true, 10.0)
	_check(is_zero_approx(_pf(mat, "hs_spin_speed")) and is_equal_approx(_pf(mat, "hs_spin_offset"), 10.0 * player_speed)
		and _pf(mat, "hs_ring_peak") < float(HS.stage_spec(1)["ring_peak"]),
		"player setting changes freeze the current disc phase and soften the ring")
	w.set_sky_accessibility(false, false, 20.0)
	_check(is_equal_approx(_pf(mat, "hs_spin_speed"), player_speed)
		and is_equal_approx(_pf(mat, "hs_spin_offset") + 20.0 * player_speed, 10.0 * player_speed),
		"resuming player motion continues from the frozen disc phase")

	# 2. Forced look-dev preview stages 1, 2 and 3 + P1 + ST-B (and enables RGBA16F sky bake in preview).
	var prev_ang := 0.0
	var prev_gain := 0.0
	var prev_rout := 0.0
	var prev_dop := 0.0
	var prev_ring := 0.0
	var bake_keys := {}
	var base_seed: Variant = mat.get_shader_parameter("seed")
	for stage in [1, 2, 3]:
		var lm: Dictionary = w.apply_sky_preview({"stage": stage, "companion": "P1", "star_style": "STB",
			"galaxy_res": 2048, "gas_detail": true, "quality": "max", "viewport_height": 2160.0})
		_check(w._sky_hdr_enabled(), "stage %d look-dev preview opts into RGBA16F sky bake" % stage)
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
		_check(mat.get_shader_parameter("nebula_bank_dir") == lm["bank_dir"]
			and mat.get_shader_parameter("gal_dir") == lm["gal_dir"]
			and rad_to_deg(_pf(mat, "gal_half_w")) >= SKY.GALAXY_WIDTH_MIN_DEG * 0.5 - 0.00001
			and rad_to_deg(_pf(mat, "gal_half_w")) <= SKY.GALAXY_WIDTH_MAX_DEG * 0.5 + 0.00001
			and is_equal_approx(_pf(mat, "gal_gain"), 1.38),
			"stage %d binds the seeded bank and doubled P1 width" % stage)
		var bs: Dictionary = SKY.bake_view(w.setting)
		bake_keys[BAKE.cache_key("sky|%d|%s|4096" % [int(w.setting["seed"]), w.setting["region"]], SKY.bake_code(),
			{"seed": float(int(bs["seed"]) % 997) * 0.37, "c1": bs["c1"], "c2": bs["c2"], "c3": bs["c3"],
			"neb": float(bs["neb"]), "cover": float(bs["cover"]), "dust": float(bs["dust"]), "band": float(bs["band"]),
			"band_n": bs["band_n"], "feature": bs["feature"], "steps": 48,
			"lamp": PackedVector4Array(SKY.lamps(bs)), "gal": PackedVector4Array(SKY.galaxies(bs))}, Vector2i(4096, 2048))] = true
	_check(bake_keys.size() == 1, "sector sky bake key is identical across all stages (zero per-stage rebakes)")
	_check(env.volumetric_fog_enabled and is_zero_approx(env.volumetric_fog_sky_affect),
		"preview preserves local battle fog without putting it over the ink-black sky shadow")

	# 3. Static & material-dirty invariants for sky radiance cubemap (live GPU reflection verified by stop_sky_shots.gd mirror probe).
	_check(not SKY.SKY_PREVIEW.contains("TIME"), "SKY shader never references built-in TIME (avoids automatic per-frame cubemap invalidation)")
	_check(SKY.SKY_PREVIEW.contains("float disc_t = AT_CUBEMAP_PASS ? 0.0 : (hs_spin_offset + scene_t * hs_spin_speed);"),
		"SKY excludes animated scene_t shear from AT_CUBEMAP_PASS")
	_check(SKY.SKY_PREVIEW.contains("if (AT_CUBEMAP_PASS || hs_quality <= 0)") and SKY.SKY_PREVIEW.contains("hs_eval_analytic(")
		and SKY.SKY_PREVIEW.contains("AT_CUBEMAP_PASS ? textureLod(gal_tex, guv, 2.0)"),
		"SKY renders analytic Hollow Sun and mip-lod P1 galaxy inside AT_CUBEMAP_PASS")
	_check(env.sky != null and env.sky.process_mode == Sky.PROCESS_MODE_INCREMENTAL,
		"World sky uses Sky.PROCESS_MODE_INCREMENTAL")
	var spin_before := float(mat.get_shader_parameter("hs_spin_offset"))
	var hs_en_before := float(mat.get_shader_parameter("hs_enabled"))
	w.step(0.25)
	_check(is_equal_approx(float(mat.get_shader_parameter("hs_spin_offset")), spin_before)
		and is_equal_approx(float(mat.get_shader_parameter("hs_enabled")), hs_en_before),
		"world.step(dt) leaves sky material uniforms untouched (no material dirtying during play)")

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
	if had_hdr: OS.set_environment("VS_SKY_HDR_BAKE", old_hdr)
	else: OS.unset_environment("VS_SKY_HDR_BAKE")

	_check(mat.shader.code == SKY.SKY_PREVIEW and mat.get_shader_parameter("seed") == base_seed
		and is_equal_approx(_pf(mat, "cubemap_probe_encode"), 0.0),
		"applying look-dev switches only this material and retains its original seed")
	w.apply_sky_preview({"stage": 0, "legacy_sun": false, "star_style": "STB"})
	_check(is_equal_approx(_pf(mat, "sun_k", 1.0), 0.0), "stage 0 can explicitly turn the legacy sun off")
	var anchor := Vector3(0.2, -0.1, 1.0).normalized()
	var pinned: Dictionary = w.apply_sky_preview({"stage": 3, "companion": "P1",
		"hs_dir_world": anchor, "gal_dir_world": anchor})
	var preview_turn: Basis = mat.get_shader_parameter("turn")
	var bound_sun: Vector3 = mat.get_shader_parameter("hs_dir")
	var bound_gal: Vector3 = mat.get_shader_parameter("gal_dir")
	_check(pinned["hs_world"].is_equal_approx(anchor) and preview_turn * pinned["hs_world"] == bound_sun
		and (preview_turn * pinned["gal_world"]).is_equal_approx(bound_gal)
		and bound_sun.angle_to(bound_gal) >= SKY.MIN_HERO_SEPARATION,
		"real preview uniforms keep the requested Sun, but reject an overlapping P1 override")

	w.queue_free()
	await process_frame
	WORLD.clear_static()
	BAKE.clear_static()


func _projected_halos_clear(cam: Camera3D, sun: Vector3, gal: Vector3, hs_radius: float, gal_radius: float) -> bool:
	var separation := sun.angle_to(gal)
	if SKY.hero_separation(sun, gal) < SKY.MIN_HERO_SEPARATION or separation <= hs_radius + gal_radius:
		return false
	# Centring on either hero must put the other's entire footprint behind the lens.
	for pair in [[sun, hs_radius, gal, gal_radius], [gal, gal_radius, sun, hs_radius]]:
		var center: Vector3 = pair[0]
		var other: Vector3 = pair[2]
		cam.look_at_from_position(Vector3.ZERO, center, Vector3.UP if absf(center.y) < 0.92 else Vector3.RIGHT)
		var frame := SHOTS._hero_footprint(cam, center, rad_to_deg(pair[1]))
		if not frame.has_area() or not frame.has_point(cam.unproject_position(center * 1000.0)):
			return false
		var rim := other.slerp(center, float(pair[3]) / separation).normalized()
		if not cam.is_position_behind(rim * 1000.0) and frame.has_point(cam.unproject_position(rim * 1000.0)):
			return false
	return true


func _check_seeded_dome() -> void:
	var smallest := INF
	var distinct := {}
	var stable := true
	var yaw_matches := true
	var within_bands := true
	var projected_clear := true
	var embedded := true
	var previous := Vector3.ZERO
	var diagonal := SKY.BATTLE_VIEW_DIAGONAL
	var shadow_sizes := [SKY.GALAXY_HERO_RADIUS_DEG, SKY.NEBULA_HERO_RADIUS_DEG]
	var camera := Camera3D.new()
	camera.fov = 45.0
	root.add_child(camera)
	var hs_radius := HS.sky_support_radius(3, HS.MAX_SIZE_SCALE)
	for sd in range(2500, 2800):
		var setting := SKY.setting({"rock": "stone", "planet": sd % 8}, "eclipse", "storm", false, sd)
		var turn := Basis(Vector3.UP, setting["yaw"])
		var planet := turn * SKY._dir_from_az_el(-27.0 if sd % 2 == 0 else 27.0, -11.0)
		var p := SKY.place_landmarks(sd, setting, setting["yaw"], planet, 0.18)
		stable = stable and p == SKY.place_landmarks(sd, setting, setting["yaw"], planet, 0.18)
		var dirs: Array[Vector3] = [p["hs_world"], p["gal_world"], p["bank_world"]]
		var shader_sun := (turn * (p["hs_dir"] as Vector3)).normalized()
		var shader_gal := (turn * (p["gal_dir"] as Vector3)).normalized()
		var gal_radius := maxf(float(p["gal_support"]), deg_to_rad(SKY.GALAXY_VEIL_RADIUS_DEG))
		projected_clear = _projected_halos_clear(camera, shader_sun, shader_gal, hs_radius, gal_radius) and projected_clear
		for i in [1, 2]:
			var sep := SKY.hero_separation(dirs[0], dirs[i])
			smallest = minf(sep, smallest)
			within_bands = within_bands and sep > diagonal + asin(HS.sky_disc_extent(3, p["hs_size_scale"]).x) + deg_to_rad(shadow_sizes[i - 1])
		var bank_offset := dirs[1].angle_to(dirs[2])
		embedded = embedded and bank_offset > deg_to_rad(5.0) and bank_offset < deg_to_rad(SKY.NEBULA_HERO_RADIUS_DEG)
		embedded = embedded and float(p["gal_support"]) <= deg_to_rad(SKY.GALAXY_HERO_RADIUS_DEG)
		for hero in ["hs", "gal", "bank"]:
			yaw_matches = yaw_matches and (turn * p[hero + "_dir"]).is_equal_approx(p[hero + "_world"])
		within_bands = within_bands and dirs[0] != previous
		previous = dirs[0]
		distinct[roundi(rad_to_deg(atan2(previous.x, -previous.z)) / 5.0)] = true
	_check(stable and yaw_matches, "300 battle seeds replay exactly in world and shader space")
	_check(within_bands and smallest > deg_to_rad(SKY.SPREAD_SEPARATION_DEG) and distinct.size() > 12,
		"300 seeded domes vary and keep the Sun out of the P1 and bank frames (closest centres %.1f deg)" % rad_to_deg(smallest))
	_check(embedded, "300 seeded P1 plates sit at the bank's edge and fit the full HUD guard radius")
	_check(projected_clear, "300 seeded Sun and P1 pairs clear the 90-degree minimum and both projected halos")
	var sun := Vector3.FORWARD
	_check(not _projected_halos_clear(camera, sun, SKY._dir_from_az_el(89.9, 0.0), hs_radius, deg_to_rad(5.0))
		and not _projected_halos_clear(camera, sun, sun, hs_radius, deg_to_rad(5.0)),
		"projection gate rejects a sub-90-degree pair and a shared halo")
	camera.queue_free()


func _layout_board(view: Dictionary) -> Node3D:
	var board := BOARD.new()
	board.cells = view["hexes"]
	var board_bounds := AABB(board.hex_world(board.cells[0].q, board.cells[0].r), Vector3.ZERO)
	for cell in board.cells:
		board_bounds = board_bounds.expand(board.hex_world(cell.q, cell.r))
	board.ox = -board_bounds.get_center().x
	board.oz = -board_bounds.get_center().z
	return board


func _check_capture_seed_poses(api, fixture: LayoutBattle) -> void:
	# The capture scores all candidates, reapplies its winner, then waits before taking the receipt.
	# The 300-seed sweep returns the first clear candidate and cannot exercise that reapply.
	var seeds: Array = SHOTS.SPREAD_SEEDS.duplicate()
	for pick: Array in SHOTS.SEEDED_SIZE_SHOTS:
		if pick[0] not in seeds:
			seeds.append(pick[0])
	for seed: int in seeds:
		api.new_battle_scenario(SHOTS._preview_scenario(seed, "eclipse",
			["d_harvester", "d_jackal", "d_scythe"], "storm"), seed)
		var view: Dictionary = api.view()
		fixture.board = _layout_board(view)
		var outline := SHOTS._board_outline(fixture.board)
		var home: Dictionary = fixture.board.home_view(view["units"])
		fixture.cam.bounds = fixture.board.bounds()
		fixture.cam.home = home["target"]
		fixture.cam.home_r = home["r"]
		var focus := Vector3.ZERO
		var close_focus := Vector3.ZERO
		var found_flagship := false
		for unit: Dictionary in view["units"]:
			var p: Vector3 = fixture.board.hex_world(unit["q"], unit["r"])
			focus += p
			if not found_flagship and unit["side"] == "player":
				close_focus = p
				found_flagship = true
		focus /= maxf(1.0, float(view["units"].size()))
		var biome := {"rock": "stone", "planet": 4}
		var setting := SKY.setting(biome, "eclipse", "storm", false, 0)
		var yaw: float = SKY.setting(biome, "eclipse", "storm", false, seed)["yaw"]
		var planet := WORLD._planet_framing(setting, Basis(Vector3.UP, yaw), RandomNumberGenerator.new())
		var planet_dir: Vector3 = planet["dir"]
		var planet_ang: float = planet["angle"]
		fixture.world = {"_planet_pos": planet_dir * WORLD.DIST, "_planet_R": WORLD.DIST * sin(planet_ang)}
		var dome := SKY.place_landmarks(seed, setting, yaw, planet_dir, planet_ang)
		var sun: Vector3 = dome["hs_world"]
		for hero in [["Hollow Sun", "hs_world", HS.sky_disc_extent(3, dome["hs_size_scale"]), 170.0],
				["Hollow Sun", "hs_world", HS.sky_disc_extent(3, dome["hs_size_scale"]), 26.0],
				["P1", "gal_world", SKY.GALAXY_HERO_RADIUS_DEG, 170.0],
				["P1", "gal_world", SKY.GALAXY_HERO_RADIUS_DEG, 26.0],
				["gas bank", "bank_world", SKY.NEBULA_HERO_RADIUS_DEG, 170.0]]:
			var dir: Vector3 = dome[hero[1]]
			var hero_radius: Variant = hero[2]
			var radius: float = hero[3]
			var footprint := SHOTS._aim_preview_hero(fixture, radius, close_focus if radius == 26.0 and found_flagship else focus,
				dir, hero_radius, false, outline)
			var chosen: Dictionary = fixture.cam.applied_pose()
			for i in 18:
				await process_frame
			var pose: Dictionary = fixture.cam.applied_pose()
			var current := SHOTS._hero_footprint(fixture.cam, dir, hero_radius)
			var receipt := SHOTS._pose_receipt(pose)
			_check(footprint.has_area() and pose == chosen and SHOTS._player_pose(fixture.cam, pose)
				and receipt["zoom"] == radius and SHOTS._battle_hud_clear(fixture, current)
				and (hero[0] == "gas bank" or SHOTS._board_clear(fixture.cam, current, outline)),
				"capture seed %d Cam %d has a legal, HUD-clear %s pose after settling: %s" % [seed, int(radius), hero[0], receipt])
		for pick: Array in SHOTS.SEEDED_SIZE_SHOTS:
			if seed != pick[0]:
				continue
			var radius: float = pick[1]
			var size_extent := HS.sky_disc_extent(2, dome["hs_size_scale"])
			var size_frame := SHOTS._aim_preview_hero(fixture, radius, fixture.cam.home,
				sun, size_extent, false, outline)
			_check(SHOTS._battle_hud_clear(fixture, size_frame)
				and SHOTS._board_clear(fixture.cam, size_frame, outline)
				and SHOTS._player_pose(fixture.cam, fixture.cam.applied_pose()),
				"seed %d, %.2fx HS2, fits at Cam %d" % [seed, dome["hs_size_scale"], int(radius)])
		if seed == SHOTS.SPREAD_SEEDS[0]:
			# With no moving ship plates the seed walk can pick a lower pitch than the live shot.
			# Raise the same ray just enough that only the max-pitch candidate fits the viewport.
			var bearing := rad_to_deg(atan2(sun.x, -sun.z))
			var rim_sun := SKY._dir_from_az_el(bearing, -0.85)
			var frame := SHOTS._aim_preview_hero(fixture, 26.0, close_focus, rim_sun, HS.RUN16_MAX_SUPPORT_DEG, false, outline)
			var boundary: Dictionary = fixture.cam.applied_pose()
			_check(frame.has_area() and boundary["b"] == CAMERA_RIG.MAX_ORBIT_PITCH
				and SHOTS._player_pose(fixture.cam, boundary),
				"scored Cam 26 pose at the pitch limit stays legal when reapplied (%.17f)" % boundary["b"])
		fixture.board.free()


func _check_seeded_hud() -> void:
	# Real rescaled HUD and real scenario hexes, without loading meshes or using a GPU.
	var api := SHOTS.API.new()
	var load_error := api.load_rules()
	_check(load_error.is_empty(), "layout fixture loads the real battle rules")
	if not load_error.is_empty():
		return
	# Keep the clearance sweep on a fixed board as the campaign rotates arenas.
	var field := SHOTS._preview_scenario(2662, "eclipse",
		["d_harvester", "d_jackal", "d_scythe"], "storm")
	field.arena = "round"
	api.new_battle_scenario(field, 2662)
	var fixture := LayoutBattle.new()
	fixture.board = _layout_board(api.view())
	var outline := SHOTS._board_outline(fixture.board)
	var pan_bounds: Vector2 = fixture.board.bounds()
	var home_view: Dictionary = fixture.board.home_view(api.view()["units"])
	fixture.board.free()
	var tested := 0
	var first_failure := ""
	for size in [Vector2i(1920, 1080), Vector2i(2560, 1440)]:
		var vp := SubViewport.new()
		vp.size = size
		root.add_child(vp)
		fixture.cam = CAMERA_RIG.new()
		fixture.cam.input_enabled = false
		fixture.cam.bounds = pan_bounds
		fixture.cam.home = home_view["target"]
		fixture.cam.home_r = home_view["r"]
		vp.add_child(fixture.cam)
		fixture.hud = HUD.new()
		vp.add_child(fixture.hud)
		fixture.hud.set_top(1, "Planning", "Rout", "End turn", true, false, false)
		fixture.hud.set_legend("Storm", "", [["Ion storm", "#84b9e9"], ["Nebula", "#a084b9"], ["Asteroids", "#b8a98d"]])
		fixture.hud.toggle_log()
		await process_frame
		await process_frame
		var safe: Dictionary = fixture.hud.battle_frame(true)
		var panels: Array = fixture.hud.hud_blockers()
		_check(vp.get_visible_rect().size == Vector2(size) and panels.has(fixture.hud.legend.get_global_rect())
			and panels.has(fixture.hud.log_panel.get_global_rect())
			and (safe["area"] as Rect2).end.y <= fixture.hud.ledger.sheet_r.position.y,
			"%dp uses real terrain key, open log, and orders/button shelf rects" % size.y)
		for sd in range(2500, 2800):
			var setting := SKY.setting({"rock": "stone", "planet": 4}, "eclipse", "storm", false, sd)
			var planet := Basis(Vector3.UP, setting["yaw"]) * SKY._dir_from_az_el(-27.0 if sd % 2 == 0 else 27.0, -11.0)
			fixture.world = {"_planet_pos": planet * WORLD.DIST, "_planet_R": WORLD.DIST * sin(0.14)}
			var dome := SKY.place_landmarks(sd, setting, setting["yaw"], planet, 0.14)
			for radius: float in [170.0, 26.0]:
				var focus := Vector3(0.0, 3.0, 34.0) if radius == 26.0 else Vector3(0.0, 3.0, 0.0)
				for hero in [["hs_world", HS.sky_disc_extent(3, dome["hs_size_scale"])], ["gal_world", SKY.GALAXY_HERO_RADIUS_DEG]]:
					var ray: Vector3 = dome[hero[0]]
					var frame := SHOTS._aim_preview_hero(fixture, radius, focus, ray, hero[1], true, outline)
					var pose: Dictionary = fixture.cam.applied_pose()
					var clear: bool = (SHOTS._hud_clear(frame, safe) and SHOTS._board_clear(fixture.cam, frame, outline)
						and SHOTS._player_pose(fixture.cam, pose) and pose["r"] == radius)
					if clear:
						tested += 1
					elif first_failure.is_empty():
						first_failure = " first failure at %dp, seed %d, cam %d, %s" % [size.y, sd, int(radius), hero[0]]
		if size.y == 1080:
			fixture.hud.toggle_log()
			await process_frame
			await _check_capture_seed_poses(api, fixture)
		vp.free()
	_check(tested == 2400,
		"Visible Sun silhouette and P1 clear the HUD and board at both radii (%d/2400 player-reachable poses)%s" % [tested, first_failure])


func _check_lens_profile() -> void:
	# Evaluate the return expression from the shader itself, not a separate approximation.
	var expression := Expression.new()
	var declaration := "float hs_lens_scale(float cone_r, float shadow_r) {\n\treturn "
	var body := HS.SKY_HOLLOW_SUN.get_slice(declaration, 1).get_slice(";", 0)
	var parsed := expression.parse(body, ["cone_r", "shadow_r"]) == OK
	_check(parsed, "point-lens scale is sampled from the actual sky shader")
	if not parsed:
		return
	var inside: float = expression.execute([0.13, 1.0])
	var critical: float = expression.execute([0.17, sqrt(1.81)])
	var outside: float = expression.execute([0.23, 1.8])
	var wings: float = expression.execute([0.48, 4.0])
	var edge: float = expression.execute([0.96, 7.0])
	var near_edge: float = expression.execute([0.959, 7.0])
	_check(inside < -0.5 and absf(critical) < 1e-5 and outside > 0.3 and outside < 0.6 and wings > outside and wings < 0.86,
		"background rays invert just outside the shadow and stretch tangentially through an Einstein ring")
	_check(is_equal_approx(edge, 1.0) and absf(near_edge - edge) < 0.00001,
		"background lens rejoins the unbent sky smoothly before the glow boundary")


func _check_disc_beaming() -> void:
	var velocity := Expression.new()
	var ratio := Expression.new()
	var velocity_body := HS.SKY_HOLLOW_SUN.get_slice("float hs_disc_los_speed(float axial_impact, float r) {\n\treturn ", 1).get_slice(";", 0)
	var ratio_body := HS.SKY_HOLLOW_SUN.get_slice("float hs_disc_frequency_ratio(float los_speed, float strength) {\n\treturn ", 1).get_slice(";", 0)
	var parsed := velocity.parse(velocity_body, ["axial_impact", "r"]) == OK and ratio.parse(ratio_body, ["los_speed", "strength"]) == OK
	_check(parsed, "disc beaming is sampled from the actual sky shader")
	if not parsed:
		return
	var near_speed: float = velocity.execute([3.0, 4.0])
	var far_speed: float = velocity.execute([3.0, 8.0])
	var strength := float(HS.stage_spec(3)["doppler"])
	var blue: float = ratio.execute([near_speed, strength])
	var red: float = ratio.execute([-near_speed, strength])
	var neutral: float = ratio.execute([0.0, strength])
	var slow_blue: float = ratio.execute([far_speed, strength])
	var max_blue: float = ratio.execute([1.0, 1.0])
	_check(is_equal_approx(neutral, 1.0) and red < 1.0 and 1.0 < slow_blue and slow_blue < blue
		and pow(blue / red, 3.0) >= 2.5 and pow(max_blue, 3.0) > 3.0 and pow(max_blue, 3.0) < 3.3,
		"HS3 approaching gas beams over 2.5x the receding intensity at matched radii, with room for a hot core")


# Headless Godot cannot read sky pixels. Run the scalar/vector math from the actual shader field on the CPU,
# using the same value noise kernel. Keep the cone falloff out of the measurement so it cannot hide a grid.
func _veil_sampler(body: String) -> Callable:
	var translated := body.replace("\tmat3 ", "\tvar ").replace("\tfloat ", "\tvar ")
	translated = translated.replace("mat3(", "Basis(").replace("vec3(", "Vector3(")
	translated = translated.replace("gas_vn3(", "noise.call(").replace(";", "")
	var script := GDScript.new()
	script.source_code = "extends RefCounted\nfunc sample(p: Vector3, noise: Callable) -> Vector3:\n" + translated + "\n"
	if body.is_empty() or script.reload() != OK:
		return Callable()
	var evaluator: RefCounted = script.new()
	return func(p: Vector3) -> Vector3: return evaluator.sample(p, _veil_value_noise)


func _veil_hash(p: Vector3) -> float:
	p = (p * 0.1031).posmod(1.0)
	p += Vector3.ONE * p.dot(Vector3(p.z, p.y, p.x) + Vector3.ONE * 31.32)
	return fposmod((p.x + p.y) * p.z, 1.0)


func _veil_value_noise(p: Vector3) -> float:
	var i := p.floor()
	var f := p - i
	f = f * f * (Vector3.ONE * 3.0 - f * 2.0)
	return lerpf(
		lerpf(lerpf(_veil_hash(i), _veil_hash(i + Vector3(1, 0, 0)), f.x),
			lerpf(_veil_hash(i + Vector3(0, 1, 0)), _veil_hash(i + Vector3(1, 1, 0)), f.x), f.y),
		lerpf(lerpf(_veil_hash(i + Vector3(0, 0, 1)), _veil_hash(i + Vector3(1, 0, 1)), f.x),
			lerpf(_veil_hash(i + Vector3(0, 1, 1)), _veil_hash(i + Vector3(1, 1, 1)), f.x), f.y), f.z)


func _veil_periodicity(sample: Callable, points: PackedVector3Array, axis: Vector3) -> float:
	# Total gradient energy can be similar in all directions even for a cube lattice. Instead, measure how
	# much it pulses in phase with the lattice as you cross planes. Check current and original octave scales.
	const BINS := 8
	const BANDS := [1.0, 2.07, 2.37, 4.23, 5.31, 8.81]
	var energy := PackedVector3Array()
	var counts := PackedInt32Array()
	energy.resize(BINS * BANDS.size())
	counts.resize(energy.size())
	var lag := axis * 0.035
	for p in points:
		var delta: Vector3 = sample.call(p + lag) - sample.call(p - lag)
		var power := delta * delta
		var coord := p.dot(axis)
		for octave in BANDS.size():
			var k := octave * BINS + int(fposmod(coord * BANDS[octave], 1.0) * BINS)
			energy[k] += power
			counts[k] += 1
	var worst := 0.0
	for octave in BANDS.size():
		var total := Vector3.ZERO
		var cos_sum := Vector3.ZERO
		var sin_sum := Vector3.ZERO
		for phase in BINS:
			var k := octave * BINS + phase
			if counts[k] == 0:
				return INF
			var band := energy[k] / float(counts[k])
			var a := TAU * (float(phase) + 0.5) / BINS
			total += band
			cos_sum += band * cos(a)
			sin_sum += band * sin(a)
		for channel in 3:
			if not is_finite(total[channel]) or total[channel] < 1e-6:
				return INF
			worst = maxf(worst, Vector2(cos_sum[channel], sin_sum[channel]).length() / total[channel])
	return worst


func _veil_scores(sample: Callable, points: PackedVector3Array) -> Vector2:
	var tilted := Basis(Vector3(2.0, -3.0, 4.0).normalized(), 0.93)
	var scores := Vector2.ZERO
	for axis in [Vector3.RIGHT, Vector3.UP, Vector3.BACK]:
		scores.x = maxf(scores.x, _veil_periodicity(sample, points, axis))
		scores.y = maxf(scores.y, _veil_periodicity(sample, points, tilted * axis))
	return scores


func _veil_is_smooth(scores: Vector2) -> bool:
	return scores.is_finite() and scores.x < 0.12 and scores.x < scores.y + 0.065


func _check_veil_periodicity() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 2662
	var points := PackedVector3Array()
	for i in 2400:
		points.append(Vector3(346.06, 1.25, -4.75)
			+ 12.0 * Vector3(rng.randf(), rng.randf(), rng.randf()))
	const HEADER := "vec3 preview_veil_field(vec3 p) {\n"
	var code := SKY.SKY_PREVIEW
	var start := code.find(HEADER)
	var end := code.find("\n}", start + HEADER.length())
	var sampler := _veil_sampler(code.substr(start + HEADER.length(), end - start - HEADER.length())) \
		if start >= 0 and end > start + HEADER.length() else Callable()
	_check(sampler.is_valid(), "periodicity probe samples the live preview_veil_field shader")
	if sampler.is_valid():
		var scores := _veil_scores(sampler, points)
		_check(_veil_is_smooth(scores), "veil gradient energy has no strong cube periodicity (axis %.3f, rotated %.3f)" % [scores.x, scores.y])
	var old := _veil_sampler("""
	float fold = gas_vn3(p);
	float lace = gas_vn3(p * 2.37 + vec3(3.5, -2.1, 7.1) + fold * vec3(1.1, -0.8, 0.9));
	float fine = gas_vn3(p * 5.31 + vec3(6.2, 1.1, -4.6) + lace * vec3(-0.8, 1.1, 0.7));
	float gas_folds = smoothstep(0.29, 0.78, fold * 0.74 + lace * 0.26);
	float blue = gas_folds * (0.25 + 0.75 * (1.0 - abs(lace * 2.0 - 1.0)));
	float rose = smoothstep(0.31, 0.77, lace) * smoothstep(0.36, 0.74, 1.0 - fold);
	float dust = smoothstep(0.43, 0.76, lace * 0.44 + fine * 0.36 + (1.0 - fold) * 0.20);
	return vec3(blue, rose, dust);""".trim_prefix("\n"))
	var before := _veil_scores(old, points) if old.is_valid() else Vector2.INF
	_check(before.is_finite() and not _veil_is_smooth(before) and before.x > before.y,
		"run 9 veil trips the lattice gate (axis %.3f, rotated %.3f)" % [before.x, before.y])


func _check_sun_sizes() -> void:
	var doubled := true
	for stage in [1, 2, 3]:
		doubled = doubled and is_equal_approx(HS.sky_half_width(stage), 2.0 * HS.sky_half_width(stage, 1.0))
		doubled = doubled and is_equal_approx(HS.sky_support_radius(stage), 2.0 * HS.sky_support_radius(stage, 1.0))
	_check(doubled, "default Sun and lens are twice the Run 16 angular sizes in every stage")
	var scales: Array[float] = []
	var extra_large := 0
	var at_default := 0
	for sd in range(2500, 2800):
		var scale := SKY.sun_size_scale(sd)
		scales.append(scale)
		if scale == 2.0:
			at_default += 1
		if scale > 2.8:
			extra_large += 1
	var size_picks: Array[float] = []
	for pick: Array in SHOTS.SEEDED_SIZE_SHOTS:
		size_picks.append(SKY.sun_size_scale(pick[0]))
	_check(scales.min() == 2.0 and scales.max() == 3.0 and at_default > 150 and extra_large < 45
		and size_picks[0] == 2.0 and size_picks[1] > 2.3 and size_picks[1] < 2.7 and size_picks[2] == 3.0,
		"300 seeded Suns stay in 2x to 3x, rare at the top (%d above 2.8x), with real baseline/mid/max capture seeds" % extra_large)


func _check_run16_sky_gate() -> void:
	# Headless cannot read a viewport. Exercise the exact capture crop/pixel gate
	# with both pass and fail images, then the PC capture measures real sky pixels.
	var sparse := Image.create(520, 420, false, Image.FORMAT_RGB8)
	sparse.fill(Color.BLACK)
	for i in 7:
		sparse.set_pixel(20 + 30 * i, 100, Color.WHITE)
	var band := Image.create(520, 420, false, Image.FORMAT_RGB8)
	band.fill(Color(0.10, 0.10, 0.10))
	var before := SHOTS._sky_crop_metrics(sparse)
	var bright := SHOTS._sky_crop_metrics(band)
	sparse.set_pixel(20, 100, Color.BLACK)
	band.fill(Color(0.08, 0.08, 0.08))
	_check(before["pinpoints"] == 7 and SHOTS._meets_run16_sky(before, bright)
		and not SHOTS._meets_run16_sky(SHOTS._sky_crop_metrics(sparse), bright)
		and not SHOTS._meets_run16_sky(before, SHOTS._sky_crop_metrics(band))
		and not SHOTS._meets_run16_sky(SHOTS._sky_crop_metrics(Image.create(520, 469, false, Image.FORMAT_RGB8)), bright),
		"fixed empty-sky crop requires at least Run 16's 7 stars, rejects stamped frames and rejects low band brightness")


func _check_capture_negatives() -> void:
	var im := Image.create(32, 16, false, Image.FORMAT_RGB8)
	im.fill(Color(0.09, 0.09, 0.09))
	im.set_pixel(5, 5, Color.WHITE)
	im.set_pixel(12, 7, Color.WHITE)
	im.set_pixel(13, 7, Color.WHITE)
	im.set_pixel(20, 10, Color(0.10, 0.10, 0.10))
	_check(SHOTS._count_star_pinpoints(im) == 1, "count isolated star, reject flat and tied or low-prominence pixels")
	_check(SHOTS._shear_passed(60, 24, 0, true) and not SHOTS._shear_passed(60, 24, 1, true)
		and not SHOTS._shear_passed(60, 0, 0, true), "a late refresh and missing held frames both fail")

	# Godot logs the deliberate error to stderr. Isolate it from CI's unexpected-error scan.
	var child: Array = []
	var args := PackedStringArray(["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--script", "res://world/test/sky_r512_check.gd", "--", "--invalid-shader-control"])
	var rc := OS.execute(OS.get_executable_path(), args, child, true)
	_check(rc == 1 and not child.is_empty() and String(child[0]).contains("SKY_BAD_SHADER_REJECTED"),
		"deliberately broken shader is rejected by _compiles()")


func _star_cell_hash(cell: Vector3, seed: float) -> Vector3:
	# Match sh33() and the shader's jittered centres.
	var p := ((cell + Vector3.ONE * seed) * Vector3(0.1031, 0.103, 0.0973)).posmod(1.0)
	p += Vector3.ONE * p.dot(Vector3(p.y, p.x, p.z) + Vector3.ONE * 33.33)
	return ((Vector3(p.x, p.x, p.y) + Vector3(p.y, p.x, p.x)) * Vector3(p.z, p.y, p.x)).posmod(1.0)


func _count_star_layer(scale: int, threshold: float, density: float, seed: float) -> int:
	# Count candidate centres in a 45-degree 16:9 frustum aimed along the band.
	# The eight-cell lookup reaches one grid unit per axis from a cell centre.
	# Omit the last 0.05 where neighbourhood smoothstep has almost faded it out.
	const CELL_REACH := 0.95
	var shell_margin := sqrt(3.0) * CELL_REACH
	var half_height := tan(deg_to_rad(22.5))
	var half_width := half_height * 16.0 / 9.0
	var max_x := ceili(scale * sin(atan(half_width))) + 1
	var max_y := ceili(scale * sin(atan(half_height))) + 1
	var total := 0
	for y in range(-max_y, max_y):
		for x in range(-max_x, max_x):
			var xy2 := Vector2(x + 0.5, y + 0.5).length_squared()
			var z_min := floori(-sqrt(maxf(0.0, pow(scale + shell_margin, 2) - xy2)) - 0.5)
			var z_max := ceili(-sqrt(maxf(0.0, pow(scale - shell_margin, 2) - xy2)) - 0.5)
			for z in range(z_min, z_max + 1):
				var cell := Vector3(x, y, z)
				var h := _star_cell_hash(cell, seed)
				if h.x < threshold - density * 0.6:
					continue
				var centre := (cell + Vector3.ONE * 0.25 + Vector3(h.z, h.y, h.x) * 0.5).normalized()
				if absf(centre.x) >= -centre.z * half_width or absf(centre.y) >= -centre.z * half_height:
					continue
				var edge := (centre * scale - cell - Vector3.ONE * 0.5).abs()
				if maxf(edge.x, maxf(edge.y, edge.z)) >= CELL_REACH:
					continue
				var band_y := centre.y / 0.25
				if h.x >= threshold - density * 0.6 * exp(-band_y * band_y):
					total += 1
	return total


func _check_stb_star_budget() -> void:
	var block := SKY.SKY_PREVIEW.get_slice("// Budget the actual star centres", 1).get_slice("} else", 0)
	var pattern := RegEx.create_from_string("star_layer\\(d_sample, ([0-9.]+), ([0-9.]+), [0-9.]+, bd \\* ([0-9.]+)\\)")
	var layers := pattern.search_all(block)
	_check(layers.size() == 2 and block.count("star_layer(") == 2, "ST-B keeps two sparse star layers")
	if layers.size() != 2:
		return
	var counts: Array[int] = []
	for fixed_seed: float in [0.0, 6.15, 18.4, 148.76]:
		var centres := 0
		for layer in layers:
			centres += _count_star_layer(int(float(layer.get_string(1))), float(layer.get_string(2)),
				float(layer.get_string(3)), fixed_seed)
		counts.append(centres)
	_check(counts.min() >= 320 and counts.max() <= 480,
		"ST-B shader puts about 400 star centres in a 45-degree band view (%s)" % str(counts))


func _check_capture_pitch() -> void:
	var camera := CAMERA_RIG.new()
	root.add_child(camera)
	var fixture := {"cam": camera}
	camera.home = Vector3(7.0, 0.0, -6.0)
	camera.reset_view()
	var home := camera.cut_pose()
	home["r"] = 170.0
	camera.orbit(200.0, -1e4)
	camera.zoom_at(Vector2.ZERO, 0.001)
	camera.pan_by(1e4, -1e4)
	camera.snap()
	_check(camera.b == CAMERA_RIG.MAX_ORBIT_PITCH and camera.r == camera.min_r
		and SHOTS._player_pose(camera, camera.applied_pose()), "real orbit, wheel and pan at their limits qualify")
	for invalid in [{"b": CAMERA_RIG.MAX_ORBIT_PITCH + 0.01}, {"r": camera.min_r - 1.0},
			{"r": CAMERA_RIG.MAX_ZOOM_RADIUS + 1.0}, {"t": camera.home + Vector3.UP},
			{"t": Vector3(camera.bounds.x + 1.0, camera.home.y, 0.0)}]:
		var pose := home.duplicate()
		pose.merge(invalid, true)
		_check(not SHOTS._player_pose(camera, pose), "capture rejects unreachable camera pose %s" % invalid)
	SHOTS._aim_default(fixture, 170.0)
	var applied := camera.applied_pose()
	_check(applied == home and SHOTS._pose_receipt(applied) == {"yaw": home["a"], "pitch": home["b"],
		"zoom": 170.0, "target": [camera.home.x, camera.home.y, camera.home.z]},
		"the fixed Cam 170 frame resets yaw, pitch and target to Home and records that pose")
	var footprint := SHOTS._hero_footprint(camera, -camera.global_basis.z, 6.0)
	var area := camera.get_viewport().get_visible_rect()
	var edge_overlap := Rect2(footprint.end - Vector2.ONE, Vector2(10, 10))
	_check(footprint.has_area() and SHOTS._hud_clear(footprint, {"area": area, "covers": []})
		and not SHOTS._hud_clear(footprint, {"area": area, "covers": [edge_overlap]}),
		"HUD gate rejects a panel that clips only the rim of the projected Sun")
	var board := PackedVector3Array([Vector3(-25, 2, -25), Vector3(25, 2, -25), Vector3(25, 2, 25), Vector3(-25, 2, 25)])
	_check(not SHOTS._board_clear(camera, footprint, board)
		and SHOTS._board_clear(camera, footprint, Transform3D(Basis.IDENTITY, Vector3(1000.0, 0.0, 1000.0)) * board),
		"board gate rejects the projected board across the sky landmark")
	camera.queue_free()


func _sky_crown_evals() -> RefCounted:
	const PH := "vec2 hs_sky_crown_profile(int st, float b_norm, float side, float elev, float fil) {\n"
	const GH := "if (hs_crown && p_hit.z >= 0.0 && b_vec.y > 0.0) {\n"
	var p0 := HS.SKY_HOLLOW_SUN.find(PH); var p1 := HS.SKY_HOLLOW_SUN.find("\n}", p0 + PH.length())
	var g0 := HS.SKY_HOLLOW_SUN.find(GH); var g1 := HS.SKY_HOLLOW_SUN.find("if (arch_blend", g0 + GH.length())
	if p0 < 0 or p1 <= p0 or g0 < 0 or g1 <= g0: return null
	var pb := HS.SKY_HOLLOW_SUN.substr(p0 + PH.length(), p1 - p0 - PH.length()).replace("float ", "var ").replace("vec2(", "Vector2(").replace(") {", "):").replace("\n\t}", "")
	var gb := ""
	for ln in HS.SKY_HOLLOW_SUN.substr(g0 + GH.length(), g1 - g0 - GH.length()).split("\n"):
		var s := ln.strip_edges()
		if not s.is_empty(): gb += "\t" + s.replace("float ", "var ").replace("vec2(", "Vector2(").replace(";", "") + "\n"
	var sc := GDScript.new()
	sc.source_code = "extends RefCounted\nconst B_CRIT := 2.59807621\nfunc length(v: Vector2) -> float: return v.length()\n" \
		+ "func profile(st: int, b_norm: float, side: float, elev: float, fil: float) -> Vector2:\n" + pb + "\n" \
		+ "func gate(b_vec: Vector2, st: float, hs_r_out: float) -> float:\n" + gb + "\treturn arch_blend\n"
	return sc.new() if sc.reload() == OK else null


func _check_broken_crown_sky() -> void:
	var desc_rx := RegEx.create_from_string("smoothstep\\(\\s*(-?[0-9.]+)\\s*,\\s*(-?[0-9.]+)\\s*,")
	var bad_ss: Array[String] = []
	for m in desc_rx.search_all(HS.SKY_HOLLOW_SUN):
		if float(m.get_string(1)) >= float(m.get_string(2)): bad_ss.append(m.get_string(0))
	_check(bad_ss.is_empty(), "HS.SKY_HOLLOW_SUN has zero descending smoothstep pairs (%s)" % str(bad_ss))
	_check(HS.SKY_HOLLOW_SUN.contains("uniform bool hs_crown = false;")
		and HS.SKY_HOLLOW_SUN.contains("bool crown_upper = !for_cubemap && hs_crown && elev > 0.0;")
		and HS.SKY_HOLLOW_SUN.contains("if (hs_crown && p_hit.z >= 0.0 && b_vec.y > 0.0)")
		and HS.SKY_HOLLOW_SUN.contains("float flat_r = length(vec2(b_vec.x * 0.85, b_vec.y / max(st, 0.12))) / (B_CRIT * hs_r_out);")
		and HS.SKY_HOLLOW_SUN.contains("int march_steps = hs_fine_march ? 36 : 28;")
		and not HS.shared_disc_shader(WS.DISC).contains("hs_crown") and not HS.shared_lens_shader(WS.LENS).contains("hs_crown"),
		"broken crown gates geodesic flat-disc ellipse and analytic !for_cubemap with 28/36 steps and 3D anchors intact")
	var ev := _sky_crown_evals()
	_check(ev != null, "live hs_sky_crown_profile and geodesic arch_blend compile directly from HS.SKY_HOLLOW_SUN")
	if ev != null:
		var prof := Callable(ev, "profile"); var gate := Callable(ev, "gate")
		var s1_in: Vector2 = prof.call(1, 1.13, 0.0, 1.0, 0.5); var s1_out: Vector2 = prof.call(1, 1.38, 0.0, 1.0, 0.5)
		var s2_top: Vector2 = prof.call(2, 1.28, 0.0, 1.0, 0.5); var s2_fl: Vector2 = prof.call(2, 1.28, 0.78, 0.626, 0.5)
		var s3_l: Vector2 = prof.call(3, 1.36, -0.46, 0.888, 0.5); var s3_r: Vector2 = prof.call(3, 1.28, 0.42, 0.908, 0.5)
		var s3_gap: Vector2 = prof.call(3, 1.28, 0.04, 0.999, 0.5); var s3_rim: Vector2 = prof.call(3, 1.13, 0.04, 0.999, 0.5)
		var s3_lrim: Vector2 = prof.call(3, 1.13, -0.46, 0.888, 0.5); var s3_far: Vector2 = prof.call(3, 1.65, -0.46, 0.888, 0.5)
		var g_ok := is_equal_approx(float(gate.call(Vector2(-0.46, 0.888) * 1.36 * 2.59807621, sin(0.25), 3.75)), 1.0) \
			and is_equal_approx(float(gate.call(Vector2(0.42, 0.908) * 1.28 * 2.59807621, sin(0.25), 3.75)), 1.0) \
			and is_equal_approx(float(gate.call(Vector2(0.04, 0.999) * 1.28 * 2.59807621, sin(0.25), 3.75)), 1.0)
		_check(s1_in.x > 1.2 and s1_in.y > 0.6 and is_zero_approx(s1_out.x) and s2_top.x > s2_fl.x * 2.0 and is_zero_approx((prof.call(2, 1.54, 0.0, 1.0, 0.5) as Vector2).x)
			and s3_l.x > s3_gap.x * 10.0 and s3_r.x > s3_gap.x * 10.0 and s3_rim.x < s3_lrim.x * 0.6 and is_zero_approx(s3_far.x) and g_ok,
			"live sky crown separates S1 hairline, S2 bent far edge, S3 uneven shoulders/notch, and full gate on upper arch")
		var wings_ok := true; var wing_samples := 0; var min_ret := 1.0
		for stage in [1, 2, 3]:
			var sp := HS.stage_spec(stage); var sin_t := sin(float(sp["tilt"])); var r_out := float(sp["r_out"])
			for deg in [1, 15, 20, 25, 30, 35]:
				var ang := deg_to_rad(float(deg)); var ca := cos(ang); var sa := sin(ang)
				for bn_i in range(11, int(floor(r_out * 10.0))):
					var bn := float(bn_i) * 0.1; var x_s := ca * bn; var y_s := sa * bn
					if Vector2(x_s, y_s / maxf(sin_t, 0.12)).length() / r_out >= 0.96: continue
					for sgn in [-1.0, 1.0]:
						var ret := lerpf(1.0, (prof.call(stage, bn, sgn * ca, sa, 0.5) as Vector2).x, float(gate.call(Vector2(sgn * x_s, y_s) * 2.59807621, sin_t, r_out)))
						wing_samples += 1; min_ret = minf(min_ret, ret)
						if ret < 0.55 or (deg == 1 and ret < 0.999): wings_ok = false
		_check(wings_ok and wing_samples >= 120,
			"geodesic arch_blend keeps both equatorial disc wings whole at 1..35 deg across S1-S3 (%d pts, min ret=%.2f)" % [wing_samples, min_ret])
		var pose_ok := true; var pose_pts := 0; var ty := tan(deg_to_rad(22.5)); var tx := ty * 16.0 / 9.0
		for pose in [[2, 2.0, 1.36, -6.5], [3, 2.0, 1.36, -4.8], [3, 2.0, 1.20, -9.0], [3, 3.0, 1.36, -6.5]]:
			var stg_i := int(pose[0]); var sp := HS.stage_spec(stg_i); var sin_t := sin(float(sp["tilt"])); var r_out := float(sp["r_out"])
			var th_sh := HS.sky_half_width(stg_i, float(pose[1])) / r_out; var sun_d := SKY._dir_from_az_el(0.0, float(pose[3]))
			var basis := SKY._tangent_basis(sun_d, deg_to_rad(HS.SKY_ROLL_DEG)); var cd := PI * 0.5 - float(pose[2])
			var fwd := Vector3(0.0, -sin(cd), -cos(cd)); var up_c := Vector3.RIGHT.cross(fwd).normalized()
			for py in range(0, 720, 8):
				var ny := 1.0 - 2.0 * (float(py) + 0.5) / 720.0
				for px in range(0, 1280, 8):
					var ray := (fwd + Vector3.RIGHT * ((2.0 * (float(px) + 0.5) / 1280.0 - 1.0) * tx) + up_c * (ny * ty)).normalized()
					if ray.dot(sun_d) < 0.90: continue
					var qx := ray.dot(basis[0]); var qy := ray.dot(basis[1])
					if qy <= 0.0: continue
					var xs := qx / th_sh; var ys := qy / th_sh; var bn := Vector2(xs, ys).length()
					if bn <= 1.05 or Vector2(xs, ys / maxf(sin_t, 0.12)).length() / r_out >= 0.96: continue
					pose_pts += 1
					if lerpf(1.0, (prof.call(stg_i, bn, xs / bn, ys / bn, 0.5) as Vector2).x, float(gate.call(Vector2(xs, ys) * 2.59807621, sin_t, r_out))) < 0.55: pose_ok = false
		_check(pose_ok and pose_pts >= 400, "multi-pose battle camera sweep keeps all flat wing pixels >55%% lit (%d pts)" % pose_pts)
	var fits_hud := true
	for pair in [[1, 1.38], [2, 1.54], [3, 1.64]]: fits_hud = fits_hud and float(pair[1]) < HS.DISC_EXTENT.y * float(HS.stage_spec(int(pair[0]))["r_out"])
	_check(fits_hud, "broken crown outer bounds stay inside HS.DISC_EXTENT for all stages so HUD clearance holds")
	var hw := func(q: int, r: int) -> Vector3: return Vector3(float(q) * 20.0, 0.0, float(r) * 20.0)
	var base_view := {"round": 1, "map": {}, "terrain": {"0,0": "neb"}, "units": [{"q": 0, "r": 0}]}
	var ds_view := {"round": 1, "map": {"deadstar": {"q": 0, "r": 0}}, "terrain": {}, "units": [{"q": 4, "r": 0}]}
	var env := Environment.new(); var w = WORLD.new(); root.add_child(w)
	var bopts := {"biome": {"rock": "stone", "planet": 4}, "fac": "sunward", "seed": 2662, "hex_world": hw, "environment": env}
	await w.build(base_view, bopts.merged({"quality": "max", "sky_stage": 3}))
	_check(bool(w._sky_mat.get_shader_parameter("hs_crown")) and w.has_player_sky() and int(w._sky_mat.get_shader_parameter("hs_quality")) == 2 and bool(w._sky_mat.get_shader_parameter("studio_enabled")), "player battle Max sky opts into broken crown with studio reflections")
	w.set_sky_accessibility(true, true, 12.0)
	_check(bool(w._sky_mat.get_shader_parameter("hs_crown")) and is_zero_approx(_pf(w._sky_mat, "hs_spin_speed")), "accessibility preserves battle hs_crown while freezing motion")
	w.apply_sky_preview({"stage": 3, "companion": "P1", "star_style": "STB"})
	var def_off := not bool(w._sky_mat.get_shader_parameter("hs_crown"))
	w.apply_sky_preview({"stage": 3, "companion": "P1", "star_style": "STB", "hs_crown": true})
	_check(def_off and bool(w._sky_mat.get_shader_parameter("hs_crown")), "diagnostics apply_sky_preview defaults hs_crown off and toggles on opt-in")
	await w.build(base_view, bopts.merged({"quality": "low", "sky_stage": 3}))
	_check(bool(w._sky_mat.get_shader_parameter("hs_crown")) and int(w._sky_mat.get_shader_parameter("hs_quality")) == 0, "player battle Low sky opts into analytic broken crown")
	await w.build(ds_view, bopts.merged({"seed": 4110, "quality": "high", "sky_stage": 2}))
	var s2_mats: Dictionary = w._dead_star_body.get("materials", {})
	_check(is_equal_approx(_pf(w._sky_mat, "hs_enabled"), 1.0) and bool(w._sky_mat.get_shader_parameter("hs_crown")) and is_equal_approx(w.well_radius(), 27.0) and bool((s2_mats["disc"] as ShaderMaterial).get_shader_parameter("remnant")), "S2 deadstar keeps blue local remnant and broken crown distant battle sky")
	await w.build(ds_view, bopts.merged({"seed": 4110, "quality": "high", "sky_stage": 3}))
	_check(is_zero_approx(_pf(w._sky_mat, "hs_enabled")) and not bool(w._sky_mat.get_shader_parameter("hs_crown")) and is_equal_approx(w.well_radius(), 42.0), "S3 deadstar suppresses distant sky twin and disables hs_crown above local well")
	w.build_bay_sky(env, {"sector": 3}, Vector3(0.4, 0.2, -0.9).normalized(), 1080.0, "high")
	var bay_off := not bool(w._sky_mat.get_shader_parameter("hs_crown"))
	w.build_campaign_map_sky(env, {"sector": 3}, {"bake": false, "prime_planet": false, "quality": "high"})
	var map_off := not bool(w._sky_mat.get_shader_parameter("hs_crown"))
	await w.build(base_view, bopts.merged({"quality": "high", "title_backdrop": true}))
	_check(bay_off and map_off and w._sky_mat.shader.code == SKY.SKY, "Bay, Campaign Map sky, and title_backdrop keep hs_crown off")
	var parity_ok := true; var svp := SubViewport.new(); svp.size = Vector2i(1280, 720); root.add_child(svp)
	var vp_rect := Rect2(Vector2.ZERO, Vector2(svp.size)); var cam := CAMERA_RIG.new(); cam.input_enabled = false; cam.home = Vector3.ZERO; cam.home_r = 170.0; svp.add_child(cam)
	for sd in range(2500, 2800):
		var stg := SKY.setting({"rock": "stone", "planet": sd % 8}, "eclipse", "storm", false, sd); var lm := SKY.place_landmarks(sd, stg, stg["yaw"]); var sun_w: Vector3 = lm["hs_world"]
		cam.reset_view(); cam.snap(); var far_h := cam.global_position + sun_w * 1000.0
		var off_home := cam.is_position_behind(far_h) or not vp_rect.has_point(cam.unproject_position(far_h))
		cam.a = atan2(sun_w.z, -sun_w.x); cam.b = CAMERA_RIG.MAX_ORBIT_PITCH; cam.snap(); var far_o := cam.global_position + sun_w * 1000.0
		parity_ok = parity_ok and off_home and not cam.is_position_behind(far_o) and vp_rect.has_point(cam.unproject_position(far_o)) and lm == SKY.place_landmarks(sd, stg, stg["yaw"]) and LOOK.sun_direction(sun_w).is_equal_approx(sun_w)
	_check(parity_ok, "Home vs orbit keeps seeded Sun off Home, visible on legal orbit, with fixed bearing/size/key across 300 seeds")
	svp.queue_free(); w.queue_free(); await process_frame; WORLD.clear_static(); BAKE.clear_static()


func _run() -> void:
	OS.add_logger(_shader_log)
	if "--invalid-shader-control" in OS.get_cmdline_user_args():
		var accepted := _compiles("shader_type sky; void sky() { COLOR = R512_UNKNOWN_SYMBOL; }")
		OS.remove_logger(_shader_log)
		if not accepted:
			print("SKY_BAD_SHADER_REJECTED")
		quit(0 if accepted else 1)
		return
	_check_capture_negatives()
	_check_sun_sizes()
	_check_run16_sky_gate()
	_check_capture_pitch()
	_check_seeded_dome()
	await _check_seeded_hud()
	_check_lens_profile()
	_check_disc_beaming()
	_check_stb_star_budget()
	_check_veil_periodicity()
	_check_banding_1502()
	_check_shaders_and_assets()
	await _check_world_preview()
	await _check_broken_crown_sky()
	OS.remove_logger(_shader_log)
	if not _shader_log.lines.is_empty():
		for line in _shader_log.lines:
			printerr("  SHADER LOG: " + line)
	if _failures == 0:
		print("PASS: sky_r512_check")
	else:
		printerr("FAIL: sky_r512_check (%d failures)" % _failures)
	quit(1 if _failures > 0 else 0)
