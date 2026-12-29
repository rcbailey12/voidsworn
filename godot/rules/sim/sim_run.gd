extends RefCounted
## Plays a whole campaign through Campaign.act and the existing battle pilot.

const Campaign = preload("res://campaign/campaign.gd")
const SimBattle = preload("res://rules/sim/sim_battle.gd")
const Bot = preload("res://rules/sim/sim_bot.gd")
const Policy = preload("res://rules/sim/sim_run_policy.gd")
const Persona = preload("res://rules/sim/sim_personas.gd")
const RUN_STEP_LIMIT := 800
const RETREAT_LIMIT := 3
# fresh: a new profile with nothing unlocked. playtest_unlock: the game's playtest switch on, as Ryan's build opens.
const COHORTS := ["fresh", "playtest_unlock"]


## Books every change to the run's purse by sector and source, from the receipts the campaign itself writes.
## A change no receipt covers is listed under "unexplained" and never folded into another line, so the books only balance
## when every credit has a named source. See README.md, "Economy ledger".
class Ledger:
	const INCOME := ["battle_pay", "map_spoils", "kill_biomass", "cullet", "salvage", "events", "other"]
	const SPEND := ["replace_ships", "new_ships", "repair", "upgrades", "rerolls", "market", "events", "other"]
	# The message boonStep writes when a protocol offer is too short to fill and it pays a flat sum instead.
	const SHORT_OFFER := "(?:on offer: |left to offer\\. )\\+([\\d.]+) "
	# Any sum an event or a faction verb says it pays. Money a Hunter takes is printed with a minus and is booked as a raid.
	const PAYOUT := "(?<![-\\d.])([\\d.]+) (?:credits|biomass)"

	var campaign: Campaign
	var run: Dictionary
	var book: Dictionary
	var page: Dictionary
	# Ships lost and not yet made good. While it is above zero a new hull counts as a replacement.
	var owed := 0
	var purse_key: String
	var other_key: String

	func _init(rules: Campaign) -> void:
		campaign = rules
		run = rules.RUN
		purse_key = rules.hullKey()
		other_key = "credits" if purse_key == "bio" else "bio"
		book = {"currency": rules.hullWord(), "start": _purse(), "end": _purse(), "sectors": {}, "s3_boss": null,
			"unexplained": []}
		_open_sector()

	func act(action: String, arg = "") -> void:
		var was := _look(action)
		var quote := _quote(action, str(arg))
		campaign.act(action, arg)
		_settle(action, was, quote)

	## Books one finished battle. `cfg` is the pending battle it came from.
	func finish_battle(cfg: Dictionary, result: String, battle_state) -> void:
		var was := _look()
		campaign.finish_battle(result, battle_state)
		var settled = battle_state.get("campaignResult", result)
		var kind := "boss" if cfg.kind == "boss" else ("hunter" if campaign.jt(cfg.get("hunter")) else "")
		if not kind.is_empty():
			if page[kind] == null:
				page[kind] = {"fights": 0, "first": settled}
				if kind == "boss":
					page.boss.with_hunter = campaign.jt(cfg.get("hunter"))
			page[kind].fights += 1
		_settle("battle", was, _battle_receipt(cfg) if settled == "win" else [])

	## The purse and refit slots on entry to the last boss.
	func enter_last_boss() -> void:
		var filled := 0
		var slots := 0
		for ship in run.fleet:
			filled += ship.mods.size()
			slots += int(campaign.z0(campaign.HULLS[ship.tpl].get("slots")))
		book.s3_boss = {"funds": _purse(), "ships": run.fleet.size(), "slots_filled": filled, "slots": slots}

	func close() -> void:
		page.end = _purse()
		book.end = _purse()
		if float(run.get(other_key, 0.0)) != 0.0:
			book.unexplained.append({"action": "stray " + other_key, "sector": int(run.sector), "amount": float(run[other_key])})

	## start + income - spend - end, plus anything unexplained. Zero when the books balance, per sector and for the run.
	static func gap(economy: Dictionary) -> float:
		var worst := 0.0
		for entry in economy.unexplained:
			worst += absf(entry.amount)
		var carried: float = economy.start
		for id in economy.sectors:
			var sector: Dictionary = economy.sectors[id]
			worst += absf(sector.start - carried)
			carried = sector.start + _sum(sector.income) - _sum(sector.spend)
			worst += absf(carried - sector.end)
		return worst + absf(carried - economy.end)

	static func _sum(lines: Dictionary) -> float:
		var total := 0.0
		for id in lines:
			total += lines[id]
		return total

	func _purse() -> float:
		return float(campaign.z0(run.get(purse_key)))

	func _open_sector() -> void:
		page = {"start": _purse(), "income": {}, "spend": {}, "end": _purse(), "ships_lost": 0, "hunter": null, "boss": null}
		for id in INCOME: page.income[id] = 0.0
		for id in SPEND: page.spend[id] = 0.0
		book.sectors[str(int(run.sector))] = page

	func _look(action := "") -> Dictionary:
		return {"mark": _mark(action), "purse": _purse(), "held": _hunter_held(), "lost": int(campaign.z0(run.stats.get("lost"))),
			"uids": run.fleet.map(func(ship): return ship.uid), "toasts": campaign.toasts.size(),
			"sector": int(run.sector)}

	# The state an action that charges money changes when it goes through. The purse is left out on purpose: a refused purchase
	# and a refunded one leave it the same.
	func _mark(action: String) -> Variant:
		var stock = campaign.yard_node.get("stock") if campaign.yard_node is Dictionary else null
		match action:
			"buyHull", "restoreCore": return run.fleet.map(func(ship): return ship.uid)
			"repair", "repairAll": return run.fleet.map(func(ship): return float(ship.hp))
			"upgradeMk": return run.fleet.map(func(ship): return int(ship.mk))
			"buyMod": return stock.sold.size()
			"lateBuy": return [stock.late.bought.size(), campaign.jt(stock.late.cp)]
			"boonReroll": return int(campaign.z0(run.get("boonRerolls")))
			"factionVerb": return int(campaign.z0(run.get("verbUsed")))
			"eventChoice": return campaign.modal_d != null and campaign.modal_d.kind == "event_result"
		return null

	# What Hunters have taken in raids and not yet given back.
	func _hunter_held() -> float:
		var total := 0.0
		for hunter in run.get("hunters", {}).values():
			total += float(campaign.z0(hunter.get("loot")))
		return total

	# What the campaign says the action will cost or pay, before it runs: rows of [side, line, amount].
	func _quote(action: String, arg: String) -> Array:
		match action:
			"repair", "repairAll":
				return [["spend", "repair", _price(action, arg)]]
			"upgradeMk":
				return [["spend", "upgrades", _price(action, arg)]]
			"buyMod":
				return [["spend", "upgrades", _price(action, "", int(arg))]]
			"buyHull":
				return [["spend", "replace_ships" if owed > 0 else "new_ships", _price(action, arg)]]
			"restoreCore":
				return [["spend", "replace_ships", campaign.coreCost(run.cores[int(arg)])]]
			"lateBuy":
				for offer in campaign.lateShopOffers():
					if offer.id == arg: return [["spend", "market", float(offer.cost)]]
			"boonReroll":
				return [["spend", "rerolls", campaign.boonRerollCost()]]
			"sellConfirm":
				return [["income", "other", campaign.sellValue(campaign._ship(arg))]]
			"repairStop":
				for option in campaign.modal_d.data.options:
					if option.order == arg: return [["income", "other", float(option.credits)]]
			"eventChoice":
				return [["spend", "events", campaign.eventOptCost(campaign.cur_event.o[int(arg.get_slice(":", 0))])]]
			"factionVerb":
				var verb = campaign.verbFor()
				if verb != null and not campaign.verbFree(verb) and verb.get("cost") is Dictionary:
					return [["spend", "other", float(campaign.z0(verb.cost.get("cred")))]]
			"takeSalvage":
				var wreck: Dictionary = campaign.W.wrecks[int(arg.get_slice(":", 0))]
				var kind := arg.get_slice(":", 1)
				if kind == "cred" or not campaign.jt(wreck["yield"].get(kind)) \
						or (kind == "tow" and campaign.wreck_tow_over_cap(wreck)):
					return [["income", "salvage", float(wreck["yield"].cred)]]
		return []

	func _price(action: String, key: String, slot := -1) -> float:
		return float(Campaign.PreviewOp.plan(campaign, action, key, slot).price)

	# What the campaign said it paid while the action ran, in the messages it wrote.
	func _announced(action: String, was: Dictionary, quote: Array) -> Array:
		var messages: Array = campaign.toasts.slice(was.toasts)
		var rows := [["income", "other", _printed(SHORT_OFFER, messages)]]
		if action == "factionVerb":
			rows.append(["income", "other", _printed(PAYOUT, messages)])
		elif action == "eventChoice" and campaign.modal_d != null and campaign.modal_d.kind == "event_result":
			var lines: Array = campaign.modal_d.data.lines
			rows.append(["income", "events", _printed(PAYOUT, lines)])
			if lines.any(func(line): return "returned." in line):
				rows.append(["income", "events", quote[0][2]])   # no room for the ship, so its price comes back
		return rows

	# Books the named amounts. Whatever they do not add up to is unexplained, however small and whatever the action.
	func _settle(action: String, was: Dictionary, quote: Array) -> void:
		var left: float = _purse() - was.purse
		# Any step that moves the Hunter's clock can bring a raid, and beating him returns what he took.
		var raided: float = _hunter_held() - was.held
		var rows := [["spend", "other", maxf(0.0, raided)], ["income", "other", maxf(0.0, -raided)]]
		rows.append_array(_announced(action, was, quote))
		# A stated payout must arrive. A price is owed once the action goes through: the campaign can refuse a purchase, or open a
		# fight or a picker first.
		if not quote.is_empty() and (quote[0][0] == "income" or _mark(action) != was.mark):
			rows.append_array(quote)
		for row in rows:
			page[row[0]][row[1]] += row[2]
		left -= _total(rows)
		if left != 0.0:
			book.unexplained.append({"action": action, "sector": was.sector, "amount": left})
		var lost: int = int(campaign.z0(run.stats.get("lost"))) - was.lost
		page.ships_lost += lost
		owed = maxi(0, owed + lost - run.fleet.filter(func(ship): return not was.uids.has(ship.uid)).size())
		page.end = _purse()
		book.end = _purse()
		if int(run.sector) != was.sector:
			_open_sector()

	static func _total(rows: Array) -> float:
		var total := 0.0
		for row in rows:
			total += row[2] if row[0] == "income" else -row[2]
		return total

	func _battle_receipt(cfg: Dictionary) -> Array:
		var reward = run.get("reward")
		var receipt = reward.get("victory") if reward is Dictionary else null
		if not receipt is Dictionary:
			return []   # the last boss pays no money
		var pay := float(receipt.credits)
		return [["income", "battle_pay", pay],
			["income", "kill_biomass", float(receipt.econ.get("bio", pay)) - pay],
			["income", "cullet", float(receipt.econ.get("cullet", 0.0))],
			["income", "events", float(campaign.z0(cfg.get("winCred")))],
			["income", "map_spoils", _printed("(?:^|\\. )Spoils: \\+([\\d.]+) ", [receipt.extra])],
			["income", "salvage", _printed("Wreck scrap: \\+([\\d.]+) ", [receipt.extra])],
			["income", "salvage", _printed("\\+([\\d.]+) ", [receipt.get("salvage", "")])]]

	# Some payouts are stated only in text. If the wording changes, the amount turns up as unexplained.
	static func _printed(pattern: String, lines: Array) -> float:
		var total := 0.0
		var search := RegEx.create_from_string(pattern)
		for line in lines:
			for found in search.search_all(str(line)):
				total += float(found.get_string(1))
		return total


