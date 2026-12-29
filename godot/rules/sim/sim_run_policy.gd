extends RefCounted
## Muse Monte Carlo baseline (driver.js, policies.js) with the late-run sim_1178.js picks.

const Campaign = preload("res://campaign/campaign.gd")
const Persona = preload("res://rules/sim/sim_personas.gd")
const JSM = Campaign.JSM
const MINMAX_FX := {"prismPierce": 130.0, "bossVolley": 120.0, "mawFeed": 120.0, "ramPct": 110.0, "ramHeal": 110.0, "bracePlus": 100.0, "lineGuard": 105.0, "stillPct": 95.0, "huntPct": 100.0, "spill": 100.0, "sqIgnite": 95.0, "sqIon": 110.0, "broadIgnite": 95.0, "momIgnite": 95.0, "momPct": 95.0, "hullRegenPct": 120.0, "lancePct": 110.0, "broadPct": 105.0, "torpPct": 100.0, "sqPct": 105.0, "armor": 115.0, "hpPct": 85.0, "shPct": 85.0, "regenPct": 75.0, "rearPct": 90.0, "ionPlus": 95.0, "ionLance": 48.0, "lanceSure": 52.0, "endless": 50.0, "juggBrace": 48.0, "bastion": 44.0, "lastStand": 42.0, "stormWard": 40.0, "pyreNova": 45.0, "foldOpen": 48.0, "claimSurge": 26.0, "bossCp": 35.0, "cdMod": 32.0, "hangar": 32.0, "spareWings": 22.0, "battShots": 35.0, "chainBoom": 0.9, "breakBoom": 3.0, "arcShort": 3.2, "ramArc": 2.2, "riposte": 2.5, "ramGuard": 35.0, "ramCap": 85.0, "bossCmd": 32.0, "feast": 95.0, "chaser": 85.0, "relayCover": 85.0, "flakPlus": 18.0, "speed": 18.0, "turns": 14.0, "torpCd": 24.0}

var campaign: Campaign
var persona: Persona
# The run driver swaps in its ledger here so it sees every action that can touch the purse.
var act: Callable


func _init(rules: Campaign) -> void:
	campaign = rules
	act = rules.act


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
		"drydock": 14}.get(node.type, 0)
	if node.type == "shipyard":
		score += 8 if campaign.hullFunds() > 180 else 0
		if run.sector >= 3 and campaign.hullFunds() >= 300:
			score += 40
	if 1.0 - hp > 0.45:
		score += {"drydock": 120, "shipyard": 90, "elite": -25}.get(node.type, 0)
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
		elif persona.id in ["aggro", "kite"]: score += ((95.0 if campaign.hunterNodeIs(node) else 0.0) + (25.0 if node.type == "elite" and 1.0 - hp > 0.45 and hp >= 0.35 else 0.0)) if persona.id == "aggro" else (-45.0 if campaign.hunterNodeIs(node) else 0.0)
		elif persona.id == "minmax" and reward.get("k") == "boon" and reward.get("p") in _target_patrons(): score += 40.0
		elif persona.id in ["econ_hoard", "econ_spend"]: score += (45.0 if reward.get("k") == "cred" else 0.0) if persona.id == "econ_hoard" else (15.0 if reward.get("k") in ["mod", "boon"] else 0.0)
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
	if options[0].order == "overfeed":
		if persona != null and persona.id in ["gambler", "novice", "econ_hoard"]: return "stipend"
		if persona != null and persona.id in ["turtle", "casual", "kite", "econ_spend", "aggro"] and options[0].overfeed > 0.0: return "overfeed"
		return "drill"
	if persona != null:
		var frac: float = fleet_health().fraction
		if persona.id == "gambler" or (persona.id == "novice" and frac >= 0.25) or (persona.id == "econ_hoard" and frac >= 0.35): return "stipend"
		if persona.id == "aggro": return "drill" if frac >= 0.45 else "service"
		if persona.id in ["turtle", "casual", "kite", "econ_spend"] and fleet_health().missing > 0: return "service"
	var flag = campaign.flagshipOf()
	var flag_hp: float = maxf(0.0, flag.hp) / campaign.derive(flag).maxHp if flag != null else 1.0
	var extra_value: float = (options[0].hp - options[1].hp) / 2.0 * campaign.priceMult()
	return "service" if extra_value > options[1].credits or fleet_health().fraction < 0.5 or flag_hp < 0.5 else "stipend"


