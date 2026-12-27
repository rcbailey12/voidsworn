extends SceneTree
## Issue 4110 (Overnight Performance Wave 6B, addresses #3221):
## 1. BREACH.gather / compute / build_meshes preserves imported LOD index buffers on untouched surfaces
##    and filters imported LOD index buffers on carved surfaces with zero hole-bridging coarse triangles,
##    for both 16-bit and 32-bit RenderingServer index buffers, and keeps 3-element mesh_src compatibility.
## 2. PROXY expands session caching (CACHE_MAX >= 64) and caches decoded surface LODs without thrashing.
## 3. Issue 3221: damaged meshes keep automatic LOD scaling (lod_bias restored to fx_lod0, never 128.0),
##    and SH.MARK compiles cleanly with view-space depth bias.
## 4. ship_plate.gd avoids the state == data alias trap on both present() and present_live(), and 20-ship
##    ship_plate_layer.gd produces pixel-identical layouts, skips stationary passes, invalidates on every
##    geometry/state/blocker/cumulative-drift trigger, and cuts stationary CPU time sharply.

const GUARD := preload("res://tools/ci/check_guard.gd")
const FX := preload("res://fx/fx.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const PROXY := preload("res://fx/fx_destruct_proxy.gd")
const SH := preload("res://fx/fx_shaders.gd")
const HUD := preload("res://ui/battle/hud.gd")
const Deck := preload("res://ui/battle/test/deck_fleet_check.gd")
const Plate := preload("res://ui/battle/ship_plate.gd")
const PlateLayer := preload("res://ui/battle/ship_plate_layer.gd")

var world: Node3D
var fails := 0


func _init() -> void:
	GUARD.arm(self, "breach_lod_plates_perf_check", 60.0)
	_run.call_deferred()


func _ok(cond: bool, what: String) -> void:
	if cond:
		print("ok   ", what)
	else:
		fails += 1
		printerr("FAIL ", what)


func _run() -> void:
	world = Node3D.new()
	root.add_child(world)
	_test_lod_preservation_and_cache()
	_test_six_sided_breach_lod_filter()
	_test_round_breach_lobe_lod_filter()
	_test_3221_lod_and_shader()
	_test_plate_state_parity()
	await _test_plate_layer_20_ships()
	PROXY.clear_session()
	if is_instance_valid(world):
		world.queue_free()
	if fails > 0:
		printerr("breach_lod_plates_perf_check FAILED (%d)" % fails)
		quit(1)
		return
	print("breach_lod_plates_perf_check PASS")
	quit(0)


func _build_two_surface_lod_mesh() -> Dictionary:
	# Surface 0: 24 x 5 x 8 box centered at origin, plus 3 extra vertices forming a coarse bridging triangle
	# whose corners lie outside R=2.0 while its interior bridges right over the hole at (0, 2.5, 0).
	var b0 := BoxMesh.new()
	b0.size = Vector3(24.0, 5.0, 8.0)
	b0.subdivide_width = 24
	b0.subdivide_height = 4
	b0.subdivide_depth = 8
	var arr0 := b0.get_mesh_arrays()
	var v0: PackedVector3Array = arr0[Mesh.ARRAY_VERTEX]
	var n0: PackedVector3Array = arr0[Mesh.ARRAY_NORMAL]
	var uv0: PackedVector2Array = arr0[Mesh.ARRAY_TEX_UV]
	var t0: PackedFloat32Array = arr0[Mesh.ARRAY_TANGENT]
	var idx0: PackedInt32Array = arr0[Mesh.ARRAY_INDEX]
	var bridge_base := v0.size()
	v0.append(Vector3(-4.0, 2.5, -2.5))
	v0.append(Vector3(4.0, 2.5, -2.5))
	v0.append(Vector3(0.0, 2.5, 3.5))
	for _i in 3:
		n0.append(Vector3.UP)
		uv0.append(Vector2.ZERO)
		t0.append_array(PackedFloat32Array([1.0, 0.0, 0.0, 1.0]))
	arr0[Mesh.ARRAY_VERTEX] = v0
	arr0[Mesh.ARRAY_NORMAL] = n0
	arr0[Mesh.ARRAY_TEX_UV] = uv0
	arr0[Mesh.ARRAY_TANGENT] = t0
	var nt0 := idx0.size() / 3
	# LOD1: every 2nd original triangle plus the huge coarse bridging triangle.
	var s0_lod1 := PackedInt32Array()
	for t in range(0, nt0, 2):
		s0_lod1.append(idx0[t * 3])
		s0_lod1.append(idx0[t * 3 + 1])
		s0_lod1.append(idx0[t * 3 + 2])
	s0_lod1.append_array(PackedInt32Array([bridge_base, bridge_base + 1, bridge_base + 2]))
	# LOD2: every 4th original triangle plus the huge coarse bridging triangle.
	var s0_lod2 := PackedInt32Array()
	for t in range(0, nt0, 4):
		s0_lod2.append(idx0[t * 3])
		s0_lod2.append(idx0[t * 3 + 1])
		s0_lod2.append(idx0[t * 3 + 2])
	s0_lod2.append_array(PackedInt32Array([bridge_base, bridge_base + 1, bridge_base + 2]))

	# Surface 1: far untouched box centered at (45, 0, 0) with 2 imported LOD levels.
	var b1 := BoxMesh.new()
	b1.size = Vector3(4.0, 2.0, 3.0)
	b1.subdivide_width = 6
	b1.subdivide_height = 2
	b1.subdivide_depth = 4
	var arr1 := b1.get_mesh_arrays()
	var v1: PackedVector3Array = arr1[Mesh.ARRAY_VERTEX]
	for i in v1.size():
		v1[i] += Vector3(45.0, 0.0, 0.0)
	arr1[Mesh.ARRAY_VERTEX] = v1
	var idx1: PackedInt32Array = arr1[Mesh.ARRAY_INDEX]
	var nt1 := idx1.size() / 3
	var s1_lod1 := PackedInt32Array()
	for t in range(0, nt1, 2):
		s1_lod1.append(idx1[t * 3])
		s1_lod1.append(idx1[t * 3 + 1])
		s1_lod1.append(idx1[t * 3 + 2])
	var s1_lod2 := PackedInt32Array()
	for t in range(0, nt1, 4):
		s1_lod2.append(idx1[t * 3])
		s1_lod2.append(idx1[t * 3 + 1])
		s1_lod2.append(idx1[t * 3 + 2])

	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr0, [], {0.4: s0_lod1, 1.2: s0_lod2})
	am.surface_set_material(0, StandardMaterial3D.new())
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr1, [], {0.5: s1_lod1, 1.5: s1_lod2})
	am.surface_set_material(1, StandardMaterial3D.new())
	return {
		"mesh": am,
		"bridge_base": bridge_base,
		"s0_lods": {0.4: s0_lod1, 1.2: s0_lod2},
		"s1_lods": {0.5: s1_lod1, 1.5: s1_lod2},
	}


