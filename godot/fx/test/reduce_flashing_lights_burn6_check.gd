extends SceneTree
# Issue 4591 (Burn 6, audit finding F1) & Issue 4727 (Burn 6, Slice 6B1): Reduce Flashing softens every event light,
# and switching Reduce Flashing on while a light is already lit never draws that light brighter afterwards.
#   1. Reduce Flashing off: a burst (0), a sustained (1) and a charge (2) light draw the curves written out in _normal.
#   2. On: each stays under 0.45 of its peak, still lights the hull, and never jumps between two frames at 60 a second.
#   3. Switched on before a queued light starts, it draws as if it had been on all along. Switched on halfway through a
#      light, the rest is soft and never rebounds above its pre-switch brightness. Switched off again, lights 1 and 2
#      go back to the normal curve.
#   4. 45-age late-switch sweep across all 4 light shapes (0, 1, 2, and 3, including flash-budget-refused bursts) on
#      both light paths (perf6 on and off): zero rebound at every age, and exact Astra R1 repro points pass.
#   5. Edge cases: birth-on-switch-frame (==) and battle opening calm for all 4 shapes, off/on same-step no-op,
#      paused toggle, multi-toggle on/off/on, event length 13 + hot_light, reset_encounter next battle, Low vs Max
#      parity, shadow/pool ordering.
#   6. A real volley of every weapon: no sustained or charge light keeps its normal peak, the autocannon and scrap gun
#      muzzles among them.
# Run: godot --headless --path godot --script res://fx/test/reduce_flashing_lights_burn6_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

const PERF6 := "VS_LOSSLESS_PERF6"
const DT := 1.0 / 60.0
const SOFT := 0.45          # the share of its peak a light keeps
const MAX_JUMP := 0.2       # the most a soft light may change in one frame, as a share of its soft peak
const POOL_FLOOR := 0.0301  # the pool turns a light off at or below 0.03
# [name, shape, life, peak]
const LIGHTS := [
	["macro cannon muzzle", 0, 0.30, 7.8],
	["autocannon muzzle", 1, 0.28, 5.8],
	["light gun muzzle", 1, 0.16, 5.5],
	["beam on a shield", 1, 0.90, 7.9],
	["short spark", 1, 0.10, 2.5],
	["light gauss charge", 2, 0.25, 2.0],
	["heavy gauss charge", 2, 0.75, 2.0],
]
# [volley kind, weapon id, faction]
const GUNS := [
	["battery", "battery", "sunward"], ["battery", "hbattery", "meridian"], ["battery", "autocannon", "meridian"],
	["battery", "autocannon", "hullbreakers"], ["battery", "turret", "sunward"], ["battery", "turret", "hullbreakers"],
	["battery", "turret", "glasswrights"], ["battery", "laser", "meridian"], ["battery", "turbo", "eclipse"],
	["battery", "hturbo", "glasswrights"], ["battery", "scatter", "hullbreakers"], ["battery", "shard", "glasswrights"],
	["lance", "lance", "sunward"], ["lance", "ion", "meridian"], ["lance", "pulsar", "eclipse"], ["lance", "doom", "eclipse"],
	["lance", "nlance", "glasswrights"], ["torp", "torp", "sunward"], ["torp", "htorp", "hullbreakers"],
	["torp", "startorp", "glasswrights"], ["flak", "flak", "sunward"], ["flak", "flak", "meridian"],
	["flak", "flak", "glasswrights"], ["flak", "spores", "chorus"], ["flak", "gsentry", "eclipse"],
	["bio", "bioplasma", "chorus"], ["bio", "tendril", "chorus"], ["gauss", "gauss", "meridian"],
	["sq", "guns", "sunward"], ["sq", "bombs", "sunward"], ["sq", "sporeb", "chorus"],
]
const FACTIONS := ["sunward", "meridian", "hullbreakers", "glasswrights", "eclipse", "chorus"]

var failures := 0


func _init() -> void:
	GUARD.arm(self, "reduce_flashing_lights_burn6_check", 120.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, message: String) -> void:
	if ok:
		print("ok: " + message)
	else:
		failures += 1
		push_error("FAIL: " + message)


func _stage(calm: bool, perf6 := "", quality := "max", director_on := false) -> FX:
	var world := Node3D.new()
	root.add_child(world)
	var cam := Camera3D.new()
	cam.fov = 45.0
	world.add_child(cam)
	cam.look_at_from_position(Vector3(0, 120, 96), Vector3.ZERO)
	cam.current = true
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	OS.set_environment(PERF6, perf6)
	fx.setup({"camera": cam, "quality": quality, "reduce_flashing": calm, "shake": 0.0, "director": director_on, "seed": 4591})
	OS.unset_environment(PERF6)
	return fx


func _lit(fx: FX) -> float:
	var lit := 0.0
	for l: OmniLight3D in fx._lpool:
		if l.visible:
			lit += l.light_energy / FX.LIGHT_K
	return lit


func _close(fx: FX) -> void:
	fx.release(true)
	fx.get_parent().queue_free()
	await process_frame


