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
const HUD := preload("res://ui/battle/hud.gd")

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
	func ui_info(_id: String) -> Dictionary: return {"weapons": [], "ram": null}


# Real-HUD end flow (ported from Arm B): the real hud.gd, so the banner label and the end card are the shipped nodes.
class EndBattle extends "res://scenes/battle/battle.gd":
	func _ready() -> void: pass
	func wait(_ms: float, _skippable_cut := false) -> void: pass
	func _play_log_out(_res: String) -> void: pass
	func _save_opts() -> void: pass
	func _refresh_ui() -> void: pass


class EndAPI extends RefCounted:
	var version := 1
	var phase := "player"
	func teaching_info() -> Dictionary: return {"battle": 2, "event": null, "arrived": false}
	func can_command() -> bool: return false
	func unit(id: String) -> Dictionary: return {"id": id, "weapons": []}
	func can_fire(_id: String, _wi: int, _target: String) -> bool: return false
	func ui_info(_id: String) -> Dictionary: return {"weapons": [], "ram": null}
	func battle_result() -> String: return "win"


class LabelAPI extends FakeAPI:
	func command_info() -> Dictionary:
		return {"label": "Fire for effect", "power": 1, "effect": "+15% damage", "next": "+25% damage", "used": false, "rider": ""}


class SilentSfx extends Node:
	func sting(_win: bool, _parent = null) -> void: pass
	func explosion_pending() -> bool: return false


class SilentDeathAudio extends Node:
	var deaths: Array = []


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


func _tables() -> Dictionary:
	var doc = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	return doc["tables"] if doc is Dictionary else {}


func _fac_gates() -> Dictionary:
	return _tables().get("FAC_GATES", {})


func _battle(fac: String) -> Quiet:
	var b := Quiet.new()
	b.hud = FakeHUD.new()
	b.api = FakeAPI.new()
	b.TBL = {"FAC_GATES": _fac_gates()}
	b.tips_off = false
	b.V = {"round": 2, "obj": {"type": "rout"}, "units": [
		{"id": "p1", "side": "player", "fac": fac, "dead": false, "squadron": false, "activated": false, "active": false},
		{"id": "e1", "side": "enemy", "fac": "meridian", "dead": false, "active": false}]}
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
	var sun := _battle("sunward")
	var select: Array = Battle.TIPS[0]
	check(select[0] == "select", "1: Moving and facing is the first card")
	var body: String = sun._tip_body(select)
	check(body.contains("Brace") and not body.contains("Glasswright") and sentences(body) <= 2, "1: a Sunward run reads Brace and no Glasswright rule")
	check(body.contains("Q or E") and body.contains("Enter") and body.contains("3 or more hexes"), "1: the move card covers move, turn, confirm and the 3-hex dodge")
	sun.tip_slot = "1:player:p1"
	sun._tutorial()
	check(sun.hud.last == "select" and sun.hud.last_body == body, "1: the shown card carries the tailored text")
	_free(sun)
	var glass := _battle("glasswrights")
	var gbody: String = glass._tip_body(select)
	check(gbody == Battle.TIP_SELECT_NO_BRACE and not gbody.contains("Brace"), "1: a Glasswright run never reads about Brace")
	_free(glass)
	var tbl := _tables()
	var base_evade := int(tbl.get("MOVE_BASE", {}).get("evadeAt", 3))
	var move_rules: Dictionary = tbl.get("MOVE_RULES", {})
	check(move_rules.size() == 6, "1: MOVE_RULES covers all 6 factions")
	for fac in move_rules.keys():
		var mr: Dictionary = move_rules[fac]
		var want := int(mr.get("evadeAt", base_evade))
		var fb := _battle(str(fac))
		var fbody: String = fb._tip_body(select)
		check(fbody.contains("Moving %d or more hexes" % want), "1: %s move card matches MOVE_RULES dodge distance (%d): %s" % [fac, want, fbody])
		_free(fb)
	var obj_cards: Array = Battle.TIPS.filter(func(t): return str(t[0]) == "objective")
	check(obj_cards.size() == 1 and not str(obj_cards[0][2]).to_lower().contains("round counter") and str(obj_cards[0][2]).contains("YOUR TURN"),
		"1: the objective card names YOUR TURN and rejects 'round counter'")
	var other := _battle("glasswrights")
	check(other._tip_body(Battle.TIPS[1]) == Battle.TIPS[1][2], "1: other cards are not rewritten by faction")
	_free(other)


