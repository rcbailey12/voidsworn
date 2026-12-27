extends SceneTree
# Issue 4663 (UI-DESLOP-CRAFT-1 PR 2): the shared feel pieces on the screens that use them. The pieces alone are checked in
# ui/theme/test/t3_kit_check.gd (sections 8 to 11); here real mouse events go in, so the engine itself
# says which row the pointer is on, and the hover clock is stepped by hand.
#   P  the pause menu over a live 3D scene: the scene softens with the scrim, Settings and Key bindings share it without a
#      pulse, a rebuild keeps it, and Resume gives back the camera's own lens; Low graphics and Reduce Motion.
#   M  the sector map: a route row lights at once and its card waits, the next row's card does not, a fleet row's card
#      survives a diagonal across the row below, a stop met on the way takes over, a rebuilt page keeps no old card.
#   D  a dialog over the map: the map softens, a redraw does not pulse, closing gives it back; the pause menu over it.
#   Y  the Shipyard: a gun row and its cone light at once and the card waits, sweeping is instant, the trip to the card
#      crosses a row, the stat tiles share the clock, a tab change drops the card, and a dialog softens the live bay. A
#      card opened with Tab stays the keyboard's when the pointer comes onto the same row and the window is then lost.
#   R  the four findings of the first review of PR 4676: a scene torn down under two open menus, a list rebuilt under the
#      pointer, a trip to a card that turns back (720p to 4K), and a pointer that leaves the window from a card.
#   W  the two of the second review: the focus or the pointer leaves the window while a card is waiting, open or queued, and
#      the engine puts the pointer back on a route from inside that route's own goodbye.
#   T  the Shipyard's own layout: its stat tiles and gun rows still answer the pointer and Tab after a real click through the
#      other tabs and back, and the first card of a new yard is its settled size from its first frame.
#   S  hovering and staging change no byte of the run (RULEBOOK 9.9), and none of it reads the screen back (9.2).
#   godot --headless --path godot --script res://ui/test/ui_deslop_feel_a_check.gd
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "unsafe_property_access", "unsafe_cast")
const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const PauseMenu := preload("res://ui/pause_menu.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")
const SCRATCH := "user://ui_deslop_feel_a.json"   # never the player's own map prefs
const OFF := Vector2(2, 2)
const SECTIONS := 9
const SIZES := [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(3840, 2160)]


class FakeMain extends Node:
	var settings := {"sound": false, "music": false, "quality": "max", "fullscreen": false, "tips": true, "ui_scale": 1.0,
		"reduce_motion": false}

	func has_campaign() -> bool: return false
	func campaign_has_save() -> bool: return false
	func world_bc7_available() -> bool: return true
	func _note_up() -> bool: return false
	func apply_volumes() -> void: pass
	func save_settings() -> void: pass


var main: FakeMain
var C: Campaign
var ui: CampaignUI
var passed := 0
var fails := 0
var finished := 0


func _initialize() -> void:
	GUARD.arm(self, "ui_deslop_feel_a_check", 180.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if ok: passed += 1
	else: fails += 1


func frames(n := 3) -> void:
	for i in n: await process_frame


func point(at: Vector2) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	Input.parse_input_event(motion)   # through the whole input path, so the engine's own idea of the mouse agrees
	Input.flush_buffered_events()


func centre(c: Control) -> Vector2:
	return c.get_global_rect().get_center()


func lens(camera: Camera3D) -> CameraAttributesPractical:
	return T3.StageFocus.lens_on(camera)


# Fully out of focus, at the strength this picture's size asks for.
func soft(camera: Camera3D) -> bool:
	return is_equal_approx(lens(camera).dof_blur_amount, T3.StageFocus.amount_for(camera, T3.STAGE_BLUR))


# The stage of an overlay, on a clock the check steps by hand.
func stage_of(host: Node) -> T3.StageFocus:
	var stage := T3.stage_focus(host)
	stage.manual = true
	return stage


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	CampaignUI.prefs_path = SCRATCH
	var prefs := FileAccess.open(SCRATCH, FileAccess.WRITE)
	prefs.store_string(JSON.stringify({"quality": "low", "fleet_hidden": false}))
	prefs.close()
	main = FakeMain.new()
	main.name = "Main"
	root.add_child(main)
	await _pause()
	await _scene_torn_down()
	await _open_map()
	await _map_hover()
	await _map_review()
	await _window_loss()
	await _map_dialog()
	await _shipyard()
	await _yard_layout()
	_source_rules()
	check(finished == SECTIONS, "every section ran to its end (%d of %d)" % [finished, SECTIONS])
	ui.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(SCRATCH))
	StaticCaches.clear_all()
	print("ui_deslop_feel_a_check: %s (%d passed, %d failed)" % ["PASS" if fails == 0 else "FAIL", passed, fails])
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- P: the pause menu
func _pause() -> void:
	var world := Node3D.new()
	root.add_child(world)
	var camera := Camera3D.new()
	world.add_child(camera)
	camera.current = true
	var own := CameraAttributesPractical.new()   # the battle rig keeps one of these on its camera
	own.exposure_multiplier = 1.25
	own.dof_blur_amount = 0.045
	camera.attributes = own
	var menu := PauseMenu.open(main, {"pause": true})
	var stage := stage_of(menu)
	var scrim: ColorRect = menu.root.find_child("PauseScrim", true, false)
	stage.advance(T3.STAGE_TIME * 0.4)
	check(paused and stage.level() > 0.0 and stage.level() < 1.0 and scrim.self_modulate.a < 1.0 and is_equal_approx(scrim.color.a, PauseMenu.SCRIM_A), "P: in a paused battle the dim and the blur rise together")
	stage.advance(1.0)
	check(lens(camera) != null and lens(camera).dof_blur_far_enabled and soft(camera) and is_equal_approx(lens(camera).exposure_multiplier, 1.25) and scrim.self_modulate.a == 1.0, "P: the battle behind the menu is out of focus at its own exposure")
	check(camera.attributes == own and is_equal_approx(own.dof_blur_amount, 0.045) and not own.dof_blur_far_enabled, "P: the rig's own lens is untouched")
	menu.open_settings()
	var settings := stage_of(menu.settings_panel)
	settings.advance(0.0)
	check(settings.level() == 1.0 and soft(camera), "P: Settings opens on the blur already there")
	menu.open_key_bindings()
	await frames()
	settings.advance(0.016)
	stage.advance(0.016)
	check(not menu.settings_panel.visible and settings.level() == 1.0, "P: Key bindings stands in for Settings and the scene holds")
	menu.key_bindings_drawer.free()
	menu._on_keys_closed()
	await frames()
	menu.rebuild()
	await frames()
	stage.advance(0.016)
	scrim = menu.root.find_child("PauseScrim", true, false)
	check(stage.level() == 1.0 and scrim.self_modulate.a == 1.0 and T3.stage_focus(menu) == stage, "P: a new window size redraws the menu with no pulse")
	menu.close_settings()
	await frames(2)
	check(lens(camera) != null, "P: closing Settings leaves the menu's own hold")
	menu.close()
	await frames(2)
	check(not paused and lens(camera) == null and camera.attributes == own, "P: Resume gives the battle its own lens back")
	main.settings["quality"] = "low"
	menu = PauseMenu.open(main, {})
	stage = stage_of(menu)
	stage.advance(1.0)
	scrim = menu.root.find_child("PauseScrim", true, false)
	check(lens(camera) == null and scrim.self_modulate.a == 1.0, "P: on Low graphics the menu only dims")
	menu.free()
	main.settings["quality"] = "max"
	main.settings["reduce_motion"] = true
	menu = PauseMenu.open(main, {})
	scrim = menu.root.find_child("PauseScrim", true, false)
	check(T3.stage_focus(menu).level() == 1.0 and scrim.self_modulate.a == 1.0, "P: Reduce Motion has blur and dim whole in the opening frame")
	menu.free()
	main.settings["reduce_motion"] = false
	world.free()
	finished += 1


