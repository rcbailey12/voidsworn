extends RefCounted

const PILOT := preload("res://fx/layers/pilot.gd")
# Issue 2419, layer-split effects experiment: the SPARKS layer (thrown hot points, embers, glints).
#
# Loaded only when VS_LAYER_SPLIT includes "sparks" (fx/fx_layers.gd). Every call site in fx_weapons.gd and fx_death.gd is a
# gated block, so with the switch off nothing here is parsed, drawn or drawn from the effects random stream.
#
# What it changes: today's thrown sparks are one straight quad each, a drag line capped at 20 to 42 px. Here every thrown
# point is a 12-segment strip whose vertices sample the particle's own path back in time, so the trail is the real history
# of a head that slows by drag and curls (its velocity turns about a fixed axis at a steady rate, a closed form on the GPU).
# Fast points curl gently, slow ones tighter, so a burst reads as a spray of bending, slowing, tapering threads rather
# than straight needles. The head starts white and cools into the faction tint along the trail and over its life.
# Three kinds share the strip:
#   STREAK: the thrown spark (fine bright head, long tapering curved tail).
#   EMBER : slow, long-lived cooling points with a short tail and a gentle shimmer (reduce flashing: none).
#   GLINT : Glasswright glass. Compact, cool, a small four-point twinkle with a rainbow fringe; never orange.
# All share one new pool (fx.pools["lsp"], one mesh, one draw call), made the first time the layer throws a point.
# No lights, no flash bookings: sparks stay out of the flash budget, as today.

const FLOOK := preload("res://fx/faction_look.gd")
const POOLS := preload("res://fx/fx_pool.gd")
const SH := preload("res://fx/fx_shaders.gd")

const SEGS := 12
const STREAK := 0
const EMBER := 1
const GLINT := 2

const SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + SH.COMMON + """
varying vec3 vCol;
varying vec3 vTint;
varying float vX;
varying float vY;
varying float vHeadX;
varying float vHeadW;
varying float vKind;
varying float vHeat;
varying float vSeed;
varying float vCore;

// Closed-form flight: v(t) = exp(-d t) (vpar + vperp cos(w t) + b sin(w t)), b = axis x vperp.
vec3 lsp_path(vec3 vpar, vec3 vperp, vec3 b, float d, float w, float t) {
	float e = exp(-d * t);
	float X = e * cos(w * t) - 1.0;
	float Y = e * sin(w * t);
	float q = max(d * d + w * w, 1e-5);
	float C = (-d * X + w * Y) / q;
	float S = (-w * X - d * Y) / q;
	return vpar * ((1.0 - e) / d) + vperp * C + b * S;
}
vec3 lsp_vel(vec3 vpar, vec3 vperp, vec3 b, float d, float w, float t) {
	return exp(-d * t) * (vpar + vperp * cos(w * t) + b * sin(w * t));
}

void vertex() {
	vec4 a0 = CUSTOM0; vec4 a1 = CUSTOM1; vec4 a2 = CUSTOM2; vec4 a3 = CUSTOM3; vec4 a4 = vec4(UV, UV2);
	float age = scene_t - a0.w;
	float life = a1.w;
	vCol = vec3(0.0); vTint = vec3(0.0); vX = 0.0; vY = 0.0; vHeadX = 1.0; vHeadW = 0.1; vKind = 0.0; vHeat = 0.0; vSeed = 0.0; vCore = 0.3;
	if (age < 0.0 || age >= life || life <= 0.0) {
		""" + SH.HIDE + """
	} else {
		float kind = floor(a4.w + 0.001);
		float seed = fract(a4.w);
		vec3 v = a1.xyz;
		float d = max(a3.z, 0.05);
		float w = a3.w;
		vec3 ax = snorm(a4.xyz);
		vec3 vpar = ax * dot(ax, v);
		vec3 vperp = v - vpar;
		vec3 b = cross(ax, vperp);
		float u = age / life;
		// the tail shortens as the point cools, so a dying spark draws in to a bead
		float sh = a3.x * mix(1.0, 0.35, u);
		float x = VERTEX.x;
		float tau = max(age - sh * (1.0 - x), 0.0);
		mat4 MV = VIEW_MATRIX * MODEL_MATRIX;
		vec3 pv = (MV * vec4(a0.xyz + lsp_path(vpar, vperp, b, d, w, tau), 1.0)).xyz;
		vec3 hv = (MV * vec4(a0.xyz + lsp_path(vpar, vperp, b, d, w, age), 1.0)).xyz;
		vec3 tv = (MV * vec4(a0.xyz + lsp_path(vpar, vperp, b, d, w, max(age - sh, 0.0)), 1.0)).xyz;
		vec2 dir2 = (MV * vec4(lsp_vel(vpar, vperp, b, d, w, tau), 0.0)).xy;
		vec2 hdir = (MV * vec4(lsp_vel(vpar, vperp, b, d, w, age), 0.0)).xy;
		vec2 axis = length(dir2) > 1e-6 ? normalize(dir2) : (length(hdir) > 1e-6 ? normalize(hdir) : vec2(1.0, 0.0));
		vec2 haxis = length(hdir) > 1e-6 ? normalize(hdir) : axis;
		float dv = max(-hv.z, 0.01);
		float pixel = frame_world(1.0, dv, PROJECTION_MATRIX, VIEWPORT_SIZE.y);
		float frame_ratio = VIEWPORT_SIZE.y / 1080.0;
		// core width: the world width, never under a pixel and a half of the real frame
		float floor_px = kind > 1.5 ? 3.0 : (kind > 0.5 ? 1.8 : 1.4);
		float core = max(a3.y, max(floor_px * pixel, px_world(floor_px * 1.4, dv, PROJECTION_MATRIX)));
		core = min(core, 7.0 * pixel * max(frame_ratio * 2.0, 1.0));
		float len = length(hv.xy - tv.xy);
		// a slow point keeps a short bead instead of collapsing
		float min_len = core * (kind > 1.5 ? 1.0 : 2.5);
		float deficit = max(min_len - len, 0.0);
		pv.xy -= haxis * (1.0 - x) * deficit;
		len = max(len, min_len);
		// the strip runs one core width past the head, so the hot bead is round, not cut
		float cap = core * (kind > 1.5 ? 3.0 : 1.2);
		pv.xy += haxis * x * cap;
		float total = len + cap;
		vHeadX = len / total;
		vHeadW = core / total;
		// glints are mostly their twinkle: a wide square around the head; streaks a thin tapered quad
		float half_w = core * (kind > 1.5 ? 3.0 : 2.2);
		pv.xy += vec2(-axis.y, axis.x) * VERTEX.y * 2.0 * half_w;
		vX = x;
		vY = VERTEX.y * 2.0 * half_w / core;   // across, in core widths
		vCore = core;
		vKind = kind;
		vSeed = seed;
		// heat: the head cools from white to the tint over the first part of its life
		float cool = kind > 0.5 ? 0.55 : 0.32;
		vHeat = 1.0 - smoothstep(0.0, cool, u);
		float fade = kind > 0.5 ? spow(1.0 - u, 1.2) * smoothstep(0.0, 0.04, u + 0.02) : spow(1.0 - u, 1.6);
		vTint = a2.rgb;
		vCol = vec3(a2.a * fade);
		POSITION = PROJECTION_MATRIX * vec4(pv, 1.0);
	}
}

void fragment() {
	float x = vX;
	float ay = abs(vY);
	float kind = vKind;
	// the trail: tapers from a hair at the tail to the full core at the head
	float along = clamp(x / max(vHeadX, 1e-3), 0.0, 1.0);
	float taper = mix(0.12, 1.0, spow(along, 0.8));
	float r = taper * 0.5;
	float aa = max(fwidth(vY) * 0.7, 0.05);
	float thread = 1.0 - smoothstep(r - aa, r + aa, ay);
	thread *= spow(along, 1.25) * step(x, vHeadX + 1e-3);
	// soft sheath for bloom, inside two core widths
	float sheath = exp(-ay * ay * 1.6) * spow(along, 2.0) * step(x, vHeadX + 1e-3) * 0.22;
	// the hot bead at the head
	float hx = (x - vHeadX) / max(vHeadW, 1e-4);
	float bead = exp(-(hx * hx + ay * ay) * 2.4);
	float heat = vHeat;
	// colour: white at the head while hot, the tail and the cooled point in the faction tint
	float hot_along = heat * smoothstep(0.35, 1.0, along);
	vec3 tint = vTint;
	float tpeak = max(tint.r, max(tint.g, tint.b));
	// r2: the trail keeps the faction tint (r1 blew out to white needles); only the young head runs white-hot
	// r3: a warm tint keeps its colour in the hot head (Sunward read as white needles); cool tints still run near white
	float warm = clamp((tint.r - tint.b - 0.15) / 0.35, 0.0, 1.0);
	vec3 hotc = mix(tint, vec3(tpeak), mix(0.55, 0.20, warm)) + vec3(0.12 * (1.0 - warm)) + vec3(0.04, 0.02, 0.0) * warm;
	vec3 trail = tint * mix(0.55, 1.0, along) * (1.0 + 0.35 * hot_along);
	vec3 beadc = mix(tint * 1.1, hotc, heat * 0.8);
	float shimmer = 1.0;
	float star = 0.0;
	if (kind > 1.5) {
		// glass glint: a four-point twinkle, cool white with a spectral fringe; calm mode holds it steady
		float tw = 0.5 + 0.5 * sin(scene_t * mix(9.0, 17.0, vSeed) + vSeed * 61.0);
		tw = mix(0.25 + 0.75 * spow(tw, 6.0), 0.55, fx_calm);
		float sx = hx;
		float sy = ay;
		star = (exp(-abs(sx) * 1.2 - sy * sy * 7.0) + exp(-sy * 1.2 - sx * sx * 7.0)) * tw * 1.3;
		bead *= 0.6 + 0.8 * tw;
		vec3 fringe = 0.55 + 0.45 * cos(6.2831 * (vec3(0.0, 0.33, 0.67) + vSeed + ay * 0.22));
		vec3 own = 0.6 + 0.4 * cos(6.2831 * (vec3(0.0, 0.33, 0.67) + vSeed * 3.7));
		trail = mix(tint, fringe * tpeak, 0.45);
		// r2: each glint carries a faint hue of its own, so the dust reads as prism light, not background stars
		beadc = mix(vec3(tpeak) + vec3(0.15), tint * own * 1.2, 0.35);
		thread *= 0.55;
		sheath *= 0.5;
		vec3 c = trail * (thread + sheath) + beadc * bead * 1.4 + mix(beadc, fringe * tpeak, smoothstep(0.6, 3.0, ay + abs(sx))) * star * 0.9;
		ALBEDO = clamp(c * vCol * fx_gain, 0.0, 512.0);
	} else {
		if (kind > 0.5) {
			// ember: a slow, low shimmer as it cools (none with reduce flashing)
			shimmer = mix(0.72 + 0.28 * sin(scene_t * mix(7.0, 13.0, vSeed) + vSeed * 40.0), 1.0, fx_calm);
			bead *= 1.25;
		}
		vec3 c = trail * (thread + sheath) + beadc * bead * (0.9 + 0.8 * heat);
		ALBEDO = clamp(c * vCol * shimmer * fx_gain, 0.0, 512.0);
	}
}
"""


