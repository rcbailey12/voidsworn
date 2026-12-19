extends RefCounted
# Issue 4025: the fleet shares one plane. Only fitted hull conflicts can displace a ship.
# These offsets affect drawing only. The board, clicks and combat stay in two dimensions.
const CAPITAL := 0.0
const WING := 10.0
const CLEAR_MARGIN := 0.08   # air beyond the fitted rotation envelope
const SIDE_MARGIN := 0.0
const LIMIT := 10000.0
# Issue 4137: the lowest band a live hull may hold. Its centre never sinks under the plane, at rest or in flight, so a
# hull beside a rock or crossing an enemy clears it over the top and never drops toward the backdrop underlay (-9).
# A keel may still hang below the plane by design.
const FLOOR_BAND := 0.0
const BELOW_COST := 1.2   # Prefer passing above the move overlays when the two clearances tie.

const PLANE := ["Dreadnought", "Battleship", "Super-dreadnought", "Battle-barge", "Bio-titan", "Ark", "Tomb-ark",
	"Station"]


# Stable phase for the wing's carrier orbit. A unit id never sets a ship's height.
static func seed_of(id: String) -> float:
	return float(id.md5_text().substr(0, 7).hex_to_int()) / float(0x10000000)


# The band height for a battle unit view (the rules view's dictionary). Positive is up.
static func height(u: Dictionary) -> float:
	if bool(u.get("squadron", false)) or str(u.get("cls", "")) == "Squadron":
		return WING
	return CAPITAL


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


# The open height lanes at one spot, as offsets from centre_y. floor_y is the lowest offset allowed (issue 4137).
static func _free_ranges(pos: Vector3, yaw: float, half: Vector3, centre_y: float, obstacles: Array, sweep: float, floor_y: float) -> Array[Vector2]:
	var blocked: Array[Vector2] = []
	for box in obstacles:
		var other: Vector3 = box["pos"]
		var ext: Vector3 = box["half"]
		if flat_gap(pos, half, yaw, other, ext, float(box["yaw"])) > SIDE_MARGIN + sweep:
			continue
		var yy := other.y - centre_y
		var pad := half.y + ext.y + CLEAR_MARGIN
		var lo_y := floor_y if bool(box.get("over_only", false)) else yy - pad
		blocked.append(Vector2(lo_y, yy + pad))
	blocked.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	var free: Array[Vector2] = []
	var low := floor_y
	for span in blocked:
		if span.x > low:
			free.append(Vector2(low, span.x))
		low = maxf(low, span.y)
	free.append(Vector2(low, LIMIT))
	return free


static func _off_cost(y: float, want: float) -> float:
	return absf(y - want) * (BELOW_COST if y < want else 1.0)


static func resting_band(pos: Vector3, yaw: float, half: Vector3, lift: float, preferred: float, obstacles: Array, _capital: bool) -> float:
	var free := _free_ranges(pos, yaw, half, lift, obstacles, 0.0, FLOOR_BAND)
	preferred = maxf(preferred, FLOOR_BAND)
	var best := preferred
	var cost := INF
	for lane in free:
		if preferred >= lane.x and preferred <= lane.y:
			return preferred
		var y := clampf(preferred, lane.x, lane.y)
		var off := _off_cost(y, preferred)
		if off < cost:
			best = y
			cost = off
	return best


# Issue 4137: the least climb from centre_y that carries a hull's beam clear of what stands at the point p. A route's
# pass marker for a hull it crosses uses this, so the crossing goes over the top (even over raised hulls) and never asks for a dive.
static func over_height(p: Vector3, half: Vector3, centre_y: float, obstacles: Array) -> float:
	var solid := obstacles.filter(func(box: Dictionary) -> bool: return not box.get("ram_target", false))
	return _free_ranges(p, 0.0, Vector3(half.z, half.y, half.z), centre_y, solid, 0.0, 0.0)[-1].x


# Issue 4137: mark any non-ram obstacle at a crossed enemy point so clearance_profile routes over it, never under.
static func mark_over_only(obstacles: Array, cross_pts: Array, half: Vector3) -> Array:
	var probe := Vector3(half.z, half.y, half.z)
	var out: Array = []
	out.resize(obstacles.size())
	for i in obstacles.size():
		var box: Dictionary = obstacles[i]
		var hit := false
		if not box.get("ram_target", false):
			for cp in cross_pts:
				if flat_gap(cp as Vector3, probe, 0.0, box["pos"], box["half"], float(box["yaw"])) <= SIDE_MARGIN:
					hit = true
					break
		if hit:
			var copy := box.duplicate()
			copy["over_only"] = true
			out[i] = copy
		else:
			out[i] = box
	return out


