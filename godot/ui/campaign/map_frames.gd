extends RefCounted
# Issue 3809 (campaign map D2, Ryan's Dec 7 pick): every frame, bevel and motion the map page's left column uses, kept in
# this one file so the page swaps to the shared Tier 3 kit (issue 3808) in one step when it lands.
# Look: deep warm charcoal with physical depth (a lit top edge, a dark bottom edge, a soft drop shadow), warm ash and
# ivory edges, never orange edges. Ember (#ff8a3a) stays on the Jump button alone (README D2 "FINISH AND STATES").
# Motion (docs/playbooks/screens.md R578 check 1), all off under Reduce Motion: enter is a short detent settle with one
# hairline ember scan rule; a press recesses the row; leave (Hide fleet) is an instant shutter, no fade.

const GS = preload("res://ui/theme/glass_shell.gd")

const PANEL_BG := Color(0.086, 0.078, 0.067, 0.93)     # warm charcoal
const PANEL_EDGE := Color("#3d372f")                    # warm ash border
const PANEL_LIT := Color(0.94, 0.90, 0.82, 0.16)        # the lit top edge
const PANEL_DARK := Color(0.0, 0.0, 0.0, 0.55)          # the shadowed bottom edge
const WELL_BG := Color(0.040, 0.036, 0.031, 0.90)       # a recessed trough
const ROW_BG := Color(0.118, 0.106, 0.091, 0.96)
const ROW_HOVER := Color(0.150, 0.136, 0.118, 0.97)
const ROW_PICKED := Color(0.165, 0.150, 0.130, 0.98)
const ROW_PRESS := Color(0.060, 0.054, 0.047, 0.98)
const IVORY := GS.TEXT
const ASH := Color("#a49a8a")                           # quiet words and dividers
const DIVIDER := Color(0.94, 0.90, 0.82, 0.18)
const SCRIM := Color(0.020, 0.018, 0.016, 0.62)         # behind the unframed sector header, for contrast over a bright sky


static func _px(v: float, k: float) -> int:
	return maxi(1, int(round(v * k)))


