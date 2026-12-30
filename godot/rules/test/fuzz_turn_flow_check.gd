# Issue 4696 (Burn 6, step 3), fuzz suite 3: the public battle API, called the way a confused player and a buggy screen would call it.
# Orders for dead ships, enemy ships and wings, in every phase, twice, with old answers. The turn must keep moving and a refusal must do nothing.
#   godot --headless --path godot --script res://rules/test/fuzz_turn_flow_check.gd
# A failure prints the seed, the law, the shortest line that still breaks it and the command that replays that line alone.
# Fixed seeds and fixed counts. The floors at the end fail the run if the lines stop doing what they are meant to test.
#   T1  phases          player, enemy or over, and never halted. Your phase ends with an end, a brace, a death or a ship with nothing left. Nothing leaves over
#   T2  refusals        a call that returns false changes nothing. The ship may still become the active one, as battle_api.gd says
#   T3  someone can act in your phase of an Alternating battle a living ship is active or waits for its turn. In Classic you can always end the turn
#   T4  a way on        ending every ship and stepping always brings the next round or the end. A fleet with no room to come back has 9 rounds
#   T5  one turn each   a ship starts one turn in a round, no round ends while one of yours waits, and a wreck starts none and uses nothing up
#   T6  undo            is taken when it is allowed and only then, never after a shot, ram, ability, brace or Command. It puts back the battle from before
#   T7  prompts         have options, each once. One of them is always taken, as itself, and anything else never is
#   T8  one ending      is reported once, and no order is taken after it
#   T9  modes           Classic never marks your ships as done, and each mode ignores the other's way to end
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const GUARD := preload("res://tools/ci/check_guard.gd")
const KIT := preload("res://tools/ci/fuzz_kit.gd")
const BATTLES := 36   # even seeds are Alternating, odd ones Classic
const STEPS := 100
const ORDERS := [["move", 19], ["rotate", 10], ["fire", 8], ["ability", 5], ["brace", 2], ["ram", 2], ["stance", 2], ["wing", 3], ["undo", 28], ["command", 18], ["answer", 22],
	["role", 12], ["end", 14], ["wrongend", 3], ["step", 16], ["kill", 4], ["fell", 14], ["way", 1]]
const OPENING := [["move", 3], ["rotate", 3], ["fire", 1], ["undo", 2]]   # orders before the only ship on the board falls
const SPENDS := ["fire", "ram", "kill", "ability", "brace"]   # after one of these, or a Command, no move can be taken back
const EMPTY_ROUNDS := 9   # one more than MAX_EMPTY_ROUNDS in battle_api.gd, written out so that raising it there fails here
# Admirals with a skill that asks yes or no before the Command, the four that give each ship a role, and those who hold a ship in reserve.
const MAY := [["vex", ["A:0:1", "A:2:1"]], ["malek", ["A:0:1"]], ["ashgrove", ["A:1:1"]], ["reyes", ["A:1:0"]], ["thale", ["A:0:1"]], ["khepra", ["A:0:0"]], ["vesh", ["A:0:0", "A:1:0"]], ["mending", ["A:0:0"]]]
const ROLES := ["matriarch", "razormaw", "mending", "voice"]
const HOLDERS := ["vex", "malek", "ashgrove", "thale", "matriarch", "razormaw", "mending", "voice"]

var K
var R:   # the kit loads fresh rules after an error
	get: return K.R
var api:
	get: return K.api
var B: Dictionary:
	get: return K.B
var alt: bool:
	get: return api._alt
var bad := 0
var _seed_offset: int = 0
var trail := []   # your last moves and turns, as [ship id, the print from before it]
var turns := {}   # ship id -> the turns it started this round
var fallen := {}   # ship id -> true while it is a wreck
var ends := 0   # how often the ending was reported
var empty := 0   # rounds that began with none of your ships on the board
var old_opts := {}   # every answer a prompt has offered. A screen can still hold two from the battle before
var old_goal := {}   # the last place a ship was sent to

