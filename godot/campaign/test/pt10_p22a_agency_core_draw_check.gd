# Issue 4913: launch and recovery draws, the Flag captain's choice and a real Chorus sacrifice.
extends SceneTree
var c = preload("res://campaign/campaign.gd").new()
var failed := false

func check(ok, message: String) -> void:
	if not ok: printerr("FAIL: " + message); failed = true

func _initialize() -> void:
	var error = c.load_tables()
	if error != "": printerr(error); quit(1); return
	c.fixed_clock = true; c.persist_on = false
	c.META = c.migrateMeta(c.defaultMeta())
	var varied := false
	for id in c.ADMIRALS:
		c.META.admirals[id] = true
		c.META.mastery[id] = c.LINEAGE_XP[1]
		for alt in [false, true]:
			var label := "%s alt=%s" % [id, alt]
			var draw := _launch(id, alt, 4913)
			var fleet: Array = c.RUN.fleet
			c.RUN.fleet = [] # launch scores bare hulls, before any fitted ship can hit an effect cap
			_check_draw(label, c.fleetKit(fleet.map(func(s): return c._bare_hull(s.tpl))))
			c.RUN.fleet = fleet
			c.RUN.erase("patrons"); c.ensurePatrons()
			_check_draw(label + " restored", c.fleetKit())
			check(draw == _launch(id, alt, 4913), label + " repeats the draw")
			if draw != _launch(id, alt, 4914): varied = true
	check(varied, "equal fits vary by seed")
	for vets in [false, true]: _promotion(vets)
	_chorus()
	if not failed: print("PASS: %d admirals, both fleets, promotions and Chorus sacrifice" % c.ADMIRALS.size())
	quit(int(failed))

func _launch(id, alt, seed_value) -> Array:
	c.seed_rng(seed_value)
	c.newRun(id, c.ADMIRALS[id].fac, {"alt": alt}, false)
	return c.RUN.patrons

func _check_draw(label: String, kit: Dictionary) -> void:
	var scores := {}
	for p in c.PATRONS:
		var count = c.BOONS.keys().filter(func(id): return c.BOONS[id].get("p") == p and not c.BOONS[id].get("leg") and c.boonUseful(id, kit, 0)).size()
		scores[p] = 3 if count >= 3 else signi(count)
	var best := scores.values()
	best.sort(); best.reverse()
	var drawn := []
	for p in c.RUN.patrons: drawn.append(scores.get(p, 0)); scores.erase(p)
	check(drawn == best.slice(0, 4) and drawn.min() > 0, "%s drew %s from %s" % [label, drawn, best])

func _promotion(vets: bool) -> void:
	c.META.mastery.vex = c.LINEAGE_XP[4]
	c.META.unlocked.vets = vets
	_launch("vex", false, 4913)
	var flag = c.flagshipOf(); var due = c.perksDueAt(flag.cap.rank)
	check(flag.cap.perks.size() == due - 1 and flag.cap.pending == 1, "one open pick with vets=%s" % vets)
	if vets:
		c.RUN.reward = {"kind": "battle"}
		c.promotionsStep()
	else: c.promoteModal(flag.uid, c.mapScreen)
	if c.modal_d == null: check(false, "missing promotion"); return
	check(c.modal_d.kind == "promotions" and c.modal_d.data.ships == [flag] and flag.cap.offer.size() == 2, "real flagship choice")
	var pick = flag.cap.offer[0]
	c.act("takePerk", flag.uid + ":" + pick)
	check(pick in flag.cap.perks and flag.cap.perks.size() == due and c._promotion_ships().is_empty() and c.modal_d == null, "choice resolves once")

func _chorus() -> void:
	_launch("matriarch", false, 4913)
	c.RUN.sector = 2; c.RUN.patrons = ["iron", "rook", "storm", "star"]
	for p in c.PATRONS: c.META.favour[p] = c.FAVOUR_TIERS[c.syncedTier()].at
	check(not c.coreEatDue(), "no empty sacrifice")
	c.RUN.giftBoon = "i_plate"
	c.RUN.boons = [{"id": "i_plate", "r": 0}, {"id": "r_burn", "r": 0}, {"id": "e_hunt", "r": 0}]
	var sync = c.META.favour.duplicate()
	check(c.coreEatEligible() == ["rook"] and c.showCoreEatOffer(), "only a held non-gift run Core")
	if c.modal_d != null:
		check(c.coreEatPrompt(c.modal_d.data.cores) == "We can eat one held Core for this run. Every bio-ship changes, its protocols are lost, and earned sync stays.", "held Core terms")
		c.META.favour.hunger = 0
		check(c.coreEatEligible() == ["hunger"] and c.coreEatPrompt(c.coreEatEligible()) == "We can eat one unsynced Core. Every bio-ship changes, and we lose its protocols for this run.", "unsynced first")
		c.META.favour.hunger = sync.hunger
	check(not c.applyEatCore("iron"), "protect the gift")
	c.act("eatCore", "rook")
	check(c.RUN.eatenCore == "rook" and not c.hasBoon("r_burn") and c.hasBoon("i_plate") and c.META.favour == sync and not c.coreEatDue(), "lose only run power once")