# R1: with Settings open over Pause, the menu closes and the battle scene goes in the same frame. A script error on the way
# fails the whole check (check_guard.gd).
func _scene_torn_down() -> void:
	for parked in [false, true]:   # the scene is freed, or only taken out of the tree
		var world := Node3D.new()
		root.add_child(world)
		var camera := Camera3D.new()
		world.add_child(camera)
		camera.current = true
		var own := CameraAttributesPractical.new()
		camera.attributes = own
		var sent := [null]
		var host := Control.new()   # stands in for a Settings drawer that outlives the menu by a frame or more
		root.add_child(host)
		var menu := PauseMenu.open(main, {"pause": true})
		menu.open_settings()
		stage_of(menu).advance(1.0)
		stage_of(menu.settings_panel).advance(1.0)
		var last := stage_of(host)
		last.advance(0.0)
		last.lens_sent.connect(func(_camera, attributes): sent[0] = attributes)
		check(soft(camera), "R1: three overlays share the scene's lens")
		menu.close()
		root.remove_child(world)
		if not parked: world.queue_free()
		await frames(2)
		if parked:
			check(lens(camera) != null and sent[0] == null, "R1: the last overlay still answers for a scene that is out of the tree")
			last.advance(0.016)
			check(lens(camera) == null and sent[0] == own and camera.attributes == own, "R1: and hands the scene its own lens back")
			world.free()
		else:
			check(not is_instance_valid(camera) and last.cameras().is_empty(), "R1: a freed scene leaves nothing behind")
		host.free()
	finished += 1


# ---------------------------------------------------------------- M: the sector map's rows
func _open_map() -> void:
	C = Campaign.new()
	check(C.load_tables().is_empty(), "M: the campaign tables load")
	C.persist_on = false
	C.fixed_clock = true
	C.teaching_tips = false
	for seed_value in range(1, 80):   # a map with three next jumps
		C.rng.rnd_seed(seed_value)
		C.newRun("vex", "sunward")
		C.ACT_enterNode(C.availableNodes()[0])
		if C.availableNodes().size() >= 3: break
	C.mapScreen()
	ui = CampaignUI.new()
	root.add_child(ui)
	ui.bind(C)
	var deadline := Time.get_ticks_msec() + 60000
	await frames(4)
	while ui.map3d.loading and Time.get_ticks_msec() < deadline: await process_frame
	await frames(6)


func _map_card() -> Panel:
	return ui._rail_host.find_child("RowHoverCard", true, false)


