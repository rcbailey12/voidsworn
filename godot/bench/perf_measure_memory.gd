extends "res://bench/perf_measure_common.gd"

const GATE := preload("res://bench/scene_gate.gd")
const BAKES := preload("res://world/world_bake.gd")
const CAMPAIGN := preload("res://campaign/campaign.gd")
const MAP_UI := preload("res://ui/campaign/campaign_ui.gd")
const WORLD := preload("res://world/world.gd")
const MAPS := ["planet", "storm", "belt"]
const STAGES := ["map", "battle_1", "leave_1", "battle_2", "leave_2"]
const CAMPAIGN_SEED := 2691
const PERF := preload("res://bench/performance_1780.gd")
const SKY := preload("res://world/world_sky.gd")


class Fixture extends GATE:
	var sector_setting: Dictionary

	func _ready() -> void:
		pass

	func _configure_battle(api) -> void:
		b.args["sector_setting"] = sector_setting
		b.args["battle_aa"] = "default"
		b.args["nebula_wake"] = "true"
		if args["map"] == "belt":
			var terrain: Dictionary = api.R.B["terrain"]
			for hex in terrain.keys():
				if terrain[hex] in ["neb", "storm"]:
					terrain.erase(hex)


func _initialize() -> void:
	_run.call_deferred()


func _hold(images: Dictionary, entries: Dictionary, uploaded: Dictionary, textures: Dictionary) -> int:
	var formats := {}
	for name in ClassDB.class_get_integer_constant_list("Image", true):
		if name.begins_with("FORMAT_"):
			formats[ClassDB.class_get_integer_constant("Image", name)] = name.trim_prefix("FORMAT_")
	var bytes := 0
	for key in entries:
		for image: Image in BAKES._entry_images(entries[key]):
			var object_id := image.get_instance_id()
			var id := str(object_id)
			if not images.has(id):
				var tex: Texture2D = uploaded.get(object_id)
				var rid := TEXTURES.add_texture(textures, tex, "world_bake:" + id) if tex != null else ""
				var size := image.get_data_size()
				images[id] = {"image_id": id, "width": image.get_width(), "height": image.get_height(),
					"format": formats.get(image.get_format(), str(image.get_format())), "mipmaps": image.has_mipmaps(),
					"bytes": size, "texture_rid": rid, "cache_keys": []}
				bytes += size
			images[id]["cache_keys"].append(str(key))
	return bytes


# Issue 3096: wall-clock frame times while the 4K view draws, so bake size changes are checked against the 12.5 ms gate.
func _frame_times(count: int) -> Dictionary:
	var times := []
	for i in count:
		var t := Time.get_ticks_usec()
		await process_frame
		await RenderingServer.frame_post_draw
		times.append(float(Time.get_ticks_usec() - t) / 1000.0)
	times.sort()
	return {"frames": count, "p50_ms": times[count / 2], "p95_ms": times[int(count * 0.95)], "max_ms": times[-1]}


func _snapshot(stage: String, map_ui: CanvasLayer, battle: Node, shown: SubViewport = null) -> Dictionary:
	var timing := await _frame_times(240) if shown != null else {}
	if shown != null and "--pictures" in OS.get_cmdline_user_args():
		var shot := argument("--out").get_basename() + "_" + stage + ".png"
		var stamp := preload("res://tools/picture_provenance.gd")
		if preload("res://tools/picture_provenance.gd").save_png(shown.get_texture().get_image(), shot, stamp.capture_stage()) != OK:
			fail("Cannot save " + shot)
			return {}
	var snapshot := {"stage": stage, "frame_time": timing, "video_bytes": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED),
		"texture_bytes": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED),
		"buffer_bytes": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_BUFFER_MEM_USED),
		"map_visible": map_ui.visible}
	var images := {}
	var textures := {}
	snapshot["held_image_bytes"] = _hold(images, BAKES._cache, BAKES._textures, textures)
	snapshot["held_images_by_id"] = images
	# Also report textures held by the cache that did not match an Image entry.
	for id in BAKES._textures:
		TEXTURES.add_texture(textures, BAKES._textures[id], "world_bake:" + str(id))
	TEXTURES.add_scene(textures, map_ui.map3d, "map")
	if battle != null:
		TEXTURES.add_scene(textures, battle, "battle")
	snapshot["textures"] = await texture_details(textures)
	print("PERF2691 memory ", stage, " held image bytes ", snapshot["held_image_bytes"], " renderer texture bytes ", snapshot["texture_bytes"],
		" frame ms ", timing)
	return snapshot


func _dry() -> void:
	var image := Image.create_empty(8, 8, true, Image.FORMAT_RGBA8)
	var images := {}
	var textures := {}
	var bytes := _hold(images, {"one": image, "two": image}, {}, textures)
	var id := str(image.get_instance_id())
	if bytes != 340 or images.size() != 1 or images[id]["cache_keys"].size() != 2 or not textures.is_empty() \
			or TEXTURES._payload("BC7_SRGB_BLOCK", 8, 8, 1, 4, 1) != 112:
		fail("Image deduplication or mip byte accounting failed.")
		return
	finish("memory", {"maps": MAPS, "stages": STAGES, "held_image_bytes": bytes})


