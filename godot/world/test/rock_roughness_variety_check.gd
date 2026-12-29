extends SceneTree
# Issue 4963 (Phase 2 Wave 0A): verifies Iron and Ice rock shader roughness floors >= 0.54 (with Stone, Carbon,
# Comet, key_k, spec_k, metal_spec_k and V2_FRESH intact), belt shape variety mixing scan_01..scan_05 with
# slab/shard/rubble shapes while excluding moonlet_*, comet_nucleus_* and retired scans 00/06/07, hero scan
# separation in scan_names_for/blocker_visuals, runtime COLOR_0 facet/cavity parity across all 24 library
# meshes, cached pool lookups with zero repeat filesystem probes, raw and squeezed >= 0.32 aspect (including
# board.gd depth fragments), seeded belt pick determinism, _lo.glb pairing and MultiMesh batching.

const GUARD := preload("res://tools/ci/check_guard.gd")
const WR := preload("res://world/world_rocks.gd")
const WORLD := preload("res://world/world.gd")
const BV := preload("res://world/blocker_visuals.gd")
const LOOK := preload("res://render/look.gd")

const RETIRED_SCANS := ["scan_00", "scan_06", "scan_07"]
const FORBIDDEN_PREFIXES := ["moonlet_", "comet_nucleus_", "crystal_"]
const ALL_LIBRARY_BASES := [
	"slab_00", "slab_01", "slab_02",
	"shard_00", "shard_01", "shard_02", "shard_03",
	"rubble_00", "rubble_01", "rubble_02", "rubble_03", "rubble_04",
]
const EXPECTED_FLOOR := 0.54
const MIN_FACET_RANGE := 0.45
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


static func _strip_line_comments(code: String) -> String:
	var lines := code.split("\n")
	var out: PackedStringArray = []
	for line in lines:
		var idx := line.find("//")
		out.append(line.substr(0, idx) if idx >= 0 else line)
	return "\n".join(out)


