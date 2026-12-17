# Issue #4049 Package 3A: difficulty and objective fixes, built as the Balance test pack (R377 options pack, RULEBOOK 9.19).
# Every rule here runs only with RUN.balancePack = "pkg3a"; each item is checked off and on.
#   0. The switch: below Experimental mode on the admiral desk (which stays the first control), carried into the run only when
#      on, kept by Back, a save and Continue, off for old saves, never written on a default run, shown on the map;
#      BALANCE_PACK=pkg3a in the sims and --balance-pack in the text playtest, a typo stops them. Off, the map, the campaign
#      random stream and every encounter budget are what they were.
#   1. Hunt and Flagship: a sturdier quarry; in round 1 its starting escorts screen it (25% less hull damage) and a kill does
#      not scatter them until two fall, they lose half their command points or the next round starts; the forecasts use the
#      same screen factor as the hit.
#   2. Elites: a bigger budget (no extra hull since the Dec 17 tune); a two-piece salvage offer rolled with the map, shown on
#      it, paid on the win (a Hunter fight on another stop too); a gap takes a piece no other elite shows; 4A retires the
#      Logbook in every column.
#   3. Relay contesters close on a held relay; Breakthrough pursuit waves, a harder chase and an extraction bonus; bosses warn
#      in round 1 and close in; since the tune a repair on full hull banks no temporary hull (a leftover mark still fades).
#   4. An 11% free patch after a win, a Hunter clock step on a retreat, sturdier Sector 1 and 2 bosses, the Sector 3 curve.
# Headless:
#   godot --headless --path godot --script res://campaign/test/pkg3a_4049_check.gd
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Rules := preload("res://rules/rules.gd")
const JSM := preload("res://rules/jsm.gd")
const Campaign := preload("res://campaign/campaign.gd")
const View := preload("res://campaign/campaign_view.gd")
const SimRun := preload("res://rules/sim/sim_run.gd")
const BalanceSim := preload("res://rules/sim/balance_sim.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const CampaignTips := preload("res://ui/campaign/campaign_tips.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")

const FLEET := ["cathedral", "penitent", "harrow", "warden"]
const ESCORTED := ["h_dominion", "h_vanguard", "h_interdictor", "h_interdictor", "h_picket", "h_picket"]
const OLD_NAMES := ["Voidsworn", "Hegemony", "Corsair", "Ithar", "Deathless", "Nemesis"]

var fails := 0
var passed := 0


func _initialize() -> void:
	GUARD.arm(self, "pkg3a_4049_check", 300.0)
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


func _run_pack(seed_val: int, pack: bool) -> Campaign:
	var c := _fresh(seed_val)
	c.newRun("vex", "voidsworn", {"balancePack": "pkg3a"} if pack else {})
	return c


# A battle on the real rules, with or without the pack in its run.
func _battle(pack: bool, S: Dictionary) -> API:
	var api := API.new()
	var err := api.load_rules()
	if err != "": check(false, "rules load (%s)" % err)
	var R = api.R
	R.UID = 1; R.rng.rnd_seed(int(S.get("seed", 7))); R.AI_LEVEL = str(S.get("ai", "veteran"))
	var run := {"admiral": "vex", "fac": "voidsworn", "credits": 0, "cpCap": 40, "sector": int(S["sector"]), "relics": [], "inventory": [],
		"fleet": [], "boons": [], "patrons": [], "stats": {"battles": 0, "elites": 0, "bosses": 0, "kills": 0}, "fallen": []}
	if pack: run["balancePack"] = Rules.BALANCE_PACK_ID
	R.RUN = run
	for t in S.get("fleet", FLEET): run["fleet"].append(R.newShip(t, false))
	run["flagUid"] = run["fleet"][0]["uid"]
	var cfg := {"kind": S.get("kind", "battle"), "fac": S.get("fac", "hegemony"), "col": S.get("col", 3), "seed": int(S.get("seed", 7)), "obj": S["obj"],
		"shape": "open", "map": "belt", "dep": "line"}
	if S.has("alt"): cfg["alt"] = S["alt"]
	cfg["enemies"] = S.get("enemies", ESCORTED).map(func(t): return {"tpl": t})
	api.new_battle(run, cfg)
	return api


func _flag(R) -> Variant:
	for u in R.B["units"]:
		if u["side"] == "enemy" and R.jt(u.get("flagship")): return u
	return null


func _kill(R, u) -> void:
	u["hp"] = 0
	R.killUnit(u, null)


func _logged(R, text: String) -> bool:
	return R.B["log"].any(func(e): return str(e.get("m", "")).contains(text))


func _all_nodes(c: Campaign) -> Array:
	var out := []
	for col in c.RUN["map"]["cols"]:
		for n in col: out.append(n)
	return out


func _elites(c: Campaign) -> Array:
	return _all_nodes(c).filter(func(n): return n["type"] == "elite")


func _texts(node: Node, out: Array) -> void:
	if node is Label or node is RichTextLabel or node is Button: out.append(str(node.text))
	for ch in node.get_children(): _texts(ch, out)


func _first_button(node: Node) -> Variant:
	if node is BaseButton: return node
	for ch in node.get_children():
		var b = _first_button(ch)
		if b != null: return b
	return null


func _copy_ok(text: String, what: String) -> void:
	var hits := OLD_NAMES.filter(func(w): return text.contains(w))
	check(hits.is_empty(), what + " uses no retired name " + str(hits))
	check(not text.contains(String.chr(0x2014)), what + " has no em dash")
	check(not text.to_lower().contains("relic"), what + " says salvage, not relic")


func _render(c: Campaign) -> CampaignUI:
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.C = c
	ui.teaching = CampaignTips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	ui.set_process(false)
	ui.use_3d_map = false
	ui.map3d.intel = MapIntel.new(c)
	ui.render()
	return ui


func _sim_battle():
	var battle := SimRun.SimBattle.new()
	var err: String = battle.load_tables("res://rules/data/tables.json")
	check(err == "", "sim battle tables load (%s)" % err)
	return battle


# A campaign run (with its fleet) fought on the sim's rules: the path a real fight takes through finish_battle.
func _campaign_fight(c: Campaign, obj: String, enemies: Array, kind := "battle", extra := {}):
	var battle = _sim_battle()
	battle.RUN = c.RUN
	battle.AI_LEVEL = "standard"
	var cfg := {"seed": 7, "kind": kind, "fac": "hegemony", "obj": obj, "col": 3, "map": "belt", "shape": "open", "arena": "strip", "dep": "line",
		"enemies": enemies.map(func(id): return {"tpl": id})}
	cfg.merge(extra, true)
	battle.startBattle(cfg)
	battle.B["campaign"] = true
	return battle


# ---------------------------------------------------------------- 0. the switch
func _test_switch() -> void:
	var c := _fresh(1050)
	check(Rules.BALANCE_PACK_ID == "pkg3a" and not c.balance_pack_choice and not c.balancePackOn(), "item 0: the pack id is pkg3a and the switch starts off")
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.set_process(false)
	ui.C = c
	c.titleScreen()
	c.act("newRunScreen")
	var options := ui._run_options()
	var first = _first_button(options)
	var trial := options.find_child("MapTrialToggle", true, false) as CheckBox
	var trial_words := options.find_child("TrialExplanation", true, false)
	var pack := options.find_child("BalancePackToggle", true, false) as CheckBox
	var words := options.find_child("BalancePackExplanation", true, false) as Label
	check(first != null and str(first.name) == "MapTrialToggle", "item 0: Experimental mode stays the drawer's first control (%s)" % (str(first.name) if first != null else "none"))
	var boxes := options.find_children("*", "CheckBox", true, false)
	check(not boxes.is_empty() and boxes[0] == trial, "item 0: Experimental mode stays the drawer's first check box")
	check(pack != null and not pack.button_pressed and words != null, "item 0: the Balance test pack switch and its words are in the drawer, off")
	if pack == null or trial == null or trial_words == null or words == null:
		options.free(); ui.queue_free(); return
	check(trial.get_index() < trial_words.get_index() and trial_words.get_index() < pack.get_index() and pack.get_index() < words.get_index(),
		"item 0: the switch and its words sit below Experimental mode and its words")
	_copy_ok(pack.text + " " + pack.tooltip_text + " " + words.text, "item 0: the switch's words")
	var patch_words := "%d%% free repair" % roundi(Campaign.PKG3A_PATCH * 100.0)
	check(words.text.contains(patch_words), "item 0: the switch's words quote the pack's patch (%s)" % patch_words)
	pack.button_pressed = true
	check(c.balance_pack_choice and not c.map_trial_choice, "item 0: the switch sets its own choice, not Experimental mode")
	check(ui._run_opts_summary().contains("balance test"), "item 0: the drawer's summary names the pack (%s)" % ui._run_opts_summary())
	pack.button_pressed = false
	check(not c.balance_pack_choice, "item 0: the switch turns back off")
	trial.button_pressed = true
	pack.button_pressed = true
	options.free()
	c.act("startRun")
	check(c.RUN != null and c.RUN.get("balancePack") == "pkg3a" and c.balancePackOn() and c.RUN.get("mapTrial") == true, "item 0: Launch carries the pack (and Experimental mode) into the run")
	var first_map = c.RUN["map"].duplicate(true)
	c.act("backToSetup")
	check(c.RUN == null and c.balance_pack_choice and c.map_trial_choice, "item 0: Back from the flagship page keeps both choices")
	c.act("startRun")
	check(c.RUN.get("balancePack") == "pkg3a" and JSON.stringify(c.RUN["map"]) == JSON.stringify(first_map), "item 0: Launch after Back uses the pack and rolls the same map and offers")
	c.act("pickAspect", c.W["aspOffer"][0])
	c.act("closeModal")
	c.act("optBalancePack", "0")
	check(c.RUN.get("balancePack") == "pkg3a", "item 0: the switch cannot change an active run")
	c.act("saveQuit")
	var saved_on := c.save_text()
	var restored := Campaign.new()
	restored.load_tables(); restored.persist_on = false; restored.fixed_clock = true
	restored.load_save_text(saved_on)
	restored.titleScreen()
	restored.act("continueRun")
	check(restored.RUN != null and restored.RUN.get("balancePack") == "pkg3a" and restored.balancePackOn(), "item 0: the save keeps the pack after Continue")
	check(_elites(restored).all(func(n): return n.get("relicOffer") is Array and n["relicOffer"].size() == 2), "item 0: the save keeps the elites' salvage offers")
	check(View.header(restored).get("balance_pack") == true, "item 0: the map header reports the pack on")
	ui.C = restored
	var rail := ui._briefing_column()
	var status := rail.find_child("BalancePackStatus", true, false) as Label
	check(status != null and status.text == "Balance test pack on", "item 0: the map shows the pack is on")
	rail.free()
	var old_save: Dictionary = JSON.parse_string(saved_on)
	old_save["run"].erase("balancePack")
	restored.load_save_text(JSON.stringify(old_save))
	restored.titleScreen()
	restored.act("continueRun")
	check(restored.RUN != null and not restored.RUN.has("balancePack") and not restored.balancePackOn(), "item 0: a save without the flag loads with the pack off")
	check(View.header(restored).get("balance_pack") == false, "item 0: the map header reports the pack off")
	rail = ui._briefing_column()
	check(rail.find_child("BalancePackStatus", true, false) == null, "item 0: no pack label while it is off")
	rail.free()
	c.SAVED_RUN = null
	c.act("newRunScreen")
	ui.C = c
	options = ui._run_options()
	pack = options.find_child("BalancePackToggle", true, false) as CheckBox
	check(pack != null and not pack.button_pressed, "item 0: a later new run starts with the switch off")
	options.free()
	c.act("startRun")
	check(not c.RUN.has("balancePack") and c.SAVED_RUN is Dictionary and not c.SAVED_RUN.has("balancePack"), "item 0: a default run never writes the flag")
	check(not c.save_text().contains("balancePack") and not c.save_text().contains("relicOffer"), "item 0: the default save holds no pack keys")
	c.balance_pack_choice = true
	c.titleScreen()
	check(not c.balance_pack_choice, "item 0: the title screen clears an unlaunched choice")
	ui.queue_free()


# ---------------------------------------------------------------- 0b. off means unchanged
func _test_off_unchanged() -> void:
	var off := _run_pack(77, false)
	var on := _run_pack(77, true)
	var on_bool := _fresh(77)
	on_bool.newRun("vex", "voidsworn", {"balancePack": true})
	var typo := _fresh(77)
	typo.newRun("vex", "voidsworn", {"balancePack": "pkg3b"})
	check(not off.RUN.has("balancePack") and on.RUN.get("balancePack") == "pkg3a" and on_bool.RUN.get("balancePack") == "pkg3a" and not typo.RUN.has("balancePack"),
		"item 0: newRun writes the flag only for true or pkg3a")
	check(off.rng.rng_s == on.rng.rng_s, "item 0: the salvage preview leaves the campaign random stream where it was")
	var same := true; var stray := 0; var shown := 0; var elites := 0
	var a_nodes := _all_nodes(off); var b_nodes := _all_nodes(on)
	same = a_nodes.size() == b_nodes.size()
	for i in mini(a_nodes.size(), b_nodes.size()):
		var a: Dictionary = a_nodes[i]; var b: Dictionary = b_nodes[i].duplicate(true)
		if a.has("relicOffer"): stray += 1
		if b["type"] == "elite": elites += 1
		if b.has("relicOffer"): shown += 1; b.erase("relicOffer")
		if JSON.stringify(a) != JSON.stringify(b): same = false
	check(same and JSON.stringify(off.RUN["map"]["edges"]) == JSON.stringify(on.RUN["map"]["edges"]), "item 0: the pack's map has the same stops, fights and routes")
	check(stray == 0 and elites > 0 and shown == elites, "item 0: only the pack's elites carry a salvage offer (%d of %d)" % [shown, elites])
	# every encounter budget off is the old one: elites 1.05, the old Sector 3 curve; the sims' fleet-power cells move the same way
	var api := API.new(); api.load_rules()
	var ramp = api.R.RAMP
	var power := func(): return 9.0
	var ok_off := true; var ok_s12 := true; var ok_s3 := true; var ok_elite := true; var ok_boss3 := true; var ok_cells := true
	for curve in [true, false]:
		var run_off := {"fleet": [], "heat": []}
		if curve: run_off["encounterCurve"] = Rules.ENCOUNTER_CURVE_V1
		var run_on := run_off.duplicate(true); run_on["balancePack"] = "pkg3a"
		for s in [1, 2, 3]:
			for col in [0, 1, 3, 4, 6]:
				for ai in ["standard", "veteran"]:
					var b_off := Rules.encounter_budget(ramp, run_off, s, col, "battle", ai, power, null)
					var e_off := Rules.encounter_budget(ramp, run_off, s, col, "elite", ai, power, null)
					var b_on := Rules.encounter_budget(ramp, run_on, s, col, "battle", ai, power, null)
					var e_on := Rules.encounter_budget(ramp, run_on, s, col, "elite", ai, power, null)
					var boss_off := Rules.encounter_budget(ramp, run_off, s, col, "boss", ai, power, null)
					var boss_on := Rules.encounter_budget(ramp, run_on, s, col, "boss", ai, power, null)
					if not is_equal_approx(e_off / b_off, 1.05): ok_off = false
					if not is_equal_approx(e_on / b_on, float(Rules.PKG3A_ELITE_BUDGET[s])): ok_elite = false
					if s < 3 and (b_on != b_off or boss_on != boss_off): ok_s12 = false
					var want := float(Rules.PKG3A_S3_FACTORS[col]) / float(Rules.ENCOUNTER_FACTORS_V1[3][col])
					if s == 3 and curve and not is_equal_approx(b_on / b_off, want): ok_s3 = false
					if s == 3 and not curve and not is_equal_approx(b_on / b_off, want): ok_cells = false
					if s == 3 and not is_equal_approx(boss_on / boss_off, 1.0 / float(Rules.ENCOUNTER_FACTORS_V1[3][col])): ok_boss3 = false
	check(ok_off, "item 0: off, an elite budget is still 1.05 times a battle's")
	var eb: Array = Rules.PKG3A_ELITE_BUDGET
	var eb_tuned := eb.size() == 4 and is_equal_approx(eb[1], 1.15) and is_equal_approx(eb[2], 1.18) and is_equal_approx(eb[3], 1.18)
	check(ok_elite and eb_tuned, "item 2: on, an elite budget is 1.15, 1.18 and 1.18 times a battle's in Sectors 1, 2 and 3 (%s)" % str(eb.slice(1)))
	check(ok_s12, "item 4: on, Sector 1 and 2 battle and boss budgets are unchanged")
	check(ok_s3, "item 4: on, the Sector 3 curve rises 1.00 to 1.08 instead of dipping to 0.884")
	check(ok_boss3, "item 4: on, a Sector 3 boss fight's escorts use 1.0, not the dip")
	check(ok_cells, "item 4: on, the sims' fleet-power cells get the same Sector 3 change as the curve")
	var curve_vals: Array = Rules.PKG3A_S3_FACTORS
	var rising := true
	for i in range(1, curve_vals.size()):
		if curve_vals[i] < curve_vals[i - 1]: rising = false
	check(rising and is_equal_approx(curve_vals[0], 1.0) and is_equal_approx(curve_vals[6], 1.08), "item 4: the pack's Sector 3 curve never dips")


# ---------------------------------------------------------------- 1. Hunt and Flagship decapitation
func _test_decapitation() -> void:
	var off := _battle(false, {"sector": 2, "obj": "hunt"})
	var on := _battle(true, {"sector": 2, "obj": "hunt"})
	var fo = _flag(off.R); var fn = _flag(on.R)
	check(fo != null and fn != null and fo["tpl"] == "h_dominion" and fn["tpl"] == "h_dominion", "item 1: both Hunt fights mark the Battleship as the quarry")
	if fo == null or fn == null: return
	check(not off.R.balancePackOn() and on.R.balancePackOn(), "item 1: the rules read the pack from the run")
	check(fn["maxHp"] == JSM.jsround(float(fo["maxHp"]) * Rules.PKG3A_FLAG_HULL) and fn["hp"] == fn["maxHp"], "item 1: the quarry's hull is 35%% higher on (%s against %s)" % [str(fn["maxHp"]), str(fo["maxHp"])])
	var secs := 0.0
	for k in fn["sec"]: secs += float(fn["sec"][k]["max"])
	check(absf(secs - float(fn["maxHp"])) <= 2.0 and fn["sec"]["mid"]["hp"] == fn["sec"]["mid"]["max"], "item 1: its hull sections are rebuilt to the new hull")
	check(float(fo["shMax"]) <= 0.0 or fn["shMax"] == JSM.jsround(float(fo["shMax"]) * Rules.PKG3A_FLAG_HULL), "item 1: its shields rise with it (%s against %s)" % [str(fn["shMax"]), str(fo["shMax"])])
	var esc_off = off.R.caps("enemy").filter(func(u): return not off.R.jt(u.get("flagship")))
	var esc_on = on.R.caps("enemy").filter(func(u): return not on.R.jt(u.get("flagship")))
	check(esc_off.all(func(u): return esc_on.any(func(w): return w["tpl"] == u["tpl"] and w["maxHp"] == u["maxHp"])), "item 1: the escorts are not changed")
	var o_on = on.R.B["obj"]
	var cp := 0.0
	for u in esc_on: cp += float(u["t"]["cp"]) if on.R.jt(u["t"].get("cp")) else 1.0
	check(o_on.get("screen") is Dictionary and o_on["screen"].size() == esc_on.size() and esc_on.all(func(u): return o_on["screen"].has(str(u["id"])))
		and is_equal_approx(float(o_on.get("screenCP", -1)), cp) and not off.R.B["obj"].has("screen"), "item 1: on, the starting escorts and their command points (%s) are written down" % str(cp))
	check(_logged(on.R, "escorts screen the enemy flagship") and not _logged(off.R, "escorts screen"), "item 1: on, the opening log says the escort screens the flagship")
	# round 1: the screen takes 25% off the quarry's hull damage; from round 2 it is gone
	var att = on.R.caps("player")[0]
	var w := {"k": "gun", "pierce": 1.0, "armorPierce": 1.0, "crit": -999}
	var keep := {"hp": fn["hp"], "shp": fn.get("shp"), "sec": fn["sec"].duplicate(true)}
	var r1: Dictionary = on.R.applyHit(att, w, fn, 40.0, 0)
	fn["hp"] = keep["hp"]; fn["shp"] = keep["shp"]; fn["sec"] = keep["sec"].duplicate(true); on.R.syncShields(fn)
	on.R.B["round"] = 2
	var r2: Dictionary = on.R.applyHit(att, w, fn, 40.0, 0)
	on.R.B["round"] = 1
	fn["hp"] = keep["hp"]; fn["shp"] = keep["shp"]; fn["sec"] = keep["sec"].duplicate(true); on.R.syncShields(fn)
	check(float(r2["hull"]) > 0.0 and absf(float(r1["hull"]) - float(r2["hull"]) * Rules.PKG3A_HUNT_R1_SCREEN) <= 1.0,
		"item 1: on, round 1 hull damage to the quarry is 25%% lower while the screen holds (%s against %s)" % [str(r1["hull"]), str(r2["hull"])])
	_kill(off.R, fo)
	check(str(off.R.B["over"]) == "win" and off.R.jt(off.R.B.get("routed")), "item 1: off, a round 1 kill still scatters the escort at once")
	_kill(on.R, fn)
	check(not on.R.jt(on.R.B.get("over")) and on.R.caps("enemy").size() == esc_on.size(), "item 1: on, a round 1 kill with the escort intact does not end the fight")
	check(_logged(on.R, "escorts hold formation"), "item 1: on, the log says the escort fights on")
	var once: int = on.R.B["log"].filter(func(e): return str(e.get("m", "")).contains("escorts hold formation")).size()
	on.R.checkEnd()
	check(once == 1 and on.R.B["log"].filter(func(e): return str(e.get("m", "")).contains("escorts hold formation")).size() == 1, "item 1: on, the hold is logged once")
	on.R.B["round"] = 2
	on.R.objectiveTick([])
	check(str(on.R.B["over"]) == "win" and on.R.jt(on.R.B.get("routed")), "item 1: on, the next round's tick scatters them and wins")
	# the next round's start settles it the same way
	var rs := _battle(true, {"sector": 2, "obj": "hunt"})
	_kill(rs.R, _flag(rs.R))
	rs.R.B["round"] = 2
	rs.R.roundStartBoth()
	check(str(rs.R.B["over"]) == "win" and rs.R.end_cause == "flagship", "item 1: on, the round 2 start settles it (%s)" % rs.R.end_cause)
	# two escorts down first: the quarry's death scatters at once, even in round 1
	var thin := _battle(true, {"sector": 2, "obj": "hunt"})
	for p in thin.R.caps("enemy").filter(func(u): return u["tpl"] == "h_picket"): _kill(thin.R, p)
	_kill(thin.R, _flag(thin.R))
	check(str(thin.R.B["over"]) == "win", "item 1: on, with two escorts down a round 1 kill scatters the rest")
	# one escort down holds; the second breaks it, after the kill as well as before
	var light := _battle(true, {"sector": 2, "obj": "hunt", "enemies": ["h_dominion", "h_picket", "h_picket", "h_picket"]})
	var pk = light.R.caps("enemy").filter(func(u): return u["tpl"] == "h_picket")
	_kill(light.R, _flag(light.R))
	_kill(light.R, pk[0])
	check(not light.R.jt(light.R.B.get("over")), "item 1: on, one of three escorts down still holds")
	_kill(light.R, pk[1])
	check(str(light.R.B["over"]) == "win" and light.R.jt(light.R.B.get("routed")), "item 1: on, the second escort down breaks the screen")
	# one escort down that leaves half their command points or less (5 of 11): the same
	var half := _battle(true, {"sector": 2, "obj": "hunt", "enemies": ["h_dominion", "h_dominion", "h_vanguard", "h_picket"]})
	var big = half.R.caps("enemy").filter(func(u): return u["tpl"] == "h_dominion" and not half.R.jt(u.get("flagship")))
	check(big.size() == 1, "item 1: the second Battleship is an escort")
	for u in big: _kill(half.R, u)
	_kill(half.R, _flag(half.R))
	check(str(half.R.B["over"]) == "win", "item 1: on, an escort cut to half its command points scatters in round 1")
	# a reinforcement never stands in for a lost escort; a captured escort counts as lost; a wreck rising next round still stands
	var reinf := _battle(true, {"sector": 2, "obj": "hunt", "enemies": ["h_dominion", "h_picket", "h_picket", "h_picket"]})
	var rp = reinf.R.caps("enemy").filter(func(u): return u["tpl"] == "h_picket")
	for i in 3:
		var nu = reinf.R.makeUnit("enemy", "h_picket", {"fac": "hegemony"})
		nu["q"] = rp[0]["q"]; nu["r"] = rp[0]["r"] + 3 + i; nu["reinf"] = true
		reinf.R.B["units"].append(nu)
	_kill(reinf.R, rp[0]); _kill(reinf.R, rp[1])
	_kill(reinf.R, _flag(reinf.R))
	check(str(reinf.R.B["over"]) == "win", "item 1: on, reinforcements do not keep a broken screen holding")
	var cap := _battle(true, {"sector": 2, "obj": "hunt", "enemies": ["h_dominion", "h_picket", "h_picket", "h_picket"]})
	for u in cap.R.caps("enemy").filter(func(x): return x["tpl"] == "h_picket").slice(0, 2):
		u["side"] = "player"; u["captured"] = true
	_kill(cap.R, _flag(cap.R))
	check(str(cap.R.B["over"]) == "win", "item 1: on, captured escorts count as lost")
	var rise := _battle(true, {"sector": 2, "obj": "hunt", "enemies": ["h_dominion", "h_picket", "h_picket", "h_picket"]})
	var rpk = rise.R.caps("enemy").filter(func(x): return x["tpl"] == "h_picket")
	rpk[0]["dead"] = true; rpk[0]["hp"] = 0; rpk[0]["riseAt"] = 2
	_kill(rise.R, rpk[1])
	_kill(rise.R, _flag(rise.R))
	check(not rise.R.jt(rise.R.B.get("over")), "item 1: on, an escort wreck that rises next round still counts as standing")
	# the Flagship objective holds the same way (and its command point rout waits too), and its next round tick ends it
	var flag := _battle(true, {"sector": 2, "obj": "flagship"})
	var ff = _flag(flag.R)
	check(ff != null and str(flag.R.B["obj"]["type"]) == "flagship" and flag.R.B["obj"].get("screen") is Dictionary, "item 1: a Flagship fight marks its quarry and its screen")
	if ff == null: return
	_kill(flag.R, ff)
	check(not flag.R.jt(flag.R.B.get("over")), "item 1: on, a round 1 Flagship kill with an intact escort does not end the fight")
	flag.R.B["round"] = 2
	flag.R.objectiveTick([])
	check(str(flag.R.B["over"]) == "win" and flag.R.jt(flag.R.B.get("routed")), "item 1: on, the Flagship fight ends at the next round's tick")
	var flag_off := _battle(false, {"sector": 2, "obj": "flagship"})
	_kill(flag_off.R, _flag(flag_off.R))
	check(str(flag_off.R.B["over"]) == "win", "item 1: off, the Flagship fight still ends on the kill")
	# a boss fight's quarry is never touched
	var boss := _battle(true, {"sector": 2, "kind": "boss", "obj": "rout", "enemies": ["h_boss", "h_picket"]})
	check(not boss.R.B["obj"].has("screen"), "item 1: a boss fight gets no escort screen")
	_test_hunter_screen()
	_test_screen_forecast()
	_test_veteran_screen()


# Astra R1 finding 1: the forecasts (expectedVs for the AI and the kill preview, previewVolley for the HUD) use the same round 1
# screen factor as the real hit, so a forecast kill is a real kill in round 1 and the factor is gone in round 2.
func _test_screen_forecast() -> void:
	for pack in [false, true]:
		var api := _battle(pack, {"sector": 2, "obj": "hunt"})
		var R = api.R
		var fq = _flag(R)
		var att = R.caps("player")[0]
		var gi := -1
		for i in att["weapons"].size():
			if att["weapons"][i].get("k") != "flak": gi = i; break
		check(fq != null and gi >= 0, "item 1: the forecast test has a quarry and a gun (%s)" % ("on" if pack else "off"))
		if fq == null or gi < 0: continue
		var w: Dictionary = att["weapons"][gi]
		w["crit"] = -999   # one landed hit at the forecast's expected raw damage, so the two must agree
		fq["shp"] = 0; R.syncShields(fq)
		var keep := {"hp": fq["hp"], "sec": fq["sec"].duplicate(true)}
		var fc := {}; var hit := {}; var pv := {}
		for rd in [1, 2]:
			R.B["round"] = rd
			var e: Dictionary = R.expectedVs(att, w, fq)
			fc[rd] = float(e["hull"])
			pv[rd] = float(R.previewVolley(att, [gi], fq)[gi]["hull"])
			hit[rd] = float(R.applyHit(att, w, fq, float(e["raw"]), int(e["quad"]))["hull"])
			fq["hp"] = keep["hp"]; fq["sec"] = keep["sec"].duplicate(true)
		R.B["round"] = 1
		var tag := "on" if pack else "off"
		var k := Rules.PKG3A_HUNT_R1_SCREEN if pack else 1.0
		check(fc[2] > 0.0 and hit[1] == JSM.jsround(fc[1]) and hit[2] == JSM.jsround(fc[2]),
			"item 1: %s, the forecast hull is the real hull in round 1 (%.3f, hit %s) and round 2 (%.3f, hit %s)" % [tag, fc[1], str(hit[1]), fc[2], str(hit[2])])
		check(is_equal_approx(fc[1], fc[2] * k) and pv[2] > 0.0 and is_equal_approx(pv[1], pv[2] * k),
			"item 1: %s, both forecasts take x%.2f in round 1 and x1 in round 2 (expected %.3f/%.3f, HUD %.3f/%.3f)" % [tag, k, fc[1], fc[2], pv[1], pv[2]])
		check(is_equal_approx(R._pkg3aScreenMult(fq), k) and R._pkg3aScreenMult(att) == 1.0, "item 1: %s, the one screen factor is x%.2f on the quarry and x1 on anyone else" % [tag, k])
		if not pack: continue
		# hull between the two: round 1 forecasts and lands no kill, round 2 forecasts and lands one
		fq["hp"] = JSM.jsround((fc[1] + fc[2]) / 2.0)
		var kills := {}
		for rd in [1, 2]:
			R.B["round"] = rd
			var e: Dictionary = R.expectedVs(att, w, fq)
			var hp0 = fq["hp"]
			R.applyHit(att, w, fq, float(e["raw"]), int(e["quad"]))
			kills[rd] = [float(e["hull"]) >= float(hp0), float(fq["hp"]) <= 0.0]
			fq["hp"] = hp0; fq["sec"] = keep["sec"].duplicate(true)
		R.B["round"] = 1
		check(kills[1] == [false, false] and kills[2] == [true, true], "item 1: on, the kill forecast matches the real hit (round 1 %s, round 2 %s)" % [str(kills[1]), str(kills[2])])


# Astra 6.3 R2 finding 2: the Veteran AI's threat cell takes the same round 1 screen as applyHit and both forecasts, so the
# quarry reads the danger to it at x0.75 while its escorts hold and x1 from round 2 (x1 in both rounds without the pack).
func _test_veteran_screen() -> void:
	for pack in [false, true]:
		var tag := "on" if pack else "off"
		var api := _battle(pack, {"sector": 2, "obj": "hunt", "ai": "veteran"})
		var R = api.R
		var fq = _flag(R)
		var att = R.caps("player")[0]
		var spot = null
		if fq != null:
			for h in R.boardHexes():
				if R.hdist(h, fq) == 2 and R.unitAt(h.q, h.r) == null and not R.blocks(R.terr(h.q, h.r)): spot = h; break
		check(fq != null and spot != null, "item 1: %s, the Veteran threat test has a quarry and a hex two from it" % tag)
		if fq == null or spot == null: continue
		att["q"] = spot.q; att["r"] = spot.r
		var gf := {}
		for rd in [1, 2]:
			R.B["round"] = rd
			gf[rd] = -1.0
			for f in 6:   # the first facing that brings a gun to bear on the quarry
				att["facing"] = f
				var cell = R._ai_threat_cell(fq, R._ai_threat_guns([att], fq))
				if not cell.arcs.is_empty(): gf[rd] = float(cell.guard_factor); break
		R.B["round"] = 1
		var base: float = R.cmdTaken(fq) * R.guardMul(fq)
		var k := Rules.PKG3A_HUNT_R1_SCREEN if pack else 1.0
		check(gf[1] > 0.0 and gf[2] > 0.0 and is_equal_approx(gf[1], base * k) and is_equal_approx(gf[2], base),
			"item 1: %s, the Veteran threat cell's guard factor is x%.2f in round 1 and x1 in round 2 (%.3f, %.3f, base %.3f)" % [tag, k, gf[1], gf[2], base])
		check(is_equal_approx(gf[1], base * R._pkg3aScreenMult(fq)), "item 1: %s, the threat cell uses the one screen factor applyHit uses (x%.2f)" % [tag, R._pkg3aScreenMult(fq)])


# The Hunter's own jump-out and anchor break wait for the screen too.
func _test_hunter_screen() -> void:
	for pack in [false, true]:
		var c := _run_pack(4060, pack)
		var hunter: Dictionary = c.nemBattleCfg()
		hunter["fac"] = "hegemony"; hunter["weak"] = ["anchor"]; hunter["traits"] = []
		var battle = _campaign_fight(c, "hunt", ["h_dominion", "h_interdictor", "h_picket", "h_picket", "h_picket"], "elite", {"nemesis": hunter})
		var quarry = null
		for u in battle.B["units"]:
			if u["side"] == "enemy" and battle.jt(u.get("nemFlag")): quarry = u
		check(quarry != null and battle.jt(quarry.get("flagship")), "item 1: the Hunter's flagship is the Hunt quarry (%s)" % ("on" if pack else "off"))
		if quarry == null: continue
		var n0: int = battle.caps("enemy").size()
		quarry["hp"] = 1
		battle.nemBreak()
		if pack: check(not battle.jt(battle.B.get("nemBroken")) and battle.caps("enemy").size() == n0, "item 1: on, the anchor breaks no round 1 escort that holds")
		else: check(battle.jt(battle.B.get("nemBroken")) and battle.caps("enemy").size() < n0, "item 1: off, the anchor breaks the escort at once")
		var c2 := _run_pack(4061, pack)
		var h2: Dictionary = c2.nemBattleCfg()
		h2["fac"] = "hegemony"; h2["traits"] = []
		var b2 = _campaign_fight(c2, "hunt", ["h_dominion", "h_interdictor", "h_picket", "h_picket", "h_picket"], "elite", {"nemesis": h2})
		b2.B["nemFlee"] = {"hull": 0.9}
		for u in b2.B["units"]:
			if u["side"] == "enemy" and b2.jt(u.get("nemFlag")): u["hp"] = 1
		b2.nemFleeCheck()
		if pack: check(not b2.jt(b2.B.get("nemFled")), "item 1: on, the Hunter does not jump out in round 1 while his screen holds")
		else: check(b2.jt(b2.B.get("nemFled")), "item 1: off, the Hunter still jumps out at once")


# ---------------------------------------------------------------- 2. elites
func _test_elites() -> void:
	var c := _run_pack(101, true)
	var elites := _elites(c)
	check(not elites.is_empty(), "item 2: the pack's Sector 1 map has elites")
	var valid := true; var seen := []
	for n in elites:
		var o = n.get("relicOffer")
		if not (o is Array) or o.size() != 2 or o[0] == o[1] or not o.all(func(r): return c.RELICS.has(r) and not c.RUN["relics"].has(r) and c.relicUseful(r)): valid = false
		else: seen.append_array(o)
	var unique := {}
	for r in seen: unique[r] = true
	check(valid, "item 2: every elite carries two different, useful pieces you do not own")
	check(unique.size() == seen.size(), "item 2: elites in one sector show different pieces")
	var c2 := _run_pack(101, true)
	check(JSON.stringify(elites.map(func(n): return n["relicOffer"])) == JSON.stringify(_elites(c2).map(func(n): return n["relicOffer"])), "item 2: the same seed rolls the same offers")
	# a late Sector 3 elite never offers the Logbook, in the preview or in the top-up
	var late_ok := true; var late_n := 0
	for sd in [301, 302, 303, 304, 305, 306]:
		var s3 := _run_pack(sd, true)
		s3.RUN["sector"] = 3
		s3.RUN["map"] = s3.genSector(3)
		for n in _elites(s3):
			if int(n["col"]) >= 4:
				late_n += 1
				if n["relicOffer"].has("logbook"): late_ok = false
	check(late_ok and late_n > 0, "item 2: %d late Sector 3 elites, none offers the Logbook" % late_n)
	var keys: Array = c.RELICS.keys(); keys.sort()
	var lb := keys.find("logbook")
	if lb > 0:
		var s3 := _run_pack(307, true)
		s3.RUN["sector"] = 3
		s3.RUN["relics"] = keys.slice(0, lb)
		for m in _elites(s3): m["done"] = true   # no other elite's shown pieces held back from the top-up
		var late_top: Array = s3.eliteRelicOffer({"type": "elite", "col": 5, "relicOffer": []})
		var early_top: Array = s3.eliteRelicOffer({"type": "elite", "col": 1, "relicOffer": []})
		check(late_top.size() == 2 and not late_top.has("logbook"), "item 2: the top-up skips the Logbook late in Sector 3 (%s)" % str(late_top))
		check(early_top.size() == 2 and not early_top.has("logbook"), "item 2: an early Sector 3 top-up also skips the retired Logbook (%s)" % str(early_top))
	# the map names the pair: the stop row, the route row and the route details, once each
	var n: Dictionary = elites[0]
	var row := View.stop(c, n)
	var names: Array = n["relicOffer"].map(func(r): return str(c.relicName(r)))
	var line := "Salvage offer: " + " or ".join(PackedStringArray(names))
	check(row.get("salvage_offer", []) == names and View.salvage_offer_line(row) == line, "item 2: the map's stop names the two pieces (%s)" % View.salvage_offer_line(row))
	_copy_ok(line.replace(names[0], "").replace(names[1], ""), "item 2: the offer line")
	var off := _run_pack(101, false)
	var off_elite: Dictionary = _elites(off)[0]
	check(not View.stop(off, off_elite).has("salvage_offer") and View.salvage_offer_line(View.stop(off, off_elite)) == "", "item 2: off, the stop has no offer line")
	c.mapScreen()
	var first: Dictionary = c.RUN["map"]["cols"][0][0]
	var was_type = first["type"]
	first["type"] = "elite"; first["relicOffer"] = n["relicOffer"].duplicate()
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.C = c
	ui.teaching = CampaignTips.new(); ui.teaching.disabled = true; ui.add_child(ui.teaching)
	ui.set_process(false)
	ui.use_3d_map = false
	ui.map3d.intel = MapIntel.new(c)
	ui._routes = View.routes(c)
	ui.picked = str(first["id"])
	var r_row: Dictionary = {}
	for r in ui._routes:
		if r["id"] == first["id"]: r_row = r
	check(not r_row.is_empty() and ui.route_reward_line(r_row) == line, "item 2: the route row's reward line is the offer (%s)" % (ui.route_reward_line(r_row) if not r_row.is_empty() else "no row"))
	var fields := " ".join(ui._route_fields(r_row)) if not r_row.is_empty() else ""
	check(fields.count("Salvage offer:") == 1 and fields.contains(names[0]) and fields.contains(names[1]), "item 2: the route fields name both pieces once (%s)" % fields)
	var details := ui._route_details()
	var texts := []
	_texts(details, texts)
	check(texts.filter(func(t): return t.contains("Salvage offer:")).size() == 1, "item 2: the route details show the offer once")
	details.free()
	ui.queue_free()
	first["type"] = was_type; first.erase("relicOffer")
	# the win pays the pair the map showed, and a piece can be taken
	c.RUN["pos"] = n["id"]; c.RUN["curNode"] = n["id"]
	c.rewardFlow({"cfg": {"kind": "elite", "node": n["id"], "col": n["col"]}, "kills": 3, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
	check(c.W["relicChoice"] == n["relicOffer"] and c.RUN["reward"]["relics"] == n["relicOffer"], "item 2: an elite win offers exactly the previewed pieces")
	# one of them taken since: the other stays, the first eligible piece by name that no other elite shows fills in (no random
	# draw); the fight locks it
	var d := _run_pack(101, true)
	var dn: Dictionary = _elites(d)[0]
	var taken = dn["relicOffer"][0]; var kept = dn["relicOffer"][1]
	d.addRelic(taken)
	var others := {}
	for m in _elites(d):
		if is_same(m, dn): continue
		for r in m["relicOffer"]: others[r] = true
	var fill = null
	for r in keys:
		if r != kept and d.relicPool().has(r) and not others.has(r): fill = r; break
	check(View.stop(d, dn).get("salvage_offer", []) == [str(d.relicName(kept)), str(d.relicName(fill))], "item 2: the map swaps a taken piece for the first eligible one by name that no other elite shows")
	var rng0 := d.rng.rng_s
	var pair: Array = d.eliteRelicOffer(dn)
	check(pair == [kept, fill] and d.rng.rng_s == rng0, "item 2: the offer is read without a random draw (%s)" % str(pair))
	d.mapScreen()
	d._enter_battle_node(dn)
	check(dn["relicOffer"] == pair, "item 2: entering the fight locks the offer")
	d.RUN["pos"] = dn["id"]; d.RUN["curNode"] = dn["id"]
	d.rewardFlow({"cfg": {"kind": "elite", "node": dn["id"], "col": dn["col"]}, "kills": 3, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
	check(d.W["relicChoice"] == pair and not d.W["relicChoice"].has(taken), "item 2: the win pays the locked pair (%s)" % str(d.W["relicChoice"]))
	d.relicStep()
	d.act("takeRelic", pair[1])
	check(d.RUN["relics"].has(pair[1]), "item 2: a previewed piece can be claimed")
	# off, an elite still rolls its pieces at the reward
	var e := _run_pack(101, false)
	var en: Dictionary = _elites(e)[0]
	e.RUN["pos"] = en["id"]; e.RUN["curNode"] = en["id"]
	e.rewardFlow({"cfg": {"kind": "elite", "node": en["id"], "col": en["col"]}, "kills": 3, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
	check(e.W["relicChoice"].size() == 2 and not en.has("relicOffer"), "item 2: off, the elite reward is rolled as before")
	# no extra elite hull since the Dec 17 tune: x1.00 in every sector, the helper still callable and the ships unchanged
	check(Rules.PKG3A_ELITE_HULL_STEP == 0.0, "item 2: the elite hull step is 0 (%s)" % str(Rules.PKG3A_ELITE_HULL_STEP))
	for s in [1, 2, 3]:
		var S := {"sector": s, "kind": "elite", "obj": "rout", "enemies": ["h_vanguard", "h_interdictor", "h_picket"]}
		var bo := _battle(false, S); var bn := _battle(true, S)
		var k := Rules.pkg3a_elite_hull({"balancePack": "pkg3a"}, s)
		var ok := true
		var eo = bo.R.caps("enemy"); var ei = bn.R.caps("enemy")
		for i in eo.size():
			if absf(float(ei[i]["maxHp"]) - float(eo[i]["maxHp"]) * k) > 2.0: ok = false
		check(ok and k == 1.0, "item 2: Sector %d elite hulls x%.2f on, the same as off" % [s, k])
	# the map's danger estimate reads the bigger elites and bosses
	var i_off := _run_pack(4070, false); var i_on := _run_pack(4070, true)
	for cc in [i_off, i_on]:
		cc.RUN["sector"] = 2
		cc.RUN["map"] = cc.genSector(2)
	var el_off: Dictionary = _elites(i_off)[0]; var el_on: Dictionary = _elites(i_on)[0]
	var de_off := float(MapIntel.new(i_off).danger(el_off)["ratio"]); var de_on := float(MapIntel.new(i_on).danger(el_on)["ratio"])
	check(de_on > de_off, "item 2: the map rates a pack elite more dangerous (%.2f against %.2f)" % [de_on, de_off])
	var bs_off = _all_nodes(i_off).filter(func(x): return x["type"] == "boss")[0]; var bs_on = _all_nodes(i_on).filter(func(x): return x["type"] == "boss")[0]
	var db_off := float(MapIntel.new(i_off).danger(bs_off)["ratio"]); var db_on := float(MapIntel.new(i_on).danger(bs_on)["ratio"])
	# only the boss's own part of the threat scales (its escorts do not), so the rise sits between 1 and its hull times damage
	var bm2: Array = Rules.pkg3a_boss_mult(i_on.RUN, 2)
	var bm2k := float(bm2[0]) * float(bm2[1])
	check(db_on > db_off and db_on < db_off * bm2k, "item 4: the map rates a Sector 2 pack boss more dangerous, under its own x%.2f (%.2f against %.2f)" % [bm2k, db_on, db_off])
	_test_elite_reserve()
	_test_hunter_salvage()
	_test_hunter_routes()
	_test_logbook_s3()


func _names(c: Campaign, pair: Array) -> Array:
	return pair.map(func(r): return str(c.relicName(r)))


# Astra R1 finding 3: a gap left by a piece you took is filled by an eligible piece no other unvisited elite shows, so two
# elites in one sector never fill their gaps with the same piece while such a piece remains; only then is a shown one shared.
# Seed 16 is the reviewer's run: both Sector 1 elites lose a piece and the old rule (first eligible by name) gave both the same.
func _test_elite_reserve() -> void:
	var c: Campaign = null; var sd_used := 0
	for sd in [16] + range(17, 80):
		var t := _run_pack(sd, true)
		if _elites(t).size() >= 2: c = t; sd_used = sd; break
	check(c != null, "item 2: a pack map with two elites in one sector (seed %d)" % sd_used)
	if c == null: return
	var es := _elites(c)
	var a: Dictionary = es[0]; var b: Dictionary = es[1]
	var keys: Array = c.RELICS.keys(); keys.sort()
	c.addRelic(a["relicOffer"][0]); c.addRelic(b["relicOffer"][0])
	var shown := {}
	for n in es:
		for r in n["relicOffer"]:
			if not c.RUN["relics"].has(r): shown[r] = true
	var old_fill := func(n: Dictionary) -> String:
		for r in keys:
			if not n["relicOffer"].has(r) and c.relicPool().has(r): return str(r)
		return ""
	var rng0 := c.rng.rng_s
	var pa: Array = c.eliteRelicOffer(a); var pb: Array = c.eliteRelicOffer(b)
	check(old_fill.call(a) == old_fill.call(b) and old_fill.call(a) != "", "item 2: seed %d, the old rule filled both gaps with %s" % [sd_used, old_fill.call(a)])
	check(pa.size() == 2 and pb.size() == 2 and pa[0] == a["relicOffer"][1] and pb[0] == b["relicOffer"][1], "item 2: each elite keeps its other piece (%s, %s)" % [str(pa), str(pb)])
	check(pa[1] != pb[1] and not shown.has(pa[1]) and not shown.has(pb[1]), "item 2: the two gaps get different pieces that no elite shows (%s, %s)" % [pa[1], pb[1]])
	check(c.rng.rng_s == rng0 and View.stop(c, a)["salvage_offer"] == _names(c, pa) and View.stop(c, b)["salvage_offer"] == _names(c, pb), "item 2: the map shows those pairs, with no campaign draw")
	c.mapScreen()
	c._enter_battle_node(b)
	c.RUN["pos"] = b["id"]; c.RUN["curNode"] = b["id"]
	c.rewardFlow({"cfg": {"kind": "elite", "node": b["id"], "col": b["col"]}, "kills": 3, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
	check(c.W["relicChoice"] == pb, "item 2: the second elite's win pays its own pair (%s)" % str(c.W["relicChoice"]))
	# with no unshown eligible piece left, a gap falls back to a piece another elite shows
	var f := _run_pack(sd_used, true)
	var fa: Dictionary = _elites(f)[0]
	var fshown := {}
	for n in _elites(f):
		for r in n["relicOffer"]: fshown[r] = true
	f.RUN["relics"] = keys.filter(func(r): return not fshown.has(r))
	f.addRelic(fa["relicOffer"][0])
	var fp: Array = f.eliteRelicOffer(fa)
	check(fp.size() == 2 and fp[0] == fa["relicOffer"][1] and fshown.has(fp[1]) and not fa["relicOffer"].has(fp[1]), "item 2: with every other piece owned, the gap shares a shown piece (%s)" % str(fp))


# Astra R1 finding 4: a Hunter fight on a stop that is not an elite stop is an elite fight and pays salvage, so it shows a
# pair too: rolled from the map's pkg3aSeed and the stop's id (no campaign draw), on the map and the Hunter callout, locked on
# entry and paid on the win. Seed 1 stop 4-0 is where the reviewer found him; a full clock moves him onto any battle stop.
func _test_hunter_salvage() -> void:
	var c := _run_pack(1, true); var off := _run_pack(1, false)
	c.mapScreen(); off.mapScreen()
	check(c.RUN["map"].get("pkg3aSeed") != null and not off.RUN["map"].has("pkg3aSeed") and c.rng.rng_s == off.rng.rng_s, "item 2: only the pack's map keeps its salvage seed; the campaign stream is unmoved")
	var n = c.findNode("4-0")
	var N = c.nemRead()
	check(n != null and not (n["type"] in ["elite", "boss"]) and c.jt(N) and c.nemNodeIs(n, N) and c.battle_node_kind(n, true) == "elite",
		"item 2: seed 1 stop 4-0 is a %s the Hunter holds: an elite fight" % (str(n["type"]) if n != null else "missing stop"))
	if n == null or not c.jt(N): return
	var rng0 := c.rng.rng_s
	var pair: Array = c.eliteRelicOffer(n)
	var row := View.stop(c, n)
	check(pair.size() == 2 and pair[0] != pair[1] and c.rng.rng_s == rng0 and not n.has("relicOffer"), "item 2: his stop offers two pieces, read without a campaign draw or a write (%s)" % str(pair))
	check(row.get("nemesis") == true and row.get("salvage_offer", []) == _names(c, pair) and View.salvage_offer_line(row) != "", "item 2: the stop card, route row and Hunter callout name them (%s)" % View.salvage_offer_line(row))
	var elite_pieces := {}
	for e in _elites(c):
		for r in c.eliteRelicOffer(e): elite_pieces[r] = true
	check(not pair.any(func(r): return elite_pieces.has(r)), "item 2: his pair is kept off the elites' pieces")
	var again := _run_pack(1, true); again.mapScreen()
	check(again.eliteRelicOffer(again.findNode("4-0")) == pair, "item 2: the same seed shows the same pair on his stop")
	var off_n = off.findNode("4-0")
	check(not View.stop(off, off_n).has("salvage_offer") and off.eliteRelicOffer(off_n).is_empty(), "item 2: off, his stop shows no pair")
	c._enter_battle_node(n)
	var cfg = c.B["cfg"] if c.B != null else {}
	check(n.get("relicOffer") == pair and cfg.get("kind") == "elite" and c.jt(cfg.get("nemesis")), "item 2: entering his stop locks the pair for an elite Hunter fight")
	c.RUN["pos"] = n["id"]; c.RUN["curNode"] = n["id"]
	c.rewardFlow({"cfg": cfg, "kills": 3, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
	check(c.W["relicChoice"] == pair and c.RUN["reward"]["relics"] == pair, "item 2: his win pays the pair the map showed (%s)" % str(c.W["relicChoice"]))
	# a full clock moves him onto any battle stop: that stop shows and pays its own pair the same way
	var m := _run_pack(1, true); m.mapScreen()
	m.RUN["nemStrike"] = true
	var bn = null
	for x in _all_nodes(m):
		if x["type"] == "battle" and int(x["col"]) < 4 and int(x["col"]) > 0: bn = x; break
	var mN = m.nemRead()
	check(bn != null and m.nemNodeIs(bn, mN) and m.battle_node_kind(bn, true) == "elite", "item 2: with his clock full, battle stop %s is his" % (str(bn["id"]) if bn != null else "none"))
	if bn == null: return
	var mrng := m.rng.rng_s
	var mp: Array = m.eliteRelicOffer(bn)
	check(mp.size() == 2 and m.rng.rng_s == mrng and View.stop(m, bn).get("salvage_offer", []) == _names(m, mp), "item 2: the stop he moved to shows its pair (%s)" % str(mp))
	m._enter_battle_node(bn)
	var mcfg = m.B["cfg"] if m.B != null else {}
	m.RUN["pos"] = bn["id"]; m.RUN["curNode"] = bn["id"]
	m.rewardFlow({"cfg": mcfg, "kills": 3, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
	check(bn.get("relicOffer") == mp and m.W["relicChoice"] == mp, "item 2: it is locked on entry and paid on the win (%s)" % str(m.W["relicChoice"]))


# The unlocked stops the Hunter holds, in map order.
func _hunter_stops(c: Campaign) -> Array:
	return _all_nodes(c).filter(func(n): return not (n.get("relicOffer") is Array) and c._pkg3a_hunter_salvage(n))


# Astra 6.3 R2 finding 3: two routes onto him (unlocked stops he holds side by side) rolled their pairs apart from the
# elites' pieces but not from each other, so both could show the same piece. They now roll in map order, each kept off the
# pieces before it. Seed 12 is the reviewer's run: from 3-1 the routes to 4-2 and 4-3 both showed Founders' rangefinder.
func _test_hunter_routes() -> void:
	var c: Campaign = null; var sd_used := 0; var a = null; var b = null
	var keys: Array = []; var elite_pieces := {}
	for sd in [12] + range(13, 80):
		var t := _run_pack(sd, true); t.mapScreen()
		var ep := {}
		for e in _elites(t):
			for r in t.eliteRelicOffer(e): ep[r] = true
		var ks := t.relicPool(); ks.sort()
		var hs := _hunter_stops(t)
		for i in hs.size():
			for j in range(i + 1, hs.size()):
				if a != null or int(hs[i]["col"]) != int(hs[j]["col"]): continue
				# the old rule: each stop rolled against the elites' pieces only
				var oi: Array = t._pkg3a_hunter_roll(hs[i], ks, ep)
				var oj: Array = t._pkg3a_hunter_roll(hs[j], ks, ep.duplicate())
				if oi.any(func(r): return oj.has(r)): a = hs[i]; b = hs[j]
		if a != null: c = t; sd_used = sd; keys = ks; elite_pieces = ep; break
	check(c != null, "item 2: a pack map with two routes onto the Hunter in one column that the old rule gave a shared piece (seed %d)" % sd_used)
	if c == null: return
	var old_a: Array = c._pkg3a_hunter_roll(a, keys, elite_pieces)
	var old_b: Array = c._pkg3a_hunter_roll(b, keys, elite_pieces.duplicate())
	var shared: Array = old_a.filter(func(r): return old_b.has(r))
	print("INFO  seed %d, stops %s and %s: the old rule showed %s on both" % [sd_used, a["id"], b["id"], str(_names(c, shared))])
	var rng0 := c.rng.rng_s
	var pa: Array = c.eliteRelicOffer(a); var pb: Array = c.eliteRelicOffer(b)
	check(pa.size() == 2 and pb.size() == 2 and not pa.any(func(r): return pb.has(r)),
		"item 2: seed %d, stops %s and %s show no shared piece (%s, %s)" % [sd_used, a["id"], b["id"], str(_names(c, pa)), str(_names(c, pb))])
	check(not (pa + pb).any(func(r): return elite_pieces.has(r)), "item 2: both stay off the elites' pieces")
	var first: Dictionary = _hunter_stops(c)[0]
	var first_old: Array = c._pkg3a_hunter_roll(first, keys, elite_pieces.duplicate())
	check(c.eliteRelicOffer(first) == first_old, "item 2: his first stop in map order (%s) keeps the pair it showed before (%s)" % [first["id"], str(first_old)])
	# across every stop he holds in the sector: no piece twice while unreserved pieces remain
	var seen := {}; var dup := []
	for n in _hunter_stops(c):
		for r in c.eliteRelicOffer(n):
			if seen.has(r): dup.append(r)
			seen[r] = true
	var spare: Array = keys.filter(func(r): return not elite_pieces.has(r) and not seen.has(r))
	check(dup.is_empty() and not spare.is_empty(), "item 2: no piece shows on two of his %d stops, with %d eligible pieces still unshown" % [_hunter_stops(c).size(), spare.size()])
	check(c.rng.rng_s == rng0 and not a.has("relicOffer") and not b.has("relicOffer") and View.stop(c, a)["salvage_offer"] == _names(c, pa) and View.stop(c, b)["salvage_offer"] == _names(c, pb),
		"item 2: the map shows those pairs, read with no campaign draw or write")
	c._enter_battle_node(b)
	var cfg = c.B["cfg"] if c.B != null else {}
	c.RUN["pos"] = b["id"]; c.RUN["curNode"] = b["id"]
	c.rewardFlow({"cfg": cfg, "kills": 3, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
	check(b.get("relicOffer") == pb and c.W["relicChoice"] == pb, "item 2: the second route locks and pays its own pair (%s)" % str(c.W["relicChoice"]))
	# Astra 6.3 R3 regression: entering the first Hunter route locks relicOffer on it; retreating leaves it unbeaten
	# on the map, and the sibling unlocked Hunter route must still reserve that locked pair so no duplicate returns.
	var rc := _run_pack(sd_used, true); rc.mapScreen()
	var ra: Dictionary = rc.findNode(a["id"]); var rb: Dictionary = rc.findNode(b["id"])
	var pre_a: Array = rc.eliteRelicOffer(ra); var pre_b: Array = rc.eliteRelicOffer(rb)
	rc._enter_battle_node(ra)
	check(ra.get("relicOffer") == pre_a and not rc.jt(ra.get("done")), "item 2: entering %s locks its Hunter salvage pair before retreat" % ra["id"])
	rc.retreatBack(); rc.mapScreen()
	var r_rng := rc.rng.rng_s
	var post_a: Array = rc.eliteRelicOffer(ra); var post_b: Array = rc.eliteRelicOffer(rb)
	check(post_a == pre_a and post_b.size() == 2 and not post_a.any(func(r): return post_b.has(r)),
		"item 2: after retreat from locked Hunter stop %s, sibling route %s keeps distinct salvage (%s vs %s)" % [ra["id"], rb["id"], str(_names(rc, post_a)), str(_names(rc, post_b))])
	check(rc.rng.rng_s == r_rng and View.stop(rc, rb)["salvage_offer"] == _names(rc, post_b),
		"item 2: post-retreat map view matches sibling pair without advancing campaign RNG")
	rc._enter_battle_node(rb)
	var rcfg = rc.B["cfg"] if rc.B != null else {}
	rc.RUN["pos"] = rb["id"]; rc.RUN["curNode"] = rb["id"]
	rc.rewardFlow({"cfg": rcfg, "kills": 3, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
	check(rb.get("relicOffer") == post_b and rc.W["relicChoice"] == post_b and not post_a.any(func(r): return rc.W["relicChoice"].has(r)),
		"item 2: winning sibling route %s after retreat pays non-duplicate salvage (%s)" % [rb["id"], str(rc.W["relicChoice"])])


# Package 4A: an old Logbook still has its column/rank usefulness gate, but a new
# offer must skip it on both sides of that gate, even if it would fill an empty slot.
func _test_logbook_s3() -> void:
	var probe := _run_pack(11, true)
	var keys: Array = probe.RELICS.keys(); keys.sort()
	var filler := ""
	for r in keys:
		if probe.relicPool().has(r): filler = r; break
	var found := false
	for sd in range(11, 80):
		var c := _run_pack(sd, true)
		c.RUN["sector"] = 2; c.RUN["map"] = c.genSector(2)
		var boss2 = _all_nodes(c).filter(func(x): return x["type"] == "boss")[0]
		c.RUN["pos"] = boss2["id"]; c.RUN["curNode"] = null
		# Leave exactly one eligible piece. A second pick would have to be the Logbook.
		c.RUN["relics"] = keys.filter(func(r): return r != "logbook" and r != filler)
		c.RUN["sector"] = 3
		var stale := not c.relicUseful("logbook")
		c.RUN["sector"] = 2
		c._advance_sector()   # the real Sector 2 to 3 step
		var early := _elites(c).filter(func(x): return int(x["col"]) < 4)
		var late := _elites(c).filter(func(x): return int(x["col"]) >= 4)
		if early.is_empty() or late.is_empty(): continue
		found = true
		check(int(c.RUN["sector"]) == 3 and stale and c._logbook_ranks_open(), "item 2: seed %d, relicUseful read the Sector 2 flagship's stop as late Sector 3" % sd)
		for stop in early + late:
			check(stop["relicOffer"] == [filler] and c.eliteRelicOffer(stop) == [filler], "item 2: seed %d, no retired drop at %s" % [sd, stop["id"]])
		for col in [3, 4]:
			c.RUN["pos"] = c.RUN["map"]["cols"][col][0]["id"]
			check(c.relicUseful("logbook") == (col < 4), "item 2: legacy Logbook usefulness at column %d" % col)
			for at in [3, 4]:
				var top := c.eliteRelicOffer({"type": "elite", "col": at, "relicOffer": ["logbook"]})
				check(top == [filler], "item 2: column %d top-up skips old stock from fleet column %d" % [at, col])
		break
	check(found, "item 2: a seed whose Sector 3 map has early and late elites")


# ---------------------------------------------------------------- 3. relay, breakthrough, boss round 1
# The 0-kill stall: the fleet sits braced on the relay ring every round. Returns the relay scores and the most enemy
# capitals seen within one hex of it.
func _relay_stall(pack: bool) -> Dictionary:
	var api := _battle(pack, {"sector": 2, "obj": "hold", "alt": false, "seed": 11, "fleet": ["cathedral", "cathedral", "penitent"],
		"enemies": ["h_vanguard", "h_vanguard", "h_interdictor", "h_interdictor"]})
	var R = api.R; var o = R.B["obj"]
	var ring := []
	for h in R.boardHexes():
		if R.hdist(h, o["hex"]) <= 1 and not R.blocks(R.terr(h.q, h.r)): ring.append(h)
	for u in R.caps("player"):
		for h in ring:
			if R.unitAt(h.q, h.r) == null:
				u["q"] = h.q; u["r"] = h.r; break
	var most := 0
	for _i in range(4):
		if R.jt(R.B.get("over")): break
		for u in R.caps("player"): api.order(u["id"], "brace")
		api.end_turn()
		var guard := 0
		while api.phase == "enemy" and not R.jt(R.B.get("over")) and guard < 120:
			api.step(); guard += 1
		most = maxi(most, R.caps("enemy").filter(func(e): return R.hdist(e, o["hex"]) <= 1).size())
	return {"score": int(o["score"]), "escore": int(o["escore"]), "near": most, "over": str(R.B.get("over"))}


func _test_relay() -> void:
	var off := _relay_stall(false)
	var on := _relay_stall(true)
	print("INFO  relay stall off %s, on %s" % [str(off), str(on)])
	check(on["near"] >= 2, "item 3: on, at least two enemy capitals reach the relay ring against a braced stall (%d)" % on["near"])
	check(on["near"] >= off["near"], "item 3: on, no fewer contesters than off (%d against %d)" % [on["near"], off["near"]])
	check(on["score"] < 3 and on["over"] != "win", "item 3: on, a 0-kill brace stall no longer takes the relay 3-0 (score %d)" % on["score"])
	# the scoring itself: a contester at the ring scores well above one four hexes out while you hold it
	var api := _battle(true, {"sector": 2, "obj": "hold", "seed": 11})
	var R = api.R; var o = R.B["obj"]
	var p = R.caps("player")[0]
	var spot = null
	for h in R.boardHexes():
		if R.hdist(h, o["hex"]) <= 1 and R.unitAt(h.q, h.r) == null and not R.blocks(R.terr(h.q, h.r)): spot = h; break
	p["q"] = spot.q; p["r"] = spot.r
	var mine = R.caps("enemy")   # the rules' own contest order: nearest the relay first, then by id
	mine.sort_custom(func(a, b):
		var dd = R.hdist(a, o["hex"]) - R.hdist(b, o["hex"])
		return dd < 0 if dd != 0 else String(a["id"]) < String(b["id"]))
	var u = mine[0]
	var near_hex = null; var far_hex = null
	for h in R.boardHexes():
		var d = R.hdist(h, o["hex"])
		if d == 1 and near_hex == null: near_hex = h
		if d == 4 and far_hex == null: far_hex = h
	var gain_on: float = R.aiObjScore(u, near_hex) - R.aiObjScore(u, far_hex)
	R.RUN.erase("balancePack")
	var gain_off: float = R.aiObjScore(u, near_hex) - R.aiObjScore(u, far_hex)
	check(gain_on >= 18.9 and gain_on > gain_off * 2.0, "item 3: on, closing on a held relay is worth %.1f against %.1f off" % [gain_on, gain_off])
	R.RUN["balancePack"] = "pkg3a"
	var third = mine[2]
	var pull_0: float = R.aiObjScore(third, near_hex) - R.aiObjScore(third, far_hex)
	o["score"] = 1
	var pull_on: float = R.aiObjScore(third, near_hex) - R.aiObjScore(third, far_hex)
	R.RUN.erase("balancePack")
	var pull_off: float = R.aiObjScore(third, near_hex) - R.aiObjScore(third, far_hex)
	R.RUN["balancePack"] = "pkg3a"
	check(pull_on > 20.0 and absf(pull_off) < 1.0 and absf(pull_0) < 1.0, "item 3: on, a third ship joins the contest once you score (%.1f; before %.1f, off %.1f)" % [pull_on, pull_0, pull_off])
	# with two of them on the ring already, the third goes back to its own fight
	var rhex := []
	for h in R.boardHexes():
		if R.hdist(h, o["hex"]) == 1 and R.unitAt(h.q, h.r) == null and not R.blocks(R.terr(h.q, h.r)): rhex.append(h)
	var saved := [[mine[0]["q"], mine[0]["r"]], [mine[1]["q"], mine[1]["r"]]]
	mine[0]["q"] = rhex[0].q; mine[0]["r"] = rhex[0].r; mine[1]["q"] = rhex[1].q; mine[1]["r"] = rhex[1].r
	var pull_full: float = R.aiObjScore(third, near_hex) - R.aiObjScore(third, far_hex)
	mine[0]["q"] = saved[0][0]; mine[0]["r"] = saved[0][1]; mine[1]["q"] = saved[1][0]; mine[1]["r"] = saved[1][1]
	check(absf(pull_full) < 1.0, "item 3: on, no third contester while two already hold the ring (%.1f)" % pull_full)
	# urgency rises by 0.5 once you have scored
	var u_on: float = R.aiObjUrgency(o)
	R.RUN.erase("balancePack")
	var u_off: float = R.aiObjUrgency(o)
	R.RUN["balancePack"] = "pkg3a"
	check(is_equal_approx(u_on - u_off, 0.5), "item 3: on, the relay's urgency rises 0.5 once you score (%.2f against %.2f)" % [u_on, u_off])
	_test_relay_after_fire()
	_test_relay_levels()


# A Glasswright on the relay ring keeps the point after its volley: no fade away.
func _test_relay_after_fire() -> void:
	for pack in [false, true]:
		var api := _battle(pack, {"sector": 2, "obj": "hold", "seed": 13, "fac": "ithar", "enemies": ["i_wisp", "i_wisp"]})
		var R = api.R; var o = R.B["obj"]
		R.B["terrain"].clear()
		var g = R.caps("enemy")[0]
		var ring := []
		for h in R.boardHexes():
			if R.hdist(h, o["hex"]) == 1 and R.unitAt(h.q, h.r) == null: ring.append(h)
		g["q"] = ring[0].q; g["r"] = ring[0].r
		var close := 0
		for p in R.caps("player"):
			for h in R.boardHexes():
				if R.hdist(h, g) == 2 and R.unitAt(h.q, h.r) == null and close < 3:
					p["q"] = h.q; p["r"] = h.r; close += 1; break
		R.B["round"] = 2
		R.startSideTurn("enemy")
		g["postFire"] = true; g["postMp"] = 3
		var at := [g["q"], g["r"]]
		var live := func(): return true
		var ret: bool = R.aiAfterFire(g, live, null)
		var moved: bool = g["q"] != at[0] or g["r"] != at[1]
		if pack: check(ret and not moved and R.hdist(g, o["hex"]) <= 1, "item 3: on, a Glasswright on the relay ring holds after firing")
		else: check(moved, "item 3: off, the same Glasswright fades off the ring after firing (the guard is what holds it)")


# The real AI at both levels against a lone braced holder: both capitals reach the ring and the relay is not lost 3-0.
func _test_relay_levels() -> void:
	for case in [["standard", "h_interdictor", "hegemony"], ["veteran", "h_interdictor", "hegemony"], ["veteran", "i_wisp", "ithar"]]:
		var api := _battle(true, {"sector": 1, "obj": "hold", "seed": 7, "ai": case[0], "fac": case[2], "enemies": [case[1], case[1]]})
		var R = api.R; var o = R.B["obj"]
		R.B["terrain"].clear()
		var p = R.caps("player")[0]
		p["q"] = o["hex"]["q"]; p["r"] = o["hex"]["r"]
		for x in R.caps("player").slice(1):
			x["dead"] = true; x["hp"] = 0
		var es = R.caps("enemy")
		for i in 2:
			es[i]["q"] = p["q"] + (3 if i == 0 else -3); es[i]["r"] = p["r"]; es[i]["facing"] = 3 if i == 0 else 0
		var ring := {"q": p["q"] + 1, "r": p["r"]}
		var before: float = R.aiObjScore(es[0], ring)
		o["score"] = 1
		check(before > 0.0 and R.aiObjScore(es[0], ring) > before, "item 3: %s, the pull to the ring grows once you score" % case[0])
		o["score"] = 0
		var entered := false
		for turn in 3:
			if R.jt(R.B.get("over")): break
			R.giveOrder(p, "brace")
			if turn == 0: R.startSideTurn("enemy")
			for u in es:
				if not R.jt(u.get("dead")): R.aiUnit(u)
			if turn == 0: entered = es.all(func(u): return R.hdist(u, o["hex"]) <= 1)
			R.B["round"] += 1
			R.roundStartBoth()
		check(entered, "item 3: %s %s, both capitals enter the scoring ring" % [case[0], case[1]])
		check(int(o["score"]) < 3 and str(R.B.get("over")) != "win", "item 3: %s %s, bracing alone cannot take the relay 3-0 (score %d)" % [case[0], case[1], int(o["score"])])


func _test_breakthrough() -> void:
	var on := _battle(true, {"sector": 2, "obj": "break"})
	var off := _battle(false, {"sector": 2, "obj": "break"})
	var R = on.R
	var bb = R.boardBounds()
	check(_logged(R, "clean extraction bonus") and not _logged(off.R, "clean extraction bonus"), "item 3: on, the opening log names the extraction bonus and the pursuit")
	var n0: int = R.B["units"].size(); var cp0: float = float(R.B["cp0"]["enemy"])
	R.B["round"] = 2; R.objectiveTick([])
	check(_logged(R, "Pursuers close from the rear") and R.B["units"].size() == n0, "item 3: on, round 2 warns of the pursuit")
	R.B["round"] = 3; R.objectiveTick([])
	var wave1 = R.B["units"].slice(n0)
	check(wave1.size() == 1 and wave1.all(func(u): return u["side"] == "enemy" and R.jt(u.get("pursuit")) and u["q"] + floor(u["r"] / 2.0) <= bb.c0 + 2),
		"item 3: on, round 3 brings one pursuer in behind the fleet")
	check(float(R.B["cp0"]["enemy"]) > cp0, "item 3: the pursuer counts toward the enemy's rout line")
	R.B["round"] = 4; R.objectiveTick([])
	R.B["round"] = 5; R.objectiveTick([]); R.objectiveTick([])
	check(R.B["units"].size() == n0 + 3, "item 3: on, round 5 brings two more, once (%d new)" % (R.B["units"].size() - n0))
	R.B["round"] = 7; R.objectiveTick([])
	check(R.B["units"].size() == n0 + 3, "item 3: on, no wave after round 5")
	var m0: int = off.R.B["units"].size()
	for r in [2, 3, 5]:
		off.R.B["round"] = r; off.R.objectiveTick([])
	check(off.R.B["units"].size() == m0 and not _logged(off.R, "Pursuers"), "item 3: off, no pursuit waves")
	# a pursuer runs the fleet down
	var chaser = wave1[0] if not wave1.is_empty() else null
	if chaser != null:
		var tgt = R.caps("player")[0]
		var near_h = null; var far_h = null
		for h in R.boardHexes():
			var dd = R.hdist(h, tgt)
			if dd == 1 and near_h == null: near_h = h
			if dd >= 8 and far_h == null: far_h = h
		check(R.aiObjScore(chaser, near_h) > R.aiObjScore(chaser, far_h), "item 3: on, a pursuer is pulled toward the fleet")
	# the chase hardens: the same hex scores 1.9 times as far behind at round 4
	var u = R.caps("enemy")[0]
	var behind = {"q": bb.c0, "r": int(floor((bb.r0 + bb.r1) / 2.0))}
	R.B["round"] = 1; var s1: float = R.aiObjScore(u, behind)
	R.B["round"] = 4; var s4: float = R.aiObjScore(u, behind)
	check(s1 < 0.0 and is_equal_approx(s4, s1 * 1.9), "item 3: on, the block's pull grows 30%% a round (%.2f to %.2f)" % [s1, s4])
	# the pursuit gains movement: +1 from round 3, +2 from round 5
	for pack in [false, true]:
		var api := _battle(pack, {"sector": 2, "obj": "break"})
		var ok := true
		for turn in [1, 3, 5]:
			api.R.B["round"] = turn
			api.R.startSideTurn("enemy")
			var foe = api.R.caps("enemy")[0]
			var want: int = maxi(1, int(foe["speed"]) - int(foe["st"]["engine"])) + ((int(turn >= 3) + int(turn >= 5)) if pack else 0)
			if int(foe["mp"]) != want: ok = false
		check(ok, "item 3: %s, enemy movement in a Breakthrough is %s" % ["on" if pack else "off", "+0, +1 and +2 in rounds 1, 3 and 5" if pack else "unchanged"])
	# getting out is marked by the rules; the campaign adds 40%, at least 35
	for side_api in [on, off]:
		var SR = side_api.R
		SR.B["round"] = 2
		var need: int = int(SR.B["obj"]["need"])
		for p in SR.caps("player").slice(0, need):
			p["exited"] = true; p["dead"] = true; p["fled"] = true
		SR.checkEnd()
	check(str(on.R.B["over"]) == "win" and int(on.R.B.get("extracted", 0)) >= 1, "item 3: on, a breakthrough win records the extraction")
	check(str(off.R.B["over"]) == "win" and not off.R.B.has("extracted"), "item 3: off, nothing is recorded")
	var pay := []
	for pack in [false, true]:
		var c := _run_pack(4050, pack)
		var node: Dictionary = c.RUN["map"]["cols"][0][0]
		node["rw"] = {"k": "cred"}
		c.RUN["pos"] = node["id"]; c.RUN["curNode"] = node["id"]
		c.rewardFlow({"cfg": {"kind": "battle", "node": node["id"], "col": 0}, "kills": 0, "rounds": 3, "lost": [], "xp": [], "wrecks": [], "extracted": true})
		pay.append(c.RUN["reward"]["victory"])
	var base := float(pay[0]["credits"])
	var bonus := maxf(35.0, float(JSM.jsround(base * 0.4)))
	check(float(pay[1]["credits"]) == base + bonus and str(pay[1]["extra"]).contains("Clean extraction: +" + str(int(bonus))) and not str(pay[0]["extra"]).contains("extraction"),
		"item 3: on, an extraction pays %s more (%s against %s)" % [str(bonus), str(pay[1]["credits"]), str(base)])
	# the whole path: a real exit off the far edge, through finish_battle, against a win by clearing the board
	var credits := {}
	for pack in [false, true]:
		for extract in [false, true]:
			var c := _run_pack(4053, pack)
			var battle = _campaign_fight(c, "break", ["h_vanguard", "h_picket", "h_picket"])
			var o = battle.B["obj"]
			if extract:
				for p in battle.caps("player").slice(0, int(o["need"])):
					var edge: Dictionary = battle.offToAx(o["exitC"], p["r"])
					p["q"] = edge["q"]
					battle.objAfterMove(p)
			else:
				for e in battle.caps("enemy"):
					e["dead"] = true; e["fled"] = true
				battle.checkEnd()
			check(str(battle.B.get("over")) == "win" and battle.end_cause == ("breakthrough" if extract else "enemy_gone"), "item 3: an exit and a cleared board both win (%s)" % battle.end_cause)
			c.finish_battle("win", battle.B)
			var v = c.RUN.get("reward", {}).get("victory", {})
			credits["%s%s" % [int(pack), int(extract)]] = [float(v.get("credits", -1)), str(v.get("extra", ""))]
	var plain: float = credits["00"][0]
	check(credits["01"][0] == plain and credits["10"][0] == plain and not credits["01"][1].contains("extraction"), "item 3: off, or a cleared board, pays no bonus")
	check(credits["11"][0] == plain + maxf(35.0, float(JSM.jsround(plain * 0.4))) and credits["11"][1].contains("Clean extraction"), "item 3: on, a real extraction pays the bonus (%s against %s)" % [str(credits["11"][0]), str(plain)])


func _test_bosses() -> void:
	var hull: Array = Rules.PKG3A_BOSS_HULL; var dmg: Array = Rules.PKG3A_BOSS_DMG
	check(is_equal_approx(hull[1], 1.20) and is_equal_approx(dmg[1], 1.12) and is_equal_approx(hull[2], 1.30) and is_equal_approx(dmg[2], 1.18) and hull[3] == 1.0 and dmg[3] == 1.0,
		"item 4: the pack raises the Sector 1 and 2 bosses and holds Sector 3 (hull %s, damage %s)" % [str(hull.slice(1)), str(dmg.slice(1))])
	for s in [1, 2, 3]:
		var S := {"sector": s, "kind": "boss", "obj": "rout", "enemies": ["h_boss", "h_picket", "h_picket"]}
		var off := _battle(false, S)
		var on := _battle(true, S)
		var bo = off.R.caps("enemy").filter(func(u): return u["boss"])[0]
		var bn = on.R.caps("enemy").filter(func(u): return u["boss"])[0]
		var po = off.R.caps("enemy").filter(func(u): return not u["boss"])[0]
		var pn = on.R.caps("enemy").filter(func(u): return not u["boss"])[0]
		check(absf(float(bn["maxHp"]) - float(bo["maxHp"]) * hull[s]) <= 2.0 and is_equal_approx(float(bn["dmg"]), float(bo["dmg"]) * dmg[s]) and po["maxHp"] == pn["maxHp"],
			"item 4: Sector %d boss hull x%.2f and damage x%.2f on, escorts unchanged (%s against %s)" % [s, hull[s], dmg[s], str(bn["maxHp"]), str(bo["maxHp"])])
		if s == 1:
			check(off.R.B.get("cmdENext") == null, "item 3: off, a healthy boss does not warn at the start")
			off.R.bossCmdTick()
			check(off.R.B.get("cmdENext") == null, "item 3: off, a healthy boss does not warn in round 1")
			check(on.R.B.get("cmdENext") == 2 and _logged(on.R, "is preparing"), "item 3: on, the boss warns before your first move and strikes in round 2")
			# round 1 the boss closes in: +1 movement, round 1 only
			for pk in [off, on]:
				pk.R.startSideTurn("enemy")
			var bmo = off.R.caps("enemy").filter(func(u): return u["boss"])[0]
			var bmn = on.R.caps("enemy").filter(func(u): return u["boss"])[0]
			var base_mp: int = maxi(1, int(bmn["speed"]) - int(bmn["st"]["engine"]))
			check(int(bmo["mp"]) == base_mp and int(bmn["mp"]) == base_mp + 1, "item 3: on, the boss moves +1 in round 1 (%d against %d)" % [int(bmn["mp"]), int(bmo["mp"])])
			on.R.B["round"] = 2
			on.R.startSideTurn("enemy")
			check(int(bmn["mp"]) == base_mp, "item 3: on, the extra move is round 1 only")
			on.R.bossCmdFire()
			check(on.R.jt(on.R.B.get("cmdEUsed")), "item 3: on, the boss Command fires in round 2")
	# a full-hull Chorus boss repair: since the Dec 17 tune it banks no temporary hull, on or off, and says nothing about one
	for pack in [false, true]:
		var api := _battle(pack, {"sector": 2, "kind": "boss", "obj": "rout", "fac": "chorus", "enemies": ["b_boss", "b_drone"]})
		var R = api.R
		R.B["round"] = 2
		if not pack: R.B["cmdENext"] = 2
		var bs = R.caps("enemy").filter(func(u): return R.jt(u.get("boss")))[0]
		var full: bool = bs["hp"] == bs["maxHp"]
		var log0: int = R.B["log"].size()
		R.events_on = true; R.events.clear()   # the temporary hull lines are screen-only (flt, logShow), so watch the events
		R.bossCmdFire()
		var temp := float(R.z0(bs.get("tempHp")))
		var repaired: bool = R.events.any(func(e): return e.get("t") == "float" and e.get("unit") == bs["id"] and str(e.get("text", "")).begins_with("+") and str(e.get("text", "")).ends_with(" hull"))
		var said: bool = R.events.any(func(e): return str(e.get("text", "")).contains("temporary hull"))
		var logged: bool = R.B["log"].slice(log0).any(func(e): return str(e.get("m", "")).contains("temporary hull"))
		check(full and repaired and temp == 0.0 and not bs.has("pkg3aTempR") and not said and not logged,
			"item 3: %s, a full-hull boss repair lands and adds no temporary hull, with no float or log line about one (%s)" % ["on" if pack else "off", str(temp)])
	_test_boss_temp_hull()
	var c := _run_pack(77, true)
	check(Rules.pkg3a_boss_mult(c.RUN, 2) == [float(hull[2]), float(dmg[2])] and Rules.pkg3a_boss_mult({}, 2) == [1.0, 1.0], "item 4: the map's danger estimate reads the same boss multipliers")


# Astra R1 finding 2, kept since the Dec 17 tune set the share to 0: a boss Command banks no temporary hull in either turn
# mode, and a mark already on the boss (planted here at the old 12% share) still soaks hits until its side's next turn
# starts, then fades, and never reaches round 4. The rounds run through the same calls battle_api.gd makes: alternating, the
# round number then roundStartBoth; classic, the player's turnStart, then the enemy's, then the next round.
func _test_boss_temp_hull() -> void:
	check(Rules.PKG3A_BOSS_TEMP_HULL == 0.0, "item 3: the boss temporary hull share is 0 (%s)" % str(Rules.PKG3A_BOSS_TEMP_HULL))
	for pack in [false, true]:
		for alt in [true, false]:
			var api := _battle(pack, {"sector": 2, "kind": "boss", "obj": "rout", "fac": "chorus", "enemies": ["b_boss", "b_drone"], "alt": alt})
			var R = api.R
			var tag := "%s, %s turns" % ["on" if pack else "off", "alternating" if alt else "classic"]
			var bs = R.caps("enemy").filter(func(u): return R.jt(u.get("boss")))[0]
			R.events_on = true; R.events.clear()
			var temp := func() -> float: return float(R.z0(bs.get("tempHp")))
			var start_round := func(rd: int) -> void:
				R.B["round"] = rd
				if alt: R.roundStartBoth()
				else: R.turnStart("player")
			# round 2: the boss's first activation fires its Command on full hull
			start_round.call(2)
			if not alt: R.turnStart("enemy")
			if not pack: R.B["cmdENext"] = 2
			R.bossCmdFire()
			check(temp.call() == 0.0 and not bs.has("pkg3aTempR"), "item 3: %s, the round 2 Command banks no temporary hull and leaves no mark" % tag)
			if not pack:
				for rd in [3, 4]:
					start_round.call(rd)
					if not alt: R.turnStart("enemy")
				check(temp.call() == 0.0 and not bs.has("pkg3aTempR") and not R.events.any(func(e): return str(e.get("text", "")).contains("temporary hull fades")), "item 3: %s, nothing fades" % tag)
				continue
			# a leftover mark, as the old share banked it in round 2, soaks a hit while it lasts: the rest of round 2
			# alternating, your round 3 turn classic
			var banked := float(JSM.jsround(float(bs["maxHp"]) * 0.12))
			bs["tempHp"] = banked; bs["pkg3aTempR"] = 2
			if not alt:
				start_round.call(3)
				check(temp.call() == banked, "item 3: %s, it still stands through your round 3 turn" % tag)
			var w := {"k": "gun", "pierce": 1.0, "armorPierce": 1.0, "crit": -999}
			var hp0 = bs["hp"]
			R.applyHit(R.caps("player")[0], w, bs, 4.0, 0)
			check(temp.call() < banked and bs["hp"] == hp0, "item 3: %s, a hit while it lasts comes off the temporary hull (%s left, hull %s)" % [tag, str(temp.call()), str(bs["hp"])])
			# then the boss side's next turn start clears it
			if alt: start_round.call(3)
			else: R.turnStart("enemy")
			var faded: bool = R.events.any(func(e): return e.get("t") == "log" and str(e.get("text", "")).contains("temporary hull fades"))
			check(temp.call() == 0.0 and not bs.has("tempHp") and not bs.has("pkg3aTempR") and faded,
				"item 3: %s, it fades at the boss side's round 3 turn start and says so" % tag)
			start_round.call(4)
			if not alt: R.turnStart("enemy")
			check(temp.call() == 0.0 and not bs.has("tempHp"), "item 3: %s, no temporary hull in round 4" % tag)


# ---------------------------------------------------------------- 4. attrition and retreat
func _stub_fight(pack: bool, seed_val: int) -> Campaign:
	var c := _run_pack(seed_val, pack)
	c.RUN["relics"] = []
	c.mapScreen()
	var node: Dictionary = c.RUN["map"]["cols"][0][0]
	node["rw"] = {"k": "cred"}
	c.act("enterNode", node["id"])
	return c


func _test_attrition() -> void:
	for pack in [false, true]:
		var c := _stub_fight(pack, 4051)
		check(c.B != null and c.page["kind"] == "battle", "item 4: the stub fight starts")
		if c.B == null: continue
		c.stub_resolve("win")
		var expect := {}
		var rate := 0.11 if pack else 0.15
		for u in c.B["units"]:
			if u["side"] != "player" or u.get("ship") == null or c.jt(u.get("dead")): continue
			var mx := float(c.derive(u["ship"])["maxHp"])
			expect[u["ship"]["uid"]] = minf(mx, float(c.clampv(JSM.jsround(float(u["hp"])), 1, mx)) + JSM.jsround(mx * rate))
		c.ACT_c3continue()
		var ok := not expect.is_empty()
		for sh in c.RUN["fleet"]:
			if expect.has(sh["uid"]) and not is_equal_approx(float(sh["hp"]), float(expect[sh["uid"]])): ok = false
		check(ok, "item 4: %s, the free patch after a win is %d%% of max hull" % ["on" if pack else "off", int(rate * 100)])
	for pack in [false, true]:
		var c := _stub_fight(pack, 4052)
		check(c.jt(c.nemActive()), "item 4: a Hunter is active in Sector 1")
		var before := c.nemClockGet()
		var proj: Dictionary = c.nemClockProjection(1)
		c.toasts.clear()
		c.act("c3retreat")
		check(c.modal_d != null and c.modal_d["kind"] == "retreat", "item 4: the retreat question opens")
		var ui := _render(c)
		var texts := []
		_texts(ui, texts)
		var body := " ".join(PackedStringArray(texts))
		ui.queue_free()
		check(body.contains("The fight stays on the map.") and not body.contains("counts as cleared"), "item 4: %s, the retreat question says the fight stays on the map (R381)" % ("on" if pack else "off"))
		var clock_line := "The Hunter's clock moves +" + c.numstr(proj["delta"]) + "."
		if pack: check(float(proj["delta"]) > 0.0 and body.contains(clock_line), "item 4: on, the retreat question gives the exact clock step (%s)" % clock_line)
		else: check(not body.contains("Hunter's clock"), "item 4: off, the retreat question names no clock step")
		c.act("c3retreatYes")
		var after := c.nemClockGet()
		if pack:
			check(after == float(proj["value"]) and after > before and c.toasts.any(func(t): return str(t).contains("clock") or str(t).contains("trail")),
				"item 4: on, a retreat moves the Hunter clock %s to %s and says so" % [str(before), str(after)])
		else:
			check(after == before, "item 4: off, a retreat leaves the Hunter clock alone")
	# the same through a real fight's finish, a Hunter meeting included; strain first, then the clock
	for pack in [false, true]:
		for meeting in [false, true]:
			var c := _run_pack(4049, pack)
			c.ensureNemesis()
			var proj: Dictionary = c.nemClockProjection(1)
			var start := c.nemClockGet()
			var battle = _campaign_fight(c, "rout", ["h_dominion", "h_interdictor", "h_picket"], "elite", {"nemesis": c.nemBattleCfg()} if meeting else {})
			var p = battle.caps("player")[0]
			var hp0 = p["hp"]
			c.finish_battle("retreat", battle.B)
			check(p["ship"]["hp"] == hp0 - JSM.jsround(float(p["maxHp"]) * 0.1), "item 4: the retreat's 10% strain is unchanged")
			check(c.nemClockGet() == (float(proj["value"]) if pack else start), "item 4: %s, a retreat %s the clock%s" % ["on" if pack else "off", "steps" if pack else "leaves", " (Hunter meeting)" if meeting else ""])
	# an Eclipse tithe set off by the retreat's clock step lands after the strain, so neither is lost
	var t := _run_pack(4049, true)
	t.nemMigrate()
	t.RUN["nemAssign"][0] = "deathless"
	t.nemActive()
	t.RUN["nemClock"] = t.NEM_CLOCK - 0.5
	var tb = _campaign_fight(t, "rout", ["h_dominion", "h_picket"])
	var ship = tb.caps("player")[0]
	var want = ship["hp"] - JSM.jsround(float(ship["maxHp"]) * 0.1) - JSM.jsround(float(ship["maxHp"]) * 0.06)
	t.finish_battle("retreat", tb.B)
	check(t.jt(t.RUN.get("nemStrike")) and ship["ship"]["hp"] == want, "item 4: the Eclipse tithe lands after the strain (%s, want %s)" % [str(ship["ship"]["hp"]), str(want)])
	# Astra R1 note: a save whose assignment has no registry entry reads no Hunter in the retreat window (+0); the retreat then
	# moves no clock, though nemLearn makes the commander during the same finish. The next retreat reads and moves him again.
	var mal := _run_pack(4049, true)
	mal.ensureNemesis()
	mal.RUN["nems"].erase(mal.nemAssignSlot()); mal.RUN["nem"] = null
	var mproj: Dictionary = mal.nemClockProjection(1)
	var m0 := mal.nemClockGet()
	var mb = _campaign_fight(mal, "rout", ["h_dominion", "h_picket"])
	mal.finish_battle("retreat", mb.B)
	check(float(mproj["delta"]) == 0.0 and mal.nemClockGet() == m0 + float(mproj["delta"]), "item 4: on a save missing its Hunter, the retreat window's step (+%s) is the step taken (%s to %s)" % [str(mproj["delta"]), str(m0), str(mal.nemClockGet())])
	var mproj2: Dictionary = mal.nemClockProjection(1)
	var mb2 = _campaign_fight(mal, "rout", ["h_dominion", "h_picket"])
	var m1 := mal.nemClockGet()
	mal.finish_battle("retreat", mb2.B)
	check(mal.nemRead() is Dictionary and float(mproj2["delta"]) > 0.0 and mal.nemClockGet() == float(mproj2["value"]) and mal.nemClockGet() > m1, "item 4: once he is read again, the next retreat steps the clock as shown (+%s)" % str(mproj2["delta"]))
	_test_forced_retreat_clock()


# Astra 6.3 R2 finding 1: a forced withdrawal (a lost Relay or Breakthrough with ships still out) is settled from the rules'
# "loss" into a retreat, and it now steps the Hunter clock like a chosen retreat. The step used to be read before the result
# was settled, so a forced withdrawal moved no clock.
func _test_forced_retreat_clock() -> void:
	for obj in ["hold", "break"]:
		for pack in [false, true]:
			var tag := "%s, %s" % ["on" if pack else "off", "Relay" if obj == "hold" else "Breakthrough"]
			var c := _run_pack(4049, pack)
			c.ensureNemesis()
			var proj: Dictionary = c.nemClockProjection(1)
			var start := c.nemClockGet()
			var battle = _campaign_fight(c, obj, ["h_dominion", "h_interdictor", "h_picket"])
			battle.B["withdraw"] = true
			check(API.settled_result("loss", battle.B) == "retreat", "item 4: %s, the rules' loss with ships still out settles as a retreat" % tag)
			c.finish_battle("loss", battle.B)
			check(str(battle.B.get("campaignResult")) == "retreat", "item 4: %s, the campaign books the withdrawal as a retreat (%s)" % [tag, str(battle.B.get("campaignResult"))])
			if pack:
				check(float(proj["delta"]) > 0.0 and c.nemClockGet() == float(proj["value"]) and c.nemClockGet() > start,
					"item 4: %s, the forced withdrawal steps the Hunter clock +%s (%s to %s)" % [tag, str(proj["delta"]), str(start), str(c.nemClockGet())])
			else:
				check(c.nemClockGet() == start, "item 4: %s, the forced withdrawal leaves the Hunter clock alone" % tag)


# ---------------------------------------------------------------- 5. the sims and the text playtest
class LaunchProbe extends SimRun:
	func _fight() -> String:
		return "started"


func _test_sims() -> void:
	var cases := {"pkg3a": "pkg3a", "PKG3A": "pkg3a", "1": "pkg3a", "": "", "0": "", "off": "", "false": "", "pkg3": "__invalid__", "2": "__invalid__", "on": "__invalid__"}
	var ok := true
	for raw in cases:
		if BalanceSim._parse_balance_pack(raw) != cases[raw] or Rules.parse_balance_pack(raw) != cases[raw]: ok = false
	check(ok, "item 0: BALANCE_PACK parses pkg3a and 1 as on, unset, 0, off and false as off, anything else as a typo")
	# a full sim run launches with the pack from the driver, or from BALANCE_PACK when the driver leaves it empty; a typo in
	# either stops it before the campaign starts, as balance_sim.gd stops (Astra R1 finding 6: it used to play the run off)
	for setting in [["pkg3a", ""], ["", "pkg3a"], ["", "1"], ["", ""], ["", "0"], ["", "typo"], ["", "pga3"], ["pga3", ""]]:
		if setting[1] == "": OS.unset_environment("BALANCE_PACK")
		else: OS.set_environment("BALANCE_PACK", setting[1])
		var c := _fresh(601)
		var battle = _sim_battle()
		var pilot := LaunchProbe.new(c, battle, SimRun.Bot.new(battle))
		pilot.balance_pack = setting[0]
		var row := pilot.new_record("voidsworn", "standard", "vex", 4049, "smoke")
		pilot.play(row)
		var label := "driver %s, BALANCE_PACK %s" % [setting[0] if setting[0] != "" else "unset", setting[1] if setting[1] != "" else "unset"]
		if "pga3" in setting or "typo" in setting:
			var bad: String = setting[0] if setting[0] != "" else setting[1]
			check(row.terminal_reason != "started" and c.RUN == null and str(row.get("error", "")).contains("Unknown BALANCE_PACK: " + bad),
				"item 0: a sim run (%s) is rejected before it starts (%s)" % [label, str(row.get("error", "no error"))])
			continue
		var want: bool = setting[0] == "pkg3a" or setting[1] in ["pkg3a", "1"]
		check(row.terminal_reason == "started" and not row.has("error") and c.RUN != null and c.RUN.has("balancePack") == want and battle.balancePackOn() == want,
			"item 0: a sim run (%s) %s" % [label, "carries the pack" if want else "omits the flag"])
	OS.unset_environment("BALANCE_PACK")
	# the pack in the sim's own battles
	for obj in ["hold", "break", "hunt"]:
		var battle = _sim_battle()
		battle.rng.rnd_seed(9)
		battle.AI_LEVEL = "standard"
		var run := {"admiral": "vex", "fac": "voidsworn", "credits": 0, "cpCap": 40, "sector": 2, "relics": [], "inventory": [], "fleet": [],
			"boons": [], "patrons": [], "stats": {"battles": 0, "elites": 0, "bosses": 0, "kills": 0}, "fallen": [], "balancePack": "pkg3a"}
		battle.RUN = run
		for t in FLEET: run["fleet"].append(battle.newShip(t, false))
		run["flagUid"] = run["fleet"][0]["uid"]
		battle.startBattle({"seed": 99, "kind": "elite", "fac": "hegemony", "col": 4, "obj": obj, "dep": "line"})
		battle.fight(SimRun.Bot.new(battle), true)
		check(battle.not_ported == "" and str(battle.B.get("over")) in ["win", "loss", "false"], "item 0: a sim %s fight under the pack ends cleanly (%s, round %s)" % [obj, str(battle.B.get("over")), str(battle.B.get("round"))])
	# balance_sim.gd stops on a typo before it plays
	var out := []
	OS.set_environment("BALANCE_PACK", "pkg3b")
	var code := OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script", "res://rules/sim/balance_sim.gd"], out, true)
	OS.unset_environment("BALANCE_PACK")
	check(code != 0 and str(out).contains("Unknown BALANCE_PACK"), "item 0: balance_sim.gd stops on BALANCE_PACK=pkg3b (exit %d)" % code)
	# the text playtest: --balance-pack, BALANCE_PACK, the state file, and a typo
	var base := OS.get_user_data_dir().path_join("pkg3a_%d" % OS.get_process_id())
	var path := base + "_on.json"
	check(_text_step(path, ["start", "--setup", "--seed", "4049", "--balance-pack", "pkg3a"]) == 0, "item 0: text playtest starts at setup with --balance-pack pkg3a")
	var env0 = JSON.parse_string(FileAccess.get_file_as_string(path))
	check(env0 is Dictionary and str(env0.get("campaign_save", "")) != "", "item 0: the text playtest wrote its state")
	check(_text_step(path, ["step", "--pick", "0"]) == 0, "item 0: text playtest launches from setup")
	var env1 = JSON.parse_string(FileAccess.get_file_as_string(path))
	var saved1 = JSON.parse_string(env1["campaign_save"]) if env1 is Dictionary else null
	check(saved1 is Dictionary and saved1["run"].get("balancePack") == "pkg3a", "item 0: the setup choice survives a fresh process with no BALANCE_PACK")
	var path2 := base + "_env.json"
	OS.set_environment("BALANCE_PACK", "1")
	var code2 := _text_step(path2, ["start", "--seed", "4049"])
	OS.unset_environment("BALANCE_PACK")
	var env2 = JSON.parse_string(FileAccess.get_file_as_string(path2))
	var saved2 = JSON.parse_string(env2["campaign_save"]) if env2 is Dictionary else null
	check(code2 == 0 and saved2 is Dictionary and saved2["run"].get("balancePack") == "pkg3a", "item 0: BALANCE_PACK=1 starts a text playtest with the pack")
	var path3 := base + "_off.json"
	var code3 := _text_step(path3, ["start", "--seed", "4049"])
	var env3 = JSON.parse_string(FileAccess.get_file_as_string(path3))
	var saved3 = JSON.parse_string(env3["campaign_save"]) if env3 is Dictionary else null
	check(code3 == 0 and saved3 is Dictionary and not saved3["run"].has("balancePack"), "item 0: a default text playtest has no flag")
	var path4 := base + "_typo.json"
	check(_text_step(path4, ["start", "--seed", "4049", "--balance-pack", "pkg3b"]) != 0 and not FileAccess.file_exists(path4), "item 0: a --balance-pack typo stops the start")
	for f in [path, path2, path3, path4]:
		for x in [f, f + ".log.jsonl", f.get_basename() + ".log.jsonl"]:
			if FileAccess.file_exists(x): DirAccess.remove_absolute(x)


func _text_step(path: String, args: Array) -> int:
	var cmd := ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--script", "res://rules/sim/text_playtest.gd", "--"] + args + ["--state", path]
	var output := []
	var code := OS.execute(OS.get_executable_path(), cmd, output, true)
	if code != 0 and not args.has("pkg3b"): print("INFO  text playtest %s: %s" % [str(args), str(output).left(600)])
	return code


func _run() -> void:
	_test_switch()
	_test_off_unchanged()
	_test_decapitation()
	_test_elites()
	_test_relay()
	_test_breakthrough()
	_test_bosses()
	_test_attrition()
	_test_sims()
	print("pkg3a_4049_check: %s (%d passed, %d failed)" % ["PASS" if fails == 0 else "FAIL", passed, fails])
	quit(0 if fails == 0 else 1)
