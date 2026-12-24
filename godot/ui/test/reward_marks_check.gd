extends SceneTree
## Issue 4479 (Refs 4366): the 41 reward card marks. Every name has a real mark, each one draws at 18, 34 and 48 px in both
## weights, no two look alike, the heavy weight keeps an 18 px corner mark over the 1.5 px line floor, and a name with no
## mark is refused by has_glyph() and warned about by glyph().
## Run: godot --headless --path godot --script res://ui/test/reward_marks_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")

const OLD := ["battery", "lance", "torpedo", "flak", "bio", "hull", "shield", "focus", "turn", "fire_effect", "move", "ram",
	"wings", "repair", "arc_aft", "arc_fore", "brace", "hull_mark", "shield_mark", "stat_armor", "stat_evasion", "surge"]
const NEW := ["flame", "bolt", "chain", "blast", "crit", "nova", "formation", "wall", "last_stand", "half_hull", "range",
	"mark", "storm_eye", "swarm", "pierce", "breach", "scatter", "reload", "flank"]
const SOLID := ["shield_mark", "swarm"]   # filled shapes with no line to thicken
const SIZES := [18, 34, 48]
const MIN_INK := 0.04    # mean alpha: the lightest of the 41 is 0.09, and the one-line "expand" chevron is lighter
const MAX_INK := 0.70    # the fullest is 0.51
const MIN_APART := 0.03  # mean alpha difference at 34 px: the closest real pair is 0.07

var fails := 0


class Warnings extends Logger:
	var _lock := Mutex.new()
	var _seen := PackedStringArray()

	func _log_error(_function: String, _file: String, _line: int, code: String, rationale: String, _editor_notify: bool,
			error_type: int, _script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_WARNING:
			_lock.lock()
			_seen.append(rationale if rationale != "" else code)
			_lock.unlock()

	func naming(id: String) -> int:
		_lock.lock()
		var n := 0
		for line in _seen:
			n += int(line.contains("'%s'" % id))
		_lock.unlock()
		return n


func _initialize() -> void:
	GUARD.arm(self, "reward_marks_check")
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + what)
	if not ok:
		fails += 1


# Headless get_image() returns the cached image itself, so work on a copy.
static func _at(tex: Texture2D, px: int) -> Image:
	var img: Image = tex.get_image().duplicate()
	img.clear_mipmaps()
	img.resize(px, px, Image.INTERPOLATE_LANCZOS)
	return img


static func _ink(img: Image) -> float:
	var total := 0.0
	for y in img.get_height():
		for x in img.get_width():
			total += img.get_pixel(x, y).a
	return total / float(img.get_width() * img.get_height())


static func _apart(a: Image, b: Image) -> float:
	var total := 0.0
	for y in a.get_height():
		for x in a.get_width():
			total += absf(a.get_pixel(x, y).a - b.get_pixel(x, y).a)
	return total / float(a.get_width() * a.get_height())


# "" when the texture draws as a white mark at this size, else what is wrong with it.
static func _problem(tex: Texture2D, px: int) -> String:
	if tex == null or tex.get_width() < 48 or tex.get_height() < 48:
		return "no real texture"
	var ink := _ink(_at(tex, px))
	if ink < MIN_INK or ink > MAX_INK:
		return "ink %.3f" % ink
	# Colour is read before the resize, which blends the edges with clear black.
	var full := tex.get_image()
	for y in full.get_height():
		for x in full.get_width():
			var c := full.get_pixel(x, y)
			if c.a > 0.5 and minf(c.r, minf(c.g, c.b)) < 0.9:
				return "not white"
	return ""


# Mean line thickness on an 18 px mark where one column of the texture crosses only `lines` level lines.
static func _line_px(tex: Texture2D, grid_x: float, lines: int) -> float:
	var img := tex.get_image()
	var x := int(grid_x / 32.0 * img.get_width())
	var total := 0.0
	for y in img.get_height():
		total += img.get_pixel(x, y).a
	return total / img.get_height() * 18.0 / lines


static func _svg_of(id: String) -> String:
	var drawn := Icons.DIR + "h5/" + id + ".svg"
	return FileAccess.get_file_as_string(drawn) if FileAccess.file_exists(drawn) else 'stroke-width="2"' + str(Icons.PATHS.get(id, ""))


static func _texture(color: Color) -> Texture2D:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill_rect(Rect2i(16, 16, 32, 32), color)
	return ImageTexture.create_from_image(img)


