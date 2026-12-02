extends SceneTree
# Issue 1272 (stop-kind mode) and Issue 2662 (R512/R517 run 1 look-dev preview mode).
# Stop mode (unchanged):
#   godot --path godot --resolution 1280x720 --script res://world/stop_sky_shots.gd -- --out DIR --stop-kind plain|rival|boss|salvage
# Look-dev mode (issue 2662):
#   godot --path godot --rendering-method forward_plus --resolution 3840x2160 --script res://world/stop_sky_shots.gd -- \
#     --mode r512_lookdev --part heroes_4k|battle_1080|banding|timing --out DIR --res 3840x2160
# VS_SHEET_HIDE_SHIPS=1 hides ship views (cloud copies have no built hulls).

const BATTLE := preload("res://scenes/battle/battle.tscn")
const API := preload("res://rules/battle_api.gd")
const BL := preload("res://world/board_look.gd")
const WORLD := preload("res://world/world.gd")
const SKY := preload("res://world/world_sky.gd")
const BAKER := preload("res://world/world_bake.gd")
const MAIN := preload("res://main/main.gd")

var out := "user://stop_sky"
var stop := "plain"
var mode := "stop"
var part := "battle_1080"
var res := Vector2i(1280, 720)
var quality := "max"
var started := 0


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
	DirAccess.make_dir_recursive_absolute(out)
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
	while b.warming or b.busy or b.world.pending_bakes > 0:
		if Time.get_ticks_msec() - t0 > 600000:
			printerr("r512_lookdev: battle warm-up timed out")
			return false
		await process_frame
	return true


func _spawn_battle(seed_v: int, biome: Dictionary, fac: String, enemies: Array, map_name: String, q: String) -> Node:
	var sc := {"seed": seed_v, "sector": 2, "admiral": "vex",
		"fleet": ["penitent", "harrow", "warden", "warden"],
		"enemies": enemies, "fac": fac, "obj": "rout", "shape": "open", "map": map_name,
		"dep": "line", "kind": "battle", "node": 7}
	var b = BATTLE.instantiate()
	b.external = true
	b.args["no-tips"] = true
	b.args["quality"] = q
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
		quit(1)
	else:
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


func _count_star_pinpoints(img: Image) -> int:
	# Count local luminance maxima above threshold in an isolated 45-degree starfield frame (RULEBOOK 10.11).
	var w := img.get_width()
	var h := img.get_height()
	var count := 0
	var visited := PackedByteArray()
	visited.resize(w * h)
	var thr := 0.055
	for y in range(2, h - 2):
		for x in range(2, w - 2):
			var idx := y * w + x
			if visited[idx] != 0: continue
			var c := img.get_pixel(x, y)
			var l := c.r * 0.2126 + c.g * 0.7152 + c.b * 0.0722
			if l < thr: continue
			# Check 3x3 local peak and flood-mark 9x9 neighbourhood so a bright star with spikes counts once.
			var is_peak := true
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					if dx == 0 and dy == 0: continue
					var nc := img.get_pixel(x + dx, y + dy)
					if nc.r * 0.2126 + nc.g * 0.7152 + nc.b * 0.0722 > l:
						is_peak = false
						break
				if not is_peak: break
			if is_peak:
				count += 1
				for dy in range(-4, 5):
					var yy := y + dy
					if yy < 0 or yy >= h: continue
					for dx in range(-4, 5):
						var xx := x + dx
						if xx >= 0 and xx < w:
							visited[yy * w + xx] = 1
	return count


func _run_r512_lookdev() -> void:
	root.mode = Window.MODE_WINDOWED
	root.size = res
	root.content_scale_size = res
	BL.set_look("cine", false)
	await _frames(4)
	match part:
		"heroes_4k": await _part_heroes_4k()
		"battle_1080": await _part_battle_1080()
		"banding": await _part_banding()
		"timing": await _part_timing()
		_:
			printerr("r512_lookdev: unknown --part ", part)
			quit(1)
			return
	WORLD.clear_static()
	BAKER.clear_static()
	print("SKY_R512_DONE part=%s res=%dx%d" % [part, res.x, res.y])
	quit(0)


