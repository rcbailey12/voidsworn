extends SceneTree
## Issue 4129 (Phase 1D): headless verification for underground camera pivot lock (#022 half 1)
## and unified battle CameraDirector (#028):
##   1. camera_rig.gd keep_clear(), pan_by(), zoom_at(), focus(), glide(), return_from_cut()
##      strictly preserve target.y == 0.0 across repeated pans/zooms/focuses (never ratcheting underground).
##   2. CameraDirector priority arbitration: USER_MANUAL > KILL_BOSS > ARRIVAL > SHOT_CUT > FOLLOW.
##   3. Manual camera input immediately yields automated cuts and enforces user-respect cooldown.
##   4. Per-activation and per-turn routine cut-in budgets plus minimum cooldown between routine shot cuts.
##   5. Outcome gating: 100%-PD-intercepted torpedoes and all-miss routine volleys never trigger shot cuts;
##      meaningful hits, kills, and bursts that deal damage still pass.
##   6. Shot-chain coalescing: same ship firing consecutive weapons holds (same target) or reframes calmly
##      (different target) without aborting return_from_cut() mid-spin.
##   7. Flagship exemption removed in battle.gd _routine_shot_camera: brisk_camera and K skip routine
##      flagship shot cuts too.
## Run: godot --headless --path godot --script res://render/test/camera_director_4129_check.gd

const GUARD := preload("res://tools/ci/check_guard.gd")
const RIG := preload("res://render/camera_rig.gd")
const DIRECTOR := preload("res://render/camera_director.gd")
const BATTLE := preload("res://scenes/battle/battle.tscn")
const StaticCaches := preload("res://render/static_caches.gd")

var fails := 0


