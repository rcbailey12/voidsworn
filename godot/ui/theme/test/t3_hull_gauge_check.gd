extends SceneTree
# Issue 4773: the shared hull gauge (godot/ui/theme/t3/t3_hull_gauge.gd). Headless Godot draws no picture, so each piece the gauge
# hands to draw_polygon is weighed against the real mask through its own UVs. The weighing here shares no code with the gauge.
#   1. Area: every ship outline and a made wedge, cut at 10, 35, 60 and 90%. The mask on each side of the cut is within 1.5%.
#   2. Order: 600 seeded specs, broken ones included. Spans run stern to bow, touch, never overlap and never pass the bow, and each
#      covers its own share. 1 of 220 hull is still seen, a full hull has no stripe, and 0 of 220 has no solid.
#   3. Prow right: the bow is on the right, the gone stripes end there, and no point of any piece is mirrored.
#   4. No art: a made-up code draws the same shares on a bar with 60-degree corners.
#   5. Ink: each kind's colours, its stripe width and its pitch at three scales, the tone, and the flagship's diamond.
#   6. Widths from 3 to 400 px, really drawn, at 0.6, 1.0 and 2.2: no piece is a sliver. Reduce Motion changes nothing.
#   7. Teardown: the kept table is plain numbers, and no texture outlives the gauge.
# From the first line to the last the engine logs no error.
# Run: godot --headless --path godot --script res://ui/theme/test/t3_hull_gauge_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const Gauge := preload("res://ui/theme/t3/t3_hull_gauge.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const OrdersKit := preload("res://ui/theme/orders_kit.gd")
const SHIPS := "res://ui/battle/icons/ships/"
const WEDGE := "s0_test_wedge"
const NO_ART := "s0_no_such_hull"
const CUTS := [0.10, 0.35, 0.60, 0.90]
const SCALES := [0.6, 1.0, 2.2]
const KINDS := ["left", "patch", "maybe", "will", "gone"]
const STRIPED := ["maybe", "will", "gone"]
const NEAR := 0.015

var fails := 0
var passed := 0
var sections := 0
var errors := Errors.new()
var columns := {}   # code -> the mask's alpha in each column, summed here from the picture itself


class Errors extends Logger:
	var lines := PackedStringArray()

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _notify: bool, type: int, _traces: Array[ScriptBacktrace]) -> void:
		if type != ERROR_TYPE_WARNING:
			lines.append("%s at %s:%d" % [rationale if rationale != "" else code, file, line])


func check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
	else:
		fails += 1
		print("FAIL: " + what)


func _initialize() -> void:
	GUARD.arm(self, "t3_hull_gauge_check")
	OS.add_logger(errors)
	_run.call_deferred()


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	_make_wedge()
	_area()
	_order()
	_prow()
	_no_art()
	_ink()
	await _draws()
	await _teardown()
	for line in errors.lines:
		print("LOGGED: " + line)
	check(errors.lines.is_empty(), "the engine logs no error (got %d)" % errors.lines.size())
	check(sections == 7, "every section ran to its end (got %d of 7)" % sections)
	print("t3_hull_gauge_check: %s (%d passed, %d failures)" % ["PASS" if fails == 0 else "FAIL", passed, fails])
	quit(1 if fails > 0 else 0)


# A hull 200 px long, 80 tall at the stern and 4 at the bow, so half of its length holds about three quarters of its area.
func _make_wedge() -> void:
	var img := Image.create(200, 80, false, Image.FORMAT_RGBA8)
	for x in 200:
		var h := roundi(lerpf(80.0, 4.0, x / 199.0))
		img.fill_rect(Rect2i(x, (80 - h) / 2, 1, h), Color.WHITE)
	OrdersKit._sil[WEDGE] = ImageTexture.create_from_image(img)


func _ships() -> Array:
	var out := []
	for file in DirAccess.get_files_at(SHIPS):
		if file.ends_with(".png"):
			out.append(file.get_basename())
	return out


