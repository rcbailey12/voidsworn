extends SceneTree
# Issue 4963 (Phase 2 Wave 0A): verifies Iron and Ice rock shader roughness floors >= 0.54 (with Stone, Carbon,
# Comet, key_k, spec_k, metal_spec_k and V2_FRESH intact), belt shape variety mixing scan_01..scan_05 with
# slab/shard/rubble shapes while excluding moonlet_*, comet_nucleus_* and retired scans 00/06/07, hero scan
# separation in scan_names_for/blocker_visuals, seeded belt pick determinism, _lo.glb pairing and MultiMesh batching.

const GUARD := preload("res://tools/ci/check_guard.gd")
const WR := preload("res://world/world_rocks.gd")
const WORLD := preload("res://world/world.gd")
const BV := preload("res://world/blocker_visuals.gd")
const LOOK := preload("res://render/look.gd")

const RETIRED_SCANS := ["scan_00", "scan_06", "scan_07"]
const FORBIDDEN_PREFIXES := ["moonlet_", "comet_nucleus_", "crystal_"]
const EXPECTED_FLOOR := 0.54
const HS := 10.0
const HW := 17.320508


class HoleInfo extends RefCounted:
	var WI := {}
	func hw(q: float, r: float) -> Vector3:
		return Vector3(HW * (q + r / 2.0), 0.0, 1.5 * HS * r)

var failures := 0


