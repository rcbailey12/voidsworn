extends SceneTree
# Issue 3102 (Neon on pc-out-3055r1): the PC look for the four baseline battle glitches. Windowed, on the PC's built
# hulls (tools/pc/jobs/OPUS3102_LOOK2.bat runs every mode). Pass after the user args separator:
#   --mode3102 shots --out3102 <folder> --seed 1001
#       the Quick battle Neon saw (seed 1001); camera 170 at home, then camera 26 on a Hullbreaker C13s_23 (or the
#       first enemy off the plane) with its full plate up. Writes c170.png, c26.png and shots.json: the ship, whether its
#       drop-line draws at each camera, and how much of its plate covers its own hull box at camera 26.
#   --mode3102 quit --out3102 <folder>
#       New run (campaign seed 31), the player-path choices to the first battle, then a direct quit from that battle.
#       quit.json counts the "material is null" errors the quit logged (Neon saw 200 on main).
#   --mode3102 texture --out3102 <folder>
#       Reads the installed C13s_23 colour and glow maps and reports the share of pale lavender texels and the glow
#       map's lit texels, with a mask picture, so the lavender patches are traced to the paint or to the battle light.
const MAIN := preload("res://main/main.tscn")
const PlayerPath := preload("res://main/player_path.gd")
const SHIP := "C13s_23"

