# Issue #4049 Package 2A: the six approved gameplay trims from the decision deck of Dec 16 2026.
#   1. Class refit tracks fold into the Mark (one 20% step for hull, shields and damage); an old classTrack save is refunded
#      and loads clean.
#   2. Captain perks are behavior-only and come at ranks 2 and 4; retired perks stay valid on old saves; Veteran officers start
#      at rank 2; the Mastery IV Flag captain stays two ranks up; promotions resolve on one batched card.
#   3. No protocol decline; a cash-only salvage is collected straight into the receipt, a refit or tow keeps the full choice.
#   4. One repair stop (an old "field" stop loads as the drydock) with full service, a stipend, and a crew drill that still
#      means something at full hull; no story choice heals.
#   5. One mastery bar per admiral (the capstone steps on top), the first lineage pick around 55 XP, a flat 25% bench share,
#      old heirs and shadow pools dropped, one finale payoff.
#   6. One War chest; War chest II and III and Recovery crews refunded on old profiles; Command authority I and II kept.
# Headless:
#   godot --headless --path godot --script res://campaign/test/pkg2a_4049_check.gd
extends SceneTree
@warning_ignore_start("inference_on_variant", "untyped_declaration", "unsafe_property_access", "unsafe_method_access", "unsafe_cast", "unsafe_call_argument", "return_value_discarded")

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CaptainData := preload("res://rules/captain_data.gd")
const Ledger := preload("res://ui/campaign/debrief_ledger.gd")

const RETIRED_PERKS := ["gunnery", "killer", "ironhull", "helm", "deflector", "stubborn"]
const KEPT_PERKS := ["steady", "broad", "lanceadept", "rapid", "wing", "hunter", "laststand", "flanker"]
const OLD_NAMES := ["Voidsworn", "Hegemony", "Corsair", "Ithar", "Deathless", "Nemesis"]

var fails := 0
var passed := 0
var rules_tables: Dictionary = {}
var campaign_tables: Dictionary = {}


func _initialize() -> void:
	GUARD.arm(self, "pkg2a_4049_check", 180.0)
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


# A saved game, edited as an older build would have written it, then reopened on a fresh campaign.
func _reopen(c: Campaign, edit: Callable) -> Campaign:
	var saved = JSON.parse_string(c.save_text())
	edit.call(saved)
	var d := Campaign.new()
	d.load_tables()
	d.persist_on = false
	d.fixed_clock = true
	d.load_save_text(JSON.stringify(saved))
	d.titleScreen()
	d.act("continueRun")
	return d


func _no_old_names(text: String, what: String) -> void:
	var hits := OLD_NAMES.filter(func(w): return text.contains(w))
	check(hits.is_empty(), "Option A names: %s uses no retired name %s" % [what, str(hits)])


func _directorate(c: Campaign, cls: String) -> String:
	for id in c.HULLS:
		if c.HULLS[id].get("fac") == "hegemony" and str(c.HULLS[id].get("cls")) == cls and c.factionGate("hegemony", id) == null:
			return id
	return ""


func _victory(c: Campaign, wrecks: Array) -> void:
	var node = c.RUN["map"]["cols"][0][0]
	node["rw"] = {"k": "cred"}
	c.RUN["pos"] = node["id"]; c.RUN["curNode"] = node["id"]
	c.rewardFlow({"cfg": {"kind": "battle", "node": node["id"]}, "kills": wrecks.size(), "rounds": 4, "lost": [], "xp": [], "wrecks": wrecks})


func _enter_stop(c: Campaign, kind: String) -> Dictionary:
	var n = c.RUN["map"]["cols"][0][0]
	n["type"] = kind
	c.mapScreen()
	c.act("enterNode", n["id"])
	return n


func _live(c: Campaign, act: String) -> Array:
	return c.screen_acts().filter(func(a): return a[0] == act and a[2] == 1).map(func(a): return str(a[1]))


