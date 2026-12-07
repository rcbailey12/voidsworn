extends SceneTree
# Issue 3067: the board's real ring shader (render/board.gd RING_SHADER, the normal cine look's mode 1 and Z's mode 3) on a
# hex field at the battle camera (170 out, 0.98 from vertical, fov 45), with three grey 9.5-long blocks standing in for ships.
# Proves the shader compiles under Forward+ and shows the grid's weight. Writes <out>_cine.png and <out>_z.png.
const BOARD := preload("res://render/board.gd")
const LS := preload("res://render/line_style.gd")
const SC := preload("res://render/shader_cache.gd")


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var out: String = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "/tmp/grid3067"
	var w := Node3D.new()
	root.add_child(w)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.01, 0.012, 0.02)
	w.add_child(env)
	var b = BOARD.new()
	var cells: Array = []
	for q in range(-12, 13):
		for r in range(-8, 9):
			cells.append(Vector2i(q, r))
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.use_custom_data = true
	mm.mesh = b._hex_mesh(BOARD.HS, true)
	mm.instance_count = cells.size()
	var hov := Vector2i(3, -1)
	for i in cells.size():
		var c: Vector2i = cells[i]
		mm.set_instance_transform(i, Transform3D(Basis(), b.hex_world(c.x, c.y, -0.4)))
		var is_h: bool = c == hov
		mm.set_instance_color(i, LS.ROLE["hover"] if is_h else LS.ROLE["grid_holo"])
		mm.set_instance_custom_data(i, Color(1.0 if is_h else 0.0, 0, 0, 0))
	var mi := MultiMeshInstance3D.new()
	mi.multimesh = mm
	var m := ShaderMaterial.new()
	m.shader = SC.for_code(BOARD.RING_SHADER)
	m.set_shader_parameter("mode", 1)
	m.set_shader_parameter("focus", b.hex_world(0, 0))
	m.set_shader_parameter("cursor", b.hex_world(hov.x, hov.y))
	mi.material_override = m
	w.add_child(mi)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.9, 0.6, 0)
	w.add_child(sun)
	for p in [[0, 0, 3.0], [-2, 1, -2.4], [3, -1, 3.4]]:
		var box := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(9.5, 2.0, 3.0)
		box.mesh = bm
		var sm := StandardMaterial3D.new()
		sm.albedo_color = Color(0.45, 0.47, 0.5)
		box.material_override = sm
		box.position = b.hex_world(p[0], p[1], p[2])
		w.add_child(box)
	var cam := Camera3D.new()
	cam.fov = 45.0
	cam.far = 4000.0
	w.add_child(cam)
	var tgt: Vector3 = b.hex_world(0, 0)
	var rr: float = float(OS.get_cmdline_user_args()[1]) if OS.get_cmdline_user_args().size() > 1 else 170.0   # camera distance (170 or 26)
	cam.position = tgt + Vector3(0, rr * cos(0.98), rr * sin(0.98))
	cam.look_at(tgt)
	cam.current = true
	for i in 6:
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out + "_cine.png")
	m.set_shader_parameter("mode", 3)
	for i in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	root.get_texture().get_image().save_png(out + "_z.png")
	print("[grid_shot] wrote ", out)
	b.free()
	quit(0)
