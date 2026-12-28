extends SceneTree
## Exercise the measured code and the actual rules roster, without a GPU or a ship build.
const GUARD := preload("res://tools/ci/check_guard.gd")
const BENCH := preload("res://bench/perf_24ship_5a.gd")
const WORK := preload("res://bench/perf_24ship_workload.gd")
const RECEIPT := preload("res://bench/perf_24ship_receipt.gd")
const API := preload("res://rules/battle_api.gd")
const HT := preload("res://render/hull_table.gd")
const FX := preload("res://fx/fx.gd")
const SHIP := preload("res://fx/fx_ship.gd")
const HULL := preload("res://fx/fx_hull.gd")

var failures := 0


# Use the real ship state and replace only the render calls.
class Dispatch extends RefCounted:
	var ships: Dictionary
	var skip := ""

	func ship(id):
		return ships.get(id)

	func death(id, cause):
		ships[id].dead = true
		ships[id].set_meta("death_cause", cause)

	func volley(id, _kind, _target, opts):
		if id == skip:
			return {"skipped": 4}
		return {"fires": opts.shots, "impacts": opts.hits}


class Beat extends Node:
	var at := 0
	func _process(_delta: float) -> void:
		at = Time.get_ticks_usec()
		OS.delay_usec(50)   # the next node in the order starts later than this one


func check(ok: bool, label: String) -> void:
	if not ok:
		printerr("FAIL ", label)
		failures += 1


