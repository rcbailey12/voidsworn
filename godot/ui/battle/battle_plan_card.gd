extends Control
## EDA-3. Refresh on battle or pick changes. Only the close request leaves this card.
signal close_requested

const ThreatWatch := preload("res://ui/battle/threat_watch.gd")
const BossReadout := preload("res://ui/battle/boss_readout.gd")
const DeckParts := preload("res://ui/battle/deck_parts.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const Hulls := preload("res://render/hull_table.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")
const Scale := preload("res://ui/ui_scale.gd")
const KeyBindings := preload("res://ui/theme/key_bindings.gd")
const ModalFocus := preload("res://ui/theme/modal_focus.gd")
const RED := Color("#ff5530")
const INK := Color("#090c10")
const IVORY := Kit.UiF2.HULL_FILL
const STEEL := Color("#b8c3ce")
const GREEN := GS.VERD
const TIGHT_HEIGHT := 62.0 + 156.0 + 5.0  # heading, diagram and bottom inset
var spec := {}
var layout := {}
var ships := {}
var k := 1.0
var hot := false
var full_height := 0.0
var _full_bounds := Vector2.ZERO
var _tight := false

func setup(R, picked_id: String, scale_k := 1.0) -> void:
	setup_spec(spec_for(R, picked_id), scale_k)

static func spec_for(R, picked_id: String) -> Dictionary:
	var p := ThreatWatch.plan(R, picked_id)
	if not p.is_empty():
		p.player = _code(ThreatWatch._ship(R, picked_id))
		var foe: Variant = R._unitById(p.unit)
		p.enemy = _code(foe)
		var kit := BossReadout.read(R, foe, p)
		if not kit.is_empty(): p["kit"] = kit
	return p

func setup_spec(p: Dictionary, scale_k := 1.0) -> void:
	hot = false
	spec = p
	var masks := {}
	visible = not spec.is_empty()
	if visible:
		for code: String in [spec.player, spec.enemy]:
			var path := Icons.DIR + "ships_top/" + code + ".png"
			if code != "" and ResourceLoader.exists(path): masks[code] = load(path)
	ships = masks
	k = scale_k
	_tight = false
	layout = seats(spec)
	_full_bounds = layout.bounds.size if not layout.is_empty() else Vector2.ZERO
	custom_minimum_size = _full_bounds * k if visible else Vector2.ZERO
	size = custom_minimum_size
	full_height = (_full_bounds * k).y
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	if not mouse_exited.is_connected(_cool): mouse_exited.connect(_cool)
	queue_redraw()

static func _code(u) -> String:
	return "" if u == null else Hulls.template_code(u.fac, u.cls, str(u.get("tpl", "")), Hulls.reviewed_ships())

# All seats in design pixels. Regions contain the disjoint boxes that take ink or input.
static func seats(p: Dictionary, tight := false) -> Dictionary:
	if p.is_empty(): return {}
	var hunter: bool = p.kind == &"hunter"
	var wide: bool = p.form == &"broadside"
	var well := Rect2(10, 62, 480, 156 if hunter or tight else 176)
	var y := well.end.y
	var mid := 131.0 if wide else (140.0 if hunter or tight else 156.0)
	var bow := Vector2.UP if wide else Vector2.LEFT
	var foe := Vector2(271, 98) if wide else Vector2(268, mid)
	var point := foe - bow * (50 if wide else 106)
	var clock := hunter and p.has("hunt_clock")
	var boxes := {
		"badge": Rect2(4, 4, 54, 54), "role": Rect2(68, 4, 150, 22), "name": Rect2(68, 26, 220 if clock else 244, 32),
		"close": Rect2(458, 13, 34, 36), "shield": Rect2(294, 30, 75, 25) if clock else Rect2(315, 5, 138, 24),
		"hull": Rect2(378, 30, 75, 25) if clock else Rect2(315, 30, 138, 25),
		"kill": Rect2(18, 68, 120, 31), "rear": Rect2(230, y - 43, 82, 31) if wide else Rect2(346, 68, 136, 31),
		"you": Rect2(30, mid - 15, 47, 30), "cross": Rect2(78, mid - 31, 64, 62),
		"foe": Rect2(foe - Vector2(23, 32), Vector2(46, 64)) if wide else Rect2(foe - Vector2(52, 23), Vector2(104, 46)),
		"take": Rect2(16, y - 41, 181, 34), "gain": Rect2(323, y - 50, 161, 45),
	}
	# In the broadside form YOU TAKE already shows the side gun. Join the stern title to its figures.
	var callout: Rect2 = boxes.gain.expand(Vector2(205, y - 50)) if wide else boxes.gain
	if clock: boxes.clock = Rect2(223, 4, 218, 22)
	if not wide: boxes.flank = Rect2(387, mid - 21, 76, 42)
	if not wide and not p.side_guns.is_empty(): boxes.side = Rect2(202, y - 50, 115, 45)
	var tips := {"name": p.name, "close": "Close",
		"take": "Before shields and armor.", "side": p.side_guns.get("name", ""), "gain": "Hull damage only."}
	if clock: tips.clock = "This battle sets it back to 0 unless you retreat."
	for gun: Dictionary in p.rear_turrets: tips.gain += "\n%s  %s" % [gun.name, gun.fig]
	tips.rear = tips.gain
	var words := {"role": "HUNTER" if hunter else "SECTOR BOSS", "name": str(p.name).to_upper(),
		"hull": str(roundi(p.hp)), "shield": str(roundi(p.sh)), "kill": "KILL ZONE", "rear": "WEAKSPOT" if wide else p.rear_title,
		"line": p.rear_line, "gain": "YOU DEAL +%d%%" % p.you_deal_pct}
	if clock: words.clock = "%d/%d" % [floori(p.hunt_clock), p.hunt_clock_full]
	if boxes.has("side"):
		words.side = "ALL AROUND" if p.side_guns.arc == "T" else "FLANK GUNS"
		words.side_fig = p.side_guns.fig
	var spans := [DeckParts.ARCS.P, DeckParts.ARCS.S] if wide else [DeckParts.ARCS.F]
	if not p.kill_zone.is_empty(): words.take = "YOU TAKE %s DMG" % p.kill_zone.fig
	else:
		spans.clear()
		boxes.erase("kill")
		boxes.erase("take")
	var bar := Rect2(10, y + 7, 480, 52)
	var t: Dictionary = p.threat
	if t.has("cannon"): tips.kill = ThreatWatch.cannon_tip(t.cannon)
	if not tight and not t.is_empty():
		if not t.name.is_empty(): boxes.attack = Rect2(10, bar.position.y, 228, 52)
		boxes.timing = Rect2(238, bar.position.y, 92, 52)
		boxes.counter = Rect2(330, bar.position.y, 160, 52)
		words.attack = t.name.to_upper()
		words.fact = t.fact
		words.counter = t.counter + (" -%d%%" % t.cut if t.cut else "")
		if t.kind == &"gun":
			var strength: String = t.trait.to_upper()
			words.timing = strength.get_slice(" ", 0) if " " in strength else ""
			words.when = strength.trim_prefix(words.timing).strip_edges()
		else:
			var clock_lines := ThreatWatch.timing(t)
			words.timing = clock_lines[0]
			words.when = clock_lines[1]
		if t.kind == &"cannon":
			boxes.attack.size.x -= 28
			boxes.timing = boxes.timing.grow_side(SIDE_LEFT, 28)
			tips.kill = ThreatWatch.cannon_tip(t)
		elif t.kind == &"command":
			boxes.timing.size.x -= 6
			boxes.counter = boxes.counter.grow_side(SIDE_LEFT, 6)
		tips.attack = t.name if t.kind == &"gun" else t.say
		tips.timing = t.say + ("\n" + tips.kill if tips.has("kill") else "")
		tips.counter = t.when_tip
	return {"bounds": Rect2(0, 0, 500, TIGHT_HEIGHT if tight else y + 67), "head": Rect2(4, 4, 492, 54), "well": well, "bar": bar, "callout": callout,
		"boxes": boxes, "words": words, "tips": tips, "bow": bow, "point": point, "wide": wide, "spans": spans}

# Floor compact scaling at the display's 1.0x design density (1.0 at 1080p, 2.0 at 4K) so 17 design px stays readable.
static func min_scale(scale_k: float) -> float:
	var base_k := scale_k / clampf(Scale.player, Scale.PLAYER_MIN, Scale.PLAYER_MAX)
	return minf(scale_k, maxf(1.0, base_k))

# Never trim a unique threat. Reflow by dropping an empty or repeated strip before scaling down, never below the readable floor.
func fit_above_deck(room: float, scale_k: float, can_trim: bool) -> void:
	if spec.is_empty(): return
	full_height = (_full_bounds * scale_k).y
	var tight := can_trim and room < full_height
	var fit := clampf(room / TIGHT_HEIGHT, min_scale(scale_k), scale_k) if tight else scale_k
	if _tight == tight and is_equal_approx(k, fit): return
	k = fit
	_tight = tight
	layout = seats(spec, tight)
	custom_minimum_size = layout.bounds.size * k
	size = custom_minimum_size
	queue_redraw()

func _get_tooltip(at: Vector2) -> String:
	for key in layout.get("boxes", {}):
		if layout.boxes[key].has_point(at / k): return layout.tips.get(key, "")
	return ""

func _cool() -> void:
	hot = false
	queue_redraw()

func _ready() -> void:
	focus_mode = FOCUS_ALL
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)

