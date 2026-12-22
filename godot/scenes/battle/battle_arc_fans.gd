extends RefCounted
# Issue 4242 (Option B1 of issue 4239): battle.gd's firing-arc fans, moved here unchanged: the fans under the selected
# ship (one per ready gun), the hovered gun's exact legal sector (issue 3999), the inspected enemy's arcs (issue 1446),
# and the reach-cell outlines a two-hex ship's fans run along (R497). Board drawing only (RULEBOOK 6.9a keeps code for
# board lines); nothing here reads or changes the rules beyond the view model it is handed.
#
# A leaf module: it never preloads battle.gd and holds no static state (no static var, so nothing for
# static_caches.gd to clear). Functions that read or keep the battle's state (its fan nodes, the per-battle reach caches
# and the shared fan-edge material) take the battle node as b, read duck-typed, so that state and its lifetime stay on
# the battle. battle.gd keeps thin facades under the old names for the checks that call them (_fans, _enemy_fans,
# _fan_edge, _focused_edge, _cell_links, _hex_steps, _ready_next, focus_span, ARC_SPAN).

const Board := preload("res://render/board.gd")

const FAN_DIM_ALPHA := 0.16        # issue 3999: the other fans while one weapon row is hovered
const ARC_SPAN := {"F": [-60.5, 60.5], "S": [29.5, 150.5], "P": [-150.5, -29.5]}
# Issue 3999 (hybrid, from Arm B): Swivel Arc Mounts (fx chaser, rules chaserArc / _wide_fixed_arc) widen a fixed mount:
# fore to 90 each side, a flank toward the bow only (its aft edge stays). Only the hovered gun's exact sector uses it;
# the all-guns overview keeps ARC_SPAN.
const FOCUS_WIDE := {"F": [-90.5, 90.5], "S": [-0.5, 150.5], "P": [-150.5, 0.5]}


# Issue 3999: the bearings (fan frame: bow 0, starboard +) a hovered gun may fire on, as the rules test them: its arc
# (inArc), all round for a turret arc, or the wide arc under Swivel Arc Mounts for a fixed (non-turret) mount. [] when the
# arc is not one the rules know.
static func focus_span(arc: String, kind: String, chaser: bool) -> Array:
	if arc == "T":
		return [-180.0, 180.0]
	if not ARC_SPAN.has(arc):
		return []
	return FOCUS_WIDE[arc] if chaser and kind != "turret" else ARC_SPAN[arc]


