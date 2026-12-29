# Issue 4049, Package 4A. Run with --headless --path godot --script res://campaign/test/pkg4a_4049_check.gd
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const View := preload("res://campaign/campaign_view.gd")
const API := preload("res://rules/battle_api.gd")
const Persona := preload("res://rules/sim/sim_personas.gd")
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
		var held = patrons[2]
		c.RUN.boons = [{"id": c.BOONS.keys().filter(func(id): return c.BOONS[id].get("p") == held)[0], "r": 0}]
		var displaced = patrons[1]
		var marker = c.RUN.map.cols[1][0]
		marker.rw = {"k": "boon", "p": displaced, "min": 1}
		var before_rng := c.rng.rng_s
		var saved_map: Dictionary = c.RUN.map.duplicate(true)
		check(c.pairAspectCore(aspect) == displaced and before_rng == c.rng.rng_s and patrons.has(held), aspect + " protects held protocols without a draw")
		# Repeat through the action, which also rolls the normal sector story.
		patrons[1] = displaced
		c.RUN.map = saved_map
		marker = c.RUN.map.cols[1][0]
		c.ACT_pickAspect(aspect)
		check(c.RUN.aspect == aspect and patrons.size() == 4 and patrons.has(gift) and patrons.has(core) and not patrons.has(displaced), aspect + " pairs without losing the opening gift")
		check(marker.rw == {"k": "boon", "p": core, "min": 1}, aspect + " redirects the displaced rare signal")
		check(c.SAVED_RUN.patrons.has(core), aspect + " paired Core survives Continue")
		var before: Array = patrons.duplicate()
		c.pairAspectCore(aspect)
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
	var stop = c.RUN.map.cols[0][0]
	stop.rw = rw
	var before := var_to_bytes([c.RUN, c.SAVED_RUN, c.META])
	var hint := View.core_hint(c, rw)
	var card := View.stop(c, stop)
	var notes := View.sector_notes(c)
	check("Linked protocol live: " in hint and card.get("core_hint") == hint and notes.cores.any(func(p): return p.hint == hint), "map card and key show the same live Linked protocol")
	check(before == var_to_bytes([c.RUN, c.SAVED_RUN, c.META]) and stream == c.rng.rng_s, "lane hints leave run, save, profile and random stream untouched")
	check("1 more" in hint and c.PATRONS.iron.short in hint and c.BOONS.d_bastion.n in hint and stream == c.rng.rng_s, "actual duo and legendary progress without a random draw")
	check(c.legendaryFor("iron", 1) == null and View.core_hint(c, {"k": "mod"}) == "", "no premature legendary or unrelated hint")
	c.RUN.boons.append({"id": "i_plate", "r": 0})
	check("Legendary live: " in View.core_hint(c, rw) and c.legendaryFor("iron", 0) == null, "rare signal unlock")
	var specials := {}
	for i in 40:
		var row := c.rollBoonOffer("iron", 1)
		specials[row[2].id] = true
		check(row.all(func(o): return o.r >= 1), "rare floor covers linked protocols too")
		check(c.BOONS[row[0].id].p == "iron" and c.BOONS[row[1].id].p == "iron", "special does not take a speaker slot")
	check(specials.has("L_iron") and specials.has("d_bastion"), "both special types still roll")
	var held: Array = c.RUN.boons.duplicate(true)
	c.RUN.boons = held.filter(func(b): return b.id != "s_regen")
	var iron := c.boonOfferPool("iron").filter(func(id): return c.BOONS[id].p == "iron")
	for id in iron.slice(2): c.RUN.boons.append({"id": id, "r": 0})
	check(c.boonOfferCan("iron", 1) == [iron[0], iron[1], "L_iron"], "two speaker cards and a guaranteed legendary leave no paid reroll")
	c.RUN.boons = held
	c.RUN.eatenCore = "iron"
	check(View.core_hint(c, rw).is_empty(), "eaten Core shows no lane")
	c.RUN.eatenCore = null
	for id in c.boonOfferPool("iron").slice(1): c.RUN.boons.append({"id": id, "r": 0})
	var last_card: String = c.boonOfferPool("iron")[0]
	var short := c.rollBoonOffer("iron", 0)
	check(short.size() == 2 and short[0].id == last_card and c.boonOfferDuos("iron").has(short[1].id), "a Duo follows the last ordinary card")
	check("Linked protocol live: " in View.core_hint(c, rw), "the last Linked protocol is visible on the map")
	c.RUN.boons.append(short[0])
	for id in c.boonOfferDuos("iron"): c.RUN.boons.append({"id": id, "r": 0})
	check(c.boonOfferCan("iron", 1) == ["L_iron"] and "Legendary live: " in View.core_hint(c, rw), "map and reroll agree when only the legendary remains")
	check(c.rollBoonOffer("iron", 1) == [{"id": "L_iron", "r": 3}] and c.rollBoonOffer("iron", 0).is_empty(), "the final legendary still needs a rare signal")
	c = _fresh("maren")
	c.RUN.fleet = [c.newShip("h_picket")]
	c.RUN.flagUid = c.RUN.fleet[0].uid
	c.RUN.patrons = PAIRS.values()
	c.RUN.boons = [{"id": "r_mom", "r": 0}, {"id": "r_burn", "r": 0}, {"id": "i_plate", "r": 0}]
	for id in ["r_prow", "r_shock", "L_rook", "d_jugg"]:
		check(not c.boonUseful(id, c.fleetKit()) and not c.boonOfferCan("rook", 1).has(id), "dead ram card omitted " + id)
	c.RUN.relics = ["ram"]
	check(c.boonOfferCan("rook", 1).has("d_jugg"), "the Iron Ram Charter activates ram Duos")
	c.RUN.relics = []
	c.RUN.boons.append({"id": "r_prow", "r": 0})
	check(c.boonOfferPool("rook").has("r_shock"), "a ram bonus activates the ram kit")
	c.RUN.boons.pop_back()
	c.RUN.boons.append({"id": "r_shock", "r": 0})
	check(c.boonOfferPool("rook").has("r_prow"), "ram splash is a ram bonus on a legacy fleet")
	c.RUN.boons.pop_back()
	c.ACT_pickAspect("ram")
	check(c.boonOfferCan("rook", 1).has("r_prow") and c.legendaryFor("rook", 1) == "L_rook", "Ramming Rig activates the ram kit")
	completed += 1


