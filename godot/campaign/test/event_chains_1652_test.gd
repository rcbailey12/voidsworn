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


func _fresh_campaign(fac := "sunward", admiral := "vex", seed := 1652) -> CampaignScript:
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
	n.erase("hunterEvent")
	n.erase("hunterCleared")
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
	n.erase("hunterEvent")
	n.erase("hunterCleared")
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
	var c := _fresh_campaign("sunward", "vex", 16521)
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
		var cb := _fresh_campaign("sunward", "vex", 16522 + int(branch[0]))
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

	# Strip branch on chain_tender_1: immediate relic + hunterClock +1, no queue entry
	var cs := _fresh_campaign("sunward", "vex", 16529)
	var ns := _prep_event_node(cs, 0, "chain_tender_1")
	cs.eventScreen(ns)
	var clk0 := cs.hunterClockGet()
	var r0: int = cs.RUN["relics"].size()
	cs.ACT_eventChoice("1")
	_check(cs.RUN["relics"].size() == r0 + 1 and cs.hunterClockGet() >= clk0 + 1.0 and cs.RUN["eventQueue"].is_empty(),
		"Chain 1A strip grants relic, advances hunter clock, and ends chain")


func _test_chain_2_factor() -> void:
	# Branch A: Small note (60 now -> 75 repayment + refit)
	var cs := _fresh_campaign("sunward", "vex", 16531)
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
	var cl := _fresh_campaign("sunward", "vex", 16532)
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
	_check(cl.page["kind"] == "battle" and cl.page["data"]["cfg"]["fac"] == "meridian"
		and cl.page["data"]["cfg"]["eventRelic"] == true,
		"Factor 2 blockade starts elite hegemony battle")
	cl.finishBattle("retreat")
	_check(not cl.RUN["eventQueue"].any(func(q): return q is Dictionary and str(q.get("evId", "")) == "chain_factor_3")
		and cl.RUN["eventQueue"].size() == 1 and str(cl.RUN["eventQueue"][0].get("evId", "")) == "chain_factor_2",
		"Retreating from Factor 2 blockade does not enqueue chain_factor_3 and re-queues chain_factor_2")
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
	var cr := _fresh_campaign("sunward", "vex", 16533)
	cr.addRelic("compass")
	var nr := _prep_event_node(cr, 2, "chain_factor_2")
	cr.eventScreen(nr)
	cr.ACT_eventChoice("1") # salvage
	_check(cr.RUN["relics"].is_empty(), "Factor 2 salvage payoff spends 1 relic")


func _test_chain_3_chart() -> void:
	# Buy path -> 1 stop -> push (elite fight with +80 winCred) & skim (+65, +15 XP)
	var c := _fresh_campaign("sunward", "vex", 16541)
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
	var clk0 := ch.hunterClockGet()
	var cn0 := _prep_event_node(ch, 0, "chain_chart_1")
	ch.eventScreen(cn0)
	ch.ACT_eventChoice("1") # take at gunpoint
	_check(ch.hunterClockGet() >= clk0 + 1.0 and ch.RUN["eventQueue"].size() == 1,
		"Chart 1 gunpoint advances hunter clock and queues chain_chart_2")
	var cn1 := _step_stop(ch, 1, "event")
	ch.eventScreen(cn1)
	_check(ch.cur_event["id"] == "chain_chart_2", "Chorus surfaces chain_chart_2 after 1 stop")
	var xp0 := float(ch.RUN["fleet"][0]["cap"]["xp"])
	ch.ACT_eventChoice("1") # skim
	_check(float(ch.RUN["bio"]) == bio0 + 65.0 and float(ch.RUN["credits"]) == 0.0
		and float(ch.RUN["fleet"][0]["cap"]["xp"]) == xp0 + 15.0,
		"Chorus Chart 2 skim pays +65 biomass (0 credits) and +15 XP")


func _finish_rewards(c) -> void:
	var guard := 0
	while c.RUN != null and (c.RUN.get("reward") != null or (c.modal_d is Dictionary and c.modal_d.get("kind") in ["victory", "salvage", "boon", "mod", "relic", "promotions"])) and guard < 20:
		guard += 1
		var acts: Array = c.screen_acts()
		var picked := false
		for pref in ["takeSalvage", "rewardNext", "takeBoon", "takeMod", "takeRelic", "takePerk", "closeModal"]:
			for a in acts:
				if a[0] == pref and int(a[2]) == 1:
					c.act(str(a[0]), str(a[1]))
					picked = true
					break
			if picked:
				break
		if not picked:
			break


