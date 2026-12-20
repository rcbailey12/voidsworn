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
const DEATH_VFX := preload("res://fx/fx_death_vfx.gd")

const KEY := "meridian_death"
const FACTION := "meridian"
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
# Issue 3887 (Ryan's Dec 9 rule 2): the face pops step down in size and power as the capacitors drain; from the fourth on
# they go off calm (no counted flash), so nothing late fires at split brightness.
const FACE_POP_BEAT := [0.55, 0.50, 0.44, 0.38, 0.32, 0.27]
const FACE_POP_CALM_FROM := 3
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
const SPLIT_BLAST_LIFE := 0.66
const POP_BLAST_LIFE := 0.44


static func active(src) -> bool:
	if not (src is Object) or not is_instance_valid(src): return false
	if src.squadron or src.faction != FACTION or src.has_meta("death_melt"): return false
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
## Issue 3562 Stage 2: single canonical RTX 5080 death_meridian_arc_blast flipbook (bold high-voltage blue-white
## capacitor arcs + dark ionized smoke), with zero overlapping legacy hairline flash/arc/smoke cards on top.
static func split(fx, s, p: Vector3, away: Vector3, soft: bool, frame, reach: float, light_at := Vector3.INF,
		blast_shadow := false, anchor: Node3D = null) -> bool:
	var W: float = s.hull.W
	var L: float = s.hull.L
	var c := light_at if light_at.is_finite() else p
	var site := gap_site(s, c, frame, away)
	var bar: Vector3 = site[0]
	var along: Vector3 = site[1]
	var half: float = site[2]
	var up: Vector3 = (frame as Transform3D).basis.y.normalized() if frame is Transform3D else Vector3.UP
	var lift := up * W * LIFT_SHARE
	var blast_extent := maxf(half / FLASH_REACH * 2.0, L * 0.44)
	var core_mod = load("res://fx/layers/core.gd")
	var floor_px: float = float(core_mod.death_pixels(str(s.death_tier)))
	var low_q: bool = String(fx.quality) == "low"
	var fp: Vector3 = DEATH_VFX.meridian_footprint(s, blast_extent, floor_px, 1.0, low_q)
	var hero: bool = str(s.death_tier) == "capital" or bool(s.flagship) or bool(s.death_big)
	var booked: bool = not soft and not low_q and not bool(fx.reduce_flashing) \
		and fx.flash_ok(fx.now, bar + lift, fp.x, fp.y, SPLIT_BLAST_LIFE, hero, fp.z)
	soft = not booked
	var power := 5.0 if not soft else 2.4
	var blast := DEATH_VFX.emit_meridian_blast(fx, s, bar + lift, along, fx.now, blast_extent, floor_px, power, soft, frame,
		1.0, anchor, "meridian_split", SPLIT_BLAST_LIFE)
	if blast != null:
		blast.set_meta("meridian_gap_half_len", half)
		blast.set_meta("meridian_tear_along", along)
		blast.set_meta("meridian_gap_bar", bar)
	# Both torn faces catch one cold flash, then a held blue-white light, from the gap's centre (light, not a picture).
	var lc := light_col()
	if soft:
		fx.light(c, fx.now, 0.22, 2.0, lc, 3, reach)
	else:
		fx.light(c, fx.now, 0.18, 7.0, lc, 0, reach, true, blast_shadow)
	fx.light(c, fx.now + 0.10, HOLD, HOLD_PEAK, lc, 3, reach)
	return booked


## A capacitor pop: Stage 2 scaled death_meridian_arc_blast for chain blasts, wreck pops and cook-offs of a
## Meridian hull. `beat` scales it like the core card's beat. No legacy glow ball or hairline stub overlay.
static func pop(fx, src, p: Vector3, n: Vector3, at: float, soft: bool, frame = null, beat := 1.0,
		anchor: Node3D = null) -> void:
	var L: float = src.hull.L
	var W: float = src.hull.W
	var b := clampf(beat, 0.25, 1.0)
	var nn := n.normalized() if n.length_squared() > 1e-6 else Vector3.UP
	var along := tear_dir(src, nn, frame)
	along = (along - nn * along.dot(nn))
	along = along.normalized() if along.length_squared() > 1e-6 else nn.cross(Vector3.RIGHT).normalized()
	var extent := maxf(minf(L * 0.28 * b, W * 0.85), L * 0.12 * b)
	var core_mod = load("res://fx/layers/core.gd")
	var floor_px: float = float(core_mod.death_pixels(str(src.death_tier))) * b * 0.65
	var low_q: bool = String(fx.quality) == "low"
	var fp: Vector3 = DEATH_VFX.meridian_footprint(src, extent, floor_px, b, low_q)
	var booked: bool = not soft and not low_q and not bool(fx.reduce_flashing) \
		and fx.flash_ok(at, p, fp.x, fp.y, POP_BLAST_LIFE, false, fp.z)
	var effective_soft := not booked
	DEATH_VFX.emit_meridian_blast(fx, src, p, along, at, extent, floor_px, 4.2 if not effective_soft else 2.2,
		effective_soft, frame, b, anchor, "meridian_pop", POP_BLAST_LIFE)


