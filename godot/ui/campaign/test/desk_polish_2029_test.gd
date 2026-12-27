# Issue 2029 items 2 to 5, on the real campaign screens (headless):
#   godot --headless --path godot --script res://ui/campaign/test/desk_polish_2029_test.gd
#   2. the Run options drawer is solid (alpha 1) and the page behind it is dimmed;
#   3. the one run option is labelled as an experimental mode in plain words, and still works as before;
#   4. in the shipyard Decommission sits on its own row away from Repair and Mk, and asks first: the confirm names the ship
#      and the credits returned; Keep it changes nothing; Decommission sells;
#   5. the admiral's quote takes the faction accent (faction_looks.json through Kit.faction_accent), not the shared green.
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")
const Campaign = preload("res://campaign/campaign.gd")
const CampaignUI = preload("res://ui/campaign/campaign_ui.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const API = preload("res://rules/battle_api.gd")
var C
var ui
var fails := 0

class DeskUI extends CampaignUI:
	func _map() -> Control: return Control.new()   # keep the 3D map out of this test

func _initialize() -> void:
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + message)
	if not ok: fails += 1

func frames(n := 5) -> void:
	for i in n: await process_frame

func _bind() -> void:
	C = Campaign.new(); C.load_tables(); C.fixed_clock = true; C.teaching_tips = false; C.persist_on = false
	var host := Node.new(); host.name = "Host"; root.add_child(host)
	var story = load("res://story/story.gd").new(); story.name = "Story"; host.add_child(story)
	story.attach(C, false)   # the story layer as the game shell attaches it, career kept in memory only
	ui = DeskUI.new(); ui.use_3d_map = false; host.add_child(ui); ui.bind(C)

func _texts(scope: Node) -> String:
	var lines := PackedStringArray()
	for n in scope.find_children("*", "Label", true, false): lines.append(n.text)
	for n in scope.find_children("*", "Button", true, false): lines.append(n.text)
	for n in scope.find_children("*", "RichTextLabel", true, false): lines.append(n.get_parsed_text())
	return "\n".join(lines)

func _press_node(scope: Node, action: String, arg := "") -> Control:
	for node in scope.find_children("*", "Control", true, false):
		if node.get_meta("press_act", "") == action and node.get_meta("press_arg", "") == arg: return node
	return null

class Preferences extends Node:
	var settings := {"reduce_motion": true}

func _desk_sizes() -> void:
	var prefs := Preferences.new()
	prefs.name = "Main"
	root.add_child(prefs)
	root.content_scale_size = Vector2i.ZERO
	for size in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		root.size = size
		for scale in [0.9, 1.0, 1.1, 1.2, 1.3]:
			CampaignUI.UiScale.set_player(scale)
			ui._rescale()
			ui.desk_opts_open = true
			ui.render()
			await frames(8)
			var tag := "%s at %s" % [size, scale]
			var portrait: TextureRect = ui.page_box.find_child("SelectedAdmiral", true, false)
			check(ui._desk_cards.size() == 4 and portrait != null and portrait.size.x > ui._desk_cards[0].find_children("*", "TextureRect", true, false)[0].size.x, tag + " four portraits and larger dossier")
			var dr: Control = ui.page_box.find_child("RunOptionsDrawer", true, false)
			var toggle: CheckBox = dr.find_child("MapTrialToggle", true, false)
			var copy: Label = dr.find_child("TrialExplanation", true, false)
			var sc: ScrollContainer = ui._page_scroll
			var edge := sc.get_global_rect().end.x - (sc.get_v_scroll_bar().size.x if sc.get_v_scroll_bar().visible else 0.0)
			check(toggle.size.x >= toggle.get_minimum_size().x and toggle.get_global_rect().end.x <= edge and copy.get_global_rect().end.x <= edge + 1 and copy.get_visible_line_count() == copy.get_line_count() and copy.global_position.y >= toggle.get_global_rect().end.y, tag + " trial text fits below switch")
			var done: Button = dr.find_children("*", "Button", true, false).filter(func(b): return b.text == "Done")[0]
			check(root.get_visible_rect().encloses(done.get_global_rect()) and done.global_position.y >= sc.get_global_rect().end.y, tag + " Done fixed below scroll")
			for down in [true, false]:
				var event := InputEventMouseButton.new()
				event.position = done.get_global_rect().get_center()
				event.button_index = MOUSE_BUTTON_LEFT
				event.pressed = down
				root.push_input(event, true)
			await frames()
			check(not ui.desk_opts_open, tag + " mouse closes drawer")
	CampaignUI.UiScale.set_player(1.0)
	await frames()
	var order := Kit.button("Order", 1.0)
	var choice := CampaignUI.ChoiceScript.new()
	var boxes := Kit.button_boxes(1.0)
	choice.setup(boxes.normal, boxes.hover, boxes.pressed, false)
	for control: Control in [order, choice]:
		root.add_child(control)
		prefs.settings.reduce_motion = true
		control.mouse_entered.emit()
		check(not control.has_meta("hover_tween"), "Reduce Motion snaps the hover")
		prefs.settings.reduce_motion = false
		control.mouse_entered.emit()
		check(control.has_meta("hover_tween"), "normal hover interpolates")
		if control == choice:
			var press := InputEventMouseButton.new()
			press.button_index = MOUSE_BUTTON_LEFT
			press.pressed = true
			choice.size = Vector2(100, 40)
			choice._gui_input(press)
			check(choice.get_theme_stylebox("panel") == boxes.pressed, "press immediately insets the choice")
		root.remove_child(control)
		check(not control.has_meta("hover_tween"), "exit tears down the hover")
		control.free()
	prefs.queue_free()
	await frames()
	C.show_modal("abandon", {}, [["abandonRun", "", 1], ["closeModal", "", 1]])
	await frames()
	check(root.gui_get_focus_owner() == _press_node(ui.modal_box, "closeModal") and _press_node(ui.modal_box, "abandonRun").has_meta("destructive"), "Abandon starts on Keep it")
	C.act("closeModal")
	await frames()

