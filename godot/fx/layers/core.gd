extends RefCounted

const PILOT := preload("res://fx/layers/pilot.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
# Issue 2419, layer-split effects experiment: the CORE layer (the fireball or hot core glow after the flash).
#
# The default pilots use flipbooks in pilot.gd. Metal fallback bodies below share their colour grade.
# VS_LAYER_SPLIT gates the other core experiments:
#   fx_death.gd _big_core: big_core() adds the hot body under the core flash (today a strained death draws none).
#   fx_weapons.gd _staged_hit: hit_body() draws the torpedo or shell fire body in place of the baked impact picture.
#
# The body is one procedural billboard (CORE_BODY below) per lobe, on the shared picture pool (fx.picture), with no
# texture: a domain-warped noise ball that blooms in about 0.08 s, holds full heat at most 0.22 s, cools from white through
# the faction's fire and fire_mid to a dull ember from the outside in, and snuffs out by eroding into holes, gone by 0.66 s
# (inside the 0.70 s flame cap). Colours come from faction_looks.json through fx_death.dstyle. No flame for the
# Glasswrights (a white core of stored light with a rainbow fringe, faceted like broken glass) or Eclipse (a violet-white
# core that gutters and snaps inward). The Chorus and acid melts get nothing. Its own random seed (a hash of the point),
# so it never moves fx.rng. Reduce flashing: lower peak, slower rise (live through fx_calm, and at spawn).

const SH := preload("res://fx/fx_shaders.gd")
const DEATH := preload("res://fx/fx_death.gd")
const WEAP := preload("res://fx/fx_weapons.gd")

const FLAME := 0.0
const GLASS := 1.0
const GUTTER := 2.0

const DEATH_LIFE := 0.66        # flame cap 0.70
const HEAT_HOLD := 0.20         # full heat cap 0.25
const DEATH_PX := {"cruiser": 250.0, "capital": 300.0}

const CORE_BODY := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, blend_mix;
""" + SH.COMMON + PILOT.METAL_FIRE_GRADE + """
uniform float born = 0.0;
uniform float lifetime = 0.66;
uniform float heat_hold = 0.20;
uniform float extent = 1.0;
uniform float min_pixels = 0.0;
uniform float intensity = 3.8;
uniform float punch = 1.0;   // follow-up r3: extra peak and size while at full heat (heavy hits)
uniform float calm_intensity = 1.0;
uniform float soft_flash = 0.0;
uniform float mode = 0.0;
uniform bool metal_fire = false;
uniform float seed = 0.0;
uniform float soot = 0.2;
uniform vec3 velocity = vec3(0.0);
uniform vec3 push_dir = vec3(0.0, 1.0, 0.0);
uniform vec3 hot_col = vec3(1.0, 0.9, 0.7);
uniform vec3 mid_col = vec3(1.0, 0.48, 0.12);
uniform vec3 ember_col = vec3(0.45, 0.08, 0.02);
varying float elapsed;
varying vec2 push2;
void vertex() {
	elapsed = max(scene_t - born, 0.0);
	vec3 centre = MODEL_MATRIX[3].xyz + velocity * elapsed;
	vec3 view_c = (VIEW_MATRIX * vec4(centre, 1.0)).xyz;
	float size = max(extent, px_world(min_pixels, -view_c.z, PROJECTION_MATRIX));
	vec3 pd = (VIEW_MATRIX * vec4(push_dir, 0.0)).xyz;
	push2 = length(pd.xy) > 0.05 ? normalize(pd.xy) * min(length(pd.xy) / max(length(pd), 1e-3), 1.0) : vec2(0.0);
	float sp = seed * 6.2831853;
	vec2 local = vec2(VERTEX.x * cos(sp) - VERTEX.y * sin(sp), VERTEX.x * sin(sp) + VERTEX.y * cos(sp));
	// keep push2 in the picture's own (turned) frame
	push2 = vec2(push2.x * cos(sp) + push2.y * sin(sp), -push2.x * sin(sp) + push2.y * cos(sp));
	POSITION = PROJECTION_MATRIX * vec4(view_c + vec3(local * size, 0.0), 1.0);
}
vec3 ramp(float h, float calm) {
	// cold ember -> faction mid -> faction hot -> near white
	vec3 c = mix(ember_col * 0.35, ember_col, smoothstep(0.0, 0.22, h));
	c = mix(c, mid_col, smoothstep(0.18, 0.50, h));
	c = mix(c, hot_col, smoothstep(0.46, 0.78, h));
	c = mix(c, vec3(1.0, 0.98, 0.95), smoothstep(0.80, 1.05, h) * (1.0 - 0.5 * calm));
	return c;
}
vec2 cell2(vec2 p) {
	// distance to the nearest and second nearest cell point: the facets of broken glass
	vec2 i = floor(p);
	vec2 f = fract(p);
	float d1 = 8.0; float d2 = 8.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 g = vec2(float(x), float(y));
			vec2 o = vec2(h21(i + g + seed * 7.0), h21(i + g + 3.1 + seed * 7.0));
			float d = length(g + o - f);
			if (d < d1) { d2 = d1; d1 = d; } else if (d < d2) { d2 = d; }
		}
	}
	return vec2(d1, d2);
}
void fragment() {
	float t = elapsed;
	float age = t / max(lifetime, 0.001);
	if (age >= 1.0) { discard; }
	float calm = max(soft_flash, step(0.001, calm_intensity) * fx_calm);
	float power = mix(intensity, min(intensity, calm_intensity), calm) / 3.8;
	vec2 c = (UV - 0.5) * 2.0;
	vec3 col = vec3(0.0);
	float alpha = 0.0;
	if (mode < 0.5) {
		// FLAME: a hot ball that blooms fast, rolls outward, cools from the rim in and burns out into holes
		float rise = mix(0.075, 0.16, calm);
		float grow = mix(0.30, 1.0, 1.0 - exp(-t / rise));
		grow *= 1.0 + 0.10 * age;
		vec2 q = c - push2 * 0.20 * grow;
		float r = length(q);
		vec2 dir = q / max(r, 1e-3);
		vec2 sp = q * 2.4 + vec2(seed * 31.0, seed * 17.0);
		vec2 w = vec2(fbm(sp + vec2(0.0, t * 1.6)), fbm(sp + vec2(5.2, 1.3) - t * 1.3)) - 0.5;
		float n = fbm(sp * 1.35 + w * 2.0 - dir * t * 2.6);
		float n2 = vnoise(q * 8.0 + w * 4.0 + seed * 11.0);
		float lobe = 0.80 + 0.46 * (n - 0.5) * 2.0 * 0.5 + 0.16 * dot(dir, push2);
		float pk = mix(punch, 1.0, calm);
		float rad = 0.74 * grow * lobe;
		float inner = clamp(1.0 - r / max(rad, 1e-3), 0.0, 1.0);
		float dens = smoothstep(0.0, 0.16, inner);
		// full heat for heat_hold, then a fast fall; the centre and the dense pockets stay hot longest
		float H = t < heat_hold ? 1.0 : exp(-(t - heat_hold) / max((lifetime - heat_hold) * 0.34, 0.01));
		float cool_edge = smoothstep(0.0, 1.0, (t - heat_hold * 0.5) / max(lifetime - heat_hold * 0.5, 0.01));
		float rid = 1.0 - abs(2.0 * fbm(q * 4.5 + w * 2.5 + seed * 5.0 - dir * t * 1.5) - 1.0);
		float heat = H * (0.12 + 0.78 * pow(inner, mix(0.8, 1.6, cool_edge)) + 0.65 * (n - 0.5) + 0.30 * (n2 - 0.5) + 0.38 * (rid * rid - 0.35));
		heat = clamp(heat, 0.0, 1.15);
		// snuff out: the cool parts erode into holes
		float erode = smoothstep(0.30, 0.98, age);
		float body = n * 0.65 + n2 * 0.35 + inner * 0.25;
		dens *= smoothstep(erode * 0.95, erode * 0.95 + 0.18, body);
		col = ramp(heat, calm);
		float glow = mix(0.35, 1.7, heat * heat) * power * (t < heat_hold ? pk : mix(pk, 1.0, smoothstep(heat_hold, heat_hold + 0.12, t)));
		col = metal_fire ? metal_fire_color(heat, min(glow, mix(1.0, 0.46, calm))) : col * glow * fx_gain;
		alpha = dens * clamp(heat * 2.4 + soot * 0.55 * (1.0 - erode), 0.0, 1.0);
		// a cooled shell darkens toward soot only as far as the faction keeps smoke
		col = mix(col, vec3(0.05, 0.045, 0.045), soot * (1.0 - smoothstep(0.05, 0.35, heat)) * 0.8);
	} else if (mode < 1.5) {
		// GLASS: no flame. A white core of stored light seen through broken glass, a rainbow fringe running out
		float r = length(c);
		float ang = atan(c.y, c.x);
		float rise = mix(0.05, 0.14, calm);
		float grow = 1.0 - exp(-t / rise);
		float fade = 1.0 - smoothstep(0.30, 1.0, age);
		vec2 f = cell2(vec2(ang * 1.6, r * 3.2 - t * 1.2) + seed * 5.0);
		float facet = 0.75 + 0.25 * smoothstep(0.0, 0.06, f.y - f.x);   // faint seams between the panes
		float pane = 0.65 + 0.35 * h21(floor(vec2(ang * 1.6, r * 3.2) + seed * 5.0));
		float cs = mix(0.05, 0.30, grow) * (1.0 - 0.45 * smoothstep(0.35, 1.0, age));
		float core = exp(-(r * r) / (cs * cs));
		// each shard of the edge its own reach, with a short soft step between shards (no hard cut lines)
		float sa = ang * 2.2 + seed * 9.0;
		float jag = 0.90 + 0.20 * mix(h21(vec2(floor(sa), 0.0)), h21(vec2(floor(sa) + 1.0, 0.0)), smoothstep(0.75, 1.0, fract(sa)));
		float rr = (mix(0.10, 0.56, grow) + 0.06 * age) * jag;
		float wdt = 0.04 + 0.04 * age;   // lead's combined pass (r2): a thinner fringe
		// dispersion: each channel's ring sits at a slightly different radius
		vec3 dr = (vec3(r) - rr * vec3(1.06, 1.0, 0.94)) / wdt;   // squared as d * d: pow() of a negative base is undefined (issue 2092)
		vec3 ring = exp(-dr * dr);
		vec3 bow = 0.55 + 0.45 * cos(6.2831853 * (ang / 6.2831853 + r * 0.8 + vec3(0.0, 0.33, 0.67)));
		// lead's combined pass (r2): r1 read as a cartoon rainbow donut. The fringe now shows only on some shard edges,
		// paler and dimmer, so it reads as light caught in broken glass rather than a drawn ring.
		float lit = smoothstep(0.40, 0.70, h21(vec2(floor(sa) + 3.0, seed * 7.0)));
		vec3 fringe = ring * mix(vec3(1.0), bow, 0.5) * facet * pane * 0.45 * lit;
		// r4 (Neon on issue 2443): the inner glow read as a soft white fog sphere late in the core. It is now light caught in
		// separate panes (a few bright shards, the rest faint), with a tighter edge, and it goes out early
		float shard = smoothstep(0.62, 0.80, pane);
		float glow_in = smoothstep(rr, rr * 0.55, r) * mix(0.12, 1.0, shard) * facet * (1.0 - smoothstep(0.15, 0.50, age));
		col = vec3(1.0) * core * 1.8 + fringe * 1.1 + mix(mid_col, hot_col, 0.6) * glow_in * 0.50;
		col *= fade * fade * power * fx_gain;
		alpha = clamp(max(max(col.r, col.g), col.b), 0.0, 1.0);
	} else {
		// GUTTER (Eclipse): a violet-white core that flickers, then snaps inward and is out
		float r = length(c);
		float flick_v = flick(0.65 + 0.35 * vnoise(vec2(t * 38.0, seed * 9.0)), t, seed);
		float sz = mix(0.10, 0.42, 1.0 - exp(-t / 0.06)) * (1.0 - 0.85 * smoothstep(0.25, 0.85, age));
		float core = exp(-(r * r) / max(sz * sz, 1e-4));
		float rd = (r - sz * 1.3) / max(sz * 0.5, 0.01);
		float rim = exp(-rd * rd);
		col = (vec3(1.0) * core * 2.4 + hot_col * core * 1.2 + mid_col * rim * 1.4) * flick_v * power * fx_gain;
		col *= 1.0 - smoothstep(0.85, 1.0, age);
		alpha = clamp(max(max(col.r, col.g), col.b), 0.0, 1.0);
	}
	ALBEDO = col;
	ALPHA = clamp(alpha, 0.0, 1.0);
}
"""


static func _mode(src) -> float:
	match DEATH.boom_style(src):
		"shatter": return GLASS
		"peel": return GUTTER
	return FLAME


static func _seed(p: Vector3) -> float:
	return fposmod(p.dot(Vector3(0.1731, 0.3713, 0.2271)) * 7.13, 1.0)


# issue 2419 r4: fx.warmup draws this material under the loading cover.
static func warm_mats(fx) -> Array:
	var m := _material(fx)
	m.set_shader_parameter("born", fx.now)
	m.set_shader_parameter("intensity", 0.01)
	return [m] + RUPTURE.warm_mats(fx, ["tissue_tear"])


static func rupture_tear(fx, look: Dictionary, p: Vector3, axis: Vector3, length: float, at: float,
		a: Node3D = null, a_local := Vector3.ZERO, b: Node3D = null, b_local := Vector3.ZERO) -> void:
	var split := is_instance_valid(a) and is_instance_valid(b)
	var card := RUPTURE.draw(fx, "tear", "tissue_tear", look, p, axis, Vector3.UP,
		Vector2(length, length * (0.38 if split else 0.42)), at, 0.82 if split else 0.40,
		Vector3.ZERO, null, Vector2(0, 15) if split else Vector2(0, 9), split)
	if split:
		RUPTURE.bridge(fx, card, a, a_local, b, b_local)


static func _material(fx) -> ShaderMaterial:
	return fx.mat(CORE_BODY, 1, "", "mat core body (layer split)")


# One body picture. `col_src` picks the colours (a ship, or null for the shared orange fire).
static func _body(fx, src, p: Vector3, at: float, life: float, world: float, floor_px: float, node_name: String, mode: float, push: Vector3,
		hot: Color, mid: Color, soot: float, soft: bool, power: float, frame = null, velocity := Vector3.ZERO, seed_off := 0.0) -> MeshInstance3D:
	var mi: MeshInstance3D = fx.picture("core_body", func() -> ShaderMaterial: return _material(fx), node_name)
	mi.set_meta("fx_picture_kind", "core")
	mi.set_meta("gas_root", p)
	if frame is Transform3D: mi.set_meta("spawn_frame", frame)
	mi.extra_cull_margin = 100.0
	var m := mi.material_override as ShaderMaterial
	m.set_shader_parameter("born", at)
	m.set_shader_parameter("lifetime", life)
	m.set_shader_parameter("heat_hold", minf(HEAT_HOLD, life * 0.34))
	m.set_shader_parameter("extent", world)
	m.set_shader_parameter("min_pixels", floor_px)
	m.set_shader_parameter("intensity", power)
	m.set_shader_parameter("calm_intensity", 1.0)
	m.set_shader_parameter("soft_flash", 1.0 if soft else 0.0)
	m.set_shader_parameter("mode", mode)
	m.set_shader_parameter("seed", fposmod(_seed(p) + seed_off, 1.0))
	m.set_shader_parameter("soot", soot)
	m.set_shader_parameter("velocity", velocity)
	m.set_shader_parameter("push_dir", push.normalized() if push.length() > 0.01 else Vector3.UP)
	m.set_shader_parameter("hot_col", Vector3(hot.r, hot.g, hot.b))
	m.set_shader_parameter("mid_col", Vector3(mid.r, mid.g, mid.b))
	var metal: bool = mode == FLAME and src != null and WEAP._metal_hit(src.faction)
	m.set_shader_parameter("metal_fire", metal)
	if metal:
		var faction_mid := DEATH.dcol(src, "fire_mid", mid)
		m.set_shader_parameter("metal_fire_ramp", PILOT.fire_ramp(DEATH.dcol(src, "fire", hot), faction_mid,
			DEATH.dcol(src, "rim", faction_mid)))
	var warm := mid.r > mid.b
	var ember := Color(mid.r * 0.45, mid.g * 0.22, mid.b * 0.30) if (mode == FLAME and warm) else mid * 0.35
	m.set_shader_parameter("ember_col", Vector3(ember.r, ember.g, ember.b))
	mi.global_position = p
	fx.record_spawn(src, p, false, frame)
	fx.later(at + life + 0.1, fx.free_picture.bind(weakref(mi), int(mi.get_meta("pic_gen"))))
	return mi


static func _colours(src, fallback_hot: Color, fallback_mid: Color) -> Array:
	var st: Dictionary = DEATH.dstyle(src) if src != null else {}
	var hot = st.get("fire")
	var mid = st.get("fire_mid")
	return [hot if hot is Color else fallback_hot, mid if mid is Color else fallback_mid]


static func has_pilot_vent(fx, src) -> bool:
	return fx.quality != "low" and PILOT.death_key(src) == PILOT.SUNWARD \
		and not DEATH.melting(src) and not PILOT.bindings(PILOT.HIT, "core").is_empty() \
		and not PILOT.bindings(PILOT.HIT, "smoke").is_empty()


# Size the painted flash, not the empty card around it. About 32 percent of
# the crop is bright at the peak. At camera 60 this matches the old cruiser
# core's 140 px before bloom, then grows by hull tier and flagship status.
static func sunward_scale(tier: String, flagship: bool, chain: float) -> Vector3:
	var row: Vector3 = {
		"small": Vector3(0.53, 0.44, 0.14), "destroyer": Vector3(0.66, 0.48, 0.16),
		"cruiser": Vector3(1.0, 0.58, 0.19), "capital": Vector3(1.23, 0.64, 0.21),
	}[tier]
	if flagship: row = Vector3(maxf(row.x * 1.16, 1.40), 0.68, 0.23)
	var cruiser_card := float(DEATH.CORE_FLASH_PX["cruiser"]) * (60.0 / 170.0) / 0.32
	if chain < 0.5: return Vector3(cruiser_card * row.x * chain, 0.30, 0.13)
	return Vector3(cruiser_card * row.x * chain, row.y * lerpf(0.84, 1.0, chain), row.z)


static func sunward_chain_blast(fx, s, p: Vector3, n: Vector3, frame, tier: String, chain: float, tint: Color, tell: bool) -> bool:
	if PILOT.bindings(PILOT.HIT, "flash").is_empty() or PILOT.bindings(PILOT.HIT, "core").is_empty(): return false
	var size := sunward_scale(tier, s.flagship, chain)
	var width := size.x * DEATH.STAGING_UNITS_PER_PIXEL
	if tell:
		width = minf(width, float(s.hull.L) * 0.18)
	# Same booking envelope as the gun. One decision for the flash, baked hot
	# core and fireball together. Only the split can use the hero slot.
	var bright := sunward_flash_ok(fx, p, size.x, size.z, false, width)
	var flash_life := size.z if bright else (0.24 if tell else 0.48)
	PILOT.impact_blast(fx, s, p, n, fx.now, width, size.x, flash_life, not bright, false, frame, null, true)
	var fire_share := 0.70 if tell else PILOT.IMPACT_FIRE_SHARE
	PILOT.death_fireball(fx, s, p, n, width * fire_share, size.x * fire_share,
		not bright, frame, null, Vector3.ZERO, 0.16 if tell else size.y)
	if tell and fx.quality != "low":
		PILOT.draw(fx, PILOT.HIT, "sparks", p, n, fx.now, width, 0.20, 0.85, 0.0, not bright, s,
			null, Vector3.ZERO, frame, true, true)
	var power := (1.8 if bright else 0.85) if tell else (7.0 if bright else 2.0)
	fx.light(p, fx.now, flash_life, power, tint, 0 if bright else 3,
		DEATH.CORE_LIGHT_REACH[tier] * chain, bright)
	return true


static func sunward_flash_ok(fx, p: Vector3, px: float, life: float, hero: bool, width := 0.0) -> bool:
	var booked_px := px / WEAP.BURST_PX_K
	var world := width if width > 0.0 else px * DEATH.STAGING_UNITS_PER_PIXEL
	return fx.flash_at(p, fx.now, world / WEAP.BURST_PX_K, booked_px, life, false, hero)


# The death's hot body, born under the core flash at the torn lip. A main ball pushed away from the impact and, above
# low quality, two smaller lobes a beat later along the break, so the body is lopsided and never one round puff.
static func big_core(fx, s, p: Vector3, frame, tier: String, away_w: Vector3, wreck: Node3D = null, pilot_only := false) -> void:
	if s == null or s.faction == "chorus" or DEATH.melting(s): return
	var key := PILOT.death_key(s)
	if not key.is_empty():
		var soft_pilot: bool = fx.reduce_flashing or bool(s.get_meta("ls_core_refused", false))
		var inherited: Vector3 = s.get_meta("death_velocity", Vector3.ZERO) * 0.5
		var sunward := key == PILOT.SUNWARD
		if sunward:
			# The staged blast normally draws both baked layers. This is the
			# stock flash's fallback body if the pilot atlas is unavailable.
			var size := sunward_scale(tier, s.flagship, 1.0)
			var cols := _colours(s, Color(1.0, 0.82, 0.55), Color(1.0, 0.42, 0.10))
			hit_body(fx, s, p, away_w, fx.now, size.y, size.x * PILOT.IMPACT_FIRE_SHARE,
				soft_pilot, 3.8, cols[1], false, float(DEATH.CORE_FLASH_PX[tier]), frame)
			return
		elif PILOT.draw(fx, key, "core", p, away_w, fx.now, s.hull.L * 0.72, 0.65,
				2.1, 38.0, soft_pilot, s, null, inherited, frame, true) != null: return
	if pilot_only: return
	var mode := _mode(s)
	var cols := _colours(s, Color(1.0, 0.85, 0.6), Color(1.0, 0.45, 0.12))
	var soot: float = clampf(DEATH.dsmoke(s), 0.0, 1.0) if mode == FLAME else 0.0
	# r5 (Astra on PR 2448, Artoo 7282998657): a core whose parent flash was refused by the flash budget draws calm, body
	# and both lobes, as a refused flash does (fx_death._core_flash_inner records the booking on the ship)
	var soft: bool = fx.reduce_flashing or bool(s.get_meta("ls_core_refused", false))
	# sized by the hull up close (a ball about half the hull long), with a pixel floor so it still reads at camera 170
	var L: float = s.hull.L
	var world: float = L * (0.80 if tier == "capital" else 0.72)
	var floor_px: float = float(DEATH_PX.get(tier, 250.0)) * 0.5
	var vel: Vector3 = s.get_meta("death_velocity", Vector3.ZERO) * 0.5
	var push := (away_w + Vector3.UP * 0.35).normalized()
	_body(fx, s, p, fx.now + 0.03, DEATH_LIFE, world, floor_px, "fx_core_body", mode, push, cols[0], cols[1], soot, soft, 3.8 if not soft else 1.0, frame, vel)
	if fx.quality == "low": return
	var gm: Array = s.get_meta("death_grow", [])
	var axis_w: Vector3 = (s.xf().basis * (gm[3] as Vector3)).normalized() if gm.size() >= 4 else s.xf().basis.x
	for j in 2:
		var sgn := -1.0 if j == 0 else 1.0
		var off: Vector3 = axis_w * sgn * L * 0.07 + push * L * 0.03
		var q: Vector3 = p + off
		if DEATH._pilot_surface_death(s): q = p  # Atlas fallback lobes move out from the same torn lip.
		_body(fx, s, q, fx.now + 0.07 + 0.05 * j, DEATH_LIFE - 0.14, world * (0.50 - 0.08 * j), floor_px * 0.5, "fx_core_lobe", mode,
			(push + axis_w * sgn * 0.8).normalized(), cols[0], cols[1], soot, soft, (3.0 if not soft else 0.9), frame, vel, 0.37 * (j + 1))


# The fire body of a staged hit (torpedo, shell), in place of the baked impact picture: the same pool name
# (fx_staged_body), clock, size and intensity values, so the hit recipe checks read it the same way.
static func hit_body(fx, src, centre: Vector3, n: Vector3, at: float, duration: float, body_px: float, soft: bool, power: float,
		contact: Color, energy: bool, flash_px := 0.0, frame = null) -> void:
	var mode := _mode(src) if src != null else FLAME
	# r4 (Neon on issue 2443): an Eclipse hull hit keeps its body (hit_recipe_check expects one for deathless) but in its own
	# guttering violet-white core, never flame (Eclipse never-list, deaths_and_hits.md)
	var cols := _colours(src, Color(1.0, 0.82, 0.55), Color(1.0, 0.42, 0.10))
	if src != null and src.faction == "hegemony":
		cols = [Color(0.88, 0.94, 1.0).lerp(contact, 0.2), contact.lerp(Color(0.36, 0.6, 1.0), 0.5)]
	var soot: float = (clampf(DEATH.dsmoke(src), 0.0, 1.0) if src != null else 0.4) if mode == FLAME else 0.0
	var life: float = minf(duration, 0.66)
	if energy: life = minf(duration, 0.36)
	var world: float = body_px * DEATH.STAGING_UNITS_PER_PIXEL * 1.1
	if src != null: world = minf(world, float(src.hull.L) * 0.42)
	# r4 (Neon on issue 2443): the body stays inside the footprint its parent flash booked with fx.flash_at
	var booked: float = flash_px * DEATH.STAGING_UNITS_PER_PIXEL if flash_px > 0.0 else INF
	world = minf(world, booked)
	var mi := _body(fx, src, centre, at, life, world, body_px * 0.8, "fx_staged_body", mode, n, cols[0], cols[1], soot, soft, power, frame)
	# the checks read the clock and power the baked body would have had. The punch (below) only brightens a booked, bright
	# hit: a soft or refused one runs calm in the shader, where punch has no effect
	var m := mi.material_override as ShaderMaterial
	m.set_shader_parameter("lifetime", duration if duration <= 0.70 else life)
	# follow-up r3: a heavy (non-energy) hit's body lands harder: brighter at full heat and a little larger, still inside
	# the flame cap (the clock and the checked intensity are unchanged)
	if not energy and mode == FLAME:
		m.set_shader_parameter("punch", 1.7)
		m.set_shader_parameter("extent", minf(world * 1.25, booked))
