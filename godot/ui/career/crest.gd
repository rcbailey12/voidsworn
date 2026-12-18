extends Control
# A faction crest or a medal. Any screen can use it:
#   var c = load("res://ui/career/crest.gd").new(); c.fac = "glasswrights"; c.custom_minimum_size = Vector2(64, 64)
# Faction mode (fac set): draws the shared faction logo, Portraits.faction_crest(fac), the same six SVGs the Admiral Desk,
# battle HUD, load screen and shipyard show (Ryan's locked set, issue 3939). dim = true mutes it (not earned yet).
# Medal mode: set glyph (one character) and col instead of fac; drawn as a ringed medal. dim = true draws it greyed.

const Portraits := preload("res://portraits/portraits.gd")
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: crest files keep the old faction ids (stems)
const DIM_TINT := Color(0.55, 0.56, 0.58, 0.55)

var fac := ""
var glyph := ""
var col := Color("#d0a64b")
var dim := false
var font: Font = null


func _ready() -> void:
	if custom_minimum_size == Vector2.ZERO:
		custom_minimum_size = Vector2(56, 56)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	# the logos are 512 px art drawn small: sample their mipmaps so fine silver lines stay clean at tab size
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS


static func logo(f: String) -> Texture2D:
	var t: Texture2D = Portraits.faction_crest(f)
	if t != null:
		return t
	var p := "res://portraits/crests/faction_%s.svg" % FactionIds.stem(f)
	if ResourceLoader.exists(p):
		var r = load(p)
		if r is Texture2D:
			return r
	return null


func _c() -> Color:
	return Color(0.42, 0.40, 0.36, 0.55) if dim else col


func _draw() -> void:
	var s := minf(size.x, size.y)
	if s < 8.0:
		return
	var o := (size - Vector2(s, s)) * 0.5
	var c := o + Vector2(s, s) * 0.5
	if fac != "":
		var t := logo(fac)
		if t != null:
			var half := s * 0.48
			draw_texture_rect(t, Rect2(c - Vector2(half, half), Vector2(half, half) * 2.0), false, DIM_TINT if dim else Color.WHITE)
			return
	var r := s * 0.46
	var k := _c()
	var w := maxf(1.5, s * 0.035)
	draw_circle(c, r, Color(0.06, 0.08, 0.12, 0.92))
	draw_arc(c, r, 0, TAU, 64, k, w, true)
	draw_arc(c, r * 0.86, 0, TAU, 64, Color(k, 0.35), maxf(1.0, w * 0.5), true)
	_glyph(c, s, k)


func _glyph(c: Vector2, s: float, k: Color) -> void:
	if glyph == "":
		return
	var f: Font = font if font != null else ThemeDB.fallback_font
	var fs := int(s * 0.42)
	var ts := f.get_string_size(glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
	draw_string(f, c + Vector2(-ts.x * 0.5, ts.y * 0.32), glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, k)
