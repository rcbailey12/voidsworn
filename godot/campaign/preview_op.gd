extends RefCounted
## Build an action plan from current yard state. Only campaign.gd applies the plan.
## buyFitMod (issue 4158) is a projection only: campaign.gd commits it as buyMod, then refit.
## Issue 4000 (Wave 2B): a Hull Broker offer can compare against an owned ship (baseline_uid). The baseline only
## re-anchors the rows the screen shows; entries, the bought ship, the price and the reason never read it, so a compare
## can never change what a purchase does (campaign.gd _apply_preview_op plans with no baseline).

const HullAvailability = preload("res://rules/hull_availability.gd")

const STATS := {"hp": "hull", "maxHp": "max_hull", "shMax": "shield_pool", "regen": "shield_regen",
	"armor": "armor", "speed": "speed", "turns": "turns", "ev": "evasion", "aim": "aim", "crit": "crit",
	"dmg": "weapon_damage_multiplier", "hangar": "hangar", "hullRegen": "hull_regen"}


static func _blank(action: String, key: String, slot: int) -> Dictionary:
	return {"action": action, "key": key, "ship": {}, "entries": [], "rows": [], "price": 0.0,
		"purse": "", "reason": "", "hold_index": slot, "captured": false, "baseline_uid": "", "sold": false}


static func plan(c, action: String, key: String, slot: int, baseline_uid := "") -> Dictionary:
	var p := _blank(action, key, slot)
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
				missing += maxf(0.0, miss)   # issue 4690: a ship over its maximum must not pay for the others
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
			if not c.HULLS.has(key) or c.HULLS[key].get("cost") == null:   # a craft that only battles launch has no price (issue 4690)
				p["reason"] = "Unknown hull."
				return _finish(p)
			var captured: Array = stock["cap"] if stock.get("cap") is Array else []
			var t: Dictionary = c.HULLS[key]
			if not HullAvailability.is_released(t):
				p["reason"] = "This hull has not been released."
				return _finish(p)
			p["captured"] = captured.has(key)
			p["purse"] = c.hullKey()
			p["full_price"] = c.capturedHullPrice(t) if p["captured"] else c.jsround(float(t["cost"]) * c.priceMult())
			p["price"] = maxf(0.0, p["full_price"] - c.hullDiscount())
			var after: Dictionary = c.incoming_ship(key, p["captured"])
			var base = c._ship(baseline_uid) if not baseline_uid.is_empty() else null
			if base is Dictionary:
				p["baseline_uid"] = str(base["uid"])
			# Issue 4212: a hull that will take the flag (campaign.gd buy_takes_flag, the rule ACT_buyHull follows) is shown
			# under the Aspect it will fly with (a Bulwark Frame's hull, say). The owned ship it compares with is read first,
			# under today's flag, so it keeps its own Aspect; the flag is lent to the new hull for its reading only.
			# after_derive carries that reading to the shipyard's bench tracks.
			var anchor: Dictionary = base if base is Dictionary else {}
			var was := compare_stats(c, anchor) if not anchor.is_empty() else {}
			p["takes_flag"] = c.buy_takes_flag(after)
			if p["takes_flag"]:
				_as_flagship(c, after, func() -> void:
					after["hp"] = c.derive(after)["maxHp"]
					_entry(p, c, {}, after, anchor, was)
					p["after_derive"] = c.derive(after))
			else:
				_entry(p, c, {}, after, anchor, was)
				p["after_derive"] = c.derive(after)
			if not (p["captured"] or stock.get("hulls", []).has(key)): p["reason"] = "This yard does not sell that hull."
			elif not p["captured"] and c.jt(t.get("unique")) and run["fleet"].any(func(s): return s["tpl"] == key):
				p["reason"] = "That unique hull is already in the fleet."
			elif c.fleetCP() + float(t["cp"]) > c.commandCap(): p["reason"] = "Not enough command points."
		"buyMod":
			# Issue 4690: a damaged yard can hold a refit the game does not have, or no list of what it has sold.
			var mods: Array = stock["mods"] if stock.get("mods") is Array else []
			if slot < 0 or slot >= mods.size() or not c.MODULES.has(mods[slot]):
				p["reason"] = "Refit unavailable."
				return _finish(p)
			p["key"] = mods[slot]
			p["price"] = c.jsround(float(c.MODULES[p["key"]]["cost"]) * c.priceMult())
			p["purse"] = c.shopKey(p["price"])
			p["sold"] = stock.get("sold") is Array and c._has_num(stock["sold"], slot)
			if p["sold"]: p["reason"] = "Refit already sold."
			_row(p, "refits_in_hold", run["inventory"].size(), run["inventory"].size() + 1)
		"buyFitMod":
			return buy_fit_mod(c, key, slot)
		_:
			p["reason"] = "Unknown shipyard action."
	if p["reason"].is_empty() and p["purse"] in ["credits", "bio"] and float(run.get(p["purse"], 0)) < p["price"]:
		p["reason"] = "Not enough biomass." if p["purse"] == "bio" else "Not enough credits."
	return _finish(p)


