extends RefCounted
# The shared UI theme. The orders sheet is the current palette (RULEBOOK 9). Older builders still supply the
# campaign's shapes and spacing; their decorative edges are neutral and the next action uses ember.
#
# Every function takes k (the UI scale) so a screen can build its pieces at its own size. Nothing here reads the rules.

const UiScale := preload("res://ui/ui_scale.gd")


static func _uif2():
	return load("res://ui/theme/ui_f2_theme.gd")

# ---------------------------------------------------------------- legacy palette and materials (FINDINGS R149)
const INK := Color("#090c09")
const IRON := Color("#111611")
const IRON2 := Color("#182019")
const IRON3 := Color("#283228")
const BONE := Color("#e8eee0")         # pale sage: body text
const BONE2 := Color("#a7b09d")        # secondary text
const BONE3 := Color("#7c8674")        # dim text (units, maxima, "done"): 4.5:1 or better on a well
# Retired swatches kept for the HUD's legacy input and its palette check.
const GILT := Color("#c8f53a")
const GILT2 := Color("#6f8a1c")
const GILT_HOVER := Color("#d9ff5c")
const VERD := Color("#59d6a8")
const BLOOD := Color("#ff8a72")
const ALERT := Color("#ff4433")        # reserved red: the Hunter and danger, nothing else
const EMBER := Color("#ff8a3a")         # the ruled ember (RULEBOOK 9.1); the old amber is retired (issue 4299)
const SHIELD := Color("#4fc4ff")
const HULL := Color("#ffad3b")
const HULL_LOW := Color("#ff5530")
# Issue 3352 run 4: hull turns the warning colour only below this share of full, the battle HUD's own line
# (ship_plate.gd _hull_bar_color). Every campaign hull readout uses hull_tint, so 99% hull never reads as danger.
const HULL_WARN_FRACTION := 0.35
const BAR_TRACK := Color("#2b2a20")
# the friend and foe channel (ui_spec.md 5.4). FRIEND moved from the mockup's spring green #5ff0a0 to mint (R149): next to
# the lime they both read "green" at a glance, and under deuteranopia the gap shrinks further; mint keeps them apart
# (CIE76 distance to lime 71 vs 55, deuteranopia 69 vs 51) and still clear of SHIELD blue (61).
const FRIEND := Color("#52f0c4")       # your ships: names, nameplate bars, Ready, the ring under your hulls
const FOE := Color("#c4a4ff")          # FOE family: enemy names
const FOE_RING := Color("#a06bff")     # FOE family: rings, chip borders, danger badges
const FOE_TEXT := Color("#e2d2ff")     # FOE family: text on the enemy chip
# the campaign pages (issue #344, UI rollout 1). The map's danger band colours, stop glyph colours and route planner colours
# left with the Briefing build (FINDINGS R165): danger is four pips and a word, a stop is its 3D model, a route is lime or pale.
const BLUE := Color("#62a8ff")         # B4 blue event options (an option your fleet qualifies for)
const SHADE := Color(0.035, 0.047, 0.035, 0.80)  # the dim layer behind a dialog: INK-toned, the scene only hints through
# the campaign map's Briefing layout (FINDINGS R165, docs/archive/briefs/campaign_map_briefing.md): one flat column and plain
# words on the chart. Two colours on top of the sage text: lime for the next action and the next jumps, ALERT for the Hunter.
const COLUMN := Color("#0b0e0b")       # the flat briefing column and the map's one box (the hover tip)
const HAIR := Color("#1c241c")         # the column's quiet edge and the rules inside it
const ROW_LIT := Color("#161c16")      # the picked route row: a slightly lighter fill
const ROW_HOVER := Color("#111611")    # a route row under the pointer
const HALO := Color("#070907")         # the dark halo under plain words on the map
const LANE := Color("#dfe3ea")         # route lines (issue 4299): a cool neutral, so a thin route never reads as olive on black
const PALE := 0.25                     # a route you cannot take yet: one thin sage line at this share of full strength, as the eye reads it
const PALE_CUT := 0.10                 # a route that is cut off or already flown
const GRID := 8.0                      # the spacing grid of the Briefing layout, at 1080
# the material
const WELL := Color("#080a08")         # the solid backing under every block of text (alpha WELL_A)
const WELL_A := 0.93
const STRIP_A := 0.88                  # a text strip on the board (nameplates, chips): WELL at this alpha
const SHELL := Color(0.039, 0.051, 0.039, 0.80)   # the matte panel: near-solid black-olive, the scene only hints through
const SHIELD_TRACK := Color("#1b2a2e") # the empty part of a shield bar
const CUT := 14.0                      # the panel chamfer (top left and bottom right), at 1080
const BTN_CUT := 10.0                  # the finish button's chamfer
const BRACKET := 18.0                  # corner brackets (top right and bottom left), 2 px lines

# Orders sheet (R176, R191, R210).
const MAP_EMBER := Color("#ff8a3a")
const TEXT := Color("#f0eade")
const TEXT2 := Color("#c4beb0")
const TEXT3 := Color("#969084")
const TEXT_DIM := Color("#a8a294")     # TEXT3 as words on gunmetal: 5.3:1 where TEXT3 is 4.3:1 (issue 4299)
const HUNTER := Color("#ff6050")
const ON_EMBER := Color("#100c08")
const SHEET_HAIR := Color("#48443c")
const LINE := Color(TEXT2, 0.12)       # row separators and quiet edges
const SCAN := Color(TEXT2, 0.025)      # the fine scanline on older panels (one line every 4 px)
# CR4 uses an opaque reading page, with a neutral picture slot for missing flagship art.
const CAREER_INK := Color("#0a0d10")
const CAREER_PICTURE := Color("#171b20")
# Glacier: shield readouts and nothing else, on every screen that moves to the orders sheet (R191, Ryan's pick R210). The
# shields drawn around ships in space keep their faction colours (owner, Oct 24); this is the interface's shield colour.
const GLACIER := Color("#92b8e8")
# Faction comms and tactical chip accent bars (issue 3649).
const FAC_HEGEMONY := Color("#5c8ec4")
const FAC_CORSAIR := Color("#d9583c")
const FAC_CHORUS := Color("#b8b044")
const FAC_ITHAR := Color("#d7c88a")
const FAC_DEATHLESS := Color("#9f68f0")