func maybe_verb() -> void:
	if not campaign.verbCanUse():
		return
	var run: Dictionary = campaign.RUN
	var verb: Dictionary = campaign.verbFor()
	var cost: Dictionary = campaign.or_(verb.get("cost"), {})
	var flag = campaign.or_(campaign.flagshipOf(), run.fleet[0])
	var no_cost := not campaign.jt(cost.get("cred")) and not campaign.jt(cost.get("mod")) and not campaign.jt(cost.get("xp"))
	var cred_min: float = INF if persona != null and persona.id == "econ_hoard" else (float(cost.get("cred", 0)) if persona != null and persona.id == "econ_spend" else (float(cost.get("cred", 0)) + 120.0 if persona != null and persona.id == "minmax" else 300.0))
	if campaign.verbFree(verb) or no_cost \
			or (cost.get("cred", 0) and campaign.hullFunds() >= cred_min) \
			or (cost.get("mod", 0) and run.inventory.size() >= 2) \
			or (cost.get("xp", 0) and flag.cap.xp >= cost.xp + 30):
		act.call("factionVerb")


func choose_event(options: Array, acts: Array) -> String:
	var hp: float = fleet_health().fraction
	var available := acts.filter(func(action): return action[0] == "eventChoice" and action[2])
	var best = _best(available, func(action): return _event_score(options[int(action[1])].get("r"), hp))
	if best == null:
		return ""
	# The event accepts only its option index. The relic picker asks for payment next.
	return best[1]


func _event_score(outcome, hp: float) -> float:
	var r: Dictionary = outcome if outcome is Dictionary else {}
	var missing := 1.0 - hp
	var score: float = r.get("cred", 0) + r.get("xp", 0) * 2 + r.get("xpLow", 0) + r.get("xpTop", 0)
	score += (r.get("healAll", 0) * 300 + (80 if r.get("repairOne") else 0)) * missing
	score += 120 if r.get("relic") else 0
	score += 60 if r.get("mod") or r.get("modId") else 0
	score += 150 if r.get("ship") or r.get("shipRaw") else 0
	score += 100 if r.get("upgradeOne") else 0
	score += 40 if r.get("hunterIntel") else 0
	score -= r.get("hunterClock", 0) * 10
	score += (25 if r.get("dmgPctUp") else 0) - (25 if r.get("dmgPctDown") else 0)
	score += (20 if r.get("power") else 0) + (40 if r.get("wingPerk") else 0)
	score -= r.get("cost", 0) + r.get("dmgAll", 0) * 400 + r.get("dmgOne", 0) * 150 + r.get("dmgBig", 0) * 200
	score -= 130 if r.get("payRelic") else 0
	score -= 50 if r.get("payXp") else 0
	score -= 60 if r.get("payMod") else 0
	score -= 70 if r.get("loseMod") else 0
	score -= 10 if r.get("gamble") else 0
	if r.get("fight"):
		score += 60 if hp >= 0.7 else -200
	if persona != null:
		score += persona.risk(outcome, hp)
	return score


func pick_effect(ids: Array, table: Dictionary) -> String:
	return _best(ids, func(id): return _fx_score(table[id].get("fx")))


