extends SceneTree
## Issue 4307: the enemy turn's lookups never change a battle.
##   godot --headless --path godot --script res://rules/test/ai_turn_4307_check.gd
##
## 1. Whole battles are played twice, once as shipped and once with VS_NO_MEMO=1 (nothing remembered, every pose finished),
##    and every activation must leave the same ships, board, dice and events. One-hex fleets and two-hex bosses.
## 2. Terrain and set pieces changed in the middle of a battle are seen by the next reach and scoring window.
##    Keys far off the board, too big for a packed hex, never stand in for a hex on it.
## 3. SOLID keeps its "q,r" text keys, through a saved and restored round too.
## 4. Two-hex distance and sight match their plain definitions, each way.
## 5. The move read out of the Overburn search is the move a search of its own finds.

const GUARD = preload("res://tools/ci/check_guard.gd")
const API = preload("res://rules/battle_api.gd")
const Rules = preload("res://rules/rules.gd")
const JSM = preload("res://rules/jsm.gd")
const SCENARIOS := "res://rules/test/scenarios.json"
const NO_MEMO := "VS_NO_MEMO"
## name -> [battle, or null for one in scenarios.json, the round to stop after]
const BATTLES := {
	"s4 (Meridian)": ["s4", 2],
	"s5 (Hullbreakers, Overburn)": ["s5", 2],
	"two-hex Ark (Glasswrights)": [{"seed": 43071, "sector": 3, "admiral": "vex", "fleet": ["ascendant", "cathedral", "penitent", "reliquary", "harrow", "warden"],
		"fac": "glasswrights", "enemies": ["i_boss", "i_carrier", "i_wisp", "i_wisp", "i_wisp"], "obj": "rout", "shape": "open",
		"map": "belt", "dep": "line", "kind": "boss"}, 4],
	"two-hex Tomb-ark (Eclipse, nova)": [{"seed": 43072, "sector": 3, "admiral": "malek", "fleet": ["ascendant", "cathedral", "penitent", "penitent", "harrow", "harrow"],
		"fac": "eclipse", "enemies": ["d_boss", "d_harvester", "d_jackal", "d_scythe", "d_scythe"], "obj": "rout", "shape": "open",
		"map": "station", "dep": "line", "kind": "boss"}, 4],
}
var failures := 0


func _initialize() -> void:
	GUARD.arm(self, "ai_turn_4307_check")
	OS.set_environment(NO_MEMO, "")
	var shipped: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(SCENARIOS))
	for name: String in BATTLES:
		var battle = BATTLES[name][0]
		_same_battle(name, shipped[battle] if battle is String else battle, BATTLES[name][1])
	_terrain_changes()
	_far_keys()
	_reset_inside_window()
	_set_pieces()
	_saved_round()
	_two_hex_geometry()
	_overburn_reach()
	OS.set_environment(NO_MEMO, "")
	print("AI turn lookups (issue 4307): PASS" if failures == 0 else "AI turn lookups (issue 4307): FAIL (%d)" % failures)
	quit(int(failures > 0))


func _check(ok: bool, label: String) -> void:
	print(("  ok: " if ok else "  FAIL: ") + label)
	failures += int(not ok)


func _battle(battle: Dictionary) -> API:
	var api := API.new()
	var error := api.load_rules()
	if error != "":
		_check(false, "rules load: " + error)
	api.new_battle_scenario(battle.duplicate(true))
	return api


## A small open battle: one player cruiser, and the enemy ships asked for.
func _skirmish(fac: String, enemies: Array) -> API:
	return _battle({"seed": 4307, "admiral": "vex", "fleet": ["penitent"], "fac": fac, "enemies": enemies,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1})


# ---------------- 1. the same battle, remembered and not ----------------
## One enemy activation, or one player ship's whole turn. Returns what the screen would be told.
func _step(api: API) -> PackedByteArray:
	if api.phase == "enemy":
		return var_to_bytes(api.step())
	var waiting: Array = api._pendingP()
	if waiting.is_empty():
		api.end_activation(null)
	else:
		api.ai_activate(waiting[0]["id"])
	return var_to_bytes(api.take_events())


## Every field of every ship and of the battle, the id counter and the dice.
func _state(r: Rules) -> Array:
	var ships := []
	for u: Dictionary in r.B["units"]:
		ships.append(JSM.canon(u, "u", {"t": 1, "ship": 1}))
	return [r.rng.rng_s, r.UID, JSM.canon(r.B, "b", {"units": 1, "cfg": 1, "prog": 1}), ships]


