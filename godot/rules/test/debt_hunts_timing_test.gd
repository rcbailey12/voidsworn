# Issue 4743. The Debt Hunts, as its card reads: in the salvo round, a ship that starts its activation closer to its target than any
# other friendly ship treats side hits on that target as rear hits. 400 seeded boards, half of them in Classic order.
#   godot --headless --path godot --script res://rules/test/debt_hunts_timing_test.gd [-- --board=17]
# The expected answer is worked out here from the card: a photo of where every ship stood when the activation started, and this
# file's own count of the hexes between them. It never asks the rules who hunts whom, or how far apart two ships are.
#   friend   a friend moves closer first          leave   the ship moves away before it fires
#   undo     its first move is taken back and another ship goes first (then it moves again, or passes)
#   kill     a friend falls during the activation  late    the Command comes after the ship's first order
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const KEY := "malek:A:2:0"
const BOARDS := 400
const CASES := ["friend", "leave", "undo", "kill", "late"]
var api = API.new()
var R
var dice := RandomNumberGenerator.new()
var began := {}   # ship id -> the photo of the board when its activation started
var starts := {}  # the packed start of each kind of battle
var seen := {}    # what the boards really did, for the floors
var at := ""
var bad := 0

func _init() -> void:
	GUARD.arm(self, "debt_hunts_timing_test", 240)
	var err: String = api.load_rules()
	if err != "":
		printerr(err); quit(2); return
	R = api.R; api.set_ai_level("standard")
	var one := -1
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--board="): one = int(arg.get_slice("=", 1))
	var from := Time.get_ticks_msec(); var played := 0
	for n in BOARDS:
		if one < 0 or n == one: play(n); played += 1
	if one < 0:
		check_untrained(); check_old_note(); check_floors()
	print("Issue 4743 The Debt Hunts: %d boards, %d FAIL, %.1f s" % [played, bad, (Time.get_ticks_msec() - from) / 1000.0])
	print(seen)
	quit(1 if bad else 0)

func want(ok: bool, msg: String) -> void:
	if ok: return
	bad += 1
	if bad <= 12: printerr("FAIL  ", at, ": ", msg)

func count(what: String, n := 1) -> void: seen[what] = int(seen.get(what, 0)) + n

# ---------------- the card ----------------
func hexes(u, q, r, f) -> Array:   # a top-tier hull also covers the hex ahead of its stern
	var out := [Vector2i(int(q), int(r))]
	if u["cls"] == "Dreadnought": out.append(out[0] + [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, -1)][posmod(int(f), 6)])
	return out

func gap(a: Array, b: Array) -> int:   # between the nearest hexes
	var best := 999
	for x in a:
		for y in b:
			var d: Vector2i = x - y
			best = mini(best, maxi(maxi(absi(d.x), absi(d.y)), absi(d.x + d.y)))
	return best

func photo() -> Dictionary:   # ship id -> [side, hexes]. Wings are not ships.
	var out := {}
	for u in R.B["units"]:
		if not u.get("isSq") and not u.get("dead"): out[u["id"]] = [u["side"], hexes(u, u["q"], u["r"], u["facing"])]
	return out

func hunted(id: String, board: Dictionary) -> Array:
	var out := []
	for t in board:
		if board[t][0] != "enemy": continue
		var mine := gap(board[id][1], board[t][1]); var rival := 999
		for v in board:
			if board[v][0] == "player" and v != id: rival = mini(rival, gap(board[v][1], board[t][1]))
		if mine < rival: out.append(t)
		if mine == rival: count("ties")
	return out

# ---------------- the questions ----------------
func salvo() -> bool:
	var c = R.B.get("cmd")
	return c != null and c["id"] == "hunt" and c["round"] == R.B["round"]

