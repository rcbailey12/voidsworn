extends Node
## One hover clock for a family of triggers that share a card (issue 4663): the rows of a list, the tiles of a strip.
## Make it with T3.tooltip_group(host, popup_rect): the timings live in the kit's motion table, never here.
##
## Instant tooltips. The first hover waits initial_delay. Once a card has opened the group is warm: the next trigger opens
## its card on the pointer's own frame. The group goes cold after reset_delay with the pointer on none of them.
##
## Safe triangle. A pointer leaving a trigger toward its open card is on its way to read it. While it stays inside the
## triangle from the last point it held on the trigger to the card's two near corners, the card stays and the triggers it
## crosses wait. Turning away, coming back toward the triggers, or resting for `dwell` ends the trip: the trigger under the
## pointer opens at once.
##
## Losing the window. When the pointer or the focus leaves it, whatever the pointer had waiting, open or queued goes, and
## nothing opens for the pointer until the mouse really moves again.
##
## The keyboard. The pointer's place is followed the same way whoever opened the card, so a trip to it is safe with or
## without the keyboard's focus on its trigger. The focus decides one thing only, in _let_go: when the pointer is done
## with a trigger that has the focus, its open card stays.
##
## A trigger has two layers, because a row's own light must never wait on a timer:
##   arm / disarm   at once on entering and leaving (light the row, preview its route)
##   open / close   the card, on the clock above
## Whatever was armed is disarmed, however it ends: the pointer leaves, the row goes, or the whole page is rebuilt.
## A trigger or a whole page that is only moved in the tree keeps its cards; one that is freed is forgotten.
## A trigger's callbacks run whole. One that changes the cursor's shape makes the engine send the mouse's newest place at
## once, from inside that call; a trigger the pointer reaches or leaves that way is taken up when the callbacks are done.
## A hover signal that did not come from the pointer (keyboard focus, a check that emits it) opens and closes at once.
##
## The pointer is read from the mouse events themselves, never by asking the window where the mouse is now: that answers for
## a later moment, and a fast sweep would look like a hover with no pointer behind it. The engine sends a row's exit before
## the event reaches _input, so an exit is only noted, and judged a moment later once the event's own point is known.
##
## No tween and no Timer: advance(dt) is the whole clock. A check sets `manual`, pushes mouse motion and steps it by hand.

const EDGE := 4.0           # px round a trigger that still count as on it (the kit lifts a hovered row by 1.5)
const PROGRESS := 0.5       # px nearer the card that count as still travelling
const STEP_MAX := 0.1       # s: a hitch never eats a whole delay
const LOST := &"t3_pointer_lost"   # on the window, so the group of a page rebuilt meanwhile knows it too

var initial_delay := 0.0
var reset_delay := 0.0
var dwell := 0.0
var slop := 0.0             # px of slack round the triangle, for a hand that does not draw straight lines
var popup_rect := Callable()   # func() -> Rect2 on the triggers' canvas; an empty rect is no card to travel to
var at_once := Callable()      # func() -> bool: another card on the screen is being read, so this one takes over with no wait

var manual := false         # checks: only advance() moves the clock

var _triggers := {}         # instance id -> {"arm", "disarm", "open", "close", "focus", "wires"}
var _over: Control = null   # the trigger whose card is open or on its way
var _open := false
var _wait := -1.0           # s until the card opens; below 0 nothing is due
var _by_pointer := false     # the pointer is on it, or on its way from it to the card, whoever opened it
var _warm := false
var _idle := 0.0
var _apex := Vector2.ZERO   # the last point the pointer held on the trigger...
var _seen := false          # ...once an event has given one: a screen can use up the very event that brought the pointer in
var _at := Vector2.ZERO     # where the last mouse event was, in window px
var _left := false          # the pointer is off the trigger, and where it is heading is not judged yet
var _holding := false
var _best := 0.0            # the nearest the pointer has come to the card on this trip
var _stall := 0.0
var _next: Control = null   # the trigger under a travelling pointer, waiting its turn
var _owed: Control = null   # the trigger the engine has the pointer on while the window has LOST it: it opens when the mouse moves
var _calling := 0           # a trigger's callbacks are running...
var _late: Array[Array] = []   # ...and the pointer moved: [trigger, whether it entered]
var _tick := 0


func _ready() -> void:
	if _over == null:
		set_process(false)


func _enter_tree() -> void:
	get_window().mouse_exited.connect(_window_left)
	_prune()
	for id in _triggers:
		_wire(id)   # the page was moved


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_MOUSE_EXIT or what == NOTIFICATION_WM_WINDOW_FOCUS_OUT:
		_window_left()


