extends Node
# The game's root: title, settings, the campaign (G3, godot/campaign/) and the battles in between, as one game.
# README.md in this folder is the hand-off contract with the campaign: start_battle(run, cfg) returns the result.
#
# Command line (after --):
#   --battle [battle args]   go straight into a quick battle (scenes/battle/battle.gd takes the same args)
#   --bot-runs N             headless test: N full runs (campaign runs when the campaign is in, otherwise sector 1
#                            battles) with both sides on AI; prints one JSON line per run and a summary, and writes
#                            --report <file> (JSON). --fast K speeds the clock K times (default 40).

# issue 1518 (LOAD29 warm: a close 5 s after launch was seen only after 7.7 s, before the game's first frame): the
# battle scene and the campaign host are not preloaded with this script, since compiling them held the window unanswered
# at the start. A windowed launch starts their worker reads after the first draw.
const BATTLE_SCENE := "res://scenes/battle/battle.tscn"
const BATTLE_SCRIPT := "res://scenes/battle/battle.gd"
const HOST_SCRIPT := "res://main/campaign_host.gd"
const Sfx := preload("res://audio/sfx.gd")   # light: its sound prefetch at launch
const FactionIds := preload("res://rules/faction_ids.gd")   # R590: the ship manifest keeps the old stems
const Title := preload("res://main/title.gd")
const PauseMenu := preload("res://ui/pause_menu.gd")   # issue 4302 (B1): the one pause menu (title.gd reads it too)
const ModalFocus := preload("res://ui/theme/modal_focus.gd")
const OrdersKit := preload("res://ui/theme/orders_kit.gd")
const CAMPAIGN_SCRIPT := "res://campaign/campaign.gd"
const PlayerSettings := preload("res://main/player_settings.gd")
const LOOK := preload("res://render/look.gd")   # the Graphics choice's MSAA
const LoadClock := preload("res://main/load_clock.gd")   # issue 3010: click to first order, off unless VS_LOAD_CLOCK is set
const SETTINGS_PATH := PlayerSettings.PATH
const WORLD_BAKE := preload("res://world/world_bake.gd")   # issue 1434: bakes handed back, for the close frame log
const StaticCaches := preload("res://render/static_caches.gd")
const MESH_RETIRE := preload("res://render/mesh_retire.gd")
const FxAtlasStock := preload("res://fx/fx_atlas_stock.gd")   # issue 1542: title-screen common FX atlas prefetch
const PLAYTEST_NOTES_SCRIPT := "res://ui/playtest_notes.gd"   # issue 4121: lazy F9 playtest note box (not preloaded before title paint)
const LOAD_CLOCK_DRIVE_SCRIPT := "res://main/load_clock_drive.gd"   # the PC timing job only, never in the player's game
const SESSION_OPEN_PATH := "user://session_open.json"   # issue 4287: there while the game is open (see _open_session)

signal battle_done(result: Dictionary)

var args := {}
var settings := {"volume": 0.8, "sound": true, "reduce_flashing": false, "shake": 1.0, "speed": 1.0, "tips": true, "fullscreen": true, "quality": "max", "cinema": false, "ai": "standard", "follow": true, "music": true, "music_volume": 0.7, "effects_volume": 1.0, "tactical_volume": 1.0, "cine": "key", "brisk_camera": false, "kill_cam": false, "movement": "cinematic", "taa": false, "ui_scale": 1.0, "reduce_motion": false, "nebula_wake_on": PlayerSettings.NEBULA_WAKE_DEFAULT, "battle_deck_collapsed": PlayerSettings.BATTLE_DECK_COLLAPSED_DEFAULT, "render_scale": 1.0, "fps_cap": 0.0, "vsync": true, "battle_aa": "default", "world_bc7": false, "colorblind": false}
var title: CanvasLayer
var battle: Node
var campaign: Node
var bot_mode := false
var player_path: Node
var playtest_notes: CanvasLayer = null
var pause_menu: CanvasLayer = null   # issue 4302 (B1): the open pause menu, or null (open_pause_menu)


# every quit goes through here: free what statics hold first, then quit (see ShipView.clear_static).
# Issue 1435 (W3): the window close button and Alt-F4 come here too (auto accept is off, see _notification), and it runs
# once however many ask: no new showcase or load work starts, the scenes are freed, the fx jobs drain once
# (static_caches clear_all, fx.gd clear_static) and the statics are cleared before the process ends.
var quitting := false
var quit_route := ""   # what started the quit ("menu" or "window"), for logs and the quit route check
var _launch_battle_pending := false
var _fx_common_prefetched := false
var _asked := {}       # issue 4614: every path Main saw a request for, FxAtlasStock's too. At the end none may be left (_drop_reads)
var _leaving := false   # issue 4614: Main is going out of the tree, so this is its end (_take_back)


# issue 1434 (LOAD13 cold title_load_5s: the window hid 5.2 s after the close): the last frames before a close, each
# with what was loading, so a close that waited on one long frame names it. A few numbers a frame, kept for 8 frames.
var _frame_t := 0
var _frames: Array = []
# issue 1434 (LOAD17 cold title_load_5s: one 5.35 s frame, cause not split): the renderer's draw time since the last
# _process (frame_pre_draw to frame_post_draw), and the world bakes handed back meanwhile, kept with each frame
var _draw_pre := 0
var _draw_acc := 0


func _on_frame_pre_draw() -> void:
	_draw_pre = Time.get_ticks_usec()


func _on_frame_post_draw() -> void:
	if _draw_pre > 0:
		_draw_acc += Time.get_ticks_usec() - _draw_pre
	_draw_pre = 0


func _frame_parts() -> String:
	var parts := "draw %d ms" % (_draw_acc / 1000)
	_draw_acc = 0
	var back: String = WORLD_BAKE.take_handed_back()
	return parts + (", bake handed back " + back if back != "" else "")


# Issue 4325: the burnt hulls a first battle cuts and warms are read while the title or the campaign map is quiet, one at a
# time. Holding a file is enough: the battle's own request for it then finishes at once. A battle never waits for this.
const A4_PROPS := "res://assets/ships/a4_props.gd"
const SHIP_VIEW_SCRIPT := "res://render/ship_view.gd"
const TITLE_HULK_FACTIONS := ["sunward", "meridian", "hullbreakers"]   # the fleets of battle.gd start_default
const AHEAD_KEEP := 4        # files held at once, the one asked for longest ago dropped first
const AHEAD_GAP_MS := 400    # quiet before each read, so the page's own reads and its music come first
var ahead_headless := false  # a check drives this with plain files (the dummy renderer cannot load textures on a worker)
var _ahead_factions: Array = []
var _ahead_todo: Array[String] = []
var _ahead_wanted := {}      # the paths of the latest request, at most AHEAD_KEEP
var _ahead_loading := ""
var _ahead_kept := {}        # path -> the loaded file
var _ahead_from := 0         # no read before this time


# Issue 4332: never eagerly load ship_view.gd at cold title startup; only coordinate when cached.
static func _sv_if_cached():
	return load(SHIP_VIEW_SCRIPT) if ResourceLoader.has_cached(SHIP_VIEW_SCRIPT) else null


func _sync_ahead_to_ship_view() -> void:
	var sv = _sv_if_cached()
	if sv == null:
		return
	if _ahead_loading != "":
		sv.track_external_load(_ahead_loading)
	for p in _retired_prefetches:
		sv.track_external_load(p)


# The factions the next battle may draw wrecks of. Their files are looked up once the battle's scripts are in.
func hulks_ahead(factions: Array) -> void:
	_ahead_factions = factions
	_ahead_from = Time.get_ticks_msec() + AHEAD_GAP_MS


# The first AHEAD_KEEP files asked for. One already held counts as one of them and moves behind the files nobody asked for,
# so reading the others never drops it.
func load_ahead(paths: Array) -> void:
	_ahead_todo.clear()
	_ahead_wanted.clear()
	for path: String in paths:
		if _ahead_wanted.size() >= AHEAD_KEEP:
			return
		if _ahead_wanted.has(path) or not ResourceLoader.exists(path):
			continue
		if _ahead_kept.has(path):
			var held: Resource = _ahead_kept[path]
			_ahead_kept.erase(path)
			_ahead_kept[path] = held
		elif path != _ahead_loading:
			_ahead_todo.append(path)
		_ahead_wanted[path] = true


func _ahead_quiet() -> bool:
	if quitting or bot_mode or _launch_battle_pending or retire_pending() or is_instance_valid(battle) or is_instance_valid(_staging_showcase):
		return false
	if DisplayServer.get_name() == "headless" and not ahead_headless:
		return false
	for path in [BATTLE_SCENE, FX_SCRIPT, HOST_SCRIPT]:
		if ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return false
	if not _campaign_reading.is_empty():
		return false
	if not _showcase_prefetches.is_empty() or (_fx_common_prefetched and FxAtlasStock.pending_count() > 0):
		return false
	if _title_up():
		return showcase.get("showcase_ready") == true if is_instance_valid(showcase) else not _showcase_wanted()
	return is_instance_valid(campaign)


func _step_ahead() -> void:
	if _ahead_loading != "":
		var status := ResourceLoader.load_threaded_get_status(_ahead_loading)
		if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return
		var done_path := _ahead_loading
		var res := _collect_prefetch(done_path, status)
		if res != null and _ahead_wanted.has(done_path):   # a read asked for before the latest request is collected and let go
			if _ahead_kept.size() >= AHEAD_KEEP:
				_ahead_kept.erase(_ahead_kept.keys()[0])
			_ahead_kept[done_path] = res
		_ahead_loading = ""
		var sv_done = _sv_if_cached()
		if sv_done != null:
			sv_done.untrack_external_load(done_path)
		_ahead_from = Time.get_ticks_msec() + AHEAD_GAP_MS
		return
	if _ahead_todo.is_empty() and _ahead_factions.is_empty():
		return
	if int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1)) == 0:
		return
	if not _ahead_quiet():
		_ahead_from = Time.get_ticks_msec() + AHEAD_GAP_MS
		return
	if Time.get_ticks_msec() < _ahead_from:
		return
	if not _ahead_factions.is_empty():
		if not ResourceLoader.has_cached(A4_PROPS):
			return   # read with the battle's scripts, never compiled here in a menu frame
		var props: GDScript = load(A4_PROPS)
		var paths := []
		for faction in _ahead_factions:
			for code: String in props.HULKS.get(faction, []):
				paths.append(props._res(code))
		_ahead_factions = []
		load_ahead(paths)
		return
	var sv_pre = _sv_if_cached()
	if sv_pre != null and sv_pre.prefetch_in_flight_count() >= sv_pre.prefetch_cap():
		return
	var path: String = _ahead_todo.pop_front()
	if ResourceLoader.load_threaded_request(path, "", false) == OK:
		_ahead_loading = path
		if sv_pre != null:
			sv_pre.track_external_load(path)


func _drop_ahead() -> void:
	_ahead_factions = []
	_ahead_todo.clear()
	_ahead_wanted.clear()
	_ahead_kept.clear()
	_retire_prefetch_path(_ahead_loading)
	_ahead_loading = ""


func _trim_ahead_for_battle(keep_paths: Array = []) -> void:
	_ahead_factions = []; _ahead_todo.clear(); _ahead_wanted.clear()
	if keep_paths.is_empty(): _ahead_kept.clear(); return
	var keep := {}
	for p in keep_paths: keep[str(p)] = true
	for p in _ahead_kept.keys():
		if not keep.has(str(p)): _ahead_kept.erase(p)
func _on_battle_cover_dropped(_pipes: int, _drop_us: int) -> void: _trim_ahead_for_battle()


func _process(_dt: float) -> void:
	_reap_retired_prefetches()
	_step_campaign_read()
	_step_ahead()
	if not quitting and FxAtlasStock.pending_count() > 0:
		_asked.merge(FxAtlasStock._pending)   # the stock forgets one that failed, but leaves it on the loader
		if _fx_common_prefetched:
			FxAtlasStock.settle_ready(1000)
	var now := Time.get_ticks_usec()
	if _frame_t > 0:
		var parts := _frame_parts()
		var what := ""
		if battle != null and is_instance_valid(battle) and battle.get("warming") == true:
			what += "battle " + str(battle.get("load_phase"))
		elif showcase != null and is_instance_valid(showcase) and showcase.get("showcase_ready") == false:
			what += "backdrop " + str(showcase.get("load_phase"))
			var w = showcase.get("world")
			if w != null and is_instance_valid(w) and str(w.get("load_step")) != "":
				what += ", world " + str(w.get("load_step"))
		_frames.append("%d ms (%s; %s)" % [(now - _frame_t) / 1000, what if what != "" else "-", parts])
		if now - _frame_t >= 500000:
			print("[load] long frame ending at %d ms: %s" % [now / 1000, _frames.back()])
		if _frames.size() > 8:
			_frames.pop_front()
	_frame_t = now


func quit_clean(code := 0, route := "menu") -> void:
	if quitting:
		return
	quitting = true
	quit_route = route
	var tree := get_tree()   # still here if Main leaves it during the waits below
	if is_instance_valid(campaign) and campaign.C != null:
		campaign.C.flush_async_saves()
	var t0 := Time.get_ticks_msec()
	if route == "window":
		_hide_window()
	print("[main] quit (%s) at %d ms" % [route, t0])
	if _frame_t > 0:
		_frames.append("%d ms so far (this frame; %s)" % [(Time.get_ticks_usec() - _frame_t) / 1000, _frame_parts()])
	print("[main] frames before the close, oldest first: %s" % ", ".join(_frames))
	# issue 1518 (Artoo on PR 1445): what was loading when the close came, so a close timed "during a load" is proven
	var loading := PackedStringArray()
	if battle != null and is_instance_valid(battle) and battle.get("warming") == true:
		loading.append("battle %s" % str(battle.get("load_phase")))
	elif _launch_battle_pending:
		loading.append("battle launch prefetch")
	if showcase != null and is_instance_valid(showcase) and showcase.get("showcase_ready") == false:
		loading.append("backdrop %s" % str(showcase.get("load_phase")))
	elif is_instance_valid(_staging_showcase):
		loading.append("backdrop staging")
	if not _campaign_reading.is_empty():
		loading.append("campaign scripts")
	var svc := WORLD_BAKE._find_service(get_tree())
	# a world bake still to run belongs to a load; the deferred write ("#save") runs once loads are over, so it is not
	if svc != null:
		var bs: Dictionary = svc.busy_status()
		var active: String = str(bs.get("active", ""))
		if (active != "" and active != WORLD_BAKE.SAVE_JOB) or int(bs.get("queued", 0)) > 0:
			loading.append("world bake %s" % active.left(12))
	print("[main] loading at the close: %s" % (", ".join(loading) if not loading.is_empty() else "nothing"))
	WORLD_BAKE.begin_shutdown(get_tree())
	_cancel_showcase_staging()
	for n in [battle, showcase, stage_battle]:
		if n != null and is_instance_valid(n):
			if n.has_method("stop_build"):
				n.stop_build()   # issue 1518: a load under way stops at its next step and starts no more work
			if "quitting" in n:
				n.quitting = true   # issue 521: an awaiting command must not draw on the freed HUD
			# Issue 4614: its effects wake once more before it is freed. Switched off, as in _retire_battle, they stop there.
			# Else the warm-up would load each atlas it still waits for in that frame, since _drop_reads takes them all.
			n.process_mode = Node.PROCESS_MODE_DISABLED
			n.queue_free()
	if campaign != null and is_instance_valid(campaign):
		campaign.queue_free()
	if playtest_notes != null and is_instance_valid(playtest_notes):
		if playtest_notes.has_method("cancel_note"):
			playtest_notes.cancel_note()
		playtest_notes.queue_free()
		playtest_notes = null
	if is_instance_valid(_retired):
		_retired.queue_free()   # the close may beat the first title draw
		_retired = null
	if music != null and is_instance_valid(music) and music.has_method("release"):
		music.release()
	# Issue 4614: at its exit the engine cuts a running script read short by failing every script it still needs, which
	# prints script errors. So the reads end first, with the window hidden.
	_drop_reads()
	if not _retired_prefetches.is_empty():
		_hide_window()
		var from := Time.get_ticks_msec()
		while not _retired_prefetches.is_empty() and Time.get_ticks_msec() < _drain_until:
			await tree.process_frame
			_reap_retired_prefetches()
		print("[main] quit waited %d ms for reads" % (Time.get_ticks_msec() - from))
		_give_up_reads()
	# The title can start the panorama before the battle scene is read.
	Title.SKY_READ.clear_static()
	if ResourceLoader.has_cached(BATTLE_SCRIPT):
		load(BATTLE_SCRIPT).drop_sky_pending()
	# Issue 3107: a rules step a left battle handed off is joined before the engine exits (it may still be thinking)
	if ResourceLoader.has_cached(BATTLE_SCRIPT):
		var tq := Time.get_ticks_msec()
		var left: int = load(BATTLE_SCRIPT)._detached_thinks.size()
		if left > 0:
			load(BATTLE_SCRIPT).reap_thinks(true)
			print("[main] quit joined %d handed-off rules steps in %d ms" % [left, Time.get_ticks_msec() - tq])
	var t_queued := Time.get_ticks_msec()
	await tree.process_frame
	await tree.process_frame
	var t1 := Time.get_ticks_msec()
	# issue 1204: every script with a GPU-holding static is on one list (render/static_caches.gd)
	StaticCaches.trace = true
	StaticCaches.clear_all()
	# Issue 3107: a lambda still on a RenderingServer frame signal is freed after the GDScript language at exit (abort 134)
	var lambdas := 0
	for sig in ["frame_pre_draw", "frame_post_draw"]:
		for c: Dictionary in RenderingServer.get_signal_connection_list(sig):
			if (c["callable"] as Callable).is_custom():
				lambdas += 1
				disconnect_lambda(sig, c["callable"])
	print("[main] quit: frame signal lambdas %d" % lambdas)
	var t2 := Time.get_ticks_msec()
	print("[main] quit stages: scenes freed + 2 frames %d ms, statics and fx drain %d ms, engine exit from %d ms" % [t1 - t0, t2 - t1, t2])
	print("[main] quit split: stop and queue %d ms, dispose scenes %d ms, engine handoff wall ms %d" % [
		t_queued - t0, t1 - t_queued, int(Time.get_unix_time_from_system() * 1000.0)])
	tree.quit(code)