func _test_chain_4_vault() -> void:
	# Silenced picket path vs alert picket path
	var silent_cfg := {}
	var alert_cfg := {}
	for silenced in [true, false]:
		var c := _fresh_campaign("sunward", "vex", 16550)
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
		var sec0: int = int(c.RUN["sector"])
		var bosses0: int = int(c.RUN["stats"]["bosses"])
		c.ACT_eventChoice("0") # clear Eclipse guard
		var cfg: Dictionary = c.page["data"]["cfg"].duplicate(true)
		if silenced:
			silent_cfg = cfg
		else:
			alert_cfg = cfg
		c.ACT_battle("win")
		_check(c.RUN["inventory"].size() == inv0 + 1, "Vault 3 win grants +1 refit bonus")
		_check(not c.W.get("relicChoice", []).is_empty(), "Vault 3 win opens salvage choice")
		_finish_rewards(c)
		_check(int(c.RUN["sector"]) == sec0 and int(c.RUN["stats"]["bosses"]) == bosses0,
			"Vault 3 victory (silenced=%s) pays rewards without sector transition or boss-kill increment" % str(silenced))

	_check(float(silent_cfg.get("budgetMult", 1.0)) < float(alert_cfg.get("budgetMult", 1.0))
		and bool(silent_cfg.get("vaultSilenced", false)) and not bool(alert_cfg.get("vaultSilenced", false)),
		"Vault 3 silenced picket produces weaker budgetMult than alert picket")

	# Verify real Rules.startBattle generates boss-grade Eclipse flagship composition (d_totality)
	# and higher total enemy CP on alert vs silenced for the same seed.
	var r := RulesScript.new()
	r.load_tables("res://rules/data/tables.json")
	var eclipse_boss_tpl := str(r.FACTIONS["eclipse"]["boss"])
	var cp_by_mode := {}
	for pair in [["silenced", silent_cfg], ["alert", alert_cfg]]:
		r.RUN = {"fac": "sunward", "admiral": "vex", "sector": 2, "fleet": [
			{"uid": "p1", "tpl": "penitent", "name": "Flag", "mk": 1, "mods": [], "hp": 135, "cap": {"name": "A", "full_name": "A", "rank": 0, "xp": 0, "perks": []}},
			{"uid": "p2", "tpl": "harrow", "name": "Escort", "mk": 1, "mods": [], "hp": 85, "cap": {"name": "B", "full_name": "B", "rank": 0, "xp": 0, "perks": []}},
		], "relics": [], "boons": [], "heat": [], "flags": {}}
		var bcfg: Dictionary = pair[1].duplicate(true)
		bcfg["seed"] = 4242
		r.startBattle(bcfg)
		var ecp := 0.0
		var has_boss := false
		var boss_double_elite := false
		for u in r.B["units"]:
			if u["side"] == "enemy" and not r.jt(u.get("isSq")):
				ecp += float(r.HULLS[u["tpl"]].get("cp", 1))
				if str(u["tpl"]) == eclipse_boss_tpl and r.jt(u.get("boss")):
					has_boss = true
					if r.jt(u.get("elite")):
						boss_double_elite = true
		_check(has_boss, "Vault %s guard spawns Eclipse boss hull '%s' in real Rules.startBattle" % [pair[0], eclipse_boss_tpl])
		_check(not boss_double_elite, "Vault %s boss hull does not double-dip elite scaling" % pair[0])
		cp_by_mode[pair[0]] = ecp
	_check(float(cp_by_mode["alert"]) > float(cp_by_mode["silenced"]),
		"Real rules battle spawns stronger alert Eclipse vault guard (alert=%.0f CP > silenced=%.0f CP)" % [
			float(cp_by_mode["alert"]), float(cp_by_mode["silenced"])])


