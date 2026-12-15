extends SceneTree
# Issue 4025 (Ryan's Dec 15 2026 playtest, option 2A): "We need to take a pass at movement, especially vertical. It feels very
# odd the way they just go up and down, it doesn't feel very space-like, it just feels very random."
# Proves the calm battle plane:
#   a. every warship class prefers y = 0 for every id (no md5 scatter), strike craft keep WING, and a parked fleet with
#      room rests exactly on the plane with no drop-line;
#   b. a clear move stays completely flat (no clearance profile, no vertical excursion, no climb pitch);
#   c. a true overlap pass clears every frame, never climbs higher than the least clearing height, climbs over a long
#      rate-limited shoulder (no hop), prefers over to under, and pitches the nose gently inside its cap;
#   d. nothing here draws from the global random stream, the rules route and facing are untouched, and Reduce motion
#      flies level;
#   e. idle station keeping is calm: a slow, shallow heave, near-flat on a capital, and a slow base swell.
const GUARD := preload("res://tools/ci/check_guard.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const BOARD := preload("res://render/board.gd")
const SV := preload("res://render/ship_view.gd")
const ALT := preload("res://render/altitude_band.gd")
const HT := preload("res://render/hull_table.gd")
const THRUST := preload("res://fx/thrust_profile.gd")
const IDLE := preload("res://fx/fx_idle.gd")
const DT := 1.0 / 60.0
const WARSHIPS := ["Dreadnought", "Battleship", "Super-dreadnought", "Battle-barge", "Bio-titan", "Ark", "Tomb-ark",
	"Station", "Cruiser", "Destroyer", "Transport", "Carrier", "Frigate", "Escort", "Corvette"]

var fails: Array[String] = []
var battle: Node3D
var world: Node3D


func _init() -> void:
	# Station keeping is measured on its own below (e); the flight checks run on a still hull like movement_playback_check.
	OS.set_environment("VS_IDLE_MOTION", "0")
	GUARD.arm(self, "calm_plane_4025_check")
	_run.call_deferred()


func _check(ok: bool, why: String) -> void:
	if not ok:
		fails.append(why)


func _unit(id: String, cls: String, q: int, r: int, facing: int, size: float) -> Dictionary:
	return {"id": id, "fac": "voidsworn", "cls": cls, "q": q, "r": r, "facing": facing,
		"size": size, "side": "player", "dead": false, "squadron": false}


# The production fit on a box mesh (movement_playback_check's fixture), so the check needs no art pack.
func _ship(u: Dictionary) -> SV:
	var sv := SV.new()
	world.add_child(sv)
	sv.u = u
	sv.code = HT.code_for(u.fac, u.cls)
	sv.fac = u.fac
	sv.tp = THRUST.of(u.fac)
	sv.L = HT.drawn_length(sv.code, u.cls)
	sv.hull = Node3D.new()
	sv.add_child(sv.hull)
	var mesh := BoxMesh.new()
	mesh.size = Vector3(1.0, 0.25, 0.35)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	sv.hull.add_child(mi)
	sv.meshes.append(mi)
	sv._fit()
	sv._ring()
	sv.snap_to(battle.board.hex_world(u.q, u.r), SV.yaw_of(u.facing))
	sv.set_process(false)
	battle.views[u.id] = sv
	battle.VU[u.id] = u
	battle._set_rest_band(u, sv)
	return sv


func _clear_views() -> void:
	for id in battle.views:
		var sv = battle.views[id]
		if is_instance_valid(sv):
			sv.free()
	battle.views.clear()
	battle.VU.clear()


func _box_gap(p: Vector3, half: Vector3, yaw: float, box: Dictionary) -> float:
	var b: Vector3 = box.pos
	var bh: Vector3 = box.half
	return maxf(ALT.flat_gap(p, half, yaw, b, bh, float(box.yaw)), absf(p.y - b.y) - half.y - bh.y)


# Plays a planned glide at 60 Hz on the live view and reports what the hull did vertically.
func _fly(sv: SV, u: Dictionary, path: Array, boxes: Array) -> Dictionary:
	var rules_path := path.duplicate(true)
	var data: Dictionary = battle._glide_plan_data(sv, u, path, false)
	var preview: Dictionary = battle._preview_flight(u, path, false)
	sv.calm = battle.reduce_motion
	sv.play_glide(data.steps, data.unit_s, data.opts)
	var half: Vector3 = data.opts.clear_half
	var out := {"max_y": 0.0, "min_y": 0.0, "max_rate": 0.0, "max_acc": 0.0, "max_nod": 0.0, "max_climb": 0.0, "min_gap": INF, "frames": 0,
		"profile": not sv.gl_clearance.is_empty(), "preview_y": 0.0, "clear_half": half}
	for p: Vector3 in preview.points:
		out.preview_y = maxf(out.preview_y, absf(p.y - sv.band_y))
	var last_y := sv.visual_position().y
	var last_v := 0.0
	while sv.burning() and out.frames < 1200:
		sv._step_motion(DT)
		var vy := (sv.visual_position().y - last_y) / DT
		if out.frames > 0:
			out.max_acc = maxf(out.max_acc, absf(vy - last_v) / DT)
		last_v = vy
		var y := sv.visual_position().y - sv.band_y
		out.max_y = maxf(out.max_y, y)
		out.min_y = minf(out.min_y, y)
		out.max_rate = maxf(out.max_rate, absf(sv.visual_position().y - last_y) / DT)
		last_y = sv.visual_position().y
		out.max_nod = maxf(out.max_nod, absf(sv.nod))
		if sv.glide:
			out.max_climb = maxf(out.max_climb, absf(sv._gl_climb_pitch(sv.gl_p, Vector3.ZERO)))
		for box in boxes:
			out.min_gap = minf(out.min_gap, _box_gap(sv.visual_position(), half, sv.cur_yaw, box))
		out.frames += 1
	_check(sv.position.distance_to(battle.board.hex_world(path[-1].q, path[-1].r)) < 0.001, "the move ends on the rules hex")
	_check(absf(angle_difference(sv.cur_yaw, SV.yaw_of(path[-1].f))) < 0.0001, "the move keeps the rules facing")
	_check(path == rules_path, "planning and playback leave the rules route untouched")
	return out


# a. one calm plane for every warship class, wings above it
func _bands() -> void:
	for cls in WARSHIPS:
		var seen := {}
		for i in 60:
			seen[ALT.height({"id": "%s_%d" % [cls, i], "cls": cls})] = true
			seen[ALT.height({"id": "e%d" % i, "cls": cls, "side": "enemy"})] = true
		_check(seen.size() == 1 and seen.has(0.0), "%s holds the battle plane for every id (heights %s)" % [cls, str(seen.keys())])
	_check(ALT.height({"id": "w", "cls": "Squadron", "squadron": true}) == ALT.WING, "a squadron patrols at WING")
	_check(ALT.height({"id": "w2", "cls": "Fighter", "squadron": true}) == ALT.WING, "any strike wing patrols at WING")
	_check(ALT.WING >= SV.DROP_MIN * 8.0, "strike craft read clearly above the ship plane")
	# a parked fleet with room: every hull rests on the plane and draws no drop-line
	var fleet := [_unit("p_dread", "Dreadnought", 0, 0, 0, 1.18), _unit("p_cru", "Cruiser", 4, 0, 1, 0.78),
		_unit("p_des", "Destroyer", 0, 4, 2, 0.6), _unit("p_fri", "Frigate", 4, 4, 3, 0.46),
		_unit("p_car", "Carrier", 8, 0, 0, 0.78), _unit("p_tra", "Transport", 8, 4, 5, 0.6)]
	for u in fleet:
		var sv := _ship(u)
		_check(sv.band_y == 0.0, "%s with room rests exactly on the plane (%.3f)" % [u.cls, sv.band_y])
		_check(sv.drop == null, "%s on the plane draws no drop-line" % u.cls)
	_clear_views()


# b. a clear move is completely flat
func _clear_moves() -> void:
	for cls in ["Frigate", "Cruiser", "Dreadnought"]:
		var size := {"Frigate": 0.46, "Cruiser": 0.78, "Dreadnought": 1.18}
		var u := _unit("flat_" + cls, cls, 0, 0, 0, size[cls])
		var sv := _ship(u)
		# neighbours two hexes off the route (and one far off on the other side): nothing to clear
		_ship(_unit("far_a", "Cruiser", 2, -3, 1, 0.78))
		_ship(_unit("far_b", "Frigate", 4, 3, 0, 0.46))
		var path := [{"q": 1, "r": 0, "f": 0}, {"q": 2, "r": 0, "f": 0}, {"q": 3, "r": 0, "f": 0},
			{"q": 3, "r": 0, "f": 1, "rot": true}, {"q": 3, "r": 1, "f": 1}]
		var flown := _fly(sv, u, path, [])
		_check(not flown.profile, "%s: a clear move builds no clearance profile" % cls)
		_check(flown.max_y < 1e-5 and flown.min_y > -1e-5, "%s: a clear move stays exactly on the plane (%.4f to %.4f)" % [cls, flown.min_y, flown.max_y])
		_check(flown.preview_y < 1e-5, "%s: the planned line stays on the plane (%.4f)" % [cls, flown.preview_y])
		_check(flown.max_climb == 0.0, "%s: no climb pitch on a flat move" % cls)
		_check(sv.band_y == 0.0, "%s: parks on the plane" % cls)
		_clear_views()


# c (unit). A tight pass on the plane: the least clearing height, a long gentle shoulder, over rather than under.
func _profile_shape() -> void:
	var half := Vector3(5.0, 1.2, 1.5)
	var box := {"pos": Vector3(30.0, 0.0, 0.0), "yaw": 0.0, "half": half}
	var speed := 10.0
	var dur := 6.0
	var pose := func(t: float) -> Array: return [Vector3(t * speed, 0.0, 0.0), 0.0]
	var sol := ALT.clearance_profile(pose, dur, half, 0.0, [box], INF)
	var h: PackedFloat32Array = sol.height
	_check(not h.is_empty(), "a hull flying straight through a parked hull on the plane gets a clearance")
	if h.is_empty():
		return
	var lead: float = sol.lead
	var per_unit := float(h.size() - 1) / (dur + 2.0 * lead)
	var need := half.y * 2.0 + ALT.CLEAR_MARGIN
	var peak := 0.0
	var low := 0.0
	var slope := 0.0
	var rise_at := INF
	var block_at := INF
	var worst := INF
	for i in h.size():
		var t := clampf(i / per_unit - lead, 0.0, dur)
		peak = maxf(peak, h[i])
		low = minf(low, h[i])
		if i > 0:
			slope = maxf(slope, absf(h[i] - h[i - 1]) * per_unit)
			# every half slice between two knots stays clear (the playback reads the knots linearly)
			var tm := clampf((i - 0.5) / per_unit - lead, 0.0, dur)
			worst = minf(worst, _box_gap(Vector3(tm * speed, (h[i] + h[i - 1]) * 0.5, 0.0), half, 0.0, box))
		worst = minf(worst, _box_gap(Vector3(t * speed, h[i], 0.0), half, 0.0, box))
		if h[i] > 0.01 and is_inf(rise_at):
			rise_at = t
		if is_inf(block_at) and ALT.flat_gap(Vector3(t * speed, 0.0, 0.0), half, 0.0, box.pos, half, 0.0) <= ALT.SIDE_MARGIN:
			block_at = t
	print("4025 pass profile: need %.2f, peak %.2f, low %.2f, steepest %.2f per unit, rise %.2f units before contact, worst gap %.3f"
		% [need, peak, low, slope, block_at - rise_at, worst])
	_check(worst > 0.0, "the pass clears the parked hull on every knot and between them (%.3f)" % worst)
	_check(peak <= need + 1e-3, "the clearance is the least height that clears, no more (%.2f of %.2f)" % [peak, need])
	_check(low >= -1e-4, "a symmetric pass goes over the parked hull, never under it (%.3f)" % low)
	# the raised-cosine shoulder: steepest near need * PI / 2 / ramp (a little allowance for the final easing)
	var ramp := maxf(ALT.CLIMB_RAMP_MIN, need / ALT.CLIMB_RATE)
	_check(slope <= need * PI * 0.5 / ramp * 1.1, "the climb is a gentle shoulder (%.2f per unit, limit %.2f)" % [slope, need * PI * 0.5 / ramp * 1.1])
	_check(block_at - rise_at >= ramp * 0.8, "the hull starts its climb well before the tight spot (%.2f units)" % (block_at - rise_at))
	_check(h[0] == 0.0 and h[-1] == 0.0, "the pass leaves from and returns to the plane")
	# the old profile (an 18 slice reach) climbed in under half a unit: this shoulder is more than twice as long
	_check(block_at - rise_at > 18.0 / 45.0 * 2.0, "no hop: the shoulder is more than twice the old 0.4 unit ramp")
	# no profile at all when the parked hull is beside the route rather than on it
	var beside := {"pos": Vector3(30.0, 0.0, 9.0), "yaw": 0.0, "half": half}
	_check((ALT.clearance_profile(pose, dur, half, 0.0, [beside], INF).height as PackedFloat32Array).is_empty(),
		"a hull beside the route (no fitted overlap) never lifts the mover")
	# rest: two hulls parked on one spot sit one above the other, the newcomer over the old one
	var rest_y := ALT.resting_band(Vector3(30.0, 0.0, 0.0), 0.0, half, 0.0, 0.0, [box], false)
	_check(rest_y >= need - 1e-3 and rest_y <= need + 1e-3, "an overlapping parked hull takes the least clearing height above (%.2f)" % rest_y)


# c (live view). A frigate flies through an allied cruiser's hex: clear on every frame, a smooth bounded climb, a gentle pitch.
func _overlap_pass() -> void:
	var u := _unit("pass_fri", "Frigate", 0, 0, 0, 0.46)
	var sv := _ship(u)
	var ally := _ship(_unit("pass_ally", "Cruiser", 2, 0, 1, 0.78))
	var boxes: Array = battle._hull_obstacles(sv)
	var path := [{"q": 1, "r": 0, "f": 0}, {"q": 2, "r": 0, "f": 0}, {"q": 3, "r": 0, "f": 0}, {"q": 4, "r": 0, "f": 0}]
	var flown := _fly(sv, u, path, boxes)
	var half: Vector3 = flown.clear_half
	var ah: Vector3 = battle._flight_half(ally, 0.0, ally.rest_scale)
	var need := half.y + ah.y + ALT.CLEAR_MARGIN + absf(ally.band_y)
	print("4025 live pass: profile %s, peak %.2f (need %.2f), min gap %.3f, fastest climb %.2f u/s, hardest vertical accel %.1f u/s2, nod %.2f deg, climb pitch %.2f deg"
		% [str(flown.profile), flown.max_y, need, flown.min_gap, flown.max_rate, flown.max_acc, rad_to_deg(flown.max_nod), rad_to_deg(flown.max_climb)])
	# the old wide easing passes ran a straight ramp into the plateau: 8.2 u/s to 0 in one frame (492 u/s2 on this pass)
	_check(flown.max_acc < 80.0, "no hop: the climb's vertical speed changes smoothly (%.1f u/s2)" % flown.max_acc)
	_check(flown.profile, "flying through an allied hull's hex builds a clearance")
	_check(flown.min_gap > 0.0, "the frigate never clips the cruiser (worst gap %.3f)" % flown.min_gap)
	_check(flown.max_y <= need + 0.05, "the climb is no higher than the least clearing height (%.2f of %.2f)" % [flown.max_y, need])
	_check(flown.min_y > -1e-3, "it passes over, not under (%.3f)" % flown.min_y)
	_check(flown.max_climb <= deg_to_rad(ALT.CLIMB_PITCH_MAX) + 1e-5 and flown.max_climb > 0.0,
		"the nose pitches into the climb, inside its cap (%.2f deg)" % rad_to_deg(flown.max_climb))
	var nod_cap := deg_to_rad(SV.GL_NOD[1] * 0.6 + ALT.CLIMB_PITCH_MAX)
	_check(flown.max_nod <= nod_cap + 1e-4, "the total trim nod stays small (%.2f deg)" % rad_to_deg(flown.max_nod))
	_check(sv.band_y == 0.0, "the frigate settles back onto the plane past the cruiser")
	# Reduce motion: the same pass flies level (no pitch), and the clearance box carries no pitch pad
	sv.snap_to(battle.board.hex_world(0, 0), 0.0)
	battle._set_rest_band(u, sv)
	sv.nod = 0.0   # the setting holds for a whole battle; start the calm flight from a level hull
	battle.reduce_motion = true
	var calm := _fly(sv, u, path, boxes)
	_check(calm.max_nod == 0.0, "Reduce motion: no nod or climb pitch (%.3f)" % calm.max_nod)
	_check(calm.min_gap > 0.0, "Reduce motion: still clear (%.3f)" % calm.min_gap)
	var level_half: Vector3 = battle._flight_half(sv, battle._bank_limit(u))
	_check(is_equal_approx((calm.clear_half as Vector3).y, level_half.y), "Reduce motion: no pitch pad on the clearance box")
	battle.reduce_motion = false
	_clear_views()


# d. nothing here draws from the global random stream (the rules keep their own seeded stream; the parity check proves them)
func _no_random_draws() -> void:
	seed(4025)
	var want := randi()
	seed(4025)
	for cls in WARSHIPS:
		ALT.height({"id": "rng_" + cls, "cls": cls})
	var half := Vector3(5.0, 1.2, 1.5)
	ALT.clearance_profile(func(t: float) -> Array: return [Vector3(t * 10.0, 0.0, 0.0), 0.0], 6.0, half, 0.0,
		[{"pos": Vector3(30.0, 0.0, 0.0), "yaw": 0.0, "half": half}], INF)
	ALT.resting_band(Vector3.ZERO, 0.0, half, 0.0, 0.0, [{"pos": Vector3.ZERO, "yaw": 0.0, "half": half}], true)
	_check(randi() == want, "heights and clearances draw nothing from the global random stream")


# e. calm idle station keeping
func _idle_calm() -> void:
	for faction in IDLE.SWAY:
		for length in [8.0, 18.0, 34.0]:
			var table: float = float(IDLE.SWAY[faction]["heave"]) * length
			var cap: float = table * IDLE.heave_scale(length) + 1e-4
			var top := 0.0
			var rate := 0.0
			var prev := 0.0
			for k in 3600:
				var y := float((IDLE.sway(faction, float(k) / 30.0, 3.3, length)["off"] as Vector3).y)
				top = maxf(top, absf(y))
				if k > 0:
					rate = maxf(rate, absf(y - prev) * 30.0)
				prev = y
			_check(top <= cap, "%s L%.0f: the heave stays calm (%.3f, cap %.3f)" % [faction, length, top, cap])
			_check(top < table * 0.51, "%s L%.0f: at most half the old heave (%.3f of %.3f)" % [faction, length, top, table])
			_check(rate < 0.2, "%s L%.0f: the hull rises and falls slowly (%.3f u/s)" % [faction, length, rate])
	_check(IDLE.heave_scale(34.0) <= IDLE.HEAVE_K * IDLE.CAPITAL_HEAVE + 1e-6, "a capital's heave is near-flat")
	_check(SV.SHIP_BOB <= 0.1 and TAU / SV.SHIP_BOB_W >= 18.0, "the base swell is shallow and slow (%.2f u, %.0f s)" % [SV.SHIP_BOB, TAU / SV.SHIP_BOB_W])


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	battle = BATTLE.new()
	battle.board = BOARD.new()
	battle.path_line = MeshInstance3D.new()
	world.add_child(battle.path_line)
	_bands()
	_clear_moves()
	_profile_shape()
	_overlap_pass()
	_no_random_draws()
	_idle_calm()
	_clear_views()
	battle.board.free()
	battle.free()
	world.free()
	for failure in fails:
		printerr("calm plane 4025: FAIL " + failure)
	print("calm plane 4025: %s" % ("PASS" if fails.is_empty() else "FAIL"))
	quit(0 if fails.is_empty() else 1)