func _chorus() -> void:
	var R = api.R
	var mutations := {"iron": "+10%", "storm": "+6 evasion", "hunger": "25%", "star": "+8 aim", "rook": "35%", "ember": "+8%"}
	var distinct := []
	for core in mutations:
		var c := _fresh("matriarch")
		c.RUN.sector = 3
		var other := c.newShip("harrow")
		var unmutated := c.derive(other)
		check(c.applyEatCore(core) and not c.applyEatCore(core), core + " can be eaten only once")
		R.RUN = c.RUN
		var row = c.TB.CORE_EAT_FX[core]
		check(not distinct.has(row.fx) and R.TB.CORE_EAT_FX[core] == row and mutations[core] in c.coreEatText(core), core + " has its own labelled mutation")
		distinct.append(row.fx)
		for tpl in c.HULLS:
			if c.factionOfTpl(tpl) != "chorus": continue
			var ship := c.newShip(tpl)
			var d := c.derive(ship)
			check(d == R.derive(ship) and row.fx.keys().all(func(k): return d.fx.get(k, 0) >= row.fx[k]), core + " campaign and battle match on " + tpl)
		check(unmutated == c.derive(other), core + " does not mutate a captured foreign hull")
	var c := _fresh("matriarch")
	c.RUN.giftBoon = "i_plate"
	c.META.favour.storm = 99
	check(not c.applyEatCore("iron") and not c.applyEatCore("storm"), "gifted and synced Cores stay protected")
	var h = c.HULLS
	var legacy := c.newShip("b_razor")
	c.RUN.eatenCore = "unknown_legacy"
	R.RUN = c.RUN
	check(c.derive(legacy) == R.derive(legacy) and c.derive(legacy).maxHp == c.jsround(h.b_razor.hp * 1.1), "an unknown Core keeps legacy growth in both derives")
	c.RUN.eatenCore = null
	check(h.b_razor.tn == 3 and h.b_razor.ar == 0.25, "Bladeback has three turns and a quarter armor")
	check(h.b_razor.ab == "frenzy" and h.b_drone.ab == "frenzy" and h.b_razor.cp == 3 and h.b_drone.cp == 1, "both Chorus hulls carry Frenzy")
	check(h.b_razor.w == [["tendril", "T"], ["tendril", "F"], ["bioplasma", "F"]] and h.b_razor == R.TB.HULLS.b_razor, "Bladeback has two tendrils and forward spine volley in both ports")
	for id in ["b_razor_s", "b_razor_e"]:
		var variant = c.HULL_VARIANTS[id]
		var expected: Dictionary = h.b_razor.duplicate(true)
		expected.merge(variant.mod, true)
		expected.merge({"n": variant.n, "w": variant.w, "variant": id, "base": variant.base}, true)
		check(h[id] == expected and h[id] == R.TB.HULLS[id] and h[id].w != h.b_razor.w, id + " inherits all unmodified Bladeback stats")
	c.RUN.sector = 3
	c.RUN.cpCap = 10
	c.RUN.bio = 1500
	c.RUN.fleet = [c.newShip("b_brood")]
	c.RUN.flagUid = c.RUN.fleet[0].uid
	var stream := c.rng.rng_s
	c.RUN.cpCap = 9
	var low := c.shipyardStock({"col": 5})
	var after := c.rng.rng_s
	c.rng.rng_s = stream
	c.RUN.cpCap = 10
	var high := c.shipyardStock({"col": 5})
	check(not low.hulls.has("b_brood") and high.hulls.count("b_brood") == 1 and low.mods == high.mods and c.rng.rng_s == after, "stocking the second pod at ten CP costs no draws")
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


