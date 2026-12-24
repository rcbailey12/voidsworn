# Issue 4397, Playtest 8 notes 013 and 014. Run with
#   godot --headless --path godot --script res://rules/test/playtest8_encounter_check.gd
#   1. Both fights Ryan played (seeds 3195272498 and 1635843010) open with an escort in front of the quarry and no lone ship.
#   2. Every Hunt puts its escorts nearer than the quarry, which starts 8 to 10 hexes out. A map trial keeps 4 to 7.
#   3. A Decapitation too small for one settles as a Hunt before anyone is placed: the same map, pads and dice as a real Hunt.
#   4. No Sector 1 fight sends one ship, for any faction, archetype, column, stop kind or AI level.
#   5. Overkill stays raw in the damage total and the log. A bio-ship regrows only from hull its target had left.
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Rules := preload("res://rules/rules.gd")
const JSM := preload("res://rules/jsm.gd")
const FACTIONS := ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]
const PLAYED_FLEET := ["d_harvester", "d_scythe", "d_scythe"]
var api := API.new()
var passed := 0
var failed := 0


func _initialize() -> void:
	GUARD.arm(self, "playtest8_encounter_check")
	_run.call_deferred()


func check(ok: bool, label: String) -> void:
	if ok:
		passed += 1
	else:
		failed += 1
		printerr("FAIL  " + label)


func _run() -> void:
	check(api.load_rules() == "", "rules load")
	_played_seeds()
	_hunts()
	_settled_objective()
	_no_lone_ship()
	_overkill()
	print("Playtest 8 encounters: %d checks, %d failed" % [passed + failed, failed])
	quit(1 if failed else 0)


func _battle(cfg: Dictionary, fleet: Array = PLAYED_FLEET, sector := 1, trial := false) -> Rules:
	var R: Rules = api.R
	var fac: String = R.HULLS[fleet[0]]["fac"]
	R.UID = 1; R.AI_LEVEL = "standard"; R.rng.rnd_seed(1)
	var run := {"admiral": "sekhmar", "fac": fac, "credits": 0, "cpCap": 40, "sector": sector, "relics": [], "inventory": [], "fleet": [],
		"boons": [], "patrons": [], "stats": {}, "fallen": [], "encounterCurve": Rules.ENCOUNTER_CURVE_V1, "map": {"biome": "belt"}}
	if trial: run["mapTrial"] = true
	R.RUN = run
	for tpl in fleet: run["fleet"].append(R.newShip(tpl, false))
	run["flagUid"] = run["fleet"][0]["uid"]
	var full := {"kind": "battle", "fac": "glasswrights", "col": 1, "seed": 7, "obj": "hunt", "shape": "open", "map": "belt", "dep": "line"}
	full.merge(cfg, true)
	api.new_battle(run, full)
	return R


# The hexes from the player's nearest ship to the quarry, and to the nearest escort.
func _ranges(R: Rules) -> Dictionary:
	var out := {"quarry": 99, "escort": 99}
	for foe in R.caps("enemy"):
		var key := "quarry" if R.jt(foe.get("flagship")) else "escort"
		for ship in R.caps("player"): out[key] = mini(out[key], int(R.hdist(ship, foe)))
	return out


func _check_screen(R: Rules, label: String) -> void:
	check(R.B != null and R.B["enc"] == "hunt" and R.B["obj"]["type"] == "hunt", label + " is a Hunt")
	if R.B == null: return
	var gap := _ranges(R)
	check(R.caps("enemy").size() >= 2, label + " sends more than one ship")
	check(gap["quarry"] >= 8 and gap["quarry"] <= 10, "%s quarry starts %d hexes out" % [label, gap["quarry"]])
	check(gap["escort"] <= gap["quarry"] - 2, "%s escorts screen the quarry (%d against %d)" % [label, gap["escort"], gap["quarry"]])


func _played_seeds() -> void:
	for row in [[3195272498, 1, null], [1635843010, 1, "carrier"], [1635843010, 2, "carrier"]]:
		var R := _battle({"seed": row[0], "col": row[1], "arch": row[2]})
		_check_screen(R, "seed %d column %d" % [row[0], row[1]])


