# G3: the campaign save is atomic and keeps a backup. Headless:
#   godot --headless --path godot --script res://campaign/test/save_test.gd
extends SceneTree
const CampaignScript = preload("res://campaign/campaign.gd")
func _init() -> void:
	var fails := 0
	var C = CampaignScript.new()
	var err = C.load_tables()
	if err != "": printerr(err); quit(1); return
	C.save_path = "user://save_test.json"; C.persist_on = true
	for p in [C.save_path, C.save_path + ".bak", C.save_path + ".tmp", C.save_path + ".bak.tmp"]:
		if FileAccess.file_exists(p): DirAccess.remove_absolute(ProjectSettings.globalize_path(p))
	C.META["renown"] = 11; C.persist_save(true)
	C.META["renown"] = 22; C.persist_save(true)
	C.META["renown"] = 33; C.persist_save(true)
	var cur = JSON.parse_string(FileAccess.get_file_as_string(C.save_path)); var bak = JSON.parse_string(FileAccess.get_file_as_string(C.save_path + ".bak"))
	if cur == null or int(cur["meta"]["renown"]) != 33: fails += 1; printerr("FAIL: the save holds the latest profile")
	if bak == null or int(bak["meta"]["renown"]) != 22: fails += 1; printerr("FAIL: the backup holds the save before it")
	if FileAccess.file_exists(C.save_path + ".tmp") or FileAccess.file_exists(C.save_path + ".bak.tmp"): fails += 1; printerr("FAIL: no temp file is left behind")
	# a damaged save falls back to the backup
	var f = FileAccess.open(C.save_path, FileAccess.WRITE); f.store_string("{\"meta\": {\"renown\": 4"); f.close()
	var D = CampaignScript.new(); D.load_tables(); D.save_path = C.save_path; D.persist_on = true; D.persist_load()
	if int(D.META.get("renown", -1)) != 22: fails += 1; printerr("FAIL: a damaged save loads the backup (got %s)" % str(D.META.get("renown")))
	C.persist_on = false
	C.newRun("vex", "sunward")
	C.RUN.pos = C.RUN.map.cols[1][0].id
	C.saveRun()
	var good := str(C.save_text())
	for damage in ["missing position", "missing active stop", "bad source", "bad destination", "stranded", "no start route", "cycle"]:
		var bad: Dictionary = JSON.parse_string(good)
		var run: Dictionary = bad.run
		match damage:
			"missing position": run.pos = "missing"
			"missing active stop": run.curNode = "missing"
			"bad source": run.map.edges.append(["missing", run.pos])
			"bad destination": run.map.edges.append([run.pos, "missing"])
			"stranded": run.map.edges = run.map.edges.filter(func(e): return e[0] != run.pos)
			"no start route": run.erase("pos"); run.map.edges.clear()
			"cycle": run.map.edges.append([run.pos, run.pos])
		var broken := JSON.stringify(bad)
		D.load_save_text(broken, good)
		if D.SAVED_RUN == null or D.SAVED_RUN.pos != C.RUN.pos or D.SAVED_RUN.map.edges != C.RUN.map.edges or D._needs_run_recovery():
			fails += 1; printerr("FAIL: backup ignored for " + damage)
		D.load_save_text(broken)
		D.act("continueRun")
		if D.modal_d == null or D.modal_d.kind != "brokenRun":
			fails += 1; printerr("FAIL: no recovery for " + damage)
		D.close_modal()
	# Unfinished boss checkpoint without curNode or a boss reward would strand Continue; reject it.
	for bad_boss in ["stranded boss", "boss with non-boss reward"]:
		var bad: Dictionary = JSON.parse_string(good)
		var run: Dictionary = bad["run"]
		var boss_id: String = run["map"]["cols"].back()[0]["id"]
		run["pos"] = boss_id
		run.erase("curNode")
		run["map"]["cols"].back()[0]["done"] = false
		if bad_boss == "boss with non-boss reward":
			run["reward"] = {"kind": "story", "stage": "pick"}
		var broken := JSON.stringify(bad)
		if C.saneRun(run):
			fails += 1; printerr("FAIL: saneRun accepted " + bad_boss)
		D.load_save_text(broken, good)
		if D.SAVED_RUN == null or D.SAVED_RUN["pos"] != C.RUN["pos"] or D._needs_run_recovery():
			fails += 1; printerr("FAIL: backup ignored for " + bad_boss)
		D.load_save_text(broken)
		D.act("continueRun")
		if D.modal_d == null or D.modal_d.kind != "brokenRun":
			fails += 1; printerr("FAIL: no recovery for " + bad_boss)
		D.close_modal()
	# Valid boss checkpoints: resumable fight, pending boss reward, and completed boss before sector exit.
	for ok_boss in ["resumable fight", "pending reward", "completed boss"]:
		var raw: Dictionary = JSON.parse_string(good)
		var run: Dictionary = raw["run"]
		var boss_node: Dictionary = run["map"]["cols"].back()[0]
		var boss_id: String = boss_node["id"]
		run["pos"] = boss_id
		run.erase("curNode")
		boss_node["done"] = false
		match ok_boss:
			"resumable fight":
				run["curNode"] = boss_id
			"pending reward":
				run["reward"] = {"kind": "boss", "node": boss_id, "stage": "victory", "rw": {}, "relics": [], "wrecks": [], "prizes": [], "boonOffer": null, "modOffer": null}
			"completed boss":
				boss_node["done"] = true
		var text := JSON.stringify(raw)
		if not C.saneRun(run):
			fails += 1; printerr("FAIL: saneRun rejected " + ok_boss)
		D.load_save_text(text, good)
		if D.SAVED_RUN == null or D.SAVED_RUN["pos"] != boss_id or D._needs_run_recovery():
			fails += 1; printerr("FAIL: backup wrongly overwrote " + ok_boss)
		D.act("continueRun")
		match ok_boss:
			"resumable fight":
				if D.page.get("kind") != "battle" or D.B == null:
					fails += 1; printerr("FAIL: resumable boss did not reopen battle (page=%s)" % str(D.page.get("kind")))
			"pending reward":
				if D.modal_d == null or D.modal_d.get("kind") != "victory":
					fails += 1; printerr("FAIL: pending boss reward did not open victory modal (modal=%s)" % str(D.modal_d))
			"completed boss":
				if int(D.RUN["sector"]) != 2 or D.availableNodes().is_empty():
					fails += 1; printerr("FAIL: completed boss did not advance to sector 2 (sector=%s)" % str(D.RUN["sector"]))
		D.close_modal()
	fails += _finale_checks()
	fails += _finale_abandon_checks()
	fails += _slot_matrix_checks()
	print("save: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(1 if fails > 0 else 0)

func _finale_checks() -> int:
	var fails := 0
	var c = CampaignScript.new()
	c.load_tables()
	c.persist_on = true
	c.save_path = "user://finale_3733.json"
	for sector in [1, 2, 3]:
		c.newRun("vex", "sunward")
		c.RUN.sector = sector
		var boss: Dictionary = c.RUN.map.cols.back()[0]
		c.RUN.pos = boss.id
		c.RUN.curNode = boss.id
		var credits := int(c.RUN.credits)
		c.rewardFlow({"cfg": {"kind": "boss", "node": boss.id}, "kills": 0, "rounds": 4, "lost": [], "xp": []})
		if sector < 3:
			if c.RUN.credits <= credits or c.RUN.reward.stage != "victory" or c.RUN.reward.relics.is_empty():
				fails += 1; printerr("FAIL: missing normal sector %d boss spoils" % sector)
			continue
		if c.RUN.credits != credits or c.RUN.reward.stage != "finale" or c.screen_acts().size() != 1 or not c.saneRun(c.SAVED_RUN):
			fails += 1; printerr("FAIL: final boss must checkpoint only the one victory payoff")   # issue 4049 Package 2A
	var choices: Array = c.screen_acts().duplicate(true)
	var path: String = c.save_path
	c.save_path = path.path_join("unwritable/save.json")
	c.act("saveQuit")
	c.act("closeModal")
	if c.modal_d == null or c.screen_acts() != choices:
		fails += 1; printerr("FAIL: cancelling failed save must return to the choice")
	c.save_path = path
	c.act("saveQuit")
	var checkpoint := FileAccess.get_file_as_string(c.save_path)
	for choice in choices:
		var resumed = CampaignScript.new()
		resumed.load_tables()
		resumed.save_path = c.save_path
		resumed.persist_on = true
		resumed.load_save_text(checkpoint)
		resumed.act("continueRun")
		if resumed.modal_d == null or not resumed.modal_d.data.get("finale", false) or resumed.screen_acts() != choices:
			fails += 1; printerr("FAIL: lost pending victory on Continue"); continue
		resumed.act("rewardNext", "invalid")
		if resumed.RUN == null:
			fails += 1; printerr("FAIL: invalid claim paid"); continue
		var hold: bool = choice[1] == c.VICTORY_REWARD_ID
		if hold: resumed.save_path = path.path_join("unwritable/save.json")
		resumed.act(choice[0], choice[1])
		if hold:
			if not resumed.save_failure_open():
				fails += 1; printerr("FAIL: failed claim must hold the paid snapshot")
			resumed.save_path = path
			resumed.act("retrySave")
		if resumed.page.kind != "end" or not resumed.page.data.victory or resumed.page.data.run.carry.victoryReward != choice[1]:
			fails += 1; printerr("FAIL: missing victory receipt"); continue
		# Issue 4049 Package 2A: the one payoff pays both parts; the bench takes its flat share of the whole earning
		var expected_ren := 27 + 40
		var expected_xp := 15 + 12
		var bench_ok := true
		for id in resumed.benchAdmirals("sunward", "vex"): bench_ok = bench_ok and is_equal_approx(resumed.masteryXP(id), expected_xp * resumed.BENCH_SHARE)
		if resumed.META.renown != expected_ren or resumed.masteryXP("vex") != expected_xp or not bench_ok:
			fails += 1; printerr("FAIL: incorrect victory payout " + str(choice))
		var paid: Dictionary = resumed.META.duplicate(true)
		resumed.act(choice[0], choice[1])
		resumed.persist_load()
		if resumed.SAVED_RUN != null or resumed.META.stats.wins != 1 or resumed.META.renown != paid.renown or resumed.META.mastery != paid.mastery:
			fails += 1; printerr("FAIL: duplicate claim or reload changed victory")
		var backup := FileAccess.get_file_as_string(c.save_path + ".bak")
		if JSON.parse_string(backup).run.get("none") != true:
			fails += 1; printerr("FAIL: paid victory can replay from backup")
		var mixed: Dictionary = JSON.parse_string(checkpoint)
		mixed.meta = "corrupt"
		resumed.load_save_text(JSON.stringify(mixed), backup)
		if resumed.SAVED_RUN != null or resumed.META.stats.wins != 1:
			fails += 1; printerr("FAIL: pending checkpoint with paid recovery profile can replay")
	c.load_save_text(checkpoint)
	c.act("continueRun")
	c.act("rewardNext")
	if c.page.kind != "end" or c.page.data.run.carry.victoryReward != c.VICTORY_REWARD_ID:
		fails += 1; printerr("FAIL: headless simulator default did not finish")
	# Blocker 1: Sector 3 flagship finishBattle skips captain XP and promotions (and rank-up audio signal).
	var b3 = CampaignScript.new()
	b3.load_tables()
	b3.newRun("vex", "sunward")
	b3.RUN.sector = 3
	var b3_boss: Dictionary = b3.RUN.map.cols.back()[0]
	b3.RUN.pos = b3_boss.id
	b3.RUN.curNode = b3_boss.id
	var ship0: Dictionary = b3.RUN.fleet[0]
	var xp_before := float(ship0["cap"]["xp"])
	var rank_before := int(ship0["cap"]["rank"])
	var pend_before := int(ship0["cap"].get("pending", 0))
	var rankup_fired := [false]
	b3.fleet_results.connect(func(_lost, promoted): if promoted: rankup_fired[0] = true)
	b3.B = {"campaign": true, "finished": false, "round": 3, "cfg": {"kind": "boss", "node": b3_boss.id}, "units": [
		{"id": "p0", "side": "player", "ship": ship0, "hp": 100, "maxHp": 100, "dealt": 240, "kills": 3, "dead": false, "ev": 10}]}
	b3.finishBattle("win")
	if float(ship0["cap"]["xp"]) != xp_before or int(ship0["cap"]["rank"]) != rank_before or int(ship0["cap"].get("pending", 0)) != pend_before or rankup_fired[0]:
		fails += 1; printerr("FAIL: final Sector 3 boss win must not award captain XP or promotions")
	# Blocker 2: failed campaign victory save after Career arc settlement must not duplicate Chronicle or arc rewards on Continue.
	var StoryScript = preload("res://story/story.gd")
	var arc_c = CampaignScript.new()
	arc_c.load_tables()
	arc_c.arcs_on = true
	arc_c.persist_on = true
	var arc_save_path := "user://finale_arc_3733.json"
	var arc_career_path := "user://finale_career_3733.json"
	for stale in [arc_career_path, arc_career_path + ".bak"]:
		if FileAccess.file_exists(stale):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(stale))
	arc_c.save_path = arc_save_path
	var st1 = StoryScript.new()
	st1.career.save_path = arc_career_path
	st1.attach(arc_c, true)
	arc_c.newRun("vex", "sunward")
	arc_c.RUN.sector = 3
	arc_c.RUN.flags["arc_voidsworn_3"] = true
	arc_c.arcComplete("sunward")
	var expected_run_id: String = arc_c._run_identity(arc_c.RUN)
	var aboss: Dictionary = arc_c.RUN.map.cols.back()[0]
	arc_c.RUN.pos = aboss.id
	arc_c.RUN.curNode = aboss.id
	arc_c.rewardFlow({"cfg": {"kind": "boss", "node": aboss.id}, "kills": 1, "rounds": 3, "lost": [], "xp": []})
	arc_c.act("saveQuit")
	var arc_ckpt := FileAccess.get_file_as_string(arc_save_path)
	arc_c.act("continueRun")
	arc_c.save_path = arc_save_path.path_join("unwritable/save.json")
	arc_c.act("rewardNext", arc_c.VICTORY_REWARD_ID)
	if not arc_c.save_failure_open() or not FileAccess.file_exists(arc_career_path) \
			or st1.career.P["chronicle"].size() != 1 or int(st1.career.P["arc_rewards"].get("sunward", {}).get("count", 0)) != 1:
		fails += 1; printerr("FAIL: failed victory save fixture did not persist arc once on Career")
	st1.free()
	var arc_c2 = CampaignScript.new()
	arc_c2.load_tables()
	arc_c2.arcs_on = true
	arc_c2.persist_on = true
	arc_c2.save_path = arc_save_path
	var st2 = StoryScript.new()
	st2.career.save_path = arc_career_path
	st2.attach(arc_c2, true)
	if st2.career.P["chronicle"].size() != 1 \
			or str(st2.career.P["chronicle"][0].get("run_key", "")) != expected_run_id \
			or not (st2.career.P.get("arc_runs") is Dictionary and st2.career.P["arc_runs"].has(expected_run_id)) \
			or int(st2.career.P["arc_rewards"].get("sunward", {}).get("count", 0)) != 1:
		fails += 1; printerr("FAIL: reloaded Career profile missing persisted arc entry before retry")
	arc_c2.load_save_text(arc_ckpt)
	arc_c2.act("continueRun")
	arc_c2.act("rewardNext", arc_c2.VICTORY_REWARD_ID)
	if arc_c2.page.kind != "end" or st2.career.P["chronicle"].size() != 1 \
			or str(st2.career.P["chronicle"][0].get("run_key", "")) != expected_run_id \
			or not (st2.career.P.get("arc_runs") is Dictionary and st2.career.P["arc_runs"].has(expected_run_id)) \
			or int(st2.career.P["arc_rewards"].get("sunward", {}).get("count", 0)) != 1:
		fails += 1; printerr("FAIL: replaying pending victory after failed save duplicated Chronicle or arc rewards (chron=%d count=%s)" % [
			st2.career.P["chronicle"].size(), str(st2.career.P["arc_rewards"].get("sunward", {}).get("count", 0))])
	st2.free()
	return fails

