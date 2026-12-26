extends SceneTree
# godot --headless --path godot --script res://main/test/campaign_host_prefetch_burn6_check.gd
# Issue 4614 (Refs 4366): Continue, New run and Career compiled their scripts inside the click, 1.2 to 1.9 s with the window
# frozen. Workers now read them behind the title. This runs Main's real windowed launch with a made-up first draw, presses
# the title's own buttons and checks:
#   1. launch: the F9 note box is mounted before the first read, even for a click in the first draw's own frame, the battle
#      read comes last and the launch does not wait;
#   2. a click while the real scripts are still being compiled keeps frames coming, then opens the campaign once;
#   3. a click once they are read opens the campaign inside the click, as before;
#   4. a second click, or another pick, opens one screen: the newest;
#   5. Settings, a new title or a quick battle ends the wait, and so does a title or a Main that is gone. A resized menu does
#      not, and an open F9 note holds it, even one opened after the last read ended;
#   6. a failed or stalled read keeps the title and says so, and the next click works;
#   7. Career waits the same way;
#   8. headless runs, bot runs, the recorder and a script that runs the game itself (front_end_shots.gd C37) read nothing on a
#      worker. New run from such a script, or with a job's seed, is open when the call returns, even before the title is up;
#   9. freeing Main, or the real quit, in the middle of a wait opens nothing and leaves no read on the loader, not even one
#      that is still running;
#  10. each of the nine places Main keeps a read, over the five ways Main can leave, holds nothing after it, and nor does a
#      read that had failed before Main left. A script, an effects atlas or a backdrop read that never ends is given up after
#      a limit, and named. A backdrop read that fails in play is off the loader at once, so a new request reads it again.
#      Godot counts the requests for a file, and each read here is asked for twice. A battle that tries a broken atlas again,
#      1, 2 or 4 times, leaves none either. In play Main takes back its own request only, never the battle's;
#  11. a file that a script preloads is read by the worker that compiles the script, and the task Godot queued for it is left
#      over. That has ended too when Main is gone. It is on no load status, and an engine that exits under it can hang.
#      Machines with up to six threads run it late every time. The check fills all but one of the pool's slots, so that any
#      machine does;
#  12. the game ended while the real campaign and battle scripts, the battle's sound clips and every other launch read run: by
#      a window close, by a bare SceneTree.quit(), and with Main freed in the frame of either kind of quit. Every read has
#      ended after it, no script error is printed and the process exits 0. A script compiles once in a process, so each of
#      these ends a second Godot, started first and run next to the rest. One that is stuck is ended and named.
#  13. a quit takes every atlas from the real effects too, when Main holds no fx.gd of its own: their two lists are empty after
#      it, and a warm-up that still waits for one stops there and loads nothing in the quit's own frame.
# Only the read in 2 depends on the machine, and it is never timed. Later cases hold a finished read as still running.
# Every part prints how long it took. The whole check must stay well under the 300 s that run_checks.sh gives it.

const GUARD := preload("res://tools/ci/check_guard.gd")
const Main := preload("res://main/main.gd")
const Host := preload("res://main/campaign_host.gd")
const LOAD_NOTICE := "The campaign could not load."
const UNREAD := "res://ui/career/rename_dialog.gd"   # a small script nothing here has loaded
# HeldLoader's files. Each name starts with how many ms its read lasts.
const LATE := "user://500_late.held"
const STUCK := "user://0_stuck.held"                 # this one lasts until the check lets it go
const NESTED := "user://150_nested.held"             # NEST preloads it
const NEST := "user://nest_4614.gd"
const BOOK := "user://book_4614.gd"                  # stands in for fx/layers/book.gd, which fx.gd preloads as LW_BOOK
const FX := "user://fx_4614.gd"
const COLD_END := "--cold-end-4614"                  # an argument for the second Godot: which end it runs
const COLD_LIMIT_MS := 110_000                       # a second Godot takes 15 to 25 s; one still there after this is stuck
# The campaign screens preload these. Read here first: the dummy renderer is not safe to make a material on a worker.
const MATERIALS := ["line_dot", "line_mark", "line_quad", "line_strip", "craft_trail", "squadron_craft_skin"]


