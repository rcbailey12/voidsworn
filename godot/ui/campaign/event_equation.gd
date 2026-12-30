extends RefCounted
## Issue 4780: an event choice reads as one equation, flush with its row's right edge: what it costs, an arrow, what it pays.
## campaign_ui.gd _event_outcome_chips says what a choice does, one row an effect: [words, accent, ink, hover, field]. In a field:
##   side: "cost", "gain", "then" (after a win) or "flat" (neither). A field with only a side is said on the label's hover.
##   icon, fig, word: a KEEL mark (or "hunter", the diamond), the figure, a caption   tone: a T3Kit pill tone   odds, count: "60%", "x3"
##   hull, lose: an outline's code and its striped share   of: the fleet's size when one ship is picked at random   flag: the flagship's
##   pips: the Hunter clock [before, after, full]   next: a later encounter   cut: the icon struck out   line: 1 for a second line
##   also: [icon, figure] once more   hover: words that replace row[3]

const T3 := preload("res://ui/theme/t3_kit.gd")
const Kit := preload("res://ui/theme/orders_kit.gd")
const Gauge := preload("res://ui/theme/t3/t3_hull_gauge.gd")
const HullTable := preload("res://render/hull_table.gd")
const GAP := 8.0            # design px between two parts of an equation
const LABEL_MIN := 220.0    # the least a label keeps beside it
const LEAD := 30.0          # the number or the lock at the row's left
const IVORY := Color("#efe9dc")
const INK := Color("#12151a")
const DARK := Color("#141920")   # the face of the kit's pill

## The marks that no icon covers, in the kit's own strokes. face is the colour of the pill under them.
class Mark extends Control:
	const BOX := {"hunter": Vector2(16, 18), "flag": Vector2(12, 18), "bracket": Vector2(8, 24), "pips": Vector2(50, 18), "next": Vector2(58, 22), "low": Vector2(18, 18), "top": Vector2(18, 18), "disc": Vector2(16, 18), "sep": Vector2(2, 18)}
	var kind: String; var k: float; var ink: Color; var face: Color; var pips: Array; var stops: int; var share: float

	func _init(kind_: String, k_: float, ink_: Color, face_: Color, pips_: Array, stops_ := 2, share_ := 0.5) -> void:
		kind = kind_; k = k_; ink = ink_; face = face_; pips = pips_; stops = maxi(1, stops_); share = share_
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var box: Vector2 = BOX[kind]
		custom_minimum_size = Vector2(Kit.px(float(18 + stops * 20) if kind == "next" else box.x, k), Kit.px(box.y, k))

	# A box with its left or right corners cut to a point: half a diamond, or a hex when it is drawn narrow.
	static func point(on: Control, box: Rect2, col: Color, left := 99, right := 99, detail := 1, ring := 0) -> void:
		var style := StyleBoxFlat.new()
		style.bg_color = col; style.border_color = col; style.draw_center = ring == 0; style.set_border_width_all(ring)
		style.corner_detail = detail
		style.corner_radius_top_left = left; style.corner_radius_bottom_left = left
		style.corner_radius_top_right = right; style.corner_radius_bottom_right = right
		on.draw_style_box(style, box)

	func _draw() -> void:
		var c := size * 0.5
		match kind:
			"hunter", "flag":
				for coat: Array in [[0.0, INK], [1.4, ink]]: T3.draw_diamond(self, c, c.x - coat[0] * k, coat[1], k)
			"bracket":
				point(self, Rect2(Vector2.ZERO, size), ink, 0, 0)
				point(self, Rect2(0, 2 * k, size.x - 2 * k, size.y - 4 * k), face, 0, 0)
			"pips":   # what stays is quiet, what this choice adds is bright, and what it takes away is a bright empty diamond
				var low: float = minf(pips[0], pips[1]); var high: float = maxf(pips[0], pips[1])
				for i in int(pips[2]):
					var at := Vector2((i + 0.5) * size.x / pips[2], c.y)
					T3.draw_diamond(self, at, 5.5 * k, ink if high > i and low < i + 1 and high > low else face.lerp(ink, 0.5), k)
					T3.draw_diamond(self, at, 3.5 * k, face, k)
					for half in 2:   # some commanders' clocks move by half a step
						var col := face.lerp(ink, 0.5) if low > i + half * 0.5 else (ink if pips[1] > i + half * 0.5 else face)
						if col != face: point(self, Rect2(at + Vector2((half - 1) * 5.5, -5.5) * k, Vector2(5.5, 11) * k), col, 0 if half else 99, 99 if half else 0)
			"next":   # each stop on the way, then the lit one
				for i in stops + 1:
					draw_set_transform(Vector2((9 + i * 20) * k, c.y), 0.0, Vector2(0.577, 1))
					for r: float in [9.0] if i == stops else [8.0, 6.4]: point(self, Rect2(-r * k / 0.577, -r * k * 0.866, 2 * r * k / 0.577, r * k * 1.732), face if r == 6.4 else ink)
				draw_set_transform(Vector2.ZERO)
				var font: Font = T3.GS.num(); var tall := Kit.px(17, k)
				draw_string(font, Vector2((stops * 20 - 1) * k, c.y + (font.get_ascent(tall) - font.get_descent(tall)) * 0.5), "?", HORIZONTAL_ALIGNMENT_CENTER, 20 * k, tall, face)
			"low", "top":
				var w := size.x * 0.27; var g := size.x * 0.095; var t := minf(maxf(1.0, 1.3 * k), w * 0.34)
				for i in 3:
					var h: float = size.y * [0.39, 0.67, 0.94][i]; var r := Rect2(i * (w + g), size.y - h, w, h); point(self, r, ink, 0, 0)
					if i != (0 if kind == "low" else 2) and r.size.x > 2.0 * t and r.size.y > 2.0 * t: point(self, r.grow(-t), face, 0, 0)
			"disc":
				var r := minf(c.x, c.y) - 0.5 * k; var ri := r - 0.5; var f := clampf(share, 0.0, 1.0)
				point(self, Rect2(c - Vector2(ri, ri), Vector2(2.0 * ri, 2.0 * ri)), ink if f >= 0.999 else face, 99, 99, 16)
				if f > 0.001 and f < 0.999:
					draw_set_transform(c, 0.0); point(self, Rect2(0.0, -ri, ri, 2.0 * ri), ink, 0, 99, 16)
					if not is_equal_approx(f, 0.5):
						draw_set_transform(c, (f - (0.5 if f > 0.5 else 0.0)) * TAU)
						point(self, Rect2(0.0, -ri, ri, 2.0 * ri), ink if f > 0.5 else face, 0, 99, 16)
					draw_set_transform(Vector2.ZERO)
				point(self, Rect2(c - Vector2(r, r), Vector2(2.0 * r, 2.0 * r)), ink, 99, 99, 16, maxi(1, roundi(1.6 * k)))
			"sep":
				var w := minf(size.x, maxf(1.0, 1.2 * k))
				point(self, Rect2((size.x - w) * 0.5, 1.0 * k, w, maxf(1.0, size.y - 2.0 * k)), ink, 0, 0)

