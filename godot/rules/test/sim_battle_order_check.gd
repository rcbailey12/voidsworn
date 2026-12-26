extends SceneTree
## Issue 4638: compare a round of alternating replies with the live enemy queues.

const GUARD = preload("res://tools/ci/check_guard.gd")
const API = preload("res://rules/battle_api.gd")
const Rules = preload("res://rules/rules.gd")


class RoundProbe extends "res://rules/sim/sim_battle.gd":
	var replies := []

	func startSideTurn(_side) -> int:
		return 0

	func _enemy_batch(batch: Array, player_has_ships: bool) -> void:
		replies.append(batch.map(func(u): return u.id))
		super._enemy_batch(batch, player_has_ships)

	func aiUnit(_unit) -> void:
		pass # Let the real batch mark activations without moving or firing.

	func roundStartBoth() -> void:
		B.over = true


class Pilot extends "res://rules/sim/sim_bot.gd":
	var kill_first := false

	func bot_unit(ship: Dictionary) -> void:
		if ship.id != 0:
			return
		if kill_first:
			rules.caps("enemy")[0].dead = true
		# A wing launched after the opening swarm must act before the ship.
		rules.B.units.append({"id": "wing", "side": "enemy", "isSq": true, "speed": 1})


func _initialize() -> void:
	GUARD.arm(self, "sim_battle_order_check")
	var ok := _check("fastest then roster tail", 2, [1, 5, 3], [["wing", "e1"], ["e0", "e2"]])
	ok = _check("stable ties", 3, [2, 5, 5, 4], [["wing", "e1"], ["e2"], ["e0", "e3"]]) and ok
	ok = _check("last player", 1, [1, 5, 3], [["wing", "e0", "e1", "e2"]]) and ok
	ok = _check("destroyed before reply", 2, [6, 2, 4], [["wing", "e2"], ["e1"]], true) and ok
	quit(0 if ok else 1)


func _live_round(board: Dictionary, kill_first: bool) -> Array:
	var api := API.new()
	var rules := Rules.new()
	api.R = rules
	rules.AI_LEVEL = "standard"
	rules.B = board
	var pilot := Pilot.new(rules)
	pilot.kill_first = kill_first
	var replies := []
	for ship in rules.caps("player"):
		pilot.bot_unit(ship)
		ship.activated = true
		api._ai_step_begin()
		replies.append(api._queue.map(func(u): return u.id))
		for unit in api._queue:
			unit.activated = true
	return replies


func _check(label: String, players: int, speeds: Array, expected: Array, kill_first := false) -> bool:
	var sim := RoundProbe.new()
	sim.AI_LEVEL = "standard"
	sim.B = {"units": [], "round": 1, "over": false}
	for i in range(players):
		sim.B.units.append({"id": i, "side": "player", "isSq": false})
	for i in range(speeds.size()):
		sim.B.units.append({"id": "e%d" % i, "side": "enemy", "isSq": false, "speed": speeds[i]})
	var live := _live_round(sim.B.duplicate(true), kill_first)
	var pilot := Pilot.new(sim)
	pilot.kill_first = kill_first
	sim.fight(pilot, true)
	var ok := sim.replies == live and live == expected
	print("PASS " if ok else "FAIL ", label, " sim=", sim.replies, " live=", live, " expected=", expected)
	return ok
