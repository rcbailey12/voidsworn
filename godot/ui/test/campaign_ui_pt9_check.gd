extends SceneTree
## Issue 4439 (Refs 4366; Playtest 9 notes 004, 005, 006, 010 and 011), headless at 1920x1080 at 1.0, 1.15 and 1.3:
##   1. Reward cards: the figure a card leads with names its stat, every relic, boon and perk has a mark for what it does
##      (no crate, no core letter), and the tag, figure and digit columns line up on cards with and without a figure.
##   2. Shipyard: on the Hull Broker each gun of every shipped hull is one line on shared columns, a 4-gun console shows its
##      last gun whole with no scrolling, and a refit preview tints only the figure that moves.
##   3. Sector Briefing: the objective and the gate fleet stand large above a rule, then one line each for the sector's
##      conditions, hazard and Hunter, each behind its mark. Only the Hunter wears Hunter red.
## Run: godot --headless --path godot --script res://ui/test/campaign_ui_pt9_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Story := preload("res://story/story.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")
const RewardCard := preload("res://ui/campaign/reward_card.gd")
const Briefing := preload("res://ui/campaign/sector_briefing.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const FIGURES := {   # how the rules word it, and what the card leads with
	"Lances deal +35% damage.": "+35% damage", "Explodes, dealing 30 damage to ships next to it.": "30 damage",
	"The fleet aims 15 better.": "+15 aim", "Rams from the first 3 hexes hit.": "3 hexes", "Hits at x2 strength.": "x2",
	"Below 30% hull, this ship deals +20% damage.": "+20% damage", "Regrows (5% a round) once.": "", "It cannot die in round one.": "",
}

var C: Campaign
var ui: CampaignUI
var checks := 0
var fails := 0


