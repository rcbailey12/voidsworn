extends CanvasLayer
# Issue 4121: Global F9 Playtest Note Box with pre-popup clean screenshot capture, auto-pause,
# 1-click tag chips, live game state context collection, and AI-agent-ready session logs.
# Zero static GPU state and zero per-frame _process cost while closed and idle.

const UiScale := preload("res://ui/ui_scale.gd")
const UiF2 := preload("res://ui/theme/ui_f2_theme.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const ModalFocus := preload("res://ui/theme/modal_focus.gd")
const Provenance := preload("res://tools/picture_provenance.gd")

const TAGS := ["Bug", "Visual", "Audio", "Feel", "UI"]
const LAYER_INDEX := 120
const MAX_ANCESTOR_STEPS := 6
const RECENT_LOG_LIMIT := 20
const TOAST_HOLD_MS := 1600
const TOAST_FADE_MS := 450
const TOAST_REDUCE_MOTION_MS := 2000
const SETTINGS_KEYS := ["quality", "ui_scale", "render_scale", "sound", "music", "vsync", "fps_cap"]
const PLACEHOLDER_TEXT := "Type a note, bug, or tweak idea... (Ctrl+Enter to save, Esc to cancel)"
const QUICK_BOOKMARK_TEXT := "Quick bookmark"
const ENGINE_LOG_NAME := "godot.log"   # issue 4287: the copy of this run's engine log beside the notes

signal note_saved(record: Dictionary)
signal modal_opened()
signal modal_closed(saved: bool)

var main: Node = null
# Optional test hook: Callable() -> Image, called before showing the popup on F9.
var capture_image_override: Callable = Callable()
# Optional test hook: the engine log to copy, in place of the one the project settings name.
var engine_log_override := ""

var _is_open := false
var _opening := false
var _prev_paused := false
var _prev_focus: WeakRef = null
var _focus_trap: Node = null

var _pending_image: Image = null
var _pending_screen := "unknown"
var _pending_context := {}
var _pending_subtitle := ""
var _pending_window_size := Vector2i.ZERO

var _selected_tags := {}
var _session_dir := ""
var _session_name := ""
var _log_marker := ""
var _log_marker_seen := false
var _saved_log_source := ""
var _log_part := 1
var _active_part := ""
var _log_warning := ""
var _notes_root := ""
var _note_index := 0

var _k := 1.0
var _built_vs := Vector2.ZERO
var _built_k := 0.0

var _modal_root: Control = null
var _dim: ColorRect = null
var _card: PanelContainer = null
var _title_lbl: Label = null
var _subtitle_lbl: Label = null
var _tag_buttons := {}
var _text_edit: TextEdit = null
var _error_lbl: Label = null
var _error_text := ""
var _cancel_btn: Button = null
var _save_btn: Button = null

var _toast_root: Control = null
var _toast_panel: PanelContainer = null
var _toast_title: Label = null
var _toast_hint: Label = null
var _toast_active := false
var _toast_start_ms := 0
var _toast_reduce_motion := false


func _ready() -> void:
	layer = LAYER_INDEX
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	var vp := get_viewport()
	if vp != null and not vp.size_changed.is_connected(_on_viewport_resized):
		vp.size_changed.connect(_on_viewport_resized)


func _exit_tree() -> void:
	var vp := get_viewport()
	if vp != null and vp.size_changed.is_connected(_on_viewport_resized):
		vp.size_changed.disconnect(_on_viewport_resized)
	_detach_focus_trap()
	_pending_image = null
	_pending_context.clear()
	_toast_active = false
	set_process(false)
	if _note_index > 0:
		_copy_engine_log("closing")   # the run up to the close, not only up to the last note
	if _is_open or _opening:
		_is_open = false
		_opening = false
		var tree := get_tree()
		if tree != null:
			tree.paused = _prev_paused
	_prev_focus = null


func px(v: float) -> int:
	return UiScale.px(v, _k)


func is_modal_open() -> bool:
	return _is_open


func get_session_dir() -> String:
	return _session_dir


func get_note_count() -> int:
	return _note_index


func get_text_edit() -> TextEdit:
	return _text_edit


func get_tag_button(tag: String) -> Button:
	return _tag_buttons.get(tag, null)


func get_card() -> PanelContainer:
	return _card


func get_error_label() -> Label:
	return _error_lbl


func get_error_text() -> String:
	return _error_text


func is_toast_visible() -> bool:
	return _toast_active and _toast_panel != null and is_instance_valid(_toast_panel) and _toast_panel.visible


func _input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var ke := event as InputEventKey
	if not ke.pressed:
		return
	var plain_f9 := ke.keycode == KEY_F9 and not ke.ctrl_pressed and not ke.alt_pressed and not ke.shift_pressed and not ke.meta_pressed
	if _opening:
		if plain_f9 or ke.keycode == KEY_ESCAPE:
			var vp_wait := get_viewport()
			if vp_wait != null:
				vp_wait.set_input_as_handled()
		return
	if not _is_open:
		if plain_f9 and not ke.echo:
			var vp := get_viewport()
			if vp != null:
				vp.set_input_as_handled()
			open_note()
		return
	if plain_f9 and not ke.echo:
		var vp := get_viewport()
		if vp != null:
			vp.set_input_as_handled()
		_focus_text_edit()
		return
	if ke.keycode == KEY_ESCAPE and not ke.echo:
		var vp := get_viewport()
		if vp != null:
			vp.set_input_as_handled()
		cancel_note()
		return
	var is_enter := ke.keycode == KEY_ENTER or ke.keycode == KEY_KP_ENTER
	if is_enter and (ke.ctrl_pressed or ke.meta_pressed) and not ke.echo:
		var vp := get_viewport()
		if vp != null:
			vp.set_input_as_handled()
		save_note()
		return


func _unhandled_input(event: InputEvent) -> void:
	if not _is_open:
		return
	if event is InputEventKey or event is InputEventMouseButton or event is InputEventMouseMotion or event is InputEventJoypadButton or event is InputEventJoypadMotion:
		var vp := get_viewport()
		if vp != null:
			vp.set_input_as_handled()


func _process(_delta: float) -> void:
	if not _toast_active:
		set_process(false)
		return
	if _toast_panel == null or not is_instance_valid(_toast_panel):
		_toast_active = false
		set_process(false)
		return
	var elapsed := Time.get_ticks_msec() - _toast_start_ms
	if _toast_reduce_motion:
		if elapsed >= TOAST_REDUCE_MOTION_MS:
			_hide_toast()
		return
	var total := TOAST_HOLD_MS + TOAST_FADE_MS
	if elapsed >= total:
		_hide_toast()
	elif elapsed > TOAST_HOLD_MS:
		var frac := clampf(1.0 - float(elapsed - TOAST_HOLD_MS) / float(TOAST_FADE_MS), 0.0, 1.0)
		_toast_panel.modulate.a = frac
	else:
		_toast_panel.modulate.a = 1.0


func open_note() -> void:
	if _is_open:
		_focus_text_edit()
		return
	if _opening:
		return
	var vp := get_viewport()
	var tree := get_tree()
	if vp == null or tree == null:
		return
	# Step 1: Hide any visible Saved toast BEFORE capturing the framebuffer so rapid repeat F9
	# captures never include the toast.
	var had_toast := is_toast_visible()
	_hide_toast()
	var vs := vp.get_visible_rect().size
	_pending_window_size = Vector2i(int(round(vs.x)), int(round(vs.y)))
	# Step 2: Snapshot live context immediately at the F9 moment.
	var snap := collect_context()
	_pending_screen = str(snap.get("screen", "unknown"))
	_pending_context = snap.get("context", {}) if snap.get("context") is Dictionary else {}
	_pending_subtitle = format_subtitle(_pending_screen, _pending_context)
	# Step 3: Record pause state and focus owner before pausing/opening.
	_prev_paused = tree.paused
	var fo := vp.gui_get_focus_owner()
	if fo != null and is_instance_valid(fo) and not fo.is_queued_for_deletion():
		_prev_focus = weakref(fo)
	else:
		_prev_focus = null
	tree.paused = true
	# In windowed rendering, wait one drawn frame after hiding an active toast so it clears from the framebuffer.
	if had_toast and DisplayServer.get_name() != "headless" and DisplayServer.window_can_draw() and RenderingServer.render_loop_enabled and not capture_image_override.is_valid():
		_opening = true
		await RenderingServer.frame_post_draw
		if not _opening:
			return
		_opening = false
		if not is_inside_tree() or is_queued_for_deletion():
			return
	# Step 4: Capture clean framebuffer BEFORE the modal popup becomes visible.
	_pending_image = _capture_pre_popup_image()
	# Step 5: Build or sync modal UI at the current window size and UI scale.
	_ensure_modal_ui(false)
	_selected_tags.clear()
	for tag in TAGS:
		var btn: Button = _tag_buttons.get(tag, null)
		if btn != null and is_instance_valid(btn):
			btn.set_pressed_no_signal(false)
			_style_tag_button(btn, false)
	_clear_modal_error()
	if _subtitle_lbl != null and is_instance_valid(_subtitle_lbl):
		_subtitle_lbl.text = _pending_subtitle
	if _text_edit != null and is_instance_valid(_text_edit):
		_text_edit.text = ""
	if _note_index > 0:
		_copy_engine_log("opening the note box")   # the folder is made by the first saved note, never by opening the box
	_modal_root.visible = true
	_is_open = true
	_detach_focus_trap()
	_focus_trap = ModalFocus.attach(_modal_root, _text_edit)
	_focus_text_edit()
	call_deferred("_focus_text_edit")
	modal_opened.emit()


func cancel_note() -> void:
	if _opening:
		_opening = false
		var tree := get_tree()
		if tree != null:
			tree.paused = _prev_paused
		return
	if not _is_open:
		return
	_close_modal(false)


func save_note() -> Dictionary:
	if not _is_open:
		return {"ok": false, "error": "modal is not open", "record": {}}
	var raw_text := _text_edit.text if (_text_edit != null and is_instance_valid(_text_edit)) else ""
	var cleaned_text := raw_text.strip_edges()
	var tags := _active_tags()
	if cleaned_text.is_empty() and tags.is_empty():
		cleaned_text = QUICK_BOOKMARK_TEXT
	_clear_modal_error()
	var session_info := _ensure_session_dir()
	var session_dir: String = str(session_info.get("dir", ""))
	if not bool(session_info.get("ok", false)) or session_dir.is_empty():
		var dir_err := str(session_info.get("error", "could not create playtest notes directory"))
		push_warning("[playtest_notes] %s; note not written." % dir_err)
		_show_modal_error("Could not save note: %s. Fix and retry or press Esc." % dir_err)
		return {"ok": false, "error": dir_err, "record": {}}
	var candidate_index := _note_index + 1
	var write_res := _write_note_files(session_dir, candidate_index, tags, cleaned_text)
	if not bool(write_res.get("ok", false)):
		var write_err := str(write_res.get("error", "write failed"))
		push_warning("[playtest_notes] Save failed: %s" % write_err)
		_show_modal_error("Could not save note: %s. Fix and retry or press Esc." % write_err)
		return {"ok": false, "error": write_err, "record": {}}
	var record: Dictionary = write_res.get("record", {})
	_note_index = candidate_index
	var saved_index := _note_index
	var saved_session := _session_name
	_close_modal(true)
	_show_toast("Saved note #%d" % saved_index, "playtest_notes/%s" % saved_session)
	note_saved.emit(record)
	return {"ok": true, "error": "", "record": record}


func _write_note_files(session_dir: String, candidate_index: int, tags: Array[String], cleaned_text: String) -> Dictionary:
	var note_id := "note_%03d" % candidate_index
	var json_path := session_dir.path_join(note_id + ".json")
	var md_path := session_dir.path_join("notes.md")
	if DirAccess.dir_exists_absolute(json_path):
		return {"ok": false, "error": "cannot write %s.json (path is a directory)" % note_id, "record": {}}
	if DirAccess.dir_exists_absolute(md_path):
		return {"ok": false, "error": "cannot write notes.md (path is a directory)", "record": {}}
	if FileAccess.file_exists(md_path):
		var probe_md := FileAccess.open(md_path, FileAccess.READ)
		if probe_md == null:
			return {"ok": false, "error": "could not read existing notes.md", "record": {}}
		probe_md.close()
	var ts_utc := Time.get_datetime_string_from_system(true) + "Z"
	var ts_local := Time.get_datetime_string_from_system(false)
	var screenshot_file := ""
	var png_path := ""
	var wrote_png := false
	if _pending_image != null and not _pending_image.is_empty():
		var png_name := note_id + ".png"
		png_path = session_dir.path_join(png_name)
		if DirAccess.dir_exists_absolute(png_path):
			return {"ok": false, "error": "cannot write %s (path is a directory)" % png_name, "record": {}}
		var use_footer := _pending_image.get_height() < 160
		var save_err := Provenance.save_png(_pending_image, png_path, Provenance.capture_stage(), use_footer, false)
		if save_err != OK:
			_cleanup_failed_note_artifacts(png_path, "")
			return {"ok": false, "error": "could not save screenshot %s (err %d)" % [png_name, save_err], "record": {}}
		screenshot_file = png_name
		wrote_png = true
	var log_name := _copy_engine_log("writing " + note_id)
	var record := {
		"id": note_id,
		"index": candidate_index,
		"timestamp_utc": ts_utc,
		"timestamp_local": ts_local,
		"tags": tags,
		"text": cleaned_text,
		"screenshot": screenshot_file,
		"engine_log": log_name,
		"log_warning": _log_warning,
		"screen": _pending_screen,
		"window_size": [_pending_window_size.x, _pending_window_size.y],
		"settings": _collect_settings_subset(),
		"context": _pending_context.duplicate(true),
	}
	var json_text := JSON.stringify(record, "  ") + "\n"
	if not _write_text_atomic(json_path, json_text):
		_cleanup_failed_note_artifacts(png_path if wrote_png else "", "")
		return {"ok": false, "error": "could not write %s.json" % note_id, "record": {}}
	var md_res := _append_markdown_entry(md_path, record, _pending_subtitle)
	if not bool(md_res.get("ok", false)):
		_cleanup_failed_note_artifacts(png_path if wrote_png else "", json_path)
		return {"ok": false, "error": str(md_res.get("error", "could not write notes.md")), "record": {}}
	if not _notes_root.is_empty():
		var latest_path := _notes_root.path_join("LATEST_SESSION.txt")
		if not _write_text_atomic(latest_path, session_dir + "\n"):
			push_warning("[playtest_notes] Failed to update %s" % latest_path)
	return {"ok": true, "error": "", "record": record}


static func _cleanup_failed_note_artifacts(png_path: String, json_path: String) -> void:
	if not json_path.is_empty() and FileAccess.file_exists(json_path) and not DirAccess.dir_exists_absolute(json_path):
		DirAccess.remove_absolute(json_path)
	if not png_path.is_empty():
		if FileAccess.file_exists(png_path) and not DirAccess.dir_exists_absolute(png_path):
			DirAccess.remove_absolute(png_path)
		var sidecar := png_path + ".provenance.json"
		if FileAccess.file_exists(sidecar) and not DirAccess.dir_exists_absolute(sidecar):
			DirAccess.remove_absolute(sidecar)


func _show_modal_error(msg: String) -> void:
	_error_text = msg
	if _error_lbl != null and is_instance_valid(_error_lbl):
		_error_lbl.text = msg
		_error_lbl.visible = not msg.is_empty()


func _clear_modal_error() -> void:
	_error_text = ""
	if _error_lbl != null and is_instance_valid(_error_lbl):
		_error_lbl.text = ""
		_error_lbl.visible = false


func _close_modal(saved: bool) -> void:
	_is_open = false
	_pending_image = null
	_pending_context.clear()
	_clear_modal_error()
	_detach_focus_trap()
	if _text_edit != null and is_instance_valid(_text_edit) and _text_edit.has_focus():
		_text_edit.release_focus()
	if _modal_root != null and is_instance_valid(_modal_root):
		_modal_root.visible = false
	var tree := get_tree()
	if tree != null:
		tree.paused = _prev_paused
	if _prev_focus != null:
		var prev = _prev_focus.get_ref()
		if prev != null and is_instance_valid(prev) and prev is Control and not prev.is_queued_for_deletion():
			var c := prev as Control
			if c.is_inside_tree() and c.is_visible_in_tree() and c.focus_mode != Control.FOCUS_NONE:
				c.grab_focus()
	_prev_focus = null
	modal_closed.emit(saved)


func _focus_text_edit() -> void:
	if _is_open and _text_edit != null and is_instance_valid(_text_edit) and _text_edit.is_inside_tree() and _text_edit.is_visible_in_tree():
		_text_edit.grab_focus()


func _detach_focus_trap() -> void:
	if _focus_trap != null and is_instance_valid(_focus_trap):
		var p := _focus_trap.get_parent()
		if p != null:
			p.remove_child(_focus_trap)
		_focus_trap.queue_free()
	_focus_trap = null


func _capture_pre_popup_image() -> Image:
	if capture_image_override.is_valid():
		var injected = capture_image_override.call()
		if injected != null and is_instance_valid(injected) and injected is Image and not (injected as Image).is_empty():
			return injected as Image
		return null
	if DisplayServer.get_name() == "headless":
		return null
	var vp := get_viewport()
	if vp == null:
		return null
	var tex := vp.get_texture()
	if tex == null:
		return null
	var img := tex.get_image()
	if img == null or img.is_empty():
		return null
	return img


# ---------------------------------------------------------------- UI layout

func _on_viewport_resized() -> void:
	if _is_open:
		_ensure_modal_ui(true)
	if _toast_active and _toast_root != null and is_instance_valid(_toast_root):
		_rebuild_toast_layout()


func _ensure_modal_ui(preserve_draft: bool) -> void:
	var vp := get_viewport()
	var vs := vp.get_visible_rect().size if vp != null else Vector2(1920.0, 1080.0)
	if vs.x <= 0.0 or vs.y <= 0.0:
		vs = Vector2(1920.0, 1080.0)
	var k := UiScale.k_for(vs)
	if _modal_root != null and is_instance_valid(_modal_root) and vs == _built_vs and absf(k - _built_k) < 0.004:
		return
	var saved_text := ""
	var saved_tags := {}
	var saved_error := ""
	if preserve_draft:
		if _text_edit != null and is_instance_valid(_text_edit):
			saved_text = _text_edit.text
		saved_tags = _selected_tags.duplicate()
		saved_error = _error_text
	var was_open := _is_open
	if _modal_root != null and is_instance_valid(_modal_root):
		_detach_focus_trap()
		remove_child(_modal_root)
		_modal_root.queue_free()
	_modal_root = null
	_error_lbl = null
	_tag_buttons.clear()
	_built_vs = vs
	_built_k = k
	_k = k
	_build_modal_ui(vs)
	if preserve_draft:
		if _subtitle_lbl != null and is_instance_valid(_subtitle_lbl):
			_subtitle_lbl.text = _pending_subtitle
		if _text_edit != null and is_instance_valid(_text_edit):
			_text_edit.text = saved_text
		_selected_tags = saved_tags
		for tag in TAGS:
			var active := bool(_selected_tags.get(tag, false))
			var btn: Button = _tag_buttons.get(tag, null)
			if btn != null and is_instance_valid(btn):
				btn.set_pressed_no_signal(active)
				_style_tag_button(btn, active)
		if not saved_error.is_empty():
			_show_modal_error(saved_error)
		if was_open:
			_modal_root.visible = true
			_focus_trap = ModalFocus.attach(_modal_root, _text_edit)
			_focus_text_edit()


func _build_modal_ui(vs: Vector2) -> void:
	_modal_root = Control.new()
	_modal_root.name = "PlaytestNoteModal"
	_modal_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_modal_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_modal_root.theme = UiF2.build_theme(_k)
	_modal_root.visible = false
	add_child(_modal_root)

	_dim = ColorRect.new()
	_dim.name = "BackdropDim"
	_dim.color = UiF2.BACKDROP_SHADE
	_dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_modal_root.add_child(_dim)

	var center := CenterContainer.new()
	center.name = "CardCenter"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_PASS
	_modal_root.add_child(center)

	_card = PanelContainer.new()
	_card.name = "NoteCard"
	_card.mouse_filter = Control.MOUSE_FILTER_STOP
	T3.frame(_card, T3.IDENTITY, _k)
	var max_w := maxf(float(px(320.0)), vs.x - float(px(48.0)))
	var card_w := minf(float(px(580.0)), max_w)
	var max_h := maxf(float(px(260.0)), vs.y - float(px(48.0)))
	var card_h := minf(float(px(360.0)), max_h)
	_card.custom_minimum_size = Vector2(card_w, card_h)
	center.add_child(_card)

	var col := VBoxContainer.new()
	col.name = "CardColumn"
	col.add_theme_constant_override("separation", px(10.0))
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_card.add_child(col)

	var head := VBoxContainer.new()
	head.name = "Header"
	head.add_theme_constant_override("separation", px(4.0))
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(head)

	_title_lbl = Label.new()
	_title_lbl.name = "TitleLabel"
	_title_lbl.text = "Playtest Note"
	_title_lbl.add_theme_font_override("font", GS.sheet_medium())
	_title_lbl.add_theme_font_size_override("font_size", px(24.0))
	_title_lbl.add_theme_color_override("font_color", T3.colour(&"text"))
	_title_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(_title_lbl)

	_subtitle_lbl = Label.new()
	_subtitle_lbl.name = "ContextSubtitle"
	_subtitle_lbl.text = ""
	_subtitle_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_subtitle_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_subtitle_lbl.add_theme_font_override("font", GS.num())
	_subtitle_lbl.add_theme_font_size_override("font_size", px(17.0))
	_subtitle_lbl.add_theme_color_override("font_color", T3.colour(&"text_quiet"))
	_subtitle_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(_subtitle_lbl)

	col.add_child(T3.tick_divider(_k, T3.UTILITY, true))

	var tags_flow := HFlowContainer.new()
	tags_flow.name = "TagChips"
	tags_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tags_flow.add_theme_constant_override("h_separation", px(8.0))
	tags_flow.add_theme_constant_override("v_separation", px(6.0))
	col.add_child(tags_flow)

	for tag in TAGS:
		var chip := Button.new()
		chip.name = "Tag_" + tag
		chip.text = tag
		chip.toggle_mode = true
		chip.focus_mode = Control.FOCUS_ALL
		_style_tag_button(chip, false)
		chip.toggled.connect(_on_tag_toggled.bind(tag, chip))
		tags_flow.add_child(chip)
		_tag_buttons[tag] = chip

	_text_edit = TextEdit.new()
	_text_edit.name = "NoteInput"
	_text_edit.placeholder_text = PLACEHOLDER_TEXT
	_text_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_text_edit.scroll_smooth = true
	_text_edit.focus_mode = Control.FOCUS_ALL
	_text_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_text_edit.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var edit_h := clampf(float(px(136.0)), float(px(88.0)), maxf(float(px(88.0)), max_h * 0.42))
	_text_edit.custom_minimum_size = Vector2(0.0, edit_h)
	_text_edit.add_theme_font_override("font", GS.sheet_body())
	_text_edit.add_theme_font_size_override("font_size", px(18.0))
	_text_edit.add_theme_color_override("font_color", UiF2.TEXT_PRIMARY)
	_text_edit.add_theme_color_override("font_placeholder_color", UiF2.TEXT_MUTED)
	_text_edit.add_theme_color_override("caret_color", UiF2.EMBER)
	_text_edit.add_theme_color_override("selection_color", Color(UiF2.EMBER_DEEP, 0.45))
	_text_edit.add_theme_stylebox_override("normal", UiF2.trough_box(_k, 12.0, 10.0))
	_text_edit.add_theme_stylebox_override("focus", UiF2.focus_box(_k))
	col.add_child(_text_edit)

	_error_lbl = Label.new()
	_error_lbl.name = "ErrorLabel"
	_error_lbl.text = ""
	_error_lbl.visible = false
	_error_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_error_lbl.add_theme_font_override("font", GS.sheet_body())
	_error_lbl.add_theme_font_size_override("font_size", px(17.0))
	_error_lbl.add_theme_color_override("font_color", T3.colour(&"danger"))
	_error_lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_error_lbl)

	var footer := HBoxContainer.new()
	footer.name = "Footer"
	footer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_theme_constant_override("separation", px(12.0))
	col.add_child(footer)

	_cancel_btn = Button.new()
	_cancel_btn.name = "CancelButton"
	_cancel_btn.text = "Cancel"
	_cancel_btn.tooltip_text = "Cancel (Esc)"
	T3.button(_cancel_btn, _k, "cmd", 18.0)
	_cancel_btn.pressed.connect(cancel_note)
	footer.add_child(_cancel_btn)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	footer.add_child(spacer)

	_save_btn = Button.new()
	_save_btn.name = "SaveButton"
	_save_btn.text = "Save Note"
	_save_btn.tooltip_text = "Save Note (Ctrl+Enter)"
	T3.go(_save_btn, _k, 18.0)
	_save_btn.pressed.connect(save_note)
	footer.add_child(_save_btn)


