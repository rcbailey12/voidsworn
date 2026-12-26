extends SceneTree
# Issue 4590 (Burn 6, Tier 1): the battle half. Prints one PASS or FAIL line for each item.
#   U1     a double click on End ship ends one ship, as a double tap on its key does
#   U2     Tab or a pick in the fleet list during a ship's first move never makes the next hand-over skip a ship
#   I2     the right button never skips a deployment skill. Esc, 1 and the Skip button do
#   DRAG   what counts as a click, and how far the board moves under a drag, feel the same from 720p to 4K
#   SAVE   a decided battle is on disk before its last shots play, so leaving by any door settles it at Continue
#   QUEUE  so is a defeat with more enemies still queued to act, and any result left behind before the next frame
# Run: godot --headless --path godot --script res://scenes/battle/test/burn6_battle_input_save_check.gd
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CamRig := preload("res://render/camera_rig.gd")
const DIR := "user://burn6_battle_input_save_check"
const SIZES: Array[Vector2i] = [Vector2i(1280, 720), Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(3840, 2160)]
# How far the pointer slips under a held button, as a part of the window height, and whether that is a drag. The answer is the
# same at every size: at 1080p it turns at 6 px, so at 4, 8 and 12 px at 720p, 1440p and 4K.
const SLIPS := {5.0 / 1080.0: false, 5.9 / 1080.0: false, 6.1 / 1080.0: true, 1.0 / 120.0: true}


class ErrorSink extends Logger:
	var errors: Array[String] = []

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		# A checkout without the built hulls draws stand-ins and says so.
		if error_type != ERROR_TYPE_WARNING and not (code + rationale).contains("placeholder hull"):
			errors.append("%s:%d %s: %s (%s)" % [file, line, function, rationale, code])


var failures := 0
var faults: Array[String] = []
var tables := API.TableCache.new()
var sink := ErrorSink.new()
var item_ms := Time.get_ticks_msec()
var api = null   # the campaign's battle


func _init() -> void:
	GUARD.arm(self, "burn6_battle_input_save_check")
	OS.add_logger(sink)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if not ok:
		faults.append(what)


