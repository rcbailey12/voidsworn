extends ScrollContainer
## Refs #4831. Only the roster scrolls. Shipyard owns the two orders below it and dispatches every repair.

signal ship_picked(ship: Dictionary)

const Kit := preload("res://ui/theme/orders_kit.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Gauge := preload("res://ui/theme/t3/t3_hull_gauge.gd")
const Deck := preload("res://ui/battle/deck_parts.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const HT := preload("res://render/hull_table.gd")
const CARD_W := 316
const WIDTH := CARD_W + 12

var row := VBoxContainer.new()
var yard
var k := 1.0
var _cards := {}
var _show_uid := ""


func setup(host) -> void:
	yard = host
	k = yard.k
	name = "FleetColumnScroll"
	follow_focus = true
	horizontal_scroll_mode = SCROLL_MODE_DISABLED
	size_flags_vertical = SIZE_EXPAND_FILL
	row.name = "FleetCards"
	add_child(row)
	row.sort_children.connect(_reveal_card, CONNECT_DEFERRED)
	resized.connect(_fit)


func show_fleet(fleet: Array, selected_uid: String, flag_uid: String) -> void:
	yard._clear(row)
	_cards.clear()
	for ship: Dictionary in fleet:
		var uid := str(ship.uid)
		var card := _card(ship, uid == selected_uid, uid == flag_uid, fleet.size() <= 3)
		row.add_child(card)
		_cards[uid] = card
	_fit()
	reveal(selected_uid)


func _fit() -> void:
	# Six compact cards fill the view. Keep the same pitch as the roster grows past six.
	var gap := Kit.px(12, k)
	if _cards.size() >= 6:
		gap = maxi(gap, floori((size.y - 6 * Kit.px(116, k)) / 5.0))
	row.add_theme_constant_override("separation", gap)
	_reveal_card.call_deferred()


func card_for(uid: String) -> Button:
	return _cards.get(uid)


func reveal(uid: String) -> void:
	_show_uid = uid
	_reveal_card.call_deferred()


func _reveal_card() -> void:
	var card := card_for(_show_uid)
	if is_visible_in_tree() and card and card.size.y > 0.0:
		ensure_control_visible(card)


# The page may already have rebuilt, with a different order or a healthy card under the pointer.
static func guard_double_click(button: Button) -> void:
	button.gui_input.connect(func(event: InputEvent):
		if event is InputEventMouseButton and event.double_click: button.accept_event())


func _card(ship: Dictionary, picked: bool, flag: bool, tall: bool) -> Button:
	var c = yard.C
	var hull: Dictionary = c.HULLS[ship.tpl]
	var stats: Dictionary = c.derive(ship)
	var hp := float(ship.hp)
	var full := float(stats.maxHp)
	var height := 234 if tall else 116
	var card := Button.new()
	yard.sy_theme.style_fleet_card(card, k, picked)
	card.custom_minimum_size = Vector2(Kit.px(CARD_W, k), Kit.px(height, k))
	card.set_meta("yard_ship", str(ship.uid))
	card.pressed.connect(func(): ship_picked.emit(ship))
	guard_double_click(card)
	var used: int = ship.mods.size()
	var total := int(hull.get("slots", 0))
	card.tooltip_text = "%s%s\n%s Mk %s\n%s %d/%d" % [ship.name, " (Flagship)" if flag else "",
		hull.n, c.roman(ship.mk), "Grafts" if c._is_chorus() else "Refits", used, total]
	var title := _name_label(str(ship.name))
	_place(card, title, Rect2(14, 14 if tall else 4, 288, 52 if tall else 36))
	var shielded := float(stats.shMax) > 0
	var code := HT.template_code(c.factionOfTpl(ship.tpl), hull.cls, ship.tpl, HT.reviewed_ships())
	var gauge := Gauge.new()
	gauge.name = "HullGauge"
	var share := clampf(hp / maxf(full, 1.0), 0.0, 1.0)
	var tone := &"danger" if share < GS.HULL_WARN_FRACTION else &"hull"
	var box := Rect2(16, 68 if tall else 41, 216 if shielded else 284, 88 if tall else 25)
	gauge.setup(k, {"code": code, "flag": flag, "tone": tone, "left": share, "gone": 1.0 - share}, box.size)
	_place(card, gauge, box)
	if shielded:
		_shield(card, c.numstr(stats.shMax), box)
	var value := Kit.label("%s/%s" % [c.hull_text(hp), c.hull_text(full)], 18, k, T3.colour(&"text"), GS.num(), false)
	value.name = "HullLeft"
	value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_place(card, value, Rect2(14, height - 45, 116, 36))
	var slots := Control.new()
	slots.name = "RefitSlots"
	slots.set_meta("slots_used", used)
	slots.set_meta("slots_total", total)
	slots.draw.connect(_draw_slots.bind(slots, used, total))
	_place(card, slots, Rect2(132, height - 37, 56, 20))
	if hp < full:
		_repair(card, str(ship.uid), height)
	return card


func _name_label(words: String) -> Label:
	var font := Kit.head_font()
	var fs := 24
	while fs > 17 and font.get_string_size(words.to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.px(fs, k)).x > Kit.px(288, k):
		fs -= 1
	var title := Kit.label(words.to_upper(), fs, k, T3.colour(&"text"), font, true, 288)
	title.name = "ShipName"
	title.set_meta("text_screen", "Shipyard list")
	title.set_meta("text_role", "name")
	title.add_theme_constant_override("line_spacing", 0)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return title


func _shield(card: Button, words: String, box: Rect2) -> void:
	var arc := Line2D.new()
	arc.name = "ShieldArc"
	arc.default_color = T3.colour(&"shield")
	arc.width = 3.0 * k
	arc.antialiased = true
	for i in 19:
		var a := lerpf(-PI / 3.0, PI / 3.0, i / 18.0)
		arc.add_point((Vector2(box.end.x, box.get_center().y) + Vector2(13 * cos(a), box.size.y * 0.58 * sin(a))) * k)
	card.add_child(arc)
	var label := Kit.label(words, 18, k, arc.default_color, GS.num(), false)
	label.name = "ShieldPool"
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_place(card, label, Rect2(254, box.get_center().y - 12, 50, 24))


func _draw_slots(slots: Control, used: int, total: int) -> void:
	var gaps := maxi(0, total - 1) * Deck.HEX_GAP * k
	var width := minf(16 * k, (slots.size.x - gaps) / maxi(total, 1))
	var start := (slots.size - Vector2.RIGHT * (total * width + gaps)) * 0.5
	Deck.ruler_row(slots, start, {"n": total, "w": width, "h": slots.size.y}, used, 0, &"ready", k)


func _repair(card: Button, uid: String, height: int) -> void:
	var quote: Array = yard.C.preview_op("repair", uid)
	var unit := "bio" if str(quote[0].get("currency", "")) == "bio" else "cr"
	var button: Button = yard._campaign_button("%s %s" % [yard.C.numstr(quote[0].cost), unit], "repair", uid)
	button.name = "CardRepair"
	button.autowrap_mode = TextServer.AUTOWRAP_OFF
	button.icon = Icons.glyph("repair")
	button.expand_icon = true
	button.add_theme_constant_override("icon_max_width", Kit.px(20, k))
	for state in ["normal", "hover", "pressed", "focus", "hover_pressed"]:
		button.add_theme_color_override("icon_" + state + "_color", T3.colour(&"good"))
	button.alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.tooltip_text = yard._repair_words(quote)
	if button.disabled:
		button.tooltip_text += "\n" + str(quote[0].disabled_reason)
		T3.wire_refuse(button)
	guard_double_click(button)
	_place(card, button, Rect2(190, height - 46, 114, 38))


func _place(card: Button, part: Control, rect: Rect2) -> void:
	if not part is Button: part.mouse_filter = MOUSE_FILTER_IGNORE
	# Before entering the yard the default theme forces a 23 px line even at 720p.
	part.ready.connect(func(): part.size = (rect.size * k).round(), CONNECT_ONE_SHOT)
	card.add_child(part)
	part.position = (rect.position * k).round()
