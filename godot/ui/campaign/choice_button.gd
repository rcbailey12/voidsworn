extends PanelContainer
# A choice button (the browser's .choice): a bold line, a small line under it, sized by its text. Mouse click, or Enter / Space
# when focused. Emits pressed. Disabled choices ignore input; the caller dims their words and marks them (a LOCKED tag), never
# the backing (ui_style.md 3, MN12: the old 50% fade of the whole choice is gone). Focus draws the shared ring (ring).
# In a dialog (selecting, issue 4299 A5) a click or the keyboard's focus only selects the card and emits chosen; Enter on
# the selected card, or the dialog's own button, fires it.

signal pressed
signal chosen

var disabled := false
var taken := false   # disabled because the player has it, not blocked: a click on it is no refusal (issue 4721)
var sb_normal: StyleBox
var sb_hover: StyleBox
var sb_selected: StyleBox
var sb_pressed: StyleBox
var selecting := false
var on_confirm := Callable()   # what Enter on the selected card does, when that is more than the card's own action
var selected := false
var _hover := false
var _mouse_down := false
var ring: StyleBox = null   # the focus ring (glass_shell.gd focus_ring), drawn round the choice while it has focus

func setup(normal: StyleBox, hover: StyleBox, down: StyleBox, is_disabled: bool) -> void:
	sb_normal = normal; sb_hover = hover; sb_pressed = down; disabled = is_disabled
	focus_mode = Control.FOCUS_NONE if disabled else Control.FOCUS_ALL
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_ARROW if disabled else Control.CURSOR_POINTING_HAND
	if hover is StyleBoxTexture:
		preload("res://ui/theme/orders_kit.gd").wire_feedback(self, hover)
	mouse_entered.connect(func(): _hover = true; _style())
	mouse_exited.connect(func(): _hover = false; _style())
	focus_entered.connect(func() -> void:
		if selecting and not disabled: chosen.emit()
		_style())
	focus_exited.connect(_style)
	_style()

func set_selected(on: bool) -> void:
	selected = on
	_style()

func fire() -> void:
	if not disabled: _fire()

func _style() -> void:
	var s = sb_normal
	if not disabled and _mouse_down and _hover: s = sb_pressed
	elif not disabled and sb_selected != null and (selected or (has_focus() and not selecting)): s = sb_selected
	elif not disabled and (_hover or has_focus()): s = sb_hover
	add_theme_stylebox_override("panel", s)
	queue_redraw()

func _draw() -> void:
	if ring != null and not disabled and has_focus(): draw_style_box(ring, Rect2(Vector2.ZERO, size))

func _gui_input(e: InputEvent) -> void:
	if disabled:
		if not taken: preload("res://ui/theme/t3_kit.gd").refused(self, e)
		return
	if e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT:
		accept_event()
		var inside := Rect2(Vector2.ZERO, size).has_point(e.position)
		if e.pressed:
			_mouse_down = inside
			_hover = inside
			if inside: grab_focus()
			_style()
		else:
			var fire := _mouse_down and inside
			_mouse_down = false
			if fire and selecting:
				chosen.emit()
				_style()
			elif fire: _fire()
			else: _style()
	elif e is InputEventKey and e.pressed and not e.echo and e.keycode in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
		accept_event()
		if selecting and not selected: chosen.emit()
		elif on_confirm.is_valid(): on_confirm.call()
		else: _fire()

func _fire() -> void:
	taken = true
	disabled = true
	mouse_default_cursor_shape = Control.CURSOR_ARROW
	_style()
	pressed.emit()
