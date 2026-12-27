extends SceneTree
# Issue 4779: the battle deck's painters (godot/ui/battle/deck_parts.gd). Headless Godot draws no picture, so each part is weighed by the
# marks it hands to the canvas. The figures here are written out again and never read from the painters.
#   1. ARCS: arc_spans answers as R._in_arc_angle for every letter at every half degree, and so does the wedge that is drawn.
#   2. LENGTH: at 100, 70, 40, 20 and 1% the bright line covers that share of the ellipse within 1%, clockwise from the top.
#   3. STATES: none, broken, cracking, held and full, and what each one draws. 1 point of 40 still shows.
#   4. DIAL: the ship, the target's place at every bearing, diamond or cross, and a hull with no outline.
#   5. RULER: the hexes in reach and past it, the target's column, 7 and 13 hexes.
#   6. BUTTONS: looks, glyphs, words and the switch.
#   7. BOX: every part and state stays inside its own box at 0.6, 1.0 and 2.2, and every filled piece can be filled.
#   8. DRAWS: every part really drawn, from less than a pixel up to twice its size.
#   9. QUIT: a game that quits straight after the first draw.
# From the first line to the last the engine logs no error.
# Run: godot --headless --path godot --script res://ui/battle/test/deck_parts_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const Parts := preload("res://ui/battle/deck_parts.gd")
const Rules := preload("res://rules/rules.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const OrdersKit := preload("res://ui/theme/orders_kit.gd")
const Caches := preload("res://render/static_caches.gd")
const HULL := "V16_37"
const NO_ART := "d1_no_such_hull"
const SCALES := [0.6, 1.0, 2.2]
const SHARES := [1.0, 0.7, 0.4, 0.2, 0.01]
const RINGS := [Vector2(53.5, 25.5), Vector2(36.5, 17.0), Vector2(53.5, 37.5), Vector2(130.0, 110.0)]   # a line hull, the smallest, the tallest, and one so long that 1% passes 6 px
const STATES := [&"aim", &"ready", &"off", &"range", &"arc", &"dim", &"dark", &"no_such_state"]
const LOOKS := [&"act", &"rest", &"on", &"off", &"no_such_look"]
const ARC_LETTERS := ["F", "S", "P", "T"]
const QUIT := "quit_after_the_first_draw"
const SECTIONS := 9

var fails := 0
var passed := 0
var sections := 0
var errors := Errors.new()


class Errors extends Logger:
	var lines := PackedStringArray()

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _notify: bool, type: int, _traces: Array[ScriptBacktrace]) -> void:
		if type != ERROR_TYPE_WARNING:
			lines.append("%s at %s:%d" % [rationale if rationale != "" else code, file, line])


class Stage extends Control:
	var paint: Callable
	var drawn := 0

	func _draw() -> void:
		paint.call(self)
		drawn += 1


func check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
	else:
		fails += 1
		print("FAIL: " + what)


func _initialize() -> void:
	if QUIT in OS.get_cmdline_user_args():
		_quit_child()
		return
	GUARD.arm(self, "deck_parts_check")
	OS.add_logger(errors)
	_run.call_deferred()


func _run() -> void:
	_arcs()
	_length()
	_states()
	_dial()
	_ruler()
	_buttons()
	_box()
	await _draws()
	_quit()
	for line in errors.lines:
		print("LOGGED: " + line)
	check(errors.lines.is_empty(), "the engine logs no error (got %d)" % errors.lines.size())
	check(sections == SECTIONS, "every section ran to its end (got %d of %d)" % [sections, SECTIONS])
	print("deck_parts_check: %s (%d passed, %d failures)" % ["PASS" if fails == 0 else "FAIL", passed, fails])
	quit(1 if fails > 0 else 0)


# ---------------------------------------------------------------- reading the marks
func _only(marks: Array, kind: String) -> Array:
	return marks.filter(func(m: Dictionary) -> bool: return m.kind == kind)


func _bounds(points: PackedVector2Array) -> Rect2:
	var out := Rect2(points[0], Vector2.ZERO)
	for p in points:
		out = out.expand(p)
	return out


