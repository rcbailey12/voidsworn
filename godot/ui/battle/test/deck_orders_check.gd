extends "res://scenes/battle/test/deck_feed_check.gd"
## D4 (issue 4823). The orders group and the right rail of the battle deck.
##   PLACES   the pure seat table: every slot of ORDER_GROUPS, in every mix a ship can have, against the locked sizes
##   MATRIX   every window and scale, 1, 4 and 10 ships, 1, 3 and 6 guns, every plan on five kinds of ship
##   STATES   the words, pictures and looks of each plan, the Command, the stances, a cooldown, Classic
##   INPUT    what each button sends, and that a grey one sends nothing
##   SPENT    a real battle: end the first of three ships, click its spent tile, and the disc leads on to a ready ship
##   WALK     real battles played by seeded clicks on the deck: exactly one ember button at every step of your turn
##   KEYS     two real battles from one seed, one played with clicks on the deck and one with the keys, stay the same battle
##   CLASSIC  the real Classic feed names the disc and ends the turn
##   OFF      with the switch off nothing here is drawn, and switching back leaves the old deck as it was
##   LOG      no engine or script errors
## Expected sizes and words are written out here, never read from deck_orders.gd.

const Ledger := preload("res://ui/battle/ledger.gd")
const Orders := preload("res://ui/battle/deck_orders.gd")
const Parts := preload("res://ui/battle/deck_parts.gd")
const Fleet := preload("res://ui/battle/test/deck_fleet_check.gd")
const Scale := preload("res://ui/ui_scale.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const Brand := preload("res://ui/battle/brand.gd")
const Keys := Ledger.KeyBindings
const Derive := preload("res://rules/derive.gd")
const Model := preload("res://ui/battle/hud_model.gd")
const GROUP := Rect2(0, 0, 234, 174)
const RAIL := Rect2(0, 0, 206, 174)
const IN_RAIL := ["command", "end", "next"]
const HINT := "Click a blue hex to plan a move, or an enemy on a red hex to target it."
# plan: the confirm button's words. Then the act, word and picture of the big hex, the disc's look and the chips.
const PLANS := {
	"none": ["", "", "Fire", "reticle", &"act", []],
	"moved": ["", "", "Fire", "reticle", &"act", ["Undo"]],
	"move": ["Move here", "confirm", "Move", "move", &"rest", ["Undo", "Clear Plan"]],
	"turn": ["Turn here", "confirm", "Turn", "turn", &"rest", ["Undo", "Clear Plan"]],
	"one gun": ["Fire Ram's Head turret battery", "confirm", "Fire", "reticle", &"rest", ["Undo", "Clear Plan"]],
	"guns": ["Fire 3 guns", "confirm", "Fire", "reticle", &"rest", ["Undo", "Clear Plan"]],
	"move and fire": ["Move and fire", "confirm", "Fire", "reticle", &"rest", ["Undo", "Clear Plan"]],
	"turn and fire": ["Turn and fire", "confirm", "Fire", "reticle", &"rest", ["Undo", "Clear Plan"]],
	"burn": ["Burn and fire", "confirm", "Fire", "reticle", &"rest", ["Undo", "Clear Plan"]],
	"ram": ["Ram", "confirm", "Ram", "ram", &"rest", ["Undo", "Cancel Ram"]],
	"wing": ["Cancel wing", "cancel", "Cancel", "cancel", &"rest", []],
	"shell": ["Cancel shell", "cancel", "Cancel", "cancel", &"rest", []],
	"pick": ["", "", "Fire", "reticle", &"act", []],
	"spent": ["", "", "Fire", "reticle", &"act", []],   # a ship that is done, clicked for a look while others are ready
}
const TO_NEXT := ["pick", "spent"]   # nothing to plan and nothing to end: the disc leads to the next ship
# The slots each kind of ship brings, apart from the Command and the plan's own.
const SHIPS := {
	"line": ["brace", "ability", "rotl", "rotr"],
	"ram ship": ["brace", "ability", "ram", "rotl", "rotr"],
	"carrier": ["brace", "ram", "strike", "screen", "hunt", "rotl", "rotr"],
	"brood": ["brace", "ability", "ram", "strike", "screen", "hunt", "role", "rotl", "rotr"],
	"hatched": ["brace", "ability", "role", "rotl", "rotr"],
}
const COMMANDS := {
	"none": {},
	"ready": {"label": "Launch the strike group", "id": "x", "ready": true, "available": true, "active": false, "tip": "Every carrier launches.", "reserve": false},
	"armed": {"label": "Fire for effect", "id": "Fire for effect", "ready": true, "available": true, "active": true, "tip": "Every ship fires.", "reserve": false},
	"used": {"label": "Fire for effect", "id": "Fire for effect", "ready": false, "available": true, "active": false, "tip": "Already given.", "reserve": false},
	"reserve": {"label": "Iron wall", "id": "Iron wall", "ready": true, "available": true, "active": false, "tip": "All shields refill.", "reserve": true},
}

var led := Ledger.new()
var count := 0
var where := ""
var told := {}
var sent := []
var rules := API.new()
var six := []


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	root.add_child(led)
	led.set_anchors_preset(Control.PRESET_TOP_LEFT)
	led.act.connect(func(name: String, arg: Variant) -> void: sent.append([name, arg]))
	expect(led.range_deck, "the range deck is the one the game uses")
	led.log_enabled = false
	expect(rules.load_rules(API.TABLES_PATH, tables) == "", "rules load")
	six = [_gun(0, "torp", "F", 6, "81%", {"in_volley": true, "hit": 81}), _gun(1, "battery", "S", 5, "excluded", {"excluded": true, "hit": 72}),
		_gun(2, "battery", "P", 5, "out of arc"), _gun(3, "ion", "F", 3, "out of range"), _gun(4, "lance", "F", 9, "reloading 2"), _gun(5, "flak", "T", 2, "wings only")]
	led.info = {"foe_name": "Meridian Directorate", "foe_ships": 5}
	_places()
	await _matrix()
	_states()
	_input()
	_off()
	led.free()
	Scale.set_player(1.0)
	root.size = Vector2i(1920, 1080)
	await _spent()
	await _walk()
	await _keys()
	await _classic_turn()
	_check(sink.errors.is_empty(), "%s" % [sink.errors.slice(0, 3)])
	_item("LOG", "no engine or script errors")
	if sections != 10:
		failures += 1
		print("FAIL incomplete check, ran ", sections, " sections")
	print("deck_orders_check: %s (%d checks, %d failures)" % ["PASS" if failures == 0 else "FAIL", count, failures])
	quit(1 if failures else 0)


func expect(ok: bool, what: String) -> void:
	count += 1
	if not ok:
		if not told.has(what.left(24)) and told.size() < 24:
			print("First mismatch: ", where, ": ", what)
			told[what.left(24)] = true
		_check(false, where + ": " + what)


# ---------------------------------------------------------------- the feed, in battle.gd's own words

func _button(act: String, text: String, tip := "", primary := false) -> Dictionary:
	return {"act": act, "text": text, "on": true, "tip": tip, "primary": primary}


func _card(plan: String) -> Dictionary:
	var next := _button("next", "Next ship (Tab)", "Switch to another ready ship.")
	if plan in TO_NEXT:
		return {"name": "Pick a ship", "hint": "Click one of your ships (green ring) or press Tab.", "buttons": [_button("next", "Next ship (Tab)")]}
	var words: String = PLANS[plan][0]
	var out := {"hint": HINT, "planned": words != "" and plan not in ["ram", "wing", "shell"], "consequence": "",
		"buttons": [next, _button("end", "End ship (G)", "This ship is done for the round.", words == "")]}
	if PLANS[plan][1] == "confirm":
		out.buttons.append(_button("confirm", words + " (Enter)", "", true))
		out.buttons.append(_button("cancel", "Cancel ram (Esc)" if plan == "ram" else "Clear plan (Esc)", "Stand down."))
		if PLANS[plan][2] == "Fire":
			out.consequence = "Firing ends this ship's movement and can't be undone."
	elif words != "":
		out.buttons.append(_button("cancel", words + " (Esc)", "Pick a target.", true))
	if "Undo" in PLANS[plan][5]:
		out.buttons.append(_button("undo", "Step back (Backspace)", "Take back the last step of the plan."))
	return out


# A gun row as the battle hands it over, so the ruler stands beside the orders in every layout.
func _gun(i: int, id: String, arc: String, reach: int, why: String, extra := {}) -> Dictionary:
	var w := Derive.mk_weapon(id, arc, {}, rules.R.WPN)
	w.r = reach
	w.opt = mini(3, reach)
	var spec := Model.gun_spec(rules.R, {"fx": {}}, w)
	return {"spec": spec, "i": i, "name": spec.name, "arc": arc, "range": reach, "kind": spec.kind, "hit": -1, "why": why, "distance": 4, "bearing": 45.0,
		"ready": false, "in_volley": false, "excluded": false}.merged(extra, true)


func _ship(kind: String, guns: int, ability := "evasive", ability_name := "Evasive burn") -> Dictionary:
	var orders := []
	for slot: String in SHIPS[kind]:
		match slot:
			"brace": orders.append({"act": "brace", "text": "Brace (%s)" % Keys.key_label(&"vs_brace"), "on": true, "active": false, "tip": "Take less damage."})
			"ability": orders.append({"act": "ability", "ability": ability, "text": ability_name, "on": true, "active": false, "cooldown": 0, "tip": "What it does."})
			"ram": orders.append({"act": "ram", "text": "Ram (%s)" % Keys.key_label(&"vs_ram"), "on": true, "active": false, "tip": "Charge."})
			"strike", "screen", "hunt": orders.append({"act": "stance", "arg": slot, "text": "Wings: " + slot, "spares": 3, "active": slot == "screen",
				"on": slot != "screen", "tip": "How the wings fly."})
			"role": orders.append({"act": "role", "text": "Role: Mend", "on": true, "tip": "Once per battle."})
			"rotl": orders.append({"act": "rotl", "text": "Turn left (%s)" % Keys.key_label(&"vs_turn_left"), "on": true})
			"rotr": orders.append({"act": "rotr", "text": "Turn right (%s)" % Keys.key_label(&"vs_turn_right"), "on": true})
	return {"id": "p0", "side": "player", "code": "V16_37", "weapons": six.slice(0, guns), "orders": orders}


func _lay(plan: String, kind := "line", command := "ready", guns := 3) -> void:
	led.top = {"turn": "Your turn (%d ready)" % led.rows.size(), "round": 10 if led.rows.size() > 9 else 3, "end_text": "End ship (G)", "end_on": true}
	led.card = _card(plan)
	led.ship = {} if plan == "pick" else _ship(kind, guns)
	if plan == "spent":
		for o: Dictionary in led.ship.orders:
			o.on = false
	led.rows[0].status = {"pick": "Ready", "spent": "Done"}.get(plan, "Up")
	led.cmd = COMMANDS[command]
	led.layout()


func _roster(n: int) -> void:
	led.rows = []
	for i in n:
		led.rows.append({"id": "p%d" % i, "name": "Vigil %d" % i, "cls": "Cruiser", "code": "V16_37", "sel": i == 0,
			"status": "Up" if i == 0 else "Ready", "hp": 99, "maxHp": 100, "danger": int(i == 1)})


# ---------------------------------------------------------------- reading the layout back

func _buttons(deck := led) -> Array:
	return deck.marks.filter(func(m: Dictionary) -> bool: return m.k == "order")


# The one button of its kind. A missing button is a named failure, and a blank one stands in so that every later row still runs.
func _one(found: Array, what: String) -> Dictionary:
	expect(found.size() == 1, "one %s, found %d" % [what, found.size()])
	return found[0] if found.size() else {"k": "order", "shape": &"none", "c": Vector2.ZERO, "at": 0.0, "icon": "", "look": &"", "hit": -1, "words": ""}


func _big(deck := led) -> Dictionary:
	return _one(_buttons(deck).filter(func(m: Dictionary) -> bool: return m.shape == &"hex" and is_equal_approx(m.at, 38.0 * deck.k)), "big hex")


func _disc(deck := led) -> Dictionary:
	return _one(_shape(&"disc", deck), "End Ship disc")


func _shape(shape: StringName, deck := led) -> Array:
	return _buttons(deck).filter(func(m: Dictionary) -> bool: return m.shape == shape)


func _hit_of(m: Dictionary, deck := led) -> Dictionary:
	return deck.hits[m.hit] if m.hit >= 0 else {"act": "", "arg": null, "tip": "", "r": Rect2()}


func _acts(name: String, arg: Variant = null, deck := led) -> Array:
	return deck.hits.filter(func(h: Dictionary) -> bool: return h.act == name and h.arg == arg and (deck.orders_r.has_point(h.r.get_center()) or deck.end_r.has_point(h.r.get_center())))


func _tip_of(name: String) -> String:
	var got := _acts(name)
	return got[0].tip if got.size() else ""


func _words(role: String, deck := led) -> Array:
	return deck.items.filter(func(it: Dictionary) -> bool: return it.role == role).map(func(it: Dictionary) -> String: return it.t)


# Everything the two groups put on the screen: each button with what it sends, and each word.
func _group() -> Array:
	return [_buttons().map(func(m: Dictionary) -> Array: return [m.shape, m.c, m.at, m.icon, m.look, m.words, _hit_of(m)]),
		led.items.filter(func(it: Dictionary) -> bool: return it.role.begins_with("deck_")).map(func(it: Dictionary) -> Array: return [it.role, it.t, it.x, it.y, it.col]),
		led.hits.filter(func(h: Dictionary) -> bool: return led.orders_r.has_point(h.r.get_center()) or led.end_r.has_point(h.r.get_center()))]


func _ember(deck := led) -> Array:
	return _buttons(deck).filter(func(m: Dictionary) -> bool: return Parts.button_marks(m.shape, m.c, m.at, m.icon, m.look, deck.k)[0].cols[0].is_equal_approx(Color("#ffa050")))


# The box a word's ink fills: capitals and figures, from the baseline up.
func _ink(it: Dictionary) -> Rect2:
	var tall := 0.72 * led._fpx(it.size)
	return Rect2(it.x, it.y + it.asc - tall, it.w, tall)


# ---------------------------------------------------------------- PLACES

func _places() -> void:
	where = "seats"
	var slots := []
	for group: Dictionary in Ledger.ORDER_GROUPS:
		for row: Array in group.rows:
			slots.append_array(row)
	expect(slots.size() == 14, "ORDER_GROUPS has 14 slots, the test knows them all")
	var size := {"confirm": Vector2(65.8, 96), "undo": Vector2(78, 30), "cancel": Vector2(113, 30), "rotl": Vector2(31.2, 36), "rotr": Vector2(31.2, 36),
		"strike": Vector2(31.2, 36), "screen": Vector2(31.2, 36), "hunt": Vector2(31.2, 36), "role": Vector2(31.2, 36),
		"brace": Vector2(50.2, 78), "ability": Vector2(50.2, 78), "ram": Vector2(50.2, 78), "command": Vector2(86, 78), "next": Vector2(106, 32), "end": Vector2(106, 106)}
	var top := {"undo": 0.0, "cancel": 0.0, "rotl": 36.0, "rotr": 36.0, "strike": 36.0, "screen": 36.0, "hunt": 36.0, "role": 36.0, "confirm": 78.0, "end": 68.0}
	var steady := {}   # a slot outside the stances and the role has one seat, whatever else is there
	for mix in 1 << slots.size():
		var orders := []
		for i in slots.size():
			if mix >> i & 1:
				orders.append({"slot": slots[i]})
		if orders.size() % 2:   # the order they come in is no part of the answer
			orders.reverse()
		var out := Orders.places(orders)
		var fault := ""
		for o: Dictionary in orders:
			if not out.has(o.slot):
				fault = "no seat for " + o.slot
		for slot: String in out:
			var r: Rect2 = out[slot]
			if absf(r.size.x - size[slot].x) > 0.05 or absf(r.size.y - size[slot].y) > 0.05 or (top.has(slot) and absf(r.position.y - top[slot]) > 0.05):
				fault = "%s is %s" % [slot, r]
			if not (RAIL if slot in IN_RAIL else GROUP).grow(0.01).encloses(r):
				fault = slot + " leaves its group"
			if slot not in ["strike", "screen", "hunt", "role"] and not steady.get_or_add(slot, r).is_equal_approx(r):
				fault = slot + " moved"
			for other: String in out:
				if other != slot and (other in IN_RAIL) == (slot in IN_RAIL) and r.grow(-0.01).intersects(out[other]):
					fault = slot + " covers " + other
		if out.size() != orders.size() + (["confirm", "next", "end"].filter(func(s: String) -> bool: return not orders.any(func(o: Dictionary) -> bool: return o.slot == s))).size():
			fault = "a seat nobody asked for"
		expect(fault == "", "%s: %s" % [orders.map(func(o: Dictionary) -> String: return o.slot), fault])
	# A carrier with stances, a role and Ram, then the same ship with no run-up.
	var brood: Array = SHIPS.brood.map(func(slot: String) -> Dictionary: return {"slot": slot})
	var before := brood.duplicate(true)
	var full := Orders.places(brood)
	expect(brood == before and full == Orders.places(brood), "the same orders give the same seats and stay as they were")
	expect(full.has("role") and full.role.end.x <= 234.01, "a carrier keeps its role")
	var line: Array = ["rotl", "rotr", "strike", "screen", "hunt", "role"].map(func(slot: String) -> Rect2: return full.get(slot, Rect2()))
	expect(range(5).all(func(i: int) -> bool: return line[i].end.x < line[i + 1].position.x), "turns, Strike, Screen, Hunt, Role from left to right")
	var calm := Orders.places(brood.filter(func(o: Dictionary) -> bool: return o.slot != "ram"))
	for slot: String in calm:
		expect(calm[slot] == full.get(slot), "Ram moves " + slot)
	expect(full.confirm.position.x == 0.0 and is_equal_approx(full.get("ram", Rect2()).end.x, 234.0), "the big row fills the group, with or without Ram")
	expect(is_equal_approx(full.end.position.x - 86.0, 14.0), "14 px between the Command and the disc")
	_item("PLACES", "all %d mixes of the 14 slots" % (1 << slots.size()))


# ---------------------------------------------------------------- MATRIX

func _matrix() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 4823
	var seen := {}
	for win: Array in Fleet.WINDOWS:
		Scale.set_player(win[2])
		root.size = Vector2i(win[0], win[1])
		led.size = Vector2(root.size)
		led.k = Scale.k_for(led.size)
		for ships in [1, 4, 10]:
			_roster(ships)
			for guns in [1, 3, 6]:
				var steady := {}
				for plan: String in PLANS:
					if plan == "spent" and ships == 1:
						continue   # no other ship is ready, so the turn is over
					# Every plan on every ship in the middle fleet, and on one drawn ship in the others.
					for kind: String in (SHIPS.keys() if ships == 4 and guns == 3 else [SHIPS.keys()[rng.randi() % SHIPS.size()]]):
						var command: String = COMMANDS.keys()[rng.randi() % COMMANDS.size()]
						where = "%s %d ships %d guns, %s on a %s, command %s" % [win, ships, guns, plan, kind, command]
						_lay(plan, kind, command, guns)
						_geometry(plan, steady)
						var drawn: int = 0 if plan == "pick" else guns
						expect(_words("gun_shots").size() == drawn and led.hits.filter(func(h: Dictionary) -> bool: return h.has("gun")).size() == drawn, "the ruler has its %d guns" % drawn)
						for pair: String in ["%s, %s" % [plan, command], "%s, %s" % [plan, kind], "%s, %d ships, %d guns" % [kind, ships, guns]]:
							seen[pair] = int(seen.get(pair, 0)) + 1
		led.queue_redraw()
		await process_frame
		await process_frame
	where = "coverage"
	expect(seen.size() == PLANS.size() * (COMMANDS.size() + SHIPS.size()) + SHIPS.size() * 9 and seen.values().min() >= 15, "every plan met every Command state and ship, and every ship every fleet: %s" % [seen])
	_item("MATRIX", "%d windows x 3 fleets x 3 gun counts x %d plans x %d ships" % [Fleet.WINDOWS.size(), PLANS.size(), SHIPS.size()])


func _geometry(plan: String, steady: Dictionary) -> void:
	var k := led.k
	var screen := Rect2(Vector2.ZERO, led.size)
	expect(led.orders_r.size.is_equal_approx(Vector2(234, 174) * k) and led.end_r.size.is_equal_approx(Vector2(206, 174) * k), "group sizes")
	for i in led.hits.size():
		var r: Rect2 = led.hits[i].r
		expect(screen.encloses(r) and r.has_area() and led._has_point(r.get_center()), "hit on screen")
		for j in i:
			expect(not r.grow(-0.01).intersects(led.hits[j].r), "hits apart: %s and %s" % [led.hits[i].tip.left(20), led.hits[j].tip.left(20)])
	var shapes := []
	for m: Dictionary in _buttons():
		var group: Rect2 = led.orders_r if m.shape == &"hex" else led.end_r
		var points := Parts.hexagon(m.c, m.at) if m.shape == &"hex" else Parts._loop(m.c, Vector2.ONE * m.at, 48)
		for p in points:
			expect(group.grow(0.01).has_point(p), "a button inside its group")
		for other: PackedVector2Array in shapes:
			expect(Geometry2D.intersect_polygons(points, other).is_empty(), "buttons apart")
		shapes.append(points)
		expect(Icons.has_glyph(m.icon), "a picture for " + m.icon)
		expect(m.hit < 0 or led.hits[m.hit].r.grow(0.01).encloses(Rect2(m.c - Vector2(m.at * (0.866 if m.shape == &"hex" else 1.0), m.at), Vector2(m.at * (1.732 if m.shape == &"hex" else 2.0), m.at * 2.0))), "the whole button takes the click")
	# The big hex and the disc are always there, and nothing on the deck moves when the plan or the ship changes.
	for pair: Array in [["big", _big().c], ["disc", _disc().c]] + _shape(&"coin").map(func(m: Dictionary) -> Array: return ["coin", m.c]):
		expect(steady.get_or_add(pair[0], pair[1]).is_equal_approx(pair[1]), "%s holds its place" % pair[0])
	var words := led.items.filter(func(it: Dictionary) -> bool: return it.role.begins_with("deck_"))
	expect(words.size() >= 3, "the group has its words")
	for i in words.size():
		var it: Dictionary = words[i]
		var ink := _ink(it)
		expect((led.orders_r if it.role in ["deck_word", "deck_chip", "deck_spare"] and led.orders_r.has_point(ink.get_center()) else led.end_r).grow(1).encloses(ink), "%s inside its group" % it.t)
		expect(it.size >= 17 and not it.t.contains("...") and not it.t.contains(char(8230)), "uncut " + it.t)
		if it.role == "deck_chip":
			var box: Rect2 = led.hits[led.hit_at(ink.get_center())].r
			expect(box.grow_side(SIDE_RIGHT, -5 * k).encloses(ink), "%s fits its chip" % it.t)
			expect(Kit.contrast(it.col, Color("#3a444f")) >= 4.5, "chip contrast")
		else:
			expect(it.edge and Kit.contrast(it.col, Brand.KEEL_TEXT_EDGE) >= 4.5, "%s has its dark edge" % it.t)
		for j in i:
			expect(not ink.intersects(_ink(words[j])), "%s clear of %s" % [it.t, words[j].t])
		var under := 0
		for shape: PackedVector2Array in shapes:
			under += int(not Geometry2D.intersect_polygons(PackedVector2Array([ink.position, Vector2(ink.end.x, ink.position.y), ink.end, Vector2(ink.position.x, ink.end.y)]), shape).is_empty())
		expect(under == int(it.role == "deck_spare"), "%s off the buttons" % it.t)
	var disc: Dictionary = _disc()
	var drawn := Parts.button_marks(&"disc", disc.c, disc.at, disc.icon, disc.look, k, disc.words, led.f_name).filter(func(p: Dictionary) -> bool: return p.kind == "words")
	expect(drawn.size() == 1 and drawn[0].words == ("NEXT SHIP" if plan in TO_NEXT else "END SHIP") and drawn[0].size >= 17 * k and drawn[0].wide < 1.8 * disc.at, "the disc names itself")
	# One ember button, always: the plan's on the big hex, or the disc's when only ending this ship or going to the next is left.
	var hot := _ember()
	expect(hot.size() == 1, "one ember button, found %d" % hot.size())
	if hot.size() == 1:
		expect(hot[0].shape == (&"disc" if PLANS[plan][1] == "" else &"hex") and (hot[0].shape == &"disc" or is_equal_approx(hot[0].at, 38 * k)), "ember marks the next action")
	expect(not led.items.any(func(it: Dictionary) -> bool: return it.role.begins_with("deck_") and it.col == Ledger.EMBER), "no word is ember beside the ember button")
	expect(not led.marks.any(func(m: Dictionary) -> bool: return m.k == "panel" and m.style in ["ember", "primary"] and (led.orders_r.has_point(m.r.get_center()) or led.end_r.has_point(m.r.get_center()))), "no other ember panel")
	var act: String = _hit_of(_big()).act
	expect(act == PLANS[plan][1] and act not in ["end", "next"], "the big hex sends '%s'" % act)


# ---------------------------------------------------------------- STATES

func _at_1080() -> void:
	root.size = Vector2i(1920, 1080)
	led.size = Vector2(1920, 1080)
	led.k = 1.0
	_roster(4)


func _states() -> void:
	_at_1080()
	for plan: String in PLANS:
		where = "plan " + plan
		_lay(plan)
		var want: Array = PLANS[plan]
		var big := _big()
		var tip: String = _hit_of(big).tip
		expect(big.icon == want[3] and big.look == (&"act" if want[1] != "" else &"off") and want[2] in _words("deck_word"), "big hex %s %s" % [big.icon, big.look])
		if want[1] == "":
			expect(tip == "Nothing planned\n" + led.card.hint, "the grey hex says what is missing: " + tip)
		else:
			expect(tip.begins_with(want[0] + " (") and tip.contains("\n"), "the whole words head the hover: " + tip)
			expect(tip.ends_with("can't be undone.") == (want[2] == "Fire"), "a shot says what it costs, last")
		var disc: Dictionary = _disc()
		var on := plan in TO_NEXT
		expect(disc.look == want[4] and _hit_of(disc).act == ("next" if on else "end") and disc.words == ("Next ship" if on else "End ship") and disc.icon == ("next" if on else "check"),
			"disc %s %s, sends '%s'" % [disc.words, disc.look, _hit_of(disc).act])
		expect(_hit_of(disc).tip.begins_with("Next ship (Tab)" if on else "End ship ("), "the disc names its key: " + _hit_of(disc).tip)
		expect(_words("deck_chip") == want[5], "chips %s" % [_words("deck_chip")])
		expect(_acts("undo").size() == int("Undo" in want[5]) and _acts("cancel").size() == int(want[5].size() == 2) + int(want[1] == "cancel"), "each chip sends its order")
		var left := 3 if plan == "spent" else 4
		expect(_acts("next").size() == 1 + int(on) and _words("deck_count") == ["%d / 4 to act" % left] and _words("deck_round") == ["ROUND 3"], "round and count")
		expect(_tip_of("next") == "%d of 4 ships to act.\nStill to act: %sVigil 1, Vigil 2, Vigil 3. Tab jumps to the next.\nThe enemy can reach these first: Vigil 1." % [left, "Vigil 0, " if left == 4 else ""], "today's tip: " + _tip_of("next"))
		# The old deck's small form is a saved choice, and a tight Battle Plan borrows it. Neither may touch this deck.
		var full := _group()
		led.deck_collapsed = true
		led.layout()
		expect(_group() == full, "the small deck setting changes nothing here: %s" % [_words("deck_chip")])
		led.deck_collapsed = false
		led.plan_bottom = 5000.0
		led.layout()
		expect(led.plan_compact and _group() == full, "an open Battle Plan changes nothing here: %s" % [_words("deck_chip")])
		led.plan_bottom = 0.0
	where = "battle over"
	_lay("none")
	led.top.merge({"turn": "Battle over", "end_on": false}, true)
	led.layout()
	expect(_words("deck_round") == ["ROUND 3"] and _words("deck_count").is_empty() and _acts("next").is_empty() and _ember().is_empty() and _disc().look == &"off",
		"the last screen asks nobody to act: %s" % [_words("deck_count")])
	where = "brood carrier"
	_lay("none", "brood")
	for slot: String in ["strike", "screen", "hunt"]:
		var lit := slot == "screen"
		expect(_acts("stance", slot).size() == int(not lit), slot + " sends its stance")
	var small := _buttons().filter(func(m: Dictionary) -> bool: return is_equal_approx(m.at, 18.0))
	expect(small.map(func(m: Dictionary) -> String: return m.icon) == ["wings", "wall", "mark", "role", "turn_left", "turn_right"], "each small hex has a picture of its own: %s" % [small.map(func(m: Dictionary) -> String: return m.icon)])
	expect(small.map(func(m: Dictionary) -> StringName: return m.look) == [&"rest", &"on", &"rest", &"rest", &"rest", &"rest"], "the stance in force is lit")
	var spare: Array = led.items.filter(func(it: Dictionary) -> bool: return it.role == "deck_spare")
	expect(spare.size() == 1 and spare[0].t == "3" and _hit_of(small[1]).r.encloses(_ink(spare[0])), "spare wings on the lit stance")
	expect(_acts("role").size() == 1 and _acts("ram").size() == 1 and "Turn" in _words("deck_word"), "role, Ram and the word between the turns")
	where = "abilities"
	var table: Dictionary = rules.R.TB.ABILITIES
	expect(table.size() >= 13, "the rules' own ability names")
	for id: String in table:
		if id == "launch":
			continue   # battle.gd never offers it: the wings launch by themselves
		_lay("none", "ram ship")
		led.ship = _ship("ram ship", 3, id, table[id].n)
		for k: float in [0.72, 0.9, 1.0, 1.15, 1.3, 1.733]:
			led.k = k
			led.layout()
			var line := led.items.filter(func(it: Dictionary) -> bool: return it.role == "deck_word" and it.y > led.orders_r.position.y + 100 * k and led.orders_r.has_point(led.item_rect(it).get_center()))
			line.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.x < b.x)
			expect(line.size() == 4 and line[1].t == "Brace" and line[3].t == "Ram", "four words under the big row")
			for i in line.size() - 1:
				expect(line[i + 1].x - line[i].x - line[i].w >= 3.0 * k, "%s keeps clear of %s at %s" % [line[i].t, line[i + 1].t, k])
		led.k = 1.0
	where = "cooldown and brace"
	_lay("none")
	led.ship.orders[0].merge({"active": true, "on": false}, true)
	led.ship.orders[1].merge({"on": false, "cooldown": 2}, true)
	led.layout()
	var mid := _buttons().filter(func(m: Dictionary) -> bool: return is_equal_approx(m.at, 29.0))
	expect(mid.map(func(m: Dictionary) -> StringName: return m.look) == [&"on", &"off"] and "2 rd" in _words("deck_word"), "Brace in force is lit, a cooling ability is grey with its rounds")
	expect(_acts("brace").is_empty() and _acts("ability").is_empty() and _hit_of(mid[1]).tip.ends_with("Cooldown: 2 rounds remaining."), "neither can be pressed, and the hover says why")
	where = "command"
	for state: String in COMMANDS:
		_lay("move", "line", state)
		var coin := _shape(&"coin")
		expect(coin.size() == int(state != "none") and ("Command" in _words("deck_word")) == (state != "none"), state + " coin")
		if coin.is_empty():
			continue
		expect(coin[0].look == {"ready": &"rest", "armed": &"on", "used": &"off", "reserve": &"rest"}[state], "%s looks %s" % [state, coin[0].look])
		expect(_acts("command").size() == int(state != "used"), state + " sends the order")
		var tip: String = _hit_of(coin[0]).tip
		expect(tip.begins_with(COMMANDS[state].label + " (") and tip.contains(COMMANDS[state].tip), "%s hover names it: %s" % [state, tip])
		expect(tip.contains("Reserve Signal Key: second use") == (state == "reserve") and tip.contains("Press it twice") == (state != "used"), state + " hover says how")
	where = "feed words"
	_lay("none")
	led.card.buttons[1].text = "Stand down (X)"
	led.layout()
	expect(_disc().words == "Stand down", "the disc prints the feed's words, not its own")
	_lay("spent")
	led.card.buttons[0].text = "Next wing (Tab)"
	led.layout()
	expect(_disc().words == "Next wing" and _disc().look == &"act", "the feed names the next ship too: " + _disc().words)
	led.card = {}
	led.top.merge({"end_text": "End turn", "turn": "Your turn"}, true)
	led.layout()
	expect(_disc().words == "End turn" and _disc().look == &"act" and _acts("end").size() == 1 and _hit_of(_big()).act == "", "Classic from the top bar's words")
	led.top.end_on = false
	led.layout()
	expect(_disc().words == "End turn" and _disc().look == &"off" and _acts("end").is_empty() and _ember().is_empty(), "Classic while the rules are busy")
	where = "last ship"
	_lay("none")
	led.rows[0].status = "Lost"
	led.rows[1].status = "Done"
	led.layout()
	expect(_words("deck_count") == ["2 / 3 to act"], "a lost ship does not count")
	led.card.buttons[0].on = false
	led.layout()
	expect(_acts("next").is_empty() and led.hits.any(func(h: Dictionary) -> bool: return h.act == "" and h.tip.begins_with("2 of 3 ships to act.") and led.end_r.has_point(h.r.get_center())), "with no next ship the count is only a hover")
	_item("STATES", "%d plans, %d Command states, every ability name" % [PLANS.size(), COMMANDS.size()])