# Hide first, then prevent a last resize/minimize draw from submitting more pipelines.
func _hide_window() -> void:
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MINIMIZED)
		RenderingServer.render_loop_enabled = false


# Hands back every read Main has on the loader. One still running is left in _retired_prefetches until it ends.
func _drop_reads() -> void:
	if _drain_until == 0:
		_drain_until = Time.get_ticks_msec() + read_drain_limit_ms
	_drop_ahead()
	_drop_campaign_read()
	# The launch's own reads, whatever their flags say: a failed one is let go in play but stays on the loader. The last is a
	# timing job's.
	for path in [HOST_SCRIPT, BATTLE_SCENE, FX_SCRIPT, "res://world/world_planet.gd", LOAD_CLOCK_DRIVE_SCRIPT]:
		_retire_prefetch_path(path)
	_host_reading = false
	_scene_reading = false
	_fx_reading = false
	# The battle's sound clips. Sfx takes only the ones already read and forgets the rest, so its list is copied first.
	var clips: Array = Sfx._pending.keys()
	Sfx.drop_pending()
	for path: String in clips:
		_retire_prefetch_path(path)
	# The effects atlases. Their stock's own drain waits with no limit and leaves the failed ones, so they go the same way.
	_asked.merge(FxAtlasStock._pending)
	# The effects keep a list of the same paths, and a battle left with it would load each one here, in its exit. Main holds no
	# fx.gd when a battle began before the launch asked for it, so the cached one is used then.
	var fx: Variant = _fx_script if _fx_script is Script else (load(FX_SCRIPT) if ResourceLoader.has_cached(FX_SCRIPT) else null)
	if fx is Script and fx.can_instantiate():
		fx.LW_BOOK._pending.clear()
	FxAtlasStock._pending.clear()
	_fx_common_prefetched = false
	for path: String in _asked.keys():
		_retire_prefetch_path(path)
	_asked.clear()


# Issue 3107: the quit takes a stray lambda off RenderingServer while the GDScript language still exists
static func disconnect_lambda(sig: String, c: Callable) -> void:
	push_warning("[main] quit: a lambda was still on RenderingServer.%s; taken off" % sig)
	RenderingServer.disconnect(sig, c)


# Issue 1435 (W3): the system close (title bar X, Alt-F4) used to end the process straight from SceneTree, past
# quit_clean, so the statics were released after the rendering server (the crash class static_caches.gd describes).
func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		quit_clean(0, "window")


func _exit_tree() -> void:
	_leaving = true
	_title_wait += 1   # issue 4614: a wait for a screen ends here, as in _clear
	_quick_request += 1
	if is_instance_valid(title):
		title.free()   # its own waits look at the window, so none may go on outside the tree
	title = null
	if playtest_notes != null and is_instance_valid(playtest_notes):
		if playtest_notes.has_method("cancel_note"):
			playtest_notes.cancel_note()
		playtest_notes.queue_free()
		playtest_notes = null
	_cancel_showcase_staging()
	# Issue 4614: no read outlives Main. In the game Main leaves only at the end, by SceneTree.quit() with no frame to follow,
	# so this waits here. After quit_clean nothing is left, and it returns at once.
	_drop_reads()
	_drain_retired_prefetches_blocking(maxi(_drain_until - Time.get_ticks_msec(), 0))
	_give_up_reads()
	_join_stray_reads()
	_close_session()
	_leaving = false
	_drain_until = 0


# Issue 4287: a small file in user:// marks an open session, and a clean exit takes it away. One still there at the next
# start means the last session crashed or was ended from outside, or another copy of the game is open: the log says so
# and names that session's log, known by the line each session writes into its own. Only the player's own launch reads or
# writes the mark (player_launch): a headless run or a job run on the same profile would otherwise take away the mark of
# a real crash before the player's next start could report it.
var _session_open := false


func _open_session() -> void:
	if not player_launch():
		return
	if FileAccess.file_exists(SESSION_OPEN_PATH):
		var last := _read_session()
		# printerr reaches the log file at once, where a release build keeps print() lines in memory for a while
		var kept := _session_log(str(last.get("id")) if last.get("id") is String else "")
		printerr("[session] PREVIOUS SESSION DID NOT CLOSE CLEANLY: started %s, process %d. It crashed, was ended from outside, or is still open. %s" % [
			str(last.get("started")) if last.get("started") is String else "at an unknown time", _session_pid(last),
			"Its log: " + kept if kept != "" else "No log of it was found."])
	var id := Crypto.new().generate_random_bytes(8).hex_encode()   # not randi(), which would move the game's own dice
	printerr(_session_line(id))
	_session_open = _replace_settings(JSON.stringify({"id": id, "pid": OS.get_process_id(), "started": Time.get_datetime_string_from_system()}), SESSION_OPEN_PATH)
	if not _session_open:
		push_warning("main: could not write %s, so a crash in this session will not be reported" % SESSION_OPEN_PATH)


func _close_session() -> void:
	if not _session_open:
		return
	_session_open = false
	# a second copy of the game may have put its own mark there meanwhile
	if _session_pid(_read_session()) == OS.get_process_id():
		DirAccess.remove_absolute(ProjectSettings.globalize_path(SESSION_OPEN_PATH))


static func _read_session() -> Dictionary:
	var j := JSON.new()
	if FileAccess.file_exists(SESSION_OPEN_PATH) and j.parse(FileAccess.get_file_as_string(SESSION_OPEN_PATH)) == OK and j.data is Dictionary:
		return j.data
	return {}


static func _session_pid(session: Dictionary) -> int:
	var pid = session.get("pid")
	return int(pid) if pid is float or pid is int or (pid is String and pid.is_valid_int()) else 0


# The line that marks a log as one session's own.
static func _session_line(id: String) -> String:
	return "[session] this log belongs to session %s." % id


# The kept log that holds the session's own line, or "". Names and times cannot tell: another run may have been renamed in
# the same second, and a session can log elsewhere (--log-file) or not at all. Godot renames a log as the next run starts,
# to <name><date and time>.log. The line is one of the first a session writes, so the start of each log is enough.
static func _session_log(id: String) -> String:
	if id == "":
		return ""
	var path := str(ProjectSettings.get_setting_with_override("debug/file_logging/log_path"))
	var dir := path.get_base_dir()
	var ext := "." + path.get_extension()
	var stem := path.get_file().trim_suffix(ext)
	var stamp := RegEx.create_from_string("^(\\d{4}-\\d\\d-\\d\\dT\\d\\d\\.\\d\\d\\.\\d\\d)?$")   # none: the last run's log, not renamed yet
	var line := _session_line(id).to_utf8_buffer().hex_encode()   # compared as bytes: a cut through a letter would not decode
	var files := DirAccess.get_files_at(dir) if DirAccess.dir_exists_absolute(dir) else PackedStringArray()
	files.sort()
	files.reverse()   # the newest first: it is nearly always the one
	for file in files:
		if not file.begins_with(stem) or not file.ends_with(ext) or stamp.search(file.trim_prefix(stem).trim_suffix(ext)) == null:
			continue
		var f := FileAccess.open(dir.path_join(file), FileAccess.READ)
		if f != null and f.get_buffer(262144).hex_encode().contains(line):
			return ProjectSettings.globalize_path(dir.path_join(file))
	return ""


# bot runs: count every engine and script error per run (Godot 4.5+ Logger), since a script error never reaches the run's
# own result
class ErrCount extends Logger:
	var n := 0
	var first: Array = []
	var mutex := Mutex.new()

	func _log_error(function: String, file: String, line: int, code: String, rationale: String, editor_notify: bool, error_type: int, script_backtraces: Array) -> void:
		if error_type == Logger.ERROR_TYPE_WARNING:
			return
		mutex.lock()
		n += 1
		if first.size() < 5:
			first.append("%s (%s:%d) %s" % [rationale if rationale != "" else code, file.get_file(), line, function])
		mutex.unlock()

	func _log_message(message: String, error: bool) -> void:
		pass

	func take() -> Array:
		mutex.lock()
		var out := [n, first.duplicate()]
		n = 0
		first.clear()
		mutex.unlock()
		return out


var errlog: ErrCount
var music: Node              # godot/music/music_player.gd (the music helper's player), one for the whole game
var ui_sound: Node           # issue 1217: the front-end sound (godot/audio/sfx.gd with the ui_* cues only), OrdersKit.sound


func _ready() -> void:
	name = "Main"
	get_tree().set_auto_accept_quit(false)   # issue 1435: the window close runs quit_clean (see _notification)
	RenderingServer.frame_pre_draw.connect(_on_frame_pre_draw)   # issue 1434: the close's frame log splits the draw
	RenderingServer.frame_post_draw.connect(_on_frame_post_draw)
	_args()
	_open_session()
	if args.has("quit-after"):
		# a hard stop for test jobs, even on the first paint (real time, whatever the clock speed)
		var lim := float(args["quit-after"])
		get_tree().create_timer(lim, true, false, true).timeout.connect(func() -> void:
			print("[main] quit-after %d s reached, quitting" % int(lim))
			quit_clean(3))
	if _wait_for_first_draw():
		print("[main] ready at %d ms after the engine started" % Time.get_ticks_msec())   # issue 1518 (LOAD29): the launch's own share
		_launch_battle_pending = _starts_quick_battle()
		_launch_after_first_frame()
	else:
		_finish_launch()


func _wait_for_first_draw() -> bool:
	return DisplayServer.get_name() != "headless"


# Only a title the window can draw starts the battle read behind it.
func _title_can_draw() -> bool:
	return DisplayServer.window_can_draw()


func _starts_quick_battle() -> bool:
	return (not args.has("player-path") and not args.has("check-export") and not args.has("bot-runs")
			and (args.has("battle") or args.has("scenario") or args.has("shots") or args.has("bot") or args.has("seed")))


# CLOSE5 saw no process frames between ready and the delayed WM_CLOSE. Draw the window before changing its mode
# or starting resource reads. Give Windows another message turn before doing launch work, not inside the draw callback.
func _launch_after_first_frame() -> void:
	await RenderingServer.frame_post_draw
	if quitting or not is_inside_tree():
		return
	print("[main] first window frame at %d ms after the engine started" % Time.get_ticks_msec())
	await get_tree().process_frame
	if not quitting and is_inside_tree():
		_finish_launch(true)


func _finish_launch(prefetch := false) -> void:
	# Validate catalogs before any player tries to consume them.
	if args.has("check-export"):
		_check_export.call_deferred()
		return
	if args.has("player-path"):
		var recorder = load("res://main/player_path.gd")
		var profile_error: String = recorder.prepare_profile()
		if profile_error != "":
			printerr("[player-path] FAIL ", profile_error)
			get_tree().quit(1)
			return
		player_path = recorder.new()
		add_child(player_path)
	if DisplayServer.get_name() != "headless":
		DisplayServer.window_set_title(load("res://ui/battle/brand.gd").TITLE)  # brand.gd: the one place to rename the game
	bot_mode = player_path == null and args.has("bot-runs")
	# a fresh profile starts on Standard enemy AI (onboarding fix 1, campaign3d.js:3); bot runs ignore the player's
	# settings file and play Veteran, as sim3d does, unless --ai says otherwise
	if bot_mode:
		settings["ai"] = str(args.get("ai", "veteran"))
	else:
		_load_settings()
	_apply_settings()
	if ResourceLoader.exists("res://music/music_player.gd") and not args.has("bot-runs"):
		music = load("res://music/music_player.gd").new()
		music.name = "Music"
		add_child(music)
		music.set_volume(float(settings.get("music_volume", 0.7)))
		music.set_master(float(settings.get("volume", 0.8)))   # issue 3118: the master Volume scales the music too
		music.set_on(bool(settings.get("music", true)))
	if not args.has("bot-runs"):
		_mount_ui_sound()
	var title_launch := prefetch and player_path == null and not bot_mode and not _starts_quick_battle()
	if prefetch:
		# Let the display change run through a frame before the workers compete for the loader.
		await get_tree().process_frame
		if quitting or not is_inside_tree():
			return
		if title_launch:
			_prefetch_host()
		else:
			if player_path != null:
				_mount_playtest_notes()   # issue 4587: before the battle read, as on the title below
			_prefetch_launch()
	if player_path != null:
		player_path.start.call_deferred(self)
		_mount_playtest_notes.call_deferred()
	elif bot_mode:
		_bot_runs.call_deferred()
	elif _starts_quick_battle():
		# straight into a battle (test jobs, screenshot jobs): the battle reads the same arguments
		if prefetch:
			var ready := await battle_parts_ready()
			_launch_battle_pending = false
			if not ready:
				_battle_load_failed()
				return
		quick_battle()
		_mount_playtest_notes.call_deferred()
	else:
		await show_title(title_launch)
		if title_launch and _title_can_draw():
			# First paint owns the loader. Do not compete with hundreds of audio
			# requests and the battle script graph for the title's host and fonts.
			await RenderingServer.frame_post_draw
			if not is_inside_tree():
				return
			await get_tree().process_frame
			if quitting or not is_inside_tree():
				return
			# Issue 4587: Godot compiles scripts behind one lock, so a load() here after _prefetch_battle waits for the
			# whole battle script graph (3.2 to 3.6 s frozen). Mount the note box first, and never by call_deferred.
			_mount_playtest_notes()
			if not is_instance_valid(title):
				return
			# Issue 4614: Continue is the likeliest click, and the battle needs most of these scripts too, so they go first.
			_prefetch_campaign()
			_prefetch_battle()
		else:
			_mount_playtest_notes.call_deferred()   # may still be inside _ready, when the root takes no new child
		if OS.get_environment("VS_LOAD_CLOCK_DRIVE") != "":
			_start_load_clock_drive()


# issue 3010: the PC timing job presses the title's own buttons (main/load_clock_drive.gd). Issue 4587: its scripts take
# seconds to compile, so a worker reads them and the job never logs a frozen title that the player does not have.
func _start_load_clock_drive() -> void:
	if ResourceLoader.load_threaded_request(LOAD_CLOCK_DRIVE_SCRIPT) != OK:
		printerr("[loadclock] FAIL could not read ", LOAD_CLOCK_DRIVE_SCRIPT)
		quit_clean(1)
		return
	while ResourceLoader.load_threaded_get_status(LOAD_CLOCK_DRIVE_SCRIPT) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
		await get_tree().process_frame
		if quitting or not is_inside_tree():
			return
	var script := ResourceLoader.load_threaded_get(LOAD_CLOCK_DRIVE_SCRIPT) as Script
	if script == null or not script.can_instantiate():
		printerr("[loadclock] FAIL could not load ", LOAD_CLOCK_DRIVE_SCRIPT)
		quit_clean(1)
		return
	var drive: Node = script.new()
	drive.name = "LoadClockDrive"
	add_child(drive)
	drive.start.call_deferred(self)


func _mount_playtest_notes() -> void:
	if quitting or bot_mode or args.has("check-export") or not is_inside_tree() or is_queued_for_deletion() or is_instance_valid(playtest_notes):
		return
	if not ResourceLoader.exists(PLAYTEST_NOTES_SCRIPT):
		return
	var script := load(PLAYTEST_NOTES_SCRIPT) as Script
	if script == null or not script.can_instantiate():
		return
	playtest_notes = script.new() as CanvasLayer
	if playtest_notes == null:
		return
	playtest_notes.name = "PlaytestNotes"
	if "main" in playtest_notes:
		playtest_notes.set("main", self)
	# Mount as the last child of SceneTree.root (after Main) so reverse-DFS _input delivers
	# F9 and modal keys to PlaytestNotes BEFORE Battle, Title, Campaign or KeyBindingsDrawer.
	var tree := get_tree()
	var host: Node = tree.root if tree != null and tree.root != null else self
	host.add_child(playtest_notes)
	if host.get_child_count() > 1:
		host.move_child(playtest_notes, host.get_child_count() - 1)
	OrdersKit.watch_sound(playtest_notes)


func _prefetch_launch() -> void:
	_prefetch_host()
	_prefetch_battle()


func _prefetch_host() -> void:
	if not ResourceLoader.has_cached(HOST_SCRIPT) and ResourceLoader.load_threaded_request(HOST_SCRIPT) == OK:
		_host_reading = true


func _prefetch_battle() -> void:
	Sfx.prefetch()
	if ResourceLoader.load_threaded_request(BATTLE_SCENE) == OK:
		_scene_reading = true   # battle_parts_ready starts the sky read once the scene is read
	if ResourceLoader.load_threaded_request(FX_SCRIPT) == OK:
		_fx_reading = true
	# Issue 1542: prefetch common-bucket FX atlases in background behind the Title screen.
	if FxAtlasStock.prefetch_common_fx() > 0 or FxAtlasStock.pending_count() > 0:
		_fx_common_prefetched = true


