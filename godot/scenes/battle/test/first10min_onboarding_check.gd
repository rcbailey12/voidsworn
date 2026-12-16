extends SceneTree
# Issue 4042: First-10-Minutes Onboarding Flow, Tips, Rout Victory Clarity & Zero-Loss Voice Gate.
#   godot --headless --path godot --script res://scenes/battle/test/first10min_onboarding_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const HUD := preload("res://ui/battle/hud.gd")
const VOICE := preload("res://story/battle_voice.gd")

var failures := 0


class ProbeBattle extends "res://scenes/battle/battle.gd":
	func _ready() -> void: pass
	func wait(_ms: float, _skippable_cut := false) -> void: pass
	func _play_log_out(_res: String) -> void: pass
	func _save_opts() -> void: pass
	func _refresh_ui() -> void: pass


class ProbeHUD extends CanvasLayer:
	var tipcard: PanelContainer
	var last_id := ""
	var last_title := ""
	var last_body := ""
	var toasts: Array = []

	func show_tipcard(id: String, title: String, body: String) -> void:
		last_id = id
		last_title = title
		last_body = body
		if tipcard != null:
			tipcard.free()
		tipcard = PanelContainer.new()

	func hide_tipcard() -> void:
		if tipcard != null:
			tipcard.free()
		tipcard = null

	func toast(text: String) -> void:
		toasts.append(text)


class ProbeAPI extends RefCounted:
	var version := 1
	var phase := "player"
	var battle_n := 1
	var cmd_ready := true
	var cmd_label := "Fire for effect"
	var outcome := "win"

	func teaching_info() -> Dictionary:
		return {"battle": battle_n, "event": null, "arrived": false}

	func can_command() -> bool:
		return cmd_ready

	func command_info() -> Dictionary:
		return {"label": cmd_label, "power": 1, "effect": "+15% damage", "next": "+25% damage", "used": not cmd_ready, "rider": ""}

	func unit(id: String) -> Dictionary:
		return {"id": id, "weapons": []}

	func can_fire(_id: String, _wi: int, _target: String) -> bool:
		return false

	func ui_info(_id: String) -> Dictionary:
		return {"weapons": [], "board": [], "ram": null}

	func battle_result() -> String:
		return outcome


class SilentSfx extends Node:
	func sting(_win: bool, _parent = null) -> void: pass
	func explosion_pending() -> bool: return false


class SilentDeathAudio extends Node:
	var deaths: Array = []