func _long(line: PackedVector2Array) -> float:
	var sum := 0.0
	for i in range(1, line.size()):
		sum += line[i].distance_to(line[i - 1])
	return sum


# The point half way along a line.
func _middle(line: PackedVector2Array) -> Vector2:
	var left := _long(line) * 0.5
	for i in range(1, line.size()):
		var step := line[i].distance_to(line[i - 1])
		if step >= left:
			return line[i - 1].lerp(line[i], left / step)
		left -= step
	return line[-1]


# Where a mark leaves ink. A smoothed line fades over 1.25 px outside its width and is at half strength in the middle of that. A corner
# reaches further than the line's half width, up to 3 times, as Godot joins it.
func _ink(mark: Dictionary) -> Rect2:
	if mark.has("box"):
		return mark.box
	if mark.has("font"):
		return Rect2(mark.at.x, mark.at.y - mark.size * 0.74, mark.wide, mark.size * 0.76)   # capitals, on their line
	if not mark.has("w"):
		return _bounds(mark.points)
	var line: PackedVector2Array = mark.points
	var half: float = mark.w * 0.5 + 0.625
	var loop := line[0].is_equal_approx(line[-1])
	var out := Rect2(line[0], Vector2.ZERO)
	for i in line.size():
		var before := (line[i] - line[i - 1]).normalized() if i > 0 else ((line[0] - line[-2]).normalized() if loop else Vector2.ZERO)
		var after := (line[i + 1] - line[i]).normalized() if i < line.size() - 1 else ((line[1] - line[0]).normalized() if loop else Vector2.ZERO)
		var side := (before + after).normalized().orthogonal()
		var reach := half / clampf(absf(side.dot((before if before != Vector2.ZERO else after).orthogonal())), 1.0 / 3.0, 1.0)
		out = out.expand(line[i] + side * reach).expand(line[i] - side * reach)
	return out


func _whole_ink(marks: Array) -> Rect2:
	var out := _ink(marks[0])
	for mark: Dictionary in marks:
		out = out.merge(_ink(mark))
	return out


# The ellipse walked in 7200 steps of its own, clockwise from the top. [points, the length up to each]
func _walk(c: Vector2, r: Vector2) -> Array:
	var points := PackedVector2Array()
	var far := PackedFloat64Array()
	var sum := 0.0
	for i in 7201:
		var a := TAU * i / 7200.0
		points.append(c + Vector2(sin(a) * r.x, -cos(a) * r.y))
		if i > 0:
			sum += points[i].distance_to(points[i - 1])
		far.append(sum)
	return [points, far]


# ---------------------------------------------------------------- 1. arcs
func _arcs() -> void:
	var rules = Rules.new()
	var letters := [""]
	for i in 26:
		letters.append(String.chr(65 + i))
	for arc: String in letters:
		var off := 0
		for i in 721:
			var a := -180.0 + i * 0.5
			var inside := false
			for span: Array in Parts.arc_spans(arc):
				inside = inside or (a >= span[0] and a <= span[1])
			off += int(inside != bool(rules._in_arc_angle(a, arc)))
		check(off == 0, "arc '%s' covers the rules' bearings at every half degree (%d of 721 differ)" % [arc, off])
	check(ARC_LETTERS.all(func(arc: String) -> bool: return Parts.arc_spans(arc).size() == 1), "the four arcs of the game each have a span")
	var c := Vector2(300, 200)
	for state: StringName in STATES:
		for arc: String in ARC_LETTERS:
			var wedge := _only(Parts.dial_marks(c, 40.0, HULL, arc, null, state, 1.0), "wedge")
			check(wedge.size() == 1, "%s %s: one wedge" % [state, arc])
			var off := 0
			for i in 720:   # between the half degrees, so no point lies on an edge
				var a := -179.75 + i * 0.5
				off += int(Geometry2D.is_point_in_polygon(c + Vector2.from_angle(deg_to_rad(a)) * 25.0, wedge[0].points) != bool(rules._in_arc_angle(a, arc)))
			check(off == 0, "%s %s: the wedge drawn is the rules' arc (%d of 720 bearings differ)" % [state, arc, off])
			var want: Color = {&"aim": Color(Color("#ff8a3a"), 0.42), &"ready": Color(Color("#e8e4dc"), 0.30)}.get(state, Color(Color("#8c9aa8"), 0.16))
			check(wedge[0].cols[0].is_equal_approx(want), "%s %s: the wedge is %s (got %s)" % [state, arc, want, wedge[0].cols[0]])
	var port := _only(Parts.dial_marks(c, 40.0, HULL, "P", null, &"ready", 1.0), "wedge")
	check(_bounds(port[0].points).get_center().y < c.y - 10.0, "port is up, because the prow points right")
	sections += 1


