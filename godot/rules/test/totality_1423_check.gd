extends SceneTree

const Rules := preload("res://rules/rules.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CheckGuard := preload("res://tools/ci/check_guard.gd")
const ID := "d_totality"
const ECLIPSE := "deathless"
const LOADOUT := [["gauss", "T"], ["gauss", "T"], ["doom", "F"], ["doom", "F"], ["gsentry", "T"]]

var failures: Array[String] = []


func _init() -> void:
	CheckGuard.arm(self, "totality_1423_check", 30.0)
	var rules := Rules.new()
	var campaign := Campaign.new()
	_check(rules.load_tables("res://rules/data/tables.json").is_empty(), "battle tables load")
	_check(campaign.load_tables().is_empty(), "campaign tables load")
	var hull: Dictionary = rules.HULLS.get(ID, {}) if failures.is_empty() else {}
	_check(not hull.is_empty(), "Totality exists in battle")
	if not hull.is_empty():
		_check(hull == campaign.HULLS.get(ID, {}), "campaign and battle use the same hull")
		_check(hull.get("unreleased", false), "Totality is marked unreleased until it is built")
		_check(rules.TB.FACTIONS[ECLIPSE].roster.has(ID) and campaign.TB.FACTIONS[ECLIPSE].roster.has(ID),
			"the authored rosters keep Totality for release")
		_check(hull.cls == "Battleship" and hull.fac == ECLIPSE and hull.size == 1.0, "Eclipse battleship class and size")
		_check(hull.cp == 6 and hull.hp == 260 and hull.ar == 0.35 and hull.sp == 2, "command, hull, armour and speed")
		_check(hull.sh == 0 and hull.rg == 0 and hull.ev == 0 and hull.tn == 1, "no shields or evasion, one turn")
		_check(hull.w == LOADOUT and hull.ab == "reclaim" and hull.regen == 5 and hull.reanimate, "guns, Repair swarm and Archive restore")
		_check(hull.slots == 3 and not hull.get("boss", false), "three refit slots and no boss flag")
		_check_price(campaign, hull)
		_check_yards(campaign)
		_check_enemy_fleets(rules)
	for reason in failures:
		printerr("FAIL Totality: ", reason)
	print("Totality 1423: ", "PASS" if failures.is_empty() else "FAIL")
	quit(0 if failures.is_empty() else 1)


func _check(ok: bool, reason: String) -> void:
	if not ok:
		failures.append(reason)


func _check_price(campaign: Campaign, hull: Dictionary) -> void:
	var ladder: Dictionary = campaign.TB.FAC_PRICE[ECLIPSE]
	var scale: float = ladder.Battleship
	_check(scale == 1.7 and scale > ladder.Cruiser, "FS-2 battleship multiplier clears the cruiser")
	var hull_value := roundf(float(hull.cost0) * scale / 5.0) * 5.0
	var yard_price := roundf(hull_value * float(campaign.TB.SHOP_DISCOUNT[ECLIPSE]) / 5.0) * 5.0
	_check(hull_value == 630 and hull.val == hull_value, "base 370 rounds to a 630-credit value with the ladder")
	_check(hull.cost == yard_price and yard_price > campaign.HULLS["d_harvester"].cost, "yard price carries the existing Eclipse modifier")


func _check_yards(campaign: Campaign) -> void:
	campaign.META = campaign.defaultMeta()
	campaign.seed_rng(1423)
	campaign.newRun("nekhet", ECLIPSE, {}, false)
	for seed in range(1, 9):
		campaign.seed_rng(seed)
		_check(not campaign.shipyardStock({}).hulls.has(ID), "Totality stays out of locked shipyards")
	campaign.META.unlocked["u_battleship"] = true
	campaign.RUN.credits = 5000
	campaign.RUN.cpCap = 30
	# Model a yard rolled by the earlier build, before Totality was gated.
	var yard: Dictionary = campaign.RUN.map.cols[0][0]
	yard["stock"] = {"hulls": ["d_harvester", ID], "mods": [], "sold": [], "cap": []}
	campaign.saveRun()
	var reopened := Campaign.new()
	var err := reopened.load_tables()
	_check(err.is_empty(), "reopened campaign tables load")
	if not err.is_empty(): return
	reopened.load_save_text(campaign.save_text())
	_check(reopened.SAVED_RUN != null and reopened.legacyHullOn("u_battleship"), "save reloads with Battleship hulls unlocked")
	if reopened.SAVED_RUN == null: return
	reopened.RUN = reopened.SAVED_RUN.duplicate(true)
	_check(reopened.equivHull("cathedral", ECLIPSE) == "d_harvester", "the Battleship unlock maps to a released Eclipse hull")
	for seed in range(1, 9):
		reopened.seed_rng(seed)
		_check(not reopened.shipyardStock({}).hulls.has(ID), "Totality stays out of unlocked shipyards")
	reopened.yard_node = reopened.RUN.map.cols[0][0]
	_check(reopened.yard_node.stock.hulls.has(ID), "old stock still contains Totality before the yard opens")
	_check(reopened.preview_op("buyHull", "d_harvester")[0].disabled_reason.is_empty(), "the save can afford a released hull")
	var credits: float = reopened.RUN.credits
	var fleet_size: int = reopened.RUN.fleet.size()
	reopened.ACT_buyHull(ID)
	_check(reopened.RUN.credits == credits and reopened.RUN.fleet.size() == fleet_size, "the unlocked save cannot buy Totality from old stock")
	_check(reopened.shipyardStock(reopened.yard_node).hulls == ["d_harvester"], "opening old stock removes only Totality")


func _check_enemy_fleets(rules: Rules) -> void:
	rules.rng.rnd_seed(1423)
	var line := rules.genEnemyFleet(ECLIPSE, 3, 4, "elite", "heavy", null)
	var escort := rules.genEnemyFleet(ECLIPSE, 3, 6, "boss", "heavy", null)
	_check(not line.is_empty() and not line.any(func(ship: Dictionary) -> bool: return ship.tpl == ID),
		"budgeted heavy Eclipse enemy fleets do not roll Totality")
	_check(not escort.is_empty() and escort[0].tpl == "d_boss" and not escort.any(func(ship: Dictionary) -> bool: return ship.tpl == ID),
		"The Unsetting stays flagship and its escorts do not roll Totality")
	var swarm := rules.genEnemyFleet(ECLIPSE, 3, 4, "elite", "swarm", null)
	_check(not swarm.any(func(ship: Dictionary) -> bool: return ship.tpl == ID), "light swarm fleets never pick Totality")