func _map_hover() -> void:
	var before := JSON.stringify(C.RUN)
	var tips := ui._row_tips
	tips.manual = true
	var card := _map_card()
	var ids: Array = ui._rows.map(func(r): return r["id"])
	var rows: Array = ui._rows.map(func(r): return r["btn"])
	check(rows.size() >= 3, "M: the map shows three next jumps (%d)" % rows.size())
	var places: Array = rows.map(func(r): return r.get_global_rect())
	point(OFF)
	point(centre(rows[0]))
	check(ui.lit_route == ids[0] and not card.visible, "M: a route lights its stop as the pointer arrives, before its card")
	tips.advance(T3.TIP_INITIAL_DELAY - 0.02)
	check(not card.visible, "M: the first card waits")
	tips.advance(0.03)
	var words: String = card._label.text
	check(card.visible and words != "", "M: then opens")
	point(centre(rows[1]))
	check(card.visible and card._label.text != words and ui.lit_route == ids[1], "M: the next route's card is there on the pointer's own event")
	check(card.get_global_rect().position.x > rows[1].get_global_rect().end.x and rows.map(func(r): return r.get_global_rect()) == places, "M: the card sits clear of the rows and no row moved")
	point(OFF)
	check(not card.visible and ui.lit_route == "", "M: leaving puts out the card and the light")
	# the fleet rows share the card and the clock
	var fleet: Array = ui.page_box.find_child("FleetScroll", true, false).get_child(0).get_children()
	check(fleet.size() >= 2 and fleet.all(func(r): return r.tooltip_text == ""), "M: the fleet rows have no second, slower tooltip")
	point(centre(fleet[0]))
	check(card.visible and card._label.text.replace("\n", " ").contains(str(C.RUN["fleet"][0]["name"])), "M: a fleet row in the same sweep opens at once, with the ship's own words (%s)" % card._label.text.left(40))
	# down and right to its card, across the row below
	var from := Vector2(fleet[0].get_global_rect().end.x - 40.0, fleet[0].get_global_rect().end.y - 3.0)
	var to := Vector2(card.get_global_rect().position.x + 4.0, card.get_global_rect().end.y - 6.0)
	var crossed := from.lerp(to, 0.25)
	check(fleet[1].get_global_rect().has_point(crossed), "M: the way to the card crosses the next ship's row (%s in %s)" % [crossed, fleet[1].get_global_rect()])
	words = card._label.text
	point(from)
	tips.advance(0.016)
	for at: float in [0.12, 0.25, 0.4, 0.7, 1.0]:
		point(from.lerp(to, at))
		tips.advance(0.016)
		check(card.visible and card._label.text == words, "M: %d%% of the way to the card, it is still this ship's" % int(at * 100.0))
	tips.advance(3.0)
	check(card.visible, "M: the card stays while it is read")
	# a stop on the map under the travelling pointer has a card of its own
	point(centre(rows[0]))
	tips.advance(0.016)
	check(card.visible and card._label.text != words, "M: off that card and onto a route, the route's card is next")
	var gap := Vector2(rows[0].get_global_rect().end.x, card.get_global_rect().position.x)
	var open_map := Vector2.INF
	for x in range(int(gap.x) + 2, int(gap.y) - 2, 4):   # between the row and its card, on open space
		if ui.map3d._node_at(Vector2(x, centre(rows[0]).y)) == "": open_map = Vector2(x, centre(rows[0]).y)
	check(open_map.is_finite(), "M: open map lies between a route and its card (%s)" % open_map)
	point(open_map)
	check(tips.is_holding(rows[0]) and card.visible, "M: a pointer on its way to a route's card holds it")
	ui.map_hot_changed("")
	check(card.visible and ui.lit_route == ids[0], "M: open space on the map does not put the route out meanwhile")
	ui.map_hot_changed(ids[2])
	check(not card.visible and ui.lit_route == ids[2], "M: a stop met on the way takes over")
	ui.map_hot_changed("")
	# stopping on the row below is a change of mind
	point(OFF)
	tips.advance(1.0)
	point(centre(fleet[0]))
	tips.advance(0.3)
	point(from)
	tips.advance(0.016)
	point(crossed)
	tips.advance(T3.TIP_DWELL + 0.01)
	check(card.visible and card._label.text != words, "M: stopping on the row below opens that ship's card")
	# the page is rebuilt with a card up
	ui.render()
	await frames()
	check(not is_instance_valid(tips) and not _map_card().visible, "M: a redrawn map keeps no card from the old page")
	check(JSON.stringify(C.RUN) == before, "S: hovering every kind of row changed nothing in the run")
	point(OFF)
	finished += 1


# ---------------------------------------------------------------- R: the first review's findings on the map
func press(key: Key) -> void:
	for down in [true, false]:
		var event := InputEventKey.new()
		event.keycode = key
		event.physical_keycode = key
		event.pressed = down
		Input.parse_input_event(event)
	Input.flush_buffered_events()


func _fleet_rows() -> Array:
	return ui._rail_host.find_child("FleetScroll", true, false).get_child(0).get_children()


# The pointer rests on the first ship's row until its card is up; returns the card's words.
func _first_ship_card(at: Vector2) -> String:
	point(OFF)
	ui._row_tips.manual = true
	ui._row_tips.advance(1.0)
	point(at)
	ui._row_tips.advance(T3.TIP_INITIAL_DELAY + 0.01)
	return _map_card()._label.text if _map_card().visible else ""


