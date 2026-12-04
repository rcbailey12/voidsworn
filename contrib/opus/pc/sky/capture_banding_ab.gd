extends SceneTree
# Standalone before/after #1502 sky banding capture running on BOTH BEFORE_SHA (base) and AFTER_SHA (candidate).
# Captures actual base world_sky.gd (legacy acos(dot), no use_debanding, RGBA8 bake) vs
# actual candidate world_sky.gd (safe_ang(), use_debanding, RGBA16F bake when VS_SKY_HDR_BAKE=1).
# Usage:
#   godot --path <checkout>/godot --rendering-method forward_plus --disable-vsync --windowed --resolution 1920x1080 \
#     --script <abs_path>/capture_banding_ab.gd -- --out DIR --prefix before|after_8bit|after

const BATTLE := preload("res://scenes/battle/battle.tscn")
const API := preload("res://rules/battle_api.gd")
const BL := preload("res://world/board_look.gd")
const WORLD := preload("res://world/world.gd")
const LOOK := preload("res://render/look.gd")
const BAKER := preload("res://world/world_bake.gd")

var out := ""
var prefix := "after"
var quality := "max"
var started := 0
var failed := false


func _init() -> void:
	started = Time.get_ticks_msec()
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _process(_delta: float) -> bool:
	if Time.get_ticks_msec() - started > 900000:
		printerr("capture_banding_ab: timeout")
		quit(1)
	return false


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _capture_img(settle := 16) -> Image:
	await _frames(settle)
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _aim_free(b, eye: Vector3, target: Vector3, fov_deg := 45.0) -> Dictionary:
	b.cam.set_process(false)
	b.cam.look_at_from_position(eye, target, Vector3.UP)
	b.cam.fov = fov_deg
	var fwd: Vector3 = -b.cam.global_basis.z
	RenderingServer.global_shader_parameter_set(&"cam_eye", b.cam.global_position)
	RenderingServer.global_shader_parameter_set(&"cam_fwd", fwd)
	RenderingServer.global_shader_parameter_set(&"cam_near", b.cam.near)
	return {"eye": b.cam.global_position, "fwd": fwd}


func _assert_free_pose(b, expected: Dictionary, tag: String) -> void:
	var eye_err: float = b.cam.global_position.distance_to(expected["eye"] as Vector3)
	var fwd_dot: float = (-b.cam.global_basis.z).dot(expected["fwd"] as Vector3)
	if eye_err > 0.05 or fwd_dot < 0.999:
		printerr("capture_banding_ab: FAIL camera drifted during %s" % tag)
		failed = true


func _dark_gradient_stats(img: Image, sample_step := 2, gamma_decode := false) -> Dictionary:
	if img == null or img.is_empty():
		return {"unique_dark_levels": 0, "mean_luminance": null, "max_adjacent_step": 0.0, "coarse_steps_ge_0025": 0}
	var w := img.get_width()
	var h := img.get_height()
	var buckets := {}
	var lum_sum := 0.0
	var lum_n := 0
	var max_step := 0.0
	var step_count := 0
	for y in range(0, h, sample_step):
		var prev_l := -1.0
		for x in range(0, w, sample_step):
			var c := img.get_pixel(x, y)
			var r := pow(maxf(c.r, 0.0), 2.2) if gamma_decode else c.r
			var g := pow(maxf(c.g, 0.0), 2.2) if gamma_decode else c.g
			var bl := pow(maxf(c.b, 0.0), 2.2) if gamma_decode else c.b
			var l := r * 0.2126 + g * 0.7152 + bl * 0.0722
			lum_sum += l
			lum_n += 1
			if l >= 0.004 and l <= 0.18:
				var q := int(round(l * 4096.0))
				buckets[q] = true
				if prev_l >= 0.004 and prev_l <= 0.18:
					var dl := absf(l - prev_l)
					if dl > max_step: max_step = dl
					if dl >= 0.0025: step_count += 1
			prev_l = l
	return {
		"unique_dark_levels": buckets.size(),
		"mean_luminance": snappedf(lum_sum / maxf(1.0, float(lum_n)), 0.00001),
		"max_adjacent_step": snappedf(max_step, 0.0001),
		"coarse_steps_ge_0025": step_count,
	}


