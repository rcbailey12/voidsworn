extends SceneTree
# Issue 4530: five faults in the battle's orders, and Ryan's ruling on the End ship button.
#   B1   a ship handed over in the same call that ended the last one stays up (every enemy has already acted)
#   B2   an answered "you may" prompt stays closed while its Command plays, so Enter still hurries it
#   B3   after Undo the blue hexes match the rules and take a click, also with Reach Hatching and the Threat Map off
#   B4   a hurry given to your own volley never reaches the next enemy turn, and one given while the enemy thinks does
#   B5   Retreat opens its prompt while the threat map is still being worked out
#   3A#5 the End ship button refuses with an open plan, as G does
# B1, B5 and 3A#5 run on a bare battle with the real rules, commands and hand-over. The rest, and B1 once more, run in the
# real battle scene. Prints one PASS or FAIL line for each item.
# Run: godot --headless --path godot --script res://scenes/battle/test/battle_input_burn4_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const Hud := preload("res://ui/battle/hud.gd")
const Sfx := preload("res://audio/sfx.gd")
const LOOK := preload("res://world/board_look.gd")
const PlayLog := preload("res://scenes/battle/play_log.gd")
const SEEDS := 200
const FLOOR := 0.40   # written out here, so lowering the game's own number fails


# No board, hulls or effects. A batch with nothing to show plays through the real code, which never waits a frame.
class Bare extends Battle:
	var spent := false

	func _ready() -> void:
		set_process(false)

	func _refresh_ui() -> void:
		pass

	func _overlay() -> void:
		pass

	func _clear_overlay() -> void:
		pass

	func _frame_planning() -> void:
		pass

	func _update_reach() -> void:
		pass

	func _nothing_left(_id: String) -> bool:
		return spent

	func _play_batch(bt: Dictionary) -> void:
		if (bt["events"] as Array).is_empty():
			await super._play_batch(bt)
		else:
			await get_tree().process_frame

	func _sync(view: Dictionary) -> void:
		V = view
		_index_view()


class Live extends Battle:
	var waits: Array[float] = []   # the pace of every plain wait in an enemy's turn
	var hurry_thinking := false

	func wait(ms: float, skippable_cut := false) -> void:
		if _acting != "":
			waits.append(speed)
		await super.wait(ms, skippable_cut)

	func _think() -> Variant:
		var batch = await super._think()
		if hurry_thinking:
			hurry_thinking = false
			_on_key(KEY_ENTER)
		return batch


var failures := 0
var faults: Array[String] = []
var tables := API.TableCache.new()
var item_ms := Time.get_ticks_msec()


func _init() -> void:
	GUARD.arm(self, "battle_input_burn4_check")
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if not ok:
		faults.append(what)


func _item(id: String, what: String) -> void:
	if faults.is_empty():
		print("PASS %s: %s [%.1f s]" % [id, what, (Time.get_ticks_msec() - item_ms) / 1000.0])
	else:
		failures += 1
		printerr("FAIL %s: %s (%d faults; first: %s)" % [id, what, faults.size(), "; ".join(faults.slice(0, 3))])
	faults.clear()
	item_ms = Time.get_ticks_msec()