func _part_heroes_4k() -> void:
	# 4K native 1:1 hero crops: HS1..HS3, P1 2048/1024/512 A/B, ST-B before/after + pinpoint count,
	# gas detail before/after, motion t0/t10, Reduce Motion, Reduce Flashing, Low quality, and 3-frame orbit strip.
	var b = await _spawn_battle(2662, {"rock": "stone", "planet": 4}, "deathless",
		["d_harvester", "d_jackal", "d_scythe"], "storm", quality)
	if b == null:
		quit(1)
		return
	b.hud.visible = false
	for v in b.views.values(): v.visible = false
	if b.board != null: b.board.visible = false
	# Aim camera into clean open space so sky heroes render at native 4K centre with zero board occlusion
	var aim_dir := Vector3(0.18, 0.22, -0.958).normalized()
	var cam: Camera3D = b.cam
	cam.look_at_from_position(Vector3(0, 600, 0), Vector3(0, 600, 0) + aim_dir * 100.0, Vector3.UP)
	cam.fov = 45.0

	var meta := {"res": [res.x, res.y], "quality": quality, "renderer": RenderingServer.get_current_rendering_method()}

	# 1. Hollow Sun stages 1, 2 and 3 at 4K native 1:1 (400x400 centre cutout + full HS3 640x640 for x12 corona check)
	for st in [1, 2, 3]:
		b.world.apply_sky_preview({"stage": st, "companion": "", "star_style": "STB", "quality": quality,
			"gas_detail": true, "hs_dir_world": aim_dir, "animate_disc": false, "spin_offset": 0.0, "viewport_height": float(res.y)})
		var full := await _capture_img(16)
		_save_shot(_crop_center(full, 420, 420), "hs%d_crop_4k.png" % st, true)
		if st == 3:
			_save_shot(_crop_center(full, 680, 520), "hs3_corona_4k.png", true)

	# 2. P1 Spiral Galaxy A/B exports at identical 4K crop: 2048 vs 1024 vs 512
	for gres in [2048, 1024, 512]:
		b.world.apply_sky_preview({"stage": 0, "companion": "P1", "galaxy_res": gres, "star_style": "STB",
			"quality": quality, "gas_detail": true, "gal_dir_world": aim_dir, "gal_width_deg": 5.2,
			"gal_roll_deg": -8.0, "viewport_height": float(res.y)})
		var full := await _capture_img(14)
		_save_shot(_crop_center(full, 440, 320), "p1_%d_crop_4k.png" % gres, true)

	# 3. ST-B Stars before vs after on galactic band + sparse dark sky, plus isolated 45-deg pinpoint count
	var bn: Vector3 = b.world.setting["band_n"]
	var band_dir := (Basis(Vector3.UP, b.world._yaw) * bn.cross(Vector3(0.31, 0.0, 0.95)).normalized()).normalized()
	var sparse_dir := (Basis(Vector3.UP, b.world._yaw) * bn).normalized()
	for region_tag in [["band", band_dir], ["sparse", sparse_dir]]:
		var rname: String = region_tag[0]
		var rdir: Vector3 = region_tag[1]
		cam.look_at_from_position(Vector3(0, 600, 0), Vector3(0, 600, 0) + rdir * 100.0, Vector3.UP)
		b.world.apply_sky_preview({"stage": 0, "companion": "", "star_style": "legacy", "quality": quality,
			"gas_detail": false, "viewport_height": float(res.y)})
		var img_before := await _capture_img(12)
		_save_shot(_crop_center(img_before, 520, 420), "stars_before_%s_4k.png" % rname, true)
		b.world.apply_sky_preview({"stage": 0, "companion": "", "star_style": "STB", "quality": quality,
			"gas_detail": true, "viewport_height": float(res.y)})
		var img_after := await _capture_img(12)
		_save_shot(_crop_center(img_after, 520, 420), "stars_after_%s_4k.png" % rname, true)

	# Isolated 45-degree star pinpoint count (nebula off, sun off, galaxy off, at 1080p scale crop)
	cam.look_at_from_position(Vector3(0, 600, 0), Vector3(0, 600, 0) + band_dir * 100.0, Vector3.UP)
	b.world._sky_mat.set_shader_parameter("has_neb", 0.0)
	b.world.apply_sky_preview({"stage": 0, "companion": "", "star_style": "STB", "quality": quality,
		"gas_detail": false, "viewport_height": float(res.y)})
	var iso_img := await _capture_img(10)
	var iso_small := iso_img.duplicate() as Image
	iso_small.resize(1920, 1080, Image.INTERPOLATE_BILINEAR)
	meta["stb_pinpoint_count_45deg"] = _count_star_pinpoints(iso_small)
	b.world._sky_mat.set_shader_parameter("has_neb", 1.0)

	# 4. Gas detail layer before vs after at 4K (aimed at nebula feature core)
	var feat_dir := (Basis(Vector3.UP, b.world._yaw) * (b.world.setting["feature"] as Vector3)).normalized()
	cam.look_at_from_position(Vector3(0, 600, 0), Vector3(0, 600, 0) + feat_dir * 100.0, Vector3.UP)
	b.world.apply_sky_preview({"stage": 0, "companion": "", "star_style": "STB", "quality": quality,
		"gas_detail": false, "viewport_height": float(res.y)})
	_save_shot(_crop_center(await _capture_img(12), 560, 420), "gas_detail_off_4k.png", true)
	b.world.apply_sky_preview({"stage": 0, "companion": "", "star_style": "STB", "quality": quality,
		"gas_detail": true, "viewport_height": float(res.y)})
	_save_shot(_crop_center(await _capture_img(12), 560, 420), "gas_detail_on_4k.png", true)

	# 5. Motion (t=0s vs t=10s shear), Reduce Motion (identical pair), Reduce Flashing, Low quality, and 3-frame orbit
	cam.look_at_from_position(Vector3(0, 600, 0), Vector3(0, 600, 0) + aim_dir * 100.0, Vector3.UP)
	b.world.apply_sky_preview({"stage": 3, "companion": "", "star_style": "STB", "quality": quality,
		"gas_detail": true, "hs_dir_world": aim_dir, "animate_disc": true, "spin_offset": 0.0, "viewport_height": float(res.y)})
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
	_save_shot(_crop_center(await _capture_img(10), 420, 420), "motion_t0_4k.png", true)
	RenderingServer.global_shader_parameter_set(&"scene_t", 10.0)
	_save_shot(_crop_center(await _capture_img(10), 420, 420), "motion_t10_4k.png", true)

	# Reduce Motion pair (must be identical across t=0s and t=10s!)
	b.world.apply_sky_preview({"stage": 3, "companion": "", "star_style": "STB", "quality": quality,
		"gas_detail": true, "hs_dir_world": aim_dir, "reduce_motion": true, "viewport_height": float(res.y)})
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
	var rm0 := _crop_center(await _capture_img(10), 420, 420)
	_save_shot(rm0, "reduce_motion_t0_4k.png", true)
	RenderingServer.global_shader_parameter_set(&"scene_t", 10.0)
	var rm10 := _crop_center(await _capture_img(10), 420, 420)
	_save_shot(rm10, "reduce_motion_t10_4k.png", true)
	meta["reduce_motion_identical"] = rm0.get_data() == rm10.get_data()
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)

	# Reduce Flashing & Low quality
	b.world.apply_sky_preview({"stage": 3, "companion": "", "star_style": "STB", "quality": quality,
		"gas_detail": true, "hs_dir_world": aim_dir, "reduce_flashing": true, "viewport_height": float(res.y)})
	_save_shot(_crop_center(await _capture_img(10), 420, 420), "reduce_flashing_4k.png", true)
	b.world.apply_sky_preview({"stage": 3, "companion": "", "star_style": "STB", "quality": "low",
		"gas_detail": false, "hs_dir_world": aim_dir, "viewport_height": float(res.y)})
	_save_shot(_crop_center(await _capture_img(10), 420, 420), "low_quality_4k.png", true)

	# 3-frame slow orbit across longitude / off-axis margin (checks zero seam / zero shimmer / zero star leakage)
	b.world.apply_sky_preview({"stage": 3, "companion": "P1", "galaxy_res": 2048, "star_style": "STB",
		"quality": quality, "gas_detail": true, "hs_dir_world": aim_dir,
		"gal_dir_world": (Basis(Vector3.UP, deg_to_rad(14.0)) * aim_dir).normalized(),
		"animate_disc": false, "viewport_height": float(res.y)})
	for k in 3:
		var odir := (Basis(Vector3.UP, deg_to_rad(-8.0 + float(k) * 8.0)) * aim_dir).normalized()
		cam.look_at_from_position(Vector3(0, 600, 0), Vector3(0, 600, 0) + odir * 100.0, Vector3.UP)
		_save_shot(_crop_center(await _capture_img(10), 640, 420), "orbit_%d_4k.png" % k, true)

	_write_json("heroes_4k_meta.json", meta)
	b.queue_free()
	await _frames(4)


