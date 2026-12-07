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

const KEY := "meridian_death"
const FACTION := "hegemony"
const GAP_SHARE := 0.45      # the split flash's half length, as a share of the hull's beam (Neon 3116 sec 3.2)
const GAP_THICK := 0.05      # its half thickness, as a share of the beam (a tight bar, never a disc)
const GAP_LIFE := 0.34
const GAP_PX := 3.0          # pixel floor of the half thickness, so the bar still reads at camera 170
const GAP_LEN_PX := 18.0     # pixel floor of the half length
const LIFT_SHARE := 0.55    # the split bar is drawn this share of the beam toward the camera, out of the core to the near lip
const POP_SHARE := 0.055     # a chain or wreck pop's half length, as a share of the hull's length (beat 1)
const POP_LIFE := 0.20
const HOLD := 0.60           # the cold light held on the torn faces after the split (Sunward SPLIT_FIRE_HOLD)
const MIST_AT := 0.50        # coolant mist leaves the gap this long after the split
const MIST_LIFE := 1.50
const MIST_SHARE := 0.55     # the mist's length, as a share of the beam
const MIST_DENSITY := 0.45
const TICKS := [0.85, 1.30, 1.75]   # late capacitor ticks after the arcs start (seconds)
const TIP := Color(0.86, 0.95, 1.0)  # the seam tell's running tip: white cyan (Sunward's is orange)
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
	float j = bus(u, hop);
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
	float ends = 1.0 - smoothstep(0.62, 1.0, abs(u));
	float sheen = exp(-v * v / 3.0) * 0.16 * (1.0 - smoothstep(0.30, 1.0, abs(u)));
	float strobe = mix(0.72 + 0.28 * step(0.45, h21(vec2(floor(t * 24.0), seed))), 1.0, fx_calm);
	float rest = 1.0 - k;
	float env = smoothstep(0.0, 0.05, k) * rest * rest * strobe;
	float lit = (core * 2.4 + fork * 1.3) * ends + sheen;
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
static func gap_flash(fx, src, p: Vector3, along: Vector3, at: float, half_len: float, half_thick: float, life: float,
		power: float, soft: bool, frame = null, name := "meridian_gap_flash", lift := 0.0) -> MeshInstance3D:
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
	m.set_shader_parameter("len_px", GAP_LEN_PX)
	m.set_shader_parameter("thick_px", GAP_PX)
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


## The split. Replaces the core card and its light for a Meridian hull (fx_death _core_flash_inner).
static func split(fx, s, p: Vector3, away: Vector3, soft: bool, frame, reach: float, light_at := Vector3.INF) -> void:
	var W: float = s.hull.W
	var L: float = s.hull.L
	var along := tear_dir(s, away, frame)
	gap_flash(fx, s, p, along, fx.now, W * GAP_SHARE, W * GAP_THICK, GAP_LIFE * (1.4 if soft else 1.0),
		2.2 if not soft else 1.0, soft, frame, "meridian_gap_flash", W * LIFT_SHARE)
	# A second, shorter bar a beat later across the first, so the bus reads as a branching overload, not one line.
	if fx.quality != "low":
		var cross := away.normalized().cross(along).normalized() if away.length_squared() > 1e-6 else along
		var tilt := (along + cross * 0.55).normalized()
		gap_flash(fx, s, p + along * W * 0.08, tilt, fx.now + 0.06, W * GAP_SHARE * 0.55, W * GAP_THICK * 0.7,
			GAP_LIFE * 0.7, 1.4 if not soft else 0.7, soft, frame, "meridian_gap_fork", W * LIFT_SHARE)
		# Crisp sparks out of the gap, both ways along the tear: the faction's own spark, short lived, no streaks of fire.
		var col := spark_col()
		for sgn in [1.0, -1.0]:
			var vel: Vector3 = (along * sgn + away.normalized() * 0.6).normalized() * L * 0.22
			fx.spr(p, fx.now, 0.32, col, 2.6, L * 0.006, L * 0.03, 20, vel, 1.6)
	# Both torn faces catch one cold flash, then a held blue-white light (Sunward's held flame light, never a second flash).
	var lp := light_at if light_at.is_finite() else p
	var lc := light_col()
	if soft:
		fx.light(lp, fx.now, 0.22, 2.0, lc, 3, reach)
	else:
		fx.light(lp, fx.now, 0.18, 7.0, lc, 0, reach, true)
	fx.light(lp, fx.now + 0.10, HOLD, 1.5, lc, 3, reach)
	if fx.quality == "low": return
	# Coolant and ozone mist: the shared vent gas in the Directorate's slate tint (R546), leaving the gap toward the
	# hull's top, short and wide. No flame core in it.
	var up: Vector3 = (frame as Transform3D).basis.y.normalized() if frame is Transform3D else Vector3.UP
	var amount := minf(LOOK.smoke(FACTION) * 3.0, 1.0)
	for i in 2:
		var lean := (up + along * (0.35 if i == 0 else -0.35)).normalized()
		var plume := PLUME.puff(fx, FACTION, p, lean, fx.now + MIST_AT + 0.08 * i, W * MIST_SHARE, MIST_LIFE, amount,
			Vector3.ZERO, MIST_DENSITY, 1.0, false)
		if plume != null:
			plume.set_meta("meridian_mist", true)
			if frame is Transform3D: plume.set_meta("spawn_frame", frame)