func _shipyards() -> void:
	# Issue 4076. Shop prices are baked into each hull. Protect prize values separately.
	var c := _fresh("razormaw")
	for id in ["b_drone", "b_spitter", "b_razor", "b_brood", "d_scythe", "d_jackal", "d_harvester", "d_totality"]:
		var h = c.HULLS[id]
		var price = c.jsround(h.val * c.TB.SHOP_DISCOUNT[h.fac] / 5.0) * 5
		check(h.cost == price and api.R.TB.HULLS[id].cost == price, id + " shop price agrees across both tables")
		for tpl in c.HULL_VARIANTS:
			if c.HULL_VARIANTS[tpl].base == id:
				check(c.HULLS[tpl].cost == price and api.R.TB.HULLS[tpl].cost == price, tpl + " inherits its hull price")
	check(c.shipValue("b_drone") == 45 and c.HULLS.b_drone.cost == 65, "drone shop increase leaves prizes alone")
	check(c.TB.BIO_KILL == {"per": 8.0, "cap": 40.0}, "the first five kills pay full biomass")
	for id in ["anuket", "khepra"]:
		c = _fresh(id)
		c.RUN.map.cond = null
		check(c.fleetCP() == 7 and c.commandCap() == 10, id + " has three command points free at launch")
		check(c.RUN.fleet.size() == (5 if id == "anuket" else 4), id + " brings the intended escort")
		check(c.shipValue("d_jackal") == 225 and c.HULLS.d_jackal.cost == 180 and c.coreCost("d_jackal") == 34,
			"Flare keeps its prize value and costs less to buy or restore")
	completed += 1


