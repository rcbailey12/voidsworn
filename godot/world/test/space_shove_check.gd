extends SceneTree
# Refs #5029. Exercise the packed field, the real dust-only world and the combat emitters.
const GUARD := preload("res://tools/ci/check_guard.gd")
const WAKE := preload("res://world/nebula_wake.gd")
const WORLD := preload("res://world/world.gd")
const BL := preload("res://world/board_look.gd")
const FX := preload("res://fx/fx.gd")
var failures := 0


class Mover extends Node3D:
	var L := 12.0
	var dead := false


func _init() -> void:
	GUARD.arm(self, "space_shove_check")
	_run.call_deferred()


func _check(ok: bool, why: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL space shove: ", why)


func _run() -> void:
	for quality in ["max", "high", "low"]:
		_ring(quality, 2 if quality == "low" else 4)
	_envelope()
	await _dust(false)
	await _dust(true)
	var off := _combat(false)
	var on := _combat(true)
	_check(on == off, "identical volley durations, effects clock and RNG state with shoves on and off")
	FX.drain_retired()
	FX.clear_static()
	print("SPACE_SHOVE ", "PASS" if failures == 0 else "FAIL", " failures=", failures)
	quit(1 if failures else 0)


func _ring(quality: String, cap: int) -> void:
	var wake := WAKE.new(quality)
	var ships := []
	for i in wake.points:
		var sv := Mover.new()
		root.add_child(sv)
		ships.append(sv)
	wake.update(0.0, ships)
	for sv in ships:
		sv.position.x += 3.0
	wake.update(0.03, ships)
	var before := wake._ring.duplicate(true)
	wake.pulse(Vector3.ONE, Vector3.ONE, 10.0)
	_check(wake._head.size() == wake.points and wake._ring == before, quality + " full ring protects every ship")
	var movers := ships.slice(0, wake.points - cap - 1)
	wake.update(0.03, movers)
	for i in 20:
		wake.pulse(Vector3.RIGHT * i, Vector3.RIGHT * i, 10.0)
	var live := 0
	for e in wake._ring:
		if e.has("born"):
			live += 1
			_check(e.owner == -1 and e.a.x >= 20 - cap, quality + " newest pulses retained under burst load")
	for sv in movers:
		var h: int = wake._head.get(sv.get_instance_id(), -1)
		_check(h >= 0 and wake._ring[h] == before[h], quality + " moving head unchanged")
	_check(live == cap and wake.uniforms().size() == cap * 3 * WAKE.FLOATS, quality + " fixed ring and pulse cap")
	for sv in ships:
		sv.free()


func _envelope() -> void:
	var wake := WAKE.new("max")
	wake.pulse(Vector3.ONE, Vector3.ONE, 15.0)
	for ms in range(101):
		var t := ms / 1000.0
		wake.update(0.0, [], t)
		var u := wake.uniforms()
		# A zero-length axis leaves dot(d, along) zero in field_at. No shortened end caps.
		_check(u[0] == u[3] and u[2] == u[5] and u[8] >= u[6] and u[11] > 0.0, "radial point, full bow gain")
		var strength := 1.0 - smoothstep(0.0, 3.0, u[9])
		_check(u[9] == u[10] and absf(strength - smoothstep(0.0, 0.1, t)) < 0.00001, "smooth rise at %d ms" % ms)
	wake.update(0.0, [], 1.55)
	_check(is_equal_approx(wake.uniforms()[9], 1.5), "half strength halfway through recovery")
	wake.update(0.0, [], 2.99)
	_check(wake.field_rect(wake.uniforms()) != Vector4.ZERO, "still fading at 2.99 s")
	wake.update(0.0, [], 3.0)
	_check(wake.field_rect(wake.uniforms()) == Vector4.ZERO and not wake._pulses, "fully quiet at 3 s")


func _effects(host: Node) -> FX:
	var fx := FX.new()
	host.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "seed": 5029})
	return fx


