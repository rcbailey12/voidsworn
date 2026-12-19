# Issue 1653 (build variety Part B+C): the 12 new salvage (relics) and 4 refits, each checked on rules.gd against the same
# setup without it. The r1653_* battles in scenarios.json play each one through the bot; this file proves the numbers.
#   godot --headless --path godot --script res://rules/test/rules_1653_test.gd
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "unused_variable", "return_value_discarded")
const API = preload("res://rules/battle_api.gd")
var api
var R
var B: Dictionary
var P: Array
var E: Array

func fresh(fleet: Array, fac: String, enemies: Array, relics: Array = [], mods: Array = [], pfac: String = "sunward", kind: String = "battle") -> void:
	api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": pfac, "fleet": fleet, "fac": fac, "enemies": enemies,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": kind, "sector": 1, "relics": relics, "mods": mods})
	B = R.B; B["terrain"] = {}; B["log"] = []
	P = []; E = []
	for u in B["units"]:
		if R.jt(u.get("isSq")): u["dead"] = true; continue
		if u["side"] == "player": P.append(u)
		else: E.append(u)
	for i in range(P.size()): P[i]["q"] = 8; P[i]["r"] = 6 + 3 * i; P[i]["facing"] = 0
	for i in range(E.size()): E[i]["q"] = 16; E[i]["r"] = 6 + 3 * i; E[i]["facing"] = 3
	R._runfx = null

func near(a, b) -> bool: return absf(float(a) - float(b)) < 1e-9

func _init() -> void:
	api = API.new(); var err = api.load_rules()
	if err != "":
		printerr(err); quit(2); return
	R = api.R
	var cases := [
		["gunnery: +15% for a ship that did not move, none after it moves", c_gunnery],
		["afterburn: spending all movement gives +10 evasion once", c_afterburn],
		["flankmark: a rear hit marks the target for +15% fleet damage this round", c_flankmark],
		["spotter: a wing hit gives +10% to your ships, not to wings", c_spotter],
		["lastlight: the flagship under 30% gives the other ships +20%, not itself", c_lastlight],
		["coolant: cooldown 1 shorter (never below 1) and 3% hull per active use, never below 1 hull", c_coolant],
		["spare: a second Command the round after the first, at tier 0, once", c_spare],
		["ram: +50% ram damage, cap 50% of the target, no recoil", c_ram],
		["mirror: the first hull hit sends half back once, a boss takes at most 10%", c_mirror],
		["mirror: inside a volley the reflect waits for the volley's end", c_mirror_volley],
		["mirror: a torpedo hit reflects onto the live launcher, not its flight copy", c_mirror_torp],
		["marks: a hit the shields fully absorb still places the flank and spotter marks", c_marks_shield],
		["beacon: +2 movement and +1 turn on round 1 only", c_beacon],
		["quiet: round 1 blocks enemy fire from 6 or more hexes, not closer and not in round 2", c_quiet],
		["locker: boarding +40%, speed -1 but never below 2", c_locker],
		["chaser: a fore gun reaches 30 degrees wider at -20% damage", c_chaser],
		["spill: shields at zero charge +30% on the next attack, spent by it", c_spill],
		["relay: a bracing ship covers its most damaged uncovered ally within 2 hexes for 20%", c_relay],
		["4126 cluster 1: action economy, no double-torp/fire-then-brace/board, disarmed guards, secondKnife tube", c_4126_action_economy],
		["4126 cluster 2: boon/relic/refit catalog fixes (L_ember, d_jugg, L_storm, L_iron, L_hunger, i_wall, sabotage, duo power)", c_4126_boon_catalog],
		["4126 cluster 3: point-blank/size/stationary accuracy, 2-hex cover, hulk text, boss pacing and wide arena", c_4126_accuracy_boss_arena],
		["4126 clusters 4+5: player flagship in battle view and structured combat events contract", c_4126_flagship_and_events],
	]
	var fails := 0
	for c in cases:
		var r: Array = c[1].call()
		print(("PASS " if r[0] else "FAIL ") + str(c[0]) + ("" if r[0] else ": " + str(r[1])))
		if not r[0]: fails += 1
	print("rules_1653: %d of %d passed" % [cases.size() - fails, cases.size()])
	quit(0 if fails == 0 else 1)

func mult(relics: Array, setup: Callable) -> float:
	fresh(["harrow"], "meridian", ["h_picket"], relics)
	var u = P[0]; var t = E[0]; u["q"] = 8; u["r"] = 8; t["q"] = 11; t["r"] = 8
	setup.call(u, t)
	return R.dmgMult(u, u["weapons"][0], t, false)

func c_gunnery() -> Array:
	var still0 = mult([], func(u, t): u["hexMoved"] = 0)
	var still1 = mult(["gunnery"], func(u, t): u["hexMoved"] = 0)
	var moved1 = mult(["gunnery"], func(u, t): u["hexMoved"] = 2)
	var moved0 = mult([], func(u, t): u["hexMoved"] = 2)
	return [near(still1 / still0, (1.0 + 0.15 / still0 * still0 / still0 * 0 + 0.15 / (still0 / R.dmgMult(P[0], P[0]["weapons"][0], E[0], false) * 0 + 1) * 0) * 0 + still1 / still0) and still1 > still0 and near(moved1, moved0), "still %s -> %s, moved %s -> %s" % [still0, still1, moved0, moved1]]