# Issue 4477 (shared with title_continue_test.gd and story_test.gd): the save text right after the Sector III boss dies.
static func finale_checkpoint() -> String:
	var c = CampaignScript.new()
	c.load_tables()
	c.fixed_clock = true
	c.newRun("vex", "sunward")
	c.RUN.sector = 3
	c.RUN.t0 = 4477.0
	var boss: Dictionary = c.RUN.map.cols.back()[0]
	c.RUN.pos = boss.id
	c.RUN.curNode = boss.id
	c.rewardFlow({"cfg": {"kind": "boss", "node": boss.id}, "kills": 0, "rounds": 4, "lost": [], "xp": []})
	c.act("saveQuit")
	return c.save_text()

# Every state one save file can be in. "" means no file.
static func slot_states() -> Dictionary:
	var finale := finale_checkpoint()
	var c = CampaignScript.new()
	c.load_tables()
	c.fixed_clock = true
	var profile: String = c.save_text()
	c.newRun("vex", "sunward")
	c.mapScreen()
	c.saveRun()
	var healthy: String = c.save_text()
	var broken: Dictionary = JSON.parse_string(healthy)
	broken.run.map = "damaged"
	c.load_save_text(finale)
	c.act("continueRun")
	c.act("rewardNext", c.VICTORY_REWARD_ID)
	var paid: String = c.save_text()
	var mixed: Dictionary = JSON.parse_string(finale)
	mixed.meta = "corrupt"
	return {"missing": "", "cut off": healthy.left(healthy.length() / 2), "profile only": profile, "map run": healthy, "unpaid finale": finale,
		"finale, damaged profile": JSON.stringify(mixed), "paid, no run": paid, "unloadable run": JSON.stringify(broken)}

