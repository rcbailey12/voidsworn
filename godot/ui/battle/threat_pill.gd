extends Control
## Issue 4799 (Pack 2 v2, slice E2): the boss warning pill. Red says what is coming, black says when, green says what answers it.
## It draws what threat_watch.gd read() found and asks the rules nothing. hud.gd seats it. Its one fade in is the only motion.

signal pressed

const GS := preload("res://ui/theme/glass_shell.gd")
const Kit := preload("res://ui/theme/t3_kit.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const KeyBindings := preload("res://ui/theme/key_bindings.gd")
const ModalFocus := preload("res://ui/theme/modal_focus.gd")

const RED := Color("#ff5530")
const RED_INK := Color("#170805")
const BLACK := Color("#07090c")
const IVORY := Color("#f4f0ea")
const GREEN := GS.VERD
const GREEN_INK := Color("#07120e")
# design px
const TALL := 56.0
const POINT := 14.0   # how far a segment points into the next one
const PAD := 8.0
const GLYPH := 32.0   # the KEEL grid, one to one at 1080. It holds its own 4 px margin
const GAP := 5.0
const CHAMFER := 7.0
const LEAST := 17.0   # RULEBOOK 9.4
const Watch := preload("res://ui/battle/threat_watch.gd")
const FADE := 0.3     # seconds

var info := {}
var spec := {}
var _fitted := []     # what spec was laid out for


## Every mark of the pill in real px, for read()'s answer at UI scale k. Words come down to 17 px, together, to fit the room. Past
## that it stays too wide, and the caller finds it a wider line. {} for no threat, else size, outline and the segments:
## {id, fill, ink, shape, box, icons [{id, rect}], lines [{text, px, rect, base}]}. box holds a segment's words and icons.
static func layout(p: Dictionary, k: float, room := INF) -> Dictionary:
	if p.is_empty():
		return {}
	var clock := Watch.timing(p)
	var fact := str(p.fact) + ("   " + Watch.LANE if p.kind == &"cannon" else "")
	var answer := str(p["counter"]) + (" -%d%%" % int(p["cut"]) if int(p["cut"]) > 0 else "")
	var parts := [
		[&"threat", RED, RED_INK, ["crown", str(p["icon"])], [str(p["name"]).to_upper(), 22.0], [fact, 19.0]],
		[&"when", BLACK, IVORY, [], [clock[0], 19.0], [clock[1], 22.0]],
		[&"counter", GREEN, GREEN_INK, [str(p["counter_icon"])], ["COUNTER", 19.0], [answer, 22.0]]]
	if p.has("cannon"):
		var c: Dictionary = p.cannon
		parts.append([&"cannon", BLACK, IVORY, [c.icon], [c.name.to_upper(), 22.0], [" ".join(Watch.timing(c)), 19.0]])
	var out := {}
	for most: float in [22.0, 21.0, 20.0, 19.0, 18.0, LEAST]:
		out = _lay(parts, k, most)
		if out["size"].x <= room:
			return out
	if p.has("cannon"):   # Keep both clocks whole before taking space from the banners below.
		for part in parts: part[3] = []
	if p.has("cannon") or p.kind == &"cannon":
		return _lay(parts, k, LEAST, true)
	return out


static func _lay(parts: Array, k: float, most: float, compact := false) -> Dictionary:
	var font := GS.sheet_name()
	var tall := roundf(TALL * k)
	# In the narrow lane shrink the chevrons and marks, keeping the text at its reading floor.
	var point := roundf((8.0 if compact else POINT) * k)
	var pad := roundf((4.0 if compact else PAD) * k)
	var gap := roundf((3.0 if compact else GAP) * k)
	var glyph := roundf((18.0 if compact else GLYPH) * k)
	var cut := roundf(CHAMFER * k)
	var segments := []
	var x := 0.0
	for part: Array in parts:
		var left := x
		var first := segments.is_empty()
		x += pad if first else point + (gap if part[3].is_empty() else 0.0)
		var start := x
		var icons := []
		for id: String in part[3]:
			icons.append({"id": id, "rect": Rect2(x, roundf((tall - glyph) * 0.5), glyph, glyph)})
			x += glyph
		if not icons.is_empty():
			x += gap
		var sizes := [part[4], part[5]].map(func(line: Array) -> int: return Kit.px(minf(line[1], most), k))
		var y := (tall - font.get_height(sizes[0]) - font.get_height(sizes[1])) * 0.5
		var lines := []
		var wide := 0.0
		for i in 2:
			var text: String = part[4 + i][0]
			var box := Rect2(x, y, ceilf(font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, sizes[i]).x), font.get_height(sizes[i]))
			lines.append({"text": text, "px": sizes[i], "rect": box, "base": Vector2(x, roundf(y + font.get_ascent(sizes[i])))})
			y = box.end.y
			wide = maxf(wide, box.size.x)
		x += wide
		var inner := Rect2(start, 0.0, x - start, tall)
		x += gap if not first else pad
		var shape := PackedVector2Array([Vector2(x, 0), Vector2(x + point, tall * 0.5), Vector2(x, tall)])
		shape.append_array([Vector2(cut, tall), Vector2(0, tall - cut), Vector2(0, cut), Vector2(cut, 0)] if first
			else [Vector2(left, tall), Vector2(left + point, tall * 0.5), Vector2(left, 0)])
		segments.append({"id": part[0], "fill": part[1], "ink": part[2], "shape": shape, "box": inner, "icons": icons, "lines": lines})
	return {"size": Vector2(x + point, tall), "segments": segments, "outline": PackedVector2Array([Vector2(cut, 0), Vector2(x, 0),
		Vector2(x + point, tall * 0.5), Vector2(x, tall), Vector2(cut, tall), Vector2(0, tall - cut), Vector2(0, cut), Vector2(cut, 0)])}


