extends SceneTree
# Issue 2966 r7: a light Forward+ still of a written ship GLB broken by the game's own death cut, for a cloud check of
# the wreck insides (torn plate finish, bow faces) when the full look bench is too slow on a CPU renderer (lavapipe).
# Not the look bench: no sky, no grade, one key and one fill light; the pictures are direction checks, the PC pilot is
# the real proof.
#   VK_ICD_FILENAMES=/opt/lavapipe/lvp_icd.json xvfb-run -a godot --rendering-driver vulkan --path godot \
#       --script res://bench/wreck_split_shot.gd -- <ship.glb> <out dir> [seconds after split, default 2.0] [debug|plain|lamps] [key] [near]
# key: the key light's energy (default 1.4; issue 2966 r8 used 6.9, the battle rig's key, with the fill and ambient cut)
# Writes <out>/split_<view>.png for a few views around the break. "debug" paints each wreck surface a flat colour by
# role (cap, room, hull) and names the colours in <out>/debug_key.txt, to find which faces fight. "lamps" (issue 2966
# r10) draws a mask: the room lamp lenses (interior zone vigil_lamp) flat green, everything else black, unshaded, so the
# plain picture's lamp pixels can be counted and measured at the same framing. "lampview" (issue 2966 r10) looks straight
# at the three wreck room lamps that face most out of their piece, from 0.5 game units, and prints the lens pixels.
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
	var lamps := args.size() > 3 and args[3] == "lamps"
	var near := float(args[5]) if args.size() > 5 else 1.0   # issue 2966 r10: scales every view's distance (0.4: close-ups)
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
	if lamps:
		_paint_lamps(world)
	var cam := Camera3D.new()
	cam.fov = 20.0
	cam.far = 4000.0
	world.add_child(cam)
	cam.make_current()
	if args.size() > 3 and args[3] == "lampview":
		await _lamp_views(world, cam, out)
		quit(0)
		return
	var centre: Vector3 = holder.global_position
	for name in views:
		var dir: Vector3 = (views[name][0] as Vector3).normalized()
		var aim: Vector3 = centre + Vector3(float(views[name][1]) * L, 0.0, 0.0)
		cam.global_position = aim + dir * L * float(views[name][2]) * near
		cam.look_at(aim, Vector3.UP)
		for k in 4:
			await process_frame
		await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		# the shared stamp: a provenance footer and sidecar on every review picture
		preload("res://tools/picture_provenance.gd").save_png(img, out.path_join("split_%s%s.png" % [name, "_debug" if debug else ("_lamps" if lamps else "")]), "pre-merge capture", true)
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


# Issue 2966 r10: the lamp mask (see the header).
func _paint_lamps(world: Node) -> void:
	var lamp := StandardMaterial3D.new()
	lamp.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	lamp.albedo_color = Color(0, 1, 0)
	lamp.cull_mode = BaseMaterial3D.CULL_DISABLED
	var other := StandardMaterial3D.new()
	other.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	other.albedo_color = Color(0, 0, 0)
	other.cull_mode = BaseMaterial3D.CULL_DISABLED
	var n := 0
	for mi in world.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null: continue
		if m.material_override != null:   # effect cards: not part of the mask
			m.visible = false
			continue
		m.material_overlay = null
		for si in m.mesh.get_surface_count():
			var mat := m.get_active_material(si)
			var src: Material = mat.get_meta("fx_hull_source") if mat != null and mat.has_meta("fx_hull_source") else mat
			var is_lamp := src != null and src.has_meta("extras") and str(src.get_meta("extras")).contains("vigil_lamp")
			if is_lamp: n += 1
			m.set_surface_override_material(si, lamp if is_lamp else other)
	print("lamp surfaces ", n)


