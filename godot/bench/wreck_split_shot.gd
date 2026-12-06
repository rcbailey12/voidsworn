extends SceneTree
# Issue 2966 r7: a light Forward+ still of a written ship GLB broken by the game's own death cut, for a cloud check of
# the wreck insides (torn plate finish, bow faces) when the full look bench is too slow on a CPU renderer (lavapipe).
# Not the look bench: no sky, no grade, one key and one fill light; the pictures are direction checks, the PC pilot is
# the real proof.
#   VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a godot --rendering-driver vulkan --path godot \
#       --script res://bench/wreck_split_shot.gd -- <ship.glb> <out dir> [seconds after split, default 2.0] [debug|plain] [key]
# key: the key light's energy (default 1.4; issue 2966 r8 used 6.9, the battle rig's key, with the fill and ambient cut)
# Writes <out>/split_<view>.png for a few views around the break. "debug" paints each wreck surface a flat colour by
# role (cap, room, hull) and names the colours in <out>/debug_key.txt, to find which faces fight.
const FX = preload("res://fx/fx.gd")
const ROOT = preload("res://tools/ci/world_root.gd")
const HULL = preload("res://fx/fx_hull.gd")

# view name: [direction from the aim point, aim point along the hull length (fraction of L, + is the bow), distance in L]
var views := {
	"fore_port": [Vector3(-0.6, 0.55, 0.9), 0.15, 1.3],
	"fore_stbd": [Vector3(-0.6, 0.55, -0.9), 0.15, 1.3],
	"aft_port": [Vector3(1.0, 0.55, 0.9), -0.15, 1.3],
	"mid_port": [Vector3(0.0, 0.6, 1.0), 0.0, 1.6],
	"mid_stbd": [Vector3(0.0, 0.6, -1.0), 0.0, 1.6],
}


func _init() -> void:
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var out := args[1]
	DirAccess.make_dir_recursive_absolute(out)
	var after := float(args[2]) if args.size() > 2 else 2.0
	var debug := args.size() > 3 and args[3] == "debug"
	root.size = Vector2i(1600, 900)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	doc.append_from_file(args[0], state)
	var ship: Node3D = doc.generate_scene(state)
	var world := Node3D.new()
	root.add_child(world)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.02, 0.03, 0.06)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.32, 0.36, 0.45)
	env.environment.ambient_light_energy = 0.6
	env.environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	world.add_child(env)
	var key := DirectionalLight3D.new()
	key.light_energy = float(args[4]) if args.size() > 4 else 1.4
	if args.size() > 4:
		env.environment.ambient_light_energy = 0.15
	key.shadow_enabled = true
	key.rotation_degrees = Vector3(-48, 35, 0)
	world.add_child(key)
	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.7
	fill.light_color = Color(0.6, 0.7, 1.0)
	fill.rotation_degrees = Vector3(-20, -140, 0)
	world.add_child(fill)
	HULL.separate_imported_rooms(ship)
	var holder := ROOT.hold(world, ship, -1.0, -1.0)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"death_story": "strain", "quality": "high", "camera": null, "shake": 0.0})
	fx.add_ship("p", holder, {"faction": "voidsworn", "cls": "Cruiser", "size": 0.8})
	var s = fx.ship("p")
	var L: float = s.hull.L
	fx.death("p", "big")
	var until := Time.get_ticks_msec() + 120000
	while not s.has_meta("death_split_route") and Time.get_ticks_msec() < until:
		fx.step(1.0 / 60.0)
		await process_frame
	print("route ", s.get_meta("death_split_route", ""), " L ", L)
	for i in int(after * 60.0):
		fx.step(1.0 / 60.0)
		if i % 10 == 0:
			await process_frame
	if debug:
		_paint_debug(world, out)
	var cam := Camera3D.new()
	cam.fov = 20.0
	cam.far = 4000.0
	world.add_child(cam)
	cam.make_current()
	var centre: Vector3 = holder.global_position
	for name in views:
		var dir: Vector3 = (views[name][0] as Vector3).normalized()
		var aim: Vector3 = centre + Vector3(float(views[name][1]) * L, 0.0, 0.0)
		cam.global_position = aim + dir * L * float(views[name][2])
		cam.look_at(aim, Vector3.UP)
		for k in 4:
			await process_frame
		await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		# the shared stamp: a provenance footer and sidecar on every review picture
		preload("res://tools/picture_provenance.gd").save_png(img, out.path_join("split_%s%s.png" % [name, "_debug" if debug else ""]), "pre-merge capture", true)
		print("wrote ", name)
	quit(0)


# Flat colours by surface role so a fight between two faces shows as two colours striping.
func _paint_debug(world: Node, out: String) -> void:
	var key := PackedStringArray()
	var palette := [Color(1, 0.2, 0.2), Color(0.2, 1, 0.2), Color(0.25, 0.4, 1), Color(1, 1, 0.2), Color(1, 0.3, 1),
		Color(0.2, 1, 1), Color(1, 0.6, 0.1), Color(0.6, 0.3, 1), Color(0.5, 1, 0.5), Color(1, 0.6, 0.6)]
	var names := {}
	for mi in world.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null: continue
		for si in m.mesh.get_surface_count():
			var mat := m.get_active_material(si)
			var label := "%s|%s" % [m.name.left(24), mat.resource_name if mat != null and mat.resource_name != "" else (mat.get_class() if mat != null else "none")]
			var tag := String(mat.resource_name) if mat != null and mat.resource_name != "" else ("cap" if m.name.contains("cap") or m.name.contains("slag") else m.name.left(12))
			if not names.has(tag):
				names[tag] = palette[names.size() % palette.size()]
				key.append("%s = %s" % [tag, names[tag]])
			var flat := StandardMaterial3D.new()
			flat.albedo_color = names[tag]
			flat.cull_mode = BaseMaterial3D.CULL_DISABLED
			m.set_surface_override_material(si, flat)
			if label == "": pass
	var f := FileAccess.open(out.path_join("debug_key.txt"), FileAccess.WRITE)
	f.store_string("\n".join(key))
