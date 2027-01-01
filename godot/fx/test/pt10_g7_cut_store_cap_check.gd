extends SceneTree
# Issue 4943 (PT10 G7-2) / issue 5341: global session death-cut store byte cap (<= 1536 MiB) alongside SESSION_CUT_LIMIT = 48.
#   1. default constants, _stored_bytes() type coverage, var_to_bytes() upper-bound tightness and cycle depth guard
#   2. seeded 40-entry property test across all 6 factions (small, medium, large, oversized, shared buckets, LODs):
#      enforces count <= 48, bytes <= cap (except lone oversized newest entry), exact running recount, newest kept,
#      and var_to_bytes(_session_cuts).size() bounded by _session_cut_bytes and the cap
#   3. single oversized entry evicts older entries, stays kept, and yields cleanly when the next entry arrives
#   4. count cap (SESSION_CUT_LIMIT = 48) still applies when total bytes stay under the byte cap
#   5. LRU hit via _session_cut() and duplicate _remember_session_cut() both refresh "at" so hot entries survive
#   6. same-bucket eviction re-fetches the erased bucket cleanly; off-switch and unmappable materials leave no residue
#   7. clear_static() resets _session_cuts, _session_cut_count, _session_cut_bytes and session_cut_byte_limit

const GUARD := preload("res://tools/ci/check_guard.gd")
const DEATH := preload("res://fx/fx_death.gd")
const FACTIONS: Array[String] = ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]

var failures := 0


