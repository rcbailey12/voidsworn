# Issues 3616 and 3627: Chorus biomass economy purity across events, prizes, loose spoils,
# short boon offers, over-cap auto-scrap, salvage, repair stops, protocol decline, and
# legacy save migration, plus Sunward Beat 1 sell (+100 credits) and beacon (-1 clock).
# Headless:
#   godot --headless --path godot --script res://campaign/test/chorus_economy_3627_test.gd
extends SceneTree

const Campaign = preload("res://campaign/campaign.gd")
const CampaignUI = preload("res://ui/campaign/campaign_ui.gd")
const CampaignTips = preload("res://ui/campaign/campaign_tips.gd")
const MapIntel = preload("res://ui/campaign/map_intel.gd")
const StoryScript = preload("res://story/story.gd")

var fails := 0


func _initialize() -> void:
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	if ok:
		print("ok    " + what)
	else:
		fails += 1
		printerr("FAIL  " + what)


func _new_campaign(seed_val: int) -> Variant:
	var c = Campaign.new()
	var err: String = c.load_tables()
	check(err == "", "tables load for seed %d" % seed_val)
	c.persist_on = false
	c.fixed_clock = true
	c.rng.rnd_seed(seed_val)
	c.META = c.defaultMeta()
	for id in c.ADMIRALS.keys():
		c.META["admirals"][id] = true
	return c


func _make_ui(c) -> CampaignUI:
	var ui := CampaignUI.new()
	root.add_child(ui)
	ui.C = c
	ui.teaching = CampaignTips.new()
	ui.teaching.disabled = true
	ui.add_child(ui.teaching)
	ui.set_process(false)
	ui.use_3d_map = false
	ui.map3d.intel = MapIntel.new(c)
	return ui


func _ui_text(node: Node) -> String:
	var out := PackedStringArray()
	for lbl in node.find_children("*", "Label", true, false):
		if lbl.visible and lbl.text != "":
			out.append(lbl.text)
	for rtl in node.find_children("*", "RichTextLabel", true, false):
		if rtl.visible and rtl.get_parsed_text() != "":
			out.append(rtl.get_parsed_text())
	for btn in node.find_children("*", "Button", true, false):
		if btn.visible and btn.text != "":
			out.append(btn.text)
	return "\n".join(out)


func _event_by_id(c, ev_id: String) -> Dictionary:
	for ev in c.EVENTS:
		if ev["id"] == ev_id:
			return ev
	return {}


func _act_state(c, act_name: String, arg: String) -> int:
	for a in c.screen_acts():
		if str(a[0]) == act_name and str(a[1]) == arg:
			return int(a[2])
	return -1


func _run() -> void:
	await _test_chorus_events()
	await _test_chorus_prizes_and_legacy_continue()
	await _test_chorus_shop_biomass_only()
	_test_chorus_hidden_paths_and_save_repair()
	_test_balance_tweaks_and_polish()
	_test_other_five_factions()
	if fails == 0:
		print("PASS: Chorus biomass purity and #3627 balance checks (0 failed)")
	else:
		printerr("FAIL: Chorus biomass purity and #3627 balance checks (%d failed)" % fails)
	quit(1 if fails else 0)


