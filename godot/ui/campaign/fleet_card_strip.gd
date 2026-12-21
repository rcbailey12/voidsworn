extends ScrollContainer
## The fleet as one sideways row of pick cards (issue 4158, Phase 3A-A): portrait, name, class and Mark, hull and shield
## bars, with ACTIVE over the selected ship and FLAGSHIP over the flagship. The shipyard keeps it along the bottom of its
## bay on every tab; a screen with no bay can use it as it is (it draws its own portraits unless it is handed some).
## It shows ships and says which one was pressed. It never changes the run: the host owns the selection.
## `summary` is the strip's read-out: one reserved line about the hovered, focused or selected ship (issue 4269). It takes
## the place of the floating tooltip, which covered whatever sat above the cards. The host puts it right under the strip.
##
##   var strip := FleetCardStrip.new()
##   strip.setup(campaign, k)
##   strip.ship_picked.connect(func(ship): ...)
##   strip.show_fleet(campaign.RUN["fleet"], selected_uid, campaign.RUN["flagUid"])
##   column.add_child(strip); column.add_child(strip.summary)

signal ship_picked(ship: Dictionary)

const GS := preload("res://ui/theme/glass_shell.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const YardPortrait := preload("res://ui/campaign/shipyard_portrait.gd")
const HT := preload("res://render/hull_table.gd")
const Dialog := preload("res://ui/campaign/t3_dialog.gd")

# design px
const CARD_W := 252.0
const CARD_W_MIN := 156.0        # four ships fit beside the open broker drawer at 1.0x (issue 4269)
const CARD_H := 184.0            # the least a card stands; the row grows to its tallest card
const TAG_H := 22.0
const SIDE_PAD := 12.0           # clear of the kit command art's 12 px sides
const GAP := 12.0
const FOOT := 4.0                # clear of the sideways scroll bar

var C
var k := 1.0
var sy_theme: SYTheme
var row: HBoxContainer
var summary: HBoxContainer       # the one-line read-out; its host places it under the strip
var _art := Callable()           # (ship) -> a YardPortrait dictionary; empty: the strip makes its own
var _cards := {}                 # uid -> its card button
var _portraits := {}
var _reveal_uid := ""
var _words: Label                # the summary's line
var _facts := {}                 # uid -> [full line, line without the ability's rule]
var _selected := ""
var _shown := ""


func setup(campaign, scale_k: float, yard_theme: SYTheme = null, art := Callable()) -> void:
	C = campaign
	k = scale_k
	sy_theme = yard_theme if yard_theme != null else SYTheme.new()
	_art = art
	follow_focus = true
	vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	mouse_filter = MOUSE_FILTER_PASS
	grow_vertical = GROW_DIRECTION_BEGIN   # a name on two lines makes the row taller: up from a bottom edge, never off it
	custom_minimum_size.y = Kit.px(TAG_H + 2.0 + CARD_H + FOOT, k)
	row = HBoxContainer.new()
	row.name = "FleetCards"
	row.add_theme_constant_override("separation", Kit.px(GAP, k))
	row.size_flags_horizontal = SIZE_EXPAND_FILL
	row.size_flags_vertical = SIZE_EXPAND_FILL
	add_child(row)
	resized.connect(_fit_width)
	var read: Array = Dialog.accent(SYTheme.EMBER, k)
	summary = read[0]
	summary.name = "FleetSummary"
	_words = Kit.label("", 17, k, SYTheme.TEXT, null, true, 1200.0)
	_words.size_flags_horizontal = SIZE_EXPAND_FILL
	read[1].add_child(_words)
	summary.resized.connect(_fit_summary)
	tree_exiting.connect(func():
		if is_instance_valid(summary) and summary.get_parent() == null: summary.queue_free())


func show_fleet(fleet: Array, selected_uid: String, flag_uid: String) -> void:
	for child in row.get_children():
		row.remove_child(child)
		child.queue_free()
	_cards.clear()
	_facts.clear()
	_selected = selected_uid
	_shown = selected_uid
	for ship: Dictionary in fleet:
		row.add_child(_card(ship, str(ship["uid"]) == selected_uid, str(ship["uid"]) == flag_uid))
	_fit_width()
	_fit_summary()


func card_for(uid: String) -> Button:
	return _cards.get(uid)


## Scrolls the strip so this ship's card is in view, on the next frame, when the cards have their places.
func reveal(uid: String) -> void:
	_reveal_uid = uid
	if is_inside_tree() and not get_tree().process_frame.is_connected(_reveal_card):
		get_tree().process_frame.connect(_reveal_card, CONNECT_ONE_SHOT)


func _enter_tree() -> void:
	if not _reveal_uid.is_empty():
		reveal(_reveal_uid)


func _reveal_card() -> void:
	var card := card_for(_reveal_uid)
	_reveal_uid = ""
	if card != null:
		ensure_control_visible(card)


# Every ship gets a card, side by side: the whole fleet when it fits, else as many whole cards as do.
func _fit_width() -> void:
	var card_w := float(Kit.px(CARD_W, k))
	if size.x > 0.0 and not _cards.is_empty():
		var gap := float(Kit.px(GAP, k))
		var least := float(Kit.px(CARD_W_MIN, k))
		var shown := mini(_cards.size(), maxi(2, int(floorf((size.x + gap) / (least + gap)))))
		card_w = clampf(floorf((size.x - gap * (shown - 1)) / shown), least, card_w)
	for card: Button in _cards.values():
		card.custom_minimum_size.x = card_w
	_fit_height()


# One height for the row: its tallest card. The bars at a card's foot are never cut and the cards line up.
func _fit_height() -> void:
	var tall := float(Kit.px(CARD_H, k))
	for card: Button in _cards.values():
		tall = maxf(tall, ceilf((card.get_child(0) as Control).get_combined_minimum_size().y))
	for card: Button in _cards.values():
		card.custom_minimum_size.y = tall
	custom_minimum_size.y = tall + Kit.px(TAG_H, k) + Kit.px(2, k) * 2 + Kit.px(FOOT, k)


## Shows a ship on the summary line; "" goes back to the selected ship.
func tell(uid: String) -> void:
	_shown = uid if _facts.has(uid) else _selected
	_fit_summary()


# The same height whichever ship is shown, so nothing under the strip moves as the pointer crosses the cards: one line
# with the ability's rule where every ship's facts fit, else the ability's name alone, wrapped if it must.
func _fit_summary() -> void:
	if _words == null: return
	summary.visible = not _facts.is_empty()
	if _facts.is_empty(): return
	var face := _words.get_theme_font("font")
	var font_px := _words.get_theme_font_size("font_size")
	var room := _words.size.x if _words.size.x > 1.0 else 100000.0
	var one := face.get_height(font_px)
	var form := 0 if _facts.values().all(func(lines): return face.get_string_size(lines[0], HORIZONTAL_ALIGNMENT_LEFT, -1, font_px).x <= room - 2.0) else 1
	var tall := one
	for lines: Array in _facts.values():
		tall = maxf(tall, face.get_multiline_string_size(lines[form], HORIZONTAL_ALIGNMENT_LEFT, room, font_px).y)
	_words.text = _facts[_shown if _facts.has(_shown) else _facts.keys()[0]][form]
	_words.custom_minimum_size.y = ceilf(tall)


func _card(ship: Dictionary, active: bool, is_flag: bool) -> Control:
	var d: Dictionary = C.derive(ship)
	var full := float(d["maxHp"])
	var hull: Dictionary = C.HULLS[ship["tpl"]]
	var hull_word := "Carapace" if C._is_chorus() else "Hull"

	# The tags sit above the card (Shipyard R6), so a long ship name never loses room to them.
	var slot := VBoxContainer.new()
	slot.add_theme_constant_override("separation", Kit.px(2, k))
	slot.size_flags_horizontal = SIZE_SHRINK_BEGIN
	slot.size_flags_vertical = SIZE_SHRINK_END
	var tag_slot := Control.new()
	tag_slot.custom_minimum_size.y = Kit.px(TAG_H, k)
	tag_slot.mouse_filter = MOUSE_FILTER_IGNORE
	slot.add_child(tag_slot)
	var tags := PackedStringArray()
	if active: tags.append("ACTIVE")
	if is_flag: tags.append("FLAGSHIP")
	if not tags.is_empty():
		var tag := Kit.label(" · ".join(tags), 17, k, SYTheme.EMBER if active else SYTheme.TEXT2, Kit.head_font(), true)
		tag.name = "CardTag"
		tag.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		tag.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		tag_slot.add_child(tag)

	var b := Button.new()
	sy_theme.style_fleet_card(b, k, active)
	b.set_meta("yard_ship", str(ship["uid"]))
	b.custom_minimum_size = Vector2(Kit.px(CARD_W, k), Kit.px(CARD_H, k))
	b.size_flags_vertical = SIZE_SHRINK_END
	b.pressed.connect(func(): ship_picked.emit(ship))
	var uid := str(ship["uid"])
	_facts[uid] = _lines(ship, d, hull, hull_word)
	b.mouse_entered.connect(tell.bind(uid))
	b.focus_entered.connect(tell.bind(uid))
	b.mouse_exited.connect(tell.bind(""))
	b.focus_exited.connect(tell.bind(""))
	slot.add_child(b)
	var foot := Control.new()
	foot.custom_minimum_size.y = Kit.px(FOOT, k)
	foot.mouse_filter = MOUSE_FILTER_IGNORE
	slot.add_child(foot)
	_cards[uid] = b

	var inset := MarginContainer.new()
	inset.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right"]:
		inset.add_theme_constant_override("margin_" + side, Kit.px(SIDE_PAD, k))
	inset.add_theme_constant_override("margin_top", Kit.px(8, k))
	inset.add_theme_constant_override("margin_bottom", Kit.px(10, k))   # the command art keeps a 2 px drop shadow
	b.add_child(inset)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", Kit.px(2, k))
	inset.add_child(col)

	var ship_name := Kit.role_label(str(ship["name"]).to_upper(), "Shipyard list", "name", k, SYTheme.TEXT, Kit.head_font())
	ship_name.add_theme_font_size_override("font_size", Kit.px(22 if str(ship["name"]).length() <= 18 else 18, k))
	Kit.fit_words(ship_name, Kit.px(CARD_W_MIN - SIDE_PAD * 2.0, k), k)
	ship_name.size_flags_horizontal = SIZE_EXPAND_FILL
	col.add_child(ship_name)
	col.add_child(Kit.label("%s · Mk %s" % [C.clsName(hull["cls"]), C.roman(ship["mk"])], 17, k, SYTheme.TEXT2, null, true, 58))
	var well := art_well(C, ship, _portrait(ship), sy_theme, k)
	well.custom_minimum_size.y = Kit.px(60, k)
	well.size_flags_vertical = SIZE_EXPAND_FILL
	col.add_child(well)
	col.add_child(_bar(hull_word, float(ship["hp"]) / maxf(full, 1.0), GS.hull_tint(float(ship["hp"]), full, SYTheme.HULL_BONE)))
	col.add_child(_bar("Shield", 1.0 if float(d["shMax"]) > 0.0 else 0.0, SYTheme.GLACIER))

	_ignore_input(inset)
	# A long name wraps to two lines (issue 3005: wrap, never truncate); the row grows to keep every line inside its card.
	inset.minimum_size_changed.connect(_fit_height)
	inset.resized.connect(_fit_height)
	return slot


# The summary line for one ship: [with the first sentence of its ability's rule, with the ability's name alone].
func _lines(ship: Dictionary, d: Dictionary, hull: Dictionary, hull_word: String) -> Array:
	var facts := "%s · %s Mk %s · %s %s/%s · Shield %s" % [ship["name"], hull["n"], C.roman(ship["mk"]), hull_word,
		C.hull_text(ship["hp"]), C.hull_text(d["maxHp"]), C.numstr(d["shMax"])]
	var ability: Dictionary = C.ABILITIES.get(hull.get("ab"), {})
	var short := facts
	if not ability.is_empty():
		var rule := str(ability["d"])
		var cut := rule.find(". ")
		facts += " · %s: %s" % [ability["n"], rule if cut < 0 else rule.left(cut + 1)]
		short += " · " + str(ability["n"])
	var honors: String = C.wingHonors(ship)
	if not honors.is_empty():
		honors = honors.get_slice("\n", 0)   # each perk is spelled out on the bench and the manifest
		facts += " · " + honors
		short += " · " + honors
	return [facts, short]


func _bar(caption: String, share: float, tint: Color) -> HBoxContainer:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", Kit.px(8, k))
	var words := Kit.label(caption, 17, k, SYTheme.TEXT2, null, true)
	words.custom_minimum_size.x = Kit.px(78 if caption == "Carapace" else 54, k)
	line.add_child(words)
	var bar := Control.new()
	bar.custom_minimum_size.y = Kit.px(7, k)
	bar.size_flags_horizontal = SIZE_EXPAND_FILL
	bar.size_flags_vertical = SIZE_SHRINK_CENTER
	var track := sy_theme.bar_track_box(k)
	var fill := sy_theme.bar_fill_box(tint)
	bar.draw.connect(func():
		bar.draw_style_box(track, Rect2(Vector2.ZERO, bar.size))
		var lit := (bar.size.x - 2.0) * clampf(share, 0.0, 1.0)
		if lit > 0.5:
			bar.draw_style_box(fill, Rect2(1.0, 1.0, lit, maxf(1.0, bar.size.y - 2.0))))
	line.add_child(bar)
	return line


func _portrait(ship: Dictionary) -> Dictionary:
	if _art.is_valid():
		return _art.call(ship)
	var tpl := str(ship["tpl"])
	if not _portraits.has(tpl):
		_portraits[tpl] = YardPortrait.make_card_portrait(self, C, ship, Vector2i(Kit.px(280, k), Kit.px(80, k)))
	return _portraits[tpl]


## A ship's 3/4 portrait filling a steel bezel, or its side silhouette while no model is installed. The offer rows use it
## too, so a ship looks the same everywhere it is listed.
static func art_well(C, ship: Dictionary, art: Dictionary, yard_theme: SYTheme, k: float) -> PanelContainer:
	var well := PanelContainer.new()
	well.add_theme_stylebox_override("panel", yard_theme.well_box(k, 2.0, 2.0))
	well.set_meta("t3_style", SYTheme.T3.UTILITY)
	well.clip_contents = true
	well.mouse_filter = MOUSE_FILTER_IGNORE
	var picture := TextureRect.new()
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.mouse_filter = MOUSE_FILTER_IGNORE
	if art.get("texture") != null:
		picture.texture = art["texture"]
		picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		YardPortrait.bind_target(art, picture)
	else:
		picture.texture = Kit.silhouette(HT.code_for(C.factionOfTpl(ship["tpl"]), str(C.HULLS[ship["tpl"]]["cls"])))
		picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		picture.modulate = SYTheme.SILHOUETTE_TINT
	well.add_child(picture)
	return well


static func _ignore_input(node: Control) -> void:
	node.mouse_filter = MOUSE_FILTER_IGNORE
	for child in node.get_children():
		if child is Control:
			_ignore_input(child)
