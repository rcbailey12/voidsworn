extends SceneTree
# Issue 2042 item 2: moving engine trail nozzle anchoring and taper check (headless).
# Verifies that fx_ship._update_trails anchors samples and live shader head_world directly to the
# nozzle (zero detached stern offset), tapers width from nozzle root to slender tip, encodes strip
# progress from the fixed strip index, detaches cleanly when the drive cuts cold, and
# gates ship taper/tail fade behind use_strip_taper while keeping style 3's orange sparkle.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const SH := preload("res://fx/fx_shaders.gd")

var failures := 0
var checks := 0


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
	fx.add_ship("cruiser", body, {"meshes": [mi], "shielded": false, "faction": "hegemony"})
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
	fx.queue_free()
	await process_frame
	world.queue_free()
	await process_frame
	FX.clear_static()
	print("MOVING_TRAIL_ANCHOR_CHECK %s: %d checks, %d failures" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(1 if failures > 0 else 0)
