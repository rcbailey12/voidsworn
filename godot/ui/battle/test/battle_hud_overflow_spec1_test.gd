extends SceneTree
## Refs #5100 (BATTLE-HUD-OVERFLOW-1): Spec 1 regression guard across 1080p @ 1.0x/1.25x/1.4x, 1440p @ 1.0x and 4K @ 1.3x.
const Guard := preload("res://tools/ci/check_guard.gd")
const Card := preload("res://ui/battle/battle_plan_card.gd")
const Ledger := preload("res://ui/battle/ledger.gd")
const Parts := preload("res://ui/battle/deck_parts.gd")
const Scale := preload("res://ui/ui_scale.gd")
const Caches := preload("res://render/static_caches.gd")
const MODES := [[1920, 1080, 1.0], [1920, 1080, 1.25], [1920, 1080, 1.4], [2560, 1440, 1.0], [3840, 2160, 1.3]]
const FRESH_HUNTER := "Warden of the Roll Berthold Bramwell"
const SCARRED_HUNTER := "High Commodore Anneliese Ostrander of the Second Column"

class MeasuredCard extends Card:
	var faults: Array[String] = []
	var lines: Array[String] = []
	var ink: Array[Rect2] = []
	var name_text := ""
	var name_fs := 0

	func _write(r: Rect2, value: String, col: Color, font: Font, align: HorizontalAlignment, fs: int) -> void:
		if font.get_string_size(value, align, -1, fs).x > floorf(r.size.x * k):
			faults.append("clip: %s at %.3f" % [value, k])
		if fs < Scale.px(17, k):
			faults.append("small: %s" % value)
		for old: Rect2 in ink:
			if old.intersects(r):
				faults.append("overlap: %s" % value)
		if r == layout.boxes.name:
			name_text = value
			name_fs = fs
		ink.append(r)
		lines.append(value)
		super(r, value, col, font, align, fs)

var bad := 0
var passed := 0
var card := MeasuredCard.new()
var led := Ledger.new()

func _init() -> void:
	Guard.arm(self, "battle_hud_overflow_spec1_test")
	_run.call_deferred()

func check(ok: bool, what: String) -> void:
	if ok:
		passed += 1
	else:
		bad += 1
		if bad <= 16:
			printerr("FAIL  ", what)

func _spec(kind: StringName, nm: String, threat: Dictionary, with_clock: bool) -> Dictionary:
	var s := {"kind": kind, "unit": "e0", "name": nm, "player": "", "enemy": "", "hp": 1040.0, "mhp": 1040.0,
		"sh": 1020.0, "msh": 1020.0, "armor": 0.2, "form": &"front", "kill_zone": {"fig": "3x12"}, "side_guns": {},
		"rear_line": "TURRETS ONLY", "rear_title": "WEAKSPOT", "rear_turrets": [], "you_deal_pct": 25, "threat": threat}
	if with_clock:
		s["hunt_clock"] = 1.5
		s["hunt_clock_full"] = 4
	return s

func _gun(i: int, shots: int, dmg: int, why: String, extra := {}, reach := 5, dist := 4) -> Dictionary:
	var spec := {"name": "Gun %d" % i, "kind": "battery", "arc": "F", "shots": shots, "dmg": dmg, "range": reach, "best": mini(3, reach),
		"cd": 0, "pierce": 10, "plate": 0, "ion": 0.0, "burn": false, "acid": false, "stop": false, "guard": 0}
	return {"spec": spec, "i": i, "name": spec.name, "arc": "F", "range": reach, "kind": "battery", "hit": -1, "why": why,
		"distance": dist, "bearing": 45.0, "ready": false, "in_volley": false, "excluded": false}.merged(extra, true)

func _paint(spec: Dictionary, k: float) -> void:
	card.faults.clear()
	card.lines.clear()
	card.ink.clear()
	card.name_text = ""
	card.name_fs = 0
	card.setup_spec(spec, k)
	await process_frame
	await process_frame

