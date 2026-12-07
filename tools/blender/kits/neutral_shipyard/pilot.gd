extends SceneTree
## Review-only importer. It does not save scenes or touch the game asset folders.
const LOOK := preload("res://render/look.gd")
const CAMERA := preload("res://render/camera_rig.gd")
const SHIP := preload("res://render/ship_view.gd")
const PICTURE := preload("res://tools/picture_provenance.gd")
const ROSTER := [["V17_37", "voidsworn", "Sunward Crusade"], ["H10_23", "hegemony", "Meridian Directorate"]]
const SKY := Color("#0b1018")
const STAGE := "pilot bake, not installed"
const CAPTURE_SIZE := Vector2i(1920, 1080)
const CLOSE_YARD := Vector2i(694, 259)
const BATTLE_YARD := Vector2i(1216, 538)

var viewport: SubViewport
var world: Node3D
var camera: Camera3D
var yard: Node3D
var ships: Array[Node3D] = []


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3:
		_fail("Usage: pilot.gd -- SCRATCH CODE --verify or pilot.gd -- SCRATCH CODE SHOTS")
		return
	var code := args[1]
	var station := code in ["station_T2", "station_T2_broken"]
	if not station and code not in ["S2", "S2w"]:
		_fail("Unknown neutral prop code")
		return
	var verify := args[2] == "--verify"
	if not verify and (DisplayServer.get_name() == "headless" or PICTURE.capture_is_direction_check()):
		_fail("Pilot capture needs the PC Forward+ renderer")
		return
	var folder := args[0].path_join(code)
	var manifest: Variant = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join("manifest.json")))
	if not manifest is Dictionary or int(manifest.get("run", 0)) < 1:
		_fail("Missing job run in the shipyard manifest")
		return
	var run := int(manifest.run)
	var glb := folder.path_join(code + ".glb")
	var check_file := "export_check.json" if station else code + "_check.json"
	var check = JSON.parse_string(FileAccess.get_file_as_string(folder.path_join(check_file)))
	var glb_sha := FileAccess.get_sha256(glb)
	if not check is Dictionary or not check.get("ok", false) or check.get("glb_sha256") != glb_sha:
		_fail("Run check_export on %s first" % code)
		return
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image_mode = GLTFState.HANDLE_BINARY_IMAGE_MODE_EMBED_AS_UNCOMPRESSED
	if doc.append_from_file(glb, state) != OK:
		_fail("Cannot read scratch GLB for " + code)
		return
	var lods := 0
	for entry: GLTFMesh in state.get_meshes():
		var mesh := entry.get_mesh()
		mesh.generate_lods(60.0, 25.0, [])
		for surface in mesh.get_surface_count():
			lods += mesh.get_surface_lod_count(surface)
	if lods < 4:
		_fail("The pilot importer did not generate LODs")
		return
	yard = doc.generate_scene(state) as Node3D
	var compressed := {}
	if yard == null or not _paint(verify, compressed, station):
		if yard:
			yard.free()
		_fail("Prop is missing its authored metal or packed paint")
		return
	_setup_world(verify)
	world.add_child(yard)
	var animation := _motion(station)
	if animation == null:
		_fail("Missing simultaneous motion on imported yard")
		return
	if not _fittings(check.anchors, not verify, station):
		_fail("Missing fitted anchors on imported yard")
		return
	print("PASS %s run %d Godot pilot import: %d generated LODs, %d fitted anchors, AO 0.45" % [code, run, lods, check.anchors.size()])
	if verify:
		quit(0)
		return
	yard.rotate_y(deg_to_rad(float(check.get("bearing_deg", 0.0))))
	if not _spawn_references():
		_fail("Both faction references must use installed faction hulls")
		return
	var shots := args[2]
	if DirAccess.make_dir_recursive_absolute(shots) != OK:
		_fail("Cannot create the review picture folder")
		return
	var canvas := Image.create_empty(1920, 720, false, Image.FORMAT_RGB8)
	canvas.fill(SKY)
	# At c170 all three subjects share the same scene. Put the c26 crops to the
	# right to keep the entire battle silhouette without shrinking either view.
	_pose(Vector3(0, 5, 0), 170.0)
	_put(canvas, await _grab(), Vector2i(0, 48), BATTLE_YARD, Vector2i(0, 29))
	# Keep both station views on the lit bearing where the ring snaps.
	# The yard eye stays below the roof so an unlit chord cannot fill the crop.
	# Run 7: the station crop target comes from its build (the lit outer face of the bearing ring, issue 2924 item 3).
	var crop: Variant = manifest.get("crop")
	var close := Vector3(float(crop[0]), float(crop[1]), float(crop[2])) if crop is Array and crop.size() == 3 \
		else (Vector3(-8.0, 1.0, -29.0) if station else Vector3(-6.2, 0.2, 1.8))
	_place_at(close, 26.0)
	_put(canvas, await _grab(), Vector2i(1220, 81), CLOSE_YARD)
	yard.hide()
	for i in ships.size():
		ships[i].position = Vector3.ZERO
		ships[i].show()
		ships[1 - i].hide()
		_pose(Vector3.ZERO, 26.0)
		_put(canvas, await _grab(), Vector2i(1220 + i * 349, 397), Vector2i(345, 249))
	await _stamp(canvas, code, run, check, station)
	var name := shots.path_join(code + "_pilot.png")
	if preload("res://tools/picture_provenance.gd").save_png(canvas, name, "pre-merge capture") != OK:
		_fail("Could not save labelled pilot and provenance")
		return
	var report := FileAccess.open(shots.path_join(code + "_pilot_metrics.json"), FileAccess.WRITE)
	if report == null:
		_fail("Could not save the pilot report")
		return
	report.store_string(JSON.stringify({"stage": STAGE, "run": run, "generated_lods": lods,
		"texture_bytes": _texture_bytes(compressed), "scene_video_bytes": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED),
		"anchor_overlay": check.off_hull, "glb_sha256": glb_sha}, "\t"))
	print("PASS %s camera 26 and 170 capture, %s" % [code, STAGE])
	quit(0)


