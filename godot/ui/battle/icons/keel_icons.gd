extends RefCounted
## The KEEL glyphs are white vectors; the ledger supplies all state colours.
const DIR := "res://ui/battle/icons/"

const PATHS := {
	"battery": '<path d="M6 7v17l4 3M6 9h16M6 15h22M6 21h16"/><path d="M25 13v4" stroke-width="1"/>',
	"lance": '<path d="M4 9v14l19-4 5 3M4 9l19 4 5-3M5 16h19"/><path d="M3 12H1v8h2" stroke-width="1"/>',
	"torpedo": '<path d="M8 11h16l5 5-5 5H8zM8 11 3 6m5 15-4 4m16-14v10"/><path d="M9 16h7" stroke-width="1"/>',
	"flak": '<path d="M13 25l-3-10m8 10 4-13M11 27h10M4 11a13 13 0 0124 0M9 5l2 3m11-3-1 3"/>',
	"bio": '<path d="M3 23C9 23 9 9 17 9h10l-6 6 6 8c-13 0-13-7-16-6m7-3 3-1"/>',
	"gauss": '<path d="M3 12h17l8 4-8 4H3m5-11v14m5-14v14m5-14v14"/>',
	"hull": '<path d="M3 13h22l4 5-2 3H7l-4-4zM3 17h25M15 13v8"/>',
	"shield": '<path d="M16 3 27 9.5v13L16 29 5 22.5v-13zM16 3v26"/>',
	"brace": '<path d="M16 4 26 8v8c0 6-4.5 10-10 12.5C10.5 26 6 22 6 16V8z"/><path d="M16 9v14.5M10.5 14h11" stroke-width="1.8"/>',   # issue 4054 B4: the shield, as h5/brace.svg
	"focus": '<path d="M5 12V5h7m8 0h7v7m0 8v7h-7m-8 0H5v-7"/><circle cx="16" cy="16" r="2" fill="white" stroke="none"/>',
	"turn": '<path d="M13 4a12 12 0 1014 9l-2-5m-1 7-1-7 7 1"/><circle cx="16" cy="16" r="1.8" fill="white" stroke="none"/>',
	"fire_effect": '<path d="M6 6h8m4 0h8M9 11v11m7-10v15m7-16v13M6 19l3 4 3-4m1 5 3 4 3-4m1-3 3 4 3-4"/>',
	"end": '<path d="M25 6v15M4 11h16l3 2-3 2H4zM12 21l4 4 4-4M4 24h4m-4 4h8"/>',
	"command": '<path fill="white" fill-rule="evenodd" stroke="none" d="m16 1 3.3 11.7L31 16l-11.7 3.3L16 31l-3.3-11.7L1 16l11.7-3.3zM16 12a4 4 0 100 8 4 4 0 000-8z"/>',
	"move": '<path d="M16 3 27 9.5v13L16 29 5 22.5v-13zM10 16h11m-5-5 5 5-5 5"/>',
	"arc": '<path d="M6 8l20 8L6 24zM10 12v8"/>',
	"ram": '<path d="M3 9h9l10 7-10 7H3m16-15 9 8-9 8M3 16h9"/>',
	"wings": '<path d="m4 24 5-12 5 12-5-3zm9-6 5-13 5 13-5-3zm8 7 4-9 4 9-4-2z"/>',
	"role": '<path d="M16 4 28 16 16 28 4 16zM9 16h14m-7-7v14"/>',
	"repair": '<path d="M12 4h8v8h8v8h-8v8h-8v-8H4v-8h8z"/>',
	"phase": '<path d="M10 3 4 9v14l6 6m12-26 6 6v14l-6 6m-3-24-8 11h7l-5 11"/>',
	"next": '<path d="m10 6 10 10-10 10M24 6v20"/>',
	"cancel": '<path d="M7 7l18 18M25 7 7 25"/>',
	"undo": '<path d="M9 11h12a7 7 0 010 14h-8M9 11l5-5M9 11l5 5"/>',
	"collapse": '<path d="m7 12 9 9 9-9"/>',
	# Issue 4479: the reward card marks
	"flame": '<path d="M16 3c1 6 9 9 9 17a9 9 0 0 1 -18 0c0-5 4-7 4-12 3 2 5-1 5-5z"/><path d="M16 15c0 3 4 4 4 7a4 4 0 0 1 -8 0c0-3 4-4 4-7z" fill="white" stroke="none"/>',
	"bolt": '<path d="M18 3 7 18h8l-2 11 12-16h-8z"/>',
	"chain": '<path d="M6 6l9 3-5 4 9 4-5 4 11 5"/><circle cx="6" cy="6" r="2.5" fill="white" stroke="none"/><circle cx="25" cy="26" r="2.5" fill="white" stroke="none"/>',
	"blast": '<path d="M16 3l2.5 7 6.7-3.2-3.2 6.7 7 2.5-7 2.5 3.2 6.7-6.7-3.2-2.5 7-2.5-7-6.7 3.2 3.2-6.7-7-2.5 7-2.5-3.2-6.7 6.7 3.2z"/>',
	"crit": '<path d="M16 7l2.2 6.8L25 16l-6.8 2.2L16 25l-2.2-6.8L7 16l6.8-2.2z" fill="white" stroke="none"/><path d="M6 6l4 4M26 6l-4 4M6 26l4-4M26 26l-4-4"/>',
	"nova": '<circle cx="16" cy="16" r="12.5"/><path d="M16 7l1.8 4.7 4.6-2.1-2.1 4.6L25 16l-4.7 1.8 2.1 4.6-4.6-2.1L16 25l-1.8-4.7-4.6 2.1 2.1-4.6L7 16l4.7-1.8-2.1-4.6 4.6 2.1z" fill="white" stroke="none"/>',
	"formation": '<path d="M10 9l6 3.5v7L10 23l-6-3.5v-7zM22 9l6 3.5v7L22 23l-6-3.5v-7z"/><circle cx="10" cy="16" r="2" fill="white" stroke="none"/><circle cx="22" cy="16" r="2" fill="white" stroke="none"/>',
	"wall": '<path d="M16 8l6 2.5V17c0 4-3 6.5-6 8-3-1.5-6-4-6-8v-6.5zM8 7l-5 2v6c0 4 2 6 5 7.5M24 7l5 2v6c0 4-2 6-5 7.5"/>',
	"last_stand": '<path d="M9 28V4h16l-5 5.5 5 5.5H9M4 28h10"/>',
	"half_hull": '<path d="M4 13h18l6 5-6 5H4z"/><path d="M4 13h8v10H4z" fill="white"/><path d="M17 4v5m-3-2 3 3 3-3"/>',
	"range": '<path d="M3 16h24m-5-5 5 5-5 5M3 11v10M9 13v6M15 13v6"/>',
	"mark": '<path d="M10 4h12l-6 8z" fill="white" stroke="none"/><circle cx="16" cy="21" r="7"/><circle cx="16" cy="21" r="2" fill="white" stroke="none"/>',
	"storm_eye": '<circle cx="16" cy="16" r="6"/><path d="M10 16C10 8 17 4 26 4M22 16c0 8-7 12-16 12"/><circle cx="16" cy="16" r="1.8" fill="white" stroke="none"/>',
	"swarm": '<path d="M13 11l3-7 3 7-3-2zM5 18l3-7 3 7-3-2zM21 18l3-7 3 7-3-2zM13 22l3-7 3 7-3-2zM5 29l3-7 3 7-3-2zM21 29l3-7 3 7-3-2z" fill="white" stroke="none"/>',
	"pierce": '<path d="M3 16h25m-5-5 5 5-5 5M14 4c5 7 5 17 0 24"/>',
	"breach": '<path d="M3 11h11V6l11 10-11 10v-5H3zM21 3v7M21 22v7"/>',
	"scatter": '<path d="M3 16h9l13-9M12 16h14M12 16l13 9"/><circle cx="26" cy="6.4" r="2.5" fill="white" stroke="none"/><circle cx="27" cy="16" r="2.5" fill="white" stroke="none"/><circle cx="26" cy="25.6" r="2.5" fill="white" stroke="none"/>',
	"reload": '<path d="M26 13A10.5 10.5 0 0 0 7 11m0-6v6h6M6 19a10.5 10.5 0 0 0 19 2m0 6v-6h-6"/>',
	"flank": '<path d="M16 4l4 6v14l-4 4-4-4V10zM9 16H3m3-3-3 3 3 3M23 16h6m-3-3 3 3-3 3"/>',
	# Issue 4508: the relic marks. relic_flame and relic_crit are apart from the reward card's flame and crit above.
	"roll_call": '<path d="M7 6v20M13 6v20M19 6v20M25 6v20M3 21 29 11"/>',
	"shield_break": '<path d="M14 3.5 5 9.5v13l9 5.5M18 3.5l9 6v13l-9 5.5M16 3l-3 8 5 4-4 6 2 8"/>',
	"restart": '<path d="M10 8a11 11 0 1012 0M16 3v13"/>',
	"coins": '<path d="M3 10h14v5H3zM6 15h14v5H6zM3 20h14v5H3zM26 4v8m-4-4h8"/>',
	"war_banner": '<path d="M8 3v26M8 5h18l-5 6 5 6H8"/>',
	"relic_crit": '<path d="M16 3v5M16 24v5M3 16h5M24 16h5M7 7l4 4M25 7l-4 4M7 25l4-4M25 25l-4-4"/><path d="M16 12l4 4-4 4-4-4z" fill="white" stroke="none"/>',
	"still_fire": '<path d="M5 26h22M9 26l3-8h8l3 8M16 18V5M12 9l4-4 4 4"/>',
	"relic_flame": '<path d="M16 3c1 6 8 9 8 16a8 8 0 01-16 0c0-4 3-5 3-9 3 1 4 3 4 5 2-3 2-8 1-12z"/>',
	"coolant": '<path d="M13 5a10 10 0 106 18M13 10v5l3 2M24 4c3 4 4 6 4 8a4 4 0 01-8 0c0-2 1-4 4-8z"/>',
	"fleet_slot": '<path d="M4 13h13l5 4-5 4H4zM26 4v8m-4-4h8"/>',
	"reflect": '<path d="M22 3v26M3 8l15 8M18 16 5 25m0-6v6h6"/>',
	"cloak": '<path d="M5 16l8-7h10l5 7-5 7H13z" stroke-dasharray="4 3" stroke-linecap="butt"/><path d="M5 27 27 5"/>',   # square caps close the heavy gaps
	# Issue 4581 (UI-BIBLE-LOCK-1, Wave 1 PR A): the Vault and Sector Briefing marks (optically centred inside [4..28] on
	# the 32 grid, same 2.0 stroke and miter corners as the KEEL battle marks, square caps). Each reads at 18 px on the
	# E3 stat pill, drawn with the heavy stroke by keel_icons.glyph(id, true) so the shape holds without thinning to a
	# ghost at pill scale.
	# Neon R2 redraw: each glyph is designed for stroke 3.0 at heavy. Every path coordinate and every miter spike stays
	# strictly inside [4..28] on the 32 grid (verified by the craft check's bounding-box pass at 128x128 in both
	# weights). Silhouettes read distinctly at 18 px heavy: no eyes that fuse, no retail handbag, no X hex, no 4-px
	# plus that bloats into a square chunk, no Triforce.
	# Ryan R2 contact-sheet eye-check follow-up: three glyphs had heavy-stroke fusion defects that only show on the
	# rendered sheet (shop_price's two bars fused into the bottom wall, salvage_pay's three bars fused into a solid
	# yellow bucket, transit_repair's square-cap nubbed past the arrow tip) and gate_skull's twin visor slits merged
	# into a single bar at heavy. shop_price now uses a chamfered crate with one centred filled cargo latch;
	# salvage_pay uses an open bevelled ingot with a single stamped hallmark; transit_repair stops its shaft at x=22
	# so the chevron apex caps cleanly; gate_skull uses one centred vertical stem that reads the same at both weights.
	"no_fire": '<circle cx="16" cy="16" r="9"/><path d="M11 16h3M18 16h3M16 11v3M16 18v3"/><circle cx="16" cy="16" r="1.5" fill="white" stroke="none"/><path d="M9 23 23 9"/>',
	"no_move": '<path d="M14 6 L18 6 L22 14 L20 14 L20 22 L12 22 L12 14 L10 14 Z"/><path d="M8 24 L24 8"/>',
	"hunter_clock": '<circle cx="16" cy="16" r="10"/><path d="M16 8v8h6M16 6v2M16 24v2M6 16h2M24 16h2"/>',
	"shop_price": '<path d="M7 12 L10 8 L22 8 L25 12 L25 25 L7 25 Z"/><path d="M7 14 L25 14"/><rect x="13" y="18" width="6" height="3" fill="white" stroke="none"/>',
	"salvage_pay": '<path d="M6 23 L10 9 L22 9 L26 23 Z"/><rect x="13" y="14.5" width="6" height="3" fill="white" stroke="none"/>',
	"gate_skull": '<path d="M8 8 L24 8 L24 22 L22 24 L10 24 L8 22 Z"/><path d="M12 13 L16 11 L20 13"/><path d="M16 14 L16 21"/>',
	"transit_repair": '<path d="M16 8 L16 24"/><path d="M8 16 L22 16"/><path d="M20 12 L24 16 L20 20"/>',
	"credit_cost": '<circle cx="16" cy="16" r="10"/><path d="M20 12a5 5 0 0 0-8 4 5 5 0 0 0 8 4"/><path d="M14 10v12"/>',
	"bio_cost": '<ellipse cx="16" cy="17" rx="7" ry="9"/><ellipse cx="16" cy="17" rx="2.5" ry="3.5" fill="white" stroke="none"/>',
	"fleet_pill": '<path d="M11 8 L22 8 L24 11 L22 14 L11 14 Z"/><path d="M6 18 L13 18 L15 20 L13 22 L6 22 Z"/><path d="M19 18 L23 18 L25 20 L23 22 L19 22 Z"/>',
	"renown": '<path d="M16 5.15L18.93 13.12L27.41 13.44L20.74 18.69L23.05 26.86L16 22.13L8.95 26.86L11.26 18.69L4.59 13.44L13.07 13.12Z" fill="white" stroke="none"/>',
	"xp_award": '<path d="M8 6h16v4l-6 8v6h4v2H10v-2h4v-6L8 10z"/>',
	"cp_slot": '<rect x="6" y="6" width="20" height="20" rx="1"/><path d="M11 11h10v10H11z" fill="white" stroke="none"/>',
	"skull": '<path fill="white" stroke="none" fill-rule="evenodd" d="M11 4H21L27 10V18L23.5 21V28H20.4V24H17.6V28H14.4V24H11.6V28H8.5V21L5 18V10ZM9 12.5V16.5L11 18.5H14V14ZM23 12.5V16.5L21 18.5H18V14ZM16 18.5L18 22H14Z"/>',
	# Issue 4773 (Pack 2): the victory, event, map and refit marks, then the orders deck's. torp_intercept is the torpedo that flak
	# can shoot down: its hull stops short of the slash on both sides, so the two never fuse at 18 px.
	"lock": '<path d="M8 15h16v12H8z" fill="white" stroke="none"/><path d="M11 15v-4a5 5 0 0 1 10 0v4"/>',
	"check": '<path d="M7.5 16.5l6 6L24.5 10"/>',
	"exit": '<path d="M14 6H7v20h7M13 16h11M19 10l6 6-6 6"/>',
	"crate": '<path d="M16 6l9 5v10l-9 5-9-5V11zM7 11l9 5 9-5M16 16v10"/>',
	"refit": '<path d="M16 6l9 5v10l-9 5-9-5V11zM16 12v8M12 16h8"/>',
	"lost": '<path d="M7 12H20L25 16L20 20H7Z"/><path d="M10 25L22 7"/>',
	"nebula": '<path d="M10.5 22h11a4 4 0 0 0 .5-8 6.5 6.5 0 0 0-12.3-1.5A4.8 4.8 0 0 0 10.5 22z"/>',
	"reticle": '<path d="M16 8a8 8 0 1 0 0 16a8 8 0 1 0 0-16M16 5.6V12M16 20v6.4M5.6 16H12M20 16h6.4"/>',
	"crown": '<path d="M6 23V10l5.5 5L16 8l4.5 7 5.5-5v13z" fill="white" stroke="none"/>',
	"volley": '<path d="M5.6 16H26M12 16l8-8h6M12 16l8 8h6"/>',
	"rear": '<path d="M15.6 11h5.2l5 5-5 5h-5.2zM5.6 16h4M7.4 12.6l3.4 3.4-3.4 3.4"/>',
	"evade": '<path d="M5.7 20.5c4.3 0 3.6-9.5 7.6-9.5s3.3 9.5 7.6 9.5h3.1M21.5 16.5l4 4-4 4"/>',
	"torp_intercept": '<path d="M7.4 19.7L4.2 19.1L6 17.2L10.6 16.4L12 15.1L16.9 20L15.6 21.4L14.8 26L12.9 27.8L12.3 24.6ZM15.5 11.6L19.1 8L23.7 5.8L26.5 5.5L26.2 8.3L24 12.9L20.4 16.5Z" fill="white" stroke="none"/><path d="M9.2 8.8L23.2 22.8"/>',
}
# Names that draw another row, some of them mirrored
const ALIASES := {"turn_left": "turn", "turn_right": "turn", "back": "next", "expand": "collapse"}
const HEAVY_STROKE := 3.0   # on the 32 grid: 1.7 px on an 18 px corner mark, over the 1.5 px floor

