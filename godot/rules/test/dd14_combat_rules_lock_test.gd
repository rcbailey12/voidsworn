# Issue 4678. Exercise the live rules, including the forecast, records and deferred effects.
extends SceneTree

const API = preload("res://rules/battle_api.gd")
const Rules = preload("res://rules/rules.gd")
var api := API.new()
var r: Rules
var p: Dictionary
var e: Dictionary
var checks := 0
var failures := 0


func _init() -> void:
	var err := api.load_rules()
	if err != "":
		printerr(err)
		quit(2)
		return
	r = api.R
	for test in [_gun, _ticks, _blasts, _volley_extras, _nonlethal, _ram, _wall, _engines,
			_nothing_broken, _intact_engine, _shield_turn, _rise]:
		var before := checks
		test.call()
		check(checks > before, "%s ran" % test.get_method())
	print("DD14 combat rules: %d checks, %d failed" % [checks, failures])
	quit(1 if failures else 0)


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)


func fresh(more := {}) -> void:
	api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": "sunward", "fleet": ["warden"],
		"fac": "hullbreakers", "enemies": ["c_reaver", "c_reaver"], "sector": 1,
		"kind": "battle", "obj": "rout", "shape": "open", "map": "open", "dep": "line"}.merged(more, true))
	r.B["terrain"] = {}
	r.B["cp0"] = null
	r._tc = {}
	r._runfx = null
	p = r.caps("player")[0]
	e = r.caps("enemy")[0]
	for u: Dictionary in r.B["units"]:
		u.merge({"shp": 0, "armor": 0.0, "hp": 200.0, "maxHp": 200.0, "fx": {}, "crit": -1000.0}, true)
		r.syncShields(u)
		u["q"] = 12
		u["r"] = 9
	p.merge({"q": 5, "r": 5, "facing": 0, "mp": 4}, true)
	e.merge({"q": 8, "r": 5, "facing": 3, "mp": 4}, true)
	r.events_on = true
	r.events.clear()


func layers(u: Dictionary, plating: float, grown: float) -> void:
	u["overfeedHp"] = plating
	u["tempHp"] = grown


func record(u: Dictionary, amount: float, paid: float, label: String) -> void:
	var hits: Array = r.B.get("combat_events", []).filter(func(h): return h["target_ship_id"] == u["id"])
	check(not hits.is_empty(), label + " recorded")
	if hits.is_empty(): return
	var h: Dictionary = hits.back()
	var credited: float = h["hull_credited"] if h.has("hull_credited") else h["hull_applied"]
	check(h["hull_applied"] == amount and credited == paid,
		"%s applied %s, paid %s" % [label, h["hull_applied"], credited])


func _gun() -> void:
	fresh()
	layers(e, 8, 6)
	var gun: Dictionary = p["weapons"][0]
	var first := r.applyHit(p, gun, e, 5, 0)
	check(first.hull == 0 and e.overfeedHp == 3 and e.tempHp == 6 and e.hp == 200, "gun spends plating first")
	record(e, 5, 0, "gun on plating")
	var second := r.applyHit(p, gun, e, 13, 0)
	check(second.hull == 4 and e.overfeedHp == 0 and e.tempHp == 0 and e.hp == 196 and p.dealt == 4, "gun overflow")
	record(e, 13, 4, "gun through both layers")


func _ticks() -> void:
	fresh()
	layers(p, 3, 5)
	p.st.acid = 1
	p.st.fire = 1
	p.st.fireDmg = 6
	r.startSideTurn("player")
	var hits: Array = r.B["combat_events"]
	check(hits.size() == 2 and hits[0].hazard_name == "Acid" and hits[0].hull_applied == 4 and hits[0].hull_credited == 0, "acid tick")
	check(p.overfeedHp == 0 and p.tempHp == 0 and p.hp == 198 and e.dealt == 0, "acid and fire share layers")
	record(p, 6, 0, "fire")
	layers(p, 2, r.WELL_DMG)
	r.B["well"] = {"q": p.q + 1, "r": p.r}
	r.wellTick(p, [])
	check(p.hp == 198 and p.overfeedHp == 0 and p.tempHp == 2 and hits.back().attacker_ship_id == "", "dead star has no attacker")
	record(p, r.WELL_DMG, 0, "dead star")


