extends CanvasLayer
# Issue 4302 (B1): the one pause menu, for the battle, the campaign map and the shipyard, plus the Settings drawer the
# title shares with it. The opener (main.gd, or battle.gd through main.gd) hands over a small context: the exits this
# place really has, the settings it cannot change right now, and any rows only it owns. Everything is the Tier 3 utility
# frame (t3_kit.gd). Opening it never changes the run or the save (RULEBOOK 9.9). A battle asks for "pause" in its
# context: the whole game stands still until the menu goes.

const GS := preload("res://ui/theme/glass_shell.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const T3 := preload("res://ui/theme/t3_kit.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const ModalFocus := preload("res://ui/theme/modal_focus.gd")
const KeyBindings := preload("res://ui/theme/key_bindings.gd")
const KeyBindingsDrawer := preload("res://ui/theme/key_bindings_drawer.gd")
const HelpDiagrams := preload("res://ui/theme/help_diagrams.gd")

const LAYER := 60            # over the HUD, the campaign screens, their tips and the name dialog; under load and note boxes
const SCRIM_A := 0.55
const CARD_W := 372.0        # design px of the button column
const DRAWER_W := 1080.0
const ROW_H := 48.0
const HELP_BLOCK := 220       # characters in one help paragraph before the next sentence starts a new one
const RUN_TOPIC := "The run"
const BATTLE_TOPIC := "Battle controls"

signal closed
signal rebuilt   # the card is a new control (a new window size or UI scale)


# The full Settings panel, in one place for the title and the pause menu (issues 1217, 3892 and 4302). Rows come from the
# title's SETTINGS_LAYOUT and SETTINGS_CHOICES; the opener owns the dim, the keys drawer and what a changed setting means.
class SettingsDrawer extends RefCounted:
	const KEYS_TEXT := "Configure"   # issue 1454 KEY-1: opens the Key bindings rebinding drawer
	# ST-4 rows are evenly spaced: the mock's 47 design px, closed up only as far as a window's height needs (Larger at
	# 1080 needs about 36), never under a control and its hairline
	const ROW_PITCH_MIN := 35.0
	const SECTION_GAP := 16.0     # design px between one section's last row and the next section's head

	var main: Node
	var root: Control
	var k := 1.0
	# [section, column, rows]; a "switch" row is ["switch", words, key, getter, setter] and a "cycle" row is
	# ["cycle", words, key, [[value, shown words], ...], getter, setter(value)]
	var layout: Array = []
	var choices := {}
	var defaults := {}            # a slider's first value when the settings file has none (the others start at 0.7)
	var locked := {}              # key -> [shown words ("" for the saved value), why it cannot change here (the tooltip)]
	var note := ""                # one quiet line over the footer
	var on_change := Callable()   # func(key): after a setting was changed and saved
	var on_close := Callable()
	var on_keys := Callable()
	var panel: PanelContainer
	var _ctrl_w := 0.0
	var _row_pitch := T3.ROW_PITCH
	var _rows: Array = []

	static func gap(h: float, k: float) -> Control:
		var g := Control.new()
		g.custom_minimum_size.y = int(round(h * k))
		g.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return g

	# 60-degree hex chamfers and one quiet steel edge (Tier 3 utility), with a drawer's margins
	static func frame_for(k: float) -> StyleBox:
		var frame := T3.frame_box(T3.UTILITY, k)
		frame.content_margin_left = int(round(36 * k))
		frame.content_margin_top = int(round(20 * k))
		frame.content_margin_right = int(round(40 * k))
		frame.content_margin_bottom = int(round(16 * k))
		return frame

	static func first_focus(n: Node) -> void:
		for b in n.find_children("*", "Button", true, false):
			if (b as Button).visible and not (b as Button).disabled and (b as Button).focus_mode != Control.FOCUS_NONE:
				(b as Button).grab_focus.call_deferred(true)
				return

	func s(v: float) -> int:
		return int(round(v * k))

	# focus_key names the row that takes the keyboard after a rebuild (the UI scale row); "" is a fresh opening
	func open(focus_key := "") -> PanelContainer:
		var texts: Array = ["On", "Off", KEYS_TEXT]
		for key in choices:
			for o in choices[key]:
				texts.append(o[1])
		for sec: Array in layout:
			for item: Array in sec[2]:
				if str(item[0]) == "cycle":
					for o in item[3]:
						texts.append(o[1])
		# every value box is one width: the widest value with the chevron's room kept clear at both sides (centred text)
		var widest := 0.0
		for t in texts:
			widest = maxf(widest, GS.sheet_medium().get_string_size(str(t), HORIZONTAL_ALIGNMENT_LEFT, -1, s(18)).x)
		_ctrl_w = maxf(ceilf(widest) + 2.0 * s(T3.CHEVRON_ROOM) + s(4), float(s(205)))
		var vs := root.get_viewport().get_visible_rect().size
		var dw := minf(float(s(DRAWER_W)), vs.x - float(s(24)))
		var opening := focus_key == ""   # a rebuild for a new UI scale does not lock in again
		panel = Kit.drawer(root, k, dw, false, bool(main.settings.get("reduce_motion", false)))
		panel.add_theme_stylebox_override("panel", frame_for(k))
		panel.set_meta("t3_style", T3.UTILITY)
		# issue 4663: the title's scene, the battle or the map behind goes out of focus, also while Key bindings stands in
		T3.stage_focus(panel, bool(main.settings.get("reduce_motion", false))).through_hide = true
		if opening:
			Kit.play(Kit.OPEN_CUE)
		var v := VBoxContainer.new()
		v.add_theme_constant_override("separation", 0)
		panel.add_child(v)
		v.add_child(Kit.heading("Settings", 34, k))
		v.add_child(gap(4, k))
		v.add_child(T3.tick_divider(k, T3.UTILITY, true))
		v.add_child(gap(10, k))
		# the columns scroll only if a window's shape leaves no room (a very narrow or very short window, or the battle's
		# extra rows at Larger); the heading and the footer stay put
		var sc := ScrollContainer.new()
		sc.name = "SettingsScroll"
		sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		sc.follow_focus = true
		v.add_child(sc)
		var cols := HBoxContainer.new()
		cols.add_theme_constant_override("separation", s(48))
		cols.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sc.add_child(cols)
		var col_a := _column()
		cols.add_child(col_a)
		var col_b := col_a
		if dw >= float(s(1000)):   # a narrow window stacks the sections in one column
			col_b = _column()
			cols.add_child(col_b)
		_rows.clear()
		for sec: Array in layout:
			var col := col_a if int(sec[1]) == 0 else col_b
			if col.get_child_count() > 0:
				col.add_child(gap(SECTION_GAP, k))
			col.add_child(T3.section_head(sec[0], k))
			col.add_child(gap(2, k))
			var items: Array = sec[2]
			for j in items.size():
				var row := _row(items[j], j < items.size() - 1)   # a section's last row has no hairline under it
				col.add_child(row)
				_rows.append(row)
		var fill := Control.new()
		fill.size_flags_vertical = Control.SIZE_EXPAND_FILL
		fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
		v.add_child(fill)
		if note != "":
			v.add_child(gap(6, k))
			var words := Kit.label(note, 17, k, GS.TEXT2, GS.sheet_body(), true)
			words.name = "SettingsNote"
			words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			v.add_child(words)
		v.add_child(gap(8, k))
		v.add_child(T3.tick_divider(k, T3.UTILITY))
		v.add_child(gap(10, k))
		# the footer: Back at the left (Esc does the same), the one ember action at the right
		var back := KeyBindingsDrawer.make_back(k, func() -> void: on_close.call())
		var done := Button.new()
		done.text = "Done"
		T3.primary(done, k, 19)
		done.custom_minimum_size.x = s(104)
		Kit.wire_sound(done, "primary")
		done.pressed.connect(func() -> void: on_close.call())
		v.add_child(Kit.action_bar(k, [back], done))
		_size_list(sc, cols)
		_fit.call_deferred(sc, cols)
		if opening:
			T3.enter_drawer(panel, k, bool(main.settings.get("reduce_motion", false)))
			first_focus(panel)   # the keyboard starts on Sound; its ring shows once the player navigates
		else:
			focus_row(focus_key)
		return panel

	func focus_row(key: String) -> void:
		if not is_instance_valid(panel):
			return
		for c in panel.find_children("*", "Control", true, false):
			if str(c.get_meta("setting_key", "")) == key:
				(c as Control).grab_focus.call_deferred()
				return

	func _column() -> VBoxContainer:
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 0)
		col.custom_minimum_size.x = s(440)
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		return col

	# after layout (wrapped names know their height only then): the scroll area is exactly as tall as the columns, or the
	# window's room if that is less
	func _fit(sc: ScrollContainer, cols: Control) -> void:
		if not is_instance_valid(sc) or not sc.is_inside_tree():
			return
		await sc.get_tree().process_frame
		if is_instance_valid(sc) and is_instance_valid(cols) and sc.is_inside_tree():
			_size_list(sc, cols)

	func _size_list(sc: ScrollContainer, cols: Control) -> void:
		var body := sc.get_parent() as VBoxContainer
		var drawer := body.get_parent() as PanelContainer
		var chrome := body.get_combined_minimum_size().y - sc.get_combined_minimum_size().y
		chrome += drawer.get_theme_stylebox("panel").get_minimum_size().y
		var room := sc.get_viewport().get_visible_rect().size.y - chrome
		# the rows keep the mock's spacing when the window has room, and close up evenly (never under a control and its
		# hairline) when it does not, so Larger at 1080 still needs no scrolling
		var pitch := T3.ROW_PITCH
		while true:
			_set_row_pitch(pitch)
			if cols.get_combined_minimum_size().y <= room or pitch <= ROW_PITCH_MIN:
				break
			pitch -= 1.0
		sc.custom_minimum_size.y = minf(cols.get_combined_minimum_size().y, maxf(0, room))

	func _set_row_pitch(pitch: float) -> void:
		_row_pitch = pitch
		for r in _rows:
			if is_instance_valid(r):
				(r as Control).custom_minimum_size.y = s(pitch)

	func _row(item: Array, line: bool) -> Control:
		if locked.has(item[2]):
			return _locked_row(item[1], item[2], line)
		match str(item[0]):
			"toggle": return _toggle(item[1], item[2], line)
			"slider": return _slider(item[1], item[2], 0.0, 1.0, line)
			"choice": return _choice(item[1], item[2], choices[item[2]], line)
			"switch": return _switch(item[1], item[2], item[3], item[4], line)
			"cycle": return _cycle(item[1], item[2], item[3], item[4], item[5], line)
		return _keys(item[1], item[2], line)

	func _words_for(key: String) -> String:
		if not choices.has(key):
			return "On" if bool(main.settings.get(key, false)) else "Off"
		var first: Array = choices[key][0]
		var now: Variant = first[0]   # a settings file from before this row reads as the list's first value
		if main.settings.has(key):
			now = main.settings[key]
		for o in choices[key]:
			if str(o[0]) == str(now):
				return str(o[1])
		return str(first[1])

	# A setting this place cannot change: its value stays readable, the control is off and says why.
	func _locked_row(t: String, key: String, line: bool) -> Control:
		var off := Button.new()
		off.text = str(locked[key][0]) if str(locked[key][0]) != "" else _words_for(key)
		T3.value(off, k, 18)
		off.set_meta("setting_key", key)
		off.disabled = true
		off.focus_mode = Control.FOCUS_NONE
		off.mouse_default_cursor_shape = Control.CURSOR_ARROW
		off.tooltip_text = str(locked[key][1])
		return T3.setting_row(t, off, k, _ctrl_w, null, _row_pitch, line)

	func _saved(key: String) -> void:
		main.save_settings()
		if on_change.is_valid():
			on_change.call(key)

	# A switch row (ST-4): the kit's recessed slide switch with On or Off beside it; the whole control clicks.
	func _toggle(t: String, key: String, line: bool) -> Control:
		if key == "tips": main.settings["tips"] = not load("res://ui/campaign/campaign_tips.gd").is_off()
		if not main.settings.has(key):
			main.settings[key] = key not in ["brisk_camera", "kill_cam", "colorblind"]
		var b := T3.toggle_switch(bool(main.settings[key]), k, 18)
		b.set_meta("setting_key", key)
		b.pressed.connect(func() -> void:
			main.settings[key] = not bool(main.settings[key])
			if key == "tips": load("res://ui/campaign/campaign_tips.gd").set_off(not main.settings[key])
			T3.set_switch(b, bool(main.settings[key]))
			_saved(key))
		return T3.setting_row(t, b, k, _ctrl_w, null, _row_pitch, line)

	# A switch the opener owns (the battle's view aids): read and set through its two callables, never the settings file.
	func _switch(t: String, key: String, getter: Callable, setter: Callable, line: bool) -> Control:
		var b := T3.toggle_switch(bool(getter.call()), k, 18)
		b.set_meta("setting_key", key)
		b.pressed.connect(func() -> void:
			setter.call()
			T3.set_switch(b, bool(getter.call())))
		return T3.setting_row(t, b, k, _ctrl_w, null, _row_pitch, line)

	# A choice the opener owns (the battle's floating combat text): the same value box as a choice row, read and set through
	# its two callables, never the settings file. A value the list does not know reads, and steps on, as the first one.
	func _cycle(t: String, key: String, opts: Array, getter: Callable, setter: Callable, line: bool) -> Control:
		var at := func() -> int:
			for j in opts.size():
				if str(opts[j][0]) == str(getter.call()):
					return j
			return 0
		var b := Button.new()
		b.text = str(opts[at.call()][1])
		T3.value(b, k, 18)
		b.set_meta("setting_key", key)
		b.pressed.connect(func() -> void:
			setter.call(opts[(int(at.call()) + 1) % opts.size()][0])
			b.text = str(opts[at.call()][1]))
		return T3.setting_row(t, b, k, _ctrl_w, null, _row_pitch, line)

	# A choice row (ST-4): the kit's chamfered value box; one forward step per press, including the wrap back to the first.
	func _choice(t: String, key: String, opts: Array, line: bool) -> Control:
		if not main.settings.has(key):
			main.settings[key] = opts[0][0]   # a settings file from before this row reads as the list's first value
		var b := Button.new()
		b.text = _words_for(key)
		T3.value(b, k, 18)
		b.set_meta("setting_key", key)
		b.pressed.connect(func() -> void:
			var i := 0
			for j in opts.size():
				if str(opts[j][0]) == str(main.settings[key]):
					i = j
			main.settings[key] = opts[(i + 1) % opts.size()][0]
			if key == "battle_aa":
				main.settings["taa"] = main.settings[key] == "taa"   # the old key stays readable by older builds and the showcase
			b.text = _words_for(key)
			_saved(key))
		return T3.setting_row(t, b, k, _ctrl_w, null, _row_pitch, line)

	# A level row (ST-4): the kit's recessed slider with ticks along its ember fill and a steel thumb, its percentage in
	# the monospace readout before the track.
	func _slider(t: String, key: String, lo: float, hi: float, line: bool) -> Control:
		var sl := T3.slider(k, lo, hi, 0.05)
		sl.set_meta("setting_key", key)
		if not main.settings.has(key):
			main.settings[key] = float(defaults.get(key, 0.7))
		sl.value = float(main.settings[key])
		var value := Kit.label("%d%%" % roundi(sl.value * 100), 18, k, GS.TEXT, Kit.mono_font(), false)
		value.name = "VolumeValue"
		value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		value.custom_minimum_size.x = ceilf(Kit.mono_font().get_string_size("100%", HORIZONTAL_ALIGNMENT_LEFT, -1, s(18)).x)
		var row := T3.setting_row(t, sl, k, _ctrl_w, value, _row_pitch, line)
		# issue 1559 item 23: a drag sets the volume live and saves once when it ends; a key step saves at once
		var dragging := [false]
		sl.drag_started.connect(func() -> void: dragging[0] = true)
		sl.drag_ended.connect(func(_changed: bool) -> void:
			dragging[0] = false
			_saved(key))
		sl.value_changed.connect(func(x: float) -> void:
			value.text = "%d%%" % roundi(x * 100)
			main.settings[key] = x
			if dragging[0]:
				main.apply_volumes()
			else:
				_saved(key))
		return row

	# Key bindings (ST-4 and #1454 KEY-1, at the foot of Battle): opens the Tier 3 Key bindings rebinding drawer.
	func _keys(t: String, key: String, line: bool) -> Control:
		var b := Button.new()
		b.text = KEYS_TEXT
		T3.value(b, k, 18)
		b.set_meta("setting_key", key)
		b.pressed.connect(func() -> void: on_keys.call())
		return T3.setting_row(t, b, k, _ctrl_w, null, _row_pitch, line)