# What Reduce Flashing off has always drawn, `a` seconds into a light.
func _normal(shape: int, a: float, life: float, peak: float, now: float) -> float:
	var u := a / life
	if u < 0.0 or u > 1.0:
		return 0.0
	match shape:
		0: return peak * (1.0 - u) * (1.0 - u)
		1: return peak * smoothstep(0.0, 0.08, u) * (1.0 - smoothstep(0.85, 1.0, u)) * (0.88 + 0.12 * sin(now * 50.0))
	return peak * u * u


# One light alone, booked 3 frames ahead and stepped until it is out. `flips` maps a time after its start to the setting
# from there on. Returns the brightness the light nodes held each frame and, beside it, the normal curve.
func _trace(row: Array, calm: bool, perf6: String, flips := {}, quality := "max") -> Dictionary:
	var fx := _stage(calm, perf6, quality)
	var shape: int = row[1]
	var life: float = row[2]
	var at: float = fx.now + 3.0 * DT
	fx.light(Vector3.ZERO, at, life, row[3], Color.WHITE, shape)
	var out := {"drawn": PackedFloat64Array(), "normal": PackedFloat64Array(), "age": PackedFloat64Array(), "flip_on": -1}
	var todo := flips.duplicate()
	while fx.now < at + life * 2.0 + 0.4:
		for t: float in todo.keys():
			if fx.now + DT >= at + t:
				if bool(todo[t]) and not bool(fx.reduce_flashing) and int(out["flip_on"]) < 0:
					out["flip_on"] = out["drawn"].size()
				fx.reduce_flashing = todo[t]
				todo.erase(t)
		fx.step(DT)
		out["drawn"].append(_lit(fx))
		out["normal"].append(_normal(shape, fx.now - at, life, row[3], fx.now))
		out["age"].append(fx.now - at)
	await _close(fx)
	return out


# The largest gap between two brightness lists from `since` seconds into the light.
func _gap(a: PackedFloat64Array, b: PackedFloat64Array, age: PackedFloat64Array, since := -INF) -> float:
	var worst := 0.0
	for i in a.size():
		if age[i] >= since and maxf(a[i], b[i]) > POOL_FLOOR:
			worst = maxf(worst, absf(a[i] - b[i]))
	return worst


# [brightest, largest change from one frame to the next], from `since` seconds into the light.
func _soft(t: Dictionary, since := -INF) -> Array:
	var top := 0.0
	var jump := 0.0
	var drawn: PackedFloat64Array = t["drawn"]
	for i in drawn.size():
		if t["age"][i] < since:
			continue
		top = maxf(top, drawn[i])
		if i > 0 and t["age"][i - 1] >= since:
			jump = maxf(jump, absf(drawn[i] - drawn[i - 1]))
	return [top, jump]


# Largest upward jump across or after the switch boundary (including the pair from last pre-switch frame to first
# post-switch frame, which _soft skips).
func _switch_rebound(t: Dictionary, since: float) -> float:
	var drawn: PackedFloat64Array = t["drawn"]
	var age: PackedFloat64Array = t["age"]
	var first := int(t.get("flip_on", -1))
	if first < 0:
		for i in drawn.size():
			if age[i] >= since:
				first = i
				break
	if first <= 0 or first >= drawn.size():
		return 0.0
	var before: float = drawn[first - 1]
	var worst := 0.0
	for i in range(first, drawn.size()):
		worst = maxf(worst, drawn[i] - before)
		worst = maxf(worst, drawn[i] - drawn[i - 1])
	return worst


func _check_boundary_helper() -> void:
	# Synthetic trace where ONLY the switch boundary pair (index 0 -> 1) rises; all later frames strictly decay.
	# Skipping the switch boundary pair makes this return 0.0 and fail immediately.
	var synth := {
		"drawn": PackedFloat64Array([1.0, 1.5, 1.2, 0.8]),
		"age": PackedFloat64Array([0.10, 0.12, 0.14, 0.16]),
		"flip_on": 1,
	}
	var got := _switch_rebound(synth, 0.12)
	_check(is_equal_approx(got, 0.5), "boundary helper catches switch-pair rebound (got %.4f, want 0.5000)" % got)


