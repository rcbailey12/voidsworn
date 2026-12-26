# Issue 4616 (Burn 6, step 3), fuzz suite 1: an enemy ship never gains from your admiral's skills, Command or marks, a burning boss
# never repairs, and random battles between all six factions keep the laws in godot/tools/ci/fuzz_kit.gd.
#   godot --headless --path godot --script res://rules/test/fuzz_side_guard_test.gd
# A failure prints the seed, the law, the shortest line that still breaks it and the command that replays that line alone.
# Fixed seeds and fixed counts. The floors at the end fail the run if the lines stop doing what they are meant to test.
#   S1 inert         while you give no Command, a boss Command plays out exactly as it does without your Command skill
#   S2 never helps   no skill or mark of yours raises an enemy gun's aim or damage, or the reach, ram or dodge of an enemy ship. A blow
#                    from an enemy costs you no more because of your skills, and yours costs an enemy no less
#   S3 marks         your bonuses sit only on your ships, your debuffs and named targets only on theirs
#   S4 text          the reasons the hover gives for an enemy shot are never better because of your skill
#   S5 yours alone   only your own order spends your Command, and nothing an enemy does touches its rider, a volley you hold
#                    for later or a skill of your guns that works once
#   S6 a fair pair   in each skill and boss pair the boss really gave its Command
#   N0 to N12        the kit's own laws: no errors, real numbers, hull, shield, section and movement bounds, burning bosses, endings,
#                    and a boss that is due gives its own faction's Command
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const GUARD := preload("res://tools/ci/check_guard.gd")
const KIT := preload("res://tools/ci/fuzz_kit.gd")
const BATTLES := 48
const BATTLE_STEPS := 34
const BURNING_LINES := 24   # each of the 12 real boss fights twice, with the boss burning from the first step
const BURNING_STEPS := 24

# Their cards promise something outside your Command, so a boss fight may differ and S1 skips them. S2 to S5 still hold.
const PASSIVE := {
	"fleetElsewhere": "the first enemy shot at your fleet moves it", "nothingBroken": "the first section you would lose is restored",
	"refuseHoles": "your worst ship regrows each round", "wideNet": "a wider sync radius", "secondVolley": "one more synced ship may fire",
	"sharedSolution": "synced ships share their aim", "coldDrill": "a synced ship that held still aims better",
	"rollingFire": "a synced kill hands on a shot", "ironTempo": "a new sync hub steps up", "livingRelay": "the flagship is a sync hub"}
# What your skills and riders put on an enemy ship to hurt it. Every other tree, m3 and rider mark is a gain, so it is yours alone.
const DEBUFFS := ["treeAcidAim", "treeAimDebuff", "treeFlakDown", "treeHitBattle", "treeKnifeRound", "treeWardOnce", "m3NoBrace", "m3PdOff", "m3Pin", "m3Strip", "m3StripR", "m3WardR",
	"riderAimDown", "riderEvDown", "riderStripR"]
const ONCE := ["smileUsed", "standardUsed", "ledgerUsed", "frameZeroUsed", "grandUsed"]   # skills of your guns that work once
const BOTH_SIDES := ["riderFxR"]   # the round of the last callout over a ship, either side
const LINE := {"sunward": ["penitent", "warden"], "hullbreakers": ["c_reaver", "c_raider"], "glasswrights": ["i_song", "i_wisp"], "eclipse": ["d_harvester", "d_jackal"], "chorus": ["b_spitter", "b_razor"], "meridian": ["h_dominion", "h_picket"]}
const SETUP := [["cover", 3], ["storm", 2], ["hurt", 4], ["drain", 3], ["moved", 3], ["face", 4], ["near", 1]]

var K
var R:   # the kit loads fresh rules after an error
	get: return K.R
var baselines := {}
var probe := {}   # the gun for the questions about dodging and blows
var bad := 0
var owners := {}   # a mark's name -> the side it belongs to

