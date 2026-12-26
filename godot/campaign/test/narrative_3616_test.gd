extends SceneTree
# godot --headless --path godot --script res://campaign/test/narrative_3616_test.gd
const Campaign = preload("res://campaign/campaign.gd")
const Story = preload("res://story/story.gd")
const Voice = preload("res://story/battle_voice.gd")
const UI = preload("res://ui/campaign/campaign_ui.gd")
const Tips = preload("res://ui/campaign/campaign_tips.gd")
const View = preload("res://campaign/campaign_view.gd")

var failures := 0
var story := Story.new()
var ui := UI.new()

func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + message)

func campaign():
	var c := Campaign.new()
	var error := c.load_tables()
	check(error.is_empty(), error)
	c.persist_on = false
	c.fixed_clock = true
	c.rng.rnd_seed(3616)
	return c

func start(fac := "sunward", saved := ""):
	var c = campaign()
	story.C = c
	story.career.persist = false
	c.arc_source = story.arc_beat
	c.arc_chose_cb = story.arc_chose
	ui.C = c
	if saved.is_empty():
		var adm = c.TB.STORY_BEAT3[fac]["spotlights"].keys()[0]
		c.META["admirals"][adm] = true
		c.newRun(adm, fac)
	else:
		c.titleScreen()
		c.load_save_text(saved)
		c.act("continueRun")
	return c

func event(c, id: String) -> Dictionary:
	for e in c.EVENTS:
		if e["id"] == id: return c._event_for_faction(e)
	return {}

func startup_order(saved: String, id: String, late: bool) -> void:
	var c = campaign()
	var player := Story.new()
	player.career.save_path = "user://narrative_3616_test_career.json"
	c.load_save_text(saved)
	# Match campaign_host: attach before the title, Continue before the first UI frame.
	player.attach(c, not late)
	player.career.persist = false
	c.titleScreen()
	c.act("continueRun")
	var view := UI.new()
	view.C = c
	view.picked = c.availableNodes()[0]
	view._acts = c.page.acts
	if late:
		check(c.modal_d == null and c.RUN.has("pendingArc"), "Continue waits for story")
		view.cover_confirm()
		c.arc_source = Callable()
		c.act("enterNode", view.picked)
		check(c.RUN.pos == null and c.RUN.has("pendingArc") and not view._can_jump(), "invalid source keeps Jump locked")
		c.bind_story_arcs(player)
	check(c.modal_d != null and c.modal_d.kind == "event" and c.cur_event.id == id, "startup restores " + id)
	view.cover_confirm()
	view._confirm_map_jump()
	view._jump()
	c.act("enterNode", view.picked)
	check(c.RUN.pos == null and c.RUN.has("pendingArc") and c.modal_d != null, "Enter, Space and Jump cannot skip " + id)
	if late:
		c.arc_source = func(_beat): return {}
		c.act("continueRun")
		check(not c.RUN.has("pendingArc") and c.page.acts.any(func(a): return a[0] == "enterNode"), "empty card releases stale checkpoint")
	view.free()
	player.free()

