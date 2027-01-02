# Issue 4564 (Burn 5, Wave B2): campaign economy, unlock and lesson fixes, each played through the campaign's own actions.
#  1. Hull debt: strip, repair and refit never costs less than repairing the ship as it stands. Only a free full restore
#     clears the debt: a battle keeps it (issue 4590), and a void one from an old save never wakes up at 1 hull.
#  2. A Bleed-Off Capacitor that adds nothing is refused.
#  3. Every yard sells the core hulls, no unlock lowers another hull's odds, and every hull unlock a faction pays for brings
#     something.
#  4. Swivel Arc Mounts are offered to a fleet that can use them.
#  5. A captured Flare costs what its guns are worth, and a second Command always suits the starting fleet.
#  6. A lesson fight is never against your own faction, and never replaces an enemy the game has already named.
#  7. The protocol cards say Null spears, the name on the gun.
#   godot --headless --path godot --script res://campaign/test/wave_b2_campaign_test.gd
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")

const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const PreviewOp := preload("res://campaign/preview_op.gd")

const FACTIONS := {"sunward": "vex", "meridian": "kassar", "hullbreakers": "grax", "chorus": "razormaw", "glasswrights": "vaelen",
	"eclipse": "nekhet"}

class ErrorSink extends Logger:
	var errors: Array[String] = []

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type != ERROR_TYPE_WARNING:
			errors.append("%s:%d %s: %s (%s)" % [file, line, function, rationale, code])

var C: Variant
var checks := 0
var fails := 0
var sink := ErrorSink.new()


func _init() -> void:
	GUARD.arm(self, "wave_b2_campaign_test", 120.0)
	OS.add_logger(sink)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		print("FAIL  " + what)


func _run() -> void:
	C = Campaign.new()
	check(C.load_tables() == "", "campaign tables load")
	C.fixed_clock = true
	for part in [_debt_cost, _debt_repair_stop, _debt_flag_purchase, _debt_reload, _debt_part_repair, _debt_cleared, _debt_old_saves,
			_capacitor, _yard_shelves, _unlock_value, _swivel_mounts, _captured_prices, _second_commands, _lesson_foes,
			_promised_foes, _null_spears]:
		var before := fails
		part.call()
		print("%s  %s" % ["ok  " if fails == before else "FAIL", part.get_method()])
	check(sink.errors.is_empty(), "no engine or script errors: " + str(sink.errors.slice(0, 5)))
	print("wave_b2_campaign_test: %s (%d checks, %d failed)" % ["PASS" if fails == 0 else "FAIL", checks, fails])
	quit(0 if fails == 0 else 1)


# A new run with no sector condition or salvage, a deep purse and the same dice each time.
func _start(fac := "sunward") -> void:
	C.META = C.defaultMeta()
	for id in C.ADMIRALS:
		C.META["admirals"][id] = true
	C.set_teaching_tips(false)
	C.modal_d = null
	C.rng.rnd_seed(4564)
	C.newRun(FACTIONS[fac], fac, {}, false)
	C.RUN["map"]["cond"] = null
	C.RUN["relics"] = []
	C.RUN["credits"] = 5000.0
	C.RUN["bio"] = 5000.0
	C.RUN["cpCap"] = 40.0


func _fly(tpls: Array) -> Array:
	C.RUN["fleet"] = tpls.map(func(t): return C.newShip(t))
	C.RUN["flagUid"] = C.RUN["fleet"][0]["uid"]
	return C.RUN["fleet"]


func _yard(stock := {}) -> void:
	var node := {"id": "wave-b2", "col": 1, "type": "shipyard"}
	node["stock"] = {"hulls": [], "mods": [], "sold": [], "cap": []}.merged(stock, true)
	C.shipyardScreen(node)


func _max(ship: Dictionary) -> float:
	return C.derive(ship)["maxHp"]


func _strip(ship: Dictionary) -> void:
	C.act("unequip", "%s:%d" % [ship["uid"], ship["mods"].find("prow")])
	C.shipyardScreen(C.yard_node)


