extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 3065 (R554): the trim + mask pilot against its control, one ship at a time, in the game's renderer and light rig.
# Loads the control export (today's per-ship atlases) and the pilot export (tools/recipe/trim_mask_pilot.py) of one ship the way
# the game builds them (render/build_assets.gd: BC7 colour, BC5 normals, mipmaps), draws each through look.gd, and writes:
#   <out>/<code>_trim_probe.json   GPU texture memory (Performance RENDER_TEXTURE_MEM_USED) of each ship, alone, and the saving
#   <out>/<code>_<control|pilot>_c<cam>.png   the ship at the battle camera (170) and the close-up (26), fov 45, b 0.98
# Needs a window and a GPU (Ryan's PC, or lavapipe in a cloud thread: VK_ICD_FILENAMES and xvfb-run). With no --control and
# --pilot it says SKIP and exits 0 (it is a probe, not a gate).
#   godot --path godot --script res://render/test/trim_mask_probe.gd -- --control <folder> --pilot <folder> --code V16_37
#       --out <folder> [--length 14.5] [--size 1280x720] [--cams 170,26]
#       --out <folder> [--length 14.5] [--size 1280x720] [--cams 170,26] [--faction <id>] [--stage <picture stage>]
const LOOK := preload("res://render/look.gd")
const TM := preload("res://render/trim_mask_material.gd")
const BA := preload("res://render/build_assets.gd")
const PROV := preload("res://tools/picture_provenance.gd")

var args := {}


func _init() -> void:
	GUARD.arm(self, "trim_mask_probe", 2400.0)   # under a minute on the PC; a cloud CPU renderer (lavapipe) takes 10 to 20 minutes
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		if a[i].begins_with("--") and i + 1 < a.size():
			args[a[i].substr(2)] = a[i + 1]
			i += 1
		i += 1
	if not args.has("control") or not args.has("pilot"):
		print("trim_mask_probe: SKIP (give --control and --pilot export folders)")
		quit(0)
		return
	_run.call_deferred()


func _frames(n: int) -> void:
	for k in n:
		await process_frame


func _load(folder: String, code: String, pilot: bool) -> Node3D:
	var doc := GLTFDocument.new()
	var st := GLTFState.new()
	st.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
	if BA.append_ship_glb(doc, folder.path_join(code + ".glb"), st) != OK:
		push_error("trim_mask_probe: glb not read in " + folder)
		return null
	var done := {}
	for m in st.get_materials():
		var bm := m as BaseMaterial3D
		if bm == null:
			continue
		for pr in bm.get_property_list():
			var prop: String = pr["name"]
			var t = bm.get(prop)
			if t is Texture2D:
				var key := [t.get_instance_id(), prop == "normal_texture"]
				if not done.has(key):
					done[key] = ImageTexture.create_from_image(TM.compressed((t as Texture2D).get_image(), prop == "normal_texture"))
				bm.set(prop, done[key])
	for mesh in st.get_meshes():
		mesh.get_mesh().generate_lods(60.0, 25.0, [])
	var root := doc.generate_scene(st) as Node3D
	if pilot:
		print("trim_mask_probe: %d pilot surfaces in %s" % [TM.prepare(root, folder), folder])
	var fac := str(args.get("faction", "ithar" if code.begins_with("I") else "voidsworn"))
	var box := AABB()
	var first := true
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		for si in m.mesh.get_surface_count():
			var src := m.mesh.surface_get_material(si)
			if src != null:
				m.set_surface_override_material(si, LOOK.hull(src, fac, true))
		var bb := m.get_aabb()
		box = bb if first else box.merge(bb)
		first = false
	var k := float(args.get("length", "14.5")) / maxf(box.size.x, 1e-3)
	var holder := Node3D.new()
	holder.add_child(root)
	root.scale = Vector3.ONE * k
	root.position = -box.get_center() * k
	return holder


