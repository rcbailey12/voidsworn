extends RefCounted
## Issue 4779: painters for the battle deck. Each takes a CanvasItem and plain numbers. None reads the battle, and nothing moves.
## Each part is first a plain list of marks (ring_marks and so on), back to front, so a check weighs the very marks that are drawn.
## Places and sizes are real px. k is the UI scale, and here it sets only line widths and the least size of small marks. A part stays
## inside c - r to c + r, or its strip or rectangle. A ring may use 4 design px more at each side and 8 at the top and foot.
## Draw on an item with mipmap filtering, as the ledger has: hulls and glyphs are small copies of big pictures.
## A gun's state: aim (in the volley), ready (no target), off (left out of the volley), range (out of range), arc (out of arc), dark
## (offline or fired). Any other is dim (blocked, reloading). A button's look: act (the one ember button), rest, on (a stance in force,
## or an armed Command), off (cannot be used now). Any other is rest.

const Kit := preload("res://ui/theme/t3_kit.gd")
const OrdersKit := preload("res://ui/theme/orders_kit.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const Gauge := preload("res://ui/theme/t3/t3_hull_gauge.gd")

const LOW := 0.34                     # at this share of the pool or less the ring cracks
const CRACKS := [0.05, 0.10, 0.15]    # shares of the way round
const CRACK := [Vector2(2.2, 5.5), Vector2(-1.6, 1.6), Vector2(1.8, -1.4), Vector2(-1.6, -5.5)]   # design px along the ring and out
const SHARDS := [[0.24, 0.68, 4.0, 1.8], [0.20, 0.62, 4.4, -1.4], [0.30, 0.74, 3.2, 2.0], [0.22, 0.60, 3.8, -2.0],
	[0.28, 0.72, 4.6, 1.2], [0.14, 0.60, 3.4, -1.8], [0.32, 0.74, 3.0, 1.8], [0.20, 0.66, 4.2, -1.6]]   # in each eighth: from, to, design px out, and how far its ends tilt
const ARCS := {"F": [-60.5, 60.5], "S": [29.5, 150.5], "P": [-150.5, -29.5], "T": [-180.0, 180.0]}   # rules.gd _in_arc_angle
const WEDGE := {&"aim": 0.42, &"ready": 0.30}
const WELL := Color("#0b0e12")
const DULL_EMBER := Color("#d08a5a")  # the target of a gun that is not firing at it
const HEX_GAP := 3.0                  # design px between two hexes, as the gun card's strip() leaves
const HEXES := {   # face and edge in reach, then face and edge past it
	&"lit": [Color("#e8e4dc"), Color("#e8e4dc"), Color("#0f1318"), Color("#56616e")],
	&"off": [Color("#2a323c"), Color("#8b96a3"), Color("#0f1318"), Color("#3b4450")],
	&"dim": [Color("#4c5662"), Color("#4c5662"), Color("#0f1318"), Color("#343d48")],
	&"dark": [Color("#1b2129"), Color("#3b4450"), Color("#0f1318"), Color("#2c323a")],
}
const LOOKS := {   # the face's top and foot, the rim, and the glyph and words
	&"act": [Color("#ffa050"), Color("#d86a22"), Color("#ffc08a"), Color("#160c05")],
	&"rest": [Color("#3a444f"), Color("#262d36"), Color("#8c9aa8"), Color("#f4f0ea")],
	&"on": [Color("#4a5663"), Color("#333c47"), Color("#f4f0ea"), Color("#f4f0ea")],
	&"off": [Color("#1b2129"), Color("#11151b"), Color("#4a5460"), Color("#8e96a2")],
}
const COINS := {
	&"rest": [Color("#3b2f1c"), Color("#14120f"), Color("#ffc759"), Color("#ffc759")],
	&"on": [Color("#ffd98a"), Color("#e0a63c"), Color("#fff0c8"), Color("#160c05")],
	&"off": LOOKS[&"off"],
}
const SOFT := 0.625                   # px: half of the soft edge Godot adds outside a smoothed line
const SLIVER := 0.5                   # px: Godot cannot fill a thinner piece, and says so in the log
const STEPS := 96                     # points round an ellipse

## share of the one pool, on an ellipse of half size r. A hull with no shields divides to NAN and gets nothing, not a broken ring.
static func ring(ci: CanvasItem, c: Vector2, r: Vector2, share: float, k: float, quiet := false) -> void:
	_paint(ci, ring_marks(c, r, share, k, quiet))

## The ring's half size round a hull drawn this big: 9.5 design px clear of its box at each end and 8.5 above and below.
static func ring_radii(hull: Vector2, k: float) -> Vector2:
	return hull * 0.5 + Vector2(9.5, 8.5) * k

static func ring_state(shield: float, full: float) -> StringName:
	if not full > 0.0:
		return &"none"
	if not shield > 0.0:
		return &"broken"
	return &"cracking" if shield / full <= LOW else (&"held" if shield < full else &"full")

static func ring_marks(c: Vector2, r: Vector2, share: float, k: float, quiet := false) -> Array:
	var out := []
	if not is_finite(share) or not minf(r.x, r.y) > SLIVER:
		return out
	var whole := _closed(_loop(c, r, STEPS))
	var state := ring_state(share, 1.0)
	if state == &"broken":
		for i in SHARDS.size():
			var shard: Array = SHARDS[i]
			var at := _frame(whole, (i + (shard[0] + shard[1]) * 0.5) / SHARDS.size())
			var piece := Transform2D(0.0, -at.origin) * _run(whole, (i + shard[0]) / SHARDS.size(), (i + shard[1]) / SHARDS.size())
			_line(out, "shard", Transform2D(2.0 * shard[3] * k / _length(piece), at.origin + at.y * shard[2] * k) * piece, Color("#6d809d"), 1.9, k)
		return out
	var tone := Color("#5d7698") if quiet else Kit.colour(&"shield")
	_line(out, "whole", whole, Color(tone, 0.45), 1.5, k)
	_line(out, "lit", _run(whole, 0.0, clampf(share, minf(1.0, 6.0 / _length(whole)), 1.0)), tone, 4.4, k)   # at least 6 px, so 1 point still shows
	if state == &"cracking":
		for share_round: float in CRACKS:
			var crack := _frame(whole, share_round).scaled_local(Vector2(k, k)) * PackedVector2Array(CRACK)
			_line(out, "gap", crack, WELL, 4.0, k)   # dark under the pale line, so it reads as a break
			_line(out, "crack", crack, Color("#d9e7ff"), 1.5, k)
	return out

## The bearings an arc covers, [[from, to]] in degrees off the bow, starboard positive.
static func arc_spans(arc: String) -> Array:
	return [ARCS[arc]] if ARCS.has(arc) else []

## The picked ship from above, prow right, port up. bearing is the target's, in degrees off the bow, or null for no target.
static func dial(ci: CanvasItem, c: Vector2, r: float, code: String, arc: String, bearing, state: StringName, k: float) -> void:
	_paint(ci, dial_marks(c, r, code, arc, bearing, state, k))

static func dial_marks(c: Vector2, r: float, code: String, arc: String, bearing, state: StringName, k: float) -> Array:
	var out := []
	var steel := Kit.colour(&"edge_lit")
	var tone: Color = {&"aim": Kit.colour(&"act"), &"ready": Kit.colour(&"hull")}.get(state, steel)
	var disk := _plate(c, r, STEPS, 1.8, k)
	_fill(out, "face", disk, WELL)
	if state == &"arc":
		for i in 14:
			_line(out, "dash", _run(_closed(disk), i / 14.0, (i + 0.55) / 14.0), steel, 1.8, k)
	else:
		_line(out, "rim", _closed(disk), Color("#4d5865"), 1.3, k)
	for span: Array in arc_spans(arc):
		var wedge := disk
		if span[1] - span[0] < 360.0:
			wedge = PackedVector2Array([c])
			for i in 33:
				wedge.append(c + Vector2.from_angle(deg_to_rad(lerpf(span[0], span[1], i / 32.0))) * c.distance_to(disk[0]))
		_fill(out, "wedge", wedge, Color(tone, WEDGE.get(state, 0.16)))
		var edge := _closed(wedge) if state != &"arc" else PackedVector2Array([wedge[1], wedge[0], wedge[-1]])   # the dashes stay open
		_line(out, "wedge_edge", edge, Color(tone, 1.0 if WEDGE.has(state) else 0.6), 1.4, k)
	var mask := OrdersKit.silhouette(code)
	var art := mask.get_size() if mask != null else Gauge.BAR
	var hull := art * (r * 1.1 / art.x)
	var box := Rect2(c - hull * 0.5, hull)
	_fill(out, "ship", Gauge._corners(box) if mask != null else Gauge._chamfered(box), Kit.colour(&"hull") if WEDGE.has(state) else steel, null, mask)
	if bearing == null or not is_finite(float(bearing)):
		return out
	bearing = wrapf(float(bearing), -180.0, 180.0)   # so 270 is port too
	var bears := state in [&"aim", &"ready", &"off"] or (not state in [&"arc", &"range"]
		and arc_spans(arc).any(func(span: Array) -> bool: return bearing >= span[0] and bearing <= span[1]))
	var q := minf(maxf(3.6 * k, r * 0.155), r * 0.26 - _edge(1.4, k) * 1.4143)   # the diamond's tip, edge line too, stays inside the dial
	var at := Transform2D(0.0, Vector2(q, q).max(Vector2.ZERO), 0.0, c + Vector2.from_angle(deg_to_rad(bearing)) * r * 0.74)
	if bears:
		var diamond := at * PackedVector2Array([Vector2.UP, Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT])
		_fill(out, "target", diamond, Kit.colour(&"act") if state == &"aim" else WELL)
		_line(out, "target_edge", _closed(diamond), Color("#ffe0c4") if state == &"aim" else DULL_EMBER, 1.4, k)
	else:
		for coat: Array in [["cross_ground", WELL, 4.0], ["cross", Color("#f0a070"), 2.0]]:
			for arm: Vector2 in [Vector2(0.8, 0.8), Vector2(0.8, -0.8)]:
				_line(out, coat[0], at * PackedVector2Array([-arm, arm]), coat[1], coat[2], k)
	return out

## The six corners of a pointy-top hex, as on the board, clockwise from the top.
static func hexagon(c: Vector2, r: float) -> PackedVector2Array:
	return _loop(c, Vector2(r, r), 6)

## strip is the gun card's {"n": hexes, "w": width, "h": height, "figures": bool} in real px. at is its left end, on the row's middle line.
## The deck prints no figures in its hexes, so "figures" is not read. target is a distance in hexes, 0 for none.
static func ruler_row(ci: CanvasItem, at: Vector2, strip: Dictionary, reach: int, target: int, state: StringName, k: float) -> void:
	_paint(ci, ruler_marks(at, strip, reach, target, state, k))

## The middle of hex n, 1 the nearest. The target notch stands over the same place.
static func hex_at(at: Vector2, strip: Dictionary, n: int, k: float) -> Vector2:
	return at + Vector2(strip.w * (n - 0.5) + HEX_GAP * k * (n - 1), 0.0)

static func ruler_marks(at: Vector2, strip: Dictionary, reach: int, target: int, state: StringName, k: float) -> Array:
	var out := []
	var paint: Array = HEXES[&"lit" if state in [&"aim", &"ready", &"range"] else (state if HEXES.has(state) else &"dim")]
	for n in range(1, int(strip.n) + 1):
		var past := 0 if n <= reach else 2
		var fires := n == target and past == 0 and state == &"aim"
		var w := 1.8 if n == target else 1.2
		var hex := _plate(hex_at(at, strip, n, k), minf(strip.h * 0.5, strip.w * 0.57735), 6, w, k)
		_fill(out, "fires" if fires else ("in" if past == 0 else "past"), hex, Kit.colour(&"act") if fires else paint[past])
		_line(out, "target" if n == target else "edge", _closed(hex), Color("#ffd2ae") if fires else (DULL_EMBER if n == target else paint[past + 1]), w, k)
	return out

static func order_hex(ci: CanvasItem, c: Vector2, r: float, icon: String, look: StringName, k: float) -> void:
	_paint(ci, button_marks(&"hex", c, r, icon, look, k))

## The Admiral's Command, apart from the ship's own orders.
static func coin(ci: CanvasItem, c: Vector2, r: float, icon: String, look: StringName, k: float) -> void:
	_paint(ci, button_marks(&"coin", c, r, icon, look, k))

## The End Ship button: a tick over its words, in capitals, as large as the disc has room for.
static func disc(ci: CanvasItem, c: Vector2, r: float, words: String, look: StringName, font: Font, k: float) -> void:
	_paint(ci, button_marks(&"disc", c, r, "check", look, k, words, font))

static func button_marks(shape: StringName, c: Vector2, r: float, icon: String, look: StringName, k: float, words := "", font: Font = null) -> Array:
	var out := []
	var looks := COINS if shape == &"coin" else LOOKS
	var paint: Array = looks[look if looks.has(look) else &"rest"]
	var w: float = {&"hex": 1.6, &"coin": 4.0, &"disc": 2.4}[shape]
	var sides := 6 if shape == &"hex" else STEPS
	var face := _plate(c, r, sides, w, k)
	_fill(out, "face", face, paint[0], paint[1])
	_line(out, "rim", _closed(face), paint[2], w, k)
	if shape != &"coin":
		_line(out, "inner", _closed(_plate(c, r - 3.4 * k, sides, 1.2, k)), Color(paint[2], 0.28), 1.2, k)
	if Icons.has_glyph(icon) and r > SLIVER:
		var side: float = maxf(20.0 * k, r * {&"hex": 0.98, &"coin": 1.06, &"disc": 0.76}[shape])
		var middle := c - Vector2(0.0, r * 0.43 if shape == &"disc" else 0.0)
		out.append({"kind": "icon", "tex": Icons.glyph(icon, true), "box": Rect2(middle - Vector2.ONE * side * 0.5, Vector2.ONE * side), "col": paint[3]})
	if font != null and words != "" and r > 4.0:
		var text := words.to_upper()
		var size := maxi(1, int(r * minf(0.47, 162.0 / font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 100).x)))
		var wide := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		out.append({"kind": "words", "font": font, "words": text, "size": size, "wide": wide, "at": c + Vector2(-wide * 0.5, r * 0.27 + size * 0.36), "col": paint[3]})
	return out