# ---------------------------------------------------------------- the menu

var main: Node
# What the opener hands over. exits: [words, note, Callable] rows, in order. sections: Settings sections only this place
# has. locked and note: see SettingsDrawer. on_change: func(key) after a saved setting. battle_keys: func() -> BBCode of
# the battle's own key list ("" elsewhere).
var context := {}
var k := 1.0
var root: Control
var card: PanelContainer
var settings: SettingsDrawer
var settings_panel: PanelContainer
var help_panel: PanelContainer
var key_bindings_drawer: Control
var help_topic := ""
var _help_body: VBoxContainer
var _help_scroll: ScrollContainer
var _help_tabs := {}
var _built_vs := Vector2.ZERO
var _back_to := ""   # the menu button that opened the drawer now up: it takes the keyboard back
var _holding := false      # this menu paused the tree
var _was_paused := false   # what the tree goes back to
var _torn_down := false    # _let_go has run: close() and leaving the tree both ask for it


static func open(host: Node, menu_context := {}) -> CanvasLayer:
	var m: CanvasLayer = load("res://ui/pause_menu.gd").new()
	m.name = "PauseMenu"
	m.main = host
	m.context = menu_context
	host.add_child(m)
	return m


func s(v: float) -> int:
	return int(round(v * k))


func _ready() -> void:
	layer = LAYER
	process_mode = Node.PROCESS_MODE_ALWAYS
	_hold_game()
	_build()
	_show_menu(true)
	Kit.play(Kit.OPEN_CUE)
	get_viewport().size_changed.connect(_resized)


