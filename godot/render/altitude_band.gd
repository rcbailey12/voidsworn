extends RefCounted
# Issue 1582 (movement stage 2, Ryan approved Nov 21 2026): class altitude bands. A look only: the rules, arcs, hexes and
# clicks stay 2D on the battle plane (y = 0). Capitals and stations hold the plane; cruisers and destroyers sit a little
# above or below it; frigates and escorts screen a little further off it; strike craft patrol well above the ships.
# Which side and how far comes from the unit id. These are preferred heights. Overlapping fitted hulls take other lanes.
# Every number here is a tuning value chosen by eye at camera 170 (RULEBOOK 7.7).

# world units at full band (hex corner radius is 10; a frigate is about 10 long, a cruiser about 23)
const CAPITAL := 0.0
const LINE := [2.2, 3.4]       # cruisers, destroyers, transports, carriers: this far off the plane
const ESCORT := [3.4, 4.8]     # frigates and escorts
const WING := 10.0             # strike craft patrol this high above the plane
const BELOW_K := 0.7           # a ship below the plane sits a little closer to it (move overlays tint the plane)
const CAPITAL_STEP := 4.5       # minimum separation on the first overlapping capital band
const CLEAR_MARGIN := 0.45     # extra vertical air outside the rotation and idle-motion envelopes
const SIDE_MARGIN := 0.23
const LIMIT := 10000.0

const PLANE := ["Dreadnought", "Battleship", "Super-dreadnought", "Battle-barge", "Bio-titan", "Ark", "Tomb-ark",
	"Station"]
const LINE_CLS := ["Cruiser", "Destroyer", "Transport", "Carrier"]


# A seed in 0..1 from the unit id, stable across runs. md5, not String.hash: ids like p1, p2, p3 hash to neighbouring
# numbers and would all get the same height.
static func seed_of(id: String) -> float:
	return float(id.md5_text().substr(0, 7).hex_to_int()) / float(0x10000000)


# The band height for a battle unit view (the rules view's dictionary). Positive is up.
static func height(u: Dictionary) -> float:
	if bool(u.get("squadron", false)) or str(u.get("cls", "")) == "Squadron":
		return WING
	var cls := str(u.get("cls", "Frigate"))
	if cls in PLANE:
		return CAPITAL
	var s := seed_of(str(u.get("id", "")))
	var band: Array = LINE if cls in LINE_CLS else ESCORT
	var up := s < 0.6                 # a little more often above: the plane's overlays sit over ships below it
	var f := fposmod(s * 7.31, 1.0)    # how far inside the band, independent of the side
	var y := lerpf(float(band[0]), float(band[1]), f)
	return y if up else -y * BELOW_K


# Separating axes of two yaw-oriented hull boxes in the board plane. A positive
# result is a separating gap. Height then supplies the fifth axis.
static func flat_gap(a: Vector3, ah: Vector3, ay: float, b: Vector3, bh: Vector3, by: float) -> float:
	var ax := Vector2(cos(ay), -sin(ay))
	var bx := Vector2(cos(by), -sin(by))
	var az := Vector2(-ax.y, ax.x)
	var bz := Vector2(-bx.y, bx.x)
	var delta := Vector2(b.x - a.x, b.z - a.z)
	var c := absf(ax.dot(bx))
	var s := absf(ax.dot(bz))
	if delta.length_squared() > pow(ah.x + ah.z + bh.x + bh.z + 8.0, 2):
		return delta.length() - Vector2(ah.x, ah.z).length() - Vector2(bh.x, bh.z).length()
	return maxf(maxf(absf(delta.dot(ax)) - ah.x - bh.x * c - bh.z * s, absf(delta.dot(az)) - ah.z - bh.x * s - bh.z * c),
		maxf(absf(delta.dot(bx)) - bh.x - ah.x * c - ah.z * s, absf(delta.dot(bz)) - bh.z - ah.x * s - ah.z * c))


