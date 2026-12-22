extends RefCounted
## Tier 3 dialog pieces for the campaign's reward and briefing dialogs (issue 4269): the dialog's one frame, a filled
## ember go button, an unboxed accent column (a quote, a warning) and a label and body row on a shared column. Everything
## sits straight on the frame, so a dialog never nests a box in a box (R177). Art and colours come from t3_kit.gd.

const Kit = preload("res://ui/theme/orders_kit.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")
const UiF2 = preload("res://ui/theme/ui_f2_theme.gd")
const GS = preload("res://ui/theme/glass_shell.gd")

const LABEL_W := 132.0   # design px: the label column every row shares, so the bodies line up
const GO_INK := Color("#100c08")   # the kit's ink on filled ember
const DRAWBACK := "(?<![0-9A-Za-z])[-\\x{2212}][0-9]+%?(?! ?turn)( [a-z]+)?"   # a signed loss ("-20% damage"); a shorter reload ("reload time -1 turn") is a gain


# The dialog's one frame.
static func frame(box: PanelContainer, k: float) -> void:
	T3.frame(box, T3.IDENTITY, k)


# A finishing button from the host's fin() as the kit's filled ember go button: its own words, then a quiet Enter keycap
# (the dialog opens with this button focused, so Enter presses it).
static func go(b: Button, text: String, k: float, key := "Enter") -> Button:
	return _dress(b, text, k, key, "ember", T3.colour(&"disabled") if b != null and b.disabled else GO_INK)


# The same footer button while there is nothing to confirm yet: the kit's plain command face and quiet words, no ember.
static func quiet(b: Button, text: String, k: float) -> Button:
	return _dress(b, text, k, "", "cmd", T3.colour(&"text_quiet"))


# A second order beside the go button, at its height, with a letter key of its own.
static func order_words(b: Button, text: String, k: float, key := "") -> Button:
	return _dress(b, text, k, key, "cmd", T3.colour(&"disabled") if b != null and b.disabled else T3.colour(&"text"))


# One face, one line of words and at most one keycap. Dressing a button again changes all three in place, so a footer
# button keeps its focus while its words follow the pick.
static func _dress(b: Button, text: String, k: float, key: String, kind: String, ink: Color) -> Button:
	if b == null:
		return null
	var worn := b.get_node_or_null("GoWords")
	if worn != null and b.has_meta("go_fit"):
		worn.minimum_size_changed.disconnect(b.get_meta("go_fit"))
	for ch in b.get_children():
		b.remove_child(ch)
		ch.queue_free()
	T3.button(b, k, kind, 20.0)
	b.text = ""
	b.set_meta("go_text", text)
	b.set_meta("go_key", key)
	b.set_meta("go_kind", kind)
	var row := HBoxContainer.new()
	row.name = "GoWords"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", T3.px(10, k))
	row.set_anchors_preset(Control.PRESET_FULL_RECT)
	var l := Kit.label(text, 20, k, ink, GS.sheet_medium(), false)
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(l)
	if key != "":
		var cap := T3.keycap(key, k, b.disabled)
		cap.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(cap)
	b.add_child(row)
	# A label has no true size until its theme is live, so the button follows its words.
	var fit := func(): b.custom_minimum_size = Vector2(row.get_combined_minimum_size().x + T3.px(36, k), T3.px(46, k))
	row.minimum_size_changed.connect(fit)
	b.set_meta("go_fit", fit)
	fit.call()
	return b


# An unboxed block with a thin accent rule down its left side. Returns [row, column].
static func accent(col: Color, k: float) -> Array:
	var row := HBoxContainer.new()
	row.set_meta("keep", true)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", T3.px(14, k))
	var rule := ColorRect.new()
	rule.name = "AccentRule"
	rule.color = col
	rule.custom_minimum_size = Vector2(maxi(2, T3.px(3, k)), 0)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(rule)
	var v := column(4, k)
	row.add_child(v)
	return [row, v]


static func column(sep: float, k: float) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_theme_constant_override("separation", T3.px(sep, k))
	return v


