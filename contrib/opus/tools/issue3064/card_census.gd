extends "res://fx/test/death_debris_hull_check.gd"
# Issue 3064 run 2 (Neon look r1 item 2): which camera-facing cards are alive, and how big, through a fixture death.
# Lists every visible effect mesh under fx with its shader's size parameters as a share of the hull length, at the
# clip times Neon named (H9_23 f052-f060 = 1.7-2.0 s at 30 fps, orbs to 3.3 s; V16_37 3.0 s; I15_11 3.5 s).
#   godot --headless --path godot --script <abs>/card_census.gd -- <code> <faction>

const SIZE_KEYS := ["extent", "length", "width", "size", "radius", "reach", "span", "card_size", "scale_world"]
const TIMES := [0.3, 0.6, 1.0, 1.4, 1.7, 2.0, 2.5, 3.0, 3.5]


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var row := [args[0] if args.size() > 0 else "H10_23", args[1] if args.size() > 1 else "hegemony"]
	OS.set_environment("VS_LAYER_SPLIT", args[2] if args.size() > 2 else "all")
	LAYERS.reset()
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	world.add_child(cam)
	cam.position = Vector3(0, 30, 20)
	cam.look_at(Vector3.ZERO)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": cam, "shake": 0.0, "seed": 3064})
	var s = make_ship(fx, world, row)
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 60000 and not (s.get_meta("cut_job", {}) as Dictionary).get("built", false):
		fx.step(STEP)
		await process_frame
	var L: float = s.hull.L
	fx.death(s.id, "blast")
	var born: float = fx.now
	var next := 0
	while next < TIMES.size():
		await physics_frame
		fx.step(STEP)
		if fx.now - born + 1e-4 < TIMES[next]: continue
		print("CENSUS t=%.2f" % TIMES[next])
		_census(fx, fx, L)
		next += 1
	quit(0)


func _census(fx, node: Node, L: float) -> void:
	for child in node.get_children():
		if child is GeometryInstance3D and (child as Node3D).is_visible_in_tree():
			var mat := (child as GeometryInstance3D).material_override as ShaderMaterial
			if mat == null and child is MeshInstance3D and (child as MeshInstance3D).mesh != null:
				mat = (child as MeshInstance3D).get_active_material(0) as ShaderMaterial
			if mat != null and not str(child.name).begins_with("@RigidBody"):
				var sizes := []
				for key in SIZE_KEYS:
					var v: Variant = mat.get_shader_parameter(key)
					if v is float and v > 0.0: sizes.append("%s=%.2fL" % [key, v / L])
				var tag := str(mat.get_meta("fx_name", "")) if mat.has_meta("fx_name") else ""
				var shader_name := mat.shader.resource_name if mat.shader != null else ""
				var sc: Vector3 = (child as Node3D).global_basis.get_scale()
				print("  %s [%s %s] scale=%.2fL %s" % [child.get_path().get_concatenated_names().right(60), tag, shader_name,
					maxf(sc.x, maxf(sc.y, sc.z)) / L, " ".join(sizes)])
		_census(fx, child, L)
