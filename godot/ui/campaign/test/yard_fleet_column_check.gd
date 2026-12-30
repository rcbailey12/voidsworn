extends SceneTree
## Refs #4831. Run with -- --proof DIR on a display to capture the two fleet sizes at native resolution.
const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const Gauge := preload("res://ui/theme/t3/t3_hull_gauge.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Picture := preload("res://tools/picture_provenance.gd")
const HD := Vector2i(1920, 1080)
const NARROW := Vector2i(1280, 1024)
const GLACIER := Color("#92b8e8")
const HULLS := ["penitent", "warden", "harrow", "ascendant", "cathedral", "warden", "harrow", "penitent", "warden", "harrow"]
var C := Campaign.new()
var ui := CampaignUI.new()
var yard: Yard
var fails := 0
var checks := 0
var sink := preload("res://scenes/battle/test/deck_feed_check.gd").ErrorSink.new()


func _init() -> void:
	Guard.arm(self, "yard_fleet_column_check")
	OS.add_logger(sink)
	_run.call_deferred()


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		if fails <= 18: print("FAIL " + message)


func _frames(n := 5) -> void:
	for i in n: await process_frame


func _run() -> void:
	check(C.load_tables() == "", "campaign tables")
	C.fixed_clock = true
	C.persist_on = false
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
		await _repairs()
		await _keyboard()
		await _narrow_leave()
		await _matrix()
		await _wide_hull_and_units()
	UiScale.set_player(1.0)
	ui.queue_free()
	await _frames()
	preload("res://render/static_caches.gd").clear_all()
	check(sink.errors.is_empty(), str(sink.errors.slice(0, 2)))
	print("Yard fleet 4831: %s (%d assertions, %d failures)" % ["PASS" if fails == 0 else "FAIL", checks, fails])
	quit(int(fails != 0))


func _start(count: int, chorus := false, poor := false) -> void:
	C.seed_rng(4831)
	var adm := "matriarch" if chorus else "vex"
	C.META.admirals[adm] = true
	C.newRun(adm, "chorus" if chorus else "sunward")
	C.RUN.fleet.clear()
	for i in count:
		var ship := C.newShip("b_drone" if chorus else HULLS[i])
		C.RUN.fleet.append(ship)
	C.RUN.flagUid = C.RUN.fleet[0].uid
	C.RUN.map.cond = null
	C.RUN.credits = 0 if poor else 900
	C.RUN.bio = C.RUN.credits
	C.RUN.cpCap += C.fleetCP() - C.commandCap()
	C.RUN.inventory = ["drive", "gyro", "drive"]
	for i in count:
		var ship: Dictionary = C.RUN.fleet[i]
		ship.hp = floorf(float(C.derive(ship).maxHp) * (0.6 if i % 2 == 0 else 0.85))
	C.modal_d = null
	C.shipyardScreen({"type": "shipyard", "id": "SY4831", "stock": {"hulls": ["warden"], "cap": [], "mods": ["prow", "hangar", "auspex"], "sold": []}})


func _render(view := HD, scale := 1.0) -> void:
	root.size = view
	UiScale.set_player(scale)
	ui._rescale()
	ui.render()
	await _frames()
	yard = ui.page_box.get_children().filter(func(n): return n is Yard and not n.is_queued_for_deletion())[0]


func _click(point: Vector2, second := false) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	root.push_input(motion, true)
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = point
		event.pressed = down
		event.double_click = second and down
		root.push_input(event, true)


func _repairs() -> void:
	_start(3)
	await _render()
	var a: Dictionary = C.RUN.fleet[0]
	var third: Dictionary = C.RUN.fleet[2]
	var before := JSON.stringify(C.RUN.fleet.slice(0, 2))
	var bill: Dictionary = C.preview_op("repair", third.uid)[0]
	var funds := float(C.RUN.credits)
	var button := yard._fleet_scroll.card_for(third.uid).get_node("CardRepair") as Button
	var point := button.get_global_rect().get_center()
	var presses := []
	button.pressed.connect(func(): presses.append(true))
	_click(point)
	_click(point, true)
	check(presses.size() == 1, "one press from a double click")
	check(third.hp == bill.new and JSON.stringify(C.RUN.fleet.slice(0, 2)) == before
		and funds - C.RUN.credits == bill.cost, "repair ship 3 once for its price, leaving ships 1 and 2 alone")
	await _render()
	_click(point, true)
	check(yard.selected.uid == a.uid and funds - C.RUN.credits == bill.cost, "rebuilt card under the second click leaves ship 1 picked")
	_start(10)
	await _render()
	for ship: Dictionary in C.RUN.fleet:
		var quote: Dictionary = C.preview_op("repair", ship.uid)[0]
		var card: Button = yard._fleet_scroll.card_for(ship.uid)
		var repair := card.get_node_or_null("CardRepair") as Button if card else null
		check(repair != null and not repair.disabled, "available repair for " + ship.uid)
		if not repair: continue
		yard._fleet_scroll.reveal(ship.uid)
		await _frames(2)
		var picked: String = yard.selected.uid
		var credits := float(C.RUN.credits)
		_click(repair.get_global_rect().get_center())
		await _render()
		check(yard.selected.uid == picked and ship.hp == quote.new and credits - C.RUN.credits == quote.cost,
			"repair and keep selection for " + ship.uid)
	check(yard._fleet_scroll.find_children("CardRepair", "Button", true, false).is_empty(), "healthy ships have no repair cross")


func _keyboard() -> void:
	_start(10)
	await _render()
	var first: Button = yard._fleet_scroll.card_for(C.RUN.fleet[0].uid)
	first.grab_focus()
	var seen := []
	for i in 100:
		var focus := root.gui_get_focus_owner()
		if focus in seen or not focus: break
		seen.append(focus)
		if focus == yard._docked_leave: break
		for down in [true, false]:
			var key := InputEventKey.new()
			key.keycode = KEY_TAB
			key.pressed = down
			root.push_input(key, true)
	check(yard._docked_leave in seen, "Tab reaches Leave Shipyard")
	check(yard.repair_all in seen and yard.repair_all == ui._yard_bar, "Tab reaches the teaching tip's fleet repair button")
	for ship: Dictionary in C.RUN.fleet:
		var card: Button = yard._fleet_scroll.card_for(ship.uid)
		check(card in seen and card.get_node("CardRepair") in seen, "Tab reaches ship and repair " + ship.uid)
	root.gui_release_focus()


func _narrow_leave() -> void:
	for scale in [1.15, 1.3]:
		_start(3)
		await _render(NARROW, scale)
		var leave := yard._docked_leave
		yard._narrow_scroll.ensure_control_visible(leave)
		await _frames()
		var point := leave.get_global_rect().get_center()
		var presses := []
		leave.pressed.connect(func(): presses.append(true))
		_click(point, true)
		check(presses.is_empty() and C.page.kind == "shipyard", "Leave ignores a second click at %s" % scale)
		_click(point)
		check(presses.size() == 1 and C.page.kind != "shipyard", "fresh click leaves at %s" % scale)


func _matrix() -> void:
	for view in [Vector2i(1280, 720), NARROW, HD, Vector2i(2560, 1440)]:
		for scale in [1.0, 1.15, 1.3]:
			for count in [1, 3, 4, 7, 10]:
				_start(count)
				await _render(view, scale)
				await _layout(count, scale == 1.0 and view != NARROW, "%s x%s fleet %d" % [view, scale, count])
	for count in [2, 5, 6, 8, 9]:
		_start(count, true, true)
		await _render()
		await _layout(count, true, "Chorus fleet %d" % count)
		check(yard._fleet_scroll.find_children("Shield*", "", true, false).is_empty(), "no shield on unshielded bio-ships")
		check(yard.repair_all.text.contains("bio-fleet") and yard.repair_all.disabled, "regrowth with no biomass")


func _layout(count: int, wide: bool, tag: String) -> void:
	var roster := yard._fleet_scroll
	check((roster is Yard.YardFleetColumn) == wide and (roster is Yard.FleetCardStrip) != wide, tag + " layout")
	check(yard._roster.get_child_count() == count, tag + " fleet count")
	var rects := []
	for i in count:
		var ship: Dictionary = C.RUN.fleet[i]
		var card: Button = roster.card_for(ship.uid)
		check(card != null and card.is_visible_in_tree() and not card.disabled, tag + " visible ship %d" % (i + 1))
		if not card: continue
		for other: Rect2 in rects:
			check(not other.intersects(card.get_global_rect()), tag + " separate cards")
		rects.append(card.get_global_rect())
		if wide and roster is Yard.YardFleetColumn:
			_card(card, ship, count, tag)
	for part: Control in roster.find_children("*", "Control", true, false):
		if (part is Label or part is Button) and part.is_visible_in_tree() and not part.text.is_empty():
			check(part.get_theme_font_size("font_size") >= ui.px(17), tag + " text floor " + part.text)
	if wide:
		check(yard._stage.size.x >= ui.px(860) and roster.get_global_rect().end.x <= yard._stage.global_position.x, tag + " bay width")
		check(roster.get_v_scroll_bar().visible == (count > 6), tag + " scrolling threshold")
		check(roster.get_global_rect().end.y <= yard.repair_all.global_position.y and yard.repair_all.get_global_rect().end.y <= yard._docked_leave.global_position.y
			and yard._docked_leave.get_global_rect().end.y <= root.size.y, tag + " fixed footer")
	for i in (range(count) if wide and count == 10 else [count - 1]):
		var uid: String = C.RUN.fleet[i].uid
		var card: Button = roster.card_for(uid)
		if not card: continue
		card.pressed.emit()
		await _frames(3)
		card = roster.card_for(uid)
		check(yard.selected.uid == uid and card.get_meta("t3_picked", false) and card.is_visible_in_tree()
			and roster.get_global_rect().grow(1).encloses(card.get_global_rect()), tag + " picked ship %d in view" % (i + 1))


func _card(card: Button, ship: Dictionary, count: int, tag: String) -> void:
	var stats := C.derive(ship)
	var gauge := card.get_node("HullGauge") as Gauge
	check(card.size == Vector2(ui.px(316), ui.px(234 if count <= 3 else 116)), tag + " card size " + str(card.size))
	check(gauge.spec.flag == (ship.uid == C.RUN.flagUid) and is_equal_approx(gauge.spec.left, float(ship.hp) / stats.maxHp),
		tag + " flagship and hull fill")
	var arc := card.get_node_or_null("ShieldArc") as Line2D
	if stats.shMax > 0:
		var pool := card.get_node("ShieldPool") as Label
		check(arc != null and arc.is_visible_in_tree() and arc.points.size() > 2 and arc.default_color.is_equal_approx(GLACIER)
			and pool.text == C.numstr(stats.shMax) and pool.horizontal_alignment == HORIZONTAL_ALIGNMENT_RIGHT, tag + " Glacier shield arc and right-aligned pool")
	else:
		check(arc == null and not card.has_node("ShieldPool"), tag + " unshielded")
	var repair := card.get_node("CardRepair") as Button
	var unit := "bio" if C._is_chorus() else "cr"
	check(repair.text == "%s %s" % [C.numstr(C.preview_op("repair", ship.uid)[0].cost), unit] and repair.icon != null
		and repair.get_theme_color("icon_normal_color").g > repair.get_theme_color("icon_normal_color").r, tag + " green cross and price")
	check(repair.disabled == (C.hullFunds() == 0), tag + " repair availability")
	var occupied := []
	for part in card.get_children():
		if part is Control and part.is_visible_in_tree():
			var rect: Rect2 = part.get_global_rect()
			check(card.get_global_rect().grow(1).encloses(rect), tag + " inside card " + part.name)
			for other: Control in occupied:
				check(not other.get_global_rect().grow(-1).intersects(rect.grow(-1)), tag + " separate " + part.name + " and " + other.name)
			occupied.append(part)


func _wide_hull_and_units() -> void:
	_start(2, false, false)
	var dread: Dictionary = C.newShip("ascendant")
	dread["mk"] = 3; dread["mods"] = ["prow", "prow"]
	C.RUN.fleet[0] = dread; C.RUN.flagUid = dread["uid"]; C.RUN.aspect = "bulwark"; C.RUN.cpCap = 40
	var full: float = float(C.derive(dread)["maxHp"])
	dread["hp"] = 1000.0
	C.shipyardScreen(C.yard_node)
	check(full >= 1000.0, "4-digit dreadnought hull fixture (%.0f)" % full)
	for combo: Array in [[HD, 1.0], [Vector2i(2560, 1440), 1.0], [Vector2i(3440, 1440), 1.3], [Vector2i(3440, 1440), 1.4], [Vector2i(5120, 2160), 1.3]]:
		await _render(combo[0], combo[1])
		var tag := "4-digit %s x%s" % [combo[0], combo[1]]
		check(yard._fleet_scroll is Yard.YardFleetColumn, tag + " uses YardFleetColumn")
		if not (yard._fleet_scroll is Yard.YardFleetColumn): continue
		var card: Button = yard._fleet_scroll.card_for(str(dread["uid"]))
		var hull_lbl := card.get_node("HullLeft") as Label
		var slots := card.get_node("RefitSlots") as Control
		var shield_lbl := card.get_node("ShieldPool") as Label
		var repair := card.get_node("CardRepair") as Button
		check(hull_lbl.text == "1000/%s" % C.hull_text(full) and not hull_lbl.get_global_rect().intersects(slots.get_global_rect())
			and not slots.get_global_rect().intersects(repair.get_global_rect()) and card.get_global_rect().grow(1).encloses(repair.get_global_rect()),
			tag + " 4-digit hull clears RefitSlots and CardRepair fits")
		check(shield_lbl.horizontal_alignment == HORIZONTAL_ALIGNMENT_RIGHT and repair.text.ends_with(" cr"),
			tag + " ShieldPool right-aligned and cr unit: " + repair.text)
	_start(2, true, false)
	C.RUN.fleet[0] = C.newShip("b_brood"); C.RUN.flagUid = C.RUN.fleet[0]["uid"]; C.RUN.fleet[0]["hp"] = 100.0; C.RUN.cpCap = 40
	C.shipyardScreen(C.yard_node)
	await _render(HD, 1.0)
	var bio_card: Button = yard._fleet_scroll.card_for(str(C.RUN.fleet[0]["uid"]))
	var bio_repair := bio_card.get_node("CardRepair") as Button
	check(bio_repair.text.ends_with(" bio") and bio_card.get_global_rect().grow(1).encloses(bio_repair.get_global_rect()),
		"Chorus CardRepair shows bio unit inside card: " + bio_repair.text)


func _proof(dir: String) -> void:
	for count in [3, 8]:
		_start(count)
		for i in range(1, count, 2):
			var ship: Dictionary = C.RUN.fleet[i]
			ship.hp = C.derive(ship).maxHp
		C.RUN.fleet[0].mods = ["gyro"]
		C.shipyardScreen(C.yard_node)
		await _render()
		if count == 8: yard._fleet_scroll.card_for(C.RUN.fleet.back().uid).pressed.emit()
		await _frames()
		await create_timer(0.45).timeout
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		check(image.get_size() == HD, "native 1920x1080 proof")
		var path := dir.path_join("F3_fleet_%d.png" % count)
		check(Picture.save_png(image, path, Picture.capture_stage()) == OK, "save " + path)
		# The provenance stamp crosses the footer in the full frame. Show the left edge at 1:1 too.
		var left := image.get_region(Rect2i(0, 0, 354, HD.y))
		check(Picture.save_png(left, path.get_basename() + "_column.png", Picture.capture_stage(), true) == OK, "save column")
