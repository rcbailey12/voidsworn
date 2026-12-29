extends SceneTree
## Issue 4439 (Refs 4366; Playtest 9 notes 004, 005, 006, 010 and 011), headless at 1920x1080 at 1.0, 1.15 and 1.3:
##   1. Reward cards: a card's pills name their stats, every relic, boon and perk has a mark for what it does (no crate, no
##      core letter), and the digit, tag and pill columns line up (issue 4595: the digit stands in a gutter at the left).
##   2. Shipyard: on the Hull Broker each gun of every shipped hull is one line on shared columns, a 4-gun console shows its
##      last gun whole with no scrolling, and a refit preview tints only the figure that moves.
##   3. Sector Briefing (issues 4439, 4526 and 4595), at three windows by three scales: the objective, the gate fleet and
##      this sector's Hunter stand large above a rule, then one line of framed pills each for the jump, the condition (no row
##      when there is none), the hazard and the next Hunter. Nothing scrolls, overlaps, leaves the frame or runs past its
##      word cap, only the Hunter wears Hunter red, and every figure is the rules' own. Planted faults prove the measuring
##      can fail.
## Run: godot --headless --path godot --script res://ui/test/campaign_ui_pt9_check.gd [-- briefing]   (part 3 alone)

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Story := preload("res://story/story.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")
const RewardCard := preload("res://ui/campaign/reward_card.gd")
const RewardFace := preload("res://ui/campaign/reward_face.gd")
const Briefing := preload("res://ui/campaign/sector_briefing.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const FIGURES := {   # a reward, and what its card's pills say
	"boon:a_lance": "+35% lance damage", "boon:i_line": "-12% hull damage", "boon:s_ion": "+22% vs shields",
	"boon:h_hatch": "+1 wing, +1 spare", "boon:i_wall": "-40% hull damage", "perk:laststand": "1 hull left",
	"perk:steady": "+2 hexes", "refit:chaser": "+30 degree arc, -20% damage in new arc",
}

const WINDOWS := [Vector2i(1024, 768), Vector2i(1920, 1080), Vector2i(2560, 1440)]
const SCALES := [1.0, 1.15, 1.3]
const CAPS := {"tier 1": 34, "row": 14, "orders": 84, "dialog": 105}   # words, split on spaces, labels included
const MAX_PILLS := 3
const MAX_LABEL := 4   # words in a pill beside its figure (RULEBOOK 9.21)
const QUOTE_LINES := 2

var C: Campaign
var ui: CampaignUI
var story: Story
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


func _resize(window: Vector2i, scale: float) -> void:
	root.size = window
	UiScale.set_player(scale)
	ui._rescale()
	await _frames()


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
	story = Story.new()
	story.name = "Story"
	story.C = C
	story.career.persist = false
	root.add_child(story)
	ui.bind(C)
	ui.teaching.disabled = true
	ui.map3d.intel = MapIntel.new(C)
	root.size = Vector2i(1920, 1080)
	if not OS.get_cmdline_user_args().has("briefing"):
		_check_words()
		for scale: float in SCALES:
			await _resize(Vector2i(1920, 1080), scale)
			await _check_cards("at %.2f" % scale)
			await _check_yard("at %.2f" % scale)
	await _resize(Vector2i(1920, 1080), 1.0)
	_check_briefing_rules()
	_check_hunter_rows()
	await _check_planted_faults()
	for i in WINDOWS.size() * SCALES.size():
		var window: Vector2i = WINDOWS[i / SCALES.size()]
		var scale: float = SCALES[i % SCALES.size()]
		await _resize(window, scale)
		await _check_briefing("at %dx%d, %.2f" % [window.x, window.y, scale], i)
	C.modal_d = null
	ui.queue_free()
	story.queue_free()
	await _frames()
	UiScale.set_player(1.0)
	StaticCaches.clear_all()
	print("wordiest briefing: %s" % most)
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


# The kit's framed pills under a node, whether it is on the screen or not.
func _pills(top: Node) -> Array:
	return top.find_children("*", "PanelContainer", true, false).filter(func(p): return p.has_meta("t3_e3_pill") and not p.is_queued_for_deletion())


func _pill_says(pill: Control) -> String:
	return " ".join(pill.find_children("*", "Label", true, false).map(func(l): return l.text))


# ---------------------------------------------------------------- 1: reward cards

