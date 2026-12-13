# Issue 3807: hull_shot.gd (issue 3779) plus SHIFT, which moves the ship aft along its own axis so a close camera frames the bow.
# Issue 3779: a cloud still of one exported ship glb at a battle camera distance, under the V2 key and AgX, on a transparent
# background so the hull can be measured on its own (alpha is the hull mask). Same rig for every ship, so ships compare fairly.
# usage (Forward+ on lavapipe):
#   VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1920x1080x24" godot --rendering-driver vulkan \
#     --path godot --resolution 1600x900 --script <abs path>/hull_shot.gd -- GLB OUT.png LENGTH DIST [YAW_DEG] [SHIFT] [top]
# top: a true top view (camera straight down, bow to the right); a number: that camera elevation in degrees.
extends SceneTree

const LOOK := preload("res://render/look.gd")


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var a := OS.get_cmdline_user_args()
	var glb: String = a[0]
	var out: String = a[1]
	var length := float(a[2])
	var dist := float(a[3])
	var yaw := deg_to_rad(float(a[4]) if a.size() > 4 else 0.0)
	var shift := float(a[5]) if a.size() > 5 else 0.0
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	if doc.append_from_file(glb, st) != OK:
		push_error("cannot read " + glb)
		quit(2)
		return
	var ship: Node3D = doc.generate_scene(st)
	var root3 := Node3D.new()
	root.add_child(root3)
	var pivot := Node3D.new()
	root3.add_child(pivot)
	pivot.add_child(ship)
	ship.scale = Vector3.ONE * length
	ship.position.x = -shift
	pivot.rotation.y = yaw
	root.transparent_bg = true
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_CLEAR_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.58, 0.7)
	env.ambient_light_energy = 0.12
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	we.environment = env
	root3.add_child(we)
	var key := DirectionalLight3D.new()
	key.light_color = LOOK.KEY_COL
	key.light_energy = 2.4
	key.basis = Basis.looking_at(LOOK.V2_KEY_DIR.normalized(), Vector3.UP)
	root3.add_child(key)
	var fill := DirectionalLight3D.new()
	fill.light_color = Color(0.7, 0.75, 0.9)
	fill.light_energy = 0.25
	fill.basis = Basis.looking_at(-LOOK.V2_KEY_DIR.normalized() + Vector3(0, -0.6, 0), Vector3.UP)
	root3.add_child(fill)
	var cam := Camera3D.new()
	cam.fov = 45.0
	cam.near = 0.05
	cam.far = dist * 4.0
	root3.add_child(cam)
	# the battle camera pitch (memory note cloud-godot-shots): (0, 0.557, 0.83) * DIST, looking at the ship
	if a.size() > 6 and a[6] == "top":
		cam.look_at_from_position(Vector3(0, dist, 0), Vector3.ZERO, Vector3(0, 0, -1))
	elif a.size() > 6:
		var el := deg_to_rad(float(a[6]))
		cam.look_at_from_position(Vector3(0, sin(el), cos(el)) * dist, Vector3.ZERO, Vector3.UP)
	else:
		cam.look_at_from_position(Vector3(0, 0.557, 0.83) * dist, Vector3.ZERO, Vector3.UP)
	cam.current = true
	for i in 10:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.save_png(out)
	print("hull_shot saved ", out)
	quit(0)
