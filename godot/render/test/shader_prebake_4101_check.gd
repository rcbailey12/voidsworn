extends SceneTree
# Issue 4101 / 3081: verify every hot render/ shader migrated to .gdshader + .tres ShaderMaterial
# loads cleanly, exposes all expected uniforms and defaults, stays in sync with shared GLSL blocks,
# preserves per-instance uniform isolation without mutating preloaded .tres templates, and compiles
# zero runtime ShaderKeep string shaders when exercised.

const GUARD := preload("res://tools/ci/check_guard.gd")
const BOARD := preload("res://render/board.gd")
const LS := preload("res://render/line_style.gd")
const PG := preload("res://render/plan_ghost.gd")
const CRAFT := preload("res://render/squadron_craft.gd")
const WING := preload("res://render/squadron_wing.gd")
const SH := preload("res://fx/fx_shaders.gd")
const SKEEP := preload("res://render/shader_keep.gd")
const API := preload("res://rules/battle_api.gd")

const SPECS := [
	{
		"name": "board_fill",
		"shader": "res://render/shaders/board_fill.gdshader",
		"material": "res://render/shaders/board_fill.tres",
		"priority": 0,
		"defaults": {"hatch_hidden": 0.0, "cut_overlay_alpha": 1.0},
	},
	{
		"name": "board_ring",
		"shader": "res://render/shaders/board_ring.gdshader",
		"material": "res://render/shaders/board_ring.tres",
		"priority": 0,
		"defaults": {
			"mode": 0,
			"focus": Vector3.ZERO,
			"cursor": Vector3(100000.0, 100000.0, 100000.0),
			"cut_overlay_alpha": 1.0,
			"near_r": 70.0,
			"far_r": 190.0,
			"well": Vector4.ZERO,
		},
	},
	{
		"name": "board_outline",
		"shader": "res://render/shaders/board_outline.gdshader",
		"material": "res://render/shaders/board_outline.tres",
		"priority": 0,
		"defaults": {"cut_overlay_alpha": 1.0},
	},
	{
		"name": "line_strip",
		"shader": "res://render/shaders/line_strip.gdshader",
		"material": "res://render/shaders/line_strip.tres",
		"priority": 0,
		"defaults": {"gain": 1.0, "cut_overlay_alpha": 1.0, "breath": 0.0},
	},
	{
		"name": "line_quad",
		"shader": "res://render/shaders/line_quad.gdshader",
		"material": "res://render/shaders/line_quad.tres",
		"priority": 0,
		"defaults": {"col": Vector4.ONE, "qw": 3.0, "wide": 1.0, "max_px": 0.0},
	},
	{
		"name": "line_mark",
		"shader": "res://render/shaders/line_mark.gdshader",
		"material": "res://render/shaders/line_mark.tres",
		"priority": 0,
		"defaults": {"col": Vector4.ONE, "qw": 1.2, "fade": 1.0},
	},
	{
		"name": "line_dot",
		"shader": "res://render/shaders/line_dot.gdshader",
		"material": "res://render/shaders/line_dot.tres",
		"priority": 0,
		"defaults": {"col": Vector4.ONE, "grow": 1.0},
	},
	{
		"name": "plan_ghost_depth",
		"shader": "res://render/shaders/plan_ghost_depth.gdshader",
		"material": "res://render/shaders/plan_ghost_depth.tres",
		"priority": 126,
		"defaults": {},
	},
	{
		"name": "plan_ghost_look",
		"shader": "res://render/shaders/plan_ghost_look.gdshader",
		"material": "res://render/shaders/plan_ghost_look.tres",
		"priority": 127,
		"defaults": {"tint": Vector3.ONE, "body": 0.05, "rim": 1.0, "fade": 1.0},
	},
	{
		"name": "squadron_craft_skin",
		"shader": "res://render/shaders/squadron_craft_skin.gdshader",
		"material": "res://render/shaders/squadron_craft_skin.tres",
		"priority": 0,
		"defaults": {"paint": Color(1.0, 1.0, 1.0, 1.0), "organic": 0.0},
	},
	{
		"name": "craft_trail",
		"shader": "res://render/shaders/craft_trail.gdshader",
		"material": "res://render/shaders/craft_trail.tres",
		"priority": 1,
		"defaults": {
			"clock_now": 0.0,
			"newest_birth": 0.0,
			"trail_len": 1.0,
			"width_k": 0.026,
			"alpha_k": 0.56,
			"life": 0.65,
			"trail_style": 0.0,
			"anchor_ready": 0.0,
			"head_world": Vector3.ZERO,
		},
	},
]

var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "shader_prebake_4101_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", message)
	return ok


func _same_val(got: Variant, want: Variant) -> bool:
	if want is float:
		return (got is float or got is int) and is_equal_approx(float(got), want)
	if want is int:
		return got is int and int(got) == want
	if want is Color:
		return got is Color and got.is_equal_approx(want)
	if want is Vector3:
		return got is Vector3 and got.is_equal_approx(want)
	if want is Vector4:
		return got is Vector4 and got.is_equal_approx(want)
	return got == want


