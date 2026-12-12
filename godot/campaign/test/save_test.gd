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
	C.newRun("vex", "voidsworn")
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
	print("save: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(1 if fails > 0 else 0)