# ---------------------------------------------------------------- 2. length
func _length() -> void:
	var c := Vector2(400, 300)
	for k: float in SCALES:
		for size: Vector2 in RINGS:
			var r := size * k
			var walk := _walk(c, r)
			var round_trip: float = walk[1][-1]
			for share: float in SHARES:
				var what := "%d by %d at %.1f, %d%%" % [size.x, size.y, k, share * 100]
				var lit := _only(Parts.ring_marks(c, r, share, k), "lit")
				check(lit.size() == 1, what + ": one bright line")
				if lit.size() != 1:
					continue
				var line: PackedVector2Array = lit[0].points
				var want := minf(1.0, maxf(share, 6.0 / round_trip))   # never under 6 px
				check(absf(_long(line) / round_trip - want) <= 0.01, "%s: it covers %.2f%% of the ring, asked %.2f%%" % [what, _long(line) / round_trip * 100, want * 100])
				check(_long(line) >= 5.95, "%s: at least 6 px show (%.2f)" % [what, _long(line)])
				check(line[0].distance_to(c - Vector2(0, r.y)) < 0.01, "%s: it starts at the top (%s)" % [what, line[0] - c])
				check(line[1].x > c.x, what + ": it runs clockwise")
				var last: Vector2 = walk[0][mini(7200, walk[1].bsearch(want * round_trip))]
				check(line[-1].distance_to(last) < 0.01 * round_trip, "%s: it ends where that share of the length ends" % what)
				var on := true
				for p in line:
					on = on and absf(((p - c) / r).length() - 1.0) < 0.002
				check(on, what + ": every point is on the ellipse")
				check(is_equal_approx(lit[0].w, 4.4 * k), "%s: it is 4.4 px wide at 1.0 (%.2f)" % [what, lit[0].w])
	var big: Array = _walk(c, RINGS[3])
	var one := _only(Parts.ring_marks(c, RINGS[3], 0.01, 1.0), "lit")
	check(absf(_long(one[0].points) / big[1][-1] - 0.01) < 0.0005, "1% of a long ring is 1% of it")
	check(Parts.ring_radii(Vector2(88, 34), 1.0) == Vector2(53.5, 25.5) and Parts.ring_radii(Vector2(176, 68), 2.0) == Vector2(107, 51), "the ring stands 9.5 and 8.5 px off the hull's box")
	sections += 1


