# Refs #5311: BUG-02 (pyre anti-repair and e_hunt threshold hit) and BUG-03 (ev/armor cap alignment).
extends SceneTree

const GUARD = preload("res://tools/ci/check_guard.gd")
const API = preload("res://rules/battle_api.gd")
const CampaignScript = preload("res://campaign/campaign.gd")

var api: Variant
var R: Variant
var C: Variant
var B: Dictionary
var P: Array
var E: Array
var checks: int = 0
var bad: int = 0


func _init() -> void:
	GUARD.arm(self, "bug02_03_pyre_caps_test")
	api = API.new()
	var err: String = str(api.load_rules())
	if err != "":
		printerr("FAIL: load_rules: ", err)
		quit(2)
		return
	R = api.R
	C = CampaignScript.new()
	var cerr: String = str(C.load_tables())
	if cerr != "":
		printerr("FAIL: load_tables: ", cerr)
		quit(2)
		return
	C.persist_on = false
	_test_bug02_regrow()
	_test_bug02_reclaim()
	_test_bug02_restore_command()
	_test_bug02_ehunt_threshold_hit()
	_test_bug03_derive_ev_clamp()
	_test_bug03_boon_and_refit_caps()
	print("BUG-02/03 pyre and caps: %d checks, %d failures" % [checks, bad])
	quit(1 if bad > 0 else 0)


