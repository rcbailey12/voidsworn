extends SceneTree
# Refs #4954. Exercise both clocks, including the 80 ms handoff to death.
const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const BOARD := preload("res://render/board.gd")
const SV := preload("res://render/ship_view.gd")
const HT := preload("res://render/hull_table.gd")
const HULL := preload("res://fx/fx_hull.gd")
const THRUST := preload("res://fx/thrust_profile.gd")

var battle := BATTLE.new()
var failures := 0
var cases := 0
var min_saved := INF


class Clock extends Node:
	var now := 0.0
	var tick := Callable()
	func later(_at: float, callback: Callable) -> void:
		tick = callback


func _init() -> void:
	GUARD.arm(self, "ram_contact_check")
	_run.call_deferred()


func _check(ok: bool, why: String) -> void:
	if not ok:
		if failures < 12:
			printerr("FAIL ram contact ", why)
		failures += 1


# Use the game's lengths and triangle ray service without the local art pack.
# The beam is deliberately narrower than the clearance envelope. A projected
# clearance box or a half-length guess will both miss the broadside plate.
func _ship(row: Dictionary) -> SV:
	var sv := SV.new()
	root.add_child(sv)
	sv.set_process(false)
	sv.u = row
	sv.fac = row.fac
	sv.code = HT.code_for(row.fac, row.cls)
	sv.tp = THRUST.of(sv.fac)
	sv.L = HT.drawn_length(sv.code, row.cls)
	sv.foot_shift = Vector3.RIGHT * HT.HEX_ACROSS * 0.5 if HT.two_hex(row.cls) else Vector3.ZERO
	sv.flight_half = Vector3(0.5, 0.12, 0.21) * sv.L
	sv.idle_sway = false
	sv.fx_engines = true
	sv.hull_pivot = Node3D.new()
	sv.add_child(sv.hull_pivot)
	sv.hull = Node3D.new()
	sv.hull_pivot.add_child(sv.hull)
	sv.hull.position = sv.foot_shift
	sv.ring = MeshInstance3D.new()
	sv.add_child(sv.ring)
	var box := BoxMesh.new()
	box.size = Vector3(1.0, 0.2, 0.22) * sv.L
	var hull := HULL.new()
	hull.c = sv.foot_shift
	hull.box = AABB(hull.c - box.size * 0.5, box.size)
	hull.tm = TriangleMesh.new()
	var arrays := box.get_mesh_arrays()
	var vertices: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var faces := PackedVector3Array()
	for index: int in arrays[Mesh.ARRAY_INDEX]:
		faces.append(vertices[index] + hull.c)
	_check(hull.tm.create_from_faces(faces), "fixture triangles")
	hull._find_bow()
	sv.attach = hull
	return sv


func _death(sv: SV) -> void:
	var clock := Clock.new()
	clock.now = sv._bob_time
	sv.fx_clock = clock
	sv.dead = true
	var retired := Node.new()
	var late := sv.ram_death_rebound.bind(retired)
	retired.free()
	var reach := sv._ram_offset
	late.call()
	_check(sv._ram_offset == reach and not clock.tick.is_valid(), "retired ship ignored")
	var ship := RefCounted.new()
	var frozen := sv._jet_motion()
	ship.set_meta("death_hull_motion", frozen)
	ship.set_meta("death_poses", [{"pose": frozen}])
	ship.set_meta("death_split", clock.now + 0.35)
	sv.ram_death_rebound(ship)
	for i in 21:
		clock.now += 1.0 / 60.0
		if clock.tick.is_valid():
			var step := clock.tick
			clock.tick = Callable()
			step.call()
	var pose: Transform3D = ship.get_meta("death_poses", [])[0].pose
	var motion: Transform3D = ship.get_meta("death_hull_motion", Transform3D.IDENTITY)
	_check(sv._ram_offset == Vector3.ZERO and pose.origin.length() < 0.001 and motion.is_equal_approx(pose), "wreck settled before split")
	sv.fx_clock = null
	clock.free()