## Authored pre-split tell beat on the hull's exact cut seam: scaled Stage 2 death_meridian_arc_blast pop
## and cold fill light without touching fx.rng or drawing legacy hairline zig-zag stubs.
static func tell_beat(fx, s, p: Vector3, n: Vector3, frame: Transform3D, idx: int, _p2 := Vector3.INF) -> void:
	if not p.is_finite(): return
	var k := clampf(float(idx) / 6.0, 0.0, 1.0)
	var beat := lerpf(0.45, 0.72, k)
	pop(fx, s, p, n, fx.now, fx.reduce_flashing, frame, beat)
	var nn := n.normalized() if n.length_squared() > 1e-6 else Vector3.UP
	fx.light(p + nn * s.hull.W * 0.03, fx.now, 0.24, lerpf(1.8, 2.8, k), light_col(), 3, s.hull.L * 0.26)


## A chain blast's release before the split (fx_death _chain_blast), in place of the shared puff: a spark burst.
static func chain_sparks(fx, s, p: Vector3, n: Vector3, inherited: Vector3) -> void:
	card(fx, s, "sparks", p, n, fx.now, s.hull.L * 0.12, 1.3, false, null, 0.8, inherited, 1.0,
		_r(p, 3, -0.35, 0.35))


## A busbar arc across the gap (fx_death _arc_strike_inner), end to end on the two torn faces, and a fork off it.
static func arc(fx, s, a: Vector3, b: Vector3) -> MeshInstance3D:
	var d := b - a
	if d.length() < 1e-3: return null
	var v := int(_r(a + b, 13, 0.0, 3.999))
	var flip := _r(a, 14, 0.0, 1.0) > 0.5
	var pic := arc_card(fx, null, (a + b) * 0.5, d, fx.now, d.length() / ARC_REACH, 1.65, false, null, 1.0,
		_seen(fx, d), PI if _r(a, 9, 0.0, 1.0) > 0.5 else 0.0, v, flip)
	var branch := fork(fx, s, a, b, v)
	# Issue 3887 (R2): the fork rides its busbar. pin() takes it along, so a pinned busbar moves its fork with the pieces
	# and retires it on the same frame, never leaving it floating where the gap was.
	if is_instance_valid(pic) and is_instance_valid(branch):
		pic.set_meta("meridian_fork", branch)
	return pic


## A fork off one busbar arc: a short, dim tapered branch anchored tight along the parent path (never jutting into void).
## Returns its card (null when none is drawn); its place on the parent path is kept on it for pin().
static func fork(fx, s, a: Vector3, b: Vector3, parent_v := 0) -> MeshInstance3D:
	var d := a.distance_to(b)
	if d < 1e-3 or fx.quality == "low": return null
	var dir := (b - a) / d
	var side := dir.cross(Vector3.UP if absf(dir.y) < 0.9 else Vector3.RIGHT).normalized()
	side = side.rotated(dir, _r(a, 1, 0.0, TAU))
	var o_frac := _r(b, 2, 0.22, 0.48)
	var o: Vector3 = a + dir * d * o_frac
	var max_len := d * (0.82 - o_frac)
	if s != null and s.hull != null:
		max_len = minf(max_len, maxf(float(s.hull.W) * 0.26, 0.15))
	var flen := minf(d * _r(a + b, 3, 0.16, 0.26), max_len)
	if flen < 1e-3: return null
	var e: Vector3 = o + (dir * 0.92 + side * 0.32).normalized() * flen
	var fd := e - o
	var fv := parent_v + 1 + int(_r(a + b, 15, 0.0, 2.999))
	var pic := arc_card(fx, null, (o + e) * 0.5, fd, fx.now + 0.020, fd.length() / ARC_REACH, 0.72, false, null, 0.52,
		_seen(fx, fd), 0.0, fv, _r(b, 16, 0.0, 1.0) > 0.5)
	if is_instance_valid(pic):
		pic.set_meta("fork_frac", o_frac)
		pic.set_meta("fork_dir", dir)
		pic.set_meta("fork_span", fd)
	return pic