func _on_tag_toggled(pressed: bool, tag: String, btn: Button) -> void:
	if pressed:
		_selected_tags[tag] = true
	else:
		_selected_tags.erase(tag)
	if is_instance_valid(btn):
		_style_tag_button(btn, pressed)


func _style_tag_button(btn: Button, active: bool) -> void:
	T3.wire_pick(btn, active, _k, 17.0)
	if active:
		var lit := T3.art_box("t3_cmd_active", _k)
		if btn.has_meta("t3_boxes"):
			var boxes = btn.get_meta("t3_boxes")
			if boxes is Dictionary:
				(boxes as Dictionary)["pressed"] = lit
				(boxes as Dictionary)["hover_pressed"] = lit
		btn.add_theme_stylebox_override("pressed", lit)
		btn.add_theme_stylebox_override("hover_pressed", lit)
		btn.add_theme_color_override("font_color", UiF2.EMBER_CORE)
		btn.add_theme_color_override("font_hover_color", UiF2.TEXT_BRIGHT)
		btn.add_theme_color_override("font_pressed_color", UiF2.EMBER_CORE)
		btn.add_theme_color_override("font_hover_pressed_color", UiF2.TEXT_BRIGHT)
	else:
		var pressed_box := T3.art_box("t3_cmd_pressed", _k)
		if btn.has_meta("t3_boxes"):
			var boxes = btn.get_meta("t3_boxes")
			if boxes is Dictionary:
				(boxes as Dictionary)["pressed"] = pressed_box
				(boxes as Dictionary)["hover_pressed"] = pressed_box
		btn.remove_theme_stylebox_override("pressed")
		btn.remove_theme_stylebox_override("hover_pressed")
		btn.remove_theme_color_override("font_hover_color")
		btn.remove_theme_color_override("font_hover_pressed_color")
		btn.add_theme_color_override("font_color", T3.colour(&"text_quiet"))
		btn.add_theme_color_override("font_pressed_color", UiF2.TEXT_BRIGHT)


