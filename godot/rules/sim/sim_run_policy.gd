extends RefCounted
## Muse Monte Carlo baseline (driver.js, policies.js) with the late-run sim_1178.js picks.

const Campaign = preload("res://campaign/campaign.gd")
const Persona = preload("res://rules/sim/sim_personas.gd")
const JSM = Campaign.JSM

var campaign: Campaign
var persona: Persona


func _init(rules: Campaign) -> void:
	campaign = rules


func choose_node(available: Array, retreats: Dictionary) -> String:
	var hp: float = fleet_health().fraction
	if persona != null and persona.id == "casual":
		for ship in campaign.RUN.fleet:
			hp = minf(hp, ship.hp / float(campaign.derive(ship).maxHp))
	return _best(available, func(id):
		var node: Dictionary = campaign.findNode(id)
		return _node_score(node, hp) - 100 * retreats.get(id, 0))


func _node_score(node: Dictionary, hp: float) -> float:
	var run: Dictionary = campaign.RUN
	var score: float = {"elite": 50, "boss": 45, "battle": 32, "shipyard": 26, "event": 20,
		"drydock": 14, "field": 14}.get(node.type, 0)
	if node.type == "shipyard":
		score += 8 if run.credits > 180 else 0
		if run.sector >= 3 and run.credits >= 300:
			score += 40
	if 1.0 - hp > 0.45:
		score += {"drydock": 120, "field": 100, "shipyard": 90, "elite": -25}.get(node.type, 0)
	var reward: Dictionary = node.get("rw", {})
	match reward.get("k"):
		"boon":
			var held := 0
			for boon in run.boons:
				if campaign.BOONS[boon.id].get("p") == reward.p:
					held += 1
			score += 9 if held < 2 else 4
		"repair":
			score += 25 if 1.0 - hp > 0.2 else 0
		"cred": score += 3
		"mod": score += 5
	if persona != null:
		score += persona.route(node.type, hp, campaign.hullFunds())
		if persona.id == "gambler" and reward.get("k") == "boon":
			score += 35
	return score


func fleet_health() -> Dictionary:
	var hp := 0.0
	var max_hp := 0.0
	var missing := 0.0
	for ship in campaign.RUN.fleet:
		var hull: float = campaign.derive(ship).maxHp
		hp += maxf(0.0, ship.hp)
		max_hp += hull
		missing += hull - ship.hp
	return {"fraction": hp / max_hp if max_hp > 0.0 else 1.0, "missing": missing}


func repair_stop(options: Array) -> String:
	var by_id := {}
	for o in options:
		by_id[str(o.get("id", ""))] = o
	if persona != null:
		if persona.id == "gambler": return "stipend"
		if persona.id in ["turtle", "casual"]:
			if by_id.has("service"): return "service"
			if by_id.has("overfeed"): return "overfeed"
	var flag = campaign.flagshipOf()
	var flag_hp: float = maxf(0.0, flag.hp) / campaign.derive(flag).maxHp if flag != null else 1.0
	if by_id.has("service"):
		var extra_value: float = (float(by_id["service"].hp) - float(by_id["stipend"].hp)) / 2.0 * campaign.priceMult()
		return "service" if extra_value > float(by_id["stipend"].credits) or fleet_health().fraction < 0.5 or flag_hp < 0.5 else "stipend"
	if by_id.has("overfeed") and persona != null and persona.id in ["brawler", "shark", "tactician"]:
		return "overfeed"
	if by_id.has("drill") and persona != null and persona.id in ["kiter", "capital", "swarm"]:
		return "drill"
	return "overfeed" if by_id.has("overfeed") else ("drill" if by_id.has("drill") else "stipend")


