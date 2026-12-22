extends SceneTree
# Issue 4325 (Perf Hill-Climb E1): the first battle's load runs its long jobs at the same time and changes nothing it draws.
#   1. the opening threat map of a stage's first battle is worked out under the cover, equal to the map worked out on the
#      main thread, and no rules read races its worker;
#   2. hull debris and that map are waited for after the hulls are prepared and before the cover drops: from the last
#      covered phase on nothing is pending and no mesh is still held back. A left battle stops the wait at once;
#   3. a battle parked mid-load hands its workers on without waiting, and the same stage then loads a battle cleanly;
#   4. a hole's derelict is cut on a worker ahead of the blockers: the same board, node for node, with one cut; a repeat
#      starts none, and a board that leaves mid-cut never waits for it;
#   5. main.gd's read-ahead: one file at a time, at most AHEAD_KEEP held, nothing twice, missing files skipped, nothing
#      while a battle or the title's backdrop loads, everything released at the quit, a file that failed too;
#   6. debris or a threat map that never ends stops the load under its cover, each on its own limit, with nothing left;
#   7. a stage left mid-cut stops the board's cut and hands its file requests on at once, and the same stage built again
#      in that same frame has one set of blockers and keeps its own cut;
#   8. a wreck file still loading at the limit is handed on and its hull skipped, never waited for on the main thread.
# Headless never loads scenes on workers (issue 3212), so 5 uses plain files and 4 cuts a stand-in hull.

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const Battle := preload("res://scenes/battle/battle.gd")
const Board := preload("res://render/board.gd")
const Main := preload("res://main/main.gd")
const Host := preload("res://main/campaign_host.gd")
const StageIn := preload("res://render/stage_in.gd")
const FX := preload("res://fx/fx.gd")
const SV := preload("res://render/ship_view.gd")
const StaticCaches := preload("res://render/static_caches.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const BV := preload("res://world/blocker_visuals.gd")

const LIMIT_MS := 120000
const HULK := "H8_23"
const STUB := "res://render/test/fixtures/beacon/beacon_stub.tscn"


# Rules whose threat map takes long enough to be running at any chosen moment of the load. Only ever slow on a worker.
class SlowApi extends API:
	var slow_ms := 0
	var held := false   # until the check lets go; the limit only ends a broken run
	func threat_both(only_id = null) -> Dictionary:
		if not Thread.is_main_thread():
			OS.delay_msec(slow_ms)
			var t0 := Time.get_ticks_msec()
			while held and Time.get_ticks_msec() - t0 < 60000:
				OS.delay_msec(5)
		return super(only_id)


# Files read on a worker: a "slow" one stays in progress until the check opens it, a "bad" one then fails.
class HeldLoader extends ResourceFormatLoader:
	static var open := false
	func _get_recognized_extensions() -> PackedStringArray:
		return PackedStringArray(["held4325"])
	func _exists(path: String) -> bool:
		return path.ends_with(".held4325")
	func _load(path: String, _original: String, _sub_threads: bool, _cache_mode: int) -> Variant:
		var t0 := Time.get_ticks_msec()
		while "slow" in path and not open and Time.get_ticks_msec() - t0 < 5000:
			OS.delay_msec(2)
		return ERR_FILE_CORRUPT if "bad" in path else Curve.new()


class ProbeBattle extends Battle:
	var phases: Array[String] = []
	var wait_from := ""          # the phase before the covered wait
	var pending_after := "unset"
	var hold_debris := false     # the debris install never ends
	func _process(delta: float) -> void:
		if phases.is_empty() or phases.back() != load_phase:
			phases.append(load_phase)
		super(delta)
	func _covered_work(gen: int, threat: bool) -> void:
		wait_from = load_phase
		if hold_debris:
			while world.ship_debris_pending():
				await get_tree().process_frame
			world._living._installing = true
		await super(gen, threat)
		pending_after = "debris %s, threat %s" % [world != null and world.ship_debris_pending(), _threat_tid >= 0]


class StubBattle extends Battle:
	var timed_out: Array[String] = []
	func _ready() -> void:
		set_process(false)
	func _load_worker_timeout(what: String) -> void:
		timed_out.append(what)
		_build_gen += 1


class StubWorld extends Node3D:
	var pending := true
	func ship_debris_pending() -> bool:
		return pending


class StubRules extends RefCounted:
	var v := {}
	func view() -> Dictionary:
		return v
	func world_info() -> Dictionary:
		return {"seed": 4325}


class MainHost extends Main:
	func _ready() -> void:
		set_process(false)


class StubShow extends Node:
	var showcase_ready := false


class HostMain extends Node:
	class Music extends RefCounted:
		func play_map(_sector := 1) -> void: pass
	var args := {}
	var music := Music.new()
	var asked: Array = []
	func hulks_ahead(factions: Array) -> void: asked.append(factions)


class Camp extends RefCounted:
	var page := {"kind": "map"}
	var RUN = {"sector": 2, "fac": "chorus", "map": {"fac": "eclipse"}}
	var modal_d = null
	func set_teaching_tips(_on) -> void: pass


var failures := 0
var held_loader := HeldLoader.new()


func _init() -> void:
	GUARD.arm(self, "battle1_load_4325_check", 400)
	ResourceLoader.add_resource_format_loader(held_loader)
	_run.call_deferred()


func _check(ok: bool, what: String) -> void:
	if ok:
		print("  ok: ", what)
	else:
		failures += 1
		printerr("FAIL: ", what)


# Frames until `done` says so; false when it never does.
func _until(done: Callable, limit_ms := LIMIT_MS) -> bool:
	var t0 := Time.get_ticks_msec()
	while not done.call():
		if Time.get_ticks_msec() - t0 > limit_ms:
			return false
		await process_frame
	return true


func _run() -> void:
	await _covered_wait()
	var b := await _stage_loads()
	await _left_mid_cut(b)
	await _stuck_load(b, "hull debris")
	await _stuck_load(_new_stage(), "opening threat map")
	await _hole_cut()
	await _stuck_wreck()
	await _read_ahead()
	await _failed_reads()
	_host_asks()
	var workers := func() -> int: return FX.retired_count() + SV.retired_build_count() + Battle._detached_thinks.size()
	_check(await _until(func() -> bool: return workers.call() == 0, 30000), "no retired worker is left")
	ResourceLoader.remove_resource_format_loader(held_loader)
	StaticCaches.clear_all()
	await process_frame
	print("battle1_load_4325_check: %s" % ("PASS" if failures == 0 else "FAIL (%d)" % failures))
	quit(0 if failures == 0 else 1)


# 2, on its own: the wait ends with the work, and at once for a battle that was left.
func _covered_wait() -> void:
	var b := StubBattle.new()
	b.world = StubWorld.new()
	b.add_child(b.world)
	root.add_child(b)
	var ended := [false]
	var wait := func() -> void:
		ended[0] = false
		await b._covered_work(b._build_gen, false)
		ended[0] = true
	wait.call()
	for i in 5: await process_frame
	_check(not ended[0] and b.load_phase == "hull_debris", "the cover waits while debris is still being cut")
	b.world.pending = false
	_check(await _until(func() -> bool: return ended[0], 2000), "the wait ends with the debris")
	b.world.pending = true
	wait.call()
	await process_frame
	b._build_gen += 1   # stop_build, park_stage and a newer build all move it on
	await process_frame
	await process_frame
	_check(ended[0], "a left battle stops waiting at once")

	# 6: the debris ends late and the map later still, each inside its own limit but past one shared limit
	b.covered_work_ms = 1500
	b.world.pending = true
	b._threat_tid = 1
	var both := func() -> void:
		ended[0] = false
		await b._covered_work(b._build_gen, true)
		ended[0] = true
	both.call()
	await create_timer(1.0).timeout
	b.world.pending = false
	await create_timer(1.0).timeout
	_check(not ended[0] and b.load_phase == "opening_threat_wait", "the threat map's limit starts when the debris is in")
	b._threat_tid = -1
	_check(await _until(func() -> bool: return ended[0], 2000) and b.timed_out.is_empty(), "both waits end in time (%s)" % str(b.timed_out))
	b.covered_work_ms = 100
	b.world.pending = true
	both.call()
	_check(await _until(func() -> bool: return ended[0], 10000) and b.timed_out == ["hull debris"] and b.world.pending,
		"debris that never ends stops the load (%s)" % str(b.timed_out))
	b.world = null
	b.free()


func _scenario() -> Dictionary:
	return {"seed": 4242, "sector": 1, "admiral": "vex", "fleet": ["penitent", "harrow", "warden"], "fac": "hullbreakers",
		"obj": "rout", "shape": "open", "map": "belt", "dep": "line", "kind": "battle", "undo": true}


func _api(slow_ms: int) -> SlowApi:
	var a := SlowApi.new()
	a.load_rules()
	a.structured_events = true
	a.new_battle_scenario(_scenario(), 4242)
	a.slow_ms = slow_ms
	return a


func _held_back(b: Node) -> int:
	return b.find_children("*", "GeometryInstance3D", true, false).filter(
		func(n: Node) -> bool: return n.has_meta(StageIn.META)).size()


func _new_stage() -> ProbeBattle:
	var b := ProbeBattle.new()
	b.stage_mode = true
	b.external = true
	b.softlock_s = 1.0e9
	b.args = {"sliced-load": true, "quality": "high", "no-tips": true, "taa": false}
	root.add_child(b)
	return b


# 1 to 3 on a real sliced load of a kept stage, which it hands back loaded.
func _stage_loads() -> ProbeBattle:
	Battle.r_audit = {"checked": 0, "violations": 0, "first": ""}
	var b := _new_stage()
	var fresh := _api(0)
	var want: Dictionary = fresh.threat_both()

	b.begin_with(_api(150))
	var late := []
	var t0 := Time.get_ticks_msec()
	while b.cover_drop_us < 0 and Time.get_ticks_msec() - t0 < LIMIT_MS:
		await process_frame
		if b.load_phase in ["camera_back", "settle"] and (b.world.ship_debris_pending() or b._threat_tid >= 0 or _held_back(b) > 0):
			late.append(b.load_phase)
	_check(b.cover_drop_us > 0 and b.stage_battles == 1, "the stage's first battle loads (phase %s)" % b.load_phase)
	print("  phases: ", b.phases)
	_check(b._threat_version == int(b.api.version) and b._opening_threat_ver == int(b.api.version),
		"battle 1 has its opening threat map when the cover drops")
	_check(b._threat_cache == want["dmg"] and b._danger == want["n"] and b._danger_attackers == want["attackers"] and not b._danger.is_empty(),
		"the map from the worker equals the one from the main thread (%d hexes)" % b._danger.size())
	_check(int(Battle.r_audit["checked"]) > 0 and int(Battle.r_audit["violations"]) == 0,
		"no rules read raced the worker (%s)" % str(Battle.r_audit))
	_check("prepare_hulls" in b.phases and b.wait_from in ["prepare_hulls", "shield_skins"],
		"the load waits for its workers after the hulls are prepared (from %s)" % b.wait_from)
	_check(b.pending_after == "debris false, threat false", "both are in before the camera comes back (%s)" % b.pending_after)
	_check(late.is_empty(), "nothing is pending or held back from camera_back on (%s)" % str(late))
	_check(not b.world._debris_ships.is_empty() and b.world._living._wreck_slots.is_empty()
		and b.world._living.get_node_or_null("HullDebris") != null, "this board has its painted hull debris")

	# 3. leave during the load, early and late, with the threat worker still running
	for phase in ["pull_back", "prepare_hulls"]:
		b.park_stage()
		_check(b.reset_encounter(), "the stage resets")
		b.args = {"sliced-load": true, "quality": "high", "no-tips": true, "taa": false}
		b.unpark_stage()
		b._stage_opening_threat = {}   # or a repeat reuses the map and starts no worker
		b.begin_with(_api(4000))
		var reached: bool = await _until(func() -> bool: return b.load_phase == phase and b._threat_tid >= 0, 60000)
		_check(reached and not WorkerThreadPool.is_task_completed(b._threat_tid), "left at %s with the threat worker running" % phase)
		var t1 := Time.get_ticks_msec()
		b.park_stage()
		var held := Time.get_ticks_msec() - t1
		_check(held < 1000 and b._threat_tid < 0 and Battle._detached_thinks.size() == 1,
			"parking at %s hands the worker on without waiting (%d ms)" % [phase, held])
		_check(b.board._hole_cuts.is_empty() and b.board._hole_todo.is_empty() and b.board._terrain_loads.is_empty()
			and b.board._wreck_loads.is_empty(), "the parked board holds no job")
		for i in 3: await process_frame
		_check(b.cover_drop_us < 0, "the parked load never drops its cover")
		_check(await _until(func() -> bool: return Battle._detached_thinks.is_empty(), 30000), "the worker is joined once it ends")
	_check(b.reset_encounter(), "the stage resets after a left load")
	b.args = {"sliced-load": true, "quality": "high", "no-tips": true, "taa": false}
	b.unpark_stage()
	b._stage_opening_threat = {}
	b.begin_with(_api(0))
	_check(await _until(func() -> bool: return b.cover_drop_us > 0), "the next battle on that stage loads (phase %s)" % b.load_phase)
	_check(b._threat_cache == want["dmg"] and b._danger == want["n"] and not b.world.ship_debris_pending(), "with its map and debris in")
	_check(int(Battle.r_audit["violations"]) == 0, "still no raced rules read (%s)" % str(Battle.r_audit))
	return b


# 6 on a real load.
func _stuck_load(b: ProbeBattle, what: String) -> void:
	var a := _api(0)
	a.held = what == "opening threat map"
	b.hold_debris = not a.held
	b.covered_work_ms = 300
	b.begin_with(a)
	_check(await _until(func() -> bool: return b._rules_halt_shown or b.cover_drop_us > 0) and b._rules_halt_shown,
		"%s that never ends stops the load (phase %s)" % [what, b.load_phase])
	_check(str(b.errors).contains("timed out during " + what), "and says why (%s)" % str(b.errors))
	_check(b.recovery_worker_active() == a.held and not b.world.ship_debris_pending(),
		"a running threat worker is not waited for, and no debris is left to join")
	for i in 5: await process_frame
	_check(b.cover_drop_us < 0 and not "camera_back" in b.phases, "the cover never drops (%s)" % str(b.phases))
	_check(int(Battle.r_audit["violations"]) == 0, "and the recovery screen reads no rules the worker owns (%s)" % str(Battle.r_audit))
	a.held = false
	_check(await _until(func() -> bool: return b._threat_tid < 0, 30000) and (what == "hull debris" or b._threat_version < 0),
		"the late worker is joined and its map is not shown")
	b.park_for_recovery()
	b.queue_free()
	await process_frame


func _blockers(board: Node3D) -> int:
	return board.props.get_children().filter(func(n: Node) -> bool: return n is BV).size()


# 7: a real stage, with a board that has a derelict to cut.
func _left_mid_cut(b: ProbeBattle) -> void:
	var old_man = _stub_hulls()
	var board = b.board
	var slow := "user://slow_board.held4325"
	var again := func() -> void:
		_check(b.reset_encounter(), "the stage resets")
		b.args = {"sliced-load": true, "quality": "high", "no-tips": true, "taa": false}
		b.unpark_stage()
	# main.gd leaves a stage with park_stage, and any other battle with stop_build
	for leave in ["park_stage", "stop_build"]:
		if leave == "park_stage":
			b.park_stage()
			again.call()
		BV.HD.clear_static()
		Board.clear_static()
		HeldLoader.open = false
		board.build(_hole_rules(), true)
		var cutting: bool = await _until(func() -> bool: return board._hole_cuts.size() == 1, 10000)
		var cut: Dictionary = board._hole_cuts[0] if cutting else {}
		ResourceLoader.load_threaded_request(slow, "", false)
		board._wreck_loads.append(slow)
		var running: bool = cutting and not WorkerThreadPool.is_task_completed(cut["task"])
		b.call(leave)
		_check(running and cut["abort"].cancelled() and board._hole_cuts.is_empty() and board._hole_todo.is_empty() and FX.retired_count() > 0,
			"%s stops the board's cut at once" % leave)
		_check(board._terrain_loads.is_empty() and board._wreck_loads.is_empty() and SV.retired_build_count() > 0,
			"%s hands the board's file requests on" % leave)
		HeldLoader.open = true
		if leave == "stop_build":
			for i in 5: await process_frame
			_check(_blockers(board) == 0, "the left build goes no further")
			break
		again.call()   # in the same frame, before the left build's step wakes
		board.build(_hole_rules(), true)
		var seen := [false, true]
		_check(await _until(func() -> bool:
			if not board._hole_cuts.is_empty():
				seen[0] = true
			elif seen[0] and not board.build_us.has("hole_cut_wait"):
				seen[1] = false
			return board.build_us.has("look"), 30000), "the stage's next board is built")
		_check(seen == [true, true], "and keeps its own cut until it is used (%s)" % str(seen))
		_check(_blockers(board) == 1, "with one set of blockers (%d)" % _blockers(board))
	_check(await _until(func() -> bool: return FX.retired_count() == 0 and SV.retired_build_count() == 0, 30000)
		and ResourceLoader.load_threaded_get_status(slow) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE, "the left work is joined and collected")
	A4P._man = old_man
	BV.hulk_stock.clear()
	b.park_stage()
	again.call()


# 8
func _stuck_wreck() -> void:
	var old_man = A4P._man
	var slow := "user://slow_wreck.held4325"
	var ready := "user://ready_wreck.held4325"
	A4P._man = {"ships": {HULK: {"res": slow}, "V15_37": {"res": STUB}}}
	var board := Board.new()
	board.props_world = true
	root.add_child(board)
	var rules := _hole_rules()
	rules.v["map"] = {}
	rules.v["units"].append({"id": "b", "fac": "sunward", "side": "enemy", "q": 5, "r": 0})
	board.build(rules)
	var cam := Camera3D.new()
	root.add_child(cam)
	HeldLoader.open = false
	# the finished one is read first: a small pool reads one file at a time
	ResourceLoader.load_threaded_request(ready, "", false)
	_check(await _until(func() -> bool: return ResourceLoader.load_threaded_get_status(ready) == ResourceLoader.THREAD_LOAD_LOADED, 5000), "one wreck file is in")
	ResourceLoader.load_threaded_request(slow, "", false)
	board._wreck_loads = [slow, ready]
	board.wreck_wait_ms = 100
	await board.warm_wreck_hulks(cam, func() -> bool: return true)
	_check(ResourceLoader.load_threaded_get_status(slow) == ResourceLoader.THREAD_LOAD_IN_PROGRESS, "a wreck file still loading is not waited for")
	_check(board._wreck_loads.is_empty() and SV.retired_build_count() == 1
		and ResourceLoader.load_threaded_get_status(ready) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE, "it is handed on, and the finished one collected")
	_check(board._warm_hulks.keys() == ["V15_37"], "its hull is skipped and the other one warmed (%s)" % str(board._warm_hulks.keys()))
	HeldLoader.open = true
	_check(await _until(func() -> bool: return SV.retired_build_count() == 0, 10000)
		and ResourceLoader.load_threaded_get_status(slow) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE, "the handed on request is collected when it ends")
	board.free()
	cam.free()
	A4P._man = old_man


func _disk(c: Vector2i, rings: int) -> Array:
	var out: Array = []
	for q in range(-rings, rings + 1):
		for r in range(-rings, rings + 1):
			if absi(q + r) <= rings:
				out.append([c.x + q, c.y + r])
	return out


# Every mesh drawn under `n`: its triangles, place, colour, layers and shadow.
func _drawn(n: Node, out := []) -> Array:
	if n is MeshInstance3D and n.mesh != null:
		var row := [n.global_transform, n.layers, n.cast_shadow, n.visible]
		for i in n.mesh.get_surface_count():
			row.append(hash(n.mesh.surface_get_arrays(i)))
			var m: Material = n.get_active_material(i)
			row.append([m.albedo_color, m.roughness, m.metallic] if m is BaseMaterial3D else [m != null])
		out.append(row)
	for c in n.get_children():
		_drawn(c, out)
	return out


func _hole_rules() -> StubRules:
	var rules := StubRules.new()
	var hexes := _disk(Vector2i.ZERO, 6).map(func(c: Array) -> Dictionary: return {"q": c[0], "r": c[1]})
	rules.v = {"hexes": hexes, "terrain": {}, "units": [{"id": "a", "fac": "meridian", "side": "player", "q": -5, "r": 0}],
		"map": {"holes": [{"kind": "hulk", "cells": _disk(Vector2i.ZERO, 1)}]}}
	return rules


func _hole_board(sliced: bool) -> Board:
	var board := Board.new()
	board.props_world = true
	root.add_child(board)
	board.build(_hole_rules(), sliced)
	return board


# A stand-in for every derelict, big enough that its cut takes a while. Returns the ship manifest it replaced.
func _stub_hulls() -> Variant:
	var hull := Node3D.new()
	for part in 3:
		var mi := MeshInstance3D.new()
		var ball := SphereMesh.new()
		ball.radial_segments = 192
		ball.rings = 96
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, ball.get_mesh_arrays())
		mi.mesh = mesh
		mi.material_override = StandardMaterial3D.new()
		mi.scale = Vector3(0.5, 0.12, 0.14)
		mi.position.x = (part - 1) * 0.25
		hull.add_child(mi)
		mi.owner = hull
	var scene := PackedScene.new()
	scene.pack(hull)
	hull.free()
	var old_man = A4P._man
	var ships := {}
	for faction in A4P.HULKS:
		for code in A4P.HULKS[faction]:
			ships[code] = {"res": STUB}
			BV.hulk_stock[code] = {"scene": scene, "paint": {}, "drawn": false}
	A4P._man = {"ships": ships}
	return old_man


