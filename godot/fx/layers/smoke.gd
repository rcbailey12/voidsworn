extends RefCounted
# Issue 2419, layer-split effects experiment: the SMOKE layer (soot and gas). Loaded only when VS_LAYER_SPLIT names
# "smoke" (fx/fx_layers.gd), so a normal game run never parses this file.
#
# What it draws: the gas a metal hull lets go after a heavy hit and after a death's blasts and core. Space gas has no
# air to rise in or billow against: it leaves the breach as a jet, expands, slows, thins and is gone. Every puff here is
# a particle in one small pool with its own shader (one extra draw call):
#   - its size grows fast and then slowly (expanding gas), and its opacity falls with the area it covers, so a puff
#     thins as it spreads instead of fading as a solid ball;
#   - its edge is domain-warped noise with fine torn filaments that get more ragged as it thins;
#   - it is shaded as a volume by the battle sun (the same sun direction as the death pictures), with a faint warm
#     underglow from the breach for its first tenth of a second (the core layer owns the fire itself);
#   - it is stretched along its own motion, so a jet reads as gas leaving the hull, not a dot.
# Faction rules (faction_looks.json only): the gas colour is the faction's wound scorch_col mixed toward its
# fragment_paint, the underglow its death light. No gas on Glasswright, Eclipse or Chorus: there this layer draws nothing
# and the old path runs unchanged. Sunward keeps its smoke low (a thin soot); Hullbreakers get the most soot.
# Nothing here uses fx.rng, so turning the layer on does not move any other layer's random draws.

const POOLS := preload("res://fx/fx_pool.gd")
const SH := preload("res://fx/fx_shaders.gd")
const FLOOK := preload("res://fx/faction_look.gd")

const NO_SMOKE := {"ithar": true, "deathless": true, "chorus": true}
# How much gas each smoky faction lets go (opacity scale). Sunward: kept low (Ryan cut the smoke puff).
const AMOUNT := {"voidsworn": 0.45, "hegemony": 0.8, "corsair": 1.15}

# styles (a3.z): 0 expanding cloud, 1 jet sheet rooted at the breach, 2 thin torn wisp
const CLOUD := 0
const JET := 1
const WISP := 2

static var _log_fam := "death"
static var _log_n := Vector3.UP   # the surface normal of the gas being thrown (checks only)

