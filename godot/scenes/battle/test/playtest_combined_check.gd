extends SceneTree
# Issue 2363: rules-backed battles across the comfort settings. Only the hull art is a fixture.
const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const SV := preload("res://render/ship_view.gd")
const ALT := preload("res://render/altitude_band.gd")
const CAM := preload("res://render/camera_rig.gd")
const HT := preload("res://render/hull_table.gd")
const THRUST := preload("res://fx/thrust_profile.gd")
const DEATH := preload("res://fx/fx_death.gd")
const SEED := 2363
const ORIGIN := Vector3i(5, 7, 0)
const PLAYER_POSES := [Vector3i(-5, -1, 1), Vector3i(-3, -1, 0), Vector3i(-1, -2, 0),
	Vector3i(0, -3, 0), Vector3i(-6, 3, 0), Vector3i(1, 2, 0)]
const ENEMY_POSES := [Vector3i(1, 0, 3), Vector3i(2, -1, 3), Vector3i(2, 0, 3),
	Vector3i(4, 2, 3), Vector3i(5, 1, 3), Vector3i(5, -2, 3)]
# Ship index, destination (q, r, facing), and coverage label. Paths come from BattleAPI.reach.
const MOVES := [
	[0, Vector3i(-5, 2, 1), "diagonal"],
	[1, Vector3i(-1, 0, 1), "60-degree corner beside allied capital"],
	[2, Vector3i(0, -2, 0), "capital forward"],
	[2, Vector3i(1, -2, 0), "capital follow-up"],
	[0, Vector3i(-5, 3, 1), "diagonal follow-up"],
	[4, Vector3i(-5, 4, 0), "equal-cost path around ally"],
	[4, Vector3i(-4, 4, 0), "escort forward"],
	[4, Vector3i(-3, 4, 0), "escort follow-up"],
]
const CAUSES := ["blast", "big", "melt"]


class BattleFixture extends "res://scenes/battle/battle.gd":
	var flown := {}

	func _make_view_node(u: Dictionary) -> ShipView:
		# Use production hull lengths and fitting, without relying on optional art in godot/gen.
		var sv := SV.new()
		add_child(sv)
		sv.u = u
		sv.fac = u.fac
		sv.code = HT.code_for(u.fac, u.cls)
		sv.tp = THRUST.of(u.fac)
		sv.L = HT.drawn_length(sv.code, u.cls)
		sv.hull = Node3D.new()
		sv.add_child(sv.hull)
		var mesh := BoxMesh.new()
		mesh.size = Vector3(1.0, 0.21, 0.35)
		mesh.subdivide_width = 11
		var mi := MeshInstance3D.new()
		mi.mesh = mesh
		mi.material_override = StandardMaterial3D.new()
		sv.hull.add_child(mi)
		sv.meshes.append(mi)
		var core := Marker3D.new()
		core.name = "hp_core"
		sv.hull.add_child(core)
		sv._fit()
		sv._ring()
		sv.set_marker(u.side == "player")
		sv.snap_to(board.hex_world(u.q, u.r), SV.yaw_of(u.facing))
		sv.calm = reduce_motion
		views[u.id] = sv
		disp[u.id] = _display_snapshot(u)
		return sv

	func _play_move(id, path: Array, charge: bool, ram_target := "") -> void:
		await super._play_move(id, path, charge, ram_target)
		# Sample before view sync can snap to the rules, or a surviving rammer reparks.
		var sv: ShipView = views[id]
		flown = {"id": id, "end": sv.position + Vector3.UP * sv.band_y, "yaw": sv.cur_yaw}


var failures := 0
var mode := ""


var press_skip := true


func _init() -> void:
	GUARD.arm(self, "playtest_combined_check")
	_run.call_deferred()


func _check(ok: bool, detail: String) -> bool:
	if not ok:
		failures += 1
		printerr("FAIL [", mode, "] ", detail)
	return ok


func _set_poses(api: API, units: Array, poses: Array) -> void:
	for i in units.size():
		var u: Dictionary = units[i]
		var pose: Vector3i = poses[i] + ORIGIN
		_check(api.R.onBoard(pose.x, pose.y), "fixture hex is on the board: %s" % pose)
		u.merge({"q": pose.x, "r": pose.y, "facing": pose.z}, true)