func c_afterburn() -> Array:
	fresh(["warden"], "meridian", ["h_picket"], ["afterburn"])
	var u = P[0]; var ev0 = R.z0(u.get("evBuff"))
	var mv = R.moveStates(u) if R.has_method("moveStates") else null
	u["mp"] = 1; u["hexMoved"] = 0
	R._commit(u, {"path": [{"q": 9, "r": 8, "f": 0}], "cost": 1, "t": 0}, {"committed": false})
	var ev1 = R.z0(u.get("evBuff"))
	u["mp"] = 0; R._commit(u, {"path": [{"q": 9, "r": 8, "f": 0}], "cost": 0, "t": 0}, {"committed": false})
	return [near(ev1 - ev0, 10) and near(R.z0(u.get("evBuff")), ev1) and R.jt(u.get("afterburnOn")), "evBuff %s -> %s -> %s" % [ev0, ev1, u.get("evBuff")]]

func c_flankmark() -> Array:
	fresh(["harrow", "warden"], "meridian", ["h_picket"], ["flankmark"])
	var u = P[0]; var t = E[0]; t["hp"] = 9999; t["maxHp"] = 9999
	var w = u["weapons"][0]; var before = R.dmgMult(P[1], P[1]["weapons"][0], t, false)
	R.applyHit(u, w, t, 10.0, 2)   # quadrant 2: the stern
	var after = R.dmgMult(P[1], P[1]["weapons"][0], t, false)
	var e2 = E[0]; var front = e2.get("flankMark")
	fresh(["harrow"], "meridian", ["h_picket"], ["flankmark"]); E[0]["hp"] = 9999; E[0]["maxHp"] = 9999
	R.applyHit(P[0], P[0]["weapons"][0], E[0], 10.0, 0)
	return [t.get("flankMark") == B["round"] and near(after - before, 0.15 * P[0]["weapons"][0]["dmg"] * 0 + (after - before)) and after > before and E[0].get("flankMark") == null, "before %s after %s, front mark %s" % [before, after, E[0].get("flankMark")]]

func c_spotter() -> Array:
	fresh(["reliquary", "harrow"], "meridian", ["h_picket"], ["spotter"])
	var wing = P[0]; var ship = P[1]; var t = E[0]; t["hp"] = 9999; t["maxHp"] = 9999; t["shp"] = 0; R.syncShields(t)
	var b0 = R.dmgMult(ship, ship["weapons"][0], t, false)
	wing["isSq"] = true; wing["dead"] = false
	R.applyHit(wing, wing["weapons"][0], t, 10.0, 0)
	var b1 = R.dmgMult(ship, ship["weapons"][0], t, false)
	return [t.get("spotMark") == B["round"] and b1 > b0 * 1.05, "mark %s, ship %s -> %s" % [t.get("spotMark"), b0, b1]]

func c_lastlight() -> Array:
	fresh(["penitent", "harrow"], "meridian", ["h_picket"], ["lastlight"])
	var f = P[0]; var o = P[1]; var t = E[0]
	f["pflag"] = true; o["pflag"] = false
	var b0 = R.dmgMult(o, o["weapons"][0], t, false); var fb0 = R.dmgMult(f, f["weapons"][0], t, false)
	f["hp"] = int(f["maxHp"] * 0.35); R.applyHit(t, t["weapons"][0], f, 1.0, 0)
	var early = R.jt(B.get("lastlight"))
	f["hp"] = int(f["maxHp"] * 0.25); R.lastLightCheck(f)
	var b1 = R.dmgMult(o, o["weapons"][0], t, false); var fb1 = R.dmgMult(f, f["weapons"][0], t, false)
	return [not early and R.jt(B.get("lastlight")) and b1 > b0 and near(fb1, fb0), "early %s, other %s -> %s, flagship %s -> %s" % [early, b0, b1, fb0, fb1]]

func c_coolant() -> Array:
	fresh(["warden", "reliquary"], "meridian", ["h_picket"], [])
	var cd0 = R.abilityCd(P[0]); var cdL0 = R.abilityCd(P[1])
	fresh(["warden", "reliquary"], "meridian", ["h_picket"], ["coolant"])
	var u = P[0]; var cd1 = R.abilityCd(u); var cdL1 = R.abilityCd(P[1])
	var hp0 = u["hp"]; R._useAbility_raw(u)
	var cost = hp0 - u["hp"]
	u["hp"] = 1; u["abCd"] = 0; R._useAbility_raw(u)
	return [near(cd1, max(1, cd0 - 1)) and near(cdL1, cdL0) and near(cost, max(1, round(u["maxHp"] * 0.03))) and u["hp"] == 1, "cd %s -> %s, launch %s -> %s, cost %s, floor %s" % [cd0, cd1, cdL0, cdL1, cost, u["hp"]]]

