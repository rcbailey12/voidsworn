extends SceneTree
## Refs #4825. Compare Dry Dock with campaign actions, stock and purchases on cloned runs.
## With a display, -- --proof DIR writes the preview and the purchased ship at native size.
const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const Offers := preload("res://ui/campaign/yard_offers.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Contrast := preload("res://ui/campaign/test/shipyard_wave2_check.gd")
const Picture := preload("res://tools/picture_provenance.gd")
const FLEETS := {"sunward": ["vex", "warden"], "hullbreakers": ["grax", "c_raider"], "glasswrights": ["vaelen", "i_wisp"],
	"eclipse": ["sekhmar", "d_scythe"], "chorus": ["matriarch", "b_drone"], "meridian": ["vorn", "h_picket"]}
const ACTIONS := ["buyFitMod", "buyMod", "equip", "lateBuy"]
const HD := Vector2i(1920, 1080)
var C := Campaign.new()
var ui := CampaignUI.new()
var yard: Yard
var fails := 0
var checks := 0
var sink := preload("res://scenes/battle/test/deck_feed_check.gd").ErrorSink.new()

func _init() -> void:
	Guard.arm(self, "yard_offers_check")
	OS.add_logger(sink)
	_run.call_deferred()

func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		if fails <= 15: print("FAIL " + what)

func _frames(n := 4) -> void:
	for i in n: await process_frame

func _run() -> void:
	check(C.load_tables() == "", "campaign tables")
	C.fixed_clock = true
	root.content_scale_size = Vector2i.ZERO
	root.size = HD
	root.add_child(ui)
	ui.C = C
	ui.use_3d_map = false
	ui.set_process(false)
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	var args := OS.get_cmdline_user_args()
	if "--proof" in args:
		await _proof(args[args.find("--proof") + 1])
	else:
		for fac: String in FLEETS:
			await _parity(fac)
			await _actions(fac)
			print("%s: %d checks, %d failures" % [fac, checks, fails])
		await _switches()
		await _retarget()
		await _hold_guards()
		await _double_click_hold()
		await _t9_checks()
		await _layouts()
	UiScale.set_player(1.0)
	ui.queue_free()
	await _frames()
	preload("res://render/static_caches.gd").clear_all()
	check(sink.errors.is_empty(), str(sink.errors.slice(0, 2)))
	print("Yard offers 4825: %s (%d assertions, %d failures)" % ["PASS" if fails == 0 else "FAIL", checks, fails])
	quit(int(fails != 0))

func _start(fac: String, kind := "stock") -> void:
	C.seed_rng(4821)
	var adm: String = FLEETS[fac][0]
	C.META.admirals[adm] = true
	C.newRun(adm, fac)
	C.RUN.fleet = [C.newShip(FLEETS[fac][1]), C.newShip(FLEETS[fac][1])]
	C.RUN.flagUid = C.RUN.fleet[0].uid
	C.RUN.credits = 0 if kind == "poor" else 900
	C.RUN.bio = C.RUN.credits
	C.RUN.sector = 3
	C.RUN.inventory = ["drive", "gyro", "drive"]
	C.RUN.relics = []
	C.RUN.lateCp = C.TB.LATE_SHOP.cpMax if kind == "limit" else 0
	C.RUN.cpCap += C.fleetCP() - C.commandCap()
	var stock := {"hulls": [] if kind == "warning" else ["warden"], "cap": [], "mods": ["prow", "hangar", "auspex"], "sold": [2],
		"late": {"relics": ["banner", "gunnery"], "bought": ["gunnery"], "cp": false}}
	if kind == "full": C.RUN.fleet[0].mods = ["gyro"]
	if kind == "long":
		C.RUN.inventory = []
		for i in 14: C.RUN.inventory.append("drive" if i in [0, 13] else "gyro")
	if kind == "all": stock.mods = C.MODULES.keys()
	C.modal_d = null
	C.shipyardScreen({"type": "shipyard", "id": "SY4821", "stock": stock})

func _render() -> void:
	ui._rescale()
	ui.render()
	yard = ui.page_box.get_children().filter(func(n): return n is Yard and not n.is_queued_for_deletion())[0]
	await _frames()

func _snapshot() -> String:
	return JSON.stringify([C.RUN, C.META, C.yard_node.stock, C.UID, C.rng.rng_s])

func _buttons(host: Node, enabled := false) -> Dictionary:
	var result := {}
	for b: Button in host.find_children("*", "Button", true, false):
		var act: String = b.get_meta("press_act", "")
		if act in ACTIONS and b.is_visible_in_tree() and not (enabled and b.disabled):
			result[act + "/" + b.get_meta("press_arg", "")] = b
	return result

func _words(host: Node) -> Array:
	return host.find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree()).map(func(l): return l.text)