# ---------------------------------------------------------------- 3. states
func _states() -> void:
	for row: Array in [[0, 0, &"none"], [5, 0, &"none"], [0, 40, &"broken"], [-2, 40, &"broken"], [1, 40, &"cracking"], [13, 40, &"cracking"], [34, 100, &"cracking"], [17, 50, &"cracking"],
			[14, 40, &"held"], [39, 40, &"held"], [40, 40, &"full"], [55, 40, &"full"]]:
		check(Parts.ring_state(row[0], row[1]) == row[2], "%d of %d is %s (got %s)" % [row[0], row[1], row[2], Parts.ring_state(row[0], row[1])])
	var c := Vector2(400, 300)
	for k: float in SCALES:
		var r := Vector2(53.5, 25.5) * k
		check(Parts.ring_marks(c, r, 0.0 / 0.0, k).is_empty(), "a hull with no shields has no ring and no shards")
		var cracks := {}
		for share: float in [1.0, 0.35, 0.34, 0.325, 0.2, 0.025]:
			var marks := Parts.ring_marks(c, r, share, k)
			var lines := _only(marks, "crack")
			check(lines.size() == (3 if share <= 0.34 else 0), "%.1f%% at %.1f: %d cracks" % [share * 100, k, lines.size()])
			check(_only(marks, "shard").is_empty() and _only(marks, "whole").size() == 1, "%.1f%% at %.1f: a faint whole ring and no shards" % [share * 100, k])
			check(_only(marks, "lit")[0].col == Color("#92b8e8"), "the line is glacier")
			for i in lines.size():
				check(lines[i].col == Color("#d9e7ff") and lines[i].points.size() == 4, "a crack is pale and jagged")
				check(not cracks.has(i) or cracks[i] == lines[i].points, "crack %d is in the same place at every share" % i)
				cracks[i] = lines[i].points
				var inside: bool = ((lines[i].points[-1] - c) / r).length() < 0.99
				check(inside and ((lines[i].points[0] - c) / r).length() > 1.01, "crack %d runs right across the line" % i)
		var broken := Parts.ring_marks(c, r, 0.0, k)
		check(broken.size() == 8 and _only(broken, "shard").size() == 8, "0 of 40 at %.1f: eight shards and no line (%d)" % [k, broken.size()])
		var walk: PackedVector2Array = _walk(c, r)[0]
		for shard: Dictionary in broken:
			var middle := _middle(shard.points)
			var near := INF
			for i in range(0, walk.size(), 8):
				near = minf(near, walk[i].distance_to(middle))
			check(((middle - c) / r).length() > 1.0 and near > 2.8 * k and near < 6.2 * k, "a shard has drifted 3 to 6 px out (%.1f at %.1f)" % [near, k])
			check(shard.col == Color("#6d809d"), "a shard is dull")
		check(str(broken) == str(Parts.ring_marks(c, r, 0.0, k)), "the shards lie in fixed places")
		var quiet := Parts.ring_marks(c, r, 0.7, k, true)
		check(_only(quiet, "lit")[0].col == Color("#5d7698") and _only(quiet, "lit")[0].points == _only(Parts.ring_marks(c, r, 0.7, k), "lit")[0].points, "a ship that has acted has the same line, dull")
	# One ship's own figures: the ring is 13 of 40 shield, whatever its hull is.
	var ship := {"hp": 135.0, "max": 198.0, "shp": 13.0, "shMax": 40.0}
	var shown := _long(_only(Parts.ring_marks(c, Vector2(53.5, 25.5), ship.shp / ship.shMax, 1.0), "lit")[0].points) / float(_walk(c, Vector2(53.5, 25.5))[1][-1])
	check(absf(shown - 0.325) < 0.01, "the ring shows the shield's 32.5%% and not the hull's 68.2%% (%.1f%%)" % (shown * 100))
	sections += 1