func _check_words() -> void:
	for id: String in FIGURES:
		var card := RewardCard.make(1.0, RewardCard.dress(RewardFace.of(C, id.get_slice(":", 0), id.get_slice(":", 1)), 1.0, Color.WHITE).merged({"name": "x"}))
		var said := ", ".join(_pills(card).map(_pill_says))
		check(said == FIGURES[id], "%s's pills say \"%s\" (got \"%s\")" % [id, FIGURES[id], said])
		card.free()
	for table: Array in [["relic", C.RELICS.keys().map(func(r): return C.relicIcon(r)), 9], ["boon", C.BOONS.keys().map(func(b): return RewardFace.of(C, "boon", b)["icon"]), 9],
			["perk", C.PERKS.keys().map(func(p): return RewardFace.of(C, "perk", p)["icon"]), 6]]:
		var kinds := {}
		for kind: String in table[1]:
			kinds[kind] = int(kinds.get(kind, 0)) + 1
			var mark := RewardCard.mark(kind, 1.0, Color.WHITE)
			check(kind in ["salvage", "perk"] or (mark is TextureRect and mark.texture != null), "the %s mark \"%s\" is drawn" % [table[0], kind])
			mark.free()
		check(kinds.size() >= table[2], "%s cards tell %d kinds apart (%s)" % [table[0], table[2], kinds])
		check(kinds.values().max() * 3 <= table[1].size(), "no one mark stands on more than a third of the %s cards (%s)" % [table[0], kinds])
	for r in C.RELICS:
		check(C.relicIcon(r) != "salvage" or C.relicDesc(r).contains("credits") or C.relicDesc(r).contains("biomass"),
			"only what pays wears the crate (%s)" % C.relicName(r))


func _check_cards(tag: String) -> void:
	_new_run()
	C.mapScreen()
	var relics := ["quiet", "ledger", "armourweave", "spare"]
	for offer: Array in [["star", ["a_lance", "a_mark", "a_long"]], ["iron", ["i_wall", "i_plate", "i_brace"]],
			["hunger", ["h_hatch", "h_wings", "h_feast"]]]:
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
		var rule := "%s\n%s" % [C.relicDesc(relics[i]), C.relicFlavour(relics[i])]
		check(cards[i].tooltip_text == RewardCard.tip_lines(rule), "%s's rule and flavour wait on its card's hover %s" % [C.relicName(relics[i]), tag])
		check(_named(cards[i], "RewardEffect").map(func(l): return l.text) == ([C.relicShort(relics[i])] if C.relicShort(relics[i]) != "" else []), "%s's card says its short line, or has none, %s" % [C.relicName(relics[i]), tag])
	# The pills' column has room for every pill in the game.
	var said := {}
	for r in C.RELICS:
		for pill: Dictionary in RewardCard.relic(C, r)["pills"]: said[pill["text"]] = pill["tone"]
	for family: Array in [["perk", C.PERKS, 1], ["refit", C.MODULES, 1], ["boon", C.BOONS, 4]]:
		for id: String in family[1]:
			for rarity: int in family[2]:
				for pill: Dictionary in RewardFace.of(C, family[0], id, rarity)["pills"]: said[pill["text"]] = pill["tone"]
	var k: float = ui.k
	var theme := UiF2.build_theme(k)
	for text: String in said.keys() + [""]:
		var card := RewardCard.make(k, {"name": "x", "effect": "x", "pills": [{"text": text, "tone": said[text]}] if text != "" else [], "key": "1"})
		card.theme = theme
		root.add_child(card)
		var rails := _named(card, "RewardRail")
		check(rails.size() == int(text != "") and _pills(card).size() == rails.size(), "a card has a pill, or no column for one, %s (\"%s\")" % [tag, text])
		for rail: Control in rails:
			check(rail.get_combined_minimum_size().x <= T3.px(RewardCard.RAIL, k), "\"%s\" fits its column %s (%d px)" % [text, tag, rail.get_combined_minimum_size().x])
		check(_named(card, "RewardGutter").size() == 1 and _right(_named(card, "keycap")[0]) <= _right(_named(card, "RewardGutter")[0]) + 1.0, "the digit keeps to its gutter %s (\"%s\")" % [tag, text])
		card.free()


func _check_columns(tag: String, count: int, tags: bool) -> void:
	await _frames(8)
	var cards := _with_meta(ui.modal_box, "reward_card")
	check(cards.size() == count, "%s: %d cards (%d)" % [tag, count, cards.size()])
	var pills := _pills(ui.modal_box)
	var digits := _named(ui.modal_box, "keycap")
	check(_same(_named(ui.modal_box, "RewardRail").map(func(c): return c.global_position.x)), "%s: the pills' columns start together" % tag)
	check(digits.size() == count and _same(digits.map(_right)), "%s: the digits line up" % tag)
	check(range(cards.size()).all(func(i): return _right(digits[i]) < _named(cards[i], "RewardMark")[0].global_position.x), "%s: the digits stand left of the marks" % tag)
	check(pills.size() >= count and _same(pills.map(_right)), "%s: the pills line up (%d)" % [tag, pills.size()])
	if tags:
		var badges := _named(ui.modal_box, "RewardTag")
		check(badges.size() == count and _same(badges.map(_right)), "%s: the rarity tags line up (%s)" % [tag, badges.map(_right)])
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
	var yard := await _open_yard("d_harvester", "broker")
	_check_guns(yard, "d_harvester on the Hull Broker " + tag)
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

