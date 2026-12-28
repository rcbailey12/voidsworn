# G3: Hunter campaign scenarios, Godot side (see node/nem_scenarios.js, the same steps in the same order).
#   godot --headless --path godot --script res://campaign/test/hunter_scenarios.gd -- <out.txt>
extends SceneTree
const BattleAPI = preload("res://rules/battle_api.gd")
const JSM = BattleAPI.JSM
const CampaignScript = preload("res://campaign/campaign.gd")
const FactionIds = preload("res://rules/faction_ids.gd")   # R590: scenario labels keep the old stems so the saved list stays line for line
var C
var OUT := PackedStringArray()
func rec(tag: String, x) -> void: OUT.append(tag + " " + JSM.canon(x, "", {}, true))
func state(tag: String) -> void:
	rec(tag, {"hunter": C.RUN.get("hunter"), "hunterClock": C.RUN.get("hunterClock"), "hunterStrike": C.RUN.get("hunterStrike"), "hunterAssign": C.RUN.get("hunterAssign"), "hunters": C.RUN.get("hunters"), "credits": C.RUN["credits"], "fleet": C.RUN["fleet"].map(func(s): return [s["uid"], s["hp"]]), "variants": C.META["variants"], "rng": C.rng.rng_s & 0xFFFFFFFF})
func setup(seed: int, fac: String) -> void:
	C.UID = 1; C.rng.rnd_seed(seed); C.META = C.defaultMeta(); C.META["backfilled"] = 1; C.META["wonFix41"] = 1; C.SAVED_RUN = null; C.RUN = null; C.B = null; C.tel_log = []   # the JS META reset clears its tel too
	C.picked_admiral = "vex"; C.picked_faction = "sunward"; C.run_opt = {"alt": false, "cmdAlt": false, "heat": []}
	C.titleScreen(); C.act("newRunScreen"); C.act("startRun"); C.act("pickAspect", C.W["aspOffer"][0]); C.act("closeModal")
	C.RUN["hunterAssign"] = [fac, fac, fac]; C.RUN["hunters"] = {}; C.RUN["hunter"] = null; C.hunterActive(); state("new " + FactionIds.stem(fac))
func fresh(seed: int) -> void:
	C.UID = 1; C.rng.rnd_seed(seed); C.META = C.defaultMeta(); C.META["backfilled"] = 1; C.META["wonFix41"] = 1; C.SAVED_RUN = null; C.RUN = null; C.B = null; C.tel_log = []   # the JS META reset clears its tel too
	C.picked_admiral = "vex"; C.picked_faction = "sunward"; C.run_opt = {"alt": false, "cmdAlt": false, "heat": []}
	C.titleScreen(); C.act("newRunScreen"); C.act("startRun")
func toMap() -> void:
	C.act("pickAspect", C.W["aspOffer"][0]); C.act("closeModal")
