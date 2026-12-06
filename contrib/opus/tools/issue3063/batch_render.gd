extends SceneTree
# Issue 3063, cloud check under lavapipe (Forward+): the batched gas puff against today's picture puff, same values,
# side by side, plus the nebula wake field read back through the gas-side wake_at() on a plane.
#   VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 960x540x24" godot --path godot \
#     --rendering-driver vulkan --resolution 960x540 --script res://../contrib/opus/tools/issue3063/batch_render.gd -- OUT
const FX := preload("res://fx/fx.gd")
const PLUME := preload("res://fx/fx_damage_plume.gd")
const WAKE := preload("res://world/nebula_wake.gd")


func _init() -> void:
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _run() -> void:
	var out: String = OS.get_cmdline_user_args()[0] if not OS.get_cmdline_user_args().is_empty() else "/tmp/i3063"
	DirAccess.make_dir_recursive_absolute(out)
	var world := Node3D.new()
	root.add_child(world)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.05, 0.06, 0.09)
	world.add_child(env)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.fov = 45.0
	cam.position = Vector3(0, 6, 26)
	cam.look_at(Vector3(0, 3, 0))
	cam.current = true
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "shake": 0.0, "camera": cam})
	print("[3063] gas batch ok=", fx.gas_batch.ok)
	# the same three puffs (one heated) drawn either as today's pictures or as the batch (VS_3063_MODE=picture|batch)
	var mode := OS.get_environment("VS_3063_MODE")
	for i in 3:
		var t: float = fx.now + i * 0.15
		var heated := i == 1
		var at := Vector3(-4 + i * 4, i * 0.5, -i * 2.0)
		if mode == "batch":
			fx.gas_batch.emit("voidsworn", at, Vector3(0.2, 1, 0).normalized(), t, 6.0, 3.0, 1.0, Vector3(0, 0.6, 0), 0.85, 0.9, heated)
		else:
			PLUME.puff(fx, "voidsworn", at, Vector3(0.2, 1, 0).normalized(), t, 6.0, 3.0, 1.0, Vector3(0, 0.6, 0), 0.85, 0.9, heated)
	RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
	for f in 50:
		fx.step(1.0 / 60.0)
		await process_frame
		if f in [12, 30, 48]:
			await RenderingServer.frame_post_draw
			root.get_viewport().get_texture().get_image().save_png(out.path_join("gas_%s_f%02d.png" % [mode, f]))
	print("[3063] draws in frame: ", RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
	# the wake field: two held trails, read back through the gas-side wake_at() onto a flat plane seen from above
	var w = WAKE.new("max")
	w.hold_full([Vector3(-20, 0, 0), Vector3(10, 0, 15)], 14.0, Vector2(1, 0.3).normalized())
	var plane := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(120, 120)
	plane.mesh = pm
	var sh := Shader.new()
	sh.code = "shader_type spatial;\nrender_mode unshaded;\nvarying vec3 vW;\n" + WAKE.glsl(w.points) + """
void vertex() { vW = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz; }
void fragment() { vec4 wk = wake_at(vW); ALBEDO = vec3(0.5 + wk.x * 0.08, wk.w, 0.5 + wk.z * 0.08); }
"""
	var m := ShaderMaterial.new()
	m.shader = sh
	plane.material_override = m
	world.add_child(plane)
	fx.visible = false
	cam.position = Vector3(0, 140, 0.01)
	cam.look_at(Vector3.ZERO)
	for f in 6:
		w.apply([m])
		await process_frame
	await RenderingServer.frame_post_draw
	print("[3063] wake rect ", w.rect)
	root.get_viewport().get_texture().get_image().save_png(out.path_join("wake_field_top.png"))
	quit(0)
