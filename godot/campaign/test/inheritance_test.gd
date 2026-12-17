# Saved from contrib/opus/tools/inheritance_tests.js at the R405 cutover; the carry and expected profiles were regenerated in
# Godot for issue 4049 Package 2A (one mastery bar, a flat 25% bench share, no heir, one War chest).
# Replay the saved baseline with -- res://campaign/test/inheritance_cases.json.
extends SceneTree
# Saved endRun cases exercise both the receipt and the profile it describes.
const Campaign = preload("res://campaign/campaign.gd")
const DebriefUI = preload("res://ui/campaign/campaign_ui.gd")
const JSM = preload("res://rules/jsm.gd")
var failures := 0

func check(value, message: String) -> void:
	if not value:
		failures += 1; printerr("FAIL: " + message)

func _init() -> void:
	var c = Campaign.new(); var error = c.load_tables()
	if error != "": printerr(error); quit(1); return
	c.fixed_clock = true
	var args = OS.get_cmdline_user_args()
	if args.is_empty(): printerr("Expected browser fixture path"); quit(1); return
	var fixtures = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	for f in fixtures:
		c.META = c.migrateMeta(f["meta"]); c.SAVED_RUN = null
		c.META["admirals"][f["flown"]] = true
		c.newRun(f["flown"], f["fac"]); c.RUN["stats"] = f["stats"].duplicate(true); c.RUN["sector"] = f["sector"]
		c.endRun(f["victory"], f["abandoned"])
		check(c.page["kind"] == "end", f["name"] + ": end screen")
		var carry = c.page["data"]["run"]["carry"]
		check(JSM.canon(carry) == JSM.canon(f["carry"]), f["name"] + ": exact receipt parity")
		for key in ["renown", "mastery", "unlocked", "variants", "lineage", "stats"]:
			check(JSM.canon(c.META.get(key)) == JSM.canon(f["expected"].get(key)), f["name"] + ": profile " + key)
		# Issue 4049 Package 2A: no heir and no shadow pool; an old profile carrying them migrates without a payout
		check(not c.META.has("heirs") and not c.META.has("shadowPool"), f["name"] + ": no heir or shadow pool left in the profile")
		var saved = JSON.parse_string(c.save_text())
		check(saved["run"] == {"none": true}, f["name"] + ": no resumable ended run")
		check(JSM.canon(c._dec(saved["meta"])) == JSM.canon(c.META), f["name"] + ": saved profile matches receipt source")
		var before = c.META.duplicate(true); c.endRun(f["victory"], f["abandoned"])
		check(c.META == before, f["name"] + ": no duplicate payout")
		c.act("nameHeir", "aelith")   # the retired heir action changes nothing
		check(c.page["data"]["run"]["carry"] == carry and c.META == before, f["name"] + ": the retired heir action preserves receipt and profile")
		c.act("progTab", "legacy"); check(c.page["kind"] == "legacy", "debrief opens doctrine")
	print("PASS: inheritance receipts match the saved payouts and resulting profiles on all end paths." if failures == 0 else "FAIL: %d checks" % failures)
	quit(0 if failures == 0 else 1)
