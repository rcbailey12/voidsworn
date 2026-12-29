extends "res://rules/sim/balance_sim.gd"
## Headless full-run smoke. The Node reporter reads the exact matrix stdout records.
## The matrix names every pilot, but only these five fly a campaign: the baseline has the telemetry parity check, and the
## Node report compares the other four with it by name (the skill gradient and both pacing lines).

const FLOWN := ["baseline", "novice", "casual", "shark", "turtle"]
var named: Array[String] = []   # every pilot the matrix asked for, flown or not

class Capture extends Logger:
	var lines := PackedStringArray()

	func _log_message(message: String, error: bool) -> void:
		var line := message.strip_edges()
		if not error and (line.begins_with("RUN ") or line.begins_with("RUNS_COMPLETE ")):
			lines.append(line)


func _run_grid(factions: Array, levels: Array, count: int, seed_base: int, pilot: String,
		log_decisions: bool, matrix: bool) -> int:
	named.append(pilot)
	if pilot not in FLOWN: return 0
	return super(factions, levels, count, seed_base, pilot, log_decisions, matrix)


func _sample(pilot: String, logging: bool, metrics := false) -> PackedStringArray:
	cli_persona = ""
	OS.unset_environment("SIM_PERSONA")
	if pilot.is_empty():
		OS.unset_environment("PERSONA")
	else:
		OS.set_environment("PERSONA", pilot)
	OS.set_environment("DECISION_LOG", "1" if logging else "0")
	OS.set_environment("SIM_METRICS", "1" if metrics else "0")
	var capture := Capture.new()
	OS.add_logger(capture)
	_full_runs(1, "veteran", 0)
	OS.remove_logger(capture)
	return capture.lines


func _stage_policy_run(rules: Campaign, seed_val: int) -> Dictionary:
	rules.rng.rnd_seed(seed_val)
	rules.fixed_clock = true
	rules.META = rules.defaultMeta()
	rules.META.admirals["vex"] = true
	rules.newRun("vex", "sunward")
	return rules.RUN


func _check_cli_and_ryan_matrix() -> bool:
	var p1 := _parse_args(PackedStringArray(["run", "4", "--persona", "aggro", "--classic"]))
	var p2 := _parse_args(PackedStringArray(["run", "4", "--persona=minmax", "--bot-lock-react"]))
	var p3 := _parse_args(PackedStringArray(["run", "4", "--persona"]))
	var p4 := _parse_args(PackedStringArray(["run", "4", "--persona="]))
	var p5 := _parse_args(PackedStringArray(["run", "4", "--persona", "--classic"]))
	var p6 := _parse_args(PackedStringArray(["run", "4", "--bogus"]))
	if p1.has("error") or str(p1.persona) != "aggro" or not ("--classic" in p1.flags):
		return false
	if p2.has("error") or str(p2.persona) != "minmax" or not ("--bot-lock-react" in p2.flags):
		return false
	if not p3.has("error") or not p4.has("error") or not p5.has("error") or not p6.has("error"):
		return false
	if not Personas.is_valid("") or not Personas.is_valid("all") or not Personas.is_valid("matrix") or Personas.is_valid("bogus"):
		return false
	for id in Personas.RYAN_MATRIX:
		if not Personas.is_valid(id) or id not in Personas.IDS:
			return false
	if Personas.resolve("all") != Personas.RYAN_MATRIX or Personas.resolve("matrix") != Personas.IDS or Personas.resolve("") != ["baseline"]:
		return false
	OS.set_environment("PERSONA", "novice")
	OS.set_environment("SIM_PERSONA", "kite")
	cli_persona = ""
	if _persona_arg() != "kite":
		return false
	cli_persona = "aggro"
	if _persona_arg() != "aggro":
		return false
	cli_persona = ""
	OS.unset_environment("SIM_PERSONA")
	OS.unset_environment("PERSONA")
	# Verify --persona all dispatches exact 7-profile RYAN_MATRIX and baseline stays byte-identical in both modes.
	named.clear()
	cli_persona = "all"
	OS.set_environment("DECISION_LOG", "0")
	var all_cap := Capture.new()
	OS.add_logger(all_cap)
	_full_runs(1, "veteran", 0)
	OS.remove_logger(all_cap)
	cli_persona = ""
	if failed or named != Array(Personas.RYAN_MATRIX, TYPE_STRING, "", null) or all_cap.lines.is_empty() or all_cap.lines[-1] != "RUNS_COMPLETE 7":
		return false
	for alt_mode in [true, false]:
		alternating = alt_mode
		battle.campaign_alternating = alt_mode
		var base_empty := _sample("", false)
		var c_s: int = campaign.rng.rng_s
		var b_s: int = battle.rng.rng_s
		OS.set_environment("SIM_PERSONA", "baseline")
		OS.unset_environment("PERSONA")
		cli_persona = ""
		var cap_env := Capture.new()
		OS.add_logger(cap_env)
		_full_runs(1, "veteran", 0)
		OS.remove_logger(cap_env)
		var env_ok: bool = cap_env.lines == base_empty and campaign.rng.rng_s == c_s and battle.rng.rng_s == b_s
		OS.unset_environment("SIM_PERSONA")
		cli_persona = "baseline"
		var cap_cli := Capture.new()
		OS.add_logger(cap_cli)
		_full_runs(1, "veteran", 0)
		OS.remove_logger(cap_cli)
		cli_persona = ""
		if failed or not env_ok or cap_cli.lines != base_empty or campaign.rng.rng_s != c_s or battle.rng.rng_s != b_s:
			return false
	alternating = true
	battle.campaign_alternating = true
	return true