class TestMain extends Main:
	var order: Array[String] = []   # "read" is the first script asked for, "notes" the frame box really mounted
	var notes_up := false           # the note box was in the tree at that first read
	var asked := 0                  # scripts on a worker, or already read, when the prefetch handed back
	var quick_battles := 0
	var reads_battle := false
	var clips: Array = []           # the sound clips the real battle read asked for
	var driven := false             # this check runs the game from a script; Main is told so only where that is checked
	var backdrop := false           # a backdrop battle is wanted, so its reads go on
	var exit_wait := -1             # how long its exit may still wait for reads, in ms

	func _driven_by_script(_loop := Engine.get_main_loop()) -> bool:
		return driven

	func _drain_retired_prefetches_blocking(limit_ms := read_drain_limit_ms) -> void:
		exit_wait = limit_ms
		super(limit_ms)

	func really_driven(loop: MainLoop) -> bool:
		return super._driven_by_script(loop)

	func _wait_for_first_draw() -> bool:
		return true

	func _title_can_draw() -> bool:
		return true

	func _open_session() -> void:
		pass

	func _showcase_wanted() -> bool:
		return backdrop

	func _mount_playtest_notes() -> void:
		var had := is_instance_valid(playtest_notes)
		super()
		if not had and is_instance_valid(playtest_notes):
			order.append("notes")

	func _read_campaign_script(path: String) -> void:
		if not "read" in order:
			order.append("read")
			notes_up = is_instance_valid(playtest_notes) and playtest_notes.is_inside_tree()
		super(path)

	func _prefetch_campaign() -> void:
		order.append("campaign")
		super()
		asked = _campaign_reading.size() + _campaign_kept.size()

	func _prefetch_battle() -> void:
		order.append("battle")   # noted, and started only for a cold close
		if reads_battle:
			super()
			clips = Sfx._pending.keys()

	func battle_parts_ready() -> bool:
		return true

	func quick_battle() -> void:
		quick_battles += 1


# A read that lasts as long as its name says, however fast the machine is, and is counted.
class HeldLoader extends ResourceFormatLoader:
	var lock := Mutex.new()
	var begun := 0
	var ended := 0
	var let_go := Semaphore.new()

	func _get_recognized_extensions() -> PackedStringArray:
		return PackedStringArray(["held"])

	func _exists(path: String) -> bool:
		return path.ends_with(".held")

	func _load(path: String, _original_path: String, _sub_threads: bool, _cache_mode: int) -> Variant:
		lock.lock()
		begun += 1
		lock.unlock()
		OS.delay_msec(path.get_file().get_slice("_", 0).to_int())
		var deadline := Time.get_ticks_msec() + 30_000   # a broken check must not hold the engine at its exit
		while path == STUCK and not let_go.try_wait() and Time.get_ticks_msec() < deadline:
			OS.delay_msec(2)
		lock.lock()
		ended += 1
		lock.unlock()
		# Not a script. Godot names what it read with the loader locked, and naming a script waits for the compile lock, so
		# next to a worker that is compiling it deadlocks.
		return ERR_FILE_CORRUPT if path.contains("broken") or path.contains("failed") else Resource.new()



var failures := 0
var clips: Array = []   # in a second Godot: every sound clip its launch asked for
var materials: Array[Resource] = []
var held := HeldLoader.new()
var cold_left := 0        # second Godots that have not reported yet
var last_main: TestMain   # the one whose own quit ends the check
var started := 0          # when the first part began, and the last
var last_part := 0
var before_frame := Callable()   # called once, ahead of the next frame's process_frame


func _init() -> void:
	if not _cold_end().is_empty():
		var f := FileAccess.open(_cold_file(_cold_end(), "pid"), FileAccess.WRITE)
		f.store_string(str(OS.get_process_id()))
		f.close()
	GUARD.arm(self, "campaign_host_prefetch_burn6_check", 240.0 if _cold_end().is_empty() else 100.0)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


# Before process_frame, where the system's own events arrive.
func _process(_delta: float) -> bool:
	if not before_frame.is_null():
		var act := before_frame
		before_frame = Callable()
		act.call()
	return false


func _write(to: String, text: String) -> void:
	var f := FileAccess.open(to, FileAccess.WRITE)
	f.store_string(text)
	f.close()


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
	ResourceLoader.add_resource_format_loader(held)
	if not _cold_end().is_empty():
		await _run_cold_end(_cold_end())
		return
	_write(NEST, "extends Node\nconst N := preload(\"%s\")\n" % NESTED)   # the second Godots read it too
	_write(BOOK, "static var _pending := []\n")
	_write(FX, "const LW_BOOK := preload(\"%s\")\n" % BOOK)
	root.tree_exiting.connect(_verdict)
	for path in _paths():
		check(not ResourceLoader.has_cached(path), "%s is not compiled with Main or the host" % path.get_file())
	started = Time.get_ticks_msec()
	_cold_ends()   # next to the rest of the check
	var main := await _launch(true)
	_took(started, "launch")
	for part: Callable in [_early_click, _warm_click, _double_click, _ended_waits, _held_waits, _bad_reads, _career, _nothing_threaded, _driven_calls, _gone_title, _gone_main]:
		await _timed(part, [main])
	for part: Callable in [_every_owner, _stuck_reads, _lost_reads, _asked_again, _shared_reads, _real_effects, _stray_reads, _cold_ends_done]:
		await _timed(part)
	last_part = Time.get_ticks_msec()
	await _real_quit(await _launch(false))


func _timed(part: Callable, args := []) -> void:
	var from := Time.get_ticks_msec()
	await part.callv(args)
	_took(from, part.get_method().trim_prefix("_"))


func _took(from: int, what: String) -> void:
	print("  time: %.1f s for %s" % [(Time.get_ticks_msec() - from) / 1000.0, what])


