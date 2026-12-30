# Issue 4696 (Burn 6, step 3), fuzz suite 2: random battles between all six factions, with every ability, status and Command mixed in.
# After each order the whole battle must still keep the laws below, whatever came before it.
#   godot --headless --path godot --script res://rules/test/fuzz_battle_invariants_check.gd
# A failure prints the seed, the law, the shortest line that still breaks it and the command that replays that line alone.
# Fixed seeds and fixed counts. The floors at the end fail the run if the lines stop doing what they are meant to test.
#   N0  no errors       no script error, no failed assert, no rule that is not ported
#   N1  real numbers    hull, shields, movement, evasion, damage, sections and guns are finite
#   N2  no zombies      hull stays between 0 and full. A ship that is not dead has some, a dead one has none, unless it left the field
#   N3  shields         never below 0 or over the most they may hold, and each of the four sides holds its share of the pool
#   N4  movement        never below 0. A pinned ship gains none and stays on its hex
#   N5  caps            stripped armour and evasion stay in their limits. Only a new turn takes evasion away, and Evasive burn adds some
#   N6  sections        between 0 and full, and broken exactly when empty
#   N7  burning boss    never gets hull, shields or sections back
#   N8  one hex         no hex is under two ships
#   N9  risen ships     a ship that rose this round cannot fire or use its ability, and no side rises more often than it may
#   N10 closed          no volley, blow, scoring pass or reflected hit is left open after an order
#   N11 endings         an ending never changes, a dead boss is a win, and a fleet that is gone has lost
#   N12 damage adds up  the hull a ship lost is what the combat records say, less what the repairs say
#   N13 repairs         Rapid regrowth and Spare frame link of yours mark the ship they repair, for the skills that ask
#   N14 reserves        a ship held off the board is not touched by anything until it arrives
#   BOSS                a boss that is due gives its own faction's Command
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const GUARD := preload("res://tools/ci/check_guard.gd")
const KIT := preload("res://tools/ci/fuzz_kit.gd")
const LINES := 48   # each ordered faction pair, and two real fights with each boss
const STEPS := 40
# The kit's orders, and eight of this suite's own (ready): an ability with something to do, a shot at a ship with a status, a shot at a ship
# with one point of hull, two ships that kill each other, a pinned ship that tries to move, an Eclipse ship that falls and rises, a ram with
# room for its run, and the death of a real boss.
const ORDERS := [["move", 7], ["turn", 3], ["fire", 10], ["called", 3], ["brace", 2], ["think", 3], ["own", 8], ["boss", 9], ["round", 7], ["cover", 3], ["hurt", 4],
	["drain", 3], ["break", 3], ["burn", 3], ["able", 34], ["marked", 16], ["run", 8], ["frail", 6], ["both", 6], ["pin", 5], ["fall", 7]]
const ABLE := ["blink", "evasive", "focus", "frenzy", "ionpulse", "nova", "overburn", "phase", "reclaim", "regrow", "reload", "surge"]   # launch is the 13th, and no order can use it
const MOVERS := ["blink", "evasive", "overburn", "phase"]   # abilities that move a ship or give it movement
const STATUSES := ["fire", "acid", "engine", "shieldOff", "shredded", "regenLock", "pin"]
const LONG := ["Dreadnought", "Super-dreadnought", "Battle-barge", "Bio-titan", "Ark", "Tomb-ark"]   # these cover the hex ahead of them too (RULEBOOK 7.10b)
const BOARD_ONLY := ["cover", "hurt", "drain", "status", "burn"]   # the step sets the board up by hand, so nothing is recorded for the hull it takes

var K
var R:   # the kit loads fresh rules after an error
	get: return K.R
var bad := 0
var _seed_offset: int = 0