func _blasts() -> void:
	for pyre in [false, true]:
		fresh()
		var near: Dictionary = r.caps("enemy")[1]
		near.merge({"q": 9, "r": 5}, true)
		layers(near, 4, 3)
		p.fx = {"chainBoom": 10, "pyreNova": pyre}
		e.hp = 0
		r.killUnit(e, p)
		r.flush_deferred()
		var kind := "pyre_nova" if pyre else "chain_boom"
		check(near.hp == 197 and near.overfeedHp == 0 and near.tempHp == 0 and p.dealt == 0, kind)
		check(r.B.combat_events.back().weapon_id == kind, kind + " source")
		record(near, 10, 0, kind)


func _volley_extras() -> void:
	fresh()
	e.shp = 1
	e.shMax = 100
	r.syncShields(e)
	p.fx.arcShort = 12
	e.braced = true
	e.fx.riposte = 8
	layers(p, 3, 4)
	layers(e, 4, 20)
	var gun: Dictionary = r.mkWeapon("battery", "F", {})
	var res := {"shield": 0, "hull": 0, "crits": 0, "hits": 0, "misses": 0, "sys": null}
	r.landVolley(p, gun, e, {"quad": 0, "shBefore": e.shp, "shots": [true], "called": null, "res": res,
		"per": func(_rear, _bonus): return 8.0})
	var first: Dictionary = r.B.combat_events[0]
	check(e.shp == 0 and e.overfeedHp == 0 and e.tempHp == 12 - first.hull_applied and e.hp == 200, "arc short after a shield break")
	check(p.dealt == 0 and res.hull == 0, "no paid damage from the absorbed short")
	record(e, 12, 0, "arc short")
	check(p.hp == 199 and p.overfeedHp == 0 and p.tempHp == 0 and e.dealt == 1, "Brace counter-fire")
	record(p, 8, 1, "counter-fire")


func _nonlethal() -> void:
	fresh({"relics": ["mirror", "coolant"]})
	layers(e, 4, 8)
	e.hp = 1
	r.applyHit(e, e.weapons[0], p, 20, 0)
	check(e.hp == 1 and e.overfeedHp == 0 and e.tempHp == 2 and p.dealt == 0, "mirror hits layers even at one HP")
	record(e, 10, 0, "mirror")
	layers(p, 2, 3)
	p.hp = 2
	check(r.useAbility(p) and p.hp == 1 and p.overfeedHp == 0 and p.tempHp == 0, "coolant spends both layers before the floor")
	record(p, 6, 0, "coolant")
	fresh({"admiral": "voice", "fac_player": "chorus", "fleet": ["b_spitter"],
		"lineage": {"id": "voice", "picks": ["voice:A:1:0"], "capstone": null}})
	r.B.treePending.append({"k": "burnStays", "r": r.B.round, "map": {e.id: 100}})
	layers(e, 6, 5)
	e.hp = 2
	r.B.round += 1
	r.treeRoundStart()
	check(e.hp == 1 and e.overfeedHp == 0 and e.tempHp == 0 and p.dealt == 0, "The Burn Stays stops at one after layers")
	record(e, 12, 0, "The Burn Stays")

