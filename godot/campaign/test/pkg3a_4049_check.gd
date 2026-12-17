# Issue #4049 Package 3A: difficulty and objective fixes, built as the Balance test pack (R377 options pack, RULEBOOK 9.19).
# Every rule here runs only with RUN.balancePack = "pkg3a"; each item is checked off and on.
#   0. The switch: below Experimental mode on the admiral desk, carried into the run only when on, kept by Back, a save and
#      Continue, off for old saves, never written on a default run, shown on the map; BALANCE_PACK=pkg3a in the sims.
#      With it off, the map, the campaign random stream and every encounter budget are what they were.
#   1. Hunt and Flagship: a sturdier quarry, and a round 1 kill does not scatter an intact escort until the next round.
#   2. Elites: a bigger budget by sector, a two-relic offer rolled with the map and shown on it, paid on the win.
#   3. Relay enemies contest a held relay; Breakthrough pursuit waves, a harder chase and an extraction bonus; bosses warn
#      in round 1.
#   4. A 7% free patch after a win, a Hunter clock tick on a retreat, sturdier Sector 1 and 2 bosses, the Sector 3 curve.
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
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const CampaignTips := preload("res://ui/campaign/campaign_tips.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")

const FLEET := ["cathedral", "penitent", "harrow", "warden"]
const ESCORTED := ["h_dominion", "h_vanguard", "h_interdictor", "h_interdictor", "h_picket", "h_picket"]

var fails := 0
var passed := 0