func _doctrines() -> void:
	const TUNED := {
		"razormaw": {"rearPct": 0.16},
		"mending": {"hullRegen": 1.0, "huntPct": 0.08},
		"grax": {"speed": 1.0, "dmgPct": 0.08},
		"vorn": {"aim": 10.0, "crit": 10.0, "dmgPct": 0.10, "shPct": 0.10},
		"maren": {"lineEv": 8.0, "lineGuard": 0.12, "dmgPct": 0.10},
		"mott": {"hangar": 1.0, "sqIgnite": 0.25, "sqPct": 0.20, "dmgPct": 0.05},
		"mirelle": {"shPct": 0.20, "regenPct": 0.25, "dmgPct": 0.10},
		"khepra": {"bracePlus": 0.15, "riposte": 28.0, "hpPct": 0.15, "dmgPct": 0.10},
		"reyes": {"hangar": 1.0, "guardAura": 0.12, "sqPct": 0.25, "shPct": 0.10},
	}
	var signatures := {"vorn": "aim", "grax": "dmgPct", "razormaw": "rearPct", "mirelle": "shPct",
		"ashgrove": "sqHp", "reyes": "guardAura", "mott": "sqIgnite", "matriarch": "feast",
		"aelith": "ionPlus", "mending": "huntPct", "nekhet": "lineGuard", "thale": "bracePlus", "maren": "lineGuard", "khepra": "riposte"}
	var R = api.R
	var c0 := _fresh()
	for mastered in [false, true]:
		var seen := []
		for id in c0.ADMIRALS:
			var fx = c0.MASTERY_I_FX[id] if mastered else c0.ADMIRALS[id].fx
			check(not seen.has(fx), id + " has a distinct doctrine at mastery " + str(int(mastered)))
			seen.append(fx)
		check(seen.size() == 24, "all admirals covered")
	check(c0.ADMIRALS.ashgrove.fx.sqHp == 0.25 and c0.MASTERY_I_FX.ashgrove.sqHp == 0.30, "Ashgrove wing hull, base and Mastery I")
	check(c0.ADMIRALS.ashgrove.fx.sqPct == 0.40 and c0.MASTERY_I_FX.ashgrove.sqPct == 0.45 and c0.MASTERY_I_FX.ashgrove.spareWings == 2, "Ashgrove wing damage and Mastery I reserves")
	check(c0.ADMIRALS.matriarch.fx == {"hangar": 1.0, "sqPct": 0.15, "feast": 0.06} and c0.MASTERY_I_FX.matriarch == {"hangar": 1.0, "sqPct": 0.20, "feast": 0.08}, "Matriarch wings gain damage and feed their pod")
	check(["turtle", "capital"].all(func(p): return Persona.new(p, 4076, false).build_bonus(c0.ADMIRALS.mending.fx) == 20),
		"turtle and capital sim pilots still read flat Mending regrowth as defensive")
	for id in signatures:
		var c := _fresh(id)
		var key = signatures[id]
		var base = c.ADMIRALS[id].fx
		var plus = c.MASTERY_I_FX[id]
		if TUNED.has(id):
			check(base == TUNED[id], id + " has the tuned doctrine")
			check(base.keys().all(func(k): return plus.get(k, 0) >= base[k]), id + " keeps every bonus at Mastery I")
		check(base == R.TB.ADMIRALS[id].fx and plus == R.TB.MASTERY_I_FX[id] and plus[key] > base[key], id + " improves its own signature")
		R.RUN = c.RUN
		var ship = c.RUN.fleet[0]
		check(c.derive(ship).fx[key] == base[key] and R.derive(ship).fx[key] == base[key], id + " base doctrine applied")
		if id in ["razormaw", "mending"]:
			var drone = c.RUN.fleet.back()
			check(drone.tpl == "b_drone" and drone.mk == 1, id + " starts with a Mk I drone")
			for port in [c, R]:
				var stats = port.derive(drone)
				check(stats.turns == c.HULLS.b_drone.tn, id + " keeps the drone's normal turns")
				if id == "mending":
					check(stats.hullRegen == c.HULLS.b_drone.regen + 1, "Mending adds one point even on a Mk I drone")
			check(plus == ({"rearPct": 0.20} if id == "razormaw" else {"hullRegen": 1.0, "huntPct": 0.10}), id + " Mastery I scales damage and keeps flat regrowth")
		c.RUN.lineage = {"id": id, "capstone": 0, "mastery": 1, "picks": []}
		check(c.derive(ship).fx[key] == plus[key] and R.derive(ship).fx[key] == plus[key], id + " Mastery I replaces the base value")
	completed += 1


