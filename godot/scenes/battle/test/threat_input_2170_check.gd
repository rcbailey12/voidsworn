extends SceneTree

const Battle := preload("res://scenes/battle/battle.gd")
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

	func _ready() -> void:
		set_process(false)

	func _refresh_ui() -> void:
		pass

	func _overlay() -> void:
		pass

	func _clear_overlay() -> void:
		pass

	func _ui(_id: String) -> Dictionary:
		return {"orders": {"brace": true}, "ram": {"target": "enemy"}}

	func _nothing_left(_id: String) -> bool:
		return exhausted

	func _cmd(f: Callable) -> bool:
		commands += 1
		if run_rules:
			return super._cmd(f)
		if play_commands:
			busy = true
		return true

	func _play_batch(bt: Dictionary) -> void:
		for event: Dictionary in bt["events"]:
			if event["t"] == "activation" and event["side"] == "enemy":
				enemy_acted = true
		await get_tree().process_frame

	func _sync(view: Dictionary) -> void:
		V = view
		_index_view()

	func select(id: String, _how := "pick") -> void:
		sel = id
		selects += 1


var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", label)


func _battle() -> TestBattle:
	var b := TestBattle.new()
	b.api = API.new()
	var err: String = b.api.load_rules()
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
	b.board = Battle.Board.new()
	b.cam = Battle.CamRig.new()
	b.add_child(b.hud)
	b.add_child(b.board)
	b.add_child(b.cam)
	root.add_child(b)
	return b


# Bound to a static function, the queued task itself holds the gate. A bare gate.wait would not (issues 4335, 4351).
static func _wait_at(gate: Semaphore) -> void:
	gate.wait()


func _hold_threat_worker(b: TestBattle) -> Semaphore:
	var gate := Semaphore.new()
	b._threat_tid = WorkerThreadPool.add_task(_wait_at.bind(gate))
	b._threat_busy = true
	b._threat_gen = b._gen
	b._threat_pending_version = int(b.api.version)
	return gate


func _release_threat_worker(b: TestBattle, gate: Semaphore) -> void:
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
	_check_rules_halt()
	for action: String in ["end", "undo", "confirm", "auto-end", "auto-end without worker", "end with prompt"]:
		await _check_modal(action)
	for route: String in ["HUD confirm", "Enter", "HUD end", "Space", "HUD undo", "Backspace", "B", "X", "click"]:
		await _check_cinematic_holds(route)
	for change: String in ["another ship", "another round", "a prompt", "the result"]:
		await _check_cinematic_restore(change)
	await _check_cinematic_fresh_orders()
	await _check_cinematic_auto_end()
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


func _check_rules_halt() -> void:
	var b := _battle()
	if b == null:
		return
	b._threat_busy = true
	b._on_key(KEY_B)
	b._threat_busy = false
	b.api.phase = "halted"
	b.api.halted = "threat check halt"
	b._process(0.0)
	_check(b._rules_halt_shown and is_instance_valid(b.hud.menu) and b.commands == 0,
		"the frame loop shows a rules halt before replaying any orders")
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
