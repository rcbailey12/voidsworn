extends SceneTree
# Refs #5043. Inspect the visible drive and actual pooled cards on the shipped launch clock.
const GUARD := preload("res://tools/ci/check_guard.gd")
const PROBE := preload("res://tools/ci/vertex_probe.gd")
const FX := preload("res://fx/fx.gd")
const W := preload("res://fx/fx_weapons.gd")
const TRAIL := preload("res://fx/layers/trail.gd")
const PLUME := "combat_vfx|wpn_trail_exhaust_plume"
var failures := 0
var label := ""


func _init() -> void:
	GUARD.arm(self, "guided_drive_wake_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		push_error(label + " " + what)


func _at(fx: FX, time: float) -> void:
	fx.now = time
	fx.step(0.0)


func _nozzle(body: Node3D, lit: bool) -> void:
	var kit := body.get_node_or_null("kit_body")
	if kit == null:
		_check(body.has_meta("baked_star_tail"), "missing kit")
		return
	var rows: Array = kit.get_meta("nozzles", [])
	_check(not rows.is_empty(), "no nozzle surfaces")
	for row: Array in rows:
		_check(row[0].get_surface_override_material(row[1]) == row[2 if lit else 3], "nozzle lit=%s" % lit)


func _kit_seat(body: Node3D, plume: MeshInstance3D, faction: String) -> void:
	var kit := body.get_node_or_null("kit_body") as Node3D
	if kit == null:
		_check(false, "missing powered kit")
		return
	# Measure the meshes independently of the cached contact box and the detached wake marker.
	var lip := INF
	for part: MeshInstance3D in kit.get_children():
		var box: AABB = kit.transform * part.transform * part.get_aabb()
		lip = minf(lip, box.position.x)
	var inside := false
	for row: Array in kit.get_meta("nozzles", []):
		var port := row[0] as MeshInstance3D
		var throat: AABB = kit.transform * port.transform * port.get_aabb()
		inside = inside or (throat.has_point(plume.position) and plume.position.x <= throat.get_center().x + 0.00001)
	var inset := plume.position.x - lip
	_check(inside and inset > 0.0 and inset <= 0.14001 and is_zero_approx(plume.position.y) and is_zero_approx(plume.position.z),
		"drive must start on axis inside the lit throat, lip=%f plume=%s" % [lip, plume.position])
	if faction == "sunward":
		_check(is_equal_approx(inset, 0.14), "preserve Sunward throat overlap")


func _star_geometry(body: Node3D) -> void:
	var pieces: Array = body.get_meta("baked_body", [])
	if pieces.is_empty():
		_check(false, "missing star body")
		return
	var core: MeshInstance3D = pieces[0]
	var bounds: AABB = body.get_meta("solid_bounds", AABB())
	_check(core.is_visible_in_tree() and core.mesh is ArrayMesh and bounds.is_equal_approx(core.transform * core.get_aabb())
		and minf(bounds.size.y, bounds.size.z) > 0.38 * bounds.size.x, "solid prism sets contact bounds")
	# A non-flat mesh still looks flat if its shader billboards the vertices. Check both sides in an oblique view.
	var near_side := Vector3.ZERO
	var far_side := Vector3.ZERO
	for v: Vector3 in core.mesh.get_faces():
		if v.z > near_side.z: near_side = v
		if v.z < far_side.z: far_side = v
	_check(near_side.z > 0.0 and far_side.z < 0.0, "crystal faces straddle the flight axis")
	var view := Transform3D(Basis.from_euler(Vector3(0.35, 0.62, 0.1)), Vector3(0, 0, -20))
	var probe := PROBE.new(core.material_override as ShaderMaterial, {"scene_t": 1.0, "fx_px": 0.0,
		"VIEW_MATRIX": Projection(view), "MODEL_MATRIX": Projection(core.transform), "PROJECTION_MATRIX": Projection(Transform3D.IDENTITY)})
	for v: Vector3 in [near_side, far_side]:
		var drawn := probe.run({"VERTEX": v, "UV": Vector2(0.5, 0.5), "flight_plane": Vector4.ZERO})
		var got: Vector4 = drawn.get("POSITION", Vector4.ZERO)
		_check(probe.trouble.is_empty() and Vector3(got.x, got.y, got.z).distance_to(view * (core.transform * v)) < 0.0001,
			"drawn crystal retains its depth " + probe.trouble)
		if v == far_side:
			_check((drawn["UV"] as Vector2).distance_to(Vector2(0.5, 0.5)) > 0.1, "fin samples the etched glass away from the single baked UV")


# Project the actual braid at battle range. The minimum pixel size must not hold the tail open.
func _braid(mat: ShaderMaterial, time: float) -> Vector3:
	var probe := PROBE.new(mat, {"scene_t": time, "fx_px": 1.0, "VIEW_MATRIX": Projection(Transform3D(Basis.IDENTITY, Vector3(0, 0, -170))),
		"MODEL_MATRIX": Projection(Transform3D.IDENTITY), "PROJECTION_MATRIX": Projection.create_perspective(45.0, 16.0 / 9.0, 1.0, 2000.0)})
	var seat: Vector4 = probe.run({"VERTEX": Vector3.ZERO, "flight_plane": Vector4.ZERO}).get("POSITION", Vector4.ZERO)
	var end: Vector4 = probe.run({"VERTEX": Vector3(0, -0.5, 0)}).get("POSITION", Vector4.ZERO)
	_check(probe.trouble.is_empty(), "braid projection " + probe.trouble)
	return Vector3(seat.x, seat.x - end.x, float(mat.get_shader_parameter("opacity")))


func _wake(fx: FX, p: Dictionary, low: bool) -> void:
	var rocket: bool = p.lk == "rockets"
	var first: float = p.t0 + (0.21 if rocket else 0.23)
	var step := (0.23 if rocket else 0.25) * (1.5 if low else 1.0)
	_at(fx, first - 0.001)
	_check(not p.has("combat_wake_last"), "ignition gap")
	_at(fx, first)
	_at(fx, first + step - 0.001)
	_check(p.get("combat_wake_last") == first, "one wake before next slot")
	_at(fx, first + step)
	_check(p.get("combat_wake_last") == first + step, "second slot")
	# Force a grazing sample with velocity toward the plate. The whole card must clear it even at end of life.
	fx.now = first + 2.0 * step + 0.001
	var axis: Vector3 = p.axis
	TRAIL.sample(fx, p, p.c, -axis, fx.now)
	W._combat_torp_exhaust(fx, p, axis)
	_check(W._projectile_exhaust(fx, p, axis) == 0, "no stock exhaust beside baked wake")
	var count := 0
	for card in fx.get_children():
		if not card is MeshInstance3D or not card.get_meta("pic_live", false) or card.get_meta("pic_key", "") not in [PLUME, "wburst|cool"]:
			continue
		var mat := (card as MeshInstance3D).material_override as ShaderMaterial
		if not is_equal_approx(float(mat.get_shader_parameter("born")), fx.now):
			continue
		count += 1
		var life: float = mat.get_shader_parameter("lifetime")
		var extent: float = mat.get_shader_parameter("extent")
		var velocity: Vector3 = mat.get_shader_parameter("velocity")
		var radius := extent * 1.45 * 0.71 if low else 0.79 * maxf(extent, 9.0 * 180.0 * tan(PI / 8.0) / 540.0)
		var offset: Vector3 = (card as MeshInstance3D).global_position - p.c
		_check(axis.dot(offset) + radius < 0.0 and axis.dot(offset + velocity * life) + radius < 0.0, "expanded wake clears plate")
		_check(card.get_meta("pic_key", "") == ("wburst|cool" if low else PLUME) and life < step, "one non-overlapping bake")
	_check(count == 1, "one card per sample, got %d" % count)


# Put the live card across the plate. An identity projection leaves POSITION in view space.
func _drive_corners(mat: ShaderMaterial, p: Dictionary, time: float) -> void:
	var axis: Vector3 = p.axis
	var eye := Transform3D(Basis(Vector3.UP, 0.45), Vector3(42, 6, 40))
	var model := Transform3D((p.mesh as Node3D).global_basis, p.c)
	var probe := PROBE.new(mat, {"scene_t": time, "fx_px": 1.0, "fx_calm": 0.0, "fx_gain": 1.0,
		"VIEW_MATRIX": Projection(eye.affine_inverse()), "MODEL_MATRIX": Projection(model),
		"PROJECTION_MATRIX": Projection(Transform3D.IDENTITY)})
	var plane: Vector4 = mat.get_shader_parameter("flight_plane")
	var clipped := 0
	for i in 4:
		var corner := Vector3(float(i % 2) - 0.5, float(i >> 1) - 0.5, 0.0)
		var raw: Vector4 = probe.run({"VERTEX": corner, "flight_plane": Vector4.ZERO}).get("POSITION", Vector4.ZERO)
		var got: Vector4 = probe.run({"VERTEX": corner, "flight_plane": plane}).get("POSITION", Vector4.ZERO)
		if not probe.trouble.is_empty():
			_check(false, probe.trouble)
			return
		var before := eye * Vector3(raw.x, raw.y, raw.z)
		var after := eye * Vector3(got.x, got.y, got.z)
		var past := axis.dot(before - p.c)
		clipped += int(past > 0.0)
		_check(axis.dot(after - p.c) < 0.0 and after.distance_to(before - axis * maxf(past + 0.001, 0.0)) < 0.0001,
			"drawn corner clears plate without sliding along it")
	_check(clipped > 0 and clipped < 4, "card straddles plate before clipping")


func _case(faction: String, low: bool, pd: bool) -> void:
	label = "%s low=%s pd=%s" % [faction, low, pd]
	var fx := FX.new()
	root.add_child(fx)
	var cam := Camera3D.new()
	fx.add_child(cam)
	cam.position.z = 180.0
	cam.fov = 45.0
	fx.manual = true
	fx.setup({"quality": "low" if low else "high", "camera": cam, "director": false, "seed": 5043})
	var star := faction == "glasswrights"
	var lk := W.look_of("torp", "startorp" if star else "torp", faction)
	var fac := fx.faction_info(faction)
	var n := 4 if lk == "rockets" else 1
	var rhythm := W._volley_rng(fx)
	var saved := rhythm.state
	var pattern := W._volley_pattern(rhythm, n)
	rhythm.state = saved
	var expected := RandomNumberGenerator.new()
	expected.state = fx.rng.state
	var end := W._launch(fx, lk, Vector3.ZERO, Vector3.RIGHT, Vector3(60, 0, 3), 1.0, 3.0,
		fac.weapon, fac, 1.0, 0, pd, null, rhythm, 1.0, faction, "", false, true)
	for i in n * ((8 if n == 4 else 6) + int(star) + (16 if pd else 0)):
		expected.randf()
	_check(fx.rng.state == expected.state, "main launch RNG")
	var rack: Array = fx.dstate.proj
	_check(rack.size() == n and is_equal_approx(end, 3.0 + pattern.back().phase * 0.03), "rack timing")
	while rack.size() > 1:
		W._projectile_free(fx, rack.pop_back()) # isolate the lead nozzle
	var p: Dictionary = rack[0]
	var t: float = p.t0
	var stop := minf(p.t1, p.dead_at)
	var body: Node3D = p.mesh
	var plume := body.get_node("exhaust") as MeshInstance3D
	var piece: MeshInstance3D = body.get_meta("baked_star_tail", plume)
	var mat := piece.material_override as ShaderMaterial
	_at(fx, t - 0.001)
	_check(body.visible and not piece.visible and not plume.visible and not p.has("lit"), "dark slide")
	_nozzle(body, false)
	var before_ignite: int = fx.rng.state
	_at(fx, t)
	_nozzle(body, true)
	var state: int = fx.rng.state
	_check(piece.is_visible_in_tree() and plume.visible != star and p.has("baked_wake") and not p.has("trail"), "one drive")
	if star:
		_star_geometry(body)
		var cold := _braid(mat, fx.now)
		_at(fx, t + 0.03)
		var rising := _braid(mat, fx.now)
		_at(fx, t + 0.06)
		var full := _braid(mat, fx.now)
		_check(full.x < 0.0 and full.y > 0.0 and full.z > 0.0 and cold.is_equal_approx(Vector3(full.x, 0, 0))
			and rising.is_equal_approx(full * Vector3(1, 0.5, 0.5)), "braid lights and extends from a fixed seat over 60 ms")
		_at(fx, t + 0.8)
		_check(piece.global_position.is_equal_approx(body.global_position) and not p.has("combat_wake_last"), "attached star")
		for part: MeshInstance3D in body.get_meta("baked_body", []):
			var part_mat := part.material_override as ShaderMaterial
			_check(part_mat.get_shader_parameter("flight_plane") == mat.get_shader_parameter("flight_plane"), "star plane")
		_drive_corners(mat, p, fx.now)
		for remaining: float in [0.06263, 0.04593, 0.02933, 0.01263]:
			_at(fx, stop - remaining)
			var power := smoothstep(0.0, 0.08, remaining)
			_check(piece.is_visible_in_tree() and _braid(mat, fx.now).is_equal_approx(full * Vector3(1, power, power)),
				"braid length and glow track cutoff at %f s" % remaining)
	else:
		_check(is_equal_approx(float(mat.get_shader_parameter("stretch_seat")), W.VENT_SEAT), "vent texture starts at the plume origin")
		_at(fx, t + 0.03)
		_kit_seat(body, plume, faction)
		_check(is_equal_approx(float(mat.get_shader_parameter("extent")), body.scale.x * 0.5), "60 ms rise")
		var lengths: Array[float] = []
		for age: float in [0.06, 0.10, 0.14]:
			_at(fx, t + age)
			_kit_seat(body, plume, faction)
			lengths.append(float(mat.get_shader_parameter("aspect")))
			_check(is_equal_approx(float(mat.get_shader_parameter("extent")), body.scale.x)
				and mat.get_shader_parameter("intensity") == 2.0, "steady full drive")
		_check(lengths.max() - lengths.min() > 0.01, "visible length beat")
		for mask in [1, 2, 3]:
			fx.reduce_motion = mask != 2
			fx.reduce_flashing = mask != 1
			_at(fx, t + 0.14 + mask * 0.02)
			_check(is_equal_approx(float(mat.get_shader_parameter("aspect")), 2.1), "steady comfort drive")
		fx.reduce_motion = false
		fx.reduce_flashing = false
		_wake(fx, p, low)
		_at(fx, stop - 0.04)
		_kit_seat(body, plume, faction)
		_check(is_equal_approx(float(mat.get_shader_parameter("extent")), body.scale.x * 0.5), "80 ms fall")
		_drive_corners(mat, p, fx.now)
	var plane: Vector4 = mat.get_shader_parameter("flight_plane")
	var bounds: AABB = body.get_meta("solid_bounds", AABB())
	for i in 8:
		var delta: Vector3 = body.global_transform * bounds.get_endpoint(i) - p.c
		_check(delta.dot(p.axis) < 0.0 and is_equal_approx(plane.w, (p.axis as Vector3).dot(p.c)), "solid and drive plane")
	_check(fx.rng.state == state, "flight RNG")
	_at(fx, stop)
	_nozzle(body, false)
	if star:
		_check((mat.get_shader_parameter("pic_shape") as Vector2).y == 0.0 and mat.get_shader_parameter("opacity") == 0.0, "braid off at cutoff")
	_check(not p.lit and not piece.visible and not plume.visible and body.get_meta("motor", null).get_shader_parameter("throttle") == 0.0
		and p.has("down") == pd and body.visible == pd, "cold at cutoff")
	p.erase("combat_wake_last")
	TRAIL.sample(fx, p, p.c, p.axis, stop)
	W._combat_torp_exhaust(fx, p, p.axis)
	_check(not p.has("combat_wake_last") and W._projectile_exhaust(fx, p, p.axis) == 0, "no late samples")
	# A long frame that skips the entire flight must leave the same random stream and a cold body.
	var skipped := p.duplicate()
	skipped.mesh = body
	fx.rng.state = before_ignite
	W._ignite(fx, skipped, p.eng)
	_check(fx.rng.state == state and not piece.visible and not plume.visible, "skipped ignition RNG and cutoff")
	_nozzle(body, false)
	fx.release()
	fx.free()


func _run() -> void:
	var before := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	for faction: String in ["sunward", "hullbreakers", "meridian", "eclipse", "chorus", "glasswrights"]:
		for low: bool in [false, true]:
			for pd: bool in [false, true]:
				_case(faction, low, pd)
		await process_frame
	FX.clear_static()
	_check(int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)) <= before, "no orphan nodes")
	print("GUIDED_DRIVE_WAKE failures=", failures)
	quit(1 if failures else 0)
