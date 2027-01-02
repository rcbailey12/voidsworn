extends SceneTree
# Issue 5381 (Carry-Through Order 5B-2 / G4-5 Part 2): per-ship RCS puff MeshInstance3D pool in ship_view.gd.
# Verifies:
# 1. Public static build_rcs_jet() and shared _configure_rcs_jet() keep bit-for-bit parity across all 6 factions
#    and 4 shader kinds without tagging external build_rcs_jet() nodes as pooled.
# 2. Repeated _take_rcs_puff() / _puffs_step() expiry bursts reuse exact Object instance IDs with zero
#    queue_free() churn and constant child count under ShipView, resetting age_u / global_position / jet_dir.
# 3. Pool reuse prefers matching material_override across faction switches and refreshes all 10 SH.RCS_JET
#    instance shader parameters cleanly (including age_u == 0.0 and meridian_jet).
# 4. RCS_PUFF_POOL_CAP (32) enforcement frees overflow nodes while keeping capped nodes parked and reusable,
#    and duplicate retire calls never duplicate pool entries.
# 5. Non-finite nozzle poses and zero directions retire pooled puffs safely without writing INF, while non-RCS
#    Sprite3D puffs keep legacy stepping and queue_free() behavior without entering _rcs_puff_pool.
# 6. clear_rcs_puffs() live parks pooled puffs while freeing unpooled external build_rcs_jet() and Sprite3D puffs;
#    dead = true, die(), and outside-tree clear_rcs_puffs() free both active and parked pool nodes.
# 7. _exit_tree() frees all active puffs and parked _rcs_puff_pool nodes cleanly even while dead == false.
# 8. Stale, externally freed, queued, detached, reparented, and corrupted pool entries are safely pruned without
#    destroying nodes reparented to other parents or leaking detached orphans.
# 9. Headless _puff() contract preserves jet_count, puff_emitted_count, last_puff_rcs, and headless early return.
# 10. ship_view.gd adds zero static var declarations and isolates _rcs_puff_pool per ShipView instance.

