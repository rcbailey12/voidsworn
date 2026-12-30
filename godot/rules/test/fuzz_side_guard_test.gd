# Issue 4616 (Burn 6, step 3), fuzz suite 1: an enemy ship never gains from your admiral's skills, Command or marks, a burning boss
# never repairs, and random battles between all six factions keep the laws in godot/tools/ci/fuzz_kit.gd.
#   godot --headless --path godot --script res://rules/test/fuzz_side_guard_test.gd
# A failure prints the seed, the law, the shortest line that still breaks it and the command that replays that line alone.
# Fixed seeds and fixed counts. The floors at the end fail the run if the lines stop doing what they are meant to test.
# A side test can only be missed where an enemy gets as far as that test. So in the skill pairs their ships have every kind of gun and a
# wing, they hold still, move, turn and ram, your ships stand as your skills ask, and your marks are also tried on the wrong ship.
#   S1 asleep        until you give a Command, the whole battle is the same with every Command skill of your admiral as with none, to the
#                    last mark and the next die, whatever their ships and the boss Commands do
#   S2 never helps   no skill or mark of yours raises the aim or damage of an enemy gun or wing, the forecast of a torpedo, or the
#                    reach, ram or dodge of an enemy ship. A blow from an enemy costs you no more because of your skills, and yours no less
#   S3 marks         your bonuses sit only on your ships, your debuffs and named targets only on theirs, and what you count about a
#                    round is counted for the right side
#   S4 text          the reasons the hover gives for an enemy shot are never better because of your skill
#   S5 yours alone   only your own order spends your Command, and nothing an enemy does touches or sets off its rider, a volley you
#                    hold for later or a skill of yours that works once
#   S6 a fair pair   in each skill and boss pair the boss really gave its Command
#   S7 not for them  no skill of yours is named over an enemy ship or wing by what it does, by a boss Command or in a blow
#   N0 to N12        the kit's own laws: no errors, real numbers, hull, shield, section and movement bounds, burning bosses, endings,
#                    and a boss that is due gives its own faction's Command
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const GUARD := preload("res://tools/ci/check_guard.gd")
const KIT := preload("res://tools/ci/fuzz_kit.gd")
const BATTLE_STEPS := 24
const BURNING_LINES := 12   # each of the 12 real boss fights, with the boss burning from the first step
const BURNING_STEPS := 26

# Their cards promise something outside your Command, so a boss fight may differ and S1 skips them. The other laws still hold.
const PASSIVE := {
	"fleetElsewhere": "the first enemy shot at your fleet moves it", "nothingBroken": "the first section you would lose is restored",
	"refuseHoles": "your worst ship regrows each round", "wideNet": "a wider sync radius", "secondVolley": "one more synced ship may fire",
	"sharedSolution": "synced ships share their aim", "coldDrill": "a synced ship that held still aims better",
	"rollingFire": "a synced kill hands on a shot", "ironTempo": "a new sync hub steps up", "livingRelay": "the flagship is a sync hub"}
# What your skills and riders put on an enemy ship to hurt it. Every other tree, m3 and rider mark is a gain, so it is yours alone.
const DEBUFFS := ["treeAcidAim", "treeAimDebuff", "treeFlakDown", "treeHitBattle", "treeKnifeRound", "treeWardOnce", "m3NoBrace", "m3PdOff", "m3Pin", "m3Strip", "m3StripR", "m3WardR",
	"riderAimDown", "riderEvDown", "riderStripR"]
const ANSWERS := ["falseHulls", "sevenBreach"]   # named over their ship by its card: their shot goes wide, or your blow breaches it
const FLAK_TOO := ["crossFire", "totalInterdiction"]   # named over what you hit, and your flak hits their wings
const NOTES := ["treePreyRear", "treeBigStart", "bigId", "lightTgt", "m3LastTgt", "rearShips"]   # what a skill notes about your own ships and shots, Command or not
const BOOKS := ["treeStats", "treePending", "treeReserve", "treeChoices"]   # lists the rules keep for all your skills. Everything else a battle holds under "tree" is a note of one skill
const SHELTER := ["maren", "nekhet"]   # these riders act when your ship is hit
const NAMED := ["treePrey", "treeNamedPrey", "treeRazorPrey", "treeLens", "treeFiled"]   # the enemy ship you chose
const CARRIED := {"treeFormation": 1, "treeAimGuns": 10, "treeSmile": 1, "treeTorpCarry": 0.3, "treeShadowPos": 1, "treeRole": "strike"}   # what your own ships carry
const THEIR_ACTS := ["shot", "wing", "ram", "move", "turn"]
const ONCE := ["smileUsed", "standardUsed", "ledgerUsed", "frameZeroUsed", "grandUsed", "ironTempoUsed"]   # skills of yours that work once
# What your skills remember about this round, and whose ships it is kept for.
const COUNTS := {"volleyHits": "enemy", "volleyShips": "enemy", "burnStays": "enemy", "iterKill": "enemy", "crossHits": "enemy", "hitDuringStrike": "enemy", "lightTgt": "enemy", "hitRound": "enemy",
	"wingStruck": "enemy", "totalShips": "enemy", "swarmHitBy": "enemy", "wingTgt": "enemy", "rearShips": "enemy", "targeted": "player", "enemyShots": "player", "carrierLast": "player", "carrierHit": "player",
	"wingTargets": "player", "wingsDebt": "player"}
const BOTH_SIDES := ["riderFxR"]   # the round of the last callout over a ship, either side
const LINE := {"sunward": ["penitent", "warden"], "hullbreakers": ["c_reaver", "c_raider"], "glasswrights": ["i_song", "i_wisp"], "eclipse": ["d_harvester", "d_jackal"], "chorus": ["b_spitter", "b_razor"], "meridian": ["h_dominion", "h_picket"]}
# What one enemy ship does beside yours: fire each of its guns, turn and move. At the end, after your own Command, it also sends a wing in and rams.
const BESIDE := [["shot", 1, 1], ["shot", 15, 1], ["shot", 29, 1], ["turn", 1, 0], ["move", 0, 5], ["move", 1, 5], ["flown", 0, 4], ["shot", 7, 0], ["shot", 21, 0]]
const ANSWER := [["shot", 1, 1], ["shot", 15, 1], ["shot", 29, 1], ["wing", 1, 1], ["turn", 1, 0], ["move", 1, 5], ["ram", 1, 1], ["flown", 0, 4], ["shot", 7, 0]]
const BEHIND := [["shot", 0, 0], ["shot", 22, 0], ["turn", 0, 0], ["turn", 0, 1]]
const SETUP := [["cover", 3], ["storm", 2], ["hurt", 4], ["drain", 3], ["moved", 3], ["face", 4], ["near", 1]]

