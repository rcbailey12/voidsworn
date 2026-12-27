extends "res://ui/battle/test/deck_orders_check.gd"
## Issue 4830 (D5). The BDB-2 deck as the game shows it, in real battles.
##   ROUND    a whole round given by mouse on the deck: pick, turn, undo, move, aim, leave a gun out, fire and end every ship. Each
##            press is matched by the same order sent straight to a second battle from the same seed. The round and the count show
##            once at every step, and the enemy's turn moves no seat
##   CLASSIC  the same round in Classic, with shots aimed
##   SEATS    1, 4 and 10 ships and 1, 3 and 6 guns in the 13 windows of the blueprint's 3.5: every hit is on the screen, no two meet
##            and no word is cut. The pinned card, the terrain key, a toast, the teaching card, the Log and the plan cover no group and
##            not each other
##   EDGES    no ship picked, lost sections with a gun armed, and a hover with no room at all
##   CAMERA   both ships of a fight end over the deck, wherever they start, also from the gaps between its groups
##   FLAGS    the old deck's saved choices change nothing here, and no button offers them
##   LOG TAB  the open plan never hides the Log's line, and one click on it opens the Log and puts the plan away, in every window
##   WHEEL    the wheel turns the fleet's pages, and over a ship whose card is too long to show whole it scrolls the card
##   RESULT   the short result card keeps its seat, with a fleet at the foot of the screen
##   NARROW   a window too narrow for the deck shows the old one, and the deck comes back with the room
## The rules, the HUD and the orders are the game's own. The ship models are stand-ins, as in deck_feed_check.gd.
## Run: godot --headless --path godot --script res://ui/battle/test/deck_live_check.gd

const SIZES := [[1920, 1080, 0.90], [1920, 1080, 1.0], [1920, 1080, 1.15], [1920, 1080, 1.3], [1280, 720, 1.0], [1280, 720, 1.3],
	[2560, 1440, 1.0], [1280, 1024, 1.0], [1280, 1024, 1.15], [1280, 1024, 1.3], [1024, 768, 1.3], [3440, 1440, 1.0], [1440, 900, 1.3]]
const CREW := ["ascendant", "h_interdictor", "i_song", "cathedral", "warden", "harrow", "penitent", "i_blade", "c_raider", "b_razor"]
# What stands over the deck: one thing at a time, then the key, the teaching card and a toast together.
const PARTS := {"none": [], "key": ["key"], "toast": ["toast"], "lesson": ["lesson"], "log": ["log"], "plan": ["plan"], "together": ["key", "lesson", "toast"], "armed": [],
	"armed plan": ["plan"]}
const KEY_ROWS := [["Nebula", "#b07cff", "Ships inside are 15 points harder to hit."], ["Debris", "#d4bf86", "Ships inside are 10 points harder to hit."],
	["Asteroids", "#f28f3d", "Ships can cross for 1 extra movement point. Blocks line of fire."]]
const SECTIONS := 11

var enemy_frames := 0


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	led.free()
	await _round()
	await _classic_round()
	await _seats()
	await _edges()
	await _camera()
	await _flags()
	await _log_tab()
	await _wheel()
	await _result()
	await _narrow()
	_check(sink.errors.is_empty(), "%s" % [sink.errors.slice(0, 3)])
	_item("ERRORS", "no engine or script errors")
	if sections != SECTIONS:
		failures += 1
		print("FAIL incomplete check, ran %d of %d sections" % [sections, SECTIONS])
	print("deck_live_check: %s (%d checks, %d failures)" % ["PASS" if failures == 0 else "FAIL", count, failures])
	quit(1 if failures else 0)


# ---------------------------------------------------------------- reading the screen

func _frames(n := 2) -> void:
	for i in n:
		await process_frame


func _fresh(b: Bare) -> Ledger:
	b._refresh_ui()
	b.hud._layout()
	b.hud.ledger.ensure_layout()
	return b.hud.ledger


func _window(b: Bare, size: Array) -> Ledger:
	root.size = Vector2i(size[0], size[1])
	Scale.set_player(size[2])
	b.hud._rebuild()
	_fresh(b)
	await _frames()
	return _fresh(b)


# The deck's own groups: the fleet strip, the armed gun's line, the ruler, the orders and the right rail.
func _groups(deck: Ledger) -> Array:
	return deck.blockers.filter(func(r: Rect2) -> bool: return r.has_area() and r.end.y > deck.sheet_r.position.y and r != deck.log_r)