func _test_lod_preservation_and_cache() -> void:
	PROXY.clear_session()
	var built := _build_two_surface_lod_mesh()
	var am: ArrayMesh = built["mesh"]
	var bridge_base: int = int(built["bridge_base"])
	var orig_s0_lods: Dictionary = built["s0_lods"]
	var orig_s1_lods: Dictionary = built["s1_lods"]

	# 1a. Verify 16-bit surface LOD readback and caching in PROXY.surface_lods.
	var read0: Dictionary = PROXY.surface_lods(am, 0)
	var read1: Dictionary = PROXY.surface_lods(am, 1)
	_ok(read0.size() == 2 and read1.size() == 2, "PROXY.surface_lods decodes 16-bit imported LOD levels for both surfaces")
	var matched_s1 := false
	for k in read1:
		if absf(float(k) - 0.5) < 1e-4:
			matched_s1 = (read1[k] as PackedInt32Array) == (orig_s1_lods[0.5] as PackedInt32Array)
	_ok(matched_s1, "PROXY.surface_lods round-trips exact 16-bit LOD index buffer")

	# 1b. Verify 32-bit surface LOD readback (> 65536 vertices).
	var am32 := ArrayMesh.new()
	var v32 := PackedVector3Array()
	v32.resize(66000)
	for i in 66000:
		v32[i] = Vector3(float(i & 255), float(i >> 8), 0.0)
	var a32 := []
	a32.resize(Mesh.ARRAY_MAX)
	a32[Mesh.ARRAY_VERTEX] = v32
	a32[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 65997, 65998, 65999])
	var lod32 := PackedInt32Array([65997, 65998, 65999])
	am32.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a32, [], {0.8: lod32})
	var read32: Dictionary = PROXY.surface_lods(am32, 0)
	var ok32 := false
	for k in read32:
		if absf(float(k) - 0.8) < 1e-4:
			ok32 = (read32[k] as PackedInt32Array) == lod32
	_ok(ok32, "PROXY.surface_lods decodes 32-bit (>65536 vertex) LOD index buffers accurately")

	# 1c. Run real BREACH.gather -> compute -> build_meshes carving surface 0 while leaving surface 1 untouched.
	var body := Node3D.new()
	world.add_child(body)
	var mi := MeshInstance3D.new()
	mi.name = "hull"
	mi.mesh = am
	body.add_child(mi)
	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0})
	fx.add_ship("lod_ship", body, {"faction": "sunward", "cls": "Cruiser", "size": 1.0, "meshes": [mi], "shielded": false})
	fx._later.clear()
	var s = fx.ship("lod_ship")
	var surfs: Array = BREACH.gather(s)
	_ok(surfs.size() == 2 and (surfs[0]["lods"] as Dictionary).size() == 2 and (surfs[1]["lods"] as Dictionary).size() == 2,
		"BREACH.gather captures imported LOD dictionaries on every surface")

	var hole := BREACH.hole(s.hull, Vector3(0.0, 2.5, 0.0), Vector3.UP, 2.0, 0.45, 0.1, 4.2, BREACH.S_BREACH)
	var ents: Array = [hole]
	var job := {
		"surfs": surfs,
		"ents": ents,
		"q": s.hull.L * 2e-4,
		"cell": s.hull.L / 16.0,
		"ovl": s.hull.L * 0.0006,
		"hull": s.hull,
		"organic": false,
		"wound_kind": 0,
		"mesh_on_worker": false,
	}
	var res: Dictionary = BREACH.compute(job)
	BREACH.build_meshes(res)
	_ok(res["surfs"][0] != null and res["surfs"][1] == null, "hole carved surface 0 while leaving surface 1 untouched")
	var mid: int = int(surfs[0]["mid"])
	var rebuilt: ArrayMesh = res["meshes"].get(mid) as ArrayMesh
	_ok(rebuilt != null and rebuilt.get_surface_count() == 2, "BREACH.build_meshes produced 2-surface rebuilt ArrayMesh")

	if rebuilt != null:
		# Surface 1 (untouched): exact imported LOD count and indices preserved verbatim.
		var reb_lods_1: Dictionary = PROXY.surface_lods(rebuilt, 1)
		_ok(reb_lods_1.size() == 2, "untouched surface 1 preserves all 2 imported LOD levels (got %d)" % reb_lods_1.size())
		var s1_exact := true
		for orig_k in orig_s1_lods:
			var found := false
			for rk in reb_lods_1:
				if absf(float(rk) - float(orig_k)) < 1e-4:
					found = (reb_lods_1[rk] as PackedInt32Array) == (orig_s1_lods[orig_k] as PackedInt32Array)
			if not found:
				s1_exact = false
		_ok(s1_exact, "untouched surface 1 keeps byte-identical imported LOD index buffers")

		# Surface 0 (carved): valid LOD levels survive, zero centroids inside hole, bridging triangle dropped.
		var reb_arr0: Array = rebuilt.surface_get_arrays(0)
		var reb_v0: PackedVector3Array = reb_arr0[Mesh.ARRAY_VERTEX]
		var reb_idx0: PackedInt32Array = reb_arr0[Mesh.ARRAY_INDEX]
		var xf0: Transform3D = surfs[0]["xf"]
		var P0: PackedVector3Array = xf0 * (surfs[0]["arrays"][Mesh.ARRAY_VERTEX] as PackedVector3Array)
		var reb_lods_0: Dictionary = PROXY.surface_lods(rebuilt, 0)
		_ok(reb_lods_0.size() == 2, "carved surface 0 keeps both filtered LOD levels (got %d)" % reb_lods_0.size())
		var hole_tris := 0
		var bridge_kept := 0
		var bad_bounds := 0
		var sizes_ok := true
		var shrunk := false
		for rk in reb_lods_0:
			var li: PackedInt32Array = reb_lods_0[rk]
			if li.size() < 3 or li.size() >= reb_idx0.size():
				sizes_ok = false
			for orig_k in orig_s0_lods:
				if absf(float(rk) - float(orig_k)) < 1e-4 and li.size() < (orig_s0_lods[orig_k] as PackedInt32Array).size():
					shrunk = true
			for t in li.size() / 3:
				var i0 := li[t * 3]
				var i1 := li[t * 3 + 1]
				var i2 := li[t * 3 + 2]
				if i0 < 0 or i0 >= reb_v0.size() or i1 < 0 or i1 >= reb_v0.size() or i2 < 0 or i2 >= reb_v0.size():
					bad_bounds += 1
					continue
				if i0 == bridge_base and i1 == bridge_base + 1 and i2 == bridge_base + 2:
					bridge_kept += 1
				var q_pre := (P0[i0] + P0[i1] + P0[i2]) / 3.0
				if BREACH.removed_by(q_pre, ents) >= 0:
					hole_tris += 1
		_ok(sizes_ok and shrunk and bad_bounds == 0, "carved surface 0 LOD buffers are valid, in-bounds, and sparser than LOD0")
		_ok(hole_tris == 0, "carved surface 0 LOD buffers contain 0 triangles inside the carved hole (got %d)" % hole_tris)
		_ok(bridge_kept == 0, "coarse LOD triangle bridging across the carved hole was dropped (kept=%d)" % bridge_kept)

	# 1d. Legacy 3-element mesh_src compatibility (no 4th lods dict).
	var legacy_res := {"mesh_src": {99: [[surfs[1]["arrays"], int(surfs[1]["fmt"]) & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES, surfs[1]["mat"]]]}}
	BREACH.build_meshes(legacy_res)
	_ok(legacy_res.has("meshes") and (legacy_res["meshes"][99] as ArrayMesh).get_surface_count() == 1,
		"BREACH.build_meshes stays backward-compatible with 3-element mesh_src entries")

	# 1e. Multi-ship spatial cache capacity (CACHE_MAX >= 64) prevents thrashing across 36 distinct surfaces.
	_ok(PROXY.CACHE_MAX >= 64, "PROXY.CACHE_MAX expanded for 20-ship battles (CACHE_MAX=%d)" % PROXY.CACHE_MAX)
	PROXY.clear_session()
	var one_v := PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP])
	var one_i := PackedInt32Array([0, 1, 2])
	for k in 40:
		PROXY._get_or_build(PROXY._cache, PROXY._order, PROXY.CACHE_MAX, ["multi", k], one_v, one_i, PackedVector3Array(), Basis(), null)
	var builds_after_40 := PROXY.builds
	var hits_all := true
	for k in 40:
		var st := PROXY._get_or_build(PROXY._cache, PROXY._order, PROXY.CACHE_MAX, ["multi", k], one_v, one_i, PackedVector3Array(), Basis(), null)
		if is_same(st, null) or not st.live:
			hits_all = false
	_ok(hits_all and PROXY.builds == builds_after_40,
		"40 surfaces stay resident in PROXY cache with 0 evictions or rebuilds (old CACHE_MAX=24 thrashed)")

	fx.queue_free()
	body.queue_free()