## Buy market refit `slot` and fit it on ship `uid` in one press (campaign.gd ACT_buyFitMod): the ship after the fit and
## the price, worked out on copies. Reads only: the live ship, the fleet, the hold, the stock and the purse never change,
## and neither copy in the plan shares anything with them (issue 4158). "key" is the module, "ship" the projected copy.
## The shipyard's market rows and the Recovered Refits screen read the same plan.
static func buy_fit_mod(c, uid: String, slot: int) -> Dictionary:
	var p := _blank("buyFitMod", "", slot)
	if c.RUN == null:
		p["reason"] = "No active fleet."
		return _finish(p)
	var live = c._ship(uid)
	if live == null:
		p["reason"] = "Select a ship."
		return _finish(p)
	var quote := plan(c, "buyMod", "", slot)
	for field in ["key", "price", "purse", "sold", "reason"]:
		p[field] = quote[field]
	if quote["key"].is_empty():
		return _finish(p)   # no such refit in this yard
	var before: Dictionary = live.duplicate(true)
	var after: Dictionary = live.duplicate(true)
	var blocked: String = c.fitBlock(before, p["key"])
	if blocked.is_empty():
		after["mods"].append(p["key"])
		c.adjustHull(after, c.derive(before)["maxHp"], c.derive(after)["maxHp"])
	elif not quote["sold"]:
		p["reason"] = blocked   # a ship that cannot take it says so first: more credits would not help
	_entry(p, c, before, after)
	return _finish(p)


## What a refit changes on its ship, in the order a player weighs it: ship-wide figures and the whole volley, then a gun's
## own reload or range. Each row is {"stat_key", "old", "new", "delta", "is_better"}, plus "gun" on a gun's row. The hull
## points a bigger hull adds are left out (its capacity row says it).
static func fit_changes(c, fit_plan: Dictionary) -> Array:
	var out := []
	if fit_plan["entries"].is_empty():
		return out
	var before: Dictionary = fit_plan["entries"][0]["before"]
	var after: Dictionary = fit_plan["entries"][0]["after"]
	var was := compare_stats(c, before)
	var now := compare_stats(c, after)
	for key in ["max_hull", "shield_pool", "volley", "speed", "armor", "shield_regen", "turns", "evasion", "aim", "crit",
			"hangar", "hull_regen"]:
		var delta := float(now[key]) - float(was[key])
		if not is_zero_approx(delta):
			out.append({"stat_key": key, "old": was[key], "new": now[key], "delta": delta, "is_better": delta > 0.0})
	var guns_was: Array = c.derive(before)["weapons"]
	var guns_now: Array = c.derive(after)["weapons"]
	for i in mini(guns_was.size(), guns_now.size()):
		for pair in [["cd", "reload"], ["r", "range"]]:
			var delta := float(guns_now[i].get(pair[0], 0)) - float(guns_was[i].get(pair[0], 0))
			if not is_zero_approx(delta):
				out.append({"stat_key": pair[1], "old": guns_was[i].get(pair[0], 0), "new": guns_now[i].get(pair[0], 0),
					"delta": delta, "is_better": (delta < 0.0) if pair[1] == "reload" else (delta > 0.0), "gun": str(guns_now[i]["n"])})
	return out