static var _glyphs := {}
static var _silhouettes := {}


# Issue 1204: drop what this script's statics hold before the engine shuts down (render/static_caches.gd calls it at quit)
static func clear_static() -> void:
	_glyphs.clear()
	_silhouettes.clear()


# Issue 4297: authored H5 icons use importer="keep" so checkouts and exported .pck both rasterize raw SVG bytes at 2x.
static func _load_authored_glyph(id: String, heavy: bool) -> Texture2D:
	var authored := DIR + "h5/" + id + ".svg"
	if FileAccess.file_exists(authored):
		var img := Image.new()
		var svg := FileAccess.get_file_as_string(authored)
		if img.load_svg_from_string(_heavy_svg(svg) if heavy else svg, 2.0) == OK and not img.is_empty():
			img.generate_mipmaps()
			return ImageTexture.create_from_image(img)
	return null


# Issue 4479: true when the name has a real mark, drawn or in PATHS. glyph() gives any other name a blank texture.
static func has_glyph(id: String) -> bool:
	return PATHS.has(ALIASES.get(id, id)) or FileAccess.file_exists(DIR + "h5/" + id + ".svg")


static func _heavy_svg(svg: String) -> String:
	for m in RegEx.create_from_string('stroke-width="([0-9.]+)"').search_all(svg):
		if m.get_string(1).to_float() < HEAVY_STROKE:
			svg = svg.replace(m.get_string(), 'stroke-width="%s"' % HEAVY_STROKE)
	return svg


