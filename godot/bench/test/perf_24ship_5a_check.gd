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


# Counts the times its new place went to the renderer.
class SentLight extends OmniLight3D:
	var sent := 0

	func _notification(what: int) -> void:
		if what == NOTIFICATION_TRANSFORM_CHANGED:
			sent += 1


# Stands in for a battle, its camera, its HUD and the HUD's target card. A place is its own spot on screen, a hex is 100
# pixels wide and the top row is off the board.
class Table extends RefCounted:
	var cam: Table = null
	var hud: Table = null
	var VU := {}
	var views := {}
	var over := {}   # hex -> the hex of the hull that covers it
	var panel := Rect2()
	var target_card: Table = null
	var hover_data := {}
	var pin := ""
	var _hover_uid := ""

	func unproject_position(at: Vector3) -> Vector2:
		return Vector2(at.x, at.z)

	func over_ui(at: Vector2) -> bool:
		return panel.has_point(at)

	func pinned_target_id() -> String:
		return pin

	func _drawn_hull_hex(at: Vector2) -> Vector2i:
		return over.get(Vector2i(at / 100.0), Vector2i(99999, 99999))

	func _ray_hex(at: Vector2) -> Vector2i:
		return Vector2i(99999, 99999) if at.y < 100.0 else Vector2i(at / 100.0)