func _build(spec: Dictionary, box := Vector2(170, 61), k := 1.0) -> Gauge:
	var g := Gauge.new()
	g.setup(k, spec, box)
	g.size = g.custom_minimum_size
	return g


func _pieces(spec: Dictionary, box := Vector2(170, 61), k := 1.0) -> Array:
	var g := _build(spec, box, k)
	var out := g.pieces()
	g.free()
	return out


func _only(pieces: Array, kind: String) -> Array:
	return pieces.filter(func(p: Dictionary) -> bool: return p.kind == kind)


func _bounds(points: PackedVector2Array) -> Rect2:
	var r := Rect2(points[0], Vector2.ZERO)
	for p in points:
		r = r.expand(p)
	return r


func _columns(code: String) -> PackedFloat64Array:
	if not columns.has(code):
		var img: Image = OrdersKit.silhouette(code).get_image().duplicate()
		if img.is_compressed():
			img.decompress()
		var out := PackedFloat64Array()
		for x in img.get_width():
			var sum := 0.0
			for y in img.get_height():
				sum += img.get_pixel(x, y).a
			out.append(sum)
		columns[code] = out
	return columns[code]


# The share of the mask between two places along it, 0 to 1.
func _share(code: String, from: float, to: float) -> float:
	var cols := _columns(code)
	var sum := 0.0
	var all := 0.0
	for x in cols.size():
		all += cols[x]
		sum += cols[x] * maxf(0.0, minf(to * cols.size(), x + 1.0) - maxf(from * cols.size(), x))
	return sum / all


# What a piece really shows of the ship: the mask under its UVs, from the top edge to the bottom one.
func _shown(code: String, piece: Dictionary) -> float:
	var uv := _bounds(piece.uv)
	check(absf(uv.position.y) < 0.001 and absf(uv.end.y - 1.0) < 0.001, "%s: the %s piece spans the whole height of the mask" % [code, piece.kind])
	return _share(code, uv.position.x, uv.end.x)


func _area() -> void:
	var ships := _ships()
	check(ships.size() >= 40, "the ship outlines are in the checkout (got %d)" % ships.size())
	for code: String in ships + [WEDGE]:
		check(OrdersKit.silhouette(code) != null, code + ": the outline loads")
		for cut: float in CUTS:
			var pieces := _pieces({"code": code, "left": cut, "gone": 1.0 - cut})
			var left := _only(pieces, "left")
			var gone := _only(pieces, "gone")
			check(left.size() == 1 and gone.size() == 1, "%s at %d%%: one solid part and one gone part" % [code, cut * 100])
			if left.size() != 1 or gone.size() != 1:
				continue
			var a := _shown(code, left[0])
			var b := _shown(code, gone[0])
			check(absf(a - cut) <= NEAR, "%s at %d%%: the solid part shows %.1f%% of the ship" % [code, cut * 100, a * 100])
			check(absf(b - (1.0 - cut)) <= NEAR, "%s at %d%%: the gone part shows %.1f%% of the ship" % [code, cut * 100, b * 100])
			check(left[0].tex == OrdersKit.silhouette(code) and gone[0].tex == left[0].tex, code + ": both parts are cut from the outline")
	# The proof that this section can tell the two ways apart: 60% of the wedge's area is far less than 60% of its length.
	var to: float = Gauge.spans({"code": WEDGE, "left": 0.6})[0][2]
	check(to < 0.45, "60%% of the wedge ends at %.2f of its length" % to)
	sections += 1