static func _activates(event: InputEvent) -> bool:
	if not event.is_action_pressed("ui_accept"): return false
	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.get_modifiers_mask() != 0: return false
		var code := int(ke.keycode) if ke.keycode != KEY_NONE else int(ke.physical_keycode)
		if code == KEY_SPACE and not KeyBindings.space_is_smart(): return false
		var act := KeyBindings.action_for_key(code)
		if code != KEY_SPACE and act != &"" and act != &"vs_confirm": return false
	return true

func _gui_input(event: InputEvent) -> void:
	if ModalFocus.covered(self): return
	if _activates(event):
		accept_event()
		release_focus()
		close_requested.emit()
		return
	if event is InputEventMouse and not layout.is_empty():
		var over: bool = layout.boxes.close.has_point((event as InputEventMouse).position / k)
		if over != hot:
			hot = over
			queue_redraw()
		if event is InputEventMouseButton and (event as InputEventMouseButton).pressed:
			if (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
				accept_event()
				release_focus()
				if hot: close_requested.emit()
			elif has_focus():
				release_focus()

# Measure in actual font pixels, including fractional UI scales. Only the name can be ellipsized.
func _text(r: Rect2, value: String, col: Color, px := 17, font: Font = GS.sheet_medium(), align := HORIZONTAL_ALIGNMENT_CENTER, least := 17, trim := false) -> void:
	if value.is_empty(): return
	var fs := Kit.px(px, k)
	var w := floorf(r.size.x * k)
	while fs > Kit.px(least, k) and font.get_string_size(value, align, -1, fs).x > w: fs -= 1
	if trim and font.get_string_size(value, align, -1, fs).x > w:
		while not value.is_empty() and font.get_string_size(value + "...", align, -1, fs).x > w:
			value = value.left(-1).strip_edges(false, true)
		value = value + "..." if not value.is_empty() else ""
	_write(r, value, col, font, align, fs)

func _write(r: Rect2, value: String, col: Color, font: Font, align: HorizontalAlignment, fs: int) -> void:
	var base := r.get_center().y * k + (font.get_ascent(fs) - font.get_descent(fs)) * 0.5
	draw_set_transform(Vector2.ZERO)
	draw_string(font, Vector2(r.position.x * k, base).round(), value, align, floorf(r.size.x * k), fs, col)
	draw_set_transform(Vector2.ZERO, 0, Vector2.ONE * k)

func _icon(id: String, r: Rect2, col: Color) -> void:
	if id != "": draw_texture_rect(Icons.glyph(id), r, false, col)

func _diamond(c: Vector2, radius: float, col: Color, fill := 1.0) -> void:
	var d := PackedVector2Array([c + Vector2.UP * radius, c + Vector2.RIGHT * radius, c + Vector2.DOWN * radius, c + Vector2.LEFT * radius])
	if fill >= 1: draw_colored_polygon(d, col)
	elif fill > 0: draw_colored_polygon(PackedVector2Array([d[0], d[2], d[3]]), col)
	d.append(d[0])
	draw_polyline(d, col if fill > 0 else STEEL, 1, true)

func _head(b: Dictionary, w: Dictionary) -> void:
	var hunter: bool = spec.kind == &"hunter"
	var tone := GS.HUNTER if hunter else RED
	draw_rect(b.badge, tone)
	if hunter: _diamond(b.badge.get_center(), 15, INK)
	else: _icon("crown", b.badge, INK)
	_text(b.role, w.role, tone, 21, GS.sheet_name(), HORIZONTAL_ALIGNMENT_LEFT)
	_text(b.name, w.name, IVORY, 30, GS.sheet_name(), HORIZONTAL_ALIGNMENT_LEFT, 17, true)
	if b.has("clock"):
		_text(Rect2(223, 4, 102, 22), "HUNT CLOCK", IVORY)
		for i in spec.hunt_clock_full: _diamond(Vector2(335 + 18 * i, 16), 7, tone, spec.hunt_clock - i)
		_text(Rect2(399, 4, 42, 22), w.clock, IVORY, 19, GS.num_bold())
	for id: String in ["shield", "hull"]:
		var r: Rect2 = b[id]
		var col := GS.GLACIER if id == "shield" else IVORY
		_icon(id, Rect2(r.position, Vector2(24, 24)), col)
		if b.has("clock"): _text(r.grow_side(SIDE_LEFT, -27), w[id], col, 19, GS.num_bold(), HORIZONTAL_ALIGNMENT_LEFT)
		else:
			_text(Rect2(r.position + Vector2(24, 0), Vector2(64, 24)), id.to_upper(), col)
			_text(Rect2(r.end - Vector2(48, 24), Vector2(48, 24)), w[id], col, 19, GS.num_bold(), HORIZONTAL_ALIGNMENT_RIGHT)
	draw_style_box(Kit.cmd_box("", "hover" if hot or has_focus() else "normal", 1.0), b.close)
	_icon("cancel", b.close.grow(-4), IVORY)

func _ship(code: String, r: Rect2, dir: Vector2, col: Color) -> void:
	var tex: Texture2D = ships.get(code)
	if tex == null:
		Kit.draw_hull_pip(self, r.get_center(), dir, r.size.x if dir.y == 0 else r.size.y, col, 1.0)
		return
	var room := r.size if dir.y == 0 else Vector2(r.size.y, r.size.x)
	var dim := tex.get_size() * minf((room.x - 4) / tex.get_width(), (room.y - 4) / tex.get_height())
	draw_set_transform(r.get_center() * k, dir.angle(), Vector2.ONE * k)
	for offset: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		draw_texture_rect(tex, Rect2(-dim / 2 + offset * 1.6, dim), false, INK)
	draw_texture_rect(tex, Rect2(-dim / 2, dim), false, col)
	draw_set_transform(Vector2.ZERO, 0, Vector2.ONE * k)

func _hex(points: PackedVector2Array, col: Color, weight: float) -> void:
	draw_colored_polygon(points, INK.lerp(col, weight))

func _map(b: Dictionary) -> void:
	var c: Vector2 = b.foe.get_center()
	var well: Rect2 = layout.well
	var spans: Array = layout.spans
	draw_rect(well, INK)
	for row in 8:
		for column in 19:
			var at := well.position + Vector2(14 + (column + (row % 2) * 0.5) * 26, 16 + row * 22.5)
			if not well.grow(-13).has_point(at): continue
			var angle := rad_to_deg(layout.bow.angle_to(at - c))
			var danger := spans.any(func(a): return angle >= a[0] and angle <= a[1])
			var col := GREEN if absf(angle) > DeckParts.ARCS.S[1] else (RED if danger else STEEL)
			var weight := clampf(1.1 - at.distance_to(c) / 235, 0.22, 0.82) if col != STEEL else 0.09
			_hex(DeckParts.hexagon(at, 14.1), col, weight)
	for span: Array in spans:
		for edge: float in span:
			var ray: Vector2 = layout.bow.rotated(deg_to_rad(edge))
			var end := Geometry2D.segment_intersects_segment(c, c + ray * 500, well.position, Vector2(well.end.x, well.position.y))
			if end == null: end = Geometry2D.segment_intersects_segment(c, c + ray * 500, Vector2(well.position.x, well.end.y), well.end)
			if end != null: draw_line(c, end, RED, 2, true)
	var you: Vector2 = b.cross.get_center()
	var start := you + Vector2(23, 8 if layout.wide else -18)
	var tip: Vector2 = layout.point
	var a := start + (Vector2(48, -32) if layout.wide else Vector2(31, -67))
	var z := tip + (Vector2(-44, -1) if layout.wide else Vector2(-51, -73))
	var count := 10 if layout.wide else 17
	for i in count:
		var segment := start.bezier_interpolate(a, z, tip, float(i) / count)
		draw_line(segment, start.bezier_interpolate(a, z, tip, float(i + 1) / count), INK, 8, true)
		draw_line(segment, start.bezier_interpolate(a, z, tip, (i + 0.68) / count), GREEN, 4, true)
	var back := tip.direction_to(z) * 17
	var arrow := PackedVector2Array([tip, tip + back.rotated(0.5), tip + back.rotated(-0.5)])
	draw_polyline(arrow + PackedVector2Array([tip]), INK, 4, true)
	draw_colored_polygon(arrow, GREEN)
	_ship(spec.enemy, b.foe, layout.bow, STEEL)
	if b.has("flank"): _ship(spec.player, b.flank, Vector2.LEFT, Color(IVORY, 0.78))
	if not spans.is_empty(): _icon("reticle", b.cross, IVORY)
	_ship(spec.player, b.cross.grow(-7), Vector2.RIGHT, IVORY)

func _two(r: Rect2, top: String, bottom: String, col: Color, accent: Color, heading := false) -> void:
	var h := r.size.y * 0.5
	_text(Rect2(r.position, Vector2(r.size.x, h)), top, col, 21 if heading else 17, GS.sheet_name() if heading else GS.sheet_medium())
	_text(Rect2(r.position + Vector2(0, h), Vector2(r.size.x, h)), bottom, accent, 20, GS.sheet_name() if heading or bottom.length() > 6 else GS.num_bold())

func _bar(b: Dictionary, w: Dictionary) -> void:
	var t: Dictionary = spec.threat
	if t.is_empty(): return
	draw_rect(layout.bar, INK)
	for left in [true, false]:
		if left and not b.has("attack"): continue
		var r: Rect2 = b.attack if left else b.counter
		var x := r.position.x
		var end := r.end.x
		var y := r.position.y
		var edge := [Vector2(x+8,y), Vector2(end-10,y), Vector2(end,y+26), Vector2(end-10,y+52),
			Vector2(x+8,y+52), Vector2(x,y+44), Vector2(x,y+8)] if left else [
			Vector2(x,y), Vector2(end-8,y), Vector2(end,y+8), Vector2(end,y+44), Vector2(end-8,y+52), Vector2(x,y+52), Vector2(x+12,y+26)]
		draw_colored_polygon(PackedVector2Array(edge), RED if left else GREEN)
		var off := 8 if left else 14
		_icon(t.icon if left else t.counter_icon, Rect2(x+off, y+13, 26, 26), INK)
		var text := r.grow_individual(-39 if left else -40, -2, -14 if left else -8, -2)
		_two(text, w.attack if left else "COUNTER", w.fact if left else w.counter, INK, INK, true)
	if w.timing == "": _text(b.timing, w.when, IVORY, 21, GS.sheet_name())
	else: _two(b.timing.grow(-2), w.timing, w.when, IVORY, IVORY, true)

func _draw() -> void:
	if layout.is_empty(): return
	var b: Dictionary = layout.boxes
	var w: Dictionary = layout.words
	draw_set_transform(Vector2.ZERO, 0, Vector2.ONE * k)
	draw_style_box(Kit.shared_box("t3_frame_utility", 1.0), layout.bounds)
	_head(b, w)
	_map(b)
	for key: String in ["kill", "you", "take", "gain", "rear", "side"]:
		if not b.has(key): continue
		var r: Rect2 = b[key]
		draw_rect(layout.callout if key == "gain" else r, INK)
		match key:
			"side": _two(r, w.side, w.side_fig, STEEL, IVORY)
			"gain":
				draw_rect(layout.callout, GREEN, false, 1.5)
				_two(r, w.line, w.gain, IVORY, GREEN)
			"take":
				draw_rect(r, RED, false, 1.5)
				_text(r, w.take, IVORY, 19)
			"you": _text(r, "YOU", IVORY, 23, GS.sheet_name())
			_: _text(r, w[key], IVORY, 27, GS.sheet_name())
	if not _tight: _bar(b, w)