# The layer's pool, made on first use (one mesh, one material, one draw call).
static func pool(fx):
	if not fx.pools.has("lsp"):
		var cap := 4096 if fx.quality == "max" else 2048
		fx.pools["lsp"] = POOLS.Pool.new(cap, fx.mat(SHADER, 1), fx, "fx_layer_sparks", POOLS.ribbon_shape(SEGS))
	return fx.pools["lsp"]


# issue 2419 r4: fx.warmup draws one faint point so the pool's pipeline is built under the loading cover.
static func warm(fx, at: Vector3, T: float) -> void:
	emit(fx, at, T, 0.5, Color(1.0, 0.6, 0.3), 0.02, Vector3.RIGHT, 0.05, 0.05, 0.5, 0.0, Vector3.UP, STREAK, 0.5)


# One point. v and p are world space; width is world units (fx.unit already applied by the caller's numbers).
static func emit(fx, p: Vector3, t: float, life: float, tint: Color, intensity: float, v: Vector3, shutter: float,
		width: float, drag: float, curl: float, axis: Vector3, kind: int, seed: float) -> void:
	if fx.closed or not p.is_finite() or not v.is_finite() or life <= 0.0 or intensity <= 0.0 or tint.a <= 0.0:
		return
	var ax := axis.normalized() if axis.length() > 1e-5 else Vector3.UP
	if kind != GLINT:
		# follow-up r3: warm (ember) tints burn dimmer, so bloom does not blow the Sunward gold out to white
		intensity *= lerpf(1.0, 0.68, _warmth(tint))
	pool(fx).emit(POOLS.pack(Vector4(p.x, p.y, p.z, t), Vector4(v.x, v.y, v.z, life),
		Vector4(tint.r, tint.g, tint.b, intensity), Vector4(shutter, width, maxf(drag, 0.05), curl),
		Vector4(ax.x, ax.y, ax.z, float(kind) + clampf(seed, 0.0, 0.999))))