static func _fans(b, id: String, host: Node3D = null) -> void:
	var ru = b.VU.get(id) if id != "" else null
	var k := ""
	# Issue 3999: the deck's hovered weapon row (_hover_gun) draws its own fan at full strength and dims the others (or
	# hides them when the arcs toggle is off). It only counts when that gun is a ready, aimable gun. The hovered fan is the
	# exact legal sector (hybrid, from Arm B): every hex the rules let that gun fire on, outlined along the hex edges from the
	# ship or its ghost (focus_span, _focused_edge); the dimmed overview fans keep their shape.
	var focus := -1
	var span: Array = []
	if ru != null:
		k = "%s|%d|%d|%d|%s" % [id, int(ru["q"]), int(ru["r"]), int(ru["facing"]), str(host.get_instance_id()) + str(host.position) + str(host.rotation.y) if host != null else ""]
		for w in ru["weapons"]:
			k += "1" if w["ready"] else "0"
			if int(w.get("i", -2)) == b._hover_gun and w["ready"] and w["kind"] != "flak":
				span = focus_span(str(w["arc"]), str(w["kind"]), b._chaser(id))
				if not span.is_empty():
					focus = b._hover_gun
		k += "|h%d|%s|%s" % [focus, "a" if b.arcs_on else "", str(span)]
	# Issue 4302: with an enemy pinned, the guns that cannot bear on it from here fade to the same 0.16 as the overview fans
	# behind a hovered gun. A hovered gun still leads: then every other fan is dim already.
	var quiet: Array = b._guns_off_pinned(id) if ru != null and focus < 0 else []
	k += "|q%s" % str(quiet)
	if k == b.fan_key:
		return
	b.fan_key = k
	b.fan_shown = []
	b.fan_focus = -1
	if b.fan_root != null:
		if is_instance_valid(b.fan_root):
			b.fan_root.queue_free()
		b.fan_root = null
	if ru == null or not b.views.has(id):
		return
	b.fan_root = Node3D.new()
	(host if host != null else b.views[id]).add_child(b.fan_root)
	b.fan_root.position = Vector3(b._foot_x(id), -0.35, 0.0)   # R497: arcs are measured from a two-hex ship's footprint centre
	var done := {}
	var order: Array = (ru["weapons"] as Array).duplicate()
	if focus >= 0:
		# the hovered gun first, so a gun sharing its arc and range never claims that fan dimmed
		order.sort_custom(func(a, b) -> bool: return int(a.get("i", -1)) == focus and int(b.get("i", -1)) != focus)
	elif not quiet.is_empty():
		# a gun that bears first, so one sharing its arc and range never claims that fan dimmed
		order.sort_custom(func(a, b) -> bool: return not quiet.has(int(a.get("i", -1))) and quiet.has(int(b.get("i", -1))))
	b.fan_focus = focus
	for w in order:
		var arc := str(w["arc"])
		var hovered := focus >= 0 and int(w.get("i", -1)) == focus
		if not w["ready"] or w["kind"] == "flak" or (not ARC_SPAN.has(arc) and not hovered):
			continue
		var dim := (focus >= 0 and not hovered) or quiet.has(int(w.get("i", -1)))
		if dim and not b.arcs_on:
			continue
		if hovered:
			# a gun sharing its overview arc and range never adds that fan dimmed under the exact one
			done["%s%d" % [arc, int(float(w["range"]) * b.board.HW + 0.5)]] = true
			b.fan_shown.append({"i": focus, "dim": false, "exact": true, "span": span, "range": int(w["range"])})
			b.fan_root.add_child(_focused_edge(b, int(w["range"]), b._foot_x(id) > 0.0, span))
			continue
		var rad: float = float(w["range"]) * b.board.HW + 0.5
		var reach := _cell_reach(b, b._foot_x(id), int(w["range"]))   # R497: the sides stop at the last legal hex
		var cells := _cell_rim(b, b._foot_x(id), int(w["range"]))     # R497: the rim runs along the legal cells' outer edges
		var dk := "%s%d" % [arc, int(rad)]
		if done.has(dk):
			continue
		done[dk] = true
		b.fan_shown.append({"i": int(w.get("i", -1)), "dim": dim})
		var col: Color = {"lance": Color(1.0, 0.45, 0.3), "torp": Color(1.0, 0.75, 0.3), "gauss": Color(0.5, 1.0, 0.6)}.get(str(w["kind"]), Color(1.0, 0.62, 0.3))
		# F1: the edge only. Even a 4.5% fill washed half the board tan: it blends in linear light over a near-black board,
		# which the tonemapper lifts to about a quarter brightness. --arc-fill brings the fill back for comparisons.
		if b.args.has("arc-fill"):
			b.fan_root.add_child(_fan_mesh(b, ARC_SPAN[arc][0], ARC_SPAN[arc][1], rad, col, cells))
		b.fan_root.add_child(_fan_edge(b, ARC_SPAN[arc][0], ARC_SPAN[arc][1], rad, col, 0.55, FAN_DIM_ALPHA if dim else 0.75, null, reach, cells))


