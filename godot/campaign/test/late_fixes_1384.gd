# Issue 1384: the real bugs from Neon's late campaign review (PR 1380), the Godot twin of
# contrib/opus/tools/late_campaign_1384_tests.js. Checks that selling the flagship hands the flagship on at once, that a ship
# regrown from an Eclipse core never decommissions for more than its regrow cost, that the Daybreak dreadnought carries the
# Crusade shop discount, that a captured hull costs what the matching Crusade hull costs, and that an eaten Chorus core is
# remapped to another patron in the Sector 3 beat and in boonStep, as campaign_run.js does. Headless:
#   godot --headless --path godot --script res://campaign/test/late_fixes_1384.gd
extends SceneTree

const Campaign = preload("res://campaign/campaign.gd")
const JSM = preload("res://rules/battle_api.gd").JSM

var C = Campaign.new()
var fails := 0

func _initialize() -> void: _run.call_deferred()

func check(ok: bool, what: String) -> void:
	if ok: print("ok    " + what)
	else:
		fails += 1; printerr("FAIL  " + what)

func _start(admiral: String, fac: String, seed_: int) -> void:
	C.rng.rnd_seed(seed_)
	C.META["admirals"][admiral] = true
	C.newRun(admiral, fac)
	C.RUN["map"]["cond"] = null
	var n = {"id": "y", "col": 0, "type": "shipyard"}
	C.yard_node = n

