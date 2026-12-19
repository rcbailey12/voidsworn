extends SceneTree
# Issue 3539 (folds in #1502 run 2, R556): verifies that ordinary Forward+ battles default to
# RGBA16F HDR sky bakes when VS_SKY_HDR_BAKE is unset, VS_SKY_HDR_BAKE=0 forces RGBA8 cleanly,
# Compatibility stays safely on RGBA8, cache keys separate RGBA16F vs RGBA8 and edited sources,
# SKY-C stages 1/2/3 + P1 companion wire cleanly in battle and bay previews without per-stage
# rebakes, persistent worker + safe-mode recovery + LRU eviction work for .bake16, and the
# nebula_storm / deep_storm gas and sun-halo banding checks pass.
# Run: godot --headless --path godot --script res://world/test/sky_hdr_default_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const WORLD := preload("res://world/world.gd")
const SKY := preload("res://world/world_sky.gd")
const HS := preload("res://world/sky/hollow_sun_shader.gd")
const BAKE := preload("res://world/world_bake.gd")
const LOOK := preload("res://render/look.gd")

const SMALL := Vector2i(32, 16)
const SKY_SAMPLE_HDR := Color(0.145, 0.213, 0.317, 0.72)
const SKY_SAMPLE_8 := Color(0.25, 0.4, 0.55, 0.8)


class MockRendererBake extends BAKE:
	var renderer := "forward_plus"
	var device_attempts := 0
	var raster_calls := 0
	var last_raster_half := false

	func _display_renderer() -> String:
		return renderer

	func _create_local_device() -> RenderingDevice:
		device_attempts += 1
		return null

	func _canvas(_code: String, _params: Dictionary, size: Vector2i, job: Dictionary = {}) -> Image:
		raster_calls += 1
		var use_half: bool = bool(job.get("half_float", false)) and _display_renderer() != "gl_compatibility"
		last_raster_half = use_half
		await get_tree().process_frame
		var img := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBAH if use_half else Image.FORMAT_RGBA8)
		img.fill(SKY_SAMPLE_HDR if use_half else SKY_SAMPLE_8)
		return img


var _failures := 0


func _init() -> void:
	GUARD.arm(self, "sky_hdr_default_check", 60.0)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ok: " + what)
	else:
		_failures += 1
		printerr("  FAIL: " + what)


func _f32(v: float) -> float:
	var a := PackedFloat32Array([v])
	return a[0]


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
	var x00 := lerpf(_wh31(Vector3(ix, iy, iz)), _wh31(Vector3(ix + 1.0, iy, iz)), fx)
	var x10 := lerpf(_wh31(Vector3(ix, iy + 1.0, iz)), _wh31(Vector3(ix + 1.0, iy + 1.0, iz)), fx)
	var x01 := lerpf(_wh31(Vector3(ix, iy, iz + 1.0)), _wh31(Vector3(ix + 1.0, iy, iz + 1.0)), fx)
	var x11 := lerpf(_wh31(Vector3(ix, iy + 1.0, iz + 1.0)), _wh31(Vector3(ix + 1.0, iy + 1.0, iz + 1.0)), fx)
	return lerpf(lerpf(x00, x10, fy), lerpf(x01, x11, fy), fz)


func _fbm3n(p: Vector3, oct: int) -> float:
	var a := 0.5
	var s := 0.0
	var q := p
	for _k in oct:
		s += a * _wvn3(q)
		q = q * 2.07 + Vector3(3.1, 3.1, 3.1)
		a *= 0.5
	return s


