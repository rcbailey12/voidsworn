extends SceneTree
## Issue 4928 (PT10 G4-1): Global combat CPU wall-time and worker-budget invariants.
## Seeded/differential verification across all G4-1 optimizations:
##   1. Combined live combat worker-pool budget (<= 50% of logical cores across cuts, helpers, breaches & scrap on
##      both 4-thread and 16-thread hosts), breach/scrap throttling during live fights, and hurried-cut accounting.
##   2. UPLOAD_GATE 1 MB live frame budget, non-blocking try_take_main (preserving test _apart sentinel), and
##      pilot.gd surface upload routing + bounded multi-ship per-step frame-yield finalization parity.
##   3. Debris shadow pruning (sc == 0 OFF, sc >= 1 ON, park OFF), DEBRIS_REST_S, pilot scrap shadow OFF,
##      and WreckHull hero-only shadow casting.
##   4. Simultaneous capital split 1-frame stagger past deadline (including 4 simultaneous saved-cut fallbacks
##      preserving cut_stale_fallback while deferred) while preserving 2-arg non-capital deadline contract.
##   5. fx_ship._rcs_vents() static lever + sorted-row cache: 120-case seeded differential parity and invalidation.
##   6. battle._mark_camera() immunity to combat trauma shake and micro-punch FOV wobble with one-shot settle
##      invalidation so mid-shake / mid-punch plate anchors, hull boxes, and edge guides snap back accurately.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const GATE := preload("res://fx/fx_upload_gate.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const CAM_RIG := preload("res://render/camera_rig.gd")
const SHIP_VIEW := preload("res://render/ship_view.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

const DT := 1.0 / 60.0
var failures := 0
var checks := 0


class PoolProbe extends RefCounted:
	var last_high := false
	var calls := 0

	func add_task(_task: Callable, high_priority := false, _description := "") -> int:
		last_high = high_priority
		calls += 1
		return 100 + calls


class LightBattle extends BATTLE:
	func _ready() -> void:
		pass

	func _process(_dt: float) -> void:
		pass


func _init() -> void:
	GUARD.arm(self, "pt10_g4_combat_cpu_budget_check", 180.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)
	else:
		print("  ok: " + msg)


func _run() -> void:
	var world := Node3D.new()
	root.add_child(world)
	_check_worker_budgets(world)
	_check_upload_gate_and_pilot(world)
	await _check_shadows(world)
	await _check_split_stagger(world)
	_check_rcs_vent_cache(world)
	_check_mark_camera_shake_immunity(world)
	_check_run_cpu_concurrent_skip_stopped()
	world.queue_free()
	await process_frame
	FX.drain_retired()
	FX.clear_static()
	STATIC_CACHES.clear_all()
	print("PT10_G4_COMBAT_CPU_BUDGET %s (%d checks, %d failures)" % [
		"PASS" if failures == 0 else "FAIL", checks, failures])
	quit(1 if failures else 0)


func _box_ship(world: Node3D, fx: FX, id: String, faction: String, cls: String, at: Vector3,
		seams: Array = [-4.0, 4.0]) -> Variant:
	var holder := Node3D.new()
	holder.position = at
	world.add_child(holder)
	var box := BoxMesh.new()
	box.size = Vector3(20.0, 3.0, 5.0)
	box.subdivide_width = 16
	box.subdivide_height = 2
	box.subdivide_depth = 4
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.65, 0.65, 0.7)
	mesh.surface_set_material(0, mat)
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	holder.add_child(mi)
	var core := Marker3D.new()
	core.name = "hp_core"
	holder.add_child(core)
	var seam_rows: Array = []
	for x in seams:
		seam_rows.append({"p": [float(x), 0.0, 0.0], "n": [1.0, 0.0, 0.0]})
	holder.set_meta("voidsworn_destruct", {"version": 1, "seams": seam_rows, "interior_materials": [], "machines": []})
	fx.add_ship(id, holder, {"faction": faction, "cls": cls, "size": 1.0, "meshes": [mi],
		"shielded": false, "cut_on_arrival": false})
	return fx.ship(id)


# ---- 1. Worker-pool core budgets and priorities