# heavy: thicker lines for a small corner mark, cached apart from the normal one
static func glyph(id: String, heavy := false) -> Texture2D:
	var key := id + "|heavy" if heavy else id
	if not _glyphs.has(key):
		var authored := _load_authored_glyph(id, heavy)
		if authored != null:
			_glyphs[key] = authored
			return _glyphs[key]
		var mirror := id in ["turn_left", "back"]
		var source := ALIASES.get(id, id) as String
		if not PATHS.has(source):
			push_warning("keel_icons.glyph: unknown glyph id '%s'" % id)
			var blank := Image.create(1, 1, false, Image.FORMAT_RGBA8)
			blank.fill(Color(0.0, 0.0, 0.0, 0.0))
			_glyphs[key] = ImageTexture.create_from_image(blank)
			return _glyphs[key]
		var xf := 'translate(32 0) scale(-1 1)' if mirror else ('translate(0 32) scale(1 -1)' if id == "expand" else '')
		var svg := '<svg xmlns="http://www.w3.org/2000/svg" width="128" height="128" viewBox="0 0 32 32"><g transform="%s" fill="none" stroke="white" stroke-width="2" stroke-linejoin="miter" stroke-linecap="square">%s</g></svg>' % [xf, PATHS[source]]
		var image := Image.new()
		image.load_svg_from_string(_heavy_svg(svg) if heavy else svg)
		image.generate_mipmaps()
		_glyphs[key] = ImageTexture.create_from_image(image)
	return _glyphs[key]


