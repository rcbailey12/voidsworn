extends SceneTree
# Refs #5042. Measure the drawn keel independently of the flight and recoil clocks.
const GUARD := preload("res://tools/ci/check_guard.gd")
const SV := preload("res://render/ship_view.gd")
const FX := preload("res://fx/fx.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const CLIP := preload("res://bench/turn_clip_3066.gd")
const FLEETS := ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]
const UNIT := 0.56
const EPS := 0.00001
var failures := 0


func _init() -> void:
	GUARD.arm(self, "move_poses_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		if failures < 12:
			printerr("FAIL move pose ", message)
		failures += 1


func _view(faction: String) -> SV:
	var sv := SV.new()
	root.add_child(sv)
	sv.set_process(false)
	sv.fac = faction
	sv.tp = SV.THRUST.of(faction)
	sv.idle_sway = false
	sv.hull_pivot = Node3D.new()
	sv.hull_pivot.name = "hull_pivot"
	sv.add_child(sv.hull_pivot)
	sv.hull = Node3D.new()
	sv.hull_pivot.add_child(sv.hull)
	sv.ring = MeshInstance3D.new()
	sv.add_child(sv.ring)
	return sv


func _read(sv: SV) -> Vector2:
	var bow := sv.hull.basis.x
	return Vector2(sv.hull.position.x / sv.L, rad_to_deg(atan2(-bow.z, bow.x)))


# Main (948c1e4b98) reads the timed plan, then lands exactly on the last point.
# Keep that reference detached from the playback step and the drawn pose.
func _flight(faction: String, fps: int, samples: Array[Vector2], calm := false) -> void:
	var tag := "%s %d fps calm=%s " % [faction, fps, calm]
	var sv := _view(faction)
	var plan := _view(faction)
	sv.calm = calm
	plan.calm = calm
	var end := Basis(Vector3.UP, SV.yaw_of(1)).x * SV.HT.HEX_ACROSS
	var steps := [{"kind": "turn", "yaw": SV.yaw_of(1), "w": 0.65}, {"kind": "move", "p": end, "w": 1.0}]
	plan.prepare_glide(steps, UNIT, {})
	sv.play_glide(steps, UNIT)
	var duration := plan.gl_T * UNIT
	_check(sv.path_dur == duration and sv.gl_cv0 > 0.0, tag + "same duration and curved start")
	var dt := 1.0 / fps
	var p := 0.0
	var low := 0.0
	var high := 0.0
	var yaw := 0.0
	var previous := INF
	var index := 0
	for frame in range(1, ceili((duration + 1.0) * fps) + 1):
		p = minf(p + dt / duration, 1.0)
		var pose: Array = plan._gl_pose(p) if p < 1.0 else [end, plan.gl_final_yaw]
		plan.position = pose[0]
		plan.rotation.y = float(pose[1])
		plan.ring.rotation.y = -plan.rotation.y
		sv._step_motion(dt)
		_check(var_to_bytes(sv.transform) == var_to_bytes(plan.transform) and sv.burning() == (p < 1.0), tag + "root or clock")
		_check(var_to_bytes(sv.ring.transform) == var_to_bytes(plan.ring.transform), tag + "selection ring")
		var drawn := _read(sv)
		_check(sv.hull.position.y == 0.0 and sv.hull.position.z == 0.0 and sv.hull.basis.z.y == 0.0, tag + "level keel")
		_check(absf(rad_to_deg(asin(sv.hull.basis.x.y))) <= 1.2 + EPS and sv.bank == 0.0, tag + "trim")
		_check(absf(drawn.x) <= 0.025 + EPS and absf(drawn.y) <= 1.2 + EPS, tag + "caps")
		if calm:
			_check(sv.hull.transform == Transform3D.IDENTITY, tag + "Reduce Motion")
		elif frame * 15 % fps == 0:
			if fps == 15:
				samples.append(drawn)
			else:
				_check(drawn.distance_to(samples[index]) < EPS, tag + "frame %d" % frame)
			index += 1
		if frame * dt <= plan.gl_tm0 * UNIT:
			low = minf(low, drawn.x)
		if p == 1.0:
			_check(drawn.x >= 0.0 and drawn.x <= previous + EPS, tag + "smooth recovery")
			previous = drawn.x
			high = maxf(high, drawn.x)
		yaw = minf(yaw, drawn.y)
	if not calm:
		_check(low < 0.0 and high > 0.018 and yaw < -0.55, tag + "gather, carry and starboard swing")
	_check(_read(sv) == Vector2.ZERO, tag + "settled")
	plan.free()
	sv.free()


# Use the filmed route through the battle adapter. Hand-authoring a pivot
# between the two legs would bypass the powered retrace that flipped twice.
func _reverse(battle, unit: Dictionary) -> void:
	var sv := _view(unit.fac)
	sv.u = unit
	var path := CLIP.route_path("reverse")
	var plan: Dictionary = battle._glide_plan_data(sv, unit, path, false)
	sv.play_glide(plan.steps, plan.unit_s, plan.opts)
	var previous := sv.cur_yaw
	var drawn := previous
	var peak := 0.0
	var sweep := 0.0
	var farthest := 0.0
	for frame in ceili((sv.path_dur + 1.0) * 60.0):
		sv._process(1.0 / 60.0)
		var bow := sv.hull.global_basis.x
		var heading := atan2(-bow.z, bow.x)
		var step := absf(angle_difference(previous, sv.cur_yaw))
		peak = maxf(peak, maxf(step, absf(angle_difference(drawn, heading))))
		sweep += step
		farthest = maxf(farthest, sv.position.x)
		previous = sv.cur_yaw
		drawn = heading
	var tag := "%s reverse " % unit.fac
	_check(rad_to_deg(peak) < 3.5, tag + "peak root or hull step %.3f deg at 60 Hz" % rad_to_deg(peak))
	_check(absf(sweep - PI) < EPS and absf(angle_difference(sv.cur_yaw, SV.yaw_of(3))) < EPS, tag + "one half turn")
	_check(farthest > 1.9 * battle.board.HW and sv.position.is_equal_approx(battle.board.hex_world(1, 0)), tag + "out and back")
	_check(not sv.busy() and _read(sv) == Vector2.ZERO, tag + "settled")
	sv.free()


func _reverse_fleets() -> void:
	var rules := SV.HT.RULES.new()
	var error := rules.load_tables(SV.HT.RULES.TABLES_PATH)
	if not error.is_empty():
		_check(false, error)
		return
	var battle := CLIP.BATTLE.new()
	battle.board = CLIP.BOARD.new()
	var flown := {}
	for unit: Dictionary in rules.HULLS.values():
		if unit.get("cls") == "Cruiser" and unit.fac in FLEETS and not flown.has(unit.fac):
			_reverse(battle, unit)
			flown[unit.fac] = true
	_check(flown.size() == FLEETS.size(), "reverse covers all six cruisers")
	battle.board.free()
	battle.free()


func _peaks(faction: String, mass: float) -> Vector3:
	var sv := _view(faction)
	var profile: Dictionary = SV.THRUST.POSE[faction]
	sv._step_motion(0.0)
	_check(sv.hull.transform == Transform3D.IDENTITY, faction + " at rest")
	sv.play_glide([{"kind": "move", "p": Vector3.RIGHT * 24.0, "w": 1.0}], UNIT, {"mass": mass})
	var ignition := sv.gl_tm0 * UNIT
	var duration := sv.path_dur
	sv._step_motion(ignition)
	var gather := _read(sv).x
	_check(gather < -0.018 and absf(gather + float(profile.gather)) < EPS, faction + " ignition")
	sv._step_motion(duration - ignition + 1e-8)
	var carry := _read(sv).x
	_check(not sv.busy() and carry > 0.019 and absf(carry - float(profile.carry)) < EPS, faction + " arrival")
	# A shot astern adds to forward carry. A shot ahead subtracts from it.
	var clock := {"now": 0.0, "reduce_motion": false}
	var ship := SHIP.new()
	ship.root = sv
	ship.hull_pivot = sv.hull_pivot
	ship.hull = SHIP.HULL.new()
	ship.hull.fx_class = "Cruiser"
	ship.hull.L = sv.L
	ship.faction = faction
	ship.brace_volley(clock, Vector3.LEFT, 0.0, 0.0, 0.0, false, false, 1.0)
	clock.now = 1.0 / 15.0
	ship._react_step(clock, clock.now)
	sv._step_motion(clock.now)
	var kick := sv.hull_pivot.position.x
	_check(absf(kick / sv.L - 0.025) < EPS and absf(sv._jet_hull_pose().origin.x / sv.L - 0.04) < EPS, faction + " shared cap")
	ship._pd = Vector3.RIGHT * (0.005 * sv.L)
	ship._react_step(clock, 0.0)
	sv._step_motion(0.0)
	_check(absf(_read(sv).x - 0.01) < EPS, faction + " hit and brace leave 1% for carry")
	sv.hull_pivot.position.x = sv.L * 0.05
	sv._step_motion(0.0)
	_check(_read(sv).x == 0.0, faction + " excess hit cannot reverse carry")
	sv.hull_pivot.position.x = -kick
	sv._step_motion(0.0)
	_check(absf(_read(sv).x - carry) < 0.003 and sv._jet_hull_pose().origin.x < 0.0, faction + " opposing kick")
	sv.hull_pivot.transform = Transform3D.IDENTITY
	var settle := clampf(lerpf(0.4, 0.9, mass / SV.MASS_MAX) * float(profile.move_settle), 0.35, 0.9)
	sv._step_motion(settle * 0.5 - float(clock.now))
	_check(absf(_read(sv).x - carry * 0.5) < EPS, faction + " half recovery")
	sv._step_motion(settle * 0.5)
	_check(_read(sv) == Vector2.ZERO, faction + " return to rest")
	sv.play_glide([{"kind": "turn", "yaw": PI / 3.0, "w": 0.65}], UNIT, {"mass": mass})
	sv._step_motion(sv.path_dur)
	var yaw := _read(sv).y
	_check(yaw >= 0.6 - EPS and yaw <= 1.2 + EPS and absf(yaw - float(profile.yaw)) < EPS, faction + " port swing")
	sv._step_motion(settle * 0.5)
	_check(absf(_read(sv).y - yaw * 0.5) < EPS, faction + " yaw easing")
	sv.calm = true
	_check(_read(sv) == Vector2.ZERO, faction + " live toggle")
	sv.calm = false
	sv._step_motion(0.01)
	_check(_read(sv) == Vector2.ZERO, faction + " no resumed swing")
	sv.free()
	return Vector3(gather, carry, settle)


func _chain(sv: SV, steps: Array, opts: Dictionary, tag: String) -> void:
	var before := sv.hull.global_transform
	var drawn := _read(sv)
	sv.play_glide(steps, UNIT, opts)
	_check(sv.hull.global_transform == before, tag + " no snap at booking")
	sv._step_motion(0.0)
	_check(sv.hull.global_transform.is_equal_approx(before), tag + " same position and yaw on first sample")
	sv._step_motion(1.0 / 120.0)
	var change := (_read(sv) - drawn).abs()
	_check(change.x < 0.001 and change.y < 0.02, tag + " continuous first frame")


func _to_arrival(sv: SV, lead := 0.0) -> void:
	# path_dur stays at the full duration. Any excess step advances recovery.
	var left := (1.0 - sv.gl_p) * sv.path_dur
	_check(left > lead, "glide still in progress before sample")
	sv._step_motion(left - lead + 1e-8)
	_check(sv.burning() == (lead > 0.0), "glide ends on the arrival sample")


func _interruptions() -> void:
	var sv := _view("sunward")
	var peak := float(SV.THRUST.POSE.sunward.yaw)
	sv.play_glide([{"kind": "turn", "yaw": PI / 3.0, "w": 0.65}], UNIT)
	sv._step_motion(sv.path_dur)
	_check(_read(sv).y > 1.0, "first turn at peak swing")
	_chain(sv, [{"kind": "turn", "yaw": 2.0 * PI / 3.0, "w": 0.65}], {}, "turn to turn")
	sv._step_motion(0.09)
	var fading := _read(sv).y
	_check(fading > 0.0 and fading < peak, "first swing fades during second turn")
	sv._step_motion(0.09)
	_check(absf(_read(sv).y) < EPS, "old swing eases out")
	_to_arrival(sv, 0.10)
	var rising := _read(sv).y
	_check(rising > 0.0 and rising < peak, "second swing builds before arrival")
	_to_arrival(sv)
	_check(_read(sv).y > 1.0, "second turn has its own swing")
	_check(absf(_read(sv).y - peak) < EPS, "second turn reaches full faction swing")
	sv.snap_to(Vector3.ZERO, 0.0)
	_check(_read(sv) == Vector2.ZERO, "snap clears chained swing")
	var ahead := [{"kind": "move", "p": Vector3.RIGHT * 18.0, "w": 1.0}]
	sv.play_glide(ahead, UNIT)
	sv._step_motion(sv.gl_tm0 * UNIT)
	_check(_read(sv).x < 0.0, "drawn hull gathering")
	sv.calm = true
	_check(_read(sv) == Vector2.ZERO, "live toggle removes gather immediately")
	_to_arrival(sv)
	_check(sv.hull.transform == Transform3D.IDENTITY, "no calm carry")
	sv.calm = false
	sv.play_glide([{"kind": "move", "p": Vector3.ZERO, "w": 1.0, "slide": true}], UNIT, {"thrusters": true})
	sv._step_motion(sv.path_dur)
	_check(_read(sv).x < -0.02, "back-off carries astern")
	var gap := func() -> float: return 1.25
	_chain(sv, ahead, {"charge": true, "ram_gap": gap}, "move to ram")
	_to_arrival(sv)
	_check(sv.hull.position == Vector3.RIGHT * 1.25, "ram replaces carry and keeps full contact reach")
	sv.ram_hit()
	sv._step_motion(SV.RAM_RETURN + 0.01)
	_check(_read(sv) == Vector2.ZERO, "ram return stays independent")
	sv.free()


func _gunship(fx: FX, id: String, x: float) -> SV:
	var sv := _view("sunward")
	sv.position.x = x
	sv.L = 26.0
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(sv.L, 3.0, 6.0)
	mesh.mesh = box
	sv.hull.add_child(mesh)
	var socket := Node3D.new()
	socket.name = "hp_w0_hbattery_F_0"
	socket.position = Vector3(sv.L * 0.5, 1.0, 0.0)
	socket.rotation.y = -PI / 2.0
	sv.hull.add_child(socket)
	fx.add_ship(id, sv, {"meshes": [mesh], "shielded": false, "cls": "Cruiser", "faction": sv.fac})
	return sv


func _play_to(fx: FX, sv: SV, t: float) -> void:
	for frame in 300:
		var left: float = t - fx.now
		if left < 1e-7:
			break
		var dt := minf(left, 1.0 / 60.0)
		fx.step(dt)
		sv._process(dt)
	_check(absf(fx.now - t) < 1e-6, "reached effect time %.4f" % t)


func _move_then_fire() -> void:
	var fx := FX.new()
	root.add_child(fx)
	fx.manual = true
	fx.defer_initial_cuts = true
	fx.setup({"quality": "high"})
	fx.rng.seed = 5042
	var sv := _gunship(fx, "A", 0.0)
	var target := _gunship(fx, "T", 120.0)
	var socket := sv.hull.get_node("hp_w0_hbattery_F_0") as Node3D
	sv.idle_sway = true
	sv.play_glide([{"kind": "move", "p": Vector3.RIGHT * 30.0, "w": 1.0}], UNIT)
	_play_to(fx, sv, fx.now + sv.path_dur + 1e-6)
	var start: float = fx.now
	var carry := sv.hull.position.x
	_check(carry > 0.6 and not sv.burning(), "book at peak carry without waiting")
	var result := fx.volley("A", "battery", "T", {"weapon_id": "hbattery", "slot": 0, "shots": [true, true, true, true]})
	var fires: Array = result.fires
	var order: Array = range(fires.size())
	order.sort_custom(func(a: int, b: int) -> bool: return float(fires[a]) < float(fires[b]))
	_check(order.size() == 4 and fires.max() > fires.min(), "staggered shots")
	for i: int in order:
		_play_to(fx, sv, start + float(fires[i]))
		var mount: Dictionary = result.muzzles[i]
		_check(not mount.has("fallback") and socket.global_position.distance_to(mount.p) <= 0.05, "booked muzzle %d" % i)
		_check(not sv.busy() and absf(sv.hull.position.x - carry) < EPS, "carry through shot %d" % i)
	_play_to(fx, sv, fx.now + 1.0 / 120.0)
	_check(absf(sv.hull.position.x - carry) < 0.01, "no jump on release")
	sv.idle_sway = false
	_play_to(fx, sv, fx.now + 0.2)
	_check(sv.hull.position.x > 0.0 and sv.hull.position.x < carry, "carry resumes after last shot")
	_play_to(fx, sv, fx.now + 1.0)
	_check(_read(sv) == Vector2.ZERO and not sv.busy(), "volley returns fully to rest")
	fx.free()
	sv.free()
	target.free()
	FX.clear_static()


func _run() -> void:
	var orphans := Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)
	_interruptions()
	_reverse_fleets()
	var styles := {}
	for faction: String in FLEETS:
		var samples: Array[Vector2] = []
		for fps: int in [15, 30, 60, 120]:
			_flight(faction, fps, samples)
		_flight(faction, 60, samples, true)
		var light := _peaks(faction, 0.0)
		var heavy := _peaks(faction, SV.MASS_MAX)
		_check(light.z < heavy.z, faction + " heavier hull settles later")
		styles[heavy] = true
	_check(styles.size() == 6, "distinct fleet poses")
	_move_then_fire()
	await process_frame
	_check(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT) == orphans, "no new orphan nodes")
	print("move_poses_check: 6 factions, 4 frame rates, failures=", failures)
	quit(1 if failures else 0)