# Main's launch up to the first draw of the title, which the caller emits.
func _to_title() -> TestMain:
	RenderingServer.render_loop_enabled = false   # only this check emits a draw
	var main := TestMain.new()
	main.campaign_ahead_headless = true
	main.prefetch_limit_ms = 200000   # a busy PC may take a minute to compile; the check guard ends a real stall
	root.add_child(main)
	await _draw()
	while main.title == null:
		await process_frame   # the title waits for the campaign host read
	return main


# The title waits for a draw of its own. `click` presses New run in that draw's frame, before the launch goes on.
func _launch(click: bool) -> TestMain:
	var main := await _to_title()
	check(main.order.is_empty() and main._campaign_reading.is_empty(), "launch: nothing is read ahead before the title has painted")
	RenderingServer.frame_post_draw.emit()
	check(main.order.is_empty(), "launch: the frame of the first draw is left to the title")
	if click:
		var shown := main.title
		_press(main, "New run")
		check(main.order == ["notes", "read"] and main.notes_up, "cold click: the F9 note box is in the tree before the click asks for a script %s" % str(main.order))
		check(main.campaign == null and main.title == shown, "cold click: the click hands back with the title still up")
	while not "battle" in main.order:
		await process_frame
	RenderingServer.render_loop_enabled = true
	var want := ["notes", "read", "campaign", "battle"] if click else ["notes", "campaign", "read", "battle"]
	check(main.order == want and main.notes_up, "launch: the note box, then the campaign reads, then the battle read %s" % str(main.order))
	if click:
		check(main.asked == _paths().size(), "launch: every script is on a worker or already read when the launch goes on (%d of %d)" % [main.asked, _paths().size()])
	else:
		check(main._campaign_kept.has_all(_paths()), "launch: scripts that are already cached are held at once")
	return main


# The click in _launch is still waiting. This is a second one.
func _early_click(main: TestMain) -> void:
	check(not main._campaign_reading.is_empty() and main.campaign == null, "early click: the real scripts are still being compiled")
	_press(main, "New run")
	var frames := 0
	while main.campaign == null and not main._campaign_reading.is_empty():
		frames += 1
		await process_frame
	check(frames >= 5, "early click: frames keep coming until the scripts are read (%d)" % frames)
	await _frames(2)
	check(_hosts(main) == 1 and main.campaign != null and main.campaign.ui != null and main.title == null, "early click: two clicks opened one campaign")
	check(_kind(main) == "admiral", "early click: New run's own page is up (%s)" % _kind(main))
	while not main._campaign_reading.is_empty():
		await process_frame   # Career's scripts, which New run did not wait for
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
		"Settings in the step that resized the menu": func() -> void:
			main.title._rebuild()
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
	# The last read is taken in Main's own frame step and the wait goes on in the next frame. F9 can land between the two.
	for pick: String in ["New run", "Career"]:
		var path: String = Host.UI_G3 if pick == "New run" else Host.STORY
		var opened := _hosts if pick == "New run" else _stories
		_hold(main, path)
		_press(main, pick)
		await _frames(2)
		main.hold_campaign_read = false
		while not main._campaign_reading.is_empty():
			main._step_campaign_read()
		main.playtest_notes.open_note()
		check(paused and main.playtest_notes.is_modal_open(), "%s: the F9 note opens after the last read ended" % pick)
		await _frames(6)
		check(opened.call(main) == 0 and main._title_up() and main.playtest_notes.is_modal_open(), "%s does not open under that note" % pick)
		main.playtest_notes.cancel_note()
		check(not paused, "%s: the note is closed" % pick)
		await _frames(3)
		check(opened.call(main) == 1, "%s opens once that note is closed (%d)" % [pick, opened.call(main)])
		if pick == "New run":
			await _back_to_title(main)
		else:
			main.show_title()
			await _frames(2)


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
	# a real failure on the loader. A text file would print "Parse Error", which the local runner counts as a failed check.
	var broken := "user://broken_4614.res"
	var f := FileAccess.open(broken, FileAccess.WRITE)
	f.store_string("not a resource")
	f.close()
	check(not await main._campaign_scripts_ready([broken], main._title_pick()), "a file the loader refuses is not ready")
	check(ResourceLoader.load_threaded_get_status(broken) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE, "a refused file is taken off the loader")
	DirAccess.remove_absolute(broken)
	# A backdrop read that fails goes off the loader too, in a build of its own and when an earlier build left it. Left there,
	# every later load() of that file would get the same failure.
	main.backdrop = true
	for left: bool in [false, true]:
		var bad := "user://0_broken_backdrop_%s.held" % left
		if left:
			ResourceLoader.load_threaded_request(bad)
			main._retired_prefetches.append(bad)
			_until_failed([bad])
		var tries := held.begun
		check(await main._prefetch_showcase_resources([bad] as Array[String], main._showcase_gen, main.title.get_instance_id()), "a backdrop goes on without a file that failed")
		check(ResourceLoader.load_threaded_get_status(bad) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE and main._showcase_prefetches.is_empty(), "a failed backdrop read is taken off the loader")
		check(held.begun == tries + 1, "it was read anew (%d)" % (held.begun - tries))
	main.backdrop = false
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
	for why: String in ["a headless run", "a bot run", "the recorder", "a script that runs the game"]:
		main.campaign_ahead_headless = why != "a headless run"
		main.bot_mode = why == "a bot run"
		main.player_path = main if why == "the recorder" else null
		main.driven = why == "a script that runs the game"
		main._prefetch_campaign()
		check(main._campaign_reading.is_empty() and main._campaign_kept.is_empty() and main.asked == 0, "%s asks for no campaign read" % why)
		check(await main._campaign_scripts_ready([UNREAD], main._title_pick()), "%s opens the campaign without a wait" % why)
	main.bot_mode = false
	main.player_path = null
	main.driven = false
	main.campaign_ahead_headless = false
	_press(main, "New run")
	check(_hosts(main) == 1, "a headless New run opens inside the click")
	await _back_to_title(main)
	main.campaign_ahead_headless = true


