# Issue 4567 (Wave B1-B): eight groups of admiral skills that did nothing, cancelled each other or cost more than they gave.
#   godot --headless --path godot --script res://rules/test/wave_b1b_skills_test.gd
# Every case fails on main 8333bf3ba2, except the "guard" cases, which hold the edge of a rule in place. Most cases play the same
# battle with and without the skill from one seed, so a skill that only logs its name cannot pass.
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "unused_variable", "return_value_discarded")
const API = preload("res://rules/battle_api.gd")
const Campaign = preload("res://campaign/campaign.gd")
const SLOTS := ["A:0:0", "A:0:1", "A:1:0", "A:1:1", "A:2:0", "A:2:1", "B:0:0", "B:0:1", "C:0:0", "C:0:1"]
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
		["1 Second Command: branch A and the capstone follow the equipped Command, in every faction", c_second_tree],
		["1 Second Command: the equipped Command's skills act in a battle, and the admiral's own do not", c_second_fight],
		["1 Second Command: the one the campaign offers, through a save and Continue, brings its skills to the battle", c_second_campaign],
		["2 Bio-Ships in Reserve: the pod comes back with its wings", c_reserve],
		["3 Debt Comes Due: waiting a round pays a power level at every power", c_debt_value],
		["3 Debt Comes Due: The Grand Ledger marks its target in the held volley", c_debt_ledger],
		["3 Debt Comes Due: The Last Account follows up a kill in the held volley", c_debt_last],
		["3 Held in Reserve: the held wing strikes with the Command's bonus and still flies", c_held_wing],
		["3 Hold and Be Counted: holding still adds to The Iron Testament", c_hold],
		["4 Turret gutship: two scatter turrets and Overburn, not the plain gutship again", c_gutship],
		["4 Weld What Matters: the welded ship ends with more section strength, not less", c_weld],
		["guard: a welded flagship that gives its repair away keeps the rider's patch", c_weld_front],
		["4 Weld What Matters: Double-Bolted takes the welded ship's worst section too", c_weld_bolts],
		["4 Weld What Matters: a leftover too small to mend a point is not counted as a mended section", c_weld_crumb],
		["4 Dark Full of Knives: every shot of the first rear volley, and only that volley", c_knives],
		["4 Dark Full of Knives III: every hit of that volley is a critical hit", c_knives_crit],
		["4 Old Mott's Private Wing: every bomb of the first strike each round", c_private],
		["4 Old Mott's Private Wing: the patch is spent on one strike and the wing stays", c_private_patch],
		["5 Flaw in the Flight Removed: the chosen ship's flak stays blind through the next round", c_flak],
		["5 Refraction Deepens: a full move hides the ship beyond range 4", c_refraction],
		["5 Every Mirror Turns: a still ship is as hard to hit as a moving one", c_mirror_hit],
		["5 Every Mirror Turns: a ship already on its best facing is not turned off it", c_mirror_facing],
		["5 Refraction Deepens: the Hullbreakers boss Command never hides an enemy ship", c_boss_deep],
		["5 Every Mirror Turns: the Hullbreakers boss Command never turns an enemy ship", c_boss_mirror],
		["5 the other skills that wait on a move leave the Hullbreakers fleet alone", c_boss_others],
		["6 Every Copy Contributes: the flagship keeps its own repair and sends half again", c_copies],
		["6 Restore from the Ninth Frame: a net gain at every power, and no other ship pays", c_ninth],
		["7 Skin Grown Thick: the ship heals and mends its sections, and the rest grows as hull", c_skin],
		["7 Skin Grown Thick: Growth Holds the Wound and What Was Torn Grows Back still work", c_skin_pairs],
		["7 Grow Where It Hurts: the whole section regrowth is poured, broken sections first", c_grow],
		["7 Grow Where It Hurts: Growth Holds the Wound and What Was Torn Grows Back still work", c_grow_pairs],
		["7 Chorus events: all four rewritten choices can be taken, for their price", c_events],
		["7 mend role: at least 1 more hull on a small regrowth", c_mend_small],
		["7 mend role: the feeding limit leaves the bonus in place", c_mend_feed],
		["8 Kassar Mastery I: Proven Doctrine raises damage", c_kassar],
		["8 The Flagship Holds the Standard: a quarter of the shields, the flagship included", c_standard],
		["8 The Flagship Holds the Standard: it adds to Column Filed Straight", c_standard_both],
		["guard: the admiral's own Command keeps the admiral's own tree", c_own_tree],
		["guard: Hold and Be Counted alone gives the plain wall, and a ship that moved gets none of it", c_hold_alone],
	]
	var ok := 0; var bad := 0
	for c in cases:
		why = []
		c[1].call()
		if why.is_empty(): ok += 1; print("ok    ", c[0])
		else: bad += 1; printerr("FAIL  ", c[0], ": ", "; ".join(why))
	print("Issue 4567 skill tests: ", ok, " ok, ", bad, " FAIL")
	quit(1 if bad > 0 else 0)

func want(ok: bool, msg: String) -> void:
	if not ok: why.append(msg)

