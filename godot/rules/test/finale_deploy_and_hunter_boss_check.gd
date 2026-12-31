extends SceneTree
## Issue 5268 (L1B-02 and L1B-03): Dead Star deploy-skill well ordering, swap filtering/deselect,
## non-finale Dead Star protection, and revived Eclipse Hunter boss-join scoping.

const API = preload("res://rules/battle_api.gd")
const Campaign = preload("res://campaign/campaign.gd")
const Guard = preload("res://tools/ci/check_guard.gd")
const MapGen = preload("res://rules/map_gen.gd")
const Rules = preload("res://rules/rules.gd")

var fails: int = 0
var passed: int = 0


func _check(ok: bool, msg: String) -> void:
	if ok:
		passed += 1
	else:
		fails += 1
		printerr("FAIL: " + msg)


func _make_run(r: Rules, admiral: String, fac: String, fleet_tpls: Array, lineage: Dictionary, sector: int = 3) -> Dictionary:
	var run: Dictionary = {
		"admiral": admiral, "fac": fac, "credits": 0.0, "cpCap": 40.0, "sector": sector,
		"relics": [], "inventory": [], "fleet": [], "boons": [], "patrons": [],
		"stats": {"battles": 8.0, "elites": 2.0, "bosses": 2.0, "kills": 20.0},
		"fallen": [], "mapHistory": [], "lineage": lineage.duplicate(true)
	}
	r.RUN = run
	for tpl_v: Variant in fleet_tpls:
		(run["fleet"] as Array).append(r.newShip(str(tpl_v), false))
	run["flagUid"] = str((run["fleet"][0] as Dictionary)["uid"])
	return run


func _check_l1b02_prepare_and_autodeploy() -> void:
	var r: Rules = Rules.new()
	_check(r.load_tables(Rules.TABLES_PATH) == "", "L1B-02: load rules tables")
	r.UID = 1
	r.rng.rnd_seed(6)
	var vex_lin: Dictionary = {"id": "vex", "picks": ["vex:B:0:0"], "capstone": null}
	_make_run(r, "vex", "sunward", ["ascendant", "warden"], vex_lin, 3)
	var ds_cfg: Dictionary = {
		"kind": "battle", "fac": "meridian", "col": 3, "seed": 6, "obj": "rout",
		"shape": "deadstar", "map": "graveyard", "arena": "round", "dep": "line",
		"enemies": [{"tpl": "h_picket"}]
	}
	var m_ds: Dictionary = MapGen.prepare(r, ds_cfg, "rout", 6, 0)
	_check(str(m_ds.get("id", "")) == "12" and m_ds.get("deadstar") is Dictionary,
		"L1B-02: MapGen.prepare populates m.deadstar for non-finale deadstar before treeBattleStart")
	var open_cfg: Dictionary = ds_cfg.duplicate(true)
	open_cfg["shape"] = "open"
	open_cfg["map"] = "open"
	open_cfg["arena"] = "strip"
	var m_open: Dictionary = MapGen.prepare(r, open_cfg, "rout", 6, 0)
	_check(str(m_open.get("id", "")) != "12" and not m_open.has("deadstar"),
		"L1B-02: MapGen.prepare leaves m.deadstar absent on non-deadstar maps")

	# Auto-deploy move and swap on both finale and non-finale Dead Star stay outside pull.
	var api: API = API.new()
	_check(api.load_rules() == "", "L1B-02: load BattleAPI")
	api.interactive_deployment = false
	for finale_flag: bool in [true, false]:
		var run_m: Dictionary = _make_run(api.R, "vex", "sunward", ["ascendant", "warden"], vex_lin, 3)
		var cfg_m: Dictionary = {
			"kind": "boss" if finale_flag else "battle", "fac": "meridian", "col": 3, "seed": 6,
			"obj": "rout", "shape": "deadstar", "map": "graveyard", "arena": "round", "dep": "line",
			"enemies": [{"tpl": "h_boss"}, {"tpl": "h_picket"}]
		}
		if finale_flag: cfg_m["finaleWell"] = true
		api.new_battle(run_m, cfg_m)
		var ok_m: bool = api.R.B != null and api.phase == "player" and MapGen.validate(api.R)
		for u_v: Variant in api.R.caps("player"):
			var u: Dictionary = u_v
			if api.R.hdist(u, api.R.B["well"]) <= api.R.WELL_PULL: ok_m = false
		_check(ok_m, "L1B-02: auto-deploy move keeps capitals outside well pull (finale=%s)" % str(finale_flag))

		var vaelen_lin: Dictionary = {"id": "vaelen", "picks": ["vaelen:B:0:1"], "capstone": null}
		var run_s: Dictionary = _make_run(api.R, "vaelen", "glasswrights", ["i_boss", "i_wisp", "i_wisp"], vaelen_lin, 3)
		api.new_battle(run_s, cfg_m.duplicate(true))
		var ok_s: bool = api.R.B != null and api.phase == "player" and MapGen.validate(api.R)
		for u_v: Variant in api.R.caps("player"):
			var u: Dictionary = u_v
			if api.R.hdist(u, api.R.B["well"]) <= api.R.WELL_PULL: ok_s = false
		_check(ok_s, "L1B-02: auto-deploy swap keeps capitals outside well pull (finale=%s)" % str(finale_flag))