func pick_boon(offer: Array) -> int:   # issue 4049 Package 2A: no Decline, so the best card is always taken
	var targets := _target_patrons() if persona != null and persona.id == "minmax" else []
	return _best(range(offer.size()), func(i):
		var card: Dictionary = offer[i]
		var boon: Dictionary = campaign.BOONS[card.id]
		var rank: int = int(card.get("r", 0))
		if persona != null and persona.id == "minmax":
			var p: Variant = boon.get("p"); var pb := (35.0 if not campaign.RUN.boons.any(func(b): return campaign.BOONS[b.id].get("p") == p) else 15.0) if p is String and p in targets else 0.0
			return rank * 14.0 + _minmax_fx_score(campaign.BOON_FX[card.id][rank]) + (90.0 if boon.get("duo") else 0.0) + (110.0 if boon.get("leg") else 0.0) + pb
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
				"aggro": bonus = 70 if id in ["b_claim", "b_daybreak", "b_maw", "ram", "banner"] else 0
				"kite": bonus = 65 if id in ["b_unsetting", "b_unfinished", "b_maw", "gunnery", "spotter", "lattice"] else 0
				"minmax": bonus = 85 if relic.get("boss") else (35 if (id == "ram" and campaign.fleetKit().has("ram")) or (id == "spotter" and campaign.fleetKit().has("sq")) or id in ["lattice", "gunnery", "flankmark"] else 0)
		return bonus + _fx_score(relic.get("fx")) + _fx_score(relic.get("run")))
func _target_patrons() -> Array:
	var run: Dictionary = campaign.RUN; var eaten: Variant = run.get("eatenCore"); var c := {}
	var live: Array = (run.get("patrons") if run.get("patrons") is Array else []).filter(func(p): return p is String and not p.is_empty() and p != eaten)
	for b in run.get("boons", []):
		var p: Variant = campaign.BOONS[b.id].get("p"); if p is String and not p.is_empty() and p != eaten and (live.is_empty() or p in live): c[p] = int(c.get(p, 0)) + 1
	var out: Array = c.keys(); out.sort_custom(func(a, b): return int(c[a]) > int(c[b]) or (int(c[a]) == int(c[b]) and str(a) < str(b)))
	var pref: Array = {"sunward": ["iron", "ember"], "meridian": ["storm", "star"], "hullbreakers": ["rook", "iron"], "chorus": ["hunger", "rook"], "glasswrights": ["star", "storm"], "eclipse": ["storm", "ember"]}.get(run.get("fac", ""), ["iron", "storm"])
	for p in (pref.filter(func(q): return q in live) + live if not live.is_empty() else pref):
		if out.size() < 2 and p not in out: out.append(p)
	return out.slice(0, 2)
func _minmax_fx_score(effect) -> float:
	if not (effect is Dictionary): return 0.0
	var kit: Dictionary = campaign.fleetKit() if campaign.RUN != null else {}; var s := 0.0; var m := false
	for k in effect:
		var v: Variant = effect[k]; if not (v is float or v is int or v is bool): continue
		s += absf(float(v)) * float(MINMAX_FX.get(k, 30.0 if "Pct" in k else 2.0))
		m = m or (k in ["lancePct", "ionLance", "lanceSure", "lanceRange"] and kit.has("lance")) or (k in ["ramPct", "ramGuard", "ramHeal", "ramArc", "juggBrace"] and kit.has("ram")) or (k in ["sqPct", "sqCrit", "sqIgnite", "sqIon", "hangar", "spareWings", "endless"] and kit.has("sq")) or (k in ["broadPct", "broadIgnite", "battShots", "stillPct"] and (kit.has("batt") or kit.has("broad"))) or (k in ["torpPct", "torpCd"] and kit.has("torp")) or (k in ["bracePlus", "bastion", "riposte"] and kit.has("brace"))
	return s * (1.35 if m else 1.0)