func _pick(index: int) -> void:
	var hex := yard._offers.hexes[index]
	hex.mouse_entered.emit()
	hex.pressed.emit()
	hex.mouse_exited.emit()

func _parity(fac: String) -> void:
	for kind in ["stock", "full", "poor", "limit", "warning", "long", "all"]:
		_start(fac, kind)
		var before := _snapshot()
		await _render()
		var offers := yard._offers
		var tag := fac + " " + str(kind)
		var sale_count: int = yard.stock.mods.size()
		check(offers.name == "YardOffers" and offers.is_visible_in_tree(), tag + " Dry Dock")
		check(offers.hexes.size() == sale_count + C.RUN.inventory.size() + C.lateShopOffers().size(), tag + " all hexes including late market")
		check(offers.hexes[2].disabled and "Sold" in _words(offers.hexes[2].get_parent()), tag + " sold")
		var late_at: int = sale_count + C.RUN.inventory.size()
		check(offers.hexes[late_at + 1].disabled and "Sold" in _words(offers.hexes[late_at + 1].get_parent()), tag + " sold relic")
		if kind == "limit": check(offers.hexes[-1].disabled and "Limit" in _words(offers.hexes[-1].get_parent()), tag + " limit cp")
		check(C.RUN.fleet.all(func(ship): return not C.canFitModule(ship, "hangar")), tag + " no suitable ship")
		var actual := {}
		for i in offers.hexes.size():
			var hex := offers.hexes[i]
			if hex.disabled: continue
			_pick(i)
			actual.merge(_buttons(offers, true))
			var buttons := _buttons(offers)
			if i < sale_count + C.RUN.inventory.size():
				var held := i >= sale_count
				var index := i - sale_count if held else i
				var uid: String = yard.selected.uid
				var key := ("equip/" if held else "buyFitMod/") + "%d:%s" % [index, uid]
				var plan := yard._order_plan("refit" if held else "buyFitMod", uid, index)
				check(buttons.has(key) and buttons[key].text == "Equip", tag + " order " + key)
				check(plan.reason.is_empty() or plan.reason in _words(offers.detail), tag + " visible reason " + plan.reason)
				var changes: Array = plan.rows.filter(func(r): return r.stat_key != "refit_count" and not is_zero_approx(r.delta))
				changes.sort_custom(func(a, b): return absf(a.delta) > absf(b.delta))
				var distinct := []
				for row: Dictionary in changes:
					var label := yard._stat_name(row, plan).trim_suffix(" capacity")
					if not distinct.any(func(prior): return yard._stat_name(prior, plan).trim_suffix(" capacity") == label and prior.old == row.old and prior.new == row.new):
						distinct.append(row)
				changes = distinct
				var gauges := offers.detail.find_children("SmoothGauge*", "Panel", true, false)
				check(gauges.size() == mini(3, changes.size()), tag + " gauge count")
				for j in mini(gauges.size(), changes.size()):
					var r: Dictionary = changes[j]
					var row := gauges[j].get_parent()
					var delta: String = ("+" if r.delta > 0 else "") + yard._fmt(r.stat_key, r.delta)
					check(delta in _words(row) and yard._fmt(r.stat_key, r.new) in _words(row), tag + " projected " + r.stat_key)
					check(row.get_child(-1).get_meta("t3_pill_tone", "") == ("good" if r.is_better else "bad"), tag + " change tone")
				check((offers.detail.get_node_or_null("OfferCost") == null) == held, tag + " free hold, paid sale")
				if held:
					check("Hold" in _words(hex.get_parent()) and buttons.size() == 1, tag + " hold")
				else:
					var cost := _words(offers.detail.get_node("OfferCost"))
					check(("-" + C.numstr(plan.price)) in cost and C.numstr(C.RUN[plan.purse] - plan.price) in cost, tag + " delta and balance")
					check(("Biomass" if fac == "chorus" else "Credits") in cost, tag + " purse")
					check(buttons["buyMod/%d" % i].text == ("Store graft" if fac == "chorus" else "To hold"), tag + " stow")
				var mod_id: String = str(hex.get_meta("offer_hex", {}).get("mod", ""))
				if not C.canFitModule(yard.selected, mod_id):
					check(offers.detail.get_node_or_null("BlockedFace") != null and buttons[key].disabled and buttons[key].icon != null and not yard.diagram.has_proposal(), tag + " blocked face and lock " + mod_id)
					if not held and kind != "poor": check(not buttons["buyMod/%d" % i].disabled, tag + " To hold stays open " + mod_id)
				elif not buttons[key].disabled: check(buttons[key].icon == null, tag + " unlocked Equip has no lock " + mod_id)
			elif kind == "poor":
				var short_msg: String = "Not enough biomass." if fac == "chorus" else "Not enough credits."
				var detail_words: Array = _words(offers.detail)
				check(short_msg in detail_words and "Owned" not in detail_words and offers.detail.get_node_or_null("OfferCost") != null, tag + " late shortfall")
			check(_snapshot() == before, "%s open, hover and pick %d changed run or profile" % [tag, i])
		var wanted := {}
		for act: Array in C.page.acts:
			if act[0] not in ACTIONS or not act[2]: continue
			if act[0] == "buyFitMod" and act[1].get_slice(":", 1) != yard.selected.uid: continue
			wanted[act[0] + "/" + act[1]] = true
		for i in C.RUN.inventory.size():
			if C.canFitModule(yard.selected, C.RUN.inventory[i]):
				wanted["equip/%d:%s" % [i, yard.selected.uid]] = true
		check(actual.size() == wanted.size() and actual.has_all(wanted.keys()), "%s enabled %s vs campaign %s" % [tag, actual.keys(), wanted.keys()])
		var count: int = sale_count - yard.stock.sold.size() + C.lateShopOffers().filter(func(o): return not o.done and not o.get("full", false)).size()
		var title := "GROWTH BAY" if fac == "chorus" else "DRY DOCK"
		check(yard._tab_buttons.drydock.text == "%s (%d)" % [title, count], tag + " tab counts unsold stock and late offers")
		yard._set_tab("broker")
		check(not offers.is_visible_in_tree(), tag + " hidden off Dry Dock")
		check(_snapshot() == before, tag + " read only")
		await _frames(1)