# Issue 4614: Continue, New run and Career read their scripts inside the click, 1.2 to 1.9 s with the window frozen. Workers
# read them behind the title, and a click that beats them waits a frame at a time (_campaign_scripts_ready).
const CAREER_READ_AHEAD := ["res://story/story.gd", "res://ui/career/career_screen.gd"]   # what the title's Career opens
var campaign_ahead_headless := false   # a check drives this (the dummy renderer is not safe to load on a worker)
var hold_campaign_read := false        # campaign_host_prefetch_burn6_check only: the reads count as still running
var _campaign_reading: Array[String] = []
var _campaign_kept := {}               # path -> the script, held so the next load() finds it cached


# A bot run opens its campaign in one step, and the recorder looks for the campaign one second after its click. A picture job
# such as front_end_shots.gd (C37) calls new_run itself and takes its picture 0.3 s later.
func _campaign_threaded() -> bool:
	return not bot_mode and player_path == null and not _driven_by_script() and (campaign_ahead_headless or DisplayServer.get_name() != "headless")


# The player's game runs in Godot's own SceneTree. One with a script is a job that drives the game (godot --script).
func _driven_by_script(loop := Engine.get_main_loop()) -> bool:
	return loop.get_script() != null


func _prefetch_campaign() -> void:
	if _host_reading or _host_unavailable or not _campaign_threaded():
		return
	_ask_campaign_reads(CAREER_READ_AHEAD + load(HOST_SCRIPT).READ_AHEAD)


# The only way to the loader for these scripts. A click can beat the launch to it, in the frame of the first title draw, so
# the note box is mounted here: its own load() would wait for every script a worker is compiling (issue 4587).
func _ask_campaign_reads(paths: Array) -> void:
	if quitting or not is_inside_tree():
		return
	_mount_playtest_notes()
	for path: String in paths:
		_read_campaign_script(path)


func _read_campaign_script(path: String) -> void:
	if _campaign_kept.has(path) or path in _campaign_reading or not ResourceLoader.exists(path):
		return
	if ResourceLoader.has_cached(path):
		_campaign_kept[path] = load(path)
	elif ResourceLoader.load_threaded_request(path) == OK:
		_campaign_reading.append(path)


# Takes a finished read off the loader, one a frame. A failed one goes too, so the next click asks for it again.
func _step_campaign_read() -> void:
	for path in _campaign_reading:
		var status := ResourceLoader.THREAD_LOAD_IN_PROGRESS if hold_campaign_read else ResourceLoader.load_threaded_get_status(path)
		if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			continue
		_campaign_reading.erase(path)
		var script := _collect_prefetch(path, status) as Script
		if script != null and script.can_instantiate():
			_campaign_kept[path] = script
		return


func _drop_campaign_read() -> void:
	for path in _campaign_reading:
		_retire_prefetch_path(path)
	_campaign_reading.clear()
	_campaign_kept.clear()


# True once every script is held. It never waits when they already are, or where nothing is read on a worker. A pick that
# is no longer wanted ends the wait too, so the caller asks _title_pick_live before it acts on either answer.
const CAMPAIGN_WAIT_SAID_MS := 250   # a click still waiting after this says so
func _campaign_scripts_ready(paths: Array, pick: int) -> bool:
	if not _campaign_threaded():
		return true
	_ask_campaign_reads(paths)
	var from := Time.get_ticks_msec()
	var said := false
	while _title_pick_live(pick):
		# An open F9 note pauses the tree. No screen changes under it, even when the last read ended before it opened.
		if get_tree().paused:
			from = Time.get_ticks_msec()   # nothing is collected while it is paused, so that time does not count
		elif not paths.any(func(path: String) -> bool: return path in _campaign_reading):
			return paths.all(func(path: String) -> bool: return _campaign_kept.has(path) or not ResourceLoader.exists(path))
		var waited := Time.get_ticks_msec() - from
		if waited >= prefetch_limit_ms:
			return false   # a stalled worker is left alone, never joined
		if waited >= CAMPAIGN_WAIT_SAID_MS and not said and is_instance_valid(title):
			said = true
			title.toast("Still loading")
		await get_tree().process_frame
	return false


# --check-export (run on the exported build): no test trees in the package, and the real parts of the game are in it
# (not the fallbacks), and every ship file the game loads (main/export_ship_check.gd, issue 1438). Prints [export-check] OK
# or FAIL with the reasons; exit code 0 or 1.
func _check_export() -> void:
	var bad: Array = []
	for d in ["res://rules/test", "res://campaign/test", "res://fx/test", "res://music/test", "res://story/test", "res://portraits/test", "res://audio/build"]:
		if DirAccess.dir_exists_absolute(d):
			bad.append("test folder shipped: " + d)
	for f in ["res://campaign/campaign.gd", "res://ui/campaign/campaign_ui.gd", "res://fx/fx.gd", "res://world/world.gd", "res://story/story.gd",
			"res://music/music_player.gd", "res://rules/battle_api.gd", "res://scenes/battle/battle.tscn"]:
		if not ResourceLoader.exists(f):
			bad.append("missing: " + f)
	for f in ["res://rules/data/tables.json"]:
		if not FileAccess.file_exists(f):
			bad.append("missing: " + f)
	if not DirAccess.dir_exists_absolute("res://gen"):
		bad.append("missing: res://gen (the built assets)")
	else:
		# issue 1438: every manifest row loads with its maps, the wing selector's models load, no source ship GLB shipped
		var ships: Dictionary = load("res://main/export_ship_check.gd").check()
		bad.append_array(ships["fails"])
		for line in ships["notes"]:
			print("[export-check] ", line)
	bad.append_array(check_runtime_assets())
	print("[export-check] %s %s" % ["OK" if bad.is_empty() else "FAIL", JSON.stringify(bad)])
	quit_clean(0 if bad.is_empty() else 1)


static func _catalog(path: String, bad: Array) -> Dictionary:
	var j := JSON.new()
	if FileAccess.file_exists(path) and j.parse(FileAccess.get_file_as_string(path)) == OK and j.data is Dictionary and not j.data.is_empty():
		return j.data
	bad.append("missing or invalid catalog: " + path)
	return {}


static func _require_asset(path: String, kind: String, bad: Array) -> void:
	var asset := ResourceLoader.load(path) if ResourceLoader.exists(path) else null
	if asset == null or not asset.is_class(kind):
		bad.append("missing or invalid %s: %s" % [kind, path])


static func _check_weapons(dir: String, bad: Array) -> void:
	# Read the bake lists, since enumerating the package alone misses a whole dropped kind.
	var retired: Dictionary = load("res://fx/layers/book.gd").RETIRED_KINDS
	var kinds := {"impact": true, "muzzle": true}
	for suffix in ["", "_lw_impact", "_lw_muzzle", "_lw_shield", "_lw_trail"]:
		var book := _catalog(dir.path_join("bake_manifest" + suffix + ".json"), bad)
		for key in book:
			if key.begins_with("lw_") and not retired.has(key):
				kinds[key] = true
	for kind in DirAccess.get_directories_at(dir):
		if kind.begins_with("lw_") and not retired.has(kind):
			kinds[kind] = true
	for kind in kinds:
		for channel in ["color", "flow", "thickness"]:
			_require_asset(dir.path_join("%s/%s_%s.png" % [kind, kind, channel]), "Texture2D", bad)


static func _check_track_refs(refs: Variant, tracks: Dictionary, bad: Array) -> void:
	if refs is Dictionary and not refs.is_empty():
		for key in refs:
			if key != "bed_db":
				_check_track_refs(refs[key], tracks, bad)
	elif refs is Array and not refs.is_empty():
		for id in refs:
			_check_track_refs(id, tracks, bad)
	elif not refs is String or not tracks.has(refs):
		bad.append("invalid music track reference: " + str(refs))


static func _check_audio(dir: String, bad: Array) -> void:
	for name in ["music", "stem_pairs"]:
		var path := dir.path_join("music/" + name + ".json")
		var catalog := _catalog(path, bad)
		if not catalog.get("tracks") is Dictionary or catalog["tracks"].is_empty():
			bad.append("missing tracks: " + path)
			continue
		var tracks: Dictionary = catalog["tracks"]
		for id in tracks:
			var row = tracks[id]
			if not row is Dictionary or not row.get("file") is String or row["file"].is_empty():
				bad.append("invalid track: " + id)
				continue
			_require_asset(dir.path_join("music/tracks/" + row["file"]), "AudioStream", bad)
		for key in (["title", "map", "battle", "stings", "factions"] if name == "music" else ["pairs", "map_loops", "title_loop", "yard_loop"]):
			_check_track_refs(catalog.get(key), tracks, bad)
	var clips := _catalog(dir.path_join("audio/clips/index.json"), bad)
	for id in clips:
		if not clips[id] is Array or clips[id].is_empty():
			bad.append("invalid clip set: " + id)
			continue
		for file in clips[id]:
			if not file is String or file.is_empty():
				bad.append("invalid clip in " + id)
				continue
			_require_asset(dir.path_join("audio/clips/" + file), "AudioStream", bad)
	var cues := _catalog(dir.path_join("audio/cues.json"), bad)
	for id in cues:
		var cue = cues[id]
		if not cue is Dictionary or not cue.get("variants", {}) is Dictionary:
			bad.append("invalid cue: " + id)
			continue
		for mix in [cue] + cue.get("variants", {}).values():
			if not mix is Dictionary or not mix.get("layers") is Array or mix["layers"].is_empty():
				bad.append("missing layers: " + id)
				continue
			for layer in mix["layers"]:
				if not layer is Dictionary or not layer.get("s") is String or not clips.has(layer["s"]):
					bad.append("unknown clip set in cue: " + id)


# Issue 4287: the battle HUD's drawn icons and frames. A package cannot be asked what it lost, so they are named here;
# export_identity_4287_check.gd fails when a file in either folder is missing from its list.
const HUD_ICONS := ["arc_aft", "arc_fore", "arc_port", "arc_stbd", "arc_turret", "brace", "close", "deck_collapse", "deck_expand",
	"hull_mark", "pin", "shield_mark", "stat_armor", "stat_evasion", "surge", "turn_left", "turn_right", "undo", "warn"]
const H5_FRAMES := ["badge_los", "breach_hatch", "btn_ember", "btn_ember_hover", "btn_ember_pressed", "btn_raised", "btn_raised_active",
	"btn_raised_disabled", "btn_raised_hover", "btn_raised_pressed", "card_frame", "chip_stat", "deck_frame", "fleet_slot",
	"fleet_slot_active", "odds_seg_ember", "odds_seg_empty", "odds_seg_lit", "pip_move_crippled", "pip_move_empty", "pip_move_lit",
	"reticle_called", "section_plate", "section_tile", "shield_bar_fill", "shield_bar_track", "target_brackets",
	"target_brackets_fire", "well_recessed"]


static func _require_picture(tex: Texture2D, what: String, bad: Array) -> void:
	if tex == null or tex.get_width() < 2 or tex.get_height() < 2:
		bad.append("missing or empty picture: " + what)


# Through the game's own loaders, so this holds however the files are packed (imported, or kept as they are).
static func _check_hud(icons: Array, frames: Array, ships: Array, bad: Array) -> void:
	var h5 = load("res://ui/theme/h5_theme.gd")
	var glyphs = load("res://ui/battle/icons/keel_icons.gd")
	if h5 == null or glyphs == null:
		bad.append("missing battle HUD theme or icon script")
		return
	for name in icons:
		_require_picture(h5.icon_tex(name), h5.ICON_DIR + name, bad)
	for name in frames:
		_require_picture(h5.theme_tex(name), h5.THEME_DIR + name, bad)
	for code in ships:
		_require_picture(glyphs.silhouette(code), glyphs.DIR + "ships/" + code, bad)
		_require_asset(glyphs.DIR + "ships_top/" + code + ".png", "Texture2D", bad)
	h5.clear_static()
	glyphs.clear_static()


# Every face the game can show, as portraits.gd lists them. A list that came out short is caught too.
static func _check_portraits(bad: Array) -> void:
	var portraits = load("res://portraits/portraits.gd")
	if portraits == null:
		bad.append("missing portraits script")
		return
	for path in [portraits.INDEX, portraits.CREST_INDEX, portraits.SCAR_INDEX]:
		_catalog(path, bad)
	for fac in ["sunward", "hullbreakers", "glasswrights", "eclipse", "chorus", "meridian"]:
		var hunters: Array = portraits.hunter_ids(fac)
		if hunters.is_empty() or portraits.captain_pool(fac).size() <= hunters.size():
			bad.append("no admiral or no Hunter portraits listed for " + fac)
	for file in portraits.shown_files():
		_require_picture(portraits._tex(file), file, bad)
	portraits.clear_static()


static func font_files() -> Array:
	return OrdersKit.FONT_FACES.values() + ["res://ui/theme/fonts/Barlow-Medium.ttf"]   # Barlow's second weight has no Credits row


static func check_runtime_assets() -> Array:
	var bad := []
	_check_weapons("res://fx/atlases/weapons", bad)
	_check_hud(HUD_ICONS, H5_FRAMES, _catalog("res://assets/ships/manifest.json", bad).get("ships", {}).keys(), bad)
	_check_portraits(bad)
	for path in font_files():
		_require_asset(path, "Font", bad)
	var podium = load("res://ui/campaign/flagship_podium.gd")
	var world = load("res://world/world_living.gd")
	if podium == null or world == null:
		bad.append("missing shipyard or world script")
		return bad
	var map_props = load("res://ui/campaign/map3d_props.gd")
	if map_props == null:
		bad.append("missing campaign map props script")
	else:
		for path in [map_props.JUMPGATE, map_props.EVENT_BEACON]:
			_require_asset(path, "PackedScene", bad)
	for path in podium.BAY_KIT_PATHS.values():
		_require_asset(path, "PackedScene", bad)
	for path in [world.NEBULA_BILLOW_A_PATH, world.NEBULA_BILLOW_B_PATH, world.NEBULA_BILLOW_C_PATH,
			world.ION_FILAMENT_FLOW_PATH, world.ION_ARC_PATH]:
		_require_asset(path, "Texture2D", bad)
	const NOISE := "res://world/nebula_noise.res"
	var noise := ResourceLoader.load(NOISE) if ResourceLoader.exists(NOISE) else null
	if noise == null or noise.get_script() != preload("res://world/nebula_noise_data.gd") or noise.slices.is_empty() or noise.slices.size() != noise.side:
		bad.append("missing or invalid noise volume: " + NOISE)
	_check_audio("res://", bad)
	return bad


func _args() -> void:
	var a := OS.get_cmdline_user_args()
	var i := 0
	while i < a.size():
		var k := a[i]
		if k.begins_with("--"):
			k = k.substr(2)
			if i + 1 < a.size() and not a[i + 1].begins_with("--"):
				args[k] = a[i + 1]
				i += 1
			else:
				args[k] = true
		i += 1


# ---------------------------------------------------------------- settings

func _load_settings() -> void:
	# Issue 2161 follow-up: a damaged settings file falls back to the last good copy instead of the defaults
	# read_saved returns only known, validated fields. Absent fields retain their defaults.
	var saved := PlayerSettings.read_saved()
	for k in saved:
		settings[k] = saved[k]
	# Issue 1780: Battle AA replaced the Temporal AA toggle; an old file's TAA choice carries over.
	if not saved.has("battle_aa") or not str(settings.get("battle_aa", "")) in ["default", "taa", "fsr2_native", "fsr2_quality"]:
		settings["battle_aa"] = "taa" if bool(settings.get("taa", false)) else "default"
	settings["taa"] = str(settings["battle_aa"]) == "taa"
	# A preference saved by a BC7-capable build must not carry over as On in an unsupported one.
	if settings.get("world_bc7", false) == true and not world_bc7_available():
		settings["world_bc7"] = false


static func _read_settings_file(path: String) -> Variant:
	return PlayerSettings.read_file(path)


var last_settings_ok := true   # did the newest save_settings reach the disk
const SETTINGS_FAIL_TOAST := "This computer could not save your settings (is the disk full?). They apply until you quit."


func save_settings() -> void:
	last_settings_ok = _write_settings(JSON.stringify(settings, "  "), SETTINGS_PATH)
	if not last_settings_ok:
		push_warning("main: could not save the settings")
		_settings_toast(SETTINGS_FAIL_TOAST)
	_apply_settings()


# Written whole to a temp file, checked, then renamed over the old one, so a crash or a full disk mid-write never leaves
# half a file and the old settings stay until the new ones are on disk. The last good file is kept as .bak.
# Returns false when the new settings did not reach the disk (issue 2161 follow-up: a failed write used to be silent,
# so the next start quietly loaded the old options, Reduce flashing among them).
static func _write_settings(text: String, path: String) -> bool:
	var previous := FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""
	if previous == text:
		return true
	if _read_settings_file(path) is Dictionary and not _replace_settings(previous, path + ".bak"):
		return false
	return _replace_settings(text, path)


static func _replace_settings(text: String, path: String) -> bool:
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.flush()
	var ok := f.get_error() == OK and f.get_length() == text.to_utf8_buffer().size()
	f.close()
	if not ok:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return false
	if DirAccess.rename_absolute(ProjectSettings.globalize_path(tmp), ProjectSettings.globalize_path(path)) != OK:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp))
		return false
	return true


func _settings_toast(msg: String) -> void:
	if is_instance_valid(title) and title.has_method("toast"):
		title.toast(msg)
	elif is_instance_valid(battle) and "hud" in battle and is_instance_valid(battle.hud) and battle.hud.has_method("toast"):
		battle.hud.toast(msg)


