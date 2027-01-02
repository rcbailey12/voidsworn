extends SceneTree
# Issue 5389 (Wave A Motion 6): persistent faction scrap pool drifting from section breaks.
# Covers all 6 factions (Chorus reads as shell, not metal), Low (8) and High (24) caps with oldest
# fade-out, zero mid-fight loads, zero shared rng mutation, deterministic per-ship seeds, 0-300 ms
# ejection + 1.5-2.5 s settle into slow drift, small/dark/below Y=0/no dust/never on empty hex centre,
# Reduce Motion safety, and leak-free teardown across repeated battle cycles.

const GUARD := preload("res://tools/ci/check_guard.gd")
const WORLD := preload("res://world/world.gd")
const LIVING := preload("res://world/world_living.gd")
const SCRAP := preload("res://world/battle_scrap.gd")
const BL := preload("res://world/board_look.gd")
const FX := preload("res://fx/fx.gd")
const DEAD := preload("res://render/dead_wreck.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")

const FACTIONS := ["sunward", "meridian", "hullbreakers", "glasswrights", "eclipse", "chorus"]
const LEGACY_STEMS := {
	"voidsworn": "sunward",
	"hegemony": "meridian",
	"corsair": "hullbreakers",
	"ithar": "glasswrights",
	"deathless": "eclipse",
	"chorus": "chorus",
}


