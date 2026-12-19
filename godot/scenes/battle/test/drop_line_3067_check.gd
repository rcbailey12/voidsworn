extends SceneTree
# Issue 3067 (R554, Ryan Dec 6 2026; RULEBOOK 7.10): the probe for hover-only drop-lines, in the real battle scene.
# Counts the drop-lines and anchor dots drawn under raised hulls and wings:
#   at rest (nothing hovered or selected) 0 are drawn;
#   while the player plans the ship that is up (selected, then a move planned on its ghost), only that ship's;
#   while the pointer is on a raised hull, only that hull's (plus the planning ship's);
#   Z's full tactical grid still toggles both ways and adds no drop-lines;
#   the "Always show height lines" setting (off by default) shows every resting line, and off hides them again.
# Also checks the quiet grid: the plain grid draws at GRID_W outside the tactical view, fainter than before.
# Headless, placeholder hulls (the same battle the other battle checks boot).
const BattleScene = preload("res://scenes/battle/battle.tscn")
const LS := preload("res://render/line_style.gd")
const BL := preload("res://world/board_look.gd")
var b
var fails := 0
var checks := 0


func _init() -> void:
	_run.call_deferred()


func _check(ok: bool, m: String) -> void:
	checks += 1
	if not ok:
		fails += 1
		printerr("DROP3067 FAIL: ", m)


func _idle() -> bool:
	return b.api != null and not b.warming and not b.busy and not b.thinking and b.batches.is_empty() and b.api.phase == "player"


# every live view that has a drop-line built (an off-plane hull or wing)
func _raised() -> Array:
	var out: Array = []
	for id in b.views:
		var sv = b.views[id]
		if is_instance_valid(sv) and sv.drop != null and not sv.dead and not sv.wreck and sv.visible:
			out.append(str(id))
	out.sort()
	return out


# the views drawing a drop-line or an anchor dot now
func _shown() -> Array:
	var out: Array = []
	for id in b.views:
		var sv = b.views[id]
		if not is_instance_valid(sv) or sv.drop == null:
			continue
		if sv.drop.visible or (sv.drop_dot != null and sv.drop_dot.visible):
			out.append(str(id))
	out.sort()
	return out


# let the eased hover strength settle (5 per second), then draw once
func _settle() -> void:
	for i in 3:
		await process_frame
	for id in b.views:
		var sv = b.views[id]
		if is_instance_valid(sv) and sv.drop != null:
			sv._drop_step(1.0)


# wait until no rules worker owns the battle (the threat map after a turn starts), so a UI refresh is not skipped
func _rules_free() -> void:
	for i in 900:
		if not b.thinking and not b._worker_owns_rules() and b._threat_tid < 0 and b._threat_current():
			return
		await process_frame