func _capture_window(spec: String) -> void:
	var wh := spec.split("x")
	if wh.size() != 2:
		return
	var want := Vector2i(int(wh[0]), int(wh[1]))
	for i in 3:  # the start-up maximise can land a frame or two later; apply it until it holds
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(want)
		await get_tree().process_frame
	print("[main] capture window ", DisplayServer.window_get_size(), " viewport ", get_viewport().get_visible_rect().size)


func world_bc7_available() -> bool:
	return WORLD_BAKE.bc7_available()


func _apply_settings() -> void:
	WORLD_BAKE.bc7_enabled = settings.get("world_bc7", false) == true and world_bc7_available()
	# issue 3067: "Always show height lines" (off: the drop-line under a raised hull shows only on hover, select or planning)
	load("res://render/line_style.gd").always_drop = settings.get("height_lines_always", false) == true
	# issue 1454 CB-1: colorblind mode gives the board's red and orange ring roles their own line shapes and safe colours
	var colorblind: bool = settings.get("colorblind", false) == true
	for b in [battle, showcase]:
		if b != null and is_instance_valid(b) and "board" in b and b.board != null and is_instance_valid(b.board):
			b.board.set_colorblind(colorblind)
	# Board defaults to false. Avoid reading its whole script graph on a
	# normal title launch, but always update an existing board or an opt-in.
	if colorblind or ResourceLoader.has_cached("res://render/board.gd"):
		load("res://render/board.gd").colorblind = colorblind
	# the player's UI scale (R2, ui_spec.md 4.4): the Settings entry writes settings["ui_scale"], a missing key reads as 1.0
	load("res://ui/ui_scale.gd").set_player(settings.get("ui_scale", 1.0))
	# screenshot and capture jobs keep the window the command line asked for (--resolution), so every frame is one size
	var capture: bool = args.has("shots") or args.has("breach-shots") or args.has("move-frames") or args.has("title-shot") or args.has("career-shot")
	var player_path_window := args.has("player-path") and DisplayServer.get_name() != "headless"
	if player_path_window:
		# Only the recording window's size differs from the fresh profile's settings.
		_capture_window.call_deferred("1920x1080")
	elif capture and args.has("window") and DisplayServer.get_name() != "headless":
		# --window WxH: an exact window for capture jobs (the project starts maximised, and Godot's --windowed does not undo that)
		_capture_window.call_deferred(str(args["window"]))
	if not bot_mode and not capture and not player_path_window and _has_window():
		_apply_window_mode(bool(settings["fullscreen"]))
	if player_launch():
		_apply_display()
	if battle != null and is_instance_valid(battle):
		_settings_to_battle(battle)
	if is_instance_valid(showcase):
		_apply_comfort(showcase)
	if music != null:
		music.set_volume(float(settings.get("music_volume", 0.7)))
		music.set_master(float(settings.get("volume", 0.8)))   # issue 3118: the master Volume scales the music too
		music.set_on(bool(settings.get("music", true)))
	_settings_to_ui_sound()


# Issue 4282: every saved option runs _apply_settings, and with Full screen off each one maximised a window the player had
# sized by hand. The window takes the Full screen choice at launch and when that choice changes, and is left alone after.
var _window_choice: Variant = null   # the Full screen choice the window last took; null until launch


func _apply_window_mode(fullscreen: bool) -> void:
	if _window_choice == fullscreen:
		return
	_window_choice = fullscreen
	var want := DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_MAXIMIZED
	if DisplayServer.window_get_mode() != want:
		_set_window_mode(want)


func _has_window() -> bool:
	return DisplayServer.get_name() != "headless"


func _set_window_mode(mode: DisplayServer.WindowMode) -> void:
	DisplayServer.window_set_mode(mode)


# Issue 1437 (item 8): Render scale, Frame cap and V-Sync, in Display. The defaults are today's game (full scale, no cap,
# V-Sync on as project.godot sets it); any new default is Ryan's pick after a rendered comparison. Bot, capture and
# player-path runs never read them, so timing jobs stay uncapped and recordings stay on the player defaults.
func _apply_display() -> void:
	var rs := clampf(float(settings.get("render_scale", 1.0)), 0.5, 1.0)
	# the battle draws in the game's own viewport; the sector map draws in its own full-screen one (map3d.gd), which
	# reads the same value when it is built. Small portraits and podiums stay at full scale.
	Engine.set_meta("render_scale", rs)
	# Battle owns the root viewport's temporal AA and native/quality scale until it leaves.
	var root := get_viewport()
	if not is_instance_valid(battle) or root.scaling_3d_mode != Viewport.SCALING_3D_MODE_FSR2:
		apply_render_scale(root, rs)
	for vp in get_tree().get_nodes_in_group("player_3d_viewport"):
		apply_render_scale(vp, rs)
	Engine.max_fps = maxi(0, int(settings.get("fps_cap", 0)))
	var vs := DisplayServer.VSYNC_ENABLED if bool(settings.get("vsync", true)) else DisplayServer.VSYNC_DISABLED
	if DisplayServer.window_get_vsync_mode() != vs:
		DisplayServer.window_set_vsync_mode(vs)


# issue 1559 item 23: a volume slider being dragged sets only the volumes, every step; the file is written (and the rest of
# _apply_settings run: window mode, UI scale) once, when the drag ends
func apply_volumes() -> void:
	if music != null:
		music.set_volume(float(settings.get("music_volume", 0.7)))
		music.set_master(float(settings.get("volume", 0.8)))   # issue 3118: the master Volume scales the music too
	if battle != null and is_instance_valid(battle) and battle.sfx != null:
		battle.sfx.set_volume(float(settings["volume"]))
		battle.sfx.set_effects_volume(float(settings.get("effects_volume", 1.0)))
		battle.sfx.set_tactical_volume(float(settings.get("tactical_volume", 1.0)))
	_settings_to_ui_sound()


static func apply_render_scale(vp: Viewport, rs: float) -> void:
	vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR if rs >= 1.0 else Viewport.SCALING_3D_MODE_FSR
	vp.scaling_3d_scale = rs


# Issue 1437 (review on PR 1607): the player's Render scale, Frame cap and V-Sync apply only to a plain launch, the way
# the player starts the game. Any command-line job flag (bot runs, a quick battle, a scenario, every capture or timing
# flag, a player path recording) keeps the engine defaults, so measurements never pick up the player's display settings.
func player_launch() -> bool:
	return args.is_empty() and player_path == null and not bot_mode and _has_window()


# Issue 4988: Pause Menu, Settings and F9 Notes pause the tree, so Main/UiSound keeps processing while combat SFX freezes (issue 4153).
func _mount_ui_sound() -> void:
	if is_instance_valid(ui_sound):
		return
	ui_sound = Sfx.new()
	ui_sound.only = "ui_"
	ui_sound.name = "UiSound"
	ui_sound.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(ui_sound)
	OrdersKit.sound = ui_sound
	_settings_to_ui_sound()


func _settings_to_ui_sound() -> void:
	if ui_sound != null and is_instance_valid(ui_sound):
		ui_sound.set_on(bool(settings.get("sound", true)))
		ui_sound.set_volume(float(settings.get("volume", 0.8)))
		ui_sound.set_effects_volume(float(settings.get("effects_volume", 1.0)))   # issue 2034
		ui_sound.set_tactical_volume(float(settings.get("tactical_volume", 1.0)))


func _apply_comfort(b: Node) -> void:
	var rm := bool(settings.get("reduce_motion", false))
	if "reduce_motion" in b:
		b.reduce_motion = bool(settings.get("reduce_motion", false))
	if b.has_method("set_comfort"):
		b.set_comfort(rm, bool(settings["reduce_flashing"]), float(settings["shake"]))


func _settings_to_battle(b: Node) -> void:
	b.music = music
	if not b.option_changed.is_connected(_on_battle_option):
		b.option_changed.connect(_on_battle_option)
	if b.sfx != null:
		b.sfx.set_on(bool(settings["sound"]))
		b.sfx.set_volume(float(settings["volume"]))
		b.sfx.set_effects_volume(float(settings.get("effects_volume", 1.0)))   # issue 2034
		b.sfx.set_tactical_volume(float(settings.get("tactical_volume", 1.0)))
	b.user_speed = float(settings["speed"])
	if not args.has("movement"):
		b.movement = str(settings.get("movement", "cinematic"))
	b.ai_level = str(settings["ai"])
	b.pause_cb = _pause_over if is_inside_tree() and not bot_mode else Callable()   # the card needs a screen to stand on
	b.follow = bool(settings.get("follow", true))
	b.cine = str(settings.get("cine", "key"))
	b.brisk_camera = bool(settings.get("brisk_camera", false))
	b.kill_cam = bool(settings.get("kill_cam", false))
	b._sync_teaching_switch()
	_apply_comfort(b)
	if b.hud != null:
		b.hud.set_log_preferences(bool(settings.get("battle_log_enabled", true)), bool(settings.get("battle_log_collapsed", false)))
		b.hud.set_deck_collapsed(PlayerSettings.battle_deck_collapsed(settings))


func _on_battle_option(key: String, value) -> void:
	settings[key] = value
	save_settings()


# ---------------------------------------------------------------- the pause menu (issue 4302, B1)

# The one way in, for Esc and for any screen's Menu button: over a battle, or over an idle campaign map or shipyard.
# Returns the open menu, or null when nothing here can pause (the title, a jump in flight, another dialog or an F9 note on
# top).
func open_pause_menu() -> CanvasLayer:
	if _pause_open():
		return pause_menu
	if _note_up():
		return null
	if is_instance_valid(battle):
		battle._open_menu()   # saves the round first, then calls back into _pause_over with its own exits and view aids
		return pause_menu if _pause_open() else null
	if not _campaign_idle():
		return null
	return _pause_over({"exits": [["Save and Quit", "", _campaign_save_quit]], "on_change": _campaign_setting_changed})


func _pause_open() -> bool:
	return is_instance_valid(pause_menu) and not pause_menu.is_queued_for_deletion()


func _pause_over(context: Dictionary) -> CanvasLayer:
	if not _pause_open():
		if _note_up():
			return null
		pause_menu = PauseMenu.open(self, context)
		OrdersKit.watch_sound(pause_menu)
	return pause_menu


# An F9 note is up, or one drawn frame from it. The note and the menu each put back the pause they found, so the last one
# opened has to close first: out of order, the game is left stopped with nothing open.
func _note_up() -> bool:
	return is_instance_valid(playtest_notes) and (playtest_notes.is_modal_open() or playtest_notes.get("_opening") == true)


func close_pause_menu() -> void:
	if _pause_open():
		pause_menu.close()
	pause_menu = null


# The campaign map or shipyard with nothing over it: no reward or story card, no slide-over, no jump or sector load.
func _campaign_idle() -> bool:
	if bot_mode or quitting or not is_instance_valid(campaign) or campaign.C == null or campaign.in_battle or is_instance_valid(battle):
		return false
	if ModalFocus.any_open() or campaign.C.modal_d != null or not str(campaign.C.page.get("kind", "")) in ["map", "shipyard"]:
		return false
	var map: Variant = campaign.ui.get("map3d") if is_instance_valid(campaign.ui) else null
	return not is_instance_valid(map) or (map.get("loading") != true and map.get("_flying") != true)


# The campaign's own Save and quit: it saves, says so if the disk refused, then hands back to the title.
func _campaign_save_quit() -> void:
	if is_instance_valid(campaign) and campaign.C != null:
		campaign.C.act("saveQuit")


func _defer_campaign_map_sync() -> void:
	if _pause_open() and pause_menu.has_signal("closed") and not pause_menu.closed.is_connected(_sync_campaign_map_after_pause):
		pause_menu.closed.connect(_sync_campaign_map_after_pause, CONNECT_ONE_SHOT | CONNECT_DEFERRED)

func _sync_campaign_map_after_pause() -> void:
	if _pause_open() or not is_instance_valid(campaign) or not is_instance_valid(campaign.ui): return
	var ui: Node = campaign.ui
	var map_node: Variant = ui.get("map3d")
	if is_instance_valid(map_node) and map_node is CanvasItem and (map_node as CanvasItem).visible and map_node.has_method("sync"):
		if "_dirty" in ui: ui.set("_dirty", true)
		map_node.sync()

# The map's danger bands follow Enemy AI (issue 1336); graphics and comfort changes refresh mounted 3D campaign views.
func _campaign_setting_changed(key: String) -> void:
	if not is_instance_valid(campaign) or not is_instance_valid(campaign.ui): return
	var ui: Node = campaign.ui
	if key == "ai":
		ui.ai_level = campaign.ai_level(); campaign.C.changed.emit()
	elif key in ["quality", "reduce_flashing", "reduce_motion"]:
		var map_node: Variant = ui.get("map3d")
		if is_instance_valid(map_node):
			if key == "quality":
				var mq_changed := false
				if ui.has_method("_load_map_quality"):
					var uis = ui.get_script()
					var pq: Variant = uis.read_map_prefs().get("quality") if uis != null and ui.has_method("set_map_quality") else null
					var mq := str(pq) if pq in ["high", "low"] else ("low" if str(settings.get("quality", "max")).to_lower() == "low" else "high")
					mq_changed = str(ui.get("map_quality")) != mq
					if mq_changed: ui.set("map_quality", mq)
					if "quality" in map_node: map_node.set("quality", mq)
					if "_ui_quality" in map_node: map_node.set("_ui_quality", mq)
				if map_node.has_method("_apply_quality") and (not map_node.has_method("released_for_battle") or not bool(map_node.released_for_battle())):
					map_node._apply_quality()
				if map_node is CanvasItem and (map_node as CanvasItem).visible and map_node.has_method("sync"):
					if _pause_open() and pause_menu.has_signal("closed"): _defer_campaign_map_sync()
					else:
						if mq_changed and "_dirty" in ui: ui.set("_dirty", true)
						map_node.sync()
			elif map_node.has_method("_sync_accessibility"): map_node._sync_accessibility()
		var pods: Array = [ui.get("podium")]
		var hold: Variant = ui.get_meta(&"_shipyard_podium_hold") if ui.has_meta(&"_shipyard_podium_hold") else null
		if hold != null and "podium" in hold: pods.append(hold.podium)
		var pbox: Variant = ui.get("page_box")
		if is_instance_valid(pbox) and pbox is Node: pods.append_array((pbox as Node).find_children("*", "Control", true, false))
		var seen := {}
		for pod in pods:
			if is_instance_valid(pod) and pod.has_method("refresh_quality") and not seen.has((pod as Object).get_instance_id()):
				seen[(pod as Object).get_instance_id()] = true; pod.refresh_quality()


# Esc that no screen wanted: only an idle map or shipyard leaves it unhandled (a battle opens its own menu, and every
# other page and dialog uses Esc for Back).
func _unhandled_input(e: InputEvent) -> void:
	if e.is_action_pressed("ui_cancel") and _campaign_idle():
		get_viewport().set_input_as_handled()
		open_pause_menu()


# ---------------------------------------------------------------- screens

# Issue 4614: the title's Career link loads its scripts inside the click, so it goes through Main's wait like the others.
class MainTitle extends Title:
	# A resize builds the menu again. It is watched before anything else can open over it.
	func _rebuild() -> void:
		if main.quitting:
			return   # hiding the window at a quit is a resize too
		super()
		main._watch_title()

	func _menu_link(t: String, cb: Callable, role := "link") -> Button:
		return super(t, main.career_from_title if t == "Career" else cb, role)


var _visited_title := false


# A direct battle or campaign can end before the title has ever been shown.
# A windowed cold launch also defers music until the first draw.
func show_title(music_after_draw := false, from_game := false) -> void:
	# issue 1518 (Artoo on PR 1445, cc4a63ce): the title asks the campaign host whether a run is saved (Continue or New
	# run), so while the launch's worker still reads the host the title waits for it a frame at a time, the window
	# drawing and answering a close meanwhile, instead of compiling the host inside the first frame
	if _host_reading and _host_still_reading():
		_title_wait += 1
		var wait := _title_wait
		var deadline := Time.get_ticks_msec() + prefetch_limit_ms
		while not quitting and wait == _title_wait and _host_still_reading() and Time.get_ticks_msec() < deadline:
			await get_tree().process_frame
		if quitting or wait != _title_wait:
			return   # closed, or another screen was asked for meanwhile
	if _host_reading:
		# Never join a stalled worker via load(). Leave the title usable without campaign actions.
		var status := ResourceLoader.THREAD_LOAD_IN_PROGRESS if hold_host_read else ResourceLoader.load_threaded_get_status(HOST_SCRIPT)
		_host_unavailable = true
		if status != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			_host_reading = false
			if status == ResourceLoader.THREAD_LOAD_LOADED:
				_host_script = ResourceLoader.load_threaded_get(HOST_SCRIPT)
				_host_unavailable = not (_host_script is Script and _host_script.can_instantiate())
	_clear()
	# C32: set the title's AA before its first draw. The deferred backdrop must not rebuild live render buffers.
	# Issue 4282: it takes the Graphics choice's MSAA, so the fleet behind the menu has clean hull edges.
	var vp := get_viewport()
	var msaa := LOOK.msaa_for_quality(str(settings.get("quality", "max")))
	if vp.msaa_3d != msaa:
		vp.msaa_3d = msaa
	if vp.use_taa:
		vp.use_taa = false
	if music != null:
		if music_after_draw and DisplayServer.window_can_draw():
			_title_music_after_draw()   # issue 1519: the music starts after the title's first frame, not inside it
		else:
			music.play_title()
	title = MainTitle.new()
	title.main = self
	title.returning = _visited_title or from_game or retire_pending()
	_visited_title = true
	title.world_bc7_available = world_bc7_available()
	add_child(title)
	hulks_ahead(TITLE_HULK_FACTIONS)
	if _host_unavailable:
		title.toast("The campaign could not load. You can still play a quick battle.")
		if _host_reading:
			_watch_late_host(title)
	if _battle_notice:
		title.toast(BATTLE_LOAD_NOTICE)
		_battle_notice = false
	if not _title_painted_said and DisplayServer.window_can_draw():
		_title_painted_said = true
		_say_title_painted(title)
	# the decorative battle behind the menu, built once the title has painted, then faded in over the sky picture
	if _showcase_wanted():
		var arm_gen := _showcase_gen
		if title.returning:
			_showcase_timer_due.call_deferred(arm_gen)
		else:
			get_tree().create_timer(0.5, true, false, true).timeout.connect(_showcase_timer_due.bind(arm_gen))
	if args.has("career-shot"):
		_career_shot.call_deferred(str(args["career-shot"]))