const GAS := """
shader_type spatial;
render_mode unshaded, blend_premul_alpha, depth_draw_never, cull_disabled, shadows_disabled, fog_disabled;
""" + SH.COMMON + """
varying vec2 vUv;
varying vec4 vCol;
varying vec4 vInfo;
varying float vDepth;
varying float vSize;
varying float vThin;
varying vec2 vSun;
varying float vGlow;
varying vec3 vGlowCol;   // r4: the faction death light (faction_looks.json), never a fixed warm tint
#ifdef SOFT
""" + SH.DEPTH + """
#endif
void vertex() {
	vec4 a0 = CUSTOM0; vec4 a1 = CUSTOM1; vec4 a2 = CUSTOM2; vec4 a3 = CUSTOM3; vec4 a4 = vec4(UV, UV2);
	float a = scene_t - a0.w;
	float life = max(a1.w, 1e-3);
	vUv = vec2(0.0); vCol = vec4(0.0); vInfo = vec4(0.0); vDepth = 0.0; vSize = 1.0; vThin = 0.0; vSun = vec2(0.0); vGlow = 0.0; vGlowCol = vec3(0.0);
	if (a < 0.0 || a >= life || a2.a <= 0.0) {
		""" + SH.HIDE + """
	} else {
		float t = a / life;
		int k = int(a3.z + 0.5);
		// expanding gas: quick at first, then slower and slower
		float g = 1.0 - spow(1.0 - t, k == 2 ? 3.0 : 2.4);
		float size = mix(a3.x, a3.y, g);
		float sd = fract(a3.w);
		vec3 lp = a0.xyz + pDisp(a1.xyz, a4.z, 0.0, a);
		vec3 c = (MODEL_MATRIX * vec4(lp, 1.0)).xyz;
		vec4 vp = VIEW_MATRIX * vec4(c, 1.0);
		vDepth = -vp.z;
		// stretch along the screen-space motion; a4.w is the stretch (1 round)
		vec3 vw = (MODEL_MATRIX * vec4(a1.xyz, 0.0)).xyz;
		vec2 sv = (VIEW_MATRIX * vec4(vw, 0.0)).xy;
		float sl = length(sv);
		vec2 dx = sl > 1e-4 ? sv / sl : vec2(cos(sd * 6.2831853), sin(sd * 6.2831853));
		vec2 dy = vec2(-dx.y, dx.x);
		// the stretch relaxes as the gas slows and spreads
		float st = mix(max(a4.w, 1.0), 1.0 + (max(a4.w, 1.0) - 1.0) * 0.45, g);
		vec2 q = dx * VERTEX.x * st + dy * VERTEX.y;
		// a jet sheet is rooted at its breach: its back edge sits on the start point and it grows outward
		if (k == 1) { q += dx * 0.5 * st * (1.0 - 0.6 * g); }
		vp.xy += q * size;
		POSITION = PROJECTION_MATRIX * vp;
		vUv = VERTEX.xy * 2.0;
		vSize = size * st;
		// column density falls with the area the gas covers
		vThin = clamp(spow(a3.x / max(size, 1e-4), 0.9), 0.0, 1.0);
		vec3 sun = (VIEW_MATRIX * vec4(normalize(vec3(0.45, 0.70, 0.55)), 0.0)).xyz;
		// the sun in the sprite's own frame (x along the motion)
		vSun = vec2(dot(sun.xy, dx), dot(sun.xy, dy));
		vGlow = floor(a3.w) / 100.0;
		vGlowCol = vec3(floor(a4.x / 65536.0), floor(mod(a4.x, 65536.0) / 256.0), mod(a4.x, 256.0)) / 255.0;
		vCol = a2;
		vInfo = vec4(t, float(k), sd, a);
	}
}
float dens_at(vec2 p, float t, int k, float seed, float age) {
	vec2 o = vec2(seed * 17.3, seed * 9.7);
	// slow internal churn plus a drift toward the leading edge (the gas streams outward)
	vec2 w = vec2(fbm(p * 1.4 + o + vec2(-age * 0.22, 0.0)), fbm(p * 1.4 + o.yx + vec2(3.1, age * 0.17)));
	float n = fbm(p * 1.7 + (w - 0.5) * 2.2 + o * 0.5 - vec2(age * 0.35, 0.0));
	float r;
	if (k == 1) {
		// a sheet that widens away from the breach (x = -1 root, x = +1 tip)
		float u = p.x * 0.5 + 0.5;
		float half_w = mix(0.32, 1.0, sqrt(u));
		r = length(vec2(p.x, p.y / half_w));
	} else if (k == 2) {
		r = length(vec2(p.x * 0.8, p.y * 1.6));
	} else {
		r = length(p);
	}
	// thinning gas opens up: the noise eats more of it as it ages
	float d = (1.0 - r) * (1.25 - 0.35 * t) + (n - 0.5) * (1.25 + 0.9 * t);
	// torn filaments at the edge
	float rid = 1.0 - abs(2.0 * fbm(p * 2.6 + (w - 0.5) * 1.6 + o.yx) - 1.0);
	d += (rid - 0.55) * (0.15 + 0.35 * t) * smoothstep(0.25, 0.9, r);
	return d;
}
void fragment() {
	float t = vInfo.x; int k = int(vInfo.y + 0.5); float seed = vInfo.z; float age = vInfo.w;
	vec2 p = vUv;
	if (length(p) > 1.0 && k != 1) { discard; }
	if (abs(p.x) > 1.0 || abs(p.y) > 1.0) { discard; }
	float d = dens_at(p, t, k, seed, age);
	float lo = k == 2 ? 0.12 : 0.05;
	float m = smoothstep(lo, lo + 0.55 + 0.25 * t, d);
	if (m <= 0.002) { discard; }
	// volume shading: lean the density field toward the sun
	vec2 s2 = vSun;
	float ds = dens_at(p - s2 * 0.18, t, k, seed, age);
	float lit = clamp(0.5 + (d - ds) * 1.6, 0.0, 1.0);
	float body = clamp(d, 0.0, 1.0);
	vec3 gas = vCol.rgb;
	vec3 shade = mix(gas * 0.45, gas * 1.55 + vec3(0.02, 0.022, 0.026), lit);
	// thick middles are a little darker (self shadow), thin edges catch light
	shade *= mix(1.0, 0.6, smoothstep(0.5, 1.3, body));
	float fade_in = smoothstep(0.0, k == 2 ? 0.03 : 0.07, t);
	float fade_out = 1.0 - smoothstep(0.45, 1.0, t);
	float alpha = m * vCol.a * fade_in * fade_out * mix(0.25, 1.0, vThin);
	// the breach lights the young gas from inside for an instant (the core layer owns the flame)
	vec3 add = vec3(0.0);
	if (vGlow > 0.0) {
		float warm = exp(-age / 0.09) * vGlow * mix(1.0, 0.35, fx_calm);
		add = mix(gas, vGlowCol, 0.8) * warm * m * smoothstep(0.2, 1.0, body);
	}
#ifdef SOFT
	float scene_z = -scene_view_pos(SCREEN_UV, INV_PROJECTION_MATRIX).z;
	float soft = clamp((scene_z - vDepth) / max(vSize * 0.35, 0.3), 0.0, 1.0);
	alpha *= soft;
	add *= soft;
#endif
	ALBEDO = clamp(shade * alpha + add * fx_gain, 0.0, 64.0);
	ALPHA = clamp(alpha, 0.0, 1.0);
}
"""


