extends SceneTree
# Refs #4794. Compare the forecast with the seeded shot, and the yard quote with the actual purchase.
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")
const API := preload("res://rules/battle_api.gd")
const KIT := preload("res://tools/ci/campaign_fuzz_kit.gd")
const Preview := preload("res://campaign/preview_op.gd")
const PICKED := {
	"vaelen": ["i_wisp_l", "i_wisp_l", "i_blade"],
	"mirelle": ["i_song_w", "i_song"],
	"grax": ["c_marauder", "c_reaver_t", "c_reaver_t"],
	"aelith": ["i_carrier_a", "i_wisp_l"],
	"vesh": ["c_hulk_g", "c_reaver"],
	"malek": ["vs_harrow_t", "vs_harrow_t", "harrow", "warden"],
	"thale": ["cathedral", "warden"],
	"ashgrove": ["reliquary", "penitent", "warden"],
	"sable": ["c_marauder_g", "c_marauder_g"],
}
const AUTO := {"vex": ["penitent", "penitent"], "mott": ["c_hulk", "c_marauder"], "thorne": ["i_blade", "i_blade", "i_song"]}
var failures := 0
var checks := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", message)

func _init() -> void:
	var api := API.new()
	var error := api.load_rules()
	if not error.is_empty():
		printerr(error)
		quit(2)
		return
	_flanks(api)
	_fleets()
	_discount()
	_repairs()
	print("Burn 7 Q3: %d checks, %d failures" % [checks, failures])
	quit(1 if failures else 0)

func _flanks(api) -> void:
	var rules = api.R
	for fac in ["sunward", "meridian"]:
		var u := {"fac": fac, "fx": {}}
		var rake := 0.45 if fac == "sunward" else 0.10
		check(rules.moveRules(u).rake == rake, fac + " flank rate")
		for still in [0.0, 0.25, 0.375, 0.50]:
			if still: u.fx.stillPct = still
			for moved in [0, 1, 2, 3]:
				u.hexMoved = moved
				for arc in ["P", "S", "F", "T"]:
					var eligible: bool = arc in ["P", "S"] and (moved >= 2 or (moved == 0 and still > 0))
					check(rules.rakeBonus(u, {"arc": arc}) == (rake if eligible else 0.0),
						"%s arc %s, still %s, moved %d" % [fac, arc, still, moved])
	# One battery shell, no defenses or crits. The first draw tests accuracy and the second varies damage.
	for moved in [0, 1, 2]:
		api.new_battle_scenario({"seed": 7, "admiral": "thale", "fleet": ["penitent"], "fac": "meridian",
			"enemies": ["h_vanguard"], "obj": "rout", "shape": "open", "map": "open", "dep": "line",
			"kind": "battle", "sector": 1, "boons": [{"id": "i_still", "r": 0}]})
		rules.B.terrain = {}
		rules._tc = {}
		var u: Dictionary = rules.B.units.filter(func(s): return s.side == "player")[0]
		var t: Dictionary = rules.B.units.filter(func(s): return s.side == "enemy")[0]
		var w: Dictionary = rules.mkWeapon("battery", "S", {})
		w.merge({"fired": false, "cdLeft": 0, "off": 0, "shots": 1, "acc": 999, "dmg": 100, "crit": 0, "r": 10, "opt": 10}, true)
		u.merge({"q": 8, "r": 4, "dmg": 1.0, "crit": 0, "hexMoved": 0, "weapons": [w]}, true)
		t.merge({"q": 12, "r": 4, "facing": 3, "shp": 0, "shMax": 0, "sh": [0, 0, 0, 0],
			"armor": 0, "sec": null, "hp": 1000, "maxHp": 1000}, true)
		for f in 6:
			u.facing = f
			if rules.inArc(u, t, w.arc): break
		var state := {"q": u.q, "r": u.r, "f": u.facing, "move_hexes": moved}
		var shot: Dictionary = api.preview_fire_at(u.id, 0, t.id, state)
		check(shot.bears and not shot.rear and is_equal_approx(shot.dmgMult, [170.0, 100.0, 145.0][moved]),
			"planned flank after %d hexes: %s" % [moved, shot])
		u.hexMoved = moved
		var live: Dictionary = api.preview_fire(u.id, 0, t.id)
		check(live.can and live.hull == shot.hull and live.dmgMult == shot.dmgMult, "current and planned forecast")
		rules.rng.rnd_seed(7)
		check(rules.rnd() * 100 < shot.hit, "seed hits")
		var expected := roundi(shot.dmgMult * (0.85 + rules.rnd() * 0.3))
		rules.rng.rnd_seed(7)
		check(rules.fireWeapon(u, 0, t) and 1000 - t.hp == expected, "forecast and live shot after %d hexes" % moved)

func _fleets() -> void:
	var c = KIT.fresh()
	KIT.start(c, "sunward", 4794)
	for id in c.ADMIRALS:
		var adm: Dictionary = c.ADMIRALS[id]
		var fac: String = adm.get("fac", "sunward")
		var plan: Dictionary = c.altFleetPlan(id, fac)
		var valid: bool = not plan.fleet.is_empty() and plan.fleet.all(func(h): return c.HULLS.has(h))
		check(valid and c._sum(plan.fleet) == c._sum(adm.start), id + " alternate hulls and CP")
		if PICKED.has(id):
			check(plan.fleet == PICKED[id] and plan.mod == null, id + " doctrine fleet")
			check(not is_same(plan.fleet, adm.get("alt")), id + " returns a copy")
			var other := "meridian"
			check(c.altFleetPlan(id, other).fleet.all(func(h): return c.HULLS[h].fac == other), id + " cross-faction fleet")
		elif AUTO.has(id):
			check(not adm.has("alt") and plan.fleet == AUTO[id], id + " automatic fleet " + str(plan))
		c.META.mastery[id] = 6
		c.newRun(id, fac, {"alt": true}, false)
		check(c.RUN.altFleet and c.RUN.fleet.map(func(s): return s.tpl) == plan.fleet, id + " Mastery I launch")
	check(c.altCommand("vesh").id == "surge", "Vesh has no wings to scramble")

