extends SceneTree
# Issue 2302 (Board, Nov 30 2026): the RTX 5080 pair for BC7 world texture compression (PR 2452, merged at 140eaec5).
# One run is one arm: --bc7 off|on, on one world cache folder (VS_WORLD_CACHE, set by the bat), cold (empty folder) or
# warm (the same folder again). The fixture is the 1780 bench's scene gate battle at native 4K with the Max preset and
# Default AA. It records VRAM (Godot's video, texture and buffer monitors, the RenderingDevice's own texture total, and the
# world bake images with their formats), frame and GPU times, bake ready time, and native 4K stills at camera 170 and 26.
# --compare <off folder> <bc7 folder> --out <folder> (headless) writes the side by side sheets and the pixel differences.
# Probe only: it changes no game file. Run from the bat contrib/opus/pc/overnight_1130/OPUS2302_BC7PAIR.bat.
const P1780 := preload("res://bench/performance_1780.gd")
const GATE := preload("res://bench/scene_gate.gd")
const BAKES := preload("res://world/world_bake.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const PICTURES := preload("res://tools/picture_provenance.gd")
const SIZE_4K := Vector2i(3840, 2160)
const WARM_FRAMES := 240
const MEASURE_FRAMES := 600
# name, camera radius, target offset from the board's home point (planet map: the rocky R01 surface is the board)
const SHOTS := [["c170", 170.0, Vector3.ZERO], ["c26", 26.0, Vector3.ZERO], ["c26b", 26.0, Vector3(34.0, 0.0, -22.0)]]

var view: SubViewport
var fixture
var peaks := {"video": 0, "texture": 0, "buffer": 0, "rd_textures": 0, "rd_total": 0}


func _initialize() -> void:
	_run.call_deferred()


func _argument(name: String, fallback: String) -> String:
	var opt := OS.get_cmdline_user_args()
	var i := opt.find(name)
	return opt[i + 1] if i >= 0 and i + 1 < opt.size() else fallback


func _memory() -> Dictionary:
	var row := {"video": int(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED)),
		"texture": int(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED)),
		"buffer": int(Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED)), "rd_textures": 0, "rd_total": 0}
	var rd := RenderingServer.get_rendering_device()
	if rd != null:
		row["rd_textures"] = int(rd.get_memory_usage(RenderingDevice.MEMORY_TEXTURES))
		row["rd_total"] = int(rd.get_memory_usage(RenderingDevice.MEMORY_TOTAL))
	return row


func _sample() -> void:
	var row := _memory()
	for k in peaks:
		peaks[k] = maxi(int(peaks[k]), int(row[k]))


