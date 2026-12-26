extends SceneTree
# godot --headless --path godot --script res://main/test/campaign_host_prefetch_burn6_check.gd
# Issue 4614 (Refs 4366): Continue, New run and Career compiled their scripts inside the click, 1.2 to 1.9 s with the window
# frozen. Workers now read them behind the title. This runs Main's real windowed launch with a made-up first draw, presses
# the title's own buttons and checks:
#   1. launch: the reads start after the F9 note box is mounted, ahead of the battle read, and the launch does not wait;
#   2. a click while the real scripts are still being compiled keeps frames coming, then opens the campaign once;
#   3. a click once they are read opens the campaign inside the click, as before;
#   4. a second click, or another pick, opens one screen: the newest;
#   5. Settings, a new title or a quick battle ends the wait. A resized menu does not, and an open F9 note holds it;
#   6. a failed or stalled read keeps the title and says so, and the next click works;
#   7. Career waits the same way;
#   8. headless runs, bot runs and the recorder read nothing on a worker;
#   9. freeing Main, or the real quit, in the middle of a wait opens nothing and leaves no read on the loader.
# Only the read in 2 depends on the machine, and it is never timed. Later cases hold a finished read as still running.

const GUARD := preload("res://tools/ci/check_guard.gd")
const Main := preload("res://main/main.gd")
const Host := preload("res://main/campaign_host.gd")
const LOAD_NOTICE := "The campaign could not load."
const UNREAD := "res://ui/career/rename_dialog.gd"   # a small script nothing here has loaded
# The campaign screens preload these. Read here first: the dummy renderer is not safe to make a material on a worker.
const MATERIALS := ["line_dot", "line_mark", "line_quad", "line_strip", "craft_trail", "squadron_craft_skin"]


class TestMain extends Main:
	var order: Array[String] = []
	var notes_up := false
	var asked := 0             # reads on the loader when the prefetch handed back
	var quick_battles := 0

	func _wait_for_first_draw() -> bool:
		return true

	func _title_can_draw() -> bool:
		return true

	func _open_session() -> void:
		pass

	func _showcase_wanted() -> bool:
		return false

	func _mount_playtest_notes() -> void:
		order.append("notes")
		super()

	func _prefetch_campaign() -> void:
		order.append("campaign")
		notes_up = is_instance_valid(playtest_notes) and playtest_notes.is_inside_tree()
		super()
		asked = _campaign_reading.size()

	func _prefetch_battle() -> void:
		order.append("battle")   # noted, never started

	func battle_parts_ready() -> bool:
		return true

	func quick_battle() -> void:
		quick_battles += 1


var failures := 0
var materials: Array[Resource] = []


func _init() -> void:
	GUARD.arm(self, "campaign_host_prefetch_burn6_check", 240.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, why: String) -> void:
	if ok:
		print("  ok: ", why)
	else:
		failures += 1
		printerr("FAIL: ", why)


func _run() -> void:
	# the real title and campaign read and write the player's files, so only in a throwaway profile
	var user := ProjectSettings.globalize_path("user://").replace("\\", "/").to_lower()
	var temp := OS.get_temp_dir().replace("\\", "/").simplify_path().trim_suffix("/").to_lower()
	if not user.contains("/godot_checks/xdg/") and not user.begins_with(temp + "/"):
		printerr("FAIL: refusing to use settings outside a temporary profile")
		quit(1)
		return
	root.size = Vector2i(1920, 1080)
	for file in MATERIALS:
		materials.append(load("res://render/shaders/%s.tres" % file))
	for path in _paths():
		check(not ResourceLoader.has_cached(path), "%s is not compiled with Main or the host" % path.get_file())
	var main := await _launch()
	await _early_click(main)
	await _warm_click(main)
	await _double_click(main)
	await _ended_waits(main)
	await _held_waits(main)
	await _bad_reads(main)
	await _career(main)
	await _nothing_threaded(main)
	await _freed_main(main)
	await _real_quit()


func _launch() -> TestMain:
	RenderingServer.render_loop_enabled = false   # only this check emits a draw
	var main := TestMain.new()
	main.campaign_ahead_headless = true
	main.prefetch_limit_ms = 200000   # a busy PC may take a minute to compile; the check guard ends a real stall
	root.add_child(main)
	await _draw()
	while main.title == null:
		await process_frame   # the title waits for the campaign host read
	check(main.order.is_empty() and main._campaign_reading.is_empty(), "launch: nothing is read ahead before the title has painted")
	RenderingServer.frame_post_draw.emit()
	while not "battle" in main.order:
		await process_frame
	RenderingServer.render_loop_enabled = true
	check(main.order == ["notes", "campaign", "battle"], "launch: the note box, then the campaign reads, then the battle read %s" % str(main.order))
	check(main.notes_up, "launch: the F9 note box is in the tree before the first campaign read")
	check(main.asked == _paths().size(), "launch: every script is on a worker when the launch goes on (%d of %d)" % [main.asked, _paths().size()])
	return main


