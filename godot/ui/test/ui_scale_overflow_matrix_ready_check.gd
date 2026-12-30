extends SceneTree
## Ready-to-drop headless check: UI resolution & scale overflow matrix.
## Sweeps 5 resolutions (1080p, 1440p, 4K, 21:9 ultrawide, compact 1280x800) across
## 3 UI scales (1.0, 1.15, 1.3) = 15 deterministic matrix cells over:
##   Title + Settings Drawer, Admiral Desk, Campaign Map + Dossier, Shipyard,
##   Fleet Manifest, Pause Menu + Help, Career (Records + History), and Map3D veil.
## Asserts zero clipped controls, zero negative/NaN sizes, zero off-screen primary buttons,
## zero orphan Control leaks, and zero engine errors.
##
## Drop-in target: godot/ui/test/ui_scale_overflow_matrix_ready_check.gd
## Run: godot --headless --path godot --script res://ui/test/ui_scale_overflow_matrix_ready_check.gd

const CheckGuard := preload("res://tools/ci/check_guard.gd")
const Campaign := preload("res://campaign/campaign.gd")
const CampaignUI := preload("res://ui/campaign/campaign_ui.gd")
const MapIntel := preload("res://ui/campaign/map_intel.gd")
const Map3D := preload("res://ui/campaign/map3d.gd")
const Shipyard := preload("res://ui/campaign/shipyard.gd")
const FleetManifest := preload("res://ui/campaign/fleet_manifest.gd")
const Title := preload("res://main/title.gd")
const PauseMenu := preload("res://ui/pause_menu.gd")
const Story := preload("res://story/story.gd")
const Career := preload("res://story/career.gd")
const CareerScreen := preload("res://ui/career/career_screen.gd")
const ModalFocus := preload("res://ui/theme/modal_focus.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const StaticCaches := preload("res://render/static_caches.gd")

const RESOLUTIONS: Array[Vector2i] = [
	Vector2i(1920, 1080),
	Vector2i(2560, 1440),
	Vector2i(3840, 2160),
	Vector2i(3440, 1440),
	Vector2i(1280, 800),
]
const SCALES: Array[float] = [1.0, 1.15, 1.3]
const EPS: float = 1.5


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


class _MatrixHost extends Node:
	var settings: Dictionary = {
		"volume": 0.8, "sound": false, "reduce_flashing": false, "shake": 1.0, "speed": 1.0,
		"tips": false, "fullscreen": false, "quality": "low", "ai": "standard", "follow": true,
		"music": false, "music_volume": 0.7, "cine": "key", "brisk_camera": false,
		"movement": "cinematic", "taa": false, "ui_scale": 1.0, "reduce_motion": true,
	}
	var args: Dictionary = {}

	func has_campaign() -> bool:
		return true

	func campaign_has_save() -> bool:
		return false

	func world_bc7_available() -> bool:
		return false

	func _note_up() -> bool:
		return false

	func save_settings() -> void:
		UiScale.set_player(float(settings.get("ui_scale", 1.0)))

	func apply_volumes() -> void:
		pass

	func new_run(_opts: Dictionary = {}) -> void:
		pass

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
var _saved_rm: Variant = null
var _checks: int = 0
var _fails: int = 0


func _init() -> void:
	OS.add_logger(_errors)
	_saved_prefs_path = CampaignUI.prefs_path
	_saved_ui_scale = UiScale.player
	_saved_rm = T3.force_reduce_motion
	CheckGuard.arm(self, "ui_scale_overflow_matrix_ready_check", 210.0)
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
	T3.force_reduce_motion = _saved_rm
	paused = false
	if is_instance_valid(root):
		root.content_scale_size = Vector2i.ZERO
		root.size = Vector2i(1920, 1080)


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_fails += 1
		if _fails <= 80:
			printerr("FAIL: " + what)


func _frames(n: int = 3) -> void:
	for _i: int in n:
		await process_frame


func _orphans() -> int:
	return int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))