class _ErrorLogger extends Logger:
	var count := 0
	var lines: Array[String] = []
	func _log_error(_fn: String, _file: String, _line: int, code: String, why: String, _notify: bool,
			kind: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if kind == ERROR_TYPE_SCRIPT or kind == ERROR_TYPE_SHADER:
			count += 1
			lines.append(code + " " + why)


class _BoardStub extends Node3D:
	var ox := 0.0
	var oz := 0.0


var failures := 0
var _err_log := _ErrorLogger.new()


func _init() -> void:
	GUARD.arm(self, "battle_scrap_check", 120.0)
	OS.set_environment("VS_WORLD_PREVIEW", "1")
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if ok:
		print("  ok: ", msg)
	else:
		failures += 1
		printerr("  FAIL: ", msg)


static func _hw(q: float, r: float, ox := 0.0, oz := 0.0) -> Vector3:
	return Vector3(SCRAP.HEX_W * (q + r * 0.5) + ox, 0.0, 1.5 * SCRAP.HEX_S * r + oz)


func _make_ship(host: Node3D, fx: FX, sid: String, faction: String, at: Vector3) -> Node3D:
	var body := Node3D.new()
	body.name = "Ship_" + sid
	body.position = at
	host.add_child(body)
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(18.0, 3.0, 5.0)
	box.material = StandardMaterial3D.new()
	mi.mesh = box
	body.add_child(mi)
	fx.add_ship(sid, body, {"faction": faction, "cls": "Cruiser", "meshes": [mi], "shielded": false, "cut_on_arrival": false})
	return body


func _build_battle(factions: Array, quality := "max", reduce_motion := false, ox := 0.0, oz := 0.0, seed_v := 5389) -> Dictionary:
	var host := Node3D.new()
	root.add_child(host)
	var bd := _BoardStub.new()
	bd.name = "Board"
	bd.ox = ox
	bd.oz = oz
	host.add_child(bd)
	var fx := FX.new()
	fx.name = "GFx"
	host.add_child(fx)
	fx.manual = true
	fx.setup({"quality": quality, "seed": seed_v})
	fx.reduce_motion = reduce_motion
	var world := WORLD.new()
	world.name = "World"
	host.add_child(world)
	BL.set_look("cine", false)
	var units: Array = []
	for i in factions.size():
		units.append({"id": "u_%d" % i, "side": "player" if i % 2 == 0 else "enemy", "fac": str(factions[i]), "q": i - 2, "r": 0})
	var hw := func(q: float, r: float, y := 0.0) -> Vector3:
		var p := _hw(q, r, ox, oz)
		return Vector3(p.x, y, p.z)
	await world.build({"round": 1, "units": units, "terrain": {}, "map": {}},
		{"hex_world": hw, "quality": quality, "seed": seed_v, "fx": fx, "reduce_motion": reduce_motion})
	return {"host": host, "board": bd, "fx": fx, "world": world, "living": world._living, "scrap": world._living._battle_scrap}


func _active_slots(scrap: Node3D) -> Array:
	return scrap._slots.filter(func(s): return int(s["state"]) != 0)


func _visible_slots(scrap: Node3D) -> Array:
	return scrap._slots.filter(func(s): return (s["mi"] as MeshInstance3D).visible)


func _check_all_factions_materials_and_zero_midfight_loads() -> void:
	# Snapshot shared kit meshes before battle build to prove they are never mutated.
	var kit_snap := {}
	for fac in FACTIONS:
		var entries := LIVING.faction_wreck_pieces(fac)
		var surfs := []
		for e in entries:
			var m := e["mesh"] as Mesh
			for si in m.get_surface_count():
				var sm := m.surface_get_material(si) as StandardMaterial3D
				surfs.append([sm, sm.albedo_color, sm.metallic, sm.roughness, sm.detail_enabled, sm.has_meta(DEAD.META)])
		kit_snap[fac] = surfs

	var b := await _build_battle(FACTIONS, "max", false, 0.0, 0.0, 5389)
	var host: Node3D = b["host"]
	var fx: FX = b["fx"]
	var living = b["living"]
	var scrap = b["scrap"]
	_check(scrap != null and scrap.cap == SCRAP.CAP_HIGH and scrap.get_child_count() == SCRAP.CAP_HIGH,
		"open battle (zero debris hexes) pre-allocates fixed 24-slot BattleScrap pool")
	_check(living.get_node_or_null("DebrisDust") == null, "open battle adds zero debris dust nodes")

	# Verify shared kit meshes were NEVER mutated by BattleScrap cooling before clearing the cache.
	var mutated := 0
	for fac in FACTIONS:
		var entries := LIVING.faction_wreck_pieces(fac)
		var idx := 0
		for e in entries:
			var m := e["mesh"] as Mesh
			for si in m.get_surface_count():
				var sm := m.surface_get_material(si) as StandardMaterial3D
				if [sm, sm.albedo_color, sm.metallic, sm.roughness, sm.detail_enabled, sm.has_meta(DEAD.META)] != kit_snap[fac][idx]:
					mutated += 1
				idx += 1
	_check(mutated == 0, "shared faction_wreck_pieces() meshes remain completely unmodified (%d changed)" % mutated)

	# Clear LIVING._faction_wreck_cache AFTER battle build: every section break below MUST still succeed
	# with ZERO reloads into _faction_wreck_cache (proves zero mid-fight loads!).
	LIVING.clear_static()
	_check(LIVING._faction_wreck_cache.is_empty(), "pre-break check: static faction wreck cache cleared")

	var seen_factions := {}
	var all_counts_ok := true
	var all_mat_ok := true
	var chorus_shell_ok := false
	var chorus_surfaces := 0
	var distinct_meshes := {}
	for i in FACTIONS.size():
		var fac: String = FACTIONS[i]
		var sid := "ship_" + fac
		_make_ship(host, fx, sid, fac, _hw(float(i - 2), 0.0))
		var before_n: int = scrap.active_count()
		fx.section_break(sid, "prow")
		var added: int = scrap.active_count() - before_n
		if added < 2 or added > 3:
			all_counts_ok = false
		living._process(0.32)
		for s in _active_slots(scrap):
			var mi := s["mi"] as MeshInstance3D
			var wf := str(mi.get_meta("wreck_faction", ""))
			if wf != fac:
				continue
			seen_factions[wf] = int(seen_factions.get(wf, 0)) + 1
			distinct_meshes[wf + "|" + str(mi.get_meta("scrap_piece", ""))] = true
			var mesh := mi.mesh
			if mesh == null or mesh is PrimitiveMesh or mesh.get_surface_count() == 0:
				all_mat_ok = false
				continue
			if mi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF or not DEAD.is_dead(mi) or not mi.has_meta("wreck_piece"):
				all_mat_ok = false
			for si in mesh.get_surface_count():
				var m := mesh.surface_get_material(si) as StandardMaterial3D
				if m == null or not DEAD.is_dead_material(m):
					all_mat_ok = false
					continue
				var luma := DEAD.effective_luma(DEAD.texture_mean(m), m.albedo_color)
				if luma > DEAD.SCRAP_BAND.y + 1e-4 or m.emission_enabled or m.roughness < DEAD.ROUGHNESS - 1e-5 \
						or m.metallic_specular > DEAD.SPECULAR_MAX + 1e-5 or m.metallic > DEAD.metallic_cap(fac) + 1e-5:
					all_mat_ok = false
				if fac == "chorus":
					chorus_surfaces += 1
					if m.metallic == 0.0 and not m.emission_enabled and m.roughness >= DEAD.ROUGHNESS - 1e-5:
						chorus_shell_ok = true
					else:
						chorus_shell_ok = false
						all_mat_ok = false

	_check(LIVING._faction_wreck_cache.is_empty(),
		"ZERO mid-fight loads: static faction_wreck_cache stayed empty across all 6 faction section breaks")
	_check(seen_factions.size() == 6 and all_counts_ok,
		"all 6 factions spawn 2 to 3 authored pieces per section break (%s)" % str(seen_factions))
	_check(distinct_meshes.size() >= 12,
		"pieces span distinct authored silhouettes across factions (%d faction/piece pairs)" % distinct_meshes.size())
	_check(all_mat_ok and chorus_shell_ok and chorus_surfaces > 0,
		"all 6 factions stay dark/cold/shadowless/non-emissive and Chorus reads as non-metal shell (%d Chorus surfaces, metallic=0.0)" % chorus_surfaces)

	# Legacy stems resolve cleanly too (zero mid-fight loads)
	var res_before_stems := int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))
	var stem_ok := true
	for stem in LEGACY_STEMS:
		var got: int = scrap.spawn(stem, _hw(2.0, 1.0), Vector3.RIGHT, hash("stem_" + stem), 1)
		if got < 2 or got > 3:
			stem_ok = false
	var res_after_stems := int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))
	_check(stem_ok and LIVING._faction_wreck_cache.is_empty() and res_after_stems <= res_before_stems,
		"all 6 legacy stems resolve to preloaded factions with zero mid-fight loads or resource growth (%d->%d)" % [res_before_stems, res_after_stems])
	host.free()

	# Un-preloaded faction on a 2-faction battle returns 0 without loading mid-fight
	var b2 := await _build_battle(["sunward", "meridian"], "max", false, 0.0, 0.0, 5390)
	LIVING.clear_static()
	var unexpected: int = b2["living"].spawn_battle_scrap("chorus", Vector3.ZERO, Vector3.RIGHT, 777, 0)
	_check(unexpected == 0 and LIVING._faction_wreck_cache.is_empty(),
		"un-preloaded faction skips cleanly with zero mid-fight loads and never substitutes metal for Chorus")
	b2["host"].free()