# ---------------- fixtures ----------------
# An open board with no rout line: your ships in a column at q 8, theirs at q 16.
func fresh(adm: String, fleet: Array, enemies: Array, picks := [], cap = null, mastery := 0, more := {}) -> void:
	var fac: String = R.ADMIRALS[adm]["fac"]
	api.new_battle_scenario({"seed": 7, "admiral": adm, "fac_player": fac, "fleet": fleet, "fac": "hullbreakers" if fac == "meridian" else "meridian",
		"enemies": enemies, "obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1,
		"lineage": {"id": adm, "picks": picks, "capstone": cap, "mastery": mastery}}.merged(more, true))
	B = R.B; B["terrain"] = {}; B["cp0"] = null; R._tc = {}
	P = B["units"].filter(func(u): return u["side"] == "player" and not R.jt(u.get("isSq")))
	E = B["units"].filter(func(u): return u["side"] == "enemy" and not R.jt(u.get("isSq")))
	for i in P.size(): put(P[i], 8, 4 + 3 * i, 0)
	for i in E.size(): put(E[i], 16, 4 + 3 * i, 3)
	R.events_on = true; R.events.clear()

func put(u, q: int, r: int, f := -1) -> void:
	u["q"] = q; u["r"] = r
	if f >= 0: u["facing"] = f

func ground() -> void:   # no wings in the air
	for u in B["units"]:
		if R.jt(u.get("isSq")): u["dead"] = true

func dummy(t, hull := 99999) -> void:   # a target that only takes damage
	t.merge({"weapons": [], "hp": hull, "maxHp": hull, "shp": 0, "shMax": 0, "armor": 0, "sec": null, "hullRegen": 0, "ev": 0}, true)
	R.syncShields(t)

func gun(kind: String, shots: int, damage := 100, reach := 20) -> Dictionary:   # never misses
	var w: Dictionary = R.mkWeapon(kind, "T", {})
	w.merge({"fired": false, "cdLeft": 0, "off": 0, "shots": shots, "acc": 999, "dmg": damage, "r": reach, "opt": reach}, true)
	return w

func order() -> bool: R.rng.rnd_seed(7); return R.useCommand("player")
func next_round() -> void:
	R.rng.rnd_seed(7); B["round"] += 1; R.roundStartBoth()

func volley(u, t, w: Dictionary) -> Array:   # the damage of each shot that lands
	var from: int = B.get("combat_events", []).size()
	u["weapons"] = [w]; R.rng.rnd_seed(7); R.fireWeapon(u, 0, t)
	return B.get("combat_events", []).slice(from).map(func(e): return e["damage_applied"])

func acted(key: String) -> int: return int(B["treeStats"].get(key, 0))
func sum(list) -> float: return list.reduce(func(a, b): return a + b, 0.0)
func wings(u) -> Array: return R.squadronsOf(u).filter(func(s): return not R.jt(s.get("dead")))
func each(a: Array, b: Array, low: float, high: float) -> bool:   # shot by shot, a is b times a factor in this band
	if a.is_empty() or a.size() != b.size(): return false
	for i in a.size():
		if a[i] < b[i] * low or a[i] > b[i] * high: return false
	return true

func hurt(u, shares: Array) -> Array:   # the sections in name order at these shares of full strength, 0 is broken
	var names: Array = u["sec"].keys(); names.sort()
	for i in names.size():
		var s = u["sec"][names[i]]; s["broken"] = shares[i] == 0; s["hp"] = R.JSM.jsround(s["max"] * shares[i])
	return names
func strength(u) -> float:
	var total := 0.0
	for s in u["sec"].values(): total += 0.0 if R.jt(s.get("broken")) else float(s["hp"]) / float(s["max"])
	return total

# ---------------- 1 Second Command ----------------
func second(own: String, other: String, picks: Array, cap) -> Dictionary:
	return {"admiral": own, "fac": R.ADMIRALS[own]["fac"], "cmdOverride": R.ADMIRALS[other]["cmd"].duplicate(true),
		"lineage": {"id": own, "picks": picks, "capstone": cap, "mastery": 0}}

func c_second_tree() -> void:
	var pairs := {}; var before = R.RUN
	var admirals: Array = R.ADMIRALS.keys().filter(func(a): return R.LINEAGE_TREES.has(a))
	for own in admirals:
		for other in admirals:
			if own == other or R.ADMIRALS[own]["fac"] != R.ADMIRALS[other]["fac"]: continue
			var fac: String = R.ADMIRALS[own]["fac"]; pairs[fac] = pairs.get(fac, 0) + 1
			for cap in 2:
				var expected := SLOTS.map(func(s): return (other if s[0] == "A" else own) + ":" + s) + ["%s:cap:%d" % [other, cap]]
				expected = expected.filter(func(k): return R.TREE_FX.has(k))
				R.RUN = second(own, other, SLOTS, cap)
				var short: Array = R.treeBuild().map(func(s): return s["key"])
				R.RUN = second(own, other, SLOTS.map(func(s): return own + ":" + s), cap)   # old saves keep the long form
				var long: Array = R.treeBuild().map(func(s): return s["key"])
				if short != expected or long != expected: want(false, "%s with the Command of %s: %s" % [own, other, str(short)])
	R.RUN = before
	want(pairs.size() == 6 and pairs.values().all(func(n): return n == 12), "pairs per faction: " + str(pairs))
	why = why.slice(0, 2)

