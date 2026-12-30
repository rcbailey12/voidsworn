extends SceneTree
## Exercise the campaign controls with real viewport input, including the last
## card in a scrolling fleet. No renderer or installed ship models required.

const Campaign := preload("res://campaign/campaign.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const Chip := preload("res://ui/campaign/explain_chip.gd")
const Strip := preload("res://ui/campaign/fleet_card_strip.gd")
const RefitPick := preload("res://ui/campaign/refit_pick.gd")
const Bindings := preload("res://ui/theme/key_bindings.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const Scale := preload("res://ui/ui_scale.gd")

class TestUI extends UI:
	func _map() -> Control: return Control.new()

class UiEar extends Node:
	var heard: Array = []
	func play(n: String, _o := {}) -> void:
		heard.append(n)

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
	_check(float(c.RUN["credits"]) == before, "click through the chip selects the choice and takes nothing yet")
	await _key(KEY_ENTER)
	await _key(KEY_ENTER)
	_check(float(c.RUN["credits"]) == before + 40, "Enter takes the choice exactly once")
	motion.position = Vector2.ZERO
	root.push_input(motion, true)


func _nodes(script: Script) -> Array:
	return ui.modal_box.find_children("*", "Control", true, false).filter(func(n): return n.get_script() == script)


func _refit_state() -> String:
	return str(c.RUN) + c.save_text() + str(c.rng.rng_s)


func _finish_deal() -> void:
	var deal: Node = ui.modal_box.find_child("T3Deal", true, false)
	if deal != null and deal.has_method("finish"):
		deal.call("finish")
		await process_frame


func _move_mouse(pos: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = pos
	root.push_input(motion, true)
	await _settle()


func _click_at(pos: Vector2) -> void:
	for down: bool in [true, false]:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = down
		click.position = pos
		root.push_input(click, true)
	await process_frame


func _open_refit_modal(opts: Array, fleet_size: int, inventory: Array) -> RefitPick:
	c.RUN["fleet"] = []
	for i in fleet_size:
		c.RUN["fleet"].append(c.newShip("penitent"))
	c.ensureFlagship()
	c.RUN["inventory"] = inventory.duplicate()
	ui._reward_target = ""
	c.W["modOffer"] = opts.duplicate()
	c.W["relicChoice"] = ["compass"]
	var acts: Array = []
	for opt in opts:
		acts.append(["takeMod", str(opt), 1])
	c.show_page("battle", {}, [])
	c.show_modal("mod", {"opts": opts.duplicate()}, acts)
	await _settle()
	await _finish_deal()
	var picks := _nodes(RefitPick)
	return picks[0] as RefitPick if picks.size() == 1 else null


func _refits() -> void:
	var ear := UiEar.new()
	root.add_child(ear)
	var old_sound: Node = Kit.sound
	Kit.sound = ear
	await _move_mouse(Vector2.ZERO)

	c.RUN["fleet"] = []
	for i in 10:
		c.RUN["fleet"].append(c.newShip("penitent"))
	c.ensureFlagship()
	var last: Dictionary = c.RUN["fleet"].back()
	last["name"] = "Sunward Martyr of the Ninth Pyre"
	last["hp"] -= 10
	c.RUN["inventory"] = ["auspex"]
	ui._reward_target = ""
	var opts := ["prow", "cogitator"]
	c.W["modOffer"] = opts
	c.W["relicChoice"] = ["compass"]
	ear.heard.clear()
	c.show_page("battle", {}, [])
	c.show_modal("mod", {"opts": opts}, [["takeMod", "prow", 1], ["takeMod", "cogitator", 1]])
	var snapshot := _refit_state()
	await _settle()
	await _finish_deal()
	var strips := _nodes(Strip)
	var picks := _nodes(RefitPick)
	_check(strips.size() == 1 and picks.size() == 1 and picks[0].cards.size() == 2, "two refit cards and one fleet row over battle")
	if strips.is_empty() or picks.is_empty():
		Kit.sound = old_sound
		ear.free()
		return
	var strip := strips[0] as Strip
	var pick := picks[0] as RefitPick
	_check(ear.heard.is_empty(), "opening a multi-refit modal plays no cue (%s)" % str(ear.heard))
	_check(str(pick.fit.get_meta("kit_sound", "")) == "tab", "blank Fit starts in tab cue role")

	ear.heard.clear()
	pick.fit.pressed.emit()
	_check(c.modal_d != null and c.modal_d["kind"] == "mod" and pick.module == "prow", "nothing is picked yet, so the first press only selects")
	_check(ear.heard == ["ui_select"], "first blank Fit press voices ui_select once (%s)" % str(ear.heard))
	_check(str(pick.fit.get_meta("kit_sound", "")) == "relic", "selecting a refit switches Fit to socket cue role")
	_check(snapshot == _refit_state(), "blank Fit preview leaves run, save and RNG untouched")

	var card2: Control = pick.cards["cogitator"]
	var card2_center := card2.get_global_rect().get_center()
	ear.heard.clear()
	await _move_mouse(card2_center)
	_check(ear.heard.count("ui_hover") == 1 and ear.heard.count("ui_select") == 0 and pick.module == "prow",
		"hovering another refit card counts ui_hover separately without selecting (%s)" % str(ear.heard))
	await _click_at(card2_center)
	_check(pick.module == "cogitator" and ear.heard.count("ui_hover") == 1 and ear.heard.count("ui_select") == 1 and ear.heard.size() == 2,
		"mouse click on changed refit adds one ui_select beside hover (%s)" % str(ear.heard))
	ear.heard.clear()
	await _click_at(card2_center)
	_check(pick.module == "cogitator" and ear.heard.is_empty(), "repeated mouse click on same refit adds zero cues (%s)" % str(ear.heard))
	await _move_mouse(Vector2.ZERO)

	var card1: Control = pick.cards["prow"]
	ear.heard.clear()
	card1.grab_focus()
	await process_frame
	_check(pick.module == "prow" and ear.heard == ["ui_select"], "focusing another refit card voices ui_select once (%s)" % str(ear.heard))
	pick.keep.grab_focus()
	await process_frame
	ear.heard.clear()
	card1.grab_focus()
	await process_frame
	_check(pick.module == "prow" and ear.heard.is_empty(), "refocusing the already picked refit adds zero cues (%s)" % str(ear.heard))

	var asks := func() -> Array: return ui.modal_box.find_children("*", "Button", true, false).filter(func(b): return b.has_meta("go_text") and b.is_visible_in_tree())
	_check(asks.call().size() == 2, "one Fit and Keep pair for every refit and ship (%d buttons)" % asks.call().size())
	strip.card_for(c.RUN["fleet"][0]["uid"]).grab_focus()
	for i in 9: await _key(KEY_TAB)
	_check(strip.card_for(last["uid"]).has_focus(), "Tab reaches ship ten")
	await _key(KEY_ENTER)
	await _settle()
	_check(c.modal_d != null and pick.target == last and strip.scroll_horizontal > 0, "Enter on a ship card picks that ship and fits nothing")
	_check(strip.pager.is_visible_in_tree(), "a fleet wider than the row says so")

	ear.heard.clear()
	await _key(KEY_2)
	_check(pick.module == "cogitator" and c.modal_d != null, "a digit selects its refit and takes nothing")
	_check(ear.heard == ["ui_select"], "digit 2 on changed refit voices ui_select once without ui_click (%s)" % str(ear.heard))
	ear.heard.clear()
	await _key(KEY_2)
	_check(pick.module == "cogitator" and ear.heard.is_empty(), "repeated digit 2 adds zero cues (%s)" % str(ear.heard))
	ear.heard.clear()
	await _key(KEY_1)
	_check(pick.module == "prow" and ear.heard == ["ui_select"], "digit 1 on changed refit voices ui_select once (%s)" % str(ear.heard))
	ear.heard.clear()
	await _key(KEY_1)
	_check(pick.module == "prow" and ear.heard.is_empty(), "repeated digit 1 adds zero cues (%s)" % str(ear.heard))

	var saved_size: Vector2i = root.size
	ear.heard.clear()
	root.size = saved_size - Vector2i(32, 0)
	ui._rescale()
	ui._dirty = true
	await _settle()
	await _finish_deal()
	_check(ear.heard.is_empty(), "resize rebuild plays no cue (%s)" % str(ear.heard))
	picks = _nodes(RefitPick)
	strips = _nodes(Strip)
	_check(picks.size() == 1 and strips.size() == 1, "resize rebuild keeps one refit picker and strip")
	if not picks.is_empty() and not strips.is_empty():
		pick = picks[0] as RefitPick
		strip = strips[0] as Strip
		_check(pick.module == "prow" and pick.target == last, "resize rebuild preserves picked refit and target ship")
		_check(str(pick.fit.get_meta("kit_sound", "")) == "relic", "resize rebuild preserves socket cue role on Fit")
		ear.heard.clear()
		await _key(KEY_1)
		_check(ear.heard.is_empty(), "re-picking preserved refit after resize adds zero cues (%s)" % str(ear.heard))
	ear.heard.clear()
	root.size = saved_size
	ui._rescale()
	ui._dirty = true
	await _settle()
	await _finish_deal()
	_check(ear.heard.is_empty(), "restoring size after resize plays no cue (%s)" % str(ear.heard))
	picks = _nodes(RefitPick)
	strips = _nodes(Strip)
	if picks.is_empty() or strips.is_empty():
		Kit.sound = old_sound
		ear.free()
		return
	pick = picks[0] as RefitPick
	strip = strips[0] as Strip

	var card: Control = pick.cards["prow"]
	var delta := ""
	for value in card.find_children("*", "Label", true, false):
		if value.has_meta("offer_delta") and value.get_meta("offer_delta") == "max_hull":
			delta = value.text
	var dialog := ui.modal_box.find_child("CampaignDialog", true, false) as Control
	_check(root.get_visible_rect().encloses(dialog.get_global_rect()), "reward fits the viewport")
	_check(card.size.x <= ui._modal_scroll.size.x, "wide row fits the scroll area")
	_check(snapshot == _refit_state(), "previews leave run, save and RNG untouched")
	var target_card := strip.card_for(last["uid"])
	_check(target_card.is_visible_in_tree() and pick.fit.get_meta("go_text", "").begins_with("Fit on ") and pick.fit.get_meta("go_key", "") == "Enter",
		"the one Fit button names its ship and shows Enter (%s)" % pick.fit.get_meta("go_text", ""))
	var old := float(c.derive(last)["maxHp"])
	ear.heard.clear()
	await _key(KEY_ENTER)
	await _settle()
	_check(ear.heard == ["ui_relic_socket"], "Enter fit voices ui_relic_socket once (%s)" % str(ear.heard))
	var others_untouched := true
	for idx in c.RUN["fleet"].size() - 1:
		var other_ship: Dictionary = c.RUN["fleet"][idx]
		if not (other_ship["mods"] as Array).is_empty():
			others_untouched = false
	_check(last["mods"] == ["prow"] and others_untouched and c.RUN["inventory"] == ["auspex"], "Enter fits only the chosen ship and leaves the hold alone")
	_check(delta == "+" + c.hull_text(float(c.derive(last)["maxHp"]) - old), "inline hull delta equals actual fit")

	await _refit_extra_paths(ear)
	await _move_mouse(Vector2.ZERO)
	Kit.sound = old_sound
	ear.free()


func _refit_extra_paths(ear: UiEar) -> void:
	# Blank resize, Enter on blank modal, then second press on Fit footer commits once.
	ear.heard.clear()
	var pick: RefitPick = await _open_refit_modal(["prow", "cogitator"], 2, ["auspex"])
	_check(pick != null and ear.heard.is_empty(), "second reward modal opens silently (%s)" % str(ear.heard))
	if pick == null: return
	var s0: Dictionary = c.RUN["fleet"][0]
	var s1: Dictionary = c.RUN["fleet"][1]
	var snap := _refit_state()
	ear.heard.clear()
	ui._dirty = true
	await _settle()
	await _finish_deal()
	var rebuilt := _nodes(RefitPick)
	_check(rebuilt.size() == 1 and ear.heard.is_empty(), "blank rebuild stays silent (%s)" % str(ear.heard))
	if rebuilt.is_empty(): return
	pick = rebuilt[0] as RefitPick
	_check(pick.module == "" and str(pick.fit.get_meta("kit_sound", "")) == "tab", "blank rebuild keeps blank Fit in tab role")
	ear.heard.clear()
	await _key(KEY_ENTER)
	_check(c.modal_d != null and c.modal_d["kind"] == "mod" and pick.module == "prow", "Enter on blank modal selects first refit with no grant")
	_check(ear.heard == ["ui_select"], "Enter on blank modal voices ui_select once (%s)" % str(ear.heard))
	_check(snap == _refit_state(), "Enter blank preview leaves run, save and RNG untouched")
	ear.heard.clear()
	pick.fit.pressed.emit()
	await _settle()
	_check(ear.heard == ["ui_relic_socket"], "second press on Fit voices ui_relic_socket once (%s)" % str(ear.heard))
	_check(s0["mods"] == ["prow"] and (s1["mods"] as Array).is_empty() and c.RUN["inventory"] == ["auspex"],
		"second press on Fit modifies only the selected hull and keeps hold intact")

	# Space on blank modal selects once, then second Space fits once.
	ear.heard.clear()
	pick = await _open_refit_modal(["prow", "cogitator"], 2, ["auspex"])
	if pick == null: return
	s0 = c.RUN["fleet"][0]
	s1 = c.RUN["fleet"][1]
	snap = _refit_state()
	ear.heard.clear()
	await _key(KEY_SPACE)
	_check(c.modal_d != null and c.modal_d["kind"] == "mod" and pick.module == "prow", "Space on blank modal selects first refit with no grant")
	_check(ear.heard == ["ui_select"], "Space on blank modal voices ui_select once (%s)" % str(ear.heard))
	_check(snap == _refit_state(), "Space blank preview leaves run, save and RNG untouched")
	ear.heard.clear()
	await _key(KEY_SPACE)
	await _settle()
	_check(ear.heard == ["ui_relic_socket"], "second Space fits with one ui_relic_socket (%s)" % str(ear.heard))
	_check(s0["mods"] == ["prow"] and (s1["mods"] as Array).is_empty() and c.RUN["inventory"] == ["auspex"],
		"Space Fit modifies only the selected hull and keeps hold intact")

	# Normal reward Keep: H while blank does nothing, unfocused Enter selects once via handle_key, H stows with one ui_reward.
	ear.heard.clear()
	pick = await _open_refit_modal(["prow", "cogitator"], 2, ["auspex"])
	if pick == null: return
	s0 = c.RUN["fleet"][0]
	s1 = c.RUN["fleet"][1]
	snap = _refit_state()
	ear.heard.clear()
	await _key(KEY_H)
	_check(pick.module == "" and ear.heard.is_empty() and snap == _refit_state(),
		"H while blank stays silent and mutates nothing (%s)" % str(ear.heard))
	root.gui_release_focus()
	ear.heard.clear()
	await _key(KEY_ENTER)
	_check(pick.module == "prow" and ear.heard == ["ui_select"] and snap == _refit_state(),
		"unfocused Enter on blank modal voices ui_select once via handle_key (%s)" % str(ear.heard))
	ear.heard.clear()
	await _key(KEY_2)
	_check(pick.module == "cogitator" and ear.heard == ["ui_select"], "digit 2 selects cogitator before Keep (%s)" % str(ear.heard))
	ear.heard.clear()
	await _key(KEY_H)
	await _settle()
	_check(ear.heard == ["ui_reward"], "H Keep on normal reward voices ui_reward once (%s)" % str(ear.heard))
	_check((s0["mods"] as Array).is_empty() and (s1["mods"] as Array).is_empty() and c.RUN["inventory"] == ["auspex", "cogitator"],
		"H Keep leaves hulls untouched and appends to actual inventory")

	# Blocked refit: selecting voices ui_select once, Fit stays disabled, Enter keeps with one ui_reward.
	ear.heard.clear()
	pick = await _open_refit_modal(["prow", "hangar"], 2, ["auspex"])
	if pick == null: return
	s0 = c.RUN["fleet"][0]
	s1 = c.RUN["fleet"][1]
	snap = _refit_state()
	ear.heard.clear()
	await _key(KEY_2)
	_check(pick.module == "hangar" and pick.fit.disabled and not pick.keep.disabled and not pick.why.text.is_empty(),
		"blocked refit disables Fit and explains why")
	_check(ear.heard == ["ui_select"] and snap == _refit_state(),
		"selecting a blocked refit voices ui_select once with no mutation (%s)" % str(ear.heard))
	ear.heard.clear()
	await _key(KEY_2)
	_check(ear.heard.is_empty(), "repeating blocked refit digit adds zero cues (%s)" % str(ear.heard))
	ear.heard.clear()
	await _key(KEY_ENTER)
	await _settle()
	_check(ear.heard == ["ui_reward"], "Enter on blocked refit routes to Keep with one ui_reward (%s)" % str(ear.heard))
	_check((s0["mods"] as Array).is_empty() and (s1["mods"] as Array).is_empty() and c.RUN["inventory"] == ["auspex", "hangar"],
		"blocked Enter modifies no hull and stows refit in inventory")

	# Bought singleton refit: silent open, socket role immediately, repeat silent, Enter fits once and removes bought copy.
	c.RUN["fleet"] = [c.newShip("penitent"), c.newShip("penitent")]
	c.ensureFlagship()
	s0 = c.RUN["fleet"][0]
	s1 = c.RUN["fleet"][1]
	c.RUN["inventory"] = ["auspex", "prow"]
	ui._reward_target = ""
	var yard := {"id": "SY-5187", "type": "shipyard", "stock": {"hulls": ["penitent"], "mods": ["prow"], "sold": [0], "cap": []}}
	c.yard_node = yard
	c.RUN["boughtRefit"] = {"yard": yard["id"], "module": "prow", "index": 1}
	ear.heard.clear()
	c.show_page("battle", {}, [])
	c._bought_refit_card()
	await _settle()
	await _finish_deal()
	var bought_picks := _nodes(RefitPick)
	_check(bought_picks.size() == 1 and ear.heard.is_empty(), "bought singleton opens silently without chime (%s)" % str(ear.heard))
	if bought_picks.is_empty(): return
	pick = bought_picks[0] as RefitPick
	_check(pick.bought and pick.module == "prow" and str(pick.fit.get_meta("kit_sound", "")) == "relic",
		"bought singleton preselects its refit with socket cue role")
	ear.heard.clear()
	await _key(KEY_1)
	_check(ear.heard.is_empty(), "re-picking bought singleton adds zero cues (%s)" % str(ear.heard))
	pick.fit.grab_focus()
	await process_frame
	ear.heard.clear()
	await _key(KEY_ENTER)
	await _settle()
	_check(ear.heard == ["ui_relic_socket"], "Enter on focused bought Fit voices ui_relic_socket once (%s)" % str(ear.heard))
	_check(s0["mods"] == ["prow"] and (s1["mods"] as Array).is_empty() and c.RUN["inventory"] == ["auspex"],
		"bought Fit modifies only selected hull and consumes only the bought inventory copy")
	c.RUN.erase("inYard")
	c.yard_node = null

	# Retained old card calling pick_refit on a different modal neither changes the pick nor plays a cue.
	ear.heard.clear()
	var stale_pick: RefitPick = await _open_refit_modal(["prow", "cogitator"], 2, ["auspex"])
	if stale_pick == null: return
	var stale_card: Control = stale_pick.cards["cogitator"]
	var stale_parent: Node = stale_pick.get_parent()
	stale_parent.remove_child(stale_pick)
	stale_pick.visible = false
	root.add_child(stale_pick)
	ear.heard.clear()
	var live_pick: RefitPick = await _open_refit_modal(["prow", "cogitator"], 2, ["auspex"])
	if live_pick == null:
		stale_pick.free()
		return
	var live_s0: Dictionary = c.RUN["fleet"][0]
	var live_s1: Dictionary = c.RUN["fleet"][1]
	ear.heard.clear()
	stale_card.chosen.emit()
	stale_pick.pick_refit(1)
	stale_pick.confirm()
	_check(stale_pick.module == "" and live_pick.module == "" and ear.heard.is_empty(),
		"retained old card on a different modal neither changes the pick nor plays a cue (%s)" % str(ear.heard))
	_check(not is_same(ui._pick_kept[1], stale_pick.md), "stale modal card does not overwrite ui._pick_kept")
	root.remove_child(stale_pick)
	stale_card.chosen.emit()
	_check(stale_pick.module == "" and live_pick.module == "" and ear.heard.is_empty(),
		"detached old card neither changes the pick nor plays a cue (%s)" % str(ear.heard))
	stale_pick.free()
	ear.heard.clear()
	live_pick.pick_refit(-1)
	live_pick.pick_refit(live_pick.opts.size())
	_check(live_pick.module == "" and ear.heard.is_empty(),
		"out-of-range refit indices neither select nor play a cue (%s)" % str(ear.heard))

	# Absent Kit.sound: blank Fit, preview switch, and actual Fit still work cleanly.
	Kit.sound = null
	live_pick.fit.pressed.emit()
	_check(c.modal_d != null and c.modal_d["kind"] == "mod" and live_pick.module == "prow",
		"blank Fit still selects cleanly with Kit.sound null")
	await _key(KEY_2)
	_check(live_pick.module == "cogitator" and c.modal_d != null,
		"digit preview still switches cleanly with Kit.sound null")
	await _key(KEY_ENTER)
	await _settle()
	_check(live_s0["mods"] == ["cogitator"] and (live_s1["mods"] as Array).is_empty() and c.RUN["inventory"] == ["auspex"],
		"actual Fit still commits cleanly with Kit.sound null")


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
			_check("I / E" in text and "Y/A/S/D" in text and "J or Space plays" in text and "U/2/3" in text, "rebound keys in controls and disclosure")
		elif topic == "Your turn":
			_check("I or E" in text and "press J" in text, "rebound turn and confirm in prose")
		else:
			_check("U/2/3" in text, "rebound weapon in firing arcs")
	Bindings.reset_all()