func _salvage() -> void:
	var c := _fresh()
	var stacked := [c.RELICS.lattice.fx, c.MODULES.spill.fx]
	check(c.sumFx(stacked).spill == 0.45 and api.R.sumFx(stacked).spill == 0.45, "Lattice and Bleed-Off Capacitor share the spill cap")
	var founder := _fresh()
	founder.META.unlocked.founder = true
	# Vex starts with shields and active abilities but no carrier or ram part.
	# Removing the Charter leaves 19 pieces. Seed 19 used to draw the Charter.
	for roll in [[21, "spare"], [19, "ledger2"], [2, "lattice"], [22, "martyr"], [9, "lastlight"], [4, "coolant"]]:
		founder.seed_rng(roll[0])
		founder.newRun("vex", "sunward", {}, false)
		check(founder.RUN.relics == [roll[1]], "Vex cache seed %d gives %s, got %s" % [roll[0], roll[1], founder.RUN.relics])
	founder.META.admirals.ashgrove = true
	founder.seed_rng(9)
	founder.newRun("ashgrove", "sunward", {}, false)
	check(founder.RUN.relics == ["spotter"], "Ashgrove's starting carrier can draw Spotter")
	founder.RUN.fleet = []
	founder.RUN.relics = []
	for fac in founder.RUN_FACTIONS:
		founder.RUN.fac = fac
		check(founder.relicPool().has("ram") == founder.TB.RAM_FAC.has(fac), fac + " empty fleet keeps faction ram eligibility")
	var pool := c.relicPool()
	check(pool.has("ledger2") and RETIRED.all(func(id): return c.RELICS.has(id) and not pool.has(id)), "retired relics kept for saves and Black Fleet Ledger still drops")
	c.RUN.relics = RETIRED.duplicate()
	var legacy := c.runFx()
	check(legacy.credPct == 0.25 and legacy.xpPct == 0.3 and legacy.salvage == 1, "existing economic relics still pay")
	c.RUN.relics = c.RELICS.keys().filter(func(id): return id != "ledger2" and not RETIRED.has(id))
	check(c.randomRelic() == "ledger2" and c.lateStock({"col": 4}).relics.is_empty(), "Black Fleet Ledger still drops but stays out of the late shop")
	for kind in ["elite", "boss"]:
		var cfg := {"kind": kind, "col": 4}
		c.rewardFlow({"cfg": cfg, "kills": 1, "rounds": 3, "lost": [], "xp": [], "wrecks": []})
		check(c.W.relicChoice == ["ledger2"], kind + " never pads an exhausted offer with retired pieces")
	completed += 1


