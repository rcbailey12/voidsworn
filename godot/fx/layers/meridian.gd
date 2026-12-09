extends RefCounted
# Issue 3139 (Neon 3116 sec 3.2; run 5: Neon spec contrib/neon/specs/meridian_detail_3139.md, Option B, Ryan Dec 8):
# the Meridian Directorate death at the Sunward standard. A disciplined electrical break, never a fire, soot or a round
# glow ball (deaths_and_hits.md "How each faction dies"). RULEBOOK 6.9a (R492): every layer drawn here is an authored
# Blender flipbook (tools/blender/vfx/pilot/meridian_recipe.py, published as the registry's meridian_death event:
# flash, arc, pop, sparks, smoke); this file only places, times and points them, and sets the cold lights.
#   tell:   the exact cut seams light electric blue (fx_death _show_exact_tell), and each chain blast is a capacitor pop
#           (pop card and a spark burst, no smoke clump; chain blasts throw a spark burst, chain_sparks).
#   split:  the capacitor discharge lies along the tear on the deck over the cut, inside the beam (flash card), two
#           busbar arcs strike along the seam, sparks and conduit glints fly out of both faces, a cold light holds on the
#           torn faces, and coolant/ozone vents out of the gap (smoke cards).
#   after:  busbar arcs jump the gap and fork (fx_death _arcs), capacitor pops fire on both torn faces (face_pops) and late
#           arcs snap between the drifting halves (late_ticks).
# The pieces, insides, debris and finish are the ship's own (issue 3064, R546).

const LOOK := preload("res://fx/faction_look.gd")
const PILOT := preload("res://fx/layers/pilot.gd")

const KEY := "meridian_death"
const FACTION := "hegemony"
const GAP_SHARE := 0.32      # the split discharge's half length, as a share of the hull's beam (inside the beam)
const LIFT_SHARE := 0.04     # the split cards sit on the deck over the cut, this share of the beam toward the camera
const POP_SHARE := 0.055     # a chain or wreck pop's half length, as a share of the hull's length (beat 1)
const HOLD := 0.60           # the cold light held on the torn faces after the split (Sunward SPLIT_FIRE_HOLD)
const HOLD_PEAK := 3.6
const SPARK_SHARE := 0.32    # a split spark burst's card half-width, as a share of the beam (tight to the parting gap)
const MIST_AT := 0.10        # the coolant vents this long after the split
const MIST_SHARE := 1.25     # a vent card's width, as a share of the beam
const MIST_LIFE := 1.90
const MIST_TAIL_AT := 0.55   # secondary lingering coolant vent so the parting gap stays filled through +4.5 s
const MIST_TAIL_LIFE := 2.10
const TELL_BEATS_BIG := [0.275, 0.36, 0.49, 0.57, 0.70, 0.83, 0.93]
const TELL_BEATS_SMALL := [0.30, 0.52, 0.74, 0.90]
const TICKS := [0.52, 0.88, 1.30, 1.75]              # post-split arc beats after breakup (seconds)
const TICK_COUNTS := [4, 3, 2, 1]                    # monotonically decaying bolt counts per beat on big/capital hulls (run 9)
const TICK_POWER := [1.35, 1.02, 0.72, 0.48]         # monotonically decaying electrical power per beat (run 9)
const TICK_LIFE := [0.88, 0.76, 0.64, 0.52]          # monotonically decaying bolt duration scale per beat (run 9)
const TICK_GAP_CAP := [0.82, 0.70, 0.0, 0.0]         # max cross-gap distance per beat (share of beam W); 0 = torn-face only
const TICK_CROSS_SLOTS := [2, 1, 0, 0]               # max close-gap bolts per beat before remaining slots hug torn faces
const TICK_FACE_SPAN := [0.58, 0.48, 0.38, 0.30]     # preferred max localized same-face arc span (share of beam W)
const TICK_GAP_MAX_SHARE := 0.82                     # hard ceiling on any late-tick cross-gap bridge (share of beam W)
const FACE_POPS := [0.45, 0.72, 1.05, 1.40, 1.80, 2.20]   # torn-face capacitor pops after the arcs start (seconds)
# Issue 3139 run 8: 4 staggered split bolts fanning across and slightly proud of the parting cut so the discharge reads
# as a multi-bolt cluster at cam 170 without piling up into a white blob at cam 26.
# [delay, cross_off, along_off, lift_extra, along_w, cross_w, up_w, span_mult, power_mult, life_scale, spin_pi, flip_y]
const SPLIT_ARCS := [
	[0.010,  0.10,  0.00, 0.04,  0.92,  0.35, 0.16, 1.18, 0.76, 1.05, false, false],
	[0.035, -0.11,  0.04, 0.05,  0.85, -0.48, 0.22, 1.08, 0.72, 1.05, true,  true],
	[0.070,  0.06, -0.08, 0.12,  0.62,  0.72, 0.32, 1.12, 0.70, 1.10, false, false],
	[0.110, -0.06,  0.12, 0.06, -0.44,  0.86, 0.24, 0.92, 0.66, 1.10, true,  true],
]
const TELL := Color(0.16, 0.52, 1.0)  # the seam tell's body: saturated electric blue, so AgX keeps it blue on pale steel
const TIP := Color(0.62, 0.92, 1.0)   # the seam tell's running tip: cyan (Sunward's is orange)
const TELL_LIFT := 0.06
const TELL_LIFT_PX := 2.0
# The baked extents (meridian_recipe.py, 4 unit domain): the discharge strands reach 0.81 of the card's half width,
# the arc's ends sit at ARC_ENDS (0.81), a pop's chips reach about 0.52.
const FLASH_REACH := 0.81
const ARC_REACH := 0.81
const POP_REACH := 0.52


