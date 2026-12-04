extends SceneTree
# Issue 1272 (stop-kind mode) and Issue 2662 (R512/R517 run 1 look-dev preview mode).
# Stop mode (unchanged):
#   godot --path godot --resolution 1280x720 --script res://world/stop_sky_shots.gd -- --out DIR --stop-kind plain|rival|boss|salvage
# Look-dev mode (issue 2662):
#   godot --path godot --rendering-method forward_plus --resolution 3840x2160 --script res://world/stop_sky_shots.gd -- \
#     --mode r512_lookdev --part heroes_4k|battle_1080|context_1080|banding|timing|map_podium --out DIR --res 3840x2160
# VS_SHEET_HIDE_SHIPS=1 hides ship views (cloud copies have no built hulls).

const BATTLE := preload("res://scenes/battle/battle.tscn")
const API := preload("res://rules/battle_api.gd")
const BL := preload("res://world/board_look.gd")
const WORLD := preload("res://world/world.gd")
const SKY := preload("res://world/world_sky.gd")
const LOOK := preload("res://render/look.gd")
const HS := preload("res://world/sky/hollow_sun_shader.gd")
const BAKER := preload("res://world/world_bake.gd")
const MAIN := preload("res://main/main.gd")
const MAP_SYS := preload("res://ui/campaign/map3d_system.gd")
const CAMERA_RIG := preload("res://render/camera_rig.gd")

var out := "user://stop_sky"
var stop := "plain"
var mode := "stop"
var part := "battle_1080"
var res := Vector2i(1280, 720)
var quality := "max"
var started := 0
var _capture_failed := false

const RADIANCE_HOLD_FRAMES := 24
const SPREAD_SEEDS := [2662, 2663, 2664]
const SEEDED_SIZE_SHOTS := [[2662, 26.0], [2664, 60.0], [2660, 170.0]]
const STB_PINPOINT_MIN := 275
const STAR_MEASURE_SIZE := Vector2i(520, 420) # Native pixels before the appended provenance footer.
const STB_PINPOINT_MAX := 525


func _init() -> void:
	started = Time.get_ticks_msec()
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _process(_delta: float) -> bool:
	if Time.get_ticks_msec() - started > 1500000:
		printerr("stop_sky_shots: timeout")
		quit(1)
	return false


func _parse_res(text: String) -> Vector2i:
	var sp := text.to_lower().split("x")
	if sp.size() == 2 and sp[0].is_valid_int() and sp[1].is_valid_int():
		return Vector2i(int(sp[0]), int(sp[1]))
	return Vector2i(1920, 1080)


func _run() -> void:
	var argv := OS.get_cmdline_user_args()
	for i in argv.size() - 1:
		match argv[i]:
			"--out": out = argv[i + 1]
			"--stop-kind": stop = argv[i + 1]
			"--mode": mode = argv[i + 1]
			"--part": part = argv[i + 1]
			"--res": res = _parse_res(argv[i + 1])
			"--quality": quality = argv[i + 1]
	if DisplayServer.get_name() != "headless" or mode != "r512_player":
		DirAccess.make_dir_recursive_absolute(out)
	if mode == "r512_player":
		await _part_player_1080()
		return
	if mode == "r512_lookdev":
		await _run_r512_lookdev()
		return
	await _run_stop_mode()


# ---------------------------------------------------------------- legacy stop-sky mode (issue 1272)

func _run_stop_mode() -> void:
	root.mode = Window.MODE_WINDOWED
	root.size = Vector2i(1280, 720)
	root.content_scale_size = Vector2i(1280, 720)
	BL.set_look("cine", false)
	var run := {"sector": 2, "map": {"fac": "hegemony", "region": "frontier", "biome": {"rock": "stone", "planet": 4},
		"cols": [[{"type": "battle"}], [{"type": "elite"}, {"type": "event"}], [{"type": "boss"}]]}}
	var fac := "corsair" if stop == "rival" else "hegemony"
	var enemies := ["c_raider", "c_raider", "c_raider"] if stop == "rival" else ["h_picket", "h_dominion", "h_picket"]
	var sc := {"seed": 1272, "sector": 2, "admiral": "vex", "fleet": ["penitent", "harrow", "warden", "warden"],
		"enemies": enemies, "fac": fac, "obj": "rout", "shape": "open", "map": "graveyard" if stop == "salvage" else "storm",
		"dep": "line", "kind": "boss" if stop == "boss" else "battle", "node": 7}
	var b = BATTLE.instantiate()
	b.external = true
	b.args["no-tips"] = true
	b.args["quality"] = "high"
	var api = API.new()
	if api.load_rules() != "":
		quit(1)
		return
	api.new_battle_scenario(sc, 1272)
	api.R.B["biome"] = run["map"]["biome"]
	api.R.B["cfg"]["node"] = 7
	b.args["sector_setting"] = WORLD.sector_setting(run)
	b.args["sky_stage"] = run.get("sector", 1)
	b.args["stop"] = MAIN.stop_of(api, run)
	root.add_child(b)
	b.tips_off = true
	b.battle_cfg = sc
	b.begin_with(api)
	var t0 := Time.get_ticks_msec()
	while b.warming or b.busy:
		if Time.get_ticks_msec() - t0 > 600000:
			quit(1)
			return
		await process_frame
	b.hud.visible = false
	b.cam.input_enabled = false
	b.cam.screen_shift = 0.0
	if OS.get_environment("VS_SHEET_HIDE_SHIPS") == "1":
		for v in b.views.values(): v.visible = false
	for shot in [[420.0, b.world._center], [170.0, b.world._center]]:
		b.cam.r = shot[0]
		b.cam.t = shot[1]
		b.cam.snap()
		for i in 40: await process_frame
		await RenderingServer.frame_post_draw
		var name := "stop_%s_c%d.png" % [stop, int(shot[0])]
		preload("res://tools/picture_provenance.gd").save_png(root.get_texture().get_image(), out.path_join(name), preload("res://tools/picture_provenance.gd").capture_stage())
		print("stop sky: ", name, " mood=", b.world.setting.get("mood", "?"), " frame=", b.world.setting.get("frame_scale", "?"), " planet=", b.world.setting.get("planet_i", "?"))
	quit(0)


# ---------------------------------------------------------------- issue 2662 R512/R517 look-dev capture mode

func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _wait_battle(b) -> bool:
	var t0 := Time.get_ticks_msec()
	while b.warming or b.busy or (b.world != null and b.world.pending_bakes > 0):
		if Time.get_ticks_msec() - t0 > 600000:
			printerr("r512_lookdev: battle warm-up timed out")
			return false
		await process_frame
	return true


func _wait_baker_idle(baker: Node, timeout_ms := 20000) -> void:
	if baker == null: return
	var t0 := Time.get_ticks_msec()
	while baker.busy_status()["busy"] and Time.get_ticks_msec() - t0 < timeout_ms:
		await process_frame


func _aim_free(b, eye: Vector3, target: Vector3, fov_deg := 45.0) -> Dictionary:
	# Stop CameraRig._process from calling _apply() and snapping the camera back to orbit pose during frame waits.
	b.cam.set_process(false)
	b.cam.h_offset = 0.0
	b.cam.v_offset = 0.0
	b.cam.look_at_from_position(eye, target, Vector3.UP)
	b.cam.fov = fov_deg
	var fwd: Vector3 = -b.cam.global_basis.z
	RenderingServer.global_shader_parameter_set(&"cam_eye", b.cam.global_position)
	RenderingServer.global_shader_parameter_set(&"cam_fwd", fwd)
	RenderingServer.global_shader_parameter_set(&"cam_near", b.cam.near)
	return {"eye": b.cam.global_position, "fwd": fwd}


static func _aim_default(b, cam_r: float) -> void:
	b.cam.set_process(true)
	b.cam.reset_view()
	b.cam.r = b.cam.clamp_zoom_radius(cam_r)
	b.cam.snap()


static func _player_pose(cam, pose: Dictionary) -> bool:
	var target: Vector3 = pose["t"]
	return (pose["b"] >= CAMERA_RIG.MIN_ORBIT_PITCH and pose["b"] <= CAMERA_RIG.MAX_ORBIT_PITCH
		and pose["r"] == cam.clamp_zoom_radius(pose["r"]) and is_equal_approx(target.y, cam.home.y)
		and target == cam.clamp_pan_target(target))


static func _pose_receipt(pose: Dictionary) -> Dictionary:
	var target: Vector3 = pose["t"]
	return {"yaw": pose["a"], "pitch": pose["b"], "zoom": pose["r"], "target": [target.x, target.y, target.z]}


func _assert_free_pose(b, expected: Dictionary, tag: String) -> void:
	var eye_err: float = b.cam.global_position.distance_to(expected["eye"] as Vector3)
	var fwd_dot: float = (-b.cam.global_basis.z).dot(expected["fwd"] as Vector3)
	if eye_err > 0.05 or fwd_dot < 0.999:
		printerr("r512_lookdev: FAIL free camera drifted during %s (eye_err=%.4f fwd_dot=%.6f)" % [tag, eye_err, fwd_dot])
		_capture_failed = true
		quit(1)


func _set_fx_clock_frozen(b, frozen: bool) -> void:
	# BattleFX._process writes global scene_t every frame unless manual=true / process disabled.
	if b.gfx != null:
		b.gfx.manual = frozen
		b.gfx.set_process(not frozen)


static func _preview_scenario(seed_v: int, fac: String, enemies: Array, map_name: String) -> Dictionary:
	return {"seed": seed_v, "sector": 2, "admiral": "vex",
		"fleet": ["penitent", "harrow", "warden", "warden"],
		"enemies": enemies, "fac": fac, "obj": "rout", "shape": "open", "map": map_name,
		"dep": "line", "kind": "battle", "node": 7}


func _spawn_battle(seed_v: int, biome: Dictionary, fac: String, enemies: Array, map_name: String,
		q: String, legacy_control := false) -> Node:
	var sc := _preview_scenario(seed_v, fac, enemies, map_name)
	var b = BATTLE.instantiate()
	b.external = true
	b.args["no-tips"] = true
	b.args["quality"] = q
	if legacy_control:
		b.args["legacy-sky-control"] = true
	var api = API.new()
	if api.load_rules() != "":
		return null
	api.new_battle_scenario(sc, seed_v)
	api.R.B["biome"] = biome.duplicate()
	root.add_child(b)
	b.tips_off = true
	b.battle_cfg = sc
	b.begin_with(api)
	if not await _wait_battle(b):
		b.queue_free()
		return null
	b.cam.input_enabled = false
	b.cam.screen_shift = 0.0
	# Let the opening Round 1 splash finish. Leave the actual battle HUD and plates on.
	if mode == "r512_lookdev":
		await create_timer(1.25).timeout
	if OS.get_environment("VS_SHEET_HIDE_SHIPS") == "1":
		for v in b.views.values(): v.visible = false
	return b