func _test_chorus_events() -> void:
	var c = _new_campaign(362701)
	var ui := _make_ui(c)
	c.newRun("matriarch", "chorus")
	c.RUN["bio"] = 60.0
	c.RUN["credits"] = 0.0
	var convoy := _event_by_id(c, "convoy")
	check(not convoy.is_empty(), "convoy event exists")
	c.show_event(c._event_for_faction(convoy))
	ui.render()
	await process_frame
	var txt_ok := _ui_text(ui)
	check(_act_state(c, "eventChoice", "1") == 1, "Chorus convoy trade (60 bio) enabled in rules at 60 bio / 0 credits")
	check(txt_ok.contains("Rip loose a hardware pod (60 bio)"), "Chorus convoy trade label shows 60 bio")
	check(not txt_ok.contains("not enough biomass") and not txt_ok.contains("not enough credits"),
		"Chorus convoy trade shows no shortage tooltip at 60 bio / 0 credits")
	var inv0: int = c.RUN["inventory"].size()
	c.act("eventChoice", "1")
	check(float(c.RUN["bio"]) == 0.0 and float(c.RUN["credits"]) == 0.0,
		"Chorus convoy trade deducts 60 bio and leaves credits at 0")
	check(c.RUN["inventory"].size() == inv0 + 1, "Chorus convoy trade grants a refit")

	c.RUN["bio"] = 20.0
	c.RUN["credits"] = 0.0
	c.show_event(c._event_for_faction(convoy))
	ui.render()
	await process_frame
	var txt_short := _ui_text(ui)
	check(_act_state(c, "eventChoice", "1") == 0, "Chorus convoy trade disabled at 20 bio / 0 credits")
	check(txt_short.contains("(not enough biomass)") and not txt_short.contains("(not enough credits)"),
		"Chorus convoy trade disabled tooltip says not enough biomass")

	c.act("eventChoice", "0")
	check(float(c.RUN["bio"]) == 65.0 and float(c.RUN["credits"]) == 0.0,
		"Chorus convoy escort pays +45 bio and 0 credits")
	var res_lines: Array = c.modal_d["data"]["lines"] if c.modal_d != null else []
	check(res_lines.any(func(l): return str(l).contains("+45 biomass")),
		"Chorus convoy escort receipt names +45 biomass")

	var dock := _event_by_id(c, "dock")
	var dock_ch: Dictionary = c._event_for_faction(dock)
	c.RUN["bio"] = 100.0
	c.RUN["credits"] = 0.0
	check(c.eventOptOk(dock_ch["o"][1]), "Chorus dock smelter (need cred 100) accepts 100 bio / 0 credits")
	check(c.needText(dock_ch["o"][1]["need"]) == "Needs 100 biomass", "Chorus dock needText says Needs 100 biomass")
	c.RUN["bio"] = 50.0
	check(not c.eventOptOk(dock_ch["o"][1]), "Chorus dock smelter rejects 50 bio")
	ui.queue_free()
	await process_frame


