extends SceneTree
# Job 7 step 14: capstone mastery in the Godot campaign. A chosen level 8 evolution deepens through levels 9 to 11 of the
# one mastery bar (issue 4049 Package 2A: LINEAGE_XP holds all 11 levels).
# The effect texts are placeholders until the tree pack carries them.
#   godot --headless --path godot --script res://campaign/test/capstone_mastery_test.gd
const Campaign = preload("res://campaign/campaign.gd")
var failures := 0

func check(value, message: String) -> void:
	if not value:
		failures += 1
		printerr("FAIL: " + message)

func evo(c, id: String) -> void:
	if not (c.META.get("lineage") is Dictionary): c.META["lineage"] = {}
	c.META["lineage"][id] = {"picks": ["A:0:0", "B:0:0", "C:0:0"], "capstone": 0, "respecs": 0}

func _init() -> void:
	var c = Campaign.new()
	var error = c.load_tables()
	if error != "":
		printerr(error); quit(1); return
	c.fixed_clock = true

	# Issue 4049 Package 2A: capstone mastery is levels 9 to 11 of the one bar (LINEAGE_XP), read from the table
	var L: Array = c.LINEAGE_XP
	var lv8 := float(L[8]); var cm1 := float(L[9]); var cm2 := float(L[10]); var cm3 := float(L[11])
	check(L.size() == 12, "one bar of 11 levels")
	# a line at the first capstone step on its chosen evolution shows mastery level 9 (capstone mastery 1) and its effect
	c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = cm1; evo(c, "vaelen")
	check(c.masteryLevel("vaelen") == 9, "the one bar reads level 9 at the first capstone step")
	check(c.capstoneMasteryLevel("vaelen") == 1, "the first capstone step is capstone mastery 1")
	check(is_equal_approx(c.masteryXPCap("vaelen"), cm3), "a chosen evolution opens the cap to the top of the bar")
	check(c.capstoneMasteryPerk(1) != null and str(c.capstoneMasteryPerk(1)["d"]).length() > 0, "mastery 1 has an effect line")
	check(c.masteryPerk(9) == c.capstoneMasteryPerk(1), "level 9 of the bar is capstone mastery 1")
	c.act("lineage", "vaelen")
	check(c.page.get("kind") == "lineage", "the lineage screen builds")

	# XP below level 8 cannot buy mastery
	c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = lv8 - 1.0
	check(not c.lineagePick("vaelen:cap:0"), "no evolution below level 8")
	check(c.capstoneMasteryLevel("vaelen") == 0, "no mastery below the evolution")
	check(is_equal_approx(c.masteryXPCap("vaelen"), lv8), "an unmet line still caps at level 8")
	c.META["mastery"]["vaelen"] = cm1
	check(c.capstoneMasteryLevel("vaelen") == 0 and c.masteryLevel("vaelen") == 8, "XP alone cannot buy mastery without the evolution")

	# the three thresholds
	for pair in [[0.0, 0], [cm1 - 1.0, 0], [cm1, 1], [cm2 - 1.0, 1], [cm2, 2], [cm3 - 1.0, 2], [cm3, 3], [cm3 + 300.0, 3]]:
		c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = float(pair[0]); evo(c, "vaelen")
		check(c.capstoneMasteryLevel("vaelen") == pair[1], "capstone mastery threshold " + str(pair[0]))
	c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = cm1; evo(c, "vaelen")
	check(float(c.capstoneMasteryNext("vaelen")) == cm2, "the first step points at the second next")
	c.META["mastery"]["vaelen"] = cm3
	check(c.capstoneMasteryNext("vaelen") == null, "the top of the bar is full mastery")

	# XP past level 8 deepens the chosen evolution on a real run instead of spilling at once
	c.META = c.migrateMeta(c.defaultMeta()); c.META["admirals"]["vaelen"] = true; c.META["mastery"]["vaelen"] = cm1 - 20.0; evo(c, "vaelen")
	c.newRun("vaelen", "glasswrights"); c.RUN["stats"]["battles"] = 8; c.endRun(false); c.RUN = null
	check(c.masteryXP("vaelen") == cm1 - 12.0, "XP past level 8 deepens the chosen evolution")
	check(c.capstoneMasteryLevel("vaelen") == 0, "still below capstone mastery 1")

	# without an evolution the same run still stops at level 8
	c.META = c.migrateMeta(c.defaultMeta()); c.META["admirals"]["vaelen"] = true; c.META["mastery"]["vaelen"] = lv8 - 1.0
	c.newRun("vaelen", "glasswrights"); c.RUN["stats"]["battles"] = 8; c.endRun(false); c.RUN = null
	check(c.masteryXP("vaelen") == lv8, "an unmet line stops at level 8")
	check(c.capstoneMasteryLevel("vaelen") == 0, "an unmet line shows no mastery")

	# save round trip
	c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = cm2; evo(c, "vaelen")
	c.load_save_text(c.save_text())
	check(c.capstoneMasteryLevel("vaelen") == 2, "mastery survives reopening a save")

	# a respec withdraws the evolution and with it the mastery display and the raised cap
	c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = cm2; evo(c, "vaelen"); c.META["renown"] = 100
	check(c.lineageRespec("vaelen"), "the line resets")
	check(c.capstoneMasteryLevel("vaelen") == 0 and c.masteryLevel("vaelen") == 8, "a reset evolution shows no mastery")
	check(is_equal_approx(c.masteryXPCap("vaelen"), lv8), "a reset line caps at level 8 again")
	var gain = c.masteryCredit("vaelen", 50.0)
	check(c.masteryXP("vaelen") == cm2, "a reset line keeps the XP it already earned")
	check(is_equal_approx(float(gain["overflow"]), 50.0), "new XP past the reset cap is reported as overflow (no shadow pool keeps it)")

	print("PASS: capstone mastery opens at bar levels 9 to 11 only after the level 8 evolution, and shows its effect." if failures == 0 else "FAIL: %d checks" % failures)
	quit(0 if failures == 0 else 1)