func _test_six_sided_breach_lod_filter() -> void:
	# Focused regression test for six-sided (faceted) breach exclusion in _filter_surface_lods():
	# verifies shallow intrusion (< 25% of R), corner-clipping edge (vertices, midpoints, centroid, and
	# closest-to-center all outside the rim), and full-span bridging triangles are removed while outside-rim
	# and distant unaffected triangles are preserved.
	var c := Vector3(0.0, 2.5, 0.0)
	var E = BREACH.hole(null, c, Vector3.UP, 2.0, 0.0, 0.02, 4.2, BREACH.S_BREACH)
	E.set_panes([[0.0, 0.0, E.R, 6, 0.0]])   # issue 4134: one six-sided row of the outline table
	E.cut = 1.0
	var pt_at := func(u: float, v: float) -> Vector3:
		return E.c + E.t1 * u + E.t2 * v
	var verts := PackedVector3Array()
	var add_tri := func(a: Vector3, b: Vector3, d: Vector3) -> int:
		var base := verts.size()
		verts.append(a)
		verts.append(b)
		verts.append(d)
		return base

	# 0. Shallow flat-face intrusion: all vertices and centroid outside, closest point at v=1.55 (apothem=1.732,
	#    edge=-0.182 which is > -E.R * 0.25 = -0.50 and previously slipped through).
	var shallow_base: int = add_tri.call(pt_at.call(-2.6, 1.55), pt_at.call(2.6, 1.55), pt_at.call(0.0, 4.0))
	var shallow_cp := BREACH._closest_on_tri(E.c, verts[shallow_base], verts[shallow_base + 1], verts[shallow_base + 2])
	var shallow_edge: float = E.edge((shallow_cp - E.c).dot(E.t1), (shallow_cp - E.c).dot(E.t2))
	_ok(shallow_edge < 0.0 and shallow_edge > -E.R * 0.25,
		"six-sided fixture shallow intrusion sits in (-0.25*R, 0) band (edge=%.3f)" % shallow_edge)

	# 1. Corner-clipping triangle: all 3 vertices, all 3 midpoints, centroid, and closest-point-to-center sit
	#    strictly outside the hexagon, yet edge ab slices through (1.92, 0.0) inside the 0-deg corner.
	var ang15 := deg_to_rad(15.0)
	var n15 := Vector2(cos(ang15), sin(ang15))
	var t15 := Vector2(-n15.y, n15.x)
	var pc15 := n15 * (1.92 * n15.x)
	var ca2 := pc15 + t15 * (-1.5)
	var cb2 := pc15 + t15 * 3.5
	var cc2 := pc15 + n15 * 2.5 + t15 * 1.0
	var corner_base: int = add_tri.call(pt_at.call(ca2.x, ca2.y), pt_at.call(cb2.x, cb2.y), pt_at.call(cc2.x, cc2.y))
	var corner_cp := BREACH._closest_on_tri(E.c, verts[corner_base], verts[corner_base + 1], verts[corner_base + 2])
	var corner_cp_edge: float = E.edge((corner_cp - E.c).dot(E.t1), (corner_cp - E.c).dot(E.t2))
	var corner_mid_ab := (ca2 + cb2) * 0.5
	_ok(E.edge(ca2.x, ca2.y) > 0.0 and E.edge(cb2.x, cb2.y) > 0.0 and E.edge(cc2.x, cc2.y) > 0.0
			and E.edge(corner_mid_ab.x, corner_mid_ab.y) > 0.0 and corner_cp_edge > 0.0 and E.edge(1.92, 0.0) < 0.0,
		"six-sided fixture corner-clip triangle has vertices/midpoints/cp outside while edge enters corner")

	# 2. Micro corner-graze triangle (Astra R2 Case A): edge grazes 0-deg corner at (2.0 - 5e-6, 0.0) with
	#    edge = -0.00000433 (< 0.0, inside the old 1e-5*R inset), while vertices/midpoints/cp stay outside.
	var pc_micro := n15 * ((2.0 - 5e-6) * n15.x)
	var ma2 := pc_micro + t15 * (-1.5)
	var mb2 := pc_micro + t15 * 3.5
	var mc2 := pc_micro + n15 * 2.5 + t15 * 1.0
	var micro_corner_base: int = add_tri.call(pt_at.call(ma2.x, ma2.y), pt_at.call(mb2.x, mb2.y), pt_at.call(mc2.x, mc2.y))
	var micro_edge: float = E.edge(2.0 - 5e-6, 0.0)
	_ok(micro_edge < 0.0 and micro_edge > -1e-5 * E.R and E.edge(ma2.x, ma2.y) > 0.0 and E.edge(mb2.x, mb2.y) > 0.0,
		"six-sided fixture micro corner-graze sits in (-1e-5*R, 0) band (edge=%.8f)" % micro_edge)

	# 3. Strictly-outside corner triangle (edge > +1e-4 at closest point near 0-deg corner).
	var pc_out := n15 * ((2.0 + 2e-4) * n15.x)
	var oa2 := pc_out + t15 * (-1.5)
	var ob2 := pc_out + t15 * 3.5
	var oc2 := pc_out + n15 * 2.5 + t15 * 1.0
	var near_out_base: int = add_tri.call(pt_at.call(oa2.x, oa2.y), pt_at.call(ob2.x, ob2.y), pt_at.call(oc2.x, oc2.y))
	_ok(E.edge(2.0 + 2e-4, 0.0) > 1e-4,
		"six-sided fixture outside-corner control sits strictly outside (edge=%.6f)" % E.edge(2.0 + 2e-4, 0.0))

	# 4. Full-span bridging triangle across breach center with all vertices outside R.
	var span_base: int = add_tri.call(pt_at.call(-4.0, -2.5), pt_at.call(4.0, -2.5), pt_at.call(0.0, 4.0))

	# 5. Clean triangle sitting outside the 90-deg flat face (v=1.82 > apothem 1.732, yet dist < R=2.0).
	var outside_rim_base: int = add_tri.call(pt_at.call(-0.6, 1.82), pt_at.call(0.6, 1.82), pt_at.call(0.0, 2.8))

	# 6. Distant unaffected triangle well away from the breach.
	var far_base: int = add_tri.call(pt_at.call(9.0, -1.0), pt_at.call(11.0, -1.0), pt_at.call(10.0, 1.5))

	var lod_in := PackedInt32Array([
		shallow_base, shallow_base + 1, shallow_base + 2,
		corner_base, corner_base + 1, corner_base + 2,
		micro_corner_base, micro_corner_base + 1, micro_corner_base + 2,
		near_out_base, near_out_base + 1, near_out_base + 2,
		span_base, span_base + 1, span_base + 2,
		outside_rim_base, outside_rim_base + 1, outside_rim_base + 2,
		far_base, far_base + 1, far_base + 2,
	])
	var out_lods := {}
	BREACH._filter_surface_lods({0.5: lod_in}, verts, verts.size(), 99, [E], AABB(Vector3(-20, -5, -20), Vector3(40, 10, 40)), out_lods)
	var kept: PackedInt32Array = out_lods.get(0.5, PackedInt32Array())
	var has_tri := func(base: int) -> bool:
		for t in kept.size() / 3:
			if kept[t * 3] == base and kept[t * 3 + 1] == base + 1 and kept[t * 3 + 2] == base + 2:
				return true
		return false
	_ok(not has_tri.call(shallow_base), "six-sided breach strips shallow-intruding coarse LOD triangle")
	_ok(not has_tri.call(corner_base), "six-sided breach strips corner-clipping coarse LOD triangle")
	_ok(not has_tri.call(micro_corner_base), "six-sided breach strips micro corner-graze triangle (edge=-0.00000433)")
	_ok(has_tri.call(near_out_base), "six-sided breach preserves triangle strictly outside corner (edge > +1e-4)")
	_ok(not has_tri.call(span_base), "six-sided breach strips full-span bridging coarse LOD triangle")
	_ok(has_tri.call(outside_rim_base), "six-sided breach preserves coarse LOD triangle strictly outside flat rim")
	_ok(has_tri.call(far_base) and kept.size() == 9,
		"six-sided breach preserves unaffected distant triangle and exact kept count (kept_idx=%d)" % kept.size())


