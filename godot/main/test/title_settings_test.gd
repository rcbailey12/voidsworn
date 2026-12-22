extends SceneTree

const Main := preload("res://main/main.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Title := preload("res://main/title.gd")
const Loading := preload("res://main/load_screen.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const Campaign := preload("res://campaign/campaign.gd")
const TablesLoader := preload("res://rules/tables_loader.gd")
const LOOK := preload("res://render/look.gd")

class TestMain extends Main:
	var force_showcase := false
	func _showcase_wanted() -> bool:
		return force_showcase and settings["quality"] != "low"
	var saves := 0
	var mock_bc7_available := false
	func _ready() -> void:
		pass
	func world_bc7_available() -> bool:
		return mock_bc7_available or super.world_bc7_available()
	func save_settings() -> void:
		saves += 1
		super.save_settings()
	# Issue 4282: a stand-in window. The headless one always reads as minimized, so every wrong mode change shows up here.
	var mock_window := false
	var window_modes: Array = []
	func _has_window() -> bool:
		return mock_window or super._has_window()
	func _set_window_mode(mode: DisplayServer.WindowMode) -> void:
		window_modes.append(mode)


func _initialize() -> void:
	_run.call_deferred()


# Both title checks write settings. Accept only the CI sandbox or the fresh,
# per-check profile created by prepush_check.js under the system temp root.
static func isolated_profile() -> bool:
	var data := ProjectSettings.globalize_path("user://").replace("\\", "/").simplify_path().trim_suffix("/")
	if data.contains("/godot_checks/xdg/"):
		return true
	var profile := OS.get_environment("APPDATA").replace("\\", "/").simplify_path().trim_suffix("/")
	var run := profile.get_base_dir()
	var temp := OS.get_temp_dir().replace("\\", "/").simplify_path().trim_suffix("/")
	return not temp.is_empty() and run.get_base_dir() == temp and run.get_file().match("voidsworn-onboarding-??????") \
		and profile.get_file() == "profile" and data.begins_with(profile + "/") \
		and OS.get_environment("LOCALAPPDATA") == OS.get_environment("APPDATA") \
		and OS.get_environment("XDG_DATA_HOME") == OS.get_environment("APPDATA")


func _run() -> void:
	# The game check runner supplies this isolated user directory.
	if not isolated_profile():
		printerr("FAIL: refusing to write settings outside the game check sandbox")
		quit(1)
		return
	if not _check_recovery():
		printerr("FAIL: invalid settings recovery or backup staging")
		quit(1)
		return
	# Issue 1079 (Artoo on PR 1330): a settings file saved by the off-by-default build carries "nebula_wake": false;
	# loading it must leave the wake on and drop the old key.
	var old := FileAccess.open(Main.SETTINGS_PATH, FileAccess.WRITE)
	old.store_string('{"quality":"max","nebula_wake":false,"taa":true}')
	old.close()
	var mig := TestMain.new()
	mig._load_settings()
	if mig.settings.has("nebula_wake") or not bool(mig.settings.get("nebula_wake_on", false)):
		printerr("FAIL: an old saved nebula_wake false kept the wake off (%s)" % [mig.settings])
		quit(1)
		return
	if mig.settings.get("battle_aa") != "taa":
		printerr("FAIL: an old Temporal AA preference did not carry over to Battle AA (issue 1780)")
		quit(1)
		return
	mig.free()
	var f := FileAccess.open(Main.SETTINGS_PATH, FileAccess.WRITE)
	if f == null:
		printerr("FAIL: could not write the old settings fixture")
		quit(1)
		return
	f.store_string('{"sound":true,"quality":"max","volume":0.35}')
	f.close()
	root.size = Vector2i(1920, 1080)
	if not await _check_front_screens():
		quit(1)
		return
	var main := TestMain.new()
	main.mock_bc7_available = true   # The headless renderer cannot sample BC7.
	root.add_child(main)
	main._load_settings()
	root.msaa_3d = Viewport.MSAA_DISABLED
	root.use_taa = true
	await main.show_title(true)
	var title_aa_ok := root.msaa_3d == Viewport.MSAA_4X and not root.use_taa
	print(("PASS" if title_aa_ok else "FAIL") + ": C32 the Max title has 4x MSAA and no TAA before its first draw (issue 4282)")
	var launch_ok: bool = not main.title.returning
	print(("PASS" if launch_ok else "FAIL") + ": deferred music keeps the cold title fade")
	# Direct launches can return with no prior title and no pending teardown.
	for after_draw in [false, true]:
		var direct := TestMain.new()
		root.add_child(direct)
		await direct.show_title(after_draw, true)
		var returning: bool = direct.title.returning
		print(("PASS" if returning else "FAIL") + ": direct %s exit uses the return fade" % ("battle" if after_draw else "campaign"))
		launch_ok = launch_ok and returning
		direct.free()
	# Issue 4282: whatever the last screen left on the shared viewport, the title takes the Graphics choice's own MSAA.
	var tiers := {"low": Viewport.MSAA_DISABLED, "high": Viewport.MSAA_2X, "max": Viewport.MSAA_4X}
	for tier: String in tiers:
		var shell := TestMain.new()
		root.add_child(shell)
		shell.settings["quality"] = tier
		root.msaa_3d = Viewport.MSAA_8X
		root.use_taa = true
		await shell.show_title(true, true)
		var tier_ok: bool = root.msaa_3d == tiers[tier] and LOOK.msaa_for_quality(tier) == tiers[tier] and not root.use_taa
		print(("PASS" if tier_ok else "FAIL") + ": the %s title takes that tier's MSAA before its first draw (%d)" % [tier, root.msaa_3d])
		title_aa_ok = title_aa_ok and tier_ok
		shell.free()
	main.title._settings()
	for i in 3: await process_frame
	var sound := _row_button(main.title.settings_panel, "Sound")
	var quality := _row_button(main.title.settings_panel, "Graphics")
	var ui_scale := _row_button(main.title.settings_panel, "UI scale")
	var wake := _row_button(main.title.settings_panel, "Nebula wakes (ships stir the clouds)")
	var ok := launch_ok and title_aa_ok and sound != null and quality != null and ui_scale != null and wake != null
	# Issue 1504 (R355): the nebula wake is on by default and the player can turn it off; the choice survives a restart
	ok = ok and wake.text == "On"
	if ok:
		sound.pressed.emit()
		ok = sound.text == "Off" and main.saves == 1
		quality.pressed.emit()
		ok = quality.text == "High" and main.saves == 2 and ok
		ui_scale.pressed.emit()
		wake.pressed.emit()
		ok = ok and wake.text == "Off" and main.saves == 4
		var restored := Main.new()
		restored._load_settings()
		var scale_after := _row_button(main.title.settings_panel, "UI scale")
		ok = ok and main.saves == 4 and not restored.settings["sound"] and not bool(restored.settings.get("nebula_wake_on", true)) and restored.settings["quality"] == "high"
		ok = ok and is_equal_approx(float(restored.settings["volume"]), 0.35) and is_equal_approx(UiScale.player, 1.15)
		ok = ok and scale_after != null and scale_after.text == "Large"
		restored.free()
	# Issue 1559 item 23: dragging a volume slider saves once, when the drag ends; a key step still saves at once
	var vol: HSlider = null
	if main.title.settings_panel != null and is_instance_valid(main.title.settings_panel):
		for sl in main.title.settings_panel.find_children("*", "HSlider", true, false):
			if str(sl.get_meta("setting_key", "")) == "volume":
				vol = sl
	var drag_ok := vol != null
	if drag_ok:
		var n0: int = main.saves
		vol.drag_started.emit()
		for v in [0.5, 0.55, 0.6, 0.65]:
			vol.value = v
		drag_ok = main.saves == n0 and is_equal_approx(float(main.settings["volume"]), 0.65)
		vol.drag_ended.emit(true)
		drag_ok = drag_ok and main.saves == n0 + 1
		vol.value = 0.7   # a key step
		drag_ok = drag_ok and main.saves == n0 + 2
		var back := Main.new()
		back._load_settings()
		drag_ok = drag_ok and is_equal_approx(float(back.settings["volume"]), 0.7)
		back.free()
	print(("PASS" if drag_ok else "FAIL") + ": a volume drag saves once when it ends, a key step saves at once (issue 1559 item 23)")
	ok = ok and drag_ok
	# Issue 2302: old settings default to Off, both choices save once, and the worker preference follows them.
	var compression := _row_button(main.title.settings_panel, "World texture compression")
	var bc7_ok := compression != null and not compression.disabled and compression.text == "Off" and not Main.WORLD_BAKE.bc7_enabled
	if bc7_ok:
		var saves_before := main.saves
		compression.pressed.emit()
		var restored := TestMain.new()
		restored.mock_bc7_available = true
		restored._load_settings()
		bc7_ok = compression.text == "BC7" and main.saves == saves_before + 1 and Main.WORLD_BAKE.bc7_enabled
		bc7_ok = bc7_ok and restored.settings.get("world_bc7", false) == true
		restored.free()
		compression.pressed.emit()
		var saved := Main._read_settings_file(Main.SETTINGS_PATH) as Dictionary
		bc7_ok = bc7_ok and compression.text == "Off" and main.saves == saves_before + 2 and not Main.WORLD_BAKE.bc7_enabled
		bc7_ok = bc7_ok and saved.get("world_bc7", true) == false
	print(("PASS" if bc7_ok else "FAIL") + ": World texture compression defaults to Off and saves and applies both choices")
	ok = ok and bc7_ok
	# Move a saved BC7 preference to a build where the encoder probe fails.
	var stale := main.settings.duplicate()
	stale["world_bc7"] = true
	var fixture_ok := Main._write_settings(JSON.stringify(stale), Main.SETTINGS_PATH)
	Main.WORLD_BAKE._bc7_encoder_available = false
	main.mock_bc7_available = false
	main._load_settings()
	main._apply_settings()
	main.show_title()
	main.title._settings()
	for i in 3: await process_frame
	compression = _row_button(main.title.settings_panel, "World texture compression")
	var unavailable_ok := fixture_ok and compression != null and compression.disabled and compression.text == "Off"
	if compression != null:
		var saves_before := main.saves
		compression.pressed.emit()
		unavailable_ok = unavailable_ok and not compression.tooltip_text.is_empty() and main.saves == saves_before
	var saved_off: bool = main.settings.get("world_bc7", true) == false and not Main.WORLD_BAKE.bc7_enabled
	main.save_settings()
	var saved := Main._read_settings_file(Main.SETTINGS_PATH) as Dictionary
	unavailable_ok = unavailable_ok and saved_off and saved != null and saved.get("world_bc7", true) == false
	Main.WORLD_BAKE.clear_static()
	print(("PASS" if unavailable_ok else "FAIL") + ": unavailable BC7 explains disabled Off and clears a stale BC7 preference")
	ok = ok and unavailable_ok
	# Force the real backdrop through the headless launch gate only for this fixture.
	main.settings.merge({"reduce_motion": true, "reduce_flashing": true, "shake": 0.5}, true)
	main.save_settings()
	main._load_settings()
	main.force_showcase = true
	await main._start_showcase()
	var sc = main.showcase
	var comfort_ok := _comfort_matches(sc, true, true)
	var revealed: bool = main.title.returning and main.title._revealed and sc.showcase_ready
	main.title._reveal_tw.custom_step(0.5)
	revealed = revealed and is_zero_approx(main.title._bg.modulate.a)
	print(("PASS" if revealed else "FAIL") + ": returning title reveals a ready battle within half a second")
	ok = ok and revealed
	var angle: float = sc.cam.a
	await process_frame
	comfort_ok = comfort_ok and is_equal_approx(sc.cam.a, angle)
	# Rebuild the drawer to read the saved switches.
	main.title._settings()
	await process_frame
	var motion := _row_button(main.title.settings_panel, "Reduce motion")
	var flashing := _row_button(main.title.settings_panel, "Reduce flashing")
	if motion != null and flashing != null:
		motion.pressed.emit()
		comfort_ok = comfort_ok and _comfort_matches(sc, false, true)
		flashing.pressed.emit()
		comfort_ok = comfort_ok and _comfort_matches(sc, false, false)
	else:
		comfort_ok = false
	main.settings["quality"] = "low"
	main.restart_showcase()
	comfort_ok = comfort_ok and main.showcase == null and not main._showcase_wanted()
	main.force_showcase = false
	await process_frame
	print(("PASS" if comfort_ok else "FAIL") + ": title sky and FX follow both saved and live comfort settings until Low removes the showcase")
	ok = ok and comfort_ok
	# Issue 2161 follow-up: a settings write that cannot reach the disk keeps the old file, says so on screen, and a
	# damaged file falls back to the last good copy
	var before_fail := FileAccess.get_file_as_string(Main.SETTINGS_PATH)
	DirAccess.make_dir_absolute(ProjectSettings.globalize_path(Main.SETTINGS_PATH + ".tmp"))   # the temp file cannot open
	main.settings["reduce_flashing"] = not bool(main.settings.get("reduce_flashing", false))
	main.save_settings()
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Main.SETTINGS_PATH + ".tmp"))
	var fail_ok: bool = not main.last_settings_ok and FileAccess.get_file_as_string(Main.SETTINGS_PATH) == before_fail
	fail_ok = fail_ok and main.title.toast_lbl.text == Main.SETTINGS_FAIL_TOAST
	main.save_settings()
	fail_ok = fail_ok and main.last_settings_ok and FileAccess.file_exists(Main.SETTINGS_PATH + ".bak")
	var good := FileAccess.get_file_as_string(Main.SETTINGS_PATH)
	var broken := FileAccess.open(Main.SETTINGS_PATH, FileAccess.WRITE)
	broken.store_string("{\"sound\": tr")
	broken.close()
	var fallback := Main.new()
	fallback._load_settings()
	fail_ok = fail_ok and fallback.settings.has("volume") and is_equal_approx(float(fallback.settings["volume"]), 0.7)
	fallback.free()
	var restore := FileAccess.open(Main.SETTINGS_PATH, FileAccess.WRITE)
	restore.store_string(good)
	restore.close()
	print(("PASS" if fail_ok else "FAIL") + ": a failed settings write keeps the old file and shows a toast; a damaged file loads the last good copy")
	ok = ok and fail_ok
	var window_ok := _check_window_mode()
	print(("PASS" if window_ok else "FAIL") + ": the window mode changes at launch and with Full screen only, never with another option (issue 4282)")
	ok = ok and window_ok
	for i in 3: await process_frame  # Let the title and its rebuild finish their layout reports.
	main.free()
	if ok: print("PASS: title settings update their labels, save each press, and apply UI scale live; an old nebula_wake false no longer keeps the wake off; the Nebula wakes toggle starts on and its Off survives a restart")
	else: printerr("FAIL: a title setting did not update, save, or apply on press")
	quit(0 if ok else 1)


