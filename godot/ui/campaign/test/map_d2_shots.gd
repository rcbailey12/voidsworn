extends SceneTree
# Issue 3809: in-game pictures of the campaign map D2 build for Ryan, beside the D2 concepts.
#   godot --path godot --rendering-driver vulkan --script res://ui/campaign/test/map_d2_shots.gd -- <out dir> <W>x<H>
# Saves map_d2_r2_<W>x<H>_{normal,fleet_hidden,hunter}.png, each tagged "map D2 r2, in game" with the provenance strip as
# a footer (a cloud software render is stamped "cloud direction check").
# Same seeded run as campaign_map_d2_3809_check.gd. Uses its own scratch prefs file, never the player's map prefs.
# PC real-hull capture: tools/pc/jobs/map3809_d2_shots.bat (both sizes, own clone, deletes nothing).
const Campaign = preload("res://campaign/campaign.gd")
const UI = preload("res://ui/campaign/campaign_ui.gd")
const UiScale = preload("res://ui/ui_scale.gd")
const PP = preload("res://tools/picture_provenance.gd")

var c
var ui
var dir := ""
var res := Vector2i(1920, 1080)
var fails: Array = []   # any missing, unsaved or wrong-size picture: the script exits 1 and names it


func _initialize() -> void:
	_run.call_deferred()


func _frames(n := 4) -> void:
	for i in n: await process_frame


func _run() -> void:
	var a := OS.get_cmdline_user_args()
	dir = a[0] if a.size() > 0 else "user://map_d2_shots"
	if a.size() > 1:
		var p := a[1].split("x")
		res = Vector2i(int(p[0]), int(p[1]))
	DirAccess.make_dir_recursive_absolute(dir)
	var win := root.get_window()
	win.mode = Window.MODE_WINDOWED; win.size = res; win.position = Vector2i.ZERO
	root.size = res
	UiScale.set_player(1.0)
	UI.prefs_path = "user://campaign_map_d2_shots.json"   # never the player's own map prefs
	var f = FileAccess.open(UI.prefs_path, FileAccess.WRITE); f.store_string(JSON.stringify({"quality": "high", "fleet_hidden": false})); f.close()
	c = Campaign.new(); c.load_tables(); c.persist_on = false; c.fixed_clock = true; c.teaching_tips = false
	for seed_value in range(1, 40):
		c.rng.rnd_seed(seed_value)
		c.newRun("vex", "voidsworn")
		c.ACT_enterNode(c.availableNodes()[0])
		if c.availableNodes().size() >= 2: break
	c.mapScreen()
	ui = UI.new(); root.add_child(ui); ui.bind(c)
	if ui.teaching != null: ui.teaching.queue_free(); ui.teaching = null   # the first-run tip card is not part of the layout
	await _frames(6)
	var deadline := Time.get_ticks_msec() + 300000
	while ui.map3d.loading and Time.get_ticks_msec() < deadline: await process_frame
	await _frames(90)
	await _shot("normal")
	ui.set_fleet_hidden(true)
	await _frames(20)
	await _shot("fleet_hidden")
	ui.set_fleet_hidden(false)
	c.ensureHunter()["met"] = 0; c.RUN["hunterStrike"] = false
	ui.map3d.sync(); ui._rebuild_rail()
	await _frames(20)
	var chart = ui.map3d; var hunter_id := ""
	for id in chart._nodes:
		if chart._nodes[id]["hunter"] and not chart.cam.is_position_behind(chart._nodes[id]["pos"]): hunter_id = id; break
	if hunter_id == "": fails.append("hunter: no Hunter stop in view on the seeded run")
	else:
		chart.set_process_input(false)
		chart._set_hot(hunter_id)
		chart.overlay.queue_redraw()
		await _frames(20)
		if not chart.hunter_callout_rect.has_area(): fails.append("hunter: the Hunter callout did not draw")
		else: await _shot("hunter")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(UI.prefs_path))
	for msg in fails: print("FAIL ", msg)
	print("MAP_D2_SHOTS %s %dx%d" % ["FAILED" if fails.size() else "PASS", res.x, res.y])
	quit(1 if fails.size() else 0)


var _tag: Label
func _shot(state: String) -> void:
	if _tag == null:
		var layer := CanvasLayer.new(); layer.layer = 120; root.add_child(layer)
		_tag = Label.new(); layer.add_child(_tag)
		_tag.add_theme_font_size_override("font_size", int(18 * res.y / 1080.0))
		_tag.add_theme_color_override("font_color", Color("#f0eade"))
		_tag.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9)); _tag.add_theme_constant_override("outline_size", 6)
	_tag.text = "map D2 r2, in game (%s, %dx%d)" % [state.replace("_", " "), res.x, res.y]
	_tag.position = Vector2(res.x * 0.42, res.y - 40.0 * res.y / 1080.0)
	await _frames(3)
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var name := "map_d2_r2_%dx%d_%s.png" % [res.x, res.y, state]
	var path := dir.path_join(name)
	if FileAccess.file_exists(path): DirAccess.remove_absolute(ProjectSettings.globalize_path(path))   # only fresh pictures count
	if img.get_size() != res:
		fails.append("%s: frame is %s, not %s" % [name, str(img.get_size()), str(res)]); return
	var err: Error = preload("res://tools/picture_provenance.gd").save_png(img, path, PP.capture_stage(), true)
	if err != OK or not FileAccess.file_exists(path):
		fails.append("%s: save failed (%s)" % [name, error_string(err)]); return
	print("shot ", name, " ", img.get_size())