func _init() -> void:
	GUARD.arm(self, "fuzz_turn_flow_check")
	var started := Time.get_ticks_msec()
	K = KIT.new("fuzz_turn_flow", "res://rules/test/fuzz_turn_flow_check.gd"); var err: String = K.load_rules()
	if err != "":
		printerr(err); quit(2); return
	var one: Dictionary = KIT.options()
	if one.has("case"):
		var said: String = K.run(func(ops: Array) -> String: return play(one["case"], int(one.get("seed", 0)), ops), KIT.unpack(one.get("ops", "")))
		print("clean: this line breaks no law" if said == "" else "BROKEN " + said)
		K.close(); quit(1 if said != "" else 0); return
	_seed_offset = KIT.seed_offset(one)
	if _seed_offset > 0: print("seed_offset=%d" % _seed_offset)
	section("each law names the one bad state that breaks it, and a seed always plays the same", c_laws)
	section("%d battles of %d calls, Alternating and Classic" % [BATTLES, STEPS], c_battles)
	section("%d fleets whose reserve has no room to come back" % HOLDERS.size(), c_blocked)
	print("Issue 4696 turn flow fuzz: %d FAIL, %.1f s" % [bad, (Time.get_ticks_msec() - started) / 1000.0])
	K.close(); quit(1 if bad > 0 else 0)

func section(what: String, test: Callable) -> void:
	var from := Time.get_ticks_msec(); K.seen = {}; K.fails = {}
	var said: String = test.call()
	if not K.fails.is_empty(): said = "lines that broke each law: %s. %s" % [K.fails, said]
	if said == "": print("ok    %s (%.1f s)" % [what, (Time.get_ticks_msec() - from) / 1000.0])
	else: bad += 1; printerr("FAIL  ", what, ": ", said)

# ---------------- the battles ----------------
func start(case: String, seed_n: int) -> void:
	var spec: Dictionary = K.battle(seed_n); var dice := RandomNumberGenerator.new(); dice.seed = seed_n
	var asks := seed_n % 8 in [0, 5] or seed_n % 12 in [3, 10]   # these admirals have questions, so their enemies hold out longer
	spec.merge({"alt": seed_n % 2 == 0, "undo": true, "enemies": K.hulls(spec["fac"], 5 - 2 * (seed_n % 2), dice), "fleet": spec["fleet"].slice(0, 3)}, true)
	if case == "blocked":
		captain(spec, HOLDERS[seed_n], ["B:0:1"], 2, dice)
		if seed_n > 3: spec["fleet"] = ["b_razor", "b_brood"]   # the Chorus only hold back a carrier
	elif seed_n % 8 in [0, 5]: captain(spec, MAY[seed_n / 4 % 8][0], MAY[seed_n / 4 % 8][1], 3, dice)
	elif asks: captain(spec, ROLES[seed_n / 4 % 4], ["B:0:0", "C:0:0"], 3, dice)
	K.deal(spec, true); api.human_handoff = seed_n % 3 == 0 or case == "blocked"
	for e in K.E: e.merge({"weapons": [], "speed": 0, "mp": 0, "hp": ceilf(e["maxHp"] * (1.0 if asks else 0.1))}, true)   # they take their turns and hurt nobody
	trail = []; turns = {}; fallen = {}; ends = 0; empty = 0; old_opts = {"yes": true, "keep": true}; old_goal = {"q": 0, "r": 0, "f": 0, "cost": 0}

func captain(spec: Dictionary, id: String, slots: Array, ships: int, dice: RandomNumberGenerator) -> void:   # this admiral, with these skills in their tiers
	var tiers := slots.map(func(s): return s.left(4)); spec["admiral"] = id; spec["fleet"] = K.hulls(R.ADMIRALS[id]["fac"], ships, dice)
	spec["lineage"].merge({"id": id, "picks": spec["lineage"]["picks"].filter(func(s): return not s.left(4) in tiers) + slots}, true)