static func active(src) -> bool:
	if not (src is Object) or not is_instance_valid(src): return false
	if src.get("squadron") == true or src.get("faction") != FACTION or src.has_meta("death_melt"): return false
	return str(LOOK.of(FACTION).get("death", {}).get("style", "")) == "arc"


# A seeded draw from a point and a slot, in [lo, hi). Never the effects' shared random sequence, so wreck spins and
# chips roll as they would without these layers.
static func _r(p: Vector3, k: int, lo: float, hi: float) -> float:
	var h := fposmod(sin(p.dot(Vector3(12.9898, 78.233, 37.719)) + float(k) * 4.1414) * 43758.5453, 1.0)
	return lerpf(lo, hi, h)


static func light_col() -> Color:
	var v: Variant = LOOK.of(FACTION).get("death", {}).get("light")
	return Color(float(v[0]), float(v[1]), float(v[2])) if v is Array and v.size() >= 3 else Color(0.62, 0.8, 1.0)


## True once the authored set is published (registry.json meridian_death, all five Option B layers loadable).
static func ready() -> bool:
	for layer in ["flash", "arc", "pop", "sparks", "smoke"]:
		if PILOT.bindings(KEY, layer).is_empty(): return false
	return true


static func life(layer: String) -> float:
	var row: Variant = PILOT.event(KEY).get("maps", {}).get(layer)
	return float(row.get("life", 0.3)) if row is Dictionary else 0.3


static func arc_variants() -> int:
	var row: Variant = PILOT.event(KEY).get("maps", {}).get("arc")
	var n := int(row.get("variants", 1)) if row is Dictionary else 1
	return clampi(n, 1, 4)


# fx.warmup: the five cards come from pilot.gd prepare_cards (meridian_death joins its keys when a Meridian ship is in
# the battle), so nothing extra here.
static func warm_mats(_fx) -> Array:
	return []


## One authored card. `axis` is the baked +X (the tear for flash and arc, the throw for pop, sparks and smoke); `width`
## the card's world width; `src` null for a card between drifting pieces (it books no spawn against the plating).
## `stretch` squeezes the card along its axis (an arc seen end on); `flip_y` mirrors vertically for silhouette variety.
static func card(fx, src, layer: String, p: Vector3, axis: Vector3, at: float, width: float, power: float, soft: bool,
		frame = null, life_scale := 1.0, velocity := Vector3.ZERO, stretch := 1.0, spin := 0.0,
		flip_y := false) -> MeshInstance3D:
	if width <= 0.0 or not p.is_finite(): return null
	var pic := PILOT.draw(fx, KEY, layer, p, axis, at, width, life(layer) * life_scale, power, 0.0, soft, src, null,
		velocity, frame, true)
	if pic == null: return null
	var m := pic.material_override as ShaderMaterial
	m.set_shader_parameter("pic_shape", Vector2(clampf(stretch, 0.3, 1.0), -1.0 if flip_y else 1.0))
	m.set_shader_parameter("pic_spin", spin)
	pic.set_meta("meridian_layer", layer)
	return pic


