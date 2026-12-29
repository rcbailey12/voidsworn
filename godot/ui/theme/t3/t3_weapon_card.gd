extends Control
## Issue 4788 (Ryan's UI-MOCKUPS-LOCK-1 pick TT-C): one gun as a picture for its hover, from hud_model.gd gun_spec, with "line" and "blocked"
## from its gun_hover. layout() is pure and places every mark and word, and _draw() paints that list and nothing else, so a check reads
## the card with no screen. strip() is the one range strip for every screen that draws one. Issue 4801 (pick TT-B): the wide form is the
## Shipyard's, for a spec with the yard's own facts in it (shipyard_theme.gd weapon_summary) and "arc_art", the picture of its arc.
## Issue 4805 (picks FR-A and FR-B): a spec with "pin" in it is a gun's card on the Shipyard's plan bay, at one of the two PIN sizes.

const Kit := preload("res://ui/theme/t3_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")

const WIDTH := 312.0       # design px, as every size here
const NARROW := 260.0      # where the full width has no clear place on the screen
const PAD := Vector3(11.0, 9.0, 10.0)   # at the sides, above and below
const GAP := 7.0           # between rows, and between the parts of a row
const FS := 17.0
const NAME_FS := [25.0, 23.0, 21.0]   # a long name steps down, then takes another line, and is never cut
const HEX_W := 23.4        # a pointy-top hex 27 tall
const HEX_GAP := 3.0
const STRIP := 7           # a short gun shows the same seven places, so guns compare at a glance
const PIPS := 4            # more rounds of reload than this are a figure
const GROUND := Color("#21262e")     # the hover box's face where it is lightest
const PILL := Color("#141920")       # the kit's pill face
const LIT := [Color("#e8e4dc"), Color("#14181e")]    # a hex in range: its face, and the figure on it
const DARK := [Color("#12161c"), Color("#8e96a2"), Color("#4a5462")]   # one out of range, and its edge
const HEX := [Vector2(0.0, -0.5), Vector2(0.5, -0.25), Vector2(0.5, 0.25), Vector2(0.0, 0.5), Vector2(-0.5, 0.25), Vector2(-0.5, -0.25)]
const YARD := 392.0        # the Shipyard's form at its full width
const PANEL := Vector2(207.0, 128.0)   # its strip and bars, and how tall the panel round them is
const BAR := 136.0         # one bar, and where 100% stands on it: 125% fills it, and a longer one stops at its end
const FULL := 0.8
const HIT_FS := [62.0, 50.0, 40.0, 32.0]   # one hit's damage steps down where its cell is narrow
const WELL := Color("#20242b")       # the recessed panel where it is lightest
const PIN := {"full": Vector2(296.0, 112.0), "short": Vector2(296.0, 52.0)}   # shipyard_diagram.gd pin_layout seats these
const PIERCE := 30.0       # its shield-pierce picture, after the last hex
const STOPPED := "Enemy flak can shoot rockets down"   # what the crossed missile means (BURN7-Q7B-LOCK: no word on its pill)

var spec := {}
var art := {"size": Vector2.ZERO, "items": []}
var _k := 1.0


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func setup(spec_: Dictionary, k: float, room: float, wide := false) -> void:
	spec = spec_
	_k = k
	art = layout(spec, k, wide, room)
	custom_minimum_size = art.size
	var says: Array = [spec.name, spec.get("arc_label", ""), "%dx%s" % [spec.shots, spec.dmg], "range %d" % spec.range, "reload %d" % spec.cd if spec.cd > 0 else ""]
	says += tags(spec).map(func(tag: Array) -> String: return (tag[1] + " " + tag[2]).strip_edges()) + [STOPPED if spec.stop else "", spec.get("line", "")]
	accessibility_description = ", ".join(says.filter(func(t: String) -> bool: return t != ""))
	queue_redraw()


## How many hexes the strip shows, how wide and tall each is, and whether "10" fits in one with a little air. It never runs out of its room.
static func strip(reach: int, room: float, k: float) -> Dictionary:
	var n := maxi(STRIP, reach)
	var w := clampf((room + HEX_GAP * k) / n - HEX_GAP * k, 0.0, HEX_W * k)
	return {"n": n, "w": w, "h": w / 0.8660254, "figures": w >= _width("10", GS.sheet_medium(), FS, k) + 2.0 * k}