func _check_ryan_campaign_policies() -> bool:
	# 1. minmax aggressive Mk II upgrade at 220cr (below baseline 250cr buffer) vs baseline 0 Mk.
	var r_base := Campaign.new(); var r_mm := Campaign.new()
	if not r_base.load_tables().is_empty() or not r_mm.load_tables().is_empty():
		return false
	var run_b := _stage_policy_run(r_base, 5097)
	var run_m := _stage_policy_run(r_mm, 5097)
	run_b.credits = 220.0; run_m.credits = 220.0
	var mk_node_b := {"id": "mk_test", "type": "shipyard", "stock": {"hulls": [], "mods": [], "sold": [], "cap": []}}
	var mk_node_m := mk_node_b.duplicate(true)
	r_base.shipyardScreen(mk_node_b); r_mm.shipyardScreen(mk_node_m)
	var pol_b := SimRun.Policy.new(r_base)
	var pol_m := SimRun.Policy.new(r_mm); pol_m.persona = Personas.new("minmax", 5097, false)
	pol_b.shop(mk_node_b, func(a, arg, _k): r_base.act(a, arg))
	pol_m.shop(mk_node_m, func(a, arg, _k): r_mm.act(a, arg))
	if int(r_base.flagshipOf().mk) != 1 or int(r_mm.flagshipOf().mk) < 2:
		return false
	# 2. minmax decimal _fx_score picks Duo & Boss Relic over ordinary options.
	if pol_m.pick_boon([{"id": "i_plate", "r": 0}, {"id": "d_arcflash", "r": 0}]) != 1:
		return false
	if pol_m.pick_relic(["compass", "b_unfinished"]) != "b_unfinished":
		return false
	# 2b. minmax duo targets live RUN.patrons when preferred patron ("iron") is absent, and excludes eatenCore.
	run_m.patrons = ["ember", "star", "storm", "rook"]
	run_m.eatenCore = null
	run_m.boons = [{"id": "e_war", "r": 0}]
	var tp_live: Array = pol_m._target_patrons()
	if tp_live.size() != 2 or "iron" in tp_live or "ember" not in tp_live or not tp_live.all(func(p): return p in run_m.patrons):
		return false
	run_m.eatenCore = "star"
	var tp_eaten: Array = pol_m._target_patrons()
	if tp_eaten.size() != 2 or "star" in tp_eaten or "iron" in tp_eaten or not tp_eaten.all(func(p): return p in run_m.patrons):
		return false
	run_m.eatenCore = null
	run_m.boons = []
	# 2c. minmax capital-swap reservation: selling harrow buys reserved penitent before flagship Mk upgrade.
	var r_sw := Campaign.new()
	if not r_sw.load_tables().is_empty(): return false
	var run_sw := _stage_policy_run(r_sw, 5097)
	run_sw.map.erase("cond")
	run_sw.fleet.append(r_sw.newShip("penitent", false))
	run_sw.credits = 120.0
	run_sw.cpCap = 10.0
	for sh in run_sw.fleet:
		sh.mk = 1
		sh.hp = r_sw.derive(sh).maxHp
	var sw_node := {"id": "swap_test", "type": "shipyard", "stock": {"hulls": ["penitent"], "mods": ["auspex", "drive", "gyro"], "sold": [], "cap": []}}
	r_sw.shipyardScreen(sw_node)
	var led_sw := SimRun.Ledger.new(r_sw)
	var pol_sw := SimRun.Policy.new(r_sw); pol_sw.persona = Personas.new("minmax", 5097, false); pol_sw.act = led_sw.act
	pol_sw.shop(sw_node, func(a, arg, _k): led_sw.act(a, arg))
	led_sw.close()
	var pen_count: int = run_sw.fleet.filter(func(s): return s.tpl == "penitent").size()
	if pen_count != 3 or int(r_sw.flagshipOf().mk) != 1 or r_sw.fleetCP() != 10.0 or SimRun.Ledger.gap(led_sw.book) != 0.0:
		return false
	# 2d. Classic round-2 minmax kill priority when enemies still carry round-1 activated=true.
	var s_cls := SimBattle.new()
	if not s_cls.load_tables("res://rules/data/tables.json").is_empty(): return false
	s_cls.AI_LEVEL = "standard"; s_cls.rng.rnd_seed(5097)
	var sh0 := s_cls.newShip("penitent", false); var sh1 := s_cls.newShip("penitent", false)
	s_cls.RUN = {"admiral": "vex", "fac": "sunward", "credits": 0, "cpCap": 40, "sector": 1, "relics": [],
		"inventory": [], "fleet": [sh0, sh1], "flagUid": sh0.uid, "boons": [], "patrons": [], "fallen": [],
		"stats": {"battles": 0, "elites": 0, "bosses": 0, "kills": 0}}
	s_cls.startBattle({"seed": 5097, "kind": "battle", "fac": "sunward", "col": 2, "obj": "rout",
		"dep": "line", "shape": "open", "map": "open", "enemies": [{"tpl": "warden"}]})
	s_cls.B.terrain.clear()
	s_cls.B.alt = false
	s_cls.B.round = 2
	var ps_cls := s_cls.caps("player")
	var e_cls: Dictionary = s_cls.caps("enemy")[0]
	ps_cls[0].merge({"q": 1, "r": 1, "facing": 0, "abCd": 2}, true)
	ps_cls[1].merge({"q": 8, "r": 6, "facing": 3, "abCd": 2}, true)
	e_cls.merge({"q": 5, "r": 6, "facing": 0, "hp": 1, "shp": 0, "sh": [0, 0, 0, 0], "activated": true}, true)
	var bot_cls := Bot.new(s_cls)
	bot_cls.persona = Personas.new("minmax", 5097, false)
	if not bot_cls._foe_pending(e_cls) or not is_same(bot_cls.pick_activation(ps_cls), ps_cls[1]):
		return false
	# 3. Trap 4: offer.warning non-empty guards lateBuy: cp on last shipyard.
	var r_cp := Campaign.new()
	if not r_cp.load_tables().is_empty(): return false
	var run_cp := _stage_policy_run(r_cp, 5097)
	run_cp.credits = 150.0
	var cp_node := {"id": "last_yard_test", "type": "shipyard", "stock": {"hulls": ["warden"], "mods": ["prow"], "sold": [], "cap": [], "late": {"relics": ["gunnery"], "bought": [], "cp": false}}}
	r_cp.shipyardScreen(cp_node)
	var cp_offers := r_cp.lateShopOffers().filter(func(o): return o.id == "cp")
	if cp_offers.is_empty() or not cp_offers[0].get("ok") or str(cp_offers[0].get("warning", "")).is_empty():
		return false
	var pol_cp := SimRun.Policy.new(r_cp)
	for style in ["minmax", "econ_spend", "aggro", "kite", "econ_hoard"]:
		pol_cp.persona = Personas.new(style, 5097, false)
		if pol_cp._yard_score("lateBuy", "cp", cp_node.stock, []) >= 0.0:
			return false
	# 4. aggro chases Hunter node while kite avoids it.
	var c4: int = run_cp.map.cols.size() - 3
	var hunter_node := {"id": "h_test", "type": "battle", "col": c4, "rw": {"k": "cred"}}
	var dock_node := {"id": "d_test", "type": "drydock", "col": 0, "rw": {}}
	if not r_cp.hunterNodeIs(hunter_node):
		return false
	pol_cp.persona = Personas.new("aggro", 5097, false)
	var aggro_prefers_hunter: bool = pol_cp._node_score(hunter_node, 0.8) > pol_cp._node_score(dock_node, 0.8)
	pol_cp.persona = Personas.new("kite", 5097, false)
	var kite_avoids_hunter: bool = pol_cp._node_score(dock_node, 0.8) > pol_cp._node_score(hunter_node, 0.8)
	if not aggro_prefers_hunter or not kite_avoids_hunter:
		return false
	# 5. econ_hoard vs econ_spend shipyard contrast + Ledger balance.
	var r_h := Campaign.new(); var r_s := Campaign.new()
	if not r_h.load_tables().is_empty() or not r_s.load_tables().is_empty(): return false
	var run_h := _stage_policy_run(r_h, 5097); var run_s := _stage_policy_run(r_s, 5097)
	for rr in [r_h, r_s]:
		rr.RUN.credits = 350.0; rr.RUN.cpCap = rr.fleetCP() + 2.0
		for sh in rr.RUN.fleet: sh.hp = floorf(float(rr.derive(sh).maxHp) * 0.65)
	var yn_h := {"id": "econ_test", "type": "shipyard", "stock": {"hulls": ["warden"], "mods": ["prow"], "sold": [], "cap": []}}
	var yn_s := yn_h.duplicate(true)
	r_h.shipyardScreen(yn_h); r_s.shipyardScreen(yn_s)
	var led_h := SimRun.Ledger.new(r_h); var led_s := SimRun.Ledger.new(r_s)
	var pol_h := SimRun.Policy.new(r_h); pol_h.persona = Personas.new("econ_hoard", 5097, false); pol_h.act = led_h.act
	var pol_s := SimRun.Policy.new(r_s); pol_s.persona = Personas.new("econ_spend", 5097, false); pol_s.act = led_s.act
	pol_h.shop(yn_h, func(a, arg, _k): led_h.act(a, arg))
	pol_s.shop(yn_s, func(a, arg, _k): led_s.act(a, arg))
	led_h.close(); led_s.close()
	if run_h.credits != 350.0 or run_s.credits >= 150.0 or SimRun.Ledger.gap(led_h.book) != 0.0 or SimRun.Ledger.gap(led_s.book) != 0.0:
		return false
	# 6. Multi-seed RNG isolation (20 seeds x 7 RYAN_MATRIX) + live campaign runs for all 5 new Ryan personas.
	if Personas.new("aggro", 5097, false).risk({"fight": "sunward"}, 0.8) != 120.0 or Personas.new("aggro", 5097, false).risk({"cost": 30}, 0.8) != 0.0:
		return false
	var rng_before: int = r_cp.rng.rng_s
	var novice_vals := {}
	for s in range(5097, 5117):
		for pid in Personas.RYAN_MATRIX:
			var p := Personas.new(pid, s, false)
			var m := p.mistake()
			if pid == "baseline" and m != 0.0: return false
			if pid == "novice":
				if m != Personas.new("novice", s, false).mistake(): return false
				novice_vals[m] = true
			var _r := p.route("shipyard", 0.5, 200.0) + p.risk({"fight": "sunward", "cost": 30, "cred": 50}, 0.8) + p.build_bonus({"ramPct": 0.2, "lancePct": 0.2})
			var _c := p.command(true, true, 2, false, 3)
			var _rt := p.retreat([{"hp": 20.0, "maxHp": 100.0}], [{"hp": 200.0}], 3)
	if r_cp.rng.rng_s != rng_before or novice_vals.size() < 5:
		return false
	var driver := SimRun.new(campaign, battle, bot, true)
	var new_ids := ["aggro", "kite", "minmax", "econ_hoard", "econ_spend"]
	for i in range(new_ids.size()):
		var row := driver.new_record("sunward", "standard", "vex", 5097 + i, "ryan_smoke", "fresh")
		row.persona = new_ids[i]
		driver.play(row, false)
		if row.terminal_reason == "engine_error" or SimRun.Ledger.gap(row.economy) != 0.0:
			return false
	return true