static func _entry(p: Dictionary, c, before: Dictionary, after: Dictionary, anchor := {}, anchor_stats := {}) -> void:
	p["ship"] = after
	p["entries"].append({"before": before, "after": after})
	if not anchor.is_empty():
		# Hull to hull: two different gun decks cannot pair up by index, so the guns compare as one volley and one reach.
		var was: Dictionary = anchor_stats if not anchor_stats.is_empty() else compare_stats(c, anchor)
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
		var mult := weapon_dmg_mult(d, w)
		for pair in [["dmg", "damage"], ["shots", "shots"], ["r", "range"], ["opt", "optimal_range"], ["cd", "reload"]]:
			out["weapon.%d.%s" % [i, pair[1]]] = float(w.get(pair[0], 0)) * (mult if pair[0] == "dmg" else 1.0)
	return out


## Issue 4212: runs fn while the incoming hull `ship` holds the flag, so it reads under the Aspect it will fly with once
## bought. The flag is lent for the reading only, and the run's flagUid is put back (or left absent) as it was.
static func _as_flagship(c, ship: Dictionary, fn: Callable) -> Variant:
	var run: Dictionary = c.RUN
	var had_flag: bool = run.has("flagUid")
	var kept_flag = run.get("flagUid")
	run["flagUid"] = ship["uid"]
	var out = fn.call()
	if had_flag: run["flagUid"] = kept_flag
	else: run.erase("flagUid")
	return out


## Issue 4212: an offered hull's compare figures as it will be once bought: under its flagship Aspect, at that Aspect's
## full hull, when buying it takes the flag (campaign.gd buy_takes_flag). Reads a copy; `ship` and the run never change.
## ship_offer_card.gd reads these, so the offer row agrees with the plan's rows and the bench.
static func offer_stats(c, ship: Dictionary) -> Dictionary:
	if c.RUN == null or not c.buy_takes_flag(ship):
		return compare_stats(c, ship)
	var lent: Dictionary = ship.duplicate(true)
	return _as_flagship(c, lent, func() -> Dictionary:
		lent["hp"] = c.derive(lent)["maxHp"]
		return compare_stats(c, lent))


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


# Standing weapon damage multiplier matching rules.gd (base derived["dmg"] plus standing weapon-class and arc bonuses
# from admiral, refits, perks, Aspect, relics and protocols). Situational battle bonuses apply in combat only.
static func weapon_dmg_mult(derived: Dictionary, w: Dictionary) -> float:
	var m: float = float(derived.get("dmg", 1.0))
	var fx: Variant = derived.get("fx")
	if not (fx is Dictionary):
		return m
	var d: Dictionary = fx
	var arc := str(w.get("arc", ""))
	var kind := str(w.get("k", ""))
	if arc == "P" or arc == "S":
		var broad: Variant = d.get("broadPct", 0.0)
		if broad != null:
			m += float(broad)
	if kind == "lance":
		var lance: Variant = d.get("lancePct", 0.0)
		if lance != null:
			m += float(lance)
	if kind == "torp":
		var torp: Variant = d.get("torpPct", 0.0)
		if torp != null:
			m += float(torp)
	if arc == "F":
		var prow: Variant = d.get("prowPct", 0.0)
		if prow != null and float(prow) != 0.0:
			m += float(prow)
	return m


# Every gun's volley summed: shots (at least one, rounded as the armament rows print them) x damage x the gun's
# standing weapon damage multiplier (matching rules.gd and shipyard_theme.gd weapon_summary).
static func volley(derived: Dictionary) -> float:
	var total := 0.0
	for w: Dictionary in derived.get("weapons", []):
		total += float(maxi(1, int(round(float(w.get("shots", 1)))))) * float(w.get("dmg", 0.0)) * weapon_dmg_mult(derived, w)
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