## The slide switch of the Settings screen, as a picture of the gun's state.
static func switch_mark(ci: CanvasItem, r: Rect2, on: bool, k: float) -> void:
	_paint(ci, switch_marks(r, on, k))

static func switch_marks(r: Rect2, on: bool, k: float) -> Array:
	var out := []
	var slot := r.grow(-_edge(1.5, k))
	var knob := Rect2(r.position + Vector2(r.size.x * 0.5 if on else r.size.y / 6.0, r.size.y / 6.0), Vector2(r.size.x * 0.5 - r.size.y / 6.0, r.size.y / 1.5))
	if minf(slot.size.x, slot.size.y) > SLIVER:
		_fill(out, "slot", Gauge._chamfered(slot), Color("#7a3c12") if on else WELL)
		_line(out, "slot_edge", _closed(Gauge._chamfered(slot)), Kit.colour(&"act") if on else Color("#78838f"), 1.5, k)
		_fill(out, "knob", Gauge._chamfered(knob), Color("#ffb27a") if on else Kit.colour(&"text_dim"))
	return out

static func _paint(ci: CanvasItem, marks: Array) -> void:
	for mark: Dictionary in marks:
		if mark.has("w"):
			ci.draw_polyline(mark.points, mark.col, mark.w, true)
		elif mark.has("cols"):
			ci.draw_polygon(mark.points, mark.cols, mark.uv, mark.tex)
		elif mark.has("box"):
			ci.draw_texture_rect(mark.tex, mark.box, false, mark.col)
		else:
			ci.draw_string(mark.font, mark.at, mark.words, HORIZONTAL_ALIGNMENT_LEFT, -1, mark.size, mark.col)