func _part_battle_1080() -> void:
	# Full in-battle cohesion at 1920x1080: before baseline, Stages 1..3 at Cam 170 and Cam 26,
	# ship transiting Hollow Sun at Cam 26, V2 hull reflection close-up, 1080p P1 mip check, 1080p ST-B pair.
	var b = await _spawn_battle(2662, {"rock": "stone", "planet": 4}, "deathless",
		["d_harvester", "d_jackal", "d_scythe"], "storm", quality)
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

	# 1. Before baseline (preview off) at Cam 170
	b.cam.r = 170.0
	b.cam.t = ship_focus
	b.cam.snap()
	b.world.apply_sky_preview({"stage": 0, "companion": "", "star_style": "legacy", "gas_detail": false, "quality": quality})
	_save_shot(await _capture_img(24), "battle_before_c170.png", true)

	# 2. Stages 1, 2, 3 at Cam 170 and Cam 26 with P1 + ST-B + gas detail
	# Frame Sun in upper-right open sky and P1 galaxy in upper-left open sky relative to Cam 170 home view
	var hs_battle_dir := Vector3(0.32, -0.22, -0.92).normalized()
	var gal_battle_dir := Vector3(-0.34, -0.24, -0.91).normalized()
	for st in [1, 2, 3]:
		b.world.apply_sky_preview({"stage": st, "companion": "P1", "galaxy_res": 2048, "star_style": "STB",
			"quality": quality, "gas_detail": true, "hs_dir_world": hs_battle_dir, "gal_dir_world": gal_battle_dir,
			"gal_width_deg": 4.8, "animate_disc": false, "viewport_height": float(res.y)})
		b.cam.r = 170.0
		b.cam.t = ship_focus
		b.cam.snap()
		_save_shot(await _capture_img(20), "battle_hs%d_c170.png" % st, true)
		b.cam.r = 26.0
		b.cam.t = flagship.position if flagship != null else ship_focus
		b.cam.snap()
		_save_shot(await _capture_img(20), "battle_hs%d_c26.png" % st, true)

	# 3. Ship silhouette transiting directly in front of Stage 3 Hollow Sun at Cam 26 (bloom discipline check)
	b.hud.visible = false
	if flagship != null:
		var eye: Vector3 = flagship.position + Vector3(-14.0, 5.5, 22.0)
		var to_ship: Vector3 = (flagship.position + Vector3(0.0, 1.0, 0.0) - eye).normalized()
		b.cam.look_at_from_position(eye, flagship.position + Vector3(0.0, 1.0, 0.0), Vector3.UP)
		b.world.apply_sky_preview({"stage": 3, "companion": "P1", "galaxy_res": 2048, "star_style": "STB",
			"quality": quality, "gas_detail": true, "hs_dir_world": to_ship, "animate_disc": false, "viewport_height": float(res.y)})
		_save_shot(await _capture_img(20), "ship_transit_c26.png", true)

	# 4. V2 Hull reflection close-up (Eclipse flagship/cruiser showing Hollow Sun reflection glint without browning)
	var refl_target = eclipse_ship if eclipse_ship != null else flagship
	if refl_target != null:
		var reye: Vector3 = refl_target.position + Vector3(16.0, 9.0, 18.0)
		b.cam.look_at_from_position(reye, refl_target.position, Vector3.UP)
		b.world.apply_sky_preview({"stage": 3, "companion": "P1", "galaxy_res": 2048, "star_style": "STB",
			"quality": quality, "gas_detail": true, "hs_dir_world": Vector3(0.45, 0.55, 0.70).normalized(),
			"animate_disc": false, "viewport_height": float(res.y)})
		_save_shot(await _capture_img(24), "hull_reflection_c26.png", true)

	# 5. 1080p P1 mip-chain check & 1080p ST-B stars before/after
	for v in b.views.values(): v.visible = false
	if b.board != null: b.board.visible = false
	var open_dir := Vector3(0.18, 0.22, -0.958).normalized()
	b.cam.look_at_from_position(Vector3(0, 600, 0), Vector3(0, 600, 0) + open_dir * 100.0, Vector3.UP)
	b.world.apply_sky_preview({"stage": 0, "companion": "P1", "galaxy_res": 2048, "star_style": "STB",
		"quality": quality, "gas_detail": true, "gal_dir_world": open_dir, "gal_width_deg": 5.2,
		"gal_roll_deg": -8.0, "viewport_height": float(res.y)})
	_save_shot(_crop_center(await _capture_img(14), 440, 320), "p1_1080_mip.png", true)

	b.world.apply_sky_preview({"stage": 0, "companion": "", "star_style": "legacy", "quality": quality,
		"gas_detail": false, "viewport_height": float(res.y)})
	_save_shot(_crop_center(await _capture_img(12), 520, 420), "stars_before_1080.png", true)
	b.world.apply_sky_preview({"stage": 0, "companion": "", "star_style": "STB", "quality": quality,
		"gas_detail": true, "viewport_height": float(res.y)})
	_save_shot(_crop_center(await _capture_img(12), 520, 420), "stars_after_1080.png", true)

	b.queue_free()
	await _frames(4)