func maybe_verb() -> void:
	if not campaign.verbCanUse():
		return
	var run: Dictionary = campaign.RUN
	var verb: Dictionary = campaign.verbFor()
	var cost: Dictionary = campaign.or_(verb.get("cost"), {})
	var flag = campaign.or_(campaign.flagshipOf(), run.fleet[0])
	var no_cost := not campaign.jt(cost.get("cred")) and not campaign.jt(cost.get("mod")) and not campaign.jt(cost.get("xp"))
	if campaign.verbFree(verb) or no_cost \
			or (cost.get("cred", 0) and run.credits >= 300) \
			or (cost.get("mod", 0) and run.inventory.size() >= 2) \
			or (cost.get("xp", 0) and flag.cap.xp >= cost.xp + 30):
		campaign.act("factionVerb")


func choose_event(options: Array, acts: Array) -> String:
	var hp: float = fleet_health().fraction
	var available := acts.filter(func(action): return action[0] == "eventChoice" and action[2])
	var best = _best(available, func(action): return _event_score(options[int(action[1])].get("r"), hp))
	if best == null:
		return ""
	var id: String = best[1]
	var outcome = options[int(id)].get("r")
	# The browser bot paid the newest relic when the option required one.
	if outcome is Dictionary and outcome.get("payRelic", false) and campaign.RUN.relics.size() > 1:
		id += ":" + str(campaign.RUN.relics.size() - 1)
	return id


func _event_score(outcome, hp: float) -> float:
	var r: Dictionary = outcome if outcome is Dictionary else {}
	var missing := 1.0 - hp
	var score: float = r.get("cred", 0) + r.get("xp", 0) * 2 + r.get("xpLow", 0) + r.get("xpTop", 0)
	score += (r.get("healAll", 0) * 300 + (80 if r.get("repairOne") else 0)) * missing
	score += float(r.get("overfeed", 0)) * 220.0
	score += 120 if r.get("relic") else 0
	score += 60 if r.get("mod") or r.get("modId") else 0
	score += 150 if r.get("ship") or r.get("shipRaw") else 0
	score += 100 if r.get("upgradeOne") else 0
	score += 40 if r.get("nemIntel") else 0
	score -= r.get("cost", 0) + r.get("dmgAll", 0) * 400 + r.get("dmgOne", 0) * 150 + r.get("dmgBig", 0) * 200
	score -= 130 if r.get("payRelic") else 0
	score -= 50 if r.get("payXp") else 0
	score -= 60 if r.get("payMod") else 0
	score -= 70 if r.get("loseMod") else 0
	score -= 10 if r.get("gamble") else 0
	if r.get("fight"):
		score += 60 if hp >= 0.7 else -200
	if persona != null:
		score += persona.risk(outcome)
	return score


func pick_effect(ids: Array, table: Dictionary) -> String:
	return _best(ids, func(id): return _fx_score(table[id].get("fx")))


func pick_boon(offer: Array) -> int:
	return _best(range(offer.size()), func(i):
		var card: Dictionary = offer[i]
		var boon: Dictionary = campaign.BOONS[card.id]
		var rank: int = int(card.get("r", 0))
		return rank * (40 if persona != null and persona.id == "gambler" else 3) + _fx_score(campaign.BOON_FX[card.id][rank]) \
			+ (2 if boon.get("duo") else 0) + (4 if boon.get("leg") else 0))


func pick_module(ids: Array) -> String:
	return _best(ids, func(id): return _fx_score(campaign.MODULES[id].get("fx")) + campaign.MODULES[id].cost / 100.0)


func pick_relic(ids: Array) -> String:
	return _best(ids, func(id):
		var relic: Dictionary = campaign.RELICS[id]
		var bonus := 0
		if persona != null:
			match persona.id:
				"gambler": bonus = 50 if id in ["lastlight", "banner", "mirror", "flankmark"] else 0
				"brawler": bonus = 50 if id == "ram" else 0
				"swarm": bonus = 50 if id == "spotter" else 0
				"turtle": bonus = 50 if id == "gunnery" else 0
		return bonus + _fx_score(relic.get("fx")) + _fx_score(relic.get("run")))


func _fx_score(effect) -> float:
	var score := persona.build_bonus(effect) if persona != null else 0.0
	if effect is Dictionary:
		for key in effect:
			var value = effect[key]
			if value is float or value is int or value is bool:
				score += absf(float(value)) * (30 if "Pct" in key else 2)
	return score


