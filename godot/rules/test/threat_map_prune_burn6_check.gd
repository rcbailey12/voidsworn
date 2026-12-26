extends SceneTree
## Issue 4613: the pruned threat map gives the full search's answer.
##   godot --headless --path godot --script res://rules/test/threat_map_prune_burn6_check.gd
##
## _full_search is the search as battle_api.gd had it before the pruning: every pose, every hex in range, every gun, from the
## movement issue 4637 gives a ship for its next turn. Both answer the same boards, and the answers must match byte for byte:
## each hex, damage, count and attacker list, the number types and the order of the keys.
## 1. Real battles against all six factions, on every kind of ground, read at the start, after part of a player ship's
##    move and after enemy ships act.
## 2. The same battles shuffled: ships, facings, movement left, whose turn is over, pins, guns, wing orders and terrain set
##    from a seed.
## 3. The board, the dice and the ship records are untouched, and the public calls give the same answer.
## 4. The search asks far fewer questions (counted) and is faster (timed in turns with the full one), also when every enemy
##    has braced and is searched from next turn's movement.

const GUARD = preload("res://tools/ci/check_guard.gd")
const API = preload("res://rules/battle_api.gd")
const Rules = preload("res://rules/rules.gd")
const JSM = preload("res://rules/jsm.gd")
const SCENARIOS := "res://rules/test/scenarios.json"
const SHUFFLES := 3
const STEPS := 6
const GROUND: Array[String] = ["rock", "hulk", "planet", "station", "neb", "storm", "debris", "comet"]
const FACTIONS: Array[String] = ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]
## name -> a battle in scenarios.json, or one written out. Bosses are the two-hex ships.
const BATTLES := {
	"Meridian, station": "s11",
	"Hullbreakers, corridor and belt": "s12",
	"Chorus, ring and storm": "s13",
	"Eclipse, dense graveyard": "s15",
	"Glasswrights, rift and belt": "s33",
	"Sunward": "s37",
	"Classic turns, carriers": "s25",
	"Meridian boss": ["h_boss", "h_vanguard", "h_picket"],
	"Hullbreaker boss": ["c_boss", "c_hulk", "c_raider"],
	"Glasswright boss": ["i_boss", "i_carrier", "i_song"],
	"Eclipse boss": ["d_boss", "d_totality", "d_jackal"],
	"Chorus boss": ["b_boss", "b_brood", "b_spitter"],
	"Sunward dreadnought": ["ascendant", "reliquary", "cathedral"],
}
## What the boards must have shown by the end, so the check cannot pass on empty ground.
const MUST_SEE: Array[String] = ["enemy sunward", "enemy hullbreakers", "enemy glasswrights", "enemy eclipse", "enemy chorus",
	"enemy meridian", "two-hex", "wing", "wing with an order", "wing out of movement", "movement partly spent", "fired already",
	"gun cooling down", "fore gun", "port gun", "starboard gun", "turret", "blocked sight", "rock", "hulk", "planet", "station",
	"neb", "storm", "debris", "comet", "set piece", "after a player move", "after an enemy ship", "still to act",
	"still to act, with more than a fresh turn", "its turn over", "its turn over with no movement", "pinned next turn",
	"still to act and pinned", "a boss in round 1, still to act", "Classic, enemy turn to come", "Classic, during the enemy turn"]

var failures := 0
var boards := 0
var seen := {}
var visits := 0   # hexes the full search looked at
var told := {}    # the full search's answer for the last board


## The shipped rules, counting the questions both searches ask.
class CountedRules extends "res://rules/rules.gd":
	var bearings := 0
	var sights := 0
	func inArc(u, t, arc) -> bool:
		bearings += 1
		return super(u, t, arc)
	func _arc_bits(a: float) -> int:
		bearings += 1
		return super(a)
	func los(a, b) -> bool:
		sights += 1
		return super(a, b)
	func take() -> Array[int]:
		var got: Array[int] = [bearings, sights]
		bearings = 0
		sights = 0
		return got


class CountedAPI extends "res://rules/battle_api.gd":
	func _i_load_rules(tables_path: String = TABLES_PATH, cache: TableCache = null) -> String:
		R = CountedRules.new()
		return R.load_tables(tables_path, cache)