func play(case: String, seed_n: int, ops: Array) -> String:
	start(case, seed_n)
	for op in ops:
		var said := step(op)
		if said != "": return said
	return way_on()

func c_battles() -> String:
	var stride: int = _seed_offset * 48
	for seed_n in BATTLES:
		var eff: int = seed_n + stride
		K.hunt("battle", eff, KIT.line(eff + 200, ORDERS, STEPS), func(line: Array) -> String: return play("battle", eff, line))
	var floor_rows: Dictionary = {"refused calls": 300, "prompts": 60, "stale answers": 40, "made-up answers": 20, "moves taken back": 40, "Classic turns": 60, "battles that ended": 12, "deaths of the acting ship": 30, "enemies that died while queued": 10,
		"turns of a wreck with others behind it": 5, "Commands": 60, "late orders": 150, "calls for the other mode": 40, "orders after which nothing can be taken back": 200, "ships that ended with nothing left": 5,
		"undos that were not allowed": 200, "may answers, taken": 20, "may answers, not offered": 15, "role answers, taken": 12, "role answers, not offered": 4, "rolechange answers, taken": 5}
	if _seed_offset != 0:
		var note: String = K.floors(floor_rows)
		print("info  fuzz_turn_flow seed_offset=%d coverage (%s)" % [_seed_offset, "all default floors met" if note == "" else "below default floors: " + note])
		return ""
	return K.floors(floor_rows)

func c_blocked() -> String:
	for seed_n in HOLDERS.size(): K.hunt("blocked", seed_n, KIT.line(seed_n + 300, OPENING, 3) + [["starve", seed_n, 0]], func(line: Array) -> String: return play("blocked", seed_n, line))
	return K.floors({"fleets with no room to come back": HOLDERS.size(), "battles that ended": HOLDERS.size()})

# ---------------- one step ----------------
func step(op: Array) -> String:
	var kind: String = op[0]; var a: int = op[1]; var b: int = op[2]
	if kind == "way": return way_on()
	if kind == "starve": return starve(a)
	if api.phase == "enemy" and kind != "fell" and a % 3 > 0: kind = "step"   # or most of a line would be spent waiting there
	var id := set_up(kind, a, b); var said := reply(a, b) if kind == "answer" else ""
	if kind == "undo" and not trail.is_empty() and a % 5 > 0: id = trail[-1][0]
	var was := look(kind, id, said); var events := []; var answer = order(kind, id, a, b, said, events)
	return laws(was, answer, events + api.take_events())

func ready_ships() -> Array:   # yours that can take an order now
	return [B["activeUnit"]] if B.get("activeUnit") != null else api._pendingP()

# Mostly a ship that can take an order. One time in five it is any ship at all: dead, theirs, a wing, or one that has had its turn.
# Reserves are left out, because view() never shows the screen a ship that is off the board.
func who(n: int) -> String:
	var ships := ready_ships()
	return any_ship(n / 5) if n % 5 == 0 or ships.is_empty() else KIT.pick(ships, n / 5)["id"]

func any_ship(n: int) -> String: return KIT.pick(B["units"].filter(func(u): return not R.jt(u.get("treeOff"))), n)["id"]

