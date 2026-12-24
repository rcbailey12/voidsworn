extends SceneTree

const Main := preload("res://main/main.gd")
const Title := preload("res://main/title.gd")
const Host := preload("res://main/campaign_host.gd")
const Campaign := preload("res://campaign/campaign.gd")
const API := preload("res://rules/battle_api.gd")
const SaveTest := preload("res://campaign/test/save_test.gd")

class TestMain extends Main:
	func _ready() -> void:
		pass

class CountingTitle extends Title:
	var reads := 0
	var summary := {}
	func _save_summary() -> Dictionary:
		reads += 1
		summary = super._save_summary()
		return summary

var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if not ProjectSettings.globalize_path("user://").replace("\\", "/").contains("/godot_checks/xdg/"):
		printerr("FAIL: refusing to write a campaign save outside the game check sandbox")
		quit(1)
		return
	var c := Campaign.new()
	var error := c.load_tables()
	if error != "":
		printerr("FAIL: ", error)
		quit(1)
		return
	c.persist_on = false
	c.fixed_clock = true
	c.seed_rng(1124)
	c.META["renown"] = 22
	var profile := c.save_text()
	root.size = Vector2i(1920, 1080)
	var main := TestMain.new()
	main.args["no-tips"] = true
	root.add_child(main)
	await _check_title_refresh(main, c.save_path, profile)
	_write(c.save_path, profile)
	_write(c.save_path + ".bak", profile)
	await _check_title(main, "New run", "profile-only save")
	await _check_key_list(main)
	await _check_title(main, "New run", "back from the key list")
	main.new_run({"continue": true})
	_check(main.campaign == null and main.title != null, "a stale Continue returns to the title safely")
	for i in 3: await process_frame  # Let the title's deferred layout report finish before replacing it.
	_check(main.title.menu.get_child(0).has_focus(), "a stale Continue restores menu focus after host teardown")
	var invalid: Dictionary = JSON.parse_string(profile)
	invalid["run"] = {"fleet": []}
	_write(c.save_path, JSON.stringify(invalid))
	await _check_title(main, "New run", "run rejected by the loader")
	await _check_paid_finale(main, c.save_path)
	_write(c.save_path, JSON.stringify(invalid))
	SaveTest.put_slot(c.save_path + ".bak", profile)
	c.titleScreen()
	c.act("newRunScreen")
	c.act("startRun")
	_check(c.page.get("kind") == "aspect", "the migration fixture reaches the aspect page")
	c.act("pickAspect", c.W["aspOffer"][0])   # the map fixture has finished flagship setup
	c.act("saveQuit")
	var old: Dictionary = JSON.parse_string(c.save_text())
	old["run"].erase("v")
	old["run"].erase("mapTrial")
	old["meta"]["opts"]["playtestAll"] = false
	var old_text := JSON.stringify(old)
	_write(c.save_path + ".bak", old_text)
	await _check_title(main, "Continue run", "resumable backup after rejection")
	var preview := main.title.menu.get_node_or_null("RunPreview") as Label
	_check(preview != null and preview.text.contains(c.FACTIONS[old.run.fac].n)
		and preview.text.contains("Sector I") and preview.text.contains("%d ship" % old.run.fleet.size()),
		"the backup preview uses the current faction name, sector and fleet")
	_check(main.title.playtest_lbl.text.begins_with("Playtest unlocks are off"), "Continue and Playtest use the same backup")
	_write(c.save_path, old_text)
	await _check_title(main, "Continue run", "old resumable run")
	_check(FileAccess.get_file_as_string(c.save_path) == old_text, "opening the title leaves the old save bytes alone")
	var empty_fleet: Dictionary = JSON.parse_string(old_text)
	empty_fleet["run"]["fleet"] = []
	_write(c.save_path, JSON.stringify(empty_fleet))
	await _check_title(main, "Continue run", "valid map with empty fleet still offers recovery")
	_check(not main.title.menu.has_node("RunPreview"), "valid map with empty fleet suppresses unplayable fleet preview")
	(main.title.menu.get_child(0) as Button).pressed.emit()
	var rec_c = main.campaign.C if main.campaign != null else null
	_check(rec_c != null and rec_c.modal_d is Dictionary and rec_c.modal_d.get("kind") == "brokenRun", "empty-fleet Continue still opens recovery")
	if main.campaign != null:
		main.campaign.free()
		main.campaign = null
	_write(c.save_path, old_text)
	await _check_title(main, "Continue run", "restored valid run before Continue")
	old["meta"]["renown"] = 23
	_write(c.save_path, JSON.stringify(old))
	(main.title.menu.get_child(0) as Button).pressed.emit()
	var resumed = main.campaign.C if main.campaign != null else null
	_check(resumed != null and resumed.page.get("kind") == "map" and resumed.RUN["v"] == 2
		and resumed.RUN["fleet"].size() == old["run"]["fleet"].size() and resumed.META["renown"] == 23,
		"the actual Continue button re-reads the latest profile and migrates the fleet")
	if main.campaign != null:
		var map = main.campaign.ui.map3d
		var deadline := Time.get_ticks_msec() + 30000
		while is_instance_valid(map) and map.loading and Time.get_ticks_msec() < deadline:
			await process_frame
		main.campaign.free()
		main.campaign = null
	await _check_round_continue_undo(main, c)
	if main.campaign != null: main.campaign.free()
	main.free()
	_check_rules_cache()
	if failures == 0: print("PASS: title save preview, Continue recovery and isolated campaign battle rules")
	quit(0 if failures == 0 else 1)