func _order() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4773
	var ships := _ships()
	for n in 600:
		var code: String = [WEDGE, NO_ART, ships[rng.randi() % ships.size()]][n % 3]
		var spec := {"code": code}
		for kind: String in KINDS:
			if rng.randf() < 0.7:
				spec[kind] = [rng.randf(), rng.randf() * 0.3, 0.0, 1.0, -0.4, NAN, INF, 1.0 / 220.0][mini(rng.randi() % 14, 7) if n % 2 else rng.randi() % 2]
		var at := 0.0
		var used := 0.0
		var last := -1
		var want := {}
		for kind: String in KINDS:   # a plain model: each kind takes what it asks for, or what is left
			var ask := float(spec.get(kind, 0.0))
			want[kind] = minf(maxf(ask, 0.0) if is_finite(ask) else 0.0, 1.0 - used)
			used += want[kind]
		for span: Array in Gauge.spans(spec):
			var what := "spec %d %s: %s" % [n, spec, span]
			check(KINDS.find(span[0]) > last, what + " comes after the kinds before it")
			last = KINDS.find(span[0])
			check(span[1] == at and span[2] > span[1] and span[2] <= 1.0, what + " starts where the last one ended and stays on the ship")
			at = span[2]
			var got: float = span[2] - span[1] if code == NO_ART else _share(code, span[1], span[2])
			check(absf(got - want[span[0]]) <= NEAR, "%s covers %.3f, asked %.3f" % [what, got, want[span[0]]])
			want.erase(span[0])
		for kind: String in want:
			check(want[kind] < 0.001, "spec %d %s: %s has no span" % [n, spec, kind])
	for code: String in [WEDGE, NO_ART, "H10_23"]:
		for k: float in SCALES:
			var one := _only(_pieces({"code": code, "left": 1.0 / 220.0, "gone": 219.0 / 220.0}, Vector2(54, 16), k), "left")
			check(one.size() == 1 and _bounds(one[0].points).size.x >= 1.99, "%s at 1 of 220 and scale %.1f: a sliver of solid is seen" % [code, k])
		var full := Gauge.spans({"code": code, "left": 1.0, "gone": 0.0})
		check(full.size() == 1 and full[0][0] == "left" and is_equal_approx(full[0][2], 1.0), "%s: a full hull is one solid span %s" % [code, full])
		check(_pieces({"code": code, "left": 1.0}).all(func(p: Dictionary) -> bool: return p.kind in ["edge", "hollow", "left"]), code + ": a full hull has no stripe")
		var none := Gauge.spans({"code": code, "left": 0.0, "gone": 1.0})
		check(none.size() == 1 and none[0][0] == "gone" and none[0][1] == 0.0 and is_equal_approx(none[0][2], 1.0), "%s: 0 of 220 is all gone %s" % [code, none])
		check(_only(_pieces({"code": code, "gone": 1.0}), "left").is_empty(), code + ": 0 of 220 has no solid")
		check(_only(_pieces({"code": code}), "hollow").size() == 1, code + ": a gauge with no facts is a hollow hull, never blank")
	sections += 1


func _prow() -> void:
	for code: String in ["V15_37", "I16_11", "hegemony_HF1D", WEDGE]:   # hulls with a pointed bow
		check(_share(code, 0.9, 1.0) < _share(code, 0.0, 0.1) * 0.5, code + ": the bow is the thin end, on the right of the picture")
		var pieces := _pieces({"code": code, "left": 0.5, "patch": 0.1, "maybe": 0.1, "will": 0.1, "gone": 0.2, "flag": true})
		var box := _bounds(_only(pieces, "hollow")[0].points)
		var at := box.position.x
		for kind: String in KINDS:
			var r := _bounds(_only(pieces, kind)[0].points)
			check(absf(r.position.x - at) < 0.01, "%s: %s starts where the part before it ends" % [code, kind])
			at = r.end.x
		check(absf(at - box.end.x) < 0.01, code + ": gone ends at the bow, on the right")
		for piece: Dictionary in pieces:
			if piece.kind in ["edge", "flag"]:
				continue
			for i in piece.points.size():
				var want: Vector2 = (piece.points[i] - box.position) / box.size
				check(piece.uv[i].distance_to(want) < 0.001, "%s: a point of %s shows its own place in the picture" % [code, piece.kind])
	sections += 1