func _map_review() -> void:
	# R2: a key rebuilds the list while the pointer is on another route
	for rebuild in ["key", "page"]:
		point(OFF)
		ui.pick_route(ui._rows[0]["id"])
		await frames()
		ui._row_tips.manual = true
		var ids: Array = ui._rows.map(func(r): return r["id"])
		point(centre(ui._rows[1]["btn"]))
		check(ui.lit_route == ids[1] and ui.map3d._hot == ids[1], "R2: the pointer on route 2 lights its row and its stop")
		if rebuild == "key": press(KEY_3)
		else: ui.render()
		await frames()
		check(ui.picked == (ids[2] if rebuild == "key" else ids[0]), "R2: a %s rebuild (%s picked)" % [rebuild, ui.picked])
		point(Vector2(centre(ui._rows[0]["btn"]).x, 60.0))   # the sector header
		await frames()
		check(ui.lit_route == "" and ui.map3d._hot == "", "R2: after a %s rebuild the pointer on the header leaves no route lit, on the list ('%s') or the map ('%s')" % [rebuild, ui.lit_route, ui.map3d._hot])
	for size: Vector2i in SIZES:
		root.size = size
		await frames(8)
		ui.render()
		await frames(8)
		var k: float = size.y / 1080.0
		var tips := ui._row_tips
		var card := _map_card()
		var fleet := _fleet_rows()
		var tag := "%dp" % size.y
		# R3: 173 px toward the card, then 66 px back, all on the way across the second ship's row
		var first := Vector2(293 * k, fleet[0].get_global_rect().end.y - 3.0 * k)
		var out := Vector2(466 * k, fleet[1].get_global_rect().position.y + 7.0 * k)
		var back := Vector2(400 * k, out.y)
		var words := _first_ship_card(first)
		card = _map_card()
		check(words.contains(str(C.RUN["fleet"][0]["name"])) and fleet[1].get_global_rect().has_point(out) and fleet[1].get_global_rect().has_point(back), "R3: at %s the trip starts on the first ship and crosses the second" % tag)
		point(out)
		tips.advance(0.007)
		check(card.visible and card._label.text == words and tips.is_holding(), "R3: at %s the way out holds the first ship's card" % tag)
		point(out + Vector2(-2, 0) * k)
		tips.advance(0.007)
		check(card._label.text == words and tips.is_holding(), "R3: at %s a tremble of the hand is not a turn" % tag)
		point(back)
		check(card.visible and card._label.text != words and not tips.is_holding(), "R3: at %s turning back opens the second ship's card on the pointer's own event" % tag)
		# from a card that was read, back to a row below its own: the same rule
		_first_ship_card(first)
		point(centre(card))
		tips.advance(0.016)
		tips.advance(1.0)
		check(card.visible and card._label.text == words, "R3: at %s the pointer reached the card and reads it" % tag)
		point(back)
		check(card.visible and card._label.text != words, "R3: at %s coming off the card onto the second ship opens its card at once" % tag)
		# R4: the pointer leaves the window from the card
		for way in ["pointer", "focus"]:
			_first_ship_card(first)
			point(centre(card))
			tips.advance(0.016)
			check(card.visible and tips.is_warm(), "R4: at %s the pointer is on the card" % tag)
			if way == "pointer": root.notify_mouse_exited()
			else: root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
			check(not card.visible and tips.current() == null, "R4: at %s the card goes when the %s leaves the window" % [tag, way])
			tips.advance(T3.TIP_RESET_DELAY + 0.01)
			check(not tips.is_warm() and not tips.is_processing(), "R4: at %s the cooldown then runs out (%s)" % [tag, way])
	root.size = Vector2i(1920, 1080)
	await frames(8)
	ui.render()
	await frames(8)
	point(OFF)
	finished += 1


# ---------------------------------------------------------------- W: the window loses the pointer or the focus
# The ways the group hears of it. "exit" is what Windows sends, in the engine's order: the rows' own exits, the window's
# signal, then the notification. "signal" and "note" are its two halves, since each must do alone.
func _lose(way: String) -> void:
	if way in ["focus", "focus, then note"]: root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_OUT)
	if way == "focus": return
	if way == "focus, then note": way = "note"
	if way != "note": root.notify_mouse_exited()
	if way != "signal": root.propagate_notification(Node.NOTIFICATION_WM_MOUSE_EXIT)


# The cooldown and as long again, a frame at a time, with the engine's own echo of the mouse's last place in between.
# True when nothing opened, lit or stayed warm.
func _stays_shut(tips: T3.TooltipGroup) -> bool:
	var shut := true
	for i in 51:   # 0.816 s
		if i % 10 == 5: root.update_mouse_cursor_state()
		tips.advance(0.016)
		shut = shut and tips.current() == null and not tips.is_open() and not _map_card().visible and ui.lit_route == ""
	return shut and not tips.is_warm() and not tips.is_processing()