func _curves(perf6: String) -> void:
	for row: Array in LIGHTS:
		var who := "%s (shape %d%s)" % [row[0], row[1], ", VS_LOSSLESS_PERF6=0" if perf6 == "0" else ""]
		var soft_peak: float = SOFT * row[3]
		var half: float = 0.5 * row[2]
		var off := await _trace(row, false, perf6)
		_check(_gap(off["drawn"], off["normal"], off["age"]) < 0.002 and _soft(off)[0] > 0.7 * row[3],
			"%s: off draws the normal curve, peak %.2f" % [who, _soft(off)[0]])
		var on := await _trace(row, true, perf6)
		var got := _soft(on)
		_check(got[0] <= soft_peak * 1.001 and got[0] >= soft_peak * 0.8,
			"%s: on peaks at %.2f, at most %.2f" % [who, got[0], soft_peak])
		_check(got[1] <= soft_peak * MAX_JUMP, "%s: on changes by %.3f a frame, at most %.3f" % [who, got[1], soft_peak * MAX_JUMP])
		_check(on["drawn"][-1] == 0.0, "%s: on goes out" % who)
		var queued := await _trace(row, false, perf6, {-DT: true})
		_check(_gap(queued["drawn"], on["drawn"], on["age"]) < 0.002, "%s: switched on while queued, drawn as if always on" % who)
		var mid := await _trace(row, false, perf6, {half: true})
		got = _soft(mid, half)
		_check(got[0] <= soft_peak * 1.001 and got[1] <= soft_peak * MAX_JUMP,
			"%s: switched on halfway, then at most %.2f and %.3f a frame" % [who, got[0], got[1]])
		var reb := _switch_rebound(mid, half)
		_check(reb <= 1e-4, "%s: switched on halfway, never brighter across or after switch (rebound %.4f)" % [who, reb])
		if row[1] != 0:   # a burst is rewritten when it softens (issue 504), so it stays soft
			var back := await _trace(row, true, perf6, {half: false})
			_check(_gap(back["drawn"], back["normal"], back["age"], half) < 0.002, "%s: switched off halfway, back on the normal curve" % who)


# Sweep 45 distinct switch ages across [0.02 * life, 0.98 * life] for all 4 light shapes (0, 1, 2, direct 3, and
# flash-budget-refused shape 3) under both perf6 paths. Asserts every post-switch frame is <= last pre-switch frame
# and monotonically non-increasing.
func _sweep_late_ages() -> void:
	const AGE_COUNT := 45
	# [name, shape, life, peak, refused_budget]
	var rows: Array = []
	for row: Array in LIGHTS:
		rows.append([row[0], row[1], row[2], row[3], false])
	rows.append(["authored soft burst", 3, 0.40, 2.2, false])
	rows.append(["refused flash burst", 3, 0.22, 10.0, true])
	var recorded := {}   # perf6 -> Array[PackedFloat64Array]
	for perf6 in ["", "0"]:
		var fx := _stage(false, perf6)
		var path_label := "VS_LOSSLESS_PERF6=0" if perf6 == "0" else "perf6=on"
		var series: Array = []
		for row: Array in rows:
			var shape: int = row[1]
			var life: float = row[2]
			var peak: float = row[3]
			var refused_budget: bool = bool(row[4])
			var rebound_ages := 0
			var worst_rise := 0.0
			var worst_cap := 0.0
			var all_dark := true
			var refused_ok := true
			for k in AGE_COUNT:
				fx.reduce_flashing = false
				fx._lev.clear()
				fx._flashes = PackedFloat64Array()
				fx.flash_log = PackedFloat64Array()
				fx._refused = PackedFloat64Array()
				fx.step(DT)
				var at: float = fx.now + DT
				var ev: Array
				if refused_budget:
					# Spend the two routine flash slots (> FLASH_WINDOW apart) so the burst is refused into shape 3 (peak 7.2, life 0.40).
					for f_i in FX.FLASH_ROUTINE_CAP:
						fx.flash_ok(at - 0.50 + float(f_i) * 0.20)
					ev = fx.light(Vector3.ZERO, at, life, peak, Color.WHITE, 0)
					if int(ev[5]) != 3 or not is_equal_approx(float(ev[3]), FX.FLASH_LIGHT * 0.9):
						refused_ok = false
				else:
					ev = fx.light(Vector3.ZERO, at, life, peak, Color.WHITE, shape)
				var eff_life: float = float(ev[2])
				var eff_peak: float = float(ev[3])
				var max_allowed: float = eff_peak * 1.001 if shape == 3 else SOFT * eff_peak * 1.001
				var frac := 0.02 + 0.96 * float(k) / float(AGE_COUNT - 1)
				var target: float = at + eff_life * frac
				while target - fx.now > DT + 1e-9:
					fx.step(DT)
				var rem: float = target - fx.now
				if rem > 1e-9:
					fx.step(rem)
				var before := _lit(fx)
				fx.reduce_flashing = true
				var prev := before
				var age_rebounded := false
				var vals := PackedFloat64Array([before])
				var max_steps := int(ceil((eff_life * 2.0 + 0.5) / DT))
				for _s in max_steps:
					fx.step(DT)
					var lit := _lit(fx)
					vals.append(lit)
					var rise := maxf(lit - before, lit - prev)
					if rise > 1e-4:
						age_rebounded = true
						worst_rise = maxf(worst_rise, rise)
					worst_cap = maxf(worst_cap, maxf(0.0, lit - max_allowed))
					prev = lit
					if fx._lev.is_empty() and lit == 0.0:
						break
				if age_rebounded:
					rebound_ages += 1
				if _lit(fx) != 0.0:
					all_dark = false
				series.append(vals)
			_check(refused_ok and rebound_ages == 0 and worst_rise <= 1e-4 and worst_cap <= 1e-4 and all_dark,
				"%s (shape %d, %s): %d-age late switch rebounds=%d/%d (%.1f%%) worst_rise=%.4f cap_excess=%.4f dark=%s" % [
					row[0], shape, path_label, AGE_COUNT, rebound_ages, AGE_COUNT,
					100.0 * float(rebound_ages) / float(AGE_COUNT), worst_rise, worst_cap, str(all_dark)])
		# Exact Astra R1 repro points: Gauss charge at 0.10049 s and refused shape-3 burst (0.30 -> 0.54 s) at 0.0333 s.
		for repro: Array in [["gauss charge @0.10049s", 2, 0.25, 2.0, 0.10049, false],
				["refused burst @0.0333s", 3, 0.30, 10.0, 0.0333, true]]:
			fx.reduce_flashing = false
			fx._lev.clear()
			fx._flashes = PackedFloat64Array()
			fx.flash_log = PackedFloat64Array()
			fx._refused = PackedFloat64Array()
			fx.step(DT)
			var at_r: float = fx.now + DT
			var ev_r: Array
			var repro_shape_ok := true
			if bool(repro[5]):
				for f_i in FX.FLASH_ROUTINE_CAP:
					fx.flash_ok(at_r - 0.50 + float(f_i) * 0.20)
				ev_r = fx.light(Vector3.ZERO, at_r, float(repro[2]), float(repro[3]), Color.WHITE, 0)
				repro_shape_ok = int(ev_r[5]) == 3 and is_equal_approx(float(ev_r[3]), FX.FLASH_LIGHT * 0.9)
			else:
				ev_r = fx.light(Vector3.ZERO, at_r, float(repro[2]), float(repro[3]), Color.WHITE, int(repro[1]))
			var target_r: float = at_r + float(repro[4])
			while target_r - fx.now > DT + 1e-9:
				fx.step(DT)
			if target_r - fx.now > 1e-9:
				fx.step(target_r - fx.now)
			var before_r := _lit(fx)
			fx.reduce_flashing = true
			var prev_r := before_r
			var peak_after := 0.0
			var worst_r := 0.0
			for _s in int(ceil((float(ev_r[2]) * 2.0 + 0.5) / DT)):
				fx.step(DT)
				var lit := _lit(fx)
				peak_after = maxf(peak_after, lit)
				worst_r = maxf(worst_r, maxf(lit - before_r, lit - prev_r))
				prev_r = lit
				if fx._lev.is_empty() and lit == 0.0:
					break
			_check(repro_shape_ok and before_r > 0.1 and worst_r <= 1e-4 and prev_r == 0.0,
				"%s (%s): shape=%d before=%.3f peak_after=%.3f worst_rise=%.4f" % [
					repro[0], path_label, int(ev_r[5]), before_r, peak_after, worst_r])
		recorded[perf6] = series
		await _close(fx)
	var s_on: Array = recorded[""]
	var s_off: Array = recorded["0"]
	var max_diff := 0.0
	var count_ok := s_on.size() == s_off.size()
	if count_ok:
		for i in s_on.size():
			var a: PackedFloat64Array = s_on[i]
			var b: PackedFloat64Array = s_off[i]
			if a.size() != b.size():
				count_ok = false
				break
			for j in a.size():
				max_diff = maxf(max_diff, absf(a[j] - b[j]))
	_check(count_ok and max_diff < 0.0005,
		"perf6 on vs off parity across %d late-switch traces: max_diff=%.6f" % [s_on.size(), max_diff])


