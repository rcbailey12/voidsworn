extends RefCounted
## Authored H8/H5 battle HUD deck & H6-B target card theme assets, 9-patch beveled frames,
## tactical icons, and real-silhouette paper-doll compositor (R570, issues 3350 & 3370).
## Issue 4302 (Ryan's pick 1A): the battle HUD is the same gunmetal console as the Shipyard, the Map and the modals. Its
## panels are the Tier 3 kit's utility frame and recessed key (console_box, recess_box), and the authored parts drawn on
## them (rows, pips, plates) have their warm iron inks turned to the kit's steel as they load (gunmetal).

const GS := preload("res://ui/theme/glass_shell.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")

const THEME_DIR := "res://ui/theme/h5/"
const ICON_DIR := "res://ui/battle/icons/h5/"

# The console's own surfaces, for words and plates drawn on it: the lit top of the kit's utility face (the brightest ground
# a word sits on, so contrast is measured against the worst case) and the floor of its recessed key.
const DECK_BASE := Color("#1f232b")
const WELL_BASE := Color("#101318")
# The section damage palette: ivory plate, scorched amber, breach red.
const SEC_INTACT := Color("#e8e1d3")
const SEC_DAMAGED := Color("#d89448")
const SEC_DAMAGED_BG := Color("#6a4a27")
const SEC_BROKEN_EDGE := Color("#a83e33")
const SEC_INK := Color("#0f1216")
const LOS_BG := Color("#46231e")

static var _tex := {}
static var _boxes := {}
static var _brackets := {}  # Normal and firing at the current scale only.
static var _brackets_k := 0.0
static var _dolls := {}
static var _hatch_img: Image = null


static func clear_static() -> void:
	_tex.clear()
	_boxes.clear()
	_brackets.clear()
	_brackets_k = 0.0
	_dolls.clear()
	_hatch_img = null


static func theme_tex(name: String, svg_scale := 2.0, mipmaps := true) -> Texture2D:
	return _load_svg(THEME_DIR + name + ".svg", svg_scale, mipmaps)


static func icon_tex(name: String, svg_scale := 2.0) -> Texture2D:
	return _load_svg(ICON_DIR + name + ".svg", svg_scale)


static func arc_icon(arc: String) -> Texture2D:
	match arc.to_upper():
		"P":
			return icon_tex("arc_port")
		"S":
			return icon_tex("arc_stbd")
		"F":
			return icon_tex("arc_fore")
		"A", "R":
			return icon_tex("arc_aft")
		_:
			return icon_tex("arc_turret")


# 9-patch frames load with mipmaps off: a stretched frame samples a smaller mip and its thin bevel edges wash out.
# Issue 4297: all H5 HUD SVGs use importer="keep", so both checkouts and exported .pck rasterize raw SVG bytes at svg_scale.
# Issue 4302: the theme parts pass through gunmetal() on the way, so the art files stay as authored.
static func _load_svg(path: String, svg_scale := 2.0, mipmaps := true) -> Texture2D:
	var key := "%s@%.1f%s" % [path, svg_scale, "" if mipmaps else ":nomip"]
	if not _tex.has(key):
		_tex[key] = _raster_svg(path, svg_scale, mipmaps)
	return _tex[key]


static func _raster_svg(path: String, svg_scale: float, mipmaps: bool) -> Texture2D:
	var tex: Texture2D = null
	if FileAccess.file_exists(path):
		var im := Image.new()
		var svg := FileAccess.get_file_as_string(path)
		if path.begins_with(THEME_DIR):
			svg = gunmetal(svg)
		if im.load_svg_from_string(svg, svg_scale) == OK and not im.is_empty():
			if mipmaps:
				im.generate_mipmaps()
			tex = ImageTexture.create_from_image(im)
	return tex


# Turns every warm iron ink in an SVG's text to the kit's steel and leaves the inks that carry a meaning: ivory (too light),
# ember, scorched amber and breach red (too strong a colour) and Glacier (cool already).
static func gunmetal(svg: String) -> String:
	var out := svg
	var done := {}
	for hit in RegEx.create_from_string("#[0-9a-fA-F]{6}\\b").search_all(svg):
		var ink := hit.get_string()
		if done.has(ink):
			continue
		done[ink] = true
		var c := Color(ink)
		if c.v > 0.54 or c.s > 0.36 or c.s < 0.02 or c.h > 0.2:
			continue
		out = out.replace(ink, "#" + Color.from_hsv(0.595, lerpf(0.36, 0.17, c.v / 0.54), minf(c.v * 1.16, 1.0)).to_html(false))
	return out


