# Issue 4589 (Burn 6, Tier 1 fixes 4 and 7, and Decision 12A): enemy ships never use your admiral skills, a burning boss never
# refills its shields, Evasive burn adds to other evasion, the ward skips a burnt out generator, and the state printer is faster.
#   godot --headless --path godot --script res://rules/test/burn6_rules_tier1_test.gd
# The numbered rule cases fail on main 486912c8c2. The "guard" cases hold the edge of a rule in place. Every battle goes through
# the real Command, warning, shot, ability and round calls. The three "property" cases are the randomized proof for review tier 2
# (RULEBOOK 2.10): fixed seeds, fixed counts, each rule in plain words, and floors so a case cannot go quiet.
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "unused_variable", "return_value_discarded")
const API = preload("res://rules/battle_api.gd")
const JSM = preload("res://rules/jsm.gd")
var api
var R
var B: Dictionary
var P: Array   # your ships, without wings
var E: Array   # theirs
var why := []

func _init() -> void:
	api = API.new(); var err = api.load_rules()
	if err != "":
		printerr(err); quit(2); return
	R = api.R
	var cases := [
		["1 Burning the Flaw Out: the third hit of the Meridian boss volley still meets your shields", c_flaw_shields],
		["1 Burning the Flaw Out: the same in cover and from an ion storm", c_flaw_terrain],
		["guard: your own volley still passes shields on its third hit", c_flaw_own],
		["2 Corona Without Shadow: your debris and nebula still hide you from the Meridian boss volley", c_corona_cover],
		["2 Corona Without Shadow: an ion storm still spoils the Meridian boss's own aim", c_corona_storm],
		["guard: your own volley still ignores cover and storm", c_corona_own],
		["3 The Flaw, Corrected Forever: with both Commands in one round, the mark lands on their ship", c_forever_mark],
		["3 Long Light: Burning glass marks the target for later lances without piercing shields", c_forever_long_light],
		["3 The Flaw, Corrected Forever: a mark on your ship gives no enemy gun a bonus, at Mastery III too", c_forever_bonus],
		["guard: your lances still gain against the marked enemy, and every gun at Mastery III", c_forever_own],
		["4 a burning Glasswright boss gains no shields from Prism ward, and keeps its damage cut", c_burning_ward],
		["4 a burning Glasswright boss cannot use Shield surge", c_burning_surge],
		["guard: its escort, and a boss that is not burning, still refill from both", c_glass_plain],
		["5 Spare frame link counts as a repair for both of Seveth's repair skills", c_link_repair],
		["guard: an enemy link, or a fleet with no skills, leaves no mark", c_link_guard],
		["6 Evasive burn adds to evasion a ship already has, in either order, up to the cap", c_evasive],
		["6 Evasive burn: the added evasion is what an attacker meets, and never past the limit of 45", c_evasive_aim],
		["7 the ward skips a ship whose shield generator is burnt out, for every faction that has it", c_ward_burnt],
		["7 Stored in the Facets keeps temporary hull and rechecks the generator next round", c_ward_facets],
		["guard: a generator knocked out for a turn, and one repaired in the yard, still refill", c_ward_knocked],
		["8 state printer: 20000 random strings and 20000 doubles print the same bytes as before", c_print_strings],
		["8 state printer: whole battles, plain tables and odd values print the same bytes as before", c_print_states],
		["8 state printer: two threads can print at once", c_print_threads],
		["8 undo: each of three moves comes back, and a change in between still blocks it", c_undo],
		["property: with each Command skill, a boss Command plays out exactly as it does without the skill", c_random_sides],
		["property: 48 random battles keep the shield, evasion and repair rules at every step", c_random_battles],
	]
	var ok := 0; var bad := 0
	for c in cases:
		why = []
		c[1].call()
		if why.is_empty(): ok += 1; print("ok    ", c[0])
		else: bad += 1; printerr("FAIL  ", c[0], ": ", "; ".join(why.slice(0, 6)))
	print("Issue 4589 rules tests: ", ok, " ok, ", bad, " FAIL")
	quit(1 if bad > 0 else 0)

func want(ok: bool, msg: String) -> void:
	if not ok: why.append(msg)

# ---------------- fixtures ----------------
# An open board with no rout line: your ships in a column at q 8, theirs at q 16. Shields and hulls stay as built.
func fresh(adm: String, fleet: Array, enemies: Array, picks := [], cap = null, more := {}) -> void:
	var fac: String = R.ADMIRALS[adm]["fac"]
	api.new_battle_scenario({"seed": 7, "admiral": adm, "fac_player": fac, "fleet": fleet, "fac": "hullbreakers" if fac == "meridian" else "meridian",
		"enemies": enemies, "obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1,
		"lineage": {"id": adm, "picks": picks, "capstone": cap, "mastery": 0}}.merged(more, true))
	B = R.B; B["terrain"] = {}; B["cp0"] = null; R._tc = {}
	P = B["units"].filter(func(u): return u["side"] == "player" and not R.jt(u.get("isSq")))
	E = B["units"].filter(func(u): return u["side"] == "enemy" and not R.jt(u.get("isSq")))
	for i in P.size(): put(P[i], 8, 4 + 3 * i, 0)
	for i in E.size(): put(E[i], 16, 4 + 3 * i, 3)
	R.events_on = true; R.events.clear()

func put(u, q: int, r: int, f := -1) -> void:
	u["q"] = q; u["r"] = r
	if f >= 0: u["facing"] = f

func ground(u, kind: String) -> void:
	B["terrain"][R.hkey(u["q"], u["r"])] = kind; R._tc = {}

func pool(u, amount: float, most := -1.0) -> void:   # shields: how much is up, and the most it can hold
	if most >= 0: u["shMax"] = most
	u["shp"] = amount; R.syncShields(u)

func tough(t, shields := 0.0) -> void:   # a target that only takes damage
	t.merge({"weapons": [], "hp": 99999, "maxHp": 99999, "armor": 0, "sec": null, "hullRegen": 0, "regen": 0, "ev": 0}, true)
	pool(t, shields, shields)

