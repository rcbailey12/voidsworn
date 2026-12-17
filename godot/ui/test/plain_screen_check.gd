extends SceneTree
## Refs #2732. Headless checks use the same real screen fixtures as the picture pass.
## Add -- --shots <dir> to a rendered run through tools/pc/tmo.bat for the 1080 proofs.
const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Story := preload("res://story/story.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const Scale := preload("res://ui/ui_scale.gd")
const Focus := preload("res://ui/theme/modal_focus.gd")
const Provenance := preload("res://tools/picture_provenance.gd")
const ALLOW_DIAGNOSTIC := "FAIL Shipyard list / stock name:"

var c := Campaign.new()
var ui: CanvasLayer
var story: Node
var failed := 0
var shots := ""
var longest := {}
var overflow := {}
var injected := ""


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, why: String) -> void:
	if ok: return
	failed += 1
	printerr("B3 FAIL: " + why)


func settle(n := 5) -> void:
	for i in n: await process_frame


func key(code: Key) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = pressed
		root.push_input(e)
		await process_frame


func find_button(host: Node, title: String) -> Button:
	for n in host.find_children("*", "Button", true, false):
		if n.is_visible_in_tree() and (n.text == title or _meta(n, "disclosure", "") == title or _meta(n, "link_text", "") == title):   # link_text: a kit key hint (issue 3894)
			return n
	return null


func click(host: Node, title: String) -> void:
	if not is_instance_valid(host):
		check(false, "%s has no open host" % title)
		return
	var button := find_button(host, title)
	check(button != null, "%s is reachable" % title)
	if button != null:
		check(not button.disabled and button.focus_mode == Control.FOCUS_ALL, "%s is enabled and focusable" % title)
		button.grab_focus()
		button.pressed.emit()
	await settle()


func words(host: Node) -> String:
	var out := ""
	for n in host.find_children("*", "Label", true, false):
		if n.is_visible_in_tree(): out += str(n.text) + " "
	return out


func inspect(host: Node, caption: String) -> void:
	var width := root.get_visible_rect().size.x
	for n in host.find_children("*", "Control", true, false):
		if not n.is_visible_in_tree() or not n.has_meta("text_role"): continue
		if not (n is Label or n is Button or n is LineEdit) or n.text.is_empty(): continue
		var screen: String = _meta(n, "text_screen")
		var role: String = _meta(n, "text_role")
		var id := screen + " / " + role
		if n.text.length() > str(longest.get(id, "")).length(): longest[id] = n.text
		var budget := Kit.text_cap(screen, role)
		check(budget.size() == 2 and budget[0] > 0 and budget[1] > 0, id + " has a numeric budget")
		check(n.get_theme_font_size("font_size") >= Kit.px(17, ui.k), caption + " size floor: " + id)
		var rect: Rect2 = n.get_global_rect()
		check(rect.position.x >= -1 and rect.end.x <= width + 1, caption + " on screen horizontally: " + id + " " + str(rect))
		if n is Label and n.autowrap_mode != TextServer.AUTOWRAP_OFF:
			var diagnostic := Kit.text_issue(n.text, screen, role, n.get_theme_font("font"), n.get_theme_font_size("font_size"), n.size.x)
			# The narrow window scrolls full detail and can wrap it further. At
			# both standard sizes, enforce the audit's character and line budgets.
			if diagnostic != "" and (n.text.length() > budget[0] or width >= 1920):
				overflow[id] = diagnostic
			check(n.get_combined_minimum_size().y <= n.size.y + 1, caption + " no clipped lines: " + id)