## The console panel every battle HUD block sits on, at UI scale k: the utility frame the other screens use.
static func console_box(k: float) -> StyleBoxTexture:
	return T3.shared_box("t3_frame_utility", k)


## A well cut into that panel (the ship frame, a prompt).
static func recess_box(k: float) -> StyleBoxTexture:
	return T3.shared_box("t3_key_normal", k)


## Godot 4.7 visual-only panel arrival (issue 4338): zero layout or hitbox shift, disabled under Reduce Motion.
static func panel_arrive(node: Control, k := 1.0, rm = null, with_scan := false) -> Tween:
	return T3.enter_offset(node, k, rm, with_scan)


## Godot 4.7 visual-only hover poise and press detent on HUD buttons (issue 4338): disabled under Reduce Motion.
static func wire_button_offset(b: BaseButton, k := 1.0) -> BaseButton:
	return T3.wire_hover_offset(b, k)


static func _box(name: String, margin := 8.0, pad_x := 0.0, pad_y := 0.0, svg_scale := 2.0, draw_center := true) -> StyleBoxTexture:
	var key := "%s:%.1f:%.1f:%.1f:%.1f:%d" % [name, margin, pad_x, pad_y, svg_scale, 1 if draw_center else 0]
	if _boxes.has(key):
		return _boxes[key]
	var sb := StyleBoxTexture.new()
	sb.texture = theme_tex(name, svg_scale, false)
	sb.draw_center = draw_center
	sb.texture_margin_left = margin
	sb.texture_margin_right = margin
	sb.texture_margin_top = margin
	sb.texture_margin_bottom = margin
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	sb.axis_stretch_horizontal = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	sb.axis_stretch_vertical = StyleBoxTexture.AXIS_STRETCH_MODE_STRETCH
	_boxes[key] = sb
	return sb


static func deck_box() -> StyleBoxTexture:
	return _box("deck_frame", 12.0)


static func card_box(pad_x := 0.0, pad_y := 0.0) -> StyleBoxTexture:
	return _box("card_frame", 14.0, pad_x, pad_y)


static func btn_box(state := "normal") -> StyleBoxTexture:
	match state:
		"hover":
			return _box("btn_raised_hover", 10.0)
		"pressed":
			return _box("btn_raised_pressed", 10.0)
		"active":
			return _box("btn_raised_active", 10.0)
		"disabled":
			return _box("btn_raised_disabled", 10.0)
		_:
			return _box("btn_raised", 10.0)


static func ember_box(state := "normal") -> StyleBoxTexture:
	match state:
		"hover":
			return _box("btn_ember_hover", 10.0)
		"pressed":
			return _box("btn_ember_pressed", 10.0)
		_:
			return _box("btn_ember", 10.0)


static func fleet_slot_box(active: bool) -> StyleBoxTexture:
	return _box("fleet_slot_active" if active else "fleet_slot", 10.0)


static func target_brackets_box(firing := false, k := 1.0) -> StyleBoxTexture:
	# Window drags need finer steps than the general SVG cache's tenths.
	var kq := maxf(1.0, snappedf(k, 0.01))
	if kq != _brackets_k:
		_brackets.clear()
		_brackets_k = kq
	if not _brackets.has(firing):
		var stem := "target_brackets_fire" if firing else "target_brackets"
		var sb := StyleBoxTexture.new()
		sb.texture = _raster_svg(THEME_DIR + stem + ".svg", kq, false)
		sb.draw_center = false
		sb.set_texture_margin_all(roundf(15.0 * kq))
		sb.set_content_margin_all(0.0)
		_brackets[firing] = sb
	return _brackets[firing]


static func shield_bar_track_box() -> StyleBoxTexture:
	return _box("shield_bar_track", 4.0)


static func shield_bar_fill_box() -> StyleBoxTexture:
	return _box("shield_bar_fill", 4.0)


static func section_plate_box() -> StyleBoxTexture:
	return _box("section_plate", 4.0)


static func _load_hatch_image() -> Image:
	var p := THEME_DIR + "breach_hatch.svg"
	if FileAccess.file_exists(p):
		var im := Image.new()
		if im.load_svg_from_string(FileAccess.get_file_as_string(p), 1.0) == OK and not im.is_empty():
			im.convert(Image.FORMAT_RGBA8)
			return im
	var fallback := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	fallback.fill(Color("#260e0d"))
	return fallback


