extends SceneTree
# The parent enforces a real deadline even when the battle's main thread cannot process a frame.
# CI runs this alongside two other Godot checks in run_checks.sh (GODOT_SHARD_JOBS=3, plus our child = 4 Godot processes on 4 vCPUs).
const GUARD := preload("res://tools/ci/check_guard.gd")
const BATTLE := preload("res://scenes/battle/battle.tscn")
const API := preload("res://rules/battle_api.gd")
const SV := preload("res://render/ship_view.gd")
const FX := preload("res://fx/fx.gd")
const STATIC_CACHES := preload("res://render/static_caches.gd")
const STARTS := 3
# 24 green CI runs (Dec 9 2026, shard 5): 30 to 48 s total (no per-start logs); PR 3099/3159 hit 30 s before done-1.
# Cold start (spawn to ready marker before cycle 1) gets 60 s (~2x the 30 s CI failure ceiling); start 1 and later phases are bounded below.
const COLD_START_LIMIT_MS := 60_000
# Battle start 1 (ready marker to done-1) loads the capital and cruiser into the first battle: Linux shard 5 took 23.3 s
# at 601a9e23 (Artoo, job 148210799305) against 9 to 10.5 s on the PC, so it gets ~2x the hosted time. Starts 2 and 3
# and process exit get 45 s (raised from 30 s for GODOT_SHARD_JOBS=3 on 4-vCPU hosted Linux after PR #4371 hit 30029 ms
# and PR #4374 hit 30031 ms on start 3 while making progress, Refs #4377): they remain the real hang test (issue 2336).
const START1_LIMIT_MS := 50_000
const LIMIT_MS := 45_000
const GUARD_LIMIT_S := 300
const HANG_FIXTURE_COLD_MS := 15_000
const HANG_FIXTURE_STEP_MS := 500
const CAPITAL := "res://fx/test/fixtures/C19_51_unbaked.glb.gz"
const CRUISER := "res://render/test/fixtures/T560_fx/T560_fx.glb"


func _init() -> void:
	GUARD.arm(self, "battle_deaths_2336_check", GUARD_LIMIT_S)
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--battle-child":
		await _child(args[1])
	elif args.size() == 1 and args[0] == "--hang-fixture":
		if await _verify_hang_fixtures():
			print("battle_deaths_2336_check: PASS (hang fixtures verified)")
			quit(0)
	else:
		await _watch()


func _phase_name(ready: bool, done: int) -> String:
	if not ready:
		return "cold start (before start 1)"
	if done < STARTS:
		return "start %d" % (done + 1)
	return "process exit"


func _log_size_info(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"bytes": 0, "text": "0 (missing)"}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {"bytes": -1, "text": "unreadable (err=%d)" % FileAccess.get_open_error()}
	var size := f.get_length()
	f.close()
	return {"bytes": size, "text": str(size)}


func _last_log_line(path: String) -> String:
	if not FileAccess.file_exists(path):
		return "<missing>"
	var lines := FileAccess.get_file_as_string(path).replace("\r", "").split("\n")
	for i in range(lines.size() - 1, -1, -1):
		var line := lines[i].strip_edges()
		if line != "":
			line = line.replace("\"", "'")
			if line.length() > 160:
				return line.substr(0, 160) + "..."
			return line
	return "<empty>"


func _write_marker(path: String) -> bool:
	var marker := FileAccess.open(path, FileAccess.WRITE)
	if marker == null:
		return false
	marker.close()
	return true


func _cleanup_dir(dir: String) -> void:
	for name in ["hang_child.gd", "capital.scn", "cruiser.scn", "child.log", "ready", "done-1", "done-2", "done-3"]:
		var p := dir.path_join(name)
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
	DirAccess.remove_absolute(dir)


