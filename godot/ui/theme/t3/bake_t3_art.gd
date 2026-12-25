extends SceneTree
## Bakes the Tier 3 kit's frame and order-well art (issue 3808) into godot/ui/theme/t3/*.png.
##
## This is the authoring step, not runtime code: it lights each frame once (raised bevel lit from the upper left,
## groove, recessed inset, brushed gunmetal face with grain) at 3x the design size with 4x4 supersampling, and the game
## only loads the PNGs. Re-run it after changing a profile below, then re-import:
##   godot --headless --path godot --script res://ui/theme/t3/bake_t3_art.gd [-- t3_recess,t3_hex_floor]
##
## Corners are 60-degree hex chamfers: the cut runs at 30 degrees off horizontal, the slant of a pointy-top hex side on
## the board, so every cut meets the vertical edge at the hex's own 120-degree corner.

const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const GS := preload("res://ui/theme/glass_shell.gd")   # VERD: the kit's progress meaning (T3Kit.MEANING &"progress")
const OUT_DIR := "res://ui/theme/t3/"
const SCALE := 3          # master art is 3x the design size (k up to 2.2 samples down, never up past 1.4x)
const SS := 4             # 4x4 supersamples per pixel
const SLOPE := 0.57735    # tan(30 deg): chamfer rise per unit of run
const LIGHT := Vector2(-0.6, -0.8)   # toward the light: upper left

# One profile per piece. size and chamfer are in design pixels (1080). Layers run inward from the silhouette edge.
const PIECES := {
	"t3_frame_identity": {"size": Vector2(160, 160), "chamfer": 18.0, "kind": "identity"},
	"t3_frame_utility": {"size": Vector2(64, 64), "chamfer": 7.0, "kind": "utility"},
	"t3_well_normal": {"size": Vector2(96, 48), "chamfer": 9.0, "kind": "well", "state": "normal"},
	"t3_well_hover": {"size": Vector2(96, 48), "chamfer": 9.0, "kind": "well", "state": "hover"},
	"t3_well_pressed": {"size": Vector2(96, 48), "chamfer": 9.0, "kind": "well", "state": "pressed"},
	"t3_well_disabled": {"size": Vector2(96, 48), "chamfer": 9.0, "kind": "well", "state": "disabled"},
	"t3_key_normal": {"size": Vector2(64, 40), "chamfer": 5.0, "kind": "key", "state": "normal"},
	"t3_key_hover": {"size": Vector2(64, 40), "chamfer": 5.0, "kind": "key", "state": "hover"},
	"t3_key_pressed": {"size": Vector2(64, 40), "chamfer": 5.0, "kind": "key", "state": "pressed"},
	"t3_key_disabled": {"size": Vector2(64, 40), "chamfer": 5.0, "kind": "key", "state": "disabled"},
	# Issue 3370 run 5: the ST-3 command button (Ryan Dec 13: "I like st-3's formatting of buttons"): a raised steel face
	# with a thin lit rim, a soft top light and a 2 px drop shadow; hover warms the rim, pressed sinks 1 px with an inner
	# shadow, disabled goes flat and dim. The primary carries the ST-3 "Done" ember bar on its left edge; the ember
	# button is the one filled go action (Confirm plan); the keycap is the small separate key pill ("Esc Back").
	"t3_cmd_normal": {"size": Vector2(96, 40), "chamfer": 9.0, "kind": "cmd", "state": "normal"},
	"t3_cmd_hover": {"size": Vector2(96, 40), "chamfer": 9.0, "kind": "cmd", "state": "hover"},
	"t3_cmd_pressed": {"size": Vector2(96, 40), "chamfer": 9.0, "kind": "cmd", "state": "pressed"},
	"t3_cmd_disabled": {"size": Vector2(96, 40), "chamfer": 9.0, "kind": "cmd", "state": "disabled"},
	"t3_cmd_active": {"size": Vector2(96, 40), "chamfer": 9.0, "kind": "cmd", "state": "active"},
	"t3_cmd_primary_normal": {"size": Vector2(96, 40), "chamfer": 9.0, "kind": "cmd", "state": "normal", "bar": true},
	"t3_cmd_primary_hover": {"size": Vector2(96, 40), "chamfer": 9.0, "kind": "cmd", "state": "hover", "bar": true},
	"t3_cmd_primary_pressed": {"size": Vector2(96, 40), "chamfer": 9.0, "kind": "cmd", "state": "pressed", "bar": true},
	"t3_cmd_ember_normal": {"size": Vector2(96, 40), "chamfer": 9.0, "kind": "cmd", "state": "normal", "ember": true},
	"t3_cmd_ember_hover": {"size": Vector2(96, 40), "chamfer": 9.0, "kind": "cmd", "state": "hover", "ember": true},
	"t3_cmd_ember_pressed": {"size": Vector2(96, 40), "chamfer": 9.0, "kind": "cmd", "state": "pressed", "ember": true},
	"t3_keycap": {"size": Vector2(32, 26), "chamfer": 2.5, "kind": "keycap", "state": "normal"},
	"t3_keycap_dim": {"size": Vector2(32, 26), "chamfer": 2.5, "kind": "keycap", "state": "disabled"},
	# Issue 3892 (ST-4 Settings, R585): the ST-3 settings controls. A recessed slide-switch slot with an ember (on) or steel
	# (off) knob; a recessed slider track, its ember fill (inset 2 px so the track's lip shows round it) and a machined
	# steel thumb with a centre grip groove. The slider's ticks and the value box chevron are ICONS below (thin marks,
	# no solid face).
	"t3_switch_track": {"size": Vector2(44, 22), "chamfer": 3.0, "kind": "slot", "state": "normal"},
	"t3_switch_knob_on": {"size": Vector2(18, 14), "chamfer": 2.0, "kind": "knob", "state": "on"},
	"t3_switch_knob_off": {"size": Vector2(18, 14), "chamfer": 2.0, "kind": "knob", "state": "off"},
	"t3_slider_track": {"size": Vector2(48, 12), "chamfer": 2.5, "kind": "slot", "state": "normal"},
	"t3_slider_fill": {"size": Vector2(48, 12), "chamfer": 1.5, "kind": "fill", "state": "normal", "inset": 2.0},
	"t3_slider_thumb": {"size": Vector2(12, 24), "chamfer": 2.0, "kind": "thumb", "state": "normal"},
	"t3_slider_thumb_hover": {"size": Vector2(12, 24), "chamfer": 2.0, "kind": "thumb", "state": "hover"},
	"t3_slider_thumb_disabled": {"size": Vector2(12, 24), "chamfer": 2.0, "kind": "thumb", "state": "disabled"},
	# issue 3891 (Admiral Desk AD-4): a non-button recess and the fleet well's hex floor
	"t3_recess": {"size": Vector2(120, 80), "chamfer": 12.0, "kind": "well", "state": "recess"},
	"t3_hex_floor": {"size": Vector2(24, 42), "kind": "hex_floor"},
	# issue 3891 run 2 (Neon FIX FIRST 7684262803): the level gauge (the desk's Mastery). One recessed cell per level with
	# a crisp steel rim on all four sides (brighter on the lower lip that catches the light), a dark cut and a deep floor;
	# the progress fill is VERD (progress is not an action), inset 2 px so the rim shows round it.
	"t3_gauge_slot": {"size": Vector2(32, 14), "chamfer": 2.0, "kind": "slot", "state": "gauge"},
	"t3_gauge_fill": {"size": Vector2(32, 14), "chamfer": 1.5, "kind": "fill", "state": "progress", "inset": 2.0},
	# Issue 4581 (UI-BIBLE-LOCK-1, Wave 1 PR A): the E3 stat pill. A flat tinted readout with a recessed face, a single
	# 1 px steel rim and the hex chamfer grammar at a short slope, never a bevel or a shadow. One 9-patch for every tone;
	# screens tint it by meaning through self_modulate (see t3_kit.stat_pill). The art is baked white-neutral for the face
	# and warm steel for the rim so a tint rides the whole pill cleanly.
	"t3_pill": {"size": Vector2(64, 32), "chamfer": 5.0, "kind": "pill", "state": "normal"},
}