func _check_l1b02_interactive_filter_deselect_and_dead_picker() -> void:
	var api: API = API.new()
	_check(api.load_rules() == "", "L1B-02b: load BattleAPI")
	api.interactive_deployment = true
	var vaelen_lin: Dictionary = {"id": "vaelen", "picks": ["vaelen:B:0:1"], "capstone": null}
	var run: Dictionary = _make_run(api.R, "vaelen", "glasswrights", ["i_boss", "i_wisp", "i_wisp"], vaelen_lin, 3)
	# Non-finale Dead Star (finaleWell omitted) still enables well protection.
	var cfg: Dictionary = {
		"kind": "battle", "fac": "meridian", "col": 3, "seed": 6, "obj": "rout",
		"shape": "deadstar", "map": "graveyard", "arena": "round", "dep": "line",
		"enemies": [{"tpl": "h_picket"}]
	}
	api.new_battle(run, cfg)
	var r: Rules = api.R
	_check(api.phase == "deployment" and r._deploy_well() == r.B["well"],
		"L1B-02: non-finale Dead Star enables _deploy_well()")
	var w_cell: Vector2i = MapGen._cell(r.B["well"])
	var ps: Array = r.caps("player")
	var big: Dictionary = ps[0]
	var w1: Dictionary = ps[1]
	var w2: Dictionary = ps[2]
	# Place big (2-hex) so swapping with EITHER w1 or w2 puts big's bow into well pull,
	# while w1 and w2 can safely swap with each other.
	big["q"] = 1.0; big["r"] = 11.0; big["facing"] = 0
	w1["q"] = float(w_cell.x - 6); w1["r"] = float(w_cell.y); w1["facing"] = 0
	w2["q"] = float(w_cell.x - 6); w2["r"] = float(w_cell.y + 1); w2["facing"] = 0
	var v0: Dictionary = api.view()["skill_target"]
	var t0: Array = v0["targets"]
	var has_big: bool = t0.any(func(t: Dictionary) -> bool: return str(t["id"]) == str(big["id"]))
	var has_w1: bool = t0.any(func(t: Dictionary) -> bool: return str(t["id"]) == str(w1["id"]))
	var has_w2: bool = t0.any(func(t: Dictionary) -> bool: return str(t["id"]) == str(w2["id"]))
	_check(not has_big and has_w1 and has_w2,
		"L1B-02: first swap view excludes ship with zero safe partners and keeps safe pair")
	_check(not api.pick_skill_target(str(big["id"])) and api.phase == "deployment",
		"L1B-02: pickSkillTarget rejects dead-end first swap ship")
	_check(api.pick_skill_target(str(w1["id"])) and str(api.view()["skill_target"]["picked"].get("id", "")) == str(w1["id"]),
		"L1B-02: selecting safe first swap ship populates picked")
	_check(api.pick_skill_target(str(w1["id"])) and api.phase == "deployment" and api.view()["skill_target"]["picked"].is_empty(),
		"L1B-02: clicking selected first swap ship deselects cleanly")
	_check(api.pick_skill_target(str(w2["id"])) and api.pick_skill_target(str(w1["id"])) and api.phase == "player",
		"L1B-02: after deselect, picking safe pair completes swap into player phase")

	# Dead-picker clearing: when no safe swap pair exists, _has_live_skill_target() is false
	# and _start_on_layout clears B["skillTarget"] into player phase instead of opening a dead picker.
	var run2: Dictionary = _make_run(api.R, "vaelen", "glasswrights", ["i_boss", "i_wisp"], vaelen_lin, 3)
	api.new_battle(run2, cfg.duplicate(true))
	var r2: Rules = api.R
	if r2.B.has("skillTarget"):
		var w2c: Vector2i = MapGen._cell(r2.B["well"])
		var p2: Array = r2.caps("player")
		(p2[0] as Dictionary)["q"] = 1.0; (p2[0] as Dictionary)["r"] = 11.0; (p2[0] as Dictionary)["facing"] = 0
		(p2[1] as Dictionary)["q"] = float(w2c.x - 6); (p2[1] as Dictionary)["r"] = float(w2c.y); (p2[1] as Dictionary)["facing"] = 0
		_check(not r2._has_live_skill_target(), "L1B-02: _has_live_skill_target is false when zero safe swap pairs exist")
		r2.B.erase("skillTarget")
		r2._finishBattleSetup(1)
		_check(not r2.B.has("skillTarget") and r2.B["side"] == "player", "L1B-02: clearing dead swap picker finishes battle setup")

	# Move skill with zero open hexes: _has_live_skill_target() returns false.
	var vex_lin: Dictionary = {"id": "vex", "picks": ["vex:B:0:0"], "capstone": null}
	var run3: Dictionary = _make_run(api.R, "vex", "sunward", ["ascendant"], vex_lin, 3)
	api.new_battle(run3, cfg.duplicate(true))
	var r3: Rules = api.R
	_check(api.phase == "deployment" and r3._has_live_skill_target(), "L1B-02: move skill starts live with open hexes")
	r3.B["skillDeployZone"] = []
	_check(not r3._has_live_skill_target(), "L1B-02: _has_live_skill_target is false when zero open move hexes remain")