func _test_chorus_prizes_and_legacy_continue() -> void:
	var c = _new_campaign(362702)
	var ui := _make_ui(c)
	c.newRun("matriarch", "chorus")
	c.RUN["bio"] = 50.0
	c.RUN["credits"] = 0.0
	c.RUN["cpCap"] = 20.0
	var steel_prize := {
		"tpl": "warden",
		"name": "Iron Spear",
		"cp": 1,
		"hpf": 0.8,
		"fac": "voidsworn",
		"wk": ["lance"],
		"ab": null,
		"regen": false,
		"sh": 20,
	}
	c.RUN["reward"] = {
		"kind": "battle",
		"node": null,
		"rw": {"k": "repair"},
		"relics": [],
		"wrecks": [],
		"prizes": [steel_prize.duplicate(true)],
		"prizeSel": null,
		"stage": "prize",
		"boonOffer": null,
		"modOffer": null,
	}
	c.ACT_prizeStep()
	ui.render()
	await process_frame
	var rows: Array = c.modal_d["data"]["rows"]
	check(not rows[0]["room"] and rows[0]["k"] == "strip" and not rows[0].get("allow_ransom", true),
		"Chorus steel prize blocks Add and Ransom and defaults to Harvest (strip)")
	check(_act_state(c, "prizeSet", "0:add") == 0, "Chorus prize Add action is disabled for steel hull")
	check(_act_state(c, "prizeSet", "0:strip") == 1, "Chorus prize Harvest action is enabled")
	check(_act_state(c, "prizeSet", "0:ransom") == -1, "Chorus prize Ransom action is absent")
	var prize_txt := _ui_text(ui)
	check(prize_txt.contains("Harvest") and prize_txt.contains("biomass"),
		"Chorus prize UI labels option as Harvest in biomass")
	check(prize_txt.contains("The Chorus cannot crew steel hulls"),
		"Chorus prize UI explains steel hulls cannot be crewed")
	check(not prize_txt.contains("Ransom") and not prize_txt.contains("credits"),
		"Chorus prize UI hides Ransom and credits")

	c.act("prizeSet", "0:ransom")
	c.act("prizeSet", "0:add")
	check(c.modal_d["data"]["rows"][0]["k"] == "strip", "Chorus rejects direct prizeSet ransom and steel add")

	# Legacy Continue: saved Chorus prizeSel has ["ransom"] and ["add"]
	var steel_prize2 := steel_prize.duplicate(true)
	steel_prize2["name"] = "Steel Vow"
	c.RUN["reward"]["prizes"] = [steel_prize.duplicate(true), steel_prize2]
	c.RUN["reward"]["prizeSel"] = ["ransom", "add"]
	var expected_bio: float = float(c.prizeOffer(steel_prize, 0)["strip"]["cred"]) + float(c.prizeOffer(steel_prize2, 0)["strip"]["cred"])
	c.SAVED_RUN = c.clone(c.RUN)
	c.RUN = null
	c.act("continueRun")
	ui.render()
	await process_frame
	check(c.modal_d != null and c.modal_d["kind"] == "prize", "Continue resumes saved Chorus prize modal")
	check(_act_state(c, "prizeSet", "0:ransom") == -1 and _act_state(c, "prizeSet", "1:ransom") == -1,
		"Continue hides Ransom actions on saved Chorus ransom selection")
	check(c.modal_d["data"]["rows"][0]["k"] == "strip" and c.modal_d["data"]["rows"][1]["k"] == "strip",
		"Continue coerces saved Chorus ransom and steel add to strip")
	var resumed_txt := _ui_text(ui)
	check(not resumed_txt.contains("Ransom") and not resumed_txt.contains("credits"),
		"Resumed Chorus prize UI hides Ransom and credits")
	var fleet_n0: int = c.RUN["fleet"].size()
	var inv_n0: int = c.RUN["inventory"].size()
	c.act("prizeConfirm")
	check(float(c.RUN["bio"]) == 50.0 + expected_bio and float(c.RUN["credits"]) == 0.0,
		"Resumed Chorus prizeConfirm pays bio only and 0 credits")
	check(float(c.z0(c.RUN.get("ransoms"))) == 0.0 and c.RUN["fleet"].size() == fleet_n0,
		"Resumed Chorus prizeConfirm logs 0 ransoms and adds no steel ships")
	check(c.RUN["inventory"].size() >= inv_n0 + 1, "Resumed Chorus prizeConfirm harvests refit(s)")
	ui.queue_free()
	await process_frame