# One altitude solve for the whole set of neighbours. Each time slice has a set
# of open lanes cut out by the swept boxes. Walk connected lanes, then ease the
# altitude knots inside the intersections so blending can't reintroduce a clip.
# Heights are offsets from where the hull is now, so the world floor is an offset too (issue 4137): floor_offset is the
# hull's way down to band 0 (minus its band), which lets a raised ship descend all the way and no further. Left out, the
# hull's centre is held to the plane. It never sits above the start, so no ship is pinned out of its own first lane.
static func clearance_profile(pose_at: Callable, duration: float, half: Vector3, centre_y: float, obstacles: Array, ram_at: float, pos_only_at := Callable(), floor_offset := INF) -> Dictionary:
	var none := {"height": PackedFloat32Array(), "lead": 0.0}
	var floor_y := minf(-centre_y if is_inf(floor_offset) else floor_offset, 0.0)
	var count := maxi(ceili(duration * 45.0), 3)
	var slices := _swept_lanes(pose_at, duration, half, centre_y, obstacles, ram_at, count, 0.0, floor_y, INF, pos_only_at)
	var wanted: PackedFloat32Array = slices["wanted"]
	var lanes: Array = slices["lanes"]
	# A pass marker is only a side preference for a real crossing. Test the plane first.
	var clear := wanted[0] == 0.0 and wanted[-1] == 0.0
	for i in count:
		if not clear:
			break
		clear = false
		for lane in lanes[i]:
			if lane.x <= 0.0 and lane.y >= 0.0:
				clear = true
				break
	if clear:
		# An empty answer leaves the hull on the route's own heights, so a marker under the floor still needs a flat one.
		if wanted.count(0.0) == wanted.size() and not slices["dips"]:
			return none
		wanted.fill(0.0)
		return {"height": wanted, "lead": 0.0}
	# Give a stationary hull room to rise before a stern sweep, and settle after it.
	# Translating hulls get the same guard only if their normal lead/tail cannot fit.
	var bounds := _choose_lanes(lanes, wanted)
	var lead := 0.0
	if bounds.is_empty():
		lead = 0.8
		count = maxi(ceili((duration + 2.0 * lead) * 45.0), 3)
		slices = _swept_lanes(pose_at, duration, half, centre_y, obstacles, ram_at, count, lead, floor_y, INF, pos_only_at)
		wanted = slices["wanted"]
		bounds = _choose_lanes(slices["lanes"], wanted)
		if bounds.is_empty() and not is_inf(ram_at):
			# Keep the earlier sweep even when an obstacle borders the impact leg.
			# Give the hull room to settle onto the original approach before contact.
			for pin_at: float in [lerpf(ram_at, duration, 0.55), duration]:
				slices = _swept_lanes(pose_at, duration, half, centre_y, obstacles, ram_at, count, lead, floor_y, pin_at, pos_only_at)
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
	return {"height": _ease_between_contacts(bounds), "lead": lead}


# Start with one coast between the two endpoints. Where it would clip, touch the
# tightest bound and ease on either side. Adjacent equal-height contacts then
# share one level pass. Every pair of knots stays in its shared free lane.
static func _ease_between_contacts(bounds: Array) -> PackedFloat32Array:
	var last := bounds.size() - 1
	var height := PackedFloat32Array()
	height.resize(last + 1)
	height[0] = bounds[0].x
	height[last] = bounds[last].x
	var spans: Array[Vector2i] = [Vector2i(0, last)]
	while not spans.is_empty():
		var span: Vector2i = spans.pop_back()
		var miss := 0.0
		var contact := -1
		for i in range(span.x + 1, span.y):
			var t := float(i - span.x) / (span.y - span.x)
			# Quintic ease has zero velocity and acceleration at each contact.
			var k := t * t * t * (10.0 + t * (6.0 * t - 15.0))
			var y := lerpf(height[span.x], height[span.y], k)
			var lane: Vector2 = bounds[i]
			height[i] = clampf(y, lane.x, lane.y)
			var error := absf(y - height[i])
			if error > miss and (y < lane.x or y > lane.y):
				miss = error
				contact = i
		if contact >= 0:
			spans.append(Vector2i(span.x, contact))
			spans.append(Vector2i(contact, span.y))
	return height