func gun(kind: String, shots: int, damage := 60, acc := 999) -> Dictionary:   # never misses, unless told to
	var w: Dictionary = R.mkWeapon(kind, "T", {})
	w.merge({"fired": false, "cdLeft": 0, "off": 0, "shots": shots, "acc": acc, "dmg": damage, "r": 20, "opt": 20}, true)
	return w

func order() -> bool: R.rng.rnd_seed(7); return R.useCommand("player")
func next_round() -> void:
	R.rng.rnd_seed(7); B["round"] += 1; R.roundStartBoth()
func hits_from(from: int) -> Array:   # what each landed shot took from shields and from hull
	return B.get("combat_events", []).slice(from).map(func(e): return [e["target_ship_id"], snappedf(e["shield_applied"], 0.001), snappedf(e["hull_applied"], 0.001)])
func hit_count() -> int: return B.get("combat_events", []).size()
func acted(key: String) -> int: return int(B["treeStats"].get(key, 0)) if B.get("treeStats") != null else 0
func bare(ask: Callable) -> Variant:   # the same question in the same battle, with no admiral skill
	var tree = B["tree"]; B["tree"] = []
	var got = ask.call(); B["tree"] = tree
	return got

func boss_mark(u) -> void:   # the rules read the boss mark from the hull table, so it goes on a copy
	u["t"] = u["t"].duplicate(true); u["t"]["boss"] = true; u["boss"] = true

func boss_ready(id: String) -> void:   # the real warning, then the round it strikes in
	B["round"] = 3; R.bossCmdTick(); next_round()
	want(B.get("cmdENext") == B["round"], "fixture: the %s warning did not come" % id)
func boss_strikes(id: String) -> void:
	R.rng.rnd_seed(7); R.bossCmdFire()
	want(R.cmdActive("enemy", id) and not jt_cmd(), "fixture: the boss Command %s should be running alone" % id)
func jt_cmd() -> bool: return B.get("cmd") != null and B["cmd"].get("round") == B["round"]

# ---------------- 1 to 3 the Meridian boss volley ----------------
# The Meridian boss gives the same Command as Saro and Umbra (barrage). One ship of yours takes its volley.
func registry_volley(adm: String, picks: Array, w: Dictionary, shields: float, under := "", storm := false, cap = null) -> Array:
	fresh(adm, ["i_song" if adm == "vaelen" else "d_harvester"], ["h_dominion"], picks, cap)
	boss_mark(E[0]); tough(P[0], shields); tough(E[0]); E[0]["weapons"] = [w]; put(P[0], 5, 8, 0); put(E[0], 15, 8, 3)
	boss_ready("barrage"); pool(P[0], shields)
	if under != "": ground(P[0], under)
	if storm: ground(E[0], "storm")
	var from := hit_count(); boss_strikes("barrage")
	return hits_from(from)

func boss_case(adm: String, slot: String, w: Dictionary, shields: float, under := "", storm := false) -> void:
	var plain := registry_volley(adm, [], w.duplicate(), shields, under, storm); var with := registry_volley(adm, [slot], w.duplicate(), shields, under, storm)
	var at := "%s%s" % [under if under != "" else "open space", ", boss in a storm" if storm else ""]
	want(plain.size() >= 4, "%s: fixture: only %d hits" % [at, plain.size()])
	want(with == plain, "%s: the boss does %s, and %s when you have the skill" % [at, plain, with])
	want(acted("%s:%s" % [adm, slot]) == 0, at + ": your skill is counted for the boss")

func c_flaw_shields() -> void:
	boss_case("vaelen", "A:2:0", gun("autocannon", 6), 2000.0)
	var hits := registry_volley("vaelen", ["A:2:0"], gun("autocannon", 6), 2000.0)
	want(hits.size() >= 4 and hits.all(func(h): return h[1] > 0 and h[2] == 0), "some of the hits reached the hull behind full shields: %s" % [hits])
	want(B["tr"]["volleyHits"].is_empty() and not R.jt(P[0].get("_treePierce")), "the boss volley is counted: %s" % B["tr"]["volleyHits"])

func c_flaw_terrain() -> void:
	for under in ["debris", "neb"]:
		for storm in [false, true]: boss_case("vaelen", "A:2:0", gun("autocannon", 24, 60, 70), 2000.0, under, storm)

func own_volley(adm: String, picks: Array, w: Dictionary, shields: float, under := "", storm := false) -> Array:
	fresh(adm, ["i_song" if adm == "vaelen" else "d_harvester"], ["h_dominion"], picks)
	tough(E[0], shields); P[0]["weapons"] = [w]; P[0]["aim"] = 0; put(P[0], 5, 8, 0); put(E[0], 15, 8, 3)
	if under != "": ground(E[0], under)
	if storm: ground(P[0], "storm")
	var from := hit_count(); want(order(), "fixture: the Command was refused")
	return hits_from(from)

func c_flaw_own() -> void:
	var plain := own_volley("vaelen", [], gun("autocannon", 6), 2000.0); var hits := own_volley("vaelen", ["A:2:0"], gun("autocannon", 6), 2000.0)
	want(plain.size() >= 4 and plain.all(func(h): return h[1] > 0 and h[2] == 0), "fixture: without the skill the shields should take every hit: %s" % [plain])
	want(hits.size() == plain.size() and range(hits.size()).all(func(i): return (hits[i][1] == 0 and hits[i][2] > 0) == (i >= 2)), "with it: %s" % [hits])

func aim_parts(from, to) -> Array:   # the chance the rules roll, and the reasons the hover gives
	var w := gun("autocannon", 1, 60, 60); B["volleyMul"] = {"side": from["side"], "m": 1.0}
	var got := [R.hitChance(from, w, to), R.hitWhy(from, w, to).map(func(line): return str(line))]
	B["volleyMul"] = null
	return got
func corona_battle(under: String, storm: bool) -> void:
	fresh("sekhmar", ["d_harvester"], ["h_dominion"], ["A:2:0"]); boss_mark(E[0])
	put(P[0], 5, 8, 0); put(E[0], 15, 8, 3)