func _initialize() -> void:
	GUARD.arm(self, "threat_map_prune_burn6_check")
	var shipped: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SCENARIOS))
	var rng := RandomNumberGenerator.new()
	rng.seed = 4613
	for name: String in BATTLES:
		var battle = BATTLES[name]
		_battle(name, shipped[battle] if battle is String else _boss_battle(battle), rng)
	for what in MUST_SEE:
		if not seen.has(what):
			_check(false, "no board showed: " + what)
	_check(boards >= 100, "%d boards compared" % boards)
	_cost("s4", shipped["s4"])
	_cost("s4, all braced", shipped["s4"], true)
	_cost("s5", shipped["s5"])
	print("Threat map pruning (issue 4613): PASS" if failures == 0 else "Threat map pruning (issue 4613): FAIL (%d)" % failures)
	quit(int(failures > 0))


func _check(ok: bool, label: String) -> void:
	print(("  ok: " if ok else "  FAIL: ") + label)
	failures += int(not ok)


func _boss_battle(enemies: Array) -> Dictionary:
	return {"seed": 4613, "sector": 3, "admiral": "vex", "fleet": ["ascendant", "reliquary", "penitent", "warden"],
		"fac": "meridian", "enemies": enemies, "obj": "rout", "shape": "open", "map": "belt", "dep": "line", "kind": "boss"}


func _start(api: API, battle: Dictionary) -> API:
	var error := api.load_rules()
	if error != "":
		_check(false, "rules load: " + error)
	api.new_battle_scenario(battle.duplicate(true))
	return api


# ---------------- the full search ----------------
## battle_api.gd _threat_map_raw as it stood at 83098931b3, with the movement of issue 4637 (_full_mover) in place of the
## live ship's. Only the names it reads from the API are passed in, and `visits` counts the hexes it looks at. Do not tidy it:
## it is the answer the pruned search has to give.
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "unsafe_property_access", "unsafe_cast", "return_value_discarded")
func _full_search(api: API, only_id = null, both := false) -> Variant:
	var R = api.R
	var out := {}
	var cnt := {}
	var attackers := {}
	var hexes = R.boardHexes()
	var list = []
	if only_id != null:
		var o = api.unit(only_id)
		if o != null: list = [o]
	else: list = R.alive("enemy")
	R.eval_begin()
	var losC := {}
	for e in list:
		var ws = []
		for w in e["weapons"]:
			if w["k"] != "flak" and R.le(w.get("off"), 1) and R.le(w.get("cdLeft"), 1): ws.append(w)
		if ws.size() == 0: continue
		var tried := {}; var states = []
		var all = [{"q": e["q"], "r": e["r"], "f": e["facing"], "cost": 0, "path": []}]
		var mover = _full_mover(api, e)
		var turret_wing := false
		var leash := Callable()
		if R.jt(e.get("isSq")):
			mover = e.duplicate()
			mover["mp"] = max(1, e["speed"] - e["st"]["engine"])
			mover["postFire"] = false
			leash = R.sqLeash(mover, R.sqOrder(mover)).allows
			turret_wing = ws.all(func(gun): return gun["arc"] == "T")
		all += R.computeReach(mover, true).states
		for st in all:
			if leash.is_valid() and not leash.call(st): continue
			var k = Vector3i(int(st.q), int(st.r), 0 if turret_wing else int(st.f))
			if tried.has(k): continue
			tried[k] = true; states.append(st)
		var per := {}; var maxR = 0.0; var mul = e["dmg"] if R.jt(e.get("dmg")) else 1
		for w in ws: maxR = max(maxR, w["r"])
		for st in states:
			var v = R.stateView(e, st); var fk = str(int(st.q)) + "," + str(int(st.r)) + "|" + str(maxR) + ("|" + str(int(st.f)) if R.hx2(e) else "")
			var lc = losC.get(fk)
			if lc == null:
				lc = {"near": [], "los": {}}
				for h in hexes:
					var d = R.hdist(v, h)
					if d <= maxR: lc["near"].append({"h": h, "d": d, "k": R.hkey(h.q, h.r)})
				losC[fk] = lc
			for n in lc["near"]:
				visits += 1
				var val = 0.0
				for w in ws:
					if n.d < 1 or n.d > w["r"] or not R.inArc(v, n.h, w["arc"]): continue
					val += w["shots"] * w["dmg"] * mul
				if val == 0.0: continue
				var l = lc["los"].get(n.k)
				if l == null:
					l = R.los(v, n.h); lc["los"][n.k] = l
					if not l: seen["blocked sight"] = true
				if l and val > float(per.get(n.k, 0.0)): per[n.k] = val
		for k in per.keys():
			out[k] = float(out.get(k, 0.0)) + per[k]
			if both:
				if not attackers.has(k): attackers[k] = []
				attackers[k].append(e["id"])
				cnt[k] = attackers[k].size()
	R.eval_end()
	return {"dmg": out, "n": cnt, "attackers": attackers} if both else out