func _part_banding() -> void:
	# Folded issue #1502 banding verification: nebula_storm and deep_storm sky captures + bake format/level stats.
	var views := [
		["nebula_storm", {"rock": "ice", "planet": 2}, "voidsworn", 1502],
		["deep_storm", {"rock": "carbon", "planet": 6}, "deathless", 1503],
	]
	var report := {"renderer": RenderingServer.get_current_rendering_method(), "views": {}}
	for vcfg in views:
		var vname: String = vcfg[0]
		var b = await _spawn_battle(int(vcfg[3]), vcfg[1], String(vcfg[2]),
			["d_harvester", "d_jackal"], "storm", quality)
		if b == null:
			quit(1)
			return
		b.hud.visible = false
		for v in b.views.values(): v.visible = false
		if b.board != null: b.board.visible = false
		# Aim toward the baked nebula core + sun halo
		var aim := (Basis(Vector3.UP, b.world._yaw) * (b.world.setting["feature"] as Vector3)).normalized()
		b.cam.look_at_from_position(Vector3(0, 600, 0), Vector3(0, 600, 0) + aim * 100.0, Vector3.UP)
		var img_gas := await _capture_img(16)
		_save_shot(img_gas, "banding_%s_gas.png" % vname, true)
		# Aim toward key sun halo
		b.cam.look_at_from_position(Vector3(0, 600, 0), Vector3(0, 600, 0) + WORLD.SUN.normalized() * 100.0, Vector3.UP)
		var img_sun := await _capture_img(16)
		_save_shot(img_sun, "banding_%s_sun.png" % vname, true)
		var neb_tex: Texture2D = b.world._sky_tex
		var fmt_id := -1
		if neb_tex is ImageTexture and (neb_tex as ImageTexture).get_image() != null:
			fmt_id = (neb_tex as ImageTexture).get_image().get_format()
		report["views"][vname] = {"sky_tex_format": fmt_id, "is_rgbah": fmt_id == Image.FORMAT_RGBAH}
		b.queue_free()
		await _frames(6)
	_write_json("banding_metrics.json", report)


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


