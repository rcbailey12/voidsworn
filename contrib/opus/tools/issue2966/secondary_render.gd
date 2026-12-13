extends SceneTree
# Issue 2966 r10: one Sunward wreck secondary (layers/core.gd sunward_chain_blast, tell off, as fx_death.gd _secondary_on
# fires it) through the game's renderer (Forward+, render/look.gd AgX and glow) on a stand-in box hull, at +0.02, +0.08,
# +0.2 and +0.4 s. hot = 1 draws the fireball hot as before run 10 (the before picture). Copied from
# contrib/opus/tools/issue2908/fire_render.gd. Not the PC look: no real hull, sky or battle lights.
#   VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1280x720x24" godot --rendering-driver vulkan \
#     --resolution 960x600 --path godot --script <abs path>/secondary_render.gd -- <out prefix> [cam] [hot 0|1]

const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const RL := preload("res://render/look.gd")
const CAMRIG := preload("res://render/camera_rig.gd")
const TIMES := [0.02, 0.08, 0.20, 0.40]
const CORE := preload("res://fx/layers/core.gd")

var fx: FX
var cam
var stage := 0
var wait := 0
var t0 := 5.0
var prefix := "/tmp/fire"
var p := Vector3(0.0, 1.5, 0.0)


func _init() -> void:
	process_frame.connect(_setup, CONNECT_ONE_SHOT)


func _setup() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0: prefix = args[0]
	var r := float(args[1]) if args.size() > 1 else 26.0
	CORE.wreck_secondary_hot = args.size() > 2 and args[2] == "1"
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
	cam = CAMRIG.new()
	world.add_child(cam)
	cam.input_enabled = false
	cam.keyboard_enabled = false
	cam.current = true
	cam.a = -PI / 2.0
	cam.b = 0.98
	cam.r = r
	cam.t = Vector3(p.x, 0.0, p.z)
	cam.snap()
	fx = FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"camera": cam, "quality": "max", "unit": 1.0, "reduce_flashing": false, "shake": 0.0, "seed": 20261026})
	fx.now = t0
	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color(0.29, 0.27, 0.25)
	paint.metallic = 0.3
	paint.roughness = 0.55
	var ship := Node3D.new()
	world.add_child(ship)
	var hull := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(12, 3, 4)
	mesh.subdivide_width = 14
	var baked := ArrayMesh.new()
	baked.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh.get_mesh_arrays())
	baked.surface_set_material(0, paint)
	hull.mesh = baked
	ship.add_child(hull)
	var core := Marker3D.new()
	core.name = "hp_core"
	ship.add_child(core)
	fx.add_ship("V16_37", ship, {"cls": "Cruiser", "faction": "voidsworn", "size": 1.0, "meshes": [hull], "cut_on_arrival": false})
	var s = fx.ship("V16_37")
	process_frame.connect(_tick.bind(s))


func _tick(s) -> void:
	wait += 1
	if stage == 0:
		if wait < 4: return
		var frame: Transform3D = s.xf()
		CORE.sunward_chain_blast(fx, s, p, Vector3.UP, frame, "cruiser", 0.33, DEATH.boom_col(s, "spark", Color(1.0, 0.6, 0.3)), false)
		stage = 1
		wait = 0
		return
	if stage > TIMES.size():
		quit()
		return
	var target: float = t0 + float(TIMES[stage - 1])
	if fx.now < target - 0.0005:
		# Small steps, so every timed callback (side lobes, puffs, sparks) lands as in game.
		fx.step(minf(1.0 / 120.0, maxf(target - fx.now, 0.0005)))
		wait = 0
		return
	if wait < 3: return
	var img := root.get_texture().get_image()
	img.save_png("%s_t%02d_c%d.png" % [prefix, int(round(float(TIMES[stage - 1]) * 100.0)), int(cam.r)])
	print("SECONDARY_RENDER +%.2f s at fx %.3f" % [float(TIMES[stage - 1]), fx.now - t0])
	stage += 1
	wait = 0
