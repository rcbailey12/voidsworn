extends SceneTree
# Issue 1652 (Build Variety Part F): verifies all 4 multi-step event chains (10 cards),
# RUN.eventQueue scheduling, stop decrement, mid-chain save/reload, legacy save compatibility
# (old saves missing eventQueue), dynamic Factor note repayment, Vault silenced vs alert guard,
# blockade-win follow-up gating, Chorus biomass/carapace adaptation, and #3649 modal chip rules.

const GUARD := preload("res://tools/ci/check_guard.gd")
const CampaignScript := preload("res://campaign/campaign.gd")
const RulesScript := preload("res://rules/rules.gd")
const UI := preload("res://ui/campaign/campaign_ui.gd")
const UiScale := preload("res://ui/ui_scale.gd")

const ALL_CHAIN_IDS := [
	"chain_tender_1", "chain_tender_2",
	"chain_factor_1", "chain_factor_2", "chain_factor_3",
	"chain_chart_1", "chain_chart_2",
	"chain_vault_1", "chain_vault_2", "chain_vault_3",
]
const FOLLOW_UP_IDS := [
	"chain_tender_2", "chain_factor_2", "chain_factor_3",
	"chain_chart_2", "chain_vault_2", "chain_vault_3",
]

var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "event_chains_1652_test", 60.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)
	else:
		print("  ok: " + msg)


func _fresh_campaign(fac := "voidsworn", admiral := "vex", seed := 1652) -> CampaignScript:
	var c := CampaignScript.new()
	var err := c.load_tables()
	_check(err == "", "campaign load_tables cleanly: " + err)
	c.persist_on = false
	c.fixed_clock = true
	c.META = c.defaultMeta()
	c.META["admirals"][admiral] = true
	c.seed_rng(seed)
	c.newRun(admiral, fac)
	c.RUN["credits"] = 300.0
	if fac == "chorus":
		c.RUN["bio"] = 300.0
		c.RUN["credits"] = 0.0
	return c


func _prep_event_node(c: CampaignScript, col: int, ev_id := "") -> Dictionary:
	var n: Dictionary = c.RUN["map"]["cols"][col][0]
	n["type"] = "event"
	n.erase("done")
	n.erase("evId")
	n.erase("evState")
	n.erase("evFight")
	n.erase("nemEvent")
	n.erase("nemCleared")
	if ev_id != "":
		n["evId"] = ev_id
	c.RUN["pos"] = n["id"]
	c.RUN["curNode"] = n["id"]
	return n


func _step_stop(c: CampaignScript, col: int, kind := "event") -> Dictionary:
	var n: Dictionary = c.RUN["map"]["cols"][col][0]
	n["type"] = kind
	n.erase("done")
	n.erase("evId")
	n.erase("evState")
	n.erase("evFight")
	n.erase("nemEvent")
	n.erase("nemCleared")
	c.RUN["pos"] = n["id"]
	c.RUN["curNode"] = n["id"]
	c._tick_event_queue("%d:%s" % [int(c.RUN["sector"]), str(n["id"])])
	return n


func _has_digit(s: String) -> bool:
	for i in range(s.length()):
		var ch := s.unicode_at(i)
		if ch >= 48 and ch <= 57:
			return true
	return false


