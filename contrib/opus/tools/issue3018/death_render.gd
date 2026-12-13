extends SceneTree
# Issue 3018 run 8 cloud look: kill one exported ship the way death_seam_check does (its own class and faction), with a
# chosen joint forced, and save stills of the split at the bench cameras. Lavapipe Forward+ under xvfb; direction check only.
#   godot --path godot --rendering-driver vulkan --script res://fx/test/_death_render.gd -- <glb> <out prefix> [joint] [t after split...]
# Copy it to godot/fx/test/_death_render.gd to run (never commit it there); needs the project imported. VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json
# and xvfb-run; RENDER_EXPOSURE=0.3 for an unbaked (white) export.
const FX := preload("res://fx/fx.gd")
const ROOT := preload("res://tools/ci/world_root.gd")
const HULL := preload("res://fx/fx_hull.gd")
const LOOK := preload("res://render/look.gd")
const CAMRIG := preload("res://render/camera_rig.gd")
const LSPLIT := preload("res://fx/fx_layers.gd")


func _init() -> void:
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _game_ship(path: String) -> String:
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.size() < 20: return ""
	var doc = JSON.parse_string(bytes.slice(20, 20 + bytes.decode_u32(12)).get_string_from_utf8())
	if not doc is Dictionary: return ""
	var ex = doc.get("asset", {}).get("extras", {})
	return str(ex.get("game_ship", "")) if ex is Dictionary else ""


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var path: String = args[0]
	var out: String = args[1]
	var joint := int(args[2]) if args.size() > 2 else -1
	var times: Array = []
	for i in range(3, args.size()): times.append(float(args[i]))
	if times.is_empty(): times = [0.6]
	print("RENDER layers ", LSPLIT.LAYERS.filter(func(l): return LSPLIT.on(l)))
	root.size = Vector2i(1920, 1080)
	var world := Node3D.new()
	root.add_child(world)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.01, 0.012, 0.02)
	var we := WorldEnvironment.new()
	we.environment = env
	world.add_child(we)
	var key := DirectionalLight3D.new()
	world.add_child(key)
	var fill := DirectionalLight3D.new()
	world.add_child(fill)
	LOOK.apply(env, key, fill, {"quality": "high"})
	key.directional_shadow_max_distance = 600.0
	env.glow_enabled = false
	env.tonemap_exposure *= float(OS.get_environment("RENDER_EXPOSURE")) if OS.get_environment("RENDER_EXPOSURE") != "" else 1.0
	var cam = CAMRIG.new()
	world.add_child(cam)
	cam.input_enabled = false
	cam.keyboard_enabled = false
	cam.current = true
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		print("RENDER cannot load ", path)
		quit(1)
		return
	var ship: Node3D = doc.generate_scene(state)
	HULL.separate_imported_rooms(ship)
	var holder := ROOT.hold(world, ship)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "max", "camera": cam, "shake": 0.0})
	var gs := _game_ship(path)
	var info := {"faction": "corsair", "cls": "Battle-barge", "size": 1.22}
	var hulls: Dictionary = (JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json")) as Dictionary).get("tables", {}).get("HULLS", {})
	if hulls.has(gs):
		info = {"faction": str(hulls[gs]["fac"]), "cls": str(hulls[gs]["cls"]), "size": 1.22}
	print("RENDER dies as ", info)
	fx.add_ship("T", holder, info)
	var s = fx.ship("T")
	var cut_at := Vector3.ZERO
	if joint >= 0:
		var seams_t: Array = s.hull.seams.filter(func(q): return not q.has("span"))
		s.set_meta("last_hit", [seams_t[joint]["at"]])
		cut_at = seams_t[joint]["at"]
		print("RENDER forced joint ", joint, " at ", seams_t[joint]["at"])
	for i in 30:
		fx.step(1.0 / 60.0)
		await process_frame
	var focus: Vector3 = (s.root as Node3D).to_global(cut_at) if s.root is Node3D else holder.global_position
	print("RENDER focus ", focus, " holder ", holder.global_position)
	cam.a = -PI / 2.0
	cam.b = 0.98
	cam.r = 26.0
	cam.t = Vector3(focus.x, 0, focus.z)
	cam.snap()
	for i in 4: await process_frame
	root.get_texture().get_image().save_png(out + "_rest_c26.png")
	fx.death("T", "big")
	var t0: float = fx.now
	var shots := times.duplicate()
	var guard := 0
	while not shots.is_empty() and guard < 1200:
		guard += 1
		fx.step(1.0 / 60.0)
		await process_frame
		var split_t: float = float(s.get_meta("death_split", t0 + 1.0))
		if fx.now >= split_t + float(shots[0]):
			var tt: float = shots.pop_front()
			for r in [26.0, 60.0]:
				cam.r = r
				cam.snap()
				await process_frame
				await process_frame
				root.get_texture().get_image().save_png("%s_split%.1f_c%d.png" % [out, tt, int(r)])
			cam.r = 26.0
			cam.snap()
			print("RENDER shot split+", tt, " at ", fx.now - t0)
	print("RENDER done")
	quit(0)
