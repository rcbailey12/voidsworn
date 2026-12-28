extends SceneTree
# Issue 3786 finding 3 (Muse bug hunt Dec 13): the debrief's "earned this run" hover must add up to the headline when a
# settled combat loss is lifted to the 8 Renown floor (campaign.gd endRun). On main 90b549be the hover lists only the
# five base parts (3 here) under a headline of 8; the fix names "+5 Renown for combat participation".
#   godot --headless --path godot --script res://ui/campaign/test/debrief_renown_floor_3786_test.gd [-- --shots DIR]
# Second case (Artoo on PR 3791): base 6 at Threat 2 is paid round(6 x 1.2) = 7, then topped up by 1; the hover shows
# "+1 for Threat 2 (x1.2, rounded)." before the top-up line.
# With --shots (under xvfb) it saves DB3786_hover_<case>.png with the hover open, cloud UI capture, not installed.
const Campaign = preload("res://campaign/campaign.gd")
const UI = preload("res://ui/campaign/campaign_ui.gd")
var failures := 0
var C
var ui
var shots := ""

func check(ok: bool, message: String) -> void:
	if ok: print("ok    ", message)
	else: failures += 1; printerr("FAIL  ", message)

func _initialize() -> void: run.call_deferred()

func frames(n := 4) -> void:
	for i in n: await process_frame

func find_hover(n: Node) -> Control:
	if n is Control and str(n.tooltip_text).begins_with("What this "): return n
	for child in n.get_children():
		var hit := find_hover(child)
		if hit != null: return hit
	return null

func hover_sum(text: String) -> float:
	var total := 0.0
	var re := RegEx.new(); re.compile("(\\d+) (?:from |for sectors)|\\+(\\d+) (?:Renown for combat participation|for Threat)")
	for m in re.search_all(text.split("\nFull receipt")[0]):
		total += float(m.get_string(1) if m.get_string(1) != "" else m.get_string(2))
	return total

func heat_keys(level: float) -> Array:
	var keys: Array = C.HEAT.keys(); keys.sort()
	var out := []
	var left := level
	for k in keys:
		var w := float(C.z0(C.HEAT[k].get("w")))
		if w > 0 and w <= left: out.append(k); left -= w
		if left <= 0: break
	return out if left == 0 else []

func loss_case(kills: int, level: float, top_up: float, tag: String) -> void:
	C.rng.rnd_seed(3786)
	C.META = C.migrateMeta(C.defaultMeta()); C.META["opts"]["playtestAll"] = false; C.META["renown"] = 20
	C.META["stats"]["losses"] = 1   # issue 4905: a fresh profile's first run has its own floor of 15
	C.tel_log.clear(); C.RUN = null; C.SAVED_RUN = null
	C.newRun("vex", "sunward")
	var R = C.RUN
	ui._end_live_run = R; ui._end_last_flagship = C.flagshipOf().duplicate(true)
	R["sector"] = 1
	R["stats"] = {"battles": 0, "elites": 0, "bosses": 0, "kills": kills, "lost": 1}
	R["heat"] = heat_keys(level)
	check(C.heatLevel(R["heat"]) == level, tag + ": fixture Threat %s (keys %s)" % [str(level), str(R["heat"])])
	R["last_battle_report"] = {"result": "loss"}
	R["fleet"] = []
	C.endRun(false)
	ui.render()
	await frames()
	var cy: Dictionary = R["carry"]
	check(float(cy["ren"]) == 8.0 and float(cy.get("participation", 0)) == top_up, tag + ": the settled loss is floored to 8 with %s participation (ren %s, participation %s)" % [str(top_up), str(cy["ren"]), str(cy.get("participation"))])
	var earned := find_hover(ui.debrief)
	check(earned != null, tag + ": the debrief's earned figure has its hover")
	if earned == null: return
	var sum := hover_sum(earned.tooltip_text)
	check(sum == float(cy["ren"]), tag + ": the hover adds up to the headline: %s vs %s\n%s" % [str(sum), str(cy["ren"]), earned.tooltip_text])
	check(earned.tooltip_text.contains("+%s Renown for combat participation." % C.numstr(top_up)), tag + ": the hover uses the Full receipt's participation wording")
	if level > 0: check(earned.tooltip_text.contains("for Threat %s" % C.numstr(level)), tag + ": the hover shows the rounded Threat step")
	if shots != "":
		DisplayServer.window_set_size(Vector2i(1920, 1080)); await frames(8)
		var at: Vector2 = earned.get_global_rect().get_center()
		Input.warp_mouse(at)
		var motion = InputEventMouseMotion.new(); motion.position = at; motion.global_position = at; Input.parse_input_event(motion)
		await create_timer(1.2).timeout; await frames(12); await RenderingServer.frame_post_draw
		check(preload("res://tools/picture_provenance.gd").save_png(root.get_texture().get_image(), shots.path_join("DB3786_hover_%s.png" % tag), preload("res://tools/picture_provenance.gd").capture_stage()) == OK, tag + ": capture hover")
		Input.warp_mouse(Vector2(1800, 1000)); await frames(8)

func run() -> void:
	var args = OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--shots":
		shots = args[1]; DirAccess.make_dir_recursive_absolute(shots); root.gui_embed_subwindows = true
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED); DisplayServer.window_set_size(Vector2i(1920, 1080))
	root.size = Vector2i(1920, 1080); root.content_scale_size = Vector2i.ZERO
	C = Campaign.new()
	var error = C.load_tables()
	if error != "": printerr(error); quit(1); return
	C.persist_on = false; C.fixed_clock = true; C.teaching_tips = false
	ui = UI.new(); root.add_child(ui); ui.bind(C)
	await frames()
	await loss_case(12, 0.0, 5.0, "threat0")   # base 3 (12 kills / 4), no Threat: 3 + 5 = 8
	await loss_case(24, 2.0, 1.0, "threat2")   # base 6, Threat 2: round(6 x 1.2) = 7, + 1 = 8 (Artoo on PR 3791)
	print("Issue 3786 debrief renown floor check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures > 0 else 0)
