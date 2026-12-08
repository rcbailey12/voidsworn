extends RefCounted
# Issue 3139 run 1 (Neon 3116 sec 3.2, Track 1 stage D1): the Meridian Directorate death at the Sunward standard.
# A disciplined electrical break, never a fire and never a round glow ball (deaths_and_hits.md "How each faction dies"):
#   tell (before the split): the exact cut seams light ice blue (pilot.gd SEAM_TELL, white-cyan tip), and each chain
#            blast along the tear is a small capacitor pop: a tight flash lying along the hull, two hairline arcs
#            jumping the seam and a few crisp sparks (pop below), with no core card and no smoke clump.
#   split:   a tight anisotropic cyan-white capacitor flash inside the parting gap, lying along the tear, its half
#            length GAP_SHARE of the hull's beam (split below); the busbar arcs (fx_death _arcs) now fork; a cold
#            blue-white light holds on both torn faces like the Sunward flame's held light.
#   after:   cool slate-blue coolant and ozone mist leaves the gap (the shared vent gas, R546), and a few late
#            capacitor ticks snap inside the drifting halves (late_ticks).
# The old route sent "arc" deaths to core.gd's GUTTER card, a round white glow two or three hulls wide (Neon 3116 Gap A).
# The pieces, insides, debris and finish are the ship's own (issue 3064, R546): this file adds only light and gas.

const SH := preload("res://fx/fx_shaders.gd")
const PLUME := preload("res://fx/fx_damage_plume.gd")
const LOOK := preload("res://fx/faction_look.gd")
const SPARKS := preload("res://fx/layers/sparks.gd")

const KEY := "meridian_death"
const FACTION := "hegemony"
const GAP_SHARE := 0.32      # the split flash's half length, as a share of the hull's beam (Neon 3116 sec 3.2; r3: inside the beam)
const GAP_THICK := 0.05      # its half thickness, as a share of the beam (a tight bar, never a disc)
const GAP_LIFE := 0.34
const GAP_PX := 3.0          # pixel floor of the half thickness, so the bar still reads at camera 170
const GAP_LEN_PX := 18.0     # pixel floor of the half length
const LIFT_SHARE := 0.04     # the split bar sits on the deck over the cut; this share of the beam toward the camera clears it
const POP_SHARE := 0.055     # a chain or wreck pop's half length, as a share of the hull's length (beat 1)
const POP_LIFE := 0.20
const HOLD := 0.60           # the cold light held on the torn faces after the split (Sunward SPLIT_FIRE_HOLD)
const HOLD_PEAK := 3.6       # r3 (Neon look 3139r2 item 6): 1.5 barely lit the ribs
const MIST_AT := 0.20        # coolant mist leaves the gap this long after the split (r3: 0.5 came after the halves had parted)
const MIST_LIFE := 1.60
const MIST_SHARE := 0.50     # the mist's length, as a share of the beam
const MIST_DENSITY := 0.40
const MIST_WIDTH := 0.40     # r4 (Neon look 3139r3): a thin stream like the split vents, not a pillow
const MIST_FADE := 0.55      # its split-stream fade start (s), as fx_death _vent_split_face
const MIST := Color(0.32, 0.42, 0.54)   # cool slate ozone (r4: 0.55-0.82 pillowed); the faction scorch is near black
const TICKS := [0.85, 1.30, 1.75]   # late capacitor ticks after the arcs start (seconds)
const TELL := Color(0.16, 0.52, 1.0)  # the seam tell's body: saturated electric blue, so AgX keeps it blue on pale steel
const TIP := Color(0.62, 0.92, 1.0)   # the seam tell's running tip: cyan (Sunward's is orange)
const TELL_LIFT := 0.06      # the tell's pull toward the camera, at most (world units), over stepped decks
const TELL_LIFT_PX := 2.0    # and in pixels (the Sunward tell uses 0.35)
const BOLT_SEGS := 4         # a bolt is this many short jagged bars, kinked, so it never reads as one straight line (R529)
const BOLT_KINK := 0.14      # each kink's sideways offset, as a share of the bolt's length
const WHITE_SHARE := 0.55    # how far the bar's core runs from the faction spark colour toward white