func _check_l1b03_hunter_boss_join_scoping() -> void:
	var api_base: API = API.new()
	var api_join: API = API.new()
	_check(api_base.load_rules() == "" and api_join.load_rules() == "", "L1B-03: load BattleAPI pair")
	var base_run: Dictionary = _make_run(api_base.R, "vex", "sunward", ["cathedral", "penitent", "warden"], {}, 3)
	var join_run: Dictionary = _make_run(api_join.R, "vex", "sunward", ["cathedral", "penitent", "warden"], {}, 3)
	var base_cfg: Dictionary = {
		"kind": "boss", "fac": "meridian", "col": 6, "seed": 526801, "obj": "rout",
		"shape": "open", "map": "open", "dep": "line",
		"enemies": [{"tpl": "h_boss"}, {"tpl": "h_vanguard"}, {"tpl": "h_picket"}]
	}
	var hunter_cfg: Dictionary = {
		"name": "Sorrow", "title": "Pale Regent", "fac": "eclipse", "persona": "patient",
		"traits": ["regrowth", "veterans", "gunnery", "armored", "swift"],
		"adapt": ["armor", "hunger", "pd", "formation", "legion"],
		"weak": ["slow", "flank", "brawl"],
		"scars": 2, "g": "m"
	}
	var join_cfg: Dictionary = base_cfg.duplicate(true)
	join_cfg["hunter"] = hunter_cfg.duplicate(true)
	api_base.new_battle(base_run, base_cfg)
	api_join.new_battle(join_run, join_cfg)

	var rb: Rules = api_base.R
	var rj: Rules = api_join.R
	var base_enemies: Array = rb.caps("enemy")
	var join_enemies: Array = rj.caps("enemy")
	var boss_base: Dictionary = {}
	var boss_join: Dictionary = {}
	var esc_base: Dictionary = {}
	var esc_join: Dictionary = {}
	var hunter_ship: Dictionary = {}
	for u_v: Variant in base_enemies:
		var u: Dictionary = u_v
		if rb.jt(u.get("boss")): boss_base = u
		elif str(u.get("tpl", "")) == "h_vanguard": esc_base = u
	for u_v: Variant in join_enemies:
		var u: Dictionary = u_v
		if rj.jt(u.get("hunterJoin")): hunter_ship = u
		elif rj.jt(u.get("boss")): boss_join = u
		elif str(u.get("tpl", "")) == "h_vanguard": esc_join = u

	_check(not boss_join.is_empty() and not esc_join.is_empty() and not hunter_ship.is_empty(),
		"L1B-03: boss, escort, and joining Hunter flagship all present")
	# Zero leak onto Sector 3 Final Boss or escorts:
	_check(not rj.jt(boss_join.get("hunter")) and not rj.jt(esc_join.get("hunter")),
		"L1B-03: boss and escorts do not receive u.hunter=true")
	_check(float(boss_join["hullRegen"]) == float(boss_base["hullRegen"]) and float(esc_join["hullRegen"]) == float(esc_base["hullRegen"]),
		"L1B-03: boss and escorts do not inherit regrowth/hunger hullRegen")
	_check(float(boss_join["maxHp"]) == float(boss_base["maxHp"]) and float(esc_join["maxHp"]) == float(esc_base["maxHp"]),
		"L1B-03: boss and escorts do not inherit veterans maxHp")
	_check(is_equal_approx(float(boss_join["armor"]), float(boss_base["armor"])) and is_equal_approx(float(esc_join["armor"]), float(esc_base["armor"])),
		"L1B-03: boss and escorts do not inherit armor trait/adaptation")
	_check(float(boss_join["aim"]) == float(boss_base["aim"]) and float(esc_join["aim"]) == float(esc_base["aim"]),
		"L1B-03: boss and escorts do not inherit gunnery aim")
	_check(int(boss_join["speed"]) == int(boss_base["speed"]) and int(esc_join["speed"]) == int(esc_base["speed"]),
		"L1B-03: boss and escorts do not inherit swift/slow speed changes")
	_check((boss_join["weapons"] as Array).size() == (boss_base["weapons"] as Array).size() and (esc_join["weapons"] as Array).size() == (esc_base["weapons"] as Array).size(),
		"L1B-03: boss and escorts do not inherit pd weapon refits")
	_check(rj.B.get("hunterAi") == null and rj.B.get("hunterPersona") == null,
		"L1B-03: boss fleet keeps B.hunterAi and B.hunterPersona unset")
	_check(not (rj.B.get("syncR") is Dictionary and (rj.B["syncR"] as Dictionary).has("enemy")),
		"L1B-03: boss fleet does not inherit formation syncR override")

	# Joining Hunter flagship [fl] DOES receive its Hunter traits/adaptations/weaknesses:
	_check(rj.jt(hunter_ship.get("hunterFlag")) and rj.jt(hunter_ship.get("hunter")),
		"L1B-03: joining Hunter flagship carries hunterFlag and hunter=true")
	_check(float(hunter_ship["hullRegen"]) >= 7.0,
		"L1B-03: joining Hunter flagship receives regrowth (+4) and hunger (+3) hullRegen")
	var base_tot: Dictionary = rj.HULLS[str(hunter_ship["tpl"])]
	_check(float(hunter_ship["armor"]) > float(base_tot.get("armor", 0.0)) + 0.15,
		"L1B-03: joining Hunter flagship receives armored trait and armor adaptation")
	_check(rj._has_flak(hunter_ship), "L1B-03: joining Hunter flagship receives pd adaptation")

	var join_logs: Array = rj.B["log"]
	var has_join_line: bool = join_logs.any(func(e: Dictionary) -> bool: return str(e.get("m", "")).contains(" joins the flagship line: your Hunter."))
	var has_cmd_line: bool = join_logs.any(func(e: Dictionary) -> bool: return str(e.get("m", "")).contains(" commands this fleet: your Hunter."))
	_check(has_join_line and not has_cmd_line,
		"L1B-03: boss-join logs 'joins the flagship line: your Hunter.' instead of 'commands this fleet'")

	# Control: non-boss Hunter fight still applies traits fleet-wide and logs 'commands this fleet'.
	var api_std: API = API.new()
	_check(api_std.load_rules() == "", "L1B-03: load BattleAPI standard control")
	var std_run: Dictionary = _make_run(api_std.R, "vex", "sunward", ["cathedral", "warden"], {}, 2)
	var std_cfg: Dictionary = {
		"kind": "elite", "fac": "eclipse", "col": 4, "seed": 526802, "obj": "rout",
		"shape": "open", "map": "open", "dep": "line",
		"enemies": [{"tpl": "d_harvester"}, {"tpl": "d_scythe"}],
		"hunter": hunter_cfg.duplicate(true)
	}
	api_std.new_battle(std_run, std_cfg)
	var rs: Rules = api_std.R
	var all_hunter: bool = rs.caps("enemy").all(func(u: Dictionary) -> bool: return rs.jt(u.get("hunter")))
	var std_cmd: bool = (rs.B["log"] as Array).any(func(e: Dictionary) -> bool: return str(e.get("m", "")).contains(" commands this fleet: your Hunter."))
	_check(all_hunter and std_cmd and rs.B.get("hunterPersona") != null,
		"L1B-03: normal Hunter battle preserves fleet-wide buffs, persona, and 'commands this fleet' copy")


