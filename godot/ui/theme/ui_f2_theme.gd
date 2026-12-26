extends RefCounted
## Shared UI-F2 ("Tiered Priority Contrast + Dual-Cap Obsidian CTA") authored theme kit (issue #3531).
##
## One authored 9-patch PNG chrome kit for every Voidsworn screen (Shipyard, Battle HUD, Campaign Map,
## Admiral/Fleet select, Title/Menus, Modals, Hover Cards, and Tooltips). Zero draw_rect chrome and
## zero script-level GPU statics (issue 1204 safe: textures are cached per Theme or per instance).

const GS := preload("res://ui/theme/glass_shell.gd")
const UiScale := preload("res://ui/ui_scale.gd")

const ART_DIR := "res://ui/theme/ui_f2/"
const THEME_TRES_PATH := "res://ui/theme/ui_f2_theme.tres"

# Semantic Theme type variations exposed by build_theme() and ui_f2_theme.tres.
const VAR_PANEL := &"UiF2Panel"
const VAR_TROUGH := &"UiF2Trough"
const VAR_BTN_PRIMARY := &"UiF2BtnPrimary"
const VAR_BTN_SECONDARY := &"UiF2BtnSecondary"
const VAR_BTN_CTA := &"UiF2BtnCta"
const CTA_SIZE := 22
const VAR_TAB_ACTIVE := &"UiF2TabActive"
const VAR_TAB_INACTIVE := &"UiF2TabInactive"
const VAR_TOOLTIP := &"UiF2Tooltip"
const VAR_MODAL := &"UiF2Modal"
# UI-BIBLE-LOCK-1 (issue 4581): the T3 E3 pill figure (GS.num, tabular, 20 px floor) and caption (GS.sheet_body,
# 17 px floor per rule 9.4). Kit.stat_pill and Kit.icon_chip set these variations on their labels so the font and
# size come from the theme, with zero raw add_theme_font_override or add_theme_font_size_override calls.
const VAR_PILL_FIGURE := &"T3PillFigure"
const VAR_PILL_CAPTION := &"T3PillCaption"

const ALL_VARIATIONS := [
	VAR_PANEL,
	VAR_TROUGH,
	VAR_BTN_PRIMARY,
	VAR_BTN_SECONDARY,
	VAR_BTN_CTA,
	VAR_TAB_ACTIVE,
	VAR_TAB_INACTIVE,
	VAR_TOOLTIP,
	VAR_MODAL,
	VAR_PILL_FIGURE,
	VAR_PILL_CAPTION,
]

const BUTTON_STATES := ["normal", "hover", "pressed", "focus", "disabled"]

# Locked UI-F2 palette (sampled from docs/shots/issue-3531-neon/ui_f2_locked.jpg, RULEBOOK 9.4 & 9.5).
# Surfaces
const OBSIDIAN_BG := Color("#12151a")
const OBSIDIAN_TOP := Color("#20262e")
const OBSIDIAN_RAIL := Color("#232830")
const TROUGH_BG := Color("#0a0c10")
const TOOLTIP_BG := Color("#0f1218")
const MODAL_BG := Color("#11151b")
const BACKDROP_SHADE := Color(0.03, 0.04, 0.055, 0.80)

# Metallic framing & structural rules
const STEEL_LIGHT := Color("#8c9aa8")
const STEEL_BORDER := Color("#464f5b")
const STEEL_MUTED := Color("#2c323a")
const SECONDARY_EDGE := Color("#908070")

# Unified warm-ember priority accent (zero rainbow clutter)
const EMBER_CORE := Color("#ffb860")
const EMBER := Color("#ff8a3a")
const EMBER_DEEP := Color("#c45c1c")
const EMBER_DISABLED := Color("#5e4c3e")

# Tactical readouts (Glacier reserved for shields only per RULEBOOK 9.5)
const HULL_FILL := Color("#e8e4dc")
const HULL_LOW := Color("#ff5530")
const SHIELD_GLACIER := Color("#92b8e8")
const ALERT_HUNTER := Color("#ff559e")
const BAR_TRACK := Color("#1a1e24")