static func _free_ranges(pos: Vector3, yaw: float, half: Vector3, centre_y: float, obstacles: Array, sweep: float) -> Array[Vector2]:
	var blocked: Array[Vector2] = []
	for box in obstacles:
		var other: Vector3 = box["pos"]
		var ext: Vector3 = box["half"]
		if flat_gap(pos, half, yaw, other, ext, float(box["yaw"])) > SIDE_MARGIN + sweep:
			continue
		var yy := other.y - centre_y
		var pad := half.y + ext.y + CLEAR_MARGIN
		blocked.append(Vector2(yy - pad, yy + pad))
	blocked.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	var free: Array[Vector2] = []
	var low := -LIMIT
	for span in blocked:
		if span.x > low:
			free.append(Vector2(low, span.x))
		low = maxf(low, span.y)
	free.append(Vector2(low, LIMIT))
	return free


static func resting_band(pos: Vector3, yaw: float, half: Vector3, lift: float, preferred: float, obstacles: Array, capital: bool) -> float:
	var free := _free_ranges(pos, yaw, half, lift, obstacles, 0.0)
	var best := preferred
	var cost := INF
	for lane in free:
		if preferred >= lane.x and preferred <= lane.y:
			return preferred
		var y := clampf(preferred, lane.x, lane.y)
		if capital and absf(y - preferred) < CAPITAL_STEP:
			y = clampf(preferred + signf(y - preferred) * CAPITAL_STEP, lane.x, lane.y)
		if absf(y - preferred) < cost:
			best = y
			cost = absf(y - preferred)
	return best


# One altitude solve for the whole set of neighbours. Each time slice has a set
# of open lanes cut out by the swept boxes. Walk connected lanes, then ease the
# altitude knots inside the intersections so blending can't reintroduce a clip.
static func clearance_profile(pose_at: Callable, duration: float, half: Vector3, centre_y: float, obstacles: Array, ram_at: float) -> Dictionary:
	var none := {"height": PackedFloat32Array(), "lead": 0.0}
	var count := maxi(ceili(duration * 45.0), 3)
	var slices := _swept_lanes(pose_at, duration, half, centre_y, obstacles, ram_at, count, 0.0)
	var wanted: PackedFloat32Array = slices["wanted"]
	var lanes: Array = slices["lanes"]
	var clear := true
	for i in count:
		var found := false
		for lane in lanes[i]:
			if minf(wanted[i], wanted[i + 1]) >= lane.x and maxf(wanted[i], wanted[i + 1]) <= lane.y:
				found = true
				break
		if not found:
			clear = false
			break
	if clear:
		return none
	# Give a stationary hull room to rise before a stern sweep, and settle after it.
	# Translating hulls get the same guard only if their normal lead/tail cannot fit.
	var bounds := _choose_lanes(lanes, wanted)
	var lead := 0.0
	if bounds.is_empty():
		lead = 0.8
		count = maxi(ceili((duration + 2.0 * lead) * 45.0), 3)
		slices = _swept_lanes(pose_at, duration, half, centre_y, obstacles, ram_at, count, lead)
		wanted = slices["wanted"]
		bounds = _choose_lanes(slices["lanes"], wanted)
		if bounds.is_empty() and not is_inf(ram_at):
			# Keep the earlier sweep even when an obstacle borders the impact leg.
			# Give the hull room to settle onto the original approach before contact.
			for pin_at: float in [lerpf(ram_at, duration, 0.55), duration]:
				slices = _swept_lanes(pose_at, duration, half, centre_y, obstacles, ram_at, count, lead, pin_at)
				wanted = slices["wanted"]
				bounds = _choose_lanes(slices["lanes"], wanted)
				if not bounds.is_empty():
					break
		elif bounds.is_empty():
			# In an unbroken crowd, the normally preferred resting lane may be
			# on the far side of a blocker. Keep the hex and settle in a reachable lane.
			bounds = _choose_lanes(slices["lanes"], wanted, true)
	if bounds.is_empty():
		# A pre-existing overlap at a fixed endpoint is not a new move or a new hex.
		return none
	var height := wanted.duplicate()
	height[-1] = bounds[-1].x
	for i in range(1, count):
		var limits: Vector2 = bounds[i]
		height[i] = clampf(height[i], limits.x, limits.y)
	for reach in [18, 12, 8, 4, 2, 1]:
		for pass_i in 4:
			var next := height.duplicate()
			for i in range(1, count):
				var limits: Vector2 = bounds[i]
				var lo := maxi(0, i - reach)
				var hi := mini(count, i + reach)
				var eased := lerpf(height[lo], height[hi], float(i - lo) / (hi - lo))
				next[i] = clampf(lerpf(height[i], eased, 0.65), limits.x, limits.y)
			height = next
	return {"height": height, "lead": lead}


