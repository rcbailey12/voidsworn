extends SceneTree
# Issue 4581 (UI-BIBLE-LOCK-1, Wave 1 PR A, Refs 4366): headless craft check for the E3 stat pill, the icon chip and the
# KEEL icons used by the Vault, the Reward Cards and the Sector Briefing.
#
# The check guards the Ryan quality bar for Wave 1:
#   1. The authored t3_pill.png loads, is baked at 3x the design size, and keeps the pill 9-patch alpha law
#      (transparent outside the cut corner, solid in the face).
#   2. T3.stat_pill() and T3.icon_chip() each build a PanelContainer tagged with the "t3_e3_pill" meta so invariant
#      tests find them. The shell wears the t3_pill 9-patch and never a plain StyleBoxFlat.
#   3. Every semantic tone (good, bad, warn, money, shield, neutral) reads at >= 5.0 : 1 WCAG contrast on the baked face
#      (#141920), so the figure never becomes unreadable at any tint.
#   4. Every font override inside the pill routes through the unified GS loader (GS.num for the figure, GS.sheet_body
#      for the caption), so ui_font_lint stays at zero stray overrides for the pill.
#   5. The pill never clips its children at 1.00 / 1.15 / 1.30 UI scale, and the chip keeps its height constant.
#   6. Every KEEL glyph the Vault and Sector Briefing need (coins, repair, shield, hull, flame, bolt, storm_eye, mark,
#      war_banner, no_fire, no_move, hunter_clock, shop_price, salvage_pay, gate_skull, transit_repair, credit_cost,
#      bio_cost, fleet_pill, renown, xp_award, cp_slot) returns a non-null Texture2D whose alpha is non-empty inside the
#      safe inner margin.
# Run: godot --headless --path godot --script res://ui/test/t3_pill_and_icon_craft_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const KeelIcons := preload("res://ui/battle/icons/keel_icons.gd")
const GS := preload("res://ui/theme/glass_shell.gd")

var fails := 0
var stage: Control

const PILL_TONES := [&"good", &"bad", &"warn", &"money", &"shield", &"neutral"]
const WAVE1_ICONS := [
	"coins", "repair", "shield", "hull", "flame", "bolt", "storm_eye", "mark", "war_banner",
	"no_fire", "no_move", "hunter_clock", "shop_price", "salvage_pay", "gate_skull", "transit_repair",
	"credit_cost", "bio_cost", "fleet_pill", "renown", "xp_award", "cp_slot",
]
const MIN_WCAG := 5.0
const PILL_FACE := Color("#141920")


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok:
		fails += 1


func _initialize() -> void:
	GUARD.arm(self, "t3_pill_and_icon_craft_check")
	_run.call_deferred()


