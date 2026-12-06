extends Node
# Issue 3010: plays the battle starts that main/load_clock.gd times, through the player's own buttons. Main adds it only
# when VS_LOAD_CLOCK_DRIVE is set (tools/pc/jobs/OPUS3010_LOAD_CLOCK.bat); the player's game never has it.
#   quick:N   press the title's Quick battle N times, every one the same battle (seed VS_LOAD_CLOCK_QUICK_SEED, default
#             1001); each battle quits to the title once it takes its first order
#   campaign  New run (campaign seed VS_LOAD_CLOCK_SEED, default 31), the regular campaign choices to the map, Jump to the
#             first battle, skip any skill-target pick, and quit once it takes its first order
# It never gives an order. The game closes when the drive ends; any failure prints [loadclock] FAIL and exits 1.
const LoadClock := preload("res://main/load_clock.gd")
const PlayerPath := preload("res://main/player_path.gd")
const BATTLE_TIMEOUT_S := 300.0
const TITLE_TIMEOUT_S := 120.0

var main: Node


func start(game: Node) -> void:
	main = game
	var spec := OS.get_environment("VS_LOAD_CLOCK_DRIVE")
	print("[loadclock] drive %s, log %s" % [spec, LoadClock.path])
	if not LoadClock.on:
		_fail("VS_LOAD_CLOCK is not set: nothing would be logged")
		return
	if spec.begins_with("quick"):
		# Artoo on PR 3015: one fixed battle for every timed Quick battle, or a slower row could be a bigger fleet or map
		var qs := OS.get_environment("VS_LOAD_CLOCK_QUICK_SEED")
		LoadClock.quick_seed = int(qs) if qs.is_valid_int() and int(qs) > 0 else 1001
		print("[loadclock] Quick battle seed %d" % LoadClock.quick_seed)
		await _quick(maxi(1, int(spec.get_slice(":", 1)) if spec.contains(":") else 4))
	elif spec == "campaign":
		await _campaign()
	else:
		_fail("unknown VS_LOAD_CLOCK_DRIVE %s (quick:N or campaign)" % spec)
		return
	if not main.quitting:
		print("[loadclock] drive done: %d battles timed" % LoadClock.count)
		main.quit_clean(0)


func _fail(reason: String) -> void:
	printerr("[loadclock] FAIL ", reason)
	if not main.quitting:
		main.quit_clean(1)


func _pause(seconds: float) -> void:
	await get_tree().create_timer(seconds, true, false, true).timeout


func _title_button(caption: String) -> Button:
	if not main._title_up():
		return null
	for item in main.title.find_children("*", "Button", true, false):
		var b := item as Button
		if b.text == caption and b.is_visible_in_tree() and not b.disabled:
			return b
	return null


# The title is up and quiet: its backdrop battle built (or none wanted), the last battle freed, then a short beat as a
# player's reaction. The same wait before every press, so the first and the repeats start alike.
func _title_quiet() -> bool:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < TITLE_TIMEOUT_S * 1000.0:
		if main.quitting:
			return false
		var sc = main.showcase
		var backdrop_done: bool = not main._showcase_wanted() or (sc != null and is_instance_valid(sc) and bool(sc.get("showcase_ready")))
		if main._title_up() and main.battle == null and not main.retire_pending() and backdrop_done:
			await _pause(1.5)
			return true
		await get_tree().process_frame
	_fail("the title did not settle within %d s" % int(TITLE_TIMEOUT_S))
	return false


# Waits for the battle's first order (load_clock.first_order closes the line), skipping any skill-target pick.
func _first_order(n: int) -> Node:
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < BATTLE_TIMEOUT_S * 1000.0:
		if main.quitting:
			return null
		var b = main.battle
		if b != null and is_instance_valid(b) and b.get("_deployment_api") != null and b.hud.get("ask_panel") != null:
			await _pause(0.5)   # a player reads the pick; picker_shown to picker_done is counted apart
			if is_instance_valid(b) and b.get("_deployment_api") != null:
				b._on_action("ask", "skip_skill_target")
		if LoadClock.count >= n and not LoadClock.active:
			return b
		await get_tree().process_frame
	_fail("battle %d took no order within %d s (last stamp %s)" % [n, int(BATTLE_TIMEOUT_S), str(LoadClock.marks.back() if not LoadClock.marks.is_empty() else "none")])
	return null


func _quick(n: int) -> void:
	for i in n:
		if not await _title_quiet():
			return
		_soak_row(i)
		var qb := _title_button("Quick battle")
		if qb == null:
			_fail("no Quick battle button on the title")
			return
		qb.pressed.emit()
		var b = await _first_order(i + 1)
		if b == null:
			return
		await _pause(2.0)
		await _stage_shots(b, i + 1)
		if is_instance_valid(b) and main.battle == b:
			b._on_action("to_title", null)
	if await _title_quiet():
		_soak_row(n)   # issue 3055: after the last battle too