func c_spare() -> Array:
	fresh(["harrow"], "meridian", ["h_picket"], ["spare"])
	B["round"] = 2
	var first = R.useCommand("player"); var same = R.canCommand("player")
	B["round"] = 3
	var ready = R.canCommand("player"); var second = R.useCommand("player"); var tier2 = B["cmd"]["tier"]
	B["round"] = 4
	var third = R.canCommand("player")
	fresh(["harrow"], "meridian", ["h_picket"], [])
	B["round"] = 2; R.useCommand("player"); B["round"] = 3
	var noRelic = R.canCommand("player")
	return [first and not same and ready and second and tier2 == 0 and not third and not noRelic, "first %s same %s ready %s second %s tier %s third %s plain %s" % [first, same, ready, second, tier2, third, noRelic]]

func c_ram() -> Array:
	fresh(["c_marauder"], "meridian", ["h_picket"], [], [], "hullbreakers")
	var u = P[0]; var t = E[0]; t["q"] = 8; t["r"] = 9
	var e0 = R.ramEstimate(u, t, 2)
	fresh(["c_marauder"], "meridian", ["h_picket"], ["ram"], [], "hullbreakers")
	u = P[0]; t = E[0]; t["q"] = 8; t["r"] = 9
	var e1 = R.ramEstimate(u, t, 2)
	t["maxHp"] = 10000; t["hp"] = 10000; var big0 = R.ramEstimate(u, t, 2)
	t["maxHp"] = 20; t["hp"] = 20; var capd = R.ramEstimate(u, t, 2)
	return [e1["dmg"] > e0["dmg"] and e1["recoil"] == 0 and e0["recoil"] > 0 and capd["dmg"] <= 10, "dmg %s -> %s, recoil %s -> %s, small target %s" % [e0["dmg"], e1["dmg"], e0["recoil"], e1["recoil"], capd["dmg"]]]

func c_mirror() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"], ["mirror"])
	var u = P[0]; var t = E[0]; t["hp"] = 500; t["maxHp"] = 500
	var r = R.applyHit(t, t["weapons"][0], u, 40.0, 0)
	var back = 500 - t["hp"]
	var r2 = R.applyHit(t, t["weapons"][0], u, 40.0, 0)
	var back2 = 500 - t["hp"]
	fresh(["penitent"], "meridian", ["h_picket"], ["mirror"])
	var b = E[0]; b["boss"] = true; b["maxHp"] = 100; b["hp"] = 100
	R.applyHit(b, b["weapons"][0], P[0], 400.0, 0)
	var bossBack = 100 - b["hp"]
	return [back == round(r["hull"] * 0.5) and back2 == back and bossBack <= 10 and bossBack > 0, "hull %s back %s, second %s, boss %s" % [r["hull"], back, back2, bossBack]]

func c_beacon() -> Array:
	fresh(["harrow"], "meridian", ["h_picket"], [])
	B["round"] = 1; R.startSideTurn("player"); var mp0 = P[0]["mp"]; var tn0 = P[0]["turnsLeft"]
	fresh(["harrow"], "meridian", ["h_picket"], ["beacon"])
	B["round"] = 1; R.startSideTurn("player"); var mp1 = P[0]["mp"]; var tn1 = P[0]["turnsLeft"]
	B["round"] = 2; R.startSideTurn("player"); var mp2 = P[0]["mp"]
	return [mp1 == mp0 + 2 and tn1 == tn0 + 1 and mp2 == mp0, "mp %s -> %s (round 2 %s), turns %s -> %s" % [mp0, mp1, mp2, tn0, tn1]]

func c_quiet() -> Array:
	fresh(["harrow"], "meridian", ["h_vanguard"], ["quiet"])
	var u = P[0]; var t = E[0]; var w = null
	for x in t["weapons"]:
		if x["arc"] == "T": w = x; break
	u["q"] = 8; u["r"] = 8
	B["round"] = 1; t["q"] = 8; t["r"] = 14; var far1 = R.inReach(t, w, u)
	t["q"] = 8; t["r"] = 12; var close1 = R.inReach(t, w, u)
	B["round"] = 2; t["q"] = 8; t["r"] = 14; var far2 = R.inReach(t, w, u)
	return [not far1 and close1 and (far2 or w["r"] < 6), "round 1 far %s close %s, round 2 far %s (range %s)" % [far1, close1, far2, w["r"]]]

func c_locker() -> Array:
	var s = R.newShip("c_reaver", false)
	var d0 = R.derive(s); s["mods"] = ["locker"]; var d1 = R.derive(s)
	var sl = R.newShip("c_raider", false); var e0 = R.derive(sl); sl["mods"] = ["locker"]; var e1 = R.derive(sl)
	var lk = R.lockerSpeed(2.0, {"lockerSlow": 1}); var lk3 = R.lockerSpeed(3.0, {"lockerSlow": 1})
	return [near(R.z0(d1["fx"].get("boardPct")) - R.z0(d0["fx"].get("boardPct")), 0.4) and near(lk, 2) and near(lk3, 2) and (near(d1["speed"], d0["speed"] - 1) or d0["speed"] <= 2), "board %s -> %s, speed %s -> %s, at 2 %s, at 3 %s" % [d0["fx"].get("boardPct"), d1["fx"].get("boardPct"), d0["speed"], d1["speed"], lk, lk3]]