# Rebuild from deep copies, including the yard outside RUN. Buy-to-hold opens the same receipt on both paths.
func _actions(fac: String) -> void:
	for spec in [["buyFitMod", 0, "stock"], ["buyMod", 1, "stock"], ["equip", 13, "long"],
			["lateBuy", "relic:banner", "stock"], ["lateBuy", "cp", "stock"], ["lateBuy", "cp", "warning"]]:
		_start(fac, spec[2])
		var original: Array = [C.RUN, C.META, C.yard_node].duplicate(true)
		var tag := "%s %s" % [fac, spec]
		var expected := ""
		for dock in [false, true]:
			C.RUN = original[0].duplicate(true)
			C.META = original[1].duplicate(true)
			C.modal_d = null
			C.shipyardScreen(original[2].duplicate(true))
			await _render()
			var key: String = spec[0] + "/" + str(spec[1])
			if spec[0] in ["buyFitMod", "equip"]: key += ":" + str(yard.selected.uid)
			var before := _snapshot()
			var funds: float = C.RUN[C.hullKey()]
			var arg := key.trim_prefix(spec[0] + "/")
			if dock:
				var i: int = yard._offers.hexes.size() - (1 if spec[1] == "cp" else 3) if spec[0] == "lateBuy" else spec[1] + (3 if spec[0] == "equip" else 0)
				if i < 0 or i >= yard._offers.hexes.size(): check(false, tag + " missing offer"); continue
				_pick(i)
				var order: Button = _buttons(yard._offers, true).get(key)
				check(order != null, tag + " enabled " + key)
				if order == null: continue
				var verb := "Grow" if fac == "chorus" else "Buy"
				var price := ""
				if spec[0] == "lateBuy":
					var offer: Dictionary = C.lateShopOffers().filter(func(o): return o.id == arg)[0]
					price = yard._price({"cost": offer.cost, "currency": C.hullKey()})
					check(order.text == T3.title_case(verb + " for " + price), tag + " exact buy words")
				order.grab_focus()
				order.pressed.emit()
				order.pressed.emit()
				if spec[2] == "warning":
					check(_snapshot() == before and C.page.get("confirmLateCp", false), tag + " first press only arms confirm")
					await _render()
					var confirm: Button = _buttons(yard._offers, true).get(key)
					var warning: String = C.lateShopOffers().back().warning
					check(confirm != null and not warning.is_empty() and warning in _words(yard._offers), tag + " warning stays with confirm")
					if confirm == null: continue
					check(confirm.text == T3.title_case(verb + " anyway for " + price), tag + " exact confirm words")
					confirm.pressed.emit()
			elif spec[0] == "buyMod":
				C.ACT_buyMod(arg, true)
			else:
				C.act(spec[0], arg)
				if spec[2] == "warning": C.act("lateBuy", "cp")
			if spec[0] == "buyMod":
				check(C.modal_d != null and C.modal_d.kind == "bought_refit", tag + " receipt")
				C.act("keepBoughtRefit")
			if spec[0] == "equip":
				check(C.RUN[C.hullKey()] == funds and C.RUN.inventory.size() == 13 and C.RUN.inventory[0] == "drive" and C.RUN.inventory[-1] == "gyro", tag + " free fit from slot 13")
			else:
				check(C.RUN[C.hullKey()] < funds, tag + " payment")
			var result := JSON.stringify([C.RUN.credits, C.RUN.bio, C.RUN.fleet, C.RUN.inventory, C.RUN.relics, C.RUN.cpCap, C.yard_node.stock])
			if dock:
				check(result == expected, tag + " byte parity after press")
				await _render()
				var focus := root.gui_get_focus_owner()
				check(focus is Button and not focus.disabled and yard._offers.is_ancestor_of(focus) and focus.is_visible_in_tree(), tag + " focus restored")
				if spec[0] in ["buyFitMod", "buyMod", "equip"]:
					await create_timer(0.35).timeout
					check(focus is Button and focus.has_meta("offer_hex") and _real_stats(), tag + " post-buy focus keeps real ship stats")
			else: expected = result

