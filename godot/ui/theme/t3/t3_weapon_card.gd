extends Control
## Issue 4788 (Ryan's UI-MOCKUPS-LOCK-1 pick TT-C): one gun as a picture for its hover, from hud_model.gd gun_spec, with "line" and "blocked"
## from its gun_hover. layout() is pure and places every mark and word, and _draw() paints that list and nothing else, so a check reads
## the card with no screen. strip() is the one range strip for every screen that draws one.

const Kit := preload("res://ui/theme/t3_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")

const WIDTH := 312.0       # design px, as every size here
const NARROW := 260.0      # where the full width has no clear place on the screen
const PAD := Vector3(11.0, 9.0, 10.0)   # at the sides, above and below
const GAP := 7.0           # between rows, and between the parts of a row
const FS := 17.0
const NAME_FS := [25.0, 23.0, 21.0]   # a long name steps down, then takes another line, and is never cut
const HEX_W := 23.4        # a pointy-top hex 27 tall
const HEX_GAP := 3.0
const STRIP := 7           # a short gun shows the same seven places, so guns compare at a glance
const PIPS := 4            # more rounds of reload than this are a figure
const GROUND := Color("#21262e")     # the hover box's face where it is lightest
const PILL := Color("#141920")       # the kit's pill face
const LIT := [Color("#e8e4dc"), Color("#14181e")]    # a hex in range: its face, and the figure on it
const DARK := [Color("#12161c"), Color("#8e96a2"), Color("#4a5462")]   # one out of range, and its edge
const HEX := [Vector2(0.0, -0.5), Vector2(0.5, -0.25), Vector2(0.5, 0.25), Vector2(0.0, 0.5), Vector2(-0.5, 0.25), Vector2(-0.5, -0.25)]
const STOPPED := "Enemy flak can shoot this down"   # what the crossed missile means (BURN7-Q7B-LOCK: no word on its pill)

var spec := {}
var art := {"size": Vector2.ZERO, "items": []}
var _k := 1.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func setup(spec_: Dictionary, k: float, room: float, wide := false) -> void:
	spec = spec_
	_k = k
	art = layout(spec, k, wide, room)
	custom_minimum_size = art.size
	var says: Array = [spec.name, "%dx%d" % [spec.shots, spec.dmg], "range %d" % spec.range, "reload %d" % spec.cd if spec.cd > 0 else ""]
	says += tags(spec).map(func(tag: Array) -> String: return (tag[1] + " " + tag[2]).strip_edges()) + [STOPPED if spec.stop else "", spec.get("line", "")]
	accessibility_description = ", ".join(says.filter(func(t: String) -> bool: return t != ""))
	queue_redraw()


## How many hexes the strip shows, how wide and tall each is, and whether "10" fits in one with a little air. It never runs out of its room.
static func strip(reach: int, room: float, k: float) -> Dictionary:
	var n := maxi(STRIP, reach)
	var w := clampf((room + HEX_GAP * k) / n - HEX_GAP * k, 0.0, HEX_W * k)
	return {"n": n, "w": w, "h": w / 0.8660254, "figures": w >= _width("10", GS.sheet_medium(), FS, k) + 2.0 * k}


## What the gun's hits do, in one fixed order: [icon, word, figure, tone].
static func tags(gun: Dictionary) -> Array:
	return [
		["pierce", "PIERCE", "%d%%" % gun.pierce, &"text", gun.pierce > 0],
		["breach", "ARMOR", "%d%%" % gun.plate, &"text", gun.plate > 0],
		["shield_break", "ION", "%sx" % snappedf(gun.ion, 0.1), &"shield", gun.ion > 1.0],
		["flame", "BURN", "", &"text", gun.burn],
		["bio", "ACID", "", &"text", gun.acid],
		["torp_intercept", "", "", &"warn", gun.stop],
		["flak", "FLAK", str(gun.guard), &"text", gun.guard > 0],
	].filter(func(tag: Array) -> bool: return tag[4])


