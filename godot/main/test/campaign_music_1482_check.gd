extends SceneTree
# Issue 1482 (independent game audit Nov 21, F-12 part 2): the campaign's music follows the sector, not only the page kind.
#   a run resumed during post-boss rewards (the map page, old sector) gets the new sector's map track when the sector
#   moves on, though the page kind stays "map";
#   a Hunter fight at a service stop comes back to the stop's page with the map track, not silence;
#   the title page plays the title music, and the battle briefing keeps whatever plays.
# The real campaign_host.gd page handler and battle return, with a stub campaign, main and music player.

const GUARD := preload("res://tools/ci/check_guard.gd")
const HOST := preload("res://main/campaign_host.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")

class SfxStub extends Node:
	var calls: Array = []
	func play(cue: String) -> void: calls.append(cue)

class Music extends RefCounted:
	var calls: Array = []
	func play_map(sector := 1) -> void: calls.append("map:%d" % sector)
	func play_title() -> void: calls.append("title")

class FullMusic extends RefCounted:
	var calls: Array = []
	func play_map(sector := 1) -> void: calls.append("map:%d" % sector)
	func play_yard(sector := 0) -> void: calls.append("yard:%d" % sector)
	func play_end() -> void: calls.append("end")
	func play_title() -> void: calls.append("title")

class Main extends Node:
	var args := {}
	var music = Music.new()
	func play_api(_a, _po) -> Dictionary:
		await get_tree().process_frame
		calls_in_battle.append("battle")
		return {"result": "win", "errors": []}
	var calls_in_battle: Array = []

class Camp extends RefCounted:
	signal changed
	var page := {"kind": "none"}
	var RUN = null
	var modal_d = null
	var pending_battle := {}
	func set_teaching_tips(_on) -> void: pass
	func can_retreat() -> bool: return true
	func finish_battle(_res, _b) -> void: changed.emit()

class Api extends RefCounted:
	var round_saves := false
	func battle_state() -> Dictionary: return {}

var failures := 0


