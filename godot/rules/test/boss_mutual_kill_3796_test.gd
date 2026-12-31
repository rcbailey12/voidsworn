# Issue 3796 (R579, Ryan Dec 13 2026): in a boss battle, the boss dying in the same blow that takes the player's last
# capital is a win ("boss"), even with escorts still alive. A lone loss with the boss alive stays "fleet_lost".
# Issue 4552: the two sides' ticks at one round start are the same blow (fire, acid and the dead star's gravity).
# Run: godot --headless --path godot --script res://rules/test/boss_mutual_kill_3796_test.gd
extends SceneTree

const API = preload("res://rules/battle_api.gd")
const Rules = preload("res://rules/rules.gd")
const MapGen = preload("res://rules/map_gen.gd")

var failures := 0
var api: API

func _init() -> void:
	check("player rams the boss, recoil kills the rammer", func(r: Rules, me: Dictionary, boss: Dictionary) -> String:
		return ram(r, me, boss))
	check("boss rams the player's last capital, recoil kills the boss", func(r: Rules, me: Dictionary, boss: Dictionary) -> String:
		return ram(r, boss, me))
	check("boss and last capital die in the same turn tick", func(r: Rules, me: Dictionary, boss: Dictionary) -> String:
		me["hp"] = 0; boss["hp"] = 0
		r.killUnit(me, null, true); r.killUnit(boss, null, true)
		r.flush_deferred()
		return "")
	check("boss volley into the braced last capital, counter-fire kills the boss", func(r: Rules, me: Dictionary, boss: Dictionary) -> String:
		return counter_fire(r, me, boss))
	for pair: Array in [["fire", "fire"], ["acid", "acid"], ["gravity", "gravity"], ["fire", "gravity"], ["acid", "fire"]]:
		check("round start: %s takes the last capital, %s takes the boss" % pair, func(r: Rules, me: Dictionary, boss: Dictionary) -> String:
			return round_start(r, me, boss, pair[0], pair[1]), "win", "boss", 0)   # a boss this hurt has already lost its escorts
	check("control: the last capital burns out, the burning boss lives", func(r: Rules, me: Dictionary, boss: Dictionary) -> String:
		return round_start(r, me, boss, "fire", "fire", 7), "loss", "fleet_lost")
	var control_stage := func(r: Rules, me: Dictionary, _boss: Dictionary) -> String:
		me["hp"] = 0; r.killUnit(me, null)
		return ""
	check("control: last capital dies, boss alive", control_stage, "loss", "fleet_lost")
	check_vault_boss_gates()
	if failures > 0:
		printerr("Boss mutual kill: FAIL (", failures, " case(s))")
		quit(1)
		return
	print("Boss mutual kill: PASS (16 cases)")
	quit()

func check(label: String, stage: Callable, want_over := "win", want_cause := "boss", want_escorts := 2) -> void:
	api = API.new()
	var error := api.load_rules()
	if error != "":
		fail(label, error); return
	api.new_battle_scenario({
		"seed": 7, "sector": 1, "kind": "boss", "fac": "meridian",
		"admiral": "vex", "fleet": ["penitent"],
		"enemies": ["h_boss", "h_dominion", "h_dominion"],
		"obj": "rout", "shape": "open", "map": "station", "dep": "line",
	})
	var r := api.R as Rules
	var me: Dictionary = r.caps("player")[0]
	var boss: Dictionary = {}
	var escorts := 0
	for ship: Dictionary in r.caps("enemy"):
		if ship["boss"]: boss = ship
		else: escorts += 1
	if boss.is_empty() or escorts != 2 or r.caps("player").size() != 1 or r.jt(r.B["over"]):
		fail(label, "expected one player capital against a boss and two escorts"); return
	var why: String = stage.call(r, me, boss)
	if why != "":
		fail(label, why); return
	var escorts_alive := 0
	for ship: Dictionary in r.caps("enemy"):
		if not ship["boss"]: escorts_alive += 1
	if want_cause == "boss" and (not boss["dead"] or not me["dead"] or escorts_alive != want_escorts):
		fail(label, "expected boss and last capital dead with %d escorts alive (boss %s, me %s, escorts %d)" % [want_escorts, boss["dead"], me["dead"], escorts_alive]); return
	if str(r.B["over"]) != want_over or r.end_cause != want_cause:
		fail(label, "ended %s/%s, expected %s/%s" % [str(r.B["over"]), r.end_cause, want_over, want_cause]); return
	print("  PASS: ", label, " -> ", want_over, "/", want_cause)

