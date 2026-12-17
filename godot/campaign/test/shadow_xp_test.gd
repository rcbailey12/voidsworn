# Godot fixtures for shared admiral XP.
# Same-faction mastery, including profiles that used to hold unused XP.
extends SceneTree
const Campaign = preload("res://campaign/campaign.gd")
const JSM = preload("res://rules/jsm.gd")
var failures := 0

func check(value, message: String) -> void:
	if not value:
		failures += 1; printerr("FAIL: " + message)

func _init() -> void:
	var c = Campaign.new(); var error = c.load_tables()
	if error != "": printerr(error); quit(1); return
	c.fixed_clock = true
	c.META["admirals"]["vaelen"] = true
	c.newRun("vaelen", "ithar"); c.RUN["stats"]["battles"] = 8; c.endRun(false)
	check(c.masteryXP("vaelen") == 8 and c.masteryXP("aelith") == 2 and c.masteryXP("vex") == 0, "quarter rate and faction scope")
	c.load_save_text(c.save_text())
	check(c.masteryXP("aelith") == 2, "shared XP survives reopening")
	c.newRun("vaelen", "ithar"); c.RUN["stats"]["battles"] = 8; c.endRun(true)
	check(c.masteryXP("aelith") == 6.5 and c.masteryXP("vaelen") == 26, "victory uses the same quarter share")
	var before = c.META.duplicate(true); c.endRun(true)
	check(c.META == before, "duplicate ending cannot pay twice")
	c.newRun("vex", "voidsworn"); c.RUN["stats"]["battles"] = 4; c.endRun(false, true)
	check(c.masteryXP("aelith") == 6.5, "another faction does not change this balance")
	var args = OS.get_cmdline_user_args()
	if args.is_empty(): printerr("Expected browser fixture path"); quit(1); return
	var fixtures = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	for f in fixtures:
		c.META = c.migrateMeta(f["meta"])
		var result = c.awardLineageXP(f["flown"], f["fac"], f["xp"])
		check(JSM.canon(result) == JSM.canon(f["result"]), f["name"] + ": exact earnings parity")
		check(JSM.canon(c.META) == JSM.canon(f["expected"]), f["name"] + ": exact profile parity")
		c.load_save_text(c.save_text())
		check(c.META.mastery == f.expected.mastery, "earned XP survives reopening")
		check(not c.META.has("heirs") and not c.META.has("shadowPool"), "old profiles migrate once")
	print("PASS: equal shares, caps and profile migration" if failures == 0 else "FAIL: %d checks" % failures)
	quit(0 if failures == 0 else 1)