func shot(name: String) -> void:
	if shots == "": return
	await create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	var cap := CanvasLayer.new()
	cap.layer = 120
	var label := Label.new()
	label.text = "2732 r3 option A, in game | " + name.replace("_", " ")
	label.add_theme_font_size_override("font_size", 24)
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.add_theme_constant_override("outline_size", 8)
	label.position = Vector2(12, 8)
	cap.add_child(label)
	root.add_child(cap)
	await process_frame
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	check(image.get_size() == Vector2i(1920, 1080), name + " must be a 1920x1080 frame")
	if image.get_size() == Vector2i(1920, 1080) and not Provenance.capture_is_direction_check():
		image.resize(1280, 720, Image.INTERPOLATE_LANCZOS)
		var path := shots.path_join(name + ".png")
		check(preload("res://tools/picture_provenance.gd").save_png(image, path, Provenance.capture_stage()) == OK, "save " + name)
	else:
		check(false, "no game-quality capture for " + name)
	cap.queue_free()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var at := args.find("--shots")
	if at >= 0 and at + 1 < args.size():
		shots = args[at + 1]
		var blocked := preload("res://tools/throwaway_profile.gd").refusal("plain_screen_check.gd")
		if DisplayServer.get_name() == "headless" or not blocked.is_empty():
			printerr("B3 screenshots require a render and a throwaway profile. " + blocked)
			quit(2)
			return
		check(DirAccess.make_dir_recursive_absolute(shots) == OK, "create picture folder")
		root.gui_embed_subwindows = true
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(Vector2i(1920, 1080))
	var error := c.load_tables()
	if error != "":
		printerr(error)
		quit(2)
		return
	c.persist_on = false
	c.fixed_clock = true
	c.arcs_on = false
	var host := Node.new()
	root.add_child(host)
	ui = UI.new()
	host.add_child(ui)
	story = Story.new()
	story.name = "Story"
	story.C = c
	story.career.persist = false
	host.add_child(story)
	ui.bind(c)
	ui.teaching.disabled = true
	ui.map_quality = "low" if shots == "" else "high"
	if shots == "":
		# The chart's 3D streaming and loading cover have their own input suite.
		# Keep its real intel and draw the real campaign rail without streaming.
		ui.use_3d_map = false
		ui.map3d.intel = preload("res://ui/campaign/map_intel.gd").new(c)
	var cases := [[Vector2i(1920, 1080), 1.0], [Vector2i(2560, 1440), 1.0], [Vector2i(1024, 768), 1.3]]
	if shots != "": cases.resize(1)
	for case in cases:
		root.size = case[0]
		Scale.set_player(case[1])
		await settle()
		await _screens()
	for role in longest:
		print("B3 longest ", role, " (", longest[role].length(), "): ", longest[role])
	for role in overflow:
		check(false, overflow[role])
	check(injected.begins_with(ALLOW_DIAGNOSTIC) and "37/36 characters" in injected and "lines" in injected and "px" in injected, "overlong text identifies screen, role and both measurements")
	print("B3 expected diagnostic: " + injected)
	host.queue_free()
	await settle()
	preload("res://render/static_caches.gd").clear_all()
	print("B3 Plain: ", "PASS" if failed == 0 else "FAIL (%d)" % failed)
	quit(0 if failed == 0 else 1)


