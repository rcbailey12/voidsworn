extends SceneTree
# The parent enforces a real deadline even when the battle's main thread cannot process a frame.
# CI runs this alongside another Godot check in run_checks.sh's two-worker queue.
const GUARD := preload("res://tools/ci/check_guard.gd")
const BATTLE := preload("res://scenes/battle/battle.tscn")
const API := preload("res://rules/battle_api.gd")
const SV := preload("res://render/ship_view.gd")
const FX := preload("res://fx/fx.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const STARTS := 3
const LIMIT_MS := 30_000
const CAPITAL := "res://fx/test/fixtures/C19_51_unbaked.glb.gz"
const CRUISER := "res://render/test/fixtures/T560_fx/T560_fx.glb"


func _init() -> void:
	GUARD.arm(self, "battle_deaths_2336_check", 130)
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--battle-child":
		await _child(args[1])
	else:
		await _watch()


func _watch() -> void:
	var dir := ProjectSettings.globalize_path("user://battle-deaths-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		_fail("could not create child log directory")
		return
	var log := dir.path_join("child.log")
	var deadline := Time.get_ticks_msec() + LIMIT_MS
	var pid := OS.create_process(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--log-file", log, "--script", get_script().resource_path, "--", "--battle-child", dir])
	if pid <= 0:
		_fail("could not start the battle process")
		return
	var done := 0
	while true:
		var running := OS.is_process_running(pid)
		if Time.get_ticks_msec() >= deadline:
			if running:
				OS.kill(pid)
			_fail("%s exceeded 30 s. %s" % ["start %d" % (done + 1) if done < STARTS else "process exit", _tail(log)])
			return
		while done < STARTS and FileAccess.file_exists(dir.path_join("done-%d" % (done + 1))):
			done += 1
			deadline = Time.get_ticks_msec() + LIMIT_MS
		if not running:
			break
		await create_timer(0.05).timeout
	var details := FileAccess.get_file_as_string(log)
	var code := OS.get_process_exit_code(pid)
	if code != 0 or "SCRIPT ERROR" in details or done != STARTS:
		_fail("child exit %d, %d/%d starts. %s" % [code, done, STARTS, _tail(log)])
		return
	for line in details.split("\n"):
		if line.begins_with("DEATHS_2336 "):
			print(line.strip_edges())
	print("battle_deaths_2336_check: PASS (%d/%d starts)" % [done, STARTS])
	quit(0)


func _tail(path: String) -> String:
	var lines := FileAccess.get_file_as_string(path).strip_edges().split("\n")
	return "\n" + "\n".join(lines.slice(maxi(0, lines.size() - 20)))


func _fail(message: String) -> void:
	print("battle_deaths_2336_check: FAIL " + message)
	quit(1)


func _pack_hull(source: String, output: String) -> bool:
	var data := FileAccess.get_file_as_bytes(source)
	if source.ends_with(".gz"):
		data = data.decompress_dynamic(-1, FileAccess.COMPRESSION_GZIP)
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if data.is_empty() or doc.append_from_buffer(data, source.get_base_dir(), state) != OK:
		return false
	var hull := doc.generate_scene(state)
	var packed := PackedScene.new()
	var ok := packed.pack(hull) == OK and ResourceSaver.save(packed, output) == OK
	hull.free()
	return ok


func _child(dir: String) -> void:
	Engine.max_fps = 120
	var capital := dir.path_join("capital.scn")
	var cruiser := dir.path_join("cruiser.scn")
	if not _pack_hull(CAPITAL, capital) or not _pack_hull(CRUISER, cruiser):
		_fail("could not pack hull fixtures")
		return
	# Use the authored fixture even on CI where the installed fleet is missing. Load it as an A4 kit so the battle
	# exercises threaded file load, worker instancing, hull sampling and overlapping cuts without placeholder hulls.
	var kits: Dictionary = SV.manifest().get_or_add("ships", {})
	kits["C19_51"] = {"res": capital}
	var hull_table := preload("res://render/hull_table.gd")
	for cycle in range(1, STARTS + 1):
		var start := Time.get_ticks_msec()
		var api := API.new()
		if api.load_rules() != "":
			_fail("could not load rules")
			return
		api.new_battle_scenario({"seed": 4207, "sector": 3, "admiral": "vex", "fleet": ["harrow", "warden", "warden"],
			"enemies": ["c_boss", "c_raider", "c_raider"], "fac": "corsair", "obj": "rout",
			"shape": "open", "map": "storm", "dep": "line", "kind": "battle"}, 4207)
		var victims: Array[String] = []
		for unit: Dictionary in api.view().get("units", []):
			var code: String = hull_table.code_for(str(unit["fac"]), str(unit["cls"]))
			if code != "C19_51":
				kits[code] = {"res": cruiser}
			if str(unit["tpl"]) in ["c_boss", "harrow"] and not bool(unit["squadron"]):
				victims.append(str(unit["id"]))
		var battle := BATTLE.instantiate()
		battle.external = true
		battle.args.merge({"quality": "low", "no-tips": true, "sliced-load": true}, true)
		root.add_child(battle)
		battle.begin_with(api)
		var fx: FX = battle.gfx
		fx.defer_initial_cuts = true
		fx.defer_shields = true
		while (battle.warming or battle.busy) and battle.errors.is_empty():
			await process_frame
		if not battle.errors.is_empty() or fx.ships.size() < 4 or victims.size() != 2:
			_fail("battle %d did not build its fleet: %s" % [cycle, battle.errors])
			return
		# Headless battle warm-up omits the renderer-facing section, so explicitly run its worker preparation.
		var prepared = await fx.call("prepare_battle_hulls")
		if prepared == false:
			_fail("battle %d did not prepare its hulls: %s" % [cycle, fx.prep_step])
			return
		for id in victims:
			fx.death(id, "big")
		while fx.wreck_pieces(victims[0]) == 0 or fx.wreck_pieces(victims[1]) == 0:
			await process_frame
		var pieces := fx.wreck_pieces(victims[0]) + fx.wreck_pieces(victims[1])
		battle.queue_free()
		await process_frame
		while FX.retired_count() > 0 or SV.retired_build_count() > 0:
			await process_frame
		if is_instance_valid(battle):
			_fail("battle %d was not freed" % cycle)
			return
		print("DEATHS_2336 start=%d pieces=%d elapsed_ms=%d" % [cycle, pieces, Time.get_ticks_msec() - start])
		var marker := FileAccess.open(dir.path_join("done-%d" % cycle), FileAccess.WRITE)
		if marker == null:
			_fail("could not report completed start %d" % cycle)
			return
		marker.close()
	STATIC_CACHES.clear_all()
	quit(0)
