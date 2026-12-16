extends SceneTree
# Issue 4042 (First-10-Minutes audit, issue 3878): the four first-ten-minutes fixes, checked directly.
#   1. Every battle teaching card is at most two plain sentences; "Moving and facing" never names Glasswrights on a
#      Sunward run, and a fleet that cannot Brace never reads about Brace.
#   2. The Admiral's Command card never shows after the player has already given a Command, and the confirm toast names
#      the real button ("Fire for effect [C]"), never "Click Command again".
#   3. A Relay or Breakthrough battle won by breaking the enemy fleet says so, its objective line says "or break their
#      fleet", and the end card clears the heading banner before it shows (no stacked VICTORY).
#   4. A win with no ship lost never picks a casualty or mourning voice line.
# Never touches the player's profile: the battle's option save is stubbed out below.
#   godot --headless --path godot --script res://scenes/battle/test/first10min_onboarding_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const VOICE := preload("res://story/battle_voice.gd")

var fails := 0


class Quiet extends "res://scenes/battle/battle.gd":
	func _save_opts() -> void:
		pass   # the real save writes user://battle_opts.json, the player's profile


class FakeHUD extends CanvasLayer:
	var tipcard: PanelContainer
	var last := ""
	var last_body := ""
	func show_tipcard(id: String, _title: String, body: String) -> void:
		last = id
		last_body = body
		tipcard = PanelContainer.new()
	func hide_tipcard() -> void:
		if tipcard != null: tipcard.free()
		tipcard = null


class FakeAPI extends RefCounted:
	var version := 1
	var phase := "player"
	var n := 1
	var command := false
	func teaching_info() -> Dictionary: return {"battle": n, "event": null, "arrived": false}
	func can_command() -> bool: return command
	func unit(id: String) -> Dictionary: return {"id": id, "weapons": []}
	func can_fire(_id: String, _wi: int, _target: String) -> bool: return false
	func ui_info(_id: String) -> Dictionary: return {"weapons": [], "board": [], "ram": null}


func _init() -> void:
	GUARD.arm(self, "first10min_onboarding_check")
	_run.call_deferred()


func check(ok: bool, label: String) -> void:
	if not ok:
		fails += 1
		printerr("FAIL: " + label)
	else:
		print("PASS: " + label)


static func sentences(text: String) -> int:
	var re := RegEx.create_from_string("[.!?](\\s|$)")
	return re.search_all(text.strip_edges()).size()


func _fac_gates() -> Dictionary:
	var doc = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	return doc["tables"]["FAC_GATES"] if doc is Dictionary else {}


func _battle(fac: String) -> Quiet:
	var b := Quiet.new()
	b.hud = FakeHUD.new()
	b.api = FakeAPI.new()
	b.TBL = {"FAC_GATES": _fac_gates()}
	b.tips_off = false
	b.V = {"round": 2, "obj": {"type": "rout"}, "units": [
		{"id": "p1", "side": "player", "fac": fac, "dead": false, "squadron": false, "activated": false, "active": false},
		{"id": "e1", "side": "enemy", "fac": "hegemony", "dead": false, "active": false}]}
	b.VU = {"p1": b.V.units[0], "e1": b.V.units[1]}
	b.sel = "p1"
	b.tip_handed = true
	return b


func _free(b: Quiet) -> void:
	b.hud.free()
	b.free()


