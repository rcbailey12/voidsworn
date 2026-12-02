extends SceneTree

const RIG := preload("res://render/camera_rig.gd")
const BATTLE := preload("res://scenes/battle/battle.tscn")
const API := preload("res://rules/battle_api.gd")
const SHIP := preload("res://render/ship_view.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const GUARD := preload("res://tools/ci/check_guard.gd")
var failures := 0


func _initialize() -> void:
	GUARD.arm(self, "big_moments_check")
	_run.call_deferred()


func _check(ok: bool, detail: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: " + detail)


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1920, 1080)
	root.add_child(viewport)
	var cam := RIG.new()
	viewport.add_child(cam)
	cam.set_process(false)
	cam.input_enabled = false
	cam.snap()
	_camera_checks(cam)
	_flash_checks(viewport, cam)
	viewport.free()
	await _overlay_checks()
	await _cut_in_checks()
	if failures == 0:
		print("PASS: shot framing, eased return, overlay restoration, cut-in callouts, skip clicks and counted death readability at camera 170")
	quit(0 if failures == 0 else 1)


func _camera_checks(cam: Camera3D) -> void:
	var source := Vector3(-34, 2, 0)
	var target := Vector3(34, 3, 12)
	var board_pose: Dictionary = cam.cut_pose()
	var shot_dir := (Vector3(target.x, 0, target.z) - Vector3(source.x, 0, source.z)).normalized()
	var chase: Dictionary = cam.shot_cut("lance", source, target, 14.5, 14.5, false)
	var torp: Dictionary = cam.shot_cut("torp", source, target, 14.5, 14.5, false)
	var broad: Dictionary = cam.shot_cut("volley", source, target, 21.0, 14.5, false)
	var impact: Dictionary = cam.impact_cut(target, 27.0, true, [], false)
	_check(chase == torp and chase != broad and broad != impact, "three distinct shot presets")
	_check(chase["r"] < source.distance_to(target) * 1.25 + 34.0 and impact["r"] < chase["r"], "close in on the hit and the death")
	_check(impact["t"] == target, "impact holds the victim instead of the midpoint")
	for pose in [chase, broad]:
		cam.enter_cut(pose)
		cam.snap()
		# The letterbox bars cover the top and bottom 9 percent of the screen.
		_check(cam.sees(source, 0.09) and cam.sees(target, 0.09), "keep both shot subjects inside the letterbox")
		var eye: Vector3 = cam.position - cam.t
		var shoulder := Vector3(eye.x, 0, eye.z).normalized().dot(shot_dir)
		_check(shoulder < (-0.75 if pose == chase else -0.30), "look from the attacker's shoulder")
	# Read the drawn pose before asking the camera to return (issue 2194).
	var cut_radius: float = cam._cr
	var cut_target: Vector3 = cam._ct
	cam.return_from_cut(board_pose)
	_check(cam._cr == cut_radius and cam._ct == cut_target and cam.t == board_pose["t"],
		"return changes the desired pose before changing the drawn pose")
	cam._process(RIG.CUT_RETURN_S * 0.25)
	var early: float = cam._cr
	cam._process(RIG.CUT_RETURN_S * 0.5)
	var late: float = cam._cr
	_check(cut_radius < early and early < late and late < float(board_pose["r"]) and cam._ct != cut_target, "return stays continuous")
	cam._process(RIG.CUT_RETURN_S * 0.25)
	_check(is_equal_approx(cam._cr, board_pose["r"]) and cam._ct == board_pose["t"] and cam.cut_pose() == board_pose, "return restores the board exactly")
	var wrapped := chase.duplicate()
	wrapped["a"] = float(board_pose["a"]) + TAU - 0.3
	for input in ["orbit", "pan", "zoom"]:
		cam.enter_cut(wrapped)
		cam.snap()
		cam.return_from_cut(board_pose)
		match input:
			"orbit": cam.orbit(12.0, 3.0)
			"pan": cam.pan_by(24.0, 12.0)
			"zoom": cam.zoom_at(Vector2(960, 540), 0.9)
		_check(cam._cut_return_elapsed == RIG.CUT_RETURN_S and cam.cut_pose() != board_pose,
			"%s interrupts the return and changes the board pose" % input)
		var azimuth: float = cam._ca
		cam._process(1.0 / 60.0)
		_check(absf(cam._ca - azimuth) < 0.1, "%s takes the short route from a wrapped cut heading" % input)
	cam.enter_cut(board_pose)
	cam.snap()
	var calm: Dictionary = cam.shot_cut("torp", source, target, 14.5, 14.5, true)
	_check(calm["a"] == cam._ca and calm["b"] == cam._cb, "reduce motion keeps the current orbit")
	var quarter: Dictionary = cam.impact_cut(target, 27.0, true, [], false)
	cam.enter_cut(quarter)
	cam.snap()
	var blocked_at: Vector3 = cam.position.lerp(target, 0.62)
	var clear_quarter: Dictionary = cam.impact_cut(target, 27.0, true, [[blocked_at, 10.0]], false)
	_check(not is_equal_approx(quarter["a"], clear_quarter["a"]), "choose a quarter with a clear line to the dying ship")
	cam.enter_cut(board_pose)
	cam.snap()


func _flash_checks(viewport: SubViewport, cam: Camera3D) -> void:
	var fx := FX.new()
	fx.manual = true
	viewport.add_child(fx)
	fx.setup({"camera": cam, "quality": "low", "reduce_flashing": false, "shake": 0.0, "unit": 1.0, "seed": 11})
	fx.flash_area_logging = true
	var rings = fx.pools["rng"]
	var p := Vector3.ZERO
	var tint := Color(0.9, 0.7, 0.6)
	var bands := ["small", "small", "capital", "capital"]
	for i in bands.size():
		fx.now = 0.20 * i
		var lev0 := fx._lev.size()
		DEATH._core_flash(fx, p, 2.0, 70.0, tint, null, Vector3.ZERO, null, bands[i])
		var added := fx._lev.size() - lev0
		var ev: Array = fx._lev.back() if added > 0 else []
		var want_bright := i < 3
		_check(added == 1 and is_equal_approx(float(ev[6]), float(DEATH.CORE_LIGHT_REACH[bands[i]]))
			and (int(ev[5]) == 0 and bool(ev[7]) if want_bright else int(ev[5]) == 3),
			"core %d (%s) emits its own %s core light at tier reach" % [i, bands[i], "bright" if want_bright else "soft"])
	_check(fx.flash_log.size() == 3, "two routine cores plus one hero core, never a fourth bright core")
	_check(rings.emitted == 0, "no core of any tier emits a circular front ring (R518)")
	var cards := _core_cards(fx)
	_check(cards.size() == 4, "the fourth core has a soft picture")
	for i in cards.size():
		var mat := cards[i]
		var floor_px := float(mat.get_shader_parameter("read_pixels"))
		var life := float(mat.get_shader_parameter("lifetime"))
		var bright := float(mat.get_shader_parameter("soft_flash")) == 0.0
		var expected_floor := float(DEATH.CORE_READ_PX[bands[i]]) * (DEATH.REACTOR_FLASH_SCALE if bands[i] == "capital" else 1.0)
		_check(is_equal_approx(floor_px, expected_floor) and life <= 0.70, "post-calibration core floor and flame cap")
		_check(bright == (i < 3) and (not bright or life <= 0.25), "refusal softens the core, bright phase stays short")
		_check(float(mat.get_shader_parameter("fac_smoke")) == (0.0 if bands[i] == "capital" else 1.0),
			"the capital core picture keeps the hot cell without its baked soot")
	for band in DEATH.CORE_READ_PX:
		fx.now += 1.0
		var first: int = fx.flash_area_log.size()
		var lev0 := fx._lev.size()
		DEATH._core_flash(fx, p, 2.0, 70.0, tint, null, Vector3.ZERO, null, band)
		var ev: Array = fx._lev.back() if fx._lev.size() > lev0 else []
		_check(fx._lev.size() == lev0 + 1 and is_equal_approx(float(ev[6]), float(DEATH.CORE_LIGHT_REACH[band])) and bool(ev[7]),
			"the %s bright core emits its own booked core light" % band)
		var mat := _core_cards(fx).back() as ShaderMaterial
		var px := float(mat.get_shader_parameter("min_pixels"))
		var extent := float(mat.get_shader_parameter("extent"))
		var read_px := float(mat.get_shader_parameter("read_pixels"))
		var divisor := float(mat.get_shader_parameter("size_divisor"))
		var expected: float = fx._flash_disc(p, extent, maxf(px, read_px * divisor))[2]
		_check(fx.flash_area_log[first][6] == 1 and is_equal_approx(float(fx.flash_area_log[first][3]), expected),
			"M1: the %s bright core books its full screen diameter, including bloom on the read floor" % band)
	# R518 (issue 2669): no death tier emits a circular front ring; core flash cards and lights stay.
	_check(rings.emitted == 0 and rings.pending.is_empty(),
		"no death tier emits a circular front ring")
	fx.reduce_flashing = true
	fx.now += 1.0
	var counted := fx.flash_log.size()
	var ring_count: int = rings.emitted
	var lev_calm0 := fx._lev.size()
	DEATH._core_flash(fx, p, 2.0, 70.0, tint, null, Vector3.ZERO, null, "capital")
	cards = _core_cards(fx)
	_check(fx.flash_log.size() == counted and rings.emitted == ring_count and cards.back().get_shader_parameter("soft_flash") == 1.0
		and fx._lev.size() == lev_calm0 + 1 and int(fx._lev.back()[5]) == 3 and is_equal_approx(float(fx._lev.back()[6]), float(DEATH.CORE_LIGHT_REACH["capital"])),
		"reduce flashing keeps the soft capital core and soft core light without a ring or an extra counted flash")
	FX.clear_static()


func _core_cards(fx: Node) -> Array[ShaderMaterial]:
	var mats: Array[ShaderMaterial] = []
	for node in fx.get_children():
		if node is MeshInstance3D and node.get_meta("fx_picture_kind", "") == "flash":
			mats.append(node.material_override)
	return mats


func _overlay_checks() -> void:
	var battle = BATTLE.instantiate()
	battle.external = true
	root.add_child(battle)
	battle.set_process(false)
	var ship := SHIP.new()
	battle.add_child(ship)
	ship.set_process(false)
	ship._ring()
	ship.set_marker(true)
	ship.set_selected(true)
	ship.set_band(3.0)
	var drop_alpha := ship.drop_dot_color().a
	var ring_mat := ship.ring.material_override as ShaderMaterial
	_check(_mark_alpha_blend(ring_mat) and ship.drop.visible, "the board starts with alpha rings and a visible drop-line")
	var blockers := Node3D.new()
	battle.board.add_child(blockers)
	battle.board.blocker_highlights = blockers
	battle.board.show_blockers([{"q": 0, "r": 0}])
	battle.views["probe"] = ship
	battle._cine_frame("probe", "probe")
	battle._step_cut_overlays(0.08)
	_check(is_equal_approx(battle.hud.plates_root.modulate.a, 0.5), "ship names fade during the cut")
	var drop_col: Color = ship.drop.material_override.get_shader_parameter("col")
	_check(ship.drop.visible and ship.drop_dot.visible and is_equal_approx(drop_col.a, drop_alpha * 0.5)
		and is_equal_approx(ship.drop_dot_color().a, drop_alpha * 0.5), "drop-line and dot fade together")
	battle._step_cut_overlays(0.10)
	battle.hud.show_tip("blocked", Vector2.ZERO)
	_check(battle.board.cut_overlay_alpha == 0.0 and not battle.hud.tip.visible, "grid and hover text stay out during the cut")
	_check(ship.ring_color().a == 0.0 and ship.marker_color().a == 0.0, "rings fade to zero")
	_check(not ship.drop.visible and not ship.drop_dot.visible and not blockers.visible, "the cut hides altitude and blocker overlays")
	_check(ship.ring.material_override == ring_mat and _mark_alpha_blend(ring_mat), "fading does not change the ring pipeline")
	ship.ring.visible = false   # a death while the cut is holding must not resurrect the selection ring on return
	battle._cine_release()
	battle._step_cut_overlays(0.70)
	_check(battle.board.cut_overlay_alpha == 1.0 and battle.hud.plates_root.modulate.a == 1.0 and not ship.ring.visible
		and is_equal_approx(ship.marker_color().a, 0.85), "board state restores without reviving dead rings")
	_check(ship.drop.visible and ship.drop_dot.visible and blockers.visible
		and is_equal_approx(ship.drop_dot_color().a, drop_alpha), "the board brings back the live drop and blocker overlays")
	_check(ship.ring.material_override == ring_mat and _mark_alpha_blend(ring_mat), "the ring stays on the same pipeline after the cut")
	battle.queue_free()
	await process_frame


# issue 2464: the rings are drawn by the shared marker shader (render/line_style.gd), alpha blended as before
func _mark_alpha_blend(m: ShaderMaterial) -> bool:
	return m != null and m.shader != null and m.shader.code.find("blend_mix") >= 0


# The 2194 callout and skip regressions do not depend on how ST-A draws its plates.
func _cut_in_checks() -> void:
	var battle = BATTLE.instantiate()
	battle.external = true
	root.add_child(battle)
	battle.set_process(false)
	battle.cam.set_process(false)
	for id in ["att", "tgt"]:
		var ship := SHIP.new()
		ship.position = Vector3(-24.0 if id == "att" else 24.0, 0.0, 0.0)
		battle.add_child(ship)
		ship.set_process(false)
		battle.views[id] = ship
	battle.cam.snap()
	_check_impact_fallbacks(battle)
	for kind in ["lance", "torp"]:
		battle._cine_frame("att", "tgt", kind)
		battle.cam.snap()
		battle._step_cut_overlays(0.20)
		var labels: Array[Label] = []
		for caption in ["Miss", "Critical", "-8 shield"]:
			battle._float("tgt", caption, Color.WHITE)
			labels.append(battle.floats[-1]["lbl"])
		battle._float_step(0.0)
		for lbl in labels:
			_check(lbl.get_parent() == battle.hud.floats_root and lbl.is_visible_in_tree()
				and is_equal_approx(lbl.modulate.a, 1.0), "%s stays readable during %s" % [lbl.text, kind])
		battle._float_step(1.1)
		for lbl in labels:
			_check(is_equal_approx(lbl.modulate.a, 0.5), "%s fades once during %s" % [lbl.text, kind])
		battle._float_step(0.6)
		_check(battle.floats.is_empty(), "%s callouts expire on time" % kind)
		battle._cine_release()

	battle.api = API.new()
	battle.hud.ledger.hide()
	battle.hud.log_panel.hide()
	battle.cam.input_enabled = true
	for button in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		battle._kill_frame("tgt", "att")
		battle.cam.snap()
		battle.kill_hold_until = battle.game_t + 5.0
		var press := InputEventMouseButton.new()
		press.button_index = button
		press.pressed = true
		press.position = Vector2(760, 500)
		_check(not battle.hud.over_ui(press.position), "the skip click is on the board")
		battle._unhandled_input(press)
		_check(battle.kill_hold_until < 0.0, "the skip click ends the kill hold")
		_check(battle.cam._drag == 0 and not battle._board_press, "the skip click starts no camera or board gesture")
		var held_a: float = battle.cam.a
		var held_t: Vector3 = battle.cam.t
		var motion := InputEventMouseMotion.new()
		motion.relative = Vector2(20, 4)
		battle.cam.handle_input(motion)
		_check(battle.cam.a == held_a and battle.cam.t == held_t and battle.cam._cut_return_elapsed < RIG.CUT_RETURN_S,
			"motion after the skip click leaves the smooth return running")
		# Reset gesture state so one failing button cannot affect the other case.
		press.pressed = false
		battle._input(press)
		battle._board_release = false
	battle.queue_free()
	await process_frame


func _check_impact_fallbacks(battle) -> void:
	var cam: Camera3D = battle.cam
	var victim: SHIP = battle.views["tgt"]
	var target := victim.visual_position()
	var board_pose: Dictionary = cam.cut_pose()
	var preferred: Dictionary = cam.impact_cut(target, victim.L, victim.L >= 20.0, [], false)
	var a: float = preferred["a"]
	var b: float = preferred["b"]
	var eye := target + Vector3(cos(a) * sin(b), cos(b), -sin(a) * sin(b)) * float(preferred["r"])
	var blocker := SHIP.new()
	blocker.position = eye.lerp(target, 0.45)
	blocker.L = 10.0
	battle.add_child(blocker)
	battle.views["blocker"] = blocker
	for kind in ["kill", "nova"]:
		battle._cine_frame("att", "tgt", kind)
		_check(not is_equal_approx(cam.a, a), "%s shot cut avoids a hull in its preferred quarter" % kind)
		battle._cine_release()
		cam.enter_cut(board_pose)
		cam.snap()
	var attacker: SHIP = battle.views["att"]
	var original := attacker.global_position
	attacker.global_position += target - attacker.visual_position() + Vector3(0.005, 2.0, 0.0)
	for source_id in ["tgt", "att"]:
		battle._cine_frame(source_id, "tgt", "volley")
		_check(not is_equal_approx(cam.a, a), "short volley from %s avoids a hull in its preferred quarter" % source_id)
		battle._cine_release()
		cam.enter_cut(board_pose)
		cam.snap()
	attacker.global_position = original
	battle.views.erase("blocker")
	blocker.free()