# Issue 1446: the inspected enemy's gun arcs, one quiet bone outline per arc and range (line_style "arc_enemy", R362),
# under the enemy ship, so you can see which of its sides you would be standing in. A gun counts when it will be ready in
# the enemy's next turn (the rules clear "fired" and take one off reload and offline when that turn starts), which is
# what you are planning against. Flak never shows (as your own).
static func _enemy_fans(b, id: String) -> void:
	var ru = b.VU.get(id) if id != "" else null
	var k := ""
	if ru != null and b.views.has(id):
		k = "%s|%d|%d|%d|" % [id, int(ru["q"]), int(ru["r"]), int(ru["facing"])]
		for w in ru["weapons"]:
			k += "1" if _ready_next(w) else "0"
	if k == b.efan_key:
		return
	b.efan_key = k
	if b.efan_root != null:
		if is_instance_valid(b.efan_root):
			b.efan_root.queue_free()
		b.efan_root = null
	if k == "":
		return
	b.efan_root = Node3D.new()
	b.efan_root.name = "EnemyArcs"
	b.views[id].add_child(b.efan_root)
	b.efan_root.position = Vector3(b._foot_x(id), -0.36, 0.0)   # R497: from the footprint centre, as the rules measure arcs
	var col: Color = Board.LS.ROLE["arc_enemy"]
	var done := {}
	# the fans stop at the board edge (a long gun's range ran out over open space in the PC pictures)
	var xf: Transform3D = b.efan_root.global_transform
	var keep := func(v: Vector3) -> bool:
		var h: Vector2i = b.board.world_hex(xf * v)
		return b.board.on_board(h.x, h.y)
	for w in ru["weapons"]:
		var arc := str(w["arc"])
		if not _ready_next(w) or w["kind"] == "flak" or not ARC_SPAN.has(arc):
			continue
		var rad: float = float(w["range"]) * b.board.HW + 0.5
		var dk := "%s%d" % [arc, int(rad)]
		if done.has(dk):
			continue
		done[dk] = true
		b.efan_root.add_child(_fan_edge(b, ARC_SPAN[arc][0], ARC_SPAN[arc][1], rad, col, 0.4, col.a, keep, _cell_reach(b, b._foot_x(id), int(w["range"])), _cell_rim(b, b._foot_x(id), int(w["range"]))))   # R497: rim along the legal cells' edges


static func _ready_next(w: Dictionary) -> bool:
	return float(w["cd"] if w.get("cd") != null else 0) <= 1.0 and float(w["off"] if w.get("off") != null else 0) <= 1.0


# R497 (Artoo and Codex sol on PR 2508): a two-hex ship's guns reach range hexes from the nearer of its stern and bow,
# counted in hexes as the rules count them. Its fan's rim is the outer edge of those legal cells: along each bearing from
# the footprint centre (the fan's frame, bow +X) the rim stands where the ray first leaves the cells. The cell edges are
# traced once per range (Artoo on PR 2508: no marching in the overlay refresh); the hex grid looks the same from every
# facing, so one outline in the fan's own frame serves every two-hex ship, and each bearing's answer is kept too.
# One-hex ships (foot 0) keep the plain range circle: an empty Callable.
const _CELL_DIRS := [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, -1)]


static func _cell_reach(b, foot: float, rng: int) -> Callable:
	if foot <= 0.0:
		return Callable()
	if not b._reach_edges.has(rng):
		b._reach_edges[rng] = _cell_outline(b, rng)
		b._reach_memo[rng] = {}
	var edges: PackedVector2Array = b._reach_edges[rng]
	var memo: Dictionary = b._reach_memo[rng]
	# off: a start point off the centre (the fan sides run half a hex outside the arc line); the ray runs along t from it
	return func(t: float, off: Vector3) -> float:
		var k := Vector3(snappedf(t, 0.00001), off.x, off.z)
		if memo.has(k):
			return memo[k]
		var d := _ray_exit(edges, Vector2(off.x, off.z), Vector2(cos(t), sin(t)))
		memo[k] = d
		return d