func _check_timing_determinism_rng_and_hex_clearance() -> void:
	var ox := -43.3
	var oz := 22.5
	var b := await _build_battle(["sunward", "chorus"], "max", false, ox, oz, 5391)
	var host: Node3D = b["host"]
	var fx: FX = b["fx"]
	var living = b["living"]
	var scrap = b["scrap"]
	_make_ship(host, fx, "cruiser_a", "sunward", _hw(0.0, 0.0, ox, oz))

	var fx_rng0: int = fx.rng.state
	var liv_rng0: int = living.rng.state
	var strike_rng0: int = living._strike_rng.state
	var spawned: int = living.spawn_battle_scrap("sunward", _hw(0.0, 0.0, ox, oz) + Vector3(2.0, 1.0, 0.5), Vector3(1.0, 0.1, 0.4), hash("cruiser_a"), 2, 1.0)
	_check(spawned >= 2 and spawned <= 3, "direct break spawns 2 to 3 pieces (got %d)" % spawned)
	_check(fx.rng.state == fx_rng0 and living.rng.state == liv_rng0 and living._strike_rng.state == strike_rng0,
		"spawn draws ZERO from fx.rng, world_living.rng, or _strike_rng")

	# Verify ejection timing window (0..300 ms) and settle window (1.5..2.5 s)
	var timing_ok := true
	var slots_a := _active_slots(scrap)
	for s in slots_a:
		var sd: Dictionary = s["d"]
		var dl := float(sd["delay"])
		var dur := float(sd["dur"])
		if dl < 0.0 or dl > SCRAP.EJECT_WINDOW_S + 1e-5 or dur < SCRAP.SETTLE_S.x - 1e-5 or dur > SCRAP.SETTLE_S.y + 1e-5:
			timing_ok = false
	_check(timing_ok, "all piece delays sit in 0..300 ms and settle durations sit in 1.5..2.5 s")

	# Fast ejection during 0..300 ms vs slow post-settle drift at 3.0..5.0 s
	var p0: Vector3 = (slots_a[0]["mi"] as MeshInstance3D).position
	living._process(0.30)
	_check(_visible_slots(scrap).size() == spawned, "all %d pieces visible after 300 ms ejection window" % spawned)
	var p_eject: Vector3 = (slots_a[0]["mi"] as MeshInstance3D).position
	var eject_speed := p0.distance_to(p_eject) / 0.30
	living._process(2.50)   # t = 2.80 s (settled)
	var p_settled: Vector3 = (slots_a[0]["mi"] as MeshInstance3D).position
	var b_settled: Basis = (slots_a[0]["mi"] as MeshInstance3D).basis
	living._process(2.00)   # t = 4.80 s (slow drift)
	var p_drift: Vector3 = (slots_a[0]["mi"] as MeshInstance3D).position
	var b_drift: Basis = (slots_a[0]["mi"] as MeshInstance3D).basis
	var drift_speed := p_settled.distance_to(p_drift) / 2.00
	_check(eject_speed > 3.0 * drift_speed and drift_speed > 0.001,
		"fast ejection (%.2f u/s) settles into gentle slow drift (%.3f u/s)" % [eject_speed, drift_speed])
	_check(not b_settled.is_equal_approx(b_drift), "settled scrap continues slow zero-g tumble")

	# Stay alive until battle end (t = 60s and t = 300s) and stay below Y=0 & clear of ALL hex centres!
	for q in range(-2, 3):
		for r in range(-1, 2):
			living.spawn_battle_scrap("chorus" if (q + r) % 2 == 0 else "sunward",
				_hw(float(q), float(r), ox, oz), Vector3(cos(float(q)), 0.0, sin(float(r))), hash("grid_%d_%d" % [q, r]), posmod(q + r, 3))
	var geometry_ok := true
	var worst_y := -99.0
	var worst_hex_clear := 999.0
	for step_dt in [3.0, 10.0, 60.0, 240.0]:
		living._process(step_dt)
		for s in _active_slots(scrap):
			var mi := s["mi"] as MeshInstance3D
			var sd: Dictionary = s["d"]
			var rad := float(sd["radius"])
			var sc := float(sd["scale"])
			var top_y := mi.position.y + rad
			var hc := SCRAP.nearest_hex_center(mi.position, Vector2(ox, oz))
			var xz_d := Vector2(mi.position.x - hc.x, mi.position.z - hc.z).length()
			worst_y = maxf(worst_y, top_y)
			worst_hex_clear = minf(worst_hex_clear, xz_d - rad)
			if top_y >= 0.0 or xz_d < SCRAP.HEX_CENTER_CLEAR + rad - 0.01 or sc > 0.78 + 1e-4 or not mi.visible:
				geometry_ok = false
	_check(geometry_ok,
		"all settled/drifting pieces stay small, visible through 313 s, below Y=0 (max top_y=%.2f) and clear of every hex centre (min clear=%.2f)" % [worst_y, worst_hex_clear])

	# Deterministic per-ship seed parity across two independent battles
	var b_det1 := await _build_battle(["sunward", "chorus"], "max", false, ox, oz, 5392)
	var b_det2 := await _build_battle(["sunward", "chorus"], "max", false, ox, oz, 5393)
	var n1: int = b_det1["living"].spawn_battle_scrap("chorus", _hw(1.0, -1.0, ox, oz), Vector3(0.7, 0.2, -0.7), hash("det_ship"), 1, 1.2)
	var n2: int = b_det2["living"].spawn_battle_scrap("chorus", _hw(1.0, -1.0, ox, oz), Vector3(0.7, 0.2, -0.7), hash("det_ship"), 1, 1.2)
	b_det1["living"]._process(3.0)
	b_det2["living"]._process(3.0)
	var det_same := n1 == n2
	for i in n1:
		var m1 := b_det1["scrap"]._slots[i]["mi"] as MeshInstance3D
		var m2 := b_det2["scrap"]._slots[i]["mi"] as MeshInstance3D
		if not m1.transform.is_equal_approx(m2.transform) or m1.get_meta("scrap_piece", "") != m2.get_meta("scrap_piece", ""):
			det_same = false
	_check(det_same, "identical per-ship seed + section produces bit-identical scrap poses across separate battles")
	b_det1["host"].free()
	b_det2["host"].free()
	host.free()