var K
var R:   # the kit loads fresh rules after an error
	get: return K.R
var probe := {}   # the gun for the questions about dodging and blows
var bad := 0
var _seed_offset: int = 0
var owners := {}   # a mark's name -> the side it belongs to
var marks := {}   # side and ship id -> all it carries, and the marks of the other side among that. The next battle gives the same ids out again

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
	_seed_offset = KIT.seed_offset(one)
	if _seed_offset > 0: print("seed_offset=%d" % _seed_offset)
	section("the kit catches each kind of planted bad state, shrinks a line and replays a seed", c_kit)
	section("every admiral skill against the boss Commands, with and without your own Command", c_skills)
	section("30 battles between all six factions, 12 of them real boss fights, and %d lines against a burning boss" % BURNING_LINES, c_battles)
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
# The same question in the same battle with no admiral skill, and without the notes your skills left on the battle. Some of those work on
# when the skill is no longer looked at, so leaving them there would hide what they do for an enemy.
func bare(ask: Callable) -> Variant:
	var B: Dictionary = K.B; var held := {}
	for k in B:
		if k.begins_with("tree") and not k in BOOKS: held[k] = B[k]
	for k in held: B[k] = null
	B["tree"] = []; var got = ask.call(); B.merge(held, true)
	return got

# S2 for the calls that only your ships may make. Each one is an act, so it is not asked twice: an enemy ship that gets anything out of it
# is the fault. The line turns once a round, so it is asked as if no ship had turned yet. Then every ship is put back as it was.
func yours_only() -> String:
	var was: Array = (K.B["units"] + [K.B["treeStats"]]).map(func(x): return [x, x.duplicate()]); var said := ""
	for u in K.living(): u["treeRotUsed"] = 0
	for e in K.living("enemy"):
		if R.treeSkill("rotation") != null and R.cmdActive("enemy", "iron") and K.living("player").any(func(v): return R.hdist(v, e) == 1): K.count("their Iron beside a line of yours that can turn")
		R.treeRotSwap(e)
		if R.jt(e["treeRotUsed"]): said = "S2: their %s changed places in your line" % e["tpl"]
		elif R.treeSpit(e): said = "S2: their %s spat as only your ships do" % e["tpl"]
		elif R.treeSetRole(e, "strike", false): said = "S2: their %s took a role of yours" % e["tpl"]
		if said != "": break
	for x in was: become(x[0], x[1])
	return said

# Your skills' marks where they must never count: your own ship is the one you named, and their ship carries what yours do. S3 keeps
# the marks away from there, and if one ever slips through, no rule may turn it against you. Returns the way back.
func misplace(e, t) -> Callable:
	var B: Dictionary = K.B; var tr = B["tr"]; var at := {"id": t["id"], "r": B["round"]}; var held := {}
	var named := {"treePlate": null, "treeShiftDown": null, "treeFlaw": t["id"], "treePermFile": {"r": B["round"], "m": 0.5, "ids": {t["id"]: 1}}}   # by their cards the first two move cover from some of your ships to another
	for k in NAMED: named[k] = at
	for k in named: held[k] = B.get(k)
	B.merge(named, true); B["tr"] = tr.merged({"scent": t["id"], "beacon": at, "indexTarget": at, "wingFiled": at, "oneLens": {"ship": e["id"], "tgt": t["id"]}, "syncFirst": {"player": at},
		"hitRound": {t["id"]: 1}, "strikeAgain": B["round"], "swarmHunger": at, "carrierLast": {e.get("parent"): t["id"]}, "wingTargets": {e.get("parent"): [{"sq": "", "tid": ""}]}}, true)   # the last three are about a wing
	return func(): B.merge(held, true); B["tr"] = tr

func laden(e, t) -> Dictionary:   # their ship with what yours carry
	return e.merged(CARRIED.merged({"treePreyRear": {"r": K.B["round"], "ids": [t["id"]]}, "treeDmgCarry": {"r": K.B["round"], "n": 0.2}, "treeScent": {"r": K.B["round"], "from": e["id"]}}), true)

# S2 and S4, asked and not played: one enemy gun at one of your ships, in and out of their volley, with your marks misplaced.
func never_helps(ship, w: Dictionary, t, in_volley := false, words := false) -> String:
	var B: Dictionary = K.B; var volley = B.get("volleyMul"); var said := ""; var theirs := {"side": "enemy", "m": 1.0}
	var put_back := misplace(ship, t); var e := laden(ship, t)
	if R.jt(w.get("rockets")): e["hexMoved"] = 4   # what your rocket skill asks for
	for their_volley in [theirs] if in_volley else [null, theirs]:
		B["volleyMul"] = their_volley
		var shot := func(): return [R.hitChance(e, w, t), R.dmgMult(e, w, t, false)]
		var with: Array = shot.call(); var without: Array = bare(shot); K.count("enemy shots asked about")
		if with[0] > without[0] + 1e-9 or with[1] > without[1] + 1e-9:
			said = "S2: their %s %s has %.1f aim and x%.3f damage against your %s, and %.1f and x%.3f without your skills" % [e["tpl"], w["k"], with[0], with[1], t["tpl"], without[0], without[1]]; break
		if not words: continue
		var why := func(): return reasons(e, w, t)
		var told: Dictionary = why.call(); var plain: Dictionary = bare(why)
		for txt in plain.merged(told):
			if told.get(txt, 0.0) > plain.get(txt, 0.0): said = "S4: the hover gives their shot \"%s\" %s, and %s without your skills" % [txt, told.get(txt, 0.0), plain.get(txt, 0.0)]
		if said != "": break
	B["volleyMul"] = volley; put_back.call()
	return said

# S2 for all that is not aim: how many places their ship can reach, how hard it rams, how well it dodges your gun, what the hover says
# its torpedo will do. No question may change what it reads, or it would answer itself the second time.
func no_gain(e, t) -> String:
	var at: Dictionary = e.duplicate(); at.merge({"mp": 2, "turnsLeft": 1, "postFire": null}, true)   # a short move, as if it had not fired
	var put_back := misplace(e, t); var marked := laden(e, t); var guns := range(e["weapons"].size()); var other = KIT.pick(K.living("enemy"), 1)
	var astern: Array = R.DIRS[int(other["facing"])]; var pose := {"q": other["q"] - astern[0], "r": other["r"] - astern[1], "f": other["facing"], "move_hexes": 2}   # behind their other ship
	var asks := {"places it can reach": func(): return R.computeReach(at, true)["states"].size(), "ram damage": func(): return R.ramEstimate(marked, t)["dmg"],
		"dodge": func(): return 100.0 - R.hitChance(t, probe, marked),
		"damage in the forecast of its torpedo": func(): var told: Dictionary = R.previewVolley(marked, [1], t)[1]; return told["shield"] + told["hull"],
		"marks of yours in a planned move": func(): var plan: Dictionary = R.stateView(e, pose); return ["treeFormation", "treeShadowPos"].filter(func(k): return R.jt(plan.get(k))).size(),
		"guns ready for your second volley": func(): return guns.filter(func(i): return R.treeSecondVolleyOK(marked, e["weapons"][i], t)).size()}
	var all := func(): return asks.values().map(func(ask): return ask.call())
	var with: Array = all.call(); var without: Array = bare(all); put_back.call()
	for i in with.size():
		if with[i] > without[i] + 1e-9: return "S2: their %s has %s %s, and %s without your skills" % [e["tpl"], with[i], asks.keys()[i], without[i]]
	return ""