func _init() -> void:
	GUARD.arm(self, "camera_director_4129_check", 90.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	print(("PASS: " if ok else "FAIL: ") + msg)
	if not ok:
		fails += 1


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	_check_pivot_lock()
	_check_director_unit()
	await _check_battle_integration()
	StaticCaches.clear_all()
	print("camera_director_4129_check: %s (%d failed)" % ["PASS" if fails == 0 else "FAIL", fails])
	quit(0 if fails == 0 else 1)


func _check_pivot_lock() -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(1920, 1080)
	root.add_child(vp)
	var cam := RIG.new()
	vp.add_child(cam)
	cam.set_process(false)
	cam.input_enabled = false
	cam.home = Vector3(12.0, 0.0, -8.0)
	cam.reset_view()
	cam.snap()

	var area := Rect2(Vector2(20, 60), Vector2(1880, 960))
	var covers: Array[Rect2] = [
		Rect2(Vector2(0, 760), Vector2(1920, 320)),
		Rect2(Vector2(1420, 60), Vector2(500, 700)),
	]
	var regions := RIG.clear_regions(area, covers)
	var board_pose := cam.cut_pose()

	# Repeatedly push subjects hidden behind the bottom HUD shelf (the exact Turn 1-4 Playtest 6 trigger).
	# keep_clear never changes t.y downward or lets it sink below 0.0; focus/glide preserve positive hull lift
	# while clamping negative y to 0.0.
	var min_y := 0.0
	var lift_preserved := true
	for step in 24:
		var occluded_pt := cam.project_position(Vector2(500.0 + float(step) * 18.0, 920.0), cam.r)
		var other_pt := cam.project_position(Vector2(1620.0, 420.0), cam.r)
		var y_before := maxf(cam.t.y, 0.0)
		cam.keep_clear(occluded_pt, other_pt, regions)
		cam.snap()
		if not is_equal_approx(cam.t.y, y_before):
			lift_preserved = false
		min_y = minf(min_y, cam.t.y)
		cam.pan_by(18.0 if step % 2 == 0 else -14.0, 12.0)
		cam.zoom_at(Vector2(960.0, 540.0), 0.92 if step % 2 == 0 else 1.08)
		cam.focus(Vector3(float(step) * 4.0, 6.5, -float(step) * 2.0))
		if not is_equal_approx(cam.t.y, 6.5):
			lift_preserved = false
		cam.glide(Vector3(-float(step) * 3.0, -9.2, float(step) * 2.5), 0.8)
		if not is_equal_approx(cam.t.y, 0.0):
			lift_preserved = false
		cam.snap()
		min_y = minf(min_y, cam.t.y)

	_check(min_y >= -1e-5 and lift_preserved,
		"pivot lock: t.y never sinks below 0.0 across 24 keep_clear/pan/zoom/focus/glide passes and preserves positive lift (min_y=%.6f)" % min_y)

	# Verify keep_clear still actually clears an occluded subject on screen while keeping t.y == 0.0.
	cam.reset_view()
	cam.snap()
	var shelf_subject := cam.project_position(Vector2(760.0, 940.0), cam.r)
	_check(not cam.sees_clear(shelf_subject, regions), "pivot lock: subject starts occluded by bottom shelf")
	cam.keep_clear(shelf_subject, Vector3.INF, regions)
	cam.snap()
	_check(cam.sees_clear(shelf_subject, regions) and is_equal_approx(cam.t.y, 0.0),
		"pivot lock: horizontal keep_clear clears the bottom shelf while keeping t.y == 0.0 (y=%.6f)" % cam.t.y)

	# Positive ship height (hull_lift > 0) stays intact on focus/glide/keep_clear, while negative y clamps to 0.0.
	cam.focus(Vector3(10.0, 4.25, -6.0))
	var focus_y := cam.t.y
	cam.glide(Vector3(14.0, 3.75, -8.0), 0.5)
	var glide_y := cam.t.y
	cam.keep_clear(shelf_subject, Vector3.INF, regions)
	var after_clear_y := cam.t.y
	cam.focus(Vector3(10.0, -5.0, -6.0))
	var neg_focus_y := cam.t.y
	_check(is_equal_approx(focus_y, 4.25) and is_equal_approx(glide_y, 3.75)
		and is_equal_approx(after_clear_y, 3.75) and is_equal_approx(neg_focus_y, 0.0),
		"pivot lock: positive hull_lift preserved (focus=%.2f glide=%.2f keep_clear=%.2f) and negative clamped (%.2f)" % [focus_y, glide_y, after_clear_y, neg_focus_y])

	# Focus cut into an elevated target, then return_from_cut restores exact y == 0.0 board pose.
	cam.enter_cut(cam.impact_cut(Vector3(24.0, 5.5, -12.0), 18.0, false, [], false))
	cam.snap()
	cam.return_from_cut(board_pose)
	cam._process(RIG.CUT_RETURN_S)
	_check(is_equal_approx(cam.t.y, 0.0) and is_equal_approx(cam._ct.y, 0.0),
		"pivot lock: return_from_cut restores t.y == 0.0 and _ct.y == 0.0")

	# Verify manual_input signal fires on manual camera input.
	var manual_hits := [0]
	cam.manual_input.connect(func() -> void: manual_hits[0] += 1)
	cam.pan_by(10.0, 0.0)
	cam.orbit(12.0, 2.0)
	cam.zoom_at(Vector2(960.0, 540.0), 0.9)
	_check(manual_hits[0] == 3, "pivot lock: manual_input signal emitted on pan, orbit and zoom (%d)" % manual_hits[0])

	vp.free()


func _check_director_unit() -> void:
	var d := DIRECTOR.new()
	d.begin_round(1)
	d.begin_activation("e1", "enemy")

	# 1. Priority ladder: USER_MANUAL > KILL_BOSS > ARRIVAL > SHOT_CUT > FOLLOW
	_check(int(DIRECTOR.Priority.USER_MANUAL) > int(DIRECTOR.Priority.KILL_BOSS)
		and int(DIRECTOR.Priority.KILL_BOSS) > int(DIRECTOR.Priority.ARRIVAL)
		and int(DIRECTOR.Priority.ARRIVAL) > int(DIRECTOR.Priority.SHOT_CUT)
		and int(DIRECTOR.Priority.SHOT_CUT) > int(DIRECTOR.Priority.FOLLOW),
		"director: strict priority ordering USER_MANUAL > KILL_BOSS > ARRIVAL > SHOT_CUT > FOLLOW")

	# FOLLOW acquires from NONE; SHOT_CUT preempts FOLLOW; ARRIVAL preempts SHOT_CUT; KILL_BOSS preempts ARRIVAL.
	_check(d.request_follow("e1", 10.0), "director: FOLLOW acquires when idle")
	var m1 := d.request_shot_cut("lance", "e1", "p1", 10.5, [true], 0, [{"shield": 4, "hull": 8}], false, false, true)
	_check(m1 == "enter" and d.active_priority == DIRECTOR.Priority.SHOT_CUT, "director: SHOT_CUT preempts FOLLOW")
	_check(not d.request_follow("e2", 10.6), "director: FOLLOW denied while SHOT_CUT owns camera")
	_check(d.request_arrival(10.7), "director: ARRIVAL preempts SHOT_CUT")
	_check(d.request_shot_cut("torp", "e2", "p1", 10.8, [true], 0, [{"shield": 0, "hull": 12}], false, false, true) == "deny",
		"director: SHOT_CUT denied while ARRIVAL owns camera")
	_check(d.request_kill_boss(10.9, "boss"), "director: KILL_BOSS preempts ARRIVAL")
	_check(not d.request_arrival(11.0), "director: ARRIVAL denied while KILL_BOSS owns camera")

	# USER_MANUAL preempts everything and enforces user-respect cooldown.
	d.notify_manual(12.0)
	_check(d.manual_active(12.5) and not d.request_follow("e2", 12.5) and not d.request_arrival(12.5)
		and not d.request_kill_boss(12.5, "boss")
		and d.request_shot_cut("lance", "e2", "p1", 12.5, [true], 0, [{"shield": 0, "hull": 10}], false, false, true) == "deny",
		"director: USER_MANUAL blocks FOLLOW, SHOT_CUT, ARRIVAL and KILL_BOSS during cooldown")
	_check(not d.manual_active(12.0 + DIRECTOR.USER_COOLDOWN_S + 0.1)
		and d.request_follow("e2", 12.0 + DIRECTOR.USER_COOLDOWN_S + 0.1),
		"director: automated camera resumes cleanly once user-respect cooldown expires")

	# 2. Outcome gating: 100%-PD-intercepted torpedoes and all-miss routine volleys never cut in.
	_check(not DIRECTOR.shot_outcome_allows_cut("torp", [false, false], 2, [], false, false),
		"outcome gate: 100%-PD-intercepted torpedo salvo denied")
	_check(not DIRECTOR.shot_outcome_allows_cut("lance", [false], 0, [], false, false),
		"outcome gate: all-miss routine lance denied")
	_check(not DIRECTOR.shot_outcome_allows_cut("volley", [false, false, false], 0, [], false, false),
		"outcome gate: all-miss routine battery volley denied")
	_check(DIRECTOR.shot_outcome_allows_cut("torp", [false, true], 1, [{"shield": 0, "hull": 18}], false, false),
		"outcome gate: partially intercepted torpedo salvo that lands a hit is allowed")
	_check(DIRECTOR.shot_outcome_allows_cut("torp", [false], 0, [{"shield": 0, "hull": 6}], false, true),
		"outcome gate: near-miss Spread Pattern burst with damage is allowed")
	_check(DIRECTOR.shot_outcome_allows_cut("kill", [], 0, [], true, false),
		"outcome gate: kill cut-in always allowed")

	# 3. Shot-chain coalescing + per-activation budget + per-turn budget + cooldown.
	d.reset()
	d.begin_round(2)
	d.begin_activation("e1", "enemy")
	_check(d.request_shot_cut("lance", "e1", "p1", 20.0, [true], 0, [{"shield": 2, "hull": 9}], false, false, true) == "enter",
		"budget/chain: first weapon of e1 enters shot cut")
	_check(d.request_shot_cut("volley", "e1", "p1", 20.5, [true], 0, [{"shield": 0, "hull": 6}], false, false, true) == "hold",
		"budget/chain: second weapon of e1 on same target holds pose without recutting")
	_check(d.request_shot_cut("volley", "e1", "p2", 21.0, [true], 0, [{"shield": 0, "hull": 6}], false, false, true) == "reframe",
		"budget/chain: third weapon of e1 on new target calmly reframes without recutting")
	_check(d.activation_shot_cuts == 1 and d.turn_shot_cuts == 1,
		"budget/chain: coalesced chain consumes only 1 activation cut and 1 turn cut")
	d.release_cut(21.5)
	# Same activation after release: per-activation budget (1) blocks another fresh cut even after cooldown.
	_check(d.request_shot_cut("torp", "e1", "p1", 30.0, [true], 0, [{"shield": 0, "hull": 14}], false, false, true) == "deny",
		"budget/chain: per-activation budget blocks a second fresh cut in the same activation")
	# Next ship before cooldown expires: blocked by SHOT_CUT_COOLDOWN_S.
	d.begin_activation("e2", "enemy")
	_check(d.request_shot_cut("lance", "e2", "p1", 22.5, [true], 0, [{"shield": 0, "hull": 11}], false, false, true) == "deny",
		"budget/chain: cooldown blocks immediate cut-in whip on next ship")
	# Next ship after cooldown: allowed (2 of 2 turn cuts).
	_check(d.request_shot_cut("lance", "e2", "p1", 26.0, [true], 0, [{"shield": 0, "hull": 11}], false, false, true) == "enter",
		"budget/chain: next ship allowed after cooldown expires (2nd cut of turn)")
	d.release_cut(27.0)
	# Third ship even after cooldown: blocked by per-turn budget (2).
	d.begin_activation("e3", "enemy")
	_check(d.request_shot_cut("torp", "e3", "p2", 35.0, [true], 0, [{"shield": 0, "hull": 15}], false, false, true) == "deny",
		"budget/chain: per-turn budget prevents 3+ routine camera spins in one enemy round")
	# New round resets per-turn budget cleanly.
	d.begin_round(3)
	d.begin_activation("e3", "enemy")
	_check(d.request_shot_cut("torp", "e3", "p2", 35.0, [true], 0, [{"shield": 0, "hull": 15}], false, false, true) == "enter",
		"budget/chain: new round resets turn cut-in budget")


func _check_battle_integration() -> void:
	var b = BATTLE.instantiate()
	b.external = true
	b.args.merge({"scenario": "s1", "seed": 4129, "quality": "low", "noworld": true, "no-tips": true})
	root.add_child(b)
	b.busy = true
	b.start_default()
	while b.warming:
		await process_frame
	b.busy = false
	b.batches.clear()
	b._end_opening()
	b.speed = 0.05

	# Flagship exemption removed in _routine_shot_camera: brisk_camera and K skip flagship shots too.
	var p_id := ""
	var e_id := ""
	for u in b.V["units"]:
		if u["side"] == "player" and p_id == "":
			p_id = str(u["id"])
		elif u["side"] == "enemy" and e_id == "":
			e_id = str(u["id"])
	b.VU[e_id]["flagship"] = true
	b.VU[e_id]["size"] = 0.9
	b.cine = "key"
	b.kill_cam = true
	b.brisk_camera = false
	_check(b._routine_shot_camera("lance", e_id, p_id) and b._routine_shot_camera("torp", e_id, p_id)
		and b._routine_shot_camera("volley", e_id, p_id),
		"battle integration: _routine_shot_camera includes flagships (no flagship exemption)")
	b.brisk_camera = true
	_check(not b._cine_wants("lance", e_id, p_id) and not b._cine_wants("torp", e_id, p_id)
		and not b._cine_wants("volley", e_id, p_id),
		"battle integration: brisk_camera skips routine shots on flagships too")
	_check(b._cine_wants("kill", p_id, e_id), "battle integration: brisk_camera still keeps flagship kill cuts")
	b.brisk_camera = false
	b._skipped_camera_kinds["lance"] = true
	_check(not b._cine_wants("lance", e_id, p_id), "battle integration: K-skip skips flagship lances too")
	b._skipped_camera_kinds.clear()

	# Manual camera input immediately yields active follow WITHOUT snapping cam.t back to cam_saved.
	b.follow = true
	b.cam_director.reset()
	b.cam_saved = {}
	var far_origin: Vector3 = b._pos(e_id) + Vector3(140.0, 0.0, -90.0)
	far_origin.y = 0.0
	b.cam.t = far_origin
	b.cam.snap()
	b._follow_enemy_activation(e_id)
	var post_follow_t: Vector3 = b.cam.t
	_check(b._follow_ship == e_id and b.cam.t.y >= 0.0 and post_follow_t.distance_to(far_origin) > 30.0,
		"battle integration: enemy follow engages toward enemy and keeps cam.t.y >= 0.0 (moved %.1f, y=%.2f)" % [post_follow_t.distance_to(far_origin), b.cam.t.y])
	b.cam.orbit(2.0, 0.0)
	_check(b._follow_ship == "" and b.cam_saved.is_empty() and b.cam_director.manual_active(b.game_t)
		and b.cam.t.distance_to(post_follow_t) < 2.0 and b.cam.t.distance_to(far_origin) > 30.0,
		"battle integration: 2px manual orbit releases follow without throwing cam.t back to cam_saved (drift=%.2f)" % b.cam.t.distance_to(post_follow_t))
	b._follow_enemy_activation(e_id)
	_check(b._follow_ship == "", "battle integration: enemy follow stays blocked during manual cooldown")

	# Same check for a 2px manual pan during active follow.
	b.game_t += DIRECTOR.USER_COOLDOWN_S + 1.0
	b.cam.t = far_origin
	b.cam.snap()
	b._follow_enemy_activation(e_id)
	var pre_pan_t: Vector3 = b.cam.t
	b.cam.pan_by(2.0, 0.0)
	_check(b._follow_ship == "" and b.cam_saved.is_empty() and b.cam.t.distance_to(pre_pan_t) < 5.0
		and b.cam.t.distance_to(far_origin) > 30.0,
		"battle integration: 2px manual pan releases follow without snapping cam.t back to cam_saved")

	# Explicit player F focus key and roster click focus trigger manual cooldown.
	b.game_t += DIRECTOR.USER_COOLDOWN_S + 1.0
	b.sel = p_id
	_check(not b.cam_director.manual_active(b.game_t), "battle integration: manual cooldown clear before F focus")
	b._on_battle_action(&"vs_cam_focus")
	_check(b.cam_director.manual_active(b.game_t), "battle integration: F focus activates 3.0s manual cooldown")
	b.game_t += DIRECTOR.USER_COOLDOWN_S + 1.0
	b._on_action("pick", p_id)
	_check(b.cam_director.manual_active(b.game_t), "battle integration: roster click focus activates 3.0s manual cooldown")

	# Track recording_cue signals for cut_start / cut_end assertions below.
	var cut_starts := [0]
	var cut_ends := [0]
	var cut_kinds: Array[String] = []
	b.recording_cue.connect(func(kind: String, detail: String) -> void:
		if kind == "cut_start":
			cut_starts[0] += 1
			cut_kinds.append(detail.get_slice(":", 0))
		elif kind == "cut_end":
			cut_ends[0] += 1)

	# Outcome gating inside _play_fire: 100%-PD-intercepted torpedoes and all-miss volleys never enter cine_saved,
	# EVEN WHEN the target dies later in the same batch (dying[p_id] == true) and with null pd_by_shot.
	b.cam_director.reset()
	b.game_t = 100.0
	b.cine = "all"
	b.dying = {p_id: true}
	b._fatal_hit_stamps = {999: true}
	cut_starts[0] = 0
	await b._play_fire({"t": "fire", "unit": e_id, "target": p_id, "kind": "torp", "weapon_id": "torp",
		"name": "Torpedo", "shots": [false, false], "pd": 2, "pd_by_shot": null, "quad": 0}, [])
	_check(b.cine_saved.is_empty() and b.cam_director.turn_shot_cuts == 0 and cut_starts[0] == 0,
		"battle integration: 100%-PD-intercepted torpedoes rejected even when target dies later in batch")
	await b._play_fire({"t": "fire", "unit": e_id, "target": p_id, "kind": "lance", "weapon_id": "lance",
		"name": "Lance", "shots": [false], "pd": 0, "quad": 0}, [])
	_check(b.cine_saved.is_empty() and b.cam_director.turn_shot_cuts == 0 and cut_starts[0] == 0,
		"battle integration: all-miss routine lance rejected even when target dies later in batch")
	b.dying.clear()
	b._fatal_hit_stamps.clear()

	# 3-lance killing salvo from one ship coalesces into 1 smooth cut (not 3 start/end whips).
	b.cam_director.reset()
	b.cam_director.begin_round(1)
	b.game_t = 140.0
	b.cine = "all"
	b.brisk_camera = false
	b.disp[p_id]["hp"] = 30.0
	cut_starts[0] = 0
	cut_ends[0] = 0
	cut_kinds.clear()
	var salvo_events: Array = [
		{"t": "activation", "side": "enemy", "unit": e_id},
		{"t": "fire", "unit": e_id, "target": p_id, "kind": "lance", "weapon_id": "lance", "name": "Lance 1", "shots": [true], "pd": 0, "quad": 0},
		{"t": "hit", "unit": e_id, "target": p_id, "shield": 0.0, "hull": 10.0, "crit": false, "quad": 0, "hit_stamp": 501},
		{"t": "fire", "unit": e_id, "target": p_id, "kind": "lance", "weapon_id": "lance", "name": "Lance 2", "shots": [true], "pd": 0, "quad": 0},
		{"t": "hit", "unit": e_id, "target": p_id, "shield": 0.0, "hull": 10.0, "crit": false, "quad": 0, "hit_stamp": 502},
		{"t": "fire", "unit": e_id, "target": p_id, "kind": "lance", "weapon_id": "lance", "name": "Lance 3", "shots": [true], "pd": 0, "quad": 0},
		{"t": "hit", "unit": e_id, "target": p_id, "shield": 0.0, "hull": 10.0, "crit": false, "quad": 0, "hit_stamp": 503},
		{"t": "death", "unit": p_id, "by": e_id, "weapon": "lance", "cause": "blast", "hit_stamp": 503},
	]
	await b._play_batch({"events": salvo_events, "view": b.V})
	_check(cut_kinds == ["lance", "kill"] and cut_ends[0] == 2 and b.cine_saved.is_empty(),
		"battle integration: one shared lance cut followed by one kill cut (cuts=%s ends=%d)" % [cut_kinds, cut_ends[0]])
	b.dying.clear()
	b._fatal_hit_stamps.clear()

	# Per-round routine cut budget of 2 holds across 6 alternating side:enemy activations in ONE round.
	b.cam_director.reset()
	b.V["round"] = 2
	b.cam_director.begin_round(2)
	b.cine = "all"
	b.brisk_camera = false
	b.disp[p_id]["hp"] = 200.0
	b.game_t = 200.0
	cut_starts[0] = 0
	for act_i in 6:
		var act_id := "alt_enemy_%d" % act_i
		await b._play_event({"t": "side", "side": "enemy"})
		await b._play_event({"t": "activation", "side": "enemy", "unit": act_id})
		b.game_t += 5.0
		var mode: String = b.cam_director.request_shot_cut("lance", act_id, p_id, b.game_t, [true], 0, [{"shield": 0.0, "hull": 10.0}], false, false, true)
		if mode == "enter":
			cut_starts[0] += 1
			b.cam_director.release_cut(b.game_t + 0.5)
	_check(cut_starts[0] <= 2 and b.cam_director.turn_shot_cuts == 2,
		"battle integration: 6 alternating side:enemy activations in 1 round cap at 2 routine cuts (entered=%d)" % cut_starts[0])

	# Rejected _open_kill_cut returns false and emits zero dangling cut_start cues.
	b.cam_director.reset()
	b._cine_release()
	b.kill_hold_until = -1.0
	b.cine = "all"
	b.game_t = 300.0
	b.cam_director.notify_manual(b.game_t)
	cut_starts[0] = 0
	var opened_kill: bool = b._open_kill_cut({"t": "death", "unit": e_id, "by": p_id})
	_check(not opened_kill and b.cine_saved.is_empty() and b.kill_hold_until < 0.0 and cut_starts[0] == 0,
		"battle integration: rejected _open_kill_cut returns false with zero dangling cut_start (opened=%s starts=%d)" % [str(opened_kill), cut_starts[0]])

	b.queue_free()
	await process_frame
