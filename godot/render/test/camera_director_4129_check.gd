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
	var max_abs_y := 0.0
	for step in 24:
		var occluded_pt := cam.project_position(Vector2(500.0 + float(step) * 18.0, 920.0), cam.r)
		var other_pt := cam.project_position(Vector2(1620.0, 420.0), cam.r)
		cam.keep_clear(occluded_pt, other_pt, regions)
		cam.snap()
		max_abs_y = maxf(max_abs_y, absf(cam.t.y))
		cam.pan_by(18.0 if step % 2 == 0 else -14.0, 12.0)
		cam.zoom_at(Vector2(960.0, 540.0), 0.92 if step % 2 == 0 else 1.08)
		cam.focus(Vector3(float(step) * 4.0, 6.5, -float(step) * 2.0))
		cam.glide(Vector3(-float(step) * 3.0, -9.2, float(step) * 2.5), 0.8)
		cam.snap()
		max_abs_y = maxf(max_abs_y, absf(cam.t.y))

	_check(max_abs_y < 1e-5 and is_equal_approx(cam.t.y, 0.0),
		"pivot lock: t.y remains 0.0 across 24 repeated keep_clear/pan/zoom/focus/glide passes (max |y|=%.6f)" % max_abs_y)

	# Verify keep_clear still actually clears an occluded subject on screen while keeping t.y == 0.0.
	cam.reset_view()
	cam.snap()
	var shelf_subject := cam.project_position(Vector2(760.0, 940.0), cam.r)
	_check(not cam.sees_clear(shelf_subject, regions), "pivot lock: subject starts occluded by bottom shelf")
	cam.keep_clear(shelf_subject, Vector3.INF, regions)
	cam.snap()
	_check(cam.sees_clear(shelf_subject, regions) and is_equal_approx(cam.t.y, 0.0),
		"pivot lock: horizontal keep_clear clears the bottom shelf while keeping t.y == 0.0 (y=%.6f)" % cam.t.y)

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

	# Manual camera input immediately yields active follow and sets director manual cooldown.
	b.follow = true
	b.cam_director.reset()
	b._follow_enemy_activation(e_id)
	_check(b._follow_ship == e_id and is_equal_approx(b.cam.t.y, 0.0),
		"battle integration: enemy follow engages and keeps cam.t.y == 0.0")
	b.cam.pan_by(24.0, 10.0)
	_check(b._follow_ship == "" and b.cam_director.manual_active(b.game_t),
		"battle integration: manual pan yields enemy follow and activates user-respect cooldown")
	b._follow_enemy_activation(e_id)
	_check(b._follow_ship == "", "battle integration: enemy follow stays blocked during manual cooldown")

	# Outcome gating inside _play_fire: 100%-PD-intercepted torpedoes and all-miss volleys never enter cine_saved.
	b.cam_director.reset()
	b.game_t = 100.0
	b.cine = "all"
	await b._play_fire({"t": "fire", "unit": e_id, "target": p_id, "kind": "torp", "weapon_id": "torp",
		"name": "Torpedo", "shots": [false, false], "pd": 2, "quad": 0}, [])
	_check(b.cine_saved.is_empty() and b.cam_director.turn_shot_cuts == 0,
		"battle integration: 100%-PD-intercepted torpedoes do not hijack camera or spend budget")
	await b._play_fire({"t": "fire", "unit": e_id, "target": p_id, "kind": "battery", "weapon_id": "battery",
		"name": "Battery", "shots": [false, false, false], "pd": 0, "quad": 0}, [])
	_check(b.cine_saved.is_empty() and b.cam_director.turn_shot_cuts == 0,
		"battle integration: all-miss routine volley does not hijack camera or spend budget")

	b.queue_free()
	await process_frame
