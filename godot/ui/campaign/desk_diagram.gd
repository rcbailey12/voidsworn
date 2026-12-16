extends Control
# Issue 4019 (Tier 3 UI Wave 2E, Admiral Desk AD5): the faction's signature move in one beat, a small tactical diagram
# as the battle rule's glyph. Pure UI vector linework in the Wave 2 grammar: lines, hulls, shields and brackets go
# through the kit's helpers (T3.draw_vector, draw_hull_pip, draw_shield_arc, draw_brackets); only the impact spark and a
# wreck's crack are drawn here. No texture (RULEBOOK 6.9a: an interface mark, never a battle effect).
#   Issue 4030 R2 (Ryan: "can we improve the icons used for the battle rule?"): one grammar for all six, read by shape
#   before colour. Every ship is a warship plan (the kit's hull): yours solid ivory, the enemy solid steel facing you,
#   a ghost or wreck hollow. Only movement carries an arrowhead (in the faction's accent); fire is a plain ember line
#   that ends in an impact spark on the enemy, and shields are arcs in the shield colour. The enemy stands in the same
#   place in every scene, so the six read as one set. (The diamond went: it is the Hunter's mark on the map.)
#   One beat: on show and on hover the move plays once (BEAT_TIME) and holds its still pose; under Reduce Motion it is
#   the still pose at once and never runs a frame. Nothing is laid out or allocated per frame at rest: processing stops
#   when the beat ends. The size is constant per layout (SIZE, SIZE_COMPACT), so the desk never moves.
#   The hover names the move and explains it in plain words.
#   Issue 4030: every mark draws DRAW_K larger inside the same box (the box and the desk's layout do not change).
const T3 := preload("res://ui/theme/t3_kit.gd")
const GS := preload("res://ui/theme/glass_shell.gd")

const BEAT_TIME := 0.9           # seconds for the one beat
const SIZE := Vector2(232, 86)   # design px of the drawing area at the desk's normal layout
const SIZE_COMPACT := Vector2(200, 72)
const PIP := 15.0                # design px of a hull's length unit, before DRAW_K
const FOE := Vector2(0.88, 0.5)  # issue 4030 R2: the enemy's place in every scene
const SPARK := 4.5               # design px: an impact spark's arm, before DRAW_K
const DRAW_K := 1.5              # issue 4030: hulls, lines, the foe and shields read 1.5x larger in the same box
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
		out.append(str(s.kind) + ("~" if float(s.get("bow", 0.0)) != 0.0 else "") + ("." if bool(s.get("dashed", false)) else ""))
	return fac + ":" + ",".join(out)