func _refit(ship: Dictionary) -> void:
	C.act("equip", "%d:%s" % [C.RUN["inventory"].find("prow"), ship["uid"]])


# ---- 1. hull debt ----

# Repairing a damaged ship as it stands, against taking its hull refit off for the repair and putting it back.
func _debt_cost() -> void:
	for fac in FACTIONS:
		for tpl in C.FACTIONS[fac]["roster"]:
			if int(C.HULLS[tpl]["slots"]) < 1:
				continue
			for repair in ["repair", "repairAll"]:
				_start(fac)
				var ship: Dictionary = _fly([tpl, tpl])[0]
				ship["mods"] = ["prow"]
				var full := _max(ship)
				_yard()
				ship["hp"] = 2.0
				var purse: float = C.hullFunds()
				C.act(repair, ship["uid"])
				var direct: float = purse - C.hullFunds()
				check(ship["hp"] == full, "%s %s: a direct repair fills the ship" % [tpl, repair])

				ship["hp"] = 2.0
				_strip(ship)
				purse = C.hullFunds()
				C.act(repair, ship["uid"])
				_refit(ship)
				check(float(ship["hp"]) < full, "%s %s: the refit comes back with its missing hull (%s of %s)" % [tpl, repair, ship["hp"], full])
				C.act(repair, ship["uid"])
				var around: float = purse - C.hullFunds()
				check(ship["hp"] == full and absf(around - direct) <= 1.0,
					"%s %s: strip, repair and refit costs %s, a direct repair %s" % [tpl, repair, around, direct])


func _repair_stop(ship: Dictionary, stripped: bool) -> float:
	ship["mods"] = ["prow"]
	ship.erase("hpOwed")
	ship.erase("flagOwed")
	ship["hp"] = 2.0
	C.RUN["inventory"] = []
	_yard()
	if stripped: _strip(ship)
	var stop: Dictionary = C.RUN["map"]["cols"][1][0]
	stop["type"] = "drydock"
	stop.erase("done")
	C.RUN["curNode"] = stop["id"]
	C.repairStopScreen(stop)
	C.act("repairStop", "service")
	if stripped: _refit(ship)
	return ship["hp"]


func _debt_repair_stop() -> void:
	for tpl in ["warden", "penitent", "cathedral"]:
		_start()
		var ship: Dictionary = _fly([tpl])[0]
		var fair := _repair_stop(ship, false)
		var around := _repair_stop(ship, true)
		check(ship["mods"].has("prow") and fair > 2.0 and around <= fair,
			"%s: a free repair stop gives a stripped ship no extra hull (%s against %s)" % [tpl, around, fair])


# Buying a bigger hull takes the flag, and the Bulwark Frame's hull with it, off the stand-in that carried it.
func _debt_flag_purchase() -> void:
	_start()
	C.RUN["aspect"] = "bulwark"
	var stand_in: Dictionary = _fly(["warden", "warden"])[0]
	C.RUN["flagFallback"] = true
	var full := _max(stand_in)
	stand_in["hp"] = 2.0
	_yard({"hulls": ["penitent"]})
	var direct: float = C.repairBill(full - 2.0, C.priceMult())
	C.act("buyHull", "penitent")
	check(C.RUN["flagUid"] != stand_in["uid"] and _max(stand_in) < full, "the bigger hull takes the flag and its Aspect")
	var purse: float = C.hullFunds()
	C.act("repair", stand_in["uid"])
	C.act("setFlagship", stand_in["uid"])
	check(_max(stand_in) == full and float(stand_in["hp"]) < full, "the flag comes back with its missing hull (%s of %s)" % [stand_in["hp"], full])
	C.act("repair", stand_in["uid"])
	check(stand_in["hp"] == full and absf(purse - C.hullFunds() - direct) <= 1.0,
		"handing the flag over costs %s in repairs, a direct repair %s" % [purse - C.hullFunds(), direct])


