# Issue 4049, Package 3A. Exercise the live rules and campaign without a bot matrix.
extends "res://rules/sim/balance_sim.gd"
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const View := preload("res://campaign/campaign_view.gd")
const GUARD_FLEET := ["h_dominion", "h_interdictor", "h_picket", "h_picket", "h_picket"]
var checks := 0
var failures := 0


func _initialize() -> void:
	GUARD.arm(self, "pkg3a_4049_check")
	_run.call_deferred()


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func _run() -> void:
	var err := battle.load_tables("res://rules/data/tables.json")
	if err.is_empty(): err = campaign.load_tables()
	if not err.is_empty():
		_fail(err)
		return
	campaign.persist_on = false
	campaign.fixed_clock = true
	_options()
	_elites()
	_screen()
	_relay()
	_breakthrough()
	_bosses()
	_retreat()
	_simulators()
	print("pkg3a_4049_check: %s (%d checks, %d failures)" % ["PASS" if not failures else "FAIL", checks, failures])
	quit(1 if failures else 0)


func _fresh(pack: bool, sector := 1, fac := "voidsworn") -> void:
	campaign.META = campaign.defaultMeta()
	campaign.W.clear()
	campaign.B = null
	campaign.seed_rng(4049)
	campaign.newRun("vex", fac, {"balancePack": "pkg3a"} if pack else {})
	campaign.RUN.sector = sector
	battle.RUN = campaign.RUN
	battle.AI_LEVEL = "standard"


func _fight(obj: String, enemies := GUARD_FLEET, kind := "battle", extra := {}) -> void:
	var cfg := {"seed": 7, "kind": kind, "fac": "hegemony", "obj": obj, "col": 3,
		"map": "belt", "shape": "open", "arena": "strip", "dep": "line",
		"enemies": enemies.map(func(id): return {"tpl": id})}
	cfg.merge(extra, true)
	battle.startBattle(cfg)
	battle.B.campaign = true


func _options() -> void:
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.set_process(false)
	ui.C = campaign
	campaign.titleScreen()
	campaign.act("newRunScreen")
	var drawer := ui._run_options()
	var trial := drawer.find_child("MapTrialToggle", true, false) as CheckBox
	var toggle := drawer.find_child("BalancePackToggle", true, false) as CheckBox
	check(toggle != null and not toggle.button_pressed and trial.get_index() < toggle.get_index(), "default off, maps first")
	check(drawer.find_child("TrialExplanation", true, false).get_index() < toggle.get_index() and drawer.find_child("BalancePackExplanation", true, false) != null, "pack below map explanation")
	toggle.button_pressed = true
	check(campaign.balance_pack_choice and not campaign.map_trial_choice, "independent toggle")
	toggle.button_pressed = false
	check(not campaign.balance_pack_choice, "can turn it back off")
	trial.button_pressed = true
	toggle.button_pressed = true
	drawer.free()
	campaign.act("startRun")
	var first_map = campaign.RUN.map.duplicate(true)
	campaign.act("backToSetup")
	check(campaign.RUN == null and campaign.balance_pack_choice and campaign.map_trial_choice, "Back keeps both")
	campaign.act("startRun")
	check(campaign.balancePackOn() and campaign.RUN.map == first_map, "Back cannot reroll offers")
	campaign.act("pickAspect", campaign.W.aspOffer[0])
	campaign.act("closeModal")
	campaign.act("optBalancePack", "0")
	check(campaign.balancePackOn(), "locked after launch")
	campaign.act("saveQuit")
	var saved := campaign.save_text()
	campaign.load_save_text(saved)
	campaign.titleScreen()
	campaign.act("continueRun")
	check(campaign.balancePackOn() and campaign.RUN.mapTrial and _elite().eliteRelics.size() == 2, "Continue retains pack and offers")
	var rail := ui._briefing_column()
	check(rail.find_child("BalancePackStatus", true, false) != null, "active status on map")
	rail.free()
	battle.RUN = campaign.RUN
	_fight("hunt")
	check(battle.balancePackOn() and battle.B.obj.has("screen") and battle.B.mapTrialReady, "both choices reach combat")
	var old: Dictionary = JSON.parse_string(saved)
	old.run.erase("balancePack")
	campaign.load_save_text(JSON.stringify(old))
	campaign.titleScreen()
	campaign.act("continueRun")
	rail = ui._briefing_column()
	check(not campaign.balancePackOn() and rail.find_child("BalancePackStatus", true, false) == null, "old save is off")
	rail.free()
	campaign.titleScreen()
	campaign.SAVED_RUN = null
	campaign.act("newRunScreen")
	campaign.act("startRun")
	check(not campaign.RUN.has("balancePack") and not campaign.SAVED_RUN.has("balancePack"), "next default launch omits the key")
	ui.queue_free()