func _check_shader_roughness() -> void:
	var code: String = WR.ROCK_SHADER
	var sh := Shader.new()
	sh.code = code
	_check(not sh.get_shader_uniform_list().is_empty(), "ROCK_SHADER compiles and exposes uniforms")
	_check(is_equal_approx(WR.ROUGHNESS_FLOOR, EXPECTED_FLOOR), "WR.ROUGHNESS_FLOOR is %.2f" % EXPECTED_FLOOR)

	var clean := _strip_line_comments(code)
	var stone := _branch(clean, "if (kind == 0) {", "} else if (kind == 1) {")
	var iron := _branch(clean, "} else if (kind == 1) {", "} else if (kind == 2) {")
	var carbon := _branch(clean, "} else if (kind == 2) {", "} else if (kind == 3) {")
	var ice := _branch(clean, "} else if (kind == 3) {", "} else {")
	var ice_pos := clean.find("} else if (kind == 3) {")
	var comet_pos := clean.find("} else {", ice_pos) if ice_pos >= 0 else -1
	var comet_end := clean.find("a *= 1.0 - cracks * 0.6;", comet_pos) if comet_pos >= 0 else -1
	var comet := clean.substr(comet_pos, comet_end - comet_pos) if comet_pos >= 0 and comet_end > comet_pos else ""
	var post_branch := _branch(clean, "a *= 1.0 - cracks * 0.6;", "ROUGHNESS = rough;")

	_check(clean.contains("float rough = 0.9;") and not stone.is_empty() and not stone.contains("rough ="),
		"Stone (kind 0) keeps default roughness 0.90")
	_check(carbon.contains("rough = 0.94;"), "Carbon (kind 2) keeps roughness 0.94")
	_check(comet.contains("rough = mix(0.88, 0.55, ice);"), "Comet (kind 4) keeps roughness mix(0.88, 0.55, ice)")
	_check(not iron.contains("mix(0.8, 0.3,"), "Iron (kind 1) no longer uses legacy 0.30 roughness floor")
	_check(not ice.contains("mix(0.8, 0.45,"), "Ice (kind 3) no longer uses legacy 0.45 roughness floor")
	var rough_write_re := RegEx.create_from_string("\\brough\\s*[+\\-*/]?=(?!=)")
	_check(not post_branch.is_empty() and rough_write_re.search(post_branch) == null,
		"no post-branch write overrides rough before ROUGHNESS = rough")
	_check(clean.count("ROUGHNESS =") == 1 and clean.contains("ROUGHNESS = rough;"),
		"ROUGHNESS is assigned once from rough")

	var iron_re := RegEx.create_from_string("rough\\s*=\\s*max\\(([0-9.]+),\\s*mix\\(([0-9.]+),\\s*([0-9.]+),\\s*m\\)\\s*\\+\\s*n3\\s*\\*\\s*([0-9.]+)\\);")
	var iron_m := iron_re.search(iron)
	_check(iron_m != null, "Iron (kind 1) enforces guarded roughness floor expression")
	if iron_m != null:
		var fl := float(iron_m.get_string(1))
		var hi := float(iron_m.get_string(2))
		var lo := float(iron_m.get_string(3))
		var jitter := float(iron_m.get_string(4))
		_check(is_equal_approx(fl, WR.ROUGHNESS_FLOOR) and is_equal_approx(lo, WR.ROUGHNESS_FLOOR) and hi > lo and jitter >= 0.0,
			"Iron roughness floor %.2f / mix(%.2f, %.2f) / jitter %.2f matches ROUGHNESS_FLOOR" % [fl, hi, lo, jitter])
		for m_val: float in [0.0, 0.25, 0.5, 0.75, 1.0]:
			for n3_val: float in [-0.25, 0.0, 0.5, 1.0]:
				var evaluated := maxf(fl, lerpf(hi, lo, m_val) + n3_val * jitter)
				_check(evaluated >= EXPECTED_FLOOR - 1e-6 and evaluated <= 0.90,
					"Iron roughness %.4f at m=%.2f n3=%.2f out of [0.54, 0.90]" % [evaluated, m_val, n3_val])

	var ice_re := RegEx.create_from_string("rough\\s*=\\s*max\\(([0-9.]+),\\s*mix\\(([0-9.]+),\\s*([0-9.]+),\\s*ice\\)\\);")
	var ice_m := ice_re.search(ice)
	_check(ice_m != null, "Ice (kind 3) enforces guarded roughness floor expression")
	if ice_m != null:
		var fl := float(ice_m.get_string(1))
		var hi := float(ice_m.get_string(2))
		var lo := float(ice_m.get_string(3))
		_check(is_equal_approx(fl, WR.ROUGHNESS_FLOOR) and is_equal_approx(lo, WR.ROUGHNESS_FLOOR) and hi > lo,
			"Ice roughness floor %.2f / mix(%.2f, %.2f) matches ROUGHNESS_FLOOR" % [fl, hi, lo])
		for ice_val: float in [0.0, 0.25, 0.5, 0.75, 1.0]:
			var evaluated := maxf(fl, lerpf(hi, lo, ice_val))
			_check(evaluated >= EXPECTED_FLOOR - 1e-6 and evaluated <= 0.85,
				"Ice roughness %.4f at ice=%.2f out of [0.54, 0.85]" % [evaluated, ice_val])

	_check(is_equal_approx(float(WR.V2_FRESH.get("ice", 0.0)), 0.7) and is_equal_approx(float(WR.V2_FRESH.get("crystal", 0.0)), 0.7),
		"V2_FRESH preserves 0.7 scale on ice and crystal")
	_check(clean.contains("ALBEDO = a * mix(key_k, metal_spec_k, metal);"), "ROCK_SHADER preserves key_k and metal_spec_k")
	_check(clean.contains("SPECULAR = (kind == 3 || kind == 4 ? 0.5 : (kind == 1 ? 0.45 : (kind == 2 ? 0.08 : 0.12))) * spec_k;"),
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


static func _smoothstep(e0: float, e1: float, x: float) -> float:
	var t := clampf((x - e0) / (e1 - e0), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


# Evaluates ROCK_SHADER's diffuse albedo luminance, Iron metallic, Ice pale cover and Comet vent share over a loaded mesh.
static func _eval_mesh_look(colors: PackedColorArray, kind: String) -> Dictionary:
	var K: Dictionary = WR.KINDS[kind]
	var base: Vector3 = K["base"]
	var fresh: Vector3 = WR.fresh_of(kind)
	var k_id := int(K["k"])
	var n := colors.size()
	var n1 := 0.5
	var n2 := 0.5
	var n3 := 0.5
	var base_scale := (0.78 + 0.45 * n1) * (0.86 + 0.28 * n2)
	var fr_n1 := _smoothstep(0.62, 0.8, n1) * 0.25
	var iron_n2 := _smoothstep(0.7, 0.8, n2) * 0.2
	var ice_n1 := _smoothstep(0.7, 0.82, n1) * 0.3
	var comet_n1 := _smoothstep(0.56, 0.78, 0.7)
	var lum_sum := 0.0
	var met_sum := 0.0
	var pale_cnt := 0
	var vent_sum := 0.0
	for i in n:
		var c := colors[i]
		var cav := c.r
		var facet := c.b
		var patchv := c.a
		var fr := clampf(facet * 0.8 + fr_n1, 0.0, 1.0)
		var a := base * lerpf(0.72, 1.25, patchv) * base_scale
		if k_id == 0:
			a = a.lerp(fresh * (0.85 + 0.3 * n2), _smoothstep(0.35, 0.95, fr) * 0.75)
			a *= lerpf(0.7, 1.0, _smoothstep(0.05, 0.3, facet))
		elif k_id == 1:
			var m := clampf(_smoothstep(0.66, 0.95, fr) + iron_n2, 0.0, 1.0)
			a = a.lerp(fresh * (0.9 + 0.2 * n3), m)
			met_sum += lerpf(0.12, 0.88, m)
		elif k_id == 2:
			a = a.lerp(fresh, _smoothstep(0.6, 0.98, fr) * 0.55)
		elif k_id == 3:
			var frost := clampf(_smoothstep(0.06, 0.3, facet) * (0.7 + 0.3 * n1), 0.0, 1.0)
			a = a.lerp(fresh * (0.6 + 0.2 * n2), frost * 0.85)
			var ice := clampf(_smoothstep(0.5, 0.95, fr) + ice_n1, 0.0, 1.0)
			ice *= ice
			a = a.lerp(fresh * (0.85 + 0.25 * n2), ice)
			if frost > 0.5:
				pale_cnt += 1
		else:
			var ice := comet_n1 * _smoothstep(0.12, 0.45, facet)
			a = (a * 0.62).lerp(fresh * (0.55 + 0.2 * n2), ice * 0.8)
			vent_sum += 1.0 - _smoothstep(0.02, 0.1, facet)
		a *= lerpf(0.4, 1.0, cav)
		lum_sum += 0.2126 * a.x + 0.7152 * a.y + 0.0722 * a.z
	var inv_n := 1.0 / float(maxi(n, 1))
	return {"lum": lum_sum * inv_n, "metal": met_sum * inv_n, "pale": float(pale_cnt) * inv_n, "vent": vent_sum * inv_n}


func _check_library_channels_and_brightness() -> void:
	# 1. All 24 slab/shard/rubble meshes (12 high + 12 _lo) must pass rock_scan_check.gd's exact facet bounds.
	var mesh_colors := {}
	for base: String in ALL_LIBRARY_BASES:
		for suf: String in ["", "_lo"]:
			var nm := base + suf
			var m := WR.mesh(nm)
			var colors: PackedColorArray = m.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
			mesh_colors[nm] = colors
			var b := PackedFloat32Array()
			b.resize(colors.size())
			for i in colors.size():
				b[i] = colors[i].b
			_check(b.size() > 0, "%s normalized library mesh carries COLOR_0" % nm)
			if b.size() == 0:
				continue
			b.sort()
			var spread := b[int(b.size() * 0.98)] - b[int(b.size() * 0.02)]
			var mean := 0.0
			var low := 0
			var high := 0
			for v in b:
				mean += v
				if v < 0.16: low += 1
				if v > 0.66: high += 1
			mean /= b.size()
			var lo_share := float(low) / b.size()
			var hi_share := float(high) / b.size()
			var tail_min := 0.1 if suf == "_lo" else 0.18
			_check(spread >= MIN_FACET_RANGE and mean >= 0.3 and mean <= 0.52
				and lo_share >= tail_min and lo_share <= 0.42
				and hi_share >= tail_min and hi_share <= 0.38,
				"%s facet bounds fail (spr=%.2f mean=%.2f <0.16=%.2f >0.66=%.2f)" % [nm, spread, mean, lo_share, hi_share])

	# 2. Brightness, Iron metallic, Ice pale cover and Comet vent parity against each biome's own scans.
	for scan_nm in WR.scan_names():
		var s := str(scan_nm)
		mesh_colors[s] = WR.mesh(s).surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	for kind: String in WR.KINDS:
		var scans := WR.scan_names_for(kind)
		var scan_lum := 0.0
		var scan_met := 0.0
		var scan_pale := 0.0
		var scan_vent := 0.0
		for snm in scans:
			var r := _eval_mesh_look(mesh_colors[str(snm)], kind)
			scan_lum += float(r["lum"])
			scan_met += float(r["metal"])
			scan_pale += float(r["pale"])
			scan_vent += float(r["vent"])
		var sn := float(maxi(scans.size(), 1))
		scan_lum /= sn; scan_met /= sn; scan_pale /= sn; scan_vent /= sn
		for entry in WR.names_for(kind):
			var nm := str(entry)
			if nm.begins_with("scan_"):
				continue
			var r := _eval_mesh_look(mesh_colors[nm], kind)
			var ratio := float(r["lum"]) / maxf(scan_lum, 1e-6)
			_check(ratio >= 0.85 and ratio <= 1.15, "%s %s brightness ratio %.2fx vs scans (want 0.85..1.15)" % [kind, nm, ratio])
			if kind == "iron":
				_check(absf(float(r["metal"]) - scan_met) <= 0.03,
					"iron %s mean metallic %.3f drifts from scans %.3f" % [nm, float(r["metal"]), scan_met])
			elif kind == "ice":
				_check(float(r["pale"]) >= 0.55 and absf(float(r["pale"]) - scan_pale) <= 0.12,
					"ice %s pale frost cover %.2f drifts from scans %.2f" % [nm, float(r["pale"]), scan_pale])
			elif kind == "crystal":
				_check(absf(float(r["vent"]) - scan_vent) <= 0.04,
					"crystal %s vent share %.3f drifts from scans %.3f" % [nm, float(r["vent"]), scan_vent])


func _check_pool_caching() -> void:
	WR.clear_static()
	var probes_before := WR._pool_probe_count
	for kind: String in WR.KINDS:
		WR.scan_names_for(kind)
		WR.names_for(kind)
	var probes_after_warm := WR._pool_probe_count
	_check(probes_after_warm > probes_before, "initial names_for() probes belt mesh pairs once (%d -> %d)" % [probes_before, probes_after_warm])
	for _rep in 100:
		for kind: String in WR.KINDS:
			WR.scan_names_for(kind)
			WR.names_for(kind)
	_check(WR._pool_probe_count == probes_after_warm,
		"repeat names_for()/scan_names_for() calls hit zero filesystem probes (before=%d after=%d)" % [probes_after_warm, WR._pool_probe_count])
	# Returned arrays must be defensive copies so caller mutation never corrupts the cache.
	var belt_copy := WR.names_for("stone")
	var orig_belt_size := belt_copy.size()
	belt_copy.append("moonlet_00")
	_check(WR.names_for("stone").size() == orig_belt_size and not WR.names_for("stone").has("moonlet_00"),
		"mutating returned names_for() array does not corrupt cached pool")
	var scan_copy := WR.scan_names_for("stone")
	var orig_scan_size := scan_copy.size()
	scan_copy.append("slab_00")
	_check(WR.scan_names_for("stone").size() == orig_scan_size and not WR.scan_names_for("stone").has("slab_00"),
		"mutating returned scan_names_for() array does not corrupt cached pool")
	# Cache key must respect VS_PLANET_REMIX=0 without colliding with the scan pool.
	var had_remix := OS.has_environment("VS_PLANET_REMIX")
	var prev_remix := OS.get_environment("VS_PLANET_REMIX")
	OS.set_environment("VS_PLANET_REMIX", "0")
	var legacy_pool := WR.names_for("stone")
	_check(not legacy_pool.is_empty() and not legacy_pool.any(func(nm): return str(nm).begins_with("scan_")),
		"VS_PLANET_REMIX=0 uses distinct cache key without returning scan names")
	if had_remix:
		OS.set_environment("VS_PLANET_REMIX", prev_remix)
	else:
		OS.unset_environment("VS_PLANET_REMIX")
	_check(WR.names_for("stone").any(func(nm): return str(nm).begins_with("scan_")),
		"restoring VS_PLANET_REMIX returns cached scan+belt pool cleanly")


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
			# Blocker 3: raw AABB aspect on both full and _lo must stay >= DRAWN_ASPECT (0.32) for board.gd depth fragments.
			for suf: String in ["", "_lo"]:
				var box := WR.mesh(nm + suf).get_aabb().size
				var aspect := minf(box.x, minf(box.y, box.z)) / maxf(box.x, maxf(box.y, box.z))
				_check(aspect >= WR.DRAWN_ASPECT, "%s %s raw aspect %.3f is below DRAWN_ASPECT %.2f" % [kind, nm + suf, aspect, WR.DRAWN_ASPECT])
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
	_check(not WR.names_for("iron").has("slab_01") and not WR.names_for("iron").has("slab_02"),
		"iron belt excludes flat slab_01/slab_02 (< 0.32 raw aspect)")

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

	# MultiMesh grouping across mixed scan + slab/shard/rubble shapes plus dust-size (<1.5) _lo swap, zero fallbacks.
	var batch := WR.Batch.new()
	var mat := WR.material("stone", {"haze_max": 0.0})
	var sample_meshes: Array[String] = ["scan_01_lo", "slab_00_lo", "shard_00_lo", "rubble_00_lo"]
	for i in sample_meshes.size():
		var nm: String = sample_meshes[i]
		for j in 2:
			var xf := Transform3D(Basis.from_scale(Vector3.ONE * 3.0), Vector3(float(i * 10 + j * 4), 0.0, 0.0))
			batch.add(nm, mat, true, xf, Vector3.UP, 0.02, 0.1 + 0.05 * float(i * 2 + j))
	# Sub-1.5 full library rock swaps to its _lo mesh cleanly.
	batch.add("slab_00", mat, false, Transform3D(Basis.from_scale(Vector3.ONE * 1.1), Vector3(-10.0, 0.0, 0.0)), Vector3.UP, 0.02, 0.42)
	var dust_group_meshes := batch.groups.values().map(func(g: Dictionary) -> String: return str(g["mesh"]))
	_check(not dust_group_meshes.has("slab_00") and dust_group_meshes.has("slab_00_lo"),
		"sub-1.5m full library slab swaps to slab_00_lo in Batch.add")
	var host := Node3D.new()
	root.add_child(host)
	var mesh_loader := func(nm: String) -> Mesh: return WR.mesh(nm)
	var placed := batch.build(host, mesh_loader)
	_check(placed == 9 and batch.groups.size() == 5 and host.get_child_count() == 5,
		"Batch groups 9 mixed belt instances cleanly into 5 MultiMesh batches (placed=%d groups=%d nodes=%d)" % [placed, batch.groups.size(), host.get_child_count()])
	_check(WR.fallbacks.is_empty(), "zero fallback spheres while loading mixed scan/slab/shard/rubble meshes (%s)" % str(WR.fallbacks))
	host.free()


func _run() -> void:
	_check_shader_roughness()
	_check_pool_caching()
	_check_belt_variety_and_determinism()
	_check_library_channels_and_brightness()
	WR.clear_static()
	print("rock_roughness_variety_check: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(1 if failures > 0 else 0)
