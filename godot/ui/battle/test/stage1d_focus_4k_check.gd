extends "res://scenes/battle/test/deck_feed_check.gd"
## Refs #4989 (SWARM Stage 1D): 4K deploy_grid cap, battle_plan_card readable floor,
## Boss-fight key-press focus routing (Tab, Enter, Space, G, rebinds, modal priority),
## map3d Home/zoom/arrow keys after rail focus, and yard_offers keypad digits KP_1..KP_9.
## Run: godot --headless --path godot --script res://ui/battle/test/stage1d_focus_4k_check.gd
@warning_ignore_start("unsafe_property_access", "unsafe_method_access", "unsafe_call_argument", "return_value_discarded")

const DeployGrid := preload("res://ui/battle/deploy_grid.gd")
const BattlePlanCard := preload("res://ui/battle/battle_plan_card.gd")
const PillCheck := preload("res://ui/battle/test/threat_pill_check.gd")
const KeyBindings := preload("res://ui/theme/key_bindings.gd")
const Scale := preload("res://ui/ui_scale.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Map3D := preload("res://ui/campaign/map3d.gd")
const Shipyard := preload("res://ui/campaign/shipyard.gd")
const Tips := preload("res://ui/campaign/campaign_tips.gd")
const Caches := preload("res://render/static_caches.gd")

const EXPECTED_SECTIONS := 7
const SCRATCH_PREFS := "user://stage1d_focus_4k_check.json"


class MeasuredPlanCard extends BattlePlanCard:
	var faults: Array[String] = []
	var min_fs: int = 99999
	var draw_count: int = 0

	func _write(r: Rect2, value: String, col: Color, font: Font, align: HorizontalAlignment, fs: int) -> void:
		var width: float = font.get_string_size(value, align, -1, fs).x
		if width > floorf(r.size.x * k):
			faults.append("text too wide: %s at k=%.3f (%.1f > %.1f)" % [value, k, width, floorf(r.size.x * k)])
		if fs < min_fs:
			min_fs = fs
		draw_count += 1
		super(r, value, col, font, align, fs)


func _frames(n: int = 3) -> void:
	for _i in n:
		await process_frame


func _click_at(at: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	root.push_input(motion)
	for down: bool in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = at
		e.global_position = at
		e.pressed = down
		root.push_input(e)


func _map_hover(at: Vector2) -> void:
	root.notify_mouse_entered()
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	Input.parse_input_event(motion)
	Input.flush_buffered_events()


func _map_click(at: Vector2) -> void:
	_map_hover(at)
	for down: bool in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = MOUSE_BUTTON_LEFT
		e.position = at
		e.pressed = down
		root.push_input(e, true)


func _map_boxes(ui: CampaignUI, chart: Map3D) -> int:
	var row_card: Control = ui.find_child("RowHoverCard", true, false) as Control
	return int(chart.card.visible) + int(row_card != null and row_card.is_visible_in_tree()) + int(
		chart.hunter_callout_rect.has_area() and chart.hunter_callout_rect != Rect2(chart.card.position, chart.card.size))


func _tap_key(code: Key, ctrl: bool = false) -> void:
	for down: bool in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.ctrl_pressed = ctrl
		e.pressed = down
		root.push_input(e, true)


func _run() -> void:
	CampaignUI.prefs_path = SCRATCH_PREFS
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(1920, 1080)
	Scale.set_player(1.0)
	KeyBindings.reset_all()
	await _test_deploy_grid_4k()
	await _test_plan_card_4k()
	await _test_boss_focus_routing()
	await _test_map3d_rail_focus_keys()
	await _test_map3d_stationary_pointer_walk()
	await _test_yard_offers_keypad()
	Scale.set_player(1.0)
	KeyBindings.reset_all()
	Caches.clear_all()
	OS.remove_logger(sink)
	var real_errors: Array[String] = []
	for entry: String in sink.errors:
		if not entry.to_lower().contains("placeholder hull"):
			real_errors.append(entry)
	_check(real_errors.is_empty(), str(real_errors.slice(0, 3)))
	_item("LOG", "no engine or script errors")
	if sections != EXPECTED_SECTIONS:
		failures += 1
		print("FAIL SECTIONS: ran %d of %d sections" % [sections, EXPECTED_SECTIONS])
	print("stage1d_focus_4k_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures else 0)


# ---------------------------------------------------------------- 1. 4K deploy_grid cap and resize picking

func _test_deploy_grid_4k() -> void:
	var grid := DeployGrid.new()
	root.add_child(grid)
	var small_cells: Array = [
		{"q": 0, "r": 0, "open": true},
		{"q": 2, "r": 0, "open": true},
		{"q": 0, "r": 2, "open": true},
		{"q": 2, "r": 2, "open": false},
	]
	grid.show_zone({"picked": {"id": "p0"}, "hexes": small_cells}, {"hexes": small_cells, "units": []})
	var cases: Array = [
		[Vector2i(1920, 1080), 1.0, 32.0],
		[Vector2i(3840, 2160), 1.0, 64.0],
		[Vector2i(3840, 2160), 1.3, 83.2],
		[Vector2i(1280, 720), 1.0, 32.0],
		[Vector2i(3840, 2160), 1.0, 64.0],
	]
	for row: Array in cases:
		var vs: Vector2i = row[0]
		var player_sc: float = float(row[1])
		var want_cap: float = float(row[2])
		Scale.set_player(player_sc)
		root.size = vs
		grid.size = Vector2(vs)
		await _frames(2)
		grid.centre(Vector2i.ZERO)
		_check(is_equal_approx(grid._radius, want_cap), "%s@%.1f small cap %.2f (want %.2f)" % [vs, player_sc, grid._radius, want_cap])
		var bounds := Rect2(Vector2.ZERO, grid.size)
		for corner: Vector2i in [Vector2i(0, 0), Vector2i(2, 0), Vector2i(0, 2)]:
			var pt: Vector2 = grid.centre(corner)
			_check(bounds.has_point(pt), "%s@%.1f corner %s inside viewport" % [vs, player_sc, corner])
			_check(grid.open_at(pt) == corner, "%s@%.1f corner %s remains pickable" % [vs, player_sc, corner])
		_check(grid.open_at(grid.centre(Vector2i(2, 2))) == null, "%s@%.1f blocked cell rejected" % [vs, player_sc])
	# Wide dense board: both fit limits still cap _radius cleanly at 4K.
	var big_cells: Array = []
	for q in range(18):
		for r in range(14):
			big_cells.append({"q": q, "r": r, "open": q == 0 or q == 17 or r == 0 or r == 13})
	Scale.set_player(1.3)
	root.size = Vector2i(3840, 2160)
	grid.size = Vector2(3840.0, 2160.0)
	grid.show_zone({"picked": {"id": "p0"}, "hexes": big_cells}, {"hexes": big_cells, "units": []})
	await _frames(2)
	grid.centre(Vector2i.ZERO)
	_check(grid._radius < 32.0 * grid.line_scale(), "4K dense board honors viewport fit limits (r=%.2f)" % grid._radius)
	var big_bounds := Rect2(Vector2.ZERO, grid.size)
	for corner: Vector2i in [Vector2i(0, 0), Vector2i(17, 0), Vector2i(0, 13), Vector2i(17, 13)]:
		var pt: Vector2 = grid.centre(corner)
		_check(big_bounds.has_point(pt) and grid.open_at(pt) == corner, "4K dense corner %s stays pickable" % corner)
	grid.free()
	Scale.set_player(1.0)
	_item("DEPLOY4K", "deploy_grid scales 32 px cap by line_scale, keeps fit limits, picks corners after resize")


# ---------------------------------------------------------------- 2. 4K battle_plan_card readability floor

func _test_plan_card_4k() -> void:
	var b: Bare = await _battle(["penitent", "harrow"], ["d_boss", "d_jackal"])
	var R = b.api.R
	b.api.new_battle_scenario({"seed": 4813, "sector": 1, "admiral": "vex",
		"fleet": ["penitent", "harrow"], "fac": "eclipse", "enemies": ["d_boss", "d_jackal"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "boss"})
	PillCheck._warn(R)
	var p_caps: Array = R.caps("player")
	var spec: Dictionary = BattlePlanCard.spec_for(R, str(p_caps[0]["id"]))
	var card := MeasuredPlanCard.new()
	root.add_child(card)
	# 4K 1.3x: reflows to tight before scaling down, and never drops below 4K 1.0x readable floor (2.0).
	root.size = Vector2i(3840, 2160)
	Scale.set_player(1.3)
	var k4_13: float = Scale.k_for(Vector2(3840.0, 2160.0))
	card.setup_spec(spec, k4_13)
	card.fit_above_deck(600.0, k4_13, true)
	_check(card._tight and is_equal_approx(card.k, k4_13), "4K@1.3 reflows to tight before shrinking k")
	card.fit_above_deck(500.0, k4_13, true)
	_check(card._tight and card.k >= 2.0 and card.k < k4_13, "4K@1.3 steps k down cleanly above floor (%.3f)" % card.k)
	card.fit_above_deck(280.0, k4_13, true)
	_check(card._tight and is_equal_approx(card.k, 2.0), "4K@1.3 floors compact k at 2.0 instead of 1.0 (got %.3f)" % card.k)
	card.faults.clear()
	card.min_fs = 99999
	card.draw_count = 0
	card.queue_redraw()
	await _frames(2)
	_check(card.draw_count > 0 and card.faults.is_empty() and card.min_fs >= Scale.px(17, 2.0),
		"4K@1.3 compact draw stays >= 34 px with no clip (min=%d, faults=%s)" % [card.min_fs, card.faults.slice(0, 2)])
	# 4K 1.0x: stays at 2.0 even under extreme vertical pressure; unique threat (can_trim=false) never trims.
	Scale.set_player(1.0)
	var k4_10: float = Scale.k_for(Vector2(3840.0, 2160.0))
	card.setup_spec(spec, k4_10)
	card.fit_above_deck(280.0, k4_10, true)
	_check(card._tight and is_equal_approx(card.k, 2.0), "4K@1.0 floors compact k at 2.0 (got %.3f)" % card.k)
	card.fit_above_deck(280.0, k4_10, false)
	_check(not card._tight and is_equal_approx(card.k, 2.0) and card.layout.boxes.has("attack") and card.layout.boxes.has("timing")
		and is_equal_approx(card.size.y, card.full_height), "4K unique threat stays untrimmed at full height")
	card.faults.clear()
	card.min_fs = 99999
	card.draw_count = 0
	card.queue_redraw()
	await _frames(2)
	_check(card.draw_count > 0 and card.faults.is_empty() and card.min_fs >= Scale.px(17, 2.0),
		"4K@1.0 full draw stays >= 34 px with no clip (min=%d, faults=%s)" % [card.min_fs, card.faults.slice(0, 2)])
	# 1080p 1.3x preserves existing 1.0 compact floor contract, and 1280x1024 keeps size.y >= full_height bit-exact.
	root.size = Vector2i(1920, 1080)
	Scale.set_player(1.3)
	var k1080_13: float = Scale.k_for(Vector2(1920.0, 1080.0))
	card.setup_spec(spec, k1080_13)
	card.fit_above_deck(240.0, k1080_13, true)
	_check(card._tight and is_equal_approx(card.k, 240.0 / BattlePlanCard.TIGHT_HEIGHT), "1080p@1.3 preserves existing compact fit")
	for sc_1024: float in [1.0, 1.3]:
		root.size = Vector2i(1280, 1024)
		Scale.set_player(sc_1024)
		var k1024: float = Scale.k_for(Vector2(1280.0, 1024.0))
		card.setup_spec(spec, k1024)
		card.fit_above_deck(600.0, k1024, true)
		_check(not card._tight and card.size.y >= card.full_height, "1280x1024@%.1f whole plan keeps size.y >= full_height" % sc_1024)
	card.free()
	_close(b)
	root.size = Vector2i(1920, 1080)
	Scale.set_player(1.0)
	_item("PLAN4K", "battle_plan_card protects 4K readable floor, preserves unique threat, keeps 1080p contract")


# ---------------------------------------------------------------- 3. Real Boss-fight key-press focus routing

func _setup_boss(b: Bare) -> void:
	var h: Hud = b.hud
	h.comms_still = true
	h.reset_encounter()
	b.batches.clear()
	b.busy = false
	b.hold = false
	b.opening = false
	b.roles_opened = true
	var R = b.api.R
	b.api.new_battle_scenario({"seed": 4813, "sector": 1, "admiral": "vex",
		"fleet": ["penitent", "harrow", "warden"], "fac": "eclipse",
		"enemies": ["d_boss", "d_jackal"], "obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "boss"})
	R.B["terrain"].clear()
	b.api.take_events()
	b.boss_fight = b._api_battle_kind() == "boss"
	var p_caps: Array = R.caps("player")
	_show(b, str(p_caps[0]["id"]))
	for u in R.B["units"]:
		b.views[u["id"]].code = Hud.BattlePlanCard._code(u)
	PillCheck._warn(R)
	_show(b, b.sel)
	b._watch_hold = false
	_feed(b)
	b.handed_t = -9.0
	await _frames(3)


func _test_boss_focus_routing() -> void:
	root.size = Vector2i(1920, 1080)
	Scale.set_player(1.0)
	KeyBindings.reset_all()
	var b: Bare = await _battle(["penitent", "harrow", "warden"], ["d_boss", "d_jackal"])
	var h: Hud = b.hud

	# 3A: Clicking threat_pill opens plan_card, releases focus, and Tab/Enter/Space/G all drive the battle.
	await _setup_boss(b)
	_check(h.watch_rect().has_area() and not h.plan_card.visible, "boss warning pill visible before click")
	_click_at(h.watch_rect().get_center())
	await _frames(3)
	_check(h.plan_card.visible and root.gui_get_focus_owner() == null, "clicking threat_pill opens plan and leaves no focus")
	var first_ship: String = b.sel
	_tap_key(KEY_TAB)
	await _frames(2)
	_check(b.sel != first_ship and b.sel != "", "Tab after clicking threat_pill switches to next ready ship")
	var turn_ship: String = b.sel
	var old_facing: int = int(b.api.unit(turn_ship)["facing"])
	_tap_key(KEY_Q)
	await _frames(2)
	_check(b.plan != null, "Q plans a turn in place")
	b.hold = true
	_tap_key(KEY_ENTER)
	await _frames(3)
	_check(b.plan == null and int(b.api.unit(turn_ship)["facing"]) != old_facing, "Enter after clicking threat_pill commits planned turn")
	# Space ends idle ship after clicking threat_pill.
	await _setup_boss(b)
	_click_at(h.watch_rect().get_center())
	await _frames(3)
	var space_ship: String = b.sel
	b.handed_t = -9.0
	b.hold = true
	_tap_key(KEY_SPACE)
	await _frames(3)
	_check(bool(b.api.unit(space_ship).get("activated", false)), "Space after clicking threat_pill ends idle ship")
	# G ends idle ship after clicking threat_pill.
	await _setup_boss(b)
	_click_at(h.watch_rect().get_center())
	await _frames(3)
	var g_ship: String = b.sel
	b.handed_t = -9.0
	b.hold = true
	_tap_key(KEY_G)
	await _frames(3)
	_check(bool(b.api.unit(g_ship).get("activated", false)), "G after clicking threat_pill ends idle ship")

	# 3B: Clicking battle_plan_card diagram and close X both release focus so Tab/Enter/Space/G drive the battle.
	await _setup_boss(b)
	_click_at(h.watch_rect().get_center())
	await _frames(3)
	var card_rect: Rect2 = h.plan_card.get_global_rect()
	_click_at(card_rect.get_center())
	await _frames(2)
	_check(h.plan_card.visible and root.gui_get_focus_owner() == null, "clicking plan diagram keeps card open with no lingering focus")
	var before_tab: String = b.sel
	_tap_key(KEY_TAB)
	await _frames(2)
	_check(b.sel != before_tab, "Tab after clicking plan diagram switches ship")
	_click_at(card_rect.position + h.plan_card.layout.boxes.close.get_center() * h.plan_card.k)
	await _frames(2)
	_check(not h.plan_card.visible and root.gui_get_focus_owner() == null, "clicking plan close X closes card with no focus")
	var close_ship: String = b.sel
	b.handed_t = -9.0
	b.hold = true
	_tap_key(KEY_SPACE)
	await _frames(3)
	_check(bool(b.api.unit(close_ship).get("activated", false)), "Space after clicking plan close X ends idle ship")

	# 3C: Explicit keyboard nav on threat_pill and battle_plan_card stays intact, and G still acts.
	await _setup_boss(b)
	h.threat_pill.grab_focus()
	await _frames(2)
	_tap_key(KEY_ENTER)
	await _frames(2)
	_check(h.plan_card.visible, "focused threat_pill + Enter opens plan_card")
	_tap_key(KEY_TAB)
	await _frames(2)
	_check(root.gui_get_focus_owner() == h.plan_card, "explicit Tab from focused threat_pill reaches open plan_card")
	_tap_key(KEY_SPACE)
	await _frames(2)
	_check(not h.plan_card.visible and root.gui_get_focus_owner() == null, "focused plan_card + Space closes card and releases focus")
	var after_close_ship: String = b.sel
	_tap_key(KEY_TAB)
	await _frames(2)
	_check(b.sel != after_close_ship, "Tab switches ship once focused plan_card closes")
	h.threat_pill.grab_focus()
	await _frames(2)
	var g_focused_ship: String = b.sel
	b.handed_t = -9.0
	b.hold = true
	_tap_key(KEY_G)
	await _frames(3)
	_check(bool(b.api.unit(g_focused_ship).get("activated", false)), "G still ends ship when threat_pill has focus")

	# 3D: Rebound Space and Enter route to the rebound battle order instead of being hijacked by focused pill/card.
	await _setup_boss(b)
	KeyBindings.set_binding(&"vs_brace", KEY_SPACE)
	h.threat_pill.grab_focus()
	await _frames(2)
	var brace_ship_1: String = b.sel
	b.hold = true
	_tap_key(KEY_SPACE)
	await _frames(3)
	_check(not h.plan_card.visible and bool(b.api.unit(brace_ship_1).get("braced", false)),
		"rebound Space on focused threat_pill triggers vs_brace instead of hijacking to open plan")
	KeyBindings.reset_all()
	await _setup_boss(b)
	_click_at(h.watch_rect().get_center())
	await _frames(3)
	KeyBindings.set_binding(&"vs_brace", KEY_ENTER)
	h.plan_card.grab_focus()
	await _frames(2)
	var brace_ship_2: String = b.sel
	b.hold = true
	_tap_key(KEY_ENTER)
	await _frames(3)
	_check(h.plan_card.visible and bool(b.api.unit(brace_ship_2).get("braced", false)),
		"rebound Enter on focused plan_card triggers vs_brace instead of hijacking to close plan")
	KeyBindings.reset_all()

	# 3E: Modal priority over threat_pill and battle_plan_card.
	await _setup_boss(b)
	var main: Node = PillCheck.StandInMain.new()
	root.add_child(main)
	var pause: CanvasLayer = PillCheck.PauseMenu.open(main, {"pause": true, "exits": []})
	h.hold_menu(pause)
	await _frames(3)
	var fake_enter := InputEventKey.new()
	fake_enter.keycode = KEY_ENTER
	fake_enter.pressed = true
	h.threat_pill._gui_input(fake_enter)
	_check(not h.plan_card.visible, "open modal blocks threat_pill activation")
	pause.close()
	await _frames(3)
	main.free()

	_close(b)
	_item("BOSS_FOCUS", "Boss-fight Tab/Enter/Space/G routing, explicit nav, rebinds and modal priority verified")


# ---------------------------------------------------------------- 4. map3d keys after left-rail focus

func _test_map3d_rail_focus_keys() -> void:
	root.size = Vector2i(1920, 1080)
	Scale.set_player(1.0)
	var c := Campaign.new()
	var err: String = c.load_tables()
	_check(err == "", "campaign tables load: " + err)
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	for seed_value in range(1, 40):
		c.rng.rnd_seed(seed_value)
		c.newRun("vex", "sunward")
		c.ACT_enterNode(c.availableNodes()[0])
		if c.availableNodes().size() >= 2:
			break
	c.mapScreen()
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.bind(c)
	ui.teaching.disabled = true
	var chart: Map3D = ui.map3d as Map3D
	await _frames(4)
	var deadline: int = Time.get_ticks_msec() + 30000
	while chart.loading and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(not chart.loading and ui._routes.size() >= 2 and chart._kb_order.size() >= 2, "seeded campaign map ready")
	if chart._arrival_tween != null:
		chart._arrival_tween.kill()
	chart._cam_focus = Vector3.ZERO
	chart._cam_zoom = 1.0
	chart._live_frame(0.5)
	chart.set_process(false)
	await _frames(4)

	# Click Route1 on the left rail (picking it from Route2) so focus lives on the rail and Route1 previews on map3d.
	var first_route: String = str(ui._routes[0]["id"])
	var second_route: String = str(ui._routes[1]["id"])
	ui.pick_route(second_route)
	await _frames(4)
	var r1: Button = ui._rail_host.find_child("Route1", true, false) as Button
	_check(r1 != null, "Route1 exists on left rail")
	if r1 != null:
		_map_click(r1.get_global_rect().get_center())
		await _frames(4)
		var cur_r1: Button = ui._rail_host.find_child("Route1", true, false) as Button
		_check(ui.picked == first_route and cur_r1 != null and root.gui_get_focus_owner() == cur_r1,
			"clicking Route1 leaves focus on left rail (picked=%s, focus=%s)" % [ui.picked, root.gui_get_focus_owner()])
		var z0: float = chart._uz_t
		_tap_key(KEY_EQUAL)
		await _frames(2)
		_check(is_equal_approx(chart._uz_t, z0 * 0.88), "= zooms in once after rail focus (%.4f -> %.4f)" % [z0, chart._uz_t])
		_tap_key(KEY_MINUS)
		await _frames(2)
		_check(is_equal_approx(chart._uz_t, z0), "- zooms out once after rail focus (%.4f)" % chart._uz_t)
		_tap_key(KEY_EQUAL)
		chart.pan_by(Vector3(10.0, 0.0, 5.0))
		await _frames(2)
		_tap_key(KEY_HOME)
		await _frames(2)
		_check(is_equal_approx(chart._uz_t, 1.0) and chart._pan_t == Vector3.ZERO, "Home resets zoom and pan after rail focus")
		# Arrow stop-walking from focused left-rail route advances exactly one stop without duplicate moves.
		var idx0: int = chart._kb_order.find(chart._hot)
		_check(idx0 >= 0 and chart._hot == first_route, "Route1 previewed on map before arrow walk (%s, want %s)" % [chart._hot, first_route])
		if idx0 >= 0:
			var want_next: String = str(chart._kb_order[(idx0 + 1) % chart._kb_order.size()])
			_tap_key(KEY_RIGHT)
			await _frames(3)
			_check(chart._hot == want_next and chart._hot_by_key and root.gui_get_focus_owner() == chart,
				"Right arrow walks exactly one stop after rail focus (%s, want %s)" % [chart._hot, want_next])
			_tap_key(KEY_LEFT)
			await _frames(3)
			_check(chart._hot == str(chart._kb_order[idx0]), "Left arrow walks back exactly one stop without duplicate move")

	# Non-route left-rail button focus (HideFleet) also allows zoom, Home, and arrows.
	var hide_btn: Button = ui._rail_host.find_child("HideFleet", true, false) as Button
	if hide_btn != null:
		chart.clear_keyboard_preview()
		hide_btn.grab_focus()
		await _frames(2)
		var z1: float = chart._uz_t
		_tap_key(KEY_EQUAL)
		await _frames(2)
		_check(is_equal_approx(chart._uz_t, z1 * 0.88), "= zooms after HideFleet focus")
		_tap_key(KEY_HOME)
		await _frames(2)
		_check(is_equal_approx(chart._uz_t, 1.0), "Home resets after HideFleet focus")
		_tap_key(KEY_RIGHT)
		await _frames(3)
		_check(chart._hot != "" and chart._hot_by_key and root.gui_get_focus_owner() == chart, "Right arrow walks stops after HideFleet focus")

	# Focused text control keeps Home, =/-, and arrows.
	var field := LineEdit.new()
	field.size = Vector2(240.0, 36.0)
	root.add_child(field)
	field.grab_focus()
	await _frames(2)
	chart._uz_t = 0.75
	chart.pan_by(Vector3(6.0, 0.0, 3.0))
	var uz_text: float = chart._uz_t
	var pan_text: Vector3 = chart._pan_t
	var hot_text: String = chart._hot
	for code: Key in [KEY_HOME, KEY_EQUAL, KEY_MINUS, KEY_RIGHT, KEY_LEFT]:
		_tap_key(code)
	await _frames(2)
	_check(is_equal_approx(chart._uz_t, uz_text) and chart._pan_t == pan_text and chart._hot == hot_text,
		"focused LineEdit keeps Home, zoom and arrow keys")
	field.free()

	# Open campaign modal keeps Home, =/-, and arrows.
	c.show_modal("retreat", {}, [["c3retreatNo", "", 1], ["c3retreatYes", "", 1]])
	await _frames(4)
	var uz_modal: float = chart._uz_t
	var pan_modal: Vector3 = chart._pan_t
	var hot_modal: String = chart._hot
	for code: Key in [KEY_HOME, KEY_EQUAL, KEY_MINUS, KEY_RIGHT, KEY_DOWN]:
		_tap_key(code)
	await _frames(2)
	_check(is_equal_approx(chart._uz_t, uz_modal) and chart._pan_t == pan_modal and chart._hot == hot_modal,
		"open modal keeps Home, zoom and arrow keys")
	c.close_modal()
	await _frames(4)
	ui.queue_free()
	await _frames(4)
	_item("MAP3D_KEYS", "map3d Home, =/- and arrows work after rail focus without duplicates or stealing from text/modals")


# ---------------------------------------------------------------- 4B. Seeded stationary-pointer arrow walk + Hunter one-card proof

func _pick_walk_seeds(probe: Campaign) -> Array[int]:
	var hunter_seed: int = -1
	var wide_seed: int = -1
	var extra_seeds: Array[int] = []
	for seed_value in range(1, 80):
		probe.rng.rnd_seed(seed_value)
		probe.newRun("vex", "sunward")
		probe.ACT_enterNode(probe.availableNodes()[0])
		var avail: Array = probe.availableNodes()
		if avail.size() < 2:
			continue
		var sorted: Array = avail.duplicate()
		sorted.sort_custom(func(a: Variant, b: Variant) -> bool:
			var ya: float = float(probe.z0(probe.findNode(str(a)).get("y")))
			var yb: float = float(probe.z0(probe.findNode(str(b)).get("y")))
			return ya < yb if ya != yb else avail.find(a) < avail.find(b))
		var second_node: Dictionary = probe.findNode(str(sorted[1]))
		var second_fight: bool = str(second_node.get("type", "")) in ["battle", "elite"]
		if hunter_seed < 0 and second_fight:
			hunter_seed = seed_value
		elif wide_seed < 0 and avail.size() >= 3:
			wide_seed = seed_value
		elif extra_seeds.size() < 3:
			extra_seeds.append(seed_value)
		if hunter_seed >= 0 and wide_seed >= 0 and extra_seeds.size() >= 1:
			break
	var out: Array[int] = []
	if hunter_seed >= 0:
		out.append(hunter_seed)
	if wide_seed >= 0 and not out.has(wide_seed):
		out.append(wide_seed)
	for s: int in extra_seeds:
		if out.size() >= 3:
			break
		if not out.has(s):
			out.append(s)
	return out


func _test_map3d_stationary_pointer_walk() -> void:
	root.size = Vector2i(1920, 1080)
	Scale.set_player(1.0)
	var probe := Campaign.new()
	_check(probe.load_tables() == "", "campaign tables load for walk seeds")
	probe.persist_on = false
	probe.fixed_clock = true
	probe.teaching_tips = false
	var walk_seeds: Array[int] = _pick_walk_seeds(probe)
	_check(walk_seeds.size() == 3, "found 3 distinct seeded maps for stationary-pointer walk (%s)" % [walk_seeds])
	var hunter_checked := false
	for seed_idx in walk_seeds.size():
		var seed_value: int = walk_seeds[seed_idx]
		var c := Campaign.new()
		_check(c.load_tables() == "", "seed %d tables load" % seed_value)
		c.persist_on = false
		c.fixed_clock = true
		c.teaching_tips = false
		c.rng.rnd_seed(seed_value)
		c.newRun("vex", "sunward")
		c.ACT_enterNode(c.availableNodes()[0])
		if seed_idx == 0:
			var hunter_state: Dictionary = c.ensureHunter()
			hunter_state["met"] = 0.0
			hunter_state["dead"] = false
			c.RUN["hunterClock"] = 1.0
			c.RUN["hunterStrike"] = true
		c.mapScreen()
		var ui := CampaignUI.new()
		root.add_child(ui)
		ui.bind(c)
		ui.teaching.disabled = true
		var chart: Map3D = ui.map3d as Map3D
		await _frames(4)
		var deadline: int = Time.get_ticks_msec() + 30000
		while chart.loading and Time.get_ticks_msec() < deadline:
			await process_frame
		if chart._arrival_tween != null:
			chart._arrival_tween.kill()
		chart._cam_focus = Vector3.ZERO
		chart._cam_zoom = 1.0
		chart._live_frame(0.5)
		chart.set_process(true)
		await _frames(4)
		var avail: Array = c.availableNodes()
		var n_order: int = chart._kb_order.size()
		_check(not chart.loading and ui._routes.size() >= 2 and n_order > ui._routes.size(),
			"seed %d live map ready (routes=%d, order=%d)" % [seed_value, ui._routes.size(), n_order])
		var first_route: String = str(ui._routes[0]["id"])
		var second_route: String = str(ui._routes[1]["id"])
		var idx0: int = chart._kb_order.find(first_route)
		_check(idx0 >= 0, "seed %d Route1 in _kb_order" % seed_value)

		# 1. Click Route1 (changing pick from Route2), wait 10 frames, then press Left: first Left must not be lost.
		ui.pick_route(second_route)
		await _frames(4)
		var r1: Button = ui._rail_host.find_child("Route1", true, false) as Button
		_check(r1 != null, "seed %d Route1 present" % seed_value)
		if r1 != null and idx0 >= 0:
			_map_click(r1.get_global_rect().get_center())
			await _frames(10)
			var want_left0: String = str(chart._kb_order[(idx0 - 1 + n_order) % n_order])
			_tap_key(KEY_LEFT)
			await _frames(10)
			_check(chart._hot == want_left0 and chart._hot_by_key and root.gui_get_focus_owner() == chart and ui.picked == first_route,
				"seed %d first Left after pick-change click lands on %s (got hot=%s, pick=%s)" % [seed_value, want_left0, chart._hot, ui.picked])

			# 2. Click Route1 again and leave pointer stationary on Route1. Walk Right past all next jumps onto further stops,
			#    waiting 10 frames between presses, then walk Left all the way back.
			var r1_again: Button = ui._rail_host.find_child("Route1", true, false) as Button
			_map_click(r1_again.get_global_rect().get_center())
			await _frames(6)
			_check(chart._hot == first_route and ui.picked == first_route, "seed %d Route1 active before multi-step walk" % seed_value)
			var max_avail_step: int = 0
			for route_row: Variant in ui._routes:
				var rid: String = str((route_row as Dictionary)["id"])
				var r_idx: int = chart._kb_order.find(rid)
				if r_idx >= 0:
					max_avail_step = maxi(max_avail_step, (r_idx - idx0 + n_order) % n_order)
			var steps_right: int = mini(max_avail_step + 2, n_order - 1)
			var expected_pick: String = first_route
			var reached_distant := false
			for step in range(1, steps_right + 1):
				_tap_key(KEY_RIGHT)
				await _frames(10)
				var want_id: String = str(chart._kb_order[(idx0 + step) % n_order])
				if avail.has(want_id):
					expected_pick = want_id
				else:
					reached_distant = true
				var row_card: Control = ui.find_child("RowHoverCard", true, false) as Control
				var row_open: bool = row_card != null and row_card.is_visible_in_tree()
				_check(chart._hot == want_id and chart._hot_by_key and root.gui_get_focus_owner() == chart and ui.picked == expected_pick
					and not row_open and _map_boxes(ui, chart) <= 1,
					"seed %d Right step %d -> %s (got hot=%s, pick=%s, row_open=%s, boxes=%d)" % [
						seed_value, step, want_id, chart._hot, ui.picked, row_open, _map_boxes(ui, chart)])
			_check(reached_distant, "seed %d Right walk reached distant stops past all next jumps" % seed_value)
			for back in range(1, steps_right + 1):
				_tap_key(KEY_LEFT)
				await _frames(10)
				var want_back: String = str(chart._kb_order[(idx0 + steps_right - back) % n_order])
				if avail.has(want_back):
					expected_pick = want_back
				var row_card_b: Control = ui.find_child("RowHoverCard", true, false) as Control
				var row_open_b: bool = row_card_b != null and row_card_b.is_visible_in_tree()
				_check(chart._hot == want_back and chart._hot_by_key and ui.picked == expected_pick and not row_open_b and _map_boxes(ui, chart) <= 1,
					"seed %d Left back step %d -> %s (got hot=%s, pick=%s, boxes=%d)" % [
						seed_value, back, want_back, chart._hot, ui.picked, _map_boxes(ui, chart)])

			# 3. On seed 0 (Hunter on Route2): leave pointer stationary on Route1, arrow to Hunter Route2, advance tooltip clock
			#    past hover delay (must show ONLY Hunter card), then move real pointer to Route2 (must switch to Route2 row card),
			#    then confirm programmatic show_now still works (stop_card_check contract).
			if seed_idx == 0:
				_check(bool(chart._nodes[second_route].get("hunter", false)), "seed %d Route2 holds Hunter" % seed_value)
				var r1_h: Button = ui._rail_host.find_child("Route1", true, false) as Button
				ui.pick_route(second_route)
				await _frames(4)
				r1_h = ui._rail_host.find_child("Route1", true, false) as Button
				_map_click(r1_h.get_global_rect().get_center())
				await _frames(4)
				var hunter_steps: int = (chart._kb_order.find(second_route) - idx0 + n_order) % n_order
				for _hs in hunter_steps:
					_tap_key(KEY_RIGHT)
					await _frames(4)
				if is_instance_valid(ui._row_tips):
					ui._row_tips.advance(1.0)
				await _frames(6)
				if is_instance_valid(ui._row_tips):
					ui._row_tips.advance(1.0)
				await _frames(4)
				var row_card_h: Control = ui.find_child("RowHoverCard", true, false) as Control
				var row_open_h: bool = row_card_h != null and row_card_h.is_visible_in_tree()
				_check(chart._hot == second_route and chart._hot_by_key and chart.card.visible and not row_open_h and _map_boxes(ui, chart) == 1,
					"seed %d Hunter Route2 keeps single map card past hover delay (card=%s, row=%s, boxes=%d)" % [
						seed_value, chart.card.visible, row_open_h, _map_boxes(ui, chart)])
				var r2_live: Button = ui._rail_host.find_child("Route2", true, false) as Button
				_check(r2_live != null, "seed %d live Route2 button exists for pointer takeover" % seed_value)
				if r2_live != null:
					_map_hover(r2_live.get_global_rect().get_center())
					await _frames(4)
					if is_instance_valid(ui._row_tips):
						ui._row_tips.advance(1.0)
					await _frames(4)
					var row_card_m: Control = ui.find_child("RowHoverCard", true, false) as Control
					var row_open_m: bool = row_card_m != null and row_card_m.is_visible_in_tree()
					_check(not chart._hot_by_key and chart._hot == second_route and not chart.card.visible and row_open_m and _map_boxes(ui, chart) == 1,
						"seed %d real pointer move to Route2 takes over with single row card (card=%s, row=%s, boxes=%d)" % [
							seed_value, chart.card.visible, row_open_m, _map_boxes(ui, chart)])
					var r1_back: Button = ui._rail_host.find_child("Route1", true, false) as Button
					if r1_back != null:
						_map_hover(r1_back.get_global_rect().get_center())
						await _frames(4)
						if is_instance_valid(ui._row_tips):
							ui._row_tips.advance(1.0)
						await _frames(4)
						var row_card_r1: Control = ui.find_child("RowHoverCard", true, false) as Control
						var row_open_r1: bool = row_card_r1 != null and row_card_r1.is_visible_in_tree()
						_check(not chart._hot_by_key and chart._hot == first_route and not chart.card.visible and row_open_r1 and _map_boxes(ui, chart) == 1,
							"seed %d moving pointer back to Route1 opens Route1 row card cleanly (hot=%s, card=%s, row=%s)" % [
								seed_value, chart._hot, chart.card.visible, row_open_r1])
				# Programmatic show_now with pointer off rail still opens row card and hides map card (stop_card_check parity).
				_map_hover(Vector2(1200.0, 540.0))
				await _frames(2)
				_tap_key(KEY_RIGHT)
				await _frames(4)
				_tap_key(KEY_RIGHT)
				await _frames(4)
				ui._row_tips.manual = true
				ui._row_tips.show_now(ui._rows[0]["btn"])
				await _frames(4)
				_check(not chart.card.visible and _map_boxes(ui, chart) == 1,
					"seed %d programmatic show_now opens row card cleanly after arrow walk (card=%s, boxes=%d)" % [
						seed_value, chart.card.visible, _map_boxes(ui, chart)])
				hunter_checked = true
		ui.queue_free()
		await _frames(4)
	_check(hunter_checked, "Hunter one-card and pointer takeover proof ran")
	_item("MAP3D_WALK", "seeded stationary-pointer arrow walks reach distant stops, keep one card on Hunter, and yield to real motion/show_now")


# ---------------------------------------------------------------- 5. yard_offers keypad hotkeys KP_1..KP_9

func _test_yard_offers_keypad() -> void:
	root.size = Vector2i(1920, 1080)
	Scale.set_player(1.0)
	var c := Campaign.new()
	_check(c.load_tables() == "", "campaign tables load for yard")
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	c.seed_rng(4821)
	c.newRun("vex", "sunward")
	c.RUN["fleet"] = [c.newShip("warden"), c.newShip("warden")]
	c.RUN["flagUid"] = c.RUN["fleet"][0]["uid"]
	c.RUN["credits"] = 900
	c.RUN["sector"] = 3
	c.RUN["inventory"] = ["drive", "gyro", "drive", "gyro", "drive", "gyro"]
	c.RUN["relics"] = []
	c.RUN["cpCap"] += c.fleetCP() - c.commandCap()
	c.modal_d = null
	var stock := {"hulls": ["warden"], "cap": [], "mods": ["prow", "hangar", "auspex"], "sold": [2]}
	c.shipyardScreen({"type": "shipyard", "id": "SY4989", "stock": stock})
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.C = c
	ui.use_3d_map = false
	ui.set_process(false)
	ui.teaching = Tips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	ui._rescale()
	ui.render()
	await _frames(4)
	var yards: Array = ui.page_box.get_children().filter(func(n: Node) -> bool: return n is Shipyard and not n.is_queued_for_deletion())
	_check(yards.size() == 1, "shipyard rendered")
	if yards.size() == 1:
		var yard: Shipyard = yards[0] as Shipyard
		var offers: Control = yard._offers
		_check(offers.hexes.size() >= 9 and offers.hexes[2].disabled, "yard has 9+ offers with slot 2 sold")
		_tap_key(KEY_KP_1)
		await _frames(2)
		_check(offers.picked == offers.hexes[0] and root.gui_get_focus_owner() == offers.hexes[0], "KP_1 selects offer 0")
		_tap_key(KEY_KP_2)
		await _frames(2)
		_check(offers.picked == offers.hexes[1], "KP_2 selects offer 1")
		_tap_key(KEY_KP_3)
		await _frames(2)
		_check(offers.picked == offers.hexes[1], "KP_3 ignores disabled sold offer 2")
		_tap_key(KEY_KP_4)
		await _frames(2)
		_check(offers.picked == offers.hexes[3], "KP_4 selects held offer 3")
		_tap_key(KEY_KP_9)
		await _frames(2)
		_check(offers.picked == offers.hexes[8], "KP_9 selects offer 8")
		_tap_key(KEY_1)
		await _frames(2)
		_check(offers.picked == offers.hexes[0], "top-row 1 still selects offer 0")
		_tap_key(KEY_KP_2, true)
		await _frames(2)
		_check(offers.picked == offers.hexes[0], "Ctrl+KP_2 is ignored")
		c.show_modal("retreat", {}, [["c3retreatNo", "", 1], ["c3retreatYes", "", 1]])
		await _frames(3)
		_tap_key(KEY_KP_4)
		await _frames(2)
		_check(offers.picked == offers.hexes[0], "KP_4 ignored while modal is open")
		c.close_modal()
		await _frames(3)
	ui.queue_free()
	await _frames(4)
	_item("YARD_KP", "yard_offers accepts KP_1..KP_9 alongside top-row digits and honors disabled/modifier/modal guards")