func checkpoints() -> void:
	var c = start()
	c.act("pickAspect", c.ASPECTS.keys()[0])
	for beat in [1, 2]:
		var pending = c.SAVED_RUN.get("pendingArc", {})
		check(pending.get("beat") == beat and pending.get("variant") == "A", "checkpoint records beat and variant")
		c.act("closeModal")
		var id = c.cur_event["id"]
		startup_order(c.save_text(), id, false)
		startup_order(c.save_text(), id, true)
		c = start("sunward", c.save_text())
		check(c.modal_d != null and c.modal_d.kind == "event" and c.cur_event.id == id, "restore unanswered beat " + str(beat))
		check(not c.page.acts.any(func(a): return a[0] == "enterNode"), "no jump before answer")
		c.act("enterNode", c.availableNodes()[0])
		check(c.RUN.pos == null and c.cur_event.id == id, "direct map input cannot bypass story")
		c.mapScreen()
		c.act("enterNode", c.availableNodes()[0])
		check(c.RUN.pos == null and c.modal_d.kind == "event" and c.cur_event.id == id, "queued arrival restores unanswered beat")
		if beat == 1:
			c.act("eventChoice", "0")
		else:
			var i := int(c.cur_event.o.map(func(o): return o.k).find("ring"))
			c.act("eventChoice", str(i))
			check(c.modal_d.kind == "relic_pick", "second beat opens salvage picker")
			c = start("sunward", c.save_text())
			check(c.cur_event.id == id and c.RUN.relics.size() == 2, "picker quit leaves choice unanswered")
			c.act("eventChoice", str(i))
			c.act("eventChoice", str(i) + ":1")
			check(c.RUN.relics.size() == 1 and c.RUN.flags.has("vs_rang"), "one salvage paid")
		check(c.SAVED_RUN.flags.has(id) and not c.SAVED_RUN.has("pendingArc"), "answer and clear share checkpoint")
		var relics = c.RUN.relics.duplicate()
		c = start("sunward", c.save_text())
		check(c.modal_d == null and c.page.kind == "map" and c.RUN.relics == relics, "answered beat stays answered")
		check(c.page.acts.any(func(a): return a[0] == "enterNode"), "map enabled after answer")
		if beat == 1:
			c.RUN.relics = c.RELICS.keys().slice(0, 2)
			c._advance_sector()
	var sim = start()
	sim.arc_source = null
	sim.act("pickAspect", sim.ASPECTS.keys()[0])
	sim.act("closeModal")
	check(sim.modal_d == null and not sim.SAVED_RUN.has("pendingArc"), "sim has no pending story")

func hire_and_trade() -> void:
	var c = start("glasswrights")
	var offer := event(c, "merc")
	c.RUN.credits = 80
	c.RUN.cpCap = c.fleetCP() + 2
	var tpl = c.equivHull("harrow", "glasswrights")
	check(tpl == "i_wisp" and c.HULLS[tpl].cp == 2, "released Glasswright sliver")
	for text in [offer.t, offer.b, offer.o[0].s, str(ui._event_outcome_chips(offer.o[0]))]:
		check("sliver" in text and "lancet" not in text, "sliver offered in " + text)
	c.show_event(offer)
	c.act("eventChoice", "0")
	check(c.RUN.fleet.back().tpl == tpl and c.RUN.credits == 0 and c.fleetCP() == c.RUN.cpCap, "80 credits buys the previewed ship")
	for ship in c.RUN.fleet: ship.mods.clear()
	var spare = c.MODULES.keys()[0]
	c.RUN.inventory = [spare]
	c.RUN.fleet[0].mods = [spare]
	check("random" in c.refitTradePreview().detail, "fitted refit takes priority")
	c.applyOutcome({"loseMod": 1})
	check(c.RUN.fleet[0].mods.is_empty() and c.modName(spare) in c.refitTradePreview().detail, "first spare named")
	c.applyOutcome({"loseMod": 1})
	check(c.RUN.inventory.is_empty() and c.refitTradePreview().chip == "No cost", "empty trade is free")

func paid_events() -> void:
	for fac in campaign().RUN_FACTIONS:
		var c = start(fac)
		check(c.eventOptCost(event(c, "seer").o[0]) == 45.0, fac + " seer trade costs 45")
		var spare = c.MODULES.keys()[0]
		for ship in c.RUN.fleet: ship.mods.clear()
		for refits in ["empty", "hold", "fitted"]:
			c.RUN.inventory = [spare] if refits == "hold" else []
			c.RUN.fleet[0].mods = [spare] if refits == "fitted" else []
			for funds in [20, 100]:
				c.RUN[c.hullKey()] = funds
				check_paid_deck(c, refits)