func _init() -> void:
	GUARD.arm(self, "fuzz_side_guard_test", 90)
	var started := Time.get_ticks_msec()
	K = KIT.new("fuzz_side_guard", "res://rules/test/fuzz_side_guard_test.gd"); var err: String = K.load_rules()
	if err != "":
		printerr(err); quit(2); return
	var one: Dictionary = KIT.options()
	if one.has("case"):
		var said: String = K.run(func(ops: Array) -> String: return player(one["case"]).call(one["case"], int(one.get("seed", 0)), ops), KIT.unpack(one.get("ops", "")))
		print("clean: this line breaks no law" if said == "" else "BROKEN " + said)
		K.close(); quit(1 if said != "" else 0); return
	section("the kit catches each kind of planted bad state, shrinks a line and replays a seed", c_kit)
	section("every admiral skill against the boss Commands, with and without your own Command", c_skills)
	section("%d battles between all six factions, 12 of them real boss fights, and %d lines against a burning boss" % [BATTLES, BURNING_LINES], c_battles)
	print("Issue 4616 side guard fuzz: %d FAIL, %.1f s" % [bad, (Time.get_ticks_msec() - started) / 1000.0])
	K.close(); quit(1 if bad > 0 else 0)

func section(what: String, test: Callable) -> void:
	var from := Time.get_ticks_msec(); K.seen = {}; K.fails = {}
	var said: String = test.call()
	if not K.fails.is_empty(): said = "lines that broke each law: %s. %s" % [K.fails, said]
	if said == "": print("ok    %s (%.1f s)" % [what, (Time.get_ticks_msec() - from) / 1000.0])
	else: bad += 1; printerr("FAIL  ", what, ": ", said)

func player(case: String) -> Callable: return play_battle if case == "battle" else play_skill
func hunt(case: String, seed_n: int, ops: Array) -> void:
	K.hunt(case, seed_n, ops, func(line: Array) -> String: return player(case).call(case, seed_n, line))

# ---------------- the laws about sides ----------------
func bare(ask: Callable) -> Variant:   # the same question in the same battle, with no admiral skill
	var tree = K.B["tree"]; K.B["tree"] = []
	var got = ask.call(); K.B["tree"] = tree
	return got

# S2 and S4, asked and not played: one enemy gun at one of your ships, in and out of their volley. For S2 your skill's mark is
# also put on your own ship, where no rule may ever turn it against you.
func never_helps(e, w: Dictionary, t, words := false) -> String:
	var B: Dictionary = K.B; var volley = B.get("volleyMul"); var flaw = B.get("treeFlaw"); var said := ""; var theirs := {"side": "enemy", "m": 1.0}
	for their_volley in [theirs] if words else [null, theirs]:
		B["volleyMul"] = their_volley; B["treeFlaw"] = t["id"]
		var aim := func(): return R.hitChance(e, w, t)
		var force := func(): return R.dmgMult(e, w, t, false)
		var with := [aim.call(), force.call()]; var without := [bare(aim), bare(force)]; K.count("enemy shots asked about")
		if with[0] > without[0] + 1e-9 or with[1] > without[1] + 1e-9:
			said = "S2: their %s %s has %.1f aim and x%.3f damage against your %s, and %.1f and x%.3f without your skills" % [e["tpl"], w["k"], with[0], with[1], t["tpl"], without[0], without[1]]; break
		if not words: continue
		var why := func(): return reasons(e, w, t)
		var told: Dictionary = why.call(); var plain: Dictionary = bare(why)
		for txt in plain.merged(told):
			if told.get(txt, 0.0) > plain.get(txt, 0.0): said = "S4: the hover gives their shot \"%s\" %s, and %s without your skills" % [txt, told.get(txt, 0.0), plain.get(txt, 0.0)]
		if said != "": break
	B["volleyMul"] = volley; B["treeFlaw"] = flaw
	return said

# S2 for all that is not aim: how many places their ship can reach, how hard it rams, and how well it dodges your gun.
func no_gain(e, t) -> String:
	var at: Dictionary = e.duplicate(); at.merge({"mp": 2, "turnsLeft": 1, "postFire": null}, true)   # a short move, as if it had not fired
	var asks := {"places it can reach": func(): return R.computeReach(at, true)["states"].size(), "ram damage": func(): return R.ramEstimate(e, t)["dmg"],
		"dodge": func(): return 100.0 - R.hitChance(t, probe, e)}
	for what in asks:
		var with = asks[what].call(); var without = bare(asks[what])
		if with > without + 1e-9: return "S2: their %s has %s %s, and %s without your skills" % [e["tpl"], with, what, without]
	return ""