func _ram() -> void:
	fresh()
	p.size = 1.0
	p.fx.ramSplash = 0.5
	e.armor = 0.5
	var plain := r.ramRunEstimate(p, r.ramInfo(p))
	e.shredded = 0.1
	e.m3StripR = {"r": r.B.round, "v": 0.1}
	e.riderStripR = r.B.round
	var stripped := r.ramRunEstimate(p, r.ramInfo(p))
	e.braced = true
	var braced := r.ramRunEstimate(p, r.ramInfo(p))
	# Two hexes head on. Sunward has 60 raw, half of 50% then 20% armor, then Brace takes 40% off.
	check(plain.dmg == 45 and stripped.dmg == 54 and braced.dmg == 32, "strips and Brace %s/%s/%s" % [plain.dmg, stripped.dmg, braced.dmg])
	var near: Dictionary = r.caps("enemy")[1]
	near.merge({"q": 9, "r": 5}, true)
	layers(near, 5, 8)
	layers(p, 40, 50)
	layers(e, 8, 10)
	var guess := r.ramRunEstimate(p, r.ramInfo(p))
	check(guess.dmg == 14 and e.overfeedHp == 8 and e.tempHp == 10, "forecast leaves layers intact")
	check(r.ramUnit(p) and e.hp == 200 - guess.dmg and p.dealt == guess.dmg, "ram forecast matches real hull")
	record(e, 32, 14, "ram")
	check(guess.recoil > 0 and p.hp == 200 - guess.recoil and p.overfeedHp == 40 and p.tempHp == 50, "recoil bypasses layers")
	var recoil: Dictionary = r.B.combat_events[1]
	check(e.dealt == 0 and recoil.weapon_id == "ram_recoil" and recoil.attacker_ship_id == e.id, "recoil keeps its source without dealt credit")
	record(p, guess.recoil, 0, "recoil")
	check(near.hp == 197 and near.overfeedHp == 0 and near.tempHp == 0, "shockwave uses its own target's layers")
	record(near, 16, 0, "ram shockwave")


func _wall() -> void:
	var scenario := {"admiral": "khepra", "fac_player": "eclipse", "fleet": ["d_jackal"],
		"lineage": {"id": "khepra", "picks": [], "capstone": 0}}
	fresh(scenario)
	r.B.cmd = {"id": "iron", "round": r.B.round, "tier": 0}
	layers(p, 29, 11)
	r.applyHit(e, e.weapons[0], p, 50, 0)
	check(p.treeRoundDmg == 30 and p.hp == 200 and p.tempHp == 10, "gun spends Iron Wall before extra hull")
	var info = r.ramInfo(e)
	var guess := r.ramRunEstimate(e, info)
	check(guess.dmg == 10 and p.treeRoundDmg == 30 and p.tempHp == 10 and not p.has("m3Repay"), "forecast uses remaining headroom once")
	check(r.ramUnit(e) and p.hp == 200 - guess.dmg and p.tempHp == 0 and p.treeRoundDmg == 50, "gun plus ram capped at 25%")
	record(p, 20, 10, "capped ram")
	check(r.applyHit(e, e.weapons[0], p, 90, 0).hull == 0 and p.hp == 190, "ram left no room for another gun")
	layers(p, 9, 7)
	var cost := r._spend_hull(p, 6, r._combat_source(null, {}, "Hull cost"))
	check(p.hp == 184 and p.overfeedHp == 9 and p.tempHp == 7 and p.treeRoundDmg == 50, "self-spend bypasses layers and cap")
	check(cost.attacker_ship_id == "" and cost.hull_credited == 0, "self-spend has no attacker")
	r.B.round += 1
	r.treeRoundStart()
	check(p.treeRoundDmg == 0 and r.ramEstimate(e, p, 2).dmg > 0, "fresh round releases the cap")
	fresh(scenario)
	r.B.cmd = {"id": "iron", "round": r.B.round, "tier": 0}
	p.treeRoundDmg = 50
	layers(p, 9, 7)
	var forecast := r.ramRunEstimate(p, r.ramInfo(p))
	check(forecast.recoil > 0 and r.ramUnit(p) and p.hp == 200 - forecast.recoil, "an exhausted Iron Wall cannot stop recoil")
	check(p.overfeedHp == 9 and p.tempHp == 7 and p.treeRoundDmg == 50 and e.dealt == 0, "recoil bypasses layers and the ledger without paying the target")