# S2 for a blow that lands, played twice with the same dice: all it costs the target, with your skills and without. A light one is a
# critical hit. A heavy one misses that by a hair, empties the shield, breaks a section and finds the ship under half hull.
func blow(key: String, by, t) -> String:
	var B: Dictionary = K.B; var was: Dictionary = B.duplicate(true); var ships: Array = B["units"].duplicate(); var focus = B.get("aiFocus"); var dice: int = R.rng.rng_s
	if by["side"] == "enemy": misplace(by, t)
	var ship: Dictionary = t.duplicate(true); var hand: Dictionary = by.duplicate(true); var once: Dictionary = B["tr"].duplicate(true)
	once.merge({"glassUsed": 0, "columnUsed": 0, "bellUsed": 0, "nothingSaved": 0, "logged": {}}, true); var said := ""
	for sure in [true, false]:
		var cost := func() -> float:
			for back in [[t, ship], [by, hand], [B["tr"], once]]: become(back[0], back[1].duplicate(true))
			for w in t["weapons"]: w["off"] = 0
			for part in t.get("sec", {}).values(): part["hp"] = part["max"]; part["broken"] = false
			t["maxHp"] = 4000.0 if sure else 14000.0; t["hp"] = 4000.0; t["shp"] = minf(1.0, float(R.z0(t.get("shMax")))); R.syncShields(t); by["crit"] = 0.0
			R.rng.rnd_seed(7); var luck: float = R.rng.rnd() * 100.0; R.rng.rnd_seed(7)
			var from: float = float(t["hp"]) + float(t["shp"]) + K._sections(t)
			R.applyHit(by, probe.merged({"crit": 1000.0 if sure else luck - 0.5}, true), t, 40.0 if sure else 500.0, 0)
			return from - float(t["hp"]) - float(R.z0(t.get("shp"))) - K._sections(t) + t["weapons"].reduce(func(sum, w): return sum + float(R.z0(w.get("off"))), 0.0)
		R.events.clear(); R.m3S().erase("fx:" + key); var with: float = cost.call(); said = named_over_theirs(key, "a blow"); var without: float = bare(cost)
		if said == "" and by["side"] == "enemy" and with > without + 1e-9: said = "S2: a blow from their %s costs your %s %s, and %s without your skills" % [by["tpl"], t["tpl"], with, without]
		if said == "" and by["side"] == "player" and with < without - 1e-9: said = "S2: your blow costs their %s %s, and %s without your skills" % [t["tpl"], with, without]
		if said != "": break
	for i in ships.size(): become(ships[i], was["units"][i])   # both ships, all else in the battle and the dice as they were
	was["units"] = ships
	if focus != null: was["aiFocus"] = focus   # this is one of the ships, not a copy
	become(B, was); R.rng.rng_s = dice
	return said

func become(it: Dictionary, copy: Dictionary) -> void: it.clear(); it.merge(copy)   # the same object, so everybody who holds it sees the change

# The named parts. Left out are the lines that only make the sum come out, and Surge, which the hover drops at the 5% floor.
func reasons(e, w: Dictionary, t) -> Dictionary:
	var out := {}
	for part in R.hitWhy(e, w, t):
		if not part["txt"] in ["Rounding", "Capped at 95%", "Never below 5%", "Target's fleet on Surge"] and not part["txt"].begins_with("Other effects"): out[part["txt"]] = part["v"]
	return out

func stray_mark(pulsed := {}) -> String:   # S3. A wing that has flown home has no side, so a name left on it counts for nobody.
	var B: Dictionary = K.B; var side := {}
	for u in B["units"]:
		var who := "%s:%s" % [u["side"], u["id"]]; side[u["id"]] = u["side"]; var keys: Array = u.keys(); var known: Array = marks.get(who, [[], []])
		if known[0] != keys:
			known = [keys, []]; marks[who] = known
			for k in keys:
				if not owners.has(k): owners[k] = owner_of(k)
				if owners[k] != "" and owners[k] != u["side"]: known[1].append(k)
		for k in known[1]:
			if k == "riderAimDown" and pulsed.get(u["id"]) == u[k]: continue
			if R.jt(u[k]): return "S3: %s ship %s carries %s = %s" % [u["side"], u["tpl"], k, u[k]]
	var tr: Dictionary = B["tr"] if B.get("tr") is Dictionary else {}
	var named := {"treeFlaw": B.get("treeFlaw"), "treeFlakSkip": B.get("treeFlakSkip"), "sunTarget": tr.get("sunTarget"), "grandTarget": tr.get("grandTarget"), "firstStopTarget": tr.get("firstStopTarget"), "firstLight": tr.get("firstLight"), "scent": tr.get("scent")}
	for k in ["beacon", "indexTarget", "wingFiled"]: named[k] = id_in(tr.get(k))
	for k in NAMED: named[k] = id_in(B.get(k))
	for k in named:
		if side.get(named[k], "enemy") != "enemy": return "S3: %s names your own ship %s" % [k, named[k]]
	for k in ["treePlate", "treeWeakShip", "treeShiftUp", "treeShiftDown"]:
		if side.get(id_in(B.get(k)), "player") != "player": return "S3: %s names their ship %s" % [k, id_in(B.get(k))]
	for k in COUNTS:
		if not tr.get(k) is Dictionary: continue
		for id in tr[k]:
			if R.jt(tr[k][id]) and side.has(id) and side[id] != COUNTS[k]: return "S3: %s counts %s ship %s" % [k, side[id], id]
	if side.get(tr.get("strikeSpeedId"), "player") != "player": return "S3: strikeSpeedId names their ship %s" % tr["strikeSpeedId"]
	return ""

func owner_of(key: String) -> String:   # "" for anything that is no mark
	if key in DEBUFFS: return "enemy"
	if key in BOTH_SIDES: return ""
	return "player" if key.begins_with("tree") or key.begins_with("m3") or key.begins_with("rider") or key in ["ironCarry", "burnCarry"] else ""

