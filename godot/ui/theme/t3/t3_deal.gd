extends Node
# Issue 4766: reserve every card's space. The first press lands them all and must never buy or take anything.

const KeyBindings := preload("res://ui/theme/key_bindings.gd")
const STEP_MAX := 0.05
const THROUGH := [KEY_ESCAPE, KEY_TAB, KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN]
const QUIET := [KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META, KEY_CAPSLOCK]

var manual := false   # a check steps advance() itself
var can_select_first: Callable   # only the picker can tell when confirm just highlights option one
var _cards: Array = []
var _k := 1.0
var _rm = null
var _at := 0.0
var _shown := 0


func setup(cards: Array, k: float, rm = null) -> void:
	name = "T3Deal"
	_cards = cards.duplicate()
	_k = k
	_rm = rm
	for card: Control in _cards:
		card.modulate.a = 0.0


func _ready() -> void:
	advance(0.0)   # the first card is there on the first frame


func _process(dt: float) -> void:
	if not manual: advance(dt)


func advance(dt: float) -> void:
	var kit := _kit()
	_at += minf(dt, STEP_MAX)
	while _shown < _cards.size() and (_shown >= kit.DEAL_MAX or _at + 0.0001 >= kit.DEAL_GAP * _shown):
		if is_instance_valid(_cards[_shown]):
			kit.enter_offset(_cards[_shown], _k, _rm, false)
		_shown += 1
	if _shown >= _cards.size():
		queue_free()   # the last card finishes its own landing


# Every card at its place now.
func finish() -> void:
	_shown = _cards.size()
	for card in _cards:
		if is_instance_valid(card):
			_kit().enter_offset(card, _k, true, false)
	queue_free()


func _input(e: InputEvent) -> void:
	var click: bool = e is InputEventMouseButton and e.pressed and e.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]
	var key: bool = e is InputEventKey and e.pressed and not e.echo and not (e.keycode in QUIET or (e.keycode >= KEY_F1 and e.keycode <= KEY_F35))
	if _shown >= _cards.size() or not (click or key):
		return
	var through := _goes_on(e)   # asked before the rest land: only what the player could see counts
	finish()
	if not through:
		get_viewport().set_input_as_handled()


func _goes_on(e: InputEvent) -> bool:
	if e is InputEventKey:
		if KeyBindings.is_menu_confirm(e.keycode):
			return can_select_first.is_valid() and can_select_first.call()
		return e.keycode in THROUGH or (e.keycode >= KEY_0 and e.keycode <= KEY_9) or (e.keycode >= KEY_KP_0 and e.keycode <= KEY_KP_9)
	return e.button_index == MOUSE_BUTTON_LEFT and _cards.slice(0, _shown).any(func(card) -> bool:
		if not is_instance_valid(card) or not card.is_visible_in_tree(): return false
		var c := card as Control
		while c != null:
			if (c == card or c.clip_contents) and not c.get_global_rect().has_point(e.position): return false
			c = c.get_parent_control()
		return true)


func _notification(what: int) -> void:
	if what in [NOTIFICATION_WM_WINDOW_FOCUS_OUT, NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_PAUSED, NOTIFICATION_EXIT_TREE] and _shown < _cards.size():
		finish()   # no card may ever stay clear


static func _kit() -> GDScript:
	return load("res://ui/theme/t3_kit.gd")
