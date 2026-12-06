# Issue 3000: three small playtest fixes from the Astra audit of Dec 5 (UX03, QA-06, QA-07), each through the real code:
#   godot --headless --path godot --script res://ui/test/playtest_fixes_3000_check.gd
#   A. UX03: on the sector map, Enter on a focused route row jumps to that route, not to the route picked before;
#   B. QA-06: the battle's problem report names a real version (project.godot application/config/version, not "dev")
#      and keeps the battle's seed when it is copied from the recovery menu after the battle halted;
#   C. QA-07: the title's playtest line reads the save the way the campaign loads it, so a damaged main save restored
#      from its .bak shows the backup's switch.
extends SceneTree
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")
const Campaign = preload("res://campaign/campaign.gd")
const CampaignUI = preload("res://ui/campaign/campaign_ui.gd")
const Map3D = preload("res://ui/campaign/map3d.gd")
const BATTLE = preload("res://scenes/battle/battle.tscn")
const API = preload("res://rules/battle_api.gd")

# the real sector map's Jump queue (fly_to while loading) without its 3D scene
class MapProbe extends Map3D:
	func _ready() -> void: pass
	func _process(_delta: float) -> void: pass

class FakeMain extends Node:
	func has_campaign() -> bool: return true

var fails := 0


func _initialize() -> void:
	run.call_deferred()


func check(ok: bool, message: String) -> void:
	print(("PASS  " if ok else "FAIL  ") + message)
	if not ok: fails += 1


func frames(n := 4) -> void:
	for i in n: await process_frame


func run() -> void:
	if not ProjectSettings.globalize_path("user://").replace("\\", "/").contains("/godot_checks/xdg/"):
		printerr("FAIL: refusing to write a campaign save outside the game check sandbox")
		quit(1)
		return
	root.size = Vector2i(1920, 1080)
	await _focused_route_enter()
	await _problem_report()
	_title_reads_backup()
	print("PLAYTEST_FIXES_3000 fails=%d" % fails)
	quit(1 if fails else 0)


func _key(code: int) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code; e.physical_keycode = code; e.pressed = pressed
		root.push_input(e); await process_frame


# A. UX03
func _focused_route_enter() -> void:
	var C = Campaign.new(); C.load_tables(); C.fixed_clock = true; C.teaching_tips = false; C.persist_on = false
	var ui = CampaignUI.new(); ui.use_3d_map = false; root.add_child(ui); ui.bind(C)
	await frames()
	C.act("newRunScreen"); await frames()
	C.act("startRun"); await frames()
	C.act("pickAspect", C.W["aspOffer"][0]); await frames(6)
	C.modal_d = null
	for edge in C.RUN["map"]["edges"]:   # a stop with two or more routes out (front_end_test.gd does the same)
		C.RUN["pos"] = edge[0]
		if C.availableNodes().size() >= 2: break
	C.mapScreen(); C.changed.emit(); await frames(6)
	check(ui._routes.size() >= 2, "A: the map offers at least two routes (%d)" % ui._routes.size())
	if ui._routes.size() < 2:
		ui.queue_free(); return
	var first := str(ui._routes[0]["id"])
	var other := str(ui._routes[1]["id"])
	ui.pick_route(first); await frames(3)
	var map = MapProbe.new()
	map.ui = ui
	root.add_child(map)
	map.loading = true   # fly_to queues the Jump and remembers the stop, so the check reads where it would go
	ui.map3d = map
	var row: Button = null
	for r in ui._rows:
		if r["id"] == other: row = r["btn"]
	check(row != null, "A: the second route has a row on the rail")
	if row != null:
		row.grab_focus(); await frames(2)
		check(root.gui_get_focus_owner() == row and ui.picked == first, "A: the second row has the keyboard while the first route is picked")
		await _key(KEY_ENTER); await frames(2)
		check(ui.picked == other, "A: Enter on the focused row picks that route (%s, wanted %s)" % [ui.picked, other])
		check(map._queued_jump and map._queued_id == other, "A: and the Jump goes to the focused route, not the old pick (%s, wanted %s)" % [map._queued_id, other])
		map.cancel_queued_jump()
		# Enter on the row of the route already picked still jumps to it
		await frames(3)
		for r in ui._rows:
			if r["id"] == other: r["btn"].grab_focus()
		await frames(2)
		await _key(KEY_ENTER); await frames(2)
		check(map._queued_jump and map._queued_id == other, "A: Enter on the picked route's own row jumps to it (%s)" % map._queued_id)
		map.cancel_queued_jump()
	ui.map3d = null
	map.queue_free(); ui.queue_free(); await frames(2)


# B. QA-06
func _problem_report() -> void:
	var version := str(ProjectSettings.get_setting("application/config/version", ""))
	check(version != "" and version != "dev", "B: project.godot names a version (%s)" % version)
	var b = BATTLE.instantiate()
	b.external = true
	b.in_campaign = true
	b.args["quality"] = "low"
	root.add_child(b)
	b.set_process(false)
	var api := API.new()
	var error := api.load_rules()
	check(error == "", "B: the battle rules load (%s)" % error)
	if error != "":
		b.free(); return
	api.new_battle_scenario("s1", 3000)
	var want = api.world_info().get("seed")
	check(want != null, "B: the test battle has a seed (%s)" % str(want))
	# the rules halt while the battle is set up: the real recovery path (begin_with, _stop_before_battle, _show_recovery)
	api.phase = "halted"
	api.halted = "issue 3000 test halt"
	b.begin_with(api)
	await frames(2)
	check(b._rules_halt_shown, "B: the battle shows its recovery menu")
	var rep: Dictionary = b.problem_report()
	check(rep.get("version") == version, "B: the report names the game's version (%s)" % str(rep.get("version")))
	check(rep.get("seed") != null and rep.get("seed") == want, "B: the report copied from the recovery menu keeps the seed (%s, wanted %s)" % [str(rep.get("seed")), str(want)])
	b.free()


# C. QA-07
func _title_reads_backup() -> void:
	var c = Campaign.new(); c.load_tables(); c.persist_on = false; c.fixed_clock = true
	c.META["opts"]["playtestAll"] = false
	var path: String = Campaign.SAVE_PATH
	_write(path + ".bak", c.save_text())
	_write(path, "{ damaged")
	var recovery := {}
	var d: Dictionary = Campaign._read_save(path, recovery)
	check(recovery.get("used_backup", false), "C: the campaign loader restores the damaged save from its backup")
	check(d.get("meta") is Dictionary and d["meta"]["opts"].get("playtestAll") == false, "C: the backup has the playtest switch off")
	var m := FakeMain.new(); root.add_child(m)
	var t = load("res://main/title.gd").new(); t.main = m
	check(t._playtest_on() == false, "C: the title reads the backup's switch, as the campaign will (%s)" % str(t._playtest_on()))
	# an unharmed main save still wins over its backup
	c.META["opts"]["playtestAll"] = true
	_write(path, c.save_text())
	check(t._playtest_on() == true, "C: a sound main save still wins over its backup")
	t.free(); m.free()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path + ".bak"))


func _write(path: String, text: String) -> void:
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()