func _test_chain_1_tender_and_save_reload() -> void:
	# Escort branch -> afterStops: 2 -> mid-chain save/reload -> arrives on stop 2 -> test all 3 payouts
	var c := _fresh_campaign("voidsworn", "vex", 16521)
	var hp_before := 0.0
	for sh in c.RUN["fleet"]:
		hp_before += float(sh["hp"])
	var n0 := _prep_event_node(c, 0, "chain_tender_1")
	c.eventScreen(n0)
	_check(c.cur_event != null and c.cur_event["id"] == "chain_tender_1", "Chain 1 opens chain_tender_1")
	c.ACT_eventChoice("0") # escort
	var hp_after := 0.0
	for sh in c.RUN["fleet"]:
		hp_after += float(sh["hp"])
	_check(hp_after < hp_before, "Chain 1 escort deals 15% hull damage to one ship")
	_check(c.RUN["eventQueue"].size() == 1 and c.RUN["eventQueue"][0]["evId"] == "chain_tender_2"
		and int(c.RUN["eventQueue"][0]["afterStops"]) == 2,
		"Chain 1 enqueues chain_tender_2 with afterStops=2")

	# Stop 1: tick 2 -> 1, must NOT surface chain_tender_2 yet
	var n1 := _step_stop(c, 1, "event")
	c.eventScreen(n1)
	_check(c.cur_event["id"] != "chain_tender_2", "Stop 1 (afterStops=1) does not fire chain_tender_2 early")
	_check(int(c.RUN["eventQueue"][0]["afterStops"]) == 1, "afterStops decremented to 1 after 1 stop")

	# Mid-chain save and reload
	c.saveRun()
	var saved_blob := c.save_text()
	var c2 := CampaignScript.new()
	c2.load_tables()
	c2.persist_on = false
	c2.fixed_clock = true
	c2.load_save_text(saved_blob)
	_check(c2.SAVED_RUN != null and c2.SAVED_RUN["eventQueue"].size() == 1
		and c2.SAVED_RUN["eventQueue"][0]["evId"] == "chain_tender_2"
		and int(c2.SAVED_RUN["eventQueue"][0]["afterStops"]) == 1,
		"Mid-chain save/reload preserves RUN.eventQueue intact")
	c2.ACT_continueRun()
	_check(c2.RUN != null and c2.RUN["eventQueue"].size() == 1, "Continue restores live RUN.eventQueue")

	# Stop 2: tick 1 -> 0, chain_tender_2 surfaces!
	var n2 := _step_stop(c2, 2, "event")
	c2.eventScreen(n2)
	_check(c2.cur_event != null and c2.cur_event["id"] == "chain_tender_2", "Stop 2 surfaces chain_tender_2 cleanly")
	_check(c2.RUN["eventQueue"].is_empty(), "Popping chain_tender_2 empties eventQueue")

	# Test all 3 payout branches of chain_tender_2
	var base_snap: Dictionary = c2.RUN.duplicate(true)
	for branch in [[0, "note"], [1, "crate"], [2, "logs"]]:
		var cb := _fresh_campaign("voidsworn", "vex", 16522 + int(branch[0]))
		cb.RUN = base_snap.duplicate(true)
		for sh in cb.RUN["fleet"]:
			sh["hp"] = maxf(1.0, float(sh["hp"]) - 20.0)
		var nb := _prep_event_node(cb, 2, "chain_tender_2")
		cb.eventScreen(nb)
		var cred0 := float(cb.RUN["credits"])
		var rel0: int = cb.RUN["relics"].size()
		var hp0 := float(cb.RUN["fleet"][0]["hp"])
		cb.ACT_eventChoice(str(branch[0]))
		if branch[1] == "note":
			_check(float(cb.RUN["credits"]) == cred0 + 110.0 and float(cb.RUN["fleet"][0]["hp"]) > hp0,
				"Chain 1B note pays +110 credits and heals 10%")
		elif branch[1] == "crate":
			_check(cb.RUN["relics"].size() == rel0 + 1, "Chain 1B crate grants 1 relic")
		elif branch[1] == "logs":
			_check(float(cb.RUN["credits"]) == cred0 + 40.0, "Chain 1B logs pays +40 credits + intel")

	# Strip branch on chain_tender_1: immediate relic + nemClock +1, no queue entry
	var cs := _fresh_campaign("voidsworn", "vex", 16529)
	var ns := _prep_event_node(cs, 0, "chain_tender_1")
	cs.eventScreen(ns)
	var clk0 := cs.nemClockGet()
	var r0: int = cs.RUN["relics"].size()
	cs.ACT_eventChoice("1")
	_check(cs.RUN["relics"].size() == r0 + 1 and cs.nemClockGet() >= clk0 + 1.0 and cs.RUN["eventQueue"].is_empty(),
		"Chain 1A strip grants relic, advances hunter clock, and ends chain")


