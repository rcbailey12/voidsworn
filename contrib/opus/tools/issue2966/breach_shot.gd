extends SceneTree
# Issue 2966 r12: a light Forward+ still of a written ship GLB holding the breach row's hull state (the PC row
# c2966_V16_37_breach: mid section at 30 percent, sync_t), framed on each open mouth, for a cloud before/after of the
# breach glare and lip when the full look bench is too slow on lavapipe. Same rig as godot/bench/wreck_split_shot.gd
# (one key, one fill, no sky, no grade): direction checks only, the PC pilot is the proof.
#   VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a godot --rendering-driver vulkan --path godot \
#       --script <abs path>/breach_shot.gd -- <ship.glb> <out dir> [key energy, default 6.9] [distance in R, default 7]
# Writes <out>/breach_m<i>_<view>.png for the biggest mouths, and prints each mouth's R and the pixels over 220.
const FX = preload("res://fx/fx.gd")
const ROOT = preload("res://tools/ci/world_root.gd")
const HULL = preload("res://fx/fx_hull.gd")
const BREACH = preload("res://fx/fx_breach.gd")


func _init() -> void:
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out := args[1]
	DirAccess.make_dir_recursive_absolute(out)
	var key_e := float(args[2]) if args.size() > 2 else 6.9
	var dist := float(args[3]) if args.size() > 3 else 7.0
	root.size = Vector2i(1600, 900)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	doc.append_from_file(args[0], state)
	var ship: Node3D = doc.generate_scene(state)
	var world := Node3D.new()
	root.add_child(world)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.02, 0.03, 0.06)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.32, 0.36, 0.45)
	env.environment.ambient_light_energy = 0.15
	env.environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	# a sky to reflect, so a glossy face shows as it would under the game's sky
	env.environment.reflected_light_source = Environment.REFLECTION_SOURCE_BG
	world.add_child(env)
	var key := DirectionalLight3D.new()
	key.light_energy = key_e
	key.shadow_enabled = true
	key.rotation_degrees = Vector3(-48, 35, 0)
	world.add_child(key)
	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.7
	fill.light_color = Color(0.6, 0.7, 1.0)
	fill.rotation_degrees = Vector3(-20, -140, 0)
	world.add_child(fill)
	HULL.separate_imported_rooms(ship)
	var holder := ROOT.hold(world, ship, -1.0, -1.0)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"death_story": "strain", "quality": "high", "camera": null, "shake": 0.0})
	fx.add_ship("p", holder, {"faction": "voidsworn", "cls": "Cruiser", "size": 0.8})
	var s = fx.ship("p")
	for i in 72:
		fx.step(1.0 / 60.0)
		await process_frame
	fx.sync_ship("p", {"hp": 70, "maxHp": 100, "sh": [0, 0, 0, 0], "sec": {"prow": {"max": 100, "hp": 100},
		"mid": {"max": 100, "hp": 30}, "eng": {"max": 100, "hp": 100}}})
	for i in 600:
		fx.step(1.0 / 60.0)
		if i % 5 == 0:
			await process_frame
		if i > 30 and fx.now > float(s.busy_until) + 0.1:
			break
	for k in 3:
		s.flush_damage(fx)
		fx.step(1.0 / 60.0)
		await process_frame
	var mouths: Array = BREACH.open_mouths(s)
	mouths.sort_custom(func(a, b): return float(a["R"]) > float(b["R"]))
	print("mouths ", mouths.size())
	var cam := Camera3D.new()
	cam.fov = 30.0
	cam.far = 4000.0
	world.add_child(cam)
	cam.make_current()
	for mi in mini(mouths.size(), 2):
		var m: Dictionary = mouths[mi]
		var c: Vector3 = s.to_world(m["c"])
		var n: Vector3 = (s.to_world(m["c"] + m["n"]) - c).normalized()
		var R := float(m["R"]) * (s.to_world(Vector3.ZERO + Vector3.RIGHT).distance_to(s.to_world(Vector3.ZERO)))
		var side := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
		var views := {"face": n, "oblique": (n + side * 0.9 + Vector3.UP * 0.2).normalized(), "graze": (n * 0.55 - side).normalized()}
		for vn in views:
			cam.global_position = c + (views[vn] as Vector3) * R * dist
			cam.look_at(c, Vector3.UP if absf((views[vn] as Vector3).y) < 0.95 else Vector3.RIGHT)
			for k in 4:
				await process_frame
			await RenderingServer.frame_post_draw
			var img := root.get_texture().get_image()
			var over := 0
			for y in range(0, img.get_height(), 1):
				for x in range(0, img.get_width(), 1):
					var col := img.get_pixel(x, y)
					if col.r8 > 220 and col.g8 > 220 and col.b8 > 220: over += 1
			print("mouth %d R %.3f view %s px_over_220 %d" % [mi, R, vn, over])
			img.save_png(out.path_join("breach_m%d_%s.png" % [mi, vn]))
	quit(0)