# What the save file does to a run: numbers come back as floats, then the load pass runs.
func _reload() -> Dictionary:
	C.RUN = C.migrateRun(JSON.parse_string(JSON.stringify(C.RUN)))
	return C.RUN["fleet"][0]


func _debt_reload() -> void:
	for repair in ["repair", "repairAll"]:
		_start()
		var ship: Dictionary = _fly(["penitent"])[0]
		ship["mods"] = ["prow"]
		var full := _max(ship)
		_yard()
		ship["hp"] = 2.0
		_strip(ship)
		var stripped := _max(ship)
		C.act(repair, ship["uid"])
		ship = _reload()
		check(ship["hp"] == stripped, repair + ": the repaired hull is saved")
		_yard()
		_refit(ship)
		check(ship["mods"].has("prow") and float(ship["hp"]) == stripped + 1.0,
			"%s: a reload between the repair and the refit keeps the debt (%s of %s)" % [repair, ship["hp"], full])


# A purse that covers part of the repair, saved and loaded, then the rest paid after the refit goes back on.
func _debt_part_repair() -> void:
	for tpl in ["warden", "penitent", "cathedral"]:
		_start()
		var ship: Dictionary = _fly([tpl])[0]
		ship["mods"] = ["prow"]
		var full := _max(ship)
		_yard()
		ship["hp"] = 2.0
		var direct: float = C.repairBill(full - 2.0, C.priceMult())
		_strip(ship)
		var short := 6.0
		var bill: float = C.repairBill(_max(ship) - float(ship["hp"]), C.priceMult())
		C.RUN["credits"] = bill - short
		C.act("repair", ship["uid"])
		check(float(ship["hp"]) > 1.0 and float(ship["hp"]) < _max(ship), "%s: the purse covers part of the repair (%s of %s)" % [tpl, ship["hp"], _max(ship)])
		var paid: float = bill - short - C.hullFunds()
		ship = _reload()
		C.RUN["credits"] = 5000.0
		_yard()
		_refit(ship)
		C.act("repair", ship["uid"])
		paid += 5000.0 - C.hullFunds()
		check(ship["hp"] == full and absf(paid - direct) <= 1.0, "%s: a part repair, a refit and the rest costs %s, a direct repair %s" % [tpl, paid, direct])


# A stripped ship with hull debt, repaired to what is left of it.
func _in_debt() -> Dictionary:
	_start()
	var ship: Dictionary = _fly(["penitent", "warden"])[0]
	ship["mods"] = ["prow"]
	_yard()
	ship["hp"] = 2.0
	_strip(ship)
	return ship


# The hull a refit adds to a ship that owes nothing.
func _gain(ship: Dictionary) -> float:
	var bare: Dictionary = ship.duplicate(true)
	bare["mods"].append("prow")
	return _max(bare) - _max(ship)


func _debt_cleared() -> void:
	# Issue 4590 (Ryan's pick 12A): a battle carries the debt, however it ends and whatever hull it leaves.
	for fight in [["retreat", 1.0], ["win", 1.0], ["win", 30.0]]:
		var fighter := _in_debt()
		var owed: float = C._hull_debt(fighter)
		var stop: Dictionary = C.RUN["map"]["cols"][0][0]
		C.battleScreen({"kind": "battle", "fac": "eclipse", "col": 0, "node": stop["id"]})
		for unit in C.B["units"]:
			if unit["side"] == "player": unit["hp"] = fight[1]
			elif fight[0] == "win":
				unit["dead"] = true
		C.finish_battle(fight[0])
		var left: float = fighter["hp"]
		var adds := _gain(fighter)
		C.RUN["inventory"] = ["prow"]
		_yard()
		_refit(fighter)
		check(owed > 0.0 and fighter["mods"].has("prow") and float(fighter["hp"]) == left + adds - owed,
			"a %s at %s hull keeps the debt of %s: the refit takes the ship from %s to %s" % [fight[0], fight[1], owed, left, fighter["hp"]])

	var ship: Dictionary
	var hull: float
	var gain: float
	# Free full restores: the shipwright's two jobs and the event that heals the whole fleet.
	for outcome in [{"repairOne": 1}, {"upgradeOne": 1}, {"healAll": 1.0}]:
		ship = _in_debt()
		C.applyOutcome(outcome)
		check(ship["hp"] == _max(ship), "%s fills the ship" % str(outcome))
		_refit(ship)
		check(ship["mods"].has("prow") and ship["hp"] == _max(ship), "%s ends the debt (%s of %s)" % [str(outcome), ship["hp"], _max(ship)])

	# A partial heal does not.
	ship = _in_debt()
	C.applyOutcome({"healAll": 0.3})
	hull = ship["hp"]
	gain = _gain(ship)
	_refit(ship)
	check(float(ship["hp"]) < hull + gain, "a partial heal keeps the debt")


