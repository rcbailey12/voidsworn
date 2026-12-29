extends SceneTree
# Refs #4975. Probe the live trace shader in isolation, away from the bolt's transit lamp.
const FX := preload("res://fx/fx.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const AIM := Vector3(56, 0, 0)
const TINT := Color(1, 0.5, 0)
var failures := 0


# Run both shader stages. A uniform test texel isolates coverage and colour from texture variation.
class TraceProbe extends "res://tools/ci/vertex_probe.gd":
	var texel := Vector4.ONE
	func _call(name: String, a: Array) -> Variant:
		if name == "cross": return a[0].cross(a[1])
		if name == "texture": return texel
		return super(name, a)
	func _statement(live: bool) -> void:
		if live and _peek() == "discard": env["discarded"] = true
		super(live and not env.get("discarded", false))
	func sample(s: float, calm := false) -> Vector3:
		var vertex := _body
		_body = _funcs["fragment"]["body"]
		var trace: Vector4 = env["vTrace"]
		trace.x = s
		run({"vTrace": trace, "fx_calm": float(calm)})
		_body = vertex
		return Vector3.ZERO if env.erase("discarded") else env["ALBEDO"] * env["ALPHA"]


func _init() -> void:
	GUARD.arm(self, "laser_wake_travel_check")
	_run.call_deferred()


func _check(ok: bool, label: String) -> void:
	if not ok:
		failures += 1
		push_error("laser wake: " + label)


func _travel(pool, bolt: PackedFloat32Array) -> void:
	var p: PackedFloat32Array = pool.last_packet
	var mat: ShaderMaterial = pool.mi.material_override
	_check(mat.get_shader_parameter("w2_flow") != null, "authored flow bound")
	var probe := TraceProbe.new(mat, {"MODEL_MATRIX": Projection.IDENTITY, "VIEW_MATRIX": Projection.IDENTITY,
		"PROJECTION_MATRIX": Projection.IDENTITY, "CAMERA_POSITION_WORLD": Vector3.BACK, "fx_gain": 1.0,
		"UV": Vector2(p[0], p[1]), "UV2": Vector2(p[2], p[3]), "w2_flow": "w2_flow"})
	for i in 4:
		var j := 4 + i * 4
		probe.env["CUSTOM%d" % i] = Vector4(p[j], p[j + 1], p[j + 2], p[j + 3])
	_check(p[7] == bolt[7] and p[18] == bolt[11] and p[1] >= 0.09 and p[1] <= 0.12
		and is_equal_approx(p[11], p[18] + p[1]), "same launch and flight, then 90 to 120 ms of cooling")
	for i in 19:
		var age := (i + 0.5) * p[11] / 19.0
		probe.run({"scene_t": p[7] + age, "VERTEX": Vector3.RIGHT})
		for j in 17:
			var s := (j + 0.25) / 17.0
			var lag := age - s * p[18]
			var energy := probe.sample(s).x
			_check((energy > 0.0) == (lag >= 0.0 and lag < p[1]) and probe.sample(s, true).x <= energy,
				"local cooling and calm ceiling at %s s and path fraction %s" % [age, s])
	for fraction: float in [0.25, 0.5, 0.9, 1.0]:
		var age := fraction * bolt[11]
		var tip: float = probe.run({"scene_t": p[7] + age, "VERTEX": Vector3.RIGHT})["POSITION"].x
		var start: float = probe.run({"VERTEX": Vector3.ZERO})["POSITION"].x
		_check(start == 0.0 and is_equal_approx(tip, bolt[8] * age) and probe.sample(fraction + 0.001) == Vector3.ZERO
			and probe.sample(fraction - 0.01).x > 0.0 and probe.sample(-0.001) == Vector3.ZERO, "clip at %s" % fraction)
	_check(-bolt[0] == 0.25 and FX.SH.STREAK.contains("scene_t >= -a4.x"), "bolt stops at contact")
	var hot := probe.sample(0.90)
	var calm := probe.sample(0.90, true)
	_check(hot.x > calm.x and calm.x > 0.0 and hot.z == 0.0 and is_equal_approx(hot.y * 2, hot.x)
		and probe.sample(0.25) == Vector3.ZERO, "only the spent shot colour remains, softer under Reduce Flashing")
	probe.texel = Vector4.ZERO
	_check(probe.sample(0.9) == Vector3.ZERO, "no light without the painted mask")
	probe.texel = Vector4.ONE
	probe.run({"scene_t": p[7] + p[18] + 0.04})
	var cool := probe.sample(0.9)
	_check(cool.x > 0.0 and cool.x < hot.x and probe.sample(0.65) == Vector3.ZERO, "local fade after contact")
	probe.run({"scene_t": p[7] + p[11] + 0.001})
	_check(probe.env["vTint"] == Vector4.ZERO and probe.trouble.is_empty(), "expired trace hidden " + probe.trouble)


func _shot(fx: FX, ship) -> Array:
	return WEAP._shot(fx, "las", "battery", 1, 0, 1, Vector3.ZERO, Vector3.UP, {"p": AIM, "n": Vector3.LEFT},
		fx.now, TINT, {}, null, ship, {"pd": true}, 1.0, 1.0)


func _wake(fx: FX, to := AIM) -> void:
	var expected := RandomNumberGenerator.new()
	expected.state = fx.rng.state
	if fx.quality != "low": expected.randf()
	fx.laser_wake(Vector3.ZERO, to, fx.now + 1.0, 0.2, TINT, 1.0)
	_check(fx.rng.state == expected.state, "retired ribbon RNG parity on " + fx.quality)


func _exercise(fx: FX, slots: int) -> void:
	var pool = fx.pools.get("laser_wake")
	var gauss = fx.pools["null"]
	fx.null_trace(Vector3.ZERO, AIM, 0.0, 0.2, Color.BLUE, 1.0)
	var original: PackedFloat32Array = gauss.last_packet.duplicate()
	if slots == 0:
		_wake(fx)
		_check(pool == null and _shot(fx, null)[3] == 0.25, "Low keeps the bolt with no optional pool")
		return
	_wake(fx, Vector3.RIGHT * 0.00001)
	_check(pool.cap == slots and pool.emitted == 0, "prewarmed capacity and near-zero skip")
	var target := FX.SHIP.new()
	target.root = Node3D.new()
	root.add_child(target.root)
	var times := _shot(fx, target)
	_check(times == [0.25, 0.55, 0.05, 0.25, 0.0] and fx.pools["rib"].emitted == 0, "original clock and no ribbon")
	_travel(pool, fx.pools["stk"].last_packet)
	var track: Dictionary = fx.dstate["round_tracks"][0]
	var part: Dictionary = track["wake"]
	var p: PackedFloat32Array = part["data"]
	for i in range(1, slots): _wake(fx)
	_wake(fx)
	_check(pool.emitted == slots and pool.head == 0 and gauss.cap == 192 and gauss.head == 1
		and gauss.last_packet == original, "a full wake ring drops even a future launch and leaves Gauss alone")
	fx.reduce_motion = true
	fx.reduce_flashing = true
	fx.now = 0.15
	target.root.position = Vector3(0, 42, 0)
	WEAP._update_round_tracks(fx)
	_check(is_equal_approx(p[16], 70.0) and is_equal_approx(p[9], 0.6) and p[11] == pool.last_packet[11],
		"trace steers length and axis without retiming in calm modes")
	target.gone = slots == 12
	target.root.position = Vector3(14, 0, 0)
	fx.now = 0.2 if target.gone else times[3]
	WEAP._update_round_tracks(fx)
	target.gone = false
	target.root.position = Vector3.ZERO
	fx.now += 0.01
	WEAP._update_round_tracks(fx)
	_check(fx.dstate["round_tracks"].is_empty() and is_equal_approx(p[16], 70.0)
		and is_equal_approx(p[9], 0.6 if slots == 12 else 0.0), "freeze on loss or contact")
	fx.now = 0.36
	_wake(fx)
	pool.steer(part, Vector3.ZERO, Vector3.DOWN, 2.0)
	_check(pool.emitted == slots + 1 and is_equal_approx(p[16], 70.0), "expired slot reuses safely")
	target.root.free()


func _run() -> void:
	for row in [["max", 24], ["high", 12], ["low", 0]]:
		var fx := FX.new()
		fx.manual = true
		root.add_child(fx)
		fx.setup({"quality": row[0], "director": false})
		_exercise(fx, row[1])
		fx.release()
		fx.free()
	FX.clear_static()
	print("LASER_WAKE_TRAVEL %d failures" % failures)
	quit(1 if failures else 0)
