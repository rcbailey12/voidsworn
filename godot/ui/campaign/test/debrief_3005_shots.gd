extends SceneTree
## Refs #3005. Pictures of the full debrief sheet at Normal, Large and Larger text.
## Run windowed (xvfb is fine): godot --path godot -s res://ui/campaign/test/debrief_3005_shots.gd -- OUT_DIR WxH
## Saves DB1_<W>x<H>_<scale>.png (top) and, when the sheet scrolls, DB1_<W>x<H>_<scale>_end.png.

const Check := preload("res://ui/campaign/test/ui_overflow_3005_check.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Pic := preload("res://tools/picture_provenance.gd")

var out := ""


func _initialize() -> void:
	_run.call_deferred()


func _settle(n := 12) -> void:
	for i in n:
		await process_frame
	await RenderingServer.frame_post_draw


func _shot(name: String) -> void:
	await _settle()
	var ok := Pic.save_png(root.get_texture().get_image(), out.path_join(name + ".png"), Pic.capture_stage(), true) == OK
	print(("shot " if ok else "FAILED shot ") + name)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	out = args[0] if args.size() > 0 else "user://debrief_3005"
	DirAccess.make_dir_recursive_absolute(out)
	var res := Vector2i(1920, 1080)
	if args.size() > 1:
		var wh := args[1].split("x")
		res = Vector2i(int(wh[0]), int(wh[1]))
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_size(res)
	root.size = res
	# The check script owns the fixture; borrow its campaign, ui and setup.
	var fx = Check.new()
	var err: String = fx.c.load_tables()
	if not err.is_empty():
		printerr(err)
		fx.free()
		quit(2)
		return
	fx.c.persist_on = false
	fx.c.fixed_clock = true
	fx.c.teaching_tips = false
	fx.c.arcs_on = false
	fx.ui = UI.new()
	root.add_child(fx.ui)
	fx.ui.bind(fx.c)
	fx.ui.teaching.disabled = true
	fx.ui.use_3d_map = false
	root.content_scale_size = Vector2i.ZERO
	await _settle()
	var scales: Array = [1.0, 1.15, 1.3] if res.x >= 1920 else [1.3]
	for scale in scales:
		UiScale.set_player(scale)
		fx.ui._rescale()
		fx._setup_debrief_run("hegemony", "kassar", false)
		fx.ui.render()
		var tag := "DB1_%dx%d_%s" % [res.x, res.y, str(scale)]
		await _shot(tag)
		var sc: ScrollContainer = fx.ui.debrief.sheet_scroll
		var max_v := 0.0
		if sc != null:
			max_v = sc.get_v_scroll_bar().max_value - sc.size.y
		print("%s scroll range %.0f px" % [tag, max_v])
		if max_v > 2.0:
			sc.scroll_vertical = int(max_v)
			await _shot(tag + "_end")
	UiScale.set_player(1.0)
	fx.free()
	quit(0)
