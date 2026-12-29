extends SceneTree
## Issue 4296 (Refs 4211, 4255): enemy ram trades, called shots and spinal aim, overshields, reserves,
## boss and Hunter retreats, the round-save fingerprint, unlock text, teaching strips and the station fallback.

const GUARD = preload("res://tools/ci/check_guard.gd")
const API = preload("res://rules/battle_api.gd")
const Rules = preload("res://rules/rules.gd")
const MapGen = preload("res://rules/map_gen.gd")
const Campaign = preload("res://campaign/campaign.gd")
var api := API.new()
var r: Rules
var u: Dictionary
var p: Dictionary
var failures := 0


func _initialize() -> void:
	GUARD.arm(self, "wave2c_4296_check")
	if api.load_rules() != "":
		quit(1)
		return
	for alt in [false, true]:
		_ram_trade(alt)
		_ram_run(alt)
		_daybreak(alt)
	_called()
	_spinal()
	_overshield()
	_reserves()
	_boss_and_hunter()
	_fingerprint()
	_unlock_text()
	var data := FileAccess.get_file_as_bytes("res://rules/test/map_trial_cases.json.gz")
	var fixtures: Array = JSON.parse_string(data.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP).get_string_from_utf8())
	_teaching(fixtures[0])
	_station_corner(fixtures)
	print("wave 2C: PASS" if failures == 0 else "wave 2C: FAIL (%d)" % failures)
	quit(int(failures > 0))


func _check(ok: bool, label: String) -> void:
	print(("  ok: " if ok else "  FAIL: ") + label)
	failures += int(not ok)


func _setup(alt := false, enemies := ["c_reaver"], fleet := ["penitent"], more := {}) -> void:
	var scenario := {"seed": 4296, "admiral": "vex", "fleet": fleet, "fac": "hullbreakers", "enemies": enemies,
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1}
	scenario.merge(more, true)
	api.new_battle_scenario(scenario)
	r = api.R
	r.B.alt = alt
	r.B.terrain.clear()
	r.B.event = null
	r.AI_LEVEL = "standard"
	r.startSideTurn("enemy")
	p = r.caps("player")[0]
	u = r.caps("enemy")[0]
	p.merge({"q": 11, "r": 8, "facing": 3, "weapons": [], "hp": 200, "maxHp": 200, "shp": 0, "sh": [0, 0, 0, 0]}, true)
	u.merge({"q": 7, "r": 8, "facing": 0, "speed": 3, "mp": 3, "turnsLeft": 1, "weapons": [_gun("doom")],
		"ab": null, "hp": 200, "maxHp": 200}, true)


func _gun(id: String) -> Dictionary:
	var gun := r.mkWeapon(id, "F", {})
	gun.merge({"off": 0, "fired": false, "cdLeft": 0}, true)
	return gun


# A destroyer that dies in the ram, against a cruiser on its last point of hull.
func _setup_trade(alt: bool) -> void:
	_setup(alt)
	p.q = 10
	p.hp = 1
	u.hp = r.ramRunEstimate(u, r.ramInfo(u)).recoil


func _ram_trade(alt: bool) -> void:
	_setup_trade(alt)
	_check(r._ai_would_ram(u, r.ramInfo(u)), "a fatal ram may trade up for a cruiser")
	p.fx = p.fx.duplicate()
	p.fx.lastStand = 1
	_check(not r.tacticRam(u) and not u.dead and r.ramSetup(u, u, 3) == 0, "no fatal ram into an unused Last stand")
	p.usedLastStand = true
	_check(r._ai_would_ram(u, r.ramInfo(u)), "a spent Last stand leaves the trade open")
	_setup_trade(alt)
	r.RUN.relics = ["phylactery"]
	r._runfx = null
	_check(not r.tacticRam(u) and not u.dead, "no fatal ram into a fleet with its Backup frame ready")
	r.B.reviveUsed = true
	_check(r._ai_would_ram(u, r.ramInfo(u)), "a spent Backup frame leaves the trade open")
	u.hp += 1
	r.B.reviveUsed = false
	p.hp = 20
	_check(r._ai_would_ram(u, r.ramInfo(u)), "a save does not stop a ram the attacker survives")
	# Command cost comes from the hull table, so a unit template without one still prices the trade.
	_setup_trade(alt)
	p.t = p.t.duplicate()
	p.t.erase("cp")
	_check(r._ai_would_ram(u, r.ramInfo(u)), "a template without a command cost still trades")


