extends SceneTree
# Issue 2042 item 2: moving engine trail nozzle anchoring and taper check (headless).
# Verifies that fx_ship._update_trails anchors samples and live shader head_world directly to the
# nozzle (zero detached stern offset), tapers width from nozzle root to slender tip, encodes strip
# progress from the fixed strip index, detaches cleanly when the drive cuts cold, and
# gates ship taper/tail fade behind use_strip_taper while keeping style 3's orange sparkle.
# Issue 4391 (Playtest 8 note 020): a stopped ship's wake goes out from its far end first and is gone within 0.6 s of the last
# motion, at 60 and 120 frames a second. From the first frame at rest the hull never takes hold of it again or draws a streak
# to it, and a hull that pivots away from it drains it faster.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SH := preload("res://fx/fx_shaders.gd")
const SHIP := preload("res://fx/fx_ship.gd")
# How a ship comes to rest: seconds of braking with the drive cold, the engine level the battle leaves it at (0.35, or 1.0 in
# Brisk movement), and how far it turns on the spot straight after its last motion.
const STOPS := {
	"hard stop": [0.0, 0.35, 0.0],
	"flown brake": [0.4, 0.35, 0.0],
	"short brake": [0.25, 0.35, 0.0],
	"Brisk hard stop": [0.0, 1.0, 0.0],
	"Brisk stop": [0.4, 1.0, 0.0],
	"small correction": [0.0, 0.35, 0.2],
	"pivot": [0.0, 0.35, 1.05],
	"pivot to port": [0.0, 0.35, -1.05],
	"short brake and pivot": [0.25, 0.35, 1.05],
	"Brisk stop and pivot": [0.4, 1.0, 1.05],
}

var failures := 0
var checks := 0
var seen := {}   # the way it stopped -> [shortest, longest] seconds from the last motion to an empty wake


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
		for hz in [60, 120]:
			_stopped_wake(world, fx, faction, hz)
	_kept_wakes(world, fx)
	fx.queue_free()
	await process_frame
	world.queue_free()
	await process_frame
	FX.clear_static()
	for how in seen:
		print("  %s: wake gone %.3f to %.3f s after the last motion" % [how, seen[how][0], seen[how][1]])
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
	# A steady burn: the fade depends on how far back a sample is, never on how many samples the wake holds.
	for count in [3, 34, 52, SHIP.TRAIL_PTS]:
		var steady: Array = []
		for i in count:
			steady.append([Vector3(-i, 0, 0), 1.0 - 0.02 * i, 1.5])
		SHIP._trail_upload(mat, steady, null, false)
		var lv := _levels(tr)
		var off := 0.0
		for i in count:
			var back := float(i) / float(count - 1)
			off = maxf(off, absf(lv[i] / 0.51 - (1.0 - 0.65 * back * back)))
		_check(off < 1e-5 and _falls(lv), "a released wake of %d samples dims smoothly to its far end (middle %.2f, end %.2f)" % [count, lv[count / 2] / 0.51, lv[-1] / 0.51])
	(tr["mi"] as MeshInstance3D).free()


# A ship on a straight burn, stepped the way the battle steps it. It then brakes to rest with the drive cold for `brake` s.
func _burner(world: Node3D, fx: FX, id: String, faction: String, hz := 60, brake := 0.0) -> Dictionary:
	var body := Node3D.new()
	world.add_child(body)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(16.0, 3.0, 6.0)
	mi.mesh = box
	body.add_child(mi)
	fx.add_ship(id, body, {"meshes": [mi], "shielded": false, "faction": faction})
	fx.set_engine(id, 1.6)
	var dt := 1.0 / hz
	for i in roundi(hz * 5.0 / 3.0):
		body.position.x += 18.0 * dt
		fx.step(dt)
	if brake > 0.0:
		fx.set_engine(id, 0.06)
		var frames := roundi(hz * brake)
		for i in frames:
			body.position.x += 18.0 * dt * (1.0 - float(i) / frames)
			fx.step(dt)
	return {"id": id, "body": body, "ship": fx.ships[id], "dt": dt}


func _done(fx: FX, rec: Dictionary) -> void:
	fx.remove_ship(rec["id"])
	(rec["body"] as Node3D).free()


func _lit(ship) -> bool:
	return ship._trails.any(func(tr: Dictionary) -> bool: return (tr["mi"] as MeshInstance3D).visible)