func _engines() -> void:
	fresh()
	var eng: Dictionary = e.sec.eng
	r.damageSection(e, "eng", eng.max - 1, p)
	check(r.systemDamage(e, "eng") == "Engines hit" and e.st.engine > 0, "engine critical")
	r.repairSection(e, "eng", 0.25)
	check(eng.hp > 1 and eng.hp < eng.max and e.st.engine > 0, "partial engine repair keeps penalty")
	r.repairSection(e, "eng", 1.0)
	check(eng.hp == eng.max and e.st.engine == 0, "full engine patch clears penalty")
	var turns = e.turns
	r.damageSection(e, "eng", eng.max, p)
	check(eng.broken and r.repairSection(e, "eng", 0.2) and e.turns == turns and e.st.engine == 0, "broken engine rebuild")
	eng.hp = eng.max - 1
	r.systemDamage(e, "eng")
	r.runCommand("enemy", r.BOSS_CMD["chorus"], 1)
	check(eng.hp == eng.max and e.st.engine == 0, "Restore repairs an intact engine")
	eng.hp = eng.max - 2
	r.systemDamage(e, "eng")
	e.ab = "regrow"
	e.hp = 190
	check(r.useAbility(e) and eng.hp == eng.max and e.st.engine == 0, "Regrow heals the engine section")
	eng.hp = eng.max - 1
	r.systemDamage(e, "eng")
	e.merge({"boss": true, "burning": true, "abCd": 0, "hp": 180}, true)
	r.repairSection(e, "eng", 1.0)
	r.runCommand("enemy", r.BOSS_CMD["chorus"], 1)
	check(not r.useAbility(e) and e.hp == 180 and eng.hp == eng.max - 1 and e.st.engine > 0, "burning boss refuses repairs")


func _nothing_broken() -> void:
	for source in ["gun", "ram"]:
		fresh({"admiral": "vesh", "fac_player": "hullbreakers", "fleet": ["c_reaver"],
			"lineage": {"id": "vesh", "picks": [], "capstone": 1}})
		var eng: Dictionary = p.sec.eng
		r.damageSection(p, "eng", eng.max - 1, e)
		r.systemDamage(p, "eng")
		check(eng.hp == 1 and p.st.engine == 1, source + " starts with a damaged, slowed engine")
		p.facing = 3
		r.rng.rnd_seed(1)   # The ram does not roll a fresh system hit after the repair.
		if source == "ram":
			check(r.ramUnit(e), "ram into the stern")
		else:
			r.applyHit(e, e.weapons[0], p, 10, 2)
		check(r.B.tr.get("nothingSaved") == 1 and eng.hp == eng.max and not eng.get("broken"),
			source + " triggers Nothing Stays Broken on the engine")
		check(p.st.engine == 0, source + " capstone repair clears the engine critical")
		r.startSideTurn("player")
		check(p.mp == p.speed, source + " restores full movement next turn")


