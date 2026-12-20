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

	func ship(id: int) -> Hero:
		return ships[id]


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
	SV.clear_static()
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
	for radius in [26.0, 60.0, 129.9, 130.0, 170.0, 26.0]:
		cam.r = radius
		var close := cam.r < 130.0
		var mode := DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if close else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		key.directional_shadow_max_distance = LOOK.shadow_reach(cam.r, 150.0)
		LOOK.apply_shadow_zoom(key, cam.r, false)
		dk.call("_process", 0.0)
		for light: DirectionalLight3D in [key, dk]:
			check(light.directional_shadow_mode == mode and light.directional_shadow_blend_splits == close
				and is_equal_approx(light.directional_shadow_split_1, 0.10 if close else 0.45)
				and is_equal_approx(light.directional_shadow_max_distance, cam.r + 162.0),
				"%s zoom %.1f" % [light.name, cam.r])
	LOOK.apply_shadow_zoom(key, 26.0, true)
	check(key.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, "low stays at two")
	LOOK.landmark_rig(key, {"kind": "deadstar", "disc": disc, "quality": "low"})
	dk.call("_process", 0.0)
	check(dk.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, "low disc stays at two")
	LOOK.v2_force = 0
	LOOK.apply_shadow_zoom(key, 60.0, false)
	check(not key.directional_shadow_blend_splits, "legacy close shadows remain unblended")
	LOOK.v2_force = -1
	stage.free()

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