func _ram_run(alt: bool) -> void:
	for before in [0, 1]:
		_setup(alt)
		p.q = 10
		u.hexMoved = before
		_check(r.shooterAimHit(u) == (6.0 if before == 0 else 0.0), "aim before the ram")
		var run: int = r.ramInfo(u).path.size()
		_check(r.ramUnit(u) and run == 2 and u.hexMoved == before + run and r.shooterAimHit(u) == 0.0,
			"a ram run counts as movement and ends the still-ship aim")


func _called() -> void:
	_setup(true)
	p.weapons = [_gun("battery")]
	r.AI_LEVEL = "veteran"
	p.shp = 999
	r.syncShields(p)
	_check(r.aiCalledSec(u, _gun("lance"), p) == "prow", "a piercing lance calls its shot through thick shields")
	_check(r.aiCalledSec(u, _gun("battery"), p) == null, "a battery the shield stops keeps normal aim")
	_check(r.aiCalledSec(u, _gun("ion"), p) == null, "an ion lance the shield stops keeps normal aim")
	r.AI_LEVEL = "standard"
	_check(r.aiCalledSec(u, _gun("lance"), p) == null, "Standard never calls a section")


# Turning toward a blast and firing it must agree on what the blast is worth.
func _spinal() -> void:
	_setup(true, ["ascendant"], ["penitent", "penitent"])
	var second: Dictionary = r.caps("player")[1]
	u.merge({"ab": "nova", "abCd": 0, "dmg": 1.0}, true)
	second.merge({"q": 12, "r": 8, "weapons": [], "hp": 15, "shp": 0, "sh": [0, 0, 0, 0]}, true)
	p.hp = 15
	_check(r._ai_nova_hex(u) != null and _drawn([p, second]), "two weak ships in one blast are worth turning for")
	second.q = 20
	_check(r._ai_nova_hex(u) == null and not _drawn([p, second]), "one weak ship is not")
	p.merge({"hp": 10, "shp": 20, "cov": [0.5, 0.5, 0.5, 0.5]}, true)
	r.syncShields(p)
	_check(r._ai_nova_hex(u) == null and not _drawn([p, second]), "only the shield on the struck side counts")
	# The blast hits the thick front shield from (6, 8), worth 24, and the thin side from (5, 9), worth 18.
	for alt in [false, true]:
		_setup(alt, ["ascendant"])
		u.merge({"q": 5, "r": 8, "ab": "nova", "abCd": 0, "dmg": 0.952, "mp": 4, "weapons": []}, true)
		p.merge({"q": 14, "r": 10, "facing": 4, "hp": 5, "shp": 20}, true)
		r.syncShields(p)
		var plan := r._ai_approach(u, [], [p], false)
		var pose := u.duplicate()
		pose.merge({"q": 5, "r": 9}, true)
		_check(r.hdist(pose, p) == 9 and r._ai_bow_score(pose, plan) == 0, "no pull toward a hex whose shot falls short")
		pose.merge({"q": 6, "r": 8}, true)
		_check(r.hdist(pose, p) == 9 and r._ai_bow_score(pose, plan) > 0, "a pull toward the hex whose shot is worth firing")
		r.aiUnit(u)
		_check(p.dead and u.abCd > 0, "it flies to a hex where it fires and kills")
	# The ship's own old hex is empty by the time it fires.
	_setup(true, ["ascendant"])
	u.merge({"ab": "nova", "abCd": 0, "dmg": 1.0}, true)
	p.q = 9
	var plan := r._ai_approach(u, [], [p], false)
	var back := u.duplicate()
	back.q = 4
	_check(r.hdist(u, p) == 1 and r.hdist(back, p) >= 3 and r._ai_bow_score(back, plan) > 0, "backing off to fire is not blasting itself")


# Whether the blast pulls the ship toward the pose it holds now.
func _drawn(targets: Array) -> bool:
	return r._ai_bow_score(u, r._ai_approach(u, [], targets, false)) > 0


