# Issue 4049, Package 4A. Run with --headless --path godot --script res://campaign/test/pkg4a_4049_check.gd
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const View := preload("res://campaign/campaign_view.gd")
const API := preload("res://rules/battle_api.gd")
const PAIRS := {"ram": "rook", "lancer": "star", "hive": "hunger", "storm": "storm", "bulwark": "iron", "admiral": "ember"}
const RETIRED := ["ledger", "logbook", "salvage"]
var api := API.new()
var passed := 0
var failed := 0
var completed := 0


func _initialize() -> void:
	GUARD.arm(self, "pkg4a_4049_check", 180.0)
	_run.call_deferred()


func check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		printerr("FAIL  " + label)


func _fresh(id := "vex", seed_val := 4049) -> Campaign:
	var c := Campaign.new()
	check(c.load_tables() == "", "campaign tables load")
	c.persist_on = false
	c.fixed_clock = true
	c.rng.rnd_seed(seed_val)
	c.META = c.migrateMeta(c.defaultMeta())
	c.META.admirals[id] = true
	c.newRun(id, c.ADMIRALS[id]["fac"], {})
	return c


func _aspects() -> void:
	for aspect in PAIRS:
		var c := _fresh()
		var core = PAIRS[aspect]
		var patrons: Array = c.PATRONS.keys().filter(func(p): return p != core).slice(0, 4)
		c.RUN.patrons = patrons
		c.RUN.giftBoon = c.BOONS.keys().filter(func(id): return c.BOONS[id].get("p") == patrons[3])[0]
		var gift = patrons[3]
		var displaced = patrons[2]
		var marker = c.RUN.map.cols[1][0]
		marker.rw = {"k": "boon", "p": displaced, "min": 1}
		c.ACT_pickAspect(aspect)
		check(c.RUN.aspect == aspect and patrons.size() == 4 and patrons.has(gift) and patrons.has(core) and not patrons.has(displaced), aspect + " pairs without losing the opening gift")
		check(marker.rw == {"k": "boon", "p": core, "min": 1}, aspect + " redirects the displaced rare signal")
		check(c.RUN.map.cols[0][0].rw.p == core and c.SAVED_RUN.patrons.has(core), aspect + " starts on Jump 1 and survives Continue")
		var before: Array = patrons.duplicate()
		c._pair_aspect(aspect)
		check(patrons == before, "matching Core is never duplicated")
	completed += 1


func _offers() -> void:
	var c := _fresh()
	c.RUN.patrons = PAIRS.values()
	c.RUN.fleet.append(c.newShip("reliquary"))
	for core in PAIRS.values():
		c.RUN.boons = []
		var own := c.boonOfferPool(core).filter(func(id): return c.BOONS[id].p == core)
		check(own.size() >= 2, core + " fixture has a choice")
		for i in 16:
			var row := c.rollBoonOffer(core, i % 2)
			check(row.size() == 3 and own.has(row[0].id) and own.has(row[1].id) and row[0].id != row[1].id, core + " keeps the first two slots")
		for id in own.slice(1): c.RUN.boons.append({"id": id, "r": 0})
		var last := c.rollBoonOffer(core, 0)
		check(last.size() == 3 and last[0].id == own[0], core + " offers its last card")
		c.RUN.boons.append(last[0])
		var rest := c.rollBoonOffer(core, 0)
		check(rest.size() == 3 and rest.all(func(o): return not own.has(o.id)), core + " fills exhausted slots")
	c.RUN.boons = [{"id": "i_brace", "r": 0}, {"id": "s_regen", "r": 0}]
	var rw := {"k": "boon", "p": "iron", "min": 1}
	var stream := c.rng.rng_s
	var hint := View.core_hint(c, rw)
	check("1 more" in hint and c.PATRONS.iron.short in hint and c.BOONS.d_bastion.n in hint and stream == c.rng.rng_s, "actual duo and legendary progress without a random draw")
	check(c.legendaryFor("iron", 1) == null and View.core_hint(c, {"k": "mod"}) == "", "no premature legendary or unrelated hint")
	c.RUN.boons.append({"id": "i_plate", "r": 0})
	check("Legendary available" in View.core_hint(c, rw) and c.legendaryFor("iron", 0) == null, "rare signal unlock")
	var specials := {}
	for i in 40:
		var row := c.rollBoonOffer("iron", 1)
		specials[row[2].id] = true
		check(c.BOONS[row[0].id].p == "iron" and c.BOONS[row[1].id].p == "iron", "special does not take a speaker slot")
	check(specials.has("L_iron") and specials.has("d_bastion"), "both special types still roll")
	c = _fresh("maren")
	c.RUN.fleet = [c.newShip("h_picket")]
	c.RUN.flagUid = c.RUN.fleet[0].uid
	c.RUN.patrons = PAIRS.values()
	c.RUN.boons = [{"id": "r_mom", "r": 0}, {"id": "r_burn", "r": 0}, {"id": "i_plate", "r": 0}]
	for id in ["r_prow", "r_shock", "L_rook", "d_jugg"]:
		check(not c.boonUseful(id, c.fleetKit()) and not c.boonOfferCan("rook", 1).has(id), "dead ram card omitted " + id)
	c.ACT_pickAspect("ram")
	check(c.boonOfferCan("rook", 1).has("r_prow") and c.legendaryFor("rook", 1) == "L_rook", "Ramming Rig activates the ram kit")
	completed += 1