func _measure_case(b, label: String, cam_r: float, focus: Vector3, animate: bool) -> Dictionary:
	b.cam.r = cam_r
	b.cam.t = focus
	b.cam.snap()
	var vrid := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vrid, true)
	for i in 45:
		if animate: RenderingServer.global_shader_parameter_set(&"scene_t", float(i) * 0.0167)
		await process_frame
	var gpus: Array = []
	var frames: Array = []
	var draws: Array = []
	var last := Time.get_ticks_usec()
	for i in 120:
		if animate: RenderingServer.global_shader_parameter_set(&"scene_t", float(45 + i) * 0.0167)
		await process_frame
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		frames.append((now - last) / 1000.0)
		last = now
		gpus.append(RenderingServer.viewport_get_measured_render_time_gpu(vrid))
		draws.append(RenderingServer.viewport_get_render_info(vrid, 0, 2))
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)
	var tex_mib := float(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)) / (1024.0 * 1024.0)
	return {
		"label": label,
		"cam_r": cam_r,
		"gpu_median_ms": snappedf(_median(gpus), 0.001),
		"gpu_p95_ms": snappedf(_p95(gpus), 0.001),
		"frame_median_ms": snappedf(_median(frames), 0.001),
		"frame_p95_ms": snappedf(_p95(frames), 0.001),
		"draw_calls": int(_median(draws)),
		"texture_mib": snappedf(tex_mib, 0.1),
		"passes_12_5ms_gate": _median(gpus) <= 12.5,
	}