# Every ship and wing against every enemy ship and wing, from where it stands and from a few places it could plan to go.
func ask(when: String) -> void:
	var now := photo(); var units: Array = R.B["units"].filter(func(x): return not x.get("dead")); var planner: String = R.caps("player")[dice.randi() % R.caps("player").size()]["id"]
	for u in units:
		var prey := []
		if u["side"] == "player" and not u.get("isSq"):
			prey = hunted(u["id"], began.get(u["id"], now))
			if began.has(u["id"]) and prey != hunted(u["id"], now): count("%s: the start and now differ" % at.get_slice(",", 1))
			if prey.size() > 1: count("two prey at once")
		var poses := [u]
		if u["id"] == planner and api.phase == "player":
			var states: Array = api.reach(u["id"])
			for i in mini(6, states.size()): poses.append(R.stateView(u, states[dice.randi() % states.size()]))
		for t in units:
			if t["side"] == u["side"]: continue
			for quad in 4:
				var rear: bool = quad == 2 or (quad != 0 and salvo() and t["id"] in prey)
				for k in poses.size():
					if R.treeIsRear(poses[k], t, quad) != rear:
						want(false, "%s, %s on %s, side %d%s: want rear %s. It started %s" % [when, u["id"], t["id"], quad, " from a planned hex" if k else "", rear, "from " + str(began[u["id"]][u["id"]][1]) if began.has(u["id"]) else "nothing yet"])
						return
	# An enemy weighing a move asks about the place it would stand. A ship that has not started yet would start with it there.
	var e = R.caps("enemy")[0]; var u = api.unit(planner); var to: Vector2i = now[planner][1][0] + Vector2i(dice.randi_range(-4, 4), dice.randi_range(-4, 4))
	var moved := now.duplicate(); moved[e["id"]] = ["enemy", hexes(e, to.x, to.y, e["facing"])]
	var there: bool = salvo() and e["id"] in hunted(planner, began.get(planner, moved))
	if there != (salvo() and e["id"] in hunted(planner, began.get(planner, now))): count("the enemy's move changes the answer")
	for quad in [1, 3]: want(R.treeIsRear(u, e.merged({"q": to.x, "r": to.y}, true), quad) == there, "%s, %s on %s if it stood at %s: want rear %s" % [when, planner, e["id"], to, there])

# Turn a one-hex target so the shot from there strikes its flank, look at the forecast, then fire for real.
func flank(u, t, pose) -> void:
	if t["cls"] == "Dreadnought": return   # turning it would move its bow
	for f in 6:
		t["facing"] = f
		if R.shieldQuad(t, pose) in [1, 3]: return

func shoot(u, t, forecast: Dictionary, when: String) -> void:
	var gun = u["weapons"][0]; gun["fired"] = false; gun["cdLeft"] = 0
	var quad: int = R.shieldQuad(t, u); var hunts: bool = salvo() and t["id"] in hunted(u["id"], began[u["id"]])
	want(forecast["quad"] == quad and forecast["rear"] == (quad == 2 or (quad != 0 and hunts)), "%s, the forecast %s of side %d is wrong" % [when, forecast, quad])
	var told := int(R.B["treeStats"].get(KEY, 0))
	if not api.fire(u["id"], 0, t["id"]):
		want(false, when + ", the gun did not fire"); return
	var landed := int(R.B["treeStats"].get(KEY, 0)) - told
	want(landed == int(quad in [1, 3] and hunts), "%s, the shot on side %d of %s counted as rear %d times" % [when, quad, t["id"], landed])
	if quad in [1, 3]: count("flank shots on prey" if hunts else "flank shots on others")

