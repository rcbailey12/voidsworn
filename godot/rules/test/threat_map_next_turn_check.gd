extends SceneTree
## Issue 4637: the danger map gives every enemy the movement of its next turn.
##   godot --headless --path godot --script res://rules/test/threat_map_next_turn_check.gd
##
## 1. Open board, one enemy, straight ahead: with speed s and a gun of range g it must threaten the hex s + g away, never the
##    next one. The ship braces, fires or moves through the real rules first. Then the same with engine hits, a lost engine
##    section, a pin, a boss's first round, Classic turns and a ship walled in by planets.
## 2. Real battles, shuffled: what the map says is worked out again the slow way. A ship that has acted, fired or braced is
##    searched from the movement the rules' own round start (startSideTurn) then hands it, a ship still to act from what it
##    holds. Too short a reach fails, and so does too long a one.
## 3. Reading the map leaves every ship, the battle and the dice as they were.

const GUARD = preload("res://tools/ci/check_guard.gd")
const API = preload("res://rules/battle_api.gd")
const Rules = preload("res://rules/rules.gd")
const JSM = preload("res://rules/jsm.gd")
const SCENARIOS := "res://rules/test/scenarios.json"
const WEST := 3
const SHUFFLES := 3
const GROUND: Array[String] = ["rock", "hulk", "planet", "neb", "storm", "debris"]
## One ship with no wings for each faction. Its longest gun bears dead ahead.
const ONE_EACH := {"sunward": "penitent", "hullbreakers": "c_raider", "glasswrights": "i_song", "eclipse": "d_jackal",
	"chorus": "b_spitter", "meridian": "h_interdictor"}
## name -> a battle in scenarios.json, or a boss fleet. Bosses are the two-hex ships.
const BATTLES := {"Meridian": "s11", "Hullbreakers": "s12", "Chorus": "s13", "Eclipse": "s15", "Glasswrights": "s33",
	"Sunward": "s37", "Classic turns": "s25", "Glasswright boss": ["i_boss", "i_song", "i_blade"],
	"Meridian boss": ["h_boss", "h_interdictor", "h_picket"]}
## How many ships of each kind the shuffled battles must have compared, so part 2 cannot pass on empty ground.
const FLOORS := {"has acted": 40, "still to act": 20, "still to act, with more than a fresh turn": 5, "pinned this round": 2, "braced": 15,
	"out of movement": 10, "has fired": 15, "engine hit": 15, "pinned next turn": 5, "two-hex": 4, "Classic turns": 8}

var failures := 0
var api: API
var r: Rules
var seen := {}


func _initialize() -> void:
	GUARD.arm(self, "threat_map_next_turn_check")
	for fac: String in ONE_EACH:
		_after_acting(fac, ONE_EACH[fac])
	_speed_limits()
	_boss_and_classic()
	_walled_in()
	_own_ship()
	var shipped: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SCENARIOS))
	var rng := RandomNumberGenerator.new()
	rng.seed = 4637
	for name: String in BATTLES:
		var battle = BATTLES[name]
		_battle(name, shipped[battle] if battle is String else _fleet(battle, "boss"), rng)
	for what: String in FLOORS:
		_check(seen.get(what, 0) >= FLOORS[what], "%d ships compared: %s" % [seen.get(what, 0), what])
	print("Threat map, next turn (issue 4637): PASS" if failures == 0 else "Threat map, next turn (issue 4637): FAIL (%d)" % failures)
	quit(int(failures > 0))


func _check(ok: bool, label: String) -> void:
	print(("  ok: " if ok else "  FAIL: ") + label)
	failures += int(not ok)


