extends Control
## Issue 4773: a ship's side outline as its own hull bar, prow right. setup(k, spec, box in design px), and it draws itself. Nothing moves.
## spec: {"code": the hull's code, "tone": what the solid part means in T3Kit, "flag": true for the flagship's diamond}, and shares of the
## whole hull from the stern: "left" is solid, "patch" green, "maybe" thin stripes, "will" and "gone" thick ones. No share counts another's
## hull again, and what none of them covers stays hollow. Every cut is by area, because 60% of the length of a thin bow is not 60% of a ship.

const Kit := preload("res://ui/theme/t3_kit.gd")
const OrdersKit := preload("res://ui/theme/orders_kit.gd")
const ORDER := ["left", "patch", "maybe", "will", "gone"]
const STRIPES := {   # the stripe's meaning in T3Kit, the ground under it, and its width in design px
	"maybe": [&"danger", Color("#1f100d"), 1.6],   # may be lost
	"will": [&"danger", Color("#1f100d"), 4.4],    # will be lost
	"gone": [&"warn", Color("#2f210c"), 4.4],      # lost already, and it can be repaired
}
const PITCH := 8.0                    # design px from stripe to stripe
const EDGE := Color("#6d7886")        # the outline and the hollow hull, as on the target card
const HOLLOW := Color("#1e242c")
const SOLID_MIN := 2.0                # px: a ship with any hull left never looks dead
const SLIVER := 0.5                   # px: Godot cannot fill a thinner piece, and says so in the log
const BAR := Vector2(256, 40)         # the plain bar for a hull with no outline, and how much of its height each corner loses
const BAR_CUT := 0.3
const TAN_30 := 0.57735               # a 60-degree corner's run for its rise
const FLAG_R := 5.0                   # design px

static var _areas := {}   # not GPU: hull code -> the share of its area up to each column, plain numbers

var k := 1.0
var spec := {}


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE   # here and not in setup(), so a screen that wants a hover keeps it through every update


func setup(k_: float, spec_: Dictionary, box: Vector2) -> void:
	k = maxf(0.1, k_)   # never zero: the stripes step by it
	spec = spec_.duplicate()
	custom_minimum_size = Vector2(Kit.px(box.x, k), Kit.px(box.y, k))
	queue_redraw()


## [[kind, from, to]] along the hull, stern 0 to bow 1. No two overlap, and what would pass the bow is dropped.
static func spans(facts: Dictionary) -> Array:
	var table := _area(str(facts.get("code", "")))
	var out := []
	var share := 0.0
	var from := 0.0
	for kind: String in ORDER:
		var part := float(facts.get(kind, 0.0))
		share = snappedf(clampf(share + (part if is_finite(part) else 0.0), share, 1.0), 0.0001)
		var to := _cut(table, share)
		if to > from:
			out.append([kind, from, to])
			from = to
	return out


# How far along the hull this share of its area ends. A bar with no outline is even all along.
static func _cut(table: PackedFloat32Array, share: float) -> float:
	if table.is_empty() or share <= 0.0:
		return share
	var i := clampi(table.bsearch(share), 1, table.size() - 1)
	return (i - 1 + inverse_lerp(table[i - 1], table[i], share)) / (table.size() - 1)


static func _area(code: String) -> PackedFloat32Array:
	if not _areas.has(code):
		_areas[code] = _running_area(OrdersKit.silhouette(code))
	return _areas[code]


static func _running_area(mask: Texture2D) -> PackedFloat32Array:
	var table := PackedFloat32Array()
	var img := mask.get_image() if mask != null else null
	if img == null or img.is_empty():
		return table
	img = img.duplicate()   # the texture can hand out its own copy
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	var bytes := img.get_data()
	var w := img.get_width()
	var sum := 0
	var sums := PackedInt64Array([0])
	for x in w:
		for i in range(x * 4 + 3, w * img.get_height() * 4, w * 4):
			sum += bytes[i]
		sums.append(sum)
	if sum > 0:
		for s in sums:
			table.append(float(s) / sum)
	return table


