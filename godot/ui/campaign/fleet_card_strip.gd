extends ScrollContainer
## The fleet as one sideways row of pick cards (issue 4158, Phase 3A-A): portrait, name, class and Mark, hull and shield
## bars, with ACTIVE over the selected ship and FLAGSHIP over the flagship. The shipyard keeps it along the bottom of its
## bay on every tab; a screen with no bay can use it as it is (it draws its own portraits unless it is handed some).
## It shows ships and says which one was pressed. It never changes the run: the host owns the selection.
## `summary` is the strip's read-out: one reserved line about the hovered, focused or selected ship (issue 4269). It takes
## the place of the floating tooltip, which covered whatever sat above the cards. The host puts it right under the strip.
## `pager` (issue 4299) is the strip's "4 of 5" with its two step chevrons, shown only while ships wait off the edge; the
## next card also shows its own edge, so a fifth ship never goes unseen. The host places it. Every card's name keeps the
## same two-line header, and every card shows its refit slots.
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
const T3 := preload("res://ui/theme/t3_kit.gd")

# design px
const CARD_W := 252.0
const CARD_W_MIN := 160.0        # four ships fit beside the open broker drawer at 1.0x (issue 4269)
const CARD_W_DOCK := 392.0       # horizontal compact cards when docked full-width under Broker / Market
const CARD_W_DOCK_MIN := 348.0   # four compact cards fit at 1080p 1.3x with Carapace bar and class names intact
const CARD_H := 184.0            # the least a card stands; the row grows to its tallest card
const CARD_H_DOCK := 74.0        # sleek horizontal floor when docked full-width under Broker / Market
const TAG_H := 22.0
const SIDE_PAD := 12.0           # clear of the kit command art's 12 px sides
const GAP := 12.0
const FOOT := 4.0                # clear of the sideways scroll bar
const FOOT_DOCK := 2.0           # compact bottom breathing room when docked under Broker / Market
const PEEK := 0.2                # the share of the next card that shows when the fleet is wider than the strip
const ART_SHAPE := 80.0 / 280.0  # the card portrait's height for its width; a taller well would only add empty bars
const ART_H := Vector2(44, 64)   # the least and the most a standalone / Recovered Refits card's picture well stands
const ART_H_BAY := Vector2(42, 48)   # slightly trimmer ceiling over the 3D bay so Dry Dock keeps > 60% bay at 1.3x
const ART_W_DOCK := 54.0
const ART_H_DOCK := Vector2(34, 38)
const NAME_SIZES := [22.0, 20.0, 18.0, 17.0]
const NAME_SIZES_DOCK := [18.0, 17.0]

var C
var k := 1.0
var sy_theme: SYTheme
var row: HBoxContainer
var summary: HBoxContainer       # the one-line read-out; its host places it under the strip
var pager: HBoxContainer         # "4 of 5" between two chevrons while the strip scrolls; its host places it
var over_scene := false          # the strip lies over a live scene (the gantry): its loose words take a dark scrim
var hover_only := false          # the read-out shows only for a ship other than the selected one (the yard's bench has that one)
var _art := Callable()           # (ship) -> a YardPortrait dictionary; empty: the strip makes its own
var _cards := {}                 # uid -> its card button
var _portraits := {}
var _reveal_uid := ""
var _words: Label                # the summary's line
var _facts := {}                 # uid -> [full line, line without the ability's rule]
var _names: Array[Label] = []
var _wells: Array[Control] = []
var _classes: Array[Label] = []
var _tag_slots: Array[Control] = []
var _tags: Array[Control] = []
var _card_layouts: Array[Dictionary] = []
var _whole := 0                  # how many whole cards the strip shows at once
var _count: Label
var _selected := ""
var _shown := ""
var _dock_compact := false


func set_dock_compact(on: bool) -> void:
	if _dock_compact == on:
		return
	_dock_compact = on
	_sync_card_layouts()
	_fit_width()
	_fit_summary()


## Computes the summary line's required minimum height for `avail_w` (viewport px) without reading stale hidden widths.
func summary_min_height(avail_w: float = -1.0) -> float:
	_fit_summary(avail_w)
	if _words == null:
		return 0.0
	return _words.custom_minimum_size.y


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
	custom_minimum_size.y = _tag_height() + Kit.px(2.0 + CARD_H + FOOT, k)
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
	_words.add_theme_constant_override("line_spacing", 0)   # _fit_summary keeps its room by the lines alone
	read[1].add_child(_words)
	summary.resized.connect(_fit_summary)
	_build_pager()
	tree_exiting.connect(func():
		for loose in [summary, pager]:
			if is_instance_valid(loose) and loose.get_parent() == null: loose.queue_free())


