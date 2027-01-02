extends SceneTree
# Issue 5379 (Carry-Through Order 5B / G4-5): per-ship fx_rcs_recoil MeshInstance3D pool in fx_ship.gd.
# Verifies:
# 1. Repeated recoil bursts on a live ship reuse the exact same MeshInstance3D instance IDs with zero
#    queue_free() churn, parking idle jets hidden under root and resetting age_u / jet_dir / global_position on reuse.
# 2. Reused jets match fresh SHIP_VIEW.build_rcs_jet() bit-for-bit across varying len/w_root/w_tip/alpha/seed
#    and across all six factions (all four RCS_JET shader kinds).
# 3. Overflowing world poses on a live ship retire safely into the pool without writing INF.
# 4. Pool cap eviction (RECOIL_POOL_CAP) detaches and frees excess nodes cleanly while keeping capped nodes reusable.
# 5. Foreign non-RCS nodes never enter _recoil_pool.
# 6. Ship death (dead = true), gone = true, hide_live_hull(), teardown() / fx.remove_ship(), freed root,
#    and externally freed pooled entries leave zero leaks, zero script errors, and zero orphan nodes.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const FX_SHIP := preload("res://fx/fx_ship.gd")
const SV := preload("res://render/ship_view.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "recoil_jet_pool_5379_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, msg: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL: " + msg)
	else:
		print("  ok: " + msg)


func _box_mesh(size: Vector3) -> ArrayMesh:
	var bm := BoxMesh.new()
	bm.size = size
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
	return am


func _make_ship(world: Node3D, fx: FX, sid: String, faction: String, hull_len: float = 16.0) -> Dictionary:
	var body := Node3D.new()
	body.name = "ship_" + sid
	world.add_child(body)
	var hull_root := Node3D.new()
	hull_root.name = "hull"
	hull_root.scale = Vector3.ONE * hull_len
	body.add_child(hull_root)
	var mi := MeshInstance3D.new()
	mi.name = "hull_mesh"
	mi.mesh = _box_mesh(Vector3(1.0, 0.24, 0.34))
	hull_root.add_child(mi)
	for i: int in 2:
		var sgn: float = -1.0 if i == 0 else 1.0
		var rcs := Node3D.new()
		rcs.name = "hp_rcs_%d" % i
		rcs.position = Vector3(0.30, 0.02, sgn * 0.17)
		rcs.set_meta("extras", {
			"kind": "rcs",
			"side": "P" if sgn < 0.0 else "S",
			"mouth_dir": [0.0, 0.0, sgn],
			"mouths": [[-0.02, 0.0, sgn * 0.01], [0.02, 0.0, sgn * 0.01]],
		})
		hull_root.add_child(rcs)
	fx.add_ship(sid, body, {
		"faction": faction,
		"cls": "Cruiser",
		"size": 1.0,
		"meshes": [mi],
		"shielded": false,
		"cut_on_arrival": false,
	})
	var ship: FX_SHIP = fx.ships[sid] as FX_SHIP
	return {"body": body, "ship": ship}


func _authored_hit(bore_count: int = 2, out_dir: Vector3 = Vector3(0.0, 0.0, 1.0)) -> Dictionary:
	var mouths: Array[Vector3] = []
	for bi: int in bore_count:
		mouths.append(Vector3(3.0 + float(bi) * 0.35, 0.2, 2.6))
	return {
		"p": Vector3(3.0, 0.2, 2.6),
		"n": out_dir,
		"src": "hp",
		"mouths": mouths,
		"mouth_dir": out_dir,
		"r": 0.12,
	}


func _sorted_ids(jets: Array) -> Array[int]:
	var ids: Array[int] = []
	for entry_v: Variant in jets:
		var entry: Dictionary = entry_v as Dictionary
		var raw_n: Variant = entry.get("n")
		if is_instance_valid(raw_n):
			var node: Object = raw_n as Object
			ids.append(node.get_instance_id())
	ids.sort()
	return ids


func _recoil_children(body: Node3D) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for ch: Node in body.get_children():
		if ch is MeshInstance3D and String(ch.name).begins_with("fx_rcs_recoil"):
			out.append(ch as MeshInstance3D)
	return out


func _jet_matches_ref(got: MeshInstance3D, ref: MeshInstance3D) -> bool:
	if got.mesh != ref.mesh or got.material_override != ref.material_override:
		return false
	if got.cast_shadow != ref.cast_shadow or not is_equal_approx(got.extra_cull_margin, ref.extra_cull_margin):
		return false
	for vec_key: String in ["jet_dir", "core_col", "wash_col"]:
		var gv: Variant = got.get_instance_shader_parameter(vec_key)
		var rv: Variant = ref.get_instance_shader_parameter(vec_key)
		if not (gv is Vector3) or not (rv is Vector3):
			return false
		if not (gv as Vector3).is_equal_approx(rv as Vector3):
			return false
	for flt_key: String in ["meridian_jet", "jet_len", "w_root", "w_tip", "age_u", "alpha_k", "jet_seed"]:
		var gf: float = float(got.get_instance_shader_parameter(flt_key))
		var rf: float = float(ref.get_instance_shader_parameter(flt_key))
		if not is_equal_approx(gf, rf):
			return false
	return true


func _check_reuse_and_motion(world: Node3D, fx: FX) -> void:
	var rec: Dictionary = _make_ship(world, fx, "reuse_sun", "sunward", 16.0)
	var body: Node3D = rec["body"] as Node3D
	var ship: FX_SHIP = rec["ship"] as FX_SHIP
	var hit: Dictionary = _authored_hit(2, Vector3(0.0, 0.0, 1.0))

	# Burst 1 creates 2 twin-bore nodes.
	var ok1: bool = ship._emit_recoil_rcs(fx, "sunward", hit, Vector3(0.0, 0.0, 1.0), Vector3.ZERO, Vector3(0.0, 0.0, 1.0), 0.85)
	var ids1: Array[int] = _sorted_ids(ship._recoil_jets)
	var nodes1: Array[MeshInstance3D] = []
	for entry_v: Variant in ship._recoil_jets:
		var entry: Dictionary = entry_v as Dictionary
		nodes1.append(entry["n"] as MeshInstance3D)
	var burst1_ok: bool = ok1 and ship._recoil_jets.size() == 2 and ship._recoil_pool.is_empty() and ids1.size() == 2
	for mi: MeshInstance3D in nodes1:
		burst1_ok = burst1_ok and mi.visible and mi.top_level and mi.get_parent() == body \
			and String(mi.name).begins_with("fx_rcs_recoil_") \
			and is_zero_approx(float(mi.get_instance_shader_parameter("age_u")))
	_check(burst1_ok, "Burst 1 spawns 2 visible top_level fx_rcs_recoil nodes under root with age_u == 0.0")

	# Step mid-life: age_u advances while active and visible.
	var life1: float = float(ship.last_recoil_rcs["life"])
	ship._step_recoil_jets(life1 * 0.5)
	var mid_ok: bool = ship._recoil_jets.size() == 2 and ship._recoil_pool.is_empty()
	for mi: MeshInstance3D in nodes1:
		var u: float = float(mi.get_instance_shader_parameter("age_u"))
		mid_ok = mid_ok and mi.visible and u > 0.45 and u < 0.55
	_check(mid_ok, "Mid-life step keeps recoil jets visible and advances age_u (~0.5)")

	# Step past expiry: retired into _recoil_pool, hidden, never queued for deletion.
	ship._step_recoil_jets(life1 * 0.6)
	var parked_ok: bool = ship._recoil_jets.is_empty() and ship._recoil_pool.size() == 2
	for mi: MeshInstance3D in nodes1:
		parked_ok = parked_ok and is_instance_valid(mi) and not mi.is_queued_for_deletion() \
			and not mi.visible and mi.get_parent() == body
	_check(parked_ok, "Expired jets park hidden in _recoil_pool instead of queue_free()")

	# Wait a frame to prove nothing was deferred-freed.
	await process_frame
	var survived_frame: bool = true
	for mi: MeshInstance3D in nodes1:
		survived_frame = survived_frame and is_instance_valid(mi) and not mi.visible
	_check(survived_frame, "Parked recoil jets survive process_frame intact (zero queue_free churn)")

	# Move and rotate ship, then emit Burst 2 and Burst 3 sequentially.
	body.position = Vector3(12.0, 1.5, -8.0)
	body.rotation.y = deg_to_rad(90.0)
	var ok2: bool = ship._emit_recoil_rcs(fx, "sunward", hit, Vector3(0.0, 0.0, 1.0), Vector3.ZERO, Vector3(0.0, 0.0, 1.0), 0.55)
	var ids2: Array[int] = _sorted_ids(ship._recoil_jets)
	var want_xf: Transform3D = ship.xf()
	var want_dir: Vector3 = SV.finite_unit_dir(want_xf.basis * Vector3(0.0, 0.0, 1.0))
	var reuse_ok: bool = ok2 and ids2 == ids1 and ship._recoil_pool.is_empty() and _recoil_children(body).size() == 2
	for bi: int in ship._recoil_jets.size():
		var entry: Dictionary = ship._recoil_jets[bi] as Dictionary
		var mi: MeshInstance3D = entry["n"] as MeshInstance3D
		var want_pos: Vector3 = want_xf * (entry["p"] as Vector3)
		var got_dir: Vector3 = mi.get_instance_shader_parameter("jet_dir") as Vector3
		var got_age: float = float(mi.get_instance_shader_parameter("age_u"))
		reuse_ok = reuse_ok and mi.visible and is_zero_approx(got_age) \
			and mi.global_position.is_equal_approx(want_pos) and got_dir.is_equal_approx(want_dir)
	_check(reuse_ok, "Burst 2 reuses exact instance IDs with visible=true, age_u=0.0, and rotated world pose/jet_dir")

	# Exercise real _rcs() path across multiple full burst/expire cycles on the same ship.
	ship._step_recoil_jets(1.0)
	var stable_children: int = _recoil_children(body).size()
	var rcs_ids_ok: bool = true
	var prev_ids: Array[int] = []
	for cycle: int in 4:
		ship._rv = Vector3(0.0, 0.12, 0.0)
		ship._pv = Vector3(0.0, 0.0, 2.0)
		ship._rcs_next = -1.0
		ship._rcs(fx)
		var cur_ids: Array[int] = _sorted_ids(ship._recoil_jets)
		if cycle == 0:
			prev_ids = cur_ids
			stable_children = _recoil_children(body).size()
		else:
			rcs_ids_ok = rcs_ids_ok and cur_ids == prev_ids and _recoil_children(body).size() == stable_children
		fx.step(0.5)
	_check(rcs_ids_ok and prev_ids == ids1 and ship._recoil_jets.is_empty() and ship._recoil_pool.size() == prev_ids.size(),
		"Repeated _rcs() + fx.step() bursts reuse identical pooled node IDs with constant child count (%d)" % stable_children)

	fx.remove_ship("reuse_sun")
	body.free()


func _check_visual_parity(world: Node3D, fx: FX) -> void:
	var rec: Dictionary = _make_ship(world, fx, "parity_ship", "sunward", 18.0)
	var body: Node3D = rec["body"] as Node3D
	var ship: FX_SHIP = rec["ship"] as FX_SHIP
	var hit: Dictionary = _authored_hit(2, Vector3(0.0, 0.0, 1.0))

	# Seed the pool with a dirty mid-life Sunward burst so every subsequent faction burst MUST reuse pooled nodes.
	ship._emit_recoil_rcs(fx, "sunward", hit, Vector3(0.0, 0.0, 1.0), Vector3.ZERO, Vector3(0.0, 0.0, 1.0), 0.55)
	var pooled_ids: Array[int] = _sorted_ids(ship._recoil_jets)
	ship._step_recoil_jets(0.10)
	ship._step_recoil_jets(1.0)
	_check(ship._recoil_pool.size() == 2, "Parity fixture starts with 2 dirty-aged nodes in _recoil_pool")

	var cases: Array[Dictionary] = [
		{"fac": "sunward", "strength": 0.95, "yaw": 15.0},
		{"fac": "meridian", "strength": 0.55, "yaw": 45.0},
		{"fac": "hullbreakers", "strength": 0.85, "yaw": 110.0},
		{"fac": "glasswrights", "strength": 0.70, "yaw": -35.0},
		{"fac": "chorus", "strength": 0.80, "yaw": 160.0},
		{"fac": "eclipse", "strength": 0.90, "yaw": -120.0},
	]
	var all_exact: bool = true
	var all_reused: bool = true
	for c: Dictionary in cases:
		var fac_id: String = String(c["fac"])
		var strength: float = float(c["strength"])
		body.rotation.y = deg_to_rad(float(c["yaw"]))
		var saved_state: int = fx.rng.state
		var want_seed_base: float = fx.rng.randf()
		fx.rng.state = saved_state
		var emitted: bool = ship._emit_recoil_rcs(fx, fac_id, hit, Vector3(0.0, 0.0, 1.0), Vector3.ZERO, Vector3(0.0, 0.0, 1.0), strength)
		var cur_ids: Array[int] = _sorted_ids(ship._recoil_jets)
		if not emitted or cur_ids != pooled_ids:
			all_reused = false
		var spec: Dictionary = SV.rcs_jet_spec(fac_id, ship.hull.L, strength, true, 0.0, 0.0, false, 1.0, 0.55, 2, float(hit["r"]))
		var wdirs: Array = ship.last_recoil_rcs["bore_world_dirs"] as Array
		for bi: int in ship._recoil_jets.size():
			var entry: Dictionary = ship._recoil_jets[bi] as Dictionary
			var got_mi: MeshInstance3D = entry["n"] as MeshInstance3D
			var want_seed: float = fposmod(want_seed_base + float(bi) * 0.37, 1.0)
			var ref_mi: MeshInstance3D = SV.build_rcs_jet(fac_id, wdirs[bi] as Vector3, float(spec["len"]),
				float(spec["w_root"]), float(spec["w_tip"]), float(spec["alpha"]), want_seed)
			if not _jet_matches_ref(got_mi, ref_mi):
				all_exact = false
			ref_mi.free()
		ship._step_recoil_jets(0.08)
		ship._step_recoil_jets(1.5)
	_check(all_reused and all_exact,
		"Reused pooled jets match fresh build_rcs_jet() bit-for-bit across all 6 factions, 4 shader kinds, varying strengths and seeds")

	fx.remove_ship("parity_ship")
	body.free()


func _check_overflow_pose_and_foreign_node(world: Node3D, fx: FX) -> void:
	var rec: Dictionary = _make_ship(world, fx, "ovf_ship", "sunward", 16.0)
	var body: Node3D = rec["body"] as Node3D
	var ship: FX_SHIP = rec["ship"] as FX_SHIP
	body.rotation.y = deg_to_rad(45.0)
	var ovf_mi: MeshInstance3D = SV.build_rcs_jet("sunward", Vector3(0.0, 0.0, 1.0), 1.5, 0.2, 0.4, 0.8, 0.3)
	ovf_mi.name = "fx_rcs_recoil_ovf"
	ovf_mi.top_level = true
	body.add_child(ovf_mi)
	ovf_mi.global_position = Vector3.ZERO
	ship._recoil_jets.append({"n": ovf_mi, "p": Vector3(2.52e38, 0.0, 2.52e38), "d": Vector3(0.0, 0.0, 1.0), "t": 0.0, "life": 0.5})
	ship._step_recoil_jets(0.016)
	var ovf_ok: bool = ship._recoil_jets.is_empty() and ship._recoil_pool.size() == 1 \
		and ship._recoil_pool[0] == ovf_mi and not ovf_mi.visible \
		and not ovf_mi.is_queued_for_deletion() and ovf_mi.global_position.is_finite()
	_check(ovf_ok, "Overflowing world pose on live ship recycles jet into pool hidden without writing INF")

	# Foreign non-RCS node (BoxMesh under _dmg_root) must NEVER enter _recoil_pool on expiry.
	var foreign := MeshInstance3D.new()
	foreign.mesh = _box_mesh(Vector3.ONE)
	ship._dmg_root.add_child(foreign)
	ship._recoil_jets.append({"n": foreign, "p": Vector3.ZERO, "d": Vector3(0.0, 0.0, 1.0), "t": 0.0, "life": 0.1})
	ship._step_recoil_jets(0.2)
	var foreign_ok: bool = ship._recoil_jets.is_empty() and ship._recoil_pool.size() == 1 \
		and not ship._recoil_pool.has(foreign) and foreign.get_parent() == null and foreign.is_queued_for_deletion()
	_check(foreign_ok, "Foreign non-RCS node never enters _recoil_pool and frees cleanly on expiry")
	await process_frame
	_check(not is_instance_valid(foreign), "Detached foreign node finishes freeing after process_frame")

	fx.remove_ship("ovf_ship")
	body.free()


func _check_pool_cap_eviction(world: Node3D, fx: FX) -> void:
	var rec: Dictionary = _make_ship(world, fx, "cap_ship", "hullbreakers", 20.0)
	var body: Node3D = rec["body"] as Node3D
	var ship: FX_SHIP = rec["ship"] as FX_SHIP
	var hit: Dictionary = _authored_hit(4, Vector3(0.0, 0.0, 1.0))
	var excess: int = 8
	var target_total: int = FX_SHIP.RECOIL_POOL_CAP + excess
	var bursts: int = int(ceil(float(target_total) / 4.0))
	for _b: int in bursts:
		ship._emit_recoil_rcs(fx, "hullbreakers", hit, Vector3(0.0, 0.0, 1.0), Vector3.ZERO, Vector3(0.0, 0.0, 1.0), 0.85)
	var total_spawned: int = ship._recoil_jets.size()
	var spawned_nodes: Array[MeshInstance3D] = []
	for entry_v: Variant in ship._recoil_jets:
		var entry: Dictionary = entry_v as Dictionary
		spawned_nodes.append(entry["n"] as MeshInstance3D)
	ship._step_recoil_jets(2.0)

	var kept_count: int = 0
	var evicted_count: int = 0
	var evicted_nodes: Array = []
	for mi: MeshInstance3D in spawned_nodes:
		if not mi.is_queued_for_deletion() and mi.get_parent() == body and not mi.visible:
			kept_count += 1
		elif mi.is_queued_for_deletion() and mi.get_parent() == null and not mi.visible:
			evicted_count += 1
			evicted_nodes.append(mi)
	_check(total_spawned == target_total and ship._recoil_jets.is_empty()
		and ship._recoil_pool.size() == FX_SHIP.RECOIL_POOL_CAP
		and kept_count == FX_SHIP.RECOIL_POOL_CAP and evicted_count == excess,
		"Pool cap (%d) keeps exactly %d hidden nodes and detaches/frees %d overflow nodes"
		% [FX_SHIP.RECOIL_POOL_CAP, kept_count, evicted_count])

	await process_frame
	var evicted_freed: bool = true
	for raw_n: Variant in evicted_nodes:
		if is_instance_valid(raw_n):
			evicted_freed = false
	_check(evicted_freed and ship._recoil_pool.size() == FX_SHIP.RECOIL_POOL_CAP,
		"Evicted overflow recoil jets free cleanly on next process_frame while capped pool stays live")

	fx.remove_ship("cap_ship")
	body.free()


func _populate_active_and_pooled(fx: FX, ship: FX_SHIP) -> Array:
	var hit: Dictionary = _authored_hit(2, Vector3(0.0, 0.0, 1.0))
	ship._emit_recoil_rcs(fx, "sunward", hit, Vector3(0.0, 0.0, 1.0), Vector3.ZERO, Vector3(0.0, 0.0, 1.0), 0.85)
	ship._emit_recoil_rcs(fx, "sunward", hit, Vector3(0.0, 0.0, 1.0), Vector3.ZERO, Vector3(0.0, 0.0, 1.0), 0.85)
	# Expire all 4 into pool, then spawn 2 active -> leaves 2 active + 2 parked in _recoil_pool.
	ship._step_recoil_jets(1.0)
	ship._emit_recoil_rcs(fx, "sunward", hit, Vector3(0.0, 0.0, 1.0), Vector3.ZERO, Vector3(0.0, 0.0, 1.0), 0.85)
	var tracked: Array = []
	for entry_v: Variant in ship._recoil_jets:
		var entry: Dictionary = entry_v as Dictionary
		tracked.append(entry["n"])
	for raw_n: Variant in ship._recoil_pool:
		tracked.append(raw_n)
	return tracked


func _all_detached_and_queued(nodes: Array) -> bool:
	for raw_n: Variant in nodes:
		if not is_instance_valid(raw_n):
			return false
		var mi: MeshInstance3D = raw_n as MeshInstance3D
		if mi == null or mi.visible or mi.get_parent() != null or not mi.is_queued_for_deletion():
			return false
	return true


func _all_freed(nodes: Array) -> bool:
	for raw_n: Variant in nodes:
		if is_instance_valid(raw_n):
			return false
	return true


func _check_lifecycle_and_teardown(world: Node3D, fx: FX) -> void:
	# 6a. dead = true frees active AND pooled jets immediately and blocks new spawns.
	var r_dead: Dictionary = _make_ship(world, fx, "life_dead", "sunward")
	var s_dead: FX_SHIP = r_dead["ship"] as FX_SHIP
	var b_dead: Node3D = r_dead["body"] as Node3D
	var dead_nodes: Array = _populate_active_and_pooled(fx, s_dead)
	var pre_dead_ok: bool = s_dead._recoil_jets.size() == 2 and s_dead._recoil_pool.size() == 2 and dead_nodes.size() == 4
	s_dead.dead = true
	var post_dead_ok: bool = pre_dead_ok and s_dead._recoil_jets.is_empty() and s_dead._recoil_pool.is_empty() \
		and _all_detached_and_queued(dead_nodes)
	var hit: Dictionary = _authored_hit(2, Vector3(0.0, 0.0, 1.0))
	s_dead._emit_recoil_rcs(fx, "sunward", hit, Vector3(0.0, 0.0, 1.0), Vector3.ZERO, Vector3(0.0, 0.0, 1.0), 0.85)
	post_dead_ok = post_dead_ok and s_dead._recoil_jets.is_empty() and s_dead._recoil_pool.is_empty()
	await process_frame
	_check(post_dead_ok and _all_freed(dead_nodes),
		"dead = true frees all active and pooled recoil jets immediately and spawns none afterward")
	fx.remove_ship("life_dead")
	b_dead.free()

	# 6b. gone = true frees active AND pooled jets immediately.
	var r_gone: Dictionary = _make_ship(world, fx, "life_gone", "sunward")
	var s_gone: FX_SHIP = r_gone["ship"] as FX_SHIP
	var b_gone: Node3D = r_gone["body"] as Node3D
	var gone_nodes: Array = _populate_active_and_pooled(fx, s_gone)
	s_gone.gone = true
	var post_gone_ok: bool = s_gone._recoil_jets.is_empty() and s_gone._recoil_pool.is_empty() \
		and _all_detached_and_queued(gone_nodes)
	await process_frame
	_check(post_gone_ok and _all_freed(gone_nodes),
		"gone = true frees all active and pooled recoil jets immediately")
	fx.remove_ship("life_gone")
	b_gone.free()

	# 6c. hide_live_hull() frees active AND pooled jets cleanly.
	var r_hide: Dictionary = _make_ship(world, fx, "life_hide", "sunward")
	var s_hide: FX_SHIP = r_hide["ship"] as FX_SHIP
	var b_hide: Node3D = r_hide["body"] as Node3D
	var hide_nodes: Array = _populate_active_and_pooled(fx, s_hide)
	s_hide.hide_live_hull()
	var post_hide_ok: bool = s_hide._recoil_jets.is_empty() and s_hide._recoil_pool.is_empty() \
		and _all_detached_and_queued(hide_nodes)
	await process_frame
	_check(post_hide_ok and _all_freed(hide_nodes),
		"hide_live_hull() frees all active and pooled recoil jets cleanly")
	fx.remove_ship("life_hide")
	b_hide.free()

	# 6d. teardown() via fx.remove_ship() frees active AND pooled jets cleanly.
	var r_td: Dictionary = _make_ship(world, fx, "life_td", "sunward")
	var s_td: FX_SHIP = r_td["ship"] as FX_SHIP
	var b_td: Node3D = r_td["body"] as Node3D
	var td_nodes: Array = _populate_active_and_pooled(fx, s_td)
	fx.remove_ship("life_td")
	var post_td_ok: bool = s_td._recoil_jets.is_empty() and s_td._recoil_pool.is_empty() \
		and _all_detached_and_queued(td_nodes)
	await process_frame
	_check(post_td_ok and _all_freed(td_nodes),
		"teardown() via fx.remove_ship() frees all active and pooled recoil jets cleanly")
	b_td.free()

	# 6e. Freed root while _recoil_pool is populated never causes freed-object cast crashes.
	var r_free: Dictionary = _make_ship(world, fx, "life_freed_root", "sunward")
	var s_free: FX_SHIP = r_free["ship"] as FX_SHIP
	var b_free: Node3D = r_free["body"] as Node3D
	_populate_active_and_pooled(fx, s_free)
	b_free.free()
	s_free._step_recoil_jets(0.016)
	var after_step_freed: bool = s_free._recoil_jets.is_empty() and s_free._recoil_pool.is_empty()
	fx.remove_ship("life_freed_root")
	_check(after_step_freed and s_free.gone and s_free._recoil_pool.is_empty(),
		"Freeing ship root while _recoil_pool is populated safely drains pool without freed-object cast errors")

	# 6f. Externally freed pooled node is pruned cleanly while surviving pooled nodes still reuse.
	var r_ext: Dictionary = _make_ship(world, fx, "life_ext_prune", "sunward")
	var s_ext: FX_SHIP = r_ext["ship"] as FX_SHIP
	var b_ext: Node3D = r_ext["body"] as Node3D
	s_ext._emit_recoil_rcs(fx, "sunward", hit, Vector3(0.0, 0.0, 1.0), Vector3.ZERO, Vector3(0.0, 0.0, 1.0), 0.85)
	s_ext._emit_recoil_rcs(fx, "sunward", hit, Vector3(0.0, 0.0, 1.0), Vector3.ZERO, Vector3(0.0, 0.0, 1.0), 0.85)
	s_ext._step_recoil_jets(1.0)
	var survivor0: MeshInstance3D = s_ext._recoil_pool[0] as MeshInstance3D
	var doomed: MeshInstance3D = s_ext._recoil_pool[1] as MeshInstance3D
	var survivor2: MeshInstance3D = s_ext._recoil_pool[2] as MeshInstance3D
	var survivor3: MeshInstance3D = s_ext._recoil_pool[3] as MeshInstance3D
	var want_survivor_ids: Array[int] = [survivor0.get_instance_id(), survivor2.get_instance_id(), survivor3.get_instance_id()]
	doomed.free()
	# Emit eclipse (different material_override kind) so _pop_recoil_pool exercises fallback_idx adjustment across removed invalid slot!
	s_ext._emit_recoil_rcs(fx, "eclipse", hit, Vector3(0.0, 0.0, 1.0), Vector3.ZERO, Vector3(0.0, 0.0, 1.0), 0.85)
	var ext_ok: bool = s_ext._recoil_jets.size() == 2 and s_ext._recoil_pool.size() == 1
	var eclipse_mat: ShaderMaterial = SV._rcs_jet_mat(3)
	for entry_v: Variant in s_ext._recoil_jets:
		var entry: Dictionary = entry_v as Dictionary
		var mi: MeshInstance3D = entry["n"] as MeshInstance3D
		ext_ok = ext_ok and is_instance_valid(mi) and want_survivor_ids.has(mi.get_instance_id()) \
			and mi.material_override == eclipse_mat
	_check(ext_ok, "Externally freed pooled entry is pruned safely (including cross-kind fallback_idx shift) while survivors reuse")
	fx.remove_ship("life_ext_prune")
	b_ext.free()


func _run() -> void:
	var orphans_before: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var world := Node3D.new()
	root.add_child(world)
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "director": false, "seed": 5379})

	await _check_reuse_and_motion(world, fx)
	_check_visual_parity(world, fx)
	await _check_overflow_pose_and_foreign_node(world, fx)
	await _check_pool_cap_eviction(world, fx)
	await _check_lifecycle_and_teardown(world, fx)

	fx.release(false)
	world.queue_free()
	await process_frame
	await process_frame
	FX.drain_retired()
	FX.clear_static()
	STATIC_CACHES.clear_all()
	var orphans_after: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	_check(orphans_after <= orphans_before,
		"Zero orphan nodes leaked across recoil jet pooling and teardown (before=%d, after=%d)"
		% [orphans_before, orphans_after])
	print("RECOIL_JET_POOL_5379 %s (%d checks, %d failures)" % [
		"PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)