# One row on the shared grid: a small caps label at the left, its words at the right. Returns [row, column].
static func row(label: String, col: Color, screen: String, k: float) -> Array:
	var h := HBoxContainer.new()
	h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	h.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_theme_constant_override("separation", T3.px(16, k))
	var l := Kit.role_label(label.to_upper(), screen, "label", k, col, GS.sheet_medium(), "hint")
	l.custom_minimum_size.x = T3.px(LABEL_W, k)
	l.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	l.set_meta("intel_label", true)
	h.add_child(l)
	var v := column(2, k)
	h.add_child(v)
	return [h, v]


# Words that always wrap in full, one label per block of the screen's text budget.
static func words(parent: Control, text: String, screen: String, role: String, k: float, col: Color, face: Font = null, style := "body") -> void:
	for block in Kit.text_blocks(text, Kit.text_cap(screen, role)[0]):
		var l := Kit.role_label(block, screen, role, k, col, face, style)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		l.add_theme_constant_override("line_spacing", T3.px(3, k))
		parent.add_child(l)


# What a refit or skill does, always whole: it wraps and is never cut, and a drawback inside it takes the warning tint.
# A drawback's figure and its word stay on one line ("-20% damage"), so no line is a lone red word (issue 4299).
# A sentence the rules wrote ("Slot taken by Reinforced fore plating."), with each refit named as its own card names it.
static func refit_names(C, text: String) -> String:
	for id in C.MODULES:
		var said: String = C.modName(id)
		if said != "" and text.contains(said): text = text.replace(said, T3.title_case(said))
	return text


# A kit disclosure whose link reads in Title Case like every other button; its meta keeps the plain title.
static func fold(parent: Control, title: String, screen: String, k: float) -> VBoxContainer:
	var box := Kit.disclosure(parent, title, screen, k)
	(parent.get_child(box.get_index() - 1) as Button).text = T3.title_case(title)
	return box


static func has_drawback(text: String) -> bool:
	return RegEx.create_from_string(DRAWBACK).search(text) != null


static func effect(text: String, k: float, col: Color, size := 18.0) -> RichTextLabel:
	var marked := ""
	var at := 0
	for m in RegEx.create_from_string(DRAWBACK).search_all(text):
		marked += text.substr(at, m.get_start() - at).replace("[", "[lb]")
		marked += "[color=#%s]%s[/color]" % [T3.colour(&"danger").to_html(false), m.get_string().replace(" ", "\u00a0")]
		at = m.get_end()
	marked += text.substr(at).replace("[", "[lb]")
	var r := RichTextLabel.new()
	r.bbcode_enabled = true
	r.fit_content = true
	r.scroll_active = false
	r.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	r.add_theme_font_override("normal_font", GS.sheet_body())
	r.add_theme_font_size_override("normal_font_size", T3.px(size, k))
	r.add_theme_color_override("default_color", col)
	r.text = marked
	return r


# The state boxes of a pick row (a wreck, a salvage choice) in the kit's command art: lit ember when it is the picked one.
static func pick_boxes(on: bool, k: float, pad_x: float, pad_y: float) -> Dictionary:
	var out := {}
	for st in ["normal", "hover", "pressed"]:
		var box := T3.cmd_box("cmd", "active" if on and st != "pressed" else st, k).duplicate() as StyleBoxTexture
		for side in [SIDE_LEFT, SIDE_RIGHT]:
			box.set_content_margin(side, T3.px(pad_x, k))
		for side in [SIDE_TOP, SIDE_BOTTOM]:
			box.set_content_margin(side, T3.px(pad_y, k))
		out[st] = box
	return out


# The host's key cap label on the kit's cap.
static func cap(l: Label, k: float) -> Label:
	l.add_theme_stylebox_override("normal", T3.keycap_box(k))
	l.add_theme_color_override("font_color", T3.colour(&"text_quiet"))
	return l


# A host button restyled as the kit's command key, its number key as the kit's keycap. The ember bar marks the go order.
static func order(b: Button, k: float, main := false) -> Button:
	if b == null:
		return null
	if main:
		T3.primary(b, k)
	else:
		T3.button(b, k)
	var cap := b.get_node_or_null("keycap") as Label
	if cap != null:
		cap.add_theme_stylebox_override("normal", T3.keycap_box(k, b.disabled))
		cap.add_theme_color_override("font_color", T3.colour(&"disabled") if b.disabled else T3.colour(&"text_quiet"))
	b.custom_minimum_size.y = maxf(b.custom_minimum_size.y, T3.px(44, k))
	return b
