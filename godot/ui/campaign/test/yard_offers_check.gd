extends SceneTree
## Refs #4821. Exercise both sets of real controls. The Market is the oracle until F2b.
## With installed hulls and a display, -- --proof DIR writes the sale, hold and late states at native size.
const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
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
		await _retarget()
		await _hold_guards()
		await _layouts()
	UiScale.set_player(1.0)
	ui.queue_free()
	await _frames()
	preload("res://render/static_caches.gd").clear_all()
	check(sink.errors.is_empty(), str(sink.errors.slice(0, 2)))
	print("Yard offers 4821: %s (%d assertions, %d failures)" % ["PASS" if fails == 0 else "FAIL", checks, fails])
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
			check(_snapshot() == before, "%s open, hover and pick %d changed run or profile" % [tag, i])
		yard._set_tab("market")
		check(not offers.is_visible_in_tree(), tag + " hidden off Dry Dock")
		var wanted := _buttons(yard._market_box, true)
		check(actual.size() == wanted.size() and actual.has_all(wanted.keys()), "%s enabled %s vs Market %s" % [tag, actual.keys(), wanted.keys()])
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
		var captions := []
		for dock in [false, true]:
			C.RUN = original[0].duplicate(true)
			C.META = original[1].duplicate(true)
			C.modal_d = null
			C.shipyardScreen(original[2].duplicate(true))
			await _render()
			var key: String = spec[0] + "/" + str(spec[1])
			if spec[0] in ["buyFitMod", "equip"]: key += ":" + str(yard.selected.uid)
			if dock:
				var i: int = yard._offers.hexes.size() - (1 if spec[1] == "cp" else 3) if spec[0] == "lateBuy" else spec[1] + (3 if spec[0] == "equip" else 0)
				if i < 0 or i >= yard._offers.hexes.size(): check(false, tag + " missing offer"); continue
				_pick(i)
			else:
				yard._set_tab("market")
			var before := _snapshot()
			var funds: float = C.RUN[C.hullKey()]
			var order: Button = _buttons(yard._offers if dock else yard._market_box, true).get(key)
			check(order != null, tag + " enabled " + key)
			if order == null: continue
			if spec[0] == "lateBuy":
				if dock: check(order.text == captions[0], tag + " exact buy words")
				else: captions.append(order.text)
			order.grab_focus()
			order.pressed.emit()
			order.pressed.emit()
			if spec[2] == "warning":
				check(_snapshot() == before and C.page.get("confirmLateCp", false), tag + " first press only arms confirm")
				await _render()
				var host: Control = yard._offers if dock else yard._market_box
				var confirm: Button = _buttons(host, true).get(key)
				var warning: String = C.lateShopOffers().back().warning
				check(confirm != null and not warning.is_empty() and warning in _words(host), tag + " warning stays with confirm")
				if confirm == null: continue
				if dock: check(confirm.text == captions[1], tag + " exact confirm words")
				else: captions.append(confirm.text)
				confirm.pressed.emit()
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
			else: expected = result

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

func _hold_guards() -> void:
	_start("chorus", "long")
	C.RUN.fleet[0].mods = ["gyro"]
	C.shipyardScreen(C.yard_node)
	await _render()
	var before := _snapshot()
	root.notification(Node.NOTIFICATION_VP_MOUSE_ENTER)
	var hex := yard._offers.hexes[0]
	var motion := InputEventMouseMotion.new()
	motion.position = hex.get_global_rect().get_center()
	root.push_input(motion, true)
	for down in [true, false]:
		var click := InputEventMouseButton.new()
		click.position = motion.position
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = down
		root.push_input(click, true)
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
	motion.position = Vector2(2, 2)
	root.push_input(motion, true)

func _layouts() -> void:
	for size in [Vector2i(1280, 720), Vector2i(1280, 1024), HD, Vector2i(2560, 1440)]:
		for scale in [1.0, 1.15, 1.3]:
			root.size = size
			UiScale.set_player(scale)
			_start("chorus", "long")
			await _render()
			var tag := "%s x %s" % [size, scale]
			var offers := yard._offers
			var fit: Button = yard._action_well.find_children("*", "Button", true, false).filter(func(b): return b.text.to_lower() == "fit graft")[0]
			fit.pressed.emit()
			await _frames()
			check(yard._active_tab == "drydock" and offers.picked == offers.hexes[3], tag + " Fit graft finds hold")
			for i in [0, 1, 16, offers.hexes.size() - 1]:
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
					check(offers.detail.find_children("SmoothGauge*", "", true, false).size() == 3, tag + " three lit rows")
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
	for state in [["F2a_yard_offers", 0], ["F2a_hold", 3], ["F2a_late", 8]]:
		_pick(state[1])
		if state[0] == "F2a_late":
			_buttons(yard._offers)["lateBuy/cp"].pressed.emit()
			await _render()
		await create_timer(0.5).timeout
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		check(image.get_size() == HD, "1:1 proof")
		check(Picture.save_png(image, dir.path_join(state[0] + ".png"), Picture.capture_stage()) == OK, "write proof")