var campaign: Campaign
var battle: SimBattle
var bot: Bot
var policy: Policy
var record: Dictionary
var retreats: Dictionary
var persona: Persona
var ledger: Ledger
var alternating := true
# Compatibility for existing drivers. These inputs all use the game defaults.
var balance_pack := ""


static func valid_balance_pack(raw: String) -> bool:
	return raw.strip_edges().to_lower() in ["", "0", "off", "false", "pkg3a", "1"]


func _init(rules: Campaign, pilot_battle: SimBattle, pilot: Bot, is_alternating := true) -> void:
	campaign = rules
	battle = pilot_battle
	bot = pilot
	alternating = is_alternating
	battle.campaign_alternating = alternating
	policy = Policy.new(rules)
	policy.act = _act
	campaign.battle_mode = "external"
	campaign.battle_setup = battle.start_campaign
	campaign.fixed_clock = true


func new_record(faction: String, difficulty: String, admiral: String, seed: int, arm: String,
		cohort := "fresh") -> Dictionary:
	return {"faction": faction, "difficulty": difficulty, "admiral": admiral, "seed": seed, "arm": arm, "cohort": cohort,
		"terminal_reason": "engine_error", "sector": 1, "battles_fought": 0, "boss_fights": 0,
		"boss_credits": null, "boss_biomass": null, "shop_buys": {}, "abilities_fired": {},
		"enemy_abilities_fired": {}, "enemy_ai": SimBattle.new_enemy_ai(), "blast_stats": SimBattle.new_blast_stats(),
		"battle_timeouts": 0, "retreats": 0}