## Every mark and word of the card in pixels, back to front: {"size", "items": [{"kind", "r", "col", ...}]}. A word also has "t", "font", "fs"
## and "on", the colour it stands on. The card is as wide as `room` up to WIDTH, and the wide form fills its room.
static func layout(gun: Dictionary, k: float, wide: bool, room: float) -> Dictionary:
	var items: Array[Dictionary] = []
	var gap := GAP * k
	var left := PAD.x * k
	var width := room if wide else minf(room, WIDTH * k)
	var right := width - left
	var y := PAD.y * k

	# The name, on as many lines as it needs, and one hit as the row beside it prints it.
	var shots := "%dx%d" % [gun.shots, gun.dmg]
	var plate_w := _width(shots, GS.num(), 23.0, k) + 18.0 * k
	var name_x := left + 26.0 * k + gap
	var name := _fit(str(gun.name).to_upper(), GS.sheet_name(), NAME_FS, right - plate_w - gap - name_x, k)
	var row := maxf(34.0 * k, name.lines.size() * name.h)
	items.append({"kind": "icon", "id": Icons.weapon(gun.kind), "r": Rect2(left, y + row * 0.5 - 13.0 * k, 26.0 * k, 26.0 * k), "col": Kit.colour(&"text"), "role": "gun"})
	for i: int in name.lines.size():
		_word(items, name.lines[i], GS.sheet_name(), name.fs, k, name_x, y + (row - name.lines.size() * name.h) * 0.5 + (i + 0.5) * name.h, Kit.colour(&"text"), GROUND, "name")
	items.append({"kind": "plate", "r": Rect2(right - plate_w, y + (row - 30.0 * k) * 0.5, plate_w, 30.0 * k), "col": Kit.colour(&"warn")})
	_word(items, shots, GS.num(), 23.0, k, right - plate_w + 9.0 * k, y + row * 0.5, LIT[1], Kit.colour(&"warn"), "shots")
	y += row + gap

	# The range, and the reload where there is one.
	var mid := y + 15.0 * k
	var end := right
	if gun.cd > 0:
		var pips: int = gun.cd if gun.cd <= PIPS else 0
		end -= (pips * 14.0 - 3.0) * k if pips > 0 else _width(str(gun.cd), GS.num(), FS, k)
		for i in pips:
			items.append({"kind": "pip", "r": Rect2(end + i * 14.0 * k, mid - 5.5 * k, 11.0 * k, 11.0 * k), "col": Kit.colour(&"text")})
		_word(items, "" if pips > 0 else str(gun.cd), GS.num(), FS, k, end, mid, Kit.colour(&"text"), GROUND, "reload")
		items.append({"kind": "icon", "id": "reload", "r": Rect2(end - 24.0 * k, mid - 9.0 * k, 18.0 * k, 18.0 * k), "col": Kit.colour(&"text_quiet"), "role": "reload"})
		end -= 24.0 * k + gap
	var hexes := strip(gun.range, end - left, k)
	if not hexes.figures:
		end -= _width(str(gun.range), GS.num(), FS, k) + gap
		hexes = strip(gun.range, end - left, k)
		_word(items, str(gun.range), GS.num(), FS, k, left + hexes.n * (hexes.w + HEX_GAP * k) - HEX_GAP * k + gap, mid, Kit.colour(&"text"), GROUND, "range")
	for i: int in hexes.n:
		var lit: bool = i < gun.range
		var face: Color = (LIT[0] if i < gun.best else LIT[0].lerp(GROUND, 0.4)) if lit else DARK[0]   # past its best range the aim falls off
		var r := Rect2(left + i * (hexes.w + HEX_GAP * k), mid - hexes.h * 0.5, hexes.w, hexes.h)
		items.append({"kind": "hex", "r": r, "col": face, "edge": face if lit else DARK[2]})
		var n := str(i + 1) if hexes.figures else ""
		_word(items, n, GS.sheet_medium(), FS, k, r.get_center().x - _width(n, GS.sheet_medium(), FS, k) * 0.5, mid, LIT[1] if lit else DARK[1], face, "hex")
	y += 30.0 * k + gap

	# The tags wrap onto the next row where one is full.
	var x := left
	for tag: Array in tags(gun):
		var word_w := _width(tag[1], GS.sheet_medium(), FS, k) + 5.0 * k if tag[1] != "" else 0.0
		var w := 32.0 * k + word_w + (_width(tag[2], GS.num(), FS, k) + 5.0 * k if tag[2] != "" else 0.0)
		if x > left and x + w > right:
			x = left
			y += 29.0 * k
		items.append({"kind": "pill", "r": Rect2(x, y, w, 24.0 * k)})
		items.append({"kind": "icon", "id": tag[0], "r": Rect2(x + 7.0 * k, y + 3.0 * k, 18.0 * k, 18.0 * k), "col": Kit.colour(tag[3]), "role": "tag"})
		_word(items, tag[1], GS.sheet_medium(), FS, k, x + 30.0 * k, y + 12.0 * k, Kit.colour(&"text"), PILL, "tag")
		_word(items, tag[2], GS.num(), FS, k, x + 30.0 * k + word_w, y + 12.0 * k, Kit.colour(tag[3]), PILL, "tag")
		x += w + 6.0 * k
	y += (24.0 if x > left else -GAP) * k

	for line: Array in [[STOPPED if gun.stop else "", &"text_quiet", "stopped"], [str(gun.get("line", "")), &"bad" if gun.get("blocked", false) else &"text_quiet", "line"]]:
		var said := _fit(line[0], GS.sheet_medium(), [FS], right - left, k)
		for i: int in said.lines.size():
			y += gap if i == 0 else 0.0
			_word(items, said.lines[i], GS.sheet_medium(), FS, k, left, y + said.h * 0.5, Kit.colour(line[1]), GROUND, line[2])
			y += said.h
	return {"size": Vector2(width, y + PAD.z * k).ceil(), "items": items}


