extends SceneTree

const Battle := preload("res://scenes/battle/battle.gd")
const BattleScene := preload("res://scenes/battle/battle.tscn")
const Notes := preload("res://ui/playtest_notes.gd")
const API := preload("res://rules/battle_api.gd")
const Hud := preload("res://ui/battle/hud.gd")
const Sfx := preload("res://audio/sfx.gd")

class TestBattle extends Battle:
	var commands := 0
	var exhausted := false
	var play_commands := false
	var run_rules := false
	var enemy_acted := false
	var selects := 0
	var real_select := false
	var hovers := 0
	var turned_before := false   # a waiting turn had played by the time the last command went out
	var real_ui := false
	var sent_by := ""   # the ship the last command went out for
	var menus := 0
	var real_refresh := false
	var at_once := false   # a command plays out in the call that sends it, as one with nothing to show does
	var blast := Vector2i.ZERO   # a blue hex the ability reaches

	func _open_menu(row := -1) -> void:
		menus += 1
		super._open_menu(row)

	func _ready() -> void:
		set_process(false)

	func _refresh_ui() -> void:
		if real_refresh:
			super._refresh_ui()

	func _overlay() -> void:
		pass

	func _clear_overlay() -> void:
		pass

	func _ui(id: String) -> Dictionary:
		if real_ui:
			return super._ui(id)
		return {"orders": {"brace": true}, "ram": {"target": "enemy", "section": "prow", "path": [], "dmg": 0, "soak": 0, "recoil": 0}}

	func _nothing_left(_id: String) -> bool:
		return exhausted

	func _cmd(f: Callable) -> bool:
		commands += 1
		sent_by = sel
		turned_before = not hover_pick.is_empty()
		if run_rules:
			return super._cmd(f)
		if play_commands:
			busy = true
		return true

	func _play_batch(bt: Dictionary) -> void:
		for event: Dictionary in bt["events"]:
			if event["t"] == "activation" and event["side"] == "enemy":
				enemy_acted = true
		if not at_once:
			await get_tree().process_frame

	func _sync(view: Dictionary) -> void:
		V = view
		_index_view()

	func select(id: String, how := "pick") -> void:
		sel = id
		selects += 1
		if real_select:
			super.select(id, how)

	func _on_hover(p: Vector2) -> void:
		hovers += 1
		super._on_hover(p)

	func _tip() -> String:
		return ""


# The bare board draws nothing. These are the hexes a pointer can find on it.
class TestBoard extends Battle.Board:
	var open := {}

	func on_board(q: int, r: int) -> bool:
		return open.has(key(q, r))


# A ship that only tells whose ring is lit.
class Ring extends Battle.ShipView:
	var id := ""
	var rings := {}

	func set_selected(on: bool, col := EMBER) -> void:
		if on:
			rings[id] = col
		else:
			rings.erase(id)


var failures := 0
var tables := API.TableCache.new()   # as the campaign does, so each battle does not read the tables again


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _battle() -> TestBattle:
	var b := TestBattle.new()
	b.api = API.new()
	var err: String = b.api.load_rules(API.TABLES_PATH, tables)
	if err != "":
		printerr("FAIL: ", err)
		b.free()
		quit(1)
		return null
	b.api.new_battle_scenario("s1")
	b.PACE = b._api_tables()["PACE"]
	b.V = b.api.view()
	b._index_view()
	b.sel = b.api.R.alive("player")[1]["id"]
	b.handed_t = -1.0
	b.hud = Hud.new()
	b.sfx = Sfx.new()
	b.board = TestBoard.new()
	b.cam = Battle.CamRig.new()
	b.add_child(b.hud)
	b.add_child(b.board)
	b.add_child(b.cam)
	root.add_child(b)
	return b


# Bound to a static function, the queued task itself holds the gate. A bare gate.wait would not (issues 4335, 4351).
static func _wait_at(gate: Semaphore) -> void:
	gate.wait()


func _hold_threat_worker(b: Battle) -> Semaphore:
	var gate := Semaphore.new()
	b._threat_tid = WorkerThreadPool.add_task(_wait_at.bind(gate))
	b._threat_busy = true
	b._threat_gen = b._gen
	b._threat_pending_version = int(b.api.version)
	return gate


func _release_threat_worker(b: Battle, gate: Semaphore) -> void:
	gate.post()
	b._threat_reap()
	await process_frame
	await process_frame


func _free_battle(b: TestBattle) -> void:
	b.sfx.free()
	b.free()


func _run() -> void:
	for action: String in ["Q", "E", "Backspace", "retired key then X", "Enter", "Space", "B", "X", "confirm", "end", "undo", "auto-end"]:
		var b := _battle()
		if b == null:
			return
		if action in ["Backspace", "Enter", "confirm", "undo"]:
			b._rotate(1)
			_check(b.plan != null, action + " fixture has a turn plan")
		if action == "auto-end":
			b.exhausted = true
			b.VU[b.sel]["active"] = true
		# Hold the ownership flag and the actual task until the whole input (or timer) has arrived.
		var gate := _hold_threat_worker(b)
		match action:
			"Q": b._on_key(KEY_Q)
			"E": b._on_key(KEY_E)
			"Backspace": b._on_key(KEY_BACKSPACE)
			"retired key then X":
				b._on_key(KEY_J)
				b._on_key(KEY_X)
			"Enter": b._on_key(KEY_ENTER)
			"Space": b._on_key(KEY_SPACE)
			"B": b._on_key(KEY_B)
			"X": b._on_key(KEY_X)
			"auto-end":
				b._auto_end(b.sel)
				await create_timer(0.9).timeout
			_: b._on_action(action, null)
		_check(b.commands == 0 and b.mode == "", action + " did not act while rules were owned by the worker")
		await _release_threat_worker(b, gate)
		match action:
			"Q", "E":
				var turn := -1 if action == "Q" else 1
				_check(b.plan != null and int(b.plan["rot"]) == turn, action + " turns once after the worker")
			"retired key then X": _check(b.mode == "ram" and b.commands == 0, "a retired key does not block ram")
			"X": _check(b.mode == "ram", "X arms ram after the worker")
			"Backspace", "undo": _check(b.plan == null and b.commands == 0, action + " steps back after the worker")
			_:
				_check(b.commands == 1, action + " sends exactly one command after the worker")
		_free_battle(b)
	for scenario: String in ["cancel", "unpin", "new pin", "new inspection", "new aim"]:
		await _check_off_board_cancel(scenario)
	await _check_empty_off_board_then_hex()
	await _check_playback()
	await _check_handoff()
	await _check_paused_worker()
	await _check_note_over_worker()
	for route in ["G", "HUD"]:
		for back in [false, true]:
			await _check_end_after_pick(route, back)
	_check_rules_halt()
	for action: String in ["end", "undo", "confirm", "auto-end", "auto-end without worker", "end with prompt"]:
		await _check_modal(action)
	for route: String in ["HUD confirm", "Enter", "HUD end", "Space", "HUD undo", "Backspace", "B", "X", "click"]:
		await _check_cinematic_holds(route)
	for change: String in ["another ship", "another round", "a prompt", "the result"]:
		await _check_cinematic_restore(change)
	await _check_cinematic_fresh_orders()
	await _check_cinematic_auto_end()
	for key: int in [KEY_E, KEY_Q]:
		for then: String in ["click", "Enter"]:
			await _check_preview_turn(key, then)
	await _check_turn_after_click(false)
	await _check_turn_after_click(true)
	for key: int in [KEY_E, KEY_Q]:
		for plan: String in ["a move", "a turn in place"]:
			await _check_cancelled_turn(key, plan)
	for change: String in ["out of reach", "a target aimed", "the ship on that hex", "a move planned since", "a move planned since, off the hexes",
			"another ship picked, then this one", "ram armed, then Esc"]:
		await _check_stale_turn(change)
	await _check_turn_in_place_kept()
	await _check_pointer_after_cinematic()
	await _check_result_lights_nothing()
	for key: int in [KEY_E, KEY_Q]:
		await _check_finished_worker(key, false)
	await _check_finished_worker(KEY_E, true)
	for order: String in ["B", "G", "HUD brace", "HUD end", "HUD turn", "HUD ram", "X"]:
		await _check_line_order(order)
	await _check_weapon_behind_click()
	await _check_close_target(true)
	await _check_close_target(false)
	await _check_undo_then_click()
	await _check_cinematic_auto_end_later()
	for route: String in ["X", "the Ram button"]:
		for on_target: bool in [false, true]:
			await _check_click_after_ram(route, on_target, true)
			await _check_click_after_ram(route, on_target, false)
	await _check_click_void_for_good()
	await _check_double_click()
	for line: Array in SAME_LINES + CANCEL_LINES + CLOSE_LINES:
		await _check_same_as_no_wait(line[0], line[1], line[2], line[3], line[4] if line.size() > 4 else "")
	await _check_cancel_drops_a_ship_pick()
	for order: String in ["click nothing", "section"]:
		await _check_esc_after_nothing(order)
	await _check_void_click_takes_the_rest()
	await _check_line_stops_at_the_next_ship()
	_check_acting_ring()
	await _check_ship_picked_behind_worker()
	for cancel: String in ["Esc", "another ship"]:
		await _check_auto_end_after_cancel(cancel)
	_check_retire_empties_the_line()
	if failures == 0:
		print("PASS: threat inputs wait for playback, modals and Cinematic view, stop at handoff, and respect rules halt")
	quit(1 if failures else 0)