# Issue 4282: with Full screen off, each option changed in a battle maximised a window the player had sized by hand.
func _check_window_mode() -> bool:
	var shell := TestMain.new()
	shell.mock_window = true
	root.add_child(shell)
	shell.settings["fullscreen"] = false
	shell._apply_settings()   # launch
	var want := [DisplayServer.WINDOW_MODE_MAXIMIZED]
	var good: bool = shell.window_modes == want
	for option in [["speed", 2.0], ["follow", false], ["battle_deck_collapsed", true], ["fullscreen", false]]:
		shell._on_battle_option(option[0], option[1])
		good = good and shell.window_modes == want
	for full in [true, false]:
		shell.settings["fullscreen"] = full
		shell.save_settings()
		want.append(DisplayServer.WINDOW_MODE_FULLSCREEN if full else DisplayServer.WINDOW_MODE_MAXIMIZED)
		shell._on_battle_option("speed", 1.0)
		good = good and shell.window_modes == want
	if not good: printerr("  window modes asked for %s, wanted %s" % [shell.window_modes, want])
	shell.free()
	return good


class Shell extends Node:
	var settings := {"reduce_motion": true, "volume": 0.8, "battle_aa": "fsr2_native"}
	func has_campaign() -> bool: return true
	func save_settings() -> void: pass