static func _width(text: String, font: Font, fs: float, k: float) -> float:
	return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.px(fs, k)).x


# The first of these sizes at which the words fit on one line, else as many lines as they need at the last.
static func _fit(text: String, font: Font, sizes: Array, room: float, k: float) -> Dictionary:
	var fs: float = sizes.reduce(func(best: float, size: float) -> float: return best if _width(text, font, best, k) <= room else size)
	var lines: Array[String] = []
	for word in text.split(" ", false):
		if lines.is_empty() or _width(lines[-1] + " " + word, font, fs, k) > room:
			lines.append(word)
		else:
			lines[-1] += " " + word
	return {"lines": lines, "fs": fs, "h": font.get_height(Kit.px(fs, k))}


# Seats a word on its middle line, where there is one.
static func _word(items: Array[Dictionary], text: String, font: Font, fs: float, k: float, x: float, mid: float, col: Color, on: Color, role: String) -> void:
	var h := font.get_height(Kit.px(fs, k))
	if text != "":
		items.append({"kind": "word", "t": text, "font": font, "fs": fs, "r": Rect2(roundf(x), roundf(mid - h * 0.5), _width(text, font, fs, k), h), "col": col, "on": on, "role": role})


func _draw() -> void:
	for it: Dictionary in art.items:
		var r: Rect2 = it.r
		match it.kind:
			"word":
				draw_string(it.font, Vector2(r.position.x, r.position.y + it.font.get_ascent(Kit.px(it.fs, _k))), it.t, HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.px(it.fs, _k), it.col)
			"icon":
				draw_texture_rect(Icons.glyph(it.id, it.role != "gun"), r, false, it.col)
			"pill":
				draw_style_box(Kit.art_box("t3_pill", _k), r)
			"pip":
				Kit.draw_diamond(self, r.get_center(), r.size.x * 0.5, it.col, _k)
			"plate":
				var cut := Vector2(Kit.CHAMFER_SLOPE, 1.0) * r.size.y * 0.3
				var a := r.position
				var b := r.end
				draw_colored_polygon(PackedVector2Array([Vector2(a.x + cut.x, a.y), Vector2(b.x, a.y), Vector2(b.x, b.y - cut.y), Vector2(b.x - cut.x, b.y), Vector2(a.x, b.y), Vector2(a.x, a.y + cut.y)]), it.col)
			"hex":
				var points := PackedVector2Array(HEX.map(func(p: Vector2) -> Vector2: return r.get_center() + p * r.size))
				draw_colored_polygon(points, it.col)
				draw_polyline(points + PackedVector2Array([points[0]]), it.edge, maxf(1.0, _k), true)
