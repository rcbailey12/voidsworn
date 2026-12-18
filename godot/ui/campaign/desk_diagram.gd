extends Control
# Issue 4019 (Tier 3 UI Wave 2E, Admiral Desk AD5): the faction's signature move in one beat, a small tactical diagram
# as the battle rule's glyph. Every vector linework mark (paths, enemy warship plan, shields, brackets, impact sparks
# and wreck cracks) goes through the kit's helpers in t3_kit.gd.
#   Issue 4030 R2 (Ryan: "can we improve the icons used for the battle rule?"): one grammar for all six, read by shape
#   before colour. Your ships draw with the faction's real top-down cruiser silhouette (solid ivory; ghost or wreck
#   translucent, falling back to the kit's warship plan if a texture is absent in bare tests); the enemy is always the
#   kit's solid steel warship facing you (no Hunter diamond). Only movement carries an arrowhead (in the faction's
#   accent); fire is a plain ember line that ends in an impact spark on the enemy, and shields are arcs in the shield
#   colour. The enemy stands in the same place in every scene, so the six read as one set.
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
const PIP := 15.0                # design px of the kit warship's length unit (foe + fallback), before DRAW_K
const SHIP_W := 20.0             # design px of a faction cruiser silhouette's length, before DRAW_K
const FOE := Vector2(0.88, 0.5)  # issue 4030 R2: the enemy's place in every scene
const SPARK := 4.5               # design px: an impact spark's arm, before DRAW_K
const DRAW_K := 1.5              # issue 4030: hulls, lines, the foe and shields read 1.5x larger in the same box
const INSET := Vector2(14, 13)   # design px kept clear inside the drawing area (room for the larger flank hulls)

const MOVES := {
	"sunward": "Lance convergence",
	"hullbreakers": "Ram and board",
	"glasswrights": "Fire and glide",
	"eclipse": "Rise from the wreck",
	"chorus": "Flank and swarm",
	"meridian": "Shield wall",
}
const TIPS := {
	"sunward": "Move, then turn the whole line on one target. The flagship's bow lance and both broadsides converge, and side guns hit harder after moving at least 2 hexes.",
	"hullbreakers": "Close the gap fast and fight hull to hull. A short, hard run puts the raiders in boarding range, where rocket salvos and boarding crews do the work.",
	"glasswrights": "Shoot from range, then slip away before the reply. A ship that is not struck since its last turn refills its shields.",
	"eclipse": "A broken hull comes back. A fallen ship reassembles from its wreck next round at 35% hull (never the flagship), and fold drives pass through ships and rocks.",
	"chorus": "The bio-fleet swings round the flank while the swarm strikes from the front. Every kill lets the killer and nearby ships regrow.",
	"meridian": "Hold the formation. Ships within 3 hexes of the command ship overlap their shields and fire together on the target another synced ship hit.",
}

var fac := ""
var k := 1.0
var beat := 1.0                  # 0..1 through the one beat; 1 is the still pose
var reduce_motion := false
var accent := Color.WHITE
var _shapes: Array = []          # the faction's scene in unit coordinates, built once per faction (see _scene)
var hull: Texture2D              # this faction's top-down cruiser silhouette (null falls back to T3.draw_hull_pip)


func setup(faction: String, scale_k: float, compact: bool, move_col: Color, rm: bool) -> void:
	fac = faction
	k = scale_k
	accent = move_col
	reduce_motion = rm
	name = "DeskDiagram"
	var s := SIZE_COMPACT if compact else SIZE
	custom_minimum_size = Vector2(T3.px(s.x, k), T3.px(s.y, k))
	size_flags_horizontal = Control.SIZE_SHRINK_END
	size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	mouse_filter = Control.MOUSE_FILTER_PASS   # the hover tip; a pass, so the desk under it still sees the mouse
	tooltip_text = str(MOVES.get(fac, "")) + "\n" + str(TIPS.get(fac, ""))
	hull = _load_cruiser_tex(fac)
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


