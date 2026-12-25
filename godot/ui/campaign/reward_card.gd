extends RefCounted
## Issues 4299 (A4) and 4545: the one card for a reward you choose: a protocol, a piece of salvage, a captain's perk, a
## refit. What it is on the left (its mark), then its name, one short line and who it helps, with the figure that decides
## it at the right beside its number key. The whole rule is on the hover, or beside the card a key has the focus on. It is
## a choice_button.gd, so it selects by click, Tab or digit and never commits by itself (reward_pick.gd). The marks,
## figures and words are read from the campaign's tables: reward_face.gd, and relic() here. Checked by
## ui/test/reward_cards_4a2_check.gd.

const ChoiceScript = preload("res://ui/campaign/choice_button.gd")
const Dialog = preload("res://ui/campaign/t3_dialog.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const Kit = preload("res://ui/theme/orders_kit.gd")
const GS = preload("res://ui/theme/glass_shell.gd")
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
const Icons = preload("res://ui/battle/icons/keel_icons.gd")

const RAIL := 126.0   # design px: the figure's column and the digit's, one width on every card, so the tags beside it line up
# Ryan's Look A, design px: one large mark in a well, and a small heavy one in its corner for what the reward works on.
const BADGE := 48.0
const HERO := 34.0
const CORNER := 18.0


# The hover's words for a player on the keys, as explain_chip.gd shows them: beside the dialog, else under the card or
# over it. It takes no space and no scroll box clips it.
class FullText extends PanelContainer:
	var _on: Control   # the control it speaks for and never covers
	var _scroll: ScrollContainer
	var _gap := 0.0

	func _init(on: Control, words: String, k: float) -> void:
		_on = on
		name = "RewardFull"
		visible = false
		top_level = true
		z_index = 1
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_gap = T3.px(10, k)
		add_theme_stylebox_override("panel", GS.tip(k))
		var said := Kit.label(words, 17, k, GS.TEXT)
		said.custom_minimum_size.x = T3.px(280, k)
		add_child(said)

	func _ready() -> void:
		var up := get_parent()
		while up != null and not up is ScrollContainer: up = up.get_parent()
		_scroll = up as ScrollContainer

	func _process(_delta: float) -> void:
		if not visible: return
		var bounds := get_viewport_rect().grow(-_gap)
		var card := _on.get_global_rect()
		var pos := Vector2(card.position.x, card.end.y + _gap)
		var beside := (_scroll.get_global_rect() if _scroll != null else card).end.x + 4.0 * _gap
		if beside + size.x <= bounds.end.x: pos = Vector2(beside, card.position.y)
		elif pos.y + size.y > bounds.end.y: pos.y = card.position.y - _gap - size.y
		global_position = pos.clamp(bounds.position, bounds.end - size).round()


## The whole rule behind a short line, on the control's hover and for the keys.
static func full_text(on: Control, words: String, k: float) -> void:
	on.tooltip_text = tip_lines(words)
	if words != "": for_keys(on, words, k)


## The whole rule in sight while a key has the focus on this control. A click or the pointer hides it: the mouse has the hover.
## by: the control that holds the rule, when it is not this one (a plain button holds no words but its own).
static func for_keys(on: Control, words: String, k: float, by: Control = null) -> void:
	on.accessibility_description = words
	var full := FullText.new(on, words, k)
	(on if by == null else by).add_child(full)
	on.focus_entered.connect(func(): full.visible = not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT))
	on.focus_exited.connect(full.hide)
	on.mouse_entered.connect(full.hide)


## Words broken into lines for a tooltip, which does not wrap by itself.
static func tip_lines(text: String, width := 64) -> String:
	var out := PackedStringArray()
	for paragraph in text.split("\n"):
		var line := ""
		for word in paragraph.split(" "):
			if line != "" and line.length() + 1 + word.length() > width:
				out.append(line)
				line = word
			else:
				line = word if line == "" else line + " " + word
		out.append(line)
	return "\n".join(out)


## A piece of salvage as reward_face.gd gives a protocol: {icon, on, figure, short, hover}.
static func relic(C, id) -> Dictionary:
	return {"icon": C.relicIcon(id), "on": "", "figure": C.relicFigure(id), "short": C.relicShort(id), "hover": C.relicDesc(id) + "\n" + C.relicFlavour(id)}