func _daybreak(alt: bool) -> void:
	_setup(alt, ["ascendant"], ["penitent"], {"kind": "boss", "fac": "sunward", "alt": alt, "noStar": true})
	p.merge({"q": 12, "armor": 0, "shMax": 0, "fx": {}}, true)
	r.B.cmdENext = 2
	api.round_saves = true
	if alt: api.end_activation(p.id)
	else: api.end_turn()
	u.merge({"q": 5, "mp": 0, "turnsLeft": 0, "ab": "nova", "abCd": int(alt), "crit": -1000, "dmg": 1.0, "weapons": []}, true)
	var events := api.step()
	api.round_saves = false
	var shot: Dictionary = api.view().locked_blast
	var save := api.take_round_snapshot()
	_check(not shot.is_empty() and not save.is_empty() and save.round == 2, "Daybreak announces a loaded or nearly ready shell before the round save")
	if shot.is_empty() or save.is_empty(): return
	_check(shot.shooter == u.id and shot.due_round == 2 and r.hdist(p, shot.center) == 0 and not events.any(func(e): return e.t == "ability" and e.ab == "nova"), "no surprise shell")
	var decoded: Dictionary = API.Snap.unpack(save.bytes, save.size).root
	var board: Dictionary = decoded.B
	for bad in [{"blast_cancellations": {}}, {"units": [p]}, {"units": [u.merged({"dead": true}, true)]}]:
		decoded.B = board.merged(bad, true)
		_check(not api._round_snapshot_has_shape(decoded), "Continue needs a living shooter and an array of cancellations")
	for steps in [0, 1, 2]:
		var fresh := API.new()
		fresh.load_rules()
		_check(fresh.restore_round(save.bytes, save.size, save.fp) == "" and fresh.view().locked_blast == shot and fresh._alt == alt, "Continue preserves the exact blast and turn mode")
		var ship: Dictionary = fresh.unit(p.id)
		ship.merge({"cls": "Dreadnought", "facing": 0}, true)
		if steps > 0:
			_check(fresh.move(ship.id, {"q": p.q + steps, "r": p.r, "f": 0, "cost": steps}), "a marked ship can move through and out of the blast")
		if alt: fresh.end_activation(ship.id)
		else: fresh.end_turn()
		var fired := fresh.step().filter(func(e): return e.t == "command" or (e.t == "ability" and e.ab == "nova"))
		var boss: Dictionary = fresh.unit(u.id)
		_check(fired.size() == 2 and fired[0].t == "command" and fired[1].hex == shot.center and fresh.view().locked_blast.is_empty(), "Wrath then one shell at the original center, even on a clean dodge")
		_check(ship.hp == p.hp - [40, 20, 0][steps] and boss.abCd == fresh.R.abilityCd(boss) - int(alt), "one hit per long hull, normal cooldown at distance %d" % steps)
	if alt:
		r.B.tree = [{"k": "firstThroat", "key": "matriarch:C:0:0"}]
		p.activated = true
		r.aiUnit(u)
		_check(r.B.tr.firstThroatUsed == 1 and api.view().locked_blast == shot, "a skipped activation preserves the mark")
	var wing := r.makeWing(u, {"q": 10, "r": 8}, "bomber")
	wing.mp = 3
	r.sqAct(wing)
	_check(r.hdist(wing, shot.center) > 1, "a bomber forgoes an adjacent strike inside the blast")
	var escort := r.makeUnit("enemy", "penitent")
	r.B.units.append(escort)
	escort.merge({"q": 13, "r": 8, "facing": 0, "mp": 2, "weapons": []}, true)
	r.aiUnit(escort)
	_check(r.hdist(escort, shot.center) > 1 and r.launchHexes(escort).all(func(h): return r.hdist(h, shot.center) > 1), "the escort exits and replacement wings launch clear")
	escort.merge({"q": 14, "r": 8, "cls": "Dreadnought", "facing": 3}, true)
	p.r += 3
	u.merge({"mp": 0, "turnsLeft": 0}, true)
	r.B.blast_cancellations = {}
	r.aiUnit(u)
	_check(u.abCd == 0 and p.hp == 200 and r.B.get("blast_cancellations", [{}])[0].get("reason") == "escort", "a friendly bow cancels despite another valuable center")
	_check(r.B.has("locked_blast"), "only a new warning can threaten the new center")
	r.killUnit(u, p)
	_check(api.view().locked_blast.is_empty(), "death clears Daybreak's mark")
	_setup(alt, ["ascendant"], ["penitent"], {"kind": "boss", "fac": "sunward"})
	u.merge({"ab": "nova", "abCd": 0, "hp": 70, "mp": 0, "turnsLeft": 0, "weapons": []}, true)
	p.merge({"activated": true, "weapons": [_gun("doom").merged({"dmg": 200, "r": 9, "acc": 100}, true)]}, true)
	r.B.tree = [{"k": "firstThroat", "key": "matriarch:C:0:0"}]
	r.aiUnit(u)
	_check(r.B.tr.firstThroatUsed == 1 if alt else u.braced, "Daybreak skips or braces with a loaded cannon")
	_check(u.get("noNovaTarget", false) and not r.B.has("locked_blast"), "no unannounced shot after a skip or Brace")