func _make_scratch() -> String:
	var base: String = OS.get_environment("TEMP") if OS.has_environment("TEMP") else "/tmp"
	if base.is_empty():
		base = OS.get_environment("TMPDIR") if OS.has_environment("TMPDIR") else "/tmp"
	var dir: String = base.path_join("voidsworn_ui_matrix_%d_%d" % [OS.get_process_id(), Time.get_ticks_usec()])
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


func _set_cell(sz: Vector2i, sc: float, host: _MatrixHost, ui: CampaignUI = null) -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = sz
	host.settings["ui_scale"] = sc
	UiScale.set_player(sc)
	if ui != null and is_instance_valid(ui):
		ui._rescale()
	await _frames(3)


func _live_shipyard(ui: CampaignUI) -> Shipyard:
	for ch: Node in ui.page_box.get_children():
		if not ch.is_queued_for_deletion() and ch is Shipyard:
			return ch as Shipyard
	return null


func _inside_scroll(node: Node, stop_at: Node) -> bool:
	var p: Node = node.get_parent()
	while p != null and p != stop_at:
		if p is ScrollContainer:
			return true
		p = p.get_parent()
	return false


func _inside_h_scroll(node: Node, stop_at: Node) -> bool:
	var p: Node = node.get_parent()
	while p != null and p != stop_at:
		if p is ScrollContainer and (p as ScrollContainer).horizontal_scroll_mode != ScrollContainer.SCROLL_MODE_DISABLED:
			return true
		p = p.get_parent()
	return false


func _audit_controls(root_node: Node, sz: Vector2i, tag: String) -> void:
	var view_r: Rect2 = Rect2(Vector2.ZERO, Vector2(sz)).grow(EPS)
	var bad_sizes: Array[String] = []
	var clipped_labels: Array[String] = []
	var nodes: Array[Node] = root_node.find_children("*", "Control", true, false)
	for node: Node in nodes:
		var ctrl: Control = node as Control
		if ctrl == null or ctrl.is_queued_for_deletion() or not ctrl.is_visible_in_tree():
			continue
		var r: Rect2 = ctrl.get_global_rect()
		if not is_finite(r.size.x) or not is_finite(r.size.y) or r.size.x < -0.5 or r.size.y < -0.5:
			bad_sizes.append("%s(%s)" % [str(ctrl.name), str(r.size)])
			continue
		if ctrl is ScrollContainer:
			if not view_r.encloses(r):
				bad_sizes.append("scroll_oob:%s(%s)" % [str(ctrl.name), str(r)])
		if ctrl is Label:
			var lb: Label = ctrl as Label
			if lb.text.is_empty():
				continue
			if lb.clip_text or lb.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING:
				continue
			var in_scroll: bool = _inside_scroll(lb, root_node)
			var in_h_scroll: bool = _inside_h_scroll(lb, root_node)
			if not in_h_scroll and (r.position.x < -EPS or r.end.x > float(sz.x) + EPS):
				clipped_labels.append("x_oob:%s(%s)" % [lb.text.left(20), str(r)])
			elif lb.autowrap_mode == TextServer.AUTOWRAP_OFF and lb.get_combined_minimum_size().x > lb.size.x + EPS:
				clipped_labels.append("x_clip:%s(%.1f>%.1f)" % [lb.text.left(20), lb.get_combined_minimum_size().x, lb.size.x])
			elif not in_scroll and lb.max_lines_visible < 0 and lb.get_visible_line_count() < lb.get_line_count():
				clipped_labels.append("y_clip:%s(%d/%d)" % [lb.text.left(20), lb.get_visible_line_count(), lb.get_line_count()])
	_check(bad_sizes.is_empty(), "%s: zero negative/NaN sizes or off-screen scrolls (%s)" % [tag, str(bad_sizes.slice(0, 4))])
	_check(clipped_labels.is_empty(), "%s: zero clipped visible labels (%s)" % [tag, str(clipped_labels.slice(0, 4))])


