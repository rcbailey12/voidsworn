extends SceneTree
# Issue 3038: battle load timing in one process, headless (cloud) or windowed (PC). The same quick battle as the load
# clock (main/load_clock.gd, seed 1001) N times in a row, each one freed before the next, so the first is a cold start
# and the rest show what the session keeps. Per battle: the load phases (battle.gd load_phase) in wall ms, the hull prep's
# own steps (fx.prep_clock) and the effects work it named (fx.prof). Headless draws nothing, so pipeline compiles and the
# effect warm-up (fx_warmup, windowed only) are not in it; the PC load clock times those.
# Run: godot --headless --path godot --script res://bench/load_3038.gd -- [--n 3] [--seed 1001] [--out <file.json>]
const BATTLE := preload("res://scenes/battle/battle.tscn")
const FX := preload("res://fx/fx.gd")
const SV := preload("res://render/ship_view.gd")
var DEATH: Object = load("res://fx/fx_death.gd")

var n := 3
var seed := 1001
var out_path := ""
var rows: Array = []


func _initialize() -> void:
	var a := OS.get_cmdline_user_args()
	for i in a.size():
		match a[i]:
			"--n": n = int(a[i + 1])
			"--seed": seed = int(a[i + 1])
			"--out": out_path = a[i + 1]
			"--no-session-cuts": DEATH.set("session_cut_off", true)
	_run.call_deferred()


func _run() -> void:
	for k in n:
		var row: Dictionary = await _one(k + 1)
		if row.is_empty():
			quit(1)
			return
		rows.append(row)
		print("LOAD3038 %s" % JSON.stringify(row))
	if out_path != "":
		var f := FileAccess.open(out_path, FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(rows, "  "))
	quit(0)


func _one(k: int) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var battle = BATTLE.instantiate()
	battle.external = true
	battle.args.merge({"seed": seed, "no-tips": true, "sliced-load": true, "quality": "high"}, true)
	root.add_child(battle)
	battle.softlock_s = 1.0e9   # a software renderer (cloud) can take minutes to load: the watchdog is not the test here
	battle.start_default()
	var phases := {}
	var last := ""
	var last_t := t0
	var limit := t0 + 900 * 1000000   # a software renderer (cloud) loads in minutes
	while Time.get_ticks_usec() < limit:
		if battle.get("_deployment_api") != null and battle.hud.get("ask_panel") != null:
			battle._on_action("ask", "skip_skill_target")
		var ph: String = str(battle.load_phase)
		if ph != last:
			var now := Time.get_ticks_usec()
			if last != "":
				phases[last] = int(phases.get(last, 0)) + (now - last_t) / 1000
			last = ph
			last_t = now
			print("[load3038] %.1f s %s" % [(now - t0) / 1000000.0, ph])
		if battle.get("cover_drop_us") > 0 and not battle.warming:
			break
		if not battle.errors.is_empty():
			push_error("battle %d: %s" % [k, battle.errors])
			return {}
		await process_frame
	if battle.warming:
		push_error("battle %d never finished loading (phase %s)" % [k, battle.load_phase])
		return {}
	var fx = battle.gfx
	var prep := {}
	for key in (battle.get("prep_clock") if battle.get("prep_clock") is Dictionary else {}):
		prep[key] = int(battle.prep_clock[key]) / 1000 if not str(key).begins_with("frames:") else int(battle.prep_clock[key])
	var prof := {}
	var p: Dictionary = fx.prof if fx != null else {}
	for key in p:
		if int(p[key]) >= 20000:
			prof[key] = int(p[key]) / 1000
	var cuts := {}
	if fx != null:
		for sid in fx.ships:
			var sh = fx.ships[sid]
			var job: Dictionary = sh.get_meta("cut_job", {})
			cuts[str(sid)] = {"code": str(sh.get_meta("cut_class", "")), "route": str(job.get("split_route", "")),
				"cut_ms": int(job.get("cut_usec", 0)) / 1000, "hulls_ms": int(job.get("hulls_usec", 0)) / 1000,
				"mesh_ms": int(job.get("mesh_usec", 0)) / 1000, "pieces": (job.get("out", []) as Array).size() if job.get("out") is Array else 0,
				"labels": not sh.hull.destruct_v2.is_empty(), "big": bool(sh.death_big)}
	var row := {"n": k, "cuts": cuts, "session_cut_hits": DEATH.get("session_cut_hits"), "load_ms": (int(battle.cover_drop_us) - t0) / 1000, "phases_ms": phases, "prep": prep, "prof_ms": prof,
		"ships": fx.ships.size() if fx != null else 0}
	battle.queue_free()
	await process_frame
	var tw := Time.get_ticks_msec()
	while (FX.retired_count() > 0 or SV.retired_build_count() > 0) and Time.get_ticks_msec() - tw < 20000:
		await process_frame
	for i in 5:
		await process_frame
	return row