## What the gun's hits do, in one fixed order: [icon, word, figure, tone].
static func tags(gun: Dictionary) -> Array:
	return [
		["pierce", "PIERCE", "%d%%" % gun.pierce, &"text", gun.pierce > 0],
		["breach", "ARMOR", "%d%%" % gun.plate, &"text", gun.plate > 0],
		["shield_break", "ION", "%sx" % snappedf(gun.ion, 0.1), &"shield", gun.ion > 1.0],
		["flame", "BURN", "", &"text", gun.burn],
		["bio", "ACID", "", &"text", gun.acid],
		["torp_intercept", "", "", &"warn", gun.stop],
		["flak", "FLAK", str(gun.guard), &"text", gun.guard > 0],
	].filter(func(tag: Array) -> bool: return tag[4])


## Every mark and word of the card in pixels, back to front: {"size", "items": [{"kind", "r", "col", ...}]}. A word also has "t", "font", "fs"
## and "on", the colour it stands on. The card is as wide as `room` up to WIDTH, and the wide form fills its room.
static func layout(gun: Dictionary, k: float, wide: bool, room: float) -> Dictionary:
	if gun.has("pin"):
		return _pin(gun, k)
	if wide and gun.has("arc_label"):
		return _yard(gun, k, room)
	var items: Array[Dictionary] = []
	var gap := GAP * k
	var left := PAD.x * k
	var width := room if wide else minf(room, WIDTH * k)
	var right := width - left
	var y := PAD.y * k

	# The name, on as many lines as it needs, and one hit as the row beside it prints it.
	var shots := "%dx%s" % [gun.shots, gun.dmg]
	var plate_w := _width(shots, GS.num(), 23.0, k) + 18.0 * k
	var row := _name(items, gun, 26.0, 34.0, right - plate_w - gap, y, k)
	items.append({"kind": "plate", "r": Rect2(right - plate_w, y + (row - 30.0 * k) * 0.5, plate_w, 30.0 * k), "col": Kit.colour(&"warn")})
	_word(items, shots, GS.num(), 23.0, k, right - plate_w + 9.0 * k, y + row * 0.5, LIT[1], Kit.colour(&"warn"), "shots")
	y += row + gap

	# The range, and the reload where there is one.
	var mid := y + 15.0 * k
	var end := right
	if gun.cd > 0:
		var pips: int = gun.cd if gun.cd <= PIPS else 0
		end -= (pips * 14.0 - 3.0) * k if pips > 0 else _width(str(gun.cd), GS.num(), FS, k)
		for i in pips:
			items.append({"kind": "pip", "r": Rect2(end + i * 14.0 * k, mid - 5.5 * k, 11.0 * k, 11.0 * k), "col": Kit.colour(&"text")})
		_word(items, "" if pips > 0 else str(gun.cd), GS.num(), FS, k, end, mid, Kit.colour(&"text"), GROUND, "reload")
		items.append({"kind": "icon", "id": "reload", "r": Rect2(end - 24.0 * k, mid - 9.0 * k, 18.0 * k, 18.0 * k), "col": Kit.colour(&"text_quiet"), "role": "reload"})
		end -= 24.0 * k + gap
	_hexes(items, gun, left, end, mid, GROUND, k)
	y = _tail(items, gun, tags(gun), left, right, y + 30.0 * k + gap, k)
	return {"size": Vector2(width, y + PAD.z * k).ceil(), "items": items}