func _capture_img(settle := 18) -> Image:
	await _frames(settle)
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _save_shot(img: Image, filename: String, footer := true) -> void:
	var path := out.path_join(filename)
	var err := preload("res://tools/picture_provenance.gd").save_png(img, path, preload("res://tools/picture_provenance.gd").capture_stage(), footer)
	if err != OK:
		printerr("r512_lookdev: FAILED to save ", path)
		_capture_failed = true
		quit(1)
		return
	print("r512_lookdev: saved ", filename, " (%dx%d)" % [img.get_width(), img.get_height()])


func _crop_center(img: Image, w: int, h: int) -> Image:
	var x0 := clampi((img.get_width() - w) / 2, 0, maxi(0, img.get_width() - w))
	var y0 := clampi((img.get_height() - h) / 2, 0, maxi(0, img.get_height() - h))
	return img.get_region(Rect2i(x0, y0, mini(w, img.get_width()), mini(h, img.get_height())))


func _write_json(filename: String, data: Dictionary) -> void:
	var f := FileAccess.open(out.path_join(filename), FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(data, "  ") + "\n")
		f.close()


func _image_diff_stats(a: Image, b_img: Image, circle_radius_frac := 0.0) -> Dictionary:
	var w := mini(a.get_width(), b_img.get_width())
	var h := mini(a.get_height(), b_img.get_height())
	var cx := float(w) * 0.5
	var cy := float(h) * 0.5
	var rmax := minf(cx, cy) * circle_radius_frac
	var r2_max := rmax * rmax
	var max_diff := 0.0
	var sum_diff := 0.0
	var changed_px := 0
	var n := 0
	for y in h:
		for x in w:
			if circle_radius_frac > 0.0:
				var dx := float(x) + 0.5 - cx
				var dy := float(y) + 0.5 - cy
				if dx * dx + dy * dy > r2_max:
					continue
			var ca := a.get_pixel(x, y)
			var cb := b_img.get_pixel(x, y)
			var d := maxf(absf(ca.r - cb.r), maxf(absf(ca.g - cb.g), absf(ca.b - cb.b)))
			if d > max_diff: max_diff = d
			sum_diff += d
			if d > (1.5 / 255.0): changed_px += 1
			n += 1
	return {
		"samples": n,
		"max_diff": snappedf(max_diff, 0.0001),
		"mean_diff": snappedf(sum_diff / maxf(1.0, float(n)), 0.00001),
		"changed_pixels": changed_px,
	}


func _dark_gradient_stats(img: Image, sample_step := 2) -> Dictionary:
	# Measure distinct quantized luminance levels and adjacent step jumps in dark nebula/halo gradient [0.004..0.18].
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
			var l := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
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


static func _luma(c: Color) -> float:
	return c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722


static func _count_star_pinpoints(img: Image) -> int:
	return _star_peaks(img)["pinpoints"]


static func _star_peaks(img: Image) -> Dictionary:
	# Strict peak and local prominence reject plateaus and the pale wings around a bright star.
	var count := 0
	var contrast := 0.0
	for y in range(2, img.get_height() - 2):
		for x in range(2, img.get_width() - 2):
			var l := _luma(img.get_pixel(x, y))
			if l <= 0.055: continue
			var peak := true
			var bg := 0.0
			for dy in range(-2, 3):
				for dx in range(-2, 3):
					var ring := maxi(absi(dx), absi(dy))
					if ring == 0: continue
					var neighbour := _luma(img.get_pixel(x + dx, y + dy))
					if ring == 1 and neighbour >= l:
						peak = false
						break
					if ring == 2: bg += neighbour
				if not peak: break
			var prominence := l - bg / 16.0
			if peak and prominence > 0.04:
				count += 1
				contrast += prominence
	return {"pinpoints": count, "peak_contrast": contrast}


static func _sky_crop_metrics(img: Image) -> Dictionary:
	if img == null or img.get_size() != STAR_MEASURE_SIZE:
		return {}
	var sum := 0.0
	for y in img.get_height():
		for x in img.get_width():
			sum += _luma(img.get_pixel(x, y))
	var metrics := _star_peaks(img)
	metrics["mean_luma"] = sum / float(STAR_MEASURE_SIZE.x * STAR_MEASURE_SIZE.y)
	return metrics


static func _meets_main_star_crop(main: Dictionary, candidate: Dictionary) -> bool:
	var count := int(main.get("pinpoints", 0))
	var contrast := float(main.get("peak_contrast", 0.0))
	return count > 0 and contrast > 0.0 \
		and int(candidate.get("pinpoints", 0)) >= count \
		and float(candidate.get("peak_contrast", 0.0)) >= contrast


func _run_r512_lookdev() -> void:
	root.mode = Window.MODE_WINDOWED
	root.size = res
	root.content_scale_size = res
	BL.set_look("cine", false)
	await _frames(4)
	match part:
		"heroes_4k": await _part_heroes_4k()
		"battle_1080": await _part_battle_1080()
		"spread_1080": await _part_spread_1080()
		"context_1080": await _part_spread_1080(true)
		"banding": await _part_banding()
		"timing": await _part_timing()
		"map_podium": await _part_map_podium()
		_:
			printerr("r512_lookdev: unknown --part ", part)
			quit(1)
			return
	WORLD.clear_static()
	BAKER.clear_static()
	if _capture_failed:
		quit(1)
		return
	print("SKY_R512_DONE part=%s res=%dx%d" % [part, res.x, res.y])
	quit(0)


func _part_player_1080() -> void:
	var headless := DisplayServer.get_name() == "headless"
	root.size = res
	root.content_scale_size = res
	for is_deadstar: bool in ([false, true] if headless else [false]):
		var scenario := _preview_scenario(2662, "deathless", ["d_harvester", "d_jackal", "d_scythe"], "storm")
		scenario["sector"] = 3 if is_deadstar else 1
		scenario["shape"] = "deadstar" if is_deadstar else "open"
		var b = BATTLE.instantiate()
		b.external = true
		root.add_child(b)
		b.start_scenario(scenario)
		if not await _wait_battle(b) or b.world == null or not b.world.has_player_sky() or b.world._sky_hdr_enabled():
			printerr("r512_player: ordinary Battle.start_scenario did not load the new RGBA8 sky")
			quit(1)
			return
		var live: ShaderMaterial = b.env.sky.sky_material
		if int(live.get_shader_parameter("hs_stage")) != scenario["sector"] \
				or not is_equal_approx(float(live.get_shader_parameter("hs_ang")), HS.sky_half_width(
					scenario["sector"], SKY.sun_size_scale(b.world._sky_seed))) \
				or b.world.has_node("DeadStar") != is_deadstar or float(live.get_shader_parameter("star_style")) != 1.0:
			printerr("r512_player: Sun stage, default size, tactical well or ST-B did not match ordinary launch")
			quit(1)
			return
		var material_sun: Vector3 = live.get_shader_parameter("hs_dir")
		var world_sun := Basis(Vector3.UP, b.world._yaw) * material_sun
		var reflection_sun: Variant = live.get_shader_parameter("reflection_sun_dir")
		var reflected := not LOOK.fleet_lighting_enabled() or \
			(reflection_sun is Vector3 and (reflection_sun as Vector3).is_equal_approx(world_sun))
		if not b.key_light.global_basis.z.is_equal_approx(world_sun) or not reflected:
			printerr("r512_player: visible Sun, key light and sky reflection must share a world direction")
			quit(1)
			return
		if not headless:
			await create_timer(1.25).timeout
			b.cam.input_enabled = false
			var seed_dirs: Dictionary = b.world._sky_landmarks
			var frames := {}
			# The heroes are deliberately too far apart to share a single battle view.
			for tag: String in ["hs", "gal"]:
				var dir: Vector3 = seed_dirs[tag + "_world"]
				var radius: Variant = seed_dirs["hs_extent"] if tag == "hs" else rad_to_deg(float(seed_dirs["gal_cone"]))
				if not _require_preview_hero(b, 170.0, b.cam.home, dir, radius).has_area():
					quit(1)
					return
				var player_frame := await _capture_img(24)
				var file := "player_default_%s_c170.png" % tag
				_save_shot(player_frame, file, true)
				if _capture_failed:
					return
				frames[tag] = {"file": file, "pose": _pose_receipt(b.cam.applied_pose()), "dir": [dir.x, dir.y, dir.z]}
			_write_json("player_default_1080.json", {"seed": 2662, "stage": 1, "sky_preview": false,
				"sky_hdr_bake": false, "frames": frames})
		print("r512_player: stage %d, player HS/P1/ST-B, tactical well=%s, no preview" % [scenario["sector"], str(is_deadstar)])
		b.queue_free()
		await _frames(4)
	WORLD.clear_static()
	BAKER.clear_static()
	print("SKY_R512_PLAYER_DONE")
	quit(0)


