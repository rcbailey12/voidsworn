extends RefCounted
# Issue 4616 (Burn 6, step 3): the shared kit for seeded battle fuzz tests. Suite 1 is rules/test/fuzz_side_guard_test.gd.
# This file sits outside every test folder, so the check list never runs it by itself.
#
#   var kit := KIT.new("fuzz_name", "res://rules/test/fuzz_name_test.gd"); var err: String = kit.load_rules()
#   kit.deal(kit.battle(seed_n)); kit.act(op)        one seeded battle, then one legal order at a time. kit.actor is the side that acted
#   var was = kit.photo(); ...; kit.broken_law(was)  "" or "N3: what went wrong"
#   kit.hunt(name, seed_n, ops, play)                play a line; on a failure shrink it and print the command that replays it
#
# An op is [kind, a, b]. The numbers are raw: act() turns them into a ship, a hex or a gun only when it plays the op, with
# legal[a % legal.size()]. Any op can then be cut and the rest still mean something, which is what makes shrinking work.
# The kit's dice are never R.rng, and nothing here reads the clock, so one seed is one battle on every machine.
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const API := preload("res://rules/battle_api.gd")
const FACTIONS := ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]
const COVER := ["debris", "neb", "storm"]
const SECTIONS := ["prow", "mid", "eng"]

