extends SceneTree
# Issue 3019 run 4 cloud probe: the thrown Chorus pieces side by side, held still (scute, scute chip, torn tissue,
# gristle, tear chunk), lit like the wound probe. A direction check only: not the game look.
# VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1280x720x24" godot --rendering-driver vulkan
#   --path godot --script res://bench/chorus_chunk_probe.gd -- <out dir>
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")

func _init():
	process_frame.connect(_run, CONNECT_ONE_SHOT)

func _run():
	var out: String = OS.get_cmdline_user_args()[0]
	OS.set_environment("VS_LAYER_SPLIT", "all,scorch")   # issue 3123: "all" leaves scorch out
	preload("res://fx/fx_layers.gd").reset()
	root.size = Vector2i(1280, 720)
	var world := Node3D.new(); root.add_child(world)
	var env := WorldEnvironment.new(); env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.01, 0.012, 0.02)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.25, 0.27, 0.32)
	env.environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	world.add_child(env)
	var sun := DirectionalLight3D.new(); sun.light_energy = 2.6
	sun.rotation_degrees = Vector3(-38, 35, 0); world.add_child(sun)
	var fx := FX.new(); fx.manual = true; world.add_child(fx); fx.setup({"quality": "high", "shake": 0.0})
	var look := DEATH.rupture_palette(null, "chorus")
	var parts := ["scute", "scute_chip", "tissue", "gristle", "tear"]
	for row in 2:
		for i in parts.size():
			var part: String = parts[i]
			var tone: Color = look.tissue if part in ["tissue", "tear"] else look.chitin
			var p := Vector3(-6.0 + i * 3.0, 1.4 - row * 2.8, 0)
			var axis := Vector3(0.3 + row * 0.5, 0.8, 0.5 - row).normalized()
			RUPTURE.chitin(fx, tone, p, axis, 1.8, fx.now, 30.0, Vector3.ZERO, null, part)
	var cam := Camera3D.new(); world.add_child(cam); cam.fov = 40
	cam.look_at_from_position(Vector3(0, 2.0, 14.0), Vector3(0, 0, 0)); cam.current = true
	for k in 3:
		fx.step(1.0 / 60.0)
		await process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	preload("res://tools/picture_provenance.gd").save_png(root.get_viewport().get_texture().get_image(),
		out + "/chunks.png", "cloud direction check")
	quit()
