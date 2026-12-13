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
	# issue 3891 (Admiral Desk AD-4): the picked tab or tile, a non-button recess, and the fleet well's hex floor
	"t3_well_selected": {"size": Vector2(96, 48), "chamfer": 9.0, "kind": "well", "state": "selected"},
	"t3_recess": {"size": Vector2(120, 80), "chamfer": 12.0, "kind": "well", "state": "recess"},
	"t3_hex_floor": {"size": Vector2(24, 42), "kind": "hex_floor"},
}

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
			if t < 1.0:
				return Color("#06080b")
			if t < 4.5:   # raised bevel band with a crown highlight
				var crown := 1.0 - absf((t - 2.4) / 2.1)
				var base := UiF2.STEEL_MUTED.lerp(UiF2.STEEL_LIGHT, clampf(0.40 + 0.45 * lit, 0.0, 1.0))
				var c := base.lerp(UiF2.STEEL_LIGHT.lightened(0.15), clampf(crown * (0.35 + 0.4 * lit), 0.0, 0.7))
				# the identity mark: an ember hairline on the top-left chamfer's crown
				if n.x < -0.2 and n.y < -0.2 and absf(t - 2.4) < 0.7:
					c = c.lerp(UiF2.EMBER, 0.85)
				return c
			if t < 5.6:
				return Color("#090b0f")
			if t < 6.5:
				return _shade(UiF2.STEEL_BORDER, 0.85 + 0.25 * lit)
			var face := _face(q, sz, UiF2.OBSIDIAN_TOP, UiF2.OBSIDIAN_BG, 0.018)
			if t < 11.0:   # recessed inset: the inner wall facing the light is lit, the other in shadow
				var w := 1.0 - (t - 6.5) / 4.5
				face = _shade(face, (1.0 - 0.45 * w * lit) if lit > 0.0 else (1.0 + 0.18 * w * -lit))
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
			var lip_w := 1.0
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
				"selected":   # picked, not pressed: normal depth under a 2 px ember rim with a hot crown
					ember_lip = 1.0
					lip_w = 2.2
					face_top = face_top.lightened(0.03)
				"recess":     # a trough that holds read-outs, not a button: a deeper wall and a darker floor
					wall += 2.0
					shadow = 0.75
					face_top = UiF2.TROUGH_BG.lightened(0.025)
					face_bot = UiF2.TROUGH_BG.darkened(0.10)
			if p["kind"] == "key" and state != "pressed":
				ember_lip *= 0.6
			if t < lip_w:
				var rim := lip.lerp(UiF2.EMBER, ember_lip)
				if lip_w > 1.0:   # the crown of a wide rim runs hot
					rim = rim.lerp(UiF2.EMBER_CORE, 0.45 * (1.0 - absf(t - lip_w * 0.5) / (lip_w * 0.5)))
				return rim
			var gap0 := lip_w + 0.8
			if t < gap0:
				return Color("#050608")
			var face := _face(q, sz, face_top, face_bot, 0.010 if state != "disabled" else 0.004)
			if t < gap0 + wall:
				var w := 1.0 - (t - gap0) / wall
				# the far wall (outward normal toward the light) is in shadow; the near wall catches light
				face = _shade(face, 1.0 - shadow * w * clampf(0.5 + 0.5 * lit, 0.0, 1.0)) if lit > -0.2 else face.lightened(0.10 * w * -lit)
			return face
	return Color.MAGENTA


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
