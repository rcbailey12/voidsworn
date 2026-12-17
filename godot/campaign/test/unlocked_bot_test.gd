# Issue 2739: real shipyards and BattleAPI fights with the player unlock switch on.
# Each row pins a fresh campaign, its admiral and the exact hull to buy.
extends "res://tools/ci/bot_battle.gd"

const CASES := {
	"voidsworn": [359, "thale", "ascendant"], # Seed 358 reaches the Ascendant yard without enough credits after fleet losses.
	"hegemony": [346, "reyes", "h_picket_i"], # Wave 2 (#1988/#1510): seed 341 loses at node 6-0 before 2 fights with h_picket_i
	"corsair": [350, "mott", "c_reaver_t"], # Seed 349 loses at 4-2 without a yard stocking the Reaver variant.
	"chorus": [340, "razormaw", "b_spitter_s"],
	"ithar": [345, "vaelen", "i_wisp_l"], # Seed 343 loses the first battle after buying the lancer.
	"deathless": [339, "sekhmar", "d_scythe_s"], # Seed 340 loses at 4-0 on the first deployment of the Scythe variant.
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