static func _load_cruiser_tex(faction: String) -> Texture2D:
	var code := str(Hulls.AI_HULLS.get(faction + "|Cruiser", ""))
	if code == "":
		return null
	var path := Icons.DIR + "ships_top/" + code + ".png"
	if ResourceLoader.exists(path, "Texture2D"):
		var loaded = load(path)
		if loaded is Texture2D:
			return loaded
	if FileAccess.file_exists(path):
		var img := Image.new()
		if img.load_png_from_buffer(FileAccess.get_file_as_bytes(path)) == OK and not img.is_empty():
			return ImageTexture.create_from_image(img)
	return null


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
		out.append(str(s.kind) + ("~" if float(s.get("bow", 0.0)) != 0.0 else "") + ("." if bool(s.get("dashed", false)) else ""))
	return fac + ":" + ",".join(out)


# ---------------------------------------------------------------- the six scenes
# Unit coordinates (0..1 across the drawing area, x toward the enemy). Each shape shows from `at` (0..1 of the beat);
# a line grows from `at` to `to`. Colours are meanings, resolved when drawn: own, quiet, move, fire, shield, edge.
static func _scene(f: String) -> Array:
	var foe := {kind = "foe", c = FOE}
	match f:
		"sunward":   # the line moves up, then the bow lance and both broadsides converge on one target
			return [
				{kind = "vec", a = Vector2(0.03, 0.5), b = Vector2(0.17, 0.5), col = "move", at = 0.0, to = 0.3},
				{kind = "fire", a = Vector2(0.35, 0.5), b = Vector2(0.8, 0.5), at = 0.3, to = 1.0},
				{kind = "fire", a = Vector2(0.47, 0.18), b = Vector2(0.8, 0.46), bow = 0.16, at = 0.35, to = 1.0},
				{kind = "fire", a = Vector2(0.47, 0.82), b = Vector2(0.8, 0.54), bow = -0.16, at = 0.35, to = 1.0},
				{kind = "pip", c = Vector2(0.26, 0.5), dir = Vector2.RIGHT, col = "own", s = 1.25},
				{kind = "pip", c = Vector2(0.4, 0.18), dir = Vector2.RIGHT, col = "own"},
				{kind = "pip", c = Vector2(0.4, 0.82), dir = Vector2.RIGHT, col = "own"},
				foe,
				{kind = "hit", c = Vector2(0.8, 0.5), at = 0.95},
			]
		"hullbreakers":   # a short hard run into contact, then the boarders go across
			return [
				{kind = "ghost", c = Vector2(0.12, 0.5), dir = Vector2.RIGHT},
				{kind = "vec", a = Vector2(0.18, 0.5), b = Vector2(0.6, 0.5), col = "move", at = 0.0, to = 0.6},
				{kind = "ride", a = Vector2(0.12, 0.5), b = Vector2(0.68, 0.5), col = "own", s = 1.15, at = 0.0, to = 0.6},
				foe,
				{kind = "brackets", c = Vector2(0.79, 0.5), r = Vector2(0.34, 0.62), at = 0.7},
			]
		"glasswrights":   # fire, then glide clear; a ship not struck since its turn refills its shield
			return [
				{kind = "ghost", c = Vector2(0.5, 0.5), dir = Vector2.RIGHT, at = 0.45},
				{kind = "fire", a = Vector2(0.58, 0.5), b = Vector2(0.8, 0.5), at = 0.0, to = 0.4},
				{kind = "vec", a = Vector2(0.45, 0.6), b = Vector2(0.2, 0.78), col = "move", bow = 0.3, at = 0.45, to = 1.0},
				{kind = "ride", a = Vector2(0.5, 0.5), b = Vector2(0.16, 0.8), col = "own", bow = 0.3, at = 0.45, to = 1.0,
					hold_start = true, start_dir = Vector2.RIGHT, end_dir = Vector2.RIGHT},
				foe,
				{kind = "hit", c = Vector2(0.8, 0.5), at = 0.4},
				{kind = "shield", c = Vector2(0.16, 0.8), at = 0.95},
			]
		"eclipse":   # a broken hull rises from its wreck and fires again
			return [
				{kind = "wreck", c = Vector2(0.36, 0.78)},
				{kind = "vec", a = Vector2(0.38, 0.62), b = Vector2(0.4, 0.36), col = "move", bow = 0.45, at = 0.0, to = 0.7},
				{kind = "pip", c = Vector2(0.42, 0.24), dir = Vector2.RIGHT, col = "own", s = 1.15, at = 0.7},
				{kind = "fire", a = Vector2(0.52, 0.27), b = Vector2(0.8, 0.46), at = 0.75, to = 1.0},
				foe,
				{kind = "hit", c = Vector2(0.8, 0.47), at = 1.0},
			]
		"chorus":   # the bio-ship swings round the flank while the swarm strikes from the front
			return [
				{kind = "vec", a = Vector2(0.2, 0.36), b = Vector2(0.72, 0.18), col = "move", bow = 0.3, at = 0.0, to = 0.85},
				{kind = "ride", a = Vector2(0.16, 0.42), b = Vector2(0.76, 0.17), col = "own", s = 1.2, bow = 0.3, at = 0.0, to = 0.85},
				{kind = "fire", a = Vector2(0.48, 0.54), b = Vector2(0.8, 0.5), at = 0.3, to = 1.0},
				{kind = "fire", a = Vector2(0.46, 0.8), b = Vector2(0.8, 0.54), at = 0.35, to = 1.0},
				{kind = "pip", c = Vector2(0.42, 0.54), dir = Vector2.RIGHT, col = "own", s = 0.68},
				{kind = "pip", c = Vector2(0.34, 0.68), dir = Vector2.RIGHT, col = "own", s = 0.68},
				{kind = "pip", c = Vector2(0.4, 0.82), dir = Vector2.RIGHT, col = "own", s = 0.68},
				foe,
				{kind = "hit", c = Vector2(0.8, 0.52), at = 1.0},
			]
		"meridian":   # the formation holds, shields overlapping, and fires together on one target
			return [
				{kind = "vec", a = Vector2(0.22, 0.18), b = Vector2(0.22, 0.82), col = "edge", dashed = true, head = false, at = 0.0, to = 0.3},
				{kind = "fire", a = Vector2(0.34, 0.18), b = Vector2(0.8, 0.46), at = 0.4, to = 1.0},
				{kind = "fire", a = Vector2(0.36, 0.5), b = Vector2(0.8, 0.5), at = 0.4, to = 1.0},
				{kind = "fire", a = Vector2(0.34, 0.82), b = Vector2(0.8, 0.54), at = 0.4, to = 1.0},
				{kind = "pip", c = Vector2(0.22, 0.18), dir = Vector2.RIGHT, col = "own"},
				{kind = "pip", c = Vector2(0.22, 0.5), dir = Vector2.RIGHT, col = "own", s = 1.25},
				{kind = "pip", c = Vector2(0.22, 0.82), dir = Vector2.RIGHT, col = "own"},
				{kind = "shield", c = Vector2(0.24, 0.18), at = 0.15},
				{kind = "shield", c = Vector2(0.26, 0.5), at = 0.15},
				{kind = "shield", c = Vector2(0.24, 0.82), at = 0.15},
				foe,
				{kind = "hit", c = Vector2(0.8, 0.5), at = 1.0},
			]
	return []


