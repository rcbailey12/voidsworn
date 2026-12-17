# Issue 4049 Package 2A. Exercise the campaign buttons, old saves and an actual battle setup.
extends SceneTree
const Guard = preload("res://tools/ci/check_guard.gd")
const Campaign = preload("res://campaign/campaign.gd")
const API = preload("res://rules/battle_api.gd")
const Captains = preload("res://rules/captain_data.gd")
const ACTIVE := ["steady", "broad", "lanceadept", "rapid", "wing", "hunter", "laststand", "flanker"]
const RETIRED := ["gunnery", "killer", "ironhull", "helm", "deflector", "stubborn"]
var failures := 0
var checks := 0

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: " + message)

func fresh(fac := "voidsworn", admiral := "vex", unlocks := {}, xp := 0) -> Campaign:
	var c := Campaign.new()
	check(c.load_tables() == "", "tables load")
	c.fixed_clock = true
	c.rng.rnd_seed(4049)
	c.META.admirals[admiral] = true
	c.META.unlocked = unlocks.duplicate()
	c.META.mastery[admiral] = xp
	c.newRun(admiral, fac)
	c.mapScreen()
	return c

func marks_and_saves() -> void:
	var c := fresh()
	var ship = c.RUN.fleet[0]
	var old = c.derive(ship)
	c.RUN.credits = 1000
	c.shipyardScreen({"id": "yard", "type": "shipyard", "col": 1})
	check(not c.screen_acts().any(func(a): return a[0] == "buyTrack"), "only Mk in the yard")
	var price = c.mkCost(ship)
	c.act("upgradeMk", ship.uid)
	check(ship.mk == 2 and c.RUN.credits == 1000 - price, "one Mk purchase")
	check(c.derive(ship).maxHp > old.maxHp and is_equal_approx(c.derive(ship).dmg, old.dmg + 0.2), "Mk improves hull and damage together")
	c.RUN.classTrack = {c.HULLS[ship.tpl].cls: 2}
	ship.cap.perks = RETIRED.duplicate()
	c.saveRun()
	var loaded := Campaign.new()
	loaded.load_tables()
	loaded.load_save_text(c.save_text())
	var run = loaded.normalizeRun(loaded.SAVED_RUN)
	check(loaded.saneRun(run) and not run.has("classTrack"), "paid legacy refits become per-ship bonuses")
	loaded.RUN = loaded.normalizeRun(run)
	var kept = loaded.RUN.fleet[0]
	check(is_equal_approx(kept.get("legacyHullBonus", 0), 0.12) and kept.cap.perks == RETIRED, "legacy hull and all retired perks survive two passes")
	check(not loaded.newShip(kept.tpl).has("legacyHullBonus"), "old purchases do not create a hidden track")

func resolve_batch(c: Campaign, source: String) -> void:
	var total = c.RUN.fleet.size()
	if c.modal_d == null or c.modal_d.kind != "promotions":
		check(false, source + " did not open promotions")
		return
	for left in range(total, 0, -1):
		if c.modal_d == null or c.modal_d.kind != "promotions" or c.modal_d.data.ships.size() != left:
			check(false, source + " must show every pending captain together")
			return
		var actions = c.screen_acts()
		check(actions.all(func(a): return a[0] == "takePerk" and ACTIVE.has(a[1].get_slice(":", 1))), "only behavior perks")
		c.act("takePerk", actions[0][1])
	check(c.modal_d == null and c.pendingCaptain() == "" and c.RUN.fleet.all(func(s): return s.cap.perks.size() == 1), source + " resolves once")
	check(c.page.kind == (source if source in ["shipyard", "fleet"] else "map"), source + " returns to its caller")