# Issue 4477: the title follows the loader for every pair of main file and backup, a paid finale included.
func _check_paid_finale(main: TestMain, path: String) -> void:
	var states := SaveTest.slot_states()
	for main_state in states:
		for backup_state in states:
			SaveTest.put_slot(path, states[main_state])
			SaveTest.put_slot(path + ".bak", states[backup_state])
			var loader := Campaign.new()
			loader.load_tables()
			loader.persist_load()
			var opens: bool = loader.SAVED_RUN != null or loader._needs_run_recovery()
			_check(main.title._campaign_has_save(main.title._save_summary()) == opens and Host.has_save(path) == opens,
				"%s with backup %s: the title must offer Continue only when it opens something (%s)" % [main_state, backup_state, opens])
	SaveTest.put_slot(path, states["finale, damaged profile"])
	SaveTest.put_slot(path + ".bak", states["paid, no run"])
	await _check_title(main, "New run", "a finale its profile was already paid for")
	_check(not main.title.menu.has_node("RunPreview"), "a paid finale shows no run preview")
	SaveTest.put_slot(path, states["unpaid finale"])
	await _check_title(main, "Continue run", "an unpaid finale")


func _check_title_refresh(main: TestMain, path: String, profile: String) -> void:
	var title := CountingTitle.new()
	title.main = main
	main.add_child(title)
	for i in 3: await process_frame
	_check(title.reads == 1 and title.first_label == "New run" and title.playtest_lbl.text.begins_with("Playtest:"),
		"one resolution supplies both controls for an empty slot")
	_write(path, "{ damaged")
	title._rebuild()
	for i in 3: await process_frame
	_check(title.reads == 2 and title.summary["brokenRun"] and not title.summary["has_run"]
		and title.first_label == "Continue run", "a corrupt slot offers broken run recovery on refresh")
	_check(not title.menu.has_node("RunPreview"), "recovery never advertises a playable fleet")
	var backup: Dictionary = JSON.parse_string(profile)
	backup["meta"]["opts"]["playtestAll"] = false
	_write(path + ".bak", JSON.stringify(backup))
	title._rebuild()
	for i in 3: await process_frame
	_check(title.reads == 3 and title.summary["used_backup"] and title.first_label == "New run"
		and title.playtest_lbl.text.begins_with("Playtest unlocks are off"), "one refresh recovers the backup profile")
	backup["meta"]["opts"]["playtestAll"] = true
	_write(path, JSON.stringify(backup))
	_check(title._playtest_on() == true, "a standalone query sees a write immediately")
	title._rebuild()
	for i in 3: await process_frame
	_check(title.reads == 5 and not title.summary["used_backup"] and title.playtest_lbl.text.begins_with("Playtest:"),
		"a valid primary replaces the backup on the next build")
	title.free()


