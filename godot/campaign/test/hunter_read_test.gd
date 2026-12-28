# Issue 364: a Hunter reader asks the campaign instead of the cached "hunter" field, so an old commander cannot reach a
# story or battle screen. Headless:
#   godot --headless --path godot --script res://campaign/test/hunter_read_test.gd
# Fixtures come from the real functions only: the same start-run clicks as hunter_scenarios.gd, the campaign's own boss
# advance (afterBattle), and the real save and load path. Nothing here types a run, a registry or an assignment.
#
# What it proves:
#   1. After a real advance into sector 2, the story layer (arc_context, the card context) names the sector 2 commander,
#      not the sector 1 one, and asking does not change the registry, the PRNG or the cache.
#   2. A run saved after the advance and loaded through the real continue path still reads the sector 2 commander.
#   3. The four readers in story.gd and battle.gd source call the campaign read, not run.get("hunter") / Bs.get("hunter") at
#      those sites. The behaviour in 1 already holds on main because afterBattle resolves the incoming commander at
#      campaign.gd:2977; this source row is what fails on main first, and the job's fallback says to state that plainly.
extends SceneTree
const BattleAPI = preload("res://rules/battle_api.gd")
const JSM = BattleAPI.JSM
const CampaignScript = preload("res://campaign/campaign.gd")
const Story = preload("res://story/story.gd")
const Tokens = preload("res://story/tokens.gd")
const HudModel = preload("res://ui/battle/hud_model.gd")
var C
var fails := 0
var lines: Array = []


func check(ok: bool, what: String) -> void:
	if ok:
		lines.append("PASS " + what)
	else:
		fails += 1
		lines.append("FAIL " + what)


func fresh(seed: int) -> void:
	C.UID = 1; C.rng.rnd_seed(seed); C.META = C.defaultMeta(); C.META["backfilled"] = 1; C.META["wonFix41"] = 1; C.SAVED_RUN = null; C.RUN = null; C.B = null; C.tel_log = []
	C.picked_admiral = "vex"; C.picked_faction = "sunward"; C.run_opt = {"alt": false, "cmdAlt": false, "heat": []}
	C.titleScreen(); C.act("newRunScreen"); C.act("startRun")