# ---------------------------------------------------------------- live sockets (issue 3887)
# A death card that spans two drifting wreck pieces (a Hullbreaker cable, a late arc) is pinned to one real socket on
# each piece and re-seated every frame (fx_death.update calls update_links), so both ends ride their pieces as they
# drift and roll. A card that rides one piece (a late spark spray, an ember vent) follows that piece's socket the same
# way. The pooled picture's pic_gen guards reuse: a link whose picture went back to the pool is dropped, never moved.
# A pinned card whose sockets part wider than `cap` is retired that frame, and its on_break callback (once) lets the
# owner react on that exact frame (the Hullbreaker tether snaps there, sparks from both real sockets).

static func pin(fx, pic: MeshInstance3D, a: Node3D, p: Vector3, b: Node3D, q: Vector3, cap: float, cable := false,
		on_break := Callable()) -> void:
	if not is_instance_valid(pic) or not is_instance_valid(a) or not is_instance_valid(b): return
	var links: Array = fx.dstate.get_or_add("death_links", [])
	var kids: Array = []
	var branch: Variant = pic.get_meta("meridian_fork") if pic.has_meta("meridian_fork") else null
	if branch is MeshInstance3D and is_instance_valid(branch):
		kids.append({"pic": weakref(branch), "gen": int(branch.get_meta("pic_gen", -1)),
			"frac": float(branch.get_meta("fork_frac", 0.35)), "dir": branch.get_meta("fork_dir", Vector3.RIGHT),
			"span": branch.get_meta("fork_span", Vector3.ZERO)})
	links.append({"pic": weakref(pic), "gen": int(pic.get_meta("pic_gen", -1)), "a": weakref(a), "b": weakref(b),
		"p": a.to_local(p), "q": b.to_local(q), "cap": cap, "cable": cable, "on_break": on_break, "kids": kids})


# Retire a pinned card's riders (a busbar's fork) with it. Each is gen-guarded, so a rider already back in the pool stays.
static func _free_kids(fx, link: Dictionary) -> void:
	for kid: Dictionary in link.get("kids", []):
		fx.free_picture(kid["pic"], int(kid["gen"]))


# Re-seat a pinned card's riders on its new path: each keeps its share along the path and its offset, turned as the
# path turns, so a fork stays on its busbar as the pieces drift and roll.
static func _seat_kids(fx, link: Dictionary, p: Vector3, d: Vector3) -> void:
	var dn := d.normalized()
	for kid: Dictionary in link.get("kids", []):
		var pic := (kid["pic"] as WeakRef).get_ref() as MeshInstance3D
		if not is_instance_valid(pic) or int(pic.get_meta("pic_gen", -1)) != int(kid["gen"]) \
				or not bool(pic.get_meta("pic_live", true)):
			continue
		var d0 := (kid["dir"] as Vector3).normalized()
		var turn := Quaternion(d0, dn) if d0.dot(dn) > -0.999 else Quaternion(Vector3.UP, PI)
		var span: Vector3 = turn * (kid["span"] as Vector3)
		var o := p + d * float(kid["frac"])
		pic.global_position = o + span * 0.5
		var mat := pic.material_override as ShaderMaterial
		mat.set_shader_parameter("tear_normal", span.normalized())
		# R3: the fork's seen stretch follows its turned span, as its busbar's does, so its painted root stays on the path
		var shape: Vector2 = mat.get_shader_parameter("pic_shape")
		mat.set_shader_parameter("pic_shape", Vector2(clampf(_seen(fx, span), 0.3, 1.0), shape.y))


# One card riding one piece: its world centre `p` and +Y `axis` are kept in the piece's frame.
static func follow(fx, pic: MeshInstance3D, nd: Node3D, p: Vector3, axis: Vector3) -> void:
	if not is_instance_valid(pic) or not is_instance_valid(nd): return
	var links: Array = fx.dstate.get_or_add("death_links", [])
	links.append({"pic": weakref(pic), "gen": int(pic.get_meta("pic_gen", -1)), "a": weakref(nd), "p": nd.to_local(p),
		"axis": nd.global_basis.inverse() * axis})


