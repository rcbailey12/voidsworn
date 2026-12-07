extends SceneTree
## Refs #2486. Bench only. Reads the installed baseline and scratch GLBs, never writes game assets.
const LOOK = preload("res://render/look.gd")
const CAM = preload("res://render/camera_rig.gd")
const BUILD = preload("res://render/build_assets.gd")
const HULL = preload("res://fx/fx_hull.gd")
const BREACH = preload("res://fx/fx_breach.gd")
const DEATH = preload("res://fx/fx_death.gd")
const PROBE = preload("res://tools/ci/placement_probe.gd")
const PIC = preload("res://tools/picture_provenance.gd")
const CODES := ["station_T2", "station_outpost", "station_T2_broken"]
const ANCHOR_TOL := 0.075
const STAGE := "pre-merge capture"
const INDEX_SIZE := Vector2i(1280, 720)
const CLOSE_SIZE := Vector2i(1920, 1080)
const SKIN_MAPS := [&"albedo_texture", &"roughness_texture", &"metallic_texture", &"ao_texture", &"normal_texture"]

class DeathSubject extends RefCounted:
	var hull
	var faction := "corsair" # shared metal cut profile only, never the station's paint or lamps
	var fac := {}
	var squadron := false
	var death_tier := "capital"
	var death_big := true
	var id := "station_T2_pilot"

var world: Node3D
var viewport: SubViewport
var camera
var lod_count := 0


func _init() -> void:
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func fail(message: String) -> void:
	printerr("STATION PILOT FAIL: " + message)
	quit(1)


func mip_finish(mat: BaseMaterial3D, maps: Dictionary) -> bool:
	# Raw embedded GLB images have only level 0. The ship cache and S2 pilot
	# both build mip chains before sampling their painted steel at battle scale.
	for prop: StringName in SKIN_MAPS:
		var source := mat.get(prop) as Texture2D
		if source == null:
			return false
		var normal := prop == &"normal_texture"
		var key := [source.get_instance_id(), normal]
		if not maps.has(key):
			var img := source.get_image()
			if img == null or img.is_empty() or img.generate_mipmaps() != OK:
				return false
			if normal:
				img.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_NORMAL)
			elif img.compress(Image.COMPRESS_BPTC) != OK:
				img.compress(Image.COMPRESS_S3TC)
			if not img.has_mipmaps():
				return false
			maps[key] = ImageTexture.create_from_image(img)
		mat.set(prop, maps[key])
	return mat.texture_filter == BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC


func load_station(path: String, is_pilot: bool) -> Node3D:
	lod_count = 0
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
	if BUILD.append_ship_glb(doc, path, state) != OK:
		return null
	if is_pilot:
		for model in state.get_meshes():
			var im: ImporterMesh = model.get_mesh()
			im.generate_lods(60.0, 25.0, []) # identical to the ship importer
			for si in im.get_surface_count():
				lod_count += im.get_surface_lod_count(si)
	var station := doc.generate_scene(state) as Node3D
	if station == null:
		return null
	world.add_child(station)
	var materials := {}
	var maps := {}
	var skin_mipped := false
	var finish: Dictionary = extract(station, "station_pilot").get("finish", {})
	for mi in station.find_children("*", "MeshInstance3D", true, false):
		for i in mi.mesh.get_surface_count():
			var src: Material = mi.mesh.surface_get_material(i)
			if src == null:
				continue
			if not materials.has(src):
				var adjusted := src.duplicate()
				# Godot drops glTF material extras. Station finish rides in the root's extras.
				if is_pilot:
					adjusted.set_meta("extras", finish)
				var painted := LOOK.hull(adjusted, "station_neutral" if is_pilot else "hegemony")
				if is_pilot and (_skin(src) or src.resource_name.begins_with("station_in_")):
					if not mip_finish(painted as BaseMaterial3D, maps):
						printerr("Could not prepare mipmapped finish for " + src.resource_name)
						station.free()
						return null
					skin_mipped = skin_mipped or _skin(src)
				materials[src] = painted
			mi.set_surface_override_material(i, materials[src])
	if is_pilot and not skin_mipped:
		station.free()
		return null
	if skin_mipped:
		print("STATION FINISH PASS: ", maps.size(), " mipmapped skin and interior textures, anisotropic filter")
	return station