func c_second_fight() -> void:
	for f in [["vex", "thale", ["penitent", "warden"], 0], ["sable", "vesh", ["c_hulk", "c_reaver"], 0], ["aelith", "vaelen", ["i_song", "i_blade"], 0],
			["nekhet", "khepra", ["d_harvester", "d_jackal"], 0], ["matriarch", "mending", ["b_brood", "b_drone"], 0], ["kassar", "maren", ["h_dominion", "h_picket"], 1]]:
		var own: String = f[0]; var other: String = f[1]
		fresh(own, f[2], ["h_dominion" if own != "kassar" else "c_hulk"], ["A:0:0", "A:1:0", "A:2:0"], f[3], 0, {"cmdOverride": R.ADMIRALS[other]["cmd"]})
		put(P[1], 8, 5, 0); put(E[0], 10, 5, 3); dummy(E[0])
		for u in P:
			u["hp"] = int(u["maxHp"] * 0.5)
			if R.jt(u.get("sec")): hurt(u, [0.0, 0.5, 0.5])
		want(order(), other + ": the Command was refused"); next_round()
		var keys: Array = B["treeStats"].keys()
		want(keys.any(func(k): return k.begins_with(other + ":")), "%s with the Command of %s: none of its skills acted, %s" % [own, other, str(keys)])
		want(not keys.any(func(k): return k.begins_with(own + ":A") or k.begins_with(own + ":cap")), "%s: skills of the unused Command acted, %s" % [own, str(keys)])

func c_second_campaign() -> void:
	var a := Campaign.new(); var b := Campaign.new(); var given := 0
	for c in [a, b]:
		want(c.load_tables() == "", "campaign tables load"); c.persist_on = false; c.fixed_clock = true
	for own in a.ADMIRALS:
		a.rng.rnd_seed(4567); a.META = a.migrateMeta(a.defaultMeta()); a.RUN = null; a.SAVED_RUN = null
		a.META.admirals[own] = true; a.META["mastery"][own] = 100000
		a.META["lineage"] = {own: {"picks": ["A:0:0", "A:1:0", "B:0:0"], "capstone": 1}}
		a.newRun(own, a.ADMIRALS[own].get("fac", "sunward"), {"cmdAlt": true})
		var c2 = a.RUN.get("cmdOverride") if a.RUN != null else null
		if not c2 is Dictionary: want(false, own + ": no second Command"); continue
		var owner = a.ADMIRALS.keys().filter(func(k): return a.ADMIRALS[k].get("cmd") == c2)
		b.load_save_text(a.save_text()); b.act("continueRun")
		if owner.size() != 1 or b.RUN == null: want(false, "%s: owners %s, run %s" % [own, owner, b.RUN != null]); continue
		api.new_battle(b.RUN, {"campaign": true, "seed": 7, "kind": "battle", "obj": "rout", "map": "open", "col": 2, "fac": "meridian" if b.RUN["fac"] != "meridian" else "sunward"})
		var keys: Array = R.B["tree"].map(func(s): return s["key"]); var expected := [owner[0] + ":A:0:0", owner[0] + ":A:1:0", own + ":B:0:0", owner[0] + ":cap:1"]
		if keys != expected.filter(func(k): return R.TREE_FX.has(k)): want(false, "%s with the Command of %s: %s" % [own, owner[0], keys])
		given += 1
	want(given == 24, "%d admirals flew a second Command" % given)
	why = why.slice(0, 2)

func c_own_tree() -> void:
	var before = R.RUN
	for own in R.ADMIRALS.keys().filter(func(a): return R.LINEAGE_TREES.has(a)):
		for over in [null, R.ADMIRALS[own]["cmd"]]:
			R.RUN = second(own, own, SLOTS, 0); R.RUN["cmdOverride"] = over
			want(R.treeBuild().all(func(s): return s["key"].begins_with(own + ":")), own + ": a skill of another admiral")
	R.RUN = before

# ---------------- 2 Bio-Ships in Reserve ----------------
func c_reserve() -> void:
	for f in [["matriarch", "b_brood", "b_drone"], ["vex", "reliquary", "warden"]]:   # Sunward's Debts in Reserve holds a carrier the same way
		fresh(f[0], [f[1], f[2]], ["h_dominion"], ["B:0:1"], null, 0, {})
		var pod = P.filter(func(u): return u["tpl"] == f[1])[0]
		if not R.jt(pod.get("treeOff")): continue   # that admiral held the other ship back
		var full: int = R.wingSpare(pod)
		next_round()
		want(not R.jt(pod.get("treeOff")) and wings(pod).size() == int(pod["hangar"]), "%s came back with %d of %d wings" % [f[1], wings(pod).size(), pod["hangar"]])
		want(pod["spare"] + wings(pod).size() == full, "%s: %d spare and %d flying from %d" % [f[1], pod["spare"], wings(pod).size(), full])

# ---------------- 3 Sunward ----------------
func held_volley(picks: Array, power: int, wait: bool) -> float:
	fresh("vex", ["penitent"], ["h_dominion"], picks, null, 0, {"treeMay": {"vex:A:2:1": wait}})
	dummy(E[0]); put(E[0], 12, 4, 3); P[0]["weapons"] = [gun("battery", 40)]
	B["round"] = 1 + power; order()
	if wait:
		want(E[0]["hp"] == E[0]["maxHp"], "the held volley fired at once"); next_round()
	return E[0]["maxHp"] - E[0]["hp"]

func c_debt_value() -> void:
	for power in 3:
		var now := held_volley(["A:2:1"], power, false); var later := held_volley(["A:2:1"], power, true)
		# One power level is +25% of the base volley, up to 1.5 at full power, and the skill adds 20%.
		var least: float = [1.45, 1.35, 1.15][power]
		want(now > 0 and later >= now * least, "power %d: held %.0f against %.0f now, wanted %.2f times" % [power + 1, later, now, least])

