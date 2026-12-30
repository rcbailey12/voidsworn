extends RefCounted
## NRA-2 New Run (Refs #4824, #4829). Choose on the left, see it on the right. This is the page and its left half.
## One layout serves every window. When room runs out the portrait gives way, then the trait's icon, then the 2 by 2 grid.
const Facts := preload("res://ui/campaign/desk_facts.gd")
const Hero := preload("res://ui/campaign/desk_hero.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const StatusBar := preload("res://ui/campaign/map_status_bar.gd")
const DIAGRAM := Vector2(244, 152)
const TEXT_SIZE := 18
const RULE_LINES := 4
const PRICE_ROOM := 101   # design px. A face this wide holds "80 Renown", a smaller one the star and "80"

# Whole screen pixels for a window this wide at scale k. Nothing here reads the picked faction, so a pick moves nothing.
static func layout(C, width: float, k: float) -> Dictionary:
	var page := minf(width - Kit.px(56, k) * 2, Kit.px(1728, k))
	var left := maxf(Kit.px(426, k), roundf(page * 0.384))
	var gap := Kit.px(28 if page / k >= 1700 else (20 if page / k >= 1500 else 16), k)
	var out := {"page": page, "left": left, "gap": gap, "right": page - left - gap, "tabs": _tab_form(C, page, k)}
	var card := floorf((left - Kit.px(12, k)) * 0.5)
	out.grid = card >= Kit.px(250, k)
	out.card = Vector2(card, Kit.px(134, k)) if out.grid else Vector2(left, Kit.px(64, k))
	var room := card - Kit.px(12 + 14 + 10, k)
	out.icon = not out.grid or room - Facts.row_width(Kit.medium_font(), k, true) >= Kit.px(60, k)
	out.face = minf(Kit.px(104, k), room - Facts.row_width(Kit.medium_font(), k, out.icon)) if out.grid else float(Kit.px(48, k))
	# The words stand beside the diagram. Where that column is too thin, the name goes above it and the rule below.
	out.text = left - Kit.px(DIAGRAM.x + 16, k)
	out.beside = out.text >= Kit.px(250, k)
	out.wide = out.text if out.beside else left
	out.title = 46
	while out.title > 17 and _widest(C, out.title, k, false) > out.wide - Kit.px(20, k): out.title -= 1
	return out

# The widest faction name in capitals, or the widest word in any of them.
static func _widest(C, size: int, k: float, by_word: bool) -> float:
	var widest := 0.0
	for fac: String in C.RUN_FACTIONS:
		var title := str(C.FACTIONS[fac].n).to_upper()
		for part: String in title.split(" ") if by_word else [title]:
			widest = maxf(widest, Kit.head_font().get_string_size(part, HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.px(size, k)).x)
	return ceilf(widest)

# One form for all six tabs. The largest name that leaves room for a 28 emblem, on one line before two.
static func _tab_form(C, page: float, k: float) -> Dictionary:
	var gap := Kit.px(12 if page >= Kit.px(1000, k) else 6, k)
	var out := {"gap": gap, "w": floorf((page - gap * 5) / 6.0)}
	for form: Array in [[24, false], [20, false], [24, true], [20, true]]:
		out.name_w = _widest(C, form[0], k, form[1]) + 1
		var spare: float = (out.w - out.name_w) / k - 28
		out.pad = clampf(spare / 3.0, 4, 10)
		out.merge({"size": form[0], "h": 72 if form[1] else 64, "mark": clampf(28 + spare - out.pad * 3, 28, 44)}, true)
		if spare >= 16: break
	return out

static func build(ui) -> Control:
	var L := layout(ui.C, ui.get_viewport().get_visible_rect().size.x, ui.k)
	var host: Control = ui._desk_host()
	var scroll := ScrollContainer.new()   # the page fits every real window. This keeps a tiny one usable
	scroll.set_anchors_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	var middle := CenterContainer.new()
	middle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	middle.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(middle)
	var page: VBoxContainer = ui.vbox(20)
	page.name = "DeskSplit"
	middle.add_child(page)
	var tabs: HBoxContainer = ui.hbox(L.tabs.gap / ui.k)
	tabs.name = "FactionTabs"
	page.add_child(tabs)
	for fac: String in ui.C.RUN_FACTIONS: ui.add(tabs, ui._crest_tab(fac, L.tabs.w, L.tabs.h, true, L.tabs))
	var halves: HBoxContainer = ui.hbox(L.gap / ui.k)
	page.add_child(halves)
	var left: VBoxContainer = ui.vbox(16)
	left.name = "DeskLeft"
	left.custom_minimum_size.x = L.left
	halves.add_child(left)
	for part: Control in [_summary(ui, L), _admirals(ui, L), _footer(ui, L)]: left.add_child(part)
	halves.add_child(Hero.build(ui, L))
	host.add_child(scroll)   # last, so the theme goes down the finished page once
	if ui.desk_opts_open: ui._desk_drawer(host)
	return host

static func _paragraph(words: String, width: float, k: float) -> TextParagraph:
	var lines := TextParagraph.new()
	lines.width = width
	lines.add_string(words, Kit.body_font(), Kit.px(TEXT_SIZE, k))
	return lines

# [the whole sentences that fit in four lines, the whole rule]. The first sentence always shows.
static func rule_of(ui, fac: String, width: float) -> Array:
	var whole: String = ui.desk_words(str(ui.C.TB.FAC_RULES[fac].d))
	var parts := whole.split(". ")
	var shown := whole
	for n in range(parts.size() - 1, 0, -1):
		if _paragraph(shown, width, ui.k).get_line_count() <= RULE_LINES: break
		shown = ". ".join(parts.slice(0, n)) + "."
	return [shown, whole]

static func _hover(l: Label, id: String, tip: String, width := 0.0) -> Label:
	l.name = id
	l.tooltip_text = tip
	l.mouse_filter = Control.MOUSE_FILTER_PASS
	if width > 0.0: l.custom_minimum_size.x = width
	return l

static func _summary(ui, L: Dictionary) -> Control:
	var C = ui.C
	var k: float = ui.k
	var fac := str(C.picked_faction)
	var blurb: Array = ui._blurb_split(str(C.FACTIONS[fac].blurb))
	var head: HBoxContainer = ui.hbox(12)
	var accent := ColorRect.new()
	accent.color = Kit.faction_accent(fac)
	accent.custom_minimum_size = Vector2(Kit.px(6, k), Kit.px(L.title * 0.9, k))
	accent.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(accent)
	head.add_child(_hover(Kit.heading(str(C.FACTIONS[fac].n), L.title, k), "FactionName", blurb[1]))
	var who := _hover(Kit.label(blurb[0], TEXT_SIZE, k), "FactionBlurb", blurb[1], L.text)
	var rule := rule_of(ui, fac, L.wide)
	var tip := PackedStringArray([str(C.TB.FAC_RULES[fac].n)])
	if rule[0] != rule[1]: tip.append(rule[1])
	if Facts.prices(C, fac) != "": tip.append(Facts.prices(C, fac))
	var does := _hover(Kit.label(rule[0], TEXT_SIZE, k, GS.TEXT2), "FactionRule", "\n".join(tip), L.wide)
	var well: PanelContainer = ui._desk_diagram(fac)
	well.custom_minimum_size = Vector2(Kit.px(DIAGRAM.x, k), Kit.px(DIAGRAM.y, k))
	well.get_child(0).custom_minimum_size = well.custom_minimum_size - well.get_theme_stylebox("panel").get_minimum_size()
	var box: VBoxContainer = ui.vbox(8)
	box.name = "FactionSummary"
	var beside: HBoxContainer = ui.hbox(16)
	var words: VBoxContainer = ui.vbox(8)
	(words if L.beside else box).add_child(head)
	words.add_child(who)
	beside.add_child(words)
	beside.add_child(well)
	box.add_child(beside)
	(words if L.beside else box).add_child(does)
	# The tallest of the six holds the place, so another faction never moves the admirals.
	var tallest := 0.0
	for f: String in C.RUN_FACTIONS:
		var tall := [well.custom_minimum_size.y if not L.beside else 0.0, 0.0]
		for text: Array in [[0, ui._blurb_split(str(C.FACTIONS[f].blurb))[0], L.text], [1, rule_of(ui, f, L.wide)[0], L.wide]]:
			var lines := _paragraph(text[1], text[2], k)
			tall[text[0]] = maxf(tall[text[0]], lines.get_size().y + does.get_theme_constant("line_spacing") * (lines.get_line_count() - 1))
		tallest = maxf(tallest, tall[0] + tall[1])
	box.custom_minimum_size.y = ceilf(tallest) + Kit.head_font().get_height(Kit.px(L.title, k)) + Kit.px(8, k) * 2
	return box

static func _admirals(ui, L: Dictionary) -> Control:
	var grid := GridContainer.new()
	grid.name = "AdmiralTiles"
	grid.columns = 2 if L.grid else 1
	grid.add_theme_constant_override("h_separation", maxi(0, int(L.left - L.card.x * 2)))
	grid.add_theme_constant_override("v_separation", Kit.px(12 if L.grid else 8, ui.k))
	ui._desk_cards = ui.C.page.data.mine.map(func(id): return _card(ui, id, L))
	for card: Button in ui._desk_cards:
		var cell := MarginContainer.new()   # its own parent, so all four keep the name AdmiralPortrait
		cell.add_child(card)
		grid.add_child(cell)
	return grid

static func _card(ui, id: String, L: Dictionary) -> Button:
	var k: float = ui.k
	var fact := Facts.trait_of(ui.C, id)
	var card: Button = ui._admiral_select(id)
	card.custom_minimum_size = L.card
	card.tooltip_text = ui._admiral_title(id) + "\n" + card.tooltip_text
	var row: HBoxContainer = ui.row0(14)
	card.add_child(row)
	row.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	row.offset_left = Kit.px(12, k)
	row.offset_bottom = -Kit.px(2, k)   # the frame's own shadow
	var face: TextureRect = ui._admiral_portrait(id, L.face / k)
	row.add_child(face)
	var info: VBoxContainer = ui.vbox(4 if L.grid else -5)   # capitals leave the foot of their line empty
	info.alignment = BoxContainer.ALIGNMENT_CENTER
	info.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(info)
	var room: float = L.card.x - L.face - Kit.px(12 + 14 + 10, k)
	var size := 30
	while size > 17 and Kit.head_font().get_string_size(fact.short.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.px(size, k)).x > room: size -= 1
	var title := Kit.label(fact.short, size, k, GS.TEXT2 if card.disabled else GS.TEXT, Kit.head_font(), false)
	title.name = "AdmiralName"
	title.uppercase = true
	info.add_child(title)
	var perk: HBoxContainer = ui.row0(Facts.GAP)
	perk.name = "TraitRow"
	info.add_child(perk)
	if L.icon: perk.add_child(StatusBar._icon(fact.icon, GS.TEXT, k * Facts.ICON_SIZE / 24.0))
	perk.add_child(Kit.label(fact.words, Facts.ROW_SIZE, k, GS.TEXT, Kit.medium_font(), false))
	if fact.figure != "": perk.add_child(Kit.label(fact.figure, Facts.ROW_SIZE, k, GS.TEXT, Kit.mono_font(), false))
	if not ui.C.admiralOwned(id):
		card.focus_mode = Control.FOCUS_NONE   # the keys go to its price, the one part that can be pressed
		face.self_modulate = Color(0.36, 0.38, 0.42)
		_lock(ui, id, face, L.face)
	return card

# The padlock and the price stand on the face. Only the price buys.
static func _lock(ui, id: String, face: Control, side: float) -> void:
	var k: float = ui.k
	var cost: String = ui.C.numstr(ui.C.ADMIRALS[id].cost)
	var words := side >= Kit.px(PRICE_ROOM, k)
	var tall := Kit.px(32 if words else 25, k)
	var mark := StatusBar._icon("lock", GS.TEXT, minf(side - tall, Kit.px(40, k)) * 0.9 / 24.0)
	mark.position = Vector2(side - mark.custom_minimum_size.x, side - tall - mark.custom_minimum_size.y) * 0.5
	face.add_child(mark)
	var buy: Button = ui.kbtn(cost + " Renown" if words else cost, "buyAdmiral", id, "quiet", 17)
	if buy == null: return   # the profile changed under this page
	buy.name = "UnlockAdmiral"
	buy.tooltip_text = "Unlock %s for %s Renown.\nYou have %s Renown." % [ui._admiral_title(id), cost, ui.C.numstr(ui.C.META.get("renown", 0))]
	var inset := Kit.px(2, k)
	if not words:   # the star and the figure stand together in the middle
		buy.icon = Icons.glyph("renown", true)
		buy.alignment = HORIZONTAL_ALIGNMENT_LEFT
		buy.add_theme_constant_override("icon_max_width", Kit.px(16, k))
		buy.add_theme_constant_override("h_separation", Kit.px(3, k))
		inset = int((side - Kit.px(19, k) - buy.get_theme_font("font").get_string_size(cost, HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.px(17, k)).x) * 0.5)
	for state: String in ["normal", "hover", "pressed", "disabled"]:   # the button's own boxes, so its hover feedback still plays
		for edge in 4: buy.get_theme_stylebox(state).set_content_margin(edge, inset if edge == SIDE_LEFT else Kit.px(2, k))
	for part: String in ["font_color", "font_disabled_color", "icon_normal_color", "icon_disabled_color"]:
		buy.add_theme_color_override(part, GS.TEXT2 if buy.disabled else T3.colour(&"money"))
	buy.position.y = side - tall
	buy.custom_minimum_size = Vector2(side, tall)
	face.add_child(buy)

# Back and Run options share the row. A long summary takes room from Back, then another line.
static func _footer(ui, L: Dictionary) -> Control:
	var row: HBoxContainer = ui.hbox(12)
	var back: Button = ui._desk_button("Back", ui._campaign_action.bind("title"), "back")
	ui.press_tag(back, "title", "")
	var options: Button = ui._desk_button("Run options" + ui._run_opts_summary(), func(): ui.desk_opts_open = true; ui._dirty = true, "quiet")
	options.name = "RunOptionsButton"
	var room: float = L.left - Kit.px(12, ui.k)
	var pad := Kit.px(28, ui.k)
	var words := T3.title_case(options.text)
	var font := options.get_theme_font("font")
	var size := options.get_theme_font_size("font_size")
	var wide := clampf(font.get_string_size(words, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x + pad, ceilf(room * 0.5), room - Kit.px(112, ui.k))
	var tall := maxf(Kit.px(76, ui.k), font.get_multiline_string_size("Run Options: Alternate Fleet, Alternate Command, Threat 99, Experimental", HORIZONTAL_ALIGNMENT_LEFT, room - Kit.px(112, ui.k) - pad, size).y + Kit.px(16, ui.k))   # match DeskFoot's 76 px floor and hold the longest summary so picks move nothing
	options.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	back.custom_minimum_size = Vector2(room - wide, tall)
	options.custom_minimum_size = Vector2(wide, tall)
	for button: Button in [back, options]: row.add_child(button)
	return row