func _init() -> void:
	GUARD.arm(self, "pt10_g7_cut_store_cap_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	print(("  ok: " if ok else "  FAIL: ") + message)
	if not ok:
		failures += 1


func _make_mesh_arrays(verts: int, tag: float) -> Array:
	var arr: Array = []
	arr.resize(Mesh.ARRAY_MAX)
	var v := PackedVector3Array()
	v.resize(verts)
	v.fill(Vector3(tag, 0.0, 0.0))
	if verts > 0:
		v[0] = Vector3(tag, 1.0, float(verts))
	var n := PackedVector3Array()
	n.resize(verts)
	n.fill(Vector3.UP)
	var t := PackedFloat32Array()
	t.resize(verts * 4)
	t.fill(1.0)
	var uv := PackedVector2Array()
	uv.resize(verts)
	uv.fill(Vector2(0.5, 0.5))
	var col := PackedColorArray()
	col.resize(verts)
	col.fill(Color.WHITE)
	var idx := PackedInt32Array()
	idx.resize(verts)
	idx.fill(0)
	arr[Mesh.ARRAY_VERTEX] = v
	arr[Mesh.ARRAY_NORMAL] = n
	arr[Mesh.ARRAY_TANGENT] = t
	arr[Mesh.ARRAY_TEX_UV] = uv
	arr[Mesh.ARRAY_COLOR] = col
	arr[Mesh.ARRAY_INDEX] = idx
	return arr


func _make_inputs(faction: String, hull_len: float, seeds: PackedVector3Array, verts: int, tag: float, mat: RefCounted) -> Dictionary:
	var arr: Array = _make_mesh_arrays(verts, tag)
	var plan := {"L": hull_len, "n_main": 2, "n_frag": 0, "scorch": [], "breaks": []}
	return {
		"faction": faction,
		"L": hull_len,
		"seeds": seeds,
		"plan": plan,
		"surfs": [{"arrays": arr, "xf": Transform3D.IDENTITY, "mat": mat, "interior": false, "fmt": 0}],
	}


func _make_cut_work(inputs: Dictionary, verts: int, tag: float, mat: RefCounted, with_lods: bool = false) -> DEATH.CutWork:
	var cut := DEATH.CutWork.new()
	cut.inputs = inputs
	cut.cover_cut = true
	cut.build_live_meshes = false
	cut.split_route = "cut"
	cut.proxy_surfaces_cut = 1
	cut.cut_usec = 1234
	cut.hulls_usec = 234
	var piece_arr: Array = _make_mesh_arrays(verts, tag + 0.5)
	var pts := PackedVector3Array([Vector3(-1.0, 0.0, 0.0), Vector3(1.0, 0.0, 0.0)])
	cut.pieces = [{
		"surfs": [{"arrays": piece_arr, "mat": mat, "interior": false, "fmt": 0}],
		"pts": pts,
		"edge": PackedVector3Array(),
		"hull": pts,
		"cen": Vector3.ZERO,
		"reach": 5.0,
		"n": verts,
		"plan": inputs["plan"],
	}]
	if with_lods:
		var lod_idx := PackedInt32Array()
		lod_idx.resize(maxi(3, verts))
		lod_idx.fill(0)
		cut.lods = [[{0.5: lod_idx}]]
	else:
		cut.lods = []
	return cut


func _find_entry(inputs: Dictionary) -> Dictionary:
	var bk := [inputs["faction"], inputs["L"], inputs["seeds"]]
	var bucket: Variant = DEATH._session_cuts.get(bk)
	if not (bucket is Array):
		return {}
	var key := DEATH._cut_key(inputs)
	var arr: Array = bucket
	for item: Variant in arr:
		var e: Dictionary = item
		if e["key"] == key:
			return e
	return {}


func _store_stats() -> Dictionary:
	var count := 0
	var empty_buckets := 0
	var field_bytes := 0
	var recount_bytes := 0
	var field_mismatch := 0
	for bk: Variant in DEATH._session_cuts:
		var bucket: Array = DEATH._session_cuts[bk]
		if bucket.is_empty():
			empty_buckets += 1
		for item: Variant in bucket:
			var e: Dictionary = item
			count += 1
			var stored: int = int(e.get("bytes", -1))
			var exact: int = DEATH._stored_bytes(e)
			field_bytes += stored
			recount_bytes += exact
			if stored != exact:
				field_mismatch += 1
	return {
		"count": count,
		"empty_buckets": empty_buckets,
		"field_bytes": field_bytes,
		"recount_bytes": recount_bytes,
		"field_mismatch": field_mismatch,
	}


func _check_stored_bytes_unit() -> void:
	DEATH.clear_static()
	_check(DEATH.SESSION_CUT_LIMIT == 48, "SESSION_CUT_LIMIT is 48")
	_check(DEATH.SESSION_CUT_BYTES == 1536 * 1024 * 1024, "SESSION_CUT_BYTES is 1536 MiB")
	_check(DEATH.session_cut_byte_limit == DEATH.SESSION_CUT_BYTES, "session_cut_byte_limit defaults to SESSION_CUT_BYTES")

	var v3 := PackedVector3Array(); v3.resize(100)
	var col := PackedColorArray(); col.resize(100)
	var v4 := PackedVector4Array(); v4.resize(100)
	var v2 := PackedVector2Array(); v2.resize(100)
	var f32 := PackedFloat32Array(); f32.resize(100)
	var i32 := PackedInt32Array(); i32.resize(100)
	var f64 := PackedFloat64Array(); f64.resize(100)
	var i64 := PackedInt64Array(); i64.resize(100)
	var bytes := PackedByteArray(); bytes.resize(100)
	var strs := PackedStringArray(["alpha", "beta_gamma"])
	var sample := {
		"v3": v3, "col": col, "v4": v4, "v2": v2,
		"f32": f32, "i32": i32, "f64": f64, "i64": i64,
		"bytes": bytes, "strs": strs,
		"s": "meridian", "sn": &"sunward",
		"xf": Transform3D.IDENTITY, "b": Basis.IDENTITY, "box": AABB(),
		"q": Quaternion.IDENTITY, "p": Vector3.ONE, "uv": Vector2.ONE, "flag": true,
	}
	var est: int = DEATH._stored_bytes(sample)
	var actual: int = var_to_bytes(sample).size()
	_check(est >= actual and est <= int(float(actual) * 1.25) + 1024,
		"_stored_bytes covers all packed and scalar types accurately (est=%d actual=%d)" % [est, actual])

	# Depth guard must terminate safely on cyclic containers without crashing.
	var cyc: Array = []
	cyc.append(cyc)
	var cyc_est: int = DEATH._stored_bytes(cyc)
	cyc.clear()
	_check(cyc_est > 0, "_stored_bytes terminates safely on cyclic container (%d bytes)" % cyc_est)


func _check_seeded_40_entries() -> void:
	DEATH.clear_static()
	var cap := 512 * 1024   # 512 KiB deterministic cap for fast CI property testing
	DEATH.session_cut_byte_limit = cap
	var rng := RandomNumberGenerator.new()
	rng.seed = 4943
	var seen_small := 0
	var seen_med := 0
	var seen_large := 0
	var seen_over := 0
	var evictions := 0
	var bad_invariants := 0
	var bad_newest := 0
	var bad_vtb := 0
	var max_vtb_in_cap := 0
	var worst_ratio := 0.0

	for step in 40:
		var faction: String = FACTIONS[step % FACTIONS.size()]
		var kind := step % 10
		var verts := 0
		if kind == 9:
			verts = rng.randi_range(4400, 5400)   # oversized (> 512 KiB alone)
			seen_over += 1
		elif kind in [0, 3, 6]:
			verts = rng.randi_range(120, 260)     # small (~18-38 KiB)
			seen_small += 1
		elif kind in [1, 4, 7]:
			verts = rng.randi_range(700, 1200)    # medium (~98-168 KiB)
			seen_med += 1
		else:
			verts = rng.randi_range(1800, 2900)   # large (~250-400 KiB)
			seen_large += 1

		var hull_len := 24.0 if (step % 5 == 0) else 12.0 + float(step % 7) * 4.0
		var seed_x := 1.0 if (step % 5 == 0) else float(step)
		var seeds := PackedVector3Array([Vector3(-seed_x, 0.0, 0.0), Vector3(seed_x, 0.0, 0.0)])
		var tag := float(step) * 3.0 + 1.0
		var mat_a := RefCounted.new()
		var inputs := _make_inputs(faction, hull_len, seeds, verts, tag, mat_a)
		var cut := _make_cut_work(inputs, verts, tag, mat_a, step % 4 == 0)
		var prev_count := DEATH._session_cut_count
		DEATH._remember_session_cut(cut)
		var dropped := prev_count + 1 - DEATH._session_cut_count
		if dropped > 0:
			evictions += dropped

		var st := _store_stats()
		var newest := _find_entry(inputs)
		var newest_bytes: int = int(newest.get("bytes", 0))
		var cap_ok: bool = (DEATH._session_cut_bytes <= cap) if DEATH._session_cut_count > 1 else (DEATH._session_cut_bytes <= cap or newest_bytes > cap)
		if int(st["empty_buckets"]) != 0 or int(st["count"]) != DEATH._session_cut_count \
				or DEATH._session_cut_count < 1 or DEATH._session_cut_count > DEATH.SESSION_CUT_LIMIT \
				or int(st["field_mismatch"]) != 0 or int(st["field_bytes"]) != DEATH._session_cut_bytes \
				or int(st["recount_bytes"]) != DEATH._session_cut_bytes or not cap_ok:
			bad_invariants += 1

		var vtb: int = var_to_bytes(DEATH._session_cuts).size()
		var vtb_cap_ok: bool = (vtb <= cap) if (DEATH._session_cut_count > 1 or newest_bytes <= cap) else true
		if vtb > DEATH._session_cut_bytes or not vtb_cap_ok or DEATH._session_cut_bytes > int(float(vtb) * 1.25) + 8192:
			bad_vtb += 1
		if DEATH._session_cut_count > 1 or newest_bytes <= cap:
			max_vtb_in_cap = maxi(max_vtb_in_cap, vtb)
		if vtb > 0:
			worst_ratio = maxf(worst_ratio, float(DEATH._session_cut_bytes) / float(vtb))

		var mat_b := RefCounted.new()
		var query := _make_inputs(faction, hull_len, seeds, verts, tag, mat_b)
		var count_before_hit := DEATH._session_cut_count
		var bytes_before_hit := DEATH._session_cut_bytes
		var hit: DEATH.CutWork = DEATH._session_cut(query)
		if hit == null or hit.pieces.is_empty():
			bad_newest += 1
		else:
			var p0: Dictionary = hit.pieces[0]
			var s0: Dictionary = (p0["surfs"] as Array)[0]
			if not is_same(s0["mat"], mat_b) or DEATH._session_cut_count != count_before_hit \
					or DEATH._session_cut_bytes != bytes_before_hit:
				bad_newest += 1

	_check(seen_small >= 8 and seen_med >= 8 and seen_large >= 8 and seen_over >= 4 and evictions >= 30,
		"40-entry sweep exercised all size bands and evictions (s=%d m=%d l=%d over=%d evict=%d)" % [seen_small, seen_med, seen_large, seen_over, evictions])
	_check(bad_invariants == 0, "all 40 steps held count cap, byte cap, zero empty buckets and exact recount (%d bad)" % bad_invariants)
	_check(bad_newest == 0, "newest entry always stayed present with remapped materials and unchanged byte totals (%d bad)" % bad_newest)
	_check(bad_vtb == 0 and max_vtb_in_cap <= cap,
		"var_to_bytes(_session_cuts).size() stayed <= _session_cut_bytes and <= cap (bad=%d max_vtb=%d cap=%d ratio=%.3f)" % [bad_vtb, max_vtb_in_cap, cap, worst_ratio])


func _check_oversized_and_recovery() -> void:
	DEATH.clear_static()
	var cap := 300 * 1024
	DEATH.session_cut_byte_limit = cap
	for i in 4:
		var mat := RefCounted.new()
		var seeds := PackedVector3Array([Vector3(float(i), 0.0, 0.0)])
		var inputs := _make_inputs("sunward", 20.0, seeds, 400, float(i + 1), mat)
		DEATH._remember_session_cut(_make_cut_work(inputs, 400, float(i + 1), mat))
	_check(DEATH._session_cut_count == 4 and DEATH._session_cut_bytes <= cap,
		"4 medium entries fit under cap (count=%d bytes=%d)" % [DEATH._session_cut_count, DEATH._session_cut_bytes])

	var over_mat := RefCounted.new()
	var over_seeds := PackedVector3Array([Vector3(99.0, 0.0, 0.0)])
	var over_in := _make_inputs("meridian", 40.0, over_seeds, 3200, 99.0, over_mat)
	DEATH._remember_session_cut(_make_cut_work(over_in, 3200, 99.0, over_mat))
	var over_entry := _find_entry(over_in)
	var over_bytes: int = int(over_entry.get("bytes", 0))
	_check(DEATH._session_cut_count == 1 and over_bytes > cap and DEATH._session_cut_bytes == over_bytes,
		"single oversized entry evicts older entries and stays kept (count=%d bytes=%d > cap=%d)" % [DEATH._session_cut_count, over_bytes, cap])
	var over_hit: DEATH.CutWork = DEATH._session_cut(_make_inputs("meridian", 40.0, over_seeds, 3200, 99.0, RefCounted.new()))
	_check(over_hit != null, "oversized newest entry hits via _session_cut()")

	var next_mat := RefCounted.new()
	var next_seeds := PackedVector3Array([Vector3(100.0, 0.0, 0.0)])
	var next_in := _make_inputs("eclipse", 18.0, next_seeds, 400, 100.0, next_mat)
	DEATH._remember_session_cut(_make_cut_work(next_in, 400, 100.0, next_mat))
	var st := _store_stats()
	_check(DEATH._session_cut_count == 1 and DEATH._session_cut_bytes <= cap and int(st["recount_bytes"]) == DEATH._session_cut_bytes
		and _find_entry(over_in).is_empty() and not _find_entry(next_in).is_empty()
		and var_to_bytes(DEATH._session_cuts).size() <= cap,
		"next normal entry evicts oversized entry and restores store under cap (bytes=%d)" % DEATH._session_cut_bytes)


func _check_count_cap() -> void:
	DEATH.clear_static()
	var total_entries := DEATH.SESSION_CUT_LIMIT + 6
	var saved_inputs: Array[Dictionary] = []
	for i in total_entries:
		var mat := RefCounted.new()
		var seeds := PackedVector3Array([Vector3(float(i), 1.0, 0.0)])
		var inputs := _make_inputs(FACTIONS[i % FACTIONS.size()], 10.0, seeds, 16, float(i + 10), mat)
		saved_inputs.append(inputs)
		DEATH._remember_session_cut(_make_cut_work(inputs, 16, float(i + 10), mat))
	var st := _store_stats()
	var evicted_old := 0
	for i in 6:
		if _find_entry(saved_inputs[i]).is_empty():
			evicted_old += 1
	var kept_new := 0
	for i in range(6, total_entries):
		if not _find_entry(saved_inputs[i]).is_empty():
			kept_new += 1
	_check(DEATH._session_cut_count == DEATH.SESSION_CUT_LIMIT and int(st["count"]) == DEATH.SESSION_CUT_LIMIT
		and int(st["recount_bytes"]) == DEATH._session_cut_bytes and evicted_old == 6 and kept_new == DEATH.SESSION_CUT_LIMIT,
		"SESSION_CUT_LIMIT = %d still bounds count when well under byte cap (evicted=%d kept=%d)" % [DEATH.SESSION_CUT_LIMIT, evicted_old, kept_new])


func _check_lru_refresh() -> void:
	DEATH.clear_static()
	var mat_probe := RefCounted.new()
	var probe_seeds := PackedVector3Array([Vector3(1.0, 2.0, 3.0)])
	var probe_in := _make_inputs("sunward", 24.0, probe_seeds, 600, 1.0, mat_probe)
	DEATH._remember_session_cut(_make_cut_work(probe_in, 600, 1.0, mat_probe))
	var one_bytes := DEATH._session_cut_bytes
	DEATH.clear_static()
	# Fit 2 equal-sized entries cleanly, never 3.
	DEATH.session_cut_byte_limit = one_bytes * 2 + 1024

	var mat_a := RefCounted.new()
	var in_a := _make_inputs("sunward", 24.0, PackedVector3Array([Vector3(1.0, 0.0, 0.0)]), 600, 1.0, mat_a)
	var cut_a := _make_cut_work(in_a, 600, 1.0, mat_a)
	var mat_b := RefCounted.new()
	var in_b := _make_inputs("sunward", 24.0, PackedVector3Array([Vector3(2.0, 0.0, 0.0)]), 600, 2.0, mat_b)
	var cut_b := _make_cut_work(in_b, 600, 2.0, mat_b)
	var mat_c := RefCounted.new()
	var in_c := _make_inputs("sunward", 24.0, PackedVector3Array([Vector3(3.0, 0.0, 0.0)]), 600, 3.0, mat_c)
	var cut_c := _make_cut_work(in_c, 600, 3.0, mat_c)
	var mat_d := RefCounted.new()
	var in_d := _make_inputs("sunward", 24.0, PackedVector3Array([Vector3(4.0, 0.0, 0.0)]), 600, 4.0, mat_d)
	var cut_d := _make_cut_work(in_d, 600, 4.0, mat_d)

	DEATH._remember_session_cut(cut_a)
	DEATH._remember_session_cut(cut_b)
	var at_a0: int = int(_find_entry(in_a).get("at", 0))
	var at_b0: int = int(_find_entry(in_b).get("at", 0))
	_check(at_a0 < at_b0, "monotonic timestamps order B newer than A (%d < %d)" % [at_a0, at_b0])

	# Hit A immediately (even inside the same microsecond) to mark A hot.
	var hit_a: DEATH.CutWork = DEATH._session_cut(_make_inputs("sunward", 24.0, PackedVector3Array([Vector3(1.0, 0.0, 0.0)]), 600, 1.0, RefCounted.new()))
	var at_a1: int = int(_find_entry(in_a).get("at", 0))
	_check(hit_a != null and at_a1 > at_b0, "_session_cut() hit refreshes A above B (%d > %d)" % [at_a1, at_b0])

	# Inserting C must evict cold newer B and keep hot older A + newest C.
	DEATH._remember_session_cut(cut_c)
	_check(DEATH._session_cut_count == 2 and _find_entry(in_b).is_empty()
		and not _find_entry(in_a).is_empty() and not _find_entry(in_c).is_empty(),
		"LRU eviction drops cold newer B and keeps hot older A + newest C")

	# Duplicate _remember_session_cut(cut_a) refreshes A above C without growing count or bytes.
	var at_c0: int = int(_find_entry(in_c).get("at", 0))
	var bytes_before_dup := DEATH._session_cut_bytes
	DEATH._remember_session_cut(cut_a)
	var at_a2: int = int(_find_entry(in_a).get("at", 0))
	_check(DEATH._session_cut_count == 2 and DEATH._session_cut_bytes == bytes_before_dup and at_a2 > at_c0,
		"duplicate _remember_session_cut() refreshes A above C with unchanged count/bytes (%d > %d)" % [at_a2, at_c0])

	# Inserting D must evict C and keep duplicate-refreshed A + newest D.
	DEATH._remember_session_cut(cut_d)
	var st := _store_stats()
	_check(DEATH._session_cut_count == 2 and _find_entry(in_c).is_empty()
		and not _find_entry(in_a).is_empty() and not _find_entry(in_d).is_empty()
		and int(st["recount_bytes"]) == DEATH._session_cut_bytes,
		"after duplicate refresh, eviction drops C and keeps A + D with exact byte total")


func _check_same_bucket_and_guards() -> void:
	DEATH.clear_static()
	var shared_seeds := PackedVector3Array([Vector3(-5.0, 0.0, 0.0), Vector3(5.0, 0.0, 0.0)])
	var mat1 := RefCounted.new()
	var in1 := _make_inputs("meridian", 24.0, shared_seeds, 600, 11.0, mat1)
	var cut1 := _make_cut_work(in1, 600, 11.0, mat1)
	DEATH._remember_session_cut(cut1)
	var one_bytes := DEATH._session_cut_bytes
	DEATH.session_cut_byte_limit = one_bytes + 512   # only 1 entry fits

	# Second distinct key in the EXACT same bucket_key forces bucket erasure and re-fetch.
	var mat2 := RefCounted.new()
	var in2 := _make_inputs("meridian", 24.0, shared_seeds, 600, 22.0, mat2)
	var cut2 := _make_cut_work(in2, 600, 22.0, mat2)
	DEATH._remember_session_cut(cut2)
	var st := _store_stats()
	var miss1: DEATH.CutWork = DEATH._session_cut(_make_inputs("meridian", 24.0, shared_seeds, 600, 11.0, RefCounted.new()))
	var hit2: DEATH.CutWork = DEATH._session_cut(_make_inputs("meridian", 24.0, shared_seeds, 600, 22.0, RefCounted.new()))
	_check(DEATH._session_cut_count == 1 and int(st["empty_buckets"]) == 0 and int(st["recount_bytes"]) == DEATH._session_cut_bytes
		and miss1 == null and hit2 != null,
		"same-bucket eviction erases and cleanly re-fetches bucket for the new key")

	# session_cut_off skips insert cleanly.
	DEATH.session_cut_off = true
	var mat_off := RefCounted.new()
	var in_off := _make_inputs("chorus", 18.0, PackedVector3Array([Vector3(7.0, 0.0, 0.0)]), 200, 33.0, mat_off)
	DEATH._remember_session_cut(_make_cut_work(in_off, 200, 33.0, mat_off))
	DEATH.session_cut_off = false
	_check(DEATH._session_cut_count == 1 and _find_entry(in_off).is_empty(),
		"session_cut_off skips remember without mutating count or bytes")

	# Unmappable material in pieces leaves no empty bucket or byte drift.
	var mat_in := RefCounted.new()
	var mat_foreign := RefCounted.new()
	var in_bad := _make_inputs("glasswrights", 22.0, PackedVector3Array([Vector3(8.0, 0.0, 0.0)]), 200, 44.0, mat_in)
	var cut_bad := _make_cut_work(in_bad, 200, 44.0, mat_foreign)
	DEATH._remember_session_cut(cut_bad)
	var st_bad := _store_stats()
	_check(DEATH._session_cut_count == 1 and int(st_bad["empty_buckets"]) == 0 and int(st_bad["recount_bytes"]) == DEATH._session_cut_bytes,
		"unmappable piece material leaves no empty bucket or byte drift")

	# clear_static resets store, count, bytes and test byte-limit override.
	DEATH.clear_static()
	_check(DEATH._session_cuts.is_empty() and DEATH._session_cut_count == 0
		and DEATH._session_cut_bytes == 0 and DEATH.session_cut_byte_limit == DEATH.SESSION_CUT_BYTES,
		"clear_static() resets _session_cuts, _session_cut_count, _session_cut_bytes and session_cut_byte_limit")


func _run() -> void:
	_check_stored_bytes_unit()
	_check_seeded_40_entries()
	_check_oversized_and_recovery()
	_check_count_cap()
	_check_lru_refresh()
	_check_same_bucket_and_guards()
	DEATH.clear_static()
	print("pt10_g7_cut_store_cap_check: %d failures" % failures)
	quit(1 if failures else 0)