static func _swept_lanes(pose_at: Callable, duration: float, half: Vector3, centre_y: float, obstacles: Array, ram_at: float, count: int, lead: float, floor_y: float, pin_at := INF, pos_only_at := Callable()) -> Dictionary:
	var full_poses: Array = []
	full_poses.resize(count + 1)
	var wanted := PackedFloat32Array()
	wanted.resize(count + 1)
	var dips := false   # the route itself asks for a height under the floor
	var lanes: Array = []
	lanes.resize(count)
	var dt := (duration + 2.0 * lead) / count
	var has_ram := not is_inf(ram_at)
	var approach_obstacles := obstacles.filter(func(box: Dictionary) -> bool: return not box.get("ram_target", false)) if has_ram else obstacles
	var radius := Vector2(half.x, half.z).length()
	var use_fast := pos_only_at.is_valid()
	var fast_pos := PackedVector3Array()
	var fast_shift := PackedFloat32Array()
	var fast_scale := PackedFloat32Array()
	var fast_turn := PackedFloat32Array()
	var obs_count := 0
	var obs_x := PackedFloat32Array()
	var obs_z := PackedFloat32Array()
	var obs_r := PackedFloat32Array()
	var obs_cut := PackedFloat32Array()
	var obs_reach := PackedFloat32Array()
	var half_sum := half.x + half.z
	if use_fast:
		fast_pos.resize(count + 1)
		fast_shift.resize(count + 1)
		fast_scale.resize(count + 1)
		fast_turn.resize(count + 1)
		obs_count = obstacles.size()
		obs_x.resize(obs_count)
		obs_z.resize(obs_count)
		obs_r.resize(obs_count)
		obs_cut.resize(obs_count)
		obs_reach.resize(obs_count)
		for oi in obs_count:
			var box: Dictionary = obstacles[oi]
			var op: Vector3 = box["pos"]
			var ext: Vector3 = box["half"]
			var r_obs := Vector2(ext.x, ext.z).length()
			obs_x[oi] = op.x
			obs_z[oi] = op.z
			obs_r[oi] = r_obs
			obs_cut[oi] = ext.x + ext.z + 8.0
			# flat_gap(A, B) <= S implies |delta| <= rA + rB + (sqrt(2) - 1) * min(rA, rB) + sqrt(2) * S.
			obs_reach[oi] = r_obs + radius + 0.415 * minf(r_obs, radius) + 1.415 * SIDE_MARGIN
	for i in count + 1:
		var at := clampf(i * dt - lead, 0.0, duration)
		if use_fast:
			# Immutable fast endpoint data: [unshifted_pos, non-negative shift_bound, scale, optional max_turn_rate].
			var fast: Array = pos_only_at.call(at)
			var fp: Vector3 = fast[0]
			fast_pos[i] = fp
			fast_shift[i] = maxf(0.0, float(fast[1]))
			fast_scale[i] = _pose_scale(fast)
			fast_turn[i] = maxf(0.0, float(fast[3])) if fast.size() > 3 else INF
			wanted[i] = maxf(fp.y, floor_y)
			dips = dips or fp.y < floor_y
		else:
			var pose: Array = pose_at.call(at)
			full_poses[i] = pose
			wanted[i] = maxf((pose[0] as Vector3).y, floor_y)
			dips = dips or (pose[0] as Vector3).y < floor_y
	var empty_free: Array[Vector2] = [Vector2(floor_y, LIMIT)]
	for i in count:
		var start := clampf(i * dt - lead, 0.0, duration)
		var approach := start >= ram_at
		var free: Array[Vector2]
		var need_exact := true
		if use_fast:
			var p0 := fast_pos[i]
			var p1 := fast_pos[i + 1]
			var s_max := maxf(fast_shift[i], fast_shift[i + 1])
			var k_est := maxf(maxf(fast_scale[i], fast_scale[i + 1]), 1.0)
			var turn_est := PI
			if dt <= 0.03:
				var tr := maxf(fast_turn[i], fast_turn[i + 1])
				if not is_inf(tr):
					turn_est = minf(PI, tr * (dt * 0.5))
			var mx := (p0.x + p1.x) * 0.5
			var mz := (p0.z + p1.z) * 0.5
			var chord := Vector2(p1.x - p0.x, p1.z - p0.z).length()
			# Conservative broadphase bound from immutable fast endpoints:
			# |Pm - M_fast| <= 0.5 * chord + s_max, and sweep <= chord + 2 * s_max + turn_est * radius * k_est.
			var sweep_est := chord + 2.0 * s_max + turn_est * radius * k_est
			var r_a := radius * k_est
			var a_cut := half_sum * k_est
			var mid_off := 0.5 * chord + s_max
			var k_extra := 1.415 * radius * maxf(k_est - 1.0, 0.0)
			need_exact = false
			for oi in obs_count:
				var dx := mx - obs_x[oi]
				var dz := mz - obs_z[oi]
				# flat_gap switches to radial distance - rA - rB past obs_cut + a_cut, capping the sqrt(2) SAT factor.
				var rr_sat := minf(obs_cut[oi] + a_cut, obs_reach[oi] + k_extra + 1.415 * sweep_est)
				var rr := maxf(obs_r[oi] + r_a + SIDE_MARGIN + sweep_est, rr_sat) + mid_off
				if dx * dx + dz * dz <= rr * rr:
					need_exact = true
					break
		if not need_exact:
			free = empty_free
		else:
			if use_fast:
				if full_poses[i] == null:
					full_poses[i] = pose_at.call(clampf(i * dt - lead, 0.0, duration))
					wanted[i] = maxf((full_poses[i][0] as Vector3).y, floor_y)
				if full_poses[i + 1] == null:
					full_poses[i + 1] = pose_at.call(clampf((i + 1) * dt - lead, 0.0, duration))
					wanted[i + 1] = maxf((full_poses[i + 1][0] as Vector3).y, floor_y)
			var end0: Array = full_poses[i]
			var end1: Array = full_poses[i + 1]
			var mid: Array = pose_at.call(clampf((i + 0.5) * dt - lead, 0.0, duration))
			var p: Vector3 = mid[0]
			var yaw: float = mid[1]
			# issue 2471: a pose may carry the drawn scale third; the slice sweeps the largest of its ends and middle
			var k := maxf(_pose_scale(mid), maxf(_pose_scale(end0), _pose_scale(end1)))
			var e0p: Vector3 = end0[0]
			var e1p: Vector3 = end1[0]
			var rk := radius * k
			var sw0 := Vector2(e0p.x - p.x, e0p.z - p.z).length() + absf(angle_difference(yaw, float(end0[1]))) * rk
			var sw1 := Vector2(e1p.x - p.x, e1p.z - p.z).length() + absf(angle_difference(yaw, float(end1[1]))) * rk
			var sweep := maxf(sw0, sw1)
			var run_sat := true
			if use_fast:
				# Exact Stage-2 circle reject using the real sweep (100% conservative for flat_gap <= SIDE_MARGIN + sweep).
				var pad_exact := 1.415 * (sweep + radius * maxf(k - 1.0, 0.0))
				run_sat = false
				for oi in obs_count:
					var dx := p.x - obs_x[oi]
					var dz := p.z - obs_z[oi]
					var rr := obs_reach[oi] + pad_exact
					if dx * dx + dz * dz <= rr * rr:
						run_sat = true
						break
			if run_sat:
				# Sweep translation along the ship's axes. Expanding the beam by the
				# entire forward stride made close parallel passes look like collisions.
				var local := Basis(Vector3.UP, -yaw)
				var travel := (local * (e0p - p)).abs().max((local * (e1p - p)).abs())
				travel.y = 0.0
				var turn := maxf(absf(angle_difference(yaw, float(end0[1]))), absf(angle_difference(yaw, float(end1[1]))))
				free = _free_ranges(p, yaw, half * k + travel, centre_y, approach_obstacles if approach else obstacles, turn * rk, floor_y)
			else:
				free = empty_free
		if approach and (is_inf(pin_at) or start >= pin_at):
			# Only the target may be touched. Pin the altitude in the remaining free space.
			var pinned: Array[Vector2] = []
			for lane in free:
				var low := maxf(lane.x, minf(wanted[i], wanted[i + 1]))
				var high := minf(lane.y, maxf(wanted[i], wanted[i + 1]))
				if low <= high:
					pinned.append(Vector2(low, high))
			free = pinned
		lanes[i] = free
	return {"lanes": lanes, "wanted": wanted, "dips": dips}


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
				var cost := float(costs[j]) + _off_cost(y, wanted[i + 1]) + absf(join - wanted[i]) * 0.2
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
		var cost := float(costs[j]) + _off_cost(y, wanted[-1]) * 4.0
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
