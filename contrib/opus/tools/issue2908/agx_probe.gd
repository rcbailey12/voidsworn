extends SceneTree
# Issue 2908 run 9: what the game's AgX tonemap and glow (render/look.gd apply) make of flat linear fire colours.
# Each cell is an unshaded quad at a linear RGB; the script prints the on-screen sRGB at the cell centre.
#   VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1280x720x24" godot --rendering-driver vulkan \
#     --resolution 1280x720 --path godot --script <abs path>/agx_probe.gd -- out.png

const RL := preload("res://render/look.gd")
const REDS := [0.25, 0.4, 0.6, 0.8, 1.0, 1.3, 1.7, 2.2]
const GR := [0.15, 0.22, 0.30, 0.38, 0.48, 0.60]
var BR := float(OS.get_environment("BR")) if OS.get_environment("BR") != "" else 0.04

var frames := 0
var cells := []


func _init() -> void:
	var root3 := Node3D.new()
	root.add_child(root3)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.02, 0.025, 0.045)
	RL.apply(env, null, null, {"quality": "high"})
	if OS.get_environment("NOGLOW") != "": env.glow_enabled = false
	var we := WorldEnvironment.new()
	we.environment = env
	root3.add_child(we)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = float(GR.size()) * 1.0 + 0.2
	cam.position = Vector3(float(REDS.size()) * 0.5, float(GR.size()) * 0.5, 10.0)
	root3.add_child(cam)
	cam.current = true
	var sh := Shader.new()
	sh.code = "shader_type spatial;\nrender_mode unshaded;\nuniform vec3 c;\nvoid fragment(){ ALBEDO = c; }\n"
	for xi in REDS.size():
		for yi in GR.size():
			var r: float = REDS[xi]
			var m := ShaderMaterial.new()
			m.shader = sh
			var col := Vector3(r, r * float(GR[yi]), r * BR)
			m.set_shader_parameter("c", col)
			var q := MeshInstance3D.new()
			var pm := QuadMesh.new()
			pm.size = Vector2(0.8, 0.8)
			q.mesh = pm
			q.material_override = m
			q.position = Vector3(xi + 0.5, yi + 0.5, 0.0)
			root3.add_child(q)
			cells.append([col, q.position])
	process_frame.connect(_tick.bind(cam))


func _tick(cam: Camera3D) -> void:
	frames += 1
	if frames < 6: return
	var img := root.get_texture().get_image()
	var out: String = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "/tmp/agx_probe.png"
	img.save_png(out)
	for c in cells:
		var px := cam.unproject_position(c[1])
		var k := img.get_pixelv(Vector2i(px))
		print("AGX lin(%.2f %.3f %.3f) g/r %.2f -> srgb(%d %d %d)" % [c[0].x, c[0].y, c[0].z, c[0].y / c[0].x,
			roundi(k.r * 255), roundi(k.g * 255), roundi(k.b * 255)])
	quit()
