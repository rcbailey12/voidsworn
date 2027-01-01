extends Control
# Issue 1454 KEY-1: Tier 3 Utility Controls / Key bindings drawer.
# Shared by Title Settings (Configure) and the in-battle pause menu (Key bindings).
# Mouse and keyboard only. Esc cancels listen mode without rebinding Esc, then closes the drawer.

const GS := preload("res://ui/theme/glass_shell.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const ModalFocus := preload("res://ui/theme/modal_focus.gd")
const KeyBindings := preload("res://ui/theme/key_bindings.gd")

const IDLE_STATUS := "Click a key, then press its new key. Esc stays fixed."
const SPACE_STATUS := " Space confirms a plan, or ends the ship when nothing is planned."
const LISTEN_TEXT := "Press key..."
const ROW_H := 44.0
const BIND_BTN_W := 136.0
const BIND_BTN_EXTRA_PAD := 8.0
const BIND_BTN_SAMPLES := [LISTEN_TEXT, "Backspace", "PageDown", "PageUp"]
const RESET_BTN_W := 76.0
const BTN_H := 34.0
const DRAWER_W := 1080.0
const TWO_COL_MIN_W := 960.0
const DIM_A := 0.45

const MODIFIER_KEYS := [
	KEY_SHIFT,
	KEY_CTRL,
	KEY_ALT,
	KEY_META,
	KEY_CAPSLOCK,
	KEY_NUMLOCK,
	KEY_SCROLLLOCK,
]

signal bindings_changed(overrides: Dictionary)
signal closed

var k := 1.0
var reduce_motion := false
var own_dim := false
var dim_rect: ColorRect = null
var panel: PanelContainer = null
var status_lbl: Label = null
var scroll: ScrollContainer = null
var _bind_buttons := {}    # String(action) -> Button
var _reset_buttons := {}   # String(action) -> Button
var _reset_all_btn: Button = null
var _done_btn: Button = null
var _back_btn: Button = null
var _listening: StringName = &""
var _closing := false
var _capture: Node = null
var _bind_btn_w := 136


class _InputCapture extends Node:
	var owner_drawer: Control = null

	func _input(e: InputEvent) -> void:
		if owner_drawer != null and is_instance_valid(owner_drawer):
			owner_drawer._on_capture_input(e)


func _s(v: float) -> int:
	return int(round(v * k))


static func open(parent: Control, scale_k: float, rm := false, with_dim := false,
		on_changed := Callable(), on_close := Callable()) -> Control:
	var drawer: Control = load("res://ui/theme/key_bindings_drawer.gd").new()
	drawer.name = "KeyBindingsDrawer"
	drawer.k = scale_k
	drawer.reduce_motion = rm
	drawer.own_dim = with_dim
	if on_changed.is_valid():
		drawer.bindings_changed.connect(on_changed)
	if on_close.is_valid():
		drawer.closed.connect(on_close)
	parent.add_child(drawer)
	return drawer


# Issue 4320 (R593): a footer's way back is a plain kit button. Esc does the same and shows on its hover, never on its face.
static func make_back(scale_k: float, cb: Callable, words := "Back") -> Button:
	var b := Button.new()
	b.name = "BackButton"
	b.text = words
	b.tooltip_text = "%s (Esc)" % words
	T3.button(b, scale_k, "cmd", 18.0)
	Kit.wire_sound(b, "back")
	b.pressed.connect(cb)
	return b


# What the drawer says at rest. Space is named only while it is the smart key.
static func idle_status() -> String:
	return IDLE_STATUS + (SPACE_STATUS if KeyBindings.space_is_smart() else "")


func _ready() -> void:
	k = maxf(k, 0.1)
	KeyBindings.ensure_defaults()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()


func _build() -> void:
	var vs := get_viewport().get_visible_rect().size
	if own_dim:
		dim_rect = ColorRect.new()
		dim_rect.name = "KeyBindingsDim"
		dim_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
		dim_rect.color = Color(GS.HALO, DIM_A)
		dim_rect.mouse_filter = Control.MOUSE_FILTER_STOP
		dim_rect.gui_input.connect(_on_dim_gui_input)
		add_child(dim_rect)

	var dw := minf(float(_s(DRAWER_W)), vs.x - float(_s(24)))
	panel = PanelContainer.new()
	panel.name = "KeyBindingsPanel"
	var frame := T3.frame_box(T3.UTILITY, k)
	frame.content_margin_left = _s(36)
	frame.content_margin_top = _s(20)
	frame.content_margin_right = _s(40)
	frame.content_margin_bottom = _s(16)
	panel.add_theme_stylebox_override("panel", frame)
	panel.set_meta("t3_style", T3.UTILITY)
	panel.anchor_left = 1.0
	panel.anchor_right = 1.0
	panel.anchor_top = 0.0
	panel.anchor_bottom = 1.0
	panel.offset_left = -dw
	panel.offset_right = 0.0
	panel.offset_top = 0.0
	panel.offset_bottom = 0.0
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(panel)
	ModalFocus.attach(panel)

	var inner_w := maxf(float(_s(240)), dw - float(_s(76)))
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	panel.add_child(v)

	v.add_child(Kit.heading("Key bindings", 34, k))
	v.add_child(_gap(4))
	v.add_child(T3.tick_divider(k, T3.UTILITY, true))
	v.add_child(_gap(8))

	status_lbl = Kit.label(idle_status(), 17, k, GS.TEXT2, GS.sheet_body(), true, inner_w / maxf(k, 0.1))
	status_lbl.name = "StatusLabel"
	status_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(status_lbl)
	v.add_child(_gap(10))

	scroll = ScrollContainer.new()
	scroll.name = "KeyBindingsScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.follow_focus = true
	v.add_child(scroll)

	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", _s(36))
	cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(cols)

	var two := dw >= float(_s(TWO_COL_MIN_W))
	var col_a := _make_column()
	cols.add_child(col_a)
	var col_b := col_a
	if two:
		col_b = _make_column()
		cols.add_child(col_b)

	_bind_btn_w = _calc_bind_btn_w()
	_bind_buttons.clear()
	_reset_buttons.clear()
	for grp in KeyBindings.GROUPS:
		var col := col_a if int(grp[1]) == 0 else col_b
		if col.get_child_count() > 0:
			col.add_child(_gap(14))
		col.add_child(T3.section_head(str(grp[0]), k))
		col.add_child(_gap(2))
		var rows: Array = grp[2]
		for j in rows.size():
			var spec: Array = rows[j]
			var act: StringName = spec[0]
			var lbl := str(spec[1])
			var hairline := j < rows.size() - 1
			col.add_child(_make_row(act, lbl, hairline))

	v.add_child(_gap(8))
	v.add_child(T3.tick_divider(k, T3.UTILITY))
	v.add_child(_gap(10))

	_back_btn = make_back(k, _on_back_pressed)
	_reset_all_btn = Button.new()
	_reset_all_btn.name = "ResetDefaultsButton"
	_reset_all_btn.text = "Reset defaults"
	T3.button(_reset_all_btn, k, "cmd", 18.0)
	Kit.wire_sound(_reset_all_btn, "quiet")
	_reset_all_btn.pressed.connect(_on_reset_all_pressed)

	_done_btn = Button.new()
	_done_btn.name = "DoneButton"
	_done_btn.text = "Done"
	T3.primary(_done_btn, k, 19.0)
	_done_btn.custom_minimum_size.x = _s(104)
	Kit.wire_sound(_done_btn, "primary")
	_done_btn.pressed.connect(_on_done_pressed)

	v.add_child(Kit.action_bar(k, [_back_btn, _reset_all_btn], _done_btn))
	_refresh_all()

	# Capture node is added AFTER panel so its _input runs BEFORE ModalFocus and GUI focus.
	_capture = _InputCapture.new()
	_capture.name = "KeyBindingsCapture"
	_capture.owner_drawer = self
	add_child(_capture)

	Kit.play(Kit.OPEN_CUE)
	var panel_ref: WeakRef = weakref(panel)
	var self_ref: WeakRef = weakref(self)
	var on_frame := func() -> void:
		var p := panel_ref.get_ref() as PanelContainer
		var d := self_ref.get_ref() as Control
		if p != null and d != null and p == d.panel:
			T3.enter(p, k, reduce_motion)
	get_tree().process_frame.connect(on_frame, CONNECT_ONE_SHOT)
	_focus_first_bind()


func _make_column() -> VBoxContainer:
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 0)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	return col


