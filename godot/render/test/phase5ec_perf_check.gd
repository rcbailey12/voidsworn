extends SceneTree
## Issue 4201 (Wave 5 Phase 5E-C): verify zero-visual-risk breach launch offload, material bind caching
## (including mutable plate tone and set_v2/bind_plate cross-invalidation), breach worker speedup / LOD mask /
## packed edge keys / untouched surface LOD and vertex preservation, and dirty-gated non-rig turret transforms
## + idle ship loops.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const HULL := preload("res://fx/fx_hull.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const PROXY := preload("res://fx/fx_destruct_proxy.gd")
const CANON := preload("res://bench/destruct_canon.gd")

var failures := 0
var world: Node3D


func _init() -> void:
	GUARD.arm(self, "phase5ec_perf_check", 120.0)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if ok:
		print("  ok: ", msg)
	else:
		failures += 1
		printerr("  FAIL: ", msg)


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	_check_material_bind_cache()
	_check_deferred_place_hole()
	_check_turret_dirty_gate()
	_check_idle_ship_loops()
	_check_edge_keys_and_lods()
	_check_multi_surface_lods_and_parity()
	_check_hull_nan_guard_4209()
	PROXY.clear_session()
	world.free()
	print("phase5ec_perf_check: %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures else 0)


func _new_fx() -> FX:
	var fx := FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.defer_initial_cuts = true
	fx.setup({"quality": "high", "seed": 4201, "shake": 0.0})
	return fx


func _multi_surface_mesh(subdiv_main := 24, subdiv_h := 6, subdiv_d := 10, with_lods := false) -> ArrayMesh:
	var am := ArrayMesh.new()
	var main_box := BoxMesh.new()
	main_box.size = Vector3(24, 5, 8)
	main_box.subdivide_width = subdiv_main
	main_box.subdivide_height = subdiv_h
	main_box.subdivide_depth = subdiv_d
	var main_arr := main_box.get_mesh_arrays()
	var main_lods := {}
	if with_lods:
		var idx0: PackedInt32Array = main_arr[Mesh.ARRAY_INDEX]
		var nt0 := idx0.size() / 3
		var l1 := PackedInt32Array()
		for t in range(0, nt0, 2):
			l1.append(idx0[t * 3]); l1.append(idx0[t * 3 + 1]); l1.append(idx0[t * 3 + 2])
		main_lods[0.6] = l1
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, main_arr, [], main_lods)
	var m0 := StandardMaterial3D.new()
	m0.resource_name = "p5ec_main"
	am.surface_set_material(0, m0)
	# Two distant untouched non-interior surfaces on the same ArrayMesh.
	for si in [1, 2]:
		var far_box := BoxMesh.new()
		far_box.size = Vector3(4, 2, 4)
		far_box.subdivide_width = 6
		far_box.subdivide_depth = 6
		var arr := far_box.get_mesh_arrays()
		var off := Vector3(50.0 * float(si), 0.0, 0.0)
		arr[Mesh.ARRAY_VERTEX] = Transform3D(Basis.IDENTITY, off) * (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array)
		var far_lods := {}
		if with_lods:
			var idxs: PackedInt32Array = arr[Mesh.ARRAY_INDEX]
			var nts := idxs.size() / 3
			var fl1 := PackedInt32Array()
			var fl2 := PackedInt32Array()
			for t in range(0, nts, 2):
				fl1.append(idxs[t * 3]); fl1.append(idxs[t * 3 + 1]); fl1.append(idxs[t * 3 + 2])
			for t in range(0, nts, 4):
				fl2.append(idxs[t * 3]); fl2.append(idxs[t * 3 + 1]); fl2.append(idxs[t * 3 + 2])
			far_lods[0.5] = fl1
			far_lods[1.5] = fl2
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr, [], far_lods)
		var ms := StandardMaterial3D.new()
		ms.resource_name = "p5ec_far_%d" % si
		am.surface_set_material(si, ms)
	return am