const GAP := """
shader_type spatial;
render_mode unshaded, cull_disabled, blend_add, depth_draw_never, shadows_disabled, fog_disabled;
""" + SH.COMMON + """
uniform float born = -100.0;
uniform float life = 0.34;
uniform vec3 along = vec3(1.0, 0.0, 0.0);
uniform float half_len = 1.0;
uniform float half_thick = 0.1;
uniform float len_px = 18.0;
uniform float thick_px = 3.0;
uniform float power = 1.0;
uniform float seed = 0.0;
uniform float soft = 0.0;
uniform float lift = 0.0;   // world units drawn toward the camera: the split's bar sits in the hull's core, so it reads in the gap
uniform vec3 hot = vec3(0.72, 0.88, 1.0);
uniform float jag = 1.0;        // the bus line's sideways wander (a bolt's segments wander more)
uniform float fork_gain = 1.0;  // the forks' share (a bolt's segments fork less)
uniform float end_at = 0.62;    // where the ends start to fade (a bolt's segments run to their kinks)
const float HALO = 4.0;   // the card is HALO half thicknesses tall, room for the forks and the faint sheen

void vertex() {
	vec3 c = (MODELVIEW_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	vec2 a = (VIEW_MATRIX * vec4(along, 0.0)).xy;
	float al = length(a);
	vec2 dir = al > 1e-4 ? a / al : vec2(1.0, 0.0);
	float d = max(-c.z, 0.01);
	// Seen end on, the bar shortens but never collapses to a dot.
	float len = max(half_len * max(al, 0.35), px_world(len_px, d, PROJECTION_MATRIX));
	float th = max(half_thick, px_world(thick_px, d, PROJECTION_MATRIX));
	vec2 perp = vec2(-dir.y, dir.x);
	vec3 pv = c + vec3(dir * VERTEX.x * 2.0 * len + perp * VERTEX.y * 2.0 * th * HALO, 0.0);
	pv.z += min(lift, d * 0.5);
	POSITION = PROJECTION_MATRIX * vec4(pv, 1.0);
}

// The bus line's sideways wander at u (half lengths), in half thicknesses. It hops 30 times a second (slow when calm).
float bus(float u, float hop) {
	return (fbm(vec2(u * 4.5 + seed * 17.0, hop * 0.37 + seed * 3.0)) - 0.5) * 1.6;
}

void fragment() {
	float t = scene_t - born;
	if (t < 0.0 || t > life) { discard; }
	float k = t / life;
	float u = UV.x * 2.0 - 1.0;
	float v = (UV.y * 2.0 - 1.0) * HALO;
	float hop = mix(floor(t * 30.0), floor(t * 4.0), fx_calm);
	float j = bus(u, hop) * jag;
	float dv = v - j;
	float core = exp(-dv * dv / 0.10);
	// Three forks leave the bus at seeded points, each a short jagged branch toward one face.
	float fork = 0.0;
	for (int i = 0; i < 3; i++) {
		float fi = float(i);
		float u0 = h21(vec2(fi + 1.0, seed + hop * 0.13)) * 1.3 - 0.65;
		float dirn = h21(vec2(seed + 3.1, fi + hop * 0.07)) > 0.5 ? 1.0 : -1.0;
		float side = h21(vec2(fi * 5.3, seed + 0.7 + hop * 0.11)) > 0.5 ? 1.0 : -1.0;
		float reach = 0.18 + 0.22 * h21(vec2(fi, seed * 2.0 + 9.0));
		float du = (u - u0) * dirn;
		if (du > 0.0 && du < reach) {
			float bv = bus(u0, hop) + side * du * 9.0 + (vnoise(vec2(u * 30.0, fi + hop)) - 0.5) * 0.8;
			float fade = 1.0 - du / reach;
			fork += exp(-(v - bv) * (v - bv) / 0.05) * fade;
		}
	}
	float ends = 1.0 - smoothstep(end_at, 1.0, abs(u));
	float sheen = exp(-v * v / 3.0) * 0.16 * (1.0 - smoothstep(0.30, 1.0, abs(u)));
	float strobe = mix(0.72 + 0.28 * step(0.45, h21(vec2(floor(t * 24.0), seed))), 1.0, fx_calm);
	float rest = 1.0 - k;
	float env = smoothstep(0.0, 0.05, k) * rest * rest * strobe;
	float lit = (core * 2.4 + fork * 1.3 * fork_gain) * ends + sheen;
	vec3 col = mix(hot, vec3(1.0), clamp(core * 0.75, 0.0, 1.0)) * lit * env * power * mix(1.0, 0.45, soft) * fx_gain;
	ALBEDO = col;
	ALPHA = clamp(max(max(col.r, col.g), col.b), 0.0, 1.0);
}
"""


