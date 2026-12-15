extends RefCounted
## Build an action plan from current yard state. Only campaign.gd applies the plan.
## Issue 4000 (Wave 2B): a Hull Broker offer can compare against an owned ship (baseline_uid). The baseline only
## re-anchors the rows the screen shows; entries, the bought ship, the price and the reason never read it, so a compare
## can never change what a purchase does (campaign.gd _apply_preview_op plans with no baseline).

const HullAvailability = preload("res://rules/hull_availability.gd")

const STATS := {"hp": "hull", "maxHp": "max_hull", "shMax": "shield_pool", "regen": "shield_regen",
	"armor": "armor", "speed": "speed", "turns": "turns", "ev": "evasion", "aim": "aim", "crit": "crit",
	"dmg": "weapon_damage_multiplier", "hangar": "hangar", "hullRegen": "hull_regen"}


static func plan(c, action: String, key: String, slot: int, baseline_uid := "") -> Dictionary:
	var p := {"action": action, "key": key, "ship": {}, "entries": [], "rows": [], "price": 0.0,
		"purse": "", "reason": "", "hold_index": slot, "captured": false, "baseline_uid": ""}
	if c.RUN == null:
		p["reason"] = "No active fleet."
		return _finish(p)
	var run: Dictionary = c.RUN
	var stock: Dictionary = c.yard_node.get("stock", {}) if c.yard_node is Dictionary else {}
	var ship = c._ship(key)
	match action:
		"repair", "repairAll":
			p["purse"] = c.hullKey()
			var pm: float = c.priceMult()
			var ships: Array = run["fleet"] if action == "repairAll" else ([] if ship == null else [ship])
			var missing := 0.0
			for sh in ships:
				var after: Dictionary = sh.duplicate(true)
				var full: float = c.derive(sh)["maxHp"]
				var miss := full - float(sh["hp"])
				missing += miss
				if action == "repair":
					var points: float = c.repairPoints(miss, pm, c.hullFunds())
					after["hp"] = full if points >= miss else float(sh["hp"]) + points
					# If nothing is affordable, keep the full quote for the disabled button.
					p["price"] = c.repairBill(points if points > 0.0 else maxf(0.0, miss), pm)
				else:
					after["hp"] = full
				# A paid repair also restores the last battle's cosmetic section cutouts.
				after.erase("yard_sections")
				_entry(p, c, sh, after)
			if action == "repairAll": p["price"] = c.repairBill(maxf(0.0, missing), pm)
			if ships.is_empty(): p["reason"] = "No ship to repair."
			elif missing <= 0: p["reason"] = "Hull already full."
		"upgradeMk", "refit":
			if ship == null:
				p["reason"] = "Select a ship."
				return _finish(p)
			var after: Dictionary = ship.duplicate(true)
			if action == "upgradeMk":
				p["purse"] = c.hullKey()
				p["price"] = c.mkCost(ship)
				if float(ship["mk"]) >= 3: p["reason"] = "Maximum Mark reached."
				else: after["mk"] = float(after["mk"]) + 1
			else:
				p["purse"] = "hold"
				if slot < 0 or slot >= run["inventory"].size(): p["reason"] = "Refit unavailable."
				else:
					var module = run["inventory"][slot]
					p["reason"] = c.fitBlock(ship, module)
					if p["reason"].is_empty():
						p["price"] = 1.0
						after["mods"].append(module)
			if p["reason"].is_empty(): c.adjustHull(after, c.derive(ship)["maxHp"], c.derive(after)["maxHp"])
			_entry(p, c, ship, after)
		"buyHull":
			if not c.HULLS.has(key):
				p["reason"] = "Unknown hull."
				return _finish(p)
			var captured: Array = stock["cap"] if stock.get("cap") is Array else []
			var t: Dictionary = c.HULLS[key]
			if not HullAvailability.is_released(t):
				p["reason"] = "This hull has not been released."
				return _finish(p)
			p["captured"] = captured.has(key)
			p["purse"] = c.hullKey()
			p["price"] = c.capturedHullPrice(t) if p["captured"] else c.jsround(float(t["cost"]) * c.priceMult())
			var after: Dictionary = c.incoming_ship(key, p["captured"])
			var base = c._ship(baseline_uid) if not baseline_uid.is_empty() else null
			if base is Dictionary:
				p["baseline_uid"] = str(base["uid"])
			_entry(p, c, {}, after, base if base is Dictionary else {})
			if not (p["captured"] or stock.get("hulls", []).has(key)): p["reason"] = "This yard does not sell that hull."
			elif not p["captured"] and c.jt(t.get("unique")) and run["fleet"].any(func(s): return s["tpl"] == key):
				p["reason"] = "That unique hull is already in the fleet."
			elif c.fleetCP() + float(t["cp"]) > c.commandCap(): p["reason"] = "Not enough command points."
		"buyMod":
			var mods: Array = stock.get("mods", [])
			if slot < 0 or slot >= mods.size():
				p["reason"] = "Refit unavailable."
				return _finish(p)
			p["key"] = mods[slot]
			p["price"] = c.jsround(float(c.MODULES[p["key"]]["cost"]) * c.priceMult())
			p["purse"] = c.shopKey(p["price"])
			if c._has_num(stock["sold"], slot): p["reason"] = "Refit already sold."
			_row(p, "refits_in_hold", run["inventory"].size(), run["inventory"].size() + 1)
		_:
			p["reason"] = "Unknown shipyard action."
	if p["reason"].is_empty() and p["purse"] in ["credits", "bio"] and float(run.get(p["purse"], 0)) < p["price"]:
		p["reason"] = "Not enough biomass." if p["purse"] == "bio" else "Not enough credits."
	return _finish(p)