func _item(id: String, what: String) -> void:
	if faults.is_empty():
		print("PASS %s: %s [%.1f s]" % [id, what, (Time.get_ticks_msec() - item_ms) / 1000.0])
	else:
		failures += 1
		print("FAIL %s: %s (%d faults; first: %s)" % [id, what, faults.size(), "; ".join(faults.slice(0, 3))])
	faults.clear()
	item_ms = Time.get_ticks_msec()


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	await _end_ship_clicks()
	await _tab_in_first_move()
	await _deployment_skill()
	await _click_or_drag()
	await _outcome_saves()
	await _outcome_in_the_gap()
	_check(sink.errors.is_empty(), "%s" % [sink.errors.slice(0, 3)])
	_item("LOG", "no engine or script errors")
	print("burn6 battle input and save check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures else 0)


# ---------------------------------------------------------------- the battle scene, without its world and effects

func _rules(scenario, interactive := false) -> API:
	var rules := API.new()
	_check(rules.load_rules(API.TABLES_PATH, tables) == "", "rules load")
	rules.interactive_deployment = interactive
	rules.new_battle_scenario(scenario)
	return rules


func _battle(rules: API) -> Battle:
	var b := Battle.new()
	b.external = true
	b.cine = "off"
	b.follow = false
	b.tips_off = true
	b.args.merge({"noworld": true, "nofx": true})
	root.add_child(b)
	b.danger_on = false
	b.threat_on = false
	b.begin_with(rules)
	return b


# Six frigates against one picket that has already acted, so each ship hands over to the next at once.
func _alone(ships := 6) -> Battle:
	var rules := _rules({"seed": 4590, "sector": 1, "admiral": "vex", "fleet": range(ships).map(func(_i): return "warden"), "fac": "meridian",
		"enemies": ["h_picket"], "obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "rounds": 12})
	rules.R.B["terrain"].clear()
	for foe in rules.R.alive("enemy"):
		foe["activated"] = true
	var b := _battle(rules)
	_check(await _settle(b) and b._can_act(), "fixture: the battle reaches your turn")
	return b


func _settle(b: Battle, ms := 60000) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms:
		if not (b.warming or b.opening or b.busy or b.thinking or b._threat_busy) and b.batches.is_empty() and b._threat_inputs.is_empty():
			return true
		await process_frame
	return false


func _fleet(b: Battle) -> Array:
	return b.V["units"].filter(func(u): return u["side"] == "player").map(func(u): return str(u["id"]))


func _done(b: Battle) -> Array:
	return b.api.R.alive("player").filter(func(u): return b.api.R.jt(u.get("activated"))).map(func(u): return str(u["id"]))


func _mouse(button: MouseButton, pressed: bool, at: Vector2) -> void:
	var e := InputEventMouseButton.new()
	e.button_index = button
	e.pressed = pressed
	e.position = at
	e.global_position = at
	root.push_input(e)


func _move(from: Vector2, to: Vector2, held: int) -> InputEventMouseMotion:
	var e := InputEventMouseMotion.new()
	e.position = to
	e.global_position = to
	e.relative = to - from
	e.button_mask = held
	return e


func _key(key: Key) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = key
		e.pressed = pressed
		root.push_input(e)


# A real click on a deck or picker button. False when it is not on the screen.
func _click(b: Battle, action: String, arg := "") -> bool:
	var ledger = b.hud.ledger
	ledger.ensure_layout()
	for hit in ledger.hits:
		if hit["act"] != action or str(hit["arg"] if hit["arg"] != null else "") != arg:
			continue
		var at: Vector2 = ledger.get_global_transform_with_canvas() * Rect2(hit["r"]).get_center()
		_mouse(MOUSE_BUTTON_LEFT, true, at)
		_mouse(MOUSE_BUTTON_LEFT, false, at)
		return true
	return false


# Bound to a static function, the queued task itself holds the gate (issues 4335, 4351).
static func _wait_at(gate: Semaphore) -> void:
	gate.wait()


# ---------------------------------------------------------------- U1

func _end_ship_clicks() -> void:
	var b := await _alone()
	var ships := _fleet(b)
	b.handed_t = -1.0
	_check(_click(b, "end"), "the deck has an End ship button")
	var again := _click(b, "end")
	_check(await _settle(b) and _done(b) == ships.slice(0, 1) and b.sel == ships[1], "two clicks in one frame end one ship (%s, up '%s')" % [_done(b), b.sel])
	_check(again, "fixture: the second click lands on the button")
	b.handed_t = Time.get_ticks_msec() / 1000.0 - 0.3
	_click(b, "end")
	_check(await _settle(b) and _done(b).size() == 1, "a click 0.3 s after the hand-over ends nothing (%s)" % [_done(b)])
	b.handed_t = Time.get_ticks_msec() / 1000.0 - 0.6
	_click(b, "end")
	_check(await _settle(b) and _done(b) == ships.slice(0, 2), "a click 0.6 s after it ends the ship (%s)" % [_done(b)])
	# The threat map holds the rules: both clicks wait, and still end one ship.
	b.handed_t = -1.0
	var gate := Semaphore.new()
	b._threat_tid = WorkerThreadPool.add_task(_wait_at.bind(gate))
	b._threat_busy = true
	b._threat_gen = b._gen
	b._threat_pending_version = int(b.api.version)
	_click(b, "end")
	_click(b, "end")
	_check(_done(b).size() == 2, "fixture: the clicks wait for the threat map")
	gate.post()
	_check(await _settle(b) and _done(b) == ships.slice(0, 3), "two clicks behind the threat map end one ship (%s)" % [_done(b)])
	# The key has the same guard, and scripted play keeps its own way in.
	b.handed_t = Time.get_ticks_msec() / 1000.0
	b._on_key(KEY_G)
	_check(await _settle(b) and _done(b).size() == 3, "G right after a hand-over ends nothing (%s)" % [_done(b)])
	b._on_action("end", null)
	_check(await _settle(b) and _done(b).size() == 4, "a scripted order is not a click, so it never waits (%s)" % [_done(b)])
	_item("U1", "a double click on End ship ends one ship")
	b.free()


# ---------------------------------------------------------------- U2

func _tab_in_first_move() -> void:
	for how: String in ["nothing", "Tab", "Tab twice", "a pick", "the last pick"]:
		var b := await _alone(4)
		b.user_speed = 0.1
		var ships := _fleet(b)
		var seen := []
		for turn in ships.size():
			var up := b.sel
			seen.append(up)
			if turn == 0:
				var step: Array = b.api.reach(up).filter(func(st): return st.path.size() == 1 and not bool(st.path[0].get("rot", false)))
				_check(b._cmd(func(): return b.api.move(up, step[0])) and b.busy, "fixture: the first move plays")
				match how:
					"Tab", "Tab twice":
						b._on_key(KEY_TAB)
						if how == "Tab twice":
							b._on_key(KEY_TAB)
					"a pick": b._on_action("pick", ships[1])
					"the last pick": b._on_action("pick", ships[3])
				_check((b.sel == up) == (how == "nothing"), "fixture: %s turns to another ship while the move plays (%s)" % [how, b.sel])
				_check(await _settle(b) and b.sel == up, "%s: the ship under way is up again (%s)" % [how, b.sel])
			b.handed_t = -1.0
			b._on_action("end", null)
			_check(await _settle(b), how + ": the battle settles")
		_check(seen == ships, "%s: every ship is handed over in fleet order (%s of %s)" % [how, seen, ships])
		b.free()
	_item("U2", "Tab or a pick during the first move never skips a ship")


# ---------------------------------------------------------------- I2

func _deployment_skill() -> void:
	var centre := Vector2(root.size) * 0.5
	for leave: String in ["Esc", "1", "Skip"]:
		var rules := _rules("t_ecl_iterationswap", true)
		var b := _battle(rules)
		await process_frame
		var first := str(rules.view()["skill_target"]["targets"][2]["id"])
		_check(_click(b, "pick", first), "fixture: the first ship is picked")
		# a click, a double click, a drag, over the board and over the picker
		for at in [centre, b.hud.ledger.get_global_transform_with_canvas() * Rect2(b.hud.ledger.hits[0]["r"]).get_center()]:
			for i in 2:
				_mouse(MOUSE_BUTTON_RIGHT, true, at)
				_mouse(MOUSE_BUTTON_RIGHT, false, at)
			_mouse(MOUSE_BUTTON_RIGHT, true, at)
			root.push_input(_move(at, at + Vector2(300, 80), MOUSE_BUTTON_MASK_RIGHT))
			_mouse(MOUSE_BUTTON_RIGHT, false, at + Vector2(300, 80))
		_check(rules.phase == "deployment" and str(rules.view()["skill_target"]["picked"].get("id", "")) == first and b.hud.ask_panel != null,
			"the right button leaves the skill open with its first ship picked (%s)" % rules.phase)
		if rules.phase == "deployment":
			match leave:
				"Esc": _key(KEY_ESCAPE)
				"1": _key(KEY_1)
				"Skip": _check(_click(b, "ask", "skip_skill_target"), "the Skip button is there")
			_check(rules.phase == "player", "%s skips it (%s)" % [leave, rules.phase])
		await _settle(b)
		b.free()
	_item("I2", "the right button never skips a deployment skill")


# ---------------------------------------------------------------- DRAG

func _rig(size: Vector2i) -> CamRig:
	var port := SubViewport.new()
	port.size = size
	root.add_child(port)
	var rig := CamRig.new()
	port.add_child(rig)
	return rig


func _press(rig: CamRig, pressed: bool, at: Vector2) -> bool:
	var e := InputEventMouseButton.new()
	e.button_index = MOUSE_BUTTON_LEFT
	e.pressed = pressed
	e.position = at
	return rig.handle_input(e)


# Press, follow these offsets from the press, release. True when the camera took it as a drag.
func _gesture(rig: CamRig, offsets: Array) -> bool:
	var from := Vector2(rig.get_viewport().get_visible_rect().size) * 0.5
	var at := from
	_press(rig, true, at)
	for offset: Vector2 in offsets:
		rig.handle_input(_move(at, from + offset, MOUSE_BUTTON_MASK_LEFT))
		at = from + offset
	return _press(rig, false, at)


func _click_or_drag() -> void:
	var moved := {}
	for size: Vector2i in SIZES:
		var rig := _rig(size)
		await process_frame
		var start: Vector3 = rig.t
		for part: float in SLIPS:
			rig.t = start
			_check(_gesture(rig, [Vector2(size.y * part, 0)]) == SLIPS[part] and (rig.t != start) == SLIPS[part],
				"%d: %.1f px is a %s" % [size.y, size.y * part, "drag" if SLIPS[part] else "click"])
		rig.t = start
		var shake := []
		for i in 60:
			shake.append(Vector2(size.y / 450.0 * (1 if i % 2 else -1), 0))
		_check(not _gesture(rig, shake) and rig.t == start, "%d: a shaking hand never adds up to a drag" % size.y)
		_check(_gesture(rig, [Vector2(size.y / 60.0, 0), Vector2.ZERO]), "%d: a drag that comes back is still a drag" % size.y)
		# A tenth of the screen height each way, from the same view.
		for way: Vector2 in [Vector2.RIGHT, Vector2.DOWN]:
			rig.t = start
			_gesture(rig, [way * size.y * 0.05, way * size.y * 0.1])
			moved["%d %s" % [size.y, way]] = (rig.t - start).length()
		# Playing at 1080p is untouched: one pixel there is one unit of pan.
		if size.y == 1080:
			rig.t = start
			_gesture(rig, [Vector2(40, 0)])
			var dragged: Vector3 = rig.t
			rig.t = start
			rig.pan_by(-40.0, 0.0)
			_check(dragged.is_equal_approx(rig.t) and not dragged.is_equal_approx(start), "1080: a drag moves the board as it always did (%s, %s)" % [dragged, rig.t])
		rig.get_parent().free()
	for way: Vector2 in [Vector2.RIGHT, Vector2.DOWN]:
		var got: Array = SIZES.map(func(s): return moved["%d %s" % [s.y, way]])
		_check(got.max() - got.min() < 0.01 and got.min() > 1.0, "a tenth of the screen moves the board as far at every size (%s)" % [got])
	# Both buttons in the battle, by the same measure. A slip of the right one still cancels the plan and a drag keeps it. A slip
	# of the left one never moves the board and a drag does.
	var b := await _alone(2)
	for size: Vector2i in SIZES:
		root.size = size
		await process_frame
		_check(await _settle(b), "fixture: the battle settles at the new size")
		for part: float in SLIPS:
			var at := Vector2(size) * 0.4
			var to := at + Vector2(size.y * part, 0)
			b._clear_board_hover()   # with the pointer on a hex, a turn is for that hex
			b._rotate(1)
			_check(b.plan != null, "fixture: a turn is planned")
			_mouse(MOUSE_BUTTON_RIGHT, true, at)
			root.push_input(_move(at, to, MOUSE_BUTTON_MASK_RIGHT))
			_mouse(MOUSE_BUTTON_RIGHT, false, to)
			_check((b.plan != null) == SLIPS[part], "%d: a right press that slips %.1f px %s the plan" % [size.y, to.x - at.x, "keeps" if SLIPS[part] else "cancels"])
			b._cancel("esc")
			await _settle(b)
			var start: Vector3 = b.cam.t
			_mouse(MOUSE_BUTTON_LEFT, true, at)
			root.push_input(_move(at, to, MOUSE_BUTTON_MASK_LEFT))
			_check((b.cam.t != start) == SLIPS[part], "%d: a left press that slips %.1f px %s the board" % [size.y, to.x - at.x, "moves" if SLIPS[part] else "leaves"])
			_mouse(MOUSE_BUTTON_LEFT, false, to)
			b._cancel("esc")
			await _settle(b)
			b.cam.t = start
	root.size = Vector2i(1920, 1080)
	b.free()
	_item("DRAG", "clicks and drags feel the same at 720p, 1080p, 1440p and 4K")


# ---------------------------------------------------------------- SAVE

func _empty(p: String) -> void:
	var g := ProjectSettings.globalize_path(p)
	if not DirAccess.dir_exists_absolute(g):
		return
	for f in DirAccess.get_files_at(g):
		DirAccess.remove_absolute(g.path_join(f))
	for d in DirAccess.get_directories_at(g):
		_empty(p.path_join(d))
		DirAccess.remove_absolute(g.path_join(d))


func _setup(run: Dictionary, cfg: Dictionary) -> Dictionary:
	api = API.new()
	api.load_rules(API.TABLES_PATH, tables)
	api.round_saves = true
	api.new_battle(run, cfg)
	return api.R.B


func _restore(sb: Dictionary) -> Dictionary:
	var rules := API.new()
	rules.load_rules(API.TABLES_PATH, tables)
	var why: String = rules.restore_round(Marshalls.base64_to_raw(sb["data"]), int(sb["size"]), str(sb["fp"]))
	if why != "":
		return {"error": why}
	rules.round_saves = true
	api = rules
	return {"B": rules.R.B, "run": rules.R.RUN}


func _campaign(path: String) -> Campaign:
	var c := Campaign.new()
	c.load_tables()
	c.fixed_clock = true
	c.persist_on = true
	c.save_path = path
	c.battle_mode = "external"
	c.battle_setup = _setup
	c.battle_restore = _restore
	return c


# A new launch from the file on disk, whatever the last one was doing.
func _cold(path: String) -> Campaign:
	api = null
	var c := _campaign(path)
	c.persist_load()
	c.titleScreen()
	c.act("continueRun")
	return c


# A campaign fight in the battle scene, wired as main.play_api wires it, with round 1 on disk. last_stand: one ship against three.
func _fight(path: String, last_stand := false) -> Array:
	var c := _campaign(path)
	c.rng.rnd_seed(11)
	c.META = c.defaultMeta()
	c.set_teaching_tips(false)
	c.newRun("vex", "sunward", {}, false)
	var stop: Dictionary = c.RUN["map"]["cols"][0][0]
	stop["type"] = "battle"
	if last_stand:
		c.RUN["fleet"] = [c.newShip("warden")]
		c.RUN["flagUid"] = c.RUN["fleet"][0]["uid"]
	c.mapScreen()
	c.saveRun()
	if last_stand:
		c.RUN["pos"] = stop["id"]
		c.RUN["curNode"] = stop["id"]
		c.battleScreen({"kind": "battle", "fac": "meridian", "col": 0, "node": stop["id"], "seed": 4590, "obj": "rout",
			"enemies": range(3).map(func(_i): return {"tpl": "h_picket"})})
	else:
		c.act("enterNode", stop["id"])
	var b := Battle.new()
	b.in_campaign = true
	b.external = true
	b.cine = "off"
	b.follow = false
	b.tips_off = true
	b.args.merge({"noworld": true, "nofx": true})
	b.round_save_cb = func() -> bool: return c.save_battle_round(api.take_round_snapshot())
	b.round_status_cb = c.durable_round
	root.add_child(b)
	b.danger_on = false
	b.threat_on = false
	b.begin_with(api)
	var t0 := Time.get_ticks_msec()
	while (b.round_on_disk < 1 or not b._can_act()) and Time.get_ticks_msec() - t0 < 60000:
		await process_frame
	_check(b.round_on_disk == 1, "fixture: round 1 is on disk")
	return [c, b]


# The last order of the fight, given by the player. The rules decide it at once; the picture still has to play.
func _last_order(b: Battle, result: String) -> void:
	for u in api.R.alive("enemy" if result == "win" else "player"):
		if result == "loss" and u["id"] == b.sel:
			continue
		u["hp"] = 0.0
		u["dead"] = true
	if result == "loss":
		api.unit(b.sel)["hp"] = 0.0
		api.unit(b.sel)["dead"] = true
	b.handed_t = -1.0
	b._cmd(func():
		api.R.checkEnd()
		api._finish()   # as after any order that ends the fight
		return true)


func _battles(c: Campaign) -> int:
	return int((c.RUN if c.RUN != null else {"stats": {}})["stats"].get("battles", 0))


# Leave as the player does. The window: main.gd quit_clean writes what it was handed, then the battle goes.
func _leave(c: Campaign, b: Battle, door: String, tag: String) -> void:
	if door == "Save and Quit":
		var left := {}
		b.finished.connect(func(r): left.merge(r), CONNECT_ONE_SHOT)
		if b.hud.menu == null:
			_key(KEY_ESCAPE)
		var rows: Array = b.hud._last.get("show_menu", ["", []])[1]
		_check(b.hud.menu != null and rows.any(func(row): return str(row[1]) == "save_quit"), "%s: Esc opens the menu and it offers it" % tag)
		b._on_action("save_quit", null)
		_check(left.get("result") == "save_quit", "%s: it leaves (%s)" % [tag, left.get("result")])
		c.leave_battle_saved()
	else:
		c.flush_async_saves()
		b.quitting = true
	b.queue_free()
	await process_frame


# A cold Continue has the result, and the launch after that does not pay it again.
func _continue_settles(path: String, result: String, tag: String) -> void:
	var d := _cold(path)
	_check(d.pending_battle == null and api == null, "%s: Continue replays nothing" % tag)
	if result == "win":
		_check(_battles(d) == 1 and d.RUN.get("reward") != null, "%s: Continue has the win and its rewards (%d battles)" % [tag, _battles(d)])
	else:
		_check(d.SAVED_RUN == null and d.page["kind"] not in ["map", "battle"], "%s: Continue has the defeat (page %s)" % [tag, d.page["kind"]])
	d.flush_async_saves()
	var e := _cold(path)
	_check(e.pending_battle == null and _battles(e) == (1 if result == "win" else 0), "%s: once (%d battles)" % [tag, _battles(e)])


func _outcome_saves() -> void:
	_empty(DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	for result: String in ["win", "loss"]:
		for door: String in ["the window", "Save and Quit"]:
			var tag := "%s, by %s" % [result, door]
			var path := DIR.path_join("%s_%s.json" % [result, door.substr(0, 3)])
			var got: Array = await _fight(path)
			var c: Campaign = got[0]
			var b: Battle = got[1]
			_last_order(b, result)
			_check(api.phase == "over" and api.battle_result() == result, "%s: fixture: the rules decide it (%s, %s)" % [tag, api.phase, api.battle_result()])
			var frames := 0
			var card := false
			while frames < 600 and b.round_on_disk < 2:
				frames += 1
				card = card or b.hud.endcard != null
				await process_frame
			_check(b.round_on_disk == 2 and not card and b.hud.endcard == null, "%s: the result is on disk before its card (%d frames)" % [tag, frames])
			_check(_battles(c) == 0 and c.saved_battle.get("outcome") == result, "%s: and nothing is paid yet (%s)" % [tag, c.saved_battle.get("outcome")])
			await _leave(c, b, door, tag)
			await _continue_settles(path, result, tag)
	await _failed_write()
	_empty(DIR)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DIR))
	_item("SAVE", "a decided battle is saved at once, and settled once")


# ---------------------------------------------------------------- QUEUE

# Your last ship, at 1 hull and no shields, with every enemy two hexes away and ready to act.
func _corner() -> Dictionary:
	var ours: Array = api.R.alive("player")
	for ship in ours.slice(1):
		ship["hp"] = 0.0
		ship["dead"] = true
	var last: Dictionary = ours[0]
	last["hp"] = 1.0
	last["shp"] = 0.0
	var foes: Array = api.R.alive("enemy")
	for q in range(-2, 3):
		for r in range(-2, 3):
			var at := {"q": last["q"] + q, "r": last["r"] + r}
			if not foes.is_empty() and api.R.hdist(last, at) == 2.0 and api.R.footFits(foes[0], at["q"], at["r"], 0):
				foes.pop_front().merge(at, true)
	return last


# It ends its turn, and the first of the three destroys it. The rules keep the phase "enemy" and the other two in the queue until
# the next step, which waits for the whole of that attack to play.
func _last_stand(b: Battle, tag: String) -> void:
	_check(b.sel == str(_corner()["id"]), tag + ": fixture: the last ship is up")
	b.handed_t = -1.0
	_check(_click(b, "end"), tag + ": fixture: End ship is on the deck")
	var frames := 0
	while b._think_tid < 0 and frames < 600:
		frames += 1
		await process_frame
	_check(b._think_tid >= 0, tag + ": fixture: the enemy starts to act")


# The same ship's guns destroy the last enemy. The shots still have to play when the order returns.
func _last_kill(b: Battle, tag: String) -> void:
	var up := str(_corner()["id"])
	var guns: Array = range(api.unit(up)["weapons"].size())
	var shot := false
	for foe in api.R.alive("enemy"):
		if not shot and guns.any(func(i): return api.can_fire(up, i, foe["id"])):
			shot = true
			foe["hp"] = 1.0
			foe["shp"] = 0.0
		else:
			foe["hp"] = 0.0
			foe["dead"] = true
	var foe := str(api.R.alive("enemy")[0]["id"])
	b._cmd(func():
		for i in guns:
			if api.can_fire(up, i, foe):
				api.fire(up, i, foe)
		return true)
	_check(api.battle_result() == "win" and b.busy and not b.ended, "%s: fixture: won, with the shots still to play (%s)" % [tag, api.battle_result()])


func _outcome_in_the_gap() -> void:
	_empty(DIR)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(DIR))
	for moment: String in ["while the hit plays", "before a frame reads the hit", "with the menu open already", "with round 1 not saved yet"]:
		for door: String in ["the window", "Save and Quit"]:
			var tag := "defeat %s, by %s" % [moment, door]
			var path := DIR.path_join("%s_%s.json" % [moment.md5_text().left(6), door.substr(0, 3)])
			var got: Array = await _fight(path, true)
			var c: Campaign = got[0]
			var b: Battle = got[1]
			await _last_stand(b, tag)
			match moment:
				"before a frame reads the hit":
					while not WorkerThreadPool.is_task_completed(b._think_tid):
						OS.delay_msec(1)
				"with the menu open already":
					_key(KEY_ESCAPE)
					paused = true   # as the game's pause menu does
				"with round 1 not saved yet":
					b.round_saved = 0
					b.round_on_disk = 0
					_key(KEY_ESCAPE)
			if moment != "before a frame reads the hit":
				while b._think_tid >= 0:
					await process_frame
				# Nothing else has run since the enemy's step came back.
				_check(b.round_saved == 2, "%s: the step that decides it saves it (%d)" % [tag, b.round_saved])
			_check(api.phase == "enemy" and api._queue.size() == 2 and api.battle_result() == "loss" and not b.ended,
				"%s: fixture: lost, with two enemies queued (%s, %d, %s)" % [tag, api.phase, api._queue.size(), api.battle_result()])
			await _leave(c, b, door, tag)
			paused = false
			await _continue_settles(path, "loss", tag)
	for door: String in ["the window", "Save and Quit"]:
		var tag := "win in the same frame, by " + door
		var path := DIR.path_join("now_%s.json" % door.substr(0, 3))
		var got: Array = await _fight(path, true)
		_last_kill(got[1], tag)
		_check(got[1].round_saved == 2, "%s: the order that decides it saves it (%d)" % [tag, got[1].round_saved])
		await _leave(got[0], got[1], door, tag)
		await _continue_settles(path, "win", tag)
	_empty(DIR)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(DIR))
	_item("QUEUE", "a result is kept from the moment the rules have it")


# The disk refuses the result: the menu says what Continue will load, and tries again each time it opens.
func _failed_write() -> void:
	var path := DIR.path_join("full.json")
	var got: Array = await _fight(path)
	var c: Campaign = got[0]
	var b: Battle = got[1]
	var block := ProjectSettings.globalize_path(path + ".tmp")
	DirAccess.make_dir_recursive_absolute(block)
	_last_order(b, "win")
	b._open_menu()
	_check(b._exit_kind() == "save_quit_older" and b._older_start().contains("round 1"), "a failed write offers round 1, by name (%s, %s)" % [b._exit_kind(), b._older_start()])
	b._on_action("save_quit", null)
	_check(b.result.is_empty(), "and Save and Quit does not leave")
	DirAccess.remove_absolute(block)
	b._open_menu()
	_check(b._exit_kind() == "save_quit" and c.saved_battle.get("outcome") == "win", "with room again, the menu has it saved (%s)" % b._exit_kind())
	c.flush_async_saves()
	b.queue_free()
	await process_frame
	var d := _cold(path)
	_check(_battles(d) == 1, "and Continue has the win (%d battles)" % _battles(d))