## Issue 4637, in plain steps: the warship as the next turn it can fire on finds it. While this round's turn is still to come
## that is the ship as it stands. After it, the next turn starts with fresh movement, less its engine hits.
func _full_mover(api: API, e: Dictionary) -> Dictionary:
	var R = api.R
	var to_come: bool = not api._alt and api.phase != "enemy"   # Classic, in your turn: the enemy's starts later this round
	if e["side"] == "player":
		return e
	if not to_come and not R.jt(e["activated"]) and not R.jt(e["braced"]) and not R.jt(e["postFire"]):
		return e
	var round_of_turn: int = R.B["round"] if to_come else R.B["round"] + 1
	var next := e.duplicate()
	next["mp"] = max(1, e["speed"] - e["st"]["engine"])
	if R.jt(e.get("boss")) and round_of_turn == 1:
		next["mp"] += 1
	if e.get("m3Pin") == round_of_turn:
		next["mp"] = 0
	next["turnsLeft"] = e["turns"]
	for spent in ["postFire", "pivotUsed", "noTurn"]:
		next[spent] = false
	return next
@warning_ignore_restore("inference_on_variant", "untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "unsafe_property_access", "unsafe_cast", "return_value_discarded")


# ---------------- comparing ----------------
func _note(api: API) -> void:
	var r: Rules = api.R
	for u: Dictionary in r.alive():
		if u["side"] == "enemy":
			seen["enemy " + str(u["fac"])] = true
			if not r.jt(u.get("isSq")):
				_note_turn(api, u)
		if r.hx2(u):
			seen["two-hex"] = true
		if r.jt(u.get("isSq")):
			seen["wing"] = true
			if r.jt(u.get("wingOrder")):
				seen["wing with an order"] = true
			if u["mp"] <= 0:
				seen["wing out of movement"] = true
		elif u["mp"] > 0 and u["mp"] < u["speed"]:
			seen["movement partly spent"] = true
		if r.jt(u.get("postFire")):
			seen["fired already"] = true
		for w: Dictionary in u["weapons"]:
			if w["k"] == "flak":
				continue
			seen[{"F": "fore gun", "P": "port gun", "S": "starboard gun", "T": "turret"}[w["arc"]]] = true
			if r.z0(w.get("cdLeft")) > 1 or r.z0(w.get("off")) > 1:
				seen["gun cooling down"] = true
	for at: String in r.B["terrain"]:
		seen[str(r.B["terrain"][at])] = true
	if r.SOLID != null and not r.SOLID.is_empty():
		seen["set piece"] = true


func _note_turn(api: API, e: Dictionary) -> void:
	var r: Rules = api.R
	if not api._alt:
		seen["Classic, during the enemy turn" if api.phase == "enemy" else "Classic, enemy turn to come"] = true
	elif r.jt(e["activated"]) or r.jt(e["braced"]) or r.jt(e["postFire"]):
		seen["its turn over"] = true
		if r.postFireMp(e) <= 0:
			seen["its turn over with no movement"] = true
		if e.get("m3Pin", 0) == r.B["round"] + 1:
			seen["pinned next turn"] = true
	else:
		seen["still to act"] = true
		if e["mp"] > maxi(1, int(e["speed"] - e["st"]["engine"])):
			seen["still to act, with more than a fresh turn"] = true
		if r.pinned(e):
			seen["still to act and pinned"] = true
		if r.jt(e.get("boss")) and r.B["round"] == 1:
			seen["a boss in round 1, still to act"] = true


func _first_difference(want: Dictionary, got: Dictionary) -> String:
	for part: String in ["dmg", "n", "attackers"]:
		for k: String in want[part]:
			if not got[part].has(k):
				return "%s lost %s (%s)" % [part, k, want[part][k]]
			if var_to_bytes(want[part][k]) != var_to_bytes(got[part][k]):
				return "%s at %s is %s, not %s" % [part, k, got[part][k], want[part][k]]
		for k: String in got[part]:
			if not want[part].has(k):
				return "%s gained %s (%s)" % [part, k, got[part][k]]
	return "the keys come in another order"


## One board: the whole enemy fleet, and one ship asked about alone. Returns true when both match, and leaves the fleet's full
## answer in `told`.
func _same(api: API, label: String, alone: Dictionary = {}) -> bool:
	boards += 1
	_note(api)
	for id in [null] if alone.is_empty() else [null, alone["id"]]:
		var want: Dictionary = _full_search(api, id, true)
		if id == null:
			told = want
		var got: Dictionary = api._threat_map_raw(id, true)
		if var_to_bytes(want) != var_to_bytes(got):
			_check(false, "%s%s: %s" % [label, "" if id == null else ", " + str(id) + " alone", _first_difference(want, got)])
			return false
	return true


## Every field of every ship and of the battle, the id counter and the dice.
func _state(r: Rules) -> Array:
	var ships := []
	for u: Dictionary in r.B["units"]:
		ships.append(JSM.canon(u, "u", {"t": 1, "ship": 1}))
	return [r.rng.rng_s, r.UID, JSM.canon(r.B, "b", {"units": 1, "cfg": 1, "prog": 1}), ships]


# ---------------- 1 to 3. boards ----------------
func _battle(name: String, battle: Dictionary, rng: RandomNumberGenerator) -> void:
	var api := _start(API.new(), battle)
	var r: Rules = api.R
	var before := boards
	var same := _same(api, name + " at the start")
	var was := _state(r)
	var both := api.threat_both()
	if was != _state(r):
		same = false
		_check(false, name + ": reading the threat map changed the battle")
	if var_to_bytes(api.threat_map()) != var_to_bytes(told["dmg"]) or var_to_bytes(both) != var_to_bytes(told):
		same = false
		_check(false, name + ": threat_map or threat_both gives another answer")
	same = _play(api, name, rng) and same
	for i in range(SHUFFLES):
		_shuffle(r, rng)
		var ships := r.alive("player")
		same = _same(api, "%s, shuffle %d" % [name, i], ships[rng.randi() % ships.size()]) and same
	_check(same, "%s: %d boards match" % [name, boards - before])


## A few activations. Each player ship stops part of the way through its move, is compared, and then finishes its turn.
func _play(api: API, name: String, rng: RandomNumberGenerator) -> bool:
	var same := true
	for step in range(STEPS):
		if api.R.jt(api.R.B.get("over")):
			break
		var label := "%s, step %d" % [name, step]
		if api.phase == "enemy":
			api.step()
			seen["after an enemy ship"] = true
			same = _same(api, label) and same
			continue
		if not api._alt and step == STEPS - 2:
			api.end_turn()   # Classic hands over the whole turn: the next step is an enemy ship's
			continue
		var waiting: Array = api._pendingP()
		if waiting.is_empty():
			api.end_activation(null)
			continue
		var id: String = waiting[0]["id"]
		var part := api.reach(id).filter(func(st: Dictionary) -> bool: return st.cost > 0 and st.cost < waiting[0]["mp"])
		if not part.is_empty() and api.move(id, part[rng.randi() % part.size()]):
			seen["after a player move"] = true
			same = _same(api, label, waiting[0]) and same
		api.ai_activate(id)
		api.take_events()
	return same


## The same ships on a board made from the seed. Guns get fractions so that a sum added in another order would show.
func _shuffle(r: Rules, rng: RandomNumberGenerator) -> void:
	var spots := r.boardHexes()
	for i in range(spots.size() - 1, 0, -1):
		var j := rng.randi() % (i + 1)
		var spot: Dictionary = spots[i]
		spots[i] = spots[j]
		spots[j] = spot
	var ground := {}
	for i in range(20 + rng.randi() % 60):
		var h: Dictionary = spots.pop_back()
		ground[r.hkey(h.q, h.r)] = GROUND[rng.randi() % GROUND.size()]
	r.B["terrain"] = ground
	var solid := {}
	for i in range(rng.randi() % 4):
		var h: Dictionary = spots.pop_back()
		solid[r.hkey(h.q, h.r)] = 1
	r.SOLID = solid
	var units := r.alive()
	for u: Dictionary in units:
		var h: Dictionary = spots.pop_back()
		u["q"] = h.q
		u["r"] = h.r
		u["facing"] = rng.randi() % 6
		u["mp"] = rng.randi() % (int(u["speed"]) + 1)
		u["postFire"] = rng.randi() % 5 == 0
		u["postMp"] = rng.randi() % 3
		u["st"]["engine"] = int(rng.randi() % 4 == 0)
		if u["side"] == "enemy" and not r.jt(u.get("isSq")):
			u["activated"] = rng.randi() % 3 == 0
			u["braced"] = rng.randi() % 4 == 0
			u["mp"] += [0, 0, 2][rng.randi() % 3]
			u["turnsLeft"] = rng.randi() % (int(u["turns"]) + 2)
			u["pivotUsed"] = rng.randi() % 3 == 0
			u["noTurn"] = rng.randi() % 5 == 0
			u["m3Pin"] = r.B["round"] + rng.randi() % 2 if rng.randi() % 3 == 0 else 0
			if r.pinned(u):
				u["mp"] = 0
		if rng.randi() % 3 == 0:
			u["dmg"] = [0.85, 1.15, 1.3][rng.randi() % 3]
		if r.jt(u.get("isSq")) and rng.randi() % 2 == 0:
			var other: Dictionary = units[rng.randi() % units.size()]
			u["wingOrder"] = {"kind": "guard" if other["side"] == u["side"] else "strike", "id": other["id"]}
		elif not r.jt(u.get("isSq")):
			u["stance"] = ["strike", "screen", "hunt"][rng.randi() % 3]
		for w: Dictionary in u["weapons"]:
			w["cdLeft"] = [0, 0, 0, 1, 2][rng.randi() % 5]
			w["off"] = [0, 0, 0, 0, 1, 2][rng.randi() % 6]
			w["dmg"] = float(w["dmg"]) * [1.0, 1.1, 0.7][rng.randi() % 3]
			w["r"] = clampf(float(w["r"]) + [0.0, 0.0, 0.5, 1.0, -1.0][rng.randi() % 5], 1.0, 9.0)
	for u: Dictionary in units:
		if r.hx2(u):
			r.settleFoot(u)


# ---------------- 4. cost ----------------
func _cost(name: String, battle: Dictionary, braced := false) -> void:
	var api := _start(CountedAPI.new(), battle)
	var r: CountedRules = api.R
	if braced:
		_brace(r)
	r.take()
	visits = 0
	var want: Dictionary = _full_search(api, null, true)
	var full := r.take()
	var got: Dictionary = api._threat_map_raw(null, true)
	var pruned := r.take()
	_check(var_to_bytes(want) == var_to_bytes(got) and not want["dmg"].is_empty(), "%s: %d hexes under threat match" % [name, want["dmg"].size()])
	_check(pruned[0] > 0 and pruned[0] * 4 <= visits, "%s: %d of %d hex visits still take a bearing (%.1f%% pruned, %d arc tests before)" % [
		name, pruned[0], visits, 100.0 - 100.0 * pruned[0] / visits, full[0]])
	_check(pruned[1] > 0 and pruned[1] <= full[1], "%s: %d sight tests, %d before" % [name, pruned[1], full[1]])
	api = _start(API.new(), battle)
	if braced:
		_brace(api.R)
	var slow := INF
	var quick := INF
	for i in range(2):
		var t0 := Time.get_ticks_usec()
		_full_search(api, null, true)
		var t1 := Time.get_ticks_usec()
		api._threat_map_raw(null, true)
		slow = minf(slow, (t1 - t0) / 1000.0)
		quick = minf(quick, (Time.get_ticks_usec() - t1) / 1000.0)
	_check(quick * 2.0 <= slow, "%s: %.1f ms, %.1f ms before (%.1f times faster)" % [name, quick, slow, slow / quick])


## Every enemy braces and ends its turn, so all of them are searched from next turn's movement.
func _brace(r: Rules) -> void:
	for e: Dictionary in r.caps("enemy"):
		r.giveOrder(e, "brace")
		e["activated"] = true