func _want(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		bad += 1
		printerr("FAIL: ", msg)


func _fresh(adm: String, fleet: Array, enemies: Array, fac_enemy: String, more: Dictionary = {}) -> void:
	var adm_row: Dictionary = R.ADMIRALS[adm]
	var sc: Dictionary = {
		"seed": 5311,
		"sector": 1,
		"admiral": adm,
		"fac_player": str(adm_row["fac"]),
		"fleet": fleet,
		"fac": fac_enemy,
		"enemies": enemies,
		"obj": "rout",
		"shape": "open",
		"map": "open",
		"dep": "line",
		"kind": "battle",
		"alt": true,
	}
	sc.merge(more, true)
	api.new_battle_scenario(sc)
	B = R.B
	B["terrain"] = {}
	B["log"] = []
	R._tc = {}
	R._ter_was = null
	for u: Variant in B["units"]:
		var ud: Dictionary = u
		if R.jt(ud.get("isSq")):
			ud["dead"] = true
	P = R.caps("player")
	E = R.caps("enemy")
	R.events_on = true
	R.events.clear()
	_want(str(api.halted).is_empty(), "setup halted: " + str(api.halted))


func _put(u: Dictionary, q: int, r: int, f: int, ex: Dictionary = {}) -> void:
	u["q"] = q
	u["r"] = r
	u["facing"] = f
	if not ex.is_empty():
		u.merge(ex, true)


func _test_bug02_regrow() -> void:
	_fresh("vex", ["penitent"], ["b_spitter"], "chorus")
	var foe: Dictionary = E[0]
	_put(P[0], 4, 8, 0)
	_put(foe, 12, 8, 3, {"maxHp": 76.0, "hp": 30.0, "ab": "regrow", "abCd": 0, "burning": false, "pyre": true})
	_want(not bool(R.canAbility(foe)), "BUG-02 regrow blocked when pyre is set")
	_want(not bool(R.useAbility(foe)) and is_equal_approx(float(foe["hp"]), 30.0), "BUG-02 regrow does not heal pyre ship")
	foe["pyre"] = false
	_want(bool(R.canAbility(foe)), "BUG-02 regrow allowed when pyre is clear")
	_want(bool(R.useAbility(foe)) and is_equal_approx(float(foe["hp"]), 49.0), "BUG-02 regrow positive control heals +19 (30 -> 49)")


func _test_bug02_reclaim() -> void:
	_fresh("vex", ["penitent"], ["d_totality"], "eclipse")
	var tot: Dictionary = E[0]
	_put(P[0], 4, 8, 0)
	_put(tot, 12, 8, 3, {"maxHp": 260.0, "hp": 100.0, "ab": "reclaim", "abCd": 0, "burning": false, "pyre": true})
	_want(not bool(R.canAbility(tot)), "BUG-02 reclaim blocked when sole wounded target has pyre")
	_want(not bool(R.useAbility(tot)) and is_equal_approx(float(tot["hp"]), 100.0), "BUG-02 reclaim does not heal pyre self")

	_fresh("vex", ["penitent"], ["d_totality", "d_scythe", "d_scythe"], "eclipse")
	var healer: Dictionary = E[0]
	var ally_pyre: Dictionary = E[1]
	var ally_ok: Dictionary = E[2]
	_put(P[0], 4, 8, 0)
	_put(healer, 12, 8, 3, {"maxHp": 260.0, "hp": 260.0, "ab": "reclaim", "abCd": 0, "burning": false, "pyre": false})
	_put(ally_pyre, 13, 8, 3, {"maxHp": 50.0, "hp": 10.0, "burning": false, "pyre": true})
	_put(ally_ok, 14, 8, 3, {"maxHp": 50.0, "hp": 30.0, "burning": false, "pyre": false})
	_want(bool(R.canAbility(healer)), "BUG-02 reclaim allowed when a non-pyre wounded ally is in range")
	_want(bool(R.useAbility(healer)), "BUG-02 reclaim succeeds for non-pyre ally")
	_want(is_equal_approx(float(ally_pyre["hp"]), 10.0), "BUG-02 reclaim skips pyre-marked ally even with 2 links")
	_want(is_equal_approx(float(ally_ok["hp"]), 40.0), "BUG-02 reclaim heals non-pyre ally (30 -> 40)")

	# AI reclaim guard: do not trigger reclaim solely because a pyre-marked ally is below 60% hull.
	_fresh("vex", ["penitent"], ["d_totality", "d_scythe"], "eclipse")
	var ai_healer: Dictionary = E[0]
	var ai_pyre: Dictionary = E[1]
	_put(P[0], 4, 8, 0)
	_put(ai_healer, 12, 8, 3, {"maxHp": 260.0, "hp": 259.0, "ab": "reclaim", "abCd": 0, "burning": false, "pyre": false, "hexMoved": 2})
	_put(ai_pyre, 13, 8, 3, {"maxHp": 50.0, "hp": 10.0, "burning": false, "pyre": true})
	R.aiAbilities(ai_healer, R.liveFrom(ai_healer), "pre")
	_want(int(ai_healer["abCd"]) == 0 and is_equal_approx(float(ai_pyre["hp"]), 10.0), "BUG-02 AI reclaim ignores pyre-marked ally below 60% hull")


func _test_bug02_restore_command() -> void:
	_fresh("vex", ["penitent"], ["b_boss", "b_spitter"], "chorus")
	var boss: Dictionary = E[0]
	var escort: Dictionary = E[1]
	_put(P[0], 4, 8, 0)
	_put(boss, 12, 8, 3, {"maxHp": 440.0, "hp": 200.0, "burning": false, "pyre": true})
	_put(escort, 14, 8, 3, {"maxHp": 76.0, "hp": 30.0, "burning": false, "pyre": false})
	B["log"] = []
	var ok: bool = bool(R.runCommand("enemy", {"id": "restore", "n": "Restore"}, 1))
	_want(ok, "BUG-02 enemy restore Command executes")
	_want(is_equal_approx(float(boss["hp"]), 200.0), "BUG-02 restore skips pyre-marked boss (stays 200/440)")
	_want(is_equal_approx(float(escort["hp"]), 57.0), "BUG-02 restore positive control heals non-pyre escort (+27 to 57/76)")
	var logged_pyre: bool = false
	for entry: Variant in B["log"]:
		var row: Dictionary = entry
		if str(row.get("m", "")).contains("Pyre"):
			logged_pyre = true
	_want(logged_pyre, "BUG-02 restore logs Pyre anti-repair message")


func _test_bug02_ehunt_threshold_hit() -> void:
	_fresh("vex", ["penitent"], ["b_spitter"], "chorus", {"boons": [{"id": "e_hunt", "r": 0}]})
	var att: Dictionary = P[0]
	var foe: Dictionary = E[0]
	_put(att, 8, 8, 0)
	_put(foe, 11, 8, 3, {"maxHp": 76.0, "hp": 40.0, "shMax": 0.0, "shp": 0.0, "sh": [0.0, 0.0, 0.0, 0.0], "armor": 0.0, "pyre": false})
	var w: Dictionary = {"id": "laser", "n": "Test gun", "k": "battery", "arc": "T", "dmg": 20.0, "shots": 1, "crit": 0.0, "pierce": 0.0}
	R.events.clear()
	R.applyHit(att, w, foe, 20.0, 0)
	_want(is_equal_approx(float(foe["hp"]), 20.0) and bool(R.jt(foe.get("pyre"))), "BUG-02 e_hunt threshold hit (40 -> 20/76) sets pyre immediately")
	var pyre_ev: int = 0
	for ev: Variant in R.events:
		var evd: Dictionary = ev
		if str(evd.get("t", "")) == "status_apply" and str(evd.get("kind", "")) == "pyre" and str(evd.get("unit", "")) == str(foe["id"]):
			pyre_ev += 1
	_want(pyre_ev == 1, "BUG-02 e_hunt threshold hit emits one pyre status_apply event")

	# Non-crossing hit keeps pyre false.
	_fresh("vex", ["penitent"], ["b_spitter"], "chorus", {"boons": [{"id": "e_hunt", "r": 0}]})
	att = P[0]
	foe = E[0]
	_put(att, 8, 8, 0)
	_put(foe, 11, 8, 3, {"maxHp": 76.0, "hp": 70.0, "shMax": 0.0, "shp": 0.0, "sh": [0.0, 0.0, 0.0, 0.0], "armor": 0.0, "pyre": false})
	R.events.clear()
	R.applyHit(att, w, foe, 10.0, 0)
	_want(is_equal_approx(float(foe["hp"]), 60.0) and not bool(R.jt(foe.get("pyre"))), "BUG-02 non-crossing hit (70 -> 60/76) does not set pyre")

	# Lethal hit on an above-half target does not spuriously mark a destroyed ship with pyre.
	_fresh("vex", ["penitent"], ["b_spitter"], "chorus", {"boons": [{"id": "e_hunt", "r": 0}]})
	att = P[0]
	foe = E[0]
	_put(att, 8, 8, 0)
	_put(foe, 11, 8, 3, {"maxHp": 76.0, "hp": 40.0, "shMax": 0.0, "shp": 0.0, "sh": [0.0, 0.0, 0.0, 0.0], "armor": 0.0, "pyre": false})
	R.events.clear()
	R.applyHit(att, w, foe, 100.0, 0)
	var lethal_pyre_ev: int = 0
	for ev: Variant in R.events:
		var evd: Dictionary = ev
		if str(evd.get("t", "")) == "status_apply" and str(evd.get("kind", "")) == "pyre":
			lethal_pyre_ev += 1
	_want(float(foe["hp"]) <= 0.0 and not bool(R.jt(foe.get("pyre"))) and lethal_pyre_ev == 0, "BUG-02 above-half lethal hit does not emit pyre on dead ship")

	# Lethal hit on an unmarked below-half Eclipse enemy still sets pyre to veto legion rise and reassembly.
	_fresh("vex", ["penitent"], ["d_totality", "d_scythe"], "eclipse", {"boons": [{"id": "e_hunt", "r": 0}]})
	att = P[0]
	var riser: Dictionary = E[1]
	_put(att, 8, 8, 0)
	_put(E[0], 16, 8, 3)
	_put(riser, 11, 8, 3, {"maxHp": 76.0, "hp": 30.0, "shMax": 0.0, "shp": 0.0, "sh": [0.0, 0.0, 0.0, 0.0], "armor": 0.0, "pyre": false, "flagship": false, "reanimated": false})
	B["legion"]["enemy"] = {"max": 1, "used": 0}
	_want(bool(R.legionCan(riser)), "BUG-02 below-half unmarked Eclipse enemy qualifies for legion rise before lethal e_hunt hit")
	R.events.clear()
	R.applyHit(att, w, riser, 100.0, 0)
	var below_lethal_pyre_ev: int = 0
	for ev: Variant in R.events:
		var evd: Dictionary = ev
		if str(evd.get("t", "")) == "status_apply" and str(evd.get("kind", "")) == "pyre":
			below_lethal_pyre_ev += 1
	_want(float(riser["hp"]) <= 0.0 and bool(R.jt(riser.get("pyre"))) and not bool(R.legionCan(riser)) and below_lethal_pyre_ev == 0, "BUG-02 below-half lethal e_hunt hit sets pyre without dead-hull status_apply")
	R.killUnit(riser, att)
	var enemy_legion: Dictionary = B["legion"]["enemy"]
	_want(bool(R.jt(riser.get("dead"))) and riser.get("riseAt") == null and int(enemy_legion["used"]) == 0 and not bool(R.jt(riser.get("reanimated"))), "BUG-02 killUnit respects pyre veto and prevents Eclipse legion rise or reanimation")


func _test_bug03_derive_ev_clamp() -> void:
	var run_high: Dictionary = {
		"fac": "glasswrights",
		"admiral": "anuket",
		"relics": [],
		"boons": [{"id": "r_burn", "r": 2}],
		"aspect": null,
		"flagUid": "u1",
		"eatenCore": null,
		"lineage": {"capstone": 0, "mastery": 1},
	}
	var wisp: Dictionary = {"uid": "u1", "tpl": "i_wisp", "mk": 3, "mods": ["gyro"], "cap": {"perks": []}}
	R.RUN = run_high
	C.RUN = run_high
	var dr: Dictionary = R.derive(wisp)
	var dc: Dictionary = C.derive(wisp)
	_want(is_equal_approx(float(dr["ev"]), 45.0) and is_equal_approx(float(dc["ev"]), 45.0), "BUG-03 derive.gd clamps i_wisp ev to 45.0 in both rules and campaign")
	var fx_ev: float = float(R.z0((dc["fx"] as Dictionary).get("ev")))
	_want(fx_ev < 50.0, "BUG-03 fixture stays below FX_CAPS.ev so the 45.0 stat clamp is exercised (fx.ev=%.1f)" % fx_ev)

	# Positive control below 45.0.
	var run_low: Dictionary = {
		"fac": "glasswrights",
		"admiral": "vex",
		"relics": [],
		"boons": [],
		"aspect": null,
		"flagUid": "u2",
		"eatenCore": null,
		"lineage": null,
	}
	var wisp_low: Dictionary = {"uid": "u2", "tpl": "i_wisp", "mk": 1, "mods": [], "cap": {"perks": []}}
	R.RUN = run_low
	C.RUN = run_low
	var dlow: Dictionary = C.derive(wisp_low)
	_want(is_equal_approx(float(dlow["ev"]), 28.0), "BUG-03 positive control keeps uncapped ev below 45.0 (28.0)")


func _test_bug03_boon_and_refit_caps() -> void:
	C.META["admirals"]["anuket"] = true
	C.META["admirals"]["vesh"] = true
	C.MODULES["test_ev_only"] = {"n": "Test Ev Cap", "fx": {"ev": 5.0}}
	C.MODULES["test_armor_only"] = {"n": "Test Armor Cap", "fx": {"armor": 0.05}}

	# 1. Evasion cap: i_wisp Mk III + Anuket M1 + Epic r_burn + gyro -> ev == 45.0, fx.ev == 34 < 50.
	C.newRun("anuket", "glasswrights")
	C.RUN["lineage"] = {"id": "anuket", "picks": [], "capstone": 0, "mastery": 1}
	C.RUN["boons"] = [{"id": "r_burn", "r": 2}]
	var wisp: Dictionary = C.newShip("i_wisp", false)
	wisp["mk"] = 3
	wisp["mods"] = ["gyro"]
	C.RUN["fleet"] = [wisp]
	var d_wisp: Dictionary = C.derive(wisp)
	_want(is_equal_approx(float(d_wisp["ev"]), 45.0), "BUG-03 campaign wisp reaches 45.0 ev cap")
	_want(not bool(C._boon_has_room(d_wisp, {"ev": 6.0})), "BUG-03 _boon_has_room rejects s_ev when derived ev >= 45.0")
	_want(not bool(C.boonUseful("s_ev", C.fleetKit())), "BUG-03 boonUseful rejects dead s_ev offer across ev-capped fleet")
	_want(not bool(C._refit_adds(wisp, "test_ev_only")), "BUG-03 _refit_adds rejects pure-ev refit at ev >= 45.0")
	_want(bool(C._refit_adds(wisp, "gyro")), "BUG-03 _refit_adds still allows multi-stat gyro while turns has room")

	# Positive control for s_ev: adding a low-ev ship restores s_ev room.
	var low_ship: Dictionary = C.newShip("penitent", false)
	C.RUN["fleet"].append(low_ship)
	_want(bool(C._boon_has_room(C.derive(low_ship), {"ev": 6.0})), "BUG-03 _boon_has_room accepts s_ev below ev cap")
	_want(bool(C.boonUseful("s_ev", C.fleetKit())), "BUG-03 boonUseful accepts s_ev when a fleet ship is below ev cap")
	_want(bool(C._refit_adds(low_ship, "test_ev_only")), "BUG-03 _refit_adds accepts pure-ev refit below ev cap")

	# 2. Armor cap: d_totality Mk II (0.35 + 0.05) + Vesh (0.10) + d_jugg (0.10) -> armor == 0.60, fx.armor == 0.25 < 1.0.
	C.newRun("vesh", "hullbreakers")
	C.RUN["boons"] = [{"id": "d_jugg", "r": 0}]
	var tot: Dictionary = C.newShip("d_totality", false)
	tot["mk"] = 2
	tot["mods"] = []
	C.RUN["fleet"] = [tot]
	var d_tot: Dictionary = C.derive(tot)
	_want(is_equal_approx(float(d_tot["armor"]), 0.60), "BUG-03 campaign d_totality reaches 0.60 armor cap")
	_want(not bool(C._boon_has_room(d_tot, {"armor": 0.08})), "BUG-03 _boon_has_room rejects i_plate when derived armor >= 0.60")
	_want(not bool(C.boonUseful("i_plate", C.fleetKit())), "BUG-03 boonUseful rejects dead i_plate offer across armor-capped fleet")
	_want(not bool(C._refit_adds(tot, "test_armor_only")), "BUG-03 _refit_adds rejects pure-armor refit at armor >= 0.60")
	_want(bool(C._refit_adds(tot, "prow")), "BUG-03 _refit_adds still allows multi-stat prow while hpPct has room")

	# Positive control for i_plate: removing d_jugg drops armor to 0.50 < 0.60.
	C.RUN["boons"] = []
	var d_tot_low: Dictionary = C.derive(tot)
	_want(is_equal_approx(float(d_tot_low["armor"]), 0.50), "BUG-03 positive control d_totality armor drops to 0.50")
	_want(bool(C._boon_has_room(d_tot_low, {"armor": 0.08})), "BUG-03 _boon_has_room accepts i_plate below armor cap")
	_want(bool(C.boonUseful("i_plate", C.fleetKit())), "BUG-03 boonUseful accepts i_plate below armor cap")
	_want(bool(C._refit_adds(tot, "test_armor_only")), "BUG-03 _refit_adds accepts pure-armor refit below armor cap")

	C.MODULES.erase("test_ev_only")
	C.MODULES.erase("test_armor_only")