func extract(station: Node3D, key: String) -> Dictionary:
	var nodes := [station]
	nodes.append_array(station.find_children("*", "Node3D", true, false))
	for n in nodes:
		var ex: Dictionary = n.get_meta("extras", {})
		if ex.has(key):
			return ex[key]
	return {}


func scan(station: Node3D, code: String) -> Dictionary:
	var analysis = HULL.new()
	analysis._authored(station) # read real seam and interior role metadata
	var meshes := station.find_children("*", "MeshInstance3D", true, false)
	meshes = meshes.filter(func(n):
		var mesh_name := String(n.name)
		return not mesh_name.ends_with("drifting_fragments") and not mesh_name.ends_with("displaced_ring")
	)
	var faces := HULL.faces_of(station, meshes)
	var surface := PROBE.Surface.new(faces)
	var markers: Array[Node3D] = []
	var off := 0
	for n in station.find_children("hp_*", "Node3D", true, false):
		var p := station.to_local(n.global_position)
		if surface.distance_to(p) > ANCHOR_TOL:
			off += 1
		markers.append(n)
	var rooms := 0
	var skin_ao := 0.0
	for mi in meshes:
		for i in mi.mesh.get_surface_count():
			var src: Material = mi.mesh.surface_get_material(i)
			if HULL.interior_material(src):
				rooms += 1
			elif src != null and _skin(src):
				skin_ao = (mi.get_active_material(i) as BaseMaterial3D).ao_light_affect
	var size := AABB()
	if not faces.is_empty():
		size = AABB(faces[0], Vector3.ZERO)
		for p in faces:
			size = size.expand(p)
	analysis.box = size
	analysis.L = size.size.x
	analysis.H = size.size.y
	analysis.W = size.size.z
	analysis.c = size.get_center()
	print(code, ": ", lod_count, " import LODs | ", rooms, " interior surfaces | ", off, " off hull of ", markers.size(), " anchors")
	var finish: Dictionary = extract(station, "station_pilot").get("finish", {})
	var authored_ao := float(finish.get("ao_light", 0.0))
	if not analysis.authored or rooms < 4 or lod_count <= 0 or not is_equal_approx(skin_ao, authored_ao) \
			or authored_ao < 0.35 or authored_ao > 0.55 \
			or off != 0 or markers.size() < 16 or surface.distance_to(Vector3.ONE * 1000.0) <= ANCHOR_TOL:
		return {}
	analysis.tm = TriangleMesh.new()
	analysis.tm.create_from_faces(faces)
	return {"analysis": analysis, "meshes": meshes, "markers": markers, "off": off}


func make_world(check_only: bool) -> void:
	if check_only:
		world = Node3D.new()
		root.add_child(world)
		return
	viewport = SubViewport.new()
	viewport.size = INDEX_SIZE
	viewport.own_world_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	world = Node3D.new()
	viewport.add_child(world)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color("080c12")
	world.add_child(env)
	var key := DirectionalLight3D.new()
	world.add_child(key)
	key.look_at(LOOK.KEY_DIR)
	var fill := DirectionalLight3D.new()
	world.add_child(fill)
	fill.look_at(LOOK.FILL_DIR)
	LOOK.apply(env.environment, key, fill)
	camera = CAM.new()
	world.add_child(camera)
	camera.set_process(false)
	camera.input_enabled = false
	camera.current = true


func snap(path: String, radius: float, target: Vector3, bearing := -2.08) -> bool:
	var size := CLOSE_SIZE if radius == 26.0 else INDEX_SIZE
	viewport.size = size
	camera.r = radius
	camera.a = bearing
	camera.b = 0.98
	camera.t = target
	camera.snap()
	for i in 16:
		await process_frame
	await RenderingServer.frame_post_draw
	var frame := viewport.get_texture().get_image()
	return frame.get_size() == size and preload("res://tools/picture_provenance.gd").save_png(frame, path, STAGE) == OK