func _check_off_board_cancel(scenario: String) -> void:
	var b := _battle()
	if b == null:
		return
	var enemy: String = b.api.R.alive("enemy")[0]["id"]
	var other: String = b.api.R.alive("enemy")[1]["id"]
	var initial_target := enemy if scenario == "cancel" else ""
	b.target = initial_target
	b._pinned_uid = enemy
	var gate := _hold_threat_worker(b)
	b.hover = Vector2i(99999, 99999)
	b._on_click()
	_check(b.target == initial_target and b._pinned_uid == enemy and b.commands == 0 and not b._click_q.is_empty(),
		scenario + ": off-board click waits for the worker")
	match scenario:
		"new pin": b._pinned_uid = other
		"new inspection": b.inspect = other
		"new aim": b.aims.append({"tid": other, "guns": []})
	await _release_threat_worker(b, gate)
	# Issue 4054 A1: an empty click with a card pinned closes only the card, so a planned target stays planned.
	_check(b._click_q.is_empty() and b.commands == 0 and b.target == initial_target, scenario + ": click consumed without firing")
	match scenario:
		"new pin": _check(b._pinned_uid == other, "stale click preserves the newer pin")
		"new inspection": _check(b.inspect == other, "stale click preserves the newer inspection")
		"new aim": _check(b.aims.size() == 1, "stale click preserves the newer aim")
		_: _check(b._pinned_uid == "", scenario + ": off-board click unpins after the worker")
	_free_battle(b)


func _check_empty_off_board_then_hex() -> void:
	var b := _battle()
	if b == null:
		return
	var other_p: Dictionary = b.api.R.alive("player")[0]
	var other_hex := Vector2i(int(other_p["q"]), int(other_p["r"]))
	var gate := _hold_threat_worker(b)
	b.hover = Vector2i(99999, 99999)
	b._on_click()
	_check(b._click_q.is_empty() and b._threat_inputs.is_empty(),
		"empty off-board click does not occupy the buffered click slot")
	b.hover = other_hex
	b._on_click()
	_check(not b._click_q.is_empty() and b._click_q["hex"] == other_hex and b._threat_inputs.size() == 1,
		"valid hex click after empty off-board click is buffered")
	await _release_threat_worker(b, gate)
	_check(b._click_q.is_empty() and b.commands == 0 and b.sel == str(other_p["id"]) and b.selects == 1,
		"valid hex click replays once after the worker")
	_free_battle(b)


func _check_playback() -> void:
	var b := _battle()
	if b == null:
		return
	b.set_process(true)
	b.play_commands = true
	var gate := _hold_threat_worker(b)
	b._on_key(KEY_B)
	b._on_key(KEY_E)
	b._on_key(KEY_ENTER)
	await _release_threat_worker(b, gate)
	_check(b.commands == 1 and b.busy, "first replayed command starts playback")
	_check(b._threat_inputs.size() == 2 and b.plan == null, "playback leaves the turn and Enter queued")
	_check(not b.skip, "queued Enter does not skip playback")
	b.busy = false
	await process_frame
	await process_frame
	_check(b.commands == 2 and b.plan == null and b._threat_inputs.is_empty(), "turn and Enter resume in order and commit once")
	_free_battle(b)


func _check_handoff() -> void:
	var b := _battle()
	if b == null:
		return
	b.set_process(true)
	b.run_rules = true
	b.opening = true # Only skip the camera glide. The runner and enemy use the real rules.
	var old := b.sel
	var gate := _hold_threat_worker(b)
	b._on_key(KEY_SPACE)
	b._on_key(KEY_B)
	await _release_threat_worker(b, gate)
	for i in 120:
		if not b.busy:
			break
		await process_frame
	await process_frame
	_check(not b.busy and b.enemy_acted and b.sel != "" and b.sel != old, "End plays the enemy activation and hands over to another ship")
	_check(b.commands == 1 and b._threat_inputs.is_empty(), "Brace queued for the previous ship is discarded")
	_free_battle(b)


func _check_paused_worker() -> void:
	var b := _battle()
	var gate := _hold_threat_worker(b)
	b._on_hud_action("brace", null)
	paused = true
	await _release_threat_worker(b, gate)
	_check(not b._threat_busy and b._ready_for_input() and b.commands == 0 and b._threat_inputs.size() == 1,
		"F9 lets the worker finish but keeps Brace waiting")
	paused = false
	b._replay_threat_inputs(b._gen)
	b._replay_threat_inputs(b._gen)
	_check(b.commands == 1 and b.sent_by == b.sel and b._threat_inputs.is_empty(), "Brace plays exactly once after F9 closes")
	_free_battle(b)


# The real worker publish defers both replay and a full redraw. F9 pauses the battle's
# frame loop but neither deferred call, so check the drawn hexes before closing the note.
func _check_note_over_worker() -> void:
	root.size = Vector2i(1920, 1080)
	var b := BattleScene.instantiate() as Battle
	b.external = true
	b.args.merge({"scenario": "s1", "seed": 1001, "quality": "low", "noworld": true, "no-tips": true})
	root.add_child(b)
	b.start_default()
	while not b._ready_for_input() or b.opening:
		await process_frame
	# Let the first selection's deferred role prompt run before settling the opening map.
	b.select("x04")
	await process_frame
	b._threat_request()
	b._api_join()
	var notes := Notes.new()
	root.add_child(notes)
	for route in ["no input", "turn and click", "roster"]:
		var ship := "x05" if route == "roster" else "x04"
		b.select(ship)
		var reach := b.reach_map.duplicate()
		var to := TURN_HEX
		if route == "roster":
			for st in reach.values():
				if b._unit_at(st.q, st.r).is_empty():
					to = Vector2i(st.q, st.r)
					break
			b.select("x04")
		var key: String = b.board.key(to.x, to.y)
		if not reach.has(key) or b._threat_busy:
			_check(false, route + ": fixture needs an idle ship with a reachable hex")
			break
		var facing := -1
		if route == "turn and click":
			var alts: Array = b.reach_alt[key]
			facing = alts[(b._alt_index(key) + 1) % alts.size()].f
		var gate := _hold_threat_worker(b)
		if route == "roster":
			b._on_hud_action("pick", ship)
			_check(b.sel == ship and b.reach_map.is_empty(), "roster pick awaits its own reach")
		elif route == "turn and click":
			b.hover = to
			b._on_key(KEY_E)
			b._on_click()
		notes.open_note()
		await _release_threat_worker(b, gate)
		_check(paused and notes.is_modal_open() and not b._threat_busy and b.plan == null and b.hover_pick.is_empty()
			and b._threat_inputs.size() == (2 if route == "turn and click" else 0),
			"%s: F9 holds every press (busy %s, waiting %d)" % [route, b._threat_busy, b._threat_inputs.size()])
		_check(b.reach_map == reach and reach.keys().all(func(k): return b.board.style_over.has(k))
			and b.hud.ledger.ship.orders.any(func(o): return o.act == "brace" and o.on), route + ": F9 preserves blue hexes and Brace")
		notes.cancel_note()
		await process_frame
		await process_frame
		if route != "turn and click":
			b.hover = to
			b._on_click()
		_check(not paused and b.sel == ship and b.reach_map == reach and b._threat_inputs.is_empty()
			and b.plan_k == key and b.plan != null and (facing < 0 or b.plan.f == facing),
			route + ": resume accepts the move with the chosen facing")
	notes.free()
	b.queue_free()
	await process_frame


func _check_end_after_pick(route: String, back: bool) -> void:
	var b := _preview_battle()
	b.real_select = true
	var gate := _hold_threat_worker(b)
	_give(b, "click wing")
	if back:
		var original := b._sel_unit()
		b.hover = Vector2i(original.q, original.r)
		b._on_click()
	if route == "G":
		b._on_key(KEY_G)
	else:
		b._on_hud_action("end", null)
	_check(b.sel == "x04" and b._threat_inputs.size() == (3 if back else 2), route + " waits behind the board picks")
	await _release_threat_worker(b, gate)
	await _settle(b)
	var picked := "x04" if back else "x05"
	_check(b.sel == picked and b.selects == (2 if back else 1) and b._usable(b._sel_unit()) and b.commands == 0 and b._threat_inputs.is_empty(),
		route + " for x04 leaves the newly picked " + picked + " ready")
	_free_battle(b)


func _check_rules_halt() -> void:
	var b := _battle()
	if b == null:
		return
	b._threat_busy = true
	b._on_key(KEY_B)
	b._on_key(KEY_E)
	b._threat_busy = false
	b.api.phase = "halted"
	b.api.halted = "threat check halt"
	b._process(0.0)
	_check(b._rules_halt_shown and is_instance_valid(b.hud.menu) and b.commands == 0,
		"the frame loop shows a rules halt before replaying any orders")
	_check(b._threat_inputs.is_empty() and b._pressed.is_empty(), "a rules halt leaves nothing waiting (%d, %d)" % [b._threat_inputs.size(), b._pressed.size()])
	_free_battle(b)