func check_paid_deck(c, refits: String) -> void:
	for base in c.EVENTS:
		var card: Dictionary = c._event_for_faction(base)
		for i in card.o.size():
			var option: Dictionary = card.o[i]
			if c.eventOptCost(option) <= 0.0: continue
			var tag := "%s/%s/%d %s %d" % [c.RUN.fac, card.id, i, refits, c.hullFunds()]
			check_paid_choice(c, option, tag, card.id == "seer" and i == 0, refits)

func check_paid_choice(c, option: Dictionary, tag: String, seer: bool, refits: String) -> void:
	var text := ui._event_choice_text(option)
	var chips := ui._event_outcome_chips(option)
	var words := (str(text) + str(chips)).to_lower()
	check("no cost" not in words and "for free" not in words and "gifts the hardware anyway" not in words, tag + " paid preview")
	if seer:
		var price := "45 " + str(c.hullWord())
		var labels := chips.map(func(chip): return chip[0])
		check(labels.count("-" + price) == 1 and "" not in labels, tag + " one price chip")
		check("gift" not in words and c.eventOptOk(option) == (c.hullFunds() >= 45), tag + " paid trade")
		check(("not enough" in text.detail) == (c.hullFunds() < 45), tag + " affordability")
		match refits:
			"empty": check(price in text.detail and labels.size() == 2, tag + " currency only")
			"hold": check(c.modName(c.RUN.inventory[0]) in text.detail and "-1 from hold" in labels, tag + " named spare")
			"fitted": check("random" in text.detail and text.label == option.display, tag + " fitted trade")
	if not c.eventOptOk(option): return
	var run: Dictionary = c.RUN
	var uid: int = c.UID
	c.RUN = run.duplicate(true)
	var receipt := str(c.applyOutcome(option.r)).to_lower()
	check("gifts the hardware anyway" not in receipt and "for free" not in receipt and "no cost" not in receipt, tag + " paid receipt")
	if seer:
		check(c.hullFunds() == run[c.hullKey()] - 45, tag + " charged once")
		check(c.RUN.inventory.is_empty() and c.RUN.fleet[0].mods.is_empty(), tag + " traded the advertised refit")
		if refits == "empty": check("45 " + c.hullWord() in receipt, tag + " receipt names payment")
	c.RUN = run
	c.UID = uid