func _part_heroes_4k() -> void:
	# 4K native 1:1 hero crops: HS1..HS3, P1 2048/1024/512 A/B, ST-B before/after + pinpoint count,
	# gas detail before/after, motion t0/t10, Reduce Motion, Reduce Flashing, Low quality, and 3-frame orbit strip.
	var b = await _spawn_battle(2662, {"rock": "stone", "planet": 4}, "deathless",
		["d_harvester", "d_jackal", "d_scythe"], "storm", quality)
	if b == null:
		quit(1)
		return
	# Upgrade this preview battle's sky bake to RGBA16F (ordinary battles remain RGBA8 in Run 1).
	var bake_hdr: Dictionary = await b.world.rebake_sky_preview(true, "heroes4k")
	b.hud.visible = false
	for v in b.views.values(): v.visible = false
	if b.board != null: b.board.visible = false
	_set_fx_clock_frozen(b, true)
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)

	# Aim camera into clean open space with CameraRig._process disabled so pose holds across waits.
	var aim_dir := Vector3(0.18, 0.22, -0.958).normalized()
	var pose := _aim_free(b, Vector3(0, 600, 0), Vector3(0, 600, 0) + aim_dir * 100.0, 45.0)

	var meta := {
		"res": [res.x, res.y],
		"quality": quality,
		"renderer": RenderingServer.get_current_rendering_method(),
		"sky_bake_rgbah": bool(bake_hdr.get("is_rgbah", false)),
	}

	# Measure the same field in Sun radii as the original 420px brightness
	# reference. A fixed 420px crop now mostly measures the bright inner disc.
	var size_scale := SKY.sun_size_scale(b.world._sky_seed)
	var hero_crop := roundi(420.0 * size_scale)
	meta["hs_crop_scale"] = size_scale
	for st in [1, 2, 3]:
		var sun_cfg := {"stage": st, "companion": "", "star_style": "STB", "quality": quality,
			"gas_detail": true, "hs_dir_world": aim_dir, "animate_disc": false, "spin_offset": 0.0, "viewport_height": float(res.y)}
		b.world.apply_sky_preview(sun_cfg)
		var full := await _capture_img(16)
		_assert_free_pose(b, pose, "hs%d" % st)
		_save_shot(_crop_center(full, hero_crop, hero_crop), "hs%d_crop_4k.png" % st, true)
		if st == 3:
			_save_shot(_crop_center(full, 1140, 1140), "hs3_corona_4k.png", true)
			b.world.apply_sky_preview(sun_cfg.merged({"hs_fine_march": true}))
			var fine := await _capture_img(16)
			_assert_free_pose(b, pose, "hs3_fine_march")
			_save_shot(_crop_center(fine, hero_crop, hero_crop), "hs3_steps36_crop_4k.png", true)

	# Put the matched lens pair inside the same gas field, with the disc unchanged.
	var gas_dir := (Basis(Vector3.UP, b.world._yaw) * (b.world.setting["feature"] as Vector3)).normalized()
	var gas_pose := _aim_free(b, Vector3(0, 600, 0), Vector3(0, 600, 0) + gas_dir * 100.0, 45.0)
	for lens_on: bool in [false, true]:
		b.world.apply_sky_preview({"stage": 3, "star_style": "STB", "quality": quality,
			"hs_dir_world": gas_dir, "hs_lensing": lens_on, "animate_disc": false,
			"viewport_height": float(res.y)})
		var lens_img := await _capture_img(16)
		_assert_free_pose(b, gas_pose, "hs3_lens_" + str(lens_on))
		_save_shot(_crop_center(lens_img, 960, 760), "hs3_lens_%s_4k.png" % ("on" if lens_on else "off"), true)

	# Double the old 12-degree diagnostic FOV with the wider P1. Keep the whole
	# spiral and its dissolve inside the native crop, at the same pixels per arm.
	var galaxy_dir: Vector3 = _battle_dome(b)["gal_world"]
	var p1_pose := _aim_free(b, Vector3(0, 600, 0), Vector3(0, 600, 0) + galaxy_dir * 100.0, 24.0)
	for gres in [2048, 1024, 512]:
		b.world.apply_sky_preview({"stage": 0, "companion": "P1", "galaxy_res": gres, "star_style": "STB",
			"quality": quality, "gas_detail": true, "legacy_sun": false, "viewport_height": float(res.y)})
		var full := await _capture_img(14)
		_assert_free_pose(b, p1_pose, "p1_%d" % gres)
		_save_shot(_crop_center(full, 1800, 900), "p1_%d_crop_4k.png" % gres, true)

	# 3. Compare main's star layer and ST-B on the same 4K band and band-pole crops.
	var bn: Vector3 = b.world.setting["band_n"]
	var band_dir := (Basis(Vector3.UP, b.world._yaw) * bn.cross(Vector3(0.31, 0.0, 0.95)).normalized()).normalized()
	var sparse_dir := (Basis(Vector3.UP, b.world._yaw) * bn).normalized()
	for region_tag in [["band", band_dir], ["sparse", sparse_dir]]:
		var rname: String = region_tag[0]
		var rdir: Vector3 = region_tag[1]
		var rpose := _aim_free(b, Vector3(0, 600, 0), Vector3(0, 600, 0) + rdir * 100.0, 45.0)
		b.world.apply_sky_preview({"stage": 0, "companion": "", "star_style": "legacy", "quality": quality,
			"gas_detail": false, "legacy_sun": false, "viewport_height": float(res.y)})
		var img_before := await _capture_img(12)
		_assert_free_pose(b, rpose, "stars_before_" + rname)
		var before := _crop_center(img_before, STAR_MEASURE_SIZE.x, STAR_MEASURE_SIZE.y)
		meta["main_" + rname + "_crop"] = _sky_crop_metrics(before)
		_save_shot(before, "stars_before_%s_4k.png" % rname, true)
		b.world.apply_sky_preview({"stage": 0, "companion": "", "star_style": "STB", "quality": quality,
			"gas_detail": true, "legacy_sun": false, "viewport_height": float(res.y)})
		var img_after := await _capture_img(12)
		_assert_free_pose(b, rpose, "stars_after_" + rname)
		var crop := _crop_center(img_after, STAR_MEASURE_SIZE.x, STAR_MEASURE_SIZE.y)
		meta["stb_" + rname + "_crop"] = _sky_crop_metrics(crop)
		_save_shot(crop, "stars_after_%s_4k.png" % rname, true)
	var main_sparse: Dictionary = meta["main_sparse_crop"]
	var stb_sparse: Dictionary = meta["stb_sparse_crop"]
	var main_band: Dictionary = meta["main_band_crop"]
	var stb_band: Dictionary = meta["stb_band_crop"]
	if not _meets_main_star_crop(main_sparse, stb_sparse) or main_band.is_empty() or stb_band.is_empty() \
		or float(main_band["mean_luma"]) <= 0.0 or float(stb_band["mean_luma"]) < float(main_band["mean_luma"]):
		printerr("r512_lookdev: 4K sky fell below main. Main vs ST-B sparse: ", main_sparse, " vs ", stb_sparse,
			"; band: ", main_band, " vs ", stb_band)
		_capture_failed = true
		return

	# Count the ST-B accents alone without downsampling away subpixel points.
	var ipose := _aim_free(b, Vector3(0, 600, 0), Vector3(0, 600, 0) + band_dir * 100.0, 45.0)
	b.world.apply_sky_preview({"stage": 0, "companion": "", "star_style": "STB", "quality": quality,
		"gas_detail": false, "legacy_sun": false, "viewport_height": float(res.y)})
	var mat: ShaderMaterial = b.world._sky_mat
	var lamps: Variant = mat.get_shader_parameter("lamp")
	var has_pano: Variant = mat.get_shader_parameter("has_pano")
	var has_neb: Variant = mat.get_shader_parameter("has_neb")
	var camera: Camera3D = b.cam
	var cull_mask := camera.cull_mask
	mat.set_shader_parameter("has_pano", 0.0)
	mat.set_shader_parameter("has_neb", 0.0)
	mat.set_shader_parameter("star_backdrop", false)
	var dark_lamps := PackedVector4Array()
	dark_lamps.resize(6)
	mat.set_shader_parameter("lamp", dark_lamps)
	camera.cull_mask = 0
	var iso_img := await _capture_img(10)
	_assert_free_pose(b, ipose, "stars_isolated")
	var pinpoints := _count_star_pinpoints(iso_img)
	meta["stb_pinpoint_count_45deg"] = pinpoints
	camera.cull_mask = cull_mask
	mat.set_shader_parameter("lamp", lamps)
	mat.set_shader_parameter("has_pano", has_pano)
	mat.set_shader_parameter("has_neb", has_neb)
	mat.set_shader_parameter("star_backdrop", true)
	if pinpoints < STB_PINPOINT_MIN or pinpoints > STB_PINPOINT_MAX:
		printerr("r512_lookdev: isolated ST-B 45-degree count %d is outside %d..%d" % [
			pinpoints, STB_PINPOINT_MIN, STB_PINPOINT_MAX])
		_capture_failed = true
		quit(1)
		return

	# 4. Gas detail layer before vs after at 4K (aimed at the main bank)
	var feat_dir: Vector3 = _battle_dome(b)["bank_world"]
	var fpose := _aim_free(b, Vector3(0, 600, 0), Vector3(0, 600, 0) + feat_dir * 100.0, 45.0)
	b.world.apply_sky_preview({"stage": 0, "companion": "", "star_style": "STB", "quality": quality,
		"gas_detail": false, "viewport_height": float(res.y)})
	var g_off := await _capture_img(12)
	_assert_free_pose(b, fpose, "gas_off")
	_save_shot(_crop_center(g_off, 560, 420), "gas_detail_off_4k.png", true)
	b.world.apply_sky_preview({"stage": 0, "companion": "", "star_style": "STB", "quality": quality,
		"gas_detail": true, "viewport_height": float(res.y)})
	var g_on := await _capture_img(12)
	_assert_free_pose(b, fpose, "gas_on")
	_save_shot(_crop_center(g_on, 560, 420), "gas_detail_on_4k.png", true)

	# 5. Motion (t=0s vs t=10s shear), Reduce Motion (identical pair), Reduce Flashing, Low quality, and 3-frame orbit
	pose = _aim_free(b, Vector3(0, 600, 0), Vector3(0, 600, 0) + aim_dir * 100.0, 45.0)
	b.world.apply_sky_preview({"stage": 3, "companion": "", "star_style": "STB", "quality": quality,
		"gas_detail": true, "hs_dir_world": aim_dir, "animate_disc": true, "spin_offset": 0.0, "viewport_height": float(res.y)})
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
	var mt0 := _crop_center(await _capture_img(10), 420, 420)
	_assert_free_pose(b, pose, "motion_t0")
	_save_shot(mt0, "motion_t0_4k.png", true)
	RenderingServer.global_shader_parameter_set(&"scene_t", 10.0)
	var mt10 := _crop_center(await _capture_img(10), 420, 420)
	_assert_free_pose(b, pose, "motion_t10")
	_save_shot(mt10, "motion_t10_4k.png", true)
	var motion_diff := _image_diff_stats(mt0, mt10)
	meta["motion_t0_vs_t10_diff"] = motion_diff

	# Reduce Motion pair (must be bit-identical across t=0s and t=10s with FX clock frozen!)
	b.world.apply_sky_preview({"stage": 3, "companion": "", "star_style": "STB", "quality": quality,
		"gas_detail": true, "hs_dir_world": aim_dir, "reduce_motion": true, "viewport_height": float(res.y)})
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
	var rm0 := _crop_center(await _capture_img(10), 420, 420)
	_assert_free_pose(b, pose, "reduce_motion_t0")
	_save_shot(rm0, "reduce_motion_t0_4k.png", true)
	RenderingServer.global_shader_parameter_set(&"scene_t", 10.0)
	var rm10 := _crop_center(await _capture_img(10), 420, 420)
	_assert_free_pose(b, pose, "reduce_motion_t10")
	_save_shot(rm10, "reduce_motion_t10_4k.png", true)
	meta["reduce_motion_identical"] = rm0.get_data() == rm10.get_data()
	meta["reduce_motion_diff"] = _image_diff_stats(rm0, rm10)
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)

	# Reduce Flashing & Low quality
	b.world.apply_sky_preview({"stage": 3, "companion": "", "star_style": "STB", "quality": quality,
		"gas_detail": true, "hs_dir_world": aim_dir, "reduce_flashing": true, "viewport_height": float(res.y)})
	var rf_img := await _capture_img(10)
	_assert_free_pose(b, pose, "reduce_flashing")
	_save_shot(_crop_center(rf_img, 420, 420), "reduce_flashing_4k.png", true)
	b.world.apply_sky_preview({"stage": 3, "companion": "", "star_style": "STB", "quality": "low",
		"gas_detail": false, "hs_dir_world": aim_dir, "viewport_height": float(res.y)})
	var lq_img := await _capture_img(10)
	_assert_free_pose(b, pose, "low_quality")
	_save_shot(_crop_center(lq_img, 420, 420), "low_quality_4k.png", true)

	# 3-frame slow orbit across longitude / off-axis margin (checks zero seam / zero shimmer / zero star leakage)
	b.world.apply_sky_preview({"stage": 3, "companion": "P1", "galaxy_res": 2048, "star_style": "STB",
		"quality": quality, "gas_detail": true, "hs_dir_world": aim_dir,
		"animate_disc": false, "viewport_height": float(res.y)})
	for k in 3:
		var odir := (Basis(Vector3.UP, deg_to_rad(-8.0 + float(k) * 8.0)) * aim_dir).normalized()
		var opose := _aim_free(b, Vector3(0, 600, 0), Vector3(0, 600, 0) + odir * 100.0, 45.0)
		var oimg := await _capture_img(10)
		_assert_free_pose(b, opose, "orbit_%d" % k)
		# Show the whole Sun cone off axis. Sheet G has the separate P1 and nebula bearings.
		_save_shot(_crop_center(oimg, 2200, 850), "orbit_%d_4k.png" % k, true)

	_write_json("heroes_4k_meta.json", meta)
	b.queue_free()
	await _frames(4)


