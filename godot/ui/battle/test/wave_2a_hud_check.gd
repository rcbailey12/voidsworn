extends SceneTree
## Issue 3999. Exercise the projected instruments against the live rules without playing a turn.
const Battle := preload("res://scenes/battle/battle.gd")
const Board := preload("res://render/board.gd")
const API := preload("res://rules/battle_api.gd")
const HUD := preload("res://ui/battle/hud.gd")
const Scale := preload("res://ui/ui_scale.gd")
const Caches := preload("res://render/static_caches.gd")

var failures := 0
var b := Battle.new()


func _init() -> void:
	_run.call_deferred()


func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		printerr("FAIL: ", message)


func _threat(ship: Dictionary) -> void:
	var pose := {"q": 3, "r": 6, "f": 0}
	b._danger = {"2,6": 1, "3,6": 1, "4,6": 2}
	b._danger_attackers = {"2,6": ["a"], "3,6": ["a"], "4,6": ["a", "b"]}
	b._threat_cache = {"3,6": 1, "4,6": 10000}
	check(b._exposure(ship, pose).is_empty(), "no zero while map is unavailable")
	b._threat_version = b.api.version
	var one := b._exposure(ship, pose)
	check(one.get("text") == "1 in reach · was 1" and one.sources == ["a"] and not one.extreme, "single cell")
	var large := ship.duplicate()
	large.two_hex = true
	large.foot = b.api.R.footAt(2, 6, 0)
	var two := b._exposure(large, pose)
	check(two.get("text") == "2 in reach · was 1" and two.sources == ["a", "b"] and two.extreme,
		"new bow adds one attacker, never counts the shared gun twice")
	check(two.at.is_equal_approx(b.board.hex_world(3, 6, 0.6).lerp(b.board.hex_world(4, 6, 0.6), 0.5)), "centred on both cells")
	pose.f = 1
	check(b._exposure(large, pose).sources == ["a"], "turning removes bow exposure")
	pose.q = 9
	check(b._exposure(ship, pose).text == "0 in reach · was 1", "known safe cell")
	b._threat_busy = true
	check(b._exposure(large, pose).is_empty(), "no transient number during publish")
	b._threat_busy = false
	b._threat_version -= 1
	check(b._exposure(ship, pose).is_empty(), "no stale map")


func _snapshot() -> PackedByteArray:
	return var_to_bytes([b.api.R.B, b.api.R.RUN, b.api.R.META, b.api.R.rng.rng_s, b.api.version])


func _readable(card, tag: String) -> void:
	var rects: Array[Rect2] = []
	for it in card.items:
		var r := Rect2(it.x, it.y, it.w, it.h)
		check(it.size >= 17 and Rect2(Vector2.ZERO, card.pinned_card.size).encloses(r), tag + " floor/fit: " + it.t)
		var a: float = it.col.srgb_to_linear().get_luminance()
		var z: float = it.bg.srgb_to_linear().get_luminance()
		check((maxf(a, z) + 0.05) / (minf(a, z) + 0.05) >= 4.5, tag + " contrast: " + it.t)
		check(not rects.any(func(other): return other.intersects(r.grow(-1))), tag + " overlap: " + it.t)
		rects.append(r)
	for bar in card.forecast_bars:
		check(not rects.any(func(r): return r.intersects(bar.track)), tag + " bar clearance")
		check(bar.pin >= bar.track.position.x and bar.pin <= bar.end and bar.end <= bar.track.end.x, tag + " pin")
	for mark in card._marks:
		check(not rects.any(func(r): return r.intersects(Rect2(mark.center, Vector2.ZERO).grow(card.px(8)))), tag + " shape clearance")


