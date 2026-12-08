extends SceneTree
# Issue 3010: the click-to-first-order clock is silent when off, and when on writes one JSON line per battle with its
# stages in order, the player's skill pick counted apart from the load, and the top three stages.

const LoadClock := preload("res://main/load_clock.gd")

var failures := 0


func _initialize() -> void:
	var file := OS.get_temp_dir().path_join("load_clock_3010_check_%d.jsonl" % OS.get_process_id())
	if FileAccess.file_exists(file):
		DirAccess.remove_absolute(file)
	_check(LoadClock.quick_seed == 0, "the player's Quick battle keeps its fresh roll (no fixed seed unless the drive sets one)")
	LoadClock.on = false
	LoadClock.path = file
	LoadClock.click("quick")
	_check(not LoadClock.active and LoadClock.count == 0, "off: a click starts nothing")
	LoadClock.first_order()
	_check(not FileAccess.file_exists(file), "off: nothing is written")
	LoadClock.on = true
	for n in 2:
		LoadClock.click("quick")
		for stage in ["scene_ready", "scene_instanced", "rules_ready", "picker_shown", "picker_done", "start", "ships", "fx_warmup", "ships", "cover_drop"]:
			LoadClock.mark(stage)
			OS.delay_usec(20000 if stage == "picker_shown" else 2000)   # a stage runs from its stamp to the next
		LoadClock.note("seen", n)
		LoadClock.note("workload", {"seed": 1001, "map": "open", "ships": ["enemy hegemony Picket"]})
		LoadClock.mark("opening_banner")
		OS.delay_usec(1000)
		LoadClock.mark("opening_handoff")
		LoadClock.first_order()
		_check(not LoadClock.active, "battle %d: the first order closes the clock" % (n + 1))
	LoadClock.mark("late")   # after the first order: ignored
	var lines := FileAccess.get_file_as_string(file).strip_edges().split("\n")
	_check(lines.size() == 2, "two battles give two lines (got %d)" % lines.size())
	var r = JSON.parse_string(lines[0])
	if r is Dictionary:
		_check(int(r["n"]) == 1 and not bool(r["repeat"]) and r["kind"] == "quick", "line 1 is the first quick battle")
		_check(float(r["human_ms"]) >= 18.0 and float(r["load_ms"]) < float(r["total_ms"]), "the skill pick is counted apart from the load")
		_check(r["workload"]["seed"] == 1001 and r["workload"]["map"] == "open", "the record names its battle")
		_check(r["stages_ms"].has("ships") and r["groups_ms"].has("ship import") and r["groups_ms"].has("effects"), "stages and groups are named")
		_check(r["stages_ms"].has("opening_banner") and r["stages_ms"].has("opening_handoff") and r["groups_ms"].has("opening"),
			"the clock separates the opening banner from the order handoff")
		_check(r["top3"].size() == 3 and r["top3"].all(func(t): return t[0] != "picker_shown"), "top three leaves out the player's pick")
		_check(r["marks_ms"][-1][0] == "first_order" and r["cover_drop_ms"] != null, "the marks end at the first order, after the cover drop")
	else:
		_check(false, "line 1 is JSON")
	var r2 = JSON.parse_string(lines[1]) if lines.size() > 1 else null
	_check(r2 is Dictionary and bool(r2["repeat"]) and int(r2["notes"]["seen"]) == 1, "line 2 is a repeat with its notes")
	DirAccess.remove_absolute(file)
	LoadClock.on = false
	if failures == 0: print("load clock 3010 check: ok")
	quit(1 if failures > 0 else 0)


func _check(ok: bool, what: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", what)