func _real_stats() -> bool:
	return yard._offers.picked == null and yard._preview_key.is_empty() and yard._inspected == null \
		and not yard.diagram.has_proposal() and not yard._offers.stripes.visible and not yard._funds_row.visible \
		and yard._tracks.values().all(func(t): return t.col.get_meta("track_state", "") == "rest" and not t.mark.visible and t.now.text == t.rest)

func _switches() -> void:
	for fac in ["sunward", "chorus"]:
		_start(fac)
		C.yard_node.stock.sold = [0, 1, 2]
		C.yard_node.stock.erase("late")
		C.shipyardScreen(C.yard_node)
		await _render()
		check(yard._tab_buttons.drydock.text == ("GROWTH BAY" if fac == "chorus" else "DRY DOCK"), fac + " no count when only held refits remain")
	_start("sunward", "long")
	await _render()
	ui._yard_state.tab = "market"
	ui._yard_state.bay3d = true
	await _render()
	check(yard._active_tab == "drydock" and yard._stage.visible and yard._tab_buttons.keys() == ["drydock", "broker"], "old page state opens Dry Dock with two tabs")
	yard._set_tab("broker")
	await _frames()
	check(is_instance_valid(yard.market_scroll) and yard.market_scroll == ui._page_scroll and yard.market_scroll.is_visible_in_tree()
		and yard.market_scroll.is_ancestor_of(yard._broker_box), "Hull Broker owns the campaign scroll")
	yard._set_tab("market")
	await _frames()
	check(yard._active_tab == "drydock" and yard._offers.is_visible_in_tree() and yard._insp_outer_scroll.scroll_vertical > 0
		and yard._insp_outer_scroll.get_global_rect().grow(1).encloses(yard._offers.scroll.get_global_rect()), "legacy market route reveals offers")
	_start("sunward")
	C.RUN.fleet[0] = C.newShip("penitent")
	C.RUN.flagUid = C.RUN.fleet[0].uid
	C.yard_node.stock.mods[1] = "loaders"
	C.shipyardScreen(C.yard_node)
	await _render()
	for i in [0, 1]:
		var b := yard._offers.hexes[i]
		b.grab_focus()
		_pick(i)
		var gauges := yard._offers.detail.find_children("SmoothGauge*", "Panel", true, false)
		check(gauges.size() == (2 if i == 0 else 1), "Fore Plating and Battery Loaders show each change once " + str(i))
		for open in [true, false]:
			yard._full_specs_btn.grab_focus()
			yard._full_specs_btn.pressed.emit()
			await create_timer(0.3).timeout
			check(yard._full_specs_box.visible == open and yard._inspected == b and yard._offers.picked == b
				and yard._offers.detail.is_visible_in_tree(), "Full Specs keeps the picked preview " + str(open))
	for change in ["offer", "ship", "tab"]:
		_start("sunward", "warning")
		await _render()
		var cp := yard._offers.hexes.size() - 1
		_pick(cp)
		var order: Button = _buttons(yard._offers).get("lateBuy/cp")
		if order == null: check(false, "missing late offer"); continue
		order.pressed.emit()
		await _render()
		check(C.page.get("confirmLateCp", false), change + " starts armed")
		match change:
			"offer":
				_pick(0)
				_pick(cp)
			"ship": yard._fleet_scroll.card_for(C.RUN.fleet[1].uid).pressed.emit()
			"tab":
				yard._set_tab("broker")
				yard._set_tab("drydock")
		var fresh: Button = _buttons(yard._offers).get("lateBuy/cp")
		check(not C.page.has("confirmLateCp") and fresh != null and not fresh.text.to_lower().contains("anyway"), change + " clears Buy Anyway")
		var before := _snapshot()
		if fresh: fresh.pressed.emit()
		check(_snapshot() == before and C.page.get("confirmLateCp", false), change + " asks again before spending")