func _paint(verify: bool, compressed: Dictionary, station: bool) -> bool:
	# Run 7: the metal is the neutral stack's baked atlases (shared paint_stack.run through prop_finish), one material per
	# atlas group, named <code>_g<n>_hull_mat or <code>_g<n>_parts_mat. No vertex wear colours any more.
	var painted_name := RegEx.create_from_string("^(S2w?|station_T2(_broken)?|station_outpost)_g[0-9]+_(hull|parts)_mat")
	var materials := {}
	for piece: MeshInstance3D in yard.find_children("*", "MeshInstance3D", true, false):
		for surface in piece.mesh.get_surface_count():
			var mat := piece.get_active_material(surface) as BaseMaterial3D
			if mat != null and station and mat.resource_name.begins_with("station_in_"):
				if not verify and not materials.has(mat):
					_compress_maps(mat, compressed)
				materials[mat] = false
				continue
			if mat == null or painted_name.search(mat.resource_name) == null:
				continue
			if materials.has(mat):
				continue
			var painted := LOOK.hull(mat, "neutral") as BaseMaterial3D
			if not (absf(painted.ao_light_affect - 0.45) < 0.001 and painted.albedo_texture != null
					and painted.ao_texture != null and painted.normal_texture != null):
				print("Steel import: AO ", painted.ao_light_affect, ", base ", painted.albedo_texture != null,
					", occlusion ", painted.ao_texture != null, ", normal ", painted.normal_texture != null,
					", extras ", painted.get_meta("extras", {}))
				return false
			if not verify:
				_compress_maps(painted, compressed)
			materials[mat] = true
	return true in materials.values()


func _setup_world(verify: bool) -> void:
	viewport = SubViewport.new()
	viewport.own_world_3d = true
	viewport.size = CAPTURE_SIZE
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED if verify else SubViewport.UPDATE_ALWAYS
	viewport.msaa_3d = Viewport.MSAA_4X
	root.add_child(viewport)
	world = Node3D.new()
	viewport.add_child(world)
	if verify:
		return
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = SKY
	world.add_child(env)
	var key := DirectionalLight3D.new()
	world.add_child(key)
	var fill := DirectionalLight3D.new()
	world.add_child(fill)
	LOOK.apply(env.environment, key, fill)
	camera = CAMERA.new()
	world.add_child(camera)
	camera.current = true
	camera.set_process(false)
	camera.set("input_enabled", false)


func _motion(station: bool) -> AnimationPlayer:
	for player: AnimationPlayer in yard.find_children("*", "AnimationPlayer", true, false):
		for key in player.get_animation_list():
			if key == "RESET":
				continue
			var anim := player.get_animation(key)
			if anim.length < 19.0 or anim.get_track_count() < (1 if station else 5):
				continue
			anim.loop_mode = Animation.LOOP_LINEAR
			player.play(key)
			player.seek(1.1, true)
			player.pause()
			return player
	return null