class PreviewTitle extends Title:
	func _save_summary() -> Dictionary:
		var run := {"fac": "meridian", "sector": 3.0, "map": {"fac": "meridian"}, "fleet": [{"uid": "s1"}, {"uid": "s2"}, {"uid": "s3"}]}
		return {"has_run": true, "brokenRun": false, "playtest": true,
			"preview": _run_preview(run, TablesLoader.RULES_TABLES_PATH)}

class Chart extends Node:
	var campaign := Campaign.new()
	func _C(): return campaign
	func _reduce_motion() -> bool: return true


func _check_front_screens() -> bool:
	var saved_scale := UiScale.player
	var errors := []
	for size in [Vector2i(1280, 720), Vector2i(1920, 1080)]:
		root.size = size
		for scale in [0.9, 1.0, 1.15, 1.3]:
			UiScale.set_player(scale)
			await _title_and_settings(errors)
			await _loading(errors)
	UiScale.set_player(saved_scale)
	for error in errors: printerr("FAIL: ", error)
	return errors.is_empty()


func _check(errors: Array, ok: bool, message: String) -> void:
	if not ok: errors.append("%s at %s: %s" % [root.size, UiScale.player, message])


func _settle() -> void:
	for i in 5: await process_frame


func _title_and_settings(errors: Array) -> void:
	var shell := Shell.new()
	root.add_child(shell)
	var title := PreviewTitle.new()
	title.main = shell
	shell.add_child(title)
	await _settle()
	var menu := title.menu
	var first := menu.get_child(0) as Button
	var preview := menu.get_node("RunPreview") as Label
	var buttons := menu.find_children("*", "Button", false, false)
	_check(errors, preview.text == "Meridian Directorate  ·  Sector III  ·  3 ships"
		and preview.get_line_count() == 1 and preview.position.y >= first.size.y, "saved fleet under Continue")
	_check(errors, menu.get_global_rect().end.y < title.playtest_lbl.get_global_rect().position.y, "menu clears playtest note")
	_check(errors, first.get_node("FocusRule").visible, "Continue has the initial focus rule")
	buttons[1].grab_focus()
	_check(errors, not first.get_node("FocusRule").visible and buttons[1].get_node("FocusRule").visible,
		"focus rule follows the keyboard")
	buttons[2].mouse_entered.emit()
	var shown := buttons.filter(func(b: Button) -> bool: return b.get_node("FocusRule").visible)
	_check(errors, shown.size() == 1 and shown[0] == buttons[2], "mouse hover moves the single ember accent")
	buttons[2].mouse_exited.emit()
	shown = buttons.filter(func(b: Button) -> bool: return b.get_node("FocusRule").visible)
	_check(errors, shown.size() == 1 and shown[0] == buttons[1], "mouse exit returns the accent to focus")
	buttons[2].mouse_entered.emit()
	first.grab_focus()
	shown = buttons.filter(func(b: Button) -> bool: return b.get_node("FocusRule").visible)
	_check(errors, shown.size() == 1 and shown[0] == first, "keyboard focus overrides hover cleanly")
	buttons[2].mouse_entered.emit()
	title._rebuild()
	await _settle()
	menu = title.menu
	first = menu.get_child(0) as Button
	buttons = menu.find_children("*", "Button", false, false)
	shown = buttons.filter(func(b: Button) -> bool: return b.get_node("FocusRule").visible)
	_check(errors, shown.size() == 1 and shown[0] == first, "rebuild resets to one ember accent on the primary action")
	var divider := menu.get_node("RunDivider")
	_check(errors, buttons[1].get_index() < divider.get_index() and divider.get_index() < buttons[2].get_index(),
		"divider between New run and Quick battle")
	title._settings()
	await _settle()
	var controls := {}
	for c in title.settings_panel.find_children("*", "Control", true, false):
		if c.has_meta("setting_key"): controls[c.get_meta("setting_key")] = c
	var toggle: Button = controls.sound
	var thumb := toggle.get_node("Switch/Knob") as Control   # ST-4 (issue 3892): the kit's slide-switch knob
	var start := thumb.position.x
	toggle.pressed.emit()
	_check(errors, thumb.position.x < start and toggle.text == "Off", "switch moves with its value")
	var choice: Button = controls.battle_aa
	var arrow := choice.get_node("NextChoice") as Control   # ST-4: the value box's thin chevron
	var width := choice.get_theme_font("font").get_string_size(choice.text, HORIZONTAL_ALIGNMENT_LEFT, -1, choice.get_theme_font_size("font_size")).x
	_check(errors, arrow.position.x >= (choice.size.x + width) / 2 and choice.get_global_rect().encloses(arrow.get_global_rect()),
		"step marker clears the longest AA choice")
	for key in ["volume", "music_volume", "effects_volume", "tactical_volume"]:
		var slider: HSlider = controls[key]
		var value := slider.get_parent().get_node("VolumeValue") as Label
		_check(errors, value.horizontal_alignment == HORIZONTAL_ALIGNMENT_RIGHT and value.get_theme_font("font") == Kit.mono_font()
			and value.text == "%d%%" % roundi(slider.value * 100), "initial mono value for " + key)
		slider.value = 0.45
		_check(errors, value.text == "45%" and value.get_global_rect().end.x <= slider.global_position.x, "live value for " + key)
	shell.free()


