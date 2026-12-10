extends SceneTree
# Issue 3139 run 1: a whole Meridian death (fx.death, the strained story, the real cut) on a stand-in box hull the size of
# H10_23, through the game's renderer path (Forward+, render/look.gd AgX and glow), stills at kill +0.1, +0.6 and +1.2 s
# (the tell), then split +0.05, +0.15, +0.3, +0.6, +1.2 and +2.0 s (a capital's split comes about 2.2 s after the kill). Run once on main and once on the head for today vs head. Not the PC look: no real hull, sky or
# battle lights; the PC rows are godot/bench/look_moments_3139.json (OPUS3139_DEATH.bat).
#   VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1280x720x24" godot --rendering-driver vulkan \
#     --resolution 960x540 --path godot --script <abs path>/death_render.gd -- <abs out prefix> [cam radius, 60] [faction]

const FX := preload("res://fx/fx.gd")
const RL := preload("res://render/look.gd")
const CAMRIG := preload("res://render/camera_rig.gd")
const TELL := [0.10, 0.60, 1.20]
const SPLIT := [0.05, 0.15, 0.30, 0.60, 1.20, 2.00]

var fx: FX
var cam
var stage := 0
var wait := 0
var t_kill := 0.0
var t_split := -1.0
var prefix := "/tmp/d3139"
var s


func _init() -> void:
	process_frame.connect(_setup, CONNECT_ONE_SHOT)


func _setup() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0: prefix = args[0]
	var r := float(args[1]) if args.size() > 1 else 60.0
	var faction: String = args[2] if args.size() > 2 else "hegemony"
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
	cam.t = Vector3.ZERO
	cam.snap()
	fx = FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"camera": cam, "quality": "high", "unit": 1.0, "reduce_flashing": false, "shake": 0.0, "seed": 3139})
	fx.dstate["physics_on"] = true
	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color(0.30, 0.32, 0.35)   # a darkened Directorate grey, so the light reads against it
	paint.metallic = 0.4
	paint.roughness = 0.48
	var ship := Node3D.new()
	world.add_child(ship)
	var hull := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(21, 3.7, 6)
	mesh.subdivide_width = 19
	mesh.subdivide_height = 3
	mesh.subdivide_depth = 5
	hull.mesh = mesh
	hull.set_surface_override_material(0, paint)
	ship.add_child(hull)
	fx.add_ship("k", ship, {"cls": "Battleship", "faction": faction, "size": 1.0})
	s = fx.ship("k")
	process_frame.connect(_tick)


func _tick() -> void:
	wait += 1
	if stage == 0:
		fx.step(1.0 / 60.0)
		if not (s.get_meta("cut_job", {}) as Dictionary).get("built", false) and wait < 3600: return
		fx.death("k", "blast")
		t_kill = fx.now
		stage = 1
		wait = 0
		return
	var n_tell := TELL.size()
	if stage > n_tell + SPLIT.size():
		quit()
		return
	if stage > n_tell and t_split < 0.0:
		fx.step(1.0 / 120.0)
		if s.has_meta("death_hidden"): t_split = fx.now
		wait = 0
		return
	var tag := ("k%02d" % int(round(float(TELL[stage - 1]) * 100.0))) if stage <= n_tell \
		else ("s%03d" % int(round(float(SPLIT[stage - 1 - n_tell]) * 100.0)))
	var target: float = t_kill + float(TELL[stage - 1]) if stage <= n_tell else t_split + float(SPLIT[stage - 1 - n_tell])
	if fx.now < target - 0.0005:
		fx.step(minf(1.0 / 120.0, maxf(target - fx.now, 0.0005)))
		if t_split < 0.0 and s.has_meta("death_hidden"): t_split = fx.now
		wait = 0
		return
	if wait < 3: return
	var img := root.get_texture().get_image()
	img.save_png("%s_%s_c%d.png" % [prefix, tag, int(cam.r)])
	print("D3139_RENDER %s (split at kill +%.2f s)" % [tag, t_split - t_kill if t_split >= 0.0 else -1.0])
	stage += 1
	wait = 0
