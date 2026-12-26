extends SceneTree
# Issue 2171: exercise Continue and the save on disk, including both copies after abandoning.
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
var failures := 0


class RecoveryUI extends CampaignUI:
	func _map() -> Control: return Control.new()


class EmptyPool extends Campaign:
	func modulePool() -> Array: return []


func check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok: failures += 1


func campaign(path: String):
	var c = Campaign.new()
	assert(c.load_tables() == "")
	c.save_path = path
	c.persist_on = true
	c.fixed_clock = true
	return c


func _init() -> void:
	_run.call_deferred()


func _press_button(host: Node, action: String) -> bool:
	for node in host.find_children("*", "Button", true, false):
		var button := node as Button
		if button.is_visible_in_tree() and not button.disabled and button.get_meta("press_act", "") == action:
			if action == "abandonRun": T3.hold_of(button).filled.emit()
			else: button.pressed.emit()
			return true
	return false


func _check_number_keys(c, screen: String) -> bool:
	var save_text := FileAccess.get_file_as_string(c.save_path)
	var checkpoint: Dictionary = c.SAVED_RUN.duplicate(true)
	for first in [KEY_0, KEY_KP_0]:
		for digit in range(10):
			var key := InputEventKey.new()
			key.keycode = first + digit
			key.physical_keycode = key.keycode
			key.pressed = true
			root.push_input(key)
			var release := key.duplicate() as InputEventKey
			release.pressed = false
			root.push_input(release)
			await process_frame
			if c.SAVED_RUN != checkpoint or FileAccess.get_file_as_string(c.save_path) != save_text:
				check(false, "%s changed the save on %s" % [OS.get_keycode_string(key.keycode), screen])
				return false
	check(true, "all number row and keypad digits leave the save intact on %s" % screen)
	return true


func _map_save_failure(c) -> void:
	var ui := RecoveryUI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(c)
	var path: String = c.save_path
	var blocked := path.path_join("no_such_folder/save.json")
	c.RUN["credits"] += 17
	var credits = c.RUN["credits"]
	c.save_path = blocked
	c.saveRun()
	c.act("saveQuit")
	for i in 3: await process_frame
	check(not c.last_save_ok and c.page["kind"] == "map" and c.RUN != null and c.save_failure_open(),
		"Save and quit after a missed autosave keeps the live map and offers recovery")
	c.act("title")
	c.save_path = path
	var previous := FileAccess.get_file_as_string(path)
	c.persist_save()
	check(not c.last_save_ok and FileAccess.get_file_as_string(path) == previous,
		"an incidental autosave cannot bypass the decision")
	c.save_path = blocked
	check(_press_button(ui.modal_box, "retrySave") and c.save_failure_open() and c.RUN["credits"] == credits,
		"Title and another failed retry cannot lose the live run")
	c.save_path = path
	check(_press_button(ui.modal_box, "retrySave") and c.last_save_ok and c.page["kind"] == "title",
		"a successful Retry save finishes Save and quit")
	var saved := FileAccess.get_file_as_string(path)
	c.persist_load()
	c.act("continueRun")
	check(c.RUN["credits"] == credits, "Continue restores the retried checkpoint")
	c.RUN["credits"] += 31
	c.save_path = blocked
	c.act("saveQuit")
	for i in 3: await process_frame
	c.save_path = path
	check(_press_button(ui.modal_box, "quitWithoutSaving") and c.page["kind"] == "title"
		and c.SAVED_RUN["credits"] == credits and FileAccess.get_file_as_string(path) == saved,
		"explicit Quit without saving keeps only the last durable checkpoint")
	ui.queue_free()
	await process_frame