func _gap(h: float) -> Control:
	var g := Control.new()
	g.custom_minimum_size.y = _s(h)
	g.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return g


func _make_row(action: StringName, text: String, hairline: bool) -> PanelContainer:
	var frame := PanelContainer.new()
	frame.name = "KeyRow_" + String(action)
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.draw_center = false
	sb.border_width_bottom = maxi(1, _s(T3.HAIRLINE)) if hairline else 0
	sb.border_color = Color(T3.colour(&"edge"), 0.55)
	frame.add_theme_stylebox_override("panel", sb)
	frame.custom_minimum_size.y = _s(ROW_H)

	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", _s(10))
	h.set_meta("row_action", String(action))
	h.set_meta("row_label", text)

	var l := Kit.label(text, 18, k, T3.colour(&"text"), GS.sheet_body(), true, 160.0)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	h.add_child(l)

	var bind_btn := Button.new()
	bind_btn.name = "Bind_" + String(action)
	bind_btn.set_meta("bind_action", String(action))
	bind_btn.custom_minimum_size = Vector2(_bind_btn_w, _s(BTN_H))
	bind_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_style_bind_button(bind_btn, false)
	Kit.wire_sound(bind_btn, "quiet")
	bind_btn.pressed.connect(_on_bind_pressed.bind(action))
	h.add_child(bind_btn)
	_bind_buttons[String(action)] = bind_btn

	var rst_btn := Button.new()
	rst_btn.name = "Reset_" + String(action)
	rst_btn.text = "Reset"
	rst_btn.set_meta("reset_action", String(action))
	rst_btn.custom_minimum_size = Vector2(_s(RESET_BTN_W), _s(BTN_H))
	rst_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	T3.button(rst_btn, k, "cmd", 17.0)
	Kit.wire_sound(rst_btn, "quiet")
	rst_btn.pressed.connect(_on_reset_one_pressed.bind(action))
	h.add_child(rst_btn)
	_reset_buttons[String(action)] = rst_btn

	frame.add_child(h)
	frame.set_meta("row", h)
	return frame