## All that _draw puts down, back to front: [{kind, col, points, uv, tex}].
func pieces() -> Array:
	var out := []
	var mask := OrdersKit.silhouette(str(spec.get("code", "")))
	var art := mask.get_size() if mask != null else BAR
	var line := maxf(1.0, roundf(k))
	var fit := minf((size.x - line * 2.0) / art.x, (size.y - line * 2.0) / art.y)
	if fit <= 0.0:
		return out
	var box := Rect2((size - art * fit) * 0.5, art * fit)
	var body := _corners(box) if mask != null else _chamfered(box)
	for step: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		_add(out, "edge", EDGE, Transform2D(0.0, step * line) * body, Rect2(box.position + step * line, box.size), mask)
	_add(out, "hollow", HOLLOW, body, box, mask)
	var at := box.position.x
	for span: Array in spans(spec):
		var from := maxf(at, box.position.x + box.size.x * span[1])
		at = maxf(box.position.x + box.size.x * span[2], from + (SOLID_MIN if span[0] == "left" else 0.0))
		if at - from <= SLIVER:
			continue
		var strip := Rect2(from, box.position.y, at - from, box.size.y)
		for part in Geometry2D.intersect_polygons(_corners(strip), body):
			if STRIPES.has(span[0]):
				_add_stripes(out, span[0], part, strip, box, mask)
			else:
				_add(out, span[0], Kit.colour(&"good" if span[0] == "patch" else StringName(spec.get("tone", &"hull"))), part, box, mask)
	if spec.get("flag", false):
		var r := FLAG_R * k
		var c := (box.position + Vector2(r, r) * 0.5).max(Vector2(r + line, r + line))
		for coat: Array in [[r + line, Color("#0a0c10")], [r, Kit.colour(&"act_core")]]:   # a dark rim, then the diamond
			var points := PackedVector2Array([Vector2.UP, Vector2.RIGHT, Vector2.DOWN, Vector2.LEFT])
			_add(out, "flag", coat[1], Transform2D(0.0, Vector2(coat[0], coat[0]), 0.0, c) * points, box, null)
	return out


# Slanted stripes in one phase from stern to bow, as on the target card. Godot does not smooth a polygon's edge, so a wider stripe at
# half strength lies under each one.
func _add_stripes(out: Array, kind: String, part: PackedVector2Array, r: Rect2, box: Rect2, mask: Texture2D) -> void:
	_add(out, kind, STRIPES[kind][1], part, box, mask)
	var w: float = STRIPES[kind][2] * k
	var lean := r.size.y * 0.5
	var pitch := float(maxi(2, Kit.px(PITCH, k)))
	var x := box.position.x + floorf((r.position.x - lean - box.position.x) / pitch) * pitch
	while x < r.end.x:
		for soft: float in [0.5, 0.0]:
			var stripe := PackedVector2Array([Vector2(x + lean - soft, r.position.y), Vector2(x + lean + w + soft, r.position.y), Vector2(x + w + soft, r.end.y), Vector2(x - soft, r.end.y)])
			for piece in Geometry2D.intersect_polygons(stripe, part):
				_add(out, kind + "_ink", Color(Kit.colour(STRIPES[kind][0]), 1.0 - soft), piece, box, mask)
		x += pitch


# A point's place in the picture box is its place in the outline, so nothing is mirrored and the prow stays right.
static func _add(out: Array, kind: String, col: Color, points: PackedVector2Array, box: Rect2, tex: Texture2D) -> void:
	var bounds := Rect2(points[0], Vector2.ZERO)
	var uv := PackedVector2Array()
	for p in points:
		bounds = bounds.expand(p)
		uv.append((p - box.position) / box.size)
	if bounds.size.x > SLIVER and bounds.size.y > SLIVER:
		out.append({"kind": kind, "col": col, "points": points, "uv": uv, "tex": tex})


static func _corners(r: Rect2) -> PackedVector2Array:
	return PackedVector2Array([r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)])


static func _chamfered(r: Rect2) -> PackedVector2Array:
	var c := Vector2(TAN_30, 1.0) * r.size.y * BAR_CUT
	var a := r.position
	var b := r.end
	return PackedVector2Array([Vector2(a.x + c.x, a.y), Vector2(b.x - c.x, a.y), Vector2(b.x, a.y + c.y), Vector2(b.x, b.y - c.y),
		Vector2(b.x - c.x, b.y), Vector2(a.x + c.x, b.y), Vector2(a.x, b.y - c.y), Vector2(a.x, a.y + c.y)])


func _draw() -> void:
	for piece: Dictionary in pieces():
		draw_polygon(piece.points, PackedColorArray([piece.col]), piece.uv, piece.tex)