func _check_worker_budgets(world: Node3D) -> void:
	var saved_threads = ProjectSettings.get_setting("threading/worker_pool/max_threads", -1)
	var saved_live := DEATH.live_fight
	var probe := PoolProbe.new()
	var sweep_ok := true
	for threads: int in [2, 4, 6, 8, 12, 16, 24, 32]:
		ProjectSettings.set_setting("threading/worker_pool/max_threads", threads)
		DEATH.live_fight = false
		var idle_budget := DEATH._cut_lane_budget()
		var idle_cap := DEATH._live_lane_cap(idle_budget, false)
		var idle_sub := DEATH._live_lane_cap(idle_budget, true)
		SHIP._submit_breach(BREACH.RebuildWork.new(), {}, probe)
		var off_prio := probe.last_high
		DEATH.live_fight = true
		var live_budget := DEATH._cut_lane_budget()
		var live_cap := DEATH._live_lane_cap(live_budget, false)
		var live_sub := DEATH._live_lane_cap(live_budget, true)
		var low := DEATH.low_lanes()
		SHIP._submit_breach(BREACH.RebuildWork.new(), {}, probe)
		var live_prio := probe.last_high
		var expect_prio := low < 2
		var half := maxi(threads / 2, 1)
		if idle_cap != idle_budget or idle_sub != idle_budget or not off_prio:
			sweep_ok = false
		if live_budget > 0 and (live_cap < 1 or live_sub < 1 or live_sub > live_cap):
			sweep_ok = false
		if live_budget == 0 and (live_cap != 0 or live_sub != 0):
			sweep_ok = false
		if threads >= 4 and (low + live_cap > half):
			sweep_ok = false
		if live_prio != expect_prio:
			sweep_ok = false
	_check(sweep_ok, "live worker lane caps stay <= 50% of logical cores (floor >= 1 on 4-core) and breach priority drops on >= 8 cores across 2..32 threads")

	# Verify actual lane reservation and release on simulated 16-core live fight.
	ProjectSettings.set_setting("threading/worker_pool/max_threads", 16)
	DEATH.live_fight = true
	var sub_cap := DEATH._live_lane_cap(DEATH._cut_lane_budget(), true)
	var r1 := DEATH._reserve_cut_lanes(12, false)
	var r2 := DEATH._reserve_cut_lanes(12, false)
	var took_after := DEATH.take_cut_lane()
	if took_after:
		DEATH.free_cut_lane()
	DEATH._lane_budget_lock.lock()
	DEATH._lanes_in_use -= (r1 + r2)
	DEATH._lane_budget_lock.unlock()
	_check(r1 == sub_cap and r1 <= 2 and r2 == 0 and took_after and DEATH._lanes_in_use == 0,
		"16-core live fight limits inner cut sub-helpers to %d while reserving headroom for fatal hurry lanes" % r1)
	ProjectSettings.set_setting("threading/worker_pool/max_threads", saved_threads)
	DEATH.live_fight = saved_live

	# Combined live occupancy on 4-thread (budget 2) and 16-thread (budget 8) hosts across cuts + helpers + breaches + scrap.
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.pace = 1
	fx.setup({"quality": "high", "camera": null, "shake": 0.0, "seed": 4928})
	var ships: Array = []
	for i in 4:
		ships.append(_box_ship(world, fx, "b%d" % i, "sunward", "Cruiser", Vector3(i * 30.0, 0, 0)))
	var done_tid := WorkerThreadPool.add_task(func() -> void: pass)
	WorkerThreadPool.wait_for_task_completion(done_tid)
	ships[0]._dmg_task = done_tid
	ships[1]._dmg_task = done_tid
	DEATH.live_fight = false
	var off_room := fx.breach_room(ships[2])
	DEATH.live_fight = true
	var live_room := fx.breach_room(ships[2])
	ships[2].dead = true
	var dead_room := fx.breach_room(ships[2])
	ships[2].dead = false
	for i in 2:
		ships[i]._dmg_task = -1
	_check(off_room and not live_room and dead_room and FX.LIVE_BREACH_REBUILD_CAP == 2,
		"breach_room enforces LIVE_BREACH_REBUILD_CAP=2 during live_fight while keeping off-fight=3 and dead ships exempt")

	# Use genuine Semaphore-held tasks so WorkerThreadPool.is_task_completed(tid) is false without invalid task IDs.
	var scrap_ship = ships[0]
	var dummy_key := PILOT.SUNWARD
	var specs := PILOT._scrap_specs(dummy_key)
	for sp in specs:
		PILOT._baked_scrap(String(sp["path"]))
	var sem := Semaphore.new()
	var held_tids: Array[int] = []
	for _k in 4:
		held_tids.append(WorkerThreadPool.add_task(func() -> void: sem.wait(), false, "g4_occ_probe"))
	GATE.refill(4928)
	DEATH.live_fight = true

	# 4-thread host (low_lanes=1, live_worker_budget=2):
	# - 1 low-lane cut + 1 helper lane (occupancy 2/2) blocks both breaches and scrap.
	# - 1 low-lane cut + 0 helpers (occupancy 1/2) allows 1 breach, refuses 2nd; active live_breaches=1 zeroes sub-helpers
	#   while fatal take_cut_lane() still succeeds.
	# - 1 hurried cut (false entry in _death_cut_tasks + 1 helper lane) counts as 1 (no double-count), allowing 1 breach.
	ProjectSettings.set_setting("threading/worker_pool/max_threads", 4)
	fx._death_cut_tasks[held_tids[0]] = true
	DEATH._lane_budget_lock.lock()
	DEATH._lanes_in_use = 1
	DEATH._lane_budget_lock.unlock()
	var occ4_full := fx.live_non_breach_workers() == 2 and not fx.breach_room(ships[2])
	var scrap4_blocked := not PILOT.prepare_scrap_async(fx, scrap_ship, dummy_key, Time.get_ticks_usec() + 5_000_000, false)
	var scrap4_no_tid := not (scrap_ship.get_meta("pilot_scrap_paint", {}) as Dictionary).has("worker_tid")
	DEATH._lane_budget_lock.lock()
	DEATH._lanes_in_use = 0
	DEATH._lane_budget_lock.unlock()
	var occ4_one_allow := fx.live_non_breach_workers() == 1 and fx.breach_room(ships[2])
	ships[0]._dmg_task = done_tid
	DEATH.live_breaches = fx.breach_rebuilds()
	var occ4_one_refuse2 := not fx.breach_room(ships[2]) and fx.live_workers_busy() == 2
	var sub4_yield := DEATH._reserve_cut_lanes(4, false) == 0
	ships[0]._dmg_task = -1
	DEATH.live_breaches = 0
	fx._death_cut_tasks[held_tids[0]] = false
	DEATH._lane_budget_lock.lock()
	DEATH._lanes_in_use = 1
	DEATH._lane_budget_lock.unlock()
	var hurried_no_double := fx.live_non_breach_workers() == 1 and fx.breach_room(ships[2])
	DEATH._lane_budget_lock.lock()
	DEATH._lanes_in_use = 0
	DEATH._lane_budget_lock.unlock()
	fx._death_cut_tasks.clear()
	_check(occ4_full and scrap4_blocked and scrap4_no_tid and occ4_one_allow and occ4_one_refuse2 and sub4_yield and hurried_no_double,
		"4-thread live occupancy caps cuts+helpers+breaches+scrap <= 2, yields sub-helpers to live breaches, and avoids hurried double-count")

	# 16-thread host (low_lanes=4, live_worker_budget=8):
	# - 4 low-lane cuts + 4 helpers (8/8) blocks breaches & scrap.
	# - 4 low-lane cuts + 3 helpers (7/8) allows 1 breach and refuses 2nd.
	# - 4 low-lane cuts + 2 helpers (6/8) allows 2 breaches (LIVE_BREACH_REBUILD_CAP) and refuses 3rd.
	ProjectSettings.set_setting("threading/worker_pool/max_threads", 16)
	for tid in held_tids:
		fx._death_cut_tasks[tid] = true
	DEATH._lane_budget_lock.lock()
	DEATH._lanes_in_use = 4
	DEATH._lane_budget_lock.unlock()
	var occ16_full := fx.live_non_breach_workers() == 8 and not fx.breach_room(ships[2])
	var scrap16_blocked := not PILOT.prepare_scrap_async(fx, scrap_ship, dummy_key, Time.get_ticks_usec() + 5_000_000, false)
	DEATH._lane_budget_lock.lock()
	DEATH._lanes_in_use = 3
	DEATH._lane_budget_lock.unlock()
	var occ16_7_allow1 := fx.live_non_breach_workers() == 7 and fx.breach_room(ships[2])
	ships[0]._dmg_task = done_tid
	var occ16_7_refuse2 := not fx.breach_room(ships[2])
	DEATH._lane_budget_lock.lock()
	DEATH._lanes_in_use = 2
	DEATH._lane_budget_lock.unlock()
	var occ16_6_allow2 := fx.live_non_breach_workers() == 6 and fx.breach_room(ships[2])
	ships[1]._dmg_task = done_tid
	var occ16_6_refuse3 := not fx.breach_room(ships[2])
	ships[0]._dmg_task = -1
	ships[1]._dmg_task = -1
	DEATH._lane_budget_lock.lock()
	DEATH._lanes_in_use = 0
	DEATH._lane_budget_lock.unlock()
	fx._death_cut_tasks.clear()
	_check(occ16_full and scrap16_blocked and occ16_7_allow1 and occ16_7_refuse2 and occ16_6_allow2 and occ16_6_refuse3,
		"16-thread live occupancy budgets combined cuts+helpers+breaches+scrap <= 8 with LIVE_BREACH_REBUILD_CAP=2")

	# Scrap worker concurrency cap during live fight (LIVE_SCRAP_WORKERS = 1).
	fx._scrap_tasks[held_tids[0]] = PILOT.ScrapWork.new()
	var staggered := not PILOT.prepare_scrap_async(fx, scrap_ship, dummy_key, Time.get_ticks_usec() + 5_000_000, false)
	var prep_state: Dictionary = scrap_ship.get_meta("pilot_scrap_paint", {})
	# Release static probe tasks before running real multi-threaded unified CPU admission checks (fits 4-core CI pools cleanly).
	fx._scrap_tasks.erase(held_tids[0])
	for _k in held_tids.size():
		sem.post()
	for tid in held_tids:
		WorkerThreadPool.wait_for_task_completion(tid)
	_check(staggered and not prep_state.has("worker_tid") and PILOT.LIVE_SCRAP_WORKERS == 1,
		"prepare_scrap_async staggers extra scrap workers during live fight when LIVE_SCRAP_WORKERS is full")

	# Unified live CPU admission on 4-thread host (budget 2): test BOTH orders with real active workers and assert peak <= 2 BEFORE release.
	ProjectSettings.set_setting("threading/worker_pool/max_threads", 4)
	DEATH.live_fight = true
	DEATH.live_breaches = 0
	GATE.cpu_stats(true)
	var lock := Mutex.new()
	var active_now := [0]
	var peak_now := [0]
	var order_seen: Array[String] = []
	var make_body := func(tag: String, ent: Semaphore, rel: Semaphore) -> Callable:
		return func() -> void:
			lock.lock()
			active_now[0] += 1
			peak_now[0] = maxi(peak_now[0], active_now[0])
			order_seen.append(tag)
			lock.unlock()
			ent.post()
			rel.wait()
			lock.lock()
			active_now[0] -= 1
			lock.unlock()

	# Order A: active low cut + active breach fill 2/2 -> hurried dying cut waits (peak <= 2 BEFORE release) and beats non-urgent waiter for freed slot.
	var ent_a := Semaphore.new()
	var rel_b1 := Semaphore.new()
	var rel_c1 := Semaphore.new()
	var rel_c2 := Semaphore.new()
	var rel_nu := Semaphore.new()
	var t_b1 := WorkerThreadPool.add_task(GATE.run_cpu.bind(make_body.call("b1", ent_a, rel_b1), false), true, "g4_order_a_b1")
	ships[0]._dmg_task = t_b1
	DEATH.live_breaches = fx.breach_rebuilds()
	fx.next_cut_for = ships[1]
	var t_c1: int = fx.submit_death_cut(make_body.call("c1", ent_a, rel_c1))
	ent_a.wait()
	ent_a.wait()
	ships[2].dead = true
	fx.next_cut_for = ships[2]
	var t_c2: int = fx.submit_death_cut(make_body.call("urgent_c2", ent_a, rel_c2))
	var wait_u0 := Time.get_ticks_msec()
	while GATE.cpu_stats().y < 1 and Time.get_ticks_msec() - wait_u0 < 500:
		OS.delay_msec(2)
	var t_nu := -1
	if OS.get_processor_count() >= 4:
		t_nu = WorkerThreadPool.add_task(GATE.run_cpu.bind(make_body.call("non_urgent", ent_a, rel_nu), false), true, "g4_order_a_nu")
	OS.delay_msec(30)
	lock.lock()
	var peak_a_before: int = peak_now[0]
	var c2_early := order_seen.has("urgent_c2")
	var nu_early := order_seen.has("non_urgent")
	lock.unlock()
	var stats_a_before := GATE.cpu_stats()
	var breach_blocked_a := not fx.breach_room(ships[3])
	rel_b1.post()
	ent_a.wait()
	OS.delay_msec(20)
	lock.lock()
	var third_tag: String = order_seen[2] if order_seen.size() >= 3 else ""
	var peak_a_after1: int = peak_now[0]
	var nu_still_blocked := not order_seen.has("non_urgent")
	lock.unlock()
	var stats_a_after1 := GATE.cpu_stats()
	rel_c1.post()
	rel_c2.post()
	rel_nu.post()
	WorkerThreadPool.wait_for_task_completion(t_b1)
	if t_nu >= 0:
		WorkerThreadPool.wait_for_task_completion(t_nu)
	fx.join_death_cut(t_c1)
	fx.join_death_cut(t_c2)
	ships[0]._dmg_task = -1
	ships[2].dead = false
	DEATH.live_breaches = 0
	var stats_a_end := GATE.cpu_stats()
	_check(peak_a_before == 2 and stats_a_before.x == 2 and stats_a_before.y >= 1 and stats_a_before.z == 2
			and not c2_early and not nu_early and breach_blocked_a
			and third_tag == "urgent_c2" and peak_a_after1 == 2 and stats_a_after1.z == 2 and nu_still_blocked
			and stats_a_end.x == 0 and stats_a_end.y == 0 and DEATH._lanes_in_use == 0,
		"4-thread Order A (low cut + breach -> hurry dying cut): peak=%d<=2 before release, urgent cut took freed slot (%s), clean drain" % [peak_a_before, third_tag])

	# Order B: 2 active breaches fill 2/2 -> first cut waits without over-subscribing (peak <= 2 BEFORE release), then starts on freed slot.
	active_now[0] = 0
	peak_now[0] = 0
	order_seen.clear()
	GATE.cpu_stats(true)
	var ent_b := Semaphore.new()
	var rel_ob1 := Semaphore.new()
	var rel_ob2 := Semaphore.new()
	var rel_oc1 := Semaphore.new()
	var t_ob1 := WorkerThreadPool.add_task(GATE.run_cpu.bind(make_body.call("ob1", ent_b, rel_ob1), false), true, "g4_order_b_b1")
	var t_ob2 := WorkerThreadPool.add_task(GATE.run_cpu.bind(make_body.call("ob2", ent_b, rel_ob2), false), true, "g4_order_b_b2")
	ships[0]._dmg_task = t_ob1
	ships[1]._dmg_task = t_ob2
	DEATH.live_breaches = fx.breach_rebuilds()
	ent_b.wait()
	ent_b.wait()
	var helper_blocked_b := not DEATH.take_cut_lane()
	ships[2].dead = true
	fx.next_cut_for = ships[2]
	var t_oc1: int = fx.submit_death_cut(make_body.call("oc1", ent_b, rel_oc1))
	OS.delay_msec(30)
	lock.lock()
	var peak_b_before: int = peak_now[0]
	var oc1_early := order_seen.has("oc1")
	lock.unlock()
	var stats_b_before := GATE.cpu_stats()
	var breach_blocked_b := not fx.breach_room(ships[3])
	rel_ob1.post()
	ent_b.wait()
	OS.delay_msec(20)
	lock.lock()
	var peak_b_after1: int = peak_now[0]
	var oc1_started := order_seen.has("oc1")
	lock.unlock()
	var stats_b_after1 := GATE.cpu_stats()
	rel_ob2.post()
	rel_oc1.post()
	WorkerThreadPool.wait_for_task_completion(t_ob1)
	WorkerThreadPool.wait_for_task_completion(t_ob2)
	fx.join_death_cut(t_oc1)
	ships[0]._dmg_task = -1
	ships[1]._dmg_task = -1
	ships[2].dead = false
	DEATH.live_breaches = 0
	var stats_b_end := GATE.cpu_stats()
	_check(helper_blocked_b and peak_b_before == 2 and stats_b_before.x == 2 and stats_b_before.z == 2
			and not oc1_early and breach_blocked_b and oc1_started and peak_b_after1 == 2 and stats_b_after1.z == 2
			and stats_b_end.x == 0 and stats_b_end.y == 0 and DEATH._lanes_in_use == 0,
		"4-thread Order B (2 breaches -> first cut): peak=%d<=2 before release, cut waited and ran on freed slot, clean drain" % peak_b_before)

	# Order A promoted-cut cancellation: drop the promoted cut BEFORE releasing either held slot.
	# Hold any extra real low-priority pool lanes beyond 1 (0 extra on 4-core CI) so hurry_death_cut deterministically
	# promotes t_pc_fast onto a helper lane on 16-core PCs too; urgent count must clear to 0 before release and body never runs.
	active_now[0] = 0
	peak_now[0] = 0
	order_seen.clear()
	GATE.cpu_stats(true)
	var ent_pc := Semaphore.new()
	var rel_pc_b := Semaphore.new()
	var rel_pc_c := Semaphore.new()
	var pc_ran := [false]
	var real_low := clampi(int(OS.get_processor_count() * float(ProjectSettings.get_setting("threading/worker_pool/low_priority_thread_ratio", 0.3))), 1, maxi(OS.get_processor_count() - 1, 1))
	var hog_ent := Semaphore.new()
	var hog_sem := Semaphore.new()
	var hog_tids: Array[int] = []
	for _h in maxi(real_low - 1, 0):
		hog_tids.append(WorkerThreadPool.add_task(func() -> void: hog_ent.post(); hog_sem.wait(), false, "g4_pc_hog"))
	for _h in hog_tids.size():
		hog_ent.wait()
	var t_pc_b := WorkerThreadPool.add_task(GATE.run_cpu.bind(make_body.call("pc_b", ent_pc, rel_pc_b), false), true, "g4_pc_b")
	ships[0]._dmg_task = t_pc_b
	DEATH.live_breaches = fx.breach_rebuilds()
	fx.next_cut_for = ships[1]
	var t_pc_c1: int = fx.submit_death_cut(make_body.call("pc_c1", ent_pc, rel_pc_c))
	ent_pc.wait()
	ent_pc.wait()
	var rushed_before: int = fx.rushed_cuts
	ships[2].dead = true
	fx.next_cut_for = ships[2]
	var t_pc_fast: int = fx.submit_death_cut(func() -> void: pc_ran[0] = true)
	var promoted_ok: bool = fx.rushed_cuts == rushed_before + 1 and fx._fast_turns.has(t_pc_fast)
	var wait_pc0 := Time.get_ticks_msec()
	while GATE.cpu_stats().y < 1 and Time.get_ticks_msec() - wait_pc0 < 500:
		OS.delay_msec(2)
	var urgent_before_drop := GATE.cpu_stats().y
	fx.drop_death_cut(t_pc_fast)
	var wait_pc1 := Time.get_ticks_msec()
	while (not WorkerThreadPool.is_task_completed(t_pc_fast) or GATE.cpu_stats().y > 0) and Time.get_ticks_msec() - wait_pc1 < 500:
		OS.delay_msec(2)
	var stats_pc_before_rel := GATE.cpu_stats()
	var lanes_before_rel := DEATH.lanes_in_use()
	var ran_before_rel: bool = pc_ran[0]
	rel_pc_b.post()
	rel_pc_c.post()
	for _h in hog_tids.size():
		hog_sem.post()
	for tid in hog_tids:
		WorkerThreadPool.wait_for_task_completion(tid)
	WorkerThreadPool.wait_for_task_completion(t_pc_b)
	fx.join_death_cut(t_pc_c1)
	fx.join_death_cut(t_pc_fast)
	OS.delay_msec(20)
	ships[0]._dmg_task = -1
	ships[2].dead = false
	DEATH.live_breaches = 0
	var stats_pc_end := GATE.cpu_stats()
	_check(promoted_ok and urgent_before_drop >= 1 and stats_pc_before_rel.y == 0 and stats_pc_before_rel.x == 2
			and stats_pc_before_rel.z == 2 and lanes_before_rel == 0 and not ran_before_rel and not pc_ran[0]
			and stats_pc_end.x == 0 and stats_pc_end.y == 0 and DEATH._lanes_in_use == 0,
		"promoted cut cancelled while both slots held clears urgent count before release and never runs body (promoted=%s, u=%d->%d, ran=%s)" % [
			promoted_ok, urgent_before_drop, stats_pc_before_rel.y, pc_ran[0]])

	# Atomic UPLOAD_GATE.enter(): cut yields CPU on empty upload budget -> fill both CPU slots -> refill uploads ->
	# cancel the waiting cut while both slots stay held -> enter() MUST return false with 0 upload bytes and peak <= 2.
	GATE.frame_bytes = 1
	GATE.refill(4928)
	GATE.try_take_main(1024, true)
	GATE.take_counts()
	GATE.cpu_stats(true)
	var enter_stop := [false]
	var enter_res := [-1]
	var enter_uploaded := [0]
	var ent_stop_cb := func() -> bool: return enter_stop[0]
	var ent_die_cb := func() -> bool: return true
	var ent_work := func() -> void:
		var ok := GATE.enter(4096, ent_stop_cb, ent_die_cb)
		enter_res[0] = 1 if ok else 0
		if ok:
			enter_uploaded[0] += 1
	var t_ent_cut := WorkerThreadPool.add_task(GATE.run_cpu.bind(ent_work, true), true, "g4_enter_cancel")
	var wait_e0 := Time.get_ticks_msec()
	while (GATE._waiting < 1 or GATE.cpu_stats().x > 0) and Time.get_ticks_msec() - wait_e0 < 500:
		OS.delay_msec(2)
	var yielded_ok := GATE._waiting == 1 and GATE.cpu_stats().x == 0
	var ent_hold := Semaphore.new()
	var rel_h1 := Semaphore.new()
	var rel_h2 := Semaphore.new()
	var t_h1 := WorkerThreadPool.add_task(GATE.run_cpu.bind(make_body.call("h1", ent_hold, rel_h1), false), true, "g4_enter_h1")
	var t_h2 := WorkerThreadPool.add_task(GATE.run_cpu.bind(make_body.call("h2", ent_hold, rel_h2), false), true, "g4_enter_h2")
	ent_hold.wait()
	ent_hold.wait()
	GATE.frame_bytes = 65536
	GATE.refill(4928)
	GATE.take_counts()
	var wait_e1 := Time.get_ticks_msec()
	while GATE.cpu_stats().y < 1 and Time.get_ticks_msec() - wait_e1 < 500:
		OS.delay_msec(2)
	OS.delay_msec(25)
	var waited_with_room: bool = enter_res[0] == -1 and GATE.cpu_stats().x == 2 and GATE.cpu_stats().y == 1 and GATE.has_room()
	enter_stop[0] = true
	WorkerThreadPool.wait_for_task_completion(t_ent_cut)
	var counts_after_cancel := GATE.take_counts()
	var stats_after_cancel := GATE.cpu_stats()
	var room_intact := GATE.has_room()
	rel_h1.post()
	rel_h2.post()
	WorkerThreadPool.wait_for_task_completion(t_h1)
	WorkerThreadPool.wait_for_task_completion(t_h2)
	GATE.frame_bytes = GATE.FRAME_BYTES
	var stats_ent_end := GATE.cpu_stats()
	_check(yielded_ok and waited_with_room and enter_res[0] == 0 and enter_uploaded[0] == 0
			and counts_after_cancel["surfaces"] == 0 and counts_after_cancel["bytes"] == 0 and room_intact
			and stats_after_cancel.x == 2 and stats_after_cancel.y == 0 and stats_after_cancel.z == 2
			and stats_ent_end.x == 0 and stats_ent_end.y == 0,
		"atomic enter() returns false with 0 upload bytes when cancelled waiting to reacquire CPU while both slots stay held (res=%d, bytes=%d)" % [
			enter_res[0], counts_after_cancel["bytes"]])

	# 16-thread live parity & off-fight non-blocking parity (3 simultaneous tasks run together off-fight without CPU gate slots).
	ProjectSettings.set_setting("threading/worker_pool/max_threads", 16)
	GATE.open(4928)
	DEATH.live_fight = false
	active_now[0] = 0
	peak_now[0] = 0
	order_seen.clear()
	var ent_off := Semaphore.new()
	var off_rel: Array[Semaphore] = []
	var off_tids: Array[int] = []
	var off_n := mini(OS.get_processor_count(), 3)
	for k in off_n:
		var r_s := Semaphore.new()
		off_rel.append(r_s)
		off_tids.append(WorkerThreadPool.add_task(GATE.run_cpu.bind(make_body.call("off%d" % k, ent_off, r_s), false), true, "g4_off"))
	for _k in off_n:
		ent_off.wait()
	lock.lock()
	var off_peak: int = peak_now[0]
	lock.unlock()
	var off_cpu_active := GATE.cpu_stats().x
	for r_s in off_rel:
		r_s.post()
	for tid in off_tids:
		WorkerThreadPool.wait_for_task_completion(tid)
	_check(off_peak == off_n and off_cpu_active == 0,
		"off-fight workers bypass live CPU gate concurrently (peak=%d/%d, gated_active=%d)" % [off_peak, off_n, off_cpu_active])

	ProjectSettings.set_setting("threading/worker_pool/max_threads", saved_threads)
	DEATH.live_fight = saved_live
	DEATH.live_breaches = 0
	fx.release(false)
	fx.free()