func _window_loss() -> void:
	for size: Vector2i in [SIZES[1], SIZES[0], SIZES[2], SIZES[3]]:
		root.size = size
		await frames(8)
		ui.render()
		await frames(8)
		var k: float = size.y / 1080.0
		var tag := "%dp" % size.y
		var tips := ui._row_tips
		tips.manual = true
		var fleet := _fleet_rows()
		var first := Vector2(293 * k, fleet[0].get_global_rect().end.y - 3.0 * k)
		var second := Vector2(466 * k, fleet[1].get_global_rect().position.y + 7.0 * k)
		for way in ["focus", "note", "signal", "exit"]:
			point(OFF)
			tips.advance(T3.TIP_RESET_DELAY + 0.01)
			point(first)
			tips.advance(0.1)
			check(tips.current() == _fleet_rows()[0] and not tips.is_open() and not tips.is_warm(), "W: at %s the first ship's card is on its way" % tag)
			_lose(way)
			check(tips.current() == null and _stays_shut(tips), "W: at %s a card still waiting never opens after the window is lost (%s)" % [tag, way])
			_first_ship_card(first)
			check(_map_card().visible and tips.current() == _fleet_rows()[0], "W: at %s the pointer rests on the first ship and its card is open" % tag)
			_lose(way)
			check(not _map_card().visible and _stays_shut(tips), "W: at %s the card under a resting pointer goes with the window (%s)" % [tag, way])
			_first_ship_card(first)
			point(second)
			check(_map_card().visible and tips.is_holding() and _fleet_rows()[1].get_global_rect().has_point(second), "W: at %s the second ship waits behind the first ship's card" % tag)
			_lose(way)
			check(not _map_card().visible and _stays_shut(tips), "W: at %s the ship that was waiting its turn does not open either (%s)" % [tag, way])
			# the mouse moves again, still on that row: a hover like any other
			point(second - Vector2(3, 0))
			check(tips.current() == _fleet_rows()[1] and not tips.is_open(), "W: at %s the next real move is a new hover (%s)" % [tag, way])
			tips.advance(T3.TIP_INITIAL_DELAY + 0.01)
			check(_map_card().visible and _map_card()._label.text.contains(str(C.RUN["fleet"][1]["name"])), "W: at %s it opens after the usual wait (%s)" % [tag, way])
			# a route: its light and its stop on the map must go with the card, whatever the engine re-sends meanwhile
			var id: String = ui._rows[1]["id"]
			for held in ["waiting", "open"]:
				for turn in 2:
					point(OFF)
					tips.advance(T3.TIP_RESET_DELAY + 0.01)
					point(centre(ui._rows[1]["btn"]))
					if held == "open": tips.advance(T3.TIP_INITIAL_DELAY + 0.01)
					check(ui.lit_route == id and ui.map3d._hot == id and tips.is_open() == (held == "open"), "W: at %s route 2 is lit with its card %s" % [tag, held])
					_lose(way)
					check(ui.lit_route == "" and ui.map3d._hot == "" and not _map_card().visible, "W: at %s losing the window puts route 2 out on the list ('%s') and the map ('%s') (%s, %s, turn %d)" % [tag, ui.lit_route, ui.map3d._hot, way, held, turn + 1])
					check(_stays_shut(tips) and ui.map3d._hot == "", "W: at %s route 2 stays out and the group cools (%s, %s, turn %d)" % [tag, way, held, turn + 1])
			await frames(2)
			check(ui.lit_route == "" and ui.map3d._hot == "" and tips.current() == null, "W: at %s nothing the engine put off brings it back (%s)" % [tag, way])
		if size != SIZES[1]: continue
		# the keyboard goes on with the pointer away: every pick rebuilds the column under the mouse's last place
		for way in ["focus", "note", "signal", "exit"]:
			point(OFF)
			ui.pick_route(ui._rows[0]["id"])
			await frames()
			ui.map3d.grab_focus()
			ui._row_tips.manual = true
			var resting := centre(ui._rows[1]["btn"])
			point(resting)
			ui._row_tips.advance(T3.TIP_INITIAL_DELAY + 0.01)
			_lose(way)
			for key: Key in [KEY_RIGHT, KEY_RIGHT, KEY_LEFT, KEY_3]:
				press(key)
				await frames()
				ui._row_tips.manual = true
				root.update_mouse_cursor_state()
				ui._row_tips.advance(T3.TIP_INITIAL_DELAY + 0.01)
				check(ui._row_tips.current() == null and not _map_card().visible and ui.lit_route == ui.map3d._hot, "W: with the window lost (%s) %s belongs to the keyboard alone: list '%s', map '%s'" % [way, OS.get_keycode_string(key), ui.lit_route, ui.map3d._hot])
			check(ui.picked == ui._rows[2]["id"] and ui.lit_route == "", "W: and 3 leaves route 3 picked with no other route lit (%s)" % way)
			point(resting + Vector2(1, 0))
			check(ui.lit_route == ui._rows[1]["id"] and ui.map3d._hot == ui.lit_route, "W: the first real move lights the route under it again (%s)" % way)
	root.size = Vector2i(1920, 1080)
	await frames(8)
	ui.render()
	await frames(8)
	point(OFF)
	finished += 1


# ---------------------------------------------------------------- D: a dialog over the map
func _ask() -> void:
	var acts := []
	C.A(acts, "abandonRun")
	C.A(acts, "closeModal")
	C.show_modal("abandon", {}, acts)
	ui.render()


func _dialog_dim() -> ColorRect:
	for child in ui.modal_box.get_children():
		if child is ColorRect and not child.is_queued_for_deletion(): return child
	return null


func _map_dialog() -> void:
	var before := JSON.stringify(C.RUN)
	var camera: Camera3D = ui.map3d.cam
	var own := camera.attributes
	var stage := stage_of(ui.modal_box)
	check(not stage.on and lens(camera) == null, "D: with no dialog the map is in focus")
	_ask()
	stage.advance(0.05)
	check(lens(camera) != null and _dialog_dim().self_modulate.a > 0.0 and _dialog_dim().self_modulate.a < 1.0, "D: a dialog starts the map's pull and its own dim")
	stage.advance(1.0)
	check(soft(camera) and camera.attributes == own, "D: the map is out of focus and its camera node is as it was")
	ui.render()
	check(stage.level() == 1.0 and _dialog_dim().self_modulate.a == 1.0, "D: a dialog that redraws does not pulse")
	var menu := PauseMenu.open(main, {})
	stage_of(menu).advance(0.0)
	check(T3.stage_focus(menu).level() == 1.0, "D: the pause menu over a dialog opens on the same blur")
	C.close_modal()
	ui.render()
	stage.advance(0.0)
	check(lens(camera) != null, "D: with the dialog gone the pause menu still holds the map")
	menu.close()
	await frames(2)
	check(lens(camera) == null and camera.attributes == own and not stage.is_processing(), "D: with both gone the map is in focus again and nothing is left running")
	check(JSON.stringify(C.RUN) == before, "S: staging a dialog changed nothing in the run")
	finished += 1


# ---------------------------------------------------------------- Y: the Shipyard
func _yard() -> Yard:
	for node in ui.page_box.find_children("*", "MarginContainer", true, false):
		if node is Yard and not node.is_queued_for_deletion(): return node
	return null


# A real Tab key, from the control before it.
func _tab_to(control: Control) -> void:
	control.find_prev_valid_focus().grab_focus()
	press(KEY_TAB)