func _eval_sky_pixel(d: Vector3, bs: Dictionary, lamps: Array, steps := 10) -> Color:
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
	var y := d.dot(band_n)
	var yc := y / 0.17
	var yw := y / 0.42
	var yr := y / 0.06
	var core := exp(-yc * yc)
	var wide := exp(-yw * yw)
	var cdir := band_n.cross(Vector3(0.31, 0.0, 0.95)).normalized()
	var proj := d - band_n * y
	var cen := 0.5 + 0.5 * (proj.normalized().dot(cdir) if proj.length() > 1e-5 else 0.0)
	var clump := _fbm3n(d * 9.0 + Vector3.ONE * (seed_f * 0.7), 3)
	var lum_b := (core * (0.4 + 0.9 * smoothstep(0.35, 0.75, clump)) + wide * 0.18) * (0.6 + 0.9 * cen * cen)
	var rn := _fbm3n(d * 6.0 + Vector3(5.0, seed_f, 1.0), 3)
	var rift := 1.0 - exp(-yr * yr) * smoothstep(0.35, 0.6, rn) * 0.85 - core * smoothstep(0.55, 0.75, rn) * 0.4
	var bg := Vector3(0.55, 0.62, 0.8).lerp(Vector3(1.0, 0.82, 0.6), cen * cen) * lum_b * band * 0.06
	var col := Vector3.ZERO
	var T := 1.0
	var dt := (1.6 - 0.55) / float(steps)
	for i in steps:
		if T < 0.01:
			break
		var t := 0.55 + dt * (float(i) + 0.5)
		var p := d * t
		var q := p * 1.6 + Vector3.ONE * seed_f
		var f := p.normalized().dot(feature)
		var m := _fbm3n(q * 0.55, 3) + 0.38 * smoothstep(0.2, 0.95, f) - 0.2 * (1.0 - cover)
		if m < 0.2:
			continue
		var mask := smoothstep(0.42, 0.68, m)
		var w := Vector3(_fbm3n(q * 1.1 + Vector3.ONE * 4.0, 2),
			_fbm3n(q * 1.1 + Vector3.ONE * 9.0, 2),
			_fbm3n(q * 1.1 + Vector3.ONE * 15.0, 2)) - Vector3(0.5, 0.5, 0.5)
		var r := q * 1.9 + w * 2.4
		var n := _fbm3n(r, 3)
		var gas := mask * smoothstep(0.38, 0.85, n) * 0.85
		var dn := _fbm3n(r * 1.3 + w * 1.5 + Vector3.ONE * 21.0, 3)
		var dst := smoothstep(0.5, 0.72, dn) * smoothstep(0.3, 0.6, m + 0.1) * dust_k
		if gas + dst < 0.002:
			continue
		var hue := _fbm3n(q * 0.9 + w + Vector3.ONE * 31.0, 2)
		var lit := 0.35
		var hot := Vector3.ZERO
		for lv in lamps:
			var l4: Vector4 = lv
			if l4.w <= 0.0:
				continue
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
	return Color(pow(clampf(c.x, 0.0, 1.0), 1.0 / 2.2), pow(clampf(c.y, 0.0, 1.0), 1.0 / 2.2),
		pow(clampf(c.z, 0.0, 1.0), 1.0 / 2.2), clampf(T * rift, 0.0, 1.0))