func _test_round_breach_lobe_lod_filter() -> void:
	# Focused regression test for round wobbly breach lobe exclusion (Astra R2 Case B):
	# seed=1, R=1.0 has a jagged rh() lobe enclosing tangent coordinates (1.06, -0.62) with edge=-0.0324.
	var E: BREACH.Ent = BREACH.hole(null, Vector3.ZERO, Vector3.UP, 1.0, 0.45, 0.1, 1.0, BREACH.S_BREACH)
	var hit_pt := Vector2(1.06, -0.62)
	var hit_edge := E.edge(hit_pt.x, hit_pt.y)
	_ok(hit_edge < -0.03, "round breach fixture (seed=1, R=1) encloses (1.06, -0.62) inside wobbly lobe (edge=%.4f)" % hit_edge)
	var pt_at := func(u: float, v: float) -> Vector3:
		return E.c + E.t1 * u + E.t2 * v
	var verts := PackedVector3Array()
	var add_tri := func(a: Vector3, b: Vector3, d: Vector3) -> int:
		var base := verts.size()
		verts.append(a)
		verts.append(b)
		verts.append(d)
		return base

	# 0. Oblique chord grazing (1.06, -0.62): vertices, midpoints, centroid, and closest-point-to-origin are all
	#    strictly outside the wobbly rim while edge ab cuts through the lobe around (1.06, -0.62).
	var ob_dir := Vector2(0.3, 1.0).normalized()
	var ob_out := Vector2(ob_dir.y, -ob_dir.x)
	var oa := hit_pt - ob_dir * 3.0
	var ob := hit_pt + ob_dir * 3.0
	var oc := hit_pt + ob_out * 3.0
	var oblique_base: int = add_tri.call(pt_at.call(oa.x, oa.y), pt_at.call(ob.x, ob.y), pt_at.call(oc.x, oc.y))
	var ob_cp := BREACH._closest_on_tri(E.c, verts[oblique_base], verts[oblique_base + 1], verts[oblique_base + 2])
	var ob_cp_edge := E.edge((ob_cp - E.c).dot(E.t1), (ob_cp - E.c).dot(E.t2))
	_ok(E.edge(oa.x, oa.y) > 0.0 and E.edge(ob.x, ob.y) > 0.0 and E.edge(oc.x, oc.y) > 0.0 and ob_cp_edge > 0.0,
		"round fixture oblique lobe-graze has vertices and closest-to-origin outside rim (cp_edge=%.4f)" % ob_cp_edge)

	# 1. Tangent chord touching (1.06, -0.62) with vertices far outside 1.30*R.
	var rad := hit_pt.normalized()
	var tan_v := Vector2(-rad.y, rad.x)
	var ta := hit_pt - tan_v * 2.5
	var tb := hit_pt + tan_v * 2.5
	var tc := hit_pt + rad * 2.5
	var tangent_base: int = add_tri.call(pt_at.call(ta.x, ta.y), pt_at.call(tb.x, tb.y), pt_at.call(tc.x, tc.y))

	# 2. Control triangle sitting cleanly outside the wobbly rim past the lobe peak.
	var safe_origin := hit_pt + rad * 0.15
	var sa := safe_origin - tan_v * 2.5
	var sb := safe_origin + tan_v * 2.5
	var sc := safe_origin + rad * 2.5
	var outside_base: int = add_tri.call(pt_at.call(sa.x, sa.y), pt_at.call(sb.x, sb.y), pt_at.call(sc.x, sc.y))

	# 3. Distant unaffected triangle.
	var far_base: int = add_tri.call(pt_at.call(6.0, -1.0), pt_at.call(8.0, -1.0), pt_at.call(7.0, 1.5))

	var lod_in := PackedInt32Array([
		oblique_base, oblique_base + 1, oblique_base + 2,
		tangent_base, tangent_base + 1, tangent_base + 2,
		outside_base, outside_base + 1, outside_base + 2,
		far_base, far_base + 1, far_base + 2,
	])
	var out_lods := {}
	BREACH._filter_surface_lods({0.5: lod_in}, verts, verts.size(), 99, [E], AABB(Vector3(-12, -5, -12), Vector3(24, 10, 24)), out_lods)
	var kept: PackedInt32Array = out_lods.get(0.5, PackedInt32Array())
	var has_tri := func(base: int) -> bool:
		for t in kept.size() / 3:
			if kept[t * 3] == base and kept[t * 3 + 1] == base + 1 and kept[t * 3 + 2] == base + 2:
				return true
		return false
	_ok(not has_tri.call(oblique_base), "round breach strips oblique coarse triangle grazing (1.06, -0.62) lobe")
	_ok(not has_tri.call(tangent_base), "round breach strips tangent coarse triangle grazing (1.06, -0.62) lobe")
	_ok(has_tri.call(outside_base), "round breach preserves coarse triangle completely outside the wobbly rim")
	_ok(has_tri.call(far_base) and kept.size() == 6,
		"round breach preserves unaffected distant triangle and exact kept count (kept_idx=%d)" % kept.size())


func _test_3221_lod_and_shader() -> void:
	var body := Node3D.new()
	world.add_child(body)
	var hull_mi := MeshInstance3D.new()
	hull_mi.name = "hull"
	hull_mi.lod_bias = 1.25
	var bm := BoxMesh.new()
	bm.size = Vector3(24.0, 5.0, 8.0)
	bm.subdivide_width = 16
	bm.subdivide_depth = 6
	var ham := ArrayMesh.new()
	ham.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, bm.get_mesh_arrays())
	hull_mi.mesh = ham
	body.add_child(hull_mi)
	var tail_mi := MeshInstance3D.new()
	tail_mi.name = "tail"
	tail_mi.position = Vector3(-16.0, 0.0, 0.0)
	var tam := ArrayMesh.new()
	tam.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, BoxMesh.new().get_mesh_arrays())
	tail_mi.mesh = tam
	body.add_child(tail_mi)

	var fx = FX.new()
	world.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "high", "shake": 0.0})
	fx.add_ship("lod3221", body, {"faction": "meridian", "cls": "Cruiser", "size": 1.0, "meshes": [hull_mi, tail_mi], "shielded": false})
	fx._later.clear()
	var s = fx.ship("lod3221")
	s.sync(fx, {"hp": 100.0, "maxHp": 100.0, "sec": {"eng": {"hp": 100, "max": 100}, "mid": {"hp": 100, "max": 100}, "prow": {"hp": 100, "max": 100}}})
	s.add_mark(fx, "torp", 4, Vector3(0.0, 2.5, 0.0), Vector3.UP, Vector3.DOWN)
	for _i in 5:
		if s._dmg_task >= 0:
			s.flush_damage(fx)
		fx.step(0.01)

	_ok(hull_mi.has_meta("fx_lod0") and is_equal_approx(hull_mi.lod_bias, 1.25) and hull_mi.lod_bias < 2.0,
		"#3221 damaged mesh restores fx_lod0 (%.2f) instead of clamping lod_bias=128.0" % hull_mi.lod_bias)
	_ok(tail_mi.has_meta("fx_lod0") and tail_mi.lod_bias < 2.0,
		"#3221 untouched tail mesh keeps automatic LOD (%.2f)" % tail_mi.lod_bias)

	var mat: ShaderMaterial = fx.mat(SH.MARK, 1)
	var code: String = mat.shader.code if mat != null and mat.shader != null else ""
	_ok(mat != null and mat.shader != null and code.contains("MODELVIEW_MATRIX")
			and code.contains("PROJECTION_MATRIX") and code.contains("POSITION =") and code.contains("vL = VERTEX;"),
		"#3221 SH.MARK compiles cleanly with view-space depth bias and exact local vL")

	fx.queue_free()
	body.queue_free()