static func active(src) -> bool:
	if not (src is Object) or not is_instance_valid(src): return false
	if src.squadron or src.faction != FACTION or src.has_meta("death_melt"): return false
	return str(LOOK.of(FACTION).get("death", {}).get("style", "")) == "arc"


static func _death_col(key: String, fallback: Color) -> Color:
	var v: Variant = LOOK.of(FACTION).get("death", {}).get(key)
	if v is Color: return v
	if v is Array and v.size() >= 3: return Color(float(v[0]), float(v[1]), float(v[2]))
	return fallback


# A seeded draw from a point and a slot, in [lo, hi). The Meridian beats never draw from the effects' shared random
# sequence, so adding them left it (and every wreck spin and breakup a replay rolls from it) as it was.
static func _r(p: Vector3, k: int, lo: float, hi: float) -> float:
	var h := fposmod(sin(p.dot(Vector3(12.9898, 78.233, 37.719)) + float(k) * 4.1414) * 43758.5453, 1.0)
	return lerpf(lo, hi, h)


static func spark_col() -> Color:
	return _death_col("spark", Color(0.72, 0.88, 1.0))


static func light_col() -> Color:
	return _death_col("light", Color(0.62, 0.8, 1.0))


static func material(fx) -> ShaderMaterial:
	return fx.mat(GAP, 1, "", "Meridian gap flash")


# fx.warmup draws this under the loading cover (core.gd warm_mats lists it).
static func warm_mats(fx) -> Array:
	var m := material(fx)
	m.set_shader_parameter("born", fx.now)
	m.set_shader_parameter("power", 0.01)
	return [m]


## One capacitor bar: a tight cyan-white line lying along `along`, with forks, centred on p. World sizes are halves.
## `look` overrides the shader's bolt knobs (jag, fork_gain, end_at, len_px, thick_px).
static func gap_flash(fx, src, p: Vector3, along: Vector3, at: float, half_len: float, half_thick: float, life: float,
		power: float, soft: bool, frame = null, name := "meridian_gap_flash", lift := 0.0, look := {}) -> MeshInstance3D:
	if not p.is_finite() or life <= 0.0 or half_len <= 0.0: return null
	var mi: MeshInstance3D = fx.picture("meridian_gap", material.bind(fx), name)
	fx.later(at + life + 0.05, fx.free_picture.bind(weakref(mi), int(mi.get_meta("pic_gen"))))
	mi.set_meta("fx_picture_kind", "flash")
	mi.set_meta("meridian_gap", true)
	if frame is Transform3D: mi.set_meta("spawn_frame", frame)
	mi.global_position = p
	mi.extra_cull_margin = half_len * 2.0 + half_thick * 8.0
	var dir := along.normalized() if along.length_squared() > 1e-6 else Vector3.RIGHT
	var m := mi.material_override as ShaderMaterial
	m.set_shader_parameter("born", at)
	m.set_shader_parameter("life", life)
	m.set_shader_parameter("along", dir)
	m.set_shader_parameter("half_len", half_len)
	m.set_shader_parameter("half_thick", half_thick)
	m.set_shader_parameter("len_px", float(look.get("len_px", GAP_LEN_PX)))
	m.set_shader_parameter("thick_px", float(look.get("thick_px", GAP_PX)))
	m.set_shader_parameter("jag", float(look.get("jag", 1.0)))
	m.set_shader_parameter("fork_gain", float(look.get("fork_gain", 1.0)))
	m.set_shader_parameter("end_at", float(look.get("end_at", 0.62)))
	m.set_shader_parameter("power", power)
	m.set_shader_parameter("soft", 1.0 if soft else 0.0)
	m.set_shader_parameter("lift", lift)
	m.set_shader_parameter("seed", fposmod(p.dot(Vector3(0.1731, 0.3713, 0.2271)) * 7.13, 1.0))
	var hot := spark_col()
	m.set_shader_parameter("hot", Vector3(hot.r, hot.g, hot.b))
	if src != null: fx.record_spawn(src, p, false, frame)
	return mi