func run() -> void:
	root.size = Vector2i(1920, 1080)
	_bind()
	await frames()
	C.act("newRunScreen"); await frames()
	check(str(C.page["kind"]) == "admiral", "the setup desk opens")
	await _desk_sizes()
	# 2 and 3: the Run options drawer
	ui.desk_opts_open = true; ui.render(); await frames(8)
	var dr = ui.page_box.find_child("RunOptionsDrawer", true, false)
	var dim = ui.page_box.find_child("RunOptionsDim", true, false)
	check(dr != null and dim != null, "the drawer and its dim are on the desk")
	var sb: StyleBox = dr.get_theme_stylebox("panel")
	var solid_alpha := -1.0
	if sb is StyleBoxFlat:
		solid_alpha = (sb as StyleBoxFlat).bg_color.a
	elif sb is StyleBoxTexture and (sb as StyleBoxTexture).texture != null:
		var img := (sb as StyleBoxTexture).texture.get_image()
		if img != null and not img.is_empty():
			solid_alpha = img.get_pixel(img.get_width() / 2, img.get_height() / 2).a
	check(sb != null and solid_alpha >= 0.95, "the drawer panel is solid (alpha %.2f)" % solid_alpha)
	check(dim != null and dim.color.a >= 0.6 and dim.color.a < 1.0, "the page behind is dimmed (alpha %.2f)" % (dim.color.a if dim != null else -1.0))
	var tg: CheckBox = dr.find_child("MapTrialToggle", true, false)
	var drawer_text: String = _texts(dr)
	check(tg != null and tg.text.begins_with("Experimental mode"), "the test switch is labelled Experimental mode (%s)" % (tg.text if tg != null else "none"))
	check(drawer_text.contains("Not the tuned game"), "the drawer says in plain words what it is")
	var before: bool = C.map_trial_choice
	tg.button_pressed = not before; await frames(3)
	check(C.map_trial_choice == (not before), "the switch still turns the trial on and off")
	tg = ui.page_box.find_child("MapTrialToggle", true, false)
	if tg != null: tg.button_pressed = before
	await frames(3)
	check(C.map_trial_choice == before, "and back")
	ui.desk_opts_open = false; ui.render(); await frames()
	# 5: the admiral's quote colour, every faction
	var bad := []
	for fac in C.RUN_FACTIONS:
		C.act("pickFaction", str(fac)); await frames(4)
		var line: String = ui._story_text()
		var found = null
		for n in ui.page_box.find_children("*", "Label", true, false):
			if n.text == line and line != "": found = n
		var want: Color = Kit.faction_accent(str(fac))
		if found == null: bad.append(str(fac) + ": no quote shown")
		else:
			var got: Color = found.get_theme_color("font_color")
			if not got.is_equal_approx(want): bad.append(str(fac) + ": quote " + str(got) + " not " + str(want))
			if got.is_equal_approx(GS.VERD): bad.append(str(fac) + ": still the shared green")
	check(bad.is_empty(), "every faction's admiral quote is in its own accent (%s)" % str(bad))
	var seen := {}
	for fac in C.RUN_FACTIONS: seen[str(Kit.faction_accent(str(fac)))] = true
	check(seen.size() >= 4, "the factions' accents differ from each other (%d distinct)" % seen.size())
	# 4: the shipyard
	C.rng.rnd_seed(2029); C.META = C.defaultMeta()
	var adm = null
	for id in C.ADMIRALS.keys():
		if C.ADMIRALS[id].get("fac") == "sunward" and adm == null: adm = id
	C.newRun(adm, "sunward", {})
	C.RUN["sector"] = 2; C.RUN["map"] = C.genSector(2); C.RUN["pos"] = null; C.RUN["credits"] = 5000
	if C.RUN.get("aspect") == null: C.RUN["aspect"] = C.ASPECTS.keys()[0]
	C.RUN["fleet"].append(C.newShip(C.cheapHull("sunward")))
	var target := ""
	for col in C.RUN["map"]["cols"]:
		for n in col:
			if target != "": break
			C.RUN["pos"] = n["id"]
			for id in C.availableNodes():
				var m = C.findNode(id)
				if target == "" and m != null and m["type"] == "shipyard" and not C.hunterNodeIs(m): target = id
			if target != "": n["done"] = true
	C.RUN["curNode"] = null
	C.mapScreen(); await frames()
	C.act("enterNode", target); await frames(8)
	check(str(C.page["kind"]) == "shipyard", "the shipyard is open")
	var ship = C.RUN["fleet"][1]; var uid: String = ship["uid"]
	var roster: Array = ui.page_box.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("yard_ship", "") == uid)
	check(roster.size() == 1, "the ship has one selectable Gantry roster row")
	if roster.size() == 1:
		roster[0].pressed.emit()
		await frames()
	var dec = _press_node(ui.page_box, "sellShip", uid)
	var rep = _press_node(ui.page_box, "repair", uid)
	var mk = _press_node(ui.page_box, "upgradeMk", uid)
	check(dec != null and rep != null and mk != null, "the ship card has Decommission, Repair and Mk buttons")
	if dec != null and rep != null and mk != null:
		check(dec.has_meta("destructive"), "Shipyard sell button has destructive style")
		var apart := dec.get_parent()
		check(apart.name == "ApartRow" and apart != rep.get_parent() and apart != mk.get_parent(), "the sale has its own group")
		const Yard := preload("res://ui/campaign/shipyard.gd")
		var yard: Yard = ui.page_box.get_children().filter(func(n): return n is Yard and not n.is_queued_for_deletion())[0]
		if yard._plan_on:
			var rail := apart.get_parent()
			check(rail is HBoxContainer and rail.get_child(-1) == apart and rail == rep.get_parent().get_parent()
				and rail == mk.get_parent().get_parent() and dec.global_position.x > maxf(rep.get_global_rect().end.x, mk.get_global_rect().end.x) + 8.0,
				"the sale ends the rail, clear of Repair and Mk on the right")
		else:
			check(dec.get_global_rect().position.y > maxf(rep.get_global_rect().end.y, mk.get_global_rect().end.y) + 8.0, "and below them with a gap (%d px)" % int(dec.get_global_rect().position.y - rep.get_global_rect().end.y))
	var fleet_before: int = C.RUN["fleet"].size(); var cr_before: float = float(C.RUN["credits"])
	C.act("sellShip", uid); await frames(6)
	check(C.modal_d != null and C.modal_d["kind"] == "sell", "pressing Decommission opens a confirm, it does not sell")
	check(_press_node(ui.modal_box, "sellConfirm", uid).has_meta("destructive"), "sell confirmation has destructive style")
	check(root.gui_get_focus_owner() == _press_node(ui.modal_box, "closeModal"), "Decommission starts on Keep it (%s)" % root.gui_get_focus_owner())
	check(C.RUN["fleet"].size() == fleet_before and is_equal_approx(float(C.RUN["credits"]), cr_before), "nothing is sold yet")
	var modal: String = _texts(ui.modal_box)
	var value: String = C.numstr(C.sellValue(ship))
	check(modal.to_lower().contains(str(ship["name"]).to_lower()), "the confirm names the ship (%s)" % str(ship["name"]))
	check(modal.contains(value), "and the credits returned (%s)" % value)
	check(_press_node(ui.modal_box, "sellConfirm", uid) != null and _press_node(ui.modal_box, "closeModal") != null, "with Keep it and Decommission to choose from")
	C.act("closeModal"); await frames(3)
	check(C.RUN["fleet"].size() == fleet_before, "Keep it keeps the ship")
	C.act("sellShip", uid); await frames(3)
	C.act("sellConfirm", uid); await frames(3)
	check(C.RUN["fleet"].size() == fleet_before - 1 and float(C.RUN["credits"]) > cr_before, "Decommission then sells it and pays the credits")
	print("desk_polish_2029_test: %s" % ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)