func _build_pager() -> void:
	pager = HBoxContainer.new()
	pager.name = "FleetPager"
	pager.mouse_filter = MOUSE_FILTER_IGNORE
	pager.add_theme_constant_override("separation", Kit.px(8, k))
	pager.add_child(T3.step_button(k, -1, _step.bind(-1)))
	_count = Kit.label("", 17, k, SYTheme.TEXT, Kit.mono_font(), false)
	_count.name = "FleetCount"
	_count.size_flags_vertical = SIZE_SHRINK_CENTER
	pager.add_child(_count)
	pager.add_child(T3.step_button(k, 1, _step.bind(1)))
	for step in [pager.get_child(0), pager.get_child(2)]:
		step.tooltip_text = "Scroll the fleet"
		step.custom_minimum_size.y = Kit.px(24, k)   # no taller than the words beside it
	pager.hide()
	var bar := get_h_scroll_bar()
	bar.value_changed.connect(func(_v): _tell_pager())
	bar.changed.connect(_tell_pager)


func _step(dir: int) -> void:
	if _cards.is_empty(): return
	scroll_horizontal += dir * int((_cards.values()[0] as Control).custom_minimum_size.x + Kit.px(GAP, k))


func _tell_pager() -> void:
	if pager == null: return
	pager.visible = _whole < _cards.size()
	_count.text = "%d of %d" % [_whole, _cards.size()]
	var bar := get_h_scroll_bar()
	(pager.get_child(0) as Button).disabled = bar.value <= bar.min_value + 0.5
	(pager.get_child(2) as Button).disabled = bar.value >= bar.max_value - bar.page - 0.5


func show_fleet(fleet: Array, selected_uid: String, flag_uid: String) -> void:
	for child in row.get_children():
		row.remove_child(child)
		child.queue_free()
	_cards.clear()
	_facts.clear()
	_names.clear()
	_wells.clear()
	_classes.clear()
	_tag_slots.clear()
	_tags.clear()
	_card_layouts.clear()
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


# Every ship gets a card, side by side: the whole fleet when it fits, else as many whole cards as do and the edge of the
# next one.
func _fit_width() -> void:
	var card_w := float(Kit.px(CARD_W_DOCK if _dock_compact else CARD_W, k))
	_whole = _cards.size()
	if size.x > 0.0 and not _cards.is_empty():
		var gap := float(Kit.px(GAP, k))
		var least := float(Kit.px(CARD_W_DOCK_MIN if _dock_compact else CARD_W_MIN, k))
		if least * _whole + gap * (_whole - 1) <= size.x + 0.5:
			card_w = clampf(floorf((size.x - gap * (_whole - 1)) / _whole), least, card_w)
		else:
			_whole = mini(_whole - 1, maxi(1, int(floorf((size.x - least * PEEK) / (least + gap)))))
			card_w = clampf(floorf((size.x - gap * _whole) / (_whole + PEEK)), least, card_w)
	for card: Button in _cards.values():
		card.custom_minimum_size.x = card_w
	var room := card_w - Kit.px(SIDE_PAD, k) * 2.0
	_fit_names(room)
	for entry: Dictionary in _card_layouts: _align_bars(entry, room)
	if _dock_compact:
		for well in _wells:
			well.custom_minimum_size = Vector2(Kit.px(ART_W_DOCK, k), Kit.px(ART_H_DOCK.y, k))
	else:
		var art_h := _art_bounds()
		for well in _wells:
			well.custom_minimum_size = Vector2(0.0, clampf(ceilf(room * ART_SHAPE) + Kit.px(4, k), Kit.px(art_h.x, k), Kit.px(art_h.y, k)))
	_fit_height()
	_tell_pager()
	if _dock_compact:
		_fit_summary()


