extends SceneTree
# Issue 3217: stills of the 3D Hollow Sun (world.gd dead_star: disc, haze, lens quad) from battle-like cameras, so the
# lens borders and the disc seam can be checked before and after. Cloud: lavapipe Forward+ under xvfb.
#   godot --rendering-driver vulkan --path godot --resolution 1280x720 --script <abs>/lens_shot.gd -- <abs out prefix> [t]
const WORLD := preload("res://world/world.gd")
const Stamp := preload("res://tools/picture_provenance.gd")

# label, camera eye, look-at point (the hole sits at HOLE); a battle board's dead star is about 100-200 units off centre
const HOLE := Vector3(110.0, -10.0, -150.0)
const VIEWS := [
	["c170_board", Vector3(0.0, 95.0, 141.0), Vector3(0.0, 0.0, 0.0)],
	["c170_hole_low_right", Vector3(-40.0, 95.0, 141.0), Vector3(-30.0, 10.0, -30.0)],
	["c170_level", Vector3(110.0, 30.0, 120.0), Vector3(110.0, -10.0, -150.0)],
	["c26_hole_off_right", Vector3(-20.0, 14.0, -100.0), Vector3(-50.0, 0.0, -150.0)],
	["c26_hole_edge", Vector3(10.0, 14.0, -40.0), Vector3(-20.0, 0.0, -150.0)],
	["c26_near_hole", Vector3(110.0, 25.0, 40.0), Vector3(80.0, -5.0, -150.0)],
	["c170_hole_corner", Vector3(-60.0, 95.0, 60.0), Vector3(-20.0, 0.0, -60.0)],
	["c170_hole_bottom", Vector3(110.0, 160.0, -20.0), Vector3(100.0, 80.0, -150.0)],
	["seam_top_down", Vector3(110.0, 240.0, -60.0), Vector3(110.0, -10.0, -150.0)],
	["c26_hole_just_off_right", Vector3(-10.0, 14.0, -60.0), Vector3(-45.0, 0.0, -150.0)],
	["c170_hole_just_off_right", Vector3(-140.0, 95.0, 60.0), Vector3(-60.0, 0.0, -110.0)],
]

func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var out: String = args[0] if args.size() > 0 else "/tmp/lens3217"
	var t := float(args[1]) if args.size() > 1 else 12.0
	await process_frame
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.glow_enabled = true
	var we := WorldEnvironment.new()
	we.environment = env
	root.add_child(we)
	var world: Node3D = WORLD.new()
	root.add_child(world)
	world.build_hollow_sun_backdrop(env, HOLE, 1.0)
	# a ship-sized grey block beside the hole (near pixels must stay unbent)
	var box := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(12, 4, 30)
	box.mesh = bm
	box.position = Vector3(-35.0, 0.0, -150.0)
	root.add_child(box)
	for p in [Vector3(30.0, 5.0, -200.0), Vector3(60.0, 20.0, -260.0), Vector3(-10.0, -5.0, -240.0)]:
		var rk := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 5.0
		sm.height = 10.0
		rk.mesh = sm
		rk.position = p
		root.add_child(rk)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.8, 0.6, 0.0)
	root.add_child(sun)
	var cam := Camera3D.new()
	cam.fov = 45.0
	cam.far = 20000.0
	root.add_child(cam)
	cam.current = true
	RenderingServer.global_shader_parameter_set(&"scene_t", t)
	for v in VIEWS:
		cam.look_at_from_position(v[1], v[2], Vector3.UP)
		RenderingServer.global_shader_parameter_set(&"cam_eye", cam.global_position)
		RenderingServer.global_shader_parameter_set(&"cam_fwd", -cam.global_basis.z)
		RenderingServer.global_shader_parameter_set(&"cam_near", cam.near)
		for i in 6:
			await process_frame
		await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		Stamp.save_png(img, "%s_%s.png" % [out, v[0]], "cloud direction check")
		print("lens3217: saved ", v[0])
	quit(0)