func _watch_child(script_path: String, child_args: PackedStringArray, cold_limit_ms: int, step_limit_ms: int,
		dir: String, first_step_limit_ms: int = -1) -> Dictionary:
	var first_limit_ms := first_step_limit_ms if first_step_limit_ms > 0 else step_limit_ms
	var log := dir.path_join("child.log")
	var spawn_ms := Time.get_ticks_msec()
	var phase_start_ms := spawn_ms
	var deadline := phase_start_ms + cold_limit_ms
	var proc_args := PackedStringArray([
		"--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--log-file", log, "--script", script_path, "--"
	])
	proc_args.append_array(child_args)
	var pid := OS.create_process(OS.get_executable_path(), proc_args)
	if pid <= 0:
		var log_info := _log_size_info(log)
		var elapsed := Time.get_ticks_msec() - spawn_ms
		return {
			"ok": false, "timed_out": false, "pid": pid, "ready": false, "done": 0,
			"phase": _phase_name(false, 0), "phase_ms": elapsed, "total_ms": elapsed,
			"log_bytes": int(log_info["bytes"]), "log_size": str(log_info["text"]),
			"message": "could not start child process during %s (phase_ms=%d total_ms=%d child_log_bytes=%s)"
				% [_phase_name(false, 0), elapsed, elapsed, str(log_info["text"])]
		}
	var ready := false
	var cold_ms := -1
	var done := 0
	var start_ms: Array[int] = []
	while true:
		var running := OS.is_process_running(pid)
		if not ready and FileAccess.file_exists(dir.path_join("ready")):
			var now_ready := Time.get_ticks_msec()
			ready = true
			cold_ms = now_ready - phase_start_ms
			phase_start_ms = now_ready
			deadline = now_ready + first_limit_ms
		while ready and done < STARTS and FileAccess.file_exists(dir.path_join("done-%d" % (done + 1))):
			var now_done := Time.get_ticks_msec()
			done += 1
			start_ms.append(now_done - phase_start_ms)
			phase_start_ms = now_done
			deadline = now_done + step_limit_ms
		if not running:
			break
		var now := Time.get_ticks_msec()
		if now >= deadline:
			var phase := _phase_name(ready, done)
			var phase_ms := now - phase_start_ms
			var total_ms := now - spawn_ms
			var limit_used := cold_limit_ms if not ready else (first_limit_ms if done == 0 else step_limit_ms)
			OS.kill(pid)
			var wait_end := Time.get_ticks_msec() + 500
			while OS.is_process_running(pid) and Time.get_ticks_msec() < wait_end:
				await create_timer(0.025).timeout
			var log_info := _log_size_info(log)
			var last_line := _last_log_line(log)
			return {
				"ok": false, "timed_out": true, "pid": pid, "ready": ready, "done": done,
				"phase": phase, "phase_ms": phase_ms, "total_ms": total_ms,
				"log_bytes": int(log_info["bytes"]), "log_size": str(log_info["text"]),
				"message": "%s exceeded %d ms (phase_ms=%d total_ms=%d child_log_bytes=%s last_line=\"%s\").%s"
					% [phase, limit_used, phase_ms, total_ms, str(log_info["text"]), last_line, _tail(log)]
			}
		await create_timer(0.05).timeout
	var end_ms := Time.get_ticks_msec()
	var exit_ms := end_ms - phase_start_ms
	var total_ms := end_ms - spawn_ms
	var details := FileAccess.get_file_as_string(log) if FileAccess.file_exists(log) else ""
	var log_info := _log_size_info(log)
	var code := OS.get_process_exit_code(pid)
	if code != 0 or "SCRIPT ERROR" in details or not ready or done != STARTS:
		var phase := _phase_name(ready, done)
		var last_line := _last_log_line(log)
		return {
			"ok": false, "timed_out": false, "pid": pid, "ready": ready, "done": done,
			"phase": phase, "phase_ms": exit_ms, "total_ms": total_ms,
			"log_bytes": int(log_info["bytes"]), "log_size": str(log_info["text"]),
			"message": "child exit %d during %s (phase_ms=%d total_ms=%d ready=%s done=%d/%d child_log_bytes=%s last_line=\"%s\").%s"
				% [code, phase, exit_ms, total_ms, str(ready), done, STARTS, str(log_info["text"]), last_line, _tail(log)]
		}
	return {
		"ok": true, "timed_out": false, "pid": pid, "ready": ready, "done": done,
		"cold_ms": cold_ms, "start_ms": start_ms, "exit_ms": exit_ms, "total_ms": total_ms,
		"log_bytes": int(log_info["bytes"]), "log_size": str(log_info["text"]),
		"details": details
	}


