extends "res://ui/campaign/test/wreck_ledger_1402_test.gd"
## Issue 4783. Exercise the real victory dialog, including its scroll, focus and campaign actions.
const Keel = preload("res://ui/battle/icons/keel_icons.gd")
const Scale = preload("res://ui/ui_scale.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const PlayerPath = preload("res://main/player_path.gd")


func _init() -> void:
	preload("res://tools/ci/check_guard.gd").arm(self, "wreck_hex_4783_check")


func wrecks(count: int) -> Array:
	var out := []
	for i in count:
		out.append({"name": "Cinder Tooth %d" % (i + 1), "tpl": "c_reaver", "fac": "hullbreakers",
			"cp": 2, "cause": "blast", "wk": ["gauss"]})
	return out


func state() -> Array:
	return [JSON.stringify(C.RUN), JSON.stringify(C.META)]


func open_card(count: int, fac := "hullbreakers", blocked := false) -> Array:
	if not setup():
		check(false, "campaign fixture loads")
		return []
	C.RUN["fac"] = fac
	if fac == "chorus": C.RUN["bio"] = 77
	if count == 11:
		for i in 5:
			var ship: Dictionary = C.newShip("penitent")
			ship["name"] = "Vigil %d" % (i + 1)
			C.RUN["fleet"].append(ship)
	C.RUN["cpCap"] = C.fleetCP() + 2
	victory(count)
	# Real actions for a mixed salvage batch. Leave the raw tow on the wreck when the cap falls.
	for i in count:
		var y: Dictionary = C.W["wrecks"][i]["yield"]
		y["mod"] = "cogitator" if i % 4 == 0 else null
		y["tow"] = fac == "hullbreakers" and i % 4 <= 1
	if blocked: C.RUN["cpCap"] = C.fleetCP()
	C.victoryCard()
	# A disabled prize must leave a readable wreck, even if there are no remaining choices.
	if count >= 4: ui._find(C.modal_d["acts"], "takeSalvage", "3:cred")[2] = 0
	var before := state()
	await frames()
	check(ledger() != null and state() == before, "opening the card with %d wrecks leaves run and meta alone" % count)
	return before


func check_rim(list: Control, at: int) -> void:
	var lit := []
	for b in list.get_children():
		if b.rim.default_color == T3.colour(&"act"): lit.append(b.get_index())
	check(lit == [at] and ledger().selected == at, "only wreck %d has an ember rim" % (at + 1))


func check_prize(l, b, i: int) -> void:
	var w: Dictionary = l.wrecks[i]
	var tip: String = b.tooltip_text
	var match_tip := tip.contains(w.name) and tip.contains(C.clsName(C.HULLS[w.tpl].cls))
	for prize in l.offers(i):
		if prize != "": match_tip = match_tip and tip.contains(prize)
	check(match_tip and not tip.contains("\u00b7"), "wreck %d hover gives its class and every offer" % (i + 1))
	var mark: Control = b.find_child("Prize", true, false)
	var kinds: Array = l.options(i)
	if "mod" in kinds or "tow" in kinds or kinds.is_empty():
		var icon := "refit" if "mod" in kinds else ("crate" if "tow" in kinds else "lock")
		check(mark is TextureRect and mark.texture == Keel.glyph(icon), "wreck %d shows %s" % [i + 1, icon])
	else:
		var currency := "bio_cost" if C._is_chorus() else "credit_cost"
		var glyph: TextureRect = b.find_child("PillIcon", true, false)
		var figure: Label = b.find_child("PillFigure", true, false)
		check(glyph != null and glyph.texture == Keel.glyph(currency, true) and figure != null
			and figure.text == C.numstr(w["yield"]["cred"]), "wreck %d shows only the purse and payout" % (i + 1))
		if mark is PanelContainer:
			var bounds := mark.get_global_rect()
			var corner: Vector2 = bounds.position - b.get_global_rect().position
			check(Geometry2D.is_point_in_polygon(corner, b.focus_ring.points),
				"payout clears the sloping focus ring at scale %.2f" % ui.k)


func check_list(count: int) -> void:
	var before := await open_card(count)
	var l := ledger()
	var list := l.find_child("WreckList", true, false)
	check(list is HFlowContainer and list.get_child_count() == count, "flow contains all %d wrecks" % count)
	if not list is HFlowContainer or list.get_child_count() != count: return
	var side := Kit.px(96, ui.k)
	var step := side + Kit.px(12, ui.k)
	for i in count:
		var b = list.get_child(i)
		var pos: Vector2 = b.position
		check(b.size == Vector2.ONE * side and pos.y == floori(i / 3.0) * step
			and (i % 3 == 0 or pos.x == list.get_child(i - 1).position.x + step),
			"wreck %d is a 96 px hex in a three-wide flow with 12 px gaps" % (i + 1))
		b.mouse_entered.emit()
		check_prize(l, b, i)
		b.mouse_exited.emit()
		if i < 9:
			key(KEY_1 + i)
		else:
			await click(b)
		if ledger() != l or state() != before:
			check(false, "picking wreck %d only previews" % (i + 1))
			return
		check_rim(list, i)
		check(l.detail.find_child("WreckTitle", true, false).text == l.wrecks[i].name
			and l.detail.find_child("WreckChoices", true, false).get_child_count() == l.options(i).size(),
			"the detail names wreck %d and shows every choice" % (i + 1))
		if i == 3:
			check(l.confirm.disabled and l.said.text == "Nothing to salvage." and b.tooltip_text.contains("nothing to salvage")
				and not l.confirm_pick(), "an empty wreck explains why it cannot be taken")
	check(state() == before, "hover and selection leave the run and meta alone")
	if count != 11: return
	await frames()
	list.get_child(0).grab_focus()
	await frames()
	for i in 10: await push_key(KEY_TAB)
	var sc: ScrollContainer = ui._modal_scroll
	check(root.gui_get_focus_owner() == list.get_child(10) and list.get_child(10).focus_ring.visible
		and sc.get_global_rect().encloses(list.get_child(10).get_global_rect()),
		"Tab reaches the last hex inside the scroll window")
	key(KEY_1)
	await frames()
	check(l.dest_cards.size() == 7 and l.confirm.has_focus(), "six ships and the hold are available after rebuilding the detail")
	for card in l.dest_cards.values():
		check(card.position.x >= 0 and card.get_rect().end.x <= card.get_parent().size.x, "destination fits its row")
	for i in 7:
		key(KEY_F)
		check(l.dest == l.dest_cards.keys()[(i + 1) % 7], "F cycles through all destinations")
	check(state() == before, "Tab and F leave the run and meta alone")


func check_keys() -> void:
	var before := await open_card(3)
	var l := ledger()
	var list := l.find_child("WreckList", true, false)
	if not list is HFlowContainer: return
	ui.render()
	await frames()
	l = ledger()
	list = l.find_child("WreckList", true, false)
	check(l.confirm.has_focus() and state() == before, "a rebuilt victory card focuses the live confirm")
	for i in [1, 0, 1, 1, 0]:
		var b = list.get_child(i)
		await click(b)
		if ledger() != l or state() != before:
			check(false, "a hex click only previews the wreck")
			return
		check(not b.disabled and l.selected == i, "the press lock clears for another pick")
		check_rim(list, i)
	check(l.options(0) == ["mod", "cred", "tow"], "the best mark leaves all three prizes available")
	await push_key(KEY_T)
	check(l.pick == "tow" and l.confirm.get_meta("go_text", "") == "Tow It Home", "T previews a tow at the cap")
	await push_key(KEY_R)
	check(l.pick == "mod" and l.confirm.get_meta("go_text", "") == "Keep in Hold", "R previews the hold")
	await push_key(KEY_F)
	check(l.confirm.get_meta("go_text", "") == "Fit on Bright Censure" and l.commit_act()[0] == "fitWreckRefit", "F previews a fit")
	await push_key(KEY_C)
	check(l.pick == "cred" and l.confirm.get_meta("go_text", "") == "Strip for Credits" and l.confirm.has_focus()
		and state() == before, "C previews credits and restores focus without spending")
	var expected: float = C.RUN.credits + l.wrecks[0]["yield"].cred
	await push_key(KEY_ENTER)
	check(C.RUN.credits == expected and ledger() == null, "Enter pays the selected credits once")


func check_cap_and_chorus() -> void:
	var before := await open_card(3, "hullbreakers", true)
	var l := ledger()
	key(KEY_2)
	var b = l.find_child("WreckList", true, false).get_child(1)
	check_prize(l, b, 1)
	check(l.wrecks[1]["yield"].tow and not b.tooltip_text.to_lower().contains("tow") and not l.choose("tow")
		and l.detail.find_child("TowBlocked", true, false) != null and state() == before, "no tow mark or offer over the cap")
	before = await open_card(3, "chorus")
	l = ui._wreck_ledger
	l.select(2)
	l.choose("cred")
	b = l.find_child("WreckList", true, false).get_child(2)
	check_prize(l, b, 2)
	check(b.tooltip_text.contains("biomass") and l.confirm.get_meta("go_text", "") == "Digest for Biomass"
		and state() == before, "Chorus previews biomass")
	var expected: float = C.RUN.bio + l.wrecks[2]["yield"].cred
	check(PlayerPath.press_act(ui, "takeSalvage", "2:cred") and C.RUN.bio == expected, "player path can take the shown biomass")


func check_double_click() -> void:
	var before := await open_card(3)
	var l := ledger()
	var b = l.find_child("WreckList", true, false).get_child(2)
	ui._modal_scroll.ensure_control_visible(b)
	await frames()
	var expected: float = C.RUN.credits + l.wrecks[2]["yield"].cred
	for target in [b, l.confirm]:
		var point: Vector2 = target.get_global_rect().get_center()
		for second in [false, true]:
			for down in [true, false]:
				var event := InputEventMouseButton.new()
				event.position = point
				event.button_index = MOUSE_BUTTON_LEFT
				event.pressed = down
				event.double_click = second and down
				root.push_input(event, true)
		if target == b:
			check(state() == before and l.selected == 2, "double-clicking a hex only previews")
			if state() != before: return
	await frames()
	check(C.RUN.credits == expected and ledger() == null, "double-clicking confirm pays once")


func run() -> void:
	for count in [1, 3, 4, 9, 11]:
		root.size = Vector2i(1920, 1080)
		await check_list(count)
	for size in [Vector2i(1920, 1080), Vector2i(2560, 1440)]:
		root.size = size
		for scale in [1.0, 1.15, 1.3]:
			if size.x == 1920 and scale == 1.0: continue
			Scale.set_player(scale)
			await check_list(11)
	Scale.set_player(1.0)
	await check_keys()
	await check_cap_and_chorus()
	await check_double_click()
	print("Wreck hexes: %d failures" % failures)
	quit(1 if failures else 0)