# Issue 3999 (hybrid, from Arm B): the hovered gun's exact legal sector, outlined along hex edges. Its cells are every hex
# within range (from the nearer footprint hex of a two-hex ship) whose centre bears inside span from the footprint centre,
# the rules' own range and arc tests (hdist, inArc or chaserArc), joined through the ship's own hexes; the stroke runs all
# round that outline (no wedge clip, so the sides are hex edges too). Traced once per range, footprint and span; each
# hover only builds the mesh. wave2a_hud_check holds every cell centre against the rules.
static func _focused_edge(b, rng: int, two: bool, span: Array) -> MeshInstance3D:
	var key := Vector4(rng, 1 if two else 0, float(span[0]), float(span[1]))
	if not b._reach_edges.has(key):
		b._reach_edges[key] = _cell_outline(b, rng, two, span, key)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_cell_rim_tris(b, st, b._reach_edges[key], key, -180.0, 180.0, 0.55, Color(b.EMBER_3D, 0.75), null)
	return _edge_mesh(b, st)


# The outer edges of the cells within rng of a stern at (0,0) or a bow at (1,0), in the fan's frame. Each edge between a
# legal cell and an illegal neighbour runs between the two corners it shares, a corner being the middle of three cells;
# the third entry of each triple points from the edge into its legal cell.
# Sol round 6: a corner is known by the three cells that meet there (sorted), never by its world position, and its point
# is worked out once from the grid alone (no board offset), so the two edges that share it get the same key and point.
# two: a two-hex footprint (stern at the grid origin, bow at (1,0), the frame's origin half way); else one hex at the
# origin. span: the legal bearings in degrees ([] for every bearing, the overview's range outline). focus_key: the cache key
# a focused outline is kept under (the overview keeps rng).
static func _cell_outline(b, rng: int, two := true, span := [], focus_key = null) -> PackedVector2Array:
	var ref := func(h: Vector2i) -> Vector2:   # the fan frame: stern (0,0) and bow (1,0) either side of the origin on +x
		var p := Vector2(b.board.HW * (float(h.x) + float(h.y) / 2.0), 1.5 * b.board.HS * float(h.y))
		return Vector2(p.x - b.board.HW * 0.5, p.y) if two else p
	var inside := func(h: Vector2i) -> bool:
		if h == Vector2i.ZERO or (two and h == Vector2i(1, 0)):
			return true   # the ship's own hexes join the sector's sides through the footprint
		if not (_cell_in(h, rng) if two else _hex_steps(h, Vector2i.ZERO) <= rng):
			return false
		if span.is_empty() or float(span[1]) - float(span[0]) >= 360.0:
			return true   # all round: no bearing test (rad_to_deg(PI) can land a hair past 180 and drop the hexes dead astern)
		var bearing := rad_to_deg((ref.call(h) as Vector2).angle())
		return bearing >= float(span[0]) and bearing <= float(span[1])
	var corner_at := {}
	var keys: Array = []
	var out := PackedVector2Array()
	for q in range(-rng - 1, rng + 3):
		for r in range(-rng - 1, rng + 2):
			var h := Vector2i(q, r)
			if not inside.call(h):
				continue
			for i in 6:
				var n: Vector2i = h + _CELL_DIRS[i]
				if inside.call(n):
					continue
				for m in [h + _CELL_DIRS[(i + 5) % 6], h + _CELL_DIRS[(i + 1) % 6]]:
					var trio: Array = [h, n, m]
					trio.sort()
					var k := "%s|%s|%s" % trio
					if not corner_at.has(k):
						corner_at[k] = (ref.call(trio[0]) + ref.call(trio[1]) + ref.call(trio[2])) / 3.0
					out.append(corner_at[k])
					keys.append(k)
				out.append((ref.call(h) - ref.call(n)).normalized())
	var key = rng if focus_key == null else focus_key
	b._reach_ckeys[key] = keys
	b._reach_links.erase(key)
	return out


# The outline a two-hex fan's rim is drawn along (empty for a one-hex ship, which keeps the range circle).
static func _cell_rim(b, foot: float, rng: int) -> PackedVector2Array:
	if foot <= 0.0:
		return PackedVector2Array()
	_cell_reach(b, foot, rng)
	return b._reach_edges[rng]