# ---------------------------------------------------------------- 1. the Mark absorbs the class refit tracks
func _test_mk_merge() -> void:
	var c := _fresh()
	check(is_equal_approx(API.RulesScript.MK_STEP, 0.2) and is_equal_approx(c.MK_STEP, 0.2), "item 1: one Mark step of 20%, owned by the rules")
	c.newRun("vex", "voidsworn")
	var s: Dictionary = c.RUN["fleet"][0].duplicate(true)
	s["mk"] = 1; var d1 = c.derive(s)
	s["mk"] = 2; var d2 = c.derive(s)
	s["mk"] = 3; var d3 = c.derive(s)
	check(is_equal_approx(float(d2["dmg"]) - float(d1["dmg"]), 0.2) and is_equal_approx(float(d3["dmg"]) - float(d1["dmg"]), 0.4),
		"item 1: each Mark adds 20% weapon damage (%s, %s, %s)" % [str(d1["dmg"]), str(d2["dmg"]), str(d3["dmg"])])
	check(float(d1["maxHp"]) < float(d2["maxHp"]) and float(d2["maxHp"]) < float(d3["maxHp"]) and float(d1["shMax"]) <= float(d2["shMax"]),
		"item 1: each Mark raises max hull and never lowers shields")
	for name in ["buyClassTrack", "ACT_buyTrack", "classTrack", "classTrackCost"]:
		check(not c.has_method(name), "item 1: the class refit purchase %s is gone" % name)
	check(not rules_tables.has("CLASS_TRACK_MAX") and not campaign_tables.has("CLASS_TRACK_MAX"), "item 1: neither table keeps a class track cap")
	# an older save that bought two levels of a class track: 60 + 110 credits come back, the save loads, a toast says why
	c.mapScreen(); c.saveRun()
	var run_credits := float(c.SAVED_RUN["credits"])
	var cls := str(c.HULLS[c.RUN["fleet"][0]["tpl"]]["cls"])
	var d := _reopen(c, func(saved): saved["run"]["classTrack"] = {cls: 2})
	check(d.RUN != null and is_equal_approx(float(d.RUN["credits"]), run_credits + 170.0), "item 1: an old classTrack save refunds 60 + 110 credits (%s to %s)" % [str(run_credits), str(d.RUN["credits"] if d.RUN != null else null)])
	check(d.RUN != null and not d.RUN.has("classTrack") and not d.RUN.has("_trackRefund"), "item 1: the old track leaves no state behind")
	check(d.toasts.any(func(t): return str(t).begins_with("Class refits are part of Marks now")), "item 1: the refund is explained once on Continue")
	check(d.RUN != null and d.RUN["fleet"].all(func(sh): return float(sh["hp"]) <= float(d.derive(sh)["maxHp"])), "item 1: no ship keeps hull above its new maximum")
	# the Chorus refund lands in biomass
	var ch := _fresh(4050)
	ch.newRun("matriarch", "chorus"); ch.mapScreen(); ch.saveRun()
	var bio := float(ch.SAVED_RUN.get("bio", 0.0))
	var chd := _reopen(ch, func(saved): saved["run"]["classTrack"] = {"Frigate": 1})
	check(chd.RUN != null and is_equal_approx(float(chd.RUN.get("bio", 0.0)), bio + 60.0) and float(chd.RUN.get("credits", 0.0)) == 0.0,
		"item 1: a Chorus class track refund is paid in biomass")