func _retarget() -> void:
	_start("sunward")
	await _render()
	var event := InputEventKey.new()
	event.keycode = KEY_1
	event.pressed = true
	root.push_input(event, true)
	var a: Dictionary = yard.selected
	var b: Dictionary = C.RUN.fleet[1]
	var before := _snapshot()
	var stale: Button = _buttons(yard._offers).get("buyFitMod/0:" + a.uid)
	check(stale != null, "1 picks the first offer")
	if stale == null: return
	yard._fleet_scroll.card_for(b.uid).pressed.emit()
	stale.pressed.emit()
	var fresh: Button = _buttons(yard._offers).get("buyFitMod/0:" + b.uid)
	check(fresh != null and _snapshot() == before, "Equip follows the new ship, never the old ship")
	if fresh == null: return
	check(yard._offers.stripes.visible and yard.diagram.has_proposal(), "Fore Plating previews on the diagram")
	yard.stock.sold.append(0)
	before = _snapshot()
	fresh.pressed.emit()
	check(_snapshot() == before, "sold while previewing")
	yard.stock.sold.pop_back()
	fresh.pressed.emit()
	check(b.mods == ["prow"] and a.mods.is_empty(), "only the newly selected ship receives the refit")
	await _render()
	check(yard.selected.uid == b.uid and C.modName("prow").to_lower() in yard._slot_view.get_parent().tooltip_text.to_lower()
		and C.MODULES.prow.d in yard._slot_view.get_parent().tooltip_text, "fitted name and rule")