# S2 for a blow that lands, played twice with the same dice: all it costs the target, with your skills and without. A light one is a
# critical hit. A heavy one misses that by a hair, empties the shield and breaks a section.
func blow(by, t) -> String:
	var B: Dictionary = K.B; var ship: Dictionary = t.duplicate(true); var hand: Dictionary = by.duplicate(true); var once: Dictionary = B["tr"].duplicate(true)
	once.merge({"glassUsed": 0, "columnUsed": 0, "bellUsed": 0, "nothingSaved": 0}, true)
	B["treeShiftDown"] = null; B["treePlate"] = null   # by their cards these two move cover from some of your ships to another
	for sure in [true, false]:
		var cost := func() -> float:
			for back in [[t, ship], [by, hand], [B["tr"], once]]: back[0].clear(); back[0].merge(back[1].duplicate(true))
			t["hp"] = 4000.0; t["shp"] = minf(1.0, float(R.z0(t.get("shMax")))); R.syncShields(t); by["crit"] = 0.0
			R.rng.rnd_seed(7); var luck: float = R.rng.rnd() * 100.0; R.rng.rnd_seed(7)
			var from: float = float(t["hp"]) + float(t["shp"]) + K._sections(t)
			R.applyHit(by, probe.merged({"crit": 1000.0 if sure else luck - 0.5}, true), t, 40.0 if sure else 500.0, 0)
			return from - float(t["hp"]) - float(R.z0(t.get("shp"))) - K._sections(t) + t["weapons"].reduce(func(sum, w): return sum + float(R.z0(w.get("off"))), 0.0)
		var with: float = cost.call(); var without: float = bare(cost)
		if by["side"] == "enemy" and with > without + 1e-9: return "S2: a blow from their %s costs your %s %s, and %s without your skills" % [by["tpl"], t["tpl"], with, without]
		if by["side"] == "player" and with < without - 1e-9: return "S2: your blow costs their %s %s, and %s without your skills" % [t["tpl"], with, without]
	return ""

# The named parts. Left out are the lines that only make the sum come out, and Surge, which the hover drops at the 5% floor.
func reasons(e, w: Dictionary, t) -> Dictionary:
	var out := {}
	for part in R.hitWhy(e, w, t):
		if not part["txt"] in ["Rounding", "Capped at 95%", "Never below 5%", "Target's fleet on Surge"] and not part["txt"].begins_with("Other effects"): out[part["txt"]] = part["v"]
	return out

func stray_mark() -> String:   # S3
	var B: Dictionary = K.B; var side := {}
	for u in B["units"]:
		side[u["id"]] = u["side"]
		for k in u:
			var whose = owners.get(k)
			if whose == null: whose = owner_of(k); owners[k] = whose
			if whose != "" and whose != u["side"] and R.jt(u[k]): return "S3: %s ship %s carries %s = %s" % [u["side"], u["tpl"], k, u[k]]
	var tr: Dictionary = B["tr"] if B.get("tr") is Dictionary else {}
	var named := {"treeFlaw": B.get("treeFlaw"), "treeFlakSkip": B.get("treeFlakSkip"), "sunTarget": tr.get("sunTarget"), "grandTarget": tr.get("grandTarget"), "firstStopTarget": tr.get("firstStopTarget"), "beacon": id_in(tr.get("beacon"))}
	for k in ["treePrey", "treeNamedPrey", "treeFiled", "treeRazorPrey", "treeLens"]: named[k] = id_in(B.get(k))
	for k in named:
		if named[k] != null and side.get(named[k]) != "enemy": return "S3: %s names your own ship %s" % [k, named[k]]
	for k in ["treePlate", "treeWeakShip", "treeShiftUp", "treeShiftDown"]:
		if id_in(B.get(k)) != null and side.get(id_in(B.get(k))) != "player": return "S3: %s names their ship %s" % [k, id_in(B.get(k))]
	for k in ["volleyHits", "volleyShips", "burnStays", "iterKill"]:
		if not tr.get(k) is Dictionary: continue
		for id in tr[k]:
			if R.jt(tr[k][id]) and side.get(id) != "enemy": return "S3: %s counts hits on your own ship %s" % [k, id]
	return ""

func owner_of(key: String) -> String:   # "" for anything that is no mark
	if key in DEBUFFS: return "enemy"
	if key in BOTH_SIDES: return ""
	return "player" if key.begins_with("tree") or key.begins_with("m3") or key.begins_with("rider") or key in ["ironCarry", "burnCarry"] else ""

func id_in(mark) -> Variant: return mark.get("id") if mark is Dictionary else null