func _loading(errors: Array) -> void:
	var plain := Loading.new()
	root.add_child(plain)
	await _settle()
	var activity := plain.find_child("Activity", true, false) as ColorRect
	var start := activity.anchor_left
	plain._process(0.2)
	_check(errors, activity.anchor_left != start and plain.find_child("Destination", true, false).text == "Sector chart",
		"standalone cover has a default and moving activity rule")
	_check(errors, plain.find_child("RegionEmblem", true, false) != null and plain.find_child("FactionCrest", true, false) == null,
		"standalone cover falls back to region emblem")
	plain.free()
	var chart := Chart.new()
	root.add_child(chart)
	chart.campaign.RUN = {"sector": 2, "fac": "meridian", "map": {"region": "nebula"}}
	chart.campaign.REGIONS = {"nebula": {"n": "Ion nebula"}}
	var cover := Loading.new()
	chart.add_child(cover)
	await _settle()
	activity = cover.find_child("Activity", true, false)
	start = activity.anchor_left
	cover._process(0.3)
	_check(errors, activity.anchor_left == start and cover.reduce_motion, "Reduce motion keeps the rule still")
	_check(errors, cover.find_child("Destination", true, false).text == "Sector II   /   Ion nebula", "live map context")
	var crest := cover.find_child("FactionCrest", true, false) as TextureRect
	_check(errors, crest != null and crest.texture != null and cover.find_child("RegionEmblem", true, false) == null,
		"recognized faction shows faction crest framing")
	for l in cover.find_children("*", "Label", true, false):
		_check(errors, not l.text.contains("%"), "no simulated progress")
	cover.free()
	for bad_fac in ["unknown_fac", null]:
		chart.campaign.RUN = {"sector": 2, "fac": bad_fac, "map": {"region": "nebula"}}
		var fallback := Loading.new()
		chart.add_child(fallback)
		await _settle()
		_check(errors, fallback.find_child("FactionCrest", true, false) == null and fallback.find_child("RegionEmblem", true, false) != null,
			"invalid or null faction falls back to region emblem safely")
		fallback.free()
	chart.campaign.RUN = {"sector": 2, "map": {"region": "nebula"}}
	var missing := Loading.new()
	chart.add_child(missing)
	await _settle()
	_check(errors, missing.find_child("FactionCrest", true, false) == null and missing.find_child("RegionEmblem", true, false) != null,
		"missing faction falls back to region emblem safely")
	chart.free()