static func code(C, tpl: String) -> String:
	return HullTable.code_for(str(C.or_(C.HULLS[tpl].get("fac"), C.RUN["fac"])), str(C.HULLS[tpl].get("cls", "")))

## The outline a cost shows: the flagship ("flag"), the ship dmgBig hits ("heavy"), else the biggest that nobody takes for the flagship.
static func outline(C, who := "") -> String:
	var flag = C.flagshipOf()
	var fleet: Array = C.RUN["fleet"].filter(func(ship) -> bool: return who == "heavy" or is_same(ship, flag) == (who == "flag"))
	var cp := func(ship) -> float: return float(C.or_(C.HULLS[ship["tpl"]].get("cp"), 1))
	var big: Array = C.ssort(C.RUN["fleet"].duplicate() if fleet.is_empty() else fleet, func(a, b): return cp.call(b) - cp.call(a))
	return "" if big.is_empty() else code(C, big[0]["tpl"])

## The field of a hit on one ship picked at random, the flagship included. With one ship there is no draw, so the hit is certain.
static func one_of(C, lose: float) -> Dictionary:
	var n: int = C.RUN["fleet"].size()
	var it := "bio-ship" if C._is_chorus() else "ship"
	var loss := " up to %s of its full %s" % [C.pct(lose), "carapace" if C._is_chorus() else "hull"]
	return {"side": "cost", "hull": outline(C), "lose": lose, "of": n, "fig": "-" + C.pct(lose), "hover": "Your only %s loses%s and cannot be destroyed." % [it, loss]
		if n < 2 else "One of your %d %ss loses%s. The %s is picked at random and cannot be destroyed." % [n, it, loss, it]}