func _test_chorus_shop_biomass_only() -> void:
	# 2b. Chorus shop currency is biomass-only: low-biomass (0/0) and mixed-purse (0 bio / 500 credits)
	var c = _new_campaign(362712)
	var ui := _make_ui(c)
	c.newRun("matriarch", "chorus")
	c.RUN["sector"] = 3.0
	c.RUN["map"]["cond"] = null
	var yn: Dictionary = c.RUN["map"]["cols"][0][0]
	yn["type"] = "shipyard"
	yn.erase("stock")
	c.yard_node = yn
	c.shipyardStock(yn)

	# Case A: 0 bio / 0 credits -> normal refit preview must say "Not enough biomass." (not credits)
	c.RUN["bio"] = 0.0
	c.RUN["credits"] = 0.0
	var p_zero: Array = c.preview_op("buyMod", "", 0)
	check(p_zero.size() > 0 and str(p_zero[0]["disabled_reason"]) == "Not enough biomass.",
		"Chorus refit preview at 0 bio / 0 credits reports Not enough biomass. (got: %s)" % str(p_zero[0]["disabled_reason"] if p_zero.size() > 0 else "empty"))
	check(c.shopKey(50.0) == "bio" and not c.shopCan(50.0) and c.shopWord(50.0) == " biomass",
		"Chorus shop helpers select bio and biomass even at 0 bio / 0 credits")
	var inv_zero: int = c.RUN["inventory"].size()
	c.ACT_buyMod("0")
	check(c.RUN["inventory"].size() == inv_zero and float(c.RUN["bio"]) == 0.0 and float(c.RUN["credits"]) == 0.0,
		"Chorus buyMod at 0 bio / 0 credits does not purchase")

	# Verify shipyard UI details never claim credit fallback
	c.shipyardScreen(yn)
	ui.render()
	await process_frame
	var yd_txt := _ui_text(ui)
	check(not yd_txt.contains("then credits"), "Chorus shipyard details omit credit fallback text")

	# Case B: mixed purse (0 bio / 500 credits) -> must still reject for biomass and never spend credits
	c.RUN["bio"] = 0.0
	c.RUN["credits"] = 500.0
	var p_mix: Array = c.preview_op("buyMod", "", 0)
	check(p_mix.size() > 0 and str(p_mix[0]["disabled_reason"]) == "Not enough biomass.",
		"Chorus refit preview at 0 bio / 500 credits reports Not enough biomass. (got: %s)" % str(p_mix[0]["disabled_reason"] if p_mix.size() > 0 else "empty"))
	check(c.shopKey(50.0) == "bio" and not c.shopCan(50.0) and c.shopWord(50.0) == " biomass",
		"Chorus shop helpers never fall back to credits with mixed purse (0 bio / 500 credits)")
	var mk_ship: Dictionary = c.RUN["fleet"][0]
	var mk0: float = float(mk_ship["mk"])
	var cap0: float = float(c.RUN["cpCap"])
	var inv_mix: int = c.RUN["inventory"].size()
	c.ACT_buyMod("0")
	c.ACT_upgradeMk(str(mk_ship["uid"]))
	c.ACT_lateBuy("cp")
	c.ensurePatrons()
	var pat: String = c.RUN["patrons"][0]
	c.RUN["reward"] = {"kind": "story", "rw": {"k": "boon", "p": pat}, "stage": "pick", "relics": [], "wrecks": [], "prizes": [], "boonOffer": c.rollBoonOffer(pat, 0), "modOffer": null}
	var reroll_res = c.boonReroll(pat, 0)
	check(c.RUN["inventory"].size() == inv_mix and float(mk_ship["mk"]) == mk0 and float(c.RUN["cpCap"]) == cap0 and reroll_res == null,
		"Chorus mixed purse (0 bio / 500 credits) rejects refit, Mark upgrade, late market, and protocol reroll")
	check(float(c.RUN["bio"]) == 0.0 and float(c.RUN["credits"]) == 500.0,
		"Chorus mixed purse leaves both bio (0) and credits (500) untouched")
	ui.queue_free()
	await process_frame