func c_corona_cover() -> void:
	for row in [["debris", 10], ["neb", 15]]:
		boss_case("sekhmar", "A:2:0", gun("autocannon", 40, 60, 60), 0.0, row[0])
		corona_battle(row[0], false); var open := aim_parts(E[0], P[0]); ground(P[0], row[0])
		var ask := func(): return aim_parts(E[0], P[0])
		var got := aim_parts(E[0], P[0])
		want(is_equal_approx(open[0] - got[0], row[1]), "%s takes %s off the boss's aim, not %d" % [row[0], open[0] - got[0], row[1]])
		want(got == bare(ask), "%s: the hover says %s, and %s without the skill" % [row[0], got[1], bare(ask)[1]])

func c_corona_storm() -> void:
	boss_case("sekhmar", "A:2:0", gun("autocannon", 40, 60, 60), 0.0, "", true)
	corona_battle("", true); var calm := aim_parts(E[0], P[0]); ground(E[0], "storm")
	var ask := func(): return aim_parts(E[0], P[0])
	var got := aim_parts(E[0], P[0])
	want(is_equal_approx(calm[0] - got[0], 10.0), "the storm takes %s off the boss's aim, not 10" % (calm[0] - got[0]))
	want(got == bare(ask), "the hover says %s, and %s without the skill" % [got[1], bare(ask)[1]])

func c_corona_own() -> void:
	corona_battle("", false); var open := aim_parts(P[0], E[0]); ground(E[0], "neb"); ground(P[0], "storm")
	var ask := func(): return aim_parts(P[0], E[0])
	want(aim_parts(P[0], E[0]) == open and is_equal_approx(open[0] - bare(ask)[0], 25.0), "your volley: open %s, covered %s, without the skill %s" % [open[0], aim_parts(P[0], E[0])[0], bare(ask)[0]])
	want(own_volley("sekhmar", ["A:2:0"], gun("autocannon", 40, 60, 60), 0.0, "neb", true).size() > own_volley("sekhmar", [], gun("autocannon", 40, 60, 60), 0.0, "neb", true).size(),
		"the volley itself lands no more hits")

func c_forever_mark() -> void:
	for shields in [0.0, 2000.0]:
		var hits := registry_volley("vaelen", ["A:2:0"], gun("autocannon", 6), shields, "debris", false, 1)   # more hits on your ship than Burning glass then lands on theirs
		want(hits.size() >= 4, "fixture: %d boss hits" % hits.size())
		P[0]["weapons"] = [gun("autocannon", 2)]; want(order(), "fixture: the Command was refused")
		want(B.get("treeFlaw") == E[0]["id"], "the flaw is marked on %s, not on the enemy %s" % [B.get("treeFlaw"), E[0]["id"]])
		want(B["tr"]["volleyHits"].keys() == [E[0]["id"]], "counted ships: %s" % [B["tr"]["volleyHits"].keys()])

func c_forever_long_light() -> void:
	var picks := ["A:0:0", "A:1:0", "A:2:1"]
	var enemy := registry_volley("vaelen", picks, gun("autocannon", 8), 2000.0, "", false, 1)
	want(enemy.size() >= 4 and B["tr"]["volleyHits"].is_empty() and B.get("treeFlaw") == null, "the boss volley counted toward your mark")
	var u = P[0]; var t = E[0]; pool(t, 2000.0, 2000.0)
	u["weapons"] = [gun("autocannon", 6)]
	var from := hit_count(); want(order(), "fixture: Burning glass was refused")
	var hits := hits_from(from)
	want(hits.size() >= 3 and hits.all(func(h): return h[1] > 0 and h[2] == 0), "Long Light pierced shields: %s" % [hits])
	want(acted("vaelen:A:2:0") == 0 and not R.jt(t.get("_treePierce")), "Burning the Flaw Out triggered without the pick")
	want(B["tr"]["volleyHits"] == {t["id"]: hits.size()} and B.get("treeFlaw") == t["id"], "wrong hit count or mark: %s, %s" % [B["tr"]["volleyHits"], B.get("treeFlaw")])
	next_round()
	var lance := gun("lance", 1); u["weapons"] = [lance]
	var damage := func(): return R.dmgMult(u, lance, t, false)
	var gain := float(damage.call() - bare(damage)) / float(lance["dmg"])
	want(is_equal_approx(gain, 0.15), "later lance gains %.3f from the mark" % gain)
	want(R.fireWeapon(u, 0, t), "fixture: the follow-up lance could not fire")

func forever(from: int, to: int, mastery: int, kind: String) -> Array:   # damage with the mark on the target, and the same with no skill
	fresh("vaelen", ["i_song"], ["h_dominion"], ["A:2:0"], 1, {"lineage": {"id": "vaelen", "picks": ["A:2:0"], "capstone": 1, "mastery": mastery}})
	want(R.capM3("flawForever") == (mastery >= 3), "fixture: Mastery %d" % mastery)
	var two := [P[0], E[0]]; var w := gun(kind, 1); B["treeFlaw"] = two[to]["id"]
	pool(two[to], two[to]["shMax"])
	var ask := func(): return R.dmgMult(two[from], w, two[to], false)
	return [ask.call(), bare(ask)]

func c_forever_bonus() -> void:
	for row in [[0, "lance"], [3, "lance"], [3, "autocannon"]]:
		var got := forever(1, 0, row[0], row[1])
		want(is_equal_approx(got[0], got[1]), "Mastery %d, enemy %s: x%.3f against your marked ship, x%.3f without the skill" % [row[0], row[1], got[0], got[1]])

func c_forever_own() -> void:
	for row in [[0, "lance", true], [0, "autocannon", false], [3, "autocannon", true]]:
		var got := forever(0, 1, row[0], row[1])
		want((got[0] > got[1] + 0.1) == row[2], "Mastery %d, your %s: x%.3f against the marked enemy, x%.3f without the skill" % [row[0], row[1], got[0], got[1]])

# ---------------- 4 a burning Glasswright boss ----------------
func glass_boss(burning: bool) -> void:   # half its hull gone sets it burning, by the real rule, and its escort flees
	fresh("vex", ["penitent"], ["i_boss", "i_song"], [], null, {"fac": "glasswrights", "kind": "boss"})
	put(P[0], 6, 10, 0); put(E[0], 12, 10, 3); put(E[1], 16, 4, 3)
	if burning: E[0]["hp"] = E[0]["maxHp"] * 0.5; R.escortsBreak()
	want(R.jt(E[0].get("burning")) == burning and R.jt(E[1].get("dead")) == burning, "fixture: burning %s, escort gone %s" % [E[0].get("burning"), E[1].get("dead")])