# 4
func _hole_cut() -> void:
	Engine.time_scale = 0.0   # the hole's loose chunks turn slowly
	var old_man = _stub_hulls()

	# left while the cut runs
	BV.HD.clear_static()
	Board.clear_static()
	var left := _hole_board(true)
	var running: bool = await _until(func() -> bool: return left._hole_cuts.size() == 1, 10000)
	var t0 := Time.get_ticks_msec()
	root.remove_child(left)
	_check(running and Time.get_ticks_msec() - t0 < 500 and left._hole_cuts.is_empty() and left._hole_todo.is_empty(),
		"a board that leaves mid-cut hands it on (%d ms)" % (Time.get_ticks_msec() - t0))
	_check(await _until(func() -> bool: return FX.retired_count() == 0, 30000), "the left cut ends")
	left.free()

	var plain := _hole_board(false)
	var want := _drawn(plain.props)
	_check(plain.blocker_visuals != null and want.size() > 7 and plain._hole_cuts.is_empty(), "the unsliced board draws the derelict (%d meshes)" % want.size())
	plain.free()
	BV.HD.clear_static()
	Board.clear_static()
	for repeat in 2:
		BV.hulk_extractions = 0
		var board := _hole_board(true)
		var started := [false]
		_check(await _until(func() -> bool:
			started[0] = started[0] or not board._hole_cuts.is_empty()
			return board.build_us.has("look"), 30000), "the sliced board is built")
		_check(started[0] == (repeat == 0) and BV.hulk_extractions == 2 - repeat,
			"%s (%d hull reads)" % ["the first board cuts ahead" if repeat == 0 else "a repeat starts no cut", BV.hulk_extractions])
		_check(_drawn(board.props) == want, "the same board node for node, build %d" % (repeat + 1))
		_check(board._hole_cuts.is_empty() and board._hole_todo.is_empty(), "no cut is held after the build")
		board.free()
	A4P._man = old_man
	BV.hulk_stock.clear()
	Engine.time_scale = 1.0