func _exit_tree() -> void:
	get_window().mouse_exited.disconnect(_window_left)
	for id in _triggers:
		_unwire(id)   # first: letting go can move the pointer onto another row of a page on its way out
	_late.clear()
	_next = null
	_owed = null
	_drop()
	_warm = false


## arm and disarm may be left out. With `focus`, keyboard focus opens the card at once and holds it open.
func add(trigger: Control, open: Callable, close: Callable, arm := Callable(), disarm := Callable(), focus := false) -> void:
	var id := trigger.get_instance_id()
	if _triggers.has(id):
		_unwire(id)
	var wires := [
		[trigger.mouse_entered, _on_enter.bind(trigger)],
		[trigger.mouse_exited, _on_exit.bind(trigger)],
		[trigger.gui_input, _on_input.bind(trigger)],
		[trigger.tree_exiting, _leaving.bind(trigger)],
	]
	if focus:
		wires.append([trigger.focus_entered, show_now.bind(trigger)])
		wires.append([trigger.focus_exited, _release.bind(trigger)])
	_triggers[id] = {"arm": arm, "disarm": disarm, "open": open, "close": close, "focus": focus, "wires": wires}
	_wire(id)


## The card for this trigger, with no wait: keyboard focus, or a screen that points at a row itself.
func show_now(trigger: Control) -> void:
	if trigger == _over and _open and _card().has_area():
		return   # its card is up already, and a pointer on its way there goes on
	_commit(trigger, true)


## Close the card and let every trigger go. The screen changed under the pointer.
func dismiss() -> void:
	_next = null
	_drop()


func current() -> Control:
	return _over


func is_open() -> bool:
	return _open


func is_warm() -> bool:
	return _warm


## True while the card stays open for a pointer that has left its trigger, on its way to the card as far as anyone knows.
func is_holding(trigger: Control = null) -> bool:
	return (_holding or _left) and (trigger == null or trigger == _over)


# ---------------------------------------------------------------- the clock
func _process(_dt: float) -> void:
	var now := Time.get_ticks_usec()   # real seconds: a slowed battle never slows a hover
	var dt := clampf(float(now - _tick) / 1000000.0, 0.0, STEP_MAX)
	_tick = now
	if not manual:
		advance(dt)


func advance(dt: float) -> void:
	if _over != null and (not is_instance_valid(_over) or not _over.is_visible_in_tree()):
		_drop()
	if _over == null and _next != null:
		_end_trip()   # the open card's row went away: a row that was waiting for the trip to end takes over
	if _over == null:
		_idle += dt
		if _idle >= reset_delay:
			_prune()
			_warm = false
			set_process(false)
		return
	var at := _pointer()
	if _left:
		_judge(at)   # an exit with no mouse event behind it: the pointer left the window, or something covered the row
		return
	if _holding:
		_travel(at, dt)
		return
	if _by_pointer and _seen and not _on(_over, at):   # the row scrolled out from under a still pointer
		_let_go()
		return
	if _wait >= 0.0:
		_wait -= dt
		if _wait <= 0.0:
			_show()


func _wake() -> void:
	_tick = Time.get_ticks_usec()
	set_process(true)


# ---------------------------------------------------------------- the pointer
func _input(event: InputEvent) -> void:
	if not event is InputEventMouse:
		return
	_at = (event as InputEventMouse).position
	# A hand on the mouse. When the engine itself repeats the mouse's last place it sends the enters and exits, never this.
	get_window().remove_meta(LOST)
	var under := _owed
	_owed = null
	if is_instance_valid(under) and _hovered(under):
		_on_enter(under)
	if _over != null and _left:
		_judge(_pointer())
	elif _over != null and _holding:
		_travel(_pointer(), 0.0)
	if _over != null and _by_pointer and not _holding:
		_keep_place()


func _on_enter(trigger: Control) -> void:
	if _calling > 0:
		_late.append([trigger, true])
		return
	if _hovered(trigger) and get_window() != null and get_window().has_meta(LOST):
		_owed = trigger
		return
	if trigger == _over and (_open or _wait >= 0.0):
		_left = false   # back on its own trigger
		_holding = false
		_next = null
		_by_pointer = _hovered(trigger)
		return
	if _left or _holding:
		_next = trigger
		return
	_commit(trigger, false)


func _on_exit(trigger: Control) -> void:
	if _calling > 0:
		_late.append([trigger, false])
		return
	if trigger == _next:
		_next = null
	elif trigger == _over and not _holding:
		if _by_pointer and _open:
			_left = true
		else:
			_let_go()


