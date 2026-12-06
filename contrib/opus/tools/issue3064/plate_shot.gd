extends SceneTree
# Issue 3064: a cloud picture of the death debris plates in the game's renderer (Forward+, render/look.gd), dressed from a
# stand-in hull that wears a real ship's preview image as its colour map. It proves the plate shader compiles and shows
# paint outside, interior roles on the inner face and torn wall. Not the PC look: no real hull, sky or battle lights.
#   VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1280x720x24" godot --rendering-driver vulkan \
#     --resolution 1200x640 --path godot --script <abs path>/plate_shot.gd -- <out.png> <faction> <preview code> [age s]

const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const DEBRIS := preload("res://fx/layers/debris.gd")
const FRAGMENTS := preload("res://fx/fx_fragments.gd")
const RL := preload("res://render/look.gd")

var fx: FX
var out := "/tmp/plates.png"
var frames := 0


func _init() -> void:
	process_frame.connect(_setup, CONNECT_ONE_SHOT)


func _setup() -> void:
	var args := OS.get_cmdline_user_args()
	out = args[0] if args.size() > 0 else out
	var faction: String = args[1] if args.size() > 1 else "voidsworn"
	var code: String = args[2] if args.size() > 2 else "V16_37"
	var age := float(args[3]) if args.size() > 3 else 3.0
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
	cam.position = Vector3(0, 5.5, 7.5)
	cam.look_at(Vector3(0, 0, 0))
	cam.current = true
	fx = FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"camera": cam, "quality": "max", "unit": 1.0, "shake": 0.0, "seed": 3064})
	# The stand-in hull: a box wearing the ship preview as its colour map, kept out of view.
	var img := Image.load_from_file(ProjectSettings.globalize_path("res://assets/ships/previews/%s.jpg" % code))
	var paint := StandardMaterial3D.new()
	paint.albedo_texture = ImageTexture.create_from_image(img)
	paint.roughness = 0.6
	paint.metallic = 0.5
	var holder := Node3D.new()
	world.add_child(holder)
	holder.position = Vector3(0, 0, -400)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 3, 5)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	mesh.surface_set_material(0, paint)
	mi.mesh = mesh
	holder.add_child(mi)
	fx.add_ship("ship", holder, {"faction": faction, "cls": "Cruiser", "size": 1.0, "shielded": false})
	var s = fx.ship("ship")
	var r := RandomNumberGenerator.new()
	r.seed = 9
	# Twelve plates in a loose grid, each turned so the outer paint, the inner face and the torn wall all show.
	for i in 12:
		var site := Vector3(-8.0 + (i % 6) * 3.2, 1.5, -1.5 + (i / 6) * 3.0) + holder.position
		var piece: Dictionary = DEATH._debris_spec(s).duplicate()
		piece["surface_finish"] = FRAGMENTS.plate_source(s, site, Vector3.UP)
		var plate := MeshInstance3D.new()
		plate.mesh = DEATH.shard_mesh(r, 1.6)[0]
		world.add_child(plate)
		plate.position = Vector3(-3.5 + (i % 4) * 2.3, 0.0, -2.0 + (i / 4) * 2.0)
		plate.rotation = Vector3(r.randf_range(-1.2, 1.2) + (PI if i % 3 == 2 else 0.0), r.randf() * TAU, r.randf_range(-0.6, 0.6))
		DEBRIS.dress_plate(fx, plate, piece, DEATH._debris_rim(piece))
		plate.set_instance_shader_parameter("spawn_t", -age)
	RenderingServer.global_shader_parameter_set("scene_t", 0.0)
	process_frame.connect(_tick)


func _tick() -> void:
	frames += 1
	if frames == 8:
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(out)
		print("PLATE_SHOT ", out)
		quit()