func _initialize() -> void:
	GUARD.arm(self, "pkg3a_4049_check", 220.0)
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
	c.newRun("vex", "voidsworn", {"balancePack": true} if pack else {})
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
	var cfg := {"kind": S.get("kind", "battle"), "fac": "hegemony", "col": S.get("col", 3), "seed": int(S.get("seed", 7)), "obj": S["obj"],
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


func _texts(node: Node, out: Array) -> void:
	if node is Label or node is RichTextLabel: out.append(str(node.text))
	for ch in node.get_children(): _texts(ch, out)


func _first_button(node: Node) -> Variant:
	if node is BaseButton: return node
	for ch in node.get_children():
		var b = _first_button(ch)
		if b != null: return b
	return null


# ---------------------------------------------------------------- 0. the switch
func _test_switch() -> void:
	var c := _fresh(1050)
	check(Rules.BALANCE_PACK_ID == "pkg3a" and not c.balance_pack_choice, "item 0: the pack id is pkg3a and the switch starts off")
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.set_process(false)
	ui.C = c
	c.titleScreen()
	c.act("newRunScreen")
	var options := ui._run_options()
	var first = _first_button(options)
	var pack := options.find_child("BalancePackToggle", true, false) as CheckBox
	var words := options.find_child("BalancePackExplanation", true, false)
	var trial_words := options.find_child("TrialExplanation", true, false)
	check(first != null and str(first.name) == "MapTrialToggle", "item 0: Experimental mode stays the drawer's first control (%s)" % (str(first.name) if first != null else "none"))
	check(pack != null and not pack.button_pressed and words != null, "item 0: the Balance test pack switch and its words are in the drawer, off")
	if pack == null or trial_words == null:
		options.free(); ui.queue_free(); return
	check(pack.get_index() > trial_words.get_index() and words.get_index() > pack.get_index(), "item 0: the switch sits below Experimental mode and its words")
	pack.button_pressed = true
	options.free()
	check(c.balance_pack_choice, "item 0: the switch sets the choice")
	c.act("startRun")
	check(c.RUN != null and c.RUN.get("balancePack") == "pkg3a" and c.balancePackOn(), "item 0: Launch carries the pack into the run")
	c.act("backToSetup")
	check(c.RUN == null and c.balance_pack_choice, "item 0: Back from the flagship page keeps the pack chosen")
	c.act("startRun")
	check(c.RUN.get("balancePack") == "pkg3a", "item 0: Launch after Back still uses the pack")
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
	ui.C = restored
	var rail := ui._briefing_column()
	var status := rail.find_child("BalancePackStatus", true, false) as Label
	check(status != null and status.text == "Balance test pack on", "item 0: the map shows the pack is on")
	rail.queue_free()
	var old_save: Dictionary = JSON.parse_string(saved_on)
	old_save["run"].erase("balancePack")
	restored.load_save_text(JSON.stringify(old_save))
	restored.titleScreen()
	restored.act("continueRun")
	check(restored.RUN != null and not restored.RUN.has("balancePack") and not restored.balancePackOn(), "item 0: a save without the flag loads with the pack off")
	rail = ui._briefing_column()
	check(rail.find_child("BalancePackStatus", true, false) == null, "item 0: no pack label while it is off")
	rail.queue_free()
	c.SAVED_RUN = null
	c.act("newRunScreen")
	ui.C = c
	options = ui._run_options()
	pack = options.find_child("BalancePackToggle", true, false) as CheckBox
	check(pack != null and not pack.button_pressed, "item 0: a later new run starts with the switch off")
	options.free()
	c.act("startRun")
	check(not c.RUN.has("balancePack") and c.SAVED_RUN is Dictionary and not c.SAVED_RUN.has("balancePack"), "item 0: a default run never writes the flag")
	check(not JSON.stringify(c.SAVED_RUN).contains("balancePack") and not JSON.stringify(c.SAVED_RUN).contains("relicOffer"), "item 0: the default save holds no pack keys")
	c.balance_pack_choice = true
	c.titleScreen()
	check(not c.balance_pack_choice, "item 0: the title screen clears an unlaunched choice")
	ui.queue_free()
	# the sims: BALANCE_PACK=pkg3a (or 1) turns it on; unset or 0 leaves the run without the flag
	OS.set_environment("BALANCE_PACK", "pkg3a")
	var on_env := SimRun.balance_pack_from_env()
	OS.set_environment("BALANCE_PACK", "1")
	var one_env := SimRun.balance_pack_from_env()
	OS.set_environment("BALANCE_PACK", "0")
	var zero_env := SimRun.balance_pack_from_env()
	OS.unset_environment("BALANCE_PACK")
	var unset_env := SimRun.balance_pack_from_env()
	check(on_env and one_env and not zero_env and not unset_env, "item 0: BALANCE_PACK=pkg3a and 1 turn the sims' pack on, 0 and unset leave it off")
	for env in ["pkg3a", ""]:
		OS.set_environment("BALANCE_PACK", env)
		var s := _fresh(1051)
		s.picked_admiral = "vex"; s.picked_faction = "voidsworn"
		s.balance_pack_choice = SimRun.balance_pack_from_env()   # the line SimRun._play_campaign runs before startRun
		s.act("startRun")
		check(s.RUN != null and (s.RUN.get("balancePack") == "pkg3a" if env != "" else not s.RUN.has("balancePack")),
			"item 0: a sim run launched with BALANCE_PACK=%s %s" % [env, "carries the pack" if env != "" else "omits the flag"])
	OS.unset_environment("BALANCE_PACK")


# ---------------------------------------------------------------- 0b. off means unchanged
func _test_off_unchanged() -> void:
	var off := _run_pack(77, false)
	var on := _run_pack(77, true)
	check(not off.RUN.has("balancePack") and on.RUN.get("balancePack") == "pkg3a", "item 0: newRun writes the flag only when asked")
	check(off.rng.rng_s == on.rng.rng_s, "item 0: the relic preview leaves the campaign random stream where it was")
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
	check(stray == 0 and elites > 0 and shown == elites, "item 0: only the pack's elites carry a relic offer (%d of %d)" % [shown, elites])
	# every encounter budget off is the old one: elites 1.05, the old Sector 3 curve
	var api := API.new(); api.load_rules()
	var ramp = api.R.RAMP
	var power := func(): return 9.0
	var run_off := {"encounterCurve": Rules.ENCOUNTER_CURVE_V1, "fleet": [], "heat": []}
	var run_on := run_off.duplicate(true); run_on["balancePack"] = "pkg3a"
	var ok_off := true; var ok_s12 := true; var ok_s3 := true; var ok_elite := true
	for s in [1, 2, 3]:
		for col in [1, 3, 5]:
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
				if s == 3 and not is_equal_approx(b_on / b_off, float(Rules.PKG3A_S3_FACTORS[col]) / float(Rules.ENCOUNTER_FACTORS_V1[3][col])): ok_s3 = false
	check(ok_off, "item 0: off, an elite budget is still 1.05 times a battle's")
	check(ok_elite, "item 2: on, an elite budget is 1.18, 1.20 and 1.22 times a battle's in Sectors 1, 2 and 3")
	check(ok_s12, "item 4: on, Sector 1 and 2 battle and boss budgets are unchanged")
	check(ok_s3, "item 4: on, the Sector 3 curve rises 1.00 to 1.08 instead of dipping to 0.884")
	var curve: Array = Rules.PKG3A_S3_FACTORS
	var rising := true
	for i in range(1, curve.size()):
		if curve[i] < curve[i - 1]: rising = false
	check(rising and is_equal_approx(curve[0], 1.0) and is_equal_approx(curve[6], 1.08), "item 4: the pack's Sector 3 curve never dips")


# ---------------------------------------------------------------- 1. Hunt and Flagship decapitation
func _test_decapitation() -> void:
	var off := _battle(false, {"sector": 2, "obj": "hunt"})
	var on := _battle(true, {"sector": 2, "obj": "hunt"})
	var fo = _flag(off.R); var fn = _flag(on.R)
	check(fo != null and fn != null and fo["tpl"] == "h_dominion" and fn["tpl"] == "h_dominion", "item 1: both Hunt fights mark the Battleship as the quarry")
	if fo == null or fn == null: return
	check(fn["maxHp"] == JSM.jsround(float(fo["maxHp"]) * 1.35) and fn["hp"] == fn["maxHp"], "item 1: the quarry's hull is 35%% higher on (%s against %s)" % [str(fn["maxHp"]), str(fo["maxHp"])])
	var secs := 0.0
	for k in fn["sec"]: secs += float(fn["sec"][k]["max"])
	check(absf(secs - float(fn["maxHp"])) <= 2.0 and fn["sec"]["mid"]["hp"] == fn["sec"]["mid"]["max"], "item 1: its hull sections are rebuilt to the new hull")
	check(float(fo["shMax"]) <= 0.0 or fn["shMax"] == JSM.jsround(float(fo["shMax"]) * 1.35), "item 1: its shields rise with it")
	var esc_off = off.R.caps("enemy").filter(func(u): return not off.R.jt(u.get("flagship")))
	var esc_on = on.R.caps("enemy").filter(func(u): return not on.R.jt(u.get("flagship")))
	check(esc_off.all(func(u): return esc_on.any(func(w): return w["tpl"] == u["tpl"] and w["maxHp"] == u["maxHp"])), "item 1: the escorts are not changed")
	check(float(on.R.B["obj"].get("escCp0", -1)) == 10.0 and not off.R.B["obj"].has("escCp0"), "item 1: on, the escorts' starting command points (10) are kept")
	_kill(off.R, fo)
	check(str(off.R.B["over"]) == "win" and off.R.jt(off.R.B.get("routed")), "item 1: off, a round 1 kill still scatters the escort at once")
	_kill(on.R, fn)
	check(not on.R.jt(on.R.B.get("over")) and on.R.caps("enemy").size() == 5, "item 1: on, a round 1 kill with the escort intact does not end the fight")
	check(_logged(on.R, "escorts hold formation"), "item 1: on, the log says the escort fights on")
	on.R.B["round"] = 2
	on.R.objectiveTick([])
	check(str(on.R.B["over"]) == "win" and on.R.jt(on.R.B.get("routed")), "item 1: on, the next round's tick scatters them and wins")
	# two escorts down first: the quarry's death scatters at once, even in round 1
	var thin := _battle(true, {"sector": 2, "obj": "hunt"})
	var pickets = thin.R.caps("enemy").filter(func(u): return u["tpl"] == "h_picket")
	for p in pickets: _kill(thin.R, p)
	_kill(thin.R, _flag(thin.R))
	check(str(thin.R.B["over"]) == "win", "item 1: on, with two escorts down a round 1 kill scatters the rest")
	# one escort down that leaves half their command points or less (6 of 11): the same
	var half := _battle(true, {"sector": 2, "obj": "hunt", "enemies": ["h_dominion", "h_dominion", "h_vanguard", "h_picket"]})
	var big = half.R.caps("enemy").filter(func(u): return u["tpl"] == "h_dominion" and not half.R.jt(u.get("flagship")))
	check(big.size() == 1 and float(half.R.B["obj"].get("escCp0", 0)) == 11.0, "item 1: the second Battleship is an escort worth 6 of 11")
	for u in big: _kill(half.R, u)
	_kill(half.R, _flag(half.R))
	check(str(half.R.B["over"]) == "win", "item 1: on, an escort cut to half its command points scatters in round 1")
	# the Flagship objective holds the same way, and its next round tick ends it
	var flag := _battle(true, {"sector": 2, "obj": "flagship"})
	var ff = _flag(flag.R)
	check(ff != null and str(flag.R.B["obj"]["type"]) == "flagship", "item 1: a Flagship fight marks its quarry")
	if ff == null: return
	_kill(flag.R, ff)
	check(not flag.R.jt(flag.R.B.get("over")), "item 1: on, a round 1 Flagship kill with an intact escort does not end the fight")
	flag.R.B["round"] = 2
	flag.R.objectiveTick([])
	check(str(flag.R.B["over"]) == "win", "item 1: on, the Flagship fight ends at the next round's tick")
	var flag_off := _battle(false, {"sector": 2, "obj": "flagship"})
	_kill(flag_off.R, _flag(flag_off.R))
	check(str(flag_off.R.B["over"]) == "win", "item 1: off, the Flagship fight still ends on the kill")


# ---------------------------------------------------------------- 2. elites
func _test_elites() -> void:
	var c := _run_pack(101, true)
	var elites := _all_nodes(c).filter(func(n): return n["type"] == "elite")
	check(not elites.is_empty(), "item 2: the pack's Sector 1 map has elites")
	var valid := true; var seen := []
	for n in elites:
		var o = n.get("relicOffer")
		if not (o is Array) or o.size() != 2 or o[0] == o[1] or not o.all(func(r): return c.RELICS.has(r) and not c.RUN["relics"].has(r)): valid = false
		else: seen.append_array(o)
	var unique := {}
	for r in seen: unique[r] = true
	check(valid, "item 2: every elite carries two different relics you do not own")
	check(unique.size() == seen.size(), "item 2: elites in one sector show different relics")
	var c2 := _run_pack(101, true)
	var same := true
	for i in elites.size():
		if JSON.stringify(elites[i]["relicOffer"]) != JSON.stringify(_all_nodes(c2).filter(func(n): return n["type"] == "elite")[i]["relicOffer"]): same = false
	check(same, "item 2: the same seed rolls the same relic offers")
	var n: Dictionary = elites[0]
	var row := View.stop(c, n)
	var names: Array = n["relicOffer"].map(func(r): return str(c.relicName(r)))
	check(row.get("relic_offer", []) == names and View.relic_offer_line(row) == "Relic offer: " + " or ".join(PackedStringArray(names)), "item 2: the map's stop names the two relics (%s)" % View.relic_offer_line(row))
	var off := _run_pack(101, false)
	var off_elite = _all_nodes(off).filter(func(x): return x["type"] == "elite")[0]
	check(not View.stop(off, off_elite).has("relic_offer"), "item 2: off, the stop has no relic line")
	# the route details on the map rail
	c.mapScreen()
	var first: Dictionary = c.RUN["map"]["cols"][0][0]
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
	var details := ui._route_details()
	var texts := []
	_texts(details, texts)
	check(texts.any(func(t): return t.contains("Relic offer: " + names[0])), "item 2: the route details show the relic offer")
	details.free()
	ui.queue_free()
	first["type"] = "battle"; first.erase("relicOffer")
	# the win pays the pair the map showed
	c.RUN["pos"] = n["id"]; c.RUN["curNode"] = n["id"]
	c.rewardFlow({"cfg": {"kind": "elite", "node": n["id"], "col": n["col"]}, "kills": 3, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
	check(c.W["relicChoice"] == n["relicOffer"] and c.RUN["reward"]["relics"] == n["relicOffer"], "item 2: an elite win offers exactly the previewed relics")
	# one of them taken since: the other stays, one more is drawn
	var d := _run_pack(101, true)
	var dn: Dictionary = _all_nodes(d).filter(func(x): return x["type"] == "elite")[0]
	var taken = dn["relicOffer"][0]; var kept = dn["relicOffer"][1]
	d.addRelic(taken)
	d.RUN["pos"] = dn["id"]; d.RUN["curNode"] = dn["id"]
	check(View.stop(d, dn).get("relic_offer", []) == [str(d.relicName(kept))], "item 2: the map drops a previewed relic you have since taken")
	d.rewardFlow({"cfg": {"kind": "elite", "node": dn["id"], "col": dn["col"]}, "kills": 3, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
	var ch: Array = d.W["relicChoice"]
	check(ch.size() == 2 and ch[0] == kept and not ch.has(taken) and not d.RUN["relics"].has(ch[1]), "item 2: a taken relic is replaced by a fresh one (%s)" % str(ch))
	# off, an elite still rolls its relics at the reward
	var e := _run_pack(101, false)
	var en: Dictionary = _all_nodes(e).filter(func(x): return x["type"] == "elite")[0]
	e.RUN["pos"] = en["id"]; e.RUN["curNode"] = en["id"]
	e.rewardFlow({"cfg": {"kind": "elite", "node": en["id"], "col": en["col"]}, "kills": 3, "rounds": 4, "lost": [], "xp": [], "wrecks": []})
	check(e.W["relicChoice"].size() == 2 and not en.has("relicOffer"), "item 2: off, the elite reward is rolled as before")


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
	o["score"] = 2
	var third = mine[2]
	var pull_on: float = R.aiObjScore(third, near_hex) - R.aiObjScore(third, far_hex)
	R.RUN.erase("balancePack")
	var pull_off: float = R.aiObjScore(third, near_hex) - R.aiObjScore(third, far_hex)
	check(pull_on > 20.0 and absf(pull_off) < 1.0, "item 3: on, a third ship joins the contest at 2-0 (%.1f, off %.1f)" % [pull_on, pull_off])


func _test_breakthrough() -> void:
	var on := _battle(true, {"sector": 2, "obj": "break"})
	var off := _battle(false, {"sector": 2, "obj": "break"})
	var R = on.R; var o = R.B["obj"]
	var bb = R.boardBounds()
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
	# the chase hardens: the same hex scores 1.9 times as far behind at round 4
	var u = R.caps("enemy")[0]
	var behind = {"q": bb.c0, "r": int(floor((bb.r0 + bb.r1) / 2.0))}
	R.B["round"] = 1; var s1: float = R.aiObjScore(u, behind)
	R.B["round"] = 4; var s4: float = R.aiObjScore(u, behind)
	check(s1 < 0.0 and is_equal_approx(s4, s1 * 1.9), "item 3: on, the pursuit's pull grows 30%% a round (%.2f to %.2f)" % [s1, s4])
	# getting out pays: the rules mark the extraction, the campaign adds 40%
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
	check(float(pay[1]["credits"]) == base + JSM.jsround(base * 0.4) and str(pay[1]["extra"]).contains("Clean extraction") and not str(pay[0]["extra"]).contains("extraction"),
		"item 3: on, an extraction pays 40%% more (%s against %s)" % [str(pay[1]["credits"]), str(base)])


func _test_bosses() -> void:
	var hull: Array = Rules.PKG3A_BOSS_HULL; var dmg: Array = Rules.PKG3A_BOSS_DMG
	check(hull[1] > 1.0 and dmg[1] > 1.0 and hull[2] > 1.0 and dmg[2] > 1.0 and hull[3] == 1.0 and dmg[3] == 1.0,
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
			off.R.bossCmdTick(); on.R.bossCmdTick()
			check(off.R.B.get("cmdENext") == null, "item 3: off, a healthy boss does not warn in round 1")
			check(on.R.B.get("cmdENext") == 2 and _logged(on.R, "is preparing"), "item 3: on, the boss warns in round 1 and strikes in round 2")
			on.R.B["round"] = 2; on.R.bossCmdFire()
			check(on.R.jt(on.R.B.get("cmdEUsed")), "item 3: on, the boss Command fires in round 2")
	var c := _run_pack(77, true)
	var m: Array = Rules.pkg3a_boss_mult(c.RUN, 2)
	var m_off: Array = Rules.pkg3a_boss_mult({}, 2)
	check(m == [float(hull[2]), float(dmg[2])] and m_off == [1.0, 1.0], "item 4: the map's danger estimate reads the same boss multipliers")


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
		var rate := 0.07 if pack else 0.15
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
		var want: float = c.nemClockProjection(1)["value"]
		c.toasts.clear()
		c.act("c3retreat")
		c.act("c3retreatYes")
		var after := c.nemClockGet()
		if pack:
			check(after == want and after > before and c.toasts.any(func(t): return str(t).contains("clock") or str(t).contains("trail")), "item 4: on, a retreat moves the Hunter clock %s to %s and says so" % [str(before), str(after)])
		else:
			check(after == before, "item 4: off, a retreat leaves the Hunter clock alone")


# ---------------------------------------------------------------- smoke: the pack in the sim's own battles
func _test_sim_smoke() -> void:
	for obj in ["hold", "break", "hunt"]:
		var battle := SimRun.SimBattle.new()
		var err: String = battle.load_tables("res://rules/data/tables.json")
		if err != "": check(false, "sim tables (%s)" % err); return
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


func _run() -> void:
	_test_switch()
	_test_off_unchanged()
	_test_decapitation()
	_test_elites()
	_test_relay()
	_test_breakthrough()
	_test_bosses()
	_test_attrition()
	_test_sim_smoke()
	print("pkg3a_4049_check: %s (%d passed, %d failed)" % ["PASS" if fails == 0 else "FAIL", passed, fails])
	quit(0 if fails == 0 else 1)