func _intact_engine() -> void:
	for repair in ["weldMatters", "growHurts", "regrow"]:
		for quad in [0, 1]:
			var adm := "vesh" if repair == "weldMatters" else "mending"
			var key := adm + ":A:0:0"
			fresh({"admiral": adm, "fac_player": r.ADMIRALS[adm].fac,
				"fleet": ["c_reaver" if adm == "vesh" else "b_spitter"],
				"lineage": {"id": adm, "picks": [] if repair == "regrow" else [key], "capstone": null}})
			# A critical on a different section can still roll Engines hit.
			var gun: Dictionary = r.mkWeapon("battery", "F", {})
			var res := {"shield": 0, "hull": 0, "crits": 0, "hits": 0, "misses": 0, "sys": null}
			e.crit = 100
			e.fx.critSys = 1
			r.rng.rnd_seed(557)
			r.landVolley(e, gun, p, {"quad": quad, "shBefore": 0, "shots": [true], "called": null, "res": res,
				"per": func(_rear, _bonus): return 8.0})
			var section: String = r.SEC_OF_QUAD[quad]
			var label: String = repair + " after " + section + " critical"
			check(res.sys == "Engines hit" and p.st.engine == 1 and p.sec.eng.hp == p.sec.eng.max
				and p.sec[section].hp < p.sec[section].max, label + " leaves the engine at full HP")
			p.burning = true
			check(r._mend_worst_first(p, 1.0).is_empty(), label + " refuses a burning ship")
			r._regrow_sections(p, 50)
			check(p.st.engine == 1 and p.sec[section].hp < p.sec[section].max, label + " keeps the penalty while burning")
			p.burning = false
			if repair == "regrow":
				check(r.useAbility(p), "Chorus Regrow")
			else:
				r.B.treeChoices = {"ship": p.id}
				r.runCommand("player", r.ADMIRALS[adm].cmd, 1)
				check(r.B.treeStats.get(key, 0) > 0, label + " uses the upgraded Restore")
			check(p.hp == p.maxHp and p.sec[section].hp == p.sec[section].max and p.st.engine == 0, label + " repairs the ship and clears the penalty")


func _shield_turn() -> void:
	for glass in [false, true]:
		fresh({"fac": "glasswrights", "enemies": ["i_blade"]} if glass else {})
		e.merge({"shMax": 400, "regen": 100, "shp": 0, "shHit": [0, 0, 0, 0], "chainCut": 0.5}, true)
		e.fx.stormRegen = 0.18
		e.st.shieldOff = 1
		r.syncShields(e)
		r.startSideTurn("enemy")
		check(e.st.shieldOff == 0 and e.shp == 0 and e.chainCut == 0.5, "disabled turn blocks all three recharges")
		e.regenLock = 1
		r.startSideTurn("enemy")
		check(e.shp == 0 and e.chainCut == 0.5, "ion lock holds the cut too")
		r.startSideTurn("enemy")
		check(e.shp == (400 if glass else 86) and e.chainCut == 0, "first eligible recharge uses the cut")
		if glass:
			e.shp = 0
			e.shHit = [1, 0, 0, 0]
			e.st.shieldOff = 1
			r.startSideTurn("enemy")
			r.startSideTurn("enemy")
			check(e.shp == 400, "disabled turn still ages the previous shield strike")


func _rise() -> void:
	fresh({"fac": "eclipse", "enemies": ["d_harvester", "d_totality", "d_jackal"]})
	r.B.legion.enemy = {"max": 1, "used": 0}
	var big: Dictionary = r.caps("enemy")[1]
	var cell: String = r.hkey(e.q, e.r)
	e.hp = 0
	r.killUnit(e, p)
	check(e.size >= 0.7 and e.get("riseAt") != null, "wreck-sized cruiser booked the rise")
	big.hp = 0
	r.killUnit(big, p)
	check(e.get("riseAt") == null and big.get("riseAt") != null and not r.B.terrain.has(cell) and not e.has("hulk"), "displaced rise leaves open space")
	fresh({"fac": "eclipse", "enemies": ["d_harvester", "d_jackal"]})
	r.B.legion.enemy = {"max": 1, "used": 0}
	e.hp = 0
	r.killUnit(e, p)
	cell = r.hkey(e.q, e.r)
	# Occupy the wreck's hex with a ship and block every alternate hex within two steps.
	p.q = e.q
	p.r = e.r
	for h in r.boardHexes():
		var distance := r.hdist(e, h)
		if distance > 0 and distance <= 2: r.B.terrain[r.hkey(h.q, h.r)] = "hulk"
	r._ter_was = null
	check(e.get("riseAt") != null and r.legionRiseHex(e) == null and not r.legionRise(e), "no legal rise hex")
	p.q -= 3
	check(e.dead and e.get("riseAt") == null and not e.has("hulk") and not r.B.terrain.has(cell) and r.legionRiseHex(e) != null, "blocked rise leaves open space")