func id_in(mark) -> Variant: return mark.get("id") if mark is Dictionary else null

func yours() -> Dictionary:   # S5: what only you may spend
	var B: Dictionary = K.B; var usage = B.get("usage"); var rider = B.get("rider")
	return {"Command": [B.get("cmdUsed"), B.get("spareUsed"), B["cmd"].duplicate() if B.get("cmd") is Dictionary else null, usage["cmd"] if usage is Dictionary else null],
		"rider": [rider.get("k"), rider.get("r"), 0 if rider["k"] in SHELTER else rider.get("fired")] if rider is Dictionary else null, "held orders": B["treePending"].size() if B.get("treePending") is Array else 0,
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
		"N10 volley": func(_p, _e): K.B["volleyMul"] = {"side": "enemy", "m": 1.0}, "N10 blow": func(_p, _e): R._end_hold = true, "N11": func(_p, _e): K.B["over"] = "loss",
		"S3 gain": func(_p, e): e["treeRepaired"] = 1, "S3 debuff": func(p, _e): p["m3Strip"] = 0.1, "S3 flaw": func(p, _e): K.B["treeFlaw"] = p["id"], "S3 count": func(p, _e): K.B["tr"]["volleyHits"][p["id"]] = 3,
		"S3 dazzle without Ion": func(p, _e): p["riderAimDown"] = K.B["round"] + 1,
		"S5": func(_p, _e): K.B["cmdE"] = {"id": "iron", "side": "player", "round": 1, "tier": 1},
		"N12": func(_p, e): e["t"] = e["t"].duplicate(true); e["t"]["boss"] = false; K.act(["boss", 0, 0])}
	var crystal := {"seed": 7, "admiral": "vaelen", "fleet": ["i_song", "i_wisp"], "fac": "glasswrights", "enemies": ["i_boss", "i_song"], "kind": "boss", "lineage": {"id": "vaelen", "picks": ["A:2:0"], "capstone": 1, "mastery": 3}}
	for name in plants:
		K.deal(crystal, true)
		K.act(["burn", 0, 0])
		var p = K.P[0]; var e = K.E[0]; e["sec"]["prow"]["hp"] -= 2.0; K.B["over"] = "win" if name == "N11" else null
		var was: Dictionary = K.photo(); var clean := state_fault(was)
		if clean != "" or not R.jt(e.get("burning")): return "fixture: before %s is planted: %s" % [name, clean]
		plants[name].call(p, e); var said := state_fault(was)
		if KIT.law_of(said) != name.get_slice(" ", 0): return "%s was planted, and the kit says \"%s\"" % [name, said]
	# What the rules hold open is not in the battle. Each such flag has to be seen, and a saved start must come up without it.
	var flags := {"_end_hold": true, "_loss_waits": true, "_volleyDepth": 1, "_evc": true}
	K.deal(K.battle(36), true)
	for flag in flags:
		var shut = R.get(flag); R.set(flag, flags[flag])
		if KIT.law_of(K.open_law()) != "N10": return "%s was left on, and the kit does not see it" % flag
		R.set(flag, shut)
	for flag in flags: R.set(flag, flags[flag])
	if KIT.law_of(K.run(func(_line): return "", [])) != "N10": return "a line may end with something left open"
	K.deal(K.battle(36), true)
	if K.left_open() != "": return "a saved battle starts with %s" % K.left_open()
	# Two steps of seed 36, with a fault in the first that never ends its blow. The second must not get the blame: the shortest line is the
	# step with the fault, it breaks the law by itself, and without the fault it is clean. Each play has rules of its own.
	var steps := [["ability", 4157, 6060], ["ram", 6821, 4781]]; var fault := {"on": true}; var used := []
	var leaky := func(line: Array) -> String:
		K.deal(K.battle(36), true); used.append(R.get_instance_id()); var was: Dictionary = K.photo()
		for op in line:
			if K.act(op) != "" and op[0] == "ability" and fault["on"]: R._end_hold = true
			var said: String = K.broken_law(was); was = K.photo()
			if said != "": return said
		return ""
	var broke: String = KIT.law_of(K.run(leaky, steps)); short = K.shortest(leaky, steps, "N10")
	if broke != "N10" or short != [steps[0]]: return "a blow left open by the first of two steps breaks \"%s\" and shrinks to %s" % [broke, KIT.pack(short)]
	broke = KIT.law_of(K.replay(leaky, short)); fault["on"] = false; var healed: String = K.replay(leaky, short)
	if broke != "N10" or healed != "": return "the shortest line breaks \"%s\" with its fault and \"%s\" without it" % [broke, healed]
	if used.any(func(id): return used.count(id) > 1): return "a line is shrunk or replayed on rules that another play has used"
	# N10 where one blow kills both ships, which the random battles do not play: a ram, and a shot at a braced ship that fires back.
	for way in ["ram", "counter-fire"]:
		K.deal(K.battle(36), true); var by: Dictionary = K.P[1]; var at: Dictionary = K.E[1]
		K.settle(by, at["q"] - 3, at["r"], 0); by["weapons"] = [gun("battery", 3, 90, 200)]
		for u in [by, at]: u["hp"] = 1.0; u["shp"] = 0.0; R.syncShields(u)
		at["braced"] = way != "ram"; at["fx"]["riposte"] = 9; var before_blow: Dictionary = K.photo()
		if way == "ram": K.act(["ram", 1, 0], "player")
		else: R.fireWeapon(by, 0, at); R.flush_deferred()
		if not R.jt(by.get("dead")) or not R.jt(at.get("dead")): return "fixture: a %s did not kill both ships" % way
		var said: String = K.broken_law(before_blow)
		if said != "": return "after a %s that kills both ships: %s" % [way, said]
	# A blow is asked and then taken back, all of it.
	K.deal(crystal, true); probe = gun("battery", 2, 12); K.B["aiFocus"] = K.P[0]; var whole: Dictionary = K.B.duplicate(true); var dice: int = R.rng.rng_s
	for pair in [[K.P[0], K.E[0]], [K.E[0], K.P[0]]]:
		blow("vaelen:A:2:0", pair[0], pair[1])
		if K.B != whole: return "after a blow from the %s side %s" % [pair[0]["side"], first_change(K.B, whole, "")]
		if R.rng.rng_s != dice: return "a blow from the %s side changes the next die" % pair[0]["side"]
		if not is_same(K.B["aiFocus"], K.P[0]) or not is_same(K.B["units"][0], K.P[0]): return "after a blow from the %s side the battle holds a copy of a ship" % pair[0]["side"]
	# A ship id is theirs in one battle and yours in the next, so what is fine on their ship must still be named on yours.
	var twin: Dictionary = K.E[0]; twin["m3Strip"] = 0.1; var before_swap := stray_mark(); K.B["units"] = [twin.merged({"side": "player"}, true)]
	if before_swap != "" or KIT.law_of(stray_mark()) != "S3": return "a debuff on their ship reads \"%s\", and on your ship with the same id \"%s\"" % [before_swap, stray_mark()]
	# Every faction's boss Command has to do something. Their ships are hurt, without shields and with empty tubes, so each one can.
	for i in 6:
		K.deal(K.battle(36 + i), true); var fac: String = K.E[0]["fac"]
		for e in K.E:
			e["hp"] = ceilf(float(e["maxHp"]) * 0.8); e["shp"] = 0.0; R.syncShields(e)
			for w in e["weapons"]: w["cdLeft"] = 3 if w["k"] == "torp" else 0
		var was: int = K.fingerprint(); var gave: bool = K.boss_command()
		if not gave or K.fingerprint() == was: return "the %s boss Command %s" % [fac, "changed nothing" if gave else "never came"]
	# An op that is given a side is done by that side.
	K.deal(K.battle(36), true); var did := {}
	for n in 12:
		var side: String = ["player", "enemy"][n % 2]
		for kind in ["fire", "ability"]:
			for u in K.living(): u["abCd"] = 0
			K.act([kind, n, n], side)
			if not K.actor in ["", side]: return "%s for the %s side was done by the %s side" % [kind, side, K.actor]
			if K.actor != "": did[kind + side] = 1
	if did.size() < 4: return "fixture: only %s were done" % [did.keys()]
	# S5 for each ability there is. A rare one may not come up in the random battles. Wings have no order: a new round launches them.
	var able: Array = R.ABILITIES.keys().filter(func(ab): return ab != "launch").map(func(ab): return R.HULLS.keys().filter(func(id): return R.HULLS[id].get("ab") == ab)[0])
	K.deal({"seed": 7, "admiral": "vaelen", "fleet": ["i_song", "i_wisp"], "fac": "sunward", "enemies": able})
	for e in K.E:
		e["hp"] = ceilf(float(e["maxHp"]) * 0.5); K.put(e, -99, -99)
		for w in e["weapons"]: w["cdLeft"] = 3 if w["k"] == "torp" else 0
	for e in K.E:
		K.settle(e, K.P[0]["q"] + 3, K.P[0]["r"], 3); var before := yours(); var gave: bool = K.use(e, 0); var said := spent(before, "enemy ability " + e["ab"], false)
		if not gave or said != "": return said if gave else "an enemy %s could not use %s" % [e["tpl"], e["ab"]]
	# S5 from inside the rules calls, as a missing side test would do it: one kind of enemy act spends your Command.
	var acts := {"ability": "ability", "think": "ability", "fire": "fire", "move": "move", "turn": "rotate", "ram": "ram", "brace": "order"}
	for kind in acts:
		R.hook_cb = func(what, u): if what == acts[kind] and u is Dictionary and u["side"] == "enemy": K.B["cmdUsed"] = true
		var said := play_battle("battle", 36, [["own", 0, 0]] + KIT.line(3, [[kind, 1]], 40)); R.hook_cb = null
		if KIT.law_of(said) != "S5" or not "enemy" in said: return "an enemy %s spent your Command, and the suite says \"%s\"" % [kind, said]
	if KIT.seed_offset({"seed-offset": "100"}) != 100 or KIT.seed_offset({"seed-offset": "0"}) != 0 or KIT.seed_offset({"seed-offset": "-5"}) != 0 or KIT.seed_offset({"seed-offset": "bad"}) != 0: return "seed_offset validation failed"
	return ""

