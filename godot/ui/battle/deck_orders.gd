extends RefCounted
## D4. The orders and the right rail. The ledger says which orders there are and what each one does. This file only seats them.

const DeckParts := preload("res://ui/battle/deck_parts.gd")
const WIDTH := 234.0
const RAIL := 206.0
const FOOT := 174.0
const FLAT := 0.8660254     # half the width of a hex over its radius
const FIRE := 38.0
const ORDER := 29.0
const SMALL := 18.0
const COIN := 26.0
const DISC := 53.0
const SMALL_Y := 36.0
const BIG_Y := 78.0
const HEX_FOOT := BIG_Y + 2.0 * FIRE   # the big row's hexes stand on one line, with their words under it
const LINE_Y := 28.0
const ROW := ["brace", "ability", "ram"]                # each keeps its place, so an order that comes or goes moves nothing
const SIDE := ["strike", "screen", "hunt", "role"]      # packed against the right edge
const SIDE_ICONS := {"strike": "wings", "screen": "wall", "hunt": "mark"}   # no words here, so no two may share a picture
const VERB_ICONS := {"Fire": "reticle", "Move": "move", "Turn": "turn", "Ram": "ram", "Cancel": "cancel"}
# A place holds about 58 px. The hover keeps the full name.
const SHORT := {"Evasive burn": "Evade", "Shield surge": "Surge", "Spinal cannon": "Cannon", "Ion pulse": "Pulse", "Overburn": "Burn",
	"Thermal rush": "Rush", "Rapid regrowth": "Regrow", "Phase jump": "Jump", "Fold skip": "Skip", "Spare frame link": "Repair"}


## Each order's seat in design px, from the corner of its own group: the rail for command, next and end, the orders for the rest.
## The big hex, the count line and the disc are always there.
static func places(orders: Array) -> Dictionary:
	var big := 2.0 * FLAT * FIRE
	var out := {
		"confirm": Rect2(0, BIG_Y, big, FOOT - BIG_Y),
		"next": Rect2(RAIL - 106.0, LINE_Y, 106, 32),
		"end": Rect2(RAIL - 2.0 * DISC, FOOT - 2.0 * DISC, 2.0 * DISC, 2.0 * DISC),
	}
	var small := Vector2(2.0 * FLAT * SMALL, 2.0 * SMALL)
	var seats := {
		"undo": Rect2(0, 0, 78, 30),
		"cancel": Rect2(84, 0, 113, 30),
		"rotl": Rect2(Vector2(0, SMALL_Y), small),
		"rotr": Rect2(Vector2(70, SMALL_Y), small),
		"command": Rect2(0, HEX_FOOT - 2.0 * ORDER, RAIL - 2.0 * DISC - 14.0, FOOT - HEX_FOOT + 2.0 * ORDER),
	}
	var wide := 2.0 * FLAT * ORDER
	var pitch := (WIDTH - big) / ROW.size()
	for i in ROW.size():
		seats[ROW[i]] = Rect2(WIDTH - wide - pitch * (ROW.size() - 1 - i), HEX_FOOT - 2.0 * ORDER, wide, FOOT - HEX_FOOT + 2.0 * ORDER)
	var side := SIDE.filter(func(slot: String) -> bool: return orders.any(func(o: Dictionary) -> bool: return o.slot == slot))
	for i in side.size():
		seats[side[i]] = Rect2(Vector2(WIDTH - small.x - (small.x + 1.8) * (side.size() - 1 - i), SMALL_Y), small)
	for o: Dictionary in orders:
		if seats.has(o.slot):
			out[o.slot] = seats[o.slot]
	return out


## The one short verb on the big hex. A plan with a shot in it always says Fire, because a shot cannot be taken back (9.17a).
static func verb(label: String) -> String:
	return "Fire" if label.to_lower().contains("fire") else label.get_slice(" ", 0)