# The Shipyard's form: the battle card opened out. Its two bars are where one hit goes while a shield is up (BURN7-LOCK-1 Q6): the share
# that pierces lands on the hull, and ion counts on the shield alone. Flak never aims at a ship, so it has its bar against Wings instead.
static func _yard(gun: Dictionary, k: float, room: float) -> Dictionary:
	var items: Array[Dictionary] = []
	var gap := GAP * k
	var left := PAD.x * k
	var width := minf(room, YARD * k)
	var right := width - left
	var edge := clampf((right - left - PANEL.x * k) * 0.5, 0.0, 10.0 * k)
	var x := left + edge
	var side := right - edge - x - PANEL.x * k - 2.0 * gap   # the damage cell beside the bars, or under them where it has no room
	var under := side < maxf(84.0 * k, _width(gun.dmg, GS.num(), HIT_FS[-1], k))
	var y := 12.0 * k

	# The name, and the arc: at the end of the name's row, or on a row of its own.
	var arc_w := 31.0 * k + _width(gun.arc_label, GS.sheet_medium(), FS, k)
	var row := _name(items, gun, 29.0, 40.0, right - (0.0 if under else arc_w + gap), y, k)
	var arc := Vector2(left + 29.0 * k + gap, y + row + 13.0 * k) if under else Vector2(right - arc_w, y + row * 0.5)
	items.append({"kind": "arc", "r": Rect2(arc.x, arc.y - 13.0 * k, 26.0 * k, 26.0 * k)})
	_word(items, gun.arc_label, GS.sheet_medium(), FS, k, arc.x + 31.0 * k, arc.y, Kit.colour(&"text_quiet"), GROUND, "arc")
	y += row + (30.0 * k if under else 0.0)

	# The panel: the range, and the bars under it.
	var span := right - edge - x if under else PANEL.x * k
	var panel := Rect2(left, y, right - left, (PANEL.y + (82.0 if under else 0.0)) * k)
	items.append({"kind": "panel", "r": panel})
	_hexes(items, gun, x, x + span, y + 27.5 * k, WELL, k)
	var bars := [["shield", "", &"shield", (1.0 - gun.pierce / 100.0) * gun.vs_cap * gun.ion], ["hull", "", &"hull", gun.pierce / 100.0 * gun.vs_cap]]
	if gun.kind == "flak":
		bars = [["", "Wings", &"text", gun.vs_sq]]
	var figure_w: float = bars.map(func(bar: Array) -> float: return _width("%d%%" % roundi(bar[3] * 100.0), GS.num(), FS, k)).max()
	for i: int in bars.size():
		var bar: Array = bars[i]
		var mid := y + (69.0 + 33.0 * i if bars.size() > 1 else 85.5) * k
		var head := 18.0 * k if bar[0] != "" else _width(bar[1], GS.sheet_medium(), FS, k)
		if bar[0] != "":
			items.append({"kind": "icon", "id": bar[0], "r": Rect2(x, mid - 9.0 * k, 18.0 * k, 18.0 * k), "col": Kit.colour(bar[2]), "role": "bar"})
		_word(items, bar[1], GS.sheet_medium(), FS, k, x, mid, Kit.colour(&"text"), WELL, "bar")
		var track := Rect2(x + head + 4.0 * k, mid - 6.0 * k, minf(BAR * k, span - head - 8.0 * k - figure_w), 12.0 * k)
		items.append({"kind": "bar", "r": track, "fill": clampf(bar[3] * FULL, 0.0, 1.0), "col": Kit.colour(bar[2])})
		_word(items, "%d%%" % roundi(bar[3] * 100.0), GS.num(), FS, k, track.end.x + 4.0 * k, mid, Kit.colour(&"text"), WELL, "bar")

	# One hit, with its tenths small, and how many of them a volley has.
	var cell := Rect2(left, y + PANEL.y * k, panel.size.x, 82.0 * k) if under else Rect2(x + PANEL.x * k + gap, y, side + gap + edge, PANEL.y * k)
	var shots := "x%d" % gun.shots
	var shots_w := 27.0 * k + _width(shots, GS.num(), 25.0, k)
	var whole: String = gun.dmg.get_slice(".", 0)
	var tenths: String = gun.dmg.trim_prefix(whole)
	var tenths_w := _width(tenths, GS.num(), 25.0, k)
	var hit := _fit(whole, GS.num(), HIT_FS, cell.size.x - tenths_w - (shots_w + 5.0 * gap if under else 2.0 * gap), k)
	var hit_w := _width(whole, GS.num(), hit.fs, k)
	var at := cell.get_center() - Vector2((hit_w + tenths_w) * 0.5, 16.0 * k)
	var volley := cell.get_center() + Vector2(-shots_w * 0.5, 40.0 * k)
	if under:   # side by side
		at = cell.get_center() - Vector2((hit_w + tenths_w + shots_w + 3.0 * gap) * 0.5, 0.0)
		volley = at + Vector2(hit_w + tenths_w + 3.0 * gap, 0.0)
	items.append({"kind": "rule", "r": Rect2(x, cell.position.y, span, maxf(1.0, k)) if under else Rect2(cell.position.x, y + 12.0 * k, maxf(1.0, k), 104.0 * k), "col": Kit.colour(&"edge")})
	_word(items, whole, GS.num(), hit.fs, k, at.x, at.y, Kit.colour(&"warn"), WELL, "hit")
	_word(items, tenths, GS.num(), 25.0, k, at.x + hit_w, at.y + (hit.fs - 25.0) * 0.36 * k, Kit.colour(&"warn"), WELL, "hit")   # on one baseline
	items.append({"kind": "icon", "id": "volley", "r": Rect2(volley.x, volley.y - 11.0 * k, 22.0 * k, 22.0 * k), "col": Kit.colour(&"text_quiet"), "role": "volley"})
	_word(items, shots, GS.num(), 25.0, k, volley.x + 27.0 * k, volley.y, Kit.colour(&"text"), WELL, "volley")

	var pills := tags(gun) + ([["reload", "CD", str(gun.cd), &"text"]] if gun.cd > 0 else [])
	y = _tail(items, gun, pills, left, right, panel.end.y + gap, k)
	return {"size": Vector2(width, y + (12.0 if pills.is_empty() else 21.0) * k).ceil(), "items": items}


