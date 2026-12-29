extends SceneTree
# Issues 4824 and 4829, Pack 2 N2 and N3: the NRA-2 New Run page and its left half (ui/campaign/desk_split.gd). desk_hero_check.gd has the right half.
#   godot --headless --path godot --script res://ui/campaign/test/desk_split_check.gd
# The sizes below are typed from the locked blueprint, never read from the code. Every window shows all six factions with
# no scroll, one form of tab with no pips, a trait whose words and figure share one line, and admirals that never move.
# Clicks, keys and hovers are real input events: a locked card never buys, its price does, and a rule that was cut to
# four lines is whole on its hover. Nothing the pointer rests on changes the run or the profile. Tab walks both halves and comes back round.
@warning_ignore_start("untyped_declaration", "unsafe_method_access", "unsafe_call_argument", "inference_on_variant", "unsafe_property_access")
const Guard = preload("res://tools/ci/check_guard.gd")
const Campaign = preload("res://campaign/campaign.gd")
const UI = preload("res://ui/campaign/campaign_ui.gd")
const Facts = preload("res://ui/campaign/desk_facts.gd")
const Scale = preload("res://ui/ui_scale.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const HD := Vector2i(1920, 1080)
const TALL := Vector2i(1280, 1024)
# window, player scale, then design px: page, left, right, card, portrait, and whether the trait keeps its icon
const WINDOWS := [
	[HD, 0.9, 1728, 664, 1036, Vector2(326, 134), 104, true],
	[HD, 1.0, 1728, 664, 1036, Vector2(326, 134), 104, true],
	[HD, 1.15, 1558, 598, 940, Vector2(293, 134), 71, true],
	[HD, 1.3, 1365, 524, 825, Vector2(256, 134), 60, false],
	[TALL, 1.0, 1238, 475, 747, Vector2(475, 64), 48, true],
	[TALL, 1.15, 1062, 426, 620, Vector2(426, 64), 48, true],
	[TALL, 1.3, 926, 426, 484, Vector2(426, 64), 48, true],
	[Vector2i(1280, 720), 1.0, 1728, 664, 1036, Vector2(326, 134), 104, true]]
# Windows the blueprint does not name. They get every row except the typed sizes.
const OTHERS := [[TALL, 0.9], [Vector2i(1366, 768), 1.3], [Vector2i(1920, 1200), 1.3], [Vector2i(2560, 1440), 1.15], [Vector2i(3440, 1440), 1.3]]
const SECTIONS := 11

var C
var ui
var prefs
var story
var checks := 0
var fails := 0
var done := 0
var cut_rules := 0

class DeskUI extends UI:
	func _map() -> Control: return Control.new()

class Prefs extends Node:
	var settings := {"reduce_motion": true}

func _init() -> void:
	Guard.arm(self, get_script().resource_path.get_file().get_basename(), 280)   # the runner stops a check at 300 s
	run.call_deferred()

func check(ok: bool, message: String) -> void:
	checks += 1
	if ok: return
	fails += 1
	print("FAIL  " + message)

func section(title: String) -> void:
	done += 1
	print("%s  %s, at %.1f s" % ["PASS" if fails == 0 else "----", title, Time.get_ticks_msec() / 1000.0])

func frames(n := 3) -> void:
	for i in n: await process_frame

func near(a: float, b: float, slack := 1.5) -> bool: return absf(a - b) <= slack

func part(id: String) -> Control: return ui.page_box.find_child(id, true, false)

func rect(id: String) -> Rect2: return part(id).get_global_rect()

func cards() -> Array: return part("AdmiralTiles").find_children("AdmiralPortrait", "Button", true, false)

func card_of(id: String) -> Button: return cards()[C.page.data.mine.find(id)]

# Everything a look at the desk could change.
func state() -> String:
	return JSON.stringify([C.META, C.RUN, C.SAVED_RUN, C.picked_faction, C.picked_admiral, C.run_opt, C.map_trial_choice, C.UID, C.rng.rng_s])

func window(size: Vector2i, scale: float) -> void:
	root.size = size
	Scale.set_player(scale)
	ui._rescale(); ui._dirty = true
	await frames()

func pick_faction(fac: String) -> void:
	C.act("pickFaction", fac)
	await frames()

func point(at: Vector2) -> Control:
	var move := InputEventMouseMotion.new()
	move.position = at; move.global_position = at
	root.push_input(move)
	await frames(1)
	return root.gui_get_hovered_control()

# The words the player reads when the pointer rests there. As the engine does, a part with none asks the part behind it,
# until one stops the mouse.
func tip(at: Vector2) -> String:
	var under: Control = await point(at)
	while under != null:
		var said := under.get_tooltip(under.get_global_transform().affine_inverse() * at)
		if said != "" or under.mouse_filter == Control.MOUSE_FILTER_STOP: return said
		under = under.get_parent_control()
	return ""

func click(at: Vector2) -> void:
	await point(at)
	for down in [true, false]:
		var press := InputEventMouseButton.new()
		press.button_index = MOUSE_BUTTON_LEFT; press.pressed = down
		press.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
		press.position = at; press.global_position = at
		root.push_input(press)
	await frames(4)

func key(code: Key) -> void:
	for down in [true, false]:
		var press := InputEventKey.new()
		press.keycode = code; press.physical_keycode = code; press.pressed = down
		root.push_input(press)
	await frames(4)

func words_on(host: Node) -> Array:
	var out := []
	for n in host.find_children("*", "Control", true, false):
		if (n is Label or n is Button) and n.is_visible_in_tree() and n.text.strip_edges() != "": out.append(n)
	return out

func build(owned_all: bool) -> void:
	if is_instance_valid(ui):
		ui.get_parent().queue_free()
		await frames(2)
	C = Campaign.new(); C.load_tables(); C.fixed_clock = true; C.teaching_tips = false; C.persist_on = false
	C.META = C.defaultMeta()
	var host := Node.new(); host.name = "Host"; root.add_child(host)
	story = load("res://story/story.gd").new(); story.name = "Story"; host.add_child(story)
	story.attach(C, false)
	ui = DeskUI.new(); ui.use_3d_map = false; host.add_child(ui); ui.bind(C)
	C.playtest_default = owned_all   # bind() opens every admiral for playtests, which would hide the locked cards
	C.META.renown = 45.0
	C.act("newRunScreen")
	await frames()

# ---------------------------------------------------------------- one desk
func check_fit(tag: String) -> void:
	var page := part("DeskSplit")
	var scroll: ScrollContainer = page.get_parent().get_parent()
	check(scroll.get_v_scroll_bar().max_value <= scroll.size.y + 1.0 and scroll.get_h_scroll_bar().max_value <= scroll.size.x + 1.0,
		"%s: the page never scrolls (%s of %s)" % [tag, page.size, scroll.size])
	var screen := Rect2(Vector2.ZERO, Vector2(root.size))
	var left := rect("DeskLeft").grow(1)
	for n in words_on(page):
		var at: Rect2 = n.get_global_rect()
		check(screen.encloses(at), "%s: \"%s\" is on the screen" % [tag, n.text])
		check(n.get_theme_font_size("font_size") >= roundi(17 * ui.k), "%s: \"%s\" keeps the 17 px floor" % [tag, n.text])
		if part("DeskLeft").is_ancestor_of(n): check(left.encloses(at), "%s: \"%s\" stays in the left half" % [tag, n.text])
		if n is Label:
			check(n.get_visible_line_count() == n.get_line_count() and not n.clip_text, "%s: \"%s\" shows every line" % [tag, n.text])
	var solid := ["FactionName", "FactionBlurb", "FactionRule", "FactionDiagram", "AdmiralTiles", "RunOptionsButton", "FactionTabs"]
	for i in solid.size():
		for j in range(i + 1, solid.size()):
			check(not rect(solid[i]).grow(-1).intersects(rect(solid[j]).grow(-1)), "%s: %s and %s stay apart" % [tag, solid[i], solid[j]])

func check_tabs(tag: String) -> void:
	var tabs := part("FactionTabs").get_children()
	check(tabs.size() == 6, tag + ": six faction tabs")
	var form := []
	for i in tabs.size():
		var tab: Button = tabs[i]
		var inside := tab.find_children("*", "Control", true, false).filter(func(n): return n.is_visible_in_tree())
		var kinds := inside.map(func(n): return n.get_class())
		check(kinds == ["HBoxContainer", "TextureRect", "Label"], "%s: tab %d holds its emblem and its name and no pips or badge (%s)" % [tag, i, kinds])
		if kinds.size() < 3 or not inside[1] is TextureRect or not inside[2] is Label: continue
		var emblem: Rect2 = inside[1].get_global_rect()
		var title: Label = inside[2]
		var fac: String = C.RUN_FACTIONS[i]
		check(tab.text == "" and title.text == str(C.FACTIONS[fac].n) and title.uppercase, "%s: tab %d is %s" % [tag, i, fac])
		var size := title.get_theme_font_size("font_size")
		check(size in [roundi(24 * ui.k), roundi(20 * ui.k)] and emblem.size.x >= 28 * ui.k - 1, "%s: tab %d name at 24 or 20, emblem 28 or more" % [tag, i])
		for word in title.text.to_upper().split(" "):
			check(title.get_theme_font("font").get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x <= title.size.x, "%s: %s is never broken" % [tag, word])
		check(title.get_line_count() <= 2 and emblem.end.x <= title.get_global_rect().position.x
			and tab.get_global_rect().grow(-2).encloses(title.get_global_rect()) and emblem.position.x >= tab.global_position.x + 3,
			"%s: tab %d holds its emblem and name side by side" % [tag, i])
		var now := [tab.size, tab.global_position.y, size, emblem.size, emblem.position - tab.global_position, title.global_position.x - tab.global_position.x]
		if form.is_empty(): form = now
		check(now == form, "%s: tab %d has the same form as the first (%s, %s)" % [tag, i, now, form])

func check_summary(tag: String) -> void:
	var fac := str(C.picked_faction)
	var blurb: Array = ui._blurb_split(str(C.FACTIONS[fac].blurb))
	check(part("FactionName").text.to_upper() == str(C.FACTIONS[fac].n).to_upper() and part("FactionName").get_line_count() == 1, tag + ": the faction's name on one line")
	check(part("FactionBlurb").text == blurb[0], tag + ": one line on how the fleet fights")
	check(await tip(rect("FactionName").get_center()) == blurb[1], tag + ": the history is on the name's hover")
	var rule: Label = part("FactionRule")
	var whole: String = ui.desk_words(str(C.TB.FAC_RULES[fac].d))
	var said: String = await tip(rect("FactionRule").get_center())
	check(rule.get_line_count() <= 4 and whole.begins_with(rule.text) and rule.text.ends_with("."), "%s: the rule shows whole sentences in four lines or fewer (%d)" % [tag, rule.get_line_count()])
	check(said.begins_with(str(C.TB.FAC_RULES[fac].n)), tag + ": the rule's hover starts with its name")
	if rule.text != whole:
		cut_rules += 1
		check(said.contains(whole), tag + ": a rule cut to four lines is whole on its hover")
	check(said.ends_with(Facts.prices(C, fac)), tag + ": the rule's hover ends with the prices")
	var want: Vector2 = Vector2(244, 152) * ui.k
	check(near(rect("FactionDiagram").size.x, want.x) and near(rect("FactionDiagram").size.y, want.y), "%s: the diagram is 244 by 152 (%s)" % [tag, rect("FactionDiagram").size / ui.k])

func check_cards(tag: String, icon: Variant = null) -> void:
	var mine: Array = C.page.data.mine
	check(cards().size() == 4 and mine.size() == 4 and ui._desk_cards == cards(), tag + ": four admiral cards")
	for i in cards().size():
		var card: Button = cards()[i]
		var id: String = mine[i]
		var fact := Facts.trait_of(C, id)
		var where := "%s %s" % [tag, id]
		var box := card.get_global_rect()
		check(card.get_meta("press_arg", id) == id, where + ": the card is that admiral's own button")
		var title: Label = card.find_child("AdmiralName", true, false)
		check(title != null and title.text == fact.short and title.get_line_count() == 1, where + ": the short name on one line")
		var line := card.find_child("TraitRow", true, false)
		var said := line.find_children("*", "Label", true, false)
		var texts := said.map(func(l): return l.text)
		check(texts == ([fact.words, fact.figure] if fact.figure != "" else [fact.words]), "%s: the trait reads %s" % [where, texts])
		for l: Label in said: check(l.get_line_count() == 1, where + ": the trait never wraps")
		if said.size() == 2:
			var a: Rect2 = said[0].get_global_rect(); var b: Rect2 = said[1].get_global_rect()
			check(near(a.get_center().y, b.get_center().y, 2.0) and b.position.x - a.end.x >= 0 and b.position.x - a.end.x <= 10 * ui.k,
				"%s: the words and the figure share one line (%s, %s)" % [where, a, b])
		var marks := line.find_children("*", "TextureRect", true, false)
		if icon != null: check(marks.size() == (1 if icon else 0), where + ": the trait's icon shows only where there is room")
		var foot: float = title.global_position.y + title.get_theme_font("font").get_ascent(title.get_theme_font_size("font_size"))
		for m in marks: check(m.global_position.y >= foot, "%s: the icon clears the foot of the name (%.1f, %.1f)" % [where, m.global_position.y, foot])
		check(line.get_global_rect().end.x <= box.end.x - 4 * ui.k and line.get_global_rect().end.y <= box.end.y - 3 * ui.k and title.global_position.y >= box.position.y,
			"%s: the words stay inside the frame (%s in %s)" % [where, line.get_global_rect(), box])
		var buy: Button = card.find_child("UnlockAdmiral", true, false)
		check((buy == null) == C.admiralOwned(id), where + ": only a locked admiral has a price")
		if buy != null:
			var lock := buy.get_parent().find_child("lock", false, false)
			check(buy.text.contains(C.numstr(C.ADMIRALS[id].cost)) and (buy.text.ends_with(" Renown") or buy.icon != null), where + ": the price reads as Renown")
			check(lock != null and lock.get_rect().end.y <= buy.position.y + 1 and buy.get_parent().get_global_rect().grow(1).encloses(buy.get_global_rect()),
				where + ": the padlock stands above the price, both on the portrait")

# Where the parts below the summary stand. Nothing here may depend on the faction.
func places() -> Array:
	return cards().map(func(c): return c.get_global_rect()) + ["FactionTabs", "RunOptionsButton", "DeskRight", "LaunchButton"].map(rect)

# ---------------------------------------------------------------- sections
func check_windows() -> void:
	for row: Array in WINDOWS + OTHERS:
		await window(row[0], row[1])
		var tag := "%dx%d %.2f" % [row[0].x, row[0].y, row[1]]
		var stood := []
		for fac: String in C.RUN_FACTIONS:
			await pick_faction(fac)
			var at := tag + " " + fac
			check_fit(at)
			check_tabs(at)
			await check_summary(at)
			check_cards(at, row[7] if row.size() > 2 else null)
			if stood.is_empty(): stood = places()
			check(places() == stood, "%s: another faction moves no admiral, tab or button (%s, %s)" % [at, places(), stood])
		if row.size() == 2: continue
		var k: float = ui.k
		var face: Control = cards()[1].find_child("UnlockAdmiral", true, false).get_parent()
		var seen := [rect("DeskSplit").size.x / k, rect("DeskLeft").size.x / k, rect("DeskRight").size.x / k, cards()[0].size.x / k, cards()[0].size.y / k, face.size.x / k]
		var want := [row[2], row[3], row[4], row[5].x, row[5].y, row[6]]
		# Whole-pixel fonts make the trait up to 2.5 px wider or thinner than the blueprint's, and the portrait takes the rest.
		for i in want.size(): check(near(seen[i], want[i], 2.5 if i == 5 else 1.5), "%s: %s is %.1f, the blueprint says %d" % [tag, ["page", "left", "right", "card width", "card height", "portrait"][i], seen[i], want[i]])
		var grid: bool = row[5].y == 134
		check(cards()[1].global_position.y == cards()[0].global_position.y if grid else cards()[1].global_position.x == cards()[0].global_position.x, tag + (": two by two" if grid else ": four rows"))
	check(cut_rules > 0, "at least one rule is cut to four lines, so its hover row ran (%d)" % cut_rules)

# This page is the New Run page. Each card's hover holds the admiral's full name, passive and Command, and what changes against the pick.
func check_hovers() -> void:
	C.act("title"); C.act("newRunScreen")
	await frames()
	check(part("DeskSplit") != null and part("DeskRight").find_child("LaunchButton", true, false) != null, "New Run opens this page, with Launch on its right half")
	await pick_faction("sunward")
	var before := state()
	var read := 0
	for fac: String in C.RUN_FACTIONS:
		await pick_faction(fac)
		for i in 4:
			var id: String = C.page.data.mine[i]
			var admiral: Dictionary = C.ADMIRALS[id]
			var said: String = await tip(cards()[i].find_child("AdmiralName", true, false).get_global_rect().get_center())
			check(said.begins_with(str(admiral.n) + "\n"), id + ": the card's hover starts with the full name")
			check(said.contains(str(admiral.d)), id + ": the card's hover has the whole passive")
			check(said.contains(str(admiral.cmd.n) + ". " + ui._cmd_text(admiral.cmd, fac)), id + ": the card's hover has the Command and what it does")
			check(said.contains("Against ") == (id != C.picked_admiral), id + ": the card's hover compares every admiral but the pick")
			check(said.contains("Unlock for %s renown" % C.numstr(admiral.cost)) != C.admiralOwned(id), id + ": the card's hover gives the price of a locked admiral")
			read += 1
	check(read == 24, "all 24 admirals' hovers were read (%d)" % read)
	await pick_faction("sunward")
	check(state() == before, "drawing the page changes nothing but the picked faction")

func check_facts() -> void:
	await window(HD, 1.0)
	await pick_faction("sunward")
	check(cards()[0].find_child("TraitRow", true, false).get_child(1).text == "Flank guns" and cards()[0].find_child("TraitRow", true, false).get_child(2).text == "+15%", "Vex reads Flank guns +15%")
	check(cards()[3].find_child("AdmiralName", true, false).text == "Thale" and cards()[3].find_child("UnlockAdmiral", true, false).text == "80 Renown", "Thale costs 80 Renown")
	check((await tip(rect("FactionRule").get_center())).ends_with("Carriers cost 10% more here."), "the Crusade's price note is on the rule's hover")
	await window(HD, 1.3)
	var buy: Button = cards()[3].find_child("UnlockAdmiral", true, false)
	check(buy.text == "80" and buy.icon != null, "a small portrait shows the star and 80")

# RULEBOOK 9.9, with a run in progress behind the desk.
func check_looking() -> void:
	C.newRun("vex", "sunward", {}, false)
	C.admiralScreen()
	check(C.RUN is Dictionary and not C.RUN.fleet.is_empty(), "a run stands behind the desk")
	for row in [[HD, 1.0], [TALL, 1.3]]:
		await window(row[0], row[1])
		for fac: String in C.RUN_FACTIONS:
			await pick_faction(fac)
			var before := state()
			var stood := places()
			var spots := words_on(part("DeskSplit")) + cards() + [part("FactionDiagram")]
			for spot: Control in spots: await point(spot.get_global_rect().get_center())
			check(spots.size() >= 24 and state() == before, "%s: resting on %d parts changes no run, profile, pick or dice" % [fac, spots.size()])
			check(places() == stood, fac + ": a hover moves nothing")
	C.RUN = null

func check_buying() -> void:
	await window(HD, 1.0)
	for size in [[HD, 1.0], [HD, 1.3], [TALL, 1.3]]:
		C.META = C.defaultMeta(); C.META.renown = 45.0
		await window(size[0], size[1])
		check(cards().size() == 4 and part("AdmiralTiles").find_children("lock", "TextureRect", true, false).size() == 3, "a profile changed under the page still draws its padlocks")
		await pick_faction("sunward")
		var tag := "%s %.2f" % size
		var before := state()
		var stood := places()
		var card := card_of("malek")
		var face: Rect2 = card.find_child("UnlockAdmiral", true, false).get_parent().get_global_rect()
		for at: Vector2 in [card.find_child("AdmiralName", true, false).get_global_rect().get_center(), card.find_child("TraitRow", true, false).get_global_rect().get_center(),
				card.get_global_rect().end - Vector2(14, 14) * ui.k, Vector2(face.get_center().x, face.position.y + face.size.y * 0.2)]:
			await click(at)
			check(state() == before, "%s: a plain click on a locked card at %s buys nothing" % [tag, at])
		await click(card_of("thale").find_child("UnlockAdmiral", true, false).get_global_rect().get_center())
		check(state() == before and card_of("thale").find_child("UnlockAdmiral", true, false).disabled, tag + ": a price above your Renown does nothing")
		check(await tip(card_of("malek").find_child("UnlockAdmiral", true, false).get_global_rect().get_center()) == "Unlock Oath-Captain Torben Hark for 30 Renown.\nYou have 45 Renown.",
			tag + ": the price's hover says what you hold (%s)" % await tip(card_of("malek").find_child("UnlockAdmiral", true, false).get_global_rect().get_center()))
		await click(card_of("malek").find_child("UnlockAdmiral", true, false).get_global_rect().get_center())
		check(C.admiralOwned("malek") and float(C.META.renown) == 15.0 and C.picked_admiral == "malek", tag + ": the price buys the admiral once and picks them")
		check(card_of("malek").find_child("UnlockAdmiral", true, false) == null and card_of("malek").get_meta("t3_picked", false) and places() == stood, tag + ": the bought card is open, picked and in its place")
		check(card_of("ashgrove").find_child("UnlockAdmiral", true, false).disabled, tag + ": the next price is now out of reach")
		await click(card_of("vex").get_global_rect().get_center())
		check(C.picked_admiral == "vex" and float(C.META.renown) == 15.0, tag + ": a plain click on an owned card picks it")

func check_keys() -> void:
	C.META = C.defaultMeta(); C.META.renown = 45.0
	for row in [[HD, 1.0, 0], [HD, 1.0, 3], [TALL, 1.3, 3]]:
		C.META.stats.runs = row[2]   # Lineage is there from the first finished run on
		await window(row[0], row[1])
		await pick_faction("sunward")
		var want := ["pickFaction:sunward", "pickFaction:meridian", "pickFaction:hullbreakers", "pickFaction:chorus", "pickFaction:glasswrights", "pickFaction:eclipse",
			"pickAdmiral:vex", "buyAdmiral:malek", "buyAdmiral:ashgrove", "buyAdmiral:thale", "title:", "RunOptionsButton:", "startRun:"]
		if row[2] > 0: want.insert(12, "lineage:vex")
		part("FactionTabs").get_child(0).grab_focus()
		var walk := []
		for i in want.size():
			var on := root.gui_get_focus_owner()
			walk.append(str(on.get_meta("press_act", on.name)) + ":" + str(on.get_meta("press_arg", "")))
			await key(KEY_TAB)
		check(walk == want, "Tab walks the tabs, the cards, the prices, Back, Run options, Lineage and Launch (%s)" % [walk])
		check(root.gui_get_focus_owner() == part("FactionTabs").get_child(0), "Tab comes round from Launch to the first tab")
	part("DeskRight").find_children("*", "Button", true, false).filter(func(b): return b.get_meta("press_act", "") == "lineage")[0].grab_focus()
	await key(KEY_ENTER)
	check(C.page.kind == "lineage", "Enter on Lineage opens the admiral's tree")
	C.act("newRunScreen")
	await frames()
	part("FactionTabs").get_child(3).grab_focus()
	await key(KEY_ENTER)
	check(C.picked_faction == "chorus" and root.gui_get_focus_owner() == part("FactionTabs").get_child(3), "Enter on a tab picks that faction and keeps the ring there")
	await pick_faction("sunward")
	card_of("malek").find_child("UnlockAdmiral", true, false).grab_focus()
	await key(KEY_ENTER)
	check(C.admiralOwned("malek") and C.picked_admiral == "malek" and float(C.META.renown) == 15.0, "Enter on a price buys that admiral")
	check(root.gui_get_focus_owner() != null and part("DeskSplit").is_ancestor_of(root.gui_get_focus_owner()), "the keys stay on the page after a purchase")
	card_of("vex").grab_focus()
	await key(KEY_SPACE)
	check(C.picked_admiral == "vex", "Space on an owned card picks it")

# The longest summary the options can make, then the drawer over the page.
# The summary's words change on a pick, and no part of the page moves with them. Only the split of the footer's own row may.
func check_options() -> void:
	var heat: Array = C.HEAT.keys()
	var held := func(): return places().filter(func(at): return at != rect("RunOptionsButton")) + [Vector2(rect("RunOptionsButton").position.y, rect("RunOptionsButton").end.y)]
	C.META.admirals.merge({"malek": true}, true)
	C.META.mastery.merge({"vex": float(C.TB.LINEAGE_XP[3]), "malek": float(C.TB.LINEAGE_XP[3])}, true)
	for row: Array in WINDOWS + OTHERS:
		await window(row[0], row[1])
		C.act("pickFaction", "sunward"); C.act("pickAdmiral", "vex")
		C.run_opt = {"alt": false, "cmdAlt": false, "heat": []}; C.map_trial_choice = false; ui._dirty = true
		await frames()
		var tag := "%s %.2f" % [row[0], row[1]]
		check(part("RunOptionsButton").text == "Run options", tag + ": no summary with nothing chosen")
		var stood: Array = held.call()
		C.run_opt = {"alt": true, "cmdAlt": true, "heat": heat}; C.map_trial_choice = true; ui._dirty = true
		await frames()
		var button: Button = part("RunOptionsButton")
		check_fit(tag + " long options")
		for word in ["alternate fleet", "alternate Command", "Threat ", "experimental"]: check(button.text.contains(word), "%s: the summary names %s (%s)" % [tag, word, button.text])
		var size := button.get_theme_font_size("font_size")
		var room: Vector2 = button.size - button.get_theme_stylebox("normal").get_minimum_size()
		var need: Vector2 = button.get_theme_font("font").get_multiline_string_size(T3.title_case(button.text), HORIZONTAL_ALIGNMENT_LEFT, room.x, size)
		check(need.y <= button.size.y - 4 and need.x <= room.x + 1, "%s: the whole summary fits its button (%s in %s)" % [tag, need, button.size])
		var back: Button = button.get_parent().get_child(0)
		check(back.size.x >= 100 * ui.k and back.get_global_rect().end.x <= button.global_position.x, tag + ": Back keeps its room")
		check(held.call() == stood, "%s: the longest options move nothing (%s, %s)" % [tag, held.call(), stood])
		# Another admiral starts from their own fleet and Command, so two of the options go.
		for chosen: Array in [[heat, true], [heat.slice(0, 1), true], [[], true], [[], false]]:
			C.act("pickAdmiral", "vex"); C.act("optAlt", "1"); C.act("optCmd", "1")
			C.run_opt.heat = chosen[0].duplicate(); C.map_trial_choice = chosen[1]; ui._dirty = true
			await frames()
			check(C.run_opt.alt and C.run_opt.cmdAlt and part("RunOptionsButton").text.contains("alternate fleet, alternate Command") and held.call() == stood, "%s: Vex's own options move nothing (%s)" % [tag, part("RunOptionsButton").text])
			await click(card_of("malek").get_global_rect().get_center())
			check(C.picked_admiral == "malek" and not C.run_opt.alt and not C.run_opt.cmdAlt and not part("RunOptionsButton").text.contains("alternate"), "%s: a click on Hark drops the two (%s)" % [tag, part("RunOptionsButton").text])
			check(held.call() == stood, "%s: and moves nothing (%s, %s)" % [tag, held.call(), stood])
	C.run_opt = {"alt": false, "cmdAlt": false, "heat": []}; C.map_trial_choice = false

func check_drawer() -> void:
	for row in [[HD, 1.0], [TALL, 1.3]]:
		await window(row[0], row[1])
		await pick_faction("sunward")
		var stood := places()
		var before := state()
		await click(rect("RunOptionsButton").get_center())
		check(ui.desk_opts_open and part("RunOptionsDrawer") != null and places() == stood, "Run options opens its drawer over a page that stays put")
		check(part("RunOptionsDrawer").is_ancestor_of(root.gui_get_focus_owner()), "the drawer takes the keys")
		await click(rect("FactionTabs").position + Vector2(8, 8))
		check(not ui.desk_opts_open and part("RunOptionsDrawer") == null and state() == before, "a click on the dimmed page closes the drawer and picks nothing")
		check(root.gui_get_focus_owner() == part("RunOptionsButton"), "the keys go back to Run options")
		await key(KEY_ENTER)
		check(ui.desk_opts_open, "Enter opens the drawer again")
		await key(KEY_ESCAPE)
		check(not ui.desk_opts_open and C.page.kind == "admiral" and state() == before, "Esc closes the drawer and stays on the desk")

func check_title() -> void:
	var earned: String = story.career.titles_data.titles[0].id
	for row in [[HD, 1.0], [HD, 1.3], [TALL, 1.3]]:
		await window(row[0], row[1])
		for fac: String in C.RUN_FACTIONS:
			story.career.P.admirals = {}
			await pick_faction(fac)
			var stood := places()
			var ids: Array = C.page.data.mine
			for id: String in ids: story.career.P.admirals[id] = {"last_title": earned}
			ui._dirty = true
			await frames()
			for id: String in ids:
				var full: String = story.titled_name(id)
				var name_at: Rect2 = card_of(id).find_child("AdmiralName", true, false).get_global_rect()
				check(full.length() > str(C.ADMIRALS[id].n).length() and (await tip(name_at.get_center())).begins_with(full + "\n"), "%s: the earned title leads the hover (%s)" % [id, full])
			check_fit("%s titled" % fac)
			check_cards("%s titled" % fac)
			check(places() == stood, "%s %.2f %s: an earned title moves nothing (%s, %s)" % [row[0], row[1], fac, places(), stood])
		# With every admiral titled, no pick moves the page either.
		for id: String in C.ADMIRALS: story.career.P.admirals[id] = {"last_title": earned}
		var titled := []
		for fac: String in C.RUN_FACTIONS:
			await pick_faction(fac)
			for id: String in C.page.data.mine:
				if not C.admiralOwned(id): continue
				await click(card_of(id).get_global_rect().get_center())
				if titled.is_empty(): titled = places()
				check(C.picked_admiral == id and places() == titled, "%s %.2f %s titled: a click on them moves nothing (%s, %s)" % [row[0], row[1], id, places(), titled])
	story.career.P.admirals = {}

func check_profiles() -> void:
	await window(TALL, 1.3)
	C.META = C.defaultMeta()
	await pick_faction("sunward")
	check(ui._desk_fresh() and card_of("malek").find_child("UnlockAdmiral", true, false).disabled, "a fresh profile owns one admiral and no Renown")
	for n in words_on(part("DeskSplit")): check(not n.text.to_lower().contains("mastery") and not n.text.to_lower().contains("lineage"), "a fresh profile reads nothing of Mastery or Lineage")
	var stood := places()
	C.META.stats.runs = 9; C.META.renown = 12345.0
	for id in C.ADMIRALS: C.META.mastery[id] = 999.0
	ui._dirty = true
	await frames()
	check(not ui._desk_fresh() and places() == stood, "a long career moves nothing")
	check_fit("a long career")
	C.playtest_default = true
	C.admiralScreen()
	await frames()
	check(part("DeskSplit").find_children("UnlockAdmiral*", "Button", true, false).is_empty() and places() == stood, "with every admiral open no price shows and nothing moves")
	check_cards("every admiral open")
	C.playtest_default = false

func check_motion() -> void:
	await window(HD, 1.0)
	await pick_faction("eclipse")
	var still: Control = part("DeskDiagram")
	check(still.beat == 1.0 and not still.is_processing(), "Reduce Motion keeps the diagram on its last pose")
	prefs.settings.reduce_motion = false
	await pick_faction("chorus")
	check(part("DeskDiagram").is_processing() and part("DeskDiagram").fac == "chorus", "with motion on, the picked faction's move plays")
	# The price is a kit button: the box it draws under the pointer lights up over a few frames.
	C.META = C.defaultMeta(); C.META.renown = 45.0
	await pick_faction("sunward")
	var buy: Button = card_of("malek").find_child("UnlockAdmiral", true, false)
	var tint: Color = buy.get_theme_stylebox("hover").modulate_color
	await point(rect("FactionBlurb").position)
	buy.mouse_entered.emit()
	check(buy.has_meta("hover_tween") and buy.get_theme_stylebox("hover").modulate_color.v < tint.v - 0.1, "the price's own hover box plays the kit's hover")
	await create_timer(0.3).timeout
	check(not buy.has_meta("hover_tween") and buy.get_theme_stylebox("hover").modulate_color.is_equal_approx(tint), "and comes back to its full colour")
	prefs.settings.reduce_motion = true
	await click(rect("RunOptionsButton").position - Vector2(40, -20) * ui.k)
	check(C.page.kind != "admiral" and part("DeskSplit") == null, "Back leaves the desk")

func run() -> void:
	root.content_scale_size = Vector2i.ZERO
	prefs = Prefs.new(); prefs.name = "Main"; root.add_child(prefs)
	await build(false)
	for row in [["every window and faction", check_windows], ["the page and its cards' hovers", check_hovers], ["typed figures", check_facts], ["looking changes nothing", check_looking],
			["buying an admiral", check_buying], ["the keys", check_keys], ["the longest options", check_options], ["the drawer", check_drawer],
			["an earned title", check_title], ["fresh and long profiles", check_profiles], ["motion and Back", check_motion]]:
		await row[1].call()
		section(row[0])
	check(done == SECTIONS, "all %d sections finished (%d)" % [SECTIONS, done])
	Scale.set_player(1.0)
	ui.get_parent().queue_free()
	prefs.queue_free()
	await frames()
	load("res://render/static_caches.gd").clear_all()
	print("desk_split_check: %d checks, %d failures" % [checks, fails])
	quit(0 if fails == 0 else 1)