# 5
func _read_ahead() -> void:
	var files: Array[String] = []
	for i in 9:
		files.append("user://ahead_4325_%d.tres" % i)
		ResourceSaver.save(Curve.new(), files[i])
	var m := MainHost.new()
	root.add_child(m)
	m.campaign = Node.new()
	m.add_child(m.campaign)
	var most := [0, 0]
	var pump := func(frames: int) -> void:
		for i in frames:
			m._ahead_from = 0
			m._step_ahead()
			most[0] = maxi(most[0], m._ahead_kept.size())
			most[1] = maxi(most[1], m._ahead_kept.size() + m._ahead_todo.size() + (1 if m._ahead_loading != "" else 0))
			await process_frame
	var settled := func() -> bool:
		m._ahead_from = 0
		m._step_ahead()
		most[0] = maxi(most[0], m._ahead_kept.size())
		return m._ahead_todo.is_empty() and m._ahead_loading == ""

	m.load_ahead(files)
	await pump.call(10)
	_check(m._ahead_kept.is_empty() and m._ahead_loading == "", "headless reads nothing ahead on its own")
	m.ahead_headless = true
	m.load_ahead([files[0], "user://ahead_4325_missing.tres", files[0], "", files[1], files[2], files[3], files[4], files[5]])
	_check(m._ahead_todo == files.slice(0, 4), "a missing or repeated file is skipped, and %d are queued at most (%s)" % [Main.AHEAD_KEEP, str(m._ahead_todo)])
	m._ahead_from = Time.get_ticks_msec() + 60000
	m._step_ahead()
	_check(m._ahead_loading == "", "no read before the page has been quiet for a moment")
	_check(await _until(settled, 20000) and m._ahead_kept.keys() == files.slice(0, 4), "the files are read in order")
	var held: WeakRef = weakref(m._ahead_kept[files[0]])
	_check(ResourceLoader.has_cached(files[0]), "a held file answers the battle's own load from memory")
	m.load_ahead(files.slice(0, 4))
	_check(m._ahead_todo.is_empty(), "asking again reads nothing twice")
	m.load_ahead([files[4]])
	_check(await _until(settled, 10000) and m._ahead_kept.size() == Main.AHEAD_KEEP and m._ahead_kept.has(files[4])
		and held.get_ref() == null, "a new file takes the oldest one's place")

	m.battle = Node.new()
	m.load_ahead([files[5]])
	await pump.call(10)
	_check(m._ahead_loading == "" and not m._ahead_kept.has(files[5]), "nothing is read while a battle is up")
	m.battle.free()
	m.battle = null
	m.title = CanvasLayer.new()
	m.add_child(m.title)
	m.showcase = StubShow.new()
	m.add_child(m.showcase)
	await pump.call(10)
	_check(m._ahead_loading == "" and not m._ahead_kept.has(files[5]), "nothing is read while the title's backdrop loads")
	m.showcase.showcase_ready = true
	_check(await _until(settled, 10000) and m._ahead_kept.has(files[5]), "it is read once the backdrop is ready")

	# the board may ask for a file that main is still reading: each collects its own request
	m.load_ahead([files[6]])
	await _until(func() -> bool:
		m._ahead_from = 0
		m._step_ahead()
		return m._ahead_loading != "", 5000)
	_check(ResourceLoader.load_threaded_request(files[6], "", false) == OK, "a second request for the same file is accepted")
	_check(await _until(settled, 10000) and m._ahead_kept.has(files[6]), "main collects its own")
	_check(await _until(func() -> bool: return ResourceLoader.load_threaded_get_status(files[6]) == ResourceLoader.THREAD_LOAD_LOADED, 5000)
		and ResourceLoader.load_threaded_get(files[6]) == m._ahead_kept[files[6]], "and the board gets the same file")

	# the factions of the next battle, through the ship manifest
	var old_man = A4P._man
	A4P._man = {"ships": {"V15_37": {"res": files[7]}, HULK: {"res": files[8]}}}
	m.hulks_ahead(["sunward", "meridian", "eclipse"])
	_check(await _until(func() -> bool: return settled.call() and m._ahead_factions.is_empty(), 10000)
		and m._ahead_kept.has(files[7]) and m._ahead_kept.has(files[8]), "a faction's wrecks are found through the manifest, one without a file skipped")
	A4P._man = old_man
	_check(int(most[0]) <= Main.AHEAD_KEEP, "never more than %d files held (%d)" % [Main.AHEAD_KEEP, most[0]])

	var last: WeakRef = weakref(m._ahead_kept[files[8]])
	m.load_ahead([files[0]])
	await _until(func() -> bool:
		m._ahead_from = 0
		m._step_ahead()
		return m._ahead_loading != "", 5000)
	m._drop_ahead()
	m._drain_retired_prefetches_blocking(2000)
	_check(m._ahead_kept.is_empty() and m._ahead_todo.is_empty() and m._ahead_loading == "" and m.retired_prefetch_count() == 0
		and last.get_ref() == null and ResourceLoader.load_threaded_get_status(files[0]) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE,
		"the quit releases every file and leaves no request")
	m.free()
	for path in files:
		DirAccess.remove_absolute(path)