func _best(items: Array, score: Callable) -> Variant:
	var best = null
	var best_score := -INF
	for item in items:
		var value: float = score.call(item)
		if value > best_score:
			best_score = value
			best = item
	return best


func pick_core(cores: Array) -> String:
	if persona == null or persona.id not in ["shark", "gambler"]:
		return "refuse"
	return _best(cores, func(core):
		return -campaign.RUN.boons.filter(func(boon): return campaign.eatsCoreBoon(boon, core)).size())


func lineage(admiral: String) -> void:
	# A fresh profile usually has no available tree nodes. Never grant unlocks.
	if not campaign.lineageBetweenRuns():
		return
	for tier in range(4):
		var nodes := campaign.lineageNodes(admiral).filter(func(node): return node.state == "available")
		if nodes.is_empty():
			return
		var keys := nodes.map(func(node): return node.key)
		var choice := "skip"
		if persona.id != "baseline":
			var branch := "C" if persona.id in ["shark", "capital"] else "B" if persona.id == "swarm" else "A"
			choice = _best(nodes, func(node): return int(node.branch == branch) - 2 * int(node.waiting)).key
			if not campaign.lineagePick(choice):
				return
		persona.pick("tree", keys + ["skip"], choice)
		if choice == "skip":
			return


func _fit_target(id: String) -> Variant:
	var valid: Array = campaign.RUN.fleet.filter(func(ship): return campaign.canFitModule(ship, id))
	return _best(valid, func(ship):
		return campaign.HULLS[ship.tpl].cp + (10 if ship.uid == campaign.RUN.flagUid else 0))


func salvage(wrecks: Array) -> void:
	var choices := []
	for i in range(wrecks.size()):
		var loot: Dictionary = wrecks[i]["yield"]
		var cash := 40 if persona.id in ["capital", "novice"] else 0
		choices.append({"kind": "cred", "index": i, "score": loot.cred + cash})
		if loot.tow:
			choices.append({"kind": "tow", "index": i, "score": 120 if persona.id == "swarm" else 55})
		if loot.mod:
			choices.append({"kind": "mod", "index": i, "score": 20})
			var ship = _fit_target(loot.mod)
			if ship != null:
				var value := 60.0 + _fx_score(campaign.MODULES[loot.mod].fx)
				choices.append({"kind": "fit", "index": i, "score": value, "uid": ship.uid})
	var pick: Dictionary
	if persona.id == "baseline":
		var first: Dictionary = wrecks[0]["yield"]
		pick = {"index": 0, "kind": "mod" if first.mod else ("tow" if first.tow else "cred")}
	else:
		pick = _best(choices, func(option): return option.score)
	persona.pick("salvage", choices.map(func(option): return option.kind), pick.kind)
	if pick.kind == "fit":
		campaign.act("fitWreckRefit", "%d:%s" % [pick.index, pick.uid])
	else:
		campaign.act("takeSalvage", "%d:%s" % [pick.index, pick.kind])


func shop(node: Dictionary, buy: Callable) -> void:
	if persona != null and persona.id != "baseline":
		_persona_shop(node, buy)
		return
	if persona != null and persona.logging:
		buy = _log_purchase.bind(buy)
	var run: Dictionary = campaign.RUN
	var stock: Dictionary = node.stock
	var pm := campaign.priceMult()
	if fleet_health().missing > 0:
		buy.call("repairAll", "", "repair")
	var hulls := JSM.ssort(stock.hulls.duplicate(), func(a, b):
		return campaign.HULLS[b].get("cp", 1) - campaign.HULLS[a].get("cp", 1))
	for id in hulls:
		var cost := JSM.jsround(campaign.HULLS[id].cost * pm)
		if campaign.hullFunds() - cost >= 40:
			buy.call("buyHull", id, "hull")
	# The late-run harness does all Chorus hull work on biomass before spending on refits.
	if run.fac == "chorus":
		_buy_marks(buy)
	for i in range(stock.mods.size()):
		var id: String = stock.mods[i]
		var cost := JSM.jsround(campaign.MODULES[id].cost * pm)
		# Paying with biomass can change which purse shopKey would select next.
		var purse := campaign.shopKey(cost)
		var funds: float = run[purse]
		if not stock.sold.has(i) and funds - cost >= 120:
			buy.call("buyMod", i, "mod")
			if run[purse] < funds:
				_fit_module(id)
	if run.fac != "chorus":
		_buy_marks(buy)
	_late_market(buy)
	if persona != null:
		_log_yard("leaveYard", "")
	campaign.act("leaveYard")