func _exit_tree() -> void:
	_let_go()


# The F9 note box's own way to stop a battle (playtest_notes.gd): the turn loop, shots in the air, waits, effects and
# battle sounds all stop with the tree, and parked.gd still knows a paused battle from one that was left. Holding only the
# turn loop would let the volley already under way play on behind the menu.
func _hold_game() -> void:
	if _holding or not bool(context.get("pause", false)):
		return
	_holding = true
	_was_paused = get_tree().paused
	get_tree().paused = true


func _let_go() -> void:
	if _torn_down:
		return
	_torn_down = true
	if main._note_up():   # a note opened over this menu goes first, on any screen: it puts back the pause it found here
		main.playtest_notes.cancel_note()
	if _holding:
		get_tree().paused = _was_paused


func _reduce_motion() -> bool:
	return bool(main.settings.get("reduce_motion", false))


func _build() -> void:
	_built_vs = get_viewport().get_visible_rect().size
	k = UiScale.k_for(_built_vs)
	root = Control.new()
	root.name = "PauseRoot"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = Kit.theme(k)
	add_child(root)
	var scrim := ColorRect.new()
	scrim.name = "PauseScrim"
	scrim.set_anchors_preset(Control.PRESET_FULL_RECT)
	scrim.color = Color(GS.INK, SCRIM_A)
	scrim.mouse_filter = Control.MOUSE_FILTER_STOP
	scrim.gui_input.connect(_on_scrim)
	root.add_child(scrim)
	T3.stage_focus(self, _reduce_motion()).dim(scrim)   # on the menu itself, so a rebuild keeps the picture where it is


