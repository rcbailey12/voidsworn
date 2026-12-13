extends SceneTree
# Issue 3809: in-game pictures of the campaign map D2 build for Ryan, beside the D2 concepts.
#   godot --path godot --rendering-driver vulkan --script res://ui/campaign/test/map_d2_shots.gd -- <out dir> <W>x<H>
# Saves map_d2_r1_<W>x<H>_{normal,fleet_hidden,nemesis}.png, each with a "map D2 r1, in game" tag and provenance.
# Same seeded run as campaign_map_d2_3809_check.gd. The map prefs file is put back as it was.
const Campaign = preload("res://campaign/campaign.gd")
const UI = preload("res://ui/campaign/campaign_ui.gd")
const UiScale = preload("res://ui/ui_scale.gd")
const PP = preload("res://tools/picture_provenance.gd")

var c
var ui
var dir := ""
var res := Vector2i(1920, 1080)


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
	var had := FileAccess.file_exists(UI.MAP_PREFS)
	var before := FileAccess.get_file_as_string(UI.MAP_PREFS) if had else ""
	var f = FileAccess.open(UI.MAP_PREFS, FileAccess.WRITE); f.store_string(JSON.stringify({"quality": "high", "fleet_hidden": false})); f.close()
	c = Campaign.new(); c.load_tables(); c.persist_on = false; c.fixed_clock = true; c.teaching_tips = false
	for seed_value in range(1, 40):
		c.rng.rnd_seed(seed_value)
		c.newRun("vex", "voidsworn")
		c.ACT_enterNode(c.availableNodes()[0])
		if c.availableNodes().size() >= 2: break
	c.mapScreen()
	ui = UI.new(); root.add_child(ui); ui.bind(c)
	await _frames(6)
	var deadline := Time.get_ticks_msec() + 300000
	while ui.map3d.loading and Time.get_ticks_msec() < deadline: await process_frame
	await _frames(90)
	await _shot("normal")
	ui.set_fleet_hidden(true)
	await _frames(20)
	await _shot("fleet_hidden")
	ui.set_fleet_hidden(false)
	c.ensureNemesis()["met"] = 0; c.RUN["nemStrike"] = false
	ui.map3d.sync(); ui._rebuild_rail()
	await _frames(20)
	var chart = ui.map3d; var nem_id := ""
	for id in chart._nodes:
		if chart._nodes[id]["nem"] and not chart.cam.is_position_behind(chart._nodes[id]["pos"]): nem_id = id; break
	if nem_id != "":
		chart.set_process_input(false)
		chart._set_hot(nem_id)
		await _frames(20)
		await _shot("nemesis")
	else: print("no Hunter stop in view")
	if had:
		var g = FileAccess.open(UI.MAP_PREFS, FileAccess.WRITE); g.store_string(before); g.close()
	else: DirAccess.remove_absolute(ProjectSettings.globalize_path(UI.MAP_PREFS))
	quit(0)


func _shot(state: String) -> void:
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	var name := "map_d2_r1_%dx%d_%s.png" % [res.x, res.y, state]
	PP.save_png(img, dir.path_join(name), "map D2 r1, in game")
	print("shot ", name, " ", img.get_size())
