extends SceneTree
## Issue 4638: compare a round of alternating replies with the live enemy queues.

const GUARD = preload("res://tools/ci/check_guard.gd")
const API = preload("res://rules/battle_api.gd")
const Rules = preload("res://rules/rules.gd")
const SimBattle = preload("res://rules/sim/sim_battle.gd")
const SimBot = preload("res://rules/sim/sim_bot.gd")
const TABLES := "res://rules/data/tables.json"


class RoundProbe extends "res://rules/sim/sim_battle.gd":
	var replies := []

	func startSideTurn(_side) -> int:
		return 0

	func _enemy_batch(batch: Array, player_has_ships: bool) -> void:
		replies.append(batch.map(func(u): return u.id))
		super._enemy_batch(batch, player_has_ships)

	func aiUnit(_unit) -> void:
		pass # Let the real batch mark activations without moving or firing.

	func roundStartBoth() -> void:
		B.over = true


class Pilot extends "res://rules/sim/sim_bot.gd":
	var kill_first := false

	func bot_unit(ship: Dictionary) -> void:
		if ship.id != 0:
			return
		if kill_first:
			rules.caps("enemy")[0].dead = true
		# A wing launched after the opening swarm must act before the ship.
		rules.B.units.append({"id": "wing", "side": "enemy", "isSq": true, "speed": 1})


class RetreatBot extends SimBot:
	func choose_retreat() -> bool:
		withdrew = true
		return true


func _initialize() -> void:
	GUARD.arm(self, "sim_battle_order_check")
	var ok := _check("fastest then roster tail", 2, [1, 5, 3], [["wing", "e1"], ["e0", "e2"]])
	ok = _check("stable ties", 3, [2, 5, 5, 4], [["wing", "e1"], ["e2"], ["e0", "e3"]]) and ok
	ok = _check("last player", 1, [1, 5, 3], [["wing", "e0", "e1", "e2"]]) and ok
	ok = _check("destroyed before reply", 2, [6, 2, 4], [["wing", "e2"], ["e1"]], true) and ok
	ok = _check_classic_start_campaign() and ok
	ok = _check_classic_bot_parity() and ok
	ok = _check_lock_react() and ok
	ok = _check_blast_cancel_and_no_lock_identity() and ok
	quit(0 if ok else 1)


func _live_round(board: Dictionary, kill_first: bool) -> Array:
	var api := API.new()
	var rules := Rules.new()
	api.R = rules
	rules.AI_LEVEL = "standard"
	rules.B = board
	var pilot := Pilot.new(rules)
	pilot.kill_first = kill_first
	var replies := []
	for ship in rules.caps("player"):
		pilot.bot_unit(ship)
		ship.activated = true
		api._ai_step_begin()
		replies.append(api._queue.map(func(u): return u.id))
		for unit in api._queue:
			unit.activated = true
	return replies


func _check(label: String, players: int, speeds: Array, expected: Array, kill_first := false) -> bool:
	var sim := RoundProbe.new()
	sim.AI_LEVEL = "standard"
	sim.B = {"units": [], "round": 1, "over": false}
	for i in range(players):
		sim.B.units.append({"id": i, "side": "player", "isSq": false})
	for i in range(speeds.size()):
		sim.B.units.append({"id": "e%d" % i, "side": "enemy", "isSq": false, "speed": speeds[i]})
	var live := _live_round(sim.B.duplicate(true), kill_first)
	var pilot := Pilot.new(sim)
	pilot.kill_first = kill_first
	sim.fight(pilot, true)
	var ok := sim.replies == live and live == expected
	print("PASS " if ok else "FAIL ", label, " sim=", sim.replies, " live=", live, " expected=", expected)
	return ok


func _make_run(r: Rules, admiral: String, fac: String, fleet: Array) -> Dictionary:
	var ships := []
	for tpl in fleet:
		ships.append(r.newShip(tpl, false))
	return {"admiral": admiral, "fac": fac, "credits": 0, "cpCap": 40, "sector": 1, "relics": [],
		"inventory": [], "fleet": ships, "flagUid": ships[0].uid, "boons": [], "patrons": [], "fallen": [],
		"stats": {"battles": 0, "elites": 0, "bosses": 0, "kills": 0}}