func _check_round_continue_undo(main: TestMain, c: Campaign) -> void:
	# Issue 2718: write a real round save, then start a new host through the title's Continue button.
	var source := API.new()
	var error := source.load_rules()
	if error != "":
		_check(false, "round save fixture could not load battle rules: " + error)
		return
	source.round_saves = true
	c.battle_mode = "external"
	c.battle_setup = func(run: Dictionary, cfg: Dictionary) -> Dictionary:
		source.new_battle(run, cfg)
		return source.R.B
	c.act("continueRun")
	if c.page.get("kind") != "map":
		_check(false, "the round save fixture reached the campaign map")
		return
	for id in c.availableNodes():
		if c.findNode(id).get("type") in ["battle", "elite", "boss"]:
			c.act("enterNode", id)
			break
	if not c.save_battle_round(source.take_round_snapshot()):
		_check(false, "the battle fixture produced a round save")
		return
	c.leave_battle_saved()
	_write(c.save_path, c.save_text())
	main.settings.merge({"reduce_motion": true, "reduce_flashing": true, "shake": 0.0}, true)
	await _check_title(main, "Continue run", "saved battle round")
	(main.title.menu.get_child(0) as Button).pressed.emit()
	var a := main.campaign.api_now as API if main.campaign != null else null
	if a == null or a.round_snap_round != source.round_snap_round:
		_check(false, "Continue restored the saved battle round")
		return
	_check_undo(a)
	var deadline := Time.get_ticks_msec() + 15000
	while main.battle == null and Time.get_ticks_msec() < deadline:
		await process_frame
	var b = main.battle
	_check(b != null and b.reduce_motion and b.reduce_flashing and b.gfx.reduce_motion
		and b.gfx.reduce_flashing and b.gfx.shake_scale == 0.0, "Campaign Continue applies comfort before the first battle frame")
	if b == null: return
	deadline = Time.get_ticks_msec() + 60000
	while b.round_saved == 0 and Time.get_ticks_msec() < deadline:
		await process_frame
	_check(b.round_status_cb.is_valid() and b.round_saved == source.round_snap_round,
		"campaign round start reached the ordered writer")
	b._open_menu()
	_check(b.round_on_disk == b.round_saved and b.round_on_disk > 0 and main.campaign.C.durable_round() == b.round_on_disk,
		"the menu verifies the durable round before promising Save and quit")


# Issue 3892 + #1454 KEY-1: Settings' Key bindings box opens the real Key bindings rebinding drawer over Settings.
func _check_key_list(main: TestMain) -> void:
	main.title._settings()
	for i in 4: await process_frame
	var keys: Button = null
	if main.title.settings_panel != null:
		for c in main.title.settings_panel.find_children("*", "Button", true, false):
			if c.get_meta("setting_key", "") == "key_bindings": keys = c
	_check(keys != null and keys.text == "Configure", "Settings has the Configure key bindings box")
	if keys == null: return
	keys.pressed.emit()
	for i in 5: await process_frame
	var drawer = main.title.key_bindings_drawer
	_check(drawer != null and is_instance_valid(drawer) and main.campaign == null,
		"Configure opens the Key bindings rebinding drawer over Settings")
	if drawer != null and is_instance_valid(drawer):
		main.title._close_key_bindings()
		for i in 3: await process_frame
	main.title._close_settings()
	for i in 3: await process_frame