func c_debt_ledger() -> void:
	fresh("vex", ["penitent"], ["h_dominion"], ["A:2:1"], 0)
	dummy(E[0]); E[0].merge({"shMax": 90000, "shp": 90000}, true); R.syncShields(E[0]); put(E[0], 12, 4, 3)
	P[0]["weapons"] = [gun("battery", 10)]
	order(); next_round()
	want(acted("vex:cap:0") > 0, "the capstone never acted")
	want(E[0]["maxHp"] - E[0]["hp"] > 500, "shots after the first did not pass the shield: %s hull lost" % (E[0]["maxHp"] - E[0]["hp"]))

func c_debt_last() -> void:
	fresh("vex", ["penitent"], ["h_dominion", "h_dominion"], ["A:2:1"], 1)
	dummy(E[0], 5); dummy(E[1]); put(E[0], 12, 4, 3); put(E[1], 13, 6, 3); P[0]["weapons"] = [gun("battery", 2)]
	order(); next_round()
	want(R.jt(E[0].get("dead")), "fixture: the volley should kill the weak ship")
	want(acted("vex:cap:1") > 0 and E[1]["hp"] < E[1]["maxHp"], "no follow-up on the second ship")

func held_wing(power: int) -> Array:   # [damage at the round start, the wing]
	fresh("ashgrove", ["reliquary"], ["h_dominion"], ["A:1:1"])
	ground(); dummy(E[0]); put(P[0], 8, 8, 0); put(E[0], 11, 8, 3); B["round"] = 1 + power; order()
	var old: Array = wings(P[0]); var hull = E[0]["hp"]
	next_round()   # the lost wings are replaced now too, but only a wing of the Command is an extra one
	var new: Array = wings(P[0]).filter(func(s): return R.jt(s.get("extra")) and not old.any(func(o): return is_same(o, s)))
	want(new.size() == 1, "%d wings launched at the round start" % new.size())
	return [hull - E[0]["hp"], new[0] if new.size() > 0 else {}]

func c_held_wing() -> void:
	var low := held_wing(0); var high := held_wing(2); var sq: Dictionary = low[1]
	want(low[0] > 0, "the held wing did not strike when it launched")
	want(high[0] > low[0] * 1.15, "the strike ignores the Command's power: %s and %s" % [low[0], high[0]])
	want(not R.jt(sq.get("activated")) and sq.get("mp") == sq.get("speed") and not sq.get("weapons", [{"fired": true}])[0]["fired"], "the wing cannot fly this round")
	want(not sq.has("treeFirstStrike") and not R.jt(sq.get("treeBonus")), "the bonus stayed on the wing")

func wall(cap) -> Array:   # hull damage taken in the second round: held still, moved
	fresh("thale", ["penitent", "penitent"], ["h_dominion"], ["A:0:0"], cap)
	order(); P[1]["hexMoved"] = 2; next_round()
	return P.map(func(u): return snappedf(R.cmdTaken(u), 0.001))

func c_hold() -> void:
	var taken := wall(0)
	want(taken == [0.5, 0.6], "the wall lets through " + str(taken))
func c_hold_alone() -> void:
	var taken := wall(null)
	want(taken == [0.6, 1.0], "the wall lets through " + str(taken))

# ---------------- 4 Hullbreakers ----------------
func c_gutship() -> void:
	var base: Dictionary = R.HULLS["c_reaver"]; var hull: Dictionary = R.HULLS["c_reaver_t"]; var row: Dictionary = R.TB.HULL_VARIANTS["c_reaver_t"]
	want(hull["w"] == [["scatter", "T"], ["scatter", "T"]] and hull["w"] != base["w"], "guns " + str(hull["w"]))
	want(hull["ab"] == "overburn" and row["mod"] == {"ab": "overburn"} and row["w"] == hull["w"], "the shipyard row and the hull disagree")
	var hits := []
	for tpl in ["c_reaver", "c_reaver_t"]:   # a target dead astern, where only the turrets reach
		fresh("sable", [tpl], ["h_dominion"]); dummy(E[0]); put(P[0], 10, 8, 0); put(E[0], 8, 8, 0)
		var n := 0
		for w in P[0]["weapons"]:
			if R.canFire(P[0], w, E[0]): n += 1
		hits.append(n)
	want(hits == [1, 2], "guns that bear astern: " + str(hits))

func weld(on: bool, picks := ["A:0:0"], more := {}) -> Dictionary:
	fresh("vesh", ["c_hulk", "c_hulk"], ["h_dominion"], picks, null, 0, {"treeMay": {"vesh:A:0:0": on}}.merged(more, true))
	B["treeChoices"] = {"ship": P[0]["id"], "other": P[1]["id"]}
	for u in P: hurt(u, [0.0, 0.2, 0.4])
	order()
	return P[0]

func c_weld() -> void:
	var even := strength(weld(false)); var ship := weld(true)
	want(strength(ship) > even + 0.05, "welded %.2f sections, an even repair %.2f" % [strength(ship), even])
	want(not ship["sec"].values().any(func(s): return R.jt(s.get("broken"))), "a section is still broken")

func c_weld_bolts() -> void:   # Double-Bolted raises every mended section, the one the rider patches included
	var ship := weld(true, ["A:0:0", "A:2:0"]); var names: Array = ship["sec"].keys(); names.sort()
	want(ship.get("treeBolted", {}).has(names[0]) and acted("vesh:A:2:0") > 0, "bolted sections " + str(ship.get("treeBolted")))

func c_weld_front() -> void:
	var ship := weld(true, ["A:0:0", "A:1:0"])   # Scrap to the Front: the flagship gives its own repair to another ship
	want(strength(ship) > 1.5, "the flagship ends at %.2f sections, without its patch" % strength(ship))