func _debt_old_saves() -> void:
	# [amount, hull it left] with the hull long since repaired: it was void, and must not wake when damage reaches 1 again.
	var ship := _in_debt()
	ship["hpOwed"] = [15.0, 1.0]
	ship["hp"] = 60.0
	ship = _reload()
	ship["hp"] = 1.0
	var gain := _gain(ship)
	_yard()
	_refit(ship)
	check(float(ship["hp"]) == 1.0 + gain, "a void debt in an old save stays void (%s, wanted %s)" % [ship["hp"], 1.0 + gain])

	# The same record while it still counts, and the flagship's separate one: both carry on.
	for record in [{"hpOwed": [7.0, 1.0]}, {"flagOwed": 7.0}, {"hpOwed": [3.0, 1.0], "flagOwed": 4.0}]:
		ship = _in_debt()
		ship.erase("hpOwed")
		ship.erase("flagOwed")
		ship.merge(record, true)
		ship["hp"] = 1.0
		ship = _reload()
		_yard()
		C.act("repair", ship["uid"])
		var hull: float = ship["hp"]
		gain = _gain(ship)
		_refit(ship)
		check(float(ship["hp"]) == hull + gain - 7.0, "an old save's live debt %s is paid once (%s, wanted %s)" % [str(record), ship["hp"], hull + gain - 7.0])


# ---- 2. refits that add nothing ----

func _capacitor() -> void:
	_start()
	var fleet := _fly(["penitent", "penitent"])
	var ship: Dictionary = fleet[0]
	ship["mods"] = ["spill"]
	C.RUN["inventory"] = ["spill"]
	_yard({"mods": ["spill"]})
	check(C.canFitModule(ship, "spill"), "without the Lattice matrix a second capacitor still adds")
	C.RUN["relics"] = ["lattice"]
	var now: Dictionary = C.derive(ship)["fx"]
	var twice: Dictionary = ship.duplicate(true)
	twice["mods"].append("spill")
	check(C.derive(twice)["fx"]["spill"] == now["spill"], "with it, one capacitor reaches the limit")
	check(not C.canFitModule(ship, "spill") and C.fitBlock(ship, "spill").contains("already fitted"), "the second capacitor is refused: " + C.fitBlock(ship, "spill"))
	C.act("equip", "0:%s" % ship["uid"])
	check(ship["mods"] == ["spill"] and C.RUN["inventory"] == ["spill"], "it stays in the hold")
	var purse: float = C.RUN["credits"]
	C.act("buyFitMod", "0:%s" % ship["uid"])
	check(C.RUN["credits"] == purse and not str(PreviewOp.buy_fit_mod(C, ship["uid"], 0)["reason"]).is_empty(), "the yard does not sell it onto that ship")
	# A yard probe holds a hull and its refits, nothing else.
	check(C.canFitModule({"tpl": "penitent", "mods": ["prow"]}, "spill") and not C.canFitModule({"tpl": "penitent", "mods": ["impact_bracing"]}, "impact_bracing"),
		"a bare hull is judged by its refits alone")
	check(C.canFitModule(fleet[1], "spill") and C.modulePool().has("spill"), "a ship without one can still take it, so it is still offered")
	fleet[1]["mods"] = ["spill"]
	check(not C.modulePool().has("spill"), "it is not offered once no ship can gain from it")
	check(C.modulePool().has("impact_bracing"), "Impact Bracing is offered to ships that take ram recoil")
	C.RUN["relics"] = ["ram"]
	check(not C.modulePool().has("impact_bracing"), "but not beside the Iron Ram Charter, which leaves no recoil to cut")

	# Any refit on any hull: if it fits, one of the ship's effects goes up. Salvage alone can fill a limit too.
	var filled := {}
	var hulls := []
	for fac in FACTIONS: hulls.append_array(C.FACTIONS[fac]["roster"])
	for relics in [[], ["lattice", "armourweave", "compass"]]:
		C.RUN["relics"] = relics
		for tpl in hulls:
			for held in C.MODULES:
				var probe: Dictionary = C.newShip(tpl)
				probe["mods"] = [held]
				for module in C.MODULES:
					if not C.canFitModule(probe, module):
						continue
					var old: Dictionary = C.derive(probe)["fx"]
					var more: Dictionary = probe.duplicate(true)
					more["mods"].append(module)
					var new: Dictionary = C.derive(more)["fx"]
					if new.keys().all(func(k): return new[k] == old.get(k, 0)):
						filled["%s on %s with %s" % [module, tpl, held]] = true
	check(filled.is_empty(), "every refit that fits adds something: " + str(filled.keys().slice(0, 4)))