# Every error the engine reports while a battle plays: script errors, failed asserts and plain ERROR lines, not warnings.
class Faults extends Logger:
	var _lock := Mutex.new()
	var _first := ""
	func _log_error(_function: String, file: String, line_n: int, code: String, rationale: String, _editor_notify: bool,
			error_type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_WARNING: return
		_lock.lock()
		if _first == "": _first = "%s at %s:%d" % [rationale if rationale != "" else code, file, line_n]
		_lock.unlock()
	func _log_message(_message: String, _error: bool) -> void: pass
	func take() -> String:
		_lock.lock(); var said := _first; _first = ""; _lock.unlock()
		return said

var api
var R
var B: Dictionary
var P: Array   # your ships, without wings
var E: Array   # theirs
var actor := ""   # the side that made the last op's rules call. "" is a new round, a change to the board, or no call at all.
var seen := {}   # what the lines really did, for the floors
var fails := {}   # law -> how many lines broke it
var _suite: String
var _script: String
var _faults := Faults.new()
var _starts := {}   # spec -> the packed start of that battle
var _silent := ""   # a boss that was due and gave no Command
var _half_done := false   # a rules call may have stopped halfway, so the next battle needs fresh rules

func _init(suite: String, script: String) -> void:
	_suite = suite; _script = script

func load_rules() -> String:
	OS.add_logger(_faults)
	return _fresh_rules()

func _fresh_rules() -> String:
	api = API.new(); var err: String = api.load_rules(); R = api.R; _starts = {}; _half_done = false
	var broken := _faults.take()
	return err if err != "" or broken == "" else "the rules did not load cleanly: " + broken

func close() -> void: OS.remove_logger(_faults)

func run(play: Callable, ops: Array) -> String:   # one line, with any error or open blow the play itself did not ask about
	var said: String = play.call(ops); var error := _faults.take()
	if error != "": _half_done = true
	if said != "": return said
	return "N0: the engine reported an error: " + error if error != "" else open_law()

# One line on fresh rules, as its printed command plays it. After a broken law the rules can hold more than a deal puts back.
func replay(play: Callable, ops: Array) -> String:
	_half_done = true
	return run(play, ops)

func shortest(play: Callable, ops: Array, law: String) -> Array: return shrink(ops, law, func(less: Array) -> String: return replay(play, less))

# ---------------- lines ----------------
static func line(seed_n: int, kinds: Array, length: int) -> Array:   # kinds: [[name, weight], ...]
	var dice := RandomNumberGenerator.new(); dice.seed = seed_n
	var total := 0; var out := []
	for k in kinds: total += int(k[1])
	for i in length:
		var at := dice.randi_range(1, total)
		for k in kinds:
			at -= int(k[1])
			if at <= 0:
				out.append([k[0], dice.randi_range(0, 9999), dice.randi_range(0, 9999)]); break
	return out

# "move.12.7_boss.0.0": no quotes, spaces or commas, so it survives cmd, PowerShell and sh. A kind holds no "." or "_".
static func pack(ops: Array) -> String:
	return "_".join(PackedStringArray(ops.map(func(o): return "%s.%d.%d" % o)))

static func unpack(text: String) -> Array:
	var out := []
	for part in text.split("_", false):
		var bits := part.split("."); out.append([bits[0], int(bits[1]), int(bits[2])])
	return out

# play(ops) returns "" or "LAW: what went wrong". An op is dropped only if the same law still breaks without it. The budget
# is a number of plays, not seconds, so a slow machine shrinks to the same line.
static func shrink(ops: Array, law: String, play: Callable, budget := 200) -> Array:
	var chunk := maxi(1, ops.size() >> 1)
	while budget > 0:
		var cut := false; var at := 0
		while at < ops.size() and budget > 0:
			var less: Array = ops.slice(0, at) + ops.slice(at + chunk)
			budget -= 1
			if law_of(play.call(less)) == law:
				ops = less; cut = true
			else: at += chunk
		if chunk == 1 and not cut: break
		chunk = maxi(1, chunk >> 1)
	return ops

static func law_of(said: String) -> String: return said.get_slice(":", 0)

static func options() -> Dictionary:   # --case=x --seed=3 --ops=boss.0.0 --seed-offset=100, as the failure prints them
	var out: Dictionary = {}
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var i: int = 0
	while i < args.size():
		var arg: String = args[i]
		if arg.begins_with("--") and "=" in arg:
			out[arg.get_slice("=", 0).trim_prefix("--")] = arg.substr(arg.find("=") + 1)
		elif arg == "--seed-offset" and i + 1 < args.size() and not args[i + 1].begins_with("--"):
			out["seed-offset"] = args[i + 1]
			i += 1
		i += 1
	return out

static func _parse_offset(raw: String) -> int:
	var text: String = raw.strip_edges()
	if text == "" or not text.is_valid_int(): return 0
	var val: int = text.to_int()
	return val if val >= 0 else 0

static func seed_offset(opts: Dictionary = {}) -> int:
	if opts.has("seed-offset"): return _parse_offset(str(opts["seed-offset"]))
	if opts.has("seed_offset"): return _parse_offset(str(opts["seed_offset"]))
	return _parse_offset(OS.get_environment("VS_FUZZ_SEED_OFFSET"))

# Plays one line. The first line to break each law is replayed on fresh rules, shrunk and printed with its command. Later ones are
# only counted, so one bad rule does not fill the log or the time limit. After ten lines with engine errors the rest are not played.
func hunt(case: String, seed_n: int, ops: Array, play: Callable) -> bool:
	if int(fails.get("N0", 0)) >= 10: return false
	var said := run(play, ops)
	if said == "": return true
	var law := law_of(said); fails[law] = int(fails.get(law, 0)) + 1
	if fails[law] > 1: return false
	var again := replay(play, ops)
	if again != said:
		printerr("FAIL %s seed %d, case %s, law %s: NOT REPEATABLE. First: %s. Then: %s" % [_suite, seed_n, case, law, said, again if again != "" else "no fault"])
		return false
	var short := shortest(play, ops, law)
	printerr("FAIL %s seed %d, case %s, law %s" % [_suite, seed_n, case, replay(play, short)])
	printerr("  %d steps, shrunk to %d" % [ops.size(), short.size()])
	printerr("  repro: godot --headless --path godot --script %s -- --case=%s --seed=%d --ops=%s" % [_script, case, seed_n, pack(short)])
	return false

func count(what: String, n := 1) -> void: seen[what] = int(seen.get(what, 0)) + n

func floors(rows: Dictionary) -> String:   # a line that never does something cannot prove anything about it
	var short := PackedStringArray()
	for what in rows:
		if int(seen.get(what, 0)) < int(rows[what]): short.append("%s %d of %d" % [what, int(seen.get(what, 0)), int(rows[what])])
	return ", ".join(short)

# ---------------- battles ----------------
# One seed is one battle. In every 48, seeds 0 to 35 are each ordered faction pair and fly all 24 admirals. Seeds 36 to 47 are real
# boss fights, two for each boss faction. In the rest their first ship carries the boss mark, so every battle has a boss Command.
# Your admiral has a full tree: a skill from every tier, a capstone and Mastery III.
func battle(seed_n: int) -> Dictionary:
	var dice := RandomNumberGenerator.new(); dice.seed = seed_n
	var at := seed_n % 48; var boss_fight := at >= 36
	var mine: String = FACTIONS[(at + at / 6) % 6]; var theirs: String = FACTIONS[at % 6 if boss_fight else at / 6]
	var admirals: Array = R.ADMIRALS.keys().filter(func(id): return R.ADMIRALS[id]["fac"] == mine)
	var admiral: String = admirals[(at / 6 + seed_n / 48) % admirals.size()]
	var picks := []
	for tier in ["A:0:", "A:1:", "A:2:", "B:0:", "C:0:"]: picks.append(tier + str(dice.randi_range(0, 1)))
	var spec := {"seed": seed_n, "admiral": admiral, "fleet": hulls(mine, 4, dice), "fac": theirs, "enemies": hulls(theirs, 4, dice),
		"lineage": {"id": admiral, "picks": picks, "capstone": dice.randi_range(0, 1), "mastery": 3}}
	if boss_fight:
		spec["kind"] = "boss"; spec["enemies"][0] = R.HULLS.keys().filter(func(id): return R.HULLS[id].get("fac") == theirs and R.jt(R.HULLS[id].get("boss")))[0]
	return spec

func hulls(fac: String, n: int, dice: RandomNumberGenerator) -> Array:   # n warships from its yard
	var yard: Array = R.HULLS.keys().filter(func(id): return R.HULLS[id].get("fac") == fac and R.HULLS[id].get("cost") != null and not R.jt(R.HULLS[id].get("sq")) and not R.jt(R.HULLS[id].get("boss")))
	yard.sort()
	return range(n).map(func(_i): return yard[dice.randi_range(0, yard.size() - 1)])

# Starts a battle on an open board with no terrain and no rout line, the fleets in gun range of each other. Laying out a map takes
# most of the time. With keep, the game's own round save holds the start, and dealing the same spec again puts that back.
func deal(spec: Dictionary, keep := false) -> void:
	if _half_done or left_open() != "": _fresh_rules()
	var start: Dictionary = _starts.get(spec, {})
	if start.is_empty() or api.restore_round(start["bytes"], start["size"], start["fp"]) != "":
		api.round_saves = keep
		api.new_battle_scenario({"fac_player": R.ADMIRALS[spec["admiral"]]["fac"], "obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1}.merged(spec, true))
		if keep: _starts[spec.duplicate(true)] = api.take_round_snapshot()
	B = R.B; B["terrain"] = {}; B["cp0"] = null; R._tc = {}; actor = ""; _silent = ""
	P = B["units"].filter(func(u): return u["side"] == "player" and not R.jt(u.get("isSq")))
	E = B["units"].filter(func(u): return u["side"] == "enemy" and not R.jt(u.get("isSq")))
	for u in P + E + wings(): put(u, -99, -99)
	for i in P.size(): settle(P[i], 7 + i % 2, 4 + 3 * i, 0)
	for i in E.size(): settle(E[i], 12 + i % 2, 4 + 3 * i, 3)
	var flown := wings()
	for i in flown.size(): settle(flown[i], 10 + i % 2, 4 + 2 * i % 10, flown[i]["facing"])   # between the fleets, in reach of both
	if not E.is_empty() and not R.jt(E[0].get("boss")): crown(E[0])
	R.rng.rnd_seed(int(spec["seed"])); R.events_on = true; R.events.clear()

# Gives your admiral the skills in these slots, such as "A:0:1" or "cap:0", then plays the real start of a round, where the rules set them
# up. With no skill the tree holds a blank one, because the rules keep their books, such as who was hit this round, only for an admiral
# who has a skill.
func learn(slots: Array) -> void:
	R.RUN["lineage"]["picks"] = slots; R.RUN["lineage"]["capstone"] = null; B["tree"] = R.treeBuild()
	if B["tree"].is_empty(): B["tree"] = [{"k": "", "key": "", "n": 0}]
	R.RUN["lineage"]["capstone"] = 0   # the tree is built. Any capstone also raises the admiral's own gift, and that is no skill
	B["round"] += 1; R.roundStartBoth(); R.flush_deferred(); R.events.clear()

func put(u, q: int, r: int, f := -1) -> void:
	u["q"] = q; u["r"] = r
	if f >= 0: u["facing"] = f

func settle(u, q: int, r: int, f: int) -> void:   # the free place nearest to this hex
	var taken: Dictionary = R.occMap(); var best := {"q": q, "r": r}; var far := 1e9
	if not R.footFits(u, q, r, f, taken):
		for h in R.boardHexes():
			var d: float = R._hd(h["q"], h["r"], q, r)
			if d < far and R.footFits(u, h["q"], h["r"], f, taken): best = h; far = d
	put(u, best["q"], best["r"], f)

func crown(u) -> void:   # the rules read the boss mark from the hull table, so it goes on a copy
	u["t"] = u["t"].duplicate(true); u["t"]["boss"] = true; u["boss"] = true

func boss() -> Variant:
	for u in E:
		if R.jt(u.get("boss")) and not R.jt(u.get("dead")): return u
	return null

func living(side := "", with_wings := false) -> Array:   # warships on the board
	return B["units"].filter(func(u): return (side == "" or u["side"] == side) and not R.jt(u.get("dead")) and (with_wings or not R.jt(u.get("isSq"))) and not R.jt(u.get("treeOff")))

func wings() -> Array: return living("", true).filter(func(u): return R.jt(u.get("isSq")))
func foes_of(u, with_wings := false) -> Array: return living("enemy" if u["side"] == "player" else "player", with_wings)
static func pick(list: Array, n: int) -> Variant: return null if list.is_empty() else list[n % list.size()]

func ground(u, kind: String) -> void:
	B["terrain"][R.hkey(u["q"], u["r"])] = kind; R._tc = {}

# ---------------- orders ----------------
const ORDERS := [["move", 14], ["turn", 4], ["fire", 34], ["called", 6], ["kill", 2], ["ability", 14], ["brace", 2], ["ram", 6], ["own", 6], ["boss", 6],
	["round", 9], ["think", 5], ["status", 8], ["cover", 6], ["hurt", 6], ["drain", 4], ["break", 3], ["burn", 3]]
# For a line that starts with "burn": everything that could give a burning boss hull or shields back, and little else.
const BURNING := [["burn", 6], ["round", 6], ["boss", 4], ["ability", 8], ["think", 4], ["kill", 5], ["fire", 5], ["own", 2]]

# Plays one op through the real rules calls. Returns who did what, such as "enemy ability surge", or "" when there was nothing to do
# or the rules refused it. A refused call can still have changed something, so actor is set for every call that was made. With a
# side, only its ships are picked. The side of "own", "boss", "burn" and "think" is fixed, and some "status" steps are about the whole
# board. R.events holds what the step reported until the next one.
func act(op: Array, side := "") -> String:
	actor = ""; R.events.clear()
	if R.jt(B.get("over")): return ""
	var did := _act(op[0], op[1], op[2], side); R.flush_deferred()
	if did == "": return ""
	did = {"player": "your ", "enemy": "enemy "}.get(actor, "") + did; count(did)
	return did

func _act(kind: String, a: int, b: int, side: String) -> String:
	if kind == "own":
		actor = "player"; return "Command" if own_command() else ""
	if kind == "boss":
		if boss() == null: return ""
		actor = "enemy"; return "Command" if boss_command() else ""
	if kind == "round":
		var up := wings().map(func(x): return x["id"]); B["round"] += 1; R.roundStartBoth()
		for x in wings():
			if not x["id"] in up: count("wings launched, " + x["side"])
		return "round"
	var u = pick(living(side), a)
	if u == null: return ""
	match kind:
		"move":
			var reach: Dictionary = R.computeReach(u, true, true)   # only the state it flies to needs its route
			var goal = pick(reach.states.filter(func(s): return R.moveHexCount(s) > 0), b)
			if goal == null: return ""
			actor = u["side"]; R.moveUnit(u, R.resolveReachRoute(reach, goal)); return "move"
		"turn":
			if not R.canRotate(u): return ""
			actor = u["side"]; R.rotateUnit(u, 1 if b % 2 == 0 else -1); return "turn"
		"fire", "called", "kill":
			var shots := []; var free := kind == "fire"   # wings shoot and are shot at too
			if free: u = pick(living(side, true), a)
			for i in u["weapons"].size():
				for t in foes_of(u, free):
					if R.canFire(u, u["weapons"][i], t) and not (kind == "kill" and R.jt(t.get("boss"))): shots.append([i, t])
			var shot = pick(shots, b)
			if shot == null: return ""
			if kind == "kill":   # its target has one point of hull left. Never the boss, whose death ends the battle.
				shot[1]["hp"] = 1.0; shot[1]["shp"] = 0.0; R.syncShields(shot[1]); count("shots at a last point of hull")
			actor = u["side"]; return ("wing shot" if R.jt(u.get("isSq")) else "shot") if R.fireWeapon(u, shot[0], shot[1], {"called": SECTIONS[b % 3]} if kind == "called" else {}) else ""
		"ability":   # the ability first and then the ship, so a rare one comes up as often as a common one
			var able := {}
			for x in living(side):
				if R.canAbility(x): able.get_or_add(x["ab"], []).append(x)
			if able.is_empty(): return ""
			var ab: String = pick(able.keys(), a); u = pick(able[ab], a / 7)
			actor = u["side"]; return "ability " + ab if use(u, b) else ""
		"brace":
			if not R.canOrder(u, "brace"): return ""
			actor = u["side"]; R.giveOrder(u, "brace"); return "brace"
		"ram":   # turn the bow on a neighbour first, or rams are too rare
			for f in 6:
				if R.footFits(u, u["q"], u["r"], (b + f) % 6):
					u["facing"] = (b + f) % 6
					if R.ramInfo(u) != null: break
			if R.ramInfo(u) == null: return ""
			actor = u["side"]; return "ram" if R.ramUnit(u) else ""
		"think":   # the enemy AI decides for itself: a ship whose ability would help now, before its move and again before it fires
			var foes := living("enemy"); var ready := false
			for i in foes.size():
				u = foes[(a + i) % foes.size()]; var wait = u["abCd"]; u["abCd"] = 0; ready = R.abilityUseful(u)
				if ready: break
				u["abCd"] = wait
			if not ready: return ""
			actor = "enemy"
			for mode in ["pre", "aim"]:
				if u["abCd"] == 0 and not R.jt(u.get("dead")): R.aiAbilities(u, R.liveFrom(u), mode)
			return "AI ability" if u["abCd"] > 0 else "AI turn"
		"status":
			match b % 8:
				0: u["st"]["fire"] = 2
				1: u["st"]["acid"] = 2
				2: u["st"]["engine"] = 1
				3: u["st"]["shieldOff"] = maxf(2.0, float(R.z0(u["st"].get("shieldOff"))))
				4: u["shredded"] = 0.15
				5: u["regenLock"] = 1
				6:   # every torpedo tube on the board is empty, so the reload ability has something to do
					for x in living():
						for w in x["weapons"]:
							if w["k"] == "torp": w["cdLeft"] = 3
				7:   # every wing is shot down and the bays are ready, so the next round launches new ones
					for x in wings(): R.killUnit(x, pick(foes_of(x), a))
					for x in living():
						if x.get("ab") == "launch": x["abCd"] = 0
			return "status"
		"cover":
			ground(u, COVER[b % 3]); return "cover"
		"hurt":
			u["hp"] = maxf(1.0, minf(float(u["hp"]), roundf(float(u["maxHp"]) * (10 + b % 70) / 100.0))); return "hurt"
		"drain":
			if not R.z0(u.get("shMax")) > 0: return ""
			u["shp"] = minf(float(u["shp"]), roundf(float(u["shMax"]) * (b % 60) / 100.0)); R.syncShields(u); return "drain"
		"break":
			R.damageSection(u, SECTIONS[b % 3], 99999.0, pick(foes_of(u), a)); return "break"
		"burn":   # half its hull gone sets a real boss burning, by the real rule. Once it burns, its shields are shot away instead.
			u = boss()
			if u == null: return ""
			if R.jt(u.get("burning")):
				u["shp"] = 0.0; R.syncShields(u); return "burning boss without shields"
			u["hp"] = minf(float(u["hp"]), floorf(float(u["maxHp"]) * 0.5)); R.escortsBreak()
			return "boss set burning" if R.jt(u.get("burning")) else ""
	return ""

func use(u, b: int) -> bool:   # a ship's own ability
	var arg = null
	if u["ab"] == "nova": arg = {"hex": pick(R._nova_hits(u, foes_of(u)), b)}
	if u["ab"] == "blink": arg = {"hex": pick(R.blinkHexes(u), b)}   # with no hex the rules search for the best one, which is slow
	return R.useAbility(u, arg)

# Both Commands are once a battle. Here each can come again, so one battle meets many mixes. Yours is ready again at once, so it
# always shows when somebody else spends it.
func own_command() -> bool:
	var gave: bool = R.useCommand("player"); B["cmdUsed"] = false
	if gave: count("your Command, " + R.commandFor("player")["id"])
	return gave

func boss_command() -> bool:   # counted for each faction, so one boss cannot stand in for another
	var u = boss()
	if u == null or R.jt(B.get("over")): return false
	B["cmdEUsed"] = false; B["cmdENext"] = B["round"]; B["cmdE"] = null
	R.bossCmdFire()
	var gave = B.get("cmdE"); var due: String = R.BOSS_CMD[u["fac"]]["id"]
	if not gave is Dictionary or gave["id"] != due:
		_silent = "the %s boss was due to give %s and gave %s" % [u["fac"], due, gave]; return false
	count("boss Command, " + u["fac"]); return true

# ---------------- laws that hold in every battle ----------------
func photo() -> Dictionary:   # what the laws compare with after a step
	var ships := {}
	for u in B["units"]: ships[u["id"]] = {"hp": float(u["hp"]), "shp": float(R.z0(u.get("shp"))), "sec": _sections(u), "burning": R.jt(u.get("burning")), "dead": R.jt(u.get("dead"))}
	return {"over": B.get("over"), "ships": ships}

func _sections(u) -> float:
	var total := 0.0
	if u.get("sec") is Dictionary:
		for k in u["sec"]: total += float(u["sec"][k]["hp"])
	return total

const NUMBERS := ["hp", "maxHp", "shp", "shMax", "mp", "postMp", "turnsLeft", "evBuff", "ev", "aim", "dmg", "armor", "shredded", "tempHp", "abCd", "q", "r"]
const GUN_NUMBERS := ["cdLeft", "off", "dmg", "acc", "r"]

# What the rules hold only during a blow, your side's round start, a volley or a scoring pass. Apart from volleyMul it is not part of the
# battle, so dealing a saved start again leaves it as it is, and the next line would be blamed for it.
func left_open() -> String:
	if not R._end_hold and not R._loss_waits and not R._evc and R._volleyDepth == 0 and B.get("volleyMul") == null: return ""
	return "volleyMul %s, _end_hold %s, _loss_waits %s, _volleyDepth %s, _evc %s" % [B.get("volleyMul"), R._end_hold, R._loss_waits, R._volleyDepth, R._evc]

func open_law() -> String:
	var held := left_open()
	return "" if held == "" else "N10: a volley, a blow or a scoring pass was left open: " + held

# "" or the first law that is broken now: "N3: what went wrong". was: the photo from before the step.
func broken_law(was: Dictionary) -> String:
	var error := _faults.take()
	if error != "":
		_half_done = true
		return "N0: the engine reported an error: " + error
	if api.halted != "" or R.not_ported != "": return "N0: the rules stopped: %s%s" % [api.halted, R.not_ported]
	for u in B["units"]:
		var said := ship_fault(u, was["ships"].get(u["id"], {}))
		if said != "": return said.insert(said.find(":") + 1, " %s %s %s:" % [u["side"], u["tpl"], u["id"]])
	if R.jt(was["over"]) and B.get("over") != was["over"]: return "N11: the battle ended as %s and is now %s" % [was["over"], B.get("over")]
	if _silent != "":
		var said := _silent; _silent = ""; return "N12: " + said
	var open := open_law()
	if open != "": return open
	if not R.jt(B.get("over")) and living("player").is_empty() and R.risers("player") == 0 and not R._has_reserve("player"): return "N11: your fleet is gone and the battle goes on"
	return ""

func ship_fault(u, was: Dictionary) -> String:
	var sum := 0.0   # finite only if every number in it is, so the slow look for the bad one is rare
	for k in NUMBERS:
		var x = u.get(k)
		if x is float: sum += x
	for w in u["weapons"]:
		for k in GUN_NUMBERS:
			var x = w.get(k)
			if x is float: sum += x
	if not is_finite(sum):
		for k in NUMBERS:
			if u.get(k) is float and not is_finite(u[k]): return "N1: %s is %s" % [k, u[k]]
		for w in u["weapons"]:
			for k in GUN_NUMBERS:
				if w.get(k) is float and not is_finite(w[k]): return "N1: %s of its %s is %s" % [k, w["k"], w[k]]
	var hp := float(u["hp"]); var most := float(u["maxHp"]); var shp := float(R.z0(u.get("shp"))); var pool := float(R.z0(u.get("shMax")))
	var dead := R.jt(u.get("dead")) as bool
	if hp > most or (not dead and hp <= 0.0): return "N2: %s hull of %s on a ship that is %s" % [hp, most, "dead" if dead else "not dead"]
	# Your ships may hold more than full shields for a round. treeShieldOver stops at half as much again.
	var top: float = R.JSM.jsround(pool * 1.5) if u["side"] == "player" else pool
	if shp < 0.0 or shp > top: return "N3: %s shields, and the most it may hold is %s" % [shp, top]
	if pool > 0.0 and not R.jt(u.get("isSq")):
		var had: Array = u["sh"].duplicate(); R.syncShields(u)
		if u["sh"] != had: return "N3: its four sides read %s, and %s shields make %s" % [had, shp, u["sh"]]
	for k in ["mp", "postMp", "turnsLeft"]:
		if float(R.z0(u.get(k))) < 0.0: return "N4: %s is %s" % [k, u[k]]
	if float(R.z0(u.get("shredded"))) < 0.0 or float(R.z0(u.get("shredded"))) > 0.15: return "N5: shredded is %s" % u["shredded"]
	if float(R.z0(u.get("evBuff"))) < 0.0 or float(R.z0(u.get("evBuff"))) > float(R.TB.FX_CAPS.ev): return "N5: evBuff is %s" % u["evBuff"]
	if u.get("sec") is Dictionary:
		for k in u["sec"]:
			var s: Dictionary = u["sec"][k]
			if not is_finite(float(s["hp"])) or s["hp"] < 0 or s["hp"] > s["max"] or (s["hp"] <= 0) != R.jt(s.get("broken")): return "N6: its %s holds %s of %s, broken %s" % [k, s["hp"], s["max"], s.get("broken")]
	if R.jt(u.get("_treePierce")): return "N10: _treePierce was left on it"
	if was.get("burning", false) and not dead:
		count("steps on a burning boss, " + u["fac"])
		if hp > was["hp"] or shp > was["shp"] or _sections(u) > was["sec"] + 1e-6:
			return "N7: a burning boss went from %s hull, %s shields and %s in its sections to %s, %s and %s" % [was["hp"], was["shp"], was["sec"], hp, shp, _sections(u)]
	return ""

# One number for the whole battle, to show that a seed always plays the same.
func fingerprint() -> int:
	var rows := [B["round"], B.get("over"), R.rng.rng_u32()]
	for u in B["units"]: rows.append([u["id"], u["q"], u["r"], u["facing"], u["hp"], u.get("shp"), u["mp"], u["abCd"], u["dead"], _sections(u), u["weapons"].map(func(w): return w.get("cdLeft"))])
	return hash(rows)