func set_up(kind: String, a: int, b: int) -> String:   # returns the ship that gets the order. The board changes here, before the laws look
	if api.phase == "player" and api.ask().is_empty() and (trail.is_empty() or a % 4 == 0):
		if kind == "command": B["cmdUsed"] = false; B.erase("treeMay")   # it is ready again, and so are its questions
		if kind == "role":   # and every ship can be asked again
			B.erase("treeRoleAsked")
			for x in K.P: x.erase("treeRoleChanged")
	if kind != "kill" or api.phase != "player" or ready_ships().is_empty(): return who(a)
	var u: Dictionary = KIT.pick(ready_ships(), a)   # the acting ship has one point of hull left, and a run at an enemy ahead of it
	for t in K.living("enemy"):
		for f in 6:
			var way: Array = R.DIRS[(b + f) % 6]; K.settle(u, t["q"] - 3 * way[0], t["r"] - 3 * way[1], (b + f) % 6)
			u.merge({"hp": 1.0, "shp": 0.0, "mp": maxf(4.0, u["mp"]), "rammed": false, "postFire": false}, true); u["st"]["engine"] = 0; R.syncShields(u)
			if R.ramInfo(u) != null: return u["id"]
	return u["id"]

func order(kind: String, id: String, a: int, b: int, said: String, events: Array) -> Variant:   # true or false, or null for a call that gives no answer
	var u: Dictionary = api.unit(id)
	match kind:
		"move":
			var goals: Array = R.computeReach(u, true, true).states; var goal = goals[-1] if b % 3 == 0 and not goals.is_empty() else KIT.pick(goals, b)   # the last one costs the most, and can leave the ship with nothing to do
			if goal != null and b % 7 > 0: old_goal = {"q": goal.q, "r": goal.r, "f": goal.f, "cost": goal.cost}
			return api.move(id, old_goal)   # one time in seven a goal from an earlier look
		"rotate": return api.rotate(id, 1 if b % 2 == 0 else -1)
		"fire":
			var shots := []
			for i in u["weapons"].size():
				for t in K.foes_of(u, true):
					if R.canFire(u, u["weapons"][i], t): shots.append([i, t["id"]])
			if u["weapons"].is_empty(): return null
			var shot: Array = [b % u["weapons"].size(), any_ship(b / 5)] if shots.is_empty() or b % 5 == 0 else KIT.pick(shots, b)
			return api.fire(id, shot[0], shot[1])
		"ability":
			if u["ab"] == "nova": return api.ability(id, {"hex": KIT.pick(R._nova_hits(u, K.foes_of(u)), b)})
			return api.ability(id, {"hex": KIT.pick(R.blinkHexes(u), b)} if u["ab"] == "blink" else null)
		"brace": return api.order(id, "brace")
		"ram", "kill": return api.ram(id)
		"stance": return api.stance(id, ["strike", "screen", "hunt", "made_up"][b % 4])
		"wing":
			var flown: Array = K.wings().filter(func(x): return x["side"] == "player")
			return api.wing_order(any_ship(a) if flown.is_empty() or a % 3 == 0 else KIT.pick(flown, a)["id"], any_ship(b))
		"undo": return api.undo(id)
		"command": return api.command_or_ask() != ""
		"answer": return api.answer(said)
		"role": return api.roles_open() if b % 2 == 0 else api.change_role(id)
		"end":
			if not alt: api.end_turn()
			elif b % 2 == 0: api.end_activation()
			else: api.end_activation(id)
		"wrongend":
			if alt: api.end_turn()
			else: api.end_activation(id)
		"step": events.append_array(api.step())
		"fell":   # an enemy that waits in the queue dies of what an earlier one set off, such as a chain blast
			var t = KIT.pick(api._queue.filter(func(x): return not R.jt(x.get("dead"))), b / 2 if b % 2 == 0 else 0)
			if t != null and (K.living("enemy").size() > 2 or a % 5 == 0):   # seldom one of the last two, or the battle is over too soon
				R.killUnit(t, KIT.pick(K.living("player"), a)); R.flush_deferred()
				if R.jt(t.get("dead")): K.count("enemies that died while queued")
	return null

func reply(a: int, b: int) -> String:   # a real answer, one that was never offered, or one from an earlier prompt
	var real := options(); var old := old_opts.keys().filter(func(x): return not x in real)
	if b % 8 > 3 and not real.is_empty(): return KIT.pick(real, a)
	if b % 8 == 0 or old.is_empty():
		K.count("made-up answers"); return "made_up"
	K.count("stale answers"); return KIT.pick(old, a)