# The plan bay's form: the name, the volley and the range, and no other word. "pierce_art" shows on a gun that pierces shields and on no
# other. The short card has no range, so the picture stands beside the volley. "tone" is what a preview does to that volley.
static func _pin(gun: Dictionary, k: float) -> Dictionary:
	var items: Array[Dictionary] = []
	var size := Vector2(Kit.px(PIN[gun.pin].x, k), Kit.px(PIN[gun.pin].y, k))
	var short: bool = gun.pin == "short"
	var gap := GAP * k
	var right := size.x - PAD.x * k
	var shots := "%dx%s" % [gun.shots, gun.dmg]
	var plate_w := _width(shots, GS.num(), 23.0, k) + 18.0 * k
	var art_w := (PIERCE + GAP) * k if gun.pierce > 0 else 0.0
	var end := right - plate_w - gap - (art_w if short else 0.0)
	var row := _name(items, gun, 26.0, 34.0, end, 0.0, k, [21.0, 19.0, 17.0] if short else NAME_FS)
	var mid := row * 0.5
	var tone := Kit.colour(gun.get("tone", &"warn"))
	items.append({"kind": "plate", "r": Rect2(right - plate_w, mid - 15.0 * k, plate_w, 30.0 * k), "col": tone})
	_word(items, shots, GS.num(), 23.0, k, right - plate_w + 9.0 * k, mid, LIT[1], tone, "shots")
	if not short:
		mid = row + gap + 15.0 * k
		row = mid + 15.0 * k
		items.append({"kind": "arc", "r": Rect2(right - 26.0 * k, mid - 13.0 * k, 26.0 * k, 26.0 * k)})
		_hexes(items, gun, PAD.x * k, right - 26.0 * k - gap - art_w, mid, GROUND, k)
		end = items.reduce(func(at: float, it: Dictionary) -> float: return it.r.end.x if it.kind == "hex" else at, end)
	if art_w > 0.0:
		items.append({"kind": "art", "r": Rect2(end + gap, mid - PIERCE * 0.5 * k, PIERCE * k, PIERCE * k), "role": "pierce"})
	for it in items:   # one block in the middle of the card
		it.r.position.y += roundf((size.y - row) * 0.5)
	return {"size": size, "items": items}


## A pin card's leader: one line from the card to a ring on each of its gun's mounts. `gun` is its row of shipyard_diagram.gd pin_layout.
static func draw_leader(on: CanvasItem, gun: Dictionary, ink: Color, ground: Color, k: float) -> void:
	on.draw_polyline(gun.leader, ink, Kit.wave_stroke(k))
	for at: Vector2 in gun.pins:
		on.draw_circle(at, 7.0 * k, ground)
		on.draw_arc(at, 7.0 * k, 0.0, TAU, 24, ink, Kit.wave_stroke(k), true)
		on.draw_circle(at, 2.5 * k, ink)