func yours() -> Dictionary:   # S5: what only you may spend
	var B: Dictionary = K.B; var usage = B.get("usage"); var rider = B.get("rider")
	return {"Command": [B.get("cmdUsed"), B.get("spareUsed"), B["cmd"].duplicate() if B.get("cmd") is Dictionary else null, usage["cmd"] if usage is Dictionary else null],
		"rider": [rider.get("k"), rider.get("r")] if rider is Dictionary else null, "held orders": B["treePending"].size() if B.get("treePending") is Array else 0,
		"once-only shots": ONCE.map(func(k): return R.z0(B["tr"].get(k)) if B.get("tr") is Dictionary else 0.0)}

# Asked after everything but your own Command. Your ships and a new round may use the rider and the held orders, never the Command.
func spent(before: Dictionary, by: String, may_hold: bool) -> String:
	var now := yours()
	for k in now:
		if now[k] != before[k] and (k == "Command" or not may_hold): return "S5: %s changed your %s from %s to %s" % [by, k, before[k], now[k]]
	return ""

func command_sides() -> String:
	var B: Dictionary = K.B
	if B.get("cmd") is Dictionary and B["cmd"]["side"] != "player": return "S5: your Command is recorded for the %s side" % B["cmd"]["side"]
	if B.get("cmdE") is Dictionary and B["cmdE"]["side"] != "enemy": return "S5: the boss Command is recorded for the %s side" % B["cmdE"]["side"]
	if R.canCommand("enemy") or R.commandFor("enemy") != null: return "S5: the enemy may give your admiral's Command"
	return ""

