extends RefCounted
## D3. The ship owns the scale and target column. A gun supplies only its reach and state.

const DeckParts := preload("res://ui/battle/deck_parts.gd")
const T3WeaponCard := preload("res://ui/theme/t3/t3_weapon_card.gd")
const HudModel := preload("res://ui/battle/hud_model.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const START := 128.0
const ROOM := 166.0


static func build(ledger, row_h: float, dial_r: float) -> void:
	var weapons: Array = ledger.ship.get("weapons", [])
	if weapons.is_empty() or not weapons[0] is Dictionary:
		return
	var k: float = ledger.k
	var box: Rect2 = ledger.weapons_r
	var max_reach := 0
	var distance := 0
	for w: Dictionary in weapons:
		max_reach = maxi(max_reach, w.spec.range)
		if distance == 0 and w.spec.kind != "flak":
			distance = maxi(0, w.get("distance", -1))
	var room := ROOM * k
	var strip := T3WeaponCard.strip(max_reach, room, k)
	var notch := _notch(ledger, box.position + Vector2(START, 0) * k, strip, distance)
	var sides: PackedStringArray = ledger.gun_sides(weapons)
	var code := Icons.silhouette_id(str(ledger.ship.get("code", "")))
	var mine: bool = ledger.ship.get("side") == "player" and ledger.mine_turn() and ledger.ask.is_empty()
	for i in weapons.size():
		var y := box.position.y + (22.0 + i * (row_h + 2.0)) * k
		var row := Rect2(box.position.x, y, box.size.x, row_h * k)
		var w: Dictionary = weapons[i]
		var flak: bool = w.spec.kind == "flak"
		var state := _state(w)
		var toggle: bool = mine and not flak and (state.look == &"off" or w.get("in_volley", false))
		var act := "toggle_weapon" if toggle else ("arm" if mine and not flak else "")
		_hit(ledger, row, w, sides[i], act)
		_labels(ledger, row, w, state, toggle)
		var c := Vector2(row.position.x + 97 * k, row.get_center().y)
		ledger.marks.append({"k": "part", "fn": DeckParts.dial, "args": [c, dial_r * k, code,
			w.spec.arc, null if flak else w.get("bearing"), state.look, k]})
		var at := Vector2(row.position.x + START * k, c.y)
		_hexes(ledger, at, strip, w.spec, 0 if flak else distance, state.look)
		if distance > 0 and not flak:
			var join: bool = i + 1 < weapons.size() and weapons[i + 1].spec.kind != "flak"
			var half: float = (strip.w + DeckParts.HEX_GAP * k) * 0.5 if distance <= strip.n else 2 * k
			for x: float in [notch - half, notch + half]:
				ledger._line(Vector2(x, y), Vector2(x, row.end.y + (2 * k if join else 0.0)), ledger.EMBER)


static func _notch(ledger, origin: Vector2, strip: Dictionary, distance: int) -> float:
	if distance <= 0:
		return 0.0
	var k: float = ledger.k
	var past: bool = distance > strip.n
	var x := DeckParts.hex_at(origin, strip, mini(distance, strip.n), k).x
	if past:
		x += strip.w * 0.5
		var text := str(distance)
		var width: float = ledger._width(text, ledger.f_num, 17) + 8 * k
		_pill(ledger, x - 12 * k - width, origin.y + 11 * k, width, text, 22, "gun_distance")
	var tip := Vector2(x, origin.y + 21 * k)
	var points := PackedVector2Array([tip + Vector2(-8, -12) * k, tip + Vector2(8, -12) * k, tip])
	var marks := []
	DeckParts._fill(marks, "notch", points, ledger.EMBER)
	ledger.marks.append({"k": "part", "fn": DeckParts._paint, "args": [marks]})
	return x


static func _hexes(ledger, at: Vector2, strip: Dictionary, spec: Dictionary, target: int, look: StringName) -> void:
	var k: float = ledger.k
	ledger.marks.append({"k": "part", "fn": DeckParts.ruler_row, "args": [at, strip, spec.range, target, look, k]})
	# Match the weapon card's falloff, including longAim. Leave the firing hex ember.
	if look not in [&"aim", &"ready", &"range"] or spec.best >= spec.range:
		return
	var shades := []
	for n in range(spec.best + 1, spec.range + 1):
		if n != target:
			var c := DeckParts.hex_at(at, strip, n, k)
			DeckParts._fill(shades, "falloff", DeckParts.hexagon(c, strip.h * 0.5), Color(T3WeaponCard.GROUND, 0.4))
	if not shades.is_empty():
		ledger.marks.append({"k": "part", "fn": DeckParts._paint, "args": [shades]})


static func _state(w: Dictionary) -> Dictionary:
	var why := str(w.get("why", ""))
	if why in ["offline", "fired"]:
		return {"look": &"dark", "word": why.to_upper()}
	if why.begins_with("reloading "):
		var n := why.to_int()
		return {"look": &"reload", "word": "%d round%s" % [n, "" if n == 1 else "s"]}
	if w.spec.kind == "flak":
		return {"look": &"ready", "word": "Defense"}
	if w.get("excluded", false):
		return {"look": &"off", "word": "OFF"}
	if int(w.get("hit", -1)) >= 0:
		return {"look": &"aim", "word": "%d%%" % w.hit}
	match why:
		"out of range": return {"look": &"range", "word": "OUT OF RANGE"}
		"no enemy in arc", "out of arc": return {"look": &"arc", "word": "OUT OF ARC"}
		"line blocked": return {"look": &"dim", "word": "BLOCKED"}
		"ready", "": return {"look": &"ready", "word": "READY"}
	return {"look": &"dim", "word": "NO SHOT"}


static func _hit(ledger, row: Rect2, w: Dictionary, side: String, act: String) -> void:
	var wi := int(w.i)
	var gun := HudModel.gun_hover(w, act)
	if side != "":
		gun.name += ", " + side
	var tip := str(gun.name) + "\n" + str(gun.line)
	var hi: int = ledger._hit(row, act, wi, tip)
	ledger.hits[hi]["wrow"] = wi
	ledger.hits[hi]["gun"] = gun
	var armed := bool(w.get("armed", false))
	ledger._panel(row, "well" if act == "" else ("btn_active" if armed else "btn"), armed, hi)


static func _labels(ledger, row: Rect2, w: Dictionary, state: Dictionary, toggle: bool) -> void:
	var k: float = ledger.k
	var x := row.position.x
	var cy := row.get_center().y
	var spec: Dictionary = w.spec
	var shots := "%dx%s" % [spec.shots, spec.dmg]
	var width: float = ledger._width(shots, ledger.f_num, 17) + 10 * k
	var pill_x := x + 473 * k - width
	var key: String = ledger._weapon_key(w.i)
	if key in ["1", "2", "3", "4", "5", "6"]:
		_pill(ledger, x + 11 * k, cy, 26 * k, key, 26, "gun_key")
	var icon := "torp_intercept" if spec.stop else Icons.weapon(spec.kind)
	var armed := bool(w.get("armed", false))
	ledger._glyph(icon, Vector2(x + 45 * k, cy - ledger.px(24) * 0.5), 24,
		ledger.T3.colour(&"warn") if spec.stop and not armed else ledger.TEXT)
	var odds: bool = state.look == &"aim"
	var font: Font = ledger.f_num if odds else ledger.f_med
	var fs := 20 if odds else 17
	var start := x + 306 * k
	if state.look == &"arc":
		ledger.marks.append({"k": "arc_rim", "r": row.grow(-2.5 * k)})
	if state.look == &"reload":
		ledger._glyph("reload", Vector2(start, cy - ledger.px(20) * 0.5), 20, ledger.TEXT)
		start += 23 * k
	# A long status such as OUT OF RANGE can brush a four-digit plate after pixel rounding.
	# Tighten the tracking of Barlow only where needed, keeping the full 17 px face.
	var extra: float = ledger._width(state.word, font, fs) - (pill_x - start - 5 * k)
	if extra > 0:
		var spacing := -ceili(extra / (state.word.length() - 1))
		font = ledger.GS._variant("ruler%d" % spacing, font, spacing)
	ledger._text(start, cy - ledger._text_h(font, fs) * 0.5, state.word, font, fs,
		ledger.TEXT if odds or armed else ledger.TEXT2, "gun_state")
	if spec.kind == "flak" and state.look == &"ready":
		ledger._text(x + 379 * k, cy - ledger._text_h(ledger.f_med, 17) * 0.5, "FLAK", ledger.f_med, 17, ledger.TEXT, "gun_tag")
	if toggle:
		var slot := Rect2(x + 371 * k, cy - 9 * k, 34 * k, 18 * k)
		ledger.marks.append({"k": "part", "fn": DeckParts.switch_mark, "args": [slot, state.look != &"off", k]})
	_pill(ledger, pill_x, cy, width, shots, 26, "gun_shots")


static func _pill(ledger, x: float, cy: float, width: float, text: String, height: float, role: String) -> void:
	var h: float = height * ledger.k
	ledger._panel(Rect2(x, cy - h * 0.5, width, h), "pill")
	ledger._text(x + (width - ledger._width(text, ledger.f_num, 17)) * 0.5, cy - ledger._text_h(ledger.f_num, 17) * 0.5,
		text, ledger.f_num, 17, ledger.TEXT, role)
