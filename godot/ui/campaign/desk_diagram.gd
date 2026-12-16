extends Control
# The Battle Rule shows one maneuver with the faction's own top-down cruiser, the battle HUD's
# tactical glyphs and the kit's paths. Solid strokes are fire, dashed trails are movement.
#   One beat: on show and on hover the move plays once (BEAT_TIME) and holds its still pose; under Reduce Motion it is
#   the still pose at once and never runs a frame. Nothing is laid out or allocated per frame at rest: processing stops
#   when the beat ends. The size is constant per layout (SIZE, SIZE_COMPACT), so the desk never moves.
#   The hover names the move and explains it in plain words.
#   Issue 4030: every mark draws DRAW_K larger inside the same box (the box and the desk's layout do not change).
const T3 := preload("res://ui/theme/t3_kit.gd")
const Icons := preload("res://ui/battle/icons/keel_icons.gd")
const Hulls := preload("res://render/hull_table.gd")

const BEAT_TIME := 0.9           # seconds for the one beat
const SIZE := Vector2(232, 86)   # design px of the drawing area at the desk's normal layout
const SIZE_COMPACT := Vector2(200, 72)
const DRAW_K := 1.5
const SHIP_W := 24.0             # design px before DRAW_K
const INSET := Vector2(14, 13)   # design px kept clear inside the drawing area (room for the larger flank hulls)

const MOVES := {
	"voidsworn": "Lance convergence",
	"corsair": "Ram and board",
	"ithar": "Fire and glide",
	"deathless": "Rise from the wreck",
	"chorus": "Flank and swarm",
	"hegemony": "Shield wall",
}
const TIPS := {
	"voidsworn": "Move, then turn the whole line on one target. The flagship's bow lance and both broadsides converge, and side guns hit harder after moving at least 2 hexes.",
	"corsair": "Close the gap fast and fight hull to hull. A short, hard run puts the raiders in boarding range, where rocket salvos and boarding crews do the work.",
	"ithar": "Shoot from range, then slip away before the reply. A ship that is not struck since its last turn refills its shields.",
	"deathless": "A broken hull comes back. A fallen ship reassembles from its wreck next round at 35% hull (never the flagship), and fold drives pass through ships and rocks.",
	"chorus": "The bio-fleet swings round the flank while the swarm strikes from the front. Every kill lets the killer and nearby ships regrow.",
	"hegemony": "Hold the formation. Ships within 3 hexes of the command ship overlap their shields and fire together on the target another synced ship hit.",
}

var fac := ""
var k := 1.0
var beat := 1.0                  # 0..1 through the one beat; 1 is the still pose
var reduce_motion := false
var accent := Color.WHITE
var _shapes: Array = []          # the faction's scene in unit coordinates, built once per faction (see _scene)
var hull: Texture2D


func setup(faction: String, scale_k: float, compact: bool, move_col: Color, rm: bool) -> void:
	fac = faction
	k = scale_k
	accent = move_col
	reduce_motion = rm
	name = "DeskDiagram"
	var s := SIZE_COMPACT if compact else SIZE
	custom_minimum_size = Vector2(T3.px(s.x, k), T3.px(s.y, k))
	size_flags_horizontal = Control.SIZE_SHRINK_END
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mouse_filter = Control.MOUSE_FILTER_PASS   # the hover tip; a pass, so the desk under it still sees the mouse
	tooltip_text = str(MOVES.get(fac, "")) + "\n" + str(TIPS.get(fac, ""))
	var path := Icons.DIR + "ships_top/" + str(Hulls.AI_HULLS[fac + "|Cruiser"]) + ".png"
	hull = load(path) if ResourceLoader.exists(path, "Texture2D") else ImageTexture.create_from_image(Image.load_from_file(path))
	_shapes = _scene(fac)
	set_meta("faction", fac)
	set_meta("move", str(MOVES.get(fac, "")))
	set_meta("shape_sig", shape_sig())
	set_meta("draw_k", DRAW_K)
	set_process(false)
	if not mouse_entered.is_connected(play_beat):
		mouse_entered.connect(play_beat)
	if reduce_motion:
		beat = 1.0
	else:
		beat = 0.0
		set_process(true)
	queue_redraw()


# Plays the beat once (instant still pose under Reduce Motion). The hover calls it too: a look, never a change.
func play_beat() -> void:
	if reduce_motion or T3.reduce_motion_for(self):
		beat = 1.0
		set_process(false)
		queue_redraw()
		return
	beat = 0.0
	set_process(true)
	queue_redraw()


func _process(dt: float) -> void:
	beat = minf(1.0, beat + dt / BEAT_TIME)
	queue_redraw()
	if beat >= 1.0:
		set_process(false)


# A short fingerprint of the drawn scene (kinds in order): the check uses it to prove the six factions differ.
func shape_sig() -> String:
	var out := PackedStringArray()
	for s: Dictionary in _shapes:
		out.append(str(s.kind) + str(s.get("icon", "")) + ("." if bool(s.get("dashed", false)) else ""))
	return fac + ":" + ",".join(out)


