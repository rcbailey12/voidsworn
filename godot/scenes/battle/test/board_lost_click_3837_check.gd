# Issue 3837 (Artoo review on PR 3843): a boarding click whose boarders commit, then lose the target or the boarder to an
# on-board effect (the rules "board" hook), is an accepted command: the spent attempt plays its "lost" board event, Board
# mode ends, and the "Out of reach" toast never shows. A click on a ship out of reach still gets the toast.
#   godot --headless --path godot --script res://scenes/battle/test/board_lost_click_3837_check.gd
extends SceneTree

const Battle := preload("res://scenes/battle/battle.gd")
const API := preload("res://rules/battle_api.gd")
const Sfx := preload("res://audio/sfx.gd")

class TestHud extends "res://ui/battle/hud.gd":
	var toasts: Array = []
	func toast(text: String) -> void:
		toasts.append(text)

class TestBattle extends Battle:
	var played: Array = []
	func _refresh_ui() -> void:
		pass
	func _play_command_batch(batch: Dictionary) -> void:
		played.append_array(batch["events"])   # the real _cmd runs; only the picture is skipped


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var fails := 0
	for kill in ["target", "boarder", "reach"]:
		var why := click(kill)
		if why == "":
			print("PASS: ", kill)
		else:
			printerr("FAIL: ", kill, ": ", why)
			fails += 1
	if fails == 0: print("board_lost_click_3837: PASS (3 cases)")
	quit(0 if fails == 0 else 1)


func click(kill: String) -> String:
	var api := API.new()
	var error := api.load_rules()
	if error != "": return error
	api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": "hullbreakers", "fleet": ["c_reaver", "c_reaver"], "fac": "meridian",
		"enemies": ["h_picket", "h_picket"], "obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "sector": 1})
	var R = api.R
	R.B["terrain"] = {}
	var P := []; var E := []
	for x in R.B["units"]:
		if R.jt(x.get("isSq")): x["dead"] = true; continue
		if x["side"] == "player": P.append(x)
		else: E.append(x)
	for i in P.size(): P[i]["q"] = 4; P[i]["r"] = 4 + 6 * i; P[i]["facing"] = 0
	for i in E.size(): E[i]["q"] = 14; E[i]["r"] = 4 + 6 * i; E[i]["facing"] = 3
	var u: Dictionary = P[0]; var t: Dictionary = E[0]
	u["q"] = 8; u["r"] = 8; t["q"] = 9 if kill != "reach" else 11; t["r"] = 8
	u["crew"] = u["crewMax"]; u["mp"] = u["speed"]; u["boarded"] = false; u["braced"] = false
	t["crew"] = 1 # Make this a viable capture so the click reaches the on-board hook.
	for w in u["weapons"]: w["fired"] = false
	R.hook_cb = func(k, _who):
		if k != "board": return
		var victim = t if kill == "target" else (u if kill == "boarder" else null)
		if victim != null:
			victim["hp"] = 0; R.killUnit(victim, null)
	var b := TestBattle.new()
	var hud := TestHud.new()
	var sfx := Sfx.new()
	b.hud = hud; b.sfx = sfx; b.api = api
	api.take_events()
	b.V = api.view(); b._index_view()
	b.sel = u["id"]; b.mode = "board"
	b.hover = Vector2i(int(t["q"]), int(t["r"]))
	b._on_click()
	R.hook_cb = null
	var lost := b.played.filter(func(e): return e.get("t") == "board" and e.get("result") == "lost")
	var toasts: Array = hud.toasts.duplicate()
	var mode: String = b.mode
	hud.free(); sfx.free(); b.free()
	if kill == "reach":
		if not toasts.has(Battle.BOARD_OUT_OF_REACH): return "an out-of-reach click gave no toast (%s)" % [toasts]
		if not lost.is_empty() or u["boarded"]: return "an out-of-reach click boarded"
		return ""
	if toasts.has(Battle.BOARD_OUT_OF_REACH): return "a spent attempt showed the Out of reach toast"
	if lost.size() != 1 or lost[0].get("why") != kill: return "expected one lost board event (why %s), got %s" % [kill, JSON.stringify(lost)]
	if mode != "": return "Board mode stayed armed (%s)" % mode
	if not R.jt(u.get("boarded")) or int(u["mp"]) != 0: return "the attempt was not spent"
	return ""