func hit(station: Node3D, info: Dictionary) -> Vector3:
	var h = info.analysis
	var contacts: Array = info.markers.filter(func(n): return str(n.name).begins_with("hp_breach_"))
	contacts.sort_custom(func(a, b): return a.global_position.z > b.global_position.z)
	var ray := {}
	for mark in contacts:
		var point := station.to_local(mark.global_position as Vector3)
		var outward := Vector3(point.x, 0, point.z).normalized()
		var fitted: Dictionary = h.contact_surface(point, outward)
		if not fitted.is_empty() and point.distance_to(fitted["p"]) <= ANCHOR_TOL:
			ray = fitted
			break
	if ray.is_empty():
		return Vector3.INF
	var wound := BREACH.hole(h, ray["p"], ray["n"], 2.25, -.24, .12, 2486.0)
	wound.cut = 2.2
	var mouths := BREACH._mouth_uniforms([wound])
	if mouths.get("count", 0) != 1:
		return Vector3.INF
	for mi in info.meshes:
		for i in mi.mesh.get_surface_count():
			var source: Material = mi.mesh.surface_get_material(i)
			var m: ShaderMaterial
			if HULL.interior_material(source):
				m = HULL.interior_material_v2(source, station.global_transform.affine_inverse(), mouths, {}, h.L)
			else:
				m = HULL.damage_material(mi.get_active_material(i), station.global_transform.affine_inverse(), mouths, h.L)
				HULL.set_wear(m, .36, [Vector4(wound.c.x, wound.c.y, wound.c.z, 5.4)])
			mi.set_surface_override_material(i, m)
	return station.to_global(wound.c)


func death_cut(station: Node3D, info: Dictionary) -> Node3D:
	var h = info.analysis
	var s := DeathSubject.new()
	s.hull = h
	# The battle's shared cut uses the two authored arm-collar tears. Drum
	# seams stay in the supplied contract for the other death poses.
	var authored: Array = h.seams
	h.seams = authored.filter(func(row): return not row.has("span"))
	var r := RandomNumberGenerator.new()
	r.seed = 2486
	var plan := DEATH.fracture_plan(null, s, r)
	h.seams = authored
	DEATH._init_dirs()
	var surfaces := []
	for mi in info.meshes:
		for i in mi.mesh.get_surface_count():
			var src: Material = mi.mesh.surface_get_material(i)
			var is_inside := HULL.interior_material(src)
			surfaces.append({"arrays": mi.mesh.surface_get_arrays(i), "xf": station.global_transform.affine_inverse() * mi.global_transform,
				"mat": src if is_inside else mi.get_active_material(i), "interior": is_inside,
				"fmt": 0, "skin": _skin(src)})
	var pieces := DEATH._cut({"seeds": plan.seeds, "surfs": surfaces, "cause": "blast", "organic": false,
		"faction": s.faction, "L": h.L, "cap_kind": DEATH.CAP_METAL, "plan": plan, "authored": true,
		"ragged": true, "sites": true, "sp": h.sp, "sn": h.sn})
	var wreck_parts := Node3D.new()
	world.add_child(wreck_parts)
	var main_count := 0
	for i in pieces.size():
		var pc: Dictionary = pieces[i]
		if pc.surfs.is_empty():
			continue
		if i < int(plan.n_main):
			main_count += 1
		var chunk := MeshInstance3D.new()
		chunk.mesh = DEATH._piece_mesh(pc, true)
		wreck_parts.add_child(chunk)
		# Shared death-cut chunks keep their origin, then separate a little for the readback.
		if i < int(plan.n_main):
			chunk.position = Vector3((i - 1) * 8.0, 0.0, -(i - 1) * 2.0)
			chunk.rotation.y = float(i - 1) * .12
		else:
			chunk.position = Vector3(sin(i * 1.62) * 4.4, cos(i * .80) * 2.3, 2.8)
	print("STATION DEATH CUT: ", main_count, " main chunks, ", wreck_parts.get_child_count(), " visible total")
	if main_count < 2:
		wreck_parts.free()
		return null
	return wreck_parts


