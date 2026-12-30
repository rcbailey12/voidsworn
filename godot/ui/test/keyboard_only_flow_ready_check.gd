extends SceneTree
## Ready-to-drop headless check: full zero-mouse keyboard-only play loop.
## Drives focus chains, Tab/Shift+Tab, Arrow, Enter, Esc, PageUp/PageDown, Home/End,
## and hotkeys (1..5, Numpad 1..5, C) with ZERO mouse events across:
##   Title -> New Run (Admiral Desk + Run Options + Aspect) -> Campaign Map
##   -> Stop Card / Dossier (#5154) -> Shipyard -> Pause Menu / Help -> Career History (#5106).
##
## Drop-in target: godot/ui/test/keyboard_only_flow_ready_check.gd
## Run: godot --headless --path godot --script res://ui/test/keyboard_only_flow_ready_check.gd

const CheckGuard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const Shipyard := preload("res://ui/campaign/shipyard.gd")
const Map3D := preload("res://ui/campaign/map3d.gd")
const Title := preload("res://main/title.gd")
const PauseMenu := preload("res://ui/pause_menu.gd")
const Story := preload("res://story/story.gd")
const Career := preload("res://story/career.gd")
const CareerScreen := preload("res://ui/career/career_screen.gd")
const ModalFocus := preload("res://ui/theme/modal_focus.gd")
const KeyBindings := preload("res://ui/theme/key_bindings.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const VIEW_SIZE: Vector2i = Vector2i(1920, 1080)


class _ErrorCapture extends Logger:
	var lines: Array[String] = []

	func _log_error(fn: String, file: String, line: int, code: String, rationale: String,
			_editor_notify: bool, error_type: int, _bt: Array[ScriptBacktrace]) -> void:
		if error_type == ERROR_TYPE_WARNING:
			return
		var msg: String = rationale if rationale != "" else code
		if msg.contains("placeholder hull:") or msg.contains("Failed to read the root certificate store."):
			return
		lines.append("%s (%s:%d): %s" % [fn, file, line, msg])


class _FakeSound extends Node:
	var heard: Array[String] = []

	func play(cue: String, _opts: Dictionary = {}) -> void:
		heard.append(cue)


class _TestHost extends Node:
	var settings: Dictionary = {
		"volume": 0.8, "sound": true, "reduce_flashing": false, "shake": 1.0, "speed": 1.0,
		"tips": true, "fullscreen": false, "quality": "low", "ai": "standard", "follow": true,
		"music": false, "music_volume": 0.7, "cine": "key", "brisk_camera": false,
		"movement": "cinematic", "taa": false, "ui_scale": 1.0, "reduce_motion": true,
	}
	var args: Dictionary = {}
	var saves: int = 0
	var runs: Array[Dictionary] = []

	func has_campaign() -> bool:
		return true

	func campaign_has_save() -> bool:
		return false

	func world_bc7_available() -> bool:
		return false

	func _note_up() -> bool:
		return false

	func save_settings() -> void:
		saves += 1
		UiScale.set_player(float(settings.get("ui_scale", 1.0)))

	func apply_volumes() -> void:
		pass

	func new_run(opts: Dictionary = {}) -> void:
		runs.append(opts)

	func quick_battle_from_title() -> void:
		pass

	func quit_clean(_code: int = 0) -> void:
		pass


class _IsolatedTitle extends Title:
	func _save_summary() -> Dictionary:
		return {"has_run": false, "brokenRun": false, "preview": "", "used_backup": false, "playtest": true}


var _errors: _ErrorCapture = _ErrorCapture.new()
var _scratch: String = ""
var _saved_prefs_path: String = ""
var _saved_ui_scale: float = 1.0
var _saved_sound: Node = null
var _saved_rm: Variant = null
var _checks: int = 0
var _fails: int = 0


func _init() -> void:
	OS.add_logger(_errors)
	_saved_prefs_path = CampaignUI.prefs_path
	_saved_ui_scale = UiScale.player
	_saved_sound = Kit.sound
	_saved_rm = T3.force_reduce_motion
	CheckGuard.arm(self, "keyboard_only_flow_ready_check", 180.0)
	_run.call_deferred()


func _finalize() -> void:
	_restore_globals()
	ModalFocus.clear_static()
	T3.clear_static()
	StaticCaches.clear_all()
	_remove_tree(_scratch)


func _restore_globals() -> void:
	CampaignUI.prefs_path = _saved_prefs_path
	UiScale.set_player(_saved_ui_scale)
	Kit.sound = _saved_sound
	T3.force_reduce_motion = _saved_rm
	paused = false
	KeyBindings.reset_all()


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_fails += 1
		if _fails <= 60:
			printerr("FAIL: " + what)


func _frames(n: int = 3) -> void:
	for _i: int in n:
		await process_frame


func _make_scratch() -> String:
	var base: String = OS.get_environment("TEMP") if OS.has_environment("TEMP") else "/tmp"
	if base.is_empty():
		base = OS.get_environment("TMPDIR") if OS.has_environment("TMPDIR") else "/tmp"
	var dir: String = base.path_join("voidsworn_kb_flow_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
	DirAccess.make_dir_recursive_absolute(dir)
	return dir


func _remove_tree(path: String) -> void:
	if path.is_empty() or not DirAccess.dir_exists_absolute(path):
		return
	var da: DirAccess = DirAccess.open(path)
	if da == null:
		return
	da.list_dir_begin()
	var entry: String = da.get_next()
	while entry != "":
		if entry != "." and entry != "..":
			var child: String = path.path_join(entry)
			if da.current_is_dir():
				_remove_tree(child)
			else:
				DirAccess.remove_absolute(child)
		entry = da.get_next()
	da.list_dir_end()
	DirAccess.remove_absolute(path)


func _tap_action(action_name: String, settle: int = 3) -> void:
	for down: bool in [true, false]:
		var ev: InputEventAction = InputEventAction.new()
		ev.action = action_name
		ev.pressed = down
		root.push_input(ev)
		await process_frame
	await _frames(settle)


func _tap_key(code: Key, ctrl: bool = false, alt: bool = false, meta: bool = false, echo: bool = false, settle: int = 3) -> void:
	var down: InputEventKey = InputEventKey.new()
	down.keycode = code
	down.physical_keycode = code
	down.unicode = 32 if code == KEY_SPACE else 0
	down.pressed = true
	down.ctrl_pressed = ctrl
	down.alt_pressed = alt
	down.meta_pressed = meta
	down.echo = echo
	root.push_input(down)
	await process_frame
	var up: InputEventKey = InputEventKey.new()
	up.keycode = code
	up.physical_keycode = code
	up.pressed = false
	up.ctrl_pressed = ctrl
	up.alt_pressed = alt
	up.meta_pressed = meta
	root.push_input(up)
	await process_frame
	await _frames(settle)


func _live_shipyard(ui: CampaignUI) -> Shipyard:
	for ch: Node in ui.page_box.get_children():
		if not ch.is_queued_for_deletion() and ch is Shipyard:
			return ch as Shipyard
	return null


func _detail_of(btn: Button) -> Control:
	var parent_n: Node = btn.get_parent()
	if parent_n == null:
		return null
	var next_idx: int = btn.get_index() + 1
	if next_idx >= parent_n.get_child_count():
		return null
	var clip: Node = parent_n.get_child(next_idx)
	if clip.get_child_count() == 0:
		return null
	return clip.get_child(0) as Control


func _run() -> void:
	_scratch = _make_scratch()
	var prefs_file: String = _scratch.path_join("campaign_map.json")
	var pf: FileAccess = FileAccess.open(prefs_file, FileAccess.WRITE)
	if pf != null:
		pf.store_string(JSON.stringify({"quality": "low", "fleet_hidden": false}))
		pf.close()
	CampaignUI.prefs_path = prefs_file
	T3.force_reduce_motion = true

	root.content_scale_size = Vector2i.ZERO
	root.size = VIEW_SIZE
	UiScale.set_player(1.0)
	KeyBindings.ensure_defaults()

	var snd: _FakeSound = _FakeSound.new()
	root.add_child(snd)
	Kit.sound = snd
	var host: _TestHost = _TestHost.new()
	host.name = "Main"
	root.add_child(host)
	await _frames(2)

	# 1. Title screen keyboard-only loop.
	await _stage_title(host, snd)

	# 2-5. Shared live Campaign + Story + CampaignUI for New Run -> Map/StopCard/Dossier -> Shipyard -> Pause/Help.
	var c: Campaign = Campaign.new()
	var err: String = c.load_tables()
	_check(err == "", "campaign tables load (%s)" % err)
	if err != "":
		_teardown_and_quit(host, snd)
		return
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	c.save_path = _scratch.path_join("voidsworn_campaign.json")
	c.rng.rnd_seed(515402)
	c.META = c.migrateMeta(c.defaultMeta())

	var story: Story = Story.new()
	story.name = "Story"
	story.C = c
	story.career.persist = false
	story.career.save_path = _scratch.path_join("voidsworn_career.json")
	root.add_child(story)

	var ui: CampaignUI = CampaignUI.new()
	ui.use_3d_map = true
	root.add_child(ui)
	ui.bind(c)
	ui.teaching.disabled = true
	await _frames(3)

	await _stage_new_run_and_aspect(c, ui)
	await _stage_map_stop_card_and_dossier(c, ui)
	await _stage_shipyard(c, ui)
	await _stage_pause_menu_and_help(host, c, ui)
	await _stage_career_history(story)

	ui.queue_free()
	story.queue_free()
	await _frames(5)
	_teardown_and_quit(host, snd)


func _teardown_and_quit(host: Node, snd: Node) -> void:
	if is_instance_valid(host):
		host.queue_free()
	if is_instance_valid(snd):
		snd.queue_free()
	await _frames(4)
	_restore_globals()
	ModalFocus.clear_static()
	T3.clear_static()
	StaticCaches.clear_all()
	_remove_tree(_scratch)
	_check(_errors.lines.is_empty(),
		"zero engine errors across keyboard-only flow (%d: %s)" % [_errors.lines.size(), "; ".join(_errors.lines.slice(0, 4))])
	OS.remove_logger(_errors)
	print("keyboard_only_flow_ready_check: %d checks, %d failed" % [_checks, _fails])
	quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------- Stage 1: Title

func _stage_title(host: _TestHost, snd: _FakeSound) -> void:
	var t: _IsolatedTitle = _IsolatedTitle.new()
	t.main = host
	root.add_child(t)
	await _frames(4)

	var fo: Control = root.gui_get_focus_owner()
	_check(fo is Button and (fo as Button).text == "New run",
		"title: initial keyboard focus starts on New run (got %s)" % (str(fo.name) if fo != null else "null"))

	# Arrow and Tab traversal through menu without dropping focus.
	var visited_labels: Array[String] = []
	for _i: int in 6:
		await _tap_action("ui_down", 2)
		fo = root.gui_get_focus_owner()
		if fo is Button and t.menu.is_ancestor_of(fo):
			visited_labels.append((fo as Button).text)
	_check(visited_labels.size() >= 4, "title: ui_down navigates menu links cleanly (%s)" % str(visited_labels))

	await _tap_action("ui_focus_prev", 2)
	fo = root.gui_get_focus_owner()
	_check(fo != null and t.menu.is_ancestor_of(fo), "title: Shift+Tab stays inside title menu")

	# Navigate by keyboard arrows to Settings and press Enter.
	var found_settings: bool = await _focus_title_entry(t, "Settings")
	_check(found_settings, "title: keyboard navigation reaches Settings link")
	if found_settings:
		await _tap_action("ui_accept", 5)
		_check(t.settings_panel != null and is_instance_valid(t.settings_panel),
			"title: ui_accept opens Settings drawer")
		if is_instance_valid(t.settings_panel):
			var escaped: Array[String] = []
			for _i: int in 10:
				await _tap_action("ui_focus_next", 1)
				var cur: Control = root.gui_get_focus_owner()
				if cur == null or not t.settings_panel.is_ancestor_of(cur):
					escaped.append(str(cur.name) if cur != null else "null")
			for _i: int in 4:
				await _tap_action("ui_focus_prev", 1)
				var cur2: Control = root.gui_get_focus_owner()
				if cur2 == null or not t.settings_panel.is_ancestor_of(cur2):
					escaped.append(str(cur2.name) if cur2 != null else "null")
			_check(escaped.is_empty(), "title Settings: Tab and Shift+Tab remain trapped inside drawer (%s)" % str(escaped))

			# Cycle UI scale via keyboard Enter and verify focus remains on ui_scale row.
			var scale_btn: Control = _find_setting_control(t.settings_panel, "ui_scale")
			_check(scale_btn != null, "title Settings: ui_scale control present")
			if scale_btn != null:
				scale_btn.grab_focus()
				await _frames(2)
				await _tap_action("ui_accept", 5)
				var after_scale: Control = root.gui_get_focus_owner()
				_check(after_scale != null and str(after_scale.get_meta("setting_key", "")) == "ui_scale",
					"title Settings: ui_scale keeps keyboard focus through rebuild")
				for _step: int in 6:
					if is_equal_approx(float(host.settings.get("ui_scale", 1.0)), 1.0):
						break
					await _tap_action("ui_accept", 5)
				_check(is_equal_approx(float(host.settings.get("ui_scale", 0.0)), 1.0),
					"title Settings: ui_scale cycles cleanly back to 1.0")

			var saves_before: int = host.saves
			snd.heard.clear()
			await _tap_key(KEY_ESCAPE, false, false, false, false, 4)
			_check(t.settings_panel == null and host.saves == saves_before + 1 and snd.heard.has("ui_cancel"),
				"title Settings: Esc closes drawer, saves settings, and plays back cue")
			var restored: Control = root.gui_get_focus_owner()
			_check(restored != null and t.menu.is_ancestor_of(restored),
				"title Settings: Esc restores keyboard focus to title menu")

	# Open Credits via keyboard, page-scroll, and close with Esc.
	var found_credits: bool = await _focus_title_entry(t, "Credits")
	_check(found_credits, "title: keyboard navigation reaches Credits link")
	if found_credits:
		await _tap_action("ui_accept", 4)
		_check(t.credits_panel != null and is_instance_valid(t.credits_panel),
			"title: ui_accept opens Credits drawer")
		await _tap_key(KEY_PAGEDOWN, false, false, false, false, 2)
		await _tap_key(KEY_PAGEUP, false, false, false, false, 2)
		await _tap_key(KEY_ESCAPE, false, false, false, false, 4)
		_check(t.credits_panel == null, "title Credits: Esc closes drawer")
		var back_menu: Control = root.gui_get_focus_owner()
		_check(back_menu != null and t.menu.is_ancestor_of(back_menu),
			"title Credits: Esc restores keyboard focus to title menu")

	# Navigate back to New run and press Enter.
	var found_new: bool = await _focus_title_entry(t, "New run")
	_check(found_new, "title: keyboard navigation returns to New run")
	if found_new:
		await _tap_action("ui_accept", 3)
		_check(host.runs.size() == 1, "title: ui_accept on New run launches campaign entry")

	t.queue_free()
	await _frames(4)


func _focus_title_entry(t: Title, target_text: String) -> bool:
	var fo: Control = root.gui_get_focus_owner()
	if fo is Button and (fo as Button).text == target_text:
		return true
	for action_name: String in ["ui_down", "ui_up"]:
		for _step: int in 14:
			await _tap_action(action_name, 1)
			var cur: Control = root.gui_get_focus_owner()
			if cur is Button and (cur as Button).text == target_text:
				return true
	return false


func _find_setting_control(panel: Control, key: String) -> Control:
	for node: Node in panel.find_children("*", "Control", true, false):
		var ctrl: Control = node as Control
		if ctrl != null and str(ctrl.get_meta("setting_key", "")) == key:
			return ctrl
	return null


# ---------------------------------------------------------------- Stage 2: New Run & Aspect

func _stage_new_run_and_aspect(c: Campaign, ui: CampaignUI) -> void:
	c.act("newRunScreen")
	await _frames(5)
	_check(str(c.page.get("kind", "")) == "admiral", "new run: Admiral Desk opens")

	# Switch faction via keyboard Enter on a faction crest tab and return to Sunward.
	var hull_tab: Control = _find_press_action(ui.page_box, "pickFaction", "hullbreakers")
	_check(hull_tab != null, "new run: Hullbreakers faction tab present")
	if hull_tab != null:
		hull_tab.grab_focus()
		await _frames(2)
		await _tap_action("ui_accept", 4)
		_check(str(c.picked_faction) == "hullbreakers", "new run: ui_accept switches to Hullbreakers")
	var sun_tab: Control = _find_press_action(ui.page_box, "pickFaction", "sunward")
	if sun_tab != null:
		sun_tab.grab_focus()
		await _frames(2)
		await _tap_action("ui_accept", 4)
		_check(str(c.picked_faction) == "sunward", "new run: ui_accept returns to Sunward")

	# Run Options drawer focus trap, toggle retention, and Esc focus restoration.
	var ro_btn: Control = ui.page_box.find_child("RunOptionsButton", true, false) as Control
	_check(ro_btn != null, "new run: RunOptionsButton present")
	if ro_btn != null:
		ro_btn.grab_focus()
		await _frames(2)
		await _tap_action("ui_accept", 4)
		var dr: Control = ui.page_box.find_child("RunOptionsDrawer", true, false) as Control
		var fo: Control = root.gui_get_focus_owner()
		_check(ui.desk_opts_open and dr != null and fo != null and dr.is_ancestor_of(fo),
			"new run: ui_accept opens RunOptionsDrawer with focus trapped inside")
		var escaped: Array[String] = []
		for _i: int in 10:
			await _tap_action("ui_focus_next", 1)
			dr = ui.page_box.find_child("RunOptionsDrawer", true, false) as Control
			fo = root.gui_get_focus_owner()
			if dr == null or fo == null or not dr.is_ancestor_of(fo):
				escaped.append(str(fo.name) if fo != null else "null")
		for _i: int in 4:
			await _tap_action("ui_focus_prev", 1)
			dr = ui.page_box.find_child("RunOptionsDrawer", true, false) as Control
			fo = root.gui_get_focus_owner()
			if dr == null or fo == null or not dr.is_ancestor_of(fo):
				escaped.append(str(fo.name) if fo != null else "null")
		_check(escaped.is_empty(), "new run: Tab and Shift+Tab stay inside RunOptionsDrawer (%s)" % str(escaped))

		var trial: Control = ui.page_box.find_child("MapTrialToggle", true, false) as Control
		if trial != null:
			var before_trial: bool = bool(c.map_trial_choice)
			trial.grab_focus()
			await _frames(2)
			await _tap_action("ui_accept", 4)
			fo = root.gui_get_focus_owner()
			_check(bool(c.map_trial_choice) != before_trial and fo != null and str(fo.name) == "MapTrialToggle",
				"new run: MapTrialToggle flips via Enter and keeps focus across redraw")
			await _tap_action("ui_accept", 4)

		await _tap_key(KEY_ESCAPE, false, false, false, false, 4)
		fo = root.gui_get_focus_owner()
		_check(not ui.desk_opts_open and str(c.page.get("kind", "")) == "admiral"
			and fo != null and str(fo.name) == "RunOptionsButton",
			"new run: Esc closes RunOptionsDrawer and restores focus to RunOptionsButton")

	# Launch to Flagship Aspect page, verify Esc returns to Admiral Desk without reroll, then re-launch.
	var launch_btn: Button = ui.page_box.find_child("LaunchButton", true, false) as Button
	_check(launch_btn != null and not launch_btn.disabled, "new run: LaunchButton ready")
	if launch_btn != null:
		launch_btn.grab_focus()
		await _frames(2)
		await _tap_action("ui_accept", 4)
	_check(str(c.page.get("kind", "")) == "aspect", "new run: LaunchButton opens flagship Aspect page")

	await _tap_key(KEY_ESCAPE, false, false, false, false, 4)
	_check(str(c.page.get("kind", "")) == "admiral" and c.RUN == null,
		"aspect: Esc returns to Admiral Desk without committing run")

	launch_btn = ui.page_box.find_child("LaunchButton", true, false) as Button
	if launch_btn != null:
		launch_btn.grab_focus()
		await _frames(2)
		await _tap_action("ui_accept", 4)
	_check(str(c.page.get("kind", "")) == "aspect" and ui._aspect_cards.size() >= 3,
		"aspect: re-launch reaches Aspect page with >= 3 offers")

	# Pick aspect card via keyboard ui_accept and confirm launch.
	var aspect_go: Button = ui.page_box.find_child("LaunchButton", true, false) as Button
	_check(aspect_go != null and aspect_go.disabled, "aspect: LaunchButton starts disabled before loadout pick")
	if ui._aspect_cards.size() >= 2:
		var card_pair: Array = ui._aspect_cards[0] as Array
		var card_node: Control = card_pair[0] as Control
		var want_id: String = str(card_pair[1])
		var pick_btn: Button = card_node.find_child("PickRefit_" + want_id, true, false) as Button
		_check(pick_btn != null, "aspect: PickRefit button present for keyboard pick")
		if pick_btn != null:
			pick_btn.grab_focus()
			await _frames(2)
			await _tap_action("ui_accept", 4)
			var fo_pick: Control = root.gui_get_focus_owner()
			var live_pair: Array = ui._aspect_cards[0] as Array
			var live_card: Control = live_pair[0] as Control
			_check(ui.aspect_pick == want_id and fo_pick != null and live_card.is_ancestor_of(fo_pick),
				"aspect: ui_accept selects loadout and keeps focus on chosen card")
			aspect_go = ui.page_box.find_child("LaunchButton", true, false) as Button
			_check(aspect_go != null and not aspect_go.disabled, "aspect: LaunchButton enables after pick")
			if aspect_go != null:
				aspect_go.grab_focus()
				await _frames(2)
				await _tap_action("ui_accept", 5)

	# Dismiss opening sector/story modal(s) strictly by keyboard (1 selects event option, Enter confirms).
	for _i: int in 10:
		if c.modal_d == null:
			break
		var mk: String = str((c.modal_d as Dictionary).get("kind", ""))
		if mk == "event":
			await _tap_key(KEY_1, false, false, false, false, 2)
		await _tap_key(KEY_ENTER, false, false, false, false, 3)
	_check(str(c.page.get("kind", "")) == "map" and c.modal_d == null,
		"aspect -> map: keyboard keys clear opening modals and reaches live map")
	await _settle_map3d(ui)


func _find_press_action(host: Node, act: String, arg: String) -> Control:
	for node: Node in host.find_children("*", "Control", true, false):
		var ctrl: Control = node as Control
		if ctrl != null and not ctrl.is_queued_for_deletion() \
				and str(ctrl.get_meta("press_act", "")) == act and str(ctrl.get_meta("press_arg", "")) == arg:
			return ctrl
	return null


func _settle_map3d(ui: CampaignUI) -> void:
	var chart: Map3D = ui.map3d as Map3D
	if chart == null:
		return
	var deadline: int = Time.get_ticks_msec() + 60000
	while chart.loading and Time.get_ticks_msec() < deadline:
		await process_frame
	if chart._arrival_tween != null:
		chart._arrival_tween.kill()
	chart._cam_focus = Vector3.ZERO
	chart._cam_zoom = 1.0
	chart._live_frame(0.5)
	await _frames(4)


# ---------------------------------------------------------------- Stage 3: Map, Stop Card & Dossier (#5154)

func _stage_map_stop_card_and_dossier(c: Campaign, ui: CampaignUI) -> void:
	var run: Dictionary = c.RUN as Dictionary
	var map_d: Dictionary = run["map"] as Dictionary
	var cols: Array = map_d["cols"] as Array
	var edges: Array = map_d["edges"] as Array

	# Advance past single-node col 0 if needed so at least 2 routes are selectable.
	if c.availableNodes().size() < 2:
		var first_col: Array = cols[0] as Array
		var start_node: Dictionary = first_col[0] as Dictionary
		var start_id: String = str(start_node["id"])
		start_node["done"] = true
		run["pos"] = start_id
		run["curNode"] = null
		if c.availableNodes().size() < 2 and cols.size() > 1:
			var col1: Array = cols[1] as Array
			for cand_v: Variant in col1:
				var cand: Dictionary = cand_v as Dictionary
				var cid: String = str(cand["id"])
				if not c.availableNodes().has(cid):
					edges.append([start_id, cid])
				if c.availableNodes().size() >= 2:
					break

	# Stage confirmed living Hunter with scars so HunterStrip, Dossier, and StopCard are active (#5154).
	var hunter: Dictionary = c.ensureHunter() as Dictionary
	hunter["met"] = 0
	hunter["dead"] = false
	hunter["scars"] = 1
	hunter["scarKinds"] = ["cut"]
	run["hunterStrike"] = true
	c.mapScreen()
	ui.render()
	await _settle_map3d(ui)

	var chart: Map3D = ui.map3d as Map3D
	_check(not chart.loading and ui._routes.size() >= 2,
		"map: 3D chart settled with >= 2 available routes (%d)" % ui._routes.size())

	var snap_before: String = JSON.stringify([c.RUN, c.META]) + "|" + str(c.rng.rng_s)

	# Arrow-key stop navigation on Map3D opens StopCard for distant or confirmed Hunter stop.
	var opened_card: bool = false
	var card_inside_view: bool = false
	var kb_steps: int = maxi(4, chart._kb_order.size() + 2)
	for _step: int in kb_steps:
		await _tap_key(KEY_RIGHT, false, false, false, false, 2)
		chart._update_card()
		if chart.card.visible and chart.card_box.get_child_count() == 1:
			opened_card = true
			var card_r: Rect2 = Rect2(chart.card.position, chart.card.size)
			var view_r: Rect2 = Rect2(Vector2.ZERO, Vector2(VIEW_SIZE))
			card_inside_view = view_r.grow(1.5).encloses(card_r) and card_r.position.x >= float(ui.px(CampaignUI.COL_W)) - 1.5
			break
	_check(chart._hot_by_key and opened_card and card_inside_view,
		"map StopCard: Arrow key navigation opens StopCard inside viewport clear of rail")
	await _tap_key(KEY_LEFT, false, false, false, false, 2)
	await _tap_key(KEY_HOME, false, false, false, false, 2)

	# Number keys 2 and 1 switch picked route and clear keyboard preview.
	var r0_id: String = str((ui._routes[0] as Dictionary)["id"])
	var r1_id: String = str((ui._routes[1] as Dictionary)["id"])
	await _tap_key(KEY_2, false, false, false, false, 4)
	_check(ui.picked == r1_id and not chart._hot_by_key,
		"map: KEY_2 picks route 2 and clears map keyboard preview (got %s, want %s)" % [ui.picked, r1_id])
	await _tap_key(KEY_1, false, false, false, false, 4)
	_check(ui.picked == r0_id, "map: KEY_1 picks route 1 (got %s, want %s)" % [ui.picked, r0_id])

	# #5154 HunterStrip Dossier keyboard activation (Enter and ui_accept), focus trap, and Esc restore.
	var strip: Control = ui._rail_host.find_child("HunterStrip", true, false) as Control
	var dossier_btn: Button = strip.find_child("Dossier", true, false) as Button if strip != null else null
	var portrait: Control = strip.find_child("HunterPortrait", true, false) as Control if strip != null else null
	_check(strip != null and dossier_btn != null and portrait != null and portrait.is_visible_in_tree(),
		"map #5154: HunterStrip shows scarred portrait and Dossier button")
	if dossier_btn != null:
		dossier_btn.grab_focus()
		await _frames(2)
		await _tap_key(KEY_ENTER, false, false, false, false, 4)
		_check(ui._overlay == "dossier" and is_instance_valid(ui._map_overlay_panel) and not chart._flying,
			"map #5154: Enter on Dossier opens overlay without triggering map jump")
		if is_instance_valid(ui._map_overlay_panel):
			var dos_escaped: Array[String] = []
			for _i: int in 6:
				await _tap_action("ui_focus_next", 1)
				var cur: Control = root.gui_get_focus_owner()
				if cur == null or not ui._map_overlay_panel.is_ancestor_of(cur):
					dos_escaped.append(str(cur.name) if cur != null else "null")
			for _i: int in 3:
				await _tap_action("ui_focus_prev", 1)
				var cur2: Control = root.gui_get_focus_owner()
				if cur2 == null or not ui._map_overlay_panel.is_ancestor_of(cur2):
					dos_escaped.append(str(cur2.name) if cur2 != null else "null")
			_check(dos_escaped.is_empty(),
				"map #5154 Dossier: Tab and Shift+Tab stay trapped inside Dossier (%s)" % str(dos_escaped))
		await _tap_key(KEY_ESCAPE, false, false, false, false, 4)
		var dos_back: Button = ui._rail_host.find_child("Dossier", true, false) as Button
		_check(ui._overlay == "" and root.gui_get_focus_owner() == dos_back,
			"map #5154: Esc closes Dossier and restores focus to Dossier button")

		# Second open via ui_accept action.
		if dos_back != null:
			await _tap_action("ui_accept", 4)
			_check(ui._overlay == "dossier" and not chart._flying,
				"map #5154: ui_accept opens Dossier overlay cleanly")
			await _tap_key(KEY_ESCAPE, false, false, false, false, 4)
			_check(ui._overlay == "", "map #5154: Esc closes second Dossier cleanly")

	# Map Key and Route Details keyboard open & Esc close.
	var map_key_btn: Button = ui.page_box.find_child("MapKey", true, false) as Button
	_check(map_key_btn != null, "map: MapKey button present")
	if map_key_btn != null:
		map_key_btn.grab_focus()
		await _frames(2)
		await _tap_action("ui_accept", 4)
		_check(ui._overlay == "key", "map: ui_accept on MapKey opens Map Key overlay")
		await _tap_key(KEY_ESCAPE, false, false, false, false, 4)
		_check(ui._overlay == "" and root.gui_get_focus_owner() == map_key_btn,
			"map: Esc closes Map Key and restores focus to MapKey button")

	var route_det_wrap: Control = ui._rail_host.find_child("RouteDetails", true, false) as Control
	var route_det_btn: Button = route_det_wrap.get_meta("button", null) as Button if route_det_wrap != null else null
	if route_det_btn != null:
		route_det_btn.grab_focus()
		await _frames(2)
		await _tap_action("ui_accept", 4)
		_check(ui._overlay == "route", "map: ui_accept on RouteDetails opens Route Details overlay")
		await _tap_key(KEY_ESCAPE, false, false, false, false, 4)
		_check(ui._overlay == "", "map: Esc closes Route Details overlay")

	# Verify pure read-only invariant across all map / StopCard / Dossier / MapKey inspection.
	var snap_after: String = JSON.stringify([c.RUN, c.META]) + "|" + str(c.rng.rng_s)
	_check(snap_after == snap_before, "map: keyboard StopCard/Dossier/MapKey browsing is strictly read-only")

	# Hide Fleet / Show Fleet keyboard toggle.
	var hide_btn: Button = ui._rail_host.find_child("HideFleet", true, false) as Button
	_check(hide_btn != null and not ui.fleet_hidden, "map: HideFleet starts expanded")
	if hide_btn != null:
		hide_btn.grab_focus()
		await _frames(2)
		await _tap_action("ui_accept", 5)
		_check(ui.fleet_hidden, "map: ui_accept on HideFleet folds fleet")
		var show_btn: Button = ui._rail_host.find_child("HideFleet", true, false) as Button
		if show_btn != null:
			show_btn.grab_focus()
			await _frames(2)
			await _tap_action("ui_accept", 5)
			_check(not ui.fleet_hidden, "map: ui_accept on ShowFleet restores fleet")


# ---------------------------------------------------------------- Stage 4: Shipyard

func _stage_shipyard(c: Campaign, ui: CampaignUI) -> void:
	var run: Dictionary = c.RUN as Dictionary
	run["credits"] = 600.0
	var yard_stop: Dictionary = {
		"id": "kb_yard_1",
		"type": "shipyard",
		"col": 1,
		"done": false,
		"stock": {"hulls": ["warden"], "cap": [], "mods": ["prow"], "sold": []},
	}
	c.shipyardScreen(yard_stop)
	await _frames(5)
	_check(str(c.page.get("kind", "")) == "shipyard", "shipyard: opens cleanly")

	var yard: Shipyard = _live_shipyard(ui)
	_check(yard != null, "shipyard: live Shipyard control mounted")
	if yard == null:
		return

	# Tab traversal keeps valid focus across Shipyard.
	var broker_btn: Button = yard._tab_buttons.get("broker") as Button
	var drydock_btn: Button = yard._tab_buttons.get("drydock") as Button
	_check(broker_btn != null and drydock_btn != null, "shipyard: Dry Dock and Hull Broker tabs present")
	if broker_btn != null:
		broker_btn.grab_focus()
		await _frames(2)
		for _i: int in 6:
			await _tap_action("ui_focus_next", 1)
			_check(root.gui_get_focus_owner() != null, "shipyard: Tab %d maintains valid focus" % _i)
		broker_btn.grab_focus()
		await _frames(2)
		await _tap_action("ui_accept", 4)
		_check(yard._active_tab == "broker" and yard._broker_box.visible,
			"shipyard: ui_accept switches to Hull Broker tab")

		# Keyboard C toggles Hull Broker comparison mode without touching run state.
		var cmp0: bool = yard._compare
		await _tap_key(KEY_C, false, false, false, false, 3)
		_check(yard._compare != cmp0, "shipyard: KEY_C toggles Compare mode")
		await _tap_key(KEY_C, false, false, false, false, 3)
		_check(yard._compare == cmp0, "shipyard: second KEY_C restores Compare mode")

	if drydock_btn != null:
		drydock_btn.grab_focus()
		await _frames(2)
		await _tap_action("ui_accept", 4)
		_check(yard._active_tab == "drydock", "shipyard: ui_accept returns to Dry Dock tab")

	# Leave Shipyard via keyboard Enter on docked leave button.
	var leave_btn: Button = yard._docked_leave
	_check(leave_btn != null and leave_btn.is_visible_in_tree(), "shipyard: Leave Shipyard button present")
	if leave_btn != null:
		leave_btn.grab_focus()
		await _frames(2)
		await _tap_action("ui_accept", 5)
		_check(str(c.page.get("kind", "")) == "map", "shipyard: ui_accept on Leave Shipyard returns to map")
		await _settle_map3d(ui)


# ---------------------------------------------------------------- Stage 5: Pause Menu & Help

func _stage_pause_menu_and_help(host: _TestHost, c: Campaign, _ui: CampaignUI) -> void:
	# Mirror main.gd: host sits last in root so PauseMenu hears _unhandled_input before CampaignUI.
	root.move_child(host, root.get_child_count() - 1)
	paused = false
	var m: PauseMenu = PauseMenu.open(host, {
		"pause": true,
		"exits": [["Save and Quit", "", func() -> void: pass]],
	}) as PauseMenu
	await _frames(4)
	_check(is_instance_valid(m) and paused and m.button("Resume").has_focus(),
		"pause menu: opens, pauses tree, and starts focus on Resume")

	# Tab and Shift+Tab remain trapped inside PauseCard.
	var card_escaped: Array[String] = []
	for _i: int in 8:
		await _tap_action("ui_focus_next", 1)
		var cur: Control = root.gui_get_focus_owner()
		if cur == null or not m.card.is_ancestor_of(cur):
			card_escaped.append(str(cur.name) if cur != null else "null")
	for _i: int in 4:
		await _tap_action("ui_focus_prev", 1)
		var cur2: Control = root.gui_get_focus_owner()
		if cur2 == null or not m.card.is_ancestor_of(cur2):
			card_escaped.append(str(cur2.name) if cur2 != null else "null")
	_check(card_escaped.is_empty(), "pause menu: Tab/Shift+Tab stay trapped inside PauseCard (%s)" % str(card_escaped))

	# Arrow Down from Resume -> Settings, Enter opens Settings -> Configure -> KeyBindings -> Esc chain.
	m.button("Resume").grab_focus()
	await _frames(2)
	await _tap_action("ui_down", 2)
	_check(m.button("Settings").has_focus(), "pause menu: ui_down moves focus from Resume to Settings")
	await _tap_action("ui_accept", 4)
	_check(is_instance_valid(m.settings_panel) and not m.card.visible,
		"pause menu: ui_accept opens Settings and hides menu card")

	var keys_btn: Control = _find_setting_control(m.settings_panel, "key_bindings")
	_check(keys_btn != null, "pause menu Settings: Key bindings Configure button present")
	if keys_btn != null:
		keys_btn.grab_focus()
		await _frames(2)
		await _tap_action("ui_accept", 4)
		_check(is_instance_valid(m.key_bindings_drawer) and not m.settings_panel.visible,
			"pause menu Settings: ui_accept opens KeyBindingsDrawer")
		await _tap_key(KEY_ESCAPE, false, false, false, false, 4)
		_check(not is_instance_valid(m.key_bindings_drawer) and is_instance_valid(m.settings_panel) and m.settings_panel.visible,
			"pause menu: Esc steps back from KeyBindingsDrawer to Settings")
		var kb_focus: Control = root.gui_get_focus_owner()
		_check(kb_focus != null and str(kb_focus.get_meta("setting_key", "")) == "key_bindings",
			"pause menu: Esc from KeyBindingsDrawer restores focus to key_bindings row")

	await _tap_key(KEY_ESCAPE, false, false, false, false, 4)
	_check(not is_instance_valid(m.settings_panel) and m.card.visible and m.button("Settings").has_focus(),
		"pause menu: Esc steps back from Settings to PauseCard and restores focus to Settings")

	# Arrow Down from Settings -> How to Play, navigate topics with Arrow + Enter, Esc back to PauseCard.
	await _tap_action("ui_down", 2)
	_check(m.button("HowToPlay").has_focus(), "pause menu: ui_down moves focus from Settings to HowToPlay")
	await _tap_action("ui_accept", 4)
	_check(is_instance_valid(m.help_panel) and not m.card.visible,
		"pause menu: ui_accept opens How to Play drawer")
	if is_instance_valid(m.help_panel):
		var first_topic: String = m.help_topic
		await _tap_action("ui_down", 2)
		await _tap_action("ui_accept", 3)
		_check(m.help_topic != first_topic,
			"pause menu Help: Arrow + Enter switches help topic (%s -> %s)" % [first_topic, m.help_topic])
		await _tap_key(KEY_ESCAPE, false, false, false, false, 4)
		_check(not is_instance_valid(m.help_panel) and m.card.visible and m.button("HowToPlay").has_focus(),
			"pause menu Help: Esc returns to PauseCard with focus on HowToPlay")

	# Final Esc closes PauseMenu and unpauses tree.
	await _tap_key(KEY_ESCAPE, false, false, false, false, 4)
	_check(not is_instance_valid(m) and not paused and not ModalFocus.any_open(),
		"pause menu: Esc closes PauseMenu, clears ModalFocus, and restores paused=false")

	# Full-page Campaign Help screen keyboard check + Esc back.
	c.helpScreen()
	await _frames(4)
	_check(str(c.page.get("kind", "")) == "help", "campaign help: opens cleanly")
	await _tap_action("ui_focus_next", 2)
	_check(root.gui_get_focus_owner() != null, "campaign help: Tab maintains valid focus")
	await _tap_key(KEY_ESCAPE, false, false, false, false, 4)
	_check(str(c.page.get("kind", "")) == "title", "campaign help: Esc returns to title")


# ---------------------------------------------------------------- Stage 6: Career History (#5106)

func _stage_career_history(story: Story) -> void:
	story.career.P = _build_career_profile()
	var before_p: PackedByteArray = var_to_bytes(story.career.P)
	var scr: CareerScreen = story.open_career() as CareerScreen
	await _frames(5)
	_check(scr != null and is_instance_valid(scr), "career #5106: opens cleanly")
	if not is_instance_valid(scr):
		return

	var sc: ScrollContainer = scr.scroll
	var close_btn: Control = scr.find_child("Close", true, false) as Control
	var last_tab: Control = scr.tab_row.get_node(NodePath(str((scr.TABS[scr.TABS.size() - 1] as Array)[0]))) as Control
	_check(root.gui_get_focus_owner() == close_btn, "career #5106: initial focus lands on Close")

	# Left/Right navigation between Close and tabs.
	await _tap_key(KEY_LEFT, false, false, false, false, 3)
	_check(root.gui_get_focus_owner() == last_tab, "career #5106: Left from Close reaches last tab")
	await _tap_key(KEY_RIGHT, false, false, false, false, 3)
	_check(root.gui_get_focus_owner() == close_btn, "career #5106: Right from last tab returns to Close")

	# Numpad 1..5 switch all 5 tabs and keep focus on active tab; modified/echo keys ignored.
	for i: int in scr.TABS.size():
		var tab_id: String = str((scr.TABS[i] as Array)[0])
		await _tap_key((KEY_KP_1 + i) as Key, false, false, false, false, 3)
		_check(scr.tab == tab_id and root.gui_get_focus_owner() == scr.tab_row.get_node(NodePath(tab_id)),
			"career #5106: Numpad %d selects %s and focuses tab" % [i + 1, tab_id])
	await _tap_key(KEY_1, false, false, false, false, 3)
	await _tap_key(KEY_2, true, false, false, false, 2)
	await _tap_key(KEY_2, false, true, false, false, 2)
	await _tap_key(KEY_2, false, false, false, true, 2)
	_check(scr.tab == "records", "career #5106: Ctrl/Alt/echo tab keys ignored")

	# Titles tab (KEY_3): Down -> disclosure -> Enter open -> Up returns to tab.
	await _tap_key(KEY_3, false, false, false, false, 3)
	var titles_tab: Control = scr.tab_row.get_node("titles") as Control
	var title_btns: Array = scr.body.find_children("*", "Button", true, false)
	_check(scr.tab == "titles" and not title_btns.is_empty(), "career #5106: KEY_3 opens Titles")
	if not title_btns.is_empty():
		var d0: Button = title_btns[0] as Button
		var fold0: Control = _detail_of(d0)
		await _tap_key(KEY_DOWN, false, false, false, false, 3)
		_check(root.gui_get_focus_owner() == d0, "career #5106: Down from Titles tab focuses first disclosure")
		await _tap_key(KEY_ENTER, false, false, false, false, 3)
		_check(fold0 != null and fold0.visible and d0.button_pressed,
			"career #5106: Enter toggles Titles disclosure open")
		await _tap_key(KEY_UP, false, false, false, false, 3)
		_check(root.gui_get_focus_owner() == titles_tab, "career #5106: Up returns focus to Titles tab")

	# History tab (KEY_4): filters, lazy build accordion, PageDown/PageUp, End (40 rows), Home.
	await _tap_key(KEY_4, false, false, false, false, 4)
	var f_all: Button = scr.body.find_child("HistoryFilterAll", true, false) as Button
	var f_win: Button = scr.body.find_child("HistoryFilterVictories", true, false) as Button
	_check(scr.tab == "history" and f_all != null and f_win != null,
		"career #5106: KEY_4 opens History with All and Victories filters")
	if f_all != null and f_win != null:
		await _tap_key(KEY_DOWN, false, false, false, false, 3)
		_check(root.gui_get_focus_owner() == f_all, "career #5106: Down from History tab focuses All filter")
		await _tap_key(KEY_RIGHT, false, false, false, false, 3)
		_check(root.gui_get_focus_owner() == f_win, "career #5106: Right moves to Victories filter")
		await _tap_key(KEY_ENTER, false, false, false, false, 4)
		f_win = scr.body.find_child("HistoryFilterVictories", true, false) as Button
		var f_all_now: Button = scr.body.find_child("HistoryFilterAll", true, false) as Button
		_check(root.gui_get_focus_owner() == f_win, "career #5106: Enter activates Victories filter and keeps focus")
		await _tap_key(KEY_LEFT, false, false, false, false, 3)
		_check(root.gui_get_focus_owner() == f_all_now, "career #5106: Left moves back to All filter")
		await _tap_key(KEY_ENTER, false, false, false, false, 4)

	# Expand winning build opener #39, then #38 -> verify lazy build & max-1 accordion collapse.
	var op39: Button = scr.body.find_child("HistoryOpen_39", true, false) as Button
	var op38: Button = scr.body.find_child("HistoryOpen_38", true, false) as Button
	_check(op39 != null and op38 != null, "career #5106: winning build openers present on History page 1")
	if op39 != null and op38 != null:
		var det39: Control = _detail_of(op39)
		var det38: Control = _detail_of(op38)
		_check(det39 != null and not det39.visible and det39.get_child_count() == 0,
			"career #5106: winning build starts folded with 0 lazy children")
		op39.grab_focus()
		await _frames(2)
		await _tap_key(KEY_ENTER, false, false, false, false, 4)
		_check(det39 != null and det39.visible and det39.get_child_count() > 0,
			"career #5106: Enter lazily expands winning build 39")
		await _tap_key(KEY_DOWN, false, false, false, false, 3)
		_check(root.gui_get_focus_owner() == op38, "career #5106: Down steps from opener 39 to opener 38")
		await _tap_key(KEY_ENTER, false, false, false, false, 4)
		_check(det38 != null and det38.visible and det39 != null and not det39.visible,
			"career #5106: Enter on opener 38 collapses opener 39 (max-1 expanded)")

	# End loads all 40 rows; PageUp / PageDown / Home scroll cleanly.
	sc.grab_focus()
	await _frames(2)
	await _tap_key(KEY_END, false, false, false, false, 5)
	var rows_box: VBoxContainer = scr.body.find_child("HistoryRows", true, false) as VBoxContainer
	var sv_end: int = sc.scroll_vertical
	_check(rows_box != null and rows_box.get_child_count() == 40 and sv_end > 0,
		"career #5106: End loads all 40 history rows and scrolls to bottom (rows=%d, sv=%d)" % [
			rows_box.get_child_count() if rows_box != null else -1, sv_end])
	await _tap_key(KEY_PAGEUP, false, false, false, false, 4)
	var sv_up: int = sc.scroll_vertical
	_check(sv_up < sv_end, "career #5106: PageUp scrolls upward (%d < %d)" % [sv_up, sv_end])
	await _tap_key(KEY_PAGEDOWN, false, false, false, false, 4)
	_check(sc.scroll_vertical > sv_up, "career #5106: PageDown scrolls downward (%d > %d)" % [sc.scroll_vertical, sv_up])
	await _tap_key(KEY_HOME, false, false, false, false, 4)
	_check(sc.scroll_vertical == 0, "career #5106: Home returns scroll to 0")

	# Echo Esc ignored; plain Esc closes Career cleanly with zero profile mutation or disk writes.
	await _tap_key(KEY_ESCAPE, false, false, false, true, 3)
	_check(is_instance_valid(scr) and not scr.is_queued_for_deletion(),
		"career #5106: echo Escape does not close Career")
	await _tap_key(KEY_ESCAPE, false, false, false, false, 4)
	_check(not is_instance_valid(scr), "career #5106: plain Escape closes Career cleanly")
	_check(var_to_bytes(story.career.P) == before_p and not FileAccess.file_exists(story.career.save_path),
		"career #5106: keyboard browsing leaves profile unchanged and writes zero files")


func _build_career_profile() -> Dictionary:
	var p: Dictionary = Career.default_profile()
	p["totals"] = {"runs": 40, "wins": 22, "battles": 180, "kills": 720, "flag_kills": 30, "lost": 12}
	var adms: Dictionary = p["admirals"] as Dictionary
	adms["vex"] = {
		"runs": 20, "wins": 12, "best": 3, "battles": 90, "kills": 360, "lost": 5,
		"titles": {"marksman": 6}, "last_title": "marksman", "flagships": ["Wrath of Vesper"],
	}
	adms["kassar"] = {
		"runs": 12, "wins": 6, "best": 3, "battles": 54, "kills": 210, "lost": 4,
		"titles": {"gunline": 4}, "last_title": "gunline", "flagships": ["Order Forty-One"],
	}
	adms["grax"] = {
		"runs": 8, "wins": 4, "best": 3, "battles": 36, "kills": 150, "lost": 3,
		"titles": {"brawler": 3}, "last_title": "brawler", "flagships": ["Rust Bucket"],
	}
	var hist: Array = []
	for i: int in 40:
		var is_win: bool = (i >= 38) or (i % 2 == 0)
		var row: Dictionary = {
			"t": 1705000000 + i * 3600,
			"fac": "sunward" if i % 3 != 0 else "meridian",
			"admiral": "vex",
			"admiral_name": "Admiral Roderic Vex",
			"title": "marksman",
			"title_name": "of the Long Line",
			"flagship": "Wrath of Vesper",
			"sector": 3 if is_win else 2,
			"battles": 9,
			"kills": 36,
			"lost": 1,
			"mins": 38,
			"victory": is_win,
		}
		if is_win:
			row["build"] = {
				"v": 1,
				"aspect": "lancer",
				"difficulty": "veteran" if i >= 38 else "standard",
				"playtest_all": false,
				"heat": {"score": 9 if i == 39 else 3, "mods": []},
				"boons": [{"id": "i_broad", "tier": 2}],
				"top_boon": {"id": "i_broad", "count": 12},
				"relics": ["martyr"],
				"fleet": [
					{"hull": "cathedral", "name": "Wrath of Vesper", "mk": 3, "refits": ["prow"], "survived": true},
					{"hull": "penitent", "name": "Vigilant", "mk": 2, "refits": [], "survived": true},
				],
			}
		hist.append(row)
	p["history"] = hist
	return p