func _init() -> void:
	GUARD.arm(self, "fuzz_battle_invariants_check")
	var started := Time.get_ticks_msec()
	K = KIT.new("fuzz_battle_invariants", "res://rules/test/fuzz_battle_invariants_check.gd"); var err: String = K.load_rules()
	if err != "":
		printerr(err); quit(2); return
	var one: Dictionary = KIT.options()
	if one.has("case"):
		var said: String = K.run(func(ops: Array) -> String: return play(int(one.get("seed", 0)), ops), KIT.unpack(one.get("ops", "")))
		print("clean: this line breaks no law" if said == "" else "BROKEN " + said)
		K.close(); quit(1 if said != "" else 0); return
	_seed_offset = KIT.seed_offset(one)
	if _seed_offset > 0: print("seed_offset=%d" % _seed_offset)
	section("each law names the one bad state that breaks it, and a seed always plays the same", c_laws)
	section("%d battles of %d orders between all six factions, 12 of them real boss fights" % [LINES, STEPS], c_battles)
	print("Issue 4696 battle invariants fuzz: %d FAIL, %.1f s" % [bad, (Time.get_ticks_msec() - started) / 1000.0])
	K.close(); quit(1 if bad > 0 else 0)

func section(what: String, test: Callable) -> void:
	var from := Time.get_ticks_msec(); K.seen = {}; K.fails = {}
	var said: String = test.call()
	if not K.fails.is_empty(): said = "lines that broke each law: %s. %s" % [K.fails, said]
	if said == "": print("ok    %s (%.1f s)" % [what, (Time.get_ticks_msec() - from) / 1000.0])
	else: bad += 1; printerr("FAIL  ", what, ": ", said)

# ---------------- the battles ----------------
func start(seed_n: int) -> void:
	var spec: Dictionary = K.battle(seed_n)
	spec["relics"] = [["mirror"], ["coolant"]][seed_n / 6 % 2]   # one sends a hit back after the volley, one costs hull for each ability
	K.deal(spec, true)
	for u in K.P + K.E: u["maxHp"] *= 5 if seed_n % 48 >= 36 else 2; u["hp"] = u["maxHp"]   # they have to live through a longer line than the kit's own
	# The last ship of each side has the ability that is due, or the rare ones would come up in a few battles only.
	for last in [[K.P[-1], ABLE[seed_n % 12]], [K.E[-1], ABLE[(seed_n + 7) % 12]]]:
		last[0].merge({"ab": last[1], "abCd": 0}, true)
		if last[1] == "reload": last[0]["weapons"][0] = R.mkWeapon("torp", "F", {}); last[0]["weapons"][0].merge({"fired": false, "cdLeft": 0, "off": 0}, true)

func play(seed_n: int, ops: Array) -> String:
	start(seed_n)
	for op in ops:
		if R.jt(K.B.get("over")): return ""
		var said := step(op)
		if said != "": return said
	return ""

func c_battles() -> String:
	var stride: int = _seed_offset * LINES
	for seed_n in LINES:
		var eff: int = seed_n + stride
		var ops: Array = KIT.line(eff + 100, ORDERS, STEPS)
		if seed_n >= 36:   # a real boss burns from step 12, or from the start in its second fight, and dies in the last step
			ops[0 if seed_n >= 42 else 12] = ["burn", 0, 0]; ops[-1] = ["slay", ops[-1][1], 0]
		K.hunt("battle", eff, ops, func(line: Array) -> String: return play(eff, line))
	var floor_rows: Dictionary = (each("used ", ABLE, 15).merged(each("hits on a ship with ", STATUSES, 40)).merged(each("your Command, ", commands(), 6)).merged(each("boss Command, ", R.BOSS_CMD.keys(), 6))
		.merged(each("steps on a burning boss, ", R.BOSS_CMD.keys(), 30)).merged({"rams": 60, "blows at a last point of hull": 20, "two ships that killed each other": 15, "ships that rose": 20,
		"steps with a reserve off the board": 30, "orders of a pinned ship": 40, "hits sent back": 15, "repairs that had to be marked": 20, "real bosses killed": 8, "ships whose damage was added up": 3000}))
	if _seed_offset != 0:
		var note: String = K.floors(floor_rows)
		print("info  fuzz_battle_invariants seed_offset=%d coverage (%s)" % [_seed_offset, "all default floors met" if note == "" else "below default floors: " + note])
		return ""
	return K.floors(floor_rows)