func play(row: Dictionary, log_decisions := false) -> void:
	record = row
	var id: String = row.get("persona", "baseline")
	persona = Persona.new(id, row.seed, log_decisions) if log_decisions or id != "baseline" else null
	bot.persona = persona
	policy.persona = persona
	if log_decisions:
		row.persona = id
		row.decisions = persona.decisions
		row.pace = persona.pace
	_play_campaign(row)
	bot.persona = null
	if ledger != null:
		ledger.close()
		row.economy = ledger.book
		ledger = null


# Every campaign action goes through here, the policy's too, so the ledger misses none.
func _act(action: String, arg = "") -> void:
	if ledger == null:
		campaign.act(action, arg)
	else:
		ledger.act(action, arg)


func _play_campaign(row: Dictionary) -> void:
	retreats = {}
	ledger = null
	campaign.META = campaign.defaultMeta()
	campaign.META.admirals[row.admiral] = true
	if row.get("cohort") == "playtest_unlock":
		campaign.META.opts.playtestAll = true
	campaign.ended = false
	campaign.B = null
	campaign.pending_battle = null
	campaign.W.clear()
	campaign.toasts.clear()
	campaign.tel_log.clear()
	battle.AI_LEVEL = row.difficulty
	battle.campaign_alternating = alternating
	campaign.rng.rnd_seed(row.seed)
	campaign.picked_faction = row.faction
	campaign.picked_admiral = row.admiral
	var raw_pack := balance_pack if not balance_pack.is_empty() else OS.get_environment("BALANCE_PACK")
	if not valid_balance_pack(raw_pack):
		row.error = "Unknown BALANCE_PACK: " + raw_pack + " (use pkg3a, 1, 0 or leave it unset)."
		printerr(row.error)
		return
	_act("startRun")
	if campaign.RUN == null or campaign.page.kind != "aspect":
		row.error = "Campaign could not start."
		return
	ledger = Ledger.new(campaign)
	var aspects: Array = campaign.page.data.opts
	var aspect := policy.pick_effect(aspects, campaign.ASPECTS)
	_pick("aspect", aspects, aspect)
	_act("pickAspect", aspect)
	for step in range(RUN_STEP_LIMIT):
		if campaign.ended:
			row.terminal_reason = "won" if campaign.page.data.victory else "lost"
			if persona != null:
				policy.lineage(row.admiral)
			return
		row.sector = int(campaign.RUN.sector)
		if campaign.pending_battle != null:
			var stop := _fight()
			if not stop.is_empty():
				row.terminal_reason = stop
				return
		elif campaign.modal_d != null:
			if not _modal(campaign.modal_d):
				row.error = "Unhandled campaign modal: " + str(campaign.modal_d.kind)
				return
		elif campaign.page.kind == "shipyard":
			policy.shop(campaign.page.data.node, _buy)
		elif campaign.page.kind == "map":
			policy.maybe_verb()
			var available := campaign.availableNodes()
			if available.is_empty():
				row.error = "No available route nodes."
				return
			var id := policy.choose_node(available, retreats)
			if retreats.get(id, 0) >= RETREAT_LIMIT:
				campaign.endRun(false, true)
				row.terminal_reason = "bot_concession"
				return
			if persona != null and available.size() > 1:
				_pick("map", available.map(func(key): return campaign.findNode(key).type), campaign.findNode(id).type)
			_act("enterNode", id)
		else:
			row.error = "Unhandled campaign page: " + str(campaign.page.kind)
			return
	row.error = "Campaign step limit reached."
	row.terminal_reason = "timeout"