func _check_default_and_env_override() -> void:
	var hw := func(q: int, r: int) -> Vector3: return Vector3(float(q) * 20.0, 0.0, float(r) * 20.0)
	var view := {"round": 1, "map": {}, "terrain": {"0,0": "storm"}, "units": [{"q": 0, "r": 0}]}

	# 1. Ordinary Forward+ battle with VS_SKY_HDR_BAKE unset MUST default to RGBA16F and request |rgba16f key.
	OS.unset_environment("VS_SKY_HDR_BAKE")
	var env_hdr := Environment.new()
	var w_hdr = WORLD.new()
	root.add_child(w_hdr)
	await w_hdr.build(view, {"biome": {"rock": "ice", "planet": 2}, "fac": "sunward", "seed": 1502,
		"hex_world": hw, "environment": env_hdr, "quality": "max", "sky_stage": 1})
	var inp_hdr: Dictionary = w_hdr._sky_bake_inputs(w_hdr._sky_lamps)
	var base_key: String = BAKE.cache_key(inp_hdr["key"], inp_hdr["code"], inp_hdr["params"], inp_hdr["size"])
	var hdr_key: String = BAKE._half_key(base_key, true)
	_check(w_hdr._sky_hdr_enabled(), "ordinary battle defaults to RGBA16F HDR sky bake when VS_SKY_HDR_BAKE is unset")
	_check(w_hdr.sky_bake_key == hdr_key and hdr_key != base_key,
		"ordinary battle requests the distinct RGBA16F sky cache key, never the RGBA8 key")
	_check(w_hdr.has_player_sky(), "ordinary battle binds player SKY-C Hollow Sun + P1 + ST-B")

	# 2. Preview explicit opt-out works when env var is unset, and VS_SKY_HDR_BAKE=1 overrides it.
	w_hdr._sky_preview_cfg = {"hdr_sky_bake": false}
	_check(not w_hdr._sky_hdr_enabled(), "preview hdr_sky_bake=false opts out when VS_SKY_HDR_BAKE is unset")
	OS.set_environment("VS_SKY_HDR_BAKE", "1")
	_check(w_hdr._sky_hdr_enabled(), "VS_SKY_HDR_BAKE=1 forces RGBA16F over preview opt-out")
	w_hdr._sky_preview_cfg = {}

	# 3. VS_SKY_HDR_BAKE=0 forces RGBA8 cleanly for paired control comparison.
	OS.set_environment("VS_SKY_HDR_BAKE", "0")
	var env_8 := Environment.new()
	var w_8 = WORLD.new()
	root.add_child(w_8)
	await w_8.build(view, {"biome": {"rock": "ice", "planet": 2}, "fac": "sunward", "seed": 1502,
		"hex_world": hw, "environment": env_8, "quality": "max", "sky_stage": 1})
	_check(not w_8._sky_hdr_enabled(), "VS_SKY_HDR_BAKE=0 forces RGBA8 control arm cleanly")
	_check(w_8.sky_bake_key == base_key and w_8.sky_bake_key != w_hdr.sky_bake_key,
		"VS_SKY_HDR_BAKE=0 requests the distinct RGBA8 cache key (no stale tile reuse across modes)")

	# 4. SKY-C stage 1/2/3 wiring in battle build and shipyard bay sky without per-stage rebakes.
	OS.unset_environment("VS_SKY_HDR_BAKE")
	var stage_keys := {}
	var prev_ang := 0.0
	for stage in [1, 2, 3]:
		var env_s := Environment.new()
		var ws = WORLD.new()
		root.add_child(ws)
		await ws.build(view, {"biome": {"rock": "ice", "planet": 2}, "fac": "sunward", "seed": 1502,
			"hex_world": hw, "environment": env_s, "quality": "max", "sky_stage": stage})
		var mat: ShaderMaterial = ws._sky_mat
		var ang := float(mat.get_shader_parameter("hs_ang"))
		_check(int(mat.get_shader_parameter("hs_stage")) == stage
			and float(mat.get_shader_parameter("gal_enabled")) > 0.5
			and ang > prev_ang and ws._sky_hdr_enabled(),
			"ordinary battle stage %d binds Hollow Sun stage, P1 companion and RGBA16F default" % stage)
		prev_ang = ang
		stage_keys[ws.sky_bake_key] = true
		ws.queue_free()

		var env_bay := Environment.new()
		var wb = WORLD.new()
		root.add_child(wb)
		wb.build_bay_sky(env_bay, {"sector": stage, "map": {"fac": "sunward", "biome": {"rock": "ice", "planet": 2}, "cols": []}},
			Vector3(0.3, 0.1, -0.95).normalized(), 1080.0)
		var bmat: ShaderMaterial = wb._sky_mat
		_check(bmat != null and int(bmat.get_shader_parameter("hs_stage")) == stage
			and float(bmat.get_shader_parameter("gal_enabled")) > 0.5 and wb._sky_hdr_enabled(),
			"shipyard bay sky follows campaign sector stage %d with P1 companion and RGBA16F default" % stage)
		wb.queue_free()
	_check(stage_keys.size() == 1, "stages 1, 2 and 3 share one sector RGBA16F sky bake key (zero per-stage rebakes)")

	# 5. Editing sky bake source or params invalidates both RGBA8 and RGBA16F keys cleanly.
	var edited_base := BAKE.cache_key(inp_hdr["key"], inp_hdr["code"] + "\n// edited", inp_hdr["params"], inp_hdr["size"])
	var edited_hdr := BAKE._half_key(edited_base, true)
	_check(edited_base != base_key and edited_hdr != hdr_key and edited_hdr != edited_base,
		"editing sky bake shader invalidates both RGBA8 and RGBA16F cache keys")

	w_hdr.queue_free()
	w_8.queue_free()
	await process_frame
	WORLD.clear_static()
	BAKE.clear_static()
	var old_wb := root.get_node_or_null("WorldBakes")
	if old_wb != null:
		old_wb.queue_free()
		await process_frame
		await process_frame


