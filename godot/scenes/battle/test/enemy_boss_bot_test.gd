# Issue 2769: play each generated enemy boss fight through the real battle scene in bot mode.
# Keep the separate two-hex fan geometry checks in movement_playback_check.gd (PR 2508).
extends "res://tools/ci/bot_battle.gd"

const CASES := [
	[27690, "sunward", "ascendant"],
	[27691, "hullbreakers", "c_boss"],
	[27692, "glasswrights", "i_boss"],
	[27693, "eclipse", "d_boss"],
	[27694, "chorus", "b_boss"],
	[27695, "meridian", "h_boss"],
]


class ObservedBattle extends "res://scenes/battle/battle.gd":
	var boss_id := ""
	var boss_activations := 0

	func _play_event(e: Dictionary, batch_view := {}, breaking_hit := false) -> void:
		await super._play_event(e, batch_view, breaking_hit)
		# Count only this boss's AI activation in actual scene playback, with its ship view present.
		if e["t"] == "activation" and e["side"] == "enemy" and e["unit"] == boss_id and views.has(boss_id):
			boss_activations += 1


func _run() -> void:
	for row in CASES:
		if not await _run_boss(row[0], row[1], row[2]):
			return
	_pass()


func _run_boss(battle_seed: int, fac: String, tpl: String) -> bool:
	var label := "%s %s seed %d" % [fac, tpl, battle_seed]
	print("bot battle: starting " + label)
	api = BattleAPI.new()
	var error: String = api.load_rules()
	if error != "":
		_fail(label + " could not load rules: " + error)
		return false
	# Let the rules choose the boss and escorts from the faction tables. The expected template is only an assertion.
	api.new_battle_scenario({
		"seed": battle_seed, "fac": fac, "sector": 1, "col": 6, "kind": "boss",
		"admiral": "vex", "fleet": ["ascendant", "penitent", "harrow"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line",
	})
	if not _battle_ready(): return false
	var rules = api.R
	var bosses: Array = rules.caps("enemy").filter(func(u): return rules.jt(u.get("boss")))
	if bosses.size() != 1 or bosses[0]["tpl"] != tpl or bosses[0]["fac"] != fac:
		_fail(label + " did not spawn exactly one live enemy boss of the expected template")
		return false
	var boss_id: String = bosses[0]["id"]
	var foot: Array = rules.footOf(bosses[0])
	if foot.size() != 2 or foot[0] == foot[1]:
		_fail(label + " did not spawn with two distinct hexes: " + str(foot))
		return false
	for h in foot:
		var occupant = rules.unitAt(h.q, h.r)
		if not rules.onBoard(h.q, h.r) or occupant == null or occupant["id"] != boss_id:
			_fail(label + " did not occupy both on-board hexes: " + str(foot))
			return false
	var start_round := int(rules.B["round"])
	var b = BattleScene.instantiate()
	b.set_script(ObservedBattle)
	b.boss_id = boss_id
	var out := await _play_scene(b, label)
	if ended: return false
	var activations: int = b.boss_activations
	await _close_scene(b)
	if ended: return false
	var result := str(out.get("result", ""))
	var rounds := int(out.get("rounds", 0))
	var errors: Array = out.get("errors", [])
	if not errors.is_empty() or result not in ["win", "loss"] or api.phase != "over" or api.battle_result() != result:
		_fail("%s did not finish with a valid result (scene %s, rules phase %s, errors %s)" % [label, result, api.phase, errors])
		return false
	if activations < 1 or rounds <= start_round or rounds != int(rules.B["round"]):
		_fail("%s did not play a boss activation and advance rounds (activations %d, start %d, end %d)" % [label, activations, start_round, rounds])
		return false
	print("bot battle: %s occupied %s, %d boss activations, %s after %d rounds" % [label, foot, activations, result, rounds])
	return true