func _fixture_ship(fx: FX, sid: String, faction: String, am: ArrayMesh, pos := Vector3.ZERO) -> Array:
	var body := Node3D.new()
	world.add_child(body)
	body.position = pos
	var mi := MeshInstance3D.new()
	mi.mesh = am
	body.add_child(mi)
	fx.add_ship(sid, body, {"faction": faction, "cls": "Cruiser", "size": 1.0, "meshes": [mi], "shielded": false})
	fx._later.clear()
	var s = fx.ship(sid)
	s.hull.authored = true
	for i in 3:
		s._anchors["a%d" % i] = {"p": Vector3((i - 1) * 7.0, 2.5, 0.0), "n": Vector3.UP, "t": {}}
		s._anchors["b%d" % i] = {"p": Vector3((i - 1) * 7.0 + 2.0, 2.5, 1.5), "n": Vector3.UP, "t": {}}
	return [s, mi, body]


func _check_material_bind_cache() -> void:
	var fx := _new_fx()
	var am := _multi_surface_mesh(12)
	var made := _fixture_ship(fx, "mat_cache", "sunward", am)
	var s = made[0]
	var mi: MeshInstance3D = made[1]
	var v0 := HULL.v2_bind_count
	var p0 := HULL.plate_bind_count
	s.ensure_damage_surfaces(fx)
	var v1 := HULL.v2_bind_count
	var p1 := HULL.plate_bind_count
	_check(v1 - v0 == 3 and p1 - p0 == 3,
		"material cache: first bind writes all 3 surfaces once (v2=%d, plate=%d)" % [v1 - v0, p1 - p0])
	# Repeat _inside_overlay 5 times with same faction and mouths: 0 redundant set_v2 / bind_plate calls.
	for _k in 5:
		BREACH._inside_overlay(fx, s, [mi], [], Color.WHITE)
	var mat0 := mi.get_surface_override_material(0) as ShaderMaterial
	var wv_sw := BREACH.wound_of("sunward")
	for _k in 5:
		HULL.set_v2(mat0, wv_sw)
		HULL.bind_plate(mat0, "sunward", wv_sw)
	_check(HULL.v2_bind_count == v1 and HULL.plate_bind_count == p1,
		"material cache: 5 repeated _inside_overlay + set_v2/bind_plate calls perform 0 redundant binds (v2_d=%d, plate_d=%d)" % [
			HULL.v2_bind_count - v1, HULL.plate_bind_count - p1])
	# Switching profile invalidates cache immediately and updates shader parameters.
	var wv_hb := BREACH.wound_of("hullbreakers")
	HULL.set_v2(mat0, wv_hb)
	_check(HULL.v2_bind_count == v1 + 1 and int(mat0.get_shader_parameter("fx_v2")) == int(wv_hb.get("kind", -1)),
		"material cache: switching wound profile rebinds once and updates fx_v2")
	HULL.set_v2(mat0, {})
	_check(HULL.v2_bind_count == v1 + 2 and int(mat0.get_shader_parameter("fx_v2")) == -1,
		"material cache: clearing wound profile rebinds once and sets fx_v2=-1")
	HULL.set_v2(mat0, {})
	_check(HULL.v2_bind_count == v1 + 2, "material cache: repeated empty profile hits cache")
	# Round 2 regression (a): mutating a profile's plate Array in-place invalidates both set_v2 and bind_plate caches.
	var wv_mut: Dictionary = BREACH.wound_of("sunward").duplicate(true)
	wv_mut["plate"] = [0.111, 0.222, 0.333]
	HULL.set_v2(mat0, wv_mut)
	var v_mut0 := HULL.v2_bind_count
	var p_mut0 := HULL.plate_bind_count
	var tone_a: Vector3 = mat0.get_shader_parameter("plate_tone")
	(wv_mut["plate"] as Array)[0] = 0.444
	HULL.set_v2(mat0, wv_mut)
	var tone_b: Vector3 = mat0.get_shader_parameter("plate_tone")
	_check(HULL.v2_bind_count == v_mut0 + 1 and HULL.plate_bind_count == p_mut0 + 1
			and tone_a.is_equal_approx(Vector3(0.111, 0.222, 0.333))
			and tone_b.is_equal_approx(Vector3(0.444, 0.222, 0.333)),
		"material cache: in-place plate Array mutation invalidates set_v2 and updates plate_tone")
	(wv_mut["plate"] as Array)[1] = 0.555
	var p_mut1 := HULL.plate_bind_count
	HULL.bind_plate(mat0, "sunward", wv_mut)
	var tone_c: Vector3 = mat0.get_shader_parameter("plate_tone")
	_check(HULL.plate_bind_count == p_mut1 + 1 and tone_c.is_equal_approx(Vector3(0.444, 0.555, 0.333)),
		"material cache: in-place plate Array mutation invalidates direct bind_plate and updates plate_tone")
	# Round 2 regression (b): bind_plate with a non-iron faction (Glasswrights, plate_on=false) cross-invalidates
	# fx_v2_key so a subsequent cached Sunward set_v2 restores plate_on=true and plate_tone cleanly.
	HULL.set_v2(mat0, wv_sw)
	var sw_tone: Vector3 = mat0.get_shader_parameter("plate_tone")
	var sw_on_before := bool(mat0.get_shader_parameter("plate_on"))
	var wv_gw := BREACH.wound_of("glasswrights")
	HULL.bind_plate(mat0, "glasswrights", wv_gw)
	var gw_on := bool(mat0.get_shader_parameter("plate_on"))
	HULL.set_v2(mat0, wv_sw)
	var sw_on_after := bool(mat0.get_shader_parameter("plate_on"))
	var sw_tone_after: Vector3 = mat0.get_shader_parameter("plate_tone")
	_check(sw_on_before and not gw_on and sw_on_after and sw_tone_after.is_equal_approx(sw_tone),
		"material cache: Glasswright bind_plate cross-invalidates fx_v2_key so cached Sunward set_v2 restores plate_on")
	fx.remove_ship("mat_cache")
	(made[2] as Node).queue_free()
	fx.release()