# Jobs that call new_run themselves and look for the campaign a moment later. UI_G3 is held as still being read, so a wait
# would leave the title up.
func _driven_calls(main: TestMain) -> void:
	var plain := MainLoop.new()
	check(main.really_driven(self) and not main.really_driven(plain), "Main knows a script that runs the game from Godot's own loop")
	plain.free()
	for how: String in ["a script that runs the game", "a job that gives a seed"]:
		_hold(main)
		main.driven = how == "a script that runs the game"
		main.new_run({} if main.driven else {"player_path_seed": 31})
		check(_hosts(main) == 1 and _kind(main) == "admiral" and main.campaign.ui != null and main.title == null, "%s has its campaign when new_run returns (%d, %s)" % [how, _hosts(main), _kind(main)])
		await _release(main)
		check(_hosts(main) == 1, "%s keeps the one campaign (%d)" % [how, _hosts(main)])
		main.driven = false
		await _back_to_title(main)
	# before the title is up
	RenderingServer.render_loop_enabled = false
	var early := TestMain.new()
	early.campaign_ahead_headless = true
	early.driven = true
	root.add_child(early)
	await process_frame
	check(early.title == null, "the second game has no title yet")
	early.new_run({})
	check(_hosts(early) == 1 and _kind(early) == "admiral", "a script that calls new_run before the title is up has its campaign too")
	await _draw()
	await _draw()
	RenderingServer.render_loop_enabled = true
	await _frames(3)
	check(_hosts(early) == 1 and early.title != null, "the title that was on its way does not close it (%d)" % _hosts(early))
	early.free()


# The title is freed under a waiting pick, with no word to Main.
func _gone_title(main: TestMain) -> void:
	for pick: String in ["New run", "Career"]:
		_hold(main, Host.UI_G3 if pick == "New run" else Host.STORY)
		_press(main, pick)
		await _frames(2)
		main.title.free()
		await _release(main)
		check(main.campaign == null and _hosts(main) == 0 and _stories(main) == 0, "%s opens nothing once its title is gone" % pick)
		main.show_title()
		await _frames(2)


# Main leaves the tree under a waiting pick, in its title's first frames, as after a cold click. A wait that goes on then
# has no tree to ask for a frame: that is a script error, which fails this check. Last, Main is freed.
func _gone_main(main: TestMain) -> void:
	for pick: String in ["New run", "Career"]:
		main.show_title()
		_hold(main, Host.UI_G3 if pick == "New run" else Host.STORY)
		_press(main, pick)
		await create_timer(0.0).timeout   # later in this same frame, with the title's own waits begun
		root.remove_child(main)
		check(_unfinished().is_empty() and main._campaign_reading.is_empty(), "%s: a Main taken out of the tree leaves no read on the loader %s" % [pick, str(_unfinished())])
		await _release(main)
		(main.new_run if pick == "New run" else main.career_from_title).call()
		check(main.campaign == null and _hosts(main) == 0 and _stories(main) == 0, "%s opens nothing on a Main out of the tree, waiting or new" % pick)
		root.add_child(main)
		await _frames(2)
		check(main.campaign == null and _hosts(main) == 0 and _stories(main) == 0, "%s does not open when Main is back either" % pick)
	main.show_title()
	_hold(main)
	_press(main, "New run")
	await _frames(2)
	main._read_campaign_script(LATE)
	check(LATE.get_file() in _unfinished(), "a script nobody has compiled is being read")
	main.queue_free()
	await _frames(2)
	check(not is_instance_valid(main) and _unfinished().is_empty(), "freeing Main in the middle of a wait leaves no read on the loader %s" % str(_unfinished()))


# A new Main with no launch of its own.
func _bare_main() -> TestMain:
	var main := TestMain.new()
	main.campaign_ahead_headless = true
	root.add_child(main)
	await process_frame
	return main