func _buy_marks(buy: Callable) -> void:
	var run: Dictionary = campaign.RUN
	var ships := JSM.ssort(run.fleet.duplicate(), func(a, b):
		if (a.uid == run.flagUid) != (b.uid == run.flagUid):
			return -1 if a.uid == run.flagUid else 1
		return campaign.HULLS[b.tpl].get("cp", 1) - campaign.HULLS[a.tpl].get("cp", 1))
	for ship in ships:
		if ship.mk < 3 and campaign.hullFunds() - campaign.mkCost(ship) >= 250:
			buy.call("upgradeMk", ship.uid, "mk")


func _fit_module(id: String) -> void:
	var run: Dictionary = campaign.RUN
	var index: int = run.inventory.find(id)
	var need = campaign.MODULES[id].get("only")
	for ship in run.fleet:
		var hull: Dictionary = campaign.HULLS[ship.tpl]
		if ship.mods.size() < hull.slots and (not campaign.jt(need) or hull.get("ab") == need):
			if persona != null and campaign.canFitModule(ship, id):
				_log_yard("equip", "%d:%s" % [index, ship.uid])
			campaign.act("equip", "%d:%s" % [index, ship.uid])
			return


func _late_market(buy: Callable) -> void:
	var run: Dictionary = campaign.RUN
	var cores: Array = run.get("cores", [])
	for i in range(cores.size() - 1, -1, -1):
		buy.call("restoreCore", i, "core")
	for attempt in range(4):
		var offers := campaign.lateShopOffers()
		var reserve := ceilf(fleet_health().missing / 2.0 * campaign.priceMult())
		var affordable := offers.filter(func(o): return o.ok and run.credits - o.cost >= reserve)
		if affordable.is_empty():
			break
		var offer: Dictionary = _best(affordable, func(o): return o.value)
		buy.call("lateBuy", offer.id, "late_" + offer.kind)


const YARD_KINDS := {"buyHull": "buy", "repair": "repair", "repairAll": "repair",
	"upgradeMk": "upgrade", "sellShip": "decommission", "buyMod": "refit", "equip": "refit",
	"lateBuy": "market", "restoreCore": "restore", "leaveYard": "leave"}


func _yard_options() -> Array:
	var options: Array = campaign.page.acts.filter(func(a): return a[2] and YARD_KINDS.has(a[0]))
	var inventory: Array = campaign.RUN.inventory
	for index in range(inventory.size()):
		var target = _fit_target(inventory[index])
		if target != null:
			options.append(["equip", "%d:%s" % [index, target.uid]])
	return options


func _log_purchase(action: String, arg, kind: String, buy: Callable) -> void:
	_log_yard(action, str(arg))
	buy.call(action, arg, kind)


func _log_yard(action: String, arg: String) -> void:
	var options := _yard_options()
	# The reference policy also tries purchases rejected by CP, price or Mk gates.
	if action == "equip" or options.any(func(a): return a[0] == action and a[1] == arg):
		persona.pick("shipyard", options.map(func(a): return YARD_KINDS[a[0]]), YARD_KINDS[action])