func _check_caps_and_oldest_fadeout() -> void:
	for row in [["max", SCRAP.CAP_HIGH], ["low", SCRAP.CAP_LOW]]:
		var q_name: String = row[0]
		var expect_cap: int = int(row[1])
		var b := await _build_battle(["sunward", "hullbreakers"], q_name, false, 0.0, 0.0, 5394)
		var living = b["living"]
		var scrap = b["scrap"]
		_check(scrap.cap == expect_cap and scrap.get_child_count() == expect_cap,
			"%s quality fixes pool size at %d MeshInstance3D nodes" % [q_name, expect_cap])

		# Fill past cap gradually (stepping between breaks so all slots are active and visible)
		var seq_before_evict := 0
		for k in expect_cap:
			living.spawn_battle_scrap("sunward" if k % 2 == 0 else "hullbreakers",
				_hw(float(k % 3 - 1), float(k / 3 - 1)), Vector3.RIGHT, hash("cap_%s_%d" % [q_name, k]), k % 3)
			living._process(0.35)
			if scrap.active_count() == expect_cap:
				seq_before_evict = int(scrap._slots[0]["d"]["seq"])
				break
		_check(scrap.active_count() == expect_cap and _visible_slots(scrap).size() == expect_cap,
			"%s quality reaches full %d active/visible pieces" % [q_name, expect_cap])

		# One more break overflows cap: oldest slots fade out smoothly rather than popping or exceeding cap
		var added: int = living.spawn_battle_scrap("hullbreakers", _hw(0.0, 0.0), Vector3.FORWARD, hash("overflow_" + q_name), 2)
		_check(scrap.fading_count() == added and scrap.active_count() == expect_cap and scrap.get_child_count() == expect_cap,
			"%s overflow marks %d oldest slots as fading while keeping pool fixed at %d" % [q_name, added, expect_cap])
		living._process(SCRAP.FADE_OUT_S * 0.5)
		var mid_fade_ok: bool = int(scrap.fading_count()) == added
		for s in scrap._slots:
			if int(s["state"]) == 2:
				var tr := (s["mi"] as MeshInstance3D).transparency
				if tr <= 0.05 or tr >= 0.95:
					mid_fade_ok = false
		_check(mid_fade_ok, "%s oldest slots visibly fade out halfway (0 < transparency < 1)" % q_name)
		living._process(SCRAP.FADE_OUT_S * 0.75)
		var post_fade_ok: bool = int(scrap.fading_count()) == 0 and int(scrap.active_count()) == expect_cap
		var newest_replaced := int(scrap._slots[0]["d"]["seq"]) > seq_before_evict
		for s in scrap._slots:
			if (s["mi"] as MeshInstance3D).transparency != 0.0:
				post_fade_ok = false
		_check(post_fade_ok and newest_replaced,
			"%s fade-out completes cleanly and replaces oldest slot with newest break (transparency reset to 0)" % q_name)

		# Burst stress test: 16 rapid breaks in one frame stay strictly capped with zero allocations
		for k in 16:
			living.spawn_battle_scrap("sunward", _hw(0.0, 0.0), Vector3.LEFT, hash("burst_%d" % k), k % 3)
		_check(scrap.get_child_count() == expect_cap and scrap.active_count() <= expect_cap,
			"%s simultaneous burst stays strictly capped at %d nodes" % [q_name, expect_cap])
		b["host"].free()