func _live(api: API, rounds: int) -> bool:
	return api.phase in ["player", "enemy"] and not api.R.jt(api.R.B.get("over")) and int(api.R.B["round"]) <= rounds


func _same_battle(name: String, battle: Dictionary, rounds: int) -> void:
	var plain := _battle(battle)
	var quick := _battle(battle)
	var enemy_turns := 0
	var steps := 0
	while _live(quick, rounds) and steps < 400:
		steps += 1
		enemy_turns += int(quick.phase == "enemy")
		OS.set_environment(NO_MEMO, "1")
		var told := _step(plain)
		OS.set_environment(NO_MEMO, "")
		var told_quick := _step(quick)
		var want := _state(plain.R)
		var got := _state(quick.R)
		if want != got or told != told_quick or plain.phase != quick.phase:
			var part := "events"
			for i in range(want.size()):
				if want[i] != got[i]:
					part = ["dice", "id counter", "battle record", "ships"][i]
					break
			_check(false, "%s: %s differ at step %d, round %d" % [name, part, steps, quick.R.B["round"]])
			return
	_check(enemy_turns >= 10, "%s: %d activations (%d enemy) match with and without lookups" % [name, steps, enemy_turns])


# ---------------- 2. a board that changes ----------------
## Every board hex, as sight and a ship's reach see it now, against the plain text-keyed rules.
func _sees_board(r: Rules, u: Dictionary, from: Dictionary) -> bool:
	var plain := {}
	var hexes := r.boardHexes()
	for h: Dictionary in hexes:
		plain[r.hkey(h.q, h.r)] = [r._los_raw(from, h), r._los_raw(h, from), r.B["terrain"].get(r.hkey(h.q, h.r))]
	OS.set_environment(NO_MEMO, "1")
	var reach := _ends(r.computeReach(u, true))
	OS.set_environment(NO_MEMO, "")
	r.eval_begin()
	var same := _ends(r.computeReach(u, true)) == reach
	for h: Dictionary in hexes:
		var want: Array = plain[r.hkey(h.q, h.r)]
		if r.los(from, h) != want[0] or r.los(h, from) != want[1] or r.terr(h.q, h.r) != want[2]:
			same = false
	r.eval_end()
	return same


func _ends(reach: Dictionary) -> Array:
	return reach.states.map(func(s: Dictionary) -> Array: return [s.q, s.r, s.f, s.t, s.cost, s.move_hexes])


func _terrain_changes() -> void:
	var r: Rules = _skirmish("hullbreakers", ["c_reaver"]).R
	var u: Dictionary = r.caps("enemy")[0]
	var p: Dictionary = r.caps("player")[0]
	r.B["terrain"].clear()
	u.merge({"q": 6.0, "r": 8.0, "facing": 0, "mp": 4, "turnsLeft": 2}, true)
	p.merge({"q": 12.0, "r": 8.0, "facing": 3}, true)
	var key := r.hkey(9, 8)
	_check(_sees_board(r, u, u) and r.los(u, p), "an open board has a clear lane")
	r.B["terrain"][key] = "rock"
	_check(_sees_board(r, u, u) and not _window_los(r, u, p), "a rock laid in the lane blocks sight and movement in the next window")
	r.B["terrain"][key] = "storm"
	_check(_sees_board(r, u, u) and _window_los(r, u, p), "the same hex changed to a storm, with as many hexes of terrain as before, opens the lane")
	var elsewhere := r.hkey(9, 12)
	r.B["terrain"].erase(key)
	r.B["terrain"][elsewhere] = "rock"
	_check(_sees_board(r, u, u) and _window_los(r, u, p), "a rock that moves out of the lane, the count unchanged, opens it")
	r.B = r.B.duplicate(true)
	r.B["terrain"] = {key: "hulk"}
	u = r.caps("enemy")[0]
	p = r.caps("player")[0]
	_check(_sees_board(r, u, u) and not _window_los(r, u, p), "a copied battle with another board, as a planned turn uses, is read afresh")
	r.B["terrain"].clear()
	_check(_window_los(r, u, p), "the lane is clear before the wreck")
	r._layDeathWreck({"id": "x4307", "name": "Test hull", "cls": "Dreadnought", "q": 9.0, "r": 8.0, "facing": 1})
	_check(r.B["terrain"].get(key) == "hulk" and r.B["terrain"].size() == 2 and _sees_board(r, u, u) and not _window_los(r, u, p),
		"a two-hex ship's death wreck blocks both of its hexes at once")


func _window_los(r: Rules, a: Dictionary, b: Dictionary) -> bool:
	r.eval_begin()
	var clear := r.los(a, b)
	r.eval_end()
	return clear