static func build(ledger) -> void:
	var primary: Dictionary = ledger._action()
	var orders: Array = ledger._collect_orders(primary) if ledger.mine_turn() and ledger.ask.is_empty() else []
	var seats := places(orders)
	var by_slot := {}
	for o: Dictionary in orders:
		by_slot[o.slot] = o
		var seat := _seat(ledger, ledger.orders_r, seats[o.slot])
		if o.slot in ["undo", "cancel"]:
			_chip(ledger, seat, o)
		elif o.slot in ROW:
			_place(ledger, seat, o)
		elif o.slot not in ["command", "end", "next"]:
			_small(ledger, seat, o)
	if by_slot.has_all(["rotl", "rotr"]):
		var from: float = _seat(ledger, ledger.orders_r, seats.rotl).end.x
		var to: Rect2 = _seat(ledger, ledger.orders_r, seats.rotr)
		_word(ledger, (from + to.position.x) * 0.5, ledger._centred_y(to.get_center().y, ledger.f_med, 17, ledger.CAP_MED), "Turn",
			by_slot.rotl.on or by_slot.rotr.on)
	_big(ledger, _seat(ledger, ledger.orders_r, seats.confirm), primary)
	_rail(ledger, seats, primary, by_slot)


static func _seat(ledger, group: Rect2, r: Rect2) -> Rect2:
	return Rect2(group.position + r.position * ledger.k, r.size * ledger.k)


# The big hex plays the plan, or cancels a targeting mode. It never ends a ship: with nothing planned it waits here, grey.
static func _big(ledger, seat: Rect2, primary: Dictionary) -> void:
	var live: bool = primary.get("act", "") in ["confirm", "cancel"]
	var word := verb(str(primary.label)) if live else "Fire"
	var hint := str(ledger.card.get("hint", "")) if ledger.ask.is_empty() else ""
	var tip := str(primary.tip) if live else ("Nothing planned\n" + hint if hint != "" else "")
	var hi: int = ledger._hit(seat, primary.act if live else "", null, tip, live)
	_button(ledger, &"hex", Vector2(seat.get_center().x, ledger.orders_r.position.y + (HEX_FOOT - FIRE) * ledger.k), FIRE,
		VERB_ICONS.get(word, "reticle"), &"act" if live else &"off", hi)
	_under(ledger, seat, word, live)


static func _place(ledger, seat: Rect2, o: Dictionary) -> void:
	var tip := str(o.tip)
	var word := str(SHORT.get(o.label, o.label))
	if int(o.cooldown) > 0:
		word = "%d rd" % o.cooldown
		tip += "\nCooldown: %d round%s remaining." % [o.cooldown, "" if int(o.cooldown) == 1 else "s"]
	var hi: int = ledger._hit(seat, o.act if o.on else "", o.get("arg"), tip)
	_button(ledger, &"hex", seat.position + Vector2(seat.size.x * 0.5, ORDER * ledger.k), ORDER, o.glyph, _look(o), hi)
	_under(ledger, seat, word, o.on or o.active)


static func _small(ledger, seat: Rect2, o: Dictionary) -> void:
	var hi: int = ledger._hit(seat, o.act if o.on else "", o.get("arg"), o.tip)
	var c := seat.get_center()
	_button(ledger, &"hex", c, SMALL, SIDE_ICONS.get(o.slot, o.glyph), _look(o), hi)
	# The wings still aboard, over the lit stance's lower right corner like the count on a stack.
	var spare := str(o.get("spare", ""))
	if spare != "":
		ledger._right(roundf(c.x + 15.0 * ledger.k), roundf(c.y - 1.0 * ledger.k), spare, ledger.f_num, 17, ledger.TEXT, "deck_spare")
		ledger.items[-1].edge = true


static func _chip(ledger, seat: Rect2, o: Dictionary) -> void:
	var label: String = ledger.title_case(str(o.label))
	seat.size.x = maxf(seat.size.x, ledger._width(label, ledger.f_med, 17) + 39.0 * ledger.k)   # "Cancel Ram" is longer than "Clear Plan"
	var hi: int = ledger._hit(seat, o.act, null, o.tip)
	ledger._panel(seat, "btn", false, hi)
	var cy: float = seat.get_center().y - ledger.SHADOW * 0.5 * ledger.k
	ledger._glyph(o.glyph, Vector2(roundf(seat.position.x + 5.0 * ledger.k), roundf(cy - ledger.px(20) * 0.5)), 20)
	ledger._text(roundf(seat.position.x + 30.0 * ledger.k), ledger._centred_y(cy, ledger.f_med, 17, ledger.CAP_MED), label,
		ledger.f_med, 17, ledger.TEXT, "deck_chip")