func _campaign() -> void:
	if not await _title_quiet():
		return
	# New run, seeded so every PC run meets the same first battle (the button's own call, plus the seed)
	main.new_run({"player_path_seed": int(OS.get_environment("VS_LOAD_CLOCK_SEED")) if OS.get_environment("VS_LOAD_CLOCK_SEED") != "" else 31})
	await _pause(1.0)
	# The player-path recorder's campaign steps (story cards, teaching cards, choices, the map pick and the Jump press),
	# driven here without its recording: its log goes to a side file beside the clock's.
	var pp = PlayerPath.new()
	pp.main = main
	pp.headless = DisplayServer.get_name() == "headless"
	pp.route = {"sector_enemy": "", "stops": ["0-0"]}
	pp.report_file = FileAccess.open(LoadClock.path.get_basename() + "_campaign_steps.jsonl", FileAccess.WRITE)
	add_child(pp)
	var steps := 0
	while steps < 70 and not main.quitting:
		steps += 1
		var host = main.campaign
		if not is_instance_valid(host):
			_fail("the campaign returned to the title")
			return
		if host.in_battle or LoadClock.active:
			break
		var run = host.C.RUN
		if run is Dictionary and run.get("map") is Dictionary:
			pp.route["sector_enemy"] = str(run["map"].get("fac", ""))
		if not await pp._campaign_step(host):
			return
		await _pause(0.4)
	if not LoadClock.active and not (is_instance_valid(main.campaign) and main.campaign.in_battle):
		_fail("the campaign never jumped to a battle")
		return
	if await _first_order(LoadClock.count) == null:
		return
	await _pause(2.0)


# Issue 3055: VS_LOAD_CLOCK_SHOTS="1,4" saves the listed Quick battles' pictures beside the log, at the battle camera
# (radius 170, as the player sees it) and at camera 26 on the first ship by id, so battle 1 and battle 4 of the same seed
# on the kept stage can be compared for anything one battle leaves on the next. Windowed only; after the first order.
func _stage_shots(b: Node, n: int) -> void:
	var spec := OS.get_environment("VS_LOAD_CLOCK_SHOTS")
	if spec == "" or not str(n) in spec.split(",") or DisplayServer.get_name() == "headless":
		return
	if not is_instance_valid(b) or b.get("cam") == null or (b.views as Dictionary).is_empty():
		return
	var cam = b.cam
	var ids: Array = (b.views as Dictionary).keys()
	ids.sort()
	var first = b.views[ids[0]]
	for pose in [["c170", cam.home_r, cam.home], ["c26", 26.0, (first as Node3D).global_position if first is Node3D else cam.home]]:
		if not is_instance_valid(b):
			return
		cam.focus(pose[2], pose[1])
		cam.snap()
		for _f in 10:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var file := LoadClock.path.get_basename() + "_b%d_%s.png" % [n, pose[0]]
		# the shared provenance stamp (picture_provenance_selftest); loaded here only, so the player's game never loads it
		var err: Error = load("res://tools/picture_provenance.gd").save_png(img, file, load("res://tools/picture_provenance.gd").capture_stage())
		print("[loadclock] shot battle %d %s %s (%s)" % [n, pose[0], file, error_string(err)])


# Issue 3055: the 10-battle soak. Before each Quick battle press (the title quiet, the last battle freed or parked), one
# line of what the process holds: nodes, orphans, objects, resources, RAM and video memory, and the nodes of the title's
# backdrop battle and of the kept battle stage apart (the backdrop changes faction and map each visit).
func _soak_row(i: int) -> void:
	var sc = main.showcase
	var stage = main.get("stage_battle")
	var count := func(n) -> int:
		if n == null or not is_instance_valid(n):
			return 0
		return (n as Node).find_children("*", "", true, false).size() + 1
	var row := {"before_battle": i + 1, "nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"orphans": int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
		"objects": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"resources": int(Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)),
		"ram_mb": snappedf(Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0, 0.1),
		"vram_mb": snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 0.1),
		"tex_mb": snappedf(Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / 1048576.0, 0.1),
		"buf_mb": snappedf(Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / 1048576.0, 0.1),
		"backdrop_nodes": count.call(sc), "stage_nodes": count.call(stage),
		"stage_battles": int(stage.get("stage_battles")) if stage != null and is_instance_valid(stage) else 0,
		"stager_keys": int(stage.stage.seen_count()) if stage != null and is_instance_valid(stage) and stage.get("stage") != null else 0}
	print("[loadclock] soak %s" % JSON.stringify(row))
	var f: FileAccess = null
	var p := LoadClock.path.get_basename() + "_soak.jsonl"
	if FileAccess.file_exists(p):
		f = FileAccess.open(p, FileAccess.READ_WRITE)
		if f != null:
			f.seek_end()
	else:
		f = FileAccess.open(p, FileAccess.WRITE)
	if f != null:
		f.store_line(JSON.stringify(row))
		f.close()