# Waits with no frame, so that Main does not collect them.
func _until_failed(paths: Array) -> void:
	var deadline := Time.get_ticks_msec() + 20_000
	while paths.any(func(path: String) -> bool: return ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS) and Time.get_ticks_msec() < deadline:
		OS.delay_msec(1)


# One read in each place Main keeps them, and every way Main can leave: once with the reads still running, and once with
# every one of them failed before Main leaves.
func _every_owner() -> void:
	var routes := {
		"freed": func(main: TestMain) -> void: main.free(),
		"queued to be freed": func(main: TestMain) -> void: main.queue_free(),
		"taken out of the tree": func(main: TestMain) -> void: root.remove_child(main),
		"freed in the frame of quit_clean()": func(main: TestMain) -> void:
			main.quit_clean()
			main.queue_free(),
		"freed in the frame of a window close": func(main: TestMain) -> void:
			root.propagate_notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
			main.queue_free(),
	}
	for i in routes.size() * 2:
		var route: String = routes.keys()[i % routes.size()]
		var failed := i >= routes.size()
		var main := await _bare_main()
		var book: GDScript = load(BOOK)   # the weapon atlases that the effects still wait for
		book._pending.assign(["one"])
		main._fx_script = load(FX)
		var reads := {}
		for owner: String in ["ahead", "showcase", "planet", "retired", "atlas", "campaign", "broken campaign", "clip", "broken clip"]:
			var path := "user://%d_%d_%s.held" % [0 if failed else 40, i, ("failed " if failed else "") + owner]
			for twice in 2:
				ResourceLoader.load_threaded_request(path)
			reads[path] = owner
		if failed:
			_until_failed(reads.keys())
			check(reads.keys().all(func(path: String) -> bool: return ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_FAILED), "Main %s: every read had failed before it" % route)
		for path: String in reads:
			var owner: String = reads[path]
			match owner.trim_prefix("broken "):
				"ahead": main._ahead_loading = path
				"showcase": main._showcase_prefetches.append(path)
				"planet": main._planet_warmup_path = path
				"retired": main._retired_prefetches.append(path)
				"atlas": Main.FxAtlasStock._pending[path] = {"threaded": true, "buckets": {}}
				"campaign": main._campaign_reading.append(path)
				"clip": Main.Sfx._pending[path] = true
		var left := func() -> Array: return reads.keys().filter(func(path: String) -> bool:
			return ResourceLoader.load_threaded_get_status(path) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE).map(func(path: String) -> String: return reads[path])
		check(left.call().size() == 9, "Main %s: nine reads are on the loader before it" % route)
		routes[route].call(main)
		await _frames(3)
		check(left.call().is_empty() and held.begun == held.ended, "Main %s: none is after it%s %s" % [route, ", failed ones too" if failed else "", str(left.call())])
		check(book._pending.is_empty() and Main.FxAtlasStock._pending.is_empty(), "Main %s: the effects wait for no atlas it took" % route)
		if is_instance_valid(main):
			main.free()


# Main goes on after its limit, by its own exit and by quit_clean(), and says what it left. Nothing may wait past the limit:
# the read is still running once Main has gone on.
func _stuck_reads() -> void:
	for i in 6:
		var what: String = ["a script", "an effects atlas", "a backdrop read"][i % 3]
		var how: String = ["its exit", "quit_clean()"][i / 3]
		var main := await _bare_main()
		main.read_drain_limit_ms = 150
		match what:
			"a script": main._read_campaign_script(STUCK)
			"an effects atlas":
				ResourceLoader.load_threaded_request(STUCK)
				Main.FxAtlasStock._pending[STUCK] = {"threaded": true, "buckets": {}}
				main._fx_common_prefetched = true   # as every launch that asks for them sets it
			"a backdrop read":
				ResourceLoader.load_threaded_request(STUCK)
				main._showcase_prefetches.append(STUCK)
		var from := Time.get_ticks_msec()
		if how == "its exit":
			main.free()
		else:
			main.quit_clean()
			while main.retired_prefetch_count() > 0 and Time.get_ticks_msec() - from < 5000:
				await process_frame
		var gone_on := not is_instance_valid(main) or main.retired_prefetch_count() == 0
		var reading := ResourceLoader.load_threaded_get_status(STUCK) == ResourceLoader.THREAD_LOAD_IN_PROGRESS
		check(gone_on and reading, "%s that does not end does not hold %s (%d ms)" % [what, how, Time.get_ticks_msec() - from])
		if is_instance_valid(main):
			root.remove_child(main)   # before quit_clean() ends the check
			check(main.exit_wait == 0, "%s given up by quit_clean() is not waited for again at the exit (%d ms)" % [what, main.exit_wait])
			main.free()
		held.let_go.post()
		while ResourceLoader.load_threaded_get_status(STUCK) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			await process_frame
		ResourceLoader.load_threaded_get(STUCK)
		await _frames(2)


