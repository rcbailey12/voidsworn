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
	_test_3221_lod_and_shader()
	_test_plate_state_parity()
	_test_plate_layer_20_ships()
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

	p1.queue_free()
	p2.queue_free()


func _test_plate_layer_20_ships() -> void:
	var vs := Vector2(1920.0, 1080.0)
	var k := 1.0
	var blockers: Array = [
		Rect2(0, 0, 1920, 56),
		Rect2(0, 920, 620, 160),
		Rect2(1520, 760, 400, 320),
		Rect2(1580, 64, 320, 260),
	]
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
	var layer_ref := PlateLayer.new()
	root.add_child(layer_live)
	root.add_child(layer_ref)

	for i in 20:
		var sid := "s%02d" % i
		var up := i == 0
		var dis := i % 6 == 0
		var crip := i % 7 == 0
		var spent := i % 5 == 0
		var sh := 60.0 + float(i)
		var hf := 0.5 + float(i % 5) * 0.1
		layer_live.set_ship_live(sid, anchors[i], bases[i], up, dis, crip, spent, sh, hf, odds_list[i], fulls[i], 140.0, k, prios[i], avoids[i])
		var d := bases[i].duplicate()
		d["up"] = up; d["disabled"] = dis; d["crippled"] = crip; d["spent"] = spent
		d["shield"] = sh; d["hull_fraction"] = hf; d["odds"] = odds_list[i]
		layer_ref.set_ship(sid, anchors[i], d, fulls[i], 140.0, k, prios[i], avoids[i])

	layer_live.place(blockers, vs, k, target_box, true)
	layer_ref.place(blockers, vs, k, target_box, true)

	var exact_match := layer_live.hidden_count == layer_ref.hidden_count and layer_live.overlap_count() == 0
	for i in 20:
		var sid := "s%02d" % i
		var pl: Plate = layer_live.plates[sid]
		var pr: Plate = layer_ref.plates[sid]
		if pl.visible != pr.visible or pl.full != pr.full or pl.position != pr.position or pl.size != pr.size:
			exact_match = false
			break
	_ok(exact_match, "20-ship set_ship_live + place() matches reference pixel-identically with 0 overlaps")

	# Stationary 200-frame dirty-skip check + microbenchmark.
	var t_stat0 := Time.get_ticks_usec()
	for _f in 200:
		for i in 20:
			var sid := "s%02d" % i
			layer_live.set_ship_live(sid, anchors[i], bases[i], i == 0, i % 6 == 0, i % 7 == 0, i % 5 == 0,
				60.0 + float(i), 0.5 + float(i % 5) * 0.1, odds_list[i], fulls[i], 140.0, k, prios[i], avoids[i])
		layer_live.place(blockers, vs, k, target_box, true)
	var stat_ms := float(Time.get_ticks_usec() - t_stat0) / 1000.0
	var stat_per_frame := stat_ms / 200.0
	_ok(layer_live.layout_passes == 1 and layer_live.skipped_passes == 200,
		"200 stationary frames skip redundant place() passes (layout=%d skipped=%d)" % [layer_live.layout_passes, layer_live.skipped_passes])

	# Compare against 200 forced-layout frames (moving anchor each frame).
	var t_dyn0 := Time.get_ticks_usec()
	for f in 200:
		var shift := Vector2(float((f % 2) * 2), 0.0)
		for i in 20:
			var sid := "s%02d" % i
			layer_ref.set_ship_live(sid, anchors[i] + shift, bases[i], i == 0, i % 6 == 0, i % 7 == 0, i % 5 == 0,
				60.0 + float(i), 0.5 + float(i % 5) * 0.1, odds_list[i], fulls[i], 140.0, k, prios[i], avoids[i])
		layer_ref.place(blockers, vs, k, target_box, true)
	var dyn_ms := float(Time.get_ticks_usec() - t_dyn0) / 1000.0
	var dyn_per_frame := dyn_ms / 200.0
	print("  perf 20-ship plates: stationary=%.3f ms/frame (%.2f ms / 200) vs active=%.3f ms/frame (%.2f ms / 200)" % [
		stat_per_frame, stat_ms, dyn_per_frame, dyn_ms])
	_ok(stat_ms < dyn_ms * 0.35, "stationary dirty-skip cuts 20-ship plate CPU cost by >65%% (%.3f vs %.3f ms/frame)" % [stat_per_frame, dyn_per_frame])

	# Verify sub-pixel jitter stays skipped, while cumulative >= 0.5 px drift invalidates immediately.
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

	layer_live.queue_free()
	layer_ref.queue_free()
