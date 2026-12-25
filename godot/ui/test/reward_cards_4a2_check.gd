extends SceneTree
## Issue 4545 (Refs 4366): the 78 rewards of REWARD_FACE and the 24 of RELIC_CARDS as the player meets them, on the real
## screens, at four windows by three UI scales:
##   1. Cards: every protocol (Common, Rare and Epic), perk, refit and piece of salvage wears its own marks (one large one,
##      and a heavy small one in the corner when its row names one), with no letter in the well. Its figure stands whole over
##      the whole of its unit ("+1" over "fleet CP"), its short line is one uncut line, its hover holds the whole rule, and
##      it says 24 words or fewer. Marks, names, lines, figures and digits each stand on one column.
##   2. Salvage off the cards: the payment pick and the late market say "figure. short line" with the rule on the hover, and
##      the build strip wears the card's mark, heavy, with no letter.
##   3. Keys: Tab and the digits put a card's whole rule in sight, inside the window, and leaving the card or a click takes
##      it away. The payment pick and the late market's Buy do the same.
## Then planted faults that the same measuring must catch, among them the old card's cut unit ("fleet" for "fleet CP").
## Run: godot --headless --path godot --script res://ui/test/reward_cards_4a2_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Story := preload("res://story/story.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")
const RewardCard := preload("res://ui/campaign/reward_card.gd")
const RewardFace := preload("res://ui/campaign/reward_face.gd")
const BuildStrip := preload("res://ui/campaign/build_strip.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const WINDOWS := [Vector2i(1024, 768), Vector2i(1280, 1024), Vector2i(1920, 1080), Vector2i(2560, 1440)]
const SCALES := [1.0, 1.15, 1.3]
const REWARDS := {"boon": 47, "perk": 14, "refit": 17, "relic": 24}
const CARDS := 47 * 3 + 14 + 17 + 24   # at each window and scale
const MAX_WORDS := 24
const WHOLE := {"boon:i_line": "hull loss", "boon:s_ion": "to shields", "boon:s_regen": "of pool", "boon:a_long": "best range",
	"boon:r_jink": "enemy aim", "boon:i_wall": "hex reach", "boon:L_iron": "hull left", "boon:L_star": "to hit", "relic:ledger2": "fleet CP"}

var C: Campaign
var ui: CampaignUI
var k := 1.0
var checks := 0
var fails := 0
var measured := 0
var units := {}   # reward -> the unit its card prints (a protocol as a Common)


func _init() -> void:
	Guard.arm(self, "reward_cards_4a2_check", 420.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		print("FAIL: " + what)


func _frames(n := 4) -> void:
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
	_new_run("sunward")
	var held := {"boon": C.BOONS, "perk": C.PERKS, "refit": C.MODULES, "relic": C.RELICS}
	check(held.keys().all(func(f): return held[f].size() == REWARDS[f]), "the tables hold 47 protocols, 14 perks, 17 refits and 24 pieces of salvage")
	for window: Vector2i in WINDOWS:
		for scale: float in SCALES:
			root.size = window
			UiScale.set_player(scale)
			ui._rescale()
			k = ui.k
			var tag := "at %dx%d, %.2f" % [window.x, window.y, scale]
			var before := measured
			await _check_cards(tag)
			check(measured - before == CARDS, "%s: %d of %d cards were measured" % [tag, measured - before, CARDS])
			await _check_salvage(tag)
			await _check_keys(tag)
	for id: String in WHOLE: check(units.get(id, "") == WHOLE[id], "%s prints its whole unit, \"%s\" (got \"%s\")" % [id, WHOLE[id], units.get(id, "")])
	check(C.relicFigure("ledger2") == "+1 fleet CP", "the Black Fleet Ledger is worth +1 fleet CP")
	await _check_chorus()
	await _check_planted_faults()
	C.modal_d = null
	ui.queue_free()
	story.queue_free()
	await _frames()
	UiScale.set_player(1.0)
	StaticCaches.clear_all()
	print("%s: reward cards, %d cards measured: %d of %d checks failed" % ["PASS" if fails == 0 else "FAIL", measured, fails, checks])
	quit(1 if fails > 0 else 0)


func _new_run(fac: String) -> void:
	var admiral: String = C.ADMIRALS.keys().filter(func(a): return str(C.ADMIRALS[a].get("fac", "")) == fac)[0]
	C.META = C.defaultMeta()
	C.META["admirals"][admiral] = true
	C.META["opts"]["playtestAll"] = false
	C.modal_d = null
	C.seed_rng(4545)
	C.newRun(admiral, fac)
	C.modal_d = null
	C.RUN["fleet"] = C.RUN["fleet"].slice(0, 1)
	C.mapScreen()


func _shown(top: Node, called := "*", kind := "") -> Array:
	return top.find_children(called, kind, true, false).filter(func(n): return n.is_visible_in_tree() and not n.is_queued_for_deletion())


func _tagged(top: Node, act: String) -> Array:
	return _shown(top, "*", "Control").filter(func(c): return c.get_meta("press_act", "") == act)


func _one_line(text: String) -> String:
	return text.replace("\n", " ").replace("\u00a0", " ")


func _said(words: Control) -> String:
	return _one_line(words.get_parsed_text() if words is RichTextLabel else words.text)


# Every value within a pixel of the first. Nothing to compare is a failure, not a pass.
func _same(values: Array) -> bool:
	return not values.is_empty() and values.all(func(v): return absf(float(v) - float(values[0])) <= 1.0)


# ---------------------------------------------------------------- the dialogs

func _face(id: String, rarity := 0) -> Dictionary:
	var family := id.get_slice(":", 0)
	return RewardCard.relic(C, id.get_slice(":", 1)) if family == "relic" else RewardFace.of(C, family, id.get_slice(":", 1), rarity)


func _offer_boons(ids: Array, rarity: int) -> void:
	C.modal_d = null
	C.RUN["reward"] = {"kind": "elite", "stage": "pick", "rw": {"k": "boon", "p": C.BOONS[ids[0]]["p"]},
		"boonOffer": ids.map(func(id): return {"id": id, "r": rarity})}
	C.show_page("battle", {}, [])
	C.resumeReward()
	C.toasts.clear()


func _offer_relics(ids: Array) -> void:
	C.show_modal("relic", {"opts": ids, "boss": true}, ids.map(func(r): return ["takeRelic", r, 1]))


func _check_cards(tag: String) -> void:
	for rarity in 3:
		_offer_boons(C.BOONS.keys(), rarity)
		await _measure(C.BOONS.keys().map(func(id): return "boon:" + id), rarity, "%s rarity %d" % [tag, rarity])
	var ship: Dictionary = C.RUN["fleet"][0]
	ship["cap"]["offer"] = C.PERKS.keys()
	C.show_modal("promotions", {"ships": [ship]}, C.PERKS.keys().map(func(p): return ["takePerk", str(ship["uid"]) + ":" + p, 1]))
	await _measure(C.PERKS.keys().map(func(id): return "perk:" + id), 0, tag)
	var refits: Array = C.MODULES.keys()
	C.show_modal("mod", {"opts": refits}, refits.map(func(m): return ["takeMod", m, 1]))
	await _measure(refits.map(func(id): return "refit:" + id), 0, tag)
	_offer_relics(C.RELICS.keys())
	await _measure(C.RELICS.keys().map(func(id): return "relic:" + id), 0, tag)


func _measure(ids: Array, rarity: int, tag: String) -> void:
	await _frames()
	var cards := _shown(ui.modal_box, "*", "PanelContainer").filter(func(c): return c.has_meta("reward_card"))
	check(cards.size() == ids.size(), "%s %s: %d cards on the screen (%d)" % [ids[0], tag, ids.size(), cards.size()])
	if cards.size() != ids.size(): return
	for i in cards.size():
		var bad := _card_problems(cards[i], _face(ids[i], rarity))
		check(bad.is_empty(), "%s %s: %s" % [ids[i], tag, "; ".join(bad)])
		if rarity == 0: units[ids[i]] = " ".join(_shown(cards[i].find_child("RewardStat", true, false), "*", "Label").slice(1).map(func(l): return l.text))
		measured += 1
	var left := func(c: Control) -> float: return c.global_position.x
	var right := func(c: Control) -> float: return c.get_global_rect().end.x
	for column: Array in [["RewardMark", left], ["RewardName", left], ["RewardEffect", left], ["RewardRail", left], ["RewardFigure", right], ["keycap", right]]:
		var stack: Array = cards.slice(0, 9).map(func(c): return column[1].call(c.find_child(column[0], true, false)))   # nine cards have a digit, and no dialog in the game offers more
		check(_same(stack), "%s %s: every %s stands on one line" % [ids[0], tag, column[0]])


# Everything wrong with one card, in words; empty when it is right. The planted faults below run through this too.
func _card_problems(card: Control, face: Dictionary) -> PackedStringArray:
	var bad := PackedStringArray()
	var well: Control = card.find_child("RewardMark", true, false)
	if not _shown(well, "*", "Label").is_empty(): bad.append("a letter stands in the mark's well")
	var marks := well.get_children()
	if marks.is_empty() or marks[0].get_meta("reward_mark", "") != face["icon"] or not _mark_fits(marks[0], well, RewardCard.HERO): bad.append("the large mark is not %s" % face["icon"])
	if (marks.size() == 2) != (face["on"] != "") or marks.size() > 2: bad.append("%d marks, with \"%s\" in the corner" % [marks.size(), face["on"]])
	elif marks.size() == 2 and (marks[1].get_meta("reward_mark", "") != face["on"] or marks[1].texture != Icons.glyph(face["on"], true) or not _mark_fits(marks[1], well, RewardCard.CORNER)):
		bad.append("the corner mark is not a heavy %s" % face["on"])
	var stat: Control = card.find_child("RewardStat", true, false)
	var figure: Array = _shown(stat, "*", "Label")
	if " ".join(figure.map(func(l): return l.text)) != face["figure"]: bad.append("the figure reads \"%s\", not \"%s\"" % [" ".join(figure.map(func(l): return l.text)), face["figure"]])
	if not figure.all(_whole): bad.append("the figure is cut")
	var rail: Control = card.find_child("RewardRail", true, false)
	if rail.size.x > T3.px(RewardCard.RAIL, k) + 1.0 or not card.get_global_rect().encloses(rail.get_global_rect()): bad.append("the figure's column is %d px, over %d" % [rail.size.x, T3.px(RewardCard.RAIL, k)])
	var words: Control = card.find_child("RewardEffect", true, false)
	if _said(words) != face["short"]: bad.append("the line reads \"%s\"" % _said(words))
	if words.get_line_count() != 1 or not _whole(words): bad.append("the short line is not one whole line (%d)" % words.get_line_count())
	if _one_line(card.tooltip_text) != _one_line(face["hover"]): bad.append("the hover reads \"%s\"" % card.tooltip_text)
	var count := 0
	for l in _shown(card, "*", "Label") + _shown(card, "*", "RichTextLabel"):
		if l.name != "RewardWho" and not l.get_parent().get_parent().has_meta("refit_changes") and l.get_meta("text_role", "") != "": count += _said(l).split(" ", false).size()
	if count + figure.size() + 1 > MAX_WORDS: bad.append("%d words on the card" % count)
	return bad


func _mark_fits(mark: Control, well: Control, side: float) -> bool:
	return minf(mark.size.x, mark.size.y) >= T3.px(side, k) and well.get_global_rect().encloses(mark.get_global_rect())


# The text is all there: at the readable floor or over it, and no wider than the room it has.
func _whole(l: Control) -> bool:
	var rich := l is RichTextLabel
	var font_size: int = l.get_theme_font_size("normal_font_size" if rich else "font_size")
	var wide: float = l.get_theme_font("normal_font" if rich else "font").get_string_size(_said(l), HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	return font_size >= T3.px(UiScale.MIN_TEXT, k) and wide <= l.size.x + 1.0


# ---------------------------------------------------------------- salvage off the cards

func _check_salvage(tag: String) -> void:
	var all: Array = C.RELICS.keys()
	C.modal_d = null
	C.RUN["relics"] = all.duplicate()
	C.RUN["boons"] = C.BOONS.keys().map(func(id): return {"id": id, "r": 0})
	C.cur_event = C.TB["EVENTS"][0]
	C.relic_pick_modal(0)
	await _frames()
	var picks := _tagged(ui.modal_box, "eventChoice")
	check(picks.size() == all.size(), "%s: every piece can be paid (%d)" % [tag, picks.size()])
	for i in mini(picks.size(), all.size()):
		var lines := _shown(picks[i], "*", "Label").filter(func(l): return l.get_meta("text_role", "") == "consequence")
		check(lines.size() == 1 and lines[0].text == C.relicFigure(all[i]) + ". " + C.relicShort(all[i]), "%s: the payment pick says %s in one line (%s)" % [tag, all[i], lines.map(func(l): return l.text)])
		check(lines.all(_whole) and _one_line(picks[i].tooltip_text) == _rule(all[i]), "%s: %s is whole, its rule on the hover" % [tag, all[i]])
	C.modal_d = null
	C.RUN["sector"] = 3
	C.RUN["credits"] = 9000
	C.RUN["relics"] = []
	C.shipyardScreen({"id": "SY", "type": "shipyard", "stock": {"hulls": ["penitent"], "cap": [], "mods": [], "sold": [],
		"late": {"relics": all, "bought": C.TB["LATE_SHOP"]["skip"].duplicate(), "cp": false}}})
	ui.render()
	await _frames()
	var yard: Control = ui.page_box.get_children().filter(func(p): return "inspector_scroll" in p and not p.is_queued_for_deletion())[0]
	yard._set_tab("market")
	await _frames()
	for id: String in all:
		var says: Array = _shown(yard, "*", "Label").filter(func(l): return l.text == C.relicFigure(id) + ". " + C.relicShort(id))
		check(says.size() == 1 and _one_line(says[0].tooltip_text) == _rule(id) and says[0].mouse_filter != Control.MOUSE_FILTER_IGNORE, "%s: the late market sells %s in one line, its rule on the hover" % [tag, id])
	for id: String in [all[0], "quiet", all[-1]]:   # the first at the top of the list, the last scrolled to its foot
		var buy: Array = _tagged(yard, "lateBuy").filter(func(b): return b.get_meta("press_arg", "") == "relic:" + id)
		check(buy.size() == 1, "%s: the late market sells %s" % [tag, id])
		if buy.size() != 1: continue
		buy[0].grab_focus()
		await _frames(3)
		var said: Label = _shown(yard, "*", "Label").filter(func(l): return l.text == C.relicFigure(id) + ". " + C.relicShort(id))[0]
		check(_keys_problem(buy[0], _rule(id), said) == "", "%s: Buy %s on the keys: %s" % [tag, id, _keys_problem(buy[0], _rule(id), said)])
		check(buy[0].find_children("*", "Label", true, false).is_empty(), tag + ": the Buy button holds no words but its own")
	C.RUN["relics"] = all.duplicate()
	var strip := BuildStrip.make(C, k, false, 99)
	root.add_child(strip)
	await _frames(2)
	var want: Array = C.BOONS.keys().map(func(id): return [RewardFace.of(C, "boon", id)["icon"], C.BOONS[id]["n"], C.BOON_D[id][0]]) \
		+ all.map(func(id): return [C.relicIcon(id), C.relicName(id), C.relicDesc(id)])
	var badges := _shown(strip, "*", "PanelContainer").filter(func(b): return b.tooltip_text != "")
	check(badges.size() == want.size() and _shown(strip, "*", "Label").size() == 2, "%s: the build strip has %d badges and no letter (%d)" % [tag, want.size(), badges.size()])
	for i in mini(badges.size(), want.size()):
		var mark: Control = badges[i].get_child(0)
		check(mark.get_meta("reward_mark", "") == want[i][0] and mark.size.x >= T3.px(RewardCard.CORNER, k) and (not mark is TextureRect or mark.texture == Icons.glyph(want[i][0], true)),
			"%s: %s wears a heavy %s on the strip" % [tag, want[i][1], want[i][0]])
		check(badges[i].tooltip_text.begins_with(want[i][1]) and _one_line(badges[i].tooltip_text).ends_with(" " + want[i][2]), "%s: %s says its name, then its rule" % [tag, want[i][1]])
	strip.free()
	C.RUN["relics"] = []
	C.RUN["boons"] = []


func _rule(id: String) -> String:
	return C.relicDesc(id) + " " + C.relicFlavour(id)


# ---------------------------------------------------------------- the keys

func _press(code: Key) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.pressed = pressed
		root.push_input(e)
	await _frames(3)


# What a player on the keys cannot read of the control they are on; "" when its whole rule is in sight. by: the control
# that holds the rule, when it is not this one.
func _keys_problem(on: Control, rule: String, by: Control = null) -> String:
	if root.gui_get_focus_owner() != on: return "the keys are not on it"
	var full := _shown(root, "RewardFull*")
	if full.size() != 1 or full[0].get_parent() != (on if by == null else by): return "%d rules in sight" % full.size()
	var words: Label = full[0].find_children("*", "Label", true, false)[0]
	if _one_line(words.text) != rule: return "it reads \"%s\"" % words.text
	if not Rect2(Vector2.ZERO, Vector2(root.size)).encloses(full[0].get_global_rect()): return "it leaves the window (%s)" % full[0].get_global_rect()
	if words.get_visible_line_count() < words.get_line_count() or words.get_theme_font_size("font_size") < T3.px(UiScale.MIN_TEXT, k): return "it is cut"
	return "" if not full[0].get_global_rect().intersects(on.get_global_rect()) else "it covers its own card"


func _check_keys(tag: String) -> void:
	# The three longest rules in the game, in one real offer.
	var ids: Array = C.BOONS.keys()
	ids.sort_custom(func(a, b): return C.BOON_D[a][2].length() > C.BOON_D[b][2].length())
	ids = ids.slice(0, 3)
	_offer_boons(ids, 2)
	await _frames()
	var cards := _tagged(ui.modal_box, "takeBoon")
	var bar: VScrollBar = ui._modal_scroll.get_v_scroll_bar()
	check(cards.size() == 3 and bar.max_value <= bar.page + 1.0, "%s: three protocols fit without scrolling (%d in %d)" % [tag, bar.max_value, bar.page])
	check(_shown(root, "RewardFull*").is_empty(), tag + ": no rule is open before a key is pressed")
	for i in cards.size():
		for _step in 6:   # from the button at the foot, round to the first card and on
			await _press(KEY_TAB)
			if root.gui_get_focus_owner() == cards[i]: break
		check(_keys_problem(cards[i], C.BOON_D[ids[i]][2]) == "", "%s: Tab to %s: %s" % [tag, ids[i], _keys_problem(cards[i], C.BOON_D[ids[i]][2])])
	await _press(KEY_1)
	check(_keys_problem(cards[0], C.BOON_D[ids[0]][2]) == "", "%s: the digit 1: %s" % [tag, _keys_problem(cards[0], C.BOON_D[ids[0]][2])])
	ui._pick.commit.grab_focus()
	await _frames(2)
	check(_shown(root, "RewardFull*").is_empty(), tag + ": leaving the cards takes the rule away")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = cards[1].get_global_rect().get_center()
	click.global_position = click.position
	for pressed in [true, false]:
		click.pressed = pressed
		Input.parse_input_event(click.duplicate())
		Input.flush_buffered_events()
		await _frames(2)
	check(ui._pick.at == 1 and _shown(root, "RewardFull*").is_empty(), "%s: a click picks its card and opens no second hover (%d)" % [tag, ui._pick.at])
	C.RUN["relics"] = ["ledger2", "coolant"]
	C.modal_d = null
	C.relic_pick_modal(0)
	await _frames()
	await _press(KEY_2)
	var pick: Control = _tagged(ui.modal_box, "eventChoice")[1]
	check(_keys_problem(pick, _rule("coolant")) == "", "%s: the payment pick on the keys: %s" % [tag, _keys_problem(pick, _rule("coolant"))])
	C.RUN["relics"] = []


# The Chorus are paid in biomass, a longer word than credits.
func _check_chorus() -> void:
	_new_run("chorus")
	_offer_relics(["ledger", "salvage"])
	await _measure(["relic:ledger", "relic:salvage"], 0, "as the Chorus")
	check(units["relic:ledger"] == "biomass" and units["relic:salvage"] == "biomass", "the Chorus read biomass, whole")
	_new_run("sunward")


# ---------------------------------------------------------------- the check can fail

func _check_planted_faults() -> void:
	C.modal_d = null
	ui.render()
	var row := VBoxContainer.new()
	row.size.x = T3.px(820, k)
	root.add_child(row)
	var ledger := _face("relic:ledger2")
	var ion := _face("boon:s_ion")
	# [the fault, the face the card should show, the spec it is built from, a change to the built card, the words that must come back]
	var plants := [
		["the old cut unit", ledger, {}, func(c): c.find_child("RewardStat", true, false).get_child(1).text = "fleet CP".get_slice(" ", 0), "the figure reads \"+1 fleet\""],
		["a letter for a mark", ion, {"mark": RewardCard.badge("core", k, Color.WHITE, "V")}, Callable(), "a letter stands"],
		["a lost corner mark", ion, {"mark": RewardCard.badge(ion["icon"], k, Color.WHITE)}, Callable(), "1 marks, with \"bolt\""],
		["a thin corner mark", ion, {}, func(c): c.find_child("RewardCorner", true, false).texture = Icons.glyph("bolt"), "not a heavy bolt"],
		["another mark", ion, {"mark": RewardCard.badge("lance", k, Color.WHITE, "", "bolt")}, Callable(), "the large mark is not battery"],
		["the whole rule on the card", ion, {"effect": ion["hover"] + " " + ion["hover"]}, Callable(), "not one whole line"],
		["a hover with the short line", ion, {"tip": ion["short"]}, Callable(), "the hover reads"],
		["a unit too wide for its column", ion.merged({"figure": "+100% displacement rating"}, true), {"figure": "+100% displacement rating"}, Callable(), "the figure's column is"],
	]
	for plant: Array in [["no fault", ion, {}, Callable(), ""], ["no fault", ledger, {}, Callable(), ""]] + plants:
		var spec := RewardCard.dress(plant[1], k, Color.WHITE)
		if plant[2].has("mark"): spec["mark"].free()
		var card := RewardCard.make(k, spec.merged(plant[2], true).merged({"name": "Planted", "key": "1"}))
		row.add_child(card)
		if plant[3].is_valid(): plant[3].call(card)
		await _frames(3)
		var bad := "; ".join(_card_problems(card, plant[1]))
		check(bad == "" if plant[4] == "" else bad.contains(plant[4]), "planted: %s is caught (\"%s\")" % [plant[0], bad])
		card.free()
	var silent := RewardCard.make(k, RewardCard.dress(ion, k, Color.WHITE).merged({"name": "Planted"}))
	row.add_child(silent)
	silent.grab_focus()
	silent.find_child("RewardFull", true, false).hide()
	await _frames(2)
	check(_keys_problem(silent, ion["hover"]) == "0 rules in sight", "planted: a card that only the mouse can read is caught (\"%s\")" % _keys_problem(silent, ion["hover"]))
	row.free()