# One header height for every card so the class, picture and bars line up across the row (issue 4299). Dry Dock keeps
# two lines at least; full-width docked cards on Broker / Market stay on one line unless a name truly wraps.
func _fit_names(room: float) -> void:
	if _names.is_empty(): return
	var face := Kit.head_font()
	var sizes: Array = NAME_SIZES_DOCK if _dock_compact else NAME_SIZES
	var max_lines := 1.0 if _dock_compact else 2.0
	var tall := face.get_height(Kit.px(sizes[0], k)) * max_lines
	for l in _names:
		var fs := Kit.px(sizes[-1], k)
		for design in sizes:
			var try_px := Kit.px(design, k)
			var widest := 0.0
			for word in l.text.split(" ", false):
				widest = maxf(widest, face.get_string_size(word, HORIZONTAL_ALIGNMENT_LEFT, -1, try_px).x)
			var high := face.get_multiline_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, room, try_px).y
			if widest <= room and high <= face.get_height(try_px) * max_lines + 0.5:
				fs = try_px
				break
		l.add_theme_font_size_override("font_size", fs)
		tall = maxf(tall, face.get_multiline_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, room, fs).y)
	for l in _names:
		l.custom_minimum_size = Vector2(0, ceilf(tall))
	var body := Kit.body_font()   # a long class ("Super-dreadnought") takes two lines: then every card keeps two
	var fs := Kit.px(17, k)
	var class_room := room
	if _dock_compact:
		class_room = maxf(float(Kit.px(110, k)), (room - float(Kit.px(ART_W_DOCK + 12.0, k))) * 0.52)
	var two := body.get_height(fs)
	for l in _classes:
		two = maxf(two, body.get_multiline_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, class_room, fs).y)
	for l in _classes:
		l.custom_minimum_size.y = ceilf(two)


# Exact measured height of the active / flagship tag row above each card so zero pixels protrude at any scale (1280x1024+).
func _tag_height() -> float:
	var h := maxf(float(Kit.px(TAG_H, k)), ceilf(Kit.head_font().get_height(Kit.px(17, k))) + 3.0)
	for tag: Control in _tags:
		if is_instance_valid(tag):
			h = maxf(h, ceilf(maxf(tag.get_combined_minimum_size().y, tag.size.y)))
	return h


# One height for the row: its tallest card. The bars at a card's foot are never cut and the cards line up.
func _fit_height() -> void:
	var tag_h := _tag_height()
	for ts: Control in _tag_slots:
		if is_instance_valid(ts):
			ts.custom_minimum_size.y = tag_h
	var tall := float(Kit.px(CARD_H_DOCK if _dock_compact else CARD_H, k))
	for card: Button in _cards.values():
		tall = maxf(tall, ceilf((card.get_child(0) as Control).get_combined_minimum_size().y))
	for card: Button in _cards.values():
		card.custom_minimum_size.y = tall
	var slot_sep := Kit.px(1 if _dock_compact else 2, k)
	var foot_h := Kit.px(FOOT_DOCK if _dock_compact else FOOT, k)
	custom_minimum_size.y = tall + tag_h + slot_sep * 2 + foot_h


## Shows a ship on the summary line; "" goes back to the selected ship.
func tell(uid: String) -> void:
	_shown = uid if _facts.has(uid) else _selected
	_fit_summary()


