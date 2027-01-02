extends SceneTree
## Issue 5387 (Order 5C/5D):
##   1. Shield cage shaders (fx_shield_cage.gd): eliminate the 6 Godot 4.7.2 ShaderLanguage orphan StringNames
##      (FIELD_RANGE, S_FREQ, QUANT, CELL_TILE, LINE_W, HEAT_TURNS) caused by global const-array declarations while
##      keeping exact wave parameters, heat_turn() lookup, shield_phase2d_check contracts and shader bank parity.
##   2. Capital cold-cut priority (fx_death.gd + fx.gd): promote in-flight refresh/opening cuts on dying capitals
##      (e.g. C19_51 / x022) immediately via CutTurn hurry_death_cut, enable dynamic worker helpers when cut.hurry()
##      fires, yield non-urgent background cut helper lanes while an urgent dying cut waits, stay strictly inside the
##      G4-1 <= 50% core cap, wrap opening cuts in CutTurn under perf6, and rank dying capitals ahead of escorts and
##      speculative cuts in _piece_builds so dying capitals split into real wreck pieces instead of route="none".
##   3. V17_37 R3 interior/wreck warmup (fx_stage_warm.gd + fx.gd): pre-warm interior_v2_wreck on CUSTOM0-stripped
##      compressed and uncompressed room-chart cut formats, pre-warm destruct_faces joint strips (interior_v2_wreck +
##      SLAG across opaque, dissolve and depth-prime passes), and cover COLOR+CUSTOM0 cut exterior piece_fmt without
##      polluting _wreck_interiors, shifting fx.rng, or breaking interior_warm_draws / lossless_perf_4037 contracts.
##   4. Exit leak hygiene: verify zero GDScript ObjectDB leaks and zero orphan StringNames under --headless --verbose
##      after clean FX teardown + STATIC_CACHES.clear_all(). (Note: the 33 bare `RefCounted - Reference count: 0`
##      exit lines observed in Order 4 and Order 5 Forward+ Vulkan logs originate in Godot 4.7.2 C++ Forward+ internals;
##      headless full perf_24ship_5a emits 0 RefCounted leaks, and GDScript RefCounted leaks always report refcount >= 1.)

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const CAGE := preload("res://fx/fx_shield_cage.gd")
const HULL := preload("res://fx/fx_hull.gd")
const STAGE_WARM := preload("res://fx/fx_stage_warm.gd")
const STAGE_IN := preload("res://render/stage_in.gd")
const UPLOAD_GATE := preload("res://fx/fx_upload_gate.gd")
const SHADER_BANK := preload("res://render/shader_bank.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

const DT := 1.0 / 60.0
var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "order5cd_perf_leaks_check", 180.0)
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
	_check_shield_cage_orphan_fix()
	_check_capital_cut_priority_contracts(world)
	await _check_capital_live_refresh_split(world)
	_check_v17_37_interior_wreck_warmup(world)
	world.queue_free()
	await process_frame
	FX.drain_retired()
	FX.clear_static()
	STATIC_CACHES.clear_all()
	_check(FX.retired_count() == 0, "teardown leaves 0 retired death cuts")
	_check(DEATH.lanes_in_use() == 0, "teardown leaves 0 cut helper lanes held")
	var gate_stats := UPLOAD_GATE.cpu_stats()
	_check(gate_stats.x == 0 and gate_stats.y == 0,
		"teardown leaves 0 UPLOAD_GATE CPU holders/waiters (got %s)" % str(gate_stats))
	print("ORDER5CD_PERF_LEAKS %s (%d checks, %d failures)" % [
		"PASS" if failures == 0 else "FAIL", checks, failures])
	quit(1 if failures else 0)


# ---- 1. Shield cage shaders: zero global const-array declarations that leak StringNames in Godot 4.7.2