# Reads on no list any more when Main goes. FxAtlasStock lets an atlas that fails in play off its list and leaves it on the
# loader, and Main's own flag for the host goes down when that read fails.
func _lost_reads() -> void:
	var main := await _bare_main()
	var bad := "user://0_broken_atlas_in_play.held"
	ResourceLoader.load_threaded_request(Main.HOST_SCRIPT)
	ResourceLoader.load_threaded_request(bad)
	Main.FxAtlasStock._pending[bad] = {"threaded": true, "buckets": {}}
	main._fx_common_prefetched = true
	_until_failed([bad])
	await _frames(3)
	check(Main.FxAtlasStock._pending.is_empty(), "an atlas that failed in play is on the stock's list no more")
	main.free()
	for path: String in [bad, Main.HOST_SCRIPT]:
		check(ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE, "%s is off the loader once Main is gone" % path.get_file())


func _off(path: String) -> bool:
	return ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE


# A battle asks for a broken atlas again after each failure, and each time adds a request that nobody takes back in play. The
# launch may have asked for no atlas itself, so Main has to see a battle's own. A good file, which Main asks for first, is
# asked for as often.
func _asked_again() -> void:
	var stock := Main.FxAtlasStock
	for how: String in ["its exit", "quit_clean()"]:
		var main := await _bare_main()
		check(not main._fx_common_prefetched, "the launch asked for no atlas")
		var paths: Array[String] = []
		for times: int in [1, 2, 4]:
			var bad := "user://0_broken_asked_%d_%s.held" % [times, how.left(3)]
			var good := "user://60_asked_%d_%s.held" % [times, how.left(3)]
			paths.append_array([bad, good])
			main._read_campaign_script(good)
			for i in times:
				check(stock._ask_path(bad, stock.COMMON_BUCKET, true) == 1, "a broken atlas is asked for again (%d of %d)" % [i + 1, times])
				_until_failed([bad])
				await _frames(2)          # Main sees it on the list
				stock.fetch(bad)          # the battle tries to take it, and the stock forgets it
				ResourceLoader.load_threaded_request(good)
		var most := "user://0_asked_most_%s.held" % how.left(3)   # more than Main takes back in one go
		paths.append(most)
		main._read_campaign_script(most)
		for i in Main.TAKE_MOST + 5:
			ResourceLoader.load_threaded_request(most)
		check(stock._pending.is_empty() and not paths.any(_off), "every request is on the loader, and the stock lists none")
		if how == "its exit":
			main.free()
		else:
			main.quit_clean()
			while main.retired_prefetch_count() > 0:
				await process_frame
		var left := paths.filter(func(path: String) -> bool: return not _off(path))
		check(left.is_empty(), "%s takes back every request for a file, however often it was asked for %s" % [how, str(left)])
		if is_instance_valid(main):
			main.queue_free()   # before quit_clean() ends the check
			await _frames(2)


# In play a read may be shared: ship_view.gd adds a request of its own to a read of Main's. Main gives back one, not both. It
# is the same for a Main that left a tree which went on and was put back. A read that outlasted its limit then goes at its
# next exit, which has the whole limit again.
func _shared_reads() -> void:
	var main := await _bare_main()
	await _give_back_one(main)
	main.read_drain_limit_ms = 200
	var late := "user://500_given_up.held"
	main._read_campaign_script(late)
	root.remove_child(main)
	check(not _off(late), "Main gave up a read that outlasts its limit")
	root.add_child(main)
	await _give_back_one(main)
	_until_failed([late])   # or read
	root.remove_child(main)
	check(main.exit_wait > 0, "the second exit of a Main that was put back has a limit of its own (%d ms)" % main.exit_wait)
	check(_off(late), "and takes back the read that the first gave up")
	main.free()


func _give_back_one(main: TestMain) -> void:
	for path: String in ["user://0_shared.held", "user://60_shared.held", "user://0_broken_shared.held"]:
		for twice in 2:
			ResourceLoader.load_threaded_request(path)
		if path.contains("/0_"):
			_until_failed([path])   # or read
		main._retire_prefetch_path(path)
		while main.retired_prefetch_count() > 0:
			await process_frame
		check(not _off(path), "in play Main leaves the other request for %s alone" % path.get_file())
		ResourceLoader.load_threaded_get(path)
		check(_off(path), "in play Main gave back its own request for %s" % path.get_file())