func _active_tags() -> Array[String]:
	var out: Array[String] = []
	for tag in TAGS:
		if bool(_selected_tags.get(tag, false)):
			out.append(tag)
	return out


# ---------------------------------------------------------------- Non-blocking corner toast

func _ensure_toast_ui() -> void:
	var vp := get_viewport()
	var vs := vp.get_visible_rect().size if vp != null else Vector2(1920.0, 1080.0)
	if vs.x <= 0.0 or vs.y <= 0.0:
		vs = Vector2(1920.0, 1080.0)
	_k = UiScale.k_for(vs)
	if _toast_root != null and is_instance_valid(_toast_root):
		_rebuild_toast_layout()
		return
	_toast_root = Control.new()
	_toast_root.name = "PlaytestToastRoot"
	_toast_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_toast_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_toast_root)

	_toast_panel = PanelContainer.new()
	_toast_panel.name = "PlaytestToastPanel"
	_toast_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_panel.visible = false
	_toast_root.add_child(_toast_panel)

	var v := VBoxContainer.new()
	v.name = "ToastColumn"
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	v.add_theme_constant_override("separation", px(2.0))
	_toast_panel.add_child(v)

	_toast_title = Label.new()
	_toast_title.name = "ToastTitle"
	_toast_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_title.add_theme_font_override("font", GS.sheet_medium())
	_toast_title.add_theme_color_override("font_color", UiF2.EMBER_CORE)
	v.add_child(_toast_title)

	_toast_hint = Label.new()
	_toast_hint.name = "ToastHint"
	_toast_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_hint.add_theme_font_override("font", GS.num())
	_toast_hint.add_theme_color_override("font_color", T3.colour(&"text_quiet"))
	v.add_child(_toast_hint)

	_rebuild_toast_layout()