# ---------------------------------------------------------------- 2. captain perks at ranks 2 and 4
func _test_captain_perks() -> void:
	var c := _fresh()
	var offer: Array = CaptainData.offer_ids(c.PERKS)
	for id in RETIRED_PERKS:
		check(c.PERKS.has(id) and c.PERKS[id].get("retired", false) and not offer.has(id), "item 2: %s stays in PERKS for old saves but is never offered" % id)
	for id in KEPT_PERKS:
		check(offer.has(id) and not c.PERKS[id].get("retired", false), "item 2: behavior perk %s is still offered" % id)
	check(rules_tables["PERKS"] == campaign_tables["PERKS"], "item 2: both tables retire the same perks")
	check(CaptainData.VET_RANK == 2 and c.PERK_RANKS == [2, 4], "item 2: perks at ranks 2 and 4, veterans at rank 2")
	var due := []
	for r in range(5): due.append(c.perksDueAt(r))
	check(due == [0, 0, 1, 1, 2], "item 2: perks due by rank %s" % str(due))
	c.newRun("vex", "voidsworn")
	var s: Dictionary = c.RUN["fleet"][0]
	s["cap"]["rank"] = 0.0; s["cap"]["xp"] = 0.0; s["cap"]["pending"] = 0.0
	var seen := []
	for want in c.RANK_XP.slice(1):
		c.addXp(s, float(want) - float(s["cap"]["xp"]))
		seen.append([int(s["cap"]["rank"]), int(s["cap"]["pending"])])
	check(seen == [[1, 0], [2, 1], [3, 1], [4, 2]], "item 2: addXp adds a pending perk only on reaching ranks 2 and 4 %s" % str(seen))
	# an old save holding a retired perk keeps it, and the ship still derives
	s["cap"]["perks"] = ["gunnery", "steady"]
	c.mapScreen(); c.saveRun()
	var d := _reopen(c, func(_saved): pass)
	var kept: Array = d.RUN["fleet"][0]["cap"]["perks"] if d.RUN != null else []
	check(kept.has("gunnery") and kept.has("steady"), "item 2: a save holding a retired perk keeps it on load (%s)" % str(kept))
	# Veteran officers: every starting captain at rank 2 with one perk
	var v := _fresh()
	v.META["unlocked"]["vets"] = true
	v.newRun("vex", "voidsworn")
	check(v.RUN["fleet"].all(func(sh): return int(sh["cap"]["rank"]) == 2 and float(sh["cap"]["xp"]) == float(v.RANK_XP[2]) and sh["cap"]["perks"].size() == 1),
		"item 2: Veteran officers start every captain at rank 2 with one perk")
	check(v.RUN["fleet"].all(func(sh): return sh["cap"]["perks"].all(func(p): return not v.PERKS[p].get("retired", false))), "item 2: a veteran's perk is a behavior perk")
	# Mastery IV Flag captain: the flagship at Mk II, its captain two ranks up with every perk earned on the way
	for vets in [false, true]:
		var f := _fresh()
		f.META["unlocked"]["vets"] = vets
		f.META["mastery"]["vex"] = float(f.LINEAGE_XP[4])
		f.newRun("vex", "voidsworn")
		var flag = f.flagshipOf()
		var rank := 4 if vets else 2
		check(flag != null and float(flag["mk"]) >= 2.0 and int(flag["cap"]["rank"]) == rank and flag["cap"]["perks"].size() == f.perksDueAt(rank),
			"item 2: Flag captain (vets %s) starts at Mk II, rank %d with %d perks" % [str(vets), rank, f.perksDueAt(rank)])
	# promotions resolve together: a crew drill that takes the whole fleet over rank 2 opens one card
	var p := _fresh()
	p.newRun("vex", "voidsworn")
	for sh in p.RUN["fleet"]:
		sh["cap"]["rank"] = 1.0; sh["cap"]["xp"] = float(p.RANK_XP[2]) - 1.0; sh["cap"]["pending"] = 0.0
	_enter_stop(p, "drydock")
	p.act("repairStop", "drill")
	check(p.modal_d != null and p.modal_d["kind"] == "promotions" and p.modal_d["data"]["ships"].size() == p.RUN["fleet"].size(),
		"item 2: every captain the drill promotes is on one promotions card")