func options() -> Array: return api.ask().get("opts", []).map(func(o): return o["id"])

# Ends every ship and steps, until the next round or the end. A prompt that is open gets its last answer first.
func way_on() -> String:
	var from: int = B["round"]; var most: int = 2 * B["units"].size() + 6
	if api.phase == "player" and not options().is_empty():
		var last: String = options()[-1]; var was := look("answer", "", last); var said := laws(was, api.answer(last), api.take_events())
		if said != "": return said
	for n in most:
		if api.phase == "over" or B["round"] > from: return ""
		var next := "" if api.phase == "enemy" or ready_ships().is_empty() else ready_ships()[0]["id"] as String
		var was := look("step" if api.phase == "enemy" else "end", next); var events := []
		if api.phase == "enemy": events = api.step()
		elif alt: api.end_activation(next)
		else: api.end_turn()
		var said := laws(was, null, events + api.take_events())
		if said != "": return said
	return "" if api.phase == "over" or B["round"] > from else "T4: %d calls in round %d, and it is still the %s phase of round %d" % [most, from, api.phase, B["round"]]

# The only ship on the board rams and dies, rocks fill every free hex, and the rest of the fleet waits in reserve.
func starve(a: int) -> String:
	if api.phase != "player" or K.living("player").size() != 1 or not R._has_reserve("player"): return ""
	for n in 4:   # a Chorus ship that wrecks its target feeds on it, and may live through the ram
		var said := step(["kill", a, 0])
		if said != "": return said
		if K.living("player").is_empty(): break
	if not K.living("player").is_empty(): return ""
	var taken: Dictionary = R.occMap(); K.count("fleets with no room to come back")
	for h in R.boardHexes():
		if not taken.has(R.hkey(h.q, h.r)): B["terrain"][R.hkey(h.q, h.r)] = R.BLOCKING.keys()[0]
	R._tc = {}
	while api.phase != "over":
		var said := way_on()
		if said != "": return said
	return ""

# ---------------- the laws ----------------
func waiting() -> Array:   # yours that have not had their turn in this round, counted here and not by the API
	return K.P.filter(func(x): return not R.jt(x.get("dead")) and not R.jt(x.get("activated")) and not R.jt(x.get("treeOff"))).map(func(x): return x["id"])

func print_now() -> int:   # cheap on purpose, because it runs twice for each call
	var rows := [B["round"], api.phase, B.get("over"), R.rng.rng_u32(), B.get("cmdUsed"), B.get("treeAsk")]
	for u in B["units"]:
		rows.append([u["id"], u["q"], u["r"], u["facing"], u["hp"], u.get("shp"), u["mp"], u.get("postMp"), u["turnsLeft"], u.get("activated"), u["dead"], u["braced"], u["abCd"], u["weapons"].map(func(w): return [w.get("fired"), w.get("cdLeft"), w.get("off")])])
	return hash(rows)

func look(kind: String, id: String, said := "") -> Dictionary:   # said is the answer that is about to be given
	var queue: Array = api._queue; var free: bool = api.phase == "player" and not R.jt(B.get("busy"))
	return {"kind": kind, "id": id, "said": said, "takes": kind == "answer" and free and said in options(), "undoes": kind == "undo" and free and R.canUndo(api.unit(id)), "waits": waiting(), "print": print_now(), "phase": api.phase, "round": B["round"], "ask": api.ask(), "ship": B["activeUnit"] if B.get("activeUnit") != null else api.unit(id), "used": R.jt(B.get("cmdUsed")),
		"wreck": alt and queue.size() > 1 and R.jt(queue[0].get("dead")) and not R.jt(B.get("over")), "throat": B["tr"].get("firstThroatUsed"), "rng": R.rng.rng_u32()}