func _init() -> void:
	GUARD.arm(self, "perf_24ship_5a_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _run() -> void:
	var screen := Vector2i(2560, 1440)
	var errors := []
	check(BENCH.window_mode(screen, screen, errors) == Window.MODE_EXCLUSIVE_FULLSCREEN, "native fullscreen")
	check(BENCH.window_mode(Vector2i(1920, 1080), screen, errors) == Window.MODE_WINDOWED, "smaller window")
	check(errors.is_empty(), "supported sizes")
	for want in [Vector2i(3000, 1080), Vector2i(1920, 1600)]:
		errors.clear()
		check(BENCH.window_mode(want, screen, errors) == -1 and errors == [
			"requested %dx%d exceeds screen 2560x1440" % [want.x, want.y]], "oversize diagnostics")
	var args := PackedStringArray(["--out", OS.get_temp_dir(), "--commit", "a".repeat(40), "--mode", "stress",
		"--resolution", "2560x1440", "--max-combat-p99-ms", "25.5"])
	var opts := RECEIPT.parse(args)
	check(opts.get("max-combat-p99-ms") == 25.5, "native resolution and p99 limit")
	args[7] = "1920x1080"
	args[5] = "historical"
	check(RECEIPT.parse(args).get("mode") == "historical", "historical mode")
	for pair in [[7, "1440"], [5, "other"], [3, "HEAD"], [9, "0"], [9, "nan"], [8, "--unknown"]]:
		var invalid := args.duplicate()
		invalid[pair[0]] = pair[1]
		check(RECEIPT.parse(invalid).is_empty(), "reject %s" % [pair])
	check(RECEIPT.parse(args.slice(0, -1)).is_empty(), "missing value")
	var gfx := FX.new()
	_fleet(gfx)
	_instruments(gfx, opts)
	gfx.free()
	await _telemetry()
	print("PERF_24SHIP_5A failures=%d" % failures)
	quit(1 if failures else 0)


func _fleet(gfx) -> void:
	var api := API.new()
	check(api.load_rules() == "", "rules load")
	api.interactive_deployment = true
	api.new_battle_scenario(WORK.scenario())
	var units := {}
	for u in api.view().units:
		units[u.id] = u
		var ship := SHIP.new()
		ship.death_tier = HT.fx_band(u.cls)
		gfx.ships[u.id] = ship
	check(units.size() == 24, "seed includes wings")
	var plan := WORK.select(units, gfx, "stress")
	var old := WORK.select(units, gfx, "historical")
	check(plan.victims.map(func(id): return units[id].cls) == ["Dreadnought", "Battleship", "Carrier", "Battle-barge"],
		"four capital deaths")
	check(old.victims.map(func(id): return units[id].cls) == ["Cruiser", "Dreadnought", "Cruiser", "Battle-barge"],
		"historical deaths")
	check(plan.heroes.size() == 6 and WORK.wound(units[plan.heroes[0]]).sec.mid.hp < units[plan.heroes[0]].sec.mid.hp,
		"six wounds and unchanged original")
	var first: String = plan.survivors[0][0]
	var ship = gfx.ship(first)
	var hp = units[first].hp
	units[first].hp = 0
	check(first not in WORK.select(units, gfx, "stress").survivors[0], "zero HP hull still in FX")
	units[first].hp = hp
	ship.dead = true
	check(not WORK.live(units[first], ship), "dead FX still in rules")
	ship.dead = false
	ship.gone = true
	check(not WORK.live(units[first], ship), "gone FX")
	ship.gone = false
	for side in plan.survivors:
		check(side.size() == 6 and side.all(func(id): return id not in plan.victims), "six surviving firing pairs")
	var dispatch := Dispatch.new()
	dispatch.ships = gfx.ships
	var battle := {"VU": units, "gfx": dispatch}
	for schedule in [plan, old]:
		check(WORK.combat(battle, schedule, 5).volleys.size() == 6, "opening wave")
		check(WORK.combat(battle, schedule, 20).deaths.size() == 4, "four verified deaths")
		for frame in [35, 65, 95, 125, 155]:
			var wave := WORK.combat(battle, schedule, frame)
			check(wave.volleys.size() == 6, "surviving wave %d" % frame)
		for id in schedule.victims:
			gfx.ship(id).dead = false
	dispatch.skip = first
	check(WORK.combat(battle, plan, 35).volleys.size() == 5, "skipped volley earns no credit")
	var target: String = plan.survivors[1][1]
	units[target].hp = 0
	check(WORK.combat(battle, plan, 35).volleys.size() == 4, "recheck live target at dispatch")
	gfx.ship(plan.victims[0]).death_tier = "cruiser"
	check(WORK.select(units, gfx, "stress").is_empty(), "FX tier must agree")
	ship._dmg_task = 42
	check(WORK.pending(gfx, [first]) == [first], "real damage_pending sees the task")
	ship._dmg_task = -1
	check(WORK.pending(gfx, [first]).is_empty(), "joined task")


func _instruments(gfx, opts: Dictionary) -> void:
	HULL.reset_late()
	HULL.start_late_watch()
	HULL.note_late("perf24_test")
	var late := BENCH.late(gfx)
	check(late.count == 1 and late.names[0].begins_with("perf24_test"), "late shader names and count")
	HULL.reset_late()
	gfx.prof["test"] = 123
	var row := BENCH.sample(root.get_viewport_rid(), gfx, BENCH.pipelines(), "combat", 5, 12.5, [], {"test": "a,b"}, 125)
	check(row.fx_usec.test == 123 and gfx.prof.is_empty() and row.pipelines.size() == 5, "FX and pipelines")
	check(is_finite(row.frame_setup_ms) and row.frame_setup_ms >= 0.0 and row.light_moves == 0, "frame setup time and light moves")
	var dir := OS.get_temp_dir().path_join("perf24_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	check(DirAccess.make_dir_absolute(dir) == OK, "scratch directory")
	check(RECEIPT.write_trace(dir, [row]), "write trace")
	var csv := FileAccess.open(dir.path_join("frames.csv"), FileAccess.READ)
	var header := csv.get_csv_line()
	var data := csv.get_csv_line()
	var decoded = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("frames.json")))[0]
	for field in ["phase", "frame", "wall_ms", "process_ms", "physics_ms", "render_cpu_ms", "gpu_ms", "frame_setup_ms", "light_moves", "cpu_usec",
			"draws", "shadow_draws", "primitives", "shadow_primitives", "vram_bytes", "active_lights", "shadow_lights",
			"marks_and_plates_usec", "fx_usec", "pipelines", "pipeline_delta", "late_count", "damage_pending", "retired_fx", "events"]:
		check(field in header and decoded.has(field), "both traces contain " + field)
	check(header.size() == data.size() and JSON.parse_string(data[header.find("events")]) == decoded.events,
		"nested cells round trip")
	csv.close()
	# Headless has no GPU clock. Give the gate synthetic timings only after checking the real trace.
	row.gpu_ms = 3.0
	row.render_cpu_ms = 2.0
	row.merge({"frame_setup_ms": 1.5, "light_moves": 7, "fx_usec": {"L:small": 40, "director": 5, "live_mesh": 6}, "cpu_usec": {"hud.process": 70}}, true)
	var rows := []
	for phase in RECEIPT.FRAMES:
		for i in RECEIPT.FRAMES[phase]:
			var sample := row.duplicate()
			sample.phase = phase
			rows.append(sample)
	var report := {"errors": [], "options": opts, "units": 24, "rebuilt": [1, 2, 3, 4, 5, 6],
		"breach_settled": true, "waves": {}, "deaths": [1, 2, 3, 4], "capital_deaths": 4, "splits": [1, 2, 3, 4],
		"late": BENCH.late(gfx), "workers": {"remaining": 0}, "phases": RECEIPT.summarize(rows)}
	for frame in WORK.WAVES:
		report.waves[str(frame)] = 6
	check(RECEIPT.verdict(report) == 0, "complete workload passes")
	var faulty := report.duplicate(true)
	BENCH.collect_errors(faulty, {"errors": ["first", "second"]})
	check(RECEIPT.verdict(faulty) != 0 and faulty.errors == ["first", "second"], "battle errors fail receipt")
	check(RECEIPT.write_json(dir.path_join("summary.json"), report), "summary written")
	var summary = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("summary.json")))
	check(summary.exit_code == 0 and summary.phases.combat.wall_ms.n == 240, "summary schema")
	check(summary.phases.combat.frame_setup_ms.p95 == 1.5 and summary.phases.combat.light_moves.mean == 7, "frame setup and light moves summed up")
	var timers: Dictionary = summary.phases.combat.timers_usec
	check(timers["L:small"].p95 == 40 and timers.director.p95 == 5 and timers.live_mesh.p95 == 6 and timers["hud.process"].p95 == 70
		and not timers.has("world.living"), "each timer has its percentiles, one that never ran has none")
	for change in [{"waves": {}}, {"deaths": []}, {"splits": []}, {"capital_deaths": 3}, {"rebuilt": []},
			{"breach_settled": false}, {"late": late}, {"workers": {"remaining": 1}}]:
		var broken := report.duplicate(true)
		broken.merge(change, true)
		check(RECEIPT.verdict(broken) != 0, "fail missing work or leak %s" % [change])
	for gate in RECEIPT.GATES:
		var failed := report.duplicate(true)
		failed.options[gate] = 1
		check(RECEIPT.verdict(failed) != 0, "fail " + gate)
	report.phases.combat.frames -= 1
	check(RECEIPT.verdict(report) != 0, "short sample")
	for file in ["frames.json", "frames.csv", "summary.json"]:
		DirAccess.remove_absolute(dir.path_join(file))
	DirAccess.remove_absolute(dir)


