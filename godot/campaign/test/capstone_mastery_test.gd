extends SceneTree
# Job 7 step 14: capstone mastery in the Godot campaign. A chosen level 8 evolution deepens at 320, 440 and 600 XP.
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

	# Unified mastery bar (Issue #4049 Package 2A): Level 8 evolution at 190 XP, Capstone Mastery I-III at 270, 370, 500 XP.
	c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = 270.0; evo(c, "vaelen")
	check(c.masteryLevel("vaelen") == 9, "270 XP is unified level 9 (Capstone Mastery I)")
	check(c.capstoneMasteryLevel("vaelen") == 1, "270 XP is capstone mastery 1")
	check(is_equal_approx(c.masteryXPCap("vaelen"), 500.0), "unified mastery bar caps at 500")
	check(c.capstoneMasteryPerk(1) != null and str(c.capstoneMasteryPerk(1)["d"]).length() > 0, "mastery 1 has an effect line")
	c.act("lineage", "vaelen")
	check(c.page.get("kind") == "lineage", "the lineage screen builds")

	# XP below 190 cannot buy evolution or capstone mastery
	c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = 189.0
	check(not c.lineagePick("vaelen:cap:0"), "no evolution below level 8")
	check(c.capstoneMasteryLevel("vaelen") == 0, "no mastery below the evolution")
	check(is_equal_approx(c.masteryXPCap("vaelen"), 500.0), "unified bar never blocks earning XP up to 500")
	c.META["mastery"]["vaelen"] = 270.0
	check(c.capstoneMasteryLevel("vaelen") == 0, "XP alone cannot activate capstone mastery without choosing an evolution")

	# the three thresholds on the unified bar
	for pair in [[0, 0], [269, 0], [270, 1], [369, 1], [370, 2], [499, 2], [500, 3], [900, 3]]:
		c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = float(pair[0]); evo(c, "vaelen")
		check(c.capstoneMasteryLevel("vaelen") == pair[1], "capstone mastery threshold " + str(pair[0]))
	c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = 270.0; evo(c, "vaelen")
	check(c.capstoneMasteryNext("vaelen") == 370, "270 XP points at 370 next")
	c.META["mastery"]["vaelen"] = 500.0
	check(c.capstoneMasteryNext("vaelen") == null, "500 XP is full mastery")

	# XP past 190 deepens the chosen evolution on a real run
	c.META = c.migrateMeta(c.defaultMeta()); c.META["admirals"]["vaelen"] = true; c.META["mastery"]["vaelen"] = 250.0; evo(c, "vaelen")
	c.newRun("vaelen", "ithar"); c.RUN["stats"]["battles"] = 8; c.endRun(false); c.RUN = null
	check(c.masteryXP("vaelen") == 258.0, "XP past 190 deepens the chosen evolution")
	check(c.capstoneMasteryLevel("vaelen") == 0, "258 XP is still below mastery 1")

	# without an evolution, earned XP still accrues up to 500 on the unified bar while capstone mastery waits for pick
	c.META = c.migrateMeta(c.defaultMeta()); c.META["admirals"]["vaelen"] = true; c.META["mastery"]["vaelen"] = 189.0
	c.newRun("vaelen", "ithar"); c.RUN["stats"]["battles"] = 8; c.endRun(false); c.RUN = null
	check(c.masteryXP("vaelen") == 197.0, "unified bar preserves XP past 190 before evolution pick")
	check(c.capstoneMasteryLevel("vaelen") == 0, "an unmet line shows no capstone mastery")

	# save round trip
	c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = 370.0; evo(c, "vaelen")
	c.load_save_text(c.save_text())
	check(c.capstoneMasteryLevel("vaelen") == 2, "mastery survives reopening a save")

	# a respec withdraws the evolution and its capstone mastery while keeping earned XP
	c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = 490.0; evo(c, "vaelen"); c.META["renown"] = 100
	check(c.lineageRespec("vaelen"), "the line resets")
	check(c.capstoneMasteryLevel("vaelen") == 0, "a reset evolution shows no mastery")
	var gain = c.masteryCredit("vaelen", 50.0)
	check(c.masteryXP("vaelen") == 500.0, "a reset line keeps earning up to the 500 XP cap")
	check(is_equal_approx(float(gain["overflow"]), 40.0), "XP past the 500 cap overflows to same-faction admirals")

	print("PASS: unified capstone mastery opens at 270, 370 and 500 XP after the level 8 evolution." if failures == 0 else "FAIL: %d checks" % failures)
	quit(0 if failures == 0 else 1)