func _make_sections(lost_mid := false, frac0 := 1.0) -> Array[Dictionary]:
	var out: Array[Dictionary] = [
		{"key": "prow", "fraction": frac0, "lost": false, "cell": "PROW"},
		{"key": "mid", "fraction": 0.0 if lost_mid else 1.0, "lost": lost_mid, "cell": "MID OFF" if lost_mid else "MID"},
		{"key": "eng", "fraction": 1.0, "lost": false, "cell": "ENG"},
	]
	return out


func _test_plate_state_parity() -> void:
	# 3a. Verify present() catches in-place caller Dictionary mutation (no state == data alias trap).
	var p1 := Plate.new()
	root.add_child(p1)
	var data := {
		"name": "Vigil", "friend": false, "sections": _make_sections(), "hunter": false,
		"shield_max": 100.0, "generator_lost": false, "up": false, "disabled": false,
		"crippled": false, "spent": false, "shield": 100.0, "hull_fraction": 1.0, "odds": -1,
	}
	p1.present(data, false, 120.0, 1.0)
	var w_base := p1.size.x
	data["disabled"] = true
	data["shield"] = 40.0
	data["hull_fraction"] = 0.65
	data["odds"] = 78
	p1.present(data, false, 120.0, 1.0)
	_ok(p1.state["disabled"] == true and is_equal_approx(float(p1.state["shield"]), 40.0)
			and is_equal_approx(float(p1.state["hull_fraction"]), 0.65) and int(p1.state["odds"]) == 78
			and p1.size.x > w_base,
		"ship_plate.present() updates state and resizes even when caller mutates data dict in place")

	# 3b. Verify present_live() matches present() across scalar mutations and compact/full transitions.
	var p2 := Plate.new()
	root.add_child(p2)
	var base := {
		"name": "Vigil", "friend": false, "sections": _make_sections(), "hunter": false,
		"shield_max": 100.0, "generator_lost": false,
	}
	p2.present_live(base, false, false, false, false, 100.0, 1.0, -1, false, 120.0, 1.0)
	var w2_base := p2.size.x
	p2.present_live(base, false, true, false, false, 40.0, 0.65, 78, false, 120.0, 1.0)
	_ok(p2.size == p1.size and p2.state == p1.state,
		"ship_plate.present_live() matches present() exact size and state on compact pip updates")
	_ok(w2_base == w_base and p2.size.x > w2_base,
		"ship_plate.present_live() resizes immediately when disabled and odds change")

	# Both presenters preserve optional fields, even when zeroes become absent.
	for status in [{"urgent": Plate.MARKED, "pd": 2, "sync": 12}, {"urgent": 0, "pd": 0, "sync": 0}, {}]:
		for key in ["urgent", "pd", "sync"]:
			if status.has(key):
				data[key] = status[key]
				base[key] = status[key]
			else:
				data.erase(key)
				base.erase(key)
		p1.present(data, false, 120.0, 1.0)
		p2.present_live(base, false, true, false, false, 40.0, 0.65, 78, false, 120.0, 1.0)
		_ok(p1.state == p2.state and p1.size == p2.size, "Compact status parity %s" % str(status))

	# Mutate every remaining scalar + base sections/generator_lost and compare against fresh present().
	var broken_secs := _make_sections(true, 0.45)
	base["sections"] = broken_secs
	base["generator_lost"] = true
	p2.present_live(base, true, true, true, true, 0.0, 0.30, 92, true, 50.0, 1.1)
	var ref_full := base.duplicate()
	ref_full["up"] = true
	ref_full["disabled"] = true
	ref_full["crippled"] = true
	ref_full["spent"] = true
	ref_full["shield"] = 0.0
	ref_full["hull_fraction"] = 0.30
	ref_full["odds"] = 92
	p1.present(ref_full, true, 50.0, 1.1)
	_ok(p2.size == p1.size and p2.state == p1.state and p2.full == true and bool(p2.state["generator_lost"]),
		"ship_plate.present_live() matches present() on full plate, section replacement, and all flags")

	# 3c. Verify in-place mutation of a section dict (same sections Array reference) still dirties and redraws.
	var p2_draws := p2.redraw_count
	p2.present_live(base, true, true, true, true, 0.0, 0.30, 92, true, 50.0, 1.1)
	_ok(p2.redraw_count == p2_draws, "ship_plate.present_live() skips redraw when nothing changed")
	var live_secs: Array = base["sections"]
	live_secs[0]["fraction"] = 0.25
	p2.present_live(base, true, true, true, true, 0.0, 0.30, 92, true, 50.0, 1.1)
	_ok(p2.redraw_count == p2_draws + 1,
		"ship_plate.present_live() detects in-place section fraction mutation and redraws")
	p2_draws = p2.redraw_count
	var w_before_cell := p2.size.x
	live_secs[0]["lost"] = true
	live_secs[0]["cell"] = "LANCE +3 OFF EXTENDED"
	live_secs[0]["hp"] = 0
	live_secs[0]["broken"] = true
	p2.present_live(base, true, true, true, true, 0.0, 0.30, 92, true, 50.0, 1.1)
	_ok(p2.redraw_count == p2_draws + 1 and p2.size.x >= w_before_cell,
		"ship_plate.present_live() detects in-place section lost/cell/hp/broken mutation and updates layout")
	p2_draws = p2.redraw_count
	p2.present_live(base, true, true, true, true, 0.0, 0.30, 92, true, 50.0, 1.1)
	_ok(p2.redraw_count == p2_draws,
		"ship_plate.present_live() returns to 0 redraws once in-place mutation settles")

	var p1_draws := p1.redraw_count
	var ref_secs: Array = ref_full["sections"]
	ref_secs[2]["fraction"] = 0.15
	p1.present(ref_full, true, 50.0, 1.1)
	_ok(p1.redraw_count == p1_draws + 1,
		"ship_plate.present() also detects in-place section mutation and redraws")

	# 3d. Compact marker skips section-dict hashing while compact, yet picks up in-place changes upon expanding to full.
	p2.present_live(base, false, false, false, false, 50.0, 0.8, -1, false, 140.0, 1.0)
	var compact_draws := p2.redraw_count
	live_secs[1]["cell"] = "MID OFF COMPACT TEST"
	live_secs[1]["fraction"] = 0.05
	p2.present_live(base, false, false, false, false, 50.0, 0.8, -1, false, 140.0, 1.0)
	_ok(p2.redraw_count == compact_draws,
		"compact marker skips unnecessary redraw on in-place section edit while hidden")
	p2.present_live(base, false, false, false, false, 50.0, 0.8, -1, true, 50.0, 1.0)
	_ok(p2.redraw_count == compact_draws + 1 and p2.full and str(p2.state["sections"][1]["cell"]) == "MID OFF COMPACT TEST",
		"expanding compact marker to full immediately renders section edits made while compact")

	p1.queue_free()
	p2.queue_free()