func _run() -> void:
	var warnings := Warnings.new()
	OS.add_logger(warnings)
	var keys := OLD + NEW

	# 1. Names.
	var nameless := keys.filter(func(k: String) -> bool: return not Icons.has_glyph(k))
	check(keys.size() == 41 and nameless.is_empty(), "has_glyph() is true for all 41 marks (missing: %s)" % [nameless])
	check(NEW.all(func(k: String) -> bool: return Icons.PATHS.has(k)), "The 19 new marks are PATHS rows, not SVG files")
	var other := ["turn_left", "turn_right", "back", "expand", "deck_collapse"]
	for id in ["brace", "focus", "ram", "role", "stance", "evasive", "reload", "surge", "nova", "frenzy", "regrow", "blink", "Fire for effect", "any"]:
		other.append(Icons.order(id))
	for id in ["beam", "torp", "pd", "bio", "gauss", "sq", "any"]:
		other.append(Icons.weapon(id))
	for id in ["P", "S", "F", "A", "T"]:
		other.append(Icons.arc(id))
	var lost := other.filter(func(k: String) -> bool: return not Icons.has_glyph(k) or _problem(Icons.glyph(k), 34) != "")
	check(lost.is_empty(), "Every mark the battle screen asks for still has a name and draws (lost: %s)" % [lost])

	# 2. Pixels at each size and weight.
	var normal_before := {}
	for k in keys:
		normal_before[k] = Icons.glyph(k).get_image().get_data()
	var bad: Array[String] = []
	var drawn := 0
	for k in keys:
		for heavy in [false, true]:
			for px in SIZES:
				var why := _problem(Icons.glyph(k, heavy), px)
				drawn += 1
				if why != "":
					bad.append("%s%s at %d: %s" % [k, " heavy" if heavy else "", px, why])
	check(drawn == 41 * 2 * 3 and bad.is_empty(), "All 41 marks draw white and visible at 18, 34 and 48 px in both weights (%d looks; bad: %s)" % [drawn, bad])

	# 3. The heavy weight.
	var weak: Array[String] = []
	var thin: Array[String] = []
	var width := RegEx.create_from_string("stroke-width\\s*[=:]\\s*[\"']?\\s*([0-9.]+)")
	for k in keys:
		var normal := Icons.glyph(k)
		var heavy := Icons.glyph(k, true)
		var more := _ink(_at(heavy, 18)) - _ink(_at(normal, 18))
		if heavy == normal or heavy != Icons.glyph(k, true) or normal.get_image().get_data() != normal_before[k] \
				or (absf(more) > 0.0001 if k in SOLID else more < 0.01):
			weak.append("%s %.3f" % [k, more])
		for m in width.search_all(Icons._heavy_svg(_svg_of(k))):
			if m.get_string(1).to_float() < 3.0:
				thin.append(k)
	check(weak.is_empty(), "Each heavy mark is thicker, cached on its own and leaves the normal one alone (bad: %s)" % [weak])
	check(thin.is_empty(), "No heavy mark keeps a line under 3 on the 32 grid (thin: %s)" % [thin])
	# One PATHS row and one drawn file, measured where only level lines cross the column.
	for probe in [["range", 12.0, 1], ["hull_mark", 13.0, 2]]:
		var was := _line_px(Icons.glyph(probe[0]), probe[1], probe[2])
		var now := _line_px(Icons.glyph(probe[0], true), probe[1], probe[2])
		check(was < 1.5 and now >= 1.5, "%s at 18 px: lines go from %.2f to %.2f px, over the 1.5 px floor" % [probe[0], was, now])

	# 4. No two alike.
	var at34: Array[Image] = []
	for k in keys:
		at34.append(_at(Icons.glyph(k), 34))
	var twins: Array[String] = []
	for i in keys.size():
		for j in range(i + 1, keys.size()):
			if _apart(at34[i], at34[j]) < MIN_APART:
				twins.append("%s and %s" % [keys[i], keys[j]])
	check(twins.is_empty(), "No two of the 41 marks look alike at 34 px (alike: %s)" % [twins])

	# 5. Names with no mark. glyph() keeps its blank texture: h5_h6b_hud_check.gd relies on it.
	for id in ["nope", "flames", ""]:
		var blank := Icons.glyph(id)
		var blank_heavy := Icons.glyph(id, true)
		check(not Icons.has_glyph(id) and blank != null and blank.get_width() == 1 and blank_heavy.get_width() == 1
			and _problem(blank, 34) != "" and warnings.naming(id) == 2,
			"Unknown name '%s' is refused by has_glyph(), warned about in both weights and never passes as a mark" % id)

	# 6. The tests above can fail.
	var clear := _texture(Color(1, 1, 1, 0))
	check(_problem(clear, 34) != "" and _problem(null, 34) != "" and _problem(_texture(Color.RED), 34) == "not white"
		and _problem(_texture(Color.WHITE), 34) == "" and _apart(at34[0], at34[0].duplicate()) < MIN_APART,
		"Planted faults are caught: an empty texture, no texture, a coloured mark and a repeated mark")

	OS.remove_logger(warnings)
	Icons.clear_static()
	print("%s: reward marks check (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(1 if fails > 0 else 0)