# The tear's direction in the world: across the beam in the break plane (fx_death _tell's grow vector, hull space),
# carried by `frame` (the hull or piece frame). With none, any direction at right angles to `away`.
static func tear_dir(s, away: Vector3, frame = null) -> Vector3:
	var grow: Array = s.get_meta("death_grow", []) if s != null else []
	var basis: Basis = (frame as Transform3D).basis if frame is Transform3D else (s.xf().basis if s != null else Basis.IDENTITY)
	if grow.size() >= 1 and grow[0] is Vector3 and not (grow[0] as Vector3).is_zero_approx():
		return (basis * (grow[0] as Vector3)).normalized()
	var n := away.normalized() if away.length_squared() > 1e-6 else Vector3.UP
	return n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()


## A bolt from a to b: BOLT_SEGS short jagged bars through seeded kinks, so it reads as lightning at any range and never
## as one straight line or a wide flat slab (Neon look 3139r2 item 2: the weapon ribbon's 64 px floor did both at cam 170).
## Thin pixel floors; no draw from the shared random sequence.
static func bolt(fx, src, a: Vector3, b: Vector3, at: float, life: float, power: float, half_thick: float, soft: bool,
		frame = null, name := "meridian_bolt") -> int:
	var d := a.distance_to(b)
	if d < 1e-3 or not a.is_finite() or not b.is_finite(): return 0
	var dir := (b - a) / d
	var side := dir.cross(Vector3.UP if absf(dir.y) < 0.9 else Vector3.RIGHT).normalized()
	side = side.rotated(dir, _r(a + b, 7, 0.0, TAU))
	var pts := [a]
	for i in range(1, BOLT_SEGS):
		var k := float(i) / float(BOLT_SEGS) + _r(a, 10 + i, -0.06, 0.06)
		var off := d * BOLT_KINK * _r(b, 20 + i, 0.45, 1.0) * (1.0 if i % 2 == 0 else -1.0)
		pts.append(a + dir * d * k + side * off)
	pts.append(b)
	var look := {"jag": 2.0, "fork_gain": 0.35, "end_at": 0.92, "len_px": 2.0, "thick_px": 1.2}
	var n := 0
	for i in pts.size() - 1:
		var p0: Vector3 = pts[i]
		var p1: Vector3 = pts[i + 1]
		var seg := p1 - p0
		# src null: a bolt runs between pieces or off a pinned arc site, like the ribbon it replaces, so it books no
		# spawn against the ship's undeformed plating (fx_smoke's stray guard)
		if gap_flash(fx, null, (p0 + p1) * 0.5, seg, at, seg.length() * 0.5, half_thick, life, power, soft, frame, name,
				0.0, look) != null:
			n += 1
	return n


## The split's bar sits where the cut crosses the deck facing the camera's side (+y in the hull), on the break plane's
## centre line, and never runs past the beam (Neon look 3139r2 item 1: centred on the bite it ran a beam past the hull).
## Returns [world centre, world along, half length]. `c` is a world point on the break plane (the joint), `frame` maps hull
## space to the world.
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