const GUARD := preload("res://tools/ci/check_guard.gd")
const SV := preload("res://render/ship_view.gd")
const TP := preload("res://fx/thrust_profile.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

var failures := 0
var checks := 0


func _init() -> void:
	GUARD.arm(self, "ship_rcs_puff_pool_5381_check")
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


func _make_view(world: Node3D, fac_id: String, add_to_world: bool = true) -> SV:
	var sv: SV = SV.new()
	sv.set_process(false)
	sv.fac = fac_id
	sv.tp = TP.of(fac_id)
	sv.L = 14.0
	sv.half_w = 1.8
	sv.half_h = 1.2
	sv.hull = Node3D.new()
	sv.hull.name = "hull"
	sv.add_child(sv.hull)
	var hull_mi := MeshInstance3D.new()
	hull_mi.name = "hull_mesh"
	hull_mi.mesh = _box_mesh(Vector3(14.0, 2.4, 3.6))
	sv.hull.add_child(hull_mi)
	sv.meshes = [hull_mi]
	if add_to_world:
		world.add_child(sv)
	return sv


func _sorted_puff_ids(puffs: Array) -> Array[int]:
	var ids: Array[int] = []
	for raw_entry: Variant in puffs:
		if raw_entry is Dictionary:
			var entry: Dictionary = raw_entry
			var raw_n: Variant = entry.get("n")
			if is_instance_valid(raw_n):
				var obj: Object = raw_n as Object
				ids.append(obj.get_instance_id())
	ids.sort()
	return ids


func _puff_children(sv: SV) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for ch: Node in sv.get_children():
		if ch is MeshInstance3D and String(ch.name).begins_with("fx_rcs_puff_"):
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


func _emit_pooled_burst(sv: SV, fac_id: String, count: int, life: float = 0.24, seed_base: float = 0.15) -> Array[MeshInstance3D]:
	var spawned: Array[MeshInstance3D] = []
	var motion: Transform3D = sv._jet_motion()
	var world_basis: Basis = sv.global_transform.basis.orthonormalized() if sv.is_inside_tree() else Basis.IDENTITY
	var style: String = str(TP.of(fac_id).get("style", "gas"))
	for bi: int in count:
		var local_p := Vector3(3.0 + float(bi) * 0.4, 0.2, 1.8 if (bi % 2) == 0 else -1.8)
		var local_d := Vector3(0.0, 0.0, 1.0 if (bi % 2) == 0 else -1.0)
		var live_p: Vector3 = motion * local_p
		var world_p: Vector3 = sv.to_global(live_p) if sv.is_inside_tree() else live_p
		var world_d: Vector3 = SV.finite_unit_dir(world_basis * SV.finite_unit_dir(motion.basis * local_d))
		var jet_seed: float = fposmod(seed_base + float(bi) * 0.37, 1.0)
		var mi: MeshInstance3D = sv._take_rcs_puff(fac_id, world_d, 2.2 + float(bi) * 0.15,
			0.32, 0.85, 0.82, jet_seed, world_p)
		sv.puffs.append({
			"n": mi,
			"rcs": true,
			"t": 0.0,
			"life": life,
			"style": style,
			"nozzle": local_p,
			"out": local_d,
		})
		spawned.append(mi)
	return spawned


func _check_public_api_and_configure() -> void:
	_check(SV.RCS_PUFF_POOL_CAP == 32, "RCS_PUFF_POOL_CAP constant is 32")
	var factions: Array[String] = ["sunward", "meridian", "hullbreakers", "glasswrights", "chorus", "eclipse"]
	var all_ok: bool = true
	var shared_mesh: ArrayMesh = SV._rcs_quad_mesh()
	for idx: int in factions.size():
		var fac_id: String = factions[idx]
		var pal: Dictionary = TP.palette(fac_id)
		var want_mat: ShaderMaterial = SV._rcs_jet_mat(int(pal["kind"]))
		var dir: Vector3 = Vector3(0.3, 0.1, 0.9).normalized()
		var built: MeshInstance3D = SV.build_rcs_jet(fac_id, dir, 2.4, 0.36, 0.92, 0.88, 0.25 + float(idx) * 0.1)
		var manual := MeshInstance3D.new()
		SV._configure_rcs_jet(manual, fac_id, dir, 2.4, 0.36, 0.92, 0.88, 0.25 + float(idx) * 0.1)
		var ok: bool = built.mesh == shared_mesh and built.material_override == want_mat \
			and not built.has_meta(&"rcs_puff_pooled") \
			and built.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF \
			and is_equal_approx(built.extra_cull_margin, 16.0) \
			and _jet_matches_ref(manual, built)
		if not ok:
			all_ok = false
		built.free()
		manual.free()
	var zero_mi: MeshInstance3D = SV.build_rcs_jet("sunward", Vector3.ZERO, 0.01, 0.01, 0.01, 9.0, 0.5)
	var zero_dir: Vector3 = zero_mi.get_instance_shader_parameter("jet_dir") as Vector3
	var clamp_ok: bool = zero_dir.is_equal_approx(Vector3(-1.0, 0.0, 0.0)) \
		and is_equal_approx(float(zero_mi.get_instance_shader_parameter("jet_len")), 0.1) \
		and is_equal_approx(float(zero_mi.get_instance_shader_parameter("w_root")), 0.05) \
		and is_equal_approx(float(zero_mi.get_instance_shader_parameter("w_tip")), 0.08) \
		and is_equal_approx(float(zero_mi.get_instance_shader_parameter("alpha_k")), 2.5) \
		and is_zero_approx(float(zero_mi.get_instance_shader_parameter("age_u")))
	zero_mi.free()
	_check(all_ok and clamp_ok,
		"build_rcs_jet() public API and _configure_rcs_jet() match across all 6 factions and clamps without setting pooled meta")


func _check_reuse_bursts_and_motion(world: Node3D) -> void:
	var sv: SV = _make_view(world, "sunward", true)
	var nodes1: Array[MeshInstance3D] = _emit_pooled_burst(sv, "sunward", 4, 0.24, 0.11)
	var ids1: Array[int] = _sorted_puff_ids(sv.puffs)
	var burst1_ok: bool = sv.puffs.size() == 4 and sv._rcs_puff_pool.is_empty() and ids1.size() == 4 \
		and _puff_children(sv).size() == 4
	for mi: MeshInstance3D in nodes1:
		burst1_ok = burst1_ok and mi.visible and mi.top_level and mi.get_parent() == sv \
			and mi.has_meta(&"rcs_puff_pooled") and String(mi.name).begins_with("fx_rcs_puff_") \
			and is_zero_approx(float(mi.get_instance_shader_parameter("age_u")))
	_check(burst1_ok, "Burst 1 spawns 4 visible top_level fx_rcs_puff nodes under ShipView with age_u == 0.0")

	# Move, rotate, and bank hull; step mid-life and verify anchored tracking + age_u advance.
	sv.position = Vector3(8.0, 0.0, -5.0)
	sv.rotation.y = deg_to_rad(90.0)
	sv.hull.basis = Basis(Vector3.RIGHT, 0.15)
	sv._puffs_step(0.12)
	var motion: Transform3D = sv._jet_motion()
	var world_basis: Basis = sv.global_transform.basis.orthonormalized()
	var mid_ok: bool = sv.puffs.size() == 4 and sv._rcs_puff_pool.is_empty()
	for entry_v: Variant in sv.puffs:
		var entry: Dictionary = entry_v as Dictionary
		var mi: MeshInstance3D = entry["n"] as MeshInstance3D
		var want_pos: Vector3 = sv.to_global(motion * (entry["nozzle"] as Vector3))
		var want_dir: Vector3 = SV.finite_unit_dir(world_basis * SV.finite_unit_dir(motion.basis * (entry["out"] as Vector3)))
		var got_dir: Vector3 = mi.get_instance_shader_parameter("jet_dir") as Vector3
		var u: float = float(mi.get_instance_shader_parameter("age_u"))
		mid_ok = mid_ok and mi.visible and is_equal_approx(u, 0.5) \
			and mi.global_position.is_equal_approx(want_pos) and got_dir.is_equal_approx(want_dir)
	_check(mid_ok, "Mid-life _puffs_step keeps puffs visible, advances age_u to 0.5, and tracks moved/banked hull")

	# Expire all 4 puffs: they park hidden in _rcs_puff_pool instead of queue_free().
	sv._puffs_step(0.20)
	var parked_ok: bool = sv.puffs.is_empty() and sv._rcs_puff_pool.size() == 4
	for mi: MeshInstance3D in nodes1:
		parked_ok = parked_ok and is_instance_valid(mi) and not mi.is_queued_for_deletion() \
			and not mi.visible and mi.get_parent() == sv
	_check(parked_ok, "Expired puffs park hidden in _rcs_puff_pool with zero queue_free() churn")

	# Wait a frame to prove nothing was deferred-freed.
	await process_frame
	var survived_ok: bool = sv._rcs_puff_pool.size() == 4
	for mi: MeshInstance3D in nodes1:
		survived_ok = survived_ok and is_instance_valid(mi) and not mi.visible and not mi.is_queued_for_deletion()
	_check(survived_ok, "Parked RCS puffs survive process_frame intact")

	# Repeated bursts across moving/rotating poses reuse exact instance IDs with constant child count.
	var reuse_ok: bool = true
	for cycle: int in 3:
		sv.position = Vector3(-6.0 + float(cycle) * 5.0, 1.0, 4.0 - float(cycle) * 3.0)
		sv.rotation.y = deg_to_rad(30.0 * float(cycle + 1))
		var nodes_next: Array[MeshInstance3D] = _emit_pooled_burst(sv, "sunward", 4, 0.20, 0.21 + float(cycle) * 0.13)
		var ids_next: Array[int] = _sorted_puff_ids(sv.puffs)
		var cur_motion: Transform3D = sv._jet_motion()
		var cur_basis: Basis = sv.global_transform.basis.orthonormalized()
		if ids_next != ids1 or not sv._rcs_puff_pool.is_empty() or _puff_children(sv).size() != 4:
			reuse_ok = false
		for bi: int in nodes_next.size():
			var entry: Dictionary = sv.puffs[bi] as Dictionary
			var mi: MeshInstance3D = nodes_next[bi]
			var want_pos: Vector3 = sv.to_global(cur_motion * (entry["nozzle"] as Vector3))
			var want_dir: Vector3 = SV.finite_unit_dir(cur_basis * SV.finite_unit_dir(cur_motion.basis * (entry["out"] as Vector3)))
			var got_dir: Vector3 = mi.get_instance_shader_parameter("jet_dir") as Vector3
			if not mi.visible or not is_zero_approx(float(mi.get_instance_shader_parameter("age_u"))) \
					or not mi.global_position.is_equal_approx(want_pos) or not got_dir.is_equal_approx(want_dir):
				reuse_ok = false
		sv._puffs_step(0.10)
		sv._puffs_step(0.20)
	_check(reuse_ok and sv.puffs.is_empty() and sv._rcs_puff_pool.size() == 4,
		"Repeated _take_rcs_puff / _puffs_step bursts reuse exact Object instance IDs with constant child count")

	# Outside-tree _take_rcs_puff sets local position safely without !is_inside_tree() errors.
	var detached_sv: SV = _make_view(world, "meridian", false)
	var detached_pos := Vector3(3.5, 1.2, -4.5)
	var detached_mi: MeshInstance3D = detached_sv._take_rcs_puff("meridian", Vector3(0.0, 0.0, 1.0),
		2.0, 0.3, 0.8, 0.8, 0.4, detached_pos)
	detached_sv.puffs.append({"n": detached_mi, "rcs": true, "t": 0.0, "life": 0.2, "nozzle": Vector3.ZERO, "out": Vector3.BACK})
	var detached_ok: bool = detached_mi.visible and detached_mi.top_level and detached_mi.get_parent() == detached_sv \
		and detached_mi.position.is_equal_approx(detached_pos)
	detached_sv.clear_rcs_puffs()
	var detached_cleared: bool = detached_sv.puffs.is_empty() and detached_sv._rcs_puff_pool.is_empty() \
		and not detached_mi.visible and detached_mi.is_queued_for_deletion()
	_check(detached_ok and detached_cleared,
		"Outside-tree _take_rcs_puff sets position cleanly and clear_rcs_puffs() frees outside-tree puffs")
	detached_sv.free()
	sv.queue_free()
	await process_frame


func _check_material_matching_and_shader_reset(world: Node3D) -> void:
	var sv: SV = _make_view(world, "sunward", true)
	# Seed pool with 1 node of each of the 4 shader kinds (0: sunward, 1: glasswrights, 2: chorus, 3: eclipse).
	var seed_factions: Array[String] = ["sunward", "glasswrights", "chorus", "eclipse"]
	var seeded_by_fac: Dictionary = {}
	for i: int in seed_factions.size():
		var fac_id: String = seed_factions[i]
		var mi: MeshInstance3D = sv._take_rcs_puff(fac_id, Vector3(0.0, 0.0, 1.0),
			2.0 + float(i) * 0.2, 0.3, 0.9, 0.8, 0.1 * float(i), Vector3(float(i), 0.0, 0.0))
		# Dirty age_u and core_col so any missed parameter refresh is caught.
		mi.set_instance_shader_parameter("age_u", 0.77)
		mi.set_instance_shader_parameter("core_col", Vector3(0.01, 0.02, 0.03))
		seeded_by_fac[fac_id] = mi.get_instance_id()
		sv.puffs.append({"n": mi, "rcs": true, "t": 0.0, "life": 0.15, "nozzle": Vector3.ZERO, "out": Vector3.BACK})
	sv._puffs_step(0.25)
	_check(sv.puffs.is_empty() and sv._rcs_puff_pool.size() == 4,
		"Material preference test starts with 4 dirty nodes (one per shader kind) in _rcs_puff_pool")

	# Request glasswrights (kind 1) first even though eclipse (kind 3) was parked last.
	var want_gl_dir := Vector3(0.6, 0.0, 0.8).normalized()
	var got_gl: MeshInstance3D = sv._take_rcs_puff("glasswrights", want_gl_dir, 2.8, 0.44, 1.15, 0.91, 0.63, Vector3(1.0, 2.0, 3.0))
	var matched_gl: bool = got_gl.get_instance_id() == int(seeded_by_fac["glasswrights"]) \
		and got_gl.material_override == SV._rcs_jet_mat(1)

	# Request sunward (kind 0): must match the parked sunward node directly.
	var got_sun: MeshInstance3D = sv._take_rcs_puff("sunward", Vector3(1.0, 0.0, 0.0), 1.9, 0.28, 0.65, 0.78, 0.42, Vector3(2.0, 0.0, -1.0))
	var matched_sun: bool = got_sun.get_instance_id() == int(seeded_by_fac["sunward"]) \
		and got_sun.material_override == SV._rcs_jet_mat(0)

	# Now pool holds only chorus (kind 2) and eclipse (kind 3). Requesting meridian (kind 0) must fall back
	# to reusing one of them (no new allocation) and switch its material_override to kind 0 + meridian_jet == 1.0.
	var remaining_ids: Array[int] = [int(seeded_by_fac["chorus"]), int(seeded_by_fac["eclipse"])]
	var got_mer: MeshInstance3D = sv._take_rcs_puff("meridian", Vector3(0.0, 1.0, 0.0), 2.1, 0.35, 0.82, 0.86, 0.79, Vector3(-3.0, 0.5, 2.0))
	var fallback_mer: bool = remaining_ids.has(got_mer.get_instance_id()) \
		and got_mer.material_override == SV._rcs_jet_mat(0) \
		and is_equal_approx(float(got_mer.get_instance_shader_parameter("meridian_jet")), 1.0) \
		and _puff_children(sv).size() == 4
	_check(matched_gl and matched_sun and fallback_mer,
		"_pop_rcs_puff_pool prefers matching material_override and falls back cleanly on faction switch without new allocation")

	# Retire all active puffs and run a full 6-faction bit-for-bit parity sweep on reused dirty nodes.
	sv._retire_rcs_puff(got_gl)
	sv._retire_rcs_puff(got_sun)
	sv._retire_rcs_puff(got_mer)
	var all_factions: Array[String] = ["sunward", "meridian", "hullbreakers", "glasswrights", "chorus", "eclipse"]
	var parity_ok: bool = true
	var reused_all: bool = true
	var known_ids: Array[int] = [
		int(seeded_by_fac["sunward"]),
		int(seeded_by_fac["glasswrights"]),
		int(seeded_by_fac["chorus"]),
		int(seeded_by_fac["eclipse"]),
	]
	for idx: int in all_factions.size():
		var fac_id: String = all_factions[idx]
		var dir := Vector3(cos(float(idx) * 0.9), 0.15 * float(idx - 2), sin(float(idx) * 0.9)).normalized()
		var length: float = 1.6 + float(idx) * 0.35
		var w_root: float = 0.24 + float(idx) * 0.05
		var w_tip: float = 0.68 + float(idx) * 0.12
		var alpha: float = 0.65 + float(idx) * 0.06
		var seed_v: float = fposmod(0.17 + float(idx) * 0.29, 1.0)
		var pos := Vector3(float(idx) * 2.0, 0.5, -float(idx))
		var got_mi: MeshInstance3D = sv._take_rcs_puff(fac_id, dir, length, w_root, w_tip, alpha, seed_v, pos)
		var ref_mi: MeshInstance3D = SV.build_rcs_jet(fac_id, dir, length, w_root, w_tip, alpha, seed_v)
		if not known_ids.has(got_mi.get_instance_id()):
			reused_all = false
		if not _jet_matches_ref(got_mi, ref_mi) or not got_mi.global_position.is_equal_approx(pos) or not got_mi.visible:
			parity_ok = false
		ref_mi.free()
		# Advance age_u and retire so next iteration reuses a dirty node.
		got_mi.set_instance_shader_parameter("age_u", 0.92)
		got_mi.set_instance_shader_parameter("core_col", Vector3(0.05, 0.05, 0.05))
		sv._retire_rcs_puff(got_mi)
	_check(reused_all and parity_ok and _puff_children(sv).size() == 4,
		"Reused pooled puffs refresh all 10 SH.RCS_JET instance uniforms (age_u == 0.0) matching build_rcs_jet() across all 6 factions")

	sv.queue_free()
	await process_frame


func _check_cap_and_duplicate_retire(world: Node3D) -> void:
	var sv: SV = _make_view(world, "hullbreakers", true)
	var total: int = SV.RCS_PUFF_POOL_CAP + 8
	var all_nodes: Array[MeshInstance3D] = _emit_pooled_burst(sv, "hullbreakers", total, 0.12, 0.05)
	_check(sv.puffs.size() == total and _puff_children(sv).size() == total,
		"Cap fixture activates %d concurrent pooled puffs" % total)

	sv._puffs_step(0.5)
	var parked_count: int = 0
	var freed_count: int = 0
	var parked_nodes: Array[MeshInstance3D] = []
	var overflow_nodes: Array[MeshInstance3D] = []
	for mi: MeshInstance3D in all_nodes:
		if mi.is_queued_for_deletion():
			freed_count += 1
			overflow_nodes.append(mi)
		else:
			parked_count += 1
			parked_nodes.append(mi)
	var hidden_all: bool = true
	for mi: MeshInstance3D in all_nodes:
		if mi.visible:
			hidden_all = false
	_check(sv.puffs.is_empty() and sv._rcs_puff_pool.size() == SV.RCS_PUFF_POOL_CAP \
		and parked_count == SV.RCS_PUFF_POOL_CAP and freed_count == 8 and hidden_all,
		"RCS_PUFF_POOL_CAP=%d parks exactly %d hidden nodes and queue_frees %d overflow nodes"
		% [SV.RCS_PUFF_POOL_CAP, SV.RCS_PUFF_POOL_CAP, 8])

	# Duplicate retire of an already-parked node must not inflate pool size or free it.
	var first_parked: MeshInstance3D = parked_nodes[0]
	sv._retire_rcs_puff(first_parked)
	_check(sv._rcs_puff_pool.size() == SV.RCS_PUFF_POOL_CAP and not first_parked.is_queued_for_deletion(),
		"Retiring an already-parked puff is a safe no-op")

	await process_frame
	var overflow_gone: bool = true
	for mi: MeshInstance3D in overflow_nodes:
		if is_instance_valid(mi):
			overflow_gone = false
	var parked_alive: bool = true
	for mi: MeshInstance3D in parked_nodes:
		if not is_instance_valid(mi) or mi.visible:
			parked_alive = false
	_check(overflow_gone and parked_alive and _puff_children(sv).size() == SV.RCS_PUFF_POOL_CAP,
		"Overflow nodes free on next frame while all %d capped nodes stay parked and reusable" % SV.RCS_PUFF_POOL_CAP)

	sv.queue_free()
	await process_frame


func _check_non_finite_zero_dir_and_sprite_path(world: Node3D) -> void:
	var sv: SV = _make_view(world, "sunward", true)
	var init_pos := Vector3(1.0, 2.0, 3.0)
	var bad_pos_mi: MeshInstance3D = sv._take_rcs_puff("sunward", Vector3.BACK, 2.0, 0.3, 0.8, 0.8, 0.1, init_pos)
	var bad_dir_mi: MeshInstance3D = sv._take_rcs_puff("sunward", Vector3.BACK, 2.0, 0.3, 0.8, 0.8, 0.2, init_pos)
	var ok_mi: MeshInstance3D = sv._take_rcs_puff("sunward", Vector3.BACK, 2.0, 0.3, 0.8, 0.8, 0.3, init_pos)
	var sp := Sprite3D.new()
	sv.add_child(sp)
	sp.global_position = Vector3(4.0, 0.0, 0.0)
	sv.puffs.append({"n": bad_pos_mi, "rcs": true, "t": 0.0, "life": 0.5, "nozzle": Vector3.INF, "out": Vector3.BACK})
	sv.puffs.append({"n": bad_dir_mi, "rcs": true, "t": 0.0, "life": 0.5, "nozzle": Vector3(1.0, 0.0, 0.0), "out": Vector3.ZERO})
	sv.puffs.append({"n": ok_mi, "rcs": true, "t": 0.0, "life": 0.5, "nozzle": Vector3(2.0, 0.0, 1.0), "out": Vector3.BACK})
	sv.puffs.append({"n": sp, "rcs": false, "t": 0.0, "life": 0.2, "v": Vector3(1.0, 0.0, 0.0), "s": 0.02, "spread": 1.0, "a": 0.8})

	sv._puffs_step(0.05)
	var bad_retired_ok: bool = sv.puffs.size() == 2 and sv._rcs_puff_pool.size() == 2 \
		and not bad_pos_mi.visible and not bad_pos_mi.is_queued_for_deletion() and bad_pos_mi.global_position.is_finite() \
		and not bad_dir_mi.visible and not bad_dir_mi.is_queued_for_deletion() and bad_dir_mi.global_position.is_finite() \
		and ok_mi.visible and ok_mi.global_position.is_finite() \
		and sp.visible and sp.global_position.x > 4.0
	_check(bad_retired_ok,
		"_puffs_step retires non-finite nozzle and zero-dir pooled puffs into pool without writing INF while keeping valid RCS and Sprite3D puffs live")

	# Step past Sprite3D expiry (0.2s) while valid RCS puff (0.5s) remains active.
	sv._puffs_step(0.20)
	_check(sv.puffs.size() == 1 and sv._rcs_puff_pool.size() == 2 and sp.is_queued_for_deletion() and not sv._rcs_puff_pool.has(sp),
		"Expired non-RCS Sprite3D puff calls queue_free() and never enters _rcs_puff_pool")

	sv.queue_free()
	await process_frame


func _check_clear_live_vs_dead_and_exit_tree(world: Node3D) -> void:
	# 1. Live clear_rcs_puffs(): parks pooled RCS puffs, frees unpooled external build_rcs_jet and Sprite3D puffs.
	var sv_live: SV = _make_view(world, "meridian", true)
	var pooled_nodes: Array[MeshInstance3D] = _emit_pooled_burst(sv_live, "meridian", 2, 0.4, 0.3)
	var pooled_ids: Array[int] = [pooled_nodes[0].get_instance_id(), pooled_nodes[1].get_instance_id()]
	pooled_ids.sort()
	var ext_jet: MeshInstance3D = SV.build_rcs_jet("sunward", Vector3.RIGHT, 2.0, 0.3, 0.8, 0.8, 0.5)
	ext_jet.top_level = true
	sv_live.add_child(ext_jet)
	sv_live.puffs.append({"n": ext_jet, "rcs": true, "t": 0.0, "life": 0.4, "nozzle": Vector3.ZERO, "out": Vector3.RIGHT})
	var sp := Sprite3D.new()
	sv_live.add_child(sp)
	sv_live.puffs.append({"n": sp, "rcs": false, "t": 0.0, "life": 0.4, "v": Vector3.ZERO, "s": 0.02, "spread": 1.0, "a": 0.5})

	sv_live.clear_rcs_puffs()
	var live_clear_ok: bool = sv_live.puffs.is_empty() and _rcs_puff_pool_check_pair(sv_live, pooled_nodes) \
		and not ext_jet.visible and ext_jet.is_queued_for_deletion() \
		and not sp.visible and sp.is_queued_for_deletion()
	_check(live_clear_ok,
		"Live clear_rcs_puffs() parks pooled RCS puffs while hiding and freeing unpooled build_rcs_jet() and Sprite3D puffs")

	# Re-acquire immediately to verify parked puffs from live clear_rcs_puffs() are reused.
	var reacquired: Array[MeshInstance3D] = _emit_pooled_burst(sv_live, "meridian", 2, 0.4, 0.4)
	var reacquired_ids: Array[int] = [reacquired[0].get_instance_id(), reacquired[1].get_instance_id()]
	reacquired_ids.sort()
	_check(reacquired_ids == pooled_ids and sv_live._rcs_puff_pool.is_empty(),
		"Puffs parked by live clear_rcs_puffs() are immediately reused by subsequent _take_rcs_puff()")

	# 2. Dead clear_rcs_puffs() via dead = true: frees BOTH active and parked pool nodes.
	sv_live._puffs_step(0.5)   # park 2 nodes
	var active_before_death: Array[MeshInstance3D] = _emit_pooled_burst(sv_live, "meridian", 3, 0.5, 0.5)
	# Expire 1 active puff manually into pool so we simultaneously have 2 active + 1 parked.
	var parked_before_death: MeshInstance3D = active_before_death[2]
	sv_live.puffs.remove_at(2)
	sv_live._retire_rcs_puff(parked_before_death)
	sv_live.dead = true
	var dead_ok: bool = sv_live.puffs.is_empty() and sv_live._rcs_puff_pool.is_empty() \
		and not active_before_death[0].visible and active_before_death[0].is_queued_for_deletion() \
		and not active_before_death[1].visible and active_before_death[1].is_queued_for_deletion() \
		and not parked_before_death.visible and parked_before_death.is_queued_for_deletion()
	_check(dead_ok, "dead = true clears and frees BOTH active puffs and parked _rcs_puff_pool nodes")
	await process_frame
	var dead_freed: bool = not is_instance_valid(active_before_death[0]) \
		and not is_instance_valid(active_before_death[1]) \
		and not is_instance_valid(parked_before_death)
	_check(dead_freed, "All active and parked puff nodes on a dead ship finish freeing on next frame")
	sv_live.queue_free()
	await process_frame

	# 2b. die(true) fallback wreck path frees both active and parked pool nodes immediately.
	var sv_die: SV = _make_view(world, "sunward", true)
	sv_die.ring = MeshInstance3D.new()
	sv_die.add_child(sv_die.ring)
	var die_nodes: Array[MeshInstance3D] = _emit_pooled_burst(sv_die, "sunward", 3, 0.5, 0.4)
	var die_parked: MeshInstance3D = die_nodes[2]
	sv_die.puffs.remove_at(2)
	sv_die._retire_rcs_puff(die_parked)
	sv_die.die(true)
	var die_ok: bool = sv_die.dead and sv_die.puffs.is_empty() and sv_die._rcs_puff_pool.is_empty() \
		and not die_nodes[0].visible and die_nodes[0].is_queued_for_deletion() \
		and not die_nodes[1].visible and die_nodes[1].is_queued_for_deletion() \
		and not die_parked.visible and die_parked.is_queued_for_deletion()
	_check(die_ok, "die(true) frees both active puffs and parked _rcs_puff_pool nodes on dead wrecks")
	sv_die.queue_free()
	await process_frame

	# 3. _exit_tree() on a live ship (dead == false): frees BOTH active and parked pool nodes before dummy early return.
	var sv_exit: SV = _make_view(world, "eclipse", true)
	var exit_nodes: Array[MeshInstance3D] = _emit_pooled_burst(sv_exit, "eclipse", 5, 0.5, 0.6)
	# Park 3 of them, leave 2 active.
	for idx: int in range(4, 1, -1):
		var park_mi: MeshInstance3D = exit_nodes[idx]
		sv_exit.puffs.remove_at(idx)
		sv_exit._retire_rcs_puff(park_mi)
	var pre_exit_ok: bool = not sv_exit.dead and sv_exit.puffs.size() == 2 and sv_exit._rcs_puff_pool.size() == 3
	world.remove_child(sv_exit)
	var exit_ok: bool = pre_exit_ok and sv_exit.puffs.is_empty() and sv_exit._rcs_puff_pool.is_empty()
	for mi: MeshInstance3D in exit_nodes:
		exit_ok = exit_ok and not mi.visible and mi.is_queued_for_deletion()
	_check(exit_ok, "_exit_tree() on a live ship frees all active puffs and all parked _rcs_puff_pool nodes")
	await process_frame
	var exit_freed: bool = true
	for mi: MeshInstance3D in exit_nodes:
		if is_instance_valid(mi):
			exit_freed = false
	_check(exit_freed, "All puffs cleared in _exit_tree() finish freeing on next frame")
	sv_exit.free()


func _rcs_puff_pool_check_pair(sv: SV, nodes: Array[MeshInstance3D]) -> bool:
	if sv._rcs_puff_pool.size() != nodes.size():
		return false
	for mi: MeshInstance3D in nodes:
		if not is_instance_valid(mi) or mi.visible or mi.is_queued_for_deletion() or not sv._rcs_puff_pool.has(mi):
			return false
	return true


func _check_stale_reparented_and_foreign_pruning(world: Node3D) -> void:
	var sv: SV = _make_view(world, "sunward", true)
	var other_holder := Node3D.new()
	other_holder.name = "other_holder"
	world.add_child(other_holder)

	var _seeded: Array[MeshInstance3D] = _emit_pooled_burst(sv, "sunward", 5, 0.1, 0.2)
	sv._puffs_step(0.2)
	_check(sv._rcs_puff_pool.size() == 5 and _seeded.size() == 5, "Pruning fixture starts with 5 parked nodes")

	# Place the valid node at index 0 so reverse iteration in _pop_rcs_puff_pool visits and prunes all 4 bad entries first.
	var n_valid: MeshInstance3D = sv._rcs_puff_pool[0] as MeshInstance3D
	var n_reparented: MeshInstance3D = sv._rcs_puff_pool[1] as MeshInstance3D
	var n_detached: MeshInstance3D = sv._rcs_puff_pool[2] as MeshInstance3D
	var n_queued: MeshInstance3D = sv._rcs_puff_pool[3] as MeshInstance3D
	var n_freed: MeshInstance3D = sv._rcs_puff_pool[4] as MeshInstance3D

	# Corrupt pool entries: freed, queued, detached orphan, reparented to another node.
	n_freed.free()
	n_queued.queue_free()
	sv.remove_child(n_detached)
	sv.remove_child(n_reparented)
	other_holder.add_child(n_reparented)

	var popped: MeshInstance3D = sv._take_rcs_puff("sunward", Vector3.BACK, 2.0, 0.3, 0.8, 0.8, 0.5, Vector3.ZERO)
	var prune_ok: bool = popped == n_valid and sv._rcs_puff_pool.is_empty() \
		and n_detached.is_queued_for_deletion() \
		and is_instance_valid(n_reparented) and not n_reparented.is_queued_for_deletion() \
		and n_reparented.get_parent() == other_holder
	_check(prune_ok,
		"_pop_rcs_puff_pool safely prunes freed/queued/detached/reparented entries, frees orphans, and spares reparented children")
	sv._retire_rcs_puff(popped)

	# Foreign / mutated mesh or material nodes must never enter _rcs_puff_pool.
	var bad_mesh_mi: MeshInstance3D = sv._take_rcs_puff("sunward", Vector3.BACK, 2.0, 0.3, 0.8, 0.8, 0.6, Vector3.ZERO)
	bad_mesh_mi.mesh = _box_mesh(Vector3.ONE)
	sv._retire_rcs_puff(bad_mesh_mi)
	var foreign_ok: bool = bad_mesh_mi.is_queued_for_deletion() and not sv._rcs_puff_pool.has(bad_mesh_mi)
	_check(foreign_ok, "Mutated / foreign MeshInstance3D nodes are rejected by _can_pool_rcs_puff() and freed")

	# At-cap pruning: fill pool to cap, externally free 2 parked nodes, retire a new valid puff -> prunes and parks!
	var cap_nodes: Array[MeshInstance3D] = _emit_pooled_burst(sv, "sunward", SV.RCS_PUFF_POOL_CAP, 0.1, 0.1)
	sv._puffs_step(0.2)
	cap_nodes[0].free()
	cap_nodes[1].free()
	var late_mi: MeshInstance3D = MeshInstance3D.new()
	SV._configure_rcs_jet(late_mi, "sunward", Vector3.BACK, 2.0, 0.3, 0.8, 0.8, 0.4)
	late_mi.set_meta(&"rcs_puff_pooled", true)
	late_mi.name = "fx_rcs_puff_late"
	late_mi.top_level = true
	sv.add_child(late_mi)
	sv._retire_rcs_puff(late_mi)
	_check(sv._rcs_puff_pool.has(late_mi) and not late_mi.is_queued_for_deletion() \
		and sv._rcs_puff_pool.size() == SV.RCS_PUFF_POOL_CAP - 1,
		"At-cap _retire_rcs_puff() prunes stale entries before enforcing RCS_PUFF_POOL_CAP")

	# _clear_rcs_puff_pool() must spare any node externally reparented to another parent.
	var rep_clear_mi: MeshInstance3D = cap_nodes[2]
	sv.remove_child(rep_clear_mi)
	other_holder.add_child(rep_clear_mi)
	sv._clear_rcs_puff_pool()
	_check(sv._rcs_puff_pool.is_empty() and is_instance_valid(rep_clear_mi) \
		and not rep_clear_mi.is_queued_for_deletion() and rep_clear_mi.get_parent() == other_holder,
		"_clear_rcs_puff_pool() clears pool without freeing nodes reparented to another parent")

	other_holder.queue_free()
	sv.queue_free()
	await process_frame


func _check_headless_puff_contract(world: Node3D) -> void:
	var sv: SV = _make_view(world, "sunward", true)
	var rcs_hp := Node3D.new()
	rcs_hp.name = "hp_rcs_0"
	rcs_hp.position = Vector3(4.5, 0.2, 1.8)
	rcs_hp.set_meta("extras", {
		"kind": "rcs",
		"side": "S",
		"mouth_dir": [0.0, 0.0, 1.0],
		"mouths": [[-0.2, 0.0, 0.1], [0.2, 0.0, 0.1]],
		"radius": 0.12,
	})
	sv.hull.add_child(rcs_hp)
	sv.attach = null
	var before_jets: int = sv.jet_count
	var before_emitted: int = sv.puff_emitted_count
	sv._puff(Vector3(4.5, 0.2, 1.8), Vector3(0.0, 0.0, 1.0), 1.0, Vector3(0.0, 0.0, 1.0))
	var worlds_arr: Array = sv.last_puff_rcs.get("bore_worlds", []) as Array
	var meta_ok: bool = sv.jet_count == before_jets + 1 \
		and sv.puff_emitted_count == before_emitted + 1 \
		and bool(sv.last_puff_rcs.get("from_mouths", false)) \
		and worlds_arr.size() == 2
	if DisplayServer.get_name() == "headless":
		_check(meta_ok and sv.puffs.is_empty() and sv._rcs_puff_pool.is_empty(),
			"Headless _puff() preserves jet_count, puff_emitted_count, last_puff_rcs, and early return")
	else:
		_check(meta_ok and sv.puffs.size() == 2,
			"Non-headless _puff() populates pooled puffs and preserves jet_count/last_puff_rcs")
	sv.queue_free()
	await process_frame


func _check_zero_static_var_additions(world: Node3D) -> void:
	# Use Godot runtime reflection (no source-text scraping per issue 4084 / source_text_4084_tests.js):
	# verify baseline static vars resolve on the GDScript object (positive control), while _rcs_puff_pool
	# and _rcs_puff_seq are strictly instance script variables (never static) and RCS_PUFF_POOL_CAP is a const.
	var sv_script: GDScript = SV
	var static_probe_ok: bool = ("_rcs_mesh" in sv_script) and ("_rcs_mats" in sv_script) \
		and ("manifest_path" in sv_script) and (sv_script.get("_rcs_mats") is Dictionary)
	var no_pool_statics: bool = (not ("_rcs_puff_pool" in sv_script)) \
		and (not ("_rcs_puff_seq" in sv_script)) \
		and sv_script.get("_rcs_puff_pool") == null \
		and sv_script.get("_rcs_puff_seq") == null
	var instance_vars: Dictionary = {}
	for prop: Dictionary in sv_script.get_script_property_list():
		if (int(prop.get("usage", 0)) & PROPERTY_USAGE_SCRIPT_VARIABLE) != 0:
			instance_vars[String(prop.get("name", ""))] = true
	var consts: Dictionary = sv_script.get_script_constant_map()
	var pool_is_instance: bool = instance_vars.has("_rcs_puff_pool") and instance_vars.has("_rcs_puff_seq") \
		and consts.has("RCS_PUFF_POOL_CAP") and int(consts["RCS_PUFF_POOL_CAP"]) == 32
	_check(static_probe_ok and no_pool_statics and pool_is_instance,
		"ShipView adds zero static vars for puff pooling (_rcs_puff_pool and _rcs_puff_seq are instance vars; RCS_PUFF_POOL_CAP is const)")

	# Behavioral proof: two ShipView instances own isolated _rcs_puff_pool arrays and _rcs_puff_seq counters.
	var sv_a: SV = _make_view(world, "sunward", true)
	var sv_b: SV = _make_view(world, "sunward", true)
	var distinct_pools: bool = not is_same(sv_a._rcs_puff_pool, sv_b._rcs_puff_pool)
	var mi_a: MeshInstance3D = sv_a._take_rcs_puff("sunward", Vector3.BACK, 2.0, 0.3, 0.8, 0.8, 0.25, Vector3.ZERO)
	sv_a._retire_rcs_puff(mi_a)
	var isolated_a: bool = distinct_pools and sv_a._rcs_puff_pool.size() == 1 and sv_a._rcs_puff_seq == 1 \
		and sv_b._rcs_puff_pool.is_empty() and sv_b._rcs_puff_seq == 0 \
		and is_instance_valid(mi_a) and not mi_a.visible and mi_a.get_parent() == sv_a
	var mi_b: MeshInstance3D = sv_b._take_rcs_puff("sunward", Vector3.BACK, 2.0, 0.3, 0.8, 0.8, 0.50, Vector3.ZERO)
	sv_b._retire_rcs_puff(mi_b)
	sv_a.dead = true
	var isolated_death: bool = sv_a._rcs_puff_pool.is_empty() and mi_a.is_queued_for_deletion() \
		and sv_b._rcs_puff_pool.size() == 1 and is_instance_valid(mi_b) \
		and not mi_b.is_queued_for_deletion() and not mi_b.visible and mi_b.get_parent() == sv_b
	_check(isolated_a and isolated_death,
		"Two ShipView instances own isolated _rcs_puff_pool arrays and _rcs_puff_seq counters across take/retire/death")
	sv_a.queue_free()
	sv_b.queue_free()
	await process_frame


func _run() -> void:
	await process_frame
	var orphans_before: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var world := Node3D.new()
	world.name = "world"
	root.add_child(world)

	_check_public_api_and_configure()
	await _check_reuse_bursts_and_motion(world)
	await _check_material_matching_and_shader_reset(world)
	await _check_cap_and_duplicate_retire(world)
	await _check_non_finite_zero_dir_and_sprite_path(world)
	await _check_clear_live_vs_dead_and_exit_tree(world)
	await _check_stale_reparented_and_foreign_pruning(world)
	await _check_headless_puff_contract(world)
	await _check_zero_static_var_additions(world)

	world.queue_free()
	await process_frame
	await process_frame

	var mesh_ref: WeakRef = weakref(SV._rcs_quad_mesh())
	var mat_ref: WeakRef = weakref(SV._rcs_jet_mat(0))
	STATIC_CACHES.clear_all()
	_check(mesh_ref.get_ref() == null and mat_ref.get_ref() == null and SV._rcs_mats.is_empty(),
		"StaticCaches.clear_all() releases shared RCS mesh and materials cleanly")

	var orphans_after: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	_check(orphans_after <= orphans_before,
		"Zero orphan nodes leaked across ShipView RCS puff pooling and teardown (before=%d, after=%d)"
		% [orphans_before, orphans_after])

	print("SHIP_RCS_PUFF_POOL_5381 %s (%d checks, %d failures)" % [
		"PASS" if failures == 0 else "FAIL", checks, failures])
	quit(0 if failures == 0 else 1)