## One authored tapered busbar arc card selecting a distinct variant row when the packed arc sheet holds multiple variants.
static func arc_card(fx, src, p: Vector3, axis: Vector3, at: float, width: float, power: float, soft: bool,
		frame = null, life_scale := 1.0, stretch := 1.0, spin := 0.0, variant_idx := 0,
		flip_y := false) -> MeshInstance3D:
	var pic := card(fx, src, "arc", p, axis, at, width, power, soft, frame, life_scale, Vector3.ZERO, stretch, spin, flip_y)
	if pic == null: return null
	for k in ["meridian_tick_idx", "meridian_tick_mode", "meridian_tick_a", "meridian_tick_b"]:
		if pic.has_meta(k): pic.remove_meta(k)
	var n_var := arc_variants()
	var v := posmod(variant_idx, n_var)
	pic.set_meta("meridian_arc_variant", v)
	if n_var > 1:
		var per := int(16 / n_var)
		(pic.material_override as ShaderMaterial).set_shader_parameter("meridian_cell_range", Vector2(float(v * per), float(per)))
	return pic


# How much of a world segment the battle camera sees along its length (1 face on, small end on), so an arc card
# between two points shrinks with it and its baked ends stay on them.
static func _seen(fx, d: Vector3) -> float:
	if d.length_squared() < 1e-8: return 1.0
	var cam: Camera3D = fx.camera
	if not is_instance_valid(cam): return 1.0
	var f := -cam.global_transform.basis.z.normalized()
	var n := d.normalized()
	return (n - f * n.dot(f)).length()


# The tear's direction in the world: across the beam in the break plane (fx_death _tell's grow vector, hull space),
# carried by `frame` (the hull or piece frame). With none, any direction at right angles to `away`.
static func tear_dir(s, away: Vector3, frame = null) -> Vector3:
	var grow: Array = s.get_meta("death_grow", []) if s != null else []
	var basis: Basis = (frame as Transform3D).basis if frame is Transform3D else (s.xf().basis if s != null else Basis.IDENTITY)
	if grow.size() >= 1 and grow[0] is Vector3 and not (grow[0] as Vector3).is_zero_approx():
		return (basis * (grow[0] as Vector3)).normalized()
	var n := away.normalized() if away.length_squared() > 1e-6 else Vector3.UP
	return n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()


## The split's site on the deck over the cut: [world centre, world along, half length] (inside the beam).
static func gap_site(s, c: Vector3, frame, away: Vector3) -> Array:
	var xf: Transform3D = frame if frame is Transform3D else s.xf()
	var h = s.hull
	var W: float = h.W
	var along := tear_dir(s, away, xf)
	var lc: Vector3 = xf.affine_inverse() * c
	var la: Vector3 = (xf.basis.inverse() * along).normalized()
	var box: AABB = h.box
	# a bite or lip point on the skin (a small hull has no joint here) moves in onto the hull, clear of its sides
	for i in [0, 2]:
		var m: float = minf(W * 0.10, box.size[i] * 0.25)
		lc[i] = clampf(lc[i], box.position[i] + m, box.position[i] + box.size[i] - m)
	# the deck over the cut: a cast straight down in the hull at the joint, else the box top
	var top := box.position.y + box.size.y
	var hit: Dictionary = h.ray(Vector3(lc.x, top + h.L, lc.z), Vector3.DOWN)
	lc.y = (hit["p"] as Vector3).y if not hit.is_empty() and (hit["p"] as Vector3).y > lc.y else top
	# the bar's half length: GAP_SHARE of the beam, cut back so both ends stay inside the hull's box across the beam
	var half := W * GAP_SHARE
	for i in 3:
		if absf(la[i]) < 1e-4 or i == 1: continue
		var lo: float = box.position[i]
		var hi: float = box.position[i] + box.size[i]
		var room := minf(hi - lc[i], lc[i] - lo) / absf(la[i])
		half = minf(half, maxf(room, 0.0))
	return [xf * lc, along, maxf(half, W * 0.05)]