func _check_command() -> void:
	# Battle 2, every earlier card done: Command is taught the first time it is ready.
	var b := _battle("sunward")
	b.tips = {"select": true, "target": true, "fired": true, "move": true, "threat": true, "close": true, "objective": true}
	b.api.n = 2
	b.api.command = true
	b.tip_slot = "2:player:p1"
	b._tutorial()
	check(b.hud.last == "resolve", "2: Battle 2 teaches Command when it is first ready")
	check(sentences(b.hud.last_body) <= 2 and not b.hud.last_body.contains("orange"), "2: the Command card is two plain sentences")
	_free(b)
	# Battle 2: the player gives Command before its card ever shows. Battle 3 must not teach it after the fact.
	var b2 := _battle("sunward")
	b2.tips = {"select": true, "target": true, "fired": true, "move": true, "threat": true, "close": true, "objective": true}
	b2._tip_completed({"t": "command", "side": "enemy", "id": "x", "tier": 1, "unit": "e1"})
	check(not b2.tips.has("resolve"), "2: an enemy Command does not retire the player's Command card")
	b2._tip_completed({"t": "command", "side": "player", "id": "x", "tier": 1, "unit": null})
	check(b2.tips.has("resolve"), "2: giving Command retires its card in the saved tips")
	var saved: Dictionary = b2.tips.duplicate()
	_free(b2)
	var b3 := _battle("sunward")
	b3.tips = saved
	b3.api.n = 3
	b3.api.command = true
	for slot in ["3:player:p1", "3:player:p2", "4:player:p1"]:
		b3.tip_slot = slot
		b3._tutorial()
	check(b3.hud.last != "resolve" and b3.tip_pending != "resolve", "2: a later battle never teaches a Command already used")
	_free(b3)
	# Giving Command while its card is on screen takes the card down too, and a spent Command never stays pending.
	var b4 := _battle("sunward")
	b4.tips = {"select": true, "target": true, "fired": true, "move": true, "threat": true, "close": true, "objective": true}
	b4.api.n = 2
	b4.api.command = true
	b4.tip_slot = "2:player:p1"
	b4._tutorial()
	check(b4.tip_current == "resolve" and b4.hud.tipcard != null, "2: the Command card is on screen before the order")
	b4._tip_completed({"t": "command", "side": "player", "id": "x", "tier": 0, "unit": null})
	check(b4.tip_current == "" and b4.hud.tipcard == null and b4.tips.has("resolve"), "2: giving Command dismisses its card on screen and retires it")
	_free(b4)
	var b5 := _battle("sunward")
	b5.tips = {"select": true, "target": true, "fired": true, "move": true, "threat": true, "close": true, "objective": true}
	b5.api.n = 2
	b5.api.command = false
	b5.tip_pending = "resolve"
	b5.tip_slot = "2:player:p1"
	b5._tutorial()
	check(b5.tip_pending != "resolve" and b5.hud.last != "resolve", "2: a Command no longer ready drops its waiting card")
	_free(b5)
	# The Command card names the real button when the admiral's Command has its own name.
	var b6 := _battle("sunward")
	b6.api = LabelAPI.new()
	var rbody: String = b6._tip_body(Battle.TIPS[Battle.TIPS.size() - 1])
	check(Battle.TIPS[Battle.TIPS.size() - 1][0] == "resolve" and rbody.contains("Fire for effect [C]") and sentences(rbody) <= 2 and not rbody.contains("stronger each round"),
		"2: the Command card names the real button in two sentences: " + rbody)
	_free(b6)
	# The confirm toast names the real button.
	var toast: String = Battle._command_confirm_toast("Fire for effect")
	check(toast == "Press Fire for effect again to give the order." and not toast.contains("Click Command again"), "2: the confirm toast names the Command button: " + toast)
	var src := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")
	check(not src.contains("Click Command again"), "2: no 'Click Command again' toast is left in battle.gd")


func _check_rout() -> void:
	var b := _battle("sunward")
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
	check(Battle.RELAY_RULE.contains("or break their fleet") and Battle.RELAY_RULE.contains("Wings do not count") and not Battle.RELAY_RULE.contains("fighters") and sentences(Battle.RELAY_RULE) <= 2,
		"3: the relay rule names Wings and 'or break their fleet' in at most two sentences")
	var rt = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	var enc: Dictionary = rt["tables"]["ENCOUNTERS"]
	check(str(enc["hold"]["d"]).contains("break their fleet") and str(enc["break"]["d"]).contains("break their fleet"), "3: the Relay and Breakthrough briefings mention breaking their fleet")
	var lsrc := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")
	check(lsrc.contains("Or break their fleet to win."), "3: the map key adds 'Or break their fleet to win.' for Relay and Breakthrough")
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
	v.setup(view, {"admiral": "vex", "fac": "sunward", "seed": seed, "run_key": run_key})
	v.rounds_seen = 6
	return v