# The same height whichever ship is shown, so nothing under the strip moves as the pointer crosses the cards: one line
# with the ability's rule where every ship's facts fit, else the ability's name alone, wrapped if it must.
func _fit_summary(avail_w: float = -1.0) -> void:
	if _words == null: return
	summary.visible = not _facts.is_empty() and (not hover_only or _shown != _selected)
	if _facts.is_empty(): return
	var face := _words.get_theme_font("font")
	var font_px := _words.get_theme_font_size("font_size")
	var chrome := float(Kit.px(44.0, k))   # scrim margins + AccentRule + separation + safety margin
	if pager != null and pager.visible:
		chrome += maxf(pager.size.x, pager.get_combined_minimum_size().x) + float(Kit.px(24.0, k))
	var room := 100000.0
	if avail_w > 1.0:
		room = maxf(float(Kit.px(120.0, k)), avail_w - chrome)
	elif _dock_compact and size.x > 1.0:
		room = maxf(float(Kit.px(120.0, k)), size.x - chrome)
	elif summary.visible and _words.size.x > 1.0:
		room = _words.size.x
	elif size.x > 1.0:
		room = maxf(float(Kit.px(120.0, k)), size.x - chrome)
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
	tag_slot.custom_minimum_size.y = _tag_height()
	tag_slot.mouse_filter = MOUSE_FILTER_IGNORE
	_tag_slots.append(tag_slot)
	slot.add_child(tag_slot)
	var tags := PackedStringArray()
	if active: tags.append("ACTIVE")
	if is_flag: tags.append("FLAGSHIP")
	if not tags.is_empty():
		var tag := Kit.label(" · ".join(tags), 17, k, SYTheme.EMBER if active else SYTheme.TEXT2, Kit.head_font(), true)
		tag.name = "CardTag"
		tag.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		if over_scene:   # words over the live gantry stand on the kit's scrim, as wide as they are (issue 4299)
			tag.add_theme_stylebox_override("normal", T3.scrim_box(k, 8.0, 0.0))
			tag.autowrap_mode = TextServer.AUTOWRAP_OFF
			tag.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
			tag.grow_vertical = GROW_DIRECTION_BEGIN
		else:
			tag.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		_tags.append(tag)
		tag.minimum_size_changed.connect(_fit_height)
		tag.resized.connect(_fit_height)
		tag_slot.add_child(tag)
		tag_slot.custom_minimum_size.y = _tag_height()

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
	inset.add_theme_constant_override("margin_top", Kit.px(6, k))
	inset.add_theme_constant_override("margin_bottom", Kit.px(10, k))   # the command art keeps a 2 px drop shadow
	b.add_child(inset)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", Kit.px(2, k))
	inset.add_child(col)

	var ship_name := Kit.role_label(str(ship["name"]).to_upper(), "Shipyard list", "name", k, SYTheme.TEXT, Kit.head_font())
	ship_name.name = "ShipName"
	ship_name.autowrap_mode = TextServer.AUTOWRAP_WORD
	ship_name.size_flags_horizontal = SIZE_EXPAND_FILL
	_names.append(_header(ship_name))
	col.add_child(ship_name)

	var v_body := VBoxContainer.new()
	v_body.add_theme_constant_override("separation", Kit.px(2, k))
	v_body.size_flags_horizontal = SIZE_EXPAND_FILL
	v_body.size_flags_vertical = SIZE_EXPAND_FILL
	col.add_child(v_body)

	var h_body := HBoxContainer.new()
	h_body.add_theme_constant_override("separation", Kit.px(6, k))
	h_body.size_flags_horizontal = SIZE_EXPAND_FILL
	h_body.size_flags_vertical = SIZE_EXPAND_FILL
	h_body.visible = false
	col.add_child(h_body)

	var mid_col := VBoxContainer.new()
	mid_col.add_theme_constant_override("separation", Kit.px(2, k))
	mid_col.size_flags_horizontal = SIZE_EXPAND_FILL
	mid_col.size_flags_stretch_ratio = 1.12
	mid_col.size_flags_vertical = SIZE_SHRINK_CENTER
	h_body.add_child(mid_col)

	var bar_col := VBoxContainer.new()
	bar_col.add_theme_constant_override("separation", Kit.px(2, k))
	bar_col.size_flags_horizontal = SIZE_EXPAND_FILL
	bar_col.size_flags_stretch_ratio = 1.0
	bar_col.size_flags_vertical = SIZE_SHRINK_CENTER
	h_body.add_child(bar_col)

	var class_line := Kit.label("%s · Mk %s" % [C.clsName(hull["cls"]), C.roman(ship["mk"])], 17, k, SYTheme.TEXT2, null, true, 58)
	class_line.name = "ShipClass"
	_classes.append(_header(class_line))
	var well := art_well(C, ship, _portrait(ship), sy_theme, k)
	well.custom_minimum_size.y = Kit.px(_art_bounds().x, k)
	well.size_flags_vertical = SIZE_EXPAND_FILL
	_wells.append(well)
	var has_shield := float(d["shMax"]) > 0.0
	var bar_label_w := 78.0 if hull_word == "Carapace" else 54.0
	var hull_bar := _bar(hull_word, float(ship["hp"]) / maxf(full, 1.0), GS.hull_tint(float(ship["hp"]), full, SYTheme.HULL_BONE), bar_label_w)
	hull_bar.name = "HullBar"
	var shield_bar: HBoxContainer = _bar("Shield", 1.0, SYTheme.GLACIER, bar_label_w) if has_shield else HBoxContainer.new()
	shield_bar.name = "ShieldBar"
	shield_bar.visible = has_shield
	var slots_row := slot_row(C, ship, k, SYTheme.TEXT2, bar_label_w, 8.0)

	var layout_entry := {
		"slot": slot, "foot": foot, "inset": inset, "col": col, "v_body": v_body, "h_body": h_body, "mid_col": mid_col, "bar_col": bar_col,
		"class_line": class_line, "well": well, "hull_bar": hull_bar, "shield_bar": shield_bar, "slots_row": slots_row, "bar_label_w": bar_label_w,
	}
	_card_layouts.append(layout_entry)
	_apply_card_layout(layout_entry)

	_ignore_input(inset)
	# A long name wraps to two lines (issue 3005: wrap, never truncate); the row grows to keep every line inside its card.
	inset.minimum_size_changed.connect(_fit_height)
	inset.resized.connect(_fit_height)
	return slot


