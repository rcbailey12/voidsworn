extends "res://scenes/battle/test/deck_feed_check.gd"
## D3. Inherit the feed check's guard, error sink and live battle without ship models.
## Read what Ledger._draw and _gui_input consume. Optional --proof takes a 1:1 crop on a software device.

const Ledger := preload("res://ui/battle/ledger.gd")
const Parts := preload("res://ui/battle/deck_parts.gd")
const Fleet := preload("res://ui/battle/test/deck_fleet_check.gd")
const Card := preload("res://ui/theme/t3/t3_weapon_card.gd")
const Model := preload("res://ui/battle/hud_model.gd")
const Scale := preload("res://ui/ui_scale.gd")
const Derive := preload("res://rules/derive.gd")
const Picture := preload("res://tools/picture_provenance.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const CODE := "V16_37"

var led := Ledger.new()
var api := API.new()
var count := 0
var where := ""
var samples := {}
var grounds := {}


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	root.add_child(led)
	led.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_check(api.load_rules(API.TABLES_PATH, tables) == "", "load rules")
	_check(led.range_deck, "the game uses the range deck")
	led.top = {"turn": "Your turn", "round": 3}
	led.info = {"foe_name": "Meridian Directorate", "foe_ships": 5}
	led.log_enabled = false
	var proof := OS.get_cmdline_user_args().has("--proof")
	if proof:
		await _proof()
	else:
		await _matrix()
		_ranges()
		_interactions()
	led.free()
	Scale.set_player(1.0)
	root.size = Vector2i(1920, 1080)
	if not proof:
		await _plan()
	_check(sink.errors.is_empty(), "%s" % [sink.errors.slice(0, 3)])
	_item("LOG", "no engine or script errors")
	if sections != (2 if proof else 5):
		failures += 1
		print("FAIL incomplete check, ran ", sections, " sections")
	print("deck_ruler_check: %s (%d checks, %d failures)" % ["PASS" if failures == 0 else "FAIL", count, failures])
	quit(1 if failures else 0)


func expect(ok: bool, what: String) -> void:
	count += 1
	if not ok:
		var label := what.get_slice(" ", 0)
		if not samples.has(label):
			print("First mismatch: ", where, " ", what)
			samples[label] = true
		_check(false, where + " " + what)


func _gun(i: int, id: String, arc: String, reach: int, why: String, distance := 4, extra := {}) -> Dictionary:
	var w := Derive.mk_weapon(id, arc, {}, api.R.WPN)
	w.r = reach
	w.opt = mini(3, reach)
	if extra.get("rockets", false):
		w.rockets = true
	var spec := Model.gun_spec(api.R, {"fx": {"longAim": extra.get("bonus", 0)}}, w)
	return {"spec": spec, "i": i, "name": spec.name, "arc": arc, "range": reach, "kind": spec.kind,
		"hit": -1, "why": why, "distance": distance, "bearing": 45.0 if distance > 0 else null,
		"ready": why == "ready", "in_volley": false, "excluded": false}.merged(extra, true)


func _six(reach := 7) -> Array:
	return [
		_gun(0, "torp", "F", 6, "81%", 4, {"in_volley": true, "hit": 81, "bonus": 1}),
		_gun(1, "battery", "S", 5, "excluded", 4, {"excluded": true, "hit": 72}),
		_gun(2, "battery", "P", 5, "out of arc"),
		_gun(3, "ion", "F", 3, "out of range"),
		_gun(4, "lance", "F", reach, "reloading 2"),
		_gun(5, "flak", "T", 2, "wings only")]


func _lay(guns: Array, pinned := false) -> void:
	led.ship = {"id": "p0", "side": "player", "code": CODE, "weapons": guns}
	led.target_pinned = pinned
	led.target_wide = pinned
	var feed := [led.ship, led.top, led.rows, led.card, led.target].duplicate(true)
	led.layout()
	expect(feed == [led.ship, led.top, led.rows, led.card, led.target], "unchanged input")


func _parts(fn: Callable, deck := led) -> Array:
	return deck.marks.filter(func(m): return m.k == "part" and m.fn == fn).map(func(m): return m.args)


func _pieces(kind: String, deck := led) -> Array:
	var found := []
	for args: Array in _parts(Parts._paint, deck):
		for p: Dictionary in args[0]:
			if p.kind == kind:
				found.append(p)
	return found


func _words(role: String, deck := led) -> Array:
	return deck.items.filter(func(it): return it.role == role).map(func(it): return it.t)


func _rows(deck := led) -> Array:
	return deck.hits.filter(func(h): return deck.weapons_r.has_point(h.r.get_center()))


# The frame a gun's row wears.
func _style(row: Rect2, deck := led) -> String:
	var found := deck.marks.filter(func(m): return m.k == "panel" and m.r == row)
	return found[0].style if found.size() == 1 else ""


func _matrix() -> void:
	for name in ["t3_pill", "t3_key_normal", "t3_cmd_normal", "t3_cmd_active", "t3_cmd_hover", "t3_cmd_pressed"]:
		grounds[name] = Fleet.lightest(name)
	for win: Array in Fleet.WINDOWS:
		Scale.set_player(win[2])
		root.size = Vector2i(win[0], win[1])
		led.size = Vector2(root.size)
		led.k = Scale.k_for(led.size)
		for ships in [1, 4, 10]:
			led.rows = []
			for i in ships:
				led.rows.append({"id": "p%d" % i, "name": "Vigil", "code": CODE, "sel": i == 0, "status": "Up", "hp": 99, "maxHp": 100})
			for n in [1, 3, 4, 5, 6]:
				for pin in [false, true]:
					where = "%s fleet %d guns %d pinned %s" % [win, ships, n, pin]
					var guns := _six(13 if pin else 7).slice(0, n)
					if not pin:
						guns[0].armed = true
					led.card = {"armed": {"i": 0, "name": "Torpedo salvo"}} if not pin else {}
					_lay(guns, pin)
					_geometry()
					_ruler(4)
					_states(guns)
		_other_states()
		led.queue_redraw()
		await process_frame
		await process_frame
	_item("MATRIX", "%d windows x 3 fleets x 5 gun counts x hover and pin, including 13 hexes" % Fleet.WINDOWS.size())


func _geometry() -> void:
	var screen := Rect2(Vector2.ZERO, led.size)
	var box := led.weapons_r
	var k := led.k
	var rows := _rows()
	var h := 48 if rows.size() <= 3 else (44 if rows.size() == 4 else 38)
	if led.target_pinned:
		expect(led.dock_slot.end.y < led.sheet_r.position.y, "pin clears the ruler and fleet")
	expect(rows.size() == led.ship.weapons.size(), "one hit per gun")
	expect(box.size.is_equal_approx(Vector2(486, 20 + rows.size() * (h + 2)) * k), "ruler size")
	for i in led.hits.size():
		var r: Rect2 = led.hits[i].r
		expect(screen.encloses(r) and led._has_point(r.get_center()), "hit on screen")
		for j in i:
			expect(not r.grow(-0.01).intersects(led.hits[j].r), "hits apart")
	for i in led.blockers.size():
		var group: Rect2 = led.blockers[i]
		expect(screen.grow(0.01).encloses(group), "blocker on screen")
		for j in i:
			expect(not group.intersects(led.blockers[j]), "groups apart")
	var ink: Array[Rect2] = []
	var pills: Array[Rect2] = []
	for m in led.marks:
		if m.k == "part":
			expect(m.fn.get_bound_arguments_count() == 0 and m.fn in [Parts.ring, Parts._paint, Parts.dial, Parts.ruler_row, Parts.switch_mark], "static deck painter")
		if m.k == "panel" and m.style == "pill":
			pills.append(m.r)
			ink.append(m.r)
		if m.k == "glyph" and box.has_point(m.r.get_center()):
			ink.append(m.r)
	for it in led.items:
		var r := led.item_rect(it)
		expect(screen.encloses(r) and it.size >= 17 and not it.t.contains("...") and not it.t.contains(char(8230)), "uncut " + it.t)
		if it.role in ["armed", "armed_hint"]:
			expect(r.end.y < box.position.y and not r.intersects(led.rail_r), "prompt above guns")
		if not it.role.begins_with("gun_"):
			continue
		expect(not it.t.contains("PD" + " RISK") and not it.t.contains("INTER" + "CEPT"), "Q7B")
		var plate: bool = it.role in ["gun_key", "gun_shots", "gun_distance"]
		if plate:
			expect(pills.any(func(p): return p.grow(0.01).encloses(r)), "fits pill " + it.t)
			# The damage a gun can do now is dark ink on the gold face, and any other plate is ivory on the dark one.
			var gold: bool = it.role == "gun_shots" and it.col == Parts.COINS[&"on"][3]
			for under: Color in (Parts.COINS[&"on"].slice(0, 2) if gold else [grounds.t3_pill]):
				expect(Kit.contrast(it.col, under) >= 4.5, "contrast %s on %s" % [it.t, under])
			if it.role == "gun_shots":
				var gun: Dictionary = led.ship.weapons[led.hits[led.hit_at(r.get_center())].arg]
				var look: StringName = _parts(Parts.dial)[led.ship.weapons.find(gun)][5]
				expect(gold == (gun.kind != "flak" and look in [&"aim", &"ready"]) and _pieces("gold").any(func(p): return Geometry2D.is_point_in_polygon(r.get_center(), p.points)) == gold, "gold exactly on a gun that can do its damage now")
			if it.role == "gun_shots":
				expect(pills.any(func(p): return p.has_point(r.get_center()) and is_equal_approx(p.end.x, box.position.x + 473 * k)), "shots right edge")
			if it.role == "gun_key":
				expect(pills.any(func(p): return p.has_point(r.get_center()) and is_equal_approx(p.position.x, box.position.x + 11 * k) and is_equal_approx(p.size.x, 26 * k)), "key pill seat")
		else:
			var hit: Dictionary = led.hits[led.hit_at(r.get_center())]
			var lit: bool = _style(hit.r) == "btn_active"
			expect(lit or it.col != Parts.LOOKS[&"act"][0], "ember words only on a lit row: " + it.t)
			var faces := ["t3_cmd_active"] if lit else ["t3_cmd_normal", "t3_cmd_hover"]
			for face in (faces + ["t3_cmd_pressed"] if hit.act != "" else ["t3_key_normal"]):
				expect(Kit.contrast(it.col, grounds[face]) >= 4.5, "contrast %s on %s %s" % [it.t, face, grounds[face]])
			ink.append(r)
	for i in rows.size():
		var row: Rect2 = rows[i].r
		expect(row.is_equal_approx(Rect2(box.position + Vector2(0, 22 + i * (h + 2)) * k, Vector2(486, h) * k)), "row size, order and gap")
		var dial: Array = _parts(Parts.dial)[i]
		expect(dial[0].is_equal_approx(Vector2(row.position.x + 97 * k, row.get_center().y)) and is_equal_approx(dial[1], (h - 5) * 0.5 * k), "dial seat")
		ink.append(Rect2(dial[0] - Vector2.ONE * dial[1], Vector2.ONE * 2 * dial[1]))
		var a: Array = _parts(Parts.ruler_row)[i]
		ink.append(Rect2(a[0] - Vector2(0, a[1].h * 0.5), Vector2(166 * k, a[1].h)))
	for slot: Array in _parts(Parts.switch_mark):
		expect(slot[0].size.is_equal_approx(Vector2(34, 18) * k), "switch size")
		ink.append(slot[0])
	for i in ink.size():
		var r := ink[i]
		expect(box.grow(0.01).encloses(r), "ink in ruler")
		if r.get_center().y > box.position.y + 22 * k:
			expect(rows.any(func(hit): return hit.r.grow(0.01).encloses(r)), "ink in one row")
		for j in i:
			expect(not r.grow(-0.01).intersects(ink[j]), "overlap %s and %s" % [r, ink[j]])


func _ruler(distance: int) -> void:
	var guns: Array = led.ship.weapons
	var k := led.k
	var strips := _parts(Parts.ruler_row)
	var want := Card.strip(guns.map(func(w): return w.spec.range).max(), 166 * k, k)
	expect(strips.size() == guns.size(), "a strip in every row")
	var triangles := _pieces("notch")
	expect(triangles.size() == int(distance > 0), "one notch only with a target")
	var left := led.weapons_r.position.x + 128 * k
	var pitch: float = want.w + 3 * k
	var x: float = left + (distance - 1) * pitch + want.w * 0.5 if distance <= want.n else left + 166 * k
	if not triangles.is_empty():
		var p: PackedVector2Array = triangles[0].points
		expect(p.size() == 3 and is_equal_approx(p[2].x, x) and is_equal_approx((p[0].x + p[1].x) * 0.5, x)
			and triangles[0].cols[0].is_equal_approx(Ledger.EMBER), "triangle on target column")
	expect(_words("gun_distance") == ([str(distance)] if distance > want.n else []), "figure only beyond strip")
	var guides := led.marks.filter(func(m): return m.k == "line" and m.col == Ledger.EMBER and led.weapons_r.has_point(m.a))
	for i in strips.size():
		var a: Array = strips[i]
		var flak: bool = guns[i].kind == "flak"
		expect(a[1] == want and is_same(a[1], strips[0][1]), "one shared strip at maximum reach")
		expect(is_equal_approx(a[0].x, left) and a[2] == guns[i].range and a[3] == (0 if flak else distance), "hex position and reach")
		var row: Rect2 = _rows()[i].r
		var through := guides.filter(func(g): return g.a.y < row.end.y - 0.01 and g.b.y > row.position.y + 0.01)
		expect(through.size() == (2 if distance > 0 and not flak else 0), "two guides except flak and no target")
		if through.size() == 2:
			expect(is_equal_approx((through[0].a.x + through[1].a.x) * 0.5, x) and through[0].a.x < x and through[1].a.x > x, "guides straddle target")
			for line in through:
				expect(line.a.x == line.b.x and line.a.y <= row.position.y + 0.01 and line.b.y >= row.end.y - 0.01, "guides span row")


func _states(guns: Array) -> void:
	var n := guns.size()
	var rows := _rows()
	var states := [&"aim", &"off", &"arc", &"range", &"reload", &"ready"]
	var names := ["81%", "OFF", "OUT OF ARC", "OUT OF RANGE", "2 rounds", "Defense"]
	var icons := ["torp_intercept", "battery", "battery", "lance", "lance", "flak"]
	expect(_words("gun_state") == names.slice(0, n), "state words")
	expect(_words("gun_key") == ["1", "2", "3", "4", "5", "6"].slice(0, n), "six number keys in order")
	expect(_words("gun_tag") == (["FLAK"] if n == 6 else []), "flak label")
	expect(_words("gun_shots") == guns.map(func(w): return "%dx%d" % [w.spec.shots, w.spec.dmg]), "damage from spec")
	var switches := _parts(Parts.switch_mark)
	expect(switches.map(func(s): return s[1]) == [true, false].slice(0, n), "volley on, excluded off")
	var rims := led.marks.filter(func(m): return m.k == "arc_rim")
	expect(rims.size() == int(n >= 3), "dashed rim only for arc")
	for m in rims:   # it follows the plate's cut corners, so no dash stands on the board
		var row: Rect2 = rows[2].r
		var cut := Vector2(8.0, 4.6) * led.k
		expect(m.points.size() == 8 and Array(m.points).all(func(p): return row.has_point(p)), "eight points inside the row")
		for corner: Vector2 in [row.position, Vector2(row.end.x, row.position.y), row.end, Vector2(row.position.x, row.end.y)]:
			expect(Array(m.points).all(func(p): return absf(p.x - corner.x) / cut.x + absf(p.y - corner.y) / cut.y > 1.0), "the corner is cut")
	expect(range(n).map(func(i): return _style(rows[i].r) == "btn_active") == range(n).map(func(i): return i == 0), "the ember rim on the armed gun, or on the volley's")
	var odds: Array = led.items.filter(func(it): return it.role == "gun_state" and it.t == "81%")
	expect(odds.size() == 1 and odds[0].col == Parts.LOOKS[&"act"][0], "the volley's odds are ember")
	var sides := Ledger.gun_sides(guns)
	for i in n:
		var h: Dictionary = rows[i]
		var act: String = ["toggle_weapon", "toggle_weapon", "arm", "arm", "arm", ""][i]
		expect(h.act == act and h.arg == i, "row %d action '%s'" % [i, act])
		expect(h.get("wrow", -1) == (-1 if i == 5 else i), "flak lights no arc on the board")
		var hover := Model.gun_hover(guns[i], act)
		if sides[i] != "":
			hover.name += ", " + sides[i]
		expect(h.get("gun") == hover and not led.items.any(func(it): return led.weapons_r.has_point(led.item_rect(it).get_center()) and it.t.contains(guns[i].name)), "card hover with twin side, name off row")
		var glyphs := led.marks.filter(func(m): return m.k == "glyph" and h.r.has_point(m.r.get_center()))
		expect(glyphs.map(func(m): return m.id) == ([icons[i], "reload"] if i == 4 else [icons[i]]), "weapon and reload glyph")
		expect(is_equal_approx(glyphs[0].r.position.x, h.r.position.x + 45 * led.k) and glyphs[0].r.size.x == led.px(24), "gun icon seat")
		var d: Array = _parts(Parts.dial)[i]
		expect(d.slice(2) == [CODE, guns[i].arc, null if i == 5 else 45.0, states[i], led.k], "dial pose and state")
		var a: Array = _parts(Parts.ruler_row)[i]
		expect(a[4] == states[i], "ruler state")
		var ink := Parts.ruler_marks.callv(a)
		expect(ink.filter(func(p): return p.kind == "fires").size() == int(i == 0), "only aimed hex is ember")
		if i < 2:
			expect(h.r.encloses(switches[i][0]), "switch inside toggle hit")
	var shades := _pieces("falloff").filter(func(p): return rows[0].r.has_point(p.points[0]))
	expect(guns[0].spec.best == 4 and shades.size() == 2, "longAim extends best to four")


func _other_states() -> void:
	var more := [_gun(0, "battery", "F", 5, "line blocked"), _gun(1, "htorp", "F", 5, "offline"),
		_gun(2, "flak", "T", 2, "ready"), _gun(3, "laser", "F", 6, "fired"),
		_gun(4, "lance", "F", 7, "braced"), _gun(5, "torp", "F", 5, "reloading 1")]
	_lay(more)
	_geometry()
	_ruler(4)
	expect(_words("gun_state") == ["BLOCKED", "OFFLINE", "Defense", "FIRED", "NO SHOT", "1 round"], "other reasons")
	expect(_rows()[4].gun.line == "Braced" and _rows()[4].gun.blocked, "reason on hover")
	expect(_parts(Parts.ruler_row).map(func(a): return a[4]) == [&"dim", &"dark", &"ready", &"dark", &"dim", &"reload"], "dark and dim")
	expect(_parts(Parts.switch_mark).is_empty(), "no toggles")
	_lay([_gun(0, "battery", "F", 5, "ready", -1, {"rockets": true})])
	_geometry()
	_ruler(0)
	expect(_words("gun_state") == ["READY"] and _parts(Parts.dial)[0][4] == null, "no target")
	expect(led.marks.any(func(m): return m.k == "glyph" and m.id == "torp_intercept"), "rockets use crossed missile")
	_lay([_gun(0, "torp", "F", 6, "out of range", 14)])
	_geometry()
	_ruler(14)
	_lay([_gun(0, "battery", "F", 5, Model.fold_note({"spread": true}), 4, {"hit": 0, "in_volley": true}),
		_gun(1, "battery", "P", 5, "no enemy in arc")], true)
	expect(_words("gun_state") == ["0%", "OUT OF ARC"] and _rows()[0].gun.line.contains("Folded"), "fold keeps zero odds and hover reason")
	expect(_parts(Parts.switch_mark)[0][1] and _parts(Parts.dial)[1][5] == &"arc", "fold stays in volley and second arc spelling")
	_lay([_gun(0, "flak", "T", 2, "out of range")])
	_ruler(0)
	# One gun armed while another is in the volley: only the armed row is lit, so the other's odds go back to ivory.
	_lay([_gun(0, "battery", "F", 5, "81%", 4, {"in_volley": true, "hit": 81}), _gun(1, "battery", "S", 5, "72%", 4, {"armed": true, "hit": 72}),
		_gun(2, "battery", "S", 5, "ready", 4)])
	_geometry()
	expect(_rows().map(func(h): return _style(h.r)) == ["btn", "btn_active", "btn"], "an armed gun takes the rim from the volley")
	expect(led.items.filter(func(it): return it.role == "gun_state").all(func(it): return it.col != Parts.LOOKS[&"act"][0]), "and no other row keeps ember words")
	# An inspected enemy's guns all say ready. The ruler asks each one's reach.
	_lay([_gun(0, "battery", "F", 5, "ready", 6), _gun(1, "battery", "F", 5, "ready", 5), _gun(2, "battery", "F", 5, "ready", -1)])
	led.ship.side = "enemy"
	led.layout()
	expect(_words("gun_state") == ["OUT OF RANGE", "READY", "READY"] and _parts(Parts.ruler_row).map(func(a): return a[4]) == [&"range", &"ready", &"ready"], "an enemy gun past its reach says so: %s" % [_words("gun_state")])


func _ranges() -> void:
	for reach in range(1, 14):
		where = "reach %d" % reach
		var gun := _gun(0, "battery", "S", reach, "ready", -1)
		var long := _gun(1, "battery", "P", reach, "ready", -1, {"bonus": 2})
		_lay([gun, long])
		_ruler(0)
		var falloff := _pieces("falloff")
		for i in 2:
			var row: Rect2 = _rows()[i].r
			var a: Array = _parts(Parts.ruler_row)[i]
			var shaded := falloff.filter(func(p): return row.has_point(p.points[0]))
			var best := mini(reach, 3 + 2 * i)
			expect(shaded.size() == reach - best, "unlit tail follows longAim")
			for j in shaded.size():
				var c := Parts.hex_at(a[0], a[1], best + 1 + j, led.k)
				expect(is_equal_approx(shaded[j].points[0].x, c.x), "only hexes past best lose brightness")
		for distance in range(1, maxi(7, reach) + 2):
			_lay([_gun(0, "battery", "F", reach, "out of range" if distance > reach else "75%", distance,
				{"hit": 75 if distance <= reach else -1}), _gun(1, "flak", "T", 2, "ready", distance)])
			_ruler(distance)
	_item("RANGES", "every column, just past the end and longAim for reaches 1 to 13")


func _interactions() -> void:
	where = "input"
	_lay(_six())
	var acts := []
	var arcs := []
	var tips := []
	led.act.connect(func(action, arg): acts.append([action, arg]))
	led.weapon_hover.connect(func(wi): arcs.append(wi))
	led.hover_tip.connect(func(_tip, _at, gun): tips.append(gun))
	for h in _rows():
		var move := InputEventMouseMotion.new()
		move.position = h.r.get_center()
		led._gui_input(move)
		var press := InputEventMouseButton.new()
		press.button_index = MOUSE_BUTTON_LEFT
		press.pressed = true
		press.position = move.position
		led._gui_input(press)
	expect(acts == [["toggle_weapon", 0], ["toggle_weapon", 1], ["arm", 2], ["arm", 3], ["arm", 4]], "flak never arms")
	expect(arcs == [0, 1, 2, 3, 4, -1] and tips == _rows().map(func(h): return h.gun), "both hover signals on every gun, and no arc for flak")
	var original := Ledger.KeyBindings.current_map()
	expect(Ledger.KeyBindings.set_binding(&"vs_weapon_1", KEY_J).ok, "remap first gun")
	led.layout()
	expect(_words("gun_key") == ["2", "3", "4", "5", "6"], "a rebound letter never appears on a row")
	Ledger.KeyBindings.apply(original)
	led.ship.side = "enemy"
	led.layout()
	expect(_rows().all(func(h): return h.act == "") and _parts(Parts.switch_mark).is_empty(), "enemy inspection read only")
	led.phase = {"kind": "enemy", "actor": {"name": "Picket", "cls": "Frigate"}}
	led.layout()
	expect(not led.weapons_r.has_area() and _parts(Parts.dial).is_empty() and _words("gun_state").is_empty(), "enemy card replaces ruler")
	led.phase = {}
	led.playing = true
	led.layout()
	expect(not led.weapons_r.has_area() and _parts(Parts.dial).is_empty(), "player playback hides guns")
	_item("INPUT", "one click, two hovers, enemy and playback")


func _plan() -> void:
	where = "live battle"
	var b := await _battle(["warden"], ["d_harvester", "h_vanguard"])
	var R = b.api.R
	var ship: Dictionary = R.caps("player")[0]
	var foe: Dictionary = R.caps("enemy")[0]
	var other: Dictionary = R.caps("enemy")[1]
	_duel(b, ship, foe, 3)
	ship.facing = 2
	other.merge({"dead": false, "q": ship.q - 1, "r": ship.r}, true)
	_show(b, ship.id)
	b.api.version += 1   # Refresh the battle and API caches after placing the test ships by hand.
	var live: Ledger = b.hud.ledger
	_hover_on(b, foe.id)
	var before := _state(b.api)
	_feed(b)
	live.layout()
	expect(_words("gun_state", live)[0] == "OUT OF ARC" and _parts(Parts.dial, live)[0][5] == &"arc"
		and _parts(Parts.ruler_row, live)[0][4] == &"arc", "hover target outside bow: %s" % live.ship.weapons[0].why)
	b._fill_reach()
	for key in b.reach_map:
		var st: Dictionary = b.reach_map[key]
		if not st.path.is_empty() and R.canFire(R.stateView(ship, st), ship.weapons[0], foe):
			b.plan = st
			b.plan_k = key
			break
	expect(b.plan != null, "a legal move brings the gun into arc")
	if b.plan != null:
		b.target = foe.id
		b._pinned_uid = foe.id
		_hover_on(b, other.id)
		_feed(b)
		live.layout()
		var ghost: Dictionary = R.stateView(ship, b.plan)
		var d: Array = _parts(Parts.dial, live)[0]
		var hexes: Array = _parts(Parts.ruler_row, live)[0]
		expect(live.target_pinned and _near(d[4], R.relAng(ghost, foe)) and hexes[3] == R.hdist(ghost, foe), "pin wins over a different hover")
		var pin: Rect2 = b.hud.target_card.pinned_rect()
		expect(pin.has_area() and not pin.intersects(live.weapons_r), "actual card clears gun rows")
		expect(d[5] == &"aim" and _words("gun_state", live)[0].ends_with("%") and Parts.ruler_marks.callv(hexes).any(func(m): return m.kind == "fires"), "word, dial and firing hex change together")
		expect(_parts(Parts.switch_mark, live).is_empty() and _rows(live)[0].act == "arm", "preview is not a toggle")
	expect(_state(b.api) == before, "preview preserves rules, events and RNG")
	_six_keys(b, ship)
	_close(b)
	_item("PLAN", "real rules and HUD, planned pose, hover and pinned target")


func _six_keys(b: Bare, ship: Dictionary) -> void:
	b._pinned_uid = ""
	while ship.weapons.size() < 6:
		ship.weapons.append(ship.weapons[0].duplicate(true))
	b.api.version += 1
	_show(b, ship.id)
	var live: Ledger = b.hud.ledger
	var before := _state(b.api)
	_feed(b)
	live.layout()
	b.hud.weapon_hover.connect(b._on_weapon_hover)
	for i in 6:
		var event := InputEventMouseMotion.new()
		var row: Dictionary = _rows(live)[i]
		event.position = row.r.get_center()
		live._gui_input(event)
		expect(b._hover_gun == (-1 if ship.weapons[i].k == "flak" else i) and b.hud.dtip_gun.visible and b.hud.dtip_gun.spec == row.gun, "real arc and card %d" % i)
		var key := Ledger.KeyBindings.weapon_action(i)
		expect(_words("gun_key", live)[i] == str(i + 1) and row.arg == i, "key and action match row")
		b._on_battle_action(key)
		live.ensure_layout()
		if ship.weapons[i].k == "flak":
			expect(b.armed == -1 and row.act == "", "flak key and row cannot arm")
		else:
			expect(b.armed == i and row.act == "arm" and _words("armed", live).size() == 1, "key arms row %d" % i)
			b._on_battle_action(key)
			live.ensure_layout()
	expect(_state(b.api) == before, "hover and keys preserve battle state")


func _proof() -> void:
	var backdrop := ColorRect.new()
	backdrop.color = Color("#10151e")
	backdrop.size = Vector2(root.size)
	root.add_child(backdrop)
	root.move_child(backdrop, 0)
	led.size = Vector2(root.size)
	led.k = 1
	_lay(_six(), true)
	led.queue_redraw()
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	var crop := frame.get_region(Rect2i(led.weapons_r.grow(18)))
	print("D3 proof on ", RenderingServer.get_video_adapter_name())
	_check(Picture.save_png(crop, OS.get_environment("D3_RULER_PROOF"), "cloud direction check", true) == OK, "save proof")
	_item("PROOF", "ruler at 1:1")