# Thin marks with no solid face (issue 3892), baked from their strokes at the same 3x with the same supersampling.
# The tick is an engraved notch (a dark cut beside a lit edge) that reads on the ember fill and on the dark track alike;
# the chevron is the value box's thin right-pointing step mark at the utility icon weight (1.5 px), baked white so a
# screen tints it by meaning.
const ICONS := {
	"t3_slider_tick": {"size": Vector2(2, 5), "kind": "tick"},
	"t3_chevron": {"size": Vector2(10, 16), "kind": "chevron", "stroke": 1.5, "points": [Vector2(3.4, 3.0), Vector2(7.4, 8.0), Vector2(3.4, 13.0)]},
}

# The command button's steel, sampled from Ryan's liked ST-3 mock (board/1213ev/ST-3_sheet.png) and Neon's ST-4 crop, and
# for the layered pass (issue 3918) from the AD-4 Back button: face top about (63, 73, 82) to bottom (41, 49, 59), a raised
# ring about (82, 90, 99) with a crown near (110, 124, 132), a dark groove, a lit bevel line about (100, 109, 119).
const CMD := {
	"outline": Color("#0b0d11"),
	"rim_lit": Color("#5c6772"),
	"rim_dark": Color("#262c33"),
	"face_top": Color("#3c4752"),
	"face_bot": Color("#29313b"),
	"cap_top": Color("#3c4652"),
	"cap_bot": Color("#2b333c"),
	"cap_front": Color("#171b21"),
	"go_ring_lit": Color("#6c635c"),   # the ember go button's dark steel ring (the AD-4 LAUNCH)
	"go_ring_dark": Color("#2a231e"),
}
const CMD_RING := 4.6    # design px: outline plus the command button's raised bezel ring (issue 3918)
const CMD_FACE := 6.5    # design px: where the face starts (the ring, a 0.9 groove, a 1.0 lit inner bevel line)
const FRAME_RING := 7.0  # design px: outline plus the identity frame's raised ring; groove and bezel line end at 9.8
const FRAME_FACE_TOP := Color("#2f3943")   # the identity frame's slate face (sampled from the AD-4 dossier)
const FRAME_FACE_BOT := Color("#1e252c")
const SHADOW := 2.0      # design px of drop shadow under a raised command button (inside its rect, bottom margin)