func _chorus() -> void:
	var R = api.R
	var mutations := {"iron": "+10%", "storm": "+6 evasion", "hunger": "25%", "star": "+8 aim", "rook": "40%", "ember": "+8%"}
	var distinct := []
	for core in mutations:
		var c := _fresh("matriarch")
		c.RUN.sector = 3
		var pod := c.newShip("b_brood")
		var other := c.newShip("harrow")
		var unmutated := c.derive(other)
		check(c.applyEatCore(core) and not c.applyEatCore(core), core + " can be eaten only once")
		R.RUN = c.RUN
		var fx = c.TB.CORE_EAT_FX[core]
		var d := c.derive(pod)
		check(not distinct.has(fx) and R.TB.CORE_EAT_FX[core] == fx and mutations[core] in c.coreMutationText(core), core + " has its own labelled mutation")
		distinct.append(fx)
		check(d == R.derive(pod) and fx.keys().all(func(k): return d.fx.get(k, 0) >= fx[k]), core + " campaign and battle match on every stat")
		check(unmutated == c.derive(other), core + " does not mutate a captured foreign hull")
	var c := _fresh("matriarch")
	c.RUN.giftBoon = "i_plate"
	c.META.favour.storm = 99
	check(not c.applyEatCore("iron") and not c.applyEatCore("storm"), "gifted and synced Cores stay protected")
	var h = c.HULLS
	check(h.b_razor.ab == "overburn" and h.b_drone.ab == "frenzy" and h.b_razor.w == [["tendril", "T"], ["bioplasma", "F"]], "Bladeback charges on its fitted hardpoints")
	for id in ["b_razor_s", "b_razor_e"]:
		check(h[id].ab != h.b_razor.ab and h[id].w != h.b_razor.w, "variant stays distinct " + id)
	c.RUN.sector = 3
	c.RUN.cpCap = 10
	c.RUN.bio = 1500
	c.RUN.fleet = [c.newShip("b_brood")]
	c.RUN.flagUid = c.RUN.fleet[0].uid
	var yard: Dictionary
	for i in 24:
		c.rng.rnd_seed(i + 1)
		c.RUN.map = c.genSector(3)
		var yards: Array = c.RUN.map.cols[-2].filter(func(n): return n.type == "shipyard")
		check(not yards.is_empty(), "late Growth Cradle on seed " + str(i + 1))
		if yards.is_empty(): continue
		yard = yards[0]
		check(c.shipyardStock(yard).hulls.has("b_brood"), "carrier stocked at two pods' capacity")
	c.shipyardScreen(yard)
	c.ACT_buyHull("b_brood")
	check(c.fleetCP() == 10 and c.RUN.fleet.size() == 2 and c.RUN.bio < 1500, "a second pod can be bought for biomass at the cap")
	completed += 1