# The part of edge a-b inside the bearings lo to lo + span (radians, fan frame), or empty. Outline edges are short beside
# the wedge, so an edge has at most one end outside it.
static func _clip_wedge(a: Vector2, b: Vector2, lo: float, span: float) -> Array:
	var fa := fposmod(atan2(a.y, a.x) - lo, TAU)
	var fb := fposmod(atan2(b.y, b.x) - lo, TAU)
	var ina := fa <= span
	var inb := fb <= span
	if ina and inb:
		return [a, b]
	if not ina and not inb:
		return []
	var f_out := fb if ina else fa
	var phi := lo if f_out > (span + TAU) * 0.5 else lo + span
	var dp := Vector2(cos(phi), sin(phi))
	var ca := dp.cross(a)
	var cb := dp.cross(b)
	var cut := a + (b - a) * (ca / (ca - cb))
	return [a, cut] if ina else [cut, b]


# R497 (sol rounds 4 and 5 on PR 2508): a two-hex fan's rim runs along the legal cells' outer edges, a stepped hex rim
# like the move-range outline, never a chord across a corner. The stroke sits inside the legal cells (from a hair in to w
# in) as one connected strip: neighbouring edges meet at a shared mitred corner, so there is no gap at an outer corner and
# no doubled patch at an inner one (the edge line blends additively). Each edge's piece is clipped to the arc's bearings;
# a piece the board clip drops leaves its gap open, never bridged.
static func _cell_links(b, rng: Variant, cells: PackedVector2Array) -> PackedInt32Array:   # rng: a range, or a focused outline's key
	if b._reach_links.has(rng):
		return b._reach_links[rng]
	var keys: Array = b._reach_ckeys[rng]   # sol round 6: by grid corner, never by rounded position
	var starts := {}
	var ends := {}
	var n := cells.size() / 3
	for k in n:
		starts[keys[2 * k]] = k
		ends[keys[2 * k + 1]] = k
	var links := PackedInt32Array()
	links.resize(n * 2)
	for k in n:
		links[2 * k] = int(ends.get(keys[2 * k], k))
		links[2 * k + 1] = int(starts.get(keys[2 * k + 1], k))
	b._reach_links[rng] = links
	return links


# The mitre at a corner between edges with inward normals n0 and n1: the step that puts a point depth d in from both.
static func _mitre(n0: Vector2, n1: Vector2) -> Vector2:
	return (n0 + n1) / (1.0 + n0.dot(n1))


# Clip a convex polygon to the side of the line through the origin along d where d.cross(p) * side >= 0.
static func _clip_half(poly: Array, d: Vector2, side: float) -> Array:
	var out: Array = []
	for i in poly.size():
		var p: Vector2 = poly[i]
		var q: Vector2 = poly[(i + 1) % poly.size()]
		var sp := d.cross(p) * side
		var sq := d.cross(q) * side
		if sp >= 0.0:
			out.append(p)
		if (sp >= 0.0) != (sq >= 0.0):
			out.append(p + (q - p) * (sp / (sp - sq)))
	return out


static func _cell_rim_tris(b, st: SurfaceTool, cells: PackedVector2Array, rng: Variant, a0: float, a1: float, w: float, c: Color, keep) -> void:
	var full := a1 - a0 >= 300.0
	var dlo := Vector2(cos(deg_to_rad(a0)), sin(deg_to_rad(a0)))
	var dhi := Vector2(cos(deg_to_rad(a1)), sin(deg_to_rad(a1)))
	var links := _cell_links(b, rng, cells)
	for k in cells.size() / 3:
		var pa: Vector2 = cells[3 * k]
		var pb: Vector2 = cells[3 * k + 1]
		var nrm: Vector2 = cells[3 * k + 2]
		var ma := _mitre(cells[3 * links[2 * k] + 2], nrm)
		var mb := _mitre(nrm, cells[3 * links[2 * k + 1] + 2])
		# issue 1446: drop a stretch whose stroke lies off the board, judged at the stroke itself (inset into its legal cell),
		# never at the shared edge, which can round onto the off-board neighbour (Artoo on PR 2508)
		var mid := (pa + pb) * 0.5 + nrm * (w * 0.5 + 0.05)
		if keep != null and not bool(keep.call(Vector3(mid.x, 0.0, mid.y))):
			continue
		var poly: Array = [pa + ma * 0.05, pb + mb * 0.05, pb + mb * (w + 0.05), pa + ma * (w + 0.05)]
		if not full:   # the arc spans under 180 degrees: between its two bearing lines
			poly = _clip_half(_clip_half(poly, dlo, 1.0), dhi, -1.0)
		for j in range(1, poly.size() - 1):
			for v in [poly[0], poly[j], poly[j + 1]]:
				st.set_color(c)
				st.add_vertex(Vector3((v as Vector2).x, 0.0, (v as Vector2).y))