## The split. Replaces the core card and its light for a Meridian hull (fx_death _core_flash_inner). `light_at` is the
## joint on the break plane (fx_death _big_core), p the bite's lip.
static func split(fx, s, p: Vector3, away: Vector3, soft: bool, frame, reach: float, light_at := Vector3.INF) -> void:
	var W: float = s.hull.W
	var L: float = s.hull.L
	var c := light_at if light_at.is_finite() else p
	var site := gap_site(s, c, frame, away)
	var bar: Vector3 = site[0]
	var along: Vector3 = site[1]
	var half: float = site[2]
	var up: Vector3 = (frame as Transform3D).basis.y.normalized() if frame is Transform3D else Vector3.UP
	gap_flash(fx, s, bar, along, fx.now, half, W * GAP_THICK, GAP_LIFE * (1.4 if soft else 1.0),
		2.2 if not soft else 1.0, soft, frame, "meridian_gap_flash", W * LIFT_SHARE)
	var inherited: Vector3 = s.get_meta("death_velocity", Vector3.ZERO) * 0.5
	if fx.quality != "low":
		# A second, shorter bar a beat later across the first, on the same centre, so the bus reads as a branching
		# overload, not one line.
		var cross := up.cross(along).normalized()
		var tilt := (along + cross * 0.55).normalized()
		gap_flash(fx, s, bar, tilt, fx.now + 0.06, half * 0.55, W * GAP_THICK * 0.7,
			GAP_LIFE * 0.7, 1.4 if not soft else 0.7, soft, frame, "meridian_gap_fork", W * LIFT_SHARE)
		# Crisp curved sparks out of the gap (the shared spark layer, its own seeded stream), never smoke cards.
		var r := SPARKS._rng(bar, fx.now, 0x3139)
		var tint: Color = fx.spark_colour(FACTION, fx.SparkRole.DEATH)
		if tint.a > 0.0:
			SPARKS.spray(fx, r, bar, up, up, fx.now, tint, 14 if fx.quality == "max" else 8, W * 1.1, 0.75,
				L * 0.0016, 0.25, 0.55, 2.4, 0.1, inherited, 0.02)
	# Both torn faces catch one cold flash, then a held blue-white light, from the gap's centre.
	var lc := light_col()
	if soft:
		fx.light(c, fx.now, 0.22, 2.0, lc, 3, reach)
	else:
		fx.light(c, fx.now, 0.18, 7.0, lc, 0, reach, true)
	fx.light(c, fx.now + 0.10, HOLD, HOLD_PEAK, lc, 3, reach)
	if fx.quality == "low": return
	# Coolant and ozone mist leaving the gap over the deck: the shared vent gas, pale cool slate so it reads against
	# space (r3: the faction scorch is near black), drifting up and out with the wreck. No flame core in it.
	# Rooted inside the gap (the joint), so it rises out of the opening rather than hanging over the deck.
	for i in 2:
		var lean := (up + along * (0.5 if i == 0 else -0.5)).normalized()
		var vel: Vector3 = inherited + lean * W * 0.10
		var root: Vector3 = c.lerp(bar, 0.35) + along * half * (0.35 if i == 0 else -0.35)
		var plume := PLUME.puff(fx, FACTION, root, lean, fx.now + MIST_AT + 0.08 * i, W * MIST_SHARE, MIST_LIFE, 1.0,
			vel, MIST_DENSITY, MIST_WIDTH, false)
		if plume != null:
			var m := plume.material_override as ShaderMaterial
			m.set_shader_parameter("split_stream", true)
			m.set_shader_parameter("split_fade_start_s", MIST_FADE)
			m.set_shader_parameter("colour_sheath", Vector3(MIST.r, MIST.g, MIST.b))
			m.set_shader_parameter("split_wisp_tint", Vector3(MIST.r, MIST.g, MIST.b))
			plume.set_meta("meridian_mist", true)
			if frame is Transform3D: plume.set_meta("spawn_frame", frame)


## A small capacitor pop: replaces core.gd death_body (its GUTTER card) for every chain blast, wreck pop and cook-off of a
## Meridian hull. `beat` scales it like the core card's beat. Two hairline bolts jump across the seam; no glow ball and
## no smoke card.
static func pop(fx, src, p: Vector3, n: Vector3, at: float, soft: bool, frame = null, beat := 1.0) -> void:
	var L: float = src.hull.L
	var W: float = src.hull.W
	var b := clampf(beat, 0.25, 1.0)
	var nn := n.normalized() if n.length_squared() > 1e-6 else Vector3.UP
	var along := tear_dir(src, nn, frame)
	along = (along - nn * along.dot(nn))
	along = along.normalized() if along.length_squared() > 1e-6 else nn.cross(Vector3.RIGHT).normalized()
	var half := minf(L * POP_SHARE * b, W * GAP_SHARE)
	gap_flash(fx, src, p, along, at, half, half * 0.10, POP_LIFE, 1.5 if not soft else 0.7, soft, frame, "meridian_pop", half * 0.3)
	if fx.quality == "low": return
	var across := nn.cross(along).normalized()
	for i in 2:
		var sgn := 1.0 if i == 0 else -1.0
		var a: Vector3 = p + along * half * _r(p, i, -0.6, 0.6) - across * half * 0.35 * sgn
		var e: Vector3 = a + (across * sgn + along * _r(p, i + 2, -0.5, 0.5) + nn * 0.2).normalized() * half * 0.8
		bolt(fx, src, a, e, at + 0.03 * i, 0.10, 1.6 if not soft else 0.8, maxf(L * 0.0015, 0.02), soft, frame, "meridian_pop_arc")
	var tint: Color = fx.spark_colour(FACTION, fx.SparkRole.DEATH)
	if tint.a > 0.0:
		var r := SPARKS._rng(p, at, 0x3140)
		SPARKS.spray(fx, r, p + nn * L * 0.004, nn, nn, at, tint, 4, half * 2.2, 0.8, L * 0.0012, 0.18, 0.32, 2.0, 0.1,
			src.get_meta("death_velocity", Vector3.ZERO) * 0.5, 0.0)