var _noise_rows := PackedFloat32Array()
var _rng := RandomNumberGenerator.new()


func _initialize() -> void:
	# `-- name1,name2` bakes only those pieces (the rest keep their PNGs untouched)
	var only := PackedStringArray()
	for a in OS.get_cmdline_user_args():
		only.append_array(a.split(",", false))
	for name in PIECES:
		if not only.is_empty() and not only.has(name):
			continue
		var p: Dictionary = PIECES[name]
		var img := _bake(p)
		var path := ProjectSettings.globalize_path(OUT_DIR + name + ".png")
		var err := img.save_png(path)
		print("%s %s %dx%d" % ["wrote" if err == OK else "FAILED", path, img.get_width(), img.get_height()])
	for name in ICONS:
		var img := _bake_icon(ICONS[name])
		var path := ProjectSettings.globalize_path(OUT_DIR + name + ".png")
		var err := img.save_png(path)
		print("%s %s %dx%d" % ["wrote" if err == OK else "FAILED", path, img.get_width(), img.get_height()])
	quit(0)


# Signed distance (design px) to the chamfered rectangle: negative inside. Also returns the outward normal of the
# nearest edge, which lights the bevel.
func _sdf(q: Vector2, sz: Vector2, c: float) -> Array:
	var best := -INF
	var n := Vector2.ZERO
	var dists := [
		[-q.x, Vector2(-1, 0)], [q.x - sz.x, Vector2(1, 0)], [-q.y, Vector2(0, -1)], [q.y - sz.y, Vector2(0, 1)],
	]
	# a cut line through (c, 0) and (0, c*SLOPE)
	var tl_n := Vector2(-SLOPE, -1.0).normalized()
	dists.append([(q - Vector2(c, 0)).dot(tl_n), tl_n])
	var tr_n := Vector2(SLOPE, -1.0).normalized()
	dists.append([(q - Vector2(sz.x - c, 0)).dot(tr_n), tr_n])
	var br_n := Vector2(SLOPE, 1.0).normalized()
	dists.append([(q - Vector2(sz.x - c, sz.y)).dot(br_n), br_n])
	var bl_n := Vector2(-SLOPE, 1.0).normalized()
	dists.append([(q - Vector2(c, sz.y)).dot(bl_n), bl_n])
	for d in dists:
		if d[0] > best:
			best = d[0]
			n = d[1]
	return [best, n]


func _face(p: Vector2, sz: Vector2, top: Color, bottom: Color, grain: float) -> Color:
	var t := clampf(p.y / sz.y, 0.0, 1.0)
	var c := top.lerp(bottom, t)
	var row := int(p.y * SCALE) % _noise_rows.size()
	var brushed := _noise_rows[row] * grain
	var fine := (_rng.randf() - 0.5) * grain * 0.5
	return Color(c.r + brushed + fine, c.g + brushed + fine, c.b + brushed * 1.1 + fine, c.a)


func _shade(c: Color, f: float) -> Color:
	return Color(clampf(c.r * f, 0, 1), clampf(c.g * f, 0, 1), clampf(c.b * f, 0, 1), c.a)