# ---- 3. yards and unlocks ----

const HULL_UNLOCKS := ["u_carrier", "u_battleship", "u_dread"]
const YARDS := 120

# One yard's stock for the current run, on the same dice whatever is unlocked.
func _shelf(unlocked: Array, seed_: int) -> Dictionary:
	C.META["unlocked"] = {}
	for id in unlocked: C.META["unlocked"][id] = true
	C.rng.rnd_seed(seed_)
	return C.shipyardStock({"id": "shelf", "type": "shipyard", "col": 1})


# How many of the test yards sell each hull.
func _stocked(unlocked: Array) -> Dictionary:
	var sold := {}
	for seed_ in range(1, YARDS + 1):
		var shelf: Array = _shelf(unlocked, seed_)["hulls"]
		for hull in shelf: sold[hull] = int(sold.get(hull, 0)) + 1
		if shelf.any(func(h): return shelf.count(h) > 1): sold["twice"] = shelf
	return sold


func _yard_shelves() -> void:
	for fac in FACTIONS:
		_start(fac)
		var core := _stocked([])
		check(core.size() == 3 and core.values().all(func(n): return n == YARDS), "%s: three core hulls (%s)" % [fac, str(core)])
		var alone := {}   # each opened hull's yards when its unlock is the only one
		var single := {}
		for unlock in HULL_UNLOCKS:
			single[unlock] = _stocked([unlock])
			for hull in single[unlock]:
				if not core.has(hull): alone[hull] = single[unlock][hull]
		for hull in alone:
			check(alone[hull] > YARDS * 0.65 and alone[hull] < YARDS * 0.85, "%s: %s is in about three yards of four (%d of %d)" % [fac, hull, alone[hull], YARDS])
		for mask in range(1, 8):
			var owned := HULL_UNLOCKS.filter(func(u): return mask & (1 << HULL_UNLOCKS.find(u)))
			var sold: Dictionary = single[owned[0]] if owned.size() == 1 else _stocked(owned)
			check(not sold.has("twice"), "%s %s: no hull twice" % [fac, str(owned)])
			var rarer := core.keys().filter(func(h): return sold.get(h, 0) < YARDS)
			check(rarer.is_empty(), "%s with %s: every yard sells the core hulls (%s)" % [fac, str(owned), str(rarer)])
			if fac == "chorus" and owned.has("u_carrier"):
				check(sold["b_brood"] == YARDS, "chorus with %s: a fleet with 10 command points is always offered the pod" % str(owned))
			rarer = alone.keys().filter(func(h): return sold.has(h) and sold[h] < alone[h] - YARDS * 0.1)
			check(rarer.is_empty(), "%s with %s: no opened hull gets rarer (%s against %s)" % [fac, str(owned), str(sold), str(alone)])