func _admiral(fac: String) -> String:
	return C.ADMIRALS.keys().filter(func(a): return str(C.ADMIRALS[a].get("fac", "")) == fac)[0]


# A Sector II run whose first Hunter fled and comes back in Sector III, with another one hunting this sector.
func _hunted_run(fac: String, now: String, back: String) -> void:
	_new_run(fac, _admiral(fac))
	C.RUN["sector"] = 2
	C.RUN["hunterAssign"] = [back, now, back]
	C.RUN["hunters"] = {back: C.newHunter(back), now: C.newHunter(now)}
	C.RUN["hunters"][back].merge({"met": 1, "scars": 1}, true)
	C.RUN["hunter"] = C.RUN["hunters"][now]


func _lesson(back: String, adapt: String) -> Dictionary:
	return {"adapt": adapt, "adaptFac": back, "adaptWho": "The Pale Regent", "adaptLine": "", "adaptWhy": "lances"}


func _open_sector(gate: String, cond, region: String, lesson: Dictionary) -> void:
	C.RUN["map"].merge({"fac": gate, "cond": cond, "region": region}, true)
	C.modal_d = null
	C.mapScreen()
	C.show_modal("sector", {"fac": gate, "cond": C.sectorCond(), "region": region}.merged(lesson), [["closeModal", "", 1]])
	await _frames(4)


func _words(labels: Array) -> int:
	return labels.reduce(func(sum, l): return sum + l.text.split(" ", false).size(), 0)


func _labels(top: Node) -> Array:
	return top.find_children("*", "Label", true, false).filter(func(l): return l.is_visible_in_tree())


func _rows() -> Array:
	var rows := _with_meta(ui.modal_box, "briefing_tier")
	rows.sort_custom(func(a, b): return a.global_position.y < b.global_position.y)
	return rows


# A row's bar, its mark, its label or its words.
func _part(row: Control, i: int) -> Control:
	return [row.get_node("RowEdge"), row.get_node("RowMark"), _labels(row)[0], row.get_child(-1)][i]


# Every figure in a line, as the rules print it ("45%", "+3", "15").
func _figures(text: String) -> Array:
	return RegEx.create_from_string("[0-9]+").search_all(text).map(func(m): return m.get_string())


