# Issue 4397, Playtest 8 notes 013 and 031. Run with
#   godot --headless --path godot --script res://campaign/test/playtest8_rewards_check.gd
#   1. A captain's record and experience count the hull taken off enemies. Overkill and friendly fire add nothing, and a wing's
#      hits count once, for its launch ship. Fires, acid and reactor blasts pay nothing, even after the same captain's overkill.
#      Shield shorts, rams and brace counter-fire pay for real hull only. A fight without the hit record keeps the raw total.
#   2. A beaten flagship's vault offers a piece from that faction, a piece the fleet can use and an open slot. Every piece can
#      still turn up, a short pool offers what is left, and the campaign's own dice do not move.
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const JSM := preload("res://rules/jsm.gd")
const Campaign := preload("res://campaign/campaign.gd")
const RETIRED := ["ledger", "logbook", "salvage"]
const BUILD_TAGS := ["torp", "lance", "ion", "batt", "flak", "broad", "still", "shields", "brace", "carrier", "sq", "ram", "wide", "active"]
var passed := 0
var failed := 0


func _initialize() -> void:
	GUARD.arm(self, "playtest8_rewards_check")
	_run.call_deferred()


func check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		printerr("FAIL  " + label)


func _run() -> void:
	_real_fight()
	_mixed_sources()
	_other_paid_hits()
	_note_013()
	_tags()
	_vault_odds()
	_vault_reward()
	print("Playtest 8 rewards: %d checks, %d failed" % [passed + failed, failed])
	quit(1 if failed else 0)


func _fresh(admiral := "ashgrove", seed_val := 4397) -> Campaign:
	var c := Campaign.new()
	check(c.load_tables() == "", "campaign tables load")
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	c.rng.rnd_seed(seed_val)
	c.META = c.defaultMeta()
	c.META["admirals"][admiral] = true
	c.newRun(admiral, c.ADMIRALS[admiral]["fac"])
	return c


func _xp(taken: float, kills: float) -> float:
	return minf(60.0, JSM.jsround(8.0 + taken / 4.0 + kills * 12.0))


# ---------------------------------------------------------------- 1. experience from real damage
func _hit(R, from: Dictionary, target: Dictionary, amount: float, extra := {}) -> void:
	var gun: Dictionary = from["weapons"][0].duplicate()
	gun.merge({"pierce": 0.0, "ion": false, "crit": -1000, "acid": false, "ignite": false}, true)
	gun.merge(extra, true)
	R.landVolley(from, gun, target, {"shots": [true], "quad": 0, "called": null, "torp": false, "shBefore": target["shp"],
		"res": {"hull": 0, "shield": 0, "hits": 0, "misses": 0, "crits": 0, "sys": null}, "per": func(_rear, _bonus): return amount})
	R.flush_deferred()


# A campaign battle on the real rules, against three enemies with no shields or armor.
func _fight(c: Campaign) -> Object:
	var api := API.new()
	check(api.load_rules() == "", "rules load")
	c.battle_mode = "external"
	c.battle_setup = func(run, cfg):
		api.new_battle(run, cfg)
		return api.R.B
	var stop: Dictionary = c.RUN["map"]["cols"][0][0]
	stop["rw"] = {"k": "repair"}
	c.battleScreen({"node": stop["id"], "seed": 4397, "kind": "battle", "obj": "rout", "col": 1, "map": "belt", "shape": "open", "arena": "strip",
		"fac": "meridian", "enemies": [{"tpl": "h_dominion"}, {"tpl": "h_interdictor"}, {"tpl": "h_picket"}]})
	c.battle_setup = Callable()
	for foe in api.R.caps("enemy"):
		foe["shp"] = 0; foe["armor"] = 0; api.R.syncShields(foe)
	return api.R


# What finishing the fight adds to one ship's record, and the experience its captain is paid.
func _settle(c: Campaign, R, u: Dictionary) -> Dictionary:
	var before := float(u["ship"]["car"]["dealt"]) if u["ship"].get("car") is Dictionary else 0.0
	c.finish_battle("win", R.B)
	var row: Array = c.RUN["reward"]["victory"]["summary"]["xp"].filter(func(r): return r["ship"] == u["name"])
	return {"record": float(u["ship"]["car"]["dealt"]) - before, "xp": float(row[0]["xp"]) if row.size() == 1 else -1.0}


