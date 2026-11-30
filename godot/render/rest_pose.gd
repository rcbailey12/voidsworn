extends RefCounted
# Issue 2471 (RULEBOOK 7.10a, R491, Ryan Nov 30 2026: "your pick makes sense for big ships, let's see how it plays").
# At rest, a hull whose overhang touches a neighbour's turns its DRAWN hull a little, or slides it inside its own hex,
# until the two clear; a hull next to a station keeps its overhang out of the station's hexes the same way. A look only:
# the rules root keeps its hex and facing, so arcs, picking, the footprint marker and the ring never move (7.4). What a
# twist or slide cannot clear, the height bands (render/altitude_band.gd, 7.10) still separate: they are the second aid.
# Every number here is a tuning value chosen by eye at camera 170 (RULEBOOK 7.7).

const ALT_BAND := preload("res://render/altitude_band.gd")

const TWIST_MAX := 30.0     # degrees the drawn hull may turn off its rules facing (half a hex side)
const TWIST_STEP := 5.0
const SLIDE_MAX := 8.0      # world units the drawn hull may slide off its hex centre (the hex's inner radius is 8.66);
                            # past SLIDE_FAR it is a last resort (a flagship beside a station needs it)
const SLIDE_STEP := 1.0
const SLIDE_FAR := 3.0      # slides past this cost FAR_COST more a unit, so they come after every turn
const FAR_COST := 3.0
const MARGIN := 1.2         # clear air wanted between drawn hulls at rest, so neighbours read as two ships at camera 170
const TWIST_COST := 1.0     # cost of one TWIST_STEP
const SLIDE_COST := 0.8     # cost of one SLIDE_STEP
# A solid hex (a station, rock, wreck or planet cell, or any map hole) as plane obstacles: the hexagon is exactly the union
# of three rectangles, 8.66 (its flat-to-flat half width) by 5 (half a side), turned 0, 60 and 120 degrees, each tall
# enough for any band. A hull may never reach into a solid hex: solve() treats these as hard, hulls as soft.
const HEX_RECT_HALF := Vector3(8.6603, 40.0, 5.0)

static var _cands: Array = []


# The candidate poses, cheapest first: [twist radians, slide along the keel, slide across the beam, cost].
static func candidates() -> Array:
	if not _cands.is_empty():
		return _cands
	var dirs := [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1),
		Vector2(0.7071, 0.7071), Vector2(-0.7071, 0.7071), Vector2(0.7071, -0.7071), Vector2(-0.7071, -0.7071)]
	var t := 0.0
	while t <= TWIST_MAX + 0.01:
		for sgn in ([1.0] if t == 0.0 else [1.0, -1.0]):
			var s := 0.0
			while s <= SLIDE_MAX + 0.01:
				for d: Vector2 in ([Vector2.ZERO] if s == 0.0 else dirs):
					var cost := t / TWIST_STEP * TWIST_COST + s / SLIDE_STEP * SLIDE_COST + maxf(s - SLIDE_FAR, 0.0) * FAR_COST
					_cands.append([deg_to_rad(t * sgn), d.x * s, d.y * s, cost])
				s += SLIDE_STEP
		t += TWIST_STEP
	_cands.sort_custom(func(a: Array, b: Array) -> bool: return float(a[3]) < float(b[3]))
	return _cands


# A solid hex as the three plane obstacle boxes (pos on the plane, yaw, half, solid) that make up its hexagon, for solve().
static func solid_hex_boxes(centre: Vector3) -> Array:
	var out: Array = []
	for k in 3:
		out.append({"pos": Vector3(centre.x, 0.0, centre.z), "yaw": deg_to_rad(60.0 * k), "half": HEX_RECT_HALF, "solid": true})
	return out


# The worst plane gap from a hull at (p, y, half) to a set of boxes (INF when there are none).
static func worst_gap(p: Vector3, half: Vector3, y: float, boxes: Array) -> float:
	var worst := INF
	for box in boxes:
		worst = minf(worst, ALT_BAND.flat_gap(p, half, y, box["pos"], box["half"], float(box["yaw"])))
	return worst


# The drawn pose for a hull at rest. pos and yaw are its rules root (hex centre, facing); half its fitted half extents
# (x along the keel, z across the beam); obstacles are {pos, yaw, half} boxes (other hulls at their drawn rest pose) and
# {pos, yaw, half, solid: true} boxes (solid hexes, solid_hex_boxes). Only the plane counts here: heights are the bands'
# job. A pose clears when it keeps out of every solid hex (gap >= 0) and MARGIN from every hull. When none clears, the
# pose that best keeps out of solid hexes wins, then the one with the most room from hulls, and the hull only leaves its
# plain pose for a real gain.
# Returns {"yaw": twist in radians, "shift": Vector3 in the root's own frame (x keel, z beam), "gap": the worst hull gap,
# "solid_gap": the worst gap to a solid hex}.
static func solve(pos: Vector3, yaw: float, half: Vector3, obstacles: Array) -> Dictionary:
	var out := {"yaw": 0.0, "shift": Vector3.ZERO, "gap": INF, "solid_gap": INF}
	if half == Vector3.ZERO:
		return out
	var reach := Vector2(half.x, half.z).length() + SLIDE_MAX + 1.0
	var hulls: Array = []
	var solids: Array = []
	for box in obstacles:
		var ext: Vector3 = box["half"]
		var p: Vector3 = box["pos"]
		if Vector2(p.x - pos.x, p.z - pos.z).length() <= reach + Vector2(ext.x, ext.z).length():
			(solids if bool(box.get("solid", false)) else hulls).append(box)
	if hulls.is_empty() and solids.is_empty():
		return out
	var keel := Vector3(cos(yaw), 0.0, -sin(yaw))     # the root's +x in the board frame (ShipView yaw is about +y)
	var beam := Vector3(sin(yaw), 0.0, cos(yaw))      # the root's +z
	var still := _score(pos, half, yaw, hulls, solids)
	var best := still
	var best_c: Array = [0.0, 0.0, 0.0, 0.0]
	for c: Array in candidates():
		var shift := Vector3(float(c[1]), 0.0, float(c[2]))
		var sc := _score(pos + keel * shift.x + beam * shift.z, half, yaw + float(c[0]), hulls, solids)
		if sc[1] >= 0.0 and sc[0] >= MARGIN:
			return {"yaw": float(c[0]), "shift": shift, "gap": sc[0], "solid_gap": sc[1]}
		if _better(sc, best):
			best = sc
			best_c = c
	# Nothing clears: move only for a real gain (out of a solid hex, or 0.5 more room from hulls).
	var gain: bool = (best[1] >= 0.0 and still[1] < 0.0) or best[1] > still[1] + 0.05 or (best[1] >= 0.0 and best[0] > still[0] + 0.5)
	if not gain:
		return {"yaw": 0.0, "shift": Vector3.ZERO, "gap": still[0], "solid_gap": still[1]}
	return {"yaw": float(best_c[0]), "shift": Vector3(float(best_c[1]), 0.0, float(best_c[2])), "gap": best[0], "solid_gap": best[1]}


static func _score(p: Vector3, half: Vector3, y: float, hulls: Array, solids: Array) -> Array:
	return [worst_gap(p, half, y, hulls), worst_gap(p, half, y, solids)]


# Keeping out of solid hexes comes first; then room from hulls.
static func _better(a: Array, b: Array) -> bool:
	var a_ok: bool = a[1] >= 0.0
	var b_ok: bool = b[1] >= 0.0
	if a_ok != b_ok:
		return a_ok
	if not a_ok:
		return a[1] > b[1] + 0.05
	return a[0] > b[0] + 0.05