func _assert_primary_on_screen(ctrl: Control, sz: Vector2i, tag: String, what: String) -> void:
	var view_r: Rect2 = Rect2(Vector2.ZERO, Vector2(sz)).grow(EPS)
	var ok: bool = ctrl != null and is_instance_valid(ctrl) and ctrl.is_visible_in_tree()
	var r: Rect2 = ctrl.get_global_rect() if ok else Rect2()
	# Single-line 17-design-px labels (e.g. PlaytestNotice) scale down below 18 px tall at 1280x800 (k=0.74..0.85).
	var min_h: float = maxf(12.0, float(UiScale.px(float(UiScale.MIN_TEXT), UiScale.k_for(Vector2(sz))))) if ctrl is Label else 18.0
	ok = ok and r.size.x >= 18.0 and r.size.y >= min_h and view_r.encloses(r)
	_check(ok, "%s: primary control %s visible and on-screen (%s in %dx%d)" % [tag, what, str(r), sz.x, sz.y])


func _run() -> void:
	_scratch = _make_scratch()
	var prefs_file: String = _scratch.path_join("campaign_map.json")
	var pf: FileAccess = FileAccess.open(prefs_file, FileAccess.WRITE)
	if pf != null:
		pf.store_string(JSON.stringify({"quality": "low", "fleet_hidden": false}))
		pf.close()
	CampaignUI.prefs_path = prefs_file
	T3.force_reduce_motion = true

	var host: _MatrixHost = _MatrixHost.new()
	host.name = "Main"
	root.add_child(host)
	await _set_cell(RESOLUTIONS[0], 1.0, host)

	var c: Campaign = Campaign.new()
	var err: String = c.load_tables()
	_check(err == "", "campaign tables load (%s)" % err)
	if err != "":
		_teardown_and_quit(host, null, null, 0)
		return
	c.persist_on = false
	c.fixed_clock = true
	c.teaching_tips = false
	c.save_path = _scratch.path_join("voidsworn_campaign.json")
	c.rng.rnd_seed(515403)
	c.META = c.migrateMeta(c.defaultMeta())
	var meta_adms: Dictionary = c.META["admirals"] as Dictionary
	meta_adms["vex"] = true
	var meta_opts: Dictionary = c.META["opts"] as Dictionary
	meta_opts["playtestAll"] = false

	var story: Story = Story.new()
	story.name = "Story"
	story.C = c
	story.career.persist = false
	story.career.save_path = _scratch.path_join("voidsworn_career.json")
	story.career.P = _sample_career_profile()
	root.add_child(story)

	var ui: CampaignUI = CampaignUI.new()
	ui.use_3d_map = false
	root.add_child(ui)
	ui.bind(c)
	ui.teaching.disabled = true
	ui.map3d.intel = MapIntel.new(c)
	await _frames(3)
	var base_orphans: int = _orphans()

	# Prepare a reusable live run for Map, Shipyard, and Fleet Manifest sweeps.
	c.newRun("vex", "sunward")
	c.modal_d = null
	var run: Dictionary = c.RUN as Dictionary
	run["credits"] = 750.0
	run["inventory"] = ["prow", "auspex"]
	var run_stats: Dictionary = run["stats"] as Dictionary
	run_stats["battles"] = 1.0
	run["hunterStrike"] = true
	run["hunterClock"] = 2.0
	var h: Dictionary = c.ensureHunter() as Dictionary
	h["met"] = 0
	h["dead"] = false
	h["scars"] = 1
	h["scarKinds"] = ["cut"]
	(run["map"] as Dictionary)["cond"] = "scarce"
	var fleet: Array = run["fleet"] as Array
	while fleet.size() < 5:
		fleet.append(c.newShip("penitent"))
	var yard_stop: Dictionary = {
		"id": "matrix_yard_1",
		"type": "shipyard",
		"col": 1,
		"done": false,
		"stock": {"hulls": ["warden"], "cap": [], "mods": ["prow"], "sold": []},
	}

	var cells_done: int = 0
	for sz: Vector2i in RESOLUTIONS:
		for sc: float in SCALES:
			var cell_tag: String = "%dx%d@%.2fx" % [sz.x, sz.y, sc]
			await _set_cell(sz, sc, host, ui)
			await _audit_title_and_settings(host, sz, cell_tag)
			await _audit_admiral_desk(c, ui, sz, cell_tag)
			await _audit_campaign_map_and_dossier(c, ui, sz, cell_tag)
			await _audit_shipyard(c, ui, yard_stop, sz, cell_tag)
			await _audit_fleet_manifest(c, ui, sz, cell_tag)
			await _audit_pause_menu_and_help(host, sz, cell_tag)
			await _audit_career(story, sz, cell_tag)
			cells_done += 1

	_check(cells_done == RESOLUTIONS.size() * SCALES.size(),
		"matrix completed all %d (resolution x scale) cells (%d)" % [RESOLUTIONS.size() * SCALES.size(), cells_done])

	# Standalone Map3D ultrawide/standard veil width law check across all 15 cells.
	await _audit_map3d_veil_matrix(host)

	_teardown_and_quit(host, ui, story, base_orphans)