# What the ship's drawn materials hold, biggest first: each texture once, with its size in memory.
func _textures_of(ship: Node) -> Array:
	var seen := {}
	var out := []
	for mi in ship.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		for si in m.mesh.get_surface_count():
			var mat := m.get_active_material(si)
			if mat == null:
				continue
			var texs := {}
			if mat is ShaderMaterial:
				for u in (mat as ShaderMaterial).shader.get_shader_uniform_list():
					var v = (mat as ShaderMaterial).get_shader_parameter(u["name"])
					if v is Texture:
						texs[u["name"]] = v
			elif mat is BaseMaterial3D:
				for pr in mat.get_property_list():
					var v = mat.get(pr["name"])
					if v is Texture:
						texs[pr["name"]] = v
			for slot in texs:
				var t: Texture = texs[slot]
				if seen.has(t.get_rid()):
					continue
				seen[t.get_rid()] = true
				var bytes := 0
				var size := ""
				if t is Texture2DArray:
					var ta := t as Texture2DArray
					for k in ta.get_layers():
						bytes += ta.get_layer_data(k).get_data_size()
					size = "%dx%dx%d" % [ta.get_width(), ta.get_height(), ta.get_layers()]
				elif t is Texture2D:
					var img := (t as Texture2D).get_image()
					if img != null:
						bytes = img.get_data_size()
					size = "%dx%d" % [(t as Texture2D).get_width(), (t as Texture2D).get_height()]
				out.append({"slot": slot, "material": mat.resource_name, "size": size, "bytes": bytes})
	out.sort_custom(func(x, y): return x["bytes"] > y["bytes"])
	return out


func _shoot(cam: Camera3D, r: float, path: String) -> void:
	var b := 0.98
	var a := -PI / 2.0 + float(args.get("yaw", "0.35"))
	var p := Vector3(cos(a) * sin(b), cos(b), -sin(a) * sin(b)) * r
	cam.look_at_from_position(p, Vector3.ZERO, Vector3.UP)
	await _frames(6)
	var img := root.get_texture().get_image()
	# the picture's stage (issue 1567): a software renderer is a cloud direction check; the PC's look is a pre-merge capture
	var stage := str(args.get("stage", "cloud direction check" if RenderingServer.get_video_adapter_name().containsn("llvmpipe") else "pre-merge capture"))
	if PROV.save_png(img, path, stage) != OK:
		push_error("trim_mask_probe: could not save " + path)
	print("trim_mask_probe: wrote " + path)


func _run() -> void:
	var size := str(args.get("size", "1280x720")).split("x")
	root.size = Vector2i(int(size[0]), int(size[1]))
	var code := str(args.get("code", "V16_37"))
	var out := str(args.get("out", "user://trim_mask_probe"))
	DirAccess.make_dir_recursive_absolute(out)
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.01, 0.012, 0.02)
	we.environment = env
	var key := DirectionalLight3D.new()
	var fill := DirectionalLight3D.new()
	var cam := Camera3D.new()
	cam.fov = 45.0
	cam.far = 4000.0
	root.add_child(we)
	root.add_child(key)
	root.add_child(fill)
	root.add_child(cam)
	cam.current = true
	LOOK.apply(env, key, fill, {"quality": str(args.get("quality", "max"))})
	await _frames(4)
	var cams: PackedStringArray = str(args.get("cams", "170,26")).split(",")
	var rep := {"code": code, "issue": 3065, "renderer": RenderingServer.get_video_adapter_name(), "ships": {}}
	for which in ["control", "pilot"]:
		var base := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED)
		var ship := _load(str(args[which]), code, which == "pilot")
		if ship == null:
			quit(1)
			return
		await _frames(4)
		root.add_child(ship)
		await _frames(4)
		var used := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) - base
		var parts := _textures_of(ship)
		var shots := []
		for c in cams:
			var pth := out.path_join("%s_%s_c%s.png" % [code, which, c])
			await _shoot(cam, float(c), pth)
			shots.append(pth)
		rep["ships"][which] = {"folder": args[which], "texture_mem_bytes": int(used), "shots": shots, "textures": parts}
		print("trim_mask_probe: %s %s texture memory %.1f MB" % [code, which, used / 1048576.0])
		ship.queue_free()
		await _frames(4)
	var c0 := float(rep["ships"]["control"]["texture_mem_bytes"])
	var p0 := float(rep["ships"]["pilot"]["texture_mem_bytes"])
	rep["saving"] = 1.0 - p0 / maxf(c0, 1.0)
	print("trim_mask_probe: %s pilot uses %.1f%% less texture memory than its control (trim set included)" % [code, rep["saving"] * 100.0])
	var f := FileAccess.open(out.path_join(code + "_trim_probe.json"), FileAccess.WRITE)
	f.store_string(JSON.stringify(rep, " "))
	f.close()
	quit(0)
