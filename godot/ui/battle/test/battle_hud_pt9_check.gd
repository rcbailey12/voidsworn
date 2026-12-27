extends SceneTree
## Issue 4457 (PT9 slice 4a-1b, Playtest 9 notes 007, 009 and 013): the battle HUD's fold and its visual target card.
##   1. Every tile of the fleet strip picks its ship and names it on hover (issue 4830). The old deck stays in the code until D6: its
##      YOUR FLEET folds to one row of ship pips from its header button and opens again exactly as it was, every pip picks its ship
##      and names it on hover, and a skill's ally picker always shows the whole rail.
##   2. A gun's status words are Barlow and its figures Azeret Mono.
##   3. The target card draws the shield as an arc over the ship and the hull as a bar under it, both with the volley's part
##      marked, tints each section by its condition (issue 4630) and leads the volley and the return fire with an icon. No
##      word on it is in the number face, and it covers no panel at any size.
##   4. The board's RELAY name is set in Big Shoulders Display.
## Run: godot --headless --path godot --script res://ui/battle/test/battle_hud_pt9_check.gd

const Guard := preload("res://tools/ci/check_guard.gd")
const HUD := preload("res://ui/battle/hud.gd")
const Board := preload("res://render/board.gd")
const UiScale := preload("res://ui/ui_scale.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const H5 := preload("res://ui/theme/h5_theme.gd")
const Deck := preload("res://ui/battle/test/deck_fleet_check.gd")

const WINDOWS := [[Vector2i(1920, 1080), 1.0], [Vector2i(1920, 1080), 1.15], [Vector2i(1920, 1080), 1.3], [Vector2i(2560, 1440), 1.0],
	[Vector2i(2560, 1440), 1.3], [Vector2i(1280, 720), 1.0], [Vector2i(1280, 720), 1.3], [Vector2i(1280, 1024), 1.3],
	[Vector2i(1440, 900), 1.3], [Vector2i(1024, 768), 1.3]]

class StubRules extends RefCounted:
	var v := {}
	func view() -> Dictionary:
		return v

var forms := {}   # the card forms seen: "wide" or "stacked", with the regen tag in the name's row or on its own (a wide card has the room)
var fails := 0
var passed := 0


func _init() -> void:
	Guard.arm(self, "battle_hud_pt9_check", 120.0)
	_run.call_deferred()


func check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
	else:
		fails += 1
		print("FAIL: " + what)


func _frames(n := 2) -> void:
	for _i in n:
		await process_frame


func _run() -> void:
	for window: Array in WINDOWS:
		root.size = window[0]
		UiScale.set_player(window[1])
		var h := HUD.new()
		root.add_child(h)
		await _frames()
		var tag := "%dx%d at %.2f" % [window[0].x, window[0].y, window[1]]
		_check_strip(h, tag)
		_check_status_fonts(h, tag)
		await _check_card(h, tag)
		await _check_longest(h, tag)
		await _check_short(h, tag)
		h.ledger.range_deck = false   # the old deck, until D6
		tag += ", old deck"
		_check_fold(h, tag)
		_check_status_fonts(h, tag)
		for folded: bool in [false, true]:
			h.ledger.fleet_collapsed = folded
			for small: bool in [false, true]:
				h.set_deck_collapsed(small)
				var at := "%s, %s deck%s" % [tag, "icon" if small else "full", ", fleet folded" if folded else ""]
				await _check_card(h, at)
				await _check_longest(h, at)
				await _check_short(h, at)
		h.queue_free()
		await _frames()
	UiScale.set_player(1.0)
	check(["wide", "stacked", "stacked, tag row"].all(func(f: String) -> bool: return forms.has(f)), "the pin was checked on the wide and the stacked card, with and without the tag's own row (%s)" % [forms.keys()])
	_check_relay()
	print("battle_hud_pt9_check: %d passed, %d failed" % [passed, fails])
	quit(1 if fails > 0 else 0)


func _roster(n: int) -> Array:
	var out := []
	for i in n:
		var lost := i == 2
		out.append({"id": "p%d" % i, "name": "Noon Kept %d" % i, "cls": "Picket", "code": "C14s_23", "hp": 0 if lost else 56 - i, "maxHp": 56, "shMax": 55, "shp": 43,
			"status": "Lost" if lost else ("Done" if i == 1 else "Up"), "sel": i == 0, "done": i in [1, 2], "flag": i == 0, "new": false, "danger": 0})
	return out


func _guns() -> Array:
	var out := []
	for why in ["offline", "reloading 2", "fired", "out of range", "line blocked"]:
		out.append({"i": out.size(), "name": "Sear lance %d" % out.size(), "arc": "F", "hit": -1, "kind": "lance", "range": 5, "distance": 4, "why": why, "ready": false,
			"dmg": 0, "cost": "CD 2", "desc": "x"})
	return Deck.with_specs(out)


func _feed(h: HUD, ships: int, guns: Array) -> void:
	h.set_info({"foe_name": "the Glasswrights", "foe_ships": 4, "heat": 3})
	h.set_top(1, "Your turn (3 ready)", "Objective: break their fleet", "End ship (Space)", true, false, false, "Win: x")
	h.set_roster(_roster(ships))
	h.set_panel({"name": "Noon Kept 0", "cls": "Eclipse cruiser", "side": "player", "flag": true, "hp": 56, "maxHp": 56, "sh": [12, 15, 20, 11], "shMax": 80, "shp": 73,
		"code": "C14s_23", "sections": _sections(), "stats": "", "captain": "", "move": [1, 4], "arm": 20, "turns": 1, "tag": "ACTING", "danger": 1,
		"flags": "", "weapons": guns, "orders": [{"text": "Brace (B)", "act": "brace", "on": true, "tip": "x"},
			{"text": "Turn left (Q)", "act": "rotl", "on": true}, {"text": "Turn right (E)", "act": "rotr", "on": true}]})
	h.set_target({})
	h.set_card({"name": "Noon Kept 0", "cls": "x", "flag": true, "tag": "ACTING", "more": "", "steps": [], "hint": "x", "say": "x", "planned": true, "aim": false,
		"teach": false, "buttons": [{"text": "Fire 2 guns (Enter)", "act": "confirm", "on": true, "primary": true}, {"text": "Clear plan (Esc)", "act": "cancel", "on": true},
			{"text": "Next ship (Tab)", "act": "next", "on": true, "big": true}, {"text": "End ship (Space)", "act": "end", "on": true, "big": true}]})
	h.set_phase("player", "", -1.0, {})
	h.ledger.ensure_layout()


func _sections() -> Array:
	return [{"label": "PROW", "fraction": 1.0, "lost": false, "hp": 17, "max": 17}, {"label": "MID", "fraction": 0.5, "lost": false, "hp": 20, "max": 40},
		{"label": "ENG", "fraction": 0.0, "lost": true, "hp": 0, "max": 14}]


func _click(L, at: Vector2) -> void:
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = at
	L._gui_input(press)
	L.ensure_layout()


func _hits(L, act: String) -> Array:
	return L.hits.filter(func(x): return str(x.act) == act)


func _rects(items: Array) -> Array:
	return items.map(func(it): return Rect2(it.x, it.y, it.w, it.h))


func _overlaps(rects: Array) -> int:
	var n := 0
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			n += int(rects[i].grow(-1.0).intersects(rects[j].grow(-1.0)))
	return n


# Words set in the number face: any two letters in a row.
func _mono_words(items: Array) -> Array:
	var word := RegEx.create_from_string("[A-Za-z]{2}")
	return items.filter(func(it): return str(it.face) == "AzeretMono" and word.search(str(it.t)) != null).map(func(it): return str(it.t))


# Every ship on every page of the strip: its tile picks it and its hover names it. A saved fold changes nothing here.
func _check_strip(h: HUD, tag: String) -> void:
	var L = h.ledger
	var picked := []
	var note := func(what: String, arg: Variant) -> void:
		if what == "pick":
			picked.append(arg)
	L.act.connect(note)
	for ships: int in [1, 3, 6, 20]:
		var at := "%s, %d ships" % [tag, ships]
		_feed(h, ships, [])
		var strip: Rect2 = L.rail_r
		L.fleet_collapsed = true
		L.mark()
		L.ensure_layout()
		check(L.rail_r == strip and L.fleet_pips.is_empty() and _hits(L, "fleet_collapse").is_empty() and not L.items.any(func(it): return it.t == "YOUR FLEET"),
			at + ": the strip has no title and no fold, whatever was saved")
		L.fleet_collapsed = false
		check(L.blockers.has(strip), at + ": the strip keeps its clicks")
		var seen := {}
		for page in int(L.fleet_fit.pages):
			L.fleet_page = page
			L.mark()
			L.ensure_layout()
			for hit: Dictionary in L.hits.filter(func(x): return str(x.arg).begins_with("p") and strip.grow(1.0).encloses(x.r)):
				picked.clear()
				var i := str(hit.arg).to_int()
				_click(L, Rect2(hit.r).get_center())
				seen[i] = picked == ([] if i == 2 else ["p%d" % i]) and ("Noon Kept %d" % i) in Array(str(hit.tip).split("\n")).slice(0, 2)
		check(seen.size() == ships and not seen.values().has(false), "%s: every tile picks and names its ship (%s)" % [at, seen])
	L.fleet_page = 0
	L.act.disconnect(note)


func _check_fold(h: HUD, tag: String) -> void:
	var L = h.ledger
	var picked := []
	var note := func(what: String, arg: Variant) -> void:
		if what == "pick":
			picked.append(arg)
	L.act.connect(note)
	for ships: int in [1, 3, 6, 20]:
		var at := "%s, %d ships" % [tag, ships]
		_feed(h, ships, [])
		var open_r: Rect2 = L.rail_r
		var open_words: Array = L.items.map(func(it): return [it.t, it.x, it.y])
		var open_picks := _hits(L, "pick").size()
		var rail_words: Array = L.items.filter(func(it): return open_r.has_point(Vector2(it.x, it.y)))
		var head := _fold_head(L)
		check(head[2] == "expand", at + ": the open rail's chevron points up, the way it folds (%s)" % head[2])
		check(not L.fleet_collapsed and _hits(L, "fleet_collapse").size() == 1 and _overlaps(_rects(rail_words)) == 0
			and not _rects(rail_words).any(func(r): return r.intersects(_hits(L, "fleet_collapse")[0].r)), at + ": the open rail has one fold button, clear of its words")
		_click(L, Rect2(_hits(L, "fleet_collapse")[0].r).get_center())
		var strip: Rect2 = L.rail_r
		var shut := _fold_head(L)
		check(shut[2] == "collapse", at + ": the folded rail's chevron points down, the way it opens (%s)" % shut[2])
		check(shut.slice(0, 2) == head.slice(0, 2), "%s: the title and the button stay put (%s, %s)" % [at, head, shut])
		check(L.fleet_collapsed and strip.position == open_r.position and strip.size.x == open_r.size.x and strip.size.y <= 50.0 * h.k
			and (ships < 3 or strip.size.y < open_r.size.y * 0.4), "%s: a click folds the rail to one row (%s from %s)" % [at, strip.size, open_r.size])
		check(L.items.any(func(it): return it.t == "YOUR FLEET" and strip.encloses(L.item_rect(it))) and L.fleet_pips.size() == ships
			and L.fleet_pips.all(func(p): return strip.encloses(p) and p.size.x >= 2.0) and _overlaps(L.fleet_pips) == 0
			and not L.fleet_pips.any(func(p): return p.intersects(_hits(L, "fleet_collapse")[0].r)), at + ": the strip names itself and shows a pip a ship")
		check(L.blockers.has(strip) and (ships < 3 or L._has_point(strip.get_center()) and not L._has_point(Vector2(strip.get_center().x, open_r.end.y - 4.0))),
			at + ": the strip keeps clicks and the board under the old rail is free")
		for i in ships:
			picked.clear()
			var tip := str(L.hits[L.hit_at(L.fleet_pips[i].get_center())].tip)
			_click(L, L.fleet_pips[i].get_center())
			check(picked == ([] if i == 2 else ["p%d" % i]) and tip.begins_with("Noon Kept %d\n" % i), "%s: pip %d picks and names its ship (%s)" % [at, i, picked])
		_click(L, Rect2(_hits(L, "fleet_collapse")[0].r).get_center())
		check(not L.fleet_collapsed and L.rail_r == open_r and L.items.map(func(it): return [it.t, it.x, it.y]) == open_words and _hits(L, "pick").size() == open_picks
			and L.fleet_pips.is_empty(), at + ": a second click restores the full cards")
	L.fleet_collapsed = true
	L.reset_encounter()
	check(L.fleet_collapsed, tag + ": the next battle keeps the fold")
	_feed(h, 3, [])
	L.ask = {"kind": "skill_target", "text": "Pick a ship"}
	L.mark()
	L.ensure_layout()
	check(L.fleet_pips.is_empty() and _hits(L, "fleet_collapse").is_empty() and L.items.any(func(it): return it.t == "Noon Kept 0"), tag + ": a skill's ally picker shows the whole rail")
	L.ask = {}
	L.fleet_collapsed = false
	L.act.disconnect(note)


# Where the rail's title and its fold button stand, and the button's glyph.
func _fold_head(L) -> Array:
	var button := Rect2(_hits(L, "fleet_collapse")[0].r)
	var title: Dictionary = L.items.filter(func(it): return it.t == "YOUR FLEET")[0]
	var glyph: Array = L.marks.filter(func(m): return m.k == "glyph" and button.encloses(m.r))
	return [L.item_rect(title), button, glyph[0].id if glyph.size() == 1 else ""]


func _check_status_fonts(h: HUD, tag: String) -> void:
	_feed(h, 3, _guns())
	var L = h.ledger
	var face := {}
	for it in L.items.filter(func(it): return L.weapons_r.has_point(Vector2(it.x, it.y))):
		face[str(it.t)] = str(it.face)
	var live: bool = L.range_deck   # the new ruler says the wait as one phrase beside its icon, and prints each gun's own number
	for word in ["OFFLINE", "2 rounds" if live else "CD", "FIRED", "OUT OF RANGE", "BLOCKED"]:
		check(face.get(word) == "Barlow", "%s: %s is a word in the label face (%s)" % [tag, word, face.get(word)])
	check(face.get("2") == "AzeretMono" and _mono_words(L.items).is_empty() and _overlaps(_rects(L.items)) == 0,
		"%s: a figure is in mono, and no deck word is (%s)" % [tag, _mono_words(L.items)])


func _enemy() -> Dictionary:
	var guns := []
	for i in 2:
		guns.append({"i": i, "name": "Sear lance %d" % i, "arc": "F", "ready_fire": true, "hit": 82, "dmg": 12, "shots": 1, "dmg_mult": 14, "why": "", "best": i == 0,
			"sh_take": 3.0, "hl_take": 9.0})
	return {"id": "e0", "name": "Glasswright Prism", "side": "enemy", "cls": "Cruiser", "code": "I8_37", "hunter": false, "hp": 37.0, "maxHp": 71.0,
		"sh": [4, 3, 3, 3], "shp": 13.0, "shMax": 20.0, "arm": 20, "ev": 10, "sections": _sections(), "quad": 0, "regen_tag": "+3/rd · RISES", "hull_regen": 3,
		"called": {"sec": "prow", "crit": 15, "aim": 10, "secs": [{"id": "prow", "ok": true}, {"id": "mid", "ok": true}, {"id": "eng", "ok": false}]}, "can_call": true,
		"weapon_odds": guns, "bearing": 2, "hit": 82, "exp_shields": 6, "exp_hull": 18, "los_blocked": false, "los_text": "", "line": "", "defenses": "",
		"returns": {"wi": 0, "gun": "Prism lance", "hit": 57, "dmg": 6, "guns": 1}, "fire": {"verb": "Fire 2 guns"}}


# Where the picture says what the hull loses (issue 4742): the stripes stand inside the hull, each section's on its own slice, under
# one plate a section, and no other word, pill or badge lies on a plate.
func _check_pins(h: HUD, tag: String) -> void:
	var tc = h.target_card
	forms[("wide" if tc.wide else "stacked") + (", tag row" if tc.tag_row else "")] = true
	var stripes: Array = tc.impact.parts.filter(func(part): return part.loss > 0)
	var plates: Array = tc.impact.tags.map(func(t): return t.r)
	var others: Array = _rects(tc.items.filter(func(it): return it.role != "loss")) + tc.pills.map(func(p): return p.r) + [tc.close_rect, tc.regen_badge]
	var hit: Array = others.filter(func(other: Rect2) -> bool: return plates.any(func(r: Rect2) -> bool: return r.grow(-0.01).intersects(other)))
	check(stripes.size() > 0 and stripes.size() == plates.size() and stripes.all(func(part): return part.dense.merge(part.sparse).has_area() and part.zone.grow(0.01).encloses(part.dense.merge(part.sparse)) and tc.paper_doll_hull_rect.grow(1.0).encloses(part.zone))
		and plates.all(func(r): return tc._well_rect.encloses(r)) and hit.is_empty(),
		"%s: the hull's loss is striped inside the hull, and its plates stand in the frame clear of every other word and pill (%s, %s)" % [tag, plates, hit])


# Every icon that leads a pill or a gun's row (issue 4596), in the card's own space.
func _icons(tc) -> Array:
	return tc.gun_icons.map(func(g): return g.r) + tc.pills.map(func(p):
		var row: Control = p.node.get_child(0)
		var icon: Control = row.get_node("PillIcon")
		return Rect2(p.r.position + row.position + icon.position, icon.size))


func _check_card(h: HUD, tag: String) -> void:
	var L = h.ledger
	var tc = h.target_card
	_feed(h, 6, _guns())
	var mid := Vector2(root.size) * Vector2(0.55, 0.35)
	h.pin_target(_enemy(), mid, Rect2(mid, Vector2(80, 60)))
	await _frames(3)
	L.ensure_layout()
	var card: Rect2 = tc.pinned_rect()
	var inside := Rect2(Vector2.ZERO, card.size)
	check(Rect2(Vector2.ZERO, Vector2(root.size)).encloses(card) and not L.blockers.any(func(b): return b.grow(-0.5).intersects(card.grow(-0.5))),
		"%s: the card %s covers no panel (%s)" % [tag, card, L.blockers.filter(func(b): return b.grow(-0.5).intersects(card.grow(-0.5)))])
	var arc: Dictionary = tc.meters[0]
	var hull: Dictionary = tc.meters[1]
	# Issue 4742: the ship itself is the hull's meter. Of each section the lost part is hollow and the volley's part is striped, 18 of 71 in all.
	var striped: float = tc.impact.parts.reduce(func(sum, part): return sum + (part.dense.size.x / part.zone.size.x * part.max), 0.0)
	check(tc.meters.size() == 2 and inside.encloses(tc.paper_doll_hull_rect) and tc.paper_doll_hull_rect.size.x >= 80.0 * h.k and absf(striped - 18.0) <= 0.01 and tc.impact.parts.reduce(func(sum, part): return sum + part.loss, 0) == 18
		and tc.impact.parts.all(func(part): return absf(part.gone.size.x / part.zone.size.x - 1.0 + float(part.hp) / part.max) <= 0.01) and is_equal_approx(hull.now, 37.0 / 71.0) and is_equal_approx(hull.after, 19.0 / 71.0)
		and tc.items.any(func(it): return it.role == "hull_left" and it.t == "19"), "%s: the hull is striped for what the volley takes, 18 of 71, and says the 19 it leaves (%.2f, %s)" % [tag, striped, hull])
	check(arc.key == "sh" and arc.curve.size() > 2 and is_equal_approx(arc.now, 13.0 / 20.0) and is_equal_approx(arc.after, 7.0 / 20.0) and is_equal_approx(arc.shown, arc.after)
		and arc.halves.all(func(half): return tc._curve_part(half, arc.shown, arc.now).size() >= 2), "%s: SH is the bow before the ship, dashed for what the volley takes (%s to %s)" % [tag, arc.now, arc.after])
	_check_pins(h, tag)
	# Issue 4630: a section's condition is the tint of its own plating, so no strip repeats it.
	var tints: Array = tc.pinned_data.sections.map(func(sec): return tc._section_tint(sec))
	check(tints[0] == H5.SEC_INTACT and tints[1] != H5.SEC_INTACT and tc.pinned_data.sections[2].lost and tc.section_rects.size() == 3, "%s: each section wears its condition (%s)" % [tag, tints])
	var shapes := _icons(tc)
	check(tc.pills.filter(func(p): return p.kind == "returns" and p.icon != "").size() == 1 and tc.impact.marks.map(func(m): return m.id) == ["shield_break", "hull"] and shapes.size() == tc.pills.size() + tc.gun_icons.size() and _overlaps(_rects(tc.items) + shapes) == 0 and (_rects(tc.items) + shapes).all(func(r): return inside.grow(1.0).encloses(r)),
		tag + ": the shield, the hull and the return fire lead with icons, clear of every word")
	check(_mono_words(tc.items).is_empty() and "".join(tc.items.filter(func(it): return it.role == "regen_badge").map(func(it): return it.t)).replace(" ", "") == "+3/rd·RISES"
		and tc.items.all(func(it): return float(it.size) >= 17.0 and not str(it.t).contains("|")), "%s: no word is in mono (%s)" % [tag, _mono_words(tc.items)])
	h.unpin_target()
	h.set_hover_ship({"id": "e1", "name": "Raider", "side": "enemy", "hp": 26.0, "maxHp": 26.0, "shp": 9.0, "shMax": 9.0, "best_hit": 82, "no_shot": ""}, mid)
	var runs := []
	for seg in tc._hover_segments():
		runs.append_array(tc._runs(seg.t, seg.f))
	for word in ["HULL ", "SH ", "BEST "]:
		check(runs.has([word, tc.f_med]), "%s: %sis in the label face on the hover readout" % [tag, word])
	check(runs.has(["82%", tc.f_num]) and runs.has(["26/26", tc.f_num]), tag + ": its figures stay in mono")
	h.clear_hover_ship()


# Every figure at its longest and the screen full: a lost section, a status flag and the captain's words over the Ship Card.
func _check_longest(h: HUD, tag: String) -> void:
	var L = h.ledger
	var tc = h.target_card
	_feed(h, 6, _guns())
	h.set_top(1, "Your turn (3 ready)", "Objective: hold the relay unopposed 1/3 (them 0/3), or break their fleet", "End ship (Space)", true, false, false, "Win: x")
	var ship: Dictionary = L.ship.duplicate(true)
	ship.merge({"flags": "Braced.", "section_losses": PackedStringArray(["Mid lost: Sear battery, shield generator disabled."]),
		"captain_data": {"full_name": "Ilsa Marr", "callsign": "Cinder", "trait_line": "Concentrated fire improves weapon damage this turn."}}, true)
	h.set_panel(ship)
	var foe := _enemy()
	foe.merge({"name": "Resolve of the Shattered Reliquary", "exp_shields": 800, "exp_hull": 1434, "burn_line": "3-hex burn: 2 of 4 guns", "hp": 1437.0, "maxHp": 1771.0,
		"returns": {"wi": 0, "gun": "Prism lance", "hit": 100, "dmg": 1234, "guns": 1}}, true)
	for gun in foe.weapon_odds:
		gun.merge({"hit": 100, "hl_take": 2000.0, "sh_take": 40.0}, true)
	h.pin_target(foe, Vector2(root.size) * 0.5, Rect2(Vector2(root.size) * 0.5, Vector2(100, 80) * h.k))
	await _frames(3)
	L.ensure_layout()
	var card: Rect2 = tc.pinned_rect()
	var inside := Rect2(Vector2.ZERO, card.size).grow(1.0)
	var shapes := _icons(tc)
	_check_pins(h, tag + ", at its longest")
	var said := " ".join(L.items.map(func(it): return str(it.t)))
	check(not L.dock_raised or (said.contains("Mid lost") and said.contains("Braced.")), "%s: the lost section and the status flag stand over the raised card" % tag)
	check(_overlaps(L.blockers) == 0, "%s: no two panels of the deck touch (%s)" % [tag, L.blockers])
	var over: Array = L.blockers.filter(func(b): return b.grow(-0.5).intersects(card.grow(-0.5)))
	check(over.is_empty() and Rect2(Vector2.ZERO, Vector2(root.size)).encloses(card), "%s: at its longest the card %s still covers no panel (%s)" % [tag, card, over])
	check(_overlaps(_rects(tc.items) + shapes) == 0 and (_rects(tc.items) + shapes).all(func(r): return inside.encloses(r))
		and not tc.items.any(func(it): return str(it.t).ends_with("...")) and _overlaps(_rects(L.items)) == 0,
		"%s: every word is whole, inside and apart (%s)" % [tag, tc.items.filter(func(it): return not inside.encloses(Rect2(it.x, it.y, it.w, it.h))).map(func(it): return it.t)])
	h.unpin_target()


# A short name keeps the regen tag beside it, so the card has no row for the tag.
func _check_short(h: HUD, tag: String) -> void:
	_feed(h, 6, _guns())
	var foe := _enemy()
	foe.merge({"name": "Ash", "regen_tag": "+3/rd"}, true)
	h.pin_target(foe, Vector2(root.size) * 0.5, Rect2(Vector2(root.size) * 0.5, Vector2(80, 60)))
	await _frames(3)
	h.ledger.ensure_layout()
	_check_pins(h, tag + ", short name")
	h.unpin_target()


func _check_relay() -> void:
	var rules := StubRules.new()
	var hexes := []
	for q in range(-2, 3):
		for r in range(-2, 3):
			hexes.append({"q": q, "r": r})
	rules.v = {"hexes": hexes, "terrain": {}, "obj": {"type": "hold", "hex": {"q": 0, "r": 0}, "score": 0, "escore": 0},
		"units": [{"id": "p1", "side": "player", "q": 0, "r": 2}, {"id": "e1", "side": "enemy", "q": 0, "r": -2}]}
	var board: Node3D = Board.new()
	root.add_child(board)
	board.build(rules)
	var font: Font = board.relay_label.font if board.relay_label != null else null
	check(font != null and font.get_font_name().replace(" ", "").begins_with("BigShoulders"), "board: RELAY is set in Big Shoulders Display (%s)" % (font.get_font_name() if font != null else "none"))
	board.free()