# ---- 2. UPLOAD_GATE budget and pilot.gd routing

func _check_upload_gate_and_pilot(world: Node3D) -> void:
	_check(GATE.FRAME_BYTES == (1 << 20) and GATE.MAX_DEBT == 3,
		"UPLOAD_GATE.FRAME_BYTES tightened to 1 MB with MAX_DEBT=3 (3 MB max overdraft)")
	GATE.frame_bytes = GATE.FRAME_BYTES
	GATE.take_counts()
	GATE.refill(49281)
	_check(GATE.has_room(), "freshly refilled gate reports has_room()")
	var half_mb := 512 << 10
	var ok1 := GATE.try_take_main(half_mb, false)
	var ok2 := GATE.try_take_main(half_mb, false)
	var blocked3 := not GATE.try_take_main(1024, false)
	var overdraft_ok := GATE.try_take_main(256 << 10, true)
	var counts := GATE.take_counts()
	_check(ok1 and ok2 and blocked3 and overdraft_ok and not GATE.has_room() and counts["surfaces"] == 3 and counts["bytes"] == (half_mb * 2 + (256 << 10)),
		"try_take_main accurately debits live frame share and blocks optional uploads when exhausted")

	# Preserve test harnesses (_apart) that park _left below -MAX_DEBT * frame_bytes.
	GATE._lock.lock()
	GATE._left = -(1 << 40)
	GATE._lock.unlock()
	var sentinel_ok := GATE.try_take_main(4096, true)
	GATE._lock.lock()
	var preserved := GATE._left == -(1 << 40)
	GATE._lock.unlock()
	GATE.open(49281)
	GATE.take_counts()
	_check(sentinel_ok and preserved, "try_take_main preserves test-harness _left sentinels below -MAX_DEBT * frame_bytes")

	# Verify pilot._painted_mesh charges UPLOAD_GATE and _finalize_scrap_results yields when live frame is full.
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": null, "shake": 0.0, "seed": 49282})
	var ship = _box_ship(world, fx, "scrap_ship", "sunward", "Battleship", Vector3.ZERO)
	var specs := PILOT._scrap_specs(PILOT.SUNWARD)
	for sp in specs:
		PILOT._baked_scrap(String(sp["path"]))
	var prep := {"rows": {}, "first": {}, "interior_source": PILOT._interior_source(ship), "load_idx": specs.size()}
	var work := PILOT._build_scrap_work(fx, ship, PILOT.SUNWARD, specs, prep)
	PILOT._run_scrap_worker(work)
	prep["worker"] = work
	prep["worker_idx"] = 0

	# Set tiny 1-byte live gate so _finalize_scrap_results yields after 1 piece per frame, then drains all pieces.
	GATE.frame_bytes = 1
	GATE.refill(49282)
	GATE.take_counts()
	var steps := 0
	var yielded := false
	while steps < specs.size() + 4:
		steps += 1
		var done := PILOT._finalize_scrap_results(fx, ship, prep, Time.get_ticks_usec() + 5_000_000)
		if done:
			break
		yielded = true
		fx.step(DT)
		GATE.refill(49282)
	var scrap_counts := GATE.take_counts()
	GATE.open(49282)
	GATE.frame_bytes = GATE.FRAME_BYTES
	var rows: Dictionary = prep["rows"]
	_check(yielded and rows.size() == specs.size() and steps >= 2 and scrap_counts["surfaces"] >= specs.size() * 2 and scrap_counts["bytes"] > 0,
		"pilot._finalize_scrap_results routes uploads through UPLOAD_GATE and yields across %d frames (%d/%d pieces, %d surfaces)" % [
			steps, rows.size(), specs.size(), scrap_counts["surfaces"]])

	# Multi-ship depleted live frame: 4 ready scrap preps share 1 bounded overdraft per fx.step_count, then all 4 finish cleanly.
	var ms_ships: Array = []
	var ms_preps: Array = []
	for i in 4:
		var ms = _box_ship(world, fx, "ms_scrap_%d" % i, "sunward", "Battleship", Vector3((i + 1) * 35.0, 0, 0))
		var p_d := {"rows": {}, "first": {}, "interior_source": PILOT._interior_source(ms), "load_idx": specs.size()}
		var w_d := PILOT._build_scrap_work(fx, ms, PILOT.SUNWARD, specs, p_d)
		PILOT._run_scrap_worker(w_d)
		p_d["worker"] = w_d
		p_d["worker_idx"] = 0
		ms_ships.append(ms)
		ms_preps.append(p_d)
	GATE.frame_bytes = 1
	GATE.refill(49282)
	GATE.try_take_main(1024, true)   # exhaust live frame share before any ship finalizes
	GATE.take_counts()
	fx.step(DT)
	for i in 4:
		PILOT._finalize_scrap_results(fx, ms_ships[i], ms_preps[i], Time.get_ticks_usec() + 5_000_000)
	var first_step_pieces := 0
	for p_d: Dictionary in ms_preps:
		first_step_pieces += (p_d["rows"] as Dictionary).size()
	var drain_steps := 0
	var all_done := false
	while drain_steps < specs.size() * 4 + 8:
		drain_steps += 1
		fx.step(DT)
		GATE.refill(49282)
		GATE.try_take_main(1024, true)
		var remaining := 0
		for i in 4:
			if (ms_preps[i]["rows"] as Dictionary).size() < specs.size():
				if not PILOT._finalize_scrap_results(fx, ms_ships[i], ms_preps[i], Time.get_ticks_usec() + 5_000_000):
					remaining += 1
		if remaining == 0:
			all_done = true
			break
	GATE.open(49282)
	GATE.frame_bytes = GATE.FRAME_BYTES
	GATE.take_counts()
	var ms_full := all_done and ms_preps.all(func(p_d: Dictionary) -> bool: return (p_d["rows"] as Dictionary).size() == specs.size())
	_check(first_step_pieces == 1 and ms_full,
		"4 ready scrap preps on one depleted live frame upload at most 1 piece total (%d on step 1) and drain cleanly across %d steps" % [
			first_step_pieces, drain_steps])

	# Verify _mount_scrap disables 4-cascade shadow casting and _warm_scrap_draws warms shadowless.
	var mounted := PILOT._mount_scrap(prep["first"])
	_check(mounted.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		"PILOT._mount_scrap disables shadow casting on small thrown scrap plates")
	mounted.free()
	while not PILOT.warm_scrap(fx, ship):
		pass
	var warm_tmp := Node3D.new()
	world.add_child(warm_tmp)
	fx._warm_seen.clear()
	fx._warm_scrap_draws(warm_tmp, ship)
	var warm_children := warm_tmp.get_children()
	var all_warm_shadow_off := not warm_children.is_empty() and warm_children.all(func(n: Node) -> bool:
		return n is MeshInstance3D and (n as MeshInstance3D).cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF)
	_check(all_warm_shadow_off, "fx._warm_scrap_draws warms scrap proxies shadowless (%d draws)" % warm_children.size())
	warm_tmp.free()
	fx.release(false)
	fx.free()


