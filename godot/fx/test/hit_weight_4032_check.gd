extends SceneTree
# godot --headless --path godot --script res://fx/test/hit_weight_4032_check.gd
# Issue 4032 (Ryan's Dec 15 playtest: hits felt weightless): weapon-specific hit weight.
# 1. The kick lands on frame 1: a frigate takes over 90% of it in its first 60 fps frame; a capital soaks it up slower.
# 2. Kinetic rounds (torp, macro, gauss) shove far harder than beams (lance, ion), which ring the hull instead.
# 3. A frigate staggers visibly; a capital barely leaves its spot.
# 4. A section break plays its blow-out on that hull third, with a 2-frame hit-stop and a camera punch.
# 5. Reduce motion drops the kick, the drift and the camera punch (a faint ring stays).
# 6. The hit reaction draws no effect randomness, and the section break books no flash over the 3-a-second cap.

const FX := preload("res://fx/fx.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
var failures := 0


func _init() -> void:
	GUARD.arm(self, "hit_weight_4032_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	print(("PASS " if ok else "FAIL ") + message)
	if not ok:
		failures += 1


func _fx(calm := false) -> Node:
	var fx = FX.new()
	root.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high"})
	fx.reduce_motion = calm
	return fx


func _ship(fx, weight: int) -> Node3D:
	var target := Node3D.new()
	root.add_child(target)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(12, 2, 3)
	mi.mesh = box
	target.add_child(mi)
	fx.add_ship("hull", target, {"meshes": [mi], "shielded": false, "faction": "hegemony"})
	fx.ships["hull"].weight = weight
	return target


func _done(fx, target: Node3D) -> void:
	fx.remove_ship("hull")
	fx.free()
	target.free()


# [kick left after frame 1 (share), peak angle (rad), peak drift (share of hull length), shudder]
func _react(weight: int, impulse: float, ring := -1.0, calm := false) -> Array:
	var fx = _fx(calm)
	var target := _ship(fx, weight)
	var ship = fx.ships["hull"]
	fx.step(1.0 / 60.0)
	ship.hit_react(fx, impulse, Vector3(4.5, 0.8, 1.5), Vector3(0, 0, -1), "hull", ring)
	var k0: float = ship._kick_v.length()
	var shud: float = ship._shud
	fx.step(1.0 / 60.0)
	var left: float = ship._kick_v.length() / k0 if k0 > 0.0 else 0.0
	var ang := 0.0
	var drift := 0.0
	for i in 120:
		fx.step(1.0 / 60.0)
		ang = maxf(ang, target.rotation.length())
		drift = maxf(drift, target.position.length() / 12.0)
	_done(fx, target)
	return [left, ang, drift, shud]


func _run() -> void:
	var torp: float = WEAP._hit_impulse("torp", 3, false)
	var macro: float = WEAP._hit_impulse("macro", 3, false)
	var gauss: float = WEAP._hit_impulse("gauss", 3, false)
	var lance: float = WEAP._hit_impulse("lance", 3, false)
	var ion: float = WEAP._hit_impulse("ion", 3, false)
	print("INFO impulse at weight 3: torp %.2f macro %.2f gauss %.2f lance %.3f ion %.3f" % [torp, macro, gauss, lance, ion])
	_check(minf(torp, minf(macro, gauss)) >= 15.0 * maxf(lance, ion),
		"kinetic rounds shove at least 15x harder than beams")

	# 1 and 3: frame-1 onset, frigate stagger, capital mass
	var fr: Array = _react(1, torp)
	var cap: Array = _react(4, torp)
	print("INFO torp on a frigate: kick left %.2f, peak %.1f deg, drift %.3f L; on a capital: kick left %.2f, peak %.1f deg, drift %.4f L"
		% [fr[0], rad_to_deg(fr[1]), fr[2], cap[0], rad_to_deg(cap[1]), cap[2]])
	_check(float(fr[0]) < 0.10, "a frigate takes over 90% of the kick on frame 1")
	_check(float(cap[0]) > float(fr[0]) and float(cap[0]) < 0.5, "a capital soaks it up slower, yet over half lands on frame 1")
	_check(float(fr[1]) > 3.0 * float(cap[1]), "a frigate staggers far more than a capital")
	_check(float(cap[2]) < 0.01, "a capital never drifts off its hex (under 1% of its length)")
	_check(rad_to_deg(float(fr[1])) < 25.0, "a frigate's stagger stays under 25 degrees (weighty, not a rubber toy)")

	# 2: a beam rings the hull without shoving it
	var ring: float = WEAP.ENERGY_RING * (0.6 + 0.2 * 3.0)
	var beam: Array = _react(1, lance, ring)
	print("INFO lance on a frigate: peak %.2f deg, shudder %.4f rad (torp shudder %.4f)" % [rad_to_deg(beam[1]), beam[3], fr[3]])
	_check(float(beam[1]) < 0.15 * float(fr[1]), "a lance moves a frigate under 15% of a torpedo's heel")
	_check(float(beam[3]) > 0.25 * float(fr[3]), "a lance still rings the structure (over a quarter of a torpedo's shudder)")

	# 5: reduce motion
	var calm: Array = _react(1, torp, -1.0, true)
	_check(float(calm[2]) == 0.0, "reduce motion: no drift")
	_check(float(calm[1]) < 0.35 * float(fr[1]) and float(calm[3]) <= 0.3 * float(fr[3]) + 1e-6,
		"reduce motion: no kick, only a faint ring (peak %.2f deg)" % rad_to_deg(calm[1]))
	var fxc = _fx(true)
	fxc.punch(0.0, 0.02)
	fxc.step(1.0 / 60.0)
	_check(fxc._punches.is_empty() and fxc.punch_now() == 0.0, "reduce motion: no camera punch")
	fxc.free()

	# 6: the reaction is pure (no effect randomness drawn)
	var fxr = _fx()
	var tr := _ship(fxr, 1)
	var st: int = fxr.rng.state
	fxr.ships["hull"].hit_react(fxr, torp, Vector3(4.5, 0.8, 1.5), Vector3(0, 0, -1))
	_check(fxr.rng.state == st, "the hit reaction draws no effect randomness")
	_done(fxr, tr)

	# 4: section break
	for calm_break in [false, true]:
		var fx = _fx(calm_break)
		var target := _ship(fx, 2)
		var ship = fx.ships["hull"]
		ship.wound_log_on = true
		fx.step(1.0 / 60.0)
		var flashes0: int = fx.flash_log.size()
		fx.section_break("hull", "eng")
		var logged := false
		for e in ship.wound_log:
			if str(e[0]) == "section_break" and int(e[1]) == 0:
				logged = true
				print("INFO section break: authored breach plume drawn %s" % str(int(e[2]) == 1))
		var paused := false
		for p in fx._pauses:
			paused = paused or int(p[1]) == 2
		var tag := " (reduce motion)" if calm_break else ""
		_check(logged, "a broken engine third plays its blow-out" + tag)
		_check(paused, "a section break holds a 2-frame hit-stop" + tag)
		if calm_break:
			_check(ship._kick_v.length() == 0.0 and fx._punches.is_empty(), "reduce motion: the break has no kick or punch")
		else:
			_check(ship._kick_v.length() > 0.0 and not fx._punches.is_empty(), "the break kicks the hull and punches the camera")
		for i in 60:
			fx.step(1.0 / 60.0)
		_check(fx.flash_log.size() - flashes0 <= 3, "the section break books at most 3 flashes in its second")
		_done(fx, target)

	print("hit_weight_4032_check: %s (%d failures)" % ["OK" if failures == 0 else "FAILED", failures])
	quit(1 if failures > 0 else 0)