## True when the words fit this room. hud.gd asks on every layout, so an unchanged pill is not measured again.
func fit(k: float, room: float, second_row := INF) -> bool:
	if _fitted != [info, k, room, second_row]:
		_fitted = [info, k, room, second_row]
		spec = layout(info, k, room)
		if not spec.is_empty() and spec.size.x > room and is_finite(second_row):
			spec = layout(info, k, second_row)
		size = spec.get("size", Vector2.ZERO)
		queue_redraw()
	return size.x <= room


## The hover: what it does, then when to Brace.
func words() -> String:
	var tip := (str(info.get("say", "")) + "\n" + str(info.get("when_tip", ""))).strip_edges()
	if info.has("cannon"): tip += "\n" + Watch.cannon_tip(info.cannon)
	return tip


## self_modulate and not modulate: a pill still fading in already takes the pointer (hud.gd over_ui).
func arrive(still: bool) -> void:
	self_modulate.a = 1.0 if still else 0.0
	set_process(not still)


func _ready() -> void:
	focus_mode = FOCUS_ALL
	mouse_default_cursor_shape = CURSOR_POINTING_HAND
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	set_process(false)


static func _activates(event: InputEvent) -> bool:
	if not event.is_action_pressed("ui_accept"):
		return false
	if event is InputEventKey:
		var ke := event as InputEventKey
		if ke.get_modifiers_mask() != 0:
			return false
		var code := int(ke.keycode) if ke.keycode != KEY_NONE else int(ke.physical_keycode)
		if code == KEY_SPACE and not KeyBindings.space_is_smart():
			return false
		var act := KeyBindings.action_for_key(code)
		if code != KEY_SPACE and act != &"" and act != &"vs_confirm":
			return false
	return true


func _gui_input(event: InputEvent) -> void:
	if ModalFocus.covered(self):
		return
	var click: bool = event is InputEventMouseButton and (event as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT and (event as InputEventMouseButton).pressed
	if click or _activates(event):
		accept_event()
		if click:
			release_focus()
		pressed.emit()
	elif event is InputEventMouseButton and (event as InputEventMouseButton).pressed and has_focus():
		release_focus()


func _process(dt: float) -> void:
	self_modulate.a = minf(1.0, self_modulate.a + minf(dt, 0.05) / FADE)   # a slow frame never skips the fade
	set_process(self_modulate.a < 1.0)


func _draw() -> void:
	if spec.is_empty():
		return
	var line := size.y / TALL
	draw_polyline(spec["outline"], Color(BLACK, 0.9), 5.0 * line, true)
	for part: Dictionary in spec["segments"]:
		draw_colored_polygon(part["shape"], part["fill"])
		for icon: Dictionary in part["icons"]:
			draw_texture_rect(Icons.glyph(icon["id"]), icon["rect"], false, part["ink"])
		for row: Dictionary in part["lines"]:
			draw_string(GS.sheet_name(), row["base"], row["text"], HORIZONTAL_ALIGNMENT_LEFT, -1, row["px"], part["ink"])
	draw_polyline(spec["outline"], IVORY if has_focus() else Kit.colour(&"edge_lit"), (3.0 if has_focus() else 1.5) * line, true)