func _check_l1b03_campaign_settle_copy() -> void:
	var c: Campaign = Campaign.new()
	_check(c.load_tables() == "", "L1B-03c: load campaign tables")
	c.fixed_clock = true
	c.persist_on = false
	c.rng.rnd_seed(526803)
	c.newRun("vex", "sunward", {}, false)
	c.RUN["sector"] = 3
	var n_ecl: Dictionary = c.newHunter("eclipse")
	n_ecl["revived"] = true
	n_ecl["dead"] = false
	n_ecl["met"] = 2
	c.RUN["hunterAssign"] = ["eclipse", "eclipse", "eclipse"]
	c.RUN["hunters"] = {"eclipse": n_ecl}
	c.RUN["hunter"] = n_ecl
	var lines_s3: Array = c.hunterAfterBattle("win", false, {})
	var joined_s3: String = " ".join(PackedStringArray(lines_s3))
	_check(not joined_s3.contains("withdraws to fight another day.") and joined_s3.contains("breaks off as the flagship falls"),
		"L1B-03: Sector 3 boss-join win with Hunter alive avoids 'withdraws to fight another day.'")

	# Non-boss Sector 2 win with flagDead=false still uses normal withdrawal copy.
	c.newRun("vex", "sunward", {}, false)
	c.RUN["sector"] = 2
	var n_s2: Dictionary = c.newHunter("meridian")
	n_s2["revived"] = false
	n_s2["dead"] = false
	n_s2["met"] = 1
	c.RUN["hunterAssign"] = ["meridian", "meridian", "meridian"]
	c.RUN["hunters"] = {"meridian": n_s2}
	c.RUN["hunter"] = n_s2
	var lines_s2: Array = c.hunterAfterBattle("win", false, {})
	var joined_s2: String = " ".join(PackedStringArray(lines_s2))
	_check(joined_s2.contains("withdraws to fight another day."),
		"L1B-03: non-boss Sector 2 Hunter win with flagship alive keeps withdrawal copy")


func _init() -> void:
	Guard.arm(self, "finale_deploy_and_hunter_boss_check", 60.0)
	_check_l1b02_prepare_and_autodeploy()
	_check_l1b02_interactive_filter_deselect_and_dead_picker()
	_check_l1b03_hunter_boss_join_scoping()
	_check_l1b03_campaign_settle_copy()
	print("finale_deploy_and_hunter_boss_check: %d passed, %d failed" % [passed, fails])
	quit(1 if fails > 0 else 0)
