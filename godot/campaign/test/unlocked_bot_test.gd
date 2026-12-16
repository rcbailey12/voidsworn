# Issue 2739: real shipyards and BattleAPI fights with the player unlock switch on.
# Each row pins a fresh campaign, its admiral and the exact hull to buy.
extends "res://tools/ci/bot_battle.gd"

const CASES := {
	"voidsworn": [358, "thale", "ascendant"], # Seed 357 ends before two deployments on the new routes.
	"hegemony": [346, "reyes", "h_picket_i"], # Wave 2 (#1988/#1510): seed 341 loses at node 6-0 before 2 fights with h_picket_i
	"corsair": [349, "mott", "c_reaver_t"], # Seed 346 ends before two deployments on the new routes.
	"chorus": [340, "razormaw", "b_spitter_s"],
	"ithar": [343, "vaelen", "i_wisp_l"],
	"deathless": [340, "sekhmar", "d_scythe_s"], # Issue 3714: seed 350 misses the second deployment at node 3-2.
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
