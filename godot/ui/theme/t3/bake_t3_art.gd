extends SceneTree
## Bakes the Tier 3 kit's frame and order-well art (issue 3808) into godot/ui/theme/t3/*.png.
##
## This is the authoring step, not runtime code: it lights each frame once (raised bevel lit from the upper left,
## groove, recessed inset, brushed gunmetal face with grain) at 3x the design size with 4x4 supersampling, and the game
## only loads the PNGs. Re-run it after changing a profile below, then re-import:
##   godot --headless --path godot --script res://ui/theme/t3/bake_t3_art.gd
##
## Corners are 60-degree hex chamfers: the cut runs at 30 degrees off horizontal, the slant of a pointy-top hex side on
## the board, so every cut meets the vertical edge at the hex's own 120-degree corner.
##
## Materials (issue 3352 run 4): every piece bakes once per material on the same profile, so a screen with its own
## approved material (the shipyard's warm iron) keeps one corner, border and bevel grammar with every other screen.
## Gunmetal writes <name>.png; any other material writes <name>_<material>.png. Only the material colours differ.

const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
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
}

# The colours one material lights a piece with. Gunmetal is the UI-F2 palette; iron is sampled from the shipyard R6
# art Ryan approved (godot/ui/theme/shipyard_art/panel_console.png, btn_iron_normal.png). Ember stays the action colour.
const MATERIALS := {
	"gunmetal": {
		"edge": Color("#06080b"), "edge_utility": Color("#07090c"), "groove": Color("#090b0f"), "slot": Color("#050608"),
		"bevel_muted": UiF2.STEEL_MUTED, "bevel_light": UiF2.STEEL_LIGHT, "border": UiF2.STEEL_BORDER,
		"face_top": UiF2.OBSIDIAN_TOP, "face": UiF2.OBSIDIAN_BG, "rail": UiF2.OBSIDIAN_RAIL, "trough": UiF2.TROUGH_BG,
		"ember": UiF2.EMBER, "blue_grain": 1.1,
	},
	"iron": {
		"edge": Color("#070605"), "edge_utility": Color("#070605"), "groove": Color("#0b0908"), "slot": Color("#060504"),
		"bevel_muted": Color("#3a3229"), "bevel_light": Color("#8c7c66"), "border": Color("#4e4539"),
		"face_top": Color("#241f19"), "face": Color("#1a1613"), "rail": Color("#211c17"), "trough": Color("#0d0b09"),
		"ember": UiF2.EMBER, "blue_grain": 0.9,
	},
}

var _m: Dictionary = MATERIALS["gunmetal"]
var _noise_rows := PackedFloat32Array()
var _rng := RandomNumberGenerator.new()


func _initialize() -> void:
	# --material <name> bakes one material only (the default bakes all of them).
	var only := ""
	var args := OS.get_cmdline_user_args()
	var mi := args.find("--material")
	if mi >= 0 and mi + 1 < args.size():
		only = args[mi + 1]
	for mat in MATERIALS:
		if not only.is_empty() and mat != only:
			continue
		_m = MATERIALS[mat]
		for name in PIECES:
			var p: Dictionary = PIECES[name]
			var img := _bake(p, "" if mat == "gunmetal" else mat)
			var path := ProjectSettings.globalize_path(OUT_DIR + name + ("" if mat == "gunmetal" else "_" + mat) + ".png")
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
	var bg: float = _m["blue_grain"]
	return Color(c.r + brushed + fine, c.g + brushed + fine, c.b + brushed * bg + fine, c.a)


func _shade(c: Color, f: float) -> Color:
	return Color(clampf(c.r * f, 0, 1), clampf(c.g * f, 0, 1), clampf(c.b * f, 0, 1), c.a)