func _check_reduce_motion_and_standalone_fx() -> void:
	# 1. Spawn under Reduce Motion ON: pieces sit calmly at rest below Y=0 with zero motion or spin
	var b := await _build_battle(["glasswrights", "eclipse"], "max", true, 0.0, 0.0, 5395)
	var living = b["living"]
	var scrap = b["scrap"]
	var n: int = living.spawn_battle_scrap("glasswrights", _hw(0.0, 0.0), Vector3.RIGHT, hash("rm_ship"), 1)
	var xfs0 := []
	var calm_rest_ok := n >= 2
	for s in _active_slots(scrap):
		var mi := s["mi"] as MeshInstance3D
		xfs0.append(mi.transform)
		var rad := float((s["d"] as Dictionary)["radius"])
		var hc := SCRAP.nearest_hex_center(mi.position, Vector2.ZERO)
		if not mi.visible or mi.position.y + rad >= 0.0 or Vector2(mi.position.x - hc.x, mi.position.z - hc.z).length() < SCRAP.HEX_CENTER_CLEAR + rad - 0.01:
			calm_rest_ok = false
	living._process(0.25)
	living._process(2.50)
	var still_ok := true
	var act := _active_slots(scrap)
	for i in act.size():
		if not (act[i]["mi"] as MeshInstance3D).transform.is_equal_approx(xfs0[i]):
			still_ok = false
	_check(calm_rest_ok and still_ok, "Reduce Motion on at start places scrap calmly below Y=0 with zero flight, drift or spin")
	b["host"].free()

	# 2. Toggle Reduce Motion ON mid-ejection: freezes immediately at rest pose; toggling OFF resumes smoothly
	var b2 := await _build_battle(["eclipse", "meridian"], "max", false, 0.0, 0.0, 5396)
	var w2: WORLD = b2["world"]
	var fx2: FX = b2["fx"]
	var liv2 = b2["living"]
	var sc2 = b2["scrap"]
	liv2.spawn_battle_scrap("eclipse", _hw(0.0, 0.0), Vector3.FORWARD, hash("toggle_ship"), 0)
	liv2._process(0.15)
	w2.set_sky_accessibility(true, false, 0.15)
	fx2.reduce_motion = true
	var frozen := []
	for s in _active_slots(sc2):
		frozen.append((s["mi"] as MeshInstance3D).transform)
	liv2._process(1.0)
	liv2._process(2.0)
	var froze_ok := true
	var act2 := _active_slots(sc2)
	for i in act2.size():
		if not (act2[i]["mi"] as MeshInstance3D).transform.is_equal_approx(frozen[i]):
			froze_ok = false
	_check(froze_ok, "toggling Reduce Motion on mid-ejection settles and freezes every piece cleanly")
	w2.set_sky_accessibility(false, false, 3.15)
	fx2.reduce_motion = false
	liv2._process(0.016)
	var resumed_smooth := true
	for i in act2.size():
		if (act2[i]["mi"] as MeshInstance3D).position.distance_to((frozen[i] as Transform3D).origin) > 0.05:
			resumed_smooth = false
	_check(resumed_smooth, "toggling Reduce Motion back off resumes smooth drift with zero position snap")
	b2["host"].free()

	# 3. Standalone FX (no World sibling) cleanly no-ops on section_break
	var solo_host := Node3D.new()
	root.add_child(solo_host)
	var solo_fx := FX.new()
	solo_host.add_child(solo_fx)
	solo_fx.manual = true
	solo_fx.setup({"quality": "high", "seed": 5397})
	_make_ship(solo_host, solo_fx, "solo", "sunward", Vector3.ZERO)
	solo_fx.step(1.0 / 60.0)
	solo_fx.section_break("solo", "mid")
	_check(true, "standalone FX without World completes section_break without error")
	solo_fx.release(false)
	solo_host.free()