# The words on the briefing against the rules they stand for.
func _check_briefing_rules() -> void:
	var step := func(id: String) -> float: return float(C.TB["CMD_POW"][id][1])   # a flagship's Command is always the second step
	var fired := {"hunt": C.pct(step.call("hunt")), "surge": "+%d movement" % step.call("surge"), "barrage": C.pct(step.call("barrage")),
		"restore": C.pct(step.call("restore")), "iron": "hull damage halves" if step.call("iron") == 0.5 else "?"}
	for fac in C.TB["FAC_RULES"]:
		check(Briefing.GATE_SAYS.has(fac), "%s has its pills at the gate" % fac)
		if not Briefing.GATE_SAYS.has(fac): continue
		var says: Dictionary = Briefing.GATE_SAYS[fac]
		check(says["pills"].size() in [2, MAX_PILLS] and _pill_faults(says["pills"]) == [], "%s has two or three sound pills (%s)" % [fac, _pill_faults(says["pills"])])
		check(says["command"].split(" ").size() <= 10 and says["rule"].begins_with(C.TB["FAC_RULES"][fac]["n"] + ". ") and says["rule"].ends_with("."), "%s's hover names its rule, and its Command is 10 words or fewer" % fac)
		check(says["command"].contains(fired[C.TB["BOSS_CMD"][fac]["id"]]), "%s's flagship Command is the one it fires (%s)" % [fac, says["command"]])
		# What it has not got, by its own hulls and their guns.
		var fleet: Array = (C.FACTIONS[fac]["roster"] + [C.FACTIONS[fac]["boss"]]).map(func(h): return C.HULLS[h])
		var kinds := {}
		for hull: Dictionary in fleet:
			for w: Array in hull["w"]: kinds[C.TB["W"][w[0]]["k"]] = true
		var no := func(words: String) -> bool: return says["pills"].any(func(p): return p[1] == words)
		check(no.call("No shields") == fleet.all(func(h): return float(h["sh"]) == 0.0), "%s says No shields when no hull of its has one" % fac)
		check(not no.call("No lances") or not kinds.has("lance"), "%s says No lances, and no hull of its has one (%s)" % [fac, kinds.keys()])
		check(no.call("Rocket salvos") == str(C.TB["FAC_RULES"][fac]["d"]).contains("Rocket salvos") and no.call("Cannot Brace") == str(C.TB["FAC_RULES"][fac]["d"]).contains("cannot Brace"), "%s's pills are its rule's own" % fac)
	var gate_line := func(fac: String) -> String: return " ".join(Briefing.GATE_SAYS[fac]["pills"].map(func(p): return p[1])) + " " + Briefing.GATE_SAYS[fac]["rule"]
	check(gate_line.call("sunward").count(C.pct(C.TB["MOVE_RULES"]["sunward"]["rake"])) == 2, "the flank gun figure is MOVE_RULES' own")
	check(gate_line.call("eclipse").contains(C.pct(C.TB["LEGION_HP"]) + " hull") and gate_line.call("meridian").contains("within %d hexes" % C.TB["SYNC_R"]), "the restore and the formation figures are the rules' own")
	var solid := "Blocks movement and line of fire."
	for leg in Briefing.HAZARDS:
		var row: Dictionary = Briefing.HAZARDS[leg]
		var info: Dictionary = C.TB["TERRAIN_INFO"][row["terrain"]]
		var pills: Array = row["pills"].map(func(p): return p[1])
		check(_pill_faults(row["pills"]) == [] and row["rule"].ends_with("."), "%s has sound pills (%s)" % [leg, _pill_faults(row["pills"])])
		check(row["emblem"] == "" or GS.REGION_EMBLEMS.has(row["emblem"]), "%s has a drawn emblem or the warning sign" % leg)
		match leg:
			"storm": check(_figures(" ".join(pills)) == _figures(info["fx"]) and _figures(row["rule"]) == _figures(info["fx"]), "storm: the row's figures are the terrain's (%s)" % [_figures(info["fx"])])
			"belt": check(info["fx"].contains("1 extra movement") and info["hole_fx"] == solid and pills == ["Blocks fire", "+1 movement to cross"] and row["rule"].contains("1 extra movement") and row["rule"].contains("Solid asteroid masses block movement"),
				"belt: a loose asteroid is crossed for 1 extra movement, and a solid mass is not (%s)" % [pills])
			_: check(info["hole_fx"] == solid and pills == ["Blocks fire", "Blocks movement"], "%s: what the map starts with blocks fire and movement (%s)" % [leg, pills])
	check(Briefing.HAZARDS["graveyard"]["rule"] == "Map wrecks block fire and movement. Only ships destroyed in battle leave wrecks you can cross." and C.TB["TERRAIN_INFO"]["hulk"]["fx"].contains("can cross"),
		"the wreck hover tells a map wreck from one left by a battle")
	for cond in C.SECTOR_CONDS.values():
		check(RewardCard.Icons.has_glyph(Briefing.CONDITION_MARKS[cond["n"]]), "%s has a drawn mark" % cond["n"])
		for is_ch in [false, true]:
			var cells := Briefing.condition_pills(C, cond, is_ch)
			var row: Array = cells.map(func(p): return p[1])
			check(cells.size() in [2, MAX_PILLS] and _pill_faults(cells) == [], "%s has two or three sound pills (%s, %s)" % [cond["n"], row, _pill_faults(cells)])
			check(not cond.has("cred") or cells[-1] == ["salvage_pay", "+%s pay" % C.pct(cond["cred"]), &"money"], "%s says its pay in money's colour (%s)" % [cond["n"], row])
			check(not cond.has("price") or row.has("+%s %s prices" % [C.pct(float(cond["price"]) - 1.0), "cradle" if is_ch else "shop"]), "%s says its prices (%s)" % [cond["n"], row])
			check(not cond.has("repair") or row.has("-%s hull %s" % [C.pct(1.0 - float(cond["repair"])), "regrown" if is_ch else "repaired"]), "%s says its repairs (%s)" % [cond["n"], row])
			check(not cond.has("regen") or row.has("-%s shield recharge" % C.pct(1.0 - float(cond["regen"]))), "%s says its recharge (%s)" % [cond["n"], row])
			check(not cond.has("war") or row.has("Reinforcements on the route"), "%s says who else comes (%s)" % [cond["n"], row])
			if cond.get("terr") in ["neb", "debris"]:
				var fx := str(C.TB["TERRAIN_INFO"][cond["terr"]]["fx"])
				check(fx.begins_with("Ships inside are %s points harder" % _figures(fx)[0]) and row.any(func(t): return t.begins_with("-%s aim into " % _figures(fx)[0])) and Briefing.CONDITION_RULES[cond["n"]].contains("%s points harder to hit" % _figures(fx)[0]),
					"%s: the cover is the ship's inside it (%s)" % [cond["n"], row])
	check(Briefing.condition_pills(C, null, false) == [], "no condition has no pill")
	for adapt in C.HUNTER_ADAPT.keys() + C.HUNTER_ADAPT_FAC.values().map(func(f): return f["special"]["id"]):
		var rule := str(C.HUNTER_ADAPT[adapt]["d"] if C.HUNTER_ADAPT.has(adapt) else C.HUNTER_ADAPT_FAC.values().filter(func(f): return f["special"]["id"] == adapt)[0]["special"]["d"])
		var cell: Array = Briefing.LESSONS.get(adapt, ["", ""]) + [&"bad"]
		check(cell[1] != "" and _pill_faults([cell]) == [] and (_figures(cell[1]) == _figures(rule) or (_figures(cell[1]) == ["1"] and rule.to_lower().contains("one"))), "the lesson %s says its rule's figure (\"%s\", \"%s\")" % [adapt, cell[1], rule])
	_new_run()
	check(C.RUN["map"]["cols"].size() == Briefing.JUMPS, "a sector is %d jumps" % Briefing.JUMPS)
	for region in C.REGIONS:
		var legs: Array = range(Briefing.JUMPS).map(func(col): return C.regionMap(region, col, Briefing.JUMPS))
		var hazard := Briefing.route_hazard(C, region)
		check(legs.all(func(leg): return legs.count(leg) <= legs.count(hazard["leg"])) and hazard["detail"].contains("on %d of 7 jumps" % legs.count(hazard["leg"])),
			"%s: the hazard is the commonest battlefield, counted in jumps (%s)" % [region, hazard["detail"]])
	_check_fold_belt()
	var gate: Dictionary = C.RUN["map"]["cols"][-1][0]
	check(Briefing.gate_field(C, C.RUN["map"]["region"]).contains(C.MAP_NAME[gate["map"]]), "the gate's battlefield is the flagship stop's own (%s)" % gate["map"])