func _check_deferred_place_hole() -> void:
	var fx := _new_fx()
	var am := _multi_surface_mesh(16)
	var made := _fixture_ship(fx, "defer_hole", "sunward", am)
	var s = made[0]
	# Reference synchronous _plan(defer_holes=false) for section 1 stage 4.
	var ref_ents: Array = s._plan(fx, 1, 4, false)
	var ref_cuts: Array = ref_ents.filter(func(e: BREACH.Ent) -> bool: return e.has_cut())
	_check(ref_cuts.size() == 2, "deferred place_hole: reference synchronous plan has 2 stage-4 cutouts")
	# Sync drops all 3 sections to stage 4: _build_section defers place_hole() onto worker (0 main-thread rays).
	s.sync(fx, {"hp": 10.0, "maxHp": 100.0, "sec": {
		"eng": {"hp": 10.0, "max": 100.0, "broken": true},
		"mid": {"hp": 10.0, "max": 100.0, "broken": true},
		"prow": {"hp": 10.0, "max": 100.0, "broken": true},
	}})
	var pending_count := 0
	for sec_i in 3:
		for e: BREACH.Ent in s._ents[sec_i]:
			if not e.pending_spec.is_empty():
				pending_count += 1
	_check(pending_count == 6, "deferred place_hole: sync queued 6 deferred holes without synchronous raycasts (%d)" % pending_count)
	s.flush_damage(fx)
	var rng_deferred: int = fx.rng.state
	var still_pending := 0
	for sec_i in 3:
		for e: BREACH.Ent in s._ents[sec_i]:
			if not e.pending_spec.is_empty():
				still_pending += 1
	var resolved_mid: Array = s._ents[1].filter(func(e: BREACH.Ent) -> bool: return e.has_cut())
	var same_geom := resolved_mid.size() == ref_cuts.size()
	if same_geom:
		for k in ref_cuts.size():
			var a: BREACH.Ent = ref_cuts[k]
			var b: BREACH.Ent = resolved_mid[k]
			same_geom = same_geom and a.c.is_equal_approx(b.c) and a.n.is_equal_approx(b.n) \
				and is_equal_approx(a.R, b.R) and is_equal_approx(a.th, b.th) and a.v2 == b.v2
	_check(still_pending == 0 and same_geom,
		"deferred place_hole: worker resolved all 6 holes identically to synchronous place_hole()")
	# Verify zero RNG drift: a twin ship rebuilding the exact same resolved entries ends at the exact same fx.rng.state.
	var fx_ref := _new_fx()
	var made_ref := _fixture_ship(fx_ref, "defer_hole", "sunward", am)
	var s_ref = made_ref[0]
	for sec_i in 3:
		s_ref.stage[sec_i] = 4
		s_ref._ents[sec_i] = s_ref._plan(fx_ref, sec_i, 4, false)
	s_ref._dmg_request(fx_ref)
	s_ref.flush_damage(fx_ref)
	var rng_sync_apply: int = fx_ref.rng.state
	var fx_def := _new_fx()
	var made_def := _fixture_ship(fx_def, "defer_hole", "sunward", am)
	var s_def = made_def[0]
	for sec_i in 3:
		s_def.stage[sec_i] = 4
		s_def._ents[sec_i] = s_def._plan(fx_def, sec_i, 4, true)
	s_def._dmg_request(fx_def)
	s_def.flush_damage(fx_def)
	_check(fx_def.rng.state == rng_sync_apply and rng_deferred != 0,
		"deferred place_hole: zero FX RNG drift between synchronous and deferred worker resolution")
	# Round 2 regression: a weapon hit arriving during a pending deferred rebuild must not be dropped when
	# planned holes later fail turret clearance, and must match post-rebuild weapon timing identically.
	var hull_box := BoxMesh.new()
	hull_box.size = Vector3(24, 5, 8)
	hull_box.subdivide_width = 24
	hull_box.subdivide_height = 6
	hull_box.subdivide_depth = 10
	var am_clean := ArrayMesh.new()
	am_clean.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, hull_box.get_mesh_arrays())
	am_clean.surface_set_material(0, StandardMaterial3D.new())
	var fx_pend := _new_fx()
	var fx_post := _new_fx()
	var made_pend := _fixture_ship(fx_pend, "wp_twin", "sunward", am_clean)
	var made_post := _fixture_ship(fx_post, "wp_twin", "sunward", am_clean)
	var s_pend = made_pend[0]
	var s_post = made_post[0]
	for pair in [[s_pend, made_pend[2]], [s_post, made_post[2]]]:
		var ship_obj = pair[0]
		var body_node: Node3D = pair[1]
		ship_obj._anchors["a1"] = {"p": Vector3(1.5, 2.5, 0.0), "n": Vector3.UP, "t": {}}
		ship_obj._anchors["b1"] = {"p": Vector3(2.5, 2.5, 0.5), "n": Vector3.UP, "t": {}}
		var tur := Node3D.new()
		tur.position = Vector3(2.0, 3.0, 0.25)
		var tmi := MeshInstance3D.new()
		var tbm := BoxMesh.new()
		tbm.size = Vector3(1.8, 1.0, 1.8)
		tmi.mesh = tbm
		tur.add_child(tmi)
		body_node.add_child(tur)
		ship_obj.hull.turrets.append({
			"node": tur, "rest": tur.transform, "xf": tur.transform,
			"segs": [], "full": true, "ymin": -180.0, "ymax": 180.0, "yaw": 0.0,
		})
		ship_obj._feet_done = false
		ship_obj._feet = []
	var sec_drop := {"hp": 70.0, "maxHp": 100.0, "sec": {
		"eng": {"hp": 100.0, "max": 100.0, "broken": false},
		"mid": {"hp": 10.0, "max": 100.0, "broken": true},
		"prow": {"hp": 100.0, "max": 100.0, "broken": false},
	}}
	var clear_hit := Vector3(-3.0, 2.5, 0.0)
	# Ship A: torpedo arrives while section 1's 2 planned holes are still pending on the worker.
	s_pend.sync(fx_pend, sec_drop)
	var queued_mid := 0
	for e: BREACH.Ent in s_pend._ents[1]:
		if not e.pending_spec.is_empty():
			queued_mid += 1
	s_pend.add_mark(fx_pend, "torp", 3, clear_hit, Vector3.UP, Vector3.DOWN, 40.0)
	var drain_a := 0
	while s_pend._dmg_task >= 0 and drain_a < 8:
		s_pend.flush_damage(fx_pend)
		drain_a += 1
	# Ship B: flush section 1 rebuild first, then deliver the exact same torpedo hit.
	s_post.sync(fx_post, sec_drop)
	s_post.flush_damage(fx_post)
	s_post.add_mark(fx_post, "torp", 3, clear_hit, Vector3.UP, Vector3.DOWN, 40.0)
	var drain_b := 0
	while s_post._dmg_task >= 0 and drain_b < 8:
		s_post.flush_damage(fx_post)
		drain_b += 1
	var cuts_pend: Array = s_pend._marks.filter(func(e: BREACH.Ent) -> bool: return e.has_cut() and e.v2 >= 0)
	var cuts_post: Array = s_post._marks.filter(func(e: BREACH.Ent) -> bool: return e.has_cut() and e.v2 >= 0)
	var mouths_pend: Array = BREACH.open_mouths(s_pend)
	var mouths_post: Array = BREACH.open_mouths(s_post)
	var wp_same := queued_mid == 2 and cuts_pend.size() == 1 and cuts_post.size() == 1 \
		and mouths_pend.size() == 1 and mouths_post.size() == 1 \
		and BREACH.hole_key(cuts_pend[0]) == BREACH.hole_key(cuts_post[0]) \
		and (cuts_pend[0] as BREACH.Ent).c.is_equal_approx((cuts_post[0] as BREACH.Ent).c)
	_check(wp_same,
		"deferred place_hole: weapon cut during pending rebuild survives failed-clearance planned holes identically (queued=%d, pend=%d, post=%d)" % [
			queued_mid, cuts_pend.size(), cuts_post.size()])
	# Also verify the clear-turret cap case: when both planned section-1 holes pass clearance, a weapon hit during
	# pending rebuild still respects V2_HOLES_SEC (0 extra weapon cuts, identical to post-rebuild).
	var fx_cap := _new_fx()
	var made_cap := _fixture_ship(fx_cap, "wp_cap", "sunward", am_clean)
	var s_cap = made_cap[0]
	s_cap.sync(fx_cap, sec_drop)
	s_cap.add_mark(fx_cap, "torp", 3, clear_hit, Vector3.UP, Vector3.DOWN, 40.0)
	var drain_c := 0
	while s_cap._dmg_task >= 0 and drain_c < 8:
		s_cap.flush_damage(fx_cap)
		drain_c += 1
	var cap_mark_cuts: Array = s_cap._marks.filter(func(e: BREACH.Ent) -> bool: return e.has_cut() and e.v2 >= 0)
	var cap_mouths: Array = BREACH.open_mouths(s_cap)
	_check(cap_mark_cuts.size() == 0 and cap_mouths.size() == 2,
		"deferred place_hole: clear planned holes still enforce V2_HOLES_SEC cap on pending weapon hit (marks=%d, mouths=%d)" % [
			cap_mark_cuts.size(), cap_mouths.size()])
	fx_pend.remove_ship("wp_twin")
	fx_post.remove_ship("wp_twin")
	fx_cap.remove_ship("wp_cap")
	(made_pend[2] as Node).queue_free()
	(made_post[2] as Node).queue_free()
	(made_cap[2] as Node).queue_free()
	fx_pend.release()
	fx_post.release()
	fx_cap.release()
	fx_ref.remove_ship("defer_hole")
	fx_def.remove_ship("defer_hole")
	(made_ref[2] as Node).queue_free()
	(made_def[2] as Node).queue_free()
	fx_ref.release()
	fx_def.release()
	fx.remove_ship("defer_hole")
	(made[2] as Node).queue_free()
	fx.release()