func _init() -> void:
	C = CampaignScript.new()
	var err = C.load_tables()
	if err != "": printerr(err); quit(1); return
	C.fixed_clock = true
	setup(101, "eclipse"); C.RUN["sector"] = 2; rec("a1", C.hunterAfterBattle("win", true, {"cause": "melt"})); state("a1")
	adv(); rec("a2", C.hunterNodeIs(C.RUN.map.cols.back()[0])); state("a2"); rec("a3", C.hunterAfterBattle("win", true, {})); state("a3")
	setup(102, "hullbreakers"); C.RUN["credits"] = 10
	for s in C.RUN["fleet"]:
		if s["uid"] != C.RUN["flagUid"]:
			s["hp"] = 1; break
	C.RUN["hunterClock"] = 3; C.RUN["hunter"]["loot"] = 40; rec("b0", C.hunterWarnLine(C.RUN["hunter"])); rec("b1", C.hunterClockAdd(1)); state("b1")
	rec("b2", C.hunterAfterBattle("win", false, {"fled": true})); state("b2"); C.RUN["sector"] = 3; rec("b3", C.hunterAfterBattle("win", true, {})); state("b3")
	setup(112, "hullbreakers"); C.RUN["credits"] = 200; C.RUN["hunterClock"] = 3; rec("b4", C.hunterWarnLine(C.RUN["hunter"])); rec("b5", C.hunterClockAdd(1)); state("b5")
	setup(103, "glasswrights"); rec("c1", C.hunterAfterBattle("win", false, {"fled": true, "beat": "torp"})); state("c1"); rec("c1cfg", C.hunterBattleCfg())
	setup(104, "chorus"); rec("d1", C.hunterFeedLosses(3)); rec("d2", C.hunterFeedLosses(10)); rec("d3", C.hunterFeedLosses(2)); state("d3")
	C.RUN["hunter"]["seen"] = {"ram": 3}; rec("d4", C.hunterAfterBattle("loss", false, {"myFlagDead": true})); state("d4"); rec("d4cfg", C.hunterBattleCfg())
	setup(105, "sunward"); C.RUN["hunter"]["seen"] = {"battery": 5}; rec("e1", C.hunterAfterBattle("win", false, {"beat": "lance"})); C.RUN["sector"] = 2; rec("e2", C.hunterAdapt()); state("e2")
	setup(106, "meridian"); rec("f1", C.hunterFoundMerge(["flank", C.RUN["hunter"]["weak"][0], C.RUN["hunter"]["weak"][1], "nonsense"])); state("f1")
	C.RUN["hunter"]["g"] = "f"; rec("f2", C.hunterSay("He holds his line; his guns follow him.", C.RUN["hunter"])); C.RUN["hunter"]["g"] = "n"; rec("f3", C.hunterSay("He holds his line; his guns follow him.", C.RUN["hunter"]))
	var facs = ["sunward", "meridian", "glasswrights", "eclipse", "chorus", "hullbreakers"]
	for i in facs.size():
		var f = facs[i]; setup(110 + i, f); C.RUN["hunterClock"] = 3.5 if f == "eclipse" else 3.0
		rec("g " + FactionIds.stem(f), C.hunterWarnLine(C.RUN["hunter"])); rec("g2 " + FactionIds.stem(f), C.hunterClockAdd(1)); state("g " + FactionIds.stem(f))
	# 8 R1 (Nov 1): loss reveals, the clash check, the pre-persona migration (node/nem_scenarios.js section 8)
	setup(120, "meridian"); rec("h1", C.hunterAfterBattle("loss", false, {})); state("h1"); rec("h2", C.hunterAfterBattle("retreat", false, {"found": [C.RUN["hunter"]["weak"][1], "nonsense"]})); state("h2"); rec("h3", C.hunterAfterBattle("loss", false, {})); state("h3")
	setup(121, "chorus"); C.RUN["hunter"]["revealed"] = ["ion", "torp"]; C.RUN["hunter"]["seen"] = {"lance": 9, "ion": 9, "torp": 9, "sq": 9}; C.RUN["sector"] = 2; rec("h4", C.hunterAdapt()); rec("h5", C.hunterAdapt(true)); state("h5")
	setup(122, "hullbreakers"); C.RUN["hunter"] = {"weak": ["ion", "slow"], "revealed": ["ion"], "adapt": ["riches"], "clock": 2, "met": 1, "beaten": 1, "scars": 1, "dead": false, "strike": false, "seen": {}, "loot": 500, "riches": 2, "fed": 3, "honed": 1, "held": C.RUN["fleet"][1], "last_beat": "lance"}; rec("h6", C.ensureHunter()); state("h6")
	# ---------- issue 120: assignment draw, registry, active resolution, migration ----------
	fresh(130); state("i0"); rec("i0a", {"len": C.RUN["hunterAssign"].size(), "hunters": C.RUN["hunters"].size()})
	toMap(); state("i1"); var IA = JSM.canon(C.RUN["hunterAssign"], "", {}, true)
	C.RUN["sector"] = 2; C.hunterActive(); rec("i2", C.hunterAfterBattle("win", false, {})); state("i2")
	C.RUN["sector"] = 3; C.hunterActive(); rec("i3", C.hunterAfterBattle("win", false, {})); state("i3")
	rec("i4", JSM.canon(C.RUN["hunterAssign"], "", {}, true) == IA)
	fresh(131); toMap(); var FA = C.RUN["foes"][0]; var FB = C.RUN["foes"][1]; var FC = C.RUN["foes"][2]; var FD = C.RUN["foes"][3]
	C.RUN["hunterAssign"] = [FA, FB, FC]; C.RUN["hunters"] = {}; C.RUN["hunter"] = null; C.RUN["sector"] = 1; rec("j1", C.hunterBattleCfg()["fac"])
	C.RUN["sector"] = 2; rec("j2", C.hunterBattleCfg()["fac"])
	C.RUN["sector"] = 3; rec("j3", C.hunterBattleCfg()["fac"])
	C.RUN["sector"] = 1; C.RUN["foes"][3] = FD; rec("j4", C.hunterBattleCfg()["fac"])
	fresh(1); state("k0"); C.RUN["sector"] = 1; var n1 = C.hunterActive(); state("k1")
	n1["scars"] = 1; n1["scarKinds"] = ["blast"]; C.RUN["sector"] = 2; var n2 = C.hunterActive(); state("k2")
	C.RUN["sector"] = 3; var n3 = C.hunterActive(); state("k3")
	rec("k4", {"fac1": n1["fac"], "fac2": n2["fac"], "fac3": n3["fac"], "same": is_same(n1, n3), "scars": n3["scars"], "hunters": C.RUN["hunters"].size()})
	fresh(135); toMap(); var FM = C.RUN["hunterAssign"][0]; C.RUN["hunters"] = {}; C.RUN["hunter"] = null; C.RUN["hunterAssign"] = [null, null, null]; C.RUN["sector"] = 2
	C.RUN["hunter"] = {"fac": FM, "persona": C.HUNTER_FAC[FM]["personas"][0], "weak": ["ion", "slow"], "revealed": ["ion"], "adapt": [], "clock": 2.5, "met": 1, "beaten": 1, "scars": 1, "seen": {"lance": 2}}; C.RUN.erase("hunterClock"); C.RUN.erase("hunterStrike")
	C.ensureHunter(); rec("l1", {"size": C.RUN["hunters"].size(), "slot": C.RUN["hunterAssign"][1], "fac": C.hunterActive()["fac"], "weak": C.RUN["hunter"]["weak"], "revealed": C.RUN["hunter"]["revealed"], "adapt": C.RUN["hunter"]["adapt"], "clock": C.RUN["hunterClock"], "strike": C.RUN["hunterStrike"], "met": C.RUN["hunter"]["met"], "beaten": C.RUN["hunter"]["beaten"], "scars": C.RUN["hunter"]["scars"], "seen": C.RUN["hunter"]["seen"]}); state("l1")
	fresh(136); toMap(); var FP = C.RUN["hunterAssign"][0]; C.RUN["hunters"] = {}; C.RUN["hunter"] = null; C.RUN["hunterAssign"] = [null, null, null]; C.RUN["sector"] = 1
	C.RUN["hunter"] = {"fac": FP, "weak": ["ion", "slow"], "revealed": ["ion"], "adapt": [], "clock": 2, "met": 1, "beaten": 1, "scars": 1, "dead": false, "strike": false, "seen": {}, "loot": 500, "riches": 2, "fed": 3, "honed": 1, "last_beat": "lance"}; C.RUN.erase("hunterClock"); C.RUN.erase("hunterStrike")
	C.ensureHunter(); rec("m1", {"size": C.RUN["hunters"].size(), "slot": C.RUN["hunterAssign"][0], "fac": C.hunterActive()["fac"], "weak": C.RUN["hunter"]["weak"], "revealed": C.RUN["hunter"]["revealed"], "clock": C.RUN["hunterClock"], "strike": C.RUN["hunterStrike"], "met": C.RUN["hunter"]["met"], "beaten": C.RUN["hunter"]["beaten"], "scars": C.RUN["hunter"]["scars"], "loot": C.RUN["hunter"]["loot"], "riches": C.RUN["hunter"]["riches"], "fed": C.RUN["hunter"]["fed"], "honed": C.RUN["hunter"]["honed"], "last_beat": C.RUN["hunter"]["last_beat"]}); state("m1")
	fresh(137); toMap(); C.RUN["hunterAssign"] = [FA, FB, FA]; C.RUN["hunters"] = {}; C.RUN["hunter"] = null
	C.RUN["sector"] = 1; var rA = C.hunterActive(); rA["scars"] = 1; rA["scarKinds"] = ["blast"]; rA["epithet"] = "the Scarred"
	C.RUN["sector"] = 2; var rB = C.hunterActive(); rB["revealed"] = [rB["weak"][0]]
	var RB = JSM.canon({"a": C.RUN["hunterAssign"], "n": C.RUN["hunters"]}, "", {}, true)
	C.SAVED_RUN = C.clone(C.RUN)
	C.RUN = C.migrateRun(C.clone(C.SAVED_RUN)); C.ensureHunter()
	rec("n1", {"same": RB == JSM.canon({"a": C.RUN["hunterAssign"], "n": C.RUN["hunters"]}, "", {}, true), "size": C.RUN["hunters"].size(), "fac": C.hunterBattleCfg()["fac"], "scars": C.RUN["hunters"][FA]["scars"], "revealed": C.RUN["hunters"][FB]["revealed"]}); state("n1")
	run_121()
	run_122()
	var a := OS.get_cmdline_user_args()
	# Issue 1217 phase 4: Back on the flagship page then Launch reuses the parked random state (twin of the JS k lines)
	var roll = func(): return {"pat": C.RUN["patrons"], "relics": C.RUN["relics"], "foes": C.RUN["foes"], "map": C.RUN["map"], "offer": C.W["aspOffer"], "runs": C.META["stats"]["runs"]}
	fresh(190); var k1 = JSM.canon(roll.call(), "", {}, true); rec("rr1", roll.call()); C.act("backToSetup")
	rec("rr1b", {"run": C.RUN == null, "runs": C.META["stats"]["runs"], "parked": C.META.has("parkedRng")})
	C.act("pickFaction", "hullbreakers"); C.act("pickFaction", "sunward"); C.act("startRun"); rec("rr2", roll.call())
	rec("rr3", {"same": k1 == JSM.canon(roll.call(), "", {}, true), "parked": C.META.has("parkedRng")})
	var fo = FileAccess.open(a[0], FileAccess.WRITE); fo.store_string("\n".join(OUT) + "\n"); fo.close()
	print(OUT.size(), " records")
	quit()

