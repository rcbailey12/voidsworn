extends VBoxContainer
## One offer row. The row has no frame of its own (a frame marks a control, and the drawer already frames the list); the
## host draws a divider between rows. The host adds the buttons to `foot` and owns what they do.
## A hull (issue 4269, Ryan's pick U4A) is one compact row: its portrait, its name, class, cost, slots, guns and ability,
## then its order. It carries no figures: its stats and changes read once, on the bench, while the row is inspected.
## A refit (refit_offer_card.gd, issue 4158) is the wide form with a module on it: the art with the figures beside it. The
## figures read as on the bench: the new value, then its signed change, green when better and red when worse.

const GS := preload("res://ui/theme/glass_shell.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const PreviewOp := preload("res://campaign/preview_op.gd")
const FleetCardStrip := preload("res://ui/campaign/fleet_card_strip.gd")

# design px
const ART := Vector2(168, 92)
const ART_TIGHT := Vector2(128, 92)
const TIGHT_UNDER := 420.0       # a narrow drawer gives the figures the room
const HULL_ART := Vector2(124, 62)   # the shape of the portrait it holds, so a hull shows bow to stern (issue 4299)
const ORDER_W := 184.0           # the hull row's order column: "Buy 140 cr" on one line; a narrow drawer puts the order under the words
const ROW_PAD := Vector2(4, 8)

var C
var k := 1.0
var offer: Dictionary            # the ship on offer, or the ship a refit goes on
var title: Label
var line: Label
var beside: VBoxContainer        # right of the art: the figures, under any words about them
var figures: GridContainer       # a refit's figures; a hull row has none
var body: VBoxContainer          # full width, under the art
var foot: VBoxContainer          # the orders
var details: VBoxContainer       # a hull's folded details...
var opener: Button               # ...and the link that opens them
var tag: Label                   # VARIANT, beside a variant hull's name
var inspected := false:          # its offer is on the bench: the row lights and wears the kit's steel brackets
	set(on):
		inspected = on
		queue_redraw()
var _well: PanelContainer
var _words: VBoxContainer
var _fig_pad: Control = null


## art: the ship's YardPortrait dictionary ({} or no texture: the side silhouette). tight: a drawer too narrow for the order
## beside the words.
func setup_ship(campaign, scale_k: float, ship: Dictionary, yard_theme: SYTheme, art: Dictionary, tight := false) -> void:
	C = campaign
	k = scale_k
	offer = ship
	var hull: Dictionary = C.HULLS[ship["tpl"]]
	size_flags_horizontal = SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 0)
	var inset := MarginContainer.new()
	for side in ["left", "right"]:
		inset.add_theme_constant_override("margin_" + side, Kit.px(ROW_PAD.x, k))
	for side in ["top", "bottom"]:
		inset.add_theme_constant_override("margin_" + side, Kit.px(ROW_PAD.y, k))
	inset.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(inset)
	var column := _column(6)
	inset.add_child(column)
	var wide := HBoxContainer.new()
	wide.mouse_filter = MOUSE_FILTER_IGNORE
	wide.add_theme_constant_override("separation", Kit.px(8, k))
	column.add_child(wide)
	_well = FleetCardStrip.art_well(C, ship, art, yard_theme, k)
	_well.name = "OfferArt"
	_well.custom_minimum_size = HULL_ART * k
	_well.size_flags_vertical = SIZE_SHRINK_CENTER
	wide.add_child(_well)

	_words = _column(0)
	_words.size_flags_vertical = SIZE_SHRINK_CENTER
	wide.add_child(_words)
	var name_row := HFlowContainer.new()
	name_row.mouse_filter = MOUSE_FILTER_IGNORE
	name_row.add_theme_constant_override("h_separation", Kit.px(8, k))
	name_row.add_theme_constant_override("v_separation", Kit.px(2, k))
	_words.add_child(name_row)
	title = Kit.role_label(str(hull["n"]), "Shipyard list", "stock name", k, SYTheme.TEXT, Kit.medium_font())
	title.add_theme_font_size_override("font_size", Kit.px(18, k))
	name_row.add_child(title)
	if C.jt(hull.get("variant")):
		tag = Kit.label("VARIANT", 17, k, SYTheme.TEXT2, Kit.head_font(), false)
		tag.name = "VariantTag"
		tag.size_flags_vertical = SIZE_SHRINK_CENTER
		tag.tooltip_text = str(C.HULL_VARIANTS[hull["variant"]]["d"])
		tag.mouse_filter = MOUSE_FILTER_PASS
		name_row.add_child(tag)
	var slots := int(hull.get("slots", 0))
	line = Kit.role_label("%s · %s CP · %d %s slot%s" % [C.clsName(hull["cls"]), C.numstr(hull["cp"]), slots,
		"graft" if C._is_chorus() else "refit", "" if slots == 1 else "s"], "Shipyard list", "stats", k, SYTheme.TEXT2)
	_words.add_child(line)
	beside = _column(0)
	_words.add_child(beside)
	var arms := add_words(arms_line(C, ship), SYTheme.TEXT2, beside)
	arms.name = "OfferArms"
	arms.mouse_filter = MOUSE_FILTER_PASS
	arms.tooltip_text = str(C.ABILITIES.get(hull.get("ab"), {}).get("d", ""))

	foot = _column(2)
	foot.name = "OfferOrders"
	var order: BoxContainer
	if tight:
		order = HBoxContainer.new()
		order.add_theme_constant_override("separation", Kit.px(10, k))
		column.add_child(order)
	else:
		order = _column(2)
		order.custom_minimum_size.x = Kit.px(ORDER_W, k)
		order.size_flags_horizontal = SIZE_SHRINK_END
		order.size_flags_vertical = SIZE_SHRINK_CENTER
		wide.add_child(order)
	order.mouse_filter = MOUSE_FILTER_IGNORE

	body = _column(4)
	body.hide()
	column.add_child(body)
	details = Kit.disclosure(body, "Offer details", "Shipyard list", k)
	opener = body.get_child(0)
	body.remove_child(opener)
	opener.set_meta("offer_details", true)
	var clip := details.get_parent() as Control   # the body stays until the room has shut (issue 4721)
	clip.visibility_changed.connect(func(): body.visible = clip.visible)
	if tight:
		opener.size_flags_vertical = SIZE_SHRINK_CENTER
		foot.alignment = BoxContainer.ALIGNMENT_END
		order.add_child(opener)
		order.add_child(foot)
	else:
		order.add_child(foot)
		order.add_child(opener)
	_words.resized.connect(_fit_name)