func _radial_halo_stats(img: Image) -> Dictionary:
	# Sample radial luminance profile outward from sun center (r=12..220 px) averaged over 16 directions.
	if img == null or img.is_empty():
		return {"unique_radial_levels": 0, "max_radial_step": 0.0, "plateau_runs": 0, "mean_halo_luminance": 0.0}
	var cx := float(img.get_width()) * 0.5
	var cy := float(img.get_height()) * 0.5
	var max_r := mini(220, mini(img.get_width(), img.get_height()) / 2 - 4)
	var levels := {}
	var max_step := 0.0
	var plateaus := 0
	var lum_sum := 0.0
	var n := 0
	var prev_l := -1.0
	var same_run := 0
	for r in range(12, max_r):
		var ring_l := 0.0
		for k in 16:
			var ang := float(k) * (TAU / 16.0)
			var x := clampi(int(round(cx + cos(ang) * float(r))), 0, img.get_width() - 1)
			var y := clampi(int(round(cy + sin(ang) * float(r))), 0, img.get_height() - 1)
			var c := img.get_pixel(x, y)
			ring_l += c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
		ring_l /= 16.0
		lum_sum += ring_l
		n += 1
		var q := int(round(ring_l * 4096.0))
		levels[q] = true
		if prev_l >= 0.0:
			var dl := absf(ring_l - prev_l)
			if dl > max_step: max_step = dl
			if dl < 0.00025:
				same_run += 1
				if same_run == 2:
					plateaus += 1
			else:
				same_run = 0
		prev_l = ring_l
	return {
		"unique_radial_levels": levels.size(),
		"max_radial_step": snappedf(max_step, 0.0001),
		"plateau_runs": plateaus,
		"mean_halo_luminance": snappedf(lum_sum / maxf(1.0, float(n)), 0.00001),
	}


func _spawn_battle(seed_v: int, biome: Dictionary, fac: String) -> Node:
	var sc := {"seed": seed_v, "sector": 2, "admiral": "vex",
		"fleet": ["penitent", "harrow", "warden", "warden"],
		"enemies": ["d_harvester", "d_jackal"], "fac": fac, "obj": "rout", "shape": "open", "map": "storm",
		"dep": "line", "kind": "battle", "node": 7}
	var b = BATTLE.instantiate()
	b.external = true
	b.args["no-tips"] = true
	b.args["quality"] = quality
	var api = API.new()
	if api.load_rules() != "":
		return null
	api.new_battle_scenario(sc, seed_v)
	api.R.B["biome"] = biome.duplicate()
	root.add_child(b)
	b.tips_off = true
	b.battle_cfg = sc
	b.begin_with(api)
	var t0 := Time.get_ticks_msec()
	while b.warming or b.busy or b.world.pending_bakes > 0:
		if Time.get_ticks_msec() - t0 > 600000:
			printerr("capture_banding_ab: battle warm-up timed out")
			b.queue_free()
			return null
		await process_frame
	b.hud.visible = false
	b.cam.input_enabled = false
	b.cam.screen_shift = 0.0
	for v in b.views.values(): v.visible = false
	if b.board != null: b.board.visible = false
	if b.gfx != null:
		b.gfx.manual = true
		b.gfx.set_process(false)
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
	return b


func _valid_stats(stats: Dictionary, mean_key: String, levels_key: String) -> bool:
	var mean: Variant = stats.get(mean_key)
	return mean is float and is_finite(mean) and mean > 0.0 and int(stats.get(levels_key, 0)) > 0