func promotions() -> void:
	check(Captains.ACTIVE_PERKS == ACTIVE, "eight behavior perks")
	var c := fresh()
	var s = c.RUN.fleet[0]
	for step in [[30, 1, 0], [50, 2, 1], [80, 3, 1], [120, 4, 2]]:
		c.addXp(s, step[0])
		check(s.cap.rank == step[1] and s.cap.pending == step[2], "perk cadence at rank " + str(step[1]))
	var vets := fresh("voidsworn", "vex", {"vets": true}, 45)
	check(vets.RUN.fleet.all(func(sh): return sh.cap.perks.is_empty() and (sh.cap.pending == 1 if sh.uid == vets.RUN.flagUid else sh.cap.rank == 1 and sh.cap.pending == 0)), "veterans start trained, flagship chooses once")
	check(vets.flagshipOf().cap.rank == 2 and vets.flagshipOf().mk == 2, "Flag captain")
	for source in ["map", "fleet", "shipyard", "battle", "event"]:
		c = fresh()
		for sh in c.RUN.fleet:
			c.addXp(sh, 79 if source == "event" else 80)
			sh.cap.offer = ["gunnery", "stubborn"]
		match source:
			"event":
				c.show_event(c._event_by_id("veterans"))
				c.act("eventChoice", "0")
				c.act("closeModal")
			"battle":
				c.RUN.reward = {"kind": "battle", "stage": "promo"}
				c.promotionsStep()
			_:
				if source == "fleet": c.act("fleetScreen")
				if source == "shipyard": c.shipyardScreen({"id": "yard", "type": "shipyard", "col": 1})
				c.act("promote", c.RUN.fleet[0].uid)
		resolve_batch(c, source)

func rewards() -> void:
	for fac in ["voidsworn", "chorus", "corsair"]:
		var c := fresh(fac, {"voidsworn": "vex", "chorus": "razormaw", "corsair": "grax"}[fac])
		var purse := c.hullKey()
		var before = c.RUN[purse]
		var extra := "tow" if fac == "corsair" else "mod"
		for mixed in [true, false]:
			var wrecks := [{"name": "First", "cause": "blast", "yield": {"cred": 12}}, {"name": "Second", "cause": "blast", "yield": {"cred": 39}}]
			if mixed: wrecks[1]["yield"][extra] = "prow" if extra == "mod" else true
			c.RUN.reward = {"kind": "battle", "stage": "salvage", "wrecks": wrecks, "victory": {}}
			c.W = {"rw": {"k": "cred"}, "wrecks": wrecks}
			c.victoryCard()
			if mixed:
				check(c.RUN[purse] == before and c.screen_acts().has(["takeSalvage", "1:" + extra, 1]) and c.screen_acts().size() == 3, "keep all wrecks if any offer " + extra)
			else:
				c.victoryCard()
				check(c.RUN[purse] == before + 39 and c.modal_d.data.salvageReceipt.contains("+39 " + c.hullWord()), "one best salvage payout in " + purse)
				check(c.screen_acts() == [["rewardNext", "", 1]] and c.SAVED_RUN.reward.wrecks.is_empty(), "receipt checkpoint cannot repay")
		var p = c.RUN.patrons[0]
		c.RUN.reward = {"kind": "story", "stage": "pick", "rw": {"k": "boon", "p": p}, "boonOffer": c.rollBoonOffer(p, 0).slice(0, 1)}
		c.boonStep(p, 0)
		c.boonStep(p, 0)
		check(c.RUN[purse] == before + 99 and c.screen_acts().map(func(a): return a[0]) == ["takeBoon", "boonReroll"], "short protocol pays once with reroll intact")