func _watch_late_host(t: Node) -> void:
	while not quitting and _host_reading and is_instance_valid(t) and t == title:
		var status := ResourceLoader.THREAD_LOAD_IN_PROGRESS if hold_host_read else ResourceLoader.load_threaded_get_status(HOST_SCRIPT)
		if status == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			await get_tree().process_frame
			continue
		_host_reading = false
		if status == ResourceLoader.THREAD_LOAD_LOADED:
			_host_script = ResourceLoader.load_threaded_get(HOST_SCRIPT)
			_host_unavailable = not (_host_script is Script and _host_script.can_instantiate())
			if not _host_unavailable and is_instance_valid(t) and t == title and battle == null and campaign == null:
				show_title()
		else:
			_host_unavailable = true
		return


func _title_music_after_draw() -> void:
	await RenderingServer.frame_post_draw
	if music != null and is_instance_valid(music) and not quitting and title != null and is_instance_valid(title):
		music.play_title()   # still on the title (a click that left it at once has started its own music)


# --career-shot <png>: open the Career screen from the title as its button does, save a shot, quit (screenshot jobs)
func _career_shot(path: String) -> void:
	await get_tree().create_timer(1.0).timeout
	if not ResourceLoader.exists("res://story/story.gd") or title == null:
		print("[career] no story layer in this build")
		quit_clean(1)
		return
	load("res://story/story.gd").open_standalone(title)
	await get_tree().create_timer(2.5).timeout
	await RenderingServer.frame_post_draw
	preload("res://tools/picture_provenance.gd").save_png(get_viewport().get_texture().get_image(), path, preload("res://tools/picture_provenance.gd").capture_stage())
	print("[career] shot saved ", path)
	quit_clean(0)


var showcase: Node = null
# Issue 4107 (Wave 5C): frame-sliced title backdrop staging state so instantiate, _ready, rules/scenario prep,
# and threaded script/ship preloads stay spread across frames and cancel cleanly on early Play/Continue/Quit.
const SHOWCASE_SCRIPTS := [
	"res://rules/battle_api.gd",
	"res://world/world.gd",
	"res://world/world_planet.gd",
	"res://render/board.gd",
	"res://render/ship_view.gd",
]
const SHOWCASE_SLICE_BUDGET_US := 6000
var _staging_showcase: Node = null
var _showcase_prefetches: Array[String] = []
var _retired_prefetches: Array[String] = []
var _showcase_kept: Array[Resource] = []
var _planet_warmup_path: String = ""
var showcase_stage_slices := 0


# Issue 1217 phase 2: the title's battle cycles the enemy through every faction that has built ships (your side is the
# Sunward line, so all six show over a few visits), starting at a random one each launch. Built ships are listed in
# res://gen/manifest.json on the PC; a build without it falls back to the repo's ship list.
static var _showcase_i := -1

static func showcase_factions() -> Array:
	var out: Array = []
	for path in ["res://gen/manifest.json", "res://assets/ships/manifest.json"]:
		if not FileAccess.file_exists(path):
			continue
		var m = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not (m is Dictionary) or not (m.get("ships") is Dictionary):
			continue
		for id in m["ships"]:
			var e = m["ships"][id]
			var f := str(e.get("faction", "")) if e is Dictionary else ""
			if f != "" and FactionIds.canon(f) != "sunward" and not out.has(f):
				out.append(f)
		if not out.is_empty():
			break
	out.sort()
	# R590: the manifest names factions by their old stems (sorted and filtered as stems above); the battle takes game ids
	return out.map(func(f): return FactionIds.canon(f)) if not out.is_empty() else ["meridian", "hullbreakers"]


static func next_showcase_fac() -> String:
	var facs := showcase_factions()
	if _showcase_i < 0:
		_showcase_i = randi() % facs.size()
	else:
		_showcase_i = (_showcase_i + 1) % facs.size()
	return str(facs[_showcase_i])


func _showcase_timer_due(gen: int) -> void:
	if gen == _showcase_gen and _showcase_wanted() and title != null and is_instance_valid(title) and showcase == null and _staging_showcase == null:
		_start_showcase()


func _showcase_alive(gen: int, t0_id: int) -> bool:
	return not quitting and gen == _showcase_gen and _title_up() and title.get_instance_id() == t0_id and _showcase_wanted()


# Take a request that has ended off the loader. A failed read stays registered until it is collected too (issue 4325);
# THREAD_LOAD_INVALID_RESOURCE means nothing is registered, so there is nothing to collect.
func _collect_prefetch(path: String, status: ResourceLoader.ThreadLoadStatus) -> Resource:
	if status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
		return null
	_asked[path] = true
	return ResourceLoader.load_threaded_get(path)


# Issue 4614: takes a read off the loader. False while it still runs. Godot counts the requests for a path and wants one
# collect for each. In play only Main's own goes, because ship_view.gd may share the read with a request of its own. At the
# end every one goes: a battle that tries a broken atlas again adds a request each time.
const TAKE_MOST := 1000   # requests for one path in one call; the drain comes back for the rest until its limit
func _take_back(path: String) -> bool:
	var ending := quitting or _leaving
	_asked[path] = true
	for i in (TAKE_MOST if ending else 1):
		var st := ResourceLoader.load_threaded_get_status(path)
		if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return false
		if st == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			return true
		ResourceLoader.load_threaded_get(path)
	return not ending


func _retire_prefetch_path(path: String) -> void:
	if path.is_empty():
		return
	var sv = _sv_if_cached()
	if not _take_back(path):
		if not (path in _retired_prefetches):
			_retired_prefetches.append(path)
		if sv != null:
			sv.track_external_load(path)
		return
	_retired_prefetches.erase(path)
	if sv != null:
		sv.untrack_external_load(path)


func _reap_retired_prefetches() -> void:
	if _retired_prefetches.is_empty():
		return
	var sv = _sv_if_cached()
	var still_loading: Array[String] = []
	for p in _retired_prefetches:
		if not _take_back(p):
			still_loading.append(p)
		elif sv != null:
			sv.untrack_external_load(p)
	_retired_prefetches = still_loading


# Issue 4614: how long a quit, or Main's exit, waits for its reads. The whole battle takes up to 20 s on a busy PC.
var read_drain_limit_ms := 60000
var _drain_until := 0   # when that ends, in ticks. The quit and the exit after it share it, so nothing is waited for twice


# Each status asked for again in the same frame syncs the rendering server, so a worker that makes a texture gets its turn.
func _drain_retired_prefetches_blocking(limit_ms := read_drain_limit_ms) -> void:
	var deadline := Time.get_ticks_msec() + limit_ms
	while not _retired_prefetches.is_empty():
		_reap_retired_prefetches()
		if _retired_prefetches.is_empty() or Time.get_ticks_msec() >= deadline:
			break
		OS.delay_usec(1000)


# Main waits no longer for a read that does not end. It is named in the log and left to the engine, whose own exit waits for it.
func _give_up_reads() -> void:
	if not _retired_prefetches.is_empty():
		printerr("[main] exit: still reading after %d ms, left to the engine: %s" % [read_drain_limit_ms, ", ".join(_retired_prefetches)])
		_retired_prefetches.clear()


# Issue 4614: a worker that compiles a script reads each file the script preloads itself, and the worker task Godot queued
# for that file is left over. It runs once a slot is free, after the script has been handed over, and no load status shows
# it. Late ones are common on a pool of up to six threads, which has one slot for reads. The engine's exit frees the loader's
# records first, so a left over task then works on freed memory: load errors, or an exit that never ends (Godot 4.7,
# ResourceLoader::clear_thread_load_tasks). So one task goes into every slot, and none leaves before all have started. Tasks
# start in order, so by then every task queued before them has ended.
const STRAY_LIMIT_MS := 5000
func _join_stray_reads() -> void:
	var slots := read_slots()
	var limit_ms := mini(STRAY_LIMIT_MS, read_drain_limit_ms)
	var deadline := Time.get_ticks_msec() + limit_ms
	var started := Semaphore.new()
	var leave := Semaphore.new()
	var tasks: Array[int] = []
	for slot in slots:
		tasks.append(WorkerThreadPool.add_task(_fill_slot.bind(started, leave), false, "stray read join"))
	var missing := slots
	while missing > 0 and Time.get_ticks_msec() < deadline:
		if started.try_wait():
			missing -= 1
		else:
			RenderingServer.force_sync()   # a worker that makes a material may be waiting for this thread
			OS.delay_usec(500)
	for slot in slots:
		leave.post()
	if missing > 0:
		printerr("[main] exit: other worker tasks still ran after %d ms" % limit_ms)
		return
	for task in tasks:
		WorkerThreadPool.wait_for_task_completion(task)


static func _fill_slot(started: Semaphore, leave: Semaphore) -> void:
	started.post()
	leave.wait()


# How many low-priority tasks, which every threaded read is, the pool runs at once: the engine's own sum. 0 with no pool.
static func read_slots() -> int:
	var threads := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
	if threads < 0:
		threads = OS.get_processor_count()
	var share := float(ProjectSettings.get_setting("threading/worker_pool/low_priority_thread_ratio", 0.3))
	return 0 if threads == 0 else clampi(int(threads * share), 1, maxi(1, threads - 1))


func retired_prefetch_count() -> int:
	return _retired_prefetches.size()


func _cancel_showcase_staging() -> void:
	_showcase_gen += 1
	if _staging_showcase != null:
		if is_instance_valid(_staging_showcase):
			if _staging_showcase.has_method("stop_build"):
				_staging_showcase.stop_build()
			if _staging_showcase.is_inside_tree():
				_staging_showcase.queue_free()
			else:
				_staging_showcase.free()
		_staging_showcase = null
	_drain_showcase_prefetches(false)
	if _planet_warmup_path != "":
		var wp := _planet_warmup_path
		_planet_warmup_path = ""
		_retire_prefetch_path(wp)


func _abort_staged_showcase(sc: Variant, gen: int) -> void:
	if sc != null and is_instance_valid(sc) and sc is Node:
		var node := sc as Node
		if node == showcase or node == _staging_showcase or not node.is_inside_tree():
			if node.has_method("stop_build"):
				node.stop_build()
			if node.is_inside_tree():
				node.queue_free()
			else:
				node.free()
	if showcase == sc:
		showcase = null
	if _staging_showcase == sc:
		_staging_showcase = null
	if gen == _showcase_gen:
		_drain_showcase_prefetches(false)


func _new_showcase_api(api_res: Script) -> Object:
	return api_res.new()


func _drain_showcase_prefetches(keep: bool) -> void:
	var sv = _sv_if_cached()
	var still_loading: Array[String] = []
	for p in _showcase_prefetches:
		if not keep:
			_retire_prefetch_path(p)
			continue
		var st := ResourceLoader.load_threaded_get_status(p)
		if st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			still_loading.append(p)
		else:
			var res := _collect_prefetch(p, st)
			if res != null:
				_showcase_kept.append(res)
			if sv != null: sv.untrack_external_load(p)
	_showcase_prefetches = still_loading
	if not keep:
		_showcase_kept.clear()


func _showcase_prefetch_cap() -> int:
	var sv = _sv_if_cached()
	if sv != null: return int(sv.prefetch_cap())
	var threads := int(ProjectSettings.get_setting("threading/worker_pool/max_threads", -1))
	return 0 if threads == 0 else clampi((maxi(1, OS.get_processor_count()) if threads < 0 else threads) / 2, 1, 8)

func _showcase_in_flight(pending: Array[String]) -> int:
	var sv = _sv_if_cached()
	if sv != null: return int(sv.prefetch_in_flight_count())
	var n := 0
	for p in pending:
		if ResourceLoader.load_threaded_get_status(p) == ResourceLoader.THREAD_LOAD_IN_PROGRESS: n += 1
	return n


func _prefetch_showcase_resources(paths: Array[String], gen: int, t0_id: int) -> bool:
	var pending: Array[String] = []
	var queue: Array[String] = []
	for p in paths:
		if p.is_empty():
			continue
		if p in _retired_prefetches:
			_retired_prefetches.erase(p)
			var rst := ResourceLoader.load_threaded_get_status(p)
			if rst == ResourceLoader.THREAD_LOAD_IN_PROGRESS or rst == ResourceLoader.THREAD_LOAD_LOADED:
				if not (p in _showcase_prefetches):
					_showcase_prefetches.append(p)
				if not (p in pending):
					pending.append(p)
				continue
			_collect_prefetch(p, rst)   # a failed one goes first, or the request below would only join it
		if p in _showcase_prefetches:
			if not (p in pending):
				pending.append(p)
			continue
		if ResourceLoader.has_cached(p) or not ResourceLoader.exists(p) or (p in queue):
			continue
		queue.append(p)
	var cap := _showcase_prefetch_cap()
	if cap <= 0: queue.clear()
	if pending.is_empty() and queue.is_empty():
		return _showcase_alive(gen, t0_id)
	var deadline := Time.get_ticks_msec() + prefetch_limit_ms
	while (not pending.is_empty() or not queue.is_empty()) and Time.get_ticks_msec() < deadline:
		if not _showcase_alive(gen, t0_id):
			queue.clear(); _drain_showcase_prefetches(false)
			return false
		var sv = _sv_if_cached()
		while not queue.is_empty() and maxi(_showcase_in_flight(pending), pending.size()) < cap:
			var next_p: String = queue.pop_front()
			if ResourceLoader.has_cached(next_p) or not ResourceLoader.exists(next_p): continue
			if ResourceLoader.load_threaded_request(next_p) == OK:
				_showcase_prefetches.append(next_p); pending.append(next_p)
				if sv != null: sv.track_external_load(next_p)
		var slice_t0 := Time.get_ticks_usec()
		var collected := 0
		var i := 0
		while i < pending.size():
			var p: String = pending[i]
			var st := ResourceLoader.load_threaded_get_status(p)
			if st == ResourceLoader.THREAD_LOAD_LOADED:
				var res := _collect_prefetch(p, st)
				if res != null:
					_showcase_kept.append(res)
				pending.remove_at(i)
				_showcase_prefetches.erase(p)
				if sv != null: sv.untrack_external_load(p)
				collected += 1
				# Collect at most one heavy resource per frame slice so script/asset finalization never piles up.
				if collected >= 1 or Time.get_ticks_usec() - slice_t0 >= SHOWCASE_SLICE_BUDGET_US:
					break
			elif st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				i += 1
			else:
				_collect_prefetch(p, st)
				pending.remove_at(i)
				_showcase_prefetches.erase(p)
				if sv != null: sv.untrack_external_load(p)
		if pending.is_empty() and queue.is_empty():
			break
		showcase_stage_slices += 1
		await get_tree().process_frame
	for p in pending:
		_showcase_prefetches.erase(p)
		_retire_prefetch_path(p)
	if not _showcase_alive(gen, t0_id):
		_drain_showcase_prefetches(false)
		return false
	return true


func _showcase_quality() -> String:
	if RenderingServer.get_current_rendering_method() == "gl_compatibility": return "low"
	return "max" if str(settings.get("quality", "max")) == "max" else "high"


static func _showcase_non_kit_paths(view: Dictionary, include_kits := false) -> Array[String]:
	var out: Array[String] = []
	var sv_script := load("res://render/ship_view.gd")
	if sv_script == null:
		return out
	for u in view.get("units", []):
		if not (u is Dictionary):
			continue
		var p: String = str(sv_script.hull_path(u))
		if p.is_empty():
			p = str(sv_script.wing_res(u))
		# High leaves uncached kit .res files to battle.gd _load_title_kit (1024px mip strip); Max caches full-res kits.
		if p.is_empty() or p in out or (not include_kits and sv_script.is_kit_res(p)) or ResourceLoader.has_cached(p) or not ResourceLoader.exists(p):
			continue
		out.append(p)
	return out