## The label and its equation, sharing inside px. What has no pill is said on the label's hover, unless small already says it.
static func head(ui, label: Label, chips: Array, small: String, off: bool, inside: float) -> HBoxContainer:
	var row := _box(HBoxContainer.new(), Kit.px(GAP, ui.k))
	var said := PackedStringArray()
	var sum := _box(VBoxContainer.new(), Kit.px(6, ui.k))
	var fields := []
	for chip: Array in chips:
		if chip[4].size() > 1:
			fields.append(chip[4])
			sum.add_child(_pill(ui, chip, off))
			var win: Array = chip[4].get("win", [])
			if not win.is_empty(): fields.append({"side": "then"}); sum.add_child(_win_pill(ui, win, off))
		elif chip[3] != "" and not small.contains(chip[3]): said.append(chip[3])
	var words: Control = label if said.is_empty() else ui._condition_chip(label, " ".join(said))
	words.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sum.name = "Equation"
	for part: Control in [words, sum]: row.add_child(part)
	row.ready.connect(_arrange.bind(sum, label, fields, inside, ui.k), CONNECT_ONE_SHOT)   # a pill has its size only in the tree, where the theme is
	return row

static func _box(box: BoxContainer, gap: int) -> BoxContainer:
	box.alignment = BoxContainer.ALIGNMENT_END if box is HBoxContainer else BoxContainer.ALIGNMENT_CENTER
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", gap)
	return box

static func _arrange(sum: VBoxContainer, label: Label, fields: Array, inside: float, k: float) -> void:
	var font := label.get_theme_font("font"); var tall := label.get_theme_font_size("font_size")
	var gap := Kit.px(GAP, k)
	var keep := Kit.px(LABEL_MIN, k)   # and more when the label would need a third line
	while keep < inside * 0.6 and font.get_multiline_string_size(label.text, HORIZONTAL_ALIGNMENT_LEFT, keep, tall).y > font.get_height(tall) * 2.5: keep += gap
	var room := inside - gap - keep
	var groups := {}   # line -> [what it costs, what it pays, what a win pays on top]
	var pills := sum.get_children()
	for i in pills.size():
		sum.remove_child(pills[i])
		if pills[i].get_combined_minimum_size().x + (Kit.px(24, k) if fields[i]["side"] in ["gain", "then"] else 0.0) > room:
			for g: Node in pills[i].find_children("*", "Control", true, false):
				if g.has_meta("opt_hull"): g.get_parent().remove_child(g); g.free()
		groups.get_or_add(fields[i].get("line", 0), [[], [], []])[{"gain": 1, "then": 2}.get(fields[i]["side"], 0)].append(pills[i])
	for level: int in groups:
		var paid := range(fields.size()).any(func(i: int) -> bool: return fields[i]["side"] == "cost" and fields[i].get("line", 0) == level)
		for side: int in [1, 2]:
			if paid and not groups[level][side].is_empty(): groups[level][side].push_front(T3.glyph(k, &"chevron"))
		for parts: Array in lines(groups[level], gap, room):
			sum.add_child(_box(HBoxContainer.new(), gap))
			for part: Control in parts: sum.get_child(-1).add_child(part)

## Which parts go on which line: one line if they all fit the room beside the label, else a line for each group.
static func lines(groups: Array, gap: float, room: float) -> Array:
	var wide := func(parts: Array) -> float: return parts.reduce(func(sum: float, p: Control) -> float: return sum + p.get_combined_minimum_size().x + gap, -gap)
	var all: Array = groups.reduce(func(sum: Array, group: Array) -> Array: return sum + group, [])
	if wide.call(all) <= room: return [all]
	var out := []
	for group: Array in groups:
		if not group.is_empty(): out.append([])
		for part: Control in group:
			if not out[-1].is_empty() and not (out[-1].size() == 1 and out[-1][0].has_meta("glyph")) and wide.call(out[-1] + [part]) > room: out.append([])
			out[-1].append(part)
	return out