class MaterialErrors extends Logger:
	var count := 0
	var methods := {}

	func _log_error(method: String, _file: String, _line: int, code: String, rationale: String,
			_editor_notify: bool, _error_type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if method.begins_with("material_") or (code + rationale).contains("\"material\" is null"):
			count += 1
			methods[method] = int(methods.get(method, 0)) + 1

var out := ""
var mode := ""
var errors := MaterialErrors.new()
var _quit_report := false


func _init() -> void:
	var cli := OS.get_cmdline_user_args()
	var i := cli.find("--mode3102")
	mode = cli[i + 1] if i >= 0 and i + 1 < cli.size() else ""
	i = cli.find("--out3102")
	out = cli[i + 1] if i >= 0 and i + 1 < cli.size() else ""
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _run() -> void:
	if out == "" or mode not in ["shots", "quit", "texture"]:
		_fail("pass -- --mode3102 shots|quit|texture --out3102 <folder>")
		return
	DirAccess.make_dir_recursive_absolute(out)
	if mode == "texture":
		_texture()
		return
	if DisplayServer.get_name() == "headless":
		_fail("shots and quit need a window and the PC's built hulls")
		return
	var main := MAIN.instantiate()
	root.add_child(main)
	current_scene = main
	if mode == "shots":
		await _shots(main)
	else:
		await _quit(main)


func _fail(message: String) -> void:
	printerr("[3102] FAIL ", message)
	quit(1)


func _write(name: String, data: Dictionary) -> void:
	var f := FileAccess.open(out.path_join(name), FileAccess.WRITE)
	f.store_string(JSON.stringify(data, "  "))
	f.close()
	print("[3102] wrote %s: %s" % [name, JSON.stringify(data)])


func _battle_ready(main: Node, limit_ms: int) -> Node:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < limit_ms:
		var b = main.battle
		if b != null and is_instance_valid(b) and b.get("warming") == false and b.get("api") != null and not (b.views as Dictionary).is_empty():
			for _f in 90:
				await process_frame
			return b if is_instance_valid(b) else null
		await process_frame
	return null


func _shots(main: Node) -> void:
	var b := await _battle_ready(main, 900000)
	if b == null:
		_fail("the seeded battle did not finish loading")
		return
	var pick := ""
	for id in b.views:
		var sv = b.views[id]
		if sv.dead or sv.marker_friend != 0:
			continue
		if sv.code == SHIP:
			pick = str(id)
			break
		if pick == "" and absf(sv.band_y) >= sv.DROP_MIN:
			pick = str(id)
	if pick == "":
		_fail("no enemy ship to frame")
		return
	var sv = b.views[pick]
	b.target = pick   # a full plate, as Neon's frame showed it
	var cam = b.cam
	var report := {"ship": pick, "code": sv.code, "band_y": sv.band_y}
	for pose in [["c170", cam.home_r, cam.home], ["c26", 26.0, sv.global_position]]:
		cam.focus(pose[2], pose[1])
		cam.snap()
		for _f in 20:
			await process_frame
		await RenderingServer.frame_post_draw
		var img: Image = root.get_texture().get_image()
		var file := out.path_join("%s.png" % pose[0])
		var err: Error = load("res://tools/picture_provenance.gd").save_png(img, file, load("res://tools/picture_provenance.gd").capture_stage())
		var vs: Vector2 = root.get_visible_rect().size
		var row := {"file": file, "saved": error_string(err), "drop_visible": sv.drop != null and sv.drop.visible}
		var plate = b.hud.plates_root.plates.get(pick)
		var hull: Rect2 = b._ship_hull_box(sv, vs)
		if plate != null and plate.visible and hull.has_area():
			var r: Rect2 = plate.get_rect()
			row["plate"] = [r.position.x, r.position.y, r.size.x, r.size.y]
			row["hull_box"] = [hull.position.x, hull.position.y, hull.size.x, hull.size.y]
			row["plate_on_hull_share"] = r.intersection(hull).get_area() / maxf(1.0, r.get_area())
		report[pose[0]] = row
		if err != OK:
			printerr("[3102] FAIL %s.png did not save: %s" % [pose[0], error_string(err)])   # Artoo on PR 3105
	_write("shots.json", report)
	main.quit_clean(0)


func _quit(main: Node) -> void:
	var t0 := Time.get_ticks_msec()
	while main.title == null and Time.get_ticks_msec() - t0 < 120000:
		await process_frame
	for _f in 60:
		await process_frame
	main.new_run({"player_path_seed": 31})
	t0 = Time.get_ticks_msec()
	while not is_instance_valid(main.campaign) and Time.get_ticks_msec() - t0 < 120000:
		await process_frame
	var pp = PlayerPath.new()
	pp.main = main
	pp.headless = false
	pp.route = {"sector_enemy": "", "stops": ["0-0"]}
	pp.report_file = FileAccess.open(out.path_join("campaign_steps.jsonl"), FileAccess.WRITE)
	root.add_child(pp)
	var steps := 0
	while steps < 70:
		steps += 1
		var host = main.campaign
		if not is_instance_valid(host):
			_fail("the campaign returned to the title")
			return
		if host.in_battle:
			break
		var run = host.C.RUN
		if run is Dictionary and run.get("map") is Dictionary:
			pp.route["sector_enemy"] = str(run["map"].get("fac", ""))
		if not await pp._campaign_step(host):
			_fail("a campaign step failed (campaign_steps.jsonl)")
			return
		for _f in 20:
			await process_frame
	if await _battle_ready(main, 900000) == null:
		_fail("the campaign battle did not finish loading")
		return
	OS.add_logger(errors)
	_quit_report = true
	main.quit_clean(0)


# The quit's report is written as the engine leaves (main.quit_clean ends in get_tree().quit after its two frames).
func _finalize() -> void:
	if _quit_report:
		OS.remove_logger(errors)
		_write("quit.json", {"material_errors": errors.count, "by_call": errors.methods})
		if errors.count > 0:   # Artoo on PR 3105: the wrapper fails the job on this line
			printerr("[3102] FAIL the campaign quit logged %d material errors" % errors.count)


func _texture() -> void:
	var base := "res://assets/ships/%s/" % SHIP
	var report := {"ship": SHIP}
	for part in ["base", "parts_base"]:
		var img := _image(base + "%s_%s.jpg" % [SHIP, part])
		if img == null:   # issue 4404: an "atlas": 2 ship may keep its paint as png
			img = _image(base + "%s_%s.png" % [SHIP, part])
		if img == null:
			report[part] = "missing"
			continue
		var w := img.get_width()
		var h := img.get_height()
		var mask := Image.create(w / 4, h / 4, false, Image.FORMAT_RGB8)
		var lav := 0
		var n := 0
		for y in range(0, h, 4):
			for x in range(0, w, 4):
				var c := img.get_pixel(x, y)
				n += 1
				# pale lavender: lighter than mid grey, blue and red both above green (Neon's patches read about 179,156,182)
				var hit := c.v > 0.45 and c.b - c.g > 0.04 and c.r - c.g > 0.02
				if hit:
					lav += 1
				mask.set_pixel(x / 4, y / 4, Color(1, 0, 1) if hit else c * 0.5)
		load("res://tools/picture_provenance.gd").save_png(mask, out.path_join("%s_lavender_mask.png" % part), "installed in game")
		report[part] = {"size": [w, h], "lavender_share": float(lav) / maxf(1.0, n)}
	var glow := _image(base + "%s_glow_emission.jpg" % SHIP)
	if glow != null:
		var lit := 0
		var n := 0
		for y in range(0, glow.get_height(), 4):
			for x in range(0, glow.get_width(), 4):
				n += 1
				if glow.get_pixel(x, y).v > 0.25:
					lit += 1
		report["glow_lit_share"] = float(lit) / maxf(1.0, n)
		load("res://tools/picture_provenance.gd").save_png(glow, out.path_join("glow_emission.png"), "installed in game")
	_write("texture.json", report)
	quit(0)


func _image(path: String) -> Image:
	var abs_path := ProjectSettings.globalize_path(path)
	if not FileAccess.file_exists(abs_path):
		return null
	var img := Image.load_from_file(abs_path)
	if img != null:
		img.convert(Image.FORMAT_RGB8)
	return img