func _layout(data: Dictionary, plan: Dictionary, panel: Dictionary, preview: Dictionary, scale: float) -> void:
	Scale.set_player(scale)
	var h := HUD.new()
	root.add_child(h)
	b.hud = h
	h.set_top(1, "Your turn", "", "End ship (Space)", true, false, false)
	h.set_panel(panel)
	h.set_card(plan)
	h.set_target(data)
	for compact in [false, true]:
		var tag := "%.2f %s" % [scale, compact]
		h.set_deck_collapsed(compact)
		h.ledger.ensure_layout()
		h.pin_target(data, Vector2(1100, 460), Rect2(1050, 420, 100, 80))
		var tag_data := {"at": Vector2(810, 490), "points": PackedVector2Array([Vector2(1110, 400)]),
			"text": "2 in reach · was 1", "extreme": true}
		h.set_instruments(Rect2(), tag_data, h.label_blockers())
		h.update_target_card_anchors(Vector2(1100, 460), Vector2.INF, Rect2(1050, 420, 100, 80))
		var card = h.target_card
		check(card._breach_mask() != null, tag + " authored hatch")
		_readable(card, tag)
		check(not h.ledger.blockers.any(func(r): return r.intersects(card.pinned_rect())), tag + " clear of deck")
		check(card.forecast_bars.size() == 2 and card.forecast_bars[0].after == maxf(0, data.shp - roundi(preview.shield))
			and card.forecast_bars[1].after == maxf(0, data.hp - roundi(preview.hull)), tag + " endpoints from rules")
		check(card._marks.size() == 2 and card._marks[0].shape == card.effect_mark(preview.shield, preview.hull)
			and card._marks[1].shape == card.effect_mark(preview.hull, preview.shield), tag + " marks from damage split")
		check(card.items.any(func(it): return it.role == "returns_fire"), tag + " return row")
		check(card.items.any(func(it): return it.t == "Expected volley: %d dmg" % (data.exp_hull + data.exp_shields)), tag + " volley total")
		check(card.effect_mark(0, 4) == "X" and card.effect_mark(1, 4) == "triangle" and card.effect_mark(4, 1) == "O", "effect legend")
		var words: Array = h.ledger.items.map(func(it): return it.t)
		for word in [plan.summary, "Ends movement", "Enter", "Bksp"]:
			check(words.has(word), tag + " missing " + word)
		for it in h.ledger.items:
			if it.role not in ["plan_summary", "fire_cue"]:
				continue
			var r: Rect2 = h.ledger.item_rect(it)
			check(it.size >= 17 and h.ledger.orders_r.encloses(r), tag + " plan fit")
			check(not h.ledger.items.any(func(o): return o != it and h.ledger.item_rect(o).intersects(r.grow(-1))), tag + " plan overlap")
		var rows: Array = h.ledger.hits.filter(func(hit): return hit.act == "arm")
		check(rows.size() == 2 and h.ledger.weapon_at(rows[1].r.get_center()).get("i") == 1, tag + " hover second row")
		h.set_instruments(Rect2(), tag_data, h.label_blockers())
		check(h._tag_rect.has_area() and not h.hud_blockers().any(func(r): return r.intersects(h._tag_rect)), tag + " tag clearance")
	var lethal := data.duplicate(true)
	lethal.exp_shields = 999
	lethal.exp_hull = 999
	lethal.returns_fire = {}
	h.pin_target(lethal, Vector2(1100, 460))
	var words := h.target_card.items.map(func(it): return it.t)
	check(words.has("Possible break · 0") and words.has("Expected DESTROYED · 0") and not words.has("RETURNS FIRE"), "qualified zero outcomes")
	check(h.target_card.forecast_bars.all(func(bar): return bar.pin == bar.track.position.x), "zero pins clamp")
	h.set_phase("enemy", "", 0.5, {"id": "actor"})
	check(h.enemy_actor_id() == "actor", "actor source")
	h.set_phase("player", "")
	check(h.enemy_actor_id().is_empty(), "actor cleared")
	h.free()


func _range_edges() -> void:
	# Compare cell centres against the connected stroke, including the range-7
	# corners where the unfocused overview circle admits some range-8 cells.
	for arc in Battle.ARC_SPAN:
		var span: Array = Battle.ARC_SPAN[arc]
		var edge := b._focused_edge(7, false, span)
		var key := Vector4(7, 0, span[0], span[1])
		var cells: PackedVector2Array = b._reach_edges[key]
		var links: PackedInt32Array = b._cell_links(key, cells)
		var polygon := PackedVector2Array()
		var index := 0
		for i in cells.size() / 3:
			polygon.append(cells[index * 3])
			index = links[index * 2 + 1]
		check(index == 0, "closed focused outline")
		var source := {"q": 0, "r": 0, "facing": 0}
		for q in range(-9, 10):
			for r in range(-9, 10):
				if q == 0 and r == 0:
					continue
				var cell := {"q": q, "r": r}
				var point: Vector3 = b.board.hex_world(q, r) - b.board.hex_world(0, 0)
				var legal: bool = b.api.R.hdist(source, cell) <= 7 and b.api.R.inArc(source, cell, arc)
				check(Geometry2D.is_point_in_polygon(Vector2(point.x, point.z), polygon) == legal,
					"%s bearing and range at %d,%d" % [arc, q, r])
		edge.free()