func _collect_curve(fx: FX, life: float, at: float) -> PackedFloat64Array:
	var out := PackedFloat64Array()
	var max_steps := int(ceil((life * 2.0 + 0.5) / DT))
	for _i in max_steps:
		fx.step(DT)
		var lit := _lit(fx)
		out.append(lit)
		if fx.now > at + life * 2.0 + 0.35 and lit == 0.0:
			break
	return out


func _edge_cases() -> void:
	# 1. Birth-on-switch-frame (e[1] == _calm_at) and battle opening with Reduce Flashing already on:
	# all 4 shapes (0, 1, 2, 3) must draw their full calm rise curves (strict <, never <=).
	for row: Array in [LIGHTS[0], LIGHTS[1], LIGHTS[5], ["authored soft burst", 3, 0.40, 2.2]]:
		var shape: int = row[1]
		var life: float = row[2]
		var peak: float = row[3]
		var soft_peak: float = peak if shape == 3 else SOFT * peak
		var fx_ref := _stage(true)
		var fx_eq := _stage(false)
		for _i in 3:
			fx_ref.step(DT)
			fx_eq.step(DT)
		var at: float = fx_eq.now
		fx_ref.light(Vector3.ZERO, at, life, peak, Color.WHITE, shape)
		var ev_eq := fx_eq.light(Vector3.ZERO, at, life, peak, Color.WHITE, shape)
		fx_eq.reduce_flashing = true   # _calm_at == at == e[1]
		var c_ref := _collect_curve(fx_ref, life, at)
		var c_eq := _collect_curve(fx_eq, life, at)
		var top := 0.0
		var gap := 0.0
		var jump := 0.0
		for i in mini(c_ref.size(), c_eq.size()):
			top = maxf(top, c_eq[i])
			if maxf(c_ref[i], c_eq[i]) > POOL_FLOOR:
				gap = maxf(gap, absf(c_ref[i] - c_eq[i]))
			if i > 0:
				jump = maxf(jump, absf(c_eq[i] - c_eq[i - 1]))
		var shape_ok := (int(ev_eq[5]) == 3) if shape == 0 else (int(ev_eq[5]) == shape)
		var jump_ok := shape == 3 or jump <= soft_peak * MAX_JUMP
		_check(gap < 0.002 and top >= soft_peak * 0.8 and top <= soft_peak * 1.001 and jump_ok and shape_ok,
			"birth on switch frame (%s, shape %d): full soft curve gap=%.4f peak=%.2f jump=%.3f shape=%d" % [
				row[0], shape, gap, top, jump, int(ev_eq[5])])
		await _close(fx_ref)
		await _close(fx_eq)

		# Battle opening with Reduce Flashing already on (now == 0.0, _calm_at == 0.0, light at t == 0.0).
		var fx_open := _stage(true)
		var ev_open := fx_open.light(Vector3.ZERO, fx_open.now, life, peak, Color.WHITE, shape)
		var c_open := _collect_curve(fx_open, life, 0.0)
		var open_top := 0.0
		var open_jump := 0.0
		for i in c_open.size():
			open_top = maxf(open_top, c_open[i])
			if i > 0:
				open_jump = maxf(open_jump, absf(c_open[i] - c_open[i - 1]))
		var open_jump_ok := shape == 3 or open_jump <= soft_peak * MAX_JUMP
		_check(open_top >= soft_peak * 0.8 and open_top <= soft_peak * 1.001 and open_jump_ok
				and ((int(ev_open[5]) == 3) if shape == 0 else (int(ev_open[5]) == shape)),
			"battle opens calm (%s, shape %d at t=0): full soft curve peak=%.2f jump=%.3f" % [row[0], shape, open_top, open_jump])
		await _close(fx_open)

	# 2. Off then on within the same step (_calm_off_at == now): no-op, leaves _calm_at unchanged for rising shapes 1, 2, 3.
	for row: Array in [LIGHTS[1], LIGHTS[5], ["authored soft burst", 3, 0.40, 2.2]]:
		var shape: int = row[1]
		var life: float = row[2]
		var peak: float = row[3]
		var want_peak: float = peak if shape == 3 else SOFT * peak
		var fx_ctrl := _stage(true)
		var fx_noop := _stage(true)
		var at_noop: float = fx_ctrl.now + 2.0 * DT
		fx_ctrl.light(Vector3.ZERO, at_noop, life, peak, Color.WHITE, shape)
		fx_noop.light(Vector3.ZERO, at_noop, life, peak, Color.WHITE, shape)
		var noop_gap := 0.0
		var noop_top := 0.0
		for step_i in 50:
			if step_i == 4:
				fx_noop.reduce_flashing = false
				fx_noop.reduce_flashing = true   # same step, now unchanged -> _calm_at must not move
			fx_ctrl.step(DT)
			fx_noop.step(DT)
			var a_lit := _lit(fx_ctrl)
			var b_lit := _lit(fx_noop)
			noop_top = maxf(noop_top, b_lit)
			if maxf(a_lit, b_lit) > POOL_FLOOR:
				noop_gap = maxf(noop_gap, absf(a_lit - b_lit))
		_check(noop_gap < 0.002 and noop_top >= want_peak * 0.8,
			"off/on same-step no-op preserves full soft curve (%s, shape %d: gap=%.4f peak=%.2f)" % [row[0], shape, noop_gap, noop_top])
		await _close(fx_ctrl)
		await _close(fx_noop)

	# 3. Paused switch (now stationary): zero brightness jump on toggle, on zero-dt step, and after resume.
	var fx_pause := _stage(false)
	var at_p: float = fx_pause.now + DT
	var e_p0 := fx_pause.light(Vector3.ZERO, at_p, 0.30, 7.8, Color.ORANGE, 0)
	fx_pause.hot_light(e_p0, Color.WHITE, Color.ORANGE, FX.HOT_SPEC, Vector3(2.0, 0.0, 0.0))
	fx_pause.light(Vector3(6, 0, 0), at_p, 0.28, 5.8, Color.WHITE, 1)
	for _i in 4:
		fx_pause.step(DT)
	var t_pause: float = fx_pause.now
	var before_pause := _lit(fx_pause)
	fx_pause.reduce_flashing = true
	var t_after_toggle: float = fx_pause.now
	var after_toggle := _lit(fx_pause)
	var calm_val: Variant = RenderingServer.global_shader_parameter_get(&"fx_calm")
	var calm_ok: bool = calm_val == null or is_equal_approx(float(calm_val), 1.0)
	fx_pause.step(0.0)
	var t_after_zero: float = fx_pause.now
	var after_zero_step := _lit(fx_pause)
	var pause_rise := maxf(after_toggle - before_pause, after_zero_step - before_pause)
	var prev_p := after_zero_step
	for _i in 45:
		fx_pause.step(DT)
		var lit := _lit(fx_pause)
		pause_rise = maxf(pause_rise, maxf(lit - before_pause, lit - prev_p))
		prev_p = lit
	_check(t_after_toggle == t_pause and t_after_zero == t_pause and calm_ok and before_pause > 1.0
			and pause_rise <= 1e-4 and prev_p == 0.0,
		"paused switch (now stationary): before=%.2f toggle=%.2f zero_dt=%.2f max_rise=%.4f fx_calm=%s" % [
			before_pause, after_toggle, after_zero_step, pause_rise, str(calm_val)])
	await _close(fx_pause)

	# 4. Multi-toggle on/off/on across several frames:
	# (a) already-softened shape 3 stays soft; (b) shape 1 and shape 0 never rebound on either ON transition.
	var fx_m3 := _stage(true)
	var e_m3 := fx_m3.light(Vector3.ZERO, fx_m3.now + DT, 0.30, 7.8, Color.WHITE, 0)
	var m3_peak := 0.0
	for i in 45:
		if i == 5:
			fx_m3.reduce_flashing = false
		elif i == 10:
			fx_m3.reduce_flashing = true
		fx_m3.step(DT)
		m3_peak = maxf(m3_peak, _lit(fx_m3))
	_check(int(e_m3[5]) == 3 and m3_peak <= SOFT * 7.8 * 1.001,
		"multi-toggle on/off/on: already softened shape 3 stays soft (shape=%d peak=%.2f)" % [int(e_m3[5]), m3_peak])
	await _close(fx_m3)

	var fx_m1 := _stage(false)
	fx_m1.light(Vector3.ZERO, fx_m1.now + DT, 0.90, 7.9, Color.WHITE, 1)
	for _i in 10:
		fx_m1.step(DT)
	var b1 := _lit(fx_m1)
	fx_m1.reduce_flashing = true
	var m1_rise1 := 0.0
	var p1 := b1
	for _i in 6:
		fx_m1.step(DT)
		var lit := _lit(fx_m1)
		m1_rise1 = maxf(m1_rise1, maxf(lit - b1, lit - p1))
		p1 = lit
	fx_m1.reduce_flashing = false
	var resumed_peak := 0.0
	for _i in 6:
		fx_m1.step(DT)
		resumed_peak = maxf(resumed_peak, _lit(fx_m1))
	var b2 := _lit(fx_m1)
	fx_m1.reduce_flashing = true
	var m1_rise2 := 0.0
	var p2 := b2
	for _i in 60:
		fx_m1.step(DT)
		var lit := _lit(fx_m1)
		m1_rise2 = maxf(m1_rise2, maxf(lit - b2, lit - p2))
		p2 = lit
	_check(m1_rise1 <= 1e-4 and resumed_peak > SOFT * 7.9 * 1.2 and m1_rise2 <= 1e-4 and p2 == 0.0,
		"multi-toggle on/off/on (shape 1): rise1=%.4f resumed=%.2f rise2=%.4f" % [m1_rise1, resumed_peak, m1_rise2])
	await _close(fx_m1)

	var fx_m0 := _stage(false)
	var e_m0 := fx_m0.light(Vector3.ZERO, fx_m0.now + DT, 0.30, 7.8, Color.WHITE, 0)
	for _i in 5:
		fx_m0.step(DT)
	var b0a := _lit(fx_m0)
	fx_m0.reduce_flashing = true
	var m0_rise := 0.0
	var p0 := b0a
	for _i in 3:
		fx_m0.step(DT)
		var lit := _lit(fx_m0)
		m0_rise = maxf(m0_rise, maxf(lit - b0a, lit - p0))
		p0 = lit
	fx_m0.reduce_flashing = false
	for _i in 2:
		fx_m0.step(DT)
	var b0b := _lit(fx_m0)
	fx_m0.reduce_flashing = true
	p0 = b0b
	for _i in 30:
		fx_m0.step(DT)
		var lit := _lit(fx_m0)
		m0_rise = maxf(m0_rise, maxf(lit - b0b, lit - p0))
		p0 = lit
	_check(int(e_m0[5]) == 0 and m0_rise <= 1e-4 and p0 == 0.0,
		"multi-toggle on/off/on (shape 0): stays shape %d, max_rise=%.4f" % [int(e_m0[5]), m0_rise])
	await _close(fx_m0)

	# 5. Event length == 13 + hot_light invariant + _redraw_hot_lights.
	var fx_hot := _stage(false)
	var eh0 := fx_hot.light(Vector3.ZERO, fx_hot.now + DT, 0.30, 7.8, Color.ORANGE, 0)
	var eh1 := fx_hot.light(Vector3(10, 0, 0), fx_hot.now + DT, 0.28, 5.8, Color.WHITE, 1)
	var len13_ok := eh0.size() == 13 and eh1.size() == 13
	fx_hot.hot_light(eh0, Color.WHITE, Color.ORANGE, FX.HOT_SPEC, Vector3(2.0, 0.0, 0.0))
	var len17_ok := eh0.size() == 17
	for _i in 5:
		fx_hot.step(DT)
	var heated_ok := false
	var before_hot := _lit(fx_hot)
	for l: OmniLight3D in fx_hot._lpool:
		if l.visible and l.position.x > 0.01 and l.position.x < 5.0 and l.light_specular > float(eh0[11]) + 0.05:
			heated_ok = true
	fx_hot.reduce_flashing = true
	var redrawn_ok := false
	for l: OmniLight3D in fx_hot._lpool:
		if l.visible and l.position.is_equal_approx(Vector3.ZERO) and is_equal_approx(l.light_specular, float(eh0[11])):
			redrawn_ok = true
	fx_hot.step(DT)
	var after_hot := _lit(fx_hot)
	var spec_capped := true
	for l: OmniLight3D in fx_hot._lpool:
		if l.visible and l.light_specular > FX.LIGHT_SPEC_CALM_CAP + 1e-4:
			spec_capped = false
	_check(len13_ok and len17_ok and eh0.size() == 17 and eh1.size() == 13 and int(eh0[5]) == 0
			and heated_ok and redrawn_ok and spec_capped and after_hot <= before_hot + 1e-4,
		"event len 13 + hot_light: len13=%s len17=%s heated=%s redrawn=%s spec_cap=%s before=%.2f after=%.2f" % [
			str(len13_ok), str(len17_ok), str(heated_ok), str(redrawn_ok), str(spec_capped), before_hot, after_hot])
	await _close(fx_hot)

	# 6. reset_encounter next battle (now += STAGE_CLOCK_SKIP): no stale _calm_at / _calm_off_at leak.
	var fx_rst := _stage(false)
	fx_rst.light(Vector3.ZERO, fx_rst.now + DT, 0.30, 7.8, Color.WHITE, 0)
	for _i in 6:
		fx_rst.step(DT)
	fx_rst.reduce_flashing = true
	fx_rst.step(DT)
	fx_rst.park_encounter()
	fx_rst.reset_encounter()
	var skipped_ok: bool = fx_rst.now >= FX.STAGE_CLOCK_SKIP
	var b2_ok := true
	for row: Array in [LIGHTS[0], LIGHTS[1]]:
		var shape: int = row[1]
		var life: float = row[2]
		var peak: float = row[3]
		var soft_peak: float = SOFT * peak
		fx_rst._lev.clear()
		fx_rst.step(DT)
		var at2: float = fx_rst.now
		var ev2 := fx_rst.light(Vector3.ZERO, at2, life, peak, Color.WHITE, shape)
		var c2 := _collect_curve(fx_rst, life, at2)
		var top2 := 0.0
		var jump2 := 0.0
		for i in c2.size():
			top2 = maxf(top2, c2[i])
			if i > 0:
				jump2 = maxf(jump2, absf(c2[i] - c2[i - 1]))
		if top2 < soft_peak * 0.8 or top2 > soft_peak * 1.001 or jump2 > soft_peak * MAX_JUMP \
				or ((int(ev2[5]) != 3) if shape == 0 else (int(ev2[5]) != 1)):
			b2_ok = false
	_check(skipped_ok and b2_ok, "reset_encounter next battle (now=%.1f): full soft curve for shapes 0 and 1" % fx_rst.now)
	await _close(fx_rst)

	# 7. Low vs Max quality parity on late switches across all 4 shapes (both perf6 paths).
	var q_diff := 0.0
	var q_rebound := 0.0
	for perf6 in ["", "0"]:
		for pair: Array in [[LIGHTS[0], 0.15], [LIGHTS[1], 0.22], [LIGHTS[5], 0.10], [["authored soft burst", 3, 0.40, 2.2], 0.04]]:
			var row: Array = pair[0]
			var at_flip: float = pair[1]
			var hi := await _trace(row, false, perf6, {at_flip: true}, "max")
			var lo := await _trace(row, false, perf6, {at_flip: true}, "low")
			q_rebound = maxf(q_rebound, _switch_rebound(lo, at_flip))
			for i in mini(hi["drawn"].size(), lo["drawn"].size()):
				q_diff = maxf(q_diff, absf(hi["drawn"][i] - lo["drawn"][i]))
	_check(q_diff < 0.0005 and q_rebound <= 1e-4,
		"Low vs Max late-switch parity (shapes 0-3): max_diff=%.6f low_rebound=%.4f" % [q_diff, q_rebound])

	# 8. Shadow slots, _blast_score stability, and pool ordering after late switch.
	var fx_sh := _stage(false, "", "max", true)
	await process_frame
	var at_sh: float = fx_sh.now + DT
	var e_sh := fx_sh.light(Vector3.ZERO, at_sh, 0.30, 10.0, Color.WHITE, 0, 40.0, false, true)
	fx_sh.step(DT)
	fx_sh.step(DT)
	var claimed := bool(e_sh[8]) and bool(e_sh[10]) and fx_sh.shadowed_lights() == 1
	var score_before := fx_sh._blast_score(e_sh)
	var life_before := float(e_sh[2])
	var peak_before := float(e_sh[3])
	var lit_before := _lit(fx_sh)
	fx_sh.reduce_flashing = true
	var sh_rise := 0.0
	var prev_sh := lit_before
	for _i in 30:
		fx_sh.step(DT)
		var lit := _lit(fx_sh)
		sh_rise = maxf(sh_rise, maxf(lit - lit_before, lit - prev_sh))
		prev_sh = lit
	var score_after := fx_sh._blast_score(e_sh)
	_check(claimed and score_before > 0.0 and is_equal_approx(score_after, score_before)
			and is_equal_approx(float(e_sh[2]), life_before) and is_equal_approx(float(e_sh[3]), peak_before)
			and int(e_sh[5]) == 0 and sh_rise <= 1e-4 and fx_sh.shadowed_lights() == 0,
		"blast shadow + _blast_score unchanged by late switch (claimed=%s score=%.1f->%.1f rise=%.4f)" % [
			str(claimed), score_before, score_after, sh_rise])
	await _close(fx_sh)

	for perf6 in ["", "0"]:
		var fx_ord := _stage(false, perf6)
		var at_o: float = fx_ord.now + DT
		fx_ord.light(Vector3(0, 0, 0), at_o, 0.30, 8.0, Color.WHITE, 0)
		fx_ord.light(Vector3(5, 0, 0), at_o, 0.30, 4.0, Color.WHITE, 0)
		for _i in 10:
			fx_ord.step(DT)
		fx_ord.reduce_flashing = true
		fx_ord.step(DT)
		var ord_ok := fx_ord._ev.size() >= 2 and (fx_ord._ev[0][0] as Vector3).is_equal_approx(Vector3.ZERO) \
			and float(fx_ord._ev[0][1]) > float(fx_ord._ev[1][1])
		_check(ord_ok, "pool ordering preserves stronger burst first after late switch (%s)" % (
			"VS_LOSSLESS_PERF6=0" if perf6 == "0" else "perf6=on"))
		await _close(fx_ord)