func _start_showcase() -> void:
	if quitting or title == null or not is_instance_valid(title) or showcase != null or _staging_showcase != null or not _showcase_wanted():
		return
	_showcase_gen += 1
	var gen := _showcase_gen
	var t0_id := title.get_instance_id()
	showcase_stage_slices = 0
	# The title owns this request until it leaves or a newer request replaces it.
	# The outgoing host can still be unwinding when the title first paints.
	while retire_pending() or is_instance_valid(battle) or is_instance_valid(campaign):
		await get_tree().process_frame
		if not _showcase_alive(gen, t0_id) or showcase != null or _staging_showcase != null:
			return
	if _fx_reading or _scene_reading:
		if not await battle_parts_ready():
			if _showcase_alive(gen, t0_id) and (_fx_reading or _scene_reading):
				_arm_rebuild(gen)
			return
		if not _showcase_alive(gen, t0_id) or showcase != null or _staging_showcase != null:
			return   # the title was left, a backdrop started, or Low was selected meanwhile
	# Issue 4107 (Wave 5C): threaded-prefetch uncached backdrop scripts/scene 1 per frame before instantiation
	# so script compilation and resource deserialization never block the title menu in a single >1 s freeze.
	if DisplayServer.get_name() != "headless":
		var script_paths: Array[String] = []
		if _battle_scene == null and not _scene_reading:
			script_paths.append(BATTLE_SCENE)
		if _fx_script == null and not _fx_reading:
			script_paths.append(FX_SCRIPT)
		for p in SHOWCASE_SCRIPTS:
			script_paths.append(p)
		if not await _prefetch_showcase_resources(script_paths, gen, t0_id):
			return
	var sc := _instantiate_battle(true)
	if sc == null:
		return
	var want_q := _showcase_quality()
	sc.showcase = true
	sc.title_backdrop = true   # silent, no combat warm-up; Max restores full sky/texture parity below
	sc.args["quality"] = want_q
	sc.args["fac"] = next_showcase_fac()
	sc.args["map"] = ["open", "planet", "station", "storm"][randi() % 4]  # open fields: the dense belts hide the ships at this height
	_apply_comfort(sc)
	var staged_battle: bool = ("external" in sc) and sc.has_method("begin_with") and sc.has_method("start_default")
	if not staged_battle:
		# Lightweight test stub (e.g. retire_scene_check.gd StubShow): attach immediately.
		showcase = sc
		add_child(sc)
		move_child(sc, 0)
	else:
		# Slice 1: instantiate off-tree, yield before _ready() builds the battle world/FX/HUD shell.
		sc.external = true
		_staging_showcase = sc
		showcase_stage_slices += 1
		await get_tree().process_frame
		if not _showcase_alive(gen, t0_id) or _staging_showcase != sc or not is_instance_valid(sc):
			_abort_staged_showcase(sc, gen)
			return
		# Slice 2: attach Battle so _ready() constructs the empty shell without running rules/scenario in the same frame.
		_staging_showcase = null
		showcase = sc
		add_child(sc)
		move_child(sc, 0)
		if want_q == "max":
			sc.args["quality"] = "max"
			if sc.has_method("_apply_quality"): sc._apply_quality("max")
			if "env" in sc and sc.env is Environment:
				var kl := sc.get("key_light") as DirectionalLight3D
				LOOK.apply(sc.env, kl, sc.get("fill_light") as DirectionalLight3D, {"quality": "max", "cinema": false})
				if kl != null: kl.directional_shadow_max_distance = 600.0
		showcase_stage_slices += 1
		await get_tree().process_frame
		if not _showcase_alive(gen, t0_id) or not is_instance_valid(sc) or sc != showcase:
			_abort_staged_showcase(sc, gen)
			return
		# Slice 3: load rules API & tables on its own frame.
		var api_res := load("res://rules/battle_api.gd")
		if api_res == null:
			sc.start_default()
		else:
			var api_inst = _new_showcase_api(api_res)
			var load_err: String = api_inst.load_rules() if api_inst != null else "missing battle_api"
			if load_err != "":
				_abort_staged_showcase(sc, gen)
				return
			showcase_stage_slices += 1
			await get_tree().process_frame
			if not _showcase_alive(gen, t0_id) or not is_instance_valid(sc) or sc != showcase:
				_abort_staged_showcase(sc, gen)
				return
			# Slice 4: roll the exact 6-ship showcase scenario on its own frame.
			var seed_v := int(sc.args.get("seed", randi() % 1000000 + 1))
			var cfg := {
				"seed": seed_v, "sector": 1, "admiral": "vex",
				"fleet": ["penitent", "harrow", "warden"],
				"fac": FactionIds.canon(sc.args.get("fac", "meridian")),
				"obj": "rout", "shape": "open",
				"map": str(sc.args.get("map", "open")),
				"dep": "line", "kind": "battle", "undo": true,
			}
			if str(settings.get("ai", "standard")) in ["standard", "veteran"]:
				cfg["ai"] = str(settings["ai"])
			api_inst.interactive_deployment = false
			api_inst.new_battle_scenario(cfg, seed_v)
			sc.battle_cfg = cfg
			showcase_stage_slices += 1
			await get_tree().process_frame
			if not _showcase_alive(gen, t0_id) or not is_instance_valid(sc) or sc != showcase:
				_abort_staged_showcase(sc, gen)
				return
			# Slice 5: threaded-prefetch ship/wing assets 1 per frame before starting _begin() (Max keeps full-res kits).
			if DisplayServer.get_name() != "headless":
				var ship_paths := _showcase_non_kit_paths(api_inst.view(), want_q == "max")
				if not ship_paths.is_empty():
					if not await _prefetch_showcase_resources(ship_paths, gen, t0_id):
						_abort_staged_showcase(sc, gen)
						return
					if not is_instance_valid(sc) or sc != showcase:
						_abort_staged_showcase(sc, gen)
						return
			# Slice 6: hand off to Battle's own sliced board/world/6-ship staging.
			sc.begin_with(api_inst)
	# issue 1434: the backdrop builds a few ships per frame behind the live menu; this wait belongs to this title and this
	# backdrop only (leaving the menu calls stop_build in _clear, and a later title starts its own)
	while _showcase_alive(gen, t0_id) and is_instance_valid(sc) and sc == showcase and not sc.showcase_ready:
		await get_tree().process_frame
	if not _showcase_alive(gen, t0_id) or not is_instance_valid(sc) or sc != showcase:
		return
	_showcase_kept.clear()
	if title != null and is_instance_valid(title) and title.has_method("reveal_showcase"):
		title.reveal_showcase()
	if args.has("title-shot"):
		# --title-shot <png>: the title with its showcase faded in (screenshot jobs), then quit; --title-open settings opens
		# the Settings panel first
		await get_tree().create_timer(4.0).timeout
		if str(args.get("title-open", "")) == "settings" and title != null and is_instance_valid(title):
			title._settings()
			await get_tree().create_timer(0.5).timeout
		await RenderingServer.frame_post_draw
		preload("res://tools/picture_provenance.gd").save_png(get_viewport().get_texture().get_image(), str(args["title-shot"]), preload("res://tools/picture_provenance.gd").capture_stage())
		print("[title] shot saved ", args["title-shot"])
		quit_clean(0)


# Graphics changed on the title: Low has no 3D backdrop; High and Max rebuild only when their backdrop quality differs.
var _showcase_gen := 0   # bumped by each rebuild request, so only the newest pending one starts a battle


func restart_showcase() -> void:
	var active: Node = showcase if is_instance_valid(showcase) else (_staging_showcase if is_instance_valid(_staging_showcase) else null)
	if active != null and _showcase_wanted():
		var cur_q: String = str(active.args.get("quality", "high")) if "args" in active and active.args is Dictionary else _showcase_quality()
		if cur_q == _showcase_quality(): return
	_cancel_showcase_staging()
	if showcase != null and is_instance_valid(showcase):
		if showcase.has_method("stop_build"):
			showcase.stop_build()   # Fable on PR 1445: the backdrop's viewport settings go back before its free
		showcase.queue_free()
	showcase = null
	if title != null and is_instance_valid(title) and title.has_method("cover_showcase"):
		title.cover_showcase()
	if _showcase_wanted():
		_arm_rebuild(_showcase_gen)


func _arm_rebuild(gen: int) -> void:
	get_tree().create_timer(0.3, true, false, true).timeout.connect(_rebuild_due.bind(gen))


# a quicker press (say on to Low) since this was asked for wins: only the newest request, still wanted, builds
func _rebuild_due(gen: int) -> void:
	if gen == _showcase_gen and _showcase_wanted():
		_start_showcase()


# the title's battle backdrop: not in bot or headless runs, never on Low (Low has none), not with --no-showcase
func _showcase_wanted() -> bool:
	return not bot_mode and DisplayServer.get_name() != "headless" and str(settings.get("quality", "max")) != "low" and not args.has("no-showcase")


func _host_still_reading() -> bool:
	return hold_host_read or ResourceLoader.load_threaded_get_status(HOST_SCRIPT) == ResourceLoader.THREAD_LOAD_IN_PROGRESS


func _clear() -> void:
	_title_wait += 1   # a title still waiting on the host read is not shown over the new screen
	_quick_request += 1   # issue 4614: nor does a pick still waiting on the old title open its screen
	close_pause_menu()
	_cancel_showcase_staging()
	if title != null and is_instance_valid(title):
		title.queue_free()
	title = null
	if showcase != null and is_instance_valid(showcase):
		if showcase.has_method("stop_build"):
			showcase.stop_build()   # issue 1434: no more backdrop build work, and the menu's viewport settings back
		showcase.queue_free()
	showcase = null


func has_campaign() -> bool:
	return not _host_unavailable and ResourceLoader.exists(CAMPAIGN_SCRIPT) and ResourceLoader.exists(HOST_SCRIPT)


func new_run(opts := {}) -> void:
	if not has_campaign():
		title.toast("The campaign is not in this build yet. Try a quick battle.")
		return
	var host := load(HOST_SCRIPT) as Script
	if host == null or not host.can_instantiate():
		title.toast("The campaign could not load.")
		return
	if is_instance_valid(campaign):
		return   # issue 4614: a second press in the frame that opened it
	var pick := _title_pick()
	var ready := true
	if not opts.has("player_path_seed"):   # only a job gives one, and it looks for the campaign at once (load_clock_drive.gd)
		ready = await _campaign_scripts_ready(host.READ_AHEAD, pick)
	if not _title_pick_live(pick):
		return
	if not ready:
		if is_instance_valid(title):
			title.toast("The campaign could not load.")
		return
	campaign = host.new()
	_clear()
	add_child(campaign)
	campaign.run_over.connect(func(summary: Dictionary) -> void:
		campaign.C.flush_async_saves()
		campaign.queue_free()
		campaign = null
		await show_title(false, true)
		if title != null and summary.has("message"):
			title.toast(str(summary["message"]).get_slice("\n", 0)), CONNECT_ONE_SHOT)
	if player_path != null:
		opts = opts.duplicate()
		opts["player_path_seed"] = int(args["player-path-seed"])
	campaign.start(self, opts)


# Issue 4614: the title's Career, which opens over the title.
func career_from_title() -> void:
	var pick := _title_pick()
	var ready := await _campaign_scripts_ready(CAREER_READ_AHEAD, pick)
	if not _title_pick_live(pick) or not is_instance_valid(title):
		return
	if not ready:
		title.toast("Career could not load.")
		return
	load(CAREER_READ_AHEAD[0]).open_standalone(title)


static func campaign_has_save() -> bool:
	return load(HOST_SCRIPT).has_save()


# issue 1518 (cloud trace: a battle's first setup spent 0.4 s compiling the effects script, inside one frame): the game
# starts reading res://fx/fx.gd on a worker when it starts, and every way into a battle (the test battle, the title's
# backdrop, play_api for the campaign) waits here, a frame at a time, until it is read, so no battle's setup compiles it
# in a frame. A close meanwhile ends the wait (false: the caller builds nothing). A stalled read also returns false, leaving the worker alone.
const FX_SCRIPT := "res://fx/fx.gd"
var _fx_reading := false
var _fx_script: Resource = null   # held, so the battles' load() finds it cached
var hold_fx_read := false         # prefetch_wait_check only: the read counts as still running


const BATTLE_LOAD_NOTICE := "The battle could not load. Please try again."
var prefetch_limit_ms := 30000
var _host_unavailable := false
var _battle_notice := false
var _quick_request := 0
var _pick_title := 0   # the title the waiting pick was made on (_title_id)


func battle_parts_ready() -> bool:
	var deadline := Time.get_ticks_msec() + prefetch_limit_ms
	while not quitting and (_fx_reading or _scene_reading):
		var fx := ResourceLoader.THREAD_LOAD_LOADED
		var scene := ResourceLoader.THREAD_LOAD_LOADED
		if _fx_reading:
			fx = ResourceLoader.THREAD_LOAD_IN_PROGRESS if hold_fx_read else ResourceLoader.load_threaded_get_status(FX_SCRIPT)
		if _scene_reading:
			scene = ResourceLoader.load_threaded_get_status(BATTLE_SCENE)
		if fx in [ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE]:
			_fx_reading = false
			_fx_script = null
			return false
		if scene in [ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE]:
			_scene_reading = false
			_battle_scene = null
			return false
		if fx == ResourceLoader.THREAD_LOAD_LOADED and scene == ResourceLoader.THREAD_LOAD_LOADED:
			break
		if Time.get_ticks_msec() >= deadline:
			return false
		await get_tree().process_frame
	if quitting or not is_inside_tree():
		return false
	if _fx_reading:
		_fx_script = ResourceLoader.load_threaded_get(FX_SCRIPT)
		_fx_reading = false
		if not _fx_script is Script or not _fx_script.can_instantiate():
			return false
	var warm_sky := _scene_reading
	var packed := _battle_packed()
	if packed == null or not packed.can_instantiate():
		return false
	if warm_sky and DisplayServer.get_name() != "headless":
		load(BATTLE_SCRIPT).prefetch_sky()
	return true


# issue 1518: the battle scene, from the launch's worker read when it ran (it waits only for what is not read yet)
var _scene_reading := false
var _host_reading := false
var _host_script: Resource = null   # held, as _fx_script, so the title's load() of it never compiles it again
var hold_host_read := false   # prefetch_wait_check only: the host read counts as still running
var _title_painted_said := false


# issue 1518 (Artoo on PR 1445, 6784b6b1): the launch to the first painted title menu, on a line of its own, once per run
func _say_title_painted(t: Node) -> void:
	await RenderingServer.frame_post_draw
	if t == title and _title_up():
		print("[main] title menu painted at %d ms after the engine started (first button: %s)" % [Time.get_ticks_msec(), str(t.get("first_label"))])
		if DisplayServer.get_name() == "headless" or OS.has_environment("VS_NO_BAKE_WARM"): return
		await get_tree().create_timer(2.0).timeout
		# Issue 4107: wait until any in-flight title backdrop staging completes and load world_planet.gd
		# on a background thread so warm_pipeline never contends with title frames.
		while not quitting and t == title and _title_up() and (_staging_showcase != null or (is_instance_valid(showcase) and showcase.get("showcase_ready") == false)):
			await get_tree().process_frame
		if not quitting and t == title and _title_up():
			const PLANET_SCRIPT := "res://world/world_planet.gd"
			var pl: Variant = null
			if ResourceLoader.has_cached(PLANET_SCRIPT):
				pl = load(PLANET_SCRIPT)
			else:
				var pst := ResourceLoader.load_threaded_get_status(PLANET_SCRIPT)
				var own_req := false
				if PLANET_SCRIPT in _retired_prefetches:
					_retired_prefetches.erase(PLANET_SCRIPT)
					own_req = pst == ResourceLoader.THREAD_LOAD_IN_PROGRESS or pst == ResourceLoader.THREAD_LOAD_LOADED
				elif not (PLANET_SCRIPT in _showcase_prefetches):
					if pst == ResourceLoader.THREAD_LOAD_IN_PROGRESS or pst == ResourceLoader.THREAD_LOAD_LOADED:
						own_req = true
					elif ResourceLoader.load_threaded_request(PLANET_SCRIPT) == OK:
						own_req = true
				if own_req:
					_planet_warmup_path = PLANET_SCRIPT
					while not quitting and t == title and _title_up() and _planet_warmup_path == PLANET_SCRIPT and ResourceLoader.load_threaded_get_status(PLANET_SCRIPT) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
						await get_tree().process_frame
					if _planet_warmup_path == PLANET_SCRIPT:
						_planet_warmup_path = ""
						var done_st := ResourceLoader.load_threaded_get_status(PLANET_SCRIPT)
						if done_st == ResourceLoader.THREAD_LOAD_LOADED:
							pl = ResourceLoader.load_threaded_get(PLANET_SCRIPT)
						elif done_st == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
							_retire_prefetch_path(PLANET_SCRIPT)
				elif PLANET_SCRIPT in _showcase_prefetches:
					while not quitting and t == title and _title_up() and PLANET_SCRIPT in _showcase_prefetches:
						await get_tree().process_frame
					if ResourceLoader.has_cached(PLANET_SCRIPT):
						pl = load(PLANET_SCRIPT)
			if pl != null and not quitting and t == title and _title_up():
				WORLD_BAKE.service(get_tree()).warm_pipeline(pl.bake_code(), pl.warm_params())


var _title_wait := 0   # bumped by each show_title that waits on the host read, and by _clear, so only the newest goes on
var _battle_scene: PackedScene = null


func _battle_packed() -> PackedScene:
	if _scene_reading:
		if ResourceLoader.load_threaded_get_status(BATTLE_SCENE) != ResourceLoader.THREAD_LOAD_LOADED:
			return null
		_scene_reading = false
		_battle_scene = ResourceLoader.load_threaded_get(BATTLE_SCENE) as PackedScene
	elif _battle_scene == null and ResourceLoader.exists(BATTLE_SCENE):
		_battle_scene = load(BATTLE_SCENE) as PackedScene
	return _battle_scene


func _instantiate_battle(backdrop := false) -> Node:
	var packed := _battle_packed()
	if packed == null or not packed.can_instantiate():
		return null
	var node := packed.instantiate()
	if node == null:
		return null
	if not "args" in node or not "showcase" in node or (not backdrop and not node.has_method("start_default")):
		node.free()
		return null
	return node


func _battle_load_failed() -> void:
	if quitting or not is_inside_tree():
		return
	if not is_instance_valid(title):
		await show_title()
	if is_instance_valid(title):
		title.toast(BATTLE_LOAD_NOTICE)


# The title waits for one pick at a time. A newer pick ends the one still waiting, and so does anything opened over the
# title (Career enters the title itself, Settings and Credits enter its root control) and leaving the title (_clear).
func _title_pick() -> int:
	_quick_request += 1
	_pick_title = _title_id()
	_watch_title()
	return _quick_request


