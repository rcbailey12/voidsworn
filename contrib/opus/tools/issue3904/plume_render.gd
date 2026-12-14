extends SceneTree
# Issue 3904: the main drive (throat card + plume) through the game's own renderer path (Forward+, render/look.gd AgX
# and glow), on a stand-in box hull with two Sunward-sized open bells (or one bell per faction with FACTION=...).
# Parked and cruise, broadside (cam 26 and 170) and stern three-quarter (shot9 view), with 6 consecutive 30 fps
# cruise frames for the strobe check. Not the PC look: no real hull, sky or battle lights.
#   VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1280x720x24" godot --rendering-driver vulkan \
#     --resolution 960x540 --path godot --script <abs path>/plume_render.gd -- <abs out prefix> [faction]

const FX := preload("res://fx/fx.gd")
const RL := preload("res://render/look.gd")
const CAMRIG := preload("res://render/camera_rig.gd")
const HULL_LEN := 14.5
const R := 0.055
const RECESS := 0.026
const INNER_R := 0.0275
const STEP := 1.0 / 30.0

var fx: FX
var cam
var body: Node3D
var prefix := "/tmp/plume3904"
var faction := "voidsworn"
var shots: Array = []   # [name, state, cam_az_deg, pitch_deg, r, frames]
var si := 0
var frame_i := 0
var wait := 0
var phase := "settle"
var settle_left := -1
var moving := false


func _init() -> void:
	process_frame.connect(_setup, CONNECT_ONE_SHOT)


func _bell(parent: Node3D, pos: Vector3, mat: Material) -> MeshInstance3D:
	# An open cone: the floor (the throat plate) at the recess, the wide mouth at the exit point, axis along -X.
	var cm := CylinderMesh.new()
	cm.top_radius = INNER_R
	cm.bottom_radius = R
	cm.height = RECESS
	cm.cap_top = true
	cm.cap_bottom = false
	cm.radial_segments = 40
	var mi := MeshInstance3D.new()
	mi.mesh = cm
	mi.material_override = mat
	parent.add_child(mi)
	# CylinderMesh axis is +Y with top at +Y: turn +Y onto +X (forward) so the top (floor) is forward, the mouth aft.
	mi.rotation_degrees = Vector3(0, 0, -90)
	mi.position = pos + Vector3(RECESS * 0.5, 0, 0)
	return mi


func _setup() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() > 0: prefix = args[0]
	if args.size() > 1: faction = args[1]
	var world := Node3D.new()
	root.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.030, 0.040, 0.075)
	var key := DirectionalLight3D.new()
	var fill := DirectionalLight3D.new()
	world.add_child(key)
	world.add_child(fill)
	key.rotation_degrees = Vector3(-40, 35, 0)
	fill.rotation_degrees = Vector3(-20, -140, 0)
	RL.apply(env, key, fill, {"quality": "high"})
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	cam = CAMRIG.new()
	world.add_child(cam)
	cam.input_enabled = false
	cam.keyboard_enabled = false
	cam.current = true
	fx = FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"camera": cam, "quality": "max", "unit": 1.0, "reduce_flashing": false, "shake": 0.0, "seed": 20261213})
	fx.now = 5.0
	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color(0.20, 0.19, 0.18)
	paint.metallic = 0.5
	paint.roughness = 0.5
	paint.cull_mode = BaseMaterial3D.CULL_DISABLED
	body = Node3D.new()
	body.name = "fixture"
	world.add_child(body)
	var hull_root := Node3D.new()
	hull_root.name = "hull"
	hull_root.scale = Vector3.ONE * HULL_LEN
	body.add_child(hull_root)
	var hull := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(1.0, 0.24, 0.34)
	hull.mesh = bm
	hull.material_override = paint
	hull_root.add_child(hull)
	var meshes: Array = [hull]
	var zs := [-0.09, 0.09] if faction == "voidsworn" else [0.0]
	for i in zs.size():
		var pos := Vector3(-0.5 - RECESS * 1.25, 0.0, float(zs[i]))   # the whole bell stands aft of the hull's end face
		meshes.append(_bell(hull_root, pos, paint))
		var hp := Node3D.new()
		hp.name = "hp_eng_%d" % i
		hp.position = pos
		hp.rotation_degrees = Vector3(0.0, 90.0, 0.0)   # local -Z points aft along -X
		hp.set_meta("extras", {"kind": "engine", "radius": R, "shape": "circle", "width": R * 2.0, "height": R * 2.0,
			"aspect": 1.0, "recess": RECESS, "inner_r": INNER_R})
		hull_root.add_child(hp)
	fx.add_ship("S", body, {"faction": faction, "cls": "Cruiser", "size": 1.0, "meshes": meshes, "shielded": false,
		"cut_on_arrival": false})
	shots = [
		["parked_side_c26", "parked", 0.0, 56.0, 26.0, 1],
		["parked_stern_c26", "parked", 58.0, 74.0, 26.0, 1],
		["cruise_side_c26", "cruise", 0.0, 56.0, 26.0, 6],
		["cruise_stern_c26", "cruise", 58.0, 74.0, 26.0, 2],
		["cruise_side_c170", "cruise", 0.0, 56.0, 170.0, 2],
	]
	process_frame.connect(_tick)


func _nozzle_focus() -> Vector3:
	var s = fx.ship("S")
	var sum := Vector3.ZERO
	for nz in s.hull.nozzles:
		sum += s.to_world(nz["p"])
	return sum / maxf(float(s.hull.nozzles.size()), 1.0)


func _aim(shot: Array) -> void:
	cam.a = -PI / 2.0 - deg_to_rad(float(shot[2]))
	cam.b = deg_to_rad(float(shot[3]))
	cam.r = float(shot[4])
	var f := _nozzle_focus()
	cam.t = Vector3(f.x, 0.0, f.z)
	cam.snap()


func _advance() -> void:
	if moving:
		body.position.x += 20.0 * STEP
	fx.step(STEP)


func _tick() -> void:
	if si >= shots.size():
		quit()
		return
	var shot: Array = shots[si]
	if phase == "settle":
		var want_cruise: bool = shot[1] == "cruise"
		if settle_left < 0 or want_cruise != moving:
			moving = want_cruise
			fx.set_engine("S", 1.6 if moving else 0.3)
			settle_left = 45
		if settle_left > 0:
			settle_left -= 1
			_advance()
			_aim(shot)
			return
		_aim(shot)
		phase = "shoot"
		wait = 0
		return
	# shoot: let the frame draw, save it, then step one 30 fps frame for the next
	wait += 1
	if wait < 3:
		return
	var img := root.get_texture().get_image()
	img.save_png("%s_%s_%s_f%d.png" % [prefix, faction, shot[0], frame_i])
	print("PLUME_RENDER %s f%d fx=%.3f" % [shot[0], frame_i, fx.now])
	frame_i += 1
	wait = 0
	if frame_i >= int(shot[5]):
		frame_i = 0
		si += 1
		phase = "settle"
		return
	_advance()
	_aim(shot)