func _art_bounds() -> Vector2:
	if _dock_compact:
		return ART_H_DOCK
	return ART_H_BAY if over_scene else ART_H


func _sync_card_layouts() -> void:
	for entry: Dictionary in _card_layouts:
		_apply_card_layout(entry)


func _apply_card_layout(entry: Dictionary) -> void:
	var slot: VBoxContainer = entry["slot"]
	var foot: Control = entry["foot"]
	var inset: MarginContainer = entry["inset"]
	var col: VBoxContainer = entry["col"]
	var v_body: VBoxContainer = entry["v_body"]
	var h_body: HBoxContainer = entry["h_body"]
	var mid_col: VBoxContainer = entry["mid_col"]
	var bar_col: VBoxContainer = entry["bar_col"]
	var class_line: Control = entry["class_line"]
	var well: Control = entry["well"]
	var hull_bar: Control = entry["hull_bar"]
	var shield_bar: Control = entry["shield_bar"]
	var slots_row: Control = entry["slots_row"]
	if not is_instance_valid(inset) or not is_instance_valid(v_body) or not is_instance_valid(h_body):
		return
	var sep_px := Kit.px(1 if _dock_compact else 2, k)
	slot.add_theme_constant_override("separation", sep_px)
	foot.custom_minimum_size.y = Kit.px(FOOT_DOCK if _dock_compact else FOOT, k)
	col.add_theme_constant_override("separation", sep_px)
	mid_col.add_theme_constant_override("separation", sep_px)
	bar_col.add_theme_constant_override("separation", sep_px)
	inset.add_theme_constant_override("margin_top", Kit.px(3 if _dock_compact else 6, k))
	inset.add_theme_constant_override("margin_bottom", Kit.px(6 if _dock_compact else 10, k))
	if _dock_compact:
		v_body.visible = false
		h_body.visible = true
		_move_child(well, h_body)
		h_body.move_child(well, 0)
		_move_child(class_line, mid_col)
		_move_child(slots_row, mid_col)
		_move_child(hull_bar, bar_col)
		_move_child(shield_bar, bar_col)
		well.size_flags_horizontal = SIZE_SHRINK_BEGIN
		well.size_flags_vertical = SIZE_SHRINK_CENTER
		well.custom_minimum_size = Vector2(Kit.px(ART_W_DOCK, k), Kit.px(ART_H_DOCK.y, k))
	else:
		h_body.visible = false
		v_body.visible = true
		for child: Control in [class_line, well, hull_bar, shield_bar, slots_row]:
			_move_child(child, v_body)
		well.size_flags_horizontal = SIZE_EXPAND_FILL
		well.size_flags_vertical = SIZE_EXPAND_FILL
		well.custom_minimum_size.x = 0.0
	_align_bars(entry)


func _align_bars(entry: Dictionary, room := -1.0) -> void:
	var bar_w: float = entry["bar_label_w"]; var col_w := bar_w; var sep := 8.0
	var slots_row: HBoxContainer = entry["slots_row"]; var slot_w := 50.0 if _dock_compact else bar_w; var slot_sep := 6.0 if _dock_compact else 8.0
	if not _dock_compact and room > 0.0:
		var tail: float = (slots_row.get_child(1) as Control).get_combined_minimum_size().x + (slots_row.get_child(2) as Control).get_combined_minimum_size().x
		if float(Kit.px(col_w, k)) + float(Kit.px(sep, k)) * 2.0 + tail > room + 0.5:
			var tight_w := 74.0 if bar_w > 60.0 else 50.0
			if float(Kit.px(tight_w, k)) + float(Kit.px(6.0, k)) * 2.0 + tail <= room + 0.5:
				col_w = tight_w; sep = 6.0; slot_w = tight_w; slot_sep = 6.0
			else: slot_w = 50.0; slot_sep = 6.0
	_set_row_cols(entry["hull_bar"], col_w, sep); _set_row_cols(entry["shield_bar"], col_w, sep); _set_row_cols(slots_row, slot_w, slot_sep)