func _persona_shop(node: Dictionary, buy: Callable) -> void:
	# Re-read live enabled actions after every transaction. Never buy and resell in a loop.
	var initial: Array = campaign.RUN.fleet.map(func(ship): return ship.uid)
	for step in range(64):
		var options := _yard_options()
		var choice: Array = _best(options, func(a): return _yard_score(a[0], a[1], node.stock, initial))
		var action: String = choice[0]
		var arg: String = choice[1]
		persona.pick("shipyard", options.map(func(a): return YARD_KINDS[a[0]]), YARD_KINDS[action])
		match action:
			"leaveYard":
				campaign.act(action)
				return
			"sellShip":
				campaign.act(action, arg)
				campaign.act("sellConfirm", arg)
			"equip":
				campaign.act(action, arg)
			_:
				var kind: String = {"buyHull": "hull", "upgradeMk": "mk", "buyMod": "mod",
					"restoreCore": "core", "lateBuy": "late_" + arg.get_slice(":", 0)}.get(action, YARD_KINDS[action])
				buy.call(action, arg, kind)
	push_error("Shipyard action limit reached")
	campaign.act("leaveYard")


func _yard_score(action: String, arg: String, stock: Dictionary, initial: Array) -> float:
	var run: Dictionary = campaign.RUN
	var style := persona.id
	var ship = campaign._ship(arg) if action in ["sellShip", "upgradeMk", "repair"] else null
	match action:
		"leaveYard": return 0
		"equip": return 500
		"repair":
			if style == "casual" and ship.hp < campaign.derive(ship).maxHp * 0.75:
				return 300
		"repairAll":
			if style == "gambler": return -1
			if style == "shark": return 170 if fleet_health().fraction < 0.65 else 35
			if style == "novice": return 25
			if style == "casual": return -1
			return 220
		"restoreCore": return 150
		"sellShip":
			if style not in ["shark", "capital"] or ship.uid == run.flagUid or not initial.has(arg):
				return -1
			if run.fleet.size() <= 2 or campaign.HULLS[ship.tpl].cp > 2 or ship.mk > 1:
				return -1
			if style == "shark" and ship.hp < campaign.derive(ship).maxHp * 0.45:
				return 280
			var room: float = campaign.commandCap() - campaign.fleetCP()
			for tpl in stock.hulls:
				var hull: Dictionary = campaign.HULLS[tpl]
				if hull.cp >= 3 and hull.cp > room and hull.cp <= room + campaign.HULLS[ship.tpl].cp \
						and campaign.hullFunds() + campaign.sellValue(ship) >= ceilf(hull.cost * campaign.priceMult()):
					return 115
		"buyHull":
			return _hull_score(campaign.HULLS[arg])
		"upgradeMk":
			if style == "swarm": return -1
			if style == "capital" and campaign.HULLS[ship.tpl].cp < 3: return -1
			if style == "shark" and ship.uid == run.flagUid: return 180
			if style == "tactician" and campaign.fleetCP() < campaign.commandCap() - 1: return -1
			return 55 + (12 if ship.uid == run.flagUid else 0) + campaign.HULLS[ship.tpl].cp
		"buyMod":
			if style in ["swarm", "capital", "novice"]: return -1
			var id: String = stock.mods[int(arg)]
			var target = _fit_target(id)
			if target == null: return -1
			var bonus := _fx_score(campaign.MODULES[id].fx)
			if style == "shark" and target.uid == run.flagUid: return 200 + bonus
			return 45 + bonus
		"lateBuy":
			if arg == "cp": return 125 if style == "swarm" else 30
			return 150 if style == "gambler" else 48
	return -1


func _hull_score(hull: Dictionary) -> float:
	match persona.id:
		"novice": return 100 + hull.cost
		"capital": return 120 + hull.cp if hull.cp >= 3 else -1
		"swarm":
			if hull.get("ab") == "launch": return 140
			return 125 - hull.cp * 8 if hull.cp <= 2 else -1
		"brawler", "kiter":
			var score := 90.0
			for gun in hull.w:
				if gun[0] == "flak": continue
				if persona.id == "brawler" and (gun[0] in ["torp", "htorp", "startorp", "scatter"] or campaign.W_[gun[0]].r <= 4):
					score += 12
				if persona.id == "kiter" and (gun[0] in ["lance", "nlance"] or campaign.W_[gun[0]].r >= 6):
					score += 12
			return score
		"tactician": return 90 + (hull.hp + hull.get("sh", 0)) / float(hull.cost) * 10 + hull.cp
	return 90 + hull.cp