# A press is a decision made: the card gets out of its way until the pointer comes back.
func _on_input(event: InputEvent, trigger: Control) -> void:
	if not event is InputEventMouseButton:
		return
	if trigger == _next:
		dismiss()
	elif trigger == _over:
		_left = false
		_holding = false
		_next = null
		_open = false
		_wait = -1.0
		_call(trigger, ["close"])


func _release(trigger: Control) -> void:
	if trigger == _over:
		_drop()


# Off the trigger, at a known point: either on the way to the card, or done with it.
func _judge(at: Vector2) -> void:
	_left = false
	if not _seen:
		var row := _over.get_global_rect()
		# It came and went between two events: take the edge it left by, inside the row, whose far edges are not part of it.
		_apex = at.clamp(row.position, (row.end - Vector2.ONE).max(row.position))
	var card := _card()
	if card.has_area() and _gap(at, card) < _gap(_apex, card) and in_safe_triangle(at, _apex, card, slop):
		_holding = true
		_best = _gap(at, card)
		_stall = 0.0
	else:
		_end_trip()


# One step of the trip from the trigger to the card.
func _travel(at: Vector2, dt: float) -> void:
	var card := _card()
	if Input.get_mouse_button_mask() != 0:
		dismiss()
		return
	if not card.has_area() or not in_safe_triangle(at, _apex, card, slop):
		_end_trip()
		return
	var gap := _gap(at, card)
	if gap < _best - PROGRESS:
		_best = gap
		_stall = 0.0
	elif _next != null and gap > _best + slop:
		_end_trip()   # further back than a hand trembles: it has turned round, and stands on another trigger
	elif _next != null or gap > 0.0:   # on the card with no trigger under it, it is reading
		_stall += dt   # on open ground a pointer going back to its own row keeps the card this long, so it does not blink
		if _stall >= dwell:
			_end_trip()


# The pointer or the focus left the window: nothing the pointer had waiting, open or queued outlives it.
func _window_left() -> void:
	get_window().set_meta(LOST, true)   # first: the engine can put the pointer back on a trigger while this one lets go
	var pointed := _over != null and (_by_pointer or not _open)   # with its card closed by a press, a row is lit for the pointer alone
	if _next != null:
		_owed = _next
	elif pointed and not is_holding():
		_owed = _over
	_next = null
	if pointed:
		_let_go()


# The trip is over. The trigger it stopped on opens in the same step; on open ground the pointer just lets go.
func _end_trip() -> void:
	if _next != null:
		_drop()   # letting go can move the pointer on (see _call), so who is next is read after it
	else:
		_let_go()
	var next := _next
	_next = null
	if _over == null and is_instance_valid(next) and next.is_visible_in_tree() and _hovered(next):
		_commit(next, false)


# The pointer is done with the trigger, and no other takes its place. With the keyboard's focus on it the open card stays.
func _let_go() -> void:
	if not _keyboard_holds():
		_drop()
		return
	_by_pointer = false
	_left = false
	_holding = false
	_seen = false


# Where the pointer is on the trigger: the point a trip to the card is measured from.
func _keep_place() -> void:
	if _on(_over, _pointer()):
		_apex = _pointer()
		_seen = true


## The card's two near corners as seen from the apex: the ends of the edge that faces it, or of the two edges that do
## when the apex sits off a corner.
static func near_corners(apex: Vector2, card: Rect2) -> PackedVector2Array:
	var side := Vector2(signf(apex.x - clampf(apex.x, card.position.x, card.end.x)), signf(apex.y - clampf(apex.y, card.position.y, card.end.y)))
	var near := Vector2(card.end.x if side.x > 0.0 else card.position.x, card.end.y if side.y > 0.0 else card.position.y)
	var far := card.position + card.end - near
	if side.y == 0.0:
		return PackedVector2Array([Vector2(near.x, card.position.y), Vector2(near.x, card.end.y)])
	if side.x == 0.0:
		return PackedVector2Array([Vector2(card.position.x, near.y), Vector2(card.end.x, near.y)])
	return PackedVector2Array([Vector2(far.x, near.y), Vector2(near.x, far.y)])


static func in_safe_triangle(at: Vector2, apex: Vector2, card: Rect2, slack := 0.0) -> bool:
	if card.has_point(at):
		return true
	var target := card.grow(slack)
	if target.has_point(apex):
		return target.has_point(at)
	# the apex steps back by the slack, so the first pixel off the trigger already has some width to move in
	var from := apex + (apex - target.get_center()).normalized() * slack
	var corners := near_corners(from, target)
	return target.has_point(at) or Geometry2D.point_is_inside_triangle(at, from, corners[0], corners[1])