# Colour at a point t design px inside the edge whose outward normal is n.
func _layer(p: Dictionary, q: Vector2, t: float, n: Vector2) -> Color:
	var sz: Vector2 = p["size"]
	var lit := n.dot(LIGHT)            # +1 faces the light (a raised face), -1 faces away
	var state: String = p.get("state", "normal")
	match p["kind"]:
		"identity":
			if t < 1.0:
				return _m["edge"]
			if t < 4.5:   # raised bevel band with a crown highlight
				var crown := 1.0 - absf((t - 2.4) / 2.1)
				var base: Color = (_m["bevel_muted"] as Color).lerp(_m["bevel_light"], clampf(0.40 + 0.45 * lit, 0.0, 1.0))
				var c := base.lerp((_m["bevel_light"] as Color).lightened(0.15), clampf(crown * (0.35 + 0.4 * lit), 0.0, 0.7))
				# the identity mark: an ember hairline on the top-left chamfer's crown
				if n.x < -0.2 and n.y < -0.2 and absf(t - 2.4) < 0.7:
					c = c.lerp(_m["ember"], 0.85)
				return c
			if t < 5.6:
				return _m["groove"]
			if t < 6.5:
				return _shade(_m["border"], 0.85 + 0.25 * lit)
			var face := _face(q, sz, _m["face_top"], _m["face"], 0.018)
			if t < 11.0:   # recessed inset: the inner wall facing the light is lit, the other in shadow
				var w := 1.0 - (t - 6.5) / 4.5
				face = _shade(face, (1.0 - 0.45 * w * lit) if lit > 0.0 else (1.0 + 0.18 * w * -lit))
			return face
		"utility":
			if t < 1.0:
				return _m["edge_utility"]
			if t < 2.0:
				return _shade(_m["border"], 0.9 + 0.2 * lit)
			var face := _face(q, sz, _m["rail"], _m["face"], 0.008)
			if t < 3.0 and n.y < -0.5:
				face = face.lightened(0.07)
			return face
		"well", "key":
			var wall := 5.0 if p["kind"] == "well" else 3.0
			var face_top: Color = (_m["trough"] as Color).lightened(0.05)
			var face_bot: Color = _m["trough"]
			var lip := _shade(_m["border"], 0.95 + 0.35 * lit)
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
					face_top = (_m["trough"] as Color).darkened(0.05)
					face_bot = (_m["trough"] as Color).darkened(0.15)
				"disabled":
					lip = _shade(_m["bevel_muted"], 0.9)
					shadow = 0.25
			if p["kind"] == "key" and state != "pressed":
				ember_lip *= 0.6
			if t < 1.0:
				return lip.lerp(_m["ember"], ember_lip)
			if t < 1.8:
				return _m["slot"]
			var face := _face(q, sz, face_top, face_bot, 0.010 if state != "disabled" else 0.004)
			if t < 1.8 + wall:
				var w := 1.0 - (t - 1.8) / wall
				# the far wall (outward normal toward the light) is in shadow; the near wall catches light
				face = _shade(face, 1.0 - shadow * w * clampf(0.5 + 0.5 * lit, 0.0, 1.0)) if lit > -0.2 else face.lightened(0.10 * w * -lit)
			return face
	return Color.MAGENTA


func _bake(p: Dictionary, salt := "") -> Image:
	var sz: Vector2 = p["size"]
	var c: float = p["chamfer"]
	_rng.seed = hash(str(p) + salt)   # gunmetal keeps its original seed, so its PNGs bake unchanged
	_noise_rows.resize(int(sz.y * SCALE) + 1)
	var acc := 0.0
	for i in _noise_rows.size():
		acc = acc * 0.6 + (_rng.randf() - 0.5)
		_noise_rows[i] = acc * 0.9
	var w := int(sz.x * SCALE)
	var h := int(sz.y * SCALE)
	var img := Image.create_empty(w, h, false, Image.FORMAT_RGBA8)
	for y in h:
		for x in w:
			var r := 0.0; var g := 0.0; var b := 0.0; var a := 0.0
			for sy in SS:
				for sx in SS:
					var q := Vector2((x + (sx + 0.5) / SS) / SCALE, (y + (sy + 0.5) / SS) / SCALE)
					var sd: Array = _sdf(q, sz, c)
					if sd[0] > 0.0:
						continue
					var col := _layer(p, q, -sd[0], sd[1])
					r += col.r; g += col.g; b += col.b; a += 1.0
			var n := float(SS * SS)
			if a > 0.0:
				img.set_pixel(x, y, Color(r / a, g / a, b / a, a / n))
			else:
				img.set_pixel(x, y, Color(0, 0, 0, 0))
	return img