func _col(meaning: String) -> Color:
	match meaning:
		"own":
			return T3.colour(&"text")
		"quiet":
			return T3.colour(&"text_quiet")
		"move":
			return accent
		"fire":
			return T3.colour(&"act")
		"shield":
			return T3.colour(&"shield")
		"edge", "foe":
			return T3.colour(&"edge_lit")
	return T3.colour(&"text_dim")


func _at(u: Vector2) -> Vector2:
	var inset := INSET * k
	return inset + (size - inset * 2.0) * u


# A point t along the bowed line from a to b (the same curve T3.draw_vector draws), for a hull riding it.
static func _bez(a: Vector2, b: Vector2, bow: float, t: float) -> Vector2:
	var d := b - a
	var length := maxf(0.001, d.length())
	var ctrl := (a + b) * 0.5 + Vector2(d.y, -d.x) / length * length * bow
	return a.lerp(ctrl, t).lerp(ctrl.lerp(b, t), t)


func _draw_own_hull(centre: Vector2, facing: Vector2, scale_mul: float, col: Color, dk: float, hollow := false) -> void:
	if hull == null or hull.get_width() <= 0:
		T3.draw_hull_pip(self, centre, facing, PIP * scale_mul, col, dk, hollow)
		return
	var extent := hull.get_size() * (SHIP_W * dk * scale_mul / float(hull.get_width()))
	var tint := Color(col, 0.42 if hollow else 1.0)
	var ang := facing.angle() if facing.length() > 0.001 else 0.0
	if absf(ang) > 0.001:
		draw_set_transform(centre, ang)
		draw_texture_rect(hull, Rect2((-extent * 0.5).round(), extent.round()), false, tint)
		draw_set_transform(Vector2.ZERO, 0.0)
	else:
		draw_texture_rect(hull, Rect2((centre - extent * 0.5).round(), extent.round()), false, tint)


