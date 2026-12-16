extends Control
# Issue 4019 & 4030 R2 (Tier 3 UI Wave 2E, Admiral Desk AD5): the faction's signature battle rule glyph, a crisp
# vector tactical emblem aligned beside the Battle Rule banner. Pure UI vector linework in the Wave 2 palette
# (RULEBOOK 6.9a: an interface mark, never a battle effect, zero textures).
#   Colours by meaning: your hulls in the primary ink, faction maneuvers in the faction accent (Kit.faction_accent),
#   fire/impact in ember act colour, shields in Glacier only, backdrop ticks in subtle steel edge.
#   One beat: on show and on hover the move plays once (BEAT_TIME) and holds its still pose; under Reduce Motion it
#   draws the still pose immediately and stops processing. Constant size per layout so the desk never shifts.
const T3 := preload("res://ui/theme/t3_kit.gd")

const BEAT_TIME := 0.9           # seconds for the one beat
const SIZE := Vector2(232, 86)   # design px of the drawing area at the desk's normal layout
const SIZE_COMPACT := Vector2(200, 72)
const PIP := 14.0                # design px base hull scale, before DRAW_K
const DRAW_K := 1.5              # issue 4030: marks scale cleanly inside the constant box
const INSET := Vector2(14, 12)   # design px kept clear inside the drawing area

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
var _shapes: Array = []          # the faction's tactical emblem geometry in unit coordinates


func setup(faction: String, scale_k: float, compact: bool, move_col: Color, rm: bool) -> void:
	fac = faction
	k = scale_k
	accent = move_col
	reduce_motion = rm
	name = "DeskDiagram"
	var s := SIZE_COMPACT if compact else SIZE
	custom_minimum_size = Vector2(T3.px(s.x, k), T3.px(s.y, k))
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mouse_filter = Control.MOUSE_FILTER_PASS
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


func shape_sig() -> String:
	var out := PackedStringArray()
	for s: Dictionary in _shapes:
		var tag := str(s.kind)
		if s.has("style"):
			tag += ":" + str(s.style)
		if float(s.get("bow", 0.0)) != 0.0:
			tag += "~"
		if bool(s.get("dashed", false)):
			tag += "."
		out.append(tag)
	return fac + ":" + ",".join(out)


