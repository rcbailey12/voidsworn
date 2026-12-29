extends SceneTree
# Issue 4951: measure a socket on the drawn hull, independently of the booked pose.
const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const THRUST := preload("res://fx/thrust_profile.gd")
const SCALE := "VS_BRACE_KICK_SCALE"
const GUNS := ["hbattery", "lance", "torp", "autocannon"]
const FIRST := [0.20, 0.29, 0.75, 0.05]
const RISE := [1.0 / 15.0, 1.0 / 15.0, 0.09, 1.0 / 15.0]
const FACTIONS := ["sunward", "meridian", "hullbreakers", "glasswrights", "chorus", "eclipse"]
var fx := FX.new()
var ship: SHIP
var failures := 0


func _init() -> void:
	GUARD.arm(self, "fire_brace_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		if failures < 20:
			print("FAIL ", message)


func _fixture(id: String, at: Vector3) -> SHIP:
	var body := Node3D.new()
	root.add_child(body)
	body.position = at
	body.rotation.y = 0.57
	var pivot := Node3D.new()
	pivot.name = "hull_pivot"
	body.add_child(pivot)
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(20, 3, 6)
	mesh.mesh = box
	pivot.add_child(mesh)
	for i in GUNS.size():
		var socket := Node3D.new()
		socket.name = "hp_w%d_%s_F_0" % [i, GUNS[i]]
		socket.position = Vector3(10, 1, i - 2)
		socket.rotation.y = -PI / 2.0
		pivot.add_child(socket)
	fx.add_ship(id, body, {"meshes": [mesh], "shielded": false, "cls": "Cruiser", "faction": "sunward"})
	return fx.ship(id)


func _socket(i: int) -> Node3D:
	return ship.hull_pivot.get_node("hp_w%d_%s_F_0" % [i, GUNS[i]]) as Node3D


func _sample(t: float) -> Transform3D:
	var dt: float = t - fx.now
	fx.now = t
	ship._react_step(fx, dt)
	return ship.hull_pivot.transform


func _schedule(i: int, scale_factor := 1.0) -> void:
	var t: float = fx.now
	var first: float = t + float(FIRST[i])
	ship.brace_volley(fx, ship.root.global_basis.z, first, first + 0.12,
			first + 0.82 if i == 1 else 0.0, i == 2, i == 3, scale_factor)


func _matrix(i: int) -> void:
	var tag := "%s weight %d %s " % [ship.faction, ship.weight, GUNS[i]]
	var body := ship.root.global_transform
	var socket := _socket(i)
	var muzzle := socket.global_position
	var state: int = fx.rng.state
	var t: float = fx.now
	var first := t + float(FIRST[i])
	var last := first + 0.12
	var peak := last + float(RISE[i])
	var release := last + 0.7 if i == 1 else peak
	var fraction := 0.006 if i == 3 else (0.015 if ship.weight == 4 else 0.025)
	var kick := -Vector3.BACK * fraction * ship.hull.L
	var profile: Dictionary = THRUST.POSE[ship.faction]
	_schedule(i)
	var lean := _sample(t + (float(FIRST[i]) - (0.0 if i == 1 else 0.021)) * 0.74)
	if i == 3:
		_check(lean.is_equal_approx(Transform3D.IDENTITY), tag + "light wind-up")
	else:
		var heel := rad_to_deg(lean.basis.y.angle_to(Vector3.UP))
		_check(is_equal_approx(lean.origin.z, ship.hull.L * 0.01 * float(profile.lean)), tag + "lean")
		_check(lean.basis.y.z > 0.0 and heel >= 0.999 and heel <= (1.201 if ship.weight >= 3 else 1.501), tag + "heel")
	_sample(first)
	_check(socket.global_position.distance_to(muzzle) < 0.05, tag + "muzzle at first fire")
	_check(_sample(last).is_equal_approx(Transform3D.IDENTITY), tag + "lock through last shot")
	_check(_sample(peak).origin.is_equal_approx(kick), tag + "peak and direction")
	_check(_sample(release).origin.is_equal_approx(kick), tag + "hold through beam end")
	var duration := 0.4 if ship.weight <= 1 else (0.65 if ship.weight == 2 else 0.9)
	var settle := clampf(duration * float(profile.settle), 0.4, 0.9)
	var overshoot := float(profile.overshoot)
	var swing := _sample(release + settle * 0.74).origin.z
	if overshoot == 0.0:
		_check(kick.z < swing and swing < 0.0, tag + "still returning at 74%")
	else:
		_check(absf(swing + kick.z * overshoot) < 0.0001, tag + "swing past rest")
	_check(_sample(release + settle + 0.001).is_equal_approx(Transform3D.IDENTITY), tag + "settled")
	var release_delay := release - t
	var reference: Array[Transform3D] = []
	for fps: int in [15, 30, 60, 120]:
		t = fx.now
		_schedule(i)
		var index := 0
		var previous_z := kick.z
		for frame in range(1, 3 * fps + 1):
			var elapsed := float(frame) / fps
			var pose := _sample(t + elapsed)
			if overshoot == 0.0 and elapsed >= release_delay:
				_check(pose.origin.z >= previous_z - 1e-6 and pose.origin.z <= 0.0,
						tag + "monotonic recovery at %d fps, frame %d" % [fps, frame])
				previous_z = pose.origin.z
			if (frame * 15) % fps == 0:
				if fps == 15:
					reference.append(pose)
				else:
					_check(pose.is_equal_approx(reference[index]), tag + "at %d fps, frame %d" % [fps, frame])
				index += 1
	fx.reduce_motion = true
	_schedule(i)
	t = fx.now
	for offset: float in [0.1, peak - first + float(FIRST[i]), 1.0]:
		_check(_sample(t + offset).is_equal_approx(Transform3D.IDENTITY), tag + "Reduce Motion")
	fx.reduce_motion = false
	_check(ship.root.global_transform.is_equal_approx(body) and fx.rng.state == state, tag + "root and dice")


func _overlap() -> void:
	var t: float = fx.now
	_schedule(0)
	_schedule(3)
	var peak := t + float(FIRST[0]) + 0.12 + float(RISE[0])
	var recoil := _sample(peak)
	_check(is_equal_approx(recoil.origin.z, -ship.hull.L * 0.025), "largest stroke only")
	var socket := _socket(0)
	var booked := socket.global_position
	ship.brace_volley(fx, ship.root.global_basis.x, t + 0.59, t + 0.59, 0.0, false, false, 1.0)
	_check(_sample(peak).is_equal_approx(recoil), "no jump on interruption")
	_sample(t + 0.52)
	_sample(t + 0.59)
	_check(socket.global_position.distance_to(booked) < 0.05, "second volley locks to moving start")
	fx.reduce_motion = true
	_check(_sample(t + 0.65).is_equal_approx(Transform3D.IDENTITY), "Reduce Motion cancels in flight")
	fx.reduce_motion = false
	_check(_sample(t + 0.7).is_equal_approx(Transform3D.IDENTITY), "cancelled kick stays off")


func _paced_overlap() -> void:
	var socket := _socket(0)
	var booked := socket.global_position
	var t: float = fx.now
	ship.brace_volley(fx, ship.root.global_basis.z, t + 0.20, t + 0.47, 0.0, false, false, 1.6)
	_sample(t + 0.20)
	_sample(t + 0.31)
	ship.brace_volley(fx, ship.root.global_basis.x, t + 0.51, t + 0.63, 0.0, false, false, 1.0)
	for shot: float in [0.36, 0.44, 0.47, 0.51, 0.63]:
		_sample(t + shot)
		_check(socket.global_position.distance_to(booked) < 0.05, "paced muzzle at %.2f" % shot)
	var peak := _sample(t + 0.63 + 1.0 / 15.0)
	_check(peak.origin.is_equal_approx(-Vector3.BACK * ship.hull.L * 0.04), "paced largest kick after both guns")
	_sample(t + 2.0)


func _late_clock() -> void:
	fx.now = 20000.0
	var t: float = fx.now
	_schedule(0)
	var lock := t + 0.20 - 0.021
	var apex := lerpf(t, lock, 0.74)
	var half_lean := ship.hull.L * 0.01 * float(THRUST.POSE.sunward.lean) * 0.5
	_check(is_equal_approx(_sample(lerpf(t, apex, 0.5)).origin.z, half_lean), "late clock lean up")
	_check(is_equal_approx(_sample(lerpf(apex, lock, 0.5)).origin.z, half_lean), "late clock lean down")
	var mid := _sample(t + 0.32 + 0.5 / 15.0)
	_check(is_equal_approx(mid.origin.z, -ship.hull.L * 0.025 * 0.5), "late clock half kick")
	_sample(t + 2.0)


# Include queued callbacks and any hit pause in the integration pass.
func _play_to(t: float) -> Transform3D:
	for frame in 300:
		var remaining: float = t - fx.now
		if remaining < 1e-7:
			break
		fx.step(minf(remaining, 1.0 / 30.0))
	_check(absf(t - fx.now) < 1e-6, "reached effect time %.4f" % t)
	return ship.hull_pivot.transform


func _live(i: int, scale_factor: float) -> void:
	OS.set_environment(SCALE, str(scale_factor))
	var t: float = fx.now
	var kind: String = ["battery", "lance", "torp", "battery"][i]
	var result := fx.volley("A", kind, "T", {"weapon_id": GUNS[i], "slot": i, "shots": [true, true]})
	var fires: Array = result.fires
	var last := t + float(fires.max())
	var socket := _socket(i)
	var ahead := _play_to(t + float(fires.min()) * 0.6)
	_check((ahead.origin.x > 0.0) == (i != 3 and scale_factor > 0.0), "live wind-up " + str(GUNS[i]))
	_play_to(t + float(fires.min()))
	_check(socket.global_position.distance_to(result.muzzles[0].p) < 0.05, str(GUNS[i]) + " booked world muzzle")
	if scale_factor > 0.0:
		_check(_play_to(last).origin.is_zero_approx(), "no per-shot sum")
		var size := ship.hull.L * (0.006 if i == 3 else 0.025) * scale_factor
		_check(absf(_play_to(last + float(RISE[i])).origin.length() - size) < 0.0001, str(GUNS[i]) + " scaled stroke")
		if i == 1:
			_check(absf(_play_to(last + 0.7).origin.length() - size) < 0.0001, "live beam held")
	else:
		var current := _play_to(last + 0.09).origin
		_check(current.x < 0.0 and current.length() < 0.006 * ship.hull.L, "zero scale preserves original shell recoil")
	_play_to(last + 4.0)


func _during_lean() -> void:
	OS.set_environment(SCALE, "1")
	var t: float = fx.now
	var socket := _socket(0)
	var booked := socket.global_position
	_schedule(2)
	var lean := _play_to(t + 0.45)
	_check(socket.global_position.distance_to(booked) > 0.05, "follow-up starts during vent")
	var start: float = fx.now
	var result := fx.volley("A", "battery", "T", {"weapon_id": GUNS[0], "slot": 0, "shots": [true]})
	_check(_sample(start).is_equal_approx(lean), "no jump when booking during vent")
	_play_to(start + float(result.fires[0]))
	_check(socket.global_position.distance_to(result.muzzles[0].p) < 0.05, "follow-up muzzle during vent")
	_play_to(t + 0.75)
	_check(socket.global_position.distance_to(booked) < 0.05, "original lock after interrupted vent")
	_play_to(t + 4.0)


func _run() -> void:
	root.add_child(fx)
	fx.manual = true
	fx.defer_initial_cuts = true
	fx.setup({"quality": "high"})
	fx.rng.seed = 4951
	ship = _fixture("A", Vector3(17, 0, -3))
	_fixture("T", ship.root.to_global(Vector3(90, 0, 0)))
	var old := OS.get_environment(SCALE)
	var present := OS.has_environment(SCALE)
	OS.unset_environment(SCALE)
	_check(WEAP.brace_kick_scale() == 1.0, "default amplitude")
	for raw: String in ["-1", "bad", "99"]:
		OS.set_environment(SCALE, raw)
		_check(is_equal_approx(WEAP.brace_kick_scale(), float({"-1": 0, "bad": 1, "99": 1.6}[raw])), "safe scale " + raw)
	for i in GUNS.size():
		_live(i, 1.0)
	_live(0, 1.6)
	_live(0, 0.0)
	_during_lean()
	if present:
		OS.set_environment(SCALE, old)
	else:
		OS.unset_environment(SCALE)
	_overlap()
	_paced_overlap()
	_late_clock()
	for faction: String in FACTIONS:
		ship.faction = faction
		for weight in 5:
			ship.weight = weight
			ship.hull.fx_class = ["Squadron", "Frigate", "Cruiser", "Battleship", "Dreadnought"][weight]
			for i in GUNS.size():
				_matrix(i)
	var shooter := ship.root
	var target := fx.ship("T").root
	fx.free()
	shooter.free()
	target.free()
	print("fire_brace_check: 6 factions x 5 weights x 4 weapons, failures=", failures)
	quit(1 if failures else 0)