func receipts() -> void:
	for fac in ["sunward", "chorus"]:
		var c = start(fac)
		c.RUN.heat = ["h_repair"]
		c.RUN.map.cond = "scarce"
		var node = c.RUN.map.cols[0][0]
		node.rw = {"k": "repair"}
		c.RUN.pos = node.id
		c.RUN.curNode = node.id
		for ship in c.RUN.fleet: ship.hp = c.derive(ship).maxHp
		c.RUN.fleet[0].hp -= 1
		c.rewardFlow({"cfg": {"kind": "battle", "node": node.id}, "kills": 0, "rounds": 1, "lost": [], "xp": []})
		var extra: String = c.modal_d.data.extra
		check("+1 " in extra and ("Regrowth" in extra if fac == "chorus" else "Field repairs" in extra), "actual capped field gain")
		c.resumeReward()
		check("9.375%" in c.modal_d.data.extra, "restored victory shows effective heat and Scarcity rate")
		for ship in c.RUN.fleet: ship.hp = 1
		var material := "carapace" if fac == "chorus" else "hull"
		var fleet_loss := ("Bio-fleet" if fac == "chorus" else "Fleet") + " loses 0 " + material + " in total."
		var single_losses: Array = c.RUN.fleet.map(func(ship): return Campaign.ship_with_article(ship.name, true) + " takes 0 " + material + " damage.")
		for field in ["dmgOne", "dmgAll", "dmgBig"]:
			var r := {field: 0.25}
			var receipt: Array = c.applyOutcome(r)
			var expected := [fleet_loss] if field == "dmgAll" else single_losses
			check(receipt.size() == 1 and receipt[0] in expected, "zero damage receipt " + field)
			check(c.RUN.fleet.all(func(ship): return ship.hp == 1), "one HP floor " + field)
			check("up to" in str(ui._event_outcome_chips({"r": r})), "damage preview " + field)
		c.hunterMigrate()
		c.RUN.hunterAssign[0] = "eclipse"
		check(c.hunterStrike() == "The hunt takes its toll. " + fleet_loss, "zero toll receipt")
		check(c.RUN.fleet.all(func(ship): return ship.hp == 1), "tithe respects floor")
		c.RUN.fleet[0].hp = 2
		check(c.hunterStrike() == "The hunt takes its toll. " + fleet_loss.replace("loses 0", "loses 1"), "capped toll receipt")
		check(c.RUN.fleet.all(func(ship): return ship.hp == 1), "tithe takes one HP")
		for ship in c.RUN.fleet: ship.hp = c.derive(ship).maxHp
		check(c.hunterStrike() == "The hunt wears on your fleet: every ship loses 6% of its hull.", "full tithe receipt")
		for ship in c.RUN.fleet:
			var max_hp = c.derive(ship).maxHp
			check(ship.hp == max_hp - c.jsround(max_hp * 0.06), "full tithe damage")
		check(event(c, "reactor").o[1].s == "Uses one refit from the hold. Zero " + material + " damage.", "reactor refit wording")
		for key in ["war", "scarce"]:
			c.RUN.map.cond = key
			var detail := View.condition_detail(c, c.sectorCond())
			var bonus := "20%" if key == "war" else "25%"
			check(detail == View.sector_notes(c).cond_d and bonus + " more " + c.hullWord() in detail, "briefing and map currency " + key)
		var cap = c.flagshipOf().cap
		cap.xp = c.RANK_XP[int(cap.rank)] + 2
		check("loses 2 experience" in str(c.applyOutcome({"payXp": 15})), "rank floor caps discipline")
		if fac == "chorus":
			check("decoy" in str(c.applyOutcome({"loseMod": 1})), "recover decoy without a gift")
			var result := str(c.applyOutcome({"upgradeOne": 1, "healAll": 0.3, "dmgAll": 0.1, "xp": 10}))
			check("carapace" in result and "bio-ship" in result and "forge" not in result, "thermal vent and bio-fleet receipts")

func projections() -> void:
	var c = start()
	c.hunterMigrate()
	c.RUN.hunterAssign[0] = "eclipse"
	c.hunterActive()
	var before := JSON.stringify(c.RUN)
	var seed = c.rng.rng_s
	check("unchanged" in str(ui._event_outcome_chips({"r": {"hunterClock": -1}})), "clock floor")
	check("+0.5" in str(ui._event_outcome_chips({"r": {"hunterClock": 1}})), "Eclipse clock")
	check(before == JSON.stringify(c.RUN) and seed == c.rng.rng_s, "preview leaves run and RNG alone")
	c.RUN.hunterClock = c.HUNTER_CLOCK - 0.5
	var projection = c.hunterClockProjection(2)
	c.hunterClockAdd(2)
	check(projection.delta == 0.5 and projection.strike and c.RUN.hunterStrike and projection.value == c.RUN.hunterClock, "capped strike matches settlement")
	var large = c.newShip("b_brood")
	var small = c.newShip("reliquary")
	c.RUN.fleet = [small, large]
	check(c.wingPerkTarget() == large, "largest carrier first")
	large.wingVet = {"kills": 0, "perks": c.WING_PERKS.keys().slice(0, 3)}
	var pilot = event(c, "pilot").o[1]
	check(c.wingPerkTarget() == small and c.eventOptOk(pilot), "skip capped carrier")
	check(small.name in str(c.applyOutcome(pilot.r)) and small.wingVet.perks.size() == 1, "eligible carrier gets perk")
	small.wingVet = large.wingVet.duplicate(true)
	check(not c.eventOptOk(pilot) and c.wingPerkTarget() == null, "all capped disables pilot")