# ---------------------------------------------------------------- the six scenes
# Unit coordinates (0..1 across the drawing area, x toward the enemy). Each shape shows from `at` (0..1 of the beat);
# a line grows from `at` to `to`. Colours are meanings, resolved when drawn: own, quiet, move, fire, shield, edge.
static func _scene(f: String) -> Array:
	var foe := {kind = "foe", c = FOE}
	match f:
		"voidsworn":   # the line moves up, then the bow lance and both broadsides converge on one target
			return [
				{kind = "vec", a = Vector2(0.03, 0.5), b = Vector2(0.17, 0.5), col = "move", at = 0.0, to = 0.3},
				{kind = "fire", a = Vector2(0.34, 0.5), b = Vector2(0.8, 0.5), at = 0.3, to = 1.0},
				{kind = "fire", a = Vector2(0.46, 0.2), b = Vector2(0.8, 0.46), bow = 0.16, at = 0.35, to = 1.0},
				{kind = "fire", a = Vector2(0.46, 0.8), b = Vector2(0.8, 0.54), bow = -0.16, at = 0.35, to = 1.0},
				{kind = "pip", c = Vector2(0.26, 0.5), dir = Vector2.RIGHT, col = "own", s = 1.3},
				{kind = "pip", c = Vector2(0.4, 0.2), dir = Vector2.RIGHT, col = "own"},
				{kind = "pip", c = Vector2(0.4, 0.8), dir = Vector2.RIGHT, col = "own"},
				foe,
				{kind = "hit", c = Vector2(0.8, 0.5), at = 0.95},
			]
		"corsair":   # a short hard run into contact, then the boarders go across
			return [
				{kind = "ghost", c = Vector2(0.12, 0.5), dir = Vector2.RIGHT},
				{kind = "vec", a = Vector2(0.18, 0.5), b = Vector2(0.62, 0.5), col = "move", at = 0.0, to = 0.6},
				{kind = "ride", a = Vector2(0.12, 0.5), b = Vector2(0.7, 0.5), col = "own", s = 1.2, at = 0.0, to = 0.6},
				foe,
				{kind = "brackets", c = Vector2(0.79, 0.5), r = Vector2(0.34, 0.62), at = 0.7},
			]
		"ithar":   # fire, then glide clear; a ship not struck since its turn refills its shield
			return [
				{kind = "ghost", c = Vector2(0.5, 0.5), dir = Vector2.RIGHT, at = 0.45},
				{kind = "fire", a = Vector2(0.57, 0.5), b = Vector2(0.8, 0.5), at = 0.0, to = 0.4},
				{kind = "vec", a = Vector2(0.45, 0.6), b = Vector2(0.2, 0.78), col = "move", bow = 0.3, at = 0.45, to = 1.0},
				{kind = "ride", a = Vector2(0.5, 0.5), b = Vector2(0.16, 0.8), col = "own", bow = 0.3, at = 0.45, to = 1.0, end_dir = Vector2.RIGHT},
				foe,
				{kind = "hit", c = Vector2(0.8, 0.5), at = 0.4},
				{kind = "shield", c = Vector2(0.16, 0.8), at = 0.95},
			]
		"deathless":   # a broken hull rises from its wreck and fires again
			return [
				{kind = "wreck", c = Vector2(0.36, 0.78)},
				{kind = "vec", a = Vector2(0.38, 0.64), b = Vector2(0.4, 0.34), col = "move", bow = 0.45, at = 0.0, to = 0.7},
				{kind = "pip", c = Vector2(0.42, 0.24), dir = Vector2.RIGHT, col = "own", s = 1.2, at = 0.7},
				{kind = "fire", a = Vector2(0.5, 0.27), b = Vector2(0.8, 0.46), at = 0.75, to = 1.0},
				foe,
				{kind = "hit", c = Vector2(0.8, 0.47), at = 1.0},
			]
		"chorus":   # the bio-ship swings round the flank while the swarm strikes from the front
			return [
				{kind = "vec", a = Vector2(0.2, 0.36), b = Vector2(0.74, 0.18), col = "move", bow = 0.3, at = 0.0, to = 0.85},
				{kind = "ride", a = Vector2(0.16, 0.42), b = Vector2(0.78, 0.17), col = "own", s = 1.4, bow = 0.3, at = 0.0, to = 0.85},
				{kind = "fire", a = Vector2(0.48, 0.54), b = Vector2(0.8, 0.5), at = 0.3, to = 1.0},
				{kind = "fire", a = Vector2(0.46, 0.8), b = Vector2(0.8, 0.54), at = 0.35, to = 1.0},
				{kind = "pip", c = Vector2(0.42, 0.54), dir = Vector2.RIGHT, col = "own", s = 0.65},
				{kind = "pip", c = Vector2(0.34, 0.68), dir = Vector2.RIGHT, col = "own", s = 0.65},
				{kind = "pip", c = Vector2(0.4, 0.82), dir = Vector2.RIGHT, col = "own", s = 0.65},
				foe,
				{kind = "hit", c = Vector2(0.8, 0.52), at = 1.0},
			]
		"hegemony":   # the formation holds, shields overlapping, and fires together on one target
			return [
				{kind = "vec", a = Vector2(0.22, 0.2), b = Vector2(0.22, 0.8), col = "edge", dashed = true, head = false, at = 0.0, to = 0.3},
				{kind = "fire", a = Vector2(0.32, 0.2), b = Vector2(0.8, 0.46), at = 0.4, to = 1.0},
				{kind = "fire", a = Vector2(0.34, 0.5), b = Vector2(0.8, 0.5), at = 0.4, to = 1.0},
				{kind = "fire", a = Vector2(0.32, 0.8), b = Vector2(0.8, 0.54), at = 0.4, to = 1.0},
				{kind = "pip", c = Vector2(0.22, 0.2), dir = Vector2.RIGHT, col = "own"},
				{kind = "pip", c = Vector2(0.22, 0.5), dir = Vector2.RIGHT, col = "own", s = 1.3},
				{kind = "pip", c = Vector2(0.22, 0.8), dir = Vector2.RIGHT, col = "own"},
				{kind = "shield", c = Vector2(0.22, 0.2), at = 0.15},
				{kind = "shield", c = Vector2(0.22, 0.5), at = 0.15},
				{kind = "shield", c = Vector2(0.22, 0.8), at = 0.15},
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


func _draw() -> void:
	if size.x < 4.0 or size.y < 4.0:
		return
	var dk := k * DRAW_K   # the marks' scale; the box itself stays at k
	var pip := PIP * dk
	for s: Dictionary in _shapes:
		var at := float(s.get("at", 0.0))
		var to := float(s.get("to", at))
		var reach := 1.0 if beat >= 1.0 else (clampf((beat - at) / maxf(0.001, to - at), 0.0, 1.0) if to > at else (1.0 if beat >= at else 0.0))
		if reach <= 0.0:
			continue
		match str(s.kind):
			"vec":
				T3.draw_vector(self, _at(s.a), _at(s.b), _col(str(s.col)), dk, float(s.get("bow", 0.0)), reach,
					bool(s.get("dashed", false)), bool(s.get("head", true)))
			"fire":   # a plain ember line, no head: the impact spark at its end says where it lands
				T3.draw_vector(self, _at(s.a), _at(s.b), _col("fire"), dk, float(s.get("bow", 0.0)), reach, false, false)
			"pip":
				T3.draw_hull_pip(self, _at(s.c), s.dir, PIP * float(s.get("s", 1.0)), _col(str(s.col)), dk)
			"ghost":
				T3.draw_hull_pip(self, _at(s.c), s.dir, PIP, _col("quiet"), dk, true)
			"ride":
				var a := _at(s.a)
				var b := _at(s.b)
				var bow := float(s.get("bow", 0.0))
				var p := _bez(a, b, bow, reach)
				var ahead := _bez(a, b, bow, minf(1.0, reach + 0.02)) - _bez(a, b, bow, maxf(0.0, reach - 0.02))
				if s.has("end_dir"):   # a glide ends facing the fight again
					ahead = ahead.normalized().slerp(Vector2(s.end_dir), clampf((reach - 0.7) / 0.3, 0.0, 1.0))
				T3.draw_hull_pip(self, p, ahead, PIP * float(s.get("s", 1.0)), _col(str(s.col)), dk)
			"foe":   # the enemy: solid steel, facing you, a little larger than a line ship
				T3.draw_hull_pip(self, _at(s.c), Vector2.LEFT, PIP * 1.35, _col("foe"), dk)
			"wreck":   # a hollow hull with a jagged crack across it
				var c := _at(s.c)
				T3.draw_hull_pip(self, c, Vector2.RIGHT, PIP * 1.1, _col("quiet"), dk, true)
				var u := pip * 0.22
				draw_polyline(PackedVector2Array([c + Vector2(-u * 0.6, -u * 1.6), c + Vector2(u * 0.4, -u * 0.4),
					c + Vector2(-u * 0.3, u * 0.5), c + Vector2(u * 0.6, u * 1.6)]), _col("quiet"), T3.wave_stroke(dk), true)
			"hit":   # the impact spark: four short ember arms over an ink halo
				var c := _at(s.c)
				var arm := SPARK * dk
				for pass_i in 2:
					for d in [Vector2(1, 1), Vector2(1, -1), Vector2(1, 0), Vector2(0, 1)]:
						var dd: Vector2 = d.normalized() * arm * (1.0 if absf(d.x * d.y) > 0.0 else 0.6)
						draw_line(c - dd, c + dd, Color(GS.INK, 0.8) if pass_i == 0 else _col("fire"),
							T3.wave_stroke(dk) + (maxf(2.0, 2.0 * dk) if pass_i == 0 else 0.0), true)
			"shield":
				T3.draw_shield_arc(self, _at(s.c), pip * 1.2,   # issue 4030: at DRAW_K the old 1.55 crossed the box edge
					0.0, deg_to_rad(110.0), _col("shield"), dk)
			"brackets":
				var c := _at(s.c)
				var half := (size - INSET * k * 2.0) * Vector2(s.r) * 0.5
				T3.draw_brackets(self, Rect2(c - half, half * 2.0), _col("fire"), dk, 8.0)