func _check_voice() -> void:
	check(VOICE.mourns("Good shooting, everyone. Stand down to watch condition, get welders moving, and check casualties."), "4: Vex's casualty line counts as mourning")
	check(VOICE.mourns("Ugly win, half our bulkheads venting smoke. Patch the leaks and write down who didn't make it."), "4: the bloody outcome line counts as mourning")
	check(not VOICE.mourns("Lane's clear. Cycle down the radiators and pull any intact parts off those wrecks."), "4: a plain win line is clean")
	var bloody: Array = VOICE.new().S["outcome"]["sunward"]["win_bloody"]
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
	check(bad == 0, "4: a zero-loss win with the flagship at 10%% hull never mourns (%d bad lines)" % bad)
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
	# Every faction (ported from Arm B): a zero-loss win with a battered flagship never picks the bloody or last-stand pools
	# nor the #3878 casualty wording. (mourns() is the admiral-pool filter; win_clean lines such as Kassar's "zero
	# casualties" rightly celebrate no losses, so this sweep checks the pools and phrases, not that filter.)
	var sit: Dictionary = VOICE.new().S
	var facs := {"sunward": "vex", "meridian": "kassar", "hullbreakers": "grax", "chorus": "matriarch", "glasswrights": "aelith", "eclipse": "khepra"}
	var bad_fac: Array = []
	var last_stand_all := {}
	for fac in facs:
		var pools: Array = []
		pools.append_array(sit["outcome"][fac]["win_bloody"])
		pools.append_array(sit["outcome"][fac]["win_last_stand"])
		for t in sit["outcome"][fac]["win_last_stand"]:
			last_stand_all[str(t)] = true
		for seed in 20:
			var vf := VOICE.new()
			vf.setup({"units": [
				{"id": "p1", "side": "player", "flagship": true, "hp": 10, "maxHp": 100, "name": "Cold Watch"},
				{"id": "p2", "side": "player", "hp": 40, "maxHp": 50, "name": "Vigil"},
				{"id": "e1", "side": "enemy", "hp": 0, "maxHp": 100, "name": "Picket"}]},
				{"admiral": facs[fac], "fac": fac, "seed": seed, "run_key": "zero:%s:%d" % [fac, seed]})
			vf.rounds_seen = 5
			vf.end_lost = 0
			var fl: String = vf.closing(true)
			var low := fl.to_lower()
			if pools.any(func(t): return fl.contains(str(t))) or low.contains("didn't make it") or low.contains("check casualties") or low.contains("casualty ledger"):
				bad_fac.append("%s/%d: %s" % [fac, seed, fl])
	check(bad_fac.is_empty(), "4: a zero-loss win never mourns in any of the six factions %s" % str(bad_fac.slice(0, 3)))
	# A Breakthrough ship that jumped clear is not a loss: one ship left on the board is no last stand.
	var ve := VOICE.new()
	ve.setup({"units": [
		{"id": "p1", "side": "player", "flagship": true, "hp": 80, "maxHp": 100, "name": "Cold Watch"},
		{"id": "p2", "side": "player", "hp": 50, "maxHp": 50, "name": "Vigil"}]},
		{"admiral": "vex", "fac": "sunward", "seed": 7, "run_key": "break_zero"})
	ve.rounds_seen = 5
	ve.on_event({"t": "fled", "unit": "p2", "why": "exit"})
	ve.end_lost = 0
	var el: String = ve.closing(true)
	check(not last_stand_all.keys().any(func(t): return el.contains(str(t))) and not VOICE.mourns(el), "4: a ship that jumped clear never triggers a last stand: " + el)


func _check_end_card() -> void:
	# The real HUD: a won battle shows exactly one VICTORY heading, on the end card, with the banner cleared.
	var eb := EndBattle.new()
	var real_hud := HUD.new()
	var sfx := SilentSfx.new()
	var da := SilentDeathAudio.new()
	eb.external = true
	eb.in_campaign = true
	eb.hud = real_hud
	eb.api = EndAPI.new()
	eb.sfx = sfx
	eb.death_audio = da
	eb.V = {"round": 3, "obj": {"type": "hold", "score": 1, "escore": 0}, "endCause": "enemy_gone", "units": [
		{"id": "p1", "side": "player", "dead": false, "fled": false, "squadron": false},
		{"id": "e1", "side": "enemy", "dead": true, "fled": false, "squadron": false}]}
	eb.add_child(real_hud)
	eb.add_child(sfx)
	eb.add_child(da)
	root.add_child(eb)
	eb.set_process(false)
	eb.set_physics_process(false)
	await process_frame
	await eb._end_flow()
	await process_frame
	var modal_up: bool = is_instance_valid(real_hud.endcard)
	var victory_labels := 0
	if modal_up:
		for node in real_hud.endcard.find_children("*", "Label", true, false):
			if (node as Label).text.strip_edges().to_upper() == "VICTORY":
				victory_labels += 1
	check(modal_up and victory_labels == 1 and real_hud.banner_lbl.text == "",
		"3: a won battle shows one VICTORY heading on the end card and clears the banner (modal=%s labels=%d banner='%s')" % [modal_up, victory_labels, real_hud.banner_lbl.text])
	eb.queue_free()
	await process_frame


func _run() -> void:
	_check_tips()
	_check_command()
	_check_rout()
	_check_voice()
	await _check_end_card()
	print("first10min_onboarding_check: %s (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)