# The gun's icon and its name, on as many lines as it needs up to `end`. Gives the height of its row.
static func _name(items: Array[Dictionary], gun: Dictionary, icon: float, least: float, end: float, y: float, k: float, sizes := NAME_FS) -> float:
	var x := PAD.x * k + icon * k + GAP * k
	var name := _fit(str(gun.name).to_upper(), GS.sheet_name(), sizes, end - x, k)
	var row := maxf(least * k, name.lines.size() * name.h)
	items.append({"kind": "icon", "id": Icons.weapon(gun.kind), "r": Rect2(PAD.x * k, y + (row - icon * k) * 0.5, icon * k, icon * k), "col": Kit.colour(&"text"), "role": "gun"})
	for i: int in name.lines.size():
		_word(items, name.lines[i], GS.sheet_name(), name.fs, k, x, y + (row - name.lines.size() * name.h) * 0.5 + (i + 0.5) * name.h, Kit.colour(&"text"), GROUND, "name")
	return row


# The range strip on its middle line, from `left` to no further than `end`, on ground of this colour.
static func _hexes(items: Array[Dictionary], gun: Dictionary, left: float, end: float, mid: float, on: Color, k: float) -> void:
	var hexes := strip(gun.range, end - left, k)
	if not hexes.figures:
		end -= _width(str(gun.range), GS.num(), FS, k) + GAP * k
		hexes = strip(gun.range, end - left, k)
		_word(items, str(gun.range), GS.num(), FS, k, left + hexes.n * (hexes.w + HEX_GAP * k) - HEX_GAP * k + GAP * k, mid, Kit.colour(&"text"), on, "range")
	for i: int in hexes.n:
		var lit: bool = i < gun.range
		var face: Color = (LIT[0] if i < gun.best else LIT[0].lerp(GROUND, 0.4)) if lit else DARK[0]   # past its best range the aim falls off
		var r := Rect2(left + i * (hexes.w + HEX_GAP * k), mid - hexes.h * 0.5, hexes.w, hexes.h)
		items.append({"kind": "hex", "r": r, "col": face, "edge": face if lit else DARK[2]})
		var n := str(i + 1) if hexes.figures else ""
		_word(items, n, GS.sheet_medium(), FS, k, r.get_center().x - _width(n, GS.sheet_medium(), FS, k) * 0.5, mid, LIT[1] if lit else DARK[1], face, "hex")


# The card's foot from `y` down: the tags, which wrap onto the next row where one is full, and the quiet lines. Gives where it ends.
static func _tail(items: Array[Dictionary], gun: Dictionary, pills: Array, left: float, right: float, y: float, k: float) -> float:
	var x := left
	for tag: Array in pills:
		var word_w := _width(tag[1], GS.sheet_medium(), FS, k) + 5.0 * k if tag[1] != "" else 0.0
		var w := 32.0 * k + word_w + (_width(tag[2], GS.num(), FS, k) + 5.0 * k if tag[2] != "" else 0.0)
		if x > left and x + w > right:
			x = left
			y += 29.0 * k
		items.append({"kind": "pill", "r": Rect2(x, y, w, 24.0 * k)})
		items.append({"kind": "icon", "id": tag[0], "r": Rect2(x + 7.0 * k, y + 3.0 * k, 18.0 * k, 18.0 * k), "col": Kit.colour(tag[3]), "role": "tag"})
		_word(items, tag[1], GS.sheet_medium(), FS, k, x + 30.0 * k, y + 12.0 * k, Kit.colour(&"text"), PILL, "tag")
		_word(items, tag[2], GS.num(), FS, k, x + 30.0 * k + word_w, y + 12.0 * k, Kit.colour(tag[3]), PILL, "tag")
		x += w + 6.0 * k
	y += (24.0 if x > left else -GAP) * k

	for line: Array in [[STOPPED if gun.stop else "", &"text_quiet", "stopped"], [str(gun.get("line", "")), &"bad" if gun.get("blocked", false) else &"text_quiet", "line"]]:
		var said := _fit(line[0], GS.sheet_medium(), [FS], right - left, k)
		for i: int in said.lines.size():
			y += GAP * k if i == 0 else 0.0
			_word(items, said.lines[i], GS.sheet_medium(), FS, k, left, y + said.h * 0.5, Kit.colour(line[1]), GROUND, line[2])
			y += said.h
	return y