# ---------------- the boards ----------------
func setup(n: int, skill := KEY) -> void:
	dice.seed = 4743000 + n; began = {}
	var spec := {"seed": 7, "admiral": "malek", "fac_player": "sunward", "fleet": ["penitent", "ascendant" if n % 3 else "harrow", "warden"],
		"fac": "hullbreakers", "enemies": ["c_raider", "c_reaver", "ascendant" if n % 4 < 2 else "c_raider"], "obj": "rout", "shape": "open", "map": "open",
		"dep": "line", "kind": "battle", "sector": 1, "alt": n % 2 == 0}
	var start: Dictionary = starts.get(spec, {})
	if start.is_empty() or api.restore_round(start["bytes"], start["size"], start["fp"]) != "":
		api.round_saves = true; api.new_battle_scenario(spec); starts[spec] = api.take_round_snapshot(); count("battles built")
	api.set_undo(true); api.human_handoff = true   # only an order to end hands over
	var B: Dictionary = R.B; B["terrain"] = {}; R._tc = {}; B["treeStats"] = {}
	B["tree"] = [R.TREE_FX[skill].merged({"key": skill})]
	var board: Array = R.boardHexes().map(func(h): return Vector2i(int(h.q), int(h.r))); var taken := {}
	for u in R.caps("player") + R.caps("enemy"):
		while true:
			var h: Vector2i = board[dice.randi() % board.size()]; var f := dice.randi() % 6; var feet := hexes(u, h.x, h.y, f)
			if feet.any(func(x): return taken.has(x) or not x in board): continue
			for x in feet: taken[x] = 1
			u.merge({"q": h.x, "r": h.y, "facing": f, "hp": 9999.0, "maxHp": 9999.0, "shp": 0, "shMax": 0, "sh": [0, 0, 0, 0], "sec": null, "weapons": []}, true); break
		if u["side"] == "player":
			var gun: Dictionary = R.mkWeapon("autocannon", "T", {})
			gun.merge({"fired": false, "cdLeft": 0, "off": 0, "shots": 1, "acc": 999, "r": 40, "opt": 40}, true); u["weapons"] = [gun]
	for pair in [["player", "enemy"], ["enemy", "player"]]:   # a wing of each side beside a ship of the other, closer than any ship
		var by = R.caps(pair[1])[dice.randi() % 3]; var free := board.filter(func(h): return not taken.has(h) and gap([h], hexes(by, by["q"], by["r"], by["facing"])) == 1)
		if free.is_empty(): continue
		var h: Vector2i = free[dice.randi() % free.size()]; taken[h] = 1
		R.makeWing(R.caps(pair[0])[0], {"q": h.x, "r": h.y}, "fighter").merge({"hp": 999.0, "maxHp": 999.0}, true)
	R.treeRoundStart()   # the round starts from here

func begin(u) -> void:   # call before each order: only the first one starts the activation
	if not began.has(u["id"]): began[u["id"]] = photo()

func enemy_turn() -> void:
	var guard := 0
	while api.phase == "enemy" and guard < 40: api.step(); guard += 1

func pose_near(u, t, near: bool) -> Variant:   # the place it can reach that is nearest to t, or furthest from it
	var spot := hexes(t, t["q"], t["r"], t["facing"]); var best = null; var score := 0
	for s in api.reach(u["id"]):
		if s.path.is_empty(): continue
		var d := gap(hexes(u, s.q, s.r, s.f), spot) * (-1 if near else 1)
		if best == null or d > score: best = s; score = d
	return best

func go(u, t, near: bool, when: String) -> bool:
	var to = pose_near(u, t, near)
	if to == null: return false
	begin(u)
	var ok: bool = api.move(u["id"], to)
	want(ok, "%s, %s could not move" % [when, u["id"]])
	return ok