func _real_fight() -> void:
	var c := _fresh()
	var R = _fight(c)
	var carrier: Dictionary = R.caps("player").filter(func(u): return R.jt(u.get("hangar")))[0]
	var gunship: Dictionary = R.caps("player").filter(func(u): return u["id"] != carrier["id"])[0]
	var idle: Dictionary = R.caps("player").filter(func(u): return u["id"] not in [carrier["id"], gunship["id"]])[0]
	var wing: Dictionary = R.B["units"].filter(func(u): return R.jt(u.get("isSq")) and u.get("parent") == carrier["id"])[0]
	var foes: Array = R.caps("enemy")
	foes[0]["hp"] = 47.0; foes[1]["hp"] = 33.0; foes[2]["hp"] = 400.0
	_hit(R, gunship, foes[0], 104.0)   # overkill
	_hit(R, wing, foes[1], 90.0)       # overkill by a wing
	_hit(R, carrier, foes[2], 40.0)    # an ordinary hit
	var plain := float(carrier["dealt"])
	_hit(R, gunship, idle, 5.0)        # a stray hit on a friend
	R._combat_hull(foes[2], 30.0, R._combat_source(idle, {}, "Fire"))   # a fire the idle ship is on record for
	check(R.B["combat_events"][-1]["attacker_ship_id"] == idle["id"] and R.B["combat_events"][-1]["hull_applied"] == 30.0, "the fire is on the hit record")
	check(gunship["dealt"] > 80.0 and wing["dealt"] > 50.0 and plain > 20.0, "the raw totals keep their overkill")
	var cars := {}
	for u in [carrier, gunship, idle]: cars[u["id"]] = float(u["ship"].get("car", {}).get("dealt", 0)) if u["ship"].get("car") is Dictionary else 0.0
	var kills := {"gun": float(gunship["kills"]), "carrier": float(carrier["kills"]) + float(wing["kills"])}
	c.finish_battle("win", R.B)
	var paid := {}
	for row in c.RUN["reward"]["victory"]["summary"]["xp"]: paid[row["ship"]] = float(row["xp"])
	check(gunship["ship"]["car"]["dealt"] - cars[gunship["id"]] == 47.0, "a ship's record books the 47 hull that was there")
	check(paid.get(gunship["name"]) == _xp(47.0, kills["gun"]), "its captain is paid for 47 hull (%s)" % paid)
	check(carrier["ship"]["car"]["dealt"] - cars[carrier["id"]] == JSM.jsround(33.0 + plain), "a wing's real damage counts once, for its launch ship")
	check(paid.get(carrier["name"]) == _xp(33.0 + plain, kills["carrier"]), "the launch ship's captain is paid for both")
	check(idle["ship"]["car"]["dealt"] - cars[idle["id"]] == 0.0 and paid.get(idle["name"]) == _xp(0.0, 0.0), "a ship that only burned someone earns the base amount, as before")


# The hull a hit record pays for.
func _credit(e: Dictionary) -> float:
	return float(e["hull_credited"] if e.has("hull_credited") else e["hull_applied"])


# One captain's overkill, then the same captain's fire, acid and reactor blasts. The overkill must not make room for them.
func _mixed_sources() -> void:
	for sources in [[], ["fire"], ["acid"], ["blast"], ["fire", "acid", "blast"]]:
		var label := "overkill with " + (" and ".join(PackedStringArray(sources)) if not sources.is_empty() else "nothing else")
		var c := _fresh()
		var R = _fight(c)
		var u: Dictionary = R.caps("player").filter(func(x): return not R.jt(x.get("hangar")))[0]
		var foes: Array = R.caps("enemy")
		foes[0]["hp"] = 47.0; foes[1]["hp"] = 200.0; foes[2]["hp"] = 400.0
		for i in 3:
			foes[i]["q"] = foes[0]["q"]; foes[i]["r"] = foes[0]["r"] + i
		if sources.has("blast"): u["fx"]["chainBoom"] = 12
		_hit(R, u, foes[0], 104.0)
		var raw := float(u["dealt"])
		check(R.jt(foes[0].get("dead")) and raw > 47.0 + 24.0 + 6.0 + 4.0, "%s: the first shot leaves room for every other source (%s raw)" % [label, raw])
		_hit(R, u, foes[2], 40.0, {"ignite": sources.has("fire"), "acid": sources.has("acid")})
		var plain := float(u["dealt"]) - raw
		R.startSideTurn("enemy")
		R.flush_deferred()
		var mine: Array = R.B["combat_events"].filter(func(e): return e["attacker_ship_id"] == u["id"])
		var gun: String = u["weapons"][0]["id"]
		var others: Array = mine.slice(1).filter(func(e): return e["hull_applied"] != plain).map(func(e): return [e["weapon_id"], e["hull_applied"], _credit(e)])
		var want := []
		if sources.has("blast"): want.append_array([["chain_boom", 12.0, 0.0], ["chain_boom", 12.0, 0.0]])
		if sources.has("acid"): want.append([gun, 4.0, 0.0])   # a tick keeps the gun that started it
		if sources.has("fire"): want.append([gun, 6.0, 0.0])
		check(plain > 20.0 and others == want, "%s: the battle really recorded them for this ship %s" % [label, others])
		var paid := _settle(c, R, u)
		check(paid["record"] == 47.0 + plain and paid["xp"] == _xp(47.0 + plain, 1.0), "%s: only the two shots are paid %s" % [label, paid])