func chorus() -> void:
	var c = start("chorus")
	c.RUN.admiral = "voice"
	c.RUN.map.cond = "scarce"
	c.hunterMigrate()
	c.RUN.hunterAssign[0] = "hullbreakers"
	c.hunterActive()
	var cards := Tips.cards_for(true)
	check(cards.map(func(t): return t[0]) == Tips.CARDS.map(func(t): return t[0]), "same tip IDs")
	check("credits" not in str(cards) and "Growth Cradle" in str(cards) and "biomass" in str(cards), "biomass tips")
	check("biomass" in str(View.hunter_dossier(c)) and "Growth Cradle" in View.sector_notes(c).cond_d, "raid and Scarcity")
	var ev := event(c, "reactor")
	check(c.eventChoiceIndices(ev) == [0, 1, 3], "hide foreign option without renumbering")
	c.RUN.bio = 100
	c.show_event(ev)
	c.act("eventChoice", "3")
	check(c.RUN.bio == 55 and c.RUN.flags.reactor == "pay", "original index pays for the correct choice")
	check("Memory" in story.line("voice", "sector", c.RUN, 2) and "Memory" in event(c, "derelict").b, "Memory initially speaks")
	c.RUN.flags.ch_hunger = 1
	check("Hunger" in story.line("voice", "sector", c.RUN, 2) and "Memory" not in event(c, "derelict").b, "Hunger takes over")
	var voice := Voice.new()
	voice.setup_from_rules(c, {})
	for moment in ["start", "boss", "hunter", "lost", "win", "loss"]:
		for i in 8:
			var line := voice.adm_text(moment)
			check(not line.is_empty() and "Memory" not in line, "silenced in " + moment)
	check("Memory" not in voice.sit_text("by_enemy", "glasswrights"), "silenced in matchup")
	voice.info.enemy_fac = "chorus"
	var enemy := ""
	for i in 8: enemy += voice._boss_text("boss_hail")
	check("Memory" in enemy, "enemy Chorus unaffected")

func endings() -> void:
	var c = start()
	for fac in ["sunward", "hullbreakers"]:
		for sector in [1, 2, 3]:
			var run := {"fac": fac, "sector": sector}
			var line := str(c.runEnding(run, false))
			check(("rim" in line or "Rook" in line) == (sector == 3), "loss location " + fac + str(sector))
			check(c.runEnding(run, false, true).is_empty(), "abandonment suppressed")
	c.arc_source = null
	c.act("pickAspect", c.ASPECTS.keys()[0])
	c.act("closeModal")
	c.RUN.sector = 3
	c.RUN.flags = {"mercy": 2}
	c.hunterMigrate()
	c.RUN.hunterAssign[2] = "eclipse"
	var hunter = c.hunterActive()
	c.B = {"hunter": hunter, "units": [], "cfg": {"kind": "hunter"}}
	var voice := Voice.new()
	voice.setup_from_rules(c, {})
	check(voice._hunter_text("open") == voice.rival.D.eclipse.final_by.mercy, "first hail reads actual mercy")
	hunter.revived = true
	hunter.scars = 1
	c.B = null
	c.saveRun()
	var saved: String = c.save_text()
	Voice._run_memory.clear()
	c = start("sunward", saved)
	hunter = c.hunterActive()
	check(c.hunterBossOnly(hunter), "revived Eclipse returns at the boss")
	c.B = {"hunter": hunter, "units": [], "cfg": {"kind": "boss"}}
	voice = Voice.new()
	voice.setup_from_rules(c, {})
	check(voice._hunter_text("open") in voice.rival.D.eclipse.final, "restart keeps ordinary final pool")

func _init() -> void:
	checkpoints()
	hire_and_trade()
	paid_events()
	receipts()
	projections()
	chorus()
	endings()
	story.free()
	ui.free()
	print("Narrative 3616: ", "PASS" if failures == 0 else "FAIL")
	quit(1 if failures else 0)