# Steps a hull from its last motion until its wake is gone, turned on the spot by `turn` at once. Every frame counts, the first
# one at rest too: that is when an idling drive took hold of the old wake again.
func _drain(fx: FX, rec: Dictionary, turn: float) -> Dictionary:
	var ship = rec["ship"]
	var out := {"time": 0.0, "falls": true, "loose": true, "still": true}
	var heads: Array = ship._trails.map(func(tr: Dictionary) -> Array: return [tr["hist"][0], tr["hist"].size()])
	(rec["body"] as Node3D).rotation.y = turn
	while _lit(ship) and out["time"] < 4.0:
		fx.step(rec["dt"])
		out["time"] += rec["dt"]
		for ti in ship._trails.size():
			var tr: Dictionary = ship._trails[ti]
			if not (tr["mi"] as MeshInstance3D).visible:
				continue
			var mat := (tr["mi"] as MeshInstance3D).material_override as ShaderMaterial
			var front: Vector4 = (mat.get_shader_parameter("pts") as PackedVector4Array)[0]
			out["loose"] = out["loose"] and is_zero_approx(float(mat.get_shader_parameter("anchor_head")))
			# the newest exhaust is the last to go, drawn right where it was laid, and nothing is added in front of it
			out["still"] = out["still"] and tr["hist"][0] == heads[ti][0] and tr["hist"].size() <= heads[ti][1] and Vector3(front.x, front.y, front.z) == heads[ti][0][0]
			heads[ti][1] = tr["hist"].size()
			out["falls"] = out["falls"] and _falls(_levels(tr))
	return out


func _stopped_wake(world: Node3D, fx: FX, faction: String, hz: int) -> void:
	var times := {}
	for how: String in STOPS:
		var row: Array = STOPS[how]
		var tag := "%s, %s at %d fps" % [faction, how, hz]
		var rec := _burner(world, fx, tag, faction, hz, row[0])
		var ship = rec["ship"]
		var tr: Dictionary = ship._trails[0]
		var gap: float = (tr["hist"][0][0] as Vector3).distance_to(ship.xf() * (tr["p"] as Vector3))
		_check(_lit(ship) and tr["hist"].size() > 10 and (row[0] == 0.0 or gap > 2.0), "%s: the fixture lays a long wake, and braking leaves a gap behind the hull (%.1f)" % [tag, gap])
		if row[0] > 0.0:
			_check(_falls(_levels(tr)), tag + ": braking already fades the wake from its far end")
		fx.set_engine(rec["id"], row[1])
		var out := _drain(fx, rec, row[2])
		times[how] = out["time"]
		seen[how] = [minf(out["time"], seen.get(how, [INF])[0]), maxf(out["time"], seen.get(how, [0.0, 0.0])[1])]
		_check(out["time"] <= 0.6, "%s: the wake is gone 0.6 s after the last motion (%.3f s)" % [tag, out["time"]])
		_check(out["time"] >= (0.1 if row[2] == 0.0 else 0.05) and out["falls"], tag + ": it fades from its far end, never brighter behind, and does not blink out")
		_check(out["loose"], tag + ": the hull never takes hold of the old wake again")
		_check(out["still"], tag + ": no fresh exhaust, and no streak from the nozzle to the old wake")
		if how == "hard stop":
			# once it is gone the trail clock runs at the normal rate, with at most the one hidden anchor sample
			for i in hz:
				fx.step(rec["dt"])
			var extra: float = ship._trail_extra
			for i in hz * 2:
				fx.step(rec["dt"])
			_check(ship._trail_extra - extra < 0.2 and not _lit(ship), "%s: a parked ship with no wake stops ageing it (%.2f)" % [tag, ship._trail_extra - extra])
		_done(fx, rec)
	var straight: float = times["hard stop"]
	var frame := 1.01 / hz   # runs start at different points between two samples, so equal times can land one frame apart
	_check(absf(times["small correction"] - straight) <= frame and times["pivot"] < straight * 0.7 and absf(times["pivot to port"] - times["pivot"]) <= frame
		and times["short brake and pivot"] < times["short brake"] * 0.7 and times["Brisk stop and pivot"] < times["Brisk stop"] * 0.7,
		"%s at %d fps: a pivot past 0.30 rad drains the wake faster from the first frame, a small correction does not %s" % [faction, hz, str(times)])


# What must not change: a dying ship's exhaust, and the old ribbon of a nozzle shot out under way.
func _kept_wakes(world: Node3D, fx: FX) -> void:
	var rec := _burner(world, fx, "dying", "meridian")
	var ship = rec["ship"]
	var tr: Dictionary = ship._trails[0]
	ship.dead = true
	var extra: float = ship._trail_extra
	for i in 60:
		fx.step(rec["dt"])
	_check(ship._trail_extra == extra and _lit(ship) and _levels(tr) == _raw(tr["hist"]), "a dead ship's exhaust drains at its own pace and strength")
	_done(fx, rec)

	rec = _burner(world, fx, "holed", "meridian")
	ship = rec["ship"]
	tr = ship._trails[0]
	ship.dead_nozzles = [0]
	for i in 12:
		(rec["body"] as Node3D).position.x += 0.3
		fx.step(rec["dt"])
	var levels := _levels(tr)
	_check(levels == _raw(tr["hist"]) and levels[0] == 0.0 and levels[-1] > 0.3, "a nozzle shot out under way keeps its old ribbon and lays dark samples")
	_done(fx, rec)
