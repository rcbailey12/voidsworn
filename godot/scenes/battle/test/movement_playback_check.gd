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
const DT := 1.0 / 60.0
# Same route at 60 Hz on 2856227f2, counting only interior frames under 0.08 units/frame.
const MAIN_STOP_FRAMES := 84

var fails: Array[String] = []
var battle: Node3D
var world: Node3D


func _init() -> void:
	GUARD.arm(self, "movement_playback_check")
	_run.call_deferred()


func _check(ok: bool, why: String) -> void:
	if not ok:
		fails.append(why)


func _unit(id: String, cls: String, q: int, r: int, facing: int, size: float) -> Dictionary:
	return {"id": id, "fac": "voidsworn", "cls": cls, "q": q, "r": r, "facing": facing,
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
		sv.L = HT.length_for(sv.code, u.cls) * HT.SHIP_K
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


func _fly(sv, u: Dictionary, path: Array, boxes: Array, charge := false) -> Dictionary:
	var rules_path := path.duplicate(true)
	var data: Dictionary = battle._glide_plan_data(sv, u, path, charge)
	var line: PackedVector3Array = battle._preview_flight(u, path, charge)
	sv.calm = battle.reduce_motion
	sv.play_glide(data.steps, data.unit_s, data.opts)
	var half: Vector3 = data.opts.clear_half
	var band: float = sv.band_y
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
	var min_gaps := PackedFloat32Array()
	min_gaps.resize(boxes.size())
	min_gaps.fill(INF)
	var samples := []
	while sv.burning() and frames < 700:
		sv._step_motion(DT)
		var p: Vector3 = sv.position
		peak_lift = maxf(peak_lift, absf(p.y))
		var d := Vector2(p.x - last.x, p.z - last.z)
		peak = maxf(peak, d.length())
		samples.append([d, float(sv.cur_yaw)])
		if p.distance_to(start) > 5.0 and p.distance_to(finish) > 5.0 and d.length() < 0.08:
			stops += 1
		if start != finish:
			var sampled: Vector3 = p if sv.burning() else p + Vector3.UP * (sv.band_y - band)
			err = maxf(err, _preview_error(sampled, line))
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
	_check(frames < 700, "move finishes")
	return {"frames": frames, "stops": stops, "bank": bank, "preview": err, "gap": min_gaps, "slip": slip, "lift": peak_lift}


func _soft_turns() -> void:
	var path := _bend()
	for cls in ["Frigate", "Cruiser", "Dreadnought"]:
		var size := {"Frigate": 0.46, "Cruiser": 0.78, "Dreadnought": 1.18}
		var u := _unit("soft", cls, 0, 0, 0, size[cls])
		var sv = _ship(u)
		var result := _fly(sv, u, path, [])
		print("%s corner: %d frames, %d stops, %.2f deg bank, %.2f deg slip, %.3f preview delta" % [
			cls, result.frames, result.stops, result.bank, result.slip, result.preview])
		var bank_range := {"Frigate": Vector2(6.0, 14.0), "Cruiser": Vector2(4.0, 6.0), "Dreadnought": Vector2(0.1, 1.5)}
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
	battle.path_line = MeshInstance3D.new()
	world.add_child(battle.path_line)
	battle._path_dots(u, {"path": path})
	_check(battle.path_line.visible and battle.path_line.mesh != null, "the battle publishes the crowded flight as a blue strip")
	var boxes: Array = battle._hull_obstacles(mover)
	boxes.append(battle._rock_box(3, 2))
	var result := _fly(mover, u, path, boxes)
	print("Crowded capital: clearance %s, %.3f preview delta" % [str(result.gap), result.preview])
	for gap in result.gap:
		_check(gap > 0.0, "crowded move leaves positive fitted-box clearance to every hull and rock")
	_check(result.preview <= 0.5 and result.bank <= 1.5, "crowded preview remains exact and the capital stays level")
	battle.views.clear()
	battle.VU.clear()
	battle.V.clear()
	for ship in [mover, ally, other, foe]:
		ship.free()


func _stern_sweep() -> void:
	var u := _unit("pivot", "Dreadnought", 0, 0, 5, 1.18)
	var mover = _ship(u)
	var peer = _ship(_unit("peer", "Battleship", -2, 0, 3, 0.97))
	var boxes: Array = battle._hull_obstacles(mover)
	var half: Vector3 = mover.flight_half
	_check(_box_gap(mover.visual_position(), half, 0.0, boxes[0]) < 0.0, "stern fixture would clip in the middle without lift")
	_check(_box_gap(mover.visual_position(), half, SV.yaw_of(5), boxes[0]) > 0.0, "stern fixture is clear before the turn")
	var result := _fly(mover, u, [{"q": 0, "r": 0, "f": 0, "rot": true}, {"q": 0, "r": 0, "f": 1, "rot": true}], boxes)
	print("Capital stern sweep: clearance %.2f, lift %.2f" % [result.gap[0], result.lift])
	_check(result.gap[0] > 0.0 and result.bank == 0.0 and result.lift > 0.0, "turn-in-place clearance lifts the whole stern sweep without banking")
	mover.snap_to(battle.board.hex_world(0, 0), 0.0)
	var on_axis = _ship(_unit("on_axis", "Dreadnought", 1, 0, 4, 1.18))
	_check(absf(mover.band_y - on_axis.band_y) >= ALT.CAPITAL_STEP, "fitted colocating capital envelopes get separate rest bands")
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
	var ram_line: PackedVector3Array = battle._preview_flight(u, straight, true)
	var straight_end: Vector3 = battle.board.hex_world(3, 0)
	var straight_start: Vector3 = battle.board.hex_world(2, 0)
	for p in ram_line:
		if p.x >= straight_start.x:
			_check(Geometry3D.get_closest_point_to_segment(p, straight_start, straight_end).distance_to(p) < 0.001,
				"the ram's final leg stays on its unshifted approach")
	battle.views.clear()
	battle.VU.clear()
	target.free()
	sv.free()


func _dive() -> void:
	var u := _unit("diver", "Frigate", 0, 0, 0, 0.46)
	var sv = _ship(u)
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
	var line: PackedVector3Array = battle._preview_flight(u, path, false)
	var middle: Vector3 = battle.board.hex_world(3, 0)
	var lowest := INF
	for p in line:
		if absf(p.x - middle.x) < 0.6:
			lowest = minf(lowest, p.y + sv.band_y)
	_check(lowest < target.visual_position().y - target.flight_half.y, "the ship actually dives under the enemy fitted box")
	var result := _fly(sv, u, path, boxes)
	_check(result.gap[0] > 0.0 and result.preview <= 0.5, "the entire dive clears the enemy and matches the line")
	battle.views.clear()
	battle.VU.clear()
	target.free()
	sv.free()


func _wing_and_camera() -> void:
	var wing: Node3D
	for kind in ["fighter", "bomber"]:
		var u := _unit(kind, "Squadron", 0, 0, 0, 0.2)
		u.tpl = kind
		wing = _ship(u)
		var result := _fly(wing, u, _bend(), [])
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


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	battle = BATTLE.new()
	battle.board = BOARD.new()
	_soft_turns()
	_crowd()
	_stern_sweep()
	_turn_and_ram()
	_dive()
	_wing_and_camera()
	battle.board.free()
	battle.free()
	world.free()
	for failure in fails:
		printerr("movement playback: FAIL " + failure)
	print("movement playback: %s" % ("PASS" if fails.is_empty() else "FAIL"))
	quit(0 if fails.is_empty() else 1)
