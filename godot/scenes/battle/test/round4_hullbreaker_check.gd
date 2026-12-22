extends SceneTree
# Issue 1982: keep round 4 of the Hullbreaker replay off the frame thread.

const GUARD := preload("res://tools/ci/check_guard.gd")


class Replay extends "res://scenes/battle/battle.gd":
	var round4_steps := 0
	var round4_worker_steps := 0
	var round4_sync_commands := 0
	var evasive := false
	var salvos := {}

	func _args() -> void:
		args = {"bot": true, "fac": "hullbreakers", "obj": "ambush", "map": "open",
			"seed": 5, "movement": "brisk", "no-tips": true, "noworld": true}

	# Keep the enemy torpedo mounts fixed as campaign fleet rolls change.
	func start_scenario(sc: Dictionary) -> void:
		sc.enemies = ["c_hulk", "c_marauder", "c_reaver", "c_reaver"]
		super.start_scenario(sc)

	func _bot_step() -> void:
		var round4 := int(V.get("round", 0)) == 4
		super._bot_step()
		if round4:
			round4_steps += 1
			if thinking and _think_tid >= 0:
				round4_worker_steps += 1

	func _cmd(action: Callable) -> bool:
		if int(V.get("round", 0)) == 4:
			round4_sync_commands += 1
		return super._cmd(action)

	func _play_fire(e: Dictionary, group: Array) -> void:
		if int(V.get("round", 0)) == 4 and e["kind"] == "torp":
			salvos[e["unit"]] = [e["target"], e["shots"].size(), int(e.get("pd", 0))]
		await super._play_fire(e, group)

	func _play_event(e: Dictionary, batch_view := {}, breaking_hit := false) -> void:
		if int(V.get("round", 0)) == 4 and e["t"] == "ability" and e.get("unit") == "x06" and e.get("ab") == "evasive":
			evasive = true
		await super._play_event(e, batch_view, breaking_hit)


func _init() -> void:
	GUARD.arm(self, "round4_hullbreaker_check", 90.0)
	_run.call_deferred()


func _run() -> void:
	Engine.time_scale = 6.0
	var battle := Replay.new()
	root.add_child(battle)
	while int(battle.V.get("round", 0)) < 5 and battle.errors.is_empty() and not battle.ended:
		await process_frame
	# Issue 3714: seed 7 now ends in round 4. Issue 3748: the softer Sector 1 ramp
	# trims the Hullbreaker hulls (reaver 50 to 48, raider 34 to 32), so seed 11's
	# round 4 lost a salvo. Issue 4126: Cluster 3 accuracy (stationary shooter and
	# target size) sinks Warden x06 before it pops evasive in round 4, leaving two
	# deterministic round-4 torpedo salvos on seed 31 while keeping worker-thread checks strict.
	# 2026-12-19: #4148 Batch 2 changes seed 31's targets and interception counts.
	# #4172: seed 31 ends before round 4 on the softer Sector 1 curve. Seed 59
	# reaches round 5 with a round 4 torpedo salvo from each side.
	# #4179: seed 59 loses the enemy salvo. Seed 25 keeps both sides firing in round 4.
	# #4181: seed 25 ends in round 4. Seed 30 reaches round 5 with both salvos.
	# #4184: seed 30 ends in round 3. Seed 69 keeps both salvos and reaches round 5.
	# #4189: seed 69 ends in round 4. Seed 161 keeps both exact salvos through round 5.
	# #4267: two ambush groups. Seed 5 keeps both salvos and one interception.
	var expected := {"x010": ["x04", 3, 0], "x05": ["x07", 1, 1]}
	var on_worker := battle.round4_steps > 0 and battle.round4_steps == battle.round4_worker_steps and battle.round4_sync_commands == 0
	var reached_round5 := battle.errors.is_empty() and int(battle.V.get("round", 0)) >= 5
	var ok := on_worker and reached_round5 and battle.salvos == expected
	print("%s: round 4 salvos=%s evasive=%s worker actions=%d/%d synchronous commands=%d errors=%s" %
		["PASS" if ok else "FAIL", battle.salvos, battle.evasive, battle.round4_worker_steps,
		battle.round4_steps, battle.round4_sync_commands, battle.errors])
	battle._quit(0 if ok else 1)