func _setup_shield(pool: float, skill := "", mastery := 0, boons := []) -> void:
	_setup(true, ["c_reaver"], ["penitent"], {"admiral": "maren", "fac_player": "meridian", "fleet": ["h_vanguard"],
		"boons": boons, "lineage": {"id": "maren", "picks": [], "capstone": 1, "mastery": mastery}})
	r.B.tree = [] if skill == "" else [{"k": skill, "key": "maren:cap:1", "n": 0.1}]
	r.B.treePending = []
	p.merge({"shMax": 100, "shp": pool, "regen": 5, "regenLock": null, "chainCut": 0}, true)
	p.st.shieldOff = 0
	r.syncShields(p)


func _overshield() -> void:
	# Each entry recharges the flagship once. Below the cap the pool fills; above it nothing is lost.
	var recharges := {
		"Fortress brace": func():
			p.fx = p.fx.duplicate()
			p.fx.bastion = 1
			r.giveOrder(p, "brace"),
		"Shield surge": func():
			p.merge({"ab": "surge", "abCd": 0}, true)
			r.useAbility(p),
		"Shield wall Command": func(): r.useCommand("player"),
		"shared recharge": func(): _pending("rechargeLit"),
		"Stillness recharge": func(): _pending("oathStillness"),
		"second Shield wall round": func(): _pending("ironTestament"),
	}
	var filled := {"shared recharge": 15.0, "Stillness recharge": 60.0, "second Shield wall round": 60.0}
	for name in recharges:
		_setup_shield(10)
		recharges[name].call()
		_check(p.shp == filled.get(name, 100.0), name + " recharges a low shield")
		_setup_shield(95)
		recharges[name].call()
		_check(p.shp == 100, name + " stops at the cap")
		_setup_shield(125)
		recharges[name].call()
		_check(p.shp == 125 and p.sh == _sides(125), name + " keeps an overshield")
	# Storm Mantle and Eye of the Storm recharge at the start of the turn, after Unbroken Standard has held the overshield.
	for boon in ["", "s_regen", "L_storm"]:
		var label: String = {"": "turn", "s_regen": "Storm Mantle", "L_storm": "Eye of the Storm"}[boon]
		var boons := [] if boon == "" else [{"id": boon, "r": 0}]
		_setup_shield(125, "flagshipStandard", 3, boons)
		_check((boon == "") == (r.z0(p.fx.get("stormRegen")) == 0), label + " recharge is wired")
		r.startSideTurn("player")
		_check(p.shp == 125 and p.sh == _sides(125), label + " recharge keeps Unbroken Standard's overshield")
		_setup_shield(125, "flagshipStandard", 0, boons)
		r.startSideTurn("player")
		_check(p.shp == 100, label + " recharge ends any other overshield")
		_setup_shield(10, "flagshipStandard", 3, boons)
		r.startSideTurn("player")
		_check(p.shp == minf(100.0, 15.0 + roundf(100.0 * r.z0(p.fx.get("stormRegen")))), label + " recharge fills a low shield")


func _pending(kind: String) -> void:
	r.B.tree = [{"k": "columnStraight", "key": "maren:cap:0", "n": 0}]
	r.B.treePending = [{"k": kind, "r": r.B.round - 1}]
	r.treeRoundStart()


