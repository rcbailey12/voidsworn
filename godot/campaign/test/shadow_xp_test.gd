# Unified mastery bench-share and overflow checks (Issue 4049 Package 2A).
# Replay the saved cases with -- res://campaign/test/shadow_xp_cases.json.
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
	check(c.masteryXP("vaelen") == 8 and c.masteryXP("aelith") == 2 and c.masteryXP("thorne") == 2 and c.masteryXP("mirelle") == 2 and c.masteryXP("vex") == 0,
		"flat 25% bench share and faction scope")
	check(not c.META.has("heirs") and not c.META.has("shadowPool"), "default profile carries no heirs or shadowPool")
	c.newRun("vaelen", "ithar"); c.RUN["stats"]["battles"] = 8; c.endRun(true)
	check(c.masteryXP("vaelen") == 26 and c.masteryXP("aelith") == 6.5 and c.masteryXP("thorne") == 6.5 and c.masteryXP("mirelle") == 6.5,
		"victory pays flown full rate and all bench admirals flat 25%")
	var before = c.META.duplicate(true); c.endRun(true)
	check(c.META == before, "duplicate ending cannot pay twice")
	var args = OS.get_cmdline_user_args()
	if args.is_empty(): printerr("Expected fixture path"); quit(1); return
	var fixtures = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	for f in fixtures:
		c.META = c.migrateMeta(f["meta"])
		var result = c.awardLineageXP(f["flown"], f["fac"], f["xp"], float(f.get("flown_bonus", 0.0)), float(f.get("bench_bonus", 0.0)))
		check(JSM.canon(result) == JSM.canon(f["result"]), f["name"] + ": exact earnings match")
		check(JSM.canon(c.META) == JSM.canon(f["expected"]), f["name"] + ": exact profile match")
		c.load_save_text(c.save_text())
		check(not c.META.has("heirs") and not c.META.has("shadowPool"), f["name"] + ": saved profile stays free of heirs/shadowPool")
	var old = c.defaultMeta(); old["heirs"] = {"ithar": "aelith"}; old["shadowPool"] = {"ithar": 15}; c.META = c.migrateMeta(old)
	check(not c.META.has("heirs") and not c.META.has("shadowPool"), "old profiles with heirs/shadowPool migrate cleanly")
	print("PASS: unified bench share, overflow spill and legacy migration match all cases." if failures == 0 else "FAIL: %d checks" % failures)
	quit(0 if failures == 0 else 1)
