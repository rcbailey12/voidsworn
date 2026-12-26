extends Node2D
# The ember bar under a tab strip's open tab (issue 4721, T3.tab_slide). It is an internal child, so a strip that frees
# and rebuilds its tabs keeps it, and no container places it. It measures only after the strip has sorted its tabs, so
# it never reads an old place. A pick on the same row slides. The first showing, another row, or a tab that moved by itself snaps.

var k := 1.0
var rm = null
var bar := Rect2()
var _strip: Container
var _tab: Control
var _picked := false
var _room := Vector2.ZERO
var _from := Rect2()
var _goal := Rect2()
var _slide: Tween


func setup(strip: Container, scale_k: float, force_rm = null) -> void:
	name = "T3TabSlide"
	k = scale_k
	rm = force_rm
	_strip = strip
	strip.add_child(self, false, Node.INTERNAL_MODE_BACK)
	strip.sort_children.connect(_sorted)


# Names the open tab. The move waits for the strip's own sort, which this asks for.
func to(tab: Control) -> void:
	_tab = tab
	_picked = true
	_strip.queue_sort()


func _sorted() -> void:
	if not is_instance_valid(_tab) or _tab.get_parent() != _strip:
		return
	var kit := _kit()
	var picked := _picked
	_picked = false
	var thick := float(kit.px(kit.SLIDE_BAR, k))
	var inset := float(kit.px(kit.SLIDE_INSET, k))
	var at := Rect2(_tab.position.x + inset, _tab.position.y + _tab.size.y - thick, maxf(0.0, _tab.size.x - inset * 2.0), thick)
	var same_place := _strip.size == _room and at.position.y == _goal.position.y
	_room = _strip.size
	if at == _goal:
		return   # sorted again with nothing moved: a running slide goes on
	_goal = at
	_from = bar
	if _slide != null and _slide.is_valid():
		_slide.kill()
	if not picked or not same_place or not bar.has_area() or not is_visible_in_tree() or kit.reduce_motion_for(self, rm):
		_step(1.0)
		return
	_slide = create_tween()
	_slide.tween_method(_step, 0.0, 1.0, kit.SLIDE_TIME).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func _step(f: float) -> void:
	bar = Rect2(_from.position.lerp(_goal.position, f), _from.size.lerp(_goal.size, f))
	queue_redraw()


func _draw() -> void:
	if bar.has_area():
		draw_rect(bar, _kit().colour(&"act"))


static func _kit() -> GDScript:
	return load("res://ui/theme/t3_kit.gd")   # the kit preloads this file, so this file asks for it when used