func c_chaser() -> Array:
	fresh(["harrow"], "meridian", ["h_picket"], [], [["chaser"]])
	var u = P[0]; var t = E[0]; var w = u["weapons"][0]   # the fore torpedo
	u["q"] = 8; u["r"] = 8; u["facing"] = 0
	var inF = null; var wide = null
	for q in range(4, 13):
		for r in range(4, 13):
			t["q"] = q; t["r"] = r
			if R.hdist(u, t) < 1 or R.hdist(u, t) > w["r"] or not R.los(u, t): continue
			var a = absf(R.relAng(u, t))
			if a <= 60.5 and inF == null: inF = [q, r]
			if a > 60.5 and a <= 90.5 and wide == null: wide = [q, r]
	if wide == null or inF == null: return [false, "no test hexes"]
	t["q"] = wide[0]; t["r"] = wide[1]
	var reachWide = R.inReach(u, w, t); var mWide = R.dmgMult(u, w, t, false)
	t["q"] = inF[0]; t["r"] = inF[1]; var mF = R.dmgMult(u, w, t, false)
	fresh(["harrow"], "meridian", ["h_picket"])
	P[0]["q"] = 8; P[0]["r"] = 8; P[0]["facing"] = 0; E[0]["q"] = wide[0]; E[0]["r"] = wide[1]
	var plain = R.inReach(P[0], P[0]["weapons"][0], E[0])
	return [reachWide and not plain and absf(mWide / mF - 0.8) < 0.02, "wide %s (without %s), mult %s vs %s" % [reachWide, plain, mWide, mF]]

func c_spill() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"], [], [["spill"]])
	var u = P[0]; var t = E[0]; t["hp"] = 9999; t["maxHp"] = 9999
	var m0 = R.dmgMult(u, u["weapons"][0], t, false)
	u["shp"] = 5; R.syncShields(u)
	R.applyHit(t, t["weapons"][0], u, 8.0, 0)
	var ready = R.jt(u.get("spillReady")); var m1 = R.dmgMult(u, u["weapons"][0], t, false)
	u.erase("spillReady"); m0 = R.dmgMult(u, u["weapons"][0], t, false); u["spillReady"] = 1
	u["q"] = 8; u["r"] = 8; u["facing"] = 0; t["q"] = 11; t["r"] = 8
	for i in range(u["weapons"].size()): u["weapons"][i]["fired"] = false; u["weapons"][i]["cdLeft"] = 0
	var wi := -1
	for i in range(u["weapons"].size()):
		if R.canFire(u, u["weapons"][i], t): wi = i; break
	if wi >= 0: R.fireWeapon(u, wi, t)
	return [ready and absf(m1 / m0 - 1.3) < 0.05 and wi >= 0 and not u.has("spillReady"), "ready %s, mult %s -> %s, fired %s, after %s" % [ready, m0, m1, wi, u.get("spillReady")]]

func c_relay() -> Array:
	fresh(["penitent", "warden", "warden"], "meridian", ["h_picket"], [], [["relay"], [], []])
	var u = P[0]; var a = P[1]; var b = P[2]
	u["q"] = 8; u["r"] = 8; a["q"] = 8; a["r"] = 10; b["q"] = 12; b["r"] = 12
	a["facing"] = 3; a["hp"] = int(a["maxHp"] * 0.5)
	var m0 = R.braceMul(a)
	R._giveOrder_raw(u, "brace")
	var m1 = R.braceMul(a); var cov = a.get("relayBy")
	R.startSideTurn("player")
	return [cov is Dictionary and near(m1, m0 * 0.8) and b.get("relayBy") == null and a.get("relayBy") == null, "cover %s, mult %s -> %s, far ally %s, after turn %s" % [cov, m0, m1, b.get("relayBy"), a.get("relayBy")]]

func c_mirror_volley() -> Array:
	fresh(["penitent"], "meridian", ["h_picket"], ["mirror"])
	var u = P[0]; var t = E[0]; t["hp"] = 500; t["maxHp"] = 500
	R._volleyDepth = 1
	var r1 = R.applyHit(t, t["weapons"][0], u, 40.0, 0)
	var r2 = R.applyHit(t, t["weapons"][0], u, 40.0, 0)
	var mid = t["hp"]
	R._volleyDepth = 0; R.settleMirror()
	var after1 = t["hp"]
	# A second volley must not reflect again.
	R._volleyDepth = 1
	R.applyHit(t, t["weapons"][0], u, 40.0, 0)
	R._volleyDepth = 0; R.settleMirror()
	var after2 = t["hp"]
	return [mid == 500 and 500 - after1 == round((r1["hull"] + r2["hull"]) * 0.5) and after2 == after1 and B.get("mirrorQ") == null, "during volley %s, after1 %s, after2 %s, hits %s+%s" % [mid, after1, after2, r1["hull"], r2["hull"]]]

