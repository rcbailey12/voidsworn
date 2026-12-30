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

	# 4c. Two staggered delayed rank-ups: silence at the old deadline, then one chime at the new deadline
	Engine.time_scale = 3.0
	hm = _rewards_host(sfx)
	h = hm[0]
	h._on_fleet_results(true, true)
	await create_timer(1.2, false).timeout
	_check(sfx.calls == ["ui_ship_lost"],
		"staggered rank-up: first timer has not fired before its 1.8s deadline (calls %s)" % str(sfx.calls))
	h._on_fleet_results(true, true)
	await create_timer(0.9, false).timeout
	await process_frame
	_check(sfx.calls == ["ui_ship_lost", "ui_ship_lost"],
		"staggered rank-up: stale timer stays silent past its old deadline (calls %s)" % str(sfx.calls))
	await create_timer(1.2, false).timeout
	await process_frame
	_check(sfx.calls == ["ui_ship_lost", "ui_ship_lost", "ui_rank_up"],
		"staggered rank-up: replacement timer fires ui_rank_up once at its new deadline (calls %s)" % str(sfx.calls))
	Engine.time_scale = 10.0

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

	# 5. Tier 2 differential property test (RULEBOOK 2.10): seeded generated action sequences vs reference model
	_test_rank_chime_differential(sfx)
	await process_frame

	# 6. Tier 2 seeded real-timer sequences combining pause, staggered replacement, navigation, battle and teardown
	await _test_rank_chime_real_sequences(sfx)

	paused = false
	Engine.time_scale = prev_scale
	Kit.sound = prev_sound
	root.remove_child(sfx)
	sfx.free()