# ---------------------------------------------------------------- 4. the dial
func _dial() -> void:
	var c := Vector2(300, 200)
	for r: float in [12.9, 16.5, 19.5, 21.5, 47.3]:
		var k := r / 21.5
		var ship: Dictionary = _only(Parts.dial_marks(c, r, HULL, "F", null, &"ready", k), "ship")[0]
		var box := _bounds(ship.points)
		check(absf(box.size.x - r * 1.1) < 0.01 and box.get_center().distance_to(c) < 0.01, "the ship is 1.1 r long, in the middle")
		check(ship.tex == OrdersKit.silhouette(HULL) and absf(box.size.x / box.size.y - ship.tex.get_width() / float(ship.tex.get_height())) < 0.01, "it is the hull's own outline, not stretched")
		for i in ship.points.size():
			check(ship.uv[i].distance_to((ship.points[i] - box.position) / box.size) < 0.001, "the outline is not mirrored, so its prow is right")
		for code: String in [NO_ART, ""]:
			var bar := _only(Parts.dial_marks(c, r, code, "F", null, &"ready", k), "ship")
			check(bar.size() == 1 and bar[0].tex == null and bar[0].points.size() == 8, "'%s' at %.1f: a bar with four cut corners, never a blank" % [code, r])
			if bar.is_empty() or bar[0].points.size() != 8:
				continue
			var slants := 0
			for i in 8:
				var edge: Vector2 = (bar[0].points[i] - bar[0].points[i - 1]).abs()
				slants += int(edge.x > 0.01 and edge.y > 0.01 and absf(rad_to_deg(edge.angle()) - 60.0) < 0.5)
			check(slants == 4, "'%s' at %.1f: the corners are cut at 60 degrees (%d)" % [code, r, slants])
		for state: StringName in STATES:
			var dashes := _only(Parts.dial_marks(c, r, HULL, "P", null, state, k), "dash").size()
			check((dashes >= 8) == (state == &"arc") and _only(Parts.dial_marks(c, r, HULL, "P", null, state, k), "rim").size() == int(state != &"arc"), "%s: only out of arc has a dashed rim (%d dashes)" % [state, dashes])
			for none in [null, NAN]:
				check(Parts.dial_marks(c, r, HULL, "P", none, state, k).all(func(m: Dictionary) -> bool: return not (m.kind.begins_with("target") or m.kind.begins_with("cross"))), "%s: no target, no diamond" % state)
			for bearing in [0, 0.0, 45.0, 60.5, 90.0, 150.0, 180.0, -180.0, -90.0, -45.0, 270.0, 315.0, -300.5]:
				var marks := Parts.dial_marks(c, r, HULL, "F", bearing, state, k)
				var diamond := _only(marks, "target")
				var cross := _only(marks, "cross")
				var in_arc: bool = cos(deg_to_rad(bearing)) >= cos(deg_to_rad(60.5)) - 0.000001   # so 315 is 45 to port
				var bears: bool = state in [&"aim", &"ready", &"off"] or (in_arc and not state in [&"arc", &"range"])
				check(diamond.size() == int(bears) and cross.size() == (0 if bears else 2), "%s at %s degrees: %s (%d diamond, %d cross)" % [state, bearing, "a diamond" if bears else "a cross", diamond.size(), cross.size()])
				if diamond.size() != int(bears) or (not bears and cross.is_empty()):
					continue
				var at := _bounds(diamond[0].points if bears else cross[0].points).get_center()
				var want := c + Vector2(cos(deg_to_rad(bearing)), sin(deg_to_rad(bearing))) * 0.74 * r
				check(at.distance_to(want) < 0.02, "%s at %s degrees: it stands at 74%% of the radius (%s off)" % [state, bearing, at - want])
				if bears:
					check((diamond[0].cols[0] == Color("#ff8a3a")) == (state == &"aim"), "%s: only an aimed gun's target is filled with ember" % state)
					check(_bounds(diamond[0].points).size.x >= 3.4 * k, "%s at %.1f: the diamond can be seen (%.1f px)" % [state, r, _bounds(diamond[0].points).size.x])
	sections += 1


# ---------------------------------------------------------------- 5. the ruler
func _strip(n: int, w: float) -> Dictionary:
	return {"n": n, "w": w, "h": w / 0.8660254, "figures": w >= 18.0}


