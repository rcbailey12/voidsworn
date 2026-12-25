extends SceneTree
# Issue 4591 (Burn 6, audit finding F1): Reduce Flashing softens every event light, not only the sudden ones.
#   1. Reduce Flashing off: a burst (0), a sustained (1) and a charge (2) light draw the curves written out in _normal.
#   2. On: each stays under 0.45 of its peak, still lights the hull, and never jumps between two frames at 60 a second.
#   3. Switched on before a queued light starts, it draws as if it had been on all along. Switched on halfway through a
#      light, the rest is soft. Switched off again, lights 1 and 2 go back to the normal curve.
#   4. A real volley of every weapon: no sustained or charge light keeps its normal peak, the autocannon and scrap gun
#      muzzles among them.
# Parts 1 to 3 run under both light paths (VS_LOSSLESS_PERF6). Numbers are restated here so the check loads on older code.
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


func _stage(calm: bool, perf6 := "") -> FX:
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
	fx.setup({"camera": cam, "quality": "max", "reduce_flashing": calm, "shake": 0.0, "director": false, "seed": 4591})
	OS.unset_environment(PERF6)
	return fx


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
func _trace(row: Array, calm: bool, perf6: String, flips := {}) -> Dictionary:
	var fx := _stage(calm, perf6)
	var shape: int = row[1]
	var life: float = row[2]
	var at: float = fx.now + 3.0 * DT
	fx.light(Vector3.ZERO, at, life, row[3], Color.WHITE, shape)
	var out := {"drawn": PackedFloat64Array(), "normal": PackedFloat64Array(), "age": PackedFloat64Array()}
	var todo := flips.duplicate()
	while fx.now < at + life * 2.0 + 0.4:
		for t: float in todo.keys():
			if fx.now + DT >= at + t:
				fx.reduce_flashing = todo[t]
				todo.erase(t)
		fx.step(DT)
		var lit := 0.0
		for l: OmniLight3D in fx._lpool:
			if l.visible:
				lit += l.light_energy / FX.LIGHT_K
		out["drawn"].append(lit)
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
		if row[1] != 0:   # a burst is rewritten when it softens (issue 504), so it stays soft
			var back := await _trace(row, true, perf6, {half: false})
			_check(_gap(back["drawn"], back["normal"], back["age"], half) < 0.002, "%s: switched off halfway, back on the normal curve" % who)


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
	for perf6 in ["", "0"]:
		await _curves(perf6)
	await _weapons()
	FX.drain_retired()
	FX.clear_static()
	STATIC_CACHES.clear_all()
	print("REDUCE_FLASHING_LIGHTS_BURN6 failures=%d" % failures)
	quit(1 if failures else 0)
