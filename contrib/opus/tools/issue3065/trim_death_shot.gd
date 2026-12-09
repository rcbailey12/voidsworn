extends SceneTree
# Issue 3065 run 3 (Neon look r2 on PR 3092): a cloud direction check of one ship's big death, control export against the
# trim pilot export, drawn through look.gd and the game's own death (fx.death "big", strain story), at the moments Neon
# read: +0.6 s (power-down glass pigment), +1.2 s (Glasswright fracture web), +2.0 s (wreck chunks). Not the look bench:
# one key and one fill light, no sky. Also prints, per side, the shader facts the fixes rest on: how many drawn surfaces carry
# the death glass pigment and the fracture web, and how many wreck surfaces have their part space restored.
#   VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a -s "-screen 0 1280x720x24" godot --rendering-driver vulkan \
#     --path godot --script <abs path>/trim_death_shot.gd -- <control folder> <pilot folder> <code> <faction> <out dir>
#     [camera distance, default 26] [sides, default control,pilot]
const FX = preload("res://fx/fx.gd")
const ROOT = preload("res://tools/ci/world_root.gd")
const HULL = preload("res://fx/fx_hull.gd")
const LOOK = preload("res://render/look.gd")
const TM = preload("res://render/trim_mask_material.gd")
const BA = preload("res://render/build_assets.gd")

const MOMENTS := [0.6, 1.2, 2.0]


func _init() -> void:
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _load(folder: String, code: String, faction: String, pilot: bool) -> Node3D:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	if BA.append_ship_glb(doc, folder.path_join(code + ".glb"), st) != OK:
		push_error("glb not read in " + folder)
		return null
	var ship := doc.generate_scene(st) as Node3D
	if pilot:
		print("pilot surfaces ", TM.prepare(ship, folder))
	for mi in ship.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		for si in m.mesh.get_surface_count():
			var src := m.mesh.surface_get_material(si)
			if src != null:
				m.set_surface_override_material(si, LOOK.hull(src, faction, true))
	return ship


func _facts(world: Node) -> Dictionary:
	var f := {"surfaces": 0, "trim": 0, "pigment": 0, "web": 0, "wreck_part_space": 0, "trim_wreck_no_part_space": 0}
	for mi in world.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null or not m.is_visible_in_tree(): continue
		for si in m.mesh.get_surface_count():
			var mat := m.get_active_material(si) as ShaderMaterial
			if mat == null or mat.shader == null: continue
			f["surfaces"] += 1
			var code := mat.shader.code
			var trim := code.contains("vec3 tm_dye(")
			if trim: f["trim"] += 1
			if code.contains("death_glass_pigment") and bool(mat.get_shader_parameter("death_glass_pigment")): f["pigment"] += 1
			if code.contains("glass_web_span"): f["web"] += 1
			if code.contains("uniform bool wreck_part_space") and bool(mat.get_shader_parameter("wreck_part_space")):
				f["wreck_part_space"] += 1
			elif trim and m.get_parent() != null and str(m.get_path()).containsn("wreck"):
				f["trim_wreck_no_part_space"] += 1
	return f


func _run() -> void:
	var a := OS.get_cmdline_user_args()
	var code := a[2]
	var faction := a[3]
	var out := a[4]
	DirAccess.make_dir_recursive_absolute(out)
	root.size = Vector2i(1280, 720)
	var dist := float(a[5]) if a.size() > 5 else 26.0
	var sides := a[6].split(",") if a.size() > 6 else PackedStringArray(["control", "pilot"])
	for side in sides:
		var world := Node3D.new()
		root.add_child(world)
		var we := WorldEnvironment.new()
		we.environment = Environment.new()
		we.environment.background_mode = Environment.BG_COLOR
		we.environment.background_color = Color(0.01, 0.012, 0.02)
		var key := DirectionalLight3D.new()
		var fill := DirectionalLight3D.new()
		world.add_child(we)
		world.add_child(key)
		world.add_child(fill)
		LOOK.apply(we.environment, key, fill, {"quality": "high"})
		var ship := _load(a[0] if side == "control" else a[1], code, faction, side == "pilot")
		HULL.separate_imported_rooms(ship)
		var holder := ROOT.hold(world, ship, -1.0, -1.0)
		var fx = FX.new()
		world.add_child(fx)
		fx.manual = true
		fx.setup({"death_story": "strain", "quality": "high", "camera": null, "shake": 0.0})
		fx.add_ship("p", holder, {"faction": faction, "cls": "Cruiser", "size": 0.8})
		var s = fx.ship("p")
		var L: float = s.hull.L
		var cam := Camera3D.new()
		cam.fov = 45.0
		cam.far = 4000.0
		world.add_child(cam)
		cam.make_current()
		var centre: Vector3 = holder.global_position
		# the cam 26 framing of trim_mask_probe (b 0.98, yaw 0.35), at 26 world units
		var b := 0.98
		var yaw := -PI / 2.0 + 0.35
		cam.look_at_from_position(centre + Vector3(cos(yaw) * sin(b), cos(b), -sin(yaw) * sin(b)) * dist, centre, Vector3.UP)
		fx.death("p", "big")
		var t := 0.0
		for at in MOMENTS:
			while t < at - 1e-4:
				fx.step(1.0 / 60.0)
				t += 1.0 / 60.0
				if int(round(t * 60.0)) % 10 == 0:
					await process_frame
			for k in 4:
				await process_frame
			await RenderingServer.frame_post_draw
			var img := root.get_texture().get_image()
			var path := out.path_join("%s_%s_death_%.1fs_c%d.png" % [code, side, at, int(dist)])
			load("res://tools/picture_provenance.gd").save_png(img, path, "cloud direction check")
			print("%s +%.1fs L %.2f facts %s wrote %s" % [side, at, L, JSON.stringify(_facts(world)), path])
		fx.queue_free()
		world.queue_free()
		for k in 6:
			await process_frame
	quit(0)