func _ruler() -> void:
	var at := Vector2(128, 40)
	var faces := {&"off": Color("#2a323c"), &"dark": Color("#1b2129"), &"aim": Color("#e8e4dc"), &"ready": Color("#e8e4dc"), &"range": Color("#e8e4dc")}
	for k: float in SCALES:
		for n: int in [7, 13]:
			var strip := _strip(n, (23.4 if n == 7 else 11.0) * k)
			for state: StringName in STATES:
				for reach: int in [0, 1, 5, n, n + 3]:
					for target: int in [0, 1, 4, 6, n, n + 2]:
						var what := "%s, %d hexes, reach %d, target %d at %.1f" % [state, n, reach, target, k]
						var marks := Parts.ruler_marks(at, strip, reach, target, state, k)
						var fires := _only(marks, "fires")
						var lit := _only(marks, "in")
						var hits := state == &"aim" and target >= 1 and target <= mini(reach, n)
						check(lit.size() + fires.size() == mini(reach, n) and _only(marks, "past").size() == n - mini(reach, n), what + ": the hexes in reach and past it")
						check(fires.size() == int(hits), what + ": an ember hex only where this gun fires")
						check(lit.all(func(m: Dictionary) -> bool: return m.cols[0] == faces.get(state, Color("#4c5662"))), what + ": the hexes in reach have the state's own face")
						var mark := _only(marks, "target")
						check(mark.size() == int(target >= 1 and target <= n), what + ": the target's hex is marked when the strip has it")
						if mark.size() == 1:
							var x: float = at.x + (target - 0.5) * strip.w + (target - 1) * 3.0 * k
							check(_bounds(mark[0].points).get_center().distance_to(Vector2(x, at.y)) < 0.02, what + ": it is in its own column")
							check(Parts.hex_at(at, strip, target, k).distance_to(Vector2(x, at.y)) < 0.01, what + ": the notch has the same place")
							check(mark[0].col == (Color("#ffd2ae") if hits else Color("#d08a5a")), what + ": its edge says if the gun fires")
						if hits and fires.size() == 1 and mark.size() == 1:
							check(fires[0].cols[0] == Color("#ff8a3a") and _bounds(fires[0].points).get_center().distance_to(_bounds(mark[0].points).get_center()) < 0.01, what + ": the ember hex is the target's")
	var hex := Parts.hexagon(Vector2(10, 20), 8.0)
	check(hex.size() == 6 and hex[0].distance_to(Vector2(10, 12)) < 0.01 and absf(_bounds(hex).size.x - 8.0 * sqrt(3.0)) < 0.01 and absf(_bounds(hex).size.y - 16.0) < 0.01, "a hex stands on its point, as on the board")
	sections += 1


# ---------------------------------------------------------------- 6. the buttons
func _buttons() -> void:
	var c := Vector2(200, 200)
	var font := GS.sheet_name()
	var embers := {}
	for k: float in SCALES:
		for look: StringName in LOOKS:
			for row: Array in [["hex", 38.0, "reticle"], ["hex", 29.0, "brace"], ["hex", 18.0, "turn_left"], ["coin", 29.0, "fire_effect"], ["disc", 53.0, "check"]]:
				var r: float = row[1] * k
				var what := "%s %s, radius %d at %.1f" % [row[0], look, row[1], k]
				var marks := Parts.button_marks(StringName(row[0]), c, r, row[2], look, k, "End ship" if row[0] == "disc" else "", font)
				var face: PackedColorArray = _only(marks, "face")[0].cols
				var icon := _only(marks, "icon")
				check(icon.size() == 1 and icon[0].box.size.x >= 20.0 * k - 0.01, "%s: a glyph of 20 px or more" % what)
				check(icon.size() == 1 and icon[0].tex != null and icon[0].tex.get_width() > 1, "%s: the glyph is a real one" % what)
				for shade in [face[0], face[face.size() / 2]]:   # the top of the face and its foot
					check(Kit.contrast(icon[0].col, shade) >= 4.5, "%s: the glyph and words read %.1f to 1" % [what, Kit.contrast(icon[0].col, shade)])
				if face[0].is_equal_approx(Color("#ffa050")):
					embers["%s %s" % [row[0], look]] = true
				var words := _only(marks, "words")
				check(words.size() == int(row[0] == "disc"), what + ": only the disc has words")
				if words.size() == 1:
					check(words[0].words == "END SHIP" and words[0].size >= 17.0 * k - 1.0, "%s: capitals of 17 px or more (%d)" % [what, words[0].size])
	check(embers.keys() == ["hex act", "disc act"], "only the next action has an ember face (%s)" % str(embers.keys()))
	for icon in ["", "d1_no_such_glyph"]:
		check(_only(Parts.button_marks(&"hex", c, 29.0, icon, &"rest", 1.0), "icon").is_empty(), "'%s': an empty hex and no blank picture" % icon)
	check(_only(Parts.button_marks(&"disc", c, 53.0, "check", &"rest", 1.0, "End ship", null), "words").is_empty(), "no font, no words and no fault")
	for words: String in ["End ship", "End turn", "End activation now", "I"]:
		for r: float in [30.0, 53.0, 116.6]:
			var mark: Dictionary = _only(Parts.button_marks(&"disc", c, r, "check", &"rest", r / 53.0, words, font), "words")[0]
			var ink := _ink(mark)
			for corner: Vector2 in [ink.position, ink.end, Vector2(ink.position.x, ink.end.y), Vector2(ink.end.x, ink.position.y)]:
				check(corner.distance_to(c) < r - 2.0 * r / 53.0, "'%s' stays inside a disc of %d (%.1f)" % [words, r, corner.distance_to(c)])
			check(absf(ink.get_center().x - c.x) < 0.6, "'%s' is in the middle" % words)
	for size: Vector2 in [Vector2(34, 18), Vector2(20.4, 10.8), Vector2(74.8, 39.6)]:
		var box := Rect2(Vector2(50, 60), size)
		for on in [true, false]:
			var marks := Parts.switch_marks(box, on, size.x / 34.0)
			var knob := _bounds(_only(marks, "knob")[0].points)
			check((knob.get_center().x > box.get_center().x) == on and _bounds(_only(marks, "slot")[0].points).encloses(knob), "the knob is on the %s, inside its slot" % ("right" if on else "left"))
			check((_only(marks, "slot_edge")[0].col == Color("#ff8a3a")) == on, "only a switch that is on is ember")
	sections += 1