func _check_resources() -> void:
	for spec in SPECS:
		var sname: String = spec["name"]
		var spath: String = spec["shader"]
		var mpath: String = spec["material"]
		var sh := ResourceLoader.load(spath) as Shader
		var mat := ResourceLoader.load(mpath) as ShaderMaterial
		_check(sh != null and not sh.code.strip_edges().is_empty(), "%s .gdshader loads with code" % sname)
		_check(mat != null, "%s .tres ShaderMaterial loads" % sname)
		if sh == null or mat == null:
			continue
		_check(mat.shader == sh, "%s .tres binds exact .gdshader resource" % sname)
		_check(mat.render_priority == int(spec["priority"]), "%s .tres render_priority is %d" % [sname, int(spec["priority"])])
		var uniform_names := {}
		for info in sh.get_shader_uniform_list():
			if info is Dictionary and info.has("name"):
				uniform_names[str(info["name"])] = true
		var defaults: Dictionary = spec["defaults"]
		for uname in defaults:
			_check(uniform_names.has(uname), "%s .gdshader declares uniform '%s'" % [sname, uname])
			var got = mat.get_shader_parameter(uname)
			_check(_same_val(got, defaults[uname]), "%s .tres default '%s' matches (%s vs %s)" % [sname, uname, str(got), str(defaults[uname])])


func _norm_lf(s: String) -> String:
	return s.replace("\r\n", "\n").replace("\r", "\n").strip_edges()


func _check_glsl_parity() -> void:
	var hull_mask := _norm_lf(BOARD.HULL_MASK)
	var ls_glsl := _norm_lf(LS.GLSL)
	_check(_norm_lf(BOARD.FILL_SHADER).contains(hull_mask) and _norm_lf(BOARD.FILL_SHADER).contains(ls_glsl),
		"board_fill.gdshader matches HULL_MASK and LS.GLSL")
	_check(_norm_lf(BOARD.RING_SHADER).contains(hull_mask) and _norm_lf(BOARD.RING_SHADER).contains(ls_glsl),
		"board_ring.gdshader matches HULL_MASK and LS.GLSL")
	_check(_norm_lf(BOARD.OUTLINE_SHADER).contains(hull_mask),
		"board_outline.gdshader matches HULL_MASK")
	for pair in [["line_strip", LS.SHADER], ["line_quad", LS.QUAD_SHADER], ["line_mark", LS.MARK_SHADER], ["line_dot", LS.DOT_SHADER]]:
		_check(_norm_lf(str(pair[1])).contains(ls_glsl), "%s.gdshader matches LS.GLSL" % pair[0])
	_check(_norm_lf(WING.TRAIL_MAT.shader.code) == _norm_lf(SH.CRAFT_TRAIL),
		"craft_trail.gdshader matches SH.CRAFT_TRAIL")