func _init() -> void:
	GUARD.arm(self, "first10min_onboarding_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if ok:
		print("ok    ", message)
	else:
		failures += 1
		printerr("FAIL  ", message)


static func _sentence_count(text: String) -> int:
	var trimmed := text.strip_edges()
	if trimmed == "":
		return 0
	var count := 0
	for i in trimmed.length():
		var ch := trimmed[i]
		if ch == "." or ch == "!" or ch == "?":
			count += 1
	return maxi(1, count)


func _run() -> void:
	_check_tips_copy_and_faction()
	_check_command_timing_and_toast()
	await _check_rout_victory_and_single_header()
	_check_zero_loss_voice_gate()
	print("first10min_onboarding_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(1 if failures > 0 else 0)


func _check_tips_copy_and_faction() -> void:
	var long_tips: Array = []
	var dash_tips: Array = []
	for t in BATTLE.TIPS:
		var body := str(t[2])
		if _sentence_count(body) > 2:
			long_tips.append("%s (%d)" % [t[0], _sentence_count(body)])
		if body.contains("\u2014") or body.contains("\u2013"):
			dash_tips.append(str(t[0]))
	_check(long_tips.is_empty(), "all Battle.TIPS are <= 2 crisp sentences (%s)" % str(long_tips))
	_check(dash_tips.is_empty(), "all Battle.TIPS contain zero em/en dashes (%s)" % str(dash_tips))

	var ct = JSON.parse_string(FileAccess.get_file_as_string("res://campaign/data/campaign_tables.json"))
	var ct_tips: Array = ct["tables"]["TIPS"] if ct is Dictionary else []
	var ct_long: Array = []
	var ct_dash: Array = []
	for t in ct_tips:
		var body := str(t[2])
		if _sentence_count(body) > 2:
			ct_long.append("%s (%d)" % [t[0], _sentence_count(body)])
		if body.contains("\u2014") or body.contains("\u2013"):
			ct_dash.append(str(t[0]))
	_check(not ct_tips.is_empty() and ct_long.is_empty() and ct_dash.is_empty(),
		"all campaign_tables.json TIPS are <= 2 sentences with no dashes (long=%s dash=%s)" % [str(ct_long), str(ct_dash)])

	var b := ProbeBattle.new()
	var hud := ProbeHUD.new()
	var api := ProbeAPI.new()
	b.hud = hud
	b.api = api
	b.tip_handed = true
	b.tip_slot = "1:player:p1"
	b.V = {"round": 1, "obj": {"type": "rout"}, "units": [
		{"id": "p1", "side": "player", "fac": "voidsworn", "dead": false, "squadron": false, "activated": false, "active": false}]}
	b.VU = {"p1": b.V["units"][0]}
	b.sel = "p1"
	b._tutorial()
	_check(hud.last_id == "select" and _sentence_count(hud.last_body) <= 2 and not hud.last_body.to_lower().contains("glasswright"),
		"Sunward Moving and facing is <= 2 sentences and omits Glasswrights (got: %s)" % hud.last_body)
	b.V["units"][0]["fac"] = "ithar"
	var ithar_body: String = b._tip_body("select", str(BATTLE.TIPS[0][2]))
	_check(_sentence_count(ithar_body) <= 2 and ithar_body.contains("Glasswright ships cannot Brace."),
		"Glasswright Moving and facing stays <= 2 sentences and includes no-Brace rule (got: %s)" % ithar_body)
	hud.hide_tipcard()
	hud.free()
	b.free()


func _check_command_timing_and_toast() -> void:
	# 1. Using Command in Battle 2 retires resolve so it never fires retroactively in Battle 3.
	var b := ProbeBattle.new()
	var hud := ProbeHUD.new()
	var api := ProbeAPI.new()
	b.hud = hud
	b.api = api
	b.tip_handed = true
	b.tips = {"start": true, "turns": true, "select": true, "target": true, "fired": true, "move": true, "threat": true}
	b.V = {"round": 1, "obj": {"type": "rout"}, "units": [
		{"id": "p1", "side": "player", "fac": "voidsworn", "dead": false, "squadron": false, "activated": false, "active": false}]}
	b.VU = {"p1": b.V["units"][0]}
	b.sel = "p1"

	api.battle_n = 1
	api.cmd_ready = true
	b.tip_slot = "1:player:p1"
	b._tutorial()
	_check(hud.tipcard == null, "Battle 1 does not interrupt Turn 1 with Admiral's Command")

	# Player fires Command in Battle 1/2 before tip appears -> must retire resolve permanently.
	b._tip_completed({"t": "command", "side": "player", "id": "barrage", "tier": 0, "unit": null})
	_check(b.tips.has("resolve"), "completed player command event retires resolve tip")
	api.battle_n = 3
	api.cmd_ready = true
	b.tip_slot = "1:player:p2"
	b._tutorial()
	_check(hud.tipcard == null and hud.last_id != "resolve", "Admiral's Command never triggers retroactively in Battle 3 after prior use")

	# 2. When Command was NOT used yet, resolve surfaces cleanly in Battle 2 when ready, naming the actual button.
	b.tips.erase("resolve")
	b.tip_dismissed.clear()
	api.battle_n = 2
	api.cmd_ready = true
	b.tip_slot = "1:player:p3"
	b._tutorial()
	_check(hud.last_id == "resolve" and _sentence_count(hud.last_body) <= 2 and hud.last_body.contains("Fire for effect"),
		"Admiral's Command surfaces cleanly in Battle 2 naming the real Command label (got: %s)" % hud.last_body)

	# 3. Confirmation toast names the real Command label and never says "Click Command again".
	var toast_text: String = b._command_confirm_toast()
	_check(toast_text.contains("Fire for effect") and not toast_text.contains("Click Command again"),
		"confirm toast names the real Command button and never says Click Command again (got: %s)" % toast_text)
	b.add_child(hud)
	root.add_child(b)
	b.set_process(false)
	b.set_physics_process(false)
	b._on_action("command", null)
	_check(hud.toasts.size() == 1 and str(hud.toasts[0]) == toast_text and not str(hud.toasts[0]).contains("Click Command again"),
		"first command press emits the clean confirmation toast (%s)" % str(hud.toasts))
	hud.hide_tipcard()
	b.queue_free()


func _check_rout_victory_and_single_header() -> void:
	var b := ProbeBattle.new()
	b.V = {"round": 4, "obj": {"type": "hold", "score": 1, "escore": 0}, "endCause": "enemy_gone", "units": []}
	var hold_obj: String = b._objective()
	var hold_gone: String = b._end_cause_line()
	b.V["endCause"] = "rout"
	var hold_rout: String = b._end_cause_line()
	_check(hold_obj.contains("or break their fleet"), "Relay objective states 'or break their fleet' (got: %s)" % hold_obj)
	_check(hold_gone.contains("Enemy fleet broken") and hold_rout.contains("Enemy fleet broken"),
		"Relay rout/enemy_gone victory reasons clearly state Enemy fleet broken (gone='%s', rout='%s')" % [hold_gone, hold_rout])
	_check(BATTLE.RELAY_RULE.contains("or break their fleet") and BATTLE.RELAY_RULE.count(".") == 1,
		"RELAY_RULE states 'or break their fleet' in one sentence")

	b.V = {"round": 4, "obj": {"type": "break", "out": 0, "need": 2}, "endCause": "enemy_gone", "units": []}
	var break_obj: String = b._objective()
	var break_gone: String = b._end_cause_line()
	b.V["endCause"] = "rout"
	var break_rout: String = b._end_cause_line()
	_check(break_obj.contains("or break their fleet"), "Breakthrough objective states 'or break their fleet' (got: %s)" % break_obj)
	_check(break_gone.contains("Enemy fleet broken") and break_rout.contains("Enemy fleet broken"),
		"Breakthrough rout/enemy_gone victory reasons clearly state Enemy fleet broken (gone='%s', rout='%s')" % [break_gone, break_rout])

	var ct = JSON.parse_string(FileAccess.get_file_as_string("res://campaign/data/campaign_tables.json"))
	var enc: Dictionary = ct["tables"]["ENCOUNTERS"]
	_check(str(enc["hold"]["d"]).to_lower().contains("break their fleet") and str(enc["break"]["d"]).to_lower().contains("break their fleet"),
		"campaign_tables.json ENCOUNTERS hold and break mention breaking their fleet")
	b.free()

	# Real HUD + _end_flow: no duplicate VICTORY banner left visible over the end card.
	var eb := ProbeBattle.new()
	var real_hud := HUD.new()
	var api := ProbeAPI.new()
	var sfx := SilentSfx.new()
	var da := SilentDeathAudio.new()
	eb.external = true
	eb.in_campaign = true
	eb.hud = real_hud
	eb.api = api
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
	var banner_cleared: bool = real_hud.banner_lbl.text == "" and is_zero_approx(real_hud.banner_lbl.modulate.a)
	var modal_up: bool = is_instance_valid(real_hud.endcard)
	var victory_labels := 0
	if modal_up:
		for node in real_hud.endcard.find_children("*", "Label", true, false):
			if (node as Label).text.strip_edges().to_upper() == "VICTORY":
				victory_labels += 1
	_check(modal_up and victory_labels == 1 and banner_cleared,
		"battle end shows exactly one VICTORY header with banner cleared (modal=%s labels=%d banner='%s' a=%.2f)" % [
			modal_up, victory_labels, real_hud.banner_lbl.text, real_hud.banner_lbl.modulate.a])
	eb.queue_free()
	await process_frame


func _check_zero_loss_voice_gate() -> void:
	var sit: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://story/data/situations.json"))
	var bloody_set := {}
	var last_stand_set := {}
	for fac in sit["outcome"]:
		for line in sit["outcome"][fac]["win_bloody"]:
			bloody_set[str(line)] = true
		for line in sit["outcome"][fac]["win_last_stand"]:
			last_stand_set[str(line)] = true

	# Exact #3878 repro: 0 ships lost, flagship heavily damaged (< 35% HP), round 5 -> NEVER win_bloody or casualty wording.
	var facs := {
		"voidsworn": ["vex", "Admiral Roderic Vex"],
		"hegemony": ["kassar", "First Admiral Ilsa Kassar"],
		"corsair": ["grax", "First Claw Dorrin Nine-Weld"],
		"chorus": ["matriarch", "Brood-Sovereign"],
		"ithar": ["aelith", "Tamsa of the Clear Aperture"],
		"deathless": ["khepra", "Archon Khepra"],
	}
	var bad_zero: Array = []
	for fac in facs:
		var adm: String = facs[fac][0]
		var aname: String = facs[fac][1]
		for seed_i in 20:
			var v = VOICE.new()
			var view := {"units": [
				{"id": "p1", "side": "player", "flagship": true, "hp": 10, "maxHp": 100, "name": "Cold Watch"},
				{"id": "p2", "side": "player", "hp": 40, "maxHp": 50, "name": "Vigil"},
				{"id": "e1", "side": "enemy", "hp": 0, "maxHp": 100, "name": "Picket"}]}
			v.setup(view, {"admiral": adm, "admiral_name": aname, "fac": fac, "kind": "battle",
				"enemy_fac": "hegemony", "sector": 1, "seed": seed_i, "run_key": "zero:%s:%d" % [fac, seed_i], "nem": null})
			v.rounds_seen = 5
			var line: String = v.closing(true, 0)
			for bl in bloody_set:
				if line.contains(bl):
					bad_zero.append("%s/%d bloody: %s" % [fac, seed_i, line])
			for ls in last_stand_set:
				if line.contains(ls):
					bad_zero.append("%s/%d last_stand: %s" % [fac, seed_i, line])
			var low := line.to_lower()
			if low.contains("didn't make it") or low.contains("check casualties") or low.contains("casualty ledger"):
				bad_zero.append("%s/%d casualty: %s" % [fac, seed_i, line])
	_check(bad_zero.is_empty(), "zero-loss win with low flagship HP never plays bloody/casualty voice across all 6 factions (%s)" % str(bad_zero.slice(0, 4)))

	# Breakthrough escape with 0 losses: alive_n == 1 after ship 1 exited -> NEVER win_last_stand.
	var vb = VOICE.new()
	vb.setup({"units": [
		{"id": "p1", "side": "player", "flagship": true, "hp": 80, "maxHp": 100, "name": "Cold Watch"},
		{"id": "p2", "side": "player", "hp": 50, "maxHp": 50, "name": "Vigil"}]},
		{"admiral": "vex", "admiral_name": "Admiral Roderic Vex", "fac": "voidsworn", "kind": "battle",
			"enemy_fac": "hegemony", "sector": 1, "seed": 7, "run_key": "break_zero", "nem": null})
	vb.rounds_seen = 5
	vb.on_event({"t": "fled", "unit": "p2", "why": "exit"})
	var break_line: String = vb.closing(true, 0)
	var break_ls := false
	for ls in last_stand_set:
		if break_line.contains(ls):
			break_ls = true
	_check(not break_ls, "Breakthrough escape with 0 losses never triggers win_last_stand (got: %s)" % break_line)

	# With actual losses > 0 and low flagship HP, win_bloody still works.
	var vl = VOICE.new()
	vl.setup({"units": [
		{"id": "p1", "side": "player", "flagship": true, "hp": 10, "maxHp": 100, "name": "Cold Watch"},
		{"id": "p2", "side": "player", "hp": 50, "maxHp": 50, "name": "Vigil"},
		{"id": "p3", "side": "player", "hp": 50, "maxHp": 50, "name": "Lance"}]},
		{"admiral": "vex", "admiral_name": "Admiral Roderic Vex", "fac": "voidsworn", "kind": "battle",
			"enemy_fac": "hegemony", "sector": 1, "seed": 11, "run_key": "bloody_real", "nem": null})
	vl.rounds_seen = 5
	vl.on_event({"t": "death", "unit": "p2"})
	var bloody_line: String = vl.closing(true)
	var got_bloody := false
	for bl in bloody_set:
		if bloody_line.contains(bl):
			got_bloody = true
	_check(got_bloody, "win with losses > 0 and damaged flagship still selects win_bloody (got: %s)" % bloody_line)