func _fight() -> String:
	var cfg: Dictionary = campaign.pending_battle
	var run: Dictionary = campaign.RUN
	var boss: bool = cfg.kind == "boss"
	record.battles_fought += 1
	if boss:
		record.boss_fights += 1
		if run.sector == 3:
			record.boss_credits = run.credits
			record.boss_biomass = run.get("bio", 0)
			ledger.enter_last_boss()
	battle.fight(bot, alternating)
	if not battle.not_ported.is_empty():
		record.error = battle.not_ported
		return "engine_error"
	SimBattle.add_counts(record.abilities_fired, battle.player_abilities_fired())
	SimBattle.add_counts(record.enemy_abilities_fired, battle.enemy_abilities)
	SimBattle.add_counts(record.enemy_ai, battle.enemy_ai)
	SimBattle.add_counts(record.blast_stats, battle.blast_stats)
	if persona != null and persona.logging:
		var rounds := mini(int(battle.B.round), SimBattle.MAX_ROUNDS)
		persona.pace.rounds += rounds
		persona.pace.idle_rounds += rounds - bot.firing_rounds.size()
	var result = "retreat" if bot.withdrew else battle.B.over
	var timed_out := not battle.jt(result)
	if timed_out:
		record.battle_timeouts += 1
		# Muse treats a non-boss timeout as a retreat, and a boss timeout as a loss.
		result = "loss" if boss else "retreat"
	if result not in ["win", "loss", "retreat"]:
		record.error = "Unexpected battle result: " + str(result)
		return "engine_error"
	ledger.finish_battle(cfg, result, battle.B)
	if timed_out and boss:
		return "timeout"
	if not campaign.ended and battle.B.get("campaignResult") == "retreat":
		var id: String = cfg.node
		retreats[id] = retreats.get(id, 0) + 1
		record.retreats += 1
	return ""