func _check_teardown_and_zero_leaks() -> void:
	var pairs := [
		["sunward", "hullbreakers", 6001],
		["chorus", "glasswrights", 6002],
		["eclipse", "meridian", 6003],
		["sunward", "chorus", 6004],
	]
	var children_2 := 0
	var nodes_2 := 0
	var orphans_2 := 0
	var rs_2 := 0
	var res_2 := 0
	for ci in pairs.size():
		var pair: Array = pairs[ci]
		var b := await _build_battle([pair[0], pair[1]], "max", false, 0.0, 0.0, int(pair[2]))
		for k in 10:
			b["living"].spawn_battle_scrap(str(pair[k % 2]), _hw(float(k % 3 - 1), 0.0), Vector3.RIGHT, hash("leak_%d_%d" % [ci, k]), k % 3)
			b["living"]._process(0.25)
		b["living"]._process(1.0)
		b["fx"].release(false)
		b["host"].free()
		await process_frame
		await process_frame
		if ci == 1:
			children_2 = root.get_child_count()
			nodes_2 = int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
			orphans_2 = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
			rs_2 = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME))
			res_2 = int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))
	var children_4 := root.get_child_count()
	var nodes_4 := int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT))
	var orphans_4 := int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	var rs_4 := int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME))
	var res_4 := int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT))
	_check(children_4 == children_2 and nodes_4 <= nodes_2 and orphans_2 == 0 and orphans_4 == 0,
		"repeated battle cycles leak zero nodes or orphans (nodes %d->%d, orphans %d->%d)" % [nodes_2, nodes_4, orphans_2, orphans_4])
	_check(rs_4 <= rs_2 and res_4 <= res_2,
		"repeated battle cycles leak zero RenderingServer objects or resources (rs %d->%d, res %d->%d)" % [rs_2, rs_4, res_2, res_4])


func _run() -> void:
	OS.add_logger(_err_log)
	await _check_all_factions_materials_and_zero_midfight_loads()
	await _check_timing_determinism_rng_and_hex_clearance()
	await _check_caps_and_oldest_fadeout()
	await _check_reduce_motion_and_standalone_fx()
	await _check_teardown_and_zero_leaks()
	FX.drain_retired()
	STATIC_CACHES.clear_all()
	OS.remove_logger(_err_log)
	_check(_err_log.count == 0, "zero script or shader errors (%d: %s)" % [_err_log.count, "; ".join(_err_log.lines)])
	print("battle_scrap_check: ", "PASS" if failures == 0 else "FAIL (%d)" % failures)
	quit(0 if failures == 0 else 1)
