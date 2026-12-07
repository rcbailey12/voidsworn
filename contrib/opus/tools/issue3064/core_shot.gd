extends SceneTree
# Issue 3064 run 2: the shared death core card (layers/core.gd CORE_BODY) of a cruiser death in the game's renderer, at
# four ages across one frame, over a stand-in hull strip so its size reads against the hull length. Cloud Forward+ only:
# no battle sky or lights. Before/after: run once on main's core.gd and once on the head.
#   VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1280x720x24" godot --rendering-driver vulkan \
#     --resolution 1280x480 --path godot --script <abs path>/core_shot.gd -- <out.png> <faction> [camera distance, 70] [beat, 1]
#     (run 3: a far camera, about 400, shows the pixel floor at battle distance)

const FX := preload("res://fx/fx.gd")
const RL := preload("res://render/look.gd")
const CORE := preload("res://fx/layers/core.gd")

var out := "/tmp/core.png"
var frames := 0
var fx


func _init() -> void:
	process_frame.connect(_setup, CONNECT_ONE_SHOT)


func _setup() -> void:
	var args := OS.get_cmdline_user_args()
	out = args[0] if args.size() > 0 else out
	var faction: String = args[1] if args.size() > 1 else "hegemony"
	var world := Node3D.new()
	root.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.030, 0.040, 0.075)
	var key := DirectionalLight3D.new()
	var fill := DirectionalLight3D.new()
	world.add_child(key)
	world.add_child(fill)
	RL.apply(env, key, fill, {"quality": "high"})
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.fov = 45.0
	cam.position = Vector3(0, 0, float(args[2]) if args.size() > 2 else 70.0)
	cam.current = true
	fx = FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"camera": cam, "quality": "high", "unit": 1.0, "shake": 0.0, "seed": 3064})
	# Four hull strips, 20 long (the hull length), each with one core at a different age.
	var ship_holder := Node3D.new()
	world.add_child(ship_holder)
	ship_holder.position = Vector3(0, 0, -900)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 3, 5)
	mi.mesh = box
	ship_holder.add_child(mi)
	fx.add_ship("ship", ship_holder, {"faction": faction, "cls": "Cruiser", "size": 1.0, "shielded": false})
	var s = fx.ship("ship")
	var grey := StandardMaterial3D.new()
	grey.albedo_color = Color(0.35, 0.36, 0.38)
	for i in 4:
		var y := 21.0 - i * 14.0
		var strip := MeshInstance3D.new()
		var sb := BoxMesh.new()
		sb.size = Vector3(20, 2.2, 3)
		strip.mesh = sb
		strip.material_override = grey
		world.add_child(strip)
		strip.position = Vector3(0, y, -6)
		var beat := float(OS.get_cmdline_user_args()[3]) if OS.get_cmdline_user_args().size() > 3 else 1.0
		CORE.death_body(fx, s, Vector3(0, y, 0), Vector3.UP, -[0.08, 0.2, 0.35, 0.5][i] * (1.0 if beat == 1.0 else 0.4), "cruiser",
			false, null, beat, 0.66 if beat == 1.0 else 0.27)
	RenderingServer.global_shader_parameter_set("scene_t", 0.0)
	process_frame.connect(_tick)


func _tick() -> void:
	frames += 1
	if frames == 8:
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(out)
		print("CORE_SHOT ", out)
		quit()