# 0 for a neutral or cool tint, 1 for a clearly warm one (red well over blue).
static func _warmth(tint: Color) -> float:
	return clampf((tint.r - tint.b - 0.15) / 0.35, 0.0, 1.0)


static func is_glass(faction: String) -> bool:
	return int(FLOOK.of(faction).get("wound_kind", 0)) == 2


static func _rng(p: Vector3, t: float, salt: int) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = hash(Vector4(p.x, p.y, p.z, t)) ^ salt
	return r


static func _rdir(r: RandomNumberGenerator) -> Vector3:
	var z := r.randf() * 2.0 - 1.0
	var an := r.randf() * TAU
	var q := sqrt(maxf(1.0 - z * z, 0.0))
	return Vector3(q * cos(an), q * sin(an), z)


static func _cone(r: RandomNumberGenerator, axis: Vector3, spread: float) -> Vector3:
	return (axis.normalized() + _rdir(r) * spread).normalized()


static func _outward(n: Vector3, d: Vector3, min_up: float) -> Vector3:
	var up := d.dot(n)
	if up < min_up:
		d = (d + n * (min_up - up + 0.05)).normalized()
	return d


# A curl axis: perpendicular to the flight, random roll. The rate is signed.
static func _curl_axis(r: RandomNumberGenerator, v: Vector3) -> Vector3:
	var a := v.cross(_rdir(r))
	return a.normalized() if a.length() > 1e-5 else Vector3.UP


# The fx.rng draws a replaced loop would have made, so every later beat (debris, smoke, other layers) is unchanged.
static func burn(fx, n: int) -> void:
	for i in n:
		fx.rng.randf()


# ---------------------------------------------------------------- the shared burst

