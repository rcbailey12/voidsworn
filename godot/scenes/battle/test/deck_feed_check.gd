extends SceneTree
# Issue 4774: the three live facts the battle hands the orders deck and the fleet rail, read off the HUD's own copy.
#   POSES   400 random poses and targets from one seed: the bearing on every gun row answers each arc as the rules do from
#           the planned pose, the rail's burn and move are view()'s own, and reading them changes nothing in the battle
#   TURN    a planned turn and a planned move swing the bearing at once, and the ship then has that same bearing for real
#   BURN    a Burn and fire reads its bearing from the stop hex
#   FIRED   a ship that fired has no moves left, a Glasswright keeps its slip, and the slip runs down as it is spent
#   DIES    a target that dies while hovered or picked leaves no bearing behind
#   NONE    no target, a friend or a ship that is gone gives null and never 0, and an inspected enemy reads its own bearing
#   LOG     no engine or script errors
# The rules, the HUD, the screen refresh and the orders are the game's own. Only the board marks and the ship models are stand-ins,
# because a checkout without the built hulls prints an error for each one it cannot load.
# Run: godot --headless --path godot --script res://scenes/battle/test/deck_feed_check.gd
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const Hud := preload("res://ui/battle/hud.gd")
const Sfx := preload("res://audio/sfx.gd")
const PlayLog := preload("res://scenes/battle/play_log.gd")
const POSES := 400
const SEED := 4774
# One-hex and two-hex ships that between them carry every arc, against a wing carrier, a two-hex boss and two one-hex ships.
const FLEET := ["cathedral", "ascendant", "i_song", "h_interdictor", "c_boss", "i_boss"]
const FOES := ["h_vanguard", "b_boss", "c_raider", "d_jackal"]


# A ship on the screen with no model. The rail lists a lost ship only while it has one of these.
class Stand extends Battle.ShipView:
	func set_selected(_on: bool, _col := Color.WHITE) -> void: pass
	func set_targeted(_on: bool, _col := Color.WHITE) -> void: pass
	func is_targeted() -> bool: return true


# An order goes to the rules and comes back through the game's own queue. Only the picture of it is skipped.
class Bare extends Battle:
	var no_reach := false   # POSES hands the plan over itself, so it never needs the blue hexes worked out

	func _ready() -> void:
		set_process(false)

	func _overlay() -> void: pass
	func _clear_overlay() -> void: pass
	func _frame_planning() -> void: pass

	func _update_reach() -> void:
		if not no_reach:
			super._update_reach()

	func _play_batch(bt: Dictionary) -> void:
		if (bt["events"] as Array).is_empty():
			await super._play_batch(bt)
		else:
			await get_tree().process_frame

	func _sync(view: Dictionary) -> void:
		V = view
		_v_rev += 1
		_index_view()
		for u in V["units"]:
			if not views.has(u["id"]):
				var stand := Stand.new()
				stand.process_mode = Node.PROCESS_MODE_DISABLED   # it has no hull to move
				views[u["id"]] = stand
				add_child(stand)


class ErrorSink extends Logger:
	var errors: Array[String] = []

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type != ERROR_TYPE_WARNING:
			errors.append("%s:%d %s: %s (%s)" % [file, line, function, rationale, code])


var failures := 0
var faults: Array[String] = []
var sections := 0
var tables := API.TableCache.new()
var sink := ErrorSink.new()
var item_ms := Time.get_ticks_msec()


func _init() -> void:
	GUARD.arm(self, "deck_feed_check")
	OS.add_logger(sink)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if not ok:
		faults.append(what)