func _check_modal(action: String) -> void:
	var b := _battle()
	if b == null:
		return
	b.set_process(true)
	var undo := action == "undo"
	var auto_end := action.begins_with("auto-end")
	var prompt := action == "end with prompt"
	if undo or action == "confirm":
		b._rotate(1)
		_check(b.plan != null, action + " fixture has a turn plan")
	var gate := _hold_threat_worker(b) if action != "auto-end without worker" else null
	if auto_end:
		b.exhausted = true
		b.VU[b.sel]["active"] = true
		b._auto_end(b.sel)
	else:
		b._on_action("end" if prompt else action, null)
	if prompt:
		b.hud.show_ask({"kind": "role", "opts": []})
	elif undo or action == "confirm":
		b._on_action("menu", null) # Esc would cancel the plan before it opens the same menu.
	else:
		b._on_key(KEY_ESCAPE)
	_check(is_instance_valid(b.hud.ask_panel if prompt else b.hud.menu), action + " modal is open")
	if auto_end:
		await create_timer(0.9).timeout
	if gate != null:
		await _release_threat_worker(b, gate)
	_check(b.commands == 0 and (not undo or b.plan != null) and (not auto_end or b.ending), action + " waits behind the modal")
	if prompt:
		b.hud.hide_ask()
	elif undo or action == "confirm":
		b._on_action("menu_close", null)
	else:
		b._on_key(KEY_ESCAPE)
	await process_frame
	await process_frame
	_check(b.commands == (0 if undo else 1) and b.plan == null and not b.ending, action + " resumes once after the modal closes")
	_free_battle(b)


# Issue 4407: Cinematic view (U) hides the deck and the plan. An order that was waiting for the worker, from the HUD, a key
# or a click, does nothing behind it, and plays once when U brings the deck back.
func _check_cinematic_holds(route: String) -> void:
	var b := _battle()
	if b == null:
		return
	b.set_process(route.begins_with("HUD"))   # with the battle's own retry every frame, and with the one on leaving alone
	var undo := route in ["HUD undo", "Backspace"]
	if undo or route in ["HUD confirm", "Enter"]:
		b._rotate(1)
	var plan = b.plan
	var other: Dictionary = b.api.R.alive("player")[0]
	var gate := _hold_threat_worker(b)
	match route:
		"HUD confirm": b._on_action("confirm", null)
		"HUD end": b._on_action("end", null)
		"HUD undo": b._on_action("undo", null)
		"Enter": b._on_key(KEY_ENTER)
		"Space": b._on_key(KEY_SPACE)
		"Backspace": b._on_key(KEY_BACKSPACE)
		"B": b._on_key(KEY_B)
		"X": b._on_key(KEY_X)
		"click":
			b.hover = Vector2i(int(other["q"]), int(other["r"]))
			b._on_click()
	_check(b._threat_inputs.size() == 1, route + " waits for the worker")
	b._on_key(KEY_U)
	await _release_threat_worker(b, gate)
	_check(b._cinematic_mode and b._threat_inputs.size() == 1 and b.commands == 0 and b.selects == 0 and b.mode == "" and b.plan == plan,
		route + " still waits in Cinematic view once the worker is done")
	_check(b.hover.x == 99999 and b.board._hover_raw == b.board.key(99999, 99999), route + " lights no hex behind Cinematic view")
	b._on_key(KEY_U)
	for i in 4:
		await process_frame
	_check(not b._cinematic_mode and b._threat_inputs.is_empty() and b._click_q.is_empty(), route + " is taken up when the deck is back")
	match route:
		"HUD undo", "Backspace": _check(plan != null and b.plan == null and b.commands == 0, route + " steps back once after Cinematic view")
		"X": _check(b.mode == "ram" and b.commands == 0, "X arms ram once after Cinematic view")
		"click": _check(b.selects == 1 and b.sel == str(other["id"]) and b.commands == 0, "a click picks its ship once after Cinematic view")
		_: _check(b.commands == 1, "%s sends exactly one command after Cinematic view (%d)" % [route, b.commands])
	_free_battle(b)


# What was held is checked again on the way out: it never reaches another ship or round, runs under a prompt, or lands in a
# battle that is over.
func _check_cinematic_restore(change: String) -> void:
	var b := _battle()
	if b == null:
		return
	b.set_process(true)
	var gate := _hold_threat_worker(b)
	b._on_action("end", null)
	b._on_key(KEY_U)
	await _release_threat_worker(b, gate)
	_check(b._threat_inputs.size() == 1 and b.commands == 0, change + ": End ship is held in Cinematic view")
	match change:
		"another ship": b.sel = str(b.api.R.alive("player")[0]["id"])
		"another round": b.V["round"] = int(b.V["round"]) + 1
	# the way a prompt and the result leave the view, before either is up (_sync_ask, _end_flow)
	b._set_cinematic(false)
	match change:
		"a prompt": b.hud.show_ask({"kind": "role", "opts": []})
		"the result": b.ended = true
	for i in 4:
		await process_frame
	_check(b.commands == 0, change + ": the held End ship does not go through")
	if change == "a prompt":
		b.hud.hide_ask()
		for i in 2:
			await process_frame
		_check(b.commands == 1 and b._threat_inputs.is_empty(), "a prompt: End ship goes through once it is answered")
	_free_battle(b)


# Orders given inside the view are never kept, and the deck back means one press, one order (Artoo on PR 4412).
func _check_cinematic_fresh_orders() -> void:
	var b := _battle()
	if b == null:
		return
	var gate := _hold_threat_worker(b)
	b._on_key(KEY_U)
	b._on_key(KEY_X)
	_check(b._cinematic_mode and b._threat_inputs.is_empty() and b.mode == "", "X in Cinematic view is not taken, and not kept for later")
	b._on_key(KEY_U)
	_check(not b._cinematic_mode and b._threat_inputs.is_empty(), "U answers while the worker is busy")
	b._on_key(KEY_X)
	_check(b._threat_inputs.size() == 1 and b.mode == "", "X after U waits for the worker, once")
	await _release_threat_worker(b, gate)
	_check(b._threat_inputs.is_empty() and b.mode == "ram" and b.commands == 0, "and arms ram once")
	# Space says the same as every other order key, while a hex or a ship is being picked too
	for aiming: String in ["", "nova", "blink"]:
		b.mode = aiming
		b._on_key(KEY_U)
		b.hud.toast("")
		b._on_key(KEY_SPACE)
		_check(b.hud.toast_lbl.text == "Cinematic view on (U to restore)" and b.mode == aiming and b.commands == 0, "Space in Cinematic view names the way back (%s: %s)" % [aiming, b.hud.toast_lbl.text])
		b._on_key(KEY_U)
	_free_battle(b)


# A ship with nothing left ends by itself. That is no order, so a busy worker must not make it wait for U.
func _check_cinematic_auto_end() -> void:
	var b := _battle()
	if b == null:
		return
	var gate := _hold_threat_worker(b)
	b._on_key(KEY_B)
	b.exhausted = true
	b.VU[b.sel]["active"] = true
	b._auto_end(b.sel)
	b._on_key(KEY_U)
	await create_timer(0.9).timeout
	_check(b._threat_inputs.size() == 2 and b.commands == 0 and b.ending, "a brace and the automatic end both wait for the worker")
	await _release_threat_worker(b, gate)
	_check(b._cinematic_mode and b.commands == 1 and not b.ending and b._threat_inputs.size() == 1, "in Cinematic view the ship still ends by itself, and the brace stays held")
	_free_battle(b)


# Issue 4407: Q or E over a blue hex turns that hex's preview. The press keeps its hex while it waits, so a click or Enter
# after it ends as it does with no wait at all, and the ship never turns where it stands (Astra on PR 4412).
const TURN_HEX := Vector2i(6, 11)


func _preview_battle() -> TestBattle:
	var b := _battle()
	if b == null:
		return null
	b.run_rules = true
	b.opening = true   # only skips the camera glide
	b.sel = "x04"
	b._update_reach()
	root.size = Vector2i(1920, 1080)
	b.board.open = b.reach_map
	b.cam.t = b.board.hex_world(TURN_HEX.x, TURN_HEX.y)
	b.cam.snap()
	_point(b, TURN_HEX)
	var u: Dictionary = b._sel_unit()
	_check(b.sel == "x04" and Vector2i(int(u["q"]), int(u["r"])) == Vector2i(5, 11) and b.hover == TURN_HEX and (b.reach_alt[b.board.key(TURN_HEX.x, TURN_HEX.y)] as Array).size() > 2,
		"preview fixture: x04 at (5,11), the pointer on a blue hex with several facings (%s, %s)" % [b.sel, b.hover])
	return b


func _point(b: TestBattle, hex: Vector2i) -> void:
	b._on_hover(b.cam.unproject_position(b.board.hex_world(hex.x, hex.y)))


func _turn_result(b: TestBattle) -> Dictionary:
	var ru = b.api.unit("x04")
	return {"plan": b.plan_k, "plan facing": -1 if b.plan == null else int(b.plan["f"]), "in place": b.plan != null and b.plan.has("rot"),
		"preview facing": int(b._hover_state(b.board.key(TURN_HEX.x, TURN_HEX.y))["f"]) if b.reach_map.has(b.board.key(TURN_HEX.x, TURN_HEX.y)) else -1,
		"ship": [int(ru["q"]), int(ru["r"]), int(ru["facing"])], "commands": b.commands}


