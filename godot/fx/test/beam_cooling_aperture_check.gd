extends SceneTree
# Refs #5047. Exercise the real shot, both pose paths and the shared trace shader.
const FX := preload("res://fx/fx.gd")
const W := preload("res://fx/fx_weapons.gd")
const WAKE := preload("res://fx/test/laser_wake_travel_check.gd")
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
	var cut := fire + life
	# Suppress the separate impact recipe to isolate the beam's original RNG budget.
	var times := W._shot(fx, look, "lance", 3, 0, 1, Vector3.ZERO, Vector3.RIGHT, {"p": AIM, "n": Vector3.LEFT, "shield": true},
		0.0, Color.WHITE, {}, null, target, {"pd": true}, 1.0, 1.0, faction, {}, null, false, -INF, Vector3.ZERO, Vector3.INF, 1.0 if iris else 0.0, 0.10)
	var pose: Dictionary = fx.dstate["beam_poses"].back()
	_check(times == [fire + 0.03, cut + 0.30, fire, fire + 0.03, cut] and pose.fire_end == cut + 0.15 and pose.end == cut + 0.40, look + " clocks")
	_at(fx, fire * 0.5)
	if mode != "thin":
		_check(pose.pictures.is_empty() == iris, look + " only the physical Iris owns its charge")
		for pic in pose.pictures:
			var mat: ShaderMaterial = pic.mi.material_override
			_check(pic.mi.global_position == Vector3.ZERO and mat.get_shader_parameter("extent") <= 0.20
				and mat.get_shader_parameter("min_pixels") == 0.0, look + " gather inside the bore")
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