func _move(battle: BattleFixture, id: String, state: Dictionary, label: String, target := "") -> void:
	var api: API = battle.api
	var u: Dictionary = battle.VU[id]
	var path: Array = state.path
	var destination: Dictionary = path[-1]
	var stamp := Time.get_ticks_usec()
	var preview: Dictionary = battle._path_dots(u, state, target != "", target)
	var preview_ms := (Time.get_ticks_usec() - stamp) / 1000.0
	var points: PackedVector3Array = preview.get("points", PackedVector3Array())
	if not _check(points.size() > 1 and battle.path_line.visible, label + " has a drawn route preview"):
		return
	var sv: SV = battle.views[id]
	var allies := {}
	for ally_id in battle.VU:
		if ally_id != id and battle.VU[ally_id].side == "player":
			allies[ally_id] = INF
	_sample_gaps(battle, sv, allies)
	stamp = Time.get_ticks_usec()
	var accepted := api.move(id, state) if target == "" else api.ram(id)
	var validate_ms := (Time.get_ticks_usec() - stamp) / 1000.0
	if not _check(accepted, label + " passes the rules validator"):
		return
	var events := api.take_events()
	var played := events.filter(func(e: Dictionary) -> bool: return e.t == ("move" if target == "" else "ram"))
	if _check(played.size() == 1, label + " emits exactly one move or ram"):
		_check(played[0].path == path and (target == "" or played[0].target == target),
			label + " keeps the canonical preview path through validation")
	battle.flown.clear()
	stamp = Time.get_ticks_usec()
	var last_frame := stamp
	var peak_frame := 0
	battle._play_command_batch({"events": events, "view": api.view()})
	var stop_at := battle.game_t + 8.0
	while battle.busy and battle.game_t < stop_at:
		_sample_gaps(battle, sv, allies)
		await process_frame
		var now := Time.get_ticks_usec()
		peak_frame = maxi(peak_frame, now - last_frame)
		last_frame = now
	_sample_gaps(battle, sv, allies)
	var rules_end: Dictionary = api.unit(id)
	_check(rules_end.q == destination.q and rules_end.r == destination.r and rules_end.facing == destination.f,
		label + " rules end at the preview hex and facing")
	_check(battle.flown.get("id") == id and points[-1].is_equal_approx(battle.flown.get("end", Vector3.INF)),
		"%s preview end %s equals flown end %s" % [label, points[-1], battle.flown.get("end")])
	_check(absf(angle_difference(float(battle.flown.get("yaw", INF)), SV.yaw_of(int(destination.f)))) < 0.001,
		label + " flight ends on the preview facing")
	var min_gap := INF
	for ally_id in allies:
		var gap: float = allies[ally_id]
		min_gap = minf(min_gap, gap)
		_check(is_finite(gap) and gap > 0.0, "%s keeps positive hull clearance to %s (%.3f)" % [label, ally_id, gap])
	_check(not battle.busy and battle.burns_live == 0, label + " leaves no running move batch")
	for ship: SV in battle.views.values():
		_check(not ship.burning() and not ship.glide, label + " leaves no ship mid-move: " + str(ship.u.id))
	print("  %s | preview %.1f ms, validator %.1f ms, playback %.0f ms, peak frame %.1f ms, ally gap %.2f" %
		[label, preview_ms, validate_ms, (Time.get_ticks_usec() - stamp) / 1000.0, peak_frame / 1000.0, min_gap])


func _sample_gaps(battle: BattleFixture, mover: SV, gaps: Dictionary) -> void:
	# Read the drawn centres and yaws. The fitted boxes match the movement solver's hull envelopes.
	var p := mover.hull.global_position
	for id in gaps:
		var other: SV = battle.views[id]
		var q := other.hull.global_position
		var flat := ALT.flat_gap(p, mover.flight_half, mover.cur_yaw, q, other.flight_half, other.cur_yaw)
		var vertical := absf(p.y - q.y) - mover.flight_half.y - other.flight_half.y
		gaps[id] = minf(float(gaps[id]), maxf(flat, vertical))