# ---------- issue 121 (node/nem_scenarios.js sections 15 to 24, the same steps in the same order) ----------
func forced(seed: int, a: Array) -> void:
	fresh(seed); toMap(); C.RUN["hunterAssign"] = a.duplicate(); C.RUN["hunters"] = {}; C.RUN["hunter"] = null; C.RUN["hunterClock"] = 0; C.RUN["hunterStrike"] = false; C.RUN["sector"] = 1; C.hunterActive()
func bnodes() -> Array:
	var o = []
	for col in C.RUN["map"]["cols"]:
		for n in col:
			if n["type"] == "battle" or n["type"] == "elite": o.append(n)
	return o
func lateN() -> Variant:
	for n in bnodes():
		if float(n["col"]) >= float(C.RUN["map"]["cols"].size() - 3): return n
	return null
func earlyN() -> Variant:
	for n in bnodes():
		if float(n["col"]) < float(C.RUN["map"]["cols"].size() - 3): return n
	return null
func nodeIsAll() -> Array: return bnodes().map(func(n): return C.hunterNodeIs(n))
func adv() -> void:
	C.RUN["reward"] = null; C.W["rewardCfg"] = {"kind": "boss"}; C.afterBattle()
func run_121() -> void:
	# 15 (121-1, 121-2)
	forced(140, ["meridian", "hullbreakers", "meridian"]); rec("o1", {"is": C.hunterNodeIs(lateN()), "fac": C.hunterBattleCfg()["fac"]}); rec("o2", C.hunterAfterBattle("win", false, {})); rec("o3", nodeIsAll()); state("o3")
	C.RUN["sector"] = 2; C.hunterActive(); rec("o4", {"is": C.hunterNodeIs(lateN()), "fac": C.hunterBattleCfg()["fac"]}); rec("o5", C.hunterAfterBattle("win", false, {}))
	C.RUN["sector"] = 3; C.hunterActive(); rec("o6", {"is": C.hunterNodeIs(lateN()), "fac": C.hunterBattleCfg()["fac"], "met": C.hunterBattleCfg()["met"], "size": C.RUN["hunters"].size()}); rec("o7", C.hunterAfterBattle("win", false, {})); rec("o8", nodeIsAll()); state("o8")
	# 16 (121-3)
	for f in ["eclipse", "sunward", "meridian"]:
		forced(141, [f, f, f])
		for x in C.RUN["fleet"]: x["hp"] = 9999
		var seq = []; var i = 0
		while i < 8 and not C.jt(C.RUN.get("hunterStrike")):
			rec("p " + FactionIds.stem(f) + " " + str(i), C.hunterClockAdd(1)); seq.append(C.RUN["hunterClock"]); i += 1
		rec("p " + FactionIds.stem(f), seq); state("p " + FactionIds.stem(f))
	# 17 (121-4)
	forced(142, ["meridian", "hullbreakers", "glasswrights"]); C.hunterAfterBattle("win", false, {}); C.RUN["sector"] = 2; C.hunterActive(); C.RUN["credits"] = 0; rec("q1", {"is": C.hunterNodeIs(earlyN()), "fac": C.hunterActive()["fac"]})
	var j = 0
	while j < 8 and not C.jt(C.RUN.get("hunterStrike")):
		C.hunterClockAdd(1); j += 1
	rec("q2", {"is": C.hunterNodeIs(earlyN()), "fac": C.hunterActive()["fac"], "assign": C.RUN["hunterAssign"], "strike": C.RUN["hunterStrike"]}); state("q2")
	# 18 (121-5)
	for r in ["win", "loss", "retreat"]:
		forced(143, ["meridian", "hullbreakers", "glasswrights"]); C.hunterAfterBattle("win", false, {}); C.RUN["sector"] = 2; C.hunterActive(); C.RUN["hunterClock"] = 4; C.RUN["hunterStrike"] = true; rec("r " + r, C.hunterAfterBattle(r, false, {})); state("r " + r)
	# 19 (121-6, A4)
	forced(144, ["meridian", "hullbreakers", "meridian"]); C.hunterActive()["seen"] = {"battery": 5}; adv(); state("s1"); C.hunterActive()["seen"] = {"lance": 9}; adv(); state("s2")
	# 20 (121-8)
	forced(145, ["meridian", "chorus", "glasswrights"]); C.RUN["sector"] = 2; var CH = C.hunterActive(); CH["beaten"] = 1; CH["scars"] = 1; CH["adapt"] = ["armor", "aim"]; CH["seen"] = {"lance": 9}; rec("t1", C.hunterAdapt()); CH["seen"] = {"torp": 9}; rec("t2", C.hunterAdapt())
	CH["adapt"] = ["armor"]; CH["seen"] = {"ram": 2}; rec("t3", C.hunterAfterBattle("loss", false, {})); state("t3")
	# 21 (121-9)
	forced(146, ["meridian", "hullbreakers", "sunward"]); rec("u1", C.hunterAfterBattle("win", true, {"cause": "big"})); C.RUN["sector"] = 2; C.hunterActive(); rec("u2", C.hunterAfterBattle("loss", false, {})); rec("u3", C.hunterAfterBattle("loss", false, {})); rec("u4", C.hunterAfterBattle("loss", false, {}))
	C.RUN["sector"] = 3; C.hunterActive(); rec("u5", C.hunterAfterBattle("loss", false, {})); state("u5")
	# 22 (121-12)
	forced(147, ["eclipse", "eclipse", "eclipse"]); C.RUN["sector"] = 2; rec("v1", C.hunterAfterBattle("win", true, {"cause": "big"}))
	# A separate run still has its revive for the final battle.
	forced(147, ["eclipse", "eclipse", "eclipse"]); C.RUN["sector"] = 3; rec("v2", C.hunterAfterBattle("win", true, {})); rec("v3", C.hunterAfterBattle("win", true, {})); state("v3")
	forced(148, ["meridian", "glasswrights", "hullbreakers"]); var VN = C.hunterActive(); rec("v4", C.hunterBattleCfg()["line"]); VN["beaten"] = 1; VN["last_beat"] = "lance"; rec("v5", C.hunterOpenLine(VN)); VN["adapt"] = ["shields"]; rec("v6", C.hunterOpenLine(VN)); VN["gloat"] = "loss"; rec("v7", C.hunterOpenLine(VN))
	VN["g"] = "f"; rec("v8", C.hunterAdaptLine(VN, "shields")); rec("v9", C.hunterAdaptLine(VN, "formation"))
	forced(149, ["sunward", "meridian", "glasswrights"]); rec("v10", {"line": C.hunterBattleCfg()["line"], "adapt": C.hunterAdaptLine(C.hunterActive(), "shields")})
	# 23 (121-13)
	forced(150, ["meridian", "chorus", "glasswrights"]); C.RUN["sector"] = 2; C.hunterActive(); rec("w1", [C.hunterFeedLosses(5), C.hunterFeedLosses(9)]); state("w1")
	# 24 saves
	forced(151, ["meridian", "hullbreakers", "glasswrights"]); C.RUN.erase("hunterClock"); C.RUN.erase("hunterStrike"); C.RUN["hunters"]["meridian"]["clock"] = 2.5; C.RUN["hunters"]["meridian"]["strike"] = true; C.hunterActive(); state("x1")
	C.SAVED_RUN = C.clone(C.RUN); C.RUN = C.migrateRun(C.clone(C.SAVED_RUN)); C.hunterActive(); state("x2")