# ---------------------------------------------------------------- the six scenes
# Unit coordinates within the inset. Draw paths before ships so no stroke cuts through a hull.
static func _scene(f: String) -> Array:
	match f:
		"voidsworn":
			return [
				{kind = "vec", a = Vector2(0.29, 0.1), b = Vector2(0.8, 0.46), col = "move"},
				{kind = "vec", a = Vector2(0.29, 0.9), b = Vector2(0.8, 0.54), col = "move"},
				{kind = "vec", a = Vector2(0.36, 0.5), b = Vector2(0.8, 0.5), col = "fire"},
				{kind = "ship", c = Vector2(0.16, 0.1)}, {kind = "ship", c = Vector2(0.16, 0.9)},
				{kind = "ship", c = Vector2(0.21, 0.5), s = 1.35},
				{kind = "glyph", icon = "focus", c = Vector2(0.9, 0.5)},
			]
		"corsair":
			return [
				{kind = "ride", a = Vector2(0.09, 0.18), b = Vector2(0.61, 0.22), to = 0.65},
				{kind = "ride", a = Vector2(0.09, 0.82), b = Vector2(0.61, 0.78), to = 0.65},
				{kind = "glyph", icon = "board", c = Vector2(0.87, 0.5), at = 0.65},
			]
		"ithar":
			return [
				{kind = "vec", a = Vector2(0.54, 0.25), b = Vector2(0.78, 0.25), col = "fire", to = 0.4},
				{kind = "glyph", icon = "focus", c = Vector2(0.89, 0.25)},
				{kind = "ghost", c = Vector2(0.42, 0.25)},
				{kind = "ride", a = Vector2(0.42, 0.25), b = Vector2(0.13, 0.8), bow = 0.42, at = 0.4},
			]
		"deathless":
			return [
				{kind = "ghost", c = Vector2(0.11, 0.5)},
				{kind = "glyph", icon = "cancel", c = Vector2(0.11, 0.5)},
				{kind = "vec", a = Vector2(0.25, 0.5), b = Vector2(0.75, 0.5), col = "move", dashed = true, to = 0.75},
				{kind = "glyph", icon = "repair", c = Vector2(0.5, 0.5), at = 0.3},
				{kind = "ship", c = Vector2(0.88, 0.5), s = 1.4, at = 0.75},
			]
		"chorus":
			return [
				{kind = "ride", a = Vector2(0.14, 0.5), b = Vector2(0.74, 0.1), bow = 0.2},
				{kind = "ship", c = Vector2(0.14, 0.64), s = 1.3},
				{kind = "glyph", icon = "wings", c = Vector2(0.44, 0.64), at = 0.25},
				{kind = "vec", a = Vector2(0.56, 0.64), b = Vector2(0.77, 0.64), col = "fire", at = 0.35},
				{kind = "glyph", icon = "focus", c = Vector2(0.89, 0.64)},
			]
		"hegemony":
			return [
				{kind = "ship", c = Vector2(0.21, 0.12)}, {kind = "ship", c = Vector2(0.21, 0.88)},
				{kind = "ship", c = Vector2(0.21, 0.5), s = 1.28},
				{kind = "shield", c = Vector2(0.26, 0.12), at = 0.15},
				{kind = "shield", c = Vector2(0.26, 0.88), at = 0.15},
				{kind = "shield", c = Vector2(0.29, 0.5), at = 0.3},
				{kind = "vec", a = Vector2(0.51, 0.5), b = Vector2(0.77, 0.5), col = "fire", at = 0.4},
				{kind = "glyph", icon = "focus", c = Vector2(0.89, 0.5)},
			]
	return []


func _at(u: Vector2) -> Vector2:
	var inset := INSET * k
	return inset + (size - inset * 2.0) * u

func _draw() -> void:
	if size.x < 4.0 or size.y < 4.0:
		return
	var dk := k * DRAW_K
	for s: Dictionary in _shapes:
		var at := float(s.get("at", 0.0))
		if beat < at:
			continue
		var reach := clampf((beat - at) / (float(s.get("to", 1.0)) - at), 0.0, 1.0)
		var c := _at(s.get("c", Vector2.ZERO))
		match str(s.kind):
			"vec":
				var fire := str(s.col) == "fire"
				T3.draw_vector(self, _at(s.a), _at(s.b), T3.colour(&"act") if fire else accent, dk if fire else k,
					0.0, reach, s.get("dashed", false), false)
			"ship", "ghost", "ride":
				if s.kind == "ride":
					c = T3.draw_vector(self, _at(s.a), _at(s.b), accent, k, s.get("bow", 0.0), reach, true, false)
				var extent := hull.get_size() * (SHIP_W * dk * float(s.get("s", 1.0)) / hull.get_width())
				var tint := Color(T3.colour(&"text"), 0.36 if s.kind == "ghost" else 1.0)
				draw_texture_rect(hull, Rect2((c - extent * 0.5).round(), extent.round()), false, tint)
			"glyph":
				var extent := Vector2.ONE * roundf(24.0 * dk)
				var tint := T3.colour(&"text_quiet") if s.icon == "focus" else T3.colour(&"act")
				draw_texture_rect(Icons.glyph(s.icon), Rect2((c - extent * 0.5).round(), extent), false, tint)
			"shield":
				T3.draw_shield_arc(self, c, 17.0 * dk, 0.0, deg_to_rad(88.0), T3.colour(&"shield"), dk)
