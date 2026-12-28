# Issue 1653 (Parts B and C of build variety 1453): the twelve new salvage relics and four new refits are only offered where
# they can act, every new id has its data and card text, and ledger2 raises the Command cap. The battle effects are checked in
# res://rules/test/rules_1653_test.gd.
#   godot --headless --path godot --script res://campaign/test/salvage_1653_test.gd
extends SceneTree
const CampaignScript = preload("res://campaign/campaign.gd")
var C
var fails := 0
const NEW_RELICS = ["gunnery", "afterburn", "flankmark", "spotter", "lastlight", "coolant", "spare", "ledger2", "ram", "mirror", "beacon", "quiet"]
const NEW_MODS = ["impact_bracing", "chaser", "spill", "relay"]

func check(value, message: String) -> void:
	if not value: fails += 1; printerr("FAIL: " + message)

func admiral_for(fac: String) -> String:
	for k in C.ADMIRALS:
		if C.or_(C.ADMIRALS[k].get("fac"), "sunward") == fac: return k
	return "vex"

func start(fac: String) -> void:
	C.META = C.migrateMeta(C.defaultMeta())
	C.newRun(admiral_for(fac), fac)

func ship(tpl: String) -> Dictionary:
	return {"tpl": tpl, "mods": [], "uid": "t_" + tpl}

# After the two opening shuffles, the first picks are the cache and the first ship's name.
class CacheProbe extends CampaignScript:
	var picks := []
	func pick(a: Array) -> Variant:
		if picks.size() < 2: picks.append({"pool": a.duplicate(), "rng": rng.rng_u32(), "uid": UID})
		return super.pick(a)

func check_founders_cache() -> void:
	var c := CacheProbe.new()
	check(c.load_tables() == "", "load cache probe tables")
	c.fixed_clock = true
	c.persist_on = false
	for id in c.ADMIRALS:
		var fac: String = c.ADMIRALS[id].fac
		for alt in [false, true]:
			c.META = c.defaultMeta()
			c.META.admirals[id] = true
			c.META.mastery[id] = c.masteryThresholds()[1]
			c.META.unlocked.founder = true
			c.picks.clear()
			var uid := c.UID
			c.seed_rng(4674)
			c.newRun(id, fac, {"alt": alt}, false)
			var label := "%s alt=%s" % [id, alt]
			check(c.RUN.altFleet == alt and c.RUN.relics.size() == 1, label + " starts with one cache pick")
			# Compare with the normal drop pool on the ships that actually joined, before owning the pick.
			c.RUN.relics.clear()
			check(c.picks[0].pool == c.relicPool(), label + " cache matches the assembled fleet")
			if id == "razormaw":
				check(not c.picks[0].pool.has("lattice") and not c.picks[0].pool.has("spotter"), label + " has neither shields nor a carrier")
			c.seed_rng(4674)
			c.shuffle(c.RUN_FACTIONS.filter(func(f): return f != fac))
			c.shuffle(c.PATRONS.keys())
			check(c.picks[0].rng == c.rng.rng_u32() and c.picks[0].uid == uid, label + " rolls before ship creation")
			c.rnd()
			check(c.picks[1].rng == c.rng.rng_u32() and c.UID == uid + c.RUN.fleet.size(), label + " spends one draw and no preview IDs")

	# Merging two frigates into one destroyer changes eligibility on the alternate start.
	c.ADMIRALS = c.ADMIRALS.duplicate(true)
	c.META = c.defaultMeta()
	c.META.unlocked.founder = true
	c.META.admirals.vex = true
	c.META.mastery.vex = c.masteryThresholds()[1]
	c.ADMIRALS.vex.start = ["warden", "warden"]
	c.picks.clear()
	c.newRun("vex", "sunward", {"alt": true}, false)
	check(c.RUN.fleet.size() == 1 and not c.picks[0].pool.has("martyr") and not c.picks[0].pool.has("lastlight"),
		"one-ship alternate excludes both fleet-loss relics")
	c.ADMIRALS.vex.start = ["reliquary"]
	c.picks.clear()
	c.newRun("vex", "sunward", {}, false)
	check(c.picks[0].pool.has("spotter") and not c.picks[0].pool.has("coolant"), "launch alone cannot use coolant")

