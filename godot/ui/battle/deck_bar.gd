extends RefCounted
## BDB-2. Plan in design pixels, then place the groups inside the ledger's safe band.

const DeckFleet := preload("res://ui/battle/deck_fleet.gd")
const DeckGuns := preload("res://ui/battle/deck_guns.gd")
const DeckOrders := preload("res://ui/battle/deck_orders.gd")
const GAP := 18.0
const ACTIONS := 486.0 + GAP + 234.0 + GAP + 206.0


static func seats(room: Vector2, ships: int, guns: int, armed_h := 0.0) -> Dictionary:
	var bottom := room.y - 14.0
	var row := 48.0 if guns <= 3 else (44.0 if guns == 4 else 38.0)
	var ruler_h := 22.0 + guns * row + maxi(0, guns - 1) * 2.0
	var x := room.x - GAP - ACTIONS
	var ruler := Rect2(x, bottom - ruler_h, 486, ruler_h)
	var orders := Rect2(ruler.end.x + GAP, bottom - 174, 234, 174)
	var rail := Rect2(orders.end.x + GAP, bottom - 174, 206, 174)
	var top := minf(ruler.position.y, orders.position.y)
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
	groups.append_array([ruler, orders, rail])
	if prompt.has_area():
		groups.append(prompt)
	return {"rail_r": fleet, "ship_r": fleet, "weapons_r": ruler, "orders_r": orders, "end_r": rail,
		"sheet_r": Rect2(0, top, room.x, room.y - top), "per_page": count, "stacked": stacked,
		"row_h": row, "dial_r": row * 0.5 - 2.5, "blockers": groups, "prompt": prompt}


static func lay(ledger, vs: Vector2, left: float, right: float) -> void:
	var k: float = ledger.k
	# The corner plates use a smaller margin on narrow screens. The deck always uses 18.
	var safe: Vector2 = ledger.safe_band(vs, k)
	var room := Vector2(safe.y - safe.x, vs.y) / k
	var armed: Dictionary = ledger._armed()
	var plan := seats(room, ledger.rows.size(), ledger.ship.get("weapons", []).size(),
		0.0 if armed.is_empty() else ledger.ARMED_H)
	var place := Transform2D(0.0, Vector2.ONE * k, 0.0, Vector2(safe.x, 0))
	ledger.sheet_r = place * plan.sheet_r
	# Seat the banner while the left column is clear, before the rail moves to the foot.
	ledger._place_comms_slot(safe, left - safe.x, ledger.turn_r.position.y, ledger.turn_r.size.x, ledger.sheet_r.position.y)
	if ledger.playing and not ledger.enemy_turn():
		ledger.ship_r = Rect2()
		ledger._log(right, ledger.sheet_r.position.y - ledger.px(ledger.LOG_GAP), minf(ledger.px(480), (right - left) * 0.52))
		return
	ledger.rail_r = place * plan.rail_r
	ledger.ship_r = ledger.rail_r
	DeckFleet.build(ledger, plan.per_page)
	if ledger.enemy_turn():
		if ledger.rail_r.has_area():
			ledger.blockers.append(ledger.rail_r)
		var w: float = ledger.px(ledger.H8_1_RIGHT_W)
		ledger._layout_enemy_right_stack(right - w, vs.y - ledger.px(14), w)
		var top: float = ledger.orders_r.position.y
		if ledger.rail_r.has_area():
			top = minf(top, ledger.rail_r.position.y)
		ledger.sheet_r = Rect2(safe.x, top, safe.y - safe.x, vs.y - top)
		return
	ledger.weapons_r = place * plan.weapons_r
	ledger.orders_r = place * plan.orders_r
	ledger.end_r = place * plan.end_r
	# Keep the current card's seat clear of the ruler and the fleet above it until D5 replaces the dock.
	var slot: Rect2 = ledger.dock_slot
	slot.position.y = minf(slot.position.y, ledger.sheet_r.position.y - ledger.px(ledger.DOCK_RAISED_GAP) - slot.size.y)
	ledger.dock_slot = slot
	if plan.prompt.has_area():
		ledger._armed_row(place * plan.prompt, armed)
	DeckGuns.build(ledger, plan.row_h, plan.dial_r)
	DeckOrders.build(ledger)
	for group: Rect2 in plan.blockers:
		ledger.blockers.append(place * group)