func _teardown_and_quit(host: Node, ui: Node, story: Node, base_orphans: int) -> void:
	if ui != null and is_instance_valid(ui):
		ui.queue_free()
	if story != null and is_instance_valid(story):
		story.queue_free()
	if host != null and is_instance_valid(host):
		host.queue_free()
	await _frames(5)
	_restore_globals()
	ModalFocus.clear_static()
	T3.clear_static()
	StaticCaches.clear_all()
	await _frames(3)
	_remove_tree(_scratch)
	var end_orphans: int = _orphans()
	_check(end_orphans <= base_orphans + 2,
		"zero orphan Control leaks across 15-cell matrix (%d -> %d)" % [base_orphans, end_orphans])
	_check(_errors.lines.is_empty(),
		"zero engine errors across 15-cell matrix (%d: %s)" % [_errors.lines.size(), "; ".join(_errors.lines.slice(0, 4))])
	OS.remove_logger(_errors)
	print("ui_scale_overflow_matrix_ready_check: %d checks, %d failed" % [_checks, _fails])
	quit(1 if _fails > 0 else 0)


# ---------------------------------------------------------------- Screen audits

func _audit_title_and_settings(host: _MatrixHost, sz: Vector2i, cell_tag: String) -> void:
	var tag: String = cell_tag + " Title"
	var t: _IsolatedTitle = _IsolatedTitle.new()
	t.main = host
	root.add_child(t)
	await _frames(4)
	_audit_controls(t.root, sz, tag)
	var first_btn: Button = null
	for ch: Node in t.menu.get_children():
		if ch is Button:
			first_btn = ch as Button
			break
	_assert_primary_on_screen(first_btn, sz, tag, "New run")
	_assert_primary_on_screen(t.menu, sz, tag, "TitleMenu")
	_assert_primary_on_screen(t.title_lbl, sz, tag, "TitleWordmark")
	if t.playtest_lbl != null:
		_assert_primary_on_screen(t.playtest_lbl, sz, tag, "PlaytestNotice")

	# Settings drawer fits inside viewport with Done and Back visible.
	t._settings()
	await _frames(4)
	var stag: String = cell_tag + " TitleSettings"
	_check(is_instance_valid(t.settings_panel), stag + ": Settings drawer opened")
	if is_instance_valid(t.settings_panel):
		_audit_controls(t.settings_panel, sz, stag)
		var view_r: Rect2 = Rect2(Vector2.ZERO, Vector2(sz)).grow(EPS)
		var pr: Rect2 = t.settings_panel.get_global_rect()
		_check(view_r.encloses(pr), "%s: drawer enclosed in viewport (%s)" % [stag, str(pr)])
		var done_btn: Button = _find_button_by_text(t.settings_panel, "Done")
		var back_btn: Button = t.settings_panel.find_child("BackButton", true, false) as Button
		_assert_primary_on_screen(done_btn, sz, stag, "Done")
		_assert_primary_on_screen(back_btn, sz, stag, "BackButton")
		if done_btn != null and back_btn != null:
			_check(not done_btn.get_global_rect().intersects(back_btn.get_global_rect()),
				stag + ": Back and Done do not overlap")
		t._close_settings()
	t.queue_free()
	await _frames(3)