# Colour at a point t design px inside the edge whose outward normal is n.
func _layer(p: Dictionary, q: Vector2, t: float, n: Vector2) -> Color:
	var sz: Vector2 = p["size"]
	var lit := n.dot(LIGHT)            # +1 faces the light (a raised face), -1 faces away
	var state: String = p.get("state", "normal")
	match p["kind"]:
		"identity":
			# Layered like the AD-4 and ST-3 mocks (issue 3918): dark outline, a raised steel ring (lit outer slope with a
			# crown hairline, flat top, inner slope falling into shadow), a groove, the lit inner bezel line, then the
			# slate face. The identity mark is an ember wedge on the ring at the top-left chamfer, running a short way
			# along the top and left edges inside the corner patch.
			if t < 1.0:
				return Color("#06080b")
			if t < FRAME_RING:
				var u := (t - 1.0) / (FRAME_RING - 1.0)
				var c := UiF2.STEEL_MUTED.lerp(UiF2.STEEL_LIGHT, clampf(0.36 + 0.46 * lit, 0.0, 1.0))
				c = _shade(c, 1.0 - 0.34 * smoothstep(0.6, 1.0, u))
				var cr := clampf(1.0 - absf(u - 0.2) / 0.2, 0.0, 1.0)
				c = c.lerp(UiF2.STEEL_LIGHT.lightened(0.25), cr * clampf(0.25 + 0.5 * lit, 0.0, 0.75))
				var wedge := _wedge(q, n)
				if wedge > 0.0 and u < 0.78:
					var hot := clampf(1.0 - absf(u - 0.3) / 0.45, 0.0, 1.0)
					c = c.lerp(UiF2.EMBER_DEEP.lerp(UiF2.EMBER_CORE, hot), wedge * 0.92)
				return c
			if t < FRAME_RING + 1.2:
				return Color("#0b1119")
			if t < FRAME_RING + 2.8:   # the lit inner bezel line
				return _shade(UiF2.STEEL_BORDER, 0.78 + 0.55 * lit)
			var face := _face(q, sz, FRAME_FACE_TOP, FRAME_FACE_BOT, 0.014)
			var fi := t - (FRAME_RING + 2.8)
			if fi < 4.0:   # the face rises out of the bezel: a soft light on its lit edges, a soft shade on the others
				var w := 1.0 - fi / 4.0
				face = face.lightened(0.07 * w * lit) if lit > 0.0 else _shade(face, 1.0 + 0.22 * w * lit)
			return face
		"utility":
			if t < 1.0:
				return Color("#07090c")
			if t < 2.0:
				return _shade(UiF2.STEEL_BORDER, 0.9 + 0.2 * lit)
			var face := _face(q, sz, UiF2.OBSIDIAN_RAIL, UiF2.OBSIDIAN_BG, 0.008)
			if t < 3.0 and n.y < -0.5:
				face = face.lightened(0.07)
			return face
		"well", "key":
			var wall := 5.0 if p["kind"] == "well" else 3.0
			var face_top := UiF2.TROUGH_BG.lightened(0.05)
			var face_bot := UiF2.TROUGH_BG
			var lip := _shade(UiF2.STEEL_BORDER, 0.95 + 0.35 * lit)
			var shadow := 0.55
			var ember_lip := 0.0
			match state:
				"hover":
					ember_lip = 0.55
					face_top = face_top.lightened(0.04)
				"pressed":
					wall += 2.0
					shadow = 0.85
					ember_lip = 1.0
					face_top = UiF2.TROUGH_BG.darkened(0.05)
					face_bot = UiF2.TROUGH_BG.darkened(0.15)
				"disabled":
					lip = _shade(UiF2.STEEL_MUTED, 0.9)
					shadow = 0.25
				"recess":     # a trough that holds read-outs, not a button: a deeper wall and a darker floor
					wall += 2.0
					shadow = 0.75
					face_top = UiF2.TROUGH_BG.lightened(0.025)
					face_bot = UiF2.TROUGH_BG.darkened(0.10)
			if p["kind"] == "key" and state != "pressed":
				ember_lip *= 0.6
			# an order well (issue 3918) stands a raised steel lip ring round its drop; a key keeps its thin lip
			var edge := 0.0
			if p["kind"] == "well":
				if t < 0.8:
					return Color("#07090c")
				if t < 2.6:
					var u := (t - 0.8) / 1.8
					var ring := UiF2.STEEL_BORDER.lerp(UiF2.STEEL_LIGHT, clampf(0.22 + 0.42 * lit, 0.0, 1.0))
					if state == "disabled":
						ring = _shade(UiF2.STEEL_MUTED, 0.95 + 0.2 * lit)
					ring = ring.lerp(ring.lightened(0.3), clampf(1.0 - absf(u - 0.3) / 0.3, 0.0, 1.0) * clampf(0.3 + 0.5 * lit, 0.0, 0.8))
					return ring.lerp(UiF2.EMBER, ember_lip * 0.9)
				edge = 1.6
				shadow += 0.1
			elif t < 1.0:
				return lip.lerp(UiF2.EMBER, ember_lip)
			if t < 1.8 + edge:
				return Color("#050608")
			var face := _face(q, sz, face_top, face_bot, 0.010 if state != "disabled" else 0.004)
			if t < 1.8 + edge + wall:
				var w := 1.0 - (t - 1.8 - edge) / wall
				# the far wall (outward normal toward the light) is in shadow; the near wall catches light
				face = _shade(face, 1.0 - shadow * w * clampf(0.5 + 0.5 * lit, 0.0, 1.0)) if lit > -0.2 else face.lightened(0.10 * w * -lit)
			return face
		"cmd":
			return _cmd_layer(p, q, t, n, lit)
		"keycap":
			return _keycap_layer(p, q, t, n, lit)
		"slot", "knob", "fill", "thumb":
			return _control_layer(p, q, t, n, lit)
		"pill":
			return _pill_layer(p, q, t, n, lit)
	return Color.MAGENTA