func state_fault(was: Dictionary, pulsed := {}) -> String:
	for said in [K.broken_law(was), stray_mark(pulsed), command_sides()]:
		if said != "": return said
	return ""

# ---------------- 2 one skill, one boss ----------------
func boss_for(adm: String) -> String:   # whose boss gives the Command of this admiral. The bosses that share one take turns, and any will do when none gives it
	var id: String = R.ADMIRALS[adm]["cmd"]["id"]; var same: Array = R.BOSS_CMD.keys().filter(func(fac): return R.BOSS_CMD[fac]["id"] == id)
	var at: int = R.ADMIRALS.keys().filter(func(a): return R.ADMIRALS[a]["cmd"]["id"] == id).find(adm)
	return KIT.FACTIONS[at % 6] if same.is_empty() else same[at % same.size()]

func borrowed(adm: String) -> bool:   # no boss gives Scramble yet. For those admirals their ships borrow it, so its skills are tested too.
	return not R.BOSS_CMD.values().any(func(c): return c["id"] == R.ADMIRALS[adm]["cmd"]["id"])

func of_command(key: String) -> bool: return ":A:" in key or ":cap:" in key

func asleep(id: String) -> bool: return not ":" in id or (of_command(id) and not R.TREE_FX[id]["k"] in PASSIVE)   # S1: nothing of it may show before your Command

func slots(id: String) -> Array:   # one skill, or for an admiral every Command skill that sleeps until the Command
	if ":" in id: return [id.substr(id.find(":") + 1)]
	return R.TREE_FX.keys().filter(func(key): return key.get_slice(":", 0) == id and of_command(key) and asleep(key)).map(func(key): return key.substr(key.find(":") + 1))

# Chance never decides where the ships stand or what they do: many skills ask for a ship beside another, one behind it, one that held
# still, a torpedo, a gun on the side, a wing, a ram, or a ship that falls to a volley.
func scene(seed_n: int, lent: Array) -> Array:   # two rounds with a boss Command each, and none of yours
	return KIT.line(seed_n, SETUP, 6) + [["cover", seed_n, seed_n / 6], ["flown", 0, 0], ["near", 1, 0], ["far", 0, 0], ["storm", seed_n / 2, 0], ["boss", 0, 0]] + BESIDE + [["round", 0, 0],
		["behind", 0, 0], ["flown", 0, 4], ["storm", seed_n / 2, 0], ["mended", 0, 0], ["frail", 2, 0], ["boss", 0, 0]] + lent + BEHIND