# A new window size or UI scale: the same page again at the new size, the keyboard on the row it was on.
func _resized() -> void:
	if is_inside_tree() and get_viewport().get_visible_rect().size != _built_vs:
		rebuild.call_deferred()


func rebuild(focus_key := "") -> void:
	if not is_inside_tree() or is_queued_for_deletion():
		return
	var had_settings := is_instance_valid(settings_panel)
	var had_help := is_instance_valid(help_panel)
	var had_keys := is_instance_valid(key_bindings_drawer)
	var old := root
	settings_panel = null
	help_panel = null
	key_bindings_drawer = null
	card = null
	remove_child(old)
	old.queue_free()
	_build()
	_show_menu(false)
	if had_settings:
		open_settings(focus_key if focus_key != "" else "sound")
	elif had_help:
		open_help(help_topic)
	if had_keys:
		open_key_bindings()
	rebuilt.emit()


func _show_menu(fresh: bool) -> void:
	card = PanelContainer.new()
	card.name = "PauseCard"
	var frame := T3.frame_box(T3.UTILITY, k)
	frame.content_margin_left = s(28)
	frame.content_margin_right = s(28)
	frame.content_margin_top = s(20)
	frame.content_margin_bottom = s(26)
	card.add_theme_stylebox_override("panel", frame)
	card.set_meta("t3_style", T3.UTILITY)
	var centre := CenterContainer.new()
	centre.name = "PauseCentre"
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	centre.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(centre)
	centre.add_child(card)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", s(8))
	v.custom_minimum_size.x = s(CARD_W)
	card.add_child(v)
	v.add_child(Kit.heading("Menu", 34, k))
	v.add_child(T3.tick_divider(k, T3.UTILITY, true))
	var resume := _button("Resume", close, "Resume", true)
	resume.tooltip_text = "Resume (Esc)"
	v.add_child(resume)
	v.add_child(_button("Settings", open_settings.bind(""), "Settings"))
	v.add_child(_button("How to Play", open_help.bind(""), "HowToPlay"))
	var exits: Array = context.get("exits", [])
	if not exits.is_empty():
		v.add_child(T3.tick_divider(k, T3.UTILITY, true))
	for i in exits.size():
		v.add_child(_button(str(exits[i][0]), _leave.bind(exits[i][2]), "Exit%d" % i))
		if str(exits[i][1]) != "":
			var words := Kit.label(str(exits[i][1]), 17, k, GS.TEXT2, GS.sheet_body(), true)
			words.name = "ExitNote%d" % i
			words.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
			v.add_child(words)
	ModalFocus.attach(card, resume)
	if fresh:
		T3.enter_drawer(card, k, _reduce_motion())


