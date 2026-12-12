extends SceneTree
const GUARD = preload("res://tools/ci/check_guard.gd")
# Issue 1518 (Artoo on PR 1445): the game starts reading the battle's sky and sound clips on worker threads when it
# starts. Nothing may wait for one of those reads inside a frame, where a close is not seen, whichever way a battle is
# entered. This checks, through the real parts:
#   1. sound: a battle sound made while its clips are still being read takes no time for them (they join later, a frame
#      at a time), and once read they are all there;
#   2. sky: a battle entered the real way (Main's quick battle) while its sky is still being read (held as reading)
#      waits for it a frame at a time before its board; a window close during that wait is seen at once and stops the
#      build, which never goes on, even once the read is done;
#   3. the campaign's way in (Main.play_api) while the effects script is still being read (held as reading) builds no
#      battle until it is read; a window close during that wait ends it and play_api returns without a battle;
#   4. the same through the campaign host's handoff (campaign_host.gd _play_battle): the close settles nothing, counts no
#      battle and saves nothing, so the run stays at its checkpoint.
const Main := preload("res://main/main.gd")
const BattleScript := preload("res://scenes/battle/battle.gd")
const Sfx := preload("res://audio/sfx.gd")
const SV := preload("res://render/ship_view.gd")
const HOST := preload("res://main/campaign_host.gd")

class Camp extends RefCounted:
	var finished := 0
	var saved_leaves := 0
	var saves := 0
	func set_teaching_tips(_on) -> void: pass
	func can_retreat() -> bool: return false
	func finish_battle(_res, _b) -> void: finished += 1
	func leave_battle_saved() -> void: saved_leaves += 1
	func save_round(_x = null) -> void: saves += 1

class Api extends RefCounted:
	var round_saves := false
	func battle_state() -> Dictionary: return {}

class TestMain extends Main:
	var closed_at := -1

	func quit_clean(code := 0, route := "menu") -> void:
		# the real quit ends the process; this keeps what it does to a loading battle (stop its build) and the flag
		if closed_at < 0:
			closed_at = Time.get_ticks_msec()
		quitting = true
		if battle != null and is_instance_valid(battle) and battle.has_method("stop_build"):
			battle.stop_build()

class LoadProbe extends Main:
	var missing := false
	var launches := 0

	func _ready() -> void:
		args["no-showcase"] = true

	func _battle_packed() -> PackedScene:
		return null if missing else super._battle_packed()

	func quick_battle() -> void:
		launches += 1
		if missing:
			super.quick_battle()


var failures := 0


func _init() -> void:
	GUARD.arm(self, "prefetch_wait_check")
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func check(ok: bool, why: String) -> void:
	if not ok:
		failures += 1
		push_error(why)
	else:
		print("  ok: ", why)