func _flash_peak(times: PackedFloat64Array) -> int:
	var sorted := times.duplicate()
	sorted.sort()
	var left := 0
	var peak := 0
	for right in sorted.size():
		while sorted[right] - sorted[left] >= 1.0:
			left += 1
		peak = maxi(peak, right - left + 1)
	return peak


func _kills(battle: BattleFixture, observer: SV, victims: Array, source: String) -> void:
	var api: API = battle.api
	var ids: Array[String] = []
	var original_fx := {}
	var rules_at := Time.get_ticks_usec()
	api._enter()
	for i in victims.size():
		var u: Dictionary = victims[i]
		ids.append(u.id)
		original_fx[u.id] = battle.gfx.ship(u.id)
		# Inject fatal outcomes, not playback events. Rules own the death, wreck and combat bookkeeping.
		u["killCause"] = CAUSES[i]
		api.R.killUnit(u, api.unit(source))
	api._leave(true)
	var events := api.take_events()
	var deaths := events.filter(func(e: Dictionary) -> bool: return e.t == "death")
	var wrecks := events.filter(func(e: Dictionary) -> bool: return e.t == "wreck")
	var rule_ms := (Time.get_ticks_usec() - rules_at) / 1000.0
	_check(deaths.map(func(e: Dictionary) -> String: return e.unit) == ids and
		deaths.map(func(e: Dictionary) -> String: return e.cause) == CAUSES and rule_ms < 1000.0,
		"rules kill two capitals and a flagship within one second with blast, big and melt")
	_check(wrecks.size() == 3, "rules produce three blocking wrecks")

	battle.select(str(observer.u.id))
	battle.cam.r = 170.0
	battle.cam.snap()
	await process_frame
	await process_frame
	var full := observer.ring_color().a
	_check(observer.ring.visible and full > 0.0, "observer ring is visible before the burst")
	var cuts := [0, 0, 0]  # opened, closed, depth
	var cut_watch := func(kind: String, detail: String) -> void:
		if kind == "cut_start" and detail.begins_with("kill:"):
			cuts[0] += 1
			cuts[2] += 1
			_check(cuts[2] == 1, "kill cut-in never stacks over another hold")
		elif kind == "cut_end":
			cuts[1] += 1
			cuts[2] -= 1
			_check(cuts[2] == 0, "kill cut-in releases its matching hold")
	battle.recording_cue.connect(cut_watch)
	var started := {}
	var faded := false
	var skipped := false
	var peak_frame := 0
	var last_frame := Time.get_ticks_usec()
	var start := battle.game_t
	var fx_start: float = battle.gfx.now
	battle._play_command_batch({"events": events, "view": api.view()})
	# Skip the group cut through the live key handler after it has faded the board ring.
	while (battle.busy or float(battle.gfx.now) < fx_start + 12.0 or cuts[2] > 0 or
			battle.cam._cut_return_elapsed < CAM.CUT_RETURN_S) and battle.game_t - start < 30.0:
		for id in ids:
			var fx_ship = battle.gfx.ship(id)
			if fx_ship != null and fx_ship.has_meta("death_start") and not started.has(id):
				started[id] = battle.game_t - start
		if not battle.cine_saved.is_empty():
			faded = faded or not observer.ring.visible or observer.ring_color().a < full - 0.01
			if press_skip and not skipped and faded and battle.kill_hold_until > 0.0:
				var key := InputEventKey.new()
				key.keycode = KEY_K
				key.pressed = true
				battle._unhandled_input(key)
				skipped = true
				_check(battle.cine_saved.is_empty() and battle.kill_hold_until < 0.0 and
					is_zero_approx(float(battle.gfx._death_slow_left)), "K releases the kill hold and slow beat")
		await process_frame
		var now := Time.get_ticks_usec()
		peak_frame = maxi(peak_frame, now - last_frame)
		last_frame = now
	battle.recording_cue.disconnect(cut_watch)
	# Three deaths are staggered by about 220 ms each. The one-second limit also allows for frame time.
	var span := float(started.get(ids[-1], INF)) - float(started.get(ids[0], 0.0))
	_check(started.size() == ids.size() and span < 1.0,
		"first to third death playback starts inside 1000 ms (observed %.0f ms)" % (span * 1000.0))
	_check(skipped == press_skip and cuts[0] > 0 and cuts[0] == cuts[1] and cuts[2] == 0 and not battle.busy and
		battle.cine_saved.is_empty() and battle.kill_hold_until < 0.0, "kill camera releases and the batch returns control" +
		("" if press_skip else " with no key pressed (cuts %d opened, %d closed)" % [cuts[0], cuts[1]]))
	_check(faded and observer.ring.visible and is_equal_approx(observer.ring_color().a, full),
		"the live ring fades and returns (faded %s, visible %s, alpha %.3f of %.3f, camera %.1f)" %
		[faded, observer.ring.visible, observer.ring_color().a, full, battle.cam._cr])
	var peak := _flash_peak(battle.gfx.flash_log)
	_check(peak <= 3, "rolling one-second flash budget never exceeds three (observed %d)" % peak)
	_check(peak == 0 if battle.reduce_flashing else peak > 0, "flash tracking sees the active comfort setting")
	for e in wrecks:
		var id: String = e.unit
		var key: String = battle.board.key(e.q, e.r)
		var sv: SV = battle.views.get(id)
		var fx_ship = battle.gfx.ship(id)
		_check(is_instance_valid(sv) and sv.dead and not sv.ring.visible and is_instance_valid(fx_ship) and
			fx_ship == original_fx[id] and fx_ship.death_fx_done and not fx_ship.death_core_pending,
			"%s reaches its death tail without freeing the blocking wreck view" % id)
		_check(battle.board.wrecks.get(id) == key and battle.V.terrain.get(key) == "hulk" and
			api.entry_reason(source, e.q, e.r).contains("wreck"), "%s still blocks its rules hex %s" % [id, key])
		var pieces := DEATH.leashed_nodes(battle.gfx, id, true)
		var hulk = battle.board.wreck_hulls.get(id)
		_check(not pieces.is_empty() or is_instance_valid(hulk), "%s leaves visible wreck pieces or a burnt hulk" % id)
	print("  multi-kill | rules %.1f ms, death starts %s ms, cuts %d/%d, peak frame %.1f ms, peak flashes %d" %
		[rule_ms, started.values().map(func(t: float) -> int: return roundi(t * 1000.0)), cuts[0], cuts[1], peak_frame / 1000.0, peak])


