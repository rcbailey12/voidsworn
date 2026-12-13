extends SceneTree
# Issue 3786 finding 4 (Muse bug hunt Dec 13): the Shipyard details line "New hulls come with a fresh <rank>." must be
# true for every hull on sale. A bought hull's captain is the hull's own faction (campaign.gd incoming_ship), so a
# Crusade yard selling a captured Eclipse hull must not promise a lieutenant. On main 90b549be it always names the run
# faction's rank 0. Now: one faction on sale names its rank 0, mixed factions get a wording without a title.
#   godot --headless --path godot --script res://ui/campaign/test/shipyard_rank_line_3786_test.gd [-- --shots DIR]
# With --shots (under xvfb) it saves SY3786_details.png with the details open, cloud UI capture, not installed.
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const UiScale := preload("res://ui/ui_scale.gd")

var C := Campaign.new()
var ui: CampaignUI
var fails := 0

func check(ok: bool, message: String) -> void:
	if ok: print("ok    ", message)
	else: fails += 1; printerr("FAIL  ", message)

func _initialize() -> void: _run.call_deferred()

func _frames(n := 4) -> void:
	for i in n: await process_frame

func _yard() -> Yard:
	for child in ui.page_box.get_children():
		if child is Yard and not child.is_queued_for_deletion(): return child
	return null

func _line() -> Label:
	var yard := _yard()
	if yard == null: return null
	for l in yard.find_children("*", "Label", true, false):
		if str(l.text).contains("come with a fresh"): return l
	return null

func _open(stock: Dictionary) -> String:
	C.shipyardScreen({"id": "SY-3786", "type": "shipyard", "stock": stock})
	ui.render()
	await _frames()
	var l := _line()
	return "" if l == null else str(l.text)

func _run() -> void:
	var err := C.load_tables()
	if not err.is_empty(): printerr(err); quit(1); return
	C.fixed_clock = true
	C.seed_rng(3786)
	C.newRun("vex", "voidsworn")
	C.RUN["credits"] = 900
	C.modal_d = null
	ui = CampaignUI.new()
	root.add_child(ui)
	ui.C = C
	ui.use_3d_map = false
	ui.set_process(false)
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	ui._rescale()
	var own: String = str(C.CAPTAINS["voidsworn"]["ranks"][0]).to_lower()
	var shade: String = str(C.CAPTAINS["deathless"]["ranks"][0]).to_lower()
	check(C.factionOfTpl("d_scythe") == "deathless" and own != shade, "fixture: d_scythe is an Eclipse hull with its own rank 0 (%s vs %s)" % [shade, own])
	var t := await _open({"hulls": [], "mods": [], "sold": [], "cap": ["d_scythe"]})
	check(t.contains("come with a fresh %s." % shade), "a yard selling only a captured Eclipse hull names the Eclipse rank 0: " + t)
	t = await _open({"hulls": ["warden"], "mods": [], "sold": [], "cap": ["d_scythe"]})
	check(not t.contains("fresh %s." % own) and not t.contains("fresh %s." % shade) and t.contains("captain at their own faction's first rank"),
		"a yard selling Crusade and captured Eclipse hulls names no single rank: " + t)
	t = await _open({"hulls": ["warden"], "mods": [], "sold": [], "cap": []})
	check(t.contains("come with a fresh %s." % own), "an all-Crusade yard still names the Crusade rank 0: " + t)
	var args := OS.get_cmdline_user_args()
	var at := args.find("--shots")
	if at >= 0 and at + 1 < args.size():
		var dir: String = args[at + 1]
		DirAccess.make_dir_recursive_absolute(dir)
		DisplayServer.window_set_size(Vector2i(1920, 1080))
		await _open({"hulls": ["warden"], "mods": [], "sold": [], "cap": ["d_scythe"]})
		var yard := _yard()
		for b in yard.find_children("*", "Button", true, false):
			if b.has_meta("disclosure") and str(b.get_meta("disclosure")) == "Shipyard details": b.button_pressed = true; b.toggled.emit(true); b.pressed.emit()
		await _frames(12)
		var l := _line()
		if l != null:
			var sc := l.get_parent()
			while sc != null and not (sc is ScrollContainer): sc = sc.get_parent()
			if sc is ScrollContainer: sc.ensure_control_visible(l)
		await _frames(12); await RenderingServer.frame_post_draw
		check(preload("res://tools/picture_provenance.gd").save_png(root.get_texture().get_image(), dir.path_join("SY3786_details.png"), preload("res://tools/picture_provenance.gd").capture_stage()) == OK, "capture details")
	print("Issue 3786 shipyard rank line check: ", "PASS" if fails == 0 else "FAIL (%d)" % fails)
	quit(1 if fails > 0 else 0)