# ---------------------------------------------------------------- 7. the box
# Every part in every state at one scale: [what, its box, its marks]
func _every(k: float) -> Array:
	var out := []
	var c := Vector2(500, 400)
	for size: Vector2 in RINGS.slice(0, 3):
		for share: float in SHARES + [0.34, 0.025, 0.0]:
			for quiet in [false, true]:
				var r := size * k
				out.append(["ring of %d by %d at %.1f%%" % [size.x, size.y, share * 100], Rect2(c - r, r * 2.0).grow_individual(4 * k, 8 * k, 4 * k, 8 * k), Parts.ring_marks(c, r, share, k, quiet)])
	for r: float in [21.5 * k, 19.5 * k, 16.5 * k]:
		for state: StringName in STATES:
			for arc: String in ARC_LETTERS:
				for bearing in [null, 0.0, 30.0, 45.0, 90.0, 135.0, 180.0, -180.0, -90.0, -61.0]:
					for code: String in [HULL, NO_ART]:
						out.append(["dial of %.1f, %s %s %s" % [r, state, arc, bearing], Rect2(c - Vector2(r, r), Vector2(r, r) * 2.0), Parts.dial_marks(c, r, code, arc, bearing, state, k)])
	for n: int in [7, 13]:
		var strip := _strip(n, (23.4 if n == 7 else 11.0) * k)
		for state: StringName in STATES:
			for target: int in [0, 1, n, n + 1]:
				out.append(["ruler of %d, %s, target %d" % [n, state, target], Rect2(c.x, c.y - strip.h * 0.5, strip.w * n + 3.0 * k * (n - 1), strip.h), Parts.ruler_marks(c, strip, 5, target, state, k)])
	for look: StringName in LOOKS:
		for row: Array in [[&"hex", 38.0, "reticle"], [&"hex", 29.0, "brace"], [&"hex", 18.0, "turn_right"], [&"coin", 29.0, "fire_effect"], [&"disc", 53.0, "check"]]:
			var r: float = row[1] * k
			out.append(["%s of %d, %s" % [row[0], row[1], look], Rect2(c - Vector2(r, r), Vector2(r, r) * 2.0), Parts.button_marks(row[0], c, r, row[2], look, k, "End turn", GS.sheet_name())])
	for on in [true, false]:
		var box := Rect2(c, Vector2(34, 18) * k)
		out.append(["switch", box, Parts.switch_marks(box, on, k)])
	return out


