extends SceneTree
# Issue 2171: real HUD, battle menu, profile, and hard-stop API; no 3D battle build needed.
const BATTLE := preload("res://scenes/battle/battle.tscn")
const MAIN := preload("res://main/main.gd")
const Teaching := preload("res://ui/campaign/campaign_tips.gd")
const API := preload("res://rules/battle_api.gd")
const THROWAWAY := preload("res://tools/throwaway_profile.gd")
var failures := 0


func check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok: failures += 1


func _init() -> void:
	_run.call_deferred()


func _run() -> void:
	var profile := ProjectSettings.globalize_path("user://").replace("\\", "/")
	if not profile.contains("/godot_checks/xdg/") and THROWAWAY.refusal("battle_recovery_2171_test.gd") != "":
		check(false, "run the battle settings check with an isolated Godot profile")
		quit(1)
		return
	Teaching.set_off(false)
	var b = BATTLE.instantiate()
	b.external = true
	b.args["quality"] = "low"
	root.add_child(b)
	b.set_process(false)
	var main := MAIN.new()
	main._settings_to_battle(b)
	var observed := []
	b.option_changed.connect(func(key, value):
		if key == "tips":
			main._settings_to_battle(b)
			observed.append(b.tips_off == not value))
	b._toggle_opt("tips")
	check(observed == [true] and b.tips_off and Teaching.is_off(), "turning tips off survives a host settings sync")
	b._toggle_opt("tips")
	check(observed == [true, true] and not b.tips_off and not Teaching.is_off(), "turning tips on survives a host settings sync")
	b.args["no-tips"] = true
	b._sync_teaching_switch()
	b._save_opts()
	check(b.tips_off and not Teaching.is_off(), "a capture override never becomes the player's preference")
	b.args.erase("no-tips")

	var api := API.new()
	check(api.load_rules() == "", "battle rules load")
	api.new_battle_scenario("s1")
	api.hard_stop = true
	b.api = api
	api.R.np("2171 check reason")
	api.view()
	check(api.phase == "halted", "the real rules API entered its hard stop")
	b._runner()
	b._runner()
	var menu: Array = b.hud._last.get("show_menu", [])
	check(menu.size() >= 3 and menu[0] == "Battle stopped" and "2171 check reason" in menu[2],
		"the halt has a blocking message with the reason")
	check(b.errors.size() == 1 and "2171 check reason" in b.errors[0] and not b.busy,
		"the halt is reported once and the runner stops")
	b.free()
	_silent_halt(api)
	# Issue 2161 follow-up: release builds halt too, and a table checksum error halts the next battle with its reason
	# instead of playing on half-loaded tables.
	check(API.new().hard_stop, "the hard stop is on by default, release builds included")
	var tj: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	tj["sha256"] = "0".repeat(64)
	var bad_path := "user://tables_bad_checksum_%d.json" % OS.get_process_id()
	var bf := FileAccess.open(bad_path, FileAccess.WRITE)
	bf.store_string(JSON.stringify(tj))
	bf.close()
	var bad := API.new()
	var load_err: String = bad.load_rules(bad_path)
	check("checksum" in load_err, "a tampered tables file is refused (%s)" % load_err.left(60))
	bad.new_battle_scenario("s1")
	check(bad.phase == "halted" and "rules tables are broken" in bad.halted and "checksum" in bad.halted,
		"a battle after a failed table load halts with the reason (%s)" % bad.halted.left(80))
	bad.new_battle({}, {"fac": "sunward"})
	check(bad.phase == "halted" and "checksum" in bad.halted, "a campaign battle after a failed table load halts too")
	check(bad.restore_round(PackedByteArray(), 0, "") != "" and bad.phase == "halted", "a round restore after a failed table load halts too")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(bad_path))
	main.free()
	quit(0 if failures == 0 else 1)


func _silent_halt(api: API) -> void:
	var b = BATTLE.instantiate()
	b.external = true
	b.args["quality"] = "low"
	root.add_child(b)
	b.set_process(false)
	b.api = api
	api.round_saves = true
	api.new_battle_scenario("s1")
	var id: String = api.R.caps("player")[0]["id"]
	var writes := []
	b.round_save_cb = func() -> bool:
		writes.append(api.take_round_snapshot())
		return true
	check(api.round_snap_round == 1 and not api.take_round_snapshot().is_empty(), "a round save is waiting")
	# Inject after a real order, inside the rules call. No VM diagnostic is involved.
	var count := API._errors().count()
	api.R.hook_cb = func(kind: String, ship: Variant) -> void:
		if kind == "order": ship["shp"] = INF
	api.order(id, "brace")
	api.R.hook_cb = null
	check(api.phase == "halted" and "shp" in api.halted and API._errors().count() == count,
		"the order halts on a bad shield pool without a VM diagnostic")
	b._runner()
	b._runner()
	var menu: Array = b.hud._last.get("show_menu", [])
	check(menu.size() >= 3 and menu[0] == "Battle stopped" and api.halted in menu[2]
			and b.errors.size() == 1 and api.halted in b.errors[0] and not b.busy,
		"the silent fault shows the blocking menu once with the ship and reason")
	b._submit_round_snapshot(true)
	check(writes.is_empty() and api.take_round_snapshot().is_empty() and not b._can_act(),
		"the stopped battle blocks input and even a forced save submission")
	b.free()
