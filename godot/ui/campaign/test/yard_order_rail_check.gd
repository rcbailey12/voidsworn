extends SceneTree
## Refs #4836. Use -- --proof DIR with a 1920x1080 display for the two native Dry Dock captures.
const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Picture := preload("res://tools/picture_provenance.gd")
const HD := Vector2i(1920, 1080)
const NARROW := Vector2i(1280, 1024)
const OFF := Vector2(2, 2)

var C := Campaign.new()
var ui := CampaignUI.new()
var yard: Yard
var checks := 0
var fails := 0
var sink := preload("res://scenes/battle/test/deck_feed_check.gd").ErrorSink.new()


func _init() -> void:
	Guard.arm(self, "yard_order_rail_check")
	OS.add_logger(sink)
	_run.call_deferred()


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		if fails <= 20: print("FAIL " + message)


func _frames(n := 6) -> void:
	for i in n: await process_frame


func _run() -> void:
	root.notification(Node.NOTIFICATION_VP_MOUSE_ENTER)
	root.content_scale_size = Vector2i.ZERO
	root.size = HD
	check(C.load_tables().is_empty(), "campaign tables")
	C.fixed_clock = true
	C.persist_on = false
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
		await _sales()
		await _repair()
		await _fit()
		await _matrix()
	UiScale.set_player(1.0)
	ui.queue_free()
	await _frames()
	preload("res://render/static_caches.gd").clear_all()
	check(sink.errors.is_empty(), str(sink.errors.slice(0, 2)))
	print("Yard order rail 4836: %s (%d assertions, %d failures)" % ["PASS" if fails == 0 else "FAIL", checks, fails])
	quit(int(fails != 0))


func _start(chorus := false, last := false, funds := 900, mk := 1) -> void:
	C.seed_rng(4836)
	var adm := "matriarch" if chorus else "vex"
	C.META.admirals[adm] = true
	C.newRun(adm, "chorus" if chorus else "sunward")
	var ship: Dictionary = C.flagshipOf()
	if last: C.RUN.fleet = [ship]
	C.RUN[C.hullKey()] = funds
	C.RUN.inventory = [] if chorus else ["drive"]
	ship.mk = mk
	ship.hp = floorf(C.derive(ship).maxHp * 0.25)
	C.modal_d = null
	C.shipyardScreen({"type": "shipyard", "id": "SY4836", "stock": {"hulls": ["warden"], "cap": [], "mods": ["prow", "gyro", "auspex"], "sold": []}})


func _render(view := HD, scale := 1.0) -> void:
	root.size = view
	UiScale.set_player(scale)
	ui._rescale()
	ui.render()
	await _frames()
	yard = ui.page_box.get_children().filter(func(n): return n is Yard and not n.is_queued_for_deletion())[0]


func _order(action: String) -> Button:
	var found := yard._action_well.find_children("*", "Button", true, false).filter(func(b): return b.get_meta("press_act", "") == action)
	check(found.size() == 1 and found[0].get_meta("press_arg", "") == yard.selected.uid, action + " targets the selected ship once")
	return found[0]


