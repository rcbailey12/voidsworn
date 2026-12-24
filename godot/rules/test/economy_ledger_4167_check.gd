extends "res://rules/sim/balance_sim.gd"
## Issue 4167: the Chorus pilot spends biomass, the economy ledger balances for every faction, the two cohorts stay apart,
## and compare_trials.js reads both the new logs and the ones from before the ledger.
## Whole campaigns run through the real campaign rules with battles settled at once, so every payout and price is reached.

const GUARD = preload("res://tools/ci/check_guard.gd")
const PILOTS := ["baseline", "gambler", "shark"]   # the gambler reaches the rerolls. Ship sales are staged
const TABLES := "res://rules/data/tables.json"

# Sets up the real encounter, then settles it: mostly wins with losses, sometimes a retreat.
class QuickBattle extends SimBattle:
	var fights := 0
	var dice := RandomNumberGenerator.new()

	func fight(pilot: Bot, _alternating: bool) -> void:
		pilot.begin_battle()
		fights += 1
		var boss: bool = B.cfg.kind == "boss"
		if fights % 6 == 0 and not boss:
			pilot.withdrew = true
			return
		var kept := false
		for unit in B.units:
			var mine: bool = unit.side == "player"
			if mine and (not kept or dice.randf() > 0.3):
				kept = kept or jt(unit.get("ship"))
				continue
			unit.dead = true
			unit.hp = 0
			unit.killCause = "blast"
		B.extracted = not boss and fights % 4 == 1
		B.over = "win"


# A campaign that slips STRAY credits into the first purse change of every kind of action, and into the first of each
# reward step, which can pay nothing. With `refund` it hands the whole charge back instead, the first time each kind of
# action costs money. `slipped` lists what it did as [action, amount].
class Crooked extends Campaign:
	const STRAY := 5.0
	const REWARD_STEPS := ["rewardNext", "takeSalvage", "fitWreckRefit", "takeBoon", "takeMod", "takeRelic"]
	var refund := false
	var slipped := []

	func act(name: String, arg = "") -> void:
		var run = RUN
		var before := hullFunds()
		super.act(name, arg)
		_slip(name, run, before)

	func finish_battle(result: String, state = null) -> void:
		var run = RUN
		var before := hullFunds()
		super.finish_battle(result, state)
		_slip("battle", run, before)

	func _slip(name: String, run, before: float) -> void:
		if run == null or not is_same(run, RUN) or slipped.any(func(slip): return slip[0] == name):
			return
		var amount := before - hullFunds() if refund else STRAY
		if amount <= 0.0 or (not refund and hullFunds() == before and name not in REWARD_STEPS):
			return
		slipped.append([name, amount])
		run[hullKey()] += amount


class Capture extends Logger:
	var lines := PackedStringArray()

	func _log_message(message: String, error: bool) -> void:
		var line := message.strip_edges()
		if not error and (line.begins_with("RUN ") or line.begins_with("RUNS_COMPLETE ")):
			lines.append(line)


var failures := 0
var refusal := ""
# What the staged ship sale books and catches. The bots sell a ship only when the balance makes it worth it.
var staged := {"income": {}, "slips": {}}


func _initialize() -> void:
	GUARD.arm(self, "economy_ledger_4167_check")
	for option in ["PFACTION", "AI", "SEED", "PAIRSEED", "SIM_ARM", "PERSONA", "DECISION_LOG", "BALANCE_PACK", "COHORT"]:
		OS.unset_environment(option)
	_check_refusals()
	battle = QuickBattle.new()
	bot = Bot.new(battle)
	if battle.load_tables(TABLES) != "" or campaign.load_tables() != "":
		_check(false, "the rules tables load")
	else:
		_check_chorus_route()
		_check_chorus_market()
		_check_ship_sale()
		_check_ledgers()
		_check_tampering()
		_check_reward_steps()
		_check_refunds()
		_check_every_action()
		_check_cohorts_and_logs()
	print("economy ledger: PASS" if failures == 0 else "economy ledger: FAIL (%d)" % failures)
	quit(0 if failures == 0 else 1)