func _button(words: String, cb: Callable, id: String, primary := false) -> Button:
	var b := Button.new()
	b.name = id
	b.text = words
	if primary:
		T3.primary(b, k, 19)
	else:
		T3.button(b, k, "cmd", 18)
	b.custom_minimum_size.y = s(ROW_H)
	Kit.wire_sound(b, "primary" if primary else "quiet")
	b.pressed.connect(cb)
	return b


func button(id: String) -> Button:
	return card.find_child(id, true, false) as Button if is_instance_valid(card) else null


# An exit closes the menu first, so whatever it opens (a failed save, a load cover) starts with a clear screen.
func _leave(action: Callable) -> void:
	close()
	action.call()


func close() -> void:
	if is_queued_for_deletion():
		return
	visible = false
	_let_go()   # before an exit runs: Save and Quit and the title need a game that moves
	queue_free()
	closed.emit()


# ---------------------------------------------------------------- Settings

func open_settings(focus_key := "") -> void:
	if is_instance_valid(settings_panel):
		return
	_drawer_up("Settings")
	var Title: Script = load("res://main/title.gd")   # the rows' one home; loaded here, as title.gd preloads this file
	settings = SettingsDrawer.new()
	settings.main = main
	settings.root = root
	settings.k = k
	settings.layout = Title.SETTINGS_LAYOUT + (context.get("sections", []) as Array)
	settings.choices = Title.SETTINGS_CHOICES
	settings.defaults = Title.SLIDER_DEFAULTS
	settings.locked = (context.get("locked", {}) as Dictionary).duplicate()
	if not main.world_bc7_available():
		settings.locked["world_bc7"] = ["Off", Title.BC7_MISSING]
	settings.note = str(context.get("note", ""))
	settings.on_change = _setting_changed
	settings.on_close = close_settings
	settings.on_keys = open_key_bindings
	settings_panel = settings.open(focus_key)