func _write_hang_child_script(path: String) -> bool:
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string("""extends SceneTree

func _init() -> void:
	_run.call_deferred()

func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var mode := args[0] if args.size() > 0 else "cold"
	var dir := args[1] if args.size() > 1 else ""
	print("HANG_FIXTURE mode=%s" % mode)
	if mode in ["start1", "start2", "exit"]:
		var r := FileAccess.open(dir.path_join("ready"), FileAccess.WRITE)
		if r != null:
			r.close()
	if mode in ["start2", "exit"]:
		var d1 := FileAccess.open(dir.path_join("done-1"), FileAccess.WRITE)
		if d1 != null:
			d1.close()
	if mode == "exit":
		for n in [2, 3]:
			var dn := FileAccess.open(dir.path_join("done-%d" % n), FileAccess.WRITE)
			if dn != null:
				dn.close()
	var cap := Time.get_ticks_msec() + 30_000
	while Time.get_ticks_msec() < cap:
		OS.delay_msec(50)
	quit(99)
""")
	f.close()
	return true


func _verify_hang_fixtures() -> bool:
	var cases := [
		{"mode": "cold", "cold_ms": HANG_FIXTURE_STEP_MS, "step_ms": HANG_FIXTURE_STEP_MS,
			"phase": "cold start (before start 1)", "want_ready": false, "want_done": 0, "need_log": false},
		{"mode": "start1", "cold_ms": HANG_FIXTURE_COLD_MS, "step_ms": HANG_FIXTURE_STEP_MS,
			"phase": "start 1", "want_ready": true, "want_done": 0, "need_log": true},
		{"mode": "start2", "cold_ms": HANG_FIXTURE_COLD_MS, "step_ms": HANG_FIXTURE_STEP_MS,
			"phase": "start 2", "want_ready": true, "want_done": 1, "need_log": true},
		{"mode": "exit", "cold_ms": HANG_FIXTURE_COLD_MS, "step_ms": HANG_FIXTURE_STEP_MS,
			"phase": "process exit", "want_ready": true, "want_done": STARTS, "need_log": true},
	]
	for spec in cases:
		var mode := str(spec["mode"])
		var dir := ProjectSettings.globalize_path("user://battle-deaths-hang-%s-%d-%d"
			% [mode, OS.get_process_id(), Time.get_ticks_usec()])
		if DirAccess.make_dir_recursive_absolute(dir) != OK:
			_fail("hang fixture %s could not create temp dir" % mode)
			return false
		var hang_script := dir.path_join("hang_child.gd")
		if not _write_hang_child_script(hang_script):
			_fail("hang fixture %s could not write hang script" % mode)
			return false
		var res := await _watch_child(hang_script, PackedStringArray([mode, dir]),
			int(spec["cold_ms"]), int(spec["step_ms"]), dir)
		var msg := str(res.get("message", ""))
		if bool(res.get("ok", false)) or not bool(res.get("timed_out", false)):
			_fail("hang fixture %s did not time out as expected: %s" % [mode, msg])
			return false
		if str(res.get("phase", "")) != str(spec["phase"]):
			_fail("hang fixture %s reported phase '%s', expected '%s': %s"
				% [mode, str(res.get("phase", "")), str(spec["phase"]), msg])
			return false
		if bool(res.get("ready", false)) != bool(spec["want_ready"]) or int(res.get("done", -1)) != int(spec["want_done"]):
			_fail("hang fixture %s had ready=%s done=%d: %s"
				% [mode, str(res.get("ready", false)), int(res.get("done", -1)), msg])
			return false
		if int(res.get("phase_ms", 0)) < HANG_FIXTURE_STEP_MS:
			_fail("hang fixture %s timed out too early (%d ms): %s" % [mode, int(res.get("phase_ms", 0)), msg])
			return false
		if not ("phase_ms=" in msg and "child_log_bytes=" in msg):
			_fail("hang fixture %s missing elapsed ms or child_log_bytes: %s" % [mode, msg])
			return false
		if bool(spec["need_log"]) and int(res.get("log_bytes", 0)) <= 0:
			_fail("hang fixture %s expected non-empty child log: %s" % [mode, msg])
			return false
		var pid := int(res.get("pid", 0))
		if pid > 0 and OS.is_process_running(pid):
			OS.kill(pid)
			_fail("hang fixture %s left child pid %d running" % [mode, pid])
			return false
		print("DEATHS_2336_HANG_FIXTURE mode=%s phase=%s phase_ms=%d total_ms=%d child_log_bytes=%s"
			% [mode, str(res["phase"]), int(res["phase_ms"]), int(res["total_ms"]), str(res["log_size"])])
		_cleanup_dir(dir)
	return true