func _check(ok: bool, what: String) -> void:
	print(("  ok: " if ok else "  FAIL: ") + what)
	failures += int(not ok)


# The runner's own refusals, kept instead of ending the check.
func _fail(message: String) -> void:
	failed = true
	refusal = message


func _check_refusals() -> void:
	for case in [["playtest", "Unknown COHORT"], ["playtest_unlock", "requires full campaigns"]]:
		OS.set_environment("COHORT", case[0])
		refusal = ""
		super._initialize()
		_check(refusal.contains(case[1]), "COHORT=%s in a battle mode is refused: %s" % [case[0], refusal])
	OS.unset_environment("COHORT")
	failed = false


func _start(admiral: String, faction: String, sector := 1) -> Dictionary:
	campaign.rng.rnd_seed(4167)
	campaign.fixed_clock = true
	campaign.META = campaign.defaultMeta()
	campaign.META.admirals[admiral] = true
	campaign.newRun(admiral, faction)
	campaign.RUN.sector = sector
	return campaign.RUN


func _check_chorus_route() -> void:
	var policy := SimRun.Policy.new(campaign)
	var yard := {"type": "shipyard"}
	for case in [["chorus", "matriarch", "bio", "credits"], ["sunward", "vex", "credits", "bio"]]:
		var run := _start(case[1], case[0], 3)
		var score := func(own: float, other: float) -> float:
			run[case[2]] = own
			run[case[3]] = other
			return policy._node_score(yard, 1.0)
		var poor: float = score.call(0.0, 0.0)
		var rich: float = score.call(1000.0, 0.0)
		_check(poor < rich and rich > 0.0, "%s heads for a Sector 3 yard on its own purse (%s): %s, then %s" % [
			case[0], case[2], poor, rich])
		_check(score.call(0.0, 1000.0) == poor and score.call(1000.0, 1000.0) == rich,
			"%s ignores the other purse (%s), poor or rich" % [case[0], case[3]])


func _check_chorus_market() -> void:
	for funds in [0.0, 1000.0]:
		var run := _start("matriarch", "chorus", 3)
		run.bio = funds
		run.credits = 1000.0 - funds
		var node := {"id": "market_test", "type": "shipyard", "col": 4, "stock": {"hulls": [], "mods": [], "sold": [], "cap": []}}
		node.stock.late = campaign.lateStock(node)
		campaign.shipyardScreen(node)
		var bought := []
		SimRun.Policy.new(campaign)._late_market(func(action, arg, kind):
			campaign.act(action, arg)
			bought.append(kind))
		if funds == 0.0:
			_check(bought.is_empty() and run.credits == 1000.0, "stray credits buy a Chorus fleet nothing at the late market")
		else:
			_check(not bought.is_empty() and run.bio < funds and run.credits == 0.0,
				"the Chorus spend biomass at the late market: %s, %d left" % [bought, run.bio])


func _play(faction: String, pilot: String, seed: int) -> Dictionary:
	var admirals: Array = campaign.ADMIRALS.keys().filter(func(id): return campaign.ADMIRALS[id].get("fac", "sunward") == faction)
	var quick: QuickBattle = battle
	quick.dice.seed = seed
	var driver := SimRun.new(campaign, battle, bot)
	var row := driver.new_record(faction, "standard", admirals[seed % admirals.size()], seed, "ledger")
	row.persona = pilot
	driver.play(row)
	return row