func _setting_changed(key: String) -> void:
	var told: Callable = context.get("on_change", Callable())
	if told.is_valid():
		told.call(key)
	if key == "ui_scale":
		rebuild(key)


func close_settings() -> void:
	if not is_instance_valid(settings_panel):
		return
	if is_instance_valid(key_bindings_drawer):   # Key bindings belongs to Settings: it goes with it
		key_bindings_drawer.queue_free()
		key_bindings_drawer = null
	main.save_settings()
	settings_panel.queue_free()
	settings_panel = null
	_drawer_down()


# Issue 4346: Key bindings takes Settings' place, never the space on top of it. Settings hides only after the drawer is up,
# so the drawer's focus trap still remembers the row that opened it. rebuild() comes through here too.
func open_key_bindings() -> void:
	if is_instance_valid(key_bindings_drawer):
		return
	key_bindings_drawer = KeyBindingsDrawer.open(root, k, _reduce_motion(), false, _on_keys_changed, _on_keys_closed)
	if is_instance_valid(settings_panel):
		T3.enter(settings_panel, k, true)   # ends its entrance, waiting or half way: that would show it again
		settings_panel.visible = false


func _on_keys_changed(overrides: Dictionary) -> void:
	main.settings["key_bindings"] = overrides
	main.save_settings()
	var told: Callable = context.get("on_change", Callable())
	if told.is_valid():
		told.call("key_bindings")


func _on_keys_closed() -> void:
	key_bindings_drawer = null
	if is_instance_valid(settings_panel):
		settings_panel.visible = true
		settings.focus_row("key_bindings")


# ---------------------------------------------------------------- How to Play