func _elite() -> Dictionary:
	for col in campaign.RUN.map.cols:
		for n in col:
			if n.type == "elite": return n
	return {}


func _elites() -> void:
	_fresh(false)
	var control = campaign.RUN.map.duplicate(true)
	var state := campaign.rng.rng_s
	check(not _elite().has("eliteRelics") and not View.stop(campaign, _elite()).has("relic_preview"), "no default offers")
	check(is_equal_approx(battle.enemy_budget(1, 4, "elite", null), battle.enemy_budget(1, 4, "battle", null) * 1.05), "default elite budget")
	_fresh(true)
	check(is_equal_approx(battle.enemy_budget(1, 4, "elite", null), battle.enemy_budget(1, 4, "battle", null) * 1.20), "pack elite budget")
	var plain = campaign.RUN.map.duplicate(true)
	for col in plain.cols:
		for node in col:
			if node.type == "elite":
				check(node.eliteRelics.size() == 2 and node.eliteRelics[0] != node.eliteRelics[1], "two distinct relics per elite")
				node.erase("eliteRelics")
			else: check(not node.has("eliteRelics"), "non-elite has no pair")
	check(plain == control and campaign.rng.rng_s == state, "identical routes and campaign RNG")
	for owned in [false, true]:
		_fresh(true)
		var n := _elite()
		if owned: campaign.addRelic(n.eliteRelics[0])
		var before := campaign.save_text()
		var pair := campaign.eliteRelicOffer(n)
		var row := View.stop(campaign, n)
		check(pair.size() == 2 and pair.has(n.eliteRelics[1]) and pair.has(n.eliteRelics[0]) != owned, "available picks survive replacement")
		for key in pair: check(row.relic_preview.contains(campaign.relicName(key)), "map names the choice")
		check(campaign.save_text() == before and campaign.rng.rng_s == state, "preview is read only")
		campaign._enter_battle_node(n)
		check(n.eliteRelics == pair, "preview is locked before battle losses")
		battle.startBattle(campaign.B.cfg)
		battle.B.campaign = true
		if owned:
			for u in battle.caps("player").slice(1): u.dead = true
		campaign.finish_battle("win", battle.B)
		check(campaign.W.relicChoice == pair and campaign.RUN.reward.relics == pair, "victory offers the displayed pair")
		campaign.relicStep()
		campaign.act("takeRelic", pair[1])
		check(campaign.RUN.relics.has(pair[1]), "previewed relic can be claimed")
	for sector in [2, 3]:
		_fresh(false, sector)
		_fight("rout", GUARD_FLEET, "elite")
		var base = battle.caps("enemy")[0].maxHp
		_fresh(true, sector)
		_fight("rout", GUARD_FLEET, "elite")
		check(battle.caps("enemy")[0].maxHp > base, "late elite toughness S%d" % sector)


func _screen() -> void:
	for obj in ["hunt", "flagship"]:
		_fresh(false)
		_fight(obj)
		var base = battle.caps("enemy")[0].maxHp
		battle.caps("enemy")[0].dead = true
		battle.checkEnd()
		check(battle.B.over == "win" and battle.B.routed, obj + " still scatters immediately by default")
		_fresh(true)
		_fight(obj)
		var flag = battle.caps("enemy")[0]
		check(flag.maxHp == JSM.jsround(base * 1.35), obj + " stronger target")
		flag.hp = 0
		battle.killUnit(flag, null)
		battle.checkEnd()
		check(not battle.B.over and not battle.B.has("routed"), obj + " survives round 1 snipe")
		battle.B.round = 2
		battle.roundStartBoth()
		check(battle.B.over == "win" and battle.end_cause == "flagship", obj + " scatters at next round start")
		_fight(obj)
		var es := battle.caps("enemy")
		es[0].dead = true
		es[2].dead = true
		battle.checkEnd()
		check(not battle.B.over, obj + " one light escort down")
		es[3].dead = true
		battle.checkEnd()
		check(battle.B.over == "win", obj + " two escorts down")
		_fight(obj, ["h_dominion", "h_interdictor", "h_picket", "h_picket"])
		es = battle.caps("enemy")
		es[0].dead = true
		es[1].dead = true
		battle.checkEnd()
		check(battle.B.over == "win", obj + " half the escort CP gone")
	_fresh(true)
	var hunter := campaign.nemBattleCfg()
	hunter.fac = "hegemony"
	hunter.weak = ["anchor"]
	hunter.traits = []
	_fight("hunt", GUARD_FLEET, "elite", {"nemesis": hunter})
	var flagship = battle.caps("enemy")[0]
	flagship.hp = 1
	battle.nemBreak()
	check(flagship.nemFlag and battle.caps("enemy").size() == 5, "Hunter weakness respects screen")
	flagship.dead = true
	battle.checkEnd()
	check(not battle.B.over, "Hunter escorts fight on")