# ---- 3. Debris shadows and WreckHull hero-only shadows

func _check_shadows(world: Node3D) -> void:
	_check(is_equal_approx(DEATH.DEBRIS_REST_S, 3.5) and DEATH.DEBRIS_REST_S > DEATH.DEBRIS_FREE_S and DEATH.DEBRIS_REST_S > DEATH.DEBRIS_WOKEN_S,
		"DEBRIS_REST_S tightened to 3.5 s (> DEBRIS_FREE_S and DEBRIS_WOKEN_S)")
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": null, "shake": 0.0, "seed": 49283})
	fx.dstate["wreck_fate_force"] = "hulk"
	DEATH.spawn_debris(fx, Vector3.ZERO, Vector3.ZERO, 2, 0.2 * fx.unit, 0.4)
	DEATH.spawn_debris(fx, Vector3(5, 0, 0), Vector3.ZERO, 2, 0.5 * fx.unit, 0.4)
	DEATH.spawn_debris(fx, Vector3(10, 0, 0), Vector3.ZERO, 1, 0.8 * fx.unit, 0.4)
	var pool: Array = fx.dstate["debris"]
	var small_off := (pool[0].get_node("mesh") as MeshInstance3D).cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF \
		and (pool[1].get_node("mesh") as MeshInstance3D).cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var med_on := (pool[2].get_node("mesh") as MeshInstance3D).cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON \
		and (pool[3].get_node("mesh") as MeshInstance3D).cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var large_on := (pool[4].get_node("mesh") as MeshInstance3D).cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	DEATH._park_plate(fx, pool[2])
	var park_off := (pool[2].get_node("mesh") as MeshInstance3D).cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_check(small_off and med_on and large_on and park_off,
		"pooled debris disables shadows for sc==0 shards, keeps shadows for sc>=1 slabs, and parks shadowless")

	# Real capital breakup: hero main WreckHull keeps shadows, secondary wreck chunks disable shadows.
	var cap = _box_ship(world, fx, "cap_shadow", "hullbreakers", "Battleship", Vector3.ZERO, [-4.0, 4.0])
	cap.set_meta("breakup_force", "three")
	fx.death("cap_shadow", "blast")
	for _f in 360:
		fx.step(DT)
		await process_frame
		if cap.has_meta("death_hidden"):
			break
	var wrecks: Array = fx.dstate.get("wrecks", [])
	var hero_on := 0
	var sec_off := 0
	var total_hulls := 0
	if not wrecks.is_empty():
		for nd: Node3D in wrecks[0]["nodes"]:
			var wh := nd.get_node_or_null("WreckHull") as MeshInstance3D
			if wh != null:
				total_hulls += 1
				if wh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON:
					hero_on += 1
				elif wh.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
					sec_off += 1
	_check(total_hulls >= 2 and hero_on == 1 and sec_off == total_hulls - 1,
		"capital breakup keeps shadows on hero main WreckHull only (hero_on=%d, secondary_off=%d, total=%d)" % [hero_on, sec_off, total_hulls])
	fx.release(false)
	fx.free()