func _dust(enabled: bool) -> void:
	var host := Node3D.new()
	root.add_child(host)
	var fx := _effects(host)
	var world := WORLD.new()
	host.add_child(world)
	BL.set_look("cine", false)
	var hw := func(q: float, r: float, y := 0.0) -> Vector3: return Vector3(17.32 * q + 8.66 * r, y, 15.0 * r)
	await world.build({"round": 1, "units": [], "map": {}, "terrain": {"0,0": "debris"}},
		{"hex_world": hw, "quality": "low", "seed": 5029, "fx": fx, "nebula_wake": enabled})
	var living = world._living
	var state: int = fx.rng.state
	fx.space_shove(Vector3.ZERO, Vector3.ZERO, 10.0)
	if not enabled:
		_check(living._wake == null and fx.space_shoves.is_empty(), "wake off writes nothing")
		host.free()
		return
	var wake: WAKE = living._wake
	_check(living._wake_mats.is_empty() and living._wake_receivers.size() == 1, "dust alone receives the wake")
	var dust: ShaderMaterial = living.get_node("DebrisDust").material_override
	var code := dust.shader.code
	_check(living._wake_receivers.has(dust) and code.count("texture(wake_tex") == 2
		and code.split("void fragment()")[0].contains("wake_at(origin)"), "two field reads per dust corner")
	fx.now += 0.05
	living._process(0.5)
	_check(fx.space_shoves.is_empty() and is_equal_approx(wake.uniforms()[9], 1.5), "timestamp survives a delayed frame")
	living._process(0.5)
	_check(is_equal_approx(wake.uniforms()[9], 1.5), "no replay or aging during a paused effects clock")
	fx.reduce_motion = true
	fx.space_shove(Vector3.ONE, Vector3.ONE, 10.0)
	_check(fx.space_shoves.is_empty(), "Reduce Motion rejects new pulses")
	living._process(0.0)
	_check(wake.rect == Vector4.ZERO, "Reduce Motion clears live pulses")
	fx.reduce_motion = false
	for i in 10:
		fx.space_shove(Vector3.ONE * i, Vector3.ONE * i, 10.0)
	_check(fx.space_shoves.size() == 2 and fx.rng.state == state, "Low queue capped, no effect dice drawn")
	living._process(0.0)
	fx.space_shove(Vector3.ONE, Vector3.ONE, 10.0)
	fx.reset_encounter()
	_check(fx.space_shoves.is_empty() and not fx.can_shove(), "reset clears queue and registration")
	living._process(0.0)
	_check(not wake._pulses, "reset retires delivered pulses")
	fx.set_shove_limit(2)
	fx.space_shove(Vector3.ONE, Vector3.ONE, 10.0)
	living._process(0.0)
	fx.space_shove(Vector3.ONE, Vector3.ONE, 10.0)
	fx.release(false)
	fx.space_shove(Vector3.ONE, Vector3.ONE, 10.0)
	_check(fx.space_shoves.is_empty() and fx.closed, "release clears queue and rejects writes")
	living._process(0.0)
	_check(not wake._pulses, "release retires delivered pulses")
	host.free()


func _combat(enabled: bool) -> Array:
	var host := Node3D.new()
	root.add_child(host)
	var fx := _effects(host)
	for id in ["A", "T"]:
		var body := Node3D.new()
		host.add_child(body)
		body.position.x = -60.0 if id == "A" else 0.0
		var mi := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(16, 4, 5)
		box.subdivide_width = 11
		box.subdivide_height = 2
		box.subdivide_depth = 3
		box.material = StandardMaterial3D.new()
		mi.mesh = box
		body.add_child(mi)
		fx.add_ship(id, body, {"faction": "sunward", "cls": "Cruiser", "meshes": [mi], "shielded": id == "T",
			"cut_on_arrival": false})
	if enabled: fx.set_shove_limit(4)
	var trace := []
	var target := fx.ship("T")
	for event: String in ["autocannon", "hbattery", "torp", "lance", "ram", "shield", "section", "core"]:
		fx.space_shoves.clear()
		var due: float = fx.now
		match event:
			"shield": fx.shield_break("T", 0)
			"section": fx.section_break("T", "mid")
			"core":
				target.death_core_pending = true
				fx.resolve_death_core(target, true, Vector3.ONE)
			_:
				var kind := "lance" if event == "lance" else ("torp" if event in ["torp", "ram"] else "battery")
				var result := fx.volley("A", kind, "T", {"weapon_id": event, "shots": [true]})
				trace.append([result.fires, result.impacts, result.done])
				due += float(result.impacts[0])
				if event != "ram": _check(fx.space_shoves.is_empty(), event + " waits for contact")
				if event == "lance":
					while fx.now < due + 0.1:
						fx.step(1.0 / 30.0)
					_check(fx.space_shoves.is_empty(), "no early furrow at first contact")
					target.root.position.z += 14.0
					due += float(result.done) - 0.3 - float(result.impacts[0])
				var until: float = due + 0.4
				while fx.now < until:
					fx.step(1.0 / 30.0)
		trace.append([fx.now, fx.rng.state])
		var expected: bool = enabled and event != "autocannon"
		_check(fx.space_shoves.size() == int(expected), event + " emits once only when eligible")
		if not fx.space_shoves.is_empty():
			var p := fx.space_shoves[0]
			_check((p.a != p.b) == (event in ["lance", "ram"]), event + " point or span")
			_check(p.born >= due - 0.00001 and p.born <= due + 0.034, event + " on the first due step")
			if event == "lance":
				_check(absf(p.b.z - 14.0) < 5.0, "beam follows the target to the final span")
	host.free()
	return trace