func _away() -> void:
	# a pointer far off the board: no unit under it
	b._on_hover(Vector2(2.0, 2.0))
	if b._hover_uid != "":
		b._on_hover(Vector2(-4000.0, -4000.0))


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	root.content_scale_size = Vector2i.ZERO
	await process_frame
	b = BattleScene.instantiate()
	b.tips_off = true
	root.add_child(b)
	var t0 := Time.get_ticks_msec()
	while not _idle() and Time.get_ticks_msec() - t0 < 120000:
		await process_frame
	if not _idle():
		_check(false, "battle never reached the player's turn")
		_done()
		return
	await _rules_free()
	# Issue 4025: this open formation no longer supplies random off-plane escorts.
	# Give two real views explicit clearance offsets to exercise every line state.
	var lifted := 0
	for u in b.V["units"]:
		if u["side"] == "player" and not u["dead"] and b._usable(u):
			b.views[u["id"]].set_band(3.0 if lifted == 0 else -3.0)
			lifted += 1
			if lifted == 2:
				break
	b._refresh_ui()
	var raised := _raised()
	print("[drop3067] raised hulls and wings with a drop-line built: %d %s" % [raised.size(), str(raised)])
	_check(raised.size() >= 2, "the test battle has at least two raised hulls or wings to probe (%d)" % raised.size())
	_away()
	await _settle()

	# 1. planning at the turn's start: only the ship that is up
	var up := str(b.sel)
	var want: Array = [up] if raised.has(up) else []
	print("[drop3067] turn start, %s is up: drawn %s" % [up, str(_shown())])
	_check(_shown() == want, "at the turn's start only the ship that is up shows its line (%s, want %s)" % [str(_shown()), str(want)])

	# 2. rest: nothing selected or hovered
	await _rules_free()
	b.sel = ""
	b._refresh_ui()
	_away()
	await _settle()
	print("[drop3067] at rest: drawn %d of %d" % [_shown().size(), raised.size()])
	_check(_shown().is_empty(), "at rest no drop-line or anchor dot is drawn (%s)" % str(_shown()))

	# 3. hover each raised hull or wing in turn: only it shows
	var cam: Camera3D = b.cam
	var cam_t0: Vector3 = cam.t
	var hovered := 0
	for id in raised:
		var sv = b.views[id]
		var p: Vector2 = cam.unproject_position(sv.visual_position())
		if b.hud.over_ui(p):
			# Issue 4128 (#011): _on_hover ignores points covered by HUD panels; frame the ship into open board space.
			cam.t = sv.visual_position()
			cam.snap()
			p = cam.unproject_position(sv.visual_position())
		_check(not b.hud.over_ui(p), "framed %s point %s is clear of HUD panels" % [id, str(p)])
		b._on_hover(p)
		if str(b._hover_uid) != id:
			print("[drop3067] pointer on %s picked %s, skipped" % [id, str(b._hover_uid)])
			_away()
			continue
		await _settle()
		hovered += 1
		_check(_shown() == [id], "hovering %s shows only its line (%s)" % [id, str(_shown())])
		var col: Color = sv.drop_dot_color()
		_check(col.a > 0.4, "the hovered line shows at full strength (%.2f)" % col.a)
		_away()
		await _settle()
		_check(_shown().is_empty(), "moving off %s hides its line again (%s)" % [id, str(_shown())])
	cam.t = cam_t0
	cam.snap()
	print("[drop3067] hovered %d raised views through the real pointer pick" % hovered)
	_check(hovered >= 1, "at least one raised view hovered through the real pointer pick")

	# 4. select a raised player ship (the ship that is up), then plan its move on the ghost
	var pick := ""
	for id in raised:
		var u: Dictionary = b.VU.get(id, {})
		if str(u.get("side", "")) == "player" and not bool(u.get("squadron", false)) and b._usable(u):
			pick = id
			break
	if pick == "":
		print("[drop3067] no usable raised player ship: selection and planning use the first usable ship")
		for u in b.V["units"]:
			if u["side"] == "player" and not u["dead"] and b._usable(u):
				pick = str(u["id"])
				break
	await _rules_free()
	b.select(pick)
	await _rules_free()
	b._refresh_ui()
	_away()
	await _settle()
	var want_sel: Array = [pick] if raised.has(pick) else []
	_check(_shown() == want_sel, "selecting %s shows only its line (%s, want %s)" % [pick, str(_shown()), str(want_sel)])
	if b.reach_map.is_empty():
		b._update_reach()
	var hk := ""
	for k in b.reach_map:
		var kp: PackedStringArray = str(k).split(",")
		if b._unit_at(int(kp[0]), int(kp[1])).is_empty() and Vector2i(int(kp[0]), int(kp[1])) != Vector2i(int(b.VU[pick]["q"]), int(b.VU[pick]["r"])):
			hk = str(k)
			break
	if hk != "":
		var kp: PackedStringArray = hk.split(",")
		await _rules_free()
		b.hover = Vector2i(int(kp[0]), int(kp[1]))   # the click lands on the blue hex (as plan_commit_check clicks one)
		b._on_click()
		await _settle()
		_check(b.plan != null, "a click on a blue hex plans the move on the ghost")
		_check(_shown() == want_sel, "while %s's move is planned only its line shows (%s)" % [pick, str(_shown())])
		print("[drop3067] planning %s to %s: drawn %s" % [pick, hk, str(_shown())])
	else:
		print("[drop3067] no empty reach hex for %s: planning step skipped" % pick)

	# 5. Z's tactical grid still works both ways and adds no drop-lines; the plain grid is quiet outside it
	var rm := b.board.rings.material_override as ShaderMaterial
	var was: bool = BL.tactical
	b.board.toggle_tactical_grid()
	await _settle()
	_check(BL.tactical != was and int(rm.get_shader_parameter("mode")) == (3 if BL.tactical else 1), "Z brings up the full tactical grid")
	_check(_shown() == want_sel, "the tactical grid adds no drop-lines (%s)" % str(_shown()))
	b.board.toggle_tactical_grid()
	await _settle()
	_check(BL.tactical == was and int(rm.get_shader_parameter("mode")) == 1, "Z puts the normal view back")
	_check(LS.GRID_W < LS.CORE_W and LS.col("grid_holo").a < 0.2, "the plain grid is thinner (%.2f) and fainter (%.2f) than before" % [LS.GRID_W, LS.col("grid_holo").a])
	_check(b.board.RING_SHADER.contains("ls_grid_w(") and b.board.RING_SHADER.contains("mode != 3"), "the ring shader draws the plain grid at the quiet width outside the tactical view")
	# Neon look r1 on 98b269fc: PROJECTION_MATRIX[1][1] is negative under Vulkan Forward+; without abs every ring width went
	# negative and each ring drew inside out (~14 px bars at cam 170)
	_check(b.board.RING_SHADER.contains("abs(PROJECTION_MATRIX[1][1])"), "the ring shader's pixel size ignores the projection's sign")
	_check(LS.GRID_MAX_PX < LS.CORE_MAX_PX and LS.GLSL.contains("LS_GRID_MAX_PX"), "the plain grid has a lower pixel ceiling up close (%.1f px)" % LS.GRID_MAX_PX)

	# 6. Neon on PR 3084: the "Always show height lines" setting (off by default) brings every resting line back
	var title_rows: Array = []
	for sec in preload("res://main/title.gd").SETTINGS_LAYOUT:
		for item in sec[2]:
			title_rows.append(str(item[1]) + "|" + str(item[2]) + "|" + str(item[0]))
	_check("Height lines|height_lines_always|choice" in title_rows, "Settings lists the Height lines choice (On hover / Always)")
	_check(str(preload("res://main/title.gd").SETTINGS_CHOICES.get("height_lines_always", [[null]])[0][0]) == "false", "Height lines defaults to On hover")
	_check(not LS.always_drop, "height lines start hover only")
	# the planned move (step 4) can hand the battle to the rules worker; a refresh made then is skipped and the
	# planned ship stays selected, so wait for it as step 2 does (CI 47710059871 caught x04 still selected)
	await _rules_free()
	b._plan_clear()
	await _rules_free()
	b.sel = ""
	b._refresh_ui()
	_away()
	await _settle()
	_check(_shown().is_empty(), "back at rest before the setting goes on (%s, sel '%s')" % [str(_shown()), str(b.sel)])
	LS.always_drop = true
	await _settle()
	var all_raised := _raised()
	_check(_shown() == all_raised and all_raised.size() >= 2, "with the setting on every raised hull and wing shows its line at rest (%s of %s)" % [str(_shown()), str(all_raised)])
	LS.always_drop = false
	await _settle()
	_check(_shown().is_empty(), "turning it off hides them again at rest (%s, sel '%s', hover '%s')" % [str(_shown()), str(b.sel), str(b._hover_uid)])
	_done()


func _done() -> void:
	print("DROP3067 %s: %d checks, %d failures" % ["PASS" if fails == 0 else "FAIL", checks, fails])
	if b != null and is_instance_valid(b):
		b.queue_free()
	await process_frame
	quit(1 if fails > 0 else 0)