# ---------------- 1 the kit ----------------
func c_kit() -> String:
	var ops: Array = KIT.line(5, KIT.ORDERS, 40)
	if KIT.unpack(KIT.pack(ops)) != ops: return "a line does not survive being printed and read back"
	var needs := func(line: Array) -> String:   # breaks only while a boss Command comes after your own
		var kinds := line.map(func(o): return o[0]); var own := kinds.find("own")
		return "X1: planted" if own >= 0 and kinds.find("boss", own) > own else ""
	var long: Array = KIT.line(1, KIT.ORDERS, 40) + [["own", 1, 2]] + KIT.line(2, KIT.ORDERS, 39) + [["boss", 3, 4]]
	var short: Array = KIT.shrink(long, "X1", needs)
	if short.map(func(o): return o[0]) != ["own", "boss"]: return "81 steps shrink to %s, not to own and boss" % KIT.pack(short)
	for seed_n in [0, 41]:
		var prints := []
		for n in 2:
			var said := play_battle("battle", seed_n, KIT.line(seed_n, KIT.ORDERS, 30)); prints.append(K.fingerprint())
			if said != "": return "seed %d: %s" % [seed_n, said]
		if prints[0] != prints[1]: return "seed %d plays out in two ways" % seed_n
	# Every law must be able to fail. One bad value goes into a healthy boss fight, and the right law has to name it.
	var plants := {
		"N1 hull": func(p, _e): p["hp"] = NAN, "N1 gun": func(_p, e): e["weapons"][0]["dmg"] = INF, "N2 over": func(p, _e): p["hp"] = p["maxHp"] + 1.0, "N2 zombie": func(p, _e): p["hp"] = 0.0,
		"N3 below": func(_p, e): e["shp"] = -1.0, "N3 over": func(_p, e): e["shp"] = e["shMax"] + 1.0, "N3 sides": func(p, _e): p["sh"][0] += 1.0, "N4": func(p, _e): p["mp"] = -1.0, "N5 shred": func(p, _e): p["shredded"] = 0.3,
		"N5 evasion": func(p, _e): p["evBuff"] = 60.0, "N6 over": func(p, _e): p["sec"]["mid"]["hp"] += 1.0, "N6 broken": func(p, _e): p["sec"]["eng"]["hp"] = 0.0,
		"N7 shields": func(_p, e): e["shp"] += 5.0; R.syncShields(e), "N7 hull": func(_p, e): e["hp"] += 5.0, "N7 section": func(_p, e): e["sec"]["prow"]["hp"] += 1.0,
		"N10": func(_p, _e): K.B["volleyMul"] = {"side": "enemy", "m": 1.0}, "N11": func(_p, _e): K.B["over"] = "loss",
		"S3 gain": func(_p, e): e["treeRepaired"] = 1, "S3 debuff": func(p, _e): p["m3Strip"] = 0.1, "S3 flaw": func(p, _e): K.B["treeFlaw"] = p["id"], "S3 count": func(p, _e): K.B["tr"]["volleyHits"][p["id"]] = 3,
		"S5": func(_p, _e): K.B["cmdE"] = {"id": "iron", "side": "player", "round": 1, "tier": 1},
		"N12": func(_p, e): e["t"] = e["t"].duplicate(true); e["t"]["boss"] = false; K.act(["boss", 0, 0])}
	for name in plants:
		K.deal({"seed": 7, "admiral": "vaelen", "fleet": ["i_song", "i_wisp"], "fac": "glasswrights", "enemies": ["i_boss", "i_song"], "kind": "boss", "lineage": {"id": "vaelen", "picks": ["A:2:0"], "capstone": 1, "mastery": 3}}, true)
		K.act(["burn", 0, 0])
		var p = K.P[0]; var e = K.E[0]; e["sec"]["prow"]["hp"] -= 2.0; K.B["over"] = "win" if name == "N11" else null
		var was: Dictionary = K.photo(); var clean := state_fault(was)
		if clean != "" or not R.jt(e.get("burning")): return "fixture: before %s is planted: %s" % [name, clean]
		plants[name].call(p, e); var said := state_fault(was)
		if KIT.law_of(said) != name.get_slice(" ", 0): return "%s was planted, and the kit says \"%s\"" % [name, said]
	# Every faction's boss Command has to do something. Their ships are hurt, without shields and with empty tubes, so each one can.
	for i in 6:
		K.deal(K.battle(36 + i), true); var fac: String = K.E[0]["fac"]
		for e in K.E:
			e["hp"] = ceilf(float(e["maxHp"]) * 0.8); e["shp"] = 0.0; R.syncShields(e)
			for w in e["weapons"]: w["cdLeft"] = 3 if w["k"] == "torp" else 0
		var was: int = K.fingerprint(); var gave: bool = K.boss_command()
		if not gave or K.fingerprint() == was: return "the %s boss Command %s" % [fac, "changed nothing" if gave else "never came"]
	# S5 for each ability there is. A rare one may not come up in the random battles. Wings have no order: a new round launches them.
	for ab in R.ABILITIES:
		if ab == "launch": continue
		var hull: String = R.HULLS.keys().filter(func(id): return R.HULLS[id].get("ab") == ab)[0]
		K.deal({"seed": 7, "admiral": "vaelen", "fleet": ["i_song", "i_wisp"], "fac": R.HULLS[hull]["fac"], "enemies": [hull, hull]})
		var e: Dictionary = K.E[0]; K.settle(e, K.P[0]["q"] + 3, K.P[0]["r"], 3); e["hp"] = ceilf(float(e["maxHp"]) * 0.5); K.E[1]["hp"] = e["hp"]
		for w in e["weapons"]: w["cdLeft"] = 3 if w["k"] == "torp" else 0
		var before := yours(); var gave: bool = K.use(e, 0); var said := spent(before, "enemy ability " + ab, false)
		if not gave or said != "": return said if gave else "an enemy %s could not use %s" % [hull, ab]
	# S5 from inside the rules calls, as a missing side test would do it: one kind of enemy act spends your Command.
	var acts := {"ability": "ability", "think": "ability", "fire": "fire", "move": "move", "turn": "rotate", "ram": "ram", "brace": "order"}
	for kind in acts:
		R.hook_cb = func(what, u): if what == acts[kind] and u is Dictionary and u["side"] == "enemy": K.B["cmdUsed"] = true
		var said := play_battle("battle", 36, [["own", 0, 0]] + KIT.line(3, [[kind, 1]], 40)); R.hook_cb = null
		if KIT.law_of(said) != "S5" or not "enemy" in said: return "an enemy %s spent your Command, and the suite says \"%s\"" % [kind, said]
	return ""

func state_fault(was: Dictionary) -> String:
	for said in [K.broken_law(was), stray_mark(), command_sides()]:
		if said != "": return said
	return ""

# ---------------- 2 one skill, one boss ----------------
func bosses_for(id: String, n: int) -> Array:   # the factions whose boss gives this Command, or one of the six when none does
	var same: Array = R.BOSS_CMD.keys().filter(func(fac): return R.BOSS_CMD[fac]["id"] == id)
	return same if not same.is_empty() else [KIT.FACTIONS[n % 6]]

func of_command(key: String) -> bool: return ":A:" in key or ":cap:" in key