func _early_click(main: TestMain) -> void:
	check(not main._campaign_reading.is_empty(), "early click: the real scripts are still being compiled")
	var shown := main.title
	_press(main, "New run")
	check(main.campaign == null and main.title == shown, "early click: the click hands back with the title still up")
	_press(main, "New run")
	var frames := 0
	while main.campaign == null and not main._campaign_reading.is_empty():
		frames += 1
		await process_frame
	check(frames >= 5, "early click: frames keep coming until the scripts are read (%d)" % frames)
	await _frames(2)
	check(_hosts(main) == 1 and main.campaign != null and main.campaign.ui != null and main.title == null, "early click: two clicks opened one campaign")
	check(_kind(main) == "admiral", "early click: New run's own page is up (%s)" % _kind(main))
	check(_loader_clear(), "early click: no read is left on the loader")
	await _back_to_title(main)


func _warm_click(main: TestMain) -> void:
	_press(main, "New run")
	check(_hosts(main) == 1 and _kind(main) == "admiral", "warm click: the campaign is open before the click returns")
	main.new_run({"screen": "legacy"})
	check(_hosts(main) == 1 and _kind(main) == "admiral", "warm click: another press in the same frame does not open a second campaign")
	await _back_to_title(main)


func _double_click(main: TestMain) -> void:
	_hold(main)
	_press(main, "New run")
	await _frames(3)
	_press(main, "New run")
	await _frames(3)
	_press(main, "Progression")
	await _frames(3)
	check(main.campaign == null, "double click: nothing opens while the read runs")
	await _release(main)
	check(_hosts(main) == 1 and _kind(main) == "legacy", "double click: three picks opened the newest one only (%d, %s)" % [_hosts(main), _kind(main)])
	await _back_to_title(main)


func _ended_waits(main: TestMain) -> void:
	var enders := {
		"Settings": func() -> void:
			main.title._settings()
			main.title._close_settings(),
		"a new title": func() -> void: main.show_title(),
		"a quick battle": func() -> void: _press(main, "Quick battle"),
		"Settings on a resized menu": func() -> void:
			main.title._rebuild()
			await _frames(2)
			main.title._settings()
			main.title._close_settings(),
	}
	for what: String in enders:
		_hold(main)
		_press(main, "New run")
		await _frames(2)
		await enders[what].call()
		await _release(main)
		check(main.campaign == null and main._title_up() and main.title.toast_lbl.text != LOAD_NOTICE, "%s ends a waiting New run, with no word of a failed load" % what)
	check(main.quick_battles == 1, "the quick battle that ended the wait still starts")
	_press(main, "New run")
	check(_hosts(main) == 1, "a fresh click after an ended wait still works")
	await _back_to_title(main)


func _held_waits(main: TestMain) -> void:
	_hold(main)
	_press(main, "New run")
	await _frames(2)
	main.title._rebuild()
	await _release(main)
	check(_hosts(main) == 1, "a menu rebuilt by a resize keeps the waiting New run")
	await _back_to_title(main)
	_hold(main)
	_press(main, "New run")
	await _frames(2)
	main.prefetch_limit_ms = 60
	paused = true   # as the F9 note box does
	var until := Time.get_ticks_msec() + 200
	while Time.get_ticks_msec() < until:
		await process_frame
	await _release(main)
	check(main.campaign == null and main._title_up(), "no screen changes under an open F9 note")
	main.prefetch_limit_ms = 200000
	paused = false
	await _frames(4)
	check(_hosts(main) == 1, "New run goes on once the note is closed, however long it was open")
	await _back_to_title(main)


func _bad_reads(main: TestMain) -> void:
	# a read that never ends
	_hold(main)
	main.prefetch_limit_ms = 0
	_press(main, "New run")
	await _frames(2)
	check(main.campaign == null and main._title_up() and main.title.toast_lbl.text == LOAD_NOTICE, "a stalled read keeps the title and says so")
	check(not main._campaign_reading.is_empty(), "a stalled read is left alone, never joined")
	main.prefetch_limit_ms = 200000
	await _release(main)
	# a read that ended without a script: nothing is registered, so its status is INVALID_RESOURCE
	main._campaign_kept.erase(Host.UI_G3)
	main._campaign_reading.append(Host.UI_G3)
	_press(main, "New run")
	await _frames(4)
	check(main.campaign == null and main._title_up() and main.title.toast_lbl.text == LOAD_NOTICE, "a failed read keeps the title and says so")
	_press(main, "New run")
	check(_hosts(main) == 1, "the next click after a failed read works")
	await _back_to_title(main)
	# a real failure on the loader, which prints Godot's own parse error
	var broken := "user://broken_4614.tres"
	var f := FileAccess.open(broken, FileAccess.WRITE)
	f.store_string("not a resource")
	f.close()
	check(not await main._campaign_scripts_ready([broken], main._title_pick()), "a file the loader refuses is not ready")
	check(ResourceLoader.load_threaded_get_status(broken) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE, "a refused file is taken off the loader")
	DirAccess.remove_absolute(broken)
	# a click with nothing asked for beforehand
	check(not ResourceLoader.has_cached(UNREAD), "the unread script is still unread")
	var got := []
	var ask := func() -> void: got.append(await main._campaign_scripts_ready([UNREAD], main._title_pick()))
	ask.call()
	check(got.is_empty() and UNREAD in main._campaign_reading, "a cold click asks a worker for the script and hands back")
	while got.is_empty():
		await process_frame
	check(got == [true] and main._campaign_kept.has(UNREAD), "a cold click goes on once its own read is done")