func _sphere_mean_rgb(img: Image, circle_radius_frac := 0.32) -> Vector3:
	var w := img.get_width()
	var h := img.get_height()
	var cx := float(w) * 0.5
	var cy := float(h) * 0.5
	var rmax := minf(cx, cy) * circle_radius_frac
	var r2_max := rmax * rmax
	var acc := Vector3.ZERO
	var n := 0
	for y in h:
		for x in w:
			var dx := float(x) + 0.5 - cx
			var dy := float(y) + 0.5 - cy
			if dx * dx + dy * dy > r2_max:
				continue
			var c := img.get_pixel(x, y)
			acc += Vector3(c.r, c.g, c.b)
			n += 1
	return acc / maxf(1.0, float(n))


func _radial_halo_stats(img: Image) -> Dictionary:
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
		levels[int(round(ring_l * 4096.0))] = true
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


static func _shear_passed(frames: int, held: int, refreshes: int, control: bool) -> bool:
	return frames >= 60 and held >= RADIANCE_HOLD_FRAMES and refreshes == 0 and control


func _measure_real_cubemap_shear(b, tag: String, inject_late_dirty := false) -> Dictionary:
	# Read the actual sky's incremental radiance through the same mirror every frame.
	var mat: ShaderMaterial = b.world._sky_mat
	if mat == null:
		return {"tag": tag, "instrumented_real_sky_shader": false, "frames_checked": 0,
			"hold_frames_checked": 0, "cubemap_refreshes": -1, "positive_control_fired": false, "passed": false}
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
	mat.set_shader_parameter("cubemap_probe_encode", 1.0)
	mat.set_shader_parameter("cubemap_probe_rev", 0.0)
	var img0 := _crop_center(await _capture_img(RADIANCE_HOLD_FRAMES), 420, 420)
	var rgb0 := _sphere_mean_rgb(img0, 0.30)
	var r0 := rgb0.x
	var refreshes := 0
	var prev_r := r0
	var max_r_delta := 0.0
	var before_hold := 0
	const SHEAR_FRAMES := 60
	for f in SHEAR_FRAMES + RADIANCE_HOLD_FRAMES:
		if f < SHEAR_FRAMES:
			RenderingServer.global_shader_parameter_set(&"scene_t", float(f + 1) * (10.0 / SHEAR_FRAMES))
		elif f == SHEAR_FRAMES:
			before_hold = refreshes
			# Negative test only. Dirty after the last shear sample while the clock is still at 10.
			if inject_late_dirty:
				mat.set_shader_parameter("cubemap_probe_rev", -1.0)
		await process_frame
		await RenderingServer.frame_post_draw
		var cur_r := _sphere_mean_rgb(_crop_center(root.get_texture().get_image(), 420, 420), 0.30).x
		max_r_delta = maxf(max_r_delta, absf(cur_r - r0))
		if absf(cur_r - prev_r) > 0.015:
			refreshes += 1
			prev_r = cur_r
	# Independent positive control has its own larger red value. Compare with the final held value
	# so a pre-control refresh cannot masquerade as the control.
	mat.set_shader_parameter("cubemap_probe_rev", 1.0)
	var img_dirty := _crop_center(await _capture_img(RADIANCE_HOLD_FRAMES), 420, 420)
	var r_dirty := _sphere_mean_rgb(img_dirty, 0.30).x
	var ctrl_ok := r_dirty - prev_r > 0.15
	mat.set_shader_parameter("cubemap_probe_encode", 0.0)
	mat.set_shader_parameter("cubemap_probe_rev", 0.0)
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
	await _frames(8)
	return {
		"tag": tag,
		"instrumented_real_sky_shader": true,
		"frames_checked": SHEAR_FRAMES,
		"hold_frames_checked": RADIANCE_HOLD_FRAMES,
		"refreshes_before_hold": before_hold,
		"cubemap_refreshes": refreshes,
		"r_t0": snappedf(r0, 0.0001),
		"r_after_hold": snappedf(prev_r, 0.0001),
		"max_r_delta_during_shear_and_hold": snappedf(max_r_delta, 0.0001),
		"real_pass_lum_g": snappedf(rgb0.y, 0.0001),
		"r_after_dirty": snappedf(r_dirty, 0.0001),
		"positive_control_fired": ctrl_ok,
		"late_dirty_injected": inject_late_dirty,
		"passed": _shear_passed(SHEAR_FRAMES, RADIANCE_HOLD_FRAMES, refreshes, ctrl_ok),
	}


func _hold_reflection_probe_key(b, ray: Vector3) -> void:
	# Isolate the landmark in the cubemap, not changes in direct light or the fleet gradient.
	LOOK.aim_key(b.key_light, ray)
	if LOOK.fleet_lighting_enabled():
		b.world._sky_mat.set_shader_parameter("reflection_sun_dir", LOOK.sun_direction(ray))


func _capture_radiance_probe(b) -> Dictionary:
	# Real GPU radiance cubemap probe using a chrome mirror sphere reflecting only the sky radiance cubemap:
	#   (a) isolates Hollow Sun alone (stage=3, companion="") -> presence + 60-frame every-frame instrumented refresh count
	#   (b) isolates P1 Galaxy alone (stage=0, companion="P1") -> presence + 60-frame every-frame instrumented refresh count
	#   (c) confirms visual stability across 60 frames of disc shear with both landmarks active.
	for v in b.views.values(): v.visible = false
	if b.board != null: b.board.visible = false
	_set_fx_clock_frozen(b, true)
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)

	var probe_pos := Vector3(0.0, 900.0, 0.0)
	var cam_pos := probe_pos + Vector3(0.0, 0.0, 12.0)
	var probe := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 2.6
	sm.height = 5.2
	sm.radial_segments = 64
	sm.rings = 32
	probe.mesh = sm
	var pm := StandardMaterial3D.new()
	pm.albedo_color = Color(1.0, 1.0, 1.0)
	pm.metallic = 1.0
	pm.roughness = 0.02
	probe.material_override = pm
	probe.position = probe_pos
	probe.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	b.world.add_child(probe)

	var ppose := _aim_free(b, cam_pos, probe_pos, 42.0)
	var reflect_dir := Vector3(0.08, 0.06, 0.995).normalized()

	# 1. Baseline: both landmarks OFF
	b.world.apply_sky_preview({"stage": 0, "companion": "", "star_style": "STB", "quality": quality,
		"gas_detail": true, "gal_dir_world": reflect_dir, "viewport_height": float(res.y)})
	_hold_reflection_probe_key(b, reflect_dir)
	var img_off := _crop_center(await _capture_img(24), 420, 420)
	_assert_free_pose(b, ppose, "radiance_off")
	_save_shot(img_off, "radiance_probe_off.png", true)

	# 2. Isolated Hollow Sun ONLY (companion=""): beauty reflection + real AT_CUBEMAP_PASS 60-frame refresh count
	b.world.apply_sky_preview({"stage": 3, "companion": "", "star_style": "STB", "quality": quality,
		"gas_detail": true, "hs_dir_world": reflect_dir,
		"animate_disc": true, "viewport_height": float(res.y)})
	_hold_reflection_probe_key(b, reflect_dir)
	var img_sun_only := _crop_center(await _capture_img(24), 420, 420)
	_assert_free_pose(b, ppose, "radiance_sun_only")
	_save_shot(img_sun_only, "radiance_probe_sun_only.png", true)
	var sun_only_shear := await _measure_real_cubemap_shear(b, "sun_only_shear")
	_assert_free_pose(b, ppose, "radiance_sun_only_shear")

	# 3. Isolated P1 Galaxy ONLY (stage=0): beauty reflection + real AT_CUBEMAP_PASS 60-frame refresh count
	b.world.apply_sky_preview({"stage": 0, "companion": "P1", "galaxy_res": 2048, "star_style": "STB",
		"quality": quality, "gas_detail": true, "gal_dir_world": reflect_dir, "gal_width_deg": 8.0,
		"gal_roll_deg": -8.0, "viewport_height": float(res.y)})
	_hold_reflection_probe_key(b, reflect_dir)
	var img_gal_only := _crop_center(await _capture_img(24), 420, 420)
	_assert_free_pose(b, ppose, "radiance_gal_only")
	_save_shot(img_gal_only, "radiance_probe_gal_only.png", true)
	var gal_only_shear := await _measure_real_cubemap_shear(b, "gal_only_shear")
	_assert_free_pose(b, ppose, "radiance_gal_only_shear")
	var late_dirty := await _measure_real_cubemap_shear(b, "late_dirty_negative", true)
	_assert_free_pose(b, ppose, "radiance_late_dirty")

	# 4. Both landmarks ON + 60 frames of scene_t disc shear visual confirmation
	b.world.apply_sky_preview({"stage": 3, "companion": "P1", "galaxy_res": 2048, "star_style": "STB",
		"quality": quality, "gas_detail": true, "hs_dir_world": reflect_dir,
		"gal_dir_world": Vector3(-0.35, 0.18, -0.92).normalized(), "animate_disc": true, "viewport_height": float(res.y)})
	_hold_reflection_probe_key(b, reflect_dir)
	var img_on_t0 := _crop_center(await _capture_img(24), 420, 420)
	_assert_free_pose(b, ppose, "radiance_on_t0")
	_save_shot(img_on_t0, "radiance_probe_on.png", true)

	for f in 60:
		RenderingServer.global_shader_parameter_set(&"scene_t", float(f + 1) * (10.0 / 60.0))
		await process_frame
	await RenderingServer.frame_post_draw
	var img_on_t60 := _crop_center(root.get_texture().get_image(), 420, 420)
	_assert_free_pose(b, ppose, "radiance_on_t60")
	_save_shot(img_on_t60, "radiance_probe_shear60.png", true)

	var sun_only_diff := _image_diff_stats(img_off, img_sun_only, 0.36)
	var gal_only_diff := _image_diff_stats(img_off, img_gal_only, 0.36)
	var shear_sphere := _image_diff_stats(img_on_t0, img_on_t60, 0.36)

	var env: Environment = b.env if ("env" in b and b.env is Environment) else null
	var proc_inc := env != null and env.sky != null and env.sky.process_mode == Sky.PROCESS_MODE_INCREMENTAL
	var refl_sky := env != null and env.reflected_light_source == Environment.REFLECTION_SOURCE_SKY

	probe.queue_free()
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
	var sun_ok := float(sun_only_diff["max_diff"]) > 0.02
	var gal_ok := float(gal_only_diff["max_diff"]) > 0.008
	var out_dict := {
		"sun_only_sphere_diff": sun_only_diff,
		"gal_only_sphere_diff": gal_only_diff,
		"shear_60f_sphere_diff": shear_sphere,
		"sun_present_in_cubemap": sun_ok,
		"galaxy_present_in_cubemap": gal_ok,
		"sun_only_shear": sun_only_shear,
		"gal_only_shear": gal_only_shear,
		"late_dirty_negative": late_dirty,
		"process_mode_incremental": proc_inc,
		"reflection_source_sky": refl_sky,
		"zero_cubemap_refresh_during_shear": proc_inc and refl_sky and bool(sun_only_shear["passed"]) and bool(gal_only_shear["passed"]) and int(shear_sphere["changed_pixels"]) == 0,
	}
	_write_json("radiance_probe.json", out_dict)
	return out_dict