func _run() -> void:
	var out := _argument("--out", "")
	if out.is_empty():
		_fail("Pass --out with a run folder.")
		return
	DirAccess.make_dir_recursive_absolute(out)
	var opt := OS.get_cmdline_user_args()
	var ci := opt.find("--compare")
	if ci >= 0:
		if ci + 2 >= opt.size():
			_fail("--compare needs the off folder and the bc7 folder.")
			return
		if _compare(opt[ci + 1], opt[ci + 2], out):
			quit(0)
		return
	var encoder := BAKES._has_bc7_encoder()
	var available := BAKES.bc7_available()
	var info := {"encoder": encoder, "bc7_available": available, "editor_runtime": OS.has_feature("editor"),
		"main_pack": OS.get_cmdline_args().has("--main-pack"), "engine": Engine.get_version_info()}
	print("[bc7pair] encoder ", encoder, " bc7_available ", available, " editor runtime ", info.editor_runtime)
	if opt.has("--probe"):
		_write(out.path_join("probe.json"), info)
		# Headless has no RenderingDevice, so only the encoder decides here; the GPU half is checked by every on run.
		quit(0 if encoder else 3)
		return
	if DisplayServer.get_name() == "headless" or RenderingServer.get_current_rendering_method() != "forward_plus" \
			or not RenderingServer.get_video_adapter_name().contains("5080"):
		_fail("Use the RTX 5080 in Forward+ through the solo PC launcher.")
		return
	var arm := _argument("--bc7", "off")
	var cache := _argument("--cache", "cold")
	var map := _argument("--map", "planet")
	if arm not in ["off", "on"] or cache not in ["cold", "warm"] or map not in ["planet", "storm"]:
		_fail("Unknown --bc7, --cache or --map value.")
		return
	if not OS.has_environment("VS_WORLD_CACHE"):
		_fail("Set VS_WORLD_CACHE to this arm's own cache folder.")
		return
	var folder := OS.get_environment("VS_WORLD_CACHE")
	var files_before := _cache_files(folder)
	if cache == "cold" and not files_before.is_empty():
		_fail("A cold run needs an empty cache folder: " + folder)
		return
	if cache == "warm" and files_before.is_empty():
		_fail("A warm run needs the cold run's cache folder: " + folder)
		return
	if arm == "on" and not available:
		info["arm"] = arm
		_write(out.path_join("result.json"), info)
		_fail("BC7 is not available in this runtime (encoder %s); the on arm would upload uncompressed." % encoder)
		return
	BAKES.bc7_enabled = arm == "on"

	OS.low_processor_usage_mode = false
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	AudioServer.set_bus_mute(0, true)
	GATE.BL.set_look("cine", false)
	view = SubViewport.new()
	view.size = SIZE_4K
	view.own_world_3d = true
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(view)
	var rid := view.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(rid, true)
	var mem_empty := _memory()
	fixture = P1780.Fixture.new()
	fixture.aa = "default"
	fixture.args["map"] = map
	fixture.build_wait_usec = 180_000_000
	view.add_child(fixture)
	process_frame.connect(_sample)
	fixture.rng.seed = 2070
	var start := Time.get_ticks_msec()
	if not await fixture._build("base", 4210 if map == "planet" else 4207) or GATE.PG.stop_if_any():
		return
	var b = fixture.b
	if Vector2i(view.get_visible_rect().size) != SIZE_4K:
		_fail("The viewport is not native 4K.")
		return
	var deadline := Time.get_ticks_msec() + 180_000
	while b.world.pending_bakes > 0 and Time.get_ticks_msec() < deadline:
		await process_frame
	if b.world.pending_bakes > 0:
		_fail("World bakes timed out.")
		return
	var ready_ms := Time.get_ticks_msec() - start
	var home: Vector3 = b.cam.t
	var angle: float = b.cam.a
	var planet_code := ""
	if is_instance_valid(b.board.planet_node):
		planet_code = str(b.board.planet_node.get_meta("planet_code", ""))

	# Stills first, before any volley, so both arms show the same frame. Readback stays outside the timing.
	process_frame.disconnect(_sample)
	var shots := {}
	for s in SHOTS:
		b.cam.a = angle
		b.cam.r = float(s[1])
		b.cam.t = home + (s[2] as Vector3)
		b.cam.snap()
		for i in 45:
			await process_frame
		await RenderingServer.frame_post_draw
		var img := view.get_texture().get_image()
		var name := "BC7PAIR_%s_%s_%s.png" % [map, s[0], arm]
		if PICTURES.save_png(img, out.path_join(name), PICTURES.capture_stage()) != OK:
			_fail("Cannot save " + name)
			return
		shots[s[0]] = name
	b.cam.r = 170.0
	b.cam.t = home
	b.cam.a = angle
	b.cam.snap()
	process_frame.connect(_sample)

	for i in WARM_FRAMES:
		await process_frame
		await RenderingServer.frame_post_draw
	var mem_steady := _memory()
	var frames := PackedFloat64Array()
	var gpu := PackedFloat64Array()
	var last := Time.get_ticks_usec()
	for i in MEASURE_FRAMES:
		await process_frame
		b.cam.a = angle + 0.12 * sin(float(i) / 52.0)
		b.cam.snap()
		if i % 23 == 0:
			fixture._volley()
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		frames.append((now - last) / 1000.0)
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(rid))
		last = now
	process_frame.disconnect(_sample)

	var bakes := _world_bakes()
	var files_after := _cache_files(folder)
	var result := info.duplicate()
	result.merge({"arm": arm, "cache": cache, "map": map, "planet_code": planet_code,
		"gpu": RenderingServer.get_video_adapter_name(), "driver": OS.get_video_adapter_driver_info(),
		"resolution": [SIZE_4K.x, SIZE_4K.y], "quality": str(b.args.get("quality", "")), "aa": "default",
		"bc7_enabled": BAKES.bc7_enabled, "battle_load_ms": fixture.build_ms, "bakes_ready_ms": ready_ms,
		"vram_empty_viewport": mem_empty, "vram_steady": mem_steady, "vram_peak": peaks,
		"frame_ms": _summary(frames), "gpu_ms": _summary(gpu),
		"world_bakes": bakes, "cache_folder": folder, "cache_files_before": files_before.size(),
		"cache_files_after": files_after.size(), "cache_bc7_files_after": files_after.filter(func(f): return str(f).ends_with(BAKES.BC7_SUFFIX)).size(),
		"cache_bytes_after": _cache_bytes(folder, files_after), "shots": shots,
		"ship_manifest_sha256": FileAccess.get_sha256(GATE.SV.manifest_path),
		"late_shader_names": GATE.HULL.late_shader_names()})
	if not _write(out.path_join("result.json"), result):
		return
	print("[bc7pair] %s %s %s: steady video %.1f MB, texture %.1f MB, world bakes %.1f MB (%d BPTC of %d), ready %d ms, gpu median %.2f ms" % [
		map, arm, cache, mem_steady.video / 1048576.0, mem_steady.texture / 1048576.0, bakes.bytes / 1048576.0,
		bakes.bptc_images, bakes.images.size(), ready_ms, result.gpu_ms.median])
	if arm == "on" and bakes.bptc_images == 0:
		_fail("The on arm baked no BPTC colour map. See result.json.")
		return
	if arm == "off" and bakes.bptc_images > 0:
		_fail("The off arm holds BPTC maps. See result.json.")
		return
	view.free()
	STATIC_CACHES.clear_all()
	print("[bc7pair] DONE ", out)
	quit(0)


