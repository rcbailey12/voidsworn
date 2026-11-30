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
const SLIDE_MAX := 5.0      # world units the drawn hull may slide off its hex centre (the hex's inner radius is 8.66);
                            # past SLIDE_FAR it is a last resort (a flagship beside a station needs it)
const SLIDE_STEP := 1.0
const SLIDE_FAR := 3.0      # slides past this cost FAR_COST more a unit, so they come after every turn
const FAR_COST := 3.0
const MARGIN := 1.2         # clear air wanted between drawn hulls at rest, so neighbours read as two ships at camera 170
const TWIST_COST := 1.0     # cost of one TWIST_STEP
const SLIDE_COST := 0.8     # cost of one SLIDE_STEP
# a station hex as a plane obstacle: its flat-to-flat half width both ways, and tall enough for any band
const STATION_HALF := Vector3(8.66, 40.0, 8.66)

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


# A station hex as a plane obstacle box (pos on the plane, yaw 0, half), for solve().
static func station_box(centre: Vector3) -> Dictionary:
	return {"pos": Vector3(centre.x, 0.0, centre.z), "yaw": 0.0, "half": STATION_HALF}


# The drawn pose for a hull at rest. pos and yaw are its rules root (hex centre, facing); half its fitted half extents
# (x along the keel, z across the beam); obstacles are {pos, yaw, half} boxes (other hulls at their drawn rest pose,
# station hexes). Only the plane counts here: heights are the bands' job.
# Returns {"yaw": twist in radians, "shift": Vector3 in the root's own frame (x keel, z beam), "gap": the worst gap left}.
static func solve(pos: Vector3, yaw: float, half: Vector3, obstacles: Array) -> Dictionary:
	var out := {"yaw": 0.0, "shift": Vector3.ZERO, "gap": INF}
	if half == Vector3.ZERO:
		return out
	var reach := Vector2(half.x, half.z).length() + SLIDE_MAX + 1.0
	var near: Array = []
	for box in obstacles:
		var ext: Vector3 = box["half"]
		var p: Vector3 = box["pos"]
		if Vector2(p.x - pos.x, p.z - pos.z).length() <= reach + Vector2(ext.x, ext.z).length():
			near.append(box)
	if near.is_empty():
		return out
	var keel := Vector3(cos(yaw), 0.0, -sin(yaw))     # the root's +x in the board frame (ShipView yaw is about +y)
	var beam := Vector3(sin(yaw), 0.0, cos(yaw))      # the root's +z
	var best_gap := -INF
	for c: Array in candidates():
		var shift := Vector3(float(c[1]), 0.0, float(c[2]))
		var p := pos + keel * shift.x + beam * shift.z
		var y := yaw + float(c[0])
		var worst := INF
		for box in near:
			worst = minf(worst, ALT_BAND.flat_gap(p, half, y, box["pos"], box["half"], float(box["yaw"])))
			if worst < best_gap:
				break
		if worst >= MARGIN:
			return {"yaw": float(c[0]), "shift": shift, "gap": worst}
		if worst > best_gap + 0.05:
			best_gap = worst
			out = {"yaw": float(c[0]), "shift": shift, "gap": worst}
	# Nothing clears: keep the pose that leaves the least overlap only when it is a real gain over standing still.
	var still := INF
	for box in near:
		still = minf(still, ALT_BAND.flat_gap(pos, half, yaw, box["pos"], box["half"], float(box["yaw"])))
	if best_gap < still + 0.5:
		return {"yaw": 0.0, "shift": Vector3.ZERO, "gap": still}
	return out