func _relay() -> void:
	for case in [["standard", "h_interdictor"], ["veteran", "h_interdictor"], ["veteran", "i_wisp"]]:
		var level: String = case[0]
		_fresh(true)
		battle.AI_LEVEL = level
		_fight("hold", [case[1], case[1]], "battle", {"fac": battle.HULLS[case[1]].fac})
		var o = battle.B.obj
		var p = battle.caps("player")[0]
		p.q = o.hex.q
		p.r = o.hex.r
		battle.B.terrain.clear()
		var es := battle.caps("enemy")
		for i in 2:
			es[i].q = p.q + (3 if i == 0 else -3)
			es[i].r = p.r
			es[i].facing = 3 if i == 0 else 0
		var ring := {"q": p.q + 1, "r": p.r}
		var contest := battle.aiObjScore(es[0], ring)
		o.score = 1
		check(contest > 0 and battle.aiObjScore(es[0], ring) > contest, level + " relay urgency grows after a point")
		o.score = 0
		for turn in 3:
			battle.giveOrder(p, "brace")
			if turn == 0: battle.startSideTurn("enemy")
			for u in es: battle.aiUnit(u)
			if turn == 0:
				check(es.all(func(u): return battle.hdist(u, o.hex) <= 1), level + " both capitals enter scoring ring")
			battle.B.round += 1
			battle.roundStartBoth()
		check(o.score < 3 and not battle.B.over and battle.caps("enemy").size() == 2, level + " cannot win 3-0 by bracing")


func _breakthrough() -> void:
	for fac in ["voidsworn", "chorus"]:
		for pack in [false, true]:
			for extract in [false, true]:
				_fresh(pack, 1, fac)
				_fight("break")
				var o = battle.B.obj
				var foe = battle.caps("enemy")[0]
				for turn in [1, 3, 5]:
					battle.B.round = turn
					battle.startSideTurn("enemy")
					check(foe.mp == foe.speed + (floori(turn / 2.0) if pack else 0), "pursuit round %d" % turn)
				var player = battle.caps("player")[0]
				player.hp = 10
				var funds := campaign.hullFunds()
				if extract:
					for u in battle.caps("player").slice(0, int(o.need)):
						var edge := battle.offToAx(o.exitC, u.r)
						u.q = edge.q
						battle.objAfterMove(u)
				else:
					for u in battle.caps("enemy"):
						u.dead = true
						u.fled = true
					battle.checkEnd()
				check(battle.B.over == "win" and battle.end_cause == ("breakthrough" if extract else "enemy_gone"), "actual exit versus fleet clear")
				campaign.finish_battle("win", battle.B)
				var pay = campaign.RUN.reward.victory.credits
				var bonus := 35 if pack and extract else 0
				check(campaign.hullFunds() == funds + pay + bonus, fac + " bonus only on extraction")
				check(player.ship.hp == 10 + JSM.jsround(player.maxHp * (0.07 if pack else 0.15)), "post-win hull patch")


func _bosses() -> void:
	for sector in [1, 2, 3]:
		_fresh(false, sector)
		_fight("rout", ["h_boss", "h_picket"], "boss")
		battle.startSideTurn("enemy")
		check(not battle.B.has("cmdENext"), "normal opening")
		var base = battle.caps("enemy")[0]
		_fresh(true, sector)
		_fight("rout", ["h_boss", "h_picket"], "boss")
		battle.startSideTurn("enemy")
		var boss = battle.caps("enemy")[0]
		check(battle.B.cmdENext == 2 and boss.mp == boss.speed + 1, "round 1 boss warning and advance")
		check((boss.maxHp > base.maxHp and boss.dmg > base.dmg) if sector < 3 else (boss.maxHp == base.maxHp and boss.dmg == base.dmg), "boss tuning S%d" % sector)
		battle.B.round = 2
		battle.roundStartBoth()
		battle.bossCmdFire()
		check(battle.B.cmdEUsed and battle.B.cmdE.round == 2, "round 2 Command")
	for col in 7:
		var normalized = battle.enemy_budget(3, col, "battle", null) / ((14.0 + col * 1.1) * battle.RAMP.grow[3] * battle.RAMP.std * battle.RAMP.late.standard)
		check(is_equal_approx(normalized, SimBattle.PACK_SECTOR_3[col]) and normalized >= 0.999 and normalized <= 1.081, "S3 curve column %d" % col)