func _run() -> void:
	stage = Control.new()
	stage.size = Vector2(2560, 1440)
	root.add_child(stage)
	_check_pill_art()
	_check_tone_contrast()
	await _check_pill_layout(1.0)
	await _check_pill_layout(1.15)
	await _check_pill_layout(1.30)
	_check_icon_chip_meta()
	_check_keel_glyphs()
	print("t3_pill_and_icon_craft_check: %s (%d failures)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)


# 1. The authored PNG: 3x the design size, transparent outside the cut corner, solid face in the middle.
func _check_pill_art() -> void:
	var img: Image = Kit._image("t3_pill")
	check(img != null, "t3_pill.png loads")
	if img == null:
		return
	var sz: Vector2 = Kit.ART_SPECS["t3_pill"]["size"]
	check(img.get_size() == Vector2i(sz * Kit.ART_SCALE),
		"t3_pill is baked at 3x (got %s, want %s)" % [str(img.get_size()), str(sz * Kit.ART_SCALE)])
	check(img.get_pixel(0, 0).a < 0.05 and img.get_pixel(img.get_width() / 2, img.get_height() / 2).a > 0.99,
		"t3_pill keeps the transparent outside and the solid centre (9-patch alpha law)")
	var ip := "res://ui/theme/t3/t3_pill.png.import"
	if FileAccess.file_exists(ip):
		var t := FileAccess.get_file_as_string(ip)
		check(t.contains("compress/mode=0") and t.contains("mipmaps/generate=false"),
			"t3_pill.png.import is lossless with no mipmaps")


# 2. and 3.: every tone reads >= 5:1 against the baked face, and the tone colour is a real semantic through MEANING.
func _check_tone_contrast() -> void:
	for tone in PILL_TONES:
		var tone_name: StringName = tone
		var c: Color = Kit.colour(tone_name)
		var ratio := UiF2.contrast_ratio(c, PILL_FACE)
		check(ratio >= MIN_WCAG,
			"tone %s reads at %.2f : 1 on the pill face (floor %.1f)" % [str(tone_name), ratio, MIN_WCAG])
	# Money is the new Wave 1 token. The constant must live in UiF2 so other screens read it too.
	check(absf(UiF2.MONEY.r - 0.909) < 0.02 and absf(UiF2.MONEY.g - 0.811) < 0.02 and absf(UiF2.MONEY.b - 0.415) < 0.02,
		"UiF2.MONEY is the warm brass gold (#e8cf6a)")


# 4. and 5.: build a pill at each scale and assert its structure.
func _check_pill_layout(k: float) -> void:
	var row := HBoxContainer.new()
	row.position = Vector2(UiScale.px(40, k), UiScale.px(40, k))
	row.add_theme_constant_override("separation", UiScale.px(12, k))
	# The pill's labels pick up GS.num() for the figure and GS.sheet_body() for the caption through the UiF2
	# pill theme type variations, so the test needs the real UiF2 theme at this k in the ancestry. Applying it
	# to the row keeps the per-k build local and lets a later row at a different k use its own theme.
	row.theme = UiF2.build_theme(k)
	stage.add_child(row)
	var built: Array[PanelContainer] = []
	for tone in PILL_TONES:
		var tone_name: StringName = tone
		var pill: PanelContainer = Kit.stat_pill("+25%%", "battle pay", tone_name, "coins", k)
		row.add_child(pill)
		built.append(pill)
	await process_frame
	await process_frame
	for pill in built:
		var tone := String(pill.get_meta("t3_pill_tone", ""))
		check(pill.get_meta("t3_e3_pill", false),
			"stat_pill(%s) carries the t3_e3_pill meta so invariant tests find it (k %.2f)" % [tone, k])
		var panel_sb: StyleBox = pill.get_theme_stylebox("panel")
		check(panel_sb is StyleBoxTexture,
			"stat_pill(%s) wears the authored t3_pill 9-patch, never a plain StyleBoxFlat (k %.2f)" % [tone, k])
		check(pill.size.y >= UiScale.px(Kit.PILL_HEIGHT, k) - 1,
			"stat_pill(%s) is at least PILL_HEIGHT * k tall, never clipped (k %.2f, size %s)" % [tone, k, str(pill.size)])
		# Fonts route through the unified GS loader: the figure is GS.num(), the caption is GS.sheet_body(). No stray
		# font override may land on an inner Label.
		var row_control := pill.get_child(0)
		var figure: Label = row_control.find_child("PillFigure", true, false) as Label
		check(figure != null and figure.get_theme_font("font") == GS.num(),
			"stat_pill(%s) figure uses GS.num() (unified font loader) at k %.2f" % [tone, k])
		var caption := row_control.find_child("PillCaption", true, false) as Label
		if caption != null:
			check(caption.get_theme_font("font") == GS.sheet_body(),
				"stat_pill(%s) caption uses GS.sheet_body() (unified font loader) at k %.2f" % [tone, k])
			check(caption.get_theme_font_size("font_size") >= UiScale.px(UiScale.MIN_TEXT, k),
				"stat_pill(%s) caption text at or over the 17 px floor at k %.2f" % [tone, k])
		var icon := row_control.find_child("PillIcon", true, false) as TextureRect
		if icon != null:
			check(icon.texture != null and icon.custom_minimum_size.y == UiScale.px(Kit.PILL_ICON_SIZE, k),
				"stat_pill(%s) icon is optically centred at pill_icon_size * k (k %.2f)" % [tone, k])
	row.queue_free()
	await process_frame


# The icon chip wears the same shell and meta so invariant tests do not have to know a second pill grammar.
func _check_icon_chip_meta() -> void:
	# Build the UiF2 theme at k = 1.0 and apply it to a wrapper so the chip's labels resolve the pill
	# figure and caption fonts through the theme type variations.
	var wrap := Control.new()
	wrap.theme = UiF2.build_theme(1.0)
	stage.add_child(wrap)
	var chip := Kit.icon_chip("coins", "70", "credits", &"money", 1.0)
	wrap.add_child(chip)
	check(chip.get_meta("t3_e3_pill", false) and String(chip.get_meta("t3_pill_tone", "")) == "money",
		"icon_chip carries the same t3_e3_pill meta and the right tone")
	# An unknown icon id simply drops the icon, never leaves a broken square.
	var no_icon := Kit.icon_chip("not_a_real_icon", "5", "ships", &"neutral", 1.0)
	wrap.add_child(no_icon)
	check(no_icon.get_node_or_null("ChipRow/PillIcon") == null,
		"icon_chip with an unknown icon id leaves no blank square, just the figure and label")
	# An empty value chip has no PillFigure, so the ChipRow's icon-to-caption gap stays tight (Neon R1 Blocker 4).
	var empty_val := Kit.icon_chip("shield", "", "No shields", &"neutral", 1.0)
	wrap.add_child(empty_val)
	check(empty_val.get_node_or_null("ChipRow/PillFigure") == null,
		"icon_chip with an empty value drops the PillFigure so the gap stays tight, never double-wide")
	# tooltip wiring: tooltip_text set and MOUSE_FILTER_PASS when non-empty, MOUSE_FILTER_IGNORE when empty.
	var tipped := Kit.icon_chip("coins", "70", "credits", &"money", 1.0, "70 credits earned this battle")
	wrap.add_child(tipped)
	check(tipped.tooltip_text == "70 credits earned this battle" and tipped.mouse_filter == Control.MOUSE_FILTER_PASS,
		"icon_chip with a tooltip sets tooltip_text and flips mouse_filter to PASS")
	check(chip.mouse_filter == Control.MOUSE_FILTER_IGNORE and chip.tooltip_text == "",
		"icon_chip with no tooltip stays MOUSE_FILTER_IGNORE so a reward card never swallows the click")
	var tipped_pill := Kit.stat_pill("+25%", "battle pay", &"money", "coins", 1.0, "warm brass gold")
	wrap.add_child(tipped_pill)
	check(tipped_pill.tooltip_text == "warm brass gold" and tipped_pill.mouse_filter == Control.MOUSE_FILTER_PASS,
		"stat_pill with a tooltip sets tooltip_text and flips mouse_filter to PASS")
	chip.queue_free()
	no_icon.queue_free()
	empty_val.queue_free()
	tipped.queue_free()
	tipped_pill.queue_free()
	wrap.queue_free()


# 6. Every Wave 1 icon id passes four strict KEEL craft invariants (Neon R1 Blocker 1 upgrade):
#    - returns a real Texture2D at 128x128 or bigger
#    - zero alpha on the raster border at both normal and heavy weight (no miter / arrow / vertex clips)
#    - ink coverage in [0.03, 0.55] inside the safe inner margin (not blank, not filled solid)
#    - visual centroid sits inside the safe inner box (optically centred)
#    - distinct silhouettes across the 13 new Wave 1 glyphs (Jaccard similarity under 0.85 pairwise)
const MIN_INK_FRAC := 0.03
const MAX_INK_FRAC := 0.55
const WAVE1_NEW_GLYPHS := [
	"no_fire", "no_move", "hunter_clock", "shop_price", "salvage_pay", "gate_skull", "transit_repair",
	"credit_cost", "bio_cost", "fleet_pill", "renown", "xp_award", "cp_slot",
]


# Pulls the raster for a glyph and runs the craft invariants. Returns the binary ink mask (true=alpha>0.5) so the
# distinctiveness pass can diff it against every other glyph.
func _craft_check_glyph(id: String, heavy: bool) -> Array:
	var weight := "heavy" if heavy else "normal"
	var tex: Texture2D = KeelIcons.glyph(id, heavy)
	check(tex != null and tex.get_size().x >= 128 and tex.get_size().y >= 128,
		"KEEL glyph '%s' (%s) renders at 128x128 or bigger" % [id, weight])
	if tex == null:
		return []
	var img := tex.get_image()
	if img == null:
		check(false, "KEEL glyph '%s' (%s) has no image" % [id, weight])
		return []
	if img.is_compressed():
		img.decompress()
	var w := img.get_width()
	var h := img.get_height()
	# Neon R2 Blocker 2: the safe-margin invariant is the real one. At 128x128 the [4..28] / 32 grid safe box maps to
	# [16..112] px. Any pixel with alpha >= 0.1 that leaks past that box is a miter spike, a square cap overhang or an
	# arrow apex that will bloat into the pill chamfer at 18 px. Enforce it on every column and row outside the box.
	var lo := int(float(w) * 4.0 / 32.0)
	var hi := int(float(w) * 28.0 / 32.0)
	var leak := 0
	for y in h:
		for x in w:
			if x < lo or x >= hi or y < lo or y >= hi:
				if img.get_pixel(x, y).a >= 0.1:
					leak += 1
	check(leak == 0,
		"KEEL glyph '%s' (%s): 0 ink leak past the [4..28] safe margin, got %d px (box [%d..%d] on a %dx%d raster)"
		% [id, weight, leak, lo, hi - 1, w, h])
	# Ink coverage: scan the full raster. Count pixels with alpha above 0.5 (binarised ink mask) and divide by total.
	var mask: Array = []
	var ink := 0
	mask.resize(w * h)
	for y in h:
		for x in w:
			var on := img.get_pixel(x, y).a > 0.5
			mask[y * w + x] = on
			if on:
				ink += 1
	var frac := float(ink) / float(w * h)
	check(frac >= MIN_INK_FRAC and frac <= MAX_INK_FRAC,
		"KEEL glyph '%s' (%s): ink fraction %.3f in [%0.2f, %0.2f]" % [id, weight, frac, MIN_INK_FRAC, MAX_INK_FRAC])
	# Visual centroid: average x,y of all inked pixels must land inside the safe inner box (12%..88% of the raster).
	if ink > 0:
		var cx := 0.0
		var cy := 0.0
		for y in h:
			for x in w:
				if mask[y * w + x]:
					cx += x
					cy += y
		cx /= float(ink)
		cy /= float(ink)
		check(cx >= w * 0.12 and cx <= w * 0.88 and cy >= h * 0.12 and cy <= h * 0.88,
			"KEEL glyph '%s' (%s): centroid (%.1f, %.1f) sits inside the safe inner box" % [id, weight, cx, cy])
	return [id, mask, w, h, ink]


func _check_keel_glyphs() -> void:
	# Pass 1: every Wave 1 glyph is known. The 13 NEW glyphs get the strict craft invariants (border-zero, ink,
	# centroid); the existing glyphs (coins, hull, bolt and friends) keep the one legacy assertion for continuity.
	for id in WAVE1_ICONS:
		check(KeelIcons.has_glyph(id), "KEEL glyph '%s' is known" % id)
	# Pass 2: strict invariants on the 13 new glyphs only.
	var masks: Array = []
	for id in WAVE1_NEW_GLYPHS:
		if not KeelIcons.has_glyph(id):
			continue
		_craft_check_glyph(id, false)
		var info := _craft_check_glyph(id, true)
		if info.size() == 5:
			masks.append(info)
	# Pass 3: pairwise distinctiveness over the 13 NEW glyphs. Same raster size for every mask so Jaccard is comparable.
	for i in masks.size():
		for j in range(i + 1, masks.size()):
			var a = masks[i]
			var b = masks[j]
			var am = a[1]; var bm = b[1]
			var inter := 0
			var uni := 0
			for k in am.size():
				if am[k] or bm[k]:
					uni += 1
					if am[k] and bm[k]:
						inter += 1
			var jaccard := float(inter) / float(maxi(1, uni))
			check(jaccard <= 0.85,
				"KEEL glyphs '%s' vs '%s' are visually distinct (Jaccard %.3f, cap 0.85)" % [a[0], b[0], jaccard])
	# Pass 4: every Wave 1 icon (existing + new) has non-empty alpha inside the safe inner margin so a missing-glyph
	# blank never ships. Keeps the legacy check for the 9 existing icons the Vault and Sector Briefing also reuse.
	for id in WAVE1_ICONS:
		if WAVE1_NEW_GLYPHS.has(id):
			continue
		if not KeelIcons.has_glyph(id):
			continue
		var tex: Texture2D = KeelIcons.glyph(id, true)
		if tex == null:
			check(false, "KEEL glyph '%s' has a texture" % id)
			continue
		var img := tex.get_image()
		if img == null:
			check(false, "KEEL glyph '%s' has no image" % id)
			continue
		if img.is_compressed():
			img.decompress()
		var w := img.get_width()
		var h := img.get_height()
		var left := int(w * 0.16)
		var right := int(w * 0.84)
		var top := int(h * 0.16)
		var bottom := int(h * 0.84)
		var hit := false
		for y in range(top, bottom, 4):
			for x in range(left, right, 4):
				if img.get_pixel(x, y).a >= 0.5:
					hit = true
					break
			if hit:
				break
		check(hit, "KEEL glyph '%s' has crisp non-empty alpha inside the safe inner margin" % id)