func _shipyard() -> void:
	C.RUN["credits"] = 800.0
	C.shipyardScreen({"id": "SY-4663", "type": "shipyard", "stock": {"hulls": ["warden"], "cap": [], "mods": ["prow"], "sold": []}})
	ui.render()
	await frames(10)
	var yard := _yard()
	var before := JSON.stringify(C.RUN)
	var tips := yard._tips
	tips.manual = true
	var guns: Array = yard._row_by_weapon.values()
	var card: Control = yard._hover_card
	check(guns.size() >= 3, "Y: the flagship lists three guns (%d)" % guns.size())
	var places: Array = guns.map(func(r): return r.get_global_rect())
	point(OFF)
	tips.advance(1.0)
	point(centre(guns[0]))
	check(guns[0].get_meta("lit", false) and yard._hover_weapon_idx == 0 and not card.visible, "Y: a gun row and its cone light as the pointer arrives, before the card")
	tips.advance(T3.TIP_INITIAL_DELAY - 0.02)
	check(not card.visible, "Y: the first card waits")
	tips.advance(0.03)
	var name_0: String = yard._hover_head.text
	check(card.visible and name_0 != "", "Y: then opens")
	point(centre(guns[1]))
	check(card.visible and yard._hover_head.text != name_0 and yard._hover_weapon_idx == 1 and not guns[0].get_meta("lit", false), "Y: the next gun's card and cone are there on the pointer's own event")
	check(guns.map(func(r): return r.get_global_rect()) == places, "Y: no row moved")
	# issue 4805: the gun rows and the live bay stand behind the 3D view. The pin cards above answered the same clock.
	point(OFF)
	tips.advance(1.0)
	yard._bay3d.pressed.emit()
	await frames(4)
	guns = yard._row_by_weapon.values()
	point(centre(guns[1]))
	tips.advance(T3.TIP_INITIAL_DELAY + 0.01)
	# from the middle gun to its card, down and left across the row below
	var name_1: String = yard._hover_head.text
	var row: Rect2 = guns[1].get_global_rect()
	var from := Vector2(row.position.x + 60.0, row.end.y - 3.0)
	var to := Vector2(card.get_global_rect().end.x - 4.0, card.get_global_rect().end.y - 12.0)
	var crossed := Vector2.INF
	for i in range(1, 20):
		if guns[2].get_global_rect().has_point(from.lerp(to, i / 20.0)): crossed = from.lerp(to, i / 20.0)
	if not crossed.is_finite():   # the card hangs higher than the row below reaches: take the row above instead
		from.y = row.position.y + 3.0
		to.y = card.get_global_rect().position.y + 12.0
		for i in range(1, 20):
			if guns[0].get_global_rect().has_point(from.lerp(to, i / 20.0)): crossed = from.lerp(to, i / 20.0)
	check(crossed.is_finite(), "Y: the way to the card crosses another gun's row (%s to %s)" % [from, to])
	# the same twenty steps with the pointer alone and with the keyboard's focus on that gun, however the two met there
	var other: Vector2 = centre(guns[0]) if guns[2].get_global_rect().has_point(crossed) else centre(guns[2])
	for how in ["the pointer alone", "Tab, then the pointer", "Tab, another gun and back", "the pointer, then Tab"]:
		for ends in ["at the card", "window lost: focus", "window lost: note", "window lost: focus, then note"]:
			point(OFF)
			if guns[1].has_focus(): guns[1].release_focus()
			tips.advance(T3.TIP_RESET_DELAY + 0.01)
			if how.begins_with("Tab"): _tab_to(guns[1])
			if how == "Tab, another gun and back":
				point(other)
				check(yard._hover_head.text != name_1 and yard._hover_weapon_idx != 1, "Y: another gun under the pointer takes the card (%s)" % how)
			point(from)
			tips.advance(T3.TIP_INITIAL_DELAY + 0.01)
			if how == "the pointer, then Tab": _tab_to(guns[1])
			check(card.visible and yard._hover_head.text == name_1 and guns[1].has_focus() == (how != "the pointer alone"), "Y: the middle gun's card is open (%s)" % how)
			var held := true
			for i in range(1, 21 if ends == "at the card" else 12):
				point(from.lerp(to, i / 20.0))
				tips.advance(0.016)
				await process_frame
				held = held and card.visible and yard._hover_head.text == name_1 and yard._hover_weapon_idx == 1 and tips.current() == guns[1]
			check(held and tips.is_holding(), "Y: the card, the row light and the cone all hold on the way to the card (%s, %s)" % [how, ends])
			if ends == "at the card": continue
			_lose(ends.trim_prefix("window lost: "))
			var stays: bool = how != "the pointer alone"
			var right := true
			for i in 51:
				if i % 10 == 5: root.update_mouse_cursor_state()
				tips.advance(0.016)
				right = right and card.visible == stays and yard._hover_weapon_idx == (1 if stays else -1)
			check(right and not tips.is_holding(), "Y: a window lost on the way leaves the card to the keyboard alone (%s, %s)" % [how, ends])
			root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
		point(OFF)
		if guns[1].has_focus(): guns[1].release_focus()
		check(not card.visible and tips.current() == null, "Y: with the pointer and the focus gone it is all out (%s)" % how)
	point(from)
	tips.advance(T3.TIP_INITIAL_DELAY + 0.01)
	for i in range(1, 21):
		point(from.lerp(to, i / 20.0))
		tips.advance(0.016)
	tips.advance(3.0)
	check(card.visible, "Y: the card stays while it is read")
	# the stat tiles share the card and the clock
	var turns: Control = yard._tiles["TURNS"]["tile"]
	point(centre(turns))
	tips.advance(0.016)
	check(card.visible and yard._hover_head.text.begins_with("TURNS") and card.get_global_rect().position.y >= turns.get_global_rect().end.y - 1.0, "Y: a stat tile in the same sweep opens at once, under its row (%s)" % yard._hover_head.text)
	point(OFF)
	check(not card.visible and yard._hover_row == null, "Y: leaving puts it all out")
	# Tab opens a card, then the pointer comes onto the same control, then the window is lost
	for control: Control in [guns[0], turns]:
		var what := "gun row" if control != turns else "stat tile"
		for way in ["focus", "note", "focus, then note"]:
			tips.advance(0.1)
			_tab_to(control)
			check(control.has_focus() and card.visible and yard._hover_row == control, "Y: Tab onto a %s opens its card" % what)
			var words: String = yard._hover_head.text
			point(centre(control))
			tips.advance(0.016)
			_lose(way)
			var stayed := true
			for i in 51:
				if i % 10 == 5: root.update_mouse_cursor_state()
				tips.advance(0.016)
				stayed = stayed and card.visible and yard._hover_row == control
			check(stayed and control.has_focus() and yard._hover_head.text == words, "Y: the %s keeps the card Tab opened, with the pointer on it, when the window is lost (%s)" % [what, way])
			root.propagate_notification(Node.NOTIFICATION_WM_WINDOW_FOCUS_IN)
			point(OFF)
			tips.advance(0.016)
			check(card.visible and yard._hover_row == control, "Y: and when the pointer moves to open space afterwards (%s, %s)" % [what, way])
			control.release_focus()
			check(not card.visible and yard._hover_row == null and yard._hover_weapon_idx == -1 and tips.current() == null, "Y: it goes when the keyboard leaves the %s (%s)" % [what, way])
			for i in 5: tips.advance(0.1)
			check(not tips.is_warm(), "Y: and the group cools (%s, %s)" % [what, way])
	point(centre(guns[0]))
	yard._set_tab("refits")
	check(not card.visible and yard._hover_row == null and tips.current() == null, "Y: a tab change drops the card")
	yard._set_tab("drydock")
	point(OFF)
	check(JSON.stringify(C.RUN) == before, "S: hovering the yard changed nothing in the run")
	# a dialog over the live bay. A headless run has no hull to stand in it, so its view is switched on by hand.
	var view: SubViewport = yard._podium._vp
	(view.get_parent() as Control).show()
	await frames(2)
	var bay := view.get_camera_3d()
	var own := bay.attributes
	var stage := stage_of(ui.modal_box)
	_ask()
	await frames(2)
	yard = _yard()
	if yard._podium != null and yard._podium._vp != null: (yard._podium._vp.get_parent() as Control).show()
	bay = yard._podium._vp.get_camera_3d()
	stage.advance(1.0)
	check(lens(bay) != null and soft(bay) and bay.attributes == own, "Y: a dialog over the yard softens the live bay")
	tips = yard._tips
	yard._point_at_weapon(yard._row_by_weapon[0], 0)
	check(yard._hover_row == null, "Y: with a dialog up a row lights nothing")
	C.close_modal()
	ui.render()
	stage.advance(0.0)
	check(lens(bay) == null, "Y: closing it brings the bay back into focus")
	_yard()._bay3d.pressed.emit()
	check(_yard()._plan_on, "Y: the 3D view closes again, back to the plan bay")
	finished += 1