func _run() -> void:
	root.content_scale_size = Vector2i.ZERO
	root.add_child(card)
	root.add_child(led)
	led.set_anchors_preset(Control.PRESET_TOP_LEFT)
	led.top = {"turn": "Your turn", "round": 3}
	led.info = {"foe_name": "Meridian Directorate", "foe_ships": 5}
	led.log_enabled = false
	var boss_cmd := {"kind": &"command", "name": "Restore from the Archive", "icon": "repair", "fact": "EVERY SHIP REPAIRS",
		"when": &"in", "rounds": 1, "counter": "FINISH HURT SHIPS", "cut": 0, "counter_icon": "focus", "say": "Repairs.", "when_tip": ""}
	var hunt_gun := {"kind": &"gun", "name": "Heavy lance", "icon": "lance", "fact": "2x18 DMG", "trait": "Overcharged shields",
		"counter": "HIT REAR", "cut": 0, "counter_icon": "rear", "say": "Shields.", "when_tip": ""}
	for mode: Array in MODES:
		var vs := Vector2i(int(mode[0]), int(mode[1]))
		var fac := float(mode[2])
		var tag := "%dx%d@%.2f" % [vs.x, vs.y, fac]
		Scale.set_player(fac)
		root.size = vs
		var k := Scale.k_for(Vector2(vs))
		await _paint(_spec(&"boss", "Daybreak-class dreadnought", boss_cmd, false), k)
		check(card.faults.is_empty() and "FINISH HURT SHIPS" in card.lines and "1040" in card.lines and "1020" in card.lines
			and card.name_text == "DAYBREAK-CLASS DREADNOUGHT", tag + " boss card: %s" % [card.faults])
		for nm: String in [FRESH_HUNTER, SCARRED_HUNTER]:
			await _paint(_spec(&"hunter", nm, hunt_gun, true), k)
			var stem := card.name_text.trim_suffix("...")
			check(card.faults.is_empty() and "1040" in card.lines and "1020" in card.lines and card.name_fs == Scale.px(17, k)
				and card.name_text.ends_with("...") and not stem.is_empty() and not stem.ends_with(" ")
				and str(card.layout.words.name).begins_with(stem), tag + " hunter ellipsis '%s': %s" % [card.name_text, card.faults])
		led.size = Vector2(vs)
		led.k = k
		led.rows = [
			{"id": "p0", "name": "Vigil 0", "cls": "Cruiser", "code": "V16_37", "status": "Up", "sel": true, "done": false, "hp": 370, "maxHp": 400, "shp": 30, "shMax": 40, "burn": 10, "move": 6},
			{"id": "p1", "name": "Vigil 1", "cls": "Battleship", "code": "V17_37", "status": "Acting", "sel": false, "done": false, "hp": 370, "maxHp": 400, "shp": 30, "shMax": 40, "burn": 10, "move": 6},
			{"id": "p2", "name": "Vigil 2", "cls": "Dreadnought", "code": "H7_23", "status": "Acting", "sel": false, "done": false, "hp": 1040, "maxHp": 1040, "shp": 40, "shMax": 40, "burn": 2, "move": 4},
			{"id": "p3", "name": "Vigil 3", "cls": "Cruiser", "code": "I15_11", "status": "Acting", "sel": false, "done": false, "hp": 370, "maxHp": 400, "shp": 30, "shMax": 40, "burn": 2, "move": 4},
		]
		led.ship = {"id": "p0", "side": "player", "code": "V16_37", "weapons": [
			_gun(0, 10, 12, "100%", {"hit": 100, "in_volley": true}, 7, 4),
			_gun(1, 12, 18, "out of range", {}, 5, 4),
			_gun(2, 100, 100, "out of arc", {}, 5, 4),
			_gun(3, 1, 12, "out of range", {}, 5, 4)]}
		for pair: Array in [[FRESH_HUNTER, "Fled"], [SCARRED_HUNTER, "Defeated"]]:
			var want_suf := " (%s)" % str(pair[1])
			led.hunter = {"name": str(pair[0]), "state": str(pair[1]), "ship": "Dominion", "flee": "", "adapted": [], "weak": []}
			led.layout()
			var foe_it: Array = led.items.filter(func(it: Dictionary) -> bool: return led.foe_r.has_point(led.item_rect(it).get_center()))
			var h_name: Array = foe_it.filter(func(it: Dictionary) -> bool: return str(it.t).ends_with(want_suf))
			var h_tag: Array = foe_it.filter(func(it: Dictionary) -> bool: return str(it.t) == "Hunter")
			check(h_name.size() == 1 and h_tag.size() == 1 and led.foe_r.grow(0.5).encloses(led.item_rect(h_name[0]))
				and not led.item_rect(h_name[0]).intersects(led.item_rect(h_tag[0])), tag + " ledger suffix " + want_suf)
		var tiles := {}
		var tile_hits := {}
		for h: Dictionary in led.hits:
			if str(h.arg).begins_with("p") and led.rail_r.has_point(h.r.get_center()):
				tiles[str(h.arg)] = Rect2(h.r)
				tile_hits[str(h.arg)] = h
		check(tiles.size() == 4, tag + " all 4 fleet tiles shown")
		var ink: Array[Rect2] = []
		for it: Dictionary in led.items:
			if str(it.role).begins_with("fleet_"):
				ink.append(led.item_rect(it))
		for m: Dictionary in led.marks:
			if m.k == "glyph" and led.rail_r.has_point(m.r.get_center()):
				ink.append(Rect2(m.r))
		for i in ink.size():
			var hi: int = led.hit_at(ink[i].get_center())
			check(hi >= 0 and Rect2(led.hits[hi].r).grow(0.01).encloses(ink[i]), tag + " fleet ink inside tile")
			for j in i:
				check(not ink[i].grow(-0.01).intersects(ink[j]), tag + " fleet ink apart")
		var moves: Array = led.items.filter(func(it: Dictionary) -> bool: return it.role == "fleet_move")
		check(moves.size() == 2 and tiles.has("p0") and tiles.has("p3") and Rect2(tiles["p0"]).has_point(led.item_rect(moves[0]).get_center())
			and Rect2(tiles["p3"]).has_point(led.item_rect(moves[1]).get_center()), tag + " p0/p3 keep move, p1/p2 omit move")
		check(tile_hits.has("p1") and str(tile_hits["p1"].tip).contains("Moves left: 6."), tag + " p1 tip keeps omitted moves")
		check(tile_hits.has("p2") and str(tile_hits["p2"].tip).contains("Moves left: 4."), tag + " p2 tip keeps omitted moves")
		if fac >= 1.25 and tiles.has("p3"):
			var p3_r: Rect2 = tiles["p3"]
			var p3_glyphs: Array = led.marks.filter(func(m: Dictionary) -> bool: return m.k == "glyph" and p3_r.has_point(Rect2(m.r).get_center()))
			check(p3_glyphs.size() == 2 and p3_glyphs.all(func(m: Dictionary) -> bool: return Rect2(m.r).size.x <= led.px(16)), tag + " p3 shrinks icons to 16 d")
		for dist: int in [4, 7, 8, 14]:
			var in_reach := dist <= 7
			led.ship = {"id": "p0", "side": "player", "code": "V16_37", "weapons": [
				_gun(0, 10, 12, "100%" if in_reach else "out of range", {"hit": 100, "in_volley": true} if in_reach else {}, 7, dist),
				_gun(1, 12, 18, "out of range", {}, 5, dist),
				_gun(2, 100, 100, "out of arc", {}, 5, dist),
				_gun(3, 1, 12, "out of range", {}, 5, dist)]}
			led.layout()
			var want_labels: Array = ["100%", "NO RANGE", "NO ARC", "OUT OF RANGE"] if in_reach else ["NO RANGE", "NO RANGE", "NO ARC", "OUT OF RANGE"]
			var gstates: Array = led.items.filter(func(it: Dictionary) -> bool: return it.role == "gun_state")
			check(gstates.map(func(it: Dictionary) -> String: return str(it.t)) == want_labels, "%s d=%d compact gun labels" % [tag, dist])
			var pills: Array = led.marks.filter(func(m: Dictionary) -> bool: return m.k == "panel" and m.style == "pill" and m.r.position.x > led.weapons_r.position.x + 300.0 * k)
			var guides: Array = led.marks.filter(func(m: Dictionary) -> bool: return m.k == "line" and m.col == Ledger.EMBER and led.weapons_r.has_point(Vector2(m.a)))
			check(guides.size() == 8, "%s d=%d eight ember guides" % [tag, dist])
			if dist == 7:
				check(guides.any(func(m: Dictionary) -> bool: return (m.a as Vector2).x >= led.weapons_r.position.x + 295.0 * k), tag + " d=7 outer guide reaches 295.5 d")
			elif dist >= 8:
				check(guides.any(func(m: Dictionary) -> bool: return (m.a as Vector2).x >= led.weapons_r.position.x + 295.9 * k), "%s d=%d outer guide reaches 296 d" % [tag, dist])
			for it: Dictionary in gstates:
				check(not (it.f is FontVariation and (it.f as FontVariation).spacing_glyph < 0), "%s d=%d no negative spacing: %s" % [tag, dist, str(it.t)])
				var ir: Rect2 = led.item_rect(it)
				check(pills.all(func(p: Dictionary) -> bool: return not ir.intersects(Rect2(p.r))), "%s d=%d gun label clears pill" % [tag, dist])
				for gm: Dictionary in guides:
					var hw := float(gm.w) * 0.5
					var ga: Vector2 = gm.a
					var gb: Vector2 = gm.b
					var gr := Rect2(minf(ga.x, gb.x) - hw, minf(ga.y, gb.y), absf(gb.x - ga.x) + hw * 2.0, absf(gb.y - ga.y))
					check(ir.position.x > gr.end.x and not gr.intersects(ir), "%s d=%d guide clears %s" % [tag, dist, str(it.t)])
			if in_reach:
				var sw: Array = led.marks.filter(func(m: Dictionary) -> bool: return m.k == "part" and m.fn == Parts.switch_mark)
				check(sw.size() == 1 and pills.size() == 4 and gstates.size() == 4 and Rect2(pills[0].r).position.x - Rect2(sw[0].args[0]).end.x >= 8.0 * k
					and led.item_rect(gstates[0]).end.x < Rect2(sw[0].args[0]).position.x, "%s d=%d toggle clears 100%% and 5-char pill" % [tag, dist])
		led.rows[0] = {"id": "p0", "name": "Vigil 0", "cls": "Dreadnought", "code": "V16_37", "status": "Up", "sel": true, "done": false, "hp": 1040, "maxHp": 1040, "shp": 30, "shMax": 40, "burn": 10, "move": 12}
		led.layout()
		check(led.items.any(func(it: Dictionary) -> bool: return it.role == "fleet_move" and str(it.t) == "12"), tag + " picked tile exempt from omitting move")
	Scale.set_player(1.0)
	card.free()
	led.free()
	Caches.clear_all()
	print("battle_hud_overflow_spec1_test: %s (%d passed, %d failures)" % ["PASS" if bad == 0 else "FAIL", passed, bad])
	quit(1 if bad else 0)