func each(what: String, names: Array, floor_n: int) -> Dictionary:   # one floor for each. A shared one would let the common ones hide one that never happens
	var out := {}
	for n in names: out[what + str(n)] = floor_n
	return out

func commands() -> Array:   # what the admirals can order
	var out := {}
	for id in R.ADMIRALS: out[R.ADMIRALS[id]["cmd"]["id"]] = 1
	return out.keys()

# ---------------- one step ----------------
# Some steps first set the board up. The laws compare with the moment after that, just before the one call into the rules.
func step(op: Array) -> String:
	var order := ready(op); var was := look(); var did: String = order.call()
	if did == "" and K.actor == "": return ""
	var said := laws(was, op[0], did)
	if said != "" or op[0] != "fall": return said
	was = look(); did = K.act(["round", 0, 0])   # and the wreck rises
	return laws(was, "round", did)

func ready(op: Array) -> Callable:
	var a: int = op[1]; var b: int = op[2]
	match op[0]:
		"able": return able(a, b)
		"marked": return shoot(a, b, STATUSES[b % STATUSES.size()])
		"frail": return shoot(a, b, "last point of hull")
		"run": return ram(a, b, false)
		"both": return ram(a, b, true) if b % 3 > 0 else counter_fire(a, b)
		"pin": return pinned(a, b)
		"fall": return fall(a, b)
		"slay": return slay(a)
	return func() -> String:
		var used: String = K.act(op); tell(used); return used

func tell(did: String) -> void:   # counts an ability under its own name, whoever used it
	if " ability " in did: K.count("used " + did.get_slice(" ability ", 1))

func nothing() -> String:
	K.actor = ""; return ""

func by(u, did: String, order: Callable) -> Callable:   # one rules call by this ship, said as the kit says it
	return func() -> String:
		K.actor = u["side"]; R.events.clear(); var done: bool = order.call(); R.flush_deferred()
		if not done: return ""
		var said := ("your " if u["side"] == "player" else "enemy ") + did; K.count(said); tell(said); return said

func pick_kind(list: Array, n: int) -> Array:   # the ability first and then the ship, so a rare one comes up as often as a common one
	var kinds := {}
	for u in list: kinds.get_or_add(str(u["ab"]), []).append(u)
	return [] if kinds.is_empty() else kinds[KIT.pick(kinds.keys(), n)]

func able(a: int, b: int) -> Callable:   # any ability on the board, ready again and with something to do
	var u = KIT.pick(pick_kind(K.living().filter(func(x): return x.get("ab") in ABLE), a), a / 13)
	if u == null: return nothing
	var foe = KIT.pick(K.foes_of(u).filter(func(x): return u["ab"] != "ionpulse" or R.z0(x.get("shp")) > 0), b); u["abCd"] = 0; u["braced"] = false
	match u["ab"]:
		"regrow", "reclaim":   # hurt, and not repaired yet in this round
			u["hp"] = minf(u["hp"], ceilf(u["maxHp"] * 0.5))
			for x in K.living(): x.erase("treeRepairedRound"); x["treeRepaired"] = 0
		"surge": u["shp"] = minf(float(R.z0(u.get("shp"))), floorf(float(R.z0(u.get("shMax"))) * 0.5)); R.syncShields(u)
		"ionpulse", "nova":   # a foe in reach
			if foe != null:
				var away := 2 if u["ab"] == "ionpulse" else 5; var ahead: Array = R.DIRS[int(u["facing"])]
				K.settle(foe, u["q"] + away * ahead[0], u["r"] + away * ahead[1], int(foe["facing"]))
		"reload":
			for w in u["weapons"]:
				if w["k"] == "torp": w["cdLeft"] = 3
	return by(u, "ability " + u["ab"], func() -> bool: return K.use(u, b))

