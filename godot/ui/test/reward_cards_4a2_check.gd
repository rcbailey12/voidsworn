extends SceneTree
## Issues 4545 and 4595 (Refs 4366): the 78 rewards of REWARD_FACE and the 24 of RELIC_CARDS as the player meets them, on
## the real screens, at four windows by three UI scales:
##   1. Cards: every protocol (at all four rarities), perk, refit and piece of salvage wears its own marks (one large one,
##      and a heavy small one in the corner when its row names one), with no letter in the well. Its digit stands alone in a
##      gutter at the left. Its figures are one or two of the kit's framed pills at the right, whole, in their own tones and
##      clear of everything. Its short line is one uncut line, or is not there. Its hover holds the whole rule, and it says 24
##      words or fewer. Digits, marks, names, lines and pills each stand on one column.
##   2. Salvage off the cards: the payment pick and the late market say the pills and the line in words, with the rule on the
##      hover, and the build strip wears the card's mark, heavy, with no letter.
##   3. Keys: Tab and the digits put a card's whole rule in sight in every reward dialog and at the late market's Buy, inside
##      the window and clear of the card and of every button. A click, a hover, leaving the card or scrolling it out of
##      sight takes the rule away, and the next key brings it back.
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
const RewardPick := preload("res://ui/campaign/reward_pick.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const WINDOWS := [Vector2i(1024, 768), Vector2i(1280, 1024), Vector2i(1920, 1080), Vector2i(2560, 1440)]
const SCALES := [1.0, 1.15, 1.3]
const REWARDS := {"boon": 47, "perk": 14, "refit": 17, "relic": 24}
const CARDS := 47 * 4 + 14 + 17 + 24   # at each window and scale
const MAX_WORDS := 24
const WHOLE := {"boon:i_line": "-12% hull damage", "boon:s_ion": "+22% vs shields", "boon:s_regen": "+18% recharge", "boon:a_long": "+1 hex",
	"boon:r_prow": "+35% ram damage, Half recoil", "boon:i_wall": "-40% hull damage", "boon:L_iron": "1 hull left", "boon:L_star": "95% to hit",
	"refit:chaser": "+30 degree arc, -20% damage in new arc", "relic:ledger2": "+1 fleet CP, -10% battle pay", "relic:quiet": "Hidden at 6+ hexes"}

var C: Campaign
var ui: CampaignUI
var k := 1.0
var checks := 0
var fails := 0
var measured := 0
var units := {}   # reward -> the pills its card prints (a protocol as a Common)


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
	for id: String in WHOLE: check(units.get(id, "") == WHOLE[id], "%s prints its pills whole, \"%s\" (got \"%s\")" % [id, WHOLE[id], units.get(id, "")])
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
	for rarity in C.RARITY.size():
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
		if rarity == 0: units[ids[i]] = ", ".join(_pills(cards[i]).map(_pill_says))
		measured += 1
	var left := func(c: Control) -> float: return c.global_position.x
	var right := func(c: Control) -> float: return c.get_global_rect().end.x
	for column: Array in [["RewardMark", left], ["RewardName", left], ["RewardEffect", left], ["RewardRail", left], ["RewardGutter", left], ["keycap", right]]:
		# Nine cards have a one-figure digit, and no dialog in the game offers more. A card can have no line.
		var stack: Array = cards.slice(0, 9).map(func(c): return c.find_child(column[0], true, false)).filter(func(c): return c != null)
		check(_same(stack.map(column[1])), "%s %s: every %s stands on one line" % [ids[0], tag, column[0]])
	check(_same(cards.reduce(func(all, c): return all + _pills(c).map(right), [])), "%s %s: every pill ends on one line" % [ids[0], tag])
	check(cards.slice(0, 9).all(func(c): return c.find_child("keycap", true, false) != null), "%s %s: the first nine cards have their digits" % [ids[0], tag])


func _pills(card: Control) -> Array:
	return _shown(card, "*", "PanelContainer").filter(func(p): return p.has_meta("t3_e3_pill"))


func _pill_says(pill: Control) -> String:
	return " ".join(_shown(pill, "*", "Label").map(func(l): return l.text))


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
	var rail: Control = card.find_child("RewardRail", true, false)
	var pills := _pills(card)
	var says := pills.map(func(p): return "%s (%s)" % [_pill_says(p), p.get_meta("t3_pill_tone", "")])
	var want: Array = face["pills"].map(func(p): return "%s (%s)" % [p["text"], p["tone"]])
	if says != want: bad.append("the pills read %s, not %s" % [says, want])
	for p: Control in pills:
		if not _shown(p, "*", "Label").all(_whole): bad.append("a pill is cut: %s" % _pill_says(p))
		if not rail.is_ancestor_of(p) or not rail.get_global_rect().grow(1.0).encloses(p.get_global_rect()): bad.append("a pill is off the rail: %s" % _pill_says(p))
		if pills.any(func(other): return other != p and other.get_global_rect().intersects(p.get_global_rect())): bad.append("two pills touch: %s" % _pill_says(p))
	if rail.size.x > T3.px(RewardCard.RAIL, k) + 1.0 or not card.get_global_rect().encloses(rail.get_global_rect()): bad.append("the pills' column is %d px, over %d" % [rail.size.x, T3.px(RewardCard.RAIL, k)])
	# Left to right: the digit's gutter, the mark, the words, the pills. The digit is in its gutter and over nothing.
	var gutter: Control = card.find_child("RewardGutter", true, false)
	var cap: Control = card.find_child("keycap", true, false)
	var lanes: Array = [gutter, well, card.find_child("RewardName", true, false), rail].map(func(c): return c.get_global_rect())
	for i in 3:
		if lanes[i].end.x > lanes[i + 1].position.x: bad.append("lane %d runs into the next (%s, %s)" % [i + 1, lanes[i], lanes[i + 1]])
	if cap != null:
		if not gutter.get_global_rect().grow(1.0).encloses(cap.get_global_rect()): bad.append("the digit is out of its gutter")
		if pills.any(func(p): return p.get_global_rect().intersects(cap.get_global_rect())): bad.append("the digit is on a pill")
	var words: Control = card.find_child("RewardEffect", true, false)
	if face["short"] == "":
		if words != null: bad.append("a blank line takes a row")
	elif words == null: bad.append("the line is missing")
	else:
		if _said(words) != face["short"]: bad.append("the line reads \"%s\"" % _said(words))
		if words.get_line_count() != 1 or not _whole(words): bad.append("the short line is not one whole line (%d)" % words.get_line_count())
	if _one_line(card.tooltip_text) != _one_line(face["hover"]): bad.append("the hover reads \"%s\"" % card.tooltip_text)
	var count := 0
	for l in _shown(card, "*", "Label") + _shown(card, "*", "RichTextLabel"):
		if l.name != "RewardWho" and not l.get_parent().get_parent().has_meta("refit_changes") and (l is RichTextLabel or l.get_meta("text_role", "") != ""): count += _said(l).split(" ", false).size()
	if count + says.reduce(func(sum, p): return sum + p.split(" ").size() - 1, 0) + 1 > MAX_WORDS: bad.append("%d words on the card" % count)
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
		check(lines.size() == 1 and lines[0].text == _in_words(all[i]), "%s: the payment pick says %s in one line (%s)" % [tag, all[i], lines.map(func(l): return l.text)])
		check(lines.all(_whole) and _one_line(picks[i].tooltip_text) == _rule(all[i]), "%s: %s is whole, its rule on the hover" % [tag, all[i]])
	var yard := await _open_offers(all, [])
	for id: String in all:
		var hexes: Array = yard._offers.hexes.filter(func(b): return b.get_meta("offer_hex", {}).get("r") == id)
		check(hexes.size() == 1 and _one_line(hexes[0].tooltip_text).ends_with(_rule(id)), "%s: %s has its whole rule on the hex" % [tag, id])
		if hexes.is_empty() or hexes[0].disabled: continue
		hexes[0].pressed.emit()
		var says: Array = _shown(yard._offers.detail, "*", "Label").filter(func(l): return l.text == _in_words(id))
		check(says.size() == 1 and _one_line(says[0].tooltip_text) == _rule(id) and says[0].mouse_filter != Control.MOUSE_FILTER_IGNORE, "%s: the late market sells %s in one line, its rule on the hover" % [tag, id])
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


func _open_offers(relics: Array, refits: Array, held := []) -> Control:
	C.modal_d = null
	C.RUN["sector"] = 3
	C.RUN["credits"] = 9000
	C.RUN["relics"] = held
	C.shipyardScreen({"id": "SY", "type": "shipyard", "stock": {"hulls": ["penitent"], "cap": [], "mods": refits, "sold": [],
		"late": {"relics": relics, "bought": C.TB["LATE_SHOP"]["skip"].duplicate(), "cp": false}}})
	ui.render()
	await _frames()
	var yard: Control = ui.page_box.get_children().filter(func(p): return "inspector_scroll" in p and not p.is_queued_for_deletion())[0]
	yard._set_tab("drydock")
	await _frames()
	return yard


func _rule(id: String) -> String:
	return C.relicDesc(id) + " " + C.relicFlavour(id)


func _in_words(id: String) -> String:
	return RewardCard.line(RewardCard.relic(C, id))


# ---------------------------------------------------------------- the keys

func _press(code: Key, shift := false, frames := 3) -> void:
	for pressed in [true, false]:
		var e := InputEventKey.new()
		e.keycode = code
		e.physical_keycode = code
		e.shift_pressed = shift
		e.pressed = pressed
		root.push_input(e)
	await _frames(frames)


func _point(at: Vector2) -> void:
	var e := InputEventMouseMotion.new()
	e.position = at
	e.global_position = at
	root.push_input(e)
	await _frames(2)


func _click(at: Vector2) -> void:
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = at
	click.global_position = at
	for pressed in [true, false]:
		click.pressed = pressed
		Input.parse_input_event(click.duplicate())
		Input.flush_buffered_events()
		await _frames(2)


# The part of a control that the scroll boxes round it leave in sight.
func _in_sight(c: Control) -> Rect2:
	var part := c.get_global_rect() if c.is_visible_in_tree() else Rect2()
	var up := c.get_parent()
	while up is Control:
		if up is ScrollContainer: part = part.intersection(up.get_global_rect())
		up = up.get_parent()
	return part


func _open_rules() -> Array:
	return _shown(root, "RewardFull*")


# The engine's own hover windows.
func _hovers() -> Array:
	return root.find_children("*", "PopupPanel", true, false).filter(func(p): return p.visible and p.theme_type_variation == &"TooltipPanel")


# What a player on the keys cannot read of the control they are on, or what its rule hides; "" when the whole rule is in
# sight and clear of the control and of every button on the screen.
func _keys_problem(on: Control, rule: String) -> String:
	if root.gui_get_focus_owner() != on: return "the keys are not on it"
	var full := _open_rules()
	if full.size() != 1 or full[0]._on != on: return "%d rules in sight" % full.size()
	if not _hovers().is_empty(): return "the mouse's hover is open too"
	var words: Label = full[0].find_children("*", "Label", true, false)[0]
	var at: Rect2 = full[0].get_global_rect()
	if _one_line(words.text) != rule: return "it reads \"%s\"" % words.text
	if not Rect2(Vector2.ZERO, Vector2(root.size)).encloses(at): return "it leaves the window (%s)" % at
	if words.get_visible_line_count() < words.get_line_count() or words.get_theme_font_size("font_size") < T3.px(UiScale.MIN_TEXT, k): return "it is cut"
	if at.intersects(_in_sight(on)): return "it covers its own card"
	for b in _shown(ui.modal_box if ui._live_count(ui.modal_box) > 0 else ui.page_box, "*", "BaseButton"):
		var lost := at.intersection(_in_sight(b))
		if b != on and lost.has_area(): return "it covers %s of the button %s \"%s\"" % [lost.size, b.name, b.get("text")]
	return ""


func _longest(ids: Array, words: Callable, count := 3) -> Array:
	var out := ids.duplicate()
	out.sort_custom(func(a, b): return words.call(a).length() > words.call(b).length())
	return out.slice(0, count)


# Each card by its digit: the rule is right in the frame of the press, and still right when the screen has settled.
func _read_by_digit(cards: Array, rules: Array, tag: String) -> void:
	check(cards.size() == rules.size(), "%s: %d cards to read (%d)" % [tag, rules.size(), cards.size()])
	for i in mini(cards.size(), rules.size()):
		await _press(KEY_1 + i, false, 0)
		var bad := _keys_problem(cards[i], rules[i])
		check(bad == "", "%s: the digit %d, at once: %s" % [tag, i + 1, bad])
		await _frames(3)
		bad = _keys_problem(cards[i], rules[i])
		check(bad == "", "%s: the digit %d: %s" % [tag, i + 1, bad])


func _check_keys(tag: String) -> void:
	# The three longest rules in the game, in one real offer.
	var ids := _longest(C.BOONS.keys(), func(id): return C.BOON_D[id][2])
	var rules := ids.map(func(id): return C.BOON_D[id][2])
	_offer_boons(ids, 2)
	await _frames()
	var cards := _tagged(ui.modal_box, "takeBoon")
	var bar: VScrollBar = ui._modal_scroll.get_v_scroll_bar()
	check(cards.size() == 3 and bar.max_value <= bar.page + 1.0, "%s: three protocols fit without scrolling (%d in %d)" % [tag, bar.max_value, bar.page])
	check(_open_rules().is_empty(), tag + ": no rule is open before a key is pressed")
	for i in cards.size():
		for _step in 6:   # from the button at the foot, round to the first card and on
			await _press(KEY_TAB)
			if root.gui_get_focus_owner() == cards[i]: break
		check(_keys_problem(cards[i], rules[i]) == "", "%s: Tab to %s: %s" % [tag, ids[i], _keys_problem(cards[i], rules[i])])
	await _read_by_digit(cards, rules, tag + " protocols")
	ui._pick.commit.grab_focus()
	await _frames(2)
	check(_open_rules().is_empty(), tag + ": leaving the cards takes the rule away")
	await _check_mouse(cards, rules, tag)
	# A fleet of five gives the cards their longest third line, and long names give the foot its widest buttons.
	var one: Array = C.RUN["fleet"]
	C.RUN["fleet"] = one + ["penitent", "harrow", "penitent", "harrow"].map(func(h): return C.newShip(h))
	ids = _longest(C.BOONS.keys().filter(func(id): return C.BOONS[id]["n"].length() <= RewardPick.NAME_LIMIT), func(id): return C.BOONS[id]["n"])
	_offer_boons(ids, 3)
	await _frames()
	await _read_by_digit(_tagged(ui.modal_box, "takeBoon"), ids.map(func(id): return _one_line(RewardFace.of(C, "boon", id, 3)["hover"])), tag + " long names")
	ids = _longest(C.RELICS.keys(), _rule, 4)
	C.modal_d = null
	_offer_relics(ids)
	await _frames()
	await _read_by_digit(_tagged(ui.modal_box, "takeRelic"), ids.map(_rule), tag + " vault")
	ids = _longest(C.PERKS.keys(), func(id): return C.PERKS[id]["d"])
	var ship: Dictionary = C.RUN["fleet"][0]
	ship["cap"]["offer"] = ids
	C.show_modal("promotions", {"ships": [ship]}, ids.map(func(p): return ["takePerk", str(ship["uid"]) + ":" + p, 1]))
	await _frames()
	await _read_by_digit(_tagged(ui.modal_box, "takePerk"), ids.map(func(id): return _one_line(RewardFace.of(C, "perk", id)["hover"])), tag + " perks")
	ids = _longest(C.MODULES.keys(), func(id): return C.MODULES[id]["d"])
	C.W["modOffer"] = ids
	C.show_modal("mod", {"opts": ids}, ids.map(func(m): return ["takeMod", m, 1]))
	await _frames(8)
	await _read_by_digit(_shown(ui.modal_box, "*", "PanelContainer").filter(func(c): return c.has_meta("reward_card")), ids.map(func(id): return _one_line(RewardFace.of(C, "refit", id)["hover"])), tag + " refits")
	C.RUN["relics"] = ["ledger2", "coolant"]
	C.modal_d = null
	C.relic_pick_modal(0)
	await _frames()
	await _read_by_digit(_tagged(ui.modal_box, "eventChoice"), ["ledger2", "coolant"].map(_rule), tag + " payment")
	await _check_yard_keys(tag)
	C.RUN["fleet"] = one
	C.RUN["relics"] = []


# One hover at a time, and the last hand used has it: the mouse over anything with a hover, or the keys.
func _check_mouse(cards: Array, rules: Array, tag: String) -> void:
	var clear := Vector2(3, 3)
	var over := func(i: int) -> Vector2: return cards[i].get_global_rect().position + Vector2(12, 12)
	await _point(clear)
	await _press(KEY_1)
	check(_keys_problem(cards[0], rules[0]) == "", "%s: the pointer on nothing leaves the rule be: %s" % [tag, _keys_problem(cards[0], rules[0])])
	await _point(over.call(1))
	check(root.gui_get_hovered_control() == cards[1] and cards[0].has_focus() and _open_rules().is_empty(), tag + ": a hover on another card takes the rule away")
	if tag.contains("1920x1080, 1.30"): await _check_engine_hover(cards, rules, tag)
	await _point(clear)
	check(_keys_problem(cards[0], rules[0]) == "", "%s: the pointer leaves, and the rule is back: %s" % [tag, _keys_problem(cards[0], rules[0])])
	await _click(over.call(1))
	check(ui._pick.at == 1 and _open_rules().is_empty(), "%s: a click picks its card and opens no second hover (%d)" % [tag, ui._pick.at])
	await _press(KEY_3)
	check(_keys_problem(cards[2], rules[2]) == "", "%s: a pointer at rest on a card does not stop the keys: %s" % [tag, _keys_problem(cards[2], rules[2])])
	await _click(over.call(1))
	await _point(clear)
	check(cards[1].has_focus() and _open_rules().is_empty(), tag + ": the pointer leaves a clicked card, and no rule opens")
	var shown: Variant = C.modal_d
	await _press(KEY_2)
	check(_keys_problem(cards[1], rules[1]) == "", "%s: the digit of the card just clicked opens its rule: %s" % [tag, _keys_problem(cards[1], rules[1])])
	check(ui._pick.at == 1 and is_same(C.modal_d, shown), tag + ": and takes nothing")


# The engine's hover opens after its delay, in its own time. With one up, not even a key may open a second.
func _check_engine_hover(cards: Array, rules: Array, tag: String) -> void:
	var until := Time.get_ticks_msec() + 5000
	while _hovers().is_empty() and Time.get_ticks_msec() < until: await process_frame
	check(_hovers().size() == 1 and _open_rules().is_empty(), "%s: the engine's hover stands alone (%d hovers, %d rules)" % [tag, _hovers().size(), _open_rules().size()])
	await _press(KEY_1)
	check(_hovers().size() == 1 and _open_rules().is_empty(), "%s: a key opens no second one over it (%d hovers, %d rules)" % [tag, _hovers().size(), _open_rules().size()])


# The late market as the game stocks it, two pieces and a command point, in a run that holds protocols and salvage: the
# build strip over the list leaves the least room there is. Where the yard is one column, every piece is read at both Buys.
func _check_yard_keys(tag: String) -> void:
	var ids := _longest(C.RELICS.keys().filter(func(id): return not C.TB["LATE_SHOP"]["skip"].has(id)), _rule, C.RELICS.size())
	C.RUN["boons"] = C.BOONS.keys().slice(0, 9).map(func(id): return {"id": id, "r": 0})
	for at in ids.size():
		var pair := [ids[at], ids[(at + 1) % ids.size()]]
		var held: Array = C.RELICS.keys().filter(func(id): return not id in pair).slice(0, 9)
		var yard := await _open_offers(pair, C.MODULES.keys().slice(0, 17 if at == 0 else 1), held)
		check(_shown(yard, "BuildStrip").size() == 1, tag + ": the yard shows what the run holds")
		await _read_buys(yard, pair, tag)
		if at == 0: await _check_yard_mouse(yard, pair, tag)
		if yard._narrow_scroll == null: break
	C.RUN["boons"] = []


func _read_buys(yard: Control, pair: Array, tag: String) -> void:
	var pieces: Array = yard._offers.hexes.filter(func(b): return b.get_meta("offer_hex", {}).has("r"))
	check(pieces.size() == pair.size(), "%s: the late market sells %s (%d)" % [tag, pair, pieces.size()])
	if pieces.size() != pair.size(): return
	await _point(Vector2(3, 3))
	pieces[0].grab_focus()
	for i in [0, 1, 0]:
		if not pieces[i].has_focus():
			for step in 5:
				await _press(KEY_TAB, true)
				if pieces[i].has_focus(): break
		check(pieces[i].has_focus(), tag + ": Tab reaches " + pair[i])
		await _press(KEY_ENTER, false, 5)
		var buys := _tagged(yard._offers.detail, "lateBuy")
		check(buys.size() == 1 and buys[0].get_meta("press_arg", "") == "relic:" + pair[i], tag + ": Buy targets " + pair[i])
		if buys.size() != 1: return
		for step in 4:
			await _press(KEY_TAB)
			if buys[0].has_focus(): break
		var bad := _keys_problem(buys[0], _rule(pair[i]))
		check(bad == "", "%s: Tab to Buy %s: %s" % [tag, pair[i], bad])
		check(buys[0].find_children("*", "Label", true, false).is_empty(), tag + ": Buy holds no words but its own")


# From the first Buy, with the keys on it.
func _check_yard_mouse(yard: Control, pair: Array, tag: String) -> void:
	var buys := _tagged(yard, "lateBuy")
	var says: Label = _shown(yard, "*", "Label").filter(func(l): return l.text == _in_words(pair[0]))[0]
	yard._offers.scroll.scroll_vertical = 0
	await _frames(2)
	await _point(_in_sight(says).get_center())
	check(root.gui_get_hovered_control() == says and buys[0].has_focus() and _open_rules().is_empty(), tag + ": the hover on the piece's own line takes the rule away")
	var rows: Array = yard._row_by_weapon.values().filter(func(c): return _in_sight(c).has_area())
	check(not rows.is_empty() or yard._narrow_scroll != null, tag + ": the ship's armament rows are in sight")
	if not rows.is_empty():   # the ship's rail opens a hover card of its own
		await _point(_in_sight(rows[0]).get_center())
		check(yard._hover_card.visible and buys[0].has_focus() and _open_rules().is_empty(), tag + ": the hover card on an armament row takes the rule away")
	await _point(Vector2(3, 3))
	check(_open_rules().size() == 1, tag + ": the pointer gone, the rule is back")
	# Scrolled by the wheel, the keys stay on Buy. Its rule goes with it, and never lies over a button on the way.
	var boxes: Array = [yard._narrow_scroll if yard._compact else yard._insp_outer_scroll]
	check(buys[0].has_focus() and _in_sight(buys[0]).has_area(), tag + ": scrolling through offers keeps Buy in view")
	for box: ScrollContainer in boxes:
		var from := box.scroll_vertical
		var gone := false
		for step in 40:
			box.scroll_vertical = maxi(0, from - step * T3.px(24, k))
			await _frames(2)
			gone = not _in_sight(buys[0]).has_area()
			if gone: break
			var bad := _keys_problem(buys[0], _rule(pair[0]))
			check(bad == "", "%s: %s scrolled %d, Buy still in sight: %s" % [tag, box.name, box.scroll_vertical, bad])
		if gone or from > buys[0].get_global_rect().size.y + 6:
			check(gone and buys[0].has_focus() and _open_rules().is_empty(), "%s: scrolling Buy out of sight takes its rule along" % tag)
		else:
			check(buys[0].has_focus() and _open_rules().size() == 1, tag + ": Buy fits without scrolling and keeps its rule")
		box.scroll_vertical = from
		await _frames(2)
		check(_keys_problem(buys[0], _rule(pair[0])) == "", "%s: scrolled back, the rule is back: %s" % [tag, _keys_problem(buys[0], _rule(pair[0]))])


# The Chorus are paid in biomass, a longer word than credits.
func _check_chorus() -> void:
	_new_run("chorus")
	_offer_relics(["ledger", "salvage"])
	await _measure(["relic:ledger", "relic:salvage"], 0, "as the Chorus")
	check(units["relic:ledger"] == "+25% battle pay" and units["relic:salvage"] == "+15 biomass, +8% carapace", "the Chorus read biomass and carapace, whole (%s, %s)" % [units["relic:ledger"], units["relic:salvage"]])
	check(_in_words("salvage") == "+15 biomass, +8% carapace. After every battle.", "and in words (%s)" % _in_words("salvage"))
	_new_run("sunward")


# ---------------------------------------------------------------- the check can fail

func _lay_over(c: Control, on: Control) -> void:
	c.top_level = true
	c.global_position = on.global_position


func _check_planted_faults() -> void:
	C.modal_d = null
	ui.render()
	var row := VBoxContainer.new()
	row.size.x = T3.px(820, k)
	row.theme = UiF2.build_theme(k)   # the pills' fonts
	root.add_child(row)
	var ledger := _face("relic:ledger2")
	var ion := _face("boon:s_ion")
	var wide := ion.merged({"pills": [{"text": "+100% displacement rating", "tone": &"good"}]}, true)
	# [the fault, the face the card should show, the spec it is built from, a change to the built card, the words that must come back]
	var plants := [
		["the old cut unit", ledger, {}, func(c): c.find_child("PillCaption", true, false).text = "fleet CP".get_slice(" ", 0), "the pills read [\"+1 fleet (good)\""],
		["a cost in the gain's colour", ledger, {"pills": [ledger["pills"][0], {"text": "-10% battle pay", "tone": &"good"}]}, Callable(), "the pills read"],
		["a lost second pill", ledger, {"pills": [ledger["pills"][0]]}, Callable(), "the pills read"],
		["the digit back among the pills", ledger, {}, func(c): c.find_child("keycap", true, false).reparent(c.find_child("RewardRail", true, false)), "the digit is out of its gutter"],
		["the digit on a pill", ledger, {}, func(c): _lay_over(c.find_child("keycap", true, false), _pills(c)[0]), "the digit is on a pill"],
		["a blank line that takes a row", ledger, {"effect": " "}, Callable(), "a blank line takes a row"],
		["a letter for a mark", ion, {"mark": RewardCard.badge("core", k, Color.WHITE, "V")}, Callable(), "a letter stands"],
		["a lost corner mark", ion, {"mark": RewardCard.badge(ion["icon"], k, Color.WHITE)}, Callable(), "1 marks, with \"bolt\""],
		["a thin corner mark", ion, {}, func(c): c.find_child("RewardCorner", true, false).texture = Icons.glyph("bolt"), "not a heavy bolt"],
		["another mark", ion, {"mark": RewardCard.badge("lance", k, Color.WHITE, "", "bolt")}, Callable(), "the large mark is not battery"],
		["the whole rule on the card", ion, {"effect": ion["hover"] + " " + ion["hover"]}, Callable(), "not one whole line"],
		["a hover with the short line", ion, {"tip": ion["short"]}, Callable(), "the hover reads"],
		["a pill too wide for its column", wide, {}, Callable(), "the pills' column is"],
	]
	for plant: Array in [["no fault", ion, {}, Callable(), ""], ["no fault", ledger, {}, Callable(), ""]] + plants:
		var spec := RewardCard.dress(plant[1], k, Color.WHITE)
		if plant[2].has("mark"): spec["mark"].free()
		var card := RewardCard.make(k, spec.merged(plant[2], true).merged({"name": "Planted", "key": "1"}))
		row.add_child(card)
		await _frames(3)
		if plant[3].is_valid(): plant[3].call(card)
		await _frames(3)
		var bad := "; ".join(_card_problems(card, plant[1]))
		check(bad == "" if plant[4] == "" else bad.contains(plant[4]), "planted: %s is caught (\"%s\")" % [plant[0], bad])
		card.free()
	var silent := RewardCard.make(k, RewardCard.dress(ion, k, Color.WHITE).merged({"name": "Planted"}))
	row.add_child(silent)
	silent.grab_focus()
	var full: Control = silent.find_child("RewardFull", true, false)
	full.set_process(false)
	full.hide()
	await _frames(2)
	check(_keys_problem(silent, ion["hover"]) == "0 rules in sight", "planted: a card that only the mouse can read is caught (\"%s\")" % _keys_problem(silent, ion["hover"]))
	row.free()