func _check_sim_metrics_and_parity() -> bool:
	# 1. Opt-in SIM_METRICS=1 independent of DECISION_LOG: default RUN bytes & both RNGs bit-identical in Alt and Classic.
	OS.set_environment("PFACTION", "sunward")
	OS.set_environment("SIM_ARM", "metrics_parity")
	var met_log := PackedStringArray()
	for alt_mode in [true, false]:
		alternating = alt_mode
		battle.campaign_alternating = alt_mode
		var def_lines := _sample("", false, false)
		var c_rng: int = campaign.rng.rng_s
		var b_rng: int = battle.rng.rng_s
		var met_only := _sample("", false, true)
		if alt_mode: met_log = met_only
		var c_rng_m: int = campaign.rng.rng_s
		var b_rng_m: int = battle.rng.rng_s
		var met_both := _sample("baseline", true, true)
		var c_rng_b: int = campaign.rng.rng_s
		var b_rng_b: int = battle.rng.rng_s
		if failed or def_lines.size() != 2 or met_only.size() != 2 or met_both.size() != 2:
			return false
		if c_rng != c_rng_m or b_rng != b_rng_m or c_rng != c_rng_b or b_rng != b_rng_b:
			return false
		var r_def: Dictionary = JSON.parse_string(def_lines[0].substr(4))
		var r_met: Dictionary = JSON.parse_string(met_only[0].substr(4))
		var r_both: Dictionary = JSON.parse_string(met_both[0].substr(4))
		if r_def.has("sim_metrics") or r_def.has("bot_lock_react_effective"):
			return false
		if not r_met.has("sim_metrics") or r_met.has("decisions") or r_met.has("pace") or r_met.get("bot_lock_react_effective") != false:
			return false
		var sm: Dictionary = r_met.sim_metrics
		var br: Array = sm.battle_rounds
		var r_sum := int(br.reduce(func(a, b): return int(a) + int(b), 0))
		if br.size() != int(r_met.battles_fought) or int(r_both.pace.rounds) != r_sum or int(r_both.pace.idle_rounds) != int(sm.idle_rounds):
			return false
		if sm != r_both.sim_metrics or SimRun.Ledger.gap(r_met.economy) != 0.0:
			return false
		for k in ["sim_metrics", "bot_lock_react_effective"]:
			r_met.erase(k)
		if r_met != r_def:
			return false
	alternating = true
	battle.campaign_alternating = true
	OS.unset_environment("SIM_METRICS")
	# 2. bot_lock_react_effective captured while persona is attached (novice forced off, minmax forced on, baseline inherits).
	var drv := SimRun.new(campaign, battle, bot, true)
	for req in [false, true]:
		bot.lock_react = req
		for spec in [["baseline", req], ["novice", false], ["minmax", true]]:
			var row := drv.new_record("sunward", "veteran", "vex", 1, "eff_test", "fresh")
			row.persona = str(spec[0])
			drv.play(row, false, true)
			if row.terminal_reason == "engine_error" or row.get("bot_lock_react_effective") != spec[1] or not row.has("sim_metrics") or SimRun.Ledger.gap(row.economy) != 0.0:
				bot.lock_react = false
				return false
	bot.lock_react = false
	# 3. player_hull() tracks persistent UIDs: escaped retains HP, destroyed=0, wings and temporary units excluded, entry max keeps fallen.
	var sb := SimBattle.new()
	if not sb.load_tables("res://rules/data/tables.json").is_empty():
		return false
	sb.B = {"units": [
		{"side": "player", "isSq": false, "ship": {"uid": "s1"}, "hp": 100.0, "maxHp": 100.0, "dead": false},
		{"side": "player", "isSq": false, "ship": {"uid": "s2"}, "hp": 100.0, "maxHp": 100.0, "dead": false},
		{"side": "player", "isSq": true, "ship": null, "hp": 20.0, "maxHp": 20.0, "dead": false},
		{"side": "player", "isSq": false, "ship": null, "reinf": true, "hp": 80.0, "maxHp": 80.0, "dead": false},
	]}
	var entry := sb.player_hull()
	if entry.max != 200.0 or entry.hp != 200.0 or entry.ships != 2 or entry.uids.size() != 2:
		return false
	sb.B.units[0].dead = true
	sb.B.units[0].exited = true
	sb.B.units[0].hp = 45.0
	sb.B.units[1].dead = true
	sb.B.units[1].hp = 0.0
	var after := sb.player_hull(entry.uids)
	if after.hp != 45.0 or after.ships != 1:
		return false
	# 4. Comeback win requires dip (<35%) in strictly earlier battle; final-battle dip is not comeback; s3_boss_loss & held builds finalize from ledger.run.
	var rc := Campaign.new()
	if not rc.load_tables().is_empty():
		return false
	var rr := _stage_policy_run(rc, 5111)
	var d2 := SimRun.new(rc, sb, Bot.new(sb), true)
	d2.ledger = SimRun.Ledger.new(rc)
	var r_cb := d2.new_record("sunward", "standard", "vex", 5111, "cb", "fresh")
	d2.record = r_cb
	d2._metrics = {"battle_rounds": [], "max_battle_rounds": 0, "idle_rounds": 0, "kited_rounds": 0, "hull_loss_delta": 0.0,
		"min_fleet_hull_pct": 100.0, "min_fleet_ships": rr.fleet.size(), "sub35_dips": 0, "shop_visits": 1, "acquisition_battle": {}}
	d2._first_dip = 0
	sb.B = {"round": 4, "units": []}
	sb.kited_rounds = 1
	r_cb.battles_fought = 1
	d2._record_fight_metrics({"hp": 200.0, "max": 200.0, "ships": 2, "uids": {"a": 100.0, "b": 100.0}}, {"hp": 60.0, "ships": 1}, "win")
	rr.boons.append({"id": "d_jugg", "r": 0})
	rr.keystone = "d_jugg"
	rr.keystoneII = true
	rr.relics.append("b_unfinished")
	rr.fleet[0].mk = 3
	d2._scan_run(rr, false)
	# Same-battle win (battles_fought == 1, _first_dip == 1) is NOT a comeback_win.
	r_cb.terminal_reason = "won"
	d2._scan_run(rr, true, r_cb)
	if r_cb.sim_metrics.comeback_win != false or int(r_cb.sim_metrics.sub35_dips) != 1 or r_cb.sim_metrics.min_fleet_hull_pct != 30.0:
		return false
	# Strictly later battle win IS a comeback_win, and cleared campaign.RUN still finalizes from ledger.run!
	r_cb.battles_fought = 2
	d2._record_fight_metrics({"hp": 200.0, "max": 200.0, "ships": 2, "uids": {"a": 100.0, "b": 100.0}}, {"hp": 180.0, "ships": 2}, "win")
	rc.RUN = null
	d2._scan_run(rr, true, r_cb)
	if r_cb.sim_metrics.comeback_win != true or int(r_cb.sim_metrics.mk2_plus) < 1 or int(r_cb.sim_metrics.mk3_plus) < 1:
		return false
	if r_cb.sim_metrics.duos != ["d_jugg"] or r_cb.sim_metrics.boss_relics != ["b_unfinished"] or r_cb.sim_metrics.keystone != "d_jugg" or r_cb.sim_metrics.keystone_ii != true:
		return false
	if int(r_cb.sim_metrics.acquisition_battle.get("d_jugg", -1)) != 1 or int(r_cb.sim_metrics.acquisition_battle.get("b_unfinished", -1)) != 1:
		return false
	# s3_boss_loss splits pre-boss vs S3 boss.
	r_cb.terminal_reason = "lost"
	r_cb.sector = 3
	d2.ledger.book.s3_boss = null
	d2._scan_run(rr, true, r_cb)
	if r_cb.sim_metrics.s3_boss_loss != false:
		return false
	d2.ledger.book.s3_boss = {"funds": 0, "ships": 1, "slots_filled": 0, "slots": 2}
	d2._scan_run(rr, true, r_cb)
	if r_cb.sim_metrics.s3_boss_loss != true:
		return false
	# 5. Live metrics-only (DECISION_LOG=0, SIM_METRICS=1) report runs cleanly in --markdown and --json.
	var mpath := "user://sim_metrics_smoke.log"
	var mf := FileAccess.open(mpath, FileAccess.WRITE)
	if mf == null:
		return false
	mf.store_line("\n".join(met_log))
	mf.close()
	var md_out := []
	var md_st := OS.execute("node", [ProjectSettings.globalize_path("res://rules/sim/persona_report.js"), "--markdown", ProjectSettings.globalize_path(mpath)], md_out, true)
	var js_out := []
	var js_st := OS.execute("node", [ProjectSettings.globalize_path("res://rules/sim/persona_report.js"), "--json", ProjectSettings.globalize_path(mpath)], js_out, true)
	if DirAccess.remove_absolute(ProjectSettings.globalize_path(mpath)) != OK:
		return false
	var js_val: Variant = JSON.parse_string("".join(js_out))
	if md_st != 0 or js_st != 0 or not "| Persona |" in "".join(md_out) or not (js_val is Dictionary) or not (js_val as Dictionary).has("outlier_flags"):
		return false
	return true