func c_burning_ward() -> void:
	glass_boss(true); boss_ready("iron"); pool(E[0], 7.0); R.events.clear(); boss_strikes("iron")
	want(E[0]["shp"] == 7.0, "Prism ward took its shields from 7 to %s of %s" % [E[0]["shp"], E[0]["shMax"]])
	want(is_equal_approx(R.cmdTaken(E[0]), 1.0 - R.cmdPow("iron", 1)), "it takes %.2f of a hit under its ward" % R.cmdTaken(E[0]))
	want(not R.events.any(func(e): return e["t"] == "shield_regen" and e.get("unit") == E[0]["id"]), "a refill is still announced")

func c_burning_surge() -> void:
	glass_boss(true); var foe = E[0]; pool(foe, 7.0); foe["abCd"] = 0
	want(foe["ab"] == "surge" and not R.canAbility(foe) and not R.abilityUseful(foe), "it may still press Shield surge")
	want(not R.useAbility(foe) and foe["shp"] == 7.0 and R.z0(foe["abCd"]) == 0, "the surge took its shields to %s" % foe["shp"])
	R.aiAbilities(foe, R.liveFrom(foe), "pre")
	want(foe["shp"] == 7.0, "the enemy AI took its shields to %s" % foe["shp"])

func c_glass_plain() -> void:
	glass_boss(false); boss_ready("iron")
	for u in E: pool(u, 7.0)
	boss_strikes("iron"); want(E.all(func(u): return u["shp"] == u["shMax"]), "Prism ward left them at %s" % [E.map(func(u): return u["shp"])])
	glass_boss(false); pool(E[0], 7.0); E[0]["abCd"] = 0; R.aiAbilities(E[0], R.liveFrom(E[0]), "pre")
	want(E[0]["shp"] == E[0]["shMax"] and E[0]["abCd"] > 0, "the AI surge left it at %s" % E[0]["shp"])
	glass_boss(false); E[0]["burning"] = true; boss_ready("iron")   # an escort that has not fled yet
	for u in E: pool(u, 7.0)
	boss_strikes("iron"); want(E[0]["shp"] == 7.0 and E[1]["shp"] == E[1]["shMax"], "burning boss %s, escort %s of %s" % [E[0]["shp"], E[1]["shp"], E[1]["shMax"]])

# ---------------- 5 Spare frame link ----------------
func link(picks: Array, cap, side := 0) -> Variant:   # a zenith mends the flare beside it, and the flare is returned
	fresh("khepra", ["d_harvester", "d_jackal"], ["d_harvester", "d_jackal"], picks, cap, {"fac": "eclipse"})
	var team: Array = [P, E][side]; put(team[1], team[0]["q"] + 1, team[0]["r"]); team[1]["hp"] = 30.0; team[0]["abCd"] = 0
	want(team[0]["ab"] == "reclaim" and R.useAbility(team[0]) and team[1]["hp"] > 30.0, "fixture: the link mended nothing")
	return team[1]

func c_link_repair() -> void:
	var t = link(["A:0:1"], 1)
	want(R.jt(t.get("treeRepaired")) and R.z0(t.get("treeRepairedRound")) == B["round"], "no repair mark on the ship it mended")
	want(order() and is_equal_approx(float(bare(func(): return R.cmdTaken(t))) - R.cmdTaken(t), R.treeSkill("twiceRestored")["n"]), "Twice Restored: it takes %.2f of a hit" % R.cmdTaken(t))
	want(t.get("treeWallCarry") != null and t["treeWallCarry"]["r"] == B["round"] + 1 and P[0].get("treeWallCarry") == null, "the capstone keeps the wall on %s" % [P.map(func(u): return u.get("treeWallCarry"))])

func c_link_guard() -> void:
	want(link(["A:0:1"], 1, 1).get("treeRepaired") == null, "an enemy ship carries your repair mark")
	want(link([], null).get("treeRepaired") == null, "a fleet with no skills carries the mark")

# ---------------- 6 Evasive burn ----------------
func burn(u) -> void:
	u["abCd"] = 0; want(R.useAbility(u), "fixture: Evasive burn was refused")

func c_evasive() -> void:
	for ward_first in [true, false]:   # Oskar Maren's Overflow gives 10 to a ship with full shields
		fresh("maren", ["h_picket"], ["c_hulk"], ["A:0:1"]); var u = P[0]; var move := float(u["mp"])
		if ward_first: order()
		want(R.z0(u["evBuff"]) == (10.0 if ward_first else 0.0), "fixture: Overflow gave %s" % u["evBuff"])
		burn(u)
		if not ward_first: want(u["evBuff"] == 25.0, "alone it gives %s" % u["evBuff"]); order()
		want(u["evBuff"] == 35.0, "%s, together they give %s" % ["Overflow first" if ward_first else "Evasive burn first", u["evBuff"]])
		want(u["mp"] == move + 2, "movement %s to %s" % [move, u["mp"]])
	var most := float(R.TB.FX_CAPS["ev"])
	for had in range(0, int(most) + 1, 5):
		fresh("vex", ["warden"], ["h_picket"])
		for u in [P[0], E[0]]:
			u["evBuff"] = had; burn(u); want(u["evBuff"] == minf(most, had + 25.0), "%s: %d becomes %s" % [u["side"], had, u["evBuff"]])
	next_round(); want(E[0]["evBuff"] == 0, "it should end at the ship's next turn: %s" % E[0]["evBuff"])