static func _flat(bg: Color, k: float, pad_x: float, pad_y: float, edge := PANEL_EDGE, shadow := 0.0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = edge
	s.set_border_width_all(_px(1, k))
	s.content_margin_left = _px(pad_x, k); s.content_margin_right = _px(pad_x, k)
	s.content_margin_top = _px(pad_y, k); s.content_margin_bottom = _px(pad_y, k)
	if shadow > 0.0:
		s.shadow_color = Color(0, 0, 0, 0.55)
		s.shadow_size = _px(shadow, k)
		s.shadow_offset = Vector2(0, _px(shadow * 0.4, k))
	s.anti_aliasing = false
	return s


# A raised panel: warm charcoal, a soft drop shadow; bevel() adds the lit top and dark bottom edges.
static func panel(k: float, pad_x := 14.0, pad_y := 12.0) -> StyleBoxFlat:
	return _flat(PANEL_BG, k, pad_x, pad_y, PANEL_EDGE, 10.0)


# A recessed well: darker than the page around it, no shadow; bevel(.., true) puts the dark edge on top.
static func well(k: float, pad_x := 12.0, pad_y := 10.0) -> StyleBoxFlat:
	return _flat(WELL_BG, k, pad_x, pad_y, Color("#2b2721"))


# The lit and shadowed edges that make a box read as raised (or, recessed, as cut in).
static func bevel(c: Control, k: float, recessed := false) -> void:
	c.draw.connect(func() -> void:
		var w := float(_px(1, k)); var r := Rect2(Vector2.ZERO, c.size)
		var top := PANEL_DARK if recessed else PANEL_LIT
		var bot := PANEL_LIT if recessed else PANEL_DARK
		c.draw_line(Vector2(w, w * 1.5), Vector2(r.end.x - w, w * 1.5), top, w)
		c.draw_line(Vector2(w, r.end.y - w * 1.5), Vector2(r.end.x - w, r.end.y - w * 1.5), bot, w))


# A route row's four looks. Rest and hover are raised; a press recesses the row and drops its words a pixel.
static func row_boxes(k: float, picked: bool) -> Dictionary:
	var n := _flat(ROW_PICKED if picked else ROW_BG, k, 0, 0, Color("#5a5247") if picked else PANEL_EDGE, 4.0)
	var h := _flat(ROW_PICKED.lerp(IVORY, 0.03) if picked else ROW_HOVER, k, 0, 0, Color("#6a6255"), 4.0)
	var p := _flat(ROW_PRESS, k, 0, 0, Color("#2b2721"))
	p.content_margin_top = _px(1, k)
	return {"normal": n, "hover": h, "pressed": p, "disabled": n, "hover_pressed": p}


# A small framed control (Hide fleet): raised, ivory words, recessed on press.
static func small_button(b: Button, k: float, f: Font, size := 17.0) -> void:
	var n := _flat(ROW_BG, k, 10, 3, Color("#575046"), 3.0)
	var h := _flat(ROW_HOVER, k, 10, 3, Color("#7a7062"), 3.0)
	var p := _flat(ROW_PRESS, k, 10, 3, Color("#2b2721"))
	for st in ["normal", "disabled"]: b.add_theme_stylebox_override(st, n)
	b.add_theme_stylebox_override("hover", h); b.add_theme_stylebox_override("pressed", p); b.add_theme_stylebox_override("hover_pressed", p)
	b.add_theme_stylebox_override("focus", GS.focus_ring(k))
	b.add_theme_font_override("font", f); b.add_theme_font_size_override("font_size", _px(size, k))
	for col in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "font_hover_pressed_color"]:
		b.add_theme_color_override(col, IVORY)
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	bevel(b, k)


# The picked route's mark: an ivory bar down the row's left edge (never an orange outline).
static func picked_bar(c: Control, k: float) -> void:
	c.draw.connect(func() -> void:
		c.draw_rect(Rect2(0, 0, _px(4, k), c.size.y), IVORY))


# A thin vertical divider between a route's number and its words.
static func divider(k: float, h: float) -> Control:
	var d := ColorRect.new(); d.color = DIVIDER; d.custom_minimum_size = Vector2(_px(1, k), _px(h, k))
	d.size_flags_vertical = Control.SIZE_SHRINK_CENTER; d.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return d


# A thin hull bar: ivory over a dark track; amber then red under the shared hull-low lines.
static func hull_bar(k: float, f: float, w := 72.0, h := 6.0) -> Control:
	var c := Control.new(); c.custom_minimum_size = Vector2(_px(w, k), _px(h, k)); c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var fill := clampf(f, 0.0, 1.0)
	var col := IVORY if fill >= 0.999 else (GS.HULL if fill >= 0.35 else GS.HULL_LOW)
	c.draw.connect(func() -> void:
		c.draw_rect(Rect2(Vector2.ZERO, c.size), Color(0, 0, 0, 0.6))
		c.draw_rect(Rect2(Vector2.ZERO, Vector2(c.size.x * fill, c.size.y)), Color(col, 0.85))
		c.draw_line(Vector2(0, 0.5), Vector2(c.size.x * fill, 0.5), Color(1, 1, 1, 0.25), 1.0))
	return c


# The square number marker of a next jump on the map, ivory now (D2): filled ivory with dark numerals for the picked one,
# an ivory outline on a dark square for the rest.
static func marker(ci: CanvasItem, center: Vector2, k: float, label: String, f: Font, picked: bool, side := 34.0) -> void:
	var s := float(GS.px(side, k))
	var r := Rect2(center - Vector2(s, s) * 0.5, Vector2(s, s))
	ci.draw_rect(r.grow(float(GS.px(2, k))), Color(GS.HALO, 0.7))
	ci.draw_rect(r, IVORY if picked else Color(GS.INK, 0.92))
	ci.draw_rect(r.grow(-float(GS.px(1, k))), IVORY, false, float(maxi(2, GS.px(2, k))))
	var fs := GS.px(17, k)
	var w := f.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var base := center.y + (f.get_ascent(fs) - f.get_descent(fs)) * 0.5
	ci.draw_string(f, Vector2(center.x - w * 0.5, base), label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, GS.INK if picked else IVORY)