static func _pool(fx):
	var pool = fx.pools.get("ls_smoke")
	if pool == null:
		var rich: bool = fx.quality != "low"
		var big: bool = fx.quality == "max"
		pool = POOLS.Pool.new(2048 if big else 1024, fx.mat(GAS, -1, "#define SOFT\n" if rich else "", "ls smoke gas"), fx,
			"fx_ls_smoke", POOLS.quad_shape())
		fx.pools["ls_smoke"] = pool
	return pool


# One gas particle. s0 and s1 are world sizes (radius-ish, like fx.spr), glow the breach underglow (0 none).
static func _puff(fx, r: RandomNumberGenerator, p: Vector3, t: float, life: float, col: Color, alpha: float, s0: float,
		s1: float, style: int, vel: Vector3, drag: float, stretch: float, glow := 0.0, glow_col := Color.BLACK) -> void:
	var u: float = fx.unit
	# checks only: the soot counts under the soot kind (27) it replaces, and the hit log sees the gas (hit_recipe_check)
	if fx.spr_kinds != null:
		fx.spr_kinds[27] = int(fx.spr_kinds.get(27, 0)) + 1
	if bool(fx.dstate.get("hit_logging", false)):
		if not fx.dstate.has("hit_log"): fx.dstate["hit_log"] = []
		(fx.dstate["hit_log"] as Array).append({"what": "gas", "fam": _log_fam, "v": vel, "n": _log_n, "life": life, "px": 0.0, "t": t})
	var seed := minf(r.randf(), 0.999) + floorf(clampf(glow, 0.0, 9.0) * 100.0)
	_pool(fx).emit(POOLS.pack(Vector4(p.x, p.y, p.z, t), Vector4(vel.x, vel.y, vel.z, life), Vector4(col.r, col.g, col.b, alpha),
		Vector4(s0 * u, s1 * u, style, seed), Vector4(_rgb24(glow_col), 0.0, drag, stretch)))


# r4: a colour packed exactly into one float (8 bits a channel, under 2^24), unpacked in the vertex shader.
static func _rgb24(c: Color) -> float:
	var q := func(v: float) -> int: return clampi(int(round(clampf(v, 0.0, 1.0) * 255.0)), 0, 255)
	return float(q.call(c.r) * 65536 + q.call(c.g) * 256 + q.call(c.b))