func _reward_recovery() -> void:
	var c = Campaign.new()
	assert(c.load_tables() == "")
	c.newRun("vex", "sunward")
	c.mapScreen()
	c.RUN["reward"] = {"kind": "battle", "rw": {"k": "mod"}, "stage": "victory",
		"wrecks": [null, {"name": "Derelict", "yield": {"cred": 19, "mod": "prow"}}], "relics": [], "prizes": []}
	c.saveRun()
	var parked: String = c.save_text()
	c.load_save_text(parked)
	c.act("continueRun")
	check(c.RUN["reward"]["stage"] == "salvage" and c.RUN["reward"]["wrecks"].size() == 1,
		"Continue derives salvage from the surviving wreck")
	# Issue 4049 Package 2A: a surviving wreck with only scrap left is collected on Continue instead of waiting on a choice
	var cash = Campaign.new()
	assert(cash.load_tables() == "")
	var data = JSON.parse_string(parked)
	data["run"]["reward"]["wrecks"] = [null, {"name": "Derelict", "yield": {"cred": 19}}]
	cash.load_save_text(JSON.stringify(data))
	var cash_credits := float(cash.SAVED_RUN["credits"])
	cash.act("continueRun")
	check(cash.RUN["reward"]["stage"] == "victory" and cash.RUN["reward"]["wrecks"].is_empty() and float(cash.RUN["credits"]) == cash_credits + 19.0,
		"Continue collects a scrap-only surviving wreck once")
	var credits = c.RUN["credits"]
	c.act("takeSalvage", "0:cred")
	check(c.RUN["credits"] == credits + 19 and c.RUN["reward"]["stage"] == "pick",
		"the recovered wreck pays out and advances")
	c.RUN["reward"]["modOffer"] = []
	c.RUN["reward"]["relics"] = [c.RELICS.keys()[0]]
	c.saveRun()
	var empty: String = c.save_text()
	c.load_save_text(empty)
	c.act("continueRun")
	var offer: Array = c.modal_d["data"]["opts"].duplicate()
	check(c.modal_d["kind"] == "mod" and not offer.is_empty() and c.SAVED_RUN["reward"]["modOffer"] == offer,
		"an empty refit offer regenerates and is checkpointed")
	c.load_save_text(c.save_text())
	c.act("continueRun")
	check(c.modal_d["data"]["opts"] == offer, "Continue keeps the regenerated offer")
	var exhausted := EmptyPool.new()
	assert(exhausted.load_tables() == "")
	exhausted.load_save_text(empty)
	exhausted.act("continueRun")
	check(exhausted.modal_d["kind"] == "relic" and exhausted.SAVED_RUN["reward"]["stage"] == "relic",
		"no eligible refits advances to the saved relic choice")
	c.load_save_text(empty)
	c.SAVED_RUN["reward"]["kind"] = "mod"
	c.SAVED_RUN["reward"].erase("rw")
	c.act("continueRun")
	check(c.modal_d["kind"] == "mod" and not c.modal_d["acts"].is_empty(),
		"a recovered pick identified only by kind still offers refits")