# ---- 4. Simultaneous capital split staggering

func _check_split_stagger(world: Node3D) -> void:
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.pace = 1
	fx.setup({"quality": "high", "camera": null, "shake": 0.0, "seed": 49284})
	var caps: Array = []
	for i in 4:
		caps.append(_box_ship(world, fx, "cap%d" % i, "sunward", "Battleship", Vector3(i * 40.0, 0, 0)))
	fx.step(DT)
	# 2-arg contract: non-capital split at deadline never waits.
	_check(fx.take_split_turn(caps[0], fx.now + 1.0) and fx.take_split_turn(caps[1], fx.now),
		"2-arg take_split_turn preserves non-capital deadline pass-through")
	# 3-arg capital stagger: 4 simultaneous capitals past deadline open 1 per step across 4 consecutive steps.
	var opened_steps := {}
	var done_caps := {}
	for step_i in 6:
		fx.step(DT)
		for s in caps:
			if done_caps.has(s.id):
				continue
			if fx.take_split_turn(s, fx.now - 1.0, true):
				done_caps[s.id] = fx.step_count
				opened_steps[fx.step_count] = int(opened_steps.get(fx.step_count, 0)) + 1
	var max_per_step := 0
	for n in opened_steps.values():
		max_per_step = maxi(max_per_step, int(n))
	_check(done_caps.size() == 4 and max_per_step == 1 and opened_steps.size() == 4,
		"4 simultaneous capitals past deadline stagger to 1 per step across 4 consecutive steps (%s)" % [done_caps])

	# End-to-end live paced breakup of 2 simultaneous capitals past deadline through _break_up_when_ready.
	var s_a = caps[0]
	var s_b = caps[1]
	fx.death(s_a.id, "blast")
	fx.death(s_b.id, "blast")
	var broke_step := {}
	for _i in 400:
		fx.step(DT)
		await process_frame
		for s in [s_a, s_b]:
			if s.has_meta("death_hidden") and not broke_step.has(s.id):
				broke_step[s.id] = fx.step_count
		if broke_step.size() == 2:
			break
	_check(broke_step.size() == 2 and broke_step[s_a.id] != broke_step[s_b.id] and fx.wreck_pieces(s_a.id) >= 2 and fx.wreck_pieces(s_b.id) >= 2,
		"two simultaneous paced capitals break up on distinct steps with full wreck pieces (%s)" % [broke_step])

	# 4 simultaneous breached capitals hitting the saved-cut fallback path (cut_stale_fallback + stalled recut):
	# take_split_turn must gate BEFORE discarding either cut so all 4 install real pieces on 4 distinct steps.
	var fb_fx := FX.new()
	world.add_child(fb_fx)
	fb_fx.manual = true
	fb_fx.pace = 0
	fb_fx.setup({"quality": "low", "camera": null, "shake": 0.0, "seed": 492841})
	var fb_ships: Array = []
	for i in 4:
		var fs = _box_ship(world, fb_fx, "fb%d" % i, "hullbreakers", "Battleship", Vector3(i * 45.0, 0, 50.0))
		DEATH.precompute(fb_fx, fs, "blast", true)
		while not DEATH.finish_precompute(fb_fx, fs):
			await process_frame
		var saved_cut: Dictionary = fs.get_meta("cut_job", {})
		fb_fx.finish_death_pieces_now(fs, saved_cut, true)
		fb_ships.append(fs)
	fb_fx.pace = 1
	var stuck_sem := Semaphore.new()
	var stuck_tids: Array[int] = []
	var prev_wall: float = DEATH.cold_cut_wall
	DEATH.cold_cut_wall = 0.1
	var setup_fallbacks := 0
	for fs in fb_ships:
		fs.damage_revision += 1
		fb_fx.death(fs.id, "blast")
		if fs.has_meta("cut_stale_fallback"):
			setup_fallbacks += 1
		var old_tid: int = int(fs.get_meta("cut_task")) if fs.has_meta("cut_task") else -1
		if old_tid >= 0:
			fb_fx.collect_death_cut(old_tid)
		var stid: int = fb_fx.submit_death_cut(func() -> void: stuck_sem.wait())
		stuck_tids.append(stid)
		fs.set_meta("cut_task", stid)
		fs.remove_meta("cut_work")
	var max_dl: float = float(fb_fx.now)
	for fs in fb_ships:
		var tl = fs.get_meta("death_timeline", null)
		var dl: float = float(fs.get_meta("death_start", 0.0)) + (float(tl.end) if tl != null else 0.0)
		max_dl = maxf(max_dl, dl)
		fs.set_meta("death_wall_usec", Time.get_ticks_usec() - int((DEATH.cold_cut_wall + DEATH.PUBLICATION_GRACE + 0.5) * 1e6))
	# Advance past all 4 capitals' split deadlines and wall timeout on one step: fx.death's scheduled callbacks fire together.
	fb_fx.now = max_dl + 0.1
	fb_fx._clear_paced()
	fb_fx.step(DT)
	# Immediately after step 0: exactly 1 ship installed via fallback, and the 3 deferred ships keep cut_stale_fallback + cut_task intact.
	var fb_step_map := {}
	var deferred_kept := 0
	for fs in fb_ships:
		if fs.has_meta("death_hidden"):
			fb_step_map[fs.id] = fb_fx.step_count
		elif fs.has_meta("cut_stale_fallback") and fs.has_meta("cut_task"):
			deferred_kept += 1
	for _k in 8:
		fb_fx.step(DT)
		await process_frame
		for fs in fb_ships:
			if fs.has_meta("death_hidden") and not fb_step_map.has(fs.id):
				fb_step_map[fs.id] = fb_fx.step_count
		if fb_step_map.size() == 4:
			break
	for _k in stuck_tids.size():
		stuck_sem.post()
	for tid in stuck_tids:
		fb_fx.join_death_cut(tid)
	DEATH.cold_cut_wall = prev_wall
	var distinct_steps := {}
	var all_real_pieces := fb_step_map.size() == 4
	for fs in fb_ships:
		if fb_step_map.has(fs.id):
			distinct_steps[fb_step_map[fs.id]] = true
		if fb_fx.wreck_pieces(fs.id) < 2 or str(fs.get_meta("death_split_route", "none")) == "none":
			all_real_pieces = false
	_check(setup_fallbacks == 4 and deferred_kept == 3 and distinct_steps.size() == 4 and all_real_pieces,
		"4 simultaneous saved-cut fallbacks preserve cuts while deferred (%d/4 armed, %d kept) and install real pieces on 4 distinct steps (%s)" % [
			setup_fallbacks, deferred_kept, fb_step_map])
	fb_fx.release(false)
	fb_fx.free()
	fx.release(false)
	fx.free()