# The campaign's own How to play words (campaign_ui.gd HELP) and the live rules reference, plus the battle's key list when
# a battle opened the menu. One home for the text; this only lays it out.
func _help_topics() -> Dictionary:
	var out := {}
	var battle_keys: Callable = context.get("battle_keys", Callable())
	if battle_keys.is_valid():
		out[BATTLE_TOPIC] = [str(battle_keys.call())]
	var keys := {"weapons": KeyBindings.weapon_keys_plain(), "pan": KeyBindings.pan_keys_summary()}
	for action in ["turn_left", "turn_right", "confirm", "end_ship", "next_ship", "undo", "brace", "firing_arcs", "command", "ability", "ram"]:
		keys[action] = KeyBindings.key_label("vs_" + action)
	keys["confirm"] = KeyBindings.confirm_keys()
	keys["end_ship"] = KeyBindings.end_ship_keys()
	var ui_s: Script = load("res://ui/campaign/campaign_ui.gd") as Script
	out.merge(ui_s.call("help_topics_data", keys, battle_keys.is_valid()) as Dictionary, true)
	return out


func open_help(topic := "") -> void:
	if is_instance_valid(help_panel):
		return
	_drawer_up("HowToPlay")
	var topics := _help_topics()
	help_topic = topic if topics.has(topic) else str(topics.keys()[0])
	var vs := get_viewport().get_visible_rect().size
	help_panel = Kit.drawer(root, k, minf(float(s(DRAWER_W)), vs.x - float(s(24))), false, _reduce_motion())
	help_panel.name = "HelpDrawer"
	help_panel.add_theme_stylebox_override("panel", SettingsDrawer.frame_for(k))
	help_panel.set_meta("t3_style", T3.UTILITY)
	Kit.play(Kit.OPEN_CUE)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 0)
	help_panel.add_child(v)
	v.add_child(Kit.heading("How to Play", 34, k))
	v.add_child(SettingsDrawer.gap(4, k))
	v.add_child(T3.tick_divider(k, T3.UTILITY, true))
	v.add_child(SettingsDrawer.gap(12, k))
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", s(20))
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(cols)
	var tab_scroll := ScrollContainer.new()
	tab_scroll.name = "HelpTopics"
	tab_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	tab_scroll.follow_focus = true
	cols.add_child(tab_scroll)
	var tabs := VBoxContainer.new()
	tabs.add_theme_constant_override("separation", s(4))
	tabs.custom_minimum_size.x = s(300)
	tab_scroll.add_child(tabs)
	_help_tabs.clear()
	for name in topics:
		var b := Button.new()
		b.text = titled(str(name))
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.name = "Topic_" + str(name).replace(" ", "_").validate_node_name()
		b.pressed.connect(_show_topic.bind(str(name)))
		_help_tabs[name] = b
		tabs.add_child(b)
	var well := T3.recess(PanelContainer.new(), k)
	well.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	well.size_flags_vertical = Control.SIZE_EXPAND_FILL
	cols.add_child(well)
	_help_scroll = ScrollContainer.new()
	_help_scroll.name = "HelpScroll"
	_help_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_help_scroll.follow_focus = true
	well.add_child(_help_scroll)
	_help_body = VBoxContainer.new()
	_help_body.name = "HelpBody"
	_help_body.add_theme_constant_override("separation", s(10))
	_help_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_help_scroll.add_child(_help_body)
	v.add_child(SettingsDrawer.gap(10, k))
	v.add_child(T3.tick_divider(k, T3.UTILITY))
	v.add_child(SettingsDrawer.gap(10, k))
	var done := Button.new()
	done.text = "Done"
	T3.primary(done, k, 19)
	done.custom_minimum_size.x = s(104)
	Kit.wire_sound(done, "primary")
	done.pressed.connect(close_help)
	v.add_child(Kit.action_bar(k, [KeyBindingsDrawer.make_back(k, close_help)], done))
	_show_topic(help_topic)
	T3.enter_drawer(help_panel, k, _reduce_motion())
	(_help_tabs[help_topic] as Button).grab_focus.call_deferred(true)