# ---------------------------------------------------------------- INPUT

func _press(at: Vector2, deck := led) -> void:
	for event: InputEventMouse in [InputEventMouseMotion.new(), InputEventMouseButton.new()]:
		event.position = at
		if event is InputEventMouseButton:
			event.button_index = MOUSE_BUTTON_LEFT
			event.pressed = true
		deck._gui_input(event)


func _input() -> void:
	_at_1080()
	for plan: String in PLANS:
		for kind: String in SHIPS:
			where = "press %s on a %s" % [plan, kind]
			_lay(plan, kind)
			for m: Dictionary in _buttons():
				var hit := _hit_of(m)
				sent.clear()
				_press(m.c)
				expect(sent == ([[hit.act, hit.arg]] if hit.act != "" else []), "one press sends %s" % [sent])
				if m == _big():
					expect(sent.is_empty() if PLANS[plan][1] == "" else sent == [[PLANS[plan][1], null]], "the big hex sends the plan or nothing: %s" % [sent])
				expect(m.hit < 0 or led._hovered_has_panel(), "the button lights itself, with no box over it")
	for plan: String in TO_NEXT:
		_lay(plan)
		sent.clear()
		_press(led.item_rect(led.items.filter(func(it: Dictionary) -> bool: return it.role == "deck_count")[0]).get_center())
		expect(sent == [["next", null]], "the count still leads to the next ship: %s" % [sent])
	where = "playing"
	_lay("guns", "ram ship")
	var points := _buttons().map(func(m: Dictionary) -> Vector2: return m.c)
	var disc: Vector2 = _disc().c
	sent.clear()
	_press(_big().c)
	led.playing = true
	led.mark()
	for at: Vector2 in points:
		_press(at)
	expect(sent == [["confirm", null]] and _buttons().is_empty(), "a second press while the volley plays sends nothing: %s" % [sent])
	led.playing = false
	led.phase = {"kind": "enemy", "actor": {"name": "Picket", "cls": "Frigate"}}
	led.layout()
	expect(_buttons().is_empty() and not led.end_r.has_area() and _words("deck_round").is_empty(), "the enemy's turn takes the group away")
	led.phase = {}
	led.ask = {"n": "Repair", "q": "Mend it?", "opts": [{"id": "yes", "n": "yes"}]}
	led.layout()
	sent.clear()
	for at: Vector2 in points + [disc]:
		_press(at)
	expect(sent.is_empty() and _shape(&"disc").size() == 1 and _ember().is_empty(), "a question holds every order, and the disc stays: %s" % [sent])
	led.ask = {}
	where = "keys on the hover"
	var map := Keys.current_map()
	expect(Keys.set_binding(&"vs_ability", KEY_J).ok, "a rebound key")
	for pair: Array in [["brace", &"vs_brace"], ["ability", &"vs_ability"], ["ram", &"vs_ram"], ["rotl", &"vs_turn_left"], ["rotr", &"vs_turn_right"],
			["undo", &"vs_undo"], ["command", &"vs_command"], ["next", &"vs_next_ship"]]:
		_lay("moved", "ram ship")
		var got := _acts(pair[0])
		expect(got.size() == 1 and _tip_of(pair[0]).contains(Keys.key_label(pair[1])), "%s names %s" % [pair[0], Keys.key_label(pair[1])])
		expect(pair[0] != "ability" or _tip_of("ability").begins_with("Evasive burn (J)"), "the ability names its new key: " + _tip_of("ability"))
	expect(not led.items.any(func(it: Dictionary) -> bool: return it.role.begins_with("deck_") and it.t.length() == 1 and not it.t.is_valid_int()), "no letter on a button")
	Keys.apply(map)
	_item("INPUT", "every button of every plan and ship, playback, the enemy's turn and a question")