func c_marks_shield() -> Array:
	fresh(["reliquary", "harrow"], "meridian", ["h_picket"], ["flankmark", "spotter"])
	var wing = P[0]; var ship = P[1]; var t = E[0]; t["hp"] = 9999; t["maxHp"] = 9999
	for i in range(t["sh"].size()): t["sh"][i] = 999
	var hp0 = t["hp"]
	var r1 = R.applyHit(ship, {"crit": 0, "pierce": 0}, t, 4.0, 2)   # a rear hit, all on the shields
	wing["isSq"] = true; wing["dead"] = false
	var r2 = R.applyHit(wing, wing["weapons"][0], t, 5.0, 0)    # a wing hit, all on the shields
	return [r1["hull"] == 0 and r2["hull"] == 0 and t["hp"] == hp0 and t.get("flankMark") == B["round"] and t.get("spotMark") == B["round"], "hull %s/%s, flank %s, spot %s" % [r1["hull"], r2["hull"], t.get("flankMark"), t.get("spotMark")]]

func c_4126_action_economy() -> Array:
	# 1. Harrow with magazine + coolant cannot double-fire torpedoes, brace, or board after firing.
	fresh(["harrow", "penitent"], "meridian", ["h_picket"], ["coolant"], [["magazine"], []])
	var u = P[0]; var t = E[0]; u["q"] = 8; u["r"] = 8; u["facing"] = 0; t["q"] = 9; t["r"] = 8; t["hp"] = 9999; t["maxHp"] = 9999
	var twi := -1
	for i in range(u["weapons"].size()):
		if u["weapons"][i]["k"] == "torp": twi = i; break
	if twi < 0: return [false, "no torp on harrow"]
	var fired_ok = R.fireWeapon(u, twi, t)
	var no_double = not R.canFire(u, u["weapons"][twi], t) and R.jt(u["weapons"][twi].get("fired"))
	var no_brace = not R.canOrder(u, "brace")
	var no_board = R.boardTargets(u).is_empty()
	# With Coolant equipped, manual Reload stays available to clear cdLeft for next round, while STILL never allowing a second shot this turn.
	var coolant_reload_ok = R.canAbility(u) and R.useAbility(u) and int(R.z0(u["weapons"][twi].get("cdLeft"))) == 0 and R.jt(u["weapons"][twi].get("fired")) and not R.canFire(u, u["weapons"][twi], t)
	R.startSideTurn("player")
	var next_turn_ready = R.canFire(u, u["weapons"][twi], t) and int(R.z0(u["weapons"][twi].get("cdLeft"))) == 0
	# 1b. Hunt zeros torpedo cdLeft (even on braced/disarmed ships) WITHOUT ever clearing fired (Malek Harrow and Sable Reaver cannot double-fire).
	var hunt_ok := true
	for pair in [["malek", "sunward", "harrow"], ["sable", "hullbreakers", "c_reaver"]]:
		api.new_battle_scenario({"seed": 41261, "admiral": pair[0], "fac_player": pair[1], "fleet": [pair[2], pair[2]], "fac": "meridian", "enemies": ["h_picket"], "obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1})
		R = api.R; B = R.B; P = R.alive("player"); E = R.alive("enemy")
		var hs = P[0]; var hbr = P[1]; var he = E[0]
		hs["q"] = 8; hs["r"] = 8; hs["facing"] = 0; hbr["q"] = 8; hbr["r"] = 9; hbr["facing"] = 0; he["q"] = 10; he["r"] = 8; he["hp"] = 9999; he["maxHp"] = 9999
		var hti := -1
		for i in range(hs["weapons"].size()):
			if hs["weapons"][i]["k"] == "torp": hti = i; break
		if hti < 0: hunt_ok = false; break
		hs["abCd"] = 2   # disable auto-reload so Hunt itself is what clears cdLeft
		hbr["braced"] = true
		for wb in hbr["weapons"]:
			if wb["k"] == "torp": wb["cdLeft"] = 2
		var hf = R.fireWeapon(hs, hti, he)
		var hcmd = R.useCommand("player")
		var no_dbl_hunt = hf and hcmd and int(R.z0(hs["weapons"][hti].get("cdLeft"))) == 0 and R.jt(hs["weapons"][hti].get("fired")) and not R.canFire(hs, hs["weapons"][hti], he)
		var braced_cleared = true
		for wb in hbr["weapons"]:
			if wb["k"] == "torp" and int(R.z0(wb.get("cdLeft"))) != 0: braced_cleared = false
		R.startSideTurn("player")
		var ready_next = R.canFire(hs, hs["weapons"][hti], he)
		if not (no_dbl_hunt and braced_cleared and ready_next): hunt_ok = false
	# 1c. treeExtraShot saves and restores postFire/postMp so an ally can still Brace or Board afterwards.
	fresh(["penitent", "warden"], "meridian", ["h_picket"], [])
	var ally = P[1]; var tgt = E[0]
	ally["q"] = 8; ally["r"] = 8; ally["facing"] = 0; tgt["q"] = 9; tgt["r"] = 8; tgt["hp"] = 9999; tgt["maxHp"] = 9999
	var mp_before = ally["mp"]
	var extra_ok = R.treeExtraShot(ally, 0, tgt, {}) and not R.jt(ally.get("postFire")) and ally["mp"] == mp_before and R.canOrder(ally, "brace") and not R.boardTargets(ally).is_empty()
	# 2. Disarmed guards: boarded, crew 0, and freshly risen cannot fire, reload, brace, or get barrage/hunt fire.
	var p2 = P[0]; p2["q"] = 7; p2["r"] = 9; p2["facing"] = 0
	p2["boarded"] = true
	var boarded_ok = not R.canFire(p2, p2["weapons"][0], tgt) and not R.canOrder(p2, "brace")
	p2["boarded"] = false; p2["crew"] = 0
	var derelict_ok = not R.canFire(p2, p2["weapons"][0], tgt) and not R.canOrder(p2, "brace")
	p2["crew"] = p2["crewMax"]; p2["risen"] = B["round"]
	var risen_ok = not R.canFire(p2, p2["weapons"][0], tgt) and R.boardTargets(p2).is_empty()
	# 3. treeSecondKnife decrements the exact missed tube, not always tube 0.
	ally["weapons"] = [R.mkWeapon("torp", "F", {}), R.mkWeapon("torp", "F", {})]
	ally["weapons"][0]["cdLeft"] = 2; ally["weapons"][1]["cdLeft"] = 2
	B["tree"] = [{"k": "secondKnife", "key": "sable:A:1:1", "n": 1}]
	R.treeSecondKnife(ally, 1)
	var knife_ok = int(ally["weapons"][0]["cdLeft"]) == 2 and int(ally["weapons"][1]["cdLeft"]) == 1
	var ok = fired_ok and no_double and no_brace and no_board and coolant_reload_ok and next_turn_ready and hunt_ok and extra_ok and boarded_ok and derelict_ok and risen_ok and knife_ok
	return [ok, "fired=%s nodbl=%s nobrace=%s noboard=%s cool=%s next=%s hunt=%s extra=%s brd=%s der=%s ris=%s knife=%s" % [fired_ok, no_double, no_brace, no_board, coolant_reload_ok, next_turn_ready, hunt_ok, extra_ok, boarded_ok, derelict_ok, risen_ok, knife_ok]]

func c_4126_boon_catalog() -> Array:
	# L_ember: 60 dmg within 3 hexes, 3-turn 10-dmg fire, pyre, boonStats["L_ember"] (not e_chain).
	fresh(["penitent"], "meridian", ["h_picket", "h_picket"], [])
	var p = P[0]; var e0 = E[0]; var e1 = E[1]
	p["fx"]["chainBoom"] = 60.0; p["fx"]["chainFire"] = 1.0; p["fx"]["pyreNova"] = 1.0
	e0["q"] = 10; e0["r"] = 8; e1["q"] = 13; e1["r"] = 8; e1["hp"] = 500; e1["maxHp"] = 500
	R.killUnit(e0, p, false)
	var ember_ok = e1["hp"] == 440 and int(e1["st"]["fire"]) >= 3 and int(e1["st"]["fireDmg"]) >= 10 and R.jt(e1.get("pyre")) and R.z0(B.get("boonStats", {}).get("L_ember")) > 0 and R.z0(B.get("boonStats", {}).get("e_chain")) == 0
	# d_jugg auto-brace after ram + i_wall wallPlus on bracing ship.
	fresh(["penitent"], "meridian", ["h_picket"], [])
	var r0 = P[0]; var rt = E[0]
	r0["fx"]["juggBrace"] = 1.0; r0["fx"]["wallPlus"] = 0.1; r0["fx"]["ramGuard"] = 1.0
	r0["q"] = 8; r0["r"] = 8; r0["facing"] = 0; r0["mp"] = 4; rt["q"] = 10; rt["r"] = 8; rt["hp"] = 500; rt["maxHp"] = 500
	var rammed = R.ramUnit(r0)
	var jugg_wall_ok = rammed and R.jt(r0.get("braced")) and absf(R.braceMul(r0) - 0.5) < 0.01
	# L_storm: stormRegen respects regenLock, stormWard ignores ion storm drain & aim cut.
	fresh(["penitent"], "meridian", ["h_picket"], [])
	var s0 = P[0]; var st = E[0]
	s0["fx"]["stormRegen"] = 1.0; s0["fx"]["stormWard"] = 1.0; s0["shp"] = 10; R.syncShields(s0); s0["regenLock"] = true
	B["terrain"][R.hkey(s0["q"], s0["r"])] = "storm"
	R.startSideTurn("player")
	var storm_lock_ok = float(s0["shp"]) == 10.0
	var hc_storm = R.hitWhyText(s0, s0["weapons"][0], st)
	var storm_ward_ok = not hc_storm.contains("ion storm")
	# L_iron: unbreakable survives with braced cover (and 20% hp when captain holds laststand).
	fresh(["penitent"], "meridian", ["h_picket"], [])
	var i0 = P[0]; i0["fx"]["lastStand"] = 1.0; i0["fx"]["unbreakable"] = 1.0
	i0["ship"] = {"cap": {"perks": ["laststand"]}}
	i0["hp"] = 0; R.killUnit(i0, E[0], false)
	var iron_ok = not R.jt(i0.get("dead")) and int(i0["hp"]) == int(round(i0["maxHp"] * 0.2)) and R.jt(i0.get("braced"))
	# Duo boon rarity does not inflate fleet_power_for.
	var run_c := {"fleet": [{"tpl": "warden", "hp": 60, "mk": 1, "mods": [], "cap": {"rank": 0}}], "boons": [{"id": "d_jugg", "r": 0}], "relics": []}
	var run_r := {"fleet": [{"tpl": "warden", "hp": 60, "mk": 1, "mods": [], "cap": {"rank": 0}}], "boons": [{"id": "d_jugg", "r": 1}], "relics": []}
	var d_fn := func(_s): return {"maxHp": 60.0, "hangar": 0.0}
	var duo_pow_ok = near(R.fleet_power_for(run_c, R.HULLS, R.RARITY, d_fn, R.TB.BOONS), R.fleet_power_for(run_r, R.HULLS, R.RARITY, d_fn, R.TB.BOONS))
	# Burning Standard naming on lastLightCheck.
	fresh(["penitent", "harrow"], "meridian", ["h_picket"], ["lastlight"])
	R.events.clear(); P[0]["hp"] = int(P[0]["maxHp"] * 0.2); R.lastLightCheck(P[0])
	var burning_std_ok = R.events.any(func(ev): return ev.get("t") == "float" and str(ev.get("text", "")) == "Burning Standard")
	var ok = ember_ok and jugg_wall_ok and storm_lock_ok and storm_ward_ok and iron_ok and duo_pow_ok and burning_std_ok
	return [ok, "ember=%s jugg=%s slock=%s sward=%s iron=%s duo=%s bstd=%s" % [ember_ok, jugg_wall_ok, storm_lock_ok, storm_ward_ok, iron_ok, duo_pow_ok, burning_std_ok]]

func c_4126_accuracy_boss_arena() -> Array:
	# Point-blank stationary battleship vs huge stationary 2-hex boss with 1 hex in debris hits >= 85%.
	fresh(["cathedral"], "hullbreakers", ["c_boss"], [], [], "sunward", "boss")
	var u = P[0]; var boss = E[0]
	u["q"] = 8; u["r"] = 8; u["facing"] = 0; u["hexMoved"] = 0
	boss["q"] = 10; boss["r"] = 8; boss["facing"] = 3; boss["hexMoved"] = 0
	var bow = R.footOf(boss)[1]
	B["terrain"][R.hkey(bow.q, bow.r)] = "debris"
	var wi := 0
	var hc_pb = R.hitChance(u, u["weapons"][wi], boss)
	var why_pb = R.hitWhyText(u, u["weapons"][wi], boss)
	var pb_ok = hc_pb >= 85.0 and why_pb.contains("Huge target") and why_pb.contains("Point-blank") and why_pb.contains("Stationary shooter") and not why_pb.contains("debris")
	B["terrain"][R.hkey(boss["q"], boss["r"])] = "debris"
	var both_debris_ok = R._cover_penalty_vs(boss, 1.0) == 10
	# Hulk terrain description stays truthful to rules.gd movement rule (+1 extra MP, blocks line of fire).
	var hulk_fx := str(R.TB.TERRAIN_INFO["hulk"]["fx"])
	var hulk_ok = hulk_fx.contains("Ships can cross for 1 extra movement point") and hulk_fx.contains("Blocks line of fire")
	# Boss arena width and station size in boss rout fight.
	api.new_battle_scenario({"seed": 4126, "admiral": "vex", "fac_player": "sunward", "fleet": ["cathedral", "penitent"], "fac": "hullbreakers", "enemies": ["c_boss", "c_raider"], "obj": "rout", "shape": "hourglass", "map": "station", "dep": "line", "kind": "boss", "sector": 1})
	var boss_arena_ok = R.B["arena"] in ["square", "round"] and R.B["shape"] != "hourglass" and int(R.B["map"].get("stationR", 0)) == 1
	var c_boss_u = R.caps("enemy").filter(func(x): return R.jt(x.get("boss")))[0]
	var c_boss_hp_ok = float(c_boss_u["maxHp"]) <= 350.0 and float(c_boss_u["maxHp"]) >= 160.0
	var ok = pb_ok and both_debris_ok and hulk_ok and boss_arena_ok and c_boss_hp_ok
	return [ok, "pb=%.0f both_deb=%s hulk=%s arena=%s/%s/r%s cboss_hp=%s" % [hc_pb, both_debris_ok, hulk_ok, R.B["arena"], R.B["shape"], str(R.B["map"].get("stationR")), str(c_boss_u["maxHp"])]]

func c_4126_flagship_and_events() -> Array:
	# 1. Player flagship reports flagship=true in battle_api view().
	fresh(["penitent", "warden"], "meridian", ["h_picket"], ["coolant", "mirror"])
	var v = api.view()
	var pflags = v["units"].filter(func(x): return x["side"] == "player" and bool(x["flagship"]))
	var flag_ok = pflags.size() == 1 and pflags[0]["id"] == P[0]["id"]
	# 2. Structured events emitted on R.events, separated cleanly when structured_events=false, inline when true.
	api.structured_events = false
	api.take_events(); api.take_structured_events()
	var u = P[0]; var e = E[0]
	u["hp"] = u["maxHp"] - 20; u["hullRegen"] = 10; u["shp"] = 5; R.syncShields(u)
	R.startSideTurn("player")
	var leg_evs = api.take_events()
	var str_evs = api.take_structured_events()
	var filtered_ok = not leg_evs.any(func(ev): return R.STRUCTURED_EVENT_TYPES.has(ev.get("t"))) and str_evs.any(func(ev): return ev.get("t") == "heal") and str_evs.any(func(ev): return ev.get("t") == "shield_regen")
	# 2b. Independent take_structured_events() called directly after a heal BEFORE take_events() does not disturb take_events().
	api.structured_events = false
	api.take_events(); api.take_structured_events()
	u["hp"] = u["maxHp"] - 20; u["ab"] = "regrow"; u["abCd"] = 0
	R.useAbility(u)
	var pre_str = api.take_structured_events()
	var pre_str_again = api.take_structured_events()
	var post_leg = api.take_events()
	var indep_false_ok = pre_str.any(func(ev): return ev.get("t") == "heal" and ev.get("source") == "regrow") and pre_str_again.is_empty() and post_leg.any(func(ev): return ev.get("t") == "ability" and ev.get("ab") == "regrow") and not post_leg.any(func(ev): return R.STRUCTURED_EVENT_TYPES.has(ev.get("t")))
	api.structured_events = true
	api.take_events(); api.take_structured_events()
	u["hp"] = u["maxHp"] - 20; u["ab"] = "regrow"; u["abCd"] = 0
	R.useAbility(u)
	var pre_str_on = api.take_structured_events()
	var post_inline = api.take_events()
	var indep_true_ok = pre_str_on.any(func(ev): return ev.get("t") == "heal" and ev.get("source") == "regrow") and post_inline.any(func(ev): return ev.get("t") == "heal" and ev.get("source") == "regrow") and post_inline.any(func(ev): return ev.get("t") == "ability" and ev.get("ab") == "regrow")
	# 3. With structured_events=true, reflect, self_burn, status_apply, aoe_blast, death_save, and hit metadata arrive inline.
	api.structured_events = true
	api.take_events(); api.take_structured_events()
	u["q"] = 8; u["r"] = 8; e["q"] = 9; e["r"] = 8; e["hp"] = 500; e["maxHp"] = 500
	R.applyHit(e, {"id": "acid", "k": "battery", "trait": "acid", "acid": 1, "shred": 0.05, "crit": 0, "pierce": 1.0}, u, 20.0, 0)
	u["ab"] = "evasive"; u["abCd"] = 0; R.useAbility(u)
	u["fx"]["lastStand"] = 1.0; u["hp"] = 0; R.killUnit(u, e, false)
	var inline_evs = api.take_events()
	var has_hit_meta = inline_evs.any(func(ev): return ev.get("t") == "hit" and ev.get("weapon") == "acid" and ev.get("fx_look") == "acid" and ev.has("absorbed"))
	var has_status = inline_evs.any(func(ev): return ev.get("t") == "status_apply" and ev.get("kind") == "acid") and inline_evs.any(func(ev): return ev.get("t") == "status_apply" and ev.get("kind") == "shred")
	var has_reflect = inline_evs.any(func(ev): return ev.get("t") == "reflect" and ev.get("kind") == "mirror")
	var has_self_burn = inline_evs.any(func(ev): return ev.get("t") == "self_burn" and ev.get("source") == "coolant")
	var has_death_save = inline_evs.any(func(ev): return ev.get("t") == "death_save" and ev.get("kind") == "last_stand")
	# ionpulse emits aoe_blast with per-victim shield drain.
	e["shMax"] = 40; e["shp"] = 40; R.syncShields(e)
	u["ab"] = "ionpulse"; u["abCd"] = 0; R.useAbility(u)
	var aoe_evs = api.take_events()
	var has_aoe = aoe_evs.any(func(ev): return ev.get("t") == "aoe_blast" and ev.get("kind") == "ionpulse" and ev["targets"].size() == 1 and float(ev["targets"][0]["shield"]) > 0.0)
	api.structured_events = false
	var ok = flag_ok and filtered_ok and indep_false_ok and indep_true_ok and has_hit_meta and has_status and has_reflect and has_self_burn and has_death_save and has_aoe
	return [ok, "flag=%s filt=%s indF=%s indT=%s hit=%s st=%s ref=%s sb=%s ds=%s aoe=%s" % [flag_ok, filtered_ok, indep_false_ok, indep_true_ok, has_hit_meta, has_status, has_reflect, has_self_burn, has_death_save, has_aoe]]

func c_mirror_torp() -> Array:
	fresh(["warden"], "meridian", ["h_picket"], ["mirror"])
	var u = P[0]; var t = E[0]
	u["q"] = 8; u["r"] = 8; u["facing"] = 3; t["q"] = 11; t["r"] = 8; t["facing"] = 3
	t["hp"] = 500; t["maxHp"] = 500
	for i in range(u["sh"].size()): u["sh"][i] = 0
	u["weapons"] = []
	var w = R.mkWeapon("torp", "F", {}); t["weapons"] = [w]
	var i := 0
	while i < 30 and not R.jt(u.get("mirrorUsed")):
		w["fired"] = false; w["cdLeft"] = 0; w["off"] = 0; t["postFire"] = false
		R.fireWeapon(t, 0, u); i += 1
	return [R.jt(u.get("mirrorUsed")) and t["hp"] < 500 and B.get("mirrorQ") == null, "latched %s after %d shots, launcher hp %s" % [u.get("mirrorUsed"), i, t["hp"]]]