# A fleet with fold drives crosses loose asteroids for nothing, so its own belt row says so.
func _check_fold_belt() -> void:
	var belt: String = C.REGIONS.keys().filter(func(r): return Briefing.route_hazard(C, r)["leg"] == "belt")[0]
	for fac: String in C.RUN_FACTIONS:
		_new_run(fac, _admiral(fac))
		var free: bool = float(C.TB["MOVE_RULES"][fac].get("over", 1)) == 0.0
		var hazard := Briefing.route_hazard(C, belt)
		check(hazard["pills"][1][1] == ("Free to cross" if free else "+1 movement to cross") and hazard["detail"].contains("no extra cost") == free, "%s in %s: %s" % [fac, belt, hazard["pills"]])
	_new_run()


# What is wrong with a row's pills as written, each [mark, words, tone].
func _pill_faults(cells: Array) -> Array:
	return cells.filter(func(p): return (p[0] != "" and not RewardCard.Icons.has_glyph(p[0])) or not (p[2] == &"threat" or T3.PILL_TONES.has(p[2])) \
		or p[1].ends_with(".") or Array(p[1].split(" ")).filter(func(w): return _figures(w).is_empty()).size() > MAX_LABEL)


# What each Hunter row says in each state of a run, and that asking never changes the run (RULEBOOK 9.9).
func _check_hunter_rows() -> void:
	_hunted_run("sunward", "hullbreakers", "eclipse")
	var lesson := _lesson("eclipse", "shields")
	var learned: String = C.hunterAdaptName("shields", "eclipse")
	var met := Briefing.route_hunter(C)
	var says := func(row: Dictionary) -> Array: return row["pills"].map(func(p): return p[1])
	check(met["name"] == C.FACTIONS["hullbreakers"]["n"] and says.call(met) == ["1 fight this sector", "On the route"], "this sector's Hunter meets you on the route (%s)" % met)
	check(met["detail"] == C.hunterFull(C.hunterRead()) + ". You fight one Hunter in every sector, before the repair dock.", "before the first battle the hover leaves the clock out (%s)" % met["detail"])
	var next := Briefing.next_hunter(C, lesson)
	check(next["label"] == "Next Hunter" and says.call(next) == ["Back in Sector III", "+20% shields"] and next["detail"].contains(learned), "the next Hunter's row says which sector, and what it learned (%s)" % next)
	C.RUN["hunters"].erase("hullbreakers"); C.RUN["hunter"] = null
	var unbuilt := var_to_str(C.RUN)
	check(Briefing.route_hunter(C).is_empty() and var_to_str(C.RUN) == unbuilt, "a Hunter nobody has built yet gets no row, and the briefing builds none")
	_hunted_run("sunward", "hullbreakers", "eclipse")
	var before := var_to_str(C.RUN)
	Briefing.conditions_strip(ui, "eclipse", C.FACTIONS["eclipse"], null, false, false, "deep", Briefing.next_hunter(C, lesson), Briefing.route_hunter(C)).free()
	check(var_to_str(C.RUN) == before, "drawing the rows leaves the run as it was")
	C.RUN["stats"]["battles"] = 1.0
	check(Briefing.route_hunter(C)["detail"] == met["detail"] + " Winning fills the Hunter clock and can bring it sooner.", "after a battle the hover teaches the clock")
	C.RUN["hunters"]["hullbreakers"]["dead"] = true
	met = Briefing.route_hunter(C)
	check(says.call(met) == ["No Hunter this sector"] and met["detail"] == "", "a dead Hunter says so, with nothing to explain")
	_hunted_run("sunward", "hullbreakers", "eclipse")
	C.RUN["sector"] = 3
	C.RUN["hunters"]["eclipse"]["revived"] = true
	met = Briefing.route_hunter(C)
	check(says.call(met) == ["1 fight this sector", "At the gate"] and met["detail"].ends_with("came back and waits beside the flagship."), "a revived Hunter waits at the last gate (%s)" % met)
	C.RUN.merge({"sector": 2, "hunterAssign": ["eclipse", null, null]}, true)   # an old save: one Hunter, carried forward
	var kept := Briefing.next_hunter(C, lesson)
	check(kept["label"] == "Hunter" and kept["now"] and says.call(kept) == ["Adapted this sector", "+20% shields"] and kept["detail"].contains(learned), "a Hunter who already holds this sector is not the next one (%s)" % kept)