func _check_shield_cage_orphan_fix() -> void:
	print("1. shield cage orphan StringName elimination")
	var banned := [
		"const float FIELD_RANGE[4]",
		"const float S_FREQ[4]",
		"const float QUANT[4]",
		"const float CELL_TILE[4]",
		"const float LINE_W[4]",
		"const vec2 HEAT_TURNS[8]",
	]
	for pat: String in banned:
		_check(not CAGE.WAVE_LIB.contains(pat) and not CAGE.SHADER.contains(pat) and not CAGE.REFRACT.contains(pat),
			"no leaking const-array pattern '%s' in fx_shield_cage shaders" % pat)

	var expected_vec4 := {
		"FIELD_RANGE": CAGE.FIELD_RANGE,
		"S_FREQ": CAGE.S_FREQ,
		"QUANT": CAGE.QUANT,
		"CELL_TILE": CAGE.CELL_TILE,
		"LINE_W": CAGE.LINE_W,
	}
	for name: String in expected_vec4:
		var vals: PackedFloat32Array = expected_vec4[name]
		var decl := "const vec4 %s = vec4(%.4f, %.4f, %.4f, %.4f);" % [name, vals[0], vals[1], vals[2], vals[3]]
		_check(CAGE.WAVE_LIB.contains(decl), "WAVE_LIB declares %s" % decl)

	_check(CAGE.SHADER.contains("vec2 heat_turn(int i)") and CAGE.SHADER.contains("vec2 t = heat_turn(i);"),
		"SHADER uses heat_turn(int i) instead of const vec2 HEAT_TURNS[8]")
	_check(CAGE.REFRACT.contains("cell_at(plane_uv(top, lp)).yz / S_FREQ[style]) * cell_lod(fp)"),
		"REFRACT preserves shield_phase2d S_FREQ[style] lookup")
	_check(CAGE.SHADER.contains("sum += flip4(shield_heat,") and CAGE.SHADER.count("shield_heat") == 2,
		"SHADER preserves shield_phase2d shield_heat contract")

	# Compile both shaders and inspect uniform lists (exact path that leaked 6 StringNames before fix).
	var sh_main := Shader.new()
	sh_main.code = CAGE.SHADER
	var main_uniforms := PackedStringArray()
	for u: Dictionary in sh_main.get_shader_uniform_list():
		main_uniforms.append(str(u.get("name", "")))
	for req: String in ["shield_field", "shield_detail", "shield_wave", "shield_heat"]:
		_check(main_uniforms.has(req), "compiled CAGE.SHADER exposes uniform '%s'" % req)

	var sh_refract := Shader.new()
	sh_refract.code = CAGE.REFRACT
	var ref_uniforms := PackedStringArray()
	for u: Dictionary in sh_refract.get_shader_uniform_list():
		ref_uniforms.append(str(u.get("name", "")))
	_check(ref_uniforms.has("shield_field"), "compiled CAGE.REFRACT exposes uniform 'shield_field'")

	var bank_errs := SHADER_BANK.manifest_errors()
	_check(bank_errs.is_empty(), "shader bank manifest stays clean after cage shader edit: %s" % str(bank_errs))


# ---- 2. Capital cold-cut priority, dynamic helper escalation, and G4-1 budget compliance

func _make_box_ship(world: Node3D, fx: FX, id: String, faction: String, cls: String, at: Vector3,
		seams: Array = [-4.0, 4.0], subdiv := 12) -> Variant:
	var holder := Node3D.new()
	holder.position = at
	world.add_child(holder)
	var box := BoxMesh.new()
	box.size = Vector3(20.0, 3.0, 5.0)
	box.subdivide_width = subdiv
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