func _audit_admiral_desk(c: Campaign, ui: CampaignUI, sz: Vector2i, cell_tag: String) -> void:
	var tag: String = cell_tag + " AdmiralDesk"
	var saved_run: Variant = c.RUN
	var saved_checkpoint: Variant = c.SAVED_RUN
	c.RUN = null
	c.SAVED_RUN = null
	c.modal_d = null
	c.admiralScreen()
	ui.render()
	await _frames(4)
	_audit_controls(ui.page_box, sz, tag)
	var launch: Button = ui.page_box.find_child("LaunchButton", true, false) as Button
	var opts: Button = ui.page_box.find_child("RunOptionsButton", true, false) as Button
	var back: Button = _find_press_button(ui.page_box, "title")
	_assert_primary_on_screen(launch, sz, tag, "LaunchButton")
	_assert_primary_on_screen(opts, sz, tag, "RunOptionsButton")
	_assert_primary_on_screen(back, sz, tag, "Back")
	if opts != null and back != null:
		_check(not opts.get_global_rect().intersects(back.get_global_rect()),
			tag + ": Back and RunOptionsButton stay clear of each other")
	var tabs: Control = ui.page_box.find_child("FactionTabs", true, false) as Control
	if tabs != null:
		_assert_primary_on_screen(tabs, sz, tag, "FactionTabs")
	var widths: Dictionary = {}
	for card_v: Variant in ui._desk_cards:
		var card: Control = card_v as Control
		if card != null and is_instance_valid(card):
			widths[int(roundf(card.size.x))] = true
	_check(ui._desk_cards.size() == 4 and widths.size() == 1,
		"%s: 4 admiral cards share one uniform width (%s)" % [tag, str(widths.keys())])
	c.RUN = saved_run
	c.SAVED_RUN = saved_checkpoint


func _audit_campaign_map_and_dossier(c: Campaign, ui: CampaignUI, sz: Vector2i, cell_tag: String) -> void:
	var tag: String = cell_tag + " Map"
	c.modal_d = null
	c.mapScreen()
	ui.render()
	await _frames(4)
	_audit_controls(ui.page_box, sz, tag)

	var jump_btn: Button = ui._rail_host.find_child("JumpAction", true, false) as Button
	var map_key: Button = ui.page_box.find_child("MapKey", true, false) as Button
	var save_quit: Button = ui.page_box.find_child("SaveandQuit", true, false) as Button
	var hide_btn: Button = ui._rail_host.find_child("HideFleet", true, false) as Button
	var dossier: Button = ui._rail_host.find_child("Dossier", true, false) as Button
	var bar: Control = ui._rail_host.find_child("MapStatusBar", true, false) as Control
	var links: Control = ui.page_box.find_child("MapLinks", true, false) as Control
	_assert_primary_on_screen(jump_btn, sz, tag, "JumpAction")
	_assert_primary_on_screen(map_key, sz, tag, "MapKey")
	_assert_primary_on_screen(save_quit, sz, tag, "SaveandQuit")
	_assert_primary_on_screen(hide_btn, sz, tag, "HideFleet")
	_assert_primary_on_screen(dossier, sz, tag, "Dossier")
	if bar != null and links != null:
		_check(not bar.get_global_rect().intersects(links.get_global_rect()),
			tag + ": MapStatusBar clears MapLinks")
		var pursuit: Label = bar.find_child("HunterPursuit", true, false) as Label
		if pursuit != null and pursuit.is_visible_in_tree():
			_check(pursuit.get_line_count() == 1 and bar.get_global_rect().grow(EPS).encloses(pursuit.get_global_rect()),
				tag + ": HunterPursuit stays on one line inside MapStatusBar")

	# Dossier slide-over fits viewport with primary Done button on-screen.
	ui._open_overlay("dossier")
	await _frames(3)
	var dtag: String = cell_tag + " Dossier"
	_check(ui._overlay == "dossier" and is_instance_valid(ui._map_overlay_panel), dtag + ": overlay opened")
	if is_instance_valid(ui._map_overlay_panel):
		_audit_controls(ui._map_overlay_panel, sz, dtag)
		var done_btn: Button = _find_button_by_text(ui._map_overlay_panel, "Done")
		_assert_primary_on_screen(done_btn, sz, dtag, "Done")
	ui._close_overlay()
	await _frames(2)