class Spot extends RefCounted:
	var at := Vector3.ZERO

	func visual_position() -> Vector3:
		return at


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
	check(not opts.has("pointer") and not opts.has("probe-setup"), "the pointer stays put and the setup probe is on by default")
	check(RECEIPT.parse(args + PackedStringArray(["--pointer", "ship", "--probe-setup", "0"])).get("pointer") == "ship"
		and RECEIPT.parse(args + PackedStringArray(["--probe-setup", "0"])).get("probe-setup") == false
		and RECEIPT.parse(args + PackedStringArray(["--pointer", "away"])).is_empty(), "the pointer and setup probe options")
	OS.set_environment("VS_PERF_POINTER", "parked")
	OS.set_environment("VS_PERF_PROBE_SETUP", "0")
	var asked := RECEIPT.parse(args)
	check(asked.get("pointer") == "parked" and asked.get("probe-setup") == false
		and RECEIPT.parse(args + PackedStringArray(["--pointer", "ship"])).get("pointer") == "ship", "the job file's caller may ask by environment, an option wins")
	OS.set_environment("VS_PERF_POINTER", " ship ")
	check(RECEIPT.parse(args).get("pointer") == "ship", "spaces round the pointer's name do not count")
	OS.set_environment("VS_PERF_POINTER", " ")
	check(not RECEIPT.parse(args).is_empty() and not RECEIPT.parse(args).has("pointer"), "an empty one asks for nothing")
	OS.set_environment("VS_PERF_POINTER", "away")
	check(RECEIPT.parse(args).is_empty(), "a misspelt pointer in the environment is refused")
	OS.unset_environment("VS_PERF_POINTER")
	OS.unset_environment("VS_PERF_PROBE_SETUP")
	_timeline()
	_pointer()
	check(RECEIPT.parse(args.slice(0, -1)).is_empty(), "missing value")
	var gfx := FX.new()
	_fleet(gfx)
	_instruments(gfx, opts)
	gfx.free()
	var before := root.get_children()
	await _telemetry()
	await _freed()
	await _one_draw()
	for node in root.get_children():
		if node not in before:
			node.free()
	check(root.get_children() == before, "no test node stays on the root")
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
	check(row.true_setup_ms == row.frame_setup_ms, "with nothing flushed the true setup is the renderer's own")
	gfx.prof.merge({"setup_other": 1000, "setup_lights": 500, "setup_freed": 250, "lights": 9000})
	var flushed := BENCH.sample(root.get_viewport_rid(), gfx, BENCH.pipelines(), "combat", 5, 12.5, [], {}, 125)
	check(is_equal_approx(flushed.true_setup_ms, flushed.frame_setup_ms + 1.75), "the true setup adds the three flushes and nothing else")
	row.merge({"timeline_usec": RECEIPT.timeline(0, {"sampled": 500, "process_frame": 2500, "last_script": 8500, "pre_draw": 9500}, 12500),
		"physics_ticks": 2, "freed_visuals": {"MeshInstance3D trail in Wreck": 3}, "pointer": {"hover": "e1", "pin": "", "card": "e1"}})
	var dir := OS.get_temp_dir().path_join("perf24_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	check(DirAccess.make_dir_absolute(dir) == OK, "scratch directory")
	check(RECEIPT.write_trace(dir, [row]), "write trace")
	var csv := FileAccess.open(dir.path_join("frames.csv"), FileAccess.READ)
	var header := csv.get_csv_line()
	var data := csv.get_csv_line()
	var decoded = JSON.parse_string(FileAccess.get_file_as_string(dir.path_join("frames.json")))[0]
	for field in ["phase", "frame", "wall_ms", "process_ms", "physics_ms", "render_cpu_ms", "gpu_ms", "frame_setup_ms", "light_moves", "cpu_usec",
			"true_setup_ms", "timeline_usec", "physics_ticks", "freed_visuals", "pointer",
			"draws", "shadow_draws", "primitives", "shadow_primitives", "vram_bytes", "active_lights", "shadow_lights",
			"marks_and_plates_usec", "fx_usec", "pipelines", "pipeline_delta", "late_count", "damage_pending", "retired_fx", "events"]:
		check(field in header and decoded.has(field), "both traces contain " + field)
	check(header.size() == data.size() and JSON.parse_string(data[header.find("events")]) == decoded.events,
		"nested cells round trip")
	csv.close()
	# Headless has no GPU clock. Give the gate synthetic timings only after checking the real trace.
	row.gpu_ms = 3.0
	row.render_cpu_ms = 2.0
	row.merge({"frame_setup_ms": 1.5, "true_setup_ms": 3.5, "light_moves": 7, "cpu_usec": {"hud.process": 70},
		"fx_usec": {"L:small": 40, "director": 5, "live_mesh": 6, "setup_lights": 900, "opening_cuts": 12000}}, true)
	var rows := []
	for phase in RECEIPT.FRAMES:
		for i in RECEIPT.FRAMES[phase]:
			var sample := row.duplicate()
			sample.phase = phase
			if i % 2 == 1:   # every other frame frees nothing and has the pointer off the ships
				sample.merge({"freed_visuals": {}, "pointer": {"hover": "", "pin": "", "card": ""}}, true)
			elif i % 4 == 0:
				sample.freed_visuals = {"MeshInstance3D trail in Wreck": 3, "Sprite3D in fx": 9}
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
	check(timers.setup_lights.p95 == 900 and timers.opening_cuts.max == 12000 and not timers.has("later_pop"), "the new laps too")
	var combat: Dictionary = summary.phases.combat
	check(combat.true_setup_ms.p95 == 3.5 and combat.physics_ticks.mean == 2, "true setup and physics ticks summed up")
	var named := 0.0
	for part: String in combat.timeline_usec:
		named += combat.timeline_usec[part].mean
	check(combat.timeline_usec.size() == 6 and named == 12500.0 and combat.timeline_usec.scripts.p95 == 6000 and combat.timeline_usec.physics.max == 0,
		"the timeline's parts add up to the wall time %s" % [combat.timeline_usec])
	check(combat.freed_frames == 120 and combat.freed_visuals == [{"name": "MeshInstance3D trail in Wreck", "count": 360.0, "frames": 120.0},
		{"name": "Sprite3D in fx", "count": 540.0, "frames": 60.0}], "freed names, the one seen in most frames first %s" % [combat.freed_visuals])
	check(combat.pointer_frames == {"hover": 120.0, "pin": 0.0, "card": 120.0}, "frames with a ship under the pointer %s" % [combat.pointer_frames])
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


# Issue 4958: every microsecond of a frame has one name, whichever moments came and in whatever order.
func _timeline() -> void:
	var stamps := {"sampled": 110, "physics": 130, "process_frame": 160, "last_script": 200, "pre_draw": 230}
	check(RECEIPT.timeline(100, stamps, 300) == {"bench": 10, "engine": 20, "physics": 30, "scripts": 40, "deferred": 30, "draw": 70}, "a whole frame by name")
	stamps.erase("physics")
	var calm := RECEIPT.timeline(100, stamps, 300)
	check(calm.physics == 0 and calm.engine == 50, "a frame with no physics tick")
	check(RECEIPT.timeline(100, {}, 300).bench == 200, "no moment at all")
	var rng := RandomNumberGenerator.new()
	rng.seed = 4958
	for i in 500:
		var start := rng.randi_range(0, 1000)
		var end := start + rng.randi_range(0, 1000)
		var some := {}
		for moment: String in RECEIPT.MOMENTS:
			if rng.randf() < 0.7:
				some[moment] = rng.randi_range(0, 2500)
		var spent: Array = RECEIPT.timeline(start, some, end).values()
		if spent.min() < 0 or spent.reduce(func(sum, part): return sum + part) != end - start:
			check(false, "the parts add up to the wall time, %s from %d to %d gives %s" % [some, start, end, spent])
			return


func _pointer() -> void:
	var table := Table.new()
	table.cam = Table.new()
	var hud := Table.new()
	hud.target_card = Table.new()
	table.hud = hud
	var view := Vector2(1000, 1000)
	# "a" is off the screen, "b" is under a panel, "c" is behind the hull of "a", "d" is clear
	for unit: Array in [["a", 20, 3], ["b", 2, 3], ["c", 4, 3], ["d", 6, 3]]:
		var spot := Spot.new()
		spot.at = Vector3(unit[1] * 100 + 50, 0, unit[2] * 100 + 50)
		table.views[unit[0]] = spot
		table.VU[unit[0]] = {"q": unit[1], "r": unit[2]}
		table.over[Vector2i(unit[1], unit[2])] = Vector2i(unit[1], unit[2])
	table.over[Vector2i(4, 3)] = Vector2i(20, 3)
	hud.panel = Rect2(200, 300, 100, 100)
	check(BENCH.pointer_spot(table, "ship", ["a", "b", "c", "d"], view) == Vector2(650, 350), "the pointer rests on the first hull it can really hover")
	check(not BENCH.pointer_spot(table, "ship", ["a", "b", "c"], view).is_finite(), "no hull to hover is no spot")
	check(BENCH.pointer_spot(table, "parked", ["d"], view) == Vector2(25, 25), "parked, it rests off the board")
	hud.panel = Rect2(0, 0, 1000, 100)
	var parked := BENCH.pointer_spot(table, "parked", ["d"], view)
	check(parked == Vector2(25, 125) and table._drawn_hull_hex(parked).x == 99999, "or on an empty hex where panels fill the rest %s" % parked)
	hud.panel = Rect2(Vector2.ZERO, view)
	check(not BENCH.pointer_spot(table, "parked", [], view).is_finite(), "and nowhere under panels")
	check(BENCH.pointer_state(table) == {"hover": "", "pin": "", "card": ""}, "no hover, no pin")
	table._hover_uid = "d"
	hud.pin = "b"
	hud.target_card.hover_data = {"id": "d"}
	check(BENCH.pointer_state(table) == {"hover": "d", "pin": "b", "card": "d"}, "hover, pin and card")


# Issue 4958: a drawn node counts as freed once it is gone, whoever freed it, and not when it was only moved or put aside.
func _freed() -> void:
	var left := {}
	var watch := func(node: Node) -> void: BENCH.note_left(left, node)
	node_removed.connect(watch)
	var home := Node3D.new()
	home.name = "Wreck_3"
	root.add_child(home)
	var nodes: Array[Node] = [MeshInstance3D.new(), MeshInstance3D.new(), OmniLight3D.new(), Sprite3D.new(), Node3D.new(), Node3D.new()]
	nodes[0].name = "trail12"
	nodes[4].name = "Holder"
	for node in nodes:
		home.add_child(node)
	var child := MeshInstance3D.new()
	child.name = "plate"
	nodes[4].add_child(child)
	nodes[0].queue_free()   # by name
	nodes[1].free()         # at once, and never given a name
	nodes[2].reparent(root) # moved
	home.remove_child(nodes[3])   # put aside
	nodes[4].queue_free()   # takes its child along
	nodes[5].queue_free()   # draws nothing
	await process_frame
	await process_frame
	var gone := BENCH.freed_visuals(left)
	check(gone == {"MeshInstance3D trail in Wreck": 1, "MeshInstance3D in Wreck": 1, "MeshInstance3D plate in Holder": 1},
		"the freed nodes by name %s" % gone)
	check(left.size() == 1 and BENCH.freed_visuals(left).is_empty(), "the one put aside waits, the moved one is forgotten")
	nodes[3].free()
	check(BENCH.freed_visuals(left) == {"Sprite3D in Wreck": 1} and left.is_empty(), "and counts when it goes")
	node_removed.disconnect(watch)


# Issue 4958: the bench measures from the end of a draw, so its first row holds one draw. Headless never draws: the last mark says so.
func _one_draw() -> void:
	var draws := [0]
	var count := func() -> void: draws[0] += 1
	RenderingServer.frame_post_draw.connect(count)
	BENCH.mark_last(root, func(_at: int) -> void: RenderingServer.frame_post_draw.emit())
	await process_frame
	await BENCH.settle(self)
	var before: int = draws[0]
	check(before >= 30, "it waits thirty frames, %d" % before)
	for row in 3:
		await process_frame
		check(draws[0] == before + row, "no draw is left over when row %d starts" % row)
		await RenderingServer.frame_post_draw
		check(draws[0] == before + row + 1, "row %d holds one draw" % row)
	RenderingServer.frame_post_draw.disconnect(count)


# Issue 4944: the marks time a node and all under it. The real effects step keeps its timers apart, and only a light given
# a new place or range counts as moved.
func _telemetry() -> void:
	var beats: Array[Beat] = [Beat.new(), Beat.new(), Beat.new(), Beat.new()]   # the one before, the timed node, its child, the one after
	for i: int in [0, 1, 3]:
		root.add_child(beats[i])
	beats[1].add_child(beats[2])
	var span := [0, 0]
	BENCH.mark_order(beats[1], "hud.process", func(_span: String, start: int, end: int) -> void: span.assign([start, end]))
	var last := [0]
	BENCH.mark_last(beats[0], func(at: int) -> void: last[0] = at)   # under the first node in tree order
	await process_frame
	await process_frame
	check(last[0] > beats[3].at, "the last mark runs after every other script")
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
	# Issue 4958: the parts of "later" the bench asks for, and none in play
	var parts := ["later_pop", "later_soft", "later_prune", "opening_cuts", "physics_gate"]
	for timed: bool in [false, true]:
		fx.time_impacts = timed
		fx._opening_live = true
		fx._attached_pics_dirty = true
		fx.later(fx.now + 0.001, slow)
		fx.prof_take()
		fx.step(0.01)
		var spent := fx.prof_take()
		var sum: int = spent["L:l_slow"]
		for part: String in parts:
			sum += spent.get(part, 0)
		check(parts.all(func(part): return spent.has(part) == timed) and sum <= spent["later"], "the bench's laps in later, apart from the callbacks %s" % spent)
	# Past the soft budget a callback waits for a later step's drain. It has its own name there too, so the lap leaves it out.
	var heavy := func l_heavy() -> void: OS.delay_usec(1500)
	fx.manual = false
	fx.pace = 1
	for i in 5:
		fx.later_soft(fx.now + 0.001, heavy)
	fx.step(0.01)
	check(not fx._soft_due.is_empty(), "the soft budget leaves a backlog")
	for i in 5:
		if fx._soft_due.is_empty():
			break
		fx.prof_take()
		fx.step(0.01)
		var spent := fx.prof_take()
		var sum := 0
		for key: String in spent:
			if key in parts or key.begins_with("L:"):
				sum += spent[key]
		check(spent["L:l_heavy"] >= 1500 and sum <= spent["later"], "a drained callback counts once %s" % spent)
	check(fx._soft_due.is_empty(), "the backlog empties")
	fx.pace = -1
	fx.manual = true
	fx.time_impacts = false
	var event := fx.light(Vector3(9, 0, 0), fx.now, 5.0, 4.0, Color.ORANGE, 1, 20.0)
	var moves := []
	# lit; its place; its range; both; its power and colour; out; back on where it stood
	for change: Dictionary in [{}, {0: Vector3(5, 0, 0)}, {6: 30.0}, {0: Vector3.ZERO, 6: 25.0}, {3: 3.0, 4: Color.CYAN}, {3: 0.0}, {3: 4.0}]:
		for at: int in change:
			event[at] = change[at]
		for i in 6:
			fx.step(0.02)
		moves.append(fx.light_moves_take())
	# Issue 4958: a light's new place waits for the end of the scripts. The probe sends it at once, or the light step looks free.
	(fx._lpool[0] as OmniLight3D).set_script(SentLight)
	for probed: bool in [false, true]:
		await process_frame
		fx.probe_setup = probed
		fx._lpool[0].sent = 0
		event[0] = Vector3(7, 0, 7 if probed else 3)
		fx.prof_take()
		fx.step(0.02)
		var spent := fx.prof_take()
		check(fx._lpool[0].sent == int(probed), "the light's new place reached the renderer %d times in the step, probe %s" % [fx._lpool[0].sent, probed])
		check(spent.has("setup_other") == probed and spent.has("setup_lights") == probed and spent["lights"] >= 0 and spent["lights"] <= spent["frame_cpu"],
			"both flushes are timed only when asked %s" % spent)
	# The director thins effects on slow frames. On the live clock with no frame limit, as on the bench, it reads the time
	# from step to step, else the scripts' time. No probe may add to either, nor start a clock that stands still.
	fx.manual = false
	var director = fx.director
	var unpaced := {"vsync": false, "max_fps": 0}
	for running: bool in [false, true]:
		director._last_frame_usec = 0
		director._marks[0] = -1
		if running:
			director.step(fx, 0.01, 1_000_000, unpaced)
			director._marks[0] = 1_000_000
		fx.prof_take()
		for i in 20:
			for part: String in ["setup_other", "setup_lights", "setup_freed"]:
				fx.flush_setup(part, part == "setup_lights")
		var us: int = fx.prof_take().values().reduce(func(sum, part): return sum + part)
		check(us > 0 and director._last_frame_usec == (1_000_000 + us if running else 0) and director._marks[0] == (1_000_000 + us if running else -1),
			"both of the director's clocks leave %d us of flushes out, running %s" % [us, running])
		if running:
			director.frame_ms = 0.0
			director.step(fx, 0.01, 1_200_000, unpaced)
			check(is_equal_approx(director.frame_ms, 200.0 - us / 1000.0), "so a frame looks no slower for them, %f ms" % director.frame_ms)
	director._marks[0] = -1
	fx.manual = true
	fx.light_moves_take()
	event[0] = Vector3.ONE
	fx.step(0.02)
	fx.reset_encounter()
	check(moves == [1, 1, 1, 1, 0, 0, 0] and fx.light_moves_take() == 0, "one move for each new place or range, none left for the next battle %s" % [moves])
	fx.release(true)
	fx.free()
	BENCH.teardown_static_caches()