func _draw() -> void:
	if size.x < 4.0 or size.y < 4.0:
		return
	var dk := k * DRAW_K   # the marks' scale; the box itself stays at k
	var pip := PIP * dk
	for s: Dictionary in _shapes:
		var at := float(s.get("at", 0.0))
		var to := float(s.get("to", at))
		var reach := 1.0 if beat >= 1.0 else (clampf((beat - at) / maxf(0.001, to - at), 0.0, 1.0) if to > at else (1.0 if beat >= at else 0.0))
		var hold_start := bool(s.get("hold_start", false))
		if reach <= 0.0 and not hold_start:
			continue
		match str(s.kind):
			"vec":
				T3.draw_vector(self, _at(s.a), _at(s.b), _col(str(s.col)), dk, float(s.get("bow", 0.0)), reach,
					bool(s.get("dashed", false)), bool(s.get("head", true)))
			"fire":   # a plain ember line, no head: the impact spark at its end says where it lands
				T3.draw_vector(self, _at(s.a), _at(s.b), _col("fire"), dk, float(s.get("bow", 0.0)), reach, false, false)
			"pip":
				_draw_own_hull(_at(s.c), s.dir, float(s.get("s", 1.0)), _col(str(s.col)), dk, false)
			"ghost":
				_draw_own_hull(_at(s.c), s.dir, 1.0, _col("quiet"), dk, true)
			"ride":
				var a := _at(s.a)
				var b := _at(s.b)
				var bow := float(s.get("bow", 0.0))
				var p := a if reach <= 0.0 else _bez(a, b, bow, reach)
				var ahead: Vector2
				if reach <= 0.0 and s.has("start_dir"):
					ahead = Vector2(s.start_dir)
				else:
					ahead = _bez(a, b, bow, minf(1.0, reach + 0.02)) - _bez(a, b, bow, maxf(0.0, reach - 0.02))
					if s.has("end_dir"):   # a glide ends facing the fight again
						ahead = ahead.normalized().slerp(Vector2(s.end_dir), clampf((reach - 0.7) / 0.3, 0.0, 1.0))
				_draw_own_hull(p, ahead, float(s.get("s", 1.0)), _col(str(s.col)), dk, false)
			"foe":   # the enemy: solid steel warship facing you, a little larger than a line ship (no Hunter diamond)
				T3.draw_hull_pip(self, _at(s.c), Vector2.LEFT, PIP * 1.35, _col("foe"), dk)
			"wreck":   # a translucent faction hull with a jagged crack across it
				var c := _at(s.c)
				_draw_own_hull(c, Vector2.RIGHT, 1.05, _col("quiet"), dk, true)
				T3.draw_wreck_crack(self, c, pip * 0.24, _col("quiet"), dk)
			"hit":   # the impact spark: four short ember arms over an ink halo
				T3.draw_impact_spark(self, _at(s.c), SPARK * dk, _col("fire"), dk)
			"shield":
				T3.draw_shield_arc(self, _at(s.c), pip * 1.2,   # issue 4030: at DRAW_K the old 1.55 crossed the box edge
					0.0, deg_to_rad(110.0), _col("shield"), dk)
			"brackets":
				var c := _at(s.c)
				var half := (size - INSET * k * 2.0) * Vector2(s.r) * 0.5
				T3.draw_brackets(self, Rect2(c - half, half * 2.0), _col("fire"), dk, 8.0)
