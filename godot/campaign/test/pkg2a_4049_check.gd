# Issue #4049 Package 2A verification:
# 1. Class refit tracks merged into Mk (+25% hull/shields/regen, +20% damage per Mark) + legacy save tolerance.
# 2. Behavior-only captain perks (8 active, 6 retired) at Ranks 2 & 4 + 1-screen batched promotions everywhere.
# 3. Cut boonDecline (keep reroll & <3 short-offer +60) & auto-collect strictly cash/biomass-only salvage.
# 4. Unified Repair dock (no new "field" stops; full-HP drills/overplating/stipend; battle overfeedHp; no Jump-0 +0 heals).
# 5. Unified 0..11 LINEAGE_XP mastery bar front-loaded to Run 2 (L5=55), flat 25% bench share, combined finale payoff.
# 6. Trimmed Legacy padding (single War chest +100, single Command authority +2 CP, no salvagers) + legacy save migration.
# Headless:
#   godot --headless --path godot --script res://campaign/test/pkg2a_4049_check.gd
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CaptainData := preload("res://rules/captain_data.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const CampaignTips := preload("res://ui/campaign/campaign_tips.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")

var fails := 0
var passed := 0


func _initialize() -> void:
	GUARD.arm(self, "pkg2a_4049_check", 90.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
		print("PASS  " + what)
	else:
		fails += 1
		printerr("FAIL  " + what)


func _fresh_campaign(seed_val := 40492) -> Campaign:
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


func _make_ui(c: Campaign) -> CampaignUI:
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


func _test_item1_mk_and_no_class_track() -> void:
	var tdoc = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	var cdoc = JSON.parse_string(FileAccess.get_file_as_string("res://campaign/data/campaign_tables.json"))
	check(not tdoc["tables"].has("CLASS_TRACK_MAX") and not cdoc["tables"].has("CLASS_TRACK_MAX"),
		"Item 1: CLASS_TRACK_MAX removed from both table files")

	var c := _fresh_campaign(404921)
	c.newRun("vex", "voidsworn")
	var sh: Dictionary = c.RUN["fleet"][0]
	sh["mk"] = 1
	var d1: Dictionary = c.derive(sh)
	sh["mk"] = 2
	var d2: Dictionary = c.derive(sh)
	sh["mk"] = 3
	var d3: Dictionary = c.derive(sh)
	check(is_equal_approx(float(d2["dmg"]) - float(d1["dmg"]), 0.2) and is_equal_approx(float(d3["dmg"]) - float(d1["dmg"]), 0.4),
		"Item 1: Mk adds +20%% damage per Mark in campaign.derive (%s -> %s -> %s)" % [str(d1["dmg"]), str(d2["dmg"]), str(d3["dmg"])])
	var hull_base: float = float(c.HULLS[sh["tpl"]]["hp"])
	check(float(d2["maxHp"]) > float(d1["maxHp"]) and absf(float(d2["maxHp"]) / maxf(1.0, float(d1["maxHp"])) - 1.25) < 0.03,
		"Item 1: Mk II scales max hull by +25%% (base %s, Mk1 %s, Mk2 %s)" % [str(hull_base), str(d1["maxHp"]), str(d2["maxHp"])])

	# Verify rules.gd matches campaign.gd Mk scaling
	var api := API.new()
	check(api.load_rules() == "", "Item 1: rules load cleanly")
	api.R.RUN = {"fac": "voidsworn", "admiral": "vex", "relics": [], "boons": []}
	var sh_r := {"uid": "r1", "tpl": sh["tpl"], "mk": 2, "mods": [], "cap": {"rank": 0, "perks": []}}
	var rd2: Dictionary = api.R.derive(sh_r)
	check(is_equal_approx(float(rd2["dmg"]), float(d2["dmg"])) and int(rd2["maxHp"]) == int(d2["maxHp"]),
		"Item 1: rules.derive Mk II matches campaign.derive (%s / %s)" % [str(rd2["maxHp"]), str(rd2["dmg"])])

	# Shipyard exposes zero buyTrack actions and renders no Class refits UI
	var yn: Dictionary = c.RUN["map"]["cols"][0][0]
	yn["type"] = "shipyard"
	c.shipyardScreen(yn)
	check(not c.screen_acts().any(func(a): return str(a[0]) == "buyTrack"),
		"Item 1: shipyard screen emits no buyTrack actions")

	# Legacy save carrying classTrack migrates cleanly without errors or ghost fields
	var legacy_run: Dictionary = c.clone(c.RUN)
	legacy_run["classTrack"] = {"frigate": 3, "cruiser": 2}
	legacy_run["fleet"][0]["hp"] = 99999.0
	var migrated: Dictionary = c.migrateRun(legacy_run)
	check(not migrated.has("classTrack"), "Item 1: migrateRun strips legacy classTrack cleanly")
	check(float(migrated["fleet"][0]["hp"]) <= float(c.derive(migrated["fleet"][0])["maxHp"]),
		"Item 1: migrateRun clamps ship HP to updated maxHp after removing classTrack")


func _test_item2_perks_and_batched_promotions() -> void:
	var c := _fresh_campaign(404922)
	var retired := ["gunnery", "killer", "ironhull", "helm", "deflector", "stubborn"]
	var active_expected := ["steady", "broad", "lanceadept", "rapid", "wing", "hunter", "laststand", "flanker"]
	for rk in retired:
		check(c.PERKS.has(rk) and bool(c.PERKS[rk].get("retired", false)),
			"Item 2: retired perk %s stays in table for legacy saves and is marked retired" % rk)
	for ak in active_expected:
		check(c.PERKS.has(ak) and not bool(c.PERKS[ak].get("retired", false)),
			"Item 2: behavior perk %s stays active" % ak)

	c.newRun("vex", "voidsworn")
	for sh in c.RUN["fleet"]:
		var pool: Array = c._captain_perk_pool(sh)
		check(not pool.is_empty() and pool.all(func(k): return not retired.has(k)),
			"Item 2: active perk pool for %s excludes all retired perks (%s)" % [str(sh["tpl"]), str(pool)])

	# Rank 2 and Rank 4 only perk cadence
	var s0: Dictionary = c.RUN["fleet"][0]
	s0["cap"]["xp"] = 0.0; s0["cap"]["rank"] = 0.0; s0["cap"]["pending"] = 0.0; s0["cap"]["perks"] = []
	c.addXp(s0, float(c.RANK_XP[1]))
	check(int(s0["cap"]["rank"]) == 1 and int(s0["cap"]["pending"]) == 0,
		"Item 2: crossing Rank 1 grants 0 pending perks")
	c.addXp(s0, float(c.RANK_XP[2]) - float(c.RANK_XP[1]))
	check(int(s0["cap"]["rank"]) == 2 and int(s0["cap"]["pending"]) == 1,
		"Item 2: crossing Rank 2 grants 1 pending perk")
	c.addXp(s0, float(c.RANK_XP[3]) - float(c.RANK_XP[2]))
	check(int(s0["cap"]["rank"]) == 3 and int(s0["cap"]["pending"]) == 1,
		"Item 2: crossing Rank 3 grants 0 additional pending perks")
	c.addXp(s0, float(c.RANK_XP[4]) - float(c.RANK_XP[3]))
	check(int(s0["cap"]["rank"]) == 4 and int(s0["cap"]["pending"]) == 2,
		"Item 2: crossing Rank 4 grants 2nd pending perk")

	# Legacy save carrying retired perks loads cleanly and derives without errors
	s0["cap"]["perks"] = ["gunnery", "ironhull"]
	var d_ret: Dictionary = c.derive(s0)
	check(float(d_ret["maxHp"]) > 0.0 and float(d_ret["aim"]) > 0.0,
		"Item 2: ship loaded with retired perks still derives valid stats")
	var pool_after_ret: Array = c._captain_perk_pool(s0)
	check(pool_after_ret.all(func(k): return not retired.has(k)),
		"Item 2: ship with legacy retired perks still gets only active behavior perks offered")

	# vets + Mastery IV Flag captain coherence
	var c_vet := _fresh_campaign(404923)
	c_vet.META["unlocked"]["vets"] = true
	c_vet.META["mastery"]["vex"] = float(c_vet.LINEAGE_XP[4])
	c_vet.newRun("vex", "voidsworn")
	var flag: Dictionary = c_vet.flagshipOf()
	check(int(flag["mk"]) == 2 and int(flag["cap"]["rank"]) == 2 and flag["cap"]["perks"].size() == 2,
		"Item 2: vets + Mastery IV Flag captain starts Mk II Rank 2 with 2 behavior perks")
	check(flag["cap"]["perks"].all(func(k): return not retired.has(k)),
		"Item 2: vets + Mastery IV rolls only active behavior perks")

	# Batched 1-screen promotions from non-battle event (2+ captains crossing Rank 2)
	var c_ev := _fresh_campaign(404924)
	c_ev.newRun("vex", "voidsworn")
	check(c_ev.RUN["fleet"].size() >= 2, "Item 2: fixture has at least 2 ships for batching test")
	for sh in c_ev.RUN["fleet"]:
		sh["cap"]["xp"] = float(c_ev.RANK_XP[2]) - 5.0
		sh["cap"]["rank"] = 1.0
		sh["cap"]["pending"] = 0.0
		sh["cap"]["perks"] = []
	var ev := {"id": "test_drill", "t": "Fleet Drill", "b": "Train.", "o": [{"k": "go", "l": "Drill", "s": "+15 XP", "r": {"xp": 15}}]}
	c_ev.show_event(ev)
	c_ev.act("eventChoice", "0")
	check(c_ev.modal_d != null and c_ev.modal_d["kind"] == "event_result", "Item 2: event result opens first")
	c_ev.act("closeModal")
	check(c_ev.modal_d != null and c_ev.modal_d["kind"] == "promotions" and c_ev.modal_d["data"]["ships"].size() == c_ev.RUN["fleet"].size(),
		"Item 2: closing XP event_result batches ALL %d pending captains onto ONE promotions modal" % c_ev.RUN["fleet"].size())
	var first_sh: Dictionary = c_ev.modal_d["data"]["ships"][0]
	var first_pk: String = str(first_sh["cap"]["offer"][0])
	c_ev.act("takePerk", str(first_sh["uid"]) + ":" + first_pk)
	check(c_ev.modal_d != null and c_ev.modal_d["kind"] == "promotions" and c_ev.modal_d["data"]["ships"].size() == c_ev.RUN["fleet"].size() - 1,
		"Item 2: picking 1st perk updates the same batched modal for remaining captains")
	while c_ev.modal_d != null and c_ev.modal_d["kind"] == "promotions":
		var sh_p: Dictionary = c_ev.modal_d["data"]["ships"][0]
		c_ev.act("takePerk", str(sh_p["uid"]) + ":" + str(sh_p["cap"]["offer"][0]))
	check(c_ev.modal_d == null and c_ev.page["kind"] == "map",
		"Item 2: resolving all batched captains closes cleanly to map")

	# Batched 1-screen promotions from Fleet/Shipyard promote action
	for sh in c_ev.RUN["fleet"]:
		sh["cap"]["pending"] = 1.0
		sh["cap"]["offer"] = null
	c_ev.fleetScreen("map")
	var clicked_uid: String = str(c_ev.RUN["fleet"][1]["uid"])
	c_ev.act("promote", clicked_uid)
	check(c_ev.modal_d != null and c_ev.modal_d["kind"] == "promotions" and c_ev.modal_d["data"]["ships"].size() == c_ev.RUN["fleet"].size() and str(c_ev.modal_d["data"]["ships"][0]["uid"]) == clicked_uid,
		"Item 2: Fleet promote batches all pending captains onto 1 screen with clicked captain first")


func _test_item3_no_boon_decline_and_auto_salvage() -> void:
	var c := _fresh_campaign(404925)
	c.newRun("vex", "voidsworn")
	c.ensurePatrons()
	var p: String = c.RUN["patrons"][0]
	c.RUN["reward"] = {"kind": "battle", "node": null, "rw": {"k": "boon", "p": p}, "stage": "pick", "relics": [], "wrecks": [], "prizes": [], "boonOffer": null, "modOffer": null}
	c.W["rw"] = {"k": "boon", "p": p}
	c.boonStep(p, 0)
	check(c.modal_d != null and c.modal_d["kind"] == "boon", "Item 3: boon modal opens")
	check(not c.screen_acts().any(func(a): return str(a[0]) == "boonDecline"),
		"Item 3: boonDecline action is removed from boon modal")
	check(c.screen_acts().any(func(a): return str(a[0]) == "boonReroll"),
		"Item 3: boonReroll action remains intact")
	var ui := _make_ui(c)
	ui.render()
	var boon_txt := _ui_text(ui)
	check(not boon_txt.contains("Decline:"), "Item 3: boon UI renders no Decline button")
	ui.queue_free()

	# Cash-only salvage auto-collects the highest yield into victory card receipt with no salvage choice wall
	var c2 := _fresh_campaign(404926)
	c2.newRun("vex", "voidsworn")
	c2.RUN["credits"] = 100.0
	var bnode: Dictionary = c2.RUN["map"]["cols"][0][0]
	bnode["type"] = "battle"
	bnode["rw"] = {"k": "repair"}
	c2.RUN["curNode"] = bnode["id"]
	var cash_wrecks := [
		{"name": "Cinder One", "tpl": "warden", "cp": 1, "wk": [], "ab": null, "regen": false, "sh": 0, "cause": "big"},
		{"name": "Cinder Heavy", "tpl": "harrow", "cp": 2, "wk": [], "ab": null, "regen": false, "sh": 0, "cause": "big"},
	]
	var expected_best := float(c2.salvageYield(cash_wrecks[1])["cred"])
	c2.rewardFlow({"cfg": {"kind": "battle", "col": 0, "node": bnode["id"]}, "kills": 2, "rounds": 3, "lost": [], "xp": [], "wrecks": cash_wrecks, "prizes": []})
	check(c2.modal_d != null and c2.modal_d["kind"] == "victory", "Item 3: victory card opens on cash-only wrecks")
	check((c2.modal_d["data"]["wrecks"] as Array).is_empty() and c2.RUN["reward"]["stage"] == "victory",
		"Item 3: cash-only wrecks auto-collected (no salvage choice wall)")
	check(c2.screen_acts().any(func(a): return str(a[0]) == "rewardNext") and not c2.screen_acts().any(func(a): return str(a[0]) == "takeSalvage"),
		"Item 3: victory card shows Continue (rewardNext) instead of takeSalvage")
	check(str(c2.modal_d["data"].get("extra", "")).contains("Cinder Heavy") and str(c2.modal_d["data"].get("extra", "")).contains("+" + c2.numstr(expected_best)),
		"Item 3: victory receipt names the highest-yield auto-collected wreck (+%s)" % c2.numstr(expected_best))
	var cr_after_auto := float(c2.RUN["credits"])
	c2.SAVED_RUN = c2.clone(c2.RUN); c2.RUN = null; c2.act("continueRun")
	check(float(c2.RUN["credits"]) == cr_after_auto, "Item 3: Continue after auto-salvage does not double-pay")

	# Mod-offering salvage PRESERVES full salvage choice UI
	var c3 := _fresh_campaign(404927)
	c3.newRun("vex", "voidsworn")
	var bnode3: Dictionary = c3.RUN["map"]["cols"][0][0]
	bnode3["type"] = "battle"; bnode3["rw"] = {"k": "repair"}; c3.RUN["curNode"] = bnode3["id"]
	var mod_wrecks := [
		{"name": "Intact Lance", "tpl": "warden", "cp": 1, "wk": ["lance"], "ab": null, "regen": false, "sh": 20, "cause": "blast"},
	]
	c3.rewardFlow({"cfg": {"kind": "battle", "col": 0, "node": bnode3["id"]}, "kills": 1, "rounds": 2, "lost": [], "xp": [], "wrecks": mod_wrecks, "prizes": []})
	check(c3.RUN["reward"]["stage"] == "salvage" and (c3.modal_d["data"]["wrecks"] as Array).size() == 1 and c3.screen_acts().any(func(a): return str(a[0]) == "takeSalvage"),
		"Item 3: wreck offering a refit preserves full salvage choice UI/actions")

	# Tow-offering salvage (Corsair with CP room) PRESERVES full salvage choice UI
	var c4 := _fresh_campaign(404928)
	c4.newRun("grax", "corsair")
	c4.RUN["cpCap"] = c4.fleetCP() + 2
	var bnode4: Dictionary = c4.RUN["map"]["cols"][0][0]
	bnode4["type"] = "battle"; bnode4["rw"] = {"k": "repair"}; c4.RUN["curNode"] = bnode4["id"]
	var tow_wrecks := [
		{"name": "Intact Skiff", "tpl": "c_reaver", "cp": 1, "wk": [], "ab": null, "regen": false, "sh": 0, "cause": "blast"},
	]
	c4.rewardFlow({"cfg": {"kind": "battle", "col": 0, "node": bnode4["id"]}, "kills": 1, "rounds": 2, "lost": [], "xp": [], "wrecks": tow_wrecks, "prizes": []})
	check(c4.RUN["reward"]["stage"] == "salvage" and c4.screen_acts().any(func(a): return str(a[0]) == "takeSalvage" and str(a[1]) == "0:tow"),
		"Item 3: Corsair wreck offering valid tow preserves full salvage choice UI/actions")


func _test_item4_unified_repair_overfeed_and_story() -> void:
	var c := _fresh_campaign(404929)
	var field_seen := 0
	var drydock_seen := 0
	for s in range(1, 61):
		c.rng.rnd_seed(s)
		var m: Dictionary = c.genSector(1 + (s - 1) % 3)
		for col in m["cols"]:
			for n in col:
				if str(n["type"]) == "field": field_seen += 1
				if str(n["type"]) == "drydock": drydock_seen += 1
	check(field_seen == 0 and drydock_seen > 0,
		"Item 4: newly generated sectors emit 0 'field' nodes and %d unified 'drydock' stops" % drydock_seen)

	# Full-HP unified repair stop offers drill, overfeed, stipend (no +0 hull)
	c.newRun("vex", "voidsworn")
	var rn: Dictionary = c.RUN["map"]["cols"][0][0]
	rn["type"] = "drydock"; rn["done"] = false; c.RUN["curNode"] = rn["id"]
	c.repairStopScreen(rn)
	var full_ids: Array = c.modal_d["data"]["options"].map(func(o): return str(o["id"]))
	check(full_ids == ["drill", "overfeed", "stipend"],
		"Item 4: full-HP repair stop offers drill, overfeed, stipend (got %s)" % str(full_ids))
	var ui := _make_ui(c)
	ui.render()
	var rep_txt := _ui_text(ui)
	check(not rep_txt.contains("+0 hull") and not rep_txt.contains("+0 carapace"),
		"Item 4: full-HP repair stop UI contains zero +0 hull text")
	ui.queue_free()

	# Taking overfeed sets storyNext.overfeed and applies battle-long overfeedHp in real battle
	c.act("repairStop", "overfeed")
	check(is_equal_approx(float(c.RUN.get("storyNext", {}).get("overfeed", 0.0)), 0.15),
		"Item 4: overfeed choice arms +15%% storyNext.overfeed")

	var api := API.new()
	check(api.load_rules() == "", "Item 4: battle rules load for overfeed test")
	var run_copy: Dictionary = c.clone(c.RUN)
	api.new_battle(run_copy, {"kind": "battle", "fac": "hegemony", "col": 1, "seed": 4049, "obj": "rout", "shape": "open", "map": "open", "storyMods": c.RUN["storyNext"].duplicate()})
	var pu: Dictionary = api.R.B["units"].filter(func(u): return u["side"] == "player" and not api.R.jt(u.get("isSq")))[0]
	var expected_of := float(API.JSM.jsround(float(pu["maxHp"]) * 0.15))
	check(is_equal_approx(float(pu.get("overfeedHp", 0.0)), expected_of) and expected_of > 0.0,
		"Item 4: battle spawns player ships with overfeedHp = %s" % str(expected_of))
	check(" ".join(PackedStringArray(api.R.storyModifierLines())).contains("+15%"),
		"Item 4: storyModifierLines reports +15%% temporary hull/carapace")
	# Simulate round advance with active lineage tree: tempHp resets, overfeedHp persists!
	api.R.B["tree"] = [{"k": "dummy"}]
	pu["tempHp"] = 10.0
	api.R.roundStartBoth()
	check(float(pu.get("tempHp", 0.0)) == 0.0 and is_equal_approx(float(pu.get("overfeedHp", 0.0)), expected_of),
		"Item 4: overfeedHp persists across rounds while tempHp clears")
	# Hit absorbs from overfeedHp before real hull hp
	pu["shp"] = 0.0
	api.R.syncShields(pu)
	var eu: Dictionary = api.R.B["units"].filter(func(u): return u["side"] == "enemy")[0]
	var hp_before := float(pu["hp"])
	var hit_amt := minf(expected_of - 1.0, 8.0)
	if hit_amt > 0.0:
		api.R.applyHit(eu, {"k": "gun", "pierce": 1.0}, pu, hit_amt, 0)
		check(is_equal_approx(float(pu["hp"]), hp_before) and float(pu["overfeedHp"]) < expected_of,
			"Item 4: overfeedHp absorbs hull damage before real hull takes damage (hp=%s->%s, overfeed=%s->%s)" % [
				str(hp_before), str(pu["hp"]), str(expected_of), str(pu["overfeedHp"])])

	# Legacy "field" node still opens and resolves cleanly; damaged stop offers service/overfeed/stipend
	c.newRun("vex", "voidsworn")
	c.RUN["fleet"][0]["hp"] = floor(float(c.derive(c.RUN["fleet"][0])["maxHp"]) * 0.5)
	var fn: Dictionary = c.RUN["map"]["cols"][0][0]
	fn["type"] = "field"; fn["done"] = false; c.RUN["curNode"] = fn["id"]
	c.repairStopScreen(fn)
	var dmg_ids: Array = c.modal_d["data"]["options"].map(func(o): return str(o["id"]))
	check(dmg_ids == ["service", "overfeed", "stipend"],
		"Item 4: legacy 'field' stop when damaged opens unified service/overfeed/stipend (%s)" % str(dmg_ids))
	c.act("repairStop", "service")
	check(bool(fn["done"]) and c.modal_d == null, "Item 4: legacy 'field' stop resolves cleanly")

	# Story arcs & Beat 3 contain zero Jump-0 / sector-entry healAll / repair options
	for fac in ["voidsworn", "corsair", "ithar", "deathless", "chorus", "hegemony"]:
		var arc = JSON.parse_string(FileAccess.get_file_as_string("res://story/data/arcs/%s.json" % fac))
		var bad_heals := 0
		var checked_opts := 0
		var beats: Dictionary = arc.get("beats", {})
		for bkey in beats.keys():
			var variants: Dictionary = beats[bkey]
			for vkey in variants.keys():
				for o in variants[vkey].get("options", []):
					checked_opts += 1
					var r: Dictionary = o.get("r", {})
					if r.has("healAll") or r.has("repair"): bad_heals += 1
		check(checked_opts > 0 and bad_heals == 0, "Item 4: %s arc JSON checked %d options with 0 sector-entry healAll/repair" % [fac, checked_opts])
	var beat3_heals := 0
	for fac in c.TB.STORY_BEAT3.keys():
		for o in c.TB.STORY_BEAT3[fac]["o"]:
			var r: Dictionary = o.get("r", {})
			if r.has("healAll") or r.has("repair"): beat3_heals += 1
	check(beat3_heals == 0, "Item 4: STORY_BEAT3 active options have 0 healAll/repair entries")


func _test_item5_unified_mastery_and_finale() -> void:
	var tdoc = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	var cdoc = JSON.parse_string(FileAccess.get_file_as_string("res://campaign/data/campaign_tables.json"))
	check(not tdoc["tables"].has("MASTERY_XP") and not tdoc["tables"].has("CAPSTONE_MASTERY_XP"),
		"Item 5: MASTERY_XP and CAPSTONE_MASTERY_XP removed from tables.json")
	check(not cdoc["tables"].has("MASTERY_XP") and not cdoc["tables"].has("CAPSTONE_MASTERY_XP"),
		"Item 5: MASTERY_XP and CAPSTONE_MASTERY_XP removed from campaign_tables.json")

	var c := _fresh_campaign(404930)
	check(c.LINEAGE_XP.size() == 12 and int(c.LINEAGE_XP[5]) >= 50 and int(c.LINEAGE_XP[5]) <= 65 and int(c.LINEAGE_XP[11]) == 500,
		"Item 5: unified LINEAGE_XP has 12 levels (0..11), L5=%s (Run 2), cap=%s" % [str(c.LINEAGE_XP[5]), str(c.LINEAGE_XP[11])])

	# Default meta has no heirs / shadowPool; legacy saves with heirs / shadowPool migrate cleanly
	var dm := c.defaultMeta()
	check(not dm.has("heirs") and not dm.has("shadowPool"), "Item 5: defaultMeta omits heirs and shadowPool")
	var old_meta := c.defaultMeta()
	old_meta["heirs"] = {"voidsworn": "thale"}
	old_meta["shadowPool"] = {"voidsworn": 12.0}
	var mig_meta := c.migrateMeta(old_meta)
	check(not mig_meta.has("heirs") and not mig_meta.has("shadowPool"),
		"Item 5: migrateMeta strips legacy heirs and shadowPool cleanly")

	# Flat 25% share across all benched same-faction admirals, no nameHeir action
	c.META = c.migrateMeta(c.defaultMeta())
	c.META["admirals"]["vaelen"] = true
	c.newRun("vaelen", "ithar")
	c.RUN["stats"]["battles"] = 20
	c.endRun(false)
	var bench_ids: Array = c.shadowAdmirals("ithar", "vaelen")
	check(c.masteryXP("vaelen") == 20.0 and bench_ids.all(func(id): return is_equal_approx(c.masteryXP(id), 5.0)),
		"Item 5: flat 25%% share gives every benched same-faction admiral 5 XP on a 20 XP run")
	check(not c.screen_acts().any(func(a): return str(a[0]) == "nameHeir"),
		"Item 5: debrief exposes no nameHeir action")

	# Finale victory grants full combined payoff with ONE rewardNext button (no 3-way split)
	c.META = c.migrateMeta(c.defaultMeta())
	c.META["admirals"]["vex"] = true
	c.newRun("vex", "voidsworn")
	c.RUN["sector"] = 3
	c.RUN["stats"] = {"battles": 12, "elites": 2, "bosses": 2, "kills": 30, "lost": 0}
	c.rewardFlow({"cfg": {"kind": "boss", "node": "6-0"}, "kills": 4, "rounds": 5, "lost": [], "xp": []})
	check(c.modal_d != null and c.modal_d["kind"] == "victory" and bool(c.modal_d["data"].get("finale", false)),
		"Item 5: Sector 3 boss opens finale victory modal")
	var fin_acts := c.screen_acts().filter(func(a): return str(a[0]) == "rewardNext")
	check(fin_acts.size() == 1 and str(fin_acts[0][1]) == "",
		"Item 5: finale modal has ONE Continue rewardNext action (no 3-way split)")
	var ren_before := float(c.META["renown"])
	c.act("rewardNext")
	check(c.page["kind"] == "end", "Item 5: clicking finale Continue transitions straight to debrief")
	var carry: Dictionary = c.page["data"]["run"]["carry"]
	var expected_base_ren := c.runRenownOf(c.page["data"]["run"])
	check(is_equal_approx(float(c.META["renown"]) - ren_before, expected_base_ren + 40.0),
		"Item 5: finale victory awards full +40 Renown bonus")
	check(int(c.masteryLevel("vex")) == 4 and c.masteryXP("vex") >= 45.0,
		"Item 5: Run 1 Sector 3 victory reaches Level 4 (%s XP, doorstep of L5=%s)" % [str(c.masteryXP("vex")), str(c.LINEAGE_XP[5])])
	check(carry.has("victoryBonus") and int(carry["victoryBonus"]["ren"]) == 40 and int(carry["victoryBonus"]["flown"]) == 12 and int(carry["victoryBonus"]["bench"]) == 6,
		"Item 5: carry receipt records full combined victoryBonus (+40/+12/+6)")
	var vs_bench: Array = c.shadowAdmirals("voidsworn", "vex")
	check(vs_bench.all(func(id): return c.masteryXP(id) > 6.0),
		"Item 5: benched same-faction admirals receive 25%% share + 6 finale XP")
	# Run 2 crosses Level 5 (first Lineage tree pick by Run 2)
	c.newRun("vex", "voidsworn")
	c.RUN["stats"]["battles"] = 8
	c.endRun(false)
	check(int(c.masteryLevel("vex")) >= 5 and c.lineageCanPick("vex:A:0:0"),
		"Item 5: Run 2 unlocks first Lineage tree pick at Level 5 (%s XP >= %s)" % [str(c.masteryXP("vex")), str(c.LINEAGE_XP[5])])


func _test_item6_trimmed_legacy() -> void:
	var c := _fresh_campaign(404931)
	for removed in ["chest2", "chest3", "cmd2", "salvagers"]:
		check(not c.LEGACY.has(removed), "Item 6: trimmed Legacy excludes %s" % removed)
	check(c.LEGACY.has("chest1") and int(c.LEGACY["chest1"]["cost"]) == 35,
		"Item 6: single War chest (chest1) costs 35 renown")
	check(c.LEGACY.has("cmd1") and int(c.LEGACY["cmd1"]["cost"]) == 45,
		"Item 6: single Command authority (cmd1) costs 45 renown")

	# Legacy save migration folds chest2/chest3 -> chest1, cmd2 -> cmd1, drops salvagers
	var old_m := c.defaultMeta()
	old_m["unlocked"] = {"chest3": true, "cmd2": true, "salvagers": true, "u_carrier": true}
	var mig := c.migrateMeta(old_m)
	check(bool(mig["unlocked"].get("chest1", false)) and not mig["unlocked"].has("chest3"),
		"Item 6: migrateMeta collapses chest3 into chest1")
	check(bool(mig["unlocked"].get("cmd1", false)) and not mig["unlocked"].has("cmd2"),
		"Item 6: migrateMeta collapses cmd2 into cmd1")
	check(not mig["unlocked"].has("salvagers") and bool(mig["unlocked"].get("u_carrier", false)),
		"Item 6: migrateMeta removes salvagers while keeping hull unlocks")

	# Verify newRun bonuses: chest1 gives +100 credits (or biomass for Chorus), cmd1 gives +2 CP
	c.META = mig
	c.META["admirals"]["vex"] = true
	c.META["admirals"]["matriarch"] = true
	c.newRun("vex", "voidsworn")
	check(is_equal_approx(float(c.RUN["credits"]), 220.0),
		"Item 6: chest1 grants +100 starting credits (120 -> 220, got %s)" % str(c.RUN["credits"]))
	var base_cp := maxf(10.0, c.fleetCP() + 3.0)
	check(is_equal_approx(float(c.RUN["cpCap"]), base_cp + 2.0),
		"Item 6: cmd1 grants +2 CP cap (%s)" % str(c.RUN["cpCap"]))
	c.newRun("matriarch", "chorus")
	check(is_equal_approx(float(c.RUN["bio"]), 220.0) and is_equal_approx(float(c.RUN["credits"]), 0.0),
		"Item 6: Chorus chest1 grants +100 starting biomass (220 bio, 0 credits)")


func _run() -> void:
	_test_item1_mk_and_no_class_track()
	_test_item2_perks_and_batched_promotions()
	_test_item3_no_boon_decline_and_auto_salvage()
	_test_item4_unified_repair_overfeed_and_story()
	_test_item5_unified_mastery_and_finale()
	_test_item6_trimmed_legacy()
	print("pkg2a_4049_check: %d passed, %d failed" % [passed, fails])
	quit(1 if fails > 0 else 0)