static func _rail(ledger, seats: Dictionary, primary: Dictionary, by_slot: Dictionary) -> void:
	var k: float = ledger.k
	var rail: Rect2 = ledger.end_r
	var line := _seat(ledger, rail, seats.next)
	ledger._text(rail.position.x, line.position.y, "ROUND %d" % int(ledger.top.get("round", 1)), ledger.f_name, 26, ledger.TEXT, "deck_round", true)
	var count: Array = ledger._to_act() if ledger.mine_turn() else ["", ""]
	if count[0] != "":
		# With no ship up, the next ship is the next action, so the line itself turns ember.
		var act: String = "next" if by_slot.has("next") or primary.get("act") == "next" else ""
		ledger._hit(line, act, null, count[1])
		var y: float = line.position.y + ledger.f_name.get_ascent(ledger._fpx(26)) - ledger.f_med.get_ascent(ledger._fpx(17))
		ledger._right(rail.end.x, roundf(y), count[0], ledger.f_med, 17,
			ledger.EMBER if primary.get("act") == "next" else (ledger.TEXT if act != "" else ledger.TEXT2), "deck_count")
		ledger.items[-1].edge = true
	if by_slot.has("command"):
		var o: Dictionary = by_slot.command
		var seat := _seat(ledger, rail, seats.command)
		_button(ledger, &"coin", seat.position + Vector2(seat.size.x * 0.5, ORDER * k), COIN, o.glyph, _look(o),
			ledger._hit(seat, "command" if o.on else "", null, o.tip))
		_under(ledger, seat, "Command", o.on)
	# The disc never leaves. It is ember only when ending the ship is all that is left to do.
	var hot: bool = primary.get("act") == "end"
	var end: Dictionary = primary if hot else by_slot.get("end", {})
	var words := str(end.get("label", ledger._without_key(str(ledger.top.get("end_text", "End ship")))))
	var seat := _seat(ledger, rail, seats.end)
	_button(ledger, &"disc", seat.get_center(), DISC, "check", &"act" if hot else (&"off" if end.is_empty() else &"rest"),
		ledger._hit(seat, end.get("act", ""), null, str(end.get("tip", "")), hot), words)


static func _look(o: Dictionary) -> StringName:
	return &"on" if o.active else (&"rest" if o.on else &"off")


static func _under(ledger, seat: Rect2, word: String, on: bool) -> void:
	_word(ledger, seat.get_center().x, roundf(seat.end.y - ledger._text_h(ledger.f_med, 17)), word, on)


# These words stand on the board itself, so each has a dark edge.
static func _word(ledger, cx: float, y: float, word: String, on: bool) -> void:
	ledger._text(roundf(cx - ledger._width(word, ledger.f_med, 17) * 0.5), y, word, ledger.f_med, 17,
		ledger.TEXT if on else ledger.TEXT2, "deck_word", true)


static func _button(ledger, shape: StringName, c: Vector2, r: float, icon: String, look: StringName, hit: int, words := "") -> void:
	ledger.marks.append({"k": "order", "shape": shape, "c": c, "at": r * ledger.k, "icon": icon, "look": look, "hit": hit, "words": words})


## Draws one button, lighter while the pointer is on it and lighter still while it is held.
static func paint(ledger, m: Dictionary) -> void:
	var marks := DeckParts.button_marks(m.shape, m.c, m.at, m.icon, m.look, ledger.k, m.words, ledger.f_name)
	DeckParts._paint(ledger, marks)
	if m.hit < 0 or m.hit != ledger._hover or ledger.hits[m.hit].act == "":
		return
	var held: bool = ledger._pressed.get("act") == ledger.hits[m.hit].act and ledger._pressed.get("arg") == ledger.hits[m.hit].arg
	ledger.draw_colored_polygon(marks[0].points, Color(ledger.TEXT, 0.20 if held else 0.10))