func _check_capital_cut_priority_contracts(world: Node3D) -> void:
	print("2. capital cold-cut priority and worker budget contracts")
	# 2a. CutWork dynamic helper escalation when hurry() flips a refresh/opening cut urgent.
	var cw := DEATH.CutWork.new()
	cw.use_helpers = false
	_check(not DEATH._helpers_allowed(cw), "refresh/opening CutWork starts with _helpers_allowed == false")
	_check(not DEATH._cut_urgent(cw), "refresh/opening CutWork starts non-urgent")
	cw.hurry()
	_check(cw.dying(), "cut.hurry() marks CutWork dying")
	_check(DEATH._helpers_allowed(cw), "cut.hurry() flips _helpers_allowed to true on in-flight refresh/opening cut")
	_check(DEATH._cut_urgent(cw), "cut.hurry() flips _cut_urgent to true")
	_check(DEATH._helpers_allowed(null) and not DEATH._cut_urgent(null),
		"_helpers_allowed(null) preserves legacy default and _cut_urgent(null) is false")

	# 2b. G4-1 <= 50% core cap + urgent priority + non-urgent yield when urgent waiter exists.
	var saved_threads = ProjectSettings.get_setting("threading/worker_pool/max_threads", -1)
	var saved_live := DEATH.live_fight
	var saved_breaches := DEATH.live_breaches
	DEATH.live_fight = true
	DEATH.live_breaches = 0
	for threads: int in [4, 6, 8, 12, 16, 24, 32]:
		ProjectSettings.set_setting("threading/worker_pool/max_threads", threads)
		var cap: int = DEATH.live_worker_budget()
		var low: int = DEATH.low_lanes()
		var bg_lanes: int = DEATH._reserve_cut_lanes(12, false, false)
		for _i in bg_lanes: DEATH.free_cut_lane()
		var urg_lanes: int = DEATH._reserve_cut_lanes(12, false, true)
		for _i in urg_lanes: DEATH.free_cut_lane()
		_check(urg_lanes >= bg_lanes,
			"threads=%d: urgent dying cut gets >= non-urgent helper lanes (%d vs %d)" % [threads, urg_lanes, bg_lanes])
		_check(urg_lanes + low <= cap or cap <= low,
			"threads=%d: low (%d) + urgent helpers (%d) stays within G4-1 <=50%% cap (%d)" % [
				threads, low, urg_lanes, cap])
		if threads >= 8:
			_check(urg_lanes >= 2, "threads=%d: urgent dying cut receives multi-threaded helpers (%d)" % [threads, urg_lanes])
			_check(urg_lanes > bg_lanes or bg_lanes == cap - low,
				"threads=%d: urgent dying cut escalates above halved background budget (%d vs %d)" % [threads, urg_lanes, bg_lanes])

	# Simulate an urgent dying waiter in UPLOAD_GATE: non-urgent cuts must yield 0 helper lanes while urgent keeps lanes.
	ProjectSettings.set_setting("threading/worker_pool/max_threads", 16)
	UPLOAD_GATE._lock.lock()
	UPLOAD_GATE._cpu_urgent_wait += 1
	UPLOAD_GATE._lock.unlock()
	var yielded_bg: int = DEATH._reserve_cut_lanes(12, false, false)
	var kept_urg: int = DEATH._reserve_cut_lanes(12, false, true)
	for _i in yielded_bg + kept_urg: DEATH.free_cut_lane()
	UPLOAD_GATE._lock.lock()
	UPLOAD_GATE._cpu_urgent_wait -= 1
	UPLOAD_GATE._lock.unlock()
	_check(yielded_bg == 0, "non-urgent cut yields 0 helper lanes while an urgent dying cut waits (got %d)" % yielded_bg)
	_check(kept_urg >= 2, "urgent dying cut still reserves helper lanes under urgent contention (got %d)" % kept_urg)

	DEATH.live_fight = saved_live
	DEATH.live_breaches = saved_breaches
	ProjectSettings.set_setting("threading/worker_pool/max_threads", saved_threads)

	# 2c. Piece-build queue rank: dying capital (2) > dying frigate (1) > speculative (0).
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "camera": null, "shake": 0.0})
	var spec := _make_box_ship(world, fx, "spec_cruiser", "meridian", "Cruiser", Vector3(0, 0, 0))
	var frig := _make_box_ship(world, fx, "dying_frig", "sunward", "Frigate", Vector3(30, 0, 0))
	var cap_s := _make_box_ship(world, fx, "dying_cap", "hullbreakers", "Battle-barge", Vector3(60, 0, 0))
	frig.dead = true
	cap_s.dead = true
	var j_spec := {"pieces": []}
	var j_frig := {"pieces": [], "death_priority": true}
	var j_cap := {"pieces": [], "death_priority": true}
	_check(FX._piece_build_rank(cap_s, j_cap) == 2, "dying capital ranks 2")
	_check(FX._piece_build_rank(frig, j_frig) == 1, "dying frigate ranks 1")
	_check(FX._piece_build_rank(spec, j_spec) == 0, "speculative cut ranks 0")
	fx.queue_death_pieces(spec, j_spec)
	fx.queue_death_pieces(frig, j_frig)
	fx.queue_death_pieces(cap_s, j_cap)
	_check(fx._piece_builds.size() == 3 and fx._piece_builds[0][0] == cap_s
		and fx._piece_builds[1][0] == frig and fx._piece_builds[2][0] == spec,
		"queue_death_pieces orders dying capital before dying frigate before speculative")
	# Also verify prioritize_death_pieces keeps a dying capital ahead when a frigate is prioritized later.
	fx.prioritize_death_pieces(frig, j_frig)
	_check(fx._piece_builds[0][0] == cap_s and fx._piece_builds[1][0] == frig,
		"prioritize_death_pieces on a frigate never demotes a queued dying capital")
	# And prioritizing a previously queued speculative capital moves it to the front once death_priority flips.
	var cap2 := _make_box_ship(world, fx, "dying_cap2", "sunward", "Battleship", Vector3(90, 0, 0))
	var j_cap2 := {"pieces": []}
	fx.queue_death_pieces(cap2, j_cap2)
	_check(fx._piece_builds[3][0] == cap2, "living capital starts at back of speculative queue")
	j_cap2["death_priority"] = true
	fx.prioritize_death_pieces(cap2, j_cap2)
	_check(fx._piece_builds[0][0] == cap2 and fx._piece_builds[1][0] == cap_s,
		"prioritize_death_pieces promotes newly dying capital ahead of escorts and speculative builds")

	# 2d. _step_opening_cuts wraps opening cuts in CutTurn under perf6 and _hurry_cut immediately promotes them.
	fx._piece_builds.clear()
	fx.perf6 = true
	fx.defer_initial_cuts = true
	var blocker_gate := Semaphore.new()
	var blocker_done := [false]
	var low_cap: int = DEATH.low_lanes()
	var blocker_ids := PackedInt32Array()
	for _i in low_cap:
		blocker_ids.append(fx.submit_death_cut(func() -> void:
			blocker_gate.wait()
			blocker_done[0] = true))
	var open_cap := _make_box_ship(world, fx, "open_cap", "hullbreakers", "Battle-barge", Vector3(120, 0, 0))
	fx._opening_queue.clear()
	DEATH.precompute(fx, open_cap, "blast", false, null, false, true)
	fx._step_opening_cuts()
	var has_turn := false
	if open_cap.has_meta("cut_task") and open_cap.has_meta("cut_job") and open_cap.has_meta("cut_work"):
		var tid := int(open_cap.get_meta("cut_task", -1))
		has_turn = fx._cut_turns.has(tid) or fx._fast_turns.has(tid)
		_check(has_turn, "_step_opening_cuts wraps opening cut in CutTurn when perf6 is enabled")
		# Trigger _hurry_cut while low lanes are busy: CutWork must flip urgent and CutTurn must promote to _fast_turns.
		var open_job: Dictionary = open_cap.get_meta("cut_job", {})
		var open_work: DEATH.CutWork = open_cap.get_meta("cut_work", null)
		_check(open_work != null and not DEATH._helpers_allowed(open_work),
			"opening cut starts with helpers disabled until hurried")
		DEATH._hurry_cut(fx, open_cap, open_job)
		_check(bool(open_job.get("death_priority", false)), "_hurry_cut sets death_priority on opening cut")
		_check(open_work.dying() and open_work.lods_skipped() and DEATH._helpers_allowed(open_work),
			"_hurry_cut marks opening CutWork dying, skips LODs, and enables dynamic helpers")
		var fast_tid := int(open_cap.get_meta("cut_task", -1))
		_check(fx._fast_turns.has(fast_tid) or not fx._cut_turns.has(tid),
			"_hurry_cut promotes queued CutTurn off low-priority wait onto helper lane")
	else:
		_check(false, "_step_opening_cuts submitted cut_task, cut_job and cut_work for queued capital")

	for _i in blocker_ids.size():
		blocker_gate.post()
	fx.release()
	FX.drain_retired()

	# 2d-ii. _low_lanes_busy() counts active breach rebuilds only when _breach_high_priority() puts them on low lanes.
	var fx_low := FX.new()
	world.add_child(fx_low)
	fx_low.manual = true
	fx_low.setup({"quality": "low", "camera": null, "shake": 0.0})
	var dmg_ship = _make_box_ship(world, fx_low, "low_lane_ship", "meridian", "Cruiser", Vector3(150, 0, 0))
	var saved_t2 = ProjectSettings.get_setting("threading/worker_pool/max_threads", -1)
	var saved_l2 := DEATH.live_fight
	DEATH.live_fight = true
	var dmg_gate := Semaphore.new()
	dmg_ship._dmg_task = WorkerThreadPool.add_task(func() -> void: dmg_gate.wait(), true)
	ProjectSettings.set_setting("threading/worker_pool/max_threads", 4)
	_check(FX.SHIP._breach_high_priority() and fx_low._low_lanes_busy() == 0,
		"on 4 cores (low_lanes=1, high-priority breach) _low_lanes_busy excludes breach rebuilds")
	ProjectSettings.set_setting("threading/worker_pool/max_threads", 8)
	_check(not FX.SHIP._breach_high_priority() and fx_low._low_lanes_busy() == 1,
		"on 8 cores (low_lanes=2, low-priority breach) _low_lanes_busy counts active breach rebuilds")
	dmg_gate.post()
	var wait_t0 := Time.get_ticks_msec()
	while not WorkerThreadPool.is_task_completed(dmg_ship._dmg_task) and Time.get_ticks_msec() - wait_t0 < 2000:
		OS.delay_usec(200)
	_check(WorkerThreadPool.is_task_completed(dmg_ship._dmg_task) and fx_low._low_lanes_busy() == 0,
		"completed breach task pending main-thread apply is not counted as occupying a low lane")
	WorkerThreadPool.wait_for_task_completion(dmg_ship._dmg_task)
	dmg_ship._dmg_task = -1
	DEATH.live_fight = saved_l2
	ProjectSettings.set_setting("threading/worker_pool/max_threads", saved_t2)
	fx_low.release()
	FX.drain_retired()