# ---------- issue 122 (node/nem_scenarios.js sections 25 to 31, the same steps in the same order) ----------
func hunterTel() -> Array:
	var o = []
	for e in C.tel_log:
		if str(e.get("ev", "")).begins_with("hunter_"): o.append({"ev": e["ev"], "fac": e.get("fac"), "kind": e.get("kind"), "how": e.get("how"), "n": e.get("n"), "cap": e.get("cap"), "sector": e.get("sector")})
	return o
# R590: Hunter lists sort by old stem, the order the saved Hunter records were written in (game ids sort differently).
func _by_stem(a, b) -> bool:
	return FactionIds.stem(a) < FactionIds.stem(b)
func tstate(tag: String) -> void:
	var ks = C.RUN["hunters"].keys(); ks.sort_custom(_by_stem)
	var cmd = []
	for f in ks:
		var N = C.RUN["hunters"][f]; cmd.append([f, N.get("signatures"), N.get("fed"), N.get("scars"), C.jt(N.get("dead"))])
	rec(tag, {"esc": C.RUN.get("hunterEscapes"), "cmd": cmd, "tel": hunterTel()}); C.tel_log = []
func run_122() -> void:
	# 25 (122-1)
	forced(160, ["glasswrights", "hullbreakers", "meridian"]); C.tel_log = []; tstate("y0"); rec("y1", C.hunterAfterBattle("win", false, {"fled": true})); tstate("y1")
	C.RUN["sector"] = 2; C.hunterActive(); C.RUN["credits"] = 100
	var i = 0
	while i < 8 and not C.jt(C.RUN.get("hunterStrike")):
		C.hunterClockAdd(1); i += 1
	tstate("y2")
	var YA = C.RUN["hunters"]["glasswrights"]
	for k in range(41): C.hunterSignature("k" + str(k), YA)
	rec("y3", {"len": YA["signatures"].size(), "first": YA["signatures"][0], "last": YA["signatures"][39], "active": C.hunterActive()["fac"], "tagged": hunterTel().filter(func(e): return e["fac"] == "glasswrights").size()}); C.tel_log = []
	# 26 (122-2)
	forced(161, ["glasswrights", "hullbreakers", "meridian"]); tstate("z0"); C.hunterAfterBattle("win", false, {"fled": true}); tstate("z1")
	C.RUN["sector"] = 2; C.hunterActive(); C.hunterAfterBattle("win", true, {"cause": "big"}); tstate("z2"); C.RUN["sector"] = 3; C.hunterActive(); C.hunterAfterBattle("win", true, {}); tstate("z3")
	forced(162, ["glasswrights", "hullbreakers", "glasswrights"]); C.hunterAfterBattle("win", false, {"fled": true}); tstate("z4"); C.RUN["sector"] = 2; C.hunterActive(); C.hunterAfterBattle("win", false, {}); tstate("z5"); C.RUN["sector"] = 3; C.hunterActive(); C.hunterAfterBattle("win", true, {}); tstate("z6")
	forced(163, ["meridian", "hullbreakers", "eclipse"]); C.RUN["sector"] = 3; C.hunterActive(); C.hunterAfterBattle("win", true, {}); tstate("z7"); C.hunterAfterBattle("win", true, {}); tstate("z8")
	forced(164, ["meridian", "hullbreakers", "glasswrights"]); C.RUN["sector"] = 3; C.hunterActive(); C.hunterAfterBattle("win", false, {"fled": true}); tstate("z9")
	forced(165, ["glasswrights", "hullbreakers", "glasswrights"]); C.hunterAfterBattle("loss", false, {}); C.RUN["sector"] = 2; C.hunterActive(); C.hunterAfterBattle("retreat", false, {}); tstate("z10")
	# 27 (122-3)
	forced(166, ["meridian", "chorus", "glasswrights"]); rec("aa1", C.hunterFeedLosses(5)); tstate("aa1"); C.RUN["sector"] = 2; var AC = C.hunterActive(); rec("aa2", AC["fed"])
	rec("aa3", [C.hunterFeedLosses(3), C.hunterFeedLosses(10), C.hunterFeedLosses(2)]); tstate("aa3")
	var ks = C.RUN["hunters"].keys(); ks.sort_custom(_by_stem)
	rec("aa4", ks.map(func(f): return [f, C.hunterCompound(C.RUN["hunters"][f])]))
	rec("aa5", [C.hunterCompound({"fac": "hullbreakers", "fed": 0, "riches": 2}), C.hunterCompound({"fac": "glasswrights", "honed": 1})]); C.RUN["sector"] = 3; C.hunterActive(); rec("aa6", C.hunterFeedLosses(4)); tstate("aa6"); rec("aa7", C.hunterTelSummary())
	# 28 (122-9)
	forced(167, ["glasswrights", "chorus", "meridian"]); C.hunterAfterBattle("win", false, {"fled": true}); C.RUN["sector"] = 2; C.hunterActive(); C.hunterFeedLosses(3); tstate("ab1")
	rec("ab2", {"onRun": C.RUN.has("fed"), "onCmd": C.RUN["hunters"].values().filter(func(N): return N.has("hunterEscapes")).size()}); C.hunterAfterBattle("win", true, {"cause": "big"}); tstate("ab3")
	# 29 (122-4, 122-5)
	forced(168, ["glasswrights", "chorus", "glasswrights"]); rec("ac1", C.hunterPanelData()); C.hunterAfterBattle("win", false, {"fled": true}); adv(); rec("ac2", C.hunterPanelData())
	C.hunterAfterBattle("loss", false, {}); rec("ac3", C.hunterPanelData()); adv(); rec("ac4", C.hunterPanelData()); C.hunterAfterBattle("loss", false, {}); rec("ac5", C.hunterPanelData()); C.hunterAfterBattle("win", true, {}); rec("ac6", C.hunterPanelData())
	# 30 saves
	forced(169, ["glasswrights", "chorus", "eclipse"]); C.hunterAfterBattle("win", false, {"fled": true}); C.RUN.erase("hunterEscapes"); C.hunterActive(); rec("ad1", C.RUN["hunterEscapes"])
	forced(170, ["meridian", "hullbreakers", "eclipse"]); C.RUN["sector"] = 3; C.hunterActive(); C.hunterAfterBattle("win", true, {}); C.RUN.erase("hunterEscapes"); C.hunterActive(); rec("ad2", C.RUN["hunterEscapes"])
	C.RUN["hunterEscapes"] = 1; C.SAVED_RUN = C.clone(C.RUN); C.RUN = C.migrateRun(C.clone(C.SAVED_RUN)); C.hunterActive(); rec("ad3", C.RUN["hunterEscapes"])
	fresh(171); toMap(); C.RUN["hunters"] = {}; C.RUN["hunter"] = null; C.RUN["hunterAssign"] = [null, null, null]; C.RUN["sector"] = 2; C.RUN.erase("hunterClock"); C.RUN.erase("hunterStrike"); C.RUN.erase("hunterEscapes")
	C.RUN["hunter"] = {"fac": "glasswrights", "name": "Calek", "title": "First Mirror", "persona": C.HUNTER_FAC["glasswrights"]["personas"][0], "weak": ["ion", "slow"], "revealed": ["ion"], "adapt": [], "clock": 1, "met": 1, "beaten": 2, "scars": 2, "seen": {}}; C.ensureHunter(); rec("ad4", {"esc": C.RUN["hunterEscapes"], "panel": C.hunterPanelData()})
	# 31 the clock-full message through hunterSay
	forced(172, ["chorus", "meridian", "chorus"]); C.RUN["hunterClock"] = 3; rec("ae1", C.hunterClockAdd(1))
	forced(173, ["meridian", "chorus", "meridian"]); C.hunterActive()["g"] = "f"; C.RUN["hunterClock"] = 3; rec("ae2", C.hunterClockAdd(1))
	forced(174, ["hullbreakers", "meridian", "hullbreakers"]); C.hunterActive()["g"] = "f"; C.RUN["credits"] = 100; C.RUN["hunterClock"] = 3; rec("ae3", C.hunterClockAdd(1)); tstate("ae3")
	run_282()