func _test_chain_2_factor() -> void:
	# Branch A: Small note (60 now -> 75 repayment + refit)
	var cs := _fresh_campaign("voidsworn", "vex", 16531)
	var cred0 := float(cs.RUN["credits"])
	var n0 := _prep_event_node(cs, 0, "chain_factor_1")
	cs.eventScreen(n0)
	cs.ACT_eventChoice("1") # small
	_check(float(cs.RUN["credits"]) == cred0 + 60.0, "Factor 1 small draw pays +60 credits")
	_check(cs.RUN["eventQueue"].size() == 1 and cs.RUN["eventQueue"][0]["state"]["tier"] == "small",
		"Factor 1 small draw enqueues chain_factor_2 with tier=small")
	_step_stop(cs, 1, "battle")
	var n2 := _step_stop(cs, 2, "event")
	cs.eventScreen(n2)
	_check(cs.cur_event["id"] == "chain_factor_2", "Factor 2 surfaces after 2 stops")
	_check(cs.eventOptCost(cs.cur_event["o"][0]) == 75.0, "Factor 2 small-draw repayment resolves to 75")
	var before_pay := float(cs.RUN["credits"])
	var inv0: int = cs.RUN["inventory"].size()
	cs.ACT_eventChoice("0") # pay
	_check(float(cs.RUN["credits"]) == before_pay - 75.0 and cs.RUN["inventory"].size() == inv0 + 1,
		"Factor 2 small-draw pay deducts 75 and grants 1 refit")

	# Branch B: Large note (120 now -> 150 repayment OR blockade fight -> win -> chain_factor_3)
	var cl := _fresh_campaign("voidsworn", "vex", 16532)
	var lcred0 := float(cl.RUN["credits"])
	var ln0 := _prep_event_node(cl, 0, "chain_factor_1")
	cl.eventScreen(ln0)
	cl.ACT_eventChoice("0") # large
	_check(float(cl.RUN["credits"]) == lcred0 + 120.0, "Factor 1 large draw pays +120 credits")
	_step_stop(cl, 1, "battle")
	var ln2 := _step_stop(cl, 2, "event")
	cl.eventScreen(ln2)
	_check(cl.eventOptCost(cl.cur_event["o"][0]) == 150.0, "Factor 2 large-draw repayment resolves to 150")

	# Run the blockade: retreat must NOT enqueue chain_factor_3; winning MUST enqueue chain_factor_3
	cl.ACT_eventChoice("2") # run blockade
	_check(cl.page["kind"] == "battle" and cl.page["data"]["cfg"]["fac"] == "hegemony"
		and cl.page["data"]["cfg"]["eventRelic"] == true,
		"Factor 2 blockade starts elite hegemony battle")
	cl.finishBattle("retreat")
	_check(cl.RUN["eventQueue"].is_empty(), "Retreating from Factor 2 blockade does not enqueue chain_factor_3")
	# Re-enter node (issue 1628 resume) and win
	cl.RUN["pos"] = ln2["id"]; cl.RUN["curNode"] = ln2["id"]
	cl.eventScreen(ln2)
	_check(cl.page["kind"] == "battle", "Re-entering Factor 2 node resumes blockade battle directly")
	cl.ACT_battle("win")
	_check(cl.RUN["eventQueue"].size() == 1 and cl.RUN["eventQueue"][0]["evId"] == "chain_factor_3"
		and int(cl.RUN["eventQueue"][0]["afterStops"]) == 1,
		"Winning Factor 2 blockade enqueues chain_factor_3 with afterStops=1")

	# Advance 1 stop -> chain_factor_3 surfaces -> test both broker and clear
	var ln3 := _step_stop(cl, 3, "event")
	cl.eventScreen(ln3)
	_check(cl.cur_event["id"] == "chain_factor_3", "Factor 3 surfaces 1 stop after winning blockade")
	var f3_cred0 := float(cl.RUN["credits"])
	var f3_inv0: int = cl.RUN["inventory"].size()
	cl.ACT_eventChoice("0") # broker
	_check(float(cl.RUN["credits"]) == f3_cred0 + 35.0 and cl.RUN["inventory"].size() == f3_inv0 + 1,
		"Factor 3 broker deal grants +35 credits and +1 refit")

	# Test Factor 2 salvage payoff branch (needs 1 relic)
	var cr := _fresh_campaign("voidsworn", "vex", 16533)
	cr.addRelic("compass")
	var nr := _prep_event_node(cr, 2, "chain_factor_2")
	cr.eventScreen(nr)
	cr.ACT_eventChoice("1") # salvage
	_check(cr.RUN["relics"].is_empty(), "Factor 2 salvage payoff spends 1 relic")