func c_skills() -> String:   # read from the tables, so a new skill is tested the day it is added
	var asked := {}; var turn := 0
	for key in R.TREE_FX:
		var skill: String = R.TREE_FX[key]["k"]; var adm: String = key.get_slice(":", 0)
		if not of_command(key):   # four admirals share each fleet and flagship skill
			if asked.has(skill): continue
			asked[skill] = 1
		var at: int = R.ADMIRALS.keys().find(adm); turn += 1
		for foe in bosses_for(R.ADMIRALS[adm]["cmd"]["id"], at) if of_command(key) else bosses_for("", turn):
			K.count("skill and boss pairs")
			var seed_n: int = at * 6 + KIT.FACTIONS.find(foe)   # each admiral and boss meet in a spot of their own
			# Chance never decides where the ships stand: many skills ask for a ship beside another, one behind it or one that held still.
			var ops: Array = KIT.line(seed_n, SETUP, 6) + [["cover", seed_n, seed_n / 6], ["still", 0, 0], ["near", 1, 0], ["far", 0, 0], ["storm", seed_n / 2, 0], ["boss", 0, 0]] + KIT.line(seed_n + 1000, [["shot", 1]], 3)
			ops += [["behind", 0, 0], ["storm", seed_n / 2, 0], ["boss", 0, 0], ["shot", 0, 0]]
			if of_command(key): ops += [["own", 0, 0], ["boss", 0, 0], ["own", 0, 0]] + KIT.line(seed_n + 2000, [["shot", 1]], 3)   # then yours before theirs, and after
			hunt("%s/%s" % [key, foe], seed_n, ops)
	return K.floors(each({"boss Command, ": 35, "played with and without, ": 14}, R.BOSS_CMD.keys()).merged(each({"your Command, ": 30}, commands())).merged({"skill and boss pairs": 200, "both Commands in one round": 170,
		"three hits on one shielded ship": 70, "enemy shots at a ship in cover": 500, "enemy shots from a storm": 350, "enemy shots asked about": 2000,
		"their ship beside yours": 200, "their ship behind yours": 200, "blows with and without your skills": 200}))

# One floor for each faction or Command. A shared one would let the busy ones hide one that never happens.
func each(rows: Dictionary, names: Array) -> Dictionary:
	var out := {}
	for what in rows:
		for n in names: out[what + n] = rows[what]
	return out

func commands() -> Array:   # what the admirals can order
	var out := {}
	for id in R.ADMIRALS: out[R.ADMIRALS[id]["cmd"]["id"]] = 1
	return out.keys()

func play_skill(case: String, seed_n: int, ops: Array) -> String:
	var key := case.get_slice("/", 0); var foe := case.get_slice("/", 1)
	var with := skill_run(key, foe, seed_n, ops, true); var first := ops.map(func(o): return o[0]).find("own")
	if with["said"] != "" or not of_command(key) or R.TREE_FX[key]["k"] in PASSIVE: return with["said"]
	var alone: Array = ops if first < 0 else ops.slice(0, first)   # S1 is about the part before you give a Command
	if with["acted"] > 0: return "S1: %s acted %d times, and you gave no Command" % [R.treeName(key), with["acted"]]
	var at := "%s/%s/%d/%s" % [key.get_slice(":", 0), foe, seed_n, KIT.pack(alone)]   # one admiral's fleet is the same for every skill
	if not baselines.has(at): baselines[at] = skill_run(key, foe, seed_n, alone, false)
	if baselines[at]["said"] != "": return baselines[at]["said"]
	K.count("played with and without, " + foe)
	for part in ["hits", "ships", "dice"]:
		if with[part] != baselines[at][part]: return "S1: %s changed the boss Command. %s with it: %s, without: %s" % [R.treeName(key), part, first_change(with[part], baselines[at][part]), first_change(baselines[at][part], with[part])]
	return ""

func first_change(a, b) -> String:
	if not a is Array: return str(a)
	for i in a.size():
		if i >= b.size() or a[i] != b[i]: return "%s at %d of %d" % [a[i], i + 1, a.size()]
	return "%d in all" % a.size()