func _career(main: TestMain) -> void:
	_press(main, "Career")
	check(_stories(main) == 1, "Career opens inside the click once its scripts are read")
	main.show_title()
	await _frames(2)
	_hold(main, Host.STORY)
	_press(main, "Career")
	await _frames(3)
	_press(main, "Career")
	await _frames(3)
	check(_stories(main) == 0, "Career waits for its scripts with the title up")
	await _release(main)
	check(_stories(main) == 1, "two Career clicks opened one Career (%d)" % _stories(main))
	main.show_title()
	await _frames(2)
	_hold(main, Host.STORY)
	_press(main, "Career")
	await _frames(2)
	_press(main, "New run")
	await _release(main)
	check(_hosts(main) == 1, "New run replaces a waiting Career")
	await _back_to_title(main)
	check(_stories(main) == 0, "the replaced Career never opens")


func _nothing_threaded(main: TestMain) -> void:
	main._campaign_kept.clear()
	for why: String in ["a headless run", "a bot run", "the recorder"]:
		main.campaign_ahead_headless = why != "a headless run"
		main.bot_mode = why == "a bot run"
		main.player_path = main if why == "the recorder" else null
		main._prefetch_campaign()
		check(main._campaign_reading.is_empty() and main._campaign_kept.is_empty() and main.asked == 0, "%s asks for no campaign read" % why)
		check(await main._campaign_scripts_ready([UNREAD], main._title_pick()), "%s opens the campaign without a wait" % why)
	main.bot_mode = false
	main.player_path = null
	main.campaign_ahead_headless = false
	_press(main, "New run")
	check(_hosts(main) == 1, "a headless New run opens inside the click")
	await _back_to_title(main)
	main.campaign_ahead_headless = true


func _freed_main(main: TestMain) -> void:
	_hold(main)
	_press(main, "New run")
	await _frames(2)
	if is_instance_valid(main.playtest_notes):
		main.playtest_notes.queue_free()
	main.queue_free()
	await _frames(3)
	check(not is_instance_valid(main) and _loader_clear(), "freeing Main in the middle of a wait leaves no read on the loader")


# The real quit ends the process, so it comes last and the result is printed as the tree goes.
func _real_quit() -> void:
	var main := TestMain.new()
	main.campaign_ahead_headless = true
	main.args["battle"] = true   # its launch waits for a draw that never comes
	root.add_child(main)
	await main.show_title()
	_hold(main)
	_press(main, "New run")
	await _frames(2)
	main.quit_clean()
	check(main._campaign_reading.is_empty() and main._campaign_kept.is_empty() and main.retired_prefetch_count() == 0 and _loader_clear(), "the quit takes the campaign reads off the loader")
	main.hold_campaign_read = false
	root.tree_exiting.connect(func() -> void:
		check(main.campaign == null, "a New run still waiting at the quit opens nothing")
		print("%s: campaign_host_prefetch_burn6_check (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
		quit(1 if failures else 0))


# ---------------------------------------------------------------- helpers

func _paths() -> Array:
	var out := []
	for path in Main.CAREER_READ_AHEAD + Host.READ_AHEAD:
		if not path in out:
			out.append(path)
	return out


# Count one script as still being read. It is cached by now, so the loader has it at once and Main is told to wait.
func _hold(main: TestMain, path := Host.UI_G3) -> void:
	main._campaign_kept.erase(path)
	ResourceLoader.load_threaded_request(path)
	main._campaign_reading.append(path)
	main.hold_campaign_read = true


func _release(main: TestMain) -> void:
	main.hold_campaign_read = false
	await _frames(4)


func _press(main: TestMain, text: String) -> void:
	for b in main.title.menu.get_children():
		if b is Button and b.text == text:
			b.pressed.emit()
			return
	check(false, "the title has a %s button" % text)


func _hosts(main: TestMain) -> int:
	return main.get_children().filter(func(n: Node) -> bool: return n is Host and not n.is_queued_for_deletion()).size()


func _stories(main: TestMain) -> int:
	return main.title.get_children().filter(func(n: Node) -> bool: return n.get_script() == load(Host.STORY)).size()


func _kind(main: TestMain) -> String:
	return str(main.campaign.C.page.get("kind", "")) if main.campaign != null else "no campaign"


func _loader_clear() -> bool:
	return _paths().all(func(path: String) -> bool: return ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE)


func _back_to_title(main: TestMain) -> void:
	if main.campaign != null:
		main.campaign.run_over.emit({"result": "title"})
	await _frames(4)
	check(main.campaign == null and main._title_up() and _hosts(main) == 0, "back on the title")


func _frames(n: int) -> void:
	for i in n:
		await process_frame


# Let the launch run to its next wait for a draw, then give it one.
func _draw() -> void:
	await _frames(3)
	RenderingServer.frame_post_draw.emit()
	await _frames(3)