func _stage_sim(admiral: String, fac: String, fleet: Array, cfg: Dictionary) -> SimBattle:
	var sim := SimBattle.new()
	if not sim.load_tables(TABLES).is_empty():
		return null
	sim.AI_LEVEL = "standard"
	sim.rng.rnd_seed(int(cfg.get("seed", 5079)))
	sim.RUN = _make_run(sim, admiral, fac, fleet)
	sim.startBattle(cfg)
	sim.B.terrain.clear()
	return sim


func _check_classic_start_campaign() -> bool:
	var sim := SimBattle.new()
	var api := API.new()
	if not sim.load_tables(TABLES).is_empty() or not api.load_rules(TABLES).is_empty():
		print("FAIL classic start_campaign: tables failed to load")
		return false
	sim.AI_LEVEL = "standard"
	api.set_ai_level("standard")
	var cfg := {"seed": 5079, "kind": "boss", "fac": "sunward", "col": 6, "obj": "rout",
		"dep": "line", "shape": "open", "map": "open", "campaign": true}
	sim.campaign_alternating = false
	sim.rng.rnd_seed(5079)
	var _sim_b := sim.start_campaign(_make_run(sim, "vex", "sunward", ["cathedral", "penitent"]), cfg)
	api.R.rng.rnd_seed(5079)
	api.new_battle(_make_run(api.R, "vex", "sunward", ["cathedral", "penitent"]), cfg.merged({"alt": false}))
	var sim_e := sim.caps("enemy")
	var api_e: Array = api.R.caps("enemy")
	var same: bool = sim.B.alt == false and api.R.B.alt == false and sim.B.get("cmdENext") == api.R.B.get("cmdENext") \
		and sim_e.size() == api_e.size() and sim_e.size() > 0
	for i in range(sim_e.size()):
		if not same:
			break
		var a: Dictionary = sim_e[i]
		var b: Dictionary = api_e[i]
		same = a.abCd == b.abCd and a.hp == b.hp and a.shp == b.shp and a.mp == b.mp
	var sim_alt := SimBattle.new()
	if not sim_alt.load_tables(TABLES).is_empty():
		return false
	sim_alt.AI_LEVEL = "standard"
	sim_alt.rng.rnd_seed(5079)
	var _alt_b := sim_alt.start_campaign(_make_run(sim_alt, "vex", "sunward", ["cathedral", "penitent"]), cfg)
	var alt_boss := sim_alt.caps("enemy").filter(func(u): return sim_alt.jt(u.get("boss")))
	var cls_boss := sim_e.filter(func(u): return sim.jt(u.get("boss")))
	var ok: bool = same and sim_alt.B.alt == true and alt_boss.size() == 1 and cls_boss.size() == 1 \
		and cls_boss[0].mp == 0 and alt_boss[0].mp == alt_boss[0].speed + 1
	print("PASS " if ok else "FAIL ", "classic start_campaign single-tick parity")
	return ok


func _check_classic_bot_parity() -> bool:
	var cfg := {"seed": 5079, "kind": "battle", "fac": "sunward", "col": 3, "obj": "rout",
		"dep": "line", "shape": "open", "map": "open", "enemies": [{"tpl": "warden"}, {"tpl": "vs_penitent_g"}]}
	var sim := _stage_sim("malek", "hullbreakers", ["c_marauder", "i_song"], cfg)
	if sim == null:
		return false
	sim.matrix = true
	var p0: Dictionary = sim.caps("player")[0]
	var p1: Dictionary = sim.caps("player")[1]
	var e0: Dictionary = sim.caps("enemy")[0]
	var e1: Dictionary = sim.caps("enemy")[1]
	p0.merge({"q": 4, "r": 5, "facing": 0, "abCd": 2, "mp": 5, "turnsLeft": 2}, true)
	p1.merge({"q": 5, "r": 8, "facing": 3, "abCd": 2, "mp": 2, "turnsLeft": 0, "hexMoved": 2, "shp": 0, "sh": [0, 0, 0, 0]}, true)
	e0.merge({"q": 7, "r": 5, "facing": 3, "hp": 10, "shp": 0, "sh": [0, 0, 0, 0]}, true)
	e1.merge({"q": 10, "r": 8, "facing": 3, "hp": 300, "maxHp": 300}, true)
	for w in p1.weapons:
		w.acc = 500
	for w in e1.weapons:
		w.acc = 100
	sim.fight(SimBot.new(sim), false)
	var cmd_ok: bool = int(sim.B.usage.cmd) >= 1
	var ram_ok: bool = int(sim.matrix_stats.rams.player) >= 1
	var fade_ok: bool = int(sim.B.get("fstat", {}).get("glasswrights", {}).get("fade", 0)) >= 1
	var sim_ret := _stage_sim("vex", "sunward", ["penitent"], cfg)
	sim_ret.B.campaign = true
	var rbot := RetreatBot.new(sim_ret)
	sim_ret.fight(rbot, false)
	var retreat_ok: bool = rbot.withdrew and int(sim_ret.B.round) == 1 and not sim_ret.jt(sim_ret.B.over)
	var ok := cmd_ok and ram_ok and fade_ok and retreat_ok
	print("PASS " if ok else "FAIL ", "classic bot parity cmd=", cmd_ok, " ram=", ram_ok, " fade=", fade_ok, " retreat=", retreat_ok)
	return ok