func _fleet(enemies: Array, kind := "battle", alt := true, fac := "meridian") -> Dictionary:
	return {"seed": 4637, "sector": 2, "admiral": "vex", "fleet": ["warden", "penitent"], "fac": fac, "enemies": enemies,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": kind, "alt": alt}


func _start(battle: Dictionary) -> void:
	api = API.new()
	var error := api.load_rules()
	if error != "":
		_check(false, "rules load: " + error)
	api.new_battle_scenario(battle.duplicate(true))
	r = api.R


## A clear board with the first enemy on the east side, its bow to the west. Everyone else waits on the top row.
func _open_board(battle: Dictionary) -> Dictionary:
	_start(battle)
	r.B["terrain"] = {}
	r.SOLID = null
	var column := 2
	for u: Dictionary in r.alive():
		_put(u, column, 0, u["facing"])
		column += 3
	var e: Dictionary = r.caps("enemy")[0]
	_put(e, 24, 11, WEST)
	return e


func _put(u: Dictionary, column: int, row: int, facing: int) -> void:
	var h := r.offToAx(column, row)
	u.merge({"q": h.q, "r": h.r, "facing": facing}, true)


## The longest gun that will be ready next turn and bears dead ahead.
func _gun(e: Dictionary) -> int:
	var far := 0
	for w: Dictionary in _guns(e):
		if w["arc"] == "F" or w["arc"] == "T":
			far = maxi(far, int(w["r"]))
	return far


func _guns(e: Dictionary) -> Array:
	return e["weapons"].filter(func(w: Dictionary) -> bool:
		return w["k"] != "flak" and w.get("cdLeft") != null and w["cdLeft"] <= 1 and w["off"] <= 1)


## The public answer for one ship. The API keeps each answer until the battle's version moves on, and this check edits the ships
## in place, so it moves the version itself.
func _read(id: String) -> Dictionary:
	api.version += 1
	return api.threat_both(id)


## Straight ahead, `moves` hexes and one gun range away, the ship is counted. One hex further on is Safe.
func _ahead(label: String, e: Dictionary, moves: int) -> void:
	var was := _state()
	var bow := r.bowOf(e)
	var step: Array = r.DIRS[int(e["facing"])]
	var far := moves + _gun(e)
	var both := _read(e["id"])
	var edge := r.hkey(bow.q + step[0] * far, bow.r + step[1] * far)
	var past_q: float = bow.q + step[0] * (far + 1)
	var past_r: float = bow.r + step[1] * (far + 1)
	_check(r.onBoard(past_q, past_r) and _gun(e) > 0, "%s: the lane is on the board" % label)
	_check(both["n"].get(edge, 0) == 1 and both["attackers"].get(edge, []) == [e["id"]] and both["dmg"].get(edge, 0.0) > 0.0,
		"%s: threatens %d hexes ahead (%d of movement, then its gun)" % [label, far, moves])
	_check(not both["n"].has(r.hkey(past_q, past_r)), "%s: %d hexes ahead is Safe" % [label, far + 1])
	_check(was == _state(), "%s: the map changed nothing" % label)


# ---------------- 1. one ship on an open board ----------------
func _after_acting(fac: String, tpl: String) -> void:
	var battle := _fleet([tpl], "battle", true, fac)
	var e := _open_board(battle)
	var speed := int(e["speed"])
	_ahead(fac + ", still to act", e, speed)
	r.giveOrder(e, "brace")
	if r.jt(e["braced"]):
		e["activated"] = true
		_check(e["mp"] == 0, "%s: bracing spends the movement" % fac)
		_ahead(fac + ", braced", e, speed)
	else:
		_check(r.jt(r.TB.FAC_GATES.get(e["fac"], {}).get("noBrace")), "%s: cannot brace" % fac)
	e = _open_board(battle)
	var target: Dictionary = r.caps("player")[0]
	var here := r.offToAx(24, 11)
	target.merge({"q": here.q - 2, "r": here.r + 1}, true)   # off the lane, inside every fore arc
	target["hp"] = 9999
	var fired := -1
	for i in range(e["weapons"].size()):
		var w: Dictionary = e["weapons"][i]
		if fired < 0 and w["k"] != "flak" and w["k"] != "torp" and r.canFire(e, w, target) and r.fireWeapon(e, i, target):
			fired = i
	e["activated"] = true
	_check(fired >= 0 and r.jt(e["postFire"]) and r.postFireMp(e) < speed, "%s: firing spends movement" % fac)
	_put(target, 2, 0, 0)
	_ahead(fac + ", has fired", e, speed)
	e = _open_board(battle)
	var spent: Dictionary = {}
	for st: Dictionary in r.computeReach(e).states:
		if st.cost == e["mp"] and st.f == WEST and st.t > 0:
			spent = st
	r.moveUnit(e, spent)
	e["activated"] = true
	_check(e["mp"] == 0 and e["turnsLeft"] < e["turns"], "%s: moving and turning spends both" % fac)
	_ahead(fac + ", has moved", e, speed)


func _speed_limits() -> void:
	var battle := _fleet(["h_interdictor"])
	var e := _open_board(battle)
	var speed := int(e["speed"])
	r.systemDamage(e, "engines")
	_check(e["st"]["engine"] == 1 and e["mp"] == speed, "an engine hit leaves this round's movement")
	_ahead("engine hit, still to act", e, speed)
	r.giveOrder(e, "brace")
	e["activated"] = true
	_ahead("engine hit, braced", e, speed - 1)
	r.damageSection(e, "eng", 9999, null)
	_check(e["st"]["engine"] == speed - 1 and e["turns"] == 1, "a lost engine section leaves speed 1 and one turn")
	_ahead("engine section lost", e, 1)
	e["speed"] = 1
	e["st"]["engine"] = 0
	_ahead("the slowest a ship can be", e, 1)
	# Pinned in the Swarm (rules.gd runCommand): "no move and no ram on its next turn". For a ship that has acted that is next
	# round, for one that has not it is this round.
	e = _open_board(battle)
	r.giveOrder(e, "brace")
	e["activated"] = true
	e["m3Pin"] = r.B["round"] + 1
	_ahead("pinned for its next turn", e, 0)
	e["m3Pin"] = r.B["round"]
	_ahead("the pin is over by its next turn", e, speed)
	e = _open_board(battle)
	e.merge({"m3Pin": r.B["round"], "mp": 0}, true)
	_ahead("pinned, its turn still to come", e, 0)
	e["activated"] = true
	_ahead("pinned, its turn over", e, speed)
	# A Surge: more movement now than a fresh turn gives.
	e = _open_board(battle)
	r.addMp(e, 2)
	_ahead("a Surge in hand", e, speed + 2)
	e["activated"] = true
	_ahead("a Surge unspent after its turn", e, speed)
	# A ram or a last stand can brace a ship before its turn (rules.gd). Its guns are then down until next round.
	e = _open_board(battle)
	r.addMp(e, 2)
	e["braced"] = true
	_ahead("braced with its turn still to come", e, speed)


func _boss_and_classic() -> void:
	var e := _open_board(_fleet(["i_boss"], "boss", true, "glasswrights"))
	var speed := int(e["speed"])
	_check(r.hx2(e) and r.jt(e["boss"]) and e["mp"] == speed + 1, "a boss has one more movement in round 1")
	_ahead("boss, round 1, still to act", e, speed + 1)
	e["activated"] = true
	_ahead("boss, round 1, its turn over", e, speed)
	# Classic: the enemy's turn starts after yours, in the same round, so the extra movement is still to come.
	e = _open_board(_fleet(["i_boss"], "boss", false, "glasswrights"))
	_check(e["mp"] == 0, "Classic: the enemy has no movement in your first turn")
	_ahead("Classic, boss, round 1", e, speed + 1)
	r.B["round"] = 2
	_ahead("Classic, boss, round 2", e, speed)
	e = _open_board(_fleet(["h_interdictor"], "battle", false))
	_ahead("Classic, round 1", e, int(e["speed"]))


## Every way out is shut and sight is blocked, so next turn's movement must not add a single hex.
func _walled_in() -> void:
	var e := _open_board(_fleet(["h_interdictor"]))
	r.giveOrder(e, "brace")
	e["activated"] = true
	for d: Array in r.DIRS:
		r.B["terrain"][r.hkey(e["q"] + d[0], e["r"] + d[1])] = "planet"
	var past := 0
	var threatened: Dictionary = _read(e["id"])["n"]
	for k: String in threatened:
		var at := k.split(",")
		past += int(r.hdist(e, {"q": float(at[0]), "r": float(at[1])}) > 1)
	_check(past == 0 and not threatened.is_empty(), "walled in by planets: nothing past the wall is threatened")


## The map asked about one of your warships still gives what it can do with the movement it has, also after its turn.
func _own_ship() -> void:
	_open_board(_fleet(["h_interdictor"]))
	var ship: Dictionary = r.caps("player")[1]
	_put(ship, 24, 14, WEST)
	ship.merge({"mp": 0, "activated": true}, true)
	_ahead("your own ship, out of movement", ship, 0)


# ---------------- 2 and 3. real battles ----------------
## Every field of every ship and of the battle, the id counter and the dice.
func _state() -> Array:
	var ships := []
	for u: Dictionary in r.B["units"]:
		ships.append(JSM.canon(u, "u", {"t": 1, "ship": 1}))
	return [r.rng.rng_s, r.UID, JSM.canon(r.B, "b", {"units": 1, "cfg": 1, "prog": 1}), ships]


func _battle(name: String, battle: Dictionary, rng: RandomNumberGenerator) -> void:
	_start(battle)
	var wrong := 0
	var ships := 0
	for i in range(SHUFFLES):
		_shuffle(rng, i)
		var classic: bool = r.js_false(battle.get("alt"))
		var told := {}
		var guns := {}
		var poses := {}
		var enemies := r.caps("enemy")
		var was := _state()
		for e: Dictionary in enemies:
			told[e["id"]] = _read(e["id"])["dmg"]
		if was != _state():
			_check(false, "%s, board %d: reading the map changed the battle" % [name, i])
		for e: Dictionary in enemies:
			_note(e, classic)
			guns[e["id"]] = _guns(e)
			if _waits(e, classic):
				poses[e["id"]] = _poses(e)
		_round_start(classic)
		for e: Dictionary in enemies:
			ships += 1
			var want := _fire_from(e, guns[e["id"]], poses[e["id"]] if poses.has(e["id"]) else _poses(e))
			if want != told[e["id"]]:
				wrong += 1
				if wrong == 1:
					var lost := want.keys().filter(func(k: String) -> bool: return not told[e["id"]].has(k)).size()
					var extra: int = told[e["id"]].keys().filter(func(k: String) -> bool: return not want.has(k)).size()
					print("  %s, board %d, %s: %d reachable hexes read Safe, %d hexes are out of its reach" % [name, i, e["id"], lost, extra])
	_check(wrong == 0 and ships > 0, "%s: %d of %d ships match the rules' own next turn" % [name, ships - wrong, ships])


## Can it still fire this round? In Classic the enemy's turn always starts afresh.
func _waits(e: Dictionary, classic: bool) -> bool:
	return not classic and not r.jt(e["activated"]) and not r.jt(e["braced"]) and not r.jt(e["postFire"])


## The enemy's next turn as battle_api.gd starts it: a new round, or in Classic later in this one.
func _round_start(classic: bool) -> void:
	if not classic:
		r.B["round"] += 1
		for u: Dictionary in r.B["units"]:
			u["activated"] = false
	var before := r.alive().map(_where)
	r.startSideTurn("enemy")
	if before != r.alive().map(_where):
		_check(false, "a ship moved, rose or fell at the round start, so the boards differ")


func _where(u: Dictionary) -> Array:
	return [u["id"], u["q"], u["r"], u["facing"]]


## Where the ship stands and every pose it can reach with the movement it has at this moment.
func _poses(e: Dictionary) -> Array:
	return [{"q": e["q"], "r": e["r"], "f": e["facing"]}] + r.computeReach(e, true).states


## The most damage these guns bring to each hex from any of the poses, one pose, hex and gun at a time.
func _fire_from(e: Dictionary, guns: Array, poses: Array) -> Dictionary:
	var best := {}
	var tried := {}
	var far := 0.0
	var power = e["dmg"] if r.jt(e.get("dmg")) else 1
	var hexes := r.boardHexes()
	for w: Dictionary in guns:
		far = maxf(far, w["r"])
	r.eval_begin()
	for st: Dictionary in poses:
		var pose := Vector3i(int(st.q), int(st.r), int(st.f))
		if tried.has(pose):
			continue
		tried[pose] = true
		var v := r.stateView(e, st)
		for h: Dictionary in hexes:
			var d: float = r.hdist(v, h)
			if d < 1 or d > far:
				continue
			var val := 0.0
			for w: Dictionary in guns:
				if d <= w["r"] and r.inArc(v, h, w["arc"]):
					val += w["shots"] * w["dmg"] * power
			var k := r.hkey(h.q, h.r)
			if val > best.get(k, 0.0) and r.los(v, h):
				best[k] = val
	r.eval_end()
	return best


## The same ships on a board made from the seed, as a turn in progress leaves them.
func _shuffle(rng: RandomNumberGenerator, board: int) -> void:
	var spots := r.boardHexes()
	for i in range(spots.size() - 1, 0, -1):
		var j := rng.randi() % (i + 1)
		var spot: Dictionary = spots[i]
		spots[i] = spots[j]
		spots[j] = spot
	r.SOLID = null
	r.B["terrain"] = {}
	for i in range(rng.randi() % 60):
		var h: Dictionary = spots.pop_back()
		r.B["terrain"][r.hkey(h.q, h.r)] = GROUND[rng.randi() % GROUND.size()]
	for u: Dictionary in r.alive():
		var h: Dictionary = spots.pop_back()
		u.merge({"q": h.q, "r": h.r, "facing": rng.randi() % 6}, true)
		u["st"].merge({"fire": 0, "acid": 0}, true)   # nobody burns away at the round start
	for u: Dictionary in r.alive():
		if r.hx2(u):
			r.settleFoot(u)
	for u: Dictionary in r.B["units"]:
		u["riseAt"] = null
	for e: Dictionary in r.caps("enemy"):
		if board == 0 and r.jt(e.get("boss")):
			continue   # the first board keeps a boss as the battle began it
		e["st"]["engine"] = [0, 0, 1, e["speed"] - 1][rng.randi() % 4]
		e["activated"] = rng.randi() % 2 == 0
		e["mp"] = [0, rng.randi() % (int(e["speed"]) + 1), e["speed"], e["speed"] + 2][rng.randi() % 4]
		e["turnsLeft"] = rng.randi() % (int(e["turns"]) + 2)
		e["pivotUsed"] = rng.randi() % 2 == 0
		e["noTurn"] = rng.randi() % 5 == 0
		e["braced"] = rng.randi() % 3 == 0
		e["postFire"] = rng.randi() % 3 == 0
		e["postMp"] = rng.randi() % 3
		e["m3Pin"] = r.B["round"] + rng.randi() % 2 if rng.randi() % 4 == 0 else 0
		if r.pinned(e):
			e["mp"] = 0
		for w: Dictionary in e["weapons"]:
			w["fired"] = rng.randi() % 2 == 0
			if w.get("cdLeft") != null:
				w["cdLeft"] = [0, 0, 1, 2][rng.randi() % 4]


func _note(e: Dictionary, classic: bool) -> void:
	var fresh := maxi(1, int(e["speed"] - e["st"]["engine"]))
	var waits := _waits(e, classic)
	for what: Array in [["Classic turns", classic], ["has acted", not classic and not waits], ["still to act", waits],
			["still to act, with more than a fresh turn", waits and e["mp"] > fresh], ["braced", r.jt(e["braced"])],
			["out of movement", r.postFireMp(e) == 0], ["has fired", r.jt(e["postFire"])], ["engine hit", e["st"]["engine"] > 0],
			["pinned next turn", not classic and not waits and e.get("m3Pin", 0) == r.B["round"] + 1], ["pinned this round", waits and r.pinned(e)], ["two-hex", r.hx2(e)]]:
		if what[1]:
			seen[what[0]] = seen.get(what[0], 0) + 1