func _load_recovery() -> void:
	root.size = Vector2i(1920, 1080)
	var m := LoadProbe.new()
	root.add_child(m)
	m._host_reading = true
	m.hold_host_read = true
	m.prefetch_limit_ms = 0
	await m.show_title()
	var original := m.title
	check(is_instance_valid(original) and not m.has_campaign(), "a stalled campaign host leaves a usable title")
	m._host_reading = false
	m.hold_host_read = false
	m._fx_reading = true
	m.hold_fx_read = true
	await m.quick_battle_from_title()
	check(m.title == original and m.launches == 0 and original.toast_lbl.text == Main.BATTLE_LOAD_NOTICE,
		"the battle deadline retains the title with a notice")
	var abort := await m.play_api(null)
	check(abort.result == "recovery_quit" and m.battle == null, "a timed out campaign fight returns without settlement")
	# Bot smoke runs must preserve battle load failures as errors rather than silently exiting as title.
	var bot_host := HOST.new()
	bot_host.main = m
	bot_host.bot = true
	bot_host.C = Camp.new()
	bot_host.api_now = Api.new()
	var bot_summary := [{}]
	bot_host.run_over.connect(func(s: Dictionary) -> void: bot_summary[0] = s, CONNECT_ONE_SHOT)
	await bot_host._play_battle()
	check(str(bot_summary[0].get("result", "")) == "recovery_quit"
		and not (bot_summary[0].get("errors", []) as Array).is_empty(),
		"bot smoke run preserves battle load abort errors instead of reporting clean title (%s)" % str(bot_summary[0]))
	bot_host.free()
	m._fx_reading = false
	m._scene_reading = true   # no request exists, so the status is INVALID_RESOURCE
	check(not await m.battle_parts_ready(), "an invalid threaded request fails without a blocking get")
	check(not m._scene_reading, "a terminal threaded failure resets _scene_reading for retry")
	check(await m.battle_parts_ready(), "subsequent retry after terminal scene failure succeeds cleanly")
	# Late host completion clears _host_unavailable and refreshes the title.
	m._host_unavailable = true
	m._host_reading = true
	m.hold_host_read = true
	check(ResourceLoader.load_threaded_request(Main.HOST_SCRIPT) == OK, "requested late host read")
	await m.show_title()
	var stale_title := m.title
	check(is_instance_valid(stale_title) and not m.has_campaign(), "timed-out host initially marks campaign unavailable")
	m.hold_host_read = false
	for _i in 60:
		if not m._host_reading and not m._host_unavailable and m.title != stale_title:
			break
		await process_frame
	check(not m._host_reading and m.has_campaign() and is_instance_valid(m.title) and m.title != stale_title,
		"late host completion clears _host_unavailable and refreshes title")
	original = m.title
	m.missing = true
	check(not await m.battle_parts_ready(), "a null PackedScene is never ready")
	m.quick_battle()
	check(m.title == original and m.battle == null and not original.is_queued_for_deletion(),
		"a null scene at instantiation keeps the previous screen")
	m.missing = false
	m._battle_scene = PackedScene.new()
	check(not await m.battle_parts_ready(), "an empty PackedScene cannot launch")
	m._battle_scene = null
	m.prefetch_limit_ms = 5000
	m._fx_reading = true
	m.hold_fx_read = true
	check(ResourceLoader.load_threaded_request(Main.FX_SCRIPT) == OK, "requested a held read for a pending launch")
	m.quick_battle_from_title()
	await process_frame
	original._settings()
	original._close_settings()
	m.hold_fx_read = false
	check(await m.battle_parts_ready(), "the shared read finishes after the drawer closes")
	await process_frame
	check(m.launches == 1 and m.title == original, "opening and closing Settings cancels the earlier launch")
	await m.quick_battle_from_title()
	check(m.launches == 2, "a fresh click after cancellation still works")
	m.queue_free()
	await process_frame


