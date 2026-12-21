extends SceneTree
## Issue 4195. Exercise live battle paths and count expensive work independently of CI machine speed.
const GUARD := preload("res://tools/ci/check_guard.gd")
const PROPS := preload("res://assets/ships/a4_props.gd")
const FX_SHIP := preload("res://fx/fx_ship.gd")
const BREACH := preload("res://fx/fx_breach.gd")
const BATTLE := preload("res://scenes/battle/battle.tscn")
const LOOK := preload("res://render/look.gd")
const SV := preload("res://render/ship_view.gd")
const OUTSIDE := Vector2(-10, -10)
const N := 24
var failures := 0


class PropLoader extends ResourceFormatLoader:
	func _get_recognized_extensions() -> PackedStringArray:
		return PackedStringArray(["scn", "beacon"])

	func _exists(_path: String) -> bool:
		return true

	func _load(_path: String, _original: String, sub_threads: bool, _cache: int) -> Variant:
		var probe := Resource.new()
		probe.resource_name = "nested" if sub_threads else "single"
		return probe


class PoolProbe extends RefCounted:
	var live := false

	func add_task(task: Callable, high_priority := false, description := "") -> int:
		live = task.get_method() == &"rebuild" and task.get_bound_arguments_count() == 2 \
			and high_priority and description == "breach rebuild"
		return 42


func _init() -> void:
	GUARD.arm(self, "phase5eb_perf_check")
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL ", message)


func _run() -> void:
	_props()
	var pool := PoolProbe.new()
	_check(FX_SHIP._submit_breach(BREACH.RebuildWork.new(), {}, pool) == 42 and pool.live, "live rebuild priority")
	root.size = Vector2i(1920, 1080)
	LOOK.v2_force = 1
	var battle := BATTLE.instantiate()
	battle.external = true
	battle.args.merge({"nofx": true, "quality": "high"}, true)
	root.add_child(battle)
	_shadows(battle)
	_fleet(battle)
	_idle(battle)
	_changes(battle)
	battle.free()
	LOOK.v2_force = -1
	SV.clear_static()
	print("phase5eb_perf_check failures=%d" % failures)
	quit(1 if failures else 0)


func _props() -> void:
	var loader := PropLoader.new()
	ResourceLoader.add_resource_format_loader(loader, true)
	var saved = PROPS._man
	var beacon := "user://hold.beacon"
	PROPS._man = {"ships": {PROPS.BEACON_CODE: {"res": beacon}}}
	PROPS.prefetch_station()
	PROPS.prefetch_beacon()
	for path in [PROPS.T2_PATH, PROPS.T2_DEBRIS_PATH, PROPS.OUTPOST_PATH, beacon]:
		_check(PROPS._pending.has(path), "queued " + path)
		if PROPS._pending.has(path):
			var res := PROPS._collect(path)
			_check(res != null and res.resource_name == "single", "loader flag " + path)
	PROPS._man = saved
	ResourceLoader.remove_resource_format_loader(loader)


func _shadows(b) -> void:
	# Issue 4212: the shadow split follows the eased camera radius, so each step snaps the eased radius onto cam.r.
	# Issue 4209: LOOK.apply_shadow_zoom uses hysteresis around 130 (enter 2-split at >= 134, return to 4-split at <= 126).
	for step in [[26.0, true], [60.0, true], [129.0, true], [130.0, true], [134.0, false], [170.0, false],
			[130.0, false], [126.0, true], [26.0, true]]:
		var radius: float = step[0]
		var close: bool = step[1]
		b.cam.r = radius
		b.cam.snap()
		b._process(0.0)
		var expected := DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS if close else DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
		_check(b.key_light.directional_shadow_mode == expected, "ordinary key at %s" % radius)
	b._apply_quality("low")
	b._process(0.0)
	_check(b.key_light.directional_shadow_mode == DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS, "low at 26")


func _fleet(b) -> void:
	b.cam.r = 170.0
	b.cam.t = Vector3.ZERO
	b.cam.snap()
	b.V = {"units": []}
	for i in N:
		var id := str(i)
		var friend := i < 12
		var sv := SV.new()
		b.add_child(sv)
		sv.hull_pivot = Node3D.new()
		sv.add_child(sv.hull_pivot)
		sv.hull = Node3D.new()
		sv.hull_pivot.add_child(sv.hull)
		sv.position = Vector3((i % 6 - 2.5) * 20.0, 0, (floorf(i / 6.0) - 1.5) * 20.0)
		sv.u = {"id": id, "side": "player" if friend else "enemy", "hp": 10, "maxHp": 10,
			"dead": false, "squadron": false, "q": i, "r": 0}
		sv.idle_sway = true
		sv.bob_seed = i * 0.3
		sv._sway_mix = 1.0
		sv._ring()
		sv.set_marker(friend)
		b.views[id] = sv
		b.VU[id] = sv.u
		b.V.units.append(sv.u)
		var sections: Array[Dictionary] = []
		b._plate_state[id] = {"name": "Scout", "friend": friend, "sections": sections, "hunter": false,
			"shield_max": 10.0, "generator_lost": false}
	b.sel = "0"
	b.views["0"].set_selected(true)


func _step(b, vs: Vector2, mouse := OUTSIDE) -> void:
	b._board_marks(true)
	b._wave_marks(vs)
	b._ship_plates(vs, mouse, true)
	b.hud.place_wave_tag()
	b._step_battle_framing()