func _init() -> void:
	GUARD.arm(self, "campaign_music_1482_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)
	else:
		print("ok    ", message)


func _host() -> Array:
	var m := Main.new()
	root.add_child(m)
	var h = HOST.new()
	h.main = m
	h.C = Camp.new()
	h.C.changed.connect(h._on_changed)
	m.add_child(h)
	return [h, m]


func _run() -> void:
	# post-boss rewards resumed: the map page in sector 1, then the sector moves on with the page kind still "map"
	var hm := _host()
	var h = hm[0]
	var mus = hm[1].music
	h.C.RUN = {"sector": 1}
	h.C.page = {"kind": "map"}
	h._on_changed()
	h.C.RUN["sector"] = 2
	h._on_changed()
	_check(mus.calls == ["map:1", "map:2"], "resumed in post-boss rewards: the new sector's map track plays (calls %s)" % str(mus.calls))

	# a Hunter fight at a service stop: the stop's page before and after the battle
	hm = _host()
	h = hm[0]
	mus = hm[1].music
	h.C.RUN = {"sector": 2}
	h.C.page = {"kind": "shipyard"}
	h._on_changed()
	h.api_now = Api.new()
	await h._play_battle()
	_check(mus.calls == ["map:2", "map:2"] and hm[1].calls_in_battle == ["battle"],
		"after a Hunter fight at a service stop the stop plays its map track again (calls %s)" % str(mus.calls))

	# the title, and the battle briefing keeping the map track
	hm = _host()
	h = hm[0]
	mus = hm[1].music
	h.C.page = {"kind": "title"}
	h._on_changed()
	h.C.RUN = {"sector": 3}
	h.C.page = {"kind": "map"}
	h._on_changed()
	h.C.page = {"kind": "battle"}
	h._on_changed()
	_check(mus.calls == ["title", "map:3"], "title plays the title music; the briefing keeps the map track (calls %s)" % str(mus.calls))

	# issue 3525: end-to-end _on_changed dispatch for yard, drydock repair_stop modal, and run-end bed
	hm = _host()
	h = hm[0]
	var fmus := FullMusic.new()
	hm[1].music = fmus
	h.C.RUN = {"sector": 1}
	h.C.page = {"kind": "map"}
	h._on_changed()
	h.C.page = {"kind": "shipyard"}
	h._on_changed()
	h._on_changed() # repeated change on same yard page must not re-dispatch
	h.C.page = {"kind": "map"}
	h._on_changed()
	h.C.RUN = {"sector": 2}
	h.C.modal_d = {"kind": "repair_stop"}
	h._on_changed()
	h.C.modal_d = null
	h._on_changed()
	h.C.RUN = null
	h.C.page = {"kind": "end"}
	h._on_changed()
	h.C.page = {"kind": "title"}
	h._on_changed()
	_check(fmus.calls == ["map:1", "yard:1", "map:1", "yard:2", "map:2", "end", "title"],
		"campaign_host._on_changed dispatches yard, drydock modal, end, and title cleanly (calls %s)" % str(fmus.calls))

	await _test_rank_chime()

	print("campaign_music_1482_check: %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)


func _rewards_host(sfx: SfxStub) -> Array:
	var hm := _host()
	var h = hm[0]
	h.C.RUN = {"sector": 1, "reward": {"stage": "victory"}}
	h.C.page = {"kind": "battle"}
	h._on_changed()
	sfx.calls.clear()
	return hm


func _test_rank_chime() -> void:
	var prev_scale := Engine.time_scale
	var prev_sound: Node = Kit.sound
	var sfx := SfxStub.new()
	root.add_child(sfx)
	Kit.sound = sfx
	Engine.time_scale = 10.0   # 1.8s delay runs in 0.18s wall time while exercising real SceneTree timers

	# 1. Immediate rank-up without ship loss works cleanly (including pre-rewardFlow state where RUN.reward is unset)
	var hm := _host()
	var h = hm[0]
	h.C.RUN = {"sector": 1}
	h.C.page = {"kind": "battle"}
	sfx.calls.clear()
	h._on_fleet_results(false, true)
	_check(sfx.calls == ["ui_rank_up"],
		"immediate rank-up without ship loss plays ui_rank_up (calls %s)" % str(sfx.calls))

	# 2. Pause-aware delayed rank chime holds while paused and fires once unpaused on the same rewards screen
	hm = _host()
	h = hm[0]
	h.C.RUN = {"sector": 1}
	h.C.page = {"kind": "battle"}
	sfx.calls.clear()
	h._on_fleet_results(true, true)
	h.C.RUN["reward"] = {"stage": "victory"}
	h._on_changed()
	paused = true
	await create_timer(2.4, true).timeout
	await process_frame
	_check(sfx.calls == ["ui_ship_lost"],
		"delayed rank chime does not fire while tree is paused (calls %s)" % str(sfx.calls))
	paused = false
	await create_timer(2.2, false).timeout
	await process_frame
	_check(sfx.calls == ["ui_ship_lost", "ui_rank_up"],
		"delayed rank chime fires after unpausing while still on rewards (calls %s)" % str(sfx.calls))

	# 3a. Leaving rewards to map (same music key) before 1.8s cancels the delayed chime
	hm = _rewards_host(sfx)
	h = hm[0]
	h._on_fleet_results(true, true)
	h.C.RUN["reward"] = null
	h.C.page = {"kind": "map"}
	h._on_changed()
	await create_timer(2.2, false).timeout
	await process_frame
	_check(sfx.calls == ["ui_ship_lost"],
		"leaving rewards to map before 1.8s suppresses delayed rank chime (calls %s)" % str(sfx.calls))

	# 3b. Leaving rewards to title before 1.8s cancels the delayed chime
	hm = _rewards_host(sfx)
	h = hm[0]
	h._on_fleet_results(true, true)
	h.C.RUN = null
	h.C.page = {"kind": "title"}
	h._on_changed()
	await create_timer(2.2, false).timeout
	await process_frame
	_check(sfx.calls == ["ui_ship_lost"],
		"leaving rewards to title before 1.8s suppresses delayed rank chime (calls %s)" % str(sfx.calls))

	# 3c. Direct rewards-state guard blocks stale chime even if RUN.reward clears without _on_changed
	hm = _rewards_host(sfx)
	h = hm[0]
	h._on_fleet_results(true, true)
	h.C.RUN["reward"] = null
	await create_timer(2.2, false).timeout
	await process_frame
	_check(sfx.calls == ["ui_ship_lost"],
		"clearing RUN.reward without _on_changed still suppresses delayed rank chime (calls %s)" % str(sfx.calls))

	# 4a. Leaving rewards to map and entering a later rewards page invalidates the earlier pending timer
	hm = _rewards_host(sfx)
	h = hm[0]
	h._on_fleet_results(true, true)
	h.C.RUN["reward"] = null
	h.C.page = {"kind": "map"}
	h._on_changed()
	h.C.RUN["reward"] = {"stage": "victory"}
	h.C.page = {"kind": "battle"}
	h._on_changed()
	await create_timer(2.2, false).timeout
	await process_frame
	_check(sfx.calls == ["ui_ship_lost"],
		"returning to a later rewards page invalidates an earlier pending rank chime (calls %s)" % str(sfx.calls))

	# 4b. A second fleet_results transition invalidates an earlier pending delayed chime
	hm = _rewards_host(sfx)
	h = hm[0]
	h._on_fleet_results(true, true)
	h._on_fleet_results(true, false)
	await create_timer(2.2, false).timeout
	await process_frame
	_check(sfx.calls == ["ui_ship_lost", "ui_ship_lost"],
		"a newer fleet_results call invalidates an earlier pending delayed rank chime (calls %s)" % str(sfx.calls))

	# 4c. Two consecutive delayed rank-ups only fire the newest chime once
	hm = _rewards_host(sfx)
	h = hm[0]
	h._on_fleet_results(true, true)
	h._on_fleet_results(true, true)
	await create_timer(2.2, false).timeout
	await process_frame
	_check(sfx.calls == ["ui_ship_lost", "ui_ship_lost", "ui_rank_up"],
		"two consecutive delayed rank-ups fire ui_rank_up only once (calls %s)" % str(sfx.calls))

	# 4d. Starting a new battle (_on_battle) invalidates an earlier pending delayed chime
	hm = _rewards_host(sfx)
	h = hm[0]
	h.api_now = Api.new()
	h._on_fleet_results(true, true)
	h._on_battle()
	await create_timer(2.2, false).timeout
	await process_frame
	_check(sfx.calls == ["ui_ship_lost"],
		"starting a new battle invalidates an earlier pending delayed rank chime (calls %s)" % str(sfx.calls))

	# 4e. Teardown (_exit_tree) invalidates pending delayed and detached rank chimes
	hm = _rewards_host(sfx)
	h = hm[0]
	h._on_fleet_results(true, true)
	hm[1].remove_child(h)
	h._play_rank_up()
	hm[1].add_child(h)
	await create_timer(2.2, false).timeout
	await process_frame
	_check(sfx.calls == ["ui_ship_lost"],
		"teardown (_exit_tree) invalidates pending delayed and detached rank chimes (calls %s)" % str(sfx.calls))

	paused = false
	Engine.time_scale = prev_scale
	Kit.sound = prev_sound
	root.remove_child(sfx)
	sfx.free()