# What is wrong with the open briefing at this size, in words. tiers is the rows it should have, quote what is spoken.
func _briefing_faults(tiers: Array, quote: String) -> Array:
	var out := []
	var box: Control = ui.modal_box.find_child("CampaignDialog", true, false)
	var frame := box.get_global_rect()
	var pad := box.get_theme_stylebox("panel")
	var inner := frame.grow_individual(-pad.get_margin(SIDE_LEFT), -pad.get_margin(SIDE_TOP), -pad.get_margin(SIDE_RIGHT), -pad.get_margin(SIDE_BOTTOM)).grow(1.0)
	var bar: ScrollBar = ui._modal_scroll.get_v_scroll_bar()
	if not Rect2(Vector2.ZERO, Vector2(root.size)).encloses(frame): out.append("window: the dialog leaves it %s" % frame)
	if bar.max_value > bar.page + 1.0: out.append("scroll: %d px in %d" % [bar.max_value, bar.page])
	var labels := _labels(box)
	for l: Label in labels:
		if not inner.encloses(l.get_global_rect()): out.append("outside: \"%s\" %s in %s" % [l.text, l.get_global_rect(), inner])
		if l.get_combined_minimum_size().y > l.size.y + 1.0 or l.get_visible_line_count() < l.get_line_count(): out.append("clipped: \"%s\"" % l.text)
		if l.get_theme_font_size("font_size") < UiScale.px(UiScale.MIN_TEXT, ui.k): out.append("small: \"%s\"" % l.text)
	var rows := _rows()
	var pills := _pills(box).filter(func(p): return p.is_visible_in_tree())
	for p: Control in pills:
		if not _pills(p).is_empty(): out.append("pill: one holds another")
		if not inner.encloses(p.get_global_rect()): out.append("outside: the pill %s" % _pill_says(p))
	if labels.any(func(l): return l.text.contains("\u00b7")) or not labels.any(func(l): return l.text == "SECTOR %s OF III" % C.roman(C.RUN["sector"])): out.append("kicker: %s" % labels[0].text)
	var drawn: Array = labels.filter(func(l): return not pills.any(func(p): return p.is_ancestor_of(l))) + pills + rows.map(func(r): return _part(r, 1)) + _with_meta(box, "dossier_footer_btn")
	for called in ["GateCrest", "GateFlagship", "AdmiralFace"]: drawn.append_array(_named(box, called))
	for i in drawn.size():
		for j in range(i + 1, drawn.size()):
			if drawn[i].get_global_rect().grow(-1.0).intersects(drawn[j].get_global_rect().grow(-1.0)) and not drawn[i].is_ancestor_of(drawn[j]):
				out.append("overlap: %s and %s" % [_called(drawn[i]), _called(drawn[j])])
	if rows.map(func(r): return r.get_meta("briefing_tier", 0)) != tiers: out.append("tiers: %s" % [rows.map(func(r): return r.get_meta("briefing_tier", 0))])
	if not rows[0].has_meta("briefing_objective"): out.append("tiers: the objective is not first")
	if not _same(rows.map(func(r): return _part(r, 1).get_global_rect().get_center().x)): out.append("columns: the marks")
	for c in [0, 2, 3]:
		if not _same(rows.map(func(r): return _part(r, c).global_position.x)): out.append("columns: %s" % ["the bars", "", "the labels", "the words"][c])
	var sizes := {1: [], 2: []}
	var hunters := []
	for row in rows:
		var said := _labels(row)
		var tier: int = row.get_meta("briefing_tier", 0)
		var hunter: bool = row.has_meta("route_hunter") or row.has_meta("hunter_strip")
		sizes[tier].append(said[1].get_theme_font_size("font_size"))
		if hunter: hunters.append_array(said)
		if hunter != _red(said[0]): out.append("red: %s" % said[0].text)
		var facts := pills.filter(func(p): return row.is_ancestor_of(p))
		if not row.has_meta("briefing_objective") and (not facts.size() in range(1, MAX_PILLS + 1) or not _same(facts.map(func(p): return p.global_position.y)) or said.any(func(l): return l.get_line_count() != 1)):
			out.append("one line: %s" % [said.map(func(l): return l.text)])
		if not row.has_meta("briefing_objective") and absf(said[0].get_global_rect().get_center().y - (facts[0] if tier == 2 else said[1]).get_global_rect().get_center().y) > 1.5: out.append("level: %s and its words" % said[0].text)
		var edge: Color = _part(row, 0).color
		if edge != (T3.colour(&"hunter") if row.has_meta("route_hunter") else (ui._fac_bar_col(C.RUN["map"]["fac"]) if row.has_meta("gate_fleet") else Color.TRANSPARENT)): out.append("edge: %s" % said[0].text)
		if tier == 2 and _words(said) > CAPS["row"]: out.append("words: %d in %s" % [_words(said), said[0].text])
	if labels.any(func(l): return _red(l) and not hunters.has(l)): out.append("red: a label that is not the Hunter's")
	if hunters.any(func(l): return RegEx.create_from_string("(?i)\\b(he|she|his|her|him)\\b|adapted to you").search(l.text) != null): out.append("words: a Hunter is not a he or a she")
	if sizes[1].min() <= sizes[2].max(): out.append("tiers: the first does not read larger (%s)" % sizes)
	var spoken := _labels(_with_meta(box, "comms_box")[0])
	if " ".join(spoken.slice(1).map(func(l): return l.text)) != quote: out.append("quote: not whole")
	if spoken.slice(1).reduce(func(sum, l): return sum + l.get_line_count(), 0) > QUOTE_LINES: out.append("quote: past %d lines" % QUOTE_LINES)
	var count := {"tier 1": _words(rows.filter(func(r): return r.get_meta("briefing_tier", 0) == 1).reduce(func(all, r): return all + _labels(r), [])),
		"orders": _words(labels) - _words(spoken), "dialog": _words(labels)}
	for part in count:
		most[part] = maxi(most.get(part, 0), count[part])
		if count[part] > CAPS[part]: out.append("words: %d in the %s, over %d" % [count[part], part, CAPS[part]])
	return out