func _title_id() -> int:
	return title.get_instance_id() if _title_up() else 0


func _watch_title() -> void:
	if is_instance_valid(title):
		for parent in [title, title.root]:
			if not parent.child_entered_tree.is_connected(_cancel_quick):
				parent.child_entered_tree.connect(_cancel_quick)


func _title_pick_live(pick: int) -> bool:
	return is_inside_tree() and not quitting and pick == _quick_request and _title_id() == _pick_title and battle == null


func _cancel_quick(child: Node) -> void:
	if is_instance_valid(title) and child == title.root:
		return   # issue 4614: a resize builds the menu again, which is no pick (MainTitle._rebuild)
	_quick_request += 1


# the title's Quick battle (Fable on PR 1445, 98926849): waits a frame at a time for the battle scene's launch read, so
# a click while it is still read never holds the window; the title must still be the screen when it ends
func quick_battle_from_title() -> void:
	LoadClock.click("quick")
	if not is_instance_valid(title):
		return
	var pick := _title_pick()
	var ready := await battle_parts_ready()
	if not _title_pick_live(pick):
		return
	if not ready:
		_battle_load_failed()
		return
	LoadClock.mark("scene_ready")
	quick_battle()


func quick_battle() -> void:
	var keys := {"quality": str(settings["quality"]), "cinema": bool(settings.get("cinema", false)),
		# Issue 1079: on by default (Ryan, Nov 20). A capture that needs the old look passes --nebula_wake false (Artoo, PR 1330).
		"nebula_wake": str(PlayerSettings.nebula_wake(settings, args)), "taa": bool(settings.get("taa", false))}
	if player_launch(): keys["battle_aa"] = str(settings.get("battle_aa", "default"))   # issue 1780: jobs keep the default
	if LoadClock.quick_seed > 0:
		keys["seed"] = str(LoadClock.quick_seed)   # issue 3010: the timing drive's fixed battle (never set in play)
	for k in LoadClock.quick_extra:
		keys[k] = LoadClock.quick_extra[k]   # issue 3055: the drive's combat proof (faction, map, encounter, sky)
	var b = _battle_node(keys)
	if b == null:
		_battle_load_failed()
		return
	_clear()
	b.external = true
	_enter_battle(b)
	LoadClock.mark("scene_instanced")
	_settings_to_battle(b)
	battle = b
	b.start_default()
	b.finished.connect(func(r: Dictionary) -> void:
		# The screenshot sequence saves its last frame and quits itself. A finish signal here means it was interrupted.
		if args.has("shots"):
			push_error("Battle screenshot run ended before capture completed: %s" % r.get("result", "unknown"))
			quit_clean(1)
			return
		if args.has("bot") and OS.has_feature("movie"):
			quit_clean(1 if r.get("result") in ["softlock", "load_error"] else 0)
			return
		var t_leave := Time.get_ticks_usec()
		var parts := {}
		battle = null
		if r.get("result") == "recovery_quit" and b.recovery_worker_active():
			_drop_stage_if(b)
			_park_recovery_battle(b)
		elif b == stage_battle:
			_park_stage(b, parts)   # issue 3055: the stage stays; its battle's nodes go in slices behind the title
		else:
			_retire_battle(b, parts)
		var t_q := Time.get_ticks_usec()
		show_title(true, true)
		parts["title_build"] = Time.get_ticks_usec() - t_q
		_time_title_return(t_leave, parts), CONNECT_ONE_SHOT)
	# --title-after S (issue 1435 PC proof): leave the quick battle for the title after S seconds, as the menu's "to title"
	if args.has("title-after"):
		# counted from the game's start (LOAD25: a slow start began the battle late, so "5 s" came after the close)
		var after := maxf(0.05, float(args["title-after"]) - Time.get_ticks_msec() / 1000.0)
		get_tree().create_timer(after, true, false, true).timeout.connect(func() -> void:
			if is_instance_valid(b) and battle == b:
				print("[main] leaving the battle for the title at %d ms" % Time.get_ticks_msec())
				b._on_action("to_title", null))


# LOAD36: removing the battle from the tree took 440 ms before the first title frame, even without freeing it.
# Park rendering and input, paint the title, then free it after the second painted title frame, in slices (issue 1519,
# _free_in_slices). Only quick battle takes this route. The campaign still owns its battle hand-off.
func _retire_battle(b: Node, parts: Dictionary) -> void:
	if b == null or not is_instance_valid(b):
		return
	var t := Time.get_ticks_usec()
	_retire_t0 = t
	if b.has_method("stop_build"):
		b.stop_build()
	if "quitting" in b:
		b.quitting = true   # issue 521: nothing awaiting in it draws again
	if not DisplayServer.window_can_draw():
		if b.get_parent() != null:
			b.get_parent().remove_child(b)
		parts["battle_out"] = Time.get_ticks_usec() - t
		b.queue_free()
		return
	var vp := get_viewport()
	var restore_3d := _take_parked(vp.disable_3d)
	vp.disable_3d = true   # simply hiding Battle still drew its sky and world
	b.process_mode = Node.PROCESS_MODE_DISABLED
	if "hud" in b and is_instance_valid(b.hud):
		b.hud.hide()
	parts["battle_park"] = Time.get_ticks_usec() - t
	_retired = b
	_free_after_title_draws(b, parts, vp, restore_3d)


# Issue 3107: a battle left mid enemy turn still has its rules step running. The campaign reads the rules right after
# this returns, so wait for the step here, a frame at a time with the battle parked, instead of a frozen frame.
func _rules_worker_done(b) -> void:
	if not is_instance_valid(b) or not b.recovery_worker_active():
		return
	var t0 := Time.get_ticks_msec()
	b.park_for_recovery()
	while is_inside_tree() and is_instance_valid(b) and b.recovery_worker_active():
		await get_tree().process_frame
	print("[main] waited %d ms for the left battle's rules step" % (Time.get_ticks_msec() - t0))


# Do not join a slow rules worker on the title's main thread. The retired battle cannot publish more results.
func _park_recovery_battle(b) -> void:
	b.park_for_recovery()
	while is_inside_tree() and not quitting and is_instance_valid(b) and b.recovery_worker_active():
		await get_tree().process_frame
	if is_inside_tree() and not quitting and is_instance_valid(b): b.queue_free()


# issue 1519: an older battle still parked (its title was left before it drew) is freed whole now, and the 3D setting
# it saved is the one to give back; returns that setting
func _take_parked(now_3d: bool) -> bool:
	var restore := now_3d
	if _retired != null and is_instance_valid(_retired):
		restore = _retire_3d
		_retired.free()
	_retired = null
	_retire_3d = restore
	return restore


# One painted frame of the title. A headless test stands in its own frame signal (headless never draws, issue 2161).
func _title_drawn() -> Signal:
	return RenderingServer.frame_post_draw


func _free_after_title_draws(b: Node, parts: Dictionary, vp: Viewport, restore_3d: bool) -> void:
	var draws := 0
	while draws < 2:
		await _title_drawn()
		if quitting or not is_instance_valid(b) or _retired != b:
			return   # quit_clean owns the parked battle now
		if is_instance_valid(title) and title.is_inside_tree() and not title.is_queued_for_deletion():
			draws += 1
		else:
			# The player left the title, before or after its first draw. Do not keep the next screen's 3D off
			# (issue 2161: a leave before the first draw used to wait here for ever with 3D still off).
			break
	if not await _free_in_slices(b, parts):
		return   # quit_clean owns the rest of the parked battle now
	_retired = null
	vp.disable_3d = restore_3d


var _retired: Node = null   # parked battle waiting for the title paints, its slices or a close
var _retire_t0 := 0         # when the battle was parked (the leave), for the slices' [main] line
var _retire_3d := false     # the viewport's disable_3d before the park, given back when the parked battle is gone


# Issue 1519: LOAD36's 440 ms detach and the free after it, split across frames behind the painted title. The parked
# battle stays in the tree, switched off (its awaits stop at their next step: battle.gd _left, and _parked in fx.gd,
# board.gd and world.gd), and is freed children first, about RETIRE_BUDGET_US of work a frame, the battle node itself
# last (its _exit_tree still drains its worker tasks). One node's free cannot be split, so a slice ends as soon as it
# has spent the budget. Leaving the title meanwhile frees the rest at once (the next screen needs its 3D back); a close
# hands the rest to quit_clean (returns false then). retire_stats keeps the last battle's numbers.
const RETIRE_BUDGET_US := 6000
var retire_stats := {}


func _free_in_slices(b: Node, parts: Dictionary) -> bool:
	var t_walk := Time.get_ticks_usec()
	var order: Array = [b]   # parents before their children, so taking from the back frees children first
	var i := 0
	while i < order.size():
		order.append_array((order[i] as Node).get_children())   # internal children go with their owner
		i += 1
	parts["battle_walk"] = Time.get_ticks_usec() - t_walk
	var st := {"nodes": order.size(), "freed": 0, "slices": 0, "free_us": 0, "worst_us": 0, "battle_us": 0, "flushed": false}
	retire_stats = st
	while true:
		if quitting or _retired != b or not is_instance_valid(b):
			return false
		var flush := not _title_up()   # the title was left: the next screen needs the 3D back now
		st["flushed"] = st["flushed"] or flush
		var t0 := Time.get_ticks_usec()
		while not order.is_empty():
			var n = order.pop_back()
			# a node moved out of the battle since the walk is no longer the battle's to free
			if is_instance_valid(n) and (n == b or b.is_ancestor_of(n)):
				var tn := Time.get_ticks_usec()
				MESH_RETIRE.detach(n)   # sliced retirement frees meshes before Battle._exit_tree
				(n as Node).free()
				st["freed"] += 1
				if n == b:
					st["battle_us"] = Time.get_ticks_usec() - tn
			if not flush and Time.get_ticks_usec() - t0 >= RETIRE_BUDGET_US:
				break
		var spent := Time.get_ticks_usec() - t0
		st["slices"] += 1
		st["free_us"] += spent
		st["worst_us"] = maxi(int(st["worst_us"]), spent)
		if order.is_empty():
			break
		await get_tree().process_frame
	parts["battle_free"] = st["free_us"]
	parts["battle_slice_worst"] = st["worst_us"]
	print("[main] battle to title: old battle freed in %d slices, %d nodes, freeing %.1f ms in all, longest slice %.1f ms (battle node %.1f ms)%s, done %.1f ms after the leave" % [
		st["slices"], st["freed"], st["free_us"] / 1000.0, st["worst_us"] / 1000.0, st["battle_us"] / 1000.0,
		", the rest at once: the title was left" if st["flushed"] else "", (Time.get_ticks_usec() - _retire_t0) / 1000.0])
	return true


func _title_up() -> bool:
	return title != null and is_instance_valid(title) and title.is_inside_tree() and not title.is_queued_for_deletion()


func retire_pending() -> bool:
	return (_retired != null and is_instance_valid(_retired)) or _stage_slicing


# Issue 1435: how long leaving a battle holds the player: the leave frame itself (the battle is freed at its end, which
# retires any running cut) and the first title frame after it.
func _time_title_return(t_leave: int, parts := {}) -> void:
	# issue 1519: where the time goes, frame by frame: the end of each frame's draw and the start of the next process step
	var marks: Array = []
	# a draw counts as a title frame only with the title in the tree (Fable on PR 1445: show_title may wait on the host read)
	var on_draw := func() -> void: marks.append(["draw" if title != null and is_instance_valid(title) and title.is_inside_tree() else "draw_no_title", Time.get_ticks_usec() - t_leave])
	var on_pre := func() -> void: marks.append(["pre", Time.get_ticks_usec() - t_leave])
	RenderingServer.frame_post_draw.connect(on_draw)
	# Issue 3107: a one-shot that never fired (headless never draws) stayed on RenderingServer until the engine freed it
	# after the GDScript language, and the exit aborted (134). Both lambdas come off below, fired or not.
	RenderingServer.frame_pre_draw.connect(on_pre, CONNECT_ONE_SHOT)
	await get_tree().process_frame
	var t_free := Time.get_ticks_usec()
	marks.append(["step", t_free - t_leave])
	await get_tree().process_frame
	var t_title := Time.get_ticks_usec()
	marks.append(["step", t_title - t_leave])
	# then the rest of the first second, so a cost moved behind the title still shows (worst frame below)
	while Time.get_ticks_usec() - t_leave < 1000000 and not quitting:
		await get_tree().process_frame
		marks.append(["step", Time.get_ticks_usec() - t_leave])
	RenderingServer.frame_post_draw.disconnect(on_draw)
	if RenderingServer.frame_pre_draw.is_connected(on_pre):
		RenderingServer.frame_pre_draw.disconnect(on_pre)
	# issue 1519: the first title frame is the first frame drawn after the leave with the title in the tree (from the leave
	# on, unless the title waited on the host read); before, this line gave the second process step, which also held the
	# battle's free. The worst frame counts every draw.
	var first_draw := -1
	var worst := 0
	var prev := 0
	for m in marks:
		if m[0] == "draw" or m[0] == "draw_no_title":
			if first_draw < 0 and m[0] == "draw":
				first_draw = int(m[1])
			worst = maxi(worst, int(m[1]) - prev)
			prev = int(m[1])
	print("[main] battle to title: leave frame %.1f ms, first title frame %.1f ms after the leave" % [
		float(t_free - t_leave) / 1000.0, float(first_draw if first_draw >= 0 else (t_title - t_leave if not DisplayServer.window_can_draw() else 9999000)) / 1000.0])   # 9999: no draw with the title in its first second
	var bits: Array = []
	for k in parts:
		bits.append("%s %.1f" % [k, float(parts[k]) / 1000.0])
	bits.append("battle exit_tree %.1f" % (float(load("res://scenes/battle/battle.gd").last_exit_us) / 1000.0))
	for m in marks.slice(0, 10):
		bits.append("%s@%.1f" % [m[0], float(m[1]) / 1000.0])
	print("[main] battle to title parts (ms): %s" % ", ".join(bits))
	print("[main] battle to title: worst frame in the first second %.1f ms" % (float(worst) / 1000.0))


# The campaign hands a battle over and gets the result back (README.md). run = the campaign run dictionary, cfg = the
# battle config (rules/API.md new_battle). Hides the campaign's screens while the battle plays.
func start_battle(run: Dictionary, cfg: Dictionary, opts := {}) -> Dictionary:
	if not await battle_parts_ready():
		return _battle_abort()
	var b := _instantiate_battle()
	if b == null:
		return _battle_abort()
	var hidden: Array = []
	if campaign != null:
		for c in campaign.get_children():
			if c is CanvasItem and (c as CanvasItem).visible:
				(c as CanvasItem).visible = false
				hidden.append(c)
			elif c is CanvasLayer and (c as CanvasLayer).visible:
				(c as CanvasLayer).visible = false
				hidden.append(c)
	b.external = true
	b.bot = bot_mode or bool(opts.get("bot", false))
	b.in_campaign = campaign != null
	if run.get("map") is Dictionary:
		b.args["sector_setting"] = load("res://world/world.gd").sector_setting(run)
		b.args["sky_stage"] = run.get("sector", 1)
	b.can_retreat = campaign != null and str(cfg.get("kind", "")) != "boss"
	b.args["quality"] = str(settings["quality"])
	b.args["cinema"] = bool(settings.get("cinema", false))
	b.args["nebula_wake"] = str(PlayerSettings.nebula_wake(settings))
	b.args["taa"] = bool(settings.get("taa", false))
	if player_launch(): b.args["battle_aa"] = str(settings.get("battle_aa", "default"))   # issue 1780: jobs keep the default
	_apply_comfort(b)
	add_child(b)
	_settings_to_battle(b)
	battle = b
	b.start_battle(run, cfg)
	var r: Dictionary = await b.finished
	r["api"] = b.api
	battle = null
	if r.get("result") == "recovery_quit" and b.recovery_worker_active():
		_park_recovery_battle(b)
	else:
		await _rules_worker_done(b)
		if is_instance_valid(b): b.queue_free()
	for c in hidden:
		if is_instance_valid(c):
			c.visible = true
	return r


# The host's recovery route returns to the title without settling or saving an unplayed fight.
func _battle_abort() -> Dictionary:
	if quitting:
		return {"result": "closing"}
	_battle_notice = true
	return {"result": "recovery_quit", "errors": [BATTLE_LOAD_NOTICE]}


