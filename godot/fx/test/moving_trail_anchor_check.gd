extends SceneTree
# Issue 2042 item 2: moving engine trail nozzle anchoring and taper check (headless).
# Verifies that fx_ship._update_trails anchors samples and live shader head_world directly to the
# nozzle (zero detached stern offset), tapers width from nozzle root to slender tip, encodes strip
# progress from the fixed strip index, detaches cleanly when the drive cuts cold, and
# gates ship taper/tail fade behind use_strip_taper while keeping style 3's orange sparkle.
# Issue 4391 (Playtest 8 note 020): a stopped ship's wake goes out from its far end first, within 0.5 s of the ship counting as
# stopped and within 0.6 s of the last motion after a flown brake. A hull at rest never draws a new streak back to it, and a
# hull that pivots away from it drains it faster.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SH := preload("res://fx/fx_shaders.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const DT := 1.0 / 60.0

var failures := 0
var checks := 0
var seen := {}   # faction -> seconds: stopped, from the last motion, after a brake, after a pivot


func _init() -> void:
	GUARD.arm(self, "moving_trail_anchor_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)


func _run() -> void:
	_check(SH.TRAIL.contains("uniform float anchor_head") and SH.TRAIL.contains("uniform vec3 head_world"),
		"SH.TRAIL exposes live nozzle anchoring uniforms")
	_check(SH.TRAIL.contains("if (use_strip_taper > 0.5)") and SH.TRAIL.contains("float taper = mix(1.0,") and SH.TRAIL.contains("tail_end"),
		"SH.TRAIL gates ship taper and tail fade behind use_strip_taper > 0.5")
	_check(SH.TRAIL.contains("vec3(1.0, 0.5, 0.15) * spow(vnoise(vec2(s * 60.0 - scene_t, seed * 3.0)), 12.0) * 2.0"),
		"SH.TRAIL keeps style 3 orange sparkle from main")

	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0})

	var body := Node3D.new()
	world.add_child(body)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(16.0, 3.0, 6.0)
	mi.mesh = box
	body.add_child(mi)
	fx.add_ship("cruiser", body, {"meshes": [mi], "shielded": false, "faction": "meridian"})
	var ship = fx.ships["cruiser"]
	ship._eng_cur = 1.6
	ship.engine_level = 1.6
	var strip: Mesh = (ship._trails[0]["mi"] as MeshInstance3D).mesh

	# Step forward so samples are recorded along the path.
	for i in 10:
		body.position.x += 1.2
		fx.now += 0.06
		ship._update_trails(fx, true)

	_check(not ship._trails.is_empty(), "ship built nozzle trails")
	for tr in ship._trails:
		var hist: Array = tr["hist"]
		_check(hist.size() >= 4, "moving ship accumulated trail history")
		var nozzle_w: Vector3 = ship.xf() * (tr["p"] as Vector3)
		_check((hist[0][0] as Vector3).distance_to(nozzle_w) < 0.001,
			"newest trail sample sits right on the nozzle exit (no detached stern gap)")
		var mat := (tr["mi"] as MeshInstance3D).material_override as ShaderMaterial
		_check(is_equal_approx(float(mat.get_shader_parameter("anchor_head")), 1.0),
			"active burn anchors shader head to live nozzle")
		_check((mat.get_shader_parameter("head_world") as Vector3).distance_to(nozzle_w) < 0.001,
			"shader head_world matches live nozzle position")
		_check((tr["mi"] as MeshInstance3D).mesh == strip and strip.get_surface_count() == 1,
			"every nozzle keeps the same strip as samples change")
		var widths: Vector3 = mat.get_shader_parameter("widths")
		var w0 := widths.x
		var w1 := widths.y
		_check(w0 > w1 and w1 > 0.0, "trail tapers from nozzle width (%.3f) to narrower tail (%.3f)" % [w0, w1])
		var pts: PackedVector4Array = mat.get_shader_parameter("pts")
		var levels: PackedFloat32Array = mat.get_shader_parameter("levels")
		_check(int(mat.get_shader_parameter("count")) == hist.size() and Vector3(pts[0].x, pts[0].y, pts[0].z).is_equal_approx(nozzle_w)
			and is_equal_approx(pts[0].w, float(hist[0][1])) and is_equal_approx(levels[0], 0.34 * 1.5),
			"the strip reads the recorded world position, birth time and drive level")
		_check(mat.shader.code.contains("float along = float(k) / float(n - 1);"),
			"strip progress goes from 0 at the nozzle to 1 at the tail")

	# Move a tiny distance between sample ticks: shader head_world tracks live nozzle even without pushing a new sample.
	body.position.x += 0.4
	fx.now += 0.01
	ship._update_trails(fx, true)
	var tr0: Dictionary = ship._trails[0]
	var nozzle_live: Vector3 = ship.xf() * (tr0["p"] as Vector3)
	var mat0 := (tr0["mi"] as MeshInstance3D).material_override as ShaderMaterial
	_check((mat0.get_shader_parameter("head_world") as Vector3).distance_to(nozzle_live) < 0.001
		and is_equal_approx(float(mat0.get_shader_parameter("anchor_head")), 1.0),
		"between samples head_world stays locked onto the moving nozzle")

	# Cut drive cold (braking): head detaches cleanly so old exhaust stays in space and feathers out.
	ship._moving = 0.4
	ship.engine_level = 0.0
	fx.now += 0.05
	ship._update_trails(fx, true)
	_check(is_equal_approx(float(mat0.get_shader_parameter("anchor_head")), 0.0),
		"cold braking releases head anchor so old exhaust is not dragged with the hull")

	fx.remove_ship("cruiser")
	_released_levels()
	for faction in ["meridian", "sunward", "eclipse"]:
		_stopped_wake(world, fx, faction)
	_kept_wakes(world, fx)
	fx.queue_free()
	await process_frame
	world.queue_free()
	await process_frame
	FX.clear_static()
	print("  wake times %s" % str(seen))
	print("MOVING_TRAIL_ANCHOR_CHECK %s: %d checks, %d failures" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(1 if failures > 0 else 0)


# ---------------------------------------------------------------- issue 4391: the wake of a ship that stops

func _levels(tr: Dictionary) -> PackedFloat32Array:
	var mat := (tr["mi"] as MeshInstance3D).material_override as ShaderMaterial
	return (mat.get_shader_parameter("levels") as PackedFloat32Array).slice(0, int(mat.get_shader_parameter("count")))


func _raw(hist: Array) -> PackedFloat32Array:
	return PackedFloat32Array(hist.map(func(s: Array) -> float: return 0.34 * clampf(float(s[2]), 0.0, 1.5)))


func _falls(levels: PackedFloat32Array) -> bool:
	for i in range(1, levels.size()):
		if levels[i] > levels[i - 1]:
			return false
	return levels.size() >= 2 and levels[-1] < levels[0]


# The upload on its own, fed a wake whose drive surged: brighter exhaust sits behind dimmer.
func _released_levels() -> void:
	var mat := ShaderMaterial.new()
	var hist: Array = []
	for power in [0.8, 1.4, 0.3, 1.5, 0.9]:
		hist.append([Vector3(-hist.size(), 0, 0), 1.0 - 0.1 * hist.size(), power])
	var tr := {"mi": MeshInstance3D.new()}
	(tr["mi"] as MeshInstance3D).material_override = mat
	SHIP._trail_upload(mat, hist)
	_check(_levels(tr) == _raw(hist), "a wake being laid shows every sample at the drive level it was laid with")
	SHIP._trail_upload(mat, hist, null, false)
	var out := _levels(tr)
	_check(_falls(out) and out[0] == _raw(hist)[0], "a released wake keeps its newest level and never brightens toward its far end %s" % str(out))
	SHIP._trail_upload(mat, hist.slice(0, 1), null, false)
	_check(_levels(tr) == _raw(hist.slice(0, 1)), "one lone sample is left as it was")
	(tr["mi"] as MeshInstance3D).free()


# A ship on a straight burn, stepped the way the battle steps it.
func _burner(world: Node3D, fx: FX, id: String, faction: String) -> Dictionary:
	var body := Node3D.new()
	world.add_child(body)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(16.0, 3.0, 6.0)
	mi.mesh = box
	body.add_child(mi)
	fx.add_ship(id, body, {"meshes": [mi], "shielded": false, "faction": faction})
	fx.set_engine(id, 1.6)
	for i in 100:
		body.position.x += 0.3
		fx.step(DT)
	return {"id": id, "body": body, "ship": fx.ships[id]}


func _done(fx: FX, rec: Dictionary) -> void:
	fx.remove_ship(rec["id"])
	(rec["body"] as Node3D).free()


func _lit(ship) -> bool:
	return ship._trails.any(func(tr: Dictionary) -> bool: return (tr["mi"] as MeshInstance3D).visible)


# Steps a hull from its last motion until its wake is gone, turning it on the spot by `turn` on the way. `rest` is the time
# from when the ship counts as stopped (_moving holds for 0.4 s after the last motion), `all` from the last motion itself.
func _drain(fx: FX, rec: Dictionary, turn := 0.0) -> Dictionary:
	var ship = rec["ship"]
	var body: Node3D = rec["body"]
	var out := {"all": 0.0, "rest": 0.0, "falls": true, "shrinks": true, "free": true, "still": true}
	var heads: Array = []
	while _lit(ship) and out["all"] < 4.0:
		if ship._moving <= 0.0:
			out["rest"] += DT
		fx.step(DT)
		out["all"] += DT
		if out["all"] < 0.1:   # 0.06 s without motion counts as rest
			continue
		body.rotation.y = move_toward(body.rotation.y, turn, 0.1)
		if heads.is_empty():
			heads = ship._trails.map(func(tr: Dictionary) -> Array: return [tr["hist"][0], tr["hist"].size()])
		for ti in ship._trails.size():
			var tr: Dictionary = ship._trails[ti]
			if not (tr["mi"] as MeshInstance3D).visible:
				continue
			# the newest exhaust is the last to go, right where it was laid
			out["still"] = out["still"] and tr["hist"][0] == heads[ti][0]
			out["shrinks"] = out["shrinks"] and tr["hist"].size() <= heads[ti][1]
			heads[ti][1] = tr["hist"].size()
			out["falls"] = out["falls"] and _falls(_levels(tr))
			out["free"] = out["free"] and is_zero_approx(float(((tr["mi"] as MeshInstance3D).material_override as ShaderMaterial).get_shader_parameter("anchor_head")))
	return out


func _stopped_wake(world: Node3D, fx: FX, faction: String) -> void:
	# at rest after a plain stop: the battle leaves the drive idling at 0.35
	var rec := _burner(world, fx, faction + "_stop", faction)
	_check(_lit(rec["ship"]) and rec["ship"]._trails[0]["hist"].size() > 20, faction + " fixture lays a long wake")
	fx.set_engine(rec["id"], 0.35)
	var plain := _drain(fx, rec)
	_check(plain["rest"] <= 0.5 and plain["rest"] >= 0.1, "%s: a stopped ship clears its wake within 0.5 s, and fades it (%.2f s, %.2f s from the last motion)" % [faction, plain["rest"], plain["all"]])
	_check(plain["falls"] and plain["shrinks"], faction + ": the wake goes out from its far end, never brighter behind")
	_check(plain["still"] and plain["free"], faction + ": the hull at rest neither lays fresh exhaust nor grabs the old wake again")
	# and once it is gone the trail clock runs at the normal rate, with at most the one hidden anchor sample
	for i in 30:
		fx.step(DT)
	var extra: float = rec["ship"]._trail_extra
	for i in 120:
		fx.step(DT)
	_check(rec["ship"]._trail_extra - extra < 0.2 and not _lit(rec["ship"]), "%s: a parked ship with no wake stops ageing it (%.2f)" % [faction, rec["ship"]._trail_extra - extra])
	_done(fx, rec)

	# the flown stop: drive cold while the retros brake for 0.4 s, then at rest. Timed from the last motion.
	rec = _burner(world, fx, faction + "_brake", faction)
	fx.set_engine(rec["id"], 0.06)
	for i in 24:
		(rec["body"] as Node3D).position.x += 0.3 * (1.0 - float(i) / 24.0)
		fx.step(DT)
	_check(_falls(_levels(rec["ship"]._trails[0])), faction + ": braking already fades the wake from its far end")
	fx.set_engine(rec["id"], 0.35)
	var braked := _drain(fx, rec)
	_check(braked["all"] <= 0.6 and braked["falls"] and braked["still"] and braked["free"],
		"%s: after a flown brake the wake is gone 0.6 s from the last motion (%.2f s)" % [faction, braked["all"]])
	_done(fx, rec)

	# a hull that turns on the spot after the stop leaves no streak off its axis
	var times: Array[float] = []
	for turn: float in [0.0, 0.2, 1.05, -1.05]:
		rec = _burner(world, fx, "%s_turn_%.2f" % [faction, turn], faction)
		fx.set_engine(rec["id"], 0.35)
		times.append(_drain(fx, rec, turn)["rest"])
		_done(fx, rec)
	seen[faction] = [plain["rest"], plain["all"], braked["all"], times[2]].map(func(v: float) -> float: return snappedf(v, 0.01))
	_check(absf(times[1] - times[0]) < 0.001 and times[2] < times[0] * 0.7 and absf(times[3] - times[2]) < 0.001,
		"%s: a pivot past 0.30 rad drains the wake faster, a small correction does not %s" % [faction, str(times)])


# What must not change: a dying ship's exhaust, and the old ribbon of a nozzle shot out under way.
func _kept_wakes(world: Node3D, fx: FX) -> void:
	var rec := _burner(world, fx, "dying", "meridian")
	var ship = rec["ship"]
	var tr: Dictionary = ship._trails[0]
	ship.dead = true
	var extra: float = ship._trail_extra
	for i in 60:
		fx.step(DT)
	_check(ship._trail_extra == extra and _lit(ship) and _levels(tr) == _raw(tr["hist"]), "a dead ship's exhaust drains at its own pace and strength")
	_done(fx, rec)

	rec = _burner(world, fx, "holed", "meridian")
	ship = rec["ship"]
	tr = ship._trails[0]
	ship.dead_nozzles = [0]
	for i in 12:
		(rec["body"] as Node3D).position.x += 0.3
		fx.step(DT)
	var levels := _levels(tr)
	_check(levels == _raw(tr["hist"]) and levels[0] == 0.0 and levels[-1] > 0.3, "a nozzle shot out under way keeps its old ribbon and lays dark samples")
	_done(fx, rec)
