extends SceneTree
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
	fresh()
	kill(E[0], P[0])
	kill(P[1], E[1])
	_check(tally() == [1, 1], "one lost and one destroyed")
	E[1].dead = true
	E[1].fled = true
	P[0].exited = true
	E[2].isSq = true
	E[2].dead = true
	_check(tally() == [1, 1], "fled, extracted and wing units do not count")
	E[0].dead = false
	E[0].hp = 10
	_check(tally() == [1, 0], "a reassembled enemy no longer counts")
	print("Issue 3786 end card capture check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures > 0 else 0)

func _check(ok: bool, message: String) -> void:
	if ok: print("ok    ", message)
	else: failures += 1; printerr("FAIL  ", message)

func fresh() -> void:
	api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": "sunward", "fleet": ["penitent", "penitent"], "fac": "meridian",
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


func kill(t, by) -> void:
	t["hp"] = 0; R.killUnit(t, by)

func tally() -> Array:
	return BATTLE.end_tally(api.view())