static func _swept_lanes(pose_at: Callable, duration: float, half: Vector3, centre_y: float, obstacles: Array, ram_at: float, count: int, lead: float, pin_at := INF) -> Dictionary:
	var poses: Array = []
	var wanted := PackedFloat32Array()
	var lanes: Array = []
	var dt := (duration + 2.0 * lead) / count
	var approach_obstacles := obstacles.filter(func(box: Dictionary) -> bool: return not box.get("ram_target", false)) if not is_inf(ram_at) else obstacles
	for i in count + 1:
		var at := clampf(i * dt - lead, 0.0, duration)
		var pose: Array = pose_at.call(at)
		poses.append(pose)
		wanted.append((pose[0] as Vector3).y)
	var radius := Vector2(half.x, half.z).length()
	for i in count:
		var start := clampf(i * dt - lead, 0.0, duration)
		var approach := start >= ram_at
		var mid: Array = pose_at.call(clampf((i + 0.5) * dt - lead, 0.0, duration))
		var p: Vector3 = mid[0]
		var yaw: float = mid[1]
		# issue 2471: a pose may carry the drawn scale third; the slice sweeps the largest of its ends and middle
		var k := maxf(_pose_scale(mid), maxf(_pose_scale(poses[i]), _pose_scale(poses[i + 1])))
		var sweep := 0.0
		for edge in [poses[i], poses[i + 1]]:
			var step: Vector3 = edge[0] - p
			var travel := Vector2(step.x, step.z).length()
			var turn := absf(angle_difference(yaw, float(edge[1])))
			sweep = maxf(sweep, travel + turn * radius * k)
		var free := _free_ranges(p, yaw, half * k, centre_y, approach_obstacles if approach else obstacles, sweep)
		if approach and (is_inf(pin_at) or start >= pin_at):
			# Only the target may be touched. Pin the altitude in the remaining free space.
			var pinned: Array[Vector2] = []
			for lane in free:
				var low := maxf(lane.x, minf(wanted[i], wanted[i + 1]))
				var high := minf(lane.y, maxf(wanted[i], wanted[i + 1]))
				if low <= high:
					pinned.append(Vector2(low, high))
			free = pinned
		lanes.append(free)
	return {"lanes": lanes, "wanted": wanted}


static func _pose_scale(pose: Array) -> float:
	return float(pose[2]) if pose.size() > 2 else 1.0


static func _choose_lanes(lanes: Array, wanted: PackedFloat32Array, alternate_end := false) -> Array:
	var costs := [0.0]
	var prev := [Vector2(wanted[0], wanted[0])]
	var breadcrumbs: Array = []
	for i in lanes.size():
		var next: Array = lanes[i]
		var links := PackedInt32Array()
		var next_costs := []
		for lane in next:
			var best := INF
			var from := -1
			var y := clampf(wanted[i + 1], lane.x, lane.y)
			for j in prev.size():
				var low := maxf(lane.x, prev[j].x)
				var high := minf(lane.y, prev[j].y)
				if low > high:
					continue
				var join := clampf(wanted[i], low, high)
				var cost := float(costs[j]) + absf(y - wanted[i + 1]) + absf(join - wanted[i]) * 0.2
				if cost < best:
					best = cost
					from = j
			links.append(from)
			next_costs.append(best)
		prev = next
		costs = next_costs
		breadcrumbs.append(links)
	var pick := -1
	var best := INF
	var end := wanted[-1]
	for j in prev.size():
		var y := clampf(wanted[-1], prev[j].x, prev[j].y)
		var cost := float(costs[j]) + absf(y - wanted[-1]) * 4.0
		if (alternate_end or y == wanted[-1]) and cost < best:
			pick = j
			best = cost
			end = y
	if pick < 0:
		return []
	var bounds := []
	bounds.resize(wanted.size())
	bounds[-1] = Vector2(end, end)
	for i in range(lanes.size() - 1, 0, -1):
		var a: Vector2 = lanes[i][pick]
		pick = breadcrumbs[i][pick]
		var b: Vector2 = lanes[i - 1][pick]
		bounds[i] = Vector2(maxf(a.x, b.x), minf(a.y, b.y))
	bounds[0] = Vector2(wanted[0], wanted[0])
	return bounds