func rear_volleys(cap, mastery := 0) -> Array:
	fresh("sable", ["c_reaver"], ["h_dominion"], [], cap, mastery)
	dummy(E[0]); put(P[0], 8, 8, 0); put(E[0], 10, 8, 0); order(); next_round()
	P[0]["crit"] = -100   # no lucky critical hits
	var first := volley(P[0], E[0], gun("autocannon", 4)); R.events.append({"t": "between"})
	return [first, volley(P[0], E[0], gun("autocannon", 4))]

func c_knives() -> void:
	var plain := rear_volleys(null); var knives := rear_volleys(0)
	want(each(knives[0], plain[0], 1.1, 1.4), "first volley %s against %s" % [knives[0], plain[0]])
	want(knives[1] == plain[1], "second volley %s against %s" % [knives[1], plain[1]])

func c_knives_crit() -> void:
	var hits: Array = rear_volleys(0, 3)[0]; var cut: int = R.events.map(func(e): return e["t"]).find("between")
	var crits := [R.events.slice(0, cut), R.events.slice(cut)].map(func(l): return l.filter(func(e): return e["t"] == "hit").map(func(e): return R.jt(e["crit"])))
	want(hits.size() > 1 and crits[0].size() == hits.size() and not crits[0].has(false), "critical hits of the first volley: " + str(crits[0]))
	want(not crits[1].is_empty() and not crits[1].has(true), "critical hits of the second volley: " + str(crits[1]))

func private_wing(picks: Array) -> Dictionary:
	fresh("mott", ["c_hulk", "c_reaver"], ["h_dominion"], picks, 1)
	dummy(E[0]); put(P[0], 8, 8, 0); put(P[1], 8, 11, 0); put(E[0], 18, 14, 3); order()
	var mine: Array = B["units"].filter(func(u): return R.jt(u.get("treePrivate")) and not R.jt(u.get("dead")))
	want(mine.size() > 0, "fixture: the private wing should live")
	return mine[0] if mine.size() > 0 else {}

func strikes(private: bool) -> Array:   # two strikes in the next round and one in the round after
	var sq := private_wing([]); if sq.is_empty(): return [[], [], []]
	if not private: sq.erase("treePrivate")
	next_round(); put(sq, 10, 8); put(E[0], 11, 8, 3)
	var out := [volley(sq, E[0], gun("bombs", 3)), volley(sq, E[0], gun("bombs", 3))]
	next_round(); put(sq, 10, 8)
	return out + [volley(sq, E[0], gun("bombs", 3))]

func c_private() -> void:
	var plain := strikes(false); var mine := strikes(true)
	want(plain[0].size() > 1 and each(mine[0], plain[0], 1.08, 1.35), "first strike %s against %s" % [mine[0], plain[0]])
	want(mine[1] == plain[1], "second strike in the round %s against %s" % [mine[1], plain[1]])
	want(plain[2].size() > 1 and each(mine[2], plain[2], 1.08, 1.35), "first strike of the next round %s against %s" % [mine[2], plain[2]])

func c_private_patch() -> void:
	var sq := private_wing(["A:0:0"])
	want(not R.jt(sq.get("treeRemove")) and absf(float(R.z0(sq.get("treeBonus")))) < 0.001, "the patch bonus %s stays after the strike" % str(sq.get("treeBonus")))
	next_round()
	want(not R.jt(sq.get("dead")), "the private wing came apart")

func c_weld_crumb() -> void:
	fresh("vesh", ["c_hulk"], ["h_dominion"], []); var u = P[0]; var names := hurt(u, [1.0, 0.5, 1.0]); var s = u["sec"][names[1]]; var before = s["hp"]
	var crumb := 0.3 / float(u["sec"].values().reduce(func(a, x): return a + x["max"], 0.0)); var point := crumb * 10.0
	if not R.has_method("_mend_worst_first"): want(false, "one shared repair for the most damaged section"); return
	want(R._mend_worst_first(u, crumb) == [] and s["hp"] == before, "0.3 of a point was counted, %s to %s" % [before, s["hp"]])
	want(R._mend_worst_first(u, point) == [names[1]] and s["hp"] == before + 3, "3 points: %s to %s" % [before, s["hp"]])

# ---------------- 5 Glasswrights ----------------
func c_flak() -> void:
	fresh("aelith", ["i_carrier"], ["h_picket", "h_picket"], ["A:2:0"])
	B["treeChoices"] = {"enemy": E[0]["id"]}
	put(P[0], 8, 8, 0); order(); ground()
	var used := []
	for step in 3:
		for t in E:   # the chosen ship, then the other one as the control
			var sq = R.makeWing(P[0], {"q": 10, "r": 8}, R.wingKind(P[0]))
			t["weapons"] = [gun("flak", 1)]; t["intercepts"] = 2; t["dead"] = false; put(t, 11, 8, 3)
			for o in E:
				if not is_same(o, t): put(o, 20, 16, 3); o["intercepts"] = 0
			volley(sq, t, gun("bombs", 6, 1)); used.append(2 - int(t["intercepts"]))
			sq["dead"] = true
		next_round()
	want(used[2] == 0, "the chosen ship's flak fired in the next round: " + str(used))
	want(used[0] == 0 and used[3] > 0 and used[4] > 0 and used[5] > 0, "flak shots, chosen and other ship over three rounds: " + str(used))

