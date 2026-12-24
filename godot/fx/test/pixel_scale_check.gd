extends SceneTree
## Issue 1968. Evaluate the shipped shader expressions on the CPU, with no renderer.
## Issue 4476. Vulkan Forward+ flips Y, so a shader's PROJECTION_MATRIX[1][1] is negative: every use sits directly in abs().

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx_shaders.gd")
const WORLD := preload("res://world/world.gd")
const SKY := preload("res://world/world_sky.gd")
const LIVING := preload("res://world/world_living.gd")
const HEIGHT_1080 := 1080.0
const HEIGHT_2160 := 2160.0

var _failures := 0


func _init() -> void:
	GUARD.arm(self, "pixel_scale_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		_failures += 1
		printerr("FAIL: " + message)


func _near(actual: float, expected: float, name: String) -> void:
	_check(is_finite(actual) and absf(actual - expected) <= absf(expected) * 0.000001 + 0.000000001,
		"%s got %.12f, expected %.12f" % [name, actual, expected])


func _rhs(code: String, name: String) -> String:
	var marker := " " + name + " = "
	_check(code.contains(marker), "missing shader assignment to " + name)
	return code.get_slice(marker, 1).get_slice(";", 0)


func _value(source: String, inputs: Dictionary) -> float:
	var expr := Expression.new()
	var code := source.replace("VIEWPORT_SIZE.y", "height").replace(" || ", " or ")
	var names := PackedStringArray(inputs.keys())
	if code.contains(" ? "):
		var arms := code.get_slice(" ? ", 1)
		return _value(arms.get_slice(" : ", 0) if _value(code.get_slice(" ? ", 0), inputs) != 0.0
			else arms.get_slice(" : ", 1), inputs)
	if expr.parse(code, names) != OK:
		_check(false, "cannot parse shader expression `%s`: %s" % [code, expr.get_error_text()])
		return NAN
	var result: Variant = expr.execute(inputs.values(), null, false)
	if expr.has_execute_failed():
		_check(false, "cannot evaluate shader expression `%s`: %s" % [code, expr.get_error_text()])
		return NAN
	return float(result)


func _ribbon(height: float) -> void:
	var code: String = FX.RIBBON.get_slice("void fragment() {", 1)
	var ratio := height / HEIGHT_1080
	# Every new beam's layers receive the same signed coordinate in 1080-line pixels.
	# Sample both sides, including a projected close-up width. A 4K framebuffer must
	# double the physical pixels per detail, not the reference width the shader sees.
	for width in [6.0, 26.0, 60.0, 120.0]:
		var quad_width := maxf(width, 26.0) * ratio
		var diameter: float = width * ratio
		for side in [-0.6, 0.0, 0.35]:
			# Sample a position on the physical beam inside the padded quad.
			var inputs := {"height": height, "vSide": side * diameter / quad_width,
				"vPixels": quad_width, "vInfo2": Vector2(0.0, diameter)}
			inputs["fr"] = _value(_rhs(code, "fr"), inputs)
			inputs["across"] = _value(_rhs(code, "across"), inputs)
			_near(_value(_rhs(code, "beam_y"), inputs), side * maxf(width, 12.0) * 0.5,
				"beam detail at %dp, %.0f px base, side %.2f" % [height, width, side])
	_check(code.contains("beam_layers(k, s, beam_y,"), "layered beams consume the scaled signed width")


func _trail(height: float) -> void:
	var ratio := height / HEIGHT_1080
	var du := 0.2 / ratio  # A sample projection, in world units per render pixel.
	var kit := FX.kit_trail_code(8)
	for code in [FX.TRAIL, kit]:
		_check(_rhs(code, "du").ends_with("PROJECTION_MATRIX, VIEWPORT_SIZE.y)"), "trail uses the live pixel projection")
		var floor_world := _value(_rhs(code, "trail_floor"), {"du": du, "height": height})
		_near(floor_world / du, 10.0 * ratio, "trail pixel floor at %dp" % height)
	_check(FX.TRAIL.contains("w = max(w, trail_floor);"), "the ship trail applies its floor")
	_check(kit.contains("w = i < n ? max(w, trail_floor) : 0.0;"), "the kit trail applies its floor and collapses unused segments")


func _world(height: float) -> void:
	var ratio := height / HEIGHT_1080
	var angle_1080 := deg_to_rad(45.0) / HEIGHT_1080  # The value set by main's world builder.
	var angle_per_px := angle_1080 / ratio
	var star_px := _value(_rhs(SKY.SKY, "px"), {})
	var star_sigma := _value(_rhs(SKY.SKY, "sig"), {"px": star_px, "m": 0.5})
	_near(star_px / angle_per_px, ratio, "sky lamp size at %dp" % height)
	_near(star_sigma / angle_per_px, (0.65 + 0.9 * 0.5) * ratio, "star sigma at %dp" % height)
	var depth := 500.0
	var dust: String = WORLD.DUST_SHADER
	var dust_inputs := {"height": height, "depth": depth, "px_1080": _value(_rhs(dust, "px_1080"), {})}
	dust_inputs["fr"] = _value(_rhs(dust, "fr"), dust_inputs)
	dust_inputs["px"] = _value(_rhs(dust, "px"), dust_inputs)
	_near(dust_inputs["px"], angle_per_px, "dust render pixel angle at %dp" % height)
	var dust_floor := _value(_rhs(dust, "mins"), dust_inputs)
	_near(dust_floor / (depth * angle_per_px), 1.6 * ratio, "dust pixel floor at %dp" % height)
	var attenuation := _value(_rhs(dust, "k"), {"size": 0.25, "mins": dust_floor})
	_near(attenuation, 0.25 / (depth * angle_1080 * 1.6), "dust attenuation at %dp" % height)

	var well: String = LIVING.WELL_SHADER
	# Sample an axis-aligned shift at full rim, with the screen texture matching the viewport.
	var shift := _rhs(well, "shift").replace(
		"normalize(dv + vec2(0.000001)) / vec2(textureSize(screen_tex, 0))", "1.0 / height")
	var fr := _value(_rhs(well, "fr"), {"height": height})
	var chroma := _value(_rhs(well, "chroma_px"), {})
	var offset := _value(shift, {"height": height, "chroma_px": chroma, "rim": 1.0, "fr": fr})
	_near(offset * height, 1.5 * ratio, "well chromatic shift at %dp" % height)


# 1-based lines that read the projection's Y scale without abs( right before it. Line comments do not count.
func _unguarded(source: String) -> PackedInt32Array:
	var code := RegEx.create_from_string("(?<!:)//[^\\n]*").sub(source, "", true)   # keeps the // of res://
	var bad := PackedInt32Array()
	for m in RegEx.create_from_string("(\\babs\\(\\s*)?\\b(?:PROJECTION_MATRIX|P)\\s*\\[\\s*1\\s*\\]\\s*\\[\\s*1\\s*\\]").search_all(code):
		if m.get_string(1).is_empty():
			bad.append(code.left(m.get_start()).count("\n") + 1)
	return bad


func _sources(dir: String, out: PackedStringArray) -> void:
	for file in DirAccess.get_files_at(dir):
		if file.get_extension() in ["gd", "gdshader", "gdshaderinc"]:
			out.append(dir.path_join(file))
	for sub in DirAccess.get_directories_at(dir):
		if sub not in ["test", ".godot", "gen"]:
			_sources(dir.path_join(sub), out)


func _projection_sign() -> void:
	# The scanner itself: bare, spaced and half-wrapped reads fail; guarded and commented ones pass.
	for bad in ["x / PROJECTION_MATRIX[1][1];", "max(P[1][1], 1e-4)", "P [ 1 ] [ 1 ]", "abs(2.0 * P[1][1])", "abs(P[1][1]) + P[1][1]"]:
		_check(_unguarded("// P[1][1]\n" + bad) == PackedInt32Array([2]), "the sweep must catch `%s` on line 2" % bad)
	for good in ["max(abs(PROJECTION_MATRIX[1][1]), 0.0001)", "abs( P[1][1])", "a; // P[1][1] is negative", "INV_P[1][1]", "P[0][0]"]:
		_check(_unguarded(good).is_empty(), "the sweep must pass `%s`" % good)
	var files := PackedStringArray()
	_sources("res://", files)
	for known in ["res://fx/fx_death_beats.gd", "res://fx/layers/rupture.gd", "res://render/shaders/board_ring.gdshader"]:
		_check(files.has(known), "the sweep reads " + known)
	for file in files:
		for line in _unguarded(FileAccess.get_file_as_string(file)):
			_check(false, "%s:%d uses the projection's Y scale without abs(); it is negative under Vulkan Forward+" % [file, line])


func _run() -> void:
	_projection_sign()
	var world_code := FileAccess.get_file_as_string("res://world/world.gd")
	_check(not world_code.is_empty() and not world_code.contains('set_shader_parameter("px",'),
		"the world builder must leave star and dust sizes to their shaders")
	for height in [HEIGHT_1080, HEIGHT_2160]:
		_ribbon(height)
		_trail(height)
		_world(height)
	if _failures == 0:
		print("PASS: beam details, trail floors, stars, dust and well use their 1080-line sizes at both 1080p and 2160p, and every projection Y scale is in abs()")
	quit(1 if _failures else 0)