func _rebuild_toast_layout() -> void:
	if _toast_panel == null or not is_instance_valid(_toast_panel):
		return
	var vp := get_viewport()
	var vs := vp.get_visible_rect().size if vp != null else Vector2(1920.0, 1080.0)
	if vs.x <= 0.0 or vs.y <= 0.0:
		vs = Vector2(1920.0, 1080.0)
	_k = UiScale.k_for(vs)
	T3.frame(_toast_panel, T3.UTILITY, _k)
	_toast_panel.anchor_left = 1.0
	_toast_panel.anchor_right = 1.0
	_toast_panel.anchor_top = 0.0
	_toast_panel.anchor_bottom = 0.0
	_toast_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_toast_panel.grow_vertical = Control.GROW_DIRECTION_END
	var margin := float(px(24.0))
	_toast_panel.offset_right = -margin
	_toast_panel.offset_left = -margin
	_toast_panel.offset_top = margin
	_toast_panel.offset_bottom = margin
	if _toast_title != null and is_instance_valid(_toast_title):
		_toast_title.add_theme_font_size_override("font_size", px(18.0))
	if _toast_hint != null and is_instance_valid(_toast_hint):
		_toast_hint.add_theme_font_size_override("font_size", px(17.0))


func _show_toast(title_text: String, hint_text: String) -> void:
	_ensure_toast_ui()
	_toast_title.text = title_text
	_toast_hint.text = hint_text
	_toast_panel.modulate.a = 1.0
	_toast_panel.visible = true
	_toast_active = true
	_toast_start_ms = Time.get_ticks_msec()
	_toast_reduce_motion = T3.reduce_motion_for(self)
	set_process(true)


func _hide_toast() -> void:
	_toast_active = false
	if _toast_panel != null and is_instance_valid(_toast_panel):
		_toast_panel.visible = false
		_toast_panel.modulate.a = 1.0
	set_process(false)


# ---------------------------------------------------------------- Save location & files

static func _norm_dir(p: String) -> String:
	var s := p.strip_edges().replace("\\", "/")
	while s.length() > 1 and s.ends_with("/") and not (s.length() == 3 and s[1] == ":"):
		s = s.left(s.length() - 1)
	if s.length() == 3 and s[1] == ":" and s.ends_with("/"):
		return s
	return s


static func resolve_notes_root_from(env_dir: String, search_starts: Array[String], fallback_dir: String) -> String:
	var env_clean := env_dir.strip_edges()
	if not env_clean.is_empty():
		return _norm_dir(env_clean)
	for raw_start in search_starts:
		var cur := _norm_dir(raw_start)
		if cur.is_empty():
			continue
		for _step in range(MAX_ANCESTOR_STEPS + 1):
			if cur.get_file().to_lower() == "voidsworn_test":
				return cur.path_join("playtest_notes")
			var parent := _norm_dir(cur.get_base_dir())
			if parent.is_empty() or parent == cur:
				break
			cur = parent
	return _norm_dir(fallback_dir)


static func resolve_notes_root() -> String:
	var starts: Array[String] = []
	var exe_dir := OS.get_executable_path().get_base_dir()
	if not exe_dir.is_empty():
		starts.append(exe_dir)
	var res_dir := ProjectSettings.globalize_path("res://")
	if not res_dir.is_empty():
		starts.append(res_dir)
	var fallback := ProjectSettings.globalize_path("user://playtest_notes")
	return resolve_notes_root_from(OS.get_environment("PLAYTEST_NOTES_DIR"), starts, fallback)