func _shows_once(deck: Ledger) -> void:
	var rounds := deck.items.filter(func(it: Dictionary) -> bool: return str(it.t).begins_with("ROUND "))
	var counts := deck.items.filter(func(it: Dictionary) -> bool: return str(it.t).ends_with(" to act"))
	expect(rounds.size() == 1, "the round shows once, found %d" % rounds.size())
	expect(counts.size() == int(deck.mine_turn()), "the count shows once and only on your turn, found %d" % counts.size())
	if deck.mine_turn() and rounds.size() == 1 and counts.size() == 1:
		expect(deck.end_r.encloses(deck.item_rect(counts[0]).grow(-2.0)) and deck.end_r.grow(2.0).has_point(deck.item_rect(rounds[0]).get_center()), "both stand on the right rail")


# Every hit on the screen, no two on each other, and every word whole.
func _whole(deck: Ledger) -> void:
	var screen := Rect2(Vector2.ZERO, root.size).grow(0.5)
	var groups := _groups(deck)
	for i in groups.size():
		expect(screen.encloses(groups[i]), "group %d is on the screen: %s" % [i, groups[i]])
		for j in i:
			expect(not groups[i].grow(-0.5).intersects(groups[j]), "groups %d and %d stand apart: %s %s" % [i, j, groups[i], groups[j]])
		expect(deck.items.any(func(it: Dictionary) -> bool: return groups[i].has_point(deck.item_rect(it).get_center())), "group %d says something: %s" % [i, groups[i]])
	var hits := deck.hits.filter(func(h: Dictionary) -> bool: return h.r.end.y > deck.sheet_r.position.y)
	for i in hits.size():
		var r: Rect2 = hits[i].r
		expect(screen.encloses(r), "hit '%s' is on the screen: %s" % [hits[i].act, r])
		for j in i:
			expect(not r.grow(-0.5).intersects(hits[j].r), "hits '%s' and '%s' stand apart" % [hits[i].act, hits[j].act])
	for it: Dictionary in deck.items:
		var r := deck.item_rect(it)
		if r.end.y > deck.sheet_r.position.y:
			expect(not str(it.t).contains("…") and screen.encloses(r.grow(-1.0)), "'%s' is whole: %s" % [it.t, r])


# ---------------------------------------------------------------- ROUND and CLASSIC

func _click_at(at: Vector2) -> void:
	_point(at)
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.position = at
		event.global_position = at
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = down
		root.push_input(event)


