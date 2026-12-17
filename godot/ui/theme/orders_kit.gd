extends RefCounted
# The orders kit (issue 1217, R333): the one set of front-end pieces every start screen builds from, so a fix made here
# reaches the title, Settings, Credits, the faction and admiral desk, the flagship aspect, Progression, Lineage and Help
# at once. It sits on glass_shell.gd's orders sheet (sheet_name, sheet_body, sheet_medium, sheet_veil, sheet_theme,
# plain_button, focus_ring) and adds only what the screens kept re-making on their own:
#   - one font set: Big Shoulders Display for headings, Barlow for words, Azeret Mono for numbers;
#   - one button set: one ember primary per screen (filled, dark caps), quiet secondary, back, and plain links;
#   - labels that wrap inside their container instead of pushing it wider (wrap_safe);
#   - rows (words left, control right, every control in a column the same width), section heads, cards whose bottoms
#     line up with a spacer before their actions, and an action bar (Back on the left, the primary on the right);
#   - the front-end sound: every kit button plays the ui_* cues (hover and arrow-key focus, press, back, confirm) through
#     the sound node main.gd owns (OrdersKit.sound). Without that node (headless checks) nothing plays.
# Every size is written at the 1080 design height and scaled by k (ui_scale.gd); no text is set below UiScale.MIN_TEXT.