static func update_links(fx) -> void:
	var links: Array = fx.dstate.get("death_links", [])
	for i in range(links.size() - 1, -1, -1):
		var link: Dictionary = links[i]
		var pic := (link["pic"] as WeakRef).get_ref() as MeshInstance3D
		if not is_instance_valid(pic) or int(pic.get_meta("pic_gen", -1)) != int(link["gen"]) \
				or not bool(pic.get_meta("pic_live", true)):
			_free_kids(fx, link)
			links.remove_at(i)
			continue
		var a := (link["a"] as WeakRef).get_ref() as Node3D
		var mat := pic.material_override as ShaderMaterial
		if not link.has("b"):
			if not is_instance_valid(a) or not a.is_inside_tree():
				fx.free_picture(link["pic"], int(link["gen"]))
				links.remove_at(i)
				continue
			pic.global_position = a.to_global(link["p"])
			mat.set_shader_parameter("tear_normal", (a.global_basis * (link["axis"] as Vector3)).normalized())
			continue
		var b := (link["b"] as WeakRef).get_ref() as Node3D
		var whole := is_instance_valid(a) and is_instance_valid(b) and a.is_inside_tree() and b.is_inside_tree()
		var p := a.to_global(link["p"]) if whole else Vector3.ZERO
		var d := (b.to_global(link["q"]) - p) if whole else Vector3.ZERO
		# issue 3887: a tether cable seated on a shared lip vertex starts at zero length and grows as the cut opens; only an
		# arc card with no span is dropped
		if not whole or d.length() > float(link["cap"]) or (d.length() < 1e-4 and not link["cable"]):
			fx.free_picture(link["pic"], int(link["gen"]))
			_free_kids(fx, link)
			links.remove_at(i)
			var cb: Callable = link.get("on_break", Callable())
			if cb.is_valid(): cb.call()
			continue
		pic.global_position = p + d * 0.5
		_seat_kids(fx, link, p, d)
		if link["cable"]:
			mat.set_shader_parameter("span", d)
		else:
			mat.set_shader_parameter("extent", d.length() / ARC_REACH)
			mat.set_shader_parameter("tear_normal", d.normalized())
			var shape: Vector2 = mat.get_shader_parameter("pic_shape")
			mat.set_shader_parameter("pic_shape", Vector2(clampf(_seen(fx, d), 0.3, 1.0), shape.y))
	if links.is_empty(): fx.dstate.erase("death_links")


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


# Two distinct real conduit sites on one sheared bulkhead face, preferring compact pairs <= max_span. A sparse face with
# no compact pair falls back to its closest pairs (issue 3139 keeps every slot firing), but never to one longer than
# hard_max (issue 3887: a sparse face omits an overlong bolt instead of stretching one across the whole bulkhead).
static func _same_face_pair(sites: PackedVector3Array, max_span: float, min_span: float, hint: Vector3,
		seed_k: int, face_slot: int, hard_max := INF) -> Array:
	var n := sites.size()
	if n < 2: return []
	var compact: Array = []
	var fallback: Array = []
	for i in n:
		for j in range(i + 1, n):
			var dist := sites[i].distance_to(sites[j])
			if dist < min_span or dist > hard_max: continue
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
	if not is_instance_valid(na) or not is_instance_valid(nb) or fx.ships.get(s.id) != s: return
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
			21 + ti * 7 + (0 if primary == na else 101), face_slot, TICK_GAP_MAX_SHARE * W)
		var face: Node3D = primary
		if chosen.is_empty():
			chosen = _same_face_pair(secondary_sites, face_max, face_min, hint,
				37 + ti * 7 + (0 if secondary == na else 101), face_slot, TICK_GAP_MAX_SHARE * W)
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
		# Issue 3887: both ends ride their real sockets as the pieces drift (update_links); a cross-gap bolt whose faces part
		# past this beat's gap cap is retired that frame. A same-face bolt sits on one rigid piece, so its span never grows.
		pin(fx, pic, node_a, a, node_b, b, gap_cap if is_cross else maxf(float(TICK_FACE_SPAN[idx]) * W, dist) * 1.05)
		# Each later beat's filament is thinner as well as dimmer, without pulling its ends off the two contacts.
		var mat := pic.material_override as ShaderMaterial
		var shape: Vector2 = mat.get_shader_parameter("pic_shape")
		shape.y *= sqrt(float(TICK_POWER[idx]) / float(TICK_POWER[0]))
		mat.set_shader_parameter("pic_shape", shape)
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
	if not is_instance_valid(node) or fx.ships.get(s.id) != s: return
	var p := _site(node, 60 + i, (node as Node3D).global_position + Vector3.ONE * float(i))
	if not p.is_finite(): return
	var frame: Transform3D = (node as Node3D).global_transform * Transform3D(Basis.IDENTITY, -((node as Node3D).get_meta("piece_cen", Vector3.ZERO) as Vector3))
	var tear: Vector3 = (node as Node3D).get_meta("tear_n", Vector3.ZERO)
	var n := ((node as Node3D).global_basis * tear).normalized() if tear.length_squared() > 1e-6 else frame.basis.y.normalized()
	var k := clampi(i, 0, FACE_POP_BEAT.size() - 1)
	pop(fx, s, p, n, fx.now, i >= FACE_POP_CALM_FROM, frame, float(FACE_POP_BEAT[k]), node as Node3D)
	(s.get_meta("death_face_pops", []) as Array).append(fx.now)
	if not s.has_meta("death_face_pop_beats"): s.set_meta("death_face_pop_beats", [])
	(s.get_meta("death_face_pop_beats") as Array).append([fx.now, float(FACE_POP_BEAT[k]), i >= FACE_POP_CALM_FROM])