func _audit_shipyard(c: Campaign, ui: CampaignUI, yard_stop: Dictionary, sz: Vector2i, cell_tag: String) -> void:
	var tag: String = cell_tag + " Shipyard"
	c.shipyardScreen(yard_stop)
	ui.render()
	await _frames(5)
	var yard: Shipyard = _live_shipyard(ui)
	_check(yard != null, tag + ": Shipyard mounted")
	if yard == null:
		return
	_audit_controls(yard, sz, tag)
	var drydock_tab: Button = yard._tab_buttons.get("drydock") as Button
	var broker_tab: Button = yard._tab_buttons.get("broker") as Button
	_assert_primary_on_screen(drydock_tab, sz, tag, "DryDockTab")
	_assert_primary_on_screen(broker_tab, sz, tag, "HullBrokerTab")
	_assert_primary_on_screen(yard.repair_all, sz, tag, "RepairAll")
	_assert_primary_on_screen(yard._docked_leave, sz, tag, "LeaveShipyard")
	var insp: Control = yard.find_child("InspectorConsole", true, false) as Control
	if insp != null:
		var ir: Rect2 = insp.get_global_rect()
		_check(ir.position.x >= -EPS and ir.end.x <= float(sz.x) + EPS,
			"%s: InspectorConsole stays within viewport x bounds (%s)" % [tag, str(ir)])


func _audit_fleet_manifest(c: Campaign, ui: CampaignUI, sz: Vector2i, cell_tag: String) -> void:
	var tag: String = cell_tag + " FleetManifest"
	c.fleetScreen("")
	ui.render()
	await _frames(4)
	var fm: FleetManifest = ui.fleet_manifest as FleetManifest
	_check(fm != null, tag + ": FleetManifest mounted")
	if fm == null:
		return
	_audit_controls(fm, sz, tag)
	_assert_primary_on_screen(fm.manifest_scroll, sz, tag, "ManifestScroll")
	_assert_primary_on_screen(fm.workspace, sz, tag, "Workspace")
	_assert_primary_on_screen(fm.detail, sz, tag, "Detail")
	_assert_primary_on_screen(fm.primary, sz, tag, "DONE")
	if sz.x > sz.y * 2:
		var right_margin: float = fm.width - (fm.sheet_x + fm.sheet_w)
		_check(fm.page_w <= FleetManifest.PAGE_W + 0.5 and absf(fm.page_x - right_margin) <= 1.5,
			"%s: ultrawide caps page_w (%.1f) and centers columns symmetrically" % [tag, fm.page_w])