# A spray of `n` thrown points from p, leaving in a cone about `axis` (kept on the plate's outward side n).
# speed: the fastest point's speed (world units/s). Fast points are few, fine and long; slow ones many, short, curlier.
# Returns [velocity, life] per point for the hit log.
static func spray(fx, r: RandomNumberGenerator, p: Vector3, n: Vector3, axis: Vector3, T: float, tint: Color, n_pts: int,
		speed: float, spread: float, width: float, life_lo: float, life_hi: float, power: float, min_up := 0.15,
		inherited := Vector3.ZERO, delay := 0.04) -> Array:
	var out := []
	var glass := false
	for j in n_pts:
		var d := _outward(n, _cone(r, axis, spread), min_up) if n.length() > 0.01 else _cone(r, axis, spread)
		# skewed speeds: most points slow, a few fast
		var f := r.randf()
		var sp := speed * lerpf(0.18, 0.85, pow(f, 1.8))
		var v := d * sp
		var fast := f > 0.72
		var life := lerpf(life_lo, life_hi, clampf(0.35 * r.randf() + 0.65 * f, 0.0, 1.0))
		# drag: they visibly slow; slower points carry more drag (lighter flecks)
		var drag := lerpf(3.2, 2.2, f) * r.randf_range(0.85, 1.15)
		# curl (r2, was 1.1 to 3.4: unseen): the trail bends about w * shutter, near a radian; random roll and sense
		var curl := lerpf(6.5, 3.4, f) * (1.0 if r.randf() < 0.5 else -1.0) * r.randf_range(0.75, 1.2)
		var shutter := lerpf(0.17, 0.28, f) * r.randf_range(0.85, 1.15)
		var w := width * lerpf(0.75, 1.15, f)
		var i := power * lerpf(0.65, 1.15, f) * (1.2 if fast else 1.0)
		emit(fx, p, T + r.randf() * delay, life, tint, i, inherited + v, shutter, w, drag, curl,
			_curl_axis(r, v), STREAK, r.randf())
		out.append([v, life])
	return out


# Slow cooling points that hang near the plate.
static func ember_drift(fx, r: RandomNumberGenerator, p: Vector3, n: Vector3, T: float, tint: Color, n_pts: int,
		speed: float, width: float, life_lo: float, life_hi: float, power: float, inherited := Vector3.ZERO, delay := 0.12) -> Array:
	var out := []
	for j in n_pts:
		var d := _outward(n, _cone(r, n, 0.9), 0.2) if n.length() > 0.01 else _rdir(r)
		var v := d * speed * r.randf_range(0.25, 1.0)
		var life := r.randf_range(life_lo, life_hi)
		var curl := r.randf_range(0.8, 2.2) * (1.0 if r.randf() < 0.5 else -1.0)
		emit(fx, p, T + r.randf() * delay, life, tint, power * r.randf_range(0.7, 1.2), inherited + v,
			r.randf_range(0.10, 0.18), width * r.randf_range(0.8, 1.2), r.randf_range(0.9, 1.6), curl,
			_curl_axis(r, v), EMBER, r.randf())
		out.append([v, life])
	return out


# Glasswright: compact cool glints that twinkle, with a short trail.
static func glints(fx, r: RandomNumberGenerator, p: Vector3, n: Vector3, axis: Vector3, T: float, tint: Color, n_pts: int,
		speed: float, spread: float, width: float, life_lo: float, life_hi: float, power: float, min_up := 0.15,
		inherited := Vector3.ZERO, delay := 0.05) -> Array:
	var out := []
	for j in n_pts:
		var d := _outward(n, _cone(r, axis, spread), min_up) if n.length() > 0.01 else _cone(r, axis, spread)
		var f := r.randf()
		var v := d * speed * lerpf(0.2, 1.0, pow(f, 1.4))
		var life := r.randf_range(life_lo, life_hi)
		emit(fx, p, T + r.randf() * delay, life, tint, power * r.randf_range(0.7, 1.2), inherited + v,
			r.randf_range(0.035, 0.07), width * r.randf_range(0.8, 1.3), r.randf_range(1.6, 2.6),
			r.randf_range(0.6, 1.6) * (1.0 if r.randf() < 0.5 else -1.0), _curl_axis(r, v), GLINT, r.randf())
		out.append([v, life])
	return out


# ---------------------------------------------------------------- the call sites