func _run() -> void:
	var err: String = C.load_tables()
	if err != "":
		printerr("FAIL: " + err); quit(1); return
	C.fixed_clock = true

	# 1. selling the flagship hands the flagship to a ship still in the fleet
	_start("vex", "sunward", 1384)
	C.RUN["aspect"] = C.ASPECTS.keys()[0]
	var f = C.flagshipOf()
	C.ACT_sellConfirm(str(f["uid"]))
	var nf = C.flagshipOf()
	check(nf != null and not is_same(nf, f), "selling the flagship hands the flagship on (flagUid " + str(C.RUN.get("flagUid")) + ")")

	# 2. a regrown Eclipse ship never decommissions for more than its regrow cost
	_start("nekhet", "eclipse", 1385)
	var tpl = C.RUN["fleet"][C.RUN["fleet"].size() - 1]["tpl"]
	C.RUN["cores"] = [tpl]; C.RUN["credits"] = 2000.0; C.RUN["cpCap"] = 99.0
	var cost = C.coreCost(tpl)
	C.ACT_restoreCore("0")
	var g = C.RUN["fleet"][C.RUN["fleet"].size() - 1]
	check(g.get("regrown") == true and g.get("corePaid") != null and float(g["corePaid"]) == cost, "regrow records its cost (" + str(g.get("corePaid")) + " vs " + str(cost) + ")")
	check(C.sellValue(g) == 0.0, "before a fight a regrown ship sells for 0")
	C.settleRegrown()   # what rewardFlow does after a battle
	check(g.get("regrown") == null, "the regrown mark is cleared after a battle")
	check(C.sellValue(g) <= cost, "after a fight it sells for " + str(C.sellValue(g)) + ", at most the regrow cost " + str(cost))
	check(C.sellValue({"tpl": tpl}) == C.shipScrapValue(tpl), "a ship that was never regrown still sells for the full 35%")

	# 2b. a ship regrown in an older save (no corePaid) keeps a cap through its next win
	var old = C.RUN["fleet"][0]; old["regrown"] = true; old.erase("corePaid")
	C.settleRegrown()
	check(old.get("corePaid") != null and float(old["corePaid"]) == C.coreCost(old["tpl"]) and C.sellValue(old) < C.shipScrapValue(old["tpl"]), "an older save's regrown ship is capped at " + str(old.get("corePaid")) + " after its next win")

	# 3. the Daybreak dreadnought carries the Crusade shop discount, its ladder value stays
	var asc = C.HULLS["ascendant"]
	check(float(asc["val"]) == 520.0 and float(asc["cost"]) == C.jsround(520.0 * float(C.TB.SHOP_DISCOUNT["sunward"]) / 5.0) * 5.0, "ascendant costs " + str(asc.get("cost")) + " (value " + str(asc.get("val")) + ")")

	# 4. a captured Eclipse frigate costs what a Warden costs in a Crusade shop
	_start("vex", "sunward", 1386)
	check(C.capturedHullPrice(C.HULLS["d_scythe"]) == float(C.HULLS["warden"]["cost"]), "a captured mote costs " + str(C.capturedHullPrice(C.HULLS["d_scythe"])) + ", a Warden " + str(C.HULLS["warden"]["cost"]))

	# 5. Sector 3: an eaten core is remapped to another patron in the beat 3 core reward and in boonStep
	_start("matriarch", "chorus", 1387)
	var eaten = C.TB.BEAT3_REWARDS["core"]["chorus"]
	if not C.RUN["patrons"].has(eaten): C.RUN["patrons"][0] = eaten
	C.RUN["eatenCore"] = eaten; C.RUN["eatCoreSeen"] = true
	C.applyOutcome({"core": true})
	var rp = C.RUN["reward"]["rw"]["p"] if C.RUN.get("reward") != null else null
	check(rp != null and rp != eaten and C.RUN["patrons"].has(rp), "the beat 3 core reward goes to " + str(rp) + ", not the eaten " + str(eaten))
	C.RUN["reward"] = {"kind": "story", "rw": {"k": "boon", "p": eaten}, "stage": "pick", "relics": [], "wrecks": [], "prizes": [], "boonOffer": null, "modOffer": null}
	C.modal_d = null
	C.boonStep(eaten, 0)
	var mp = C.modal_d["data"].get("patron") if C.modal_d != null and C.modal_d.get("kind") == "boon" else null
	check(mp != null and mp != eaten, "boonStep opens the " + str(mp) + " offer, not the eaten " + str(eaten))

	# 6. Issue 4126 Cluster 2: boonUseful room check, perk/wing exclusion, duplicate non-stacking refit block, armourweave noBrace gate.
	_start("malek", "sunward", 4126)
	C.RUN["fleet"] = [C.newShip("harrow")]
	C.ensureFlagship()
	check(not C.boonUseful("e_reload", C.fleetKit(), 0), "Common e_reload is excluded as a 0-effect boon on a harrow-only fleet at cd floor")
	check(C.boonUseful("e_reload", C.fleetKit(), 1), "Rare e_reload (+10% torp dmg) remains eligible on a harrow-only fleet")
	C.RUN["boons"] = [{"id": "L_storm", "r": 3}, {"id": "L_iron", "r": 3}, {"id": "L_hunger", "r": 3}]
	check(not C.boonUseful("s_regen", C.fleetKit(), 0), "s_regen is excluded once L_storm already caps stormRegen")
	check(not C._captain_perk_pool(C.RUN["fleet"][0]).has("laststand"), "laststand captain perk is excluded when L_iron is held")
	var carrier = C.newShip("reliquary")
	C.RUN["fleet"].append(carrier)
	var wgot = C.wingPerkGrant(carrier)
	check(wgot != "reserve", "reserve wing perk is avoided when L_hunger is held (got " + str(wgot) + ")")
	var two_slot := {"uid": "ts1", "name": "Test", "tpl": "penitent", "mods": ["chaser"]}
	check(not C.canFitModule(two_slot, "chaser") and C.fitBlock(two_slot, "chaser").contains("already fitted"), "duplicate non-stacking chaser refit is blocked with a clear reason")
	var two_slot_l := {"uid": "ts2", "name": "TestL", "tpl": "penitent", "mods": ["impact_bracing"]}
	check(not C.canFitModule(two_slot_l, "impact_bracing") and C.fitBlock(two_slot_l, "impact_bracing").contains("already fitted"), "duplicate non-stacking bracing refit is blocked with a clear reason")
	var two_slot_r := {"uid": "ts3", "name": "TestR", "tpl": "penitent", "mods": ["relay"]}
	check(not C.canFitModule(two_slot_r, "relay") and C.fitBlock(two_slot_r, "relay").contains("already fitted"), "duplicate non-stacking relay refit is blocked with a clear reason")
	check(C.relicUseful("armourweave"), "armourweave is eligible for a bracing faction")
	_start("aelith", "glasswrights", 4127)
	check(not C.relicUseful("armourweave"), "armourweave is excluded for noBrace Glasswrights")

	# 7. Issue 4126 Cluster 4: retreat/post-win flagship promotion inside changeFleet, ACT_setFlagship, fallback confirmation, legacy continue, and repair-discount guard.
	_start("vex", "sunward", 4128)
	C.RUN["aspect"] = "bulwark"
	var fl_ship = C.flagshipOf()
	var esc_ship = C.RUN["fleet"][1]
	var esc_hp_before = float(C.derive(esc_ship)["maxHp"])
	C.RUN["fleet"].erase(fl_ship)
	C.RUN["flagUid"] = null
	C.changeFleet(func(): C.ensureFlagship(true))
	check(C.flagshipOf() != null and C.RUN["flagUid"] == esc_ship["uid"] and C.jt(C.RUN.get("flagFallback")), "retreat/loss flagship fallback assigns surviving escort and sets flagFallback")
	check(float(C.derive(esc_ship)["maxHp"]) > esc_hp_before, "Aspect max-HP bonus applies cleanly to the promoted fallback flagship")
	# Confirming the current fallback flagship clears flagFallback so a later larger hull purchase does not steal the flag.
	C.act("setFlagship", str(esc_ship["uid"]))
	check(C.RUN["flagUid"] == esc_ship["uid"] and not C.jt(C.RUN.get("flagFallback")), "setFlagship on current fallback flagship confirms choice and clears flagFallback")
	C.RUN["credits"] = 5000.0; C.RUN["cpCap"] = 20.0
	C.yard_node = {"id": "y4126", "col": 1, "type": "shipyard", "stock": {"hulls": ["cathedral", "cathedral"], "mods": [], "sold": []}}
	C.ACT_buyHull("cathedral")
	var kept_after_confirm = C.RUN["flagUid"] == esc_ship["uid"]
	check(kept_after_confirm, "after confirming fallback flagship, buying a larger hull does not steal the flag")
	# With flagFallback still true, buying a larger hull DOES auto-promote over the fallback escort.
	C.RUN["flagFallback"] = true
	C.ACT_buyHull("cathedral")
	var bought = C.RUN["fleet"][C.RUN["fleet"].size() - 1]
	check(C.RUN["flagUid"] == bought["uid"] and not C.jt(C.RUN.get("flagFallback")), "buying a larger hull auto-promotes over an unconfirmed fallback escort flagship")
	C.act("setFlagship", str(esc_ship["uid"]))
	check(C.RUN["flagUid"] == esc_ship["uid"] and not C.jt(C.RUN.get("flagFallback")), "ACT_setFlagship explicitly sets the chosen ship as flagship")
	# 7b. Legacy save Continue with null flagUid + Bulwark promotes inside changeFleet so full-HP ship stays at full Bulwark HP.
	_start("vex", "sunward", 4129)
	C.RUN["aspect"] = "bulwark"
	C.RUN["flagUid"] = null
	var leg_pen = C.newShip("penitent")
	C.RUN["fleet"] = [leg_pen]
	leg_pen["hp"] = C.derive(leg_pen)["maxHp"]
	var base_pen_hp = float(leg_pen["hp"])
	C.SAVED_RUN = C.clone(C.RUN)
	C.saved_battle = null
	C.ACT_continueRun()
	var resumed_pen = C.flagshipOf()
	var bulwark_max = float(C.derive(resumed_pen)["maxHp"])
	check(resumed_pen != null and bulwark_max > base_pen_hp and float(resumed_pen["hp"]) == bulwark_max,
		"legacy save Continue with null flagUid + Bulwark promotes at full HP (%s/%s, base %s)" % [str(resumed_pen["hp"]), str(bulwark_max), str(base_pen_hp)])
	# 7c. ACT_setFlagship swap-off -> repair -> swap-back cannot discount repairs, and plain toggling grants 0 free healing.
	_start("vex", "sunward", 4130)
	C.RUN["aspect"] = "bulwark"
	C.RUN["credits"] = 5000.0
	var p_flag = C.newShip("penitent")
	var p_esc = C.newShip("warden")
	C.RUN["fleet"] = [p_flag, p_esc]
	C.RUN["flagUid"] = p_flag["uid"]
	var f_max = float(C.derive(p_flag)["maxHp"])
	p_flag["hp"] = 50.0
	p_esc["hp"] = float(C.derive(p_esc)["maxHp"])
	var direct_cost = C.repairBill(f_max - 50.0, C.priceMult())
	# Plain toggling off and back grants 0 free healing.
	C.act("setFlagship", str(p_esc["uid"]))
	C.act("setFlagship", str(p_flag["uid"]))
	check(float(p_flag["hp"]) == 50.0, "plain flagship toggle without repair grants 0 free healing (hp=%s)" % str(p_flag["hp"]))
	# Swap off -> repair to base full -> swap back -> repair remaining Bulwark HP costs at least direct_cost.
	var cr0 = float(C.RUN["credits"])
	C.act("setFlagship", str(p_esc["uid"]))
	C.ACT_repair(str(p_flag["uid"]))
	C.act("setFlagship", str(p_flag["uid"]))
	C.ACT_repair(str(p_flag["uid"]))
	var swap_total_cost = cr0 - float(C.RUN["credits"])
	check(float(p_flag["hp"]) == f_max and swap_total_cost >= direct_cost and absf(swap_total_cost - direct_cost) <= 1.0,
		"swap-off repair swap-back costs same credits as direct flagship repair (swap=%s direct=%s hp=%s/%s)" % [str(swap_total_cost), str(direct_cost), str(p_flag["hp"]), str(f_max)])

	if fails > 0:
		printerr("FAIL: issue 1384 late fixes, " + str(fails) + " failed"); quit(1); return
	print("PASS: issue 1384 late fixes")
	quit(0)