const GS := preload("res://ui/theme/glass_shell.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const UiScale := preload("res://ui/ui_scale.gd")

# The sound node (godot/audio/sfx.gd loaded with only the ui_* cues), set by main.gd. A test may put any node with
# play(name) here.
static var sound: Node = null


# Issue 1204: drop what this script's statics hold before the engine shuts down (render/static_caches.gd calls it at quit):
# the sound node reference and the silhouette textures.
static func clear_static() -> void:
	sound = null
	_sil.clear()

# The cue each kind of button plays when pressed; hover and arrow-key focus play HOVER_CUE.
# "reward" (issue 1448): the confirm that takes a reward, relic, promotion perk or bought hull plays the built reward chime
# instead of the plain confirm, so the two never sound together.
const PRESS_CUE := {"primary": "ui_confirm", "quiet": "ui_click", "link": "ui_click", "back": "ui_cancel",
	"tab": "ui_select", "reward": "ui_reward", "purchase": "ui_purchase", "install": "ui_module_install",
	"relic": "ui_relic_socket"}
const HOVER_CUE := "ui_hover"
const OPEN_CUE := "ui_panel"

# Every face the game ships, for Credits (title.gd) and the font check (godot/ui/test/front_end_test.gd fails when a .ttf
# under these folders is missing from this list, so Credits can never fall out of date again).
const FONT_FACES := {
	"Michroma": "res://ui/campaign/fonts/Michroma-Regular.ttf",
	"Big Shoulders Display": "res://ui/theme/fonts/BigShouldersDisplay-VF.ttf",
	"Barlow": "res://ui/theme/fonts/Barlow-Regular.ttf",
	"Azeret Mono": "res://ui/theme/fonts/AzeretMono-VF.ttf",
}
const FONT_DIRS := ["res://ui/theme/fonts/", "res://ui/campaign/fonts/"]


static func px(v: float, k: float) -> int:
	return UiScale.px(v, k)


# ---------------------------------------------------------------- type

static func head_font() -> Font:
	return GS.sheet_name()


static func body_font() -> Font:
	return GS.sheet_body()


static func medium_font() -> Font:
	return GS.sheet_medium()


static func mono_font() -> Font:
	return GS.num()


static func credits_fonts() -> String:
	var names: Array = FONT_FACES.keys()
	return ", ".join(PackedStringArray(names.slice(0, names.size() - 1))) + " and " + str(names[-1])


# The theme a kit screen sets on its root: the shared UI-F2 9-patch theme kit.
static func theme(k: float) -> Theme:
	return UiF2.build_theme(k)


# ---------------------------------------------------------------- words

# B3 Plain (2732). A role owns its design size. Screen-specific budgets override the
# generic ones, in characters and wrapped lines. Detail bodies are scrollable and
# use separate blocks rather than taking space away from their opener or action.
const TEXT_ROLES := {
	"title": [44, 48, 2], "display": [34, 36, 2], "heading": [24, 36, 2],
	"choice": [19, 48, 2],
	"label": [18, 42, 2], "body": [18, 144, 4], "hint": [17, 72, 2],
	"detail": [18, 180, 5], "action": [18, 32, 2], "value": [30, 8, 1],
	"number": [17, 12, 1], "key": [17, 18, 1],
	"name": [18, 28, 1], "effect": [17, 54, 1],
	"field": [22, 28, 1],
}
const SCREEN_TEXT_CAPS := {
	"Campaign map": {
		"display": [26, 1], "label": [42, 2], "condition": [52, 2], "title": [32, 2],
		"danger": [18, 1], "warning": [48, 2], "reward": [54, 2], "fight": [62, 2],
		"objective": [100, 3], "route detail": [120, 3], "command points": [30, 1],
		"action": [26, 1], "heading": [36, 1], "detail": [144, 4],
	},
	"Sector intro": {
		"title": [36, 2], "kicker": [48, 1], "label": [60, 2], "speaker": [64, 2], "body": [58, 2],
		"command points": [28, 1], "briefing": [240, 6], "detail": [180, 5], "voice": [180, 5], "action": [20, 1],
	},
	"Shipyard list": {
		"heading": [26, 1], "name": [36, 2], "mark": [8, 1], "stock name": [36, 2], "class": [16, 1],
		"stats": [80, 2], "action": [40, 2], "hint": [72, 2], "detail": [160, 4],
	},
	"Shipyard summary": {
		"name": [36, 2], "class": [36, 2], "mark": [8, 1], "stats": [64, 2], "stat label": [16, 1],
		"ability": [36, 2], "captain": [42, 2], "action": [28, 2],
	},
	"Full specs": {
		"action": [16, 1], "captain": [144, 4], "stat": [28, 1], "weapon": [36, 2],
		"gun": [50, 2], "ability": [36, 2], "ability_d": [180, 5],
		"refit": [32, 2], "refit_d": [144, 4],
	},
	"Tooltip": {"label": [44, 2], "hull": [22, 1], "gun": [54, 2], "effect": [96, 3]},
	"Prizes": {
		"title": [18, 1], "body": [92, 3], "label": [50, 2], "command points": [58, 2],
		"ransom": [56, 2], "choice": [10, 1], "reason": [46, 2], "quote": [48, 2],
		"total": [64, 2], "warning": [50, 2], "action": [16, 1],
	},
	"Run debrief": {
		"title": [32, 2], "hint": [48, 2], "outcome": [64, 2], "ending": [260, 6],
		"stat label": [24, 2], "note": [54, 2], "receipt": [72, 2],
		"captain": [40, 2], "event": [60, 2], "action": [36, 2], "heading": [38, 2],
	},
	"Progression": {
		"heading": [22, 1], "action": [20, 1], "label": [22, 1], "lead": [132, 3],
		"card name": [36, 2], "subtype": [46, 2], "effect": [120, 3], "stats": [64, 2],
		"detail": [144, 4], "loss": [104, 3],
	},
	"Lineage": {
		"heading": [44, 2], "title": [36, 2], "body": [120, 3], "hint": [60, 2],
		"skill name": [36, 2], "state": [24, 1], "action": [20, 1], "detail": [240, 6],
		"reset": [30, 1],
	},
	"Career": {
		"heading": [22, 1], "label": [22, 1], "lead": [132, 3], "admiral": [36, 2],
		"faction": [30, 2], "medal": [30, 2], "requirement": [110, 3], "alias": [32, 2],
		"rule": [120, 3], "count": [18, 1], "outcome": [52, 2], "stats": [120, 3],
		"empty": [90, 2], "action": [16, 1], "name": [36, 2],
	},
	"Help": {"heading": [34, 2], "action": [16, 1], "disclosure": [24, 1], "body": [220, 5], "label": [42, 2], "detail": [144, 4]},
	"Modals": {
		"body": [180, 5], "story": [260, 6], "kicker": [48, 1], "speaker": [64, 2], "choice": [48, 2],
		"consequence": [110, 3], "requirement": [56, 2], "detail": [200, 5], "fleet fit": [180, 5],
		"action": [28, 2], "field": [28, 1], "rename prompt": [132, 3], "settings": [38, 2], "status": [64, 2],
	},
}


static func text_cap(screen: String, role: String) -> Array:
	var spec: Array = TEXT_ROLES.get(role, TEXT_ROLES["label"])
	return SCREEN_TEXT_CAPS.get(screen, {}).get(role, spec.slice(1))


static func role_px(role: String, k: float) -> int:
	return px(TEXT_ROLES.get(role, TEXT_ROLES["body"])[0], k)


static func set_text_role(control: Control, screen: String, role: String, k: float, style := "") -> void:
	control.set_meta("text_screen", screen)
	control.set_meta("text_role", role)
	control.add_theme_font_size_override("font_size", role_px(role if style == "" else style, k))


static func role_label(value: String, screen: String, role: String, k: float, col := GS.TEXT, face: Font = null, style := "") -> Label:
	var l := Label.new()
	l.text = value
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.autowrap_mode = TextServer.AUTOWRAP_OFF if role in ["value", "number"] else TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_override("font", face if face != null else body_font())
	l.add_theme_color_override("font_color", col)
	set_text_role(l, screen, role, k, style)
	return l


# Long detail is never trimmed. Prefer breaking after a sentence; fall back to
# the last space. The result is one small block at a time in a scrolling panel.
static func text_blocks(value: String, max_chars: int) -> PackedStringArray:
	var out := PackedStringArray()
	for paragraph in value.split("\n", false):
		var rest := paragraph.strip_edges()
		while rest.length() > max_chars:
			var window := rest.left(max_chars + 1)
			var end := window.rfind(". ")
			if end >= max_chars / 3:
				end += 1
			else:
				end = window.rfind(" ")
			if end < 1:
				end = rest.find(" ")
				if end < 0: break
			out.append(rest.left(end))
			rest = rest.substr(end).strip_edges()
		if not rest.is_empty(): out.append(rest)
	return out


static func append_text(parent: Control, value: String, screen: String, role: String, k: float, col := GS.TEXT2) -> void:
	for block in text_blocks(value, text_cap(screen, role)[0]):
		parent.add_child(role_label(block, screen, role, k, col, null, "body"))


# The readable text, not its markup or stored data, is the test surface.
static func text_issue(value: String, screen: String, role: String, font: Font, size_px: int, width: float) -> String:
	var limit := text_cap(screen, role)
	var paragraph := TextParagraph.new()
	paragraph.break_flags = TextServer.BREAK_MANDATORY | TextServer.BREAK_WORD_BOUND | TextServer.BREAK_ADAPTIVE
	paragraph.width = maxf(1.0, width)
	paragraph.add_string(value, font, size_px)
	var lines := paragraph.get_line_count()
	var used := 0.0
	for i in lines:
		used = maxf(used, paragraph.get_line_size(i).x)
	if value.length() <= limit[0] and lines <= limit[1] and used <= width + 1: return ""
	return "FAIL %s / %s: %d/%d characters, %d/%d lines, %.0f/%.0f px" % [screen, role, value.length(), limit[0], lines, limit[1], used, width]


# Quiet in-page disclosure. Focus stays on the link; added content enters
# reading and keyboard order directly after it and does not change the save.
# Issue 1454 run 1b (Neon look on PR 3824): the link carries a marker that points right while closed and down while open
# (ember when open), and the opened block sits indented behind a hairline rail, so a reader sees what folds, what is open
# and where it ends. The box stays the link's next sibling, so callers and checks find it as before.
static func disclosure(parent: Control, title: String, screen: String, k: float) -> VBoxContainer:
	var b := link(title, k)
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	b.set_meta("disclosure", title)
	set_text_role(b, screen, "disclosure" if screen == "Help" else "action", k, "action")
	b.toggle_mode = true
	var gutter := px(DISCLOSURE_INDENT, k)
	for st in ["normal", "hover", "pressed", "hover_pressed", "focus", "disabled"]:
		if not b.has_theme_stylebox_override(st): continue
		var sb: StyleBox = b.get_theme_stylebox(st).duplicate()
		sb.content_margin_left = maxf(sb.content_margin_left, 0.0) + gutter
		b.add_theme_stylebox_override(st, sb)
	parent.add_child(b)
	var box := DisclosureBox.new()
	box.indent = gutter
	box.rail = maxi(1, px(1, k))
	box.add_theme_constant_override("separation", px(4, k))
	box.hide()
	parent.add_child(box)
	b.draw.connect(func(): _draw_disclosure_marker(b, box.visible, k))
	box.visibility_changed.connect(b.queue_redraw)
	# The text stays stable when the button gets toggled by a mouse or by a key.
	b.pressed.connect(func(): box.visible = not box.visible)
	return box


const DISCLOSURE_INDENT := 18.0


static func _draw_disclosure_marker(b: Button, open: bool, k: float) -> void:
	var r := float(px(4.5, k))
	var c := Vector2(float(px(DISCLOSURE_INDENT, k)) * 0.5, b.size.y * 0.5)
	var pts: PackedVector2Array
	if open:
		pts = PackedVector2Array([c + Vector2(-r, -r * 0.6), c + Vector2(r, -r * 0.6), c + Vector2(0, r * 0.75)])
	else:
		pts = PackedVector2Array([c + Vector2(-r * 0.6, -r), c + Vector2(r * 0.75, 0), c + Vector2(-r * 0.6, r)])
	b.draw_colored_polygon(pts, GS.MAP_EMBER if open else GS.TEXT3)


# The opened block of a disclosure: a VBox whose rows start one gutter in, with a hairline rail down the gutter.
class DisclosureBox extends VBoxContainer:
	var indent := 18
	var rail := 1

	func _notification(what: int) -> void:
		if what == NOTIFICATION_SORT_CHILDREN:
			for c in get_children():
				if c is Control and not (c as Control).top_level and (c as Control).visible:
					var cc := c as Control
					fit_child_in_rect(cc, Rect2(cc.position.x + indent, cc.position.y, maxf(0.0, size.x - indent), cc.size.y))
		elif what == NOTIFICATION_DRAW:
			draw_rect(Rect2(floorf(indent * 0.5) - floorf(rail * 0.5), 0, rail, size.y), Color(GS.MAP_EMBER, 0.45))


static func preview(value: String, max_chars: int) -> String:
	if value.length() <= max_chars: return value
	var end := value.left(max_chars).rfind(" ")
	return value.left(end if end > 0 else max_chars - 1).strip_edges() + "…"


static func role_preview(value: String, screen: String, role: String, k: float, col := GS.TEXT2, style := "body") -> Label:
	var cap: int = text_cap(screen, role)[0]
	var l := role_label(preview(value, cap), screen, role, k, col, null, style)
	l.resized.connect(func():
		if l.size.x <= 1: return
		var font := l.get_theme_font("font")
		var size := l.get_theme_font_size("font_size")
		var count := cap
		var copy := preview(value, count)
		while count > 8 and text_issue(copy, screen, role, font, size, l.size.x) != "":
			count = mini(count - 8, copy.length() - 1)
			copy = preview(value, count)
		if l.text != copy: l.text = copy)
	return l

# A label that never pushes its container wider: it wraps by words, and its minimum width is its own one-line width up to
# cap (in pixels). A short label keeps its natural width (a row of short labels lays out as before); a long one starts at
# cap and fills whatever width its container gives it, wrapping inside. Replaces the old "wrap past 30 characters" rule
# (campaign_ui.gd lbl), which let names of 20 to 29 characters widen their cards.
static func wrap_safe(l: Label, f: Font, size_px: int, cap_px: float) -> void:
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var w := 0.0
	if f != null:
		w = f.get_multiline_string_size(l.text, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x
	l.custom_minimum_size.x = ceilf(minf(w, cap_px)) + 1.0
	if w > cap_px:
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL


static func label(text: String, size: float, k: float, col := GS.TEXT, f: Font = null, wrap := true, cap := 200.0) -> Label:
	var l := Label.new()
	l.text = text
	var ff := f if f != null else body_font()
	l.add_theme_font_override("font", ff)
	l.add_theme_font_size_override("font_size", px(maxf(size, UiScale.MIN_TEXT), k))
	l.add_theme_color_override("font_color", col)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if wrap:
		wrap_safe(l, ff, px(maxf(size, UiScale.MIN_TEXT), k), px(cap, k))
	return l


# Shrinks a wrapped label's font, never below UiScale.MIN_TEXT, until its longest word fits width_px, then wraps only
# between words. For names in narrow tiles: "Commodore" must never break as "Commodor / e" (issue 1217).
static func fit_words(l: Label, width_px: float, k: float) -> void:
	var ff: Font = l.get_theme_font("font")
	var s := l.get_theme_font_size("font_size")
	var floor_px := px(UiScale.MIN_TEXT, k)
	while s > floor_px:
		var longest := 0.0
		for w in l.text.split(" ", false):
			longest = maxf(longest, ff.get_string_size(w, HORIZONTAL_ALIGNMENT_LEFT, -1, s).x)
		if longest <= width_px: break
		s -= 1
	l.add_theme_font_size_override("font_size", s)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD
	l.custom_minimum_size.x = minf(l.custom_minimum_size.x, width_px)


# A heading: Big Shoulders Display, heavy, in capitals.
static func heading(text: String, size: float, k: float, col := GS.TEXT) -> Label:
	var l := label(text.to_upper(), size, k, col, head_font(), true, 1200.0)
	return l


# A section head: small tracked capitals in the dim text colour over a hairline that runs the width of the column.
static func section(text: String, k: float) -> Control:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", px(4, k))
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var l := label(text.to_upper(), 17, k, GS.TEXT3, medium_font(), false)
	v.add_child(l)
	var r := ColorRect.new()
	r.color = GS.SHEET_HAIR
	r.custom_minimum_size = Vector2(0, maxi(1, px(1, k)))
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(r)
	return v


# ---------------------------------------------------------------- buttons

# role: "primary" (left-ember obsidian button), "cta" (dual-cap obsidian CTA bar), "quiet" (secondary obsidian button),
# "back" (secondary, plays the back cue), "tab" / "tab_active" / "tab_inactive" (full thin warm-orange outline when active).
static func button_boxes(k: float, role := "quiet") -> Dictionary:
	if role == "cta":
		return UiF2.button_boxes("cta", k)
	if role == "primary":
		return UiF2.button_boxes("primary", k)
	if role == "tab_active":
		return UiF2.button_boxes("tab_active", k)
	if role == "tab" or role == "tab_inactive":
		return UiF2.button_boxes("tab_inactive", k)
	return UiF2.button_boxes("secondary", k)


static func button(text: String, k: float, role := "quiet", cb := Callable(), size := 18.0) -> Button:
	var b := Button.new()
	b.text = text
	style_button(b, k, role, size)
	if cb.is_valid():
		b.pressed.connect(cb)
	return b


static func style_button(b: Button, k: float, role := "quiet", size := 18.0) -> void:
	var ui_role := "secondary"
	if role == "destructive":
		ui_role = role
	elif role == "primary":
		ui_role = "primary"
	elif role == "cta":
		ui_role = "cta"
	elif role == "tab_active":
		ui_role = "tab_active"
	elif role == "tab" or role == "tab_inactive":
		ui_role = "tab_inactive"
	var sound_role := "primary" if role == "cta" else ("tab" if role in ["tab_active", "tab_inactive"] else role)
	var pad_y := 6.0 if ui_role == "secondary" else -1.0
	UiF2.style_button(b, ui_role, k, size, sound_role, -1.0, pad_y)


# A plain text link (no box): glass_shell's plain_button in the kit's face, with a subtle trailing chevron and hover underline.
static func link(text: String, k: float, cb := Callable(), size := 18.0) -> Button:
	var b := Button.new()
	b.text = text
	var fs := maxf(size, UiScale.MIN_TEXT)
	GS.plain_button(b, k, fs, medium_font())
	for st in ["normal", "hover", "pressed", "disabled"]:
		var sb := b.get_theme_stylebox(st)
		if sb != null:
			var copy := sb.duplicate() as StyleBox
			copy.content_margin_right = maxf(copy.content_margin_right, float(px(14.0, k)))
			b.add_theme_stylebox_override(st, copy)
	b.add_theme_color_override("font_color", GS.TEXT2)
	b.add_theme_color_override("font_hover_color", GS.TEXT)
	b.add_theme_color_override("font_focus_color", GS.TEXT)
	b.add_theme_color_override("font_pressed_color", GS.TEXT)
	b.add_theme_stylebox_override("focus", GS.focus_ring(k))
	b.set_meta("link_cue", true)
	b.draw.connect(func() -> void:
		var f := medium_font()
		var fpx := px(fs, k)
		var tw := f.get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fpx).x
		var sb_n := b.get_theme_stylebox("normal")
		var lx := sb_n.content_margin_left if sb_n != null else 0.0
		var hot := b.is_hovered() or b.has_focus()
		var col := GS.TEXT if hot else Color(GS.TEXT2, 0.72)
		var cx := minf(b.size.x - float(px(5.0, k)), lx + tw + float(px(6.0, k)))
		var cy := roundf(b.size.y * 0.5)
		var ch := maxf(3.0, 3.2 * k)
		b.draw_polyline(PackedVector2Array([Vector2(cx - ch * 0.55, cy - ch), Vector2(cx + ch * 0.55, cy), Vector2(cx - ch * 0.55, cy + ch)]), col, maxf(1.2, 1.3 * k), true)
		if hot:
			var uy := minf(b.size.y - 1.0, cy + f.get_descent(fpx) + float(px(4.0, k)))
			b.draw_line(Vector2(lx, uy), Vector2(minf(b.size.x, lx + tw), uy), Color(GS.MAP_EMBER, 0.85), maxf(1.0, k)))
	b.mouse_entered.connect(b.queue_redraw)
	b.mouse_exited.connect(b.queue_redraw)
	b.focus_entered.connect(b.queue_redraw)
	b.focus_exited.connect(b.queue_redraw)
	wire_sound(b, "link")
	if cb.is_valid():
		b.pressed.connect(cb)
	return b


# Only animate the instance's hover texture. Pressed art takes over immediately.
static func wire_feedback(control: Control, hover: StyleBoxTexture) -> void:
	if control.has_meta("order_feedback"): return
	control.set_meta("order_feedback", true)
	var tint := hover.modulate_color
	var reset := func():
		if control.has_meta("hover_tween"):
			var tween: Tween = control.get_meta("hover_tween")
			tween.kill()
			control.remove_meta("hover_tween")
		hover.modulate_color = tint
	control.mouse_entered.connect(func():
		reset.call()
		if not control.is_inside_tree() or control.get("disabled"): return
		var main := control.get_node_or_null("/root/Main")
		if main != null and "settings" in main and main.settings.get("reduce_motion", false): return
		hover.modulate_color = tint.darkened(0.22)
		var tween := control.create_tween()
		control.set_meta("hover_tween", tween)
		tween.tween_property(hover, "modulate_color", tint, 0.095).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tween.finished.connect(control.remove_meta.bind("hover_tween")))
	control.mouse_exited.connect(reset)
	control.tree_exiting.connect(reset)
	if control is BaseButton: control.button_down.connect(reset)

# The press and hover cues for any button (kit or not). Hover plays when the pointer arrives; focus plays only when the
# player moved it with the arrow keys, Tab or a pad (not when a screen puts the first focus somewhere on opening).
# Issue 1448: any Control with a `pressed` signal and a `disabled` flag counts (the campaign's choice wells,
# ui/campaign/choice_button.gd, are PanelContainers), not only BaseButton.
static func wire_sound(b: Control, role := "quiet") -> void:
	if b.has_meta("kit_sound"):
		b.set_meta("kit_sound", role)
		return
	if not b.has_signal("pressed"):
		return
	b.set_meta("kit_sound", role)
	b.connect("pressed", func() -> void: play(press_cue(str(b.get_meta("kit_sound", "quiet")))))
	b.mouse_entered.connect(func() -> void:
		if not bool(b.get("disabled")):
			play(HOVER_CUE))
	b.focus_entered.connect(func() -> void:
		if _moved_by_keys():
			play(HOVER_CUE))


# The cue a role's press plays (also for a key that does what a button does, so keys and clicks sound the same).
static func press_cue(role: String) -> String:
	return str(PRESS_CUE.get(role, "ui_click"))


# Issue 1448: the one hook that gives a whole screen its sound. Every button (or choice well) that enters the tree under
# root and was not wired by its maker gets the quiet click and hover cues, so a screen that builds plain Button.new()
# rows (the campaign map, shipyard, fleet, rewards, debrief, Career) is never silent again. A maker that wants another
# role calls wire_sound(b, role) itself, before or after adding it; meta "kit_silent" keeps a control out. Safe to call
# twice on one root.
static func watch_sound(root: Node) -> void:
	if root == null or root.has_meta("kit_watch"):
		return
	root.set_meta("kit_watch", true)
	for n in root.find_children("*", "Control", true, false):
		_auto_wire(n)
	var hook := func(n: Node) -> void:
		if is_instance_valid(root) and root.is_ancestor_of(n):
			_auto_wire(n)
	var bind := func() -> void:
		if not root.get_tree().node_added.is_connected(hook):
			root.get_tree().node_added.connect(hook)
	var unbind := func() -> void:
		if root.get_tree() != null and root.get_tree().node_added.is_connected(hook):
			root.get_tree().node_added.disconnect(hook)
	root.tree_entered.connect(bind)
	root.tree_exiting.connect(unbind)
	if root.is_inside_tree():
		bind.call()


static func _auto_wire(n: Node) -> void:
	if not (n is Control) or n.has_meta("kit_sound") or n.has_meta("kit_silent"):
		return
	if n is BaseButton or (n.has_signal("pressed") and "disabled" in n):
		wire_sound(n, "quiet")


static func _moved_by_keys() -> bool:
	for a in ["ui_up", "ui_down", "ui_left", "ui_right", "ui_focus_next", "ui_focus_prev"]:
		if InputMap.has_action(a) and Input.is_action_pressed(a):
			return true
	return false


static func play(cue: String) -> void:
	if sound != null and is_instance_valid(sound) and sound.has_method("play"):
		sound.play(cue)


# ---------------------------------------------------------------- rows, cards and bars

# One settings row: the words on the left (wrapping, never pushing the row wider), the control on the right at a fixed
# width so every control in the column lines up.
static func row(text: String, control: Control, k: float, control_w: float) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", px(16, k))
	var l := label(text, 18, k, GS.TEXT, body_font(), true, 200.0)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.add_child(l)
	control.custom_minimum_size.x = control_w
	control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	r.add_child(control)
	r.set_meta("row_label", text)
	return r


# The width (in pixels) that fits the widest of these button texts, so a column of choice buttons is one width.
static func fit_width(texts: Array, k: float, size := 18.0, f: Font = null) -> float:
	var ff := f if f != null else medium_font()
	var w := 0.0
	for t in texts:
		w = maxf(w, ff.get_string_size(str(t), HORIZONTAL_ALIGNMENT_LEFT, -1, px(size, k)).x)
	return ceilf(w) + px(16, k) * 2 + px(8, k)


# A card on the locked UI-F2 obsidian kit (active cards use the full thin warm-orange outline).
# Returns [panel, body, foot]: words go in body, actions in foot.
static func card(k: float, width: float, picked := false, _bar := Color(0, 0, 0, 0)) -> Array:
	var p := PanelContainer.new()
	p.custom_minimum_size.x = px(width, k)
	if picked:
		p.theme_type_variation = UiF2.VAR_PANEL
		p.add_theme_stylebox_override("panel", UiF2.make_stylebox("tab_active_normal.png", k, 14.0, 12.0))
	else:
		UiF2.style_panel(p, UiF2.VAR_PANEL, k, 14.0, 12.0)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", px(6, k))
	p.add_child(v)
	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", px(6, k))
	v.add_child(body)
	var gap := Control.new()
	gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_child(gap)
	var foot := VBoxContainer.new()
	foot.add_theme_constant_override("separation", px(6, k))
	v.add_child(foot)
	return [p, body, foot]


# Cards in rows that fill a column: as many columns as fit at the cards' own minimum width, every card one width, every
# row one height (a grid row stretches its cells), so names never widen a card and feet line up (issue 1217 phase 5).
static func card_grid(cards: Array, width: float, k: float, gap := 14.0) -> GridContainer:
	var g := GridContainer.new()
	var gp := float(px(gap, k))
	g.add_theme_constant_override("h_separation", int(gp))
	g.add_theme_constant_override("v_separation", int(gp))
	var min_w := 1.0
	for c in cards:
		if c is Control: min_w = maxf(min_w, (c as Control).custom_minimum_size.x)
	var cols := maxi(1, int(floor((width + gp) / (min_w + gp))))
	cols = mini(cols, maxi(1, cards.size()))
	g.columns = cols
	var w := floorf((width - gp * (cols - 1)) / float(cols))
	for c in cards:
		if c is Control:
			(c as Control).custom_minimum_size.x = w
			(c as Control).size_flags_vertical = Control.SIZE_FILL
			g.add_child(c)
	g.set_meta("card_w", w)
	return g


# A tab in a strip of tabs: UI-F2 active tab carries the full thin warm-orange outline; inactive stays muted steel obsidian.
static func tab_button(text: String, k: float, picked: bool, _accent: Color, cb := Callable()) -> Button:
	return button(text, k, "tab_active" if picked else "tab_inactive", cb, 18.0)


# Gives every card in the list the height of the tallest, so their bottoms (and their foot actions) line up.
static func equal_heights(cards: Array) -> void:
	var h := 0.0
	for c in cards:
		if c is Control:
			h = maxf(h, (c as Control).get_combined_minimum_size().y)
	for c in cards:
		if c is Control:
			(c as Control).custom_minimum_size.y = h


# The bottom bar: Back (or anything quiet) on the left, an optional middle, the screen's one primary at the right edge.
static func action_bar(k: float, left: Array, primary: Control = null, mid: Control = null) -> HBoxContainer:
	var r := HBoxContainer.new()
	r.add_theme_constant_override("separation", px(12, k))
	for b in left:
		if b != null:
			r.add_child(b)
	var s1 := Control.new()
	s1.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s1.mouse_filter = Control.MOUSE_FILTER_IGNORE
	r.add_child(s1)
	if mid != null:
		r.add_child(mid)
		var s2 := Control.new()
		s2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		s2.mouse_filter = Control.MOUSE_FILTER_IGNORE
		r.add_child(s2)
	if primary != null:
		r.add_child(primary)
	return r


# A modal backing for Settings, Credits and drawers: authored UI-F2 obsidian modal frame.
static func sheet_box(k: float, pad_x := 32.0, pad_y := 24.0) -> StyleBox:
	return UiF2.modal_box(k, pad_x, pad_y)


# A drawer: an opaque UI-F2 modal panel on the right edge of parent, full height, w pixels wide.
static func drawer(parent: Control, k: float, w: float, slide := true, reduce_motion := false) -> PanelContainer:
	var p := PanelContainer.new()
	UiF2.style_panel(p, UiF2.VAR_MODAL, k, 40.0, 36.0)
	p.anchor_left = 1.0
	p.anchor_right = 1.0
	p.anchor_bottom = 1.0
	p.offset_left = -w
	p.offset_right = 0
	parent.add_child(p)
	# issue 1559 item 22: a drawer is modal for the keyboard (Tab and the arrows cannot reach the screen behind it);
	# focus goes back to what had it when the drawer closes
	load("res://ui/theme/modal_focus.gd").attach(p)
	if slide:
		play(OPEN_CUE)
	if slide and not reduce_motion:
		p.offset_left = 0
		p.offset_right = w
		var tw := p.create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
		tw.tween_property(p, "offset_left", -w, 0.22)
		tw.tween_property(p, "offset_right", 0.0, 0.22)
	return p


# A ship's silhouette (godot/ui/battle/icons/ships, the KEEL strip's art) by its hull code; the raw PNG when the project
# has not been imported (cloud checks). null when the hull has none.
static var _sil := {}
static func silhouette(code: String) -> Texture2D:
	if code == "":
		return null
	if not _sil.has(code):
		var path := "res://ui/battle/icons/ships/" + code + ".png"
		var t: Texture2D = null
		if ResourceLoader.exists(path, "Texture2D"):
			t = load(path)
		elif FileAccess.file_exists(path):
			var img := Image.load_from_file(ProjectSettings.globalize_path(path))
			if img != null:
				t = ImageTexture.create_from_image(img)
		_sil[code] = t
	return _sil[code]


# The faction's accent for the front end: its engine colour from fx/faction_looks.json (issue 1205's one source), in
# screen space. Used small (an underline, a card's edge bar, a rule), never for words (RULEBOOK 9.6).
static func faction_accent(fac: String) -> Color:
	var FL = load("res://fx/faction_look.gd")
	if FL == null or not FL.has(fac):
		return GS.MAP_EMBER
	var c: Color = FL.engine(fac)
	return Color(c.linear_to_srgb(), 1.0)