func c_evasive_aim() -> void:
	fresh("vex", ["warden"], ["h_picket"]); var w := gun("autocannon", 1, 60, 90); var chances := []
	P[0]["ev"] = 0
	for had in [0, 15]:
		P[0]["evBuff"] = had; var before: float = R.hitChance(E[0], w, P[0]); burn(P[0]); chances.append(before - R.hitChance(E[0], w, P[0]))
	want(is_equal_approx(chances[0], 25.0) and is_equal_approx(chances[1], 25.0), "aim lost to the burn from 0 and from 15 evasion: %s" % [chances])
	P[0]["ev"] = 20; P[0]["evBuff"] = 0; var open: float = R.hitChance(E[0], w, P[0]); P[0]["evBuff"] = 15; burn(P[0])
	want(is_equal_approx(open - R.hitChance(E[0], w, P[0]), 25.0), "20 of its own and 40 more should count as 45: aim fell by %s" % (open - R.hitChance(E[0], w, P[0])))

# ---------------- 7 the ward and a burnt out generator ----------------
const WARDS := [["mirelle", "i_song"], ["thale", "penitent"], ["maren", "h_dominion"]]   # Prism ward, Iron wall, Shield wall order
func c_ward_burnt() -> void:
	for row in WARDS:
		fresh(row[0], [row[1], row[1]], ["h_picket"] if row[0] != "maren" else ["c_hulk"]); var u = P[0]
		R.damageSection(u, "mid", 99999.0, E[0]); pool(P[1], 1.0)
		want(u["st"]["shieldOff"] >= 99 and u["shp"] == 0, "%s: fixture: the generator should be gone" % row[0])
		R.events.clear(); want(order(), "fixture: the Command was refused")
		want(u["shp"] == 0 and u["sh"].max() == 0, "%s: the ward gave %s shields to a ship with no generator" % [row[0], u["shp"]])
		want(P[1]["shp"] >= P[1]["shMax"] and R.cmdTaken(u) < 0.9, "%s: its sister has %s of %s, and it takes %.2f of a hit" % [row[0], P[1]["shp"], P[1]["shMax"], R.cmdTaken(u)])
		want(not R.events.any(func(e): return e["t"] == "shield_regen" and e.get("unit") == u["id"]), row[0] + ": a refill is still announced")

func c_ward_knocked() -> void:
	for row in WARDS:
		fresh(row[0], [row[1], row[1]], ["h_picket"] if row[0] != "maren" else ["c_hulk"]); R.damageSection(P[1], "mid", 99999.0, E[0]); R.repairSection(P[1], "mid", 1.0)
		P[0]["st"]["shieldOff"] = 2
		for u in P: pool(u, 0.0)
		order(); want(P.all(func(u): return u["shp"] >= u["shMax"]), "%s: knocked out %s, repaired %s of %s" % [row[0], P[0]["shp"], P[1]["shp"], P[1]["shMax"]])

func c_ward_facets() -> void:
	for state in ["burnt before", "burnt after", "short outage", "repaired"]:
		fresh("mirelle", ["i_song"], ["h_picket"], [], 1, {"lineage": {"id": "mirelle", "picks": [], "capstone": 1, "mastery": 3}})
		var u = P[0]; u["regen"] = 0   # isolate the conversion from normal recharge
		if state in ["burnt before", "repaired"]: R.damageSection(u, "mid", 99999.0, E[0])
		want(R.capM3("facetLit") and order(), "fixture: Mastery III Prism ward was refused")
		if state == "burnt after": R.damageSection(u, "mid", 99999.0, E[0])
		if state == "short outage": R.systemDamage(u, "mid"); pool(u, 0.0)
		if state == "repaired": want(R.repairSection(u, "mid", 1.0), "fixture: could not repair the generator")
		var left := float(u["tempHp"]) - 1.0
		want(left > 0 and u["shp"] == 0, "%s: no temporary hull or pool already full" % state)
		u["tempHp"] = left
		next_round()
		var due := 0.0 if state.begins_with("burnt") else left
		want(u["tempHp"] == left, "%s: temporary hull went from %s to %s" % [state, left, u["tempHp"]])
		want(u["shp"] == due and (u["sh"].max() > 0) == (due > 0), "%s: got %s shields, expected %s" % [state, u["shp"], due])
		want((B.get("m3", {}).get("fx:mirelle:cap:1", 0) > 0) == (due > 0), state + ": wrong conversion feedback")

# ---------------- 8 the state printer ----------------
# The printer as it was before issue 4589, one character at a time. It is the answer key.
func old_hex(x: float) -> String:
	var p := PackedByteArray(); p.resize(8); p.encode_double(0, x); var s := ""
	for i in range(7, -1, -1): s += "%02x" % p[i]
	return s
func old_num(v) -> String:
	var f := float(v)
	return str(int(f)) if f == floor(f) and absf(f) < 9007199254740992.0 else "\"d:" + old_hex(f) + "\""
func old_string(s: String) -> String:
	var o := "\""
	for ch in s:
		var c := ch.unicode_at(0)
		if ch == "\"": o += "\\\""
		elif ch == "\\": o += "\\\\"
		elif c == 8: o += "\\b"
		elif c == 12: o += "\\f"
		elif c == 10: o += "\\n"
		elif c == 13: o += "\\r"
		elif c == 9: o += "\\t"
		elif c < 0x20: o += "\\u%04x" % c
		else: o += ch
	return o + "\""
func old_print(v, top := "", skip := {}, plain := false) -> String:
	if v == null: return "null"
	match typeof(v):
		TYPE_BOOL: return "true" if v else "false"
		TYPE_INT, TYPE_FLOAT: return old_num(v)
		TYPE_STRING, TYPE_STRING_NAME: return old_string(String(v))
		TYPE_ARRAY: return "[" + ",".join(PackedStringArray(v.map(func(x): return old_print(x, "", {}, plain)))) + "]"
		TYPE_DICTIONARY:
			if top == "" and not plain and JSM.is_unit(v): return old_string("@" + String(v["id"]))
			var ks: Array = v.keys().filter(func(k): return v[k] != null and not skip.has(k) and typeof(v[k]) != TYPE_CALLABLE).map(func(k): return String(k))
			ks.sort()
			return "{" + ",".join(PackedStringArray(ks.map(func(k): return old_string(k) + ":" + old_print(v[k], "", {}, plain)))) + "}"
	return "null"