func _ensure_session_dir() -> Dictionary:
	if not _session_dir.is_empty() and DirAccess.dir_exists_absolute(_session_dir):
		return {"ok": true, "root": _notes_root, "dir": _session_dir, "name": _session_name, "error": ""}
	var env_override := OS.get_environment("PLAYTEST_NOTES_DIR").strip_edges()
	var primary_root := resolve_notes_root()
	var fallback_root := _norm_dir(ProjectSettings.globalize_path("user://playtest_notes"))
	var candidates: Array[String] = [primary_root]
	if env_override.is_empty() and fallback_root != primary_root:
		candidates.append(fallback_root)
	for root_dir in candidates:
		if root_dir.is_empty() or FileAccess.file_exists(root_dir):
			continue
		if DirAccess.make_dir_recursive_absolute(root_dir) != OK:
			continue
		var dt := Time.get_datetime_dict_from_system(false)
		var base_name := "%04d%02d%02d_%02d%02d%02d" % [
			int(dt.get("year", 2026)),
			int(dt.get("month", 1)),
			int(dt.get("day", 1)),
			int(dt.get("hour", 0)),
			int(dt.get("minute", 0)),
			int(dt.get("second", 0)),
		]
		var chosen_name := base_name
		var chosen_dir := root_dir.path_join(chosen_name)
		var suffix := 2
		while (DirAccess.dir_exists_absolute(chosen_dir) or FileAccess.file_exists(chosen_dir)) and suffix < 1000:
			chosen_name = "%s_%d" % [base_name, suffix]
			chosen_dir = root_dir.path_join(chosen_name)
			suffix += 1
		var existed_before := DirAccess.dir_exists_absolute(chosen_dir)
		if DirAccess.make_dir_recursive_absolute(chosen_dir) != OK:
			continue
		# Verify writability before locking in this root; clean up newly created empty folder on failure.
		var probe := chosen_dir.path_join(".write_probe.tmp")
		var pf := FileAccess.open(probe, FileAccess.WRITE)
		var probe_ok := false
		if pf != null:
			pf.store_string("ok")
			pf.flush()
			probe_ok = pf.get_error() == OK
			pf.close()
			DirAccess.remove_absolute(probe)
		if not probe_ok:
			if FileAccess.file_exists(probe):
				DirAccess.remove_absolute(probe)
			if not existed_before:
				DirAccess.remove_absolute(chosen_dir)
			continue
		_notes_root = root_dir
		_session_name = chosen_name
		_session_dir = chosen_dir
		_log_marker = "[playtest_notes] session %s started (run %d, %d us)" % [chosen_name, OS.get_process_id(), Time.get_ticks_usec()]
		_log_marker_seen = false
		_saved_log_source = ""
		_log_part = 1
		_active_part = ""
		_log_warning = ""
		printerr(_log_marker)
		return {"ok": true, "root": _notes_root, "dir": _session_dir, "name": _session_name, "error": ""}
	return {"ok": false, "root": "", "dir": "", "name": "", "error": "could not create writable playtest notes folder"}


# Issue 4287: Godot keeps only the newest logs in user://logs, and other runs on this PC use that folder up (Playtest 7's
# were lost that way). Keep the intact prefix even when another process rotates the log during play.
# The file at the usual path can be another run's: file logging can be off, or sent elsewhere with --log-file, which the
# engine takes off its argument list, so no script can see it. So this first writes a line only this run could write, and
# keeps the copy only when the line is in it.
# Returns the copy's file name, or "" when there is no log to copy; a note is never held up by its log.
func _copy_engine_log(why: String) -> String:
	if _session_dir.is_empty() or not DirAccess.dir_exists_absolute(_session_dir):
		return ""
	var source := engine_log_override
	if source.is_empty():
		source = ProjectSettings.globalize_path(str(ProjectSettings.get_setting_with_override("debug/file_logging/log_path")))
	var path := _session_dir.path_join(ENGINE_LOG_NAME)
	_log_warning = ""
	if not FileAccess.file_exists(source):
		# A different override has no copy of its own.
		if source == _saved_log_source and FileAccess.file_exists(path):
			_log_warning = "Engine log unavailable. Kept the previous copy."
			return ENGINE_LOG_NAME
		return ""
	# A release build holds print() lines in memory, and an error line writes them out: without this the copy is empty.
	var line := "[playtest_notes] %s: copying the engine log (run %d, %d us)" % [why, OS.get_process_id(), Time.get_ticks_usec()]
	printerr(line)
	var tmp := path + ".tmp"
	if not DirAccess.dir_exists_absolute(path) and DirAccess.copy_absolute(source, tmp) == OK and _ends_near(tmp, line):
		var name := _store_log_snapshot(tmp, path)
		if not name.is_empty():
			if name == ENGINE_LOG_NAME:
				_saved_log_source = source
			return name
	if FileAccess.file_exists(tmp):
		DirAccess.remove_absolute(tmp)
	_log_warning = "Could not verify or save this run's engine log. Any earlier copy was kept."
	push_warning("[playtest_notes] %s Source: %s" % [_log_warning, source])
	return ENGINE_LOG_NAME if FileAccess.file_exists(path) else ""


# Only inspect the private snapshot. The live file can change under us. Compare bytes in
# bounded blocks so even a large log needs no full-file string or per-byte script loop.
func _store_log_snapshot(tmp: String, path: String) -> String:
	var src := FileAccess.open(tmp, FileAccess.READ)
	if src == null:
		return ""
	var size := src.get_length()
	var nul_count := 0
	var found := false
	var overlap := ""
	while src.get_position() < size:
		var pos := src.get_position()
		var count := mini(65536, size - pos)
		var block := src.get_buffer(count)
		if block.size() != count:
			src.close()
			return ""
		nul_count += block.count(0)
		if not found and nul_count == 0:
			var text := overlap + block.get_string_from_ascii()
			found = text.contains(_log_marker)
			overlap = text.right(_log_marker.length())
	src.close()
	var has_original := FileAccess.file_exists(path)
	var reason := ""
	if nul_count > 0:
		reason = "NUL bytes in engine log"
	elif _log_marker_seen and not found:
		reason = "session start marker missing"
	elif has_original:
		reason = _log_prefix_error(tmp, path)
	if reason.is_empty():
		if DirAccess.rename_absolute(tmp, path) != OK:
			return ""
		_log_marker_seen = found
		_active_part = ""
		_log_warning = ""
		return ENGINE_LOG_NAME

	# Compare the bytes that will actually be published. A sparse source can
	# keep the same leading hole through many notes and the closing snapshot.
	var candidate := tmp
	if nul_count > 0:
		candidate = tmp + ".clean"
		if not _save_log_tail(tmp, size - nul_count, candidate):
			return ""
		DirAccess.remove_absolute(tmp)
	var part := _active_part
	if part.is_empty() or not _log_prefix_error(candidate, _session_dir.path_join(part)).is_empty():
		part = "godot_part_%02d.log" % (_log_part + 1)
	var dest := _session_dir.path_join(part)
	if DirAccess.dir_exists_absolute(dest) or (part != _active_part and FileAccess.file_exists(dest)) or DirAccess.rename_absolute(candidate, dest) != OK:
		DirAccess.remove_absolute(candidate)
		return ""
	if part != _active_part:
		_log_part += 1
		_active_part = part
	var status := "Kept godot.log unchanged." if has_original else "No intact godot.log was available."
	_log_warning = "%s. %s Saved the continuation in %s." % [reason, status, part]
	push_warning("[playtest_notes] " + _log_warning)
	return part


static func _log_prefix_error(candidate: String, previous: String) -> String:
	var old := FileAccess.open(previous, FileAccess.READ)
	if old == null:
		return "could not read previous log"
	var src := FileAccess.open(candidate, FileAccess.READ)
	if src == null:
		old.close()
		return "could not read new log"
	var remaining := old.get_length()
	var reason := "log truncated" if src.get_length() < remaining else ""
	while remaining > 0 and reason.is_empty():
		var count := mini(65536, remaining)
		var block := old.get_buffer(count)
		if block.size() != count or block != src.get_buffer(count):
			reason = "log prefix changed"
		remaining -= count
	src.close()
	old.close()
	return reason


static func _save_log_tail(tmp: String, clean_size: int, dest: String) -> bool:
	if clean_size <= 0:
		return false
	var src := FileAccess.open(tmp, FileAccess.READ)
	if src == null:
		return false
	var out := FileAccess.open(dest, FileAccess.WRITE)
	if out == null:
		src.close()
		return false
	var remaining := src.get_length()
	while remaining > 0:
		var block := src.get_buffer(mini(65536, remaining))
		if block.is_empty():
			break
		remaining -= block.size()
		# Skip sparse blocks in bulk. Keep text on both sides of an interior gap,
		# including any UTF-8 character split across two reads.
		var zeros := block.count(0)
		if zeros == block.size():
			continue
		if zeros > 0:
			if block.rfind(0) == zeros - 1:
				block = block.slice(zeros)
			else:
				var used := 0
				for byte in block:
					if byte != 0:
						block[used] = byte
						used += 1
				block.resize(used)
		if not out.store_buffer(block):
			break
	out.flush()
	var ok := remaining == 0 and out.get_error() == OK and out.get_length() == clean_size
	out.close()
	src.close()
	if not ok:
		DirAccess.remove_absolute(dest)
	return ok


# True when the line is in the last 64 KB of the file. Compared as bytes: a cut through a letter would not decode.
static func _ends_near(path: String, line: String) -> bool:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	f.seek(maxi(0, f.get_length() - 65536))
	var found := f.get_buffer(65536).hex_encode().contains(line.to_utf8_buffer().hex_encode())
	f.close()
	return found