func _test_due_followup_on_non_event_stops() -> void:
	# 1. Due 1-stop follow-up fires immediately on a BATTLE node, then opens the underlying battle cleanly.
	var cb := _fresh_campaign("sunward", "vex", 16581)
	cb.RUN["credits"] = 200.0
	var b0: Dictionary = cb.RUN["map"]["cols"][0][0]
	b0["type"] = "event"
	b0["evId"] = "chain_chart_1"
	cb.ACT_enterNode(b0["id"])
	_check(cb.cur_event != null and cb.cur_event["id"] == "chain_chart_1", "Battle-stop test: Chart 1 opens on col 0")
	cb.ACT_eventChoice("0") # buy chart -> queues chain_chart_2 afterStops=1
	cb.act("closeModal")
	var b1_id := str(cb.availableNodes()[0])
	var b1: Dictionary = cb.findNode(b1_id)
	b1["type"] = "battle"
	cb.ACT_enterNode(b1_id)
	_check(cb.cur_event != null and cb.cur_event["id"] == "chain_chart_2" and cb.modal_d["kind"] == "event",
		"1-stop follow-up (chain_chart_2) fires immediately on a battle node when due")
	_check(not cb.jt(b1.get("done")) and b1.get("queuedEv") is Dictionary,
		"Underlying battle node stays undone while queued follow-up is open")
	cb.ACT_eventChoice("1") # skim (non-combat)
	_check(cb.modal_d is Dictionary and cb.modal_d["kind"] == "event_result" and cb.jt(cb.modal_d["data"].get("resumeStop")),
		"Non-combat follow-up on battle node shows event_result with resumeStop=true")
	_check(not cb.jt(b1.get("done")), "Underlying battle node remains undone until played")
	cb.act("closeModal")
	_check(cb.page["kind"] == "battle" and cb.page["data"]["cfg"]["kind"] == "battle" and cb.page["data"]["cfg"]["node"] == b1_id,
		"Closing follow-up event_result launches the underlying battle node cleanly")
	cb.ACT_battle("win")
	_finish_rewards(cb)
	_check(cb.jt(b1.get("done")), "Underlying battle node completes cleanly after battle win")

	# 2. Due follow-up on a SHIPYARD node: mid-follow-up save/reload, mid-event_result save/reload,
	#    and combat follow-up (Vault 3) on a second SHIPYARD node with retreat + win + yard preservation.
	var cs := _fresh_campaign("sunward", "vex", 16582)
	var s0: Dictionary = cs.RUN["map"]["cols"][0][0]
	s0["type"] = "event"
	s0["evId"] = "chain_vault_1"
	cs.ACT_enterNode(s0["id"])
	cs.ACT_eventChoice("0") # lock vector -> queues chain_vault_2 afterStops=1
	cs.act("closeModal")
	var s1_id := str(cs.availableNodes()[0])
	var s1: Dictionary = cs.findNode(s1_id)
	s1["type"] = "shipyard"
	cs.ACT_enterNode(s1_id)
	_check(cs.cur_event != null and cs.cur_event["id"] == "chain_vault_2",
		"1-stop follow-up (chain_vault_2) fires immediately on a shipyard node when due")

	# Save & reload WHILE follow-up event is open on the shipyard node
	var save_mid_ev := cs.save_text()
	var cs_re1 := CampaignScript.new()
	cs_re1.load_tables()
	cs_re1.persist_on = false
	cs_re1.fixed_clock = true
	cs_re1.load_save_text(save_mid_ev)
	cs_re1.ACT_continueRun()
	_check(cs_re1.cur_event != null and cs_re1.cur_event["id"] == "chain_vault_2" and cs_re1.modal_d["kind"] == "event",
		"Save/reload while follow-up is open on a shipyard reopens the exact follow-up card")
	cs_re1.ACT_eventChoice("0") # silence picket -> queues chain_vault_3 afterStops=1
	_check(cs_re1.modal_d["kind"] == "event_result" and cs_re1.jt(cs_re1.findNode(s1_id).get("queuedPendingStop")),
		"Resolving follow-up on shipyard sets queuedPendingStop before yard opens")

	# Save & reload WHILE event_result is open (before closeModal opens the shipyard)
	var save_mid_res := cs_re1.save_text()
	var cs_re2 := CampaignScript.new()
	cs_re2.load_tables()
	cs_re2.persist_on = false
	cs_re2.fixed_clock = true
	cs_re2.load_save_text(save_mid_res)
	cs_re2.ACT_continueRun()
	_check(cs_re2.page["kind"] == "shipyard" and not cs_re2.jt(cs_re2.findNode(s1_id).get("done")),
		"Save/reload during follow-up event_result resumes directly into the underlying shipyard stop")
	cs_re2.act("leaveYard")
	_check(cs_re2.jt(cs_re2.findNode(s1_id).get("done")), "Leaving shipyard marks s1 done")

	# Next stop (col 2) is ALSO a shipyard, and chain_vault_3 (combat follow-up!) is due right here.
	var s2_id := str(cs_re2.availableNodes()[0])
	var s2: Dictionary = cs_re2.findNode(s2_id)
	s2["type"] = "shipyard"
	cs_re2.ACT_enterNode(s2_id)
	_check(cs_re2.cur_event != null and cs_re2.cur_event["id"] == "chain_vault_3",
		"Combat follow-up (chain_vault_3) fires immediately on a shipyard stop 1 stop later")
	var inv_before: int = cs_re2.RUN["inventory"].size()
	var sec_before: int = int(cs_re2.RUN["sector"])
	cs_re2.ACT_eventChoice("0") # fight Eclipse vault guard
	_check(cs_re2.page["kind"] == "battle" and cs_re2.jt(cs_re2.page["data"]["cfg"].get("queuedFollowup"))
		and str(cs_re2.page["data"]["cfg"].get("fightGrade", "")) == "boss"
		and str(cs_re2.page["data"]["cfg"].get("kind", "")) == "elite",
		"Combat follow-up on shipyard starts boss-grade Vault battle with queuedFollowup=true and kind=elite")
	var stub_has_boss := false
	for u in cs_re2.B["units"]:
		if u["side"] == "enemy" and str(u["tpl"]) == str(cs_re2.FACTIONS["eclipse"]["boss"]):
			stub_has_boss = true
	_check(stub_has_boss, "Campaign stub Vault battle spawns Eclipse boss hull")
	# Retreat and re-enter: must return straight to the Vault fight (cannot dodge)
	cs_re2.finishBattle("retreat")
	_check(not cs_re2.jt(cs_re2.findNode(s2_id).get("done")), "Retreating from queued follow-up fight keeps node undone")
	cs_re2.ACT_enterNode(s2_id)
	_check(cs_re2.page["kind"] == "battle" and cs_re2.jt(cs_re2.page["data"]["cfg"].get("queuedFollowup")),
		"Re-entering node after retreating from queued follow-up fight resumes that fight")
	cs_re2.ACT_battle("win")
	_check(cs_re2.RUN["inventory"].size() == inv_before + 1,
		"Winning queued Vault battle grants +1 Vault refit bonus immediately")
	_finish_rewards(cs_re2)
	_check(cs_re2.RUN["inventory"].size() >= inv_before + 1 and int(cs_re2.RUN["sector"]) == sec_before
		and int(cs_re2.RUN["stats"]["bosses"]) == 0,
		"Queued Vault battle victory finishes rewards without sector advance or boss-kill increment")
	_check(cs_re2.page["kind"] == "shipyard" and not cs_re2.jt(cs_re2.findNode(s2_id).get("done")),
		"After queued combat follow-up rewards finish, the underlying shipyard opens cleanly")
	cs_re2.act("leaveYard")
	_check(cs_re2.jt(cs_re2.findNode(s2_id).get("done")), "Underlying shipyard completes after leaveYard")

	# 3. Due 1-stop follow-up on a BOSS node fires BEFORE the sector boss, then opens the boss battle.
	var cboss := _fresh_campaign("sunward", "vex", 16583)
	var cols: Array = cboss.RUN["map"]["cols"]
	var penult: Dictionary = cols[cols.size() - 2][0]
	var boss_n: Dictionary = cols[cols.size() - 1][0]
	penult["done"] = true
	cboss.RUN["pos"] = penult["id"]
	cboss.RUN["curNode"] = null
	cboss._queue_event({"evId": "chain_tender_2", "afterStops": 1})
	cboss.ACT_enterNode(boss_n["id"])
	_check(cboss.cur_event != null and cboss.cur_event["id"] == "chain_tender_2",
		"Due 1-stop follow-up fires before a sector boss stop instead of slipping")
	cboss.ACT_eventChoice("0") # collect refit
	cboss.act("closeModal")
	_check(cboss.page["kind"] == "battle" and cboss.page["data"]["cfg"]["kind"] == "boss"
		and cboss.page["data"]["cfg"]["node"] == boss_n["id"],
		"Closing pre-boss follow-up launches the sector boss battle cleanly")