## The split (fx_death _core_flash_inner, in place of the core card). `light_at` is the joint on the break plane.
static func split(fx, s, p: Vector3, away: Vector3, soft: bool, frame, reach: float, light_at := Vector3.INF,
		blast_shadow := false) -> void:
	var W: float = s.hull.W
	var c := light_at if light_at.is_finite() else p
	var site := gap_site(s, c, frame, away)
	var bar: Vector3 = site[0]
	var along: Vector3 = site[1]
	var half: float = site[2]
	var up: Vector3 = (frame as Transform3D).basis.y.normalized() if frame is Transform3D else Vector3.UP
	var lift := up * W * LIFT_SHARE
	var power := 2.6 if not soft else 1.0
	card(fx, s, "flash", bar + lift, along, fx.now, half / FLASH_REACH * 2.0, power, soft, frame)
	var inherited: Vector3 = s.get_meta("death_velocity", Vector3.ZERO) * 0.5
	var cross := up.cross(along).normalized()   # along the hull: out of the two torn faces
	if fx.quality != "low":
		# Run 8: a cluster of 4 staggered tapered busbar arcs fanning across the split faces and slightly proud of the
		# discharge, using distinct variants and directions so cam 170 reads unmistakable electrical discharge beside
		# the flash while cam 26 stays crisp and un-blobbed.
		for i in SPLIT_ARCS.size():
			var spec: Array = SPLIT_ARCS[i]
			var o: Vector3 = bar + lift + cross * W * float(spec[1]) + along * W * float(spec[2]) + up * W * float(spec[3])
			var dir: Vector3 = (along * float(spec[4]) + cross * float(spec[5]) + up * float(spec[6])).normalized()
			var span: float = half / ARC_REACH * 2.0 * float(spec[7])
			arc_card(fx, s, o, dir, fx.now + float(spec[0]), span, power * float(spec[8]), soft, frame,
				float(spec[9]), _seen(fx, dir), PI if bool(spec[10]) else 0.0, i, bool(spec[11]))
		# Sparks and conduit glints out of both faces, tight to the parting gap.
		for i in 2:
			var sgn := 1.0 if i == 0 else -1.0
			var dir := (up * 0.65 + cross * sgn).normalized()
			card(fx, s, "sparks", bar + lift, dir, fx.now + 0.02 + 0.04 * i, W * SPARK_SHARE * 2.0, 1.4, soft, frame,
				1.0, inherited, 1.0, _r(bar, 11 + i, -0.22, 0.22))
		# Coolant and ozone vent out of both faces of the gap, plus a slower lingering vent filling the aftermath gap.
		var smoke_base := maxf(life("smoke"), 0.01)
		for i in 2:
			var sgn := 1.0 if i == 0 else -1.0
			var dir := (up * 0.50 + cross * sgn).normalized()
			card(fx, s, "smoke", bar + cross * W * 0.06 * sgn, dir, fx.now + MIST_AT + 0.12 * i, W * MIST_SHARE, 1.0,
				soft, frame, MIST_LIFE / smoke_base, inherited, 1.0, _r(bar, 20 + i, -0.28, 0.28))
		var tail_dir := (up * 0.65 + along * (_r(bar, 25, -0.35, 0.35))).normalized()
		card(fx, s, "smoke", bar, tail_dir, fx.now + MIST_TAIL_AT, W * MIST_SHARE * 0.92, 0.88, soft, frame,
			MIST_TAIL_LIFE / smoke_base, inherited * 0.8, 1.0, _r(bar, 26, -0.35, 0.35))
	# Both torn faces catch one cold flash, then a held blue-white light, from the gap's centre (light, not a picture).
	var lc := light_col()
	if soft:
		fx.light(c, fx.now, 0.22, 2.0, lc, 3, reach)
	else:
		fx.light(c, fx.now, 0.18, 7.0, lc, 0, reach, true, blast_shadow)
	fx.light(c, fx.now + 0.10, HOLD, HOLD_PEAK, lc, 3, reach)