func _move_pointer(point: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	root.push_input(motion, true)

func _pointer_click(point: Vector2, second := false) -> void:
	_move_pointer(point)
	for down in [true, false]:
		var click := InputEventMouseButton.new()
		click.position = point
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = down
		click.double_click = second and down
		root.push_input(click, true)

func _double_click_hold() -> void:
	_start("sunward")
	await _render()
	var before := _snapshot()
	var held := yard._offers.hexes[3]
	# The lower part of the second row becomes the Equip button when the grid folds.
	var point := held.get_global_rect().get_center() + Vector2.DOWN * held.size.y * 0.375
	_pointer_click(point)
	await _frames()
	var equip: Button = _buttons(yard._offers, true).get("equip/0:" + yard.selected.uid)
	check(yard._offers.picked == held and equip != null and equip.get_global_rect().has_point(point), "Equip moves under the second-row hold click")
	_pointer_click(point, true)
	check(_snapshot() == before and yard._offers.picked == held, "double-clicking a held refit only picks it")
	_pointer_click(point)
	check(yard.selected.mods == ["drive"] and C.RUN.inventory == ["gyro", "drive"], "an intentional click on Equip fits exactly once")
	_move_pointer(Vector2(2, 2))

func _hold_guards() -> void:
	_start("chorus", "long")
	C.RUN.fleet[0].mods = ["gyro"]
	C.shipyardScreen(C.yard_node)
	await _render()
	var before := _snapshot()
	root.notification(Node.NOTIFICATION_VP_MOUSE_ENTER)
	var hex := yard._offers.hexes[0]
	_pointer_click(hex.get_global_rect().get_center())
	check(yard._offers.picked == hex and before == _snapshot(), "a pointer click only picks")
	_pick(16)
	var first: Button = _buttons(yard._offers).get("equip/13:" + yard.selected.uid)
	check(first != null and first.disabled, "filled slot blocks hold fit")
	var target: Dictionary = C.RUN.fleet[1]
	yard._fleet_scroll.card_for(target.uid).pressed.emit()
	var equip: Button = _buttons(yard._offers, true).get("equip/13:" + target.uid)
	check(equip != null and before == _snapshot(), "hold fit retargets and unlocks on the other ship")
	if equip == null: return
	C.RUN.inventory[13] = "gyro"
	before = _snapshot()
	equip.pressed.emit()
	check(before == _snapshot(), "replaced hold slot refuses stale Equip")
	C.RUN.inventory[13] = "drive"
	equip.pressed.emit()
	check(target.mods == ["drive"] and C.RUN.inventory[-1] == "gyro", "only hold slot 13 fits the picked ship")
	_move_pointer(Vector2(2, 2))

func _t9_checks() -> void:
	ui._yard_state.erase("offer_focus")
	# Blocked fits: filled slot (hold + market) and incompatible hull keep neutral face, real blocker, lock, no proposal, open To hold.
	_start("sunward")
	C.RUN.fleet[0].mods = ["gyro"]; C.RUN.inventory = ["auspex"]
	C.yard_node.stock.mods = ["auspex", "hangar", "prow"]; C.yard_node.stock.sold = []
	C.shipyardScreen(C.yard_node); await _render()
	var offers := yard._offers
	for idx: int in [3, 0, 1]:
		_pick(idx)
		var mod_id: String = "hangar" if idx == 1 else "auspex"
		var bf: Control = offers.detail.get_node_or_null("BlockedFace") as Control
		var pills: Array = []
		if bf != null: pills = bf.find_children("T3Pill*", "PanelContainer", true, false)
		var btns: Dictionary = _buttons(offers)
		var equip: Button = btns.get(("equip/0:" if idx == 3 else "buyFitMod/%d:" % idx) + str(yard.selected.uid)) as Button
		var words: Array = _words(offers.detail)
		check(bf != null and not pills.is_empty() and pills.all(func(p): return p.get_meta("t3_pill_tone", &"") == &"neutral"), "T9 blocked neutral pills %d" % idx)
		check(C.fitBlock(yard.selected, mod_id) in words and offers.detail.find_children("SmoothGauge*", "Panel", true, false).is_empty(), "T9 blocker %d" % idx)
		check(equip != null and equip.disabled and equip.icon != null and not yard.diagram.has_proposal() and not offers.stripes.visible, "T9 lock no projection %d" % idx)
		if idx == 3: check("All weapons" in words and offers.detail.get_node_or_null("OfferCost") == null, "T9 hold auspex face")
		else: check(btns.has("buyMod/%d" % idx) and not (btns["buyMod/%d" % idx] as Button).disabled, "T9 To hold open %d" % idx)
	# Owned relic outside stock.bought (rich and poor, both currencies), sold, capped, genuine shortfall, number key + focus.
	for fac: String in ["sunward", "chorus"]:
		for poor: bool in [false, true]:
			_start(fac, "poor" if poor else "stock")
			C.RUN.inventory = []; C.RUN.relics = ["banner"]
			C.shipyardScreen(C.yard_node); await _render()
			offers = yard._offers
			var tag: String = "T9 %s %s" % [fac, "poor" if poor else "rich"]
			for kc: Key in [KEY_4, KEY_5]:
				var ev := InputEventKey.new(); ev.keycode = kc; ev.pressed = true; root.push_input(ev, true)
			var ow: Array = _words(offers.detail)
			check(offers.picked == offers.hexes[3] and root.gui_get_focus_owner() == offers.hexes[3], tag + " key 4 picks owned, key 5 skips sold")
			check("Owned" in _words(offers.hexes[3].get_parent()) and "Owned" in ow and offers.detail.get_node_or_null("OfferState") != null, tag + " owned mark")
			check(offers.detail.get_node_or_null("OfferCost") == null and _buttons(offers).is_empty() and not ow.any(func(w): return "Not enough" in str(w)), tag + " owned hides spend/buy")
			check(offers.hexes[4].disabled and "Sold" in _words(offers.hexes[4].get_parent()), tag + " sold relic")
			_pick(5)
			var cw: Array = _words(offers.detail)
			var short_msg: String = "Not enough biomass." if fac == "chorus" else "Not enough credits."
			check((short_msg in cw) == poor and "Owned" not in cw and offers.detail.get_node_or_null("OfferCost") != null, tag + " shortfall vs open")
	check(offers._late_state({"done": true, "full": false, "kind": "relic", "r": "banner", "ok": false}) == &"sold"
		and offers._late_state({"done": false, "full": true, "kind": "cp", "ok": false}) == &"limit", "T9 done/full priority")
	# Torpedo magazine reload gauge (2 -> 1), reversed pair (1 -> 2), zero endpoints, unchanged, and subpixel.
	_start("sunward")
	C.RUN.fleet[0] = C.newShip("harrow"); C.RUN.flagUid = C.RUN.fleet[0].uid
	C.yard_node.stock.mods = ["magazine", "prow", "auspex"]; C.yard_node.stock.sold = []
	C.shipyardScreen(C.yard_node); await _render(); _pick(0)
	var mag_gauges: Array = yard._offers.detail.find_children("SmoothGauge*", "Panel", true, false)
	var rel_list: Array = mag_gauges.filter(func(g): return int(g.get_meta("delta_gauge", {}).get("dir", 0)) == -1)
	check(mag_gauges.size() == 2 and rel_list.size() == 1, "T9 magazine reload and damage once each")
	var room := Rect2(2, 2, 76, 10)
	if rel_list.size() == 1:
		var rs: Dictionary = rel_list[0].get_meta("delta_gauge", {}); var rl: Dictionary = Offers.delta_gauge_layout(room, rs, 1.0)
		check(is_equal_approx(float(rs.old_frac), 1.0) and is_equal_approx(float(rs.new_frac), 0.5) and is_equal_approx(float(rs.common_frac), 0.5)
			and rs.tone == &"good" and bool(rl.has_arrow) and float(rl.tip_x) < float(rl.base_x) and is_equal_approx(float(rl.new_x), 40.0), "T9 magazine 2->1 left good")
	var before_rows: int = yard._offers.detail.get_child_count()
	yard._offers._change({"stat_key": "speed", "old": 3.0, "new": 3.0, "delta": 0.0, "is_better": true}, {"action": "refit", "ship": C.RUN.fleet[0]})
	check(yard._offers.detail.get_child_count() == before_rows, "T9 _change suppresses unchanged stat")
	var cases: Array = [[1.0, 2.0, false, 1, &"bad", 0.5, 1.0, 0.5], [0.0, 4.0, true, 1, &"good", 0.0, 1.0, 0.0],
		[4.0, 0.0, false, -1, &"bad", 1.0, 0.0, 0.0], [2.0, 2.0, true, 0, &"neutral", 1.0, 1.0, 1.0],
		[0.0, 0.0, true, 0, &"neutral", 0.0, 0.0, 0.0], [1000.0, 1001.0, true, 1, &"good", 1000.0 / 1001.0, 1.0, 1000.0 / 1001.0],
		[1000.0, 999.0, false, -1, &"bad", 1.0, 0.999, 0.999]]
	for c_row: Array in cases:
		var s: Dictionary = Offers.delta_gauge_spec(float(c_row[0]), float(c_row[1]), bool(c_row[2]))
		var l: Dictionary = Offers.delta_gauge_layout(room, s, 1.0)
		var d: int = int(c_row[3])
		check(int(s.dir) == d and s.tone == c_row[4] and float(s.axis) > 0.0 and is_finite(float(s.old_frac))
			and is_equal_approx(float(s.old_frac), float(c_row[5])) and is_equal_approx(float(s.new_frac), float(c_row[6]))
			and is_equal_approx(float(s.common_frac), float(c_row[7])) and bool(l.has_arrow) == (d != 0)
			and (d == 0 or (float(l.tip_x) > float(l.base_x) if d > 0 else float(l.tip_x) < float(l.base_x)))
			and (float(c_row[0]) < 1000.0 or (l.change as Rect2).size.x < 1.0)
			and is_equal_approx((l.common as Rect2).size.x, 76.0 * float(c_row[7]))
			and is_equal_approx(float(l.new_x), 2.0 + 76.0 * float(c_row[6])), "T9 gauge %s->%s" % [str(c_row[0]), str(c_row[1])])

func _layouts() -> void:
	for size in [Vector2i(1280, 720), Vector2i(1280, 1024), HD, Vector2i(2560, 1440)]:
		for scale in [1.0, 1.15, 1.3]:
			root.size = size
			UiScale.set_player(scale)
			_start("chorus", "long")
			C.RUN.relics = ["banner"]
			C.shipyardScreen(C.yard_node)
			await _render()
			var tag := "%s x %s" % [size, scale]
			var offers := yard._offers
			if size == Vector2i(1280, 1024) and scale == 1.3:
				check(yard._compact and yard._insp_outer_scroll == null and yard._narrow_scroll.is_ancestor_of(offers), tag + " compact offers use the page scroll")
			if size == HD and scale == 1.0:
				check(offers.scroll.get_global_rect().encloses(offers.hexes[5].get_parent().get_global_rect()), tag + " room for at least two complete rows before picking")
			var fit: Button = yard._action_well.find_children("*", "Button", true, false).filter(func(b): return b.text.to_lower() == "fit graft")[0]
			fit.pressed.emit()
			await _frames()
			check(yard._active_tab == "drydock" and offers.picked == offers.hexes[3], tag + " Fit graft finds hold")
			for i in [0, 1, 16, offers.hexes.size() - 3, offers.hexes.size() - 1]:
				_pick(i)
				await _frames(5)
				var screen := Rect2(Vector2.ZERO, Vector2(size)).grow(1)
				var outer: ScrollContainer = yard._narrow_scroll if yard._compact else yard._insp_outer_scroll
				var window := outer.get_global_rect().intersection(screen).grow(1)
				var clip := offers.scroll.get_global_rect().intersection(window).grow(1)
				check(window.encloses(offers.detail.get_global_rect()), tag + " detail in view " + str(offers.detail.get_global_rect()))
				check(clip.encloses(offers.picked.get_parent().get_global_rect()), tag + " selected row in view " + str(clip))
				for hex in offers.hexes:
					var cell: Rect2 = hex.get_parent().get_global_rect()
					check(not clip.grow(-2).intersects(cell) or clip.encloses(cell), tag + " partial row " + str(cell))
				check(offers.grid.size.x <= offers.scroll.size.x and offers.grid.columns == 3, tag + " grid fits")
				var prior := Rect2()
				for j in offers.hexes.size():
					var r := offers.hexes[j].get_global_rect()
					check(r.size == Vector2.ONE * ui.px(88) and not prior.intersects(r), tag + " hex size and separation")
					if j > 0: check((prior.position.y == r.position.y) == (j % 3 != 0), tag + " wraps at three")
					prior = r
				var boxes := []
				for c: Control in offers.detail.find_children("*", "Control", true, false):
					if not (c is Label or c is Button or c.name == "SmoothGauge"): continue
					var r := c.get_global_rect().grow(-0.5)
					check(window.encloses(r) and not boxes.any(func(other): return other.intersects(r)), tag + " overlap or clipping " + str(c.name))
					boxes.append(r)
					if c is Label or c is Button:
						check(c.get_theme_font_size("font_size") >= ui.px(17), tag + " 17 px")
						var ink := c.get_theme_color("font_disabled_color" if c is Button and c.disabled else "font_color")
						var ground := Color("#141920") if c.get_parent().get_parent().has_meta("t3_e3_pill") else Color("#20252c")
						if c is Button and not c.disabled:
							ground = Color("#dc7027") if c.get_meta("press_act", "") != "buyMod" else Color("#38424c")
						check(Contrast._contrast(ink, ground) >= 4.5, tag + " contrast " + c.text)
				if i == 0:
					check(offers.detail.find_children("SmoothGauge*", "", true, false).size() == 2, tag + " hull and armor without duplicate capacity")
	print("Layout: 4 windows x 3 scales")

func _proof(dir: String) -> void:
	DirAccess.make_dir_recursive_absolute(dir)
	_start("sunward", "warning")
	C.RUN.fleet = [C.newShip("penitent"), C.newShip("warden"), C.newShip("harrow")]
	C.RUN.flagUid = C.RUN.fleet[0].uid
	C.flagshipOf().name = "Ashen Vigil"
	C.RUN.fleet[1].name = "First Light"
	C.RUN.cpCap += C.fleetCP() - C.commandCap()
	C.yard_node.stock.hulls = ["harrow", "penitent"]
	C.yard_node.stock.mods = ["prow", "drive", "gyro"]
	C.yard_node.stock.sold = []
	C.RUN.inventory = ["auspex", "crystal", "damcon"]
	C.shipyardScreen(C.yard_node)
	await _render()
	await create_timer(2.0).timeout
	_pick(0)
	await _capture(dir, "F2b_preview")
	_buttons(yard._offers)["buyFitMod/0:" + yard.selected.uid].pressed.emit()
	await _render()
	await create_timer(0.35).timeout
	check(yard.selected.mods == ["prow"] and _real_stats(), "post-buy ship and stats")
	await _capture(dir, "F2b_two_tabs")

func _capture(dir: String, title: String) -> void:
	await create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	check(image.get_size() == HD, "1:1 proof")
	check(Picture.save_png(image, dir.path_join(title + ".png"), Picture.capture_stage()) == OK, "write proof")