static func _write_text_atomic(path: String, text: String) -> bool:
	if DirAccess.dir_exists_absolute(path):
		return false
	var tmp := path + ".tmp"
	var f := FileAccess.open(tmp, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(text)
	f.flush()
	var ok := f.get_error() == OK and f.get_length() == text.to_utf8_buffer().size()
	f.close()
	if not ok:
		DirAccess.remove_absolute(tmp)
		return false
	if DirAccess.rename_absolute(tmp, path) != OK:
		DirAccess.remove_absolute(tmp)
		return false
	return true


static func _sanitize_markdown(s: String) -> String:
	return s.replace("\u2014", " - ").replace("\u2013", "-")


func _append_markdown_entry(md_path: String, record: Dictionary, subtitle: String) -> Dictionary:
	if DirAccess.dir_exists_absolute(md_path):
		return {"ok": false, "error": "notes.md path is a directory"}
	var existing := ""
	if FileAccess.file_exists(md_path):
		var rf := FileAccess.open(md_path, FileAccess.READ)
		if rf == null:
			return {"ok": false, "error": "could not read existing notes.md"}
		existing = rf.get_as_text()
		var read_err := rf.get_error()
		rf.close()
		if read_err != OK and read_err != ERR_FILE_EOF:
			return {"ok": false, "error": "error reading existing notes.md"}
	else:
		existing = "# Playtest Notes Session %s\n\nStarted: %s (%s)\n" % [
			_sanitize_markdown(_session_name),
			str(record.get("timestamp_local", "")),
			str(record.get("timestamp_utc", "")),
		]
	var tags_arr: Array = record.get("tags", [])
	var tags_str := ", ".join(PackedStringArray(tags_arr)) if not tags_arr.is_empty() else "None"
	var note_id := str(record.get("id", "note_001"))
	var shot := str(record.get("screenshot", ""))
	var lines: Array[String] = []
	lines.append("")
	lines.append("## %s | %s" % [note_id, str(record.get("timestamp_local", ""))])
	lines.append("")
	lines.append("- Screen: %s" % str(record.get("screen", "unknown")))
	if not subtitle.is_empty():
		lines.append("- Context: %s" % _sanitize_markdown(subtitle))
	lines.append("- Tags: %s" % _sanitize_markdown(tags_str))
	lines.append("- Data: [%s.json](%s.json)" % [note_id, note_id])
	if not str(record.get("engine_log", "")).is_empty():
		lines.append("- Engine log: [%s](%s)" % [record["engine_log"], record["engine_log"]])
	if not str(record.get("log_warning", "")).is_empty():
		lines.append("- Log warning: " + str(record["log_warning"]))
	if not shot.is_empty():
		lines.append("")
		lines.append("![%s](%s)" % [note_id, shot])
	else:
		lines.append("- Screenshot: none")
	lines.append("")
	lines.append(_sanitize_markdown(str(record.get("text", ""))))
	lines.append("")
	if not _write_text_atomic(md_path, existing + "\n".join(PackedStringArray(lines))):
		return {"ok": false, "error": "could not write notes.md"}
	return {"ok": true, "error": ""}


# ---------------------------------------------------------------- Live state context collector

static func _prop(obj: Variant, key: String, fallback: Variant = null) -> Variant:
	if obj == null:
		return fallback
	if typeof(obj) == TYPE_DICTIONARY:
		var d := obj as Dictionary
		if d.has(key) and d[key] != null:
			return d[key]
		return fallback
	if is_instance_valid(obj) and obj is Object:
		if key in obj:
			var v = obj.get(key)
			return fallback if v == null else v
	return fallback


static func _valid_obj(v: Variant) -> bool:
	return v != null and (typeof(v) == TYPE_DICTIONARY or (is_instance_valid(v) and v is Object))


static func _json_safe_scalar(v: Variant) -> Variant:
	if v == null:
		return null
	if typeof(v) == TYPE_OBJECT:
		if not is_instance_valid(v):
			return null
		var oid: Variant = _prop(v, "id", null)
		if oid is String or oid is int or oid is float:
			return oid
		return str(v)
	if v is Dictionary:
		var d := v as Dictionary
		var nid: Variant = d.get("id", d.get("uid", null))
		if nid != null:
			return _json_safe_scalar(nid)
		return str(d)
	if v is String or v is int or v is float or v is bool:
		return v
	return str(v)


func _resolve_main() -> Variant:
	if _valid_obj(main):
		return main
	if is_inside_tree():
		var found := get_node_or_null("/root/Main")
		if found != null and is_instance_valid(found):
			return found
	return null


func _collect_settings_subset() -> Dictionary:
	var out := {}
	var m: Variant = _resolve_main()
	var s: Variant = _prop(m, "settings", null)
	if not (s is Dictionary):
		return out
	var sd := s as Dictionary
	for key in SETTINGS_KEYS:
		if sd.has(key):
			out[key] = sd[key]
	return out


func collect_context(main_override: Variant = null) -> Dictionary:
	var m: Variant = main_override if main_override != null else _resolve_main()
	if not _valid_obj(m):
		return {"screen": "unknown", "context": {}}
	var b: Variant = _prop(m, "battle", null)
	if _valid_obj(b):
		var b_ctx := _collect_battle_context(b)
		var b_screen := "battle"
		var hud: Variant = _prop(b, "hud", null)
		if _valid_obj(hud):
			var menu_node: Variant = _prop(hud, "menu", null)
			if menu_node != null and is_instance_valid(menu_node) and menu_node is Control and (menu_node as Control).visible:
				b_screen = "menu"
				b_ctx["menu_context"] = "battle_pause"
		return {"screen": b_screen, "context": b_ctx}
	var camp: Variant = _prop(m, "campaign", null)
	if _valid_obj(camp):
		var c_info := _collect_campaign_context(camp)
		return c_info
	var title_node: Variant = _prop(m, "title", null)
	if _valid_obj(title_node):
		return _collect_title_context(title_node)
	return {"screen": "unknown", "context": {}}


static func _shield_value(u: Dictionary) -> float:
	if u.get("shp") != null and (u["shp"] is int or u["shp"] is float):
		return float(u["shp"])
	var sh: Variant = u.get("sh", u.get("shield", 0.0))
	if sh is Array:
		var total := 0.0
		for v in sh:
			if v is int or v is float:
				total += float(v)
		return total
	if sh is int or sh is float:
		return float(sh)
	return 0.0


static func _shield_max_value(u: Dictionary) -> float:
	var sm: Variant = u.get("shMax", u.get("max_shield", 0.0))
	if sm is Array:
		var total := 0.0
		for v in sm:
			if v is int or v is float:
				total += float(v)
		return total
	if sm is int or sm is float:
		return float(sm)
	return 0.0


static func _vec3_array(v: Variant) -> Array:
	if v is Vector3:
		var p := v as Vector3
		return [snappedf(p.x, 0.01), snappedf(p.y, 0.01), snappedf(p.z, 0.01)]
	return []


static func _collect_battle_context(b: Variant) -> Dictionary:
	var ctx := {}
	var v_dict: Variant = _prop(b, "V", {})
	var v: Dictionary = v_dict if v_dict is Dictionary else {}
	var cfg_val: Variant = _prop(b, "battle_cfg", {})
	var cfg: Dictionary = cfg_val if cfg_val is Dictionary else {}
	var args_val: Variant = _prop(b, "args", {})
	var b_args: Dictionary = args_val if args_val is Dictionary else {}
	var api: Variant = _prop(b, "api", null)

	var seed_val: Variant = _prop(b, "_report_seed", null)
	if seed_val == null:
		seed_val = cfg.get("seed", b_args.get("seed", null))
	if seed_val is int or seed_val is float:
		ctx["seed"] = int(seed_val)
	elif seed_val is String and (seed_val as String).is_valid_int():
		ctx["seed"] = int(seed_val)
	else:
		ctx["seed"] = null

	var map_name := ""
	if v.get("map") is Dictionary:
		var vm := v["map"] as Dictionary
		map_name = str(vm.get("map", vm.get("name", vm.get("kind", ""))))
	if map_name.is_empty() or map_name == "random":
		var cfg_map := str(cfg.get("map", b_args.get("map", "")))
		if not cfg_map.is_empty():
			map_name = cfg_map
	ctx["map"] = map_name

	var terrain_val: Variant = v.get("terrain", null)
	if terrain_val is Dictionary:
		var counts := {}
		for tv in (terrain_val as Dictionary).values():
			var tk := str(tv)
			counts[tk] = int(counts.get(tk, 0)) + 1
		ctx["terrain"] = counts

	var turn_val: Variant = v.get("round", _prop(b, "round", 0))
	ctx["turn"] = int(turn_val) if (turn_val is int or turn_val is float) else 0

	var phase_val := str(v.get("phase", _prop(api, "phase", "")))
	ctx["phase"] = phase_val
	var objective: Variant = v.get("obj")
	var state: Dictionary = objective if objective is Dictionary else {}
	ctx["objective"] = {"kind": state.get("type", state.get("kind", cfg.get("obj"))), "state": state.duplicate(true)}

	var units_raw: Variant = v.get("units", [])
	var units_arr: Array = units_raw if units_raw is Array else []
	var player_fac := ""
	var enemy_fac := ""
	var compact_units: Array = []
	var sel_id := str(_prop(b, "sel", ""))
	var selected_raw: Dictionary = {}

	for item in units_arr:
		if not (item is Dictionary):
			continue
		var u := item as Dictionary
		var uid := str(u.get("id", ""))
		var side := str(u.get("side", ""))
		var fac := str(u.get("fac", u.get("faction", "")))
		if side == "player" and player_fac.is_empty() and not fac.is_empty():
			player_fac = fac
		elif side == "enemy" and enemy_fac.is_empty() and not fac.is_empty():
			enemy_fac = fac
		var alive := not bool(u.get("dead", false)) and not bool(u.get("fled", false))
		compact_units.append({
			"id": uid,
			"tpl": str(u.get("tpl", "")),
			"facing": _json_safe_scalar(u.get("facing")),
			"cls": str(u.get("cls", "")),
			"faction": fac,
			"side": side,
			"hex": [int(u.get("q", 0)), int(u.get("r", 0))],
			"hp": u.get("hp", 0),
			"alive": alive,
		})
		if not sel_id.is_empty() and uid == sel_id:
			selected_raw = u

	if selected_raw.is_empty() and not sel_id.is_empty():
		var vu_val: Variant = _prop(b, "VU", null)
		if vu_val is Dictionary and (vu_val as Dictionary).get(sel_id) is Dictionary:
			selected_raw = (vu_val as Dictionary)[sel_id]

	if player_fac.is_empty():
		player_fac = str(cfg.get("fac_player", ""))
	if enemy_fac.is_empty():
		enemy_fac = str(cfg.get("fac", b_args.get("fac", "")))

	ctx["player_faction"] = player_fac
	ctx["enemy_faction"] = enemy_fac

	if not selected_raw.is_empty():
		ctx["selected_unit"] = {
			"id": str(selected_raw.get("id", sel_id)),
			"name": str(selected_raw.get("name", "")),
			"code": str(selected_raw.get("tpl", selected_raw.get("code", ""))),
			"cls": str(selected_raw.get("cls", "")),
			"faction": str(selected_raw.get("fac", selected_raw.get("faction", ""))),
			"hex": [int(selected_raw.get("q", 0)), int(selected_raw.get("r", 0))],
			"hp": selected_raw.get("hp", 0),
			"max_hp": selected_raw.get("maxHp", selected_raw.get("max_hp", 0)),
			"shield": _shield_value(selected_raw),
			"max_shield": _shield_max_value(selected_raw),
		}
	else:
		ctx["selected_unit"] = null

	var hv: Variant = _prop(b, "hover", null)
	if hv is Vector2i:
		var hvi := hv as Vector2i
		if abs(hvi.x) < 90000 and abs(hvi.y) < 90000:
			ctx["hovered_hex"] = [hvi.x, hvi.y]
		else:
			ctx["hovered_hex"] = null
	elif hv is Array and (hv as Array).size() >= 2:
		ctx["hovered_hex"] = [int(hv[0]), int(hv[1])]
	else:
		ctx["hovered_hex"] = null

	ctx["camera"] = _collect_camera_context(_prop(b, "cam", null))
	var views: Variant = _prop(b, "views", {})
	var hovered := ""
	var hex: Variant = ctx["hovered_hex"]
	if hex != null:
		# The live picker also knows about two-hex ships and pending wings.
		if typeof(b) == TYPE_OBJECT and is_instance_valid(b) and b.has_method("_unit_at"):
			hovered = str(_prop(b.call("_unit_at", hex[0], hex[1]), "id", ""))
		else:
			for unit in compact_units:
				if unit["alive"] and unit["hex"] == hex:
					hovered = unit["id"]
					break
	var director: Variant = _prop(b, "cam_director")
	var target := str(_prop(b, "_cut_plate_target", ""))
	if target.is_empty():
		target = str(_prop(director, "chain_target", ""))
	if target.is_empty():
		target = str(_prop(b, "_follow_ship", ""))
	ctx["hovered_hull_code"] = _prop(_prop(views, hovered), "code")
	ctx["camera_target_hull_code"] = _prop(_prop(views, target), "code")
	ctx["game_t"] = _timestamp(_prop(b, "game_t"))
	ctx["kill_hold_until"] = _timestamp(_prop(b, "kill_hold_until"))
	ctx["last_shot_cut_end"] = _timestamp(_prop(director, "last_shot_cut_end"))
	var gfx: Variant = _prop(b, "gfx")
	ctx["fx_now"] = _timestamp(_prop(gfx, "now"))
	ctx["recent_events"] = _recent_fx_events(_prop(b, "shot_at"), _prop(gfx, "ships"))
	ctx["units"] = compact_units
	ctx["recent_log"] = _collect_battle_log(b)
	var hud: Variant = _prop(b, "hud", null)
	var end_block: Variant = _prop(hud, "end_block", null)
	if (end_block != null and is_instance_valid(end_block) and end_block is Control and (end_block as Control).visible) or v.get("over") != null:
		ctx["post_battle"] = true
	return ctx


static func _timestamp(value: Variant) -> Variant:
	return value if (value is float or value is int) and is_finite(value) and value >= 0 else null


# FX time differs from game_t during slow motion. Keep only the newest known
# stamps on that clock, never ship references or the impact's local vectors.
static func _recent_fx_events(shots: Variant, ships: Variant) -> Array:
	var events := []
	if shots is Dictionary:
		for id in shots:
			if _timestamp(shots[id]) != null:
				events.append({"kind": "shot", "unit": str(id), "fx_at": shots[id]})
	if ships is Dictionary:
		for id in ships:
			var ship: Variant = ships[id]
			if typeof(ship) != TYPE_OBJECT or not is_instance_valid(ship):
				continue
			var hit: Variant = ship.get_meta("last_hit", [])
			if hit is Array and hit.size() >= 3 and _timestamp(hit[2]) != null:
				events.append({"kind": "impact", "unit": str(id), "fx_at": hit[2]})
			for key in ["death_start", "death_split"]:
				if ship.has_meta(key) and _timestamp(ship.get_meta(key)) != null:
					events.append({"kind": key, "unit": str(id), "fx_at": ship.get_meta(key)})
	events.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["fx_at"] < b["fx_at"])
	return events.slice(maxi(0, events.size() - RECENT_LOG_LIMIT))


