# Issue 1423 run 16: a cloud still of an exported E15 glb through the game's hull look (render/look.gd hull(), V2 on), lit by
# the V2 key light at the look bench's battle pitch, so a material change (the clearcoat) can be compared on the real hull.
# usage (Forward+ on lavapipe):
#   VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1920x1080x24" godot --rendering-driver vulkan \
#     --path godot --resolution 1600x900 --script res://../contrib/opus/tools/issue1423/coat_shot.gd -- GLB OUT.png DIST [faction|own] [FOCUS_X] [LIGHT]
extends SceneTree

const LOOK := preload("res://render/look.gd")


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var a := OS.get_cmdline_user_args()
	var glb: String = a[0]
	var out: String = a[1]
	var dist := float(a[2]) if a.size() > 2 else 3.0
	var coat_mode: String = a[3] if a.size() > 3 else ""
	var focus_x := float(a[4]) if a.size() > 4 else 0.0     # focus along the ship's length, a share of it from the centre
	var light := float(a[5]) if a.size() > 5 else 1.0       # a lift on key and ambient, to read dark plates on a laptop
	LOOK.v2_force = 1
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	if doc.append_from_file(glb, st) != OK:
		push_error("cannot read " + glb)
		quit(2)
		return
	var ship: Node3D = doc.generate_scene(st)
	var root3 := Node3D.new()
	root.add_child(root3)
	root3.add_child(ship)
	var n_mats := 0
	for mi in ship.find_children("*", "MeshInstance3D", true, false):
		var m3 := mi as MeshInstance3D
		for i in m3.mesh.get_surface_count():
			var mat := m3.mesh.surface_get_material(i)
			if mat == null:
				continue
			if coat_mode == "faction":
				var ex = mat.get_meta("extras", {})
				if ex is Dictionary and (ex as Dictionary).has("coat"):
					(ex as Dictionary).erase("coat")
			m3.set_surface_override_material(i, LOOK.hull(mat, "deathless", true))
			n_mats += 1
	await process_frame
	var aabb := AABB()
	var first := true
	for mi in ship.find_children("*", "MeshInstance3D", true, false):
		var b: AABB = (mi as MeshInstance3D).global_transform * (mi as MeshInstance3D).get_aabb()
		aabb = b if first else aabb.merge(b)
		first = false
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.01, 0.01, 0.02)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.12, 0.11, 0.16)
	env.ambient_light_energy = 0.6 * light
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	we.environment = env
	root3.add_child(we)
	var key := DirectionalLight3D.new()
	key.light_color = LOOK.KEY_COL
	key.light_energy = LOOK.KEY_ENERGY * light
	key.basis = Basis.looking_at(LOOK.V2_KEY_DIR.normalized(), Vector3.UP)
	root3.add_child(key)
	var cam := Camera3D.new()
	cam.fov = 45.0
	var L := aabb.size.length()
	var c := aabb.get_center() + Vector3(aabb.size.x * focus_x, 0, 0)
	# the look bench's battle pitch (camera_rig b 0.98 from the board, azimuth -PI/2) at DIST ship lengths
	var b := 0.98
	var off := Vector3(0, sin(b), cos(b)) * dist * L
	cam.near = 0.01 * L
	cam.far = 50.0 * L
	root3.add_child(cam)
	cam.look_at_from_position(c + off, c, Vector3.UP)
	cam.current = true
	for i in 8:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	img.save_png(out)
	print("coat_shot: %d materials, %s, saved %s" % [n_mats, coat_mode, out])
	quit(0)