func _check_undo(a: API) -> void:
	for u: Dictionary in a.view()["units"]:
		if u["side"] != "player" or u["dead"] or u["activated"] or u["squadron"]: continue
		var id: String = u["id"]
		for step: Dictionary in a.reach(id):
			# Take a one-hex step that leaves movement, so the activation stays open.
			if step.path.size() != 1 or step.cost >= u["mp"] or (step.q == u["q"] and step.r == u["r"]): continue
			var ship: Dictionary = a.unit(id)
			var before := [ship["q"], ship["r"], ship["facing"], ship["mp"]]
			_check(not a.can_undo(id) and not a.undo(id), "Continue starts with no Undo history")
			if not a.move(id, step):
				_check(false, "the ship can take a legal step after Continue")
				return
			_check(a.can_undo(id), "a move after Continue can be undone")
			if not a.undo(id):
				_check(false, "Undo takes back the move made after Continue")
				return
			var back: Dictionary = a.unit(id)
			_check([back["q"], back["r"], back["facing"], back["mp"]] == before, "Undo returns the ship to its saved state")
			_check(not a.can_undo(id) and not a.undo(id), "Undo cannot go back past the saved round")
			return
	_check(false, "the saved round has a ship with a legal short move")


func _check_title(main: TestMain, first: String, case_name: String) -> void:
	main.show_title()
	for i in 3: await process_frame
	var button := main.title.menu.get_child(0) as Button
	_check(button.text == first and button.has_focus(), "%s should show and focus %s, got %s" % [case_name, first, button.text])


func _check_rules_cache() -> void:
	var host := Host.new()
	var first := API.new()
	var second := API.new()
	var reference := API.new()
	if host._load_battle_rules(first) != "" or reference.load_rules() != "":
		_check(false, "load campaign and standalone rules")
		host.free()
		return
	var pristine: Dictionary = host._rules_cache._tables
	_check(not pristine.is_empty() and not is_same(first.R.TB, pristine), "first battle owns a private table copy")
	for api: API in [reference, first]:
		api.round_saves = true
		api.new_battle_scenario("s1")
	first.R.RAMP["vet"] = -1
	first.R.META["test"] = true
	first.R.UID = 9999
	first.R.rng.rnd_seed(3698)
	var error := host._load_battle_rules(second)
	_check(error == "" and is_same(pristine, host._rules_cache._tables), "second battle reuses the verified payload")
	if error == "":
		_check(second.R.B == null and second.R.RUN == null and second.R.UID == 1 and second.R.events.is_empty()
			and second.R.rng != first.R.rng and second.R.rng.rng_s == 0, "battle state, IDs and dice start fresh")
		_check(second.R.RAMP == reference.R.RAMP and not second.R.META.has("test")
			and not is_same(second.R.RAMP, pristine["RAMP"]), "nested tables and profile are private on a cache hit")
		second.round_saves = true
		second.new_battle_scenario("s1")
		_check(not reference.round_snap.is_empty() and first.round_snap == reference.round_snap
			and second.round_snap == reference.round_snap, "both battles match the standalone round snapshot byte for byte")
	_check_custom_rules(host._rules_cache)
	host.free()


func _check_custom_rules(cache: API.TableCache) -> void:
	var path := "user://rules_3698.json"
	var source := FileAccess.get_file_as_string(API.TABLES_PATH)
	var checksum: String = JSON.parse_string(source)["sha256"]
	var shipped: Dictionary = cache._tables
	_write(path, source)
	_check(API.new().load_rules(path, cache) == "" and not is_same(shipped, cache._tables),
		"a custom path needs its own verification")
	_write(path, source.replace(checksum, "0".repeat(checksum.length())))
	for i in 2:
		var invalid := API.new()
		var error := invalid.load_rules(path, cache)
		_check(error.begins_with("table checksum differs") and invalid.load_error == error
			and invalid.R.TB.is_empty() and cache._tables.is_empty(), "a same-size checksum failure is never cached")
	_write(path, "{ damaged")
	_check(API.new().load_rules(path, cache).begins_with("invalid JSON") and cache._tables.is_empty(),
		"unreadable table data stays uncached")
	_write(path, source)
	_check(API.new().load_rules(path, cache) == "" and not cache._tables.is_empty(), "repaired rules load immediately")


func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	_check(f != null, "could not write isolated fixture " + path)
	if f != null:
		f.store_string(text)
		f.close()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)
