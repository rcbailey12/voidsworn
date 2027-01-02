extends SceneTree
## Issue 5392 (Wave A Feel & Readability Pack):
##   1. Delayed Hesitation Tip Fallback (Tech #1/#8/#9):
##      - Self-evident tips (select, target, fired in battle; c_map, c_reward, c_shipyard in campaign)
##        wait 15.0 to 20.0 s (16.0 s) of player hesitation, triggering a subtle visual pulse on legal
##        hexes, targets or primary buttons first before showing the prose tip card.
##      - Hazard and rule tips (flagship, close/Ram, reinforce_warn, objective, resolve, c_clock) remain immediate.
##      - Reduce Motion / Reduce Flashing hold a steady non-oscillating cue; player actions reset hesitation;
##        programmatic test entrypoints stay synchronous.
##   2. Diegetic Compact Floats (Tech #5):
##      - "Shields down" and "Fire on deck" route cleanly through Battle.float_words("compact", ...),
##        dropping redundant prose once visual/audio cues read clearly while always preserving numeric
##        shield/hull damage, critical indicators, section losses and hit odds.
##   3. Seeded differential / property sweep across float modes, hesitation schedules and comfort settings.
## Run: godot --headless --path godot --script res://ui/battle/test/wave_a_feel_readability_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const BATTLE_SCENE := preload("res://scenes/battle/battle.tscn")
const Teaching := preload("res://ui/campaign/campaign_tips.gd")
const HUD := preload("res://ui/battle/hud.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Board := preload("res://render/board.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const StaticCaches := preload("res://render/static_caches.gd")
const MINUS := "\u2212"

var checks := 0
var fails := 0


class QuietBattle extends "res://scenes/battle/battle.gd":
	func _save_opts() -> void:
		pass


class FakeHUD extends CanvasLayer:
	var tipcard: PanelContainer
	var last := ""
	var shown: Array = []

	func show_tipcard(id: String, _title: String, _body: String) -> void:
		last = id
		shown.append(id)
		if tipcard != null:
			tipcard.free()
		tipcard = PanelContainer.new()

	func hide_tipcard() -> void:
		if tipcard != null:
			tipcard.free()
		tipcard = null


class FakeAPI extends RefCounted:
	var version := 1
	var phase := "player"
	var n := 1
	var target := false
	var close := false
	var command := false
	var arrived := false
	var event = null

	func teaching_info() -> Dictionary:
		return {"battle": n, "event": event, "arrived": arrived}

	func can_command() -> bool:
		return command

	func unit(id: String) -> Dictionary:
		return {"id": id, "weapons": [{}] if id == "p1" else []}

	func can_fire(_id: String, _wi: int, _target: String) -> bool:
		return target

	func ui_info(_id: String) -> Dictionary:
		return {"weapons": [{"targets": [{"can": target}]}], "ram": {} if close else null}


class FakeCampaign extends RefCounted:
	var persist_on := true
	var fixed_clock := false
	var RUN := {"stats": {"battles": 0}}
	var events: Array = []

	func _is_chorus() -> bool:
		return false

	func tel(ev: String, data: Dictionary) -> void:
		events.append({"ev": ev, "data": data})

	func persist_save() -> void:
		pass


func _init() -> void:
	GUARD.arm(self, "wave_a_feel_readability_check", 120.0)
	_run.call_deferred()


func check(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		printerr("FAIL: " + label)


func _frames(n := 3) -> void:
	for _i in n:
		await process_frame


func _reset_tips_mem() -> void:
	Teaching._opts = {"tips": {"start": true, "turns": true}, "tipsOff": false}
	Teaching._opts_loaded = true
	Teaching._opts_migrate = false


func _make_unit_battle(hesitate := true) -> QuietBattle:
	var b := QuietBattle.new()
	b.hud = FakeHUD.new()
	b.api = FakeAPI.new()
	b.tips_off = false
	b.tip_hesitation_active = hesitate
	b.V = {"round": 1, "obj": {"type": "rout"}, "units": [
		{"id": "p1", "side": "player", "fac": "sunward", "dead": false, "squadron": false, "activated": false, "active": false, "shMax": 20.0},
		{"id": "e1", "side": "enemy", "fac": "meridian", "dead": false, "active": false, "shMax": 20.0}]}
	b.VU = {"p1": b.V.units[0], "e1": b.V.units[1]}
	b.sel = "p1"
	b.tips = {"start": true, "turns": true}
	b.tip_handed = true
	b.tip_slot = "1:player:p1"
	return b


func _free_unit_battle(b: QuietBattle) -> void:
	b.hud.hide_tipcard()
	b.hud.free()
	b.free()


func _check_battle_hesitation() -> void:
	check(Battle.TIP_HESITATION_DELAY_S >= 15.0 and Battle.TIP_HESITATION_DELAY_S <= 20.0,
		"battle hesitation delay sits in 15.0..20.0 s window (%.1f)" % Battle.TIP_HESITATION_DELAY_S)
	check(Battle.TIP_HESITATION_PULSE_S > 0.0 and Battle.TIP_HESITATION_PULSE_S < Battle.TIP_HESITATION_DELAY_S,
		"battle pulse starts before prose fallback (%.1f < %.1f)" % [Battle.TIP_HESITATION_PULSE_S, Battle.TIP_HESITATION_DELAY_S])
	Engine.time_scale = 40.0
	var scaled_real: float = Battle._tip_real_dt(0.64)
	var hitch_real: float = Battle._tip_real_dt(400.0)
	Engine.time_scale = 1.0
	check(is_equal_approx(scaled_real, 0.016) and is_equal_approx(hitch_real, 0.1),
		"battle hesitation real_dt unscales Engine.time_scale and clamps load hitches (%.4f, %.4f)" % [scaled_real, hitch_real])

	# 1a. Self-evident "select": delayed, pulses first, resets on player action, then pops at 16.0 s.
	var b := _make_unit_battle(true)
	b._tutorial()
	check(b.tip_pending == "select" and b.hud.tipcard == null and b.tip_pulse_id == "",
		"battle select: waits at t=0 without prose card or premature pulse")
	b._step_tip_hesitation(2.5)
	check(b.tip_pulse_id == "" and b.tip_pulse_strength == 0.0 and b.hud.tipcard == null,
		"battle select: quiet during initial 2.5 s before pulse threshold")
	b._step_tip_hesitation(1.5)
	check(b.tip_pulse_id == "select" and b.tip_pulse_strength > 0.0 and b.hud.tipcard == null,
		"battle select: pulses legal move hexes at 4.0 s while prose card stays hidden")
	check(not b._tip_reach_color().is_equal_approx(Battle.REACH_C),
		"battle select: reach hex color shifts subtly during pulse")
	b._tip_note_player_action()
	check(b.tip_hesitation_t == 0.0 and b.tip_pulse_id == "" and b.tip_pulse_strength == 0.0 and b._tip_reach_color().is_equal_approx(Battle.REACH_C),
		"battle select: player action resets hesitation clock and restores base reach hex color")
	b._step_tip_hesitation(15.5)
	check(b.tip_pulse_id == "select" and b.tip_pulse_strength > 0.0 and b.hud.tipcard == null,
		"battle select: still pulsing without prose card at 15.5 s")
	b._step_tip_hesitation(0.6)
	check(b.tip_current == "select" and b.hud.last == "select" and b.tip_pulse_id == "" and b.tip_pulse_strength == 0.0,
		"battle select: prose fallback appears once hesitation crosses 16.0 s and clears pulse")
	_free_unit_battle(b)

	# 1b. Completing the move during hesitation retires "select" without ever popping prose.
	b = _make_unit_battle(true)
	b._tutorial()
	b._step_tip_hesitation(5.0)
	check(b.tip_pulse_id == "select" and b.hud.tipcard == null, "battle select: pulsing before player moves")
	b._tip_completed({"t": "move", "unit": "p1"})
	check(b.tips.has("select") and b.hud.shown.is_empty() and b.tip_pulse_id == "" and b.tip_pending == "",
		"battle select: moving during pulse retires tip without ever popping prose card")
	_free_unit_battle(b)

	# 1c. Self-evident "target": delays, pulses target fill, then pops at 16.0 s.
	b = _make_unit_battle(true)
	b.tips["select"] = true
	b.api.target = true
	b._tutorial()
	check(b.tip_pending == "target" and b.hud.tipcard == null, "battle target: waits at t=0")
	b._step_tip_hesitation(4.0)
	check(b.tip_pulse_id == "target" and b.tip_pulse_strength > 0.0 and b._tip_target_fill_color().a > 0.0 and b.hud.tipcard == null,
		"battle target: pulses target fill at 4.0 s while prose stays hidden")
	b._step_tip_hesitation(12.2)
	check(b.tip_current == "target" and b.hud.last == "target" and b.tip_pulse_id == "",
		"battle target: prose fallback pops after 16.0 s")
	_free_unit_battle(b)

	# 1d. Self-evident "fired": delays, pulses button cue, then pops at 16.0 s.
	b = _make_unit_battle(true)
	b.tips["select"] = true
	b.tips["target"] = true
	b.tip_shot = true
	b._tutorial()
	check(b.tip_pending == "fired" and b.hud.tipcard == null, "battle fired: waits at t=0")
	b._step_tip_hesitation(4.5)
	check(b.tip_pulse_id == "fired" and b.tip_pulse_strength > 0.0 and b.hud.tipcard == null,
		"battle fired: pulses action cue at 4.5 s while prose stays hidden")
	b._step_tip_hesitation(12.0)
	check(b.tip_current == "fired" and b.hud.last == "fired" and b.tip_pulse_id == "",
		"battle fired: prose fallback pops after 16.0 s")
	_free_unit_battle(b)

	# 1e. Reduce Motion and Reduce Flashing hold a steady cue with zero oscillation.
	for flag_name in ["reduce_motion", "reduce_flashing"]:
		b = _make_unit_battle(true)
		b.set(flag_name, true)
		b._tutorial()
		var samples: Array[float] = []
		for _s in 6:
			b._step_tip_hesitation(0.7)
			if b.tip_hesitation_t >= b.tip_hesitation_pulse_at:
				samples.append(b.tip_pulse_strength)
		var steady := not samples.is_empty() and samples.all(func(v: float) -> bool: return is_equal_approx(v, Battle.TIP_PULSE_CALM))
		check(steady, "battle %s: hesitation cue stays steady without flashing (%s)" % [flag_name, str(samples)])
		_free_unit_battle(b)

	# 1f. Hazard and rule tips stay immediate (0.0 s) and preempt waiting self-evident tips.
	# Flagship fight:
	b = _make_unit_battle(true)
	b._tutorial()
	check(b.tip_pending == "select" and b.hud.tipcard == null, "hazard preemption setup: select waiting")
	b.boss_fight = true
	b._tutorial()
	check(b.tip_current == "flagship" and b.hud.last == "flagship", "hazard flagship: pops immediately at 0.0 s even while select waited")
	_free_unit_battle(b)

	# Ram (close):
	b = _make_unit_battle(true)
	b._tutorial()
	b.api.n = 2
	b.api.close = true
	b.api.version += 1
	b._tutorial()
	check(b.tip_current == "close" and b.hud.last == "close", "hazard Ram (close): pops immediately at 0.0 s")
	_free_unit_battle(b)

	# Reinforcements warning (with threat already seen so reinforce_warn is next):
	b = _make_unit_battle(true)
	b.tips["threat"] = true
	b._tutorial()
	b.api.n = 2
	b.V["round"] = 2
	b.api.event = {"k": "reinf_enemy", "warnR": 2, "r": 4}
	b._tutorial()
	check(b.tip_current == "reinforce_warn" and b.hud.last == "reinforce_warn",
		"hazard reinforce_warn: pops immediately at 0.0 s")
	_free_unit_battle(b)

	# Objective & Command:
	b = _make_unit_battle(true)
	b.tips["threat"] = true
	b.api.n = 2
	b.V["obj"] = {"type": "hold"}
	b._tutorial()
	check(b.tip_current == "objective" and b.hud.last == "objective", "rule objective: pops immediately at 0.0 s")
	_free_unit_battle(b)

	# 1g. Stale tip_card_old dismisses cleanly when a hesitating self-evident tip supersedes it on the next ship.
	b = _make_unit_battle(true)
	b.boss_fight = true
	b._tutorial()
	check(b.tip_current == "flagship" and b.hud.tipcard != null, "stale card setup: flagship card up on ship 1")
	b.boss_fight = false
	b.tip_slot = "1:player:p2"
	b._tip_turn_passed()
	check(b.tip_card_old, "stale card setup: turn passing marks tip_card_old")
	b._tutorial()
	check(b.tip_current == "" and b.hud.tipcard == null and not b.tip_card_old and b.tip_pending == "select",
		"stale tip_card_old: superseded immediately when next ship's self-evident tip enters hesitation")
	_free_unit_battle(b)


func _check_campaign_hesitation() -> void:
	check(Teaching.HESITATION_DELAY_S >= 15.0 and Teaching.HESITATION_DELAY_S <= 20.0,
		"campaign hesitation delay sits in 15.0..20.0 s window (%.1f)" % Teaching.HESITATION_DELAY_S)
	check(Teaching.SELF_EVIDENT_IDS == ["c_map", "c_reward", "c_shipyard"],
		"campaign self-evident ids match spec (%s)" % str(Teaching.SELF_EVIDENT_IDS))

	# 2a. Self-evident c_map, c_reward, c_shipyard hesitate in live persistent campaign mode.
	for row in [["map|1", "c_map"], ["reward|1", "c_reward"], ["shipyard|1", "c_shipyard"]]:
		_reset_tips_mem()
		var fc := FakeCampaign.new()
		var t := Teaching.new()
		t.set_process(false)
		t.hesitation_enabled = true
		root.add_child(t)
		t.bind(fc)
		t.open_screen(row[0], [row[1]])
		check(t.current == "" and t.pending_id == row[1] and t.pulse_id == "",
			"campaign %s: waits at t=0 without popping prose card" % row[1])
		t.step_hesitation(2.0)
		check(t.current == "" and t.pulse_id == "", "campaign %s: quiet before pulse threshold" % row[1])
		t.step_hesitation(2.0)
		check(t.current == "" and t.pulse_id == row[1] and t.pulse_strength > 0.0,
			"campaign %s: pulses at 4.0 s while prose stays hidden" % row[1])
		t.set_context(true)
		t.step_hesitation(20.0)
		check(t.current == "" and t.pulse_id == "", "campaign %s: pauses hesitation while covered by overlay" % row[1])
		t.set_context(false)
		t.note_player_action()
		check(t.hesitation_t == 0.0 and t.pulse_id == "", "campaign %s: player action resets hesitation" % row[1])
		t.step_hesitation(15.5)
		check(t.current == "" and t.pulse_id == row[1], "campaign %s: still pulsing at 15.5 s" % row[1])
		t.step_hesitation(0.6)
		check(t.current == row[1] and t.pending_id == "" and t.pulse_id == "",
			"campaign %s: prose card appears at 16.1 s and clears pulse" % row[1])
		t.queue_free()
		await _frames(1)

	# 2b. Jumping on the map before hesitation completes retires c_map with no prose card shown.
	_reset_tips_mem()
	var fc_jump := FakeCampaign.new()
	var t_jump := Teaching.new()
	t_jump.set_process(false)
	t_jump.hesitation_enabled = true
	root.add_child(t_jump)
	t_jump.bind(fc_jump)
	t_jump.open_screen("map|1", ["c_map", "c_clock"])
	t_jump.step_hesitation(5.0)
	check(t_jump.pulse_id == "c_map" and t_jump.current == "", "campaign c_map: pulsing before jump")
	t_jump.map_learned()
	check(t_jump.pending_id == "" and t_jump.pulse_id == "" and t_jump.current == "" and Teaching.load_opts()["tips"].has("c_map"),
		"campaign c_map: first jump cancels pending hesitation and retires c_map cleanly")
	t_jump.queue_free()
	await _frames(1)

	# 2c. Hunter clock (c_clock) stays IMMEDIATE even in hesitation mode and preempts c_map.
	_reset_tips_mem()
	var fc_clk := FakeCampaign.new()
	fc_clk.RUN = {"stats": {"battles": 1}}
	var t_clk := Teaching.new()
	t_clk.set_process(false)
	t_clk.hesitation_enabled = true
	t_clk.clock_shown = func() -> bool: return true
	root.add_child(t_clk)
	t_clk.bind(fc_clk)
	t_clk.open_screen("map|won", ["c_map", "c_clock"])
	check(t_clk.current == "c_clock" and t_clk.pending_id == "",
		"campaign c_clock: Hunter clock hazard tip shows immediately at 0.0 s in hesitation mode")
	t_clk.queue_free()
	await _frames(1)

	# 2d. Calm pulse under Reduce Motion / Reduce Flashing override stays steady.
	_reset_tips_mem()
	var fc_calm := FakeCampaign.new()
	var t_calm := Teaching.new()
	t_calm.set_process(false)
	t_calm.hesitation_enabled = true
	t_calm.calm_pulse_override = true
	root.add_child(t_calm)
	t_calm.bind(fc_calm)
	t_calm.open_screen("reward|1", ["c_reward"])
	t_calm.step_hesitation(4.0)
	var s1: float = t_calm.pulse_strength
	t_calm.step_hesitation(0.6)
	var s2: float = t_calm.pulse_strength
	check(is_equal_approx(s1, Teaching.PULSE_CALM_STRENGTH) and is_equal_approx(s2, Teaching.PULSE_CALM_STRENGTH),
		"campaign calm pulse: steady strength without oscillation (%.3f, %.3f)" % [s1, s2])
	t_calm.queue_free()
	await _frames(1)

	# 2e. Programmatic non-persistent test harness still shows cards synchronously.
	_reset_tips_mem()
	var fc_sync := FakeCampaign.new()
	fc_sync.persist_on = false
	var t_sync := Teaching.new()
	t_sync.set_process(false)
	root.add_child(t_sync)
	t_sync.bind(fc_sync)
	t_sync.open_screen("map|1", ["c_map", "c_clock"])
	check(t_sync.current == "c_map", "campaign programmatic compatibility: non-persistent test harness shows c_map synchronously")
	t_sync.queue_free()
	await _frames(1)

	# 2f. Real CampaignUI visual pulse attaches over JumpAction without mutating target button.
	_reset_tips_mem()
	var c := Campaign.new()
	check(c.load_tables() == "", "campaign tables load for live pulse check")
	c.persist_on = false
	c.fixed_clock = true
	c.META = c.defaultMeta()
	c.newRun("vex", "sunward")
	c.mapScreen()
	c.modal_d = null
	root.size = Vector2i(1920, 1080)
	var ui := CampaignUI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(c)
	ui.teaching.disabled = false
	ui.teaching.hesitation_enabled = true
	ui.teaching._dismiss("reset", false)
	ui.teaching.screen = ""
	ui.teaching.shown_on_screen = false
	ui.render()
	await _frames(4)
	check(ui.teaching.current == "" and ui.teaching.pending_id == "c_map",
		"live CampaignUI map: c_map queued in hesitation mode")
	var jump_btn := ui.page_box.find_child("JumpAction", true, false) as Button
	var jump_mod_before := jump_btn.self_modulate if jump_btn != null else Color.WHITE
	ui.teaching.step_hesitation(4.5)
	check(ui.teaching.pulse_id == "c_map" and is_instance_valid(ui.teaching._pulse_panel) and ui.teaching._pulse_panel.visible,
		"live CampaignUI map: visual pulse panel appears over JumpAction")
	if is_instance_valid(ui.teaching._pulse_panel) and jump_btn != null:
		check(ui.teaching._pulse_panel.mouse_filter == Control.MOUSE_FILTER_IGNORE
			and jump_btn.self_modulate == jump_mod_before
			and ui.teaching._pulse_panel.get_global_rect().intersects(jump_btn.get_global_rect()),
			"live CampaignUI map: pulse overlay ignores mouse, aligns with JumpAction and does not mutate button")
	ui.teaching.note_player_action()
	check(not is_instance_valid(ui.teaching._pulse_panel) or not ui.teaching._pulse_panel.visible,
		"live CampaignUI map: player action hides pulse overlay cleanly")

	# 2g. Real CampaignUI shipyard: c_shipyard pulses Repair/Regrow action, NEVER the Hull Broker tab.
	_reset_tips_mem()
	var yard_node: Dictionary = c.RUN["map"]["cols"][0][0]
	c.RUN["pos"] = yard_node["id"]
	yard_node["type"] = "shipyard"
	c.RUN["credits"] = 400
	var flag_ship: Dictionary = c.RUN["fleet"][0]
	flag_ship["hp"] = maxf(1.0, float(flag_ship["hp"]) * 0.5)
	c.shipyardScreen(yard_node)
	ui.teaching._dismiss("reset", false)
	ui.teaching.screen = ""
	ui.teaching.shown_on_screen = false
	ui.render()
	await _frames(6)
	var yard_tgt := ui.teaching._pulse_target("c_shipyard") as Button
	check(yard_tgt != null and not yard_tgt.has_meta("yard_tab") and str(yard_tgt.get_meta("press_act", "")) in ["repairAll", "repair"],
		"live CampaignUI shipyard (damaged): targets repair action, never Broker tab (got %s act=%s tab=%s)" % [
			yard_tgt.text if yard_tgt != null else "null",
			str(yard_tgt.get_meta("press_act", "")) if yard_tgt != null else "",
			str(yard_tgt.has_meta("yard_tab")) if yard_tgt != null else ""])
	# Full-HP fleet (repair disabled): still skips Broker/Dry Dock tabs and destructive sellShip.
	for sh in c.RUN["fleet"]:
		sh["hp"] = float(c.derive(sh)["maxHp"])
	c.shipyardScreen(yard_node)
	ui.render()
	await _frames(6)
	var yard_full_tgt := ui.teaching._pulse_target("c_shipyard") as Button
	check(yard_full_tgt != null and not yard_full_tgt.has_meta("yard_tab") and str(yard_full_tgt.get_meta("press_act", "")) != "sellShip",
		"live CampaignUI shipyard (full HP): still skips tabs and sellShip (got %s act=%s)" % [
			yard_full_tgt.text if yard_full_tgt != null else "null",
			str(yard_full_tgt.get_meta("press_act", "")) if yard_full_tgt != null else ""])

	# 2h. Real CampaignUI victory modal with wrecks: c_reward pulses ConfirmSalvage/wreck choice, NEVER Full battle report.
	_reset_tips_mem()
	c.newRun("vex", "sunward")
	c.mapScreen()
	var stop: Dictionary = c.RUN["map"]["cols"][0][0]
	stop["rw"] = {"k": "cred"}
	c.RUN["pos"] = stop["id"]
	c.RUN["curNode"] = stop["id"]
	c.stub_start({"kind": "battle", "node": stop["id"], "seed": 7, "campaign": true, "fac": "meridian", "obj": "rout", "budgetMult": 1.2})
	c.B["combat_events"] = []
	for bi in c.B["units"].size():
		var bu: Dictionary = c.B["units"][bi]
		if str(bu.get("side", "")) == "enemy":
			bu["dead"] = true
			bu["hp"] = 0
	c.finishBattle("win")
	var real_mod: String = str(c.MODULES.keys().filter(func(k): return c.REWARD_FACE.has("refit:" + str(k)))[0])
	var wrecks := [{"name": "Meridian Picket", "tpl": "h_picket_i", "fac": "meridian", "cp": 1, "cause": "blast",
		"by": c.RUN["fleet"][0]["name"], "yield": {"mod": real_mod, "cred": 35, "tow": 0}}]
	c.W["wrecks"] = wrecks
	c.RUN["reward"]["wrecks"] = wrecks
	c.RUN["reward"]["stage"] = "salvage"
	c.victoryCard()
	ui.teaching._dismiss("reset", false)
	ui.teaching.screen = ""
	ui.teaching.shown_on_screen = false
	ui.render()
	await _frames(6)
	var has_report_btn := ui.modal_box.find_children("*", "Button", true, false).any(func(n: Node) -> bool:
		var bn := n as Button
		return bn != null and bn.is_visible_in_tree() and bn.text.to_lower().contains("full battle report"))
	var rw_tgt := ui.teaching._pulse_target("c_reward") as Button
	check(has_report_btn, "live CampaignUI reward setup: Full battle report button is visible in modal")
	check(rw_tgt != null and not rw_tgt.text.to_lower().contains("full battle report")
		and (rw_tgt.name == "ConfirmSalvage" or rw_tgt.has_meta("commit") or rw_tgt.has_meta("salvage_pick") or rw_tgt.has_meta("wreck")),
		"live CampaignUI reward (wrecks): pulses ConfirmSalvage or salvage pick, never Full battle report (got %s / %s)" % [
			rw_tgt.name if rw_tgt != null else "null", rw_tgt.text if rw_tgt != null else "null"])
	# Also verify when ConfirmSalvage is disabled: collapsed targets ChangeSalvage/PreviewRefit, expanded targets salvage_pick, never Full battle report.
	var confirm_btn := ui.modal_box.find_child("ConfirmSalvage", true, false) as Button
	if confirm_btn != null:
		confirm_btn.disabled = true
		var collapsed_tgt: Control = ui.teaching._pulse_target("c_reward")
		check(collapsed_tgt != null and collapsed_tgt.name in ["ChangeSalvage", "PreviewRefit"],
			"live CampaignUI reward (collapsed unpicked): pulses ChangeSalvage/PreviewRefit, never Full battle report (got %s)" % [
				collapsed_tgt.name if collapsed_tgt != null else "null"])
		if ui._wreck_ledger != null:
			ui._wreck_ledger.open = true
			ui._wreck_ledger._refresh()
			await _frames(2)
			confirm_btn.disabled = true
			var pick_tgt: Control = ui.teaching._pulse_target("c_reward")
			check(pick_tgt != null and (pick_tgt.has_meta("salvage_pick") or pick_tgt.has_meta("wreck")),
				"live CampaignUI reward (expanded unpicked): pulses salvage choice card, never Full battle report (got %s)" % [
					pick_tgt.name if pick_tgt != null else "null"])
		confirm_btn.disabled = false
	# Cash-only victory (no wrecks): targets finish/Continue button, never Full battle report.
	c.W["wrecks"] = []
	c.RUN["reward"]["wrecks"] = []
	c.victoryCard()
	ui.render()
	await _frames(6)
	var cash_tgt := ui.teaching._pulse_target("c_reward") as Button
	check(cash_tgt != null and not cash_tgt.text.to_lower().contains("full battle report") and cash_tgt.has_meta("finish"),
		"live CampaignUI reward (no wrecks): pulses Continue finish button, never Full battle report (got %s)" % [
			cash_tgt.text if cash_tgt != null else "null"])
	ui.queue_free()
	await _frames(2)


func _check_live_battle_visuals_and_compact_floats() -> void:
	# 3a. Pure Battle.float_words contract across compact, numbers and off modes.
	var cases := [
		["compact", "Shields down", ""],
		["compact", "Fire on deck", ""],
		["compact", "Shields down\n" + MINUS + "12 shield", MINUS + "12 shield"],
		["compact", "Shields down\n-31 shield", "-31 shield"],
		["compact", MINUS + "12 shield", MINUS + "12 shield"],
		["compact", MINUS + "31 hull", MINUS + "31 hull"],
		["compact", "Critical " + MINUS + "31 hull", "Critical " + MINUS + "31 hull"],
		["compact", "Critical", "Critical"],
		["compact", "Engines destroyed", "Engines destroyed"],
		["compact", "Fire " + MINUS + "6", "Fire " + MINUS + "6"],
		["compact", "Repair +40", "Repair +40"],
		["compact", "Bloodied +15%", "Bloodied +15%"],
		["numbers", "Shields down", ""],
		["numbers", "Fire on deck", ""],
		["numbers", "Shields down\n" + MINUS + "12 shield", MINUS + "12 shield"],
		["numbers", "Critical " + MINUS + "31 hull", MINUS + "31 hull"],
		["numbers", MINUS + "12 shield", MINUS + "12 shield"],
		["numbers", "Critical", ""],
		["off", MINUS + "31 hull", ""],
		["off", "Shields down\n" + MINUS + "12 shield", ""],
	]
	for row in cases:
		check(Battle.float_words(row[0], row[1]) == row[2],
			"float_words(%s, \"%s\") == \"%s\" (got \"%s\")" % [row[0], str(row[1]).replace("\n", "\\n"), row[2], Battle.float_words(row[0], row[1])])

	# 3b. Real Battle scene: compact diegetic floats + hit odds + live board/HUD pulse cues.
	root.size = Vector2i(1920, 1080)
	var b = BATTLE_SCENE.instantiate()
	b.external = true
	b.args.merge({"scenario": "s1", "seed": 5392, "quality": "low", "noworld": true, "no-tips": true})
	root.add_child(b)
	b.busy = true
	b.start_default()
	while b.warming:
		await process_frame
	b.busy = false
	b.batches.clear()
	b._end_opening()
	b.set_process(false)
	b.speed = 0.02

	var p_id := ""
	var e_id := ""
	for u in b.V["units"]:
		if u["side"] == "player" and not u.get("dead", false) and not u.get("squadron", false) and p_id == "":
			p_id = str(u["id"])
		elif u["side"] == "enemy" and not u.get("dead", false) and not u.get("squadron", false) and e_id == "":
			e_id = str(u["id"])
	check(p_id != "" and e_id != "", "live battle scene exposes player and enemy ships (%s, %s)" % [p_id, e_id])

	# Compact mode is default: verify all four diegetic prose sites plus numeric preservation.
	b._ov["float_text_mode"] = "compact"
	b._reset_batch_callouts()
	for f in b.floats:
		f["lbl"].queue_free()
	b.floats.clear()
	await b._play_event({"t": "burning", "unit": e_id})
	check(b.floats.is_empty(), "live compact: burning event drops redundant 'Fire on deck' float")

	await b._play_event({"t": "shield_down", "unit": e_id, "quad": 0})
	check(b.floats.is_empty(), "live compact: standalone shield_down drops redundant 'Shields down' float")

	# Small non-breaking shield hit (3 < FLOAT_SOLID) has tier 0 font, thin bottom border, and no ShieldBreak bar.
	var sf = b._float_tally(null, e_id, MINUS + "3 shield", Color("#92b8e8"), Battle.FLOAT_LANE_SHIELD, true)
	var pre_lbl: Label = sf["lbl"]
	var pre_box: StyleBoxFlat = pre_lbl.get_theme_stylebox("normal") as StyleBoxFlat
	check(pre_lbl.get_node_or_null(^"ShieldBreak") == null
		and pre_lbl.get_theme_font_size("font_size") == b.hud.s(HUD.FLOAT_SIZE[0])
		and pre_box != null and pre_box.border_width_bottom == maxi(1, b.hud.s(1)),
		"live compact: non-breaking -3 shield stays tier 0 with no ShieldBreak bar")
	# Volley shield break on the SAME numeric label keeps compact "-3 shield" text while applying ShieldBreak bar,
	# thicker bottom border, and tier >= 1 floor (19 px) despite dropping "Shields down" prose.
	var land := {"t_id": e_id, "sh": 3.0, "sh_f": sf, "broke": false, "downs_played": false,
		"downs": [{"t": "shield_down", "unit": e_id, "quad": 0}], "tsv": null, "L": 10.0, "shield_col": Color.CYAN, "break_k": 0}
	b._shield_downs(land)
	var texts: Array = b.floats.map(func(f): return str(f["lbl"].text))
	var brk_lbl: Label = b.floats[0]["lbl"]
	var brk_bar: ColorRect = brk_lbl.get_node_or_null(^"ShieldBreak") as ColorRect
	var brk_box: StyleBoxFlat = brk_lbl.get_theme_stylebox("normal") as StyleBoxFlat
	check(texts == [MINUS + "3 shield"] and not bool(b.floats[0].get("quiet", true)),
		"live compact: volley shield break preserves numeric '-3 shield' and rises cleanly (%s)" % str(texts))
	check(brk_bar != null and brk_bar.color.is_equal_approx(GS.GLACIER) and brk_bar.size.x > 0.0 and brk_bar.size.y >= float(maxi(2, b.hud.s(2)))
		and brk_box != null and brk_box.border_width_bottom == maxi(2, b.hud.s(2))
		and brk_lbl.get_theme_font_size("font_size") >= b.hud.s(HUD.FLOAT_SIZE[1]),
		"live compact: shield break keeps ShieldBreak bar, thicker bottom border and tier-1 floor without 'Shields down' prose")
	# Fresh one-hit shield break via _float_tally(null, ...) also carries ShieldBreak styling in compact mode.
	var one_hit = b._float_tally(null, e_id, "Shields down\n" + MINUS + "4 shield", Color("#9fe2ff"), Battle.FLOAT_LANE_SHIELD, false)
	var oh_lbl: Label = one_hit["lbl"]
	var oh_bar: ColorRect = oh_lbl.get_node_or_null(^"ShieldBreak") as ColorRect
	var oh_box: StyleBoxFlat = oh_lbl.get_theme_stylebox("normal") as StyleBoxFlat
	check(oh_lbl.text == MINUS + "4 shield" and oh_bar != null and oh_box != null
		and oh_box.border_width_bottom == maxi(2, b.hud.s(2))
		and oh_lbl.get_theme_font_size("font_size") >= b.hud.s(HUD.FLOAT_SIZE[1]),
		"live compact: fresh one-hit shield break via _float_tally keeps ShieldBreak bar, border and tier floor")

	# Volley shield break without live tally drops standalone "Shields down".
	for f in b.floats:
		f["lbl"].queue_free()
	b.floats.clear()
	var land_no_sf := {"t_id": e_id, "sh": 0.0, "sh_f": null, "broke": false, "downs_played": false,
		"downs": [{"t": "shield_down", "unit": e_id, "quad": 0}], "tsv": null, "L": 10.0, "shield_col": Color.CYAN, "break_k": 0}
	b._shield_downs(land_no_sf)
	check(b.floats.is_empty(), "live compact: _shield_downs else-branch drops standalone 'Shields down'")

	# Damage numbers, criticals and rules floats work cleanly.
	b._float_hit(e_id, 12.0, 31.0, true)
	b._rules_float(e_id, "Shields down", "#9fe2ff", -40.0)
	b._rules_float(e_id, "Fire on deck", "#f08a4b", -52.0)
	b._rules_float(e_id, "Engines destroyed", "#f0b35a", -36.0)
	var kept: Array = b.floats.map(func(f): return str(f["lbl"].text))
	check(kept == [MINUS + "12 shield", "Critical " + MINUS + "31 hull", "Engines destroyed"],
		"live compact: numeric damage, critical marker and section loss remain intact (%s)" % str(kept))

	# Hit odds on target card / board stay intact.
	var pu: Dictionary = b.api.unit(p_id)
	var eu: Dictionary = b.api.unit(e_id)
	pu["q"] = 2; pu["r"] = 6; pu["facing"] = 0
	eu["q"] = 5; eu["r"] = 6; eu["facing"] = 3
	b._sync(b.api.view())
	b.select(p_id, "auto")
	b._refresh_ui()
	await _frames(2)
	var tinfo: Dictionary = b._target_info(e_id)
	var best_hit := int(tinfo.get("hit", -1))
	check(best_hit >= 0 and best_hit <= 100 and not (tinfo.get("weapon_odds", []) as Array).is_empty(),
		"live compact: target hit odds stay intact (%d%%)" % best_hit)

	# Live board visual pulse for select (reach hexes), target (fill inside intact TARGET_RING), and fired (HUD button).
	b.tips_off = false
	b.tips = {"start": true, "turns": true}
	b.tip_dismissed.clear()
	b.tip_shown_slots.clear()
	b.tip_current = ""
	b.tip_pending = ""
	b.tip_handed = true
	b.tip_hesitation_active = true
	b.tip_slot = "1:player:" + p_id
	b._tutorial()
	b._step_tip_hesitation(4.5)
	var any_reach_key := ""
	for rk in b.reach_map:
		if int(b.board.style_over.get(rk, 0)) == 1 and b.board.overlay.has(rk):
			any_reach_key = str(rk)
			break
	check(b.tip_pulse_id == "select" and any_reach_key != ""
		and (b.board.overlay[any_reach_key] as Color).is_equal_approx(b._tip_reach_color())
		and not (b.board.overlay[any_reach_key] as Color).is_equal_approx(Battle.REACH_C),
		"live board pulse (select): legal move hex color subtly pulses on board")
	b._tip_note_player_action()
	if any_reach_key != "":
		check((b.board.overlay[any_reach_key] as Color).is_equal_approx(Battle.REACH_C),
			"live board pulse (select): player action restores exact base REACH_C")

	# Locked-blast hazard mark on a targetable enemy hex must NEVER be overwritten or erased by target pulse.
	b.tips["select"] = true
	b.tip_pending = ""
	var ek: String = b.board.key(int(b.VU[e_id]["q"]), int(b.VU[e_id]["r"]))
	b.V["locked_blast"] = {"shooter": e_id, "center": {"q": int(b.VU[e_id]["q"]), "r": int(b.VU[e_id]["r"])}, "due_round": int(b.V["round"]) + 1}
	b._overlay()
	var blast_fill: Color = Board.LS.ROLE["blast_fill"]
	var blast_ring: Color = Board.LS.ROLE["blast"]
	check(b.board.overlay.has(ek) and (b.board.overlay[ek] as Color).is_equal_approx(blast_fill)
		and (b.board.ring_over.get(ek, Color.BLACK) as Color).is_equal_approx(blast_ring),
		"live locked_blast setup: hazard fill and ring stand on enemy hex before target pulse")
	b._tutorial()
	b._step_tip_hesitation(4.5)
	check(b.tip_pulse_id == "target" and ek not in b._tip_pulse_hexes
		and b.board.overlay.has(ek) and (b.board.overlay[ek] as Color).is_equal_approx(blast_fill)
		and (b.board.ring_over.get(ek, Color.BLACK) as Color).is_equal_approx(blast_ring),
		"live board pulse (target + locked_blast): hazard fill and ring stay intact during pulse")
	b._tip_clear_hesitation()
	check(b.board.overlay.has(ek) and (b.board.overlay[ek] as Color).is_equal_approx(blast_fill),
		"live board pulse (target + locked_blast): clearing pulse never erases hazard fill")
	b.V.erase("locked_blast")
	b._overlay()

	# Normal target pulse (no blast hazard) preserves exact TARGET_RING (colorblind/keep_target safe) and adds subtle crimson fill.
	b.tip_pending = ""
	b._tutorial()
	b._step_tip_hesitation(4.5)
	check(b.tip_pulse_id == "target"
		and (b.board.ring_over.get(ek, Color.BLACK) as Color).is_equal_approx(Battle.TARGET_RING)
		and Board.cb_shape(b.board.ring_over.get(ek, Color.BLACK)) == 1
		and b.board.overlay.has(ek) and (b.board.overlay[ek] as Color).a > 0.0,
		"live board pulse (target): TARGET_RING and colorblind shape stay intact while hex fill pulses")
	b._tip_clear_hesitation()
	check(not b.board.overlay.has(ek), "live board pulse (target): clearing hesitation removes target pulse fill")
	# Overlay early return when not _can_act() clears _tip_pulse_hexes so a later reset never wipes threat fills.
	b._tip_pulse_hexes.assign([ek])
	b.busy = true
	b._overlay()
	b.busy = false
	check(b._tip_pulse_hexes.is_empty(), "live overlay (not _can_act): clears _tip_pulse_hexes before returning")
	b._overlay()

	# Fired pulse mounts a MOUSE_FILTER_IGNORE border over the HUD End/Next button, scales rect under non-1.0 canvas xform,
	# and refreshes rect under reduce_motion even when quantized pulse strength does not change.
	b.tips["target"] = true
	b.tip_shot = true
	b.tip_pending = ""
	b.hud.ledger.ensure_layout()
	b._tutorial()
	b._step_tip_hesitation(4.5)
	var base_btn_rect: Rect2 = b._tip_fired_button_rect()
	check(b.tip_pulse_id == "fired" and is_instance_valid(b._tip_pulse_panel) and b._tip_pulse_panel.visible
		and b._tip_pulse_panel.mouse_filter == Control.MOUSE_FILTER_IGNORE and base_btn_rect.has_area(),
		"live HUD pulse (fired): non-blocking pulse panel highlights End/Next ship button")
	b.hud.ledger.scale = Vector2(1.5, 1.5)
	var scaled_btn_rect: Rect2 = b._tip_fired_button_rect()
	check(is_equal_approx(scaled_btn_rect.size.x, base_btn_rect.size.x * 1.5) and is_equal_approx(scaled_btn_rect.size.y, base_btn_rect.size.y * 1.5),
		"live HUD pulse (fired): button highlight rect scales size under non-1.0 transform (%s vs %s)" % [scaled_btn_rect.size, base_btn_rect.size])
	b.hud.ledger.scale = Vector2.ONE
	# Under reduce_motion, moving/rebuilding HUD still refreshes panel position/visibility on the next step.
	b.reduce_motion = true
	b._step_tip_hesitation(0.1)
	b._tip_pulse_panel.queue_free()
	await _frames(1)
	b.hud.ledger.position += Vector2(12.0, 6.0)
	b._step_tip_hesitation(0.1)
	var shifted_rect: Rect2 = b._tip_fired_button_rect()
	check(is_instance_valid(b._tip_pulse_panel) and b._tip_pulse_panel.visible
		and b._tip_pulse_panel.position.is_equal_approx(shifted_rect.grow(2.0).position.round()),
		"live HUD pulse (fired + reduce_motion): re-mounts and tracks moved button rect without strength change")
	b.hud.ledger.position -= Vector2(12.0, 6.0)
	b.reduce_motion = false
	b._tip_clear_hesitation()
	check(not is_instance_valid(b._tip_pulse_panel) or not b._tip_pulse_panel.visible,
		"live HUD pulse (fired): clearing hesitation hides pulse panel")

	b.queue_free()
	await _frames(2)


func _check_property_sweep() -> void:
	# Tier 2 seeded differential/property sweep (seed 5392, 80 cases).
	var rng := RandomNumberGenerator.new()
	rng.seed = 5392
	var float_ok := true
	for _i in 80:
		var sh := rng.randi_range(1, 95)
		var hl := rng.randi_range(1, 140)
		var broke := rng.randf() < 0.5
		var crit := rng.randf() < 0.5
		var sh_in := ("Shields down\n%s%d shield" % [MINUS, sh]) if broke else ("%s%d shield" % [MINUS, sh])
		var hl_in := ("Critical %s%d hull" % [MINUS, hl]) if crit else ("%s%d hull" % [MINUS, hl])
		var c_sh := Battle.float_words("compact", sh_in)
		var c_hl := Battle.float_words("compact", hl_in)
		var n_sh := Battle.float_words("numbers", sh_in)
		var n_hl := Battle.float_words("numbers", hl_in)
		var c_sd := Battle.float_words("compact", "Shields down")
		var c_fd := Battle.float_words("compact", "Fire on deck")
		var c_ft := Battle.float_words("compact", "Fire %s%d" % [MINUS, rng.randi_range(1, 20)])
		if c_sh != ("%s%d shield" % [MINUS, sh]) or n_sh != ("%s%d shield" % [MINUS, sh]):
			float_ok = false
		if c_hl != hl_in or n_hl != ("%s%d hull" % [MINUS, hl]):
			float_ok = false
		if c_sd != "" or c_fd != "" or not c_ft.begins_with("Fire " + MINUS):
			float_ok = false
		if Battle.float_words("off", sh_in) != "" or Battle.float_words("off", hl_in) != "":
			float_ok = false
	check(float_ok, "property sweep (80 seeded cases): compact/numbers/off float invariants hold")

	var hes_ok := true
	for _i in 24:
		var b := _make_unit_battle(true)
		var calm := rng.randf() < 0.5
		b.reduce_motion = calm and rng.randf() < 0.5
		b.reduce_flashing = calm and not b.reduce_motion
		b._tutorial()
		var elapsed := 0.0
		var saw_pulse := false
		var calm_vals: Array[float] = []
		while elapsed < 15.2:
			var step := rng.randf_range(0.4, 1.8)
			if elapsed + step >= 15.5:
				step = 15.4 - elapsed
			b._step_tip_hesitation(step)
			elapsed += step
			if b.hud.tipcard != null:
				hes_ok = false
			if elapsed >= b.tip_hesitation_pulse_at:
				if b.tip_pulse_id != "select" or b.tip_pulse_strength <= 0.0:
					hes_ok = false
				else:
					saw_pulse = true
					if calm:
						calm_vals.append(b.tip_pulse_strength)
		if not saw_pulse:
			hes_ok = false
		if calm and calm_vals.any(func(v: float) -> bool: return not is_equal_approx(v, Battle.TIP_PULSE_CALM)):
			hes_ok = false
		b._step_tip_hesitation(1.0)
		if b.tip_current != "select" or b.tip_pulse_id != "":
			hes_ok = false
		_free_unit_battle(b)
	check(hes_ok, "property sweep (24 seeded schedules): hesitation pulse precedes 16.0 s fallback and obeys comfort flags")


func _run() -> void:
	_reset_tips_mem()
	_check_battle_hesitation()
	await _check_campaign_hesitation()
	await _check_live_battle_visuals_and_compact_floats()
	_check_property_sweep()
	StaticCaches.clear_all()
	print("wave_a_feel_readability_check: %d checks, %d failed" % [checks, fails])
	quit(1 if fails > 0 else 0)