static func _collect_camera_context(cam: Variant) -> Dictionary:
	var out := {}
	if not _valid_obj(cam):
		return out
	var pos: Variant = null
	if cam != null and is_instance_valid(cam) and cam is Node3D:
		var n3 := cam as Node3D
		pos = n3.global_position if n3.is_inside_tree() else n3.position
	else:
		pos = _prop(cam, "global_position", _prop(cam, "position", null))
	if pos is Vector3:
		out["position"] = _vec3_array(pos)
	var rot: Variant = _prop(cam, "rotation_degrees", null)
	if rot is Vector3:
		var r := rot as Vector3
		out["pitch_deg"] = snappedf(r.x, 0.1)
		out["yaw_deg"] = snappedf(r.y, 0.1)
		out["roll_deg"] = snappedf(r.z, 0.1)
	var rig_t: Variant = _prop(cam, "t", null)
	if rig_t is Vector3:
		out["target"] = _vec3_array(rig_t)
	var rig_r: Variant = _prop(cam, "r", null)
	if rig_r is int or rig_r is float:
		out["dist"] = snappedf(float(rig_r), 0.01)
	var rig_a: Variant = _prop(cam, "a", null)
	if rig_a is int or rig_a is float:
		out["alpha"] = snappedf(float(rig_a), 0.001)
	var rig_b: Variant = _prop(cam, "b", null)
	if rig_b is int or rig_b is float:
		out["beta"] = snappedf(float(rig_b), 0.001)
	var td: Variant = _prop(cam, "topdown", null)
	if td is bool:
		out["topdown"] = td
	return out