static func _battle_dome(b) -> Dictionary:
	return SKY.place_landmarks(b.world._sky_seed, b.world.setting, b.world._yaw, b.world._planet_dir, b.world._planet_ang)


static func _hero_footprint(cam: Camera3D, dir: Vector3, radius: Variant) -> Rect2:
	# Project an angular silhouette (not a viewport-percent estimate) using the live camera.
	var eye := cam.global_position
	if cam.is_position_behind(eye + dir * 1000.0):
		return Rect2()
	var center := cam.unproject_position(eye + dir * 1000.0)
	var frame := Rect2(center, Vector2.ZERO)
	var right := dir.cross(Vector3.UP if absf(dir.y) < 0.92 else Vector3.RIGHT).normalized()
	var up := right.cross(dir)
	var extent: Vector2
	if radius is Vector2:
		# Match the visible Sun ellipse. The gradual gas/lensing field behind it is
		# not a solid silhouette and can run behind the HUD like the rest of the sky.
		extent = radius
		var roll := deg_to_rad(HS.SKY_ROLL_DEG)
		var r0 := right
		right = r0 * cos(roll) + up * sin(roll)
		up = up * cos(roll) - r0 * sin(roll)
	else:
		extent = Vector2.ONE * sin(deg_to_rad(float(radius)))
	# Circumscribe the silhouette between samples.
	extent /= cos(PI / 16.0)
	for i in 16:
		var p := Vector2.from_angle(TAU * float(i) / 16.0) * extent
		var ray := dir * sqrt(maxf(1.0 - p.length_squared(), 0.0)) + right * p.x + up * p.y
		if cam.is_position_behind(eye + ray * 1000.0):
			return Rect2()
		frame = frame.expand(cam.unproject_position(eye + ray * 1000.0))
	return frame


static func _hud_clear(footprint: Rect2, safe: Dictionary) -> bool:
	var area: Rect2 = safe["area"]
	if not footprint.has_area() or not area.encloses(footprint):
		return false
	for rect: Rect2 in safe["covers"]:
		if rect.intersects(footprint):
			return false
	return true


static func _board_outline(board) -> PackedVector3Array:
	var points := PackedVector2Array()
	var hex_size: float = board.HS + 3.0
	for cell: Dictionary in board.cells:
		var p: Vector3 = board.hex_world(cell["q"], cell["r"])
		for corner in 6:
			var angle := (float(corner) + 0.5) * TAU / 6.0
			points.append(Vector2(p.x, p.z) + Vector2.from_angle(angle) * hex_size)
	var outline := Geometry2D.convex_hull(points)
	var corners := PackedVector3Array()
	# convex_hull repeats its first point at the end.
	for i in maxi(0, outline.size() - 1):
		corners.append(Vector3(outline[i].x, 2.0, outline[i].y))
	return corners


static func _board_clear(cam: Camera3D, rect: Rect2, corners: PackedVector3Array) -> bool:
	# Clip the padded board polygon at the near plane before projecting. Near corners
	# can be behind the camera even when the far edge is visible across the hero.
	if corners.size() < 3:
		return false
	var board := PackedVector2Array()
	var clip := cam.near + 0.01
	for i in corners.size():
		var a := corners[i]
		var c := corners[(i + 1) % corners.size()]
		var da := -cam.to_local(a).z
		var dc := -cam.to_local(c).z
		if da >= clip:
			board.append(cam.unproject_position(a))
		if (da >= clip) != (dc >= clip):
			board.append(cam.unproject_position(a.lerp(c, (clip - da) / (dc - da))))
	var hero := PackedVector2Array([rect.position, Vector2(rect.end.x, rect.position.y), rect.end,
		Vector2(rect.position.x, rect.end.y)])
	return board.size() < 3 or Geometry2D.intersect_polygons(board, hero).is_empty()


static func _battle_hud_clear(b, footprint: Rect2) -> bool:
	if not b.hud.visible or not _hud_clear(footprint, b.hud.battle_frame(true)):
		return false
	var banner: Label = b.hud.banner_lbl
	if banner.is_visible_in_tree() and banner.modulate.a > 0.03 and banner.get_global_rect().grow(8.0).intersects(footprint):
		return false
	for plate: Control in b.hud.plates.values():
		if plate.is_visible_in_tree() and plate.get_global_rect().grow(12.0).intersects(footprint):
			return false
	return true


static func _aim_preview_hero(b, cam_r: float, focus: Vector3, dir: Vector3, radius: Variant,
		first_clear := false, board_outline := PackedVector3Array()) -> Rect2:
	# Search only manual orbit, wheel and planar pan poses from Home.
	_aim_default(b, cam_r)
	if b.cam.r != cam_r:
		return Rect2()
	var safe: Dictionary = b.hud.battle_frame(true)
	var cam: Camera3D = b.cam
	var size := cam.get_viewport().get_visible_rect().size
	var a0 := atan2(dir.z, -dir.x)
	var start_pitch: float = b.cam.home_b
	var fit_pitch := PI * 0.5 + asin(dir.y) - deg_to_rad(8.0)
	var pitches: Array[float] = []
	for pitch: float in [start_pitch, fit_pitch, fit_pitch + 0.055, fit_pitch - 0.055, fit_pitch + 0.11,
			fit_pitch - 0.11, fit_pitch - 0.17, CAMERA_RIG.MAX_ORBIT_PITCH]:
		var clamped := clampf(pitch, CAMERA_RIG.MIN_ORBIT_PITCH, CAMERA_RIG.MAX_ORBIT_PITCH)
		if clamped not in pitches:
			pitches.append(clamped)
	var is_hero := radius is Vector2 or float(radius) < SKY.NEBULA_HERO_RADIUS_DEG
	var outline := board_outline
	if is_hero and outline.is_empty():
		outline = _board_outline(b.board)
	focus.y = b.cam.home.y
	focus = b.cam.clamp_pan_target(focus)
	var targets: Array[Vector3] = [focus]
	if is_hero:
		var home: Vector3 = b.cam.home
		var forward := Vector3(dir.x, 0.0, dir.z).normalized()
		var right := dir.cross(Vector3.UP).normalized()
		var reach: float = b.cam.bounds.length()
		# Panning toward the landmark lowers the projected board edge without lifting the target.
		for advance: float in [0.0, 0.25, 0.50, 0.75, 1.0]:
			for slide: float in [0.0, -0.22, 0.22, -0.44, 0.44]:
				var target: Vector3 = b.cam.clamp_pan_target(home + (forward * advance + right * slide) * reach)
				if target not in targets:
					targets.append(target)
		# Clamping a diagonal pan can miss a corner of a long board. Try the corners too.
		for x: float in [-b.cam.bounds.x, b.cam.bounds.x]:
			for z: float in [-b.cam.bounds.y, b.cam.bounds.y]:
				var target := Vector3(x, home.y, z)
				if target not in targets:
					targets.append(target)
	var best := Rect2()
	var best_pose := {}
	var best_score := INF
	for target in targets:
		b.cam.t = target
		for pitch in pitches:
			b.cam.b = pitch
			for turn: float in [0.0, -0.13, 0.13, -0.25, 0.25, -0.36, 0.36, -0.43, 0.43, -0.50, 0.50]:
				b.cam.a = a0 + turn
				b.cam.snap()
				var footprint := _hero_footprint(cam, dir, radius)
				if not _hud_clear(footprint, safe):
					continue
				if is_hero and not _board_clear(cam, footprint, outline):
					continue
				var eye := cam.global_position
				var planet_delta: Vector3 = b.world._planet_pos - eye
				var planet_angle := asin(clampf(b.world._planet_R / maxf(planet_delta.length(), 1.0), 0.0, 1.0))
				if planet_angle > 0.0 and dir.angle_to(planet_delta) < planet_angle + (asin(radius.x) if radius is Vector2 else deg_to_rad(float(radius))) + deg_to_rad(2.0):
					continue
				var score := absf(footprint.get_center().y / size.y - 0.24) + absf(turn) * 0.2
				score += absf(b.cam.b - start_pitch) * 0.35 + target.distance_to(focus) * 0.006
				if score < best_score:
					var pose: Dictionary = b.cam.applied_pose()
					if not _player_pose(b.cam, pose) or pose["r"] != cam_r:
						continue
					if is_hero:
						b._ship_plates(size, Vector2(-1000.0, -1000.0), true)
						if not _battle_hud_clear(b, footprint):
							continue
					if first_clear:
						return footprint
					best_score = score
					best = footprint
					# Keep the rig's scalar angles. Vector2 can round a legal max pitch above the limit.
					best_pose = pose
	if best.has_area():
		b.cam.a = best_pose["a"]
		b.cam.b = best_pose["b"]
		b.cam.t = best_pose["t"]
		b.cam.snap()
	return best