func _yard(fac := "sunward") -> Variant:
	var c = KIT.fresh()
	KIT.start(c, fac, 4794)
	c.RUN.map.cond = null
	c.RUN.credits = 500
	var stop := KIT.stand_on(c, "shipyard")
	stop.stock = {"hulls": ["warden", "harrow"], "cap": ["d_jackal"], "mods": [], "sold": []}
	c.shipyardScreen(stop)
	return c

func _discount() -> void:
	var loss := {"tpl": "warden", "ship": "Dawn"}
	for n in range(1, 5):
		for id in ["warden", "harrow", "d_jackal"]:
			var c = _yard()
			var full: float = Preview.plan(c, "buyHull", id, -1).price
			var losses := []
			for i in n: losses.append(loss)
			var econ: Dictionary = c.factionWinEcon(0.0, {"lost": losses})
			var discount := mini(3, n) * 30
			check(c.RUN.get("sunwardNames") == mini(3, n) and econ.get("hullDiscount") == discount, "%d names capped" % n)
			var due := maxf(0.0, full - discount)
			var count: int = c.RUN.fleet.size()
			c.RUN.credits = due
			c.ACT_buyHull("unknown")
			var offer := Preview.plan(c, "buyHull", id, -1)
			check(offer.price == due and offer.reason == "" and c.hullDiscount() == discount, id + " quote and refused buy")
			c.ACT_buyHull(id)
			var ship: Dictionary = c.RUN.fleet.back()
			check(c.RUN.fleet.size() == count + 1 and ship.tpl == id and c.RUN.credits == 0, id + " exact funds")
			check(ship.get("purchasePaid") == due and c.sellValue(ship) == minf(due, c.shipScrapValue(id)), id + " resale cap")
			check(not c.RUN.has("sunwardNames") and Preview.plan(c, "buyHull", id, -1).price == full, id + " consumes discount once")
	var c = _yard()
	c.factionWinEcon(0.0, {"lost": []})
	check(not c.RUN.has("sunwardNames"), "no losses leave the save untouched")
	for n in range(1, 5):
		c.factionWinEcon(0.0, {"lost": [loss]})
		check(c.hullDiscount() == mini(n, 3) * 30, "names carry between wins")
	c.RUN.cpCap = c.fleetCP() + 1
	c.RUN.map.edges = []
	c.yard_node.stock.hulls = ["warden"]
	c.yard_node.stock.cap = []
	var second: float = c.HULLS.warden.cost
	c.RUN.credits = second - 1
	check(c._late_cp_warning(0) != "", "one free Warden cannot fill two slots")
	c.RUN.credits = second
	check(c._late_cp_warning(0) == "", "one free Warden and one paid Warden fill two slots")
	for fac in ["meridian", "glasswrights", "hullbreakers", "eclipse", "chorus"]:
		c = _yard(fac)
		var before := Preview.plan(c, "buyHull", "warden", -1)
		c.factionWinEcon(0.0, {"lost": [loss]})
		check(not c.RUN.has("sunwardNames") and Preview.plan(c, "buyHull", "warden", -1).price == before.price, fac + " unchanged")
	c = KIT.fresh()
	KIT.start(c, "sunward", 4794)
	var stop := KIT.stand_on(c, "battle")
	c.rewardFlow({"cfg": {"kind": "battle", "node": stop.id, "col": stop.col}, "kills": 2, "rounds": 4, "lost": [loss], "xp": []})
	check(c.RUN.reward.victory.extra.contains("30 credits less"), "victory reports the next hull discount")
	c.saveRun()
	check(KIT.relaunch(c).hullDiscount() == 30.0, "discount survives Continue")

func _repairs() -> void:
	var c = _yard()
	for fac in [9, [], true]:
		var damaged: Dictionary = c.RUN.duplicate(true)
		damaged.fac = fac
		damaged.sunwardNames = 2
		c.normalizeRun(damaged)
		check(damaged.fac is String and damaged.fac == "sunward" and damaged.get("sunwardNames") == 2
			and damaged.get("_repairs", []).has("faction " + str(fac)), "repair faction before names " + str(fac))
	for raw in ["3", [], {}, true, null, NAN, INF, -1, 0, 1.9, 4, 1e30]:
		var run: Dictionary = c.RUN.duplicate(true)
		run.sunwardNames = raw
		c.normalizeRun(run)
		var want = 1 if raw is float and raw == 1.9 else (3 if raw in [4, 1e30] else null)
		check(run.get("sunwardNames") == want and run.has("sunwardNames") == (want != null)
			and run.get("_repairs", []).has("sunwardNames"), "repair names " + str(raw))
		run.erase("_repairs")
		c.normalizeRun(run)
		check(not run.has("_repairs"), "names repaired only once")
	c = _yard("meridian")
	c.RUN.sunwardNames = 2
	check(c.hullDiscount() == 0, "foreign names cannot pay")
	c.normalizeRun(c.RUN)
	check(not c.RUN.has("sunwardNames") and c.RUN.get("_repairs", []).has("sunwardNames"), "erase foreign names")