# Every weapon at a hull and at a shield. Returns every sustained and charge light shown, as [shape, booked peak, brightest].
func _volleys(calm: bool) -> Array:
	var fx := _stage(calm)
	for i in FACTIONS.size():
		for side in 2:
			var body := Node3D.new()
			fx.get_parent().add_child(body)
			body.position = Vector3(-40 + 80 * side, 0, (i - 2.5) * 40.0)
			var mi := MeshInstance3D.new()
			var box := BoxMesh.new()
			box.size = Vector3(16.0, 4.0, 5.0)
			box.subdivide_width = 5
			box.subdivide_depth = 3
			mi.mesh = box
			body.add_child(mi)
			fx.add_ship("%s%d" % [FACTIONS[i], side], body, {"faction": FACTIONS[i], "cls": "Cruiser", "size": 0.9, "meshes": [mi],
				"shielded": false})
	var seen: Array = []   # [event, brightest]
	for gun: Array in GUNS:
		var name := String(gun[2])
		fx.volley(name + "0", gun[0], name + "1", {"weapon_id": gun[1], "shots": [true, true],
			"hits": [{"shield": 0, "hull": 6, "section": "mid"}, {"shield": 6, "hull": 0, "section": "mid"}]})
	for _i in 150:
		fx.step(1.0 / 30.0)
		var n := 0
		for e: Array in fx._lev:
			if fx.now < float(e[1]):
				continue
			var lit: float = fx._ev_rows[n][1]
			n += 1
			if int(e[5]) != 1 and int(e[5]) != 2:
				continue
			var known := false
			for r: Array in seen:
				if is_same(r[0], e):
					r[1] = maxf(r[1], lit)
					known = true
					break
			if not known:
				seen.append([e, lit])
	var out := seen.map(func(r: Array) -> Array: return [int(r[0][5]), float(r[0][3]), float(r[1])])
	await _close(fx)
	return out