func _fx_score(effect) -> float:
	if persona != null and persona.id == "minmax": return _minmax_fx_score(effect)
	var score := persona.build_bonus(effect) if persona != null else 0.0
	if effect is Dictionary:
		for key in effect:
			var value = effect[key]
			if value is float or value is int or value is bool:
				score += absf(float(value)) * (30 if "Pct" in key else 2)
	return score + (persona.mistake() * 2.0 if persona != null and persona.id == "novice" else 0.0)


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
	if persona == null or persona.id not in ["shark", "gambler", "minmax"]:
		return "refuse"
	if persona.id == "minmax":
		var ts := _target_patrons(); var best: Variant = _best(cores, func(c): return -100.0 if campaign.RUN.boons.filter(func(b): return campaign.eatsCoreBoon(b, c)).size() > 1 else -float(campaign.RUN.boons.filter(func(b): return campaign.eatsCoreBoon(b, c)).size()) * 10.0 - (5.0 if c in ts else 0.0))
		return str(best) if best != null and campaign.RUN.boons.filter(func(b): return campaign.eatsCoreBoon(b, best)).size() <= 1 else "refuse"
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
		var h: Dictionary = campaign.HULLS[ship.tpl]; var ws: Array = h.get("w", [])
		var syn := 20.0 if persona != null and persona.id == "minmax" and ((id == "crystal" and ws.any(func(g): return campaign.W_[g[0]].k == "lance")) or (id == "loaders" and ws.any(func(g): return campaign.W_[g[0]].k == "battery")) or (id == "magazine" and ws.any(func(g): return campaign.W_[g[0]].k == "torp")) or (id == "hangar" and h.get("ab") == "launch") or (id == "impact_bracing" and h.get("fac") in ["hullbreakers", "chorus"])) else (15.0 if persona != null and persona.id == "minmax" and id == "relay" and float(h.cp) >= 3.0 else 0.0)
		return float(h.cp) + (10.0 if ship.uid == campaign.RUN.flagUid else 0.0) + syn)


func salvage(wrecks: Array) -> void:
	var choices := []
	for i in range(wrecks.size()):
		var loot: Dictionary = wrecks[i]["yield"]
		var cash: float = 200.0 if persona.id == "econ_hoard" else (40.0 if persona.id in ["capital", "novice"] else 0.0)
		choices.append({"kind": "cred", "index": i, "score": loot.cred + cash})
		if loot.tow:
			choices.append({"kind": "tow", "index": i, "score": 250.0 if persona.id == "econ_hoard" and campaign.RUN.fleet.size() <= 2 else float({"swarm": 120, "aggro": 100, "econ_spend": 90, "minmax": 75}.get(persona.id, 55))})
		if loot.mod:
			choices.append({"kind": "mod", "index": i, "score": 20})
			var ship = _fit_target(loot.mod)
			if ship != null:
				var value := float({"econ_spend": 100, "minmax": 95, "aggro": 90}.get(persona.id, 60)) + _fx_score(campaign.MODULES[loot.mod].fx)
				choices.append({"kind": "fit", "index": i, "score": value, "uid": ship.uid})
	var pick: Dictionary
	if persona.id == "baseline":
		var first: Dictionary = wrecks[0]["yield"]
		pick = {"index": 0, "kind": "mod" if first.mod else ("tow" if first.tow else "cred")}
	else:
		pick = _best(choices, func(option): return option.score)
	persona.pick("salvage", choices.map(func(option): return option.kind), pick.kind)
	if pick.kind == "fit":
		act.call("fitWreckRefit", "%d:%s" % [pick.index, pick.uid])
	else:
		act.call("takeSalvage", "%d:%s" % [pick.index, pick.kind])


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
	act.call("leaveYard")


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
			act.call("equip", "%d:%s" % [index, ship.uid])
			return


func _late_market(buy: Callable) -> void:
	var run: Dictionary = campaign.RUN
	var cores: Array = run.get("cores", [])
	for i in range(cores.size() - 1, -1, -1):
		buy.call("restoreCore", i, "core")
	for attempt in range(4):
		var offers := campaign.lateShopOffers()
		var reserve := ceilf(fleet_health().missing / 2.0 * campaign.priceMult())
		var affordable := offers.filter(func(o): return o.ok and campaign.hullFunds() - o.cost >= reserve)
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
				act.call(action)
				return
			"sellShip":
				var ship_ref: Variant = campaign._ship(arg)
				var swap := _swap_hull(ship_ref, node.stock) if persona.id == "minmax" and ship_ref is Dictionary else ""
				act.call(action, arg)
				act.call("sellConfirm", arg)
				if not swap.is_empty():
					var post_opts := _yard_options()
					if post_opts.any(func(a): return a[0] == "buyHull" and a[1] == swap):
						persona.pick("shipyard", post_opts.map(func(a): return YARD_KINDS[a[0]]), YARD_KINDS["buyHull"])
						buy.call("buyHull", swap, "hull")
			"equip":
				act.call(action, arg)
			_:
				var kind: String = {"buyHull": "hull", "upgradeMk": "mk", "buyMod": "mod",
					"restoreCore": "core", "lateBuy": "late_" + arg.get_slice(":", 0)}.get(action, YARD_KINDS[action])
				buy.call(action, arg, kind)
	push_error("Shipyard action limit reached")
	act.call("leaveYard")