func _check_recovery() -> bool:
	var path := Main.SETTINGS_PATH
	var backup := '{"quality":"low","music_volume":0.25,"reduce_motion":true}'
	var f := FileAccess.open(path + ".bak", FileAccess.WRITE)
	f.store_string(backup)
	f.close()
	var map := preload("res://ui/campaign/campaign_ui.gd").new()
	var ok := true
	var invalid := ['{"music_volume":[]}', '{"music_volume":', '{"volume":-0.1}', '{"tactical_volume":1.1}',
		'{"effects_volume":"0.5"}', '{"sound":1}', '{"ui_scale":2}', '{"battle_log_enabled":null}',
		'{"fps_cap":61}', '{"battle_aa":"fsr3"}', '{"ai":"easy"}', '{"shake":-1}', '{"speed":0}',
		'{"quality":"ultra"}', '{"render_scale":0.2}', '{"movement":"fast"}', '{"cine":"everything"}']
	for text in invalid:
		f = FileAccess.open(path, FileAccess.WRITE)
		f.store_string(text)
		f.close()
		var main := TestMain.new()
		main._load_settings()
		ok = ok and main.settings.music_volume == 0.25 and main.settings.reduce_motion and map._load_map_quality() == "low"
		main.free()
	map.free()
	ok = ok and Main._write_settings('{"volume":0.3}', path) and FileAccess.get_file_as_string(path + ".bak") == backup
	var blocked := ProjectSettings.globalize_path(path + ".bak.tmp")
	DirAccess.make_dir_absolute(blocked)
	ok = ok and not Main._write_settings('{"volume":0.8}', path) and FileAccess.get_file_as_string(path + ".bak") == backup
	DirAccess.remove_absolute(blocked)
	for suffix in ["", ".bak"]:
		f = FileAccess.open(path + suffix, FileAccess.WRITE)
		f.store_string('{"music_volume":[],"reduce_motion":true,"battle_log_collapsed":false}')
		f.close()
	var partial := TestMain.new()
	partial._load_settings()
	ok = ok and partial.settings.music_volume == 0.7 and partial.settings.reduce_motion and not partial.settings.battle_log_collapsed
	partial.free()
	return ok


func _comfort_matches(sc, motion: bool, flashing: bool) -> bool:
	return sc != null and sc.world != null and sc.gfx != null and sc.reduce_motion == motion and sc.reduce_flashing == flashing \
		and sc.gfx.reduce_motion == motion and sc.gfx.reduce_flashing == flashing and sc.gfx.shake_scale == 0.5 \
		and sc.world._sky_preview_cfg.get("reduce_motion") == motion and sc.world._sky_preview_cfg.get("reduce_flashing") == flashing


func _row_button(panel: Control, label: String) -> Button:
	for item in panel.find_children("*", "Label", true, false):
		if item.text == label:
			return item.get_parent().get_child(1) as Button
	return null