func c_print_strings() -> void:
	dice.seed = 4589; var odd := ["\"", "\\", "\\\"", "\\n", "/", "'", "%", "%s", "\u007f", "\u00e9", "\u4e2d", "\u2028", "\ufffd", "\U01f600"]; var wrong := 0; var special := 0
	for i in range(1, 32): odd.append(char(i))
	for i in 20000:
		var s := ""
		for j in dice.randi_range(0, 20): s += roll(odd) if dice.randf() < 0.15 else char(dice.randi_range(32, 126))
		if s.strip_escapes() != s: special += 1
		if JSM.jstr(s) != old_string(s):
			wrong += 1; want(wrong > 3, "%s prints as %s" % [s.to_utf8_buffer(), JSM.jstr(s)])
	for i in range(1, 32): want(JSM.jstr(char(i)) == old_string(char(i)), "character %d prints as %s" % [i, JSM.jstr(char(i))])
	var bits := PackedByteArray(); bits.resize(8)
	for i in 20000:
		bits.encode_u32(0, dice.randi()); bits.encode_u32(4, dice.randi()); var f := bits.decode_double(0)
		if JSM.hex64(f) != old_hex(f): wrong += 1
	for f in [0.0, -0.0, 0.1, -0.1, 1.0 / 3.0, 5e-324, 1e308, INF, -INF, NAN, 9007199254740991.0, 9007199254740992.0, 9007199254740993, -9007199254740992]:
		want(JSM.canon(f) == old_print(f) and JSM.canon([f, f, -f]) == old_print([f, f, -f]), "%s prints as %s" % [f, JSM.canon(f)])
	want(wrong == 0 and special > 4000, "%d wrong, %d strings with a control character" % [wrong, special])

const SKIP_U := {"t": 1, "ship": 1}
const SKIP_B := {"units": 1, "cfg": 1, "prog": 1}
func same_print() -> bool:   # as the saved battles print it, and as undo does: one memo for the whole print
	var memo := {}
	for u in B["units"]:
		var text := old_print(u, "u", SKIP_U)
		if JSM.canon(u, "u", SKIP_U) != text or JSM.canon(u, "u", SKIP_U, false, memo) != text: return false
	var all := old_print(B, "b", SKIP_B)
	return JSM.canon(B, "b", SKIP_B) == all and JSM.canon(B, "b", SKIP_B, false, memo) == all

func c_print_states() -> void:
	var states := 0; var length := 0
	for s in range(1, 9):
		dice.seed = s; random_battle(s)
		for n in 3:
			var kept := why
			for u in P + E: random_op(u)
			why = kept; states += 1; length += JSM.canon(B, "b", SKIP_B).length(); want(same_print(), "battle %d, step %d prints other bytes" % [s, n])
			if R.jt(B.get("over")): break
			next_round()
	want(states >= 16 and length > 100000, "fixture: %d states, %d characters" % [states, length])
	var ship := {"id": "x01", "side": "player", "hp": 5.5, "gone": null, "call": func(): pass, "crew": {"b": 1, "a": 1.0, "ab": -0.0}, &"name": &"Oath \"I\""}
	var odd := {"zeta": ship, "list": [ship, [], {}, null, true, 1, 1.0, "1", &"1", 0.25, 0.25, Vector2.ONE], "": "", "a\"b": "\t", "empty": {}, "same": {"x": null}, "again": {"x": 2}, "third": {"x": null}}
	for v in [odd, ship, [ship, ship], odd["list"], null, true, "", {}, R.TB.ABILITIES, R.TB.LINEAGE_TREES]:
		for row in [["", {}, false], ["", {}, true], ["top", {"list": 1, "hp": 1}, false], ["", {"list": 1, "hp": 1}, false], ["", {"hp": 1}, true]]:
			want(JSM.canon(v, row[0], row[1], row[2]) == old_print(v, row[0], row[1], row[2]), "%s %s prints as %s" % [str(v).left(60), row, JSM.canon(v, row[0], row[1], row[2]).left(200)])

func c_print_threads() -> void:   # the enemy's worker and the screen can both print
	random_battle(3); var copies := [B.duplicate(true), R.TB.ABILITIES.duplicate(true)]; var due := copies.map(func(v): return old_print(v, "b", SKIP_B)); var bad := [0, 0]
	var work := func(i: int):
		for n in 40:
			if JSM.canon(copies[i], "b", SKIP_B) != due[i]: bad[i] += 1
	var threads := [Thread.new(), Thread.new()]
	for i in 2: threads[i].start(work.bind(i))
	for t in threads: t.wait_to_finish()
	want(bad == [0, 0], "wrong prints: %s" % [bad])

func c_undo() -> void:
	for spoiled in ["never", "between two moves", "after the last"]:
		fresh("vex", ["warden", "penitent"], ["h_picket"], [], null, {"undo": true}); var u = P[0]; put(u, 4, 9, 0); B["activeUnit"] = u
		var stops := []
		for n in 3:
			stops.append([u["q"], u["r"], u["facing"], u["mp"]])
			if n == 2 and spoiled == "between two moves": P[1]["shp"] = float(P[1]["shp"]) - 1.0
			if n == 1: R.rotateUnit(u, 1)
			else: R.moveUnit(u, R.computeReach(u).states.filter(func(st): return R.moveHexCount(st) == 1)[0])
			if n == 2 and spoiled == "between two moves": continue
			want(R.canUndo(u) and R.UNDO.stack.size() == n + 1, "after move %d: undo %s, %d kept" % [n + 1, R.canUndo(u), R.UNDO.stack.size()])
			want(R.UNDO.stack[n]["print"] == R._undoPrintAll(u), "move %d keeps the print of another state" % (n + 1))
		if spoiled == "after the last": P[1]["shp"] = float(P[1]["shp"]) - 1.0
		if spoiled != "never":
			want(not R.canUndo(u) and not R.undoMove(u), "another ship changed %s, and a move still came back" % spoiled); continue
		stops.reverse()
		for stop in stops: want(R.undoMove(u) and [u["q"], u["r"], u["facing"], u["mp"]] == stop, "undo went to %s, not %s" % [[u["q"], u["r"], u["facing"], u["mp"]], stop])
		want(not R.canUndo(u), "a fourth undo is offered")

