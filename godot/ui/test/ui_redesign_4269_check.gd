extends SceneTree
## Issue 4269 (Refs 4255, Playtest 7; Ryan's picks U1A, U2A, U3A, U4A and Pick 2A): the five redesigned surfaces, headless,
## each at 1920x1080 and 2560x1440, at Normal (1.0) and Larger (1.3).
##   1. Sector briefing: the objective leads, the intel rows share one label column, the lore waits in the Enemy dossier.
##   2. Salvage and Lineage: every refit effect (17) and every Lineage skill (288) shows whole, with no ellipsis.
##   3. Recovered refits: the orders sit in two columns on every row and their number keys run 1 to N down the screen, with
##      no number skipped where a refit cannot go on the picked ship.
##   4. Hull Broker: one column of whole rows, then the read-only FACTION CATALOG. The catalog and the shelf together name
##      every hull a yard of that faction can stock, an unreleased hull never shows, and reading it leaves the random stream
##      alone. The 3D map hides behind the shipyard and comes back after it.
##   5. Battle: the pinned enemy card sits between the two corner decks on their shared baseline with no leader wire, the
##      commit is Title Case with one small quiet Enter cap, Undo shows once, and no objective row is ever cut (also 1.15).
## Round 2 on PR 4295 adds four regressions:
##   - a window too narrow for the card between the decks: the card stands clear of both decks, the fleet rail, the Log and
##     the strips on the deck, and its outcomes keep apart with four-digit figures;
##   - an Eclipse mind-stamp's Rebuild reads on the bench as a hull offer does, at its own price, and matches what it wakes;
##   - a cleared bench keeps no hover list from the last offer;
##   - a victory with no wreck keeps its ship report behind Full battle report, as one with wrecks does (issue 4346: with
##     no ship report there is no link, and nothing is said about protocols that did not fire).
## Every surface: words at 17 design px or more, none clipped, none over another, no em or en dash.
## Run: godot --headless --path godot --script res://ui/test/ui_redesign_4269_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Story := preload("res://story/story.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")
const Yard := preload("res://ui/campaign/shipyard.gd")
const FactionCatalog := preload("res://ui/campaign/faction_catalog.gd")
const RewardFace := preload("res://ui/campaign/reward_face.gd")
const PreviewOp := preload("res://campaign/preview_op.gd")
const HullAvailability := preload("res://rules/hull_availability.gd")
const HUD := preload("res://ui/battle/hud.gd")
const Ledger := preload("res://ui/battle/ledger.gd")
const TargetCard := preload("res://ui/battle/target_card.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const Deck := preload("res://ui/battle/test/deck_fleet_check.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const SIZES := [Vector2i(1920, 1080), Vector2i(2560, 1440)]
const SCALES := [1.0, 1.3]
# Windows with no room, or barely any, between the two corner decks.
const NARROW := [[Vector2i(1280, 1024), 1.3], [Vector2i(1280, 1024), 1.0], [Vector2i(1440, 900), 1.3], [Vector2i(1024, 768), 1.3]]
const SLIVER := Vector2i(800, 1000)   # at Larger, no room beside the right deck either: the card goes over both
const NO_PROTOCOL := "No protocol triggered"
const REFITS := 17
const SKILLS := 288
const UNRELEASED := "test_unreleased"   # a test-only hull (_hold_back_a_hull)
# Every sentence battle.gd _objective() can say (its figures filled in), and the rows the turn block draws for it.
const OBJECTIVES := {
	"Objective: hold the relay unopposed 1/3 (them 0/3), or break their fleet": ["Hold the relay unopposed 1/3", "Them 0/3", "Or break their fleet"],
	"Objective: hold the station through round 6 (round 2/6, integrity 240/240)": ["Hold the station through round 6", "Round 2/6 · integrity 240/240"],
	"Objective: destroy 3 of 5 transports before they escape (1/3)": ["Destroy 3 of 5 transports before they escape", "Progress 1/3"],
	"Objective: get 3 ships off the east edge (1/3), or break their fleet": ["Get 3 ships off the east edge", "Progress 1/3", "Or break their fleet"],
	"Objective: catch the flagship before it jumps (round 2/6)": ["Catch the flagship before it jumps", "Round 2/6"],
	"Objective: destroy the flagship Resolve of the Shattered Reliquary": ["Destroy the flagship Resolve of the Shattered Reliquary"],
	"Objective: destroy the boss Grand Admiral Seraphine Voss-Haldane": ["Destroy the boss Grand Admiral Seraphine Voss-Haldane"],
	"Break fleet · 120 CP now · 42 CP or less": ["Break fleet", "120 CP now · 42 CP or less"],
	"Objective: break their fleet": ["Break their fleet"],
}

var C: Campaign
var ui: CampaignUI
var checks := 0
var fails := 0


func _init() -> void:
	Guard.arm(self, "ui_redesign_4269_check", 900.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		print("FAIL: " + what)


func _frames(n := 4) -> void:
	for _i in n:
		await process_frame


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	C = Campaign.new()
	var err: String = C.load_tables()
	if err != "":
		printerr("FAIL: " + err)
		quit(1)
		return
	_hold_back_a_hull()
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
	for size: Vector2i in SIZES:
		for scale: float in SCALES:
			var tag := "%dx%d at %.1f" % [size.x, size.y, scale]
			await _resize(size, scale)
			await _check_briefing(tag)
			await _check_salvage(tag)
			await _check_empty_victory(tag)
			await _check_lineage(tag)
			await _check_refits(tag)
			await _check_broker(tag)
			await _check_mind_stamps(tag)
	await _resize(SIZES[0], 1.0)
	_check_catalog()
	await _check_map_behind_yard()
	ui.queue_free()
	story.queue_free()
	await _frames()
	for size: Vector2i in SIZES:
		for scale: float in [1.0, 1.15, 1.3]:
			await _check_battle(size, scale, "%dx%d at %.2f" % [size.x, size.y, scale])
	for window: Array in NARROW + [[SLIVER, 1.3]]:
		await _check_narrow(window[0], window[1], "%dx%d at %.2f" % [window[0].x, window[0].y, window[1]])
	UiScale.set_player(1.0)
	StaticCaches.clear_all()
	print("%s: UI redesign 4269: %d of %d checks failed" % ["PASS" if fails == 0 else "FAIL", fails, checks])
	quit(1 if fails > 0 else 0)


# Every real hull is out, so the release gate is tested on a hull of our own: marked unreleased, in every faction's roster,
# loaded the way campaign.gd load_tables does it.
func _hold_back_a_hull() -> void:
	var held: Dictionary = C.HULLS["warden"].duplicate(true)
	held.merge({"n": "Held-back hull", "unreleased": true}, true)
	C.HULLS[UNRELEASED] = held
	for fac: String in C.RUN_FACTIONS:
		C.TB.FACTIONS[fac]["roster"].append(UNRELEASED)
	C.FACTIONS = HullAvailability.live_factions(C.TB.FACTIONS, C.HULLS)


func _resize(size: Vector2i, scale: float) -> void:
	root.size = size
	UiScale.set_player(scale)
	ui._rescale()
	await _frames()


func _new_run(admiral := "vex", fac := "sunward") -> void:
	C.META = C.defaultMeta()
	C.META["admirals"][admiral] = true
	C.META["opts"]["playtestAll"] = false
	C.seed_rng(4269)
	C.newRun(admiral, fac)
	C.modal_d = null


# ---------------------------------------------------------------- shared reading of a screen

func _dialog() -> Control:
	for n in ui.modal_box.find_children("CampaignDialog*", "", true, false):
		if not n.is_queued_for_deletion() and n.is_visible_in_tree():
			return n
	return null


func _with_meta(node: Node, key: String) -> Array:
	return node.find_children("*", "", true, false).filter(func(n): return n.has_meta(key) and not n.is_queued_for_deletion())


# The part of a control a player can see: its rect, cut by every scroll view above it.
func _seen(c: Control, top: Node) -> Rect2:
	var r := c.get_global_rect()
	var p := c.get_parent()
	while p != null and p != top.get_parent():
		if p is ScrollContainer:
			r = r.intersection(p.get_global_rect())
		p = p.get_parent()
	return r


func _whole_label(l: Label) -> bool:
	if l.autowrap_mode != TextServer.AUTOWRAP_OFF:
		return l.get_visible_line_count() == l.get_line_count() and l.get_combined_minimum_size().y <= l.size.y + 1.0
	var px := l.get_theme_font_size("font_size")
	return Array(l.text.split("\n")).all(func(line): return l.get_theme_font("font").get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x <= l.size.x + 1.0)


# Every word on a surface: 17 design px or more, whole, inside its panel, clear of every other word, and no dash.
func _audit(top: Control, tag: String) -> void:
	var floor_px: int = ui.px(17)
	var bounds := top.get_global_rect().grow(1.0)
	var rects: Array[Rect2] = []
	var names := PackedStringArray()
	for n in top.find_children("*", "Control", true, false):
		if not n.is_visible_in_tree() or n.is_queued_for_deletion() or not (n is Label or n is RichTextLabel or n is Button):
			continue
		var text: String = n.get_parsed_text() if n is RichTextLabel else n.text
		for words: String in [text, n.tooltip_text]:
			check(not words.contains("\u2014") and not words.contains("\u2013"), "%s: no em or en dash in \"%s\"" % [tag, words.left(60)])
		if text.strip_edges() == "":
			continue
		var said := text.left(40).replace("\n", " ")
		var px: int = n.get_theme_font_size("normal_font_size" if n is RichTextLabel else "font_size")
		check(px >= floor_px, "%s: 17 design px or more for \"%s\" (%d of %d)" % [tag, said, px, floor_px])
		var r: Rect2 = n.get_global_rect()
		check(r.position.x >= bounds.position.x and r.end.x <= bounds.end.x, "%s: \"%s\" stays inside its panel" % [tag, said])
		if n is Button:
			var least: Vector2 = n.get_combined_minimum_size()
			check(least.x <= n.size.x + 1.0 and least.y <= n.size.y + 1.0, "%s: the button \"%s\" is whole" % [tag, said])
			continue   # its key cap is a label inside it
		check(_whole_label(n) if n is Label else n.get_content_height() <= n.size.y + 1.0, "%s: \"%s\" is whole" % [tag, said])
		var seen := _seen(n, top).grow(-1.0)
		if seen.size.x > 0.0 and seen.size.y > 0.0:
			rects.append(seen)
			names.append(said)
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			if rects[i].intersects(rects[j]):
				check(false, "%s: \"%s\" and \"%s\" do not overlap" % [tag, names[i], names[j]])


func _check_dialog(tag: String) -> void:
	var box := _dialog()
	check(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(box.get_global_rect()), "%s: the dialog fits the window (%s)" % [tag, box.get_global_rect()])
	_audit(box, tag)


func _on_button(n: Node) -> bool:
	while n != null and not n is BaseButton:
		n = n.get_parent()
	return n != null


# The drawn panels in a dialog that are no order's key cap, no pill of the kit's and not the gate flagship's picture.
func _boxed(box: Control) -> Array:
	return box.find_children("*", "PanelContainer", true, false).filter(func(p):
		return p.is_visible_in_tree() and not p.get_theme_stylebox("panel") is StyleBoxEmpty and not _on_button(p) and not p.has_meta("t3_e3_pill") and p.name != "GateFlagship")


# ---------------------------------------------------------------- 1: the sector briefing

func _check_briefing(tag: String) -> void:
	_new_run()
	C.RUN["map"]["cond"] = "scarce"
	for kind: String in ["intro", "sector"]:
		var at := "%s, %s briefing" % [tag, kind]
		C.modal_d = null
		if kind == "intro":
			C.introModal()
		else:
			C.RUN["sector"] = 2
			C.mapScreen()
			C.show_modal("sector", {"fac": C.RUN["map"]["fac"], "cond": C.sectorCond(), "region": C.RUN["map"].get("region"), "adapt": null,
				"adaptFac": null, "adaptWho": "", "adaptLine": "", "adaptWhy": ""}, [["closeModal", "", 1]])
		await _frames(6)
		_check_dialog(at)
		var box := _dialog()
		var goal := _with_meta(box, "briefing_objective")
		var intel := _with_meta(box, "conditions_strip")
		check(goal.size() == 1 and intel.size() == 1, at + ": one objective row and one block of intel rows")
		if goal.size() != 1 or intel.size() != 1:
			continue
		var goal_words: Array = goal[0].find_children("*", "Label", true, false).map(func(l): return l.text)
		check(goal_words[0] == "OBJECTIVE" and str(goal_words[1]).begins_with("Destroy the ") and str(goal_words[1]).ends_with("."),
			"%s: the objective names what to destroy (%s)" % [at, str(goal_words)])
		check(goal[0].get_global_rect().end.y <= intel[0].get_global_rect().position.y, at + ": the objective stands over the intel rows")
		check(_with_meta(box, "comms_box").all(func(q): return q.get_global_rect().position.y >= intel[0].get_global_rect().end.y),
			at + ": the orders come before anyone speaks")
		var labels := _with_meta(box, "intel_label").filter(func(l): return l.is_visible_in_tree())
		check(labels.size() >= 4 and labels.all(func(l): return absf(l.global_position.x - labels[0].global_position.x) <= 1.0),
			"%s: %d rows on one label column" % [at, labels.size()])
		var lore := _with_meta(box, "story_block")
		var toggle := _with_meta(box, "dossier_footer_btn")
		check(lore.size() == 1 and toggle.size() == 1 and not lore[0].is_visible_in_tree(), at + ": the lore is folded away at first")
		var bar: ScrollBar = ui._modal_scroll.get_v_scroll_bar()
		check(bar.max_value <= bar.page + 1.0, at + ": the briefing reads without scrolling")
		# A drawn panel inside the frame, other than the key cap on an order (hover-only details are hidden until asked for)
		# and the gate flagship's picture (issue 4299).
		# The kit's framed pills are the briefing's facts (RULEBOOK 9.20), so they are not boxes, but none may hold another.
		var boxed := _boxed(box)
		check(boxed.is_empty(), "%s: one frame, no box in a box (%s)" % [at, str(boxed.map(func(p): return str(box.get_path_to(p))))])
		var pills := _with_meta(box, "t3_e3_pill").filter(func(p): return p.is_visible_in_tree())
		check(pills.size() >= 6 and pills.all(func(p): return _with_meta(p, "t3_e3_pill").is_empty()), "%s: the facts stand in %d pills, and none holds a pill" % [at, pills.size()])
		for host: Control in [intel[0], pills[0]]:   # the rule can still fail: a framed box among the rows, and one inside a pill
			var planted := PanelContainer.new()
			T3.recess(planted, ui.k)
			host.add_child(planted)
			check(_boxed(box) == [planted], "%s: a box planted in %s is caught" % [at, host.name])
			planted.free()
		var go := _with_meta(box, "go_text")
		check(go.size() == 1 and go[0].get_meta("go_text", "") == "Plot a Course" and go[0].is_visible_in_tree(), at + ": one go order, Plot a Course")
		if lore.size() == 1 and toggle.size() == 1:
			toggle[0].pressed.emit()
			await _frames()
			check(lore[0].is_visible_in_tree(), at + ": the Enemy dossier opens the lore")
			_check_dialog(at + " with the dossier")
	C.close_modal()


# ---------------------------------------------------------------- 2: salvage and Lineage in full

func _check_salvage(tag: String) -> void:
	_new_run()
	C.mapScreen()
	var node: Dictionary = C.RUN["map"]["cols"][0][0]
	node["rw"] = {"k": "cred"}
	C.RUN["pos"] = node["id"]
	C.RUN["curNode"] = node["id"]
	C.rewardFlow({"cfg": {"kind": "battle", "node": node["id"]}, "kills": 2, "rounds": 4, "lost": [], "xp": [],
		"wrecks": [{"name": "Cinder Tooth", "tpl": "c_reaver", "fac": "hullbreakers", "cp": 2, "cause": "blast", "wk": ["battery"]},
			{"name": "Rust Prayer", "tpl": "c_raider", "fac": "hullbreakers", "cp": 1, "cause": "blast", "wk": ["battery"]}]})
	await _frames()
	check(C.MODULES.size() == REFITS, "%s: the game has %d refits (%d)" % [tag, REFITS, C.MODULES.size()])
	var whole := 0
	for module: String in C.MODULES:
		C.W["wrecks"][0]["yield"]["mod"] = module
		C.victoryCard()
		await _frames(3)
		var ledger = _dialog().find_child("WreckLedger", true, false)
		ledger.choose("mod")
		await _frames(3)
		var effect: RichTextLabel = ledger.consequence.find_child("RefitEffect", true, false)
		var full: bool = effect != null and effect.is_visible_in_tree() and _plain(effect) == str(C.MODULES[module]["d"]) \
			and effect.get_content_height() <= effect.size.y + 1.0 and effect.visible_ratio == 1.0
		check(full, "%s: the salvage card shows the whole effect of %s" % [tag, module])
		whole += int(full)
		if module == C.MODULES.keys()[0]:
			_check_dialog(tag + ", salvage")
			for kind: String in ["cred", "tow"]:
				if ledger.choose(kind):
					await _frames(3)
					_check_dialog("%s, salvage %s" % [tag, kind])
	check(whole == REFITS, "%s: %d of %d salvage effects are whole" % [tag, whole, REFITS])
	C.close_modal()


# A victory with nothing to pick: its pay, one MVP line, and the rest behind the same link a victory with wrecks has.
func _check_empty_victory(tag: String) -> void:
	for fought: bool in [true, false]:
		var at := "%s, victory with no wreck%s" % [tag, "" if fought else " and no ship report"]
		_new_run()
		C.mapScreen()
		var node: Dictionary = C.RUN["map"]["cols"][0][0]
		node["rw"] = {"k": "cred"}
		C.RUN["pos"] = node["id"]
		C.RUN["curNode"] = node["id"]
		C.RUN["boons"] = [{"id": "a_aim", "r": 0}]
		var summary := {"cfg": {"kind": "battle", "node": node["id"], "winCred": 80}, "kills": 2, "rounds": 4, "lost": [], "xp": [], "wrecks": []}
		if fought:
			var ship: Dictionary = C.RUN["fleet"][0]
			summary["ship_rollups"] = {"p0": {"side": "player", "ship_uid": ship["uid"], "ship_name": ship["name"], "captain": ship["cap"], "kills": 2,
				"damage_dealt": 120.0, "damage_taken": 30.0, "lost": false, "hull_remaining": 50.0, "captain_xp": 3}}
			summary["lost_ship_records"] = []
			C.RUN["last_battle_report"] = {"ship_rollups": summary["ship_rollups"], "lost_ship_records": []}
		C.rewardFlow(summary)
		await _frames()
		check(C.modal_d["kind"] == "victory" and C.modal_d["data"]["wrecks"].is_empty(), at + ": the fixture has no wreck")
		_check_dialog(at)
		var box := _dialog()
		var details := box.find_child("BattleReportDetails", true, false) as Control
		var links := _with_meta(box, "disclosure").filter(func(b): return b.get_meta("disclosure", "") == "Full battle report")
		check(box.find_child("VictoryTally", true, false).is_visible_in_tree(), at + ": the pay is on the card")
		check(links.size() == int(fought) and (details != null) == fought and (details == null or not details.visible),
			at + (": one Full battle report link, folded at first" if fought else ": no link to an empty report"))
		check((box.find_child("SalvageSummary", true, false) != null) == fought, at + ": the MVP line stands over the link when ships reported")
		check(not _shown_words(box).contains(NO_PROTOCOL), at + ": no word about protocols that did not fire")
		var held := root.gui_get_focus_owner()
		check(held != null and held.has_meta("finish") and not held.has_meta("disclosure"), "%s: Enter continues, it does not open the report (%s)" % [at, held])
		if links.size() != 1:
			continue
		links[0].pressed.emit()
		await _frames()
		check(not _shown_words(box).contains(NO_PROTOCOL) and box.find_child("SpotlightReport", true, false) != null, at + ": the link opens the whole report, with no filler")
		_check_dialog(at + ", report open")
	C.close_modal()


# A drawback is held on one line by no-break spaces (issue 4299): the words are the table's own.
func _plain(l: RichTextLabel) -> String:
	return l.get_parsed_text().replace("\u00a0", " ")


func _shown_words(top: Node) -> String:
	var out := PackedStringArray()
	for n in top.find_children("*", "Control", true, false):
		if (n is Label or n is RichTextLabel) and n.is_visible_in_tree():
			out.append(n.get_parsed_text() if n is RichTextLabel else n.text)
	return "\n".join(out)


func _check_lineage(tag: String) -> void:
	C.RUN = null
	C.SAVED_RUN = null
	C.modal_d = null
	var shown := 0
	var whole := 0
	for admiral: String in C.LINEAGE_TREES:
		C.META["admirals"][admiral] = true
		C.META["mastery"][admiral] = 200
		C.act("lineage", admiral)
		await _frames()
		var want := {}
		for node in C.lineageNodes(admiral):
			want[node["key"]] = str(node["d"]).strip_edges()
		var page: Control = ui.page_box.get_children().filter(func(n): return not n.is_queued_for_deletion())[0]
		for l: Label in _with_meta(page, "lineage_effect"):
			var key: String = l.get_meta("lineage_effect", "")
			var full: String = want.get(key, "")
			want.erase(key)
			var ok := l.is_visible_in_tree() and full != "" and l.text == full.left(1).to_upper() + full.substr(1) and _whole_label(l) \
				and l.max_lines_visible == -1 and l.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING
			check(ok, "%s: the Lineage skill %s shows whole (\"%s\")" % [tag, key, l.text.left(60)])
			shown += 1
			whole += int(ok)
		check(want.is_empty(), "%s: every skill of %s is on the page (missing %s)" % [tag, admiral, str(want.keys())])
		if admiral == "vex":
			_audit(page, tag + ", Lineage")
	check(shown == SKILLS and whole == SKILLS, "%s: %d of %d Lineage skills are whole (%d shown)" % [tag, whole, SKILLS, shown])


# ---------------------------------------------------------------- 3: recovered refits

func _check_refits(tag: String) -> void:
	_new_run()
	C.RUN["fleet"].append(C.newShip("penitent"))
	C.RUN["fleet"][1]["name"] = "Sunward Martyr of the Ninth Pyre"
	C.RUN["fleet"][1]["mods"] = ["prow"]
	var opts := ["prow", "chaser", "relay"]
	C.W["modOffer"] = opts
	C.show_page("battle", {}, [])
	C.show_modal("mod", {"opts": opts}, opts.map(func(m): return ["takeMod", m, 1]))
	await _frames(6)
	var refused := 0
	for ship: Dictionary in C.RUN["fleet"]:
		var at := "%s, refits for %s" % [tag, ship["name"]]
		var pick = _dialog().find_child("RefitPick", true, false)
		pick.strip.card_for(str(ship["uid"])).pressed.emit()
		await _frames(6)
		_check_dialog(at)
		# Issue 4299 (A5): the refits are cards with a digit each, and one Fit and Keep pair answers for the pair picked.
		var cards: Array = opts.map(func(m): return pick.cards[m])
		check(cards.map(func(b): return b.find_child("keycap", true, false).get_child(0).text) == ["1", "2", "3"], at + ": the digits run 1 to 3 down the cards")
		check(cards.all(func(b): return absf(b.global_position.x - cards[0].global_position.x) <= 1.0), at + ": the cards stand in one column")
		var orders := _with_meta(_dialog(), "go_text").filter(func(b): return b.is_visible_in_tree())
		check(orders.size() == 2 and pick.fit in orders and pick.keep in orders, "%s: one Fit and Keep pair (%d orders)" % [at, orders.size()])
		var effects: Array = cards.map(func(b):
			var l: Control = b.find_child("RewardEffect", true, false)   # a card whose pills say it all has no line
			return "" if l == null else (_plain(l) if l is RichTextLabel else l.text))
		check(effects == opts.map(func(m): return RewardFace.of(C, "refit", m)["short"]), "%s: each card says its short line (%s)" % [at, str(effects)])
		check(cards.map(func(b): return _with_meta(b, "t3_e3_pill").map(func(p): return " ".join(p.find_children("*", "Label", true, false).map(func(l): return l.text))))
			== opts.map(func(m): return RewardFace.of(C, "refit", m)["pills"].map(func(p): return p["text"])), at + ": each card's pills hold its figures")
		check(cards.map(func(b): return b.tooltip_text.replace("\n", " ")) == opts.map(func(m): return str(C.MODULES[m]["d"])), at + ": each card's hover holds its whole effect")
		for m: String in opts:
			pick.pick_refit(opts.find(m))
			await _frames(3)
			var legal: bool = C.canFitModule(ship, m)
			var blocks := _with_meta(pick.cards[m], "fit_block")
			refused += blocks.size()
			check(pick.fit.disabled == not legal and blocks.size() == int(not legal) and blocks.all(func(l): return l.is_visible_in_tree() and l.text != ""),
				"%s: %s fits, or its card says why not" % [at, m])
			check(pick.keep.get_meta("press_act", "") == "takeMod" and pick.keep.get_meta("press_arg", "") == m and not pick.keep.disabled, "%s: Keep takes %s" % [at, m])
			if legal:
				check(pick.fit.get_meta("press_act", "") == "fitRewardRefit" and pick.fit.get_meta("press_arg", "") == m + ":" + str(ship["uid"]), "%s: Fit is for the picked ship and %s" % [at, m])
			check((pick.fit if legal else pick.keep).get_meta("go_key", "") == "Enter", "%s: Enter stands on the order it presses (%s)" % [at, m])
	check(refused >= 2, "%s: the fixture has refits that cannot go on (%d)" % [tag, refused])
	C.close_modal()


# ---------------------------------------------------------------- 4: the Hull Broker and its catalog

func _yard() -> Yard:
	for child in ui.page_box.get_children():
		if child is Yard and not child.is_queued_for_deletion():
			return child
	return null


func _state() -> String:
	return C.save_text() + "|" + str(C.rng.rng_s) + "|" + str(C.UID) + "|" + str(C.RUN)


func _check_broker(tag: String) -> void:
	_new_run()
	C.META["variants"] = {"vs_harrow_t": true}
	C.RUN["credits"] = 340
	C.RUN["cpCap"] = 14
	C.RUN["fleet"].append(C.newShip("harrow"))
	var hulls := ["harrow", "vs_harrow_t", "penitent"]
	var stop := {"id": "SY-4269", "type": "shipyard", "stock": {"hulls": hulls, "cap": [], "mods": ["prow", "magazine"], "sold": []}}
	C.shipyardScreen(stop)
	await _frames(6)
	var before := _state()
	var shelf := str(stop["stock"])
	var yard := _yard()
	yard._set_tab("broker")
	await _frames(6)
	var at := tag + ", broker"
	var rows: Array = yard._hull_cards.map(func(c): return c.get_global_rect())
	check(rows.size() == hulls.size(), "%s: a row for each hull in stock (%d)" % [at, rows.size()])
	for i in rows.size():
		check(absf(rows[i].position.x - rows[0].position.x) <= 1.0 and absf(rows[i].size.x - rows[0].size.x) <= 1.0
			and (i == 0 or rows[i].position.y >= rows[i - 1].end.y - 1.0), "%s: row %d sits under the last in one column (%s)" % [at, i + 1, rows[i]])
	var drawer: Rect2 = yard._tab_drawer.get_global_rect()
	check(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(drawer) and rows.all(func(r): return drawer.position.x <= r.position.x and r.end.x <= drawer.end.x),
		at + ": the rows fit the drawer and the window")
	_audit(yard._tab_drawer, at)
	var catalog := yard.find_child("FactionCatalog", true, false) as Control
	check(catalog != null and catalog.is_visible_in_tree(), at + ": the faction catalog is on the broker's tab")
	if catalog != null:
		var listed := _with_meta(catalog, "catalog")
		check(catalog.get_global_rect().position.y >= rows[-1].end.y - 1.0, at + ": it stands under the hulls in stock")
		check(listed.size() + hulls.size() == FactionCatalog.entries(C, hulls).size() and listed.all(func(r): return not r.get_meta("catalog", {})["id"] in hulls),
			"%s: the shelf and the catalog name each hull once (%d and %d)" % [at, hulls.size(), listed.size()])
		# Issue 4299 (pick 2A): its one button folds the list, closed at first; the rows themselves are only to read.
		var fold := catalog.find_child("CatalogToggle", true, false) as Button
		check(catalog.find_children("*", "BaseButton", true, false) == [fold] and listed.all(func(r): return r.focus_mode == Control.FOCUS_NONE),
			at + ": it offers nothing to buy")
		check(listed.all(func(r): return not r.is_visible_in_tree()), at + ": the list is folded away at first")
		fold.pressed.emit()
		await _frames(6)
		check(listed.all(func(r): return r.is_visible_in_tree()), at + ": one press opens all of it")
		_audit(yard._tab_drawer, at + ", catalog open")
	check(_state() == before and str(stop["stock"]) == shelf, at + ": opening it changes no save, stock or random draw")


# The Eclipse rebuilds a lost ship from its mind-stamp in the same list a hull is bought from, so its order reads on the bench
# the same way: on hover, on a click, by focus and with C Compare. Then the order itself wakes the ship that was shown.
func _check_mind_stamps(tag: String) -> void:
	var at := tag + ", mind-stamp"
	_new_run("anuket", "eclipse")   # a fleet of small hulls, so the cruiser changes every track
	var core := "d_harvester"
	var stocked := "d_scythe"
	C.RUN["cores"] = [core]
	C.RUN["cpCap"] = 30
	C.RUN["credits"] = 900
	C.shipyardScreen({"id": "SY-CORE", "type": "shipyard", "stock": {"hulls": [stocked], "cap": [], "mods": [], "sold": []}})
	await _frames(6)
	var yard := _yard()
	yard._set_tab("broker")
	await _frames(6)
	if yard._compare:
		yard.toggle_compare()
	var before := _state()
	var rebuild := _order(yard, "restoreCore")
	var buy := _order(yard, "buyHull")
	check(rebuild != null and buy != null and yard._hull_cards.size() == 2, at + ": the recovered core stands beside the stock offer")
	if rebuild == null or buy == null:
		return
	var card: Control = yard._hull_cards[1]
	var tags: Label = yard._delta_stats
	var price: float = C.coreCost(core)
	var want: Dictionary = C.incoming_ship(core)
	var figures: Dictionary = yard._track_values(want)
	check(_bench_is_clear(yard), at + ": the bench starts clear")
	for way: String in ["focus", "hover", "click"]:
		match way:
			"focus": rebuild.grab_focus()
			"hover": card.mouse_entered.emit()
			"click":
				var press := InputEventMouseButton.new()
				press.button_index = MOUSE_BUTTON_LEFT
				press.pressed = true
				card.gui_input.emit(press)
		await _frames(2)
		var by := "%s by %s" % [at, way]
		check(yard._preview_args.size() == 5 and yard._preview_args.slice(1, 4) == ["restoreCore", core, 0], "%s: it is on the bench (%s)" % [by, str(yard._preview_args)])
		check(card.inspected and not yard._hull_cards[0].inspected and (way == "hover" or rebuild.has_focus()), by + ": its row alone lights")
		for key: String in ["hull", "shield", "volley", "speed"]:
			check(yard._tracks[key]["now"].text == yard._track_text(key, figures[key]) and yard._tracks[key]["col"].get_meta("track_state", "") == "alone",
				"%s: %s reads %s, alone (%s)" % [by, key, yard._track_text(key, figures[key]), yard._tracks[key]["now"].text])
		check(yard._funds_row.visible and yard._funds["now"].text == C.numstr(900.0 - price), "%s: credits left after its own price (%s)" % [by, yard._funds["now"].text])
		check(yard._cp_view.get_meta("after", -1.0) == C.fleetCP() + float(C.HULLS[core]["cp"]), by + ": its command points are on the strip")
		check(not yard._delta_stats.get_meta("preview_rows", []).is_empty() and tags.tooltip_text != "", by + ": the change line lists what it brings")
		if way == "hover":
			card.mouse_exited.emit()
		else:
			rebuild.release_focus()
		await _frames(2)
		check(_bench_is_clear(yard) and not card.inspected, "%s: leaving it clears the bench, with no list left to hover (\"%s\")" % [by, tags.tooltip_text.left(40)])
	# C Compare, by its key, against the ship picked in the strip.
	rebuild.grab_focus()
	var key_c := InputEventKey.new()
	key_c.keycode = KEY_C
	key_c.pressed = true
	for on: bool in [true, false]:
		root.push_input(key_c)
		await _frames(2)
		var state := "gain" if on else "alone"
		check(yard._compare == on and yard.compare_baseline("restoreCore") == (str(yard.selected["uid"]) if on else ""), "%s: C turns compare %s" % [at, "on" if on else "off"])
		check(yard._preview_args.size() == 5 and yard._tracks["hull"]["col"].get_meta("track_state", "") == state,
			"%s: compare %s reads the hull as %s (%s)" % [at, "on" if on else "off", state, yard._tracks["hull"]["col"].get_meta("track_state", "")])
		if on:
			check(yard._compare_words.text == "Comparing %s with %s" % [C.HULLS[core]["n"], yard.selected["name"]], "%s: and says so (%s)" % [at, yard._compare_words.text])
	# From the core to the stock offer: one bench, each at its own price.
	buy.grab_focus()
	await _frames(2)
	var quote: float = C.preview_op("buyHull", stocked)[0]["cost"]
	check(yard._preview_args.slice(1, 3) == ["buyHull", stocked] and yard._funds["now"].text == C.numstr(900.0 - quote) and yard._hull_cards[0].inspected and not card.inspected,
		"%s: the stock offer takes the bench at its own price (%s)" % [at, yard._funds["now"].text])
	check(_state() == before, at + ": reading either changes no save, stock or random draw")
	# A flagship that only stands in for a lost one gives up the flag to a bigger hull that is bought, never to a rebuilt one.
	var rows := PreviewOp.compare_stats(C, want)
	C.RUN["flagFallback"] = true
	yard._compare = true
	var plan: Dictionary = yard._order_plan("restoreCore", core, 0)
	check(C.buy_takes_flag(want) and plan["rows"].size() == rows.size() and plan["rows"].all(func(r): return is_equal_approx(float(r["new"]), float(rows[r["stat_key"]]))),
		at + ": it is read without the flag it will not take")
	# The order's reason and its price are the rules' own, and it wakes the ship that was shown.
	C.RUN["credits"] = price - 1.0
	check(yard._order_plan("restoreCore", core, 0)["reason"] == "Not enough credits.", at + ": one credit short, it says so")
	C.RUN["credits"] = price
	C.RUN["cpCap"] = C.fleetCP()
	check(yard._order_plan("restoreCore", core, 0)["reason"] == "Not enough command points.", at + ": with no command points left, it says so")
	C.RUN["cpCap"] = 30
	check(yard._order_plan("restoreCore", core, 0)["reason"] == "", at + ": and with exactly its price it can be ordered")
	C.act("restoreCore", "0")
	await _frames()
	var woke: Dictionary = C.RUN["fleet"].back()
	check(woke["tpl"] == core and float(C.RUN["credits"]) == 0.0 and _yard()._track_values(woke) == figures, at + ": the ship that wakes is the one the bench showed")


func _order(yard: Yard, action: String) -> Button:
	for b in _with_meta(yard, "press_act"):
		if b.get_meta("press_act", "") == action:
			return b
	return null


func _bench_is_clear(yard: Yard) -> bool:
	var tags: Label = yard._delta_stats
	return yard._preview_args.is_empty() and not yard._funds_row.visible and tags.text == "" and tags.tooltip_text == "" and tags.modulate.a == 0.0 \
		and tags.mouse_filter == Control.MOUSE_FILTER_IGNORE and not tags.has_meta("preview_rows")


# The catalog against the yard itself: whatever shipyardStock can roll for a faction is in it and open, and an unreleased
# hull never shows.
func _check_catalog() -> void:
	check(C.HULLS.has(UNRELEASED) and not HullAvailability.is_released(C.HULLS[UNRELEASED]), "the fixture's own hull is held back")
	for fac: String in C.RUN_FACTIONS:
		var admiral: String = C.ADMIRALS.keys().filter(func(a): return C.ADMIRALS[a].get("fac", "sunward") == fac)[0]
		for unlocked: bool in [false, true]:
			var tag := "catalog of %s, %s" % [fac, "everything unlocked" if unlocked else "a new profile"]
			_new_run(admiral, fac)
			C.META["opts"]["playtestAll"] = unlocked
			C.RUN["cpCap"] = 20
			check(C.TB.FACTIONS[fac]["roster"].has(UNRELEASED) and not C.FACTIONS[fac]["roster"].has(UNRELEASED), tag + ": the held-back hull is written in its roster and dropped from the live one")
			var before := _state()
			var held := PreviewOp.plan(C, "buyHull", UNRELEASED, -1)
			check(held["reason"] == "This hull is unavailable." and held["entries"].is_empty(), tag + ": a held-back hull cannot be bought")
			var all := FactionCatalog.entries(C, [])
			var built := FactionCatalog.build(C, [], 1.0)
			check(_state() == before, tag + ": reading it draws nothing from the random stream and saves nothing")
			var ids: Array = all.map(func(e): return e["id"])
			check(_with_meta(built, "catalog").map(func(r): return r.get_meta("catalog", {})["id"]) == ids and ids.all(func(id): return ids.count(id) == 1),
				"%s: one row for each hull (%d)" % [tag, ids.size()])
			built.free()
			check(not ids.has(UNRELEASED) and ids.all(func(id): return HullAvailability.is_released(C.HULLS[id])), tag + ": no unreleased hull, in a row or in the count")
			var roster := HullAvailability.released_roster(C.FACTIONS[fac]["roster"], C.HULLS)
			var variants: Array = HullAvailability.released_roster(C.HULL_VARIANTS.keys(), C.HULLS).filter(func(v): return roster.has(C.HULL_VARIANTS[v]["base"]))
			check((roster + variants).all(func(id): return ids.has(id)), "%s: the whole released roster is there with its %d variants" % [tag, variants.size()])
			var open: Array = all.filter(func(e): return e["state"] == FactionCatalog.ELSEWHERE).map(func(e): return e["id"])
			var rolled := {}
			for i in 120:
				for hull in C.shipyardStock({"id": "SY-%d" % i, "type": "shipyard", "col": 1})["hulls"]:
					rolled[hull] = true
			check(rolled.size() >= 3 and rolled.keys().all(func(id): return open.has(id)),
				"%s: every hull a yard rolled reads as open (%s do not)" % [tag, str(rolled.keys().filter(func(id): return not open.has(id)))])
			var locked: Array = all.filter(func(e): return e["state"] == FactionCatalog.LOCKED)
			check(not unlocked or locked.is_empty(), "%s: nothing reads locked (%d)" % [tag, locked.size()])
			var said := locked.map(func(e): return FactionCatalog.words(C, e))
			check(said.all(func(w): return w[0] == "Locked" and (str(w[1]).ends_with(" renown") or str(w[1]).ends_with(" story"))), "%s: a locked hull says what opens it (%s)" % [tag, str(said)])
			var full := FactionCatalog.build(C, ids, 1.0)
			var line := full.find_child("CatalogFull", true, false) as Label
			var faction := str(C.FACTIONS[fac]["n"]).trim_prefix("The ")
			var count := "all %d %s %s" % [ids.size(), faction, "bio-ships" if fac == "chorus" else "hulls"]
			check(full.get_child_count() == 1 and line != null and line.text.containsn(count) and not line.text.contains("\n"),
				tag + ": the full yard names the faction and counts only available hulls in one line")
			full.free()


func _check_map_behind_yard() -> void:
	_new_run()
	ui.use_3d_map = true
	C.mapScreen()
	await _frames(6)
	check(ui.map3d.visible and not ui.map3d.backdrop, "the 3D map shows on the campaign map")
	C.shipyardScreen({"id": "SY-M", "type": "shipyard", "stock": {"hulls": ["harrow"], "cap": [], "mods": [], "sold": []}})
	await _frames(6)
	check(_yard() != null and not ui.map3d.visible and ui.bg.visible and ui.bg.color.a == 1.0, "the shipyard hides the 3D map behind a solid ground")
	C.mapScreen()
	await _frames(6)
	check(_yard() == null and ui.map3d.visible and not ui.map3d.backdrop and not ui.bg.visible, "leaving the shipyard brings the 3D map back, undimmed")
	ui.use_3d_map = false
	ui.render()
	await _frames()


# ---------------------------------------------------------------- 5: the battle HUD

func _sections() -> Array:
	return [{"label": "PROW", "fraction": 1.0, "lost": false, "hp": 17, "max": 17}, {"label": "MID", "fraction": 0.62, "lost": false, "hp": 25, "max": 40},
		{"label": "ENG", "fraction": 1.0, "lost": false, "hp": 14, "max": 14}]


# The aimed enemy; with a section called it is the long-named one.
func _enemy(called: String) -> Dictionary:
	return {"id": "e0", "name": "Resolve of the Shattered Reliquary" if called != "" else "Glasswright Prism", "side": "enemy", "cls": "Cruiser", "code": "I8_37",
		"hunter": false, "hp": 55.0, "maxHp": 55.0, "sh": [4, 3, 3, 3], "shp": 13.0, "shMax": 13.0, "arm": 20, "ev": 10, "sections": _sections(), "quad": 0,
		"called": {"sec": called, "crit": 15, "aim": 10, "secs": [{"id": "prow", "ok": true}, {"id": "mid", "ok": true}, {"id": "eng", "ok": true}]}, "can_call": true,
		"weapon_odds": [
			{"i": 0, "name": "Null cannon", "arc": "F", "ready_fire": true, "hit": 29, "dmg": 5, "shots": 1, "dmg_mult": 14, "why": "", "best": false, "sh_take": 1.0,
				"hl_take": 1.5, "sh_mark": &"full", "arm_mark": &"full", "sh_tip": "60% passes it.", "arm_tip": "cuts 5%."},
			{"i": 1, "name": "Heavy sear flank battery", "arc": "F", "ready_fire": true, "hit": 57, "dmg": 5, "shots": 1, "dmg_mult": 14, "why": "", "best": true,
				"sh_take": 1.0, "hl_take": 1.5, "sh_mark": &"part", "arm_mark": &"part"},
			{"i": 2, "name": "Corona arc", "arc": "P", "ready_fire": false, "hit": -1, "dmg": 0, "reason": "Out of arc"}],
		"bearing": 2, "hit": 57, "exp_shields": 2, "exp_hull": 3, "los_blocked": false, "los_text": "", "line": "Both guns: about 5 damage.", "defenses": "armour 20%",
		"returns": {"wi": 0, "gun": "Prism lance", "hit": 57, "dmg": 6, "guns": 1}, "fire": {"verb": "Fire 2 guns"}}


# verb: the open plan's order, or "" with no plan (the commit is then End ship).
func _feed(h: HUD, objective: String, verb: String) -> void:
	h.set_info({"foe_name": "the Glasswrights", "foe_ships": 4, "heat": 3})
	h.set_command("Fire for effect", true)
	h.set_top(1, "Your turn (3 ready)", objective, "End ship (Space)", true, false, false, "Win: x")
	h.set_roster([{"id": "p0", "name": "Noon Kept", "cls": "Picket", "code": "C14s_23", "hp": 56, "maxHp": 56, "shMax": 55, "shp": 43, "status": "Up", "sel": true,
		"done": false, "flag": true, "new": false, "danger": 1}])
	var guns := []
	for g in [["Null cannon", "F", 29], ["Heavy sear flank battery", "F", 57], ["Corona arc", "P", 68]]:
		guns.append({"i": guns.size(), "name": g[0], "arc": g[1], "hit": g[2], "kind": "battery", "range": 5, "distance": 4, "why": "", "ready": true,
			"dmg": 5, "cost": "free", "desc": "x"})
	guns = Deck.with_specs(guns)
	h.set_panel({"name": "Noon Kept", "cls": "Eclipse cruiser", "side": "player", "flag": true, "hp": 56, "maxHp": 56, "sh": [12, 15, 20, 11], "shMax": 80, "shp": 73,
		"code": "C14s_23", "sections": _sections(), "stats": "", "captain": "Captain Ilsa Marr", "move": [1, 4], "arm": 20, "turns": 1, "tag": "ACTING", "danger": 1,
		"flags": "", "weapons": guns, "orders": [{"text": "Brace (B)", "act": "brace", "on": true, "tip": "x"}, {"text": "Fade", "act": "ability", "ability": "surge", "on": true, "tip": "x"},
			{"text": "Turn left (Q)", "act": "rotl", "on": true}, {"text": "Turn right (E)", "act": "rotr", "on": true}]})
	h.set_target({})
	var buttons := [{"text": "Next ship (Tab)", "act": "next", "on": true, "big": true}, {"text": "End ship (Space)", "act": "end", "on": true, "big": true}]
	if verb != "":
		buttons.push_front({"text": "Clear plan (Esc)", "act": "cancel", "on": true})
		buttons.push_front({"text": verb + " (Enter)", "act": "confirm", "on": true, "primary": true})
		buttons.append({"text": "Step back (Backspace)", "act": "undo", "on": true, "tip": "Take back the last step of the plan."})
	h.set_card({"name": "Noon Kept", "cls": "x", "flag": true, "tag": "ACTING", "more": "", "steps": [], "hint": "x", "say": "x", "planned": verb != "",
		"cue": Battle.plan_cue(false) if verb.to_lower().contains("fire") else "", "aim": false, "teach": true, "buttons": buttons})
	h.set_phase("player", "", -1.0, {})
	h.ledger.ensure_layout()


# A drawn HUD sheet's words: the floor, no two over each other, none past its edges, no trimmed word, no dash.
func _audit_items(items: Array, bounds: Rect2, tag: String) -> void:
	var rects := items.map(func(it): return Rect2(float(it.x), float(it.y), float(it.w), float(it.h)))
	for i in items.size():
		var text := str(items[i].t)
		check(float(items[i].size) >= 17.0, "%s: 17 design px or more for \"%s\"" % [tag, text])
		check(bounds.grow(1.0).encloses(rects[i]), "%s: \"%s\" stays inside" % [tag, text])
		check(not text.contains("\u2014") and not text.contains("\u2013"), "%s: no em or en dash in \"%s\"" % [tag, text])
		check(not text.ends_with("..."), "%s: \"%s\" is whole" % [tag, text])
		for j in range(i + 1, items.size()):
			if rects[i].grow(-1.0).intersects(rects[j].grow(-1.0)):
				check(false, "%s: \"%s\" and \"%s\" do not overlap" % [tag, text, items[j].t])


# Issue 4830: BDB-2 is the live deck. The two old forms stay in the code until D6, so they keep their rows.
const FORMS := ["BDB-2", "H8-1", "H8-5"]


func _set_form(h: HUD, form: String) -> void:
	h.ledger.range_deck = form == "BDB-2"
	h.set_deck_collapsed(form == "H8-5")
	h.ledger.mark()
	h.ledger.ensure_layout()


func _check_battle(size: Vector2i, scale: float, tag: String) -> void:
	root.size = size
	UiScale.set_player(scale)
	var h := HUD.new()
	root.add_child(h)
	await _frames()
	for form: String in FORMS:
		_set_form(h, form)
		var at := "%s, %s" % [tag, form]
		for pair in [["Fire Null cannon", "Fire Null Cannon"], ["Fire 2 guns", "Fire 2 Guns"], ["Move and fire", "Move and Fire"], ["Turn here", "Turn Here"], ["", "End Ship"]]:
			await _check_commit(h, pair[0], pair[1], "%s, %s" % [at, pair[1]])
		for called: String in ["", "mid"]:
			await _check_dock(h, called, "%s, card%s" % [at, " calling MID" if called != "" else ""])
		check(h.target_card.wide or (scale > 1.0 and form != "BDB-2"), at + ": the card is wide at Normal, its guns beside the ship, and over the live deck at every size")
		check(not h.target_card.wide or scale < 1.3 or form != "H8-1", at + ": and stacked at Larger")
	_set_form(h, "BDB-2")
	await _check_objectives(h, tag)
	h.queue_free()
	await _frames()


# Ryan's pick 1A: the commit in Title Case, centred, one Undo. Issue 4320 (R593): no button on the console wears a key.
func _check_commit(h: HUD, order: String, want: String, tag: String) -> void:
	var L: Ledger = h.ledger
	_feed(h, OBJECTIVES.keys()[0], order)
	await _frames(1)
	L.ensure_layout()
	_audit_items(L.items, Rect2(Vector2.ZERO, Vector2(root.size)), tag)
	var planned := order != ""
	if L.range_deck:
		_check_live_commit(L, order, want, tag)
		return
	var verb := L.items.filter(func(it): return it.role == "action")
	check(verb.size() == 1 and verb[0].t == want, "%s: the commit reads in Title Case (%s)" % [tag, str(verb.map(func(it): return it.t))])
	var keys := L.items.filter(func(it): return it.role == "key" or it.t in ["Enter", "Space", "Esc", "Bksp", "Tab"])
	check(keys.is_empty() and not L.marks.any(func(m): return m.k == "panel" and str(m.style).contains("cap")), "%s: no key on any button (%s)" % [tag, str(keys.map(func(it): return it.t))])
	if verb.size() == 1:
		var words: Rect2 = L.item_rect(verb[0])
		var button := Rect2(L.hits.filter(func(x): return x.act == ("confirm" if planned else "end"))[0].r)
		check(button.encloses(words) and absf(words.get_center().x - button.get_center().x) <= L.px(4), "%s: the verb is centred in its button (%s in %s)" % [tag, words, button])
	var undos := L.hits.filter(func(x): return x.act == "undo")
	check(undos.size() == int(planned) and L.items.filter(func(it): return it.t == "Undo").size() == int(planned) and undos.all(func(x): return str(x.tip).begins_with("Undo (")),
		"%s: Undo shows once, its key on the hover (%d)" % [tag, undos.size()])


# Issue 4830: on the live deck the big hex says one short verb and its hover the whole order. With nothing planned it is grey, and
# the disc in the corner ends the ship. One of the two is ember at a time.
func _check_live_commit(L: Ledger, order: String, want: String, tag: String) -> void:
	var planned := order != ""
	var big := Deck.big_hex(L)
	var lit := L.marks.filter(func(m): return m.k == "order" and m.look == &"act")
	var verb := "Fire" if not planned or want.contains("Fire") else want.get_slice(" ", 0)
	check(not big.is_empty() and big.words == [verb] and big.hit.act == ("confirm" if planned else "") and L.orders_r.encloses(Rect2(big.hit.r)),
		"%s: the big hex says %s in the orders (%s)" % [tag, verb, big])
	check(lit.size() == 1 and (lit == [big.get("mark")]) == planned, "%s: one ember button, the big hex with a plan and the disc without one (%d)" % [tag, lit.size()])
	if planned:
		check(str(big.hit.tip).begins_with(order + " (Enter or Space)"), "%s: its hover opens with the whole order and its keys (%s)" % [tag, big.hit.tip])
		var word: Rect2 = L.item_rect(L.items.filter(func(it): return it.role == "deck_word" and it.t == verb and Rect2(big.hit.r).grow(1.0).encloses(L.item_rect(it)))[0])
		check(absf(word.get_center().x - big.mark.c.x) <= maxf(2.0, L.px(2)) and Rect2(big.hit.r).grow(1.0).encloses(word), "%s: the verb stands centred under its hex (%s)" % [tag, word])
	else:
		check(lit.size() == 1 and lit[0].shape == &"disc" and L.title_case(lit[0].words) == want and L.hits[lit[0].hit].act == "end", "%s: the disc reads %s" % [tag, want])
	check(not L.items.any(func(it): return it.role == "key" or it.t in ["Enter", "Space", "Esc", "Bksp", "Tab"]), tag + ": no key on any button")
	var undos := L.hits.filter(func(x): return x.act == "undo")
	check(undos.size() == int(planned) and L.items.filter(func(it): return it.t == "Undo").size() == int(planned) and undos.all(func(x): return str(x.tip).begins_with("Undo (")),
		"%s: Undo shows once, its key on the hover (%d)" % [tag, undos.size()])


# Ryan's pick 2A: the pinned enemy card between the two decks, on their baseline, wherever its ship is, with no wire.
func _check_dock(h: HUD, called: String, tag: String) -> void:
	var L: Ledger = h.ledger
	var tc: TargetCard = h.target_card
	_feed(h, OBJECTIVES.keys()[0], "Fire 2 guns")
	for place: Vector2 in [Vector2(0.55, 0.35), Vector2(0.2, 0.5), Vector2(0.9, 0.3)]:
		var ship := Vector2(root.size) * place
		h.pin_target(_enemy(called), ship, Rect2(ship - Vector2(50, 40) * h.k, Vector2(100, 80) * h.k))
		h.update_target_card_anchors(ship)
		tc.queue_redraw()
		await _frames(3)
		var r := tc.pinned_rect()
		if L.range_deck:
			var foot: float = L.sheet_r.position.y - r.end.y
			check(foot >= L.px(5) and foot <= L.px(7) and absf(r.position.x - L.rail_r.position.x) <= 1.0 and r.end.x <= L.dock_slot.end.x + 1.0 and r.position.y > L.turn_r.end.y,
				"%s: over the live deck, from the strip's left edge (%s in %s)" % [tag, r, L.dock_slot])
			for part in [["fleet strip", L.rail_r], ["ruler", L.weapons_r], ["orders", L.orders_r], ["right rail", L.end_r]]:
				check(part[1].has_area() and not r.intersects(part[1]), "%s: it covers no part of the %s (%s, %s)" % [tag, part[0], r, part[1]])
		else:
			check(absf(r.end.y - L.ship_r.end.y) <= 1.0 and absf(r.end.y - L.orders_r.end.y) <= 1.0, "%s: on the decks' baseline (%s)" % [tag, r])
			check(r.position.x >= L.ship_r.end.x and r.end.x <= L.orders_r.position.x and absf(r.get_center().x - L.dock_slot.get_center().x) <= 1.0,
				"%s: centred between the Ship Card and the Orders deck (%s in %s)" % [tag, r, L.dock_slot])
		check(tc.leader.is_empty(), tag + ": no leader wire crosses the board")
		check(h.battle_frame(false, false)["covers"].has(r), tag + ": the camera frames ships clear of it")
	_audit_items(tc.items, Rect2(Vector2.ZERO, tc.pinned_card.size), tag)
	var parts: Array = tc.meters.map(func(m): return Rect2(m.pill)) + tc.section_chips.values() + [tc.close_rect]
	for i in parts.size():
		for j in range(i + 1, parts.size()):
			check(not Rect2(parts[i]).intersects(Rect2(parts[j])), tag + ": its pills, section buttons and X stand apart")
	check(tc.section_chips.size() == 3 and tc.section_rects.size() == 3 and not tc.hits.any(func(x): return x.act == "fire"),
		tag + ": called shots on the card, the one Fire order on the deck")
	h.show_tip("Move here\n4 movement.", tc.pinned_rect().get_center())
	await _frames(2)
	check(not h.tip.visible or not h.tip.get_global_rect().grow(-1.0).intersects(tc.pinned_rect().grow(-1.0)), tag + ": a hover tip keeps off it")
	h.show_tip("", Vector2.ZERO)
	h.unpin_target()


# Round 2: a narrow window has no room for the card between the decks, or only just. Every figure is at its longest and the
# screen is full: six ships in the rail, a lost section, a captain's order and a status flag over the Ship Card.
func _check_narrow(size: Vector2i, scale: float, tag: String) -> void:
	root.size = size
	UiScale.set_player(scale)
	var h := HUD.new()
	root.add_child(h)
	await _frames()
	var L: Ledger = h.ledger
	var tc: TargetCard = h.target_card
	var enemy := _enemy("")
	enemy.merge({"exp_shields": 800, "exp_hull": 1434, "burn_line": "3-hex burn: 2 of 4 guns", "returns": {"wi": 0, "gun": "Prism lance", "hit": 100, "dmg": 1234, "guns": 1}}, true)
	for odds: Dictionary in enemy["weapon_odds"]:
		if odds["ready_fire"]:
			odds["hit"] = 100
	for form: String in FORMS:
		_set_form(h, form)
		var live: bool = L.range_deck
		check(live == (form == "BDB-2" and size != SLIVER), "%s, %s: the live deck is on wherever its three groups fit, and the old one stands in where they do not" % [tag, form])
		for full: bool in [false, true]:
			var at := "%s, %s%s" % [tag, form, ", full screen" if full else ""]
			_feed(h, OBJECTIVES.keys()[0], "Fire 2 guns")
			if full:
				_fill(h)
			h.pin_target(enemy, Vector2(size) * 0.5, Rect2(Vector2(size) * 0.5, Vector2(100, 80) * h.k))
			await _frames(3)
			var r := tc.pinned_rect()
			check(Rect2(Vector2.ZERO, Vector2(size)).encloses(r) and (live or not tc.wide), "%s: the card is inside the window, and stacked beside the old decks (%s)" % [at, r])
			for part in [["Ship Card", L.ship_r], ["Orders deck", L.orders_r], ["weapons", L.weapons_r], ["right rail", L.end_r if live else L.orders_r]]:
				check(part[1].has_area() and not r.grow(-0.5).intersects(part[1]), "%s: it covers no part of the %s (%s, %s)" % [at, part[0], r, part[1]])
			check(L.dock_raised == (live or L.ship_r.end.x > r.position.x) and (not L.dock_raised or absf(r.position.x - L.ship_r.position.x) <= 1.0),
				at + ": it leaves the baseline only where the decks leave no room, and then lines up with the Ship Card")
			if size != SLIVER:
				for part in [["fleet rail", L.rail_r], ["Log", L.log_r], ["round and objective", L.turn_r], ["enemy fleet", L.foe_r]]:
					check(part[1].has_area() and not r.grow(-0.5).intersects(part[1]), "%s: nor of the %s (%s, %s)" % [at, part[0], r, part[1]])
				check(not L.blockers.any(func(b): return b.grow(-0.5).intersects(r.grow(-0.5))), "%s: nor of any other panel (%s)" % [at, str(L.blockers.filter(func(b): return b.intersects(r)))])
				_audit_items(L.items, Rect2(Vector2.ZERO, Vector2(size)), at + ", decks")
				var said := " ".join(L.items.map(func(it): return str(it.t)))
				var card: String = "" if not live else str(L.hits.filter(func(x): return x.act == "pick" and str(x.tip).contains("Cinder")).map(func(x): return x.tip))
				check(not full or not L.dock_raised or (said + card).contains("Mid lost") and (said + card).contains("Braced."), at + ": the lost section and the status flag stand over the raised card, or on the picked tile's hover")
				check(not full or said.contains("Cinder") or card.contains("Concentrated fire") or L.hits.any(func(x): return x.r == L.ship_r and str(x.tip).contains("Cinder") and str(x.tip).contains("Concentrated fire")),
					at + ": the captain's trait shows, or waits on the Ship Card's hover")
				check(L.rows.size() == 1 or L.fleet_fit["shown"] == 6 or L.hits.any(func(x): return x.act == "fleet_page"), at + ": every ship in the rail is a page away at most")
			_audit_items(tc.items, Rect2(Vector2.ZERO, tc.pinned_card.size), at)
			if not tc.wide:
				_check_outcomes(tc, at)
			h.unpin_target()
	var long := enemy.duplicate(true)
	long["burn_line"] = "12-hex burn past the shattered reliquary and its whole escort: 4 of 6 guns bear"
	h.pin_target(long, Vector2(size) * 0.5, Rect2(Vector2(size) * 0.5, Vector2(100, 80) * h.k))
	await _frames(3)
	var line := tc.items.filter(func(it): return str(it.t).begins_with("12-hex burn"))
	# issue 4302: the card now fills its dock slot, so a wide one can show the whole line
	check(line.size() == 1 and line[0].x + line[0].w <= tc.pinned_card.size.x - tc.px(12) + 1.0
		and (str(line[0].t) == str(long["burn_line"]) or tc.hits.any(func(x): return x.tip == long["burn_line"])),
		tag + ": a burn line too long for the card is cut to it and whole on hover")
	h.queue_free()
	await _frames()


func _fill(h: HUD) -> void:
	var fleet := []
	for i in 6:
		fleet.append({"id": "p%d" % i, "name": "Noon Kept %d" % i, "cls": "Picket", "code": "C14s_23", "hp": 56, "maxHp": 56, "shMax": 55, "shp": 43, "status": "Up",
			"sel": i == 0, "done": false, "flag": i == 0, "new": false, "danger": 1})
	h.set_roster(fleet)
	var ship: Dictionary = h.ledger.ship.duplicate(true)
	ship.merge({"flags": "Braced.", "section_losses": PackedStringArray(["Mid lost: Sear battery, shield generator disabled."]),
		"captain_data": {"full_name": "Ilsa Marr", "callsign": "Cinder", "trait_line": "Concentrated fire improves weapon damage this turn."}}, true)
	h.set_panel(ship)
	h.ledger.ensure_layout()


# The stacked card's outcomes: each word with its figure, 8 design px or more from the next one on its row.
func _check_outcomes(tc: TargetCard, tag: String) -> void:
	var spots := {}
	for it: Dictionary in tc.items:
		if it.role in ["best", "volley", "returns"]:
			var r := Rect2(float(it.x), float(it.y), float(it.w), float(it.h))
			spots[it.role] = spots[it.role].merge(r) if spots.has(it.role) else r
	var words := " ".join(tc.items.map(func(it): return str(it.t)))
	check(spots.size() == 3 and words.contains("2234") and words.contains("100%") and words.contains("1234"), "%s: best hit, volley and return fire are all there (%s)" % [tag, words.right(80)])
	var all: Array = spots.values()
	for i in all.size():
		for j in range(i + 1, all.size()):
			var level: bool = all[i].position.y < all[j].end.y and all[j].position.y < all[i].end.y
			var gap: float = maxf(all[j].position.x - all[i].end.x, all[i].position.x - all[j].end.x)
			check(not level or gap >= tc.px(8) - 1.0, "%s: %s and %s stand apart (%.0f px)" % [tag, spots.keys()[i], spots.keys()[j], gap])


# The Layer 1 audit's P0: the goal first, each counter and the other way to win on rows of their own, never cut.
func _check_objectives(h: HUD, tag: String) -> void:
	var L: Ledger = h.ledger
	for sentence: String in OBJECTIVES:
		var at := "%s, \"%s\"" % [tag, sentence]
		var rows: Array = OBJECTIVES[sentence]
		_feed(h, sentence, "")
		await _frames(1)
		L.ensure_layout()
		check(Array(L.objective_rows(sentence)) == rows, "%s: its rows (%s)" % [at, str(L.objective_rows(sentence))])
		var drawn := L.items.filter(func(it): return it.role == "objective")
		var lines := drawn.map(func(it): return str(it.t))
		check(" ".join(lines) == " ".join(rows), "%s: every word is drawn (%s)" % [at, str(lines)])
		check(rows.all(func(row): return lines.any(func(line): return str(row).begins_with(line))), at + ": each row starts a line of its own")
		check(drawn.all(func(it): return L.turn_r.encloses(L.item_rect(it))), at + ": inside the turn block")
		_audit_items(L.items, Rect2(Vector2.ZERO, Vector2(root.size)), at)
