extends SceneTree
# Job 7 step 14: capstone mastery in the Godot campaign. A chosen level 8 evolution deepens at 250, 340 and 460 XP.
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

	# a line at 250 XP on its chosen evolution shows mastery level 1 and its effect
	c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = 250.0; evo(c, "vaelen")
	check(c.masteryLevel("vaelen") == 9, "the evolution deepens on the same bar")
	check(c.capstoneMasteryLevel("vaelen") == 1, "250 XP is capstone mastery 1")
	check(is_equal_approx(c.masteryXPCap("vaelen"), 460.0), "mastery caps at 460")
	check(c.masteryPerk(9) != null and str(c.masteryPerk(9)["d"]).length() > 0, "mastery 1 has an effect line")
	c.act("lineage", "vaelen")
	check(c.page.get("kind") == "lineage", "the lineage screen builds")

	# XP below 180 cannot buy mastery
	c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = 179.0
	check(not c.lineagePick("vaelen:cap:0"), "no evolution below level 8")
	check(c.capstoneMasteryLevel("vaelen") == 0, "no mastery below the evolution")
	check(c.masteryXPCap("vaelen") == 460.0, "the cap is independent of picks")
	c.META["mastery"]["vaelen"] = 250.0
	check(c.capstoneMasteryLevel("vaelen") == 0, "XP alone cannot buy mastery without the evolution")

	# the three thresholds
	for pair in [[0, 0], [249, 0], [250, 1], [339, 1], [340, 2], [459, 2], [460, 3], [900, 3]]:
		c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = float(pair[0]); evo(c, "vaelen")
		check(c.capstoneMasteryLevel("vaelen") == pair[1], "capstone mastery threshold " + str(pair[0]))
	c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = 250.0; evo(c, "vaelen")
	check(c.inheritanceLine("vaelen").next == 340, "250 XP points at 340 next")
	c.META["mastery"]["vaelen"] = 460.0
	check(c.inheritanceLine("vaelen").next == null, "460 XP is full mastery")

	# XP past 180 deepens the chosen evolution on a real run instead of spilling at once
	c.META = c.migrateMeta(c.defaultMeta()); c.META["admirals"]["vaelen"] = true; c.META["mastery"]["vaelen"] = 200.0; evo(c, "vaelen")
	c.newRun("vaelen", "ithar"); c.RUN["stats"]["battles"] = 8; c.endRun(false); c.RUN = null
	check(c.masteryXP("vaelen") == 208.0, "XP past 180 deepens the chosen evolution")
	check(c.capstoneMasteryLevel("vaelen") == 0, "208 XP is still below mastery 1")

	# A line awaiting its pick keeps earning XP.
	c.META = c.migrateMeta(c.defaultMeta()); c.META["admirals"]["vaelen"] = true; c.META["mastery"]["vaelen"] = 179.0
	c.newRun("vaelen", "ithar"); c.RUN["stats"]["battles"] = 8; c.endRun(false); c.RUN = null
	check(c.masteryXP("vaelen") == 187.0, "unspent picks do not block XP")
	check(c.capstoneMasteryLevel("vaelen") == 0, "an unmet line shows no mastery")

	# save round trip
	c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = 340.0; evo(c, "vaelen")
	c.load_save_text(c.save_text())
	check(c.capstoneMasteryLevel("vaelen") == 2, "mastery survives reopening a save")

	# Respec suspends the effects while keeping all earned XP.
	c.META = c.migrateMeta(c.defaultMeta()); c.META["mastery"]["vaelen"] = 340.0; evo(c, "vaelen"); c.META["renown"] = 100
	check(c.lineageRespec("vaelen"), "the line resets")
	check(c.capstoneMasteryLevel("vaelen") == 0, "a reset evolution shows no mastery")
	check(c.masteryXPCap("vaelen") == 460.0, "a reset keeps the same cap")
	var gain = c.masteryCredit("vaelen", 50.0)
	check(c.masteryXP("vaelen") == 390.0 and gain == 50.0, "a reset keeps all XP and can earn more")

	print("PASS: capstone mastery opens at 250, 340 and 460 XP only after the level 8 evolution, and shows its effect." if failures == 0 else "FAIL: %d checks" % failures)
	quit(0 if failures == 0 else 1)