func _check_ledgers() -> void:
	var seen := {"income": staged.income.duplicate(), "spend": {}}
	var bosses := 0
	for faction in campaign.RUN_FACTIONS:
		var runs := 0
		var balanced := 0
		var lines := {"income": {}, "spend": {}}
		for pilot in PILOTS:
			var seed: int = PILOTS.find(pilot) + 1
			var row := _play(faction, pilot, seed)
			var economy: Dictionary = row.economy
			# The purse on the finished run itself, not the ledger's reading of it.
			var last: Dictionary = campaign.page.data.run if campaign.ended else campaign.RUN
			var purse := float(last.bio if faction == "chorus" else last.credits)
			var books: float = economy.start
			for id in economy.sectors:
				for line in economy.sectors[id].income:
					books += economy.sectors[id].income[line]
					if economy.sectors[id].income[line] > 0.0: lines.income[line] = true
				for line in economy.sectors[id].spend:
					books -= economy.sectors[id].spend[line]
					if economy.sectors[id].spend[line] > 0.0: lines.spend[line] = true
			runs += 1
			var exact: bool = row.terminal_reason != "engine_error" and not row.has("error") and economy.start == 120.0 \
				and economy.end == purse and books == purse and economy.unexplained.is_empty() and SimRun.Ledger.gap(economy) == 0.0
			balanced += int(exact)
			if not exact:
				print("    %s %s seed %d %s: books %s, purse %s, %s %s" % [faction, pilot, seed, row.terminal_reason, books,
					purse, economy.unexplained, row.get("error", "")])
			if economy.s3_boss != null:
				bosses += 1
				if economy.s3_boss.funds != (row.boss_biomass if faction == "chorus" else row.boss_credits) \
						or economy.s3_boss.slots_filled > economy.s3_boss.slots or economy.sectors["3"].boss == null:
					_check(false, "%s: the Sector 3 boss entry agrees with the record" % faction)
		_check(balanced == runs, "%s: start + income - spend is the final purse in %d of %d campaigns" % [faction, balanced, runs])
		_check(lines.income.has("kill_biomass") == (faction == "chorus") and lines.income.has("cullet") == (faction == "glasswrights"),
			"%s: kill biomass and cullet are booked only for the faction that earns them" % faction)
		if faction == "chorus":
			_check(lines.spend.has("market"), "the Chorus buy from the late market in whole campaigns")
		for side in lines: seen[side].merge(lines[side])
	for side in seen:
		var wanted: Array = SimRun.Ledger.INCOME + ["sales"] if side == "income" else SimRun.Ledger.SPEND
		var missed := wanted.filter(func(line): return not seen[side].has(line))
		_check(missed.is_empty(), "every %s line is reached (missing %s)" % [side, missed])
	_check(bosses > 0, "%d campaigns reach the Sector 3 boss" % bosses)


func _check_tampering() -> void:
	var run := _start("vex", "sunward")
	var ledger := SimRun.Ledger.new(campaign)
	ledger.act("closeModal")
	ledger.close()
	_check(SimRun.Ledger.gap(ledger.book) == 0.0, "an untouched purse balances")
	run.credits += 7.0
	ledger.act("closeModal")
	ledger.close()
	_check(SimRun.Ledger.gap(ledger.book) > 0.0, "money that arrives outside an action breaks the balance")
	run = _start("vex", "sunward")
	ledger = SimRun.Ledger.new(campaign)
	var was := ledger._look()
	run.credits += 5.0
	ledger._settle("leaveYard", was, [])
	ledger.close()
	_check(SimRun.Ledger.gap(ledger.book) > 0.0 and ledger.book.unexplained.size() == 1
		and ledger.book.unexplained[0].action == "leaveYard", "money from an action with no known source is named, not absorbed")