# foot: the colour at the bottom when the face is shaded.
static func _fill(out: Array, kind: String, points: PackedVector2Array, col: Color, foot = null, tex: Texture2D = null) -> void:
	var box := Rect2(points[0], Vector2.ZERO)
	for p in points:
		box = box.expand(p)
	if not minf(box.size.x, box.size.y) > SLIVER:
		return
	var uv := PackedVector2Array()
	var cols := PackedColorArray()
	for p in points:
		uv.append((p - box.position) / box.size)
		cols.append(col if foot == null else col.lerp(foot, uv[-1].y))
	out.append({"kind": kind, "points": points, "cols": cols, "uv": uv, "tex": tex})

static func _line(out: Array, kind: String, points: PackedVector2Array, col: Color, w: float, k: float) -> void:
	if points.size() > 1 and _length(points) > SLIVER:
		out.append({"kind": kind, "points": points, "col": col, "w": maxf(1.0, w * k)})

# How far a line of this width reaches to each side.
static func _edge(w: float, k: float) -> float:
	return maxf(1.0, w * k) * 0.5 + SOFT

# Clockwise from the top. The first point is not repeated.
static func _loop(c: Vector2, r: Vector2, sides: int) -> PackedVector2Array:
	var out := PackedVector2Array()
	for i in sides:
		out.append(c + Vector2.UP.rotated(TAU * i / sides) * r.max(Vector2.ZERO))
	return out

