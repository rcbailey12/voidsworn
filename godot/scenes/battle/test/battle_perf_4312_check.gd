extends SceneTree
# Issue 4312: the battle marks, plates and edge guides skip work for ships that did not change, and the ship build keeps
# its hull workers busy. Two 24-ship battles run side by side: this code, and the bodies it replaced (before_4312.gd).
# 1. Load: the same ships, order, random state, poses and hull geometry; every worker rule held.
# 2. Cover: it drops on the count started early only if the opening view then drew with no new pipeline and no slow frame.
# 3. Fight: 380 frames of zoom, pan, turn, hover, selection, aim, damage, statuses, hidden ships, a cut, an open log and
#    moving ships. Every plate, mark, guide and layout count matches the code before, frame by frame.
# 4. Packer: hud.gd PlatePack against ship_plate_layer.gd place() on random boards.
# 5. Stage: a second battle on a parked and reset stage starts with no edge guide and no plate of the first.
# 6. CPU: battle.marks_and_plates before and after, in milliseconds, on alternating frames of one process.
#    godot --headless --path godot --script res://scenes/battle/test/battle_perf_4312_check.gd
const GUARD := preload("res://tools/ci/check_guard.gd")
const BATTLE := preload("res://scenes/battle/battle.gd")
const BEFORE := preload("res://scenes/battle/test/before_4312.gd")
const WORK := preload("res://bench/perf_24ship_workload.gd")
const HUD := preload("res://ui/battle/hud.gd")
const LAYER := preload("res://ui/battle/ship_plate_layer.gd")
const HULL := preload("res://fx/fx_hull.gd")
const FRAMES := 380
const PATIENCE := 40.0   # seconds any one wait here may take before the check says what it waited for and fails
const WINDOW := Vector2i(2560, 1440)
var fails := 0


class Clock extends Node:
	var step_count := 0
	var now := 500.0
	var dt := 0.0

	func tick() -> void:
		dt = 0.01
		now += dt
		step_count += 1


# A battle with nothing in it, whose pipeline count the check sets.
class Cover extends BATTLE:
	var built := 0

	func _ready() -> void:
		pass

	func _process(_dt: float) -> void:
		pass

	func _pipe_count() -> int:
		return built


