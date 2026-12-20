extends SceneTree
## Exercise the campaign controls with real viewport input, including the last
## card in a scrolling fleet. No renderer or installed ship models required.

const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Chip := preload("res://ui/campaign/explain_chip.gd")
const Strip := preload("res://ui/campaign/fleet_card_strip.gd")
const Offer := preload("res://ui/campaign/refit_offer_card.gd")
const Bindings := preload("res://ui/theme/key_bindings.gd")
const Scale := preload("res://ui/ui_scale.gd")

class TestUI extends UI:
	func _map() -> Control: return Control.new()

var c := Campaign.new()
var ui := TestUI.new()
var failures := 0
var context := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var error := c.load_tables()
	if not error.is_empty():
		printerr(error)
		quit(1)
		return
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	root.content_scale_size = Vector2i.ZERO
	root.add_child(ui)
	ui.use_3d_map = false
	ui.bind(c)
	ui.teaching.disabled = true
	for resolution in [Vector2i(1920, 1080), Vector2i(2560, 1440)]:
		for scale in [1.0, 1.3]:
			context = "%s at %.1f" % [resolution, scale]
			root.size = resolution
			Scale.set_player(scale)
			ui._rescale()
			c.seed_rng(4165)
			c.newRun("vex", "sunward")
			c.mapScreen()
			await _settle()
			_crest()
			_offer_details()
			await _chips()
			await _refits()
			await _help()
	ui.queue_free()
	await _settle()
	Scale.set_player(1.0)
	preload("res://render/static_caches.gd").clear_all()
	print("Campaign parity 4165: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures else 0)


func _settle() -> void:
	for i in 6: await process_frame


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL ", context, " ", message)


func _key(code: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = code
		event.pressed = down
		root.push_input(event, true)
	await process_frame


func _crest() -> void:
	var ship: Dictionary = UI.View.fleet_rows(c)[0]
	for textured in [true, false]:
		if not textured: ship["hull_code"] = ""
		for flagship in [true, false]:
			ship["flagship"] = flagship
			var line := ui._fleet_line(ship, UI.FLEET_RH)
			var slot := line.get_child(0) as TextureRect
			var crest := slot.get_node_or_null("FlagshipCrest") as Control
			_check((slot.texture != null) == textured, "silhouette fixture")
			_check((crest != null) == flagship, "only flagship carries the crest")
			if crest != null:
				_check(crest.mouse_filter == Control.MOUSE_FILTER_IGNORE, "crest leaves row hover intact")
			line.free()


func _offer_details() -> void:
	var drawer := VBoxContainer.new()
	ui._hull_summary(drawer, c.RUN["fleet"][0], "yard:test")
	var captain := false
	var specs := false
	for item in drawer.get_children():
		if item is Label:
			captain = captain or item.text.begins_with("Captain")
			_check(not item.text.contains("shields"), "drawer leaves inline figures on the wide row")
		if item is Button and item.text.begins_with("Full specs"): specs = true
	_check(captain and specs, "captain and full specs remain available")
	drawer.free()


func _chips() -> void:
	c.RUN["map"]["cond"] = "scarce"
	c.introModal()
	await _settle()
	var conditions := _nodes(Chip)
	_check(conditions.size() >= 2, "holder and sector effect are focusable")
	if not conditions.is_empty():
		conditions.back().grab_focus()
		await _settle()
		_check(conditions.back().get_node("Explanation").is_visible_in_tree(), "sector detail on focus")
	c.show_event({"id": "test", "t": "Cache", "o": [{"l": "Take credits", "r": {"cred": 40}}]})
	await _settle()
	var chips := _nodes(Chip)
	_check(chips.size() == 1, "credit outcome chip")
	if chips.is_empty(): return
	var chip := chips[0] as Chip
	var choice := ui.modal_box.find_children("*", "PanelContainer", true, false).filter(
		func(item): return item.has_meta("press_act") and item.get_meta("press_act") == "eventChoice")[0] as Control
	var tip := chip.get_node("Explanation") as Control
	choice.grab_focus()
	await _key(KEY_TAB)
	await _settle()
	_check(chip.has_focus() and tip.is_visible_in_tree(), "Tab exposes the explanation")
	_check(root.get_visible_rect().encloses(tip.get_global_rect()), "tip fits viewport")
	_check(not tip.get_global_rect().intersects(choice.get_global_rect()), "explanation clears the choice")
	choice.grab_focus()
	await _settle()
	_check(not tip.visible, "leaving the chip dismisses the explanation")
	var motion := InputEventMouseMotion.new()
	motion.position = chip.get_global_rect().get_center()
	root.push_input(motion, true)
	await _settle()
	_check(tip.is_visible_in_tree(), "mouse hover exposes the explanation")
	var before := float(c.RUN["credits"])
	for down in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = down
		click.position = motion.position
		root.push_input(click, true)
	_check(float(c.RUN["credits"]) == before + 40, "click through the chip takes exactly one choice")
	motion.position = Vector2.ZERO
	root.push_input(motion, true)


func _nodes(script: Script) -> Array:
	return ui.modal_box.find_children("*", "Control", true, false).filter(func(n): return n.get_script() == script)


func _refits() -> void:
	c.RUN["fleet"] = []
	for i in 10:
		c.RUN["fleet"].append(c.newShip("penitent"))
	c.ensureFlagship()
	var last: Dictionary = c.RUN["fleet"].back()
	last["name"] = "Sunward Martyr of the Ninth Pyre"
	last["hp"] -= 10
	c.RUN["inventory"] = ["auspex"]
	var opts := ["prow", "cogitator"]
	c.W["modOffer"] = opts
	c.W["relicChoice"] = ["compass"]
	c.show_page("battle", {}, [])
	c.show_modal("mod", {"opts": opts}, [["takeMod", "prow", 1], ["takeMod", "cogitator", 1]])
	var snapshot := str(c.RUN) + c.save_text() + str(c.rng.rng_s)
	await _settle()
	var strips := _nodes(Strip)
	_check(strips.size() == 1 and _nodes(Offer).size() == 2, "shared cards over battle")
	if strips.is_empty(): return
	var strip := strips[0] as Strip
	var old_fit := _nodes(Offer)[0].foot.get_child(0).get_child(0) as Button
	strip.ship_picked.emit(c.RUN["fleet"][1])
	old_fit.pressed.emit()
	_check(c.modal_d != null and c.modal_d["kind"] == "mod", "an old fit button cannot claim a reward")
	strip.card_for(c.RUN["fleet"][0]["uid"]).grab_focus()
	for i in 9: await _key(KEY_TAB)
	_check(strip.card_for(last["uid"]).has_focus(), "Tab reaches ship ten")
	await _key(KEY_ENTER)
	await _settle()
	var card := _nodes(Offer)[0] as Offer
	_check(card.offer == last and strip.scroll_horizontal > 0, "picked ship is visible and drives the offers")
	var delta := ""
	for value in card.figures.get_children():
		if value.has_meta("offer_delta") and value.get_meta("offer_delta") == "max_hull":
			delta = value.text
	var dialog := ui.modal_box.find_child("CampaignDialog", true, false) as Control
	_check(root.get_visible_rect().encloses(dialog.get_global_rect()), "reward fits the viewport")
	_check(card.size.x <= ui._modal_scroll.size.x, "wide row fits the scroll area")
	_check(snapshot == str(c.RUN) + c.save_text() + str(c.rng.rng_s), "previews leave run, save and RNG untouched")
	var key := ui._key_for(ui._modal_acts, "fitRewardRefit", "prow:" + str(last["uid"]))
	_check(not key.is_empty(), "fit on ship ten has a number")
	if key.is_empty(): return
	var fit := card.foot.get_child(0).get_child(0) as Button
	var cap := fit.get_node_or_null("keycap") as Label
	_check(cap != null and cap.text == key and fit.text.contains(last["name"]), "fit names the ship and shows the live shortcut")
	var old := float(c.derive(last)["maxHp"])
	await _key(KEY_0 + int(key))
	_check(last["mods"] == ["prow"] and c.RUN["inventory"] == ["auspex"], "shortcut fits the chosen ship and leaves the hold alone")
	_check(delta == "+" + c.hull_text(float(c.derive(last)["maxHp"]) - old), "inline hull delta equals actual fit")


func _help() -> void:
	Bindings.set_binding(&"vs_turn_left", KEY_I)
	Bindings.set_binding(&"vs_confirm", KEY_J)
	Bindings.set_binding(&"vs_weapon_1", KEY_U)
	Bindings.set_binding(&"vs_cam_up", KEY_Y)
	c.helpScreen()
	for topic in ["Keys", "Your turn", "Firing arcs"]:
		ui._select_help(topic)
		await _settle()
		var words := PackedStringArray()
		for label in ui.page_box.find_children("*", "Label", true, false):
			words.append(label.text)
		var text := " ".join(words)
		if topic == "Keys":
			_check("I / E" in text and "Y/A/S/D" in text and "J plays" in text and "U/2/3" in text, "rebound keys in controls and disclosure")
		elif topic == "Your turn":
			_check("I or E" in text and "press J" in text, "rebound turn and confirm in prose")
		else:
			_check("U/2/3" in text, "rebound weapon in firing arcs")
	Bindings.reset_all()