func _test_chain_3_chart() -> void:
	# Buy path -> 1 stop -> push (elite fight with +80 winCred) & skim (+65, +15 XP)
	var c := _fresh_campaign("voidsworn", "vex", 16541)
	var cred0 := float(c.RUN["credits"])
	var n0 := _prep_event_node(c, 0, "chain_chart_1")
	c.eventScreen(n0)
	c.ACT_eventChoice("0") # buy (-40)
	_check(float(c.RUN["credits"]) == cred0 - 40.0 and c.RUN["eventQueue"].size() == 1
		and c.RUN["eventQueue"][0]["evId"] == "chain_chart_2",
		"Chart 1 buy deducts 40 and enqueues chain_chart_2")
	var n1 := _step_stop(c, 1, "event")
	c.eventScreen(n1)
	_check(c.cur_event["id"] == "chain_chart_2", "Chart 2 surfaces after 1 stop")
	c.ACT_eventChoice("0") # push through patrol
	_check(c.page["kind"] == "battle" and float(c.page["data"]["cfg"].get("winCred", 0.0)) == 80.0,
		"Chart 2 push starts elite fight with winCred=80")
	c.ACT_battle("win")
	var extra_txt := str(c.RUN["reward"]["victory"].get("extra", ""))
	_check(extra_txt.contains("+80"), "Chart 2 victory pays +80 vault spoils bonus")

	# Take at gunpoint + skim branch (with Chorus biomass adaptation)
	var ch := _fresh_campaign("chorus", "matriarch", 16542)
	var bio0 := float(ch.RUN["bio"])
	var clk0 := ch.nemClockGet()
	var cn0 := _prep_event_node(ch, 0, "chain_chart_1")
	ch.eventScreen(cn0)
	ch.ACT_eventChoice("1") # take at gunpoint
	_check(ch.nemClockGet() >= clk0 + 1.0 and ch.RUN["eventQueue"].size() == 1,
		"Chart 1 gunpoint advances hunter clock and queues chain_chart_2")
	var cn1 := _step_stop(ch, 1, "event")
	ch.eventScreen(cn1)
	_check(ch.cur_event["id"] == "chain_chart_2", "Chorus surfaces chain_chart_2 after 1 stop")
	var xp0 := float(ch.RUN["fleet"][0]["cap"]["xp"])
	ch.ACT_eventChoice("1") # skim
	_check(float(ch.RUN["bio"]) == bio0 + 65.0 and float(ch.RUN["credits"]) == 0.0
		and float(ch.RUN["fleet"][0]["cap"]["xp"]) == xp0 + 15.0,
		"Chorus Chart 2 skim pays +65 biomass (0 credits) and +15 XP")


