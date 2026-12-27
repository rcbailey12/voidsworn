extends PanelContainer
## A readout in the Tab order. The choice underneath still owns the whole mouse
## gesture. The explanation is drawn outside the scroll clip and takes no space.

const GS := preload("res://ui/theme/glass_shell.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")

var _tip: PanelContainer
var _ring: StyleBox
var _gap: float
var _hover := false
var _scroll: ScrollContainer
var _whole: Control = self   # what the explanation keeps clear of: the whole event choice this stands in, if any


func setup(label: Control, detail: String, k: float) -> void:
	focus_mode = FOCUS_ALL
	mouse_filter = MOUSE_FILTER_PASS
	label.mouse_filter = MOUSE_FILTER_IGNORE
	add_child(label)
	accessibility_description = detail
	_ring = GS.focus_ring(k)
	_gap = Kit.px(10, k)
	_tip = PanelContainer.new()
	_tip.name = "Explanation"
	_tip.top_level = true
	_tip.z_index = 1
	_tip.mouse_filter = MOUSE_FILTER_IGNORE
	_tip.add_theme_stylebox_override("panel", GS.tip(k))
	var words := Kit.label(detail, 17, k, GS.TEXT)
	words.custom_minimum_size.x = Kit.px(280, k)
	_tip.add_child(words)
	add_child(_tip)
	_tip.hide()
	mouse_entered.connect(_set_hover.bind(true))
	mouse_exited.connect(_set_hover.bind(false))
	focus_entered.connect(_refresh)
	focus_exited.connect(_refresh)


func _ready() -> void:
	var ancestor := get_parent()
	while ancestor != null and not ancestor is ScrollContainer:
		if ancestor.get_meta("press_act", "") == "eventChoice": _whole = ancestor
		ancestor = ancestor.get_parent()
	_scroll = ancestor as ScrollContainer
	_refresh()


func _set_hover(on: bool) -> void:
	_hover = on
	_refresh()


func _refresh() -> void:
	queue_redraw()
	var active := _hover or has_focus()
	set_process(active)
	if active:
		_process(0.0)
	else:
		_tip.hide()


func _process(_delta: float) -> void:
	# A keyboard selection and a pointer on another chip share one reading area.
	var hovered := get_viewport().gui_get_hovered_control()
	if not _hover and hovered != null and hovered != self and hovered.get_script() == get_script():
		_tip.hide()
		return
	var bounds := get_viewport_rect().grow(-_gap)
	var row := get_global_rect()
	if _scroll != null:
		row = row.intersection(_scroll.get_global_rect())
	_tip.visible = row.has_area()
	if not _tip.visible: return
	var clear := row if _whole == self else _whole.get_global_rect().intersection(_scroll.get_global_rect())
	var pos := Vector2(row.position.x if _whole == self else clear.position.x - _gap, clear.end.y + _gap)   # clear of the figures of the next choice
	if _scroll != null and _scroll.get_global_rect().end.x + _tip.size.x + 4 * _gap <= bounds.end.x:
		pos = Vector2(_scroll.get_global_rect().end.x + 4 * _gap, row.position.y)
	elif pos.y + _tip.size.y > bounds.end.y:
		pos.y = clear.position.y - _gap - _tip.size.y
	elif _whole != self and pos.y + _tip.size.y > _scroll.get_global_rect().end.y: pos.x -= 2 * _gap   # clear of the widest confirm button
	_tip.global_position = pos.clamp(bounds.position, bounds.end - _tip.size).round()


func _draw() -> void:
	if has_focus():
		draw_style_box(_ring, Rect2(Vector2.ZERO, size))