func laws(was: Dictionary, answer: Variant, events: Array) -> String:
	for law in [turn_law, phase_law, answer_law.bind(answer), undo_law.bind(answer), prompt_law.bind(answer)]:
		var said: String = law.call(events, was)
		if said != "": return said
	return ""

func turn_law(events: Array, was: Dictionary) -> String:   # T5 and T8, from what was reported, in order
	for ev in events:
		match ev["t"]:
			"round": turns = {}
			"death": fallen[ev["unit"]] = true
			"risen": fallen.erase(ev["unit"])
			"end": ends += 1
			"undo":
				if not ev["active"]: turns.erase(ev["unit"])   # its first move was taken back, so its turn has not begun
			"activation":
				if fallen.has(ev["unit"]): return "T5: %s is a wreck, and it started a turn" % ev["unit"]
				if R.jt(api.unit(ev["unit"]).get("isSq")): continue   # some skills send a wing out twice
				turns[ev["unit"]] = int(turns.get(ev["unit"], 0)) + 1
				if turns[ev["unit"]] > 1: return "T5: %s started its turn twice in round %d" % [ev["unit"], B["round"]]
	if was["wreck"] and was["kind"] == "step":
		K.count("turns of a wreck with others behind it")
		if B["tr"].get("firstThroatUsed") != was["throat"] or R.rng.rng_u32() != was["rng"]: return "T5: the turn of a wreck used up The First Throat Opens, or a die"
	if ends != int(api.phase == "over"): return "T8: the phase is %s, and the ending was reported %d times" % [api.phase, ends]
	if ends > 0 and was["phase"] != "over": K.count("battles that ended")
	return ""

func phase_law(events: Array, was: Dictionary) -> String:   # T1, T3, the rounds of T4, the waiting ships of T5, and T9
	var u: Dictionary = {} if was["ship"] == null else was["ship"]; var kind: String = was["kind"]; var dead := R.jt(u.get("dead")) as bool
	if api.halted != "" or not api.phase in ["player", "enemy", "over"]: return "T1: the phase is %s %s" % [api.phase, api.halted]
	if was["phase"] == "over" and api.phase != "over": return "T1: %s left the end of the battle for the %s phase" % [kind, api.phase]
	if was["phase"] == "player" and api.phase == "enemy" and not kind in ["end", "brace"]:
		if not alt or not (dead or (not api.human_handoff and R.jt(u.get("activated")) and api._done_raw(u))): return "T1: %s ended your phase, and %s can still act" % [kind, u.get("id")]
		K.count("ships that ended with nothing left", int(not dead))
	if kind == "kill" and was["phase"] == "player" and dead: K.count("deaths of the acting ship")
	if kind == "end" and not alt and was["phase"] == "player": K.count("Classic turns")
	if alt and api.phase == "player" and waiting().is_empty(): return "T3: it is your phase, and no ship can take an order"
	if alt and B["round"] > was["round"]:
		for id in was["waits"]:
			if id != u.get("id") and not events.any(func(e): return e["t"] == "death" and e["unit"] == id): return "T5: round %d ended, and %s was still waiting for its turn" % [was["round"], id]
	if not K.living("player").is_empty(): empty = 0
	elif api.phase != "over": empty += int(B["round"]) - int(was["round"])
	if empty > EMPTY_ROUNDS: return "T4: %d rounds with no ship of yours on the board, and the battle goes on" % empty
	if kind == "wrongend":
		K.count("calls for the other mode")
		if print_now() != was["print"]: return "T9: %s ended something in the other mode" % ("end_turn" if alt else "end_activation")
	if not alt:
		for x in K.P:
			if R.jt(x.get("activated")): return "T9: %s is marked as done in Classic" % x["id"]
	return ""