func _fly(a: SV, b: SV, across: bool, count := 3, calm := false, lethal := false) -> void:
	var tag := "%s -> %s side=%s hexes=%d" % [a.code, b.code, across, count]
	var path := []
	for q in count:
		path.append({"q": q + 1, "r": 0, "f": 0})
	var original := path.duplicate(true)
	battle.views = {"a": a, "b": b}
	battle.reduce_motion = calm
	a.calm = calm
	a.snap_to(battle.board.hex_world(0, 0), 0.0)
	# ramInfo stops when the hex directly ahead of the ruled bow is occupied.
	var footprint := {"cls": a.u.cls, "q": count, "r": 0, "facing": 0}
	var target_q := int(battle.api.R.bowOf(footprint).q) + 1
	b.snap_to(battle.board.hex_world(target_q, 0), PI * 0.5 if across else 0.0)
	var pose := b.transform
	var aim: int = b.attach._rng.state
	var contact: int = b.attach._contact_rng.state
	var plan: Dictionary = battle._glide_plan_data(a, a.u, path, true, "b")
	# Main's ram used the same 0.72 pace, target clearance and holds as the
	# preview clock. Compare the complete move at equal speed, without timing CI.
	a.prepare_glide(plan.steps, plan.unit_s, plan.opts)
	var before := a.gl_T * float(plan.unit_s) if a.gl_clear_clock.is_empty() else a.gl_clear_clock[-1]
	var finish: Vector3 = battle.board.hex_world(count, 0)
	a.play_glide(plan.steps, plan.unit_s, plan.opts)
	var duration := a.path_dur
	var saved := minf(before, BATTLE.MOVE_CAP / 1000.0) - duration
	min_saved = minf(min_saved, saved)
	_check(saved >= 0.09, tag + " saved %.4fs" % saved)
	var frames := ceili(duration * 60.0)
	var dt := duration / frames
	var peak := 0.0
	var last := 0.0
	var coil := 0.0
	var hot := true
	for i in frames:
		var prev := a.position
		a._step_motion(dt + (1e-7 if i == frames - 1 else 0.0))
		last = a.position.distance_to(prev) / dt
		peak = maxf(peak, last)
		coil = minf(coil, a._ram_offset.x)
		if (frames - i - 1) * dt <= 0.30:
			hot = hot and a.jet_retro == 0.0 and a.jet_aft == 0.0 and not a.drive_cold and a.thrust > 0.7
	_check(hot and last > 0.5 * peak, tag + " drive or end speed %.2f/%.2f" % [last, peak])
	_check(not a.burning() and a.position == finish and a.cur_yaw == 0.0 and a.basis.is_equal_approx(Basis.IDENTITY), tag + " root")
	_check(path == original and b.transform == pose and aim == b.attach._rng.state and contact == b.attach._contact_rng.state, tag + " path, victim or RNG changed")
	_check(absf(coil / a.L + (0.0 if calm else 0.02)) < 0.0004, tag + " coil")
	var reach := a._ram_offset
	if calm:
		_check(reach == Vector3.ZERO, tag + " calm contact")
	else:
		var bow := a.transform * a._jet_motion() * (a.attach.bow as Vector3)
		var plate: AABB = b.transform * (b.attach.box as AABB)
		var gap := plate.position.x - bow.x
		if plate.position.x <= bow.x - reach.x + 0.0001:
			_check(reach.length() <= 0.0002, tag + " already touching")
		else:
			_check(gap >= -0.0001 and gap <= 0.5 and plate.grow(0.501).has_point(bow), tag + " gap %.4f" % gap)
	a.ram_hit()
	a._step_motion(0.08)
	if reach.length() > 0.001:
		_check(a._ram_offset.length() > 0.0 and a._ram_offset.length() < reach.length(), tag + " rebound at kill hold")
	if lethal:
		_death(a)
	else:
		a._step_motion(0.341)
		_check(a._ram_offset == Vector3.ZERO and a.position == finish and a.cur_yaw == 0.0, tag + " settled")
	cases += 1


