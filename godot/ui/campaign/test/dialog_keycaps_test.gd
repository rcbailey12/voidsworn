extends SceneTree
# Issue 1559 items 7 and 26 (menus audit): in a campaign dialog the number keys 1 to 9 pick its enabled actions in order, so every
# one of those actions must show its key cap. The boon offer ran Reroll on 4 and Decline on 5 with no cap shown (issue 4049
# Package 2A later cut Decline, so Reroll is the one footer action). Opens the boon offer (as boon_fleet_test stages it) and checks, for each number key the dialog takes,
# that a control in the dialog for that action carries a cap with that number. Then presses the Reroll key and checks it
# rerolled (the key matches the cap).
# Prints PASS or FAIL lines; exit 0 when all pass.
# Pictures: add -- --shots DIR, with a renderer.
# Run: godot --headless --path godot --script res://ui/campaign/test/dialog_keycaps_test.gd
const Campaign = preload("res://campaign/campaign.gd")
const CampaignUI = preload("res://ui/campaign/campaign_ui.gd")
const JSM = Campaign.JSM
var fails := 0


func _initialize() -> void:
	_run.call_deferred()


func _ok(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok: fails += 1


func _frames(n := 5) -> void:
	for i in n: await process_frame


# every control in the dialog tagged for this action, with the key caps drawn inside it
func _caps_for(n: Node, act: String, arg: String, out: Array) -> void:
	for ch in n.get_children(true):
		if ch.has_meta("press_act") and str(ch.get_meta("press_act")) == act and str(ch.get_meta("press_arg")) == arg:
			for l in _labels(ch):
				out.append(l.text)
		_caps_for(ch, act, arg, out)


func _labels(n: Node) -> Array:
	var r := []
	for ch in n.get_children(true):
		if ch is Label and ((ch as Label).has_theme_stylebox_override("normal") or ch.name == "ShortcutHint"):
			r.append(ch)
		r.append_array(_labels(ch))
	return r


func _boon_footer_layout(ui: CampaignUI) -> void:
	for node in ui.modal_box.find_children("*", "Button", true, false):
		var button := node as Button
		var act := str(button.get_meta("press_act", ""))
		if act != "boonReroll": continue
		var hints := _labels(button)
		_ok(hints.size() == 1, "B1 %s has one shortcut hint" % act)
		if hints.size() != 1: continue
		var hint := hints[0] as Label
		var button_rect := button.get_global_rect()
		var hint_rect := hint.get_global_rect()
		var text_width := button.get_theme_font("font").get_string_size(button.text, HORIZONTAL_ALIGNMENT_LEFT,
			-1, button.get_theme_font_size("font_size")).x
		var style := button.get_theme_stylebox("normal")
		var text_end := button_rect.position.x + style.get_margin(SIDE_LEFT) + text_width
		var text_area_end := button_rect.end.x - style.get_margin(SIDE_RIGHT)
		_ok(text_end <= text_area_end and text_area_end < hint_rect.position.x and button_rect.encloses(hint_rect),
			"B1 %s text fits in its reserved area (%.1f to %.1f); hint starts at %.1f" % [act, text_end, text_area_end, hint_rect.position.x])
		_ok(not hint.has_theme_stylebox_override("normal"), "B1 %s uses plain shortcut text" % act)
		button.grab_focus()
		var accept := InputEventAction.new()
		accept.action = "ui_accept"
		accept.pressed = true
		root.push_input(accept)
		await process_frame
		var pressed := button.get_theme_stylebox("pressed")
		var ink := hint.get_theme_color("font_color").srgb_to_linear().get_luminance()
		var fill_col := Color("#12151a")
		if pressed is StyleBoxFlat:
			fill_col = (pressed as StyleBoxFlat).bg_color
		elif pressed is StyleBoxTexture and (pressed as StyleBoxTexture).texture != null:
			var img := (pressed as StyleBoxTexture).texture.get_image()
			if img != null and not img.is_empty():
				fill_col = img.get_pixel(img.get_width() / 2, img.get_height() / 2)
		var fill := fill_col.srgb_to_linear().get_luminance()
		var ratio := (maxf(ink, fill) + 0.05) / (minf(ink, fill) + 0.05)
		_ok(button.get_draw_mode() == BaseButton.DRAW_PRESSED and ratio >= 4.5,
			"B1 %s keeps the shortcut legible during a keyboard press (%.2f:1)" % [act, ratio])
		_ok(hint.get_theme_color("font_color") == button.get_theme_color("font_pressed_color"),
			"B1 %s shortcut follows the button's pressed text colour" % act)
		root.gui_release_focus()
		accept.pressed = false
		root.push_input(accept)


func _key(code: int) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = pressed
		root.push_input(e)
		await process_frame


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	var c = Campaign.new()
	var err: String = c.load_tables()
	if err != "":
		_ok(false, err)
		quit(1)
		return
	c.fixed_clock = true
	c.playtest_default = true
	c.persist_on = false
	c.rng.rnd_seed(1075)
	c.newRun("vex", "sunward")
	c.RUN["fleet"] = []
	for row in [["penitent", "Oath"], ["harrow", "Spark"], ["reliquary", "Hearth"]]:
		var ship: Dictionary = c.newShip(row[0])
		ship["name"] = row[1]
		c.RUN["fleet"].append(ship)
	c.ensureFlagship()
	c.RUN["patrons"] = ["star", "storm", "iron", "ember"]
	c.mapScreen()
	c.RUN["credits"] = 999
	c.RUN["reward"] = {"kind": "elite", "stage": "pick", "rw": {"k": "boon", "p": "star", "min": 1}}
	c.show_page("battle", {}, [])
	var ui = CampaignUI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(c)
	c.resumeReward()
	await _frames()
	_ok(c.modal_d != null and str(c.modal_d.get("kind", "")) == "boon", "the boon offer is open")
	if c.modal_d == null:
		quit(1)
		return
	var args := OS.get_cmdline_user_args()
	if args.has("--shots"):   # -- --shots DIR: the dialog's picture (needs a window: xvfb-run with opengl3 in the cloud)
		await RenderingServer.frame_post_draw
		var shot_err: int = preload("res://tools/picture_provenance.gd").save_png(root.get_texture().get_image(), args[args.find("--shots") + 1].path_join("I1559_boon_keycaps.png"), "cloud direction check")
		_ok(shot_err == OK, "shot I1559_boon_keycaps saved with its stamp (error %d; the stage arrives with #1606)" % shot_err)
	var protocols: Array = ui.modal_box.find_children("*", "PanelContainer", true, false).filter(func(node): return node.get_meta("press_act", "") == "takeBoon")
	_ok(protocols.size() >= 2, "protocol siblings are available")
	for option in protocols:
		option.grab_focus()
		_ok(option.get_theme_stylebox("panel") == option.sb_selected and option.sb_selected != null, "focused protocol uses selected art")
		_ok(protocols.all(func(p): return p == option or p.get_theme_stylebox("panel") == p.sb_normal), "other protocols are neutral")
	var on: Array = c.modal_d["acts"].filter(func(a): return a[2] == 1)
	await _boon_footer_layout(ui)
	var reroll_key := -1
	for i in range(mini(9, on.size())):
		var caps := []
		_caps_for(ui.modal_box, str(on[i][0]), str(on[i][1]), caps)
		_ok(caps.has(str(i + 1)), "key %d (%s) shows its cap in the dialog (caps %s)" % [i + 1, on[i][0], str(caps)])
		if on[i][0] == "boonReroll":
			reroll_key = i
	_ok(reroll_key >= 0, "Reroll is offered")
	_ok(not on.any(func(a): return a[0] == "boonDecline"), "issue 4049 Package 2A: the boon offer has no Decline")
	if reroll_key >= 0:
		var before := JSON.stringify(c.modal_d["data"]["offer"])
		await _key(KEY_KP_1 + reroll_key)   # item 26: the keypad's digits work in a dialog too
		await _frames()
		_ok(c.modal_d != null and str(c.modal_d.get("kind", "")) == "boon" and JSON.stringify(c.modal_d["data"]["offer"]) != before, "pressing Reroll's key (on the keypad) rerolls the offer")
	# item 26: Esc on the relic pick goes Back to the event
	var relics: Array = c.RELICS.keys().slice(0, 2)
	c.RUN["relics"] = relics
	c.cur_event = {"id": "t1559", "t": "A trade", "b": "A trader wants a piece of salvage.", "o": [{"l": "Trade", "s": "Give one piece.", "r": {"payRelic": true}}]}
	c.relic_pick_modal(0)
	await _frames()
	_ok(c.modal_d != null and str(c.modal_d.get("kind", "")) == "relic_pick", "the relic pick is open")
	await _key(KEY_ESCAPE)
	await _frames()
	_ok(c.modal_d != null and str(c.modal_d.get("kind", "")) == "event", "item 26: Esc on the relic pick goes Back to the event (%s)" % str(c.modal_d.get("kind", "") if c.modal_d != null else "none"))
	# item 25: with the Dossier open, Jump on the rail still flies (it shuts the slide-over first)
	c.modal_d = null
	c.mapScreen()
	await _frames()
	ui._open_overlay("dossier")
	await _frames()
	var picked := str(ui.picked)
	_ok(str(c.page.get("kind", "")) == "map" and picked != "" and str(c.RUN.get("pos", "")) != picked and ui._overlay == "dossier", "item 25: the map is up with the Dossier open and a route picked (%s)" % picked)
	ui._jump()
	await _frames()
	_ok(ui._overlay == "" and str(c.RUN.get("pos", "")) == picked, "item 25: Jump with the Dossier open shuts it and goes to the pick (pos %s)" % str(c.RUN.get("pos", "")))
	# Mixed fleet Protocol benefit counts: L_iron stays FLEET-WIDE even with Last Stand captains (upgrading to 20% hull),
	# while an aim-capped ship does not gain a_aim again.
	if c.RUN["fleet"].size() < 2:
		c.RUN["fleet"].append(c.newShip(c.cheapHull("sunward")))
	var f0: Dictionary = c.RUN["fleet"][0]
	var f1: Dictionary = c.RUN["fleet"][1]
	f0["cap"]["perks"] = ["laststand"]
	f1["cap"]["perks"] = []
	f0["mods"] = ["auspex", "auspex", "auspex", "auspex", "auspex"]
	f1["mods"] = []
	var mixed_n: int = c.RUN["fleet"].size()
	c.show_modal("boon", {"patron": "iron", "offer": [{"id": "L_iron", "r": 3}, {"id": "a_aim", "r": 0}], "rerollCost": 40},
		[["takeBoon", "0", 1], ["takeBoon", "1", 1], ["boonReroll", "", 1]])
	await _frames()
	var mixed_cards: Array = ui.modal_box.find_children("*", "PanelContainer", true, false).filter(func(node): return node.get_meta("press_act", "") == "takeBoon")
	var l_iron_txt := ""
	var a_aim_txt := ""
	for card in mixed_cards:
		var card_txt := " ".join(PackedStringArray(card.find_children("*", "Label", true, false).map(func(l): return l.text)))
		if str(card.get_meta("press_arg", "")) == "0": l_iron_txt = card_txt
		elif str(card.get_meta("press_arg", "")) == "1": a_aim_txt = card_txt
	_ok(l_iron_txt.contains("FLEET-WIDE (%d)" % mixed_n),
		"L_iron stays FLEET-WIDE (%d) when captains already hold Last Stand (%s)" % [mixed_n, l_iron_txt])
	_ok(a_aim_txt.contains("Affects %d of %d ships" % [mixed_n - 1, mixed_n]) and not a_aim_txt.to_upper().contains("FLEET-WIDE (%d)" % mixed_n),
		"capped aim protocol counts only uncapped ships on a mixed fleet (%s)" % a_aim_txt)
	for sh in c.RUN["fleet"]:
		sh["mods"] = ["auspex", "auspex", "auspex", "auspex", "auspex"]
	c.show_modal("boon", {"patron": "star", "offer": [{"id": "a_aim", "r": 0}], "rerollCost": 40},
		[["takeBoon", "0", 1], ["boonReroll", "", 1]])
	await _frames()
	var full_cards: Array = ui.modal_box.find_children("*", "PanelContainer", true, false).filter(func(node): return node.get_meta("press_act", "") == "takeBoon")
	var full_txt := " ".join(PackedStringArray(full_cards[0].find_children("*", "Label", true, false).map(func(l): return l.text))) if not full_cards.is_empty() else ""
	_ok(full_txt.contains("0 ELIGIBLE SHIPS") and full_txt.contains("already at the limit"),
		"capped aim protocol shows 0 ELIGIBLE SHIPS when every ship is at aim cap (%s)" % full_txt)
	print("DIALOG_KEYCAPS fails=%d" % fails)
	quit(1 if fails else 0)