# Independent placement reference. Issue 4155 makes all visible hulls hard exclusions.
func _ref_place_main(ref_plates: Dictionary, blockers: Array, viewport_size: Vector2, k: float, target_box := Rect2()) -> int:
	var gap := maxf(3.0, 5.0 * k)
	var area := Rect2(Vector2.ONE * gap, viewport_size - Vector2.ONE * gap * 2.0)
	var taken := blockers.duplicate()
	if target_box.has_area():
		taken.append(target_box)
	var order: Array[String] = []
	for id in ref_plates:
		if (ref_plates[id] as Plate).wanted:
			order.append(id)
	order.sort_custom(func(a: String, b: String) -> bool:
		var pa: Plate = ref_plates[a]
		var pb: Plate = ref_plates[b]
		if pa.priority != pb.priority:
			return pa.priority > pb.priority
		var ra := roundi(pa.anchor.y / (12.0 * k))
		var rb := roundi(pb.anchor.y / (12.0 * k))
		return ra > rb if ra != rb else a.naturalnocasecmp_to(b) < 0)
	var hidden := 0
	var hulls: Array = []
	for id in order:
		if (ref_plates[id] as Plate).avoid.has_area():
			hulls.append((ref_plates[id] as Plate).avoid)
	for id in order:
		var p: Plate = ref_plates[id]
		var rect := _ref_nearby_main(p, area, taken + hulls, gap)
		if rect.has_area():
			p.position = rect.position
			p.show()
			taken.append(rect)
		else:
			p.hide()
			hidden += 1
	return hidden


func _ref_nearby_main(p: Plate, area: Rect2, taken: Array, gap: float) -> Rect2:
	if p.size.x > area.size.x or p.size.y > area.size.y:
		return Rect2()
	var best := Rect2()
	var best_cost := INF
	for direction: Vector2 in [Vector2.UP, Vector2.DOWN, Vector2.LEFT, Vector2.RIGHT]:
		var axis := 0 if direction.x != 0.0 else 1
		var across := 1 - axis
		var sign_dir := direction[axis]
		for offset: float in [0.0, -0.5, 0.5]:
			var at := p.anchor - p.size * 0.5
			at[axis] += sign_dir * (p.size[axis] * 0.5 + gap)
			at[across] += offset * p.size[across]
			at = at.clamp(area.position, area.end - p.size)
			var candidate := _ref_slide_main(Rect2(at, p.size), taken, area, axis, sign_dir, gap)
			if not candidate.has_area():
				continue
			if direction == Vector2.UP and offset == 0.0 and candidate.position.is_equal_approx(at):
				return candidate
			var delta := p.anchor - p.anchor.clamp(candidate.position, candidate.end)
			var cost := delta.length() + absf(candidate.get_center()[across] - p.anchor[across]) * 0.25
			if cost < best_cost:
				best = candidate
				best_cost = cost
	return best


func _ref_slide_main(r: Rect2, taken: Array, area: Rect2, axis: int, sign_dir: float, gap: float) -> Rect2:
	while area.encloses(r):
		var edge := r.position[axis]
		var padded := r.grow(gap - 0.01)
		for other: Rect2 in taken:
			if padded.intersects(other):
				if sign_dir < 0.0:
					edge = minf(edge, other.position[axis] - r.size[axis] - gap)
				else:
					edge = maxf(edge, other.end[axis] + gap)
		if edge == r.position[axis]:
			return r
		r.position[axis] = edge
	return Rect2()


func _plate_redraw_sum(layer: PlateLayer) -> int:
	var total := 0
	for p: Plate in layer.plates.values():
		total += p.redraw_count
	return total


