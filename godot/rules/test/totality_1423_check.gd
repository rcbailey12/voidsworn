extends SceneTree

const Rules := preload("res://rules/rules.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CheckGuard := preload("res://tools/ci/check_guard.gd")
const HullAvailability := preload("res://rules/hull_availability.gd")
const ID := "d_totality"
const ECLIPSE := "eclipse"
const HELD := "test_unreleased"   # a test-only hull, so the release gate stays covered now that every real hull is out
const YARD_SEEDS := 24
const FLEET_SEEDS := 40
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
		_check(HullAvailability.is_released(hull), "Totality is released (issue 4405)")
		_check(rules.FACTIONS[ECLIPSE].roster.has(ID) and campaign.FACTIONS[ECLIPSE].roster.has(ID),
			"the live rosters carry Totality")
		_check(hull.cls == "Battleship" and hull.fac == ECLIPSE and hull.size == 1.0, "Eclipse battleship class and size")
		_check(hull.cp == 6 and hull.hp == 260 and hull.ar == 0.35 and hull.sp == 3, "command, hull, armour and speed")
		_check(hull.sh == 0 and hull.rg == 0 and hull.ev == 0 and hull.tn == 1, "no shields or evasion, one turn")
		_check(hull.w == LOADOUT and hull.ab == "reclaim" and hull.regen == 5 and hull.reanimate, "guns, Repair swarm and Archive restore")
		_check(hull.slots == 3 and not hull.get("boss", false), "three refit slots and no boss flag")
		_check_price(campaign, hull)
		_check_yards(campaign)
		_check_enemy_fleets(rules)
		_check_gate(campaign)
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
	for unlock in ["", "u_carrier"]:
		campaign.META.unlocked = {unlock: true} if unlock else {}
		_check(_yards_selling(campaign) == 0, "Totality stays out of yards before the Battleship unlock (%s)" % (unlock if unlock else "no unlock"))
	campaign.META.unlocked = {"u_battleship": true}
	_check(campaign.equivHull("cathedral", ECLIPSE) == ID, "the Battleship unlock maps to Totality")
	var selling := _yards_selling(campaign)
	_check(selling > 0 and selling < YARD_SEEDS, "unlocked yards sell Totality, but not every one (%d of %d)" % [selling, YARD_SEEDS])
	campaign.RUN.credits = 5000
	campaign.RUN.cpCap = 30
	# The offer must survive a save, reopen and buy at its own price.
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
	reopened.yard_node = reopened.RUN.map.cols[0][0]
	_check(reopened.shipyardStock(reopened.yard_node).hulls == ["d_harvester", ID], "a saved yard keeps its Totality offer")
	var offer: Dictionary = reopened.preview_op("buyHull", ID)[0]
	_check(offer.disabled_reason.is_empty(), "the unlocked save can afford Totality (%s)" % offer.disabled_reason)
	var credits: float = reopened.RUN.credits
	var fleet_size: int = reopened.RUN.fleet.size()
	reopened.ACT_buyHull(ID)
	_check(reopened.RUN.fleet.size() == fleet_size + 1 and reopened.RUN.fleet.back().tpl == ID, "Totality joins the fleet")
	_check(credits - float(reopened.RUN.credits) == float(reopened.HULLS[ID].cost) * reopened.priceMult(), "it costs its yard price")


func _yards_selling(campaign: Campaign) -> int:
	var selling := 0
	for seed in range(1, YARD_SEEDS + 1):
		campaign.seed_rng(seed)
		selling += int(campaign.shipyardStock({}).hulls.has(ID))
	return selling


# A hull still marked unreleased: out of the live roster, dropped from a yard an older build rolled, and never sold.
func _check_gate(campaign: Campaign) -> void:
	var held: Dictionary = campaign.HULLS[ID].duplicate(true)
	held["unreleased"] = true
	campaign.HULLS[HELD] = held
	campaign.TB.FACTIONS[ECLIPSE].roster.append(HELD)
	var live := HullAvailability.live_factions(campaign.TB.FACTIONS, campaign.HULLS)
	_check(live[ECLIPSE].roster.has(ID) and not live[ECLIPSE].roster.has(HELD), "the live roster drops only the unreleased hull")
	var yard: Dictionary = campaign.RUN.map.cols[0][0]
	yard["stock"] = {"hulls": ["d_harvester", HELD], "mods": [], "sold": [], "cap": []}
	campaign.yard_node = yard
	var credits: float = campaign.RUN.credits
	var fleet_size: int = campaign.RUN.fleet.size()
	campaign.ACT_buyHull(HELD)
	_check(campaign.RUN.credits == credits and campaign.RUN.fleet.size() == fleet_size, "old stock cannot sell an unreleased hull")
	_check(campaign.shipyardStock(yard).hulls == ["d_harvester"], "opening old stock removes only the unreleased hull")
	campaign.TB.FACTIONS[ECLIPSE].roster.erase(HELD)
	campaign.HULLS.erase(HELD)


func _check_enemy_fleets(rules: Rules) -> void:
	var line := _roll(rules, 3, 4, "elite", "heavy")
	_check(line.fleets == FLEET_SEEDS, "every late heavy Eclipse fleet brings Totality (%d of %d)" % [line.fleets, FLEET_SEEDS])
	_check(line.escorted, "Totality never fills a heavy fleet alone")
	# The first stop can afford one battleship and its escort, never a wall of them.
	var early := _roll(rules, 1, 1, "battle", "heavy")
	_check(early.fleets > 0 and early.most == 1 and early.escorted, "an early heavy fleet has at most one Totality, with an escort (%d)" % early.most)
	var escort := _roll(rules, 3, 6, "boss", "heavy")
	_check(escort.flagship and escort.fleets > 0, "The Unsetting stays flagship and its heavy escort can bring Totality")
	var mixed := _roll(rules, 3, 4, "elite", null)
	_check(mixed.fleets > 0 and mixed.hulls * 2 < mixed.ships, "a mixed fleet brings Totality without swarming (%d of %d ships)" % [mixed.hulls, mixed.ships])
	_check(_roll(rules, 3, 4, "elite", "swarm").hulls == 0, "light swarm fleets never pick Totality")


# How often Totality turns up over the seeds, the most in one fleet, and whether each fleet kept its other ships.
func _roll(rules: Rules, sector: int, col: int, kind: String, arch) -> Dictionary:
	var out := {"fleets": 0, "hulls": 0, "ships": 0, "most": 0, "escorted": true, "flagship": true}
	for seed in FLEET_SEEDS:
		rules.rng.rnd_seed(1423 + seed)
		var fleet := rules.genEnemyFleet(ECLIPSE, sector, col, kind, arch, null)
		var hulls := fleet.filter(func(ship: Dictionary) -> bool: return ship.tpl == ID).size()
		out.fleets += int(hulls > 0)
		out.hulls += hulls
		out.ships += fleet.size()
		out.most = maxi(out.most, hulls)
		out.escorted = out.escorted and hulls < fleet.size()
		out.flagship = out.flagship and not fleet.is_empty() and fleet[0].tpl == "d_boss"
	return out