# fx_weapons._throw_sparks: a hit's spray off the plate. Same count and life limits as today; returns [v, life] per point.
static func hit_sparks(fx, p: Vector3, n: Vector3, axis: Vector3, T: float, k: float, faction: String, count: int,
		speed: float, spread: float, fam: String, n_pts: int, scale: float, life_lo: float, life_hi: float) -> Array:
	var shield := fam == "shield"
	var role: int = fx.SparkRole.SHIELD if shield else fx.SparkRole.HULL
	var tint: Color = fx.spark_colour(faction, role)
	if tint.a <= 0.0:
		return []
	var r := _rng(p, T, 0x51a7)
	var sp: float = speed * k * fx.unit * 0.6
	var w: float = 0.026 * k * fx.unit
	var cone := spread if shield else maxf(spread, 0.95)
	if is_glass(faction):
		return glints(fx, r, p, n, axis, T, tint, n_pts, sp * 1.1, cone, w * 1.1, life_lo, minf(life_hi, life_lo + 0.5),
			2.4, 0.15)
	# the hit throws fewer but better points: a fine curved spray plus a handful of slow embers
	var out := spray(fx, r, p, n, axis, T, tint, n_pts, sp, cone, w, life_lo, life_hi, 1.9 * clampf(scale, 0.8, 1.3), 0.15)
	if not shield and fx.quality != "low":
		var few := maxi(2, n_pts / 6)
		ember_drift(fx, r, p, n, T + 0.03, tint, few, sp * 0.16, w * 1.25, 1.1, 2.0, 2.0)
	return out


# fx_weapons._embers (from _impact_embers): slow cooling points by the plate. Returns [v, life] per point.
static func hit_embers(fx, p: Vector3, n: Vector3, T: float, k: float, n_pts: int, col: Color, faction: String,
		life_lo: float, life_hi: float) -> Array:
	var r := _rng(p, T, 0xe3b2)
	var tint := col
	var glow: Color = fx.spark_colour(faction, fx.SparkRole.HULL)
	if glow.a > 0.0:
		# the ember cools into the faction tint; the caller's dark metal red only sets how dim it ends
		tint = glow
	return ember_drift(fx, r, p, n, T, tint, n_pts, 3.2 * k * fx.unit, 0.05 * k * fx.unit, life_lo, life_hi, 1.5)


# fx_death.tear_particles: the thermal tear's sparks off its normal.
static func tear(fx, p: Vector3, n: Vector3, L: float, inherited: Vector3, faction: String) -> void:
	var tint: Color = fx.spark_colour(faction, fx.SparkRole.DEATH)
	if tint.a <= 0.0:
		return
	var r := _rng(p, fx.now, 0x7ea1)
	var count := 26 if fx.quality == "max" else 13
	if is_glass(faction):
		glints(fx, r, p, n, n, fx.now, tint, count, L * 0.5, 0.45, L * 0.0028, 0.5, 1.0, 3.0, 0.1, inherited)
		return
	spray(fx, r, p, n, n, fx.now, tint, count, L * 0.40, 0.55, L * 0.0021, 0.5, 1.1, 2.4, 0.1, inherited)
	ember_drift(fx, r, p, n, fx.now + 0.05, tint, count / 5, L * 0.08, L * 0.003, 1.2, 2.2, 2.0, inherited)