func c_refraction() -> void:
	fresh("thorne", ["i_song"], ["h_dominion"], ["A:2:0"])
	var u = P[0]; order(); put(u, 8, 8, 0)
	u["hexMoved"] = u["speed"]; u["mp"] = 2; R.treeAfterMove(u)
	want(R.jt(u.get("treeDeep")), "a ship that moved its own speed is still in the open with movement left")
	u["treeDeep"] = 1; put(E[0], 13, 8, 3)
	want(R.hdist(E[0], u) == 5 and R.treeDeepBlocks(E[0], u), "a shot from range 5 finds it")
	put(E[0], 12, 8, 3)
	want(not R.treeDeepBlocks(E[0], u), "a shot from range 4 should find it")

func c_mirror_hit() -> void:
	var chance := []
	for moved in [0, 2]:
		fresh("thorne", ["i_song"], ["h_dominion"], ["A:2:1"]); order()
		put(P[0], 8, 8, 0); put(E[0], 11, 8, 3); P[0]["hexMoved"] = moved
		var w := gun("battery", 1); w["acc"] = 70
		chance.append(R.hitChance(E[0], w, P[0]))
	want(chance[0] == chance[1], "the chance to hit it still and moving: " + str(chance))

func c_mirror_facing() -> void:
	fresh("thorne", ["i_song"], ["h_dominion"], ["A:2:1"]); order()
	var u = P[0]; put(u, 8, 8, 0); put(E[0], 11, 8, 3); dummy(E[0]); E[0]["weapons"] = [gun("battery", 1)]
	var gunF := gun("battery", 1); gunF["arc"] = "F"; var gunS := gun("battery", 1); gunS["arc"] = "S"; u["weapons"] = [gunF, gunS]
	var both := []   # the facings from which the bow gun and the side gun both reach the enemy
	for f in 6:
		u["facing"] = f
		if R.inReach(u, gunF, E[0]) and R.inReach(u, gunS, E[0]): both.append(f)
	want(both.size() == 1, "fixture: one facing should serve both guns: " + str(both))
	if both.size() != 1: return
	for from in [both[0], (both[0] + 3) % 6]:   # kept when it is the best, taken when it is not
		u["facing"] = from; u["treeMirrorUsed"] = 0; R.treeAfterMove(u)
		want(u["facing"] == both[0], "from facing %d the ship was left on %d, its best is %d" % [from, u["facing"], both[0]])

# The Hullbreakers boss gives the same Command as Vell (surge). Its warning, the order and every move run through the real calls.
func boss_surge(own: String, picks: Array, cap = null, cmd = null) -> Variant:   # the boss's gutship, with the boss Command running
	var more := {"fac": "hullbreakers"}
	if cmd != null: more["cmdOverride"] = R.ADMIRALS[cmd]["cmd"]
	fresh(own, ["i_song" if R.ADMIRALS[own]["fac"] == "glasswrights" else "b_razor"], ["c_hulk", "c_reaver", "c_raider"], picks, cap, 0, more)
	E[0]["t"] = E[0]["t"].duplicate(true); E[0]["t"]["boss"] = true
	for e in E: dummy(e)
	put(P[0], 5, 8, 0); put(E[0], 18, 2, 3); put(E[1], 16, 8, 3); put(E[2], 18, 14, 3)
	B["round"] = 3; R.bossCmdTick(); next_round(); R.bossCmdFire()
	want(R.cmdActive("enemy", "surge") and not R.cmdActive("player", "surge"), "fixture: the boss Command should be running alone")
	return E[1]
func fly(u, hexes: int) -> bool:   # a real move of exactly this many hexes
	for state in R.computeReach(u).states:
		if R.moveHexCount(state) == hexes:
			R.moveUnit(u, state); return int(u["hexMoved"]) == hexes
	return false

func c_boss_deep() -> void:
	for f in [["thorne", null], ["vaelen", "thorne"]]:   # Vell himself, then Saro flying Vell's Command
		var u = boss_surge(f[0], ["A:2:0"], null, f[1])
		if f[1] != null: want(R.treeSkill("refraction") != null, "fixture: the second Command should bring Refraction Deepens")
		for left in [3, 0]:   # its base speed with the boss's 3 movement unspent, then every point spent
			if left == 0: u = boss_surge(f[0], ["A:2:0"], null, f[1])
			want(fly(u, int(u["speed"]) + 3 - left) and int(u["mp"]) == left, "fixture: the gutship has %s movement left, not %d" % [u["mp"], left])
			var blocked := []   # [rounds later, range] for each shot that was refused
			for later in 3:
				for d in [4, 5, 6]:
					put(P[0], int(u["q"]) - d, int(u["r"]), 0); R._tc = {}
					want(R.hdist(P[0], u) == d, "fixture: range")
					if R.treeDeepBlocks(P[0], u) or not R.canFire(P[0], gun("lance", 1), u): blocked.append([later, d])
				next_round()
			want(blocked.is_empty() and not R.jt(u.get("treeDeep")), "%s, %d movement left: no shot at [rounds later, range] %s" % [f[0], left, blocked])
	var hidden = boss_surge("thorne", ["A:2:0"]); hidden["treeDeep"] = 1; put(P[0], 10, 8, 0)
	want(R.hdist(P[0], hidden) == 6 and not R.treeDeepBlocks(P[0], hidden), "a battle saved with the flag on an enemy keeps it hidden")

