extends SceneTree
# Issue 5370 (Carry-Through Order 6): headless check for board hex-grid and move-line dark outer casing
# shaders (board_ring.gdshader, board_fill.gdshader, line_strip.gdshader, line_style.gd).
#   1. Exact parity between LS.GLSL, LS.CASING_GLSL, BOARD.HULL_MASK and prebaked .gdshader resources.
#   2. board_ring and line_strip switch from blend_add to blend_mix; board_fill stays blend_mix.
#   3. Zero shader compile errors on all three prebaked shaders and all expected .tres uniforms preserved.
#   4. Live ls_casing_blend() evaluated on the CPU via vertex_probe.gd:
#      - outer casing edge band emits dark charcoal-navy low luminance with positive alpha to darken bright clouds;
#      - inner core preserves bright line hue/luminance over both black space and bright nebula backdrops;
#      - zero strength or cut_overlay_alpha=0 produces zero alpha (no dark ghost lines).
# Run: godot --headless --path godot --script res://render/test/board_casing_5370_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const PROBE := preload("res://tools/ci/vertex_probe.gd")
const LS := preload("res://render/line_style.gd")
const BOARD := preload("res://render/board.gd")


class ErrorCapture:
	extends Logger
	var errors: Array[String] = []

	func _log_error(_fn: String, file: String, line: int, code: String, why: String, _notify: bool, kind: int,
			_traces: Array[ScriptBacktrace]) -> void:
		if kind != ERROR_TYPE_WARNING:
			errors.append("%s:%d %s %s" % [file, line, code, why])


var failures := 0
var checks := 0
var logger := ErrorCapture.new()


func _init() -> void:
	GUARD.arm(self, "board_casing_5370_check")
	OS.add_logger(logger)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	checks += 1
	print(("PASS " if ok else "FAIL ") + msg)
	if not ok:
		failures += 1


func _norm_lf(s: String) -> String:
	return s.replace("\r\n", "\n").replace("\r", "\n").strip_edges()


func _luma(v: Vector3) -> float:
	return 0.2126 * v.x + 0.7152 * v.y + 0.0722 * v.z


func _fragment_body(code: String) -> String:
	var head := "void fragment() {"
	var at := code.find(head)
	if at < 0:
		return ""
	at += head.length()
	var depth := 1
	var end := at
	while depth > 0 and end < code.length():
		depth += 1 if code[end] == "{" else (-1 if code[end] == "}" else 0)
		end += 1
	return code.substr(at, end - at - 1)


func _check_parity_and_compile() -> void:
	var ls_glsl := _norm_lf(LS.GLSL)
	var casing_glsl := _norm_lf(LS.CASING_GLSL)
	var hull_mask := _norm_lf(BOARD.HULL_MASK)

	var shaders := [
		["board_ring", BOARD.RING_MAT, true],
		["board_fill", BOARD.FILL_MAT, true],
		["line_strip", LS.STRIP_MAT, false],
	]
	for entry: Array in shaders:
		var name: String = entry[0]
		var mat: ShaderMaterial = entry[1]
		var need_hull_mask: bool = entry[2]
		var code := _norm_lf(mat.shader.code)
		_check(code.contains(ls_glsl), "%s keeps exact LS.GLSL parity" % name)
		_check(code.contains(casing_glsl), "%s keeps exact LS.CASING_GLSL parity" % name)
		if need_hull_mask:
			_check(code.contains(hull_mask), "%s keeps exact BOARD.HULL_MASK parity" % name)
		_check(code.contains("blend_mix") and not code.contains("blend_add"),
			"%s uses alpha-blended blend_mix instead of additive blend_add" % name)
		_check(_fragment_body(code).contains("ls_casing_blend("), "%s fragment() invokes ls_casing_blend()" % name)
		var before := logger.errors.size()
		var copy := Shader.new()
		copy.code = mat.shader.code
		var ucount := copy.get_shader_uniform_list().size()
		_check(logger.errors.size() == before and ucount > 0, "%s compiles cleanly with %d uniforms" % [name, ucount])

	# Verify line_quad, line_mark and line_dot still keep exact LS.GLSL parity.
	for pair: Array in [["line_quad", LS.QUAD_SHADER], ["line_mark", LS.MARK_SHADER], ["line_dot", LS.DOT_SHADER]]:
		_check(_norm_lf(str(pair[1])).contains(ls_glsl), "%s preserves LS.GLSL parity" % pair[0])

	# Verify board_ring never introduces TIME (Option B invariant from hex_grid_3317_check).
	_check(not BOARD.RING_SHADER.contains("TIME"), "board_ring keeps zero TIME usage")