# Issue 2966 r10: close looks at single wreck room lamps (see the header). Writes lamp_<k>.png and prints, per lamp, the
# lens's on-screen colour (the middle 5x5 pixels) beside the wall next to it.
func _lamp_views(world: Node, cam: Camera3D, out: String) -> void:
	var found: Array = []    # [score, centre, normal]
	var quads := {}          # the wreck's own lamp and deck materials, drawn on a plain card below

	for mi in world.find_children("*", "MeshInstance3D", true, false):
		var m := mi as MeshInstance3D
		if m.mesh == null or not m.is_visible_in_tree() or m.material_override != null: continue
		var mid := m.global_transform * m.mesh.get_aabb().get_center()
		for si in m.mesh.get_surface_count():
			var mat := m.get_active_material(si)
			var src: Material = mat.get_meta("fx_hull_source") if mat != null and mat.has_meta("fx_hull_source") else mat
			if mat is ShaderMaterial and not quads.has("deck") and src != null and src.has_meta("extras") \
					and str(src.get_meta("extras")).contains("deck") and not str(src.get_meta("extras")).contains("vigil"):
				quads["deck"] = mat
			if not (src != null and src.has_meta("extras") and str(src.get_meta("extras")).contains("vigil_lamp")): continue
			if mat is ShaderMaterial and not quads.has("lamp"):
				quads["lamp"] = mat
				var sm := mat as ShaderMaterial
				print("LAMPMAT ", m.name, " ", [sm.get_shader_parameter("fixture_floor"), sm.get_shader_parameter("stock_trim"),
					sm.get_shader_parameter("trusted"), sm.get_shader_parameter("role"), sm.get_shader_parameter("fx_wreck"),
					sm.get_shader_parameter("fx_power"), sm.get_shader_parameter("base_em_tex") != null,
					sm.get_shader_parameter("base_emission"), sm.get_shader_parameter("base_emission_energy"), sm.get_shader_parameter("fx_mouth_count")])
			var arr := m.mesh.surface_get_arrays(si)
			var v: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx = arr[Mesh.ARRAY_INDEX]
			var ii: PackedInt32Array = idx if idx != null else PackedInt32Array(range(v.size()))
			var groups := {}    # one lamp's lens faces: [area-weighted sum, area, best area, best centre, best normal]
			for t in range(0, ii.size() - 2, 3):
				var a := m.global_transform * v[ii[t]]
				var b := m.global_transform * v[ii[t + 1]]
				var c := m.global_transform * v[ii[t + 2]]
				var n := (b - a).cross(c - a)
				var ar := n.length() * 0.5
				if ar < 1e-9: continue
				var cen := (a + b + c) / 3.0
				var key := Vector3i((cen / 0.25).floor())
				var g: Array = groups.get(key, [Vector3.ZERO, 0.0, 0.0, Vector3.ZERO, Vector3.ZERO])
				g[0] = (g[0] as Vector3) + cen * ar
				g[1] = float(g[1]) + ar
				if ar > float(g[2]):
					g[2] = ar
					g[3] = cen
					g[4] = n.normalized()
				groups[key] = g
			for g in groups.values():
				var gc: Vector3 = (g[0] as Vector3) / float(g[1])
				var front: Vector3 = g[3]
				var n: Vector3 = g[4]
				if n.dot(front - gc) < 0.0: n = -n      # the lens face looks away from the rest of its block
				found.append([n.dot((front - mid).normalized()), front, n])
	# The wreck's own lens material (and a deck's beside it) on a plain card facing the camera, far from the wreck, under
	# the same lights: the lens's emitted colour with no bezel, wall or angle in the way.
	# Issue 2966 r10b: a deck card beside it, so the picture shows the lens against lit iron under the same key.
	var cards: Array = []
	for side in [-1, 1]:
		var card := MeshInstance3D.new()
		var qm := QuadMesh.new()
		qm.size = Vector2(0.9, 0.9)
		card.mesh = qm
		world.add_child(card)
		card.global_position = Vector3(0.5 * side, 400, 0)
		cards.append(card)
	var lights := world.find_children("*", "Light3D", true, false)
	for key in ["lamp", "lamp_dark"]:
		if not quads.has("lamp"): continue
		# lamp: under the scene's key and fill; lamp_dark: every light off, so only the lens's own glow is left
		for l in lights: (l as Light3D).visible = key == "lamp"
		(cards[0] as MeshInstance3D).material_override = quads["lamp"]
		(cards[1] as MeshInstance3D).material_override = quads.get("deck", quads["lamp"])
		# the key falls straight on both cards: the camera sits on the key's side, the cards face it (the worst case)
		var kd := Vector3(0, 0, -1)
		var best_e := -1.0
		for l in lights:
			if l is DirectionalLight3D and (l as Light3D).light_energy > best_e:
				best_e = (l as Light3D).light_energy
				kd = -(l as Node3D).global_transform.basis.z
		var up := Vector3.UP if absf(kd.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
		var right := kd.cross(up).normalized()
		cam.global_position = Vector3(0, 400, 0) - kd * 1.6
		cam.look_at(Vector3(0, 400, 0), up)
		for i in 2:
			var cd := cards[i] as MeshInstance3D
			cd.global_position = Vector3(0, 400, 0) + right * (0.5 if i == 0 else -0.5)
			cd.look_at(cd.global_position + kd, up)
			cd.rotate_object_local(Vector3.UP, PI)   # a QuadMesh faces +Z; look_at points -Z at the target
		for j in 4:
			await process_frame
		await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		var picks := {}
		for name in ["lamp", "deck"]:
			var c := cam.unproject_position((cards[0] if name == "lamp" else cards[1]).global_position)
			var col := Color(0, 0, 0)
			for dy in range(-4, 5):
				for dx in range(-4, 5):
					col += img.get_pixelv(Vector2i(c) + Vector2i(dx, dy)) / 81.0
			picks[name] = "%d %d %d" % [col.r8, col.g8, col.b8]
		preload("res://tools/picture_provenance.gd").save_png(img, out.path_join("card_%s.png" % key), "pre-merge capture", true)
		print("CARD %s lens sRGB %s deck sRGB %s" % [key, picks["lamp"], picks["deck"]])
	for card in cards: (card as MeshInstance3D).queue_free()
	for l in lights: (l as Light3D).visible = true
	found.sort_custom(func(x, y): return x[0] > y[0])
	var used: Array = []
	var k := 0
	for f in found:
		if k >= 6: break
		var far := true
		for u in used: if (u as Vector3).distance_to(f[1]) < 1.5: far = false
		if not far: continue
		used.append(f[1])
		var n: Vector3 = f[2]
		var up := Vector3.UP if absf(n.dot(Vector3.UP)) < 0.9 else Vector3.FORWARD
		cam.global_position = f[1] + n * 0.5 + up * 0.08
		cam.look_at(f[1], up)
		for j in 4:
			await process_frame
		await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		var c := Vector2i(img.get_width() / 2, img.get_height() / 2)
		var lens := Color(0, 0, 0)
		for dy in range(-2, 3):
			for dx in range(-2, 3):
				lens += img.get_pixelv(c + Vector2i(dx, dy)) / 25.0
		preload("res://tools/picture_provenance.gd").save_png(img, out.path_join("lamp_%d.png" % k), "pre-merge capture", true)
		print("LAMP %d at %s lens sRGB %d %d %d" % [k, f[1], lens.r8, lens.g8, lens.b8])
		k += 1