# ---- 5. _rcs_vents() cache differential parity

func _ref_rcs_vents(ship) -> Array:
	var rows: Array = []
	if not bool(ship.hull.rcs_mouths_authored):
		return rows
	var mid: Vector3 = ship.hull.c
	var L: float = ship.hull.L
	for pt: Dictionary in ship.hull.points.get("rcs", []):
		var mn: Vector3 = ship.hull._valid_rcs_dir(pt)
		if mn == Vector3.ZERO:
			continue
		var p: Vector3 = pt["p"]
		var t := -mn
		rows.append([((p - mid) / L).cross(t).dot(ship._rv) * 4.0 + t.dot(ship._pv) / L * 40.0, p, t])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	return rows


func _check_rcs_vent_cache(world: Node3D) -> void:
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": null, "shake": 0.0, "seed": 49285})
	var ship = _box_ship(world, fx, "rcs_ship", "meridian", "Cruiser", Vector3.ZERO)
	ship.hull.rcs_mouths_authored = true
	var vents: Array = []
	var dirs := [
		Vector3(0.25, 0.35, -0.90).normalized(),
		Vector3(0.25, 0.35, 0.90).normalized(),
		Vector3(-0.30, -0.50, -0.81).normalized(),
		Vector3(-0.30, -0.50, 0.81).normalized(),
		Vector3(0.95, 0.15, -0.25).normalized(),
		Vector3(0.95, 0.15, 0.25).normalized(),
		Vector3(0.0, 0.707, -0.707).normalized(),
		Vector3(0.0, -0.707, 0.707).normalized(),
	]
	for i in dirs.size():
		var p := Vector3(-6.0 + float(i) * 1.8, -0.5 + float(i % 2), -2.2 if i % 2 == 0 else 2.2)
		vents.append({"p": p, "mouth_dir": dirs[i], "mouths": [p + dirs[i] * 0.1]})
	ship.hull.points["rcs"] = vents
	var rng := RandomNumberGenerator.new()
	rng.seed = 49285
	var mismatches := 0
	for k in 120:
		if k % 3 != 0:
			ship._rv = Vector3(rng.randf_range(-0.3, 0.3), rng.randf_range(-0.3, 0.3), rng.randf_range(-0.3, 0.3))
			ship._pv = Vector3(rng.randf_range(-4.0, 4.0), rng.randf_range(-2.0, 2.0), rng.randf_range(-4.0, 4.0))
		var got: Array = ship._rcs_vents()
		var want: Array = _ref_rcs_vents(ship)
		if got != want:
			mismatches += 1
	# Verify cache hit returns equivalent copy and mutating caller return does not poison cache.
	var cached1: Array = ship._rcs_vents()
	cached1.clear()
	var cached2: Array = ship._rcs_vents()
	var copy_safe := cached2.size() == dirs.size() and cached2 == _ref_rcs_vents(ship)
	# Verify cache invalidates cleanly when vents list or authored flag changes.
	ship.hull.points["rcs"] = vents.slice(0, 3)
	var resized: Array = ship._rcs_vents()
	var resize_ok := resized.size() == 3 and resized == _ref_rcs_vents(ship)
	ship.hull.rcs_mouths_authored = false
	var unauthored_empty: bool = ship._rcs_vents().is_empty()
	_check(mismatches == 0 and copy_safe and resize_ok and unauthored_empty,
		"_rcs_vents() matches brute-force reference across 120 seeded vectors (mismatches=%d) with safe cache hit & invalidation" % mismatches)
	fx.release(false)
	fx.free()