func play(n: int) -> void:
	setup(n)
	var alt := n % 2 == 0; var case: String = CASES[int(n / 2.0) % CASES.size()]
	at = "board %d,%s in %s" % [n, " " + case, "Alternating" if alt else "Classic"]
	var ships: Array = R.caps("player"); var first := dice.randi() % 3
	ships = ships.slice(first) + ships.slice(0, first)
	var now := photo(); var u = ships[0]
	for x in ships:
		if not hunted(x["id"], now).is_empty(): u = x; break
	var prey := hunted(u["id"], now); var t = api.unit(prey[0]) if not prey.is_empty() else R.caps("enemy")[0]
	var friends: Array = ships.filter(func(x): return x["id"] != u["id"]); var friend = friends[0]
	if case != "late": want(api.command(), "the Command was refused")
	ask("at the start")
	if case == "undo":
		if not go(u, t, false, "before the undo"): return
		ask("after its first move")
		want(api.undo(u["id"]), "the undo was refused")
		if alt: began.erase(u["id"])   # Classic has no activation to take back: the first order of the round stands
		ask("after the undo")
	if case in ["friend", "undo"]:
		if go(friend, t, true, "the friend's move"):
			ask("after a friend moved closer")
			if alt: api.end_activation(); enemy_turn()
		ask("before the ship's own turn")
		if case == "undo" and alt and n % 4 == 0:   # a pass is a whole activation
			begin(u); api.end_activation(u["id"]); count("passes after an undo"); ask("after a pass")
			enemy_turn(); return
	var to = pose_near(u, t, case != "leave")
	if to == null or R.jt(u.get("dead")): return
	var target = t; now = photo()
	if n % 20 > 9:   # half the time it fires at a ship it does not hunt, if there is one
		for x in R.caps("enemy"):
			if x["cls"] != "Dreadnought" and not x["id"] in hunted(u["id"], began.get(u["id"], now)): target = x
	flank(u, target, R.stateView(u, to))
	var forecast: Dictionary = api.forecast_at(u["id"], target["id"], to)   # asked before the first order
	begin(u)
	want(api.move(u["id"], to), "the ship could not move"); ask("after its move")
	if case == "kill":
		var fallen = friends.filter(func(x): return not R.jt(x.get("pflag")))[0]
		R.killUnit(fallen, t); R.flush_deferred(); want(R.jt(fallen.get("dead")), "the friend did not fall"); ask("after a friend fell")
	if case == "late":
		want(api.command(), "the Command was refused"); ask("after the late Command")
		forecast["rear"] = R.treeIsRear(u, target, forecast["quad"])
	if not R.jt(R.B.get("over")): shoot(u, target, forecast, "from the planned place")
	ask("after the shot")
	if n % 16 < 2 and not R.jt(R.B.get("over")): next_round(u, t, alt)

func next_round(u, t, alt: bool) -> void:   # the note is for one round
	var round_n: int = R.B["round"]; var guard := 0
	while R.B["round"] == round_n and api.phase != "over" and guard < 20:
		guard += 1
		if api.phase == "enemy": enemy_turn()
		elif not alt: api.end_turn()
		elif R.B.get("activeUnit") != null: api.end_activation()
		else: api.end_activation(R.caps("player").filter(func(x): return not R.jt(x.get("activated")))[0]["id"])
	if api.phase != "player": return
	began = {}; R.B["cmd"]["round"] = R.B["round"]; count("second rounds")
	ask("in the next round")
	if go(u, t, false, "the next round"): ask("after a move in the next round")

# A battle without the skill keeps its empty note, so its saved record never changes.
func check_untrained() -> void:
	at = "without the skill"
	for n in 4:
		setup(n, "malek:A:1:1"); api.command()
		var u = R.caps("player")[0]
		want(go(u, R.caps("enemy")[0], true, "a move"), "nothing moved")
		for x in R.caps("player"): want(x.has("treePreyRear") and x["treePreyRear"] == null, "%s carries a note %s" % [x["id"], x.get("treePreyRear")])
		for t in R.caps("enemy"): want(not R.treeIsRear(u, t, 1) and not R.treeIsRear(u, t, 3), "a side hit counts as rear")

# Three notes that must count for nothing: one from an older build (a single enemy id), last round's, and one on an enemy ship.
func check_old_note() -> void:
	for n in 40:
		setup(n); api.command(); at = "board %d with a note that must not count" % n
		var foes: Array = R.caps("enemy").map(func(x): return x["id"]); var u = R.caps("player")[n % 3]
		for x in R.caps("player"): x["treePreyRear"] = foes[0] if n % 4 < 2 else {"r": R.B["round"] - 1, "ids": foes}
		for x in R.caps("enemy"): x.merge({"treePreyRear": {"r": R.B["round"], "ids": R.caps("player").map(func(y): return y["id"])}, "activated": true}, true)
		ask("at the start")
		if go(u, R.caps("enemy")[0], false, "an order"): ask("after an order")

func check_floors() -> void:
	at = "floors"
	var floors := {"ties": 500, "two prey at once": 500, "flank shots on prey": 80, "flank shots on others": 80, "passes after an undo": 15, "second rounds": 30, "the enemy's move changes the answer": 30}
	for case in CASES:
		for order in ["Alternating", "Classic"]: floors[" %s in %s: the start and now differ" % [case, order]] = 10
	for what in floors: want(int(seen.get(what, 0)) >= floors[what], "%s: %d, want %d or more" % [what, seen.get(what, 0), floors[what]])
