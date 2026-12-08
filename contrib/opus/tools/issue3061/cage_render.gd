extends SceneTree
# Issue 3061: the shield cage through the game's own renderer path (Forward+, render/look.gd), on a cloud-exported
# unbaked hull glb (grey stand-in paint, no sky, no battle lights): rest, a hit on a full shield, a hit on a weak shield
# and the collapse at +0.45 and +0.95 s. A direction check only; the PC look_bench sheet is the done-when.
#   VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1280x720x24" godot --rendering-driver vulkan \
#     --resolution 960x600 --path godot --script <abs path>/cage_render.gd -- <glb> <faction> <out prefix> [cam r]
# VS_SHIELD_LOOK=fitted draws the old shell (the control).

const FX := preload("res://fx/fx.gd")
const RL := preload("res://render/look.gd")
const CAMRIG := preload("res://render/camera_rig.gd")
# [label, seconds after the hit or break, what]
const SHOTS := [["rest", 0.0, "rest"], ["hit", 0.14, "hit"], ["weak", 0.14, "weak"], ["break020", 0.2, "break"], ["break045", 0.45, "break"],
	["break095", 0.95, "break"], ["break135", 1.35, "break"], ["break150", 1.5, "break"]]

var fx: FX
var cam
var s
var shot := 0
var wait := 0
var t_ev := 0.0
var fired := false
var prefix := "/tmp/cage"
var lp := Vector3.ZERO


func _init() -> void:
	process_frame.connect(_setup, CONNECT_ONE_SHOT)


func _setup() -> void:
	var args := OS.get_cmdline_user_args()
	var glb: String = args[0]
	var faction: String = args[1]
	prefix = args[2]
	var r := float(args[3]) if args.size() > 3 else 26.0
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
	cam.a = -PI / 2.0 + 0.5
	cam.b = 0.98
	cam.r = r
	cam.t = Vector3.ZERO
	cam.snap()
	fx = FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"camera": cam, "quality": "max", "unit": 1.0, "reduce_flashing": false, "shake": 0.0, "seed": 20261206})
	fx.now = 5.0
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	doc.append_from_file(glb, state)
	var scene: Node3D = doc.generate_scene(state)
	var ship := Node3D.new()
	world.add_child(ship)
	ship.add_child(scene)
	var paint := StandardMaterial3D.new()
	paint.albedo_color = Color(0.30, 0.28, 0.26) if faction != "ithar" else Color(0.78, 0.80, 0.84)
	paint.metallic = 0.35
	paint.roughness = 0.5
	var meshes: Array = []
	var box := AABB()
	var stack: Array[Node] = [scene]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children(): stack.append(c)
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null: continue
		var nm := String(mi.name).to_lower()
		if nm.contains("_inside") or nm.contains("collider"):
			mi.visible = false
			continue
		mi.material_override = paint
		meshes.append(mi)
	# a cruiser at the game's drawn size: about 16 world units long
	for mi in meshes:
		var b: AABB = (mi as MeshInstance3D).global_transform * (mi as MeshInstance3D).mesh.get_aabb()
		box = b if box.size == Vector3.ZERO else box.merge(b)
	var k := 16.0 / maxf(box.size[box.get_longest_axis_index()], 0.01)
	scene.scale = Vector3.ONE * k
	scene.position = -box.get_center() * k
	fx.add_ship("cage", ship, {"cls": "Cruiser", "faction": faction, "size": 1.0, "meshes": meshes, "shielded": true, "cut_on_arrival": false})
	s = fx.ship("cage")
	s._set_route([1, 0, 0, 0], 10.0)
	process_frame.connect(_tick)


func _tick() -> void:
	wait += 1
	if shot >= SHOTS.size():
		quit()
		return
	var sh: Array = SHOTS[shot]
	if not fired:
		if wait < 6: return
		var what: String = sh[2]
		var pt: Dictionary = s.shield_point(s.root.global_position + Vector3(-20.0, 8.0, 40.0))
		lp = pt["local"]
		t_ev = fx.now
		if what == "hit":
			s.shield_hit(fx, lp, fx.now, 1.4, 9.0, 0.66, 0.9)
		elif what == "weak":
			s.shield_hit(fx, lp, fx.now, 1.4, 9.0, 0.66, 0.08)
		elif what == "break":
			s.shield_break(fx, 1, lp)
			_break_t = t_ev
		fired = true
		wait = 0
		return
	var target: float = t_ev + float(sh[1])
	if fx.now < target - 0.0005:
		fx.step(minf(1.0 / 120.0, maxf(target - fx.now, 0.0005)))
		wait = 0
		return
	if wait < 3: return
	var img := root.get_texture().get_image()
	img.save_png("%s_%s_c%d.png" % [prefix, sh[0], int(cam.r)])
	print("CAGE_RENDER %s at +%.2f s" % [sh[0], fx.now - t_ev])
	shot += 1
	wait = 0
	if shot < SHOTS.size() and SHOTS[shot][2] == "break" and shot > 3:
		fired = true
		t_ev = _break_t
	else:
		fired = false
		# let the last ripple finish before the next shot
		for i in 120: fx.step(1.0 / 60.0)


var _break_t := 0.0