func _check_preview_turn(key: int, then: String) -> void:
	var name := "%s then %s" % [OS.get_keycode_string(key), then]
	var want := {}
	for wait: String in ["no wait", "the worker", "Cinematic view", "Cinematic view left first", "the pointer moved off"]:
		var b := _preview_battle()
		if b == null:
			return
		var was := _turn_result(b)
		var gate := _hold_threat_worker(b) if wait != "no wait" else null
		b._on_key(key)
		if then == "click":
			b._on_click()
		else:
			b._on_key(KEY_ENTER)
		if gate != null:
			_check(b._threat_inputs.size() == 2 and _turn_result(b) == was, "%s, %s: both wait" % [name, wait])
			if wait.begins_with("Cinematic"):
				b._on_key(KEY_U)
			elif wait == "the pointer moved off":
				b._on_hover(Vector2(-4000.0, -4000.0))
				_check(b.hover != TURN_HEX, name + ": the pointer has left the hex")
			if wait == "Cinematic view left first":
				b._on_key(KEY_U)
			await _release_threat_worker(b, gate)
			if wait == "Cinematic view":
				_check(b._threat_inputs.size() == 2 and _turn_result(b) == was, name + ": both are held in Cinematic view")
				b._on_key(KEY_U)
		for i in 4:
			await process_frame
		var got := _turn_result(b)
		if gate == null:
			want = got
			_check(got["ship"] == was["ship"] and got["commands"] == 0 and got["preview facing"] != was["preview facing"] and not got["in place"]
				and got["plan"] == (b.board.key(TURN_HEX.x, TURN_HEX.y) if then == "click" else ""), "%s with no wait turns the preview and never the ship (%s)" % [name, got])
		_check(b._threat_inputs.is_empty() and got == want, "%s, %s: ends as it does with no wait (%s, not %s)" % [name, wait, got, want])
		_free_battle(b)


# A move that an earlier click is about to plan is what the next Q or E turns, wherever the pointer has gone since, and Enter
# after them sends that move on the turned facing.
func _check_turn_after_click(enter: bool) -> void:
	var name := "click, then E over another hex" + (", then Enter" if enter else "")
	var want := {}
	for wait: String in ["no wait", "the worker", "Cinematic view"]:
		var b := _preview_battle()
		if b == null:
			return
		var other := Vector2i(99999, 99999)
		for at: String in b.reach_map:
			var st: Dictionary = b.reach_map[at]
			if at not in [b.board.key(TURN_HEX.x, TURN_HEX.y), b.board.key(5, 11)] and (b.reach_alt[at] as Array).size() > 2:
				other = Vector2i(int(st["q"]), int(st["r"]))
				break
		var first := int(b._hover_state(b.board.key(other.x, other.y))["f"])
		var gate := _hold_threat_worker(b) if wait != "no wait" else null
		b.hover = other
		b._on_click()
		b.hover = TURN_HEX
		b._on_key(KEY_E)
		if enter:
			b._on_key(KEY_ENTER)
		if wait == "Cinematic view":
			b._on_key(KEY_U)
		if gate != null:
			await _release_threat_worker(b, gate)
		if wait == "Cinematic view":
			b._on_key(KEY_U)
		for i in 120:
			await process_frame
			if i > 4 and not b.busy:
				break
		var got := _turn_result(b)
		if gate == null:
			want = got
			if enter:
				_check(got["commands"] == 1 and got["ship"].slice(0, 2) == [other.x, other.y] and got["ship"][2] != first, "%s, with no wait: the move is sent, turned (%s, first facing %d)" % [name, got, first])
			else:
				_check(got["plan"] == b.board.key(other.x, other.y) and got["plan facing"] != first and not got["in place"], "%s, with no wait: the planned move turns (%s)" % [name, got])
		_check(b._threat_inputs.is_empty() and got == want, "%s, %s: ends as it does with no wait (%s, not %s)" % [name, wait, got, want])
		_free_battle(b)


# Esc takes the plan away, and with it every Q or E pressed on that plan. The next click on the hex plans it as if they had
# never been pressed (Astra on PR 4412).
func _check_cancelled_turn(key: int, planned: String) -> void:
	var name := "%s on %s, then Esc" % [OS.get_keycode_string(key), planned]
	var want := {}
	for wait: String in ["no wait", "the worker", "Cinematic view"]:
		var b := _preview_battle()
		if b == null:
			return
		var first: int = _turn_result(b)["preview facing"]
		if planned == "a move":
			b._on_click()
		else:
			b._on_hover(Vector2(-4000.0, -4000.0))
			b._rotate(1)
		_check(b.plan != null and b.plan.has("rot") == (planned != "a move"), "%s, %s: it is planned" % [name, wait])
		var gate := _hold_threat_worker(b) if wait != "no wait" else null
		b._on_key(key)
		b._on_key(KEY_ESCAPE)
		if wait == "Cinematic view":
			b._on_key(KEY_U)
		if gate != null:
			_check(b._threat_inputs.is_empty() and b.plan == null, "%s, %s: the plan and the press that waited are gone at once" % [name, wait])
			await _release_threat_worker(b, gate)
		if wait == "Cinematic view":
			b._on_key(KEY_U)
		for i in 4:
			await process_frame
		_check(b._threat_inputs.is_empty() and b.plan == null and b.hover_pick.is_empty() and b.commands == 0, "%s, %s: nothing is turned (%s, %s)" % [name, wait, b.plan, b.hover_pick])
		b.hover = TURN_HEX
		b._on_click()
		var got := _turn_result(b)
		if gate == null:
			want = got
			_check(got["plan facing"] == first and not got["in place"], "%s, no wait: the next click plans the hex on its first facing (%s)" % [name, got])
		_check(got == want, "%s, %s: the next click plans what it does with no wait (%s, not %s)" % [name, wait, got, want])
		_free_battle(b)


# What the press was made on is gone when it plays: it is dropped, and turns nothing else instead.
func _check_stale_turn(change: String) -> void:
	var b := _preview_battle()
	if b == null:
		return
	var k: String = b.board.key(TURN_HEX.x, TURN_HEX.y)
	if change in ["a move planned since, off the hexes", "another ship picked, then this one", "ram armed, then Esc"]:
		b._on_hover(Vector2(-4000.0, -4000.0))   # so the press asks for a turn in place
	if change.begins_with("ram"):
		b.mode = "ram"
	var gate := _hold_threat_worker(b)
	b._on_key(KEY_E)
	match change:
		"out of reach":
			b.reach_map.erase(k)
			b.reach_alt.erase(k)
		"a target aimed":
			b.target = str(b.api.R.alive("enemy")[0]["id"])
			b.aims = [{"tid": b.target, "guns": []}]
		"the ship on that hex":
			b._sel_unit()["q"] = TURN_HEX.x
			b._sel_unit()["r"] = TURN_HEX.y
		"a move planned since", "a move planned since, off the hexes":
			for at: String in b.reach_map:
				if at not in [k, b.board.key(5, 11)] and (b.reach_alt[at] as Array).size() > 2:
					b.plan = b.reach_map[at]
					b.plan_k = at
					break
			_check(b.plan != null, change + ": another hex is planned")
		"another ship picked, then this one":
			b.real_select = true
			b.select("x05")
			b.select("x04")
		"ram armed, then Esc": b._on_key(KEY_ESCAPE)
	var plan = b.plan
	await _release_threat_worker(b, gate)
	for i in 4:
		await process_frame
	_check(b._threat_inputs.is_empty() and b.plan == plan and b.hover_pick.is_empty() and b.mode == "" and b.commands == 0 and int(b.api.unit("x04")["facing"]) == 0,
		"%s: a waiting E is dropped (%s, %s)" % [change, b.plan, b.hover_pick])
	_free_battle(b)


# The other way round: a turn asked for with no blue hex under the pointer stays a turn in place, wherever the pointer goes.
func _check_turn_in_place_kept() -> void:
	for key: int in [KEY_E, KEY_Q]:
		var b := _preview_battle()
		if b == null:
			return
		b._on_hover(Vector2(-4000.0, -4000.0))
		var gate := _hold_threat_worker(b)
		b._on_key(key)
		b._on_key(key)
		_point(b, TURN_HEX)
		_check(b.hover == TURN_HEX, "turn in place: the pointer comes to rest on a blue hex")
		await _release_threat_worker(b, gate)
		_check(b.plan != null and int(b.plan.get("rot", 0)) == (2 if key == KEY_E else -2) and b.hover_pick.is_empty(), "turn in place: both presses turn the ship's own ghost (%s)" % str(b.plan))
		_free_battle(b)


# The pointer has not moved, so the hex under it is lit again when the deck is back, and the next Q or E is about that hex.
func _check_pointer_after_cinematic() -> void:
	var b := _preview_battle()
	if b == null:
		return
	b._on_key(KEY_U)
	_check(b.hover.x == 99999, "Cinematic view puts the hex under the pointer out")
	b._on_key(KEY_U)
	_check(b.hover == TURN_HEX, "a resting pointer lights its hex again when the deck is back")
	b._on_key(KEY_E)
	_check(b.plan == null and b.hover_pick.has(b.board.key(TURN_HEX.x, TURN_HEX.y)), "and E turns that hex's preview, not the ship")
	_free_battle(b)


# The result brings its card, not the pointer's hex, not even for the moment before it is cleared again.
func _check_result_lights_nothing() -> void:
	var b := _preview_battle()
	if b == null:
		return
	b._on_key(KEY_U)
	var hovers := b.hovers
	b.api.R.B["over"] = "win"
	b.api.version += 1
	b._sync(b.api.view())
	b._end_flow()   # what it does at once, before its first wait
	_check(b.ended and not b._cinematic_mode and b.hovers == hovers and b.hover.x == 99999, "the result leaves Cinematic view without lighting the hex under the pointer (%d, %d)" % [b.hovers, hovers])
	_free_battle(b)


# The worker is done, but nobody has collected it yet: the first thing in the next event does.
func _finish_threat_worker(b: TestBattle, gate: Semaphore) -> void:
	gate.post()
	while not WorkerThreadPool.is_task_completed(b._threat_tid):
		OS.delay_msec(1)


