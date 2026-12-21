extends SceneTree
## Issue 4192. Exercise the actual loader flags, light rig, plate packing and breach receipt headless.
const GUARD := preload("res://tools/ci/check_guard.gd")
const SV := preload("res://render/ship_view.gd")
const BOARD := preload("res://render/board.gd")
const LOOK := preload("res://render/look.gd")
const CAM := preload("res://render/camera_rig.gd")
const PLATES := preload("res://ui/battle/ship_plate_layer.gd")
const BENCH := preload("res://bench/perf_24ship_5a.gd")
const WORK := preload("res://bench/perf_24ship_workload.gd")
const RECEIPT := preload("res://bench/perf_24ship_receipt.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const TARGET_CARD := preload("res://ui/battle/target_card.gd")
const WING := preload("res://render/squadron_wing.gd")

var failures := 0


class ProbeLoader extends ResourceFormatLoader:
	func _get_recognized_extensions() -> PackedStringArray:
		return PackedStringArray(["phase5e"])

	func _exists(_path: String) -> bool:
		return true

	func _load(_path: String, _original: String, sub_threads: bool, _cache: int) -> Variant:
		var probe := Resource.new()
		probe.resource_name = "nested" if sub_threads else "single"
		return probe


class Hero extends RefCounted:
	var damage_revision := 2
	var busy := false

	func damage_pending() -> bool:
		return busy


class Fleet extends RefCounted:
	var ships := {}
	var pieces := {}

	func ship(id):
		return ships.get(id)

	func wreck_pieces(id) -> int:
		return int(pieces.get(id, 0))


class Victim extends Object:
	var dead := true


func _init() -> void:
	GUARD.arm(self, "phase5e_shadow_load_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL ", what)


func _run() -> void:
	_loads()
	_shadows()
	_plates()
	_breach()
	_hardening_4209()
	SV.clear_static()
	STATIC_CACHES.clear_all()
	print("phase5e_shadow_load_check failures=%d" % failures)
	quit(1 if failures else 0)


func _loads() -> void:
	var loader := ProbeLoader.new()
	ResourceLoader.add_resource_format_loader(loader, true)
	var board := BOARD.new()
	var paths := []
	for i in 14:
		paths.append("user://ship%d.phase5e" % i)
	var started := SV.prefetch_ship_scenes(paths)
	board._request_terrain("user://terrain.phase5e")
	check(started.size() == paths.size() and board._terrain_loads.size() == 1, "fleet and terrain queued together")
	for path in started:
		var res := SV.collect_prefetched(path)
		check(res != null and res.resource_name == "single", "nested ship load " + path)
	for path in board._terrain_loads:
		var res := ResourceLoader.load_threaded_get(path)
		check(res != null and res.resource_name == "single", "nested terrain load")
	board._terrain_loads.clear()
	board.free()
	ResourceLoader.remove_resource_format_loader(loader)


func _shadows() -> void:
	var stage := Node3D.new()
	root.add_child(stage)
	var cam := CAM.new()
	var key := DirectionalLight3D.new()
	var disc := OmniLight3D.new()
	stage.add_child(cam)
	stage.add_child(key)
	stage.add_child(disc)
	cam.current = true
	LOOK.v2_force = 1
	LOOK.apply(Environment.new(), key, null, {"rim": false})
	LOOK.landmark_rig(key, {"kind": "deadstar", "disc": disc})
	var dk := stage.get_node("LookDiscKey") as DirectionalLight3D
	for light: DirectionalLight3D in [key, dk]:
		check(is_equal_approx(light.directional_shadow_split_1, 0.10)
			and is_equal_approx(light.directional_shadow_split_2, 0.20)
			and is_equal_approx(light.directional_shadow_split_3, 0.48)
			and is_equal_approx(light.directional_shadow_fade_start, 0.95), "close split coverage " + light.name)
	# Issue 4209: hysteresis around 130 (enter 2-split at >= 134.0, return to 4-split at <= 126.0).
	var zoom_steps := [
		[26.0, true], [60.0, true], [126.0, true], [130.0, true], [133.9, true],
		[134.0, false], [170.0, false], [133.9, false], [130.0, false], [126.1, false],
		[126.0, true], [60.0, true],
	]
	for step in zoom_steps:
		var radius: float = step[0]
		var close: bool = step[1]
		cam.r = radius
		cam.snap()
		var mode := DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if close else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		key.directional_shadow_max_distance = LOOK.shadow_reach(cam.r, 150.0)
		LOOK.apply_shadow_zoom(key, cam.r, false)
		dk.call("_process", 0.0)
		for light: DirectionalLight3D in [key, dk]:
			check(light.directional_shadow_mode == mode and light.directional_shadow_blend_splits == close
				and is_equal_approx(light.directional_shadow_split_1, 0.10 if close else 0.45)
				and is_equal_approx(light.directional_shadow_max_distance, cam.r + 162.0),
				"%s zoom %.1f" % [light.name, cam.r])
	# look_disc_key uses cam.eased_radius() (not raw unsnapped cam.r), and skips _process when hidden or V2 off.
	cam.r = 170.0   # unsnapped: eased_radius() is still 60.0
	dk.call("_process", 0.0)
	check(dk.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS, "disc key uses eased_radius")
	cam.snap()
	var saved_dist := dk.directional_shadow_max_distance
	key.directional_shadow_max_distance = 555.0
	dk.visible = false
	dk.call("_process", 0.0)
	check(is_equal_approx(dk.directional_shadow_max_distance, saved_dist)
		and dk.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS, "hidden disc key skips _process")
	dk.visible = true
	LOOK.v2_force = 0
	dk.call("_process", 0.0)
	check(is_equal_approx(dk.directional_shadow_max_distance, saved_dist)
		and dk.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS, "V2-off disc key skips _process")
	LOOK.v2_force = 1
	dk.call("_process", 0.0)
	check(is_equal_approx(dk.directional_shadow_max_distance, 555.0)
		and dk.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, "V2-on visible disc key updates")
	LOOK.apply_shadow_zoom(key, 26.0, true)
	check(key.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, "low stays at two")
	LOOK.landmark_rig(key, {"kind": "deadstar", "disc": disc, "quality": "low"})
	cam.r = 26.0
	cam.snap()
	dk.call("_process", 0.0)
	check(dk.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, "low disc stays at two")
	LOOK.v2_force = 0
	LOOK.apply_shadow_zoom(key, 60.0, false)
	check(not key.directional_shadow_blend_splits, "legacy close shadows remain unblended")
	LOOK.v2_force = -1
	stage.free()

	# Issue 4209: strike craft MeshInstance3D nodes disable shadow casting.
	var wing := WING.new()
	root.add_child(wing)
	wing.setup("sunward", "fighter", 3.84, 3)
	var craft_meshes := 0
	var craft_shadows_off := 0
	for c_node in wing.craft:
		for mi in (c_node as Node).find_children("*", "MeshInstance3D", true, false):
			craft_meshes += 1
			if (mi as MeshInstance3D).cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				craft_shadows_off += 1
	check(craft_meshes >= 3 and craft_shadows_off == craft_meshes,
		"strike craft meshes have cast_shadow OFF (%d/%d)" % [craft_shadows_off, craft_meshes])
	wing.free()

	var ship := SV.new()
	ship.hull_pivot = Node3D.new()
	ship.add_child(ship.hull_pivot)
	ship.hull = Node3D.new()
	ship.hull_pivot.add_child(ship.hull)
	var bell := MeshInstance3D.new()
	bell.name = "hp_eng_test"
	ship.hull.add_child(bell)
	ship._engines()
	check(ship.nozzle_glows.size() == 1 and not ship.engines.is_empty(), "engine fixtures")
	for glow in ship.nozzle_glows + ship.engines:
		check(glow.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "engine glow cannot cast")
	check(bell.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON, "solid bell keeps casting")
	ship.free()


func _plates() -> void:
	var layer := PLATES.new()
	root.add_child(layer)
	var sections: Array[Dictionary] = []
	var base := {"name": "Scout", "friend": true, "sections": sections, "hunter": false,
		"shield_max": 10.0, "generator_lost": false}
	var update := func(offset: float, full := false, priority := 0, growth := 0.0):
		var at := Vector2(400.0 + offset, 300.0)
		var box := Rect2(at - Vector2(30, 20), Vector2(60 + growth, 40))
		layer.set_ship_live("scout", at, base, false, false, false, false, 10.0, 1.0, -1,
			full, 170.0, 1.0, priority, box)
		layer.place([], Vector2(1280, 720), 1.0)
	update.call(0.0)
	for delta in [0.6, -0.9, 1.0, -1.0, 0.5, 1.0, 1.49]:
		update.call(delta)
	check(layer.layout_passes == 1 and layer.skipped_passes == 7, "steady sway skips packing")
	update.call(0.0, false, 0, 1.0)
	check(layer.layout_passes == 1, "small change in projected hull width skips packing")
	update.call(1.5)
	check(layer.layout_passes == 2, "cumulative pan triggers at the boundary")
	update.call(1.6, true, 2)
	update.call(1.6, true, 3)
	check(layer.layout_passes == 4, "hover and selection each repack immediately")
	update.call(40.0, true, 3)
	check(layer.layout_passes == 5, "camera move repacks immediately")
	update.call(40.0, true, 3, 2.0)
	check(layer.layout_passes == 6, "real hull resize repacks immediately")
	layer.free()


func _breach() -> void:
	var fleet := Fleet.new()
	var revisions := {}
	for id in 6:
		fleet.ships[id] = Hero.new()
		revisions[id] = 1
	fleet.ships[4].busy = true
	fleet.ships[5].damage_revision = 1
	var result := {"rebuilt": [], "breach_settled": false, "errors": []}
	var pending := WORK.pending(fleet, revisions.keys())
	check(not BENCH.breach_done(result, fleet, revisions, pending, 1000, 24_999_999), "fast frames cannot time out early")
	check(BENCH.breach_done(result, fleet, revisions, pending, 1001, 25_000_000)
		and not result.breach_settled and result.errors.size() == 1 and result.rebuilt == [0, 1, 2, 3],
		"timeout reports four completed heroes, excluding pending and unchanged")
	result.errors.clear()
	fleet.ships[4].busy = false
	fleet.ships[5].damage_revision = 2
	check(not BENCH.breach_done(result, fleet, revisions, [], RECEIPT.FRAMES.breach - 1, 26_000_000), "minimum trace length")
	check(BENCH.breach_done(result, fleet, revisions, [], RECEIPT.FRAMES.breach, 26_000_000)
		and result.breach_settled and result.rebuilt.size() == 6 and result.errors.is_empty(), "all six settled")


func _hardening_4209() -> void:
	# 1. target_card.gd is registered in static_caches.gd and clears _trait_cache on clear_all().
	check("res://ui/battle/target_card.gd" in STATIC_CACHES.SCRIPTS, "target_card registered in static_caches")
	TARGET_CARD._trait_cache["probe_4209"] = ImageTexture.new()
	STATIC_CACHES.clear_all()
	check(TARGET_CARD._trait_cache.is_empty(), "STATIC_CACHES.clear_all clears target_card._trait_cache")

	# 2. perf_24ship_5a teardown calls STATIC_CACHES.clear_all(), verifies real wreck_pieces(id), and supports 5F gate.
	TARGET_CARD._trait_cache["probe_bench_teardown"] = ImageTexture.new()
	BENCH.teardown_static_caches()
	check(TARGET_CARD._trait_cache.is_empty(), "perf_24ship_5a teardown clears all registered static caches")
	var fleet := Fleet.new()
	var v_zero := Victim.new()
	v_zero.set_meta("death_hidden", true)
	v_zero.set_meta("death_split_route", "cut")
	var v_none := Victim.new()
	v_none.set_meta("death_hidden", true)
	v_none.set_meta("death_split_route", "none")
	var v_real := Victim.new()
	v_real.set_meta("death_hidden", true)
	v_real.set_meta("death_split_route", "cut")
	fleet.ships["zero"] = v_zero
	fleet.ships["none"] = v_none
	fleet.ships["real"] = v_real
	fleet.pieces["zero"] = 0
	fleet.pieces["none"] = 2
	fleet.pieces["real"] = 2
	var split_res := {"splits": [], "errors": []}
	check(not BENCH.split_verified(split_res, fleet, "zero") and split_res.splits.is_empty(),
		"split_verified rejects 0 wreck_pieces even with death_hidden")
	check(not BENCH.split_verified(split_res, fleet, "none") and split_res.errors.size() == 1,
		"split_verified fails unexpected none fallback route")
	check(BENCH.split_verified(split_res, fleet, "real") and split_res.splits == ["real"],
		"split_verified accepts real wreck pieces")
	v_zero.free()
	v_none.free()
	v_real.free()

	var base_args := PackedStringArray(["--out", OS.get_temp_dir(), "--commit", "b".repeat(40),
		"--mode", "stress", "--resolution", "1920x1080", "--gate-5f"])
	var g_opts := RECEIPT.parse(base_args)
	check(bool(g_opts.get("gate-5f", false)), "RECEIPT.parse accepts --gate-5f flag")
	var g_off := RECEIPT.parse(base_args + PackedStringArray(["0"]))
	check(g_off.has("gate-5f") and not bool(g_off["gate-5f"]), "RECEIPT.parse accepts --gate-5f 0")
	var mk_report := func(gpu_p99: float, wall_p99: float, wall_max: float, misses: int, gated: bool) -> Dictionary:
		var phases := {}
		for phase in RECEIPT.FRAMES:
			var n: int = RECEIPT.FRAMES[phase]
			phases[phase] = {
				"frames": n, "elapsed_ms": float(n) * 10.0,
				"wall_ms": {"n": n, "p99": wall_p99, "max": wall_max, "gt33": 1 if wall_max > 33.33 else 0},
				"gpu_ms": {"n": n, "p99": gpu_p99, "max": gpu_p99},
				"render_cpu_ms": {"n": n, "p99": 2.0, "max": 2.0},
			}
		var rep := {"errors": [], "options": {"mode": "stress", "gate-5f": gated}, "units": 24,
			"rebuilt": [1, 2, 3, 4, 5, 6], "breach_settled": true, "waves": {},
			"deaths": [1, 2, 3, 4], "capital_deaths": 4, "splits": [1, 2, 3, 4],
			"late": {"count": 0, "names": []}, "bank_misses": misses,
			"workers": {"remaining": 0}, "phases": phases}
		for frame in WORK.WAVES:
			rep.waves[str(frame)] = 6
		return rep
	check(RECEIPT.verdict(mk_report.call(8.5, 14.0, 22.0, 0, true)) == 0, "5F gate passes within all budgets")
	check(RECEIPT.verdict(mk_report.call(8.5, 14.0, 22.0, 1, true)) != 0, "5F gate fails bank_misses > 0")
	check(RECEIPT.verdict(mk_report.call(11.0, 14.0, 22.0, 0, true)) != 0, "5F gate fails gpu p99 >= 11.0 ms")
	check(RECEIPT.verdict(mk_report.call(8.5, 16.6, 22.0, 0, true)) != 0, "5F gate fails wall p99 >= 16.6 ms")
	check(RECEIPT.verdict(mk_report.call(8.5, 14.0, 33.4, 0, true)) != 0, "5F gate fails frame > 33.3 ms")
	check(RECEIPT.verdict(mk_report.call(12.5, 20.0, 35.0, 2, false)) == 0, "non-gated receipt keeps existing pass behavior")

	# 3. ship_view.gd drain_build() completes draining worker tasks and frees detached instances cleanly.
	var out_box := [null]
	var done_flag := [false]
	var detached := Node3D.new()
	var tid := WorkerThreadPool.add_task(func() -> void:
		OS.delay_msec(35)
		out_box[0] = detached
		done_flag[0] = true)
	SV.retire_build([], [{"tid": tid, "out": out_box}])
	check(SV.retired_build_count() >= 1, "retired build task queued before drain")
	SV.drain_build()
	check(SV.retired_build_count() == 0 and done_flag[0] and not is_instance_valid(detached),
		"drain_build joins live worker task and frees detached instance cleanly")

	# 4. board.gd _exit_tree() guards invalid entries in _station_pending.
	var board := BOARD.new()
	root.add_child(board)
	var stale := Node3D.new()
	board._station_pending.append(stale)
	stale.free()
	root.remove_child(board)
	check(board._station_pending.is_empty(), "board._exit_tree tolerates already-freed _station_pending node")
	board.free()