static func _pill(ui, chip: Array, off: bool) -> Control:
	var k: float = ui.k
	var field: Dictionary = chip[4]
	var side: String = field["side"]
	var light := side in ["gain", "then"] and not off   # a gain is a light pill (rule 9.20). A locked row stays dark and dim.
	var tone: StringName = field.get("tone", {"cost": &"bad", "flat": &"neutral"}.get(side, &"good"))
	var ink: Color = T3.colour(&"text_dim") if off else (INK if light else T3.colour(tone))
	var hue: StringName = &"hunter" if field.get("icon") == "hunter" else tone
	var mark: Color = ink if off else T3.colour(hue).darkened((0.35 if hue == &"hunter" else 0.6) if light else 0.0)
	var shell := T3.stat_pill("", "", &"neutral" if off or light else tone, "", k)
	shell.set_meta("tactical_chip", true)
	shell.set_meta("outcome_words", chip[0])
	if light: shell.self_modulate = Color.WHITE; shell.draw.connect(_ivory.bind(shell, k))   # the tone would tint the light face too
	var row := shell.get_child(0)
	var say := func(words: String, figure := false) -> void:
		if words == "": return
		row.add_child(T3._pill_figure(words, tone) if figure else T3._pill_caption(words))
		if figure or off or light: row.get_child(-1).add_theme_color_override("font_color", ink)
	var next_val = field.get("next")
	var next_stops := maxi(1, int(next_val)) if (next_val is int or next_val is float) else 2
	var draw := func(kind: String, col: Color, share := 0.5) -> void: row.add_child(Mark.new(kind, k, ink if off else col, IVORY if light else DARK, field.get("pips", []), next_stops, share))
	var icon := func(id: String) -> void:
		var tex: TextureRect = T3._pill_icon(id, tone, k)
		if id == "hunter": draw.call(id, mark)
		if tex == null: return
		tex.self_modulate = mark
		if field.has("cut"): tex.draw.connect(func() -> void: T3.draw_vector(tex, tex.size * Vector2(0.1, 0.9), tex.size * Vector2(0.9, 0.1), Color.WHITE, k, 0.0, 1.0, false, false))
		row.add_child(tex)
	var odds := str(field.get("odds", ""))
	if odds != "": draw.call("disc", ink, odds.rstrip("%").to_float() / 100.0); say.call(odds); draw.call("sep", IVORY.lerp(INK, 0.7) if light else ink)
	var icon_id := str(field.get("icon", "")); var xp_first := icon_id == "xp_award"
	if xp_first: icon.call(icon_id)
	if str(field.get("rank", "")) != "": draw.call(str(field["rank"]), ink)
	if int(field.get("fleet", 0)) > 0: icon.call("fleet_pill"); say.call("x%d" % int(field["fleet"]))
	if field.has("hull"):   # thin stripes may happen and thick ones will. A ship to win has none.
		var lose: float = field.get("lose", 0.0)
		row.add_child(Gauge.new())
		row.get_child(-1).setup(k, {"code": field["hull"], "left": 1.0 - lose, "maybe" if field.get("of", 1) > 1 else "will": lose, "tone": &"groove" if light else &"hull"}, Vector2(58, 20))
		row.get_child(-1).size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.get_child(-1).modulate.a = 0.6 if off else 1.0
		if icon_id != "" and not field.has("lose"): row.get_child(-1).set_meta("opt_hull", true)
	if not xp_first: icon.call(icon_id)
	if field.get("of", 1) > 1:
		draw.call("bracket", T3.colour(&"danger"))
		say.call("1/%d" % field["of"])
	say.call(field.get("count", ""))
	if field.has("flag"): draw.call("flag", T3.colour(&"act_core"))
	say.call(field.get("fig", ""), true)
	for kind: String in ["pips", "next"]:
		if field.has(kind): draw.call(kind, mark if kind == "pips" else ink)
	say.call(field.get("word", ""))
	icon.call(field.get("also", [""])[0])
	say.call(field.get("also", ["", ""])[1], true)
	return ui._condition_chip(shell, field["hover"] if field.has("hover") else chip[3])

static func _win_pill(ui, win: Array, off: bool) -> Control:
	var k: float = ui.k; var shell := T3.stat_pill("", "", &"neutral", "", k)
	shell.set_meta("event_win", true); shell.mouse_filter = Control.MOUSE_FILTER_IGNORE; shell.focus_mode = Control.FOCUS_NONE
	if not off: shell.self_modulate = Color.WHITE; shell.draw.connect(_ivory.bind(shell, k))
	var row: Control = shell.get_child(0)
	for id: String in win:
		var tone: StringName = &"money" if id in ["coins", "bio_cost"] else &"good"
		var tex: TextureRect = T3._pill_icon(id, tone, k)
		if tex != null: tex.self_modulate = T3.colour(&"text_dim") if off else T3.colour(tone).darkened(0.6); row.add_child(tex)
	return shell

# The light face, over the dark one of the kit's pill and inside its rim. It is drawn narrow and stretched, so its corners cut at 60 degrees.
static func _ivory(shell: Control, k: float) -> void:
	shell.draw_set_transform(Vector2.ZERO, 0.0, Vector2(1.7, 1))
	Mark.point(shell, Rect2(Vector2(2 / 1.7, 2) * k, (shell.size - Vector2(4, 4) * k) / Vector2(1.7, 1)), IVORY, Kit.px(2.4, k), Kit.px(2.4, k))