func _require_preview_hero(b, cam_r: float, focus: Vector3, dir: Vector3, radius: Variant) -> Rect2:
	var footprint := _aim_preview_hero(b, cam_r, focus, dir, radius)
	if not footprint.has_area():
		printerr("r512_lookdev: no HUD/board/planet clear hero framing at camera ", cam_r, " for ", dir)
		_capture_failed = true
	return footprint


func _part_battle_1080() -> void:
	# Full in-battle cohesion at 1920x1080: legacy control, three Sun stages,
	# ship transit, hull reflections, and isolated radiance proof.
	var b = await _spawn_battle(2662, {"rock": "stone", "planet": 4}, "deathless",
		["d_harvester", "d_jackal", "d_scythe"], "storm", quality, true)
	if b == null:
		quit(1)
		return
	var ship_focus := Vector3.ZERO
	var flagship = null
	var eclipse_ship = null
	for v in b.views.values():
		ship_focus += v.position
		if str(v.u.get("side", "")) == "player" and flagship == null: flagship = v
		if str(v.u.get("side", "")) == "enemy" and eclipse_ship == null: eclipse_ship = v
	ship_focus /= maxf(1.0, float(b.views.size()))
	var dome := _battle_dome(b)
	var sun_dir: Vector3 = dome["hs_world"]

	# 1. Before baseline (preview off, ordinary RGBA8 sky bake) at Cam 170
	if not _require_preview_hero(b, 170.0, ship_focus, sun_dir, HS.RUN16_MAX_SUPPORT_DEG).has_area():
		return
	_save_shot(await _capture_img(24), "battle_before_c170.png", true)

	# Upgrade preview battle to RGBA16F for the new-sky shots.
	await b.world.rebake_sky_preview(true, "battle1080")

	# 2. Keep the Sun's seeded direction across both radii. P1 and the bank remain elsewhere.
	for shot in [[170.0, ship_focus], [26.0, flagship.position if flagship != null else ship_focus]]:
		var radius: float = shot[0]
		if not _require_preview_hero(b, radius, shot[1], sun_dir, HS.sky_disc_extent(3, dome["hs_size_scale"])).has_area():
			return
		for st in [1, 2, 3]:
			var cfg := {"stage": st, "companion": "P1", "galaxy_res": 2048, "star_style": "STB",
				"quality": quality, "gas_detail": true,
				"animate_disc": false, "viewport_height": float(res.y)}
			b.world.apply_sky_preview(cfg)
			_save_shot(await _capture_img(20), "battle_hs%d_c%d.png" % [st, int(radius)], true)

	# 3/4. Matched hull studies. Remove terrain fog and the planet/moon meshes, keep the sky
	# and the battle's real lighting. Freeze the hull and keep one camera throughout each pair.
	if flagship == null or eclipse_ship == null:
		printerr("r512_lookdev: transit/reflection subject missing")
		_capture_failed = true
		return
	b.hud.visible = false
	b.board.visible = false
	b.world.visible = false
	b.env.volumetric_fog_enabled = false
	b.env.fog_enabled = false
	_set_fx_clock_frozen(b, true)
	for v in b.views.values():
		v.visible = v == flagship
		v.set_process(false)

	var home: Vector3 = flagship.global_position
	var target: Vector3 = home + Vector3(0.0, 0.8, 0.0)
	var eye := target + Vector3(-0.24, 0.17, 0.95).normalized() * 26.0
	var to_ship := (target - eye).normalized()
	var tpose := _aim_free(b, eye, target, 42.0)
	b.world.apply_sky_preview({"stage": 3, "star_style": "STB", "quality": quality,
		"hs_dir_world": to_ship, "animate_disc": false, "viewport_height": float(res.y)})
	var travel: Vector3 = b.cam.global_basis.x * 7.5
	for frame in [["entry", -1.0], ["center", 0.0], ["exit", 1.0]]:
		flagship.global_position = home + travel * float(frame[1])
		var timg := await _capture_img(12)
		_assert_free_pose(b, tpose, "ship_transit_" + String(frame[0]))
		var name := "ship_transit_c26.png" if frame[0] == "center" else "ship_transit_%s_c26.png" % frame[0]
		_save_shot(timg, name, true)
	flagship.global_position = home
	flagship.visible = false
	eclipse_ship.visible = true

	var reye: Vector3 = eclipse_ship.global_position + Vector3(0.58, 0.38, 0.72).normalized() * 26.0
	var rpose := _aim_free(b, reye, eclipse_ship.global_position, 42.0)
	var reflection_dir := Vector3(0.45, 0.55, 0.70).normalized()
	for st in [0, 3]:
		b.world.apply_sky_preview({"stage": st, "star_style": "STB", "quality": quality, "legacy_sun": false,
			"gas_detail": false, "hs_dir_world": reflection_dir,
			"animate_disc": false, "viewport_height": float(res.y)})
		_hold_reflection_probe_key(b, reflection_dir)
		b.world._sky_mat.set_shader_parameter("has_neb", 0.0)
		var rimg := await _capture_img(24)
		_assert_free_pose(b, rpose, "hull_reflection_c26")
		_save_shot(rimg, "hull_reflection_%s_c26.png" % ("before" if st == 0 else "after"), true)
	b.world._sky_mat.set_shader_parameter("has_neb", 1.0)
	b.world.visible = true

	# 5. Live GPU sky radiance cubemap probe (mirror sphere: Hollow Sun reflection + 60-frame zero-refresh during shear)
	await _capture_radiance_probe(b)

	# 6. 1080p P1 mip-chain check & 1080p ST-B stars before/after
	var open_dir: Vector3 = dome["gal_world"]
	var opose := _aim_free(b, Vector3(0, 600, 0), Vector3(0, 600, 0) + open_dir * 100.0, 45.0)
	b.world.apply_sky_preview({"stage": 0, "companion": "P1", "galaxy_res": 2048, "star_style": "STB",
		"quality": quality, "gas_detail": true, "legacy_sun": false, "viewport_height": float(res.y)})
	var p1_1080 := await _capture_img(14)
	_assert_free_pose(b, opose, "p1_1080_mip")
	_save_shot(_crop_center(p1_1080, 560, 320), "p1_1080_mip.png", true)

	b.world.apply_sky_preview({"stage": 0, "companion": "", "star_style": "legacy", "quality": quality,
		"gas_detail": false, "viewport_height": float(res.y)})
	var sb_1080 := await _capture_img(12)
	_assert_free_pose(b, opose, "stars_before_1080")
	_save_shot(_crop_center(sb_1080, 520, 420), "stars_before_1080.png", true)
	b.world.apply_sky_preview({"stage": 0, "companion": "", "star_style": "STB", "quality": quality,
		"gas_detail": true, "viewport_height": float(res.y)})
	var sa_1080 := await _capture_img(12)
	_assert_free_pose(b, opose, "stars_after_1080")
	_save_shot(_crop_center(sa_1080, 520, 420), "stars_after_1080.png", true)

	b.queue_free()
	await _frames(4)


func _part_spread_1080(context := false) -> void:
	var layouts: Array = []
	var full_frames: Array = []
	for battle_seed: int in SPREAD_SEEDS:
		var b = await _spawn_battle(battle_seed, {"rock": "stone", "planet": 4}, "deathless",
			["d_harvester", "d_jackal", "d_scythe"], "storm", quality)
		if b == null:
			_capture_failed = true
			return
		var focus := Vector3.ZERO
		var close_focus := Vector3.ZERO
		var found_flagship := false
		for v in b.views.values():
			focus += v.position
			if not found_flagship and str(v.u.get("side", "")) == "player":
				close_focus = v.position
				found_flagship = true
		focus /= maxf(1.0, float(b.views.size()))
		var bake: Dictionary = await b.world.rebake_sky_preview(true, "spread1080")
		if not bool(bake.get("is_rgbah", false)):
			printerr("r512_lookdev: missing RGBA16F spread bake")
			_capture_failed = true
			return
		var dome: Dictionary = b.world.apply_sky_preview({"stage": 3, "companion": "P1", "star_style": "STB",
			"quality": quality, "gas_detail": true, "animate_disc": false, "viewport_height": float(res.y)})
		var records := {}
		var frames := {}
		if context:
			# The control is the Home view with only the radius set to 170. No framing search.
			_aim_default(b, 170.0)
			var home_pose: Dictionary = b.cam.cut_pose()
			var img := await _capture_img(18)
			var pose: Dictionary = b.cam.applied_pose()
			if pose != home_pose or pose["r"] != 170.0 or not _player_pose(b.cam, pose) or not b.hud.visible:
				printerr("r512_lookdev: fixed default camera or HUD changed at seed ", battle_seed)
				_capture_failed = true
				return
			var fname := "spread_%d_default_c170.png" % battle_seed
			_save_shot(img, fname, true)
			if _capture_failed:
				return
			frames["default_c170"] = {"view": {"file": fname, "camera": 170, "searched": false,
				"pose": _pose_receipt(pose)}, "size": [img.get_width(), img.get_height()]}
		var outline := _board_outline(b.board)
		var near_focus := close_focus if found_flagship else focus
		var views := [["hs", 170.0, focus, dome["hs_extent"]],
			["gal", 26.0, near_focus, SKY.GALAXY_HERO_RADIUS_DEG], ["bank", 170.0, focus, SKY.NEBULA_HERO_RADIUS_DEG]]
		if context:
			views.append_array([["hs", 26.0, near_focus, dome["hs_extent"]],
				["gal", 170.0, focus, SKY.GALAXY_HERO_RADIUS_DEG]])
		for view in views:
			var hero: String = view[0]
			var dir: Vector3 = dome[hero + "_world"]
			if not _require_preview_hero(b, view[1], view[2], dir, view[3]).has_area():
				return
			var img := await _capture_img(18)
			var footprint := _hero_footprint(b.cam, dir, view[3])
			var camera := int(view[1])
			var board_clear := hero != "bank" and _board_clear(b.cam, footprint, outline)
			var pose: Dictionary = b.cam.applied_pose()
			if not _player_pose(b.cam, pose) or pose["r"] != view[1]:
				printerr("r512_lookdev: unreachable ", hero, " pose at camera ", camera, " seed ", battle_seed, ": ", pose)
				_capture_failed = true
				return
			if not _hud_clear(footprint, b.hud.battle_frame(true)) or (hero != "bank"
					and (not board_clear or not _battle_hud_clear(b, footprint))):
				printerr("r512_lookdev: HUD or board crossed ", hero, " at camera ", camera, " seed ", battle_seed)
				_capture_failed = true
				return
			var fname := "spread_%d_%s_c%d.png" % [battle_seed, hero, camera]
			_save_shot(img, fname, true)
			if _capture_failed:
				return
			var record := {"file": fname, "camera": camera, "dir": [dir.x, dir.y, dir.z], "hud_clear": true,
				"searched": true, "pose": _pose_receipt(pose)}
			if not records.has(hero):
				records[hero] = record
			if context and hero != "bank":
				frames["%s_c%d" % [hero, camera]] = {"view": record, "size": [img.get_width(), img.get_height()],
					"board_clear": board_clear}
		layouts.append({"seed": battle_seed, "views": records})
		if context:
			full_frames.append({"seed": battle_seed, "frames": frames})
		b.queue_free()
		await _frames(4)
	_write_json("spread_1080.json", {"layouts": layouts})
	if context:
		_write_json("context_1080.json", {"layouts": full_frames})
		await _capture_seeded_sizes()