# 5, files that fail: the loader keeps a failed request until someone collects it
func _failed_reads() -> void:
	var m := MainHost.new()
	root.add_child(m)
	m.campaign = Node.new()
	m.add_child(m.campaign)
	m.ahead_headless = true
	var none := ResourceLoader.THREAD_LOAD_INVALID_RESOURCE
	var start := func(path: String) -> void:
		m.load_ahead([path])
		await _until(func() -> bool:
			m._ahead_from = 0
			if m._ahead_loading == "": m._step_ahead()
			return m._ahead_loading == path, 5000)
	var fails := func(path: String) -> bool:
		return await _until(func() -> bool: return ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_FAILED, 5000)
	var said := []   # checked once errors print again, or a failure here would not be seen
	Engine.print_error_messages = false   # the loader reports each failed file
	var path := "user://bad_step.held4325"
	await start.call(path)
	var failed: bool = await fails.call(path)
	m._step_ahead()
	said.append([failed and m._ahead_loading == "" and m._ahead_kept.is_empty() and ResourceLoader.load_threaded_get_status(path) == none,
		"a file that fails is collected and not held"])
	path = "user://bad_drop.held4325"
	await start.call(path)
	failed = await fails.call(path)
	m._drop_ahead()
	said.append([failed and m.retired_prefetch_count() == 0 and ResourceLoader.load_threaded_get_status(path) == none, "a failed file is collected at the quit"])
	path = "user://slow_bad_reap.held4325"
	HeldLoader.open = false
	await start.call(path)
	m._drop_ahead()
	var handed: bool = m.retired_prefetch_count() == 1
	HeldLoader.open = true
	failed = await fails.call(path)
	m._reap_retired_prefetches()
	said.append([handed and failed and m.retired_prefetch_count() == 0 and ResourceLoader.load_threaded_get_status(path) == none,
		"a file that fails after the quit is collected when it ends"])
	Engine.print_error_messages = true
	for row in said:
		_check(row[0], row[1])
	m.free()


# the campaign map names the two fleets of its sector, once a page
func _host_asks() -> void:
	var hm := HostMain.new()
	root.add_child(hm)
	var h := Host.new()
	h.main = hm
	h.C = Camp.new()
	h._on_changed()
	h._on_changed()
	_check(hm.asked == [["chorus", "eclipse"]], "the campaign map asks for its sector's wrecks once (%s)" % str(hm.asked))
	h.free()
	hm.free()
