extends "res://bench/battle_post_fx_bench.gd"
# Issue 1766 (Sky V2, PR 2210): the look pick pictures. The same seeded battle on a clear map (frontier sky, planet map)
# and a nebula map (nebula sky, storm map), each at the battle camera (170) and the closest camera (26), at the game's
# tilt, after the same fixed effect steps. One 1280x720 still per view with the provenance footer (commit and stage):
#   DIR/sky1766_<case>_c<cam>.png
# --pair --old DIR --new DIR --out DIR (headless): one sheet per view, main on the left and the PR on the right, each
# half 640x360 with its own provenance footer kept: DIR/sky1766_pair_<case>_c<cam>.png (1280 wide, under 720 tall).
# Run the same script on main and on the PR head (the PC bat copies it into both checkouts) and pair the stills.
#   godot --path godot --rendering-method forward_plus --windowed --resolution 1920x1080 --fixed-fps 60
#         res://bench/sky_1766_shots.tscn -- --out DIR
const CASES := {"clear": {"region": "frontier", "map": "planet"}, "nebula": {"region": "nebula", "map": "storm"}}
const CAMS := [170.0, 26.0]
const SIZE := Vector2i(1280, 720)


func _run() -> void:
	if args.has("pair"):
		await _finish_bench(_pair_dirs(str(args["old"]), str(args["new"])))
		return
	if RenderingServer.get_current_rendering_method() != "forward_plus" or DisplayServer.get_name() == "headless":
		if not args.has("cloud"):
			_fail("the sky pictures require Forward+ with a display")
			await _finish_bench(false)
			return
	build_wait_usec = 240_000_000
	var ok := true
	for name in CASES:
		ok = await _case(name) and ok
	print("[sky1766] ", "DONE" if ok else "FAILED")
	await _finish_bench(ok)


func _case(name: String) -> bool:
	_region = str(CASES[name]["region"])
	_station = false
	_flags([])
	args["map"] = str(CASES[name]["map"])
	args["camera"] = "turn"
	rng.seed = SEED
	if not await _build("sky1766", SEED):
		if b != null:
			await _drop_battle()
		return _fail("the " + name + " battle did not build")
	b.reduce_motion = false
	b.reduce_flashing = false
	b.skip = false
	b.speed = 1.0
	b.cine = "key"
	b.gfx.manual = true
	b.gfx.rng.seed = SEED
	var focus_id := _id_of("ascendant")
	var focus: Vector3 = b._pos(focus_id) if not focus_id.is_empty() else Vector3.ZERO
	for cam in CAMS:
		_frame(focus, cam, 0.98)
		for frame in 45:
			await _advance(frame, false)
		var still := await _grab()
		if still == null or still.is_empty():
			return _fail("empty still " + name)
		still.convert(Image.FORMAT_RGBA8)
		still.resize(SIZE.x, SIZE.y, Image.INTERPOLATE_LANCZOS)
		var path := out.path_join("sky1766_%s_c%d.png" % [name, int(cam)])
		if preload("res://tools/picture_provenance.gd").save_png(still, path, Stamp.capture_stage(), true) != OK:
			return _fail("could not save " + path)
		print("[sky1766] saved ", path)
	await _drop_battle()
	return true


func _pair_dirs(old_dir: String, new_dir: String) -> bool:
	var ok := true
	for name in CASES:
		for cam in CAMS:
			var leaf := "sky1766_%s_c%d.png" % [name, int(cam)]
			var halves: Array[Image] = []
			for dir in [old_dir, new_dir]:
				var img := Image.load_from_file(str(dir).path_join(leaf))
				if img == null or img.is_empty():
					ok = _fail("missing still " + str(dir).path_join(leaf))
					break
				img.convert(Image.FORMAT_RGBA8)
				var h := int(round(float(img.get_height()) * 640.0 / float(img.get_width())))
				img.resize(640, h, Image.INTERPOLATE_LANCZOS)
				halves.append(img)
			if halves.size() != 2:
				continue
			var tall := maxi(halves[0].get_height(), halves[1].get_height())
			# Board, Nov 29: the pair's own provenance box goes in a caption strip under both halves (a 20 px band
			# keeps it apart from the left half's label), never over a picture.
			var sheet := Image.create_empty(1280, tall + 20, false, Image.FORMAT_RGBA8)
			sheet.fill(Color("#0c0e14"))
			for i in 2:
				sheet.blit_rect(halves[i], Rect2i(Vector2i.ZERO, halves[i].get_size()), Vector2i(i * 640, 0))
			var path := out.path_join("sky1766_pair_%s_c%d.png" % [name, int(cam)])
			if preload("res://tools/picture_provenance.gd").save_png(sheet, path, Stamp.capture_stage(), true) != OK:
				ok = _fail("could not save " + path)
			else:
				print("[sky1766] pair ", path)
	return ok