## A packed hex holds -512 to 511 on each axis. Past that, a key would land on some other hex: (0, 1032) on (1, 8).
func _far_keys() -> void:
	var r: Rules = _skirmish("hullbreakers", ["c_reaver"]).R
	var u: Dictionary = r.caps("enemy")[0]
	var p: Dictionary = r.caps("player")[0]
	u.merge({"q": -2.0, "r": 8.0, "facing": 0, "mp": 4, "turnsLeft": 2}, true)
	p.merge({"q": 4.0, "r": 8.0, "facing": 3}, true)
	r.B["terrain"] = {}
	r.SOLID = null
	for key: String in ["0,1032", "2,-1016", "1536,8", "-1023,8", "512,8", "-513,520", "1,512", "2,-513"]:
		r.B["terrain"] = {key: "rock"}
		_check(_sees_board(r, u, u) and _window_los(r, u, p) and r.B["terrain"] == {key: "rock"}, "terrain at %s stays off the board" % key)
		r.B["terrain"] = {}
		r.SOLID = {key: true}
		_check(_sees_board(r, u, u) and _window_los(r, u, p) and r.SOLID == {key: true}, "a set piece at %s stays off the board" % key)
		r.SOLID = null
	r.B["terrain"] = {"0,1032": "rock", "1,8": "rock"}
	_check(_sees_board(r, u, u) and not _window_los(r, u, p), "beside a far key, a real rock in the lane still blocks it")
	r.B["terrain"] = {"511,511": "rock", "-512,-512": "hulk"}
	r.eval_begin()
	_check(r.terr(511, 511) == "rock" and r.terr(-512, -512) == "hulk", "the outermost packed hexes are still read")
	r.eval_end()


## Tests empty _tc after editing terrain. Inside a scoring window that reads the board again at once.
func _reset_inside_window() -> void:
	var r: Rules = _skirmish("hullbreakers", ["c_reaver"]).R
	var u: Dictionary = r.caps("enemy")[0]
	var p: Dictionary = r.caps("player")[0]
	u.merge({"q": 6.0, "r": 8.0, "facing": 0}, true)
	p.merge({"q": 12.0, "r": 8.0, "facing": 3}, true)
	r.B["terrain"] = {r.hkey(8, 8): "storm"}
	r.eval_begin()
	var before: bool = r.terr(8, 8) == "storm" and r.los(u, p)
	r._tc = {}
	_check(before and r.terr(8, 8) == "storm" and r.los(u, p), "emptying _tc inside a window keeps the terrain that is there")
	r.B["terrain"][r.hkey(9, 8)] = "rock"
	r._tc = {}
	_check(r.terr(9, 8) == "rock" and not r.los(u, p), "and picks up terrain laid since the window opened")
	r.eval_end()
	_check(r.terr(9, 8) == "rock" and not _window_los(r, u, p), "the next window agrees")


# ---------------- 3. set pieces and saves ----------------
func _set_pieces() -> void:
	var r: Rules = _skirmish("hullbreakers", ["c_reaver"]).R
	var u: Dictionary = r.caps("enemy")[0]
	var p: Dictionary = r.caps("player")[0]
	r.B["terrain"].clear()
	u.merge({"q": 6.0, "r": 8.0, "facing": 0}, true)
	p.merge({"q": 12.0, "r": 8.0, "facing": 3}, true)
	r.SOLID = null
	_check(_window_los(r, u, p), "no set pieces, a clear lane")
	r.SOLID = {"9,8": true}
	_check(not _window_los(r, u, p) and _sees_board(r, u, u), "a set piece in SOLID blocks the lane")
	r.SOLID.erase("9,8")
	r.SOLID["9,12"] = true
	_check(_window_los(r, u, p) and _sees_board(r, u, u), "SOLID edited in place is read afresh")
	r.aiUnit(u)
	_check(r.SOLID == {"9,12": true}, "an enemy turn leaves SOLID and its text keys as they were")


func _saved_round() -> void:
	var battle: Dictionary = BATTLES["two-hex Tomb-ark (Eclipse, nova)"][0]
	var api := _battle(battle)
	api.round_saves = true
	var steps := 0
	while _live(api, 2) and api.round_snap_round < 2 and steps < 200:
		steps += 1
		_step(api)
	var saved := api.take_round_snapshot()
	var solid = api.R.SOLID
	_check(solid is Dictionary and not solid.is_empty() and solid.keys().all(func(k) -> bool: return k is String and k == api.R.hkey(k.get_slice(",", 0), k.get_slice(",", 1))),
		"the station's hexes are kept in SOLID under text keys")
	var again := API.new()
	again.load_rules()
	var error: String = again.restore_round(saved.bytes, saved.size, saved.fp) if not saved.is_empty() else "no round was saved"
	_check(error == "" and again.R.SOLID == solid, "a saved round restores with SOLID unchanged" + (": " + error if error != "" else ""))
	again.take_events()
	var same := error == ""
	for i in range(12):
		if not same or not _live(api, 9): break
		same = _step(api) == _step(again) and _state(api.R) == _state(again.R)
	_check(same, "the restored round plays on exactly as the battle it came from")