# The other hits that raise a ship's damage total: a shield short, a ram and brace counter-fire. Each kills with damage to spare. A
# ram's shockwave has never counted.
func _other_paid_hits() -> void:
	var c := _fresh()
	var R = _fight(c)
	R.B["terrain"] = {}
	var u: Dictionary = R.caps("player").filter(func(x): return not R.jt(x.get("hangar")))[0]
	var foes: Array = R.caps("enemy")
	for x in R.B["units"]:
		if x["id"] != u["id"] and x["side"] == "player": x["q"] = 0; x["r"] = 0
	u.merge({"q": 5, "r": 5, "facing": 0, "mp": 4, "hp": 900.0, "maxHp": 900.0}, true)
	foes[0].merge({"q": 5, "r": 7, "hp": 47.0, "shp": 5.0}, true); R.syncShields(foes[0])
	foes[1].merge({"q": 8, "r": 5, "facing": 3, "hp": 10.0}, true)
	foes[2].merge({"q": 9, "r": 5, "facing": 3, "hp": 105.0}, true)
	u["fx"].merge({"arcShort": 40, "ramSplash": 1.0, "riposte": 18}, true)
	var last := func() -> Dictionary: return R.B["combat_events"].filter(func(e): return e["attacker_ship_id"] == u["id"] and e["target_side"] == "enemy")[-1]
	_hit(R, u, foes[0], 30.0)
	var short: Dictionary = last.call()
	check(R.jt(foes[0].get("dead")) and short["hull_applied"] > 0.0 and short["hull_applied"] < 40.0 and _credit(short) == short["hull_applied"], "a shield short pays for the hull it finished (%s)" % _credit(short))
	check(R.ramUnit(u), "the ship rams")
	R.flush_deferred()
	var splash: Dictionary = last.call()
	check(R.jt(foes[1].get("dead")) and splash["weapon_id"] == "ram_splash" and splash["hull_applied"] > 0.0 and _credit(splash) == 0.0, "a ram's shockwave pays nothing (%s)" % splash["hull_applied"])
	foes[2]["hp"] = 5.0; u["braced"] = true
	_hit(R, foes[2], u, 20.0)
	var reply: Dictionary = last.call()
	check(R.jt(foes[2].get("dead")) and reply["weapon_id"] == "riposte" and _credit(reply) == 5.0, "brace counter-fire pays for the 5 hull that was there")
	check(u["dealt"] > 47.0 + 10.0 + 5.0 + splash["hull_applied"], "the raw total had room for the shockwave (%s)" % u["dealt"])
	var paid := _settle(c, R, u)
	check(paid["record"] == 62.0 and paid["xp"] == _xp(62.0, float(u["kills"])), "a short, a ram and counter-fire pay for 47, 10 and 5 hull %s" % paid)


# Ryan's fight: 104 logged damage on a ship with 47 hull left, and one kill. A record saved before hits were marked counts its hull.
func _note_013() -> void:
	for row in [["raw", 46.0, 104.0], ["recorded", 32.0, 47.0], ["marked", 32.0, 47.0]]:
		var c := _fresh()
		c.battleScreen({"kind": "battle", "col": 1, "fac": "meridian", "seed": 5})
		var u: Dictionary = c.B["units"][0]
		u["dealt"] = 104; u["kills"] = 1
		var hit := {"attacker_ship_id": u["id"], "attacker_side": "player", "target_side": "enemy", "target_ship_id": "x", "hull_applied": 47.0}
		if row[0] != "raw": c.B["combat_events"] = [hit]
		if row[0] == "marked":
			hit["hull_credited"] = 47.0
			c.B["combat_events"].append(hit.merged({"hull_applied": 30.0, "hull_credited": 0.0}, true))
		c.B["over"] = "win"
		var before := float(u["ship"]["car"]["dealt"]) if u["ship"].get("car") is Dictionary else 0.0
		c.finishBattle("win")
		var paid: Array = c.RUN["reward"]["victory"]["summary"]["xp"].filter(func(r): return r["ship"] == u["name"])
		check(paid.size() == 1 and paid[0]["xp"] == row[1] and u["ship"]["car"]["dealt"] - before == row[2], "note 013, %s damage pays %s experience (%s)" % [row[0], row[1], paid])


# ---------------------------------------------------------------- 2. the flagship's vault
func _live(c: Campaign) -> Array:
	return c.RELICS.keys().filter(func(r): return not RETIRED.has(r))