# issue 2419 r4: fx.warmup draws one faint puff (straight into the pool, so no check counter or hit log sees it).
static func warm(fx, at: Vector3, T: float) -> void:
	_pool(fx).emit(POOLS.pack(Vector4(at.x, at.y, at.z, T), Vector4(0.0, 0.0, 0.0, 0.5), Vector4(0.5, 0.5, 0.5, 0.01),
		Vector4(0.1 * fx.unit, 0.2 * fx.unit, CLOUD, 0.5), Vector4(0.0, 0.0, 1.0, 1.0)))


static func _rng(a, b) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = hash(str(a) + "|" + str(b))
	return r


static func _cone(r: RandomNumberGenerator, axis: Vector3, spread: float) -> Vector3:
	var a := axis.normalized()
	var d := Vector3(r.randfn(), r.randfn(), r.randfn()).normalized() * spread
	var v := (a + d).normalized()
	if v.dot(a) < 0.15:
		v = (v + a * (0.2 - v.dot(a))).normalized()
	return v


static func _c(v, fallback: Color) -> Color:
	if v is Color: return v
	if v is Array and (v as Array).size() >= 3: return Color(float(v[0]), float(v[1]), float(v[2]))
	return fallback


# The faction's gas: its scorch soot mixed toward its paint, part desaturated, and its death light for the underglow.
static func colours(faction: String) -> Array:
	var f: Dictionary = FLOOK.of(faction)
	var wound: Dictionary = f.get("wound", {}) if f.get("wound") is Dictionary else {}
	var scorch := _c(wound.get("scorch_col"), Color(0.12, 0.11, 0.10))
	var paint := _c(f.get("fragment_paint"), Color(0.25, 0.25, 0.26))
	var g := scorch.lerp(paint, 0.45)
	var lum := g.r * 0.3 + g.g * 0.55 + g.b * 0.15
	g = g.lerp(Color(lum, lum, lum), 0.45)
	var death: Dictionary = f.get("death", {}) if f.get("death") is Dictionary else {}
	var light := _c(death.get("light"), Color(1.0, 0.75, 0.5))
	return [g, light]


static func _ship_near(fx, p: Vector3):
	var best = null
	var bd := INF
	for id in fx.ships:
		var s = fx.ships[id]
		if s == null or s.hull == null or not is_instance_valid(s.root): continue
		var d: float = p.distance_to(s.xf().origin)
		if d < bd and d < float(s.hull.L) * 0.9:
			bd = d
			best = s
	return best


