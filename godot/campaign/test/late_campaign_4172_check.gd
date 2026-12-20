extends SceneTree
## Issue 4172: the last yard, the command expansion warning and the price paid.

const Campaign = preload("res://campaign/campaign.gd")
const SimRun = preload("res://rules/sim/sim_run.gd")
const Guard = preload("res://tools/ci/check_guard.gd")
const SEEDS := 600

var c := Campaign.new()
var failures := 0


func _initialize() -> void:
	Guard.arm(self, "late_campaign_4172_check")
	var error := c.load_tables()
	if not error.is_empty():
		printerr(error)
		quit(1)
		return
	_routes()
	_market("sunward", "vex")
	_market("chorus", "matriarch")
	print("Late campaign: %d sectors, two currencies, %d failures" % [SEEDS, failures])
	quit(1 if failures else 0)


func _check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", what)


func _routes() -> void:
	for seed_value in range(1, SEEDS + 1):
		c.rng.rnd_seed(seed_value)
		var map := c.genSector(3)
		var dock := false
		var boss: String = map.cols[6][0].id
		for source in map.cols[4]:
			var yard := false
			for stop in map.cols[5]:
				if not map.edges.has([source.id, stop.id]) or not map.edges.has([stop.id, boss]): continue
				if stop.type == "shipyard": yard = true
				if stop.type == "drydock": dock = true
			_check(yard, "seed %d: no yard from %s" % [seed_value, source.id])
		_check(dock, "seed %d: no Dry Dock alternative" % seed_value)


func _market(faction: String, admiral: String) -> void:
	c.fixed_clock = true
	c.META = c.defaultMeta()
	c.META.admirals[admiral] = true
	c.rng.rnd_seed(4172)
	c.newRun(admiral, faction)
	var run: Dictionary = c.RUN
	run.sector = 3
	run.map = c.genSector(3)
	run.map.cond = null
	run[c.hullKey()] = 1000
	run.cpCap = c.fleetCP()
	var cap := c.commandCap()
	var yard: Dictionary = run.map.cols[5][0]
	run.pos = yard.id
	var stock := c.shipyardStock(yard)
	stock.hulls = []
	stock.cap = []
	c.shipyardScreen(yard)
	var ledger := SimRun.Ledger.new(c)
	var cp: Dictionary = c.lateShopOffers().back()
	_check(cp.ok and cp.warning.contains("Last Shipyard"), faction + " warns before wasting CP")
	var redraw := []
	c.changed.connect(func(): redraw.append(true), CONNECT_ONE_SHOT)
	ledger.act("lateBuy", "cp")
	_check(c.hullFunds() == 1000 and c.commandCap() == cap and c.toasts.back() == cp.warning and not redraw.is_empty(),
		faction + " first click warns and refreshes the buttons without charging")
	ledger.act("lateBuy", "cp")
	_check(c.hullFunds() == 1000 - cp.cost and c.commandCap() == cap + 1, faction + " confirms once")
	ledger.act("lateBuy", "cp")
	_check(c.hullFunds() == 1000 - cp.cost and c.commandCap() == cap + 1, faction + " cannot buy twice")
	_check(c.repairBill(1, 1.0) == 1 and c.repairBill(100, 1.0) == 50 and c.repairBill(101, 1.25) == 64,
		"repair remains half the missing hull times the price multiplier, rounded up")
	var ship: Dictionary = run.fleet[0]
	ship.hp = c.derive(ship).maxHp - 9
	ledger.act("repair", ship.uid)
	ledger.close()
	_check(ledger.book.sectors["3"].spend.repair == 5, faction + " actual repair charge")
	_check(ledger.book.unexplained.is_empty() and SimRun.Ledger.gap(ledger.book) == 0, faction + " ledger")

	stock.late.cp = false
	stock.hulls = ["warden"]
	run.cpCap = c.fleetCP() + c.HULLS.warden.cp - 1
	var price: float = c.HULLS.warden.cost
	run[c.hullKey()] = cp.cost + price - 1
	_check(not c.lateShopOffers().back().warning.is_empty(), faction + " accounts for the CP price")
	run[c.hullKey()] += 1
	_check(c.lateShopOffers().back().warning.is_empty(), faction + " can just afford a hull")
	run.cpCap += c.HULLS.warden.cp
	run[c.hullKey()] += price
	_check(c.lateShopOffers().back().warning.is_empty(), faction + " can use the point with two hulls")
	stock.hulls = []
	if faction == "sunward":
		run.cpCap -= c.HULLS.warden.cp
		run.cores = ["warden"]
		_check(c.lateShopOffers().back().warning.is_empty(), "a restored core can spend the point")
		run.cores.clear()
	c.yard_node = run.map.cols[0][0]
	c.shipyardStock(c.yard_node)
	run[c.hullKey()] = cp.cost
	_check(c.lateShopOffers().back().warning.is_empty(), faction + " can reach a later yard")