# Issue 4944: the marks time a node and all under it. The real effects step keeps its timers apart, and only a light given
# a new place or range counts as moved.
func _telemetry() -> void:
	var beats: Array[Beat] = [Beat.new(), Beat.new(), Beat.new(), Beat.new()]   # the one before, the timed node, its child, the one after
	for i: int in [0, 1, 3]:
		root.add_child(beats[i])
	beats[1].add_child(beats[2])
	var span := [0, 0]
	BENCH.mark_order(beats[1], "hud.process", func(_span: String, start: int, end: int) -> void: span.assign([start, end]))
	await process_frame
	await process_frame
	check(beats[0].at < span[0] and span[0] <= beats[1].at and beats[2].at < span[1] and span[1] <= beats[3].at,
		"the span holds the node and its child, not its neighbours %s" % [span])
	check((load("res://world/world.gd") as Script).get_script_property_list().any(func(p): return p.name == "_living"), "the bench finds the living world")
	var fx := FX.new()
	root.add_child(fx)
	fx.manual = true
	fx.setup({"quality": "low", "seed": 4944})
	var quick := func l_quick() -> void: pass
	var slow := func l_slow() -> void:
		OS.delay_usec(400)
		fx.later_soft(fx.now, quick)   # due at once, so it runs in here
	for calls: Array in [[slow], [slow, quick, quick, quick, quick]]:
		fx.prof_take()
		for f: Callable in calls:
			fx.later(fx.now + 0.001, f)
		fx.step(0.01)
		var spent := fx.prof_take()
		check(spent.has("L:small") == (calls.size() > 1) and spent["L:l_slow"] > 300 and spent["live_mesh"] >= 0
			and spent["L:l_slow"] + spent.get("L:small", 0) <= spent["later"]
			and spent["director"] + spent["later"] + spent["live_mesh"] <= spent["frame_cpu"], "the timers stand apart, no call twice %s" % spent)
	var event := fx.light(Vector3(9, 0, 0), fx.now, 5.0, 4.0, Color.ORANGE, 1, 20.0)
	var moves := []
	# lit; its place; its range; both; its power and colour; out; back on where it stood
	for change: Dictionary in [{}, {0: Vector3(5, 0, 0)}, {6: 30.0}, {0: Vector3.ZERO, 6: 25.0}, {3: 3.0, 4: Color.CYAN}, {3: 0.0}, {3: 4.0}]:
		for at: int in change:
			event[at] = change[at]
		for i in 6:
			fx.step(0.02)
		moves.append(fx.light_moves_take())
	event[0] = Vector3.ONE
	fx.step(0.02)
	fx.reset_encounter()
	check(moves == [1, 1, 1, 1, 0, 0, 0] and fx.light_moves_take() == 0, "one move for each new place or range, none left for the next battle %s" % [moves])
	fx.release(true)
	fx.free()
	BENCH.teardown_static_caches()