# Issue 3096 (Neon r2): the P1 galaxy sits 4 to 10 degrees below the horizon, 105 to 145 degrees round from the sky's
# anchor (world_sky.gd place_landmarks), so the battle camera, which looks down at the board, never frames it; the campaign
# map draws no galaxy at all. After the timed snapshot, one untimed extra picture per battle aims at it the way
# stop_sky_shots.gd does, then hands the camera back.
func _galaxy_picture(b, shown: SubViewport, stage: String) -> bool:
	var dome: Dictionary = SKY.place_landmarks(b.world._sky_seed, b.world.setting, b.world._yaw, b.world._planet_dir, b.world._planet_ang)
	var eye := Vector3(0, 600, 0)
	b.cam.set_process(false)
	b.cam.h_offset = 0.0
	b.cam.v_offset = 0.0
	b.cam.look_at_from_position(eye, eye + (dome["gal_world"] as Vector3) * 100.0, Vector3.UP)
	var fov: float = b.cam.fov
	b.cam.fov = 45.0
	RenderingServer.global_shader_parameter_set(&"cam_eye", b.cam.global_position)
	RenderingServer.global_shader_parameter_set(&"cam_fwd", -b.cam.global_basis.z)
	RenderingServer.global_shader_parameter_set(&"cam_near", b.cam.near)
	await drawn_frames(12)
	var shot := argument("--out").get_basename() + "_" + stage + "_galaxy.png"
	var stamp := preload("res://tools/picture_provenance.gd")
	var ok: bool = preload("res://tools/picture_provenance.gd").save_png(shown.get_texture().get_image(), shot, stamp.capture_stage()) == OK
	b.cam.fov = fov
	b.cam.set_process(true)
	b.cam.reset_view()
	b.cam.snap()
	await drawn_frames(12)
	if not ok:
		fail("Cannot save " + shot)
	return ok


func _run() -> void:
	if is_dry():
		_dry()
		return
	if not ready_for_gpu():
		return
	var map := argument("--map")
	var look := argument("--board-look", "rocky")
	if map not in MAPS or not PERF.BOARD_LOOK_SEEDS.has(look):
		fail("Pass --map planet, storm, or belt, and --board-look rocky, terran, ice or volcanic.")
		return
	GATE.BL.set_look("cine", false)
	var view := viewport_4k()
	var c := CAMPAIGN.new()
	var error := c.load_tables()
	if not error.is_empty():
		fail(error)
		return
	c.persist_on = false
	c.rng.rnd_seed(CAMPAIGN_SEED)
	c.META = c.defaultMeta()
	c.META["admirals"]["vex"] = true
	c.set_teaching_tips(false)
	c.newRun("vex", "voidsworn", {}, false)
	if c.RUN == null:
		fail("Could not start the seeded campaign.")
		return
	c.mapScreen()
	var ui := MAP_UI.new()
	view.add_child(ui)
	ui.bind(c)
	var deadline := Time.get_ticks_msec() + 180_000
	while (ui.map3d.sector_world == null or ui.map3d.loading or ui.map3d.sector_world.pending_bakes > 0) \
			and Time.get_ticks_msec() < deadline:
		await process_frame
	var map_view: SubViewport = ui.map3d.vp
	await drawn_frames(60)
	if ui.map3d.sector_world == null or ui.map3d.loading or ui.map3d.sector_world.pending_bakes > 0 \
			or not ui.map3d.map_live() or map_view.size != SIZE_4K or not is_equal_approx(map_view.scaling_3d_scale, 1.0):
		fail("The campaign map did not settle at native 4K.")
		return
	# Keep the map priming and in-process battle reload used by stop_sky_timing
	# and load_1434, while leaving the actual campaign map resident between fights.
	var rows := [await _snapshot("map", ui, null, map_view)]
	var seed_for_map: int = PERF.BOARD_LOOK_SEEDS[look][0] if map == "planet" else 4207
	var scene_checks := []
	for turn in [1, 2]:
		# Match the campaign host: the map stays resident but hidden for the battle.
		ui.hide()
		var fixture := Fixture.new()
		fixture.args["map"] = map
		fixture.sector_setting = WORLD.sector_setting(c.RUN)
		fixture.rng.seed = 2070
		fixture.build_wait_usec = 180_000_000
		view.add_child(fixture)
		seed(seed_for_map)
		if not await fixture._build("base", seed_for_map) or GATE.PG.stop_if_any():
			return
		var b = fixture.b
		deadline = Time.get_ticks_msec() + 180_000
		while b.world.pending_bakes > 0 and Time.get_ticks_msec() < deadline:
			await process_frame
		await drawn_frames(60)
		var fogs: Array[Node] = b.world.find_children("*", "FogVolume", true, false)
		var planet := ""
		if is_instance_valid(b.board.planet_node):
			planet = str(b.board.planet_node.get_meta("planet_code", ""))
		if b.world.pending_bakes > 0 or view.size != SIZE_4K or not is_equal_approx(view.scaling_3d_scale, 1.0) \
				or (map == "planet" and planet != PERF.BOARD_LOOK_SEEDS[look][1]) or (map == "storm" and fogs.is_empty()) \
				or (map == "belt" and (not fogs.is_empty() or b.env.volumetric_fog_enabled)):
			fail("Unexpected world, bake state or resolution for " + map)
			return
		scene_checks.append({"battle": turn, "planet_code": planet, "fog_volumes": fogs.size(), "msaa": view.msaa_3d})
		rows.append(await _snapshot("battle_%d" % turn, ui, b, view))
		if "--pictures" in OS.get_cmdline_user_args() and not await _galaxy_picture(b, view, "battle_%d" % turn):
			return
		fixture.queue_free()
		ui.show()
		await drawn_frames(60)
		if is_instance_valid(b) or not ui.map3d.map_live():
			fail("The battle was not freed or the campaign map did not return.")
			return
		rows.append(await _snapshot("leave_%d" % turn, ui, null))
	view.queue_free()
	await process_frame
	STATIC_CACHES.clear_all()
	finish("memory", {"map": map, "board_look": look if map == "planet" else "", "quality": "max", "resolution": [SIZE_4K.x, SIZE_4K.y],
		"campaign_seed": CAMPAIGN_SEED, "battle_seed": seed_for_map, "scene_checks": scene_checks, "snapshots": rows})
