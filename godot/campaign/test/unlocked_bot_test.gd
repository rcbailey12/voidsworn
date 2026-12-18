# Issue 2739: real shipyards and BattleAPI fights with the player unlock switch on.
# Each row pins a fresh campaign, its admiral and the exact hull to buy.
extends "res://tools/ci/bot_battle.gd"

const CASES := {
	"sunward": [359, "thale", "ascendant"], # Seed 358 reaches the Ascendant yard without enough credits after fleet losses.
	"meridian": [344, "reyes", "h_picket_i"], # Issue 4049 Package 2A (protocol offers always taken): seed 346 retreats at 4-3, then loses at 4-2. Seed 341 loses before 2 fights.
	"hullbreakers": [351, "mott", "c_reaver_t"], # Issue 4049 Package 4A (Mott now ignites targets with wing hits): seed 350 loses at 2-2 before two fights with the Reaver variant.
	"chorus": [343, "razormaw", "b_spitter_s"], # Issue 4049: at seed 342 the bought Spitter no longer deploys at 4-0 after the fight at 2-0.
	"glasswrights": [343, "vaelen", "i_wisp_l"],
	"eclipse": [339, "sekhmar", "d_scythe_s"], # Seed 340 loses at 4-0 on the first deployment of the Scythe variant.
}


func _run() -> void:
	for fac in CASES:
		var row: Array = CASES[fac]
		if not await _run_unlocked(row[0], fac, row[1], row[2]):
			return
	var covered := CASES.keys()
	var factions: Array = C.RUN_FACTIONS.duplicate()
	covered.sort()
	factions.sort()
	if covered != factions:
		_fail("unlocked cases must cover every campaign faction")
		return
	_pass()