func answer_law(_events: Array, was: Dictionary, answer: Variant) -> String:   # T2, and the late orders of T8
	if answer == null:
		if was["phase"] == "over" and print_now() != was["print"]: return "T8: %s changed a battle that is over" % was["kind"]
		return "T2: a step outside the enemy phase changed the battle" if was["kind"] == "step" and was["phase"] == "player" and print_now() != was["print"] else ""
	if was["phase"] == "over":
		K.count("late orders")
		if answer: return "T8: the battle is over, and %s was taken" % was["kind"]
	if answer: return ""
	K.count("refused calls")
	return "" if print_now() == was["print"] else "%s: %s was refused, and it still changed the battle" % ["T7" if was["kind"] == "answer" else "T2", was["kind"]]

func undo_law(_events: Array, was: Dictionary, answer: Variant) -> String:   # T6
	var kind: String = was["kind"]
	if kind == "undo" and answer != was["undoes"]: return "T6: %s %s take back a move, and undo returned %s" % [was["id"], "could" if was["undoes"] else "could not", answer]
	K.count("undos that were not allowed", int(kind == "undo" and not was["undoes"]))
	if kind == "undo" and answer:
		var last: Array = [] if trail.is_empty() else trail.pop_back(); K.count("moves taken back")
		if last.is_empty(): return "T6: a move was taken back, and there was none"
		return "" if print_now() == last[1] else "T6: %s took back its last move, and the battle is not as it was before it" % last[0]
	if kind in ["move", "rotate"] and answer:
		if not trail.is_empty() and trail[-1][0] != was["id"]: trail = []
		trail.append([was["id"], was["print"]])
	elif (kind in SPENDS and answer) or (kind in ["command", "answer"] and R.jt(B.get("cmdUsed")) and not was["used"]):
		K.count("orders after which nothing can be taken back"); K.count("Commands", int(not kind in SPENDS))
		for id in [was["id"], "" if trail.is_empty() else trail[-1][0]]:
			if api.undo(id): return "T6: %s took back a move after %s" % [id, kind]
		trail = []
	elif kind in ["end", "step", "fell"] and print_now() != was["print"]: trail = []
	return ""

func prompt_law(_events: Array, was: Dictionary, answer: Variant) -> String:   # T7
	var ask: Dictionary = api.ask(); var ids := options()
	if was["kind"] == "answer":
		if answer != was["takes"]: return "T7: the answer %s to a prompt with %s returned %s" % [was["said"], was["ask"].get("opts", []).map(func(o): return o["id"]), answer]
		if answer and ask == was["ask"]: return "T7: the prompt was answered, and it is still open"
		var heard := meant(was["ask"]) if answer else was["said"] as String
		if heard != was["said"] and heard != "nobody": return "T7: the answer was %s, and it counted as %s" % [was["said"], heard]
		if not was["ask"].is_empty() and was["phase"] == "player": K.count("%s answers, %s" % [was["ask"]["kind"], "taken" if answer else "not offered"])
	if ask.is_empty(): return ""
	if ids.is_empty(): return "T7: a prompt with nothing to choose"
	for id in ids:
		if ids.count(id) > 1: return "T7: a prompt offers %s twice" % id
		old_opts[id] = true
	if ask != was["ask"]: K.count("prompts")
	return ""

func meant(asked: Dictionary) -> String:   # what the battle now holds as the answer to this prompt
	if asked["kind"] == "may": return "yes" if B.get("treeMay", {}).get(asked["key"]) else "no"
	var u: Dictionary = api.unit(asked["id"]); var offered: Array = asked["opts"].map(func(o): return o["id"])
	if R.jt(u["dead"]): return "nobody"
	return u["treeRole"] if u.get("treeRole") in offered else "keep"