# The factions each unlock names on its Legacy card, bought in either order.
func _unlock_value() -> void:
	var named := {"u_carrier": ["sunward", "hullbreakers", "chorus", "glasswrights"], "u_battleship": FACTIONS.keys()}
	for unlock in named:
		var other: String = "u_battleship" if unlock == "u_carrier" else "u_carrier"
		for fac in named[unlock]:
			_start(fac)
			for owned in [[], [other]]:
				var gained := 0
				for seed_ in range(1, 41):
					var before := _shelf(owned, seed_)
					var after := _shelf(owned + [unlock], seed_)
					gained += after["hulls"].size() + after["mods"].size() - before["hulls"].size() - before["mods"].size()
				check(gained > 20, "%s: %s adds an offer to most yards when %s is owned (%d in 40 yards)" % [fac, unlock, str(owned), gained])
	_start("glasswrights")
	C.META["unlocked"] = {"u_carrier": true, "u_battleship": true}
	var node := {"id": "fourth", "type": "shipyard", "col": 1}
	C.shipyardScreen(node)
	var offers: Array = node["stock"]["mods"]
	check(offers.size() == 4 and offers.all(func(m): return offers.count(m) == 1), "four different refits on the shelf: " + str(offers))
	C.act("buyMod", "3")
	check(offers.size() == 4 and C.RUN["inventory"].has(offers[3]), "the fourth refit can be bought")


# ---- 4. Swivel Arc Mounts ----

func _swivel_mounts() -> void:
	_start()
	var fixed := 0
	for tpl in C.HULLS:
		if int(C.HULLS[tpl].get("slots", 0)) < 1:
			continue
		var ship: Dictionary = _fly([tpl])[0]
		var fits: bool = C.canFitModule(ship, "chaser")
		if fits: fixed += 1
		check(C.modulePool().has("chaser") == fits, "%s: Swivel Arc Mounts are %s" % [tpl, "offered" if fits else "left out"])
	check(fixed > 0, "some hulls carry a fixed gun")
	_start()
	var stocked := 0
	for seed_ in range(1, 41):
		if _shelf([], seed_)["mods"].has("chaser"): stocked += 1
	check(stocked > 0, "Crusade yards sell them (%d of 40)" % stocked)


# ---- 5. captured hulls and the second Command ----

func _captured_prices() -> void:
	_start()
	var price := func(tpl): return C.capturedHullPrice(C.HULLS[tpl])
	check(price.call("d_jackal") == 205.0 and C.HULLS["harrow"]["cost"] == 115, "a captured Flare costs %s, a Harrow %s" % [price.call("d_jackal"), C.HULLS["harrow"]["cost"]])
	check(price.call("d_scythe") == 65.0 and price.call("d_harvester") == 225.0, "the captured Mote and Zenith keep their prices")
	for tpl in ["h_picket", "h_interdictor", "h_vanguard", "h_dominion"]:
		check(price.call(tpl) == C.jsround(float(C.HULLS[tpl]["val"]) * 0.9 / 5.0) * 5.0, tpl + " keeps its price")
	_yard({"cap": ["d_jackal"]})
	C.act("buyHull", "d_jackal")
	check(C.RUN["credits"] == 5000.0 - 205.0 and C.RUN["fleet"].back()["tpl"] == "d_jackal", "that is what the yard charges")


func _second_commands() -> void:
	var wanted := {"malek": "iron", "sable": "restore", "mirelle": "barrage", "vorn": "iron", "voice": "surge"}
	for id in C.ADMIRALS:
		var admiral: Dictionary = C.ADMIRALS[id]
		var fac: String = admiral.get("fac", "sunward")
		for alt in [false, true]:
			_start(fac)
			C.META["mastery"][id] = 100000
			C.newRun(id, fac, {"alt": alt, "cmdAlt": true}, false)
			var given = C.RUN.get("cmdOverride")
			check(C.RUN["mastery"] >= 3 and given is Dictionary and given["id"] != admiral["cmd"]["id"], id + " gets a second Command")
			if not given is Dictionary:
				continue
			var launches: bool = C.RUN["fleet"].any(func(s): return C.HULLS[s["tpl"]].get("ab") == "launch")
			check(launches or given["id"] != "scramble", "%s, %s fleet: no Scramble without a launch ship" % [id, "alternate" if alt else "listed"])
			if wanted.has(id):
				check(given["id"] == wanted[id], "%s gets %s, not %s" % [admiral["n"], wanted[id], given["id"]])