func _watch() -> void:
	var dir := ProjectSettings.globalize_path("user://battle-deaths-%d-%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	if DirAccess.make_dir_recursive_absolute(dir) != OK:
		_fail("could not create child log directory during cold start (before start 1) (phase_ms=0 total_ms=0 child_log_bytes=0 (missing))")
		return
	var res := await _watch_child(get_script().resource_path, PackedStringArray(["--battle-child", dir]),
		COLD_START_LIMIT_MS, LIMIT_MS, dir, START1_LIMIT_MS)
	if not bool(res.get("ok", false)):
		_fail(str(res.get("message", "unknown failure")))
		return
	var details := str(res.get("details", ""))
	for line in details.split("\n"):
		if line.begins_with("DEATHS_2336 "):
			print(line.strip_edges())
	var start_ms: Array = res.get("start_ms", [])
	print("CI_CHECK_REPORT: cold_start_ms=%d start1_ms=%d start2_ms=%d start3_ms=%d exit_ms=%d total_ms=%d child_log_bytes=%s"
		% [int(res["cold_ms"]), int(start_ms[0]), int(start_ms[1]), int(start_ms[2]),
			int(res["exit_ms"]), int(res["total_ms"]), str(res["log_size"])])
	_cleanup_dir(dir)
	if not await _verify_hang_fixtures():
		return
	print("battle_deaths_2336_check: PASS (%d/%d starts, hang fixtures verified)" % [int(res["done"]), STARTS])
	quit(0)


func _tail(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var text := FileAccess.get_file_as_string(path).strip_edges()
	if text == "":
		return ""
	var lines := text.split("\n")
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
	if not _write_marker(dir.path_join("ready")):
		_fail("could not report child ready")
		return
	for cycle in range(1, STARTS + 1):
		var start := Time.get_ticks_msec()
		var api := API.new()
		if api.load_rules() != "":
			_fail("could not load rules")
			return
		api.new_battle_scenario({"seed": 4207, "sector": 3, "admiral": "vex", "fleet": ["harrow", "warden", "warden"],
			"enemies": ["c_boss", "c_raider", "c_raider"], "fac": "hullbreakers", "obj": "rout",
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
		if not _write_marker(dir.path_join("done-%d" % cycle)):
			_fail("could not report completed start %d" % cycle)
			return
	STATIC_CACHES.clear_all()
	quit(0)
