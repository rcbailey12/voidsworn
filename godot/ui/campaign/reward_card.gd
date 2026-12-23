extends RefCounted
## Issue 4299 (A4): the one card for a reward you choose: a protocol, a piece of salvage, a captain's perk, a refit. What
## it is on the left (its mark), then its name, what it does in full and who it helps, with the figure that decides it at
## the right beside its number key. It is a choice_button.gd, so it selects by click, Tab or digit and never commits by
## itself (reward_pick.gd). Figures are read out of the rules' own effect text, never typed here.

const ChoiceScript = preload("res://ui/campaign/choice_button.gd")
const Dialog = preload("res://ui/campaign/t3_dialog.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")

const FIGURE := "(?<![0-9A-Za-z.])\\+[0-9]+(\\.[0-9]+)?%?|(?<![-\\x{2212}0-9A-Za-z.])[0-9]+(\\.[0-9]+)?%|(?<![0-9A-Za-z])x[0-9](\\.[0-9]+)?"
static var _figure_re: RegEx = null   # not GPU: compiled text pattern


# The gain a player compares first: "+15%", "25%", "x2". "" when the effect has no such figure.
static func key_figure(effect: String) -> String:
	if _figure_re == null:
		_figure_re = RegEx.create_from_string(FIGURE)
	var m := _figure_re.search(effect)
	return m.get_string() if m != null else ""


## spec: name, effect, and optionally tag, tag_col, who, mark (a Control for the badge), key (the digit), figure, off.
static func make(k: float, spec: Dictionary) -> PanelContainer:
	var off := bool(spec.get("off", false))
	var b := ChoiceScript.new()
	b.name = "RewardCard"
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var plain := Dialog.pick_boxes(false, k, 16.0, 11.0)
	b.setup(plain["normal"], plain["hover"], plain["pressed"], off)
	if not off: b.sb_selected = Dialog.pick_boxes(true, k, 16.0, 11.0)["normal"]
	b.ring = GS.focus_ring(k)
	b.set_meta("reward_card", true)
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", T3.px(16, k))
	b.add_child(row)
	if spec.get("mark") is Control:
		var mark: Control = spec["mark"]
		mark.name = "RewardMark"
		mark.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		row.add_child(mark)
	var words := Dialog.column(3, k)
	words.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(words)
	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_theme_constant_override("separation", T3.px(12, k))
	words.add_child(head)
	var title := Kit.role_label(T3.title_case(str(spec["name"])), "Modals", "choice", k, T3.colour(&"disabled") if off else UiF2.TEXT_BRIGHT, GS.semi())
	title.name = "RewardName"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	if str(spec.get("tag", "")) != "":
		var tag := Kit.role_label(str(spec["tag"]).to_upper(), "Modals", "requirement", k, T3.text_safe(spec.get("tag_col", T3.colour(&"text_quiet"))), GS.medium(), "hint")
		tag.autowrap_mode = TextServer.AUTOWRAP_OFF
		tag.name = "RewardTag"
		tag.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(tag)
	var said := str(spec["effect"])
	var effect: Control = Dialog.effect(said, k, T3.colour(&"text")) if Dialog.has_drawback(said) \
		else Kit.role_label(said, "Modals", "detail", k, T3.colour(&"text"), GS.sheet_body())
	effect.name = "RewardEffect"
	effect.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_child(effect)
	if str(spec.get("who", "")) != "":
		var who := Kit.role_label(str(spec["who"]), "Modals", "fleet fit", k, T3.colour(&"text_quiet"), GS.sheet_medium(), "hint")
		who.name = "RewardWho"
		who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		words.add_child(who)
	for extra in spec.get("extra", []): words.add_child(extra)
	var fig := str(spec["figure"]) if spec.has("figure") else key_figure(said)
	var side := HBoxContainer.new()
	side.mouse_filter = Control.MOUSE_FILTER_IGNORE
	side.add_theme_constant_override("separation", T3.px(14, k))
	side.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(side)
	if fig != "":
		var n := Kit.label(fig, 20, k, T3.colour(&"disabled") if off else UiF2.TEXT_BRIGHT, GS.num_bold(), false)
		n.name = "RewardFigure"
		side.add_child(n)
	if str(spec.get("key", "")) != "":
		side.add_child(digit(str(spec["key"]), k))
	return b


# The number key as the kit's keycap, sized so one digit and the next line up down a column of cards.
static func digit(key: String, k: float) -> PanelContainer:
	var cap := T3.keycap(key, k)
	cap.name = "keycap"
	cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return cap


## The badge at a card's left: a recessed plate with a drawn mark ("salvage", "perk", "refit") or a core's own glyph.
static func badge(kind: String, k: float, col := UiF2.TEXT_BRIGHT, glyph := "") -> PanelContainer:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	T3.recess(p, k)
	var side := float(T3.px(42, k))
	p.custom_minimum_size = Vector2(side, side)
	if glyph != "":
		for s in [SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]: p.get_theme_stylebox("panel").set_content_margin(s, 0.0)
		var l := Kit.label(glyph, 20, k, T3.text_safe(col), GS.semi(), false)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		p.add_child(l)
	else:
		p.add_child(T3.reward_mark(kind, k, T3.text_safe(col)))
	return p