# ---------------- any skill, any boss ----------------
var dice := RandomNumberGenerator.new()
var seen := {}
func roll(a: Array): return a[dice.randi_range(0, a.size() - 1)]
func count(key: String, n := 1) -> void: seen[key] = int(seen.get(key, 0)) + n
func floors(rows: Array) -> void:
	for need in rows: want(int(seen.get(need[0], 0)) >= need[1], "fixture: only %d %s, not %d" % [int(seen.get(need[0], 0)), need[0], need[1]])

const LINE := {"sunward": ["penitent", "warden"], "hullbreakers": ["c_reaver", "c_raider"], "glasswrights": ["i_song", "i_wisp"], "eclipse": ["d_harvester", "d_jackal"], "chorus": ["b_spitter", "b_razor"], "meridian": ["h_dominion", "h_picket"]}
# These say on their card that they work without your Command, so a boss fight may differ. They still never help a shot of theirs.
const ALWAYS := ["fleetElsewhere", "nothingBroken", "refuseHoles", "wideNet", "secondVolley", "sharedSolution", "coldDrill", "rollingFire", "ironTempo", "livingRelay"]

# One boss Command in a random spot, then every gun of theirs. Your own Command is never given. With "on" false the fleet is the
# same, capstone bonuses included, but no skill answers.
func boss_scene(adm: String, foe: String, id: String, key: String, on: bool, s: int) -> Array:
	var slot := key.trim_prefix(adm + ":"); var cap = int(slot.trim_prefix("cap:")) if slot.begins_with("cap:") else null
	fresh(adm, LINE[R.ADMIRALS[adm]["fac"]], LINE[foe], [slot] if cap == null else [], cap, {"fac": foe, "seed": s, "lineage": {"id": adm, "picks": [slot] if cap == null else [], "capstone": cap, "mastery": 3}})
	want(B["tree"].size() == 1 and B["tree"][0]["key"] == key, "fixture: %s brings %s" % [key, B["tree"]])
	if not on: B["tree"] = []
	dice.seed = s; boss_mark(E[0]); boss_ready(id)
	for i in 2:
		put(P[i], dice.randi_range(6, 8), 5 + 5 * i, dice.randi_range(0, 5)); put(E[i], dice.randi_range(9, 12), 5 + 5 * i, dice.randi_range(2, 4))
	for u in P + E:
		if dice.randf() < 0.6: ground(u, roll(["debris", "neb", "storm"]))
		u["hp"] = maxf(1.0, roundf(u["maxHp"] * dice.randf_range(0.4, 1.0))); u["hexMoved"] = dice.randi_range(0, 4)
		if R.z0(u.get("shMax")) > 0: pool(u, roundf(u["shMax"] * dice.randf()))
	for u in E: u["weapons"] = [gun("autocannon", 6, 9, 70), gun("lance", 1, 20, 70), gun("battery", 2, 12, 70)]
	boss_strikes(id)
	if on: never_helps(key)
	R.rng.rnd_seed(s)
	for u in E:
		for i in u["weapons"].size():
			u["weapons"][i]["fired"] = false; var t = P[dice.randi_range(0, 1)]
			if not R.jt(u.get("dead")) and not R.jt(t.get("dead")) and R.canFire(u, u["weapons"][i], t): R.fireWeapon(u, i, t)
	return [B.get("combat_events", []).map(func(e): return [e["target_ship_id"], e["shield_applied"], e["hull_applied"]]), R.rng.rng_u32(), acted(key),
		(P + E).map(func(u): return [u["id"], u["q"], u["r"], u["facing"], u["hp"], u.get("shp"), u["mp"], R.z0(u.get("evBuff")), R.z0(u.get("dead"))])]

func never_helps(key: String) -> void:   # asked, not played: no skill of yours makes a shot of theirs better, in or out of their volley
	var was = B.get("volleyMul")
	for volley in [null, {"side": "enemy", "m": 1.0}]:
		B["volleyMul"] = volley
		for e in E:
			for w in e["weapons"]:
				for t in P:
					var aim := func(): return R.hitChance(e, w, t)
					var force := func(): return R.dmgMult(e, w, t, false)
					want(aim.call() <= bare(aim) + 1e-9 and force.call() <= bare(force) + 1e-9, "%s: their %s has %.1f aim and x%.2f damage, %.1f and x%.2f without your skill" % [key, w["k"], aim.call(), force.call(), bare(aim), bare(force)])
					count("shots asked")
	B["volleyMul"] = was

func c_random_sides() -> void:
	seen = {}; var plain := {}
	for key in R.TREE_FX:
		if not (":A:" in key or ":cap:" in key): continue
		var adm: String = key.get_slice(":", 0); var skill: String = R.TREE_FX[key]["k"]; var id: String = R.ADMIRALS[adm]["cmd"]["id"]
		for foe in R.BOSS_CMD:
			if R.BOSS_CMD[foe]["id"] != id: continue
			for s in [11, 12]:
				var with := boss_scene(adm, foe, id, key, true, s); count("boss " + id); count("boss hits", with[0].size())
				if skill in ALWAYS: count("skills that need no Command"); continue
				var at := "%s/%s/%s/%d" % [adm, foe, key.get_slice(":", 2) if ":cap:" in key else "", s]   # the fleet is the same for every pick, but not for each capstone
				if not plain.has(at): plain[at] = boss_scene(adm, foe, id, key, false, s)
				if with != plain[at]:
					var i: int = range(4).filter(func(j): return with[j] != plain[at][j])[0]
					want(false, "%s (%s) under the %s boss, seed %d: %s, not %s" % [key, skill, foe, s, with[i], plain[at][i]]); break
	var asked := {}
	for key in R.TREE_FX:   # the fleet and flagship skills are no Command skills, so only the second rule holds for them
		if ":A:" in key or ":cap:" in key or asked.has(R.TREE_FX[key]["k"]): continue
		asked[R.TREE_FX[key]["k"]] = 1; boss_scene(key.get_slice(":", 0), "meridian", "barrage", key, true, 11); count("fleet and flagship skills")
	floors([["boss barrage", 60], ["boss surge", 20], ["boss restore", 60], ["boss iron", 50], ["boss hunt", 60], ["boss hits", 2000], ["skills that need no Command", 15], ["fleet and flagship skills", 15], ["shots asked", 8000]])