func c_boss_mirror() -> void:
	var turned := []; var spent := 0
	for start in 6:
		for dir in [1, -1]:
			var u = boss_surge("thorne", ["A:2:1"]); u["weapons"] = [gun("battery", 1)]; u["weapons"][0]["arc"] = "F"
			put(u, 9, 8, start); R.rotateUnit(u, dir)
			if int(u["facing"]) != posmod(start + dir, 6): turned.append([start, dir, u["facing"]])
			spent += acted("thorne:A:2:1") + int(R.jt(u.get("treeMirrorUsed")))
	want(turned.is_empty() and spent == 0, "%d of 12 turns were changed, [start, turn, left on]: %s" % [turned.size(), turned.slice(0, 4)])

func c_boss_others() -> void:
	for f in [["thorne", ["A:0:1", "A:1:0", "A:2:0"], null], ["razormaw", ["A:0:0", "A:1:0", "A:2:0"], 0]]:
		var u = boss_surge(f[0], f[1], f[2]); put(E[2], int(u["q"]), int(u["r"]) + 1, 3)
		var ev = u.get("evBuff"); var used: Dictionary = B["treeStats"].duplicate() if B.get("treeStats") != null else {}
		R.rotateUnit(u, 1); u["treeStartFacing"] = posmod(int(u["facing"]) + 2, 6); R.treeAfterMove(u)   # a start facing is only stored on your ships today, so set one to reach that skill
		for k in ["treeDeep", "treeMirrorUsed", "treeAngleUsed", "treeRedNext"]: want(not R.jt(u.get(k)), "%s: an enemy ship holds %s" % [f[0], k])
		want(u.get("evBuff") == ev and (B.get("treeStats") if B.get("treeStats") != null else {}) == used, "%s: evasion %s, normally %s, uses %s" % [f[0], u.get("evBuff"), ev, B.get("treeStats")])

# ---------------- 6 Eclipse ----------------
func restore(adm: String, fleet: Array, picks: Array, hull := 0.1, power := 0, more := {}, cap = null) -> Array:   # the hull each ship gains
	fresh(adm, fleet, ["h_dominion"], picks, cap, 0, more)
	B["treeChoices"] = {"ship": P[1]["id"]}
	for u in P: u["hp"] = int(u["maxHp"] * hull)
	var before: Array = P.map(func(u): return u["hp"])
	B["round"] = 1 + power; order()
	return range(P.size()).map(func(i): return P[i]["hp"] - before[i])

func c_copies() -> void:
	var fleet := ["d_harvester", "d_harvester", "d_harvester"]
	var plain := restore("nekhet", fleet, []); var gave := restore("nekhet", fleet, ["A:2:1"])
	want(gave[0] == plain[0] and plain[0] > 0, "the flagship repaired %s, normally %s" % [gave[0], plain[0]])
	want(gave[1] >= plain[1] + plain[0] * 0.45, "the chosen ship repaired %s, normally %s" % [gave[1], plain[1]])
	want(gave[2] == plain[2], "the third ship repaired %s, normally %s" % [gave[2], plain[2]])

func c_ninth() -> void:
	var fleet := ["d_harvester", "d_harvester", "d_harvester", "d_harvester"]
	for power in 3:
		var plain := restore("nekhet", fleet, [], 0.02, power); var ninth := restore("nekhet", fleet, ["A:0:0"], 0.02, power)
		want(sum(ninth) > sum(plain), "power %d: the fleet repairs %s, normally %s" % [power + 1, sum(ninth), sum(plain)])
		want(ninth[1] >= plain[1] * 1.9 and ninth[0] == plain[0] and ninth[2] == plain[2] and ninth[3] == plain[3], "power %d: %s against %s" % [power + 1, ninth, plain])

# ---------------- 7 Chorus ----------------
func surge(picks: Array, hull: float, shares: Array, cap = null, may := {}) -> Dictionary:   # the chosen bio-ship after Regrowth surge
	fresh("mending", ["b_drone", "b_brood"], ["h_dominion"], picks, cap, 0, {"treeMay": may})
	var u = P.filter(func(x): return x["tpl"] == "b_brood")[0]
	B["treeChoices"] = {"ship": u["id"]}; u["hp"] = R.JSM.jsround(u["maxHp"] * hull); hurt(u, shares); order()
	return u

func c_skin() -> void:
	var plain := surge([], 0.9, [0.0, 0.5, 0.5]); var parts := strength(plain)
	var u := surge(["A:0:1"], 0.9, [0.0, 0.5, 0.5])
	want(u["hp"] == u["maxHp"], "hull %s of %s" % [u["hp"], u["maxHp"]])
	want(absf(strength(u) - parts) < 0.01, "sections %.2f, normally %.2f" % [strength(u), parts])
	want(absf(R.z0(u.get("tempHp")) - u["maxHp"] * 0.15) <= 1.0, "extra hull %s of %s" % [u.get("tempHp"), u["maxHp"]])

func c_skin_pairs() -> void: pairs_work("A:0:1")
func c_grow_pairs() -> void: pairs_work("A:0:0")
func pairs_work(skill: String) -> void:
	var u := surge([skill, "A:1:1"], 0.9, [0.0, 0.3, 0.3]); var one := strength(u)   # Growth Holds the Wound: again next round
	next_round()
	want(acted("mending:A:1:1") > 0 and strength(u) > one + 0.05, "sections %.2f, then %.2f" % [one, strength(u)])
	u = surge([skill], 0.9, [0.0, 0.3, 0.3], 1)   # What Was Torn Grows Back: the broken section returns whole
	var names: Array = u["sec"].keys(); names.sort(); var torn: Dictionary = u["sec"][names[0]]
	want(not R.jt(torn.get("broken")) and torn["hp"] == torn["max"], "the torn section is at %s of %s" % [torn["hp"], torn["max"]])
	want(strength(u) > 1.85, "the other sections stopped growing: %.2f" % strength(u))