static func _cell_in(h: Vector2i, rng: int) -> bool:
	return mini(_hex_steps(h, Vector2i.ZERO), _hex_steps(h, Vector2i(1, 0))) <= rng


# Where a ray from o along d first crosses the outline, pulled in a hair so the point stays on the legal cell.
static func _ray_exit(edges: PackedVector2Array, o: Vector2, d: Vector2) -> float:
	var best := INF
	for i in range(0, edges.size(), 3):
		var e := edges[i + 1] - edges[i]
		var den := d.cross(e)
		if absf(den) < 0.000001:
			continue
		var w := edges[i] - o
		var t := w.cross(e) / den
		var u := w.cross(d) / den
		if t > 0.0001 and u >= 0.0 and u <= 1.0:
			best = minf(best, t)
	return 0.0 if best == INF else maxf(best - 0.05, 0.0)


static func _hex_steps(a: Vector2i, b: Vector2i) -> int:
	var dq := a.x - b.x
	var dr := a.y - b.y
	return (absi(dq) + absi(dr) + absi(dq + dr)) / 2


static func _rim(t: float, rad: float, reach: Callable) -> float:
	return reach.call(t, Vector3.ZERO) if reach.is_valid() else rad


static func _fan_mesh(b, a0: float, a1: float, rad: float, col: Color, cells := PackedVector2Array()) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 0 if not cells.is_empty() else 28   # R497: a two-hex fill fans out to its clipped cell edges instead (below)
	if a1 - a0 < 300.0:   # the same range line as _fan_edge: half a hex past the arc's line at full range (issue 1589)
		var da := rad_to_deg(asin(clampf(b.board.HW * 0.5 / rad, 0.0, 1.0)))
		a0 -= da
		a1 += da
	for i in n:
		var t0 := deg_to_rad(lerpf(a0, a1, float(i) / n))
		var t1 := deg_to_rad(lerpf(a0, a1, float(i + 1) / n))
		# ship frame: bow +X, starboard +Z (relAng > 0 is starboard)
		var p0 := Vector3(cos(t0), 0, sin(t0)) * rad
		var p1 := Vector3(cos(t1), 0, sin(t1)) * rad
		# F1: a faint fill (the old 0.16 washed half the board tan over the move hexes); the bright edge carries the shape
		st.set_color(Color(col.r, col.g, col.b, 0.0))
		st.add_vertex(Vector3.ZERO)
		st.set_color(Color(col.r, col.g, col.b, 0.045))
		st.add_vertex(p0)
		st.add_vertex(p1)
	var full := a1 - a0 >= 300.0
	for i in range(0, cells.size(), 3):
		var seg := [cells[i], cells[i + 1]] if full else _clip_wedge(cells[i], cells[i + 1], deg_to_rad(a0), deg_to_rad(a1 - a0))
		if seg.is_empty():
			continue
		st.set_color(Color(col.r, col.g, col.b, 0.0))
		st.add_vertex(Vector3.ZERO)
		st.set_color(Color(col.r, col.g, col.b, 0.045))
		for e in seg:
			st.add_vertex(Vector3((e as Vector2).x, 0.0, (e as Vector2).y))
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.no_depth_test = false
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