func _weapons() -> void:
	var off := await _volleys(false)
	var on := await _volleys(true)
	var kept := on.filter(func(r: Array) -> bool: return r[2] > SOFT * r[1] * 1.001)
	var worst := 0.0
	for r: Array in on:
		worst = maxf(worst, r[2])
	_check(on.size() >= 30 and kept.is_empty(), "every weapon with Reduce Flashing on: %d of %d lights kept a brighter peak, brightest %.2f" % [
		kept.size(), on.size(), worst])
	_check(off.any(func(r: Array) -> bool: return r[2] > 0.9 * r[1]) and off.any(func(r: Array) -> bool: return r[0] == 2),
		"the same volleys with it off light at full strength, charges among them (%d lights)" % off.size())
	for muzzle: Array in [["autocannon", 5.8], ["scrap gun", 6.2]]:
		_check(on.any(func(r: Array) -> bool: return is_equal_approx(r[1], muzzle[1])), "the %s muzzle was among them" % muzzle[0])


func _run() -> void:
	_check_boundary_helper()
	for perf6 in ["", "0"]:
		await _curves(perf6)
	await _sweep_late_ages()
	await _edge_cases()
	await _weapons()
	FX.drain_retired()
	FX.clear_static()
	STATIC_CACHES.clear_all()
	print("REDUCE_FLASHING_LIGHTS_BURN6 failures=%d" % failures)
	quit(1 if failures else 0)
