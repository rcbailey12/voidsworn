extends SceneTree
## Issue 4939 (PT10 P3.1): verify all 15/15 Core-pair Linked Duos.
##   1. Combinatorial completeness across C(6, 2) Core pairs, table parity, and Derive.boon_fx == BOON_FX.
##   2. Offer reachability in both Core directions, BOON_NEED gating, and eatenCore exclusion.
##   3. Live headless BattleAPI combat hooks for all 9 new Linked Duos.
## Run: godot --headless --path godot --script res://rules/test/pt10_p31_linked_duos_test.gd
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Campaign := preload("res://campaign/campaign.gd")
const Derive := preload("res://rules/derive.gd")
const JSM := preload("res://rules/jsm.gd")

const NEW_DUOS := ["d_ironbrood", "d_deadlock", "d_arcswarm", "d_arcram", "d_arcflash", "d_predator", "d_apexrush", "d_solarlance", "d_burnrun"]

var fails := 0
var passed := 0
var api: API
var R
var C: Campaign


func _initialize() -> void:
	GUARD.arm(self, "pt10_p31_linked_duos_test", 120.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if ok: passed += 1
	else: fails += 1


func _run() -> void:
	api = API.new()
	C = Campaign.new()
	var err: String = api.load_rules() + C.load_tables()
	check(err == "", "sealed rules and campaign tables load (%s)" % err)
	if err == "":
		C.persist_on = false
		C.fixed_clock = true
		R = api.R
		var by_pair := _check_completeness()
		_check_offers(by_pair)
		_test_d_ironbrood()
		_test_d_deadlock()
		_test_d_arcswarm()
		_test_d_arcram()
		_test_d_arcflash()
		_test_d_predator()
		_test_d_apexrush()
		_test_d_solarlance()
		_test_d_burnrun()
		_test_kill_order_fuzz()
	print("%s: pt10_p31_linked_duos_test (%d passed, %d failed)" % ["PASS" if fails == 0 else "FAIL", passed, fails])
	quit(0 if fails == 0 else 1)


func _pair_key(a: String, b: String) -> String:
	return a + "+" + b if a < b else b + "+" + a


func _check_completeness() -> Dictionary:
	var cores: Array = C.PATRONS.keys()
	cores.sort()
	check(cores.size() == 6, "6 Cores present (%s)" % [cores])
	var want := {}
	for i in cores.size():
		for j in range(i + 1, cores.size()):
			want[_pair_key(str(cores[i]), str(cores[j]))] = [str(cores[i]), str(cores[j])]
	var by_pair := {}
	var dupes: Array[String] = []
	var bad_rows: Array[String] = []
	for id: String in C.BOONS:
		var b: Dictionary = C.BOONS[id]
		if not C.jt(b.get("duo")): continue
		var d: Array = b["duo"]
		if d.size() != 2 or str(d[0]) == str(d[1]) or not C.PATRONS.has(d[0]) or not C.PATRONS.has(d[1]):
			bad_rows.append("invalid pair " + id); continue
		var pk := _pair_key(str(d[0]), str(d[1]))
		if by_pair.has(pk): dupes.append(pk + " (" + id + ")")
		by_pair[pk] = id
		if not R.TB.BOONS.has(id) or R.TB.BOONS[id] != b: bad_rows.append("BOONS mismatch " + id)
		if not C.BOON_FX.has(id) or C.BOON_FX[id].size() != 4: bad_rows.append("BOON_FX " + id)
		if not C.BOON_D.has(id) or C.BOON_D[id].size() != 4: bad_rows.append("BOON_D " + id)
		if not C.REWARD_FACE.has("boon:" + id): bad_rows.append("REWARD_FACE " + id)
		if not R.KEYSTONE_II.has(id): bad_rows.append("KEYSTONE_II " + id)
		for r in 4:
			var live := Derive.boon_fx(id, float(C.RARITY[r]["m"]))
			if JSM.canon(live, "", {}, true) != JSM.canon(C.BOON_FX[id][r], "", {}, true):
				bad_rows.append("fx drift %s[%d]" % [id, r])
	var missing: Array = want.keys().filter(func(k): return not by_pair.has(k))
	check(by_pair.size() == 15 and dupes.is_empty() and missing.is_empty() and bad_rows.is_empty(),
		"all 15/15 unique Core pairs complete and synced (have %d, dupes %s, missing %s, bad %s)" % [by_pair.size(), dupes, missing, bad_rows])
	check(NEW_DUOS.all(func(id): return C.BOONS.has(id) and C.jt(C.BOONS[id].get("duo"))), "all 9 new Linked Duo ids registered")
	return by_pair


func _check_offers(by_pair: Dictionary) -> void:
	C.META = C.defaultMeta()
	C.META["admirals"]["vex"] = true
	C.seed_rng(4939)
	C.newRun("vex", "sunward")
	C.RUN["fleet"] = ["penitent", "reliquary", "c_reaver"].map(func(tpl): return C.newShip(tpl))
	C.ensureFlagship()
	var cores: Array = C.PATRONS.keys()
	C.RUN["patrons"] = cores.duplicate()
	var kit: Dictionary = C.fleetKit()
	var ord := {}
	for p: String in cores:
		for id: String in C.BOONS:
			var b: Dictionary = C.BOONS[id]
			if b.get("p") == p and not C.jt(b.get("leg")) and C.boonUseful(id, kit, 0):
				ord[p] = id; break
	check(ord.size() == 6, "every Core has a usable ordinary protocol (%s)" % [ord])
	var reach_bad: Array[String] = []
	for pk: String in by_pair:
		var duo_id: String = by_pair[pk]
		var pair: Array = C.BOONS[duo_id]["duo"]
		var a := str(pair[0]); var b := str(pair[1])
		C.RUN["eatenCore"] = null
		C.RUN["boons"] = [{"id": ord[a], "r": 0}]
		if not C.boonOfferDuos(b, kit).has(duo_id): reach_bad.append("%s via %s->%s" % [duo_id, a, b])
		C.RUN["boons"] = [{"id": ord[b], "r": 0}]
		if not C.boonOfferDuos(a, kit).has(duo_id): reach_bad.append("%s via %s->%s" % [duo_id, b, a])
	check(reach_bad.is_empty(), "all 15 Duos are offer-reachable from both partner Cores (%s)" % [reach_bad])
	var eat_bad: Array[String] = []
	for eaten: String in cores:
		C.RUN["eatenCore"] = eaten
		C.RUN["boons"] = cores.filter(func(q): return q != eaten).map(func(q): return {"id": ord[q], "r": 0})
		if not C.boonOfferDuos(eaten, kit).is_empty(): eat_bad.append("eaten %s offered" % eaten)
		for p: String in cores:
			if p == eaten: continue
			var offered: Array = C.boonOfferDuos(p, kit)
			if offered.size() != 4 or offered.any(func(id): return C.BOONS[id]["duo"].has(eaten)):
				eat_bad.append("%s with eaten=%s got %s" % [p, eaten, offered])
	check(eat_bad.is_empty(), "eatenCore excludes all 5 pairs touching that Core and keeps the other 10 (%s)" % [eat_bad])
	C.RUN["eatenCore"] = null; C.RUN["boons"] = []
	C.RUN["fleet"] = [C.newShip("warden")]; C.ensureFlagship()
	var small_kit: Dictionary = C.fleetKit()
	var gated := ["d_arcswarm", "d_predator", "d_arcram", "d_apexrush", "d_solarlance"]
	var fleet_wide := ["d_ironbrood", "d_deadlock", "d_arcflash", "d_burnrun"]
	check(gated.all(func(id): return not C.boonUseful(id, small_kit, 0)) and fleet_wide.all(func(id): return C.boonUseful(id, small_kit, 0)),
		"BOON_NEED gates sq/ram/lance Duos on bare frigate and leaves fleet-wide Duos open")


# ---------------------------------------------------------------- live BattleAPI combat verification
func _battle(fleet: Array, boons: Array, enemies := ["h_picket"], seed_val := 7, keep_wings := false) -> Array:
	api.new_battle_scenario({"seed": seed_val, "admiral": "vex", "fac_player": "sunward", "fleet": fleet,
		"fac": "meridian", "enemies": enemies, "obj": "rout", "shape": "open", "map": "open", "dep": "line",
		"kind": "battle", "sector": 1, "boons": boons, "relics": []})
	R.B["terrain"] = {}
	var sides := [[], []]
	for u in R.B["units"]:
		if R.jt(u.get("isSq")):
			if not keep_wings: u["dead"] = true
		else:
			sides[0 if u["side"] == "player" else 1].append(u)
	return sides


func _put(u: Dictionary, q: int, r: int, facing: int) -> void:
	u.merge({"q": q, "r": r, "facing": facing}, true)


func _test_d_ironbrood() -> void:
	var s := _battle(["penitent", "warden"], [{"id": "d_ironbrood", "r": 0}])
	var a: Dictionary = s[0][0]; var b: Dictionary = s[0][1]
	_put(a, 6, 8, 0); _put(b, 7, 8, 0)
	var adj_mul: float = R.guardMul(a)
	_put(b, 9, 8, 0)
	var far_mul: float = R.guardMul(a)
	a["hp"] = float(a["maxHp"]) - 20.0; a["pyre"] = false
	var want_heal: float = JSM.jsround(float(a["maxHp"]) * 0.05)
	var hp0: float = float(a["hp"])
	R.startSideTurn("player")
	var healed: float = float(a["hp"]) - hp0
	a["pyre"] = true; var hp_pyre: float = float(a["hp"])
	R.startSideTurn("player")
	check(is_equal_approx(adj_mul, 0.85) and is_equal_approx(far_mul, 1.0) and is_equal_approx(healed, want_heal) and is_equal_approx(float(a["hp"]), hp_pyre),
		"d_ironbrood: lineGuard 0.85 adjacent (1.0 apart), startSideTurn heals %.0f hull, blocked by pyre" % want_heal)
	var mk2_ship: Dictionary = R.newShip("h_picket", false); mk2_ship["mk"] = 2
	R.RUN["keystone"] = "d_ironbrood"; R.RUN.erase("keystoneII")
	var u_mk1: Dictionary = R.makeUnit("player", "h_picket", {"ship": mk2_ship, "preview": true})
	R.RUN["keystoneII"] = true
	var u_mk2: Dictionary = R.makeUnit("player", "h_picket", {"ship": mk2_ship})
	R.B["units"].append(u_mk2)
	u_mk2["hp"] = 20.0; u_mk2["pyre"] = false
	R.startSideTurn("player")
	var mk2_healed: float = float(u_mk2["hp"]) - 20.0
	mk2_ship["mods"] = ["damcon", "damcon", "damcon", "damcon", "damcon"]
	var u_cap: Dictionary = R.makeUnit("player", "h_picket", {"ship": mk2_ship, "preview": true})
	check(is_equal_approx(float(u_mk1["maxHp"]), 48.0) and is_equal_approx(float(u_mk1["hullRegen"]), 2.0)
		and is_equal_approx(float(u_mk2["hullRegen"]), 4.0) and is_equal_approx(mk2_healed, 4.0)
		and is_equal_approx(float(u_cap["hullRegen"]), 12.0),
		"d_ironbrood Mk II: 48-hull picket hullRegen %.0f->%.0f, turn heal %.0f, capped at %.0f" % [float(u_mk1["hullRegen"]), float(u_mk2["hullRegen"]), mk2_healed, float(u_cap["hullRegen"])])


func _test_d_deadlock() -> void:
	var sb := _battle(["penitent"], [], ["h_picket"])
	var ub: Dictionary = sb[0][0]; var eb: Dictionary = sb[1][0]
	_put(ub, 4, 8, 0); _put(eb, 11, 8, 3)
	var lb: Dictionary = ub["weapons"].filter(func(w): return w["k"] == "lance")[0]
	var nrc_base: float = R.nearRangeCost(ub, lb, 8)
	var hc_base: float = R._hitChance_raw(ub, lb, eb)
	var sw := _battle(["penitent"], [{"id": "d_deadlock", "r": 0}], ["h_picket"])
	var uw: Dictionary = sw[0][0]; var ew: Dictionary = sw[1][0]
	_put(uw, 4, 8, 0); _put(ew, 11, 8, 3)
	var lw: Dictionary = uw["weapons"].filter(func(w): return w["k"] == "lance")[0]
	var nrc_with: float = R.nearRangeCost(uw, lw, 8)
	var hc_with: float = R._hitChance_raw(uw, lw, ew)
	ew["shp"] = 0.0; R.syncShields(ew); ew["maxHp"] = 50000.0; ew["hp"] = 50000.0
	uw["crit"] = 0.0; uw["hexMoved"] = 0
	var gun := {"id": "test_gun", "n": "Test gun", "k": "battery", "arc": "F", "dmg": 10.0, "crit": 0.0}
	var crits_still := 0
	for _i in 200:
		if R.jt(R.applyHit(uw, gun, ew, 10.0, 0).get("crit")): crits_still += 1
	var stat_still: int = int(R.z0(R.B.get("boonStats", {}).get("d_deadlock")))
	uw["hexMoved"] = 1
	var crits_moved := 0
	for _i in 200:
		if R.jt(R.applyHit(uw, gun, ew, 10.0, 0).get("crit")): crits_moved += 1
	check(is_equal_approx(nrc_with - nrc_base, 2.0 * float(R.TB.RANGE_STEP)) and hc_with > hc_base
		and crits_still >= 20 and stat_still == crits_still and crits_moved == 0,
		"d_deadlock: longAim +2 hexes (hc %.1f->%.1f), stillCrit=%d/200 (boonStats %d), movedCrit=%d/200" % [hc_base, hc_with, crits_still, stat_still, crits_moved])


func _test_d_arcswarm() -> void:
	var s := _battle(["reliquary"], [{"id": "d_arcswarm", "r": 0}], ["h_picket"], 7, true)
	var carrier: Dictionary = s[0][0]
	var wings: Array = R.B["units"].filter(func(u): return R.jt(u.get("isSq")) and u["side"] == "player" and not R.jt(u.get("dead")))
	var sq_ion: float = R.ionOf(wings[0], wings[0]["weapons"][0]) if not wings.is_empty() else 0.0
	var ship_ion: float = R.ionOf(carrier, carrier["weapons"][0])
	var broke := false; var short_ev := false; var stat := 0; var sarc_stat := -1; var both_stat := 0; var both_sarc := -1
	for seed_val in range(1, 20):
		var s2 := _battle(["warden"], [{"id": "d_arcswarm", "r": 0}], ["h_picket"], seed_val)
		var u: Dictionary = s2[0][0]; var foe: Dictionary = s2[1][0]
		_put(u, 6, 8, 0); _put(foe, 8, 8, 3)
		u["aim"] = 100.0; foe["ev"] = 0.0; foe["shp"] = 2.0; R.syncShields(foe); foe["maxHp"] = 500.0; foe["hp"] = 500.0
		R.fireWeapon(u, 0, foe)
		if float(foe["shp"]) <= 0.5:
			broke = true
			short_ev = R.events.any(func(ev): return ev.get("t") == "hit" and str(ev.get("weapon", "")) == "arc_short" and is_equal_approx(float(ev.get("hull", 0.0)), 12.0))
			stat = int(R.z0(R.B.get("boonStats", {}).get("d_arcswarm")))
			sarc_stat = int(R.z0(R.B.get("boonStats", {}).get("s_arc")))
			break
	for seed_val in range(1, 20):
		var s3 := _battle(["warden"], [{"id": "s_arc", "r": 0}, {"id": "d_arcswarm", "r": 0}], ["h_picket"], seed_val)
		var u3: Dictionary = s3[0][0]; var foe3: Dictionary = s3[1][0]
		_put(u3, 6, 8, 0); _put(foe3, 8, 8, 3)
		u3["aim"] = 100.0; foe3["ev"] = 0.0; foe3["shp"] = 2.0; R.syncShields(foe3); foe3["maxHp"] = 500.0; foe3["hp"] = 500.0
		R.fireWeapon(u3, 0, foe3)
		if float(foe3["shp"]) <= 0.5:
			both_stat = int(R.z0(R.B.get("boonStats", {}).get("d_arcswarm")))
			both_sarc = int(R.z0(R.B.get("boonStats", {}).get("s_arc")))
			break
	check(is_equal_approx(sq_ion, 1.75) and is_equal_approx(ship_ion, 1.0) and broke and short_ev and stat >= 1 and sarc_stat == 0 and both_stat >= 1 and both_sarc == 0,
		"d_arcswarm: wing ionOf=%.2f (ship %.2f), shield break 12 arcShort (stat=%d, s_arc=%d, both=%d/%d)" % [sq_ion, ship_ion, stat, sarc_stat, both_stat, both_sarc])


func _test_d_arcram() -> void:
	var s := _battle(["penitent"], [{"id": "d_arcram", "r": 0}], ["h_picket"])
	var u: Dictionary = s[0][0]; var foe: Dictionary = s[1][0]
	_put(u, 6, 8, 0); _put(foe, 8, 8, 3)
	foe["shMax"] = 200.0; foe["shp"] = 200.0; R.syncShields(foe); foe["maxHp"] = 500.0; foe["hp"] = 500.0
	var info = R.ramInfo(u)
	var est: Dictionary = R.ramRunEstimate(u, info)
	var ui_ram: Dictionary = api.ui_info(u["id"])["ram"]
	var ok: bool = R.ramUnit(u)
	var dmg_taken: float = 500.0 - float(foe["hp"])
	var sh_down: bool = R.events.any(func(ev): return ev.get("t") == "shield_down" and ev.get("unit") == foe["id"])
	var stat: int = int(R.z0(R.B.get("boonStats", {}).get("d_arcram")))
	var sb := _battle(["penitent"], [], ["h_picket"])
	_put(sb[0][0], 6, 8, 0); _put(sb[1][0], 9, 8, 3); sb[0][0]["hexMoved"] = 3
	var hc_base: float = R._hitChance_raw(sb[1][0], sb[1][0]["weapons"][0], sb[0][0])
	var sw := _battle(["penitent"], [{"id": "d_arcram", "r": 0}], ["h_picket"])
	_put(sw[0][0], 6, 8, 0); _put(sw[1][0], 9, 8, 3); sw[0][0]["hexMoved"] = 3
	var hc_with: float = R._hitChance_raw(sw[1][0], sw[1][0]["weapons"][0], sw[0][0])
	check(ok and float(foe["shp"]) == 0.0 and sh_down and is_equal_approx(dmg_taken, float(ui_ram["dmg"]))
		and is_equal_approx(float(est["dmg"]), float(est["baseDmg"]) + 20.0) and is_equal_approx(float(est["arcDmg"]), 20.0)
		and is_equal_approx(float(est["soak"]) + float(est["shStrip"]), 200.0)
		and stat >= 1 and is_equal_approx(hc_base - hc_with, 15.0),
		"d_arcram: strips 200 shields (soak %.0f+strip %.0f), dmg %.1f == ui_info %.1f (base %.1f+20), burnEv %.1f->%.1f" % [float(est["soak"]), float(est["shStrip"]), dmg_taken, float(ui_ram["dmg"]), float(est["baseDmg"]), hc_base, hc_with])


func _test_d_arcflash() -> void:
	var broke := false; var fire_t := 0; var fire_d := 0.0; var adj_dmg := 0.0; var far_dmg := -1.0; var aoe := false; var stat := 0
	for seed_val in range(1, 20):
		var s := _battle(["warden"], [{"id": "d_arcflash", "r": 0}], ["h_picket", "h_picket", "h_picket"], seed_val)
		var u: Dictionary = s[0][0]; var t0: Dictionary = s[1][0]; var t1: Dictionary = s[1][1]; var t2: Dictionary = s[1][2]
		_put(u, 6, 8, 0); _put(t0, 8, 8, 3); _put(t1, 9, 8, 3); _put(t2, 10, 8, 3)
		u["aim"] = 100.0; t0["ev"] = 0.0; t0["shp"] = 2.0; R.syncShields(t0)
		for e: Dictionary in [t0, t1, t2]: e["maxHp"] = 500.0; e["hp"] = 500.0
		R.fireWeapon(u, 0, t0)
		if float(t0["shp"]) <= 0.5:
			broke = true
			fire_t = int(R.z0(t0["st"].get("fire"))); fire_d = float(R.z0(t0["st"].get("fireDmg")))
			adj_dmg = 500.0 - float(t1["hp"]); far_dmg = 500.0 - float(t2["hp"])
			aoe = R.events.any(func(ev): return ev.get("t") == "aoe_blast" and ev.get("kind") == "arc_flash" and (ev.get("targets", []) as Array).size() == 2)
			stat = int(R.z0(R.B.get("boonStats", {}).get("d_arcflash")))
			break
	check(broke and fire_t >= 2 and fire_d >= 12.0 and is_equal_approx(adj_dmg, 15.0) and is_equal_approx(far_dmg, 0.0) and aoe and stat >= 1,
		"d_arcflash: ignites (%d turns, %.0f dmg), blasts 1-hex adj for %.0f (2-hex %.0f), aoe_blast=%s, stat=%d" % [fire_t, fire_d, adj_dmg, far_dmg, aoe, stat])
	var chain_ok := false
	for seed_val in range(1, 20):
		var sc := _battle(["warden"], [{"id": "d_arcflash", "r": 0}, {"id": "e_chain", "r": 0}], ["h_picket", "h_picket"], seed_val)
		var uc: Dictionary = sc[0][0]; var c0: Dictionary = sc[1][0]; var c1: Dictionary = sc[1][1]
		_put(uc, 6, 8, 0); _put(c0, 8, 8, 3); _put(c1, 9, 8, 3)
		uc["aim"] = 100.0; uc["weapons"][0]["shots"] = 1; uc["weapons"][0]["dmg"] = 3.0; uc["weapons"][0]["pierce"] = 0.0
		c0["ev"] = 0.0; c0["shp"] = 2.0; R.syncShields(c0); c0["maxHp"] = 500.0; c0["hp"] = 10.0
		c1["maxHp"] = 500.0; c1["hp"] = 10.0
		R.fireWeapon(uc, 0, c0)
		if float(c0["shp"]) <= 0.5:
			var kb0: Array = R.B.get("combat_events", []).filter(func(ev): return ev.get("target_ship_id") == c0["id"] and R.jt(ev.get("is_killing_blow")))
			var kb1: Array = R.B.get("combat_events", []).filter(func(ev): return ev.get("target_ship_id") == c1["id"] and R.jt(ev.get("is_killing_blow")))
			var bad_chain: bool = R.B.get("combat_events", []).any(func(ev): return str(ev.get("weapon_id", "")) == "chain_boom" and (ev.get("target_ship_id") == c0["id"] or ev.get("target_ship_id") == c1["id"]))
			chain_ok = R.jt(c0.get("dead")) and R.jt(c1.get("dead")) and kb0.size() == 1 and kb1.size() == 1 \
				and str(kb0[0].get("weapon_id", "")) == "arc_flash" and float(kb0[0].get("hull_applied", 0.0)) > 0.0 \
				and str(kb1[0].get("weapon_id", "")) == "arc_flash" and float(kb1[0].get("hull_applied", 0.0)) > 0.0 and not bad_chain
			break
	check(chain_ok, "d_arcflash + e_chain: both 10-hull ships credited to arc_flash (>0 hull), no zero-damage chain_boom credit")
	var rf_ok := false
	for seed_val in range(1, 20):
		api.new_battle_scenario({"seed": seed_val, "admiral": "kassar", "fac_player": "meridian", "fleet": ["h_picket", "h_picket"],
			"lineage": {"id": "kassar", "picks": ["A:2:0"], "capstone": null, "mastery": 1},
			"fac": "sunward", "enemies": ["warden", "warden"], "obj": "rout", "shape": "open", "map": "open", "dep": "line",
			"kind": "battle", "sector": 1, "boons": [{"id": "d_arcflash", "r": 0}], "relics": []})
		R.B["terrain"] = {}
		var ps: Array = R.B["units"].filter(func(x): return not R.jt(x.get("isSq")) and x["side"] == "player")
		var es: Array = R.B["units"].filter(func(x): return not R.jt(x.get("isSq")) and x["side"] == "enemy")
		var shooter: Dictionary = ps[0]; var picket: Dictionary = ps[1]; var r0: Dictionary = es[0]; var r1: Dictionary = es[1]
		_put(picket, 4, 8, 0); _put(shooter, 7, 8, 0); _put(r1, 8, 8, 3); _put(r0, 9, 8, 3)
		shooter["aim"] = 100.0; shooter["weapons"][0]["shots"] = 1; shooter["weapons"][0]["dmg"] = 3.0; shooter["weapons"][0]["pierce"] = 0.0
		r0["ev"] = 0.0; r0["shp"] = 2.0; R.syncShields(r0); r0["maxHp"] = 500.0; r0["hp"] = 10.0
		r1["ev"] = 0.0; r1["shp"] = 0.0; R.syncShields(r1); r1["maxHp"] = 500.0; r1["hp"] = 10.0
		var pre_ok: bool = R.treeSkill("rollingFire") != null and R.inSync(shooter) and R.inSync(picket) \
			and R.canFire(picket, picket["weapons"][0], r1) and not R.canFire(picket, picket["weapons"][0], r0)
		R.fireWeapon(shooter, 0, r0)
		if float(r0["shp"]) <= 0.5:
			var rkb0: Array = R.B.get("combat_events", []).filter(func(ev): return ev.get("target_ship_id") == r0["id"] and R.jt(ev.get("is_killing_blow")))
			var rkb1: Array = R.B.get("combat_events", []).filter(func(ev): return ev.get("target_ship_id") == r1["id"] and R.jt(ev.get("is_killing_blow")))
			var picket_fired: bool = R.events.any(func(ev): return ev.get("t") == "fire" and ev.get("unit") == picket["id"]) \
				or R.B.get("combat_events", []).any(func(ev): return ev.get("attacker_ship_id") == picket["id"])
			rf_ok = pre_ok and R.jt(r0.get("dead")) and R.jt(r1.get("dead")) and not picket_fired \
				and rkb0.size() == 1 and rkb1.size() == 1 \
				and str(rkb0[0].get("weapon_id", "")) == "arc_flash" and float(rkb0[0].get("hull_applied", 0.0)) > 0.0 \
				and str(rkb1[0].get("weapon_id", "")) == "arc_flash" and float(rkb1[0].get("hull_applied", 0.0)) > 0.0
			break
	check(rf_ok, "d_arcflash + Kassar rollingFire: synced picket skips 0-HP neighbor, both kills stay arc_flash")
	var rf_chain_ok := false
	for seed_val in range(1, 20):
		api.new_battle_scenario({"seed": seed_val, "admiral": "kassar", "fac_player": "meridian", "fleet": ["h_picket", "h_picket"],
			"lineage": {"id": "kassar", "picks": ["A:2:0"], "capstone": null, "mastery": 1},
			"fac": "sunward", "enemies": ["warden", "warden", "warden"], "obj": "rout", "shape": "open", "map": "open", "dep": "line",
			"kind": "battle", "sector": 1, "boons": [{"id": "d_arcflash", "r": 0}, {"id": "e_chain", "r": 0}], "relics": []})
		R.B["terrain"] = {}
		var ps3: Array = R.B["units"].filter(func(x): return not R.jt(x.get("isSq")) and x["side"] == "player")
		var es3: Array = R.B["units"].filter(func(x): return not R.jt(x.get("isSq")) and x["side"] == "enemy")
		var sh3: Dictionary = ps3[0]; var pk3: Dictionary = ps3[1]
		var e3_0: Dictionary = es3[0]; var e3_1: Dictionary = es3[1]; var e3_2: Dictionary = es3[2]
		_put(pk3, 4, 8, 0); _put(sh3, 7, 8, 0); _put(e3_1, 8, 8, 3); _put(e3_0, 9, 8, 3); _put(e3_2, 6, 9, 3)
		sh3["aim"] = 100.0; pk3["aim"] = 100.0
		sh3["weapons"][0]["shots"] = 1; sh3["weapons"][0]["dmg"] = 3.0; sh3["weapons"][0]["pierce"] = 0.0
		e3_0["ev"] = 0.0; e3_0["shp"] = 2.0; R.syncShields(e3_0); e3_0["maxHp"] = 500.0; e3_0["hp"] = 10.0
		e3_1["ev"] = 0.0; e3_1["shp"] = 0.0; R.syncShields(e3_1); e3_1["maxHp"] = 500.0; e3_1["hp"] = 10.0
		e3_2["ev"] = 0.0; e3_2["shp"] = 0.0; R.syncShields(e3_2); e3_2["maxHp"] = 500.0; e3_2["hp"] = 1.0
		var pre3: bool = R.treeSkill("rollingFire") != null and R.inSync(sh3) and R.inSync(pk3) \
			and R.canFire(pk3, pk3["weapons"][0], e3_1) and R.canFire(pk3, pk3["weapons"][0], e3_2) \
			and not R.canFire(pk3, pk3["weapons"][0], e3_0) and R.hdist(e3_1, e3_2) == 2 and R.hdist(e3_0, e3_2) == 3
		R.fireWeapon(sh3, 0, e3_0)
		if float(e3_0["shp"]) <= 0.5 and R.jt(e3_2.get("dead")):
			var evs3: Array = R.B.get("combat_events", [])
			var k3_0: Array = evs3.filter(func(ev): return ev.get("target_ship_id") == e3_0["id"] and R.jt(ev.get("is_killing_blow")))
			var k3_1: Array = evs3.filter(func(ev): return ev.get("target_ship_id") == e3_1["id"] and R.jt(ev.get("is_killing_blow")))
			var k3_2: Array = evs3.filter(func(ev): return ev.get("target_ship_id") == e3_2["id"] and R.jt(ev.get("is_killing_blow")))
			var bad_c3: bool = evs3.any(func(ev): return str(ev.get("weapon_id", "")) == "chain_boom" and (ev.get("target_ship_id") == e3_0["id"] or ev.get("target_ship_id") == e3_1["id"]))
			rf_chain_ok = pre3 and R.jt(e3_0.get("dead")) and R.jt(e3_1.get("dead")) and R.jt(e3_2.get("dead")) \
				and k3_0.size() == 1 and k3_1.size() == 1 and k3_2.size() == 1 \
				and str(k3_0[0].get("weapon_id", "")) == "arc_flash" and str(k3_0[0].get("attacker_ship_id", "")) == sh3["id"] and float(k3_0[0].get("hull_applied", 0.0)) > 0.0 \
				and str(k3_1[0].get("weapon_id", "")) == "arc_flash" and str(k3_1[0].get("attacker_ship_id", "")) == sh3["id"] and float(k3_1[0].get("hull_applied", 0.0)) > 0.0 \
				and str(k3_2[0].get("attacker_ship_id", "")) == pk3["id"] and float(k3_2[0].get("hull_applied", 0.0)) > 0.0 and not bad_c3
			break
	check(rf_chain_ok, "d_arcflash + Kassar rollingFire + e_chain (3-ship): bonus shot kills only 1-HP Warden, original two stay arc_flash")


func _test_d_predator() -> void:
	var gun := {"id": "sq_gun", "n": "Wing gun", "k": "sq", "arc": "T", "dmg": 10.0, "crit": 0.0}
	var sb := _battle(["reliquary"], [], ["h_picket"], 7, true)
	var sq_b: Dictionary = R.B["units"].filter(func(u): return R.jt(u.get("isSq")) and u["side"] == "player" and not R.jt(u.get("dead")))[0]
	var eb: Dictionary = sb[1][0]; eb["shp"] = 0.0; R.syncShields(eb); eb["maxHp"] = 50000.0; eb["hp"] = 50000.0; sq_b["crit"] = 0.0
	var crits_base := 0
	for _i in 200:
		if R.jt(R.applyHit(sq_b, gun, eb, 10.0, 0).get("crit")): crits_base += 1
	var sw := _battle(["reliquary"], [{"id": "d_predator", "r": 0}], ["h_picket"], 7, true)
	var carrier: Dictionary = sw[0][0]; var ew: Dictionary = sw[1][0]
	var sq_w: Dictionary = R.B["units"].filter(func(u): return R.jt(u.get("isSq")) and u["side"] == "player" and not R.jt(u.get("dead")))[0]
	ew["shp"] = 0.0; R.syncShields(ew); ew["maxHp"] = 50000.0; ew["hp"] = 50000.0; sq_w["crit"] = 0.0
	var crits_with := 0
	for _i in 200:
		if R.jt(R.applyHit(sq_w, gun, ew, 10.0, 0).get("crit")): crits_with += 1
	carrier["hp"] = float(carrier["maxHp"]) - 30.0
	var sp0: int = int(R.z0(carrier.get("spare"))); var hp0: float = float(carrier["hp"])
	var want_heal: float = JSM.jsround(float(carrier["maxHp"]) * 0.06)
	R.killUnit(ew, sq_w)
	var sp1: int = int(R.z0(carrier.get("spare"))); var healed: float = float(carrier["hp"]) - hp0
	var pstat: int = int(R.z0(R.B.get("boonStats", {}).get("d_predator")))
	var fstat: int = int(R.z0(R.B.get("boonStats", {}).get("h_feast")))
	var sb2 := _battle(["reliquary"], [{"id": "h_feast", "r": 0}, {"id": "d_predator", "r": 0}], ["h_picket"], 7, true)
	var sq2: Dictionary = R.B["units"].filter(func(u): return R.jt(u.get("isSq")) and u["side"] == "player" and not R.jt(u.get("dead")))[0]
	R.killUnit(sb2[1][0], sq2)
	var bpstat: int = int(R.z0(R.B.get("boonStats", {}).get("d_predator")))
	var bfstat: int = int(R.z0(R.B.get("boonStats", {}).get("h_feast")))
	check(crits_base == 0 and crits_with >= 20 and sp1 == sp0 + 1 and is_equal_approx(healed, want_heal) and pstat >= 1 and fstat == 0 and bpstat >= 1 and bfstat == 0,
		"d_predator: sqCrit %d->%d/200, wing kill gives +1 spare & %.0f hull (stat=%d, h_feast=%d, both=%d/%d)" % [crits_base, crits_with, healed, pstat, fstat, bpstat, bfstat])


func _test_d_apexrush() -> void:
	var sb := _battle(["penitent"], [], ["h_picket"])
	var sp_base: float = float(sb[0][0]["speed"])
	var s := _battle(["penitent"], [{"id": "d_apexrush", "r": 0}], ["h_picket"])
	var u: Dictionary = s[0][0]; var foe: Dictionary = s[1][0]
	var sp_with: float = float(u["speed"])
	_put(u, 6, 8, 0); _put(foe, 8, 8, 3)
	u["hp"] = float(u["maxHp"]) - 40.0; u["pyre"] = false
	var est: Dictionary = R.ramRunEstimate(u, R.ramInfo(u))
	var ui_ram: Dictionary = api.ui_info(u["id"])["ram"]
	var hp0: float = float(u["hp"]); var want_heal: float = JSM.jsround(float(u["maxHp"]) * 0.12)
	var ok1: bool = R.ramUnit(u)
	var hp_after: float = float(u["hp"])
	var heal_ev: bool = R.events.any(func(ev): return ev.get("t") == "heal" and ev.get("source") == "ram_heal")
	var stat: int = int(R.z0(R.B.get("boonStats", {}).get("d_apexrush")))
	var s2 := _battle(["penitent"], [{"id": "d_apexrush", "r": 0}], ["h_picket"])
	var u2: Dictionary = s2[0][0]; var foe2: Dictionary = s2[1][0]
	_put(u2, 6, 8, 0); _put(foe2, 8, 8, 3)
	u2["hp"] = float(u2["maxHp"]) - 40.0; u2["pyre"] = true
	var est2: Dictionary = R.ramRunEstimate(u2, R.ramInfo(u2)); var hp2_0: float = float(u2["hp"])
	var ok2: bool = R.ramUnit(u2)
	check(is_equal_approx(sp_with - sp_base, 1.0) and ok1 and is_equal_approx(float(est["ramHeal"]), want_heal)
		and is_equal_approx(hp_after, hp0 - float(ui_ram["recoil"]) + float(est["ramHeal"]))
		and heal_ev and stat >= 1 and ok2 and is_equal_approx(float(est2["ramHeal"]), 0.0)
		and is_equal_approx(float(u2["hp"]), hp2_0 - float(est2["recoil"])),
		"d_apexrush: +1 speed, ram heals %.0f hull (forecast %.0f, pyre %.0f), ram_heal=%s, stat=%d" % [want_heal, float(est["ramHeal"]), float(est2["ramHeal"]), heal_ev, stat])
	var s3 := _battle(["warden"], [{"id": "d_apexrush", "r": 0}], ["h_picket"])
	var u3: Dictionary = s3[0][0]; var foe3: Dictionary = s3[1][0]
	_put(u3, 6, 8, 0); _put(foe3, 8, 8, 3); foe3["maxHp"] = 500.0; foe3["hp"] = 500.0
	u3["maxHp"] = 46.0; u3["hp"] = 5.0; u3["fx"]["lastStand"] = 1.0; u3["usedLastStand"] = false; u3["pyre"] = false
	var est3: Dictionary = R.ramRunEstimate(u3, R.ramInfo(u3))
	var ok3: bool = R.ramUnit(u3)
	var s4 := _battle(["warden"], [{"id": "d_apexrush", "r": 0}], ["h_picket"])
	var u4: Dictionary = s4[0][0]; var foe4: Dictionary = s4[1][0]
	_put(u4, 6, 8, 0); _put(foe4, 8, 8, 3); foe4["maxHp"] = 500.0; foe4["hp"] = 500.0
	u4["maxHp"] = 46.0; u4["hp"] = 5.0; u4["fx"]["lastStand"] = 1.0; u4["usedLastStand"] = true; u4["pyre"] = false
	var est4: Dictionary = R.ramRunEstimate(u4, R.ramInfo(u4))
	var ok4: bool = R.ramUnit(u4)
	check(ok3 and float(est3["recoil"]) >= 5.0 and is_equal_approx(float(est3["ramHeal"]), 6.0)
		and not R.jt(u3.get("dead")) and R.jt(u3.get("usedLastStand")) and is_equal_approx(float(u3["hp"]), 7.0)
		and ok4 and float(est4["recoil"]) >= 5.0 and is_equal_approx(float(est4["ramHeal"]), 0.0)
		and R.jt(u4.get("dead")),
		"d_apexrush Last Stand: unused forecasts %.0f (hp=%.0f), spent forecasts %.0f (dead=%s)" % [float(est3["ramHeal"]), float(u3["hp"]), float(est4["ramHeal"]), R.jt(u4.get("dead"))])


func _test_d_solarlance() -> void:
	var s := _battle(["penitent", "d_jackal"], [{"id": "d_solarlance", "r": 0}], ["h_picket", "h_picket"])
	var pen: Dictionary = s[0][0]; var jack: Dictionary = s[0][1]
	var e0: Dictionary = s[1][0]; var e1: Dictionary = s[1][1]
	for e: Dictionary in [e0, e1]: e["shp"] = 0.0; R.syncShields(e); e["maxHp"] = 500.0; e["hp"] = 500.0
	var lance_w: Dictionary = pen["weapons"].filter(func(w): return w["k"] == "lance")[0]
	var nlance_w: Dictionary = jack["weapons"].filter(func(w): return w["id"] == "nlance")[0]
	R.applyHit(pen, lance_w, e0, 20.0, 0)
	R.applyHit(jack, nlance_w, e1, 20.0, 0)
	var stat: int = int(R.z0(R.B.get("boonStats", {}).get("d_solarlance")))
	e0["hp"] = 500.0; var d_full: float = R.dmgMult(pen, lance_w, e0, false)
	e0["hp"] = 200.0; var d_low: float = R.dmgMult(pen, lance_w, e0, false)
	check(int(R.z0(e0["st"].get("fire"))) >= 2 and int(R.z0(e1["st"].get("fire"))) == 0 and stat >= 1
		and is_equal_approx(d_low / d_full, 1.25),
		"d_solarlance: lance ignites (stat=%d), null spear does not, <50%% hull dmg ratio=%.2f" % [stat, d_low / d_full])


func _test_d_burnrun() -> void:
	var s := _battle(["warden"], [{"id": "d_burnrun", "r": 0}], ["h_picket"])
	var u: Dictionary = s[0][0]; var foe: Dictionary = s[1][0]
	foe["shp"] = 0.0; R.syncShields(foe); foe["maxHp"] = 50000.0; foe["hp"] = 50000.0
	var gun: Dictionary = u["weapons"][0]
	u["hexMoved"] = 2
	var ig_2 := 0
	for _i in 40:
		foe["st"]["fire"] = 0
		R.applyHit(u, gun, foe, 10.0, 0)
		if int(R.z0(foe["st"].get("fire"))) > 0: ig_2 += 1
	u["hexMoved"] = 3
	var ig_3 := 0
	for _i in 80:
		foe["st"]["fire"] = 0
		R.applyHit(u, gun, foe, 10.0, 0)
		if int(R.z0(foe["st"].get("fire"))) > 0: ig_3 += 1
	var stat: int = int(R.z0(R.B.get("boonStats", {}).get("d_burnrun")))
	u["hexMoved"] = 0; var d0: float = R.dmgMult(u, gun, foe, false)
	u["hexMoved"] = 3; var d3: float = R.dmgMult(u, gun, foe, false)
	u["hexMoved"] = 4; var d4: float = R.dmgMult(u, gun, foe, false)
	u["hexMoved"] = 5; var d5: float = R.dmgMult(u, gun, foe, false)
	check(ig_2 == 0 and ig_3 >= 15 and stat == ig_3
		and is_equal_approx(d3 / d0, 1.15) and is_equal_approx(d4 / d0, 1.20) and is_equal_approx(d5 / d0, 1.20),
		"d_burnrun: ignite moved2=%d/40 moved3=%d/80 (stat=%d), momPct ratios %.2f/%.2f/%.2f" % [ig_2, ig_3, stat, d3 / d0, d4 / d0, d5 / d0])


func _test_kill_order_fuzz() -> void:
	var slots := [[8, 8], [8, 9], [9, 7], [9, 9], [10, 8], [6, 9], [7, 9], [10, 7]]
	var hps_main := [1.0, 5.0, 10.0, 15.0, 25.0]
	var hps_near := [1.0, 4.0, 10.0, 14.0, 15.0, 22.0]
	var bad: Array[String] = []
	var total_kills := 0
	var rf_shots := 0
	for s_idx in range(1, 65):
		var rng := RandomNumberGenerator.new()
		rng.seed = 493900 + s_idx
		var boons: Array = [{"id": "d_arcflash", "r": 0}]
		if (s_idx & 1) != 0: boons.append({"id": "e_chain", "r": 0})
		if (s_idx & 2) != 0: boons.append({"id": "d_arcswarm", "r": 0})
		if (s_idx & 4) != 0: boons.append({"id": "L_ember", "r": 3})
		var use_kassar: bool = (s_idx & 8) != 0
		var sc := {"seed": 100 + s_idx, "admiral": "kassar" if use_kassar else "vex",
			"fac_player": "meridian" if use_kassar else "sunward",
			"fleet": ["h_picket", "h_picket"] if use_kassar else ["warden", "warden"],
			"fac": "sunward", "enemies": ["warden", "warden", "warden", "warden"],
			"obj": "rout", "shape": "open", "map": "open", "dep": "line",
			"kind": "battle", "sector": 1, "boons": boons, "relics": []}
		if use_kassar: sc["lineage"] = {"id": "kassar", "picks": ["A:2:0"], "capstone": null, "mastery": 1}
		api.new_battle_scenario(sc)
		R.B["terrain"] = {}
		var ps: Array = R.B["units"].filter(func(x): return not R.jt(x.get("isSq")) and x["side"] == "player")
		var es: Array = R.B["units"].filter(func(x): return not R.jt(x.get("isSq")) and x["side"] == "enemy")
		var sh: Dictionary = ps[0]; var pk: Dictionary = ps[1]
		_put(pk, 4, 8, 0); _put(sh, 7, 8, 0); _put(es[0], 9, 8, 3)
		sh["aim"] = 100.0; pk["aim"] = 100.0
		sh["weapons"][0]["shots"] = 1; sh["weapons"][0]["dmg"] = 3.0; sh["weapons"][0]["pierce"] = 0.0
		es[0]["ev"] = 0.0; es[0]["shp"] = 2.0; R.syncShields(es[0]); es[0]["maxHp"] = 500.0
		es[0]["hp"] = float(hps_main[rng.randi_range(0, hps_main.size() - 1)])
		var pool := slots.duplicate()
		for j in range(1, 4):
			var pick_i := rng.randi_range(0, pool.size() - 1)
			var h: Array = pool[pick_i]; pool.remove_at(pick_i)
			_put(es[j], int(h[0]), int(h[1]), 3)
			es[j]["ev"] = 0.0; es[j]["shp"] = 2.0 if (rng.randi_range(0, 2) == 0) else 0.0
			R.syncShields(es[j]); es[j]["maxHp"] = 500.0
			es[j]["hp"] = float(hps_near[rng.randi_range(0, hps_near.size() - 1)])
		if s_idx % 5 == 0:
			es[1]["fx"]["lastStand"] = 1.0; es[1]["usedLastStand"] = false
		R.fireWeapon(sh, 0, es[0])
		if use_kassar and R.events.any(func(ev): return ev.get("t") == "fire" and ev.get("unit") == pk["id"]):
			rf_shots += 1
		if not R.deferred.is_empty(): bad.append("s%d deferred=%d" % [s_idx, R.deferred.size()])
		for u in R.B["units"]:
			if not R.jt(u.get("dead")) and float(u["hp"]) <= 0.0: bad.append("s%d zombie %s" % [s_idx, u["id"]])
		var evs: Array = R.B.get("combat_events", [])
		for ev in evs:
			if R.jt(ev.get("is_killing_blow")) and float(ev.get("hull_applied", 0.0)) <= 0.0:
				bad.append("s%d 0-dmg kb %s->%s" % [s_idx, ev.get("weapon_id"), ev.get("target_ship_id")])
			var wid := str(ev.get("weapon_id", ""))
			if wid in ["chain_boom", "pyre_nova", "arc_flash"] and float(ev.get("hull_applied", 0.0)) <= 0.0:
				bad.append("s%d 0-dmg %s on %s" % [s_idx, wid, ev.get("target_ship_id")])
		for e in es:
			if not R.jt(e.get("dead")): continue
			total_kills += 1
			var kbs: Array = evs.filter(func(ev): return ev.get("target_ship_id") == e["id"] and R.jt(ev.get("is_killing_blow")))
			var deaths: Array = R.events.filter(func(ev): return ev.get("t") == "death" and ev.get("unit") == e["id"])
			if kbs.size() != 1 or deaths.size() != 1:
				bad.append("s%d %s kbs=%d deaths=%d" % [s_idx, e["id"], kbs.size(), deaths.size()])
	check(bad.is_empty() and total_kills >= 40 and rf_shots >= 5,
		"kill-order fuzz (64 boards): kills=%d, rf_shots=%d, violations=%s" % [total_kills, rf_shots, bad.slice(0, 6)])