# The pointer comes to rest here and presses nothing.
func _point(at: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = at
	event.global_position = at
	root.push_input(event)


# Two battles from one seed, with the first two fleets a few hexes apart. Only the first one's HUD is on the screen.
func _pair(alt: bool) -> Array[Bare]:
	var pair: Array[Bare] = [await _twin(alt), await _twin(alt)]
	for one in pair:
		var R = one.api.R
		var ship: Dictionary = R.caps("player")[0]
		_duel(one, ship, R.caps("enemy")[0], 6)
		for u: Dictionary in R.B["units"]:
			if u.side == "player":
				u.dead = false
		one.api.version += 1
		_show(one, ship.id)
		one.set_process_input(false)
		one.set_process_unhandled_input(false)
	pair[1].hud.hide()
	expect(_sign(pair[0]) == _sign(pair[1]), "fixture: two battles from one seed start the same")
	return pair


# What the battle puts up as each enemy ship acts. The stand-in plays no pictures, so the test asks for it.
func _enemy_up(b: Bare) -> void:
	b._refresh_ui()
	b._enemy_phase(b.api.R.caps("enemy")[0].id)
	b.hud.ledger.ensure_layout()
	expect(b.hud.ledger.enemy_turn(), "it is the enemy's turn")


# Both battles play out, and every frame of the enemy's turn is read on the way.
func _play_out(pair: Array[Bare]) -> void:
	for one in pair:
		var t0 := Time.get_ticks_msec()
		while (one.busy or one.thinking or one._threat_busy or not one.batches.is_empty() or not one._threat_inputs.is_empty()) and Time.get_ticks_msec() - t0 < 20000:
			var deck: Ledger = one.hud.ledger
			if one == pair[0] and one.api.phase == "enemy":
				_enemy_up(one)
				_shows_once(deck)
				_whole(deck)
				enemy_frames += 1
			await process_frame


# One press on the deck, by mouse, against the order itself.
func _press_both(pair: Array[Bare], act: String, arg: Variant = null) -> void:
	where = "%s: %s %s" % [where.get_slice(":", 0), act, "" if arg == null else arg]
	for one in pair:
		one.handed_t = -9.0
	var deck := _fresh(pair[0])
	_shows_once(deck)
	_whole(deck)
	var before := _sign(pair[0])
	var got := deck.hits.filter(func(h: Dictionary) -> bool: return h.act == act and (arg == null or h.arg == arg) and h.r.end.y > deck.sheet_r.position.y)
	expect(got.size() >= 1, "the deck offers it")
	if got.size():
		_click_at(got[0].r.get_center())
	_fresh(pair[1])
	pair[1]._on_action(act, arg)
	await _play_out(pair)
	expect(_sign(pair[0]) != before, "the press did something")
	expect(_sign(pair[0]) == _sign(pair[1]), "the click and the order do the same")


# The board has no button on the deck, so both battles get the same click on a hex.
func _hex(pair: Array[Bare], at: Dictionary) -> void:
	for one in pair:
		one._fill_reach()
		one.hover = Vector2i(int(at.q), int(at.r))
		one._on_click()
	expect(_sign(pair[0]) == _sign(pair[1]), "fixture: both boards took the click")


# A blue hex from which two or more guns bear on the enemy.
func _firing_stop(b: Bare, foe: String) -> Dictionary:
	b._fill_reach()
	var kept: Variant = b.plan
	for st: Dictionary in b.reach_map.values():
		if st.path.is_empty():
			continue
		b.plan = st
		var guns: Array = b._firing_set(foe)
		b.plan = kept
		if guns.size() >= 2:
			return st
	return {}


# Every ship still up is ended from the disc, until the enemy has moved and the round is over.
func _end_round(pair: Array[Bare]) -> int:
	var presses := 0
	while int(pair[0].V.round) == 1 and presses < 12 and pair[0].api.phase == "player":
		var deck := _fresh(pair[0])
		await _press_both(pair, _hit_of(_disc(deck), deck).act)
		presses += 1
	expect(int(pair[0].V.round) == 2 and pair[0].api.phase == "player" and pair[0]._can_act(), "round 2 begins, and it is your turn")
	_shows_once(_fresh(pair[0]))
	return presses


func _round() -> void:
	where = "round"
	var pair := await _pair(true)
	var a := pair[0]
	var ids: Array = a.api.R.caps("player").map(func(u: Dictionary) -> String: return u.id)
	var foe: Dictionary = a.VU[a.api.R.caps("enemy")[0].id]
	await _press_both(pair, "pick", ids[1])
	await _press_both(pair, "pick", ids[0])
	await _press_both(pair, "rotr")
	expect(a.plan != null, "the turn is only planned")
	await _press_both(pair, "undo")
	expect(a.plan == null, "and taken back")
	where = "round: the board"
	var stop := _firing_stop(a, foe.id)
	_hex(pair, stop)
	expect(a.plan != null and int(a.plan.q) == int(stop.q) and int(a.plan.r) == int(stop.r), "a move is planned")
	_hex(pair, foe)
	expect(a.aims.size() == 1 and a.aims[0].guns.size() >= 2 and a.hud.is_target_pinned(), "two guns are aimed: %s" % [a.aims])
	if a.aims.is_empty():
		for one in pair: _close(one)
		_item("ROUND", "a whole round from the deck")
		return
	var guns: Array = a.aims[0].guns.duplicate()
	await _press_both(pair, "toggle_weapon", guns[0])
	expect(not guns[0] in a.aims[0].guns and a.aims[0].guns.size() == guns.size() - 1, "that gun is left out")
	await _press_both(pair, "confirm")
	var ship: Dictionary = a.VU[ids[0]]
	expect(ship.fired and int(ship.q) == int(stop.q) and int(ship.r) == int(stop.r), "the ship moved and fired")
	var presses := await _end_round(pair)
	expect(presses >= 2 and enemy_frames > 0, "%d ships ended from the disc, %d frames of the enemy's turn read" % [presses, enemy_frames])
	_enemy_seats(a)
	for one in pair:
		_close(one)
	_item("ROUND", "a whole round from the deck, %d frames of the enemy's turn" % enemy_frames)


# The enemy's turn changes what stands on the deck and moves none of it, so your turn comes back to the same seats.
func _enemy_seats(b: Bare) -> void:
	where = "round: the enemy's turn"
	var deck := _fresh(b)
	var seats := [deck.sheet_r, deck.rail_r, deck.turn_r.position, deck.dock_slot, deck.hits.size(), deck.items.size()]
	_enemy_up(b)
	_shows_once(deck)
	expect([deck.sheet_r, deck.rail_r, deck.turn_r.position, deck.dock_slot] == seats.slice(0, 4), "the band, the strip, the turn plate and the card's seat hold still")
	deck = _fresh(b)
	expect([deck.sheet_r, deck.rail_r, deck.turn_r.position, deck.dock_slot, deck.hits.size(), deck.items.size()] == seats, "your turn comes back as it was")


# Classic keeps Fire and the turns off the deck, so the shot goes on the second click, which is how Classic fires.
func _classic_round() -> void:
	where = "Classic"
	enemy_frames = 0
	var pair := await _pair(false)
	var a := pair[0]
	expect(a._classic(), "fixture: a Classic battle")
	var ids: Array = a.api.R.caps("player").map(func(u: Dictionary) -> String: return u.id)
	var foe: Dictionary = a.VU[a.api.R.caps("enemy")[0].id]
	await _press_both(pair, "pick", ids[1])
	await _press_both(pair, "pick", ids[0])
	where = "Classic: the board"
	_hex(pair, _firing_stop(a, foe.id))
	_hex(pair, foe)
	expect(not a.aims.is_empty() and a.aims[0].guns.size() >= 2, "two guns are aimed: %s" % [a.aims])
	if not a.aims.is_empty():
		var guns: Array = a.aims[0].guns.duplicate()
		await _press_both(pair, "toggle_weapon", guns[0])
		await _press_both(pair, "command")
		_fresh(a)
		where = "Classic: fire"
		var before := _sign(a)
		_hex(pair, foe)
		await _play_out(pair)
		expect(_sign(a) != before and a.VU[ids[0]].fired and _sign(a) == _sign(pair[1]), "the second click fires what the deck left in")
	var presses := await _end_round(pair)
	expect(presses == 1 and enemy_frames > 0, "one press ends the turn: %d, %d frames of the enemy's turn read" % [presses, enemy_frames])
	for one in pair:
		_close(one)
	_item("CLASSIC", "the same round in Classic, with shots aimed")


# ---------------------------------------------------------------- SEATS

# A boss battle with a fleet of this many ships, the first one up with this many guns, and the boss in reach of them.
func _fleet(ships: int, guns: int) -> Bare:
	var b := await _battle(["cathedral"], ["d_boss"])
	b.api.new_battle_scenario({"seed": SEED, "sector": 1, "admiral": "vex", "fleet": CREW.slice(0, ships), "fac": "meridian",
		"enemies": ["d_boss", "h_vanguard"], "obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "boss", "rounds": 12})
	b.api.take_events()
	b.boss_fight = true
	b._sync(b.api.view())
	var ship: Dictionary = b.api.R.caps("player")[0]
	var rack: Array = ship.weapons.duplicate(true)
	rack.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return x.arc in ["F", "T"] and not y.arc in ["F", "T"])
	while rack.size() < guns:
		rack.append(rack[0].duplicate(true))
	ship.weapons = rack.slice(0, guns)
	_duel(b, ship, b.api.R.caps("enemy")[0], 4)
	for u: Dictionary in b.api.R.B["units"]:
		if u.side == "player":
			u.dead = false
	b.api.version += 1
	_show(b, ship.id)
	b.hud.log_text.append_text("R1 Your ships are in reach.\n")
	expect(_fresh(b).rows.size() == ships and b.hud.ledger.ship.weapons.size() == guns, "fixture: %d ships and %d guns" % [ships, guns])
	return b


func _open(b: Bare, part: String, on: bool) -> void:
	var h := b.hud
	match part:
		"key":
			h.legend_open = on
			h.set_legend("Terrain", "Break their fleet by cutting enemy strength to 35% CP or less.", KEY_ROWS)
		"toast":
			h.toast("Every gun that bears on Hollow Verse is already aimed. Backspace takes the last pick back." if on else "")
		"lesson":
			if on: h.show_tipcard("move", "Moving", "Click a blue hex to plan your move, Q or E to turn, and Enter or Space to confirm.")
			else: h.hide_tipcard()
		"log":
			if h.log_open != on: h.toggle_log()
		"plan":
			if h.plan_card.visible != on: h._toggle_plan()



# Where this part stands now, or nothing when it is shut.
func _part(b: Bare, part: String) -> Rect2:
	var h := b.hud
	match part:
		"key": return h.legend.get_global_rect() if h.legend.is_visible_in_tree() else Rect2()
		"toast": return h.toast_lbl.get_global_rect() if h.toast_lbl.text != "" and h.toast_lbl.modulate.a > 0.0 else Rect2()
		"lesson": return h.tipcard.get_global_rect() if is_instance_valid(h.tipcard) and h.tipcard.is_visible_in_tree() else Rect2()
		"log": return h.log_panel.get_global_rect() if h.log_panel.is_visible_in_tree() else Rect2()
		"plan": return h._plan_rect()
	return Rect2()


func _seats() -> void:
	var states := 0
	var trimmed := 0
	for ships: int in [1, 4, 10]:
		for guns: int in [1, 3, 6]:
			where = "%d ships, %d guns" % [ships, guns]
			var b := await _fleet(ships, guns)
			var foe: String = b.api.R.caps("enemy")[0].id
			b._fill_reach()
			b._target(foe)
			expect(not b.aims.is_empty(), "fixture: the guns are aimed")
			for size: Array in SIZES:
				await _window(b, size)
				for pinned: bool in [true, false]:
					b._pinned_uid = foe if pinned else ""
					b.armed = -1
					_fresh(b)
					for part: String in PARTS:
						where = "%d ships, %d guns, %s, %s, %s" % [ships, guns, size, "card pinned" if pinned else "no card", part]
						if (b.armed == 0) != part.begins_with("armed"):
							b.armed = 0 if part.begins_with("armed") else -1
							b._refresh_ui()
						for name: String in PARTS[part]:
							_open(b, name, true)
						await _frames(1)   # the containers take their size, and the HUD lays out after it
						b.hud._layout()
						var deck: Ledger = b.hud.ledger
						deck.ensure_layout()
						expect(deck.range_deck, "the range deck is up")
						_shows_once(deck)
						if PARTS[part].is_empty():
							_whole(deck)
						expect(deck._armed().is_empty() != part.begins_with("armed"), "fixture: the armed gun's line")
						var card: Rect2 = b.hud.target_card.pinned_rect()
						expect(card.has_area() == pinned, "the enemy card is %s" % ("up" if pinned else "away"))
						var over := {"the enemy card": card, "the Log's line": deck.log_r, "the turn plate": deck.turn_r}
						for name: String in PARTS[part]:
							over[name] = _part(b, name)
							expect(over[name].has_area(), "%s is open" % name)
						var plan: Control = b.hud.plan_card
						if plan.is_visible_in_tree() and plan.size.y < plan.full_height:   # its warning strip is on the pill, and only there
							trimmed += 1
							expect(b.hud.threat_pill.visible and b.hud.threat_pill.info == plan.spec.threat and not plan.layout.boxes.has("timing"), "the short plan's warning stays on the pill")
						var groups := _groups(deck)
						for name: String in over:
							if not over[name].has_area():
								continue
							for group: Rect2 in groups:
								expect(not over[name].grow(-0.5).intersects(group), "%s covers a deck group: %s on %s" % [name, over[name], group])
							for other: String in over:
								# The key, the teaching card and a toast may rest on the Log's one line, which gives way first (issue 4741). The
								# full Log stands over it.
								if other == name or (other == "the Log's line" and name in ["key", "lesson", "toast", "log"]) or (name == "the Log's line" and other in ["key", "lesson", "toast", "log"]):
									continue
								expect(not over[name].grow(-0.5).intersects(over[other]), "%s and %s meet: %s %s" % [name, other, over[name], over[other]])
						for name: String in PARTS[part]:
							_open(b, name, false)
						states += 1
			_close(b)
	expect(states == 3 * 3 * SIZES.size() * 2 * PARTS.size() and trimmed >= 1, "every state ran, %d, with the plan's short form in %d" % [states, trimmed])
	Scale.set_player(1.0)
	_item("SEATS", "%d states: 13 windows, 1 to 10 ships, 1 to 6 guns, and what stands over the deck" % states)


# ---------------------------------------------------------------- EDGES

func _edges() -> void:
	var b := await _fleet(10, 6)
	var h := b.hud
	var seated := 0
	for size: Array in SIZES:
		var deck: Ledger = await _window(b, size)
		where = "edges %s, lost sections" % [size]
		b.armed = 0
		_fresh(b)
		# A long objective makes the turn plate taller, so in a square window the captain's seat and the strips want the same place.
		var top: Array = h._last["set_top"].duplicate()
		top[2] = "Objective: destroy the enemy command ship and hold the relay for three rounds"
		h.callv("set_top", top)
		for lost: int in [1, 2, 3]:
			var info: Dictionary = h._last["set_panel"][0].duplicate(true)
			info.merge({"flags": "Braced.", "section_losses": PackedStringArray(["Mid lost: Sear battery, shield generator disabled.", "Bow lost: lance disabled.", "Engines lost: half speed."].slice(0, lost))}, true)
			h.set_panel(info)
			h._layout()
			deck.ensure_layout()
			_whole(deck)
			expect(not deck._armed().is_empty() and not deck.blockers.any(func(r: Rect2) -> bool: return r.intersects(deck.comms_slot)), "%d lost, the captain's seat is off every panel: %s in %s" % [lost, deck.comms_slot, deck.blockers])
			seated += int(deck.comms_slot.has_area())
		where = "edges %s, no ship picked" % [size]
		h.set_panel({})
		h._layout()
		deck.ensure_layout()
		expect(not deck.weapons_r.has_area(), "no ruler: %s" % [deck.weapons_r])
		_whole(deck)
		b.armed = -1
		_fresh(b)
		# With no clear spot at all the hover stays away, and the next one still has the width its own words asked for.
		where = "edges %s, a hover with no room" % [size]
		h._ledger_tip("Two short words", root.size * 0.5)
		var asked: Vector2 = h.dtip_text.custom_minimum_size
		deck.blockers.append(Rect2(Vector2.ZERO, root.size))
		h._place_dtip()
		expect(not h.dtip.visible and h.dtip_text.custom_minimum_size == asked, "it leaves the width alone: %s, then %s" % [asked, h.dtip_text.custom_minimum_size])
		deck.blockers.pop_back()
	expect(seated == 3 * SIZES.size(), "the captain had a seat %d times" % seated)
	_close(b)
	Scale.set_player(1.0)
	_item("EDGES", "no ship picked, lost sections with a gun armed, and a hover with no room, in 13 windows")


# ---------------------------------------------------------------- CAMERA

func _camera() -> void:
	var b := await _fleet(4, 3)
	b.cam.current = true
	b.cam.set_process(false)
	var foe: String = b.api.R.caps("enemy")[0].id
	b._fill_reach()
	b._target(foe)
	var under := 0
	for size: Array in [SIZES[1], SIZES[3], SIZES[5], SIZES[7], SIZES[11]]:
		var deck: Ledger = await _window(b, size)
		var home: Vector3 = b._pos(b.sel)
		for x in range(-60, 61, 6):
			for z in range(-60, 61, 6):
				where = "camera %s from %d, %d" % [size, x, z]
				b.cam.t = home + Vector3(x, 0.0, z)
				b.cam.snap()
				var start: Vector2 = b.cam.unproject_position(home)
				if not deck.sheet_r.has_point(start):
					continue   # only the starts that put the ship behind the deck
				under += 1
				b._frame_pair(b.sel, foe)
				b.cam.snap()
				for id: String in [b.sel, foe]:
					var at: Vector2 = b.cam.unproject_position(b._pos(id))
					expect(at.y < deck.sheet_r.position.y and Rect2(Vector2.ZERO, root.size).has_point(at), "%s ends over the deck: %s, band at %.0f" % ["your ship" if id == b.sel else "the enemy", at, deck.sheet_r.position.y])
					expect(not b.hud.target_card.pinned_rect().has_point(at), "and clear of the enemy card")
	expect(under >= 100, "%d starts behind the deck" % under)
	_close(b)
	Scale.set_player(1.0)
	_item("CAMERA", "%d starts behind the deck, each brought clear" % under)


# ---------------------------------------------------------------- FLAGS, LOG TAB, WHEEL, RESULT and NARROW

func _picture(deck: Ledger) -> Array:
	return [deck.items, deck.marks.filter(func(m: Dictionary) -> bool: return not m.has("fn")), deck.hits, deck.blockers, deck.sheet_r, deck.dock_slot, deck.log_r].duplicate(true)


func _flags() -> void:
	where = "flags"
	var b := await _fleet(4, 3)
	for size: Array in [SIZES[1], SIZES[5], SIZES[9]]:
		var deck: Ledger = await _window(b, size)
		var plain := _picture(deck)
		b.hud.set_deck_collapsed(true)
		deck.fleet_collapsed = true
		deck.plan_compact = true
		deck.mark()
		deck = _fresh(b)
		expect(_picture(deck) == plain, "%s: the compact deck and the hidden fleet change nothing" % [size])
		expect(not deck.hits.any(func(h: Dictionary) -> bool: return h.act in ["deck_collapse", "fleet_collapse"]), "and no button offers them")
		b.hud.set_deck_collapsed(false)
		deck.fleet_collapsed = false
	# A ship with more guns makes the band taller. It stays so for the battle, and the next battle starts afresh.
	var deck: Ledger = await _window(b, SIZES[1])
	var low := deck.sheet_r.position.y
	var ship: Dictionary = b.api.R.caps("player")[0]
	var few: Array = ship.weapons
	ship.weapons = few + few
	b.api.version += 1
	b._sync(b.api.view())
	var tall := _fresh(b).sheet_r.position.y
	ship.weapons = few
	b.api.version += 1
	b._sync(b.api.view())
	expect(tall < low and _fresh(b).sheet_r.position.y == tall, "six guns raise the band and it stays: %.0f, %.0f" % [low, tall])
	deck.reset_encounter()
	expect(deck.most_guns == 0, "a new battle forgets it")
	_close(b)
	Scale.set_player(1.0)
	_item("FLAGS", "the old deck's choices, and the band's height")


func _log_tab() -> void:
	var opened := 0
	var folds := 0
	for guns: int in [5, 6]:
		var b := await _fleet(4, guns)
		var h := b.hud
		var foe: String = b.api.R.caps("enemy")[0].id
		b._fill_reach()
		b._target(foe)
		# The battle answers the click by saving the choice, as here.
		h.action.connect(func(act: String, _arg: Variant) -> void:
			if act == "log_collapse": h.set_log_preferences(true, not h.log_collapsed))
		for size: Array in SIZES:
			var deck: Ledger = await _window(b, size)
			for state in 8:
				var pinned := state & 1 == 1
				var saved := state & 2 == 0   # the Log was left folded
				b._pinned_uid = foe if pinned else ""
				b.armed = 0 if state & 4 else -1
				where = "log tab, %d guns, %s, %s, %s, %s" % [guns, size, "card pinned" if pinned else "no card", "a gun armed" if b.armed == 0 else "none armed", "folded" if saved else "open"]
				deck.pin_log_open = false
				h.set_log_preferences(true, saved)
				if not h.plan_card.visible:
					h._toggle_plan()
				b._refresh_ui()
				await _frames(1)
				h._layout()
				deck.ensure_layout()
				expect(h.plan_card.visible and h.target_card.pinned_rect().has_area() == pinned and deck._armed().is_empty() == (b.armed != 0), "fixture: the plan, the card and the armed gun")
				var tab := deck.hits.filter(func(x: Dictionary) -> bool: return x.act == "log_collapse")
				expect(tab.size() == 1, "the Log's line shows")
				if tab.size() != 1:
					continue
				for cover: Rect2 in [h._plan_rect(), h.target_card.pinned_rect()] + _groups(deck):
					expect(not cover.has_area() or not cover.grow(-0.5).intersects(tab[0].r), "nothing covers the Log's line: %s on %s" % [cover, tab[0].r])
				var folded: bool = deck.log_r.size.y < deck.px(40)
				expect(folded or not (saved or pinned), "fixture: a folded Log")
				_click_at(tab[0].r.get_center())
				h._layout()
				deck.ensure_layout()
				if folded:
					opened += 1
					expect(not h.log_collapsed and not deck.plan_folds_log and deck.log_r.size.y > deck.px(40), "one click opens the Log: %s" % [deck.log_r])
					expect(not h.plan_card.visible, "and puts the plan away")
				else:
					folds += 1
					expect(h.log_collapsed and deck.log_r.size.y < deck.px(40) and h.plan_card.visible, "one click on an open Log folds it and leaves the plan")
		_close(b)
	expect(opened + folds == 2 * 8 * SIZES.size() and opened >= 2 * 6 * SIZES.size() and folds >= 1, "every state ran: %d opened, %d folded" % [opened, folds])
	Scale.set_player(1.0)
	_item("LOG TAB", "one click opened the Log and put the plan away %d times in 13 windows" % opened)


func _wheel_at(at: Vector2) -> void:
	_point(at)
	var event := InputEventMouseButton.new()
	event.position = at
	event.global_position = at
	event.button_index = MOUSE_BUTTON_WHEEL_DOWN
	event.pressed = true
	root.push_input(event)


func _wheel() -> void:
	var b := await _fleet(10, 6)
	var paged := 0
	var scrolled := 0
	for size: Array in SIZES:
		where = "wheel %s" % [size]
		var deck: Ledger = await _window(b, size)
		if int(deck.fleet_fit.get("pages", 1)) < 2:
			continue
		var h := b.hud
		var tile: Rect2 = deck.hits.filter(func(x: Dictionary) -> bool: return x.act == "pick")[0].r
		h.dtip.hide()
		deck._hover = -1
		_point(tile.get_center())
		await _frames()
		var long: bool = h.dtip.visible and h.dtip_text.scroll_active
		var bar: VScrollBar = h.dtip_text.get_v_scroll_bar()
		var before := [deck.fleet_page, bar.value]
		_wheel_at(tile.get_center())
		await _frames(1)
		if long:
			scrolled += 1
			expect(deck.fleet_page == before[0] and bar.value > before[1], "the long card scrolls and the page stays: %s to %s" % [before, [deck.fleet_page, bar.value]])
		else:
			paged += 1
			expect(deck.fleet_page == before[0] + 1, "the page turns: %s to %d" % [before, deck.fleet_page])
		deck.fleet_page = 0
	expect(paged >= 1, "%d windows turned a page, %d scrolled a card" % [paged, scrolled])
	_close(b)
	Scale.set_player(1.0)
	_item("WHEEL", "%d windows turned a page, %d scrolled a card" % [paged, scrolled])


func _result() -> void:
	var b := await _fleet(10, 3)
	for size: Array in SIZES:
		where = "result %s" % [size]
		var deck: Ledger = await _window(b, size)
		var h := b.hud
		h.end_brief = true
		h.show_end("Victory", "Their fleet is broken.\n5 of 10 ships still stand.\n\nA clean win.", true, true)
		await _frames()
		h._seat_brief()
		var card: Rect2 = h.endcard.get_global_rect()
		var free: float = root.size.x * 0.5 - maxf(deck.turn_r.end.x, root.size.x - minf(deck.menu_r.position.x, deck.foe_r.position.x if deck.foe_r.has_area() else INF))
		var fits: bool = (free - h.s(10)) * 2.0 >= h.s(440)
		expect(not fits or absf(h.endcard.offset_top - h.s(76)) <= 1.0, "it keeps its seat near the top: %.0f" % h.endcard.offset_top)
		expect(card.end.y <= root.size.y and not [deck.turn_r, deck.menu_r, deck.foe_r].any(func(r: Rect2) -> bool: return r.has_area() and r.grow(-1.0).intersects(card)), "whole, and off the corners: %s" % card)
		h.hide_end()
		h._last.erase("show_end")
	_close(b)
	Scale.set_player(1.0)
	_item("RESULT", "the short result card in 13 windows, with ten ships at the foot")


func _narrow() -> void:
	var b := await _fleet(4, 3)
	var deck: Ledger = await _window(b, SIZES[1])
	var plain := _picture(deck)
	for size: Array in [[800, 1000, 1.3], [1280, 1024, 1.4]]:
		where = "narrow %s" % [size]
		deck = await _window(b, size)
		expect(not deck.range_deck and deck.weapons_r.has_area() and not deck.end_r.has_area(), "the old deck stands in")
		for act: String in ["pick", "end", "rotl", "brace"]:
			var got := deck.hits.filter(func(h: Dictionary) -> bool: return h.act == act)
			expect(got.size() >= 1 and got.all(func(h: Dictionary) -> bool: return Rect2(Vector2.ZERO, root.size).grow(0.5).encloses(h.r)), "%s can be pressed" % act)
	where = "narrow, and back"
	deck = await _window(b, SIZES[1])
	expect(deck.range_deck and _picture(deck) == plain, "the range deck comes back as it was")
	_close(b)
	Scale.set_player(1.0)
	_item("NARROW", "two windows too narrow for the deck")