# The colour of a hull readout: HULL_LOW below HULL_WARN_FRACTION of full, else the caller's normal colour.
static func hull_tint(hp: float, full: float, normal: Color) -> Color:
	return HULL_LOW if full > 0.0 and hp / full < HULL_WARN_FRACTION else normal


static func sheet_name() -> Font:
	return _variant("sheet800", _font_file("BigShouldersDisplay-VF.ttf"), 0, 800)

static func sheet_body() -> Font:
	return _font_file("Barlow-Regular.ttf")

static func sheet_medium() -> Font:
	return _font_file("Barlow-Medium.ttf")

# One smooth veil, never a panel. Almost constant beneath the words, clear by 43% of the window.
static func sheet_veil() -> Texture2D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.62, 1.0])
	g.colors = PackedColorArray([Color(0, 0, 0, 0.96), Color(0, 0, 0, 0.94), Color(0, 0, 0, 0)])
	var t := GradientTexture2D.new(); t.gradient = g; t.width = 1024; t.height = 1
	t.fill_from = Vector2.ZERO; t.fill_to = Vector2.RIGHT
	return t

# Empty square outlines remain visible; partial clock steps fill a proportional part of a square.
static func sheet_pips(k: float, n: float, col: Color, side := 10.0) -> Control:
	var c := Control.new(); c.custom_minimum_size = Vector2(px(side * 4 + 12, k), px(side, k)); c.size_flags_vertical = Control.SIZE_SHRINK_CENTER; c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.draw.connect(func():
		for i in 4:
			var r := Rect2(Vector2(px(i * (side + 4), k), 0), Vector2.ONE * px(side, k))
			c.draw_rect(r, TEXT3, false, maxi(1, px(1, k)))
			var f := clampf(n - i, 0, 1)
			if f > 0: c.draw_rect(Rect2(r.position, Vector2(r.size.x * f, r.size.y)), col))
	return c

static func sheet_jump_boxes(k: float) -> Dictionary:
	return _uif2().button_boxes("cta", k)

static func sheet_theme(k: float) -> Theme:
	return _uif2().build_theme(k)

# DB1 spans the page, so its smooth veil holds at least 94% black under every word.
const LEDGER_VEIL_MIN := 0.94
static func ledger_veil() -> Texture2D:
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	g.colors = PackedColorArray([Color(0, 0, 0, 0.96), Color(0, 0, 0, LEDGER_VEIL_MIN), Color(0, 0, 0, 0.96)])
	var t := GradientTexture2D.new(); t.gradient = g; t.width = 1024; t.height = 1
	t.fill_from = Vector2.ZERO; t.fill_to = Vector2.RIGHT
	return t

static func ledger_card(k: float, picked: bool) -> StyleBoxFlat:
	var s := flat(Color.TRANSPARENT, 0, 0, k)
	if picked:
		s.border_color = SHEET_HAIR; s.set_border_width_all(maxi(1, px(1, k)))
	return s

static func ledger_card_boxes(k: float, picked: bool) -> Dictionary:
	var boxes := row_boxes(k, picked, 0, 0, false)
	var normal := ledger_card(k, picked)
	boxes["normal"] = normal
	boxes["disabled"] = normal
	for state in ["hover", "pressed"]:
		boxes[state].border_color = normal.border_color
		boxes[state].set_border_width_all(normal.border_width_left)
	return boxes

static func ledger_focus(k: float) -> StyleBoxFlat:
	var s := flat(Color.TRANSPARENT, 0, 0, k)
	s.border_color = TEXT2; s.border_width_bottom = maxi(1, px(1, k))
	return s

static func ledger_theme(k: float) -> Theme:
	var th := sheet_theme(k)
	th.set_stylebox("panel", "TooltipPanel", tip(k))
	th.set_color("font_color", "TooltipLabel", TEXT)
	for state in ["font_color", "font_hover_color", "font_focus_color", "font_pressed_color"]: th.set_color(state, "Button", TEXT)
	th.set_color("font_disabled_color", "Button", TEXT3)
	th.set_color("font_color", "Label", TEXT)
	th.set_color("default_color", "RichTextLabel", TEXT)
	return th

# ---------------------------------------------------------------- type (OFL, godot/ui/theme/fonts)
# Big Shoulders Display and Barlow for every word, Azeret Mono for numbers that decide something (odds, damage, hull, keys).
const FONT_DIR := "res://ui/theme/fonts/"
const WORDMARK_PATH := "res://ui/campaign/fonts/Michroma-Regular.ttf"
static var _fonts := {}


# Issue 1204: drop what this script's statics hold before the engine shuts down (render/static_caches.gd calls it at quit)
static func clear_static() -> void:
	_fonts.clear()


static func px(v: float, k: float) -> int:
	return UiScale.px(v, k)


# ---------------------------------------------------------------- fonts

static func _font_file(name: String) -> Font:
	return load_font(FONT_DIR + name)


# The one font loader (issue 4446; tools/ci/ui_font_lint.js fails on another FontFile.new() in the UI): the imported font
# when the project has been imported or exported, else the raw file (a copy without .godot/), else Barlow Medium.
static func load_font(p: String) -> Font:
	if _fonts.has(p):
		return _fonts[p]
	var f: Font = null
	if _imported_ok(p):
		var r = load(p)
		if r is Font:
			f = r
	if f == null:
		if not FileAccess.file_exists(p) and p != FONT_DIR + "Barlow-Medium.ttf":
			f = medium()
		else:
			var ff := FontFile.new()
			if FileAccess.file_exists(p):
				ff.data = FileAccess.get_file_as_bytes(p)
			f = ff
	_fonts[p] = f
	return f