func c_skills() -> String:   # read from the tables, so a new skill is tested the day it is added
	var asked := {}; var turn := 0
	for key in R.TREE_FX:
		var skill: String = R.TREE_FX[key]["k"]; var adm: String = key.get_slice(":", 0); var at: int = R.ADMIRALS.keys().find(adm)
		if not of_command(key):   # four admirals share each fleet and flagship skill
			if asked.has(skill): continue
			asked[skill] = 1
		turn += 1; K.count("skill and boss pairs")
		var foe: String = boss_for(adm) if of_command(key) else KIT.FACTIONS[turn % 6]
		var seed_n: int = at * 6 + KIT.FACTIONS.find(foe)   # each admiral and boss meet in a spot of their own
		var lent := [["lent", 0, 0]] if of_command(key) and borrowed(adm) else []
		if of_command(key) and not asked.has(adm):
			asked[adm] = 1; hunt("%s/%s" % [adm, foe], seed_n, scene(seed_n, [["lent", 0, 0]] if borrowed(adm) else []) + ANSWER + [["fell", 1, 0]])
		# S1 compares only lines without "own". Give your guns a marked flank and a stern on such a line.
		if skill in ["debtHunts", "cutTurn"]:
			hunt("%s/%s" % [key, foe], seed_n, [["near", 1, 0], ["round", 0, 0], ["boss", 0, 0], ["yours", 1, 0], ["far", 0, 0], ["yours", 0, 0]])
		var ops := [["cover", seed_n, seed_n / 6], ["hurt", 0, 30], ["hurt", 4, 30]] if asleep(key) else scene(seed_n, lent)
		if of_command(key): ops += [["round", 0, 0], ["near", 1, 0], ["flown", 0, 0], ["yours", 1, 0], ["own", 0, 0], ["boss", 0, 0]] + lent + [["cover", 0, 0], ["cover", 1, 1], ["ask", 0, 0]]
		hunt("%s/%s" % [key, foe], seed_n, ops + ANSWER + [["fell", 1, 0]])
	return K.floors(each({"boss Command, ": 23, "played with and without, ": 2}, R.BOSS_CMD.keys()).merged(each({"your Command, ": 16}, commands())).merged(each({"enemy gun ": 80}, range(5)))
		.merged({"skill and boss pairs": 200, "both Commands in one round": 180, "a borrowed Command that hurt you": 24, "their sync hub fell": 150,
		"three hits on one shielded ship": 70, "enemy shots at a ship in cover": 670, "enemy shots from a storm": 120, "enemy shots asked about": 2000, "enemy wings asked about": 215, "enemy wing strike": 160,
		"their move": 220, "their turn": 280, "their ram": 140, "your shots": 130, "their Iron beside a line of yours that can turn": 2,
		"their ship beside two of yours": 165, "their ship behind yours": 40, "blows with and without your skills": 145}))

# One floor for each faction or Command. A shared one would let the busy ones hide one that never happens.
func each(rows: Dictionary, names: Array) -> Dictionary:
	var out := {}
	for what in rows:
		for n in names: out[what + str(n)] = rows[what]
	return out

func commands() -> Array:   # what the admirals can order
	var out := {}
	for id in R.ADMIRALS: out[R.ADMIRALS[id]["cmd"]["id"]] = 1
	return out.keys()

func play_skill(case: String, seed_n: int, ops: Array) -> String:
	var id := case.get_slice("/", 0); var foe := case.get_slice("/", 1); var with := skill_run(id, foe, seed_n, ops, true)
	if with["said"] != "" or not asleep(id) or ops.any(func(op): return op[0] == "own"): return with["said"]
	for key in with["acted"]:
		if with["acted"][key] > 0: return "S1: %s acted %d times, and you gave no Command" % [R.treeName(key), with["acted"][key]]
	var without := skill_run(id, foe, seed_n, ops, false); K.count("played with and without, " + foe)
	if without["said"] != "": return without["said"]
	if with["battle"] != without["battle"]: return "S1: with %s, and no Command of yours, %s" % [R.treeName(id) if ":" in id else "the Command skills of " + id, first_change(with["battle"], without["battle"], "")]
	return ""

func first_change(with, without, at: String) -> String:   # the first thing in the battle that is not the same
	if with is Dictionary and without is Dictionary:
		for k in with.keys() + without.keys():
			if [with.get(k, "no such key")] != [without.get(k, "no such key")]: return first_change(with.get(k, "no such key"), without.get(k, "no such key"), "%s %s" % [at, k])
	if with is Array and without is Array:
		for i in maxi(with.size(), without.size()):
			if with.slice(i, i + 1) != without.slice(i, i + 1):
				return first_change(with[i] if i < with.size() else null, without[i] if i < without.size() else null, "%s %d" % [at, i])
	return "%s is %s, and %s without it" % [at.strip_edges(), str(with).left(120), str(without).left(120)]

func fleet_of(id: String) -> Array:   # manyMouths asks for four ships that hit one target, and one of yours falls on the way
	var line: Array = LINE[R.ADMIRALS[id.get_slice(":", 0)]["fac"]]
	return line + [line[1]] + ([line[1], line[1]] if ":" in id and R.TREE_FX[id]["k"] == "manyMouths" else [])