# fx_weapons._impact_gas with the layer on. Returns true when it handled the gas (drew it, or drew nothing as today),
# false to let today's code run (bio fume, the no-smoke factions).
static func impact_gas(fx, p: Vector3, n: Vector3, T: float, k: float, col: Color, count: int, size: float, fam: String,
		alpha: float, response: Dictionary, axis := Vector3.ZERO) -> bool:
	var kind: int = int(response.get("gas_kind", 0))
	if kind == 0: return true
	if kind == 20: return false
	if fx.quality == "low": return true
	var s = _ship_near(fx, p)
	var faction: String = s.faction if s != null else "voidsworn"
	if NO_SMOKE.has(faction): return false
	fx.record_spawn(s, p, true)
	_log_n = n
	_log_fam = fam
	var cs := colours(faction)
	var gas: Color = cs[0]
	var glow_col: Color = cs[1]
	var amt: float = float(AMOUNT.get(faction, 0.7))
	var r := _rng(p.snapped(Vector3(0.01, 0.01, 0.01)), T)
	var aim: Vector3 = (n if axis.length_squared() < 0.01 else (n + axis.normalized()).normalized()).normalized()
	var S: float = size * k   # the old cloud's start size, in the caller's units (fx.unit applied in _puff)
	var heavy: bool = fam == "torp"
	var jets: int = 2 if heavy else 1
	var clouds: int = clampi(count, 1, 3)
	var wisps: int = 3 if heavy else (2 if fam == "shell" else 0)
	if fx.quality != "max":
		clouds = maxi(1, clouds - 1)
		wisps = wisps / 2
	var life_k: float = 1.0 if heavy else 0.75
	var base_a: float = clampf(alpha * 2.0, 0.35, 0.75) * amt
	var u: float = fx.unit
	# 1. the jet: dense soot sheets leaving the breach along its normal, slowing as they widen
	for j in jets:
		var d := _cone(r, aim, 0.16)
		_puff(fx, r, p, T + 0.06 + j * 0.05, (2.6 + r.randf() * 0.8) * life_k, gas * 0.8, base_a * 1.05,
			0.30 * S, 1.25 * S, JET, d * S * (2.2 + r.randf() * 0.8) * u, 1.8, 2.1, 0.9, glow_col)
	# 2. the expanding cloud: thin gas thrown out in a wide cone that spreads and hangs, thinning as it grows
	for j in clouds:
		var d := _cone(r, aim, 0.75)
		_puff(fx, r, p + d * 0.1 * S * u, T + 0.10 + j * 0.06 + r.randf() * 0.05, (4.0 + r.randf() * 1.8) * life_k,
			gas, base_a * 0.75, 0.45 * S, (1.9 + r.randf() * 0.7) * S, CLOUD, d * S * (1.0 + r.randf() * 1.1) * u,
			1.1, 1.35, 0.5, glow_col)
	# 3. torn wisps: thin fast streamers that run ahead of the cloud and fray
	for j in wisps:
		var d := _cone(r, aim, 0.55)
		_puff(fx, r, p, T + 0.04 + r.randf() * 0.06, (1.8 + r.randf() * 0.9) * life_k, gas * 1.1, base_a * 0.55,
			0.12 * S, 0.7 * S, WISP, d * S * (3.6 + r.randf() * 1.6) * u, 2.2, 3.2, 0.0)
	return true


# fx_death._smoke_clump with the layer on: a chain blast's or secondary's soot. Draws nothing for the no-smoke factions
# or an acid melt (dsmoke below 0.02 there; the caller checks). units: the clump's size in world units.
static func blast_soot(fx, src, p: Vector3, n: Vector3, units: float, life: float, delay: float) -> void:
	if fx.quality == "low" or src == null or NO_SMOKE.has(String(src.faction)): return
	var cs := colours(src.faction)
	var gas: Color = cs[0]
	var amt: float = float(AMOUNT.get(src.faction, 0.7))
	var r := _rng(src.id, p.snapped(Vector3(0.01, 0.01, 0.01)))
	var inherited: Vector3 = src.get_meta("death_velocity", Vector3.ZERO) if src.has_method("get_meta") else Vector3.ZERO
	var T: float = fx.now + delay + 0.10   # matter after light: the gas shows as the blast's fire snuffs out
	var S: float = units * 0.32
	var u: float = 1.0   # world units already
	var nn: Vector3 = n.normalized() if n.length() > 0.01 else Vector3.UP
	_log_n = nn
	_log_fam = "death"
	var jets: int = 1
	var clouds: int = 2 if fx.quality == "max" else 1
	var a0: float = 0.6 * amt
	for j in jets:
		var d := _cone(r, nn, 0.25)
		_puff(fx, r, p, T + 0.02, 2.4 + r.randf() * 0.8, gas * 0.75, a0, 0.25 * S, 1.1 * S, JET,
			inherited + d * S * 2.4 * u, 1.7, 2.0, 0.7, cs[1])
	for j in clouds:
		var d := _cone(r, nn, 0.8)
		_puff(fx, r, p + d * 0.1 * S, T + 0.06 + j * 0.08, 3.6 + r.randf() * 1.6, gas, a0 * 0.7, 0.4 * S,
			(1.8 + r.randf() * 0.6) * S, CLOUD, inherited + d * S * (0.9 + r.randf()) * u, 1.0, 1.3, 0.3, cs[1])
	if fx.quality == "max":
		for j in 2:
			var d := _cone(r, nn, 0.6)
			_puff(fx, r, p, T, 1.6 + r.randf() * 0.8, gas * 1.1, a0 * 0.5, 0.1 * S, 0.6 * S, WISP,
				inherited + d * S * 3.8 * u, 2.2, 3.2, 0.0)
	fx.record_spawn(src, p, false)