func _retreat() -> void:
	for pack in [false, true]:
		for meeting in [false, true]:
			_fresh(pack)
			var projected := campaign.nemClockProjection(1)
			_fight("rout", GUARD_FLEET, "elite", {"nemesis": campaign.nemBattleCfg()} if meeting else {})
			var p = battle.caps("player")[0]
			var hp = p.hp
			campaign.finish_battle("retreat", battle.B)
			check(p.ship.hp == hp - JSM.jsround(p.maxHp * 0.1), "retreat strain unchanged")
			check(campaign.nemClockGet() == (projected.value if pack else 0), "one clock step on retreat, including a Hunter meeting")
	_fresh(true)
	campaign.nemMigrate()
	campaign.RUN.nemAssign[0] = "deathless"
	campaign.nemActive()
	campaign.RUN.nemClock = campaign.NEM_CLOCK - 0.5
	_fight("rout")
	var ship = battle.caps("player")[0]
	var after = ship.hp - JSM.jsround(ship.maxHp * 0.1) - JSM.jsround(ship.maxHp * 0.06)
	campaign.finish_battle("retreat", battle.B)
	check(campaign.RUN.nemStrike and ship.ship.hp == after, "Eclipse tithe plus strain should leave %s HP, got %s (Hunter %s, clock %s, strike %s)" % [after, ship.ship.hp, campaign.nemRead().fac, campaign.nemClockGet(), campaign.RUN.nemStrike])


# Stop at the first real battle. This covers the full-run launch without simulating a campaign.
class LaunchProbe extends SimRun:
	func _fight() -> String:
		return "started"


func _simulators() -> void:
	var pilot := LaunchProbe.new(campaign, battle, bot)
	for setting in ["pkg3a", "1", "", "invalid"]:
		if setting.is_empty(): OS.unset_environment("BALANCE_PACK")
		else: OS.set_environment("BALANCE_PACK", setting)
		var enabled: bool = setting in ["pkg3a", "1"]
		_new_run("vex", "voidsworn", 2, 0, 40)
		check(battle.balancePackOn() == enabled and campaign.RUN.has("balancePack") == enabled, "campaign, rewards and fmatrix setting " + setting)
		var budget := battle.enemy_budget(3, 4, "battle", null)
		if enabled:
			campaign.RUN.erase("balancePack")
			check(is_equal_approx(budget / battle.enemy_budget(3, 4, "battle", null), 1.05 / 0.884), "same S3 increase in isolated cells")
		var row := pilot.new_record("voidsworn", "standard", "vex", 4049, "smoke")
		pilot.play(row)
		check(row.terminal_reason == "started" and campaign.RUN.has("balancePack") == enabled and battle.balancePackOn() == enabled, "full run setting " + setting)
	var path := OS.get_user_data_dir().path_join("pkg3a_%d.json" % OS.get_process_id())
	OS.set_environment("BALANCE_PACK", "pkg3a")
	_text_step(path, ["start", "--setup", "--seed", "4049"])
	OS.unset_environment("BALANCE_PACK")
	_text_step(path, ["step", "--pick", "0"])
	var envelope = JSON.parse_string(FileAccess.get_file_as_string(path))
	var saved = JSON.parse_string(envelope.campaign_save)
	check(saved.run.balancePack == "pkg3a", "text setup survives a fresh process with no environment setting")
	for file in [path, path + ".log.jsonl"]: DirAccess.remove_absolute(file)


func _text_step(path: String, args: Array) -> void:
	var cmd := ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script",
		"res://rules/sim/text_playtest.gd", "--"] + args + ["--state", path]
	var output := []
	var code := OS.execute(OS.get_executable_path(), cmd, output, true)
	check(code == 0 and not str(output).contains("ERROR:"), "text playtest " + str(args[0]))