func _hunts() -> void:
	for fac in FACTIONS:
		for sector in [1, 2, 3]:
			for seed in [11, 12]:
				var cfg := {"fac": fac, "seed": seed, "col": 3}
				_check_screen(_battle(cfg, PLAYED_FLEET, sector), "%s sector %d seed %d" % [fac, sector, seed])
		var trial := _ranges(_battle({"fac": fac, "seed": 11, "col": 3}, PLAYED_FLEET, 2, true))
		check(trial["quarry"] >= 4 and trial["quarry"] <= 7 and trial["escort"] > trial["quarry"], fac + " map trial keeps its opening " + str(trial))


# Everything the placement and the dice decided.
func _opening(R: Rules) -> String:
	var units := []
	for u in R.B["units"]: units.append([u["id"], u["tpl"], u["q"], u["r"], u["facing"], u["hp"], u.get("flagship")])
	return JSON.stringify([R.rng.rng_s, R.B["enc"], R.B["obj"], R.B["map"], R.B["shape"], R.B["arena"], R.B["approach"], R.B["deployMode"], R.B["terrain"], units])


func _settled_objective() -> void:
	var R: Rules = api.R
	var foes := func(ids: Array): return ids.map(func(id): return {"tpl": id})
	var two: Array = foes.call(["h_dominion", "h_picket"])
	check(R.resolve_objective("flagship", two) == "hunt" and R.resolve_objective("flagship", foes.call(["h_picket"])) == "hunt", "a fleet under three ships has no Decapitation")
	check(R.resolve_objective("flagship", foes.call(["h_boss", "h_picket"])) == "rout", "a boss with one escort is a plain fight")
	check(R.resolve_objective("flagship", foes.call(["h_dominion", "h_picket", "h_picket"])) == "flagship", "three ships keep the Decapitation")
	for enc in R.ENCOUNTERS:
		if enc != "flagship": check(R.resolve_objective(enc, two) == enc, str(enc) + " is never changed by the fleet")
	for seed in [7, 8, 9]:
		for dep in ["line", "flank"]:
			var cfg := {"fac": "meridian", "seed": seed, "sector": 2, "dep": dep, "enemies": two}
			cfg["obj"] = "flagship"
			R = _battle(cfg)
			check(R.B["map"]["enc"] == "hunt" and R.B["deployMode"] == "line", "seed %d: the map is drawn for the Hunt" % seed)
			var settled := _opening(R)
			cfg["obj"] = "hunt"
			check(settled == _opening(_battle(cfg)), "seed %d %s: a settled Decapitation opens exactly like a Hunt" % [seed, dep])
	R = _battle({"fac": "meridian", "obj": "flagship", "enemies": foes.call(["h_dominion", "h_picket", "h_picket"])})
	check(R.B["enc"] == "flagship" and R.B["map"]["enc"] == "flagship" and R.B["obj"]["type"] == "flagship"
		and R.caps("enemy").filter(func(u): return R.jt(u.get("flagship"))).size() == 1, "a full Decapitation marks one flagship on its own map")
	R = _battle({"fac": "meridian", "kind": "boss", "obj": "flagship", "enemies": foes.call(["h_boss", "h_picket"])})
	check(R.B["enc"] == "rout" and R.B["map"]["enc"] == "rout" and R.B["obj"]["type"] == "rout", "a small boss fight is settled before its map")


func _no_lone_ship() -> void:
	var R := _battle({})
	var fleets := 0
	for fac in FACTIONS:
		var lone := 0
		var over := 0
		var rolled := 0
		for ai in ["standard", "veteran"]:
			R.AI_LEVEL = ai
			for kind in ["battle", "elite"]:
				for arch in [null, "swarm", "heavy", "carrier"]:
					for col in 7:
						var budget: float = R.enemy_budget(1, col, kind, null)
						for seed in 18:
							R.rng.rnd_seed(1 + seed + 1000 * col)
							var list: Array = R.genEnemyFleet(fac, 1, col, kind, arch, null)
							var spent := 0.0
							for e in list: spent += float(R.HULLS[e["tpl"]]["cp"])
							rolled += 1
							if list.size() < 2: lone += 1
							if spent > budget + 0.301: over += 1
		fleets += rolled
		check(lone == 0, "%s sent a lone ship in %d of %d Sector 1 fleets" % [fac, lone, rolled])
		check(over == 0, "%s overspent in %d Sector 1 fleets" % [fac, over])
	for fac in ["meridian", "hullbreakers"]:   # the two scripted first fights
		for ai in ["standard", "veteran"]:
			R.AI_LEVEL = ai
			for seed in 40:
				R.rng.rnd_seed(1 + seed)
				check(R.genEnemyFleet(fac, 1, 0 if fac == "meridian" else 1, "battle", null, null, true).size() >= 2, fac + " teaching fight sends more than one ship")
	print("Sector 1 fleets rolled: ", fleets)