func _test_chain_4_vault() -> void:
	# Silenced picket path vs alert picket path
	var silent_cfg := {}
	var alert_cfg := {}
	for silenced in [true, false]:
		var c := _fresh_campaign("voidsworn", "vex", 16550)
		var n0 := _prep_event_node(c, 0, "chain_vault_1")
		c.eventScreen(n0)
		c.ACT_eventChoice("0") # lock vector
		_check(c.RUN["eventQueue"].size() == 1 and c.RUN["eventQueue"][0]["evId"] == "chain_vault_2",
			"Vault 1 lock enqueues chain_vault_2")
		var n1 := _step_stop(c, 1, "event")
		c.eventScreen(n1)
		_check(c.cur_event["id"] == "chain_vault_2", "Vault 2 surfaces 1 stop after Vault 1")
		var hp_before := 0.0
		for sh in c.RUN["fleet"]:
			hp_before += float(sh["hp"])
		c.ACT_eventChoice("0" if silenced else "1")
		var hp_after := 0.0
		for sh in c.RUN["fleet"]:
			hp_after += float(sh["hp"])
		if silenced:
			_check(hp_after < hp_before, "Vault 2 silence deals 8% damage to one ship")
		else:
			_check(hp_after == hp_before, "Vault 2 run dark deals 0 hull damage")
		var n2 := _step_stop(c, 2, "event")
		c.eventScreen(n2)
		_check(c.cur_event["id"] == "chain_vault_3", "Vault 3 surfaces 1 stop after Vault 2")
		var inv0: int = c.RUN["inventory"].size()
		c.ACT_eventChoice("0") # clear Eclipse guard
		var cfg: Dictionary = c.page["data"]["cfg"].duplicate(true)
		if silenced:
			silent_cfg = cfg
		else:
			alert_cfg = cfg
		c.ACT_battle("win")
		_check(c.RUN["inventory"].size() == inv0 + 1, "Vault 3 win grants +1 refit bonus")
		_check(not c.W.get("relicChoice", []).is_empty(), "Vault 3 win opens salvage choice")

	_check(float(silent_cfg.get("budgetMult", 1.0)) < float(alert_cfg.get("budgetMult", 1.0))
		and bool(silent_cfg.get("vaultSilenced", false)) and not bool(alert_cfg.get("vaultSilenced", false)),
		"Vault 3 silenced picket produces weaker budgetMult than alert picket")

	# Verify real Rules.startBattle produces higher total enemy CP on alert vs silenced for same seed
	var r := RulesScript.new()
	r.load_tables("res://rules/data/tables.json")
	var cp_by_mode := {}
	for pair in [["silenced", silent_cfg], ["alert", alert_cfg]]:
		r.RUN = {"fac": "voidsworn", "admiral": "vex", "sector": 2, "fleet": [
			{"uid": "p1", "tpl": "penitent", "name": "Flag", "mk": 1, "mods": [], "hp": 135, "cap": {"name": "A", "full_name": "A", "rank": 0, "xp": 0, "perks": []}},
			{"uid": "p2", "tpl": "harrow", "name": "Escort", "mk": 1, "mods": [], "hp": 85, "cap": {"name": "B", "full_name": "B", "rank": 0, "xp": 0, "perks": []}},
		], "relics": [], "boons": [], "heat": [], "flags": {}}
		var bcfg: Dictionary = pair[1].duplicate(true)
		bcfg["seed"] = 4242
		r.startBattle(bcfg)
		var ecp := 0.0
		for u in r.B["units"]:
			if u["side"] == "enemy" and not r.jt(u.get("isSq")):
				ecp += float(r.HULLS[u["tpl"]].get("cp", 1))
		cp_by_mode[pair[0]] = ecp
	_check(float(cp_by_mode["alert"]) > float(cp_by_mode["silenced"]),
		"Real rules battle spawns stronger alert Eclipse vault guard (alert=%.0f CP > silenced=%.0f CP)" % [
			float(cp_by_mode["alert"]), float(cp_by_mode["silenced"])])


func _test_legacy_save_compat() -> void:
	var c := _fresh_campaign("voidsworn", "vex", 16560)
	c.saveRun()
	var raw_str := c.save_text()
	var parsed: Dictionary = JSON.parse_string(raw_str)
	_check(parsed.get("run") is Dictionary, "Save text contains run dictionary")
	(parsed["run"] as Dictionary).erase("eventQueue")
	var legacy_str := JSON.stringify(parsed)
	var c_old := CampaignScript.new()
	c_old.load_tables()
	c_old.persist_on = false
	c_old.fixed_clock = true
	c_old.load_save_text(legacy_str)
	_check(c_old.SAVED_RUN != null and c_old.SAVED_RUN.get("eventQueue") is Array
		and (c_old.SAVED_RUN["eventQueue"] as Array).is_empty(),
		"Legacy save missing eventQueue loads cleanly defaulting to []")
	c_old.ACT_continueRun()
	_check(c_old.RUN != null and c_old.RUN.get("eventQueue") is Array and (c_old.RUN["eventQueue"] as Array).is_empty(),
		"Continued legacy save runs cleanly with empty eventQueue")