func _idle(b) -> void:
	var vs := root.get_visible_rect().size
	var mouse := vs * 0.5
	_step(b, vs, mouse)
	_check(b._plate_projections == N and b.hud.plates_root.plates.size() == N, "all ships projected")
	var regions: Array = b._frame_regions
	var elapsed := 0
	for frame in 60:
		b.game_t += 1.0 / 60.0
		for sv: SV in b.views.values():
			sv._step_motion(1.0 / 60.0)
			# Sway acts on the child hull. Also perturb the actual plate inputs.
			sv.hull_pivot.rotation.z = 0.005 * sin(b.game_t + sv.bob_seed)
			sv._rest_s.x = 0.018 * cos(b.game_t + sv.bob_seed)
		var start := Time.get_ticks_usec()
		_step(b, vs, mouse)
		elapsed += Time.get_ticks_usec() - start
	_check(b.views["0"].hull.transform != Transform3D.IDENTITY, "idle hull moved")
	_check(b._plate_projections == N, "24 idle ships reused all 60 frames")
	_check(b._plate_proj_cache["1"].checked_pass == b._plate_pass, "stationary pointer reused a clear miss")
	_check(b._mark_layouts == 1 and b.views["0"].ring.scale.x != 1.0, "breathing ring reused overlap results")
	_check(is_same(regions, b._frame_regions) and not regions.is_empty(), "steady HUD reused clear regions")
	print("idle frames=60 ships=24 projections_after_warm=%d layouts=%d mean_usec=%.1f" %
		[b._plate_projections - N, b._mark_layouts, elapsed / 60.0])


func _changes(b) -> void:
	var vs := root.get_visible_rect().size
	var ship: SV = b.views["1"]
	ship.path_dur = 0.2
	ship.position.x += 0.001
	b._ship_plates(vs, OUTSIDE, true)
	_check(b._plate_projections == N + 1, "even a small flown step projects immediately")
	ship.path_dur = 0.0
	ship.position = b.views["0"].position
	_step(b, vs)
	_check(b._plate_projections == N + 2 and not ship.marker.visible, "movement invalidates pose and overlaps")
	b.sel = "1"
	b.views["0"].set_selected(false)
	ship.set_selected(true)
	_step(b, vs)
	_check(b._plate_projections == N + 4 and ship.ring.visible, "selection changes priority")
	b.cam.t.x += 1.0
	b.cam.snap()
	b._ship_plates(vs, OUTSIDE, true)
	_check(b._plate_projections == 2 * N + 4, "pan projects whole fleet")
	b._ship_plates(vs + Vector2.ONE, OUTSIDE, true)
	_check(b._plate_projections == 3 * N + 4, "viewport change projects whole fleet")
	b.cam._cr = 26.0
	b._board_marks(true)
	_check(not ship.ring.visible, "close zoom hides marks")
	b.cam._cr = 65.0
	b._board_marks(true)
	_check(ship.ring.visible and is_equal_approx(ship._board_mark_alpha, 0.5), "fade restores cached marks")
	var regions: Array = b._frame_regions
	b.hud.log_panel.visible = not b.hud.log_panel.visible
	b._step_battle_framing()
	_check(not is_same(regions, b._frame_regions), "log toggled, regions refreshed")
	b.hud.log_panel.visible = false
	b.cam.snap()
	b._ship_plates(vs, OUTSIDE, true)
	var before: int = b._plate_projections
	var hovered: SV = b.views["14"]
	var at: Vector2 = b.cam.unproject_position(hovered.visual_position())
	b._ship_plates(vs, at, true)
	_check(b._plate_projections == before + 1 and b.hud.plates_root.plates["14"].full, "hover refreshes just its ship")
	b._ship_plates(vs, OUTSIDE, true)
	before = b._plate_projections
	ship._rest_k *= 0.99
	ship.rotation.y += 0.001
	b._ship_plates(vs, OUTSIDE, true)
	_check(b._plate_projections == before + 1, "scale and root turn refresh immediately")
	ship._rest_s.x += 0.025
	b._ship_plates(vs, OUTSIDE, true)
	_check(b._plate_projections == before + 1, "small offset reused")
	ship._rest_s.x += 0.025
	b._ship_plates(vs, OUTSIDE, true)
	_check(b._plate_projections == before + 2, "accumulated offset projects")
	# A stationary pointer must still find a ship that moves under it.
	var mouse := vs * 0.5
	b._ship_plates(vs, mouse, true)
	b._ship_plates(vs, mouse, true)
	hovered.position = b.cam.t
	b._ship_plates(vs, mouse, true)
	_check(b.hud.plates_root.plates["14"].full, "motion invalidates a cached hover miss")
	hovered.hide()
	b._ship_plates(vs, mouse, true)
	_check(not b._plate_proj_cache.has("14"), "hidden ship dropped its projection")
	# A selection pulse can actually cross a neighbour. Only then should it change the layout.
	var neighbour: SV = b.views["0"]
	neighbour.position = ship.position + Vector3.RIGHT * 16.6
	b.game_t = PI * 0.125
	b._board_marks(true)
	_check(not neighbour.marker.visible, "expanded ring wins overlap")
	b.game_t = PI * 0.375
	b._board_marks(true)
	_check(neighbour.marker.visible, "contracted ring clears neighbour")
	b.aim = {"t": "0"}
	b.game_t = PI * 0.125
	b._board_marks(true)
	_check(neighbour.marker.visible and not ship.ring.visible, "aim changes overlap priority")