func _test_chorus_hidden_paths_and_save_repair() -> void:
	# 3a. Loose battle spoils (rw.k == "cred") compared against exact ordinary victory baseline + Continue retry idempotency
	var c_base = _new_campaign(362703)
	c_base.newRun("matriarch", "chorus")
	c_base.RUN["sector"] = 2.0
	c_base.RUN["bio"] = 100.0
	c_base.RUN["credits"] = 0.0
	var b_node: Dictionary = c_base.RUN["map"]["cols"][0][0]
	b_node["type"] = "battle"
	b_node["rw"] = {"k": "repair"}
	c_base.RUN["curNode"] = b_node["id"]
	var base_summary := {
		"cfg": {"kind": "battle", "col": 0, "node": b_node["id"]},
		"kills": 2,
		"rounds": 4,
		"lost": [],
		"xp": [],
		"wrecks": [],
		"prizes": [],
	}
	c_base.rewardFlow(base_summary)
	var ordinary_bio_after: float = float(c_base.RUN["bio"])

	var c = _new_campaign(362703)
	c.newRun("matriarch", "chorus")
	c.RUN["sector"] = 2.0
	c.RUN["bio"] = 100.0
	c.RUN["credits"] = 0.0
	var node: Dictionary = c.RUN["map"]["cols"][0][0]
	node["type"] = "battle"
	node["rw"] = {"k": "cred"}
	c.RUN["curNode"] = node["id"]
	var summary := {
		"cfg": {"kind": "battle", "col": 0, "node": node["id"]},
		"kills": 2,
		"rounds": 4,
		"lost": [],
		"xp": [],
		"wrecks": [],
		"prizes": [],
	}
	c.rewardFlow(summary)
	var bio_after_spoils: float = float(c.RUN["bio"])
	var spoils_delta: float = bio_after_spoils - ordinary_bio_after
	check(is_equal_approx(spoils_delta, 55.0) and float(c.RUN["credits"]) == 0.0,
		"Chorus loose battle spoils add exact +55.0 bio above ordinary victory (got delta %s) and 0 credits" % str(spoils_delta))
	check(str(c.RUN["reward"]["victory"]["extra"]).contains("+55 biomass"),
		"Chorus loose battle spoils text names +55 biomass")
	c.SAVED_RUN = c.clone(c.RUN)
	c.RUN = null
	c.act("continueRun")
	check(float(c.RUN["bio"]) == bio_after_spoils and float(c.RUN["credits"]) == 0.0,
		"Continue after loose battle spoils does not double-pay")

	# 3b. Short boon offer (< 3) pays 60 bio once and Continue retry does not double-pay
	var c2 = _new_campaign(362704)
	c2.newRun("matriarch", "chorus")
	c2.RUN["bio"] = 40.0
	c2.RUN["credits"] = 0.0
	c2.ensurePatrons()
	var patron: String = c2.RUN["patrons"][0]
	var patron_boons := []
	for bid in c2.BOONS.keys():
		if c2.BOONS[bid].get("p") == patron:
			patron_boons.append(bid)
	var keep_one := str(patron_boons[0])
	c2.RUN["boons"] = []
	for bid in c2.BOONS.keys():
		if bid != keep_one:
			c2.RUN["boons"].append({"id": bid, "r": 0})
	c2.RUN["reward"] = {
		"kind": "battle",
		"node": null,
		"rw": {"k": "boon", "p": patron},
		"stage": "pick",
		"relics": [],
		"wrecks": [],
		"prizes": [],
		"boonOffer": null,
		"modOffer": null,
	}
	c2.W["rw"] = {"k": "boon", "p": patron}
	c2.boonStep(patron, 0)
	check(float(c2.RUN["bio"]) == 100.0 and float(c2.RUN["credits"]) == 0.0 and c2.jt(c2.RUN["reward"].get("shortPaid")),
		"Chorus short boon offer pays +60 bio and 0 credits once")
	c2.SAVED_RUN = c2.clone(c2.RUN)
	c2.RUN = null
	c2.act("continueRun")
	check(float(c2.RUN["bio"]) == 100.0 and float(c2.RUN["credits"]) == 0.0,
		"Continue retry on Chorus short boon offer does not double-pay")

	# Issue 4049 Package 2A cut boonDecline; the retired action pays nothing
	c2.act("boonDecline")
	check(float(c2.RUN["bio"]) == 100.0 and float(c2.RUN["credits"]) == 0.0,
		"the retired boonDecline action pays nothing on a Chorus run")

	# 3c. Over-cap captured hull auto-scrap compared against exact ordinary victory baseline (0 credits)
	var c3_base = _new_campaign(362705)
	c3_base.newRun("matriarch", "chorus")
	c3_base.RUN["cpCap"] = c3_base.fleetCP()
	c3_base.RUN["bio"] = 10.0
	c3_base.RUN["credits"] = 0.0
	var bnode0: Dictionary = c3_base.RUN["map"]["cols"][0][0]
	bnode0["type"] = "battle"
	bnode0["rw"] = {"k": "repair"}
	c3_base.RUN["curNode"] = bnode0["id"]
	var cfg0 := {"kind": "battle", "fac": "voidsworn", "col": 0, "node": bnode0["id"], "obj": "rout"}
	var pl_ship0: Dictionary = c3_base.RUN["fleet"][0]
	c3_base.B = {
		"campaign": true,
		"finished": false,
		"round": 3,
		"cfg": cfg0,
		"units": [
			{"id": "p0", "side": "player", "tpl": pl_ship0["tpl"], "name": pl_ship0["name"], "ship": pl_ship0,
				"hp": pl_ship0["hp"], "maxHp": c3_base.derive(pl_ship0)["maxHp"], "dead": false, "pflag": true, "weapons": []},
		],
	}
	c3_base.finishBattle("win")
	var ordinary_win_bio: float = float(c3_base.RUN["bio"])

	var c3 = _new_campaign(362705)
	c3.newRun("matriarch", "chorus")
	c3.RUN["cpCap"] = c3.fleetCP()
	c3.RUN["bio"] = 10.0
	c3.RUN["credits"] = 0.0
	var bnode: Dictionary = c3.RUN["map"]["cols"][0][0]
	bnode["type"] = "battle"
	bnode["rw"] = {"k": "repair"}
	c3.RUN["curNode"] = bnode["id"]
	var cfg := {"kind": "battle", "fac": "voidsworn", "col": 0, "node": bnode["id"], "obj": "rout"}
	var pl_ship: Dictionary = c3.RUN["fleet"][0]
	c3.B = {
		"campaign": true,
		"finished": false,
		"round": 3,
		"cfg": cfg,
		"units": [
			{"id": "p0", "side": "player", "tpl": pl_ship["tpl"], "name": pl_ship["name"], "ship": pl_ship,
				"hp": pl_ship["hp"], "maxHp": c3.derive(pl_ship)["maxHp"], "dead": false, "pflag": true, "weapons": []},
			{"id": "cap0", "side": "player", "captured": true, "tpl": "warden", "name": "Captured Warden", "ship": null,
				"hp": 40, "maxHp": 80, "dead": false, "fac": "voidsworn", "weapons": []},
		],
	}
	var scrap_val: float = c3.prizeScrap("warden")
	c3.finishBattle("win")
	var scrap_delta: float = float(c3.RUN["bio"]) - ordinary_win_bio
	check(float(c3.RUN["credits"]) == 0.0 and is_equal_approx(scrap_delta, scrap_val),
		"Chorus over-cap auto-scrap adds exact +%s bio above ordinary victory (got delta %s) and 0 credits" % [str(scrap_val), str(scrap_delta)])

	# Also verify Chorus wreck salvage scrap & repairStop stipend pay bio and 0 credits
	var c4 = _new_campaign(362706)
	c4.newRun("matriarch", "chorus")
	c4.RUN["bio"] = 50.0
	c4.RUN["credits"] = 0.0
	var w := {"name": "Shattered Escort", "tpl": "warden", "cp": 1, "cause": "blast", "yield": {"mod": null, "cred": 32, "tow": false}}
	c4.W["wrecks"] = [w]
	c4.W["rw"] = {"k": "repair"}
	c4.RUN["reward"] = {"kind": "battle", "stage": "salvage", "wrecks": [w], "prizes": [], "relics": [], "rw": {"k": "repair"}}
	c4.act("takeSalvage", "0:cred")
	check(float(c4.RUN["bio"]) == 82.0 and float(c4.RUN["credits"]) == 0.0,
		"Chorus wreck salvage pays bio and 0 credits")
	var rnode: Dictionary = c4.RUN["map"]["cols"][0][0]
	rnode["type"] = "drydock"
	rnode["done"] = false
	c4.RUN["curNode"] = rnode["id"]
	c4.repairStopScreen(rnode)
	c4.act("repairStop", "stipend")
	check(float(c4.RUN["bio"]) == 117.0 and float(c4.RUN["credits"]) == 0.0,
		"Chorus drydock stipend pays +35 bio and 0 credits")

	# 3d. Existing-save repair: 2 consecutive loads with BOTH credits > 0 and numeric bio
	var c5 = _new_campaign(362707)
	c5.newRun("matriarch", "chorus")
	var mixed_save: Dictionary = c5.clone(c5.RUN)
	mixed_save["bio"] = 85.0
	mixed_save["credits"] = 40.0
	var load1: Dictionary = c5.migrateRun(c5.clone(mixed_save))
	check(float(load1["bio"]) == 125.0 and float(load1["credits"]) == 0.0,
		"Chorus save load 1 folds stray credits (40) into bio (85 -> 125) and zeroes credits")
	var load2: Dictionary = c5.migrateRun(c5.clone(load1))
	check(float(load2["bio"]) == 125.0 and float(load2["credits"]) == 0.0,
		"Chorus save load 2 is idempotent (neither drops nor double-pays)")

	var legacy_save: Dictionary = c5.clone(c5.RUN)
	legacy_save.erase("bio")
	legacy_save["credits"] = 70.0
	var leg1: Dictionary = c5.migrateRun(c5.clone(legacy_save))
	var leg2: Dictionary = c5.migrateRun(c5.clone(leg1))
	check(float(leg1["bio"]) == 70.0 and float(leg1["credits"]) == 0.0 and float(leg2["bio"]) == 70.0 and float(leg2["credits"]) == 0.0,
		"Legacy Chorus save without bio migrates credits once across 2 loads")