func start_raid(cap: int, ledger: bool) -> Dictionary:
	C.seed_rng(4674)
	C.META = C.defaultMeta()
	C.newRun("vex", "sunward", {}, false)
	C.RUN.hunter = null
	C.RUN.hunterAssign = ["hullbreakers", "meridian", "meridian"]
	C.RUN.cpCap = cap
	if ledger: C.addRelic("ledger2")
	var raider = C.hunterActive()
	raider.held = C.RUN.fleet.pop_back()
	return raider

func check_raid_recovery(warning: String) -> void:
	for ledger in [false, true]:
		var raider := start_raid(5, ledger)
		var held = raider.held
		var lines = C.hunterAfterBattle("win", true)
		check(raider.held == null and C.RUN.fleet.count(held) == 1 and lines.has("You take back " + held.name + "."),
			"last raid returns the held ship once")
		check(lines.count(warning) == (0 if ledger else 1), "warn only over the effective cap, Ledger=%s" % ledger)

	# Vex recovers the Warden (6 CP total). Losing the Harrow leaves 4 CP. A ship that jumped clear still counts.
	for fate in ["lost", "exited", "survived"]:
		for ledger in [false, true]:
			for cap in [3, 4, 5, 6]:
				check_raid_battle(warning, fate, cap, ledger)

	var returning := start_raid(4, false)
	var report := finish_raid(returning, "survived", false)
	check(returning.held != null and C.fleetCP() > C.commandCap() and not report.contains(warning),
		"no recovery warning when the raider keeps the ship for a later meeting")

func finish_raid(raider: Dictionary, fate: String, kill_raider := true) -> String:
	C.battleScreen({"kind": "elite", "fac": raider.fac, "hunter": C.hunterBattleCfg(), "node": null})
	if kill_raider:
		var flag = C.B.units.filter(func(u): return u.get("hunterFlag"))[0]
		flag.dead = true
		flag.hp = 0
	var escort = C.B.units.filter(func(u): return u.side == "player" and u.tpl == "harrow")[0]
	if fate == "lost":
		escort.dead = true
		escort.hp = 0
	elif fate == "exited":
		escort.dead = true
		escort.exited = true
		escort.fled = true
	C.toasts.clear()
	C.finishBattle("win")
	return " ".join(C.toasts)

func check_raid_battle(warning: String, fate: String, cap: int, ledger: bool) -> void:
	var raider := start_raid(cap, ledger)
	var held = raider.held
	var report := finish_raid(raider, fate)
	var used := 4 if fate == "lost" else 6
	var limit := cap + int(ledger)
	var label := "Harrow %s, %d/%d CP, Ledger=%s" % [fate, used, limit, ledger]
	check(C.fleetCP() == used and C.commandCap() == limit, label + " counts the surviving fleet")
	check(raider.held == null and C.RUN.fleet.count(held) == 1 and report.count("You take back " + held.name + ".") == 1,
		label + " returns and reports the held ship once")
	check(report.count(warning) == int(used > limit), label + " warns exactly once when over the cap")