# A volley from a wounded bio-ship beside its target, `amount` a shot. `state` is laid over the target and `short` is the bio-ship's
# electrical short. Returns the raw damage, the hull it took, the hull a captain is paid for and the hull the volley regrew. A kill
# also feeds the ship a share of its own hull, so the regrowth is read from the two callouts a volley makes.
func _bite(target_hull: float, amount: float, frenzy: bool, shots := 1, state := {}, short := 0) -> Dictionary:
	var R := _battle({"fac": "meridian", "obj": "rout", "enemies": [{"tpl": "h_dominion"}, {"tpl": "h_picket"}, {"tpl": "h_picket"}]}, ["b_brood", "b_razor", "b_drone"], 2)
	var ship: Dictionary = R.caps("player")[0]
	var foe: Dictionary = R.caps("enemy")[0]
	ship["q"] = foe["q"] - 2; ship["r"] = foe["r"]
	ship["hp"] = 20.0; ship["frenzy"] = frenzy
	foe["hp"] = target_hull; foe["shp"] = 0; foe["armor"] = 0
	foe.merge(state, true)
	R.syncShields(foe)
	if short > 0: ship["fx"]["arcShort"] = short
	var landing := []
	landing.resize(shots); landing.fill(true)
	var gun: Dictionary = ship["weapons"][0].duplicate()
	gun.merge({"pierce": 0.0, "ion": false, "crit": -1000, "acid": false, "ignite": false, "shred": 0}, true)
	R.landVolley(ship, gun, foe, {"shots": landing, "quad": 0, "called": null, "torp": false, "shBefore": foe["shp"],
		"res": {"hull": 0, "shield": 0, "hits": 0, "misses": 0, "crits": 0, "sys": null}, "per": func(_rear, _bonus): return amount})
	R.flush_deferred()
	var regrew := 0.0
	for e in R.events:
		if e["t"] == "float" and e["unit"] == ship["id"]:
			for label in ["Bites +", "Thermal rush +"]:
				if str(e["text"]).begins_with(label): regrew += float(str(e["text"]).trim_prefix(label))
	var taken := 0.0
	var paid := 0.0
	for event in R.B["combat_events"]:
		if event["attacker_ship_id"] == ship["id"]: taken += event["hull_applied"]; paid += event["hull_credited"] if event.has("hull_credited") else event["hull_applied"]
	var line := "%s hull" % R.ns(ship["dealt"])
	return {"raw": float(ship["dealt"]), "taken": taken, "paid": paid, "regrew": regrew, "dead": R.jt(foe.get("dead")),
		"logged": R.B["log"].any(func(e): return str(e.get("m", "")).contains(line))}