func _test_balance_tweaks_and_polish() -> void:
	# 4a. Sunward Beat 1 sell awards +100 credits
	var c = _new_campaign(362708)
	var st = StoryScript.new()
	st.prompt_rename = false
	st.attach(c, false)
	c.arc_source = st.arc_beat
	c.arc_chose_cb = st.arc_chose
	c.arc_end_cb = st.arc_end
	c.newRun("vex", "voidsworn")
	var cr0: float = float(c.RUN["credits"])
	c.introModal()
	c.act("closeModal")
	check(c.modal_d != null and c.modal_d["kind"] == "event" and str(c.cur_event.get("id", "")).begins_with("arc_voidsworn_1"),
		"Sunward Beat 1 opens after Sector I intro")
	var sell_opt: Dictionary = c.cur_event["o"][1]
	var ui_b1 := _make_ui(c)
	ui_b1.render()
	var b1_txt := _ui_text(ui_b1)
	check(str(sell_opt["k"]) == "sell" and float(sell_opt.get("r", {}).get("cred", 0.0)) == 100.0 and b1_txt.contains("+100 CREDITS"),
		"Sunward Beat 1 sell preview shows +100 CREDITS chip")
	ui_b1.queue_free()
	c.act("eventChoice", "1")
	check(float(c.RUN["credits"]) == cr0 + 100.0, "Sunward Beat 1 sell awards +100 credits")
	st.free()

	# 4b. Distress Beacon Pass wide / Drift past in the cold cools hunterClock by -1
	var beacon := _event_by_id(c, "beacon")
	c.RUN["hunterClock"] = 2.0
	c.show_event(c._event_for_faction(beacon))
	c.act("eventChoice", "3")
	check(float(c.RUN["hunterClock"]) == 1.0, "Standard beacon Pass wide cools hunterClock by -1 (2 -> 1)")
	var b_lines: Array = c.modal_d["data"]["lines"] if c.modal_d != null else []
	check(b_lines.any(func(l): return str(l).contains("-1")), "Standard beacon Pass wide result reports -1 clock")

	var cc = _new_campaign(362709)
	cc.newRun("matriarch", "chorus")
	cc.RUN["bio"] = 50.0
	cc.RUN["credits"] = 0.0
	cc.RUN["hunterClock"] = 2.0
	cc.show_event(cc._event_for_faction(beacon))
	cc.act("eventChoice", "3")
	check(float(cc.RUN["hunterClock"]) == 1.0 and float(cc.RUN["credits"]) == 0.0,
		"Chorus beacon Drift past in the cold cools hunterClock by -1 and leaves credits at 0")
	var cb_lines: Array = cc.modal_d["data"]["lines"] if cc.modal_d != null else []
	check(cb_lines.any(func(l): return str(l).contains("-1")), "Chorus beacon result reports -1 clock")

	# 4c. Hunter epithet bucket lengths + dynamic refs
	var vs_hunter: Dictionary = c.HUNTER_FAC["voidsworn"]
	check(vs_hunter["scars"].size() == 6 and vs_hunter["scarBy"]["fled"].size() == 1 and vs_hunter["scarBy"]["burn"].size() == 3 and vs_hunter["scarBy"]["wound"].size() == 2,
		"Sunward HUNTER_FAC scarBy matches main bucket lengths (fled=1, burn=3, wound=2)")
	var vs_cbs: Array = c.TB.STORY_BEAT3["voidsworn"]["callbacks"]
	var sold_cb := vs_cbs.filter(func(x): return x.get("if") == "flag:vs_sold")
	check(sold_cb.size() == 1 and str(sold_cb[0]["t"]).contains("{rival}"),
		"Sunward STORY_BEAT3 vs_sold callback includes {rival}")

	# Check Chorus Beat 2 hunt option restores {his} dynamic pronoun expansion
	var ch_st = StoryScript.new()
	ch_st.prompt_rename = false
	var ch_c = _new_campaign(362710)
	ch_st.attach(ch_c, false)
	ch_c.newRun("matriarch", "chorus")
	ch_c.RUN["sector"] = 2.0
	ch_c.RUN["flags"]["ch_smell"] = 1
	ch_c.ensureHunter()["g"] = "f"
	var ch_b2: Dictionary = ch_st.arc_beat(2)
	var hunt_opts: Array = ch_b2.get("o", []).filter(func(o): return o.get("k") == "hunt")
	check(hunt_opts.size() == 1 and str(hunt_opts[0]["l"]).contains("her mine-laying pickets") and str(ch_b2.get("outs", {}).get("hunt", "")).contains("her pickets"),
		"Chorus Beat 2 hunt expands {his} dynamically for female Hunter")
	ch_st.free()