func _screens() -> void:
	var tag := str(root.size)
	c.RUN = null
	c.SAVED_RUN = null
	c.META = c.migrateMeta(c.defaultMeta())
	c.META["mastery"]["vex"] = 195
	c.META["renown"] = 38
	c.rng.rnd_seed(805)
	c.newRun("vex", "voidsworn")
	var flagship: Dictionary = c.flagshipOf()
	flagship["name"] = "Relentless Ember"
	flagship["cap"]["full_name"] = "Garrick Vashti"
	c.RUN["credits"] = 246
	c.introModal()
	await settle()
	if shots != "":
		var deadline := Time.get_ticks_msec() + 30000
		while ui.map3d.loading and Time.get_ticks_msec() < deadline: await process_frame
		check(not ui.map3d.loading, "the sector chart is ready for the picture")
	check(words(ui.modal_box).contains("holding the jump gate"), tag + " sector teaching is open on Sector I Intro")
	await click(ui.modal_box, "Enemy dossier")
	inspect(ui.modal_box, tag)
	await click(ui.modal_box, "Enemy dossier")
	await shot("02_sector_intro")
	find_button(ui.modal_box, "Enemy dossier").grab_focus()
	await key(KEY_TAB)
	check(ui.modal_box.is_ancestor_of(root.gui_get_focus_owner()), tag + " intro keeps Tab")
	c.act("closeModal")
	await settle()
	for i in 360:
		if not ui.map3d.loading: break
		await process_frame
	await shot("01_campaign_map")
	inspect(ui.page_box, tag)
	check(root.get_visible_rect().encloses(ui._jump_btn.get_global_rect()), tag + " Jump stays within the window")
	var map_before := c.save_text()
	await click(ui.page_box, "Route details")
	check(Focus.top_panel() != null and words(Focus.top_panel()).contains("Pays"), tag + " route payoff is in the drawer")
	if Focus.top_panel() != null: inspect(Focus.top_panel(), tag)
	await key(KEY_ESCAPE)
	await settle()
	check(root.gui_get_focus_owner() == find_button(ui.page_box, "Route details"),
		tag + " route drawer gives back focus (open %s, focus %s)" % [ui._overlay, root.gui_get_focus_owner()])
	await click(ui.page_box, "Map key")
	var map_key := Focus.top_panel()
	await click(map_key, "Controls")
	inspect(map_key, tag)
	check(words(map_key).contains("Pick a route"), tag + " map controls are in Map key")
	await key(KEY_ESCAPE)
	check(c.save_text() == map_before, tag + " route and map details do not jump or change the run")

	c.shipyardScreen({"id": "yard", "type": "shipyard", "stock": {"hulls": ["warden", "harrow", "penitent", "ascendant"], "cap": [], "mods": [], "sold": []}})
	await settle()
	if shots != "":
		await click(ui.page_box, "Offer details")
		var buy := Focus.find_focus_key(ui.page_box, "action:buyHull|warden")
		if buy != null: buy.grab_focus()
		await shot("03_shipyard_list")
		await click(ui.page_box, "Offer details")
	inspect(ui.page_box, tag)
	if root.size == Vector2i(1920, 1080):
		for n in ui.page_box.find_children("*", "Label", true, false):
			if n.text != "Daybreak-class dreadnought" or _meta(n, "text_role", "") != "stock name": continue
			var live: String = n.text
			var face: Font = n.get_theme_font("font")
			var size: int = n.get_theme_font_size("font_size")
			check(Kit.text_issue(live, _meta(n, "text_screen"), _meta(n, "text_role"), face, size, n.size.x).is_empty(), "the real Daybreak name fits")
			n.text = "A".repeat(37)
			injected = Kit.text_issue(n.text, _meta(n, "text_screen"), _meta(n, "text_role"), face, size, n.size.x)
			n.text = live
			break
	await shot("04_shipyard_summary")
	await click(ui.page_box, "Shipyard details")
	check(words(ui.page_box).contains("rounded up"), tag + " shop detail keeps rate")
	await click(ui.page_box, "Shipyard details")
	await click(ui.page_box, "Full specs")
	inspect(ui.page_box, tag)
	check(words(ui.page_box).contains("damage") and words(ui.page_box).contains("reload"), tag + " weapons available without hover")
	await shot("05_full_specs")
	if shots != "":
		for n in ui.page_box.find_children("*", "Label", true, false):
			if n.is_visible_in_tree() and _meta(n, "text_role", "") == "gun" and not n.tooltip_text.is_empty():
				var ancestor: Node = n.get_parent()
				while ancestor != null and not ancestor is ScrollContainer: ancestor = ancestor.get_parent()
				if ancestor != null: ancestor.ensure_control_visible(n)
				await settle()
				Input.warp_mouse(n.get_global_rect().get_center())
				await create_timer(1.1).timeout
				break
		await shot("06_tooltip")

	c.RUN["reward"] = {"stage": "prize", "kind": "battle", "prizes": [{"tpl": "penitent", "cp": 3, "hpf": 0.6, "name": "Directorate Picket"}]}
	c.ACT_prizeStep()
	await settle()
	inspect(ui.modal_box, tag)
	await shot("07_prizes")
	await click(ui.modal_box, "Ransom details")
	check(words(ui.modal_box).contains("Owners pay less"), tag + " ransom detail is reachable")
	var confirm := Focus.find_focus_key(ui.modal_box, "action:prizeConfirm|")
	check(confirm != null and root.get_visible_rect().encloses(confirm.get_global_rect()), tag + " prize Confirm stays within the window")
	var ransom := Focus.find_focus_key(ui.modal_box, "action:prizeSet|0:ransom")
	check(ransom != null, tag + " Ransom is a keyboard choice")
	if ransom != null:
		ransom.grab_focus()
		await key(KEY_ENTER)
		await settle()
		var before: float = c.RUN["credits"]
		var quote: float = c.modal_d["data"]["rows"][0]["o"]["ransom"]
		confirm = Focus.find_focus_key(ui.modal_box, "action:prizeConfirm|")
		if confirm != null:
			c.W["rw"] = {}
			confirm.pressed.emit()
			confirm.pressed.emit()
			check(c.RUN["credits"] == before + quote, tag + " one Confirm pays the one quoted ransom")
	c.modal_d = null
	c.RUN["reward"] = null
	c.RUN["sector"] = 2
	c.endRun(false, false)
	await settle()
	inspect(ui.debrief, tag)
	await shot("08_run_debrief")
	check(ui.debrief.exits.size() == 2 and ui.debrief.exits.all(func(b): return not b.disabled), tag + " a saved debrief needs no extra choice")
	await click(ui.debrief, "The record")
	var ledger := Focus.top_panel()
	check(ledger != null and words(ledger).contains("fleet"), tag + " full run ending is in The record")
	story.open_rename()
	await settle()
	# With an intact flagship the rename overlay sits above the ledger's own
	# detail. The dedicated modal test also covers the intro variant.
	if Focus.top_panel() != ledger:
		await key(KEY_ESCAPE)
		check(Focus.top_panel() == ledger, tag + " first Escape closes only rename")
	await key(KEY_ESCAPE)
	check(Focus.top_panel() == null, tag + " second Escape closes the ledger detail")

	c.RUN = null
	c.SAVED_RUN = null
	ui._end_return = false
	c.act("progTab", "variants")
	await settle()
	await shot("09_progression")
	await click(ui.page_box, "How renown works")
	check(words(ui.page_box).contains("10% per Threat level"), tag + " renown formula is reachable")
	inspect(ui.page_box, tag)
	c.act("lineage", "vex")
	await settle()
	await shot("10_lineage")
	check(words(ui.page_box).contains("Flank volleys gain +15% damage.") and words(ui.page_box).contains("hold one ship"), tag + " both lineage previews appear")
	await click(ui.page_box, "Skill details")
	inspect(ui.page_box, tag)

	story.career.P["admirals"]["vex"] = {"runs": 3, "wins": 1, "battles": 14, "kills": 37, "best": 3, "flagships": ["Relentless Ember", "Resolve of the Reach"]}
	var career: Node = story.open_career()
	await settle()
	await shot("11_career")
	await click(career, "Full record")
	check(words(career).contains("Resolve of the Reach"), tag + " full flagship roster is reachable")
	inspect(career, tag)
	await click(career, "Titles")
	await click(career, "Faction titles")
	check(words(career).contains("Meridian Directorate"), tag + " all title aliases are reachable")
	await key(KEY_ESCAPE)
	c.act("help")
	await settle()
	await click(ui.page_box, "Keys")
	await shot("12_help")
	check(words(ui.page_box).contains("Confirm Enter") and words(ui.page_box).contains("Backspace"), tag + " grouped keys use the approved wording")
	inspect(ui.page_box, tag)

	c.show_modal("abandon", {}, [["abandonRun", "", 1], ["closeModal", "", 1]])
	await settle()
	await shot("13_modals")
	inspect(ui.modal_box, tag)
	check(root.gui_get_focus_owner() == find_button(ui.modal_box, "Keep it"), tag + " destructive modal focuses Keep it")
	await key(KEY_ESCAPE)
	check(c.modal_d == null, tag + " Escape keeps the run")

static func _meta(node, key, fallback = null) -> Variant:
	return node.get_meta(key) if node.has_meta(key) else fallback