## A capacitor pop: replaces core.gd death_body (its GUTTER card) for every chain blast, wreck pop and cook-off of a
## Meridian hull. `beat` scales it like the core card's beat. No glow ball and no smoke.
static func pop(fx, src, p: Vector3, n: Vector3, at: float, soft: bool, frame = null, beat := 1.0) -> void:
	var L: float = src.hull.L
	var W: float = src.hull.W
	var b := clampf(beat, 0.25, 1.0)
	var b_u := clampf((b - 0.25) / 0.75, 0.0, 1.0)
	var nn := n.normalized() if n.length_squared() > 1e-6 else Vector3.UP
	var along := tear_dir(src, nn, frame)
	along = (along - nn * along.dot(nn))
	along = along.normalized() if along.length_squared() > 1e-6 else nn.cross(Vector3.RIGHT).normalized()
	var half := minf(L * POP_SHARE * b, W * GAP_SHARE)
	var pop_power := lerpf(0.85, 1.50, b_u) if not soft else lerpf(0.45, 0.70, b_u)
	card(fx, src, "pop", p, along, at, half / POP_REACH * 2.0, pop_power, soft, frame, lerpf(0.76, 1.0, b_u),
		Vector3.ZERO, 1.0, _r(p, 1, 0.0, TAU))
	if fx.quality == "low": return
	card(fx, src, "sparks", p, nn, at + 0.01, half * 2.4, lerpf(0.65, 1.20, b_u), soft, frame, lerpf(0.50, 0.70, b_u),
		src.get_meta("death_velocity", Vector3.ZERO) * 0.5, 1.0, _r(p, 2, -0.35, 0.35))


## Authored pre-split tell beat on the hull's exact cut seam: capacitor pop, spark burst, cold fill light and
## a short seam-skimming busbar arc (from beat 0 so +0.6 s reads at the Sunward standard) without touching fx.rng.
static func tell_beat(fx, s, p: Vector3, n: Vector3, frame: Transform3D, idx: int, p2 := Vector3.INF) -> void:
	if not p.is_finite(): return
	var k := clampf(float(idx) / 6.0, 0.0, 1.0)
	var beat := lerpf(0.65, 0.85, k)
	pop(fx, s, p, n, fx.now, fx.reduce_flashing, frame, beat)
	var nn := n.normalized() if n.length_squared() > 1e-6 else Vector3.UP
	fx.light(p + nn * s.hull.W * 0.03, fx.now, 0.24, lerpf(1.8, 2.8, k), light_col(), 3, s.hull.L * 0.26)
	if fx.quality != "low" and p2.is_finite():
		var d := p2 - p
		var dist := d.length()
		if dist >= s.hull.W * 0.08 and dist <= s.hull.W * 0.75:
			var spin0 := PI if _r(p, 17 + idx, 0.0, 1.0) > 0.5 else 0.0
			var flip0 := _r(p, 29 + idx, 0.0, 1.0) > 0.5
			arc_card(fx, s, (p + p2) * 0.5 + nn * s.hull.W * 0.02, d, fx.now + 0.015, dist / ARC_REACH,
				1.6 if not fx.reduce_flashing else 0.8, fx.reduce_flashing, frame, 0.75, _seen(fx, d), spin0, idx, flip0)
			# Late pre-split beats build from one bolt to two staggered seam bolts heading into the split.
			if idx >= 4:
				var d2 := d.rotated(nn, 0.36 if idx % 2 == 0 else -0.36)
				arc_card(fx, s, (p + p2) * 0.5 + nn * s.hull.W * 0.04, d2, fx.now + 0.065, dist / ARC_REACH * 0.76,
					1.35 if not fx.reduce_flashing else 0.7, fx.reduce_flashing, frame, 0.68, _seen(fx, d2),
					0.0 if spin0 > 0.0 else PI, idx + 2, not flip0)


## A chain blast's release before the split (fx_death _chain_blast), in place of the shared puff: a spark burst.
static func chain_sparks(fx, s, p: Vector3, n: Vector3, inherited: Vector3) -> void:
	card(fx, s, "sparks", p, n, fx.now, s.hull.L * 0.12, 1.3, false, null, 0.8, inherited, 1.0,
		_r(p, 3, -0.35, 0.35))