# A boss Command in a random spot and a few of their shots, then your Command before and after another. The fleet is built before
# the skill is learned, so it is the same fleet with and without it. A fleet or flagship skill acts while the fleet is placed, so
# that one is there from the start.
func skill_run(key: String, foe: String, seed_n: int, ops: Array, on: bool) -> Dictionary:
	var adm := key.get_slice(":", 0); var slot := key.trim_prefix(adm + ":"); var cap = int(slot.trim_prefix("cap:")) if slot.begins_with("cap:") else null
	K.deal({"seed": seed_n, "admiral": adm, "fleet": LINE[R.ADMIRALS[adm]["fac"]], "fac": foe, "enemies": LINE[foe], "lineage": {"id": adm, "picks": [] if of_command(key) else [slot], "capstone": null, "mastery": 3}}, of_command(key))
	if of_command(key): K.learn([slot] if on and cap == null else [], cap if on else null)
	for u in K.P: u["maxHp"] *= 3; u["hp"] = u["maxHp"]   # they have to live through the whole line
	var B: Dictionary = K.B; var was: Dictionary = K.photo(); var said := ""
	if on and (B["tree"].size() != 1 or B["tree"][0]["key"] != key): said = "fixture: %s brings %s" % [key, B["tree"]]
	for e in K.E: e["weapons"] = [gun("autocannon", 6, 9), gun("lance", 1, 20), gun("battery", 2, 12)]
	probe = gun("battery", 2, 12)
	var hits := {}; var alone := {}   # how things stood before your first Command
	for op in ops:
		if said != "" or R.jt(B.get("over")): break
		if op[0] == "own" and alone.is_empty(): alone = outcome(key)
		var before := yours() if on else {}; var from: int = B.get("combat_events", []).size()
		skill_step(op, on); R.flush_deferred(); R.events.clear()
		if not op[0] in ["boss", "own", "shot"]: continue
		if op[0] == "boss" and not B.get("cmdE") is Dictionary: said = K.broken_law(was); break
		if not on: continue
		if op[0] != "own":
			said = spent(before, "their " + op[0], false)
			for hit in B.get("combat_events", []).slice(from):
				if hit["shield_applied"] > 0: hits[hit["target_ship_id"]] = int(hits.get(hit["target_ship_id"], 0)) + 1
		if said == "": said = state_fault(was)
		if said == "" and op[0] == "boss": said = ask_all()
		was = K.photo()
	if on and hits.values().any(func(n): return n >= 3): K.count("three hits on one shielded ship")
	if on and R.cmdActive("player", R.commandFor("player")["id"]) and R.cmdActive("enemy", R.BOSS_CMD[foe]["id"]): K.count("both Commands in one round")
	if said == "" and not B.get("cmdE") is Dictionary and ops.any(func(op): return op[0] == "boss"): said = "S6: the %s boss never gave its Command" % foe
	if alone.is_empty(): alone = outcome(key)
	var mine = KIT.pick(K.living("player"), 0); var theirs = KIT.pick(K.living("enemy"), 0)
	if said == "" and on and mine != null and theirs != null:   # last, because a blow is not taken back
		K.count("blows with and without your skills"); said = blow(mine, theirs)
		if said == "": said = blow(theirs, mine)
	return alone.merged({"said": said})

func outcome(key: String) -> Dictionary:
	var B: Dictionary = K.B
	return {"acted": int(B["treeStats"].get(key, 0)), "hits": B.get("combat_events", []).map(func(h): return [h["target_ship_id"], h["shield_applied"], h["hull_applied"]]), "dice": R.rng.rng_u32(),
		"ships": (K.P + K.E).map(func(u): return [u["id"], u["q"], u["r"], u["facing"], u["hp"], u.get("shp"), u["mp"], R.z0(u.get("evBuff")), R.z0(u.get("dead"))])}

func gun(kind: String, shots: int, damage: int) -> Dictionary:   # it can miss, so a change in aim shows
	var w: Dictionary = R.mkWeapon(kind, "T", {})
	return w.merged({"fired": false, "cdLeft": 0, "off": 0, "shots": shots, "acc": 70, "dmg": damage, "r": 20, "opt": 20}, true)