func _polygon_area(points: PackedVector2Array) -> float:
	var sum := 0.0
	for i in points.size():
		sum += points[i - 1].cross(points[i])
	return absf(sum) * 0.5


func _no_art() -> void:
	for code: String in [NO_ART, ""]:
		check(OrdersKit.silhouette(code) == null, "'%s' has no outline" % code)
		for box: Vector2 in [Vector2(170, 61), Vector2(60, 60), Vector2(400, 14)]:
			var hollow := _only(_pieces({"code": code}, box), "hollow")
			check(hollow.size() == 1 and hollow[0].points.size() == 8, "'%s' in %s: a bar with four cut corners" % [code, box])
			if hollow.size() != 1 or hollow[0].points.size() != 8:
				continue
			var slants := 0
			for i in 8:
				var edge: Vector2 = (hollow[0].points[i] - hollow[0].points[i - 1]).abs()
				if edge.x > 0.01 and edge.y > 0.01:
					slants += int(absf(rad_to_deg(edge.angle()) - 60.0) < 0.1)
			check(slants == 4, "'%s' in %s: all four corners are cut at 60 degrees (got %d)" % [code, box, slants])
			for cut: float in CUTS:
				var pieces := _pieces({"code": code, "left": cut, "gone": 1.0 - cut}, box)
				var got := _polygon_area(_only(pieces, "left")[0].points) / _polygon_area(hollow[0].points)
				check(absf(got - cut) <= NEAR, "'%s' in %s at %d%%: the solid part is %.1f%% of the bar" % [code, box, cut * 100, got * 100])
				check(not _only(pieces, "gone_ink").is_empty(), "'%s' in %s: the bar has its stripes" % [code, box])
	sections += 1


func _ink() -> void:
	var inks := {"maybe": ["#ff7f70", "#1f100d", 1.6], "will": ["#ff7f70", "#1f100d", 4.4], "gone": ["#e6a944", "#2f210c", 4.4]}
	for k: float in SCALES:
		for kind: String in STRIPED:
			var pieces := _pieces({"code": WEDGE, "left": 0.1, kind: 0.6}, Vector2(300, 80), k)
			var ground := _only(pieces, kind)
			check(ground.size() == 1 and ground[0].col == Color(inks[kind][1]), "%s at %.1f: its ground is %s" % [kind, k, inks[kind][1]])
			var tall: float = _bounds(ground[0].points).size.y
			var starts := []
			var wide := 0.0
			for piece: Dictionary in _only(pieces, kind + "_ink"):
				check(Color(piece.col, 1.0) == Color(inks[kind][0]), "%s at %.1f: its stripes are %s" % [kind, k, inks[kind][0]])
				var r := _bounds(piece.points)
				if piece.col.a == 1.0 and piece.points.size() == 4 and absf(r.size.y - tall) < 0.01:   # a whole stripe, not one the part's end cuts short
					starts.append(r.position.x)
					wide = r.size.x - r.size.y * 0.5
					check(absf(wide - inks[kind][2] * k) < 0.02, "%s at %.1f: a stripe is %.2f px wide" % [kind, k, wide])
			check(starts.size() >= 4, "%s at %.1f: it is striped (%d whole stripes)" % [kind, k, starts.size()])
			for i in range(1, starts.size()):
				check(absf(starts[i] - starts[i - 1] - Kit.px(8, k)) < 0.02, "%s at %.1f: a stripe every %d px" % [kind, k, Kit.px(8, k)])
			check(wide < Kit.px(8, k) - 1.0, "%s at %.1f: the ground shows between the stripes" % [kind, k])
	var plain := _pieces({"code": WEDGE, "left": 0.5, "patch": 0.2})
	check(_only(plain, "left")[0].col == Kit.colour(&"hull") and _only(plain, "patch")[0].col == Kit.colour(&"good"), "solid is the hull's ivory and a patch is green")
	check(_only(plain, "flag").is_empty(), "no diamond without the flag")
	var low := _pieces({"code": WEDGE, "left": 0.2, "tone": &"danger", "flag": true})
	check(_only(low, "left")[0].col == Kit.colour(&"danger"), "the tone colours the solid part")
	var flag := _only(low, "flag")
	check(flag.size() == 2 and flag[1].tex == null and flag[1].col == Kit.colour(&"act_core"), "the flagship has its diamond, not cut by the outline")
	check(flag.size() == 2 and _bounds(flag[0].points).position.x >= 0.0 and _bounds(flag[0].points).end.x < 170.0 * 0.2, "the diamond is at the stern and inside the gauge")
	sections += 1