# A won battle whose protocol offer is full or two cards short, then rewardNext with some stray money slipped in.
func _reward_step(offered: int, stray: float) -> Dictionary:
	var honest := campaign
	campaign = Crooked.new()
	campaign.load_tables()
	campaign.slipped = [] if stray != 0.0 else [["rewardNext", 0.0]]
	var run := _start("vex", "sunward")
	var node: Dictionary = run.map.cols[0][0]
	node.rw = {"k": "boon", "p": run.patrons[0]}
	run.curNode = node.id
	campaign.rewardFlow({"cfg": {"kind": "battle", "node": node.id}, "kills": 0, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
	run.reward.boonOffer = campaign.rollBoonOffer(run.patrons[0], 0).slice(0, offered)
	var ledger := SimRun.Ledger.new(campaign)
	ledger.act("rewardNext")
	ledger.close()
	campaign = honest
	return ledger.book


func _check_reward_steps() -> void:
	for case in [[3, 0.0, 0.0], [1, 0.0, 60.0], [3, 5.0, 0.0], [1, 5.0, 60.0]]:
		var book := _reward_step(case[0], case[1])
		var found: Array = book.unexplained.map(func(entry): return [entry.action, entry.amount])
		_check(book.sectors["1"].income.other == case[2] and found == ([] if case[1] == 0.0 else [["rewardNext", case[1]]])
			and SimRun.Ledger.gap(book) >= case[1] and (case[1] > 0.0 or SimRun.Ledger.gap(book) == 0.0),
			"rewardNext with %d cards and %d stray credits books %d as the short offer and leaves %s unexplained" % [
				case[0], case[1], book.sectors["1"].income.other, found])


# One yard purchase or reroll, paid for, refunded in full or refused. The goods arrive in the first two.
func _purchase(action: String, outcome: String) -> Dictionary:
	var honest := campaign
	campaign = Crooked.new()
	campaign.load_tables()
	campaign.refund = outcome == "refunded"
	campaign.slipped = [] if campaign.refund else [[action, 0.0]]
	var run := _start("vex", "sunward")
	run.credits = 0.0 if outcome == "refused" else 1000.0
	run.cpCap = 40.0
	var arg := "0"
	if action == "boonReroll":
		run.reward = {"kind": "battle", "rw": {"k": "boon", "p": run.patrons[0]}, "stage": "pick", "boonOffer": null}
		campaign.boonStep(run.patrons[0], 0)
		arg = run.patrons[0] + ":0"
	else:
		var node := {"id": "refund_test", "type": "shipyard", "stock": {"hulls": ["warden"], "mods": ["prow"], "sold": [], "cap": []}}
		campaign.shipyardScreen(node)
		if action == "buyHull": arg = "warden"
	var goods := func(): return [run.fleet.size(), run.inventory.size(), int(campaign.z0(run.get("boonRerolls")))]
	var before: Array = goods.call()
	var ledger := SimRun.Ledger.new(campaign)
	ledger.act(action, arg)
	ledger.close()
	var result := {"book": ledger.book, "arrived": goods.call() != before, "slipped": campaign.slipped}
	campaign = honest
	return result


func _check_refunds() -> void:
	for case in [["buyHull", "new_ships"], ["buyMod", "upgrades"], ["boonReroll", "rerolls"]]:
		var paid := _purchase(case[0], "paid")
		var price: float = paid.book.start - paid.book.end
		_check(paid.arrived and price > 0.0 and paid.book.sectors["1"].spend[case[1]] == price and SimRun.Ledger.gap(paid.book) == 0.0,
			"%s at %d balances" % [case[0], price])
		var back := _purchase(case[0], "refunded")
		var found: Array = back.book.unexplained.map(func(entry): return [entry.action, entry.amount])
		_check(back.arrived and back.book.start == back.book.end and back.book.sectors["1"].spend[case[1]] == price
			and found == [[case[0], price]] and SimRun.Ledger.gap(back.book) >= price,
			"%s with the whole %d handed back still books the price and reports %s" % [case[0], price, found])
		var refused := _purchase(case[0], "refused")
		_check(not refused.arrived and SimRun.Ledger.gap(refused.book) == 0.0 and refused.book.sectors["1"].spend[case[1]] == 0.0,
			"%s the fleet cannot pay for books nothing" % case[0])


# One escort sold in the yard as the pilot does it, with some stray money slipped in behind the sale.
func _ship_sale(stray: float) -> Dictionary:
	var honest := campaign
	campaign = Crooked.new()
	campaign.load_tables()
	campaign.slipped = [] if stray != 0.0 else [["sellConfirm", 0.0]]
	var run := _start("vex", "sunward")
	campaign.shipyardScreen({"id": "sale_test", "type": "shipyard", "stock": {"hulls": [], "mods": [], "sold": [], "cap": []}})
	var flag: String = run.flagUid
	var fleet: Array = run.fleet.map(func(ship): return ship.uid)
	var escort: Dictionary = run.fleet.filter(func(ship): return ship.uid != flag)[0]
	var payout: float = campaign.sellValue(escort)
	var ledger := SimRun.Ledger.new(campaign)
	ledger.act("sellShip", escort.uid)
	ledger.act("sellConfirm", escort.uid)
	ledger.close()
	fleet.erase(escort.uid)
	var sold: bool = run.flagUid == flag and run.fleet.map(func(ship): return ship.uid) == fleet
	campaign = honest
	return {"book": ledger.book, "payout": payout, "sold": sold}


# The ledger books sellConfirm under "other". The staged sale counts as "sales", so whole campaigns must still reach "other".
func _check_ship_sale() -> void:
	for stray in [0.0, Crooked.STRAY]:
		var sale := _ship_sale(stray)
		var book: Dictionary = sale.book
		var income: Dictionary = book.sectors["1"].income
		var found: Array = book.unexplained.map(func(entry): return [entry.action, entry.amount])
		var ok: bool = sale.sold and sale.payout > 0.0 and book.end - book.start == sale.payout + stray \
			and income.other == sale.payout and SimRun.Ledger._sum(income) == sale.payout \
			and found == ([] if stray == 0.0 else [["sellConfirm", stray]]) \
			and (SimRun.Ledger.gap(book) == 0.0 if stray == 0.0 else SimRun.Ledger.gap(book) >= stray)
		_check(ok, "sellConfirm for %d with %d stray credits books %d and leaves %s unexplained" % [
			sale.payout, stray, income.other, found])
		if ok:
			staged.income.sales = true
			for slip in found: staged.slips[slip[0]] = true


# Whole campaigns with money slipped in behind every kind of action. Each slip must come out by name and to the credit.
func _check_every_action() -> void:
	# rewardNext is staged on its own above: these battles always leave a wreck, so takeSalvage opens the offer instead.
	# sellConfirm is staged above too, and counts here from there.
	_check_slips(false, ["battle", "takeSalvage", "takeBoon", "takeMod", "takeRelic", "boonReroll", "eventChoice", "factionVerb",
		"repairStop", "repairAll", "buyHull", "restoreCore", "buyMod", "upgradeMk", "lateBuy", "sellConfirm"])
	_check_slips(true, ["boonReroll", "eventChoice", "factionVerb", "repairAll", "buyHull", "restoreCore", "buyMod", "upgradeMk", "lateBuy"])


func _check_slips(refund: bool, kinds: Array) -> void:
	var honest := campaign
	var caught: Dictionary = {} if refund else staged.slips.duplicate()
	var what := "refund" if refund else "stray sum"
	# Pin the retreat cadence independently of the earlier ledger campaigns.
	var quick: QuickBattle = battle
	for case in [["hullbreakers", "gambler"], ["hullbreakers", "shark"], ["eclipse", "baseline"], ["chorus", "baseline"],
			["glasswrights", "gambler"], ["meridian", "baseline"], ["sunward", "baseline"]]:
		quick.fights = 0
		var crooked := Crooked.new()
		crooked.load_tables()
		crooked.refund = refund
		campaign = crooked
		var row := _play(case[0], case[1], 1)
		var found: Array = row.economy.unexplained.map(func(entry): return [entry.action, entry.amount])
		_check(found == crooked.slipped, "%s %s: every %s is named, all %d of them %s" % [case[0], case[1], what,
			crooked.slipped.size(), "" if found == crooked.slipped else str([crooked.slipped, found])])
		for slip in found: caught[slip[0]] = true
	campaign = honest
	var missed := kinds.filter(func(action): return not caught.has(action))
	_check(missed.is_empty(), "a %s is tried behind every kind of action that can hide one (missing %s)" % [what, missed])


func _grid(arm: String, cohort: String) -> PackedStringArray:
	OS.set_environment("SIM_ARM", arm)
	if cohort.is_empty(): OS.unset_environment("COHORT")
	else: OS.set_environment("COHORT", cohort)
	var quick := QuickBattle.new()
	quick.dice.seed = 4167
	quick.load_tables(TABLES)
	battle = quick
	bot = Bot.new(battle)
	refusal = ""
	var capture := Capture.new()
	OS.add_logger(capture)
	_full_runs(1, "standard", 0)
	OS.remove_logger(capture)
	_check(refusal.is_empty() and capture.lines.size() == campaign.RUN_FACTIONS.size() + 1, "%s grid completes %s" % [arm, refusal])
	return capture.lines


func _check_cohorts_and_logs() -> void:
	# The last admiral the grid flew is granted to that run, so ask about one that costs renown and did not fly.
	var paid: String = campaign.ADMIRALS.keys().filter(func(id):
		return campaign.ADMIRALS[id].get("fac", "sunward") == "sunward" and float(campaign.z0(campaign.ADMIRALS[id].get("cost"))) > 0.0)[0]
	var unlocks := func() -> Array:
		return [campaign.admiralOwned(paid), campaign.legacyHullOn("u_battleship"),
			campaign.variantOwned(campaign.HULL_VARIANTS.keys()[0])]
	var fresh := _grid("control", "")
	_check(unlocks.call() == [false, false, false], "the default cohort owns no Legacy hull or variant")
	var unlocked := _grid("treatment", "playtest_unlock")
	_check(unlocks.call() == [true, true, true], "playtest_unlock opens every admiral, Legacy hulls and variants")
	var again := _grid("control", "fresh")
	_check(unlocks.call() == [false, false, false] and again == fresh and not campaign.playtest_default,
		"fresh is the default, and an unlocked run leaves nothing behind")
	var tag := func(lines: PackedStringArray, cohort: String) -> bool:
		return Array(lines).slice(0, -1).all(func(line): return JSON.parse_string(line.substr(4)).cohort == cohort)
	_check(tag.call(fresh, "fresh") and tag.call(unlocked, "playtest_unlock"), "each record names its cohort")

	var old := func(lines: PackedStringArray) -> PackedStringArray:
		return _edit(lines, func(row):
			row.erase("economy")
			row.erase("cohort"))
	var both := _node([fresh, unlocked])
	_check(both[0] == 0 and both[1].count("PAIRED_RUN ") == 6 and both[1].count('"s3_dead_ship_pct"') == 18
		and both[1].contains('"cohorts":{"control":"fresh","treatment":"playtest_unlock"}'), "the comparison reports both ledgers and cohorts")
	var before := _node([old.call(fresh), old.call(unlocked)])
	_check(before[0] == 0 and before[1].count("PAIRED_RUN ") == 6 and not before[1].contains("economy") and not before[1].contains("cohort"),
		"two logs from before the ledger compare as they did")
	var mixed := _node([old.call(fresh), unlocked])
	_check(mixed[0] == 0 and mixed[1].count("PAIRED_RUN ") == 6 and not mixed[1].contains('"economy"'), "an old log compares with a new one")
	var bent := _node([_edit(fresh, func(row): row.economy.sectors["1"].income.battle_pay += 1), unlocked])
	_check(bent[0] == 1 and bent[1].contains("does not balance"), "a ledger one credit out is refused")
	var crossed := _node([fresh, _edit(unlocked, func(row):
		if row.faction == "chorus": row.cohort = "fresh")])
	_check(crossed[0] == 1 and crossed[1].contains("expected cohort"), "one log cannot mix cohorts")
	var table := _node([fresh, unlocked], ["--summary"])
	_check(table[0] == 0 and table[1].count("| control | fresh |") == 6 and table[1].count("| treatment | playtest_unlock |") == 6,
		"--summary prints one line per faction and cohort")


func _edit(lines: PackedStringArray, change: Callable) -> PackedStringArray:
	var out := PackedStringArray()
	for line in lines:
		if line.begins_with("RUN "):
			var row: Dictionary = JSON.parse_string(line.substr(4))
			change.call(row)
			line = "RUN " + JSON.stringify(row, "", true, true)
		out.append(line)
	return out


# Exit code and output of compare_trials.js over these logs.
func _node(logs: Array, options := []) -> Array:
	var args := [ProjectSettings.globalize_path("res://rules/sim/compare_trials.js")] + options
	var paths := []
	for i in range(logs.size()):
		var path := ProjectSettings.globalize_path("user://economy_4167_%d.log" % i)
		var file := FileAccess.open(path, FileAccess.WRITE)
		file.store_string("\n".join(logs[i]) + "\n")
		file.close()
		paths.append(path)
	var output := []
	var status := OS.execute("node", args + paths, output, true)
	for path in paths:
		DirAccess.remove_absolute(path)
	return [status, "".join(output)]
