extends SceneTree
# R466: use the battle adapter and fitted fixture hulls, then step the actual view at 60 Hz.
const GUARD := preload("res://tools/ci/check_guard.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const BOARD := preload("res://render/board.gd")
const SV := preload("res://render/ship_view.gd")
const ALT := preload("res://render/altitude_band.gd")
const CAM := preload("res://render/camera_rig.gd")
const HT := preload("res://render/hull_table.gd")
const THRUST := preload("res://fx/thrust_profile.gd")
const FX := preload("res://fx/fx.gd")
const DT := 1.0 / 60.0
# Same route at 60 Hz on 2856227f2, counting only interior frames under 0.08 units/frame.
const MAIN_STOP_FRAMES := 84

var fails: Array[String] = []
var battle: Node3D
var world: Node3D


func _init() -> void:
	# Issue 3157: idle motion defaults on now; its clearance and dive heights assume a still hull, so this check runs with it off
	# (idle_motion_check covers the motion and its jets).
	OS.set_environment("VS_IDLE_MOTION", "0")
	GUARD.arm(self, "movement_playback_check")
	_run.call_deferred()


func _check(ok: bool, why: String) -> void:
	if not ok:
		fails.append(why)


func _unit(id: String, cls: String, q: int, r: int, facing: int, size: float) -> Dictionary:
	return {"id": id, "fac": "sunward", "cls": cls, "q": q, "r": r, "facing": facing,
		"size": size, "side": "player", "dead": false, "squadron": cls == "Squadron"}


func _ship(u: Dictionary) -> Node3D:
	var sv := SV.new()
	world.add_child(sv)
	var start: Vector3 = battle.board.hex_world(u.q, u.r)
	if u.squadron:
		sv.setup(u, start, false)
	else:
		# Run the production fit without depending on the local art pack.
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
		sv.snap_to(start, SV.yaw_of(u.facing))
	sv.set_process(false)
	battle.views[u.id] = sv
	battle.VU[u.id] = u
	battle._set_rest_band(u, sv)
	return sv


func _bend() -> Array:
	return [{"q": 1, "r": 0, "f": 0}, {"q": 2, "r": 0, "f": 0}, {"q": 3, "r": 0, "f": 0},
		{"q": 3, "r": 0, "f": 1, "rot": true}, {"q": 3, "r": 1, "f": 1},
		{"q": 3, "r": 2, "f": 1}, {"q": 3, "r": 3, "f": 1}]


func _preview_error(p: Vector3, line: PackedVector3Array) -> float:
	var best := INF
	for i in line.size() - 1:
		var a := line[i] + Vector3.UP * BATTLE.PATH_LINE_LIFT
		var b := line[i + 1] + Vector3.UP * BATTLE.PATH_LINE_LIFT
		best = minf(best, p.distance_to(Geometry3D.get_closest_point_to_segment(p, a, b)))
	return best


func _box_gap(p: Vector3, half: Vector3, yaw: float, box: Dictionary) -> float:
	var b: Vector3 = box.pos
	var bh: Vector3 = box.half
	return maxf(ALT.flat_gap(p, half, yaw, b, bh, float(box.yaw)), absf(p.y - b.y) - half.y - bh.y)


func _fly(sv, u: Dictionary, path: Array, boxes: Array, dt := DT, hurry := 1.0) -> Dictionary:
	var rules_path := path.duplicate(true)
	var data: Dictionary = battle._glide_plan_data(sv, u, path, false)
	var line: PackedVector3Array = battle._preview_flight(u, path, false).points
	sv.calm = battle.reduce_motion
	sv.speed_k = hurry
	sv.play_glide(data.steps, data.unit_s, data.opts)
	var half: Vector3 = data.opts.clear_half
	var start: Vector3 = sv.position
	var last: Vector3 = start
	var finish: Vector3 = battle.board.hex_world(path[-1].q, path[-1].r)
	var stops := 0
	var frames := 0
	var bank := 0.0
	var err := 0.0
	var peak := 0.0
	var slip := 0.0
	var peak_lift := 0.0
	var min_y := start.y
	var last_rise := 0.0
	var peak_accel := 0.0
	var peak_rise := 0.0
	var peak_pitch := 0.0
	var min_gaps := PackedFloat32Array()
	min_gaps.resize(boxes.size())
	min_gaps.fill(INF)
	var samples := []
	var frame_limit := ceili(12.0 / dt)
	while sv.burning() and frames < frame_limit:
		if is_instance_valid(sv.fx_clock):
			sv.fx_clock.now += dt
		sv._step_motion(dt)
		var p: Vector3 = sv.position
		peak_lift = maxf(peak_lift, absf(p.y))
		min_y = minf(min_y, p.y)
		var rise := (p.y - last.y) / dt
		peak_rise = maxf(peak_rise, absf(rise))
		peak_accel = maxf(peak_accel, absf(rise - last_rise) / dt)
		last_rise = rise
		peak_pitch = maxf(peak_pitch, absf(rad_to_deg(sv.nod)))
		var d := Vector2(p.x - last.x, p.z - last.z)
		var from_start := Vector2(p.x - start.x, p.z - start.z).length()
		var to_finish := Vector2(p.x - finish.x, p.z - finish.z).length()
		peak = maxf(peak, d.length())
		samples.append([d, float(sv.cur_yaw)])
		if from_start > 5.0 and to_finish > 5.0 and d.length() < 0.08 * dt / DT:
			stops += 1
		if start != finish:
			err = maxf(err, _preview_error(p + Vector3.UP * sv.band_y, line))
		for i in boxes.size():
			min_gaps[i] = minf(min_gaps[i], _box_gap(sv.visual_position(), half, sv.cur_yaw, boxes[i]))
		bank = maxf(bank, absf(rad_to_deg(sv.bank)))
		last = p
		frames += 1
	for row in samples:
		var d: Vector2 = row[0]
		if d.length() > peak * 0.25 and d.length() > 1e-4:
			var nose := Vector2(cos(row[1]), -sin(row[1]))
			slip = maxf(slip, absf(rad_to_deg(nose.angle_to(d))))
	_check(sv.position.distance_to(finish) < 0.001, "move stays on the exact rules end hex")
	_check(absf(angle_difference(sv.cur_yaw, SV.yaw_of(path[-1].f))) < 0.0001, "move keeps the rules facing")
	_check(path == rules_path, "preview and playback leave the rules route untouched")
	_check(frames < frame_limit, "move finishes")
	return {"frames": frames, "stops": stops, "bank": bank, "preview": err, "gap": min_gaps, "slip": slip,
		"lift": peak_lift, "min_y": min_y, "rise": peak_rise, "accel": peak_accel, "pitch": peak_pitch}


func _soft_turns() -> void:
	var path := _bend()
	for cls in ["Frigate", "Cruiser", "Dreadnought"]:
		var size := {"Frigate": 0.46, "Cruiser": 0.78, "Dreadnought": 1.18}
		var u := _unit("soft", cls, 0, 0, 0, size[cls])
		var sv = _ship(u)
		var result := _fly(sv, u, path, [])
		_check(result.lift == 0.0 and sv.band_y == 0.0 and sv.gl_clearance.is_empty(), cls + " stays exactly level on an open bend")
		print("%s corner: %d frames, %d stops, %.2f deg bank, %.2f deg slip, %.3f preview delta" % [
			cls, result.frames, result.stops, result.bank, result.slip, result.preview])
		var bank_range := {"Frigate": Vector2(6.0, 14.0), "Cruiser": Vector2(4.0, 6.0), "Dreadnought": Vector2(0.0, 0.0)}   # R554: capitals stay level
		var bounds: Vector2 = bank_range[cls]
		_check(result.bank >= bounds.x and result.bank <= bounds.y, cls + " banks in its class range")
		_check(result.slip < 5.0 and result.preview <= 0.5, cls + " follows the preview without slipping")
		if cls == "Frigate":
			_check(result.stops <= MAIN_STOP_FRAMES * 0.6, "mid-move stops cut by at least 40 percent from main")
			battle.reduce_motion = true
			sv.snap_to(battle.board.hex_world(0, 0), 0.0)
			var calm := _fly(sv, u, path, [])
			_check(calm.bank == 0.0 and calm.preview <= 0.5, "reduce motion removes bank without splitting preview from flight")
			battle.reduce_motion = false
		battle.views.erase(u.id)
		battle.VU.erase(u.id)
		sv.free()


func _level_flight() -> void:
	var u := _unit("level", "Frigate", 0, 0, 0, 0.46)
	var sv = _ship(u)
	var paths := {
		"diagonal5": [{"q": 0, "r": 1, "f": 0, "slip": 1}, {"q": 1, "r": 1, "f": 0},
			{"q": 1, "r": 2, "f": 0, "slip": 1}, {"q": 2, "r": 2, "f": 0}, {"q": 2, "r": 3, "f": 0, "slip": 1}],
		"side1": [{"q": 0, "r": 1, "f": 0, "slip": 1}],
		"back2": [{"q": -1, "r": 0, "f": 0, "rev": 1}, {"q": -2, "r": 0, "f": 0, "rev": 1}],
	}
	for route in paths:
		sv.snap_to(Vector3.ZERO, 0.0)
		var flown := _fly(sv, u, paths[route], [])
		_check(flown.lift == 0.0 and sv.band_y == 0.0, route + " has no vertical wobble")
		_check(flown.bank == 0.0 and sv._gl_run["round"].is_empty(), route + " has no corner or bank")
	battle.views.erase(u.id)
	battle.VU.erase(u.id)
	sv.free()


# Issue 4025: a near miss stays flat and a real crossing takes just the fitted height.
func _calm_plane() -> void:
	var half := Vector3(2.0, 0.5, 1.0)
	var box := {"pos": Vector3(20, 0, 2.04), "yaw": 0.0, "half": half}
	var pose := func(t: float) -> Array: return [Vector3(t * 10.0, 0, 0), 0.0]
	var near := ALT.clearance_profile(pose, 4.0, half, 0.0, [box], INF)
	_check(near.height.is_empty(), "a parallel pass with 0.04 units of air needs no lift")
	var hinted := func(t: float) -> Array: return [Vector3(t * 10.0, -t * (4.0 - t), 0), 0.0]
	var level: PackedFloat32Array = ALT.clearance_profile(hinted, 4.0, half, 0.0, [box], INF).height
	_check(not level.is_empty() and level.count(0.0) == level.size(), "a pass marker alone cannot force a dive")
	box.pos.z = 0.0
	var parked := ALT.resting_band(box.pos, 0.0, half, 0.0, 0.0, [box], true)
	var limit := half.y * 2.0 + ALT.CLEAR_MARGIN
	_check(parked > 0.0 and is_equal_approx(parked, limit), "a tied capital parks above by just the fitted height")
	var profile := ALT.clearance_profile(pose, 4.0, half, 0.0, [box], INF)
	var h: PackedFloat32Array = profile.height
	_check(not h.is_empty(), "overlap requires a clearance curve")
	if not h.is_empty():
		var dt := (4.0 + 2.0 * float(profile.lead)) / (h.size() - 1)
		var speed := 0.0
		var accel := 0.0
		var peak := 0.0
		var min_h := INF
		var gap := INF
		for i in h.size():
			var p: Vector3 = pose.call(clampf(i * dt - profile.lead, 0.0, 4.0))[0]
			p.y = h[i]
			gap = minf(gap, _box_gap(p, half, 0.0, box))
			min_h = minf(min_h, h[i])
			peak = maxf(peak, h[i])
			if i > 0:
				speed = maxf(speed, absf(h[i] - h[i - 1]) / dt)
			if i > 1:
				accel = maxf(accel, absf(h[i] - 2.0 * h[i - 1] + h[i - 2]) / (dt * dt))
		print("Calm crossing: gap %.3f, peak %.3f, speed %.3f, acceleration %.3f" % [gap, peak, speed, accel])
		_check(gap > 0.0 and min_h >= -1e-4 and is_equal_approx(peak, limit), "a tied pass clears above by just the fitted height")
		_check(h[0] == 0.0 and h[-1] == 0.0 and speed < 1.4 and accel < 3.0, "the crossing eases in and out")
	var u := _unit("still", "Frigate", 0, 0, 0, 0.46)
	var sv: SV = _ship(u)
	sv.gl_clear_clock = PackedFloat64Array([0.0, 0.0])
	_check(sv._clear_index(0.5) == 0.0, "a zero-duration clock holds its first sample")
	sv.gl_clear_clock.clear()
	sv.idle_sway = true
	var idle_peak := 0.0
	for frame in 900:
		sv._step_motion(DT)
		idle_peak = maxf(idle_peak, absf(sv.hull.position.y - sv.hull_base.y))
	_check(idle_peak == 0.0, "station keeping holds height with faction sway enabled")
	sv.elev_target = 2.0
	for frame in 180:
		sv._step_motion(DT)
	_check(sv.hull.position.y - sv.hull_base.y > 1.99, "boarding can still trim the level hull")
	battle.views.clear()
	battle.VU.clear()
	sv.free()

	var frigate := _unit("crossing", "Frigate", 0, 0, 0, 0.46)
	var mover: SV = _ship(frigate)
	var ally: SV = _ship(_unit("ally", "Cruiser", 3, 0, 0, 0.78))
	_check(mover.band_y == 0.0 and ally.band_y == 0.0, "both ships start on the plane")
	var path := []
	for q in range(1, 7):
		path.append({"q": q, "r": 0, "f": 0})
	var flown := _fly(mover, frigate, path, battle._hull_obstacles(mover))
	print("Frigate over cruiser: min y %.3f, peak %.3f, gap %.3f, speed %.3f, pitch %.3f, acceleration %.3f" % [
		flown.min_y, flown.lift, flown.gap[0], flown.rise, flown.pitch, flown.accel])
	_check(flown.min_y >= -1e-3 and flown.lift > 0.0 and flown.gap[0] > 0.0 and mover.band_y == 0.0,
		"the frigate passes over its ally and returns to the plane")
	_check(flown.rise <= SV.TRIM_SPEED + 0.1 and flown.pitch > 0.0 and flown.pitch <= SV.TRIM_LIMIT and flown.accel < 10.0,
		"the frigate eases over the cruiser with gentle nose trim")
	battle.views.clear()
	battle.VU.clear()
	mover.free()
	ally.free()


func _crowd() -> void:
	var u := _unit("mover", "Dreadnought", 0, 0, 0, 1.18)
	var mover = _ship(u)
	var ally = _ship(_unit("ally", "Cruiser", 2, -1, 1, 0.78))
	var other = _ship(_unit("other_ally", "Battleship", 4, 0, 2, 0.97))
	var foe_u := _unit("foe", "Cruiser", 2, 2, 0, 0.78)
	foe_u.side = "enemy"
	var foe = _ship(foe_u)
	battle.V = {"terrain": {"3,2": "rock"}}
	var path := _bend()
	path[5]["over"] = 1
	var cold_at := Time.get_ticks_usec()
	battle._path_dots(u, {"path": path})
	var cold_us := Time.get_ticks_usec() - cold_at
	var mesh: Mesh = battle.path_line.mesh
	var warm_at := Time.get_ticks_usec()
	battle._path_dots(u, {"path": path.duplicate(true)})
	var warm_us := Time.get_ticks_usec() - warm_at
	print("Crowded hover geometry and mesh: %.3f ms cold, %.3f ms cached" % [cold_us / 1000.0, warm_us / 1000.0])
	_check(battle.path_line.mesh == mesh, "repeated hover keeps the solved mesh")
	_check(battle.path_line.visible and battle.path_line.mesh != null, "the battle publishes the crowded flight as a blue strip")
	var boxes: Array = battle._hull_obstacles(mover)
	boxes.append(battle._rock_box(3, 2))
	var result := _fly(mover, u, path, boxes)
	print("Crowded capital: clearance %s, %.3f preview delta" % [str(result.gap), result.preview])
	for gap in result.gap:
		_check(gap > 0.0, "crowded move leaves positive fitted-box clearance to every hull and rock")
	_check(result.preview <= 0.5 and result.bank == 0.0, "crowded preview remains exact and the capital stays level (R554)")
	for rate in [30, 144]:
		mover.snap_to(Vector3.ZERO, 0.0)
		battle._set_rest_band(u, mover)
		battle.movement = "brisk"
		var paced := _fly(mover, u, path, boxes, 1.0 / rate, 0.18 if rate == 30 else 1.0)
		_check(paced.preview <= 0.5 and paced.bank == 0.0 and paced.stops == 0,
			"Brisk corner stays continuous at %d Hz (preview %.3f, bank %.2f, stops %d)" % [rate, paced.preview, paced.bank, paced.stops])
		for gap in paced.gap:
			_check(gap > 0.0, "Brisk crowded glide clears every obstacle at %d Hz" % rate)
	battle.movement = "cinematic"
	# issue 3066 (Artoo on PR 3073): a long hull flies a curved opening and closing 60 degree turn past the same crowd
	mover.snap_to(Vector3.ZERO, 0.0)
	battle._set_rest_band(u, mover)
	var swing: Array = [{"q": 0, "r": 0, "f": 5, "rot": true}, {"q": 1, "r": -1, "f": 5}, {"q": 2, "r": -2, "f": 5},
		{"q": 3, "r": -3, "f": 5}, {"q": 3, "r": -3, "f": 0, "rot": true}]
	var swung := _fly(mover, u, swing, boxes)
	print("Crowded capital, curved start and end: clearance %s, %.3f preview delta" % [str(swung.gap), swung.preview])
	_check(mover.gl_cv0 > 0.0 and mover.gl_cv1 < INF, "the swing route flies a curved start and end (R554)")
	for gap in swung.gap:
		_check(gap > 0.0, "a curved start and end past the crowd clears every hull and rock")
	_check(swung.preview <= 0.5 and swung.bank == 0.0, "the curved swing follows its preview and the capital stays level")
	battle.views.clear()
	battle.VU.clear()
	battle.V.clear()
	for ship in [mover, ally, other, foe]:
		ship.free()


func _landing_preview_and_nozzles() -> void:
	var u := _unit("landing", "Dreadnought", 0, 0, 0, 1.18)
	var sv: SV = _ship(u)
	var peer: SV = _ship(_unit("landing_peer", "Dreadnought", 4, 0, 3, 1.18))
	var path: Array = [{"q": 1, "r": 0, "f": 0}, {"q": 2, "r": 0, "f": 0}, {"q": 3, "r": 0, "f": 0}]
	var st: Dictionary = path[-1].duplicate()
	st["path"] = path
	var aim := Vector3(sv.L * 0.36, sv.hull_lift + 0.2, sv.half_w)
	var jet := sv.jet_point(aim, Vector3.BACK)
	_check(jet.is_finite(), "the fitted fixture has a live nozzle")
	sv.set_band(4.5)
	_check(sv.jet_point(aim, Vector3.BACK).is_equal_approx(jet + Vector3.UP * 4.5), "jet_point follows rising band_y")
	sv.set_band(0.0)
	_check(sv.jet_point(aim, Vector3.BACK).is_equal_approx(jet), "jet_point follows falling band_y")
	sv.nod = 0.03
	sv.bank = 0.10
	sv._step_motion(DT)
	var trim := Basis(Vector3.BACK, sv.nod) * Basis(Vector3.RIGHT, sv.bank)
	var centre := Vector3.UP * sv.hull_lift
	var bob := sv.hull.position - (centre + trim * (sv.hull_base - centre))
	_check(sv.jet_point(aim, Vector3.BACK).is_equal_approx(centre + trim * (jet - centre) + bob), "nozzle point follows bank, nod and bob")
	_check((sv._jet_motion().basis * Vector3.BACK).is_equal_approx(trim * Vector3.BACK), "the jet direction follows bank and nod")
	sv.snap_to(Vector3.ZERO, 0.0)
	peer.set_band(-1.0)
	var outbound: Dictionary = battle._path_dots(u, st)
	peer.set_band(-2.0)
	var landed: Dictionary = battle._path_dots(u, st)
	_check(outbound.mesh != landed.mesh, "a changed obstacle altitude invalidates the cached mesh")
	var separation := sv.flight_half.y + peer.flight_half.y
	_check(landed.end_band + sv.hull_lift - peer.rest_position().y >= separation, "the overlapping capital clears its peer")
	_check_landing(u, sv, st, landed)
	_fly(sv, u, path, battle._hull_obstacles(sv))
	_check(is_equal_approx(sv.band_y, float(landed.end_band)), "flight parks at the same height the ghost showed")
	var back := [{"q": 2, "r": 0, "f": 0, "rev": 1}, {"q": 1, "r": 0, "f": 0, "rev": 1},
		{"q": 0, "r": 0, "f": 0, "rev": 1}]
	st = back[-1].duplicate()
	st["path"] = back
	var returning: Dictionary = battle._path_dots(u, st)
	_check(returning.end_band == 0.0, "an open landing takes the capital back to the plane")
	for p: Vector3 in returning.points:
		_check(p.y >= -0.001, "the returning capital's line stays above the plane")
	_check_landing(u, sv, st, returning)
	var returned := _fly(sv, u, back, battle._hull_obstacles(sv))
	_check(returned.preview <= 0.5 and sv.band_y == 0.0, "preview matches the actual descent to the plane")
	battle._ghost_clear()
	battle.views.clear()
	battle.VU.clear()
	sv.free()
	peer.free()


func _carrier_rest_band() -> void:
	var u := _unit("carrier_band", "Carrier", 0, 0, 0, 0.78)
	var carrier: SV = _ship(u)
	var peer: SV = _ship(_unit("carrier_peer", "Cruiser", 4, 0, 0, 0.78))
	carrier.flight_half = Vector3(13, 0.5, 3)
	peer.flight_half = carrier.flight_half
	peer.set_band(ALT.height(u) + carrier.hull_lift - peer.hull_lift)
	var path := [{"q": 1, "r": 0, "f": 0}, {"q": 2, "r": 0, "f": 0}, {"q": 3, "r": 0, "f": 0}]
	var preview: Dictionary = battle._preview_flight(u, path, false)
	carrier.snap_to(battle.board.hex_world(3, 0), 0.0)
	battle._set_rest_band(u, carrier)
	var shift := absf(carrier.band_y - ALT.height(u))
	# issue 2471: a rest pose (drawn turn or slide) may clear the neighbour first; the band only splits what it cannot
	var posed := absf(carrier.rest_yaw) > 0.001 or carrier.rest_shift != Vector3.ZERO
	_check(is_equal_approx(carrier.band_y, float(preview.end_band)) and shift < 4.5 and (shift > 0.0 or posed)
		and is_equal_approx(carrier.rest_yaw, float(preview.rest_yaw)) and carrier.rest_shift.is_equal_approx(preview.rest_shift),
		"Carrier spawn and flight use the same rest pose and line-ship band separation")
	battle.views.clear()
	battle.VU.clear()
	carrier.free()
	peer.free()


# Issue 2471 (Artoo on PR 2481): a super-dreadnought flies into a hex walled by rocks on five sides. Its drawn hull must
# shrink to clear them at rest, the preview, the played glide and the spawn solve must agree on that pose and band, and
# every frame of the approach (drawn pose at its drawn scale) must clear each rock box by plane or height.
func _pinch_flight() -> void:
	var tables = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	battle.TBL = {"BLOCKING": (tables as Dictionary).get("tables", {}).get("BLOCKING", {})}
	var walls := [[4, 0], [4, -1], [3, -1], [2, 1], [3, 1]]
	var terrain := {}
	for c in walls:
		terrain["%d,%d" % [c[0], c[1]]] = "rock"
	battle.V = {"terrain": terrain}
	var u := _unit("pinch_sd", "Super-dreadnought", 0, 0, 0, 0.9)
	u.fac = "meridian"
	var sv: SV = _ship(u)
	var path := [{"q": 1, "r": 0, "f": 0}, {"q": 2, "r": 0, "f": 0}, {"q": 3, "r": 0, "f": 0}]
	var preview: Dictionary = battle._preview_flight(u, path, false)
	var data: Dictionary = battle._glide_plan_data(sv, u, path, false)
	var boxes: Array = []
	for c in walls:
		boxes.append(battle._rock_box(int(c[0]), int(c[1])))
	sv.play_glide(data.steps, data.unit_s, data.opts)
	var worst := INF
	var frames := 0
	while (sv.burning() or frames < 240) and frames < 1200:
		sv._step_motion(DT)
		# the drawn hull as it is on screen this frame: rest twist, slide and scale on the flown pose
		var at: Vector3 = sv.visual_position()
		var drawn: Vector3 = sv.flight_half * sv._rest_k
		for box in boxes:
			worst = minf(worst, _box_gap(at, drawn, sv.cur_yaw + sv._rest_y, box))
		frames += 1
	u.q = 3
	u.r = 0
	var played := [sv.rest_yaw, sv.rest_shift, sv.rest_scale, sv.band_y]
	battle._set_rest_band(u, sv)
	var solids: Array = []
	for c in walls:
		solids.append_array(battle.REST_POSE.solid_hex_boxes(battle.board.hex_world(int(c[0]), int(c[1]))))
	var solid_gap: float = battle.REST_POSE.worst_gap(sv.rest_position(), sv.rest_half(), sv.rest_heading(), solids)
	_check(sv.rest_scale < 0.999 and is_equal_approx(sv.rest_scale, float(preview.rest_scale))
		and is_equal_approx(float(played[2]), sv.rest_scale), "pinch: the drawn hull shrinks to clear its rocks, preview, glide and spawn agree (%.3f / %.3f / %.3f)"
		% [float(preview.rest_scale), float(played[2]), sv.rest_scale])
	_check(is_equal_approx(sv._rest_k, sv.rest_scale), "pinch: the drawn hull settles at its rest scale (%.3f)" % sv._rest_k)
	_check(solid_gap >= 0.0, "pinch: the settled hull keeps out of every rock hex (gap %.2f)" % solid_gap)
	_check(is_equal_approx(float(played[3]), float(preview.end_band)) and is_equal_approx(sv.band_y, float(preview.end_band)),
		"pinch: glide end, spawn solve and preview land on one band")
	_check(sv.position.distance_to(battle.board.hex_world(3, 0)) < 0.001, "pinch: the rules root stays on its hex")
	_check(worst >= 0.0, "pinch: every frame of the approach clears each rock by plane or height (worst %.2f)" % worst)
	print("movement playback: pinch scale %.3f, solid gap %.2f, worst approach gap to a rock %.2f" % [sv.rest_scale, solid_gap, worst])
	# Codex round 3: a hull drawn smaller keeps its solved height. At a raised band with bob off, the drawn mesh's centre is
	# where visual_position() says, and its box is the fitted box at the rest scale.
	sv.calm = true
	sv.set_band(6.0)
	for i in 4:
		sv._step_motion(DT)
	var mi: MeshInstance3D = sv.meshes[0]
	var box: AABB = mi.global_transform * mi.get_aabb()
	var centre_off := box.get_center().distance_to(sv.visual_position())
	var drawn_y := box.size.y * 0.5
	_check(centre_off < 0.01 and absf(drawn_y - sv.rest_half().y) < 0.05 * sv.rest_half().y + 0.01,
		"pinch: at band 6.00 and scale %.2f the drawn hull centres on its solved height (off %.3f, half height %.2f vs %.2f)"
		% [sv.rest_scale, centre_off, drawn_y, sv.rest_half().y])
	sv.set_band(float(preview.end_band))
	sv.calm = false
	for i in 4:
		sv._step_motion(DT)
	# Codex round 3: the departure preview leaves from the live eased rest pose (scale 0.85 here), not a full-size model.
	var away := [{"q": 3, "r": 0, "f": 3, "rot": true}, {"q": 2, "r": 0, "f": 3}, {"q": 1, "r": 0, "f": 3}]
	var leave: Dictionary = battle._preview_flight(u, away, false)
	var start_k: float = battle._preview_model.gl_start_rest_scale
	var live_k: float = sv._rest_k
	var gone := _fly(sv, u, away, [])
	_check(live_k < 0.999 and is_equal_approx(start_k, live_k),
		"pinch: the departure preview starts at the live drawn scale (%.3f, ship %.3f)" % [start_k, live_k])
	_check(float(gone.preview) <= 0.5, "pinch: the departure flies the previewed line (delta %.3f)" % float(gone.preview))
	print("movement playback: pinch departure preview scale %.3f, preview delta %.3f, %d points" % [start_k, float(gone.preview),
		(leave.points as PackedVector3Array).size()])
	battle.V = {}
	battle.TBL = {}
	battle.views.clear()
	battle.VU.clear()
	sv.free()


# R497 (Artoo on PR 2508): _pinch_flight above is a render stress case; its end hex puts a two-hex bow on a rock, which the
# rules refuse. This one is a playable two-hex arrival: the route is taken from the rules' own reach, both landing hexes are
# free and rocks wall the stern and bow hexes on every other side. The ghost, every frame of the flight and the settled hull
# must clear each rock.
func _pinch_two_hex() -> void:
	var walls := [[5, 0], [5, -1], [4, 1], [3, 1], [2, 1], [3, -1], [4, -1]]
	# the rules check, on a scenario board shifted to (10, 8) (the geometry does not depend on where it stands)
	var api = load("res://rules/battle_api.gd").new()
	api.load_rules()
	api.new_battle_scenario({"seed": 2501, "fac": "meridian", "enemies": ["h_boss"], "kind": "boss", "obj": "rout", "shape": "open",
		"map": "open", "dep": "line", "sector": 1, "fac_player": "sunward", "admiral": "vex", "fleet": ["harrow"]})
	var R = api.R
	var boss = null
	for x in R.B["units"]:
		if R.hx2(x): boss = x
		else: x["q"] = 2; x["r"] = 2
	var oq := 10; var orr := 8
	R.B["terrain"] = {}
	for c in walls: R.B["terrain"][R.hkey(c[0] + oq, c[1] + orr)] = "rock"
	R._ob.clear()
	boss["q"] = oq; boss["r"] = orr; boss["facing"] = 0; boss["mp"] = 3; boss["turnsLeft"] = 0; boss["postFire"] = false
	var ruled := false
	for st in R.computeReach(boss, true).states:
		if int(st.q) == oq + 3 and int(st.r) == orr and int(st.f) == 0: ruled = true
	_check(ruled and R.footFits(boss, oq + 3, orr, 0), "two-hex pinch: the rules reach stern 3,0 with the bow on 4,0, both free")
	# the same arrival on the screen
	var tables = JSON.parse_string(FileAccess.get_file_as_string("res://rules/data/tables.json"))
	battle.TBL = {"BLOCKING": (tables as Dictionary).get("tables", {}).get("BLOCKING", {})}
	var terrain := {}
	for c in walls:
		terrain["%d,%d" % [c[0], c[1]]] = "rock"
	battle.V = {"terrain": terrain}
	var u := _unit("pinch_sd2", "Super-dreadnought", 0, 0, 0, 0.9)
	u.fac = "meridian"
	u["two_hex"] = true
	var sv: SV = _ship(u)
	sv.foot_shift = Vector3(HT.HEX_ACROSS * 0.5, 0.0, 0.0)
	battle._set_rest_band(u, sv)
	var path := [{"q": 1, "r": 0, "f": 0}, {"q": 2, "r": 0, "f": 0}, {"q": 3, "r": 0, "f": 0}]
	var preview: Dictionary = battle._preview_flight(u, path, false)
	# sol round 2 on PR 2508: the preview model flies with the same two-hex offset, and a one-hex flight of the same route
	# is a different preview (the offset is in the cache key)
	_check(battle._preview_model.foot_shift == sv.foot_shift, "two-hex pinch: the preview model carries the two-hex offset")
	sv.foot_shift = Vector3.ZERO
	var one_hex: Dictionary = battle._preview_flight(u, path, false)
	_check(battle._preview_model.foot_shift == Vector3.ZERO and not is_same(one_hex, preview), "two-hex pinch: the same route flown as one hex gets its own preview")
	# sol round 4: in segment mode the glide inputs (the steps) are the same with or without the offset, so only the offset
	# in the cache key keeps the two-hex and one-hex previews apart
	var was_mode: String = battle.movement
	battle.movement = "segments"
	sv.foot_shift = Vector3(HT.HEX_ACROSS * 0.5, 0.0, 0.0)
	var seg_two: Dictionary = battle._preview_flight(u, path, false)
	sv.foot_shift = Vector3.ZERO
	var seg_one: Dictionary = battle._preview_flight(u, path, false)
	_check(not is_same(seg_one, seg_two) and battle._preview_model.foot_shift == Vector3.ZERO,
		"two-hex pinch: in segment mode, the same steps flown as one hex still get their own preview")
	battle.movement = was_mode
	sv.foot_shift = Vector3(HT.HEX_ACROSS * 0.5, 0.0, 0.0)
	preview = battle._preview_flight(u, path, false)
	var solids: Array = []
	for c in walls:
		solids.append_array(battle.REST_POSE.solid_hex_boxes(battle.board.hex_world(int(c[0]), int(c[1]))))
	# the ghost: the planned rest pose at the landing hexes
	var end_root: Vector3 = battle.board.hex_world(3, 0)
	var ghost_at: Vector3 = end_root + Basis(Vector3.UP, 0.0) * ((preview.rest_shift as Vector3) + sv.foot_shift)
	var ghost_gap: float = battle.REST_POSE.worst_gap(ghost_at, sv.flight_half * float(preview.rest_scale), float(preview.rest_yaw), solids)
	var boxes: Array = []
	for c in walls:
		boxes.append(battle._rock_box(int(c[0]), int(c[1])))
	var data: Dictionary = battle._glide_plan_data(sv, u, path, false)
	sv.play_glide(data.steps, data.unit_s, data.opts)
	var worst := INF
	var frames := 0
	var top_played := -INF
	while (sv.burning() or frames < 240) and frames < 1200:
		sv._step_motion(DT)
		top_played = maxf(top_played, sv.position.y)
		var at: Vector3 = sv.visual_position()
		for box in boxes:
			worst = minf(worst, _box_gap(at, sv.flight_half * sv._rest_k, sv.cur_yaw + sv._rest_y, box))
		frames += 1
	var played_band := sv.band_y
	var end_played: Vector3 = sv.position   # the route line runs through the stern hexes the rules plan
	var top_preview := -INF
	for pt in preview.points:
		top_preview = maxf(top_preview, pt.y)
	print("movement playback: two-hex pinch top preview %.2f, played %.2f" % [top_preview, top_played])
	# sol round 3 on PR 2508: the preview line is the path the hull flies, top height and landing point both
	var end_preview: Vector3 = preview.points[-1]
	var end_miss := Vector2(end_preview.x - end_played.x, end_preview.z - end_played.z).length()
	_check(absf(top_preview - top_played) < 0.05 and end_miss < 0.05,
		"two-hex pinch: the preview tops out and lands where the hull flies (top %.2f / %.2f, landing miss %.2f)" % [top_preview, top_played, end_miss])
	u.q = 3
	u.r = 0
	battle._set_rest_band(u, sv)
	var settled: float = battle.REST_POSE.worst_gap(sv.rest_position(), sv.rest_half(), sv.rest_heading(), solids)
	# sol round 3 on PR 2508: the real ghost node. Its hull transform is rest pose times the hull's own placement, so the
	# rest pose comes back out of it; the ghost must stand where the hull settles and clear every rock hex
	battle._ghost_show(u, {"q": 3, "r": 0, "f": 0}, preview)
	var placed := Transform3D(sv.hull_basis, sv.hull_base + Vector3.UP * (float(preview.end_band) - sv.band_y))
	var ghost_rest: Transform3D = battle.ghost_hull.transform * placed.affine_inverse()
	var real_ghost: Vector3 = battle.ghost.transform * ghost_rest.origin   # the test battle is not in a tree; it stands at the origin
	var ghost_yaw: float = battle.ghost.rotation.y + ghost_rest.basis.get_euler().y
	var real_gap: float = battle.REST_POSE.worst_gap(real_ghost, sv.flight_half * float(preview.rest_scale), ghost_yaw, solids)
	var ghost_miss := Vector2(real_ghost.x - sv.rest_position().x, real_ghost.z - sv.rest_position().z).length()
	_check(ghost_miss < 0.05, "two-hex pinch: the drawn ghost stands where the hull settles, over both landing hexes (miss %.2f)" % ghost_miss)
	_check(real_gap >= 0.0, "two-hex pinch: the drawn ghost keeps out of every rock hex (gap %.2f)" % real_gap)
	battle._ghost_clear()
	# sol round 2 on PR 2508: the preview flies the same drawn centre as playback, so they end on one band
	_check(is_equal_approx(float(preview.end_band), played_band) and is_equal_approx(float(preview.end_band), sv.band_y),
		"two-hex pinch: preview, glide end and spawn solve land on one band (%.2f / %.2f / %.2f)" % [float(preview.end_band), played_band, sv.band_y])
	_check(ghost_gap >= 0.0, "two-hex pinch: the ghost keeps out of every rock hex (gap %.2f)" % ghost_gap)
	_check(worst >= 0.0, "two-hex pinch: every frame of the flight clears each rock by plane or height (worst %.2f)" % worst)
	_check(settled >= 0.0, "two-hex pinch: the settled hull keeps out of every rock hex (gap %.2f)" % settled)
	_check(sv.rest_position().distance_to(end_root + Vector3.UP * sv.rest_position().y) > HT.HEX_ACROSS * 0.25,
		"two-hex pinch: the settled hull sits forward of its stern hex, over both landing hexes")
	print("movement playback: two-hex pinch scale %.3f, ghost gap %.2f, flight gap %.2f, settled gap %.2f" % [sv.rest_scale, ghost_gap, worst, settled])
	battle.V = {}
	battle.TBL = {}
	battle.views.clear()
	battle.VU.clear()
	sv.free()


# Sol round 2 on PR 2508: a two-hex hull pivoting in place sweeps its bow half a hex further than a one-hex hull, so the
# flight's obstacle list must hold a hull two hexes off that the bow can reach.
func _two_hex_pivot_obstacles() -> void:
	var u := _unit("pivot_sd", "Super-dreadnought", 0, 0, 0, 0.9)
	u.fac = "meridian"
	u["two_hex"] = true
	var sv: SV = _ship(u)
	sv.foot_shift = Vector3(HT.HEX_ACROSS * 0.5, 0.0, 0.0)
	battle._set_rest_band(u, sv)
	# the peer sits just past the bow hex: its box is beyond a one-hex hull's reach from the stern, inside the two-hex bow's
	var peer: SV = _ship(_unit("pivot_peer", "Battleship", 2, 0, 3, 0.97))
	var path := [{"q": 0, "r": 0, "f": 1, "rot": true}, {"q": 0, "r": 0, "f": 2, "rot": true}]
	var data: Dictionary = battle._glide_plan_data(sv, u, path, false)
	var held := false
	for box in data.opts.obstacles:
		if (box["pos"] as Vector3).distance_to(peer.rest_position() + Vector3.UP * peer.elev) < 0.01: held = true
	_check(held, "two-hex pivot: a hull two hexes off that the bow sweeps is in the flight's obstacles")
	# every frame of the played pivot clears that hull by plane or height
	var box := {"pos": peer.rest_position() + Vector3.UP * peer.elev, "yaw": peer.rest_heading(), "half": battle._flight_half(peer, 0.0, peer.rest_scale)}
	sv.play_glide(data.steps, data.unit_s, data.opts)
	var worst := INF
	var frames := 0
	while (sv.burning() or frames < 240) and frames < 1200:
		sv._step_motion(DT)
		worst = minf(worst, _box_gap(sv.visual_position(), sv.flight_half * sv._rest_k, sv.cur_yaw + sv._rest_y, box))
		frames += 1
	print("movement playback: two-hex pivot worst gap to the hull two hexes off %.2f" % worst)
	_check(worst >= 0.0, "two-hex pivot: every frame clears the hull the bow sweeps past (worst %.2f)" % worst)
	battle.views.clear()
	battle.VU.clear()
	sv.free()
	peer.free()


# Artoo and Codex sol on PR 2508: a two-hex ship's drawn gun reach follows the rule's hex count (range from the nearer of its
# stern and bow). The real player and enemy fan meshes are built and every rim point must stand in a hex the gun reaches;
# hexes in range along a bearing must be inside the rim, hexes out of range outside it.
func _two_hex_fan_reach() -> void:
	# the enemy fan stops at the board edge (issue 1446): each case lays its own board, q and r from c[5][0] to c[5][1]
	# (restored after), uncentred (no board offset). The third is sol's 7 by 7 board: the range-5 edge ahead of the bow meets
	# the map edge at (6, 4). The last is generated battle s9 as the game lays it, centred on the world origin, with the
	# Ascendant (a dreadnought) at (5, 4) facing 1: sol round 6 found its range-5 starboard rim drawn twice at one corner
	# when corners were matched by rounded world position. Facing is c[6]; in and out hexes are null where not checked.
	var saved_index: Dictionary = battle.board.index
	var saved_o := Vector2(battle.board.ox, battle.board.oz)
	for c in [[10, 8, 8, [19, 8], [15, 13], [-20, 40], 0], [0, 0, 5, [6, 0], [-3, 6], [-20, 40], 0],
			[0, 4, 5, [6, 4], [6, 6], [0, 6], 0], [5, 4, 5, null, null, "s9", 1]]:
		battle.board.index = {}
		battle.board.ox = 0.0
		battle.board.oz = 0.0
		if c[5] is String:
			_lay_scenario_board(str(c[5]))
		else:
			for q in range(int(c[5][0]), int(c[5][1]) + 1):
				for r in range(int(c[5][0]), int(c[5][1]) + 1):
					battle.board.index[battle.board.key(q, r)] = 0
		var padded: bool = not (c[5] is String) and int(c[5][1]) >= 40
		var checks_hexes: bool = c[3] != null
		for enemy in [false, true]:
			if not checks_hexes and enemy:
				continue   # the s9 case is the player's own fan (no board clip)
			var u := _unit("fan_sd", "Super-dreadnought", int(c[0]), int(c[1]), int(c[6]), 0.9)
			u.fac = "meridian"
			u["two_hex"] = true
			u["weapons"] = [{"arc": "F", "ready": true, "kind": "ion", "range": int(c[2]), "cd": 0, "off": 0},
				{"arc": "S", "ready": true, "kind": "gun", "range": int(c[2]), "cd": 0, "off": 0}]
			var sv: SV = _ship(u)
			sv.foot_shift = Vector3(HT.HEX_ACROSS * 0.5, 0.0, 0.0)
			battle.fan_key = ""
			battle.efan_key = ""
			if "_reach_edges" in battle:   # Artoo on PR 2508: time a cold build (no outline or bearing kept yet)
				battle._reach_edges.clear()
				battle._reach_memo.clear()
				if "_reach_links" in battle: battle._reach_links.clear()
			var t0 := Time.get_ticks_usec()
			if enemy:
				battle._enemy_fans("fan_sd")
			else:
				battle._fans("fan_sd")
			print("movement playback: two-hex fan cold build (%s, range %d, F and S arcs) %.2f ms" % ["enemy" if enemy else "player", int(c[2]), (Time.get_ticks_usec() - t0) / 1000.0])
			var root: Node3D = battle.efan_root if enemy else battle.fan_root
			var stern := Vector2i(int(c[0]), int(c[1]))
			var bow: Vector2i = stern + [Vector2i(1, 0), Vector2i(0, 1), Vector2i(-1, 1), Vector2i(-1, 0), Vector2i(0, -1), Vector2i(1, -1)][int(c[6])]
			var bad := 0
			var n := 0
			var centre: Vector3 = root.global_position
			var far_in: Vector3 = battle.board.hex_world(int(c[3][0]), int(c[3][1])) if checks_hexes else Vector3.ZERO
			var far_out: Vector3 = battle.board.hex_world(int(c[4][0]), int(c[4][1])) if checks_hexes else Vector3.ZERO
			var reach_in := 0.0
			var reach_out := 0.0
			var edge_hits := 0
			var joins := [0, 0, 0]   # samples, gaps, overlaps
			for mi in root.get_children():
				var verts: PackedVector3Array = (mi as MeshInstance3D).mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
				if padded or not enemy:
					_rim_joins(mi as MeshInstance3D, ["F", "S"][mi.get_index()], int(c[2]), 0.4 if enemy else 0.55, joins)
				# sol round 4: sample between vertices too (each triangle's edges and middle), so a chord across a corner shows
				var xf: Transform3D = (mi as MeshInstance3D).global_transform
				for k in range(0, verts.size() - 2, 3):
					var tri := [verts[k], verts[k + 1], verts[k + 2]]
					var pts: Array = [(tri[0] + tri[1] + tri[2]) / 3.0]
					for e in 3:
						for j in 9:
							pts.append((tri[e] as Vector3).lerp(tri[(e + 1) % 3], j / 8.0))
					for pt in pts:
						var wv: Vector3 = xf * pt
						var h: Vector2i = battle.board.world_hex(wv)
						n += 1
						if mini(battle._hex_steps(h, stern), battle._hex_steps(h, bow)) > int(c[2]):
							bad += 1
						var flat := Vector2(wv.x - centre.x, wv.z - centre.z)
						# the stroke along the far edge of the last hex in range ahead (here or at the map edge)
						var dir_in := Vector2(far_in.x - centre.x, far_in.z - centre.z)
						if checks_hexes and h == Vector2i(int(c[3][0]), int(c[3][1])) and absf(flat.angle_to(dir_in)) < deg_to_rad(1.5) \
								and flat.length() > dir_in.length() + battle.board.HW * 0.4:
							edge_hits += 1
						for pair in [[far_in, "in"], [far_out, "out"]]:
							var dir := Vector2((pair[0] as Vector3).x - centre.x, (pair[0] as Vector3).z - centre.z)
							if absf(flat.angle_to(dir)) < deg_to_rad(2.0):
								if pair[1] == "in": reach_in = maxf(reach_in, flat.length())
								else: reach_out = maxf(reach_out, flat.length())
			var who := "enemy" if enemy else "player"
			var d_in := Vector2(far_in.x - centre.x, far_in.z - centre.z).length()
			var d_out := Vector2(far_out.x - centre.x, far_out.z - centre.z).length()
			_check(n > 0 and bad == 0, "two-hex fan (%s, range %d): every rim point stands in a hex the gun reaches (%d of %d outside)" % [who, int(c[2]), bad, n])
			if checks_hexes: _check(reach_in >= d_in, "two-hex fan (%s, range %d): %s, in range of the bow, is inside the rim (rim %.1f, hex %.1f, on board %s)" % [who, int(c[2]), c[3], reach_in, d_in, battle.board.on_board(int(c[3][0]), int(c[3][1]))])
			if checks_hexes: _check(edge_hits > 0, "two-hex fan (%s, range %d, board %s): the rim runs along the far edge of %s" % [who, int(c[2]), c[5], c[3]])
			if padded or not enemy:
				_check(joins[0] > 0 and joins[1] == 0 and joins[2] == 0,
					"two-hex fan (%s, range %d, board %s): the rim is one strip, its pieces meeting with no gap or overlap (%d gaps, %d overlaps in %d samples)" % [who, int(c[2]), c[5], joins[1], joins[2], joins[0]])
			if checks_hexes: _check(reach_out < d_out, "two-hex fan (%s, range %d): %s, out of range of both hexes, is outside the rim (rim %.1f, hex %.1f)" % [who, int(c[2]), c[4], reach_out, d_out])
			if battle.fan_root != null: battle.fan_root.free(); battle.fan_root = null
			if battle.efan_root != null: battle.efan_root.free(); battle.efan_root = null
			battle.views.clear()
			battle.VU.clear()
			sv.free()
	battle.board.index = saved_index
	battle.board.ox = saved_o.x
	battle.board.oz = saved_o.y


# The board of a generated scenario as the game lays it: its hexes, centred on the world origin (render/board.gd).
func _lay_scenario_board(name: String) -> void:
	var sc = JSON.parse_string(FileAccess.get_file_as_string("res://rules/test/scenarios.json"))
	var api = load("res://rules/battle_api.gd").new()
	api.load_rules()
	api.new_battle_scenario(sc[name])
	var lo := Vector2(1e9, 1e9)
	var hi := Vector2(-1e9, -1e9)
	for h in api.view()["hexes"]:
		var q := int(h["q"] if h is Dictionary else h.q)
		var r := int(h["r"] if h is Dictionary else h.r)
		battle.board.index[battle.board.key(q, r)] = 0
		var p := Vector2(battle.board.HW * (q + r / 2.0), 1.5 * battle.board.HS * r)
		lo = lo.min(p)
		hi = hi.max(p)
	battle.board.ox = -(lo.x + hi.x) * 0.5
	battle.board.oz = -(lo.y + hi.y) * 0.5


# Sol round 5 on PR 2508: the rim's pieces join. Points at mid-stroke depth along every outline edge and at every corner
# (the shared mitre point, nudged off the join line) inside the arc must each lie in exactly one rim triangle: none is a
# gap at an outer corner, two is a patch drawn twice under the additive blend. Rim triangles carry one colour; the side
# lines fade and are left out.
func _rim_joins(mi: MeshInstance3D, arc: String, rng: int, w: float, joins: Array) -> void:
	var arrays: Array = mi.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var cols: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var tris: Array = []
	for k in range(0, verts.size() - 2, 3):
		if cols[k] == cols[k + 1] and cols[k] == cols[k + 2]:
			tris.append([Vector2(verts[k].x, verts[k].z), Vector2(verts[k + 1].x, verts[k + 1].z), Vector2(verts[k + 2].x, verts[k + 2].z)])
	var rad: float = rng * battle.board.HW + 0.5
	var da := rad_to_deg(asin(battle.board.HW * 0.5 / rad))
	var lo: float = battle.ARC_SPAN[arc][0] - da + 2.0
	var hi: float = battle.ARC_SPAN[arc][1] + da - 2.0
	var cells: PackedVector2Array = battle._reach_edges[rng]
	var depth := 0.05 + w * 0.5
	var nudge := Vector2(0.013, -0.007)
	var pts: Array = []
	for k in cells.size() / 3:
		var a: Vector2 = cells[3 * k]
		var b: Vector2 = cells[3 * k + 1]
		var n: Vector2 = cells[3 * k + 2]
		for s in [0.1, 0.3, 0.5, 0.7, 0.9]:
			pts.append(a.lerp(b, s) + n * depth + nudge)
		for k2 in cells.size() / 3:
			if cells[3 * k2].distance_to(b) < 0.001:
				var n2: Vector2 = cells[3 * k2 + 2]
				pts.append(b + (n + n2) / (1.0 + n.dot(n2)) * depth + nudge)
	for p in pts:
		var bearing := rad_to_deg(atan2(p.y, p.x))
		if bearing < lo or bearing > hi:
			continue
		var hits := 0
		for tri in tris:
			var d0: float = (tri[1] - tri[0]).cross(p - tri[0])
			var d1: float = (tri[2] - tri[1]).cross(p - tri[1])
			var d2: float = (tri[0] - tri[2]).cross(p - tri[2])
			if (d0 > 0.0 and d1 > 0.0 and d2 > 0.0) or (d0 < 0.0 and d1 < 0.0 and d2 < 0.0):
				hits += 1
		joins[0] += 1
		if hits == 0: joins[1] += 1
		if hits > 1: joins[2] += 1


func _check_landing(u: Dictionary, sv: SV, st: Dictionary, preview: Dictionary) -> void:
	battle._ghost_show(u, st, preview)
	var pts: PackedVector3Array = preview.points
	_check(is_equal_approx(pts[0].y, sv.band_y) and is_equal_approx(pts[-1].y, float(preview.end_band)),
		"preview starts and ends at world band altitude")
	_check(is_equal_approx(battle.ghost_hull.position.y, sv.hull_base.y - sv.band_y + float(preview.end_band))
		and battle.ghost.position.y == 0.0 and battle.ghost.get_child(-1).position.y < 0.0, "ghost hull lands in band but its ring stays flat")


func _stern_sweep() -> void:
	var u := _unit("pivot", "Dreadnought", 0, 0, 5, 1.18)
	var mover = _ship(u)
	# issue 2471: the size law draws a dreadnought about 1.5 hexes, so the peer stands one hex off (two hexes clear it now)
	var peer = _ship(_unit("peer", "Battleship", -1, 0, 3, 0.97))
	var boxes: Array = battle._hull_obstacles(mover)
	var half: Vector3 = mover.flight_half
	_check(_box_gap(mover.visual_position(), half, 0.0, boxes[0]) < 0.0, "stern fixture would clip in the middle without lift")
	_check(_box_gap(mover.visual_position(), half, SV.yaw_of(5), boxes[0]) > 0.0, "stern fixture is clear before the turn")
	var result := _fly(mover, u, [{"q": 0, "r": 0, "f": 0, "rot": true}, {"q": 0, "r": 0, "f": 1, "rot": true}], boxes)
	print("Capital stern sweep: clearance %.2f, lift %.2f" % [result.gap[0], result.lift])
	_check(result.gap[0] > 0.0 and result.bank == 0.0 and result.lift > 0.0, "turn-in-place clearance lifts the whole stern sweep without banking")
	mover.snap_to(battle.board.hex_world(0, 0), 0.0)
	var on_axis = _ship(_unit("on_axis", "Dreadnought", 1, 0, 4, 1.18))
	# issue 2471 (RULEBOOK 7.10a): neighbouring capitals first turn or slide their drawn hulls apart; only what that cannot
	# clear takes separate bands. Either way the two drawn hulls must not overlap at rest.
	var cap_gap := ALT.flat_gap(mover.rest_position(), mover.flight_half, mover.rest_heading(), on_axis.rest_position(),
		on_axis.flight_half, on_axis.rest_heading())
	_check(cap_gap >= ALT.SIDE_MARGIN or absf(mover.rest_position().y - on_axis.rest_position().y) >= mover.flight_half.y + on_axis.flight_half.y,
		"fitted neighbouring capitals clear at rest (plane gap %.2f, bands %.2f / %.2f)" % [cap_gap, mover.band_y, on_axis.band_y])
	battle.views.clear()
	battle.VU.clear()
	for ship in [mover, peer, on_axis]:
		ship.free()


func _turn_and_ram() -> void:
	var u := _unit("turn_and_ram", "Frigate", 0, 0, 0, 0.46)
	var sv = _ship(u)
	var path := [{"q": 1, "r": 0, "f": 0}, {"q": 2, "r": 0, "f": 0},
		{"q": 2, "r": 0, "f": 1, "rot": true}, {"q": 2, "r": 0, "f": 2, "rot": true},
		{"q": 1, "r": 1, "f": 2}, {"q": 0, "r": 2, "f": 2}]
	var telemetry := _fly(sv, u, path, [])
	_check(telemetry.stops > 0, "a 120-degree corner still comes to rest")
	sv.snap_to(battle.board.hex_world(0, 0), 0.0)
	var straight := [{"q": 1, "r": 0, "f": 0}, {"q": 2, "r": 0, "f": 0}, {"q": 3, "r": 0, "f": 0}]
	var final_turn := straight.duplicate()
	final_turn.append({"q": 3, "r": 0, "f": 1, "rot": true})
	telemetry = _fly(sv, u, final_turn, [])
	_check(telemetry.slip < 5.0 and float(sv.gl_turns[-1].t0) < float(sv.gl_tm0 + sv.gl_motion_time),
		"the final facing starts during the last brake without skid")
	sv.snap_to(battle.board.hex_world(0, 0), 0.0)
	var victim := _unit("ram_target", "Dreadnought", 4, 0, 3, 1.18)
	victim.side = "enemy"
	var target = _ship(victim)
	target.set_band(sv.band_y)
	var ram_line: PackedVector3Array = battle._preview_flight(u, straight, true, victim.id).points
	var straight_end: Vector3 = battle.board.hex_world(3, 0)
	var straight_start: Vector3 = battle.board.hex_world(2, 0)
	straight_end.y = sv.band_y
	straight_start.y = sv.band_y
	for p in ram_line:
		if p.x >= straight_start.x:
			_check(Geometry3D.get_closest_point_to_segment(p, straight_start, straight_end).distance_to(p) < 0.001,
				"the ram's final leg stays on its unshifted approach")
	battle.views.clear()
	battle.VU.clear()
	target.free()
	sv.free()


func _ram_settle_and_vertical_curve() -> void:
	# The obstacle straddles the start of the impact leg; only the target can be touched.
	var half := Vector3(1, 1, 1)
	var boxes := [
		{"pos": Vector3(7, 0, 0), "yaw": 0.0, "half": half},
		{"pos": Vector3(19, 0, 0), "yaw": 0.0, "half": half},
		{"pos": Vector3(39, 0, 0), "yaw": 0.0, "half": half, "ram_target": true},
	]
	var sol := ALT.clearance_profile(func(t: float) -> Array: return [Vector3(t * 10.0, 0, 0), 0.0],
		4.0, half, 0.0, boxes, 2.0)
	var heights: PackedFloat32Array = sol.height
	_check(not heights.is_empty(), "ram settle preserves earlier clearance instead of dropping the profile")
	if not heights.is_empty():
		var lead: float = sol.lead
		for i in heights.size():
			var t := clampf(i * (4.0 + 2.0 * lead) / (heights.size() - 1) - lead, 0.0, 4.0)
			for j in 2:
				_check(_box_gap(Vector3(t * 10.0, heights[i], 0), half, 0.0, boxes[j]) > 0.0, "ram stays clear of non-target boxes")
		_check(heights[-1] == 0.0, "ram settles at the original impact height")
	for y in [-3.0, 3.0]:
		var run := {"pts": [Vector3.ZERO, Vector3(10, y, 0), Vector3(20, 0, 0), Vector3(30, 4, 0)], "round": {}}
		var left := SV._run_point(run, 0, 0.999)
		var peak := SV._run_point(run, 1, 0.0)
		var right := SV._run_point(run, 1, 0.001)
		var landing := SV._run_point(run, 2, 0.999)
		_check(absf(peak.y - y) < 0.0001 and maxf(absf(peak.y - left.y), absf(peak.y - right.y)) < 0.0001,
			"an unblocked climb or dive meets the pass height with a smooth vertical tangent")
		_check(absf(landing.y - 4.0) < 0.0001, "an unblocked band change settles smoothly at the destination")
	_check_prepared_run()


func _check_prepared_run() -> void:
	var view := SV.new()
	var points := [Vector3.ZERO, Vector3(10, 2, 0), Vector3(15, 5, 8), Vector3(24, 5, 9)]
	for raw: Dictionary in [
		{"pts": points, "round": {1: true}, "weave": {2: true}, "weave_ends": {2: Vector3.RIGHT}},
		{"pts": points, "sharp": {1: true}, "drift": Vector3(0.5, 0, 0.2)},
	]:
		var prepared := raw.duplicate(true)
		view._prep_run(prepared)
		var max_gap := 0.0
		for i in points.size() - 1:
			for t in [0.0, 0.061, 0.42, 0.5, 0.58, 0.99, 1.0]:
				var expected := SV._run_point(raw, i, t)
				var actual := SV._run_point_pre(prepared["is_round"], prepared["seg"][i], t)
				max_gap = maxf(max_gap, actual.distance_to(expected))
		_check(max_gap < 0.00001, "prepared %s glide points match the legacy curve (max gap %.8f)"
			% ["rounded/weaving" if prepared["is_round"] else "sharp/drifting", max_gap])
	view.free()


func _dive() -> void:
	var u := _unit("diver", "Frigate", 0, 0, 0, 0.46)
	var sv = _ship(u)
	var wing = _ship(_unit("dive_wing", "Squadron", 3, 0, 0, 0.2))
	var ahead := _unit("dive_target", "Battleship", 3, 0, 1, 0.97)
	ahead.side = "enemy"
	var target = _ship(ahead)
	var boxes: Array = battle._hull_obstacles(sv)
	var path: Array = []
	for q in range(1, 7):
		path.append({"q": q, "r": 0, "f": 0})
	path[2]["over"] = -1
	var fitted: float = battle._pass_height(sv, -1.0, 3, 0)
	var original: Vector3 = target.flight_half
	target.flight_half.y += 2.0
	_check(is_equal_approx(float(battle._pass_height(sv, -1.0, 3, 0)), fitted - 2.0),
		"the dive follows the target's fitted height while its rules size is unchanged")
	target.flight_half = original
	var line: PackedVector3Array = battle._preview_flight(u, path, false).points
	var middle: Vector3 = battle.board.hex_world(3, 0)
	var lowest := INF
	for p in line:
		if absf(p.x - middle.x) < 0.6:
			lowest = minf(lowest, p.y)
	_check(lowest > target.visual_position().y + target.flight_half.y, "the ship routes cleanly over the enemy fitted box")
	var result := _fly(sv, u, path, boxes)
	_check(result.min_y >= -0.001 and result.gap[0] > 0.0 and result.preview <= 0.5, "the flown crossing clears above the enemy, stays above the plane, and matches the line")
	print("Fitted dive: min y %.3f, gap %.3f, speed %.3f, pitch %.3f degrees" % [
		result.min_y, result.gap[0], result.rise, result.pitch])
	_check(result.rise <= SV.TRIM_SPEED + 0.1 and result.pitch > 0.0 and result.pitch <= SV.TRIM_LIMIT,
		"the flown dive spends time on the crossing with gentle nose trim")
	sv.snap_to(battle.board.hex_world(u.q, u.r), SV.yaw_of(u.facing))
	battle.reduce_motion = true
	# A level target no longer needs the normal nose trim allowance.
	var still := _fly(sv, u, path, battle._hull_obstacles(sv))
	battle.reduce_motion = false
	_check(still.pitch == 0.0 and still.bank == 0.0 and still.gap[0] > 0.0,
		"Reduce Motion clears the pass without tipping (pitch %.4f, bank %.4f, gap %.4f)" % [still.pitch, still.bank, still.gap[0]])
	battle.views.clear()
	battle.VU.clear()
	target.free()
	wing.free()
	sv.free()


# Issue 2499 (Codex sol review on PR 2502): the guard judges the hexes the views settle on, so a carrier gliding past a
# wing (between hexes not next to it) never pulls the wing off its hex, and a carrier leaving the wing's side drops the
# orbit on that frame.
func _guard_transitions() -> void:
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	var cu := _unit("passing_carrier", "Carrier", -3, 1, 0, 0.78)
	var carrier := _ship(cu)
	var wu := _unit("still_wing", "Squadron", 0, 0, 0, 0.2)
	wu.tpl = "fighter"
	var wing = _ship(wu)
	wing.fx_clock = fx
	wing.guard_carrier = carrier
	var hexw: Vector3 = battle.board.hex_world(0, 0)
	var off := func() -> float:
		var v: Vector3 = wing.visual_position()
		return Vector2(v.x - hexw.x, v.z - hexw.z).length()
	for i in 30:
		fx.now += DT
		wing._step_motion(DT)
	_check(off.call() < 0.01, "a wing three hexes from its carrier stays on its hex")
	var path := [{"q": -2, "r": 1, "f": 0}, {"q": -1, "r": 1, "f": 0}, {"q": 0, "r": 1, "f": 0}, {"q": 1, "r": 1, "f": 0}, {"q": 2, "r": 1, "f": 0}]
	var data: Dictionary = battle._glide_plan_data(carrier, cu, path, false)
	carrier.play_glide(data.steps, data.unit_s, data.opts)
	var worst := 0.0
	var frames := 0
	while carrier.burning() and frames < 900:
		fx.now += DT
		carrier._step_motion(DT)
		wing._step_motion(DT)
		worst = maxf(worst, off.call())
		frames += 1
	cu.q = 2
	_check(worst < 0.01, "a carrier flying past the wing to a hex further away leaves it on its hex (worst %.2f off)" % worst)
	# Artoo on PR 2502: a carrier flying in from far away to end next to the wing must not start the orbit while it is
	# still hexes off; the wing stays on its hex until the carrier has arrived
	carrier.snap_to(battle.board.hex_world(2, 1), carrier.cur_yaw)
	cu.q = 2
	cu.r = 1
	fx.now += DT
	wing._step_motion(DT)
	data = battle._glide_plan_data(carrier, cu, [{"q": 2, "r": 0, "f": 3}, {"q": 3, "r": -1, "f": 3}, {"q": 2, "r": -1, "f": 3}, {"q": 1, "r": 0, "f": 3}], false)
	carrier.play_glide(data.steps, data.unit_s, data.opts)
	worst = 0.0
	frames = 0
	while carrier.burning() and frames < 900:
		fx.now += DT
		carrier._step_motion(DT)
		wing._step_motion(DT)
		if carrier.burning():   # every frame before arrival (Codex sol round 2), not only the far ones
			worst = maxf(worst, off.call())
		frames += 1
	cu.q = 1
	cu.r = 0
	_check(worst < 0.01, "a carrier flying in from afar leaves the wing on its hex until it arrives (worst %.2f off)" % worst)
	for i in 90:
		fx.now += DT
		wing._step_motion(DT)
	_check(wing._guard_mix > 0.99 and off.call() > 1.0, "a carrier settled next to the wing is guarded")
	carrier.snap_to(battle.board.hex_world(3, 0), carrier.cur_yaw)
	fx.now += DT
	wing._step_motion(DT)
	_check(off.call() < 0.01 and wing._guard_mix == 0.0, "the frame the carrier leaves the wing's side, the wing draws on its hex (%.2f off)" % off.call())
	battle.views.clear()
	battle.VU.clear()
	wing.free()
	carrier.free()
	fx.free()


func _wing_and_camera() -> void:
	var wing: Node3D
	# issue 2499: the carrier sits next to the wing's launch hex, as a launch puts it
	var carrier := _ship(_unit("guard_carrier", "Carrier", -1, 0, 0, 0.78))
	var fx := FX.new()
	fx.manual = true
	world.add_child(fx)
	for kind in ["fighter", "bomber"]:
		var u := _unit(kind, "Squadron", 0, 0, 0, 0.2)
		u.tpl = kind
		wing = _ship(u)
		wing.fx_clock = fx
		wing.guard_carrier = carrier
		for i in 45:
			fx.now += DT
			wing._step_motion(DT)
		_check(wing._guard_mix > 0.99, kind + " guards its carrier before moving")
		var result := _fly(wing, u, _bend(), [])
		_check(wing._guard_mix < 0.05, kind + " drops the guard orbit during flight")
		for i in 45:
			fx.now += DT
			wing._step_motion(DT)
		# issue 2499: the wing flew three hexes from its carrier, so it draws on its own hex (no rubber band back home)
		_check(wing._guard_mix < 0.01, kind + " stays with its hex once it has flown away from its carrier")
		var hexw: Vector3 = battle.board.hex_world(3, 3)
		var vis: Vector3 = wing.visual_position()
		_check(Vector2(vis.x - hexw.x, vis.z - hexw.z).length() < 0.5, kind + " draws over its rules hex after the move (%.2f off)" % Vector2(vis.x - hexw.x, vis.z - hexw.z).length())
		_check(result.stops == 0 and result.preview <= 0.5 and wing.band_y == ALT.WING and wing.squad_kind == kind,
			kind + " glides and stays in its wing band")
	var camera := CAM.new()
	world.add_child(camera)
	camera.set_process(false)
	battle.cam = camera
	battle.opening = false
	var own := _unit("own", "Frigate", 0, 0, 0, 0.46)
	_check(battle._want_move_follow(own, 3, false), "player long move can start follow")
	battle.brisk_camera = true
	_check(not battle._want_move_follow(own, 3, false), "brisk camera suppresses move follow")
	battle.brisk_camera = false
	var old_movement: String = battle.movement
	battle.movement = "brisk"
	_check(not battle._want_move_follow(own, 3, false), "brisk playback suppresses move follow")
	battle.movement = old_movement
	camera.begin_move_follow(wing)
	camera._step_move_follow(0.1)
	_check(camera.t.distance_to(wing.position) < wing.position.length(), "camera eases toward the moving player view")
	camera.pan_by(30, 0)
	var manual := camera.t
	camera.begin_move_follow(wing)
	camera._step_move_follow(0.1)
	_check(camera.t == manual, "manual camera input cancels and suppresses glide follow")
	camera._clock += 3.0
	camera.begin_move_follow(wing)
	_check(camera._move_subject == wing, "camera picks up a later move")
	camera.reset_view()
	_check(camera._move_subject == null, "camera reset clears the move follow")


func _route_ranking_time() -> void:
	var api := BATTLE.API.new()
	_check(api.load_rules().is_empty(), "load rules for selection timing")
	api.new_battle_scenario({"seed": 7, "admiral": "vex", "fac_player": "hullbreakers", "fleet": ["c_raider"],
		"fac": "meridian", "enemies": ["h_picket"], "obj": "rout", "shape": "open", "map": "open",
		"dep": "line", "kind": "battle", "sector": 1})
	var raider: Dictionary
	for unit in api.R.B.units:
		if unit.side == "player" and unit.tpl == "c_raider":
			raider = unit
			break
	_check(not raider.is_empty(), "selection fixture has a raider")
	if raider.is_empty():
		return
	raider.mp = 12
	raider.q = 8
	raider.r = 6
	raider.facing = 0
	var ms: Array[float] = []
	var states: Array
	for i in 5:
		var started := Time.get_ticks_usec()
		states = api.reach(raider.id)
		ms.append((Time.get_ticks_usec() - started) / 1000.0)
	ms.sort()
	print("Ranked selection, c_raider 12 MP: %.2f ms median (%.2f to %.2f ms), %d states" % [ms[2], ms[0], ms[-1], states.size()])
	var diagonal: Array
	for st in states:
		if st.q == 12 and st.r == 8 and st.f == 0 and st.cost == 6 and st.t == 0:
			diagonal = st.path
			break
	_check(not diagonal.is_empty(), "ranked selection returns the spread diagonal")
	if not diagonal.is_empty():
		var u := _unit("ranked", "Frigate", 8, 6, 0, 0.46)
		var sv := _ship(u)
		var before: Dictionary = api.R.B.duplicate(true)
		var rng_before: int = api.R.rng.rng_u32()
		var result := _fly(sv, u, diagonal, [])
		_check(api.R.rng.rng_u32() == rng_before and api.R.B == before, "flight and preview preserve the rules state and RNG")
		_check(result.bank == 0.0 and sv._gl_run["round"].is_empty(), "the real ranked diagonal has no bank or rounded corners")


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	battle = BATTLE.new()
	battle.board = BOARD.new()
	battle.path_line = MeshInstance3D.new()
	world.add_child(battle.path_line)
	_soft_turns()
	_level_flight()
	_calm_plane()
	_crowd()
	_landing_preview_and_nozzles()
	_carrier_rest_band()
	_pinch_flight()
	_pinch_two_hex()
	_two_hex_pivot_obstacles()
	_two_hex_fan_reach()
	_stern_sweep()
	_turn_and_ram()
	_ram_settle_and_vertical_curve()
	_dive()
	_guard_transitions()
	_wing_and_camera()
	battle.views.clear()
	battle.VU.clear()
	_route_ranking_time()
	battle.board.free()
	battle.free()
	world.free()
	for failure in fails:
		printerr("movement playback: FAIL " + failure)
	print("movement playback: %s" % ("PASS" if fails.is_empty() else "FAIL"))
	quit(0 if fails.is_empty() else 1)