func _check_lock_react() -> bool:
	var boss_cfg := {"seed": 5079, "kind": "boss", "fac": "sunward", "col": 6, "obj": "rout",
		"dep": "line", "shape": "open", "map": "open", "enemies": [{"tpl": "ascendant"}]}
	var sim := _stage_sim("vex", "sunward", ["penitent", "penitent"], boss_cfg)
	if sim == null:
		return false
	var boss: Dictionary = sim.caps("enemy")[0]
	var ps := sim.caps("player")
	boss.merge({"q": 4, "r": 6, "facing": 0, "abCd": 0}, true)
	ps[0].merge({"q": 10, "r": 2, "facing": 3, "abCd": 2}, true)
	ps[1].merge({"q": 9, "r": 6, "facing": 3, "abCd": 2, "shp": 0, "sh": [0, 0, 0, 0], "mp": 4, "turnsLeft": 2}, true)
	var center := {"q": 9, "r": 6}
	sim.B["locked_blast"] = {"center": center, "shooter": boss.id, "due_round": 2}
	var bot := SimBot.new(sim)
	bot.command_enabled = false
	var pick_off := is_same(bot.pick_activation(ps), ps[0])
	bot.lock_react = true
	var pick_on := is_same(bot.pick_activation(ps), ps[1])
	sim._run_player_ship(bot, ps[1], false)
	var escaped := sim.hdist(ps[1], center) > 1
	sim.aiUnit(boss)
	var bs: Dictionary = sim.blast_stats
	var dodge_ok: bool = pick_off and pick_on and escaped and bs.shots_fired == 1 and bs.shots_dodged == 1 \
		and bs.shots_hit == 0 and bs.ships_acted_in_lock == 1 and bs.ships_with_exit == 1 \
		and bs.ships_escaped_lock == 1 and bs.first_shot_battles == 1 and bs.first_shot_round_sum == int(sim.B.round)

	var sim2 := _stage_sim("vex", "sunward", ["penitent"], boss_cfg)
	var boss2: Dictionary = sim2.caps("enemy")[0]
	var p2: Dictionary = sim2.caps("player")[0]
	boss2.merge({"q": 4, "r": 6, "facing": 0, "hp": 370}, true)
	p2.merge({"q": 9, "r": 6, "facing": 3, "hp": 40, "shp": 0, "sh": [0, 0, 0, 0], "mp": 0, "turnsLeft": 0, "abCd": 2}, true)
	sim2.B["locked_blast"] = {"center": {"q": 9, "r": 6}, "shooter": boss2.id, "due_round": 2}
	var bot2 := SimBot.new(sim2)
	bot2.command_enabled = false
	bot2.lock_react = true
	sim2._run_player_ship(bot2, p2, false)
	var brace_ok: bool = sim2.jt(p2.get("braced")) and sim2.blast_stats.ships_braced_lock == 1 and sim2.blast_stats.ships_with_exit == 0

	var kill_cfg := boss_cfg.merged({"enemies": [{"tpl": "ascendant"}, {"tpl": "cathedral"}]}, true)
	var sim3 := _stage_sim("vex", "sunward", ["penitent"], kill_cfg)
	var boss3: Dictionary = sim3.caps("enemy")[0]
	var escort3: Dictionary = sim3.caps("enemy")[1]
	var p3: Dictionary = sim3.caps("player")[0]
	boss3.merge({"q": 4, "r": 6, "facing": 0, "hp": 1, "shp": 0, "sh": [0, 0, 0, 0]}, true)
	escort3.merge({"q": 7, "r": 6, "facing": 0, "hp": 220}, true)
	for w in escort3.weapons:
		w.acc = 100
	p3.merge({"q": 9, "r": 6, "facing": 3, "hp": 20, "shp": 0, "sh": [0, 0, 0, 0], "mp": 0, "turnsLeft": 0, "abCd": 2}, true)
	for w in p3.weapons:
		w.acc = 500
		w.shots = 4
	sim3.B["locked_blast"] = {"center": {"q": 9, "r": 6}, "shooter": boss3.id, "due_round": 2}
	var bot3 := SimBot.new(sim3)
	bot3.command_enabled = false
	bot3.lock_react = true
	var would_brace := sim3.botShouldBrace(p3)
	sim3._run_player_ship(bot3, p3, false)
	var kill_ok: bool = would_brace and not sim3.jt(p3.get("braced")) and boss3.dead \
		and sim3.blast_stats.cancel_death == 1 and sim3.B.get("blast_cancellations", []).size() == 1

	var sim4 := _stage_sim("aelith", "glasswrights", ["i_song"], boss_cfg)
	var boss4: Dictionary = sim4.caps("enemy")[0]
	var p4: Dictionary = sim4.caps("player")[0]
	boss4.merge({"q": 16, "r": 6, "facing": 3, "hp": 370}, true)
	p4.merge({"q": 10, "r": 6, "facing": 3, "mp": 2, "turnsLeft": 0, "abCd": 2, "hexMoved": 2, "shp": 0, "sh": [0, 0, 0, 0]}, true)
	for w in p4.weapons:
		w.acc = 500
	for w in boss4.weapons:
		w.acc = 100
	var c4 := {"q": 8, "r": 6}
	sim4.B["locked_blast"] = {"center": c4, "shooter": boss4.id, "due_round": 2}
	var bot4 := SimBot.new(sim4)
	bot4.command_enabled = false
	bot4.lock_react = true
	sim4._run_player_ship(bot4, p4, false)
	var route_after: Variant = sim4.fadeRoute(p4)
	var stayed_safe: bool = route_after is Dictionary and sim4.hdist(p4, c4) > 1
	var unguarded_faded_in: bool = stayed_safe and sim4.fadeMove(p4) and sim4.hdist(p4, c4) <= 1
	var fade_safe_ok := stayed_safe and unguarded_faded_in

	var ram_cfg := boss_cfg.merged({"enemies": [{"tpl": "ascendant"}, {"tpl": "warden"}]}, true)
	var sim5 := _stage_sim("vex", "hullbreakers", ["c_marauder"], ram_cfg)
	sim5.matrix = true
	var boss5: Dictionary = sim5.caps("enemy")[0]
	var e5: Dictionary = sim5.caps("enemy")[1]
	var p5: Dictionary = sim5.caps("player")[0]
	boss5.merge({"q": 12, "r": 6, "facing": 3, "hp": 370}, true)
	e5.merge({"q": 7, "r": 5, "facing": 3, "hp": 10, "shp": 0, "sh": [0, 0, 0, 0]}, true)
	p5.merge({"q": 4, "r": 5, "facing": 0, "mp": 5, "turnsLeft": 2, "abCd": 2}, true)
	var c5 := {"q": 5, "r": 6}
	sim5.B["locked_blast"] = {"center": c5, "shooter": boss5.id, "due_round": 2}
	var had_ram: bool = sim5.ramInfo(p5) != null
	var bot5 := SimBot.new(sim5)
	bot5.command_enabled = false
	bot5.lock_react = true
	sim5._run_player_ship(bot5, p5, false)
	var ram_safe_ok: bool = had_ram and int(sim5.matrix_stats.rams.player) == 0 and sim5.hdist(p5, c5) > 1

	var sim6 := _stage_sim("vex", "hullbreakers", ["c_marauder"], boss_cfg)
	var boss6: Dictionary = sim6.caps("enemy")[0]
	var p6: Dictionary = sim6.caps("player")[0]
	boss6.merge({"q": 11, "r": 6, "facing": 3, "hp": 370}, true)
	p6.merge({"q": 6, "r": 6, "facing": 0, "mp": 2, "turnsLeft": 0, "abCd": 2, "shp": 40, "sh": [40, 40, 40, 40]}, true)
	var c6 := {"q": 8, "r": 6}
	sim6.B["locked_blast"] = {"center": c6, "shooter": boss6.id, "due_round": 2}
	var bot6 := SimBot.new(sim6)
	bot6.command_enabled = false
	bot6.lock_react = true
	sim6._run_player_ship(bot6, p6, false)
	var move_safe_ok: bool = sim6.hdist(p6, c6) > 1

	var ok := dodge_ok and brace_ok and kill_ok and fade_safe_ok and ram_safe_ok and move_safe_ok
	print("PASS " if ok else "FAIL ", "lock_react dodge=", dodge_ok, " brace=", brace_ok, " kill=", kill_ok,
		" fade_safe=", fade_safe_ok, " ram_safe=", ram_safe_ok, " move_safe=", move_safe_ok)
	return ok