# ---------------------------------------------------------------- the six tactical emblems
# Unit coordinates (0..1 across the drawing area, x toward the target). Each element reveals from `at` to `to`.
static func _scene(f: String) -> Array:
	match f:
		"voidsworn":
			# Sunward Line of Battle: 3-ship cathedral echelon after a 2-hex advance converging lance + broadsides onto a locked reticle.
			return [
				{kind = "ticks", a = Vector2(0.05, 0.50), b = Vector2(0.18, 0.50), count = 2, col = "edge", at = 0.0, to = 0.28},
				{kind = "link", a = Vector2(0.37, 0.18), b = Vector2(0.24, 0.50), col = "edge", dashed = true, at = 0.05, to = 0.30},
				{kind = "link", a = Vector2(0.37, 0.82), b = Vector2(0.24, 0.50), col = "edge", dashed = true, at = 0.05, to = 0.30},
				{kind = "beam", a = Vector2(0.45, 0.20), b = Vector2(0.83, 0.44), col = "move", bow = 0.16, heavy = false, at = 0.25, to = 0.95},
				{kind = "beam", a = Vector2(0.45, 0.80), b = Vector2(0.83, 0.56), col = "move", bow = -0.16, heavy = false, at = 0.25, to = 0.95},
				{kind = "beam", a = Vector2(0.34, 0.50), b = Vector2(0.82, 0.50), col = "fire", heavy = true, at = 0.20, to = 0.92},
				{kind = "hull", style = "sunward", c = Vector2(0.25, 0.50), dir = Vector2.RIGHT, col = "own", s = 1.15},
				{kind = "hull", style = "sunward", c = Vector2(0.39, 0.18), dir = Vector2(1.0, 0.15), col = "own", s = 0.82},
				{kind = "hull", style = "sunward", c = Vector2(0.39, 0.82), dir = Vector2(1.0, -0.15), col = "own", s = 0.82},
				{kind = "reticle", style = "target", c = Vector2(0.88, 0.50), col = "fire", at = 0.15},
			]
		"corsair":
			# Hullbreaker Close In: jagged ram-wedge charging along thrust chevrons straight into ember boarding clamp jaws.
			return [
				{kind = "hull", style = "corsair", c = Vector2(0.11, 0.44), dir = Vector2.RIGHT, col = "quiet", s = 0.85, ghost = true},
				{kind = "chevrons", a = Vector2(0.18, 0.45), b = Vector2(0.55, 0.48), count = 3, col = "move", at = 0.0, to = 0.58},
				{kind = "beam", a = Vector2(0.16, 0.84), b = Vector2(0.58, 0.64), col = "move", bow = -0.14, heavy = false, at = 0.10, to = 0.68},
				{kind = "ride", style = "corsair", a = Vector2(0.14, 0.44), b = Vector2(0.62, 0.49), col = "own", s = 1.15, at = 0.0, to = 0.62},
				{kind = "ride", style = "corsair", a = Vector2(0.14, 0.85), b = Vector2(0.60, 0.65), col = "own", bow = -0.14, s = 0.80, at = 0.10, to = 0.68},
				{kind = "reticle", style = "target", c = Vector2(0.82, 0.52), col = "quiet"},
				{kind = "reticle", style = "clamp", c = Vector2(0.80, 0.52), col = "fire", at = 0.65},
			]
		"hegemony":
			# Directorate Lock/Grid: rigid 3-hull phalanx linked by command lattice behind a Glacier shield wall, projecting precision lock beams.
			return [
				{kind = "grid", x = 0.22, y0 = 0.18, y1 = 0.82, col = "edge", at = 0.0, to = 0.25},
				{kind = "bulwark", c = Vector2(0.24, 0.20), r = 14.5, ang = 0.95, col = "shield", at = 0.12},
				{kind = "bulwark", c = Vector2(0.24, 0.50), r = 16.5, ang = 1.05, col = "shield", at = 0.12},
				{kind = "bulwark", c = Vector2(0.24, 0.80), r = 14.5, ang = 0.95, col = "shield", at = 0.12},
				{kind = "beam", a = Vector2(0.41, 0.22), b = Vector2(0.82, 0.45), col = "fire", heavy = false, at = 0.35, to = 0.95},
				{kind = "beam", a = Vector2(0.43, 0.50), b = Vector2(0.81, 0.50), col = "fire", heavy = true, at = 0.35, to = 0.95},
				{kind = "beam", a = Vector2(0.41, 0.78), b = Vector2(0.82, 0.55), col = "fire", heavy = false, at = 0.35, to = 0.95},
				{kind = "hull", style = "directorate", c = Vector2(0.22, 0.20), dir = Vector2.RIGHT, col = "own", s = 0.84},
				{kind = "hull", style = "directorate", c = Vector2(0.22, 0.50), dir = Vector2.RIGHT, col = "own", s = 1.08},
				{kind = "hull", style = "directorate", c = Vector2(0.22, 0.80), dir = Vector2.RIGHT, col = "own", s = 0.84},
				{kind = "reticle", style = "lock", c = Vector2(0.87, 0.50), col = "fire", at = 0.20},
			]
		"ithar":
			# Glasswright Refraction/Beam: crystalline prism refracting a sharp lance while a sleek crescent hull glides back with recharged shields.
			return [
				{kind = "prism", c = Vector2(0.44, 0.42), col = "move", at = 0.0},
				{kind = "beam", a = Vector2(0.49, 0.39), b = Vector2(0.83, 0.25), col = "fire", heavy = true, split = true, at = 0.0, to = 0.48},
				{kind = "reticle", style = "target", c = Vector2(0.88, 0.23), col = "fire"},
				{kind = "beam", a = Vector2(0.41, 0.48), b = Vector2(0.18, 0.76), col = "move", bow = 0.34, heavy = false, dashed = true, at = 0.42, to = 0.96},
				{kind = "ride", style = "glasswright", a = Vector2(0.42, 0.45), b = Vector2(0.18, 0.77), col = "own", bow = 0.34, s = 1.05, at = 0.42, to = 0.96},
				{kind = "bulwark", c = Vector2(0.20, 0.76), r = 13.5, ang = 1.15, col = "shield", at = 0.82},
			]
		"chorus":
			# Chorus Swarm/Bio: crescent brood-mother sweeping a high flanking stalker plus a 3-dart bio-swarm enveloping the target.
			return [
				{kind = "beam", a = Vector2(0.23, 0.42), b = Vector2(0.75, 0.21), col = "move", bow = 0.30, heavy = false, at = 0.0, to = 0.80},
				{kind = "beam", a = Vector2(0.50, 0.50), b = Vector2(0.82, 0.55), col = "fire", heavy = false, at = 0.30, to = 0.96},
				{kind = "beam", a = Vector2(0.56, 0.67), b = Vector2(0.82, 0.59), col = "fire", heavy = false, at = 0.36, to = 0.96},
				{kind = "beam", a = Vector2(0.47, 0.81), b = Vector2(0.82, 0.63), col = "fire", bow = -0.10, heavy = false, at = 0.42, to = 0.96},
				{kind = "hull", style = "chorus", c = Vector2(0.17, 0.55), dir = Vector2.RIGHT, col = "own", s = 1.25},
				{kind = "ride", style = "chorus", a = Vector2(0.22, 0.42), b = Vector2(0.78, 0.21), col = "own", bow = 0.30, s = 0.88, at = 0.0, to = 0.80},
				{kind = "hull", style = "swarm", c = Vector2(0.46, 0.49), dir = Vector2(1.0, 0.12), col = "move", s = 0.72},
				{kind = "hull", style = "swarm", c = Vector2(0.52, 0.66), dir = Vector2(1.0, -0.18), col = "move", s = 0.72},
				{kind = "hull", style = "swarm", c = Vector2(0.43, 0.81), dir = Vector2(1.0, -0.35), col = "move", s = 0.72},
				{kind = "reticle", style = "target", c = Vector2(0.88, 0.57), col = "fire"},
			]
		"deathless":
			# Eclipse Shadow/Rise: shattered wreck beneath an eclipse crescent rising along a phase-fold arc into a reborn hull firing forward.
			return [
				{kind = "eclipse", c = Vector2(0.49, 0.26), r = 17.0, col = "move", at = 0.18},
				{kind = "wreck", c = Vector2(0.35, 0.77), col = "quiet"},
				{kind = "beam", a = Vector2(0.39, 0.68), b = Vector2(0.48, 0.33), col = "move", bow = 0.42, heavy = false, dashed = true, at = 0.0, to = 0.65},
				{kind = "beam", a = Vector2(0.58, 0.28), b = Vector2(0.83, 0.46), col = "fire", heavy = true, at = 0.68, to = 0.98},
				{kind = "hull", style = "eclipse", c = Vector2(0.14, 0.44), dir = Vector2.RIGHT, col = "quiet", s = 0.82},
				{kind = "hull", style = "eclipse", c = Vector2(0.51, 0.26), dir = Vector2(1.0, 0.22), col = "own", s = 1.12, at = 0.62},
				{kind = "reticle", style = "target", c = Vector2(0.88, 0.49), col = "fire"},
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
		"edge":
			return T3.colour(&"edge_lit")
	return T3.colour(&"text_dim")


func _at(u: Vector2) -> Vector2:
	var inset := INSET * k
	return inset + (size - inset * 2.0) * u


static func _bez(a: Vector2, b: Vector2, bow: float, t: float) -> Vector2:
	var d := b - a
	var length := maxf(0.001, d.length())
	var ctrl := (a + b) * 0.5 + Vector2(d.y, -d.x) / length * length * bow
	return a.lerp(ctrl, t).lerp(ctrl.lerp(b, t), t)


func _draw() -> void:
	if size.x < 4.0 or size.y < 4.0:
		return
	var dk := k * DRAW_K
	_draw_backdrop_ticks()
	for s: Dictionary in _shapes:
		var at := float(s.get("at", 0.0))
		var to := float(s.get("to", at))
		var reach := 1.0 if beat >= 1.0 else (clampf((beat - at) / maxf(0.001, to - at), 0.0, 1.0) if to > at else (1.0 if beat >= at else 0.0))
		if reach <= 0.0:
			continue
		match str(s.kind):
			"ticks":
				_draw_wake_ticks(_at(s.a), _at(s.b), int(s.get("count", 2)), reach, _col(str(s.col)))
			"link":
				T3.draw_vector(self, _at(s.a), _at(s.b), Color(_col(str(s.col)), 0.55), k, 0.0, reach, bool(s.get("dashed", true)), false)
			"grid":
				_draw_command_grid(float(s.x), float(s.y0), float(s.y1), reach, _col(str(s.col)))
			"chevrons":
				_draw_chevrons(_at(s.a), _at(s.b), int(s.get("count", 3)), reach, _col(str(s.col)))
			"beam":
				_draw_beam(_at(s.a), _at(s.b), float(s.get("bow", 0.0)), reach, _col(str(s.col)),
					bool(s.get("heavy", false)), bool(s.get("dashed", false)), bool(s.get("split", false)))
			"hull":
				_draw_hull(_at(s.c), Vector2(s.dir), PIP * float(s.get("s", 1.0)) * k, str(s.style),
					_col(str(s.col)), bool(s.get("ghost", false)))
			"ride":
				var a := _at(s.a)
				var b := _at(s.b)
				var bow := float(s.get("bow", 0.0))
				var p := _bez(a, b, bow, reach)
				var ahead := _bez(a, b, bow, minf(1.0, reach + 0.03)) - _bez(a, b, bow, maxf(0.0, reach - 0.03))
				if ahead.length_squared() < 0.0001:
					ahead = b - a
				_draw_hull(p, ahead, PIP * float(s.get("s", 1.0)) * k, str(s.style), _col(str(s.col)), false)
			"reticle":
				_draw_reticle(_at(s.c), str(s.style), _col(str(s.col)))
			"bulwark":
				_draw_bulwark(_at(s.c), float(s.get("r", 15.0)) * k, float(s.get("ang", 1.0)), _col(str(s.col)))
			"prism":
				_draw_prism(_at(s.c), _col(str(s.col)))
			"eclipse":
				_draw_eclipse(_at(s.c), float(s.get("r", 16.0)) * k, _col(str(s.col)))
			"wreck":
				_draw_wreck(_at(s.c), _col(str(s.col)))


# Subtle military-HUD reference rule: faint horizon line and corner registration ticks so every glyph sits grounded.
func _draw_backdrop_ticks() -> void:
	var hair := Color(T3.colour(&"edge_lit"), 0.16)
	var w := maxf(1.0, 1.0 * k)
	var cy := roundf(size.y * 0.5)
	draw_line(Vector2(6.0 * k, cy), Vector2(size.x - 6.0 * k, cy), Color(hair, 0.10), w, true)
	var tick := 5.0 * k
	var m := 5.0 * k
	draw_line(Vector2(m, m), Vector2(m + tick, m), hair, w, true)
	draw_line(Vector2(m, m), Vector2(m, m + tick), hair, w, true)
	draw_line(Vector2(size.x - m, size.y - m), Vector2(size.x - m - tick, size.y - m), hair, w, true)
	draw_line(Vector2(size.x - m, size.y - m), Vector2(size.x - m, size.y - m - tick), hair, w, true)


func _draw_wake_ticks(a: Vector2, b: Vector2, count: int, reach: float, col: Color) -> void:
	var w := maxf(1.4, 1.5 * k)
	var dir := (b - a).normalized()
	var n := Vector2(-dir.y, dir.x)
	var h := 5.5 * k
	for i in count:
		var t := float(i + 1) / float(count + 1)
		if t > reach:
			break
		var p := a.lerp(b, t)
		var c := Color(col, 0.45 + 0.35 * t)
		draw_polyline(PackedVector2Array([p - dir * (3.0 * k) + n * h, p + dir * (2.5 * k), p - dir * (3.0 * k) - n * h]), c, w, true)


func _draw_command_grid(ux: float, uy0: float, uy1: float, reach: float, col: Color) -> void:
	var a := _at(Vector2(ux, uy0))
	var b := _at(Vector2(ux, uy1))
	var mid := a.lerp(b, 0.5)
	var p0 := mid.lerp(a, reach)
	var p1 := mid.lerp(b, reach)
	var w := maxf(1.5, 1.6 * k)
	draw_line(p0, p1, Color(col, 0.65), w, true)
	# Crisp command nodes linking the three phalanx hulls.
	for uy in [uy0, (uy0 + uy1) * 0.5, uy1]:
		var np := _at(Vector2(ux - 0.08, uy))
		var anchor := _at(Vector2(ux, uy))
		draw_line(np, anchor, Color(col, 0.45), maxf(1.0, 1.2 * k), true)


func _draw_chevrons(a: Vector2, b: Vector2, count: int, reach: float, col: Color) -> void:
	var dir := (b - a).normalized()
	var n := Vector2(-dir.y, dir.x)
	var w := maxf(1.6, 1.8 * k)
	draw_line(a, a.lerp(b, reach), Color(col, 0.35), maxf(1.2, 1.2 * k), true)
	for i in count:
		var t := (float(i) + 0.55) / float(count)
		if t > reach:
			break
		var p := a.lerp(b, t)
		var span := (5.0 + float(i) * 1.1) * k
		var c := Color(col, 0.55 + 0.45 * t)
		draw_polyline(PackedVector2Array([p - dir * (4.0 * k) + n * span, p + dir * (2.5 * k), p - dir * (4.0 * k) - n * span]), c, w, true)


func _draw_beam(a: Vector2, b: Vector2, bow: float, reach: float, col: Color, heavy: bool, dashed: bool, split: bool) -> void:
	var steps := 14 if not is_zero_approx(bow) else 2
	var pts := PackedVector2Array()
	for i in steps + 1:
		var t := reach * float(i) / float(steps)
		pts.append(_bez(a, b, bow, t) if not is_zero_approx(bow) else a.lerp(b, t))
	if pts.size() < 2:
		return
	var core_w := (2.4 if heavy else 1.6) * k
	if dashed:
		for i in range(0, pts.size() - 1, 2):
			draw_line(pts[i], pts[i + 1], Color(col, 0.85), core_w, true)
	else:
		# Translucent outer beam halo + razor core for focal contrast.
		draw_polyline(pts, Color(col, 0.28 if heavy else 0.20), core_w * 2.6, true)
		draw_polyline(pts, col, core_w, true)
		if heavy:
			draw_polyline(pts, Color(T3.colour(&"text"), 0.65), maxf(1.0, 0.9 * k), true)
	if split and reach > 0.25:
		var dir := (b - a).normalized()
		var n := Vector2(-dir.y, dir.x)
		var tip := a.lerp(b, reach)
		for side in [-1.0, 1.0]:
			draw_line(a, tip + n * (4.5 * k * side), Color(accent, 0.45), maxf(1.0, 1.1 * k), true)
	# Precision arrowhead at the beam tip (except dashed glide ribbons).
	if not dashed and reach > 0.15:
		var tip: Vector2 = pts[pts.size() - 1]
		var prev: Vector2 = pts[pts.size() - 2]
		var dir := (tip - prev).normalized()
		var n := Vector2(-dir.y, dir.x)
		var hl := (5.5 if heavy else 4.5) * k
		var hw := (3.2 if heavy else 2.6) * k
		draw_polyline(PackedVector2Array([tip - dir * hl + n * hw, tip, tip - dir * hl - n * hw]), col, maxf(1.4, 1.5 * k), true)


func _hull_poly(style: String) -> PackedVector2Array:
	match style:
		"sunward":
			# Cathedral lance prow + broadside sponsons + recessed stern.
			return PackedVector2Array([
				Vector2(1.05, 0.0), Vector2(0.32, 0.28), Vector2(0.14, 0.56), Vector2(-0.44, 0.46),
				Vector2(-0.62, 0.22), Vector2(-0.82, 0.26), Vector2(-0.68, 0.0), Vector2(-0.82, -0.26),
				Vector2(-0.62, -0.22), Vector2(-0.44, -0.46), Vector2(0.14, -0.56), Vector2(0.32, -0.28),
			])
		"corsair":
			# Jagged twin-tusked ramming prow + swept predator wings.
			return PackedVector2Array([
				Vector2(1.05, 0.20), Vector2(0.56, 0.06), Vector2(0.56, -0.06), Vector2(1.05, -0.20),
				Vector2(0.28, -0.46), Vector2(-0.56, -0.64), Vector2(-0.34, -0.18), Vector2(-0.74, 0.0),
				Vector2(-0.34, 0.18), Vector2(-0.56, 0.64), Vector2(0.28, 0.46),
			])
		"directorate":
			# Chamfered armored slab prow + rigid flank deck.
			return PackedVector2Array([
				Vector2(0.92, 0.24), Vector2(0.68, 0.48), Vector2(-0.70, 0.48), Vector2(-0.84, 0.26),
				Vector2(-0.84, -0.26), Vector2(-0.70, -0.48), Vector2(0.68, -0.48), Vector2(0.92, -0.24),
			])
		"glasswright":
			# Swept crystalline crescent wings + needle bow.
			return PackedVector2Array([
				Vector2(1.12, 0.0), Vector2(0.22, 0.22), Vector2(-0.46, 0.72), Vector2(-0.18, 0.16),
				Vector2(-0.72, 0.0), Vector2(-0.18, -0.16), Vector2(-0.46, -0.72), Vector2(0.22, -0.22),
			])
		"chorus":
			# Organic curved brood carapace with forward mandibles.
			return PackedVector2Array([
				Vector2(0.96, 0.36), Vector2(0.36, 0.14), Vector2(0.36, -0.14), Vector2(0.96, -0.36),
				Vector2(0.42, -0.62), Vector2(-0.24, -0.58), Vector2(-0.78, -0.24), Vector2(-0.52, 0.0),
				Vector2(-0.78, 0.24), Vector2(-0.24, 0.58), Vector2(0.42, 0.62),
			])
		"swarm":
			# Razor bio-swarm dart chevron.
			return PackedVector2Array([
				Vector2(0.95, 0.0), Vector2(-0.55, 0.58), Vector2(-0.22, 0.0), Vector2(-0.55, -0.58),
			])
		"eclipse":
			# Obsidian lance-blade spire with swept eclipse fins.
			return PackedVector2Array([
				Vector2(1.10, 0.0), Vector2(0.24, 0.24), Vector2(-0.18, 0.64), Vector2(-0.40, 0.24),
				Vector2(-0.84, 0.0), Vector2(-0.40, -0.24), Vector2(-0.18, -0.64), Vector2(0.24, -0.24),
			])
	return PackedVector2Array([Vector2(0.9, 0.0), Vector2(-0.6, 0.5), Vector2(-0.35, 0.0), Vector2(-0.6, -0.5)])


func _draw_hull(c: Vector2, dir: Vector2, sz: float, style: String, col: Color, ghost: bool) -> void:
	var f := dir.normalized() if dir.length_squared() > 0.0001 else Vector2.RIGHT
	var n := Vector2(-f.y, f.x)
	var raw := _hull_poly(style)
	var pts := PackedVector2Array()
	for v in raw:
		pts.append(c + f * (v.x * sz) + n * (v.y * sz))
	if ghost:
		var loop := pts.duplicate()
		loop.append(pts[0])
		draw_polyline(loop, Color(col, 0.55), maxf(1.2, 1.3 * k), true)
		return
	draw_colored_polygon(pts, col)
	# Subtle dark inner spine line gives crisp miniature silhouette definition at 1x size.
	draw_line(c - f * (sz * 0.42), c + f * (sz * 0.48), Color(T3.colour(&"groove"), 0.72), maxf(1.1, 1.2 * k), true)


func _draw_reticle(c: Vector2, style: String, col: Color) -> void:
	var r := 9.5 * k
	var w := maxf(1.5, 1.6 * k)
	match style:
		"lock":
			# Precision squared lock box with corner crosshairs (Directorate).
			var rect := Rect2(c - Vector2(r, r), Vector2(r * 2.0, r * 2.0))
			T3.draw_brackets(self, rect, col, k, 5.5)
			var inner := PackedVector2Array([c + Vector2(0, -r * 0.42), c + Vector2(r * 0.42, 0), c + Vector2(0, r * 0.42), c + Vector2(-r * 0.42, 0), c + Vector2(0, -r * 0.42)])
			draw_polyline(inner, Color(col, 0.85), maxf(1.2, 1.3 * k), true)
			draw_line(c - Vector2(r * 1.35, 0), c - Vector2(r * 0.75, 0), Color(col, 0.6), w * 0.8, true)
			draw_line(c + Vector2(r * 0.75, 0), c + Vector2(r * 1.35, 0), Color(col, 0.6), w * 0.8, true)
		"clamp":
			# Heavy ember boarding grapple claws closing on the target (Hullbreakers).
			var cr := 13.0 * k
			var cw := maxf(2.0, 2.2 * k)
			draw_polyline(PackedVector2Array([c + Vector2(-cr * 0.85, -cr * 0.55), c + Vector2(-cr * 0.15, -cr * 0.95), c + Vector2(cr * 0.85, -cr * 0.35)]), col, cw, true)
			draw_polyline(PackedVector2Array([c + Vector2(-cr * 0.85, cr * 0.55), c + Vector2(-cr * 0.15, cr * 0.95), c + Vector2(cr * 0.85, cr * 0.35)]), col, cw, true)
			# Impact spike ticks at bow contact.
			for dy in [-1.0, 1.0]:
				draw_line(c + Vector2(-cr * 0.55, dy * cr * 0.18), c + Vector2(-cr * 0.95, dy * cr * 0.42), Color(T3.colour(&"text"), 0.8), maxf(1.2, 1.3 * k), true)
		_:
			# Crisp tactical reticle: angled diamond core + four corner bracket ticks.
			var d := r * 0.55
			var dia := PackedVector2Array([c + Vector2(0, -d), c + Vector2(d, 0), c + Vector2(0, d), c + Vector2(-d, 0), c + Vector2(0, -d)])
			draw_polyline(dia, Color(T3.colour(&"text_quiet"), 0.85), maxf(1.3, 1.4 * k), true)
			var rect := Rect2(c - Vector2(r, r), Vector2(r * 2.0, r * 2.0))
			T3.draw_brackets(self, rect, col, k, 4.5)
			draw_colored_polygon(PackedVector2Array([c + Vector2(0, -2.0 * k), c + Vector2(2.0 * k, 0), c + Vector2(0, 2.0 * k), c + Vector2(-2.0 * k, 0)]), col)


func _draw_bulwark(c: Vector2, r: float, half_ang: float, col: Color) -> void:
	# Layered Glacier shield wall arc: subtle wide translucent energy band + razor bright outer arc.
	draw_arc(c, r, -half_ang, half_ang, 18, Color(col, 0.26), maxf(3.0, 4.2 * k), true)
	draw_arc(c, r, -half_ang, half_ang, 18, col, maxf(1.8, 2.0 * k), true)


func _draw_prism(c: Vector2, col: Color) -> void:
	var rx := 8.5 * k
	var ry := 12.5 * k
	var outer := PackedVector2Array([c + Vector2(0, -ry), c + Vector2(rx, 0), c + Vector2(0, ry), c + Vector2(-rx, 0), c + Vector2(0, -ry)])
	draw_colored_polygon(outer.slice(0, 4), Color(col, 0.22))
	draw_polyline(outer, col, maxf(1.6, 1.8 * k), true)
	# Internal refractive facet lines.
	draw_line(c + Vector2(0, -ry), c + Vector2(0, ry), Color(T3.colour(&"text"), 0.55), maxf(1.0, 1.1 * k), true)
	draw_line(c + Vector2(-rx * 0.5, 0), c + Vector2(rx, 0), Color(col, 0.75), maxf(1.0, 1.1 * k), true)


func _draw_eclipse(c: Vector2, r: float, col: Color) -> void:
	# Shadowed eclipse crescent: dark eclipsed core + luminous outer crescent arc.
	draw_arc(c, r, -PI * 0.85, PI * 0.85, 24, Color(col, 0.22), maxf(3.2, 4.0 * k), true)
	draw_arc(c, r, -PI * 0.72, PI * 0.72, 24, col, maxf(1.6, 1.9 * k), true)
	draw_arc(c + Vector2(2.2 * k, 0), r * 0.78, -PI * 0.62, PI * 0.62, 18, Color(T3.colour(&"groove"), 0.85), maxf(2.0, 2.4 * k), true)


func _draw_wreck(c: Vector2, col: Color) -> void:
	# Fractured split-hull silhouette: two separated hull halves with an angled breach gap.
	var sz := 9.0 * k
	var left_half := PackedVector2Array([
		c + Vector2(-sz * 1.15, -sz * 0.45), c + Vector2(-sz * 0.15, -sz * 0.55),
		c + Vector2(-sz * 0.35, sz * 0.50), c + Vector2(-sz * 1.05, sz * 0.38),
	])
	var right_half := PackedVector2Array([
		c + Vector2(sz * 0.20, -sz * 0.42), c + Vector2(sz * 1.15, -sz * 0.05),
		c + Vector2(sz * 0.18, sz * 0.45), c + Vector2(sz * 0.05, 0.0),
	])
	for poly: PackedVector2Array in [left_half, right_half]:
		draw_colored_polygon(poly, Color(col, 0.38))
		var loop := poly.duplicate()
		loop.append(poly[0])
		draw_polyline(loop, col, maxf(1.3, 1.4 * k), true)
	# Subtle breach tick through the fracture.
	draw_line(c + Vector2(-sz * 0.12, -sz * 0.68), c + Vector2(sz * 0.12, sz * 0.68), Color(T3.colour(&"act"), 0.75), maxf(1.2, 1.3 * k), true)