# ---------------- 4. two-hex distance and sight ----------------
func _two_hex_geometry() -> void:
	var api := _battle(BATTLES["two-hex Tomb-ark (Eclipse, nova)"][0])
	var r: Rules = api.R
	var pick := RandomNumberGenerator.new()
	pick.seed = 4307
	var hexes := r.boardHexes()
	for i in range(40):   # a broken board, so many lines pass close to a corner
		var h: Dictionary = hexes[pick.randi_range(0, hexes.size() - 1)]
		r.B["terrain"][r.hkey(h.q, h.r)] = "rock"
	var far := true
	var sight := true
	r.eval_begin()
	for i in range(1500):
		var pair := []
		for k in range(2):
			var h: Dictionary = hexes[pick.randi_range(0, hexes.size() - 1)]
			pair.append({"q": h.q, "r": h.r, "facing": pick.randi_range(0, 5), "cls": ["Dreadnought", "Cruiser"][pick.randi_range(0, 1)]})
		var a: Dictionary = pair[0]
		var b: Dictionary = pair[1]
		var nearest := INF
		var clear := false
		var back := false
		for x: Dictionary in r.footOf(a):
			for y: Dictionary in r.footOf(b):
				nearest = minf(nearest, r._hd(x.q, x.r, y.q, y.r))
				clear = clear or r._los_raw(x, y)
				back = back or r._los_raw(y, x)
		far = far and r.hdist(a, b) == nearest
		# Each way is asked twice, so the second answer comes from memory, after the other way was stored.
		sight = sight and r.los(a, b) == clear and r.los(b, a) == back and r.los(a, b) == clear and r.los(b, a) == back
	r.eval_end()
	_check(far, "distance is the nearest pair of footprint hexes on 1500 pairs")
	_check(sight, "sight is any footprint hex seeing any other on 1500 pairs, each way")


# ---------------- 5. one search for Overburn and the move ----------------
func _overburn_reach() -> void:
	var r: Rules = _skirmish("hullbreakers", ["c_reaver", "c_reaver"]).R
	var u: Dictionary = r.caps("enemy")[0]
	var other: Dictionary = r.caps("enemy")[1]
	r.B["terrain"] = {r.hkey(8, 8): "rock", r.hkey(9, 9): "hulk", r.hkey(7, 6): "storm"}
	u.merge({"q": 6.0, "r": 8.0, "facing": 0, "mp": 4, "turnsLeft": 2}, true)
	other.merge({"q": 7.0, "r": 8.0, "facing": 0}, true)
	r.caps("player")[0].merge({"q": 14.0, "r": 8.0, "facing": 3}, true)
	var burn = r._burn_reach(u)
	_check(burn is Dictionary and burn.states.any(func(s: Dictionary) -> bool: return s.cost > 4), "the shared search looks past normal movement")
	_check(_routes(r, r._ai_move_reach(u)) == _routes(r, r.computeReach(u, true, true)), "without the burn, the shared search holds the normal reach, in order, with its routes")
	r._burn_reach(u)
	u.mp += r.BURN_MP
	_check(_routes(r, r._ai_move_reach(u)) == _routes(r, r.computeReach(u, true, true)), "with the burn, it holds the boosted reach")
	u.mp -= r.BURN_MP
	r._burn_reach(u)
	other.q = 6.0
	other.r = 9.0
	_check(_routes(r, r._ai_move_reach(u)) == _routes(r, r.computeReach(u, true, true)), "a ship that moved in between makes it search again")
	r._burn_reach(u)
	r.B["terrain"][r.hkey(7, 8)] = "rock"
	_check(_routes(r, r._ai_move_reach(u)) == _routes(r, r.computeReach(u, true, true)), "a wreck laid in between makes it search again")
	u.mp = 1
	_check(r._burn_reach(u) == null, "a ship with less movement than a slip costs keeps its own searches")


func _routes(r: Rules, reach: Dictionary) -> Array:
	return reach.states.map(func(s: Dictionary) -> String: return JSM.canon(r.resolveReachRoute(reach, s.duplicate()), "s", {"route_index": 1}))