func _init() -> void:
	GUARD.arm(self, "rock_roughness_variety_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error("FAIL " + message)


static func _branch(code: String, start_tok: String, end_tok: String) -> String:
	var a := code.find(start_tok)
	if a < 0:
		return ""
	if end_tok == "":
		return code.substr(a)
	var b := code.find(end_tok, a + start_tok.length())
	return code.substr(a, b - a) if b > a else ""


func _check_shader_roughness() -> void:
	var code: String = WR.ROCK_SHADER
	var sh := Shader.new()
	sh.code = code
	_check(not sh.get_shader_uniform_list().is_empty(), "ROCK_SHADER compiles and exposes uniforms")
	_check(is_equal_approx(WR.ROUGHNESS_FLOOR, EXPECTED_FLOOR), "WR.ROUGHNESS_FLOOR is %.2f" % EXPECTED_FLOOR)

	var stone := _branch(code, "if (kind == 0) {", "} else if (kind == 1) {")
	var iron := _branch(code, "} else if (kind == 1) {", "} else if (kind == 2) {")
	var carbon := _branch(code, "} else if (kind == 2) {", "} else if (kind == 3) {")
	var ice := _branch(code, "} else if (kind == 3) {", "} else {")
	var ice_pos := code.find("} else if (kind == 3) {")
	var comet_pos := code.find("} else {", ice_pos) if ice_pos >= 0 else -1
	var comet_end := code.find("a *= 1.0 - cracks * 0.6;", comet_pos) if comet_pos >= 0 else -1
	var comet := code.substr(comet_pos, comet_end - comet_pos) if comet_pos >= 0 and comet_end > comet_pos else ""

	_check(code.contains("float rough = 0.9;") and not stone.is_empty() and not stone.contains("rough ="),
		"Stone (kind 0) keeps default roughness 0.90")
	_check(carbon.contains("rough = 0.94;"), "Carbon (kind 2) keeps roughness 0.94")
	_check(comet.contains("rough = mix(0.88, 0.55, ice);"), "Comet (kind 4) keeps roughness mix(0.88, 0.55, ice)")
	_check(not iron.contains("mix(0.8, 0.3,"), "Iron (kind 1) no longer uses legacy 0.30 roughness floor")
	_check(not ice.contains("mix(0.8, 0.45,"), "Ice (kind 3) no longer uses legacy 0.45 roughness floor")

	var iron_re := RegEx.create_from_string("rough\\s*=\\s*max\\(([0-9.]+),\\s*mix\\(([0-9.]+),\\s*([0-9.]+),\\s*m\\)\\s*\\+\\s*n3\\s*\\*\\s*([0-9.]+)\\);")
	var iron_m := iron_re.search(iron)
	_check(iron_m != null, "Iron (kind 1) enforces guarded roughness floor expression")
	if iron_m != null:
		var fl := float(iron_m.get_string(1))
		var hi := float(iron_m.get_string(2))
		var lo := float(iron_m.get_string(3))
		var jitter := float(iron_m.get_string(4))
		_check(fl >= EXPECTED_FLOOR - 1e-6 and lo >= EXPECTED_FLOOR - 1e-6 and hi > lo and jitter >= 0.0,
			"Iron roughness floor %.2f / mix(%.2f, %.2f) / jitter %.2f stays >= 0.54" % [fl, hi, lo, jitter])
		for m_val in [0.0, 0.25, 0.5, 0.75, 1.0]:
			for n3_val in [-0.25, 0.0, 0.5, 1.0]:
				var evaluated := maxf(fl, lerpf(hi, lo, float(m_val)) + float(n3_val) * jitter)
				_check(evaluated >= EXPECTED_FLOOR - 1e-6 and evaluated <= 0.90,
					"Iron roughness %.4f at m=%.2f n3=%.2f out of [0.54, 0.90]" % [evaluated, float(m_val), float(n3_val)])

	var ice_re := RegEx.create_from_string("rough\\s*=\\s*max\\(([0-9.]+),\\s*mix\\(([0-9.]+),\\s*([0-9.]+),\\s*ice\\)\\);")
	var ice_m := ice_re.search(ice)
	_check(ice_m != null, "Ice (kind 3) enforces guarded roughness floor expression")
	if ice_m != null:
		var fl := float(ice_m.get_string(1))
		var hi := float(ice_m.get_string(2))
		var lo := float(ice_m.get_string(3))
		_check(fl >= EXPECTED_FLOOR - 1e-6 and lo >= EXPECTED_FLOOR - 1e-6 and hi > lo,
			"Ice roughness floor %.2f / mix(%.2f, %.2f) stays >= 0.54" % [fl, hi, lo])
		for ice_val in [0.0, 0.25, 0.5, 0.75, 1.0]:
			var evaluated := maxf(fl, lerpf(hi, lo, float(ice_val)))
			_check(evaluated >= EXPECTED_FLOOR - 1e-6 and evaluated <= 0.85,
				"Ice roughness %.4f at ice=%.2f out of [0.54, 0.85]" % [evaluated, float(ice_val)])

	# Preserve key_k, spec_k, metal_spec_k and V2_FRESH ice/comet trim.
	_check(is_equal_approx(float(WR.V2_FRESH.get("ice", 0.0)), 0.7) and is_equal_approx(float(WR.V2_FRESH.get("crystal", 0.0)), 0.7),
		"V2_FRESH preserves 0.7 scale on ice and crystal")
	_check(code.contains("ALBEDO = a * mix(key_k, metal_spec_k, metal);"), "ROCK_SHADER preserves key_k and metal_spec_k")
	_check(code.contains("SPECULAR = (kind == 3 || kind == 4 ? 0.5 : (kind == 1 ? 0.45 : (kind == 2 ? 0.08 : 0.12))) * spec_k;"),
		"ROCK_SHADER preserves dielectric SPECULAR and spec_k")
	for kind: String in WR.KINDS:
		var mat := WR.material(kind, {"haze_max": 0.0})
		_check(is_equal_approx(float(mat.get_shader_parameter("key_k")), WR.key_k())
			and is_equal_approx(float(mat.get_shader_parameter("spec_k")), WR.spec_k())
			and is_equal_approx(float(mat.get_shader_parameter("metal_spec_k")), WR.metal_spec_k()),
			"%s material preserves key_k/spec_k/metal_spec_k" % kind)
		var expect_fresh: Vector3 = WR.fresh_of(kind)
		var got_fresh = mat.get_shader_parameter("fresh")
		_check(got_fresh is Vector3 and (got_fresh as Vector3).is_equal_approx(expect_fresh),
			"%s material preserves fresh scale under LOOK V2=%s" % [kind, str(LOOK.ship_look_v2_enabled())])


func _check_belt_variety_and_determinism() -> void:
	var active_scans: Array = WR.scan_names()
	_check(active_scans.size() == WR.SCAN_COUNT, "active scan package holds %d scans" % WR.SCAN_COUNT)
	for retired in RETIRED_SCANS:
		_check(not active_scans.has(retired), "retired scan %s stays out of scan_names()" % retired)

	var seen_pools := {}
	var slab_total := 0
	var shard_total := 0
	var rubble_total := 0
	for kind: String in WR.KINDS:
		var scan_pool: Array = WR.scan_names_for(kind)
		var scan_pool_repeat: Array = WR.scan_names_for(kind)
		_check(scan_pool == scan_pool_repeat and scan_pool.size() >= 3, "%s scan_names_for() is deterministic with >= 3 scans" % kind)
		for nm in scan_pool:
			var s := str(nm)
			_check(s.begins_with("scan_") and active_scans.has(s), "%s scan_names_for() keeps scan-only entry %s" % [kind, s])

		var pool: Array = WR.names_for(kind)
		var pool_repeat: Array = WR.names_for(kind)
		_check(pool == pool_repeat, "%s names_for() is deterministic across repeated calls" % kind)
		_check(pool.size() <= 10, "%s belt pool stays bounded (%d <= 10) for tight MultiMesh grouping" % [kind, pool.size()])
		_check(pool.slice(0, scan_pool.size()) == scan_pool, "%s names_for() keeps scans first for _pick weighting" % kind)

		var seen := {}
		var scans_n := 0
		var slabs_n := 0
		var shards_n := 0
		var rubbles_n := 0
		for entry in pool:
			var nm := str(entry)
			_check(not seen.has(nm), "%s belt pool has no duplicate %s" % [kind, nm])
			seen[nm] = true
			_check(WR.has_mesh(nm) and WR.has_mesh(nm + "_lo"), "%s belt mesh %s has full and _lo .glb" % [kind, nm])
			_check(not RETIRED_SCANS.has(nm), "%s belt pool excludes retired scan %s" % [kind, nm])
			for bad in FORBIDDEN_PREFIXES:
				_check(not nm.begins_with(bad), "%s belt pool excludes %s" % [kind, nm])
			if nm.begins_with("scan_"):
				scans_n += 1
			elif nm.begins_with("slab_"):
				slabs_n += 1
			elif nm.begins_with("shard_"):
				shards_n += 1
			elif nm.begins_with("rubble_"):
				rubbles_n += 1
			else:
				_check(false, "%s belt pool has unexpected mesh family %s" % [kind, nm])
		_check(scans_n >= 4 and slabs_n >= 1 and shards_n >= 1 and rubbles_n >= 1,
			"%s belt pool mixes scans (%d) with slab (%d), shard (%d) and rubble (%d)" % [kind, scans_n, slabs_n, shards_n, rubbles_n])
		slab_total += slabs_n
		shard_total += shards_n
		rubble_total += rubbles_n
		seen_pools[str(pool)] = true

	_check(seen_pools.size() == WR.KINDS.size(), "all %d belt kinds have distinct shape pools (%d)" % [WR.KINDS.size(), seen_pools.size()])
	_check(slab_total >= 5 and shard_total >= 5 and rubble_total >= 5, "slab/shard/rubble shapes span all belt kinds")

	# Behavioral check: asteroid-hole hero summits through BlockerVisuals stay scanned boulders with mixed belts.
	for hole_kind: String in ["stone", "ice", "carbon"]:
		var info := HoleInfo.new()
		info.WI = {"seed": 4963, "biome": {"rock": hole_kind}}
		var bv: Node3D = BV.new()
		root.add_child(bv)
		bv.build({"map": {"holes": [{"kind": "asteroid", "cells": [[0, 0], [1, 0], [0, 1]]}]}}, info.hw)
		var heroes := bv.find_children("*", "MeshInstance3D", true, false).filter(func(m: Node) -> bool: return m.has_meta("hole_body"))
		_check(heroes.size() >= 1 and heroes.all(func(m: Node) -> bool: return str(m.name).begins_with("scan_")),
			"%s asteroid-hole hero summits stay scanned boulders (%s)" % [hole_kind, str(heroes.map(func(m: Node) -> String: return str(m.name)))])
		bv.free()
	BV.clear_static()

	# Seeded world._pick() determinism and variety across all 5 belt kinds.
	var w := WORLD.new()
	var kind_index := 0
	for kind: String in WR.KINDS:
		var seed_val := 4963 + kind_index * 31
		kind_index += 1
		var seq_a: Array[String] = []
		var seq_b: Array[String] = []
		var rng_a := RandomNumberGenerator.new()
		rng_a.seed = seed_val
		var rng_b := RandomNumberGenerator.new()
		rng_b.seed = seed_val
		for _i in 80:
			seq_a.append(w._pick(kind, rng_a))
			seq_b.append(w._pick(kind, rng_b))
		_check(seq_a == seq_b, "%s seeded world._pick() is 100%% deterministic" % kind)
		var picked_scan := false
		var picked_extra := false
		for nm in seq_a:
			if nm.begins_with("scan_"):
				picked_scan = true
			elif nm.begins_with("slab_") or nm.begins_with("shard_") or nm.begins_with("rubble_"):
				picked_extra = true
			for bad in FORBIDDEN_PREFIXES:
				_check(not nm.begins_with(bad), "%s seeded pick admitted forbidden %s" % [kind, nm])
			_check(not RETIRED_SCANS.has(nm), "%s seeded pick admitted retired %s" % [kind, nm])
		_check(picked_scan and picked_extra, "%s seeded belt picks mix scans and slab/shard/rubble shapes" % kind)
	w.free()

	# MultiMesh grouping across mixed scan + slab/shard/rubble shapes with zero fallback spheres.
	var batch := WR.Batch.new()
	var mat := WR.material("stone", {"haze_max": 0.0})
	var sample_meshes: Array[String] = ["scan_01_lo", "slab_00_lo", "shard_00_lo", "rubble_00_lo"]
	for i in sample_meshes.size():
		var nm: String = sample_meshes[i]
		for j in 2:
			var xf := Transform3D(Basis.from_scale(Vector3.ONE * 3.0), Vector3(float(i * 10 + j * 4), 0.0, 0.0))
			batch.add(nm, mat, true, xf, Vector3.UP, 0.02, 0.1 + 0.05 * float(i * 2 + j))
	var host := Node3D.new()
	root.add_child(host)
	var mesh_loader := func(nm: String) -> Mesh: return WR.mesh(nm)
	var placed := batch.build(host, mesh_loader)
	_check(placed == 8 and batch.groups.size() == 4 and host.get_child_count() == 4,
		"Batch groups 8 mixed belt instances into 4 MultiMesh batches (placed=%d groups=%d nodes=%d)" % [placed, batch.groups.size(), host.get_child_count()])
	for child in host.get_children():
		var mmi := child as MultiMeshInstance3D
		_check(mmi != null and mmi.multimesh != null and mmi.multimesh.instance_count == 2,
			"each mixed belt MultiMesh batch holds its 2 grouped instances")
	_check(WR.fallbacks.is_empty(), "zero fallback spheres while loading mixed scan/slab/shard/rubble meshes (%s)" % str(WR.fallbacks))
	host.free()


func _run() -> void:
	_check_shader_roughness()
	_check_belt_variety_and_determinism()
	WR.clear_static()
	print("rock_roughness_variety_check: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures > 0 else 0)