func _run() -> void:
	var argv := OS.get_cmdline_user_args()
	for i in argv.size() - 1:
		match argv[i]:
			"--out": out = argv[i + 1]
			"--prefix": prefix = argv[i + 1]
			"--quality": quality = argv[i + 1]
	if out == "" or prefix not in ["before", "after", "after_8bit"] or DisplayServer.get_name() == "headless":
		printerr("capture_banding_ab: requires a real renderer, --out and a before/after/after_8bit prefix")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(out)
	root.mode = Window.MODE_WINDOWED
	root.size = Vector2i(1920, 1080)
	root.content_scale_size = Vector2i(1920, 1080)
	BL.set_look("cine", false)
	await _frames(4)

	var views := [
		["nebula_storm", {"rock": "ice", "planet": 2}, "voidsworn", 1502],
		["deep_storm", {"rock": "carbon", "planet": 6}, "deathless", 1503],
	]
	var report := {
		"prefix": prefix,
		"planned_views": ["nebula_storm", "deep_storm"],
		"renderer": RenderingServer.get_current_rendering_method(),
		"hdr_env": OS.get_environment("VS_SKY_HDR_BAKE"),
		"views": {},
	}
	for vcfg in views:
		var vname: String = vcfg[0]
		var b = await _spawn_battle(int(vcfg[3]), vcfg[1], String(vcfg[2]))
		if b == null:
			quit(1)
			return
		var aim_gas := (Basis(Vector3.UP, b.world._yaw) * (b.world.setting["feature"] as Vector3)).normalized()
		# Both pins use the legacy halo for this comparison. Aim at its actual bound ray.
		var sky_mat: ShaderMaterial = b.env.sky.sky_material
		# Runs under both the before and after pins: read the bound shader ray directly, never a Look helper whose
		# signature differs between the trees (Artoo on PR 2746 at d1a6292c).
		var sun_raw = sky_mat.get_shader_parameter("sun_dir")
		var aim_sun: Vector3 = (sun_raw as Vector3).normalized() if sun_raw is Vector3 and not (sun_raw as Vector3).is_zero_approx() else Vector3(0.45, 0.7, 0.55).normalized()

		var gpose := _aim_free(b, Vector3(0, 600, 0), Vector3(0, 600, 0) + aim_gas * 100.0, 45.0)
		var img_gas := await _capture_img(16)
		_assert_free_pose(b, gpose, vname + "_gas_" + prefix)
		var gas_saved := preload("res://tools/picture_provenance.gd").save_png(img_gas, out.path_join("banding_%s_gas_%s.png" % [vname, prefix]), preload("res://tools/picture_provenance.gd").capture_stage(), true)

		var spose := _aim_free(b, Vector3(0, 600, 0), Vector3(0, 600, 0) + aim_sun * 100.0, 45.0)
		var img_sun := await _capture_img(16)
		_assert_free_pose(b, spose, vname + "_sun_" + prefix)
		var sun_saved := preload("res://tools/picture_provenance.gd").save_png(img_sun, out.path_join("banding_%s_sun_%s.png" % [vname, prefix]), preload("res://tools/picture_provenance.gd").capture_stage(), true)

		var baked_img: Image = null
		var fmt_id := -1
		var bytes := 0
		if b.world._sky_tex is ImageTexture:
			baked_img = (b.world._sky_tex as ImageTexture).get_image()
			if baked_img != null:
				fmt_id = baked_img.get_format()
				bytes = baked_img.get_data().size()

		var expect_fmt := Image.FORMAT_RGBAH if prefix == "after" else Image.FORMAT_RGBA8
		var baked_stats := _dark_gradient_stats(baked_img, 4, true)
		var gas_stats := _dark_gradient_stats(img_gas, 2, false)
		var halo_stats := _radial_halo_stats(img_sun)
		if failed or gas_saved != OK or sun_saved != OK or fmt_id != expect_fmt or bytes <= 0 \
				or not _valid_stats(baked_stats, "mean_luminance", "unique_dark_levels") \
				or not _valid_stats(gas_stats, "mean_luminance", "unique_dark_levels") \
				or not _valid_stats(halo_stats, "mean_halo_luminance", "unique_radial_levels"):
			printerr("capture_banding_ab: invalid %s %s capture (bake format %d, expected %d; bytes %d)"
				% [prefix, vname, fmt_id, expect_fmt, bytes])
			quit(1)
			return
		report["views"][vname] = {
			"baked_present": baked_img != null and not baked_img.is_empty(),
			"baked_format": fmt_id,
			"is_rgbah": fmt_id == Image.FORMAT_RGBAH,
			"baked_bytes": bytes,
			"baked_mib": snappedf(float(bytes) / (1024.0 * 1024.0), 0.01),
			"baked_dark_stats": baked_stats,
			"screen_gas_stats": gas_stats,
			"screen_sun_halo_stats": halo_stats,
		}
		b.queue_free()
		await _frames(6)

	var f := FileAccess.open(out.path_join("banding_%s_metrics.json" % prefix), FileAccess.WRITE)
	if f == null or not f.store_string(JSON.stringify(report, "  ") + "\n"):
		printerr("capture_banding_ab: could not write metrics")
		quit(1)
		return
	f.close()
	WORLD.clear_static()
	BAKER.clear_static()
	print("BANDING_AB_DONE prefix=%s" % prefix)
	quit(0)