static func _hatch() -> Image:
	if _hatch_img == null:
		_hatch_img = _load_hatch_image()
	return _hatch_img


static func _source_silhouette_image(code: String) -> Image:
	if code.is_empty():
		return null
	var path := Icons.DIR + "ships_top/" + code + ".png"
	var im: Image
	if ResourceLoader.exists(path, "Texture2D"):
		var texture := load(path) as Texture2D
		if texture != null:
			im = texture.get_image()
			if im != null:
				im = im.duplicate()
	elif FileAccess.file_exists(path):
		im = Image.new()
		if im.load_png_from_buffer(FileAccess.get_file_as_bytes(path)) != OK:
			return null
	if im == null or im.is_empty():
		return null
	if im.is_compressed() and im.decompress() != OK:
		return null
	im.convert(Image.FORMAT_RGBA8)
	return im


## Builds cached silhouette-accurate textures for a ship paper-doll (zero circles or shield halos):
## - zones: {"prow", "mid", "eng"} white masks clipped to the ship's own silhouette
## - broken: {"prow", "mid", "eng"} authored breach-hatch fill with crimson edge
## - aspect: width / height of the padded image
static func paper_doll(code: String) -> Dictionary:
	var key := Icons.silhouette_id(code)
	if _dolls.has(key):
		return _dolls[key]
	var src := _source_silhouette_image(key)
	if src == null:
		return {}
	# Normalize silhouette resolution to ~220 px wide so outline dilation is uniform across all hulls.
	var target_w := 220
	var target_h := maxi(36, roundi(float(src.get_height()) * target_w / maxf(1.0, float(src.get_width()))))
	src.resize(target_w, target_h, Image.INTERPOLATE_LANCZOS)
	# Source silhouettes face right; flip once so player cards, floating plates and target cards all read PROW | MID | ENG.
	src.flip_x()
	var pad := 14
	var w := target_w + pad * 2
	var h := target_h + pad * 2
	var mask := PackedByteArray()
	mask.resize(w * h)
	var base_img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for y in target_h:
		for x in target_w:
			var a := src.get_pixel(x, y).a
			if a > 0.12:
				var px_x := x + pad
				var px_y := y + pad
				mask[px_y * w + px_x] = int(clampf(a * 255.0, 0.0, 255.0))
				base_img.set_pixel(px_x, px_y, Color(1.0, 1.0, 1.0, a))

	# Section X splits inside the hull bounds [pad, pad + target_w]: PROW left, MID center, ENG right.
	var cut1 := pad + int(round(target_w * 0.34))
	var cut2 := pad + int(round(target_w * 0.66))
	var seam := 2
	var zone_imgs := {
		"eng": Image.create(w, h, false, Image.FORMAT_RGBA8),
		"mid": Image.create(w, h, false, Image.FORMAT_RGBA8),
		"prow": Image.create(w, h, false, Image.FORMAT_RGBA8),
	}
	var broken_imgs := {
		"eng": Image.create(w, h, false, Image.FORMAT_RGBA8),
		"mid": Image.create(w, h, false, Image.FORMAT_RGBA8),
		"prow": Image.create(w, h, false, Image.FORMAT_RGBA8),
	}
	var hatch := _hatch()
	var hw := hatch.get_width()
	var hh := hatch.get_height()
	var zone_x0 := {"eng": pad + target_w, "mid": pad + target_w, "prow": pad + target_w}
	var zone_x1 := {"eng": pad, "mid": pad, "prow": pad}
	var zone_y0 := {"eng": pad + target_h, "mid": pad + target_h, "prow": pad + target_h}
	var zone_y1 := {"eng": pad, "mid": pad, "prow": pad}
	var zone_col_h := {"eng": PackedInt32Array(), "mid": PackedInt32Array(), "prow": PackedInt32Array()}
	for zk in ["eng", "mid", "prow"]:
		var arr: PackedInt32Array = zone_col_h[zk]
		arr.resize(w)
		zone_col_h[zk] = arr
	for y in range(pad, pad + target_h):
		for x in range(pad, pad + target_w):
			var ma := float(mask[y * w + x]) / 255.0
			if ma <= 0.0:
				continue
			# Leave a crisp bulkhead seam between hull zones.
			if abs(x - cut1) < seam or abs(x - cut2) < seam:
				continue
			var zk := "prow" if x < cut1 else ("mid" if x < cut2 else "eng")
			if x < int(zone_x0[zk]):
				zone_x0[zk] = x
			if x > int(zone_x1[zk]):
				zone_x1[zk] = x
			if y < int(zone_y0[zk]):
				zone_y0[zk] = y
			if y > int(zone_y1[zk]):
				zone_y1[zk] = y
			if ma > 0.5:
				var col_arr: PackedInt32Array = zone_col_h[zk]
				col_arr[x] += 1
				zone_col_h[zk] = col_arr
			(zone_imgs[zk] as Image).set_pixel(x, y, Color(1.0, 1.0, 1.0, ma))
			var edge := false
			for ox: int in [-2, 0, 2]:
				for oy: int in [-2, 0, 2]:
					if ox == 0 and oy == 0:
						continue
					var nx: int = x + ox
					var ny: int = y + oy
					if nx < 0 or ny < 0 or nx >= w or ny >= h or mask[ny * w + nx] < 64:
						edge = true
						break
				if edge:
					break
			var bc := SEC_BROKEN_EDGE if edge else hatch.get_pixel(x % hw, y % hh)
			(broken_imgs[zk] as Image).set_pixel(x, y, Color(bc.r, bc.g, bc.b, ma))

	var zone_rects := {}
	var zone_centers := {}
	var zone_solid := {}
	for zk in ["eng", "mid", "prow"]:
		var zx0 := int(zone_x0[zk])
		var zx1 := int(zone_x1[zk])
		var zy0 := int(zone_y0[zk])
		var zy1 := int(zone_y1[zk])
		if zx1 <= zx0 or zy1 <= zy0:
			var idx := 0 if zk == "prow" else (1 if zk == "mid" else 2)
			zx0 = pad + int(round(target_w * (idx / 3.0)))
			zx1 = pad + int(round(target_w * ((idx + 1) / 3.0)))
			zy0 = pad
			zy1 = pad + target_h
		zone_rects[zk] = Rect2(
			float(zx0) / float(w),
			float(zy0) / float(h),
			float(maxi(1, zx1 - zx0 + 1)) / float(w),
			float(maxi(1, zy1 - zy0 + 1)) / float(h))
		var col_arr: PackedInt32Array = zone_col_h[zk]
		var wsum := 0.0
		var xsum := 0.0
		var max_h := 0
		for x in range(zx0, zx1 + 1):
			var ch := int(col_arr[x])
			if ch > max_h:
				max_h = ch
			if ch > 0:
				var wt := float(ch * ch)
				wsum += wt
				xsum += float(x) * wt
		var cx_px := (xsum / wsum) if wsum > 0.0 else (float(zx0 + zx1) * 0.5)
		var cy_px := float(zy0 + zy1) * 0.5
		zone_centers[zk] = Vector2(cx_px / float(w), cy_px / float(h))
		# Measure hull mask coverage in the central label band around (cx_px, cy_px).
		var box_rx := maxi(10, int(round((zx1 - zx0) * 0.28)))
		var box_ry := maxi(8, int(round(float(target_h) * 0.18)))
		var covered := 0
		var total := 0
		for py in range(maxi(0, int(round(cy_px)) - box_ry), mini(h, int(round(cy_px)) + box_ry + 1)):
			for px_i in range(maxi(zx0, int(round(cx_px)) - box_rx), mini(zx1 + 1, int(round(cx_px)) + box_rx + 1)):
				total += 1
				if mask[py * w + px_i] >= 180:
					covered += 1
		zone_solid[zk] = total > 0 and (float(covered) / float(total)) >= 0.88 and max_h >= maxi(22, int(round(target_h * 0.42)))

	var zones := {}
	var broken := {}
	for zk in ["eng", "mid", "prow"]:
		var zi: Image = zone_imgs[zk]
		zi.generate_mipmaps()
		zones[zk] = ImageTexture.create_from_image(zi)
		var bi: Image = broken_imgs[zk]
		bi.generate_mipmaps()
		broken[zk] = ImageTexture.create_from_image(bi)
	base_img.generate_mipmaps()
	var result := {
		"base": ImageTexture.create_from_image(base_img),
		"zones": zones,
		"broken": broken,
		"aspect": float(w) / maxf(1.0, float(h)),
		"cut1_frac": float(cut1) / float(w),
		"cut2_frac": float(cut2) / float(w),
		"pad_frac": float(pad) / float(w),
		"hull_frac": Rect2(float(pad) / float(w), float(pad) / float(h), float(target_w) / float(w), float(target_h) / float(h)),
		"zone_rects": zone_rects,
		"zone_centers": zone_centers,
		"zone_solid": zone_solid,
	}
	_dolls[key] = result
	return result