## Its guns, each kind once, then its ability on the next line.
static func arms_line(campaign, ship: Dictionary) -> String:
	var guns := PackedStringArray()
	for w in campaign.derive(ship)["weapons"]:
		if not guns.has(str(w["n"])):
			guns.append(str(w["n"]))
	var ability: Dictionary = campaign.ABILITIES.get(campaign.HULLS[ship["tpl"]].get("ab"), {})
	return ", ".join(guns) + "\n" + str(ability.get("n", "No ability"))


# The name keeps one line, with its tag beside it, wherever it fits; a longer one wraps.
func _fit_name() -> void:
	var wants := ceilf(title.get_theme_font("font").get_string_size(title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, title.get_theme_font_size("font_size")).x) + 1.0
	title.custom_minimum_size.x = minf(wants, _words.size.x)


func _draw() -> void:
	if inspected:
		var all := Rect2(Vector2.ZERO, size)
		draw_style_box(GS.flat(Color(T3.colour(&"edge_lit"), 0.10)), all)
		T3.draw_brackets(self, all, T3.colour(&"edge_lit"), k, 10.0)


func figure(key: String, caption: String, value: float, delta: float, better: bool, tip := "") -> Dictionary:
	return {"key": key, "caption": caption, "value": value, "delta": delta, "better": better, "tip": tip}


func show_figures(rows: Array) -> void:
	for child in figures.get_children():
		figures.remove_child(child)
		child.queue_free()
	figures.visible = not rows.is_empty()
	for row: Dictionary in rows:
		var caption := Kit.label(row["caption"], 17, k, SYTheme.TEXT2, null, true)
		caption.size_flags_horizontal = SIZE_EXPAND_FILL
		if not row["tip"].is_empty():
			caption.tooltip_text = row["tip"]
			caption.mouse_filter = MOUSE_FILTER_PASS
		figures.add_child(caption)
		var value := _number(figure_text(C, row["key"], row["value"]), SYTheme.TEXT)
		value.set_meta("offer_figure", row["key"])
		figures.add_child(value)
		var change := ""
		if not is_zero_approx(row["delta"]):
			change = ("+" if row["delta"] > 0.0 else "\u2212") + change_text(C, row["key"], row["value"] - row["delta"], row["value"])
		var mark := _number(change, GS.VERD if row["better"] else SYTheme.HULL_LOW_BENCH)
		mark.set_meta("offer_delta", row["key"])
		figures.add_child(mark)