func _show_topic(topic: String) -> void:
	var topics: Dictionary = _help_topics()
	if not topics.has(topic): topic = str(topics.keys()[0])
	help_topic = topic
	for name in _help_tabs:
		T3.wire_pick(_help_tabs[name], str(name) == topic, k, 18)
	for c in _help_body.get_children():
		_help_body.remove_child(c)
		c.queue_free()
	_help_scroll.scroll_vertical = 0
	_help_body.add_child(Kit.heading(topic, 24, k))
	var ref: Script = load("res://ui/theme/rules_reference.gd")
	if topic == ref.TOPIC:
		ref.build(_help_body, k)
	elif topic == HelpDiagrams.TOPIC:
		var ui_s: Script = load("res://ui/campaign/campaign_ui.gd") as Script
		if ui_s == null or ui_s.call("build_help_manual", _help_body, k) == null:
			var fallback_topic: String = str(topics.keys()[0])
			if fallback_topic != topic: _show_topic(fallback_topic)
	elif topic == BATTLE_TOPIC:
		_help_body.add_child(_rich(str((topics[topic] as Array)[0])))
	else:
		for paragraph: Variant in (topics[topic] as Array):
			for block in _sentences(str(paragraph)):
				_help_body.add_child(Kit.label(block, 18, k, GS.TEXT2, Kit.body_font(), true))


# Short paragraphs of whole sentences. The kit's own splitter cuts by length, so it can break one long sentence in two.
func _sentences(text: String) -> PackedStringArray:
	var out := PackedStringArray()
	var parts := text.split(". ", false)
	for i in parts.size():
		var words := parts[i] + ("." if i < parts.size() - 1 else "")
		if out.is_empty() or out[-1].length() + words.length() > HELP_BLOCK:
			out.append(words)
		else:
			out[-1] += " " + words
	return out


# The campaign page keeps its topics in sentence case; on this menu a button is in Title Case like every other (A2).
static func titled(words: String) -> String:
	var out := PackedStringArray()
	for w in words.split(" "):
		out.append(w if w in ["and", "of", "the", "to"] and not out.is_empty() else w.left(1).to_upper() + w.substr(1))
	return " ".join(out)


func _rich(bbcode: String) -> RichTextLabel:
	var t := RichTextLabel.new()
	t.bbcode_enabled = true
	t.fit_content = true
	t.scroll_active = false
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.add_theme_constant_override("line_separation", s(4))
	t.add_theme_color_override("default_color", GS.TEXT2)
	t.text = bbcode
	return t


func close_help() -> void:
	if not is_instance_valid(help_panel):
		return
	help_panel.queue_free()
	help_panel = null
	_drawer_down()


# A drawer takes the right side of the screen, so the menu card steps out until it closes.
func _drawer_up(from: String) -> void:
	_back_to = from
	if is_instance_valid(card):
		card.visible = false


func _drawer_down() -> void:
	if not is_instance_valid(card):
		return
	card.visible = true
	var b := button(_back_to)
	if b != null:
		b.grab_focus.call_deferred()


# ---------------------------------------------------------------- input

# One layer per press: a listening key row, then Key bindings, then the drawer, then the menu itself.
func back() -> void:
	if is_instance_valid(key_bindings_drawer):
		if not key_bindings_drawer.is_listening():
			Kit.play("ui_cancel")
			key_bindings_drawer.close()
		return
	Kit.play("ui_cancel")
	if is_instance_valid(settings_panel):
		close_settings()
	elif is_instance_valid(help_panel):
		close_help()
	else:
		close()


func _on_scrim(e: InputEvent) -> void:
	if not (e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT):
		return
	if is_instance_valid(key_bindings_drawer) and key_bindings_drawer.is_listening():
		key_bindings_drawer.cancel_listen("Rebind cancelled.")
	elif is_instance_valid(key_bindings_drawer) or is_instance_valid(settings_panel) or is_instance_valid(help_panel):
		back()   # a click beside a drawer closes it, as on the title; beside the menu it does nothing


func _scroll_help_manual(e: InputEventKey) -> bool:
	if not is_instance_valid(help_panel) or not help_panel.is_visible_in_tree() or is_instance_valid(key_bindings_drawer) or is_instance_valid(settings_panel): return false
	if ModalFocus.covered(self) or KeyBindings.is_typing(self) or help_topic != HelpDiagrams.TOPIC: return false
	var ui_s: Script = load("res://ui/campaign/campaign_ui.gd") as Script
	return ui_s != null and bool(ui_s.call("scroll_help_key", _help_scroll, e))


# The menu is the last child of main, so it hears an unhandled key before the screen behind it and lets none through.
func _unhandled_input(e: InputEvent) -> void:
	if not visible or not (e is InputEventKey):
		return
	var ke: InputEventKey = e as InputEventKey
	if ke.pressed and not ke.echo and _scroll_help_manual(ke): get_viewport().set_input_as_handled(); return
	get_viewport().set_input_as_handled()
	if e.is_action_pressed("ui_cancel"):
		back()