func _move(at: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = at
	e.global_position = at
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func _mouse(at: Vector2, down: bool) -> void:
	if down: _move(at)
	var e := InputEventMouseButton.new()
	e.position = at
	e.global_position = at
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = down
	Input.parse_input_event(e)
	Input.flush_buffered_events()


func _tap(b: Button) -> void:
	var at := b.get_global_rect().get_center()
	_mouse(at, true)
	_mouse(at, false)


func _advance(h: T3.Hold, steps: int) -> void:
	for i in steps: h.advance(0.02)


func _sales() -> void:
	for attack in ["tap", "leave", "focus", "rebuild", "complete"]:
		_start()
		await _render()
		var sell := _order("sellShip")
		var h := T3.hold_of(sell)
		h.manual = true
		var at := sell.get_global_rect().get_center()
		var before := JSON.stringify(C.RUN)
		var uid: String = yard.selected.uid
		var after: float = C.RUN.credits + C.sellValue(yard.selected)
		_mouse(at, true)
		if attack != "tap":
			_advance(h, 30)
			check(is_equal_approx(h.fill, 0.6) and C.modal_d == null and before == JSON.stringify(C.RUN), attack + " starts a real hold")
		match attack:
			"tap": _mouse(at, false)
			"leave":
				_move(OFF)
				_move(at) # Even leaving and coming back between two frames breaks the hold.
			"focus": root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
			"rebuild": ui.render()
		_advance(h, 100)
		if attack != "tap": _mouse(at, false)
		if attack == "complete":
			check(C._ship(uid) == null and C.RUN.credits == after, "one unbroken hold pays exactly once")
		else:
			check(before == JSON.stringify(C.RUN) and h.fill == 0, attack + " must never scrap")
		check(C.modal_d == null, attack + " never opens a scrap dialog")
		_move(OFF)
	for chorus in [false, true]:
		_start(chorus, true)
		await _render()
		var sell := _order("sellShip")
		var reason := "Keep at least one bio-ship." if chorus else "Keep at least one ship."
		var lines := sell.get_parent().find_children("*", "Label", true, false)
		check(sell.disabled and lines.any(func(l): return (l.text == reason and l.is_visible_in_tree()
			and l.global_position.y >= sell.get_global_rect().end.y and root.get_visible_rect().encloses(l.get_global_rect()))),
			"last ship reason visible below sale before any hold: " + reason)
		var before := JSON.stringify(C.RUN)
		_tap(sell)
		var at := sell.get_global_rect().get_center()
		_mouse(at, true)
		_advance(T3.hold_of(sell), 70)
		_mouse(at, false)
		check(before == JSON.stringify(C.RUN) and C.modal_d == null, "last ship survives tap and hold")
		_move(OFF)


func _repair() -> void:
	_start()
	await _render()
	var ship: Dictionary = yard.selected
	var card: Button = yard._fleet_scroll.card_for(ship.uid)
	check(card.get_node("HullGauge").spec.tone == &"danger" and card.get_node("HullLeft").get_theme_color("font_color") == T3.colour(&"text"),
		"low hull keeps a danger gauge and ivory figures")
	var repair := _order("repair")
	var mark := _order("upgradeMk")
	var quote: Dictionary = ui._preview_row(C.preview_op("repair", ship.uid), "hull")
	var funds: float = C.RUN.credits
	_move(mark.get_global_rect().get_center())
	check(yard._inspected == mark and yard._tracks.volley.bar.has_meta("next") and yard._tracks.volley.mark.visible
		and yard._plan_rows.values().any(func(row): return row.has_meta("row_line_preview")), "Mark preview reaches volley bar and weapon cards")
	_move(repair.get_global_rect().get_center())
	check(yard._inspected == repair and yard._tracks.hull.bar.get_meta("next", 0) == quote.new
		and not yard._tracks.volley.bar.has_meta("next"), "repair preview replaces Mark preview")
	_tap(repair)
	_tap(repair)
	_move(OFF)
	await _render()
	card = yard._fleet_scroll.card_for(ship.uid)
	check(ship.hp == quote.new and C.RUN.credits == funds - quote.cost, "two rapid clicks charge exactly once")
	check(_order("repair").disabled and not card.has_node("CardRepair") and card.get_node("HullGauge").spec.left == 1.0
		and yard.repair_all.disabled and yard.repair_all.text == "Fleet fully repaired", "full fleet clears both repair paths and updates the gauge")
	for chorus in [false, true]:
		_start(chorus, true, 0)
		await _render(HD, 1.3)
		for action in ["repair", "upgradeMk"]:
			var b := _order(action)
			var why: String = C.preview_op(action, yard.selected.uid)[0].disabled_reason
			var lines := b.get_parent().find_children("*", "Label", true, false)
			check(b.disabled and not why.is_empty() and lines.any(func(l): return (l.text == why and l.is_visible_in_tree()
				and l.global_position.y >= b.get_global_rect().end.y and yard._action_well.get_global_rect().encloses(l.get_global_rect()))),
				action + " shows its own shortfall under the button")
		check(not _order("repair").text.contains("+"), "no gain promised when nothing is affordable")


func _fit_button(chorus: bool) -> Button:
	var label := "Fit Graft" if chorus else "Fit Refit"
	var buttons := yard._action_well.find_children("*", "Button", true, false).filter(func(b): return b.text == label)
	check(buttons.size() == 1 and buttons[0].is_visible_in_tree(), label + " stays on the rail")
	return buttons[0]


func _fit() -> void:
	for chorus in [false, true]:
		_start(chorus)
		C.RUN.inventory = []
		C.shipyardScreen(C.yard_node)
		await _render()
		var fit := _fit_button(chorus)
		var lines := fit.get_parent().find_children("*", "Label", true, false)
		check(fit.disabled and lines.any(func(l): return (l.text == "The hold is empty." and l.is_visible_in_tree() and l.get_line_count() == 1
			and l.global_position.y >= fit.get_global_rect().end.y)), "empty hold gives its reason below Fit")
		var gyro: Button = yard._offers.hexes[1]
		_move(gyro.get_global_rect().get_center())
		check(yard._inspected == gyro and yard._delta_stats.text == "Turns +1 · Evasion +5",
			"hovering the Gyro offer shows its turn and evasion gains")
		_move(OFF)
		var positions := [fit.get_global_rect(), _order("setFlagship").get_global_rect(), _order("sellShip").get_global_rect()]
		C.RUN.inventory = ["gyro"]
		C.shipyardScreen(C.yard_node)
		await _render()
		fit = _fit_button(chorus)
		check(not fit.disabled and positions == [fit.get_global_rect(), _order("setFlagship").get_global_rect(), _order("sellShip").get_global_rect()],
			"stocking the hold enables Fit without moving Fit, Flag or Scrap")
		_move(fit.get_global_rect().get_center())
		check(yard._inspected == fit and yard._delta_stats.is_visible_in_tree() and yard._delta_stats.text == "Turns +1 · Evasion +5",
			"Gyro shows both changes on the plan, got " + yard._delta_stats.text)
		_tap(fit)
		await _frames()
		check(yard._offers.picked == yard._offers.hexes[3] and C.RUN.inventory == ["gyro"], "Fit picks Gyro without equipping it")
		_move(OFF)


func _matrix() -> void:
	for view in [HD, Vector2i(2560, 1440), Vector2i(3840, 2160), Vector2i(3440, 1440), NARROW]:
		for scale in [0.9, 1.0, 1.15, 1.3]:
			for chorus in [false, true]:
				_start(chorus, chorus, 10 if scale == 1.15 else 900, 3 if scale == 0.9 else 1)
				var before := JSON.stringify(C.RUN)
				await _render(view, scale)
				var tag := "%s x%s %s" % [view, scale, C.RUN.fac]
				var plan: bool = view != NARROW or scale <= 1.0
				check(yard._plan_on == plan, tag + " plan breakpoint")
				if plan:
					await _layout(tag, chorus)
					_tap(yard._bay3d)
					await _frames()
				check(not yard._plan_on and yard._inspector.is_ancestor_of(yard._action_well)
					and yard._action_well.is_ancestor_of(yard._full_specs_btn) and yard._cap_face_ctrl.is_visible_in_tree()
					and _order("sellShip").global_position.y > _order("repair").global_position.y, tag + " vertical fallback")
				if plan:
					_tap(yard._bay3d)
					await _frames()
					check(yard._plan_on and yard._stage.is_ancestor_of(_order("repair")), tag + " back to rail")
				check(before == JSON.stringify(C.RUN), tag + " browsing leaves the run alone")


func _layout(tag: String, chorus: bool) -> void:
	if not yard._stage.is_ancestor_of(yard._action_well):
		check(false, tag + " orders missing from the bay")
		return
	var rail := yard._action_well.get_global_rect()
	var bay := yard._plan_bay.get_global_rect()
	check(rail.position.y >= bay.end.y and yard._stage.get_global_rect().grow(1).encloses(rail)
		and root.get_visible_rect().encloses(rail) and not rail.intersects(yard._fleet_scroll.get_global_rect()), tag + " rail under bay " + str(rail))
	var repair := _order("repair")
	var mark := _order("upgradeMk")
	var fit := _fit_button(chorus)
	var flag := _order("setFlagship")
	var sell := _order("sellShip")
	var edge := rail.position.x
	for order in [repair, mark, fit, flag, sell]:
		var box: Rect2 = order.get_global_rect()
		check(order.is_visible_in_tree() and box.position.x >= edge and box.position.y == repair.global_position.y
			and rail.encloses(box) and order.get_theme_font_size("font_size") >= ui.px(17), tag + " horizontal " + order.text)
		edge = box.end.x
	var ship: Dictionary = yard.selected
	var quote: Dictionary = ui._preview_row(C.preview_op("repair", ship.uid), "hull")
	var full: float = C.derive(ship).maxHp
	var bar := repair.get_parent().get_node("SmoothGauge")
	check(is_equal_approx(bar.get_meta("t3_fill", -1.0), ship.hp / full) and is_equal_approx(bar.get_meta("t3_preview", -1.0), quote.new / full)
		and repair.text.contains(yard._price(quote)), tag + " current hull, reachable repair and bill")
	var ranks := mark.get_parent().get_node("MarkChevrons").get_children()
	check(ranks.size() == 3 and ranks.all(func(c): return c is TextureRect and c.texture == Yard.Icons.glyph("expand", true))
		and ranks[ship.mk - 1].modulate == T3.colour(&"text")
		and (ship.mk == 3 or ranks[ship.mk].modulate == T3.colour(&"act"))
		and (mark.text.begins_with("Max") if ship.mk == 3 else mark.text.contains(C.numstr(C.mkCost(ship)))), tag + " chevrons and Mark price")
	check(sell.global_position.x - flag.get_global_rect().end.x > flag.global_position.x - fit.get_global_rect().end.x,
		tag + " wider gap before the sale")
	check(flag.disabled and flag.icon != null and T3.hold_of(sell) != null and sell.text.contains("+" + C.numstr(C.sellValue(ship))), tag + " muted flag and sale payout")
	check(repair.text.begins_with("Regrow" if chorus else "Repair") and mark.text.contains("Carapace" if chorus else "Hull")
		and sell.text.begins_with("Hold to reabsorb" if chorus else "Hold to scrap"), tag + " faction words")
	var specs := yard._full_specs_btn
	var title := yard._ship_name_lbl
	check(specs.toggle_mode and specs.get_meta("disclosure", "") == "Full specs" and specs.get_parent() == title.get_parent()
		and specs.global_position.x >= title.get_global_rect().end.x and not yard._cap_face_ctrl.is_visible_in_tree(), tag + " name and disclosure")
	_move(title.get_global_rect().get_center())
	yard._tips.advance(1.0)
	await _frames(2)
	check(yard._cap_face_ctrl.is_visible_in_tree() and yard._tiles.TURNS.tile.is_visible_in_tree() and yard._tiles.COMMAND.tile.is_visible_in_tree()
		and yard._hover_head.text.contains(ship.cap.full_name) and yard._hover_label.text.contains("XP")
		and root.get_visible_rect().encloses(yard._hover_card_rect()), tag + " captain hover")
	_move(OFF)
	_tap(specs)
	await _frames(3)
	check(yard._full_specs_box.is_visible_in_tree() and not yard._cap_face_ctrl.is_visible_in_tree()
		and rail == yard._action_well.get_global_rect(), tag + " disclosure keeps orders steady")
	_tap(specs)
	_move(OFF)


func _proof(dir: String) -> void:
	for chorus in [false, true]:
		_start(chorus, chorus)
		await _render()
		await create_timer(0.45).timeout
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		check(image.get_size() == HD, "native 1920x1080")
		var path := dir.path_join("F4_chorus_last_ship.png" if chorus else "F4_drydock_rail.png")
		check(Picture.save_png(image, path, Picture.capture_stage()) == OK, path)
		var crop := image.get_region(Rect2i(yard._action_well.get_global_rect().grow(4)))
		check(Picture.save_png(crop, path.get_basename() + "_crop.png", Picture.capture_stage(), true) == OK, "native crop")
		if not chorus:
			yard._ship_name_lbl.grab_focus()
			yard._tips.advance(1.0)
			await _frames(2)
			await RenderingServer.frame_post_draw
			var header := yard._ship_name_lbl.get_global_rect().merge(yard._full_specs_btn.get_global_rect())
			var crew := header.merge(yard._hover_card_rect()).grow(6)
			crop = root.get_texture().get_image().get_region(Rect2i(crew))
			check(yard._cap_face_ctrl.is_visible_in_tree() and Picture.save_png(crop, dir.path_join("F4_captain.png"),
				Picture.capture_stage(), true) == OK, "captain on focus")