static func arc(code: String) -> String:
	match code.to_upper():
		"P": return "arc_port"
		"S": return "arc_stbd"
		"F": return "arc_fore"
		"A", "R": return "arc_aft"
		_: return "arc_turret"


# ShipView keeps a stem|role cache key for wings. Resolve it only at the art boundary.
static func silhouette_id(id: String) -> String:
	if not id.contains("|"):
		return id
	const HT := preload("res://render/hull_table.gd")
	return HT.template_code(id.get_slice("|", 0), "Squadron", id.get_slice("|", 1), HT.reviewed_ships())


static func silhouette(id: String) -> Texture2D:
	id = silhouette_id(id)
	if id.is_empty():
		return null
	if not _silhouettes.has(id):
		var path := DIR + "ships/" + id + ".png"
		var tex: Texture2D = load(path) if ResourceLoader.exists(path, "Texture2D") else null
		# Loose source art is available before the first editor import, as for the kit frames.
		if tex == null and FileAccess.file_exists(path):
			var image := Image.load_from_file(ProjectSettings.globalize_path(path))
			if image != null and not image.is_empty():
				tex = ImageTexture.create_from_image(image)
		_silhouettes[id] = tex
	return _silhouettes[id]


static func weapon(kind: String) -> String:
	match kind:
		"beam", "lance", "ion": return "lance"
		"torp", "missile": return "torpedo"
		"flak", "pd": return "flak"
		"bio", "gauss": return kind
		"sq": return "wings"
		_: return "battery"


static func order(id: String) -> String:
	match id:
		"brace", "focus", "ram", "role": return id
		"stance", "launch": return "wings"
		"evasive", "overburn": return "move"
		"reload": return "torpedo"
		"surge": return "surge"
		"nova", "ionpulse": return "lance"
		"frenzy": return "focus"
		"regrow", "reclaim": return "repair"
		"blink", "phase": return "phase"
		"Fire for effect": return "fire_effect"
		_: return "command"