static func _entry(p: Dictionary, c, before: Dictionary, after: Dictionary, anchor := {}) -> void:
	p["ship"] = after
	p["entries"].append({"before": before, "after": after})
	if not anchor.is_empty():
		# Hull to hull: two different gun decks cannot pair up by index, so the guns compare as one volley and one reach.
		var was := compare_stats(c, anchor)
		var now := compare_stats(c, after)
		for key in now:
			_row(p, key, was.get(key, 0.0), now[key], after["uid"], key == "command_points")
		return
	var old := _stats(c, before) if not before.is_empty() else {}
	var new := _stats(c, after)
	if p["action"] == "repairAll":
		_row(p, "hull", old["hull"], new["hull"], after["uid"])
		return
	for key in new:
		_row(p, key, old.get(key, 0.0), new[key], after["uid"], key == "command_points" or key.ends_with(".reload"))


static func _stats(c, ship: Dictionary) -> Dictionary:
	var d: Dictionary = c.derive(ship)
	var out := {"hull": ship["hp"], "mark": ship["mk"], "refit_count": ship["mods"].size(),
		"command_points": c.HULLS[ship["tpl"]]["cp"]}
	for field in STATS:
		if field != "hp": out[STATS[field]] = d[field]
	for i in range(d["weapons"].size()):
		var w: Dictionary = d["weapons"][i]
		for pair in [["dmg", "damage"], ["shots", "shots"], ["r", "range"], ["opt", "optimal_range"], ["cd", "reload"]]:
			out["weapon.%d.%s" % [i, pair[1]]] = w.get(pair[0], 0) * (float(d["dmg"]) if pair[0] == "dmg" else 1.0)
	return out


# The ship-wide figures of a hull-to-hull compare: _stats without the per-gun rows, plus the whole volley and the reach.
static func compare_stats(c, ship: Dictionary) -> Dictionary:
	var out := {}
	var all := _stats(c, ship)
	for key: String in all:
		if not key.begins_with("weapon."):
			out[key] = all[key]
	var d: Dictionary = c.derive(ship)
	out["volley"] = volley(d)
	var reach := 0.0
	for w: Dictionary in d["weapons"]:
		reach = maxf(reach, float(maxi(1, int(round(float(w.get("r", 1)))))))
	out["reach"] = reach
	return out


# Every gun's volley summed: shots (at least one, rounded as the armament rows print them) x damage x the ship's
# weapon multiplier (the shipyard theme's weapon_summary volley).
static func volley(derived: Dictionary) -> float:
	var total := 0.0
	var mult := float(derived.get("dmg", 1.0))
	for w: Dictionary in derived.get("weapons", []):
		total += float(maxi(1, int(round(float(w.get("shots", 1)))))) * float(w.get("dmg", 0.0)) * mult
	return total


static func _row(p: Dictionary, key: String, old: float, new: float, uid := "", lower_is_better := false) -> void:
	var delta := new - old
	p["rows"].append({"stat_key": key, "old": old, "new": new, "delta": delta,
		"is_better": (delta < 0 if lower_is_better else delta > 0), "ship_uid": uid})


static func _finish(p: Dictionary) -> Dictionary:
	if p["rows"].is_empty(): _row(p, "action", 0.0, 0.0)
	for row in p["rows"]:
		row["cost"] = p["price"]
		row["currency"] = p["purse"]
		row["disabled_reason"] = p["reason"]
	return p