func _play(calm: bool, soft: bool) -> void:
	var stamp := Time.get_ticks_usec()
	var api := API.new()
	var error := api.load_rules()
	if not _check(error == "", error):
		return
	api.new_battle_scenario({"seed": SEED, "sector": 1, "admiral": "vex", "fac": "meridian", "kind": "battle",
		"shape": "open", "map": "open", "arena": "strip", "dep": "line", "obj": "rout", "noStar": true,
		"fleet": ["warden", "harrow", "cathedral", "ascendant", "warden", "harrow"],
		"enemies": ["cathedral", "cathedral", "h_boss", "h_interdictor", "h_picket", "h_interdictor"]})
	api._enter()
	var players: Array = api.R.alive("player")
	var enemies: Array = api.R.alive("enemy")
	if not _check(players.size() == 6 and enemies.size() == 6, "fixture is a 6 vs 6 battle (got %d vs %d)" %
		[players.size(), enemies.size()]):
		api._leave(false)
		return
	api.R.B.terrain.clear()
	_set_poses(api, players, PLAYER_POSES)
	_set_poses(api, enemies, ENEMY_POSES)
	api._leave(true)

	var battle := BattleFixture.new()
	battle.external = true
	battle.args = {"quality": "low", "noworld": true}
	root.add_child(battle)
	battle.reduce_motion = calm
	battle.gfx.reduce_motion = calm
	battle.set_fx_opts(soft, 1.0)
	battle.user_speed = 1.0
	battle.movement = "cinematic"
	battle.cine = "key"
	battle.kill_cam = true
	battle.brisk_camera = false
	battle.tips_off = true
	battle.sfx.silent = true
	await battle._begin(api)
	while battle.busy or battle.opening:
		await process_frame
	var ids := players.map(func(u: Dictionary) -> String: return u.id)
	var victims := enemies.slice(0, 3)
	for i in victims.size():
		var view: Dictionary = battle.VU[victims[i].id]
		_check((view.cls in ALT.PLANE) and view.flagship == (i == 2), "fixture has two capitals and one flagship")
		for j in range(i):
			_check(api.R.hdist(victims[i], victims[j]) <= 2, "enemy capitals start within two hexes")
	print("PLAYTEST_COMBINED %s | setup %.0f ms" % [mode, (Time.get_ticks_usec() - stamp) / 1000.0])
	for row in MOVES:
		var id: String = ids[row[0]]
		api._enter()
		api.phase = "player"
		api._queue.clear()
		api.R.B["side"] = "player"
		api.R.B["activeUnit"] = null
		api.unit(id)["activated"] = false
		api._leave(true)
		var dst: Vector3i = row[1] + ORIGIN
		var states := api.reach(id).filter(func(s: Dictionary) -> bool:
			return int(s.q) == dst.x and int(s.r) == dst.y and int(s.f) == dst.z)
		if not _check(not states.is_empty(), "%s has a reachable end %s" % [row[2], dst]):
			continue
		var state: Dictionary = states[0]
		if row[2] == "diagonal":
			_check(state.path.size() >= 3 and state.path.all(func(s: Dictionary) -> bool: return s.q == dst.x and not s.get("rot", false)),
				"diagonal route flies at least three hexes along the same angled axis")
		if row[0] == 1:
			var path: Array = state.path
			var turns := path.filter(func(s: Dictionary) -> bool: return bool(s.get("rot", false)))
			_check(turns.size() == 1 and not path[0].get("rot", false) and not path[-1].get("rot", false) and
				int(turns[0].f) == 1, "the route has an interior 60-degree corner")
			_check(path.any(func(s: Dictionary) -> bool: return api.R.hdist(s, players[2]) == 1),
				"the corner route passes beside the allied capital")
		if row[2] == "equal-cost path around ally":
			_check(state.cost == 3 and state.path.size() == 2 and state.path[0].q == players[4].q and
				state.path[0].r == dst.y, "canonical cost-three route detours around the ally instead of crossing its hex")
		await _move(battle, id, state, row[2])
	api._enter()
	api.phase = "player"
	api._queue.clear()
	api.R.B["side"] = "player"
	api.R.B["activeUnit"] = null
	api.unit(ids[5])["activated"] = false
	api._leave(true)
	var ram = api.ui_info(ids[5]).get("ram")
	if _check(ram is Dictionary and ram.target == enemies[3].id and not ram.path.is_empty(), "ram preview finds the intended target"):
		await _move(battle, ids[5], ram, "ram", ram.target)
	api._enter()
	api.phase = "player"
	api._queue.clear()
	api.R.B["side"] = "player"
	api.R.B["activeUnit"] = null
	api.unit(ids[0])["activated"] = false
	api._leave(true)
	battle.ending = false
	battle._sync(api.view())
	await _kills(battle, battle.views[ids[0]], victims, ids[1])
	battle.queue_free()
	await process_frame


func _run() -> void:
	Engine.max_fps = 120
	# Three battles reach every assertion (issue 4465). Each row is [reduce motion, reduce flashing, press K].
	for opts in [
		[false, false, false],  # Defaults, no key (Artoo on PR 2372): the group hold releases by itself, flashes stay capped.
		[true, true, true],  # Both comfort settings: the calm camera and moves, and no counted flash.
		[false, true, true],  # Flashing alone: K has a live slow beat to end, and motion cannot stand in for flashing.
	]:
		mode = "motion=%s flashing=%s%s" % ["reduced" if opts[0] else "normal", "reduced" if opts[1] else "normal",
			"" if opts[2] else " no-skip"]
		press_skip = opts[2]
		seed(SEED)
		await _play(opts[0], opts[1])
	print("PLAYTEST_COMBINED %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(0 if failures == 0 else 1)