func _check_turret_dirty_gate() -> void:
	var h := HULL.new()
	var holder := Node3D.new()
	world.add_child(holder)
	for k in 6:
		var nd := Node3D.new()
		nd.position = Vector3(float(k) * 2.0, 1.0, 0.0)
		holder.add_child(nd)
		h.turrets.append({
			"node": nd, "rest": nd.transform, "xf": nd.transform,
			"segs": [], "full": true, "ymin": -180.0, "ymax": 180.0, "yaw": 0.0,
		})
	h.turret_step(0.0)
	var after_init := h.turret_transform_writes
	_check(after_init == 6, "turret dirty-gate: initial step applies 6 turrets once (%d)" % after_init)
	for f in range(1, 61):
		h.turret_step(float(f) / 60.0)
	_check(h.turret_transform_writes == after_init,
		"turret dirty-gate: 60 idle frames perform 0 redundant transform writes (delta=%d)" % [h.turret_transform_writes - after_init])
	# Rotate turret 0 via a traverse segment and jam turret 1 (yaw + pitch droop).
	h.turrets[0]["segs"] = [{"t0": 1.0, "t1": 1.5, "y0": 0.0, "y1": 45.0, "v0": 0.0}]
	h.jam_turret(1, 20.0, 12.0, 1.0, false)
	h.turret_step(1.25)
	var n0: Node3D = h.turrets[0]["node"]
	var n1: Node3D = h.turrets[1]["node"]
	_check(h.turret_transform_writes == after_init + 2 and absf(rad_to_deg(n0.rotation.y) - 22.5) < 1.0 and absf(n1.rotation.x) > 0.05,
		"turret dirty-gate: active yaw/pitch updates immediately (writes=%d, yaw0=%.1f)" % [h.turret_transform_writes - after_init, rad_to_deg(n0.rotation.y)])
	h.turret_step(2.0)
	var after_settle := h.turret_transform_writes
	for f in 30:
		h.turret_step(2.1 + float(f) / 60.0)
	_check(h.turret_transform_writes == after_settle,
		"turret dirty-gate: 30 frames after settling perform 0 writes (delta=%d)" % [h.turret_transform_writes - after_settle])
	holder.free()