var most := {}   # the wordiest briefing seen, for the log


func _called(c: Control) -> String:
	return _pill_says(c) if c.has_meta("t3_e3_pill") else str(c.get("text") if c.get("text") != null else c.name)


func _red(l: Label) -> bool:
	return l.get_theme_color("font_color").is_equal_approx(T3.colour(&"hunter"))


func _spoken() -> String:
	return ui._parse_comms_quote(story.sector_line(C.RUN))[1]


# Each fault set by hand in a good briefing must be reported under its own name.
func _check_planted_faults() -> void:
	var tiers := [1, 1, 1, 2, 2, 2, 2]
	var plants := {
		"": func(_rows0): pass,
		"scroll": func(rows): rows[0].get_parent().add_child(_block(Vector2(10, 2000))),
		"outside": func(rows): _loose_label(rows[0], ui.modal_box.find_child("CampaignDialog", true, false).get_global_rect().position - Vector2(60, 0)),
		"overlap": func(rows): _loose_label(rows[0], _labels(rows[1])[1].global_position),
		"small": func(rows): _labels(rows[3])[1].add_theme_font_size_override("font_size", 16),
		"tiers": func(rows): rows[2].hide(),
		"columns": func(rows): rows[4].add_child(_block(Vector2(8, 1))); rows[4].move_child(rows[4].get_child(-1), 0),
		"red": func(rows): _labels(rows[1])[0].add_theme_color_override("font_color", T3.colour(&"hunter")),
		"one line": func(rows): _labels(rows[5])[1].text += " This hazard goes on past the end of its one line and wraps.",
		"words": func(rows): _labels(rows[4])[1].text = "a b c d e f g h i j k l m n",
		"pill": func(_rows0): _pills(ui.modal_box)[0].get_child(0).add_child(RewardCard.pill("+1 more", &"good", ui.k)),
		"edge": func(rows): _part(rows[2], 0).color = Color.TRANSPARENT,
		"level": func(rows): _labels(rows[4])[0].custom_minimum_size.y += 12,
		"kicker": func(_rows0): _labels(ui.modal_box)[0].text = "SECTOR II OF III \u00b7 JUMP COMPLETE",
		"quote": func(_rows0): _labels(_with_meta(ui.modal_box, "comms_box")[0])[1].text = "Cut short",
	}
	for fault: String in plants:
		_hunted_run("sunward", "hullbreakers", "eclipse")
		await _open_sector("eclipse", "scarce", "frontier", _lesson("eclipse", "shields"))
		plants[fault].call(_rows())
		await _frames(4)
		var found := _briefing_faults(tiers, _spoken())
		if fault == "": check(found.is_empty(), "the briefing the faults are planted in is sound (%s)" % [found])
		else: check(found.any(func(f): return f.begins_with(fault)), "a planted fault is caught: %s (%s)" % [fault, found])