func _check_blast_cancel_and_no_lock_identity() -> bool:
	var cfg := {"seed": 5079, "kind": "boss", "fac": "sunward", "col": 6, "obj": "rout",
		"dep": "line", "shape": "open", "map": "open", "enemies": [{"tpl": "ascendant"}, {"tpl": "warden"}]}
	var sim := _stage_sim("vex", "sunward", ["penitent"], cfg)
	if sim == null:
		return false
	var boss: Dictionary = sim.caps("enemy")[0]
	var escort: Dictionary = sim.caps("enemy")[1]
	var p0: Dictionary = sim.caps("player")[0]
	boss.merge({"q": 4, "r": 6, "facing": 0, "abCd": 0}, true)
	escort.merge({"q": 9, "r": 6, "facing": 3}, true)
	p0.merge({"q": 12, "r": 2, "facing": 3}, true)
	sim.B["locked_blast"] = {"center": {"q": 9, "r": 6}, "shooter": boss.id, "due_round": 2}
	sim.aiUnit(boss)
	var bs: Dictionary = sim.blast_stats
	var cancel_sum: int = bs.cancel_wing + bs.cancel_escort + bs.cancel_invalid_aim + bs.cancel_death + bs.cancel_battle_end
	var cancel_ok: bool = bs.cancel_escort == 1 and cancel_sum == sim.B.get("blast_cancellations", []).size()

	var plain_cfg := {"seed": 5079, "kind": "battle", "fac": "meridian", "col": 2, "obj": "rout",
		"dep": "line", "shape": "open", "map": "open", "enemies": [{"tpl": "warden"}]}
	var sim_a := _stage_sim("vex", "sunward", ["penitent", "harrow"], plain_cfg)
	var sim_b := _stage_sim("vex", "sunward", ["penitent", "harrow"], plain_cfg)
	var bot_a := SimBot.new(sim_a)
	var bot_b := SimBot.new(sim_b)
	bot_b.lock_react = true
	sim_a.fight(bot_a, true)
	sim_b.fight(bot_b, true)
	var units_a: Array = sim_a.B.units
	var units_b: Array = sim_b.B.units
	var snap_a: Array = units_a.map(func(u): return [u.q, u.r, u.facing, u.hp, u.get("shp")])
	var snap_b: Array = units_b.map(func(u): return [u.q, u.r, u.facing, u.hp, u.get("shp")])
	var id_ok: bool = sim_a.rng.rng_u32() == sim_b.rng.rng_u32() and var_to_bytes(snap_a) == var_to_bytes(snap_b)

	var inst_cfg := {"seed": 5079, "kind": "boss", "fac": "meridian", "col": 6, "obj": "rout",
		"dep": "line", "shape": "open", "map": "open", "enemies": [{"tpl": "h_boss"}]}
	var sim_inst := _stage_sim("vex", "sunward", ["penitent"], inst_cfg)
	var mboss: Dictionary = sim_inst.caps("enemy")[0]
	var pi: Dictionary = sim_inst.caps("player")[0]
	mboss.merge({"q": 4, "r": 6, "facing": 0, "abCd": 0, "mp": 0, "turnsLeft": 0}, true)
	pi.merge({"q": 9, "r": 6, "facing": 3}, true)
	sim_inst.aiUnit(mboss)
	var inst_ok: bool = int(sim_inst.enemy_ai.spinal_fires) == 1 and int(sim_inst.blast_stats.shots_fired) == 0 \
		and int(sim_inst.blast_stats.first_shot_battles) == 0

	var ok := cancel_ok and id_ok and inst_ok
	print("PASS " if ok else "FAIL ", "blast cancel_escort=", cancel_ok, " no_lock_identity=", id_ok, " instant_excluded=", inst_ok)
	return ok