# ---------------------------------------------------------------- 3. no decline; cash-only salvage collects itself
func _test_boon_and_salvage() -> void:
	var c := _fresh()
	for name in ["ACT_boonDecline", "boonDeclineCred"]:
		check(not c.has_method(name), "item 3: %s is gone" % name)
	c.newRun("vex", "voidsworn")
	c.RUN["patrons"] = ["star", "storm", "iron", "ember"]
	c.mapScreen()
	c.RUN["credits"] = 999
	c.RUN["reward"] = {"kind": "elite", "stage": "pick", "rw": {"k": "boon", "p": "star", "min": 1}}
	c.show_page("battle", {}, [])
	c.resumeReward()
	var acts: Array = c.modal_d["acts"].map(func(a): return a[0]) if c.modal_d != null else []
	check(c.modal_d != null and c.modal_d["kind"] == "boon" and acts.has("boonReroll") and not acts.has("boonDecline"), "item 3: the protocol offer has Reroll and no Decline %s" % str(acts))
	var credits := float(c.RUN["credits"])
	c.act("boonDecline")
	check(float(c.RUN["credits"]) == credits and c.modal_d != null and c.modal_d["kind"] == "boon", "item 3: the retired decline action pays nothing and closes nothing")
	# cash-only wrecks: the best scrap is collected into the victory receipt, no salvage stage
	var s := _fresh(1402)
	s.newRun("vex", "voidsworn")
	s.mapScreen()
	var before := float(s.RUN["credits"])
	_victory(s, [{"name": "Meridian picket", "tpl": _directorate(s, "Frigate"), "fac": "hegemony", "cp": 1, "cause": "melt", "by": "test"}])
	var rw = s.RUN.get("reward")
	var line := str(rw["victory"].get("salvage", "")) if rw is Dictionary and rw.get("victory") is Dictionary else ""
	check(rw is Dictionary and rw.get("stage") != "salvage" and s.W.get("wrecks", []).is_empty() and line.begins_with("Salvage: the Meridian picket"),
		"item 3: a scrap-only wreck is collected into the receipt (%s)" % line)
	check(float(s.RUN["credits"]) > before, "item 3: the collected scrap reaches the purse")
	check(s.salvageIsCashOnly([{"yield": {"cred": 10}}]) and not s.salvageIsCashOnly([{"yield": {"cred": 10, "mod": "prow"}}])
		and not s.salvageIsCashOnly([{"yield": {"cred": 10, "tow": true}}]) and not s.salvageIsCashOnly([]), "item 3: only cash or biomass yields count as cash-only")
	# a wreck with a refit keeps the whole salvage choice
	var m := _fresh(1402)
	m.newRun("vex", "voidsworn")
	m.mapScreen()
	var tpl := _directorate(m, "Destroyer")
	_victory(m, [{"name": "Cordon destroyer", "tpl": tpl, "fac": "hegemony", "cp": m.HULLS[tpl]["cp"], "cause": "blast", "wk": ["lance"], "by": "test"}])
	var mw: Array = m.W.get("wrecks", [])
	check(not mw.is_empty() and m.screen_acts().any(func(a): return a[0] == "takeSalvage" and str(a[1]).ends_with(":mod")), "item 3: a refit wreck keeps the full salvage choice")


# ---------------------------------------------------------------- 4. one repair stop with a real full-hull order
func _test_repair_stop() -> void:
	var c := _fresh()
	check(not campaign_tables["NODE_INFO"].has("field") and not campaign_tables["SERVICE_STOPS"].has("field"), "item 4: no field stop in the node tables")
	_no_old_names(str(campaign_tables["NODE_INFO"]["drydock"]), "the repair stop's map text")
	c.newRun("vex", "voidsworn")
	for sh in c.RUN["fleet"]: sh["hp"] = floor(float(c.derive(sh)["maxHp"]) / 2.0)
	var n := _enter_stop(c, "drydock")
	var live := _live(c, "repairStop")
	check(c.modal_d != null and c.modal_d["kind"] == "repair_stop" and live == ["service", "stipend", "drill"], "item 4: a damaged fleet sees service, stipend and drill %s" % str(live))
	var opts: Array = c.modal_d["data"]["options"]
	check(opts.size() == 3 and float(opts[0]["hp"]) > float(opts[1]["hp"]) and float(opts[1]["hp"]) > 0.0 and int(opts[1]["credits"]) == c.REPAIR_STOP_STIPEND and int(opts[2]["xp"]) == c.REPAIR_DRILL_XP,
		"item 4: full service repairs most, the stipend half with %d credits, the drill gives %d XP" % [c.REPAIR_STOP_STIPEND, c.REPAIR_DRILL_XP])
	# an older save parked on a field stop loads as this one stop
	var d := _reopen(c, func(saved):
		for col in saved["run"]["map"]["cols"]:
			for nd in col:
				if nd["id"] == n["id"]: nd["type"] = "field")
	check(d.findNode(n["id"])["type"] == "drydock" and d.modal_d != null and d.modal_d["kind"] == "repair_stop", "item 4: an old field stop loads as the repair stop")
	# at full hull the drill is the live order, and it means something
	var f := _fresh(4051)
	f.newRun("vex", "voidsworn")
	_enter_stop(f, "drydock")
	var flive := _live(f, "repairStop")
	check(f.modal_d != null and f.modal_d["data"].get("full", false) and not flive.has("service") and flive.has("drill"), "item 4: a full-hull fleet gets the drill, not an empty repair %s" % str(flive))
	var hp_before: Array = f.RUN["fleet"].map(func(sh): return float(sh["hp"]))
	var xp_before: Array = f.RUN["fleet"].map(func(sh): return float(sh["cap"]["xp"]))
	f.act("repairStop", "drill")
	var ok := true
	for i in f.RUN["fleet"].size():
		ok = ok and float(f.RUN["fleet"][i]["hp"]) == hp_before[i] and float(f.RUN["fleet"][i]["cap"]["xp"]) == xp_before[i] + f.REPAIR_DRILL_XP
	check(ok and f.toasts.any(func(t): return str(t).begins_with("Crew drill: every captain gains 20 experience")), "item 4: the drill gives every captain 20 XP, repairs nothing, and says so")
	# no story choice heals; the replaced choices pay real run modifiers
	var sb3_ok := true
	var shifted := 0
	for fac in campaign_tables["STORY_BEAT3"]:
		var row = campaign_tables["STORY_BEAT3"][fac]
		if not (row is Dictionary): continue
		for key in ["o", "legacy_o"]:
			for o in row.get(key, []):
				var r = o.get("r") if o is Dictionary else null
				if r is Dictionary and r.has("healAll"): sb3_ok = false
				if r is Dictionary and (r.has("power") or r.has("dmgPctUp")): shifted += 1
	check(sb3_ok and shifted >= 10, "item 4: no Sector III story choice heals; %d choices carry a next-battle modifier" % shifted)
	check(rules_tables["STORY_BEAT3"] == campaign_tables["STORY_BEAT3"], "item 4: both tables carry the same Sector III story choices")
	for fac in ["chorus", "deathless", "hegemony", "voidsworn", "corsair", "ithar"]:
		var path := "res://story/data/arcs/%s.json" % fac
		if not FileAccess.file_exists(path): continue
		var text := FileAccess.get_file_as_string(path)
		check(not text.contains("\"healAll\""), "item 4: the %s story arc has no heal outcome" % fac)