## A figure as the yard prints it, here and on the bench. Armor is a share (0.2); critical chance is already in
## percentage points (10), as the rules roll it.
static func figure_text(campaign, key: String, value: float) -> String:
	match key:
		"armor":
			return campaign.pct(value)
		"crit":
			return campaign.numstr(snappedf(value, 0.01)) + "%"
		"hull", "max_hull":
			return campaign.hull_text(value)
		"volley":
			return campaign.numstr(roundf(value))   # a whole number, as the hull reads (issue 4269: never "95.7")
	return campaign.numstr(snappedf(value, 0.01))


## The size of a change, without its sign. A volley's is the step between its two printed figures, so the sum on the screen
## adds up; a step too small to show there keeps its decimal.
static func change_text(campaign, key: String, was: float, now: float) -> String:
	if key == "volley":
		var step := absf(roundf(now) - roundf(was))
		return campaign.numstr(step if step > 0.0 else snappedf(absf(now - was), 0.1))
	return figure_text(campaign, key, absf(now - was))


func add_words(text: String, ink: Color = SYTheme.TEXT2, parent: Container = null) -> Label:
	var words := Kit.label(text, 17, k, ink, null, true, 58)
	(parent if parent != null else body).add_child(words)
	return words


func _build(campaign, scale_k: float, ship: Dictionary, heading: String, about: String, yard_theme: SYTheme, art: Dictionary) -> void:
	C = campaign
	k = scale_k
	offer = ship
	size_flags_horizontal = SIZE_EXPAND_FILL
	add_theme_constant_override("separation", Kit.px(6, k))
	var head := _column(0)
	add_child(head)
	title = Kit.role_label(heading, "Shipyard list", "stock name", k, SYTheme.TEXT, Kit.medium_font())
	title.size.x = Kit.px(380, k)   # until its list is first opened: an unplaced label wraps at every letter
	head.add_child(title)
	line = Kit.role_label(about, "Shipyard list", "stats", k, SYTheme.TEXT2)
	line.visible = not about.is_empty()
	head.add_child(line)

	var wide := HBoxContainer.new()
	wide.add_theme_constant_override("separation", Kit.px(12, k))
	add_child(wide)
	_well = FleetCardStrip.art_well(C, ship, art, yard_theme, k)
	_well.name = "OfferArt"
	_well.custom_minimum_size = ART * k
	_well.size_flags_vertical = SIZE_SHRINK_BEGIN
	wide.add_child(_well)
	beside = _column(4)
	wide.add_child(beside)
	var fig_row := HBoxContainer.new()
	fig_row.mouse_filter = MOUSE_FILTER_IGNORE
	fig_row.size_flags_horizontal = SIZE_EXPAND_FILL
	beside.add_child(fig_row)
	figures = GridContainer.new()
	figures.name = "OfferFigures"
	figures.columns = 3
	figures.size_flags_horizontal = SIZE_EXPAND_FILL
	figures.add_theme_constant_override("h_separation", Kit.px(10, k))
	figures.add_theme_constant_override("v_separation", 0)
	figures.hide()
	fig_row.add_child(figures)
	_fig_pad = Control.new()
	_fig_pad.mouse_filter = MOUSE_FILTER_IGNORE
	_fig_pad.size_flags_horizontal = SIZE_EXPAND_FILL
	_fig_pad.size_flags_stretch_ratio = 0.45
	_fig_pad.visible = false
	fig_row.add_child(_fig_pad)

	body = _column(4)
	add_child(body)
	foot = _column(6)
	add_child(foot)
	resized.connect(_fit_art)


func _fit_art() -> void:
	_well.custom_minimum_size = (ART_TIGHT if size.x < TIGHT_UNDER * k else ART) * k
	if is_instance_valid(_fig_pad):
		_fig_pad.visible = size.x >= 560.0 * k


func _number(text: String, ink: Color) -> Label:
	var l := Kit.label(text, 17, k, ink, Kit.mono_font(), false)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	l.size_flags_vertical = SIZE_SHRINK_BEGIN
	return l


func _column(gap: float) -> VBoxContainer:
	var col := VBoxContainer.new()
	col.size_flags_horizontal = SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", Kit.px(gap, k))
	return col