func _summary(samples: PackedFloat64Array) -> Dictionary:
	samples.sort()
	return {"median": samples[samples.size() / 2], "p99": samples[int(samples.size() * 0.99)], "max": samples[-1]}


func _world_bakes() -> Dictionary:
	var rows := []
	var bytes := 0
	var bptc := 0
	for key in BAKES._cache:
		for image: Image in BAKES._entry_images(BAKES._cache[key]):
			var count := image.get_data().size()
			bytes += count
			if image.get_format() == Image.FORMAT_BPTC_RGBA:
				bptc += 1
			rows.append({"key": key, "width": image.get_width(), "height": image.get_height(),
				"format": image.get_format(), "mipmaps": image.has_mipmaps(), "bytes": count})
	return {"bytes": bytes, "bptc_images": bptc, "images": rows}


func _cache_files(folder: String) -> Array:
	var d := DirAccess.open(folder)
	if d == null:
		return []
	return Array(d.get_files())


func _cache_bytes(folder: String, files: Array) -> int:
	var total := 0
	for f in files:
		var h := FileAccess.open(folder.path_join(str(f)), FileAccess.READ)
		if h != null:
			total += h.get_length()
	return total


# Side by side sheets (1280 by 710 with the provenance strip): Off on the left, BC7 on the right, the
# whole frame scaled down on top and a native-pixel crop of the frame's middle below. diff.json has, per still, the mean
# and largest channel difference and the PSNR over the whole native frame.
func _compare(off_dir: String, on_dir: String, out: String) -> bool:
	var rows := {}
	var names := []
	for f in DirAccess.get_files_at(off_dir):
		if f.begins_with("BC7PAIR_") and f.ends_with("_off.png"):
			names.append(f.trim_suffix("_off.png"))
	names.sort()
	if names.is_empty():
		_fail("No BC7PAIR_*_off.png stills in " + off_dir)
		return false
	for n in names:
		var a := Image.load_from_file(off_dir.path_join(n + "_off.png"))
		var c := Image.load_from_file(on_dir.path_join(n + "_on.png"))
		if a == null or c == null or a.get_size() != c.get_size():
			_fail("Missing or mismatched pair for " + n)
			return false
		a.convert(Image.FORMAT_RGB8)
		c.convert(Image.FORMAT_RGB8)
		# Leave the provenance strip (bottom rows) out of the numbers.
		var h := a.get_height() - 80
		var da := a.get_region(Rect2i(0, 0, a.get_width(), h)).get_data()
		var dc := c.get_region(Rect2i(0, 0, c.get_width(), h)).get_data()
		var sum := 0.0
		var sq := 0.0
		var top := 0
		var over8 := 0
		for i in da.size():
			var d := absi(int(da[i]) - int(dc[i]))
			sum += d
			sq += d * d
			top = maxi(top, d)
			if d > 8:
				over8 += 1
		var mse := sq / float(da.size())
		rows[n] = {"mean_abs": sum / float(da.size()), "max_abs": top, "share_over_8": float(over8) / float(da.size()),
			"psnr_db": 99.0 if mse == 0.0 else 10.0 * log(255.0 * 255.0 / mse) / log(10.0)}
		var sheet := Image.create_empty(1280, 356 + 6 + 250, false, Image.FORMAT_RGB8)
		sheet.fill(Color("#10151e"))
		var col := 0
		for img: Image in [a, c]:
			var crop := img.get_region(Rect2i((img.get_width() - 634) / 2, (h - 250) / 2, 634, 250))
			var small := img.get_region(Rect2i(0, 0, img.get_width(), h))
			small.resize(634, 356, Image.INTERPOLATE_LANCZOS)
			var left := col * 646
			sheet.blit_rect(small, Rect2i(Vector2i.ZERO, small.get_size()), Vector2i(left, 0))
			sheet.blit_rect(crop, Rect2i(Vector2i.ZERO, crop.get_size()), Vector2i(left, 362))
			col += 1
		if PICTURES.save_png(sheet, out.path_join(n + "__off_vs_bc7.png"), PICTURES.capture_stage(), true) != OK:
			_fail("Cannot save the sheet for " + n)
			return false
		print("[bc7pair] %s: mean %.3f max %d psnr %.1f dB" % [n, rows[n].mean_abs, rows[n].max_abs, rows[n].psnr_db])
	if not _write(out.path_join("diff.json"), rows):
		return false
	print("[bc7pair] COMPARE DONE ", out)
	return true


func _write(path: String, data: Variant) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		_fail("Cannot write " + path)
		return false
	f.store_string(JSON.stringify(data, "\t") + "\n")
	f.close()
	return true


func _fail(message: String) -> void:
	printerr("[bc7pair] FAILED: ", message)
	quit(1)