func _check_callers() -> void:
	SKEEP.clear_static()
	SKEEP.watch = true
	SKEEP.made.clear()

	# 1. LineStyle materials duplicate preloaded .tres templates with isolated per-instance uniforms.
	var strip0 := LS.material(false)
	var strip1 := LS.material(true)
	_check(strip0 != LS.STRIP_MAT and strip1 != LS.STRIP_MAT and strip0 != strip1, "LS.material duplicates STRIP_MAT")
	_check(strip0.shader == LS.STRIP_MAT.shader and strip1.shader == LS.STRIP_MAT.shader, "LS.material shares preloaded shader")
	_check(_same_val(strip0.get_shader_parameter("breath"), 0.0) and _same_val(strip1.get_shader_parameter("breath"), 1.0),
		"LS.material isolates breath uniform")
	_check(_same_val(LS.STRIP_MAT.get_shader_parameter("breath"), 0.0), "LS.STRIP_MAT template remains unmutated")

	var quad := LS.quad_material()
	quad.set_shader_parameter("wide", 2.5)
	_check(quad != LS.QUAD_MAT and quad.shader == LS.QUAD_MAT.shader and _same_val(LS.QUAD_MAT.get_shader_parameter("wide"), 1.0),
		"LS.quad_material duplicates QUAD_MAT without mutating template")

	var mk := LS.mark_material(LS.col("select"))
	_check(mk != LS.MARK_MAT and mk.shader == LS.MARK_MAT.shader and LS.mark_col(mk).is_equal_approx(LS.col("select")),
		"LS.mark_material duplicates MARK_MAT and sets role colour")
	_check(_same_val(LS.MARK_MAT.get_shader_parameter("col"), Vector4.ONE), "LS.MARK_MAT template remains unmutated")

	var dt := LS.dot_material(LS.col("drop_ally"))
	dt.set_shader_parameter("grow", 1.8)
	_check(dt != LS.DOT_MAT and dt.shader == LS.DOT_MAT.shader and _same_val(LS.DOT_MAT.get_shader_parameter("grow"), 1.0),
		"LS.dot_material duplicates DOT_MAT without mutating template")

	# 2. PlanGhost two-pass material duplicates DEPTH_MAT + LOOK_MAT with priorities 126/127.
	var ghost := PG.material()
	var ghost_look := ghost.next_pass as ShaderMaterial
	_check(ghost != PG.DEPTH_MAT and ghost.shader == PG.DEPTH_MAT.shader and ghost.render_priority == 126,
		"PG.material depth pass duplicates DEPTH_MAT at priority 126")
	_check(ghost_look != null and ghost_look != PG.LOOK_MAT and ghost_look.shader == PG.LOOK_MAT.shader and ghost_look.render_priority == 127,
		"PG.material look pass duplicates LOOK_MAT at priority 127")
	var gc := LS.col("ghost")
	_check(ghost_look != null and _same_val(ghost_look.get_shader_parameter("tint"), Vector3(gc.r, gc.g, gc.b))
		and _same_val(ghost_look.get_shader_parameter("rim"), gc.a),
		"PG.material sets ghost role tint and rim")
	_check(_same_val(PG.LOOK_MAT.get_shader_parameter("tint"), Vector3.ONE), "PG.LOOK_MAT template remains unmutated")

	# 3. Board fills, rings, and reach outline use preloaded .tres templates.
	var api := API.new()
	if _check(api.load_rules().is_empty(), "rules loaded for board shader check"):
		api.new_battle_scenario("s1", 1001)
		var board := BOARD.new()
		root.add_child(board)
		await board.build(api)
		var fm := board.fills.material_override as ShaderMaterial
		var rm := board.rings.material_override as ShaderMaterial
		var om := board.outline.material_override as ShaderMaterial
		_check(fm != null and fm != BOARD.FILL_MAT and fm.shader == BOARD.FILL_MAT.shader, "board.fills uses duplicated FILL_MAT")
		_check(rm != null and rm != BOARD.RING_MAT and rm.shader == BOARD.RING_MAT.shader, "board.rings uses duplicated RING_MAT")
		_check(om != null and om != BOARD.OUTLINE_MAT and om.shader == BOARD.OUTLINE_MAT.shader, "board.outline uses duplicated OUTLINE_MAT")
		board.set_cut_overlay_alpha(0.4)
		_check(_same_val(fm.get_shader_parameter("cut_overlay_alpha"), 0.4)
			and _same_val(BOARD.FILL_MAT.get_shader_parameter("cut_overlay_alpha"), 1.0),
			"board uniform updates never mutate FILL_MAT template")
		board.free()

	# 4. Squadron craft procedural skin and wing trails use preloaded .tres templates.
	var craft_node := CRAFT.make("chorus", "spore")
	var craft_mi := craft_node.get_node_or_null("craft_skin") as MeshInstance3D
	var craft_mat := craft_mi.mesh.surface_get_material(0) as ShaderMaterial if craft_mi != null and craft_mi.mesh != null else null
	_check(craft_mat != null and craft_mat != CRAFT.SKIN_MAT and craft_mat.shader == CRAFT.SKIN_MAT.shader
		and _same_val(craft_mat.get_shader_parameter("organic"), 1.0)
		and _same_val(CRAFT.SKIN_MAT.get_shader_parameter("organic"), 0.0),
		"squadron_craft uses duplicated SKIN_MAT without mutating template")
	craft_node.free()

	var wing := WING.new()
	root.add_child(wing)
	wing.setup("glasswrights", "fighter", 3.0, 2, 0.1)
	wing.set_process(false)
	_check(wing.trail_mat != null and wing.trail_mat != WING.TRAIL_MAT and wing.trail_mat.shader == WING.TRAIL_MAT.shader
		and _same_val(wing.trail_mat.get_shader_parameter("trail_style"), 2.0)
		and _same_val(WING.TRAIL_MAT.get_shader_parameter("trail_style"), 0.0),
		"squadron_wing uses duplicated TRAIL_MAT without mutating template")
	wing.free()

	var migrated_runtime := []
	for entry in SKEEP.made:
		var s := str(entry)
		for prefix in ["board.gd:", "line_style.gd:", "plan_ghost.gd:", "squadron_craft.gd:", "squadron_wing.gd:"]:
			if s.begins_with(prefix):
				migrated_runtime.append(s)
	_check(migrated_runtime.is_empty(), "migrated render/ callers compiled 0 runtime ShaderKeep string shaders (got %s)" % str(migrated_runtime))
	SKEEP.watch = false
	SKEEP.clear_static()


func _run() -> void:
	_check_resources()
	_check_glsl_parity()
	await _check_callers()
	print("shader_prebake_4101_check: %s (%d checks, %d failures)" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)