# ---- 6. battle._mark_camera() shake & micro-punch immunity + one-shot settle refresh

func _refresh_plate_if_needed(b: LightBattle, sv: SHIP_VIEW, pc: BATTLE.PlateProjection, vs: Vector2, force_flag := false) -> bool:
	if not force_flag and pc.current(sv, b._plate_cam_gen):
		return false
	var position_3d: Vector3 = sv.visual_position()
	pc.generation = b._plate_cam_gen
	pc.center = position_3d
	pc.facing = sv.global_basis
	pc.pivot = sv.hull_pivot.basis if is_instance_valid(sv.hull_pivot) else Basis.IDENTITY
	pc.yaw = sv._rest_y
	pc.scale = sv._rest_k
	pc.size = Vector3(sv.L, sv.half_w, sv.half_h)
	pc.hold(sv)
	pc.anchor = b.cam.unproject_position(position_3d)
	pc.box = b._ship_hull_box(sv, vs)
	return true


func _rect_approx(a: Rect2, b: Rect2, eps := 1e-2) -> bool:
	return a.position.distance_to(b.position) <= eps and a.size.distance_to(b.size) <= eps


func _guide_approx(a: Dictionary, b: Dictionary, eps := 1e-2) -> bool:
	if a.is_empty() or b.is_empty():
		return a.is_empty() and b.is_empty()
	return (a["at"] as Vector2).distance_to(b["at"] as Vector2) <= eps and (a["dir"] as Vector2).distance_to(b["dir"] as Vector2) <= eps