# ---- 2e. End-to-end dying capital with an in-flight refresh cut splits into real pieces (no route="none")

func _check_capital_live_refresh_split(world: Node3D) -> void:
	print("2e. live dying capital refresh-cut split")
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "camera": null, "shake": 0.0})
	fx.perf6 = true
	fx.defer_initial_cuts = true
	var cap := _make_box_ship(world, fx, "c19_live", "hullbreakers", "Battle-barge", Vector3(0, 0, 0), [-5.0, 0.0, 5.0], 16)
	var bg1 := _make_box_ship(world, fx, "bg_1", "meridian", "Cruiser", Vector3(50, 0, 0), [-3.0, 3.0], 14)
	var bg2 := _make_box_ship(world, fx, "bg_2", "sunward", "Cruiser", Vector3(-50, 0, 0), [-3.0, 3.0], 14)

	# Reproduce x022 (C19_51) in perf24: refresh=true cut starts with use_helpers=false alongside background cuts,
	# then the capital is killed while the refresh cut is still in flight.
	DEATH.precompute(fx, bg1, "blast", false, null, true, false)
	DEATH.precompute(fx, bg2, "blast", false, null, true, false)
	DEATH.precompute(fx, cap, "blast", false, null, true, false)
	var cap_work: DEATH.CutWork = cap.get_meta("cut_work") if cap.has_meta("cut_work") else null
	_check(cap_work != null and not cap_work.use_helpers,
		"capital refresh cut starts with use_helpers=false before death")

	fx.death("c19_live", "blast", {})
	if cap_work != null:
		_check(cap_work.dying() and DEATH._helpers_allowed(cap_work),
			"killing capital immediately flips in-flight refresh cut urgent with dynamic helpers")

	var broke := false
	for _step in 420:
		fx.step(DT)
		await process_frame
		if cap.has_meta("death_split_route"):
			broke = true
			break
	var route := str(cap.get_meta("death_split_route", "none"))
	var pieces_n := 0
	for w in fx.dstate.get("wrecks", []):
		if w is Dictionary and str((w as Dictionary).get("id", "")) == cap.id:
			pieces_n += ((w as Dictionary).get("nodes", []) as Array).size()
	_check(broke, "dying capital finishes breakup within window")
	_check(route != "none" and pieces_n >= 2,
		"dying capital splits into real wreck pieces instead of route='none' (route=%s pieces=%d)" % [route, pieces_n])
	fx.release()
	FX.drain_retired()


