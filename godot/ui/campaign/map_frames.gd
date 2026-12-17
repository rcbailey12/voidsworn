extends RefCounted
# Issue 3809 (campaign map D2, Ryan's Dec 7 pick): the map page's one adapter to the shared Tier 3 kit (issue 3808,
# ui/theme/t3_kit.gd). Frames, wells, the press, enter and leave come from the kit (IDENTITY: the sector jump map);
# only what is the map's own lives here: the ivory pick bar, the ivory map markers, the Hunter callout and the scrim.
# Look: deep warm charcoal with physical depth (a lit top edge, a dark bottom edge, a soft drop shadow), warm ash and
# ivory edges, never orange edges. Ember (#ff8a3a) stays on the Jump button alone (README D2 "FINISH AND STATES").
# Motion (docs/playbooks/screens.md R578 check 1), all off under Reduce Motion: enter is a short detent settle with one
# hairline ember scan rule; a press recesses the row; leave (Hide fleet) is an instant shutter, no fade.

const GS = preload("res://ui/theme/glass_shell.gd")
const T3 = preload("res://ui/theme/t3_kit.gd")

const PANEL_EDGE := Color("#3d372f")
const IVORY := GS.TEXT
const ASH := GS.TEXT2                                    # quiet words (4.5:1 on the frame header steel, Neon r1)
const DIVIDER := Color(0.94, 0.90, 0.82, 0.18)
const SCRIM := Color(0.020, 0.018, 0.016, 0.62)         # behind the unframed sector header, for contrast over a bright sky


static func _px(v: float, k: float) -> int:
	return maxi(1, int(round(v * k)))


# A raised panel: the kit's IDENTITY hex-chamfer frame with its own bevel, groove and ember hairline, padded for the column.
static func panel(k: float, pad_x := 22.0, pad_y := 18.0) -> StyleBox:   # the frame art's own pad clears its bevel groove
	var sb := T3.frame_box(T3.IDENTITY, k)
	sb.content_margin_left = _px(pad_x, k); sb.content_margin_right = _px(pad_x, k)
	sb.content_margin_top = _px(pad_y, k); sb.content_margin_bottom = _px(pad_y, k)
	return sb


# A recessed well: the kit's quiet UTILITY frame (same corner grammar), for the Hunter strip.
static func well(k: float, pad_x := 12.0, pad_y := 10.0) -> StyleBox:
	var sb := T3.frame_box(T3.UTILITY, k)
	sb.content_margin_left = _px(pad_x, k); sb.content_margin_right = _px(pad_x, k)
	sb.content_margin_top = _px(pad_y, k); sb.content_margin_bottom = _px(pad_y, k)
	return sb


# The kit's art carries its own lit and shadowed edges; kept so callers stay one line when the art changes.
static func bevel(_c: Control, _k: float, _recessed := false) -> void:
	pass


# A route row: the kit's order well (five states and the held recessed press). Content padding is the row's own.
static func wire_row(b: Button, k: float) -> void:
	T3.wire_press(b, T3.IDENTITY, k)
	for st in ["normal", "hover", "pressed", "disabled", "hover_pressed"]:
		var sb := b.get_theme_stylebox(st)
		if sb != null: sb.content_margin_top = 0; sb.content_margin_bottom = 0; sb.content_margin_left = 0; sb.content_margin_right = 0


# A small control (Hide fleet): the kit's standard raised command button, the one button language every screen shares
# (Board and Artoo on PR 3816, Dec 14). The kit sets its own font, states, focus ring and press.
static func small_button(b: Button, k: float, _f: Font = null, size := 17.0) -> void:
	T3.button(b, k, "cmd", size)


