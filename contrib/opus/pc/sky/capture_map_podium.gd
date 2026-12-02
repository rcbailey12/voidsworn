extends SceneTree
# Standalone before/after capture helper for Campaign Map (Sector 3) and Flagship Podium Hollow Sun.
# Runs identically on both BEFORE_SHA (main) and AFTER_SHA (neon/issue-2662) checkouts:
#   godot --path <checkout>/godot --rendering-method forward_plus --resolution 1280x720 \
#     --script <abs_path>/capture_map_podium.gd -- --out DIR --prefix before|after

const WORLD := preload("res://world/world.gd")
const SKY := preload("res://world/world_sky.gd")
const MAP_SYS := preload("res://ui/campaign/map3d_system.gd")

var out := ""
var prefix := "after"
var started := 0


func _init() -> void:
	started = Time.get_ticks_msec()
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _process(_delta: float) -> bool:
	if Time.get_ticks_msec() - started > 300000:
		printerr("capture_map_podium: timeout")
		quit(1)
	return false


func _frames(n: int) -> void:
	for i in n:
		await process_frame


func _capture_img(settle := 24) -> Image:
	var n := 2 if DisplayServer.get_name() == "headless" else settle
	await _frames(n)
	if DisplayServer.get_name() == "headless":
		await process_frame
		var fallback := Image.create(1280, 720, false, Image.FORMAT_RGBA8)
		fallback.fill(Color(0.01, 0.01, 0.02, 1.0))
		return fallback
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _run() -> void:
	var argv := OS.get_cmdline_user_args()
	for i in argv.size() - 1:
		match argv[i]:
			"--out": out = argv[i + 1]
			"--prefix": prefix = argv[i + 1]
	if out == "":
		printerr("capture_map_podium: missing --out")
		quit(1)
		return
	DirAccess.make_dir_recursive_absolute(out)
	root.mode = Window.MODE_WINDOWED
	root.size = Vector2i(1280, 720)
	root.content_scale_size = Vector2i(1280, 720)
	await _frames(4)
	RenderingServer.global_shader_parameter_set(&"scene_t", 0.0)

	# 1. Campaign Map Sector 3 Hollow Sun + map_sky()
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
	preload("res://tools/picture_provenance.gd").save_png(map_img, out.path_join("%s_map_hollow_sun.png" % prefix), preload("res://tools/picture_provenance.gd").capture_stage(), true)
	map_root.queue_free()
	await _frames(6)

	# 2. Flagship Podium Hollow Sun (world.build_hollow_sun_backdrop)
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
	preload("res://tools/picture_provenance.gd").save_png(pod_img, out.path_join("%s_podium_hollow_sun.png" % prefix), preload("res://tools/picture_provenance.gd").capture_stage(), true)
	pod_root.queue_free()
	await _frames(4)
	WORLD.clear_static()
	print("MAP_PODIUM_DONE prefix=%s" % prefix)
	quit(0)