# fx_death._big_core: the core's shrapnel sparks. A torn burst: a cone away from a big or ram kill, otherwise a ring in the
# plane of the break. Returns nothing; the caller burns today's draws.
static func core_sparks(fx, s, p: Vector3, capital: bool, cause: String, away: Vector3, axis_w: Vector3) -> void:
	var key := PILOT.death_key(s)
	if not key.is_empty() and PILOT.draw(fx, key, "sparks", p, away, fx.now, s.hull.L * 0.85, 1.2, 1.5,
			0.0, false, s, null, s.get_meta("death_velocity", Vector3.ZERO) * 0.5) != null:
		return
	var tint: Color = fx.spark_colour(s.faction, fx.SparkRole.DEATH)
	if tint.a <= 0.0:
		return
	var L: float = s.hull.L
	var r := _rng(p, fx.now, 0xc0e5)
	var inherited: Vector3 = s.get_meta("death_velocity", Vector3.ZERO) * 0.5
	var glass := is_glass(s.faction)
	var many := (40 if capital else 32) if fx.quality == "max" else (20 if capital else 16)
	# directions: the break's own plane, or a cone away from the impact
	var dirs := []
	for j in many:
		var d: Vector3
		if cause == "big" or cause == "ram":
			d = _cone(r, away, 0.6)
		else:
			d = _rdir(r)
			d = (d - axis_w * d.dot(axis_w) * 0.85).normalized()
		dirs.append(d)
	for j in many:
		var d: Vector3 = dirs[j]
		var f := r.randf()
		var sp := L * lerpf(0.16, 0.62, pow(f, 1.7))
		var v := d * sp
		var t: float = fx.now + r.randf() * 0.07
		if glass:
			emit(fx, p, t, r.randf_range(0.7, 1.4), tint, 4.2 * r.randf_range(0.7, 1.2), inherited + v * 0.7,
				r.randf_range(0.04, 0.08), maxf(L * 0.0035, 0.05), r.randf_range(1.5, 2.4),
				r.randf_range(0.5, 1.5) * (1.0 if r.randf() < 0.5 else -1.0), _curl_axis(r, v), GLINT, r.randf())
			continue
		var life := lerpf(0.65, 1.5, clampf(0.3 * r.randf() + 0.7 * f, 0.0, 1.0))
		var curl := lerpf(6.0, 3.2, f) * (1.0 if r.randf() < 0.5 else -1.0) * r.randf_range(0.75, 1.2)
		emit(fx, p, t, life, tint, lerpf(2.2, 3.2, f), inherited + v, lerpf(0.18, 0.30, f), maxf(L * 0.0022, 0.03) * lerpf(0.8, 1.2, f),
			lerpf(3.0, 2.1, f), curl, _curl_axis(r, v), STREAK, r.randf())
	if not glass:
		# the cooling coals the burst leaves: a slow loose shell of embers drifting off the core
		var few := (12 if capital else 9) if fx.quality == "max" else (6 if capital else 4)
		for j in few:
			var d := _rdir(r)
			var v := d * L * r.randf_range(0.05, 0.22)
			emit(fx, p + d * L * 0.03, fx.now + 0.05 + r.randf() * 0.25, r.randf_range(1.6, 2.8), tint, 2.2 * r.randf_range(0.7, 1.2),
				inherited + v, r.randf_range(0.10, 0.16), maxf(L * 0.004, 0.05), r.randf_range(0.8, 1.4),
				r.randf_range(0.8, 2.0) * (1.0 if r.randf() < 0.5 else -1.0), _curl_axis(r, v), EMBER, r.randf())


# fx_death._glitter_inner: the Glasswrights' stored light spilling as glittering dust that drifts and fades slowly.
static func glitter(fx, s, p: Vector3, L: float) -> void:
	var tint: Color = fx.spark_colour(s.faction, fx.SparkRole.DEATH)
	if tint.a <= 0.0:
		return
	var inherited: Vector3 = s.get_meta("death_velocity", Vector3.ZERO)
	var r := _rng(p, fx.now, 0x9117)
	var count := 44   # today throws 36 at every quality above low
	for j in count:
		var d := _rdir(r)
		d.y *= 0.4
		var v := d.normalized() * L * r.randf_range(0.03, 0.20)
		emit(fx, p + d * L * 0.05, fx.now + r.randf() * 0.45, r.randf_range(1.6, 3.2), tint, 3.0 * r.randf_range(0.6, 1.3),
			inherited + v, r.randf_range(0.04, 0.09), maxf(L * 0.0022, 0.03), r.randf_range(0.6, 1.1),
			r.randf_range(0.4, 1.4) * (1.0 if r.randf() < 0.5 else -1.0), _curl_axis(r, v), GLINT, r.randf())