# ---------------- each law can fail ----------------
func c_laws() -> String:
	var plants := {
		"T1 stopped": func(_u): api.halted = "a planted stop", "T1 early": func(_u): api.phase = "enemy", "T2": func(u): u["facing"] = (int(u["facing"]) + 1) % 6, "T3": func(_u): for x in K.P: x["activated"] = true,
		"T5 twice": func(u): for n in 2: R.emit({"t": "activation", "unit": u["id"], "side": "player"}), "T5 wreck": func(u): R.emit({"t": "death", "unit": u["id"]}); R.emit({"t": "activation", "unit": u["id"], "side": "player"}),
		"T5 left out": func(_u): B["round"] += 1, "T7 empty": func(_u): B["treeAsk"] = {"kind": "may", "opts": []}, "T7 twice": func(_u): B["treeAsk"] = {"kind": "may", "opts": [{"id": "yes"}, {"id": "yes"}]}, "T8": func(_u): R.emit({"t": "end", "result": "win"}), "T9": func(u): u["activated"] = true}
	for name in plants:
		start("battle", 1 if name == "T9" else 2); api.take_events(); var u: Dictionary = K.P[0]; var was := look("rotate", u["id"]); var answer = false if name == "T2" else null; var clean := laws(was, answer, [])
		if clean != "": return "fixture: before %s is planted: %s" % [name, clean]
		plants[name].call(u); var said := laws(was, answer, api.take_events()); api.halted = ""
		if KIT.law_of(said) != name.get_slice(" ", 0): return "%s was planted, and the suite says \"%s\"" % [name, said]
	start("battle", 2); api.phase = "enemy"; api._queue.clear(); var stuck := way_on()   # the enemy phase with nobody left in it
	if KIT.law_of(stuck) != "T4": return "nobody is left to act, and the suite says \"%s\"" % stuck
	for seed_n in 4:   # a turn can be taken back once, in both modes, with a person playing and without
		start("battle", seed_n); var id: String = K.P[0]["id"]; var from := print_now(); var turned: bool = api.rotate(id, 1); api.take_events(); var was := look("undo", id)
		var told := [laws(was, false, [])]; trail = [[id, from + 1]]; told.append(laws(was, true, []))
		var back := [turned, api.undo(id), print_now() == from, not api.undo(id)]; api.take_events(); told.append(laws(look("undo", id), true, []))
		if false in back or told.any(func(x): return KIT.law_of(x) != "T6") or not "not as it was" in told[1]: return "a turn was made and taken back in seed %d: %s, and three planted faults say %s" % [seed_n, back, told]
	start("battle", 10); K.P[0]["activated"] = true; B["tr"]["firstThroatUsed"] = 0; R.killUnit(K.E[1], K.P[0]); R.aiUnit(K.E[1])   # a wreck, asked by the rules' own callers
	if not R.treeHas("firstThroat") or not R.jt(K.P[0].get("pflag")) or not R.jt(K.E[1]["dead"]) or R.jt(B["tr"]["firstThroatUsed"]): return "a wreck used up The First Throat Opens, or the fixture has none"
	for planted in [["made_up", true], [api.R.TB.TREE_ROLES[0]["id"], false]]:   # an answer that was never offered is taken, and one that was is refused
		start("battle", 10); api.roles_open(); api.take_events(); var heard := laws(look("answer", "", planted[0]), planted[1], [])
		if KIT.law_of(heard) != "T7": return "the answer %s returned %s, and the suite says \"%s\"" % [planted[0], planted[1], heard]
	start("battle", 10); api.roles_open(); var asked: String = api.ask()["id"]; R.killUnit(api.unit(asked), K.E[0]); R.flush_deferred()   # its ship falls while a prompt is open
	if not api.answer(options()[0]) or api.ask().get("id", asked) == asked: return "the ship of a prompt fell, and the next ship was not asked"
	for seed_n in [4, 9]:   # one seed is one battle
		var prints := []
		for n in 2:
			var said := play("battle", seed_n, KIT.line(seed_n + 200, ORDERS, 40)); prints.append([print_now(), K.fingerprint()])
			if said != "": return "seed %d: %s" % [seed_n, said]
		if prints[0] != prints[1]: return "seed %d plays out in two ways" % seed_n
	return ""
