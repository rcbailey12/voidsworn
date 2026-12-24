extends SceneTree
# godot --headless --path godot --script res://scenes/battle/test/headless_texture_3212_check.gd
# Issue 3212 run 2: Godot's headless dummy renderer uses non-thread-safe RID_Owner tables for TextureStorage
# (texture_2d_initialize: Parameter "t" is null) and MeshStorage (mesh_set_blend_shape_mode: Parameter "m" is null).
# Headless battles must not launch background beacon/station/terrain threaded loads or bot-run worker wreck ArrayMesh
# builds that race main-thread textures and meshes. Real windowed runs keep all threaded prefetch and worker uploads.

const GUARD := preload("res://tools/ci/check_guard.gd")
const API := preload("res://rules/battle_api.gd")
const BattleScene := preload("res://scenes/battle/battle.tscn")
const Board := preload("res://render/board.gd")
const A4P := preload("res://assets/ships/a4_props.gd")
const FX := preload("res://fx/fx.gd")
const DEATH := preload("res://fx/fx_death.gd")
const SV := preload("res://render/ship_view.gd")
const HT := preload("res://render/hull_table.gd")
const STUB := "res://render/test/fixtures/beacon/beacon_stub.tscn"


class ErrWatch extends Logger:
	var errors: Array[String] = []
	var _mutex := Mutex.new()

	func _log_error(function: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _script_backtraces: Array) -> void:
		if error_type == Logger.ERROR_TYPE_WARNING:
			return
		var msg := "%s (%s:%d) %s" % [rationale if rationale != "" else code, file.get_file(), line, function]
		if msg.begins_with("placeholder hull:"):
			return
		_mutex.lock()
		errors.append(msg)
		_mutex.unlock()

	func _log_message(_message: String, _error: bool) -> void:
		pass


var failures := 0


func _init() -> void:
	GUARD.arm(self, "headless_texture_3212_check", 60)
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	print(("PASS " if ok else "FAIL ") + msg)
	if not ok:
		failures += 1


func _make_mesh() -> ArrayMesh:
	var box := BoxMesh.new()
	box.size = Vector3(12.0, 2.0, 4.0)
	box.subdivide_width = 4
	box.subdivide_depth = 2
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, box.get_mesh_arrays())
	return am


func _drain_a4p() -> void:
	for p in A4P._pending.keys():
		while ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			OS.delay_msec(1)
		if ResourceLoader.load_threaded_get_status(p) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			ResourceLoader.load_threaded_get(p)
	A4P._pending.clear()


# 6. Issue 4486: a sliced headless battle reads its ArrayMesh hulls on the main thread, never on a loader thread.
func _sliced_hulls() -> void:
	var api := API.new()
	api.load_rules()
	api.new_battle_scenario({"seed": 4486, "sector": 1, "admiral": "vex", "fleet": ["penitent", "warden"],
		"fac": "hullbreakers", "obj": "rout", "shape": "open", "map": "belt", "dep": "line", "kind": "battle", "undo": true}, 4486)
	var hull := MeshInstance3D.new()
	hull.mesh = _make_mesh()
	var scene := PackedScene.new()
	scene.pack(hull)
	hull.free()
	var old_man = SV._manifest
	var ships := {}
	for u: Dictionary in api.view()["units"]:
		var code: String = HT.template_code(str(u["fac"]), str(u["cls"]), str(u.get("tpl", "")), {})
		if code != "" and not ships.has(code):
			var path := OS.get_temp_dir().path_join("vs_4486_%d_%s.scn" % [OS.get_process_id(), code])
			ResourceSaver.save(scene, path)
			ships[code] = {"res": path}
	SV._manifest = {"ships": ships}
	var b := BattleScene.instantiate() as Node3D
	b.external = true
	b.args.merge({"sliced-load": true, "noworld": true, "nofx": true, "no-tips": true}, true)
	root.add_child(b)
	b._begin(api)
	_check(ships.size() >= 2 and SV._prefetched_loads.is_empty() and SV._queued_loads.is_empty() and not b._preload.values().has(null),
		"headless sliced battle keeps %d ArrayMesh hulls off loader threads (loading=%d, queued=%d)" % [
			ships.size(), SV._prefetched_loads.size(), SV._queued_loads.size()])
	while b.warming and b.errors.is_empty():
		await process_frame
	_check(b.errors.is_empty() and b.views.size() == api.view()["units"].size(),
		"the sliced battle still builds every ship (%d views, errors=%s)" % [b.views.size(), str(b.errors)])
	b.stop_build()
	b.queue_free()
	await process_frame
	await process_frame
	SV.drain_build()
	SV._manifest = old_man
	for row: Dictionary in ships.values():
		DirAccess.remove_absolute(row["res"])