func _init() -> void:
	C = CampaignScript.new()
	var err = C.load_tables()
	if err != "": printerr(err); quit(1); return
	check(C.hunterGender("meridian", "Maren Bauer") == "f", "a legacy Directorate rival keeps her pronoun")
	check(C.hunterGender("meridian", "Annika Bauer") == "f", "the new Directorate name has the same pronoun")
	C.fixed_clock = true
	fresh(102)   # A commander who can die on the first kill.
	C.act("pickAspect", C.W["aspOffer"][0]); C.act("closeModal")
	var N1 = C.hunterRead()
	var f1 = str(C.RUN["hunterAssign"][0])
	check(N1 is Dictionary and str(N1.get("fac", "")) == f1, "sector 1: the campaign read is the sector 1 commander (" + f1 + ")")

	# Kill the first commander so the stale HUD fixture and the incoming Hunter really differ.
	C.hunterAfterBattle("win", true)
	check(N1.dead, "the first commander's death opens the next slot")
	# Advance into sector 2 through the campaign's own boss path. W["rewardCfg"] is the transient the boss reward screen
	# hands afterBattle; the sector counter, the registry and the commander are all made by campaign.gd itself.
	C.W["rewardCfg"] = {"kind": "boss"}
	C.afterBattle()
	var f2 = str(C.RUN["hunterAssign"][1])
	var reg = C.RUN["hunters"]
	check(int(C.RUN["sector"]) == 2, "the real boss advance moved the run to sector 2")
	check(f1 != f2 and reg.has(f2) and reg[f2] is Dictionary, "the campaign built the sector 2 successor (" + f2 + ")")

	# Ask the story layer, before any further campaign call, for the commander it will name.
	var reg_n = reg.size()
	var rng0 = C.rng.rng_s
	var cache0 = C.RUN.get("hunter")
	var S = Story.new()
	S.C = C
	var ctx: Dictionary = S.arc_context(C.RUN)
	var got = ctx.get("hunter")
	check(got is Dictionary and str(got.get("fac", "")) == f2, "story arc context asks the campaign and gets the sector 2 commander (" + f2 + ")")
	check(got is Dictionary and str(got.get("name", "")) == str(reg[f2].get("name", "")), "the sector 2 commander's name reaches the story context")
	var rival: String = S._fill("{rival}", C.RUN)
	S.free()
	check(rival == Tokens.full_name(reg[f2]), "the story text reader names the sector 2 commander: " + rival)
	check(reg.size() == reg_n and C.rng.rng_s == rng0 and is_same(C.RUN.get("hunter"), cache0), "asking for the Hunter changed nothing: registry, PRNG and the RUN.hunter alias are as they were")

	# A save written after the advance loads and reads the same commander through the real continue path.
	# Old saves keep the hunter they rolled, even after a name leaves the pool.
	reg[f2]["name"] = "Krag Ironclaw"
	var historical: Dictionary = reg[f2].duplicate(true)
	C.saveRun()
	C.ACT_continueRun()
	var loaded = C.hunterRead()
	check(loaded == historical and C.hunterFull(loaded).contains("Krag Ironclaw"), "Continue preserves a retired hunter name and progress")
	check(loaded is Dictionary and str(loaded.get("fac", "")) == f2, "a save written after the advance loads and still reads the sector 2 commander (" + f2 + ")")
	check(is_same(C.RUN.get("hunter"), loaded), "the RUN.hunter alias is kept, as the job asks")

	# Behavioral HUD guard (issue 4099): a stale Bs["hunter"] (and even a stale RUN["hunter"]) must never beat the
	# active commander resolved from RUN, while non-Hunter battles still return {} and nothing is mutated.
	var api = BattleAPI.new()
	var api_err: String = api.load_rules()
	check(api_err == "", "battle API loads rules for HUD Hunter check")
	if api_err == "":
		api.new_battle_scenario("s1", 4093)
		var R = api.R
		R.RUN = C.RUN.duplicate(true)
		check(HudModel.hunter_info(R, R.TB).is_empty(), "HUD Hunter block stays empty on a non-Hunter campaign battle")
		R.RUN["hunter"] = N1.duplicate(true)
		R.B["hunter"] = N1.duplicate(true)
		var snap := var_to_str([R.B, R.RUN])
		var hud_sec2: Dictionary = HudModel.hunter_info(R, R.TB)
		var want_sec2 = C.hunterRead(R.RUN)
		check(var_to_str([R.B, R.RUN]) == snap, "HUD Hunter read mutates neither battle nor run")
		check(hud_sec2.get("name", "") == C.hunterFull(want_sec2) and hud_sec2.get("name", "") != C.hunterFull(N1),
			"HUD Hunter block reads live sector 2 commander (%s) despite stale Bs.hunter (%s)" % [str(hud_sec2.get("name", "")), C.hunterFull(N1)])
		# Legacy pre-registry save (no hunterAssign): RUN["hunter"] still overrides a stale Bs["hunter"].
		var legacy_new := {"title": "Lord", "name": "New", "fac": "hullbreakers", "adapt": [], "weak": ["flank"], "revealed": ["flank"]}
		var legacy_old := {"title": "Lord", "name": "Old", "fac": "sunward", "adapt": [], "weak": ["ion"], "revealed": ["ion"]}
		R.RUN = {"fleet": [], "hunter": legacy_new}
		R.B["hunter"] = legacy_old
		var hud_legacy: Dictionary = HudModel.hunter_info(R, R.TB)
		var camp_legacy = C.hunterRead(R.RUN)
		check(hud_legacy.get("name", "") == C.hunterFull(camp_legacy) and hud_legacy.get("name", "") == "Lord New",
			"HUD Hunter block matches hunterRead on pre-registry run (%s, not stale Old)" % str(hud_legacy.get("name", "")))
		# Mid-battle newly revealed weaknesses in Bs["hunterFound"] surface when Bs["hunter"] matches the active commander.
		var live_h := {"title": "Warlord", "name": "Vex", "fac": "hullbreakers", "adapt": [], "weak": ["flank", "ion"], "revealed": ["flank"]}
		R.RUN = {"fleet": [], "hunter": live_h}
		R.B["hunter"] = live_h.duplicate(true)
		R.B["hunterFound"] = ["ion"]
		var hud_found: Dictionary = HudModel.hunter_info(R, R.TB)
		check((hud_found.get("weak", []) as Array).size() == 2 and (live_h["revealed"] as Array).size() == 1,
			"HUD Hunter block surfaces mid-battle hunterFound without mutating RUN")

	# The readers themselves: the sites in story.gd, battle.gd, and hud_model.gd (moved from battle.gd in #4093)
	# must ask the campaign / canonical run resolver, not read the cached field directly.
	var story_src := FileAccess.get_file_as_string("res://story/story.gd")
	var battle_src := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")
	var hud_model_src := FileAccess.get_file_as_string("res://ui/battle/hud_model.gd")
	check(not story_src.contains("var hunter = run.get(\"hunter\")"), "story.gd lines 141 and 295 no longer read run.get(\"hunter\")")
	check(not story_src.contains("\"hunter\": run.get(\"hunter\")"), "story.gd line 261 no longer reads run.get(\"hunter\")")
	check(not battle_src.contains("_jt(Bs.get(\"hunter\"))") and not battle_src.contains("Bs[\"hunter\"][\"weak\"]") and not battle_src.contains("var N = r.B.get(\"hunter\")"),
		"battle.gd's Hunter blocks no longer read the battle's cached copy")
	check(not hud_model_src.is_empty() and not hud_model_src.contains("var N = Bs.get(\"hunter\")") and hud_model_src.contains("var N = active_hunter(R)"),
		"hud_model.gd's Hunter block resolves the canonical active Hunter instead of raw Bs.get(\"hunter\")")

	for l in lines:
		print(l)
	print("stale read through the campaign's own sector advance: not reproduced end to end, because afterBattle resolves the incoming commander at campaign.gd:2977; the reader change is kept anyway, as the job allows")
	print("Hunter read: " + ("PASS" if fails == 0 else "FAIL (%d)" % fails))
	quit(0 if fails == 0 else 1)