func _doctrines() -> void:
	var signatures := {"ashgrove": "sqHp", "reyes": "guardAura", "mott": "sqIgnite", "matriarch": "feast",
		"aelith": "ionPlus", "mending": "huntPct", "nekhet": "lineGuard", "thale": "relayCover", "maren": "stillPct", "khepra": "riposte"}
	var R = api.R
	for id in signatures:
		var c := _fresh(id)
		var key = signatures[id]
		var base = c.ADMIRALS[id].fx
		var plus = c.MASTERY_I_FX[id]
		check(base == R.TB.ADMIRALS[id].fx and plus == R.TB.MASTERY_I_FX[id] and plus[key] > base[key], id + " improves its own signature")
		R.RUN = c.RUN
		var ship = c.RUN.fleet[0]
		check(c.derive(ship).fx[key] == base[key] and R.derive(ship).fx[key] == base[key], id + " base doctrine applied")
		c.RUN.lineage = {"id": id, "capstone": 0, "mastery": 1, "picks": []}
		check(c.derive(ship).fx[key] == plus[key] and R.derive(ship).fx[key] == plus[key], id + " Mastery I replaces the base value")
	completed += 1


func _salvage() -> void:
	var c := _fresh()
	var pool := c.relicPool()
	check(pool.has("ledger2") and RETIRED.all(func(id): return c.RELICS.has(id) and not pool.has(id)), "retired relics kept for saves and Black Fleet Ledger still drops")
	c.RUN.relics = RETIRED.duplicate()
	var legacy := c.runFx()
	check(legacy.credPct == 0.25 and legacy.xpPct == 0.3 and legacy.salvage == 1, "existing economic relics still pay")
	c.RUN.relics = c.RELICS.keys().filter(func(id): return id != "ledger2" and not RETIRED.has(id))
	check(c.randomRelic() == "ledger2" and c.lateStock({"col": 4}).relics == ["ledger2"], "late shop and random pool share exclusions")
	for kind in ["elite", "boss"]:
		var cfg := {"kind": kind, "col": 4}
		c.rewardFlow({"cfg": cfg, "kills": 1, "rounds": 3, "lost": [], "xp": [], "wrecks": []})
		check(c.W.relicChoice == ["ledger2"], kind + " never pads an exhausted offer with retired pieces")
	completed += 1


func _battle_triggers() -> void:
	api.new_battle_scenario({"seed": 7, "admiral": "thale", "fac_player": "voidsworn", "fleet": ["penitent", "harrow"],
		"fac": "hegemony", "enemies": ["h_dominion"], "obj": "rout", "shape": "open", "map": "open",
		"dep": "line", "kind": "battle", "sector": 1, "relics": ["compass", "lattice", "armourweave", "coils"]})
	var R = api.R
	var ships: Array = R.B.units.filter(func(u): return u.side == "player")
	var target = R.B.units.filter(func(u): return u.side == "enemy")[0]
	var u = ships[0]
	var ally = ships[1]
	u.q = 5; u.r = 5; ally.q = 5; ally.r = 6; target.q = 8; target.r = 5
	check(R._guard_raw(u) == 0.85, "Armourweave protects adjacent ships")
	ally.r = 7
	check(R._guard_raw(u) == 1.0, "Armourweave switches off when separated")
	u.hexMoved = 3
	var gun = target.weapons[0]
	var moving = R._hitChance_raw(target, gun, u)
	u.fx.erase("burnEv")
	check(is_equal_approx(R._hitChance_raw(target, gun, u) - moving, 12.0), "Compass removes twelve aim at three hexes")
	u.shp = 1
	R.giveOrder(u, "brace")
	check(u.shp == u.shMax and ally.get("relayBy", {}).get("v") == 0.25, "Brace refills Lattice and Thale covers a nearby ally")
	target.shp = 1
	R.syncShields(target)
	var result := {"shield": 0, "hull": 0, "crits": 0, "hits": 0, "misses": 0, "sys": null}
	R.landVolley(ally, ally.weapons[0], target, {"quad": 0, "shBefore": 1, "shots": [true], "called": null, "res": result})
	check(R.events.any(func(event): return event.get("shield_short") == true and event.hull == 12), "Coils deals twelve extra hull on the actual shield break")
	R.B.nem = {"weak": ["ion", "flank"], "revealed": ["flank"], "fac": "corsair"}
	R.nemTrip("ion")
	R.nemTrip("ion")
	check(R.B.nemFound == ["ion"] and not R.B.has("nemExploited"), "repeat discoveries cannot pay a known weakness")
	R.nemTrip("flank")
	check(R.B.get("nemExploited") == "flank", "battle records the known weakness used")
	completed += 1