# Issue 4581 (UI-BIBLE-LOCK-1, Wave 1 PR A): the E3 stat pill. A recessed dark steel face with one clean 1 px steel rim,
# the hex chamfer at a short slope, no bevel and no shadow. A screen tints it by meaning with self_modulate so the rim and
# face both ride the tone (money brass, good emerald, bad crimson, warn amber, shield glacier, neutral steel). The art is
# baked near-neutral so a tint reaches the full pill with no colour cast of its own: the face is a dark gunmetal slate
# (#141920), the rim a light steel (#394654), and between them a hairline cut (#06080b) that reads at every tint.
func _pill_layer(_p: Dictionary, _q: Vector2, t: float, _n: Vector2, _lit: float) -> Color:
	if t < 1.0:
		return Color("#06080b")      # a hairline dark cut outside the rim so a tint never bleeds past
	if t < 2.0:
		return Color("#394654")      # the 1 px steel rim: keeps a crisp edge at every scale
	return Color("#141920")              # the recessed pill face: the Vault's dark steel floor


# The command button (ST-3, layered by issue 3918). q is in the shape's own space (its top at y 0), sz the shape (rect
# minus the shadow band). From the edge in: a dark outline, a raised steel bezel ring (lit outer slope with a crown
# hairline, inner slope falling into shadow), a dark groove, the face's lit inner bevel line, then the raised face with
# a soft sheen along its top. The ember go button keeps the dark steel ring round an ember face; the picked order
# (active) turns the ring to copper with a hot crown.
func _cmd_layer(p: Dictionary, q: Vector2, t: float, n: Vector2, lit: float) -> Color:
	var sz: Vector2 = _shape_size(p)
	var state: String = p.get("state", "normal")
	var ember: bool = p.get("ember", false)
	var outline: Color = CMD["outline"]
	var ring_lit: Color = CMD["rim_lit"]
	var ring_dark: Color = CMD["rim_dark"]
	var top: Color = CMD["face_top"]
	var bot: Color = CMD["face_bot"]
	var copper := 0.0     # how far the ring turns to ember copper (hover, pressed, the picked order)
	var crown := 0.30     # the ring's lit crown hairline
	var sheen := 0.10     # soft light across the face's top
	var bevel := 1.0      # the face's inner bevel line (+1 lit from the upper left, -1 pressed in)
	var grain := 0.008
	if ember:
		outline = Color("#150a04")
		ring_lit = CMD["go_ring_lit"]
		ring_dark = CMD["go_ring_dark"]
		top = Color("#ff9e52")
		bot = Color("#cc5c1a")
		sheen = 0.16
		grain = 0.006
	match state:
		"hover":
			copper = 0.0 if ember else 0.38
			crown = 0.40
			top = top.lightened(0.06)
			bot = bot.lightened(0.05)
		"pressed":
			copper = 0.0 if ember else 0.62
			var t0 := top
			top = bot.darkened(0.12)
			bot = t0.darkened(0.08)
			sheen = 0.0
			bevel = -1.0
		"active":   # the picked order: a lit ember edge, a warm ring with a hot crown, a warm face
			copper = 0.35
			crown = 0.55
			top = top.lerp(UiF2.EMBER_DEEP, 0.22)
			bot = bot.lerp(UiF2.EMBER_DEEP, 0.10)
		"disabled":
			ring_lit = UiF2.STEEL_MUTED.lightened(0.06)
			ring_dark = UiF2.STEEL_MUTED.darkened(0.35)
			top = Color("#1a1d22")
			bot = Color("#15181c")
			crown = 0.05
			sheen = 0.0
			bevel = 0.3
			grain = 0.003
	if t < 1.0:
		return outline if state != "active" else UiF2.EMBER.lerp(UiF2.EMBER_CORE, clampf(0.5 * lit, 0.0, 0.5))
	if t < CMD_RING:
		var u := (t - 1.0) / (CMD_RING - 1.0)   # 0 at the outline, 1 at the groove
		var light := clampf(0.5 + 0.6 * lit, 0.0, 1.0)
		var c := ring_dark.lerp(ring_lit, light)
		if copper > 0.0:
			c = c.lerp(UiF2.EMBER_DEEP.lerp(UiF2.EMBER, light), copper)
		c = _shade(c, 1.0 - 0.30 * smoothstep(0.55, 1.0, u))
		var cr := clampf(1.0 - absf(u - 0.22) / 0.22, 0.0, 1.0)
		var hot := UiF2.EMBER_CORE if state == "active" else c.lightened(0.28)
		return c.lerp(hot, cr * crown * clampf(0.35 + 0.65 * lit, 0.0, 1.0))
	if t < CMD_RING + 0.9:   # the groove between the ring and the face
		return Color("#0a1018") if not ember else Color("#3a1404")
	var face := _face(q, sz, top, bot, grain)
	if t < CMD_FACE:   # the face's inner bevel line
		var l := lit * bevel
		return face.lightened(0.26 * l) if l > 0.0 else _shade(face, 1.0 + 0.42 * l)
	var fi := t - CMD_FACE
	if sheen > 0.0 and fi < 3.0 and n.y < -0.5:   # the soft top light just inside the bevel
		face = face.lightened(sheen * (1.0 - fi / 3.0))
	if state == "pressed" and fi < 4.0 and n.y < -0.5:   # pressed: an inner shadow under the top bevel
		face = _shade(face, 0.62 + 0.38 * fi / 4.0)
	if state in ["normal", "hover", "active"] and not ember and fi < 1.2 and n.y > 0.5:   # the faint lower lip catch
		face = face.lightened(0.04)
	if state == "active" and fi < 4.0 and n.y < -0.5:   # an engaged order: a warm glow under the copper ring
		face = face.lerp(UiF2.EMBER, 0.18 * (1.0 - fi / 4.0))
	if p.get("bar", false):
		# the ST-3 "Done" mark: an ember bar along the face's left edge with a short glow into the face
		var bx := q.x - CMD_FACE
		if bx < 3.0:
			var bar := UiF2.EMBER_CORE.lerp(UiF2.EMBER_DEEP, clampf(q.y / sz.y, 0.0, 1.0))
			if state == "pressed":
				bar = bar.darkened(0.18)
			elif state == "hover":
				bar = bar.lightened(0.10)
			return bar.lerp(Color.WHITE, 0.18) if bx < 0.8 else bar
		if bx < 12.0:
			face = face.lerp(UiF2.EMBER, (0.20 if state == "hover" else 0.15) * exp(-(bx - 3.0) / 2.4))
	return face