func _battle_triggers() -> void:
	api.new_battle_scenario({"seed": 7, "admiral": "thale", "fac_player": "sunward", "fleet": ["penitent", "harrow"],
		"fac": "meridian", "enemies": ["h_dominion"], "obj": "rout", "shape": "open", "map": "open",
		"dep": "line", "kind": "battle", "sector": 1, "relics": ["compass", "lattice", "armourweave", "coils"]})
	var R = api.R
	var ships: Array = R.B.units.filter(func(u): return u.side == "player")
	var target = R.B.units.filter(func(u): return u.side == "enemy")[0]
	var u = ships[0]
	var ally = ships[1]
	u.q = 5; u.r = 5; ally.q = 5; ally.r = 6; target.q = 8; target.r = 5
	check(u.fx.momCrit == 10 and u.fx.critMul == 0.3 and u.fx.spill == 0.25, "tactical relics reach the battle fleet")
	var gun = u.weapons[0]
	var normal: float = R.dmgMult(u, gun, target, false)
	u.shp = 1
	R.syncShields(u)
	R.applyHit(target, target.weapons[0], u, 10, 0)
	check(u.get("spillReady") == 1 and R.dmgMult(u, gun, target, false) > normal, "Lattice arms on shield break and strengthens the next attack")
	R.giveOrder(u, "brace")
	check(is_equal_approx(R.braceMul(u), 0.4), "Thale and Armourweave each improve Brace by ten points")
	# Force a roll in the ten-point band where moving three hexes changes a hit to a critical.
	target.shp = 0
	target.armor = 0
	R.syncShields(target)
	var seed_state = R.rng.rng_s
	var roll: float = R.rnd() * 100
	ally.crit = roll - 5
	var plain := {"k": "battery", "arc": "F", "n": "Test gun", "dmg": 10}
	ally.hexMoved = 2
	R.rng.rng_s = seed_state
	var before = R.applyHit(ally, plain, target, 10, 0)
	ally.hexMoved = 3
	R.rng.rng_s = seed_state
	var after = R.applyHit(ally, plain, target, 10, 0)
	check(not before.crit and before.hull == 10 and after.crit and after.hull == 18, "Compass triggers at three hexes and Coils lift the critical to 1.8 times")
	# Hold the ships and their positions fixed while isolating each doctrine.
	var doctrines = R.TB.ADMIRALS
	ally.fx = doctrines.reyes.fx
	u.fx = {}
	check(is_equal_approx(R._guard_raw(u), 0.88), "Reyes protects an adjacent ship")
	ally.fx = {}
	u.fx = doctrines.nekhet.fx
	check(is_equal_approx(R._guard_raw(u), 0.9), "Nekhet protects a ship in formation")
	u.fx = doctrines.maren.fx
	check(is_equal_approx(R._guard_raw(u), 0.88), "Maren reduces hull damage by 12% in formation")
	var accuracy = R._hitChance_raw(target, target.weapons[0], u)
	ally.r = 9
	check(is_equal_approx(R._hitChance_raw(target, target.weapons[0], u), accuracy + 8), "Maren evades in formation")
	u.hexMoved = 0
	var steady = R.dmgMult(u, plain, target, false)
	u.hexMoved = 1
	check(is_equal_approx(R._guard_raw(u), 1.0) and is_equal_approx(steady, R.dmgMult(u, plain, target, false)) and u.fx.dmgPct == 0.10,
		"Maren keeps 10% weapon damage after moving out of formation and loses the guard")
	u.fx = doctrines.razormaw.fx
	var flank = R.dmgMult(u, plain, target, true) - R.dmgMult(u, plain, target, false)
	check(is_equal_approx(flank, plain.dmg * 0.16), "Red Wake rewards rear hits")
	u.fx = doctrines.mending.fx
	var healthy = R.dmgMult(u, gun, target, false)
	target.hp = floor(target.maxHp / 3)
	check(R.dmgMult(u, gun, target, false) > healthy, "Mending hunts wounded hulls")
	u.fx = doctrines.khepra.fx
	var prior = target.hp
	R.landVolley(target, target.weapons[0], u, {"quad": 0, "shBefore": 0, "shots": [true], "called": null,
		"res": {"shield": 0, "hull": 0, "crits": 0, "hits": 0, "misses": 0, "sys": null}})
	check(target.hp == prior - 28, "Khepra returns fire while braced")
	R.B.hunter = {"weak": ["slow", "ion", "flank"], "revealed": ["flank", "slow"], "fac": "hullbreakers"}
	R.hunterTrip("ion")
	R.hunterTrip("ion")
	check(R.B.hunterFound == ["ion"] and not R.B.has("hunterExploited"), "repeat discoveries cannot pay a known weakness")
	R.hunterTrip("slow")
	check(not R.B.has("hunterExploited"), "automatic round count cannot earn a bonus")
	R.hunterTrip("flank")
	check(R.B.get("hunterExploited") == "flank", "battle records the known weakness used")
	api.new_battle_scenario({"seed": 9, "admiral": "ashgrove", "fac_player": "sunward", "fleet": ["reliquary"],
		"fac": "meridian", "enemies": ["h_dominion"], "obj": "rout", "shape": "open", "map": "open",
		"dep": "line", "kind": "battle", "sector": 1})
	var carrier = R.B.units.filter(func(ship): return ship.side == "player" and not ship.get("isSq"))[0]
	var wing = R.B.units.filter(func(ship): return ship.side == "player" and ship.get("isSq"))[0]
	target = R.B.units.filter(func(ship): return ship.side == "enemy")[0]
	check(carrier.hangar == carrier.t.hangar + 1 and R.wingSpare(carrier) == carrier.hangar + 1, "Ashgrove stocks both the added hangar and the extra spare")
	carrier.fx = doctrines.aelith.fx
	check(is_equal_approx(R.ionOf(wing, {}), 1.4), "Aelith adds ion to wing attacks")
	carrier.fx = doctrines.mott.fx
	target.shp = 0
	R.syncShields(target)
	for i in 40:
		R.applyHit(wing, wing.weapons[0], target, 2, 0)
		if target.st.get("fire", 0) > 0: break
	check(target.st.get("fire", 0) > 0, "Mott's wing hits can ignite a ship")
	carrier.fx = doctrines.matriarch.fx
	carrier.hp = 1
	var spares = carrier.spare
	R.killUnit(target, wing)
	check(carrier.hp > 1 and carrier.spare == spares + 1, "a Matriarch wing kill feeds its carrier and adds one replacement")
	completed += 1