func _check_tips() -> void:
	var bodies: Array = [Battle.TIP_SELECT_NO_BRACE]
	for t in Battle.TIPS:
		bodies.append(t[2])
		check(sentences(t[2]) <= 2, "1: '%s' is at most two sentences (%d)" % [t[1], sentences(t[2])])
	for body in bodies:
		check(not body.contains(String.chr(0x2014)) and not body.contains(String.chr(0x2013)), "1: no dashes in '%s'" % body.left(40))
		check(not body.contains("Glasswright"), "1: no card names a faction exception: '%s'" % body.left(40))
	check(sentences(Battle.TIP_SELECT_NO_BRACE) <= 2, "1: the no-Brace move card is at most two sentences")
	var sun := _battle("voidsworn")
	var select: Array = Battle.TIPS[0]
	check(select[0] == "select", "1: Moving and facing is the first card")
	var body: String = sun._tip_body(select)
	check(body.contains("Brace") and not body.contains("Glasswright") and sentences(body) <= 2, "1: a Sunward run reads Brace and no Glasswright rule")
	check(body.contains("Q or E") and body.contains("Enter") and body.contains("3 or more hexes"), "1: the move card covers move, turn, confirm and the 3-hex dodge")
	sun.tip_slot = "1:player:p1"
	sun._tutorial()
	check(sun.hud.last == "select" and sun.hud.last_body == body, "1: the shown card carries the tailored text")
	_free(sun)
	var glass := _battle("ithar")
	var gbody: String = glass._tip_body(select)
	check(gbody == Battle.TIP_SELECT_NO_BRACE and not gbody.contains("Brace"), "1: a Glasswright run never reads about Brace")
	_free(glass)
	var other := _battle("ithar")
	check(other._tip_body(Battle.TIPS[1]) == Battle.TIPS[1][2], "1: other cards are not rewritten by faction")
	_free(other)


func _check_command() -> void:
	# Battle 2, every earlier card done: Command is taught the first time it is ready.
	var b := _battle("voidsworn")
	b.tips = {"select": true, "target": true, "fired": true, "move": true, "threat": true, "close": true, "objective": true}
	b.api.n = 2
	b.api.command = true
	b.tip_slot = "2:player:p1"
	b._tutorial()
	check(b.hud.last == "resolve", "2: Battle 2 teaches Command when it is first ready")
	check(sentences(b.hud.last_body) <= 2 and not b.hud.last_body.contains("orange"), "2: the Command card is two plain sentences")
	_free(b)
	# Battle 2: the player gives Command before its card ever shows. Battle 3 must not teach it after the fact.
	var b2 := _battle("voidsworn")
	b2.tips = {"select": true, "target": true, "fired": true, "move": true, "threat": true, "close": true, "objective": true}
	b2._tip_completed({"t": "command", "side": "enemy", "id": "x", "tier": 1, "unit": "e1"})
	check(not b2.tips.has("resolve"), "2: an enemy Command does not retire the player's Command card")
	b2._tip_completed({"t": "command", "side": "player", "id": "x", "tier": 1, "unit": null})
	check(b2.tips.has("resolve"), "2: giving Command retires its card in the saved tips")
	var saved: Dictionary = b2.tips.duplicate()
	_free(b2)
	var b3 := _battle("voidsworn")
	b3.tips = saved
	b3.api.n = 3
	b3.api.command = true
	for slot in ["3:player:p1", "3:player:p2", "4:player:p1"]:
		b3.tip_slot = slot
		b3._tutorial()
	check(b3.hud.last != "resolve" and b3.tip_pending != "resolve", "2: a later battle never teaches a Command already used")
	_free(b3)
	# The confirm toast names the real button.
	var toast: String = Battle._command_confirm_toast("Fire for effect")
	check(toast.contains("Fire for effect [C]") and not toast.contains("Click Command again"), "2: the confirm toast names the Command button: " + toast)
	var src := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")
	check(not src.contains("Click Command again"), "2: no 'Click Command again' toast is left in battle.gd")


