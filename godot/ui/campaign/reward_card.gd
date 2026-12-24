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
const Icons = preload("res://ui/battle/icons/keel_icons.gd")

# How the rules word a figure, and the figure and stat a card shows for it. The first line that matches wins, so a gain
# beats the condition it hangs on ("below 30% hull ... +20% damage"). A cut ("12% less hull damage") names no stat.
const STAT := "(?: (?:more |maximum |ship |fleet |hull )?(?<u>armor|hull|damage|evasion|aim|speed|movement|turn|critical|command|credits|biomass|experience)\\b(?! cut))?"
const FIGURES := [
	["reload time (?<n>-[0-9]+) (?<u>turn)", "{n} {u}"],
	["(?<u>cooldown)s? (?<n>-[0-9]+)", "{n} {u}"],
	["(?<![0-9A-Za-z.])(?<n>\\+[0-9]+(\\.[0-9]+)?%?)" + STAT, "{n} {u}"],
	["(?<n>[0-9]+) percentage points(?: of (?<u>critical))?", "+{n}% {u}"],
	["(?<![-\\x{2212}0-9A-Za-z.])(?<n>[0-9]+(\\.[0-9]+)?%)" + STAT, "{n} {u}"],
	["(?<![0-9A-Za-z])x(?<n>[0-9](\\.[0-9]+)?)", "x{n}"],
	["(?<n>[0-9]+(\\.[0-9]+)?) times (?<u>damage)", "x{n} {u}"],
	["aims (?<n>[0-9]+) better", "+{n} aim"],
	["(?<n>[0-9]+) harder to hit", "+{n} evasion"],
	["(?<n>[0-9]+) points of (?<u>accuracy)", "+{n} {u}"],
	["gains (?<n>[0-9]+) (?<u>movement)", "+{n} {u}"],
	["(?:deal|deals|dealing|for|regenerates) (?<n>[0-9]+) (?:hull )?(?<u>damage|hull)", "{n} {u}"],
	["(?<n>[0-9]+) (?:or more )?(?<u>hex(es)?)\\b", "{n} {u}"],
	["(?<n>[0-9]+) (?<u>round) sooner", "-{n} {u}"],
]
# What a reward is about, by the same words: the KEEL glyph of the first line that matches (the battle deck's own icons).
const KINDS := [["ram", "\\brams?\\b"], ["brace", "\\bbrac(e|ing)\\b|while braced"], ["lance", "\\blances?\\b"], ["torpedo", "torpedo"],
	["wings", "squadron|launch ships|your wings|carrier"], ["fire_effect", "start a fire|ignit|explode|erupt"],
	["command", "command|experience"], ["salvage", "credits|biomass"], ["shield", "shield"], ["repair", "repairs?\\b|regenerates|restarts"],
	["turn", "cooldown|ready again"], ["move", "movement|speed|evasion|turn allowance|harder to hit"], ["arc", "rear arc|from behind"],
	["focus", "\\baims?\\b|critical|accuracy|hits at|long-range|cannot target|mark the target"], ["hull", "armor|less hull damage|(maximum|more|1) hull"]]
const RAIL := 126.0   # design px: the figure's column and the digit's, one width on every card, so the tags beside it line up
static var _res := {}   # not GPU: compiled text patterns


static func _match(pattern: String, text: String) -> RegExMatch:
	if not _res.has(pattern): _res[pattern] = RegEx.create_from_string(pattern)
	return _res[pattern].search(text)


# The gain a player compares first, with the stat it moves when the rules name it: "+15% damage", "30 damage", "3 hexes",
# "+15 aim". "" when the effect has no such figure. An aside in brackets never leads.
static func key_figure(effect: String) -> String:
	var said := effect
	while said.contains("(") and said.find(")", said.find("(")) > 0:
		said = said.erase(said.find("("), said.find(")", said.find("(")) - said.find("(") + 1)
	for row: Array in FIGURES:
		var m := _match(row[0], said)
		if m != null: return str(row[1]).format({"n": m.get_string("n"), "u": m.get_string("u")}).strip_edges()
	return ""


static func kind_of(effect: String) -> String:
	for row: Array in KINDS:
		if _match("(?i)" + row[1], effect.get_slice(" Epic:", 0)) != null: return row[0]
	return "battery"


## spec: name, effect, and optionally tag, tag_col, who, mark (a Control for the badge), key (the digit), figure, off and
## tip (the flavour line, on the card's hover). A host that sets figure to "" lists cards with no figures: no rail is kept.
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
	b.tooltip_text = str(spec.get("tip", ""))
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
	side.name = "RewardRail"
	side.alignment = BoxContainer.ALIGNMENT_END
	if fig != "" or not spec.has("figure"): side.custom_minimum_size.x = T3.px(RAIL, k)
	row.add_child(side)
	if fig != "":
		var chip := Dialog.column(0, k)   # the figure over the stat it moves
		chip.name = "RewardStat"
		chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		side.add_child(chip)
		var n := Kit.label(fig.get_slice(" ", 0), 22, k, T3.colour(&"disabled") if off else UiF2.TEXT_BRIGHT, GS.num_bold(), false)
		n.name = "RewardFigure"
		chip.add_child(n)
		if fig.contains(" "): chip.add_child(Kit.label(fig.get_slice(" ", 1), 17, k, T3.colour(&"disabled" if off else &"text_quiet"), GS.sheet_medium(), false))
		for l: Label in chip.get_children(): l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	if str(spec.get("key", "")) != "":
		side.add_child(digit(str(spec["key"]), k))
	return b


# The number key as the kit's keycap, sized so one digit and the next line up down a column of cards.
static func digit(key: String, k: float) -> PanelContainer:
	var cap := T3.keycap(key, k)
	cap.name = "keycap"
	cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return cap


## The badge at a card's left: a recessed plate with a mark (see mark()) or a core's own glyph.
static func badge(kind: String, k: float, col := UiF2.TEXT_BRIGHT, glyph := "") -> PanelContainer:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	T3.recess(p, k)
	var side := float(T3.px(42, k))
	p.custom_minimum_size = Vector2(side, side)
	for s in [SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]: p.get_theme_stylebox("panel").set_content_margin(s, 0.0)
	if glyph != "":
		var l := Kit.label(glyph, 20, k, T3.text_safe(col), GS.semi(), false)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		p.add_child(l)
	else:
		p.add_child(mark(kind, k, T3.text_safe(col)))
	return p


## One bare mark: the kit's own drawing for a crate, a perk or a refit, else the KEEL glyph of that name.
static func mark(kind: String, k: float, col: Color) -> Control:
	if kind in ["salvage", "perk", "refit"]: return T3.reward_mark(kind, k, col)
	var t := TextureRect.new()
	t.texture = Icons.glyph(kind)
	t.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	t.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	t.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	t.custom_minimum_size = Vector2.ONE * T3.px(28, k)
	t.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	t.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	t.mouse_filter = Control.MOUSE_FILTER_IGNORE
	t.modulate = col
	t.set_meta("reward_mark", kind)
	return t