# ---------------------------------------------------------------- 5. one mastery bar and the flat bench share
func _test_mastery_bar() -> void:
	var c := _fresh()
	var bar: Array = c.LINEAGE_XP
	var rising := true
	for i in range(1, bar.size()): rising = rising and float(bar[i]) > float(bar[i - 1])
	check(bar.size() == 12 and rising and c.CAPSTONE_LEVEL == 8 and float(bar[8]) == 165.0, "item 5: one rising 12-step bar, capstone level 8 at 165 XP %s" % str(bar))
	var first_pick: int = c.MASTERY_PERKS.size()
	check(float(bar[first_pick]) >= 50.0 and float(bar[first_pick]) <= 65.0 and str(c.masteryPerk(first_pick)["n"]) == "Lineage choice",
		"item 5: the first lineage pick is level %d at %s XP" % [first_pick, str(bar[first_pick])])
	check(rules_tables["LINEAGE_XP"] == campaign_tables["LINEAGE_XP"], "item 5: both tables share the one bar")
	for k in ["MASTERY_XP", "CAPSTONE_MASTERY_XP"]:
		check(not rules_tables.has(k) and not campaign_tables.has(k), "item 5: %s is gone from both tables" % k)
	check(is_equal_approx(c.capstoneMasteryXP(1), float(bar[9])) and is_equal_approx(c.capstoneMasteryXP(3), float(bar[11])), "item 5: the capstone steps are the bar's top three thresholds")
	c.META["mastery"]["vaelen"] = float(bar[11]) + 50.0
	check(c.masteryLevel("vaelen") == c.CAPSTONE_LEVEL, "item 5: without a capstone the bar waits at level 8")
	check(is_equal_approx(c.BENCH_SHARE, 0.25), "item 5: a flat 25% bench share")
	c.META = c.migrateMeta(c.defaultMeta())
	var award: Dictionary = c.awardLineageXP("vex", "voidsworn", 20.0)
	check(is_equal_approx(float(award["mxGain"]), 20.0) and award["shadow"].size() == c.benchAdmirals("voidsworn", "vex").size()
		and award["shadow"].all(func(r): return is_equal_approx(float(r["xp"]), 5.0) and is_equal_approx(float(r["rate"]), 0.25)),
		"item 5: the flown admiral takes 20 XP and every benched admiral 5")
	check(not c.has_method("ACT_nameHeir") and not c.has_method("nameHeir") and not c.has_method("shadowAdmirals"), "item 5: no heir pick")
	var old := c.defaultMeta()
	old["heirs"] = {"voidsworn": "malek"}; old["shadowPool"] = {"voidsworn": 30}; old["mastery"] = {"malek": 12.0}
	check(c.saneMeta(old.duplicate(true)), "item 5: an old profile with heirs and a shadow pool still passes the profile check")
	var m: Dictionary = c.migrateMeta(old)
	check(not m.has("heirs") and not m.has("shadowPool") and float(m["mastery"]["malek"]) == 12.0, "item 5: the heir and pool are dropped without a payout")
	check(c.VICTORY_REWARDS.size() == 1 and c.VICTORY_REWARDS.has(c.VICTORY_REWARD_ID), "item 5: one combined finale payoff")
	_no_old_names(str(c.VICTORY_REWARDS) + Ledger.BENCH_RULE, "the finale payoff and the bench rule")