func _draws() -> void:
	var stage := Control.new()
	stage.size = Vector2(1920, 1080)
	root.add_child(stage)
	var drawn := [0]
	var specs := []
	for code: String in [WEDGE, NO_ART, "H10_23", "B22_11"]:
		for part: Dictionary in [{"left": 0.004, "gone": 0.996}, {"left": 0.31, "patch": 0.12, "maybe": 0.2, "will": 0.17, "gone": 0.2, "flag": true},
				{"left": 0.997, "patch": 0.001, "maybe": 0.001, "gone": 0.001}, {}]:
			specs.append(part.merged({"code": code}))
	for k: float in SCALES:
		for width in [3, 5, 9, 17, 31, 44, 61, 97, 170, 283, 400]:
			var row := []
			for spec: Dictionary in specs:
				var g := _build(spec, Vector2(width, maxf(4.0, width * 0.36)), k)
				g.draw.connect(func() -> void: drawn[0] += 1)
				stage.add_child(g)
				row.append(g)
				for piece: Dictionary in g.pieces():
					var r := _bounds(piece.points)
					check(r.size.x > 0.5 and r.size.y > 0.5 and not Geometry2D.triangulate_polygon(piece.points).is_empty(),
						"%d px at %.1f: a piece of %s cannot be filled, %s" % [width, k, piece.kind, r.size])
			await process_frame
			await process_frame
			for g: Gauge in row:
				g.free()
	check(drawn[0] >= 11 * SCALES.size() * specs.size(), "every gauge was really drawn (%d draws)" % drawn[0])
	var spec: Dictionary = specs[1]
	Kit.force_reduce_motion = false
	var g := _build(spec)
	stage.add_child(g)
	check(g.mouse_filter == Control.MOUSE_FILTER_IGNORE, "a gauge never takes a click meant for the card under it")
	g.mouse_filter = Control.MOUSE_FILTER_PASS   # a screen that puts a hover on it
	var before := str(g.pieces())
	await process_frame
	await process_frame
	check(str(g.pieces()) == before and not g.is_processing(), "nothing moves on its own")
	Kit.force_reduce_motion = true
	g.setup(1.0, spec, Vector2(170, 61))
	await process_frame
	check(str(g.pieces()) == before, "Reduce Motion draws the same gauge")
	Kit.force_reduce_motion = null
	g.setup(1.0, {"code": WEDGE, "left": 0.5}, Vector2(170, 61))
	check(str(g.pieces()) != before, "new facts are a new drawing")
	check(g.mouse_filter == Control.MOUSE_FILTER_PASS, "an update keeps the hover a screen gave it")
	stage.free()
	sections += 1


func _teardown() -> void:
	check(not Gauge._areas.is_empty(), "the area table was kept")
	for code in Gauge._areas:
		check(code is String and Gauge._areas[code] is PackedFloat32Array, "%s: the kept table is plain numbers" % code)
	var tex := weakref(OrdersKit._sil[WEDGE])
	check(tex.get_ref() != null, "the wedge's texture is alive while the kit holds it")
	OrdersKit.clear_static()   # what both quit paths call
	await process_frame
	check(tex.get_ref() == null, "no texture outlives the kit's own cache")
	sections += 1
