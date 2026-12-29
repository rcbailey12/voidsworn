extends SceneTree
# Refs #5047. Exercise the real shot, both pose paths and the shared trace shader.
const FX := preload("res://fx/fx.gd")
const W := preload("res://fx/fx_weapons.gd")
const WAKE := preload("res://fx/test/laser_wake_travel_check.gd")
const VERTEX := preload("res://tools/ci/vertex_probe.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const AIM := Vector3(48, 0, 0)
var failures := 0

func _init() -> void:
	GUARD.arm(self, "beam_cooling_aperture_check")
	_run.call_deferred()

func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error("Beam: " + label)

func _trace(pool, p: PackedFloat32Array, look: String, tip: Vector3) -> void:
	var probe := WAKE.TraceProbe.new(pool.mi.material_override, {"MODEL_MATRIX": Projection.IDENTITY,
		"VIEW_MATRIX": Projection.IDENTITY, "PROJECTION_MATRIX": Projection.IDENTITY, "CAMERA_POSITION_WORLD": Vector3.BACK,
		"UV": Vector2(p[0], p[1]), "UV2": Vector2(p[2], p[3]), "fx_gain": 1.0, "w2_flow": "w2_flow"})
	for i in 4:
		var j := 4 + i * 4
		probe.env["CUSTOM%d" % i] = Vector4(p[j], p[j + 1], p[j + 2], p[j + 3])
	probe.run({"scene_t": p[7] - 0.001, "VERTEX": Vector3.RIGHT})
	_check(probe.env["vTint"] == Vector4.ZERO, look + " no early trace")
	var end: Vector4 = probe.run({"scene_t": p[7]})["POSITION"]
	_check(Vector3(end.x, end.y, end.z).distance_to(tip) < 0.001 and p[18] == 0.0, look + " full span at cutoff")
	_check((probe.sample(0.5).x == 0.0) == (look in ["doom", "nlance", "pulsar"]), look + " edge profile")
	probe.run({"VERTEX": Vector3(0, 0.2, 0)})
	var peak := probe.sample(0.1).x
	var width: float = probe.env["width"]
	probe.run({"scene_t": p[7] + 0.10})
	var cool := probe.sample(0.1).x
	_check(cool > 0.0 and cool < peak and cool == probe.sample(0.9).x and probe.sample(0.9, true).x < cool,
		look + " whole strip fades together without a head")
	_check((probe.env["width"] < width) == (look == "doom"), look + " only Doom contracts inward")
	probe.run({"scene_t": p[7] + 0.24})
	_check(probe.env["vTint"] == Vector4.ZERO and probe.trouble.is_empty(), look + " gone by 240 ms " + probe.trouble)

class LensProbe extends "res://tools/ci/vertex_probe.gd":
	func _call(name: String, args: Array) -> Variant:
		if name == "pAge": return args[0] # Beam lenses never loop.
		return super(name, args)

func _comfort(fx: FX, p: PackedFloat32Array) -> void:
	for motion: bool in [true, false]:
		fx.reduce_motion = motion
		fx.reduce_flashing = not motion
		var lens := LensProbe.new(fx.pools["dst"].mi.material_override, {"scene_t": p[7] + 0.05,
			"fx_calm": float(fx.reduce_flashing), "UV": Vector2(p[0], p[1]), "UV2": Vector2.ZERO,
			"CUSTOM0": Vector4(0, 0, 0, p[7]), "CUSTOM1": Vector4(1, 0, 0, p[11]), "CUSTOM3": Vector4(p[16], p[17], p[18], p[19])})
		_check(lens.run({}).get("POSITION") == Vector4(2, 2, 2, 1) and lens.trouble.is_empty(), "live comfort hides shimmer " + lens.trouble)
	fx.reduce_flashing = false

func _at(fx: FX, t: float) -> void:
	fx.now = t
	fx.step(0.0)

# Cell 2 is the opening hoop at the -84 ms sample. Count its alpha, not the empty quad padding.
func _hoop_fill(mat: ShaderMaterial) -> float:
	var atlas := mat.get_shader_parameter("atlas") as Texture2D
	var image := Image.new()
	if atlas == null or image.load_png_from_buffer(FileAccess.get_file_as_bytes(atlas.resource_path)) != OK:
		_check(false, "Needle gather atlas")
		return 0.0
	var cell := image.get_size() / 4
	var total := 0.0
	for y in range(0, cell.y, 4):
		for x in range(0, cell.x, 4):
			total += image.get_pixel(2 * cell.x + x, y).a
	return total * 16.0 / (cell.x * cell.y)

# Exercise the actual fragment light envelope. At cam170 the old reversed fade
# could hide the opening ring even when the vertex probe saw a large enough quad.
func _needle_light(mat: ShaderMaterial, shape: Vector2, label: String) -> void:
	var code := mat.shader.code
	var envelope := code.get_slice("smoke *= smoke_rgb;", 1).get_slice("vec3 core =", 0)
	var pulse := code.get_slice("float pulse = ", 1).get_slice(";", 0)
	var light := VERTEX.new(mat, {"v_end_mix": shape})
	light._body = VERTEX._tokens(envelope + "float pulse = " + pulse + ";")
	for age: float in [0.16, 0.33, 0.49, 0.66, 0.83, 0.994]:
		var lit := light.run({"age": age, "elapsed": age * 0.10})
		var gain := float(lit.get("pulse", 0.0)) * float(lit.intensity) * float(lit.opacity)
		_check(light.trouble.is_empty() and gain >= 2.0 and gain < 3.0 and lit.age < 0.70,
			label + " charge light at %s: %s " % [age, gain] + light.trouble)

func _gather(mat: ShaderMaterial, look: String, now: float) -> void:
	# Run the actual weapon card at the proof's 45 degree FOV. Project its long axis at 1080p.
	var lens := Projection.create_perspective(45.0, 16.0 / 9.0, 0.1, 400.0)
	var probe := VERTEX.new(mat, {"MODEL_MATRIX": Projection.IDENTITY, "PROJECTION_MATRIX": lens,
		"scene_t": now, "fx_px": 1.0, "fx_gain": 1.0, "fx_calm": 0.0})
	var needle := look == "needle"
	var fill := _hoop_fill(mat) if needle else 0.0
	for depth: float in ([170.0, 40.0, 26.0] if needle else [170.0, 14.0]):
		var view := Projection(Transform3D(Basis.IDENTITY, Vector3.FORWARD * depth))
		var got := probe.run({"VIEW_MATRIX": view, "VERTEX": Vector3(0, 0.5, 0)})
		if not probe.trouble.is_empty():
			_check(false, look + " gather shader " + probe.trouble)
			return
		var edge: Vector4 = got["POSITION"]
		var pixels := Vector2(edge.x * 1920.0, edge.y * 1080.0).length() / edge.w
		if needle:
			var label := "Needle cam%d" % int(depth)
			var lift := depth - float(got.particle_depth)
			_check(lift >= 0.15 and lift <= 0.28 and is_equal_approx(edge.w, got.particle_depth), label + " clears the lip")
			_needle_light(mat, got.v_end_mix, label)
			var side: Vector4 = probe.run({"VERTEX": Vector3(0.5, 0, 0)})["POSITION"]
			var across := Vector2(side.x * 1920.0, side.y * 1080.0).length() / side.w
			var area := pixels * across * fill
			var minimum := 14.0 if depth == 170.0 else (24.0 if depth == 40.0 else 60.0)
			_check(probe.trouble.is_empty() and area >= minimum and area <= minimum * 2.5,
				label + " opening hoop alpha area %s" % area)
		elif depth == 170.0:
			_check(pixels >= 12.9 and pixels <= 13.2, look + " cam170 tight 9 px floor before tile padding")
		else:
			var native := float(mat.get_shader_parameter("extent")) * 1.45 * lens.y.y * 540.0 / depth
			_check(is_equal_approx(pixels, native), look + " cam14 stays at bore size")

func _miss(fx: FX, look: String, faction: String, life: float, draws: int) -> void:
	var start: float = fx.now
	var expected := RandomNumberGenerator.new()
	expected.state = fx.rng.state
	# Two fewer hit cards, one extra miss flare seed.
	for i in range(draws - 1): expected.randf()
	fx.spr_kinds = {}
	var shots := fx.volley_at(Vector3.LEFT * 16.0, "lance", Vector3.RIGHT * 16.0,
		{"weapon_id": look, "faction": faction, "shots": [false]})
	var pose: Dictionary = fx.dstate["beam_poses"].back()
	var cut := start + float(shots.fires[0]) + life
	_at(fx, cut - 0.02)   # let the final emitter cards start
	_at(fx, cut + 0.001)
	var wake: PackedFloat32Array = fx.pools["laser_wake"].last_packet
	var cooling_end := wake[7] + wake[11]
	_check(is_equal_approx(wake[7], cut) and is_equal_approx(cooling_end, cut + 0.20), look + " miss wake")
	var ends := {}
	for part in pose.particles:
		if part.role not in ["muzzle", "tip"]: continue
		ends[part.role] = true
		var limit := cut if part.role == "tip" else cooling_end
		_check(part.data[7] + part.data[11] <= limit + 0.00001, look + " miss " + part.role)
	var heat := false
	for pic in pose.pictures:
		heat = heat or pic.mi.get_meta("pic_key", "") == "wgas|lw_muzzle_heat"
		_check(pic.end <= cooling_end + 0.00001, look + " miss card retires with wake")
	_check(ends.size() == 2 and heat and fx.spr_kinds.get(18, 0) == 1, look + " only the muzzle cools on a miss")
	_check(fx.rng.state == expected.state and is_equal_approx(shots.done, cut - start + 0.30), look + " miss draws and wait")
	_at(fx, cut + 0.40)

func _look(look: String, faction: String, fire: float, life: float, draws: int, mode := "") -> void:
	var fx := FX.new()
	fx.manual = true
	root.add_child(fx)
	fx.setup({"quality": "low" if mode == "low" else "max", "director": mode == "thin"})
	fx.perf6 = look != "ion"
	var target := FX.SHIP.new()
	target.root = Node3D.new()
	root.add_child(target.root)
	var pool = fx.pools.get("laser_wake")
	if mode == "full":
		for i in pool.cap: fx.laser_wake(Vector3.ZERO, AIM, 3.0, 0.20, Color.WHITE, 1.0)
	if mode == "thin":
		fx.director.note_volley(0.0, "other", "pair")
		fx.director.strain = 1.0
		fx.director.busy = 1.0
	var before: int = pool.emitted if pool != null else 0
	var expected := RandomNumberGenerator.new()
	expected.state = fx.rng.state
	for i in draws: expected.randf()
	var iris := mode == "iris"
	# The I15_11 bore gave a 0.11638 aperture in Block 1C. Also keep the smaller test gun.
	var needle_radius := 0.0619 if mode == "I15_11" else 0.04
	var cut := fire + life
	# Suppress the separate impact recipe to isolate the beam's original RNG budget.
	var times := W._shot(fx, look, "lance", 3, 0, 1, Vector3.ZERO, Vector3.RIGHT, {"p": AIM, "n": Vector3.LEFT, "shield": true},
		0.0, Color.WHITE, {}, null, target, {"pd": true}, 1.0, 1.0, faction, {}, null, false, -INF, Vector3.ZERO, Vector3.INF,
		1.0 if iris else 0.0, needle_radius if look == "needle" else 0.10)
	var pose: Dictionary = fx.dstate["beam_poses"].back()
	_check(times == [fire + 0.03, cut + 0.30, fire, fire + 0.03, cut] and pose.fire_end == cut + 0.15 and pose.end == cut + 0.40, look + " clocks")
	_at(fx, fire * 0.5)
	if mode != "thin":
		var gathers := 0
		for pic in pose.pictures:
			var mat: ShaderMaterial = pic.mi.material_override
			_check(pic.mi.global_position == Vector3.ZERO, look + " centred on the bore")
			var extent: float = mat.get_shader_parameter("extent")
			if look == "needle":
				_check(extent >= 0.64 and extent <= 0.80 if mode == "I15_11" else extent >= 0.50 and extent <= 0.60,
					"Needle world extent %s on %s" % [extent, mode])
			else:
				_check(extent <= 0.20, look + " gather inside the bore")
			if pic.mi.get_meta("pic_key", "") == "wgas|lw_muzzle_gather_lance":
				gathers += 1
				_gather(mat, look, fx.now)
			else:
				_check(mat.get_shader_parameter("min_pixels") == 0.0, look + " no secondary floor")
		_check(pose.pictures.is_empty() if iris else gathers == 1, look + " only the physical Iris owns its charge")
	target.root.rotate_y(0.15)
	_at(fx, fire + life * 0.5)
	_check(pose.contact.p.is_equal_approx(target.to_world(AIM)) and (pool == null or pool.emitted == before), look + " live hold")
	if look == "pulsar":
		var hoops := 0
		for pic in pose.pictures:
			if pic.mi.get_meta("pic_key", "") == "wgas|lw_muzzle_ring": hoops += 1
			_check(not iris or pic.tip_lift >= 0.0, "no generic muzzle card over the Iris")
		_check(hoops == (0 if iris else 3), "open Pulsar hoops")
	if look == "doom":
		var tube: MeshInstance3D = fx.dstate["w2_beams"].back().mi
		var mat := tube.material_override as ShaderMaterial
		_check(tube.visible and tube.mesh != null and is_equal_approx(mat.get_shader_parameter("lifetime"), life)
			and fx.pools["arc"].emitted == 0 and (mode != "thin" or fx.director.thin_at(Vector3.ZERO) > 0.5), "mandatory tube " + mode)
	if look == "lance":
		_comfort(fx, fx.pools["dst"].last_packet)
		fx.hit_pause(cut - 0.01, 2)
		_at(fx, cut - 0.01)
		fx.step(0.02)
		_check(fx.now < cut and pool.emitted == before, "hit pause delays cooling with the shaft")
	target.root.rotate_y(0.2)
	_at(fx, cut)
	var wake := look != "needle" and mode not in ["full", "low"]
	var packet: PackedFloat32Array = pool.last_packet.duplicate() if pool != null else PackedFloat32Array()
	if wake and not packet.is_empty():
		_check(is_equal_approx(packet[7], cut) and packet[11] >= 0.15 and packet[11] <= 0.24, look + " cutoff clock")
		_trace(pool, packet, look, target.to_world(AIM))
	target.root.rotate_y(0.35)
	_at(fx, cut + 0.10)
	var tails: Array = pose.particles.filter(func(part): return part.role == "tip" and part.data[18] == 18.0)
	_check(tails.size() == 1 and Vector3(tails[0].data[4], tails[0].data[5], tails[0].data[6]).is_equal_approx(target.to_world(AIM)), look + " one attached tip")
	_at(fx, cut + 0.24)
	_check((pool == null and not wake) or (pool != null and pool.emitted == before + int(wake) and packet == pool.last_packet), look + " freeze or drop " + mode)
	_check(fx.rng.state == expected.state and fx.pools["null"].emitted == 0, look + " original draws and Gauss slots " + mode)
	_at(fx, cut + 0.40)
	_check(fx.dstate["beam_poses"].is_empty(), look + " original retirement")
	if mode == "" and look != "needle":
		_miss(fx, look, faction, life, draws)
	if look == "nlance":
		var start: float = fx.now
		var shots := fx.volley_at(Vector3.ZERO, "lance", AIM, {"weapon_id": look, "faction": faction, "shots": [false, false, false]})
		for i in 2:
			_at(fx, start + float(shots.fires[i]) + life + 0.00001)
			_check(pool.last_packet[7] + pool.last_packet[11] <= start + float(shots.fires[i + 1]) + 0.00001, "next stroke replaces the spent edge")
	target.root.free()
	fx.release()
	fx.free()

func _run() -> void:
	_look("needle", "glasswrights", 0.10, 0.35, 13)
	_look("needle", "glasswrights", 0.10, 0.35, 13, "I15_11")
	_look("lance", "sunward", 0.25, 0.70, 14)
	_look("lance", "sunward", 0.25, 0.70, 14, "full")
	_look("ion", "meridian", 0.25, 0.70, 14)
	_look("pulsar", "glasswrights", 0.25, 0.45, 16)
	_look("pulsar", "glasswrights", 0.25, 0.45, 6, "iris")
	_look("nlance", "eclipse", 0.29, 0.32, 12)
	for mode in ["", "thin", "low"]:
		_look("doom", "eclipse", 0.35, 0.70, 23 if mode == "low" else 63, mode)
	FX.clear_static()
	print("BEAM_COOLING_APERTURE %d failures" % failures)
	quit(1 if failures else 0)