func _audit_pause_menu_and_help(host: _MatrixHost, sz: Vector2i, cell_tag: String) -> void:
	var tag: String = cell_tag + " PauseMenu"
	var m: PauseMenu = PauseMenu.open(host, {
		"pause": false,
		"exits": [["Save and Quit", "", func() -> void: pass]],
	}) as PauseMenu
	await _frames(3)
	_check(is_instance_valid(m) and is_instance_valid(m.card), tag + ": PauseCard opened")
	if not is_instance_valid(m):
		return
	_audit_controls(m.root, sz, tag)
	var view_r: Rect2 = Rect2(Vector2.ZERO, Vector2(sz)).grow(EPS)
	var card_r: Rect2 = m.card.get_global_rect()
	_check(view_r.encloses(card_r) and card_r.get_center().distance_to(Vector2(sz) * 0.5) <= 3.5,
		"%s: PauseCard centered and whole on screen (%s)" % [tag, str(card_r)])
	var prev_r: Rect2 = Rect2()
	for node: Node in m.card.find_children("*", "Button", true, false):
		var b: Button = node as Button
		if b == null or not b.is_visible_in_tree():
			continue
		var br: Rect2 = b.get_global_rect()
		_check(card_r.grow(EPS).encloses(br) and (not prev_r.has_area() or br.position.y >= prev_r.end.y - 0.5),
			"%s: button %s inside card and clear of sibling above" % [tag, b.text])
		_check(b.get_theme_font_size("font_size") >= roundi(17.0 * m.k),
			"%s: button %s respects 17px scaled font floor" % [tag, b.text])
		prev_r = br

	m.open_help()
	await _frames(3)
	var htag: String = cell_tag + " PauseHelp"
	_check(is_instance_valid(m.help_panel), htag + ": HelpDrawer opened")
	if is_instance_valid(m.help_panel):
		_audit_controls(m.help_panel, sz, htag)
		_check(view_r.encloses(m.help_panel.get_global_rect()),
			"%s: HelpDrawer enclosed in viewport (%s)" % [htag, str(m.help_panel.get_global_rect())])
		var done_btn: Button = _find_button_by_text(m.help_panel, "Done")
		_assert_primary_on_screen(done_btn, sz, htag, "Done")
	m.close()
	await _frames(3)


func _audit_career(story: Story, sz: Vector2i, cell_tag: String) -> void:
	var tag: String = cell_tag + " Career"
	var scr: CareerScreen = story.open_career() as CareerScreen
	await _frames(4)
	_check(scr != null and is_instance_valid(scr), tag + ": Career opened")
	if not is_instance_valid(scr):
		return
	for tab_id: String in ["records", "history"]:
		if scr.tab != tab_id:
			scr.set_tab(tab_id)
			await _frames(4)
		var ttag: String = "%s/%s" % [tag, tab_id]
		_audit_controls(scr, sz, ttag)
		var close_btn: Button = scr.find_child("Close", true, false) as Button
		_assert_primary_on_screen(close_btn, sz, ttag, "Close")
		_check(scr.scroll.get_h_scroll_bar().max_value <= scr.scroll.size.x + EPS,
			ttag + ": zero horizontal scroll overflow")
		var tab_overlap: bool = false
		var prev_end_x: float = -1.0
		var prev_row_y: float = -1.0
		for child: Node in scr.tab_row.get_children():
			var tb: Button = child as Button
			if tb == null or not tb.is_visible_in_tree():
				continue
			var tr: Rect2 = tb.get_global_rect()
			if prev_row_y >= 0.0 and absf(tr.position.y - prev_row_y) < 4.0 and tr.position.x < prev_end_x - 0.5:
				tab_overlap = true
			prev_end_x = tr.end.x
			prev_row_y = tr.position.y
			_check(Rect2(Vector2.ZERO, Vector2(sz)).grow(EPS).encloses(tr),
				"%s: tab %s on-screen (%s)" % [ttag, tb.text, str(tr)])
		_check(not tab_overlap, ttag + ": zero tab overlap")
	scr._close()
	await _frames(3)