func _check_mark_camera_shake_immunity(world: Node3D) -> void:
	var vp := SubViewport.new()
	vp.size = Vector2i(1920, 1080)
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	world.add_child(vp)
	var b := LightBattle.new()
	vp.add_child(b)
	var cam := CAM_RIG.new()
	b.add_child(cam)
	cam.r = 170.0
	cam.a = -PI * 0.5
	cam.b = 0.98
	cam.t = Vector3.ZERO
	cam.fov = 38.0
	cam.snap()
	var fx := FX.new()
	b.add_child(fx)
	fx.manual = true
	fx.setup({"camera": cam, "quality": "high", "shake": 1.0, "seed": 49286})
	b.cam = cam
	b.gfx = fx
	var vs := Vector2(vp.size)
	b._frame_area = Rect2(Vector2.ZERO, vs)
	b._frame_regions = [b._frame_area]
	b._visible_regions = [b._frame_area]
	b._guide_regions = [b._frame_area]
	b._guide_visible = [b._frame_area]

	# Stationary on-screen ShipView (off-center so FOV punch displaces anchor clearly) + off-screen edge-guide target.
	var sv := SHIP_VIEW.new()
	sv.set_process(false)
	b.add_child(sv)
	sv.position = Vector3(45.0, 0.0, -24.0)
	sv.L = 16.0
	sv.half_w = 3.0
	sv.half_h = 2.0
	var offscreen_pos := Vector3(260.0, 0.0, -40.0)
	var pc := BATTLE.PlateProjection.new()
	var memo := BATTLE.GuideMemo.new()

	b._mark_camera(vs)
	var base_gen := b._plate_cam_gen
	_refresh_plate_if_needed(b, sv, pc, vs, true)
	var ref_anchor := pc.anchor
	var ref_box := pc.box
	var ref_guide := b._edge_guide(memo, offscreen_pos).duplicate()
	_check(ref_box.has_area() and not ref_guide.is_empty(),
		"stationary ship fixture yields non-empty settled hull box and off-screen edge guide")

	# 30 seeded trauma shake offsets keep _plate_cam_gen constant while shaking h_offset/v_offset.
	# Mid-shake hover/refresh caches the displaced anchor, box, and edge guide; settling to rest MUST bump
	# _plate_cam_gen ONCE and snap anchor, hull box, and edge guide back to the exact settled projections.
	var rng := RandomNumberGenerator.new()
	rng.seed = 49286
	var max_offset := 0.0
	for _i in 30:
		cam.shake_offset = Vector2(rng.randf_range(-0.6, 0.6), rng.randf_range(-0.6, 0.6))
		cam._apply()
		max_offset = maxf(max_offset, Vector2(cam.h_offset, cam.v_offset).length())
		b._mark_camera(vs)
	var shake_gen := b._plate_cam_gen
	cam.shake_offset = Vector2(0.85, -0.65)
	cam._apply()
	b._mark_camera(vs)
	var shake_gen_peak := b._plate_cam_gen
	_refresh_plate_if_needed(b, sv, pc, vs, true)   # simulate hover/flag refresh mid-shake
	memo.gen = -1
	var shaken_guide := b._edge_guide(memo, offscreen_pos).duplicate()
	var shaken_disp := pc.anchor.distance_to(ref_anchor)
	cam.shake_offset = Vector2.ZERO
	cam._apply()
	b._mark_camera(vs)
	var settled_shake_gen := b._plate_cam_gen
	var refreshed_on_settle := _refresh_plate_if_needed(b, sv, pc, vs, false)
	var settled_guide := b._edge_guide(memo, offscreen_pos).duplicate()
	b._mark_camera(vs)
	var steady_after_shake := b._plate_cam_gen == settled_shake_gen
	_check(shake_gen == base_gen and shake_gen_peak == base_gen and max_offset > 0.2 and shaken_disp > 1.0
			and settled_shake_gen == base_gen + 1 and refreshed_on_settle and steady_after_shake
			and pc.anchor.distance_to(ref_anchor) < 1e-2 and _rect_approx(pc.box, ref_box)
			and _guide_approx(settled_guide, ref_guide) and not _guide_approx(shaken_guide, ref_guide, 0.1),
		"_mark_camera stays calm across 30 shake frames, bumps once on settle, and snaps mid-shake anchor/box/guide back (disp=%.2f px)" % shaken_disp)

	# Transient combat FOV micro-punch (38.0 -> 37.2 -> 38.0 deg): stays calm while punched, bumps ONCE on settle,
	# and restores mid-punch refreshed anchor, hull box, and a border-clipped edge guide to exact settled 38.0 deg values.
	var border_px := Vector2(vs.x - 10.0, vs.y * 0.5)
	var border_pos: Vector3 = cam.project_ray_origin(border_px) + cam.project_ray_normal(border_px) * 170.0
	var border_memo := BATTLE.GuideMemo.new()
	var ref_border_guide := b._edge_guide(border_memo, border_pos).duplicate()
	var pre_punch_gen := b._plate_cam_gen
	fx._fov_base = 38.0
	fx._fov_set = 37.2
	cam.fov = 37.2
	cam._apply()
	b._mark_camera(vs)
	var punch_gen := b._plate_cam_gen
	_refresh_plate_if_needed(b, sv, pc, vs, true)   # simulate hover/flag refresh mid-punch
	border_memo.gen = -1
	var punched_border_guide := b._edge_guide(border_memo, border_pos).duplicate()
	var punched_disp := pc.anchor.distance_to(ref_anchor)
	var punched_box_diff := not _rect_approx(pc.box, ref_box, 0.25)
	fx._fov_set = -1.0
	cam.fov = 38.0
	cam._apply()
	b._mark_camera(vs)
	var settled_punch_gen := b._plate_cam_gen
	var refreshed_after_punch := _refresh_plate_if_needed(b, sv, pc, vs, false)
	var after_punch_border_guide := b._edge_guide(border_memo, border_pos).duplicate()
	b._mark_camera(vs)
	var steady_after_punch := b._plate_cam_gen == settled_punch_gen
	_check(ref_border_guide.is_empty() and not punched_border_guide.is_empty() and after_punch_border_guide.is_empty()
			and punch_gen == pre_punch_gen and punched_disp > 1.0 and punched_box_diff
			and settled_punch_gen == pre_punch_gen + 1 and refreshed_after_punch and steady_after_punch
			and pc.anchor.distance_to(ref_anchor) < 1e-2 and _rect_approx(pc.box, ref_box),
		"_mark_camera stays calm during 38->37.2 deg punch, bumps once on return to 38, and snaps anchor/box/border-guide back (disp=%.2f px)" % punched_disp)

	# Real camera movements MUST still increment _plate_cam_gen immediately on every single change,
	# and a steady non-zero screen_shift without shake must NOT trigger spurious settle bumps.
	var before := b._plate_cam_gen
	cam.a += 0.05; cam.snap(); b._mark_camera(vs)
	var d_orbit := b._plate_cam_gen - before; before = b._plate_cam_gen
	cam.t += Vector3(12.0, 0.0, -6.0); cam.snap(); b._mark_camera(vs)
	var d_pan := b._plate_cam_gen - before; before = b._plate_cam_gen
	cam.r = 95.0; cam.snap(); b._mark_camera(vs)
	var d_zoom := b._plate_cam_gen - before; before = b._plate_cam_gen
	cam.screen_shift = 180.0; cam._apply(); b._mark_camera(vs)
	var d_shift := b._plate_cam_gen - before; before = b._plate_cam_gen
	b._mark_camera(vs)
	var d_shift_steady := b._plate_cam_gen - before; before = b._plate_cam_gen
	cam.fov = 45.0; cam._apply(); b._mark_camera(vs)
	var d_fov := b._plate_cam_gen - before; before = b._plate_cam_gen
	b._mark_camera(Vector2(2560, 1440))
	var d_vp := b._plate_cam_gen - before
	_check([d_orbit, d_pan, d_zoom, d_shift, d_shift_steady, d_fov, d_vp] == [1, 1, 1, 1, 0, 1, 1],
		"_mark_camera increments immediately on orbit, pan, zoom, screen_shift (calm steady), real FOV, and resize (%s)" % [
			[d_orbit, d_pan, d_zoom, d_shift, d_shift_steady, d_fov, d_vp]])
	fx.release(false)
	vp.free()


# ---- 7. UPLOAD_GATE.run_cpu concurrent multi-thread skip_stopped & slot-cap barrier verification

func _check_run_cpu_concurrent_skip_stopped() -> void:
	var saved_threads = ProjectSettings.get_setting("threading/worker_pool/max_threads", -1)
	var pool_cap := int(saved_threads)
	var pool := OS.get_processor_count() if pool_cap <= 0 else pool_cap
	var n := clampi(pool, 2, 4)
	var lock := Mutex.new()
	var ran_ok := [0]
	var ran_skip := [0]
	var ran_noskip := [0]
	var stop_true := func() -> bool: return true
	var stop_false := func() -> bool: return false
	var count_ok := func() -> void:
		lock.lock()
		ran_ok[0] += 1
		lock.unlock()
	var count_skip := func() -> void:
		lock.lock()
		ran_skip[0] += 1
		lock.unlock()
	var count_noskip := func() -> void:
		lock.lock()
		ran_noskip[0] += 1
		lock.unlock()

	var expect_ok := 0
	var expect_noskip := 0
	var parked_all := true
	var max_live_peak := 0

	for mode in 2:
		var live_mode := mode == 1
		if live_mode:
			ProjectSettings.set_setting("threading/worker_pool/max_threads", 4)
			GATE.refill(49287)
		else:
			GATE.open(49287)
		GATE.cpu_stats(true)
		for _r in 8:
			var ready_sem := Semaphore.new()
			var go_sem := Semaphore.new()
			var tids: Array[int] = []
			for i in n:
				var kind := i % 3
				var work_cb: Callable = count_ok
				var stop_cb: Callable = stop_false
				var do_skip := true
				if kind == 0:
					work_cb = count_skip
					stop_cb = stop_true
					do_skip = true
				elif kind == 1:
					work_cb = count_ok
					stop_cb = stop_false
					do_skip = true
					expect_ok += 1
				else:
					work_cb = count_noskip
					stop_cb = stop_true
					do_skip = false
					expect_noskip += 1
				tids.append(WorkerThreadPool.add_task(func() -> void:
					ready_sem.post()
					go_sem.wait()
					GATE.run_cpu(work_cb, false, stop_cb, Callable(), do_skip)
				, true, "g4_run_cpu_skip"))
			var parked := 0
			var deadline := Time.get_ticks_msec() + 5000
			while parked < n and Time.get_ticks_msec() < deadline:
				if ready_sem.try_wait():
					parked += 1
				else:
					OS.delay_msec(1)
			go_sem.post(n)
			if parked != n:
				parked_all = false
			for tid in tids:
				WorkerThreadPool.wait_for_task_completion(tid)
		if live_mode:
			max_live_peak = GATE.cpu_stats().z
			GATE.open(49287)

	ProjectSettings.set_setting("threading/worker_pool/max_threads", saved_threads)
	var end_stats := GATE.cpu_stats()
	_check(parked_all and ran_skip[0] == 0 and ran_ok[0] == expect_ok and ran_noskip[0] == expect_noskip
			and max_live_peak <= 2 and end_stats.x == 0 and end_stats.y == 0,
		"run_cpu concurrent barrier skip_stopped semantics & live cap (n=%d, skip_ran=%d, ok=%d/%d, noskip=%d/%d, live_peak=%d)" % [
			n, ran_skip[0], ran_ok[0], expect_ok, ran_noskip[0], expect_noskip, max_live_peak])