func _test_rank_chime_differential(sfx: SfxStub) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 515202
	var total_steps: int = 0
	var total_stale_fires: int = 0
	var total_valid_fires: int = 0
	var diff_failures: int = 0

	for seq in range(100):
		var hm: Array = _host()
		var h = hm[0]
		var m: Node = hm[1]
		h.api_now = Api.new()
		h.C.RUN = {"sector": 1, "reward": {"stage": "victory"}}
		h.C.page = {"kind": "battle"}
		h._on_changed()
		sfx.calls.clear()

		# Independent behavioral reference model (tracks lifecycle validity of each scheduled delayed chime)
		var m_in_tree: bool = true
		var m_paused: bool = false
		var m_in_battle: bool = false
		var m_has_run: bool = true
		var m_has_reward: bool = true
		var m_page: String = "battle"
		var pending: Array = []   # Array of {"token": int, "alive": bool}
		paused = false

		for step in range(25):
			total_steps += 1
			sfx.calls.clear()
			var want: Array = []
			var op: int = rng.randi_range(0, 11)
			var on_rew: bool = m_page == "battle" and m_has_run and m_has_reward

			if op == 0 or op == 1:
				var lost: bool = op == 0 or rng.randi_range(0, 1) == 1
				var ranked: bool = op == 0 or rng.randi_range(0, 1) == 1
				for entry in pending:
					(entry as Dictionary)["alive"] = false
				h._on_fleet_results(lost, ranked)
				if lost:
					want.append("ui_ship_lost")
				if ranked:
					if lost:
						if m_in_tree:
							pending.append({"token": int(h._rank_chime_gen), "alive": true})
					elif m_in_tree:
						want.append("ui_rank_up")
			elif op == 2 or op == 3:
				if not pending.is_empty():
					var idx: int = pending.size() - 1
					if op == 2:
						for i in range(pending.size()):
							if not bool((pending[i] as Dictionary)["alive"]):
								idx = i
								break
					var picked: Dictionary = pending[idx]
					pending.remove_at(idx)
					var token: int = int(picked["token"])
					var alive: bool = bool(picked["alive"])
					h._play_rank_up(token)
					if alive:
						total_valid_fires += 1
					else:
						total_stale_fires += 1
					if alive and m_in_tree and not m_paused and on_rew:
						want.append("ui_rank_up")
			elif op == 4:
				m_paused = not m_paused
				paused = m_paused
			elif op == 5:
				# Same-sector rewards <-> map transition (music_key stays "map:1")
				if on_rew:
					m_page = "map"
					m_has_reward = false
					h.C.RUN = {"sector": 1, "reward": null}
					h.C.page = {"kind": "map"}
					h._on_changed()
					for entry in pending:
						(entry as Dictionary)["alive"] = false
				else:
					m_has_run = true
					m_has_reward = true
					m_page = "battle"
					h.C.RUN = {"sector": 1, "reward": {"stage": "victory"}}
					h.C.page = {"kind": "battle"}
					h._on_changed()
			elif op == 6:
				var dest: int = rng.randi_range(0, 2)
				if dest == 0:
					m_has_run = true
					m_has_reward = false
					m_page = "shipyard"
					h.C.RUN = {"sector": 1, "reward": null}
					h.C.page = {"kind": "shipyard"}
					h._on_changed()
					for entry in pending:
						(entry as Dictionary)["alive"] = false
				elif dest == 1:
					m_has_run = false
					m_has_reward = false
					m_page = "title"
					h.C.RUN = null
					h.C.page = {"kind": "title"}
					h._on_changed()
					for entry in pending:
						(entry as Dictionary)["alive"] = false
				else:
					if on_rew:
						h.C.RUN["reward"] = {"stage": "promo"}
						h._on_changed()
					else:
						m_has_run = true
						m_has_reward = false
						m_page = "battle"
						h.C.RUN = {"sector": 1}
						h.C.page = {"kind": "battle"}
						h._on_changed()
						for entry in pending:
							(entry as Dictionary)["alive"] = false
			elif op == 7:
				if m_has_run:
					m_has_reward = not m_has_reward
					h.C.RUN["reward"] = {"stage": "victory"} if m_has_reward else null
			elif op == 8:
				h._on_battle()
				if not m_in_battle:
					m_in_battle = true
					for entry in pending:
						(entry as Dictionary)["alive"] = false
			elif op == 9:
				if m_in_tree:
					m.remove_child(h)
					m_in_tree = false
					for entry in pending:
						(entry as Dictionary)["alive"] = false
				else:
					m.add_child(h)
					m_in_tree = true
			elif op == 10:
				# Real battle settle order: pre-rewardFlow fleet_results, then rewardFlow sets RUN.reward and emits changed
				m_in_battle = false
				h.in_battle = false
				m_has_run = true
				m_has_reward = false
				m_page = "battle"
				h.C.RUN = {"sector": 1}
				h.C.page = {"kind": "battle"}
				for entry in pending:
					(entry as Dictionary)["alive"] = false
				var lost2: bool = rng.randi_range(0, 1) == 1
				var ranked2: bool = rng.randi_range(0, 1) == 1
				h._on_fleet_results(lost2, ranked2)
				if lost2:
					want.append("ui_ship_lost")
				if ranked2:
					if lost2:
						if m_in_tree:
							pending.append({"token": int(h._rank_chime_gen), "alive": true})
					elif m_in_tree:
						want.append("ui_rank_up")
				m_has_reward = true
				h.C.RUN["reward"] = {"stage": "victory"}
				h._on_changed()
			else:
				h._play_rank_up()
				if m_in_tree:
					want.append("ui_rank_up")

			if sfx.calls != want:
				diff_failures += 1
				if diff_failures <= 5:
					printerr("FAIL: diff seq %d step %d op %d: got %s, want %s" % [seq, step, op, str(sfx.calls), str(want)])

		# Drain all remaining scheduled tokens (stale and active) against the reference model
		var end_on_rew: bool = m_page == "battle" and m_has_run and m_has_reward
		for rem in pending:
			sfx.calls.clear()
			var entry_d: Dictionary = rem
			var token: int = int(entry_d["token"])
			var alive: bool = bool(entry_d["alive"])
			var want_rem: Array = ["ui_rank_up"] if (alive and m_in_tree and not m_paused and end_on_rew) else []
			h._play_rank_up(token)
			if alive:
				total_valid_fires += 1
			else:
				total_stale_fires += 1
			if sfx.calls != want_rem:
				diff_failures += 1
				if diff_failures <= 5:
					printerr("FAIL: diff drain seq %d token %d: got %s, want %s" % [seq, token, str(sfx.calls), str(want_rem)])

		paused = false
		root.remove_child(m)
		m.free()
		if is_instance_valid(h):
			h.free()

	_check(diff_failures == 0 and total_steps == 2500 and total_stale_fires >= 25 and total_valid_fires >= 25,
		"differential rank-chime property check matched reference across %d steps (%d valid fires, %d stale fires, %d failures)" % [
			total_steps, total_valid_fires, total_stale_fires, diff_failures])


