extends SceneTree
# R466: use real host and HUD entry points, a missing file, and a controllable watchdog clock.
const BATTLE := preload("res://scenes/battle/battle.tscn")
const HOST := preload("res://main/campaign_host.gd")
const CAMPAIGN := preload("res://campaign/campaign.gd")
const API := preload("res://rules/battle_api.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const MISSING := "res://tools/ci/missing_tables_2341.json"
var failures := 0

class BrokenHost extends HOST:
	var bad_rules := false
	func _load_campaign_tables() -> String:
		return super._load_campaign_tables() if bad_rules else C.load_tables(MISSING)
	func _load_battle_rules(a: API) -> String:
		return a.load_rules(MISSING)


class SaveProbe extends CAMPAIGN:
	var writes := 0
	var outcomes := 0
	func persist_save(_meta_only: bool = false) -> void: writes += 1
	func finish_battle(_result: String, _battle = null) -> void: outcomes += 1


class RecoveryPlayer extends Node:
	func play_api(_api, _opts: Dictionary) -> Dictionary:
		return {"result": "recovery_quit"}


func check(ok: bool, why: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + why)
	if not ok: failures += 1


func _initialize() -> void:
	GUARD.arm(self, "release_recovery_check")
	_run.call_deferred()


func _run() -> void:
	for bad_rules in [false, true]:
		var host := BrokenHost.new()
		host.bad_rules = bad_rules
		root.add_child(host)
		# It must stop before reading the main node or opening campaign UI.
		host.start(null, {"continue": true})
		var report: Dictionary = await host.run_over
		check(report.get("result") == "load_error" and MISSING in report.get("message", "") and host.ui == null and host.C.RUN == null,
			("rules" if bad_rules else "campaign") + " table failure stops before Continue or a battle")
		host.queue_free()
	var b = BATTLE.instantiate()
	b.external = true
	b.in_campaign = true
	b.args["quality"] = "low"
	root.add_child(b)
	b.set_process(false)
	var api := API.new()
	var error := api.load_rules()
	if error != "":
		check(false, error)
		quit(1)
		return
	api.new_battle_scenario("s1")
	b.api = api
	b.last_progress = 10.0
	check(not b._watch_progress(1000.0) and b.last_progress == 1000.0, "idle player planning never times out")
	b.busy = true
	b.hud.show_menu("Pause", [["Close", "menu_close"]])
	check(not b._watch_progress(2000.0), "an open player menu is not a stall")
	b.hud.hide_menu()
	check(not b._watch_progress(2001.0) and b._watch_progress(2100.0), "stuck automatic playback stops for a player")
	var menu: Array = b.hud._last.get("show_menu", [])
	check(menu.size() >= 3 and menu[0] == "Battle stopped" and "last saved checkpoint" in menu[2], "the blocking HUD explains the safe exit")
	var results := []
	b.finished.connect(func(r): results.append(r.get("result")))
	b._on_action("halt_exit", null)
	check(results == ["recovery_quit"] and b.retiring, "the HUD exits without a battle outcome or a new save")
	b.free()
	var player := RecoveryPlayer.new()
	var host := HOST.new()
	var save := SaveProbe.new()
	host.main = player
	host.C = save
	host.api_now = api
	host.in_battle = true
	var handoff := []
	host.run_over.connect(func(r): handoff.append(r.get("result")))
	await host._play_battle()
	check(handoff == ["title"] and save.writes == 0 and save.outcomes == 0 and host.battles == 0,
		"the campaign host returns to title and never writes or settles a recovered battle")
	host.free()
	player.free()
	quit(1 if failures else 0)