func _mouse(b: TestBattle, pressed: bool) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = pressed
	e.position = b.cam.unproject_position(b.board.hex_world(TURN_HEX.x, TURN_HEX.y))
	b._input(e)
	b._unhandled_input(e)


func _settle(b: TestBattle) -> void:
	for i in 120:
		await process_frame
		if i > 4 and not b.busy and b._threat_inputs.is_empty():
			return


# What is pressed first plays first, also in the frame where the worker has just finished and its line has not been played
# yet. Q or E, a click on the hex and Enter send the same move however long they waited (Astra on PR 4412). in_place: the
# turn is pressed off the hexes, so the click replaces it.
func _check_finished_worker(key: int, in_place: bool) -> void:
	var name := "%s%s, click, Enter" % [OS.get_keycode_string(key), " in place" if in_place else ""]
	var facing := 0 if in_place else 1 if key == KEY_E else 4
	for wait: String in ["no wait", "a busy worker", "a finished worker", "a finished worker, U twice first", "a finished worker, back from U"]:
		var b := _preview_battle()
		if b == null:
			return
		if in_place:
			b._on_hover(Vector2(-4000.0, -4000.0))
		var gate := _hold_threat_worker(b) if wait != "no wait" else null
		b._on_key(key)
		if wait.ends_with("U twice first"):
			b._on_key(KEY_U)
			b._on_key(KEY_U)
		elif wait.ends_with("back from U"):
			b._on_key(KEY_U)
			await _release_threat_worker(b, gate)
			b._on_key(KEY_U)
		_mouse(b, true)
		if wait in ["a finished worker", "a finished worker, U twice first"]:
			_finish_threat_worker(b, gate)
		_mouse(b, false)
		_check(gate == null or (b.plan == null and b._threat_inputs.size() == 2), "%s, %s: the click stays behind the turn (%d waiting)" % [name, wait, b._threat_inputs.size()])
		b._on_key(KEY_ENTER)
		if wait == "a busy worker":
			await _release_threat_worker(b, gate)
		await _settle(b)
		var ru = b.api.unit("x04")
		_check(b.commands == 1 and [int(ru["q"]), int(ru["r"]), int(ru["facing"])] == [TURN_HEX.x, TURN_HEX.y, facing] and b._threat_inputs.is_empty(),
			"%s, %s: the ship moves to the hex and faces %d (%s, %d commands)" % [name, wait, facing, [ru["q"], ru["r"], ru["facing"]], b.commands])
		_free_battle(b)


# Every order given in that same frame goes behind the turn that was waiting, from a key or from the HUD.
func _check_line_order(order: String) -> void:
	var b := _preview_battle()
	if b == null:
		return
	b.run_rules = false
	var k: String = b.board.key(TURN_HEX.x, TURN_HEX.y)
	var gate := _hold_threat_worker(b)
	b._on_key(KEY_E)
	_finish_threat_worker(b, gate)
	b._on_hover(Vector2(-4000.0, -4000.0))   # the pointer moves on, and that collects the worker
	_check(not b._threat_busy and b._threat_inputs.size() == 1, order + ": the worker is collected and the turn still waits")
	match order:
		"B": b._on_key(KEY_B)
		"G": b._on_key(KEY_G)
		"X": b._on_key(KEY_X)
		"HUD brace": b._on_action("brace", null)
		"HUD end": b._on_action("end", null)
		"HUD turn": b._on_action("rotr", null)
		"HUD ram": b._on_action("ram", null)
	_check(b._threat_inputs.size() == 2 and b.commands == 0 and b.plan == null and b.mode == "", order + ": goes behind it")
	await _settle(b)
	match order:
		"HUD turn": _check(b.hover_pick.has(k) and b.plan != null and int(b.plan.get("rot", 0)) == 1, "HUD turn: the preview turns first, then the ship (%s, %s)" % [b.hover_pick, b.plan])
		"HUD ram", "X": _check(b.hover_pick.has(k) and b.mode == "ram" and b.commands == 0, order + ": the preview turns first, then ram is armed once")
		_: _check(b.commands == 1 and b.turned_before, "%s: the preview turns first, then one command goes out (%d)" % [order, b.commands])
	_free_battle(b)


# Puts x07 where two guns can hit it from here, the first among them.
func _two_guns_on_x07(b: TestBattle) -> Dictionary:
	var foe: Dictionary = b.api.unit("x07")
	for at: String in b.reach_map:
		foe["q"] = int(b.reach_map[at]["q"])
		foe["r"] = int(b.reach_map[at]["r"])
		var guns: Array = b._firing_set("x07")
		if guns.size() > 1 and 0 in guns and Vector2i(foe["q"], foe["r"]) != Vector2i(5, 11):
			break
	b._sync(b.api.view())
	b._update_reach()
	return foe


# A weapon key after a waiting click on an enemy arms that gun after the click has aimed, not before it.
func _check_weapon_behind_click() -> void:
	var want := {}
	for wait: String in ["no wait", "a busy worker", "a finished worker"]:
		var b := _preview_battle()
		if b == null:
			return
		var foe := _two_guns_on_x07(b)
		var gate := _hold_threat_worker(b) if wait != "no wait" else null
		b.hover = Vector2i(int(foe["q"]), int(foe["r"]))
		b._on_click()
		if wait == "a finished worker":
			_finish_threat_worker(b, gate)
			b._worker_owns_rules()
		b._on_key(KEY_1)
		if wait == "a busy worker":
			await _release_threat_worker(b, gate)
		await _settle(b)
		var got := {"target": b.target, "aims": b.aims.size(), "guns": [] if b.aims.is_empty() else b.aims[0]["guns"], "burn": b.atk != null, "armed": b.armed, "pinned": b._pinned_uid}
		if gate == null:
			want = got
		_check(got == want and got["armed"] == 0 and (got["guns"] as Array).size() > 1, "a click on an enemy, then 1, %s: as with no wait (%s, not %s)" % [wait, got, want])
		_free_battle(b)


# Closing the enemy card while a turn waits: the turn goes with the card, as all that waits does (Chair Gate on PR 4412), and
# Esc after that opens the menu, for nothing is left to take back. With no wait the turn is planned before the card closes.
func _check_close_target(burn: bool) -> void:
	for wait: String in ["no wait", "a busy worker", "a finished worker"]:
		var b := _preview_battle()
		if b == null:
			return
		var foe := str(b.api.R.alive("enemy")[0]["id"])
		if burn:
			b._target(foe)
		else:
			b.target = foe
			b.aims = [{"tid": foe, "guns": [0]}]
		_check((b.atk != null) == burn and b.target == foe, "close the card: the fixture aims (%s)" % ("Burn and fire" if burn else "guns"))
		var gate := _hold_threat_worker(b) if wait != "no wait" else null
		b._on_key(KEY_E)
		if wait == "a finished worker":
			_finish_threat_worker(b, gate)
			b._worker_owns_rules()
		b._on_action("close_target", foe)
		var name := "close the card, %s, %s" % ["Burn and fire" if burn else "guns", wait]
		_check(b._threat_inputs.is_empty() and b._pressed.is_empty(), name + ": nothing waits after it")
		var planned := gate == null and not burn
		b._on_key(KEY_ESCAPE)
		_check(b.menus == (0 if planned else 1), "%s: Esc %s" % [name, "takes the turn back" if planned else "opens the menu"])
		if wait == "a busy worker":
			await _release_threat_worker(b, gate)
		await _settle(b)
		var got := [b.plan_k, b.target, b.aims.size(), b.atk, b.hover_pick.size(), b.commands]
		_check(got == ["", "", 0, null, 0, 0], "%s: nothing is planned, aimed or turned after it (%s)" % [name, got])
		_free_battle(b)


# Backspace takes the planned move back, and the click behind it plans the next one.
func _check_undo_then_click() -> void:
	for wait: String in ["no wait", "a busy worker", "a finished worker"]:
		var b := _preview_battle()
		if b == null:
			return
		for at: String in b.reach_map:
			if at not in [b.board.key(TURN_HEX.x, TURN_HEX.y), b.board.key(5, 11)]:
				b.hover = Vector2i(int(b.reach_map[at]["q"]), int(b.reach_map[at]["r"]))
				break
		b._on_click()
		_check(b.plan != null, "Backspace, then a click, %s: another hex is planned" % wait)
		var gate := _hold_threat_worker(b) if wait != "no wait" else null
		b._on_key(KEY_BACKSPACE)
		if wait == "a finished worker":
			_finish_threat_worker(b, gate)
		_mouse(b, true)
		_mouse(b, false)
		if wait == "a busy worker":
			await _release_threat_worker(b, gate)
		await _settle(b)
		_check(b.plan_k == b.board.key(TURN_HEX.x, TURN_HEX.y) and b.plan_steps.size() == 1 and b._threat_inputs.is_empty(), "Backspace, then a click, %s: only the clicked hex is planned (%s, %d steps)" % [wait, b.plan_k, b.plan_steps.size()])
		_free_battle(b)


# The automatic end comes due in Cinematic view with the worker idle and an order already held: it still goes through.
func _check_cinematic_auto_end_later() -> void:
	var b := _battle()
	if b == null:
		return
	b.set_process(true)
	var gate := _hold_threat_worker(b)
	b._on_key(KEY_B)
	b._on_key(KEY_U)
	await _release_threat_worker(b, gate)
	_check(b._threat_inputs.size() == 1 and b.commands == 0, "a brace is held in Cinematic view")
	b.exhausted = true
	b.VU[b.sel]["active"] = true
	b._auto_end(b.sel)
	await create_timer(0.9).timeout
	# Both timers can expire in the same slow frame. The next process_frame fires
	# before the battle's _process, so allow one full replay tick.
	await process_frame
	await process_frame
	_check(b._cinematic_mode and b.commands == 1 and not b.ending and b._threat_inputs.size() == 1, "and the ship still ends by itself when that comes due later (%d commands, %d waiting)" % [b.commands, b._threat_inputs.size()])
	_free_battle(b)