func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.size = Vector2i(1920, 1080)
	await process_frame
	b.api = API.new()
	check(b.api.load_rules() == "", "load rules")
	b.api.new_battle_scenario("s1", 1001)
	b.TBL = b._api_tables()
	b.hud = HUD.new()
	root.add_child(b.hud)
	b.board = Board.new()
	b.add_child(b.board)
	var ship: Dictionary = b.api.R.alive("player")[1]
	var foe: Dictionary = b.api.R.alive("enemy")[0]
	ship.merge({"q": 2, "r": 6, "facing": 0}, true)
	foe.merge({"q": 5, "r": 6, "facing": 3, "shp": 9, "shMax": 9}, true)
	b.api.R.syncShields(foe)
	b.api.R.B.terrain.clear()
	var gun: Dictionary = ship.weapons[0].duplicate(true)
	gun.merge({"arc": "F", "r": 2, "dmg": 15, "shots": 2, "acc": 80}, true)
	ship.weapons = [gun, gun.duplicate()]
	ship.weapons[1].arc = "P"
	foe.weapons = [gun.duplicate()]
	b.sel = ship.id
	b.target = foe.id
	b.V = b.api.view()
	b._index_view()
	check(b._target_info().returns_fire.is_empty(), "no return row without a ghost")
	b.plan = {"q": 3, "r": 6, "f": 0, "cost": 1, "move_hexes": 1}
	b.plan_k = "3,6"
	b.tips_off = true
	_threat(b.VU[ship.id])
	check(b._ship_verb(b.VU[foe.id], true) == "Aim", "aim before pick")
	b.aims = [{"tid": foe.id, "guns": [0]}]
	b.plan_steps = [{}]
	var before := _snapshot()
	var src: Dictionary = b.api.R.stateView(ship, b.plan)
	var expected: Dictionary = b.api.R.previewVolley(src, [0], foe)[0]
	var data := b._target_info()
	var reply: Dictionary = b.api.R.previewVolley(foe, [0], src)[0]
	check(data.returns_fire.get("hit") == int(reply.hit) and not b.api.R.inReach(foe, foe.weapons[0], ship), "return shot only reaches ghost")
	check(b._ship_verb(b.VU[foe.id], true) == "Pin", "reopen aim without firing")
	var turned := foe.duplicate()
	turned.facing = 0
	check(b._return_fire(turned, src).is_empty(), "off bearing")
	var plan := b._card_info()
	var saved_move = b.VU[ship.id].moveLeft
	b.VU[ship.id].moveLeft = 0
	check(b._card_info().cue == "Can't undo fire", "no movement left")
	b.VU[ship.id].moveLeft = saved_move
	var panel := b._panel_info()
	b.hud.free()
	check(plan.summary == "Move 1 + 1 gun" and plan.cue == "Ends movement", "action summary")
	for scale in [0.9, 1.0, 1.1, 1.2, 1.3]:
		_layout(data, plan, panel, expected, scale)
	var host := Node3D.new()
	b.add_child(host)
	b.views[ship.id] = host
	b.ghost = Node3D.new()
	b.add_child(b.ghost)
	b._fan_hover = 1
	b._show_fans()
	check(b.fan_root.get_parent() == b.ghost and b.fan_root.get_child_count() == 1, "one cone on ghost")
	b._fan_hover = -1
	b._show_fans()
	check(b.fan_root.get_child_count() == 2, "hover exit restores arcs")
	_range_edges()
	check(before == _snapshot(), "planning, pinning, hovering and resizing preserve battle, run, meta, RNG and version")
	ship.fac = "ithar"
	check(b._card_info().cue == "", "Glasswright post-fire move")
	b.aims.clear()
	b.target = ""
	check(b._card_info().cue == "", "move alone")
	Scale.set_player(1.0)
	b.free()
	Caches.clear_all()
	print("Wave 2A HUD: %d failures" % failures)
	quit(1 if failures else 0)
