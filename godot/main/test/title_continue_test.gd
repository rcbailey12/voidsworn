extends SceneTree

const Main := preload("res://main/main.gd")
const Campaign := preload("res://campaign/campaign.gd")
const API := preload("res://rules/battle_api.gd")

class TestMain extends Main:
	func _ready() -> void:
		pass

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
	_write(c.save_path, profile)
	_write(c.save_path + ".bak", profile)
	await _check_title(main, "New run", "profile-only save")
	main.new_run({"continue": true})
	_check(main.campaign == null and main.title != null, "a stale Continue returns to the title safely")
	for i in 3: await process_frame  # Let the title's deferred layout report finish before replacing it.
	var invalid: Dictionary = JSON.parse_string(profile)
	invalid["run"] = {"fleet": []}
	_write(c.save_path, JSON.stringify(invalid))
	await _check_title(main, "New run", "run rejected by the loader")
	c.titleScreen()
	c.act("newRunScreen")
	c.act("startRun")
	_check(c.page.get("kind") == "aspect", "the migration fixture reaches the aspect page")
	c.act("pickAspect", c.W["aspOffer"][0])   # the map fixture has finished flagship setup
	c.act("saveQuit")
	var old: Dictionary = JSON.parse_string(c.save_text())
	old["run"].erase("v")
	old["run"].erase("mapTrial")
	var old_text := JSON.stringify(old)
	_write(c.save_path + ".bak", old_text)
	await _check_title(main, "Continue run", "resumable backup after rejection")
	_write(c.save_path, old_text)
	await _check_title(main, "Continue run", "old resumable run")
	_check(FileAccess.get_file_as_string(c.save_path) == old_text, "opening the title leaves the old save bytes alone")
	(main.title.menu.get_child(0) as Button).pressed.emit()
	var resumed = main.campaign.C if main.campaign != null else null
	_check(resumed != null and resumed.page.get("kind") == "map" and resumed.RUN["v"] == 2
		and resumed.RUN["fleet"].size() == old["run"]["fleet"].size() and resumed.META["renown"] == 22,
		"the actual Continue button resumes the migrated fleet and profile")
	if main.campaign != null:
		main.campaign.free()
		main.campaign = null
	await _check_round_continue_undo(main, c)
	if main.campaign != null: main.campaign.free()
	main.free()
	if failures == 0: print("PASS: title offers Continue only for a resumable run, and loads an old run")
	quit(0 if failures == 0 else 1)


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
	await _check_title(main, "Continue run", "saved battle round")
	(main.title.menu.get_child(0) as Button).pressed.emit()
	var a := main.campaign.api_now as API if main.campaign != null else null
	if a == null or a.round_snap_round != source.round_snap_round:
		_check(false, "Continue restored the saved battle round")
		return
	_check_undo(a)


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