# x04 with x07 three hexes ahead of its bow, under the real ram rules, and the pointer on the hex in front of it.
const RAM_OFF := Vector2i(4, 6)
const RAM_ON := Vector2i(6, 6)


func _ram_battle() -> TestBattle:
	var b := _battle()
	if b == null:
		return null
	b.run_rules = true
	b.real_ui = true
	b.opening = true
	b.sel = "x04"
	var at := {"x04": Vector2i(3, 6), "x07": RAM_ON}
	for id: String in at:
		var u = b.api.unit(id)
		u["q"] = at[id].x
		u["r"] = at[id].y
	b.api.version += 1
	b._sync(b.api.view())
	b._update_reach()
	b.hover = RAM_OFF
	var rm = b._ui("x04").get("ram")
	_check(rm is Dictionary and str(rm["target"]) == "x07" and int(b.api.unit("x04")["facing"]) == 0, "ram fixture: x04 can ram x07 (%s)" % str(rm))
	return b


# Ram armed by an order that is still waiting is what the click behind it is about: a click on the target rams it, any other
# click lets the ram go, and Enter after that rams nobody (Astra on PR 4412).
func _check_click_after_ram(route: String, on_target: bool, turn_first: bool) -> void:
	var name := "%s%s, then a click %s" % ["E, " if turn_first else "", route, "on the target" if on_target else "off it and Enter"]
	for wait: String in ["no wait", "a busy worker", "a finished worker", "a finished worker, U twice first", "a busy worker, U twice last"]:
		if wait.begins_with("a finished") and not turn_first:
			continue   # with nothing waiting, a finished worker is no wait
		var b := _ram_battle()
		if b == null:
			return
		var hp := int(b.api.unit("x07")["hp"])
		var gate := _hold_threat_worker(b) if wait != "no wait" else null
		if turn_first:
			b._on_key(KEY_E)
		if wait.ends_with("U twice first"):
			b._on_key(KEY_U)
			b._on_key(KEY_U)
		if wait.begins_with("a finished"):
			_finish_threat_worker(b, gate)
			b._worker_owns_rules()
		if route == "X":
			b._on_key(KEY_X)
		else:
			b._on_action("ram", null)
		b.hover = RAM_ON if on_target else RAM_OFF
		b._on_click()
		if not on_target:
			b._on_key(KEY_ENTER)
		_check(gate == null or (b.commands == 0 and b.mode == ""), "%s, %s: all of it waits" % [name, wait])
		if wait.ends_with("U twice last"):
			b._on_key(KEY_U)
			b._on_key(KEY_U)
		if wait.begins_with("a busy"):
			await _release_threat_worker(b, gate)
		await _settle(b)
		var left := int(b.api.unit("x07")["hp"])
		_check(b.commands == (1 if on_target else 0) and (left < hp) == on_target and b.mode == "" and b._threat_inputs.is_empty() and b._click_q.is_empty(),
			"%s, %s: %s (%d commands, hull %d of %d, mode '%s')" % [name, wait, "one ram goes out" if on_target else "nobody is rammed", b.commands, left, hp, b.mode])
		_free_battle(b)


# Esc lets the armed ram go, and the X and the click that waited go with it. None of them plays after it.
func _check_click_void_for_good() -> void:
	var b := _ram_battle()
	if b == null:
		return
	b._on_key(KEY_X)
	var gate := _hold_threat_worker(b)
	b._on_key(KEY_X)
	b.hover = RAM_ON
	b._on_click()
	_check(b.mode == "ram" and b._threat_inputs.size() == 2, "Esc on an armed ram: X and the click wait")
	b._on_key(KEY_ESCAPE)
	await _release_threat_worker(b, gate)
	await _settle(b)
	_check(b.commands == 0 and b.mode == "" and b._click_q.is_empty() and b._threat_inputs.is_empty(), "Esc on an armed ram: what waited goes with it (%d commands, mode '%s')" % [b.commands, b.mode])
	_free_battle(b)


# A double click on one hex counts once while it waits, so it plans the move and does not send it (issue 1433).
func _check_double_click() -> void:
	var b := _preview_battle()
	if b == null:
		return
	var gate := _hold_threat_worker(b)
	b._on_click()
	b._on_click()
	_check(b._threat_inputs.size() == 1, "a double click waits as one click")
	await _release_threat_worker(b, gate)
	await _settle(b)
	_check(b.plan_k == b.board.key(TURN_HEX.x, TURN_HEX.y) and b.commands == 0, "a double click that waited plans the move and does not send it")
	_free_battle(b)


# Whole lines of orders, each played with no wait and behind the worker. name, given before the wait, given during it, and
# what no wait comes to: the ship, the planned hex, the commands sent.
const SAME_LINES := [
	["two hexes clicked, then Enter: the second is the move", [], ["click other", "click hex", "Enter"], [[6, 11, 0], "", 1]],
	["ram let go, then a turn and the move", [], ["X", "click hex", "E", "click hex", "Enter"], [[6, 11, 1], "", 1]],
	["armed ram let go, then a turn and the move", ["X"], ["click hex", "E", "click hex", "Enter"], [[6, 11, 1], "", 1]],
	["ram let go off the board", [], ["X", "click off", "Enter"], [[5, 11, 0], "", 0]],
	["the deck's turn button, then the move", [], ["turn button", "click hex", "Enter"], [[6, 11, 1], "", 1]],
	["an aim taken back, then a turn", ["click enemy", "point hex"], ["Backspace", "E", "Enter"], [[5, 11, 0], "", 0]],
	["a move cancelled by Esc, then a turn and the move", ["click other"], ["click hex", "Esc", "E", "click hex"], [[5, 11, 0], "6,11", 0]],
	["the blast let go, then the move", ["ability"], ["click enemy", "click hex", "Enter"], [[6, 11, 0], "", 1]],
	["the blast armed and let go", [], ["ability", "click hex", "Enter"], [[5, 11, 0], "", 0]],
	["a wing sent to strike, then the move", [], ["click wing", "click enemy", "click hex", "Enter"], [[6, 11, 0], "", 1]],
	["a wing picked and let go, then the move", [], ["click wing", "click hex", "click other", "click hex"], [[5, 11, 0], "6,11", 0]],
	["a preview turned, then Space: the ship ends", [], ["E", "Space"], [[5, 11, 0], "", 1]],
	["Space tapped twice: the ship ends", [], ["Space", "Space"], [[5, 11, 0], "", 1]],
	["a gun taken out of the volley", ["click enemy"], ["gun", "point off"], [[5, 11, 0], "", 0], "guns"],
	["a section called", ["click enemy"], ["section", "point off"], [[5, 11, 0], "", 0], "guns"],
]