func _capture_seeded_sizes() -> void:
	var shots := []
	for pick: Array in SEEDED_SIZE_SHOTS:
		var seed: int = pick[0]
		var radius: float = pick[1]
		var b = await _spawn_battle(seed, {"rock": "stone", "planet": 4}, "deathless",
			["d_harvester", "d_jackal", "d_scythe"], "storm", quality)
		if b == null:
			_capture_failed = true
			return
		var dome: Dictionary = b.world._sky_landmarks
		var live: ShaderMaterial = b.env.sky.sky_material
		var dir: Vector3 = dome["hs_world"]
		var extent: Vector2 = dome["hs_extent"]
		if not b.world.has_player_sky() or not is_equal_approx(
				float(live.get_shader_parameter("hs_ang")), HS.sky_half_width(2, dome["hs_size_scale"])):
			printerr("r512_lookdev: seeded size shot must use the ordinary HS2 sky")
			_capture_failed = true
			return
		if not _require_preview_hero(b, radius, b.cam.home, dir, extent).has_area():
			return
		var pose: Dictionary = b.cam.applied_pose()
		var img := await _capture_img(18)
		var rect := _hero_footprint(b.cam, dir, extent)
		if pose != b.cam.applied_pose() or not _player_pose(b.cam, pose) \
				or not _battle_hud_clear(b, rect) or not _board_clear(b.cam, rect, _board_outline(b.board)):
			printerr("r512_lookdev: seeded size shot lost its clear battle pose: ", seed)
			_capture_failed = true
			return
		var name := "seeded_sun_%d_c%d.png" % [seed, int(radius)]
		_save_shot(img, name, true)
		if _capture_failed:
			return
		shots.append({"seed": seed, "size_scale": dome["hs_size_scale"], "stage": 2,
			"camera": int(radius), "pose": _pose_receipt(pose), "searched": true, "hud_clear": true, "file": name})
		b.queue_free()
		await _frames(4)
	_write_json("seeded_sun_1080.json", {"shots": shots})


func _part_banding() -> void:
	# Folded issue #1502 banding A/B verification on real GPU bakes:
	# compares same-seed RGBA8 (half_float=false) vs RGBA16F (half_float=true) on nebula_storm and deep_storm.
	var views := [
		["nebula_storm", {"rock": "ice", "planet": 2}, "voidsworn", 1502],
		["deep_storm", {"rock": "carbon", "planet": 6}, "deathless", 1503],
	]
	var report := {"renderer": RenderingServer.get_current_rendering_method(), "views": {}}
	for vcfg in views:
		var vname: String = vcfg[0]
		var b = await _spawn_battle(int(vcfg[3]), vcfg[1], String(vcfg[2]),
			["d_harvester", "d_jackal"], "storm", quality, true)
		if b == null:
			quit(1)
			return
		b.hud.visible = false
		for v in b.views.values(): v.visible = false
		if b.board != null: b.board.visible = false
		_set_fx_clock_frozen(b, true)
		RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)

		var aim_gas := (Basis(Vector3.UP, b.world._yaw) * (b.world.setting["feature"] as Vector3)).normalized()
		var sky_mat: ShaderMaterial = b.env.sky.sky_material
		var aim_sun := LOOK.sun_direction(sky_mat.get_shader_parameter("sun_dir"))

		# RGBA8 baseline (before)
		var tag8 := "band8_%s_%d" % [vname, Time.get_ticks_msec()]
		var cold8: Dictionary = await b.world.rebake_sky_preview(false, tag8)
		await _wait_baker_idle(b.world._baker)
		BAKER.evict_memory(String(cold8.get("cache_key", "")))
		var warm8: Dictionary = await b.world.rebake_sky_preview(false, tag8)
		var raw8_stats := _dark_gradient_stats(cold8["image"] as Image, 4)

		var gpose := _aim_free(b, Vector3(0, 600, 0), Vector3(0, 600, 0) + aim_gas * 100.0, 45.0)
		var img_gas_before := await _capture_img(14)
		_assert_free_pose(b, gpose, vname + "_gas_before")
		_save_shot(img_gas_before, "banding_%s_gas_before.png" % vname, true)
		var spose := _aim_free(b, Vector3(0, 600, 0), Vector3(0, 600, 0) + aim_sun * 100.0, 45.0)
		var img_sun_before := await _capture_img(14)
		_assert_free_pose(b, spose, vname + "_sun_before")
		_save_shot(img_sun_before, "banding_%s_sun_before.png" % vname, true)

		# RGBA16F fix (after)
		var tag16 := "band16_%s_%d" % [vname, Time.get_ticks_msec()]
		var cold16: Dictionary = await b.world.rebake_sky_preview(true, tag16)
		await _wait_baker_idle(b.world._baker)
		BAKER.evict_memory(String(cold16.get("cache_key", "")))
		var warm16: Dictionary = await b.world.rebake_sky_preview(true, tag16)
		var raw16_stats := _dark_gradient_stats(cold16["image"] as Image, 4)

		gpose = _aim_free(b, Vector3(0, 600, 0), Vector3(0, 600, 0) + aim_gas * 100.0, 45.0)
		var img_gas_after := await _capture_img(14)
		_assert_free_pose(b, gpose, vname + "_gas_after")
		_save_shot(img_gas_after, "banding_%s_gas_after.png" % vname, true)
		_save_shot(img_gas_after, "banding_%s_gas.png" % vname, true)
		spose = _aim_free(b, Vector3(0, 600, 0), Vector3(0, 600, 0) + aim_sun * 100.0, 45.0)
		var img_sun_after := await _capture_img(14)
		_assert_free_pose(b, spose, vname + "_sun_after")
		_save_shot(img_sun_after, "banding_%s_sun_after.png" % vname, true)
		_save_shot(img_sun_after, "banding_%s_sun.png" % vname, true)

		var mean8 := float(raw8_stats["mean_luminance"])
		var mean16 := float(raw16_stats["mean_luminance"])
		var lum_delta_pct := absf(mean16 - mean8) / maxf(mean8, 1e-4) * 100.0

		report["views"][vname] = {
			"rgba8": {
				"format": cold8["format"],
				"bytes": cold8["bytes"],
				"mib": cold8["mib"],
				"cold_bake_ms": cold8["elapsed_ms"],
				"warm_disk_load_ms": warm8["elapsed_ms"],
				"baked_dark_stats": raw8_stats,
				"screen_gas_stats": _dark_gradient_stats(img_gas_before, 2),
				"screen_sun_halo_stats": _radial_halo_stats(img_sun_before),
			},
			"rgba16f": {
				"format": cold16["format"],
				"is_rgbah": cold16["is_rgbah"],
				"bytes": cold16["bytes"],
				"mib": cold16["mib"],
				"cold_bake_ms": cold16["elapsed_ms"],
				"warm_disk_load_ms": warm16["elapsed_ms"],
				"baked_dark_stats": raw16_stats,
				"screen_gas_stats": _dark_gradient_stats(img_gas_after, 2),
				"screen_sun_halo_stats": _radial_halo_stats(img_sun_after),
			},
			"mean_luminance_delta_pct": snappedf(lum_delta_pct, 0.01),
			"brightness_parity_within_1pct": lum_delta_pct <= 1.0,
		}
		b.queue_free()
		await _frames(6)
	_write_json("banding_metrics.json", report)


func _part_map_podium() -> void:
	# Fixed Campaign Map Hollow Sun (Sector 3) and Flagship Podium Hollow Sun parity shots.
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
	# 1. Campaign Map Sector 3 Hollow Sun + map_sky() (matches map3d.gd Environment setup)
	var map_root := Node3D.new()
	root.add_child(map_root)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.004, 0.006, 0.012)
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.0
	env.tonemap_white = 6.0
	env.glow_enabled = true
	env.glow_intensity = 0.55
	env.glow_strength = 0.9
	env.glow_bloom = 0.0
	env.glow_hdr_threshold = 1.0
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_ADDITIVE
	for lv in 7:
		env.set_glow_level(lv, lv >= 1 and lv <= 4)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.32, 0.36, 0.48)
	env.ambient_light_energy = 0.32
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.06
	env.adjustment_saturation = 1.08
	var we := WorldEnvironment.new()
	we.environment = env
	map_root.add_child(we)
	var mworld := WORLD.new()
	map_root.add_child(mworld)
	mworld.quality = "high"
	mworld.setting = SKY.setting({"rock": "stone", "planet": 4}, "deathless", "open", false, 303)
	mworld._make_sky(env, false)
	var msys := MAP_SYS.new()
	msys.rng = RandomNumberGenerator.new()
	msys.rng.seed = 2662
	msys.q = 1.0
	msys.region = "rim"
	msys.set_sector(3)
	msys.approach_sky(env)
	msys.hollow_sun(map_root, 5.0)
	var mcam := Camera3D.new()
	mcam.fov = 36.0
	mcam.near = 0.5
	mcam.far = 4000.0
	map_root.add_child(mcam)
	var mtarget: Vector3 = msys.sun_pos
	var meye: Vector3 = mtarget + Vector3(-16.0, 22.0, 56.0)
	mcam.look_at_from_position(meye, mtarget, Vector3.UP)
	mcam.current = true
	msys.sky_direction(mcam, env)
	RenderingServer.global_shader_parameter_set(&"cam_eye", mcam.global_position)
	RenderingServer.global_shader_parameter_set(&"cam_fwd", -mcam.global_basis.z)
	RenderingServer.global_shader_parameter_set(&"cam_near", mcam.near)
	var map_img := await _capture_img(24)
	_save_shot(map_img, "map_hollow_sun.png", true)
	map_root.queue_free()
	await _frames(6)

	# 2. Flagship Podium Hollow Sun (world.build_hollow_sun_backdrop, matches flagship_podium.gd Environment)
	var pod_root := Node3D.new()
	root.add_child(pod_root)
	var penv := Environment.new()
	penv.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	penv.ambient_light_color = Color(0.75, 0.78, 0.86)
	penv.ambient_light_energy = 0.32
	penv.ambient_light_sky_contribution = 0.0
	penv.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var pwe := WorldEnvironment.new()
	pwe.environment = penv
	pod_root.add_child(pwe)
	var pworld := WORLD.new()
	pod_root.add_child(pworld)
	var pcam := Camera3D.new()
	pcam.fov = 38.0
	pod_root.add_child(pcam)
	var ship_len := 24.0
	var peye := Vector3(0.0, ship_len * 1.10, ship_len * 1.45)
	pcam.look_at_from_position(peye, Vector3(0.0, -ship_len * 0.105, 0.0), Vector3.UP)
	pcam.current = true
	var star_center := pcam.to_global(ship_len * Vector3(0.28, 0.36, -8.0))
	pworld.build_hollow_sun_backdrop(penv, star_center, ship_len * 0.52 / 15.0)
	RenderingServer.global_shader_parameter_set(&"cam_eye", pcam.global_position)
	RenderingServer.global_shader_parameter_set(&"cam_fwd", -pcam.global_basis.z)
	RenderingServer.global_shader_parameter_set(&"cam_near", pcam.near)
	var pod_img := await _capture_img(24)
	_save_shot(pod_img, "podium_hollow_sun.png", true)
	pod_root.queue_free()
	await _frames(4)