static func _imported_ok(p: String) -> bool:
	var ip := p + ".import"
	if not FileAccess.file_exists(ip):
		return false
	for line in FileAccess.get_file_as_string(ip).split("\n"):
		if line.begins_with("path=") or line.begins_with("path."):
			var q := line.substr(line.find("\"") + 1)
			q = q.substr(0, q.find("\""))
			return q != "" and FileAccess.file_exists(q)
	return false


# a face with letter spacing (em x size x k, in whole pixels) and, for the variable number face, a weight
static func _variant(key: String, base: Font, spacing_px: int, wght := 0) -> Font:
	if _fonts.has(key):
		return _fonts[key]
	var v := FontVariation.new()
	v.base_font = base
	v.spacing_glyph = spacing_px
	if wght > 0:
		v.variation_opentype = {TextServerManager.get_primary_interface().name_to_tag("wght"): wght}
	_fonts[key] = v
	return v


# R436 C28 (Ryan, Nov 23 2026): four faces, one job each. Big Shoulders Display heads, Barlow body text, Azeret Mono
# numbers, Michroma for the wordmark only (docs/playbooks/screens.md, "Council picks"). The old angular display faces of
# this shell now resolve to that set, so every screen still built on them follows.
# the game's name on the title screen, and nothing else: Michroma
static func wordmark() -> Font:
	return load_font(WORDMARK_PATH)


# body text: Barlow Regular
static func body() -> Font:
	return _font_file("Barlow-Regular.ttf")


static func medium() -> Font:
	return _font_file("Barlow-Medium.ttf")


# names, buttons, numbers in prose: Barlow Medium (the heaviest Barlow the game ships)
static func semi() -> Font:
	return _font_file("Barlow-Medium.ttf")


# heads in caps (section heads, banners, the end card, the finish button, the ship that is up): Big Shoulders Display
static func bold() -> Font:
	return _heavy("bold800", 0)


# Big Shoulders Display at weight 800 with letter spacing. A FontVariation over another FontVariation drops the inner
# weight (the face fell back to its thin default and small caps turned to scratches), so every tracked head starts from
# the font file itself.
static func _heavy(key: String, spacing_px: int) -> Font:
	return _variant(key, _font_file("BigShouldersDisplay-VF.ttf"), spacing_px, 800)


# section heads and tags ("1 MOVE", "FLEET", "UP", "HUNTER"): Big Shoulders Display in caps, tracked 0.18 em at 13
static func caps(k: float) -> Font:
	return caps_spaced(maxi(1, int(round(13.0 * 0.18 * k))))


# the same face for a caller that sets its letter spacing in pixels (brand.gd)
static func caps_spaced(spacing_px: int) -> Font:
	return _heavy("caps%d" % spacing_px, spacing_px)


# display (the round title, the banner, the end card, menu titles): Big Shoulders Display in caps, tracked 0.14 em at 19
static func display(k: float) -> Font:
	var sp := maxi(1, int(round(19.0 * 0.14 * k)))
	return _heavy("disp%d" % sp, sp)


# the finish button's label ("END SHIP"): Big Shoulders Display in caps, tracked 0.12 em at 17
static func action_font(k: float) -> Font:
	var sp := maxi(1, int(round(17.0 * 0.12 * k)))
	return _heavy("act%d" % sp, sp)


# the name of the ship that is up (star, "LONG WATCH"): Big Shoulders Display in caps, tracked 0.06 em at 20
static func ship_name(k: float) -> Font:
	var sp := maxi(1, int(round(20.0 * 0.06 * k)))
	return _heavy("name%d" % sp, sp)


# numbers that decide something (odds, damage, hull, Heat, key caps): Azeret Mono, medium and bold
static func num() -> Font:
	return _variant("num", _font_file("AzeretMono-VF.ttf"), 0, 500)


static func num_bold() -> Font:
	return _variant("numb", _font_file("AzeretMono-VF.ttf"), 0, 700)


# ---------------------------------------------------------------- frames and backings

# Shared UI-F2 modal panel frame (replaces legacy chamfered matte slab).
static func shell(k: float, pad := 8.0) -> StyleBox:
	return _uif2().modal_box(k, pad, pad)


# Recessed smoked-obsidian trough well (or framed panel when accented).
static func well(k: float, accent := Color(0, 0, 0, 0), pad_x := 12.0, pad_y := 8.0, bar := Color(0, 0, 0, 0)) -> StyleBox:
	if accent.a > 0.0 or bar.a > 0.0:
		return _uif2().panel_box(k, pad_x, pad_y)
	return _uif2().trough_box(k, pad_x, pad_y)


# a text strip on the board (nameplates, the unacted chips, toasts): solid black-olive, a 3 px accent bar on the left
# and a slanted right end (an 8 px cut on the bottom-right corner)
static func strip(k: float, accent: Color, border := Color(0, 0, 0, 0)) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = Color(WELL, STRIP_A)
	s.border_color = accent
	s.border_width_left = maxi(2, px(3, k))
	s.border_width_top = 0
	s.border_width_right = 0
	s.border_width_bottom = 0
	if border.a > 0.0:
		s.border_color = border
		s.set_border_width_all(1)
		s.border_width_left = maxi(2, px(3, k))
	s.set_corner_radius_all(0)
	s.corner_detail = 1
	s.corner_radius_bottom_right = px(8, k)
	s.content_margin_left = px(7, k)
	s.content_margin_right = px(9, k)
	s.content_margin_top = px(2, k)
	s.content_margin_bottom = px(3, k)
	return s