# Esc, the right button, the Cancel button or another ship while orders wait: none of them may act on what comes after (Astra
# and Neon on PR 4412). "|" is where the worker finishes, with its line not played yet. The end has the pinned enemy too. The
# battle is the one with a blue hex in front ("hex"), the one with real skills ("blast"), or the one with a ram ("ram").
const CANCEL_LINES := [
	["a move planned, X, Esc, a click on the enemy", ["click ahead"], ["X", "Esc", "|", "click enemy"], [[3, 6, 0], "", 0, "x07"], "ram"],
	["a move planned, the Ram button, Esc, a click on the enemy", ["click ahead"], ["ram", "Esc", "|", "click enemy"], [[3, 6, 0], "", 0, "x07"], "ram"],
	["an enemy pinned, X, Esc, a click on it", ["click enemy"], ["X", "Esc", "|", "click enemy"], [[3, 6, 0], "", 0, "x07"], "ram"],
	["an enemy pinned, the Ram button, the right button, a click on it", ["click enemy"], ["ram", "right", "|", "click enemy"], [[3, 6, 0], "", 0, "x07"], "ram"],
	["X, Esc with nothing else open, a click on the enemy", [], ["X", "Esc", "|", "click enemy"], [[3, 6, 0], "", 0, "x07"], "ram"],
	["X, another ship and back, a click on the enemy", [], ["X", "pick x05", "pick x04", "|", "click enemy"], [[3, 6, 0], "", 0, "x07"], "ram"],
	["a move planned, the ability, Esc, a click on a hex it reaches", ["click hex"], ["ability", "Esc", "|", "click blast"], [[5, 11, 0], "blast", 0, ""], "blast"],
	["the ability, another ship and back, a click on a hex it reaches", [], ["ability", "pick x05", "pick x04", "|", "click blast"], [[5, 11, 0], "blast", 0, ""], "blast"],
	["a click, Esc, the same click", ["click other"], ["click hex", "Esc", "|", "click hex"], [[5, 11, 0], "6,11", 0, ""], "hex"],
	["a click, the right button, the same click", ["click other"], ["click hex", "right", "|", "click hex"], [[5, 11, 0], "6,11", 0, ""], "hex"],
	["a click, Cancel, the same click", ["click other"], ["click hex", "cancel", "|", "click hex"], [[5, 11, 0], "6,11", 0, ""], "hex"],
	["a click, another ship and back, the same click", ["click other"], ["click hex", "pick x05", "pick x04", "|", "click hex"], [[5, 11, 0], "6,11", 0, ""], "hex"],
	["a click, Esc, U twice, the same click", ["click other"], ["click hex", "Esc", "|", "U twice", "click hex"], [[5, 11, 0], "6,11", 0, ""], "hex"],
	["a click, Esc, the same click, E off the hexes, Enter", ["click other"], ["click hex", "Esc", "|", "click hex", "point off", "E", "Enter"], [[6, 11, 1], "", 1, ""], "hex"],
	["a click, the right button, Enter", [], ["click hex", "right", "|", "Enter"], [[5, 11, 0], "", 0, ""], "hex"],
	["the ability let go, a click, Space", ["ability"], ["click enemy", "|", "click hex", "Space"], [[6, 11, 0], "", 1, ""], "hex"],
	["the ability let go, a click, Enter", ["ability"], ["click enemy", "|", "click hex", "Enter"], [[6, 11, 0], "", 1, ""], "hex"],
	["an enemy pinned but not aimed at, E, Esc, Enter", ["click far"], ["E", "Esc", "|", "Enter"], [[5, 11, 0], "", 0, ""], "hex"],
	["an enemy pinned but not aimed at, the turn button, the right button, Enter", ["click far"], ["turn button", "right", "|", "Enter"], [[5, 11, 0], "", 0, ""], "hex"],
	["a turn in place, then Cancel in Cinematic view, Enter once the deck is back", ["point off"], ["E", "view", "cancel", "view", "|", "Enter"], [[5, 11, 0], "", 0, ""], "hex"],
	["ram armed, E over a blue hex, Esc, Space: the ship ends", ["X"], ["E", "Esc", "|", "Space"], [[3, 6, 0], "", 1, ""], "ram"],
	["ram armed, Q over a blue hex, the right button, Space: the ship ends", ["X"], ["Q", "right", "|", "Space"], [[3, 6, 0], "", 1, ""], "ram"],
	["the ability armed, E over a blue hex, Esc, Space: the ship ends", ["ability"], ["E", "Esc", "|", "Space"], [[5, 11, 0], "", 1, ""], "blast"],
	["a wing picked, E over a blue hex, Cancel, Space: the ship ends", ["click wing", "point hex"], ["E", "cancel", "|", "Space"], [[5, 11, 0], "", 1]],
	["another ship looked at while this one acts, Enter", [], ["click hex", "pick x05", "|", "Enter"], [[6, 11, 0], "", 1, ""], "acting"],
]


# The target card closed while orders wait: they go with it, so what is given after it does what it does with the card closed
# first (Chair Gate on PR 4412). With no wait only what comes from "close" on is given.
const CLOSE_LINES := [
	["X, the card closed, a click on the enemy", ["click enemy"], ["X", "close", "|", "click enemy"], [[3, 6, 0], "", 0, "x07"], "ram"],
	["the Ram button, the card closed, a click on the enemy", ["click enemy"], ["ram", "close", "|", "click enemy"], [[3, 6, 0], "", 0, "x07"], "ram"],
	["the Ram button, the card closed", ["click enemy"], ["ram", "close"], [[3, 6, 0], "", 0, ""], "ram"],
	["the Ram button, a click that lets it go, the card closed, a click on the enemy", ["click enemy"], ["ram", "click ahead", "close", "|", "click enemy"], [[3, 6, 0], "", 0, "x07"], "ram"],
	["the ability, the card closed, a click on a hex it reaches", ["click enemy"], ["ability", "close", "|", "click blast"], [[5, 11, 0], "blast", 0, ""], "blast"],
	["a move planned and an enemy aimed at, Enter, the card closed", ["click ahead", "click enemy"], ["Enter", "close"], [[3, 6, 0], "4,6", 0, ""], "ram"],
	["an enemy pinned but not aimed at, a click, the card closed, E off the hexes, Enter", ["click far"], ["click hex", "close", "|", "point off", "E", "Enter"], [[5, 11, 1], "", 1, ""], "hex"],
	["Burn and fire, E, the card closed, Space: the ship ends", ["click burn"], ["E", "close", "|", "Space"], [[5, 11, 0], "", 1, ""], "hex"],
]


func _check_same_as_no_wait(name: String, before: Array, line: Array, end: Array, battle := "") -> void:
	var want := {}
	for wait: String in ["no wait", "a busy worker", "a finished worker", "U twice"]:
		var b := _ram_battle() if battle == "ram" else _preview_battle()
		if b == null:
			return
		b.VU["x04"]["active"] = battle == "acting"
		b.real_select = battle != ""
		if battle == "blast":
			b.real_ui = true
			b.api.unit("x04")["ab"] = "nova"
			b.api.unit("x04")["abCd"] = 0
			b._sync(b.api.view())
			for h in b._ui("x04").get("ability", {}).get("hexes", []):
				b.blast = Vector2i(int(h["q"]), int(h["r"]))
				if b.blast != TURN_HEX and b.reach_map.has(b.board.key(b.blast.x, b.blast.y)):
					break
			_check(b.reach_map.has(b.board.key(b.blast.x, b.blast.y)), "blast fixture: the ability reaches a blue hex (%s)" % b.blast)
		elif battle == "guns":
			_two_guns_on_x07(b)
		elif battle != "ram":
			b._sel_unit()["ab"] = "nova"
			b.VU["x05"]["squadron"] = battle == ""
			if battle == "hex":
				b.VU["x08"]["q"] = 17   # no gun reaches it and no burn does: a click there pins it and aims at nothing
				b.VU["x08"]["r"] = 5
				b.api.unit("x08")["q"] = 17
				b.api.unit("x08")["r"] = 5
		for step: String in before:
			_give(b, step)
		_check("click far" not in before or (b._pinned_uid == "x08" and b.target == "" and b.aims.is_empty()), "%s: the fixture pins x08 and aims at nothing (%s, '%s')" % [name, b._pinned_uid, b.target])
		_check("click burn" not in before or b.atk != null, "%s: the fixture aims Burn and fire" % name)
		_check(battle != "guns" or (b.aims.size() == 1 and b._pinned_uid == "x07" and (b.aims[0]["guns"] as Array).size() > 1), "%s: the fixture aims two guns" % name)
		var hull := int(b.api.unit("x07")["hp"])
		var gate := _hold_threat_worker(b) if wait != "no wait" else null
		var done := line.find("|") if "|" in line else 1   # how much is given before the worker finishes
		for i in range(maxi(0, line.find("close")) if gate == null else 0, line.size()):
			if i == done and wait == "a finished worker":
				_finish_threat_worker(b, gate)
				b._worker_owns_rules()
			_give(b, line[i])
		if wait == "U twice":
			b._on_key(KEY_U)
			b._on_key(KEY_U)
		b.set_process(true)   # what is left once a command has played goes on from there
		if wait in ["a busy worker", "U twice"]:
			await _release_threat_worker(b, gate)
		await _settle(b)
		var got := _turn_result(b)
		got.merge({"target": b.target, "aims": b.aims, "mode": b.mode, "wing": b.wing_sel, "pinned": b._pinned_uid, "steps": b.plan_steps.size(), "up": b.sel, "menus": b.menus})
		if gate == null:
			want = got
			var is_end := [got["ship"], got["plan"], got["commands"], got["pinned"]].slice(0, end.size())
			_check(is_end == end.map(func(v): return b.board.key(b.blast.x, b.blast.y) if v is String and v == "blast" else v), "%s, no wait: %s, not %s" % [name, is_end, end])
		_check(end.size() < 4 or int(b.api.unit("x07")["hp"]) == hull and b.menus == 0, "%s, %s: nobody is hit and no menu opens" % [name, wait])
		_check(got == want and b._threat_inputs.is_empty() and b._click_q.is_empty(), "%s, %s: ends as it does with no wait (%s, not %s)" % [name, wait, got, want])
		_free_battle(b)


# A click on another of your ships that still waits when Esc comes is taken back like any other: the ship on the screen stays
# up, and the order after it is that ship's.
func _check_cancel_drops_a_ship_pick() -> void:
	for wait: String in ["a busy worker", "a finished worker"]:
		var b := _preview_battle()
		if b == null:
			return
		b.real_select = true
		var gate := _hold_threat_worker(b)
		_give(b, "click wing")
		_check(b.sel == "x04" and b._threat_inputs.size() == 1, "a ship clicked, then Esc: the click waits")
		b._on_key(KEY_ESCAPE)
		_check(b._threat_inputs.is_empty() and b._pressed.is_empty() and b._click_q.is_empty() and b.menus == 0, "a ship clicked, then Esc: the click is gone, and no menu opens")
		if wait == "a finished worker":
			_finish_threat_worker(b, gate)
			b._worker_owns_rules()
		b._on_key(KEY_B)
		if wait == "a busy worker":
			await _release_threat_worker(b, gate)
		_check(b.commands == 1 and b.sent_by == "x04", "a ship clicked, then Esc, then B, %s: the ship on the screen braces (%d commands, %s)" % [wait, b.commands, b.sent_by])
		await _settle(b)   # the brace plays out before the battle goes
		_free_battle(b)