# How much of the identity mark (the ember wedge, the AD-4 dossier's corner bracket) falls at q: the whole top-left
# chamfer, running along the top edge and down the left edge, ending inside the 64 x 48 corner patch so the 9-patch
# never stretches it.
func _wedge(q: Vector2, n: Vector2) -> float:
	if n.x > 0.2 or n.y > 0.2:
		return 0.0
	if n.x < -0.2 and n.y < -0.2:
		return 1.0
	if n.y < -0.9:   # the top edge
		return 1.0 - smoothstep(54.0, 60.0, q.x)
	return 1.0 - smoothstep(36.0, 44.0, q.y)   # the left edge


# The keycap: a small raised key with a lit rim and a dark front lip along its bottom (the key's front face).
func _keycap_layer(p: Dictionary, q: Vector2, t: float, n: Vector2, lit: float) -> Color:
	var sz: Vector2 = _shape_size(p)
	var dim: bool = p.get("state", "normal") == "disabled"
	var rim_lit: Color = CMD["rim_lit"].lightened(0.10) if not dim else UiF2.STEEL_MUTED
	var rim_dark: Color = CMD["rim_dark"] if not dim else UiF2.STEEL_MUTED.darkened(0.3)
	var top: Color = CMD["cap_top"] if not dim else Color("#20252b")
	var bot: Color = CMD["cap_bot"] if not dim else Color("#1b1f24")
	if t < 1.0:
		return CMD["outline"]
	if n.y > 0.5 and t < 3.6:   # the front lip: the key stands proud of the button face
		return (CMD["cap_front"] as Color).lerp(rim_dark, 0.35 if t < 1.8 else 0.0)
	if t < 2.0:
		return rim_dark.lerp(rim_lit, clampf(0.5 + 0.6 * lit, 0.0, 1.0))
	var face := _face(q, sz, top, bot, 0.006)
	if not dim and t < 3.0 and n.y < -0.5:
		face = face.lightened(0.10 * (1.0 - (t - 2.0)))
	return face