func _test_retreat_followup_sibling_node() -> void:
	# Codex Run 2 blocker regression: retreating from a queued follow-up fight, saving/reloading,
	# and picking a SIBLING outgoing node must fire the unresolved follow-up immediately on the sibling
	# (never stranding it on the abandoned node or letting the player dodge mandatory encounters).
	var c := _fresh_campaign("sunward", "vex", 16590)
	var col0_nodes: Array = c.RUN["map"]["cols"][0]
	var col1_nodes: Array = c.RUN["map"]["cols"][1]
	# Ensure col 0 node 0 is done and connects to at least 2 distinct sibling nodes in col 1.
	var from_n: Dictionary = col0_nodes[0]
	from_n["done"] = true
	c.RUN["pos"] = from_n["id"]
	c.RUN["curNode"] = null
	var sib_a: Dictionary = col1_nodes[0]
	var sib_b: Dictionary = col1_nodes[1] if col1_nodes.size() > 1 else {}
	_check(not sib_b.is_empty() and str(sib_a["id"]) != str(sib_b["id"]),
		"Test map has 2 distinct sibling nodes in col 1")
	if sib_b.is_empty():
		return
	var has_edge_a := false
	var has_edge_b := false
	for e in c.RUN["map"]["edges"]:
		if e[0] == from_n["id"] and e[1] == sib_a["id"]: has_edge_a = true
		if e[0] == from_n["id"] and e[1] == sib_b["id"]: has_edge_b = true
	if not has_edge_a: c.RUN["map"]["edges"].append([from_n["id"], sib_a["id"]])
	if not has_edge_b: c.RUN["map"]["edges"].append([from_n["id"], sib_b["id"]])
	sib_a["type"] = "battle"
	sib_b["type"] = "shipyard"

	# A. Mandatory Factor collection fight on non-event stop sib_a -> retreat -> save/reload -> pick sibling sib_b.
	c.RUN["flags"]["chain_factor_1"] = "small"
	c.RUN["credits"] = 0.0
	c._queue_event({"evId": "chain_factor_2", "afterStops": 1, "state": {"tier": "small"}})
	c.ACT_enterNode(sib_a["id"])
	_check(c.cur_event != null and c.cur_event["id"] == "chain_factor_2",
		"Factor collection follow-up fires on non-event node sib_a")
	c.ACT_eventChoice("2") # refuse payment (run blockade) -> mandatory Directorate collection fight
	_check(c.page["kind"] == "battle" and c.jt(c.page["data"]["cfg"].get("queuedFollowup"))
		and str(c.page["data"]["cfg"].get("fac", "")) == "meridian",
		"Refusing Factor collection launches mandatory Directorate fight on sib_a")
	c.finishBattle("retreat")
	_check(str(c.RUN.get("pos", "")) == str(from_n["id"]) and c.RUN.get("curNode") == null,
		"Retreating from Factor follow-up returns fleet to from_n")
	_check(c.findNode(sib_a["id"]).get("queuedEv") == null and not c.jt(c.findNode(sib_a["id"]).get("done")),
		"Abandoned node sib_a has queuedEv cleared and stays undone")
	var q_after: Array = c.RUN.get("eventQueue", [])
	_check(q_after.size() >= 1 and str(q_after[0].get("evId", "")) == "chain_factor_2"
		and int(q_after[0].get("afterStops", -1)) == 0 and str(q_after[0].get("evFight", "")) != "",
		"Unresolved mandatory Factor fight is re-queued at front of RUN.eventQueue with afterStops=0 and evFight")

	# Save & reload before picking sibling node sib_b
	var save_retreat := c.save_text()
	var c_rel := CampaignScript.new()
	c_rel.load_tables()
	c_rel.persist_on = false
	c_rel.fixed_clock = true
	c_rel.load_save_text(save_retreat)
	c_rel.ACT_continueRun()
	_check(c_rel.findNode(sib_a["id"]).get("queuedEv") == null
		and c_rel.RUN["eventQueue"].size() >= 1 and str(c_rel.RUN["eventQueue"][0].get("evId", "")) == "chain_factor_2"
		and str(c_rel.RUN["eventQueue"][0].get("evFight", "")) != "",
		"Save/reload preserves re-queued mandatory Factor fight at front of RUN.eventQueue")

	# Enter SIBLING node sib_b (NOT sib_a!)
	c_rel.ACT_enterNode(sib_b["id"])
	_check(c_rel.page["kind"] == "battle" and c_rel.jt(c_rel.page["data"]["cfg"].get("queuedFollowup"))
		and str(c_rel.page["data"]["cfg"].get("fac", "")) == "meridian"
		and str(c_rel.page["data"]["cfg"].get("node", "")) == str(sib_b["id"]),
		"Picking sibling stop sib_b fires the unresolved mandatory Factor fight immediately")
	c_rel.ACT_battle("win")
	_finish_rewards(c_rel)
	var has_factor_3 := false
	for qe in c_rel.RUN.get("eventQueue", []):
		if qe is Dictionary and str(qe.get("evId", "")) == "chain_factor_3":
			has_factor_3 = true
	_check(has_factor_3, "Winning re-queued Factor fight on sibling stop queues chain_factor_3")
	_check(c_rel.page["kind"] == "shipyard" and not c_rel.jt(c_rel.findNode(sib_b["id"]).get("done")),
		"After winning re-queued Factor fight, sibling stop sib_b opens its underlying shipyard")
	c_rel.act("leaveYard")
	_check(c_rel.jt(c_rel.findNode(sib_b["id"]).get("done")), "Leaving sibling shipyard marks sib_b done")

	# B. Queued follow-up fight on a pure EVENT node -> retreat -> save/reload -> pick SIBLING EVENT node.
	var ce := _fresh_campaign("sunward", "vex", 16591)
	var e_from: Dictionary = ce.RUN["map"]["cols"][0][0]
	var ev_a: Dictionary = ce.RUN["map"]["cols"][1][0]
	var ev_b: Dictionary = ce.RUN["map"]["cols"][1][1]
	e_from["done"] = true
	ce.RUN["pos"] = e_from["id"]
	ce.RUN["curNode"] = null
	var ea_ok := false
	var eb_ok := false
	for e in ce.RUN["map"]["edges"]:
		if e[0] == e_from["id"] and e[1] == ev_a["id"]: ea_ok = true
		if e[0] == e_from["id"] and e[1] == ev_b["id"]: eb_ok = true
	if not ea_ok: ce.RUN["map"]["edges"].append([e_from["id"], ev_a["id"]])
	if not eb_ok: ce.RUN["map"]["edges"].append([e_from["id"], ev_b["id"]])
	ev_a["type"] = "event"
	ev_b["type"] = "event"
	ce.RUN["flags"]["chain_vault_2"] = "silence"
	ce._queue_event({"evId": "chain_vault_3", "afterStops": 1, "state": {"silenced": true}})
	ce.ACT_enterNode(ev_a["id"])
	_check(ce.cur_event != null and ce.cur_event["id"] == "chain_vault_3",
		"Vault follow-up fires on pure event node ev_a")
	ce.ACT_eventChoice("0") # fight Eclipse vault guard
	_check(ce.page["kind"] == "battle" and str(ce.page["data"]["cfg"].get("fightGrade", "")) == "boss",
		"Vault follow-up on pure event node starts boss-grade Vault fight")
	var vault_seed = ce.page["data"]["cfg"]["seed"]
	ce.finishBattle("retreat")
	_check(ce.findNode(ev_a["id"]).get("evId") == null and ce.findNode(ev_a["id"]).get("evFight") == null,
		"Retreating from queued follow-up on pure event node ev_a clears evId and evFight from abandoned node")
	_check(ce.RUN["eventQueue"].size() >= 1 and str(ce.RUN["eventQueue"][0].get("evId", "")) == "chain_vault_3",
		"Retreating from queued follow-up on pure event node re-queues chain_vault_3 at front of RUN.eventQueue")
	var save_ev_retreat := ce.save_text()
	var ce_rel := CampaignScript.new()
	ce_rel.load_tables()
	ce_rel.persist_on = false
	ce_rel.fixed_clock = true
	ce_rel.load_save_text(save_ev_retreat)
	ce_rel.ACT_continueRun()
	var inv_b: int = ce_rel.RUN["inventory"].size()
	ce_rel.ACT_enterNode(ev_b["id"])
	_check(ce_rel.page["kind"] == "battle" and str(ce_rel.page["data"]["cfg"].get("fightGrade", "")) == "boss"
		and str(ce_rel.page["data"]["cfg"].get("node", "")) == str(ev_b["id"]),
		"Picking sibling event node ev_b after save/reload fires the unresolved Vault fight immediately")
	_check(ce_rel.page["data"]["cfg"]["seed"] == vault_seed, "Sibling retry keeps the original Vault seed")
	var retry_save := ce_rel.save_text()
	ce_rel = CampaignScript.new()
	ce_rel.load_tables()
	ce_rel.persist_on = false
	ce_rel.fixed_clock = true
	ce_rel.load_save_text(retry_save)
	ce_rel.ACT_continueRun()
	_check(ce_rel.page["kind"] == "battle" and ce_rel.page["data"]["cfg"]["node"] == ev_b["id"]
		and ce_rel.page["data"]["cfg"]["seed"] == vault_seed, "Continue on the fresh sibling keeps the exact Vault seed")
	ce_rel.ACT_battle("win")
	_finish_rewards(ce_rel)
	_check(ce_rel.jt(ce_rel.findNode(ev_b["id"]).get("done")) and ce_rel.RUN["inventory"].size() >= inv_b + 1,
		"Winning re-queued Vault fight on sibling event node ev_b grants refit and completes ev_b")

	# C. Codex Run 3 finding: visited base-event sibling A (cached Moon fight after retreat) +
	#    mandatory queued retry from sibling B -> save/reload -> returning to visited sibling A
	#    must run the mandatory retry FIRST and resume sibling A's cached base fight afterward.
	var cv := _fresh_campaign("sunward", "vex", 16592)
	var v_from: Dictionary = cv.RUN["map"]["cols"][0][0]
	var vis_a: Dictionary = cv.RUN["map"]["cols"][1][0]
	var vis_b: Dictionary = cv.RUN["map"]["cols"][1][1]
	v_from["done"] = true
	cv.RUN["pos"] = v_from["id"]
	cv.RUN["curNode"] = null
	var va_ok := false
	var vb_ok := false
	for e in cv.RUN["map"]["edges"]:
		if e[0] == v_from["id"] and e[1] == vis_a["id"]: va_ok = true
		if e[0] == v_from["id"] and e[1] == vis_b["id"]: vb_ok = true
	if not va_ok: cv.RUN["map"]["edges"].append([v_from["id"], vis_a["id"]])
	if not vb_ok: cv.RUN["map"]["edges"].append([v_from["id"], vis_b["id"]])
	vis_a["type"] = "event"
	vis_b["type"] = "event"
	vis_a["evId"] = "moon"
	cv.ACT_enterNode(vis_a["id"])
	_check(cv.cur_event != null and cv.cur_event["id"] == "moon",
		"Visited sibling A opens base Moon event")
	cv.ACT_eventChoice("0") # Chorus fight on Moon
	_check(cv.page["kind"] == "battle" and str(cv.page["data"]["cfg"].get("fac", "")) == "chorus",
		"Base Moon fight launches Chorus battle on sibling A")
	cv.finishBattle("retreat")
	_check(str(cv.findNode(vis_a["id"]).get("evId", "")) == "moon"
		and str(cv.findNode(vis_a["id"]).get("evFight", "")) == "0",
		"Retreating from base Moon fight caches evId=moon and evFight=0 on sibling A")

	# Now trigger mandatory Factor collection fight on sibling B and retreat
	cv.RUN["flags"]["chain_factor_1"] = "small"
	cv.RUN["credits"] = 0.0
	cv._queue_event({"evId": "chain_factor_2", "afterStops": 1, "state": {"tier": "small"}})
	cv.ACT_enterNode(vis_b["id"])
	_check(cv.cur_event != null and cv.cur_event["id"] == "chain_factor_2",
		"Mandatory Factor follow-up opens on sibling B")
	cv.ACT_eventChoice("2") # run blockade -> mandatory hegemony fight
	_check(cv.page["kind"] == "battle" and str(cv.page["data"]["cfg"].get("fac", "")) == "meridian",
		"Factor collection starts Directorate fight on sibling B")
	cv.finishBattle("retreat")
	_check(cv.findNode(vis_b["id"]).get("evId") == null
		and cv.RUN["eventQueue"].size() >= 1 and str(cv.RUN["eventQueue"][0].get("evId", "")) == "chain_factor_2",
		"Retreating from sibling B clears sibling B and re-queues chain_factor_2 at front")

	# Save/reload and return to previously visited sibling A
	var save_vis := cv.save_text()
	var cv_rel := CampaignScript.new()
	cv_rel.load_tables()
	cv_rel.persist_on = false
	cv_rel.fixed_clock = true
	cv_rel.load_save_text(save_vis)
	cv_rel.ACT_continueRun()
	cv_rel.ACT_enterNode(vis_a["id"])
	_check(cv_rel.page["kind"] == "battle"
		and str(cv_rel.page["data"]["cfg"].get("fac", "")) == "meridian"
		and cv_rel.jt(cv_rel.page["data"]["cfg"].get("queuedFollowup")),
		"Returning to visited base-event sibling A fires mandatory Factor retry FIRST")

	# Retreat from the Factor retry on visited sibling A: must re-queue Factor WITHOUT clobbering cached Moon fight
	cv_rel.finishBattle("retreat")
	_check(cv_rel.findNode(vis_a["id"]).get("queuedEv") == null
		and str(cv_rel.findNode(vis_a["id"]).get("evId", "")) == "moon"
		and str(cv_rel.findNode(vis_a["id"]).get("evFight", "")) == "0"
		and cv_rel.RUN["eventQueue"].size() >= 1 and str(cv_rel.RUN["eventQueue"][0].get("evId", "")) == "chain_factor_2",
		"Retreating from queued retry on visited sibling A re-queues retry without clobbering cached Moon event")

	# Re-enter visited sibling A, win Factor retry -> cached Moon Chorus fight resumes intact
	cv_rel.ACT_enterNode(vis_a["id"])
	_check(cv_rel.page["kind"] == "battle"
		and str(cv_rel.page["data"]["cfg"].get("fac", "")) == "meridian"
		and cv_rel.jt(cv_rel.page["data"]["cfg"].get("queuedFollowup")),
		"Re-entering visited sibling A still fires mandatory Factor retry first")
	cv_rel.ACT_battle("win")
	_finish_rewards(cv_rel)
	_check(cv_rel.page["kind"] == "battle"
		and str(cv_rel.page["data"]["cfg"].get("fac", "")) == "chorus"
		and not cv_rel.jt(cv_rel.page["data"]["cfg"].get("queuedFollowup"))
		and str(cv_rel.page["data"]["cfg"].get("node", "")) == str(vis_a["id"]),
		"After winning mandatory retry on visited sibling A, cached base Moon Chorus fight resumes intact")
	cv_rel.ACT_battle("win")
	_finish_rewards(cv_rel)
	_check(cv_rel.jt(cv_rel.findNode(vis_a["id"]).get("done")),
		"Winning resumed base Moon fight completes visited sibling A cleanly")