func c_grow() -> void:
	var even := strength(surge(["A:0:0"], 0.5, [0.0, 0.3, 0.3], null, {"mending:A:0:0": false}))
	var u := surge(["A:0:0"], 0.5, [0.0, 0.3, 0.3]); var names: Array = u["sec"].keys(); names.sort()
	want(strength(u) > even - 0.02, "poured %.2f sections, an even regrowth %.2f" % [strength(u), even])
	want(not R.jt(u["sec"][names[0]].get("broken")) and u["sec"][names[0]]["hp"] > u["sec"][names[0]]["max"] * 0.7, "the broken section is at %s" % str(u["sec"][names[0]]["hp"]))

func c_events() -> void:
	var c := Campaign.new(); want(c.load_tables() == "", "campaign tables load")
	c.persist_on = false; c.fixed_clock = true
	for id in ["derelict", "storm", "tithe", "squall"]:
		c.rng.rnd_seed(4567); c.META = c.migrateMeta(c.defaultMeta()); c.META.admirals["matriarch"] = true
		c.newRun("matriarch", "chorus", {})
		var found: Array = c.EVENTS.filter(func(e): return e["id"] == id)
		var ev: Dictionary = c._event_for_faction(found[0]) if found.size() == 1 else {"o": []}
		var tested := 0
		for i in ev["o"].size():
			var o: Dictionary = ev["o"][i]; var r: Dictionary = o["r"] if o.get("r") is Dictionary else {}
			var price: bool = r.has("dmgOne") or r.has("dmgAll")
			if o.get("need") is Dictionary and (o["need"].has("shields") or o["need"].get("kind") == "lance"): want(false, "%s: \"%s\" needs a shield or a lance" % [id, o["l"]])
			if not price or not (r.has("xp") or r.has("cred")): continue
			tested += 1
			want(c.eventOptOk(o), "%s: \"%s\" cannot be taken" % [id, o["l"]])
			var hull := func(): return sum(c.RUN["fleet"].map(func(s): return float(s["hp"])))
			var gain := func(): return c.hullFunds() + sum(c.RUN["fleet"].map(func(s): return float(s["cap"]["xp"])))
			var h0: float = hull.call(); var g0: float = gain.call(); c.applyOutcome(r)
			want(hull.call() < h0 and gain.call() > g0, "%s: hull %s to %s, gain %s to %s" % [id, h0, hull.call(), g0, gain.call()])
			want(c.RUN["fleet"].all(func(s): return s["hp"] > 0), id + ": the price killed a ship")
		want(tested > 0, id + ": no rewritten choice with a price")

func mender(tpl: String, role: String) -> Dictionary:
	fresh("mending", [tpl, "b_drone"], ["h_dominion"], ["B:0:0"])
	for u in P: u["treeRole"] = role
	P[0]["hp"] = 10
	return P[0]

func c_mend_small() -> void:
	var gains := []
	for role in ["strike", "mend"]:
		var u := mender("b_drone", role); u["hullRegen"] = 2; R.startSideTurn("player"); gains.append(u["hp"] - 10)
	want(int(gains[0]) == 2 and int(gains[1]) == 3, "a regrowth of 2 gives plain and mend %s" % str(gains))

func c_mend_feed() -> void:
	var gains := []
	for role in ["strike", "mend"]:
		var u := mender("b_brood", role); R.chorusFeed(E[0], u); gains.append(u["hp"] - 10)
	want(gains[0] > 0 and gains[1] >= gains[0] + 1 and gains[1] <= gains[0] * 1.15 + 1, "the killer feeds on %s, with mend %s" % gains)

# ---------------- 8 Meridian ----------------
func c_kassar() -> void:
	var out := []
	for mastery in 2:
		fresh("kassar", ["h_dominion"], ["c_hulk"], [], 0, mastery); dummy(E[0]); put(P[0], 8, 8, 0); put(E[0], 12, 8, 3)
		out.append(volley(P[0], E[0], gun("autocannon", 6)))
	want(each(out[1], out[0], 1.03, 1.07), "with Mastery I %s, without %s" % [out[1], out[0]])

func standard(picks: Array) -> Array:   # shields as a share of the maximum: flagship, in its line, out of it
	fresh("maren", ["h_dominion", "h_dominion", "h_vanguard"], ["c_hulk"], picks, 1)
	put(P[0], 8, 8, 0); put(P[1], 11, 8, 0); put(P[2], 7, 13, 0); order()
	return P.map(func(u): return snappedf(float(u["shp"]) / float(u["shMax"]), 0.01))

func c_standard() -> void:
	var got := standard([])
	want(got[0] >= 1.23 and got[1] >= 1.23 and got[2] == 1.0, "shields after the order: " + str(got))

func c_standard_both() -> void:
	fresh("maren", ["h_dominion", "h_dominion", "h_dominion"], ["c_hulk"], ["A:0:0"], null)
	for i in 3: put(P[i], 8 + 3 * i, 8, 0)
	order(); var column := float(P[1]["shp"]) / float(P[1]["shMax"])
	fresh("maren", ["h_dominion", "h_dominion", "h_dominion"], ["c_hulk"], ["A:0:0"], 1)
	for i in 3: put(P[i], 8 + 3 * i, 8, 0)
	order(); var both := float(P[1]["shp"]) / float(P[1]["shMax"])
	want(column > 1.2 and both >= column + 0.2, "column alone %.2f, with the standard %.2f" % [column, both])