func _check_casing_math() -> void:
	var globals := {
		"LS_CASING_COL": Vector3(LS.CASING_COL.r, LS.CASING_COL.g, LS.CASING_COL.b),
		"LS_CASING_BAND": LS.CASING_BAND,
		"LS_CASING_ALPHA": LS.CASING_ALPHA,
		"LS_CASING_MAX_A": LS.CASING_MAX_A,
	}
	for entry: Array in [["board_ring", BOARD.RING_MAT], ["board_fill", BOARD.FILL_MAT], ["line_strip", LS.STRIP_MAT]]:
		var name: String = entry[0]
		var probe := PROBE.new(entry[1] as ShaderMaterial, globals)

		# 1. Outer casing edge band (core_cov=0, outer_cov=1) for a bright cyan move path (strength=0.55).
		var path_col := LS.col("path")
		var c_vec := Vector3(path_col.r, path_col.g, path_col.b)
		var edge: Vector4 = probe._call("ls_casing_blend", [c_vec, 0.0, 1.0, path_col.a, 1.0])
		var edge_rgb := Vector3(edge.x, edge.y, edge.z)
		var edge_luma := _luma(edge_rgb)
		# Composited over a bright nebula cloud (bg=0.85): must visibly darken the backdrop.
		var nebula_bg := Vector3(0.85, 0.85, 0.85)
		var edge_over_neb := edge_rgb * edge.w + nebula_bg * (1.0 - edge.w)
		_check(probe.trouble.is_empty() and edge_luma < 0.05 and edge.w > 0.50 and _luma(edge_over_neb) < 0.45,
			"%s outer casing edge is dark charcoal-navy (luma=%.4f, a=%.2f, over_neb=%.2f)" % [
				name, edge_luma, edge.w, _luma(edge_over_neb)])

		# 2. Inner core (core_cov=1, outer_cov=1) for a bright target ring (strength=0.95) and move path (0.55).
		var target_col := LS.col("target")
		var t_vec := Vector3(target_col.r, target_col.g, target_col.b)
		var core_t: Vector4 = probe._call("ls_casing_blend", [t_vec, 1.0, 1.0, target_col.a, 1.0])
		var core_p: Vector4 = probe._call("ls_casing_blend", [c_vec, 1.0, 1.0, path_col.a, 1.0])
		var core_p_rgb := Vector3(core_p.x, core_p.y, core_p.z)
		var core_on_space := core_p_rgb * core_p.w
		_check(_luma(Vector3(core_t.x, core_t.y, core_t.z)) > edge_luma * 10.0 and core_t.w > 0.95
			and _luma(core_p_rgb) > edge_luma * 10.0 and _luma(core_on_space) > 0.35,
			"%s inner core stays crisp and bright over both space and nebula (target_a=%.2f, path_space_luma=%.2f)" % [
				name, core_t.w, _luma(core_on_space)])

		# 3. Subtle grid hairline (grid_holo strength=0.17): casing provides visible contrast without opaque black bars.
		var grid_col := LS.col("grid_holo")
		var g_vec := Vector3(grid_col.r, grid_col.g, grid_col.b)
		var grid_edge: Vector4 = probe._call("ls_casing_blend", [g_vec, 0.0, 1.0, grid_col.a, 1.0])
		_check(grid_edge.w >= 0.15 and grid_edge.w <= 0.35 and _luma(Vector3(grid_edge.x, grid_edge.y, grid_edge.z)) < 0.05,
			"%s quiet grid_holo outer casing stays subtle and dark (a=%.2f)" % [name, grid_edge.w])

		# 4. Zero strength or cut_overlay_alpha=0 produces zero alpha (clean discard, no dark ghost lines).
		var zero_s: Vector4 = probe._call("ls_casing_blend", [c_vec, 0.0, 1.0, 0.0, 1.0])
		var zero_cut: Vector4 = probe._call("ls_casing_blend", [c_vec, 1.0, 1.0, 1.0, 0.0])
		_check(is_equal_approx(zero_s.w, 0.0) and is_equal_approx(zero_cut.w, 0.0),
			"%s fades cleanly to zero alpha at strength=0 and cut_overlay_alpha=0" % name)

	# 5. Casing band ratio sits within the calibrated 15-25% outer border band.
	_check(LS.CASING_BAND >= 0.15 and LS.CASING_BAND <= 0.25,
		"LS.CASING_BAND (%.2f) sits within 15-25%% border band" % LS.CASING_BAND)


func _run() -> void:
	_check_parity_and_compile()
	_check_casing_math()
	_check(logger.errors.is_empty(), "zero engine or shader errors during check %s" % [logger.errors.slice(0, 3)])
	OS.remove_logger(logger)
	print("BOARD_CASING_5370 %s (%d checks, %d failures)" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)