# ---------------------------------------------------------------- one trigger to the next
func _commit(trigger: Control, now: bool) -> void:
	if not is_inside_tree() or not trigger.is_inside_tree() or not _triggers.has(trigger.get_instance_id()):
		return   # a rebuilt list can still move the pointer over a row of the old one
	var by_pointer := not now and _hovered(trigger)
	_drop()
	# The pointer can move on while the last trigger lets go (see _call). This one has had its exit by then and must not open.
	if _over != null or (by_pointer and not _hovered(trigger)):
		return
	_next = null
	_over = trigger
	_seen = false
	_by_pointer = _hovered(trigger)   # also when the keyboard opens it: the pointer may be resting there
	if _by_pointer:
		_keep_place()
	_wait = initial_delay
	_wake()
	_call(trigger, ["arm"])
	if _over == trigger and (now or _warm or not _by_pointer or initial_delay <= 0.0 or (at_once.is_valid() and at_once.call())):
		_show()


func _show() -> void:
	_wait = -1.0
	_open = true
	_warm = true
	_call(_over, ["open"])


# State clears before the callbacks run: a close that dismisses the group again finds nothing left to do.
func _drop() -> void:
	if _over == null:
		return
	var was := _over
	_over = null
	_open = false
	_wait = -1.0
	_left = false
	_holding = false
	_by_pointer = false
	_idle = 0.0
	_call(was, ["close", "disarm"])


# A trigger leaves the tree. Its card goes, whether it is freed or only moved to another place on the page, as the Shipyard
# moves its stat tiles between tabs. One freed along with its parent cannot say so yet: _prune asks when it is done.
func _leaving(trigger: Control) -> void:
	var id := trigger.get_instance_id()
	_unwire(id)   # first: letting go can move the pointer, and this trigger must not light again on its way out
	if trigger == _next:
		_next = null
	if trigger == _over:
		_drop()
	if trigger.is_queued_for_deletion():
		_triggers.erase(id)
	else:
		_wire(id)
		_prune.call_deferred()


# Triggers freed since the last look. Their signals went with them.
func _prune() -> void:
	for id in _triggers.keys():
		if not is_instance_id_valid(id):
			_triggers.erase(id)


func _wire(id: int) -> void:
	for wire in _triggers[id]["wires"]:
		if not (wire[0] as Signal).is_connected(wire[1]):
			(wire[0] as Signal).connect(wire[1])


func _unwire(id: int) -> void:
	if is_instance_id_valid(id):
		for wire in _triggers[id]["wires"]:
			if (wire[0] as Signal).is_connected(wire[1]):
				(wire[0] as Signal).disconnect(wire[1])


# The callbacks run to their end before the pointer is heard again: a row half put out must not light half way through.
func _call(trigger: Control, steps: Array[String]) -> void:
	if not is_instance_valid(trigger):
		return
	var entry: Dictionary = _triggers.get(trigger.get_instance_id(), {})
	_calling += 1
	for step in steps:
		var fn: Callable = entry.get(step, Callable())
		if fn.is_valid():
			fn.call()
	_calling -= 1
	while _calling == 0 and not _late.is_empty():
		var move: Array = _late.pop_front()
		if not is_instance_valid(move[0]):
			continue
		if not move[1]:
			_on_exit(move[0])
		elif _hovered(move[0]):
			_on_enter(move[0])


# ---------------------------------------------------------------- where things are
# The last mouse event's point on the triggers' own canvas, where their rects and the card's are.
func _pointer() -> Vector2:
	return _over.get_canvas_transform().affine_inverse() * _at if _over.is_inside_tree() else _apex


func _hovered(trigger: Control) -> bool:
	if not trigger.is_inside_tree():
		return false
	var under := trigger.get_viewport().gui_get_hovered_control()
	return under != null and (under == trigger or trigger.is_ancestor_of(under))


# The card is open, on a trigger the keyboard can open, and that trigger has the focus.
func _keyboard_holds() -> bool:
	return _over != null and _open and _triggers[_over.get_instance_id()]["focus"] and _over.has_focus()


func _on(trigger: Control, at: Vector2) -> bool:
	return trigger.get_global_rect().grow(EDGE).has_point(at)


func _card() -> Rect2:
	return popup_rect.call() if popup_rect.is_valid() else Rect2()


static func _gap(at: Vector2, card: Rect2) -> float:
	return at.distance_to(at.clamp(card.position, card.end))