# The settings controls (issue 3892). q is in the shape's own space; t is design px inside the edge, n its outward normal.
func _control_layer(p: Dictionary, q: Vector2, t: float, n: Vector2, lit: float) -> Color:
	var sz: Vector2 = _shape_size(p) - Vector2(1, 1) * 2.0 * float(p.get("inset", 0.0))
	var state: String = p.get("state", "normal")
	var f := clampf(q.y / sz.y, 0.0, 1.0)
	match p["kind"]:
		"slot":
			if state == "gauge":
				return _gauge_slot(q, sz, t, lit)
			# a recess cut into the panel: the lower lip catches the upper-left light, the upper lip falls into shadow,
			# then a dark cut and the inner walls (the wall under the top edge in shadow, the one over the bottom lit)
			if t < 1.0:
				return _shade(UiF2.STEEL_BORDER, 0.80 - 0.45 * lit)
			if t < 1.6:
				return Color("#040507")
			var face := _face(q, sz, Color("#0a0c10"), Color("#12151a"), 0.006)
			var wall := 2.6
			if t < 1.6 + wall:
				var w := 1.0 - (t - 1.6) / wall
				face = _shade(face, 1.0 - 0.65 * w * lit) if lit > 0.0 else face.lightened(0.10 * w * -lit)
			return face
		"knob":
			# the switch knob stands in the slot: lit top edge, darker foot; ember when on, cool steel when off
			var top := UiF2.EMBER_CORE if state == "on" else UiF2.STEEL_LIGHT.darkened(0.08)
			var mid := UiF2.EMBER if state == "on" else UiF2.STEEL_LIGHT.darkened(0.30)
			var bot := UiF2.EMBER_DEEP if state == "on" else UiF2.STEEL_BORDER
			var edge := UiF2.EMBER_DEEP.darkened(0.55) if state == "on" else Color("#0b0d11")
			if t < 0.8:
				return edge
			var face := top.lerp(mid, f / 0.45) if f < 0.45 else mid.lerp(bot, (f - 0.45) / 0.55)
			if t < 1.9 and n.y < -0.5:
				face = face.lightened(0.28 * (1.0 - (t - 0.8) / 1.1))
			elif t < 1.9 and n.y > 0.5:
				face = face.darkened(0.25)
			return face
		"fill":
			# the ember fill: a hot core along its top, deep ember at the foot, a lit top edge. The progress fill (the
			# level gauge) runs the same profile in VERD.
			var core := UiF2.EMBER_CORE
			var mid := UiF2.EMBER
			var deep := UiF2.EMBER_DEEP
			if state == "progress":
				core = GS.VERD.lightened(0.38)
				mid = GS.VERD
				deep = GS.VERD.darkened(0.42)
			if t < 0.6:
				return deep.darkened(0.35)
			var face := core.lerp(mid, f / 0.4) if f < 0.4 else mid.lerp(deep, (f - 0.4) / 0.6)
			if t < 1.4 and n.y < -0.5:
				face = face.lightened(0.22)
			return face
		"thumb":
			# a machined steel thumb: dark outline, lit rim toward the light, brushed face, a centre grip groove
			var rim_lit := UiF2.STEEL_LIGHT.lightened(0.25)
			var rim_dark := UiF2.STEEL_MUTED
			var top := Color("#c3ccd4")
			var bot := Color("#6f7a85")
			var ember_rim := 0.0
			match state:
				"hover":
					top = top.lightened(0.10)
					bot = bot.lightened(0.10)
					ember_rim = 0.45
				"disabled":
					rim_lit = UiF2.STEEL_BORDER
					top = Color("#4a525c")
					bot = Color("#353b43")
			if t < 1.0:
				return Color("#0a0c0f")
			if t < 1.9:
				return rim_dark.lerp(rim_lit, clampf(0.5 + 0.6 * lit, 0.0, 1.0)).lerp(UiF2.EMBER, ember_rim)
			var face := _face(q, sz, top, bot, 0.012)
			face = face.lightened(0.06 * clampf(1.0 - q.x / sz.x * 2.0, 0.0, 1.0))   # the left flank faces the light
			var gx := q.x - sz.x * 0.5
			if q.y > 5.0 and q.y < sz.y - 5.0:
				if absf(gx + 0.25) < 0.5:
					face = face.darkened(0.45)   # the grip groove's cut
				elif gx > 0.25 and gx < 1.1:
					face = face.lightened(0.18)  # its lit far wall
			return face
	return Color.MAGENTA


# Thin marks (issue 3892): coverage from the stroke, supersampled like the shaped pieces.
func _bake_icon(p: Dictionary) -> Image:
	var sz: Vector2 = p["size"]
	var w := int(sz.x * SCALE)
	var h := int(sz.y * SCALE)
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var col := Color(0, 0, 0, 0)
			match p["kind"]:
				"tick":
					# an engraved notch: the left half a dark cut, the right half its lit edge
					col = Color(0, 0, 0, 0.50) if x < w / 2 else Color(1, 1, 1, 0.16)
				"chevron":
					var cov := 0
					var pts: Array = p["points"]
					var half: float = float(p["stroke"]) * 0.5
					for sy in SS:
						for sx in SS:
							var q := Vector2((x + (sx + 0.5) / SS) / SCALE, (y + (sy + 0.5) / SS) / SCALE)
							var d := INF
							for i in pts.size() - 1:
								d = minf(d, _seg_dist(q, pts[i], pts[i + 1]))
							if d <= half:
								cov += 1
					col = Color(1, 1, 1, float(cov) / float(SS * SS))
			img.set_pixel(x, y, col)
	return img


func _seg_dist(q: Vector2, a: Vector2, b: Vector2) -> float:
	var ab := b - a
	var t := clampf((q - a).dot(ab) / ab.length_squared(), 0.0, 1.0)
	return q.distance_to(a + ab * t)


# A raised command button keeps SHADOW design px at its bottom for the drop shadow; pressed and disabled sit flush
# (pressed drops 1 px into the space instead), and keycaps carry their depth in the front lip.
# The level gauge's cell (issue 3891 run 2): a steel rim all round, lit most on the lower and right lips (they face the
# upper-left light across the cut) and never darker than the kit's steel border on the shadowed ones, so every cell edge
# reads crisp against the dossier face; then a dark cut, a short shadowed inner wall and a deep floor.
func _gauge_slot(q: Vector2, sz: Vector2, t: float, lit: float) -> Color:
	if t < 1.2:
		return UiF2.STEEL_BORDER.lerp(UiF2.STEEL_LIGHT, clampf(0.36 - 0.42 * lit, 0.16, 0.72))
	if t < 1.8:
		return Color("#030406")
	var face := _face(q, sz, Color("#07090c"), Color("#0d1014"), 0.005)
	var wall := 2.2
	if t < 1.8 + wall:
		var w := 1.0 - (t - 1.8) / wall
		face = _shade(face, 1.0 - 0.6 * w * lit) if lit > 0.0 else face.lightened(0.08 * w * -lit)
	return face