func dots(station: Node3D, marks: Array) -> Node3D:
	var group := Node3D.new()
	station.add_child(group)
	var colors := {"breach": Color.CORAL, "board": Color.AQUAMARINE, "light": Color.WHEAT, "rcs": Color.SKY_BLUE}
	for mark in marks:
		var inst := MeshInstance3D.new()
		var sphere := SphereMesh.new()
		sphere.radius = .31
		sphere.height = .62
		inst.mesh = sphere
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.no_depth_test = true
		m.albedo_color = colors.get(str(mark.name).split("_")[1], Color.WHITE)
		inst.material_override = m
		group.add_child(inst)
		inst.global_position = mark.global_position
	return group


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3:
		fail("expected BAKE_DIR INSTALLED_T2_GLB RAW_DIR (or --check)")
		return
	var check_only := args[2] == "--check"
	if not check_only and (RenderingServer.get_current_rendering_method() != "forward_plus" or PIC.capture_is_direction_check()):
		fail("a Forward+ hardware capture is required")
		return
	make_world(check_only)
	var old: Node3D
	if not check_only:
		old = load_station(args[1], false)
		if old == null:
			fail("installed T2 GLB is absent or unreadable")
			return
		for radius in [26.0, 170.0]:
			if not await snap(args[2].path_join("installed_%d.png" % int(radius)), radius,
					Vector3(-4, 12, 9) if radius == 26 else Vector3(0, 4, 0)):
				fail("save installed view")
				return
		old.free()
	for code in CODES:
		var candidate := load_station(args[0].path_join(code).path_join(code + ".glb"), true)
		if candidate == null:
			fail("could not load " + code)
			return
		var info := scan(candidate, code)
		if info.is_empty():
			fail("import, damage labels, LODs or anchors for " + code)
			return
		if check_only:
			if code == "station_T2":
				var check_parts := death_cut(candidate, info)
				if check_parts == null:
					fail("headless death cut did not split the station")
					return
				check_parts.free()
				if not hit(candidate, info).is_finite():
					fail("headless hit did not find the station skin")
					return
				print("STATION HIT PASS: modeled exterior contact and wound materials")
			candidate.free()
			continue
		for radius in [26.0, 170.0]:
			var target := Vector3(-4, 12, 9) if radius == 26.0 else Vector3(0, 4, 0)
			if code == "station_outpost" and radius == 26.0:
				target = Vector3(0, 2, 0)
			elif code == "station_T2_broken" and radius == 26.0:
				# Keep the snap in frame from T2's lit bearing, not its shadow side.
				target = Vector3(-8, 1, -29)
			var shot := "%s_cam26.png" % code if radius == 26.0 else "%s_170.png" % code
			if not await snap(args[2].path_join(shot), radius, target):
				fail("save candidate view " + code)
				return
		var group := dots(candidate, info.markers)
		if not await snap(args[2].path_join(code + "_anchors.png"), 170.0 if code != "station_outpost" else 60.0, Vector3(0, 4, 0)):
			fail("save station anchor overlay " + code)
			return
		group.free()
		if code == "station_T2":
			var parts := death_cut(candidate, info)
			if parts == null:
				fail("authored death path did not split the station")
				return
			parts.hide()
			var impact := hit(candidate, info)
			if not impact.is_finite() or not await snap(args[2].path_join("station_hit.png"), 26.0, impact, -1.05):
				fail("hit has no mounted contact or no saved view")
				return
			candidate.hide()
			parts.show()
			if not await snap(args[2].path_join("station_death.png"), 170.0, Vector3(0, 4, 0)):
				fail("save death cut view")
				return
			parts.free()
		candidate.free()
	print("STATION PILOT PASS")
	quit(0)


# Run 7 (issue 2924): the outside metal is the ships' paint stack, one material per atlas group (<code>_g<i>_hull_mat or _parts_mat).
static func _skin(src: Material) -> bool:
	if src == null:
		return false
	var re := RegEx.create_from_string("^station_(T2(_broken)?|outpost)_g[0-9]+_(hull|parts)_mat$")
	return re.search(src.resource_name) != null