# ---------------------------------------------------------------- T: the Shipyard moves its tiles, and lays out its first card
func click(at: Vector2) -> void:
	point(at)
	for down in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		event.position = at
		event.global_position = at
		Input.parse_input_event(event)
	Input.flush_buffered_events()


func _new_yard(size: Vector2i, scale: float) -> Yard:
	UiScale.set_player(scale)
	root.size = size
	await frames(6)
	ui.render()
	await frames(10)
	var yard := _yard()
	yard._tips.manual = true
	point(OFF)
	yard._tips.advance(1.0)
	return yard


# Which of these controls open their own card, with the pointer and with a real Tab.
func _answering(yard: Yard, controls: Array) -> Array:
	var got := [0, 0]
	for control: Control in controls:
		for by in 2:
			point(OFF)
			if root.gui_get_focus_owner() != null: root.gui_get_focus_owner().release_focus()
			yard._tips.advance(1.0)
			if by == 0: point(centre(control))
			else: _tab_to(control)
			yard._tips.advance(T3.TIP_INITIAL_DELAY + 0.01)
			got[by] += int(yard._hover_card.visible and yard._tips.current() == control and yard._hover_row == control and yard._hover_head.text != "")
	point(OFF)
	if root.gui_get_focus_owner() != null: root.gui_get_focus_owner().release_focus()
	yard._tips.advance(1.0)
	return got


