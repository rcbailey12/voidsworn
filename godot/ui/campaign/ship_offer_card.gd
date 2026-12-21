extends VBoxContainer
## One wide offer row (issue 4158, Ryan's pick LD-07): the name and a line about it, then the art on the left with the
## figures beside it, then any more words, then the orders in `foot`. The row has no frame of its own (a frame marks a
## control, and the drawer already frames the list); the host draws a divider between rows.
## The figures read as on the shipyard's bench: the new value, then its signed change, green when better and red when worse.
## The host adds the buttons to `foot` and owns what they do. Refits use refit_offer_card.gd, which is this row with a
## module on it.

const GS := preload("res://ui/theme/glass_shell.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const SYTheme := preload("res://ui/theme/shipyard_theme.gd")
const PreviewOp := preload("res://campaign/preview_op.gd")
const FleetCardStrip := preload("res://ui/campaign/fleet_card_strip.gd")

# design px
const ART := Vector2(168, 92)
const ART_TIGHT := Vector2(128, 92)
const TIGHT_UNDER := 420.0       # a narrow drawer gives the figures the room

# An offered hull's figures, in the order of the bench's four tracks.
const HULL_FIGURES := [["hull", "Hull"], ["shield_pool", "Shield"], ["volley", "Volley"], ["speed", "Speed"]]

var C
var k := 1.0
var offer: Dictionary            # the ship on offer, or the ship a refit goes on
var title: Label
var line: Label
var beside: VBoxContainer        # right of the art: the figures, under any words about them
var figures: GridContainer
var body: VBoxContainer          # full width, under the art
var foot: VBoxContainer          # the orders
var _well: PanelContainer


## art: the ship's YardPortrait dictionary ({} or no texture: the side silhouette).
func setup_ship(campaign, scale_k: float, ship: Dictionary, yard_theme: SYTheme, art: Dictionary) -> void:
	var hull: Dictionary = campaign.HULLS[ship["tpl"]]
	_build(campaign, scale_k, ship, str(hull["n"]), "%s · %s CP" % [campaign.clsName(hull["cls"]), campaign.numstr(hull["cp"])],
		yard_theme, art)


## The offered hull's figures against an owned ship, or alone (against {}).
func compare_with(baseline: Dictionary) -> void:
	var now := PreviewOp.offer_stats(C, offer)   # issue 4212: a hull that takes the flag reads under its Aspect
	var was := PreviewOp.compare_stats(C, baseline) if not baseline.is_empty() else {}
	var rows := []
	for pair in HULL_FIGURES:
		var value := float(now[pair[0]])
		rows.append(figure(pair[0], "Carapace" if pair[0] == "hull" and C._is_chorus() else pair[1], value,
			value - float(was[pair[0]]) if not was.is_empty() else 0.0, value > float(was.get(pair[0], 0.0))))
	show_figures(rows)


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
			change = ("+" if row["delta"] > 0.0 else "\u2212") + figure_text(C, row["key"], absf(row["delta"]))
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
			return campaign.numstr(snappedf(value, 0.1))
	return campaign.numstr(snappedf(value, 0.01))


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
	figures = GridContainer.new()
	figures.name = "OfferFigures"
	figures.columns = 3
	figures.size_flags_horizontal = SIZE_EXPAND_FILL
	figures.add_theme_constant_override("h_separation", Kit.px(8, k))
	figures.add_theme_constant_override("v_separation", 0)
	figures.hide()
	beside.add_child(figures)

	body = _column(4)
	add_child(body)
	foot = _column(6)
	add_child(foot)
	resized.connect(_fit_art)


func _fit_art() -> void:
	_well.custom_minimum_size = (ART_TIGHT if size.x < TIGHT_UNDER * k else ART) * k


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