# Line the rammer up two hexes from the target with nothing between, both at 1 hull and no shields, then ram.
func ram(r: Rules, u: Dictionary, t: Dictionary) -> String:
	for other: Dictionary in r.B["units"]:
		if not is_same(other, u) and not is_same(other, t) and not other["dead"]:
			other["q"] = -50; other["r"] = -50   # off the line so nothing blocks the run
	var back := 3 if r._fp2(u) else 2   # R497: a two-hex ship rams with its bow, one hex ahead of its pivot
	for f in 6:
		var d: Array = r.DIRS[f]
		var q: int = int(t["q"]) - d[0] * back; var rr: int = int(t["r"]) - d[1] * back
		var clear := true
		for k in back:
			if not r.onBoard(q + d[0] * k, rr + d[1] * k) or r.blocks(r.terr(q + d[0] * k, rr + d[1] * k)): clear = false
		if not clear: continue
		u["q"] = q; u["r"] = rr; u["facing"] = f
		u["mp"] = u["speed"]; u["rammed"] = false; u["braced"] = false; u["postFire"] = false
		for w in u["weapons"]: w["fired"] = false
		var info = r.ramInfo(u)
		if info == null or not is_same(info.t, t): continue
		u["hp"] = 1; t["hp"] = 1
		for side_unit: Dictionary in [u, t]:
			side_unit["shp"] = 0
			if side_unit.get("sh") != null:
				for i in side_unit["sh"].size(): side_unit["sh"][i] = 0
		var e: Dictionary = r.ramEstimate(u, t, info.path.size())
		if e.recoil <= 0 or e.dmg <= 0: return "ram would not hurt both ships (dmg %s, recoil %s)" % [e.dmg, e.recoil]
		if not r.ramUnit(u): return "ram did not resolve"
		return ""
	return "could not line up a ram"

# The braced last capital (Brace counter-fire boon, i_brace riposte) takes a lethal boss volley and its counter-fire
# finishes the boss in the same volley (rules.gd _landVolley_raw: the attacker's death lands before the defender's).
func counter_fire(r: Rules, me: Dictionary, boss: Dictionary) -> String:
	for other: Dictionary in r.B["units"]:
		if not is_same(other, me) and not is_same(other, boss) and not other["dead"]:
			other["q"] = -50; other["r"] = -50
	me["braced"] = true; me["fx"]["riposte"] = 999
	for side_unit: Dictionary in [me, boss]:
		side_unit["hp"] = 1; side_unit["shp"] = 0
		if side_unit.get("sh") != null:
			for i in side_unit["sh"].size(): side_unit["sh"][i] = 0
	for dist in [1, 2, 3]:
		for f in 6:
			var d: Array = r.DIRS[f]
			var q: int = int(me["q"]) + d[0] * dist; var rr: int = int(me["r"]) + d[1] * dist
			if not r.onBoard(q, rr) or r.blocks(r.terr(q, rr)): continue
			for face in 6:
				boss["q"] = q; boss["r"] = rr; boss["facing"] = face
				if r._fp2(boss) and not r.footFits(boss, q, rr, face): continue
				for wi in boss["weapons"].size():
					var w: Dictionary = boss["weapons"][wi]
					if w["k"] == "torp" or w["k"] == "flak": continue
					for attempt in 40:
						w["fired"] = false; w["cdLeft"] = 0; boss["postFire"] = false
						if not r.canFire(boss, w, me): break
						r.fireWeapon(boss, wi, me)
						if boss["dead"] or me["dead"] or r.jt(r.B["over"]):
							if not (boss["dead"] and me["dead"]): return "only one died (boss %s, me %s)" % [boss["dead"], me["dead"]]
							return ""
	return "could not land a boss volley on the braced capital"

# The next round starts with both ships about to fall. Your side ticks first.
func round_start(r: Rules, me: Dictionary, boss: Dictionary, mine: String, theirs: String, boss_hull := 1) -> String:
	r.B["terrain"] = {}
	for row: Array in [[me, mine, 1], [boss, theirs, boss_hull]]:
		var u: Dictionary = row[0]
		u["hp"] = row[2]; u["shp"] = 0; u["regen"] = 0; u["hullRegen"] = 0
		if row[1] == "gravity": r.B["well"] = {"q": 12, "r": 8}
		else: u["st"][row[1]] = 2
	me["q"] = 10; me["r"] = 8; boss["q"] = 14 if theirs == "gravity" else 20; boss["r"] = 8; boss["facing"] = 0
	api._next_round()
	return ""

func fail(label: String, message: String) -> void:
	failures += 1
	printerr("  FAIL: ", label, ": ", message)

func _vault_case(label: String, fn: Callable, extra: Dictionary = {}) -> void:
	api = API.new()
	var error: String = api.load_rules()
	if error != "":
		fail(label, error); return
	var cfg: Dictionary = {
		"seed": 5323, "sector": 2, "kind": "elite", "fightGrade": "boss", "fac": "eclipse",
		"admiral": "vex", "fleet": ["penitent"],
		"enemies": ["d_boss", "d_totality", "d_totality", "d_totality", "d_totality"],
		"obj": "rout", "shape": "open", "map": "station", "dep": "line",
	}
	cfg.merge(extra, true)
	api.new_battle_scenario(cfg)
	var r: Rules = api.R as Rules
	var me: Dictionary = r.caps("player")[0]
	var boss: Dictionary = {}
	var escorts: Array = []
	for ship: Dictionary in r.caps("enemy"):
		if r.jt(ship.get("boss")): boss = ship
		else: escorts.append(ship)
	if boss.is_empty() or escorts.size() != 4 or not api.is_boss_battle():
		fail(label, "expected vault boss + 4 escorts with is_boss_battle() == true"); return
	var why: String = str(fn.call(r, me, boss, escorts))
	if why != "":
		fail(label, why); return
	print("  PASS: ", label)