# ---- 6. lesson fights ----

func _first_run(fac: String) -> void:
	_start(fac)
	C.set_teaching_tips(true)
	C.newRun(FACTIONS[fac], fac, {}, false)
	check(C.RUN.get("teachingGate") == true, fac + ": a first run teaches")


# Two plain fight stops, one after the other.
func _fight_stops() -> Array:
	var stops: Array = [C.RUN["map"]["cols"][0][0], C.RUN["map"]["cols"][1][0]]
	for stop in stops: stop["type"] = "battle"
	return stops


func _lesson_foes() -> void:
	var fixed := ["meridian", "hullbreakers"]
	for fac in FACTIONS:
		_first_run(fac)
		var stops := _fight_stops()
		for i in 2:
			var shown: String = C.nodeFaction(stops[i])
			C._enter_battle_node(stops[i])
			var cfg: Dictionary = C.page["data"]["cfg"]
			check(cfg["teachingBattle"] == i + 1 and cfg["arena"] == "strip", "%s: lesson %d keeps its set-up" % [fac, i + 1])
			check(cfg["fac"] == shown, "%s: the map shows who lesson %d brings (%s, %s)" % [fac, i + 1, shown, cfg["fac"]])
			check(cfg["fac"] != fac, "%s: lesson %d is not a mirror" % [fac, i + 1])
			check(fac == fixed[i] or cfg["fac"] == fixed[i], "%s: lesson %d keeps its usual enemy (%s)" % [fac, i + 1, cfg["fac"]])
			C.B = null


func _promised_foes() -> void:
	for promise in ["event", "ambush", "hunter"]:
		_first_run("sunward")
		var stops := _fight_stops()
		C._enter_battle_node(stops[0])
		C.B = null
		var stop: Dictionary = stops[1]
		var wanted := "chorus"
		match promise:
			"event": C.battleScreen(C._event_battle_cfg(stop, {"fight": wanted}))
			"hunter": C.battleScreen({"kind": "elite", "fac": wanted, "col": stop["col"], "node": stop["id"], "hunter": {"fac": wanted}})
			"ambush":
				wanted = "meridian"
				C.RUN["ambush"] = true
				C._enter_battle_node(stop)
		var cfg: Dictionary = C.page["data"]["cfg"]
		check(cfg["teachingBattle"] == 2 and cfg["arena"] == "strip", "%s: still the second lesson" % promise)
		check(cfg["fac"] == wanted, "%s: Battle 2 brings the enemy it named (%s, wanted %s)" % [promise, cfg["fac"], wanted])
		C.B = null
	# An elite stop names nobody before the lesson does.
	_first_run("sunward")
	var pair := _fight_stops()
	pair[1]["type"] = "elite"
	C._enter_battle_node(pair[0])
	C.B = null
	C._enter_battle_node(pair[1])
	check(C.page["data"]["cfg"]["fac"] == "hullbreakers", "an elite stop as Battle 2 keeps the lesson's enemy")
	C.B = null


# ---- 7. Null spears ----

func _null_spears() -> void:
	var gun: String = C.W_["nlance"]["n"]
	for id in ["a_lance", "d_ionlance", "L_star"]:
		for text in C.BOON_D[id]:
			check(text.contains(gun + "s"), "%s says %ss: %s" % [id, gun, text])
	var old := []
	for id in C.BOON_D:
		for text in C.BOON_D[id]:
			if text.containsn("null lance"): old.append(id)
	check(old.is_empty(), "no protocol says null lance: " + str(old))