func _sides(pool: float) -> Array:
	var probe := p.duplicate()
	probe.shp = pool
	r.syncShields(probe)
	return probe.sh


func _reserves() -> void:
	for off in [false, true]:
		_setup(true, ["c_reaver"], ["penitent", "penitent"])
		var second: Dictionary = r.caps("player")[1]
		second.merge({"q": 20, "r": 14, "hp": 1, "shMax": 100, "shp": 100, "regen": 0, "treeOff": int(off)}, true)
		r.syncShields(second)
		r.B.terrain[r.hkey(20, 14)] = "storm"
		var where := "in reserve" if off else "on the board"
		r.startSideTurn("player")
		_check(second.shp == (100 if off else 90), "ion storm and a ship " + where)
		r.B.terrain.clear()
		r.B.event = {"k": "flare", "r": r.B.round, "done": true}
		r.startSideTurn("player")
		_check(second.shp == (100 if off else 0), "solar flare and a ship " + where)
		r.B.event = null
		r.B.well = {"q": 20, "r": 14}
		var points: float = second.mp
		r.startSideTurn("player")
		_check(r.jt(second.get("dead")) != off, "dead star and a ship " + where)
		_check(not off or second.mp == points, "no gravity assist " + where)


func _setup_boss(hull: float) -> Array:
	_setup(true, ["ascendant", "c_marauder", "c_reaver"], ["penitent"], {"kind": "boss"})
	var ships := r.caps("enemy")
	for ship in ships: ship.merge({"boss": false, "hunterFlag": false}, true)
	r.B.erase("escortsFled")
	r.B.erase("hunterBroken")
	r.B.hunter = {"weak": ["anchor"], "revealed": [], "fac": "eclipse"}
	ships[0].merge({"boss": true, "maxHp": 400, "hp": 400 * hull}, true)
	return ships


func _boss_and_hunter() -> void:
	var ships := _setup_boss(0.5)
	ships[1].hunterFlag = true
	r.escortsBreak()
	_check(r.B.escortsFled and not ships[0].dead and ships[0].burning, "the boss burns at half hull")
	_check(not ships[1].dead and not r.jt(ships[1].get("fled")), "the Hunter stays beside his boss")
	_check(ships[2].dead and ships[2].fled, "the other escorts flee the boss")
	ships = _setup_boss(1.0)
	ships[1].merge({"hunterFlag": true, "maxHp": 200, "hp": 100}, true)
	r.hunterBreak()
	_check(r.B.hunterBroken and ships[2].dead and ships[2].fled, "a burning Hunter loses his escorts")
	_check(not ships[0].dead and not ships[1].dead and not r.jt(r.B.over), "the boss does not flee with them")
	ships = _setup_boss(0.55)
	ships[0].hunterFlag = true
	r.hunterBreak()
	_check(not r.jt(r.B.get("hunterBroken")) and not ships[1].dead and not ships[2].dead, "a boss cannot set off the Hunter's rout")
	# The revived Eclipse rival's last fight: he falls, then the boss reaches half hull before the wreck can rise.
	var scenarios: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/test/scenarios.json"))
	for boss_hull in [1.0, 0.5]:
		api.new_battle_scenario(scenarios.s1480)
		r = api.R
		var hunter: Dictionary = r.caps("enemy").filter(func(x): return r.jt(x.get("hunterFlag")))[0]
		var boss: Dictionary = r.caps("enemy").filter(func(x): return r.jt(x.get("boss")))[0]
		var escort: Dictionary = r.caps("enemy").filter(func(x): return not is_same(x, hunter) and not is_same(x, boss))[0]
		r.killUnit(hunter, null)
		r.killUnit(escort, null)
		escort.riseAt = hunter.riseAt
		_check(hunter.dead and hunter.riseAt == r.B.round + 1, "the fallen Hunter is due back next round")
		boss.hp = boss.maxHp * boss_hull
		r.startSideTurn("enemy")
		_check(r.jt(r.B.get("escortsFled")) == (boss_hull == 0.5), "escorts and a boss at %d%% hull" % roundi(boss_hull * 100))
		r.B.round += 1
		r.startSideTurn("enemy")
		_check(not hunter.dead and hunter.hp > 0, "the Hunter rises beside his boss")
		_check(escort.dead == (boss_hull == 0.5), "an escort's wreck rises only if the escorts held")