func _hunter() -> void:
	var c := _fresh()
	c.RUN.merge({"nemAssign": ["corsair", "hegemony", "corsair"], "nems": {"corsair": c.newNemesis("corsair")}, "nem": null}, true)
	var prev = c.nemActive()
	prev.seen = {"ion": 10}
	c._advance_sector()
	var lesson := " ".join(View.hunter_lesson(c, c.modal_d.data))
	check("your ion fire" in lesson and c.nemAdaptName("shields", "corsair") in lesson and c.nemAdaptDesc("shields", "corsair") in lesson, "transition explains the observed tactic and its counter")
	for exploited in [false, true]:
		c = _fresh("vex", 1)
		c.mapScreen()
		c.RUN.patrons = ["iron", "storm", "rook", "star"]
		c.META.favour = {"iron": 12, "storm": 3, "star": 1}
		var n = c.findNode("4-0")
		n.rw = {"k": "boon", "p": "storm"}
		var hunter = c.nemActive()
		hunter.weak = ["flank"]
		hunter.revealed = ["flank"]
		c.RUN.curNode = n.id; c.RUN.pos = n.id
		c._enter_battle_node(n)
		check(c.B.cfg.has("nemesis"), "fixture starts a Hunter fight")
		if exploited: c.B.nemExploited = "flank"
		c.finishBattle("win")
		check(c.RUN.reward.get("bonusCore") == ("iron" if exploited else null), "only a known weakness used during victory earns the best Core")
		if not exploited: continue
		check("Bonus protocol" in " ".join(c.RUN.reward.victory.get("weaknessConfirmed", [])), "win receipt explains the bonus")
		c.ACT_rewardNext()
		check(c.modal_d.data.get("patron") == "storm", "ordinary node reward first")
		c.ACT_takeBoon("0")
		check(c.modal_d.data.get("hunter") == true and c.modal_d.data.get("patron") == "iron" and not c.RUN.reward.has("bonusCore"), "one extra offer from strongest active sync")
		var cards = c.W.boonOffer
		var copy := _fresh()
		copy.load_save_text(c.save_text())
		copy.RUN = copy.SAVED_RUN
		var resumed := copy.resumeReward()
		# Save JSON reads whole-number rarities back as floats.
		var frozen := func(o): return "%s:%d" % [o.id, int(o.r)]
		check(resumed and copy.W.boonOffer.map(frozen) == cards.map(frozen) and copy.modal_d.data.get("hunter") == true, "Continue keeps exactly the same bonus offer")
		copy.ACT_takeBoon("0")
		check(copy.RUN.boons.size() == 2 and copy.RUN.reward.stage == "relic", "both picks survive and normal salvage follows once")
	c = _fresh()
	c.RUN.sector = 3
	c.RUN.map = c.genSector(3)
	var boss = c.RUN.map.cols[-1][0]
	c.RUN.curNode = boss.id
	c.rewardFlow({"cfg": {"kind": "boss", "node": boss.id, "nemesis": c.nemBattleCfg()}, "nemExploited": "flank", "kills": 1, "rounds": 4})
	check(c.modal_d.data.get("hunter") == true and c.saneRun(c.SAVED_RUN), "final fight also checkpoints the bonus")
	c.ACT_takeBoon("0")
	check(c.modal_d.data.get("finale") == true and c.saneRun(c.SAVED_RUN), "the final offer returns to the single victory payout")
	completed += 1


func _run() -> void:
	check(api.load_rules() == "", "rules tables load")
	_aspects()
	_offers()
	_chorus()
	_doctrines()
	_salvage()
	_battle_triggers()
	_hunter()
	check(completed == 7, "all seven groups completed without script errors")
	print("pkg4a_4049_check: %s (%d passed, %d failed)" % ["PASS" if failed == 0 else "FAIL", passed, failed])
	quit(0 if failed == 0 else 1)