# A hex or a circle whose edge line, this wide, stays inside one of size r.
static func _plate(c: Vector2, r: float, sides: int, w: float, k: float) -> PackedVector2Array:
	return _loop(c, Vector2.ONE * (r - _edge(w, k) / cos(PI / sides)), sides)

static func _closed(points: PackedVector2Array) -> PackedVector2Array:
	return points + PackedVector2Array([points[0]])

static func _length(line: PackedVector2Array) -> float:
	var sum := 0.0
	for i in range(1, line.size()):
		sum += line[i - 1].distance_to(line[i])
	return sum

# The part of a line between two shares of its length, both ends cut exactly.
static func _run(line: PackedVector2Array, from: float, to: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	var total := _length(line)
	var a := 0.0
	for i in range(1, line.size()):
		var b := a + line[i - 1].distance_to(line[i]) / total
		if b > from and a < to:
			if out.is_empty():
				out.append(line[i - 1].lerp(line[i], clampf(inverse_lerp(a, b, from), 0.0, 1.0)))
			out.append(line[i - 1].lerp(line[i], clampf(inverse_lerp(a, b, to), 0.0, 1.0)))
		a = b
	return out

# A place on the ring: x runs along it clockwise, y points out.
static func _frame(line: PackedVector2Array, at: float) -> Transform2D:
	var near := _run(line, at - 0.004, at + 0.004)
	var along := (near[-1] - near[0]).normalized()
	return Transform2D(along, Vector2(along.y, -along.x), (near[0] + near[-1]) * 0.5)