# Issue 4581 (UI-BIBLE-LOCK-1, Wave 1 PR A): the money tone for credits, biomass, Renown and battle pay. A warm brass gold
# at hue 48 so it reads apart from ember (hue 24) at a glance and never signals "the next action". Reads >= 7 : 1 on the
# E3 stat pill's recessed face (#141920) and the trough background alike (RULEBOOK 9.4).
const MONEY := Color("#e8cf6a")

# High-contrast inks (all >= 4.5:1 WCAG contrast on dark obsidian and trough surfaces)
const TEXT_PRIMARY := Color("#f4f0ea")
const TEXT_BRIGHT := Color("#ffffff")
const TEXT_SECONDARY := Color("#c6ccd4")
const TEXT_MUTED := Color("#8e96a2")
const TEXT_DISABLED := Color("#78808c")
const FOCUS_RING := Color("#f4ecde")

# Authoritative 9-patch specifications:
#   margins = [left, top, right, bottom] in PNG pixels
#   expand  = [left, top, right, bottom] in design pixels (scaled by k)
#   pad     = [left, top, right, bottom] default content padding at k = 1.0
#   center  = draw_center flag
const ASSET_SPECS := {
	"panel_obsidian.png": {
		"margins": [22.0, 22.0, 22.0, 22.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [16.0, 14.0, 16.0, 14.0],
		"center": true,
	},
	"trough_obsidian.png": {
		"margins": [12.0, 12.0, 12.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [10.0, 8.0, 10.0, 8.0],
		"center": true,
	},
	"btn_primary_normal.png": {
		"margins": [36.0, 12.0, 12.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [28.0, 8.0, 18.0, 8.0],
		"center": true,
	},
	"btn_primary_hover.png": {
		"margins": [36.0, 12.0, 12.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [28.0, 8.0, 18.0, 8.0],
		"center": true,
	},
	"btn_primary_pressed.png": {
		"margins": [36.0, 12.0, 12.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [28.0, 9.0, 18.0, 7.0],
		"center": true,
	},
	"btn_primary_disabled.png": {
		"margins": [36.0, 12.0, 12.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [28.0, 8.0, 18.0, 8.0],
		"center": true,
	},
	"btn_secondary_normal.png": {
		"margins": [16.0, 12.0, 12.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [16.0, 8.0, 16.0, 8.0],
		"center": true,
	},
	"btn_secondary_hover.png": {
		"margins": [16.0, 12.0, 12.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [16.0, 8.0, 16.0, 8.0],
		"center": true,
	},
	"btn_secondary_pressed.png": {
		"margins": [16.0, 12.0, 12.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [16.0, 9.0, 16.0, 7.0],
		"center": true,
	},
	"btn_secondary_disabled.png": {
		"margins": [16.0, 12.0, 12.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [16.0, 8.0, 16.0, 8.0],
		"center": true,
	},
	"btn_cta_normal.png": {
		"margins": [36.0, 14.0, 36.0, 14.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [34.0, 10.0, 34.0, 10.0],
		"center": true,
	},
	"btn_cta_hover.png": {
		"margins": [36.0, 14.0, 36.0, 14.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [34.0, 10.0, 34.0, 10.0],
		"center": true,
	},
	"btn_cta_pressed.png": {
		"margins": [36.0, 14.0, 36.0, 14.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [34.0, 11.0, 34.0, 9.0],
		"center": true,
	},
	"btn_cta_disabled.png": {
		"margins": [36.0, 14.0, 36.0, 14.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [34.0, 10.0, 34.0, 10.0],
		"center": true,
	},
	"tab_active_normal.png": {
		"margins": [16.0, 12.0, 16.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [20.0, 8.0, 20.0, 8.0],
		"center": true,
	},
	"tab_active_hover.png": {
		"margins": [16.0, 12.0, 16.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [20.0, 8.0, 20.0, 8.0],
		"center": true,
	},
	"tab_active_pressed.png": {
		"margins": [16.0, 12.0, 16.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [20.0, 9.0, 20.0, 7.0],
		"center": true,
	},
	"tab_active_disabled.png": {
		"margins": [16.0, 12.0, 16.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [20.0, 8.0, 20.0, 8.0],
		"center": true,
	},
	"tab_inactive_normal.png": {
		"margins": [14.0, 12.0, 12.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [20.0, 8.0, 20.0, 8.0],
		"center": true,
	},
	"tab_inactive_hover.png": {
		"margins": [14.0, 12.0, 12.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [20.0, 8.0, 20.0, 8.0],
		"center": true,
	},
	"tab_inactive_pressed.png": {
		"margins": [14.0, 12.0, 12.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [20.0, 9.0, 20.0, 7.0],
		"center": true,
	},
	"tab_inactive_disabled.png": {
		"margins": [14.0, 12.0, 12.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [20.0, 8.0, 20.0, 8.0],
		"center": true,
	},
	"tooltip_plate.png": {
		"margins": [14.0, 12.0, 14.0, 12.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [12.0, 8.0, 12.0, 8.0],
		"center": true,
	},
	"modal_frame.png": {
		"margins": [26.0, 26.0, 26.0, 26.0],
		"expand": [0.0, 0.0, 0.0, 0.0],
		"pad": [22.0, 18.0, 22.0, 18.0],
		"center": true,
	},
	"focus_ring.png": {
		"margins": [12.0, 12.0, 12.0, 12.0],
		"expand": [3.0, 3.0, 3.0, 3.0],
		"pad": [0.0, 0.0, 0.0, 0.0],
		"center": false,
	},
}

const ROLE_PREFIX := {
	"primary": "btn_primary_",
	"secondary": "btn_secondary_",
	"cta": "btn_cta_",
	"tab_active": "tab_active_",
	"tab_inactive": "tab_inactive_",
}

const ROLE_VARIATION := {
	"primary": VAR_BTN_PRIMARY,
	"secondary": VAR_BTN_SECONDARY,
	"cta": VAR_BTN_CTA,
	"tab_active": VAR_TAB_ACTIVE,
	"tab_inactive": VAR_TAB_INACTIVE,
}

static var _rings := {}  # not GPU: weak references only, live styleboxes own the scaled textures

# Instance-owned cache for callers that create a screen-scoped UiF2Theme instance.
var _textures := {}


static func px(v: float, k: float) -> int:
	return UiScale.px(v, k)


static func asset_specs() -> Dictionary:
	return ASSET_SPECS


static func _imported_ok(path: String) -> bool:
	var ip := path + ".import"
	if not FileAccess.file_exists(ip):
		return false
	for line in FileAccess.get_file_as_string(ip).split("\n"):
		if line.begins_with("path=") or line.begins_with("path."):
			var q := line.substr(line.find("\"") + 1)
			q = q.substr(0, q.find("\""))
			return q != "" and FileAccess.file_exists(q)
	return false


static func load_texture(file_name: String, cache: Dictionary = {}) -> Texture2D:
	if cache.has(file_name):
		return cache[file_name]
	var path := ART_DIR + file_name
	var tex: Texture2D = null
	if _imported_ok(path) and ResourceLoader.exists(path, "Texture2D"):
		var loaded = ResourceLoader.load(path)
		if loaded is Texture2D:
			tex = loaded
	if tex == null and FileAccess.file_exists(path):
		var img := Image.load_from_file(ProjectSettings.globalize_path(path))
		if img != null and not img.is_empty():
			tex = ImageTexture.create_from_image(img)
	cache[file_name] = tex
	return tex


func texture(file_name: String) -> Texture2D:
	return load_texture(file_name, _textures)


static func make_stylebox(file_name: String, k := 1.0, pad_x := -1.0, pad_y := -1.0, cache: Dictionary = {}) -> StyleBoxTexture:
	var spec: Dictionary = ASSET_SPECS.get(file_name, {})
	var margins: Array = spec.get("margins", [12.0, 12.0, 12.0, 12.0])
	var expand: Array = spec.get("expand", [0.0, 0.0, 0.0, 0.0])
	var pad: Array = spec.get("pad", [12.0, 8.0, 12.0, 8.0])
	var sb := StyleBoxTexture.new()
	sb.texture = load_texture(file_name, cache)
	sb.draw_center = bool(spec.get("center", true))
	sb.texture_margin_left = float(margins[0])
	sb.texture_margin_top = float(margins[1])
	sb.texture_margin_right = float(margins[2])
	sb.texture_margin_bottom = float(margins[3])
	sb.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	sb.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	sb.expand_margin_left = float(px(float(expand[0]), k)) if float(expand[0]) > 0.0 else 0.0
	sb.expand_margin_top = float(px(float(expand[1]), k)) if float(expand[1]) > 0.0 else 0.0
	sb.expand_margin_right = float(px(float(expand[2]), k)) if float(expand[2]) > 0.0 else 0.0
	sb.expand_margin_bottom = float(px(float(expand[3]), k)) if float(expand[3]) > 0.0 else 0.0
	var pl := float(pad[0]) if pad_x < 0.0 else pad_x
	var pt := float(pad[1]) if pad_y < 0.0 else pad_y
	var pr := float(pad[2]) if pad_x < 0.0 else pad_x
	var pb := float(pad[3]) if pad_y < 0.0 else pad_y
	sb.content_margin_left = float(px(pl, k)) if pl > 0.0 else 0.0
	sb.content_margin_top = float(px(pt, k)) if pt > 0.0 else 0.0
	sb.content_margin_right = float(px(pr, k)) if pr > 0.0 else 0.0
	sb.content_margin_bottom = float(px(pb, k)) if pb > 0.0 else 0.0
	return sb


static func panel_box(k := 1.0, pad_x := -1.0, pad_y := -1.0, cache: Dictionary = {}) -> StyleBoxTexture:
	return make_stylebox("panel_obsidian.png", k, pad_x, pad_y, cache)


# The scroll bar's track (issue 3763 run 2): 8 px wide at k 1, rounded, existing palette colour only.
static func scroll_bar_box(color: Color, k := 1.0) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(px(4.0, k))
	sb.content_margin_left = px(4.0, k)
	sb.content_margin_right = px(4.0, k)
	sb.content_margin_top = px(6.0, k)
	sb.content_margin_bottom = px(6.0, k)
	return sb


static func trough_box(k := 1.0, pad_x := -1.0, pad_y := -1.0, cache: Dictionary = {}) -> StyleBoxTexture:
	return make_stylebox("trough_obsidian.png", k, pad_x, pad_y, cache)


static func tooltip_box(k := 1.0, pad_x := -1.0, pad_y := -1.0, cache: Dictionary = {}) -> StyleBoxTexture:
	return make_stylebox("tooltip_plate.png", k, pad_x, pad_y, cache)


static func modal_box(k := 1.0, pad_x := -1.0, pad_y := -1.0, cache: Dictionary = {}) -> StyleBoxTexture:
	return make_stylebox("modal_frame.png", k, pad_x, pad_y, cache)


static func _ring_texture(base: Texture2D, key: int) -> Texture2D:
	var held: WeakRef = _rings.get(key)
	var tex: Texture2D = held.get_ref() if held != null else null
	if tex != null:
		return tex
	var img := base.get_image()
	if img == null or img.is_empty():
		return null
	var scaled := ImageTexture.create_from_image(img)
	scaled.set_size_override(Vector2i((base.get_size() * key / 100.0).round()))
	for old in _rings.keys():
		if _rings[old].get_ref() == null:
			_rings.erase(old)
	_rings[key] = weakref(scaled)
	return scaled


static func focus_box(k := 1.0, cache: Dictionary = {}) -> StyleBoxTexture:
	var sb := make_stylebox("focus_ring.png", k, 0.0, 0.0, cache)
	var key := roundi(maxf(k, 1.0) * 100.0)
	if key == 100 or sb.texture == null:
		return sb  # Keep the original import and margins from ui_f2_theme.tres.
	var tex := _ring_texture(sb.texture, key)
	if tex != null:
		sb.texture = tex
		for side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
			sb.set_texture_margin(side, roundf(sb.get_texture_margin(side) * key / 100.0))
	return sb


static func button_boxes(role: String, k := 1.0, pad_x := -1.0, pad_y := -1.0, cache: Dictionary = {}) -> Dictionary:
	var prefix := str(ROLE_PREFIX.get(role, "btn_secondary_"))
	return {
		"normal": make_stylebox(prefix + "normal.png", k, pad_x, pad_y, cache),
		"hover": make_stylebox(prefix + "hover.png", k, pad_x, pad_y, cache),
		"pressed": make_stylebox(prefix + "pressed.png", k, pad_x, pad_y, cache),
		"focus": focus_box(k, cache),
		"disabled": make_stylebox(prefix + "disabled.png", k, pad_x, pad_y, cache),
	}


static func _apply_button_variation(
	th: Theme,
	variation: StringName,
	role: String,
	k: float,
	font: Font,
	font_px: float,
	idle_col: Color,
	active_col: Color,
	cache: Dictionary
) -> void:
	th.set_type_variation(variation, &"Button")
	var boxes := button_boxes(role, k, -1.0, -1.0, cache)
	for st in BUTTON_STATES:
		th.set_stylebox(st, variation, boxes[st])
	th.set_font("font", variation, font)
	th.set_font_size("font_size", variation, px(maxf(font_px, float(UiScale.MIN_TEXT)), k))
	th.set_color("font_color", variation, idle_col)
	th.set_color("font_focus_color", variation, active_col)
	th.set_color("font_hover_color", variation, active_col)
	th.set_color("font_pressed_color", variation, active_col)
	th.set_color("font_hover_pressed_color", variation, active_col)
	th.set_color("font_disabled_color", variation, TEXT_DISABLED)


static func build_theme(k := 1.0) -> Theme:
	var cache := {}
	var th := Theme.new()
	var body_f := GS.sheet_body()
	var med_f := GS.sheet_medium()
	var head_f := GS.sheet_name()
	var act_f := GS.action_font(k)
	var mono_f := GS.num()

	th.default_font = body_f
	th.default_font_size = px(float(UiScale.MIN_TEXT), k)

	# Base control defaults on UI-F2 obsidian chrome
	th.set_stylebox("panel", &"PanelContainer", panel_box(k, -1.0, -1.0, cache))
	var sec_boxes := button_boxes("secondary", k, -1.0, -1.0, cache)
	for st in BUTTON_STATES:
		th.set_stylebox(st, &"Button", sec_boxes[st])
	th.set_font("font", &"Button", med_f)
	th.set_font_size("font_size", &"Button", px(18.0, k))
	th.set_color("font_color", &"Button", TEXT_PRIMARY)
	th.set_color("font_focus_color", &"Button", TEXT_BRIGHT)
	th.set_color("font_hover_color", &"Button", TEXT_BRIGHT)
	th.set_color("font_pressed_color", &"Button", TEXT_BRIGHT)
	th.set_color("font_hover_pressed_color", &"Button", TEXT_BRIGHT)
	th.set_color("font_disabled_color", &"Button", TEXT_DISABLED)

	th.set_font("font", &"Label", body_f)
	th.set_font_size("font_size", &"Label", px(18.0, k))
	th.set_color("font_color", &"Label", TEXT_PRIMARY)

	th.set_font("normal_font", &"RichTextLabel", body_f)
	th.set_font("bold_font", &"RichTextLabel", med_f)
	th.set_font("mono_font", &"RichTextLabel", mono_f)
	th.set_font_size("normal_font_size", &"RichTextLabel", px(18.0, k))
	th.set_font_size("bold_font_size", &"RichTextLabel", px(18.0, k))
	th.set_font_size("mono_font_size", &"RichTextLabel", px(17.0, k))
	th.set_color("default_color", &"RichTextLabel", TEXT_PRIMARY)

	var tip_sb := tooltip_box(k, -1.0, -1.0, cache)
	th.set_stylebox("panel", &"TooltipPanel", tip_sb)
	th.set_font("font", &"TooltipLabel", body_f)
	th.set_font_size("font_size", &"TooltipLabel", px(17.0, k))
	th.set_color("font_color", &"TooltipLabel", TEXT_PRIMARY)

	var edit_sb := trough_box(k, 12.0, 8.0, cache)
	th.set_stylebox("normal", &"LineEdit", edit_sb)
	th.set_stylebox("read_only", &"LineEdit", edit_sb)
	th.set_stylebox("focus", &"LineEdit", focus_box(k, cache))
	th.set_font("font", &"LineEdit", body_f)
	th.set_font_size("font_size", &"LineEdit", px(18.0, k))
	th.set_color("font_color", &"LineEdit", TEXT_PRIMARY)
	th.set_color("font_placeholder_color", &"LineEdit", TEXT_MUTED)
	th.set_color("caret_color", &"LineEdit", EMBER)

	var sep := StyleBoxLine.new()
	sep.color = STEEL_MUTED
	sep.thickness = maxi(1, px(1.0, k))
	th.set_stylebox("separator", &"HSeparator", sep)

	# issue 3763 run 2: a dark track with real width, so a scroll column that truly overflows shows its textured thumb.
	# The empty track it replaces took 0 px and drew nothing: a clipped row read as broken UI.
	var scroll_track := scroll_bar_box(BAR_TRACK, k)
	var scroll_grab := make_stylebox("btn_secondary_normal.png", k, 3.0, 6.0, cache)
	var scroll_grab_hl := make_stylebox("btn_secondary_hover.png", k, 3.0, 6.0, cache)
	# a warm bone overbright tint so the textured thumb reads about 2.5x the track's brightness (Board, PR 3784)
	scroll_grab.modulate_color = Color(2.4, 2.2, 1.9)
	scroll_grab_hl.modulate_color = Color(2.9, 2.65, 2.3)
	th.set_stylebox("scroll", &"VScrollBar", scroll_track)
	th.set_stylebox("grabber", &"VScrollBar", scroll_grab)
	th.set_stylebox("grabber_highlight", &"VScrollBar", scroll_grab_hl)
	th.set_stylebox("grabber_pressed", &"VScrollBar", scroll_grab_hl)

	# Semantic container variations
	th.set_type_variation(VAR_PANEL, &"PanelContainer")
	th.set_stylebox("panel", VAR_PANEL, panel_box(k, -1.0, -1.0, cache))

	th.set_type_variation(VAR_TROUGH, &"PanelContainer")
	th.set_stylebox("panel", VAR_TROUGH, trough_box(k, -1.0, -1.0, cache))

	th.set_type_variation(VAR_TOOLTIP, &"PanelContainer")
	th.set_stylebox("panel", VAR_TOOLTIP, tip_sb)

	th.set_type_variation(VAR_MODAL, &"PanelContainer")
	th.set_stylebox("panel", VAR_MODAL, modal_box(k, -1.0, -1.0, cache))

	# UI-BIBLE-LOCK-1 (issue 4581): T3 E3 pill text variations. Font and size come from the theme at the
	# built k, so stat_pill and icon_chip never call add_theme_font_override or add_theme_font_size_override.
	th.set_type_variation(VAR_PILL_FIGURE, &"Label")
	th.set_font("font", VAR_PILL_FIGURE, mono_f)
	th.set_font_size("font_size", VAR_PILL_FIGURE, px(maxf(20.0, float(UiScale.MIN_TEXT)), k))
	th.set_color("font_color", VAR_PILL_FIGURE, TEXT_PRIMARY)

	th.set_type_variation(VAR_PILL_CAPTION, &"Label")
	th.set_font("font", VAR_PILL_CAPTION, body_f)
	th.set_font_size("font_size", VAR_PILL_CAPTION, px(float(UiScale.MIN_TEXT), k))
	th.set_color("font_color", VAR_PILL_CAPTION, TEXT_PRIMARY)

	# Semantic button and tab variations (all 5 states: normal, hover, pressed, focus, disabled)
	_apply_button_variation(th, VAR_BTN_PRIMARY, "primary", k, med_f, 18.0, TEXT_BRIGHT, TEXT_BRIGHT, cache)
	_apply_button_variation(th, VAR_BTN_SECONDARY, "secondary", k, med_f, 18.0, TEXT_PRIMARY, TEXT_BRIGHT, cache)
	_apply_button_variation(th, VAR_BTN_CTA, "cta", k, act_f, CTA_SIZE, TEXT_BRIGHT, TEXT_BRIGHT, cache)
	_apply_button_variation(th, VAR_TAB_ACTIVE, "tab_active", k, head_f, 20.0, TEXT_BRIGHT, TEXT_BRIGHT, cache)
	_apply_button_variation(th, VAR_TAB_INACTIVE, "tab_inactive", k, head_f, 20.0, TEXT_SECONDARY, TEXT_BRIGHT, cache)

	return th


# Convenience helpers for screens wiring onto UI-F2 in run 2+.
# Keep the signal colour local to the edge of the recessed well.
static func recess(panel: PanelContainer, k: float, x: float, y: float, accent := Color.TRANSPARENT) -> void:
	style_panel(panel, VAR_TROUGH, k, x, y)
	if accent.a > 0:
		panel.draw.connect(func():
			panel.draw_rect(Rect2(0, 0, maxi(2, px(3, k)), panel.size.y), accent))

static func style_panel(p: PanelContainer, variation: StringName = VAR_PANEL, k := 1.0, pad_x := -1.0, pad_y := -1.0) -> void:
	p.theme_type_variation = variation
	var sb: StyleBoxTexture = null
	match variation:
		VAR_TROUGH:
			sb = trough_box(k, pad_x, pad_y)
		VAR_TOOLTIP:
			sb = tooltip_box(k, pad_x, pad_y)
		VAR_MODAL:
			sb = modal_box(k, pad_x, pad_y)
		_:
			sb = panel_box(k, pad_x, pad_y)
	p.add_theme_stylebox_override("panel", sb)


static func style_button(
	b: Button,
	role := "secondary",
	k := 1.0,
	size_px := 18.0,
	sound_role := "",
	pad_x := -1.0,
	pad_y := -1.0
) -> void:
	b.theme_type_variation = ROLE_VARIATION.get(role, VAR_BTN_SECONDARY)
	var boxes := button_boxes(role, k, pad_x, pad_y)
	for st in BUTTON_STATES:
		b.add_theme_stylebox_override(st, boxes[st])
	b.focus_mode = Control.FOCUS_ALL
	GS.button_pointer(b)
	var font := GS.sheet_medium()
	var floor_size := maxf(size_px, float(UiScale.MIN_TEXT))
	if role == "cta":
		font = GS.action_font(k)
		floor_size = CTA_SIZE
	elif role == "destructive":
		b.set_meta("destructive", true)
		for state in ["normal", "hover", "pressed"]:
			boxes[state].modulate_color = Color(1.0, 0.76, 0.70)
	elif role == "tab_active" or role == "tab_inactive":
		font = GS.sheet_name()
	b.add_theme_font_override("font", font)
	b.add_theme_font_size_override("font_size", px(floor_size, k))
	var idle := TEXT_SECONDARY if role == "tab_inactive" else (TEXT_BRIGHT if role in ["primary", "cta", "tab_active"] else TEXT_PRIMARY)
	if role == "destructive": idle = GS.HULL_LOW
	b.add_theme_color_override("font_color", idle)
	b.add_theme_color_override("font_focus_color", TEXT_BRIGHT)
	b.add_theme_color_override("font_hover_color", TEXT_BRIGHT)
	b.add_theme_color_override("font_pressed_color", TEXT_BRIGHT)
	b.add_theme_color_override("font_hover_pressed_color", TEXT_BRIGHT)
	b.add_theme_color_override("font_disabled_color", TEXT_DISABLED)
	var cue_role := sound_role
	if cue_role == "":
		if role == "cta" or role == "primary":
			cue_role = "primary"
		elif role == "tab_active" or role == "tab_inactive":
			cue_role = "tab"
		else:
			cue_role = "quiet"
	load("res://ui/theme/orders_kit.gd").wire_sound(b, cue_role)
	load("res://ui/theme/orders_kit.gd").wire_feedback(b, boxes["hover"])

# WCAG 2.1 relative luminance and contrast ratio (RULEBOOK 9.4 >= 4.5:1 readability checks).
static func _srgb_channel(c: float) -> float:
	return c / 12.92 if c <= 0.03928 else pow((c + 0.055) / 1.055, 2.4)


static func relative_luminance(c: Color) -> float:
	return 0.2126 * _srgb_channel(c.r) + 0.7152 * _srgb_channel(c.g) + 0.0722 * _srgb_channel(c.b)


static func contrast_ratio(fg: Color, bg: Color) -> float:
	var la := relative_luminance(fg)
	var lb := relative_luminance(bg)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)