func _swap_hull(ship: Dictionary, stock: Dictionary) -> String:
	var room: float = campaign.commandCap() - campaign.fleetCP(); var budget: float = campaign.hullFunds() + campaign.sellValue(ship); var best_tpl := ""; var best_s := -INF
	for tpl in stock.hulls:
		var hull: Dictionary = campaign.HULLS[tpl]
		if hull.cp < 3 or hull.cp <= room or hull.cp > room + campaign.HULLS[ship.tpl].cp: continue
		if campaign.jt(hull.get("unique")) and campaign.RUN.fleet.any(func(s): return s.tpl == tpl): continue
		if budget >= maxf(0.0, campaign.jsround(float(hull.cost) * campaign.priceMult()) - campaign.hullDiscount()) and _hull_score(hull) > best_s: best_s = _hull_score(hull); best_tpl = str(tpl)
	return best_tpl
func _late_cp_ok() -> bool: return campaign.lateShopOffers().any(func(o): return o.id == "cp" and o.get("ok") and str(o.get("warning", "")).is_empty())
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
			if style == "econ_hoard" and ship.hp < campaign.derive(ship).maxHp * 0.30: return 190
			if style == "econ_spend": return 250.0 + (1.0 - float(ship.hp) / float(campaign.derive(ship).maxHp)) * 40.0
		"repairAll":
			if style == "gambler": return -1
			if style == "shark": return 170 if fleet_health().fraction < 0.65 else 35
			if style == "novice": return 15
			if style == "casual": return -1
			if style in ["aggro", "minmax"]: return (180 if fleet_health().fraction < 0.65 else 40) if style == "aggro" else (280 if fleet_health().fraction < 0.72 or (int(run.sector) == 3 and not campaign._later_yard() and fleet_health().fraction < 0.85) else 40)
			if style in ["kite", "econ_spend"]: return 320 if style == "kite" else 300
			if style == "econ_hoard": return 200 if fleet_health().fraction < 0.40 or (campaign.flagshipOf() != null and float(campaign.flagshipOf().hp) < float(campaign.derive(campaign.flagshipOf()).maxHp) * 0.35) or (int(run.sector) == 3 and not campaign._later_yard() and fleet_health().fraction < 0.55) else -1
			return 220
		"restoreCore": return (160 if run.fleet.size() <= 2 or campaign.fleetCP() <= campaign.commandCap() * 0.55 else -1) if style == "econ_hoard" else float({"econ_spend": 320, "minmax": 270, "aggro": 240, "kite": 240}.get(style, 150))
		"sellShip":
			if style not in ["shark", "capital", "minmax"] or ship.uid == run.flagUid or not initial.has(arg):
				return -1
			if run.fleet.size() <= 2 or campaign.HULLS[ship.tpl].cp > 2 or ship.mk > 1:
				return -1
			if style == "shark" and ship.hp < campaign.derive(ship).maxHp * 0.45:
				return 280
			if style == "minmax": return 190 if not _swap_hull(ship, stock).is_empty() else -1
			var room: float = campaign.commandCap() - campaign.fleetCP()
			for tpl in stock.hulls:
				var hull: Dictionary = campaign.HULLS[tpl]
				if hull.cp >= 3 and hull.cp > room and hull.cp <= room + campaign.HULLS[ship.tpl].cp \
						and campaign.hullFunds() + campaign.sellValue(ship) >= ceilf(hull.cost * campaign.priceMult()):
					return 115
		"buyHull":
			return _hull_score(campaign.HULLS[arg])
		"upgradeMk":
			if style in ["swarm", "novice"] or (style == "econ_hoard" and campaign.hullFunds() < 600.0): return -1
			if style == "capital" and campaign.HULLS[ship.tpl].cp < 3: return -1
			if style == "shark" and ship.uid == run.flagUid: return 180
			if style == "tactician" and campaign.fleetCP() < campaign.commandCap() - 1: return -1
			var cp: float = float(campaign.HULLS[ship.tpl].cp); var flg: bool = ship.uid == run.flagUid; var lead: bool = flg or cp >= 3.0 or campaign.HULLS[ship.tpl].get("ab") == "launch"
			if style == "minmax": return ((260.0 if int(ship.mk) == 2 else 240.0) + (15.0 if flg else 0.0) + cp) if lead else ((140.0 + (20.0 if int(ship.mk) == 2 else 0.0)) if cp >= 2.0 else 80.0)
			if style == "econ_spend": return 220.0 + (20.0 if flg else 0.0) + cp * 5.0
			return 40.0 if style == "econ_hoard" else ((150.0 if flg or (cp >= 3.0 and campaign.HULLS[ship.tpl].get("fac") in ["hullbreakers", "chorus"]) else 70.0) if style == "aggro" else ((95.0 + cp * 4.0 if lead else 45.0) if style == "kite" else 55 + (12 if flg else 0) + cp))
		"buyMod":
			if style in ["swarm", "capital", "novice", "econ_hoard"]: return -1
			var id: String = stock.mods[int(arg)]
			var target = _fit_target(id)
			if target == null: return -1
			var bonus := _fx_score(campaign.MODULES[id].fx)
			if style == "shark" and target.uid == run.flagUid: return 200 + bonus
			if style in ["minmax", "econ_spend", "aggro", "kite"]: return (160.0 if style == "econ_spend" else (155.0 if style == "minmax" else (130.0 if style == "aggro" and id in ["prow", "loaders", "drive", "impact_bracing", "magazine", "cogitator"] else (110.0 if style == "kite" and id in ["relay", "gyro", "capacitor", "regen", "crystal", "auspex", "damcon", "hangar"] else (55.0 if style == "aggro" else 50.0))))) + bonus
			return 45 + bonus
		"lateBuy":
			if style == "econ_hoard": return 60 if int(run.sector) == 3 and not campaign._later_yard() and campaign.hullFunds() >= 450.0 and (arg != "cp" or _late_cp_ok()) else -1
			if arg == "cp": return 10 if style == "novice" else ((-1 if not _late_cp_ok() else float({"econ_spend": 240, "minmax": 220}.get(style, 100))) if style in ["minmax", "econ_spend", "aggro", "kite"] else (125 if style == "swarm" else 30))
			if style == "minmax": return 230.0 + _minmax_fx_score(campaign.RELICS.get(arg.get_slice(":", 1), {}).get("fx")) + _minmax_fx_score(campaign.RELICS.get(arg.get_slice(":", 1), {}).get("run"))
			return float({"novice": 10, "econ_spend": 180, "gambler": 150, "aggro": 110, "kite": 90}.get(style, 48))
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
		"aggro": return 160.0 + float(hull.cp) * 6.0 + 16.0 * hull.w.filter(func(g): return g[0] != "flak" and (g[0] in ["torp", "htorp", "startorp", "scatter"] or campaign.W_[g[0]].r <= 4)).size()
		"kite": return 120.0 + (40.0 if hull.get("ab") == "launch" else 0.0) + 18.0 * hull.w.filter(func(g): return g[0] != "flak" and (g[0] in ["lance", "nlance", "pulsar", "gauss", "doom"] or campaign.W_[g[0]].r >= 6)).size()
		"minmax": return 210.0 + float(hull.cp) * 12.0 if float(hull.cp) >= 3.0 else 130.0 + float(hull.cp) * 4.0
		"econ_hoard": return 150.0 - float(hull.cost) * 0.2 if campaign.RUN.fleet.size() <= 2 or campaign.fleetCP() <= campaign.commandCap() * 0.55 else -1.0
		"econ_spend": return 200.0 + float(hull.cp) * 10.0
	return 90 + hull.cp