## A chain blast's crisp release before the split (fx_death _chain_blast): curved sparks off the plating, in place of
## the shared kind 20 puff that read as white cotton on a Meridian hull (Neon look 3139r3). Its own seeded stream.
static func chain_sparks(fx, s, p: Vector3, n: Vector3, inherited: Vector3) -> void:
	var tint: Color = fx.spark_colour(FACTION, fx.SparkRole.DEATH)
	if tint.a <= 0.0: return
	var L: float = s.hull.L
	SPARKS.spray(fx, SPARKS._rng(p, fx.now, 0x3141), p + n * L * 0.01, n, n, fx.now, tint, 6, L * 0.12, 0.7,
		L * 0.0014, 0.2, 0.4, 2.2, 0.1, inherited, 0.02)


## A busbar arc across the gap (fx_death _arc_strike_inner): a bolt in place of the weapon ribbon, plus its fork.
static func arc(fx, s, a: Vector3, b: Vector3) -> void:
	var L: float = s.hull.L
	bolt(fx, s, a, b, fx.now, 0.2, 2.4, maxf(L * 0.0025, 0.03), false, null, "meridian_arc")
	fork(fx, s, a, b)


## A fork off one busbar arc: a shorter bolt leaving the arc part way along.
static func fork(fx, s, a: Vector3, b: Vector3) -> void:
	var d := a.distance_to(b)
	if d < 1e-3 or fx.quality == "low": return
	var dir := (b - a) / d
	var side := dir.cross(Vector3.UP if absf(dir.y) < 0.9 else Vector3.RIGHT).normalized()
	side = side.rotated(dir, _r(a, 1, 0.0, TAU))
	var o: Vector3 = a + dir * d * _r(b, 2, 0.30, 0.65)
	var L: float = s.hull.L
	var e: Vector3 = o + (dir * 0.55 + side).normalized() * d * _r(a + b, 3, 0.25, 0.45)
	bolt(fx, s, o, e, fx.now + 0.02, 0.14, 1.8, maxf(L * 0.0018, 0.02), false, null, "meridian_fork")


## Late capacitor ticks inside the drifting halves: a short thin snap between the two torn faces now and then.
static func late_ticks(fx, s, a: Node3D, b: Node3D) -> void:
	if fx.quality == "low": return
	for at in TICKS:
		fx.later(fx.now + float(at) + _r(s.hull.c, int(float(at) * 100.0), -0.08, 0.08), _tick.bind(fx, s, weakref(a), weakref(b)))


static func _tick(fx, s, ra: WeakRef, rb: WeakRef) -> void:
	var na = ra.get_ref()
	var nb = rb.get_ref()
	if not is_instance_valid(na) or not is_instance_valid(nb) or fx.ships.get(s.id) != s: return
	var sa: PackedVector3Array = (na as Node3D).get_meta("arc_sites", PackedVector3Array())
	var sb: PackedVector3Array = (nb as Node3D).get_meta("arc_sites", PackedVector3Array())
	if sa.is_empty() or sb.is_empty(): return
	var a_hint: Vector3 = (na as Node3D).global_position + Vector3.ONE * fx.now
	var a: Vector3 = (na as Node3D).to_global(sa[int(_r(a_hint, 4, 0.0, 0.999) * sa.size())])
	var b: Vector3 = (nb as Node3D).to_global(sb[int(_r(a_hint, 5, 0.0, 0.999) * sb.size())])
	if a.distance_to(b) < 1e-3: return
	var L: float = s.hull.L
	bolt(fx, s, a, b, fx.now, 0.08, 1.8, maxf(L * 0.0015, 0.02), false, null, "meridian_tick")
	(s.get_meta("death_ticks", []) as Array).append(fx.now)
