# Issue 3837 (Muse bug hunt 1213 finding 6; Ryan Dec 13 2026 15:27 UTC "that fix makes sense"): when an on-board effect
# (the "board" hook) kills the boarding target or the boarder after the boarders commit, boardUnit still spends the
# attempt (movement, boarded/repel, every weapon, warlordBoard) and now emits one board event (result "lost") plus a log
# line saying why nothing crossed. A hook that kills nobody still boards as before.
#   godot --headless --path godot --script res://rules/test/board_lost_3837_test.gd
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "unused_variable", "return_value_discarded")
const API = preload("res://rules/battle_api.gd")
var api
var R

func _init() -> void:
	api = API.new(); var err = api.load_rules()
	if err != "":
		printerr(err); quit(2); return
	R = api.R
	var cases := [
		["hook kills the target: attempt spent, one lost event, log line", func(): return run("target")],
		["hook kills the boarder: attempt spent, one lost event, log line", func(): return run("boarder")],
		["control: hook kills nobody, the boarding resolves as before", func(): return run("")],
		["BattleAPI.board: a lost attempt is an accepted command (true, version moves on)", func(): return run("target", true)],
		["BattleAPI.board: a hook that kills the boarder is accepted too", func(): return run("boarder", true)],
	]
	var fails := 0
	for c in cases:
		var r: Array = c[1].call()
		print(("PASS " if r[0] else "FAIL ") + str(c[0]) + ("" if r[0] else ": " + str(r[1])))
		if not r[0]: fails += 1
	print("board_lost_3837: %d of %d passed" % [cases.size() - fails, cases.size()])
	quit(0 if fails == 0 else 1)

func run(kill: String, via_api := false) -> Array:
	# Two ships a side so a death in the hook never ends the battle.
	api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": "hullbreakers", "fleet": ["c_reaver", "c_reaver"], "fac": "meridian",
		"enemies": ["h_picket", "h_picket"], "obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1})
	var B: Dictionary = R.B; B["terrain"] = {}; B["log"] = []
	var P := []; var E := []
	for x in B["units"]:
		if R.jt(x.get("isSq")): x["dead"] = true; continue
		if x["side"] == "player": P.append(x)
		else: E.append(x)
	if P.size() < 2 or E.size() < 2: return [false, "fixture needs two ships a side (%d, %d)" % [P.size(), E.size()]]
	for i in P.size(): P[i]["q"] = 4; P[i]["r"] = 4 + 6 * i; P[i]["facing"] = 0
	for i in E.size(): E[i]["q"] = 14; E[i]["r"] = 4 + 6 * i; E[i]["facing"] = 3
	var u: Dictionary = P[0]; var t: Dictionary = E[0]
	u["q"] = 8; u["r"] = 8; t["q"] = 9; t["r"] = 8
	u["crew"] = u["crewMax"]; u["mp"] = u["speed"]; u["boarded"] = false; u["braced"] = false
	for w in u["weapons"]: w["fired"] = false
	if not R.JSM.has_same(R.boardTargets(u), t): return [false, "target is not a boarding target"]
	R.hook_cb = func(kind, who):
		if kind != "board": return
		var victim = t if kill == "target" else (u if kill == "boarder" else null)
		if victim != null:
			victim["hp"] = 0; R.killUnit(victim, null)
	var ok: bool
	var evs: Array
	if via_api:
		# issue 3837 Artoo review: the click path reads this return; a spent attempt must never read as "Out of reach"
		api.take_events(); var v0: int = api.version
		ok = api.board(u["id"], t["id"])
		evs = api.take_events()
		R.hook_cb = null
		if not ok: return [false, "BattleAPI.board returned false for an accepted attempt"]
		if api.version == v0: return [false, "API version did not move on after a spent attempt"]
	else:
		R.events_on = true; R.events = []
		ok = R.boardUnit(u, t)
		evs = R.events
	R.hook_cb = null
	var boards := []
	for e in evs:
		if e.get("t") == "board": boards.append(e)
	var spent: bool = u["mp"] == 0 and R.jt(u.get("boarded")) and R.jt(u.get("repel"))
	for w in u["weapons"]:
		if not R.jt(w.get("fired")): spent = false
	if not spent: return [false, "attempt not spent (mp %s, boarded %s)" % [u["mp"], u.get("boarded")]]
	if boards.size() != 1: return [false, "expected one board event, got %d" % boards.size()]
	var be: Dictionary = boards[0]
	var last: String = str(B["log"][-1]["m"]) if not B["log"].is_empty() else ""
	if kill == "":
		if not ok or be["result"] == "lost": return [false, "control did not board (ok %s, result %s)" % [ok, be["result"]]]
		return [true, ""]
	if ok and not via_api: return [false, "boardUnit returned true after the hook killed the " + kill]
	if be["result"] != "lost" or be.get("why") != kill or be["unit"] != u["id"] or be["target"] != t["id"]:
		return [false, "wrong event %s" % JSON.stringify(be)]
	var want: String = (String(t["name"]) + " is destroyed before " + String(u["name"]) + "'s boarders can cross.") if kill == "target" \
		else (String(u["name"]) + " is destroyed before its boarders can cross to " + String(t["name"]) + ".")
	if last != want: return [false, "log line %s, expected %s" % [last, want]]
	print("  log: ", last)
	return [true, ""]