func _block(size: Vector2) -> Control:
	var c := Control.new()
	c.custom_minimum_size = size
	return c


func _loose_label(host: Control, at: Vector2) -> void:
	var l := Label.new()
	l.text = "Loose"
	l.top_level = true
	host.add_child(l)
	l.add_theme_font_size_override("font_size", 20)
	l.global_position = at


# Six Sector II briefings a size: every gate faction, condition (and none) and region, a new mix each time, then the opening
# one of a new run.
func _check_briefing(tag: String, turn: int) -> void:
	var facs: Array = C.RUN_FACTIONS
	var conds: Array = C.SECTOR_CONDS.keys() + [null]
	var regions: Array = C.REGIONS.keys()
	for i in facs.size():
		var back: String = facs[(i + 3) % 6]
		_hunted_run(facs[i], facs[(i + 2) % 6], back)
		var cond = conds[(i + turn) % conds.size()]
		var region: String = regions[(i + turn) % regions.size()]
		await _open_sector(facs[(i + 1) % 6], cond, region, _lesson(back, C.HUNTER_ADAPT.keys()[(i + turn) % C.HUNTER_ADAPT.size()]))
		var found := _briefing_faults([1, 1, 1, 2, 2, 2] + ([2] if cond != null else []), _spoken())
		check(found.is_empty(), "%s, %s in %s %s: %s" % [facs[i], cond, region, tag, found])
		check(_with_meta(ui.modal_box, "sector_condition").size() == int(cond != null), "%s, %s: a sector with no condition has no row for one %s" % [facs[i], cond, tag])
	# Every admiral line a run can put there, measured in the same label, and every row of pills in the row's own room.
	var line: Label = _labels(_with_meta(ui.modal_box, "comms_box")[0])[1]
	var room: float = _part(_rows()[-1], 3).size.x
	var long := _quotes().filter(func(said): line.text = said; return line.get_line_count() > QUOTE_LINES)
	check(long.is_empty(), "every admiral line fits %d lines %s (%s)" % [QUOTE_LINES, tag, long])
	for cells: Array in _every_row():
		var flow := Briefing._pills(cells, ui.k)
		ui.modal_box.add_child(flow)
		var need: float = flow.get_children().reduce(func(sum, p): return sum + p.get_combined_minimum_size().x, 0.0) + T3.px(8, ui.k) * (cells.size() - 1)
		flow.free()
		check(need <= room, "%s stand on one line %s (%d px in %d)" % [cells.map(func(p): return p[1]), tag, need, room])
	var fac: String = facs[turn % 6]
	_new_run(fac, _admiral(fac))
	C.introModal()
	await _frames(4)
	var found := _briefing_faults([1, 1, 1, 2] + ([2] if C.sectorCond() is Dictionary else []), _spoken())
	check(found.is_empty(), "%s's first briefing %s: %s" % [fac, tag, found])


# Every row of pills the briefing can draw.
func _every_row() -> Array:
	var out: Array = Briefing.GATE_SAYS.values().map(func(g): return g["pills"]) + Briefing.HAZARDS.values().map(func(h): return h["pills"]) + [Briefing.FOLD_BELT["pills"]]
	for cond in C.SECTOR_CONDS.values():
		for is_ch in [false, true]: out.append(Briefing.condition_pills(C, cond, is_ch))
	for lesson: Array in Briefing.LESSONS.values():
		for back in ["Back in Sector III", "Adapted this sector"]: out.append([["next", back, &"threat"], lesson + [&"bad"]])
	return out


# Every line an admiral can open a sector with.
func _quotes() -> Array:
	var out := {}
	for admiral in C.ADMIRALS:
		for gate in C.RUN_FACTIONS + [""]:   # no gate faction falls back to the condition, then to the admiral's own lines
			for cond in C.SECTOR_CONDS.keys() + [null]:
				for sector in [1, 2, 3]:
					var said := story.sector_line({"admiral": admiral, "fac": C.ADMIRALS[admiral]["fac"], "sector": sector, "map": {"fac": gate, "cond": cond}})
					out[ui._parse_comms_quote(said)[1]] = true
	return out.keys()