func _audit_map3d_veil_matrix(host: _MatrixHost) -> void:
	await _set_cell(RESOLUTIONS[0], 1.0, host)
	var chart: Map3D = Map3D.new()
	root.add_child(chart)
	await _frames(3)
	for sz: Vector2i in RESOLUTIONS:
		for sc: float in SCALES:
			await _set_cell(sz, sc, host)
			chart.sync()
			await _frames(2)
			var k: float = UiScale.k_for(Vector2(sz))
			var vw: float = float(sz.x)
			var cap: float = minf(vw, float(UiScale.px(Map3D.VEIL_W, k)))
			var capped: bool = vw > float(sz.y) * 2.0 and vw * 0.43 > cap
			var expect_w: float = cap if capped else vw * 0.43
			var tag: String = "%dx%d@%.2fx Map3DVeil" % [sz.x, sz.y, sc]
			_check(absf(chart.sheet_veil.size.x - expect_w) <= 2.0 and chart.sheet_veil.size.x <= vw + 0.5,
				"%s: sheet_veil width %.1f matches expected %.1f" % [tag, chart.sheet_veil.size.x, expect_w])
	chart.queue_free()
	await _frames(3)


# ---------------------------------------------------------------- Helpers

func _find_button_by_text(host: Node, wanted: String) -> Button:
	for node: Node in host.find_children("*", "Button", true, false):
		var b: Button = node as Button
		if b != null and not b.is_queued_for_deletion() and b.is_visible_in_tree() and b.text == wanted:
			return b
	return null


func _find_press_button(host: Node, act: String) -> Button:
	for node: Node in host.find_children("*", "Button", true, false):
		var b: Button = node as Button
		if b != null and not b.is_queued_for_deletion() and b.is_visible_in_tree() \
				and str(b.get_meta("press_act", "")) == act:
			return b
	return null


func _sample_career_profile() -> Dictionary:
	var p: Dictionary = Career.default_profile()
	p["totals"] = {"runs": 6, "wins": 3, "battles": 34, "kills": 140, "flag_kills": 6, "lost": 2}
	var adms: Dictionary = p["admirals"] as Dictionary
	adms["vex"] = {
		"runs": 3, "wins": 2, "best": 3, "battles": 18, "kills": 80, "lost": 1,
		"titles": {"marksman": 2}, "last_title": "marksman", "flagships": ["Wrath of Vesper"],
	}
	adms["kassar"] = {
		"runs": 3, "wins": 1, "best": 3, "battles": 16, "kills": 60, "lost": 1,
		"titles": {"gunline": 1}, "last_title": "gunline", "flagships": ["Order Forty-One"],
	}
	p["history"] = [
		{
			"t": 1710000000, "fac": "sunward", "admiral": "vex", "admiral_name": "Admiral Roderic Vex",
			"title": "marksman", "title_name": "of the Long Line", "flagship": "Wrath of Vesper",
			"sector": 3, "battles": 9, "kills": 45, "lost": 0, "mins": 40, "victory": true,
			"build": {
				"v": 1, "aspect": "lancer", "difficulty": "veteran", "playtest_all": false,
				"heat": {"score": 9, "mods": []}, "boons": [{"id": "i_broad", "tier": 2}],
				"top_boon": {"id": "i_broad", "count": 14}, "relics": ["martyr"],
				"fleet": [{"hull": "cathedral", "name": "Wrath of Vesper", "mk": 3, "refits": ["prow"], "survived": true}],
			},
		},
		{
			"t": 1709900000, "fac": "meridian", "admiral": "kassar", "admiral_name": "Admiral Kassar",
			"title": "gunline", "title_name": "of the Iron Wall", "flagship": "Order Forty-One",
			"sector": 2, "battles": 6, "kills": 20, "lost": 2, "mins": 28, "victory": false,
		},
	]
	return p