# F1: the outline of a firing fan: a bright line along its range and its two sides, so arc and range read at a glance
static func _fan_edge(b, a0: float, a1: float, rad: float, col: Color, w := 0.55, alpha := 0.75, keep = null, reach := Callable(), cells := PackedVector2Array()) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 0 if not cells.is_empty() else 28   # R497: a two-hex rim follows its cell edges instead (below)
	var c := Color(col.r, col.g, col.b, alpha)
	var sides := [a0, a1]
	if a1 - a0 < 300.0:   # the range line meets the sides half a hex outside the arc's line (below)
		var da := rad_to_deg(asin(clampf(b.board.HW * 0.5 / rad, 0.0, 1.0)))
		a0 -= da
		a1 += da
	for i in n:
		var t0 := deg_to_rad(lerpf(a0, a1, float(i) / n))
		var t1 := deg_to_rad(lerpf(a0, a1, float(i + 1) / n))
		var r0 := _rim(t0, rad, reach)
		var r1 := _rim(t1, rad, reach)
		var o0 := Vector3(cos(t0), 0, sin(t0))
		var o1 := Vector3(cos(t1), 0, sin(t1))
		if keep != null and not bool(keep.call((o0 * r0 + o1 * r1) * 0.5)):
			continue   # issue 1446: this stretch of the rim lies off the board
		for v in [o0 * r0, o1 * r1, o1 * (r1 - w), o0 * r0, o1 * (r1 - w), o0 * (r0 - w)]:
			st.set_color(c)
			st.add_vertex(v)
	if not cells.is_empty():
		_cell_rim_tris(b, st, cells, int(round((rad - 0.5) / b.board.HW)), a0, a1, w, c, keep)
	if sides[1] - sides[0] < 300.0:
		for a in sides:
			var d := Vector3(cos(deg_to_rad(a)), 0, sin(deg_to_rad(a)))
			var sd := Vector3(-d.z, 0, d.x) * (w * 0.5)
			# issue 1589 (Ryan, Nov 22): a ship whose hex sits on the arc's line is in the arc (rules inArc), so each side
			# runs half a hex outside that line, along the far edge of the hexes on it, never through their middles
			var out: Vector3 = Vector3(d.z, 0, -d.x) * (b.board.HW * 0.5) * (1.0 if a == sides[0] else -1.0)
			var near: Vector3 = d * 6.0 + out
			var side_r := _rim(deg_to_rad(a), rad, reach)
			var reach_r := sqrt(maxf(side_r * side_r - b.board.HW * b.board.HW * 0.25, 1.0))
			if reach.is_valid():   # R497: the side stops at the last legal hex along its own line, not at the rim bearing
				reach_r = maxf(minf(float(reach.call(deg_to_rad(a), out + sd)), float(reach.call(deg_to_rad(a), out - sd))), 6.0)
			if keep != null:   # issue 1446: stop the side where it leaves the board
				var full := reach_r
				reach_r = 6.0
				while reach_r + 1.0 <= full and bool(keep.call(d * (reach_r + 1.0) + out)):
					reach_r += 1.0
			var far: Vector3 = d * reach_r + out
			for v in [[near - sd, 0.0], [far - sd, 0.5], [far + sd, 0.5], [near - sd, 0.0], [far + sd, 0.5], [near + sd, 0.0]]:
				st.set_color(Color(col.r, col.g, col.b, v[1] * alpha / 0.75))
				st.add_vertex(v[0])
	return _edge_mesh(b, st)


# A fan edge's mesh with the shared additive, unshaded arc material (one material for every fan edge).
static func _edge_mesh(b, st: SurfaceTool) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	if b._fan_edge_mat == null:
		b._fan_edge_mat = StandardMaterial3D.new()
		b._fan_edge_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		b._fan_edge_mat.vertex_color_use_as_albedo = true
		b._fan_edge_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		b._fan_edge_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		b._fan_edge_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = b._fan_edge_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi
