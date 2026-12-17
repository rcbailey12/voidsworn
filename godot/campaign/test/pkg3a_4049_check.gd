# Issue #4049 Package 3A (Difficulty & Objective Fixes, Options Pack First per R377 / RULEBOOK 9.19).
# Verifies every Package 3A change behind RUN["balancePack"] == "pkg3a" (default OFF):
#   1. R377 Options Pack wiring, UI drawer focus order (MapTrialToggle first), map status label, save/Continue & old saves.
#   2. Hunt / Flagship Round-1 decapitation protection (+35% durability, 25% Round-1 escort screen, escort/round scatter gate).
#   3. Elites: 1.20x budget + S2-S3 scaling, deterministic map salvage preview (zero OFF RNG drift), exact reward & fallback.
#   4. Objective anti-exploit & boss pressure: Relay AI contesting vs 0-kill Brace stall, Breakthrough pursuit + extraction bonus,
#      Boss Round-1 Command warning + Round-2 firing + full-HP restore overflow.
#   5. Attrition & calibration: 7% post-win hull patch, +1 Hunter clock on tactical retreat, S1/S2 boss & S3 curve scaling.
#   6. Sim & CLI wiring: BalanceSim._parse_balance_pack and SimRun balance_pack launch parity.
# Headless:
#   godot --headless --path godot --script res://campaign/test/pkg3a_4049_check.gd
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Rules := preload("res://rules/rules.gd")
const Campaign := preload("res://campaign/campaign.gd")
const View := preload("res://campaign/campaign_view.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const SimRun := preload("res://rules/sim/sim_run.gd")
const BalanceSim := preload("res://rules/sim/balance_sim.gd")

const OLD_NAMES := ["Voidsworn", "Hegemony", "Corsair", "Ithar", "Deathless", "Nemesis"]

var fails := 0
var passed := 0


func _initialize() -> void:
	GUARD.arm(self, "pkg3a_4049_check", 180.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
		print("PASS  " + what)
	else:
		fails += 1
		printerr("FAIL  " + what)


func _fresh(seed_val := 4049) -> Campaign:
	var c := Campaign.new()
	var err := c.load_tables()
	check(err == "", "campaign tables load cleanly (%s)" % err)
	c.persist_on = false
	c.fixed_clock = true
	c.rng.rnd_seed(seed_val)
	c.META = c.migrateMeta(c.defaultMeta())
	for id in c.ADMIRALS.keys():
		c.META["admirals"][id] = true
	return c


func _api() -> API:
	var a := API.new()
	var err := a.load_rules()
	check(err == "", "rules load cleanly (%s)" % err)
	return a


func _make_run(c: Campaign, pack_on: bool, seed_val := 4049, sector := 1) -> void:
	c.rng.rnd_seed(seed_val)
	var opt := {}
	if pack_on:
		opt["balancePack"] = Campaign.BALANCE_PACK_PKG3A
	c.newRun("vex", "voidsworn", opt)
	if sector > 1:
		c.RUN["sector"] = sector
		c.RUN["map"] = c.genSector(sector)
		c.RUN["pos"] = null


# ---------------------------------------------------------------- 1. R377 Options Pack wiring & saves
func _test_options_pack_and_saves() -> void:
	var c := _fresh(101)
	var restored := _fresh(102)
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.set_process(false)
	ui.C = c
	c.titleScreen()
	c.act("newRunScreen")
	check(not c.balance_pack_choice and not c.balancePackOn(), "item 1: balance pack defaults to OFF")

	var options := ui._run_options()
	var map_tg := options.find_child("MapTrialToggle", true, false) as CheckBox
	var map_ex := options.find_child("TrialExplanation", true, false) as Label
	var pack_tg := options.find_child("BalancePackToggle", true, false) as CheckBox
	var pack_ex := options.find_child("BalancePackExplanation", true, false) as Label
	check(map_tg != null and map_ex != null and pack_tg != null and pack_ex != null, "item 1: drawer builds both MapTrial and BalancePack toggles + explanations")
	if map_tg != null and map_ex != null and pack_tg != null and pack_ex != null:
		check(not pack_tg.button_pressed, "item 1: BalancePackToggle starts unchecked")
		check(map_tg.get_index() < map_ex.get_index() and map_ex.get_index() < pack_tg.get_index() and pack_tg.get_index() < pack_ex.get_index(),
			"item 1: BalancePackToggle and Explanation sit BELOW MapTrialToggle and TrialExplanation")
		var boxes := options.find_children("*", "CheckBox", true, false)
		check(not boxes.is_empty() and boxes[0] == map_tg, "item 1: MapTrialToggle stays the first CheckBox in the drawer")
		var copy := pack_tg.text + " " + pack_tg.tooltip_text + " " + pack_ex.text
		for old in OLD_NAMES:
			check(not copy.contains(old), "item 1: BalancePack UI copy has no retired name %s" % old)
		check(not copy.to_lower().contains("relic"), "item 1: BalancePack UI copy says salvage, not relic")
		check(not copy.contains(String.chr(0x2014)), "item 1: BalancePack UI copy has no em dash")
		pack_tg.button_pressed = true
	options.free()

	check(c.balance_pack_choice, "item 1: toggling BalancePackToggle dispatches optBalancePack")
	c.act("startRun")
	check(c.RUN.get("balancePack") == "pkg3a" and c.balancePackOn(), "item 1: startRun carries balancePack == pkg3a into RUN")
	c.act("backToSetup")
	check(c.RUN == null and c.balance_pack_choice, "item 1: Back from flagship page preserves balance_pack_choice")
	c.act("startRun")
	check(c.RUN.get("balancePack") == "pkg3a" and c.balancePackOn(), "item 1: relaunch after Back keeps balancePack == pkg3a")
	c.act("pickAspect", c.W["aspOffer"][0])
	c.act("closeModal")
	c.act("optBalancePack", "0")
	check(c.RUN.get("balancePack") == "pkg3a" and c.balancePackOn(), "item 1: optBalancePack cannot change an active run")
	c.act("saveQuit")
	var saved_on := c.save_text()

	restored.load_save_text(saved_on)
	restored.titleScreen()
	restored.act("continueRun")
	check(restored.RUN.get("balancePack") == "pkg3a" and restored.balancePackOn(), "item 1: Continue restores balancePack == pkg3a")
	check(View.header(restored).get("balance_pack") == true, "item 1: View.header exposes balance_pack true when active")
	ui.C = restored
	var rail_on := ui._briefing_column()
	var status_on := rail_on.find_child("BalancePackStatus", true, false) as Label
	check(status_on != null and status_on.text == "Difficulty pack 3A on", "item 1: map shows BalancePackStatus when active")
	rail_on.queue_free()

	# Old save without balancePack loads cleanly OFF
	var old_save: Dictionary = JSON.parse_string(saved_on)
	old_save["run"].erase("balancePack")
	restored.load_save_text(JSON.stringify(old_save))
	restored.titleScreen()
	restored.act("continueRun")
	check(not restored.RUN.has("balancePack") and not restored.balancePackOn(), "item 1: old save without balancePack loads OFF")
	check(View.header(restored).get("balance_pack") == false, "item 1: View.header exposes balance_pack false when OFF")
	var rail_off := ui._briefing_column()
	check(rail_off.find_child("BalancePackStatus", true, false) == null, "item 1: map hides BalancePackStatus when OFF")
	rail_off.queue_free()

	# Default new run omits balancePack completely from RUN and SAVED_RUN
	c.SAVED_RUN = null
	c.act("newRunScreen")
	c.act("startRun")
	check(not c.RUN.has("balancePack") and not c.SAVED_RUN.has("balancePack") and not c.balancePackOn(),
		"item 1: default run omits balancePack key completely")
	ui.queue_free()


# ---------------------------------------------------------------- 2. Hunt / Flagship Round-1 Decapitation Protection
func _test_hunt_flagship_protection() -> void:
	for obj in ["hunt", "flagship"]:
		var c_off := _fresh(201)
		var c_on := _fresh(201)
		_make_run(c_off, false, 201, 2)
		_make_run(c_on, true, 201, 2)
		var cfg := {
			"kind": "battle", "fac": "hegemony", "col": 3, "seed": 4049,
			"obj": obj, "shape": "open", "map": "belt", "dep": "line",
			"enemies": [{"tpl": "h_dominion"}, {"tpl": "h_picket"}, {"tpl": "h_picket"}, {"tpl": "h_picket"}]
		}
		var a_off := _api()
		var a_on := _api()
		a_off.new_battle(c_off.RUN, cfg)
		a_on.new_battle(c_on.RUN, cfg)
		check(not a_off.R.balancePackOn() and a_on.R.balancePackOn(), "item 2 (%s): rules balancePackOn matches RUN" % obj)

		var fl_off: Dictionary = a_off.R.caps("enemy").filter(func(u): return a_off.R.jt(u.get("flagship")))[0]
		var fl_on: Dictionary = a_on.R.caps("enemy").filter(func(u): return a_on.R.jt(u.get("flagship")))[0]
		check(float(fl_on["maxHp"]) == float(Rules.JSM.jsround(float(fl_off["maxHp"]) * Rules.HUNT_FLAGSHIP_DURABILITY_PKG3A)),
			"item 2 (%s): enemy flagship maxHp bolstered +35%% (%s -> %s)" % [obj, str(fl_off["maxHp"]), str(fl_on["maxHp"])])
		if float(fl_off["shMax"]) > 0.0:
			check(float(fl_on["shMax"]) == float(Rules.JSM.jsround(float(fl_off["shMax"]) * Rules.HUNT_FLAGSHIP_DURABILITY_PKG3A)),
				"item 2 (%s): enemy flagship shMax bolstered +35%% (%s -> %s)" % [obj, str(fl_off["shMax"]), str(fl_on["shMax"])])

		# Round-1 escort screen (-25% hull damage while escorts stand)
		var att_off: Dictionary = a_off.R.caps("player")[0]
		var att_on: Dictionary = a_on.R.caps("player")[0]
		var w := {"k": "gun", "pierce": 1.0, "armorPierce": 1.0, "crit": -999}
		var res_off: Dictionary = a_off.R.applyHit(att_off, w, fl_off, 40.0, 0)
		var res_on: Dictionary = a_on.R.applyHit(att_on, w, fl_on, 40.0, 0)
		check(float(res_on["hull"]) < float(res_off["hull"]) and is_equal_approx(float(res_on["hull"]), float(Rules.JSM.jsround(float(res_off["hull"]) * 0.75))),
			"item 2 (%s): Round-1 escort screen cuts flagship hull damage by 25%% (%s vs %s)" % [obj, str(res_on["hull"]), str(res_off["hull"])])

		# Snipe flagship in Round 1 with all 3 escorts intact
		fl_off["hp"] = 0
		a_off.R.killUnit(fl_off, att_off)
		check(str(a_off.R.B.get("over")) == "win" and a_off.R.jt(a_off.R.B.get("routed")),
			"item 2 (%s): OFF still scatters immediately on Round-1 flagship kill" % obj)

		fl_on["hp"] = 0
		a_on.R.killUnit(fl_on, att_on)
		check(not a_on.R.jt(a_on.R.B.get("over")),
			"item 2 (%s): ON blocks Round-1 scatter while 3 escorts remain intact" % obj)

		# Killing 1 escort still holds if > 50% escort CP and < 2 downed
		var escs_on: Array = a_on.R.caps("enemy").filter(func(u): return not a_on.R.jt(u.get("flagship")))
		escs_on[0]["hp"] = 0
		a_on.R.killUnit(escs_on[0], att_on)
		check(not a_on.R.jt(a_on.R.B.get("over")),
			"item 2 (%s): ON still holds after 1 of 3 escorts falls in Round 1" % obj)

		# Killing 2nd escort opens scatter
		escs_on[1]["hp"] = 0
		a_on.R.killUnit(escs_on[1], att_on)
		check(str(a_on.R.B.get("over")) == "win" and a_on.R.jt(a_on.R.B.get("routed")),
			"item 2 (%s): ON scatters once 2 escorts are downed in Round 1" % obj)

		# Alternate path: intact escorts fight through Round 1, then scatter cleanly at Round 2
		var a_r2 := _api()
		a_r2.new_battle(c_on.RUN, cfg)
		var fl_r2: Dictionary = a_r2.R.caps("enemy").filter(func(u): return a_r2.R.jt(u.get("flagship")))[0]
		fl_r2["hp"] = 0
		a_r2.R.killUnit(fl_r2, a_r2.R.caps("player")[0])
		check(not a_r2.R.jt(a_r2.R.B.get("over")), "item 2 (%s): Round-2 test stays open in Round 1" % obj)
		a_r2.R.B["round"] = 2
		a_r2.R.objectiveTick([])
		check(str(a_r2.R.B.get("over")) == "win" and a_r2.R.jt(a_r2.R.B.get("routed")),
			"item 2 (%s): headless fleet scatters cleanly on Round 2 start" % obj)


# ---------------------------------------------------------------- 3. Elites & Deterministic Map Relic Preview
func _test_elites_and_relic_preview() -> void:
	var c_off := _fresh(301)
	var c_on := _fresh(301)
	var c_on2 := _fresh(301)
	_make_run(c_off, false, 301, 1)
	_make_run(c_on, true, 301, 1)
	_make_run(c_on2, true, 301, 1)

	# Zero RNG drift between OFF and ON map generation
	check(c_off.rng.rng_s == c_on.rng.rng_s,
		"item 3: genSector elite preview uses local stream (campaign rng_s identical: %d vs %d)" % [c_off.rng.rng_s, c_on.rng.rng_s])

	# Budget multiplier: 1.20 vs 1.05 in S1 (same ENCOUNTER_FACTORS_V1[1])
	var b_off := Rules.encounter_budget(c_off.TB["RAMP"], c_off.RUN, 1, 4.0, "elite", "standard", func(): return 7.0, null, false)
	var b_on := Rules.encounter_budget(c_on.TB["RAMP"], c_on.RUN, 1, 4.0, "elite", "standard", func(): return 7.0, null, false)
	check(is_equal_approx(b_on / b_off, 1.20 / 1.05),
		"item 3: elite budget raised from 1.05x to 1.20x (ratio %.4f vs %.4f)" % [b_on / b_off, 1.20 / 1.05])
	check(Rules.elite_scale_mult(c_on.RUN, 2) > 1.0 and Rules.elite_scale_mult(c_on.RUN, 3) > Rules.elite_scale_mult(c_on.RUN, 2),
		"item 3: S2-S3 elite scaling lifts toughness (S2=%.2f, S3=%.2f)" % [Rules.elite_scale_mult(c_on.RUN, 2), Rules.elite_scale_mult(c_on.RUN, 3)])

	# Collect elite nodes on OFF and ON maps
	var elites_off := []
	var elites_on := []
	var elites_on2 := []
	for col in c_off.RUN["map"]["cols"]:
		for n in col:
			if n["type"] == "elite": elites_off.append(n)
	for col in c_on.RUN["map"]["cols"]:
		for n in col:
			if n["type"] == "elite": elites_on.append(n)
	for col in c_on2.RUN["map"]["cols"]:
		for n in col:
			if n["type"] == "elite": elites_on2.append(n)

	check(not elites_off.is_empty() and elites_off.all(func(n): return not n.has("eliteSalvage")),
		"item 3: OFF omits eliteSalvage on all %d elite nodes" % elites_off.size())
	check(elites_on.size() == elites_off.size() and elites_on.all(func(n): return n.get("eliteSalvage") is Array and n["eliteSalvage"].size() == 2),
		"item 3: ON pre-rolls 2-salvage offer on all %d elite nodes" % elites_on.size())
	check(elites_on[0]["eliteSalvage"] == elites_on2[0]["eliteSalvage"],
		"item 3: elite preview is deterministic for the same seed (%s)" % str(elites_on[0]["eliteSalvage"]))

	# Map view + UI route field preview
	var en: Dictionary = elites_on[0]
	var expected_ids: Array = en["eliteSalvage"].duplicate()
	var expected_names: Array = expected_ids.map(func(rid): return str(c_on.relicName(rid)))
	var st: Dictionary = View.stop(c_on, en)
	check(st.get("elite_salvage") == expected_names,
		"item 3: View.stop exposes previewed salvage names %s" % str(st.get("elite_salvage")))
	check(str(st.get("reward", "")).contains(expected_names[0]) and str(st.get("reward", "")).contains(expected_names[1]),
		"item 3: View.stop reward line names both previewed salvage pieces (%s)" % str(st.get("reward")))
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.set_process(false)
	ui.C = c_on
	var fields := " ".join(ui._route_fields(st))
	check(fields.contains("Salvage offer:") and fields.contains(expected_names[0]) and fields.contains(expected_names[1]),
		"item 3: CampaignUI route fields preview both salvage names (%s)" % fields)
	ui.queue_free()

	# Winning the elite awards the EXACT previewed pair
	c_on.RUN["pos"] = en["id"]
	c_on.RUN["curNode"] = en["id"]
	c_on.rewardFlow({"cfg": {"kind": "elite", "node": en["id"], "col": en["col"]}, "kills": 3, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
	check(c_on.W.get("relicChoice") == expected_ids,
		"item 3: winning the elite offers the exact previewed pair (%s vs %s)" % [str(c_on.W.get("relicChoice")), str(expected_ids)])

	# Fallback if player already acquired one of the previewed salvage items before victory
	var en2: Dictionary = elites_on2[0]
	var dup_id: String = str(en2["eliteSalvage"][0])
	var keep_id: String = str(en2["eliteSalvage"][1])
	c_on2.RUN["relics"].append(dup_id)
	c_on2.RUN["pos"] = en2["id"]
	c_on2.RUN["curNode"] = en2["id"]
	c_on2.rewardFlow({"cfg": {"kind": "elite", "node": en2["id"], "col": en2["col"]}, "kills": 3, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
	var rc2: Array = c_on2.W.get("relicChoice", [])
	check(rc2.size() == 2 and rc2.has(keep_id) and not rc2.has(dup_id) and rc2[0] != rc2[1],
		"item 3: fallback keeps unowned previewed relic and cleanly backfills 2nd (%s)" % str(rc2))


# ---------------------------------------------------------------- 4. Objectives (Relay, Breakthrough) & Boss Round-1 Pressure
func _test_relay_breakthrough_boss() -> void:
	# 4A. Relay (hold): aiObjScore contesting + real AI behavior vs 0-kill Brace stall
	var c_off := _fresh(401)
	var c_on := _fresh(401)
	_make_run(c_off, false, 401, 2)
	_make_run(c_on, true, 401, 2)
	var hold_cfg := {
		"kind": "battle", "fac": "hegemony", "col": 3, "seed": 4049,
		"obj": "hold", "shape": "open", "map": "belt", "dep": "line",
		"enemies": [{"tpl": "h_dominion"}, {"tpl": "h_dominion"}, {"tpl": "h_picket"}, {"tpl": "h_picket"}]
	}
	var a_off := _api()
	var a_on := _api()
	a_off.set_ai_level("standard")
	a_on.set_ai_level("standard")
	a_off.new_battle(c_off.RUN, hold_cfg)
	a_on.new_battle(c_on.RUN, hold_cfg)

	# Place a player ship directly on the relay at score 1 (simulating Brace stall)
	for a in [a_off, a_on]:
		var o: Dictionary = a.R.B["obj"]
		o["score"] = 1
		var p0: Dictionary = a.R.caps("player")[0]
		p0["q"] = o["hex"]["q"]
		p0["r"] = o["hex"]["r"]
	var e_off: Dictionary = a_off.R.caps("enemy")[0]
	var e_on: Dictionary = a_on.R.caps("enemy")[0]
	var relay_h: Dictionary = a_on.R.B["obj"]["hex"]
	var near_v := {"q": relay_h["q"] + 1, "r": relay_h["r"]}
	var far_v := {"q": relay_h["q"] + 4, "r": relay_h["r"]}
	# Pick nearest enemy (k == 0)
	var es_off: Array = a_off.R.caps("enemy")
	var es_on: Array = a_on.R.caps("enemy")
	Rules.JSM.ssort(es_off, func(x, y): return a_off.R.hdist(x, relay_h) - a_off.R.hdist(y, relay_h))
	Rules.JSM.ssort(es_on, func(x, y): return a_on.R.hdist(x, relay_h) - a_on.R.hdist(y, relay_h))
	e_off = es_off[0]
	e_on = es_on[0]
	var sc_off_near: float = a_off.R.aiObjScore(e_off, near_v)
	var sc_on_near: float = a_on.R.aiObjScore(e_on, near_v)
	var sc_on_far: float = a_on.R.aiObjScore(e_on, far_v)
	check(sc_on_near > sc_off_near + 20.0 and sc_on_near > sc_on_far + 30.0,
		"item 4A: Relay aiObjScore strongly prioritizes contesting when player holds relay (ON near=%.1f, far=%.1f vs OFF near=%.1f)" % [sc_on_near, sc_on_far, sc_off_near])

	# Run real enemy turns against Braced player ships sitting on the relay: enemy must contest!
	var a_stall := _api()
	a_stall.set_ai_level("standard")
	a_stall.new_battle(c_on.RUN, hold_cfg)
	var o_st: Dictionary = a_stall.R.B["obj"]
	var p_ships: Array = a_stall.R.caps("player")
	p_ships[0]["q"] = o_st["hex"]["q"]; p_ships[0]["r"] = o_st["hex"]["r"]
	# Make player hulls tough so they survive to test pure objective contesting
	for p in p_ships:
		p["maxHp"] = 500; p["hp"] = 500
	var contested_round := false
	for rnd_i in range(4):
		if a_stall.R.jt(a_stall.R.B.get("over")): break
		for p in a_stall.R.caps("player"):
			if a_stall.R.canOrder(p, "brace"): a_stall.R.giveOrder(p, "brace")
			p["activated"] = true
		for e in a_stall.R.caps("enemy"):
			if a_stall.R.jt(a_stall.R.B.get("over")): break
			a_stall.R.aiUnit(e)
			e["activated"] = true
		var in_zone: int = a_stall.R.caps("enemy").filter(func(e): return a_stall.R.hdist(e, o_st["hex"]) <= 1).size()
		if in_zone >= 1:
			contested_round = true
		a_stall.R.B["round"] += 1
		a_stall.R.roundStartBoth()
	check(contested_round and int(o_st["score"]) < 3,
		"item 4A: enemies actively contest Relay vs 0-kill Brace stall (contested=%s, player_score=%d)" % [str(contested_round), int(o_st["score"])])

	# 4B. Breakthrough (break): pursuit wave + speed pressure + extraction reward bonus
	var c_cheap: String = str(c_on.cheapHull("corsair"))
	var brk_cfg := {
		"kind": "battle", "fac": "corsair", "col": 3, "seed": 4050,
		"obj": "break", "shape": "open", "map": "belt", "dep": "line",
		"enemies": [{"tpl": c_cheap}, {"tpl": c_cheap}, {"tpl": c_cheap}]
	}
	var a_brk := _api()
	a_brk.new_battle(c_on.RUN, brk_cfg)
	var enemy_count_0: int = a_brk.R.caps("enemy").size()
	a_brk.R.B["round"] = 2
	a_brk.R.objectiveTick([])
	check(a_brk.R.jt(a_brk.R.B["obj"].get("pursuitWarned")), "item 4B: Breakthrough warns of rear pursuit on Round 2")
	a_brk.R.B["round"] = 3
	a_brk.R.objectiveTick([])
	var pursuit_units: Array = a_brk.R.caps("enemy").filter(func(u): return a_brk.R.jt(u.get("pursuit")))
	check(a_brk.R.caps("enemy").size() == enemy_count_0 + 1 and pursuit_units.size() == 1,
		"item 4B: Breakthrough spawns a rear pursuit ship on Round 3 (%d -> %d)" % [enemy_count_0, a_brk.R.caps("enemy").size()])
	a_brk.R.B["round"] = 4
	a_brk.R.roundStartBoth()
	var sample_e: Dictionary = a_brk.R.caps("enemy")[0]
	var base_mp: int = max(1, int(sample_e["speed"]) - int(sample_e["st"]["engine"]))
	check(int(sample_e["mp"]) == base_mp + 1,
		"item 4B: Breakthrough Round 4+ grants enemy pursuers +1 movement (%d vs base %d)" % [int(sample_e["mp"]), base_mp])

	# Compare extraction win vs board-wipe win reward in campaign.rewardFlow
	var c_ex := _fresh(402)
	var c_wipe := _fresh(402)
	_make_run(c_ex, true, 402, 2)
	_make_run(c_wipe, true, 402, 2)
	for sh in c_ex.RUN["fleet"]: sh["hp"] = floor(float(c_ex.derive(sh)["maxHp"]) * 0.5)
	for sh in c_wipe.RUN["fleet"]: sh["hp"] = floor(float(c_wipe.derive(sh)["maxHp"]) * 0.5)
	var nd_ex: Dictionary = c_ex.RUN["map"]["cols"][1][0]
	var nd_wipe: Dictionary = c_wipe.RUN["map"]["cols"][1][0]
	nd_ex["rw"] = {"k": "cred"}; nd_wipe["rw"] = {"k": "cred"}
	c_ex.RUN["pos"] = nd_ex["id"]; c_ex.RUN["curNode"] = nd_ex["id"]
	c_wipe.RUN["pos"] = nd_wipe["id"]; c_wipe.RUN["curNode"] = nd_wipe["id"]
	var cr_ex0: float = float(c_ex.RUN["credits"])
	var cr_wipe0: float = float(c_wipe.RUN["credits"])
	var hp_ex0: float = float(c_ex.RUN["fleet"][0]["hp"])
	var hp_wipe0: float = float(c_wipe.RUN["fleet"][0]["hp"])
	c_ex.rewardFlow({"cfg": {"kind": "battle", "node": nd_ex["id"], "col": 1}, "kills": 0, "rounds": 3, "lost": [], "xp": [], "wrecks": [], "breakExtracted": true})
	c_wipe.rewardFlow({"cfg": {"kind": "battle", "node": nd_wipe["id"], "col": 1}, "kills": 0, "rounds": 3, "lost": [], "xp": [], "wrecks": []})
	var expected_ex_bonus := 25.0 + 10.0 * 2.0
	check(is_equal_approx((float(c_ex.RUN["credits"]) - cr_ex0) - (float(c_wipe.RUN["credits"]) - cr_wipe0), expected_ex_bonus),
		"item 4B: Breakthrough extraction pays +%s bonus credits over board wipe" % str(expected_ex_bonus))
	check(float(c_ex.RUN["fleet"][0]["hp"]) > hp_ex0 and float(c_wipe.RUN["fleet"][0]["hp"]) == hp_wipe0,
		"item 4B: Breakthrough extraction grants +8%% extra hull patch (%s vs %s)" % [str(c_ex.RUN["fleet"][0]["hp"]), str(c_wipe.RUN["fleet"][0]["hp"])])

	# Verify rules sets B["breakExtracted"] == true on actual exit-edge win
	var a_exit := _api()
	a_exit.new_battle(c_on.RUN, brk_cfg)
	var need: int = int(a_exit.R.B["obj"]["need"])
	var ps: Array = a_exit.R.caps("player")
	for i in range(need):
		ps[i]["exited"] = true; ps[i]["dead"] = true; ps[i]["fled"] = true
	a_exit.R.checkEnd()
	check(str(a_exit.R.B.get("over")) == "win" and a_exit.R.jt(a_exit.R.B.get("breakExtracted")),
		"item 4B: exiting across east edge marks B.breakExtracted = true when ON")

	# 4C. Boss Round-1 Pressure (bossCmdTick warns on Round 1, fires on Round 2)
	var boss_cfg := {
		"kind": "boss", "fac": "hegemony", "col": 6, "seed": 4051,
		"obj": "rout", "shape": "open", "map": "station", "dep": "line",
		"enemies": [{"tpl": "h_boss"}, {"tpl": "h_dominion"}]
	}
	var ab_off := _api()
	var ab_on := _api()
	ab_off.new_battle(c_off.RUN, boss_cfg)
	ab_on.new_battle(c_on.RUN, boss_cfg)
	check(ab_off.R.B.get("cmdENext") == null, "item 4C: OFF boss does not warn on Round 1")
	check(int(ab_on.R.B.get("cmdENext", 0)) == 2, "item 4C: ON boss warns immediately on Round 1 (cmdENext == 2)")
	ab_on.R.B["round"] = 2
	ab_on.R.bossCmdFire()
	check(ab_on.R.jt(ab_on.R.B.get("cmdEUsed")), "item 4C: ON boss unleashes Command on Round 2")

	# Full-HP Chorus boss restore converts overflow to tempHp on Round 2
	var ch_boss_cfg := {
		"kind": "boss", "fac": "chorus", "col": 6, "seed": 4052,
		"obj": "rout", "shape": "open", "map": "belt", "dep": "line",
		"enemies": [{"tpl": "b_boss"}, {"tpl": "b_drone"}]
	}
	var ab_ch := _api()
	ab_ch.new_battle(c_on.RUN, ch_boss_cfg)
	ab_ch.R.B["round"] = 2
	ab_ch.R.bossCmdFire()
	var ch_boss: Dictionary = ab_ch.R.caps("enemy").filter(func(u): return ab_ch.R.jt(u.get("boss")))[0]
	check(float(ab_ch.R.z0(ch_boss.get("tempHp"))) > 0.0,
		"item 4C: full-HP Chorus boss restore grants temporary hull (%s) on Round 2" % str(ch_boss.get("tempHp")))


# ---------------------------------------------------------------- 5. Attrition, Calibrated S1/S2 Boss & S3 Scaling, Retreat Cost
func _test_attrition_scaling_retreat() -> void:
	# 5A. Free post-win hull patch: 15% OFF vs 7% ON
	var c_off := _fresh(501)
	var c_on := _fresh(501)
	_make_run(c_off, false, 501, 1)
	_make_run(c_on, true, 501, 1)
	var s_off: Dictionary = c_off.RUN["fleet"][0]
	var s_on: Dictionary = c_on.RUN["fleet"][0]
	var mx: float = float(c_off.derive(s_off)["maxHp"])
	var start_hp: float = floor(mx * 0.4)
	s_off["hp"] = start_hp
	s_on["hp"] = start_hp
	var cfg := {"kind": "battle", "fac": "hegemony", "col": 0, "node": c_off.RUN["map"]["cols"][0][0]["id"], "obj": "rout"}
	c_off.stub_start(cfg)
	c_on.stub_start(cfg)
	c_off.B["campaign"] = true; c_on.B["campaign"] = true
	c_off.B["units"][0]["hp"] = start_hp; c_on.B["units"][0]["hp"] = start_hp
	c_off.finishBattle("win")
	c_on.finishBattle("win")
	check(is_equal_approx(float(s_off["hp"]), start_hp + float(c_off.jsround(mx * 0.15))),
		"item 5A: OFF post-win patch restores 15%% hull (%s -> %s)" % [str(start_hp), str(s_off["hp"])])
	check(is_equal_approx(float(s_on["hp"]), start_hp + float(c_on.jsround(mx * 0.07))),
		"item 5A: ON post-win patch restores 7%% hull (%s -> %s)" % [str(start_hp), str(s_on["hp"])])

	# 5B. Tactical retreat: +1 Hunter clock when ON and nemActive()
	var r_off := _fresh(502)
	var r_on := _fresh(502)
	_make_run(r_off, false, 502, 1)
	_make_run(r_on, true, 502, 1)
	r_off.ensureNemesis(); r_on.ensureNemesis()
	r_off.RUN["nemClock"] = 0; r_on.RUN["nemClock"] = 0
	var rcfg := {"kind": "battle", "fac": "hegemony", "col": 0, "node": r_off.RUN["map"]["cols"][0][0]["id"], "obj": "rout"}
	r_off.RUN["curNode"] = rcfg["node"]; r_on.RUN["curNode"] = rcfg["node"]
	r_off.stub_start(rcfg); r_on.stub_start(rcfg)
	r_off.B["campaign"] = true; r_on.B["campaign"] = true
	r_off.finishBattle("retreat")
	r_on.finishBattle("retreat")
	check(is_equal_approx(r_off.nemClockGet(), 0.0), "item 5B: OFF retreat leaves Hunter clock unchanged (%s)" % str(r_off.nemClockGet()))
	check(r_on.nemClockGet() > 0.0, "item 5B: ON retreat advances Hunter clock by +1 step (%s)" % str(r_on.nemClockGet()))

	# 5C. S3 Encounter Curve dip lifted + S1/S2/S3 Boss scaling calibration
	check(Rules.ENCOUNTER_FACTORS_PKG3A[1] == Rules.ENCOUNTER_FACTORS_V1[1],
		"item 5C: Sector 1 normal encounter curve stays untouched")
	var s3_ok := true
	for col in range(6):
		var v: float = float(Rules.ENCOUNTER_FACTORS_PKG3A[3][col])
		if v < 1.0 or v > 1.08 or v <= float(Rules.ENCOUNTER_FACTORS_V1[3][col]):
			s3_ok = false
	check(s3_ok, "item 5C: Sector 3 encounter curve cols 0..5 cleanly lifted to 1.00..1.07 (%s)" % str(Rules.ENCOUNTER_FACTORS_PKG3A[3]))

	for sec in [1, 2, 3]:
		var boff := _fresh(510 + sec)
		var bon := _fresh(510 + sec)
		_make_run(boff, false, 510 + sec, sec)
		_make_run(bon, true, 510 + sec, sec)
		var bcfg := {
			"kind": "boss", "fac": "hegemony", "col": 6, "seed": 500 + sec,
			"obj": "rout", "shape": "open", "map": "station", "dep": "line",
			"enemies": [{"tpl": "h_boss"}]
		}
		var ao := _api(); var an := _api()
		ao.new_battle(boff.RUN, bcfg)
		an.new_battle(bon.RUN, bcfg)
		var uo: Dictionary = ao.R.caps("enemy")[0]
		var un: Dictionary = an.R.caps("enemy")[0]
		var want_sc: float = Rules.BOSS_SCALE_PKG3A_MULT[sec]
		var want_dm: float = Rules.BOSS_DMG_PKG3A_MULT[sec]
		check(float(un["maxHp"]) > float(uo["maxHp"]) and absf(float(un["maxHp"]) / float(uo["maxHp"]) - want_sc) < 0.03,
			"item 5C: S%d boss maxHp scaled by %.2fx (%s -> %s)" % [sec, want_sc, str(uo["maxHp"]), str(un["maxHp"])])
		check(is_equal_approx(float(un["dmg"]) / float(uo["dmg"]), want_dm),
			"item 5C: S%d boss dmg scaled by %.2fx (%.3f -> %.3f)" % [sec, want_dm, float(uo["dmg"]), float(un["dmg"])])
		if sec == 2:
			var i_off := MapIntel.new(boff)
			var i_on := MapIntel.new(bon)
			var bnode_off: Dictionary = boff.RUN["map"]["cols"][6][0]
			var bnode_on: Dictionary = bon.RUN["map"]["cols"][6][0]
			check(float(i_on.danger(bnode_on)["ratio"]) > float(i_off.danger(bnode_off)["ratio"]) * 1.3,
				"item 5C: MapIntel reflects elevated S2 boss danger (%.2f -> %.2f)" % [float(i_off.danger(bnode_off)["ratio"]), float(i_on.danger(bnode_on)["ratio"])])


# ---------------------------------------------------------------- 6. Sim & CLI wiring smoke
func _test_sim_wiring() -> void:
	check(BalanceSim._parse_balance_pack("pkg3a") == "pkg3a" and BalanceSim._parse_balance_pack("1") == "pkg3a"
		and BalanceSim._parse_balance_pack("") == "" and BalanceSim._parse_balance_pack("0") == ""
		and BalanceSim._parse_balance_pack("bogus") == "__invalid__",
		"item 6: BalanceSim._parse_balance_pack handles pkg3a, 1, empty, 0 and invalid")

	var c := _fresh(601)
	var battle := SimRun.SimBattle.new()
	check(battle.load_tables("res://rules/data/tables.json") == "", "item 6: SimBattle tables load")
	var sim := SimRun.new(c, battle, SimRun.Bot.new(battle))
	sim.balance_pack = "pkg3a"
	c.META = c.defaultMeta()
	c.META["admirals"]["vex"] = true
	c.rng.rnd_seed(601)
	c.picked_faction = "voidsworn"
	c.picked_admiral = "vex"
	c.balance_pack_choice = (sim.balance_pack == Campaign.BALANCE_PACK_PKG3A)
	c.act("startRun")
	check(c.RUN != null and c.RUN.get("balancePack") == "pkg3a" and c.balancePackOn(),
		"item 6: SimRun with balance_pack=pkg3a starts a pkg3a run")
	var c_def := _fresh(602)
	c_def.META = c_def.defaultMeta()
	c_def.META["admirals"]["vex"] = true
	c_def.rng.rnd_seed(602)
	c_def.picked_faction = "voidsworn"
	c_def.picked_admiral = "vex"
	c_def.balance_pack_choice = false
	c_def.act("startRun")
	check(c_def.RUN != null and not c_def.RUN.has("balancePack") and not c_def.balancePackOn(),
		"item 6: SimRun with empty balance_pack omits balancePack")


func _run() -> void:
	_test_options_pack_and_saves()
	_test_hunt_flagship_protection()
	_test_elites_and_relic_preview()
	_test_relay_breakthrough_boss()
	_test_attrition_scaling_retreat()
	_test_sim_wiring()
	print("pkg3a_4049_check: %s (%d passed, %d failed)" % ["PASS" if fails == 0 else "FAIL", passed, fails])
	quit(0 if fails == 0 else 1)
