extends RefCounted
## BDB-2. Plan in design pixels, then place the groups inside the ledger's safe band.

const DeckFleet := preload("res://ui/battle/deck_fleet.gd")
const DeckGuns := preload("res://ui/battle/deck_guns.gd")
const DeckOrders := preload("res://ui/battle/deck_orders.gd")
const GAP := 18.0
const ACTIONS := 486.0 + GAP + 234.0 + GAP + 206.0
const LEAST_W := ACTIONS + 2.0 * GAP   # the least room the ruler, the orders and the right rail fit in
const CARD_W := 704.0     # the pinned enemy card's seat
const STRIPS_W := 420.0   # the lost sections and the ship's flags, over the fleet strip


static func row_height(guns: int) -> float:
	return 48.0 if guns <= 3 else (44.0 if guns == 4 else 38.0)


static func ruler_height(guns: int) -> float:
	return 22.0 + guns * row_height(guns) + maxi(0, guns - 1) * 2.0


## most: the most guns any ship you picked in this battle has. The band is as tall as that ship's ruler from then on, so a pick moves
## neither the camera's edge nor what stands on the band.
static func seats(room: Vector2, ships: int, guns: int, armed_h := 0.0, most := 0) -> Dictionary:
	var bottom := room.y - 14.0
	var row := row_height(guns)
	var ruler_h := ruler_height(guns)
	var x := room.x - GAP - ACTIONS
	var ruler := Rect2(x, bottom - ruler_h, 486, ruler_h)
	var orders := Rect2(ruler.end.x + GAP, bottom - 174, 234, 174)
	var rail := Rect2(orders.end.x + GAP, bottom - 174, 206, 174)
	var top := minf(bottom - ruler_height(maxi(guns, most)), orders.position.y)
	var clear := top   # over the guns and orders, whether or not a gun is armed
	var prompt := Rect2()
	if armed_h > 0:
		prompt = Rect2(x, ruler.position.y - armed_h - 4, ruler.size.x, armed_h)
		top = minf(top, prompt.position.y)

	var available := x - 2.0 * GAP
	var stacked := available < DeckFleet.width(mini(ships, 4))
	if stacked:
		available = room.x - 2.0 * GAP
	var paged := DeckFleet.width(ships) > available
	var arrows := DeckFleet.ARROWS if paged else 0.0
	var count := maxi(1, floori((available - arrows - DeckFleet.width(0)) / DeckFleet.PITCH))
	var fleet := Rect2()
	var groups: Array[Rect2] = []
	if ships > 0:
		var foot := top - GAP if stacked else bottom
		fleet = Rect2(GAP, foot - 96, DeckFleet.width(mini(count, ships)) + arrows, 96)
		groups.append(fleet)
		top = minf(top, fleet.position.y)
	groups.append_array([ruler, orders, rail] if guns > 0 else [orders, rail])   # with no ship picked there is no ruler to keep clear
	if prompt.has_area():
		groups.append(prompt)
	return {"rail_r": fleet, "ship_r": fleet, "weapons_r": ruler, "orders_r": orders, "end_r": rail,
		"sheet_r": Rect2(0, top, room.x, room.y - top), "per_page": count, "stacked": stacked,
		"row_h": row, "dial_r": row * 0.5 - 2.5, "blockers": groups, "prompt": prompt, "clear": clear}


