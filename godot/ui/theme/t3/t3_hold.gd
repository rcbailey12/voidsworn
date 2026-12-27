extends Node2D
# Issue 4766: only an unbroken hold confirms. Another press always starts from empty.

signal filled

const ModalFocus := preload("res://ui/theme/modal_focus.gd")
const KeyBindings := preload("res://ui/theme/key_bindings.gd")
const STEP_MAX := 0.05   # a hitch never fills more than this much of a second

var manual := false   # a check steps advance() itself
var fill := 0.0
var _b: BaseButton
var _k := 1.0
var _rm = null
var _on := false
var _key := KEY_NONE   # the key that holds it, or KEY_NONE for the mouse


func setup(b: BaseButton, k: float, rm = null) -> void:
	name = "T3Hold"
	_b = b
	_k = k
	_rm = rm
	b.add_child(self, false, Node.INTERNAL_MODE_BACK)
	b.gui_input.connect(_heard)
	b.focus_exited.connect(func(): if _on and _key != KEY_NONE: stop())
	set_process(false)


func _heard(e: InputEvent) -> void:
	# A release or a trip outside and back can all arrive between two process frames.
	var mouse: bool = e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT
	var inside := e is InputEventMouse and Rect2(Vector2.ZERO, _b.size).has_point(e.position)
	if _on:
		if _key == KEY_NONE and e is InputEventMouse and (not inside or (mouse and not e.pressed)):
			stop()
		elif _key != KEY_NONE and e is InputEventKey and e.keycode == _key and not e.pressed:
			stop()
		return
	var key: bool = e is InputEventKey and e.pressed and not e.echo and KeyBindings.is_menu_confirm(e.keycode)
	if _b.disabled or not (key or (mouse and inside and e.pressed)):
		return
	_key = e.keycode if key else KEY_NONE
	_on = true
	fill = 0.0
	queue_redraw()
	set_process(true)


func _process(dt: float) -> void:
	if not manual: advance(dt)


func advance(dt: float) -> void:
	dt = minf(dt, STEP_MAX)
	if _on and not _held(): stop()
	if _on:
		fill = minf(1.0, fill + dt / _kit().HOLD_TIME)
		if fill >= 1.0:
			_on = false   # before the signal: what it starts may free this button or leave it standing
			fill = 0.0
			set_process(false)
			queue_redraw()
			filled.emit()
			return
	else:
		fill = maxf(0.0, fill - dt / _kit().HOLD_DRAIN)
		set_process(fill > 0.0)
	queue_redraw()


# Lets go. The fill drains, or is gone at once under Reduce Motion.
func stop() -> void:
	_on = false
	if _kit().reduce_motion_for(self, _rm):
		fill = 0.0
	set_process(fill > 0.0)
	queue_redraw()


func _held() -> bool:
	if _b.disabled or not _b.is_visible_in_tree(): return false
	var up: Node = _b
	while up != null:   # a page being replaced is only queued for deletion until the frame ends
		if up.is_queued_for_deletion(): return false
		up = up.get_parent()
	var top := ModalFocus.top_panel()
	if top != null and not top.is_ancestor_of(_b): return false
	if _key != KEY_NONE:
		return _b.has_focus() and Input.is_key_pressed(_key)
	return Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and Rect2(Vector2.ZERO, _b.size).has_point(_b.get_local_mouse_position())


func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_PAUSED, NOTIFICATION_EXIT_TREE] and _on:
		stop()


func _draw() -> void:
	if fill <= 0.0:
		return
	var kit := _kit()
	var inset := float(kit.px(4, _k))
	var line := float(kit.px(3, _k))
	var span: Vector2 = kit.face_span(_b, inset, _k)   # the narrowest part, so no corner of the fill leaves the face
	var from := maxf(span.x, inset)
	var wide := (minf(span.y, _b.size.x - inset) - from) * fill
	if wide <= 0.0 or _b.size.y < inset * 2.0 + line: return
	var danger: Color = kit.colour(&"danger")
	draw_rect(Rect2(from, inset, wide, _b.size.y - inset * 2.0), Color(danger, kit.HOLD_WASH))
	draw_rect(Rect2(from, _b.size.y - inset - line, wide, line), danger)


static func _kit() -> GDScript:
	return load("res://ui/theme/t3_kit.gd")
