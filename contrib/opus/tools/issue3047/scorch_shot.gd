extends SceneTree
# Issue 3047: a cloud direction check for the scorched plating round a Sunward break (the blocky orange patches).
# A stand-in hull (a few grey boxes, or a ship GLB) is killed with the game's own big death, through the game's look
# (render/look.gd AgX and glow), and shot at the split + 0.1, + 0.6 and + 1.2 s from two close views. Not the PC look:
# no real hull, sky or battle lights; the PC look at cam 26 is the proof.
#   VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1280x720x24" godot --rendering-driver vulkan \
#     --resolution 960x600 --path godot --script <abs path>/scorch_shot.gd -- <out prefix> [box|<ship.glb>]

const FX := preload("res://fx/fx.gd")
const RL := preload("res://render/look.gd")
const HULL := preload("res://fx/fx_hull.gd")
const ROOT := preload("res://tools/ci/world_root.gd")
const TIMES := [0.1, 0.6, 1.2]
const VIEWS := {"a": Vector3(-0.5, 0.75, 0.9), "b": Vector3(0.6, 0.7, -0.9)}


func _init() -> void:
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _box(ship: Node3D, paint: Material, size: Vector3, at: Vector3) -> MeshInstance3D:
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.subdivide_width = 16
	mesh.subdivide_depth = 6
	mesh.subdivide_height = 4
	var baked := ArrayMesh.new()
	baked.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, mesh.get_mesh_arrays())
	baked.surface_set_material(0, paint)
	var mi := MeshInstance3D.new()
	mi.mesh = baked
	mi.position = at
	ship.add_child(mi)
	return mi


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var prefix := args[0] if args.size() > 0 else "/tmp/scorch"
	var source := args[1] if args.size() > 1 else "box"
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
	var ship: Node3D
	var meshes: Array = []
	if source == "box":
		ship = Node3D.new()
		var paint := StandardMaterial3D.new()
		paint.albedo_color = Color(0.29, 0.27, 0.25)
		paint.metallic = 0.3
		paint.roughness = 0.55
		meshes.append(_box(ship, paint, Vector3(12, 2.2, 3.6), Vector3.ZERO))
		meshes.append(_box(ship, paint, Vector3(7, 1.2, 2.4), Vector3(-1.0, 1.7, 0.0)))
		meshes.append(_box(ship, paint, Vector3(3, 1.0, 1.6), Vector3(-2.5, 2.8, 0.0)))
		var core := Marker3D.new()
		core.name = "hp_core"
		ship.add_child(core)
		world.add_child(ship)
	else:
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		doc.append_from_file(source, state)
		var glb: Node3D = doc.generate_scene(state)
		HULL.separate_imported_rooms(glb)
		ship = ROOT.hold(world, glb, -1.0, -1.0)
	var fx = FX.new()
	fx.manual = true
	world.add_child(fx)
	fx.setup({"camera": null, "quality": "max", "unit": 1.0, "reduce_flashing": false, "shake": 0.0, "seed": 20261206,
		"death_story": "strain"})
	var opts := {"cls": "Cruiser", "faction": "voidsworn", "size": 1.0}
	if not meshes.is_empty(): opts["meshes"] = meshes
	fx.add_ship("V", ship, opts)
	var s = fx.ship("V")
	var L: float = s.hull.L
	fx.death("V", "big")
	var until := Time.get_ticks_msec() + 180000
	while not s.has_meta("death_split_route") and Time.get_ticks_msec() < until:
		fx.step(1.0 / 60.0)
		await process_frame
	print("SCORCH_SHOT route ", s.get_meta("death_split_route", "none"), " L ", L)
	var cam := Camera3D.new()
	cam.fov = 30.0
	cam.far = 4000.0
	world.add_child(cam)
	cam.make_current()
	var centre: Vector3 = ship.global_position
	var t := 0.0
	for when in TIMES:
		while t < float(when) - 0.0005:
			var dt := minf(1.0 / 120.0, float(when) - t)
			fx.step(dt)
			t += dt
		for v in VIEWS:
			cam.global_position = centre + (VIEWS[v] as Vector3).normalized() * L * 1.1
			cam.look_at(centre, Vector3.UP)
			for k in 3:
				await process_frame
			await RenderingServer.frame_post_draw
			var img := root.get_texture().get_image()
			img.save_png("%s_t%02d_%s.png" % [prefix, int(round(float(when) * 10.0)), v])
			print("SCORCH_SHOT +%.1f s view %s" % [float(when), v])
	quit(0)