# The real effects, in a game whose battle began before the launch asked for fx.gd. The quit comes before process_frame, as
# the window's close button does, so a warm-up that waits for an atlas wakes once more in the quit's own frame.
func _real_effects() -> void:
	var stock := Main.FxAtlasStock
	var effects: GDScript = load(Main.FX_SCRIPT)
	var main := await _bare_main()
	check(main._fx_script == null and ResourceLoader.has_cached(Main.FX_SCRIPT), "Main holds no fx.gd, and the battle's is cached")
	var battle := Node3D.new()
	var fx: Node = effects.new()
	fx.warmup_batch = 2          # in slices, as under the load cover
	battle.add_child(fx)
	main.add_child(battle)
	main.battle = battle
	var slow := "user://1500_atlas.held"
	stock._ask_path(slow, stock.COMMON_BUCKET, true)
	effects.LW_BOOK._pending.append(slow)
	var warm := []
	var step := func() -> void: warm.append(await fx._collect_atlases_sliced({slow: stock.COMMON_BUCKET}))
	step.call()
	await _frames(2)
	check(warm.is_empty() and stock.is_pending(slow), "the warm-up waits for a slow atlas")
	var from := [0, 0]
	battle.tree_exited.connect(func() -> void: from[1] = Time.get_ticks_msec())
	before_frame = func() -> void:
		from[0] = Time.get_ticks_msec()
		main.quit_clean()
	while not before_frame.is_null() or is_instance_valid(battle):
		await process_frame
	check(warm == [false], "the warm-up stops in the quit's frame %s" % str(warm))
	check(from[1] - from[0] < 1000 and not _off(slow), "the battle is gone while the atlas is still being read (%d ms)" % (from[1] - from[0]))
	check(stock._pending.is_empty() and effects.LW_BOOK._pending.is_empty(), "neither the stock nor the effects list an atlas any more")
	while main.retired_prefetch_count() > 0:
		await process_frame
	check(_off(slow), "the atlas is off the loader once the quit has waited")
	main.queue_free()   # before quit_clean() ends the check
	await _frames(2)


# Takes all but one of the slots that threaded reads run in, until the task left over from the nested read has begun.
func _leave_one_slot(limit_ms: int) -> Array[int]:
	var tasks: Array[int] = []
	var from := held.begun
	for i in Main.read_slots() - 1:
		tasks.append(WorkerThreadPool.add_task(func() -> void:
			var deadline := Time.get_ticks_msec() + limit_ms
			while held.begun < from + 2 and Time.get_ticks_msec() < deadline:
				OS.delay_msec(2)))
	return tasks


func _stray_reads() -> void:
	var main := await _bare_main()
	var before := held.begun
	var tasks := _leave_one_slot(5000)
	main._read_campaign_script(NEST)
	main.free()
	var begun := held.begun
	var ended := held.ended
	for task in tasks:
		WorkerThreadPool.wait_for_task_completion(task)
	await create_timer(0.3).timeout   # a stray that Main did not wait for begins by now
	check(begun == ended and held.begun == begun, "no left over read is still to come, or running, once Main is gone (%d begun, %d ended, %d later)" % [begun, ended, held.begun - begun])
	# If a new Godot reads it once, Main's _join_stray_reads has nothing left to do.
	check(held.begun - before == 2, "Godot read the preloaded file twice, in place and again from the queue (%d)" % (held.begun - before))


# Which end this process runs, in a second Godot. The first one gets "".
func _cold_end() -> String:
	var args := OS.get_cmdline_user_args()
	return args[1] if args.size() == 2 and args[0] == COLD_END else ""


# The second Godot. It prints what is on the loader before and after, and leaves the verdict to the first one, which reads
# all it printed.
func _run_cold_end(how: String) -> void:
	var tasks := _leave_one_slot(60_000)
	var main := await _to_title()
	main.reads_battle = true
	RenderingServer.frame_post_draw.emit()
	if how != "close":   # that one is the launch alone
		_press(main, "New run")
	while not "battle" in main.order:
		await process_frame
	main._start_load_clock_drive()   # a timing job's own read
	main._read_campaign_script(NEST)
	clips = main.clips
	print("COLD_END before: %s" % str(_unfinished()))
	var frames := [0]
	process_frame.connect(func() -> void: frames[0] += 1)
	root.tree_exiting.connect(func() -> void:
		print("COLD_END after: %s" % str(_unfinished()))
		if how == "close":
			check(frames[0] >= 10, "the close waits a frame at a time (%d)" % frames[0])
		for task in tasks:
			WorkerThreadPool.wait_for_task_completion(task))
	match how:
		"close":
			root.propagate_notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
		"quit":
			quit()   # no frame follows this one
		"close_freed", "quit_freed":
			if how == "close_freed":
				root.propagate_notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
			else:
				main.quit_clean()
			main.queue_free()
			await _frames(2)
			check(not is_instance_valid(main) and _unfinished().is_empty(), "Main is gone, no read is left and the tree still runs %s" % str(_unfinished()))
			quit()


# What is still on the loader, running or not collected: the scripts and the battle scene by file name, the clips by count.
# A nested read is on no status, so it is known by its own count.
func _unfinished() -> PackedStringArray:
	var out := PackedStringArray()
	if held.begun != held.ended:
		out.append("a held read")
	for path: String in _paths() + [LATE, NEST, Main.BATTLE_SCENE, Main.FX_SCRIPT, Main.LOAD_CLOCK_DRIVE_SCRIPT]:
		if ResourceLoader.load_threaded_get_status(path) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			out.append(path.get_file())
	var sounds := clips.filter(func(path: String) -> bool: return ResourceLoader.load_threaded_get_status(path) != ResourceLoader.THREAD_LOAD_INVALID_RESOURCE)
	if not sounds.is_empty():
		out.append("%d sound clips" % sounds.size())
	return out