func _pick(group: String, offered: Array, chosen: String) -> void:
	if persona != null:
		persona.pick(group, offered, chosen)


func _modal(modal: Dictionary) -> bool:
	var data: Dictionary = modal.data
	match modal.kind:
		"intro", "event_result":
			_act("closeModal")
		"sector":
			_act(modal.acts[0][0])
		"eatCore":
			var core := policy.pick_core(data.cores)
			_pick("core", data.cores + ["refuse"], core)
			if core == "refuse":
				_act("refuseCoreEat")
			else:
				_act("eatCore", core)
		"event":
			var choice := policy.choose_event(data.ev.o, modal.acts)
			if persona != null and not choice.is_empty():
				var offered := []
				for action in modal.acts:
					if action[0] == "eventChoice" and action[2]:
						offered.append(_event_id(data.ev, int(action[1])))
				_pick("event", offered, _event_id(data.ev, int(choice)))
			if choice.is_empty():
				# The baseline passes a stop with no legal options.
				campaign.completeNode()
				campaign.mapScreen()
			else:
				_act("eventChoice", choice)
		"relic_pick":
			var idx: int = maxi(0, data.relics.size() - 1)
			_act("eventChoice", "%d:%d" % [int(data.i), idx])
		"repair_stop":
			var repair := policy.repair_stop(data.options)
			_pick("repair_stop", data.options.filter(func(o): return o.get("overfeed", 1.0) > 0.0).map(func(o): return o.order), repair)
			_act("repairStop", repair)
		"victory":
			if data.wrecks.is_empty():
				_act("rewardNext")
			elif persona != null:
				policy.salvage(data.wrecks)
			else:
				var yield_data: Dictionary = data.wrecks[0]["yield"]
				var kind := "mod" if yield_data.get("mod") else ("tow" if yield_data.get("tow") else "cred")
				_act("takeSalvage", "0:" + kind)
		"boon":
			var options: Array = data.offer.map(func(card): return card.id)
			for action in modal.acts:
				if action[0] == "boonReroll" and action[2]:
					options.append("reroll")
					if persona != null and persona.id == "gambler" and not data.offer.any(func(card): return card.r >= 2):
						_pick("boon", options, "reroll")
						_act("boonReroll", action[1])
						return true
			var pick := policy.pick_boon(data.offer)
			_pick("boon", options, data.offer[pick].id)
			_act("takeBoon", pick)
		"mod":
			var module := policy.pick_module(data.opts)
			_pick("module", data.opts, module)
			_act("takeMod", module)
		"relic":
			var relic := policy.pick_relic(data.opts)
			_pick("relic", data.opts, relic)
			_act("takeRelic", relic)
		"promotions":
			var ship: Dictionary = data.ships[0]
			var perk := policy.pick_effect(ship.cap.offer, campaign.PERKS)
			_pick("perk", ship.cap.offer, perk)
			_act("takePerk", ship.uid + ":" + perk)
		_:
			return false
	return true


func _event_id(event: Dictionary, index: int) -> String:
	return "%s/%s" % [event.get("id", event.get("t", "story")), event.o[index].get("k", index)]


func _buy(action: String, arg, kind: String) -> void:
	var run: Dictionary = campaign.RUN
	var funds: float = run.credits + run.get("bio", 0)
	_act(action, arg)
	if run.credits + run.get("bio", 0) < funds:
		record.shop_buys[kind] = record.shop_buys.get(kind, 0) + 1