func _median(vals: Array) -> float:
	if vals.is_empty(): return 0.0
	var s := vals.duplicate()
	s.sort()
	return float(s[s.size() / 2])


func _p95(vals: Array) -> float:
	if vals.is_empty(): return 0.0
	var s := vals.duplicate()
	s.sort()
	return float(s[mini(s.size() - 1, int(floor(float(s.size()) * 0.95)))])


func _measure_case(b, label: String, cam_r: float, focus: Vector3, hero_dir: Vector3, animate: bool,
		hero_radius: Variant = null) -> Dictionary:
	var footprint: Variant = b.world._sky_landmarks["hs_extent"] if hero_radius == null else hero_radius
	if not _require_preview_hero(b, cam_r, focus, hero_dir, footprint).has_area():
		return {}
	_set_fx_clock_frozen(b, true)
	var vrid := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vrid, true)
	for i in 45:
		if animate: RenderingServer.global_shader_parameter_set(&"scene_t", float(i) * 0.0167)
		else: RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
		await process_frame
	var gpus: Array = []
	var frames: Array = []
	var draws: Array = []
	var last := Time.get_ticks_usec()
	for i in 120:
		if animate: RenderingServer.global_shader_parameter_set(&"scene_t", float(45 + i) * 0.0167)
		else: RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
		await process_frame
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		frames.append((now - last) / 1000.0)
		last = now
		var gpu_ms := RenderingServer.viewport_get_measured_render_time_gpu(vrid)
		if is_finite(gpu_ms) and gpu_ms > 0.0:
			gpus.append(gpu_ms)
		draws.append(RenderingServer.viewport_get_render_info(vrid, 0, 2))
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
	var tex_mib := float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)) / (1024.0 * 1024.0)
	return {
		"label": label,
		"cam_r": cam_r,
		"samples": gpus.size(),
		"gpu_median_ms": snappedf(_median(gpus), 0.001),
		"gpu_p95_ms": snappedf(_p95(gpus), 0.001),
		"frame_median_ms": snappedf(_median(frames), 0.001),
		"frame_p95_ms": snappedf(_p95(frames), 0.001),
		"draw_calls": int(_median(draws)),
		"texture_mib": snappedf(tex_mib, 0.1),
	}


func _part_timing() -> void:
	# Diagnostic preview A/B timing and same-seed RGBA8 vs RGBA16F bake/load/VRAM measurements.
	# This is NOT the RULEBOOK 3.9 / #207 binding gate (which runs separately via bench/scene_gate.tscn).
	var b = await _spawn_battle(2662, {"rock": "stone", "planet": 4}, "deathless",
		["d_harvester", "d_jackal", "d_scythe"], "storm", quality)
	if b == null:
		quit(1)
		return
	var focus := Vector3.ZERO
	var flagship = null
	for v in b.views.values():
		focus += v.position
		if str(v.u.get("side", "")) == "player" and flagship == null: flagship = v
	focus /= maxf(1.0, float(b.views.size()))
	var c26_focus: Vector3 = flagship.position if flagship != null else focus
	var dome := _battle_dome(b)
	var sun_dir: Vector3 = dome["hs_world"]

	# Explicit same-seed RGBA8 vs RGBA16F cold bake, warm disk load, and texture memory A/B.
	var nonce := Time.get_ticks_msec()
	var tag8 := "timing8_%d" % nonce
	var cold8: Dictionary = await b.world.rebake_sky_preview(false, tag8)
	await _wait_baker_idle(b.world._baker)
	BAKER.evict_memory(String(cold8.get("cache_key", "")))
	var warm8: Dictionary = await b.world.rebake_sky_preview(false, tag8)

	var tag16 := "timing16_%d" % nonce
	var cold16: Dictionary = await b.world.rebake_sky_preview(true, tag16)
	await _wait_baker_idle(b.world._baker)
	BAKER.evict_memory(String(cold16.get("cache_key", "")))
	var warm16: Dictionary = await b.world.rebake_sky_preview(true, tag16)

	var rows := {}
	# Baseline is the new player default with the ordinary RGBA8 bake and no preview overrides.
	await b.world.rebake_sky_preview(false, tag8)
	rows["baseline_rgba8_c170"] = await _measure_case(b, "baseline_rgba8_c170", 170.0, focus, sun_dir, false)
	rows["baseline_rgba8_c26"] = await _measure_case(b, "baseline_rgba8_c26", 26.0, c26_focus, sun_dir, false)

	# Preview cases run on RGBA16F sky bake + HS3 + P1 + ST-B + gas detail.
	await b.world.rebake_sky_preview(true, tag16)
	for spec in [
		["hs3_p1_stb_static", {"stage": 3, "companion": "P1", "galaxy_res": 2048, "star_style": "STB", "gas_detail": true,
			"animate_disc": false, "quality": quality, "viewport_height": float(res.y)}, false],
		["hs3_p1_stb_anim", {"stage": 3, "companion": "P1", "galaxy_res": 2048, "star_style": "STB", "gas_detail": true,
			"animate_disc": true, "quality": quality, "viewport_height": float(res.y)}, true],
	]:
		var key: String = spec[0]
		b.world.apply_sky_preview(spec[1])
		for shot in [[170.0, focus], [26.0, c26_focus]]:
			var radius: float = shot[0]
			var label := "%s_c%d" % [key, int(radius)]
			rows[label] = await _measure_case(b, label, radius, shot[1], sun_dir, bool(spec[2]))
	# The new gas branches aren't in the Sun's shot. Time the other two directions as well.
	rows["p1_veil_c26"] = await _measure_case(b, "p1_veil_c26", 26.0, c26_focus, dome["gal_world"], false, SKY.GALAXY_HERO_RADIUS_DEG)
	rows["nebula_bank_c170"] = await _measure_case(b, "nebula_bank_c170", 170.0, focus, dome["bank_world"], false, SKY.NEBULA_HERO_RADIUS_DEG)
	if _capture_failed:
		return

	var summary := {
		"scope": "diagnostic_preview_ab_only",
		"binding_gate_note": "See bench207/summary.json (res://bench/scene_gate.tscn) for the RULEBOOK 3.9 #207 binding gate.",
		"resolution": "%dx%d" % [res.x, res.y],
		"quality": quality,
		"renderer": RenderingServer.get_current_rendering_method(),
		"adapter": RenderingServer.get_video_adapter_name(),
		"sky_bake_ab": {
			"rgba8": {
				"format": cold8["format"],
				"bytes": cold8["bytes"],
				"mib": cold8["mib"],
				"cold_bake_ms": cold8["elapsed_ms"],
				"warm_disk_load_ms": warm8["elapsed_ms"],
			},
			"rgba16f": {
				"format": cold16["format"],
				"is_rgbah": cold16["is_rgbah"],
				"bytes": cold16["bytes"],
				"mib": cold16["mib"],
				"cold_bake_ms": cold16["elapsed_ms"],
				"warm_disk_load_ms": warm16["elapsed_ms"],
			},
			"vram_delta_mib": snappedf(float(cold16["mib"]) - float(cold8["mib"]), 0.01),
		},
		"delta_c170_static_gpu_ms": snappedf(float(rows["hs3_p1_stb_static_c170"]["gpu_median_ms"]) - float(rows["baseline_rgba8_c170"]["gpu_median_ms"]), 0.001),
		"delta_c170_anim_gpu_ms": snappedf(float(rows["hs3_p1_stb_anim_c170"]["gpu_median_ms"]) - float(rows["baseline_rgba8_c170"]["gpu_median_ms"]), 0.001),
		"delta_c26_static_gpu_ms": snappedf(float(rows["hs3_p1_stb_static_c26"]["gpu_median_ms"]) - float(rows["baseline_rgba8_c26"]["gpu_median_ms"]), 0.001),
		"delta_c26_anim_gpu_ms": snappedf(float(rows["hs3_p1_stb_anim_c26"]["gpu_median_ms"]) - float(rows["baseline_rgba8_c26"]["gpu_median_ms"]), 0.001),
		"rows": rows,
	}
	var out_name := "timing_%dx%d.json" % [res.x, res.y]
	_write_json(out_name, summary)
	print("SKY_R512_TIMING %s (diagnostic preview A/B) c170_base_rgba8=%.3fms c170_static=%.3fms (d=%.3fms) c170_anim=%.3fms (d=%.3fms) bake8=%.1fms/%.1fms bake16=%.1fms/%.1fms" % [
		summary["resolution"],
		rows["baseline_rgba8_c170"]["gpu_median_ms"],
		rows["hs3_p1_stb_static_c170"]["gpu_median_ms"], summary["delta_c170_static_gpu_ms"],
		rows["hs3_p1_stb_anim_c170"]["gpu_median_ms"], summary["delta_c170_anim_gpu_ms"],
		cold8["elapsed_ms"], warm8["elapsed_ms"], cold16["elapsed_ms"], warm16["elapsed_ms"],
	])
	b.queue_free()
	await _frames(4)
