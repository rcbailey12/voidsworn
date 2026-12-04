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
	campaign.RUN = {"fac": ECLIPSE, "sector": 1}
	for seed in range(1, 9):
		campaign.seed_rng(seed)
		_check(not campaign.shipyardStock({}).hulls.has(ID), "Totality stays out of locked shipyards")
	campaign.META.unlocked["u_battleship"] = true
	var offered := false
	for seed in range(1, 9):
		campaign.seed_rng(seed)
		if campaign.shipyardStock({}).hulls.has(ID):
			offered = true
			break
	_check(offered, "Totality enters the shipyard draw after Battleship hulls")


func _check_enemy_fleets(rules: Rules) -> void:
	rules.rng.rnd_seed(1423)
	var line := rules.genEnemyFleet(ECLIPSE, 3, 4, "elite", "heavy", null)
	var escort := rules.genEnemyFleet(ECLIPSE, 3, 6, "boss", "heavy", null)
	_check(line.any(func(ship: Dictionary) -> bool: return ship.tpl == ID), "budgeted heavy Eclipse enemy fleets can roll Totality")
	_check(not escort.is_empty() and escort[0].tpl == "d_boss" and escort.any(func(ship: Dictionary) -> bool: return ship.tpl == ID),
		"The Unsetting stays flagship when Totality is an escort")
	var swarm := rules.genEnemyFleet(ECLIPSE, 3, 4, "elite", "swarm", null)
	_check(not swarm.any(func(ship: Dictionary) -> bool: return ship.tpl == ID), "light swarm fleets never pick Totality")