func _style_bind_button(btn: Button, listening: bool) -> void:
	T3.wire_pick(btn, listening, k, 17.0)
	btn.add_theme_font_override("font", GS.num())
	Kit.set_text_role(btn, "Modals", "key", k)
	if listening:
		btn.add_theme_color_override("font_color", T3.colour(&"act"))
		btn.add_theme_color_override("font_hover_color", T3.colour(&"act"))
		btn.add_theme_color_override("font_focus_color", T3.colour(&"act"))


func _focus_first_bind() -> void:
	for grp in KeyBindings.GROUPS:
		var rows: Array = grp[2]
		if not rows.is_empty():
			var b := bind_button(rows[0][0])
			if b != null:
				_focus_button.call_deferred(weakref(b))
				return


func _focus_button(ref: WeakRef) -> void:
	var b := ref.get_ref() as Button
	if b != null and is_instance_valid(b) and b.is_inside_tree() and not b.is_queued_for_deletion() and not _closing:
		b.grab_focus(true)


func _set_status(msg: String, ember := false) -> void:
	if status_lbl != null and is_instance_valid(status_lbl):
		status_lbl.text = msg
		status_lbl.add_theme_color_override("font_color", T3.colour(&"act") if ember else GS.TEXT2)


func _calc_bind_btn_w() -> int:
	var f: Font = GS.num()
	var fs: int = T3.px(17.0, k)
	var max_text_w := 0.0
	var labels: Array[String] = []
	for sample in BIND_BTN_SAMPLES:
		labels.append(str(sample))
	for disp in KeyBindings.DISPLAY_NAMES.values():
		labels.append(str(disp))
	for row in KeyBindings.all_specs():
		labels.append(KeyBindings.key_label(row[0]))
	if f != null:
		for text in labels:
			max_text_w = maxf(max_text_w, f.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x)
	var normal_box: StyleBox = T3.art_box("t3_cmd_normal", k)
	var active_box: StyleBox = T3.art_box("t3_cmd_active", k)
	var normal_pad := normal_box.content_margin_left + normal_box.content_margin_right
	var active_pad := active_box.content_margin_left + active_box.content_margin_right
	var pad_x := maxf(normal_pad, active_pad) + float(_s(BIND_BTN_EXTRA_PAD))
	return maxi(_s(BIND_BTN_W), int(ceilf(max_text_w + pad_x)))


func bind_button_width() -> int:
	return _bind_btn_w


func _refresh_all() -> void:
	_bind_btn_w = _calc_bind_btn_w()
	for row in KeyBindings.all_specs():
		var act: StringName = row[0]
		var name := String(act)
		var is_listen := (_listening == act)
		var b := _bind_buttons.get(name) as Button
		if b != null and is_instance_valid(b):
			b.custom_minimum_size = Vector2(_bind_btn_w, _s(BTN_H))
			_style_bind_button(b, is_listen)
			b.text = LISTEN_TEXT if is_listen else KeyBindings.key_label(act)
		var r := _reset_buttons.get(name) as Button
		if r != null and is_instance_valid(r):
			r.disabled = KeyBindings.is_action_default(act)
	if _reset_all_btn != null and is_instance_valid(_reset_all_btn):
		_reset_all_btn.disabled = not KeyBindings.has_custom_bindings()


func is_listening() -> bool:
	return _listening != &""


func listening_action() -> StringName:
	return _listening


func bind_button(action: StringName) -> Button:
	return _bind_buttons.get(String(action)) as Button


func reset_button(action: StringName) -> Button:
	return _reset_buttons.get(String(action)) as Button


func reset_all_button() -> Button:
	return _reset_all_btn


func done_button() -> Button:
	return _done_btn


func back_button() -> Button:
	return _back_btn


func status_text() -> String:
	return status_lbl.text if is_instance_valid(status_lbl) else ""