func _init() -> void:
	GUARD.arm(self, "battle_perf_4312_check", 200.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(ok: bool, what: String) -> void:
	print(("ok   " if ok else "FAIL ") + what)
	if not ok:
		fails += 1


# Wait on frames, so check_guard.gd keeps running too. False, with the reason printed, when it takes too long.
func _until(ready: Callable, what: Callable) -> bool:
	var t0 := Time.get_ticks_msec()
	while not ready.call():
		if Time.get_ticks_msec() - t0 > PATIENCE * 1000.0:
			_check(false, "gave up after %d s: %s" % [int(PATIENCE), what.call()])
			return false
		await process_frame
	return true


func _run() -> void:
	root.size = WINDOW
	_packer()
	await _cover()
	await _stage()
	# The new code loads first, so the files it reads are cached for the old: any gain below is on top of that.
	var after := await _load_battle(BATTLE)
	var before := await _load_battle(BEFORE)
	if not after.is_empty() and not before.is_empty():
		await _loads(before, after)
		var pair := [before.battle, after.battle]
		# The opening tip card takes its place a few frames after a load, and plates keep clear of it.
		for i in 20:
			await process_frame
		# A plate's stored size carries the rounding of its past seats, so both sides start from an empty packer.
		_fresh_packer(before.battle, LAYER.new())
		_fresh_packer(after.battle, HUD.PlatePack.new())
		_fight(pair)
	for side: Dictionary in [before, after]:
		if side.has("battle"):
			side.battle.queue_free()
	for i in 6:
		await process_frame
	print("battle_perf_4312_check: %s" % ("all good" if fails == 0 else "%d FAILED" % fails))
	quit(1 if fails else 0)


# ---- 1. load

func _battle_node(script: GDScript, stage := false) -> Node:
	var b: Node = script.new()
	b.args.merge({"quiet": true, "quality": "max"}, true)
	b.stage_mode = stage
	b.tips_off = true
	b.external = true
	root.add_child(b)
	return b


func _load_battle(script: GDScript) -> Dictionary:
	HULL.clear_static()
	return await _begin(_battle_node(script), WORK.scenario())


func _begin(b: Node, scenario: Dictionary) -> Dictionary:
	seed(4312)
	b.args["sliced-load"] = true
	b.start_scenario(scenario)
	var most := [0]
	var facts := []
	var built := func() -> bool:
		most[0] = maxi(most[0], _running(b))
		return b.load_phase == "after_ships"
	var where := func() -> String:
		return "a battle load in phase '%s' (%s), warming %s, busy %s, threat %s, %d batches, %d of %d hull analyses running" % [b.load_phase,
			b.gfx.prep_step, b.warming, b.busy, b._threat_busy, b.batches.size(), _running(b), b._hull_analyses.size()]
	if not await _until(built, where):
		b.queue_free()
		return {}
	facts = _facts(b)
	# The ships are what this compares. Baking 24 shields after them took most of the check on four threads, so the rest of
	# the load goes the unsliced way, which skips them, and the opening plays fast.
	b.args.erase("sliced-load")
	Engine.time_scale = 40.0
	var loaded := await _until(func() -> bool: return not (b.warming or b.busy or b.api == null or b.views.is_empty()), where)
	Engine.time_scale = 1.0
	if not loaded:
		b.queue_free()
		return {}
	b.opening = false
	return {"battle": b, "facts": facts, "most": most[0], "ms": int(b.load_stats.ms), "frames": int(b.load_stats.frames)}


func _running(b: Node) -> int:
	var n := 0
	for entry: Dictionary in b._hull_analyses:
		var tid := int(entry.get("analysis", {}).get("geometry", {}).get("tid", -1))
		if tid >= 0 and not WorkerThreadPool.is_task_completed(tid):
			n += 1
	return n


# What a load decides for each ship. A wing's craft circle on the clock, so their mesh points are left to the render check.
func _facts(b: Node) -> Array:
	var trees := {}
	var out := [b.gfx.ships.keys(), b.views.keys(), b.gfx.rng.state]
	for id in b.views:
		var sv = b.views[id]
		var hull = b.gfx.ships[id].hull
		var row := [id, sv.code, sv.transform, sv.band_y, sv.rest_yaw, sv.rest_shift, sv.rest_scale, sv.meshes.size(), sv.process_mode, hull.tri_count]
		if hull.tm != null:
			trees[hull.tm.get_instance_id()] = true
			if sv.squad_kind.is_empty():
				row.append_array([hull.box, hull.core, hull.bow, hull.sp, hull.sn, hull.ssec, hash(hull.tm.get_faces())])
		out.append(row)
	out.append(trees.size())
	return out


func _loads(before: Dictionary, after: Dictionary) -> void:
	for i in mini(before.facts.size(), after.facts.size()):
		if before.facts[i] != after.facts[i]:
			print("load differs: %s\n         now: %s" % [str(before.facts[i]).left(600), str(after.facts[i]).left(600)])
	_check(before.facts.size() == 28 and before.facts == after.facts, "24 ships load the same: order, random state, rest poses, hull boxes, samples, collision faces and %s shared trees" % str(after.facts[-1]))
	var cap: int = BATTLE._max_hull_analyses() + BATTLE.TWIN_WORKERS
	_check(after.most <= cap, "at most %d hull analyses ran at once (limit %d)" % [after.most, cap])
	# Printed, not held: both follow how busy the machine's other cores are. _window() holds the rule itself.
	print("ship build, 24 ships: before %d ms over %d frames, after %d ms over %d frames" % [before.ms, before.frames, after.ms, after.frames])
	await _window()


# A slow hull at the front holds one worker, not the whole window: with three finished ships behind it, the next starts now.
func _window() -> void:
	# The engine gives tasks like these 30 percent of its threads: one, on GitHub's four cores. The held task keeps that one,
	# so the quick ones must be done before it starts. Started after it, they never ran and the check hung for 300 s.
	var quick := []
	for i in 3:
		quick.append(WorkerThreadPool.add_task(func() -> void: pass))
	var done := func(t: int) -> bool: return WorkerThreadPool.is_task_completed(t)
	if not await _until(func() -> bool: return quick.all(done), func() -> String: return "%d of 3 empty worker tasks finished" % quick.filter(done).size()):
		return
	var gate := Semaphore.new()
	var b: Node = BATTLE.new()
	var tids := [WorkerThreadPool.add_task(func() -> void: gate.wait())] + quick
	for tid: int in tids:
		b._hull_analyses.append({"analysis": {"geometry": {"tid": tid}}, "building_tag": "A" if tid == tids[0] else ""})
	_check(b._running_hull_analyses() == 1, "one slow hull and three finished ones count as one running")
	_check(b._hull_in_build("A") and not b._hull_in_build("B") and not b._hull_in_build(""), "a twin waits only for its own hull")
	b._hull_analyses.clear()
	gate.post()
	for tid: int in tids:
		WorkerThreadPool.wait_for_task_completion(tid)
	b.free()


# ---- 2. cover

# Astra on PR 4316: the count started under the wreck and camera frames could end on the opening view's second draw, and
# nothing watched the two draws after it. A pipeline built on draw 4 still dropped the cover on draw 4.
func _cover() -> void:
	var b := Cover.new()
	root.add_child(b)
	# what happens, the draw the early count ends on, the draw that builds a pipeline, the slow draw, may the cover drop
	for row: Array in [["nothing new is drawn", 2, 0, 0, true], ["the early count ends on draw 9", 9, 0, 0, true],
			["draw 4 builds a pipeline", 2, 4, 0, false], ["draw 3 builds a pipeline", 2, 3, 0, false],
			["draw 1 builds a pipeline", 2, 1, 0, false], ["draw 4 is slow", 2, 0, 4, false],
			["draw 6 builds a pipeline before the early count ends", 9, 6, 0, false],
			["the early count ended before the opening view", 0, 0, 0, false]]:
		var quiet := []
		var draws := 0
		for attempt in 3:
			b.built = 7
			quiet = []
			draws = 0
			var early := [row[1] == 0]
			var wait := func() -> void:
				quiet.append(await b._home_quiet(b._build_gen, early, 7))
			wait.call()
			while quiet.is_empty() and draws < 40:
				draws += 1
				if draws == row[1]:
					early[0] = true
				if draws == row[2]:
					b.built += 1
				if draws == row[3]:
					OS.delay_msec(130)
				await process_frame
			if quiet == [row[4]] or not row[4]:
				break   # another program can slow a quiet draw, so only a quiet row is tried again
		_check(quiet == [row[4]] and (draws >= maxi(BATTLE.SETTLE_HOME_FRAMES, row[1]) if row[4] else true),
			"%s: the cover %s (draw %d)" % [row[0], "drops" if row[4] else "waits for the whole quiet again", draws])
	b.queue_free()


# ---- 5. stage

func _objective_guide(b: Node) -> Dictionary:
	for guide: Dictionary in b.hud._edge_guides:
		if guide.get("objective", false):
			return guide
	return {}


# Turn the camera and re-read the panels until the two counts an edge guide is filed under reach these. Each step adds one,
# so the loops are bounded: a step that stops counting fails the check on the counts below.
func _count_to(b: Node, vs: Vector2, counts: Vector2i) -> void:
	for i in maxi(0, counts.y - b._guide_rev):
		b._visible_frame = {}
		b._step_battle_framing()
	for i in maxi(0, counts.x - b._plate_cam_gen):
		b.cam.a += 0.0001
		b.cam.snap()
		b._mark_camera(vs)


# Astra on PR 4316: the stage puts a battle's fields back by reference, so the objective's kept guide lived on while the
# counts it is filed under went back to zero. When the next battle first looked at its objective on the same counts, it
# got the last battle's arrow, on an objective in plain sight.
func _stage() -> void:
	const COUNTS := Vector2i(9000, 600)   # far past an opening's own, which was (36, 18)
	var goal := Vector3(90, 0, 45)
	var small := WORK.scenario()
	small.fleet = ["penitent", "harrow", "warden"]
	small.enemies = ["c_raider", "h_picket", "b_drone"]
	var b := _battle_node(BATTLE, true)
	var vs := root.get_visible_rect().size
	for battle in [1, 2]:
		if (await _begin(b, small)).is_empty():
			return
		b.cam.r = 170.0
		b.cam.t = b.cam.home
		b.cam.snap()
		_pass(b, vs, Vector2(-10, -10))
		var packer = b.hud.plates_root
		_check(b._fixed_objective == Vector3.INF and packer._ranked.size() >= 4, "battle %d seats its %d plates" % [battle, packer._ranked.size()])
		_count_to(b, vs, COUNTS)
		# Battle 1 looks away from its objective, battle 2 straight at it.
		b.cam.r = 45.0
		b.cam.t = -goal if battle == 1 else goal
		b.cam.snap()
		b._fixed_objective = goal
		b._step_battle_framing()
		var guide := _objective_guide(b)
		_check(Vector2i(b._plate_cam_gen, b._guide_rev) == COUNTS + Vector2i(1, 0), "battle %d first looks at its objective on the same counts %s" % [battle, Vector2i(b._plate_cam_gen, b._guide_rev)])
		if battle == 1:
			_check(not guide.is_empty(), "battle 1 has an arrow to its hidden objective")
			b.park_stage()
			for i in 3:
				await process_frame
			_check(b.reset_encounter(), "the stage resets")
			_check(packer == b.hud.plates_root and packer._ranked.is_empty() and packer._ranked_seats.is_empty() and packer._ranked_hulls.is_empty()
				and packer._stirred.is_empty() and packer._near.is_empty(), "the packer keeps no plate, seat or hull of battle 1")
			b.unpark_stage()
		else:
			_check(guide.is_empty() and b.cam.sees_clear(goal, b._visible_regions), "battle 2 sees its objective and draws no arrow %s" % str(guide))
	b.queue_free()
	for i in 6:
		await process_frame


# ---- 3. fight

func _fresh_packer(b: Node, layer: Control) -> void:
	var was: Control = b.hud.plates_root
	was.get_parent().add_child(layer)
	was.get_parent().move_child(layer, was.get_index())
	b.hud.plates_root = layer
	was.free()


func _hold_still(b: Node, clock: Node) -> void:
	for node: Node in [b, b.gfx, b.cam, b.hud]:
		node.set_process(false)
	b.game_t = 50.0
	b.cam.r = 170.0
	b.cam.b = 0.98
	b.cam.snap()
	var i := 0
	for id in _ids(b):
		var sv = b.views[id]
		sv.set_process(false)
		sv.fx_clock = clock
		sv.bob_seed = i * 0.41
		sv._bob_time = clock.now
		sv._sway_mix = 1.0
		sv._sway_last = {}
		sv._sway_v = Vector3.ZERO
		sv._motion_fx_step = -1
		sv._ease_rest(100.0)
		sv._ease_rest(100.0)
		for puff: Dictionary in sv.puffs:
			puff.t = 1e6
		if not sv.squad_kind.is_empty():
			sv.hull.clock = 40.0
			sv.hull.sample_t = 0.0
			sv.hull._attitudes.clear()
			sv.hull._patrol_blend = sv.hull.patrol_target
			sv.hull.step(0.0)
			sv._guard_mix = 1.0 if is_instance_valid(sv.guard_carrier) else 0.0
		i += 1
	b._plate_proj_cache.clear()
	b._mark_inputs.clear()
	b.hud.plates_root._layout_dirty = true


func _ids(b: Node) -> Array:
	var ids: Array = b.views.keys()
	ids.sort()
	return ids


# One scripted frame. Returns the pointer.
func _direct(b: Node, f: int) -> Vector2:
	var ids := _ids(b)
	var foes := ids.filter(func(id: String) -> bool: return b.VU[id]["side"] == "enemy")
	var mine := ids.filter(func(id: String) -> bool: return b.VU[id]["side"] == "player" and not b.VU[id]["squadron"])
	var c = b.cam
	match f:
		60: b.sel = mine[2]
		90: c.r = 90.0; c.snap()
		115: c.r = 26.0; c.snap()
		130: c.r = 64.0; c.snap()
		140: c.r = 170.0; c.t = Vector3(20, 0, -15); c.snap()
		180: b.target = foes[1]
		190: b.target = ""; b.aim = {"t": foes[2], "a": b.sel}
		200: b.aim = {}
		205: b.disp[foes[0]]["hp"] *= 0.4; b.disp[mine[1]]["shp"] = 0.0
		210: b._plate_state[foes[3]].sync = 30; b._plate_state[foes[3]].pd = 1
		215: b.plate_odds = {foes[0]: 72, foes[4]: 55}
		225: b.plate_odds = {}
		230: b.views[foes[5]].visible = false
		238: b.views[foes[5]].visible = true
		242: b.disp[mine[0]]["regenLock"] = true
		245: b.views[foes[1]].L *= 3.0; b.views[mine[4]].half_h *= 4.0
		249: b.views[foes[1]].L /= 3.0; b.views[mine[4]].half_h /= 4.0
		250, 262: b.hud.log_panel.visible = not b.hud.log_panel.visible
		300: b.cine_saved = {"x": 1}; b._cut_plate_target = foes[1]; b._cut_plate_attacker = mine[0]
		308: b.cine_saved = {}; b._cut_plate_target = ""; b._cut_plate_attacker = ""
		350: c.t = Vector3(120, 0, 60); c.snap()
	if f in [60, 180, 290]:
		for id in ids:
			b.views[id].set_selected(id == b.sel)
	if f > 90 and f < 115:
		c.a += 0.02
		c.snap()
	if f > 150 and f < 178:
		c.t += Vector3(1.1, 0, 0.6)
		c.snap()
	if f >= 250 and f < 285:
		b.views[mine[3]].position += Vector3(0.7, 0, 0.3)
		b.views[foes[6]].rotation.y += 0.02
	if f >= 275 and f < 295:
		b.views[foes[7]].hull_pivot.rotation.z = 0.05 * sin(f * 0.6)
	if f >= 318 and f < 348:
		return Vector2(200 + (f - 318) * 60, 300 + (f - 318) * 26)
	return Vector2(900, 500) if f >= 20 and f < 318 else Vector2(-10, -10)


func _pass(b: Node, vs: Vector2, pointer: Vector2) -> int:
	var t := Time.get_ticks_usec()
	b._board_marks(true)
	b._wave_marks(vs)
	b._ship_plates(vs, pointer, true)
	b.hud.place_wave_tag()
	b._step_battle_framing()
	return Time.get_ticks_usec() - t


func _seen(b: Node) -> Dictionary:
	var out := {"hidden": b.hud.plates_root.hidden_count, "layouts": b.hud.plates_root.layout_passes, "far": b._board_far(b.cam.t)}
	for r in b.hud.plates_root._last_blockers:
		out["panel %s" % r] = true
	for i in b.hud._edge_guides.size():
		out["guide %d" % i] = b.hud._edge_guides[i]
	for id in b.views:
		var p = b.hud.plates_root.plates.get(id)
		out["plate " + id] = [p.position, p.size, p.full, p.state] if p != null and p.visible else []
		var sv = b.views[id]
		out["mark " + id] = [sv.marker.visible, sv.ring.visible, sv.ring.scale, sv._board_mark_alpha]
	return out


# Every step is called by hand and no engine frame runs in between: the two battles opened seconds apart, and their panels
# still refresh on real time.
func _fight(pair: Array) -> void:
	var clock := Clock.new()
	root.add_child(clock)
	for b in pair:
		_hold_still(b, clock)
	var vs := root.get_visible_rect().size
	var wrong := []
	var spent := [[], []]
	var plates := 0
	var layouts := [0, 0]
	for side in 2:
		layouts[side] = -int(pair[side].hud.plates_root.layout_passes)
	for f in FRAMES:
		clock.tick()
		var seen := []
		for side in 2:
			var b: Node = pair[side]
			b.game_t += 0.01
			var pointer := _direct(b, f)
			for id in b.views:
				seed(f)
				b.views[id]._process(0.01)
			_pass(b, vs, pointer)
			var row := _seen(b)
			row.layouts += layouts[side]
			seen.append(row)
		if f > 0:
			for key in seen[0]:
				if seen[0][key] != seen[1].get(key) and wrong.size() < 8:
					wrong.append("frame %d %s: %s, now %s" % [f, key, str(seen[0][key]).left(90), str(seen[1].get(key)).left(90)])
		plates += pair[1].hud.plates_root.visible_rects().size()
	_check(wrong.is_empty() and plates > 2000, "%d frames show the same plates, marks and guides (%d plates seen) %s" % [FRAMES, plates, "\n".join(wrong)])
	# A held camera over a living fleet: ships sway and the wings circle, as they do while the player thinks.
	for b in pair:
		b.cam.t = b.cam.home
		b.cam.snap()
	for f in 260:
		clock.tick()
		for side in ([0, 1] if f % 2 else [1, 0]):
			var b: Node = pair[side]
			b.game_t += 0.01
			for id in b.views:
				b.views[id]._process(0.01)
			var us := _pass(b, vs, Vector2(900, 500))
			if f >= 20:
				spent[side].append(us)
	for row: Array in spent:
		row.sort()
	var mid := [spent[0][120], spent[1][120]]
	print("battle.marks_and_plates, 24 ships, median: before %.3f ms, after %.3f ms a frame; mean %.3f and %.3f ms" % [mid[0] / 1000.0, mid[1] / 1000.0, _mean(spent[0]), _mean(spent[1])])
	# Measured at 57 to 69 percent. The limit leaves room for another machine's noise.
	_check(mid[1] < mid[0] * 0.85, "marks and plates cost clearly less than before (%.0f%%)" % (100.0 * mid[1] / mid[0]))
	clock.queue_free()


func _mean(us: Array) -> float:
	var sum := 0.0
	for v in us:
		sum += v
	return sum / us.size() / 1000.0


# ---- 4. packer

func _packer() -> void:
	var rng := RandomNumberGenerator.new()
	var wrong := 0
	var passes := 0
	var spent := [0, 0]
	for trial in 24:
		rng.seed = 4312 + trial
		var layers: Array[Control] = [LAYER.new(), HUD.PlatePack.new()]
		for layer in layers:
			root.add_child(layer)
		var vs := Vector2(WINDOW) if trial % 3 else Vector2(1600, 900)
		var k: float = vs.y / 1080.0
		var spread := rng.randf_range(0.25, 0.9)
		var ships := []
		for i in rng.randi_range(8, 30):
			var parts: Array[Dictionary] = []
			ships.append({"id": "x%03d" % i if i % 2 else "p%d" % i, "size": Vector2(rng.randf_range(20, 160), rng.randf_range(14, 90)),
				"at": vs * 0.5 + Vector2(rng.randf_range(-0.5, 0.5) * vs.x, rng.randf_range(-0.5, 0.5) * vs.y) * spread,
				"full": i == 1 or i == 7, "rank": 3 if i == 0 else (2 if i == 7 or i == 1 else 0), "on": true, "lost": i % 5 == 0,
				"base": {"name": "Ship %d" % i, "friend": i % 2 == 0, "sections": parts, "hunter": false, "shield_max": 10.0, "generator_lost": false},
				"v": Vector2(rng.randf_range(-2, 2), rng.randf_range(-2, 2)) if i % 6 == 0 else Vector2.ZERO})
		var blockers := []
		for i in 12:
			blockers.append(Rect2(Vector2(rng.randf() * vs.x, rng.randf() * vs.y), Vector2(rng.randf_range(60, 420), rng.randf_range(30, 200))))
		var target := Rect2()
		for f in 70:
			var s: Dictionary = ships[rng.randi() % ships.size()]
			match rng.randi() % 24:
				0: blockers = blockers.duplicate(); blockers[rng.randi() % blockers.size()].position += Vector2(30, 10)
				1: target = Rect2() if target.has_area() else Rect2(ships[0].at - Vector2(50, 40), Vector2(100, 80))
				2: s.on = not s.on
				3: s.rank = rng.randi() % 4
				4:
					for other in ships: other.at += Vector2(7.3, -3.1)
				5: s.full = not s.full
				6: s.lost = not s.lost
				7:
					for layer in layers: layer.remove_ship(s.id)
				8:
					if blockers.size() > 6: blockers = blockers.slice(0, -1)
				9: k *= 1.02
			for ship in ships:
				ship.at += ship.v
				for layer in layers:
					if ship.on:
						layer.set_ship_live(ship.id, ship.at, ship.base, false, false, ship.lost, false, 5.0, 0.5, -1, ship.full, 170.0, k, ship.rank, Rect2(ship.at - ship.size * 0.5 + Vector2(0, 6), ship.size))
					else:
						layer.set_ship_live(ship.id, Vector2.ZERO, {}, false, false, false, false, 0.0, 0.0, -1, false, 170.0, k, 0)
			var was: int = layers[0].layout_passes
			for side in 2:
				var t := Time.get_ticks_usec()
				layers[side].place(blockers, vs, k, target, false)
				spent[side] += Time.get_ticks_usec() - t
			passes += int(layers[0].layout_passes > was)
			if layers[0].layout_passes != layers[1].layout_passes or layers[0].hidden_count != layers[1].hidden_count:
				wrong += 1
			for id in layers[0].plates:
				var p = layers[0].plates[id]
				var q = layers[1].plates.get(id)
				if q == null or p.visible != q.visible or p.size != q.size or (p.visible and p.position != q.position):
					wrong += 1
		for layer in layers:
			layer.free()
	print("plate packing, %d layouts: before %.0f us, after %.0f us each" % [passes, spent[0] / float(passes), spent[1] / float(passes)])
	_check(wrong == 0 and passes > 1000, "%d random layouts seat every plate the same (%d differ)" % [passes, wrong])