func _fittings(rows: Array, render: bool, station: bool) -> bool:
	var parts := {}
	for node: Node3D in yard.find_children("hp_*" if station else "anchor_*", "Node3D", true, false):
		parts[str(node.name)] = node
	for row: Dictionary in rows:
		var point: Node3D = parts.get(str(row.name).validate_node_name())
		if point == null or row.off:
			printerr("Anchor could not be fitted: ", row.name, ", saw ", parts.keys())
			return false
		var target := Vector3(float(row.position[0]), float(row.position[1]), float(row.position[2]))
		if point.global_position.distance_to(target) > 0.001:
			printerr("Anchor moved on import: ", row.name, " from ", target, " to ", point.global_position)
			return false
		if not render or station:
			continue
		var extras: Dictionary = point.get_meta("extras", {})
		if extras.get("state") == "steady" and extras.get("ink") == "work":
			var lamp := SpotLight3D.new()
			var aim: Array = extras.aim
			point.add_child(lamp)
			lamp.look_at(point.global_position + Vector3(aim[0], aim[2], -aim[1]))
			lamp.light_color = Color("#ffe5ba")
			lamp.light_energy = 7.0
			lamp.spot_range = 31.0
			lamp.spot_angle = 28.0
	return parts.size() == rows.size()


func _spawn_references() -> bool:
	for i in ROSTER.size():
		var spec: Array = ROSTER[i]
		var ship := SHIP.new()
		ship.calm = true
		world.add_child(ship)
		ship.setup({"id": spec[0], "cls": "Battleship", "fac": spec[1], "facing": 0},
			Vector3(-59.0 if i == 0 else 59.0, 3.0, 4.0 if i == 0 else -4.0))
		ship.set_process(false)
		if ship.ring:
			ship.ring.hide()
		ship.set_fallback_drive(0.0)
		if ship.hull_source not in ["ships", "hi"] or ship.code != spec[0]:
			return false
		ships.append(ship)
	return true


func _pose(target: Vector3, radius: float) -> void:
	camera.set("a", -1.94)
	camera.set("b", 0.96)
	camera.call("focus", target, radius)
	camera.call("snap")


func _place_at(target: Vector3, radius: float) -> void:
	for ship in ships:
		ship.hide()
	_pose(yard.to_global(target), radius)


func _grab() -> Image:
	for i in 5:
		await RenderingServer.frame_post_draw
	var image := viewport.get_texture().get_image()
	image.convert(Image.FORMAT_RGB8)
	return image


func _put(canvas: Image, frame: Image, dest: Vector2i, size: Vector2i, offset := Vector2i.ZERO) -> void:
	canvas.blit_rect(frame, Rect2i((frame.get_size() - size) / 2 + offset, size), dest)


func _stamp(canvas: Image, code: String, run: int, check: Dictionary, station: bool) -> void:
	# Render text into the PNG rather than rely on the post surrounding it.
	var overlay := SubViewport.new()
	overlay.size = canvas.get_size()
	overlay.transparent_bg = true
	overlay.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(overlay)
	var lines := [
		[Vector2(15, 9), "%s  |  run %d  |  %s  |  anchor_overlay %d off hull" % [code, run, STAGE, check.off_hull]],
		[Vector2(15, 588), "CAM 170     V17_37 Sunward Crusade  /  %s  /  H10_23 Meridian Directorate" % code],
		[Vector2(1220, 52), "CAM 26     %s %s" % [code, "bearing ring" if station else "work bay"]],
		[Vector2(1220, 368), "CAM 26     V17_37"],
		[Vector2(1569, 368), "CAM 26     H10_23"],
	]
	for row in lines:
		var label := Label.new()
		label.position = row[0]
		label.text = row[1]
		label.add_theme_font_size_override("font_size", 19)
		overlay.add_child(label)
	await RenderingServer.frame_post_draw
	var ink := overlay.get_texture().get_image()
	var rgba := canvas.duplicate()
	rgba.convert(Image.FORMAT_RGBA8)
	ink.convert(Image.FORMAT_RGBA8)
	rgba.blend_rect(ink, Rect2i(Vector2i.ZERO, ink.get_size()), Vector2i.ZERO)
	canvas.copy_from(rgba)
	overlay.queue_free()


func _compress_maps(mat: BaseMaterial3D, textures: Dictionary) -> void:
	# Match the ship cache's one shared ORM and separate BC5 normal, mipmapped.
	for prop in ["albedo_texture", "normal_texture", "roughness_texture", "metallic_texture", "ao_texture"]:
		var source: Texture2D = mat.get(prop)
		if source == null:
			continue
		var id := source.get_instance_id()
		if not textures.has(id):
			var image := source.get_image()
			image.generate_mipmaps()
			if prop == "normal_texture":
				image.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_NORMAL)
			elif image.compress(Image.COMPRESS_BPTC) != OK:
				image.compress(Image.COMPRESS_S3TC)
			textures[id] = ImageTexture.create_from_image(image)
		mat.set(prop, textures[id])


func _texture_bytes(textures: Dictionary) -> int:
	var bytes := 0
	for tex: Texture2D in textures.values():
		bytes += tex.get_image().get_data_size()
	return bytes


func _fail(why: String) -> void:
	printerr("Shipyard pilot FAIL: " + why)
	quit(1)