func _shape_size(p: Dictionary) -> Vector2:
	var sz: Vector2 = p["size"]
	if p["kind"] == "cmd":
		return Vector2(sz.x, sz.y - SHADOW)
	return sz


func _shape_offset(p: Dictionary) -> float:
	if p["kind"] == "cmd" and p.get("state", "normal") == "pressed":
		return 1.0
	return 0.0


func _casts_shadow(p: Dictionary) -> bool:
	return p["kind"] == "cmd" and p.get("state", "normal") in ["normal", "hover", "active"]


func _bake(p: Dictionary) -> Image:
	if p["kind"] == "hex_floor":
		return _bake_hex_floor(p)
	var sz: Vector2 = p["size"]
	var c: float = p["chamfer"]
	_rng.seed = hash(str(p))
	_noise_rows.resize(int(sz.y * SCALE) + 1)
	var acc := 0.0
	for i in _noise_rows.size():
		acc = acc * 0.6 + (_rng.randf() - 0.5)
		_noise_rows[i] = acc * 0.9
	var w := int(sz.x * SCALE)
	var h := int(sz.y * SCALE)
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var ins := float(p.get("inset", 0.0))   # a shape drawn inside its rect (the slider fill sits in the track's lip)
	var shape := _shape_size(p) - Vector2(ins, ins) * 2.0
	var off := _shape_offset(p)
	var shadow := _casts_shadow(p)
	for y in h:
		for x in w:
			var r := 0.0; var g := 0.0; var b := 0.0; var a := 0.0; var lit_n := 0.0
			for sy in SS:
				for sx in SS:
					var q := Vector2((x + (sx + 0.5) / SS) / SCALE, (y + (sy + 0.5) / SS) / SCALE)
					q.y -= off
					q -= Vector2(ins, ins)
					var sd: Array = _sdf(q, shape, c)
					if sd[0] > 0.0:
						# outside the shape: a raised command button's soft drop shadow just under its bottom edge
						if shadow and q.y > shape.y * 0.5:
							var sd2: Array = _sdf(q - Vector2(0.0, 1.6), shape, c)
							if sd2[0] <= 0.0:
								a += 0.42
						continue
					var col := _layer(p, q, -sd[0], sd[1])
					r += col.r; g += col.g; b += col.b; a += 1.0
					lit_n += 1.0
			var n := float(SS * SS)
			if lit_n > 0.0:   # colour from the shape's own samples; shadow samples only add black coverage
				img.set_pixel(x, y, Color(r / a, g / a, b / a, a / n))
			elif a > 0.0:   # a drop shadow; under the picked order it glows ember (the AD-4 tab's underglow)
				var sc := UiF2.EMBER_DEEP if p.get("state", "") == "active" else Color(0, 0, 0)
				img.set_pixel(x, y, Color(sc.r, sc.g, sc.b, a / n))
			else:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
	return img


# The fleet well's floor (issue 3891): engraved pointy-top board hexes on a transparent ground, one repeating tile of
# size W x H (H = 3 r, W = sqrt(3) r rounded to whole design px, so the tile repeats with no seam). Each cell is the
# Voronoi cell of its centre, so a line is where the two nearest centres are equally near.
func _bake_hex_floor(p: Dictionary) -> Image:
	var sz: Vector2 = p["size"]
	var centres: Array[Vector2] = []
	for ty in range(-1, 2):
		for tx in range(-1, 2):
			var o := Vector2(tx * sz.x, ty * sz.y)
			centres.append(o + Vector2(0, 0))
			centres.append(o + Vector2(sz.x * 0.5, sz.y * 0.5))
	var w := int(sz.x * SCALE)
	var h := int(sz.y * SCALE)
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	var line := UiF2.STEEL_BORDER
	for y in h:
		for x in w:
			var acc := 0.0
			for sy in SS:
				for sx in SS:
					var q := Vector2((x + (sx + 0.5) / SS) / SCALE, (y + (sy + 0.5) / SS) / SCALE)
					var best := INF
					var c1 := Vector2.ZERO
					for c in centres:
						var d := q.distance_squared_to(c)
						if d < best:
							best = d
							c1 = c
					var edge := INF
					for c in centres:
						if c == c1:
							continue
						edge = minf(edge, (q.distance_squared_to(c) - best) / (2.0 * c.distance_to(c1)))
					if edge < 0.5:   # the engraved cut, 1 design px wide
						acc += 1.0
			img.set_pixel(x, y, Color(line.r, line.g, line.b, 0.22 * acc / float(SS * SS)))
	return img