func _item(id: String, what: String) -> void:
	sections += 1
	if faults.is_empty():
		print("PASS %s: %s [%.1f s]" % [id, what, (Time.get_ticks_msec() - item_ms) / 1000.0])
	else:
		failures += 1
		print("FAIL %s: %s (%d faults; first: %s)" % [id, what, faults.size(), "; ".join(faults.slice(0, 3))])
	faults.clear()
	item_ms = Time.get_ticks_msec()


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	await _poses()
	await _turn()
	await _burn_and_fire()
	await _fired()
	await _target_dies()
	await _no_target()
	_check(sink.errors.is_empty(), "%s" % [sink.errors.slice(0, 3)])
	_item("LOG", "no engine or script errors")
	if sections != 7:
		failures += 1
		print("FAIL: %d of 7 sections ran" % sections)
	print("deck feed check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures else 0)


# ---------------------------------------------------------------- the battle, without its models

func _battle(fleet: Array, foes: Array) -> Bare:
	var b := Bare.new()
	b.api = API.new()
	_check(b.api.load_rules(API.TABLES_PATH, tables) == "", "rules load")
	b.api.new_battle_scenario({"seed": SEED, "sector": 1, "admiral": "vex", "fleet": fleet, "fac": "meridian", "enemies": foes,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "rounds": 12})
	b.api.R.B["terrain"].clear()
	b.api.take_events()   # the battle's own start is over
	b.TBL = b._api_tables()
	b.PACE = b.TBL["PACE"]
	b.danger_on = false
	b.threat_on = false
	b.tips_off = true
	b.opening = true   # skips only the camera glide
	b.hud = Hud.new()
	b.sfx = Sfx.new()
	b.board = Battle.Board.new()
	b.cam = Battle.CamRig.new()
	for part: Node in [b.hud, b.board, b.cam]:
		b.add_child(part)
	root.add_child(b)
	b.plog = PlayLog.new()
	b._sync(b.api.view())
	b._hand_over()
	_check(await _settle(b) and b._can_act() and b.sel != "", "fixture: the battle reaches your turn")
	return b


func _settle(b: Bare, ms := 20000) -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < ms:
		if not (b.busy or b.thinking or b._threat_busy) and b.batches.is_empty() and b._threat_inputs.is_empty():
			return true
		await process_frame
	return false


func _close(b: Bare) -> void:
	b.sfx.free()
	b.free()


# Everything the rules hold: the battle, every ship in full, the dice, the ship counter and the waiting events.
func _state(api: API) -> String:
	var memo := {}
	var parts := PackedStringArray([API.JSM.canon(api.R.B, "b", {}, false, memo), str(api.R.rng.rng_s), str(api.R.UID),
		str(api.R.events.size()), str(api.version), JSON.stringify(api.view())])
	for u in api.R.B["units"]:
		parts.append(API.JSM.canon(u, "u", {}, false, memo))
	return "\n".join(parts)


# Show the rules' present state on the screen, as a played event does, with this ship up and nothing planned.
func _show(b: Bare, id: String) -> void:
	b._sync(b.api.view())
	b._plan_clear()
	b.sel = id
	b.inspect = ""
	b.armed = -1
	b.reach_map.clear()
	b.hover = Vector2i(99999, 99999)


# The two things the HUD was handed. The test reads what arrived, never a helper of its own.
func _feed(b: Bare) -> Dictionary:
	b._refresh_ui()
	return {"rail": b.hud._last["set_roster"][0], "ship": b.hud._last["set_panel"][0]}


func _bearing(b: Bare) -> Variant:
	var guns: Array = _feed(b)["ship"].get("weapons", [])
	_check(not guns.is_empty(), "the panel lists guns")
	for g in guns:
		_check(g.has("bearing") and typeof(g["bearing"]) == typeof(guns[0]["bearing"]) and g["bearing"] == guns[0]["bearing"],
			"every gun row carries the one bearing (%s)" % [guns.map(func(x): return x.get("bearing", "missing"))])
	return guns[0].get("bearing", "missing") if not guns.is_empty() else "missing"


func _near(got: Variant, want: float) -> bool:
	return got is float and absf(got - want) < 1e-6


func _hover_on(b: Bare, id: String) -> void:
	b.hover = Vector2i(int(b.VU[id]["q"]), int(b.VU[id]["r"]))


# Every ship of yours in the rail, against a fresh view() of the rules.
func _check_rail(b: Bare, rail: Array, says: String, seen := {}) -> void:
	var ships: Array = b.api.view()["units"].filter(func(u): return u["side"] == "player" and not u["squadron"])
	_check(rail.map(func(r): return r["id"]) == ships.map(func(u): return u["id"]), says + ": the rail lists every ship")
	for i in mini(rail.size(), ships.size()):
		var row: Dictionary = rail[i]
		var u: Dictionary = ships[i]
		_check(row.get("burn") is int and row["burn"] == int(u["fire"]), "%s: %s burn %s, the rules say %s" % [says, u["id"], row.get("burn"), u["fire"]])
		_check(row.get("move") is int and row["move"] == int(u["moveLeft"]), "%s: %s move %s, the rules say %s" % [says, u["id"], row.get("move"), u["moveLeft"]])
		_tally(seen, "burning", int(u["fire"]) > 0)
		_tally(seen, "fired, raw mp would lie", u["fired"] and int(u["mp"]) != int(u["moveLeft"]))
		_tally(seen, "fired, can still slip", u["fired"] and int(u["moveLeft"]) > 0)


func _tally(seen: Dictionary, what: String, yes: bool) -> void:
	seen[what] = int(seen.get(what, 0)) + int(yes)


# ---------------------------------------------------------------- POSES

# A free place on the board for this ship, both hexes of a two-hex one.
func _free_pose(rng: RandomNumberGenerator, b: Bare, u: Dictionary) -> Dictionary:
	var hexes: Array = b.api._hexes
	while true:
		var h: Dictionary = hexes[rng.randi() % hexes.size()]
		var f := rng.randi() % 6
		if b.api.R.footFits(u, h.q, h.r, f):
			return {"q": int(h.q), "r": int(h.r), "f": f}
	return {}


func _poses() -> void:
	var b := await _battle(FLEET, FOES)
	b.no_reach = true
	var R = b.api.R
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var seen := {}
	var ships: Array = R.caps("player")
	var foes: Array = R.alive("enemy")
	_check(ships.size() == FLEET.size() and foes.any(func(u): return R.jt(u.get("isSq"))), "fixture: six ships against a side with a wing")
	for n in POSES:
		for u in ships + foes:
			var at := _free_pose(rng, b, u)
			u.merge({"q": at.q, "r": at.r, "facing": at.f}, true)
		for u in ships:
			u["st"]["fire"] = rng.randi() % 4
			u["mp"] = rng.randi_range(0, 8)
			u["postFire"] = rng.randi() % 2 == 0
			u["postMp"] = rng.randi_range(0, 4) if u["postFire"] else 0
		var ship: Dictionary = ships[n % ships.size()]
		var foe: Dictionary = foes[rng.randi() % foes.size()]
		_show(b, ship["id"])
		var pose = null
		var plan_kind: String = ["none", "turn", "move", "burn"][rng.randi() % 4]
		if plan_kind != "none":
			pose = _free_pose(rng, b, ship) if plan_kind != "turn" else {"q": int(ship["q"]), "r": int(ship["r"]), "f": rng.randi() % 6}
			pose.merge({"cost": 1, "t": 0, "path": []})
		var aim_kind: String = "pick" if plan_kind == "burn" else ["pick", "hover", "hover", "none"][rng.randi() % 4]
		if plan_kind == "burn":
			b.atk = {"st": pose, "n": 0, "of": 0, "weapons": null}
		else:
			b.plan = pose
		if aim_kind == "pick":
			b.target = foe["id"]
		elif aim_kind == "hover":
			_hover_on(b, foe["id"])
		var says := "pose %d (%s, plan %s, %s %s)" % [n, ship["id"], plan_kind, aim_kind, foe["id"]]
		var before := _state(b.api)
		var feed := _feed(b)
		_check(_state(b.api) == before, says + ": reading the feed changed the battle")
		_check_rail(b, feed["rail"], says, seen)
		var panel: Dictionary = feed["ship"]
		_check(panel.get("id") == ship["id"] and panel["weapons"].size() == ship["weapons"].size(), says + ": the panel shows the ship that is up")
		_check(panel["move"][0] == int(R.postFireMp(ship)), says + ": the rail and the panel count the same moves")
		# The rules' own copy of the ship on the planned pose, which is what they fire from.
		var src: Dictionary = ship if pose == null else R.stateView(ship, pose)
		var two := "two-hex" if R.hx2(ship) else "one-hex"
		for g in panel["weapons"]:
			var arc: String = ship["weapons"][int(g["i"])]["arc"]
			if aim_kind == "none":
				_check(g.has("bearing") and g["bearing"] == null, "%s: no target, bearing %s" % [says, g.get("bearing", "missing")])
				continue
			var bears: bool = R.inArc(src, foe, arc)
			_check(g.get("bearing") is float and R._in_arc_angle(g["bearing"], arc) == bears, "%s: arc %s at bearing %s, the rules say %s" % [says, arc, g.get("bearing"), bears])
			_check(_near(g.get("bearing"), R.relAng(src, foe)), "%s: bearing %s, from the planned pose %s" % [says, g.get("bearing"), R.relAng(src, foe)])
			_tally(seen, "%s %s %s" % [two, arc, "bears" if bears else "misses"], arc != "T")
			_tally(seen, two + " plan changes the answer", pose != null and R.inArc(ship, foe, arc) != bears)
		_tally(seen, "no target", aim_kind == "none")
		_tally(seen, aim_kind + " on a wing", aim_kind != "none" and R.jt(foe.get("isSq")))
		_tally(seen, aim_kind + " on a two-hex ship", aim_kind != "none" and R.hx2(foe))
		_tally(seen, two + " burn and fire", plan_kind == "burn")
	# Each case above really came up, so none of it passed on nothing.
	for what in ["burning", "fired, raw mp would lie", "fired, can still slip", "no target", "pick on a wing", "hover on a wing", "pick on a two-hex ship",
			"hover on a two-hex ship", "one-hex burn and fire", "two-hex burn and fire", "one-hex plan changes the answer", "two-hex plan changes the answer",
			"one-hex F bears", "one-hex F misses", "one-hex P bears", "one-hex P misses", "one-hex S bears", "one-hex S misses",
			"two-hex F bears", "two-hex F misses", "two-hex P bears", "two-hex P misses", "two-hex S bears", "two-hex S misses"]:
		_check(int(seen.get(what, 0)) >= 10, "only %d cases of: %s" % [int(seen.get(what, 0)), what])
	_item("POSES", "%d poses: every arc, burn and move as the rules have them, and the battle untouched" % POSES)
	_close(b)


# ---------------------------------------------------------------- TURN and BURN

# One ship at the middle of the board facing 0, one enemy straight ahead, everyone else out of the way.
func _duel(b: Bare, ship: Dictionary, foe: Dictionary, gap: int) -> void:
	var R = b.api.R
	for u in R.B["units"]:
		if not is_same(u, ship) and not is_same(u, foe):
			u["dead"] = true
	var mid := {"q": 0, "r": 0}
	var least := INF
	for h in b.api._hexes:   # the hex nearest every other: the middle, whatever the board's own numbering
		var far := 0.0
		for o in b.api._hexes:
			far = maxf(far, R.hdist(h, o))
		if far < least:
			least = far
			mid = {"q": int(h.q), "r": int(h.r)}
	ship.merge({"q": mid.q, "r": mid.r, "facing": 0}, true)
	foe.merge({"q": mid.q + gap * int(R.DIRS[0][0]), "r": mid.r + gap * int(R.DIRS[0][1]), "facing": 3}, true)
	_check(R.footFits(ship, ship.q, ship.r, 0) and R.footFits(foe, foe.q, foe.r, 3), "fixture: both ships fit on the board")
	_show(b, ship["id"])


func _turn() -> void:
	for tpl in ["h_interdictor", "ascendant"]:
		var b := await _battle([tpl], ["d_harvester"])
		var R = b.api.R
		var ship: Dictionary = R.caps("player")[0]
		var foe: Dictionary = R.caps("enemy")[0]
		_duel(b, ship, foe, 4)
		_hover_on(b, foe["id"])
		_check(_near(_bearing(b), 0.0), "%s: an enemy dead ahead is at 0, a real bearing and not the empty one" % tpl)
		var was := _state(b.api)
		b._on_battle_action(&"vs_turn_right")
		var right = _bearing(b)
		b._on_battle_action(&"vs_turn_left")
		b._on_battle_action(&"vs_turn_left")
		var left = _bearing(b)
		_check(b.plan != null and int(b.plan.f) == 5 and int(b.VU[b.sel]["facing"]) == 0 and _state(b.api) == was, "%s: the turn is only planned" % tpl)
		if tpl == "h_interdictor":   # one hex turns on the spot, so each step is a whole 60 degrees
			_check(_near(right, -60.0) and _near(left, 60.0), "%s: a planned turn right puts the enemy to port, left to starboard (%s, %s)" % [tpl, right, left])
		else:   # the bow swings round the stern, so the ship's middle moves too and the enemy falls further behind
			_check(right is float and left is float and right < -60.0 and right > -80.0 and _near(left, -right), "%s: the swing of the bow counts (%s, %s)" % [tpl, right, left])
		await _commit(b, foe["id"], left, tpl + ", turn")
		# A planned move to a hex off the line, then the same for real.
		_show(b, ship["id"])
		_hover_on(b, foe["id"])
		var now = _bearing(b)
		var moved := false
		for key in b.reach_map:
			var st: Dictionary = b.reach_map[key]
			if st.path.is_empty() or _near(R.relAng(R.stateView(ship, st), foe), now):
				continue
			b.plan = st
			b.plan_k = key
			moved = true
			break
		var planned = _bearing(b)
		_check(moved and planned is float and planned != now, "%s: a planned move changes the bearing (%s, %s)" % [tpl, now, planned])
		await _commit(b, foe["id"], planned, tpl + ", move")
		_close(b)
	_item("TURN", "a one-hex and a two-hex ship read the bearing they will have, before they move")


# Send the plan to the rules. The ship then stands where the ghost stood, and the unplanned bearing is the planned one.
func _commit(b: Bare, foe_id: String, planned: Variant, says: String) -> void:
	var id: String = b.sel
	var before: Dictionary = b.VU[id].duplicate()
	b._confirm()
	_check(await _settle(b), says + ": the move plays out")
	_check(["q", "r", "facing"].any(func(k): return b.VU[id][k] != before[k]) and b.plan == null, says + ": the ship really moved")
	b.sel = id
	_hover_on(b, foe_id)
	var real = _bearing(b)
	_check(planned is float and _near(real, planned), "%s: planned %s, then for real %s" % [says, planned, real])


func _burn_and_fire() -> void:
	var b := await _battle(["warden"], ["d_harvester"])
	var R = b.api.R
	var ship: Dictionary = R.caps("player")[0]
	var foe: Dictionary = R.caps("enemy")[0]
	_duel(b, ship, foe, 6)
	ship["facing"] = 2   # the gun points away, so the rules must plan a stop and a turn
	_show(b, ship["id"])
	b._fill_reach()
	b._target(foe["id"])
	_check(b.atk != null and b.target == foe["id"], "fixture: a click on it plans a Burn and fire")
	if b.atk != null:
		var got = _bearing(b)
		_check(_near(got, R.relAng(R.stateView(ship, b.atk["st"]), foe)) and absf(got) <= 60.5 and absf(R.relAng(ship, foe)) > 60.5,
			"the bearing is the stop hex's (%s), where the bow gun bears, and not this hex's (%s)" % [got, R.relAng(ship, foe)])
	_item("BURN", "a Burn and fire reads its bearing from the stop hex")
	_close(b)


# ---------------------------------------------------------------- FIRED

func _fired() -> void:
	for tpl in ["harrow", "i_song"]:
		var b := await _battle([tpl], ["d_boss"])
		var R = b.api.R
		var ship: Dictionary = R.caps("player")[0]
		var foe: Dictionary = R.caps("enemy")[0]
		_duel(b, ship, foe, 4)
		_check_rail(b, _feed(b)["rail"], tpl + " before it fires")
		var full := int(ship["mp"])
		var gun: int = ship["weapons"].find_custom(func(w): return w["arc"] == "T")
		_check(full > 1 and b.api.fire(ship["id"], gun, foe["id"]), "fixture: %s fires" % tpl)
		_show(b, ship["id"])
		var row: Dictionary = _feed(b)["rail"][0]
		_check(int(ship["mp"]) == full, "%s: the raw count still says %d, so sending it would be wrong" % [tpl, full])
		if tpl == "harrow":
			_check(row.get("move") == 0, "harrow: firing ends its movement (%s)" % row.get("move"))
		else:
			_check(row.get("move") == full / 2, "i_song: a Glasswright keeps half its move as a slip (%s of %d)" % [row.get("move"), full])
			_check(b.api.rotate(ship["id"], 1), "fixture: it spends part of the slip on a turn")
			_show(b, ship["id"])
			_check(_feed(b)["rail"][0].get("move") == full / 2 - 1, "i_song: the turn comes off the slip")
			ship["stillMp"] = 1.0   # issue 4572: a shot paid for holding still leaves one hex
			_show(b, ship["id"])
			_check(_feed(b)["rail"][0].get("move") == 1, "i_song: a held shot leaves one hex")
		_check_rail(b, _feed(b)["rail"], tpl + " after it fires")
		_close(b)
	_item("FIRED", "a ship that fired shows the moves it really has")


# ---------------------------------------------------------------- DIES

func _target_dies() -> void:
	for how in ["hover", "pick"]:
		var b := await _battle(["ascendant", "cathedral"], ["h_picket", "d_boss"])
		var R = b.api.R
		var ship: Dictionary = R.caps("player")[0]
		var other: Dictionary = R.caps("player")[1]
		var foe: Dictionary = R.caps("enemy")[0]
		var last: Dictionary = R.caps("enemy")[1]
		_duel(b, ship, foe, 4)
		for u in [other, last]:   # both sides fight on after this one is lost
			u["dead"] = false
		_show(b, ship["id"])
		if how == "pick":
			b._target(foe["id"])
			_check(b.target == foe["id"], "fixture: the enemy is picked")
		_hover_on(b, foe["id"])
		var at: Vector2i = b.hover
		_check(_near(_bearing(b), 0.0), how + ": the live target is dead ahead")
		b._cmd(func():
			R.killUnit(foe, ship)
			return true)
		b.hover = at
		_feed(b)   # the frame the shot lands on: still drawn, with the wreck in the view
		_check(await _settle(b) and b.api.phase == "player" and b.VU[foe["id"]]["dead"], how + ": the enemy is lost and the battle goes on")
		b.sel = ship["id"]
		b.hover = at   # the pointer has not moved off the hex
		_check(b.target == "" and _bearing(b) == null, "%s: the wreck leaves no bearing (%s)" % [how, _bearing(b)])
		# Your own losses stay in the rail with the figures the rules still hold.
		other["st"]["fire"] = 2
		other["dead"] = true
		_show(b, ship["id"])
		var rail: Array = _feed(b)["rail"]
		_check_rail(b, rail, how + ", a lost ship")
		_check(rail.any(func(r): return r["status"] == "Lost" and r["burn"] == 2), how + ": the lost ship is still in the rail")
		_close(b)
	_item("DIES", "a target that dies under the pointer or while picked leaves no bearing")


# ---------------------------------------------------------------- NONE

func _no_target() -> void:
	var b := await _battle(["cathedral", "i_song"], ["ascendant", "h_picket"])
	var R = b.api.R
	var ship: Dictionary = R.caps("player")[0]
	var friend: Dictionary = R.caps("player")[1]
	var foe: Dictionary = R.caps("enemy")[0]
	_show(b, ship["id"])
	_check(_bearing(b) == null, "nothing under the pointer")
	b.plan = {"q": int(ship["q"]), "r": int(ship["r"]), "f": posmod(int(ship["facing"]) + 1, 6), "cost": 0, "t": 1, "path": [], "rot": 1}
	_check(_bearing(b) == null, "nothing under the pointer, with a turn planned")
	b.plan = null
	_hover_on(b, friend["id"])
	_check(_bearing(b) == null, "a friend is no target")
	b.hover = Vector2i(99999, 99999)
	b.target = "gone"
	_check(_bearing(b) == null, "a ship that has left the battle is no target")
	# An enemy you inspect answers from its own hull, to whichever ship of yours you point at.
	_show(b, "")
	b.inspect = foe["id"]
	_hover_on(b, ship["id"])
	_check(_near(_bearing(b), R.relAng(foe, ship)), "an inspected enemy reads its own bearing")
	_check(_feed(b)["ship"]["id"] == foe["id"], "fixture: the panel shows the enemy")
	_item("NONE", "no target is null, never 0")
	_close(b)