func _check_choices() -> bool:
	# Exercise choices that a fresh Veteran Vex profile cannot encounter.
	var rules := Campaign.new()
	if not rules.load_tables().is_empty():
		return false
	rules.META = rules.defaultMeta()
	var policy := SimRun.Policy.new(rules)
	var pilot := Personas.new("novice", 4049, true)
	var replay := Personas.new("novice", 4049, false)
	var state: int = rules.rng.rng_s
	for i in range(10):
		pilot.pick("map", ["event", "event", "battle"], "event")
		if pilot.mistake() != replay.mistake():
			return false
	if state != rules.rng.rng_s or pilot.decisions.map != {"event": [10, 10], "battle": [10, 0]}:
		return false
	rules.RUN = {"fac": "chorus", "boons": []}
	var cores := rules.coreEatEligible()
	if cores.is_empty() or policy.pick_core(cores) != "refuse":
		return false
	for name in ["gambler", "shark"]:
		policy.persona = Personas.new(name, 4049, true)
		if policy.pick_core(cores) not in cores:
			return false
	rules.RUN = null
	rules.playtest_default = true
	policy.lineage("vex")
	var build := rules.lineageBuild("vex")
	return build.picks.size() == 3 and build.capstone != null and policy.persona.decisions.has("tree")


func _initialize() -> void:
	if not _check_choices():
		_fail("Expected isolated pilot noise, deduplicated forks, Chorus cores and unlocked tree picks.")
		return
	var error := battle.load_tables("res://rules/data/tables.json")
	if error.is_empty():
		error = campaign.load_tables()
	if not error.is_empty():
		_fail(error)
		return
	OS.set_environment("PFACTION", "sunward")
	OS.set_environment("SIM_ARM", "smoke")
	var control := _sample("", false)
	if failed: return
	var campaign_state: int = campaign.rng.rng_s
	var battle_state: int = battle.rng.rng_s
	var reference := _sample("baseline", false)
	if failed: return
	if control != reference or reference.size() != 2 or campaign.rng.rng_s != campaign_state or battle.rng.rng_s != battle_state:
		_fail("Explicit baseline changed the RUN record or RNG state.")
		return
	var baseline: Dictionary = JSON.parse_string(control[0].substr(4))
	if control[1] != "RUNS_COMPLETE 1" or baseline.has("persona") or baseline.has("decisions") \
			or baseline.terminal_reason not in ["won", "lost", "bot_concession", "timeout"]:
		_fail("Expected one complete default run without persona telemetry.")
		return
	named.clear()
	var lines := _sample("matrix", true)
	if failed: return
	if named != Array(Personas.IDS, TYPE_STRING, "", null) or lines.size() != FLOWN.size() + 1 \
			or lines[-1] != "RUNS_COMPLETE %d" % Personas.IDS.size():
		_fail("Missing persona runs or incorrect matrix footer.")
		return
	lines[-1] = "RUNS_COMPLETE %d" % FLOWN.size()   # the reporter counts the campaigns in the log
	for i in range(FLOWN.size()):
		var row: Dictionary = JSON.parse_string(lines[i].substr(4))
		if row.persona != FLOWN[i] or row.terminal_reason == "engine_error" \
				or row.pace.rounds <= 0 or not row.decisions.has("combat"):
			_fail("Bad persona row: " + lines[i])
			return
		if row.persona == "baseline":
			for field in ["persona", "pace", "decisions"]:
				row.erase(field)
			if row != baseline:
				_fail("Telemetry changed the baseline result.")
				return
	var path := "user://persona_smoke.log"
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_fail("Could not write smoke log.")
		return
	file.store_line("\n".join(lines))
	file.close()
	var output := []
	var status := OS.execute("node", [ProjectSettings.globalize_path("res://rules/sim/persona_report.js"),
		ProjectSettings.globalize_path(path)], output, true)
	if DirAccess.remove_absolute(ProjectSettings.globalize_path(path)) != OK:
		_fail("Could not remove smoke log.")
		return
	if status != 0 or not "Decision Convergence" in str(output) or not "Skill Gradient" in str(output):
		_fail("Node report failed: " + str(output))
		return
	for compared in ["novice < casual < baseline", "turtle pacing vs baseline", "shark pacing vs baseline"]:
		if not "veteran " + compared in str(output) or "veteran " + compared + " N/A" in str(output):
			_fail("The Node report did not compare: " + compared)
			return
	if not _check_cli_and_ryan_matrix():
		_fail("CLI --persona / SIM_PERSONA precedence, RYAN_MATRIX dispatch, or baseline identity check failed.")
		return
	if not _check_ryan_campaign_policies():
		_fail("RYAN_MATRIX campaign/shipyard policy, lateBuy cp guard, or multi-seed ledger check failed.")
		return
	if not _check_sim_metrics_and_parity():
		_fail("SIM_METRICS opt-in parity, effective lock_react, player_hull, comeback, or report check failed.")
		return
	print("PASS: baseline record and RNG, %d pilots named and %d flown, 7 RYAN_MATRIX policies, CLI precedence, SIM_METRICS and Node report" % [Personas.IDS.size(), FLOWN.size()])
	quit()