func _run() -> void:
	LOOK.set_look("cine", false)
	await _b1_hand_over()
	await _b5_retreat()
	await _end_button()
	await _live()
	print("battle input burn4 check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures else 0)


# ---------------------------------------------------------------- the bare battle

func _bare(scenario) -> Bare:
	var b := Bare.new()
	b.api = API.new()
	var err: String = b.api.load_rules(API.TABLES_PATH, tables)
	if err != "":
		printerr("FAIL: ", err)
		quit(1)
	b.PACE = b._api_tables()["PACE"]
	b.danger_on = false
	b.hud = Hud.new()
	b.sfx = Sfx.new()
	b.board = Battle.Board.new()
	b.cam = Battle.CamRig.new()
	for part: Node in [b.hud, b.board, b.cam]:
		b.add_child(part)
	root.add_child(b)
	b.opening = true   # skips only the camera glide
	_deal(b, scenario)
	return b


# A new fight on the same battle, at its first ship.
func _deal(b: Bare, scenario) -> void:
	b.api.new_battle_scenario(scenario)
	b.api.take_events()   # the battle's own start is over: the first command has only its own events to play
	b._sync(b.api.view())
	b.plog = PlayLog.new()
	b.sel = ""
	b.up_idx = -1
	b._hand_over()
	b.handed_t = -1.0


func _free_bare(b: Bare) -> void:
	b.sfx.free()
	b.free()


func _settle(b: Battle, ms := 20000) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms:
		if not b.busy and not b.thinking and not b._threat_busy and b.batches.is_empty() and b._threat_inputs.is_empty():
			return true
		await process_frame
	return false


func _done_ships(b: Battle) -> Array:
	return b.api.R.alive("player").filter(func(u): return b.api.R.jt(u.get("activated"))).map(func(u): return str(u["id"]))


func _ship_is_up(b: Battle) -> bool:
	return b.sel != "" and b._usable(b._sel_unit()) and b.sel == b.plog.open_for()


# Bound to a static function, the queued task itself holds the gate (issues 4335, 4351).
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
	for i in 4:
		await process_frame


# ---------------------------------------------------------------- B1

func _b1_hand_over() -> void:
	# the plain case: three ships, and every enemy has acted
	var b := _bare("s1")
	for u in b.api.R.alive("enemy"):
		u["activated"] = true
	var first := b.sel
	b._on_key(KEY_SPACE)
	_check(await _settle(b) and b.sel != first and _ship_is_up(b), "s1, Space with no enemy left to act: the next ship is up ('%s', log '%s')" % [b.sel, b.plog.open_for()])
	var presses := 0
	var at_once := 0
	for s in range(1, SEEDS + 1):
		var got: Array = await _hand_over_line(b, s)
		presses += int(got[0])
		at_once += int(got[1])
	_free_bare(b)
	_check(presses >= SEEDS * 2 and at_once >= SEEDS, "the seeds reach the case: %d presses, %d with no enemy left to act" % [presses, at_once])
	_item("B1", "the next ship stays up, however the last one ended (%d seeds, %d presses, %d with no enemy left)" % [SEEDS, presses, at_once])


# One round of 2 to 6 ships against 1 to 3, each ended by Space, the button or itself.
func _hand_over_line(b: Bare, seed_n: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_n
	var sc := {"seed": 1000 + seed_n, "sector": 1, "admiral": "vex", "fleet": [], "fac": "meridian", "enemies": [], "obj": "rout",
		"shape": "open", "map": "open", "dep": "line", "kind": "battle", "rounds": 12}
	for i in rng.randi_range(2, 6):
		sc["fleet"].append(["warden", "harrow"][rng.randi() % 2])
	for i in rng.randi_range(1, 3):
		sc["enemies"].append("h_picket")
	_deal(b, sc)
	var presses := 0
	var at_once := 0
	var says := ""
	while int(b.V["round"]) == 1 and b.api.phase == "player" and presses < 8:
		var ship := b.sel
		var before := _done_ships(b)
		var logged: int = b.plog.acts.size()
		var left: Array = b.api._pendingE()
		var how: String = ["Space", "the button", "itself"][rng.randi() % 3]
		says = "seed %d, press %d by %s" % [seed_n, presses + 1, how]
		b.handed_t = -1.0
		match how:
			"Space": b._on_key(KEY_SPACE)
			"the button": b._on_action("end", null)
			"itself":
				b.api.R.B["activeUnit"] = b.api.unit(ship)
				b._sync(b.api.view())
				b.spent = true
				b.ending = true
				b._auto_end_finish(ship, 1)
				b.spent = false
		presses += 1
		at_once += int(left.is_empty())
		_check(await _settle(b), says + ": the battle settles")
		var ended: Array = b.plog.acts.slice(logged)
		_check(ended.size() == 1 and str(ended[0]["ship"]) == ship, "%s: only %s ends (%s)" % [says, ship, ended.map(func(e): return e["ship"])])
		if int(b.V["round"]) == 1:
			var now := _done_ships(b).filter(func(id): return id not in before)
			_check(now == [ship], "%s: the rules end %s alone (%s)" % [says, ship, now])
		if b.api.phase == "player" and not b.ended and not b._ready_ships().is_empty() and not _ship_is_up(b):
			_check(false, "%s: a ship is up ('%s', log '%s')" % [says, b.sel, b.plog.open_for()])
			break
	return [presses, at_once]


# ---------------------------------------------------------------- B5

func _b5_retreat() -> void:
	for state: String in ["", "no retreat here", "an order plays", "the ship is ending", "the enemy's turn"]:
		var b := _bare("s1")
		b.can_retreat = state != "no retreat here"
		b.busy = state == "an order plays"
		b.ending = state == "the ship is ending"
		if state == "the enemy's turn":
			b.api.phase = "enemy"
		var gate := _hold_threat_worker(b)
		b._on_action("retreat", null)
		var at_press: bool = b.hud.menu != null and b.hud.menu_tag == "retreat_prompt"
		_check(at_press == (state == "") and not b.ended, "Retreat with the threat map running (%s): prompt %s" % [state, at_press])
		await _release_threat_worker(b, gate)
		_check((b.hud.menu != null) == (state == ""), "the prompt is the same once the map is done (%s)" % state)
		if state == "":
			b._on_action("menu_close", null)
			_check(b.hud.menu == null and not b.ended and b._can_act(), "Stay goes on with the battle")
			gate = _hold_threat_worker(b)
			b._on_action("retreat", null)
			b._on_action("retreat_confirm", null)
			_check(b.ended and b.result.is_empty(), "Retreat waits for the threat map before it leaves")
			await _release_threat_worker(b, gate)
			_check(b.result.get("result") == "retreat", "and then leaves (%s)" % [b.result.get("result")])
		_free_bare(b)
	_item("B5", "a Retreat click opens its prompt while the threat map is worked out, and only on your turn")


# ---------------------------------------------------------------- 3A #5

func _open(b: Bare, what: String) -> void:
	var foe := str(b.api.R.alive("enemy")[0]["id"])
	match what:
		"a turn": b._rotate(1)
		"a target": b.target = foe
		"an aimed gun": b.aims = [{"tid": foe, "guns": [0], "sec": null}]
		"ram": b._enter_targeting_mode("ram")
		"a jump": b._enter_targeting_mode("blink")


func _state(b: Bare) -> Array:
	return [b.sel, b.plan, b.plan_k, b.target, b.aims, b.mode, b.plog.open_for(), _done_ships(b), b.api.phase, b.hud.toast_lbl.text]


func _end_button() -> void:
	for what: String in ["a turn", "a target", "an aimed gun", "ram", "a jump"]:
		var seen := []
		for how: String in ["G", "the button"]:
			var b := _bare("s1")
			_open(b, what)
			_check(b._sync_input_state() != Battle.InputState.IDLE, "fixture: %s is open" % what)
			b.hud.toast("")
			var before := _state(b)
			if how == "G":
				b._on_key(KEY_G)
			else:
				b._on_action("end", null)
			await _settle(b)
			var after := _state(b)
			_check(after.slice(0, 9) == before.slice(0, 9), "%s with %s open keeps the ship and the plan (%s, was %s)" % [how, what, after, before])
			_check(str(after[9]).contains("ancel (Esc)"), "%s with %s open says what to do ('%s')" % [how, what, after[9]])
			seen.append(after)
			# once it is cancelled, End ship ends the ship
			b._on_key(KEY_ESCAPE)
			b.handed_t = -1.0
			b._on_action("end", null)
			await _settle(b)
			_check(_done_ships(b) == [before[0]], "%s cancelled: the button ends the ship (%s)" % [what, _done_ships(b)])
			_free_bare(b)
		_check(seen[0] == seen[1], "the button and G do the same with %s open (%s and %s)" % [what, seen[1], seen[0]])
	# a turn and then End ship, both given while the threat map runs: the plan is up when End ship has its turn
	var b := _bare("s1")
	var gate := _hold_threat_worker(b)
	b._on_action("rotr", null)
	b._on_action("end", null)
	_check(b._threat_inputs.size() == 2, "a turn and End ship both wait")
	await _release_threat_worker(b, gate)
	await _settle(b)
	_check(b.plan != null and _done_ships(b).is_empty(), "a waiting End ship refuses behind a waiting turn (%s)" % [_done_ships(b)])
	# a ship with nothing left still ends by itself: that is no press of the player's
	b.api.R.B["activeUnit"] = b.api.unit(b.sel)
	b._sync(b.api.view())
	b.spent = true
	b.ending = true
	b._auto_end_finish(b.sel, 1)
	b.spent = false
	await _settle(b)
	_check(_done_ships(b).size() == 1, "a ship with nothing left ends by itself over an open plan (%s)" % [_done_ships(b)])
	_free_bare(b)
	_item("3A#5", "End ship refuses with a plan, an aim or a targeting mode open, as G does")


# ---------------------------------------------------------------- the real scene

func _begin(b: Live, scenario: String) -> void:
	var api := API.new()
	var err: String = api.load_rules(API.TABLES_PATH, tables)
	if err != "":
		printerr("FAIL: ", err)
		quit(1)
	api.structured_events = true
	api.new_battle_scenario(scenario)
	api.set_undo(true)
	api.R.B["terrain"].clear()
	b.danger_on = false
	b.threat_on = false
	await b._begin(api)
	while b.opening or b.busy:
		await process_frame
	b._sync_ask()
	_check(await _settle(b, 60000) and b._can_act(), scenario + " reached the player's turn")


func _live() -> void:
	var b := Live.new()
	b.cine = "off"
	b.follow = false
	b.tips_off = true
	b.external = true
	root.add_child(b)
	for answer: String in ["yes", "no"]:
		await _begin(b, "t7a_debtdue")
		await _b2_answer(b, answer)
	_item("B2", "an answered prompt stays closed while its Command plays, and Enter hurries it")
	await _begin(b, "s1")
	await _b3_undo(b)
	_item("B3", "after Undo the blue hexes are the rules' own and take a click, with either overlay on or off")
	await _begin(b, "s1")
	await _b4_hurry(b)
	_item("B4", "a hurry stops with the batch it was given to, and one given while the enemy thinks reaches its turn")
	await _begin(b, "s1")
	for u in b.api.R.alive("enemy"):
		u["activated"] = true
	b.api.version += 1
	b._sync(b.api.view())
	var first := b.sel
	b._on_action("end", null)
	_check(await _settle(b) and b.sel != first and _ship_is_up(b) and not b.reach_map.is_empty(), "the next ship is up with its blue hexes ('%s')" % b.sel)
	_check(str(b._card_info()["name"]) == b._name(b.sel), "its card is up (%s)" % b._card_info()["name"])
	_item("B1 in the scene", "the ship handed over in the same call keeps its card and its hexes")
	b.queue_free()
	await process_frame


func _b2_answer(b: Live, answer: String) -> void:
	b._on_action("command", null)
	b._on_action("command", null)
	_check(not b.api.ask().is_empty() and b.hud.ask_panel != null and not b.hud.ledger.ask.is_empty(), answer + ": the Command opens its prompt")
	b.skip = false
	b._on_action("ask", answer)
	_check(b.busy and b.api.ask().is_empty(), answer + ": the rules take the answer and the Command plays")
	var frames := 0
	var back := 0
	var hurried := false
	var t0 := Time.get_ticks_msec()
	while b.busy and Time.get_ticks_msec() - t0 < 30000:
		frames += 1
		if b.api.ask().is_empty() and (b.hud.ask_panel != null or not b.hud.ledger.ask.is_empty()):
			back += 1
		if frames == 2:
			b._on_key(KEY_ENTER)
			hurried = b.skip
		await process_frame
	_check(frames > 2 and back == 0, "%s: the prompt stays closed while the Command plays (back in %d of %d frames)" % [answer, back, frames])
	_check(hurried, answer + ": Enter hurries the Command")
	_check(await _settle(b) and b.hud.ask_panel == null, answer + ": no prompt afterwards")
	var asks := 0
	for entry: Dictionary in b.plog.acts + [b.plog.cur]:
		asks += (entry.get("acts", []) as Array).filter(func(a): return str(a["k"]).begins_with("ask ")).size()
	_check(asks == 1, "%s: one answer in the play log (%d)" % [answer, asks])


func _hexes(b: Battle) -> Array:
	var out: Array = b.reach_map.keys()
	out.sort()
	return out


# The blue hexes are what the rules say this ship can reach.
func _reach_true(b: Battle) -> bool:
	if not b._can_act() or not b._usable(b._sel_unit()):
		return true
	var want := {}
	for st in b.api.reach(b.sel):
		want[b.board.key(st.q, st.r)] = true
	return want.size() == b.reach_map.size() and want.has_all(b.reach_map.keys())


func _b3_undo(b: Live) -> void:
	b.user_speed = 0.1
	var ship := b.sel
	var before := _hexes(b)
	var one_hex: Array = b.api.reach(ship).filter(func(st): return st.path.size() == 1 and not bool(st.path[0].get("rot", false)))
	_check(not one_hex.is_empty() and b._cmd(func(): return b.api.move(ship, one_hex[0])), "a one-hex move plays")
	await _settle(b)
	_check(bool(b.VU[ship].get("undo", false)), "it can be taken back")
	b._on_key(KEY_BACKSPACE)
	await _settle(b)
	# nothing refreshes the screen by hand here: the player only moves the pointer
	_check(b.sel == ship and not before.is_empty() and _hexes(b) == before, "Backspace brings back all the blue hexes (%d of %d)" % [b.reach_map.size(), before.size()])
	for at: String in before:
		var st: Dictionary = b.reach_map.get(at, {})
		if at != b._own_hex() and (st.is_empty() or b._unit_at(int(st["q"]), int(st["r"])).is_empty()):
			var hex := at.split(",")
			b.hover = Vector2i(int(hex[0]), int(hex[1]))
			b._on_click()
			break
	_check(b.plan != null, "a click on one of them plans the move")
	if b.plan != null:
		b._on_key(KEY_ESCAPE)   # with nothing planned it would open the menu
	# moves, turns and undos in a random order, under each pair of overlay settings
	var rng := RandomNumberGenerator.new()
	rng.seed = 4530
	for overlays: Array in [[false, false], [true, false], [false, true], [true, true]]:
		b.danger_on = overlays[0]
		b.threat_on = overlays[1]
		b._refresh_ui()
		await _settle(b)
		var line := PackedStringArray()
		for i in 6:
			var does: String = ["move", "turn", "undo"][rng.randi() % 3] if i % 2 == 0 else "undo"
			match does:
				"move":
					var open: Array = b.api.reach(b.sel).filter(func(st): return st.cost > 0 and st.path.size() <= 2)
					if not open.is_empty():
						var to: Dictionary = open[rng.randi() % open.size()]
						b._cmd(func(): return b.api.move(b.sel, to))
				"turn":
					b._rotate(1 if rng.randi() % 2 == 0 else -1)
					b._on_key(KEY_ENTER)
				"undo": b._on_key(KEY_BACKSPACE)
			line.append(does)
			var settled := await _settle(b)
			while b.ending:
				await process_frame
			_check(settled and _reach_true(b), "hatching %s, threat map %s, %s: the blue hexes are the rules' (%d)" % [overlays[0], overlays[1], ", ".join(line), b.reach_map.size()])
	b.danger_on = false
	b.threat_on = false
	b.user_speed = 1.0


func _b4_hurry(b: Live) -> void:
	var R = b.api.R
	var ship := b.sel
	var shooter: Dictionary = b.api.unit(ship)
	var foe: Dictionary = R.alive("enemy")[0]
	var dir: Array = R.DIRS[int(shooter["facing"])]
	foe["q"] = int(shooter["q"]) + 4 * int(dir[0])
	foe["r"] = int(shooter["r"]) + 4 * int(dir[1])
	b.api.version += 1
	b._sync(b.api.view())
	b._refresh_ui()
	await _settle(b)
	var gun := -1
	for i in (shooter["weapons"] as Array).size():
		if b.api.can_fire(ship, i, str(foe["id"])):
			gun = i
			break
	_check(gun >= 0 and b._cmd(func(): return b.api.fire(ship, gun, str(foe["id"]))), "a gun fires")
	await process_frame
	b._on_key(KEY_ENTER)
	_check(b.busy and b.skip, "Enter hurries your own volley")
	await _settle(b)
	_check(not b.skip, "the hurry is over with the volley")
	while b.ending:
		await process_frame
	await _settle(b)
	if not b._active_id().is_empty():
		b.handed_t = -1.0
		b.waits.clear()
		b._on_action("end", null)
	await _settle(b, 60000)
	_check(not b.waits.is_empty() and b.waits.all(func(x: float) -> bool: return x >= FLOOR), "the enemy's turn keeps its own pace (%s)" % [b.waits])
	_check(b.plog.hurries == 0 and not b.skip, "and is not logged as hurried (%d)" % b.plog.hurries)
	# a hurry pressed while the enemy thinks is meant for its turn
	b.waits.clear()
	b.hurry_thinking = true
	b._on_action("end", null)
	await _settle(b, 60000)
	_check(not b.waits.is_empty() and b.waits.all(func(x: float) -> bool: return x <= float(b.PACE["skip"])), "a hurry given while the enemy thinks speeds its turn up (%s)" % [b.waits])
	_check(b.plog.hurries == 1 and not b.skip, "and is logged once (%d)" % b.plog.hurries)