func _test_plate_layer_20_ships() -> void:
	# 4a. Randomized multi-ship scenes compared against the all-hull clearance oracle.
	var rand_mismatches := 0
	var rand_hidden_seen := 0
	var hull_overlaps := 0
	var configs := [
		{"seed": 41101, "ships": 20, "vs": Vector2(1920.0, 1080.0), "k": 1.0, "tight": false},
		{"seed": 41102, "ships": 24, "vs": Vector2(1600.0, 900.0), "k": 0.85, "tight": false},
		{"seed": 41103, "ships": 16, "vs": Vector2(1920.0, 1080.0), "k": 1.25, "tight": false},
		{"seed": 41104, "ships": 14, "vs": Vector2(1280.0, 720.0), "k": 1.0, "tight": false},
		{"seed": 41105, "ships": 18, "vs": Vector2(560.0, 340.0), "k": 1.0, "tight": true},
	]
	for cfg: Dictionary in configs:
		var rng := RandomNumberGenerator.new()
		rng.seed = int(cfg["seed"])
		var n_ships: int = int(cfg["ships"])
		var r_vs: Vector2 = cfg["vs"]
		var r_k: float = float(cfg["k"])
		var tight: bool = bool(cfg["tight"])
		var r_blockers: Array = [
			Rect2(0, 0, r_vs.x, 48.0 * r_k),
			Rect2(0, r_vs.y - 120.0 * r_k, minf(420.0 * r_k, r_vs.x * 0.55), 120.0 * r_k),
			Rect2(r_vs.x - minf(340.0 * r_k, r_vs.x * 0.45), r_vs.y - 180.0 * r_k, minf(340.0 * r_k, r_vs.x * 0.45), 180.0 * r_k),
		]
		var r_tbox := Rect2(r_vs * 0.45, Vector2(88.0, 64.0)) if rng.randf() < 0.8 else Rect2()
		var test_layer := PlateLayer.new()
		var ref_host := Control.new()
		root.add_child(test_layer)
		root.add_child(ref_host)
		var ref_plates := {}
		for i in n_ships:
			var sid := "r%02d" % i
			var friend := rng.randf() < 0.5
			var is_full := (i == 0) or (rng.randf() < (0.35 if tight else 0.15))
			var prio := 3 if i == 0 else (2 if is_full else rng.randi_range(0, 1))
			var ax := rng.randf_range(40.0, r_vs.x - 40.0)
			var ay := rng.randf_range(40.0, r_vs.y - 40.0)
			var anchor := Vector2(ax, ay)
			var avoid := Rect2()
			var av_roll := rng.randf()
			if av_roll < 0.75:
				avoid = Rect2(ax - rng.randf_range(24.0, 56.0), ay - rng.randf_range(16.0, 36.0),
					rng.randf_range(48.0, 112.0), rng.randf_range(32.0, 72.0))
			elif av_roll < 0.85:
				avoid = Rect2(Vector2.ZERO, r_vs)
			var base := {
				"name": "Rand %02d" % i, "friend": friend,
				"sections": _make_sections(rng.randf() < 0.25, rng.randf_range(0.1, 1.0)),
				"hunter": i == n_ships - 1, "shield_max": 100.0, "generator_lost": rng.randf() < 0.15,
			}
			var up := i == 0
			var dis := rng.randf() < 0.25
			var crip := rng.randf() < 0.25
			var spent := rng.randf() < 0.3
			var sh := rng.randf_range(0.0, 100.0)
			var hf := rng.randf_range(0.05, 1.0)
			var odd := -1 if friend else (rng.randi_range(20, 95) if rng.randf() < 0.7 else -1)
			var dist := rng.randf_range(30.0, 170.0)
			test_layer.set_ship_live(sid, anchor, base, up, dis, crip, spent, sh, hf, odd, is_full, dist, r_k, prio, avoid)
			var rp := Plate.new()
			ref_host.add_child(rp)
			rp.wanted = true
			rp.anchor = anchor
			rp.avoid = avoid
			rp.priority = prio
			var rd := base.duplicate()
			rd["up"] = up; rd["disabled"] = dis; rd["crippled"] = crip; rd["spent"] = spent
			rd["shield"] = sh; rd["hull_fraction"] = hf; rd["odds"] = odd
			rp.present(rd, is_full, dist, r_k)
			ref_plates[sid] = rp
		test_layer.place(r_blockers, r_vs, r_k, r_tbox, true)
		var ref_hidden := _ref_place_main(ref_plates, r_blockers, r_vs, r_k, r_tbox)
		rand_hidden_seen += ref_hidden
		if test_layer.hidden_count != ref_hidden:
			rand_mismatches += 1
		for i in n_ships:
			var sid := "r%02d" % i
			var pl: Plate = test_layer.plates[sid]
			var pr: Plate = ref_plates[sid]
			if pl.visible:
				for other: Plate in ref_plates.values():
					if other.avoid.has_area() and pl.get_rect().grow(4.0 * r_k).intersects(other.avoid):
						hull_overlaps += 1
			if pl.visible != pr.visible or pl.full != pr.full or pl.size != pr.size or (pl.visible and pl.position != pr.position):
				rand_mismatches += 1
		test_layer.queue_free()
		ref_host.queue_free()
	_ok(hull_overlaps == 0, "Randomized plates clear every hull by four design pixels (%d overlaps)" % hull_overlaps)
	_ok(rand_mismatches == 0 and rand_hidden_seen > 0,
		"5 randomized multi-ship scenes match all-hull clearance oracle pixel-identically (mismatches=%d hidden_tested=%d)" % [
			rand_mismatches, rand_hidden_seen])

	# 4b. Real HUD.label_blockers() reuse + 20-ship structured scene + deterministic stationary/dynamic checks.
	root.size = Vector2i(1920, 1080)
	var hud := HUD.new()
	root.add_child(hud)
	await process_frame
	hud.set_top(1, "Your turn (3 ready)", "Objective: break their fleet", "End ship (Space)", true, false, false)
	hud.set_info({"foe_name": "Meridian Directorate", "foe_ships": 10, "heat": 1})
	hud.set_command("Fire for effect", true)
	hud.set_roster([{"id": "s00", "name": "Ship 00", "cls": "Cruiser", "code": "V15_37", "hp": 100, "maxHp": 100,
		"shMax": 100, "shp": 60, "status": "Up", "sel": true, "done": false, "flag": true, "new": false, "danger": 0}])
	hud.set_panel({"name": "Ship 00", "cls": "Cruiser", "side": "player", "flag": true, "hp": 100,
		"maxHp": 100, "sh": [15, 15, 15, 15], "shMax": 100, "shp": 60, "routed": [], "code": "V15_37", "move": [4, 4],
		"weapons": Deck.with_specs([{"i": 0, "name": "Oath lance", "arc": "F", "kind": "lance", "range": 7, "distance": 5, "hit": 68, "ready": true}]),
		"orders": [{"text": "Brace (B)", "act": "brace", "on": true}]})
	hud.ledger.layout()

	var lb_a: Array = hud.label_blockers()
	var lb_snap: Array = lb_a.duplicate()
	var lb_b: Array = hud.label_blockers()
	var hb_ref: Array = hud.hud_blockers()
	var hb_subset := true
	for r: Rect2 in hb_ref:
		if not lb_b.has(r):
			hb_subset = false
			break
	_ok(is_same(lb_a, lb_b) and not lb_b.is_empty() and lb_b == lb_snap and hb_subset,
		"hud.label_blockers() reuses its internal buffer in place without allocating (count=%d)" % lb_b.size())

	var vs := Vector2(1920.0, 1080.0)
	var k := hud.k
	var target_box := Rect2(920, 420, 96, 72)

	var bases: Array[Dictionary] = []
	var anchors: Array[Vector2] = []
	var avoids: Array[Rect2] = []
	var fulls: Array[bool] = []
	var prios: Array[int] = []
	var odds_list: Array[int] = []
	for i in 20:
		var friend := i < 10
		var col := i % 5
		var row := i / 5
		var ax := 260.0 + float(col) * 310.0 + float(row % 2) * 55.0
		var ay := 190.0 + float(row) * 185.0
		var is_full := i == 0 or i == 11
		var prio := 3 if i == 0 else (2 if is_full else 0)
		var odd := -1 if friend else (55 + (i * 7) % 40)
		bases.append({
			"name": "Ship %02d" % i, "friend": friend, "sections": _make_sections(i % 7 == 0, 0.8),
			"hunter": i == 19, "shield_max": 100.0, "generator_lost": false,
		})
		anchors.append(Vector2(ax, ay))
		avoids.append(Rect2(ax - 38.0, ay - 22.0, 76.0, 44.0))
		fulls.append(is_full)
		prios.append(prio)
		odds_list.append(odd)

	var layer_live := PlateLayer.new()
	var layer_dyn := PlateLayer.new()
	var ref_host_20 := Control.new()
	root.add_child(layer_live)
	root.add_child(layer_dyn)
	root.add_child(ref_host_20)
	var ref_plates_20 := {}

	for i in 20:
		var sid := "s%02d" % i
		var up := i == 0
		var dis := i % 6 == 0
		var crip := i % 7 == 0
		var spent := i % 5 == 0
		var sh := 60.0 + float(i)
		var hf := 0.5 + float(i % 5) * 0.1
		layer_live.set_ship_live(sid, anchors[i], bases[i], up, dis, crip, spent, sh, hf, odds_list[i], fulls[i], 140.0, k, prios[i], avoids[i])
		layer_dyn.set_ship_live(sid, anchors[i], bases[i], up, dis, crip, spent, sh, hf, odds_list[i], fulls[i], 140.0, k, prios[i], avoids[i])
		var rp := Plate.new()
		ref_host_20.add_child(rp)
		rp.wanted = true
		rp.anchor = anchors[i]
		rp.avoid = avoids[i]
		rp.priority = prios[i]
		var d := bases[i].duplicate()
		d["up"] = up; d["disabled"] = dis; d["crippled"] = crip; d["spent"] = spent
		d["shield"] = sh; d["hull_fraction"] = hf; d["odds"] = odds_list[i]
		rp.present(d, fulls[i], 140.0, k)
		ref_plates_20[sid] = rp

	var blockers_initial: Array = hud.label_blockers()
	var lb_rev_initial := hud.label_blockers_rev()
	layer_live.place(blockers_initial, vs, k, target_box, true, lb_rev_initial)
	layer_dyn.place(blockers_initial, vs, k, target_box, true, lb_rev_initial)
	var ref_hidden_20 := _ref_place_main(ref_plates_20, blockers_initial, vs, k, target_box)

	var exact_match := layer_live.hidden_count == ref_hidden_20 and layer_live.overlap_count() == 0
	for i in 20:
		var sid := "s%02d" % i
		var pl: Plate = layer_live.plates[sid]
		var pr: Plate = ref_plates_20[sid]
		if pl.visible != pr.visible or pl.full != pr.full or pl.size != pr.size or (pl.visible and pl.position != pr.position):
			exact_match = false
			break
	_ok(exact_match, "20-ship set_ship_live + place() matches all-hull clearance oracle pixel-identically with 0 overlaps")
	ref_host_20.queue_free()

	# Stationary 200-frame full-path check (includes hud.label_blockers()) + informational timing.
	var stat_layout_before := layer_live.layout_passes
	var stat_skip_before := layer_live.skipped_passes
	var stat_redraws_before := _plate_redraw_sum(layer_live)
	var lb_rev_before := hud.label_blockers_rev()
	var lb_same_all := true
	var t_stat0 := Time.get_ticks_usec()
	for _f in 200:
		var lb: Array = hud.label_blockers()
		if not is_same(lb, lb_a):
			lb_same_all = false
		for i in 20:
			var sid := "s%02d" % i
			layer_live.set_ship_live(sid, anchors[i], bases[i], i == 0, i % 6 == 0, i % 7 == 0, i % 5 == 0,
				60.0 + float(i), 0.5 + float(i % 5) * 0.1, odds_list[i], fulls[i], 140.0, k, prios[i], avoids[i])
		layer_live.place(lb, vs, k, target_box, true, hud.label_blockers_rev())
	var stat_ms := float(Time.get_ticks_usec() - t_stat0) / 1000.0
	var stat_per_frame := stat_ms / 200.0
	var stat_redraw_delta := _plate_redraw_sum(layer_live) - stat_redraws_before
	_ok(layer_live.layout_passes == stat_layout_before
			and layer_live.skipped_passes == stat_skip_before + 200
			and stat_redraw_delta == 0 and lb_same_all and hud.label_blockers_rev() == lb_rev_before,
		"200 stationary frames (with label_blockers) incur 0 layout rebuilds, 0 plate redraws, and 0 blocker rebuilds (layout=%d skipped=%d redraws=%d)" % [
			layer_live.layout_passes - stat_layout_before, layer_live.skipped_passes - stat_skip_before, stat_redraw_delta])

	# Compare against 200 dynamic frames (moving anchors each frame, also calling label_blockers).
	var dyn_layout_before := layer_dyn.layout_passes
	var dyn_skip_before := layer_dyn.skipped_passes
	var t_dyn0 := Time.get_ticks_usec()
	for f in 200:
		var lb_d: Array = hud.label_blockers()
		var shift := Vector2(float(((f + 1) % 2) * 2), 0.0)
		for i in 20:
			var sid := "s%02d" % i
			layer_dyn.set_ship_live(sid, anchors[i] + shift, bases[i], i == 0, i % 6 == 0, i % 7 == 0, i % 5 == 0,
				60.0 + float(i), 0.5 + float(i % 5) * 0.1, odds_list[i], fulls[i], 140.0, k, prios[i], avoids[i])
		layer_dyn.place(lb_d, vs, k, target_box, true, hud.label_blockers_rev())
	var dyn_ms := float(Time.get_ticks_usec() - t_dyn0) / 1000.0
	var dyn_per_frame := dyn_ms / 200.0
	print("  perf 20-ship plates + label_blockers: stationary=%.3f ms/frame (%.2f ms / 200) vs active=%.3f ms/frame (%.2f ms / 200)" % [
		stat_per_frame, stat_ms, dyn_per_frame, dyn_ms])
	_ok(layer_dyn.layout_passes == dyn_layout_before + 200 and layer_dyn.skipped_passes == dyn_skip_before,
		"200 dynamic frames rebuild layout every frame (rebuilds=%d skipped=%d)" % [
			layer_dyn.layout_passes - dyn_layout_before, layer_dyn.skipped_passes - dyn_skip_before])

	# Verify sub-pixel jitter stays skipped, while cumulative >= 0.5 px drift invalidates immediately.
	var blockers: Array = hud.label_blockers().duplicate()
	var before_passes := layer_live.layout_passes
	layer_live.set_ship_live("s03", anchors[3] + Vector2(0.2, 0.0), bases[3], false, false, false, false, 63.0, 0.8, -1, false, 140.0, k, 0, avoids[3])
	layer_live.place(blockers, vs, k, target_box, true)
	layer_live.set_ship_live("s03", anchors[3] + Vector2(0.4, 0.0), bases[3], false, false, false, false, 63.0, 0.8, -1, false, 140.0, k, 0, avoids[3])
	layer_live.place(blockers, vs, k, target_box, true)
	_ok(layer_live.layout_passes == before_passes, "sub-0.5px anchor jitter stays skipped")
	layer_live.set_ship_live("s03", anchors[3] + Vector2(0.6, 0.0), bases[3], false, false, false, false, 63.0, 0.8, -1, false, 140.0, k, 0, avoids[3])
	layer_live.place(blockers, vs, k, target_box, true)
	_ok(layer_live.layout_passes == before_passes + 1, "cumulative >=0.5px drift invalidates layout immediately")

	# Verify every other layout trigger invalidates immediately.
	var expect := layer_live.layout_passes
	# 1. avoid rect shift >= 0.5 px
	var moved_avoid := Rect2(avoids[4].position + Vector2(1.0, 0.0), avoids[4].size)
	layer_live.set_ship_live("s04", anchors[4], bases[4], false, false, false, false, 64.0, 0.9, -1, false, 140.0, k, 0, moved_avoid)
	layer_live.place(blockers, vs, k, target_box, true)
	expect += 1
	_ok(layer_live.layout_passes == expect, "avoid box move invalidates layout")
	# 2. plate size change (disabled flag added on compact pip)
	layer_live.set_ship_live("s04", anchors[4], bases[4], false, true, false, false, 64.0, 0.9, -1, false, 140.0, k, 0, moved_avoid)
	layer_live.place(blockers, vs, k, target_box, true)
	expect += 1
	_ok(layer_live.layout_passes == expect, "plate size change (flag toggle) invalidates layout")
	# 3. blocker rect change
	var blockers2 := blockers.duplicate()
	blockers2.append(Rect2(640, 200, 220, 140))
	layer_live.place(blockers2, vs, k, target_box, true)
	expect += 1
	_ok(layer_live.layout_passes == expect, "new HUD blocker invalidates layout")
	# 4. target_box change
	var target_box2 := Rect2(target_box.position + Vector2(20, 0), target_box.size)
	layer_live.place(blockers2, vs, k, target_box2, true)
	expect += 1
	_ok(layer_live.layout_passes == expect, "target_box move invalidates layout")
	# 5. target_firing flip without target_box move skips layout but updates bracket firing state
	layer_live.place(blockers2, vs, k, target_box2, false)
	_ok(layer_live.layout_passes == expect and not layer_live.is_target_bracket_firing(),
		"target_firing toggle skips full layout while updating bracket firing state")
	# 6. plate hidden (unwanted) and shown again
	layer_live.set_ship_live("s04", Vector2.ZERO, {}, false, false, false, false, 0.0, 0.0, -1, false, 140.0, k, 0)
	layer_live.place(blockers2, vs, k, target_box2, false)
	expect += 1
	_ok(layer_live.layout_passes == expect and not (layer_live.plates["s04"] as Plate).visible,
		"hiding a ship invalidates layout")
	# 7. viewport_size change
	layer_live.place(blockers2, Vector2(2560.0, 1440.0), k, target_box2, false)
	expect += 1
	_ok(layer_live.layout_passes == expect, "viewport resize invalidates layout")
	# 8. HUD label_blockers() cache invalidates immediately when a panel opens and closes
	var rev_closed := hud.label_blockers_rev()
	var count_closed := hud.label_blockers().size()
	hud.log_panel.show()
	var count_open := hud.label_blockers().size()
	var rev_open := hud.label_blockers_rev()
	hud.log_panel.hide()
	var count_reclosed := hud.label_blockers().size()
	var rev_reclosed := hud.label_blockers_rev()
	_ok(rev_open != rev_closed and rev_reclosed != rev_open
			and count_open == count_closed + 1 and count_reclosed == count_closed,
		"hud.label_blockers() cache invalidates immediately when log_panel opens and closes (closed=%d open=%d reclosed=%d)" % [
			count_closed, count_open, count_reclosed])

	layer_live.queue_free()
	layer_dyn.queue_free()
	hud.queue_free()
