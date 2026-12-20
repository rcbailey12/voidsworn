extends SceneTree
## Issue 4201 (Wave 5 Phase 5E-C): verify zero-visual-risk breach launch offload, material bind caching,
## breach worker speedup / LOD mask / packed edge keys / untouched multi-surface reuse, and dirty-gated
## non-rig turret transforms + idle ship loops.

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
	_check_multi_surface_reuse_and_parity()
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


func _multi_surface_mesh(subdiv_main := 24, subdiv_h := 6, subdiv_d := 10) -> ArrayMesh:
	var am := ArrayMesh.new()
	var main_box := BoxMesh.new()
	main_box.size = Vector3(24, 5, 8)
	main_box.subdivide_width = subdiv_main
	main_box.subdivide_height = subdiv_h
	main_box.subdivide_depth = subdiv_d
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, main_box.get_mesh_arrays())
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
		am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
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


func _check_multi_surface_reuse_and_parity() -> void:
	_check(PROXY.MIN_TRIS == 4096, "PROXY.MIN_TRIS lowered to 4096 (%d)" % PROXY.MIN_TRIS)
	PROXY.clear_session()
	var fx := _new_fx()
	# Medium-density mesh (~5,900 tris on surface 0: now >= 4096 so it uses PROXY.Stand!) + 2 untouched surfaces.
	var am := _multi_surface_mesh(50, 8, 16)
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
	PROXY.enabled_override = -1
	# Apply multi-surface split: surface 0 rebuilt, surfaces 1 & 2 rendered via cached untouched 1-surface meshes.
	var up0 := PROXY.untouched_surf_uploads
	var hit0 := PROXY.untouched_surf_hits
	s1._ents[1] = [hole1]
	s1._dmg_request(fx)
	s1.flush_damage(fx)
	var up1 := PROXY.untouched_surf_uploads
	var split1: Dictionary = mi1.get_meta("fx_split_surfs", {}) if mi1.has_meta("fx_split_surfs") else {}
	var rebuilt_mesh := mi1.mesh as ArrayMesh
	_check(rebuilt_mesh != am and rebuilt_mesh.get_surface_count() == 3 and split1.size() == 2 and up1 - up0 == 2,
		"multi-surface split: keeps 3 surface slots on mi.mesh, splits 2 untouched surfaces (uploads=%d)" % [up1 - up0])
	_check(rebuilt_mesh.surface_get_array_len(1) == 1 and rebuilt_mesh.surface_get_array_len(2) == 1,
		"multi-surface split: untouched slots in rebuilt ArrayMesh hold 1-vertex placeholders instead of full geometry")
	_check(s1.current_arrays(mi1, 0) == s1._dmg_drawn_surfs[0] and s1.current_arrays(mi1, 1) == s1._orig[1]["arrays"]
			and s1.current_arrays(mi1, 2) == s1._orig[2]["arrays"],
		"multi-surface split: current_arrays returns rebuilt surface 0 and original surfaces 1 & 2")
	# Second hit on same ship + first hit on a second ship sharing the same ArrayMesh: 0 new untouched uploads!
	var hole2 := BREACH.place_hole(s1.hull, Vector3(-6, 2.5, 0), Vector3.UP, s1.hull.L * 0.04, 7.7, "glasswrights")
	hole2.sec = 0
	s1._ents[0] = [hole2]
	s1._dmg_request(fx)
	s1.flush_damage(fx)
	var made2 := _fixture_ship(fx, "ms2", "glasswrights", am, Vector3(0, 0, 40))
	var s2 = made2[0]
	s2._ents[1] = [hole1]
	s2._dmg_request(fx)
	s2.flush_damage(fx)
	_check(PROXY.untouched_surf_uploads == up1 and PROXY.untouched_surf_hits >= hit0 + 4,
		"multi-surface split: repeat rebuild and second ship hit untouched surface cache with 0 uploads (hits=%d)" % [PROXY.untouched_surf_hits - hit0])
	# Full repair restores original mesh and removes split children cleanly.
	s1._ents = [[], [], []]
	s1._dmg_request(fx)
	s1.flush_damage(fx)
	_check(mi1.mesh == am and not mi1.has_meta("fx_split_surfs"),
		"multi-surface split: full repair restores original ArrayMesh and clears split children")
	fx.remove_ship("ms1")
	fx.remove_ship("ms2")
	(made1[2] as Node).queue_free()
	(made2[2] as Node).queue_free()
	fx.release()
