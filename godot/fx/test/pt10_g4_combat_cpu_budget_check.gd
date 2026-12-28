extends SceneTree
## Issue 4928 (PT10 G4-1): Global combat CPU wall-time and worker-budget invariants.
## Seeded/differential verification across all 6 G4-1 optimizations:
##   1. Live combat worker-pool budget cap (<= 50% of logical cores, floor >= 1 on 4-core hosts), breach/scrap
##      priority & concurrency throttling during live fights while preserving off-fight / 4-core compatibility.
##   2. UPLOAD_GATE 1 MB live frame budget, non-blocking try_take_main (preserving test _apart sentinel), and
##      pilot.gd surface upload routing + frame-yield finalization parity.
##   3. Debris shadow pruning (sc == 0 OFF, sc >= 1 ON, park OFF), DEBRIS_REST_S, pilot scrap shadow OFF,
##      WreckHull hero-only shadow casting, and _wreck_lods 75-degree bevel simplification with rim preservation.
##   4. Simultaneous capital split 1-frame stagger past deadline while preserving 2-arg non-capital deadline contract.
##   5. fx_ship._rcs_vents() static lever + sorted-row cache: 120-case seeded differential parity and invalidation.
##   6. battle._mark_camera() immunity to combat trauma shake and micro-punch FOV wobble with instant real pose tracking.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const PILOT := preload("res://fx/layers/pilot.gd")
const GATE := preload("res://fx/fx_upload_gate.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const CAM_RIG := preload("res://render/camera_rig.gd")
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
	await _check_shadows_and_wreck_lods(world)
	await _check_split_stagger(world)
	_check_rcs_vent_cache(world)
	_check_mark_camera_shake_immunity(world)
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

	# Live breach_room cap drops from BREACH_REBUILD_CAP (3) to LIVE_BREACH_REBUILD_CAP (2) during live_fight.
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
	DEATH.live_fight = saved_live
	_check(off_room and not live_room and dead_room and FX.LIVE_BREACH_REBUILD_CAP == 2,
		"breach_room enforces LIVE_BREACH_REBUILD_CAP=2 during live_fight while keeping off-fight=3 and dead ships exempt")

	# Scrap worker concurrency cap during live fight (LIVE_SCRAP_WORKERS = 1).
	var scrap_ship = ships[0]
	var dummy_key := PILOT.SUNWARD
	var specs := PILOT._scrap_specs(dummy_key)
	for sp in specs:
		PILOT._baked_scrap(String(sp["path"]))
	GATE.refill(4928)
	fx._scrap_tasks[999901] = PILOT.ScrapWork.new()
	var staggered := not PILOT.prepare_scrap_async(fx, scrap_ship, dummy_key, Time.get_ticks_usec() + 5_000_000, false)
	var prep_state: Dictionary = scrap_ship.get_meta("pilot_scrap_paint", {})
	fx._scrap_tasks.erase(999901)
	GATE.open(4928)
	_check(staggered and not prep_state.has("worker_tid") and PILOT.LIVE_SCRAP_WORKERS == 1,
		"prepare_scrap_async staggers extra scrap workers during live fight when LIVE_SCRAP_WORKERS is full")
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
		GATE.refill(49282)
	var scrap_counts := GATE.take_counts()
	GATE.open(49282)
	GATE.frame_bytes = GATE.FRAME_BYTES
	var rows: Dictionary = prep["rows"]
	_check(yielded and rows.size() == specs.size() and steps >= 2 and scrap_counts["surfaces"] >= specs.size() * 2 and scrap_counts["bytes"] > 0,
		"pilot._finalize_scrap_results routes uploads through UPLOAD_GATE and yields across %d frames (%d/%d pieces, %d surfaces)" % [
			steps, rows.size(), specs.size(), scrap_counts["surfaces"]])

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


# ---- 3. Debris shadows, WreckHull hero-only shadows, and _wreck_lods 75 deg bevels

func _check_shadows_and_wreck_lods(world: Node3D) -> void:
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

	# _wreck_lods: 45-degree beveled folded strip simplifies under 75-degree split angle while keeping rim edges intact.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var cols := 24
	var rows_n := 14
	for z in rows_n + 1:
		for x in cols + 1:
			var fx_p := float(x) - float(cols) * 0.5
			var fz_p := float(z) - float(rows_n) * 0.5
			var fy_p := -absf(fz_p) * 0.45 if absf(fz_p) > 2.0 else 0.0   # ~45 deg fold along bevel
			var pos := Vector3(fx_p, fy_p, fz_p)
			st.set_uv(Vector2(float(x) / cols, float(z) / rows_n))
			st.add_vertex(pos)
	for z in rows_n:
		for x in cols:
			var a := z * (cols + 1) + x
			var b := a + 1
			var c := a + cols + 1
			var d := c + 1
			st.add_index(a); st.add_index(b); st.add_index(d)
			st.add_index(a); st.add_index(d); st.add_index(c)
	st.generate_normals()
	var bevel_mesh := st.commit()
	var arr := bevel_mesh.surface_get_arrays(0)
	var orig_idx: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
	var lods := DEATH._wreck_lods(arr, false)
	var capped_lods := DEATH._wreck_lods(arr, true)
	var rim := DEATH._open_edges(orig_idx)
	var rim_ok := true
	for lvl: PackedInt32Array in capped_lods.values():
		if DEATH._open_edges(lvl) != rim:
			rim_ok = false
	var min_tris := orig_idx.size()
	for lvl: PackedInt32Array in lods.values():
		min_tris = mini(min_tris, lvl.size())
	_check(not lods.is_empty() and min_tris < orig_idx.size() and rim_ok,
		"_wreck_lods simplifies beveled armor hull (%d -> %d indices) and preserves torn rim edges" % [orig_idx.size(), min_tris])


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


# ---- 6. battle._mark_camera() shake & micro-punch immunity

func _check_mark_camera_shake_immunity(world: Node3D) -> void:
	var b := LightBattle.new()
	world.add_child(b)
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
	var vs := Vector2(1920, 1080)
	b._mark_camera(vs)
	var base_gen := b._plate_cam_gen

	# 30 seeded trauma shake offsets must keep _plate_cam_gen constant while still shaking cam.h_offset/v_offset.
	var rng := RandomNumberGenerator.new()
	rng.seed = 49286
	var max_offset := 0.0
	for _i in 30:
		cam.shake_offset = Vector2(rng.randf_range(-0.6, 0.6), rng.randf_range(-0.6, 0.6))
		cam._apply()
		max_offset = maxf(max_offset, Vector2(cam.h_offset, cam.v_offset).length())
		b._mark_camera(vs)
	var shake_gen := b._plate_cam_gen
	cam.shake_offset = Vector2.ZERO
	cam._apply()
	b._mark_camera(vs)
	_check(shake_gen == base_gen and b._plate_cam_gen == base_gen and max_offset > 0.2,
		"_mark_camera ignores 30 combat shake perturbations while h_offset/v_offset still shake (gen=%d->%d, max_off=%.2f)" % [base_gen, shake_gen, max_offset])

	# Transient combat FOV micro-punch (<= 1.5 deg) keeps _plate_cam_gen constant through rise and decay.
	fx._fov_base = 38.0
	fx._fov_set = 37.2
	cam.fov = 37.2
	cam._apply()
	b._mark_camera(vs)
	var punch_gen := b._plate_cam_gen
	fx._fov_set = -1.0
	cam.fov = 38.0
	cam._apply()
	b._mark_camera(vs)
	_check(punch_gen == base_gen and b._plate_cam_gen == base_gen,
		"_mark_camera ignores transient combat micro-punch FOV wobble (gen=%d)" % b._plate_cam_gen)

	# Real camera movements MUST still increment _plate_cam_gen immediately on every single change.
	var before := b._plate_cam_gen
	cam.a += 0.05; cam.snap(); b._mark_camera(vs)
	var d_orbit := b._plate_cam_gen - before; before = b._plate_cam_gen
	cam.t += Vector3(12.0, 0.0, -6.0); cam.snap(); b._mark_camera(vs)
	var d_pan := b._plate_cam_gen - before; before = b._plate_cam_gen
	cam.r = 95.0; cam.snap(); b._mark_camera(vs)
	var d_zoom := b._plate_cam_gen - before; before = b._plate_cam_gen
	cam.screen_shift = 180.0; cam._apply(); b._mark_camera(vs)
	var d_shift := b._plate_cam_gen - before; before = b._plate_cam_gen
	cam.fov = 45.0; cam._apply(); b._mark_camera(vs)
	var d_fov := b._plate_cam_gen - before; before = b._plate_cam_gen
	b._mark_camera(Vector2(2560, 1440))
	var d_vp := b._plate_cam_gen - before
	_check([d_orbit, d_pan, d_zoom, d_shift, d_fov, d_vp] == [1, 1, 1, 1, 1, 1],
		"_mark_camera increments immediately on orbit, pan, zoom, screen_shift, real FOV, and resize (%s)" % [
			[d_orbit, d_pan, d_zoom, d_shift, d_fov, d_vp]])
	fx.release(false)
	b.free()