func _init() -> void:
	Guard.arm(self, "campaign_ui_pt9_check", 300.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		print("FAIL: " + what)


func _frames(n := 5) -> void:
	for _i in n: await process_frame


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	C = Campaign.new()
	var err: String = C.load_tables()
	if err != "":
		printerr("FAIL: " + err)
		quit(1)
		return
	C.persist_on = false
	C.fixed_clock = true
	C.arcs_on = true
	ui = CampaignUI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	var story := Story.new()
	story.name = "Story"
	story.C = C
	story.career.persist = false
	root.add_child(story)
	ui.bind(C)
	ui.teaching.disabled = true
	ui.map3d.intel = MapIntel.new(C)
	root.size = Vector2i(1920, 1080)
	_check_words()
	for scale: float in [1.0, 1.15, 1.3]:
		UiScale.set_player(scale)
		ui._rescale()
		await _frames()
		await _check_cards("at %.2f" % scale)
		await _check_yard("at %.2f" % scale)
		await _check_briefing("at %.2f" % scale)
	C.modal_d = null
	ui.queue_free()
	story.queue_free()
	await _frames()
	UiScale.set_player(1.0)
	StaticCaches.clear_all()
	print("%s: campaign UI, Playtest 9: %d of %d checks failed" % ["PASS" if fails == 0 else "FAIL", fails, checks])
	quit(1 if fails > 0 else 0)


func _new_run(fac := "sunward", admiral := "vex") -> void:
	C.META = C.defaultMeta()
	C.META["admirals"][admiral] = true
	C.META["opts"]["playtestAll"] = false
	C.seed_rng(4439)
	C.newRun(admiral, fac)
	C.modal_d = null


func _named(top: Node, called: String) -> Array:
	return top.find_children(called, "", true, false).filter(func(n): return n.is_visible_in_tree() and not n.is_queued_for_deletion())


func _with_meta(top: Node, key: String) -> Array:
	return top.find_children("*", "", true, false).filter(func(n): return n.has_meta(key) and n.is_visible_in_tree() and not n.is_queued_for_deletion())


# Every value within a pixel of the first. Nothing to compare is a failure, not a pass.
func _same(values: Array) -> bool:
	return not values.is_empty() and values.all(func(v): return absf(float(v) - float(values[0])) <= 1.0)


func _right(c: Control) -> float:
	return c.get_global_rect().end.x


# ---------------------------------------------------------------- 1: reward cards

func _check_words() -> void:
	for said: String in FIGURES:
		check(RewardCard.key_figure(said) == FIGURES[said], "\"%s\" leads with \"%s\" (got \"%s\")" % [said, FIGURES[said], RewardCard.key_figure(said)])
	for table: Array in [["relic", C.RELICS.keys().map(func(r): return C.relicDesc(r)), 9], ["boon", C.BOONS.keys().map(func(b): return C.BOON_D[b][0]), 9],
			["perk", C.PERKS.keys().map(func(p): return C.PERKS[p]["d"]), 6]]:
		var kinds := {}
		for said: String in table[1]:
			var kind := RewardCard.kind_of(said)
			kinds[kind] = int(kinds.get(kind, 0)) + 1
			var mark := RewardCard.mark(kind, 1.0, Color.WHITE)
			check(kind == "salvage" or (mark is TextureRect and mark.texture != null), "the %s mark \"%s\" is drawn (%s)" % [table[0], kind, said])
			mark.free()
		check(kinds.size() >= table[2], "%s cards tell %d kinds apart (%s)" % [table[0], table[2], kinds])
		check(kinds.values().max() * 3 <= table[1].size(), "no one mark stands on more than a third of the %s cards (%s)" % [table[0], kinds])
	for r in C.RELICS:
		check(RewardCard.kind_of(C.relicDesc(r)) != "salvage" or C.relicDesc(r).contains("credits") or C.relicDesc(r).contains("biomass"),
			"only what pays wears the crate (%s)" % C.relicName(r))
	check(RewardCard.kind_of("Lances ignite. Epic: rams too.") == "lance", "a card's mark is for its own effect, not its Epic tail")


func _check_cards(tag: String) -> void:
	_new_run()
	C.mapScreen()
	var relics := ["quiet", "ledger", "armourweave", "spare"]
	for offer: Array in [["star", ["a_lance", "a_mark", "a_long"]], ["iron", ["i_wall", "i_plate", "i_brace"]],
			["hunger", ["h_hatch", "h_wings", "h_feast"]]]:   # Spore Hatch is the card with no figure (issue 4480)
		C.modal_d = null
		C.RUN["reward"] = {"kind": "elite", "stage": "pick", "rw": {"k": "boon", "p": offer[0]},
			"boonOffer": offer[1].map(func(id): return {"id": id, "r": 1 if id == "a_mark" else 0})}
		C.show_page("battle", {}, [])
		C.resumeReward()
		await _check_columns("%s boons %s" % [offer[0], tag], 3, true)
	C.modal_d = null
	C.show_modal("relic", {"opts": relics, "boss": true}, relics.map(func(r): return ["takeRelic", r, 1]))
	await _check_columns("relics " + tag, 4, false)
	var cards := _with_meta(ui.modal_box, "reward_card")
	for i in mini(cards.size(), relics.size()):
		var flavour := str(C.or_(C.RELICS[relics[i]].get("fl"), ""))
		check(cards[i].tooltip_text == flavour, "%s's flavour waits on its card's hover %s" % [C.relicName(relics[i]), tag])
		check(_named(cards[i], "RewardEffect")[0].text == C.relicDesc(relics[i]), "%s's card says its effect alone %s" % [C.relicName(relics[i]), tag])
	# The figure's column has room for every figure in the game beside its digit.
	var said: Array = C.RELICS.keys().map(func(r): return C.relicDesc(r)) + C.PERKS.values().map(func(p): return p["d"])
	for b in C.BOONS: said.append_array(C.BOON_D[b])
	var k: float = ui.k
	for words: String in said:
		var card := RewardCard.make(k, {"name": "x", "effect": words, "key": "1"})
		root.add_child(card)
		var need: float = _named(card, "RewardRail")[0].get_combined_minimum_size().x
		check(need <= T3.px(RewardCard.RAIL, k), "\"%s\" fits its column %s (%d px)" % [RewardCard.key_figure(words), tag, need])
		card.free()


func _check_columns(tag: String, count: int, tags: bool) -> void:
	await _frames(8)
	var cards := _with_meta(ui.modal_box, "reward_card")
	check(cards.size() == count, "%s: %d cards (%d)" % [tag, count, cards.size()])
	var figures := _named(ui.modal_box, "RewardFigure")
	check(_same(_named(ui.modal_box, "RewardRail").map(func(c): return c.global_position.x)), "%s: the right-hand columns start together" % tag)
	check(_same(_named(ui.modal_box, "keycap").map(_right)), "%s: the digits line up" % tag)
	check(figures.size() > 0 and _same(figures.map(_right)), "%s: the figures line up (%d)" % [tag, figures.size()])
	if tags:
		var badges := _named(ui.modal_box, "RewardTag")
		check(badges.size() == count and _same(badges.map(_right)), "%s: the rarity tags line up (%s)" % [tag, badges.map(_right)])
		if tag.begins_with("hunger"): check(figures.size() < count, "%s: a card with no figure stands among them" % tag)
	var marks := {}
	for m in _with_meta(ui.modal_box, "reward_mark"): marks[m.get_meta("reward_mark", "")] = true
	check(marks.size() >= 2, "%s: the marks differ (%s)" % [tag, marks.keys()])


# ---------------------------------------------------------------- 2: shipyard

func _open_yard(hull: String, tab: String) -> Control:
	C.RUN["fleet"] = [C.RUN["fleet"][0], C.newShip(hull)]
	C.RUN["flagUid"] = C.RUN["fleet"][1]["uid"]
	C.RUN["cpCap"] = 60
	C.shipyardScreen({"id": "SY", "type": "shipyard", "stock": {"hulls": [hull], "cap": [], "mods": ["prow"], "sold": []}})
	ui.render()
	await _frames()
	for page in ui.page_box.get_children():
		if "inspector_scroll" in page and not page.is_queued_for_deletion():
			page._set_tab(tab)
			await _frames()
			return page
	return null


func _check_yard(tag: String) -> void:
	for fac: String in C.RUN_FACTIONS:
		_new_run(fac, C.ADMIRALS.keys().filter(func(a): return str(C.ADMIRALS[a].get("fac", "")) == fac)[0])
		for hull: String in C.FACTIONS[fac]["roster"]:
			_check_guns(await _open_yard(hull, "broker"), "%s %s" % [hull, tag])
	_new_run("eclipse", C.ADMIRALS.keys().filter(func(a): return str(C.ADMIRALS[a].get("fac", "")) == "eclipse")[0])
	var yard := await _open_yard("d_harvester", "market")
	_check_guns(yard, "d_harvester on the Refit Market " + tag)
	# A refit that lifts one gun's damage: that figure alone turns green, and leaving puts the row back.
	var after: Dictionary = C.derive(yard.selected).duplicate(true)
	after["weapons"][0]["dmg"] = float(after["weapons"][0]["dmg"]) * 2.0
	yard._project_armament_preview(after)
	var cells: Array = yard._row_layouts[0]["detail"].get_children()
	check(cells.map(func(c): return c.get_theme_color("font_color") == GS.VERD) == [true, false, false], "a refit preview tints only the damage it lifts " + tag)
	yard._reset_armament_preview()
	check(yard._row_layouts[0]["detail"].get_children().map(func(c): return c.text) == Array(str(yard._row_stat_labels[0]["rest"]).split(" · ")), "the row returns after the preview " + tag)


func _check_guns(yard: Control, tag: String) -> void:
	var rows: Array = yard._row_layouts
	var view: Rect2 = yard.inspector_scroll.get_global_rect()
	var console: Rect2 = yard._insp_outer_scroll.get_global_rect()
	var ends: Array = [[], [], []]
	for i in rows.size():
		var cells: Array = rows[i]["detail"].get_children()
		check(rows[i]["title"].get_line_count() == 1 and _same(cells.map(func(c): return c.global_position.y)), "%s: gun %d is one line" % [tag, i + 1])
		check(cells.size() in [3, 4] and _named(rows[i]["hrow"], "GunRole").size() == 1, "%s: gun %d has its mark and three figures, or a tag too (%d)" % [tag, i + 1, cells.size()])
		for c in 3: ends[c].append(_right(cells[c]))
	check(ends.all(_same), "%s: damage, range and hit line up down the list" % tag)
	if rows.size() <= 4 or UiScale.player < 1.3:
		var last: Rect2 = rows[-1]["wrap"].get_global_rect()
		check(view.grow(1.0).encloses(last) and console.grow(1.0).encloses(last), "%s: all %d guns show whole (%s in %s)" % [tag, rows.size(), last, view])
	if tag.begins_with("d_harvester"):
		check(rows.size() == 4 and rows[3]["title"].text == "Null spire", "%s: the fourth gun is the Null spire" % tag)


# ---------------------------------------------------------------- 3: sector briefing

func _check_briefing(tag: String) -> void:
	for fac in C.FACTIONS:
		if C.TB["FAC_RULES"].has(fac): check(Briefing.GATE_SAYS.has(fac), "%s has its one line at the gate" % fac)
	_new_run()
	C.RUN["sector"] = 2
	C.RUN["map"]["cond"] = "scarce"
	C.mapScreen()
	var hunters: Array = C.FACTIONS.keys().filter(func(f): return C.hunterCanReturn(f))
	check(not hunters.is_empty(), "a Hunter can come back " + tag)
	if hunters.is_empty(): return
	C.show_modal("sector", {"fac": C.RUN["map"]["fac"], "cond": C.sectorCond(), "region": C.RUN["map"].get("region"), "adapt": C.TB["HUNTER_ADAPT"].keys()[0],
		"adaptFac": hunters[0], "adaptWho": "The Pale Regent", "adaptLine": "", "adaptWhy": "lances"}, [["closeModal", "", 1]])
	await _frames(8)
	var rows := _with_meta(ui.modal_box, "briefing_tier")
	rows.sort_custom(func(a, b): return a.global_position.y < b.global_position.y)
	check(rows.map(func(r): return r.get_meta("briefing_tier", 0)) == [1, 1, 2, 2, 2, 2], "the objective and the gate lead, then four short rows %s (%s)" % [tag, rows.map(func(r): return r.get_meta("briefing_tier", 0))])
	check(rows.size() > 1 and rows[0].has_meta("briefing_objective"), "the objective is first " + tag)
	check(_same(rows.map(func(r): return r.get_child(0).get_global_rect().get_center().x)), "the marks stand in one column " + tag)
	var sizes := {1: [], 2: []}
	for row in rows:
		var labels: Array = row.find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree())
		var said: Label = labels[1]
		sizes[row.get_meta("briefing_tier", 0)].append(said.get_theme_font_size("font_size"))
		var red: bool = labels.any(func(l): return l.get_theme_color("font_color").is_equal_approx(T3.colour(&"hunter")))
		check(red == row.has_meta("hunter_strip"), "only the Hunter's row is Hunter red %s (%s)" % [tag, labels[0].text])
		if row.get_meta("briefing_tier", 0) == 2:
			check(labels.size() == 2 and said.get_line_count() == 1, "%s is one line %s (%s)" % [labels[0].text, tag, said.text])
	check(sizes[1].min() > sizes[2].max(), "the first tier reads larger %s (%s)" % [tag, sizes])
	check(_with_meta(ui.modal_box, "hunter_strip").size() == 1, "the Hunter has one row " + tag)