func _tags() -> void:
	var c := _fresh()
	var made := {}
	for r in _live(c):
		var row: Dictionary = c.RELICS[r]
		check(row.get("src") is Array and not row["src"].is_empty() and row["src"].all(func(f): return c.RUN_FACTIONS.has(f)), r + " names the factions it comes from")
		check(row.get("fit") is Array and not row["fit"].is_empty() and row["fit"].all(func(t): return BUILD_TAGS.has(t)), r + " names the builds it suits")
		for f in row.get("src", []): made[f] = made.get(f, 0) + 1
	for f in c.RUN_FACTIONS: check(made.get(f, 0) >= 3, "%s makes %d pieces" % [f, made.get(f, 0)])
	for r in RETIRED: check(not c.RELICS[r].has("src") and not c.RELICS[r].has("fit"), r + " is retired and has no tags")
	c.RUN["fleet"] = c.RUN["fleet"].slice(0, 2)
	check(not c._relic_build().has("wide") and not c._relic_build().has("active"), "two ships are neither wide nor active")
	c.RUN["fleet"] = [c.newShip("warden"), c.newShip("warden"), c.newShip("harrow"), c.newShip("reliquary")]
	var build := c._relic_build()
	check(build.has("wide") and build.has("active") and build.has("torp") and build.has("carrier") and not build.has("lance"), "the build reads the whole fleet %s" % [build.keys()])


func _vault_odds() -> void:
	# The smaller Sunward pool needs more draws to cover every open slot against Eclipse.
	const TRIALS := 600
	for admiral in ["ashgrove", "thorne", "khepra"]:
		var c := _fresh(admiral)
		var pool := c.relicPool()
		var build := c._relic_build()
		var fits := func(r): return c.RELICS[r]["fit"].any(func(t): return build.has(t))
		for foe in c.RUN_FACTIONS:
			var ours: Array = pool.filter(func(r): return c.RELICS[r]["src"].has(foe))
			var ok := true
			var seen := {}
			var foe_picks := 0
			for i in TRIALS:
				c.rng.rnd_seed(1000 + i)
				var state = c.rng.rng_s
				var offer: Array = c._vault_offer(pool, foe)
				if c.rng.rng_s != state or c._vault_offer(pool, foe) != offer: ok = false
				var own := {}
				for r in offer: own[r] = true; seen[r] = true
				if offer.size() != 3 or own.size() != 3 or not offer.all(func(r): return pool.has(r)): ok = false
				var from_foe := offer.filter(func(r): return ours.has(r))
				foe_picks += from_foe.size()
				# One piece can be both, so a source piece and another that fits must both be there.
				if from_foe.is_empty() or not from_foe.any(func(r): return offer.any(func(x): return x != r and fits.call(x))): ok = false
			var label := "%s after beating %s" % [admiral, foe]
			check(not ours.is_empty() and ok, label + ": three pieces, one from the beaten faction and one that fits, with no campaign roll")
			check(seen.size() == pool.size(), "%s: every piece can turn up (%d of %d)" % [label, seen.size(), pool.size()])
			var flat := 3.0 * TRIALS * ours.size() / pool.size()
			check(foe_picks > 1.5 * flat, "%s: its own pieces come up more often (%d against %d by chance)" % [label, foe_picks, int(flat)])


func _win_flagship(c: Campaign, foe: String) -> Array:
	c.rewardFlow({"cfg": {"kind": "boss", "fac": foe, "col": 6}, "kills": 1, "rounds": 3, "lost": [], "xp": [], "wrecks": []})
	check(c.RUN["reward"]["relics"] == c.W["relicChoice"], "the saved reward holds the offer")
	return c.W["relicChoice"]


func _vault_reward() -> void:
	for foe in ["glasswrights", "chorus"]:
		var c := _fresh()
		var offer := _win_flagship(c, foe)
		check(offer.size() == 3 and offer.any(func(r): return c.RELICS[r]["src"].has(foe)), "a %s flagship's vault holds one of its own pieces %s" % [foe, offer])
	for left in [["ram", "spore"], ["mirror"], []]:
		var c := _fresh()
		if left.has("ram"): c.RUN["boons"].append({"id": "r_prow", "r": 0})   # Give Ashgrove a ram part so both pieces are eligible.
		c.RUN["relics"] = _live(c).filter(func(r): return not left.has(r))
		var offer := _win_flagship(c, "glasswrights")
		offer.sort()
		check(offer == left, "a vault with %d pieces left offers those (%s)" % [left.size(), offer])
	var none := _fresh()
	none.RUN["relics"] = _live(none).filter(func(r): return none.RELICS[r]["src"].has("glasswrights"))
	var rest := _win_flagship(none, "glasswrights")
	check(rest.size() == 3 and not rest.any(func(r): return none.RUN["relics"].has(r)), "with the beaten faction's pieces all owned, the vault still offers three")
