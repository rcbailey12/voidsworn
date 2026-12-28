# Issue 4905 (PT10 3A): a fresh profile's first finished run pays at least 15 Renown and 6 mastery XP, once.
extends SceneTree

const Campaign := preload("res://campaign/campaign.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
var c := Campaign.new()
var failures := 0


func _initialize() -> void:
	GUARD.arm(self, "pt10_run1_floor_3a_check")
	_run.call_deferred()


func check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL ", label)


func fresh(stats := {}) -> void:
	c.seed_rng(4905)
	c.META = c.migrateMeta(c.defaultMeta())
	c.META.stats.merge(stats, true)


# Ends one run and checks its pay. The receipt must add up: base Renown plus participation is what was paid.
func pays(label: String, ren: int, xp: int, run := {}, victory := false, abandoned := false, result := "loss") -> void:
	var renown := float(c.META.renown)
	var mastery: float = c.masteryXP("vex")
	c.newRun("vex", "sunward", {}, false)
	c.RUN.stats.merge(run, true)
	if result != "": c.RUN.last_battle_report = {"result": result}
	var base: float = c.runRenown()
	c.endRun(victory, abandoned)
	var paid: Dictionary = c.page.data.run.carry
	check(paid.ren == ren and c.META.renown == renown + ren, "%s: %s Renown, want %d" % [label, paid.ren, ren])
	check(paid.mxGain == xp and c.masteryXP("vex") == mastery + xp, "%s: %s mastery XP, want %d" % [label, paid.mxGain, xp])
	check(base + paid.get("participation", 0) == paid.ren, "%s: the receipt adds up (%s + %s)" % [label, base, paid.get("participation", 0)])


# The same random run settled on a fresh profile and on one with history. Only a settled first run is lifted, to the floor.
func same_run(n: int) -> String:
	var dice := RandomNumberGenerator.new()
	dice.seed = 4905 + n
	var battles := dice.randi_range(0, 9)
	var run := {"battles": battles, "elites": dice.randi_range(0, battles / 3), "bosses": dice.randi_range(0, battles / 4), "kills": dice.randi_range(0, 40)}
	var end: String = ["won", "loss", "partial", "none", "abandoned"][dice.randi() % 5]
	var heat: Array = [[], ["h_flag"], ["h_flag", "h_hunted"]][dice.randi() % 3]
	var sector := dice.randi_range(1, 3)
	var paid := []
	for past in [{}, [{"wins": 1}, {"losses": 1}, {"finishedRuns": 2}][n % 3]]:
		fresh(past)
		c.newRun("vex", "sunward", {"heat": heat}, false)
		c.RUN.stats.merge(run, true)
		c.RUN.sector = sector
		if end != "none": c.RUN.last_battle_report = {"result": "win" if end == "won" else "loss" if end == "abandoned" else end}
		c.endRun(end == "won", end == "abandoned")
		var got: Dictionary = c.page.data.run.carry
		paid.append([float(got.ren), float(got.mxGain) - (0.0 if end == "abandoned" else 2.0 * got.hl)])   # Threat XP comes on top
	var want: Array = [maxf(paid[1][0], 15.0), maxf(paid[1][1], 6.0)] if end in ["won", "loss"] else paid[1]
	check(paid[0] == want, "random run %d (%s, %s, sector %d, %s): fresh %s, with history %s" % [n, end, run, sector, heat, paid[0], paid[1]])
	return end + (" lifted" if paid[0] != paid[1] else " same")


func _run() -> void:
	c.persist_on = false
	c.fixed_clock = true
	check(c.load_tables() == "", "campaign tables load")
	for tracked in [{}, {"finishedRuns": 0}]:   # bots and old profiles have no finishedRuns, the game always does
		fresh(tracked)
		pays("Run 1 abandoned", 0, 0, {}, false, true)
		pays("Run 1 abandoned after a won battle", 2, 1, {"battles": 1}, false, true, "win")
		c.META.mastery.clear()
		pays("Run 1 after abandoned ones", 15, 6, {"kills": 12})
		check(c.masteryLevel("vex") == 1 and c.page.data.run.carry.mx1 == 1, "Run 1 reaches mastery level 1")
		for id in c.benchAdmirals("sunward", "vex"): check(c.masteryXP(id) >= 1.5, id + ": bench share of the floor")
		for i in 3: pays("Run %d" % (i + 2), 8, 2)
	fresh()
	pays("Run 1 above the floor", 44, 11, {"battles": 9, "elites": 2, "kills": 72})
	fresh()
	pays("Run 1 won", 15, 10, {}, true, false, "win")
	pays("Run 2 won", 0, 10, {}, true, false, "win")
	fresh()
	pays("Run 1 with no settled battle", 0, 0, {}, false, false, "")
	for old in [{"wins": 1}, {"losses": 1}, {"finishedRuns": 1}, {"wins": 2, "losses": 3}]:
		fresh(old)
		pays("old profile %s" % old, 8, 2)
	var seen := {}
	for n in 400: seen[same_run(n)] = true
	for kind in ["won same", "loss lifted", "loss same", "partial same", "none same", "abandoned same"]: check(seen.has(kind), "random runs cover " + kind)
	check(c.RUN_FACTIONS.size() == 6, "six factions")
	for fac in c.RUN_FACTIONS:
		fresh()
		c.act("pickFaction", fac)
		for row in c.RUN_FACTIONS: check(c.page.acts.has(["pickFaction", row, 1]), "%s is open on a fresh profile" % row)
		check(c.page.acts.has(["pickAdmiral", c.picked_admiral, 1]), fac + ": has an admiral to fly")
		c.newRun(c.picked_admiral, fac, {}, false)
		check(c.RUN is Dictionary and c.RUN.fac == fac and not c.RUN.fleet.is_empty(), fac + ": launches")
		c.RUN = null
	print("pt10_run1_floor_3a_check: ", "PASS" if failures == 0 else "%d FAILED" % failures)
	quit(1 if failures else 0)
