# Issue 4049 Package 2A: benched admirals take one flat share. The flown admiral takes the whole mastery earning, every
# benched admiral of the same faction takes BENCH_SHARE (25%) of it, and nothing is banked past a full bar: the heir pick,
# its 50% rate and the faction shadow pool are retired (the old browser-parity cases went with them). The file keeps its
# name so the check list and its timings stay put.
#   godot --headless --path godot --script res://campaign/test/shadow_xp_test.gd
extends SceneTree
const Campaign = preload("res://campaign/campaign.gd")
var failures := 0

func check(value, message: String) -> void:
	if not value:
		failures += 1; printerr("FAIL: " + message)

func _bench(result: Dictionary, id: String) -> float:
	for row in result["shadow"]:
		if row["id"] == id: return float(row["xp"])
	return -1.0

func _init() -> void:
	var c = Campaign.new(); var error = c.load_tables()
	if error != "": printerr(error); quit(1); return
	c.fixed_clock = true
	check(is_equal_approx(c.BENCH_SHARE, 0.25), "the bench share is 25%")
	var cap := float(c.LINEAGE_XP[8])   # a line with no capstone stops at level 8

	# a real run: faction scope and the flat quarter
	c.META["admirals"]["vaelen"] = true
	c.newRun("vaelen", "glasswrights"); c.RUN["stats"]["battles"] = 8; c.endRun(false)
	check(c.masteryXP("vaelen") == 8 and c.masteryXP("aelith") == 2 and c.masteryXP("vex") == 0, "quarter rate and faction scope")
	check(not c.META.has("heirs") and not c.META.has("shadowPool"), "a profile carries no heir and no shadow pool")
	c.act("nameHeir", "aelith")
	check(not c.META.has("heirs"), "the retired heir action does nothing")
	c.newRun("vaelen", "glasswrights"); c.RUN["stats"]["battles"] = 8; c.endRun(true)
	var won: float = c.masteryXP("vaelen") - 8.0
	check(won > 8.0 and is_equal_approx(c.masteryXP("aelith"), 2.0 + won * c.BENCH_SHARE), "a victory pays every benched admiral the same quarter of the flown earning")
	var before = c.META.duplicate(true); c.endRun(true)
	check(c.META == before, "duplicate ending cannot pay twice")
	c.load_save_text(c.save_text())
	var same: bool = c.META["mastery"].size() == before["mastery"].size()
	for id in before["mastery"]:
		same = same and is_equal_approx(float(c.META["mastery"].get(id, -1.0)), float(before["mastery"][id]))
	check(same, "the bench XP survives reopening")

	# the award itself, case by case (bench order follows ADMIRALS: aelith, thorne, mirelle for the Glasswrights)
	var cases := [
		{"name": "fractional", "mastery": {}, "flown": "vaelen", "fac": "glasswrights", "xp": 1.0, "gain": 1.0, "over": 0.0, "bench": {"aelith": 0.25, "thorne": 0.25, "mirelle": 0.25}},
		{"name": "active cap", "mastery": {"vaelen": cap - 1.0}, "flown": "vaelen", "fac": "glasswrights", "xp": 8.0, "gain": 1.0, "over": 7.0, "bench": {"aelith": 2.0, "thorne": 2.0, "mirelle": 2.0}},
		{"name": "bench cap", "mastery": {"aelith": cap - 1.0}, "flown": "vaelen", "fac": "glasswrights", "xp": 8.0, "gain": 8.0, "over": 0.0, "bench": {"aelith": 1.0, "thorne": 2.0, "mirelle": 2.0}},
		{"name": "all capped", "mastery": {"vaelen": cap - 1.0, "aelith": cap, "thorne": cap, "mirelle": cap}, "flown": "vaelen", "fac": "glasswrights", "xp": 8.0, "gain": 1.0, "over": 7.0, "bench": {"aelith": 0.0, "thorne": 0.0, "mirelle": 0.0}},
		{"name": "old excess", "mastery": {"vaelen": cap + 85.0}, "flown": "vaelen", "fac": "glasswrights", "xp": 8.0, "gain": 0.0, "over": 8.0, "bench": {"aelith": 2.0, "thorne": 2.0, "mirelle": 2.0}},
		{"name": "flown bonus", "mastery": {"vex": 49.0, "malek": 49.0}, "flown": "vex", "fac": "sunward", "xp": 8.0, "bonus": 4, "gain": 12.0, "over": 0.0, "bench": {"malek": 3.0, "ashgrove": 3.0, "thale": 3.0}},
	]
	for f in cases:
		var m = c.defaultMeta(); m["mastery"] = f["mastery"].duplicate()
		c.META = c.migrateMeta(m)
		var start: Dictionary = c.META["mastery"].duplicate()
		var result: Dictionary = c.awardLineageXP(f["flown"], f["fac"], f["xp"], int(f.get("bonus", 0)))
		check(is_equal_approx(float(result["mxGain"]), f["gain"]) and is_equal_approx(float(result["mxOverflow"]), f["over"]), f["name"] + ": flown gain and overflow")
		check(not result.has("shadowBank"), f["name"] + ": nothing is banked")
		check(result["shadow"].size() == f["bench"].size(), f["name"] + ": every benched admiral of the faction, and only them")
		for id in f["bench"]:
			check(is_equal_approx(_bench(result, id), f["bench"][id]), f["name"] + ": " + id + " takes " + str(f["bench"][id]))
			check(is_equal_approx(c.masteryXP(id), float(start.get(id, 0.0)) + f["bench"][id]), f["name"] + ": " + id + "'s profile XP moves by its share")
			check(is_equal_approx(float(_row(result, id)["rate"]), c.BENCH_SHARE), f["name"] + ": " + id + " shows the flat rate")
		c.load_save_text(c.save_text())
		check(not c.META.has("shadowPool"), f["name"] + ": no pool after reopening")

	# An old profile shares the bank once, then retires the pool and heir pick.
	var old = c.defaultMeta(); old["heirs"] = {"glasswrights": "aelith"}; old["shadowPool"] = {"glasswrights": 20}; old["mastery"] = {"aelith": 10.0}
	c.META = c.migrateMeta(old)
	check(not c.META.has("heirs") and not c.META.has("shadowPool") and c.masteryXP("aelith") == 15.0, "old profiles share the bank with all four admirals")
	c.META = c.migrateMeta(c.META)
	check(c.masteryXP("aelith") == 15.0, "a second migration cannot pay again")
	check(c.saneMeta(old) and c.saneMeta(c.META), "old and new profiles both pass the profile check")
	print("PASS: the flown admiral takes the earning, every benched admiral takes a flat 25%, and nothing is banked." if failures == 0 else "FAIL: %d checks" % failures)
	quit(0 if failures == 0 else 1)

func _row(result: Dictionary, id: String) -> Dictionary:
	for row in result["shadow"]:
		if row["id"] == id: return row
	return {"rate": -1}