func _angled(a: SV, b: SV) -> void:
	# A nonzero heading and a scaled, shifted plate. Move the target's drawn
	# pose after planning, as station keeping does, without moving its hex.
	var yaw := SV.yaw_of(1)
	var path := [{"q": 0, "r": 1, "f": 1}]
	battle.views = {"a": a, "b": b}
	a.snap_to(Vector3.ZERO, yaw)
	b.snap_to(battle.board.hex_world(0, 2), SV.yaw_of(2))
	var unit := a.u.duplicate()
	unit["id"] = "a"
	var preview: Dictionary = battle._preview_flight(unit, path, true, "b")
	var plan: Dictionary = battle._glide_plan_data(a, unit, path, true, "b")
	a.prepare_glide(plan.steps, plan.unit_s, plan.opts)
	_check(a.glide_preview() == preview.points and not preview.key[-1].opts.has("ram_gap"), "original preview clock and cache")
	a.play_glide(plan.steps, plan.unit_s, plan.opts)
	b.set_rest(0.1, Vector3(0.2, 0, 0.25), 0.92)
	b.hull.position.y += 4.0
	a.hull_pivot.rotation.y = 0.08  # An earlier hit is still turning the drawn hull.
	a._step_motion(a.path_dur)
	var bow := a.transform * a._jet_motion() * (a.attach.bow as Vector3)
	var local := (b.transform * b._jet_motion()).affine_inverse() * bow
	var box: AABB = b.attach.box
	_check(box.grow(0.001).has_point(local) and not box.grow(-0.001).has_point(local), "oblique contact on moved plating")
	_check(a.position == battle.board.hex_world(0, 1) and is_equal_approx(a.cur_yaw, yaw), "nonzero facing")
	a.ram_hit()
	a._step_motion(0.43)
	_check(a._ram_offset == Vector3.ZERO and is_equal_approx(a.hull_pivot.rotation.y, 0.08), "pivot preserved after rebound")
	a.hull_pivot.rotation.y = 0.0


func _run() -> void:
	battle.board = BOARD.new()
	battle.api = API.new()
	_check(battle.api.load_rules().is_empty(), "rules tables")
	var rng: int = battle.api.R.rng.rng_s
	var roster := {}
	for row: Dictionary in battle.api.R.HULLS.values():
		var key := "%s|%s" % [row.get("fac", ""), row.cls]
		if HT.AI_HULLS.has(key) and not roster.has(key):
			roster[key] = row
	_check(roster.size() >= 31, "six complete fleets")
	for row: Dictionary in roster.values():
		var a := _ship(row)
		for other: Dictionary in roster.values():
			var b := _ship(other)
			for across: bool in [false, true]:
				_fly(a, b, across)
			# Also cover the shortest legal run across all Sunward classes,
			# including the low V17_37 bow against V14_23 and V15_37.
			if a.fac == "sunward" and b.fac == "sunward":
				_fly(a, b, false, 1)
			b.free()
		a.free()
	var frigate := _ship(roster["eclipse|Frigate"])
	var cruiser := _ship(roster["sunward|Cruiser"])
	_angled(frigate, cruiser)
	frigate.snap_to(Vector3.ZERO, 0.0)
	cruiser.set_rest(0.0, Vector3.ZERO)
	cruiser.calm = true
	cruiser._step_motion(0.01)
	for path: Array in [[], [{"q": 0, "r": 0, "f": 0}]]:
		battle.views = {"a": frigate, "b": cruiser}
		var data: Dictionary = battle._glide_plan_data(frigate, frigate.u, path, true, "b")
		frigate.play_glide(data.steps, data.unit_s, data.opts)
		frigate._step_motion(0.1)
		frigate.ram_hit()
		_check(frigate.position == Vector3.ZERO and not frigate._ram_run and frigate._ram_offset == Vector3.ZERO, "empty or stationary ram")
	_fly(frigate, cruiser, true, 1, true)
	_fly(frigate, cruiser, true, 1, false, true)
	# playtest_combined_check mounts the hull directly under the view.
	var direct := _ship(frigate.u)
	for view: SV in [direct, cruiser]:
		view.hull.reparent(view)
		view.hull_pivot.free()
		view.hull_pivot = null
	var victim := _ship(cruiser.u)
	victim.snap_to(battle.board.hex_world(2, 0), 0.0)
	battle.views = {"a": direct, "b": victim}
	var plan: Dictionary = battle._glide_plan_data(direct, direct.u, [{"q": 1, "r": 0, "f": 0}], true, "b")
	var sample_gap: Callable = plan.opts.ram_gap
	_check((sample_gap.call() as Vector3).x > 0.0, "direct hull reaches the target")
	victim.hull.free()
	_check(sample_gap.call() == Vector3.ZERO, "retired target hull ignored")
	victim.free()
	_check(sample_gap.call() == Vector3.ZERO, "retired target ignored")
	_fly(direct, cruiser, true, 1, false, true)
	direct.free()
	_check(rng == battle.api.R.rng.rng_s, "rules RNG changed")
	frigate.free()
	cruiser.free()
	battle.board.free()
	battle.free()
	print("Ram contact: %d charges, minimum saved %.3fs, %d failures" % [cases, min_saved, failures])
	quit(0 if failures == 0 else 1)