func _run() -> void:
	_reward_recovery()
	var path := "user://recovery_2171_%d.json" % OS.get_process_id()
	var c = campaign(path)
	c.ACT_newRunScreen()
	c.act("startRun")
	var offer: Array = c.W["aspOffer"].duplicate()
	var d = campaign(path)
	d.persist_load()
	d.titleScreen()
	d.act("continueRun")
	check(d.page.get("kind") == "aspect" and d.W.get("aspOffer") == offer,
		"Continue before the aspect pick shows the same offer, not the map")
	if d.page.get("kind") == "aspect":
		d.act("pickAspect", offer[0])
		check(d.modal_d is Dictionary and d.modal_d.get("kind") == "intro",
			"the resumed pick opens the intro that triggers the rename")
		d.act("saveQuit")
		d.act("continueRun")
		check(d.page.get("kind") == "map" and not d.modal_d is Dictionary, "a completed pick resumes on the map")
		await _map_save_failure(d)

	c.act("pickAspect", offer[0])
	c.RUN["stats"]["battles"] = 2
	c.saveRun()
	c.titleScreen()
	c.act("abandonRun")
	check(c.SAVED_RUN != null and Campaign.has_saved_run(path), "Abandon without the confirmation does nothing")
	if c.SAVED_RUN == null:
		quit(1)
		return
	var ui := CampaignUI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(c)
	for i in 3: await process_frame
	if not await _check_number_keys(c, "the campaign title"):
		quit(1)
		return
	var opened := _press_button(ui, "newRunScreen")
	check(opened and c.modal_d is Dictionary and c.modal_d.get("kind") == "abandon",
		"New run opens the Abandon confirmation without replacing the save")
	for i in 3: await process_frame
	if not await _check_number_keys(c, "the Abandon confirmation"):
		quit(1)
		return
	var before: Dictionary = c.META.duplicate(true)
	var save: String = c.save_path
	c.save_path = save.path_join("no_such_folder/save.json")
	c.act("abandonRun")
	check(c.SAVED_RUN != null and c.META == before and c.modal_d is Dictionary and c.modal_d.get("kind") == "abandon",
		"a failed abandon write keeps the checkpoint, the confirmation and the unchanged profile")
	c.save_path = save
	for i in 3: await process_frame
	check(_press_button(ui.modal_box, "abandonRun"), "the explicit Abandon button is available")
	check(c.SAVED_RUN == null and c.page.get("kind") == "end" and c.META["renown"] == before["renown"] + 4,
		"a successful abandon clears the run and pays its earned renown once")
	check(not Campaign.has_saved_run(path), "confirming Abandon clears the primary save")
	ui.queue_free()
	var backup = campaign(path + ".bak")
	backup.persist_load()
	check(backup.SAVED_RUN == null and backup.META["renown"] == c.META["renown"],
		"backup recovery cannot resurrect the abandoned checkpoint or lose its earnings")

	var broken = campaign(path)
	broken.newRun("vex", "sunward")
	var entry: Dictionary = JSON.parse_string(broken.save_text())
	entry["meta"]["renown"] = 37
	entry["run"]["fleet"] = []
	broken.load_save_text(JSON.stringify(entry))
	broken.titleScreen()
	broken.act("continueRun")
	check(broken.modal_d is Dictionary and broken.modal_d.get("kind") == "brokenRun",
		"Continue on an unusable run opens the recovery confirmation")
	if broken.modal_d is Dictionary and broken.modal_d.get("kind") == "brokenRun":
		var stats: Dictionary = broken.META["stats"].duplicate(true)
		broken.act("discardBrokenRun")
		var fresh = campaign(path)
		fresh.persist_load()
		check(fresh.SAVED_RUN == null and not Campaign.has_saved_run(path) and fresh.META["renown"] == 37
			and fresh.META["stats"] == stats, "discard clears only the broken run and keeps profile progress")
		check(broken.page.get("kind") == "admiral", "discard returns to new-run setup without a debrief")

	var recovery_path := "user://recovery_2171_backup_%d.json" % OS.get_process_id()
	entry["run"] = "damaged checkpoint"
	entry["meta"]["renown"] = 53
	entry["meta"]["stats"]["wins"] = 8
	var primary_write := FileAccess.open(recovery_path, FileAccess.WRITE)
	var backup_write := FileAccess.open(recovery_path + ".bak", FileAccess.WRITE)
	assert(primary_write != null and backup_write != null)
	primary_write.store_string("{")
	backup_write.store_string(JSON.stringify(entry))
	primary_write.close()
	backup_write.close()

	var recovered = campaign(recovery_path)
	recovered.persist_load()
	recovered.titleScreen()
	check(Campaign.has_saved_run(recovery_path), "the damaged save offers Continue for recovery")
	recovered.act("continueRun")
	check(recovered.modal_d is Dictionary and recovered.modal_d.get("kind") == "brokenRun",
		"an unreadable primary and broken backup run offer Discard")
	check(recovered.META["renown"] == 53 and recovered.META["stats"]["wins"] == 8,
		"recovery loads the backup profile even though its run is broken")
	recovered.act("discardBrokenRun")
	for suffix in ["", ".bak"]:
		var copy: String = recovery_path + suffix
		var reloaded = campaign(copy)
		# Read each file on its own so fallback cannot hide a bad write to either copy.
		reloaded.load_save_text(FileAccess.get_file_as_string(copy))
		check(reloaded.SAVED_RUN == null and not Campaign.has_saved_run(copy) and reloaded.META["renown"] == 53
			and reloaded.META["stats"]["wins"] == 8,
			"Discard keeps the recovered profile in the " + ("primary" if suffix.is_empty() else "backup"))
	quit(0 if failures == 0 else 1)