func _initialize() -> void:
	C = CampaignScript.new(); var err = C.load_tables()
	if err != "": printerr(err); quit(1); return
	C.fixed_clock = true; C.persist_on = false

	# every new id has its data and its card text
	for r in NEW_RELICS:
		check(C.RELICS.has(r), "relic %s has data" % r)
		if not C.RELICS.has(r): continue
		check(str(C.RELICS[r].get("n", "")) != "" and str(C.RELICS[r].get("d", "")) != "" and str(C.RELICS[r].get("fl", "")) != "", "relic %s has name, text and flavour" % r)
		check(C.relicText(r).contains("\n"), "relic %s card shows its flavour line" % r)
	for m in NEW_MODS:
		check(C.MODULES.has(m) and (C.MOD_NEED.has(m) or m == "impact_bracing"), "refit %s has data and a fit rule" % m)

	# refit gates, over every hull in the game
	var relay_n := 0; var spill_n := 0; var chaser_n := 0; var bracing_n := 0
	for tpl in C.HULLS:
		var t = C.HULLS[tpl]
		if int(C.z0(t.get("slots"))) <= 0: continue
		var fac = str(t.get("fac", ""))
		var s = ship(tpl)
		if C.canFitModule(s, "relay"):
			relay_n += 1; check(fac != "glasswrights", "relay never fits a Glasswright hull (%s)" % tpl)
		if C.canFitModule(s, "spill"):
			spill_n += 1; check(fac != "chorus" and fac != "eclipse", "spill never fits a shieldless Chorus or Eclipse hull (%s)" % tpl)
			check(float(C.z0(t.get("sh"))) > 0, "spill only on shielded hulls (%s)" % tpl)
		if C.canFitModule(s, "chaser"): chaser_n += 1
		if C.canFitModule(s, "impact_bracing"): bracing_n += 1
	check(relay_n > 0 and spill_n > 0 and chaser_n > 0 and bracing_n > 0, "each refit fits some hull: relay %d, spill %d, chaser %d, bracing %d" % [relay_n, spill_n, chaser_n, bracing_n])

	# relic offer gates
	check_founders_cache()
	start("glasswrights")
	check(not C.relicUseful("ram") or C.RUN["fleet"].any(func(x): return C.HULLS[x["tpl"]].get("ab") == "overburn"), "no ram charter for a Glasswright fleet that cannot ram")
	start("sunward")
	C.RUN["fleet"] = [C.RUN["fleet"][0]]
	check(not C.relicUseful("lastlight"), "no last light for a one ship fleet")
	var launch_tpl := ""; var plain_tpl := ""
	for tpl in C.HULLS:
		var ab = C.HULLS[tpl].get("ab")
		if ab == "launch" and launch_tpl == "": launch_tpl = tpl
		if not C.jt(ab) and plain_tpl == "": plain_tpl = tpl
	C.RUN["fleet"] = [ship(launch_tpl)]
	check(not C.relicUseful("coolant"), "no coolant for a fleet whose only ability is launching wings")
	check(C.relicUseful("spotter"), "spotter offered to a carrier fleet")
	C.RUN["fleet"] = [ship(plain_tpl), ship(plain_tpl)]
	check(not C.relicUseful("spotter"), "no spotter without a carrier")
	check(C.relicUseful("lastlight"), "last light offered to a two ship fleet")

	# ledger2 raises the Command cap by one
	start("sunward")
	var cap0 = float(C.RUN["cpCap"]); C.addRelic("ledger2")
	check(C.commandCap() == cap0 + 1 and C.RUN.cpCap == cap0, "Ledger gives one temporary command point")
	var old = C.RUN.duplicate(true)
	old.erase("ledgerBaseCap"); old.cpCap += 1
	C.RUN = C.migrateRun(C.migrateRun(old))
	check(C.commandCap() == cap0 + 1 and C.RUN.cpCap == cap0, "an old Ledger save migrates exactly once")
	C.RUN.cpCap = C.fleetCP() - 1
	var used = C.fleetCP()
	var lines = C.applyOutcome({"payRelic": 1})
	var purse = preload("res://campaign/campaign_view.gd").purse(C)
	check(purse.cp == used and purse.cp_cap == used - 1 and lines.back().contains("over its command limit"),
		"trading at capacity keeps the fleet and explains the lower cap")
	C.RUN.credits = 9999
	C.RUN.cpCap = used + C.HULLS.warden.cp - 1
	C.yard_node = {"stock": {"hulls": ["warden"], "sold": [], "mods": []}}
	check(not C.preview_op("buyHull", "warden")[0].disabled_reason.is_empty(), "the traded Ledger cannot pay for another hull")
	C.addRelic("ledger2")
	check(C.commandCap() == used + C.HULLS.warden.cp and C.preview_op("buyHull", "warden")[0].disabled_reason.is_empty(),
		"reacquiring the Ledger restores exactly one point and the hull fits")
	check(C.TB["LATE_SHOP"]["skip"].has("ledger2"), "ledger2 stays out of the late shop")
	check_raid_recovery(lines.back())

	# the Ledger's cut also reaches the Chorus kill biomass (Artoo on PR 1744)
	start("chorus")
	var bio0 = C.factionWinEcon(100.0, {"kills": 3, "lost": []})["bio"]
	C.addRelic("ledger2")
	var bio1 = C.factionWinEcon(100.0, {"kills": 3, "lost": []})["bio"]
	var kill0 = bio0 - 100.0
	check(kill0 > 0 and bio1 - 100.0 == C.jsround(kill0 * 0.9), "ledger2 cuts Chorus kill biomass by 10%%: kill part %s -> %s" % [kill0, bio1 - 100.0])

	print("salvage_1653: %s" % ("PASS" if fails == 0 else "%d FAIL" % fails))
	quit(0 if fails == 0 else 1)
