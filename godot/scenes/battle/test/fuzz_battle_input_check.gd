extends SceneTree
# Burn 6 E1, suite 4 (Refs #4694). The runner, rules and input line are real. A frame advances the
# picture by one batch, so even a replay that interrupts a move is synchronous for FuzzKit.hunt.
const GUARD := preload("res://tools/ci/check_guard.gd")
const KIT := preload("res://tools/ci/fuzz_kit.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const Sfx := preload("res://audio/sfx.gd")
const SCRIPT := "res://scenes/battle/test/fuzz_battle_input_check.gd"
const KEYS := {"space": KEY_SPACE, "enter": KEY_ENTER, "g": KEY_G, "esc": KEY_ESCAPE, "back": KEY_BACKSPACE,
	"tab": KEY_TAB, "q": KEY_Q, "e": KEY_E, "b": KEY_B, "h": KEY_H, "x": KEY_X, "c": KEY_C, "view": KEY_U}
const CLICKS := ["blue", "foe", "own", "empty", "off"]
const BUTTONS := ["end", "next", "confirm", "cancel", "undo", "pick", "ram", "ability", "brace", "command",
	"close", "retreat", "stay", "tipok", "menu"]
const LET_GO := ["esc", "right", "cancel", "close"]
const END := ["space", "g", "end"]
const FLOORS := {"instant": 40, "doubleButton": 15, "doubleKey": 15, "playbackPick": 30, "aims": 40,
	"disarmed": 20, "held": 60, "classic": 10, "menuLines": 15, "pairs": 13, "auto": 1, "answers": 1,
	"guardButton": 1, "guardKey": 1, "queuedCommands": 1, "moveRests": 5, "aimRests": 5, "recoil": 1}

var kit := KIT.new("fuzz_battle_input", SCRIPT)
var coverage := {}
var args := KIT.options()
var wide: bool = args.get("case") == "wide"   # -- --case=wide for the 240-seed review run


func _init() -> void:
	GUARD.arm(self, "fuzz_battle_input_check", 360 if wide else 60)
	_run.call_deferred()


func _run() -> void:
	var start := Time.get_ticks_msec()
	var err: String = kit.load_rules()
	if err != "":
		printerr(err)
		kit.close()
		quit(2)
		return
	if not wide and args.has("case") and args.case != "sweep":
		var play := _line.bind(int(args.seed), args.case == "paired", args.case == "recoil")
		var said := kit.run(play, KIT.unpack(args.get("ops", "")))
		print("clean" if said == "" else "BROKEN " + said)
		kit.close()
		quit(int(said != ""))
		return
	var off: int = KIT.seed_offset(args)
	if off > 0:
		print("seed_offset=%d" % off)
	var seeds: int = 240 if wide else 40
	for n in range(1, seeds + 1):
		var eff: int = n + off
		# Spread the paired lines over all three starting hulls and both turn modes.
		var paired: bool = eff % 9 in [1, 5, 6]
		if kit.hunt("paired" if paired else "single", eff, _generate(eff), _line.bind(eff, paired)):
			# Count each seed once, never its comparison run or the shrinker's probes.
			for key in coverage:
				kit.count(key, coverage[key])
	# End the first or last ship, inspect it and open Command. The ship up must stay
	# up, including after wrap to fleet slot zero. Keep these out of the random counts.
	for line in ["late.0.0_end.0.0_pick.0.0_command.0.0_command.0.0",
			"pick.2.0_late.0.0_end.0.0_pick.2.0_command.0.0_command.0.0"]:
		kit.hunt("single", 1, KIT.unpack(line), _line.bind(1, false))
	# Brace on the finished card must leave both End (the exit probe) and Command working.
	for suffix in ["", "_command.0.0_command.0.0"]:
		var line := KIT.unpack("late.0.0_end.0.0_pick.0.0_brace.0.0" + suffix)
		kit.hunt("single", 15, line, _line.bind(15, false))
	# Classic advances beyond the previous ship even if Command is pressed during playback.
	kit.hunt("single", 24, KIT.unpack("space.0.0_command.0.0_command.0.0"), _line.bind(24, false))
	# Move one hex, look two ships ahead during the glide, then lose the mover to ram recoil.
	var recoil := KIT.unpack("blue.0.0_enter.0.0_pick.1.0_settle.0.0_ram.0.0_ram.0.0")
	if kit.hunt("recoil", 3, recoil, _line.bind(3, false, true)):
		kit.count("recoil", coverage.get("recoil", 0))
	# Stop with live aims and moves, then switch ships before committing either.
	for n in range(1, 7):
		var ops := KIT.unpack("foe.0.0_settle.0.0_tab.0.0_settle.0.0_blue.0.0_settle.0.0_tab.0.0_settle.0.0")
		if kit.hunt("single", n, ops, _line.bind(n, false)):
			for key in ["moveRests", "aimRests"]:
				kit.count(key, coverage.get(key, 0))
	var floors := FLOORS.duplicate()
	for kind in KEYS.keys() + CLICKS + BUTTONS + ["gun", "right", "hold", "free", "late", "frame", "settle"]:
		floors["op " + kind] = 1
	var missing: String = kit.floors(floors)
	var floor_fail: bool = off == 0 and missing != ""
	var bad: bool = not kit.fails.is_empty() or floor_fail
	if floor_fail and kit.fails.is_empty():
		printerr("FAIL coverage: ", missing)
		printerr("  repro: godot --headless --path godot --script %s -- --case=%s --seed=1 --ops=" % [SCRIPT, "wide" if wide else "sweep"])
	elif off != 0:
		print("info  fuzz_battle_input seed_offset=%d coverage (%s)" % [off, "all default floors met" if missing == "" else "below default floors: " + missing])
	var totals := {}
	for key in FLOORS:
		totals[key] = kit.seen.get(key, 0)
	print(seeds, " x 30 battle inputs: ", "FAIL " + str(kit.fails) if bad else "PASS P1-P9",
		" (%.2f s) " % ((Time.get_ticks_msec() - start) / 1000.0), totals)
	kit.close()
	quit(int(bad))


# A random tail follows shorter gestures. Give cancellations, worker races, playback
# and hand-overs room to happen before random presses can leave a menu up. Five repeats in 30.
func _generate(n: int) -> Array:
	var kinds := []
	for k in KEYS.keys() + CLICKS + BUTTONS + ["right", "gun", "frame", "settle", "late"]:
		kinds.append([k, 1])
	var ops := KIT.line(469400 + n, kinds, 30)
	var cancel := ["right", "esc", "cancel", "close"]
	var commit := ["enter", "space", "confirm"]
	var order := ["q", "e", "blue", "foe", "foe", "blue"]
	var follow := ["e", "q", "gun", "cancel", "right", "enter", "confirm", "undo", "cancel", "right"]
	var finish := ["end", "g", "space", "end"]
	var start := [
		"foe", KIT.pick(cancel, ops[1][1]), KIT.pick(["ability", "x", "ram", "h"], ops[2][1]),
		KIT.pick(["right", "cancel"], ops[3][1]), KIT.pick(["frame", "settle"], ops[4][1]),
		"hold", KIT.pick(order, ops[6][1]), KIT.pick(follow, ops[7][1]),
		"", "free", "settle",
		KIT.pick(["blue", "foe", "foe", "q", "b", "blue"], ops[11][1]), KIT.pick(commit, ops[12][1]),
		KIT.pick(["tab", "pick"], ops[13][1]), "", "settle",
		"late", finish[(n - 1) % 4], "", "settle"]
	for i in start.size():
		ops[i][0] = start[i]
	# Menus and Command prompts exercise the same replay gates, including the keys they consume.
	match n % 5:
		0, 1:
			ops[20][0] = KIT.pick(["retreat", "menu"], ops[20][1])
			ops[22][0] = "stay"
		2:
			ops[20][0] = KIT.pick(["command", "c"], ops[20][1])
			ops[22][0] = "settle"
			ops[23][0] = "gun"
	for i in [8, 14, 18, 21, 26]:
		if ops[i - 1][0] in ["late", "settle", "frame"]:
			ops[i - 1][0] = KIT.pick(order, ops[i - 1][2])
		ops[i] = ops[i - 1].duplicate()
	if n % 13 == 0:
		ops[29][0] = KIT.pick(["leave", "title", "quit"], n / 13 - 1)
		ops[28][0] = "retreat" if ops[29][0] == "leave" else "menu"
	return ops


# Only the presence of the modal panels matters to dispatch and replay.
class Deck extends CanvasLayer:
	var menu
	var menu_tag := ""
	var ask_panel

	func show_menu(_title, _items, _row, _body := "", tag := "") -> void:
		menu = RefCounted.new()
		menu_tag = tag

	func hide_menu() -> void: menu = null
	func show_ask(_a: Dictionary) -> void: ask_panel = RefCounted.new()
	func hide_ask() -> void: ask_panel = null
	func toast(_message: String) -> void: pass
	func set_cinematic_mode(_on: bool) -> void: pass
	func over_ui(_p: Vector2) -> bool: return false


class Bare extends Battle:
	signal tick
	var fault := ""
	var counts := {}
	var orders := []
	var cause := {}
	var waiting := []
	var actor := ""
	var actor_round := 0
	var chosen := ""
	var last_pick := ""
	var end_kind := ""
	var late_gen := 0
	var menu_seen := false
	var compare := false
	var rests := []

	func count(key: String, amount := 1) -> void:
		counts[key] = int(counts.get(key, 0)) + amount

	func fail(why: String) -> void:
		if fault == "":
			fault = why
		elif fault.begins_with("P4:") and why.begins_with("P6:"):
			fault += " / " + why

	func _ready() -> void:
		set_process(false)

	func _refresh_ui() -> void:
		_refresh_state()

	func _overlay() -> void: pass
	func _clear_overlay() -> void: pass
	func _clear_fire_feedback() -> void: pass
	func _frame_planning() -> void: pass
	func _on_hover(_p: Vector2) -> void: pass
	func _ray_hex(_p: Vector2, _plate_hover := false) -> Vector2i: return hover
	func _play_log_out(_res: String) -> void: pass
	func _end_flow() -> void: ended = true
	func _quit(_code := 0) -> void: quitting = true

	func _sync(view: Dictionary) -> void:
		V = view
		_index_view()
		check_classic()

	func _play_batch(batch: Dictionary) -> void:
		if not batch.events.is_empty():
			await tick

	func _think() -> Variant:
		return {"events": api.step(), "view": api.view()}

	func _auto_end(id: String) -> void:
		# Replace just the toast delay. The real verdict and completion still run.
		if ending:
			return
		ending = true
		_refresh_ui()
		var round_n := int(V.round)
		await tick
		_auto_end_finish(id, round_n)

	# The worker owns no thread here. Publish at an explicit free, or at the same blocking
	# join the game would make. Clicks take the non-blocking path and really queue.
	func _worker_owns_rules() -> bool:
		return _threat_busy

	func _api_join() -> bool:
		if _threat_busy and _ptr_depth == 0:
			release_worker()
		return super._api_join()

	func release_worker() -> void:
		if _threat_busy:
			_threat_done()

	func frame() -> void:
		tick.emit()
		_replay_threat_inputs(_gen)

	# Follow the original press, even through replay. Match by identity: two identical
	# orders can have different lifetimes. Never write test data into the waiting line.
	func remember() -> void:
		for input in _threat_inputs:
			if _is_auto_end(input):
				continue
			var order: Dictionary = input.get_bound_arguments().back()
			if not order.is_empty() and origin(order).is_empty():
				waiting.append([order, cause, str(order.get("does", "")) in SENT_ORDERS])

	func origin(order: Dictionary) -> Dictionary:
		for entry in waiting:
			if is_same(entry[0], order):
				return entry[1]
		return {}

	func _replay_threat_order(action: Callable, order: Dictionary) -> void:
		var prev := cause
		cause = origin(order)
		super._replay_threat_order(action, order)
		cause = prev

	func _click_replay(order: Dictionary) -> void:
		var prev := cause
		cause = origin(order)
		super._click_replay(order)
		cause = prev

	func _on_click() -> void:
		# P2: a click may commit an armed ability/ram or a second click on a plan or aim.
		var u := _unit_at(hover.x, hover.y)
		cause.commit = cause.has("key") and (mode in ["blink", "nova", "ram"] \
			or (plan != null and plan_k == board.key(hover.x, hover.y)) \
			or (not u.is_empty() and u.id == _pinned_uid and _fire_ready(u.id)))
		super._on_click()

	func _on_action(name: String, arg) -> void:
		# Check at dispatch, including replay. A first press only arms Command.
		var first := name == "command" and Time.get_ticks_msec() / 1000.0 - cmd_armed_t > 3.0
		var calls := orders.size()
		super._on_action(name, arg)
		if first and orders.size() != calls:
			fail("P2: Command on its first press")

	func select(id: String, how := "pick") -> void:
		# A spent card and a look during an activation do not choose a new ship.
		if api.phase == "player" and api.R.B.get("activeUnit") == null and id in unspent():
			chosen = id
		super.select(id, how)

	func _end_ship(how: String) -> void:
		end_kind = how
		# End clears the card before _cmd. A pick during playback may have become ready since.
		if sel in unspent():
			chosen = sel
		var calls := orders.size()
		super._end_ship(how)
		# Check after the caller returns too: clearing the card after _cmd loses this pick.
		if orders.size() != calls and last_pick != "" and sel != last_pick:
			fail("P9: End lost the hand-over to " + last_pick)
		end_kind = ""

	func unspent() -> Array:
		var ids := []
		for ship in api.R.alive("player"):
			if not api.R.jt(ship.get("activated")) and not api.R.jt(ship.get("isSq")):
				ids.append(ship.id)
		return ids

	func check_classic() -> void:
		if _classic() and (api.R.B.get("activeUnit") != null or _active_id() != ""):
			fail("P8: a ship is acting in Classic")

	func _cmd(f: Callable) -> bool:
		var auto := end_kind == "nothing_left"
		var key := "auto" if auto else str(cause.get("key", "no press"))
		orders.append(key)
		if _replaying_inputs and not auto:
			count("queuedCommands")
		if auto:
			count("auto")
			var ship = api.unit(_active_id())
			if ship == null or api.R.canStillAct(ship):
				fail("P2: automatic End on a ship with orders left")
		elif cause.get("cancelled", false):
			fail("P3: %s reached the rules after cancellation" % key)
		elif not cause.get("commit", false):
			fail("P2: command from " + key)
		if not auto and end_kind != "" and cause.get("early", false):
			fail("P1: %s ended a ship inside the hand-over guard" % key)
		var before := unspent()
		var player_turn: bool = api.phase == "player"
		var round_n := int(api.R.B.round)
		# Snapshot the rules' actor before recoil or an exit removes it. A rejected
		# press during playback must not replace the owner of the pending hand-over.
		if player_turn and not busy:
			var active = api.R.B.get("activeUnit")
			if sel in before:
				chosen = sel
			actor = str(active.id) if active != null else chosen
			actor_round = round_n
		last_pick = ""
		var ok := super._cmd(f)
		check_classic()
		if _classic():
			if (player_turn and api.phase == "enemy") or int(api.R.B.round) != round_n:
				count("classic")
				if key not in END or cause.get("open", true):
					fail("P8: %s ended a Classic turn" % key)
		else:
			var left := unspent()
			var spent := before.size() if int(api.R.B.round) != round_n else before.filter(func(id): return not id in left).size()
			if not auto:
				cause.spent = int(cause.get("spent", 0)) + spent
				if cause.spent > 1:
					fail("P1: %s ended %d ships" % [key, cause.spent])
			if last_pick != "":
				count("instant")
				if sel != last_pick:
					fail("P9: %s lost the hand-over to %s" % [key, last_pick])
		return ok

	func _hand_over() -> void:
		# P9: walk fleet order independently of the UI cursor and its ready list.
		var fleet := []
		for ship in api.R.B.units:
			if ship.side == "player" and not api.R.jt(ship.get("isSq")):
				fleet.append(ship.id)
		var ready := unspent()
		# Walk past a finished actor, including one that died or left the board.
		# Command can leave it ready and allow a fresh pick while the answer plays.
		var start := fleet.find(actor) + 1
		if actor in ready and int(api.R.B.round) == actor_round:
			start = fleet.find(chosen if chosen in ready else actor)
		super._hand_over()
		if ready.is_empty():
			return
		for i in fleet.size():
			var id: String = fleet[(start + i) % fleet.size()]
			if id in ready:
				if sel != id or plog.open_for() != id:
					fail("P9: after %s expected %s, got '%s'" % [actor, id, sel])
				last_pick = id
				return

	func fingerprint() -> Array:
		# The rules' public view includes movement, activation, weapons and prompts. Include
		# the dice and Command too. The API version is a cache key and grows across deals.
		var view: Dictionary = api.view()
		return [view.phase, view.round, view.side, view.over, view.ask, view.units,
			api.R.rng.rng_s, api.R.B.get("cmdUsed")]

	func picture() -> Array:
		return [fingerprint(), sel, plan, plan_k, target, atk, aims, mode].duplicate(true)

	func settle() -> void:
		release_worker()
		for i in 32:
			frame()
			if not busy and not thinking and (not ending or _battle_modal_open()) \
					and (_threat_inputs.is_empty() or _battle_modal_open() or _cinematic_mode):
				break
		if ended or quitting:
			return
		if compare:
			rests.append(picture())
		if busy or thinking or _replaying_inputs or not batches.is_empty():
			fail("P4: playback did not finish")
		if not _battle_modal_open() and not _cinematic_mode and (ending or not _threat_inputs.is_empty() or not _pressed.is_empty()):
			fail("P4: ending=%s, %d orders and %d presses at rest" % [ending, _threat_inputs.size(), _pressed.size()])
		if plan != null:
			var hex: String = board.key(plan.q, plan.r)
			if hex != _own_hex():
				count("moveRests")
			if hex != plan_k or (not reach_map.has(hex) and not (plan.has("rot") and hex == _own_hex())):
				fail("P5: unreachable plan " + plan_k)
		if not aims.is_empty():
			count("aimRests")
		var used := []
		for aim_entry in aims:
			var victim = api.unit(aim_entry.tid)
			if victim == null or api.R.jt(victim.get("dead")):
				fail("P5: aimed at a missing ship")
			for gun in aim_entry.guns:
				if gun in used or not _vweapon_ready(sel, gun):
					fail("P5: gun %d aimed twice or not ready" % gun)
				used.append(gun)

	func way_out() -> void:
		# P6: use only controls a player has. A prompt may appear as the queue drains.
		for i in 4:
			if ended or quitting:
				return
			if hud.menu != null:
				press("stay", 0)
			elif hud.ask_panel != null:
				press("gun", 0)
			elif _cinematic_mode or _can_cancel():
				press("esc", 0)
			else:
				break
			settle()
		if ended or quitting:
			return
		var before := fingerprint()
		late()
		press("end", 0)
		settle()
		if not ended and fingerprint() == before:
			fail("P6: no way out via End")

	func point(kind: String, a: int) -> void:
		var at := Vector2i(99999, 99999)
		if kind == "blue":
			var blue := reach_map.values().filter(func(st): return _unit_at(st.q, st.r).is_empty())
			if not blue.is_empty():
				var hex: Dictionary = KIT.pick(blue, a)
				at = Vector2i(hex.q, hex.r)
		elif kind == "empty":
			for i in V.hexes.size():
				var h = V.hexes[(a + i) % V.hexes.size()]
				if not reach_map.has(board.key(h.q, h.r)) and _unit_at(h.q, h.r).is_empty():
					at = Vector2i(h.q, h.r)
					break
		elif kind in ["foe", "own"]:
			var side := "player" if kind == "own" else "enemy"
			var ships: Array = V.units.filter(func(u): return u.side == side and not u.dead)
			if not ships.is_empty():
				# Prefer a ship in front, to give both a ram and a volley real targets.
				var ahead := ships.filter(func(u): return u.r == _sel_unit().get("r"))
				var unit: Dictionary = KIT.pick(ahead if kind == "foe" and not ahead.is_empty() else ships, a)
				at = Vector2i(unit.q, unit.r)
		hover = at
		_on_click()

	func dispatch(key: String, a: int) -> void:
		if key in KEYS:
			_on_key(KEYS[key])
		elif key == "gun":
			_on_key(KEY_1 + a % 3)
		elif key == "right":
			for down in [true, false]:
				var mouse := InputEventMouseButton.new()
				mouse.button_index = MOUSE_BUTTON_RIGHT
				mouse.pressed = down
				_input(mouse)
		elif key == "stay":
			if hud.menu != null:
				_on_hud_action("menu_close", null)
		elif key in ["title", "quit", "leave"]:
			if hud.menu != null:
				_on_hud_action({"title": "to_title", "quit": "quit", "leave": "retreat_confirm"}[key], null)
		elif _battle_modal_open() or _cinematic_mode:
			return   # the deck and board are covered, keys above still go through their real gates
		elif key in CLICKS:
			point(key, a)
		elif key == "pick":
			var ships: Array = V.units.filter(func(u): return u.side == "player" and not u.dead and u.id != sel)
			if not ships.is_empty():
				_on_hud_action("pick", KIT.pick(ships, a).id)
		elif key == "close":
			if _pinned_uid != "":
				_on_hud_action("close_target", _pinned_uid)
		elif key == "tipok":
			_on_hud_action("tip_ok", null)
		else:
			_on_hud_action(key, null)

	func late() -> void:
		handed_t = -1.0
		late_gen = _handover_gen

	func press(key: String, a: int) -> void:
		# No sleep: until a late op, every press is just inside the real half-second guard.
		if handed_t >= 0.0:
			handed_t = Time.get_ticks_msec() / 1000.0 - 0.40
		var answer: bool = key == "gun" and hud.ask_panel != null
		var cancelling := key in LET_GO and not _battle_modal_open() and not _cinematic_mode \
			and (key != "close" or _pinned_uid != "")
		var before := fingerprint() if key in LET_GO else []
		var aimed := aims.size()
		var armed_mode := mode != ""
		var order := key in END or key in ["enter", "confirm", "x", "ram", "b", "brace", "h", "ability",
			"c", "command", "back", "undo"]
		cause = {"key": key, "early": _handover_gen != late_gen or handed_t >= 0.0,
			"open": _sync_input_state() != InputState.IDLE,
			"commit": answer or (order and not _battle_modal_open() and not _cinematic_mode)}
		if _threat_busy:
			count("held")
		if busy and key in ["tab", "pick"] and not _battle_modal_open() and not _cinematic_mode:
			count("playbackPick")
		var calls := orders.size()
		dispatch(key, a)
		remember()
		if answer and orders.size() > calls:
			count("answers")
		if key in LET_GO and (orders.size() != calls or fingerprint() != before):
			fail("P3: %s spent an order" % key)
		if cancelling:
			for entry in waiting:
				if not entry[2]:
					entry[1].cancelled = true
			count("aims", maxi(0, aimed - aims.size()))
			if armed_mode and mode == "":
				count("disarmed")
		if hud.menu != null and not menu_seen:
			menu_seen = true
			count("menuLines")
		cause = {}
		check_classic()

	func play(ops: Array, held: bool) -> void:
		var previous := ""
		for op in ops:
			var key: String = op[0]
			count("op " + key)
			match key:
				"frame": frame()
				"late": late()
				"settle": settle()
				"hold":
					if held and _can_act():
						_threat_busy = true
						_threat_pending_version = api.version
				"free":
					release_worker()
					_replay_threat_inputs(_gen)
				_:
					if key in END and previous == key:
						count("doubleButton" if key == "end" else "doubleKey")
						if handed_t >= 0.0 and _can_act() and not _battle_modal_open() and not _cinematic_mode:
							count("guardButton" if key == "end" else "guardKey")
					press(key, op[1])
			previous = key
			if fault != "" or ended or quitting:
				break
		if fault == "" and not ended and not quitting:
			settle()


func _deal(n: int, recoil := false) -> Bare:
	var fleet := []
	var foes := ["h_picket", "h_picket"]
	for i in 3 + (n + (n >> 2)) % 3:
		fleet.append(["warden", "penitent", "i_blade"][(i + n) % 3])
	kit.deal({"seed": 469400 + n, "admiral": "vex", "fleet": fleet, "fac": "meridian", "enemies": foes,
		"alt": n % 4 != 0, "lineage": {"id": "vex", "picks": ["vex:A:2:1"], "capstone": null}})
	# Short burns keep the real reach and firing previews cheap even for a fast hull.
	for ship in kit.P:
		ship.speed = 3
		ship.mp = 2 + n % 2
	if recoil:
		kit.P[0].hp = 1
	for i in kit.E.size():
		var foe: Dictionary = kit.E[i]
		foe.weapons = []
		foe.speed = 0
		foe.mp = 0
		foe.activated = n % 2 == 1
		kit.settle(foe, kit.P[i].q + 3, kit.P[i].r, 3)
	var b := Bare.new()
	b.api = kit.api
	b.api.take_events()
	b.api.set_undo(true)
	b._sync_handoff()
	b.PACE = b._api_tables().PACE
	b.opening = true
	b.can_retreat = true
	b.danger_on = false
	b.threat_on = false
	b.hud = Deck.new()
	b.sfx = Sfx.new()
	b.board = Battle.Board.new()
	b.cam = Battle.CamRig.new()
	for part in [b.hud, b.board, b.cam]:
		b.add_child(part)
	root.add_child(b)
	b._sync(b.api.view())
	b._hand_over()
	b.late()
	return b


func _line(ops: Array, n: int, paired: bool, recoil := false) -> String:
	var first := []
	for held in [true, false] if paired else [true]:
		var b := _deal(n, recoil)
		b.compare = paired
		b.play(ops, held)
		if recoil and b.counts.get("playbackPick", 0) and kit.P[0].get("rammed") and kit.P[0].get("dead"):
			b.count("recoil")
		if b.fault == "" and paired:
			b.rests.append(b.picture())
			if held:
				first = b.rests
				if b.counts.get("held", 0) > 0:
					b.count("pairs")
			elif first != b.rests:
				b.fail("P7: waiting changed rules, selection, plan or aims")
		b.compare = false
		if b.fault == "" or b.fault.begins_with("P4:"):
			b.way_out()
		if b.api.halted != "" or b.api.R.not_ported != "":
			b.fail("N0: rules halted " + b.api.halted + b.api.R.not_ported)
		if held:
			coverage = b.counts
		var said := b.fault
		b.sfx.free()
		b.free()
		if said != "":
			return said
	return ""
