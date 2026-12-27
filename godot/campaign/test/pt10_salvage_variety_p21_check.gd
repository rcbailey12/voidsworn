# Issue 4875: a wreck offers one useful refit, with first choice for one not offered this battle.
extends SceneTree

const GUARD := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const REFITS := ["crystal", "magazine", "loaders", "capacitor"]
var c := Campaign.new()
var failures := 0


func _init() -> void:
	GUARD.arm(self, "pt10_salvage_variety_p21_check")
	_run.call_deferred()


func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL ", message)


func _run() -> void:
	c.persist_on = false
	c.fixed_clock = true
	check(c.load_tables() == "", "campaign tables load")
	var wreck := {"name": "Hulk", "cp": 3, "wk": ["lance", "battery", "torp"], "sh": 20}
	var before := c.rng.rng_u32()
	var preview := c.salvageYield({"cp": 2, "wk": ["gauss"], "regen": true})
	check(preview.mod == "cogitator" and c.rng.rng_u32() == before, "preview uses no campaign dice")
	c.META = c.migrateMeta(c.defaultMeta())
	c.seed_rng(4875)
	c.newRun("vex", "sunward", {}, false)
	var drops := {}
	for trial in range(1, 25):
		c.seed_rng(trial)
		var offer := c.salvageYield(wreck)
		drops[offer.mod] = true
		c.seed_rng(trial)
		check(c.salvageYield(wreck) == offer, "same seed repeats the offer for %d" % trial)
	check(drops.size() == REFITS.size() and drops.has_all(REFITS), "all four refits can drop, got %s" % [drops.keys()])
	for cp in [1, 2, 3, 5]:
		var scrap := c.salvageYield({"cp": cp})
		check(scrap.cred == 10 + 9 * cp and not scrap.tow, "Sunward scrap for %d CP" % cp)
		check(scrap.mod == "impact_bracing", "a bare wreck offers bracing")
	c.RUN.relics = ["ram"]
	check(c.salvageYield({"cp": 1}).mod == null, "no bracing when recoil is already gone")
	c.RUN.relics = []

	# Vex starts with a lance, torpedoes and batteries. Leave only the crystal unowned.
	c.RUN.inventory.append("magazine")
	c.RUN.fleet.back().mods.append("loaders")
	wreck.sh = 0
	for trial in range(1, 13):
		c.seed_rng(trial)
		check(c.salvageYield(wreck).mod == "crystal", "prefer a refit outside the hold and fleet for %d" % trial)
	_victory(wreck, 0)
	wreck.wk = ["lance", "battery"]
	_victory(wreck, 1)
	c.newRun("vex", "hullbreakers", {}, false)
	var raider := {"tpl": "c_raider", "cp": c.HULLS.c_raider.cp, "wk": ["battery"]}
	check(c.salvageYield(raider).tow, "Hullbreakers can tow a light wreck")
	c.RUN.cpCap = c.fleetCP()
	check(not c.salvageYield(raider).tow, "a tow still needs command room")
	print("pt10_salvage_variety_p21_check: ", "PASS" if failures == 0 else "FAIL")
	quit(0 if failures == 0 else 1)


func _victory(wreck: Dictionary, column: int) -> void:
	var node: Dictionary = c.RUN.map.cols[column][0]
	node.rw = {"k": "cred"}
	c.RUN.pos = node.id
	c.RUN.curNode = node.id
	var before := c.rng.rng_u32()
	c.rewardFlow({"cfg": {"kind": "battle", "node": node.id}, "kills": 3, "rounds": 3, "lost": [], "xp": [],
		"wrecks": [wreck.duplicate(), wreck.duplicate(), wreck.duplicate()]})
	check(c.rng.rng_u32() == before, "wreck choices leave the next reward roll intact")
	var refit := func(w): return w["yield"].mod
	var mods: Array = c.RUN.reward.wrecks.map(refit)
	check(mods[0] == "crystal", "each victory starts fresh")
	if wreck.wk.has("torp"):
		check("loaders" in mods and "magazine" in mods, "use all three refits before repeating, got %s" % [mods])
	else:
		check(mods == ["crystal", "loaders", "crystal"], "unseen beats unowned until exhausted, got %s" % [mods])
	var resumed := Campaign.new()
	resumed.persist_on = false
	resumed.fixed_clock = true
	check(resumed.load_tables() == "", "tables load on Continue")
	resumed.seed_rng(42)
	resumed.load_save_text(c.save_text())
	resumed.titleScreen()
	resumed.act("continueRun")
	check(resumed.W.get("wrecks", []).map(refit) == mods, "Continue restores the actual offers")
	check(resumed.resumeReward() and resumed.W.get("wrecks", []).map(refit) == mods, "redraw keeps the offers")