func _check_rout() -> void:
	var b := _battle("voidsworn")
	b.V["obj"] = {"type": "hold", "hex": {"q": 0, "r": 0}, "score": 1, "escore": 0}
	b.V["endCause"] = "rout"
	var hold: String = b._end_cause_line()
	check(hold.begins_with("Their fleet broke and fled.") and hold.contains("Breaking their fleet") and hold.contains("relay at 1/3"), "3: a Relay rout win says the broken fleet won at 1/3: " + hold)
	check(sentences(hold) <= 2, "3: the Relay rout line is two sentences")
	check(b._objective().ends_with("or break their fleet"), "3: the Relay objective says 'or break their fleet': " + b._objective())
	b.V["obj"] = {"type": "break", "need": 2, "out": 0}
	b.V["endCause"] = "enemy_gone"
	var brk: String = b._end_cause_line()
	check(brk.contains("Breaking their fleet") and brk.contains("0/2"), "3: a Breakthrough win with no ship off the edge says why 0/2 won: " + brk)
	check(b._objective().ends_with("or break their fleet"), "3: the Breakthrough objective says 'or break their fleet': " + b._objective())
	b.V["endCause"] = "breakthrough"
	check(not b._end_cause_line().contains("Breaking their fleet"), "3: a Breakthrough won on the edge says nothing about the fleet")
	b.V["obj"] = {"type": "rout"}
	b.V["endCause"] = "rout"
	check(b._end_cause_line() == "Their fleet broke and fled.", "3: a plain rout fight keeps its one line")
	_free(b)
	# The heading banner clears before the end card shows its own heading.
	var src := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")
	var flow := src.find("func _end_flow()")
	var heading_banner := src.find("hud.banner(heading", flow)
	var clear := src.find("hud.banner(\"\"", heading_banner)
	var card := src.find("hud.show_end(heading", heading_banner)
	check(flow > 0 and heading_banner > flow and clear > heading_banner and card > clear, "3: _end_flow clears the VICTORY banner before the end card")


func _voice(seed: int, run_key: String) -> VOICE:
	var v := VOICE.new()
	var view := {"units": [
		{"id": "p1", "side": "player", "flagship": true, "hp": 10, "maxHp": 100, "name": "Ardent"},
		{"id": "p2", "side": "player", "hp": 50, "maxHp": 50, "name": "Vigil"},
		{"id": "e1", "side": "enemy", "hp": 0, "maxHp": 60, "name": "Foe"}]}
	v.setup(view, {"admiral": "vex", "fac": "voidsworn", "seed": seed, "run_key": run_key})
	v.rounds_seen = 6
	return v


func _check_voice() -> void:
	check(VOICE.mourns("Good shooting, everyone. Stand down to watch condition, get welders moving, and check casualties."), "4: Vex's casualty line counts as mourning")
	check(VOICE.mourns("Ugly win, half our bulkheads venting smoke. Patch the leaks and write down who didn't make it."), "4: the bloody outcome line counts as mourning")
	check(not VOICE.mourns("Lane's clear. Cycle down the radiators and pull any intact parts off those wrecks."), "4: a plain win line is clean")
	var bloody: Array = VOICE.new().S["outcome"]["voidsworn"]["win_bloody"]
	var bad := 0
	var said_clean := 0
	for seed in 120:
		for run_key in ["", "run-4042-%d" % seed]:
			var v := _voice(seed, run_key)
			v.end_lost = 0
			var line: String = v.closing(true)
			if VOICE.mourns(line) or bloody.any(func(t): return line.contains(str(t))):
				bad += 1
				printerr("  zero-loss win said: " + line)
			elif line != "":
				said_clean += 1
	check(bad == 0, "4: a zero-loss win with the flagship at 10% hull never mourns (%d bad lines)" % bad)
	check(said_clean > 0, "4: a zero-loss win still speaks a clean line")
	# The voice follows the card's count, not only its own event count.
	var v2 := _voice(7, "run-4042-lost")
	v2.end_lost = 2
	var line2: String = v2.closing(true)
	check(bloody.any(func(t): return line2.contains(str(t))), "4: a win with two ships lost still gets its bloody line: " + line2)
	var v3 := _voice(7, "")
	v3.player_lost_ships = 1
	v3.end_lost = 0
	check(v3.losses() == 0, "4: the end card's count wins over the voice's own event count")


func _run() -> void:
	_check_tips()
	_check_command()
	_check_rout()
	_check_voice()
	print("first10min_onboarding_check: %s (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)