# All four at once on a player's PC, two at a time on a small runner that has other checks to run.
const COLD_ENDS := {
	"close": "a window close behind the title",
	"quit": "a bare SceneTree.quit() after New run",
	"close_freed": "Main freed in the frame of a window close",
	"quit_freed": "Main freed in the frame of quit_clean()",
}
func _cold_ends() -> void:
	cold_left = COLD_ENDS.size()
	var running := [0]
	for how: String in COLD_ENDS:
		while running[0] >= clampi(int(OS.get_processor_count() / 2.0), 1, 4):
			await process_frame
		running[0] += 1
		_cold_child(how, running)


func _cold_child(how: String, running: Array) -> void:
	var exe := OS.get_executable_path()
	var args := ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--log-file", _cold_file(how, "log"),
		"--script", get_script().resource_path, "--", COLD_END, how]
	var from := Time.get_ticks_msec()
	var stuck := false
	DirAccess.remove_absolute(_cold_file(how, "pid"))   # never one from an earlier run
	var child := Thread.new()
	# The engine closes its log file before it ends the reads still running, so those errors are only in what it prints.
	child.start(func() -> Array:
		var out := []
		var code := OS.execute(exe, args, out, true)
		return [code, "".join(out)])
	while child.is_alive():
		await process_frame
		if not stuck and Time.get_ticks_msec() - from > COLD_LIMIT_MS:
			stuck = true   # its own guard counts frames, and an exit that is stuck has none
			var pid := FileAccess.get_file_as_string(_cold_file(how, "pid")).to_int()
			if pid > 0:   # on Linux 0 would end this check and its runner
				OS.kill(pid)
	var ended: Array = child.wait_to_finish()
	var lines := str(ended[1]).split("\n")
	var before := _said(lines, "COLD_END before: ")
	var after := _said(lines, "COLD_END after: ")
	var faults := Array(lines).filter(func(line: String) -> bool:
		return line.contains("SCRIPT ERROR") or line.contains("Parse Error") or line.begins_with("FAIL"))
	var failed := failures
	check(not stuck, "%s: the game ends (%.1f s)" % [COLD_ENDS[how], (Time.get_ticks_msec() - from) / 1000.0])
	check([Host.UI_G3, Main.BATTLE_SCENE, Main.LOAD_CLOCK_DRIVE_SCRIPT, NEST, "sound clips"].all(func(path: String) -> bool: return path.get_file() in before),
		"%s: the cold reads are still running (%s)" % [COLD_ENDS[how], before])
	check(after == "[]", "%s: no read is left on the loader (%s)" % [COLD_ENDS[how], after])
	check(faults.is_empty(), "%s: nothing it printed is a fault (%d) %s" % [COLD_ENDS[how], faults.size(), "" if faults.is_empty() else faults[0]])
	check(int(ended[0]) == 0, "%s: the game exits 0 (%d)" % [COLD_ENDS[how], ended[0]])
	if failures > failed:
		print("  the last it printed:\n    " + "\n    ".join(lines.slice(-15)))
	for file in ["log", "pid"]:
		DirAccess.remove_absolute(_cold_file(how, file))
	running[0] -= 1
	cold_left -= 1


func _cold_ends_done() -> void:
	while cold_left > 0:
		await process_frame
	for file in [NEST, BOOK, FX]:
		DirAccess.remove_absolute(file)


func _cold_file(how: String, kind: String) -> String:
	return ProjectSettings.globalize_path("user://cold_end_4614_%s.%s" % [how, kind])


func _said(lines: PackedStringArray, what: String) -> String:
	for line in lines:
		if line.begins_with(what):
			return line.trim_prefix(what).strip_edges()
	return "not said"


# The real quit ends the process, so it comes last.
func _real_quit(main: TestMain) -> void:
	last_main = main
	_hold(main)
	_press(main, "New run")
	await _frames(2)
	main.quit_clean()
	check(main._campaign_reading.is_empty() and main._campaign_kept.is_empty() and main.retired_prefetch_count() == 0 and _loader_clear(), "the quit takes the campaign reads off the loader")
	var menu: Node = main.title.menu
	main.title._rebuild()
	check(main.title.menu == menu, "a window resized by the quit builds no new menu")
	main.hold_campaign_read = false


# Printed as the tree goes, whatever ended it. A quit_clean() that got away from an earlier part would end the check with 0.
func _verdict() -> void:
	check(last_main != null, "the check ran to its last part")
	check(last_main != null and last_main.campaign == null, "a New run still waiting at the quit opens nothing")
	_took(last_part, "real_quit")
	_took(started, "the whole check")
	print("%s: campaign_host_prefetch_burn6_check (%d failures)" % ["PASS" if failures == 0 else "FAIL", failures])
	quit(1 if failures else 0)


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
	return main.find_children("*", "", true, false).filter(func(n: Node) -> bool: return n.get_script() == load(Host.STORY)).size()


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