# A battle already set up by the campaign host (its rules API, built in battle_setup).
func play_api(a, opts := {}) -> Dictionary:
	LoadClock.mark("handoff")
	if not await battle_parts_ready():
		return _battle_abort()
	LoadClock.mark("scene_ready")
	var keys := {}
	if campaign != null and campaign.C.RUN != null:
		keys["sector_setting"] = load("res://world/world.gd").sector_setting(campaign.C.RUN)
		keys["sky_stage"] = campaign.C.RUN.get("sector", 1)
		keys["stop"] = stop_of(a, campaign.C.RUN)   # issue 1272: rival, boss and wreck-field stops change the sky
		# Issue 1271 (replaces R78 Q18's "fifth run only"): from the fifth run on, the final boss gets dawn.
		# Keep this visual flag out of the rules and saves.
		keys["finale"] = finale_for_runs(int(campaign.C.META.get("stats", {}).get("runs", 0)))
	keys["quality"] = str(settings["quality"])
	keys["cinema"] = bool(settings.get("cinema", false))
	keys["nebula_wake"] = str(PlayerSettings.nebula_wake(settings))
	keys["taa"] = bool(settings.get("taa", false))
	if player_launch(): keys["battle_aa"] = str(settings.get("battle_aa", "default"))   # issue 1780: jobs keep the default
	var b = _battle_node(keys, bot_mode or bool(opts.get("bot", false)))
	if b == null:
		return _battle_abort()
	b.external = true
	b.bot = bot_mode or bool(opts.get("bot", false))
	b.can_retreat = bool(opts.get("can_retreat", false))
	b.in_campaign = true
	if opts.get("on_round") is Callable:
		b.round_status_cb = opts.get("durable_round", Callable())
		b.round_save_cb = opts["on_round"]   # issue 1451: the campaign saves each round start
	_enter_battle(b)
	LoadClock.mark("scene_instanced")
	_settings_to_battle(b)
	battle = b
	if player_path != null:
		player_path.watch_battle(b, a, campaign)
	if b.has_signal("cover_dropped") and not b.cover_dropped.is_connected(_on_battle_cover_dropped): b.cover_dropped.connect(_on_battle_cover_dropped, CONNECT_ONE_SHOT)
	b.begin_with(a)
	var r: Dictionary = await b.finished
	if is_instance_valid(b) and b.has_signal("cover_dropped") and b.cover_dropped.is_connected(_on_battle_cover_dropped): b.cover_dropped.disconnect(_on_battle_cover_dropped)
	_trim_ahead_for_battle()
	close_pause_menu()
	battle = null
	if r.get("result") == "recovery_quit" and b.recovery_worker_active():
		_drop_stage_if(b)
		_park_recovery_battle(b)
	elif b == stage_battle:
		_park_stage(b, {})   # issue 3055: the stage stays; the battle's nodes go in slices behind the campaign screens
	else:
		await _rules_worker_done(b)
		if is_instance_valid(b): b.queue_free()
	return r


# ---------------------------------------------------------------- issue 3055: the battle stage
# Neon's performance moonshot, Bet B (Ryan, Dec 6). The first quick or campaign battle of a session is a fresh scene made
# as the stage (battle.gd stage_mode); leaving it parks the stage and frees that battle's nodes in slices; the next quick
# or campaign battle resets the stage and begins on it, so the environment, lights, camera, effect pools, materials and
# shaders are not made again and the effect warm-up draws only the hulls and factions the stage has not drawn yet
# (issue 3990: fx_stage_warm.gd; nothing at all when the roster is known). A stage made at
# another Graphics or AA setting is dropped for a fresh scene. Off for bot runs, capture jobs and the title's backdrop, or
# with --no-stage or VS_BATTLE_STAGE=0 (the same build's before, for the PC load clock).
var stage_battle: Node = null
var _stage_slice_gen := 0     # bumped when the slices must stop (the next battle takes the stage, or quit)
var _stage_slicing := false   # the last battle's nodes are still being freed behind the title (retire_pending is true)
const STAGE_OFF_ARGS := ["shots", "breach-shots", "move-frames", "f1-trace", "ui-shots", "tree-shots", "torp-shots",
	"sheet-check", "planet-shot", "scenario", "no-stage"]


func _stage_wanted(bot := false) -> bool:
	var env := OS.get_environment("VS_BATTLE_STAGE")
	if bot or bot_mode or env == "0":
		return false
	# headless checks keep the old free-each-battle path unless they ask for the stage (--stage or VS_BATTLE_STAGE=1)
	if DisplayServer.get_name() == "headless" and env != "1" and not args.has("stage"):
		return false
	for k in STAGE_OFF_ARGS:
		if args.has(k):
			return false
	return true


# A battle node with main's keys in its args: the parked stage when it fits these settings, else a fresh scene (made as
# the new stage when one is wanted). Not in the tree yet when fresh; _enter_battle adds it or brings the stage back.
func _battle_node(keys: Dictionary, bot := false) -> Node:
	_sync_ahead_to_ship_view()
	if is_instance_valid(stage_battle):
		var st: Node = stage_battle
		var t := Time.get_ticks_usec()
		var reuse: bool = _stage_wanted(bot) and bool(st.stage_parked) and st.stage_fits(keys) and not st.is_queued_for_deletion()
		if reuse:
			_stage_slice_gen += 1   # the slices stop; reset_encounter frees what they had not reached
			_stage_slicing = false
			reuse = st.reset_encounter()
		if reuse:
			st.args = {}
			st._args()
			st.args.merge(keys, true)
			print("[main] battle stage: battle %d on the kept stage (reset %.1f ms)" % [int(st.stage_battles) + 1, (Time.get_ticks_usec() - t) / 1000.0])
			LoadClock.note("stage", {"battle": int(st.stage_battles) + 1, "reset_ms": snappedf((Time.get_ticks_usec() - t) / 1000.0, 0.1)})
			return st
		print("[main] battle stage: dropped (%s)" % ("it does not fit these settings" if _stage_wanted(bot) else "not wanted for this battle"))
		_drop_stage_if(st)
		if bool(st.stage_parked) and not st.is_queued_for_deletion():
			_free_dropped_stage(st)   # Duet on PR 3079: a few milliseconds a frame, not the whole stage in one frame
		else:
			st.queue_free()
	var b := _instantiate_battle()
	if b == null:
		return null
	_sync_ahead_to_ship_view()
	b.args.merge(keys, true)
	if _stage_wanted(bot) and "stage_mode" in b:
		b.stage_mode = true
		stage_battle = b
		LoadClock.note("stage", {"battle": 1})
	return b


# A parked stage dropped for other settings (or a bot battle) goes as a retired battle does: children first, about
# RETIRE_BUDGET_US a frame, the battle node last. It is hidden, switched off and out of the sky, so nothing draws it
# meanwhile. A close hands the rest to the engine at once.
func _free_dropped_stage(st: Node) -> void:
	var order: Array = [st]
	var i := 0
	while i < order.size():
		order.append_array((order[i] as Node).get_children())   # internal children go with their owner (as _free_in_slices)
		i += 1
	var slices := 0
	while not order.is_empty():
		var t0 := Time.get_ticks_usec()
		while not order.is_empty():
			var n = order.pop_back()
			if is_instance_valid(n) and (n == st or st.is_ancestor_of(n)):
				MESH_RETIRE.detach(n)
				(n as Node).free()
			if Time.get_ticks_usec() - t0 >= RETIRE_BUDGET_US:
				break
		slices += 1
		if order.is_empty():
			break
		await get_tree().process_frame
		if quitting or not is_instance_valid(st):
			if is_instance_valid(st) and not st.is_queued_for_deletion():
				st.queue_free()
			return
	print("[main] battle stage: dropped stage freed in %d slices" % slices)


func _enter_battle(b: Node) -> void:
	_apply_comfort(b) # _ready constructs the world and FX immediately
	if b.get_parent() == null:
		add_child(b)
	else:
		b.unpark_stage()
	if b.get("gfx") is Node: FxAtlasStock.register_fx(b.get("gfx") as Node)


func _drop_stage_if(b: Node) -> void:
	if b == stage_battle:
		stage_battle = null
		_stage_slice_gen += 1
		_stage_slicing = false


# Leaving a battle played on the stage: park it at once (hidden, off, no sky), then free its battle's nodes a few
# milliseconds a frame behind the next screen, as _free_in_slices does for a whole battle, and reset it there.
func _park_stage(b: Node, parts: Dictionary) -> void:
	if b.gfx != null and b.gfx.released:
		_drop_stage_if(b)
		_park_recovery_battle(b)
		return
	var t := Time.get_ticks_usec()
	_retire_t0 = t
	b.park_stage()
	if b.get("gfx") is Node: FxAtlasStock.register_fx(b.get("gfx") as Node)
	if ResourceLoader.has_cached("res://fx/fx_hull.gd"): load("res://fx/fx_hull.gd").prune_dead.call_deferred()
	parts["stage_park"] = Time.get_ticks_usec() - t
	_stage_free_in_slices(b, parts)


func _stage_free_in_slices(b: Node, parts: Dictionary) -> void:
	_stage_slice_gen += 1
	var gen := _stage_slice_gen
	_stage_slicing = true
	# Duet on PR 3079: as _free_after_title_draws, the title paints twice before the first slice
	# A window that cannot draw (headless) never paints the title, so the slices start at once there.
	var draws := 0 if DisplayServer.window_can_draw() else 2
	while draws < 2:
		await _title_drawn()
		if quitting or gen != _stage_slice_gen or not is_instance_valid(b):
			if gen == _stage_slice_gen:
				_stage_slicing = false
			return
		if is_instance_valid(title) and title.is_inside_tree() and not title.is_queued_for_deletion():
			draws += 1
		else:
			break   # the title was left: the slices start now
	var order: Array = b.stage_encounter_nodes()   # parents first, so taking from the back frees children first
	var i := 0
	while i < order.size():
		order.append_array((order[i] as Node).get_children())   # internal children go with their owner (as _free_in_slices)
		i += 1
	var st := {"nodes": order.size(), "freed": 0, "slices": 0, "free_us": 0, "worst_us": 0}
	retire_stats = st
	while not order.is_empty():
		var t0 := Time.get_ticks_usec()
		while not order.is_empty():
			var n = order.pop_back()
			if is_instance_valid(n) and b.is_ancestor_of(n):
				MESH_RETIRE.detach(n)
				(n as Node).free()
				st["freed"] += 1
			if Time.get_ticks_usec() - t0 >= RETIRE_BUDGET_US:
				break
		var spent := Time.get_ticks_usec() - t0
		st["slices"] += 1
		st["free_us"] += spent
		st["worst_us"] = maxi(int(st["worst_us"]), spent)
		if order.is_empty():
			break
		await get_tree().process_frame
		if quitting or gen != _stage_slice_gen or not is_instance_valid(b):
			if gen == _stage_slice_gen:
				_stage_slicing = false   # Duet on PR 3079: a stop here must not leave the title's backdrop waiting
			return   # the next battle took the stage (its reset frees the rest at once), or the game is closing
	var t_reset := Time.get_ticks_usec()
	var ok: bool = b.reset_encounter()
	st["reset_us"] = Time.get_ticks_usec() - t_reset
	if not ok:
		_drop_stage_if(b)
		b.queue_free()
	_stage_slicing = false
	parts["battle_free"] = st["free_us"]
	parts["battle_slice_worst"] = st["worst_us"]
	print("[main] battle stage parked: %d nodes freed in %d slices, %.1f ms in all, longest slice %.1f ms, reset %.1f ms, done %.1f ms after the leave" % [
		st["freed"], st["slices"], st["free_us"] / 1000.0, st["worst_us"] / 1000.0, st["reset_us"] / 1000.0, (Time.get_ticks_usec() - _retire_t0) / 1000.0])


# ---------------------------------------------------------------- bot runs (headless test of whole runs)

func _bot_runs() -> void:
	var n := int(args.get("bot-runs", 10))
	Engine.time_scale = float(args.get("fast", 40.0))
	Engine.max_fps = 0
	var report := {"runs": [], "errors": 0, "softlocks": 0, "started": Time.get_datetime_string_from_system()}
	errlog = ErrCount.new()
	OS.add_logger(errlog)
	var seed0 := int(args.get("seed", 1000))
	# hang guard: a run that takes longer than --run-timeout real seconds (default 600) is reported with where it
	# stood, then the process stops (a stuck rules thread cannot be recovered in place; tmo.bat is the last resort)
	var guard := Timer.new()
	guard.wait_time = 5.0
	add_child(guard)
	guard.timeout.connect(_hang_check.bind(report))
	guard.start()
	for i in n:
		var t0 := Time.get_ticks_msec()
		hang_t0 = t0
		hang_seed = seed0 + i
		var rec = {}
		if has_campaign():
			rec = await _bot_campaign(seed0 + i)
		else:
			rec = await _bot_battle(seed0 + i)
		if not (rec is Dictionary):
			rec = {}
		var ec: Array = errlog.take()
		if int(ec[0]) > 0:
			var el: Array = rec.get("errors", []).duplicate()
			el.append("%d engine or script errors, first: %s" % [int(ec[0]), " | ".join(ec[1])])
			rec["errors"] = el
		if not rec.has("result"):
			rec["result"] = "crashed"
			rec["errors"] = ["the run stopped without a result (script error, see the log)"]
		rec["run"] = i + 1
		rec["seed"] = seed0 + i
		rec["real_s"] = (Time.get_ticks_msec() - t0) / 1000.0
		report["runs"].append(rec)
		report["errors"] += (rec.get("errors", []) as Array).size()
		if str(rec.get("result", "")) == "softlock":
			report["softlocks"] += 1
		print("[botrun] ", JSON.stringify(rec))
	var wins := 0
	var total_s := 0.0
	for r in report["runs"]:
		if str(r.get("result", "")) == "win":
			wins += 1
		total_s += float(r["real_s"])
	report["summary"] = "%d runs, %d wins, %d errors, %d softlocks, %.1f s real time (average %.1f s)" % [n, wins, report["errors"], report["softlocks"], total_s, total_s / maxf(1, n)]
	print("[botrun] SUMMARY ", report["summary"])
	if args.has("report"):
		var f := FileAccess.open(str(args["report"]), FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(report, "  "))
	OS.remove_logger(errlog)
	quit_clean(0 if report["errors"] == 0 and report["softlocks"] == 0 else 1)


var hang_t0 := 0
var hang_seed := 0

func _hang_check(report: Dictionary) -> void:
	var lim := float(args.get("run-timeout", 600))
	if (Time.get_ticks_msec() - hang_t0) / 1000.0 < lim:
		return
	var where := {"seed": hang_seed, "real_s": (Time.get_ticks_msec() - hang_t0) / 1000.0}
	if campaign != null and campaign.get("C") != null:
		var C = campaign.C
		where["page"] = str(C.page.get("kind", "?"))
		where["modal"] = str(C.modal_d.get("kind", "?")) if C.modal_d != null else "none"
		where["battles"] = campaign.get("battles")
		where["in_battle"] = campaign.get("in_battle")
	var b = battle if is_instance_valid(battle) else get_node_or_null("Battle")
	if b != null and b.get("api") != null:
		where["battle"] = {"phase": str(b.api.get("phase")), "round": b.get("V").get("round") if b.get("V") is Dictionary else "?", "busy": b.get("busy"),
			"thinking": b.get("thinking"), "warming": b.get("warming"), "ended": b.get("ended"), "idle_s": Time.get_ticks_msec() / 1000.0 - float(b.get("last_progress"))}
		# Issue 3197: a battle that moved within its own 60 s softlock window was still playing; the run overran the limit
		# (slow), it did not stall. Say which, so a slow run is never read as a hang.
		where["verdict"] = "slow: the battle was still moving" if float(where["battle"]["idle_s"]) < float(b.get("softlock_s")) else "stalled"
	print("[botrun] HANG ", JSON.stringify(where))
	report["errors"] += 1
	print("[botrun] SUMMARY %d runs finished before a hang at seed %d" % [(report["runs"] as Array).size(), hang_seed])
	if args.has("report"):
		report["hang"] = where
		var f := FileAccess.open(str(args["report"]), FileAccess.WRITE)
		if f != null:
			f.store_string(JSON.stringify(report, "  "))
			f.close()
	get_tree().quit(2)


func _bot_battle(seed: int) -> Dictionary:
	if not await battle_parts_ready():
		return _battle_abort()
	var b := _instantiate_battle()
	if b == null:
		return _battle_abort()
	b.external = true
	b.bot = true
	add_child(b)
	b.sfx.set_on(false)
	b.args["seed"] = seed
	battle = b
	b.start_default()
	var r: Dictionary = await b.finished
	var out := {"mode": "battle", "result": r.get("result"), "rounds": r.get("rounds"), "errors": r.get("errors", []), "game_s": r.get("secs"), "pipeline_compiles": r.get("pipeline_compiles", -1), "pace": r.get("pace", {})}
	battle = null
	b.queue_free()
	await get_tree().process_frame
	return out


func _bot_campaign(seed: int) -> Dictionary:
	campaign = load(HOST_SCRIPT).new()
	add_child(campaign)
	campaign.start(self, {"bot": true, "seed": seed, "policy": str(args.get("bot-policy", "smart"))})
	var summary = await campaign.run_over
	campaign.queue_free()
	campaign = null
	await get_tree().process_frame
	var out := {"mode": "campaign"}
	if summary is Dictionary:
		for k in summary:
			out[k] = summary[k]
	if not out.has("errors"):
		out["errors"] = []
	if str(out.get("result", "")) in ["title", "recovery_quit"] and (out["errors"] as Array).is_empty():
		(out["errors"] as Array).append("bot campaign aborted without finishing (%s)" % str(out.get("result", "")))
	return out


# Issue 1271: META stats runs counts the run in progress (campaign.gd newRun adds one at the start, Back from the
# flagship page takes it away), so 5 is the fifth run, as under R78 Q18. Dawn now plays on every run from there.
static func finale_for_runs(runs: int) -> bool:
	return runs >= 5


# Issue 1272: what the backdrop needs to know about this fight stop (visual only; never the rules or saves).
static func stop_of(a, run: Dictionary) -> Dictionary:
	var cfg = a.R.B.get("cfg") if a != null and a.R.B is Dictionary else null
	if not cfg is Dictionary: return {}
	var map: Dictionary = run["map"] if run.get("map") is Dictionary else {}
	return {"kind": str(cfg.get("kind", "")), "fac": str(cfg.get("fac", "")), "sector_fac": str(map.get("fac", "")),
		"node": _id_text(cfg.get("node", "")) + "|" + _id_text(run.get("sector", ""))}


# a saved run reads numbers back as floats: 3 and 3.0 must give the same stop
static func _id_text(v) -> String:
	if v is float and v == floorf(v): return str(int(v))
	return str(v)
