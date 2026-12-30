extends "res://rules/sim/balance_sim.gd"
## Exercise the public run 2 entry point and check the records it prints.

# Seed 3 still reaches both the shipyard and bosses under the symmetric carrier and bot rules.
const PAIR_SEED := 2

class RunLog extends Logger:
	var records: Array[Dictionary] = []
	var footer := ""
	var after_footer := false

	func _log_message(message: String, error: bool) -> void:
		if error:
			return
		var line := message.strip_edges()
		if line.begins_with("RUN "):
			after_footer = not footer.is_empty()
			var row = JSON.parse_string(line.substr(4))
			if row is Dictionary:
				records.append(row)
		elif line.begins_with("RUNS_COMPLETE "):
			footer = line if footer.is_empty() else "duplicate footer"


func _initialize() -> void:
	for option in ["CAP", "BOTCMD", "BOTBRACE", "SIM_BUILD", "SEED", "SIM_CLASSIC", "BOT_LOCK_REACT", "SIM_PERSONA", "PERSONA", "SIM_METRICS", "DECISION_LOG"]:
		OS.unset_environment(option)
	OS.set_environment("PFACTION", "sunward")
	OS.set_environment("AI", "standard")
	OS.set_environment("PAIRSEED", str(PAIR_SEED))
	OS.set_environment("SIM_ARM", "run_smoke")
	var log := RunLog.new()
	OS.add_logger(log)
	super._initialize()
	OS.remove_logger(log)
	if failed:
		return
	if log.records.size() != 2 or log.footer != "RUNS_COMPLETE 2" or log.after_footer:
		_fail("Expected two RUN records followed by RUNS_COMPLETE 2.")
		return
	var shop_buys := 0
	var boss_fights := 0
	for i in range(log.records.size()):
		var row: Dictionary = log.records[i]
		if row.faction != "sunward" or row.difficulty != "standard" or row.arm != "run_smoke" \
				or row.seed != PAIR_SEED + i + 1 or row.terminal_reason == "engine_error" \
				or row.has("sim_metrics") or row.has("bot_lock_react_effective"):
			_fail("Unexpected campaign run record: " + str(row))
			return
		for kind in row.shop_buys:
			if kind != "repair":
				shop_buys += int(row.shop_buys[kind])
		boss_fights += int(row.boss_fights)
	if shop_buys == 0 or boss_fights == 0:
		_fail("Expected at least one shipyard purchase and one boss fight.")
		return
	alternating = false
	battle.campaign_alternating = false
	battle.rng.rnd_seed(1)
	campaign.seed_rng(1)
	OS.set_environment("PFACTION", "sunward")
	OS.set_environment("AI", "standard")
	OS.set_environment("PAIRSEED", str(PAIR_SEED))
	OS.set_environment("SIM_ARM", "classic_smoke")
	var classic_log := RunLog.new()
	OS.add_logger(classic_log)
	_full_runs(1, "standard", PAIR_SEED)
	OS.remove_logger(classic_log)
	if failed:
		return
	if classic_log.records.size() != 1 or classic_log.footer != "RUNS_COMPLETE 1" or classic_log.after_footer:
		_fail("Expected one Classic RUN record followed by RUNS_COMPLETE 1.")
		return
	var crow: Dictionary = classic_log.records[0]
	var bs: Variant = crow.get("blast_stats")
	var bs_keys: Array = SimBattle.new_blast_stats().keys()
	var valid_bs: bool = bs is Dictionary and bs.size() == bs_keys.size() \
		and bs_keys.all(func(k): return bs.has(k) and (bs[k] is int or bs[k] is float) and float(bs[k]) >= 0.0 and float(bs[k]) == floorf(float(bs[k])))
	if crow.get("turn_mode") != "classic" or crow.terminal_reason == "engine_error" \
			or crow.has("sim_metrics") or crow.has("bot_lock_react_effective") \
			or SimRun.Ledger.gap(crow.economy) != 0.0 or not valid_bs:
		_fail("Unexpected Classic campaign run record: " + str(crow))
		return
	# Verify opt-in SIM_METRICS=1 on both Alternating and Classic smoke runs without altering RNG or ledger balance.
	OS.set_environment("SIM_METRICS", "1")
	for alt_flag in [true, false]:
		alternating = alt_flag
		battle.campaign_alternating = alt_flag
		battle.rng.rnd_seed(1)
		campaign.seed_rng(1)
		OS.set_environment("SIM_ARM", "metrics_alt" if alt_flag else "metrics_cls")
		var mlog := RunLog.new()
		OS.add_logger(mlog)
		_full_runs(1, "standard", PAIR_SEED)
		OS.remove_logger(mlog)
		if failed or mlog.records.size() != 1:
			_fail("SIM_METRICS smoke run failed.")
			return
		var mrow: Dictionary = mlog.records[0]
		var sm: Variant = mrow.get("sim_metrics")
		if not (sm is Dictionary) or mrow.get("bot_lock_react_effective") != false or SimRun.Ledger.gap(mrow.economy) != 0.0:
			_fail("Invalid SIM_METRICS record: " + str(mrow))
			return
		var br: Array = sm.get("battle_rounds", [])
		var r_sum := int(br.reduce(func(a, b): return int(a) + int(b), 0))
		if br.size() != int(mrow.battles_fought) or int(sm.idle_rounds) > r_sum or int(sm.kited_rounds) > r_sum \
				or float(sm.hull_loss_delta) < 0.0 or float(sm.min_fleet_hull_pct) < 0.0 or float(sm.min_fleet_hull_pct) > 100.0:
			_fail("Corrupt SIM_METRICS values: " + str(sm))
			return
	OS.unset_environment("SIM_METRICS")
	print("PASS: two full campaign runs, %d shop buys, %d boss fights, plus Classic and SIM_METRICS smoke" % [shop_buys, boss_fights])