# One line, for one skill or for all that sleep. The fleet is built before the skill is learned, so it is the same fleet with and without
# it. A fleet or flagship skill acts while the fleet is placed, so that one is there from the start.
func skill_run(id: String, foe: String, seed_n: int, ops: Array, on: bool) -> Dictionary:
	var adm := id.get_slice(":", 0); var single := ":" in id; var command := not single or of_command(id); var learned := slots(id) if on else []
	K.deal({"seed": seed_n, "admiral": adm, "fleet": fleet_of(id), "fac": foe, "enemies": LINE[foe], "lineage": {"id": adm, "picks": [] if command else learned, "capstone": null, "mastery": 3}}, command)
	if command: K.learn(learned)
	for u in K.P + K.E: u["maxHp"] *= 8; u["hp"] = u["maxHp"]   # they have to live through the whole line
	for u in K.P: u["weapons"].append_array([gun("battery", 2, 3, 120), gun("flak", 3, 3)]); u["intercepts"] = 2   # a gun that bears on everything, and point defense
	K.P[0]["aim"] += 10
	for e in K.E: e["speed"] = 9.0   # your flagship aims best and their ships are the fast ones
	var B: Dictionary = K.B; var was: Dictionary = K.photo(); var said := ""
	if on and B["tree"].map(func(s): return s["key"].trim_prefix(adm + ":")) != learned: said = "fixture: %s brings %s" % [id, B["tree"]]
	for e in K.E: e["weapons"] = [   # the battery is there to miss
		gun("autocannon", 4, 12, 120), gun("torp", 1, 20).merged({"rockets": 1}), gun("lance", 1, 20), gun("battery", 3, 12, 30), gun("doom", 1, 20).merged({"arc": "S"}, true)]
	if borrowed(adm):
		for u in [K.P[0]] + K.E: u.merge({"ab": "launch", "hangar": 1, "abCd": 0}, true)   # carriers
	probe = gun("battery", 2, 12)
	# A skill that is always on, or a line with no question of its own, is asked after each boss Command.
	var hits := {}; var ask_boss: bool = not asleep(id) or not ops.any(func(op): return op[0] == "ask")
	for n in ops.size():
		if said != "" or R.jt(B.get("over")): break
		var op: Array = ops[n]
		var before := yours() if on else {}; var from: int = B.get("combat_events", []).size(); var acts: bool = op[0] in THEIR_ACTS
		if single and (acts or op[0] in ["boss", "lent"]): B["tr"]["logged"] = {}; R.m3S().erase("fx:" + id)   # so a skill that acts now is named again
		R.events.clear(); skill_step(op, on); R.flush_deferred()
		if op[0] == "boss" and not B.get("cmdE") is Dictionary: said = K.broken_law(was); break
		if on and op[0] == "boss" and R.cmdActive("player", R.commandFor("player")["id"]) and R.cmdActive("enemy", R.BOSS_CMD[foe]["id"]): K.count("both Commands in one round")
		if not on or not (acts or op[0] in ["boss", "lent", "own", "round", "ask", "fell"]): continue
		if op[0] != "own" and op[0] != "ask":
			said = spent(before, "their " + op[0], op[0] == "round")
			for hit in B.get("combat_events", []).slice(from):
				if hit["shield_applied"] > 0: hits[hit["target_ship_id"]] = int(hits.get(hit["target_ship_id"], 0)) + 1
		if said == "" and single and (acts or op[0] in ["boss", "lent"]): said = named_over_theirs(id, "their " + op[0])   # with all the skills at once, S1 finds it
		if acts and n + 1 < ops.size() and ops[n + 1][0] in THEIR_ACTS: continue   # the state is looked at after a run of their acts
		if said == "" and op[0] != "ask": said = state_fault(was)
		if said == "" and (op[0] == "ask" or (op[0] == "boss" and ask_boss)): said = ask_all()
		was = K.photo()
	if on and hits.values().any(func(n): return n >= 3): K.count("three hits on one shielded ship")
	if said == "" and not B.get("cmdE") is Dictionary and ops.any(func(op): return op[0] == "boss"): said = "S6: the %s boss never gave its Command" % foe
	var end := outcome(); end["said"] = said
	var mine = KIT.pick(K.living("player"), 0); var theirs = KIT.pick(K.living("enemy"), 0)
	if said == "" and single and mine != null and theirs != null and on:
		K.count("blows with and without your skills"); said = blow(id, mine, theirs)
		if said == "": said = blow(id, theirs, mine)
		if said == "" and ":cap:" in id: K.act(["round", 0, 0]); said = blow(id, mine, theirs)   # a capstone can hold on for one more round
		end["said"] = said
	return end

func outcome() -> Dictionary:   # the whole battle, but for the tree itself and the count of its acts
	var battle: Dictionary = K.B.duplicate(); battle["dice"] = R.rng.rng_u32()
	for k in K.B:
		if K.B[k] == null or k in ["tree", "treeStats"]: battle.erase(k)
	battle = battle.duplicate(true)
	for note in NOTES:
		for part in battle["units"] + [battle["tr"], battle.get("aiFocus", {})]: part.erase(note)
	return {"acted": K.B["treeStats"].duplicate(), "battle": battle}

# S7. A skill that acts is named over the ship or wing it acts for, or over the one it marks.
func named_over_theirs(key: String, act: String) -> String:
	var skill: String = R.TREE_FX[key]["k"]
	if skill in ANSWERS: return ""
	for ev in R.events:
		if ev["t"] != "float" or ev["color"] != "#e8c66a": continue
		for e in K.E + ([] if skill in FLAK_TOO else K.wings()):
			if e["id"] == ev["unit"] and e["side"] == "enemy": return "S7: \"%s\" over their %s, in %s" % [ev["text"], e["tpl"], act]
	return ""

func gun(kind: String, shots: int, damage: int, aim := 70) -> Dictionary:   # it can miss, so a change in aim shows
	var w: Dictionary = R.mkWeapon(kind, "T", {})
	return w.merged({"fired": false, "cdLeft": 0, "off": 0, "shots": shots, "acc": aim, "dmg": damage, "r": 20, "opt": 20}, true)

func skill_step(op: Array, on: bool) -> void:
	var B: Dictionary = K.B; var a: int = op[1]; var b: int = op[2]; var mine = KIT.pick(K.living("player"), a); var theirs = KIT.pick(K.living("enemy"), a); var any = KIT.pick(K.living(), a)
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
			K.settle(theirs, mine["q"] + 1, mine["r"], 2)   # a turn off, so a gun on its side bears
			var third = KIT.pick(K.living("player"), a + 1); K.settle(third, mine["q"] + 1, mine["r"] - 1, 0)
			K.settle(KIT.pick(K.living("enemy"), a + 1), theirs["q"], theirs["r"] + 1, 2)   # and their own two side by side
			if on and R.hdist(theirs, mine) == 1 and R.hdist(theirs, third) == 1: K.count("their ship beside two of yours")
		"behind":
			var ahead: Array = R.DIRS[int(mine["facing"])]; K.settle(theirs, mine["q"] - ahead[0], mine["r"] - ahead[1], int(mine["facing"]))
			K.settle(KIT.pick(K.living("player"), a + 1), mine["q"] + ahead[0], mine["r"] + ahead[1], int(mine["facing"]))   # the three in line
			K.settle(KIT.pick(K.living("enemy"), a + 1), mine["q"] + 4 * ahead[0], mine["r"] + 4 * ahead[1], 3)   # and their other ship ahead, too far from this one to be in sync with it
			if on and R.shieldQuad(mine, theirs) == 2: K.count("their ship behind yours")
		"far": K.settle(theirs, 18, mine["r"], 0)   # it shows its stern to its own fleet too
		"flown":   # how far everybody has moved this round
			for u in K.living(): u["hexMoved"] = b % 5
		"mended":   # what the rules note on a ship that was repaired this round
			for u in K.P: u["treeRepaired"] = 1; u["treeRepairedRound"] = B["round"]
		"frail": K.P[a % K.P.size()]["hp"] = 1.0; K.P[a % K.P.size()]["shp"] = 0.0; R.syncShields(K.P[a % K.P.size()])
		"boss": K.boss_command()
		"lent":
			var c: Dictionary = R.commandFor("player"); B["cmdE"] = {"id": c["id"], "side": "enemy", "round": B["round"], "tier": 1}
			K.E[0]["hexMoved"] = 0; K.E[1]["hexMoved"] = 4   # some of these skills ask for a carrier that held still, one for a carrier that moved
			for u in K.P: u["weapons"][-1]["off"] = 1   # no flak, so the wings come through
			var hull: float = K.P.reduce(func(sum, u): return sum + u["hp"], 0.0); R.runCommand("enemy", c, 1)
			for u in K.P: u["weapons"][-1]["off"] = 0
			if on and K.P.reduce(func(sum, u): return sum + u["hp"], 0.0) < hull: K.count("a borrowed Command that hurt you")
		"fell":   # their sync hub falls to you
			if K.living("enemy").size() < 2: return
			theirs["anchor"] = true; R.killUnit(theirs, mine)
			if on: K.count("their sync hub fell")
		"own": K.own_command()
		"shot":
			var t = KIT.pick(K.living("player"), b); var i: int = (a / 7) % theirs["weapons"].size()
			theirs["weapons"][i]["fired"] = false; theirs["weapons"][i]["cdLeft"] = 0; theirs["weapons"][i]["off"] = 0
			if t == null or not R.canFire(theirs, theirs["weapons"][i], t): return
			if on and (R._foot_has_terrain(t, "debris") or R._foot_has_terrain(t, "neb")): K.count("enemy shots at a ship in cover")
			if on and R._foot_has_terrain(theirs, "storm"): K.count("enemy shots from a storm")
			if R.fireWeapon(theirs, i, t) and on: K.count("enemy gun %d" % i)
		"wing":
			var wing: Dictionary = R.makeWing(theirs, {"q": mine["q"], "r": mine["r"] + 1}, R.wingKind(theirs)); K.settle(wing, mine["q"], mine["r"] + 1, 0)
			wing.merge({"maxHp": 400.0, "hp": 400.0, "extra": 1}, true)   # it has to live through your point defense, and it counts as one a Command launched
			wing["weapons"][0].merge({"shots": 4, "shred": 0.06}, true)   # three hits reach the most armour that may be stripped (N5)
			if R.fireWeapon(wing, 0, mine) and on: K.count("enemy wing strike")
		"round":
			for wing in K.wings(): B["units"].erase(wing)   # flown home, so it does not draw the fire of the next scene
			K.act(op)
		"yours":   # one shot of yours, because much is remembered about the last ship that fired and what it hit
			for i in mine["weapons"].size():
				mine["weapons"][i]["fired"] = false; mine["weapons"][i]["cdLeft"] = 0; mine["weapons"][i]["off"] = 0
				if R.canFire(mine, mine["weapons"][i], theirs):
					if R.fireWeapon(mine, i, theirs) and on: K.count("your shots")
					break
		_:   # a short move, a turn or a ram, as if it had not fired
			if op[0] == "ram": K.settle(theirs, mine["q"] + 2, mine["r"], 3)
			theirs.merge({"mp": 2.0, "turnsLeft": 1, "postFire": null, "rammed": false, "treeFreeTurn": 0}, true); var did: String = K.act(op, "enemy")
			if on and did != "": K.count("their " + op[0])