func skill_step(op: Array, on: bool) -> void:
	var a: int = op[1]; var b: int = op[2]; var mine = KIT.pick(K.living("player"), a); var theirs = KIT.pick(K.living("enemy"), a); var any = KIT.pick(K.living(), a)
	if mine == null or theirs == null: return
	match op[0]:
		"cover": K.ground(mine, ["debris", "neb"][b % 2])
		"storm": K.ground(theirs, "storm")
		"hurt": any["hp"] = maxf(1.0, roundf(float(any["maxHp"]) * (30 + b % 41) / 100.0))
		"drain":
			if R.z0(mine.get("shMax")) > 0: mine["shp"] = roundf(float(mine["shMax"]) * (b % 101) / 100.0); R.syncShields(mine)
		"moved": any["hexMoved"] = b % 5
		"face":
			if R.footFits(mine, mine["q"], mine["r"], b % 6): mine["facing"] = b % 6
		"near":
			K.settle(theirs, mine["q"] + 1, mine["r"], 3)
			if on and R.hdist(theirs, mine) == 1: K.count("their ship beside yours")
		"behind":
			var ahead: Array = R.DIRS[int(mine["facing"])]; K.settle(theirs, mine["q"] - ahead[0], mine["r"] - ahead[1], int(mine["facing"]))
			if on and R.shieldQuad(mine, theirs) == 2: K.count("their ship behind yours")
		"far": K.settle(theirs, 18, mine["r"], 3)
		"still":
			for u in K.living(): u["hexMoved"] = 0
		"boss":
			K.boss_command()
		"own": K.own_command()
		"shot":
			var t = KIT.pick(K.living("player"), b); var i := (a / 7) % 3
			theirs["weapons"][i]["fired"] = false; theirs["weapons"][i]["cdLeft"] = 0
			if t == null or not R.canFire(theirs, theirs["weapons"][i], t): return
			if on and (R._foot_has_terrain(t, "debris") or R._foot_has_terrain(t, "neb")): K.count("enemy shots at a ship in cover")
			if on and R._foot_has_terrain(theirs, "storm"): K.count("enemy shots from a storm")
			R.fireWeapon(theirs, i, t)

func ask_all() -> String:   # each kind of gun, from their two ships in turn, at each of yours
	var theirs: Array = K.living("enemy")
	for i in (0 if theirs.is_empty() else 3):
		var e: Dictionary = theirs[i % theirs.size()]
		for t in K.living("player"):
			var said := never_helps(e, e["weapons"][i], t, true)
			if said != "": return said
	var first = KIT.pick(theirs, 0); var mine = KIT.pick(K.living("player"), 0)
	return "" if first == null or mine == null else no_gain(first, mine)

# ---------------- 3 whole battles ----------------
func c_battles() -> String:
	for seed_n in BATTLES: hunt("battle", seed_n, KIT.line(seed_n, KIT.ORDERS, BATTLE_STEPS))
	for i in BURNING_LINES: hunt("battle", 36 + i % 12, [["burn", 0, 0]] + KIT.line(2000 + i, KIT.BURNING, BURNING_STEPS))
	return K.floors({"enemy shot": 80, "enemy move": 25, "enemy turn": 8, "enemy ram": 4, "enemy wing shot": 1, "wings launched, enemy": 4, "wings launched, player": 5, "your wing shot": 4, "enemy brace": 3, "enemy AI ability": 8, "your shot": 80, "your move": 35, "your ram": 7,
		"your ability reload": 1, "your ability surge": 3, "your ability reclaim": 2, "your ability regrow": 2, "round": 90, "break": 15, "shots at a last point of hull": 11,
		"boss set burning": 26, "burning boss without shields": 40, "enemy shots asked about": 1600}.merged(each({"boss Command, ": 8, "steps on a burning boss, ": 30}, R.BOSS_CMD.keys()))
		.merged(each({"your Command, ": 4}, commands())).merged(each({"enemy ability ": 2}, ["blink", "evasive", "focus", "frenzy", "nova", "overburn", "phase", "surge"])))

func play_battle(_case: String, seed_n: int, ops: Array) -> String:
	K.deal(K.battle(seed_n), seed_n >= 36); var was: Dictionary = K.photo()
	for op in ops:
		var before := yours(); var did: String = K.act(op)
		if did == "" and K.actor == "": continue
		var said := "" if op[0] == "own" else spent(before, did if did != "" else "a refused %s %s" % [K.actor, op[0]], K.actor == "player" or op[0] == "round")
		if said == "": said = state_fault(was)
		var e = KIT.pick(K.living("enemy", true), op[1]); var t = KIT.pick(K.living("player"), op[2])
		if said == "" and did != "" and e != null and t != null and not e["weapons"].is_empty(): said = never_helps(e, KIT.pick(e["weapons"], op[2]), t)
		if said != "" or R.jt(K.B.get("over")): return said
		was = K.photo()
	return ""