func give(t, status: String) -> void:
	match status:
		"fire", "acid": t["st"][status] = 2
		"engine": t["st"]["engine"] = 1
		"shieldOff": t["st"]["shieldOff"] = maxf(2.0, float(R.z0(t["st"].get("shieldOff"))))
		"shredded": t["shredded"] = 0.15
		"regenLock": t["regenLock"] = 1
		"pin":   # as the rules pin a ship. Only theirs are ever pinned
			if t["side"] == "enemy": t["m3Pin"] = K.B["round"]; t["mp"] = 0; t["postMp"] = 0
		"last point of hull":   # never the boss of a real boss fight, whose death ends it
			if not R.jt(t.get("boss")): t["hp"] = 1.0; t["shp"] = 0.0; R.syncShields(t); K.count("blows at a last point of hull")

func shoot(a: int, b: int, status: String) -> Callable:   # the first ship from this one on that has a shot, with its guns ready again
	var ships: Array = K.living()
	for i in ships.size():
		var u = ships[(a + i) % ships.size()]; var shots := []
		if R.jt(u.get("braced")): continue
		for n in u["weapons"].size():
			if u["weapons"][n]["k"] != "torp" and float(R.z0(u["weapons"][n].get("off"))) < 99: u["weapons"][n].merge({"fired": false, "cdLeft": 0, "off": 0}, true)
			for t in K.foes_of(u):
				if R.canFire(u, u["weapons"][n], t): shots.append([n, t])
		if shots.is_empty(): continue
		var shot: Array = KIT.pick(shots, b); give(shot[1], status)
		return by(u, "shot", func() -> bool: return R.fireWeapon(u, shot[0], shot[1]))
	return nothing

func ram(a: int, b: int, fatal: bool) -> Callable:   # with a run of open board in front. In a fatal one both ships are down to their last point of hull
	var u = KIT.pick(K.living(), a); var foes: Array = [] if u == null else K.foes_of(u).filter(func(x): return not fatal or not R.jt(x.get("boss")))
	var t = KIT.pick(foes, b / 3)
	if t == null or (fatal and R.jt(u.get("boss"))): return nothing
	u.merge({"mp": 5.0, "rammed": false, "braced": false, "postFire": false}, true); u["st"]["engine"] = 0; u.erase("m3Pin")
	for f in 6:   # any side the board is open on
		var way: Array = R.DIRS[(b + f) % 6]; K.settle(u, t["q"] - 3 * way[0], t["r"] - 3 * way[1], (b + f) % 6)
		var info = R.ramInfo(u)
		if info != null and is_same(info.t, t): break
	if R.ramInfo(u) == null: return nothing
	if fatal:
		for x in [u, R.ramInfo(u).t]: give(x, "last point of hull")
	return by(u, "ram", func() -> bool: return R.ramUnit(u))

func counter_fire(a: int, b: int) -> Callable:   # a sure shot at a braced ship that fires back, and one point of hull on both
	var u = KIT.pick(K.living().filter(func(x): return not R.jt(x.get("boss"))), a); var t = null if u == null else KIT.pick(K.foes_of(u).filter(func(x): return not R.jt(x.get("boss"))), b)
	if t == null: return nothing
	var w: Dictionary = R.mkWeapon("battery", "T", {}); w.merge({"fired": false, "cdLeft": 0, "off": 0, "shots": 3, "acc": 90, "dmg": 200, "r": 20, "opt": 20}, true)
	u["weapons"][0] = w; u["braced"] = false; t["braced"] = true; t["fx"]["riposte"] = 9
	for x in [u, t]: give(x, "last point of hull")
	return by(u, "shot", func() -> bool: return R.fireWeapon(u, 0, t))

func pinned(a: int, b: int) -> Callable:   # a pinned ship tries everything that could move it
	var u = KIT.pick(pick_kind(K.living("enemy").filter(func(x): return x.get("ab") in MOVERS), a), a / 7)
	if u == null: u = KIT.pick(K.living("enemy"), a)
	if u == null: return nothing
	u.merge({"abCd": 0, "braced": false, "postFire": b % 2 == 0, "rammed": false}, true); give(u, "pin"); K.count("orders of a pinned ship")
	return by(u, "order while pinned", func() -> bool:
		K.use(u, b); R.rotateUnit(u, 1 if b % 4 < 2 else -1); R.ramUnit(u)
		return true)