# fx_death._big_core with the layer on: the gas the core lets go once its full heat ends (0.45 s after the flash, the
# same delay as today's gas veil), on the piece where it is now. A thin expanding shell of gas round the break and a
# slow soot plume from the torn face; on Sunward it stays thin.
static func core_gas(fx, s, node_ref: WeakRef, local: Vector3, capital: bool) -> void:
	if fx.quality == "low" or s == null or NO_SMOKE.has(String(s.faction)): return
	var node := node_ref.get_ref() as Node3D
	if not is_instance_valid(node) or node.is_queued_for_deletion() or not node.is_inside_tree(): return
	var p: Vector3 = node.to_global(local)
	var cs := colours(s.faction)
	var gas: Color = cs[0]
	var amt: float = float(AMOUNT.get(s.faction, 0.7))
	var r := _rng(s.id, "core")
	var inherited: Vector3 = s.get_meta("death_velocity", Vector3.ZERO) * 0.5
	var L: float = float(s.hull.L)
	var gm: Array = s.get_meta("death_grow", [])
	var away: Vector3 = (s.xf().basis * (gm[0] as Vector3)).normalized() if gm.size() >= 1 and (gm[0] as Vector3).length() > 0.01 else Vector3.UP
	var axis: Vector3 = (s.xf().basis * (gm[3] as Vector3)).normalized() if gm.size() >= 4 else s.xf().basis.x
	var T: float = fx.now
	var S: float = L * (0.16 if capital else 0.13)
	var a0: float = 0.5 * amt
	# the shell: gas sheets thrown out round the break, in the plane across the hull's long axis (the tear plane)
	# a strained death (fx.death_story, the default) keeps no haze at the split (Ryan, pass 5): no shell, only the plume
	var ring: int = 0 if fx.death_story else (7 if fx.quality == "max" else 5)
	for j in ring:
		var ang: float = TAU * (float(j) + r.randf_range(-0.3, 0.3)) / float(ring)
		var b1: Vector3 = away - axis * away.dot(axis)
		if b1.length() < 0.05: b1 = axis.cross(Vector3.UP)
		b1 = b1.normalized()
		var b2: Vector3 = axis.cross(b1).normalized()
		var d: Vector3 = (b1 * cos(ang) + b2 * sin(ang) + axis * r.randf_range(-0.35, 0.35)).normalized()
		var sp: float = S * r.randf_range(1.4, 2.4)
		_puff(fx, r, p + d * S * 0.15, T + r.randf() * 0.10, r.randf_range(3.8, 5.4), gas, a0 * r.randf_range(0.55, 0.85),
			0.35 * S, r.randf_range(1.6, 2.3) * S, JET if j % 2 == 0 else CLOUD, inherited + d * sp, 1.2,
			1.8 if j % 2 == 0 else 1.3, 0.6, cs[1])
	# the plume: denser soot that keeps leaking from the torn face and drifts away from the impact
	for j in 3:
		var d := _cone(r, away, 0.35)
		_puff(fx, r, p, T + 0.15 + j * 0.35, r.randf_range(3.2, 4.2), gas * 0.75, a0 * 0.9, 0.25 * S, 1.3 * S, JET,
			inherited + d * S * r.randf_range(1.2, 1.8), 1.0, 2.2, 0.0)
	# torn wisps out along the shrapnel cone
	if fx.quality == "max" and not fx.death_story:
		for j in 4:
			var d := _cone(r, away, 0.7)
			_puff(fx, r, p, T + r.randf() * 0.05, r.randf_range(1.8, 2.6), gas * 1.1, a0 * 0.5, 0.1 * S, 0.65 * S, WISP,
				inherited + d * S * r.randf_range(4.0, 5.5), 2.0, 3.4, 0.0)
	fx.record_spawn(s, p, false, node.global_transform * Transform3D(Basis.IDENTITY, -(node.get_meta("piece_cen", Vector3.ZERO) as Vector3)))