class CalmRoot extends Node3D:
	var calm := false
	var engines: Array = []


func _check_idle_ship_loops() -> void:
	var fx := _new_fx()
	var body := CalmRoot.new()
	world.add_child(body)
	var fake_eng := Node3D.new()
	fake_eng.visible = true
	body.add_child(fake_eng)
	body.engines = [fake_eng]
	var mi := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(20, 4, 6)
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
	mi.mesh = am
	body.add_child(mi)
	fx.add_ship("idle_test", body, {"faction": "meridian", "cls": "Cruiser", "size": 1.0, "meshes": [mi], "shielded": false})
	var s = fx.ship("idle_test")
	_check(not fake_eng.visible, "idle ship: placeholder engine hidden on setup")
	_check(not s._reduce_motion(), "idle ship: calm starts false")
	body.calm = true
	_check(s._reduce_motion(), "idle ship: calm change seen immediately")
	body.calm = false
	# Simulate revive after death: re-shown placeholder engine is hidden again on dead->alive transition.
	s.dead = true
	fx.step(0.05)
	fake_eng.visible = true
	s.dead = false
	fx.step(0.05)
	_check(not fake_eng.visible, "idle ship: placeholder engine hidden again on revive")
	# Parked non-Sunward ship settles into trail idle early-out and unwounded _wound_step early-out.
	s._eng_cur = 0.3
	for _i in 20:
		fx.step(1.0 / 60.0)
	_check(s._trails_seeded and s._power_shown == 1.0, "idle ship: parked ship enters trail idle early-out with steady flick")
	# Moving wakes trails immediately.
	for _i in 6:
		body.position.x += 1.5
		fx.step(0.06)
	var any_vis := false
	for t in s._trails:
		if (t["mi"] as MeshInstance3D).visible:
			any_vis = true
	_check(any_vis, "idle ship: movement wakes trails immediately")
	fx.remove_ship("idle_test")
	body.free()
	fx.release()


