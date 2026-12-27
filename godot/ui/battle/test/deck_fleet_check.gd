extends SceneTree
## Issue 4800. Check the design rectangles without a scene, then the marks, hits and input of a live ledger.

const GUARD := preload("res://tools/ci/check_guard.gd")
const Ledger := preload("res://ui/battle/ledger.gd")
const Bar := preload("res://ui/battle/deck_bar.gd")
const Parts := preload("res://ui/battle/deck_parts.gd")
const Scale := preload("res://ui/ui_scale.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const Picture := preload("res://tools/picture_provenance.gd")
const Feed := preload("res://scenes/battle/test/deck_feed_check.gd")
const WINDOWS := [
	[1920, 1080, 0.90], [1920, 1080, 1.0], [1920, 1080, 1.15], [1920, 1080, 1.3],
	[1280, 720, 1.0], [1280, 720, 1.3], [2560, 1440, 1.0], [2560, 1440, 1.15], [2560, 1440, 1.3],
	[1280, 1024, 1.0], [1280, 1024, 1.15], [1280, 1024, 1.3], [1024, 768, 1.3],
	[1440, 900, 1.3], [3440, 1440, 1.0],
]
const CLASSES := ["Cruiser", "Battleship", "Destroyer", "Frigate"]
const CODES := ["V16_37", "V17_37", "H7_23", "I15_11"]

var ledger := Ledger.new()
var failures := 0
var passed := 0
var where := ""
var errors := Errors.new()


class Errors extends Logger:
	var lines: Array[String] = []

	func _log_error(_fn: String, file: String, line: int, code: String, reason: String, _notify: bool,
			type: int, _traces: Array[ScriptBacktrace]) -> void:
		if type != ERROR_TYPE_WARNING:
			lines.append("%s:%d %s" % [file, line, reason if reason != "" else code])


func _initialize() -> void:
	GUARD.arm(self, "deck_fleet_check")
	OS.add_logger(errors)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
	else:
		failures += 1
		if failures <= 12:
			print("FAIL ", where, " ", what)


## Gives each gun row of a fixture the spec the battle hands the deck (HudModel.gun_spec), from the row's own name, arc and reach.
## For the older HUD checks, whose rows were written before the ruler read one.
static func with_specs(guns: Array) -> Array:
	for gun: Dictionary in guns:
		var kind := str(gun.get("kind", "battery"))
		var reach := int(gun.get("range", 5))
		gun["spec"] = {"name": str(gun.get("name", "Gun")), "kind": kind, "arc": str(gun.get("arc", "T")), "shots": int(gun.get("shots", 1)),
			"dmg": int(gun.get("dmg", 6)), "range": reach, "best": maxi(1, reach - 2), "cd": 0, "pierce": 10, "plate": 0, "ion": 0.0,
			"burn": false, "acid": false, "stop": kind == "torp", "guard": 10 if kind == "flak" else 0}
	return guns


## The lightest pixel of a kit frame's face, the hardest ground for the pale words the deck writes on it.
static func lightest(frame: String) -> Color:
	var art := Kit.art_texture(frame, 1.0).get_image()
	var face := Color.BLACK
	var margin := Vector2i(Kit.ART_SPECS[frame].margins[0], Kit.ART_SPECS[frame].margins[1]) * int(Kit.ART_SCALE)
	for x in range(margin.x, art.get_width() - margin.x):
		for y in range(margin.y, art.get_height() - margin.y):
			var pixel := Color.WHITE.blend(art.get_pixel(x, y))
			if pixel.srgb_to_linear().get_luminance() > face.srgb_to_linear().get_luminance():
				face = pixel
	return face


## The one big round button that plays the plan: its mark, its hit and the words under it. Empty when the deck does not show it.
static func big_hex(led) -> Dictionary:
	var hexes: Array = led.marks.filter(func(m): return m.k == "order" and m.shape == &"hex" and is_equal_approx(m.at, 38.0 * led.k))
	if hexes.size() != 1 or hexes[0].hit < 0:
		return {}
	var hit: Dictionary = led.hits[hexes[0].hit]
	var seat := Rect2(hit.r).grow(6.0 * led.k)
	return {"mark": hexes[0], "hit": hit, "words": led.items.filter(func(it): return it.role == "deck_word" and seat.encloses(led.item_rect(it))).map(func(it): return it.t)}


func _roster(count: int, picked := 1) -> Array:
	var rows := []
	for i in count:
		rows.append({"id": "p%d" % i, "name": "Vigil %d" % i, "cls": CLASSES[i % 4], "code": CODES[i % 4],
			"status": "Up" if i == picked else "Ready", "sel": i == picked, "flag": i == 0, "done": false,
			"hp": 135 if i == picked else 198, "maxHp": 200, "shp": 30 if i == picked else 40,
			"shMax": 40, "burn": 0, "move": 4 if i == picked else 7, "mp": 9})
	if count >= 4:
		rows[2].merge({"burn": 2, "hp": 31, "shp": 0}, true)
		rows[3].merge({"done": true, "status": "Done", "hp": 50, "maxHp": 50}, true)
	return rows


func _run() -> void:
	root.size = Vector2i(1920, 1080)
	root.add_child(ledger)
	check(ledger.range_deck, "the range deck is the one the game uses")
	ledger.top = {"turn": "Your turn", "round": 3}
	ledger.info = {"foe_name": "Meridian Directorate", "foe_ships": 5}
	ledger.log_enabled = false
	if OS.get_cmdline_user_args().has("--proof"):
		await _proof()
	else:
		ledger.set_anchors_preset(Control.PRESET_TOP_LEFT)
		await _matrix()
		_states()
		_paging()
		_alternatives()
		await _battle()
	Scale.set_player(1.0)
	ledger.free()
	check(errors.lines.is_empty(), "engine errors %s" % [errors.lines.slice(0, 3)])
	print("deck_fleet_check: %s (%d passed, %d failures)" % ["PASS" if failures == 0 else "FAIL", passed, failures])
	quit(1 if failures else 0)


func _matrix() -> void:
	for entry: Array in WINDOWS:
		Scale.set_player(entry[2])
		var vs := Vector2(entry[0], entry[1])
		root.size = Vector2i(vs)
		ledger.size = vs
		ledger.k = Scale.k_for(vs)
		var band := Ledger.safe_band(vs, ledger.k)
		var room := Vector2(band.y - band.x, vs.y) / ledger.k
		var place := Transform2D(0.0, Vector2.ONE * ledger.k, 0.0, Vector2(band.x, 0))
		for count: int in [1, 4, 5, 10, 12, 24]:
			for guns: int in [1, 3, 4, 5, 6]:
				where = "%s x%d ships x%d guns" % [entry, count, guns]
				var plan := Bar.seats(room, count, guns)
				_geometry(plan, room, count, guns)
				ledger.rows = _roster(count, mini(count - 1, 1))
				if count > 4:
					ledger.rows[1].burn = 2
					ledger.rows[3].merge({"burn": 1, "hp": 120, "maxHp": 120}, true)
					ledger.rows[4].merge({"status": "Lost", "done": true}, true)
				ledger.ship = {"weapons": range(guns)}
				var before := [ledger.rows, ledger.ship, ledger.top, ledger.info].duplicate(true)
				ledger.layout()
				check(ledger.fleet_fit.shown == mini(count, plan.per_page), "visible count")
				for field: String in ["rail_r", "ship_r", "weapons_r", "orders_r", "end_r", "sheet_r"]:
					check(ledger.get(field).is_equal_approx(place * plan[field]), field)
				_live(plan.stacked)
				check(before == [ledger.rows, ledger.ship, ledger.top, ledger.info], "unmodified battle feed")
		ledger.queue_redraw()
		await process_frame
		await process_frame
		_ring_fit(entry)
	print("Matrix: ", WINDOWS.size(), " windows x 6 fleets x 5 gun counts")


func _bounds(points: PackedVector2Array) -> Rect2:
	var box := Rect2(points[0], Vector2.ZERO)
	for point in points:
		box = box.expand(point)
	return box


# Include the soft edge of each stroke on both the picked and the narrow tiles.
func _ring_fit(window: Array) -> void:
	for picked in [1, 2]:
		ledger.rows = _roster(4, picked)
		if picked == 2:
			ledger.rows[0].merge({"cls": "Carrier", "code": "V18_51"}, true)
			ledger.rows[2].merge({"cls": "Dreadnought", "code": "V1b_r_23"}, true)
			ledger.rows[3].code = ""   # chamfered fallback
		for pool in [40, 8, 0]:
			for row: Dictionary in ledger.rows:
				row.shp = pool
			ledger.layout()
			var tiles := _tiles()
			var hulls := _parts(Parts._paint)
			var rings := _parts(Parts.ring)
			where = "%s picked %d shield %d" % [window, picked, pool]
			check(rings.size() == 4 and hulls.size() == 4 and tiles.size() == 4, "four shielded tiles")
			for i in rings.size():
				var hollow: Dictionary = hulls[i].args[0].filter(func(p): return p.kind == "hollow")[0]
				var hull := _bounds(hollow.points)
				var args: Array = rings[i].args
				check(args[0].is_equal_approx(hull.get_center()), "ring centred on hull")
				check(args[1].is_equal_approx(Parts.ring_radii(hull.size, ledger.k)), "ring fits rendered hull")
				if i == picked:
					check(is_equal_approx(hull.size.x, 88 * ledger.k), "picked capital length")
				var inner: Rect2 = tiles[i].r.grow(-2.0 * ledger.k)
				var strokes := Parts.ring_marks.callv(args)
				var kind := "shard" if pool == 0 else ("crack" if pool == 8 else "lit")
				check(strokes.any(func(s): return s.kind == kind), "shield shows " + kind)
				for stroke: Dictionary in strokes:
					var ink := _bounds(stroke.points).grow(stroke.w * 0.5 + Parts.SOFT)
					check(inner.encloses(ink), "%s %s inside rim %s, ink %s" % [ledger.rows[i].cls, stroke.kind, inner, ink])


func _geometry(plan: Dictionary, room: Vector2, count: int, guns: int) -> void:
	var row := 48 if guns <= 3 else (44 if guns == 4 else 38)
	check(plan.stacked == (room.x < 1034 + 100 * mini(count, 4)), "stack threshold")
	check(plan.rail_r == plan.ship_r and plan.rail_r.size.y == 96, "strip height")
	check(plan.weapons_r.size == Vector2(486, 20 + guns * (row + 2)), "ruler height")
	check(plan.row_h == row and plan.dial_r == (row - 5) * 0.5, "row and dial")
	check(plan.orders_r.size == Vector2(234, 174) and plan.end_r.size == Vector2(206, 174), "fixed groups")
	check(plan.blockers == [plan.rail_r, plan.weapons_r, plan.orders_r, plan.end_r], "group blockers")
	check(is_equal_approx(plan.end_r.end.x, room.x - 18) and plan.rail_r.position.x == 18, "outer margins")
	check(is_equal_approx(plan.end_r.end.y, room.y - 14) and plan.end_r.end.y == plan.orders_r.end.y, "baseline")
	check(is_equal_approx(plan.orders_r.position.x - plan.weapons_r.end.x, 18.0)
		and is_equal_approx(plan.end_r.position.x - plan.orders_r.end.x, 18.0), "group spacing")
	if count == 4:
		check(plan.rail_r.size.x == 418, "four tiles")
	if count == 12 and room.x > 1400 and room.x < 2150 and is_equal_approx(room.x / room.y, 16.0 / 9.0):
		var capacities := {90: 10, 100: 8, 115: 6, 130: 4}
		check(plan.per_page == capacities[roundi(Scale.player * 100)], "16:9 page size")
	var top := room.y
	for a: Rect2 in plan.blockers:
		top = minf(top, a.position.y)
		check(Rect2(Vector2.ZERO, room).encloses(a), "group on screen")
		for b: Rect2 in plan.blockers:
			check(a == b or not a.intersects(b), "groups apart")
	check(plan.sheet_r.is_equal_approx(Rect2(0, top, room.x, room.y - top)), "camera band")


func _live(stacked: bool) -> void:
	var screen := Rect2(Vector2.ZERO, ledger.size)
	var groups := [ledger.rail_r, ledger.weapons_r, ledger.orders_r, ledger.end_r]
	check(ledger.deck_rects() == groups, "deck_rects")
	check(ledger.blockers == [ledger.turn_r, ledger.menu_r, ledger.foe_r] + groups, "unchanged corners and four groups only")
	for i in 3:
		var a: Rect2 = groups[i]
		var b: Rect2 = groups[i + 1]
		var gap := Vector2((a.end.x + b.position.x) * 0.5, a.end.y - ledger.px(20))
		if i == 0 and stacked:
			gap = Vector2(a.get_center().x, a.end.y + ledger.px(9))
		check(not ledger._has_point(gap), "gap %d passes board clicks" % i)
	for i in ledger.hits.size():
		var r: Rect2 = ledger.hits[i].r
		check(r.has_area() and screen.encloses(r) and ledger._has_point(r.get_center()), "reachable hit")
		for j in i:
			check(not r.intersects(ledger.hits[j].r), "hits apart")
	var tiles := _tiles()
	check(tiles.size() == ledger.fleet_fit.shown, "one hit per ship")
	for h: Dictionary in tiles:
		check(ledger.rail_r.grow(0.01).encloses(h.r), "entire tile on the rail")
	var ink: Array[Rect2] = []
	for item: Dictionary in ledger.items:
		var r := ledger.item_rect(item)
		check(item.size >= 17 and screen.encloses(r) and not item.t.contains("...") and not item.t.contains(char(8230)), "uncut " + item.t)
		if item.role.begins_with("fleet_"):
			ink.append(r)
			check((item.col.srgb_to_linear().get_luminance() + 0.05) / (Ledger.H5.DECK_BASE.srgb_to_linear().get_luminance() + 0.05) >= 4.5, "figure contrast")
	for mark: Dictionary in ledger.marks:
		if mark.k == "glyph" and ledger.rail_r.has_point(mark.r.get_center()):
			ink.append(mark.r)
		if mark.k == "part":
			check(mark.fn in [Parts.ring, Parts._paint] and mark.fn.get_bound_arguments_count() == 0, "static deck painter")
	for i in ink.size():
		check(ledger.rail_r.grow(0.01).encloses(ink[i]), "ship figures inside strip")
		var hit := ledger.hit_at(ink[i].get_center())
		check(hit >= 0 and ledger.hits[hit].r.grow(0.01).encloses(ink[i]), "figure inside its own hit")
		for j in i:
			check(not ink[i].grow(-0.01).intersects(ink[j]), "figures and glyphs apart")


func _tiles() -> Array:
	return ledger.hits.filter(func(h: Dictionary) -> bool: return str(h.arg).begins_with("p") and ledger.rail_r.has_point(h.r.get_center()))


func _words(role: String) -> Array:
	return ledger.items.filter(func(it: Dictionary) -> bool: return it.role == role).map(func(it: Dictionary) -> String: return it.t)


func _parts(fn: Callable) -> Array:
	return ledger.marks.filter(func(m: Dictionary) -> bool: return m.k == "part" and m.fn == fn)


func _states() -> void:
	where = "tile states"
	root.size = Vector2i(1920, 1080)
	ledger.size = Vector2(root.size)
	ledger.k = 1.0
	ledger.rows = _roster(4)
	ledger.ship = {"captain_data": {"full_name": "Mira", "trait_line": "Restores hull."}}
	ledger.detail_bb = "[b]Sections[/b]"
	ledger.layout()
	var tiles := _tiles()
	check(tiles[0].tip.begins_with("Flagship\nVigil 0") and tiles[0].tip.countn("flagship") == 1, "flagship leads hover")
	check(tiles[1].tip.ends_with(ledger.detail_bb + "\nCaptain Mira. Restores hull."), "picked hover")
	for i in 4:
		check(tiles[i].arg == ledger.rows[i].id and tiles[i].act == "pick" and tiles[i].r.size == Vector2(118 if i == 1 else 98, 96), "whole tile picks")
		check(tiles[i].r.position.x == (18 + 100 * i + (20 if i > 1 else 0)), "tile position")
	check(_words("fleet_hull") == ["198", "135", "31", "50"], "hull text")
	check(_words("fleet_move") == ["4"] and not ledger.items.any(func(it): return it.t == "9"), "moves only on the ship up")
	check(_words("fleet_flame") == ["2"] and ledger.items.any(func(it): return it.t == "31" and it.col == Ledger.DMG), "burning at 31/200")
	var glyphs := ledger.marks.filter(func(m): return m.k == "glyph" and ledger.rail_r.has_point(m.r.get_center()))
	check(glyphs.map(func(m): return m.id) == ["move", "flame", "check"], "only move, burn and acted tick")
	check(ledger.marks.any(func(m): return m.k == "rect" and m.col == Ledger.EMBER and is_equal_approx(m.r.size.y, 3.4) and tiles[1].r.encloses(m.r)), "ember underline")
	var hulls := _parts(Parts._paint)
	for i in 4:
		var pieces: Array = hulls[i].args[0]
		var solid: Dictionary = pieces.filter(func(p): return p.kind == "left")[0]
		check(solid.tex != null and solid.col == Kit.colour(&"edge_lit" if i == 3 else &"hull"), "real silhouette and tone")
		var hull: PackedVector2Array = pieces.filter(func(p): return p.kind == "hollow")[0].points
		check(is_equal_approx(hull[1].x - hull[0].x, [68, 88, 66, 54][i]), "class length")
		check(not pieces.any(func(p): return p.kind == "flag"), "no fifth mark")
		check(pieces.any(func(p): return p.kind == "gone_ink") == (i in [0, 1, 2]), "missing hull stripes")
	var rings := _parts(Parts.ring)
	check(rings.map(func(m): return m.args[2]) == [1.0, 0.75, 0.0, 1.0], "shield pool share")
	check(Parts.ring_marks.callv(rings[2].args).all(func(m): return m.kind == "shard") and Parts.ring_marks.callv(rings[2].args).size() == 8, "broken shield shards")
	ledger.rows[0].merge({"status": "Lost", "done": true, "hp": 0}, true)
	ledger.rows[1].merge({"sel": false, "status": "Acting", "move": 0}, true)
	ledger.rows[2].merge({"code": "B16_23", "fac": "chorus", "shMax": 0}, true)
	ledger.rows[3].merge({"code": "D21_23", "fac": "eclipse", "shMax": 0}, true)
	ledger.layout()
	check(_tiles().map(func(h): return h.r) == tiles.map(func(h): return h.r), "Lost keeps every sibling in place")
	check(_tiles()[0].act == "" and _words("fleet_lost") == ["Lost"], "Lost stays unpickable")
	check(_parts(Parts._paint)[0].args[0].all(func(p): return p.kind in ["edge", "hollow"]), "lost hull is hollow")
	check(_parts(Parts.ring).size() == 1 and tiles[1].r.has_point(_parts(Parts.ring)[0].args[0]), "no ring or shards on Lost, Chorus or Eclipse")
	check(Parts.ring_state(0, 0) == &"none" and Parts.ring_state(0, 40) == &"broken", "shieldless differs from broken")
	check(_words("fleet_move") == ["0"], "acting ship at zero")
	ledger.rows[2].merge({"cls": "Wing", "code": "", "status": "Ready"}, true)
	ledger.rows[3].merge({"cls": "Reserve", "code": "missing", "status": "Reserve"}, true)
	ledger.layout()
	check(_tiles().size() == 4 and _parts(Parts._paint)[2].args[0][0].points.size() == 8, "wing and reserve use chamfered fallback")


func _press(button: MouseButton, point: Vector2) -> void:
	var event := InputEventMouseButton.new()
	event.position = point
	event.button_index = button
	event.pressed = true
	ledger._gui_input(event)
	ledger.ensure_layout()


func _paging() -> void:
	where = "paging"
	ledger.k = 1.3
	ledger.fleet_collapsed = true   # a saved choice on the old rail
	ledger.rows = _roster(12, 0)
	ledger.layout()
	check(ledger.fleet_fit == {"page": 0, "pages": 3, "shown": 4, "total": 12}, "page one")
	var next: Dictionary = ledger.hits.filter(func(h): return h.act == "fleet_page" and h.arg == 1)[0]
	_press(MOUSE_BUTTON_LEFT, next.r.get_center())
	check(ledger.fleet_page == 1 and _tiles()[0].arg == "p4", "arrow visits page two")
	_press(MOUSE_BUTTON_WHEEL_DOWN, ledger.rail_r.get_center())
	check(ledger.fleet_page == 2 and _tiles()[-1].arg == "p11", "wheel visits last page")
	_press(MOUSE_BUTTON_WHEEL_DOWN, ledger.rail_r.get_center())
	check(ledger.fleet_page == 2, "last page clamps")
	ledger.rows = _roster(12, 5)
	ledger.layout()
	check(ledger.fleet_page == 1 and _tiles()[1].arg == "p5", "new pick brings page two back")
	var old := _tiles().map(func(h): return h.r)
	ledger.rows[5].merge({"sel": false, "status": "Lost", "hp": 0, "done": true}, true)
	ledger.layout()
	check(ledger.fleet_page == 1 and _tiles().map(func(h): return h.r) == old, "dead pick keeps its place on page two")
	check(_words("fleet_move").is_empty() and _words("fleet_lost") == ["Lost"], "no stale moves")
	ledger.rows = _roster(12, 9)
	ledger.layout()
	check(ledger.fleet_page == 2, "next selection follows the loss")
	ledger.k = 1.0
	ledger.layout()
	check(ledger.fleet_page == 1 and _tiles()[1].arg == "p9", "resize follows the pick")
	ledger.rows = _roster(4)
	ledger.layout()
	check(ledger.fleet_page == 0 and _tiles().size() == 4, "shrunken roster clamps")


func _alternatives() -> void:
	where = "enemy, playback and skill picker"
	ledger.phase = {"kind": "enemy", "actor": {"name": "Picket", "cls": "Frigate"}}
	ledger.layout()
	check(ledger.rail_r.has_area() and _tiles().all(func(h): return h.act == ""), "enemy turn shows fleet and blocks picks")
	check(not ledger.end_r.has_area() and not ledger.weapons_r.has_area() and _words("fleet_move").is_empty(), "enemy hides actions")
	check(not ledger.orders_r.intersects(ledger.rail_r) and _words("enemy_actor_heading").size() == 1, "enemy card stands alone")
	ledger.phase = {}
	ledger.playing = true
	ledger.layout()
	check(not ledger.rail_r.has_area() and _tiles().is_empty() and _parts(Parts._paint).is_empty(), "deck steps aside during player playback")
	ledger.playing = false
	ledger.ask = {"kind": "skill_target", "n": "Repair", "q": "Pick a ship."}
	ledger.layout()
	check(not ledger.foe_r.has_area() and not ledger.end_r.has_area() and _parts(Parts.ring).is_empty(), "picker before deck")
	for row in ledger.rows:
		check(ledger.items.any(func(it): return it.t == row.name), "ally name " + row.name)
	ledger.ask = {}
	ledger.rows = []
	ledger.layout()
	check(not ledger.rail_r.has_area() and ledger.fleet_fit.total == 0, "empty roster")


# Feed.Bare keeps the game's real battle and HUD but needs no 3D ship models.
func _battle() -> void:
	where = "live battle"
	var b := Feed.Bare.new()
	b.api = Feed.API.new()
	check(b.api.load_rules() == "", "load rules")
	b.api.new_battle_scenario({"seed": 4774, "sector": 1, "admiral": "vex", "fac": "meridian",
		"fleet": ["cathedral", "i_song", "h_interdictor"], "enemies": ["h_vanguard"],
		"obj": "rout", "shape": "open", "map": "open", "dep": "line", "kind": "battle", "rounds": 12})
	b.api.take_events()
	b.TBL = b._api_tables()
	b.PACE = b.TBL["PACE"]
	b.danger_on = false
	b.threat_on = false
	b.tips_off = true
	b.opening = true
	b.hud = Feed.Hud.new()
	b.sfx = Feed.Sfx.new()
	b.board = Feed.Battle.Board.new()
	b.cam = Feed.Battle.CamRig.new()
	for part: Node in [b.hud, b.board, b.cam]:
		b.add_child(part)
	root.add_child(b)
	b.plog = Feed.PlayLog.new()
	b._sync(b.api.view())
	b._hand_over()
	while b.busy or b.thinking or b._threat_busy or not b.batches.is_empty() or not b._threat_inputs.is_empty():
		await process_frame
	var live: Ledger = b.hud.ledger
	var before := JSON.stringify([b.api.view(), b.api.version, b.api.R.rng.rng_s, b.api.R.events])
	live.layout()
	check(live.fleet_fit.shown == 3 and b._can_act(), "three ships from the battle")
	var picks := []
	live.act.connect(func(action: String, id): picks.append([action, id]))
	for h in live.hits:
		if h.act != "pick":
			continue
		var motion := InputEventMouseMotion.new()
		motion.position = h.r.get_center()
		live._gui_input(motion)
		var press := InputEventMouseButton.new()
		press.button_index = MOUSE_BUTTON_LEFT
		press.pressed = true
		press.position = motion.position
		live._gui_input(press)
	check(picks == live.rows.map(func(row): return ["pick", row.id]), "each tile sends the right id")
	check(before == JSON.stringify([b.api.view(), b.api.version, b.api.R.rng.rng_s, b.api.R.events]), "no battle mutation")
	b.sfx.free()
	b.free()


# Optional 1:1 proof. Use the same ledger draw calls twice, first with a broken pool, then with no pool.
func _proof() -> void:
	var result := Image.create(454, 246, false, Image.FORMAT_RGBA8)
	result.fill(Color("#10151e"))
	var backdrop := ColorRect.new()
	backdrop.color = Color("#10151e")
	backdrop.size = Vector2(root.size)
	root.add_child(backdrop)
	root.move_child(backdrop, 0)
	for i in 2:
		ledger.rows = _roster(4)
		ledger.rows[0].maxHp = 198
		if i == 1:
			ledger.rows[0].merge({"status": "Lost", "done": true, "hp": 0}, true)
			ledger.rows[1].shp = 8
			ledger.rows[2].merge({"fac": "chorus", "code": "B16_23", "shMax": 0, "burn": 0, "hp": 200}, true)
			ledger.rows[3].merge({"fac": "eclipse", "code": "D21_23", "shMax": 0, "done": false, "status": "Ready"}, true)
		ledger.mark()
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		frame.convert(Image.FORMAT_RGBA8)
		result.blit_rect(frame, Rect2i(ledger.rail_r), Vector2i(18, 18 + 114 * i))
	print("D2 proof on ", RenderingServer.get_video_adapter_name())
	check(Picture.save_png(result, OS.get_environment("D2_FLEET_PROOF"), "cloud direction check", true) == OK, "save proof")