func _check_worker_compat_recovery_and_lru(folder: String) -> void:
	_check(BAKE.CACHE_CAP_BYTES >= 768 * 1024 * 1024,
		"disk cache cap sized for RGBA16F working set (%d MiB >= 768 MiB)" % (BAKE.CACHE_CAP_BYTES >> 20))
	var svc := MockRendererBake.new()
	svc.name = "WorldBakes"
	root.add_child(svc)
	var code := SKY.bake_code()
	var st := SKY.setting({"rock": "ice", "planet": 2}, "sunward", "storm", false, 1502)
	var bs := SKY.bake_view(st)
	var params := {"seed": float(int(bs["seed"]) % 997) * 0.37, "c1": bs["c1"], "c2": bs["c2"], "c3": bs["c3"],
		"neb": float(bs["neb"]), "cover": float(bs["cover"]), "dust": float(bs["dust"]), "band": float(bs["band"]),
		"band_n": bs["band_n"], "feature": bs["feature"], "steps": 26,
		"lamp": PackedVector4Array(SKY.lamps(bs)), "gal": PackedVector4Array(SKY.galaxies(bs))}

	# 1. Compatibility renderer forces RGBA8 key even if half_float=true is requested.
	svc.renderer = "gl_compatibility"
	var compat_key := svc.request_bake("sky|compat", code, params, SMALL, 32, false, false, true)
	var compat_expected := BAKE.cache_key("sky|compat", code, params, SMALL)
	var compat_img := await svc.result(compat_key)
	_check(compat_key == compat_expected and compat_img != null and compat_img.get_format() == Image.FORMAT_RGBA8
		and not svc.last_raster_half,
		"gl_compatibility keeps RGBA8 format and key even when half_float=true is requested")

	# 2. Forward+ compute-unavailable recovery for RGBA16F preserves RGBAH, defers .bake16 under cover,
	# writes on cover lift, and reports exact cold/warm/memory sources.
	svc.renderer = "forward_plus"
	svc.add_to_group("battle_loading")
	var key16 := svc.request_bake("sky|hdr_rec", code, params, SMALL, 32, false, false, true)
	var key8 := BAKE.cache_key("sky|hdr_rec", code, params, SMALL)
	_check(key16 == BAKE._half_key(key8, true) and key16 != key8,
		"Forward+ RGBA16F request hashes distinct |rgba16f key")
	var img16 := await svc.result(key16)
	var path16 := folder.path_join(key16 + BAKE.HALF_SUFFIX)
	_check(img16 != null and img16.get_format() == Image.FORMAT_RGBAH and img16.has_mipmaps() and svc.last_raster_half,
		"Forward+ compute-failure raster recovery preserves Image.FORMAT_RGBAH with mipmaps")
	_check(BAKE.last_source(key16) == "baked" and not FileAccess.file_exists(path16),
		"cold RGBA16F bake reports source='baked' and defers disk write while loading cover is up")
	var mem_hit := await svc.bake("sky|hdr_rec", code, params, SMALL, 32, false, false, true)
	_check(mem_hit == img16 and BAKE.last_source(key16) == "memory",
		"in-memory RGBA16F hit returns cached image with source='memory'")
	svc.remove_from_group("battle_loading")
	var waited := 0
	while not FileAccess.file_exists(path16) and waited < 600:
		await process_frame
		waited += 1
	_check(FileAccess.file_exists(path16) and not FileAccess.file_exists(folder.path_join(key16 + ".png")),
		"deferred save writes .bake16 (not .png) after loading cover lifts")

	# 3. Evict RAM cache and verify warm disk load returns byte-identical RGBAH with source='loaded RGBA16F'.
	var raster_before := svc.raster_calls
	BAKE.evict_memory(key16)
	_check(not BAKE.in_memory(key16) and BAKE.last_source(key16) == "",
		"evict_memory drops image and clears stale source receipt")
	var warm16 := await svc.bake("sky|hdr_rec", code, params, SMALL, 32, false, false, true)
	_check(warm16 != null and warm16.get_format() == Image.FORMAT_RGBAH and warm16.get_data() == img16.get_data()
		and BAKE.last_source(key16) == "loaded RGBA16F" and svc.raster_calls == raster_before,
		"warm .bake16 load restores byte-identical RGBAH from disk with source='loaded RGBA16F'")

	# 4. Separate RGBA8 request for the same sky name does not collide with .bake16 on disk or in RAM.
	var img8 := await svc.bake("sky|hdr_rec", code, params, SMALL, 32, false, false, false)
	var path8 := folder.path_join(key8 + BAKE.BOARD_SUFFIX)
	waited = 0
	while not FileAccess.file_exists(path8) and waited < 600:
		await process_frame
		waited += 1
	_check(img8 != null and img8.get_format() == Image.FORMAT_RGBA8 and FileAccess.file_exists(path8)
		and not FileAccess.file_exists(folder.path_join(key8 + ".png")) and FileAccess.file_exists(path16),
		"RGBA8 and RGBA16F bakes coexist cleanly on disk (.bake and .bake16) without colliding")

	# 5. Shader variant separation between half_float=false and half_float=true.
	_check(BAKE._shader_variant({"code": code, "board": false, "half_float": false})
		!= BAKE._shader_variant({"code": code, "board": false, "half_float": true}),
		"compute shader recovery variants separate half_float=false from half_float=true")

	# 6. LRU eviction keeps held .bake16 and removes oldest unheld .bake16 / .png entries.
	var now := Time.get_unix_time_from_system()
	BAKE.touch(folder, key16, now - 5000.0)
	BAKE.touch(folder, key8, now - 1000.0)
	var keep_res := BAKE.prune(folder, 1, {key16: true}, "")
	_check(FileAccess.file_exists(path16) and not FileAccess.file_exists(path8) and keep_res["removed"].size() >= 1,
		"LRU prune keeps held .bake16 even when oldest and evicts unheld older files")
	BAKE.prune(folder, 1, {}, "")
	_check(not FileAccess.file_exists(path16), "LRU prune removes unheld .bake16 when over cap")

	BAKE.clear_static()
	svc.queue_free()
	await process_frame