## A reward's figure and short line as one sentence, where there is no card.
static func line(face: Dictionary) -> String:
	return "%s. %s" % [face["figure"], face["short"]]


## The part of a make() spec that comes from a reward's face, in its core's or its kind's colour.
static func dress(face: Dictionary, k: float, col: Color) -> Dictionary:
	return {"mark": badge(face["icon"], k, col, "", face["on"]), "figure": face["figure"], "effect": face["short"], "role": "short", "tip": face["hover"]}


## spec: name, effect, and optionally role (the effect's text role), tag, tag_col, who, mark (a Control for the badge), key
## (the digit), figure ("" keeps no rail), extra (more rows), off and tip (the whole rule, see full_text()).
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
	full_text(b, str(spec.get("tip", "")), k)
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
		else Kit.role_label(said, "Modals", str(spec.get("role", "detail")), k, T3.colour(&"text"), GS.sheet_body(), "detail")
	effect.name = "RewardEffect"
	effect.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	words.add_child(effect)
	if str(spec.get("who", "")) != "":
		var who := Kit.role_label(str(spec["who"]), "Modals", "fleet fit", k, T3.colour(&"text_quiet"), GS.sheet_medium(), "hint")
		who.name = "RewardWho"
		who.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		words.add_child(who)
	for extra in spec.get("extra", []): words.add_child(extra)
	var fig := str(spec.get("figure", ""))
	var side := HBoxContainer.new()
	side.mouse_filter = Control.MOUSE_FILTER_IGNORE
	side.add_theme_constant_override("separation", T3.px(14, k))
	side.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	side.name = "RewardRail"
	side.alignment = BoxContainer.ALIGNMENT_END
	row.add_child(side)
	if fig != "":
		side.custom_minimum_size.x = T3.px(RAIL, k)
		var parts := fig.split(" ", true, 1)   # the number over the whole of its unit: "+1" over "fleet CP"
		var chip := Dialog.column(0, k)
		chip.name = "RewardStat"
		chip.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		side.add_child(chip)
		var n := Kit.label(parts[0], 22, k, T3.colour(&"disabled") if off else UiF2.TEXT_BRIGHT, GS.num_bold(), false)
		n.name = "RewardFigure"
		chip.add_child(n)
		if parts.size() > 1: chip.add_child(Kit.label(parts[1], 17, k, T3.colour(&"disabled" if off else &"text_quiet"), GS.sheet_medium(), false))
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


## The badge at a card's left: a recessed well with a reward's mark (see mark()), and in its corner the heavy small one
## that says what the reward works on (on). A core's own letter (glyph) stands only in its dialog's head and on the card
## that eats it.
static func badge(kind: String, k: float, col := UiF2.TEXT_BRIGHT, glyph := "", on := "") -> PanelContainer:
	var p := PanelContainer.new()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	T3.recess(p, k)
	p.custom_minimum_size = Vector2.ONE * T3.px(BADGE, k)
	for s in [SIDE_LEFT, SIDE_RIGHT, SIDE_TOP, SIDE_BOTTOM]: p.get_theme_stylebox("panel").set_content_margin(s, 0.0 if on == "" else float(T3.px(2, k)))
	if glyph != "":
		var l := Kit.label(glyph, 20, k, T3.text_safe(col), GS.semi(), false)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		p.add_child(l)
		return p
	var hero := mark(kind, k, T3.text_safe(col))
	hero.custom_minimum_size = Vector2.ONE * T3.px(HERO, k)
	p.add_child(hero)
	if on != "":
		var corner := mark(on, k, T3.text_safe(col), true)
		corner.name = "RewardCorner"
		corner.custom_minimum_size = Vector2.ONE * T3.px(CORNER, k)
		p.add_child(corner)
		for way in ["size_flags_horizontal", "size_flags_vertical"]:
			hero.set(way, Control.SIZE_SHRINK_BEGIN)
			corner.set(way, Control.SIZE_SHRINK_END)
	return p


## One bare mark: the kit's own drawing for a crate, a perk or a refit, else the KEEL glyph of that name. heavy: the thicker
## cut that an 18 px mark needs.
static func mark(kind: String, k: float, col: Color, heavy := false) -> Control:
	if kind in ["salvage", "perk", "refit"]: return T3.reward_mark(kind, k, col)
	var t := TextureRect.new()
	t.texture = Icons.glyph(kind, heavy)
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