# a small solid tag ("UP", "HUNTER", "ENEMY", "LOW"): filled or outlined, square
static func tag(k: float, col: Color, filled := true) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = col if filled else Color(WELL, WELL_A)
	s.border_color = col
	s.set_border_width_all(1)
	s.set_corner_radius_all(0)
	s.content_margin_left = px(6, k)
	s.content_margin_right = px(6, k)
	s.content_margin_top = px(0, k)
	s.content_margin_bottom = px(1, k)
	return s


# A key cap beside an action on the older campaign screens.
static func keycap(k: float) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = CAREER_INK
	s.border_color = SHEET_HAIR
	s.set_border_width_all(1)
	s.set_corner_radius_all(0)
	s.content_margin_left = px(5, k)
	s.content_margin_right = px(5, k)
	s.content_margin_top = px(0, k)
	s.content_margin_bottom = px(1, k)
	return s


# Buttons on the locked UI-F2 kit: primary uses the left-ember obsidian plate, secondary uses muted steel obsidian.
static func button_boxes(k: float, primary := false) -> Dictionary:
	return _uif2().button_boxes("primary" if primary else "secondary", k)


# The campaign's finishing action: Dual-Cap Obsidian CTA bar (no solid orange slab).
static func finish_boxes(k: float) -> Dictionary:
	return _uif2().button_boxes("cta", k)


# Highlighted action or selected button on UI-F2.
static func lit_boxes(k: float, accent: Color) -> Dictionary:
	return _uif2().button_boxes("primary" if accent == MAP_EMBER else "tab_active", k)


static func pressed_box(hover: StyleBoxFlat) -> StyleBoxFlat:
	var down := hover.duplicate() as StyleBoxFlat
	var filled := hover.bg_color.get_luminance() > 0.35
	down.bg_color = hover.bg_color.lerp(ON_EMBER if filled else TEXT, 0.22 if filled else 0.12)
	down.bg_color.a = hover.bg_color.a
	return down


static func button_pointer(b: Button) -> void:
	var update := func():
		b.mouse_default_cursor_shape = Control.CURSOR_ARROW if b.disabled else Control.CURSOR_POINTING_HAND
	update.call()
	b.draw.connect(update)


static func button_highlighted(b: Button) -> bool:
	return not b.disabled and b.get_draw_mode() in [BaseButton.DRAW_HOVER, BaseButton.DRAW_PRESSED, BaseButton.DRAW_HOVER_PRESSED]


# The sheet action's fill comes from the native draw mode, including keyboard activation.
static func sheet_action_colour(b: Button, idle: Color, filled_on_focus := false) -> Color:
	if b.disabled: return TEXT3
	if not button_highlighted(b) and not (filled_on_focus and b.has_focus()): return idle
	var hover := b.get_theme_stylebox("hover") as StyleBoxFlat
	if hover != null and hover.bg_color.get_luminance() > 0.35:
		return ON_EMBER
	if b.get_draw_mode() in [BaseButton.DRAW_PRESSED, BaseButton.DRAW_HOVER_PRESSED]:
		return b.get_theme_color("font_pressed_color")
	return b.get_theme_color("font_hover_color")


static func bind_sheet_label(b: Button, label: Label, idle: Color, filled_on_focus := false) -> void:
	var paint := func():
		var ink := sheet_action_colour(b, idle, filled_on_focus)
		if label.get_theme_color("font_color") != ink:
			label.add_theme_color_override("font_color", ink)
	paint.call()
	b.draw.connect(paint)


# The finish button's highlight: skipped on authored UI-F2 9-patch textures which already carry bevel highlights.
static func finish_sheen(b: Button, k: float) -> void:
	b.draw.connect(func() -> void:
		if b.disabled or b.get_theme_stylebox("normal") is StyleBoxTexture:
			return
		var c := float(px(BTN_CUT, k))
		var y := 1.5
		if b.size.x <= c * 2.0:
			return
		b.draw_line(Vector2(c, y), Vector2(b.size.x - 1.0, y), Color(1, 1, 1, 0.35), maxf(1.0, float(px(1, k)))))
	b.mouse_entered.connect(b.queue_redraw)
	b.mouse_exited.connect(b.queue_redraw)


# A key cap on the ember button: dark text on a light wash with a dark edge.
static func keycap_on_ember(k: float) -> StyleBoxFlat:
	var s := keycap(k)
	s.bg_color = Color(1, 1, 1, 0.22)
	s.border_color = Color(ON_EMBER, 0.55)
	return s


# The shared focus ring every screen uses: authored UI-F2 focus_ring.png (transparent center, crisp perimeter).
static func focus_ring(k: float) -> StyleBox:
	return _uif2().focus_box(k)


# The shared theme for any screen: built on the locked UI-F2 9-patch theme kit (all 9 semantic variations, authored
# buttons, tooltips, focus ring and scrollbars), with caller font and base size applied.
static func make_theme(k: float, body_f: Font, body_semi: Font, base := 17) -> Theme:
	var th: Theme = _uif2().build_theme(k)
	th.default_font = body_f
	th.default_font_size = px(base, k)
	th.set_font("font", &"Button", body_semi)
	th.set_font_size("font_size", &"Button", px(base, k))
	th.set_stylebox("focus", "Button", focus_ring(k))
	th.set_font("font", &"Label", body_f)
	th.set_font("normal_font", &"RichTextLabel", body_f)
	th.set_font("bold_font", &"RichTextLabel", body_semi)
	th.set_font_size("normal_font_size", &"RichTextLabel", px(base, k))
	th.set_font_size("bold_font_size", &"RichTextLabel", px(base, k))
	th.set_font_size("mono_font_size", &"RichTextLabel", px(base, k))
	th.set_font("font", &"TooltipLabel", body_f)
	th.set_font_size("font_size", &"TooltipLabel", px(base, k))
	return th