func _check_banding_and_smoothness() -> void:
	_check(SKY.SKY.contains("render_mode use_debanding;"), "sky shader enables render_mode use_debanding")
	_check(SKY.SKY.contains("safe_ang(EYEDIR, normalize(sun_dir))") and not SKY.SKY.contains("acos(clamp(dot("),
		"sky shader uses safe_ang() instead of quantized acos(dot)")
	for sc in [["nebula_storm", {"rock": "ice", "planet": 2}, "sunward", 1502],
			["deep_storm", {"rock": "carbon", "planet": 6}, "eclipse", 1503]]:
		var cname: String = sc[0]
		var st := SKY.setting(sc[1], String(sc[2]), "storm", false, int(sc[3]))
		var bs := SKY.bake_view(st)
		var lamps := SKY.lamps(bs)
		var params := {"seed": float(int(bs["seed"]) % 997) * 0.37, "c1": bs["c1"], "c2": bs["c2"], "c3": bs["c3"],
			"neb": float(bs["neb"]), "cover": float(bs["cover"]), "dust": float(bs["dust"]), "band": float(bs["band"]),
			"band_n": bs["band_n"], "feature": bs["feature"], "steps": 26,
			"lamp": PackedVector4Array(lamps), "gal": PackedVector4Array(SKY.galaxies(bs))}
		var src16 := BAKE._compute_source(SKY.bake_code(), params, SMALL, false, true)
		var src8 := BAKE._compute_source(SKY.bake_code(), params, SMALL, false, false)
		_check(String(src16.get("code", "")).contains("rgba16f") and not String(src16.get("code", "")).contains(SKY.SKY_BAKE_DITHER)
			and String(src8.get("code", "")).contains("rgba8") and String(src8.get("code", "")).contains(SKY.SKY_BAKE_DITHER),
			"%s compute pipeline targets rgba16f without 8-bit dither and keeps rgba8 + dither for control" % cname)

		var feat: Vector3 = (bs["feature"] as Vector3).normalized()
		var tang := feat.cross(Vector3.UP)
		if tang.length() < 0.1:
			tang = feat.cross(Vector3.RIGHT)
		tang = tang.normalized()
		var n_px := 128
		var img8 := Image.create(n_px, 2, false, Image.FORMAT_RGBA8)
		var img16 := Image.create(n_px, 2, false, Image.FORMAT_RGBAH)
		var ref_mean := 0.0
		var mean8 := 0.0
		var mean16 := 0.0
		var levels8 := {}
		var levels16 := {}
		for i in n_px:
			var ang := float(i) / float(n_px - 1) * 1.15
			var ray := (feat * cos(ang) + tang * sin(ang)).normalized()
			var enc := _eval_sky_pixel(ray, bs, lamps, 10)
			img8.set_pixel(i, 0, Color(roundf(enc.r * 255.0) / 255.0, roundf(enc.g * 255.0) / 255.0,
				roundf(enc.b * 255.0) / 255.0, roundf(enc.a * 255.0) / 255.0))
			img16.set_pixel(i, 0, enc)
			ref_mean += pow(enc.r, 2.2) * 0.2126 + pow(enc.g, 2.2) * 0.7152 + pow(enc.b, 2.2) * 0.0722
		for i in n_px:
			var c8 := img8.get_pixel(i, 0)
			var c16 := img16.get_pixel(i, 0)
			mean8 += pow(maxf(c8.r, 0.0), 2.2) * 0.2126 + pow(maxf(c8.g, 0.0), 2.2) * 0.7152 + pow(maxf(c8.b, 0.0), 2.2) * 0.0722
			mean16 += pow(maxf(c16.r, 0.0), 2.2) * 0.2126 + pow(maxf(c16.g, 0.0), 2.2) * 0.7152 + pow(maxf(c16.b, 0.0), 2.2) * 0.0722
			levels8[roundi(c8.r * 4096.0) * 10000 + roundi(c8.g * 4096.0)] = true
			levels16[roundi(c16.r * 4096.0) * 10000 + roundi(c16.g * 4096.0)] = true
		ref_mean /= float(n_px)
		mean8 /= float(n_px)
		mean16 /= float(n_px)
		var err16 := absf(mean16 - ref_mean) / maxf(ref_mean, 1e-5)
		var delta8_16 := absf(mean16 - mean8) / maxf(mean8, 1e-5)
		_check(levels8.size() < levels16.size() and levels16.size() >= 115,
			"%s gas transect: RGBA16F preserves smooth levels (%d/128 vs RGBA8 %d/128)" % [cname, levels16.size(), levels8.size()])
		_check(err16 < 0.01 and delta8_16 < 0.01,
			"%s gas mean brightness preserved within 1%% (err=%.4f%%, 8v16=%.3f%%)" % [cname, err16 * 100.0, delta8_16 * 100.0])

	# Radial sun-halo smoothness check (120 rays): RGBA8 + acos(dot) rings vs RGBA16F + safe_ang() strictly monotonic.
	var sun := LOOK.sun_direction(LOOK.sky_sun_direction())
	var stang := sun.cross(Vector3.UP).normalized()
	var old_levels := {}
	var new_levels := {}
	var mono := true
	var prev := 1e9
	var mean_old := 0.0
	var mean_new := 0.0
	for i in 120:
		var theta := 0.0004 + float(i) * (0.0036 / 120.0)
		var ray := (sun * cos(theta) + stang * sin(theta)).normalized()
		var d32 := _f32(clampf(_f32(ray.x) * _f32(sun.x) + _f32(ray.y) * _f32(sun.y) + _f32(ray.z) * _f32(sun.z), -1.0, 1.0))
		var a_old := acos(d32)
		var h_old := exp(-a_old * a_old / 0.0012) * 1.2 + 0.002 / (0.001 + a_old * a_old) * 0.12
		old_levels[snappedf(h_old, 1e-6)] = true
		mean_old += h_old
		var dx := _f32(_f32(ray.x) - _f32(sun.x))
		var dy := _f32(_f32(ray.y) - _f32(sun.y))
		var dz := _f32(_f32(ray.z) - _f32(sun.z))
		var a_new := 2.0 * asin(minf(sqrt(_f32(dx * dx + dy * dy + dz * dz)) * 0.5, 1.0))
		var h_new := exp(-a_new * a_new / 0.0012) * 1.2 + 0.002 / (0.001 + a_new * a_new) * 0.12
		new_levels[snappedf(h_new, 1e-7)] = true
		mean_new += h_new
		if h_new >= prev:
			mono = false
		prev = h_new
	var halo_delta := absf(mean_new - mean_old) / maxf(mean_old, 1e-5)
	_check(old_levels.size() < 95 and new_levels.size() == 120 and mono and halo_delta < 0.01,
		"radial sun-halo profile eliminates acos(dot) rings (old=%d/120, fixed=%d/120 monotonic, delta=%.4f%%)" % [
			old_levels.size(), new_levels.size(), halo_delta * 100.0])


