extends Container
# The clip round a block that folds (issue 4721, T3.fold and T3.set_fold). The block shows or hides at once, so what is
# shut takes no click and no focus, and only the room it stands in glides. The rows below move with that room, so a row is
# always clicked where it is drawn. A plain write to the block's `visible` still works: the clip follows it at once.

signal settled(open: bool)

var box: Control
var share := 0.0            # the part of the block's height the page gives it, 0 to 1
var _full := Vector2.ZERO   # the block's size as it began to shut
var _quiet := false
var _glide: Tween


func setup(inner: Control) -> void:
	name = "Fold"
	mouse_filter = MOUSE_FILTER_IGNORE
	size_flags_horizontal = inner.size_flags_horizontal
	box = inner
	add_child(inner)
	inner.visibility_changed.connect(_followed)
	_land(inner.visible)


func turn(on: bool, time: float) -> void:
	if on == box.visible:
		return
	if not on:
		_full = box.get_combined_minimum_size()
	_stop()
	_quiet = true   # showing this clip tells the block too, and that is not somebody else's write
	box.visible = on
	visible = true
	_quiet = false
	var left := time * absf(float(on) - share)
	if left <= 0.0 or not is_visible_in_tree():
		_land(on)
		return
	clip_contents = true
	_glide = create_tween()
	_glide.tween_method(_step, share, float(on), left).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT if on else Tween.EASE_IN)
	_glide.tween_callback(_land.bind(on))


func _step(f: float) -> void:
	share = f
	update_minimum_size()


func _land(on: bool) -> void:
	_quiet = true
	share = float(on)
	visible = on
	clip_contents = not on   # an open block's focus rings may stand out past its edge
	_quiet = false
	update_minimum_size()
	settled.emit(on)


func _followed() -> void:
	if _quiet or (share == float(box.visible) and visible == box.visible):
		return
	_stop()
	_land(box.visible)


func _stop() -> void:
	if _glide != null and _glide.is_valid():
		_glide.kill()


func _get_minimum_size() -> Vector2:
	if box == null:
		return Vector2.ZERO
	var want := box.get_combined_minimum_size() if box.visible else _full
	return Vector2(want.x, roundf(want.y * share))


func _notification(what: int) -> void:
	if what == NOTIFICATION_SORT_CHILDREN and box != null and box.visible:
		fit_child_in_rect(box, Rect2(Vector2.ZERO, Vector2(size.x, box.get_combined_minimum_size().y)))