# The Hunter's callout on the map: a small raised box with a red bar, joined to the node's diamond by a thin red line.
# lines are [text, font, size, colour]. Returns the box's rect.
static func callout_size(lines: Array, k: float) -> Vector2:
	var pad := float(GS.px(14, k)); var lh := float(GS.px(24, k)); var w := 0.0
	for ln in lines: w = maxf(w, (ln[1] as Font).get_string_size(ln[0], HORIZONTAL_ALIGNMENT_LEFT, -1, GS.px(ln[2], k)).x)
	return Vector2(ceilf(w + pad * 2.0 + float(GS.px(6, k))), ceilf(lh * lines.size() + pad * 1.2))


static func draw_callout(ci: CanvasItem, anchor: Vector2, at: Vector2, lines: Array, k: float) -> Rect2:
	var pad := float(GS.px(14, k)); var lh := float(GS.px(24, k))
	var r := Rect2(at, callout_size(lines, k))
	var near := Vector2(clampf(anchor.x, r.position.x, r.end.x), clampf(anchor.y, r.position.y, r.end.y))
	ci.draw_line(anchor, near, Color(GS.HALO, 0.9), float(GS.px(4, k)))
	ci.draw_line(anchor, near, GS.NEM, float(GS.px(2, k)))
	ci.draw_rect(Rect2(r.position + Vector2(0, GS.px(4, k)), r.size), Color(0, 0, 0, 0.45))
	ci.draw_rect(r, PANEL_BG)
	ci.draw_rect(r, PANEL_EDGE, false, 1.0)
	ci.draw_line(r.position + Vector2(1, 1.5), Vector2(r.end.x - 1, r.position.y + 1.5), PANEL_LIT, 1.0)
	ci.draw_rect(Rect2(r.position + Vector2(pad * 0.6, pad * 0.6), Vector2(GS.px(3, k), r.size.y - pad * 1.2)), GS.NEM)
	var y := r.position.y + pad * 0.6
	for ln in lines:
		var f: Font = ln[1]; var fs := GS.px(ln[2], k)
		ci.draw_string(f, Vector2(r.position.x + pad + float(GS.px(6, k)), y + lh * 0.5 + (f.get_ascent(fs) - f.get_descent(fs)) * 0.5), ln[0], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ln[3])
		y += lh
	return r


# Enter: a detent settle (a short snap from 8 px left, no fade) and one hairline ember rule scanning down the box once.
static func enter(c: Control, k: float, delay := 0.0) -> void:
	if not c.is_inside_tree(): return
	var tw := c.create_tween()
	var x0 := c.position.x
	c.position.x = x0 - float(_px(8, k))
	tw.tween_interval(delay)
	tw.tween_property(c, "position:x", x0, 0.12).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	var scan := ColorRect.new(); scan.color = Color(GS.MAP_EMBER, 0.75); scan.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scan.size = Vector2(c.size.x, maxf(1.0, float(_px(1, k)))); scan.position = Vector2.ZERO; scan.visible = false
	c.add_child(scan)
	var t2 := c.create_tween()
	t2.tween_interval(delay + 0.04)
	t2.tween_callback(func(): scan.visible = true; scan.size.x = c.size.x)
	t2.tween_property(scan, "position:y", maxf(0.0, c.size.y - 1.0), 0.22).set_trans(Tween.TRANS_LINEAR)
	t2.tween_callback(scan.queue_free)