static func put_slot(path: String, text: String) -> void:
	if text.is_empty():
		if FileAccess.file_exists(path): DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
		return
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()

func _reopen(c) -> void:   # the program closed and started again
	c.RUN = null; c.SAVED_RUN = null; c.modal_d = null; c._failed_save_snapshot = ""
	c.META = c.defaultMeta()
	c.persist_load()
	c.titleScreen()

# Bug A: a run that beat the last boss is paid once, whatever the player presses before claiming it.
func _finale_abandon_checks() -> int:
	var fails := 0
	var checkpoint := finale_checkpoint()
	var c = CampaignScript.new()
	c.load_tables()
	c.fixed_clock = true
	c.persist_on = true
	var path := "user://finale_abandon_4477.json"
	c.save_path = path
	var restart := func() -> void:
		c.rng.rnd_seed(4477)
		put_slot(path, checkpoint)
		put_slot(path + ".bak", "")
		_reopen(c)
	restart.call()
	c.act("newRunScreen")
	if c.modal_d == null or c.modal_d.kind != "victory" or not c.modal_d.data.get("finale", false):
		fails += 1; printerr("FAIL: New run must open the waiting victory, got %s" % str(c.modal_d.kind if c.modal_d != null else c.page.kind))
	if c.modal_d != null and c.modal_d.kind == "abandon": c.act("abandonRun")
	else: c.act("rewardNext", c.VICTORY_REWARD_ID)
	for when in ["claim", "reload"]:
		if c.SAVED_RUN != null or c.META.stats.wins != 1 or not c.META.stats.get("wonFacs", []).has("sunward") or c.META.renown != 67 or c.masteryXP("vex") != 27:
			fails += 1; printerr("FAIL: New run lost the won finale after the %s (wins %s, renown %s, XP %s)" % [when, c.META.stats.wins, c.META.renown, c.masteryXP("vex")])
		_reopen(c)
	restart.call()
	c.show_modal("abandon", {}, [["abandonRun", "", 1], ["closeModal", "", 1]])
	c.act("abandonRun")
	if c.SAVED_RUN == null or c.modal_d == null or c.modal_d.kind != "victory":
		fails += 1; printerr("FAIL: Abandon must refuse a won finale and open its payoff")
	# Try every step from every state those steps can reach, so no order of presses, however long, loses the win or pays it twice.
	var steps := ["newRunScreen", "abandonRun", "closeModal", "continueRun", "saveQuit", "rewardNext", "retrySave", "reload",
		"saveQuit, disk full", "rewardNext, disk full"]
	var seen := {}
	var queue := [[]]
	while not queue.is_empty():
		var line: Array = queue.pop_front()
		restart.call()
		for step in line: _finale_step(c, step)
		var wins := int(c.META.stats.wins)
		if wins > 1 or (wins != 1 and c.RUN == null and c.SAVED_RUN == null):
			fails += 1; printerr("FAIL: the won finale paid %d wins after %s" % [wins, str(line)]); break
		var state := hash([c.page.kind, c.modal_d.kind if c.modal_d != null else "", _run_and_meta(c._failed_save_snapshot), c.RUN, c.SAVED_RUN, c.META,
			_run_and_meta(FileAccess.get_file_as_string(path)), _run_and_meta(FileAccess.get_file_as_string(path + ".bak") if FileAccess.file_exists(path + ".bak") else "")])
		if seen.has(state): continue
		seen[state] = true
		if seen.size() > 300:
			fails += 1; printerr("FAIL: the finale search did not settle"); break
		for step in steps: queue.append(line + [step])
	print("finale abandon: %d states searched" % seen.size())
	return fails