func _check_edge_keys_and_lods() -> void:
	# 1. Packed int edge keys: in-range returns non-negative int, symmetric in (a, b), fallback Array outside range.
	var q := 0.0048
	var k_ab = BREACH._edge_key(Vector3(1.2, 2.5, -0.8), Vector3(1.25, 2.5, -0.78), q)
	var k_ba = BREACH._edge_key(Vector3(1.25, 2.5, -0.78), Vector3(1.2, 2.5, -0.8), q)
	var k_other = BREACH._edge_key(Vector3(1.2, 2.5, -0.8), Vector3(1.25, 2.5, -0.75), q)
	var k_far = BREACH._edge_key(Vector3(2.0, 1.0, 2.0), Vector3(2.0, 1.0, 2.5), 0.001)
	_check(k_ab is int and k_ab == k_ba and k_ab != k_other and k_far is Array,
		"edge keys: in-range packed int symmetric/distinct, wide delta falls back cleanly to Array")
	# 2. _filter_surface_lods fast-return (no cuts) + 6-bit outcode mask (with cut + wide bridging triangle).
	var P := PackedVector3Array([
		Vector3(-10, 2.5, -10), Vector3(10, 2.5, -10), Vector3(0, 2.5, 10),   # wide triangle bridging over origin
		Vector3(20, 2.5, 0), Vector3(21, 2.5, 0), Vector3(20, 2.5, 1),        # far outside cut box
	])
	var sd_lods := {1.0: PackedInt32Array([0, 1, 2, 3, 4, 5])}
	var out_nocut := {}
	BREACH._filter_surface_lods(sd_lods, P, P.size(), 12, [], AABB(Vector3(-15, 0, -15), Vector3(40, 5, 30)), out_nocut, P.size())
	_check(out_nocut.has(1.0) and out_nocut[1.0] == sd_lods[1.0],
		"LOD filter: cut-free fast-return preserves LOD index buffer")
	var hole := BREACH.hole(null, Vector3(0, 2.5, 0), Vector3.UP, 1.0, 0.0, 0.0, 1.0)
	var out_cut := {}
	BREACH._filter_surface_lods(sd_lods, P, P.size(), 12, [hole], AABB(Vector3(-15, 0, -15), Vector3(40, 5, 30)), out_cut, P.size())
	_check(out_cut.has(1.0) and (out_cut[1.0] as PackedInt32Array) == PackedInt32Array([3, 4, 5]),
		"LOD filter: 6-bit vertex outcode catches bridging triangle (verts all outside box) and keeps far triangle")