func _all_text(node: Node) -> String:
	var parts := PackedStringArray()
	for ch in node.find_children("*", "Label", true, false):
		if (ch as Control).is_visible_in_tree():
			parts.append(str((ch as Label).text))
	return "\n".join(parts)


func _test_ui_modal_chips_and_prose() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	var host := Node.new()
	root.add_child(host)
	var ui := UI.new()
	ui.use_3d_map = false
	host.add_child(ui)

	for pair in [["voidsworn", "vex"], ["chorus", "matriarch"]]:
		var fac: String = pair[0]
		var adm: String = pair[1]
		var c := _fresh_campaign(fac, adm, 16570)
		c.RUN["flags"]["chain_factor_1"] = "small"
		c.RUN["flags"]["chain_vault_2"] = "silence"
		ui.bind(c)
		ui.teaching.disabled = true
		ui.map3d.intel = preload("res://ui/campaign/map_intel.gd").new(c)

		for ev_id in ALL_CHAIN_IDS:
			var base: Dictionary = c._event_by_id(ev_id)
			_check(base != null and not base.is_empty(), "Table contains event " + ev_id)
			var ev := c._event_for_faction(base)
			for o in ev["o"]:
				var sub := str(o.get("s", ""))
				_check(not _has_digit(sub) and not sub.contains("%"),
					"%s/%s/%s sublabel has zero duplicated numbers: '%s'" % [fac, ev_id, str(o.get("k", "")), sub])
				_check(not sub.contains(";") and not sub.contains("\u2014") and not sub.contains("\u2013"),
					"%s/%s/%s sublabel has zero semicolons or em/en dashes" % [fac, ev_id, str(o.get("k", ""))])
			c.show_event(ev)
			await process_frame
			await process_frame
			var txt := _all_text(ui.modal_box)
			_check(not txt.contains("\u2014") and not txt.contains("\u2013") and not txt.contains(";"),
				"%s/%s rendered modal has zero em/en dashes or semicolons" % [fac, ev_id])
			if fac == "chorus":
				var low := txt.to_lower()
				_check(not low.contains("brood") and not low.contains("swarm") and not low.contains("credits"),
					"Chorus %s modal avoids brood/swarm/credits" % ev_id)
			if ev_id == "chain_tender_1":
				_check(txt.contains("FOLLOW-UP: 2 STOPS"), "%s chain_tender_1 renders FOLLOW-UP: 2 STOPS chip" % fac)
			elif ev_id == "chain_factor_2":
				var want_cost := "-75 BIOMASS" if fac == "chorus" else "-75 CREDITS"
				_check(txt.contains(want_cost) and txt.contains("WIN FOLLOW-UP: 1 STOP"),
					"%s chain_factor_2 renders dynamic %s and WIN FOLLOW-UP: 1 STOP chips" % [fac, want_cost])
			elif ev_id == "chain_chart_2":
				var want_win := "WIN: SALVAGE +80 BIOMASS" if fac == "chorus" else "WIN: SALVAGE +80 CREDITS"
				_check(txt.contains(want_win), "%s chain_chart_2 renders %s chip" % [fac, want_win])
			elif ev_id == "chain_vault_3":
				_check(txt.contains("BOSS-GRADE BATTLE") and txt.contains("GUARD WEAKENED") and txt.contains("WIN: SALVAGE + REFIT"),
					"%s chain_vault_3 renders BOSS-GRADE BATTLE, GUARD WEAKENED, and WIN: SALVAGE + REFIT chips" % fac)

	host.queue_free()
	await process_frame


func _run() -> void:
	_test_chain_1_tender_and_save_reload()
	_test_chain_2_factor()
	_test_chain_3_chart()
	_test_chain_4_vault()
	_test_legacy_save_compat()
	await _test_ui_modal_chips_and_prose()
	print("EVENT_CHAINS_1652 %s: %d checks, %d failures" % [
		"PASS" if failures == 0 else "FAIL", checks, failures])
	quit(1 if failures > 0 else 0)