func start_listen(action: StringName) -> void:
	if not KeyBindings.has_action(action):
		return
	_listening = action
	_refresh_all()
	_set_status("Listening for %s: press a new key, or Esc to cancel." % KeyBindings.action_label(action), true)
	var b := bind_button(action)
	if b != null and is_instance_valid(b) and b.is_inside_tree():
		b.grab_focus()


func cancel_listen(msg := "Rebind cancelled. Esc is reserved for Back and Pause.") -> void:
	if _listening == &"":
		return
	var prev := _listening
	_listening = &""
	_refresh_all()
	_set_status(msg if msg != "" else idle_status(), false)
	var b := bind_button(prev)
	if b != null and is_instance_valid(b) and b.is_inside_tree():
		b.grab_focus()


func _on_bind_pressed(action: StringName) -> void:
	if _listening == action:
		cancel_listen(idle_status())
		return
	start_listen(action)


func _on_reset_one_pressed(action: StringName) -> void:
	if _listening != &"":
		_listening = &""
	var res := KeyBindings.reset_action(action)
	_refresh_all()
	if bool(res.get("ok", false)):
		var lbl := KeyBindings.action_label(action)
		var ktxt := KeyBindings.format_key(int(res.get("key", KEY_NONE)))
		var swapped: StringName = res.get("swapped_action", &"")
		if swapped != &"":
			_set_status("Reset %s to %s (swapped with %s, now %s)." % [
				lbl, ktxt, KeyBindings.action_label(swapped), KeyBindings.format_key(int(res.get("swapped_key", KEY_NONE)))
			])
		else:
			_set_status("Reset %s to %s." % [lbl, ktxt])
		if bool(res.get("changed", false)):
			bindings_changed.emit(res.get("overrides", {}))


func _on_reset_all_pressed() -> void:
	if _listening != &"":
		_listening = &""
	var overrides := KeyBindings.reset_all()
	_refresh_all()
	_set_status("All key bindings reset to defaults.")
	bindings_changed.emit(overrides)


func _on_back_pressed() -> void:
	close()


func _on_done_pressed() -> void:
	close()


func _on_dim_gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton and (e as InputEventMouseButton).pressed and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
		if _listening != &"":
			cancel_listen("Rebind cancelled.")
		else:
			close()


func _on_capture_input(e: InputEvent) -> void:
	if _closing or not is_visible_in_tree() or not is_instance_valid(panel):
		return
	if ModalFocus.top_panel() != panel:
		return
	if not (e is InputEventKey):
		return
	var ke := e as InputEventKey
	if _listening != &"":
		get_viewport().set_input_as_handled()
		if not ke.pressed or ke.echo:
			return
		_handle_listen_key(ke)
		return
	if ke.pressed and not ke.echo and (ke.keycode == KEY_ESCAPE or ke.physical_keycode == KEY_ESCAPE):
		get_viewport().set_input_as_handled()
		Kit.play("ui_cancel")
		close()


func _handle_listen_key(ke: InputEventKey) -> void:
	var code := int(ke.keycode) if ke.keycode != KEY_NONE else int(ke.physical_keycode)
	if code == KEY_ESCAPE:
		Kit.play("ui_cancel")
		cancel_listen("Rebind cancelled. Esc is reserved for Back and Pause.")
		return
	if code in MODIFIER_KEYS:
		_set_status("Press a letter, number, function or navigation key. Esc cancels.", true)
		return
	if ke.ctrl_pressed or ke.alt_pressed or ke.meta_pressed:
		_set_status("Modified shortcuts are not supported. Press a single key, or Esc to cancel.", true)
		return
	var act := _listening
	var res := KeyBindings.set_binding(act, code)
	if not bool(res.get("ok", false)):
		_set_status("That key cannot be bound. Press a letter, number, function or navigation key.", true)
		return
	_listening = &""
	_refresh_all()
	var lbl := KeyBindings.action_label(act)
	var ktxt := KeyBindings.format_key(int(res.get("key", KEY_NONE)))
	if not bool(res.get("changed", false)):
		_set_status("%s kept on %s." % [lbl, ktxt])
	else:
		var swapped: StringName = res.get("swapped_action", &"")
		if swapped != &"":
			_set_status("Bound %s to %s (swapped with %s, now %s)." % [
				lbl, ktxt, KeyBindings.action_label(swapped), KeyBindings.format_key(int(res.get("swapped_key", KEY_NONE)))
			])
		else:
			_set_status("Bound %s to %s." % [lbl, ktxt])
		bindings_changed.emit(res.get("overrides", {}))
	Kit.play("ui_click")
	var b := bind_button(act)
	if b != null and is_instance_valid(b) and b.is_inside_tree():
		b.grab_focus()


func close() -> void:
	if _closing:
		return
	_closing = true
	_listening = &""
	closed.emit()
	queue_free()