func _hunter() -> void:
	var c := _fresh()
	var fallback := {"fac": "chorus", "g": "n", "adaptSeen": {"armor": [], "pd": ["battery"]}}
	for counter_id in ["armor", "pd"]:
		check("Adapted from its own way of war." in View.hunter_counter(c, fallback, counter_id), "a fallback counter credits the Hunter without inventing a tactic")
	c.RUN.merge({"hunterAssign": ["hullbreakers", "meridian", "hullbreakers"], "hunters": {"hullbreakers": c.newHunter("hullbreakers")}, "hunter": null}, true)
	var prev = c.hunterActive()
	prev.seen = {"ion": 10}
	c._advance_sector()
	var lesson := " ".join(View.hunter_lesson(c, c.modal_d.data))
	check("Learned from your fleet: your ion fire" in lesson and c.hunterAdaptName("shields", "hullbreakers") in lesson and c.hunterAdaptDesc("shields", "hullbreakers") in lesson, "transition explains the observed tactic and its counter")
	var returning := _fresh()
	returning.load_save_text(c.save_text())
	returning.RUN = returning.SAVED_RUN
	var counter := View.hunter_counter(returning, returning.RUN.hunters.hullbreakers, "shields")
	check("Learned from your fleet: your ion fire" in counter and not "lances" in counter, "Dossier retains only the observed tactic after Continue")
	c.RUN.hunterAssign[2] = "meridian"
	check(not View.hunter_lesson(c, c.modal_d.data).is_empty(), "a later draw cannot displace the living Hunter")
	c.hunterAfterBattle("win", true)
	check(View.hunter_lesson(c, c.modal_d.data).is_empty(), "an outgoing Hunter who cannot return promises no next encounter")
	c.RUN.patrons = ["iron", "rook", "star"]
	c.RUN.aspect = "ram"
	c.META.favour = {"iron": 5, "rook": 5, "star": 1, "storm": 22}
	check(c.strongestSyncedCore() == "rook", "an active Aspect Core breaks a sync tie")
	c.RUN.eatenCore = "rook"
	check(c.strongestSyncedCore() == "iron", "the spent and absent Cores cannot speak")
	for exploited in [false, true]:
		c = _fresh("vex", 1)
		c.mapScreen()
		c.RUN.patrons = ["iron", "storm", "rook", "star"]
		c.META.favour = {"iron": 12, "storm": 3, "star": 1}
		var n = c.findNode("4-0")
		n.rw = {"k": "boon", "p": "storm"}
		var hunter = c.hunterActive()
		hunter.weak = ["flank"]
		hunter.revealed = ["flank"]
		c.RUN.curNode = n.id; c.RUN.pos = n.id
		c._enter_battle_node(n)
		check(c.B.cfg.has("hunter"), "fixture starts a Hunter fight")
		if exploited: c.B.hunterExploited = "flank"
		c.finishBattle("win")
		check(c.RUN.reward.get("bonusBoon") == ("iron" if exploited else null), "only a known weakness used during victory earns the best Core")
		if not exploited: continue
		check("Bonus protocol" in " ".join(c.RUN.reward.victory.get("weaknessConfirmed", [])), "win receipt explains the bonus")
		var saved := _fresh()
		saved.load_save_text(c.save_text())
		saved.RUN = saved.SAVED_RUN
		check(saved.resumeReward() and saved.RUN.reward.get("bonusBoon") == "iron", "Continue keeps a pending bonus before the ordinary pick")
		c = saved
		c.ACT_rewardNext()
		check(c.modal_d.data.get("patron") == "storm", "ordinary node reward first")
		c.ACT_takeBoon("0")
		check(c.modal_d.data.get("hunter") == true and c.modal_d.data.get("patron") == "iron" and not c.RUN.reward.has("bonusBoon"), "one extra offer from strongest active sync")
		check(c.W.boonOffer.all(func(o): return o.r >= 1), "the whole Hunter offer is rare or better")
		c.RUN.credits = 500
		c.ACT_boonReroll("iron:1")
		check(c.RUN.reward.get("rerolled") == true and c.W.boonOffer.all(func(o): return o.r >= 1), "Hunter reroll keeps its rare floor")
		var cards = c.W.boonOffer
		var copy := _fresh()
		copy.load_save_text(c.save_text())
		copy.RUN = copy.SAVED_RUN
		var resumed := copy.resumeReward()
		# Save JSON reads whole-number rarities back as floats.
		var frozen := func(o): return "%s:%d" % [o.id, int(o.r)]
		check(resumed and copy.W.boonOffer.map(frozen) == cards.map(frozen) and copy.modal_d.data.get("hunter") == true, "Continue keeps exactly the same bonus offer")
		check(not copy.boonRerollOk("iron", 1), "Continue does not restore the spent reroll")
		copy.ACT_takeBoon("0")
		check(copy.RUN.boons.size() == 2 and copy.RUN.reward.stage == "relic", "both picks survive and normal salvage follows once")
		var paid := _fresh()
		paid.load_save_text(copy.save_text())
		paid.RUN = paid.SAVED_RUN
		check(paid.resumeReward() and paid.modal_d.kind == "relic" and not paid.RUN.reward.has("bonusBoon"), "Continue after payout cannot repeat the bonus")
	c = _fresh()
	c.RUN.sector = 3
	c.RUN.map = c.genSector(3)
	var boss = c.RUN.map.cols[-1][0]
	c.RUN.curNode = boss.id
	c.rewardFlow({"cfg": {"kind": "boss", "node": boss.id, "hunter": c.hunterBattleCfg()}, "hunterExploited": "flank", "kills": 1, "rounds": 4})
	check(c.modal_d.data.get("finale") == true and not c.RUN.reward.has("bonusBoon") and c.saneRun(c.SAVED_RUN), "final battle goes straight to the single victory payout")
	completed += 1


func _run() -> void:
	check(api.load_rules() == "", "rules tables load")
	_aspects()
	_offers()
	_chorus()
	_shipyards()
	_doctrines()
	_salvage()
	_battle_triggers()
	_hunter()
	check(completed == 8, "all eight groups completed without script errors")
	print("pkg4a_4049_check: %s (%d passed, %d failed)" % ["PASS" if failed == 0 else "FAIL", passed, failed])
	quit(0 if failed == 0 else 1)