static func _collect_battle_log(b: Variant) -> Array[String]:
	var out: Array[String] = []
	var hud: Variant = _prop(b, "hud", null)
	if not _valid_obj(hud):
		return out
	var raw_lines: Variant = _prop(hud, "_log_lines", null)
	if raw_lines is Array and not (raw_lines as Array).is_empty():
		var arr := raw_lines as Array
		var start := maxi(0, arr.size() - RECENT_LOG_LIMIT)
		for i in range(start, arr.size()):
			var line := str(arr[i]).strip_edges()
			if not line.is_empty():
				out.append(line)
		return out
	var rtl: Variant = _prop(hud, "log_text", null)
	if rtl != null and is_instance_valid(rtl) and rtl is RichTextLabel:
		var parsed := (rtl as RichTextLabel).get_parsed_text().split("\n", false)
		var start := maxi(0, parsed.size() - RECENT_LOG_LIMIT)
		for i in range(start, parsed.size()):
			var line := str(parsed[i]).strip_edges()
			if not line.is_empty():
				out.append(line)
	return out


static func _derive_campaign_ship_max_hp(c: Variant, ship: Dictionary) -> Variant:
	var direct: Variant = ship.get("maxHp", ship.get("max_hp", null))
	if direct is int or direct is float:
		return direct
	if typeof(c) != TYPE_OBJECT or not is_instance_valid(c):
		return null
	if not (c as Object).has_method("derive"):
		return null
	var tpl := str(ship.get("tpl", ""))
	var hulls: Variant = _prop(c, "HULLS", null)
	var tb: Variant = _prop(c, "TB", null)
	if tpl.is_empty() or not (hulls is Dictionary) or not (hulls as Dictionary).has(tpl):
		return null
	if not (tb is Dictionary) or (tb as Dictionary).is_empty():
		return null
	if not (ship.get("mods") is Array) or not (ship.get("cap") is Dictionary) or not ((ship["cap"] as Dictionary).get("perks") is Array):
		return null
	var derived: Variant = (c as Object).call("derive", ship)
	if derived is Dictionary:
		var mh: Variant = (derived as Dictionary).get("maxHp", null)
		if mh is int or mh is float:
			return mh
	return null


static func _collect_campaign_context(camp: Variant) -> Dictionary:
	var c: Variant = _prop(camp, "C", camp)
	var run_val: Variant = _prop(c, "RUN", null)
	var run: Dictionary = run_val if run_val is Dictionary else {}
	var page_val: Variant = _prop(c, "page", {})
	var page: Dictionary = page_val if page_val is Dictionary else {}
	var modal_val: Variant = _prop(c, "modal_d", null)
	var modal: Dictionary = modal_val if modal_val is Dictionary else {}
	var opts_val: Variant = _prop(camp, "opts", {})
	var opts: Dictionary = opts_val if opts_val is Dictionary else {}

	var subscreen := str(page.get("kind", ""))
	var debrief := subscreen == "end" and run.is_empty()
	if debrief:
		var finished: Variant = _prop(page.get("data"), "run")
		if finished is Dictionary:
			run = finished
	var modal_kind := str(modal.get("kind", ""))
	var screen := "campaign"
	if subscreen == "shipyard":
		screen = "shipyard"
	elif subscreen == "title":
		screen = "title"

	# Report only an immutable initial campaign seed (never mutating rng.rng_s as seed).
	var seed_val: Variant = run.get("seed")
	if seed_val == null and not debrief and not opts.get("continue", false):
		seed_val = opts.get("seed", opts.get("player_path_seed"))
	var resolved_seed: Variant = null
	if seed_val is int or seed_val is float:
		resolved_seed = int(seed_val)
	elif seed_val is String and (seed_val as String).is_valid_int():
		resolved_seed = int(seed_val)
	var rng_state: Variant = null
	var rng_obj: Variant = _prop(c, "rng", null)
	var rng_s: Variant = _prop(rng_obj, "rng_s", null)
	if rng_s is int or rng_s is float:
		rng_state = int(rng_s)

	var fleet_summary: Array = []
	var fleet_raw: Variant = run.get("fleet", [])
	if fleet_raw is Array:
		for item in fleet_raw:
			if not (item is Dictionary):
				continue
			var s := item as Dictionary
			var entry := {
				"uid": str(s.get("uid", "")),
				"name": str(s.get("name", "")),
				"tpl": str(s.get("tpl", "")),
				"mk": int(s.get("mk", 1)),
				"hp": s.get("hp", null),
			}
			# Campaign.derive reads the live RUN, which is gone on Debrief.
			var mh: Variant = _derive_campaign_ship_max_hp(null if debrief else c, s)
			if mh != null:
				entry["max_hp"] = mh
			fleet_summary.append(entry)

	var resources := {}
	if run.has("credits") and run["credits"] != null:
		resources["credits"] = run["credits"]
	if run.has("bio") and run["bio"] != null:
		resources["biomass"] = run["bio"]
	if run.has("cpCap") and run["cpCap"] != null:
		resources["cp_cap"] = run["cpCap"]
	var meta_val: Variant = _prop(c, "META", null)
	if meta_val is Dictionary and (meta_val as Dictionary).has("renown"):
		resources["renown"] = (meta_val as Dictionary)["renown"]

	var raw_node: Variant = run.get("curNode", run.get("pos", null))
	if raw_node == null:
		raw_node = _prop(c, "yard_node", null)
	var node_val: Variant = _json_safe_scalar(raw_node)

	var ctx := {
		"seed": resolved_seed,
		"faction": str(run.get("fac", _prop(c, "picked_faction", ""))),
		"admiral": str(run.get("admiral", _prop(c, "picked_admiral", ""))),
		"sector": int(run.get("sector", 0)) if run.get("sector") != null else 0,
		"node": node_val,
		"subscreen": subscreen,
		"modal": modal_kind,
		"fleet": fleet_summary,
		"resources": resources,
	}
	if rng_state != null:
		ctx["rng_state"] = rng_state
	return {"screen": screen, "context": ctx}


static func _collect_title_context(title_node: Variant) -> Dictionary:
	var screen := "title"
	var subscreen := "title"
	var sp: Variant = _prop(title_node, "settings_panel", null)
	var kb: Variant = _prop(title_node, "key_bindings_drawer", null)
	if kb != null and is_instance_valid(kb) and kb is Control and (kb as Control).visible:
		screen = "menu"
		subscreen = "key_bindings"
	elif sp != null and is_instance_valid(sp) and sp is Control and (sp as Control).visible:
		screen = "menu"
		subscreen = "settings"
	var has_save := false
	var first_lbl := str(_prop(title_node, "first_label", ""))
	if first_lbl == "Continue run":
		has_save = true
	elif first_lbl == "New run":
		has_save = false
	else:
		has_save = FileAccess.file_exists("user://voidsworn_campaign.json")
	return {
		"screen": screen,
		"context": {
			"subscreen": subscreen,
			"has_save": has_save,
		},
	}


static func format_subtitle(screen: String, ctx: Dictionary) -> String:
	var parts: Array[String] = []
	if screen == "battle" or (screen == "menu" and str(ctx.get("menu_context", "")) == "battle_pause"):
		if screen == "menu":
			parts.append("Pause Menu")
		parts.append("Battle")
		var turn := int(ctx.get("turn", 0))
		if turn > 0:
			parts.append("Turn %d" % turn)
		var pf := str(ctx.get("player_faction", ""))
		var ef := str(ctx.get("enemy_faction", ""))
		if not pf.is_empty() and not ef.is_empty():
			parts.append("%s vs %s" % [pf, ef])
		elif not pf.is_empty():
			parts.append(pf)
		elif not ef.is_empty():
			parts.append(ef)
		if ctx.get("seed") != null:
			parts.append("seed %s" % str(ctx["seed"]))
		return " | ".join(PackedStringArray(parts))
	if screen == "campaign" or screen == "shipyard":
		parts.append("Shipyard" if screen == "shipyard" else "Campaign")
		var sec := int(ctx.get("sector", 0))
		if sec > 0:
			parts.append("Sector %d" % sec)
		var fac := str(ctx.get("faction", ""))
		if not fac.is_empty():
			parts.append(fac)
		var sub := str(ctx.get("subscreen", ""))
		if screen != "shipyard" and not sub.is_empty():
			parts.append(sub)
		var mod := str(ctx.get("modal", ""))
		if not mod.is_empty():
			parts.append(mod)
		return " | ".join(PackedStringArray(parts))
	if screen == "menu":
		var sub := str(ctx.get("subscreen", ""))
		return "Menu | %s" % sub if not sub.is_empty() else "Menu"
	if screen == "title":
		return "Title"
	return screen.capitalize() if not screen.is_empty() else "Unknown"