func _fingerprint() -> void:
	var parts := API.snapshot_fingerprint().split(":")
	for file in ["rules.gd", "map_gen.gd"]:
		_check(FileAccess.get_file_as_string("res://rules/" + file).md5_text().left(12) in parts, "a round save knows its " + file)


# Each unlock names every fleet it helps, by what the shipyard really adds.
func _unlock_text() -> void:
	var c := Campaign.new()
	_check(c.load_tables() == "", "campaign tables")
	var names := {"sunward": "Sunward", "hullbreakers": "Hullbreaker", "chorus": "Chorus", "glasswrights": "Glasswright",
		"meridian": "Meridian", "eclipse": "Eclipse"}
	var carrier: String = c.LEGACY.u_carrier.d
	var clauses: PackedStringArray = c.LEGACY.u_battleship.d.split(", and carriers to ")
	_check(clauses.size() == 2, "the battleship unlock says who gets a carrier")
	if clauses.size() != 2: return
	for fac in names:
		_check(carrier.contains(names[fac]) == (_adds(c, "reliquary", fac) == "Carrier"), "carrier unlock and " + fac)
		var adds := _adds(c, "cathedral", fac)
		_check(clauses[0].contains(names[fac]) == (adds == "Battleship"), "battleship unlock and " + fac)
		_check(clauses[1].contains(names[fac]) == (adds == "Carrier"), "battleship unlock, carrier for " + fac)


func _adds(c, unlock: String, fac: String) -> String:
	var hull: String = c.equivHull(unlock, fac)
	for standard in ["warden", "harrow", "penitent"]:
		if c.equivHull(standard, fac) == hull: return ""
	return c.HULLS[hull].cls


# R366: the first two battles use the open strip. It has never held an ion storm.
func _teaching(fixture: Dictionary) -> void:
	r = Rules.new()
	r.load_tables(Rules.TABLES_PATH)
	var storms := {true: 0, false: 0}
	var swapped := 0
	var debris := 0
	for seed in 24:
		for lesson in [true, false]:
			for map in ["storm", "belt"]:
				for cond in [null, "ion"]:
					var cfg: Dictionary = fixture.cfg.duplicate(true)
					cfg.merge({"seed": seed, "map": map, "obj": "ambush" if seed % 2 == 1 else "rout"}, true)
					if lesson: cfg.edgeFeature = true
					r.RUN = fixture.run.duplicate(true)
					r.RUN.map = {"cond": cond}
					r.startBattle(cfg)
					if r.B == null:
						_check(false, "teaching strip %d" % seed)
						continue
					var terrain: Array = r.B.terrain.values()
					storms[lesson] += terrain.count("storm")
					if lesson and map == "storm": swapped += terrain.count("neb")
					if lesson and map == "belt": debris += int("debris" in terrain)
	_check(storms[true] == 0, "no ion storm on a teaching strip")
	_check(swapped == 0, "no nebula takes its place")
	_check(debris == 48, "a lesson keeps its other terrain")
	_check(storms[false] > 0, "later battles keep their storms")


# On the last draw the station takes the outer corner before the fleets line up. Without that, long lines fill every
# station site and these battles cannot start.
func _station_corner(fixtures: Array) -> void:
	var boards := 0
	var failed := []
	for i in range(2, fixtures.size(), 3):
		var cfg: Dictionary = fixtures[i].cfg.duplicate(true)
		if cfg.obj == "defend": continue
		cfg.map = "station"
		r.RUN = fixtures[i].run.duplicate(true)
		r._start_on_layout(cfg, false, int(cfg.seed), MapGen.FALLBACK)
		boards += 1
		var ok := r.B != null and MapGen.validate(r)
		if ok:
			var bounds := r.boardBounds()
			var corner := MapGen._offset(bounds.c0 + 2, bounds.r0 + 2)
			ok = MapGen._cell(r.B.map.station) == corner and r.B.terrain.values().count("station") == 19
		if not ok: failed.append(i)
	_check(boards == 104 and failed.is_empty(), "the last station draw starts from its corner on %d boards %s" % [boards, failed])