func _run_and_meta(text: String) -> Array:   # a save without its event log, which grows on every press
	var d = JSON.parse_string(text) if text != "" else null
	return [d.run, d.meta] if d is Dictionary else []

func _finale_step(c, step: String) -> void:
	if step == "reload": _reopen(c); return
	if step == "retrySave" and not c.save_failure_open(): return   # neither button is on screen
	if step.begins_with("saveQuit") and c.RUN == null: return
	var path: String = c.save_path
	if step.ends_with("disk full"): c.save_path = path.path_join("unwritable/save.json")
	c.act(step.get_slice(",", 0))
	c.save_path = path

# Bug C: Continue is offered exactly when it can open something, for every pair of main file and backup.
func _slot_matrix_checks() -> int:
	var fails := 0
	var states := slot_states()
	var c = CampaignScript.new()
	c.load_tables()
	c.fixed_clock = true
	c.save_path = "user://slot_matrix_4477.json"
	for main_state in states:
		for backup_state in states:
			put_slot(c.save_path, states[main_state])
			put_slot(c.save_path + ".bak", states[backup_state])
			_reopen(c)
			var offered: bool = CampaignScript.has_saved_run(c.save_path)
			var opens: bool = c.SAVED_RUN != null or c._needs_run_recovery()
			c.act("continueRun")
			if offered != opens or offered != (c.page.kind != "title" or c.modal_d != null):
				fails += 1; printerr("FAIL: %s with backup %s: Continue offered %s but opens %s" % [main_state, backup_state, offered, opens])
	return fails
