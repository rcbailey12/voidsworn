extends SceneTree
# Issue 3078: the game's own side of the battle view parity check. The real camera rig (render/camera_rig.gd) at its home
# pose looks at a white bar as long as a hull's drawn length (bow +x, so bow to screen right); the frame is saved at 1920 x
# 1080 and battle_parity_render.py measures the bar in the middle 640 x 360, as the Blender shots.
# usage: godot --path godot --resolution 1920x1080 --script <this file> -- OUT.png DRAWN_LENGTH
var out := ""
var frames := 0


func _initialize() -> void:
	var a := OS.get_cmdline_user_args(); out = a[0]; var drawn := float(a[1])
	root.size = Vector2i(1920, 1080)
	var cam := Camera3D.new(); cam.set_script(load("res://render/camera_rig.gd")); root.add_child(cam)
	cam.set("input_enabled", false); cam.call("reset_view"); cam.call("snap"); cam.current = true
	var m := MeshInstance3D.new(); var box := BoxMesh.new(); box.size = Vector3(drawn, .04 * drawn, .04 * drawn); m.mesh = box
	var mat := StandardMaterial3D.new(); mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED; mat.albedo_color = Color.WHITE
	m.material_override = mat; root.add_child(m)
	var env := WorldEnvironment.new(); env.environment = Environment.new(); env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color.BLACK; root.add_child(env)


func _process(_dt: float) -> bool:
	frames += 1
	if frames == 4:
		root.get_texture().get_image().save_png(out)
		print("godot bar saved ", out, " camera at ", (root.get_camera_3d().global_position))
		return true
	return false