# ---------- issue 282 (node/nem_scenarios.js section 32 and 33, the same steps) ----------
func textRun(seed: int, fac: String) -> Variant:
	forced(seed, ["hullbreakers", fac, "glasswrights"]); C.RUN["sector"] = 2; var N = C.hunterActive(); N["g"] = "n" if fac == "chorus" else "f"; N["seen"] = {}; N["adapt"] = []; return N
func run_282() -> void:
	# 32 (#282) the panel strike line and the sector modal's adaptation reason read correctly for a female and a Chorus commander
	var TF = textRun(180, "meridian"); rec("ag1", C.hunterStrikeLine(TF)); var spellF = C.hunterAdaptWhyLine("formation", TF); adv()
	rec("ag2", {"why": spellF, "shown": str(C.modal_d["data"].get("adaptWhy", "")) == spellF})
	var TC = textRun(181, "chorus"); rec("ag3", C.hunterStrikeLine(TC)); var spellC = C.hunterAdaptWhyLine("hunger", TC); adv()
	rec("ag4", {"why": spellC, "shown": str(C.modal_d["data"].get("adaptWhy", "")) == spellC})
	# 33 (#282) a full clock, not a pending strike, crosses the sector advance; the strike arms on the next sector's first clock add
	forced(182, ["meridian", "hullbreakers", "glasswrights"])
	for x in C.RUN["fleet"]: x["hp"] = 9999
	C.hunterAfterBattle("win", false, {}); var cc = 0
	while C.RUN["hunterClock"] < C.HUNTER_CLOCK and cc < 8:
		C.hunterClockAdd(1); cc += 1
	rec("ah1", {"clock": C.RUN["hunterClock"], "strike": C.jt(C.RUN.get("hunterStrike")), "met": C.RUN["hunters"]["meridian"]["met"]}); adv(); var e2 = earlyN()
	rec("ah2", {"sector": C.RUN["sector"], "clock": C.RUN["hunterClock"], "strike": C.jt(C.RUN.get("hunterStrike")), "node": C.hunterNodeIs(e2)})
	rec("ah3", C.hunterClockAdd(1)); rec("ah4", {"clock": C.RUN["hunterClock"], "strike": C.jt(C.RUN.get("hunterStrike")), "node": C.hunterNodeIs(e2)})