func check_vault_boss_gates() -> void:
	_vault_case("vault boss: destroying escorts alone cannot rout The Unsetting at 100% HP", func(r: Rules, me: Dictionary, boss: Dictionary, escorts: Array) -> String:
		for e: Dictionary in escorts:
			e["pyre"] = true; e["hp"] = 0
			r.killUnit(e, me)
		var cp_now: float = r.sideCP("enemy") + r.riserCP("enemy")
		var cp_line: float = float(r.B["cp0"]["enemy"]) * 0.35
		if boss["dead"] or float(boss["hp"]) != float(boss["maxHp"]) or cp_now > cp_line or r.jt(r.B["over"]):
			return "expected full-HP boss below rout line without rout (over=%s cp=%.1f/%.1f)" % [str(r.B["over"]), cp_now, cp_line]
		return "")
	_vault_case("vault boss: killing The Unsetting wins immediately with escorts > 35% CP", func(r: Rules, me: Dictionary, boss: Dictionary, _escorts: Array) -> String:
		boss["hp"] = 0
		r.killUnit(boss, me)
		var cp_esc: float = r.sideCP("enemy")
		var cp_line: float = float(r.B["cp0"]["enemy"]) * 0.35
		if cp_esc <= cp_line or str(r.B["over"]) != "win" or r.end_cause != "boss":
			return "expected win/boss with escorts above rout line (over=%s/%s cp=%.1f/%.1f)" % [str(r.B["over"]), r.end_cause, cp_esc, cp_line]
		return "")
	_vault_case("vault boss: mutual-kill pyrrhic destruction of The Unsetting settles as win", func(r: Rules, me: Dictionary, boss: Dictionary, _escorts: Array) -> String:
		me["hp"] = 0; boss["hp"] = 0
		r.killUnit(me, null, true); r.killUnit(boss, null, true)
		r.flush_deferred()
		if not me["dead"] or not boss["dead"] or str(r.B["over"]) != "win" or r.end_cause != "boss":
			return "expected pyrrhic win/boss (over=%s/%s)" % [str(r.B["over"]), r.end_cause]
		return "")
	_vault_case("vault boss: <= 50% HP triggers escortsBreak (flee, clear risers, burning, halt regen)", func(r: Rules, me: Dictionary, boss: Dictionary, escorts: Array) -> String:
		var had_regen: bool = float(boss.get("hullRegen", 0.0)) > 0.0
		var fallen: Dictionary = escorts[0]
		fallen["hp"] = 0
		r.killUnit(fallen, me)
		var risers_before: int = r.risers("enemy")
		var half_hp: float = float(floori(float(boss["maxHp"]) * 0.5))
		boss["hp"] = half_hp
		r.startSideTurn("enemy")
		var all_fled: bool = true
		for i: int in range(1, escorts.size()):
			var u: Dictionary = escorts[i]
			if not r.jt(u.get("dead")) or not r.jt(u.get("fled")): all_fled = false
		if not had_regen or risers_before < 1 or not r.jt(r.B.get("escortsFled")) or not all_fled or r.risers("enemy") != 0 or not r.jt(boss.get("burning")) or float(boss.get("hullRegen", 0.0)) != 0.0 or float(boss["hp"]) != half_hp:
			return "escortsBreak mismatch (regen=%s risers=%d->%d fled=%s burn=%s hr=%s hp=%.1f/%.1f)" % [str(had_regen), risers_before, r.risers("enemy"), str(all_fled), str(boss.get("burning")), str(boss.get("hullRegen")), float(boss["hp"]), half_hp]
		return "")
	_vault_case("vault boss: MapGen blocks strip, war-zone/rollBattleEvent skip, empty-round forfeit no withdraw", func(r: Rules, me: Dictionary, _boss: Dictionary, _escorts: Array) -> String:
		var strip_picked: bool = false
		var choose_cfg: Dictionary = {"kind": "elite", "fightGrade": "boss", "fac": "eclipse", "map": "belt", "shape": "open"}
		for sd: int in range(1, 41):
			r.rng.rnd_seed(sd)
			var picked: Dictionary = MapGen.choose(r, "rout", choose_cfg)
			if str(picked.get("arena", "")) == "strip": strip_picked = true; break
		var ev_direct: Variant = r.rollBattleEvent(choose_cfg, "reinf_enemy")
		var ev_war: Variant = r.B.get("event")
		me["treeOff"] = true
		r.B["emptyRounds"] = api.MAX_EMPTY_ROUNDS
		api._player_handoff(true)
		if strip_picked or ev_direct != null or ev_war != null or str(r.B["over"]) != "loss" or r.end_cause != "fleet_lost" or r.jt(r.B.get("withdraw")):
			return "gate mismatch (strip=%s ev=%s war=%s over=%s/%s withdraw=%s)" % [str(strip_picked), str(ev_direct), str(ev_war), str(r.B["over"]), r.end_cause, str(r.B.get("withdraw"))]
		return "", {"campaign": true, "event_war": true})
