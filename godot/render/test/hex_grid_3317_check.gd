extends SceneTree
# Issue 3317 run 2 (Option B, sharp silver hairlines, built on PR 3084):
# Pins Option B's line_style.gd constants and neutral silver grid roles, RING_SHADER's
# abs(PROJECTION_MATRIX[1][1]) sign fix, analytical fragment AA with single-width shared edges,
# 26..86 focus and 14..46 cursor fade with 0.72 edge floor and no holo glint, single crisp move
# rims (no REACH_RING on style_over 1/2 hexes), and red TARGET_RING preservation on enemy hover.

const GUARD := preload("res://tools/ci/check_guard.gd")
const LS := preload("res://render/line_style.gd")
const BOARD := preload("res://render/board.gd")
const API := preload("res://rules/battle_api.gd")

var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "hex_grid_3317_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> bool:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: ", message)
	return ok


func _approx(a: float, b: float) -> bool:
	return absf(a - b) < 0.0001


func _run() -> void:
	# 1. Option B line_style.gd constants
	_check(_approx(LS.CORE_W, 0.22), "CORE_W is %.2f, want 0.22" % LS.CORE_W)
	_check(_approx(LS.CORE_PX, 1.15), "CORE_PX is %.2f, want 1.15" % LS.CORE_PX)
	_check(_approx(LS.CORE_MAX_PX, 3.5), "CORE_MAX_PX is %.2f, want 3.5" % LS.CORE_MAX_PX)
	_check(_approx(LS.GRID_W, 0.15), "GRID_W is %.2f, want 0.15" % LS.GRID_W)
	_check(_approx(LS.GRID_PX, 1.05), "GRID_PX is %.2f, want 1.05" % LS.GRID_PX)
	_check(_approx(LS.GRID_MAX_PX, 2.2), "GRID_MAX_PX is %.2f, want 2.2" % LS.GRID_MAX_PX)
	_check(_approx(LS.AA_K, 0.75), "AA_K is %.2f, want 0.75" % LS.AA_K)
	_check(_approx(LS.WIDEN_DIM, 0.35), "WIDEN_DIM is %.2f, want 0.35" % LS.WIDEN_DIM)
	_check(_approx(LS.GLOW_W, 1.0), "GLOW_W is %.2f, want 1.0" % LS.GLOW_W)
	_check(_approx(LS.GLOW_K, 0.18), "GLOW_K is %.2f, want 0.18" % LS.GLOW_K)

	# Neutral silver grid colours
	_check(LS.col("grid_holo").is_equal_approx(Color(0.76, 0.81, 0.88, 0.17)), "grid_holo is Option B neutral silver")
	_check(LS.col("grid_ghost").is_equal_approx(Color(0.74, 0.80, 0.88, 0.16)), "grid_ghost is Option B neutral silver")
	_check(LS.col("grid_tactical").is_equal_approx(Color(0.74, 0.79, 0.86, 0.18)), "grid_tactical is Option B neutral silver")

	# Shared GLSL exports GRID_PX and AA_K, and trims AA in ls_line2, QUAD_SHADER and MARK_SHADER
	_check(LS.GLSL.contains("LS_GRID_PX") and LS.GLSL.contains("LS_AA_K"), "LS.GLSL exports LS_GRID_PX and LS_AA_K")
	_check(LS.GLSL.contains("min(max(LS_GRID_W, LS_GRID_PX * fw), max(LS_GRID_MAX_PX, LS_GRID_PX) * fw)"), "ls_grid_w uses LS_GRID_PX floor and LS_GRID_MAX_PX ceiling")
	_check(LS.GLSL.contains("float aa = min(fw, LS_AA_K * px);"), "ls_line2 uses Euclidean AA_K clamp")
	_check(LS.QUAD_SHADER.contains("float aa = min(fw, LS_AA_K * px);"), "QUAD_SHADER uses Euclidean AA_K clamp")
	_check(LS.MARK_SHADER.contains("float aa = min(fw, LS_AA_K * px);"), "MARK_SHADER uses Euclidean AA_K clamp")

	# 2. Projection sign fix, analytical fragment AA, single-width shared edges, fade pool, no holo glint
	var rs: String = BOARD.RING_SHADER
	_check(rs.contains("abs(PROJECTION_MATRIX[1][1])"), "RING_SHADER guards negative Vulkan Forward+ PROJECTION_MATRIX[1][1]")
	_check(rs.contains("float px = ls_px(d);"), "RING_SHADER computes fragment Euclidean screen gradient ls_px(d)")
	_check(rs.contains("float hw = 0.5 * w;"), "RING_SHADER draws single-width shared plain edges (0.5 * w per hex)")
	_check(rs.contains("smoothstep(26.0, 86.0, distance(wp.xz, focus.xz))"), "RING_SHADER uses Option B 26..86 focus fade")
	_check(rs.contains("smoothstep(14.0, 46.0, distance(wp.xz, cursor.xz))"), "RING_SHADER uses Option B 14..46 cursor fade")
	_check(rs.contains("mix(0.72, 1.0, tick)"), "RING_SHADER uses Option B 0.72 edge floor")
	_check(not rs.contains("TIME"), "RING_SHADER has no moving holo glint")

	# 3. PR 3084 drop-line rule preserved
	var prev_always: bool = LS.always_drop
	LS.always_drop = false
	_check(LS.drop_k(0.0) == 0.0 and _approx(LS.drop_k(1.0), 1.0), "drop_k hides resting drop-lines and shows hovered/selected lines")
	LS.always_drop = true
	_check(_approx(LS.drop_k(0.0), 1.0), "always_drop brings back resting drop-lines")
	LS.always_drop = prev_always

	# 4. Single move rim and red TARGET_RING hover preservation on a real board
	var bsrc := FileAccess.get_file_as_string("res://scenes/battle/battle.gd")
	_check(not bsrc.contains("rings[k] = REACH_RING"), "battle.gd does not add REACH_RING on move hexes")
	_check(BOARD.TARGET_RING.is_equal_approx(LS.col("target")), "BOARD.TARGET_RING uses the shared target role")

	var api := API.new()
	var err := api.load_rules()
	if not _check(err.is_empty(), "rules loaded: " + err):
		_done()
		return
	api.new_battle_scenario("s1", 1001)
	var board := BOARD.new()
	root.add_child(board)
	await board.build(api)
	_check(board.cells.size() >= 4, "board built with at least 4 hexes (%d)" % board.cells.size())
	if board.cells.size() >= 4:
		var c0: Dictionary = board.cells[0]
		var c1: Dictionary = board.cells[1]
		var c2: Dictionary = board.cells[2]
		var c3: Dictionary = board.cells[3]
		var k0 := board.key(c0.q, c0.r)
		var k1 := board.key(c1.q, c1.r)
		var k2 := board.key(c2.q, c2.r)
		var k3 := board.key(c3.q, c3.r)
		var i0: int = board.index[k0]
		var i1: int = board.index[k1]
		var i2: int = board.index[k2]
		var i3: int = board.index[k3]
		# Even if a caller passes REACH_RING on style_over 1/2 hexes, board.gd suppresses the second rim.
		board.set_overlay(
			{k0: BOARD.REACH_FILL, k1: BOARD.REACH_HOT},
			{k0: BOARD.REACH_RING, k1: BOARD.REACH_RING, k2: BOARD.TARGET_RING},
			{k0: 1, k1: 2}
		)
		var s0 := board.ring_state(k0)
		var s1 := board.ring_state(k1)
		var s2 := board.ring_state(k2)
		var s3 := board.ring_state(k3)
		_check((s0["color"] as Color).a == 0.0 and _approx(float(s0["style"]), 0.0), "style_over 1 move hex draws no second RING_SHADER rim")
		_check((s1["color"] as Color).a == 0.0 and _approx(float(s1["style"]), 0.0), "style_over 2 move hex draws no second RING_SHADER rim")
		_check((s2["color"] as Color).is_equal_approx(BOARD.TARGET_RING) and _approx(float(s2["style"]), 1.0), "in-range enemy hex draws red TARGET_RING")
		_check((s3["color"] as Color).a > 0.0 and _approx(float(s3["style"]), 0.0), "plain hex keeps the neutral grid hairline")

		# Hovering an in-range enemy keeps TARGET_RING red instead of overwriting with ember HOVER_RING.
		board.set_hover(c2.q, c2.r)
		s2 = board.ring_state(k2)
		_check((s2["color"] as Color).is_equal_approx(BOARD.TARGET_RING) and _approx(float(s2["style"]), 1.0), "hovering an in-range enemy keeps TARGET_RING red")

		# Hovering a plain hex still draws ember HOVER_RING and leaves TARGET_RING red.
		board.set_hover(c3.q, c3.r)
		s3 = board.ring_state(k3)
		s2 = board.ring_state(k2)
		_check((s3["color"] as Color).is_equal_approx(BOARD.HOVER_RING) and _approx(float(s3["style"]), 1.0), "hovering a plain hex draws ember HOVER_RING")
		_check((s2["color"] as Color).is_equal_approx(BOARD.TARGET_RING), "leaving enemy hover keeps TARGET_RING red")

		# Hovering a move hex draws ember HOVER_RING while other move hexes keep a single rim.
		board.set_hover(c0.q, c0.r)
		s0 = board.ring_state(k0)
		s1 = board.ring_state(k1)
		_check((s0["color"] as Color).is_equal_approx(BOARD.HOVER_RING) and _approx(float(s0["style"]), 1.0), "hovering a move hex draws ember HOVER_RING")
		_check((s1["color"] as Color).a == 0.0 and _approx(float(s1["style"]), 0.0), "unhovered move hex keeps single rim without REACH_RING")

	board.free()
	_done()


func _done() -> void:
	print("hex_grid_3317_check: %s (%d checks, %d failures)" % ["PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)
