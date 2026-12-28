# Issue 4893: only a permanent kill hands the chase to another commander.
extends SceneTree

const Campaign := preload("res://campaign/campaign.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
var c := Campaign.new()
var failures := 0


func _initialize() -> void:
	GUARD.arm(self, "pt10_persistent_hunter_6a_check")
	_run.call_deferred()


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL ", label)


func start(first: String, last := "chorus") -> Dictionary:
	c.seed_rng(4893)
	c.META = c.migrateMeta(c.defaultMeta())
	c.newRun("vex", "sunward", {}, false)
	c.RUN.hunter = null
	c.RUN.hunterAssign = [first, "meridian", last]
	return c.hunterActive()


func _run() -> void:
	c.persist_on = false
	c.fixed_clock = true
	check(c.load_tables() == "", "campaign tables load")
	for outcome in ["fled", "intact", "loss", "avoided"]:
		var n := start("hullbreakers")
		c.hunterStrike()
		var stolen = n.loot
		if outcome != "avoided":
			c.hunterAfterBattle("loss" if outcome == "loss" else "win", false, {"fled": outcome == "fled", "beat": "battery"})
		check(c.hunterCanReturn(n.fac) and not n.dead and stolen > 0 and n.loot == stolen, outcome + ": spoils stay with survivor")
		if outcome == "fled":
			check(n.scars == 1 and n.epithets.size() == 1 and n.last_beat == "battery", "flight leaves scars and memory")
		if outcome == "loss":
			check(n.gloat == "loss" and not n.lessons.is_empty(), "lost meeting teaches")
		var before := n.duplicate(true)
		for sector in [2, 3]:
			c._advance_sector()
			check(c.hunterAssignSlot() == n.fac and is_same(c.hunterRead(), n) and is_same(c.hunterActive(), n), outcome + ": same pursuer in %d" % sector)
			for key in ["scars", "epithets", "lessons", "last_beat", "gloat", "loot"]:
				check(n[key] == before[key], outcome + ": retained " + key)
			check(n.adapt.size() == sector - 1 and n.adapt.slice(0, sector - 2) == before.adapt, outcome + ": adaptations accumulate")
			var sectors := "I" if sector == 2 else "I and II"
			check(c.hunterPanelData().back == c.hunterSay("He is back: you met him in sector " + sectors + ".", n), outcome + ": panel history")
			before = n.duplicate(true)
	_raid()
	_eclipse()
	_legacy()
	print("PT10 persistent Hunter 6A: ", "PASS" if failures == 0 else "%d failures" % failures)
	quit(0 if failures == 0 else 1)


func _raid() -> void:
	var n := start("hullbreakers", "hullbreakers")
	var credits = c.RUN.credits
	c.hunterStrike()
	var ship = c.RUN.fleet.pop_back()
	n.held = ship
	var lines := c.hunterAfterBattle("win", true)
	check(n.dead and not c.hunterCanReturn(n.fac) and (c.hunterFull(n) + " is dead. The feud is over.") in lines, "first kill ends feud")
	check(c.RUN.credits == credits and n.loot == 0 and n.held == null and c.RUN.fleet.count(ship) == 1, "recover both spoils at once")
	c._advance_sector()
	var next = c.hunterRead()
	check(next.fac == "meridian" and not next.dead and next.met == 0, "first living draw succeeds Raider")
	c.hunterAfterBattle("win", true)
	c._advance_sector()
	check(c.hunterRead().fac not in [n.fac, next.fac, c.RUN.fac] and not c.hunterRead().dead, "skip both fallen commanders and player")


func _eclipse() -> void:
	var n := start("eclipse")
	c.hunterAfterBattle("win", true, {"cause": "melt"})
	check(n.revived and not n.dead and n.met == 1 and n.scarKinds == ["melt"] and n.signatures == ["revive"], "first kill consumes one revive")
	c._advance_sector()
	check(is_same(c.hunterRead(), n) and c.hunterNodeIs(c.RUN.map.cols[4][0]), "Eclipse chases in Sector II")
	c.hunterAfterBattle("win", true)
	check(n.dead and not c.hunterCanReturn(n.fac), "second kill lasts")
	c._advance_sector()
	check(c.hunterRead().fac == "chorus" and not c.hunterRead().dead, "living successor in Sector III")
	n = start("eclipse", "eclipse")
	c._advance_sector()
	c._advance_sector()
	c.hunterAfterBattle("win", true)
	check(n.revived and not n.dead and n.met == 2 and c.hunterNodeIs(c.RUN.map.cols.back()[0]), "final reassembly at the boss")
	check(not c.hunterNodeIs(c.RUN.map.cols[4][0]) and c.META.variants.is_empty(), "no extra meeting or early unlock")


func _legacy() -> void:
	var n := start("glasswrights")
	c.hunterAfterBattle("win", false, {"fled": true})
	c.RUN.erase("hunterAssign")
	c.RUN.erase("hunters")
	var before := var_to_str(c.RUN)
	var seed_before := c.rng.rng_u32()
	check(is_same(c.hunterRead(), n) and var_to_str(c.RUN) == before and c.rng.rng_u32() == seed_before, "legacy read has no side effects")
	c.saveRun()
	c.load_save_text(c.save_text())
	c.ACT_continueRun()
	c._advance_sector()
	check(c.hunterRead().name == n.name and c.hunterRead().scars == 1 and c.RUN.hunterAssign[1] == n.fac, "legacy Continue preserves pursuit")
	# A repaired run may have only the original assignment and no seeded foe list.
	c.RUN.hunterAssign = [n.fac]
	c.RUN.foes = null
	c.saveRun()
	c.load_save_text(c.save_text())
	c.ACT_continueRun()
	check(c.RUN.foes == null and c.RUN.hunterAssign == [n.fac], "Continue with a short draw and null foes")
	c.hunterAfterBattle("win", true)
	c._advance_sector()
	var successor = c.hunterRead()
	check(c.RUN.sector == 3 and successor.fac not in [n.fac, c.RUN.fac] and not successor.dead, "legacy kill brings a living successor")