func _check_multi_surface_lods_and_parity() -> void:
	_check(PROXY.MIN_TRIS == 4096, "PROXY.MIN_TRIS lowered to 4096 (%d)" % PROXY.MIN_TRIS)
	PROXY.clear_session()
	var fx := _new_fx()
	# Medium-density mesh (~5,900 tris on surface 0: now >= 4096 so it uses PROXY.Stand!) + 2 untouched surfaces with LODs.
	var am := _multi_surface_mesh(50, 8, 16, true)
	var orig_v1 := am.surface_get_array_len(1)
	var orig_v2 := am.surface_get_array_len(2)
	var orig_lods1: Dictionary = PROXY.surface_lods(am, 1)
	var orig_lods2: Dictionary = PROXY.surface_lods(am, 2)
	var made1 := _fixture_ship(fx, "ms1", "glasswrights", am, Vector3.ZERO)
	var s1 = made1[0]
	var mi1: MeshInstance3D = made1[1]
	var hole1 := BREACH.place_hole(s1.hull, Vector3(0, 2.5, 0), Vector3.UP, s1.hull.L * 0.048, 3.3, "glasswrights")
	hole1.sec = 1
	# Canonical parity check on the 5k+ surface: proxy OFF vs proxy ON must match identically!
	PROXY.enabled_override = 0
	var off_res := CANON.worker_rebuild(s1, [hole1], {})
	var off_canon := CANON.wound_canon(off_res, s1.hull.L)
	PROXY.enabled_override = 1
	var on_cache := {}
	var on_res := CANON.worker_rebuild(s1, [hole1], on_cache)
	var on_canon := CANON.wound_canon(on_res, s1.hull.L)
	var diff := CANON.diff(off_canon, on_canon)
	_check(on_cache[0].has("stand") and diff.is_empty(),
		"5k-tri surface uses PROXY.Stand and matches grid canonically %s" % str(diff))
	_check(on_res["surfs"][0] != null and on_res["surfs"][1] == null and on_res["surfs"][2] == null,
		"multi-surface worker skips cut/weld work on untouched surfaces 1 & 2")
	PROXY.enabled_override = -1
	# Apply breach: untouched surfaces stay directly in mi1.mesh with 100% of vertices and exact imported LODs (no fx_surf_* child split).
	s1._ents[1] = [hole1]
	s1._dmg_request(fx)
	s1.flush_damage(fx)
	var rebuilt_mesh := mi1.mesh as ArrayMesh
	var has_split_child := false
	for ch in mi1.get_children():
		if ch.name.begins_with("fx_surf_"):
			has_split_child = true
	_check(rebuilt_mesh != am and rebuilt_mesh.get_surface_count() == 3 and not has_split_child and not mi1.has_meta("fx_split_surfs"),
		"multi-surface rebuild keeps all 3 surfaces directly on mi.mesh with 0 fx_surf_* child nodes")
	_check(rebuilt_mesh.surface_get_array_len(1) == orig_v1 and rebuilt_mesh.surface_get_array_len(2) == orig_v2,
		"multi-surface rebuild preserves 100%% of untouched surface vertices (v1=%d/%d, v2=%d/%d)" % [
			rebuilt_mesh.surface_get_array_len(1), orig_v1, rebuilt_mesh.surface_get_array_len(2), orig_v2])
	var reb_lods1: Dictionary = PROXY.surface_lods(rebuilt_mesh, 1)
	var reb_lods2: Dictionary = PROXY.surface_lods(rebuilt_mesh, 2)
	var lods_exact := reb_lods1.size() == 2 and reb_lods2.size() == 2
	for k in orig_lods1:
		var matched := false
		for rk in reb_lods1:
			if absf(float(rk) - float(k)) < 1e-4 and (reb_lods1[rk] as PackedInt32Array) == (orig_lods1[k] as PackedInt32Array):
				matched = true
		lods_exact = lods_exact and matched
	for k in orig_lods2:
		var matched := false
		for rk in reb_lods2:
			if absf(float(rk) - float(k)) < 1e-4 and (reb_lods2[rk] as PackedInt32Array) == (orig_lods2[k] as PackedInt32Array):
				matched = true
		lods_exact = lods_exact and matched
	_check(lods_exact, "multi-surface rebuild preserves byte-identical imported LOD index buffers on untouched surfaces 1 & 2")
	_check(s1.current_arrays(mi1, 0) == s1._dmg_drawn_surfs[0] and s1.current_arrays(mi1, 1) == s1._orig[1]["arrays"]
			and s1.current_arrays(mi1, 2) == s1._orig[2]["arrays"],
		"multi-surface rebuild: current_arrays returns rebuilt surface 0 and original surfaces 1 & 2")
	# Verify DEATH._hulk / direct mesh reads see 100% of untouched surface vertices on the rebuilt ArrayMesh.
	var orig_s1_tris := (am.surface_get_arrays(1)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	var orig_s2_tris := (am.surface_get_arrays(2)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	var reb_s1_tris := (rebuilt_mesh.surface_get_arrays(1)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	var reb_s2_tris := (rebuilt_mesh.surface_get_arrays(2)[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	_check(reb_s1_tris == orig_s1_tris and reb_s2_tris == orig_s2_tris,
		"multi-surface rebuild: direct mesh readback keeps 100% of untouched triangles for DEATH._hulk")
	# Full repair restores original mesh cleanly.
	s1._ents = [[], [], []]
	s1._dmg_request(fx)
	s1.flush_damage(fx)
	_check(mi1.mesh == am, "multi-surface rebuild: full repair restores original ArrayMesh")
	fx.remove_ship("ms1")
	(made1[2] as Node).queue_free()
	fx.release()


func _check_hull_nan_guard_4209() -> void:
	var sm := HULL.damage_material(StandardMaterial3D.new(), Transform3D.IDENTITY, {}, 20.0)
	var code := sm.shader.code if sm != null and sm.shader != null else ""
	_check(not code.is_empty() and code.contains("inversesqrt(max(dot(fx_hull_n, fx_hull_n), 1e-12))")
		and not code.contains("normalize(fx_hull_n)"),
		"fx_hull.gd damage shader guards fx_hull_n with inversesqrt(max(dot(...), 1e-12)) and compiles cleanly")