# An order that changes nothing leaves Esc nothing to take back, so Esc opens the menu as it does with no wait.
func _check_esc_after_nothing(order: String) -> void:
	for wait: String in ["no wait", "a busy worker", "a finished worker"]:
		var b := _preview_battle()
		if b == null:
			return
		b.real_select = true
		b.real_ui = true
		b._ui("x04")   # as the deck has read it
		var gate := _hold_threat_worker(b) if wait != "no wait" else null
		_give(b, order)
		_check(gate == null or b._threat_inputs.size() == 1, "%s, then Esc: the order waits" % order)
		if wait == "a finished worker":
			_finish_threat_worker(b, gate)
			b._worker_owns_rules()
		b._on_key(KEY_ESCAPE)
		_check(b.menus == 1 and b.commands == 0, "%s, then Esc, %s: the menu opens (%d)" % [order, wait, b.menus])
		if wait == "a busy worker":
			await _release_threat_worker(b, gate)
		_free_battle(b)


# Undo plays out as a command, so a click given behind it, for the board before it, is void, and E and Enter go with that click:
# they were for the hex it would have planned.
func _check_void_click_takes_the_rest() -> void:
	var b := _preview_battle()
	if b == null:
		return
	b.real_select = true
	b.api.set_undo(true)
	b.set_process(true)
	b._on_click()
	b._on_key(KEY_ENTER)
	await _settle(b)
	_check(b.commands == 1 and _turn_result(b)["ship"] == [6, 11, 0] and b._active_id() == "x04", "a move sent, then Undo: the ship has moved (%s)" % _turn_result(b))
	var gate := _hold_threat_worker(b)
	for step: String in ["Backspace", "click other", "point off", "E", "Enter"]:
		_give(b, step)
	_check(b._threat_inputs.size() == 4, "a move sent, then Undo, a click, E and Enter: all four wait")
	await _release_threat_worker(b, gate)
	await _settle(b)
	var got := _turn_result(b)
	_check(b.commands == 2 and got["ship"] == [5, 11, 0] and b.plan == null and b._threat_inputs.is_empty(), "a move sent, then Undo, a click, E and Enter: the move is taken back and nothing else is sent (%s)" % got)
	_free_battle(b)


# Every enemy has acted, so the next ship is up the moment this one ends. What was given to this one after its end is no order
# to the next: a second End ship does not end that one too.
func _check_line_stops_at_the_next_ship() -> void:
	var b := _preview_battle()
	if b == null:
		return
	b.real_select = true
	b.at_once = true
	for u in b.api.R.alive("enemy"):
		u["activated"] = true
	b.api.version += 1
	b._sync(b.api.view())
	b._update_reach()
	var gate := _hold_threat_worker(b)
	b._on_action("end", null)
	b._on_key(KEY_E)
	b._on_action("end", null)
	_check(b._threat_inputs.size() == 3, "the next ship up at once: all three wait")
	await _release_threat_worker(b, gate)
	await _settle(b)
	_check(b.selects == 1 and b.commands == 1 and b.plan == null and b._threat_inputs.is_empty(), "the next ship up at once: it is given nothing (%d ships, %d commands, plan %s)" % [b.selects, b.commands, b.plan])
	_check(b.sel != "" and b._usable(b._sel_unit()) and b.sel == b.plog.open_for(), "the next ship up at once: it stays up (ship '%s', log '%s')" % [b.sel, b.plog.open_for()])
	_free_battle(b)


# An enemy ship acts: the ring is its own, and U twice brings it back (Astra on PR 4412).
func _check_acting_ring() -> void:
	var b := _preview_battle()
	if b == null:
		return
	b.real_refresh = true
	b.real_ui = true
	b._ptr_pos = Vector2(-1, -1)   # no pointer on the board
	var rings := {}
	for id: String in ["x04", "x07"]:
		b.views[id] = Ring.new()
		b.views[id].id = id
		b.views[id].rings = rings
	b.api.phase = "enemy"
	b._play_event({"t": "activation", "unit": "x07", "side": "enemy"})
	var red: Color = Battle.Board.LS.col("select_enemy")
	_check(rings == {"x07": red}, "an enemy ship acts: the ring is its own (%s)" % rings)
	b._on_key(KEY_U)
	_check(rings.is_empty(), "an enemy ship acts, Cinematic view: no ring (%s)" % rings)
	b._on_key(KEY_U)
	_check(rings == {"x07": red}, "an enemy ship acts, U twice: the ring is its own again (%s)" % rings)
	for id: String in b.views:
		b.views[id].free()
	b.views.clear()
	_free_battle(b)


# A ship picked while the worker runs has its hexes as soon as the worker is done, so E and a click on one of them do what they
# do with no wait.
func _check_ship_picked_behind_worker() -> void:
	var want := []
	for wait: String in ["no wait", "a busy worker", "a finished worker"]:
		var b := _preview_battle()
		if b == null:
			return
		b.real_select = true
		b.select("x05")
		var to := Vector2i.ZERO
		for at: String in b.reach_map:
			if at != b._own_hex() and (b.reach_alt[at] as Array).size() > 2:
				to = Vector2i(int(b.reach_map[at]["q"]), int(b.reach_map[at]["r"]))
				break
		b.select("x04")
		var gate := _hold_threat_worker(b) if wait != "no wait" else null
		b._on_action("pick", "x05")
		if wait == "a finished worker":
			_finish_threat_worker(b, gate)
			b._worker_owns_rules()
		b.hover = to
		b._on_key(KEY_E)
		b._on_click()
		if wait == "a busy worker":
			await _release_threat_worker(b, gate)
		await _settle(b)
		var got := [b.sel, b.plan_k, -1 if b.plan == null else int(b.plan["f"]), b.plan != null and b.plan.has("rot")]
		if gate == null:
			want = got
		_check(got == want and got[0] == "x05" and got[1] == b.board.key(to.x, to.y) and not got[3], "another ship picked, then E and a click on its hex, %s: %s, not %s" % [wait, got, want])
		_free_battle(b)


# A ship that ends by itself does so through a cancel: that was no order of the player's, and dropping it would hold the ship.
func _check_auto_end_after_cancel(cancel: String) -> void:
	var b := _battle()
	if b == null:
		return
	b._rotate(1)
	var gate := _hold_threat_worker(b)
	b._on_key(KEY_B)
	b.exhausted = true
	b.VU[b.sel]["active"] = true
	b._auto_end(b.sel)
	await create_timer(0.9).timeout
	b._on_click()
	_check(b._threat_inputs.size() == 2 and b.ending, "%s before an automatic end: a brace and the end wait, a click does not" % cancel)
	if cancel == "Esc":
		b._on_key(KEY_ESCAPE)
	else:
		b.real_select = true
		b.select(str(b.api.R.alive("player")[0]["id"]))
	_check(b._threat_inputs.size() == 1 and b._pressed.is_empty() and b.ending and b.plan == null, "%s before an automatic end: only the end still waits (%d)" % [cancel, b._threat_inputs.size()])
	await _release_threat_worker(b, gate)
	_check(not b.ending and b.commands == 1 and b._threat_inputs.is_empty(), "%s before an automatic end: the ship still ends, once (%d commands)" % [cancel, b.commands])
	_free_battle(b)


func _check_retire_empties_the_line() -> void:
	var b := _battle()
	if b == null:
		return
	b._threat_busy = true
	b._on_key(KEY_E)
	b.hover = TURN_HEX
	b._threat_busy = false
	b._on_click()
	_check(b._threat_inputs.size() == 2 and not b._pressed.is_empty(), "leaving the battle: a turn and a click wait")
	b._retire()
	_check(b._threat_inputs.is_empty() and b._pressed.is_empty() and b._click_q.is_empty(), "leaving the battle leaves nothing waiting (%d, %d)" % [b._threat_inputs.size(), b._pressed.size()])
	_free_battle(b)


func _give(b: TestBattle, step: String) -> void:
	var to := TURN_HEX
	match step.get_slice(" ", 1):
		"off": to = Vector2i(99999, 99999)
		"nothing": to = Vector2i(20, 0)
		"ahead": to = RAM_OFF
		"blast": to = b.blast
		"enemy", "wing", "far", "burn":
			var u: Dictionary = b.VU[{"enemy": "x07", "wing": "x05", "far": "x08", "burn": "x09"}[step.get_slice(" ", 1)]]
			to = Vector2i(int(u["q"]), int(u["r"]))
		"other":
			for at: String in b.reach_map:
				if at not in [b.board.key(TURN_HEX.x, TURN_HEX.y), b.board.key(5, 11)]:
					to = Vector2i(int(b.reach_map[at]["q"]), int(b.reach_map[at]["r"]))
					break
	match step.get_slice(" ", 0):
		"click":
			b.hover = to
			b._on_click()
		"point": b.hover = to
		"turn": b._on_action("rotr", null)
		"ability", "ram", "cancel": b._on_action(step, null)
		"close": b._on_action("close_target", b._pinned_uid)
		"gun": b._on_action("toggle_weapon", 0 if b.aims.is_empty() else b.aims[0]["guns"][0])
		"section": b._on_action("called", "prow")
		"pick": b._on_action("pick", step.get_slice(" ", 1))
		"right":
			for pressed: bool in [true, false]:
				var e := InputEventMouseButton.new()
				e.button_index = MOUSE_BUTTON_RIGHT
				e.pressed = pressed
				b._input(e)
		"view": b._on_key(KEY_U)
		"U":
			b._on_key(KEY_U)
			b._on_key(KEY_U)
		"Space": b._on_key(KEY_SPACE)
		"X": b._on_key(KEY_X)
		"E": b._on_key(KEY_E)
		"Q": b._on_key(KEY_Q)
		"Enter": b._on_key(KEY_ENTER)
		"Esc": b._on_key(KEY_ESCAPE)
		"Backspace": b._on_key(KEY_BACKSPACE)