func _yard_layout() -> void:
	var before := JSON.stringify(C.RUN)
	for row: Array in [[SIZES[1], 1.0], [SIZES[1], 1.3], [SIZES[2], 1.0], [SIZES[0], 1.0]]:
		var tag := "%dp at %.1fx" % [row[0].y, row[1]]
		var yard := await _new_yard(row[0], row[1])
		var tiles: Array = ["ARMOR", "TURNS", "COMMAND"].map(func(caption: String): return yard._tiles[caption]["tile"])
		var plan := yard._plan_on
		if plan:
			var pins := yard._row_by_weapon.values()
			check(_answering(yard, [yard._ship_name_lbl, tiles[0]]) == [2, 2] and _answering(yard, pins) == [pins.size(), pins.size()],
				"T: at %s the ship name, armor and each plan gun answer the pointer and Tab" % tag)
			click(centre(yard._bay3d))
			await frames(4)
			check(not yard._plan_on, "T: at %s all three tiles return in 3D" % tag)
		var guns: Array = yard._row_by_weapon.values().filter(func(gun: Control): return row[1] == 1.0 or gun == yard._row_by_weapon[0])   # at 1.3x the lower ones start under the fold
		var home: Node = yard._cap_tiles_row.get_parent()
		check(_answering(yard, tiles) == [3, 3] and _answering(yard, guns) == [guns.size(), guns.size()], "T: at %s every stat tile and gun row opens its card with the pointer and with Tab" % tag)
		check(yard._tab_buttons.keys() == ["drydock", "broker"], "T: two Shipyard tabs")
		for tab in ["broker"]:
			click(centre(yard._tab_buttons[tab]))
			await frames(4)
			check(yard._active_tab == tab and not yard._hover_card.visible and yard._tips.current() == null, "T: at %s a click opens the %s tab with no card up" % [tag, tab])
			var there := _answering(yard, tiles)
			check(yard._cap_tiles_row.get_parent() != home and there == [3, 3], "T: at %s the stat tiles have moved and answer on the %s tab too (%s of 3)" % [tag, tab, there])
			click(centre(yard._tab_buttons["drydock"]))
			await frames(4)
			var back := _answering(yard, tiles)
			check(yard._active_tab == "drydock" and yard._cap_tiles_row.get_parent() == home and back == [3, 3], "T: at %s ARMOR, TURNS and COMMAND answer after %s and back (%s of 3)" % [tag, tab, back])
			check(_answering(yard, guns) == [guns.size(), guns.size()], "T: at %s so do the gun rows after %s and back" % [tag, tab])
		if plan:
			click(centre(yard._bay3d))
			await frames(4)
			check(yard._plan_on and _answering(yard, [yard._ship_name_lbl]) == [1, 1], "T: at %s the captain answers again on the plan" % tag)
	# the first card of a new yard, before anything has been laid out for it
	for row: Array in [[SIZES[0], 1.0], [SIZES[1], 1.0], [SIZES[1], 1.3], [SIZES[2], 1.0], [SIZES[3], 1.0]]:
		var tag := "%dp at %.1fx" % [row[0].y, row[1]]
		for what in ["gun row", "stat tile"]:
			var yard := await _new_yard(row[0], row[1])
			var control: Control = yard._row_by_weapon.values()[1 if row[1] == 1.0 else 0] if what == "gun row" else yard._tiles["ARMOR" if yard._plan_on else "TURNS"]["tile"]
			point(centre(control))
			yard._tips.advance(T3.TIP_INITIAL_DELAY + 0.01)
			var first := yard._hover_card_rect()
			await frames(5)
			var settled := yard._hover_card_rect()
			check(first.has_area() and first == settled and first.size == yard._hover_measured_size and first.size.y < 0.6 * row[0].y, "T: at %s the first %s card is where and what it settles to (%s, then %s)" % [tag, what, first, settled])
	# from the middle gun to the next, on the frame the first card opens and once it has settled: from pin to pin, then straight down the bench
	for at: Array in [[0, false], [5, false], [0, true], [5, true]]:
		var settle: int = at[0]
		var yard := await _new_yard(SIZES[1], 1.0)
		if yard._plan_on == at[1]:   # issue 4805: the bench stands behind the 3D view, which stays on through a redraw
			yard._bay3d.pressed.emit()
			await frames(4)
		var guns: Array = yard._row_by_weapon.values()
		var from := centre(guns[1])
		point(from)
		yard._tips.advance(T3.TIP_INITIAL_DELAY + 0.01)
		await frames(settle)
		check(yard._tips.current() == guns[1] and yard._tips.is_open(), "T: the middle gun's card is open")
		point(Vector2(from.x - 2.0, centre(guns[2]).y) if at[1] else centre(guns[2]))
		check(yard._tips.current() == guns[2] and yard._hover_weapon_idx == 2, "T: straight %s to the next gun shows that gun, %d frames after the first card opens" % ["down" if at[1] else "on", settle])
	_yard()._bay3d.pressed.emit()
	check(_yard()._plan_on, "T: the 3D view closes again, back to the plan bay")
	# on the game's own clock, every size the card is drawn at
	for gun in 2:
		var yard := await _new_yard(SIZES[1], 1.0)
		yard._tips.manual = false
		var drawn: Array = []
		var card: Control = yard._hover_card
		card.draw.connect(func(): drawn.append(card.size))
		point(centre(yard._row_by_weapon.values()[gun]))
		var began := Time.get_ticks_msec()
		while not card.visible and Time.get_ticks_msec() - began < 4000: await process_frame
		await frames(4)
		check(card.visible and not drawn.is_empty() and drawn.all(func(size: Vector2): return size == card.size), "T: the first card is never drawn at any size but its own (%s, %s)" % [drawn, card.size])
	UiScale.set_player(1.0)
	root.size = Vector2i(1920, 1080)
	await frames(6)
	ui.render()
	await frames(6)
	check(JSON.stringify(C.RUN) == before, "S: going through the yard's tabs changed nothing in the run")
	finished += 1


# ---------------------------------------------------------------- S: how it is built
func _source_rules() -> void:
	for path in ["res://ui/theme/t3/t3_tooltip_group.gd", "res://ui/theme/t3/t3_stage_focus.gd"]:
		var code := FileAccess.get_file_as_string(path)
		check(code.length() > 500, "S: %s is readable" % path.get_file())
		for word in ["hint_screen_texture", "SCREEN_TEXTURE", "BackBufferCopy", "ShaderMaterial", "create_tween", "set_loops", "Timer.new"]:
			check(not code.contains(word), "S: %s uses no %s" % [path.get_file(), word])
	finished += 1