## A busbar arc across the gap (fx_death _arc_strike_inner), end to end on the two torn faces, and a fork off it.
static func arc(fx, s, a: Vector3, b: Vector3, decay := 1.0) -> void:
	var d := b - a
	if d.length() < 1e-3: return
	var k := clampf(decay, 0.35, 1.0)
	var v := int(_r(a + b, 13, 0.0, 3.999))
	var flip := _r(a, 14, 0.0, 1.0) > 0.5
	arc_card(fx, null, (a + b) * 0.5, d, fx.now, d.length() / ARC_REACH, 1.65 * k, false, null, lerpf(0.75, 1.0, k),
		_seen(fx, d), PI if _r(a, 9, 0.0, 1.0) > 0.5 else 0.0, v, flip)
	if k >= 0.80:
		fork(fx, s, a, b, v, k)


## A fork off one busbar arc: a short, dim tapered branch anchored tight along the parent path (never jutting into void).
static func fork(fx, s, a: Vector3, b: Vector3, parent_v := 0, decay := 1.0) -> void:
	var d := a.distance_to(b)
	if d < 1e-3 or fx.quality == "low": return
	var dir := (b - a) / d
	var side := dir.cross(Vector3.UP if absf(dir.y) < 0.9 else Vector3.RIGHT).normalized()
	side = side.rotated(dir, _r(a, 1, 0.0, TAU))
	var o_frac := _r(b, 2, 0.22, 0.48)
	var o: Vector3 = a + dir * d * o_frac
	var max_len := d * (0.82 - o_frac)
	if s != null and s.hull != null:
		max_len = minf(max_len, maxf(float(s.hull.W) * 0.26, 0.15))
	var flen := minf(d * _r(a + b, 3, 0.16, 0.26), max_len)
	if flen < 1e-3: return
	var e: Vector3 = o + (dir * 0.92 + side * 0.32).normalized() * flen
	var fd := e - o
	var fv := parent_v + 1 + int(_r(a + b, 15, 0.0, 2.999))
	arc_card(fx, null, (o + e) * 0.5, fd, fx.now + 0.020, fd.length() / ARC_REACH, 0.72 * clampf(decay, 0.4, 1.0), false, null, 0.52,
		_seen(fx, fd), 0.0, fv, _r(b, 16, 0.0, 1.0) > 0.5)


## Late decaying arcs across close torn faces (within TICK_GAP_CAP) or localized on each sheared face, plus face pops.
static func late_ticks(fx, s, a: Node3D, b: Node3D) -> void:
	if fx.quality == "low": return
	if not s.has_meta("death_ticks"): s.set_meta("death_ticks", [])
	s.set_meta("death_tick_bolts", [])
	var ra := weakref(a)
	var rb := weakref(b)
	for ti in TICKS.size():
		var beat_at: float = float(fx.now) + float(TICKS[ti]) + _r(s.hull.c, int(float(TICKS[ti]) * 100.0) + ti, -0.05, 0.05)
		var count: int = int(TICK_COUNTS[ti]) if s.death_big else maxi(1, int(TICK_COUNTS[ti]) - 1)
		for slot in count:
			# Stagger bolts in the beat by 1 to 3.5 frames at 30 fps so multi-bolt early clusters read across phases.
			var stagger := float(slot) * 0.036 + _r(s.hull.c, 90 + ti * 11 + slot, -0.006, 0.006)
			fx.later(beat_at + maxf(0.0, stagger), _tick_bolt.bind(fx, s, ra, rb, ti, slot, count))
	for i in FACE_POPS.size():
		var at: float = FACE_POPS[i] + _r(s.hull.c, 40 + i, -0.06, 0.06)
		fx.later(fx.now + at, _face_pop.bind(fx, s, weakref(a if i % 2 == 0 else b), i))


static func _site(node: Node3D, k: int, hint: Vector3) -> Vector3:
	var sites: PackedVector3Array = node.get_meta("arc_sites", PackedVector3Array())
	if sites.is_empty(): return Vector3.INF
	return node.to_global(sites[int(_r(hint, k, 0.0, 0.999) * sites.size())])


static func _world_sites(node: Node3D) -> PackedVector3Array:
	var raw: PackedVector3Array = node.get_meta("arc_sites", PackedVector3Array())
	var out := PackedVector3Array()
	if raw.is_empty(): return out
	out.resize(raw.size())
	for i in raw.size():
		out[i] = node.to_global(raw[i])
	return out