static func lay(ledger, vs: Vector2, left: float, right: float) -> void:
	var k: float = ledger.k
	# The corner plates use a smaller margin on narrow screens. The deck always uses 18.
	var safe: Vector2 = ledger.safe_band(vs, k)
	var room := Vector2(safe.y - safe.x, vs.y) / k
	var armed: Dictionary = ledger._armed()
	var guns: int = ledger.ship.get("weapons", []).size()
	if ledger.ship.get("side") == "player":
		ledger.most_guns = maxi(ledger.most_guns, guns)
	var plan := seats(room, ledger.rows.size(), guns, 0.0 if armed.is_empty() else ledger.ARMED_H, ledger.most_guns)
	if ledger.plan_compact and plan.stacked:   # the strip stands on the armed gun's line, which makes way for the open plan
		plan = seats(room, ledger.rows.size(), guns, 0.0, ledger.most_guns)
	var place := Transform2D(0.0, Vector2.ONE * k, 0.0, Vector2(safe.x, 0))
	ledger.sheet_r = place * plan.sheet_r
	var strips := _seat_card(ledger, room, plan, place)
	# The seats hold still from the click to the volley and through the enemy's turn. Only what stands in them comes and goes.
	var card: Rect2 = ledger._raised_card()
	var quiet: bool = ledger.playing and not ledger.enemy_turn()
	ledger.rail_r = Rect2() if quiet else place * plan.rail_r
	ledger.ship_r = ledger.rail_r
	if ledger.enemy_turn():
		DeckFleet.build(ledger, plan.per_page)
		if ledger.rail_r.has_area():
			ledger.blockers.append(ledger.rail_r)
		var w: float = ledger.px(ledger.H8_1_RIGHT_W)
		ledger._layout_enemy_right_stack(right - w, vs.y - ledger.px(14), w)
	elif not quiet:
		DeckFleet.build(ledger, plan.per_page)
		ledger.weapons_r = place * plan.weapons_r if guns > 0 else Rect2()
		ledger.orders_r = place * plan.orders_r
		ledger.end_r = place * plan.end_r
		if plan.prompt.has_area():
			ledger._armed_row(place * plan.prompt, armed)
		DeckGuns.build(ledger, plan.row_h, plan.dial_r)
		DeckOrders.build(ledger)
		for group: Rect2 in plan.blockers:
			ledger.blockers.append(place * group)
	var wide := minf(ledger.px(480), (right - left) * 0.52)
	var under: float = ledger.sheet_r.position.y
	if ledger.plan_compact and ledger.end_r.has_area():   # the open plan reaches the Log's line, so the line comes down onto the orders
		var line: float = ledger.px(31.0 + 2.0 * ledger.LOG_GAP)
		if not plan.stacked or ledger.orders_r.position.y - ledger.rail_r.end.y > line:
			under = ledger.orders_r.position.y
			wide = minf(wide, right - (place * plan.weapons_r).end.x - ledger.px(ledger.LOG_GAP))
	ledger._log(right, under - ledger.px(ledger.LOG_GAP), wide)
	ledger._place_comms_slot(safe, left - safe.x, ledger.turn_r.position.y, ledger.turn_r.size.x,
		card.position.y if card.has_area() else strips.position.y)
	if quiet or ledger.rows.is_empty():
		return
	ledger._ship_losses(strips.position.x, strips.end.y, strips.size.x, strips.size.x)
	if not ledger.enemy_turn():
		ledger._status_strip(strips.position.x, strips.end.y, strips.size.x)


# The pinned enemy card stands over the ruler from the deck's left margin. The lost sections and the flags stand between it and the
# fleet strip, and it moves up only when there is no room for them there. Returns their place. Its foot is what they stand on.
static func _seat_card(ledger, room: Vector2, plan: Dictionary, place: Transform2D) -> Rect2:
	var fleet: Rect2 = plan.rail_r
	var width := minf(STRIPS_W, room.x - 2.0 * GAP)
	var foot: float = fleet.position.y if fleet.has_area() else room.y - 14.0
	if GAP + width > plan.weapons_r.position.x:
		foot = minf(foot, plan.sheet_r.position.y)
	var strips := Rect2(GAP, foot - ledger._left_strip_reserve(width * ledger.k) / ledger.k, width, 0.0)
	strips.end.y = foot
	var card := minf(CARD_W, room.x - 2.0 * GAP)
	var over: float = plan.sheet_r.position.y if plan.stacked or GAP + card > plan.weapons_r.position.x else plan.clear
	var top: float = minf(over, strips.position.y) - ledger.DOCK_RAISED_GAP
	ledger.dock_raised = true
	ledger.dock_slot = place * Rect2(GAP, top - ledger.H8_1_SHIP_H, card, ledger.H8_1_SHIP_H)
	ledger._dock_top = ledger.turn_r.end.y + ledger.px(8)
	return place * strips
