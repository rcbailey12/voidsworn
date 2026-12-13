extends SceneTree
# Issue 3786 finding 1 (Muse bug hunt Dec 13): does the battle end card count a captured hull on the wrong side?
# Drives the real boarding rules (rules.gd boardUnit) and the end card count (battle.gd end_tally on battle_api view):
#   - an enemy crew that overruns one of your own hulls never takes it: the last crew hold the bridge, it stays yours,
#     so its later loss reads as yours lost;
#   - a prize you took, retaken by the enemy and then destroyed by you, is an enemy hull: one enemy destroyed;
#   - a prize you took and then lost counts as yours lost (kept on purpose: it fought for you).
# Result at main 90b549be: no real path puts one of your own hulls on the enemy side, so the end card was already right
# and nothing in the rules or the end card changed. This check guards that.
#   godot --headless --path godot --script res://scenes/battle/test/end_tally_capture_3786_check.gd
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_call_argument", "return_value_discarded")
const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
var api
var R
var P: Array
var E: Array
var failures := 0

func _init() -> void:
	GUARD.arm(self, "end_tally_capture_3786_check")
	api = API.new()
	var err = api.load_rules()
	if err != "":
		printerr(err); quit(2); return
	R = api.R
	_overrun_holds()
	_prize_retaken_then_killed()
	_prize_lost()
	print("Issue 3786 end card capture check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures > 0 else 0)

func _check(ok: bool, message: String) -> void:
	if ok: print("ok    ", message)
	else: failures += 1; printerr("FAIL  ", message)

func fresh() -> void:
	api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": "voidsworn", "fleet": ["penitent", "penitent"], "fac": "hegemony",
		"enemies": ["h_picket", "h_picket", "h_picket"], "obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1})
	R.B["terrain"] = {}; R.B["log"] = []; R._tc = {}
	P = []; E = []
	for u in R.B["units"]:
		if R.jt(u.get("isSq")): u["dead"] = true; continue
		if u["side"] == "player": P.append(u)
		else: E.append(u)
	for i in range(P.size()): P[i]["q"] = 8; P[i]["r"] = 6 + 3 * i; P[i]["facing"] = 0
	for i in range(E.size()): E[i]["q"] = 16; E[i]["r"] = 6 + 3 * i; E[i]["facing"] = 3
	R.B["cp0"] = null

# u boards t from the next hex with a crew t cannot hold (the real rules decide what happens)
func board(u, t) -> bool:
	u["q"] = int(t["q"]) - 1; u["r"] = int(t["r"]); u["crew"] = 9999; u["boarded"] = false; u["mp"] = 4; t["crew"] = 1; t["repel"] = false
	return R.boardUnit(u, t)

func kill(t, by) -> void:
	t["hp"] = 0; R.killUnit(t, by)

func tally() -> Array:
	return BATTLE.end_tally(api.view())

func _overrun_holds() -> void:
	fresh()
	var mine = P[0]
	board(E[0], mine)
	_check(mine["side"] == "player" and not R.jt(mine.get("captured")), "an enemy overrun of your hull leaves it yours (side %s, captured %s)" % [mine["side"], str(mine.get("captured"))])
	kill(mine, E[0])
	var t := tally()
	_check(t == [1, 0], "your overrun hull, later destroyed, reads as 1 of yours lost and 0 enemy destroyed (got %s)" % str(t))

func _prize_retaken_then_killed() -> void:
	fresh()
	var prize = E[0]
	board(P[0], prize)
	_check(prize["side"] == "player" and R.jt(prize.get("captured")), "you capture an enemy hull")
	board(E[1], prize)
	_check(prize["side"] == "enemy", "the enemy retakes its own hull (side %s)" % prize["side"])
	kill(prize, P[1])
	var t := tally()
	_check(t == [0, 1], "an enemy hull retaken and destroyed by you reads as 1 enemy destroyed, 0 of yours lost (got %s)" % str(t))

func _prize_lost() -> void:
	fresh()
	var prize = E[0]
	board(P[0], prize)
	kill(prize, E[1])
	var t := tally()
	_check(t == [1, 0], "a prize that fought for you and was lost reads as yours lost (got %s)" % str(t))