func fall(a: int, b: int) -> Callable:   # an Eclipse ship is shot down with its fleet's rise still to give, so it will stand up next round
	var u = KIT.pick(K.living().filter(func(x): return x["fac"] == "eclipse" and R.jt(x["t"].get("reanimate")) and not R.jt(x.get("boss")) and not R.jt(x.get("pflag"))), a)
	if u == null: return nothing
	u.erase("reanimated"); u["pyre"] = null; u["abCd"] = 0; K.B["legion"][u["side"]]["used"] = 0
	var killer = KIT.pick(K.foes_of(u), b)
	if killer == null: return nothing
	return by(killer, "kill", func() -> bool: R.killUnit(u, killer); return R.jt(u.get("dead")))

func slay(a: int) -> Callable:   # a real boss dies, and one of your ships with it
	var t = K.boss(); var u = KIT.pick(K.living("player"), a)
	if t == null or u == null or K.B["cfg"]["kind"] != "boss": return nothing
	for f in 6:
		var way: Array = R.DIRS[f]; u.merge({"mp": 5.0, "rammed": false, "braced": false, "postFire": false}, true); u["st"]["engine"] = 0
		K.settle(u, t["q"] - 3 * way[0], t["r"] - 3 * way[1], f)
		if R.ramInfo(u) != null: break
	for x in [u, t]: x["hp"] = 1.0; x["shp"] = 0.0; R.syncShields(x)
	K.count("real bosses killed")
	return by(u, "ram", func() -> bool:
		if not R.ramUnit(u): R.killUnit(t, u)
		return true)

# ---------------- the laws ----------------
func look() -> Dictionary:   # the kit's photo, and what the laws of this suite ask for beside it
	var more := {}
	for u in K.B["units"]:
		var on := STATUSES.filter(func(s): return has(u, s))
		more[u["id"]] = {"hp": float(u["hp"]), "mp": float(R.z0(u.get("mp"))), "post": float(R.z0(u.get("postMp"))), "ev": float(R.z0(u.get("evBuff"))), "cd": u["abCd"], "pin": "pin" in on, "at": [u["q"], u["r"]], "off": R.jt(u.get("treeOff")),
			"dead": R.jt(u.get("dead")), "on": on, "over_hull": layers(u), "held": [u["q"], u["r"], u["facing"], u["hp"], u.get("shp"), u["mp"], u["st"].duplicate()] if R.jt(u.get("treeOff")) else []}
	return {"photo": K.photo(), "more": more, "hits": K.B.get("combat_events", []).size()}

func has(u, status: String) -> bool:
	if status == "pin": return u.get("m3Pin") != null and u["m3Pin"] == K.B["round"]
	return float(R.z0(u.get(status) if status in ["shredded", "regenLock"] else u["st"].get(status))) > 0.0

func layers(u) -> float: return float(R.z0(u.get("overfeedHp"))) + float(R.z0(u.get("tempHp")))   # plate and grown hull, which a hit takes first

# What each side holds, counted here from the tables. The kit asks the rules to fill the sides again, so it agrees with a wrong rule.
func sides(u) -> String:
	if R.jt(u.get("isSq")): return ""
	var T = R.TB; var hull: Array = T.SHIELD_COV[u["cls"] if T.SHIELD_COV.has(u["cls"]) else "Dreadnought"]; var more: Array = T.SHIELD_COV_FAC.get(u["fac"], [0, 0, 0, 0])
	for i in 4:
		var share := clampf(float(hull[i]) + float(more[i]), float(T.SHIELD_COV_MIN), float(T.SHIELD_COV_MAX)); var due: float = R.JSM.jsround(float(R.z0(u.get("shp"))) * share)
		if float(u["sh"][i]) != due: return "N3: %s %s %s: side %d holds %s, and its share of %s shields is %s" % [u["side"], u["tpl"], u["id"], i, u["sh"][i], u.get("shp"), due]
	return ""