## A small capacitor pop: replaces core.gd death_body (its GUTTER card) for every chain blast, wreck pop and cook-off of a
## Meridian hull. `beat` scales it like the core card's beat. Two hairline arcs jump across the seam; no glow ball.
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
	var col := spark_col()
	var across := nn.cross(along).normalized()
	for i in 2:
		var sgn := 1.0 if i == 0 else -1.0
		var a: Vector3 = p + along * half * _r(p, i, -0.6, 0.6) - across * half * 0.35 * sgn
		var dir: Vector3 = (across * sgn + along * _r(p, i + 2, -0.5, 0.5) + nn * 0.2).normalized()
		fx.rib(a, dir, half * 0.8, at + 0.03 * i, 0.10, col, 3.0, maxf(L * 0.003, 0.04), maxf(L * 0.002, 0.03), 6)
	fx.spr(p + nn * L * 0.005, at, 0.26, col, 2.2, L * 0.004, L * 0.018, 20, nn * L * 0.12, 1.8)


## A fork off one busbar arc (fx_death _arc_strike_inner): a shorter bolt leaving the arc part way along.
static func fork(fx, s, a: Vector3, b: Vector3, col: Color) -> void:
	var d := a.distance_to(b)
	if d < 1e-3 or fx.quality == "low": return
	var dir := (b - a) / d
	var side := dir.cross(Vector3.UP if absf(dir.y) < 0.9 else Vector3.RIGHT).normalized()
	side = side.rotated(dir, _r(a, 1, 0.0, TAU))
	var o: Vector3 = a + dir * d * _r(b, 2, 0.30, 0.65)
	var L: float = s.hull.L
	fx.rib(o, (dir * 0.55 + side).normalized(), d * _r(a + b, 3, 0.25, 0.45), fx.now + 0.02, 0.14, col, 2.6,
		maxf(L * 0.005, 0.05), maxf(L * 0.003, 0.04), 6)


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
	var d := a.distance_to(b)
	if d < 1e-3: return
	var L: float = s.hull.L
	var col := spark_col()
	fx.rib(a, (b - a) / d, d, fx.now, 0.08, col, 2.2, maxf(L * 0.004, 0.04), maxf(L * 0.003, 0.03), 6)
	fx.spr(a, fx.now, 0.10, col, 1.6, L * 0.004, L * 0.012, 0, Vector3.ZERO, 0.0, 0.0, 0.0, 4.0)
	(s.get_meta("death_ticks", []) as Array).append(fx.now)