func _test_legacy_save_compat() -> void:
	var c := _fresh_campaign("sunward", "vex", 16560)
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
	for pill in node.find_children("*", "PanelContainer", true, false):   # issue 4780: an event pill is a picture and keeps its words
		if pill.has_meta("outcome_words") and (pill as Control).is_visible_in_tree():
			parts.append(str(pill.get_meta("outcome_words", "")).to_upper())
	return "\n".join(parts)


func _test_factor_deadline() -> void:
	var c := _fresh_campaign()
	var seen := []
	for ev in c.EVENTS:
		if ev["id"] != "chain_factor_1": seen.append(ev["id"])
	for row in [[2, 4, true], [3, 3, true], [3, 4, false]]:
		c.RUN["sector"] = row[0]
		c.RUN["curNode"] = c.RUN["map"]["cols"][row[1]][0]["id"]
		c.RUN["seenEvents"] = seen.duplicate()
		var drawn := c.nextEvent()
		_check(drawn["id"] == ("chain_factor_1" if row[2] else c.EVENT_FALLBACK),
			"Factor deadline in sector %d column %d" % [row[0], row[1]])


func _test_ui_modal_chips_and_prose() -> void:
	root.size = Vector2i(1920, 1080)
	UiScale.set_player(1.0)
	var host := Node.new()
	root.add_child(host)
	var ui := UI.new()
	ui.use_3d_map = false
	host.add_child(ui)

	for pair in [["sunward", "vex"], ["chorus", "matriarch"]]:
		var fac: String = pair[0]
		var adm: String = pair[1]
		var c := _fresh_campaign(fac, adm, 16570)
		c.RUN["flags"]["chain_factor_1"] = "small"
		c.RUN["flags"]["chain_vault_2"] = "silence"
		ui.bind(c)
		ui.teaching.disabled = true
		ui.map3d.intel = preload("res://ui/campaign/map_intel.gd").new(c)

		var broker := c._event_for_faction(c._event_by_id("broker"))
		var buy: Dictionary = broker["o"][0]
		var hunter: Dictionary = c.ensureHunter()
		hunter["revealed"] = []
		var revealed_before: Array = hunter["revealed"].duplicate(true)
		var run_before: Dictionary = c.RUN.duplicate(true)
		var before := c.save_text()
		_check(c.eventOptOk(buy) and c.hunterUnrevealed() != null, fac + " can buy new intel")
		_check(hunter["revealed"] == revealed_before, fac + " broker preview reveals no intel")
		_check(c.RUN == run_before, fac + " broker preview leaves the live run unchanged")
		_check(c.save_text() == before, fac + " broker preview leaves the checkpoint unchanged")
		hunter["revealed"] = hunter["weak"].duplicate()
		var funds := c.hullFunds()
		c.show_event(broker)
		await process_frame
		await process_frame
		var broker_text := _all_text(ui.modal_box).to_lower()
		c.ACT_eventChoice("0")
		_check(not c.eventOptOk(buy) and c.hullFunds() == funds and broker_text.contains("already know")
			and not broker_text.contains("hunter weakness"), fac + " exhausted broker explains the lock and charges nothing")
		var mixed := {"r": {"cred": 40, "hunterIntel": 1}}
		var chips: Array = ui._event_outcome_chips(mixed)
		_check(c.eventOptOk(mixed) and chips.size() == 1 and str(chips[0][0]).contains("40"),
			fac + " exhausted mixed reward keeps only the payment")

		for ev_id in ALL_CHAIN_IDS:
			if ev_id == "chain_factor_2": c.RUN[c.hullKey()] = 75.0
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
			elif ev_id == "chain_factor_1":
				var currency := "BIOMASS" if fac == "chorus" else "CREDITS"
				for advance in [[120, 150], [60, 75]]:
					_check(txt.contains("+%d %s" % [advance[0], currency]) and txt.contains("%d %s IN 2 STOPS" % [advance[1], currency]),
						"%s advance and exact repayment appear together" % fac)
			elif ev_id == "chain_factor_2":
				var want_cost := "-75 BIOMASS" if fac == "chorus" else "-75 CREDITS"
				_check(c.eventOptOk(ev["o"][0]) and not txt.to_lower().contains("not enough"),
					fac + " exactly 75 covers the smaller note without a warning")
				_check(txt.contains(want_cost) and txt.contains("WIN FOLLOW-UP: 1 STOP"),
					"%s chain_factor_2 renders dynamic %s and WIN FOLLOW-UP: 1 STOP chips" % [fac, want_cost])
				c.RUN["flags"]["chain_factor_1"] = "large"
				c.show_event(ev)
				await process_frame
				await process_frame
				var txt_lg := _all_text(ui.modal_box)
				_check(not c.eventOptOk(ev["o"][0]) and txt_lg.to_lower().contains("not enough"),
					fac + " 75 still warns for the large note")
				c.RUN[c.hullKey()] = 300.0
				var want_lg := "-150 BIOMASS" if fac == "chorus" else "-150 CREDITS"
				_check(txt_lg.contains(want_lg) and not txt_lg.contains(want_cost) and txt_lg.contains("WIN FOLLOW-UP: 1 STOP"),
					"%s chain_factor_2 large draw renders dynamic %s chip (not %s)" % [fac, want_lg, want_cost])
				c.RUN["flags"]["chain_factor_1"] = "small"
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
	_test_factor_deadline()
	_test_chain_3_chart()
	_test_chain_4_vault()
	_test_due_followup_on_non_event_stops()
	_test_retreat_followup_sibling_node()
	_test_legacy_save_compat()
	await _test_ui_modal_chips_and_prose()
	print("EVENT_CHAINS_1652 %s: %d checks, %d failures" % [
		"PASS" if failures == 0 else "FAIL", checks, failures])
	quit(1 if failures > 0 else 0)