# ---------------------------------------------------------------- 6. Legacy trimmed
func _test_legacy() -> void:
	var c := _fresh()
	for id in ["chest2", "chest3", "salvagers"]:
		check(not c.LEGACY.has(id), "item 6: %s is off the Legacy list" % id)
	check(c.LEGACY.has("chest1") and str(c.LEGACY["chest1"]["n"]) == "War chest" and c.WAR_CHEST == 150, "item 6: one War chest of 150")
	check(c.LEGACY.has("cmd1") and c.LEGACY.has("cmd2"), "item 6: Command authority I and II stay")
	check(rules_tables["LEGACY"] == campaign_tables["LEGACY"], "item 6: both tables share the Legacy list")
	_no_old_names(str(c.LEGACY["chest1"]) + str(c.LEGACY["vets"]) + str(c.MASTERY_PERKS[4]), "the War chest, Veteran officers and Flag captain text")
	c.newRun("vex", "voidsworn")
	var base := float(c.RUN["credits"])
	var w := _fresh()
	w.META["unlocked"]["chest1"] = true
	w.newRun("vex", "voidsworn")
	check(float(w.RUN["credits"]) == base + 150.0, "item 6: the War chest adds 150 starting credits")
	var wc := _fresh()
	wc.META["unlocked"]["chest1"] = true
	wc.newRun("matriarch", "chorus")
	check(float(wc.RUN.get("bio", 0.0)) == base + 150.0 and float(wc.RUN["credits"]) == 0.0, "item 6: a Chorus War chest is biomass")
	var cm := _fresh()
	cm.newRun("vex", "voidsworn")
	var cap0 := float(cm.RUN["cpCap"])
	var cm2 := _fresh()
	cm2.META["unlocked"]["cmd1"] = true; cm2.META["unlocked"]["cmd2"] = true
	cm2.newRun("vex", "voidsworn")
	check(float(cm2.RUN["cpCap"]) == cap0 + 4.0, "item 6: Command authority I and II still add 2 command points each")
	var old := c.defaultMeta()
	old["renown"] = 10
	old["unlocked"] = {"chest1": true, "chest2": true, "chest3": true, "salvagers": true}
	var m: Dictionary = c.migrateMeta(old)
	check(float(m["renown"]) == 155.0 and m["unlocked"].keys() == ["chest1"], "item 6: an old profile is refunded 40 + 65 + 40 renown and keeps the War chest")
	var again: Dictionary = c.migrateMeta(m)
	check(float(again["renown"]) == 155.0, "item 6: the refund is paid once")


func _run() -> void:
	var r = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	var t = JSON.parse_string(FileAccess.get_file_as_string("res://campaign/data/campaign_tables.json"))
	rules_tables = r["tables"] if r is Dictionary else {}
	campaign_tables = t["tables"] if t is Dictionary else {}
	check(not rules_tables.is_empty() and not campaign_tables.is_empty(), "both table files parse")
	_test_mk_merge()
	_test_captain_perks()
	_test_boon_and_salvage()
	_test_repair_stop()
	_test_mastery_bar()
	_test_legacy()
	print("pkg2a_4049_check: %s (%d passed, %d failed)" % ["PASS" if fails == 0 else "FAIL", passed, fails])
	quit(0 if fails == 0 else 1)