# ---------------------------------------------------------------- OFF

func _off() -> void:
	_at_1080()
	for plan: String in PLANS:
		where = "switch off, " + plan
		led.range_deck = false
		_lay(plan, "brood", "ready", 0)
		var old := [led.items, led.marks, led.hits, led.blockers].duplicate(true)
		expect(_buttons().is_empty() and not led.end_r.has_area() and not led.items.any(func(it: Dictionary) -> bool: return it.role.begins_with("deck_")), "nothing of the new group")
		expect(_words("name").has("YOUR TURN") and led.items.any(func(it: Dictionary) -> bool: return it.t == ("3 / 4 to act" if plan == "spent" else "4 / 4 to act")), "the turn block keeps its count")
		led.range_deck = true
		led.layout()
		led.range_deck = false
		led.layout()
		expect(old == [led.items, led.marks, led.hits, led.blockers], "the old deck comes back exactly")
	led.range_deck = true
	_item("OFF", "the old deck is untouched")


# ---------------------------------------------------------------- KEYS and CLASSIC, in real battles

func _twin(alt := true, fleet := ["h_interdictor", "i_song", "cathedral"], foes := ["d_harvester", "h_vanguard"]) -> Bare:
	var b := await _battle(fleet, foes)
	if not alt:
		b.api.new_battle_scenario({"seed": SEED, "sector": 1, "admiral": "vex", "fleet": ["h_interdictor", "i_song"], "fac": "meridian",
			"enemies": ["d_harvester"], "obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "rounds": 12, "alt": false})
		b.api.take_events()
		b._sync(b.api.view())
	b.hud.action.connect(b._on_hud_action)   # the battle's own _ready does this, and the stand-in skips it
	b.api.R.UNDO_ON = true   # as in a run: a scenario starts without it
	return b


func _sign(b: Bare) -> Array:
	return [_state(b.api), b.sel, b.mode, str(b.plan), str(b.aims), b.target, b.cmd_armed_t > -8.0]


# A click on the deck where the order's own button stands.
func _click(b: Bare, act: String) -> bool:
	b._refresh_ui()
	var deck: Ledger = b.hud.ledger
	deck.layout()
	var got := _acts(act, null, deck)
	if got.size() == 1:
		_press(got[0].r.get_center(), deck)
	return got.size() == 1


# A click on a ship's own tile in the fleet strip.
func _tile(b: Bare, id: String) -> bool:
	b._refresh_ui()
	var deck: Ledger = b.hud.ledger
	deck.layout()
	var got := deck.hits.filter(func(h: Dictionary) -> bool: return h.act == "pick" and h.arg == id)
	if got.size() == 1:
		_press(got[0].r.get_center(), deck)
	b._refresh_ui()
	deck.layout()
	return got.size() == 1


# The disc says Next ship and is the one ember button. The big hex waits, and the count line still works.
func _leads_on(b: Bare) -> void:
	b._refresh_ui()
	var deck: Ledger = b.hud.ledger
	deck.layout()
	var disc := _disc(deck)
	expect(disc.look == &"act" and disc.words == "Next ship" and _hit_of(disc, deck).act == "next", "the disc leads on: %s %s '%s'" % [disc.words, disc.look, _hit_of(disc, deck).act])
	expect(_big(deck).look == &"off" and _hit_of(_big(deck), deck).act == "", "Fire waits")
	expect(_ember(deck).size() == 1, "one ember button, found %d" % _ember(deck).size())
	expect(_acts("next", null, deck).size() == 2, "the disc and the count both send next")


func _spent() -> void:
	where = "live spent"
	var a := await _twin()
	var b := await _twin()
	var first: String = a.sel
	for one: Bare in [a, b]:
		one.handed_t = -9.0
		expect(_click(one, "end") and await _settle(one) and one._can_act(), "the first ship ends and the turn comes back")
		expect(one.VU[first].activated and one.sel != first, "a ready ship is up")
		expect(_tile(one, first) and one.sel == first and one.hud.ledger.ship.id == first, "the spent tile opens its ship")
		expect(_words("deck_count", one.hud.ledger) == ["2 / 3 to act"], "2 of 3 are ready: %s" % [_words("deck_count", one.hud.ledger)])
		_leads_on(one)
	expect(_sign(a) == _sign(b), "fixture: both battles match")
	var disc := _hit_of(_disc(a.hud.ledger), a.hud.ledger)
	_press(disc.r.get_center(), a.hud.ledger)
	b._on_battle_action(&"vs_next_ship")
	expect(a.sel != first and a._usable(a.VU[a.sel]) and _sign(a) == _sign(b), "the disc goes to a ready ship, as Tab does")
	# The same disc now ends that ship. A double press may not.
	a._refresh_ui()
	a.hud.ledger.layout()
	var held := _sign(a)
	expect(_disc(a.hud.ledger).words == "End ship" and _ember(a.hud.ledger).size() == 1, "the disc is End ship again")
	_press(disc.r.get_center(), a.hud.ledger)
	expect(_sign(a) == held, "a double press on the disc ends nobody")
	expect(_tile(a, first), "back to the spent ship")
	var count_hit: Dictionary = _acts("next", null, a.hud.ledger)[0] if _acts("next", null, a.hud.ledger).size() else {}
	_press(count_hit.get("r", Rect2()).get_center(), a.hud.ledger)
	expect(a.sel != first and a._usable(a.VU[a.sel]), "so does the count line")
	where = "live, no ship picked"
	a.sel = ""
	_leads_on(a)
	_press(_hit_of(_disc(a.hud.ledger), a.hud.ledger).get("r", Rect2()).get_center(), a.hud.ledger)
	expect(a.sel != "" and a._usable(a.VU[a.sel]), "the disc picks a ready ship")
	for one: Bare in [a, b]:
		_close(one)
	_item("SPENT", "end the first of 3 ships, look at it again, and go on")


# Seeded clicks on whatever the deck offers, with an enemy targeted now and then. Your turn has one ember button at every step.
func _walk() -> void:
	var seen := {}
	var steps := 0
	# Between them these fleets bring Ram, wings, a blast and a jump, so every targeting mode opens.
	var fleets := [["h_interdictor", "i_song", "cathedral"], ["ascendant", "i_blade", "i_carrier"], ["b_brood", "i_carrier", "h_interdictor", "i_blade"], ["ascendant", "b_brood", "i_song"]]
	for run in 6:
		var rng := RandomNumberGenerator.new()
		rng.seed = 4826 + run
		var b := await _twin(true, fleets[run % fleets.size()], ["d_harvester", "h_vanguard", "b_boss"])
		var deck: Ledger = b.hud.ledger
		for i in 60:
			if b.ended or b.api.phase != "player" or not b._can_act():
				break
			b.handed_t = -9.0
			b._refresh_ui()
			deck.layout()
			where = "walk %d step %d" % [run, i]
			steps += 1
			var hot := _ember(deck)
			var asked: bool = not deck.ask.is_empty()
			expect(hot.size() == int(not asked), "one ember button, found %d with %s" % [hot.size(), deck.card.get("buttons", []).map(func(o: Dictionary) -> String: return o.act)])
			var act: String = _hit_of(hot[0], deck).act if hot.size() else "none"
			seen[act] = int(seen.get(act, 0)) + 1
			var foes: Array = b.api.R.caps("enemy")
			var offers := deck.hits.filter(func(h: Dictionary) -> bool: return h.act == "ask" if asked else (h.act == "pick" or (h.act != "" and (deck.orders_r.has_point(h.r.get_center()) or deck.end_r.has_point(h.r.get_center())))))
			if not asked and rng.randi() % 5 == 0 and not foes.is_empty():
				b._fill_reach()
				b._target(foes[rng.randi() % foes.size()].id)
			elif not asked and rng.randi() % 5 == 0:   # look at a ship that is done, if one is
				for u: Dictionary in b.V["units"]:
					if u.side == "player" and u.activated and not u.dead and not u.squadron:
						_tile(b, u.id)
						break
			elif not offers.is_empty():
				var modes := offers.filter(func(h: Dictionary) -> bool: return h.act in ["ability", "stance", "ram"])
				if not modes.is_empty() and rng.randi() % 3 == 0:
					offers = modes
				_press(offers[rng.randi() % offers.size()].r.get_center(), deck)
			await _settle(b)
		_close(b)
	where = "walk"
	expect(steps >= 120 and ["end", "next", "confirm", "cancel"].all(func(act: String) -> bool: return int(seen.get(act, 0)) >= 8), "the walk met every kind of ember: %d steps, %s" % [steps, seen])
	_item("WALK", "%d steps, ember on %s" % [steps, seen])


func _keys() -> void:
	where = "live"
	var a := await _twin()
	var b := await _twin()
	for one: Bare in [a, b]:
		var R = one.api.R
		var ship: Dictionary = R.caps("player")[0]
		_duel(one, ship, R.caps("enemy")[0], 4)
		for u: Dictionary in R.B["units"]:   # _duel clears the board, and Next ship needs a second ship
			if u.side == "player":
				u.dead = false
		one.api.version += 1
		_show(one, ship.id)
	expect(_sign(a) == _sign(b), "fixture: two battles from one seed start the same")
	var changed := 0
	for step: Array in [["next", &"vs_next_ship"], ["next", &"vs_next_ship"], ["next", &"vs_next_ship"], ["rotr", &"vs_turn_right"], ["undo", &"vs_undo"],
			["rotl", &"vs_turn_left"], ["cancel", &"cancel"], ["ram", &"vs_ram"], ["cancel", &"cancel"], ["rotl", &"vs_turn_left"],
			["end", &"vs_end_ship"], ["confirm", &"vs_confirm"], ["undo", &"vs_undo"], ["ability", &"vs_ability"], ["command", &"vs_command"], ["command", &"vs_command"],
			["brace", &"vs_brace"], ["end", &"vs_end_ship"]]:
		where = "live %s" % step[0]
		var before := _sign(a)
		a.handed_t = -9.0   # End ship is refused for half a second after a hand-over
		b.handed_t = -9.0
		var clicked := _click(a, step[0])
		if step[1] == &"cancel":
			b._cancel_step("key")
		else:
			b._on_battle_action(step[1])
		await _settle(a)
		await _settle(b)
		expect(clicked, "the deck offers it, orders %s" % [a.hud.ledger.ship.get("orders", []).filter(func(o: Dictionary) -> bool: return o.on).map(func(o: Dictionary) -> String: return o.act)])
		expect(_sign(a) == _sign(b), "the click and the key do the same")
		if _sign(a) != before:
			changed += 1
		elif step[0] == "end":   # guns or a turn still planned: refused, and the plan stays
			a._refresh_ui()
			a.hud.ledger.layout()
			expect(a.plan != null and _disc(a.hud.ledger).look == &"rest" and _big(a.hud.ledger).look == &"act", "End Ship waits behind the open plan")
		else:
			expect(false, "the order changed nothing")
		if a.api.phase == "player" and a._can_act():
			a._refresh_ui()
			a.hud.ledger.layout()
			expect(_ember(a.hud.ledger).size() == 1 and _shape(&"disc", a.hud.ledger).size() == 1, "one ember, and the disc is there")
	expect(changed == 17, "17 of 18 steps changed the battle or the plan: %d" % changed)
	# End Ship with guns aimed: a real target on the card.
	where = "live aim"
	var c := await _twin()
	var ship: Dictionary = c.api.R.caps("player")[0]
	var foe: Dictionary = c.api.R.caps("enemy")[0]
	_duel(c, ship, foe, 3)
	c.api.version += 1
	_show(c, ship.id)
	c._fill_reach()
	c._target(foe.id)
	c._refresh_ui()
	var deck: Ledger = c.hud.ledger
	deck.layout()
	expect(not c.aims.is_empty() or c.atk != null, "a gun is aimed")
	expect("Fire" in _words("deck_word", deck) and _hit_of(_big(deck), deck).act == "confirm" and _disc(deck).look == &"rest", "Fire is ember and the disc is slate")
	var held := _sign(c)
	expect(_click(c, "end") and _sign(c) == held, "a press on End Ship keeps the aim and the ship")
	expect(_click(c, "undo"), "Undo is offered")
	await _settle(c)
	expect(c.aims.is_empty() and c.atk == null, "Undo drops the aim")
	for one: Bare in [a, b, c]:
		_close(one)
	_item("KEYS", "18 clicks against 18 keys, and End Ship with a gun aimed")


func _classic_turn() -> void:
	where = "live Classic"
	var b := await _twin(false)
	expect(b._classic(), "fixture: a Classic battle")
	_show(b, b.api.R.caps("player")[0].id)
	b._refresh_ui()
	var deck: Ledger = b.hud.ledger
	deck.layout()
	var disc: Dictionary = _disc(deck)
	expect(disc.words == "End turn" and disc.look == &"act" and _ember(deck).size() == 1, "the disc says End turn: %s %s" % [disc.words, disc.look])
	expect(_hit_of(_big(deck), deck).act == "" and _big(deck).look == &"off", "the big hex waits")
	_duel(b, b.api.R.caps("player")[0], b.api.R.caps("enemy")[0], 3)
	b.api.version += 1
	_show(b, b.api.R.caps("player")[0].id)
	b._fill_reach()
	b._target(b.api.R.caps("enemy")[0].id)
	b._refresh_ui()
	deck.layout()
	expect(b.target != "" and _ember(deck).size() == 1, "one ember button with a shot aimed, found %d" % _ember(deck).size())
	b._cancel_step("key")
	b.handed_t = -9.0
	var before := _state(b.api)
	expect(_click(b, "end") and _state(b.api) != before and (b.api.phase != "player" or int(b.api.view().round) > 1), "a press ends the turn")
	await _settle(b)
	_close(b)
	await _classic_aimed()
	_item("CLASSIC", "the real Classic feed, and every order with a shot aimed")


# Classic never fills the deck's card, so the turns, Brace and Fire live on their keys there, on the old deck and on this one. The
# deck keeps the guns, the Command and End turn. Each press is matched by the same order given straight to the battle, in a second
# battle from the same seed.
func _classic_aimed() -> void:
	where = "live Classic, a shot aimed"
	var a := await _twin(false)
	var b := await _twin(false)
	for one: Bare in [a, b]:
		_aim_classic(one)
	expect(_sign(a) == _sign(b), "fixture: two battles from one seed start the same")
	var done := 0
	for step: Array in [["toggle_weapon", 1], ["toggle_weapon", 1], ["toggle_weapon", 0], ["command", null], ["command", null]]:
		where = "live Classic, aimed, %s %d" % [step[0], done]
		var deck: Ledger = a.hud.ledger
		for one: Bare in [a, b]:
			one.handed_t = -9.0
			if one.aims.is_empty():   # the Command took the aim with it
				_aim_classic(one)
			one._refresh_ui()
			one.hud.ledger.layout()
		expect(a._classic() and a.target != "" and not a.aims.is_empty(), "fixture: a shot is aimed")
		expect(_ember(deck).size() == 1 and _disc(deck).words == "End turn" and _disc(deck).look == &"act", "End turn is the one ember button")
		expect(_big(deck).look == &"off" and _hit_of(_big(deck), deck).act == "", "the big hex waits")
		deck.range_deck = false
		deck.layout()
		var old := deck.hits.map(func(h: Dictionary) -> String: return h.act)
		deck.range_deck = true
		deck.layout()
		for act: String in ["toggle_weapon", "command", "end"]:
			expect(old.count(act) == _acts(act, null, deck).size(), "%s: as many as on the old deck" % act)
		var before := _sign(a)
		var got := deck.hits.filter(func(h: Dictionary) -> bool: return h.act == step[0] and (step[1] == null or h.arg == step[1]))
		expect(got.size() == 1, "the deck offers it once, found %d" % got.size())
		if got.size() == 1:
			_press(got[0].r.get_center(), deck)
		b._on_hud_action(step[0], step[1])
		await _settle(a)
		await _settle(b)
		expect(_sign(a) != before, "the press did something")
		expect(_sign(a) == _sign(b), "the click and the order do the same")
		done += 1
	expect(done == 5, "five orders pressed with a shot aimed, %d ran" % done)
	# End turn never throws an aimed shot away: it says so and waits, and once the aim is taken back it ends the turn.
	where = "live Classic, aimed, end"
	for one: Bare in [a, b]:
		one.handed_t = -9.0
		if one.aims.is_empty():
			_aim_classic(one)
	var held := _sign(a)
	expect(_click(a, "end"), "End turn is on the deck")
	b._on_battle_action(&"vs_end_ship")
	await _settle(a)
	await _settle(b)
	expect(_sign(a) == held and _sign(b) == held and not a.aims.is_empty() and a.hud.toast_lbl.text != "" and a.hud.toast_lbl.text == b.hud.toast_lbl.text, "the click and the key both wait and say why: '%s' and '%s'" % [a.hud.toast_lbl.text, b.hud.toast_lbl.text])
	for one: Bare in [a, b]:
		one._cancel_step("key")
		one.handed_t = -9.0
	expect(a.aims.is_empty() and _click(a, "end"), "End turn once more, with nothing aimed")
	b._on_battle_action(&"vs_end_ship")
	await _settle(a)
	await _settle(b)
	expect(_sign(a) != held and _sign(a) == _sign(b) and int(a.api.view().round) == 2, "the turn ends the same way on both")
	# The shot itself: Enter, against the second click on the picked ship, which is how Classic fires.
	where = "live Classic, fire"
	var c := await _twin(false)
	var d := await _twin(false)
	for one: Bare in [c, d]:
		_aim_classic(one)
	var full := _state(c.api)
	var foe: Dictionary = c.VU[c.target]
	c.hover = Vector2i(int(foe.q), int(foe.r))
	c._on_click()
	d._on_battle_action(&"vs_confirm")
	await _settle(c)
	await _settle(d)
	expect(_state(c.api) != full and _state(c.api) == _state(d.api), "the second click and Enter fire the same shot")
	for one: Bare in [a, b, c, d]:
		_close(one)


func _aim_classic(one: Bare) -> void:
	var ship: Dictionary = one.api.R.caps("player")[0]
	_duel(one, ship, one.api.R.caps("enemy")[0], 3)
	one.api.version += 1
	_show(one, ship.id)
	one._fill_reach()
	one._target(one.api.R.caps("enemy")[0].id)