func _box() -> void:
	for k: float in SCALES:
		for part: Array in _every(k):
			var ink := _whole_ink(part[2])
			var room: Rect2 = part[1]
			check(room.grow(0.01).encloses(ink), "%s at %.1f: it stays inside %s (its ink is %s)" % [part[0], k, room, ink])
			for mark: Dictionary in part[2]:
				if mark.has("cols"):
					check(not Geometry2D.triangulate_polygon(mark.points).is_empty() and minf(_bounds(mark.points).size.x, _bounds(mark.points).size.y) > 0.5, "%s at %.1f: its %s can be filled" % [part[0], k, mark.kind])
	sections += 1


# ---------------------------------------------------------------- 8. really drawn
# Every painter through its own name, at one place, one size and one scale. u is the size of a gun's dial.
static func paint_all(ci: CanvasItem, at: Vector2, u: float, k: float) -> void:
	var font := GS.sheet_name()
	for share: float in SHARES + [0.34, 0.025, 0.0, NAN, -1.0, 3.0]:
		Parts.ring(ci, at, Vector2(2.5, 1.2) * u, share, k, share == 0.2)
	for state: StringName in STATES:
		for arc: String in ARC_LETTERS + ["", "Q"]:
			for bearing in [null, 180.0, -180.0, 30.0]:
				Parts.dial(ci, at, u, HULL if arc != "S" else NO_ART, arc, bearing, state, k)
		for n: int in [0, 1, 7, 13]:
			Parts.ruler_row(ci, at, {"n": n, "w": u, "h": u / 0.8660254, "figures": true}, 5, 4, state, k)
	for look: StringName in LOOKS:
		Parts.order_hex(ci, at, u * 1.7, "reticle", look, k)
		Parts.coin(ci, at, u * 1.4, "fire_effect", look, k)
		Parts.disc(ci, at, u * 2.4, "End ship", look, font, k)
	Parts.order_hex(ci, at, u, "", &"rest", k)
	Parts.disc(ci, at, u, "", &"rest", null, k)
	for on in [true, false]:
		Parts.switch_mark(ci, Rect2(at, Vector2(1.6, 0.84) * u), on, k)


func _draws() -> void:
	root.size = Vector2i(1920, 1080)
	for k: float in SCALES + [0.0]:
		for u: float in [0.0, 0.05, 0.3, 0.6, 0.9, 1.3, 1.9, 2.7, 4.1, 6.5, 9.7, 13.0, 21.5, 43.0]:
			var stage := Stage.new()
			stage.paint = func(ci: CanvasItem) -> void: paint_all(ci, Vector2(300.3, 200.7), u, k)
			root.add_child(stage)
			await process_frame
			await process_frame
			check(stage.drawn >= 1, "size %.2f at %.1f was really drawn" % [u, k])
			stage.free()
	sections += 1


# ---------------------------------------------------------------- 9. a quit straight after the first draw
func _quit() -> void:
	var out := []
	var code := OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--log-file", ProjectSettings.globalize_path("user://deck_parts_quit.log"),
		"--script", get_script().resource_path, "--", QUIT], out, true)
	var lines := "".join(out).split("\n")
	check(code == 0 and Array(lines).any(func(line: String) -> bool: return line.begins_with("QUIT_AFTER_DRAW 1")), "the game drew once, then quit (exit %d)" % code)
	var bad := Array(lines).filter(func(line: String) -> bool: return line.contains("ERROR") or line.contains("leaked") or line.contains("still in use"))
	check(bad.is_empty(), "it leaves with no error and nothing leaked (%d) %s" % [bad.size(), "" if bad.is_empty() else bad[0]])
	sections += 1


func _quit_child() -> void:
	var stage := Stage.new()
	stage.paint = func(ci: CanvasItem) -> void:
		paint_all(ci, Vector2(300, 200), 21.5, 1.0)
		print("QUIT_AFTER_DRAW 1")
		stage.queue_free()
		Caches.clear_all()   # what both of the game's quit paths call
		quit()
	root.add_child(stage)
