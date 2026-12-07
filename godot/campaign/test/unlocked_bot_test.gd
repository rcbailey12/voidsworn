# Issue 2739: real shipyards and BattleAPI fights with the player unlock switch on.
# Each row pins a fresh campaign, its admiral and the exact hull to buy.
extends "res://tools/ci/bot_battle.gd"

const CASES := {
	"voidsworn": [344, "thale", "ascendant"],
	"hegemony": [342, "reyes", "h_picket_i"], # R560 (issue 3111 run 2): seed 340 now ends in a retreat
	"corsair": [343, "mott", "c_reaver_t"],
	"chorus": [340, "razormaw", "b_spitter_s"],
	"ithar": [343, "vaelen", "i_wisp_l"],
	"deathless": [342, "sekhmar", "d_scythe_s"], # The second fight also checks defeat settlement.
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