func _run() -> void:
	if not ProjectSettings.globalize_path("user://").replace("\\", "/").contains("/godot_checks/xdg/"):
		printerr("FAIL: refusing to write settings outside the game check sandbox")
		quit(1)
		return
	await _load_recovery()
	# 0. issue 1518: sfx.gd keeps its own copy of the critical-hit beat (it no longer preloads the effects script)
	check(is_equal_approx(Sfx.CRIT_BEAT, load("res://fx/fx_weapons.gd").CRIT_BEAT), "the sound's critical beat equals the effects' (%.2f s)" % Sfx.CRIT_BEAT)
	# 1. Hold one actual imported request as pending. A fast loader can finish every clip before _ready otherwise.
	Sfx.prefetch()
	var pending_at_start := Sfx._pending.size()
	var held := ""
	for path in Sfx._pending:
		if str(path).begins_with("res://audio/clips/"):
			held = str(path)
			break
	check(held != "", "the audio import supplied a real clip to prefetch")
	Sfx.hold_clip_read = held
	var s = Sfx.new()
	var t0 := Time.get_ticks_usec()
	root.add_child(s)
	var ready_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var late_at_start: int = s._late.size()
	print("  sound: %d reads asked, %d still running when the sound was made, made in %.1f ms" % [pending_at_start, late_at_start, ready_ms])
	var deferred: Array = s._late.filter(func(e): return e[0] == held)
	check(not deferred.is_empty(), "the held clip was deferred when the sound node became ready")
	await process_frame
	check(s._late.any(func(e): return e[0] == held), "the clip stays deferred across frames while its read is pending")
	Sfx.hold_clip_read = ""
	var tw := Time.get_ticks_msec()
	while not s._late.is_empty() and Time.get_ticks_msec() - tw < 20000:
		await process_frame
	check(s._late.is_empty(), "the late clips joined their sets")
	if not deferred.is_empty():
		var cue: String = deferred[0][2]
		var stream = Sfx._streams.get(held)
		check(stream is AudioStream and stream in s.clips.get(cue, []), "the formerly held clip joined its real cue")
	var takes := 0
	for k in s.clips:
		takes += (s.clips[k] as Array).size()
	check(takes > 0, "the clip sets hold their takes (%d)" % takes)
	s.queue_free()
	await process_frame
	# 2. the sky, held as still being read, through Main's quick battle
	var sky := "res://fx/atlases/death/capital/cool_color.png"
	for c in ["res://fx/atlases/death/capital/cool_color.png"]:
		if ResourceLoader.exists(c):
			sky = c
			break
	check(ResourceLoader.exists(sky), "a stand-in sky texture exists (%s)" % sky)
	SV._manifest = {"sky": sky}
	BattleScript.hold_sky = true
	BattleScript.prefetch_sky()
	check(not BattleScript.sky_ready(), "the sky read counts as running")
	var main := TestMain.new()
	main.args["no-tips"] = true
	main.args["no-showcase"] = true
	main.args["battle"] = true
	root.add_child(main)
	await process_frame
	main.quick_battle()   # the real entry point
	var b = main.battle
	for i in 5:
		await process_frame
	check(b != null and is_instance_valid(b) and str(b.load_phase) == "start" and b.begin_us.is_empty(), "the battle waits for its sky before its board (phase %s)" % (str(b.load_phase) if b != null else "-"))
	var t_close := Time.get_ticks_msec()
	main._notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	check(main.closed_at >= 0 and main.closed_at - t_close < 100, "the window close ran at once during the wait")
	BattleScript.hold_sky = false
	for i in 5:
		await process_frame
	check(is_instance_valid(b) and b.begin_us.is_empty() and (b.V as Dictionary).is_empty(), "the stopped build never went on, even once the sky was read")
	BattleScript.drop_sky_pending()
	SV._manifest = null
	# 3. the campaign's way in, with the effects script held as being read
	main.quitting = false
	main.closed_at = -1
	main.battle = null
	check(ResourceLoader.load_threaded_request(Main.FX_SCRIPT) == OK, "the effects script read was asked for")
	main._fx_reading = true
	main.hold_fx_read = true
	var got := [null]
	var go := func() -> void: got[0] = await main.play_api(null)
	go.call()
	for i in 5:
		await process_frame
	check(got[0] == null and main.battle == null, "play_api builds no battle while the effects script is being read")
	var t_c2 := Time.get_ticks_msec()
	main._notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	await process_frame
	await process_frame
	check(main.closed_at >= 0 and main.closed_at - t_c2 < 100, "the window close ran at once during that wait")
	check(got[0] is Dictionary and str(got[0].get("result", "")) == "closing" and main.battle == null, "play_api ended without a battle, as closing (not a result)")
	# 4. through the campaign host
	main.quitting = false
	main.closed_at = -1
	var h = HOST.new()
	h.main = main
	h.C = Camp.new()
	h.api_now = Api.new()
	main.add_child(h)
	var battles0: int = h.battles
	var done := [false]
	var go2 := func() -> void:
		await h._play_battle()
		done[0] = true
	go2.call()
	for i in 5:
		await process_frame
	check(not done[0] and main.battle == null, "the host's battle waits, no battle built")
	main._notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	await process_frame
	await process_frame
	check(done[0], "the host's handoff ended with the close")
	check(h.C.finished == 0 and h.C.saved_leaves == 0 and h.C.saves == 0, "nothing settled or saved (finish %d, saved leave %d, saves %d)" % [h.C.finished, h.C.saved_leaves, h.C.saves])
	check(h.battles == battles0 and h.errors.is_empty(), "no battle counted (%d) and no error" % h.battles)
	# 5. the title waits for the launch's campaign host read a frame at a time, and a close meanwhile shows nothing
	main.quitting = false
	main.closed_at = -1
	main._host_reading = true
	main.hold_host_read = true
	main.show_title()
	for i in 5:
		await process_frame
	check(main.title == null, "no title while the campaign host is being read")
	var t_c3 := Time.get_ticks_msec()
	main._notification(Node.NOTIFICATION_WM_CLOSE_REQUEST)
	check(main.closed_at >= 0 and main.closed_at - t_c3 < 100, "the window close ran at once during the title's wait")
	main.hold_host_read = false
	for i in 3:
		await process_frame
	check(main.title == null, "the closed game never built the title")
	main.quitting = false
	main._host_reading = true
	main.show_title()
	await process_frame
	await process_frame
	check(main.title != null and is_instance_valid(main.title), "once read, the title is built")
	main.hold_fx_read = false
	if main._fx_reading:
		ResourceLoader.load_threaded_get(Main.FX_SCRIPT)
		main._fx_reading = false
	main.queue_free()
	await process_frame
	if failures == 0:
		print("PASS: prefetch_wait_check")
		quit(0)
	else:
		printerr("FAIL: prefetch_wait_check (%d)" % failures)
		quit(1)
