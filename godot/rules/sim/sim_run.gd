extends RefCounted
## Plays a whole campaign through Campaign.act and the existing battle pilot.

const Campaign = preload("res://campaign/campaign.gd")
const SimBattle = preload("res://rules/sim/sim_battle.gd")
const Bot = preload("res://rules/sim/sim_bot.gd")
const Policy = preload("res://rules/sim/sim_run_policy.gd")
const Persona = preload("res://rules/sim/sim_personas.gd")
const RUN_STEP_LIMIT := 800
const RETREAT_LIMIT := 3

var campaign: Campaign
var battle: SimBattle
var bot: Bot
var policy: Policy
var record: Dictionary
var retreats: Dictionary
var persona: Persona
# Issue 4049 Package 3A: "pkg3a" plays every run with the Balance test pack. balance_sim.gd sets it from BALANCE_PACK; a driver
# that leaves it empty reads BALANCE_PACK itself. A typo in either stops the run before it starts (row.error), as balance_sim.gd
# stops on one.
var balance_pack := ""


func _init(rules: Campaign, pilot_battle: SimBattle, pilot: Bot) -> void:
	campaign = rules
	battle = pilot_battle
	bot = pilot
	policy = Policy.new(rules)
	campaign.battle_mode = "external"
	campaign.battle_setup = battle.start_campaign
	campaign.fixed_clock = true


func new_record(faction: String, difficulty: String, admiral: String, seed: int, arm: String) -> Dictionary:
	return {"faction": faction, "difficulty": difficulty, "admiral": admiral, "seed": seed, "arm": arm,
		"terminal_reason": "engine_error", "sector": 1, "battles_fought": 0, "boss_fights": 0,
		"boss_credits": null, "boss_biomass": null, "shop_buys": {}, "abilities_fired": {},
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


func _play_campaign(row: Dictionary) -> void:
	retreats = {}
	campaign.META = campaign.defaultMeta()
	campaign.META.admirals[row.admiral] = true
	campaign.ended = false
	campaign.B = null
	campaign.pending_battle = null
	campaign.W.clear()
	campaign.toasts.clear()
	campaign.tel_log.clear()
	battle.AI_LEVEL = row.difficulty
	campaign.rng.rnd_seed(row.seed)
	campaign.picked_faction = row.faction
	campaign.picked_admiral = row.admiral
	var raw_pack := balance_pack if not balance_pack.is_empty() else OS.get_environment("BALANCE_PACK")
	var pack := SimBattle.parse_balance_pack(raw_pack)
	if pack == "__invalid__":   # the same parser and words as balance_sim.gd: a typo never plays an unpacked campaign
		row.error = "Unknown BALANCE_PACK: " + raw_pack + " (use pkg3a, 1, 0 or leave it unset)."
		printerr(row.error)
		return
	campaign.balance_pack_choice = pack == SimBattle.BALANCE_PACK_ID
	campaign.act("startRun")
	if campaign.RUN == null or campaign.page.kind != "aspect":
		row.error = "Campaign could not start."
		return
	var aspects: Array = campaign.page.data.opts
	var aspect := policy.pick_effect(aspects, campaign.ASPECTS)
	_pick("aspect", aspects, aspect)
	campaign.act("pickAspect", aspect)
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
			campaign.act("enterNode", id)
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
	battle.fight(bot, true)
	if not battle.not_ported.is_empty():
		record.error = battle.not_ported
		return "engine_error"
	var fired := battle.player_abilities_fired()
	for id in fired:
		record.abilities_fired[id] = record.abilities_fired.get(id, 0) + fired[id]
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
	campaign.finish_battle(result, battle.B)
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
			campaign.act("closeModal")
		"sector":
			campaign.act(modal.acts[0][0])
		"eatCore":
			var core := policy.pick_core(data.cores)
			_pick("core", data.cores + ["refuse"], core)
			if core == "refuse":
				campaign.act("refuseCoreEat")
			else:
				campaign.act("eatCore", core)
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
				campaign.act("eventChoice", choice)
		"relic_pick":
			var idx: int = maxi(0, data.relics.size() - 1)
			campaign.act("eventChoice", "%d:%d" % [int(data.i), idx])
		"repair_stop":
			var repair := policy.repair_stop(data.options)
			_pick("repair_stop", data.options.filter(func(o): return o.get("overfeed", 1.0) > 0.0).map(func(o): return o.order), repair)
			campaign.act("repairStop", repair)
		"prize":
			if persona != null:
				for prize in data.rows:
					var opts := ["strip"]
					if prize.room: opts.append("add")
					if prize.allow_ransom: opts.append("ransom")
					_pick("prize", opts, prize.k)
			campaign.act("prizeConfirm")
		"victory":
			if data.wrecks.is_empty():
				campaign.act("rewardNext")
			elif persona != null:
				policy.salvage(data.wrecks)
			else:
				var yield_data: Dictionary = data.wrecks[0]["yield"]
				var kind := "mod" if yield_data.get("mod") else ("tow" if yield_data.get("tow") else "cred")
				campaign.act("takeSalvage", "0:" + kind)
		"boon":
			var options: Array = data.offer.map(func(card): return card.id)
			for action in modal.acts:
				if action[0] == "boonReroll" and action[2]:
					options.append("reroll")
					if persona != null and persona.id == "gambler" and not data.offer.any(func(card): return card.r >= 2):
						_pick("boon", options, "reroll")
						campaign.act("boonReroll", action[1])
						return true
			var pick := policy.pick_boon(data.offer)
			_pick("boon", options, data.offer[pick].id)
			campaign.act("takeBoon", pick)
		"mod":
			var module := policy.pick_module(data.opts)
			_pick("module", data.opts, module)
			campaign.act("takeMod", module)
		"relic":
			var relic := policy.pick_relic(data.opts)
			_pick("relic", data.opts, relic)
			campaign.act("takeRelic", relic)
		"promotions":
			var ship: Dictionary = data.ships[0]
			var perk := policy.pick_effect(ship.cap.offer, campaign.PERKS)
			_pick("perk", ship.cap.offer, perk)
			campaign.act("takePerk", ship.uid + ":" + perk)
		_:
			return false
	return true


func _event_id(event: Dictionary, index: int) -> String:
	return "%s/%s" % [event.get("id", event.get("t", "story")), event.o[index].get("k", index)]


func _buy(action: String, arg, kind: String) -> void:
	var run: Dictionary = campaign.RUN
	var funds: float = run.credits + run.get("bio", 0)
	campaign.act(action, arg)
	if run.credits + run.get("bio", 0) < funds:
		record.shop_buys[kind] = record.shop_buys.get(kind, 0) + 1