# Real face-to-face minimum distance and greedy distinct nearest-opposing pairs strictly within max_dist.
static func _closest_opposing_pairs(sa: PackedVector3Array, sb: PackedVector3Array, max_dist: float) -> Dictionary:
	var min_gap := INF
	var candidates: Array = []
	for ia in sa.size():
		var pa: Vector3 = sa[ia]
		for ib in sb.size():
			var pb: Vector3 = sb[ib]
			var dist := pa.distance_to(pb)
			if dist < min_gap: min_gap = dist
			if max_dist > 0.0 and dist >= 1e-3 and dist <= max_dist:
				candidates.append({"ia": ia, "ib": ib, "a": pa, "b": pb, "dist": dist})
	candidates.sort_custom(func(x: Dictionary, y: Dictionary) -> bool:
		var dx := float(x["dist"])
		var dy := float(y["dist"])
		if not is_equal_approx(dx, dy): return dx < dy
		if int(x["ia"]) != int(y["ia"]): return int(x["ia"]) < int(y["ia"])
		return int(x["ib"]) < int(y["ib"]))
	var used_a := {}
	var used_b := {}
	var pairs: Array = []
	for c in candidates:
		var ia := int(c["ia"])
		var ib := int(c["ib"])
		if used_a.has(ia) or used_b.has(ib): continue
		used_a[ia] = true
		used_b[ib] = true
		pairs.append(c)
	return {"min_gap": min_gap, "pairs": pairs}


# Two distinct real conduit sites on one sheared bulkhead face, preferring compact pairs <= max_span.
static func _same_face_pair(sites: PackedVector3Array, max_span: float, min_span: float, hint: Vector3,
		seed_k: int, face_slot: int) -> Array:
	var n := sites.size()
	if n < 2: return []
	var compact: Array = []
	var fallback: Array = []
	for i in n:
		for j in range(i + 1, n):
			var dist := sites[i].distance_to(sites[j])
			if dist < min_span: continue
			var rec := {"a": sites[i], "b": sites[j], "dist": dist}
			fallback.append(rec)
			if dist <= max_span:
				compact.append(rec)
	if not compact.is_empty():
		var base := int(_r(hint, seed_k, 0.0, 0.999) * compact.size())
		var stride := maxi(1, int(floor(float(compact.size()) / 2.0)))
		var pick: Dictionary = compact[posmod(base + face_slot * stride, compact.size())]
		return [pick["a"], pick["b"]]
	if not fallback.is_empty():
		fallback.sort_custom(func(x: Dictionary, y: Dictionary) -> bool: return float(x["dist"]) < float(y["dist"]))
		var pick: Dictionary = fallback[posmod(face_slot, mini(fallback.size(), 2))]
		return [pick["a"], pick["b"]]
	return []