func _part_timing() -> void:
	# GPU-solo steady-state timing against RULEBOOK 3.9 (12.5 ms gate) at both Cam 170 and Cam 26.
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
	var hs_dir := Vector3(0.32, -0.22, -0.92).normalized()
	var gal_dir := Vector3(-0.34, -0.24, -0.91).normalized()

	var rows := {}
	for spec in [
		["baseline", {"stage": 0, "companion": "", "star_style": "legacy", "gas_detail": false, "quality": quality}, false],
		["hs3_p1_stb_static", {"stage": 3, "companion": "P1", "galaxy_res": 2048, "star_style": "STB", "gas_detail": true,
			"hs_dir_world": hs_dir, "gal_dir_world": gal_dir, "animate_disc": false, "quality": quality, "viewport_height": float(res.y)}, false],
		["hs3_p1_stb_anim", {"stage": 3, "companion": "P1", "galaxy_res": 2048, "star_style": "STB", "gas_detail": true,
			"hs_dir_world": hs_dir, "gal_dir_world": gal_dir, "animate_disc": true, "quality": quality, "viewport_height": float(res.y)}, true],
	]:
		var key: String = spec[0]
		b.world.apply_sky_preview(spec[1])
		rows[key + "_c170"] = await _measure_case(b, key + "_c170", 170.0, focus, bool(spec[2]))
		rows[key + "_c26"] = await _measure_case(b, key + "_c26", 26.0, c26_focus, bool(spec[2]))

	var summary := {
		"resolution": "%dx%d" % [res.x, res.y],
		"quality": quality,
		"renderer": RenderingServer.get_current_rendering_method(),
		"adapter": RenderingServer.get_video_adapter_name(),
		"gate_ms": 12.5,
		"delta_c170_static_gpu_ms": snappedf(float(rows["hs3_p1_stb_static_c170"]["gpu_median_ms"]) - float(rows["baseline_c170"]["gpu_median_ms"]), 0.001),
		"delta_c170_anim_gpu_ms": snappedf(float(rows["hs3_p1_stb_anim_c170"]["gpu_median_ms"]) - float(rows["baseline_c170"]["gpu_median_ms"]), 0.001),
		"delta_c26_static_gpu_ms": snappedf(float(rows["hs3_p1_stb_static_c26"]["gpu_median_ms"]) - float(rows["baseline_c26"]["gpu_median_ms"]), 0.001),
		"delta_c26_anim_gpu_ms": snappedf(float(rows["hs3_p1_stb_anim_c26"]["gpu_median_ms"]) - float(rows["baseline_c26"]["gpu_median_ms"]), 0.001),
		"rows": rows,
	}
	var out_name := "timing_%dx%d.json" % [res.x, res.y]
	_write_json(out_name, summary)
	print("SKY_R512_TIMING %s c170_base=%.3fms c170_static=%.3fms (d=%.3fms) c170_anim=%.3fms (d=%.3fms) c26_static=%.3fms" % [
		summary["resolution"],
		rows["baseline_c170"]["gpu_median_ms"],
		rows["hs3_p1_stb_static_c170"]["gpu_median_ms"], summary["delta_c170_static_gpu_ms"],
		rows["hs3_p1_stb_anim_c170"]["gpu_median_ms"], summary["delta_c170_anim_gpu_ms"],
		rows["hs3_p1_stb_static_c26"]["gpu_median_ms"],
	])
	b.queue_free()
	await _frames(4)
