extends SceneTree
# Issue 3136: stills of the gas giant's great storm (Ryan, Dec 6: "a weird red blob on the planet"). Each gas giant
# palette is baked as world.gd bakes a backdrop planet, then turned so its great storm faces the camera on the lit side.
# Runs on both sides of the change (copy it into a main checkout for the before).
# godot --path godot --resolution 1280x720 --script res://world/storm_spot_shots.gd -- --out DIR --tag now
# Cloud: VS_WORLD_PREVIEW=1 bakes at a quarter size for the software renderer (labelled in the file name).
const SKY := preload("res://world/world_sky.gd")
const PL := preload("res://world/world_planet.gd")
const BAKER := preload("res://world/world_bake.gd")
const SUN := Vector3(0.88, 0.33, 0.34)
var out := "user://storm_spot_shots"
var tag := "now"
var stage: Node3D
var cam: Camera3D


func _initialize() -> void: _run.call_deferred()


static func _fract(v: Vector3) -> Vector3: return v - v.floor()


# the bake shader's hh(), so the script finds the storm centre the shader draws
static func hh(p: Vector3) -> float:
	p = _fract(p * 0.1031)
	p += Vector3.ONE * p.dot(Vector3(p.z, p.y, p.x) + Vector3.ONE * 31.32)
	var x := (p.x + p.y) * p.z
	return x - floorf(x)


func _run() -> void:
	root.size = Vector2i(1280, 720)
	var argv := OS.get_cmdline_user_args()
	for i in argv.size():
		if argv[i] == "--out" and i + 1 < argv.size(): out = argv[i + 1]
		if argv[i] == "--tag" and i + 1 < argv.size(): tag = argv[i + 1]
	DirAccess.make_dir_recursive_absolute(out)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.004, 0.005, 0.008)
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_agx_white = 12.0
	env.tonemap_agx_contrast = 1.25
	we.environment = env
	root.add_child(we)
	stage = Node3D.new()
	root.add_child(stage)
	cam = Camera3D.new()
	cam.fov = 45.0
	root.add_child(cam)
	cam.current = true
	var baker = BAKER.service(self)
	var size: Vector2i = BAKER.PLANET_SIZE
	var label := ""
	if OS.has_environment("VS_WORLD_PREVIEW"):
		size = size / 2
		label = "_preview"
	# the gas giants Ryan can meet: ALT 0 is the pale green one in his Dec 6 shot
	var looks := [["alt0", SKY.PLANETS_ALT[0], 4100], ["alt2", SKY.PLANETS_ALT[2], 4102]]
	for i in SKY.PLANETS.size():
		if int(SKY.PLANETS[i]["kind"]) == 0:
			looks.append(["p%d" % i, SKY.PLANETS[i], 4110 + i])
			break
	for entry in looks:
		var name: String = entry[0]
		var P: Dictionary = entry[1]
		var bake_seed: int = entry[2]
		var params := {"seed": float(bake_seed % 997) * 0.71, "kind": int(P["kind"]), "ca": P["a"], "cb": P["b"], "cc": P["c"], "pass_id": 0}
		var code := PL.bake_code()
		var a: Image = await baker.bake("3136|" + name + "|a", code, params, size, 16)
		params["pass_id"] = 1
		var b: Image = await baker.bake("3136|" + name + "|b", code, params, size, 16)
		if a == null or b == null:
			printerr("storm shots: bake failed for ", name); quit(1); return
		var s := float(params["seed"])
		var sc := Vector3(hh(Vector3(0, s, 1)) - 0.5, (hh(Vector3(0, s, 2)) - 0.5) * 1.1, hh(Vector3(0, s, 3)) - 0.5).normalized()
		for c in stage.get_children(): c.queue_free()
		var mi := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = 1.0
		sm.height = 2.0
		sm.radial_segments = 128
		sm.rings = 64
		mi.mesh = sm
		var m := ShaderMaterial.new()
		m.shader = Shader.new()
		m.shader.code = PL.SPHERE
		var sun := SUN.normalized()
		m.set_shader_parameter("flat_col", (P["a"] as Vector3) * 0.6)
		m.set_shader_parameter("sun", sun)
		m.set_shader_parameter("atmo", P["atmo"])
		m.set_shader_parameter("atmo_k", 0.55)
		m.set_shader_parameter("spin", 0.0)
		m.set_shader_parameter("light", 0.6)
		m.set_shader_parameter("rough", 0.25)
		m.set_shader_parameter("tex_a", BAKER.texture(a))
		m.set_shader_parameter("tex_b", BAKER.texture(b))
		m.set_shader_parameter("has_tex", 1.0)
		mi.material_override = m
		# turn the storm toward the camera, a little toward the sun so it sits on the day side; keep the bands level
		var want := (Vector3(0, 0, 1) + sun * 0.9).normalized()
		var yaw := atan2(want.x, want.z) - atan2(sc.x, sc.z)
		mi.basis = Basis(Vector3.UP, yaw)
		stage.add_child(mi)
		for view in [["full", 3.2], ["close", 1.6]]:
			var focus: Vector3 = mi.basis * sc
			# both views look down the storm's own direction: the whole disc, then a close look at the storm
			if view[0] == "full":
				cam.look_at_from_position(focus * float(view[1]), Vector3.ZERO, Vector3.UP)
			else:
				cam.look_at_from_position(focus * float(view[1]), focus, Vector3.UP)
			for i in 8: await process_frame
			await RenderingServer.frame_post_draw
			var img := root.get_texture().get_image()
			var file := out.path_join("storm_%s_%s_%s%s.png" % [name, view[0], tag, label])
			if preload("res://tools/picture_provenance.gd").save_png(img, file, preload("res://tools/picture_provenance.gd").capture_stage()) != OK:
				printerr("storm shots: FAIL saving ", file, " or its provenance"); quit(1); return
			print("storm shot ", file)
	quit(0)