func laws(was: Dictionary, kind: String, did: String) -> String:
	var wrong := ""   # before the kit, which fills the sides again. Told after it, because an engine error comes first
	for u in K.B["units"]:
		if wrong == "": wrong = sides(u)
	var said: String = K.broken_law(was["photo"])
	if said.begins_with("N12:"): return "BOSS:" + said.trim_prefix("N12:")   # the kit's name for it. Here N12 is about damage
	if said != "" or wrong != "": return said if said != "" else wrong
	var B: Dictionary = K.B; var over := R.jt(B.get("over")) as bool; var hits := {}; var healed := {}; var seats := {}; var fallen := 0
	for hit in B.get("combat_events", []).slice(was["hits"]):
		var id: String = hit["target_ship_id"]; hits[id] = float(hits.get(id, 0.0)) + float(hit["hull_applied"])
		for status in was["more"].get(id, {}).get("on", []): K.count("hits on a ship with " + status)
	for ev in R.events:
		match ev["t"]:
			"heal": healed[ev["unit"]] = float(healed.get(ev["unit"], 0.0)) + float(ev["amount"])
			"death_save":   # held at a last point of hull, or back from its wreck. Eclipse repairs in the same round would hide a rise with no hull
				healed[ev["unit"]] = INF
				if not float(ev["hp"]) > 0.0: return "N2: %s came back with %s hull" % [ev["unit"], ev["hp"]]
			"risen": K.count("ships that rose")
			"ram": K.count("rams")
			"reflect": K.count("hits sent back", int(ev["kind"] == "mirror"))
	for u in B["units"]:
		var old: Dictionary = was["more"].get(u["id"], {}); var dead := R.jt(u.get("dead")) as bool; var who := "%s %s %s" % [u["side"], u["tpl"], u["id"]]
		if u.get("sec") is Dictionary:
			for k in u["sec"]:
				if not is_finite(float(u["sec"][k]["max"])): return "N1: %s: the most its %s holds is %s" % [who, k, u["sec"][k]["max"]]
		if float(u["hp"]) < 0.0 or (dead and u["hp"] != 0 and not R.jt(u.get("fled")) and not R.jt(u.get("exited"))): return "N2: %s: %s hull on a dead ship that did not leave the field" % [who, u["hp"]]
		if not dead and not R.jt(u.get("treeOff")) and not R.jt(u.get("isSq")):
			for ahead in 2 if u["cls"] in LONG else 1:
				var way: Array = R.DIRS[int(u["facing"])]; var hex: String = R.hkey(u["q"] + ahead * way[0], u["r"] + ahead * way[1])
				if seats.has(hex): return "N8: %s stands on %s, and so does %s" % [who, hex, seats[hex]]
				seats[hex] = who
		if not over and not dead and u.get("risen") != null and u["risen"] == B["round"]:
			if not R.readyList(u).is_empty() or R.canAbility(u): return "N9: %s rose this round and can already act" % who
		if u.has("_mirrorEntry"): return "N10: %s: a hit to send back was left on it" % who
		if dead and not old.get("dead", true): fallen += 1
		if old.is_empty(): continue
		if old["off"] and R.jt(u.get("treeOff")) and kind != "round":
			K.count("steps with a reserve off the board")
			var held := [u["q"], u["r"], u["facing"], u["hp"], u.get("shp"), u["mp"], u["st"]]
			if held != old["held"]: return "N14: %s is off the board, and it went from %s to %s" % [who, old["held"], held]
		if dead or old["dead"]: continue
		if kind != "round" and old["pin"]:
			if float(R.z0(u.get("mp"))) > old["mp"] or float(R.z0(u.get("postMp"))) > old["post"]: return "N4: %s is pinned, and its movement went from %s and %s to %s and %s" % [who, old["mp"], old["post"], u["mp"], u.get("postMp")]
			if [u["q"], u["r"]] != old["at"]: return "N4: %s is pinned, and it went from %s to %s" % [who, old["at"], [u["q"], u["r"]]]
		var ev := float(R.z0(u.get("evBuff")))
		if kind != "round" and ev < old["ev"]: return "N5: %s: its evasion fell from %s to %s in the middle of a round" % [who, old["ev"], ev]
		if kind in BOARD_ONLY or healed.get(u["id"]) == INF or old["over_hull"] > 0.0 or layers(u) > 0.0: continue
		var lost: float = old["hp"] - float(u["hp"]); var owed: float = hits.get(u["id"], 0.0) - healed.get(u["id"], 0.0); K.count("ships whose damage was added up")
		if healed.has(u["id"]) and hits.get(u["id"], 0.0) >= old["hp"]: continue   # down and fed back up in one blow. A record holds no more than the hull there was
		if lost < owed and kind in ["round", "own", "boss"]: continue   # a new round and a Command can also repair without a record of it
		if absf(lost - owed) > 0.001: return "N12: %s went from %s hull to %s. The records say hits of %s and repairs of %s" % [who, old["hp"], u["hp"], hits.get(u["id"], 0.0), healed.get(u["id"], 0.0)]
	for side in B["legion"]:
		if B["legion"][side]["used"] > B["legion"][side]["max"]: return "N9: the %s side has %s" % [side, B["legion"][side]]
	if B.get("mirrorQ") is Array: return "N10: %d hits to send back were left waiting" % B["mirrorQ"].size()
	if B["cfg"]["kind"] == "boss" and K.boss() == null and str(B.get("over")) != "win": return "N11: the boss is dead, and the battle is %s" % B.get("over")
	if kind == "both" and fallen >= 2: K.count("two ships that killed each other")
	return repairs(was, did)