func stops() -> void:
	var c := fresh()
	for sector in range(1, 4):
		for column in c.genSector(sector).cols:
			check(not column.any(func(n): return n.type == "field"), "no second repair type")
	var node = c.RUN.map.cols[0][0]
	node.type = "field"
	c.RUN.curNode = node.id
	c.RUN.pos = node.id
	c.RUN = c.normalizeRun(c.RUN)
	node = c.findNode(c.RUN.curNode)
	check(node.type == "drydock", "old field becomes a repair dock")
	c.repairStopScreen(node)
	check(c.modal_d.data.options[0].prep and not str(c.modal_d.data.options).contains("+0 hull"), "full hull offers drills or supplies")
	c.act("repairStop", "service")
	check(c.SAVED_RUN.storyNext == c.RUN.storyNext, "drill survives the stop checkpoint")
	var api := API.new()
	check(api.load_rules() == "", "battle rules load")
	c.battle_mode = "external"
	c.battle_setup = func(run, cfg):
		api.new_battle(run, cfg)
		return api.R.B
	c.battleScreen({"kind": "battle", "fac": "hegemony", "col": 1, "seed": 110, "obj": "rout", "shape": "open", "map": "belt", "enemies": [{"tpl": "h_picket"}]})
	check(c.RUN.storyNext == null and c.B.units.all(func(u): return is_equal_approx(api.R.storyDamageMult(u), 1.1 if u.side == "player" else 1.0)), "drill applies in battle and is spent")
	for fac in c.TB.STORY_BEAT3:
		for option in c.TB.STORY_BEAT3[fac].o:
			var r = option.get("r", {})
			check(not r.has("healAll") and not r.has("repair"), "no wasted entry heal in " + fac)

func progression() -> void:
	var c := fresh()
	check(c.LINEAGE_XP.map(func(x): return int(x)) == [0,6,16,30,45,60,90,130,180,250,340,460], "one mastery scale")
	c.awardLineageXP("vex", "voidsworn", 40)
	c.awardLineageXP("vex", "voidsworn", 20)
	check(c.masteryLevel("vex") == 5 and c.otherAdmirals("voidsworn", "vex").all(func(id): return c.masteryXP(id) == 15), "first branch on run two and a quarter per peer")
	c = fresh()
	c.RUN.sector = 3
	var boss = c.RUN.map.cols.back()[0]
	c.RUN.pos = boss.id
	c.RUN.curNode = boss.id
	c.rewardFlow({"cfg": {"kind": "boss", "node": boss.id}, "kills": 0, "rounds": 4, "lost": [], "xp": []})
	check(c.screen_acts() == [["rewardNext", "", 1]], "one finale action")
	c.act("rewardNext")
	var receipt = c.page.data.run.carry
	check(receipt.victoryReward == c.VICTORY_RECEIPT and receipt.ren == 67 and receipt.mxGain == 27 and receipt.shared.all(func(row): return row.xp == 9.75), "full combined victory")
	var legacy = c.defaultMeta()
	legacy.heirs = {"voidsworn": "malek"}
	legacy.shadowPool = {"voidsworn": 20}
	legacy.unlocked = {"chest1": true, "chest2": true, "chest3": true, "salvagers": true}
	check(c.saneMeta(legacy), "old profile accepted")
	var migrated = c.migrateMeta(c.migrateMeta(legacy))
	check(migrated.unlocked == {"chest1": true} and migrated.renown == 145, "one chest and one refund")
	check(not migrated.has("heirs") and not migrated.has("shadowPool") and migrated.mastery.vex == 5 and migrated.mastery.malek == 5, "distribute old bank once")
	for id in ["chest2", "chest3", "salvagers"]: check(not c.LEGACY.has(id), "retired " + id)
	for id in ["chest1", "chest2", "chest3"]:
		var one = c.defaultMeta()
		one.unlocked[id] = true
		check(c.migrateMeta(one).unlocked == {"chest1": true}, "single old rank migrates " + id)
	var base := fresh()
	var raised := fresh("voidsworn", "vex", {"chest1": true, "cmd1": true, "cmd2": true})
	check(raised.RUN.credits == base.RUN.credits + 75 and raised.RUN.cpCap == base.RUN.cpCap + 4, "one supply grant and two fleet capacity upgrades")

func _initialize() -> void:
	Guard.arm(self, "pkg2a_4049_check", 90.0)
	_run.call_deferred()

func _run() -> void:
	marks_and_saves()
	promotions()
	rewards()
	stops()
	progression()
	print("Package 2A #4049 %s (%d checks, %d failed)" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)