func ask_all() -> String:   # each kind of gun, from their two ships in turn, at each of yours. The reasons are the same for the later guns
	var theirs: Array = K.living("enemy")
	for i in (0 if theirs.is_empty() else theirs[0]["weapons"].size()):
		var e: Dictionary = theirs[i / 2 % theirs.size()]; var targets: Array = K.living("player")
		for n in targets.size():
			var said := never_helps(e, e["weapons"][i], targets[n], true, i < 2) if (i + n) % 2 == 0 else ""
			if said != "": return said
	var first = KIT.pick(theirs, 0); var mine = KIT.pick(K.living("player"), 0)
	if first == null or mine == null: return ""
	var wing: Dictionary = R.wingUnit(first, R.wingKind(first), true); wing.merge({"q": mine["q"], "r": mine["r"] + 1, "extra": 1}, true)   # some skills are about wings only
	var said := never_helps(wing, wing["weapons"][0], mine); K.count("enemy wings asked about")
	if said == "": said = no_gain(first, mine)
	return said if said != "" else yours_only()

# ---------------- 3 whole battles ----------------
func c_battles() -> String:
	var stride: int = _seed_offset * 48
	for seed_n in 48:   # every second plain pairing, to save time: each faction is three times yours and three times theirs. And all the real boss fights
		if seed_n >= 36 or seed_n % 2 == 1:
			var eff: int = seed_n + stride
			hunt("battle", eff, KIT.line(eff, KIT.ORDERS, BATTLE_STEPS))
	for i in BURNING_LINES:
		var eff: int = 36 + i % 12 + stride
		hunt("battle", eff, [["burn", 0, 0]] + KIT.line(2000 + i + stride, KIT.BURNING, BURNING_STEPS))
	var floor_rows: Dictionary = ({"enemy shot": 56, "enemy move": 16, "enemy turn": 6, "enemy ram": 2, "wings launched, enemy": 3, "wings launched, player": 5, "your wing shot": 2, "enemy brace": 1, "enemy AI ability": 4, "your shot": 53, "your move": 19, "your ram": 4,
		"your ability reload": 1, "your ability surge": 2, "your ability reclaim": 2, "your ability regrow": 1, "round": 64, "break": 13, "shots at a last point of hull": 7,
		"boss set burning": 12, "burning boss without shields": 35, "enemy shots asked about": 540}.merged(each({"boss Command, ": 2, "steps on a burning boss, ": 24}, R.BOSS_CMD.keys()))
		.merged(each({"your Command, ": 2}, commands())).merged(each({"enemy ability ": 1}, ["blink", "evasive", "focus", "frenzy", "nova", "overburn", "phase", "surge"])))
	if _seed_offset != 0:
		var note: String = K.floors(floor_rows)
		print("info  fuzz_side_guard seed_offset=%d coverage (%s)" % [_seed_offset, "all default floors met" if note == "" else "below default floors: " + note])
		return ""
	return K.floors(floor_rows)

func play_battle(_case: String, seed_n: int, ops: Array) -> String:
	K.deal(K.battle(seed_n), seed_n % 48 >= 36); var was: Dictionary = K.photo()
	var pulsed := {}   # Only an enemy Ion blast can put Dazzled on your ships. Its round stays on the ship after expiry.
	for n in ops.size():
		var op: Array = ops[n]; var before := yours(); var did: String = K.act(op)
		if did == "" and K.actor == "": continue
		var said := "" if op[0] == "own" else spent(before, did if did != "" else "a refused %s %s" % [K.actor, op[0]], K.actor == "player" or op[0] == "round")
		if did in ["enemy ability ionpulse", "enemy AI ability"]:
			for ev in R.events:
				if ev.t == "aoe_blast" and ev.kind == "ionpulse":
					for t in ev.targets: pulsed[t.unit] = K.B["round"] + 1
		if said == "": said = state_fault(was, pulsed)
		var e = KIT.pick(K.living("enemy", true), op[1]); var t = KIT.pick(K.living("player"), op[2])
		if said == "" and did != "" and n % 2 == 0 and e != null and t != null and not e["weapons"].is_empty(): said = never_helps(e, KIT.pick(e["weapons"], op[2]), t)
		if said != "" or R.jt(K.B.get("over")): return said
		was = K.photo()
	return ""