func repairs(was: Dictionary, did: String) -> String:
	if did != "your ability regrow" and did != "your ability reclaim": return evades(was, did)
	for u in K.P:
		if float(u["hp"]) <= was["more"][u["id"]]["hp"]: continue
		K.count("repairs that had to be marked")
		if u.get("treeRepairedRound") != K.B["round"]: return "N13: %s repaired %s from %s hull to %s and left no mark" % [did, u["tpl"], was["more"][u["id"]]["hp"], u["hp"]]
	return ""

func evades(was: Dictionary, did: String) -> String:
	if not did.ends_with("ability evasive"): return ""
	for u in K.living():
		var old: Dictionary = was["more"][u["id"]]; var ev := float(R.z0(u.get("evBuff")))
		if u["ab"] != "evasive" or old["cd"] > 0 or not u["abCd"] > 0: continue   # only the ship that used it now. Another one at its limit proves nothing
		return "" if ev > old["ev"] or ev >= float(R.TB.FX_CAPS.ev) else "N5: %s gave %s no evasion, and it could still take some" % [did, u["id"]]
	return "N5: %s, and no ship has it on cooldown" % did

# ---------------- each law can fail ----------------
func c_laws() -> String:
	var plants := {
		"N1 hull": func(p, _e): p["hp"] = NAN, "N1 section": func(p, _e): p["sec"]["mid"]["max"] = INF, "N1 gun": func(_p, e): e["weapons"][0]["dmg"] = NAN,
		"N2 over": func(p, _e): p["hp"] = p["maxHp"] + 1.0, "N2 zombie": func(p, _e): p["hp"] = 0.0, "N2 dead": func(p, _e): p["dead"] = true; p["hp"] = 5.0, "N2 rose": func(p, _e): R.emit_structured({"t": "death_save", "unit": p["id"], "hp": 0}),
		"N3 below": func(_p, e): e["shp"] = -1.0, "N3 over": func(_p, e): e["shp"] = e["shMax"] + 1.0, "N3 sides": func(p, _e): p["sh"][1] += 1.0,
		"N3 share": func(p, _e): p["cov"] = [1.0, 1.0, 1.0, 1.0]; R.syncShields(p),   # the rules agree with themselves, and the share is wrong
		"N4 below": func(p, _e): p["mp"] = -1.0, "N4 pinned": func(_p, e): e["mp"] = 2.0, "N4 pinned after firing": func(_p, e): e["postMp"] = 1.0, "N4 pinned and moved": func(_p, e): K.settle(e, e["q"] + 2, e["r"], e["facing"]),
		"N5 shred": func(p, _e): p["shredded"] = 0.2, "N5 cap": func(p, _e): p["evBuff"] = 51.0, "N5 fell": func(p, _e): p["evBuff"] = 5.0, "N6 over": func(p, _e): p["sec"]["mid"]["hp"] += 1.0, "N6 broken": func(p, _e): p["sec"]["eng"]["broken"] = true,
		"N7 hull": func(_p, e): e["hp"] += 5.0, "N7 shields": func(_p, e): e["shp"] += 5.0; R.syncShields(e), "N8": func(p, e): K.put(p, e["q"], e["r"]),
		"N9 legion": func(_p, _e): K.B["legion"]["enemy"]["used"] = 3,
		"N10 volley": func(_p, _e): K.B["volleyMul"] = {"side": "enemy", "m": 1.0}, "N10 blow": func(_p, _e): R._end_hold = true, "N10 pierce": func(p, _e): p["_treePierce"] = 1,
		"N10 waiting": func(_p, _e): K.B["mirrorQ"] = [], "N10 entry": func(p, _e): p["_mirrorEntry"] = {},
		"N11 changed": func(_p, _e): K.B["over"] = "loss", "N11 boss": func(_p, e): e["dead"] = true; e["hp"] = 0, "N12 lost": func(p, _e): p["hp"] -= 3.0, "N12 gained": func(p, _e): p["hp"] += 3.0,
		"N14 hurt": func(_p, _e): K.P[1]["hp"] -= 1.0, "N14 fire": func(_p, _e): K.P[1]["st"]["fire"] = 2, "N14 moved": func(_p, _e): K.P[1]["mp"] += 1.0}
	var crystal := {"seed": 7, "admiral": "vaelen", "fleet": ["i_song", "i_wisp"], "fac": "glasswrights", "enemies": ["i_boss", "i_song"], "kind": "boss", "lineage": {"id": "vaelen", "picks": ["A:2:0"], "capstone": 1, "mastery": 3}}
	for name in plants:
		K.deal(crystal, true); K.act(["burn", 0, 0])
		var p = K.P[0]; var e = K.E[0]; p["hp"] -= 10.0; p["evBuff"] = 10.0; e["sec"]["prow"]["hp"] -= 2.0; give(e, "pin"); K.P[1]["treeOff"] = 1
		if name == "N11 changed": K.B["over"] = "win"
		var was := look(); var clean := laws(was, "fire", "")
		if clean != "": return "fixture: before %s is planted: %s" % [name, clean]
		plants[name].call(p, e); var said := laws(was, "fire", "")
		if KIT.law_of(said) != name.get_slice(" ", 0): return "%s was planted, and the suite says \"%s\"" % [name, said]
	# The two laws about what one ability leaves behind.
	for ab in ["regrow", "reclaim", "evasive"]:
		for fault in [false, true]:
			K.deal(crystal, true); var u: Dictionary = K.P[0]; u.merge({"ab": ab, "abCd": 0}, true); u["hp"] = ceilf(u["maxHp"] * 0.5); u.erase("treeRepairedRound")
			if ab == "evasive": K.P[1].merge({"ab": ab, "abCd": 2, "evBuff": float(R.TB.FX_CAPS.ev)}, true)   # one that used it before and is at its limit
			var was := look()
			var did: String = by(u, "ability " + ab, func() -> bool: return K.use(u, 0)).call()
			if fault: u["treeRepairedRound"] = null; u["evBuff"] = 0.0
			var said := laws(was, "able", did); var law := "N5" if ab == "evasive" else "N13"
			if did != "your ability " + ab or KIT.law_of(said) != (law if fault else ""): return "%s %s a fault says \"%s\", after \"%s\"" % [ab, "with" if fault else "without", said, did]
	# One seed is one battle.
	for seed_n in [8, 40]:
		var prints := []
		for n in 2:
			var said := play(seed_n, KIT.line(seed_n + 100, ORDERS, 20)); prints.append(K.fingerprint())
			if said != "": return "seed %d: %s" % [seed_n, said]
		if prints[0] != prints[1]: return "seed %d plays out in two ways" % seed_n
	return ""