func _test_rank_chime_real_sequences(sfx: SfxStub) -> void:
	Engine.time_scale = 4.0
	paused = false
	var rng := RandomNumberGenerator.new()
	rng.seed = 515201
	var seq_failures: int = 0
	var checked_stagger_mid: int = 0
	var checked_pause: int = 0
	var checked_cancelled: int = 0
	var checked_fired: int = 0

	for trial in range(6):
		var hm: Array = _rewards_host(sfx)
		var h = hm[0]
		var m: Node = hm[1]
		h.api_now = Api.new()
		h._on_fleet_results(true, true)
		var expect_lost: int = 1
		var expect_rank_immediate: int = 0
		var active_delayed: bool = true
		var staggered_live: bool = false
		var on_rew: bool = true

		# Advance 0.9s of 1.8s so any replacement timer gets a clearly staggered deadline
		await create_timer(0.9, false).timeout

		var do_pause: bool = (trial in [0, 2, 3]) or rng.randi_range(0, 1) == 1
		if do_pause:
			checked_pause += 1
			paused = true
			await create_timer(2.0, true).timeout
			await process_frame
			if sfx.calls.size() != expect_lost:
				seq_failures += 1
				printerr("FAIL: real seq %d fired while paused (calls %s)" % [trial, str(sfx.calls)])
			paused = false

		var second_mode: int = 1 if trial < 4 else rng.randi_range(0, 3)
		if second_mode == 1:
			h._on_fleet_results(true, true)
			expect_lost += 1
			active_delayed = true
			staggered_live = true
		elif second_mode == 2:
			h._on_fleet_results(true, false)
			expect_lost += 1
			active_delayed = false
		elif second_mode == 3:
			h._on_fleet_results(false, true)
			expect_rank_immediate += 1
			active_delayed = false

		var nav: int = 0 if trial in [0, 2] else (rng.randi_range(1, 6) if trial in [1, 3] else rng.randi_range(0, 6))
		if nav == 0:
			h.C.RUN["reward"] = {"stage": "pick"}
			h._on_changed()
		elif nav == 1:
			h.C.RUN["reward"] = null
			h.C.page = {"kind": "map"}
			h._on_changed()
			on_rew = false
			active_delayed = false
		elif nav == 2:
			h.C.RUN["reward"] = null
			h.C.page = {"kind": "map"}
			h._on_changed()
			h.C.RUN["reward"] = {"stage": "victory"}
			h.C.page = {"kind": "battle"}
			h._on_changed()
			on_rew = true
			active_delayed = false
		elif nav == 3:
			h.C.RUN = null
			h.C.page = {"kind": "title"}
			h._on_changed()
			on_rew = false
			active_delayed = false
		elif nav == 4:
			h.C.RUN["reward"] = null
			on_rew = false
		elif nav == 5:
			h._on_battle()
			active_delayed = false
		else:
			m.remove_child(h)
			m.add_child(h)
			active_delayed = false

		var expect_delayed: int = 1 if (active_delayed and on_rew) else 0
		if staggered_live and expect_delayed == 1:
			checked_stagger_mid += 1
			# Old deadline (0.9s remaining) passes before 1.2s; new deadline (1.8s) is still 0.6s away
			await create_timer(1.2, false).timeout
			await process_frame
			var mid_ranks: int = sfx.calls.count("ui_rank_up")
			if mid_ranks != expect_rank_immediate:
				seq_failures += 1
				printerr("FAIL: real seq %d stale timer fired at old deadline (calls %s)" % [trial, str(sfx.calls)])
			await create_timer(1.0, false).timeout
			await process_frame
		else:
			await create_timer(2.2, false).timeout
			await process_frame

		var got_lost: int = sfx.calls.count("ui_ship_lost")
		var got_rank: int = sfx.calls.count("ui_rank_up")
		var want_rank: int = expect_rank_immediate + expect_delayed
		if got_lost != expect_lost or got_rank != want_rank:
			seq_failures += 1
			printerr("FAIL: real seq %d (pause=%s second=%d nav=%d): got lost=%d rank=%d, want lost=%d rank=%d (calls %s)" % [
				trial, str(do_pause), second_mode, nav, got_lost, got_rank, expect_lost, want_rank, str(sfx.calls)])
		if expect_delayed == 1:
			checked_fired += 1
		else:
			checked_cancelled += 1
		root.remove_child(m)
		m.free()
		if is_instance_valid(h):
			h.free()

	_check(seq_failures == 0 and checked_stagger_mid >= 2 and checked_pause >= 3 and checked_fired >= 2 and checked_cancelled >= 2,
		"seeded real-timer sequences matched reference across pause, stagger, navigation and teardown (failures=%d, pause=%d, stagger_mid=%d, fired=%d, cancelled=%d)" % [
			seq_failures, checked_pause, checked_stagger_mid, checked_fired, checked_cancelled])