func _set_row_cols(row_box: HBoxContainer, label_w: float, sep: float) -> void:
	if row_box.get_child_count() == 0: return
	row_box.add_theme_constant_override("separation", Kit.px(sep, k))
	(row_box.get_child(0) as Control).custom_minimum_size.x = Kit.px(label_w, k)


static func _move_child(child: Node, target: Node) -> void:
	if child.get_parent() == target:
		return
	if child.get_parent() != null:
		child.get_parent().remove_child(child)
	target.add_child(child)


# A header line whose height is the one _fit_names measured for the whole row. clip_text leaves its own wrapping out of the
# card's height: a name that wrapped at a passing width while the cards were being placed left the row a line too tall.
static func _header(l: Label) -> Label:
	l.clip_text = true
	l.add_theme_constant_override("line_spacing", 0)
	return l


# The summary line for one ship: [with the first sentence of its ability's rule, with the ability's name alone].
func _lines(ship: Dictionary, d: Dictionary, hull: Dictionary, hull_word: String) -> Array:
	var shield_part: String = " · Shield %s" % C.numstr(d["shMax"]) if float(d["shMax"]) > 0.0 else ""
	var facts := "%s · %s Mk %s · %s %s/%s%s" % [ship["name"], hull["n"], C.roman(ship["mk"]), hull_word,
		C.hull_text(ship["hp"]), C.hull_text(d["maxHp"]), shield_part]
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


## A ship's refit slots in one line, "Refits, two pips, 1/2": how many are taken and how many she has. Every screen that
## asks which ship should take a refit uses it.
static func slot_row(campaign, ship: Dictionary, scale_k: float, ink: Color, label_w := 50.0, sep := 6.0) -> HBoxContainer:
	var total := int(campaign.z0(campaign.HULLS[ship["tpl"]].get("slots")))
	var used: int = (ship["mods"] as Array).size() if ship.get("mods") is Array else 0
	var line := HBoxContainer.new()
	line.name = "SlotRow"
	line.mouse_filter = MOUSE_FILTER_IGNORE
	line.add_theme_constant_override("separation", Kit.px(sep, scale_k))   # three slots still fit the narrowest card
	var words := Kit.label("Grafts" if campaign._is_chorus() else "Refits", 17, scale_k, ink, null, false)
	words.custom_minimum_size.x = Kit.px(label_w, scale_k)
	line.add_child(words)
	line.add_child(T3.slot_pips(scale_k, used, total))
	var figure := Kit.label("%d/%d" % [used, total], 17, scale_k, ink, Kit.mono_font(), false)
	figure.name = "SlotFigure"
	line.add_child(figure)
	return line


func _bar(caption: String, share: float, tint: Color, label_w := 54.0) -> HBoxContainer:
	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", Kit.px(8, k))
	var words := Kit.label(caption, 17, k, SYTheme.TEXT2, null, true)
	words.custom_minimum_size.x = Kit.px(label_w, k)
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
static func art_well(C, ship: Dictionary, art: Dictionary, yard_theme: SYTheme, k: float, outline: Texture2D = null) -> PanelContainer:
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
		picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED   # the whole ship, never a cropped bow (issue 4299)
		YardPortrait.bind_target(art, picture)
	else:
		picture.texture = outline if outline != null else Kit.silhouette(HT.code_for(C.factionOfTpl(ship["tpl"]), str(C.HULLS[ship["tpl"]]["cls"])))
		picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		picture.modulate = SYTheme.SILHOUETTE_TINT
	well.add_child(picture)
	return well


static func _ignore_input(node: Control) -> void:
	node.mouse_filter = MOUSE_FILTER_IGNORE
	for child in node.get_children():
		if child is Control:
			_ignore_input(child)