func _overkill() -> void:
	var share: float = api.R.TB.CHORUS_BITE
	for frenzy in [false, true]:
		var label := "a frenzied bite" if frenzy else "a bite"
		var grown := func(hull: float) -> float: return JSM.jsround(hull * share) + (JSM.jsround(hull * Rules.FRENZY_REGROW) if frenzy else 0.0)
		var kill := _bite(47.0, 104.0, frenzy)
		check(kill["dead"] and kill["raw"] > 80.0 and kill["taken"] == 47.0, "%s with overkill keeps its raw damage and books the real hull %s" % [label, kill])
		check(kill["logged"], label + " with overkill logs its raw damage")
		check(kill["regrew"] == grown.call(47.0) and kill["regrew"] < grown.call(kill["raw"]), "%s regrows from the 47 hull that was there %s" % [label, kill])
		var plain := _bite(180.0, 60.0, frenzy)
		check(not plain["dead"] and plain["taken"] == plain["raw"] and plain["regrew"] == grown.call(plain["raw"]), "%s without overkill regrows as before %s" % [label, plain])
		var volley := _bite(47.0, 30.0, frenzy, 4)
		check(volley["dead"] and volley["raw"] > 80.0 and volley["taken"] == 47.0 and volley["paid"] == 47.0 and volley["logged"] and volley["regrew"] == grown.call(47.0), "%s of four shots counts each shot's real hull once %s" % [label, volley])
		# The short lands after the volley, on what the volley left.
		var short := _bite(47.0, 30.0, frenzy, 1, {"shp": 5.0}, 40)
		check(short["dead"] and short["raw"] > 47.0 and short["taken"] == 47.0 and short["paid"] == 47.0 and short["logged"] and short["regrew"] == grown.call(47.0), "%s and a finishing short share the 47 hull %s" % [label, short])
		var spent := _bite(47.0, 104.0, frenzy, 1, {"shp": 5.0}, 40)
		check(spent["dead"] and spent["raw"] > 120.0 and spent["taken"] == 47.0 and spent["paid"] == 47.0 and spent["regrew"] == grown.call(47.0), "%s gains nothing from a short on a spent hull %s" % [label, spent])
		# Plating and grown hull are on the hit record, but a bite has never fed on them and "dealt" has never paid for them.
		for extra in ["overfeedHp", "tempHp"]:
			var plated := _bite(47.0, 104.0, frenzy, 1, {extra: 20.0})
			check(plated["dead"] and plated["taken"] == 67.0 and plated["paid"] == 47.0 and plated["regrew"] == grown.call(47.0), "%s through 20 %s feeds on and pays for the hull alone %s" % [label, extra, plated])
			var stopped := _bite(47.0, 10.0, frenzy, 1, {extra: 40.0})
			check(not stopped["dead"] and stopped["taken"] > 0.0 and stopped["paid"] == 0.0 and stopped["regrew"] == 0.0, "%s stopped by %s feeds on and pays for nothing %s" % [label, extra, stopped])
	var R: Rules = api.R
	var foe: Dictionary = R.caps("enemy")[0]
	foe["hp"] = 12.0; foe["shp"] = 0; R.syncShields(foe)
	var gun := {"id": "test", "k": "battery", "arc": "F", "n": "Test gun", "crit": -1000}
	var first: Dictionary = R.applyHit(R.caps("player")[0], gun, foe, 50.0, 0)
	var second: Dictionary = R.applyHit(R.caps("player")[0], gun, foe, 50.0, 0)
	check(first["hull"] > 12.0 and first["applied"] == 12.0 and second["hull"] > 12.0 and second["applied"] == 0.0, "a hit on a spent hull applies nothing")
	# A Mastery III private wing survives at 1 hull, so the last point is neither lost nor fed on.
	R = _battle({"fac": "chorus", "obj": "rout", "enemies": [{"tpl": "b_razor"}, {"tpl": "b_drone"}]}, ["penitent", "reliquary"])
	var wing: Dictionary = R.B["units"].filter(func(u): return R.jt(u.get("isSq")) and u["side"] == "player")[0]
	R.RUN["lineage"] = {"id": "mott", "picks": [], "capstone": 1, "mastery": 3}
	R.B["tree"] = [{"k": "privateWing", "key": "mott:cap:1", "n": 0.0}]
	wing["treePrivate"] = 1; wing["hp"] = 6.0
	var held: Dictionary = R.applyHit(R.caps("enemy")[0], gun, wing, 50.0, 0)
	check(wing["hp"] == 1 and held["applied"] == 5.0 and held["combat_event"]["hull_applied"] == 5.0, "a wing held at 1 hull applies only what it lost (%s)" % held)
	wing.erase("m3Held"); wing["hp"] = 0.5
	held = R.applyHit(R.caps("enemy")[0], gun, wing, 50.0, 0)
	check(wing["hp"] == 1 and held["applied"] == 0.0 and held["combat_event"]["hull_applied"] == 0.0, "a wing lifted to 1 hull never applies less than nothing (%s)" % held)