func _run() -> void:
	var watch := ErrWatch.new()
	OS.add_logger(watch)

	# 1. Hold + station battle start in headless must not launch threaded beacon/station prefetch.
	A4P._pending.clear()
	A4P._man = {"ships": {"O3_11": {"res": STUB}}}
	var api := API.new()
	var rerr := api.load_rules()
	_check(rerr == "", "rules loaded (%s)" % rerr)
	api.new_battle_scenario({"seed": 1000, "sector": 1, "admiral": "vex", "fleet": ["penitent", "warden"],
		"fac": "hullbreakers", "obj": "hold", "shape": "open", "map": "station", "dep": "line", "kind": "battle", "undo": true}, 1000)
	var b := BattleScene.instantiate() as Node3D
	b.external = true
	b.bot = true
	b.args["sliced-load"] = true
	b.args["noworld"] = true
	b.args["nofx"] = true
	root.add_child(b)
	b._begin(api)
	_check(A4P._pending.is_empty(), "headless Hold+Station battle start skips threaded prop prefetch (pending=%s)" % str(A4P._pending.keys()))
	_drain_a4p()
	b.stop_build()
	b.queue_free()
	await process_frame
	await process_frame

	# 2. Synchronous headless Hold board build still loads and places the beacon on the main thread.
	var board := Board.new()
	board.props_world = true
	root.add_child(board)
	await board.build(api, true, {})
	_check(board._terrain_loads.is_empty(), "headless sliced board.build skips threaded terrain prefetch")
	var beacons := board.find_children("relay_beacon", "", true, false)
	_check(beacons.size() == 1, "headless Hold board still places relay_beacon synchronously (count=%d)" % beacons.size())
	board.queue_free()
	await process_frame
	A4P._man = null

	# 3. When built station scenes exist (e.g. on the PC), Battle 9's station setup skips threaded station prefetch headless.
	if ResourceLoader.exists(A4P.T2_PATH):
		var api_st := API.new()
		api_st.load_rules()
		api_st.new_battle_scenario({"seed": 60599732, "sector": 2, "admiral": "vex", "fleet": ["penitent", "warden"],
			"fac": "hullbreakers", "obj": "ambush", "shape": "open", "map": "station", "dep": "line", "kind": "boss", "undo": true}, 60599732)
		var bs := BattleScene.instantiate() as Node3D
		bs.external = true
		bs.bot = true
		bs.args["sliced-load"] = true
		bs.args["noworld"] = true
		bs.args["nofx"] = true
		root.add_child(bs)
		bs._begin(api_st)
		_check(A4P._pending.is_empty(), "headless station battle skips threaded station prefetch (pending=%s)" % str(A4P._pending.keys()))
		_drain_a4p()
		bs.stop_build()
		bs.queue_free()
		await process_frame
		await process_frame

	# 4. Headless bot runs (async_shield_skins=true) must not build death cut ArrayMeshes on worker threads.
	var fx_bot := FX.new()
	fx_bot.manual = true
	fx_bot.async_shield_skins = true
	root.add_child(fx_bot)
	fx_bot.setup({"quality": "low"})
	var holder := Node3D.new()
	root.add_child(holder)
	var hull := MeshInstance3D.new()
	hull.mesh = _make_mesh()
	holder.add_child(hull)
	var core := Marker3D.new()
	core.name = "hp_core"
	holder.add_child(core)
	fx_bot.add_ship("bot-1", holder, {"faction": "hullbreakers", "cls": "Cruiser", "shielded": false, "cut_on_arrival": false})
	var ship = fx_bot.ship("bot-1")
	DEATH.precompute(fx_bot, ship, "blast", false, null, false)
	var cut = ship.get_meta("cut_work", null)
	_check(cut != null and not cut.build_live_meshes,
		"headless bot death cut keeps ArrayMesh creation off workers (build_live_meshes=%s)" % str(cut.build_live_meshes if cut != null else null))
	fx_bot.release(true)
	fx_bot.queue_free()
	holder.queue_free()
	await process_frame

	# 5. Non-bot live cut path keeps worker mesh builds (battle_cut_frames_2336_check contract).
	var fx_live := FX.new()
	fx_live.manual = true
	fx_live.async_shield_skins = false
	root.add_child(fx_live)
	fx_live.setup({"quality": "low"})
	var holder2 := Node3D.new()
	root.add_child(holder2)
	var hull2 := MeshInstance3D.new()
	hull2.mesh = _make_mesh()
	holder2.add_child(hull2)
	var core2 := Marker3D.new()
	core2.name = "hp_core"
	holder2.add_child(core2)
	fx_live.add_ship("live-1", holder2, {"faction": "hullbreakers", "cls": "Cruiser", "shielded": false, "cut_on_arrival": false})
	var ship2 = fx_live.ship("live-1")
	DEATH.precompute(fx_live, ship2, "blast", false, null, false)
	var cut2 = ship2.get_meta("cut_work", null)
	_check(cut2 != null and cut2.build_live_meshes, "non-bot live death cut keeps worker mesh builds enabled")
	fx_live.release(true)
	fx_live.queue_free()
	holder2.queue_free()
	await process_frame

	await _sliced_hulls()

	FX.drain_retired()
	OS.remove_logger(watch)
	_check(watch.errors.is_empty(), "zero engine errors during headless battle start and cut prep (got %d: %s)" % [watch.errors.size(), str(watch.errors)])
	print("headless_texture_3212_check: %s (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures > 0 else 0)