func _test_other_five_factions() -> void:
	var cases := [
		["voidsworn", "vex"],
		["hegemony", "kassar"],
		["corsair", "grax"],
		["ithar", "aelith"],
		["deathless", "nekhet"],
	]
	for pair in cases:
		var fac: String = pair[0]
		var adm: String = pair[1]
		var c = _new_campaign(362720 + fac.length())
		c.newRun(adm, fac)
		c.RUN["credits"] = 20.0
		var convoy := _event_by_id(c, "convoy")
		c.show_event(c._event_for_faction(convoy))
		check(_act_state(c, "eventChoice", "1") == 0, "%s convoy trade disabled at 20 credits" % fac)
		c.RUN["credits"] = 60.0
		c.show_event(c._event_for_faction(convoy))
		check(_act_state(c, "eventChoice", "1") == 1, "%s convoy trade enabled at 60 credits" % fac)
		c.act("eventChoice", "1")
		check(float(c.RUN["credits"]) == 0.0, "%s convoy trade deducts 60 credits" % fac)
		c.show_event(c._event_for_faction(convoy))
		c.act("eventChoice", "0")
		check(float(c.RUN["credits"]) == 45.0, "%s convoy escort awards +45 credits" % fac)

		# Prize ransom stays active and pays credits for non-Chorus factions
		var prize := {"tpl": "warden", "name": "Captured Frigate", "cp": 1, "hpf": 0.5, "fac": "voidsworn", "wk": ["lance"], "ab": null, "regen": false, "sh": 10}
		c.W["rw"] = {"k": "repair"}
		c.W["wrecks"] = []
		c.RUN["reward"] = {"kind": "battle", "stage": "prize", "prizes": [prize], "prizeSel": ["ransom"], "wrecks": [], "relics": [], "rw": {"k": "repair"}}
		c.ACT_prizeStep()
		var quote: float = float(c.modal_d["data"]["rows"][0]["o"]["ransom"])
		check(_act_state(c, "prizeSet", "0:ransom") == 1 and quote > 0.0, "%s keeps prize ransom enabled" % fac)
		c.act("prizeConfirm")
		check(float(c.RUN["credits"]) == 45.0 + quote and float(c.RUN["ransoms"]) == 1.0,
			"%s prize ransom pays credits and counts ransom" % fac)

		var migrated: Dictionary = c.migrateRun(c.clone(c.RUN))
		check(float(migrated["credits"]) == float(c.RUN["credits"]), "%s migrateRun preserves credits" % fac)