static func _width(text: String, font: Font, fs: float, k: float) -> float:
	return font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.px(fs, k)).x


# The first of these sizes at which the words fit on one line, else as many lines as they need at the last.
static func _fit(text: String, font: Font, sizes: Array, room: float, k: float) -> Dictionary:
	var fs: float = sizes.reduce(func(best: float, size: float) -> float: return best if _width(text, font, best, k) <= room else size)
	var lines: Array[String] = []
	for word in text.split(" ", false):
		if lines.is_empty() or _width(lines[-1] + " " + word, font, fs, k) > room:
			lines.append(word)
		else:
			lines[-1] += " " + word
	return {"lines": lines, "fs": fs, "h": font.get_height(Kit.px(fs, k))}


# Seats a word on its middle line, where there is one.
static func _word(items: Array[Dictionary], text: String, font: Font, fs: float, k: float, x: float, mid: float, col: Color, on: Color, role: String) -> void:
	var h := font.get_height(Kit.px(fs, k))
	if text != "":
		items.append({"kind": "word", "t": text, "font": font, "fs": fs, "r": Rect2(roundf(x), roundf(mid - h * 0.5), _width(text, font, fs, k), h), "col": col, "on": on, "role": role})


func _draw() -> void:
	for it: Dictionary in art.items:
		var r: Rect2 = it.r
		match it.kind:
			"word":
				draw_string(it.font, Vector2(r.position.x, r.position.y + it.font.get_ascent(Kit.px(it.fs, _k))), it.t, HORIZONTAL_ALIGNMENT_LEFT, -1, Kit.px(it.fs, _k), it.col)
			"icon":
				draw_texture_rect(Icons.glyph(it.id, it.role != "gun"), r, false, it.col)
			"pill":
				draw_style_box(Kit.art_box("t3_pill", _k), r)
			"arc":   # the yard's arc art is painted bow left, port down: half a turn, as on the gun's row
				draw_texture_rect(spec.arc_art, Rect2(r.position, -r.size), false)
			"art":
				draw_texture_rect(spec.pierce_art, r, false)
			"panel":
				draw_style_box(Kit.art_box("t3_recess", _k), r)
				draw_texture_rect(Kit.art_texture("t3_hex_floor", _k), r.grow(-3.0 * _k), true)
			"rule":
				draw_rect(r, it.col)
			"bar":
				var full := roundf(r.position.x + r.size.x * FULL)
				draw_rect(r, Kit.colour(&"groove"))
				Kit.draw_fill(self, Rect2(r.position, Vector2(r.size.x * it.fill, r.size.y)), it.col, _k)
				draw_rect(r, Kit.colour(&"edge"), false, maxf(1.0, _k))
				draw_rect(Rect2(full, r.position.y - 3.0 * _k, maxf(1.0, 2.0 * _k), r.size.y + 6.0 * _k), Kit.colour(&"edge_lit"))
			"pip":
				Kit.draw_diamond(self, r.get_center(), r.size.x * 0.5, it.col, _k)
			"plate":
				var cut := Vector2(Kit.CHAMFER_SLOPE, 1.0) * r.size.y * 0.3
				var a := r.position
				var b := r.end
				draw_colored_polygon(PackedVector2Array([Vector2(a.x + cut.x, a.y), Vector2(b.x, a.y), Vector2(b.x, b.y - cut.y), Vector2(b.x - cut.x, b.y), Vector2(a.x, b.y), Vector2(a.x, a.y + cut.y)]), it.col)
			"hex":
				var points := PackedVector2Array(HEX.map(func(p: Vector2) -> Vector2: return r.get_center() + p * r.size))
				draw_colored_polygon(points, it.col)
				draw_polyline(points + PackedVector2Array([points[0]]), it.edge, maxf(1.0, _k), true)