# The picked route's mark: an ivory bar down the row's left edge (never an orange outline).
static func picked_bar(c: Control, k: float) -> void:
	c.draw.connect(func() -> void:
		# inside the well's bevel and clear of its 60-degree corner chamfers (Neon r1)
		var inset := _px(8, k)
		if c.size.y > inset * 2.0: c.draw_rect(Rect2(_px(3, k), inset, _px(4, k), c.size.y - inset * 2.0), IVORY))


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
	ci.draw_rect(r, Color(T3.colour(&"face"), 0.96))
	ci.draw_rect(r, T3.colour(&"edge"), false, 1.0)
	ci.draw_line(r.position + Vector2(1, 1.5), Vector2(r.end.x - 1, r.position.y + 1.5), Color(T3.colour(&"edge_lit"), 0.5), 1.0)
	ci.draw_rect(Rect2(r.position + Vector2(pad * 0.6, pad * 0.6), Vector2(GS.px(3, k), r.size.y - pad * 1.2)), GS.NEM)
	var y := r.position.y + pad * 0.6
	for ln in lines:
		var f: Font = ln[1]; var fs := GS.px(ln[2], k)
		ci.draw_string(f, Vector2(r.position.x + pad + float(GS.px(6, k)), y + lh * 0.5 + (f.get_ascent(fs) - f.get_descent(fs)) * 0.5), ln[0], HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ln[3])
		y += lh
	return r


# Enter and leave: the kit's detent lock-in with its ember scan, and its shutter. Both instant under Reduce Motion.
static func enter(c: Control, k: float) -> void:
	if not c.has_meta("t3_style"): return   # only kit-framed blocks take the kit's settle (its scan reads the frame)
	T3.enter(c, k)


# Mark a block whose panel is panel() or well() as a kit frame, so enter's scan follows its chamfer.
static func framed(c: Control, style: StringName = T3.IDENTITY) -> void:
	c.set_meta("t3_style", style)


static func leave(c: Control, k: float) -> Tween:
	return T3.leave(c, k)


# ---------------------------------------------------------------- Wave 2C (issue 4012): before you jump
# The map's consequence marks, drawn in the locked Wave 2 grammar (t3_kit.gd): the warning triangle, the O mark, the
# delta triangle and the Wave 2 stroke. Shape carries every meaning; colour only repeats it.
#   nem_diamond(ci, centre, r, filled, k)   the Hunter's diamond. Filled: he meets you there (certain now, as the map has
#                                           always drawn it). Hollow: where the look-ahead projects the meeting on the
#                                           way you point at. An ink halo keeps the outline readable on a bright sky.
#   mark(k, kind)                           a 17 px glyph box (the text floor) for a rail line: &"warn", &"full",
#                                           &"up" (the clock moves up: a worse change), &"arrow", &"nem", &"nem_hollow"
#                                           or &"" (empty, keeps its room). Change it with set_mark.
const MARK_KINDS := [&"", &"warn", &"full", &"up", &"arrow", &"nem", &"nem_hollow"]


static func nem_diamond(ci: CanvasItem, centre: Vector2, r: float, filled: bool, k: float) -> void:
	if not filled:
		# Issue 4054 B5: a crisp, fully dark outline under the hollow (projected) diamond, so it reads over lanes and glow.
		var pts := PackedVector2Array([centre + Vector2(0.0, -r), centre + Vector2(r, 0.0), centre + Vector2(0.0, r), centre + Vector2(-r, 0.0), centre + Vector2(0.0, -r)])
		ci.draw_polyline(pts, GS.INK, T3.wave_stroke(k) + maxf(3.0, 3.0 * k), true)
	T3.draw_diamond(ci, centre, r, GS.NEM, k, filled)


static func mark(k: float, kind: StringName = &"") -> Control:
	var c := Control.new(); c.name = "Mark"
	var side := float(T3.px(T3.MARK_SIZE, k))
	c.custom_minimum_size = Vector2(side, side); c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	c.set_meta("mark", kind)
	c.draw.connect(_draw_mark.bind(c, k))
	return c


static func _draw_mark(c: Control, k: float) -> void:
	var ctr := c.size * 0.5
	var kind := StringName(c.get_meta("mark", &""))
	if kind == &"warn": T3.draw_warn(c, ctr, k)
	elif kind == &"full": T3.draw_mark(c, ctr, T3.MARK_FULL, k)
	elif kind == &"up": T3.draw_delta(c, ctr, true, false, k)
	elif kind == &"arrow": T3.draw_chevron(c, ctr, k)
	elif kind == &"nem": nem_diamond(c, ctr, T3.MARK_SIZE * k * 0.32, true, k)
	elif kind == &"nem_hollow": nem_diamond(c, ctr, T3.MARK_SIZE * k * 0.42, false, k)   # issue 4054 B5: larger, within its 17 px box


static func set_mark(c: Control, kind: StringName) -> void:
	if c == null or StringName(c.get_meta("mark", &"")) == kind: return
	c.set_meta("mark", kind); c.queue_redraw()