# ---- 3. V17_37 R3 interior/wreck & destruct_faces warmup

func _make_custom0_mesh(mat: Material, with_color := false, compressed := true) -> ArrayMesh:
	var box := BoxMesh.new()
	box.size = Vector3(12.0, 3.0, 4.0)
	var arr := box.get_mesh_arrays()
	var nv := (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	if with_color:
		var cols := PackedColorArray()
		cols.resize(nv)
		cols.fill(Color.WHITE)
		arr[Mesh.ARRAY_COLOR] = cols
	var custom0 := PackedFloat32Array()
	custom0.resize(nv * 2)
	for i in nv:
		custom0[i * 2] = 0.25
		custom0[i * 2 + 1] = 0.75
	arr[Mesh.ARRAY_CUSTOM0] = custom0
	var flags := (Mesh.ARRAY_CUSTOM_RG_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT)
	if compressed:
		flags |= Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], {}, flags)
	am.surface_set_material(0, mat)
	return am


func _check_v17_37_interior_wreck_warmup(world: Node3D) -> void:
	print("3. V17_37 R3 interior/wreck and destruct_faces warmup")
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "camera": null, "shake": 0.0})
	fx.defer_initial_cuts = true

	var holder := Node3D.new()
	world.add_child(holder)
	holder.set_meta("voidsworn_destruct", {
		"version": 2,
		"seams": [{"p": [0.0, 0.0, 0.0], "n": [1.0, 0.0, 0.0]}],
		"interior_materials": ["V17_37_inside_panels"],
		"machines": [],
	})

	var ext_mat := StandardMaterial3D.new()
	ext_mat.resource_name = "V17_37_hull"
	var ext_mi := MeshInstance3D.new()
	ext_mi.mesh = _make_custom0_mesh(ext_mat, true, true)
	holder.add_child(ext_mi)

	var int_mat := StandardMaterial3D.new()
	int_mat.resource_name = "V17_37_inside_panels"
	var int_mi := MeshInstance3D.new()
	int_mi.mesh = _make_custom0_mesh(int_mat, false, true)
	holder.add_child(int_mi)

	# Hidden destruct_faces joint strip (no COLOR, compressed, CUSTOM0-less or CUSTOM0-bearing).
	var joint_mat := StandardMaterial3D.new()
	joint_mat.resource_name = "V17_37_joint_0"
	var joint_mi := MeshInstance3D.new()
	joint_mi.mesh = _make_custom0_mesh(joint_mat, false, true)
	joint_mi.visible = false
	holder.add_child(joint_mi)

	fx.add_ship("v17_test", holder, {
		"faction": "sunward",
		"cls": "Battleship",
		"code": "V17_37",
		"size": 1.0,
		"meshes": [ext_mi, int_mi],
		"shielded": false,
		"cut_on_arrival": false,
	})
	var sh = fx.ship("v17_test")
	sh.hull.authored = true
	sh.hull.code = "V17_37"
	var sig_before := STAGE_WARM.hull_sig(sh, "high")
	sh.hull.destruct_faces["joint_0"] = joint_mi
	var sig_after := STAGE_WARM.hull_sig(sh, "high")
	_check(sig_before.get_slice("|", 2) == str(sh.meshes.size()),
		"hull_sig preserves slice 2 mesh count (%s)" % sig_before.get_slice("|", 2))
	_check(sig_before != sig_after, "hull_sig changes when destruct_faces metadata changes")

	var raw_int_fmt: int = (int_mi.mesh as ArrayMesh).surface_get_format(0)
	_check((raw_int_fmt & Mesh.ARRAY_FORMAT_CUSTOM0) != 0 and (raw_int_fmt & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES) != 0,
		"synthetic V17_37 interior mesh carries CUSTOM0 and ARRAY_FLAG_COMPRESS_ATTRIBUTES")
	var cut_fmts := STAGE_WARM.cut_interior_formats_for_format(raw_int_fmt, false)
	var expect_comp: int = ((raw_int_fmt & STAGE_WARM.FORMAT_MASK) & (STAGE_WARM.CUT_FORMAT | Mesh.ARRAY_FORMAT_COLOR)) \
		| Mesh.ARRAY_FORMAT_VERTEX | Mesh.ARRAY_FORMAT_NORMAL | Mesh.ARRAY_FORMAT_TANGENT \
		| Mesh.ARRAY_FORMAT_TEX_UV | Mesh.ARRAY_FORMAT_INDEX
	var expect_uncomp: int = expect_comp & ~Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
	_check((expect_comp & Mesh.ARRAY_FORMAT_CUSTOM0) == 0, "cut interior format strips CUSTOM0")
	_check(cut_fmts.has(expect_comp), "cut_interior_formats_for_format includes compressed CUSTOM0-stripped format")
	_check(cut_fmts.has(expect_uncomp), "cut_interior_formats_for_format includes uncompressed room-chart format")
	var chorus_fmts := STAGE_WARM.cut_interior_formats_for_format(raw_int_fmt, true)
	_check(chorus_fmts.size() == 1 and not chorus_fmts.has(expect_uncomp),
		"organic (Chorus) cut interior formats omit non-Chorus room-chart uncompressed variant")

	var all_wreck_fmts := STAGE_WARM.wreck_interior_formats(sh, HULL.interior_material)
	_check(all_wreck_fmts.has(expect_comp) and all_wreck_fmts.has(expect_uncomp),
		"wreck_interior_formats discovers both compressed and uncompressed cut interior formats")

	# Exercise _warm_hull_meshes (opaque) and _warm_dissolve_meshes (dissolve + depth-prime).
	var rng_before: int = fx.rng.state
	var tmp_opaque := Node3D.new()
	var tmp_dissolve := Node3D.new()
	world.add_child(tmp_opaque)
	world.add_child(tmp_dissolve)
	fx._warm_hull_meshes(tmp_opaque, sh, {}, 0)
	fx._warm_dissolve_meshes(tmp_dissolve, sh)
	_check(fx.rng.state == rng_before, "V17_37 interior/wreck warmup never shifts fx.rng")
	_check(fx._wreck_interiors.is_empty(), "V17_37 warmup does not pollute fx._wreck_interiors")
	_check(int(fx.stats.get("interior_warm_draws", 0)) == 4,
		"interior_warm_draws keeps exact 2-per-live-format count across 2 formats (got %d)" % int(fx.stats.get("interior_warm_draws", 0)))

	var wreck_int_shader := HULL.shared_shader(HULL.interior_code(true), "interior v2 wreck")
	var slag_shader := DEATH._slag_material({}).shader
	var dmg_shader := fx.hull_damage_template(ext_mat, sh.hull.L, false).shader
	var pwr_shader := fx.hull_damage_template(ext_mat, sh.hull.L, false, true).shader
	var wreck_ext_shader := HULL.wreck_copy_shader(pwr_shader)

	var raw_ext_fmt: int = (ext_mi.mesh as ArrayMesh).surface_get_format(0) & STAGE_WARM.FORMAT_MASK
	var expect_ext_piece: int = (raw_ext_fmt & (STAGE_WARM.CUT_FORMAT | Mesh.ARRAY_FORMAT_COLOR)) | Mesh.ARRAY_FORMAT_INDEX
	_check((expect_ext_piece & Mesh.ARRAY_FORMAT_COLOR) != 0 and (expect_ext_piece & Mesh.ARRAY_FORMAT_CUSTOM0) == 0,
		"V17_37 exterior cut piece_fmt keeps COLOR and strips CUSTOM0")

	var opaque_hits := {}
	for child in tmp_opaque.get_children():
		var mi := child as MeshInstance3D
		if mi == null or not (mi.mesh is ArrayMesh):
			continue
		var sm := mi.material_override as ShaderMaterial
		if sm == null or sm.shader == null:
			continue
		var f: int = (mi.mesh as ArrayMesh).surface_get_format(0) & STAGE_WARM.FORMAT_MASK
		opaque_hits[[sm.shader, f, snappedf(mi.transparency, 0.001), mi.cast_shadow]] = true

	var on_shadow := GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var off_shadow := GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_check(opaque_hits.has([wreck_int_shader, expect_comp, 0.0, on_shadow]),
		"opaque warmup draws interior v2 wreck on compressed CUSTOM0-stripped cut format")
	_check(opaque_hits.has([wreck_int_shader, expect_uncomp, 0.0, on_shadow]),
		"opaque warmup draws interior v2 wreck on uncompressed room-chart cut format")
	_check(opaque_hits.has([slag_shader, expect_comp, 0.0, on_shadow])
		and opaque_hits.has([slag_shader, expect_uncomp, 0.0, on_shadow]),
		"opaque warmup draws SLAG on both compressed and uncompressed destruct_faces joint-strip formats")
	_check(opaque_hits.has([dmg_shader, expect_ext_piece, 0.0, on_shadow])
		and opaque_hits.has([pwr_shader, expect_ext_piece, 0.0, on_shadow])
		and opaque_hits.has([wreck_ext_shader, expect_ext_piece, 0.0, on_shadow]),
		"opaque warmup covers damage, power and wreck_copy(power) on COLOR+CUSTOM0-stripped exterior piece_fmt")

	var dissolve_hits := {}
	for child in tmp_dissolve.get_children():
		var mi := child as MeshInstance3D
		if mi == null or not (mi.mesh is ArrayMesh):
			continue
		var sm := mi.material_override as ShaderMaterial
		if sm == null or sm.shader == null:
			continue
		var f: int = (mi.mesh as ArrayMesh).surface_get_format(0) & STAGE_WARM.FORMAT_MASK
		dissolve_hits[[sm.shader, f, snappedf(mi.transparency, 0.001), mi.cast_shadow]] = true

	_check(dissolve_hits.has([wreck_int_shader, expect_comp, 0.5, on_shadow])
		and dissolve_hits.has([wreck_int_shader, expect_uncomp, 0.5, on_shadow]),
		"dissolve warmup draws interior v2 wreck (trans=0.5) on compressed and uncompressed cut formats")
	_check(dissolve_hits.has([slag_shader, expect_comp, 0.5, on_shadow])
		and dissolve_hits.has([slag_shader, expect_uncomp, 0.5, on_shadow])
		and dissolve_hits.has([slag_shader, expect_comp, 0.999, off_shadow])
		and dissolve_hits.has([slag_shader, expect_uncomp, 0.999, off_shadow]),
		"dissolve warmup covers SLAG fade (0.5) and depth-prime (0.999, no shadows) on destruct_faces formats")

	tmp_opaque.queue_free()
	tmp_dissolve.queue_free()
	fx.release()
	_check(fx._cut_turns.is_empty() and fx._fast_turns.is_empty() and fx._wreck_interiors.is_empty()
		and fx._damage_templates.is_empty() and fx._piece_builds.is_empty(),
		"fx.release() clears all cut turn, interior, damage template and piece build tables")