# Legacy flat panel marks: skipped on authored UI-F2 StyleBoxTexture panels.
static func frame_marks(p: Control, k: float, brackets := true, bevel := true, col := SHEET_HAIR) -> void:
	var cut := float(px(CUT, k))
	var arm := float(px(BRACKET, k))
	var w := maxf(2.0, float(px(2, k)))
	var step := maxf(3.0, float(px(4, k)))
	p.draw.connect(func() -> void:
		if p.get_theme_stylebox("panel") is StyleBoxTexture:
			return
		var r := Rect2(Vector2.ZERO, p.size)
		if r.size.x < cut * 2.0 or r.size.y < cut * 2.0:
			return
		var pts := PackedVector2Array()
		var y := step * 0.5
		while y < r.size.y - 1.0:
			var x0 := maxf(1.0, cut - y)
			var x1 := r.size.x - 1.0 - maxf(0.0, y - (r.size.y - cut))
			if x1 > x0:
				pts.append(Vector2(x0, y))
				pts.append(Vector2(x1, y))
			y += step
		if pts.size() >= 2:
			p.draw_multiline(pts, SCAN, maxf(1.0, float(px(1, k))))
		if bevel:
			p.draw_line(Vector2(0, cut), Vector2(cut, 0), col, w, true)
		if brackets:
			var tr := Vector2(r.end.x - w * 0.5, w * 0.5)
			p.draw_line(tr + Vector2(-arm, 0), tr, col, w)
			p.draw_line(tr, tr + Vector2(0, arm), col, w)
			var bl := Vector2(w * 0.5, r.end.y - w * 0.5)
			p.draw_line(bl + Vector2(0, -arm), bl, col, w)
			p.draw_line(bl, bl + Vector2(arm, 0), col, w))


# the old name (Glass Shell's corner ticks): the full panel marks
static func ticks_on(p: Control, k: float, col := SHEET_HAIR) -> void:
	frame_marks(p, k, true, true, col)


# a segmented bar (hull, the heat gauge): n cells, the first `fill` of them lit; ghost cells (expected loss) hatched
static func seg_bar(k: float, f: float, col: Color, track: Color, h := 5.0, cells := 10, ghost_from := -1.0) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(0, px(h, k))
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var gap := maxf(1.0, float(px(2, k)))
	c.draw.connect(func() -> void:
		var w := c.size.x
		var cw := (w - gap * float(cells - 1)) / float(cells)
		if cw <= 1.0:
			return
		var fill := clampf(f, 0.0, 1.0) * w
		var gfrom := clampf(ghost_from, 0.0, 1.0) * w if ghost_from >= 0.0 else fill
		for i in cells:
			var x0 := float(i) * (cw + gap)
			var x1 := x0 + cw
			c.draw_rect(Rect2(x0, 0, cw, c.size.y), track)
			if fill > x0:
				var xe := minf(x1, fill)
				c.draw_rect(Rect2(x0, 0, xe - x0, c.size.y), col)
				# the expected loss: hatched over the part the volley should take (labelled "expected" where it shows)
				if gfrom < xe:
					var hs := maxf(x0, gfrom)
					c.draw_rect(Rect2(hs, 0, xe - hs, c.size.y), Color(WELL, 0.75))
					var step := maxf(3.0, float(px(4, k)))
					var x := hs - c.size.y
					while x < xe:
						var a0 := Vector2(maxf(x, hs), c.size.y - (maxf(x, hs) - x))
						var a1 := Vector2(minf(x + c.size.y, xe), c.size.y - (minf(x + c.size.y, xe) - x))
						c.draw_line(a0, a1, Color(col, 0.95), maxf(1.0, float(px(1, k))))
						x += step)
	c.resized.connect(func() -> void: c.queue_redraw())
	return c

# ---------------------------------------------------------------- the Briefing layout (campaign map, FINDINGS R165)

# the flat column: a solid fill and a 1 px quiet edge on its right. No chamfers, brackets, scanline or wells.
static func column(k: float, edge_right := true) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = COLUMN
	s.border_color = HAIR
	s.set_border_width_all(0)
	if edge_right:
		s.border_width_right = maxi(1, px(1, k))
	else:
		s.border_width_left = maxi(1, px(1, k))
	s.set_corner_radius_all(0)
	return s


# a flat fill with no edge (a route row, a hull bar track)
static func flat(col: Color, pad_x := 0.0, pad_y := 0.0, k := 1.0) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = col
	s.set_border_width_all(0)
	s.set_corner_radius_all(0)
	s.content_margin_left = px(pad_x, k)
	s.content_margin_right = px(pad_x, k)
	s.content_margin_top = px(pad_y, k)
	s.content_margin_bottom = px(pad_y, k)
	return s


# a 1 px rule in the quiet edge colour
static func rule(k: float) -> ColorRect:
	var r := ColorRect.new()
	r.color = HAIR
	r.custom_minimum_size = Vector2(0, maxi(1, px(1, k)))
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


# a route row: transparent, a slightly lighter fill when it is the picked one, a hint under the pointer
static func row_boxes(k: float, picked: bool, pad_x := 40.0, pad_y := 14.0, fill_picked := true) -> Dictionary:
	var filled := picked and fill_picked
	var n := flat(ROW_LIT if filled else Color.TRANSPARENT, pad_x, pad_y, k)
	var h := flat(ROW_LIT.lerp(TEXT, 0.07) if filled else Color(TEXT, 0.09 if picked else 0.06), pad_x, pad_y, k)
	var p := pressed_box(h)
	# A translucent row brightens the backing underneath it.
	if not filled: p.bg_color = Color(TEXT, 0.16 if picked else 0.12)
	return {"normal": n, "hover": h, "pressed": p, "disabled": n}