# ---------------- any battle, any orders ----------------
const PILOTS := [["khepra", "eclipse", ["A:0:1"]], ["mirelle", "glasswrights", ["A:1:1"]], ["maren", "meridian", ["A:0:1"]], ["thale", "sunward", ["A:0:0"]], ["vaelen", "glasswrights", ["A:2:0"]], ["sekhmar", "eclipse", ["A:2:0"]]]
const YARD := {"sunward": ["warden", "penitent", "warden"], "glasswrights": ["i_song", "i_song", "i_wisp"], "eclipse": ["d_harvester", "d_jackal", "d_harvester"], "meridian": ["h_picket", "h_dominion", "h_picket"]}
func random_battle(s: int) -> void:
	var pilot: Array = PILOTS[s % PILOTS.size()]; var glass := s % 2 == 0
	fresh(pilot[0], YARD[pilot[1]], ["i_boss", "i_song", "i_song"] if glass else ["h_dominion", "h_picket", "h_picket"], pilot[2], null, {"fac": "glasswrights" if glass else "meridian", "kind": "boss" if glass else "battle", "seed": s})
	if not glass: boss_mark(E[0])
	for i in P.size(): put(P[i], 7 + i % 2, 6 + 2 * i, 0)
	for i in E.size(): put(E[i], 12 + i % 2, 6 + 3 * i, 3)
	R.rng.rnd_seed(s)

func random_op(u) -> void:
	if R.jt(B.get("over")) or R.jt(u.get("dead")): return
	var was := {}
	for x in P + E: was[x["id"]] = {"hp": float(x["hp"]), "shp": float(R.z0(x.get("shp"))), "ev": float(R.z0(x.get("evBuff"))), "burning": R.jt(x.get("burning")), "burnt": float(x["st"]["shieldOff"]) >= 99.0, "mark": x.get("treeRepairedRound")}
	var op: String = roll(["ability", "ability", "ability", "fire", "fire", "ward", "their ward", "break", "knock", "hurt", "evasion", "rounds"]); var used := false
	var foes: Array = (E if u["side"] == "player" else P).filter(func(t): return not R.jt(t.get("dead")))
	match op:
		"ability":
			if u["ab"] in ["evasive", "surge", "reclaim"]:
				u["abCd"] = 0; used = R.useAbility(u); op = u["ab"]
		"fire":
			for i in u["weapons"].size():
				var marks := foes.filter(func(t): return not R.jt(u.get("dead")) and not R.jt(t.get("dead")) and R.canFire(u, u["weapons"][i], t))
				if not marks.is_empty(): R.fireWeapon(u, i, roll(marks))
		"ward", "their ward":
			var side := "player" if op == "ward" else "enemy"; used = true
			R.runCommand(side, {"id": "iron", "n": "Ward"}, dice.randi_range(0, 2)); op = side + " ward"
		"break": R.damageSection(u, "mid", 99999.0, foes[0] if not foes.is_empty() else null); used = R.jt(u.get("sec"))
		"knock": u["st"]["shieldOff"] = maxf(float(u["st"]["shieldOff"]), 2.0)
		"hurt": u["hp"] = maxf(1.0, roundf(float(u["hp"]) * 0.6)); was[u["id"]]["hp"] = float(u["hp"])
		"evasion": u["evBuff"] = minf(50.0, float(R.z0(u.get("evBuff"))) + 5.0 * dice.randi_range(1, 4))
		"rounds": B["round"] += 1; R.roundStartBoth()
	if used: count(op)
	for x in P + E: check_step(x, was[x["id"]], op, used, u)

# The rules in plain words, for one ship across one step.
func check_step(x, was: Dictionary, op: String, used: bool, u) -> void:
	var shp := float(R.z0(x.get("shp"))); var most := float(R.z0(x.get("shMax"))); var ev := float(R.z0(x.get("evBuff"))); var who := "%s %s after %s" % [x["side"], x["tpl"], op]
	if R.jt(x.get("dead")): return
	if was["burning"]:
		count("steps on a burning boss"); want(float(x["hp"]) <= was["hp"] and shp <= was["shp"], "%s: a burning boss went from %s hull and %s shields to %s and %s" % [who, was["hp"], was["shp"], x["hp"], shp])
	want(ev >= 0.0 and ev <= 50.0, "%s: evasion %s" % [who, ev])
	if op == "evasive" and used and is_same(x, u):
		want(ev == minf(50.0, was["ev"] + 25.0), "%s: evasion %s to %s" % [who, was["ev"], ev])
		if was["ev"] > 0: count("burns on top of evasion")
	if used and op == x["side"] + " ward" and most > 0:
		if was["burnt"] or was["burning"]: count("wards on a ship that cannot refill"); want(shp == was["shp"], "%s: shields %s to %s with %s" % [who, was["shp"], shp, "no generator" if was["burnt"] else "a burning hull"])
		else: count("wards that refill"); want(shp >= most, "%s: shields %s of %s" % [who, shp, most])
	if op == "surge" and used and is_same(x, u): want(not was["burnt"] and not was["burning"] and shp >= most, "%s: shields %s of %s" % [who, shp, most])
	if op == "reclaim" and used and float(x["hp"]) > was["hp"]:
		count("%s link repairs" % x["side"]); want((x.get("treeRepairedRound") == B["round"]) if x["side"] == "player" else x.get("treeRepaired") == null, "%s: repair mark %s in round %d" % [who, x.get("treeRepairedRound"), B["round"]])

func c_random_battles() -> void:
	seen = {}
	for s in range(1, 49):
		dice.seed = s; random_battle(s)
		for n in 40: random_op(roll(P + E))
		if not why.is_empty():
			want(false, "in battle %d" % s); return
	floors([["evasive", 40], ["surge", 40], ["reclaim", 20], ["player ward", 60], ["enemy ward", 60], ["steps on a burning boss", 60], ["burns on top of evasion", 10], ["wards on a ship that cannot refill", 30], ["wards that refill", 100], ["player link repairs", 15]])