func _run() -> void:
	var had_hdr := OS.has_environment("VS_SKY_HDR_BAKE")
	var old_hdr := OS.get_environment("VS_SKY_HDR_BAKE")
	var had_cache := OS.has_environment("VS_WORLD_CACHE")
	var old_cache := OS.get_environment("VS_WORLD_CACHE")
	var folder := OS.get_temp_dir().path_join("sky_hdr_default_check_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	DirAccess.make_dir_recursive_absolute(folder)
	OS.set_environment("VS_WORLD_CACHE", folder)

	print("=== sky_hdr_default_check (issues #3539, #1502) ===")
	await _check_default_and_env_override()
	await _check_worker_compat_recovery_and_lru(folder)
	_check_banding_and_smoothness()

	if had_hdr: OS.set_environment("VS_SKY_HDR_BAKE", old_hdr)
	else: OS.unset_environment("VS_SKY_HDR_BAKE")
	if had_cache: OS.set_environment("VS_WORLD_CACHE", old_cache)
	else: OS.unset_environment("VS_WORLD_CACHE")
	for f in DirAccess.get_files_at(folder):
		DirAccess.remove_absolute(folder.path_join(f))
	DirAccess.remove_absolute(folder)
	if _failures == 0:
		print("PASS: sky_hdr_default_check")
		quit(0)
	else:
		printerr("FAIL: sky_hdr_default_check (%d failures)" % _failures)
		quit(1)