static func _tick_bolt(fx, s, ra: WeakRef, rb: WeakRef, ti: int, slot: int, count: int) -> void:
	var na = ra.get_ref()
	var nb = rb.get_ref()
	if not is_instance_valid(s) or not is_instance_valid(na) or not is_instance_valid(nb) or fx.ships.get(s.id) != s: return
	var idx := clampi(ti, 0, TICKS.size() - 1)
	var W: float = float(s.hull.W)
	var sa := _world_sites(na as Node3D)
	var sb := _world_sites(nb as Node3D)
	if sa.is_empty() and sb.is_empty(): return
	var hint: Vector3 = s.hull.c + Vector3(float(ti) * 1.7, 0.0, 0.0)
	var gap_cap: float = minf(float(TICK_GAP_CAP[idx]), TICK_GAP_MAX_SHARE) * W
	var cross_limit: int = int(TICK_CROSS_SLOTS[idx])
	if count <= 2: cross_limit = mini(cross_limit, 1)
	var opp := _closest_opposing_pairs(sa, sb, gap_cap)
	var min_gap := float(opp["min_gap"])
	var opp_pairs: Array = opp["pairs"]
	var a := Vector3.INF
	var b := Vector3.INF
	var node_a: Node3D = null
	var node_b: Node3D = null
	var is_cross := gap_cap > 0.0 and slot < cross_limit and min_gap <= gap_cap and slot < opp_pairs.size()
	if is_cross:
		var pair: Dictionary = opp_pairs[slot]
		a = pair["a"]
		b = pair["b"]
		node_a = na as Node3D
		node_b = nb as Node3D
	else:
		var primary: Node3D = (na if ((ti + slot) % 2 == 0) else nb) as Node3D
		var secondary: Node3D = (nb if primary == na else na) as Node3D
		var face_max := float(TICK_FACE_SPAN[idx]) * W
		var face_min := maxf(W * 0.06, 1e-3)
		var face_slot := int(slot / 2)
		var primary_sites := sa if primary == na else sb
		var secondary_sites := sb if primary == na else sa
		var chosen := _same_face_pair(primary_sites, face_max, face_min, hint,
			21 + ti * 7 + (0 if primary == na else 101), face_slot)
		var face: Node3D = primary
		if chosen.is_empty():
			chosen = _same_face_pair(secondary_sites, face_max, face_min, hint,
				37 + ti * 7 + (0 if secondary == na else 101), face_slot)
			face = secondary
		if chosen.is_empty(): return
		a = chosen[0]
		b = chosen[1]
		node_a = face
		node_b = face
	if not a.is_finite() or not b.is_finite(): return
	var d := b - a
	var dist := d.length()
	if dist < 1e-3: return
	var slot_power_mult := maxf(1.0 - 0.08 * float(slot), 0.72)
	var slot_life_mult := maxf(1.0 - 0.04 * float(slot), 0.84)
	var soft := bool(fx.reduce_flashing)
	var power := float(TICK_POWER[idx]) * slot_power_mult * (0.6 if soft else 1.0)
	var life_scale := float(TICK_LIFE[idx]) * slot_life_mult
	var spin := PI if ((slot + ti) % 2 == 1) else 0.0
	var flip := ((slot + ti * 2) % 3) == 1
	var pic := arc_card(fx, null, (a + b) * 0.5, d, fx.now, dist / ARC_REACH, power, soft, null, life_scale,
		_seen(fx, d), spin, ti + slot, flip)
	if pic != null:
		pic.set_meta("meridian_tick_idx", ti)
		pic.set_meta("meridian_tick_mode", "cross_gap" if is_cross else "same_face")
		pic.set_meta("meridian_tick_a", a)
		pic.set_meta("meridian_tick_b", b)
	if s.has_meta("death_tick_bolts"):
		(s.get_meta("death_tick_bolts") as Array).append({
			"ti": ti, "slot": slot, "at": fx.now, "mode": "cross_gap" if is_cross else "same_face",
			"a": a, "b": b, "na": weakref(node_a), "nb": weakref(node_b),
			"dist": dist, "extent": dist / ARC_REACH, "power": power, "life_scale": life_scale,
			"gap_min": min_gap,
		})
	if slot == 0:
		if not s.has_meta("death_ticks"): s.set_meta("death_ticks", [])
		(s.get_meta("death_ticks", []) as Array).append(fx.now)


static func _face_pop(fx, s, ref: WeakRef, i: int) -> void:
	var node = ref.get_ref()
	if not is_instance_valid(s) or not is_instance_valid(node) or fx.ships.get(s.id) != s: return
	var p := _site(node, 60 + i, (node as Node3D).global_position + Vector3.ONE * float(i))
	if not p.is_finite(): return
	var frame: Transform3D = (node as Node3D).global_transform * Transform3D(Basis.IDENTITY, -((node as Node3D).get_meta("piece_cen", Vector3.ZERO) as Vector3))
	var tear: Vector3 = (node as Node3D).get_meta("tear_n", Vector3.ZERO)
	var n := ((node as Node3D).global_basis * tear).normalized() if tear.length_squared() > 1e-6 else frame.basis.y.normalized()
	# Monotonic aftermath decay across the 6 post-split face pops (+0.45 s to +2.20 s).
	var u := clampf(float(i) / float(maxi(FACE_POPS.size() - 1, 1)), 0.0, 1.0)
	var beat := lerpf(0.58, 0.26, u)
	pop(fx, s, p, n, fx.now, u >= 0.65, frame, beat)
	var pops_arr: Array = s.get_meta("death_face_pops", []) if s.has_meta("death_face_pops") else []
	pops_arr.append(fx.now)
	s.set_meta("death_face_pops", pops_arr)