# A plain text button ("Map key", "Dossier", "Fleet and refits"): words only at rest, with the shared row highlight.
# It keeps the shared focus ring from make_theme.
static func plain_button(b: Button, k: float, size := 17.0, f: Font = null) -> void:
	var boxes := row_boxes(k, false, 0, 0)
	for st in ["normal", "hover", "pressed", "disabled"]:
		b.add_theme_stylebox_override(st, boxes[st])
	b.add_theme_color_override("font_color", BONE2)
	b.add_theme_color_override("font_hover_color", BONE)
	b.add_theme_color_override("font_pressed_color", BONE)
	b.add_theme_color_override("font_focus_color", BONE)
	b.add_theme_color_override("font_disabled_color", BONE3)
	b.add_theme_font_size_override("font_size", px(size, k))
	b.add_theme_font_override("font", f if f != null else body())
	b.focus_mode = Control.FOCUS_ALL
	button_pointer(b)


# Issue 4054 B5: the quiet text link's cue. A hairline underline under the words while the pointer or the keyboard is
# on it, and (chevron) a small thin chevron after the words for a link that opens a page. Drawn over the button, so the
# words, their width and the button's name never change. Give the chevron LINK_CHEVRON_W design px of room.
const LINK_CHEVRON_W := 12.0
static func link_cue(b: Button, k: float, chevron := false) -> void:
	if b == null:
		return
	var had := b.has_meta("link_cue")
	b.set_meta("link_cue", chevron or bool(b.get_meta("link_cue", false)))   # a second call may add the chevron
	if had:
		b.queue_redraw()
		return
	b.draw.connect(func():
		var chevron_on := bool(b.get_meta("link_cue", false))
		var f := b.get_theme_font("font")
		var fs := b.get_theme_font_size("font_size")
		if f == null or b.text == "":
			return
		var tw := f.get_string_size(b.text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
		var sb := b.get_theme_stylebox("normal")
		var ml := sb.get_margin(SIDE_LEFT) if sb != null else 0.0
		var mr := sb.get_margin(SIDE_RIGHT) if sb != null else 0.0
		var room := float(px(LINK_CHEVRON_W, k)) if chevron_on else 0.0
		var x0 := ml
		if b.alignment == HORIZONTAL_ALIGNMENT_CENTER:
			x0 = (b.size.x - tw - room) * 0.5
		elif b.alignment == HORIZONTAL_ALIGNMENT_RIGHT:
			x0 = b.size.x - mr - tw - room
		var asc := f.get_ascent(fs)
		var base_y := roundf((b.size.y - (asc + f.get_descent(fs))) * 0.5 + asc)
		var lw := float(maxi(1, px(1, k)))
		var on := b.is_hovered() or b.has_focus()
		var col: Color = b.get_theme_color("font_hover_color") if on else b.get_theme_color("font_color")
		if chevron_on:
			var cx := x0 + tw + float(px(5, k)); var cy := base_y - asc * 0.36; var a := float(px(3, k))
			b.draw_polyline(PackedVector2Array([Vector2(cx, cy - a), Vector2(cx + a, cy), Vector2(cx, cy + a)]), col, lw, true)
		if on and not b.disabled:
			b.draw_line(Vector2(x0, base_y + float(px(3, k))), Vector2(x0 + tw, base_y + float(px(3, k))), Color(col, 0.8), lw))


# The Briefing jump CTA on the locked UI-F2 Dual-Cap Obsidian bar.
static func jump_boxes(k: float) -> Dictionary:
	return _uif2().button_boxes("cta", k)


# The key cap on the filled button: a dark wash, no edge.
static func keycap_flat(k: float) -> StyleBoxFlat:
	var s := flat(Color(ON_EMBER, 0.16), 7.0, 2.0, k)
	return s


# Authored UI-F2 tooltip plate (smoked obsidian with thin steel rim).
static func tip(k: float) -> StyleBox:
	return _uif2().tooltip_box(k)


# pips: n of total lit (a half shows as a half), for the danger of a fight (four, sage) and the hunt clock (four, ALERT)
static func pips(k: float, n: float, on := BONE, w := 5.0, h := 12.0, gap := 3.0, total := 4, off := IRON3) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(px(w, k) * total + px(gap, k) * (total - 1), px(h, k))
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.draw.connect(func() -> void: draw_pips(c, Vector2.ZERO, k, n, on, w, h, gap, total, off))
	return c


static func draw_pips(ci: CanvasItem, at: Vector2, k: float, n: float, on := BONE, w := 5.0, h := 12.0, gap := 3.0, total := 4, off := IRON3) -> void:
	var pw := float(px(w, k))
	var ph := float(px(h, k))
	var pg := float(px(gap, k))
	for i in total:
		var r := Rect2(at.x + float(i) * (pw + pg), at.y, pw, ph)
		ci.draw_rect(r, off)
		var f := clampf(n - float(i), 0.0, 1.0)
		if f > 0.0:
			ci.draw_rect(Rect2(r.position, Vector2(pw * f, ph)), on)


# plain words on the map with a dark halo, no strip or tag behind them (the campaign map exception, ui_style.md 3).
# at is the left end of the baseline.
static func halo_text(ci: CanvasItem, f: Font, at: Vector2, t: String, size: int, col: Color, k: float) -> void:
	ci.draw_string_outline(f, at, t, HORIZONTAL_ALIGNMENT_LEFT, -1, size, maxi(6, px(10, k)), Color(HALO, 0.5))
	ci.draw_string_outline(f, at, t, HORIZONTAL_ALIGNMENT_LEFT, -1, size, maxi(3, px(5, k)), Color(HALO, 0.92))
	ci.draw_string(f, at, t, HORIZONTAL_ALIGNMENT_LEFT, -1, size, col)


# the square number marker of a next jump on the map (the same 1, 2, 3 as the route rows): filled ember with dark text
# for the picked one, outlined for the others
static func marker(ci: CanvasItem, center: Vector2, k: float, label: String, f: Font, picked: bool, side := 34.0) -> void:
	var s := float(px(side, k))
	var r := Rect2(center - Vector2(s, s) * 0.5, Vector2(s, s))
	ci.draw_rect(r, MAP_EMBER if picked else INK)
	ci.draw_rect(r.grow(-float(px(1, k))), MAP_EMBER, false, float(maxi(2, px(2, k))))
	var fs := px(17, k)
	var w := f.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x
	var base := center.y + (f.get_ascent(fs) - f.get_descent(fs)) * 0.5
	ci.draw_string(f, Vector2(center.x - w * 0.5, base), label, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, ON_EMBER if picked else MAP_EMBER)


# a small filled diamond: the Hunter mark (ALERT) over a stop, beside a route row
static func diamond(ci: CanvasItem, center: Vector2, r: float, col: Color) -> void:
	ci.draw_colored_polygon(PackedVector2Array([center + Vector2(0, -r), center + Vector2(r, 0), center + Vector2(0, r), center + Vector2(-r, 0)]), col)


# Solid pictographs on a 16-unit canvas, shared by the map, its legend and its key (issue 4299 B4): crossed blades for a
# fight, a skull for an elite one, a hull in its gantry for the shipyard, a wrench, a question mark and a crown.
const STOP_ICON_PX := 24.0
const STOP_ICON_GAP := 7.0
const STOP_ICON_FADED := 0.5
const STOP_ICONS := {"battle": "Fight", "elite": "Elite fight", "shipyard": "Shipyard", "repair": "Repairs", "event": "Event", "boss": "Sector flagship"}

# Each kind's solid shapes ("fill", closed), thick strokes ("line", [points, width]), holes and dots, in 16-unit space.
static func _stop_shapes(kind: String) -> Dictionary:
	var fill: Array = []
	var line: Array = []
	var hole: Array = []
	var dot: Array = []
	match kind:
		"battle":
			for side in [-1.0, 1.0]:
				fill.append(_mirrored([[-7.0, -7.0], [-4.4, -6.4], [3.4, 1.6], [1.6, 3.4], [-6.4, -4.4]], side))
				line.append([_mirrored([[0.0, 5.0], [5.0, 0.0]], side), 1.9])
				line.append([_mirrored([[3.2, 3.2], [6.2, 6.2]], side), 2.3])
		"elite":
			fill.append(PackedVector2Array([Vector2(-4.0, -6.4), Vector2(4.0, -6.4), Vector2(6.6, -3.2), Vector2(6.4, 0.8), Vector2(4.0, 3.2),
				Vector2(3.6, 6.6), Vector2(-3.6, 6.6), Vector2(-4.0, 3.2), Vector2(-6.4, 0.8), Vector2(-6.6, -3.2)]))
			for side in [-1.0, 1.0]:
				hole.append(_mirrored([[1.2, -1.6], [4.6, -2.6], [4.4, 0.8], [1.8, 1.0]], side))
				hole.append(_mirrored([[0.8, 4.2], [1.7, 4.2], [1.7, 6.7], [0.8, 6.7]], side))
		"shipyard":
			line.append([PackedVector2Array([Vector2(-6.4, 6.6), Vector2(-6.4, -6.0), Vector2(6.4, -6.0), Vector2(6.4, 6.6)]), 1.9])
			fill.append(PackedVector2Array([Vector2(0, -3.8), Vector2(2.5, -0.4), Vector2(3.4, 5.6), Vector2(1.4, 4.7), Vector2(0, 6.2),
				Vector2(-1.4, 4.7), Vector2(-3.4, 5.6), Vector2(-2.5, -0.4)]))
		"repair":
			line.append([PackedVector2Array([Vector2(-5.6, 5.6), Vector2(1.6, -1.6)]), 3.2])
			var jaw := PackedVector2Array()
			for i in 13:
				var a := deg_to_rad(5.0 + 260.0 * i / 12.0)
				jaw.append(Vector2(3.5, -3.5) + Vector2(cos(a), sin(a)) * 2.9)
			line.append([jaw, 2.4])
		"event":
			var hook := PackedVector2Array()
			for i in 11:
				var a := deg_to_rad(-190.0 + 240.0 * i / 10.0)
				hook.append(Vector2(0, -3.0) + Vector2(cos(a), sin(a)) * 3.6)
			hook.append(Vector2(0.0, 1.4)); hook.append(Vector2(0.0, 2.8))
			line.append([hook, 2.3])
			dot.append([Vector2(0, 5.9), 1.5])
		"boss":
			fill.append(PackedVector2Array([Vector2(-7.0, -3.8), Vector2(-3.4, -0.4), Vector2(0, -6.4), Vector2(3.4, -0.4), Vector2(7.0, -3.8),
				Vector2(5.4, 3.0), Vector2(-5.4, 3.0)]))
			line.append([PackedVector2Array([Vector2(-5.4, 5.6), Vector2(5.4, 5.6)]), 2.0])
	return {"fill": fill, "line": line, "hole": hole, "dot": dot}

static func _mirrored(points: Array, side: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in points: out.append(Vector2(float(p[0]) * side, float(p[1])))
	return out

static func stop_icon(ci: CanvasItem, center: Vector2, kind: String, k: float, opacity := 1.0) -> void:
	if kind == "drydock": kind = "repair"   # issue 4049 Package 2A: one repair stop
	var shapes := _stop_shapes(kind)
	var unit := STOP_ICON_PX / 16.0 * k
	var at := func(path: PackedVector2Array) -> PackedVector2Array:
		var points := PackedVector2Array()
		for point in path: points.append(center + point * unit)
		return points
	for pass_i in 2:
		var col := Color(HALO, 0.95 * opacity) if pass_i == 0 else Color(BONE, opacity)
		var grow := 3.0 if pass_i == 0 else 0.0
		# Solid strokes keep the retained briefing column visible in Windows Forward+.
		for path in shapes["fill"]:
			var points: PackedVector2Array = at.call(path)
			if pass_i == 0:
				points.append(points[0])
				ci.draw_polyline(points, col, grow * unit, false)
			else: ci.draw_colored_polygon(points, col)
		for stroke in shapes["line"]: ci.draw_polyline(at.call(stroke[0]), col, (float(stroke[1]) + grow) * unit, false)
		for spot in shapes["dot"]: ci.draw_circle(center + spot[0] * unit, (float(spot[1]) + grow * 0.5) * unit, col, true, -1.0, false)
	for path in shapes["hole"]: ci.draw_colored_polygon(at.call(path), Color(HALO, opacity))

# The legend's words, short enough for one line over the map (issue 4299 B4); the Map Key keeps each stop's full name.
const STOP_WORDS := {"battle": "Fight", "elite": "Elite", "shipyard": "Shipyard", "repair": "Repairs", "event": "Event", "boss": "Flagship"}

# A thin line from a name on the map to its stop, when the name had to stand off (issue 4299 B3): crisp ivory over a dark
# edge, with a small square where it meets the stop.
static func leader(ci: CanvasItem, from: Vector2, to: Vector2, k: float) -> void:
	var dot := float(px(5, k))
	for pass_i in 2:
		var col := Color(HALO, 0.85) if pass_i == 0 else Color(TEXT, 0.8)
		var grow := float(px(1, k)) if pass_i == 0 else 0.0
		ci.draw_line(from, to, col, float(maxi(1, px(1.25, k))) + grow * 2.0, false)
		ci.draw_rect(Rect2(to - Vector2.ONE * dot * 0.5, Vector2.ONE * dot).grow(grow), col)

static func stop_key(kind: String, k: float) -> Control:
	var c := Control.new(); c.custom_minimum_size = Vector2(px(34, k), px(26, k)); c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.draw.connect(func(): stop_icon(c, c.size * 0.5, kind, k))
	return c

# Region emblems share the stop icons' simple outlines. Coordinates use a 40 px canvas.
const REGION_EMBLEMS := ["boneyard", "nebula", "world", "frontier", "deep"]
static func region_emblem(kind: String, k: float, words := "") -> Control:
	var c := Control.new(); c.name = "RegionEmblem"; c.custom_minimum_size = Vector2(px(40, k), px(40, k))
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER; c.mouse_filter = Control.MOUSE_FILTER_PASS
	c.tooltip_text = words   # what the emblem means, on hover (issue 4299)
	c.set_meta("region", kind)
	c.draw.connect(func(): draw_region_emblem(c, c.size * 0.5, kind, k))
	return c

static func draw_region_emblem(ci: CanvasItem, center: Vector2, kind: String, k: float) -> void:
	var paths: Array = []
	var ellipse = func(at: Vector2, radius: Vector2, tilt: float = 0.0) -> PackedVector2Array:
		var points := PackedVector2Array()
		for i in 49: points.append(at + (Vector2(cos(TAU * i / 48.0), sin(TAU * i / 48.0)) * radius).rotated(tilt))
		return points
	match kind:
		"boneyard":
			paths.append(PackedVector2Array([Vector2(-3, -6), Vector2(-12, -6), Vector2(-17, 0), Vector2(-12, 6), Vector2(-3, 6), Vector2(-6, 2), Vector2(-2, -1), Vector2(-3, -6)]))
			paths.append(PackedVector2Array([Vector2(4, -7), Vector2(15, -5), Vector2(16, 6), Vector2(4, 7), Vector2(7, 2), Vector2(3, -2), Vector2(4, -7)]))
		"nebula":
			paths.append(PackedVector2Array([Vector2(-7, 7), Vector2(-12, 7), Vector2(-16, 3), Vector2(-15, -3), Vector2(-10, -6), Vector2(-5, -5), Vector2(-3, -12), Vector2(5, -14), Vector2(11, -9), Vector2(11, -4), Vector2(16, -1), Vector2(17, 4), Vector2(12, 7), Vector2(8, 7)]))
			paths.append(PackedVector2Array([Vector2(2, -5), Vector2(-4, 4), Vector2(2, 4), Vector2(-1, 15), Vector2(9, 1), Vector2(3, 1)]))
		"world": paths.append(ellipse.call(Vector2.ZERO, Vector2(10, 10))); paths.append(ellipse.call(Vector2.ZERO, Vector2(18, 5), -0.45))
		"frontier":
			for rock in [[Vector2(-10, 5), 7.0], [Vector2(8, 8), 6.0], [Vector2(3, -10), 7.0]]:
				var points := PackedVector2Array()
				for i in 7: points.append(rock[0] + Vector2(cos(TAU * i / 6.0), sin(TAU * i / 6.0)) * rock[1] * (0.85 if i % 2 == 0 else 1.0))
				paths.append(points)
		"deep": paths.append(ellipse.call(Vector2.ZERO, Vector2(15, 15))); paths.append(ellipse.call(Vector2(4, -3), Vector2(1.5, 1.5)))
	for path in paths:
		var points := PackedVector2Array()
		for point in path: points.append(center + point * k)
		ci.draw_polyline(points, TEXT2, maxf(1.0, 2.0 * k), false)


# a thin hull bar for the briefing column: one line, the lit part in col
static func thin_bar(k: float, f: float, col: Color, w := 72.0, h := 3.0, track := IRON3) -> Control:
	var c := Control.new()
	c.custom_minimum_size = Vector2(px(w, k), px(h, k))
	c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.draw.connect(func() -> void:
		c.draw_rect(Rect2(Vector2.ZERO, c.size), track)
		c.draw_rect(Rect2(Vector2.ZERO, Vector2(c.size.x * clampf(f, 0.0, 1.0), c.size.y)), col))
	return c
