extends RefCounted

const PILOT := preload("res://fx/layers/pilot.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
# Issue 2419, layer-split effects experiment: the CORE layer (the fireball or hot core glow after the flash).
#
# The default pilots use flipbooks in pilot.gd. Metal fallback bodies below share their colour grade.
# The fallback hit and death bodies share this shader. The staged hit still owns its flash permit and opacity limits.
#
# The body is one procedural billboard (CORE_BODY below) per lobe, on the shared picture pool (fx.picture), with no
# texture: a domain-warped noise ball that blooms in about 0.08 s, holds full heat at most 0.22 s, cools from white through
# the faction's shared damage glow to a dull ember from the outside in, and snuffs out by eroding into holes, gone by 0.66 s
# (inside the 0.70 s flame cap). Colours come from damage_glow in faction_looks.json. No flame for the
# Glasswrights (a white core of stored light with a rainbow fringe, faceted like broken glass) or Eclipse (a violet-white
# core that gutters and snaps inward). The Chorus and acid melts get nothing. Its own random seed (a hash of the point),
# so it never moves fx.rng. Reduce flashing: lower peak, slower rise (live through fx_calm, and at spawn).

const SH := preload("res://fx/fx_shaders.gd")
const DEATH := preload("res://fx/fx_death.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const LOOK := preload("res://fx/faction_look.gd")

const FLAME := 0.0
const GLASS := 1.0
const GUTTER := 2.0

const DEATH_LIFE := 0.66        # flame cap 0.70
const HEAT_HOLD := 0.20         # full heat cap 0.25
# The 140 px reference is the existing heavy torpedo staging read.
const HEAVY_HIT_PX := 140.0
const DEATH_SCALE := {"wing": 0.22, "small": 0.78, "destroyer": 1.05, "cruiser": 1.95, "capital": 2.8}
# Issue 3064 run 2 (Neon look r1, cohesion fix (a)): a death core card is at most this share of the dying hull's length
# (times the beat for a follow-on pop). A cruiser's 273 px core was 1.8 hull lengths across and buried the split at
# camera 26 as one white disc; the pixel floor still keeps it readable at battle distance.
const DEATH_BODY_MAX_L := 0.5
# Run 3 (Neon look r2): the screen floor (min_pixels, 273 px for a cruiser) overrode the hull cap at camera 170, a card
# 1.55 hull lengths across. The shader now clamps the floored size to the hull cap (max_extent), so the floor still
# ranks the tiers (deaths above a heavy hit) but never draws a core wider than half its hull.

const CORE_BODY := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, blend_mix;
""" + SH.COMMON + PILOT.METAL_FIRE_GRADE + """
uniform float born = 0.0;
uniform float lifetime = 0.66;
uniform float heat_hold = 0.20;
uniform float extent = 1.0;
uniform float min_pixels = 0.0;
uniform float max_extent = 0.0;   // issue 3064 run 3: a death core's hull cap, which the pixel floor cannot pass (0: none)
uniform float intensity = 3.8;
uniform float punch = 1.0;   // follow-up r3: extra peak and size while at full heat (heavy hits)
uniform float calm_intensity = 1.0;
uniform float soft_flash = 0.0;
uniform bool impact_star = false;
uniform bool impact_tight = false;
uniform float mode = 0.0;
uniform bool metal_fire = false;
uniform float seed = 0.0;
uniform float soot = 0.2;
uniform vec3 velocity = vec3(0.0);
uniform vec3 push_dir = vec3(0.0, 1.0, 0.0);
uniform vec3 hot_col = vec3(0.0);
uniform vec3 mid_col = vec3(0.0);
uniform vec3 ember_col = vec3(0.0);
varying float elapsed;
varying vec2 push2;
void vertex() {
	elapsed = scene_t - born;
	vec3 centre = MODEL_MATRIX[3].xyz + velocity * max(elapsed, 0.0);
	vec3 view_c = (VIEW_MATRIX * vec4(centre, 1.0)).xyz;
	float size = max(extent, px_world(min_pixels, -view_c.z, PROJECTION_MATRIX));
	if (max_extent > 0.0) { size = min(size, max_extent); }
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
// Issue 3064 run 3 (Neon look r2): the nearest cell's own hash in z, so a pane's brightness follows the Voronoi pane
// it sits in (Cartesian, no polar seam).
vec3 cell3(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	float d1 = 8.0; float d2 = 8.0; float id = 0.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 g = vec2(float(x), float(y));
			vec2 o = vec2(h21(i + g + seed * 7.0), h21(i + g + 3.1 + seed * 7.0));
			float d = length(g + o - f);
			if (d < d1) { d2 = d1; d1 = d; id = h21(i + g + 11.7 + seed * 3.0); } else if (d < d2) { d2 = d; }
		}
	}
	return vec3(d1, d2, id);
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
	if (age < 0.0 || age >= 1.0) { discard; }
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
		// Issue 3064 run 3 (Neon look r2): the panes are Voronoi cells on the card itself, drifting slowly outward. Run 2 took
		// them in (angle, radius), and atan's jump at the back of the card cut a straight seam through the light.
		vec3 f = cell3(c * 3.2 * (1.0 - 0.18 * t) + seed * 5.0);
		float facet = 0.75 + 0.25 * smoothstep(0.0, 0.06, f.y - f.x);   // faint seams between the panes
		float pane = 0.65 + 0.35 * f.z;
		float cs = mix(0.05, 0.30, grow) * (1.0 - 0.45 * smoothstep(0.35, 1.0, age));
		// Issue 3064 run 2 (Neon look r1: a smooth white orb behind the Prism): the core is light in separate panes, not a disc
		float core = exp(-(r * r) / (cs * cs)) * mix(0.35, 1.0, pane) * facet;
		// each shard of the edge its own reach, with a short soft step between shards (no hard cut lines)
		// fourteen shards around the edge, counted so the last wraps onto the first (no seam where atan jumps)
		float sa = fract(ang / 6.2831853 + seed) * 14.0;
		float s0 = floor(sa);
		float s1 = mod(s0 + 1.0, 14.0);
		float jag = 0.90 + 0.20 * mix(h21(vec2(s0, 0.0)), h21(vec2(s1, 0.0)), smoothstep(0.75, 1.0, fract(sa)));
		float rr = (mix(0.10, 0.56, grow) + 0.06 * age) * jag;
		float wdt = 0.04 + 0.04 * age;   // lead's combined pass (r2): a thinner fringe
		// dispersion: each channel's ring sits at a slightly different radius
		vec3 dr = (vec3(r) - rr * vec3(1.06, 1.0, 0.94)) / wdt;   // squared as d * d: pow() of a negative base is undefined (issue 2092)
		vec3 ring = exp(-dr * dr);
		vec3 bow = 0.55 + 0.45 * cos(6.2831853 * (ang / 6.2831853 + r * 0.8 + vec3(0.0, 0.33, 0.67)));
		// lead's combined pass (r2): r1 read as a cartoon rainbow donut. The fringe now shows only on some shard edges,
		// paler and dimmer, so it reads as light caught in broken glass rather than a drawn ring.
		float lit = smoothstep(0.40, 0.70, h21(vec2(s0 + 3.0, seed * 7.0)));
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
		// Issue 3064 run 2 (Neon look r1: a featureless opaque white disc over the split): a ragged, broken core whose
		// edge reaches unevenly and which tears into holes as it gutters, so the split reads through it
		// Run 3 (Neon look r2): Cartesian noise, as the flame branch uses; run 2's fbm of atan cut a knife-edge wedge
		vec2 dir = c / max(r, 1e-3);
		float brk = fbm(c * 2.6 + dir * 0.9 + seed * 13.0 + vec2(t * 2.2, -t * 1.7));
		float rr = r / mix(0.62, 1.30, brk);
		float core = exp(-(rr * rr) / max(sz * sz, 1e-4));
		float holes = vnoise(c * 7.0 + seed * 5.0 + vec2(t * 5.0, -t * 3.0)) * 0.55 + brk * 0.55;
		core *= smoothstep(0.15 + 0.55 * age, 0.40 + 0.55 * age, holes + 0.35 * exp(-(r * r) / max(sz * sz * 0.12, 1e-4)));
		float rd = (rr - sz * 1.3) / max(sz * 0.5, 0.01);
		// run 3: the rim is broken into the same tears as the core, and dimmer, so no ring frames the cloud
		float rim = exp(-rd * rd) * smoothstep(0.45, 0.80, brk) * smoothstep(0.30, 0.70, holes);
		col = (vec3(1.0) * core * 2.4 + hot_col * core * 1.2 + mid_col * rim * 0.6) * flick_v * power * fx_gain;
		col *= 1.0 - smoothstep(0.85, 1.0, age);
		alpha = clamp(max(max(col.r, col.g), col.b) * 0.85, 0.0, 0.9);
	}
	// Keep the hull visible through the short ordnance body, as with the previous hit bake.
	if (impact_star) {
		alpha *= mix(0.28, 0.24, smoothstep(0.0, 1.0 / 60.0, t));
		col *= min(1.0, 1.0 / max(dot(col, vec3(0.2126, 0.7152, 0.0722)), 0.001));
	} else if (impact_tight) {
		alpha *= mix(0.66, 0.22, smoothstep(0.0, 1.0 / 60.0, t));
		col = min(col, vec3(1.0));
	}
	ALBEDO = col;
	ALPHA = clamp(alpha, 0.0, 1.0);
}
"""


static func _mode(faction: String, death: bool) -> float:
	match LOOK.of(faction).get("death", {}).get("style", ""):
		"shatter": return GLASS
		"peel": return GUTTER
		"arc": return GUTTER if death else FLAME
	return FLAME


static func _seed(p: Vector3) -> float:
	return fposmod(p.dot(Vector3(0.1731, 0.3713, 0.2271)) * 7.13, 1.0)


# issue 2419 r4: fx.warmup draws this material under the loading cover.
static func warm_mats(fx) -> Array:
	var m := _material(fx)
	m.set_shader_parameter("born", fx.now)
	m.set_shader_parameter("intensity", 0.01)
	return [m] + RUPTURE.warm_mats(fx, ["tissue_tear"])


# Issue 3019 run 4: the tear at the split is a spill of broken tissue chunks out of the gap, not one flat strand card.
# Run 3's card (the tear bake's parallel strands bridged across both faces) read as a rigid pink comb (Neon look r3).
static func rupture_tear(fx, look: Dictionary, p: Vector3, axis: Vector3, length: float, at: float,
		a: Node3D = null, a_local := Vector3.ZERO, b: Node3D = null, b_local := Vector3.ZERO) -> void:
	var split := is_instance_valid(a) and is_instance_valid(b)
	var along := axis.normalized() if not axis.is_zero_approx() else Vector3.UP
	var across := along.cross(Vector3.UP if absf(along.y) < 0.9 else Vector3.RIGHT).normalized()
	var over := along.cross(across).normalized()
	var count := (5 if split else 3) if fx.quality != "low" else 2
	for i in count:
		var ang := TAU * (float(i) + 0.37 * sin(float(i) * 2.3 + p.x)) / float(count)
		var out := (across * cos(ang) + over * sin(ang) + along * (0.35 * sin(float(i) * 1.9 + p.z))).normalized()
		var piece := length * (0.075 + 0.03 * fposmod(float(i) * 0.618 + p.y, 1.0))
		RUPTURE.chitin(fx, look.tissue, p + out * length * 0.05, out, piece, at + i * 0.012, (0.82 if split else 0.40)
			+ 0.08 * float(i % 3), out * length * (0.55 + 0.25 * float(i % 2)), null, "tear")



static func _material(fx) -> ShaderMaterial:
	return fx.mat(CORE_BODY, 1, "", "mat core body (layer split)")


# One body picture. Record its origin in the hit or moving wreck's frame.
static func _body(fx, src, p: Vector3, at: float, life: float, world: float, floor_px: float, node_name: String, mode: float, push: Vector3,
		hot: Color, mid: Color, soot: float, soft: bool, power: float, frame = null, velocity := Vector3.ZERO,
		anchor: Node3D = null) -> MeshInstance3D:
	var mi: MeshInstance3D
	if is_instance_valid(anchor) and anchor.is_inside_tree():
		mi = MeshInstance3D.new()
		mi.name = node_name
		mi.mesh = fx.pictures().quad
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.material_override = _material(fx)
		anchor.add_child(mi)
		fx.later(at + life + 0.1, fx.free_effect.bind(weakref(mi)))
	else:
		mi = fx.picture("core_body", func() -> ShaderMaterial: return _material(fx), node_name)
		fx.later(at + life + 0.1, fx.free_picture.bind(weakref(mi), int(mi.get_meta("pic_gen"))))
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
	m.set_shader_parameter("seed", fposmod(_seed(p), 1.0))
	m.set_shader_parameter("soot", soot)
	m.set_shader_parameter("punch", 1.0)
	m.set_shader_parameter("velocity", velocity)
	m.set_shader_parameter("push_dir", push.normalized() if push.length() > 0.01 else Vector3.UP)
	m.set_shader_parameter("hot_col", Vector3(hot.r, hot.g, hot.b))
	m.set_shader_parameter("mid_col", Vector3(mid.r, mid.g, mid.b))
	var metal: bool = mode == FLAME and src != null and WEAP._metal_hit(src.faction)
	m.set_shader_parameter("metal_fire", metal)
	if metal:
		m.set_shader_parameter("metal_fire_ramp", PILOT.fire_ramp(hot, mid, mid))
	var warm := mid.r > mid.b
	var ember := Color(mid.r * 0.45, mid.g * 0.22, mid.b * 0.30) if (mode == FLAME and warm) else mid * 0.35
	m.set_shader_parameter("ember_col", Vector3(ember.r, ember.g, ember.b))
	mi.global_position = p
	if is_instance_valid(src): fx.record_spawn(src, p, false, frame)
	return mi


# Size the painted flash, not the empty card around it. About 32 percent of
# the crop is bright at the peak. At camera 60 this matches the old cruiser
# core's target width before bloom, then grows by hull tier and flagship status.
static func sunward_scale(tier: String, flagship: bool, chain: float) -> Vector3:
	var row: Vector3 = {
		"small": Vector3(0.53, 0.44, 0.14), "destroyer": Vector3(0.66, 0.48, 0.16),
		"cruiser": Vector3(1.0, 0.58, 0.19), "capital": Vector3(1.23, 0.64, 0.21),
	}[tier]
	if flagship: row = Vector3(maxf(row.x * 1.16, 1.40), 0.68, 0.23)
	var cruiser_card := float(DEATH.CORE_FLASH_PX["cruiser"]) * (60.0 / 170.0) / 0.32
	if chain < 0.5: return Vector3(cruiser_card * row.x * chain, 0.30, 0.13)
	return Vector3(cruiser_card * row.x * chain, row.y * lerpf(0.84, 1.0, chain), row.z)


static func sunward_split_growth(tier: String) -> float:
	return {"small": 1.25, "destroyer": 1.40, "cruiser": 1.70, "capital": 1.85}[tier]


# Issue 2966 r10/r11: true draws a wreck secondary's flash card and fireball hot as before (a probe's before picture only).
static var wreck_secondary_hot := false


static func sunward_chain_blast(fx, s, p: Vector3, n: Vector3, frame, tier: String, chain: float, tint: Color, tell: bool) -> bool:
	if PILOT.bindings(PILOT.HIT, "flash").is_empty() or PILOT.bindings(PILOT.HIT, "core").is_empty(): return false
	var size := sunward_scale(tier, s.flagship, chain)
	var width := size.x * DEATH.STAGING_UNITS_PER_PIXEL
	if tell:
		width = minf(width, float(s.hull.L) * 0.18)
	# Same booking envelope as the gun. One decision for the flash, baked hot
	# core and fireball together. Only the split can use the hero slot.
	var bright := sunward_flash_ok(fx, p, size.x, size.z, false, width)
	# Issue 2966 r10 (Neon look r9: a 255-white orb on the stern nozzle at split + 2.0 s). Traced on a headless replay of
	# the pilot row: the still lands 0.003 s after a wreck secondary ignites there (fx_death.gd _secondary_on, the only
	# caller with tell off). Drawn bright, its fireball at intensity 3.8 sat on the 4.2 flash card and both clipped to a
	# white ball, and its 7.0 light flooded the open stern rooms. A secondary keeps its flash (route B, RULEBOOK 6.3:
	# booked and drawn bright for its 0.13 s, so staging and the comfort counter are unchanged), but its fireball burns
	# in the calm lane (intensity 1: orange fire, then gas, R529) under the 2.0 light, so no white ball holds on a wreck.
	var hot_fire := bright and (tell or wreck_secondary_hot)
	# Issue 2966 r11 (Neon look r10: the orb held, 10,104 px over 220 at split + 2.0 s, and grew a new one on split_aft
	# c60): run 10 calmed only the fireball. The pilot still lands 0.003 s after the secondary ignites, when the bright
	# flash card (intensity 4.2, the full booked width) is at its peak: a flat milky disc clipped by the deck behind it.
	# A wreck secondary's flash card now draws in the calm lane as well (intensity 1, soft_flash). The flash is still
	# booked bright above, so staging and the comfort counter are unchanged; only its picture is calm on a wreck.
	var flash_life := size.z if bright else (0.24 if tell else 0.48)
	PILOT.impact_blast(fx, s, p, n, fx.now, width, size.x, flash_life, not hot_fire, false, frame, null, true)
	var fire_share := 0.70 if tell else PILOT.IMPACT_FIRE_SHARE
	PILOT.death_fireball(fx, s, p, n, width * fire_share, size.x * fire_share,
		not hot_fire, frame, null, Vector3.ZERO, 0.16 if tell else size.y)
	if tell and fx.quality != "low":
		PILOT.draw(fx, PILOT.HIT, "sparks", p, n, fx.now, width, 0.20, 0.85, 0.0, not bright, s,
			null, Vector3.ZERO, frame, true, true)
	var power := (1.8 if bright else 0.85) if tell else (7.0 if hot_fire else 2.0)
	fx.light(p, fx.now, flash_life, power, tint, 0 if hot_fire or (tell and bright) else 3,
		DEATH.CORE_LIGHT_REACH[tier] * chain, bright)
	return true


static func sunward_flash_ok(fx, p: Vector3, px: float, life: float, hero: bool, width := 0.0) -> bool:
	var booked_px := px / WEAP.BURST_PX_K
	var world := width if width > 0.0 else px * DEATH.STAGING_UNITS_PER_PIXEL
	return fx.flash_at(p, fx.now, world / WEAP.BURST_PX_K, booked_px, life, false, hero)


# Kept for the authored pilot bench. Runtime deaths use the same fallback.
static func big_core(fx, src, p: Vector3, frame, tier: String, n: Vector3, _wreck: Node3D = null) -> void:
	death_body(fx, src, p, n, fx.now, tier, fx.reduce_flashing, frame)


static func death_pixels(tier: String) -> float:
	return HEAVY_HIT_PX * float(DEATH_SCALE[tier])


# Deaths and follow-on pops size the same hit core. A cruiser and capital
# clear the largest heavy-hit floor, even when the beat uses the calm lane.
static func death_body(fx, src, p: Vector3, n: Vector3, at: float, tier: String,
		soft: bool, frame = null, beat := 1.0, duration := DEATH_LIFE, faction := LOOK.FALLBACK) -> void:
	if (src.faction if src != null else faction) == "chorus": return  # Tissue ruptures, it does not burn.
	var scale := float(DEATH_SCALE[tier]) * beat
	var px := death_pixels(tier) * beat
	var vel: Vector3 = src.get_meta("death_velocity", Vector3.ZERO) * 0.5 if src != null else Vector3.ZERO
	# The authored Glasswright split is stored light, not a competing fire or gas source.
	if beat == 1.0 and duration == DEATH_LIFE and PILOT.death_key(src) == PILOT.GLASS:
		if PILOT.draw(fx, PILOT.GLASS, "core", p, n, at, src.hull.L * 0.72, 0.65,
				2.1, 38.0, soft, src, null, vel, frame, true) != null: return
	hit_body(fx, src, p, n, at, duration, px, soft, 1.0 if soft else 3.8,
		Color.WHITE, false, 0.0, frame, "", scale, vel, faction, tier, beat)


# The fire body of a staged hit (torpedo, shell), in place of the baked impact picture: the same pool name
# (fx_staged_body), clock, size and intensity values, so the hit recipe checks read it the same way.
static func hit_body(fx, src, centre: Vector3, n: Vector3, at: float, duration: float, body_px: float, soft: bool, power: float,
		_contact: Color, energy: bool, flash_px := 0.0, frame = null, hit_profile := "",
		death_scale := 0.0, velocity := Vector3.ZERO, fallback_faction := LOOK.FALLBACK, death_tier := "", death_beat := 0.0,
		anchor: Node3D = null) -> void:
	var faction: String = src.faction if src != null else fallback_faction
	var mode := _mode(faction, death_scale > 0.0)
	# r4 (Neon on issue 2443): an Eclipse hull hit keeps its body (hit_recipe_check expects one for deathless) but in its own
	# guttering violet-white core, never flame (Eclipse never-list, deaths_and_hits.md)
	var mid := LOOK.core(faction)
	var hot := mid.lerp(Color.WHITE, 0.58)
	var soot := 0.0  # Gas belongs to the shared plume, never the core card.
	var life: float = minf(duration, 0.66)
	if energy: life = minf(duration, 0.36)
	# The former staged bake used the full rung. Keep the optional core's trim on its original route.
	var layered := death_scale == 0.0 and hit_profile.is_empty()
	var world: float = body_px * DEATH.STAGING_UNITS_PER_PIXEL * (1.1 if layered else 1.0)
	if src != null and layered: world = minf(world, float(src.hull.L) * 0.42)
	# r4 (Neon on issue 2443): the body stays inside the footprint its parent flash booked with fx.flash_at
	var booked: float = flash_px * DEATH.STAGING_UNITS_PER_PIXEL if flash_px > 0.0 else INF
	world = minf(world, booked)
	if src != null and death_scale > 0.0:
		world = minf(world, float(src.hull.L) * DEATH_BODY_MAX_L * clampf(death_beat if death_beat > 0.0 else 1.0, 0.0, 1.0))
		# the hull cap is applied again in the shader, after the pixel floor (max_extent below)
	var hull_cap := 0.0
	if src != null and death_scale > 0.0:
		hull_cap = float(src.hull.L) * DEATH_BODY_MAX_L * clampf(death_beat if death_beat > 0.0 else 1.0, 0.0, 1.0)
	var mi := _body(fx, src, centre, at, life, world, body_px * (0.8 if layered else 1.0), "fx_death_core" if death_scale > 0.0 else "fx_staged_body", mode, n, hot, mid, soot, soft, power, frame, velocity, anchor)
	if death_scale > 0.0:
		mi.set_meta("death_core_tier", death_tier)
		mi.set_meta("death_core_beat", death_beat)
	# the checks read the clock and power the baked body would have had. The punch (below) only brightens a booked, bright
	# hit: a soft or refused one runs calm in the shader, where punch has no effect
	var m := mi.material_override as ShaderMaterial
	m.set_shader_parameter("max_extent", hull_cap)   # pooled cards: a hit or stray death resets it to no cap
	m.set_shader_parameter("lifetime", duration if duration <= 0.70 else life)
	m.set_shader_parameter("impact_star", hit_profile == "star")
	m.set_shader_parameter("impact_tight", hit_profile == "tight")
	# follow-up r3: a heavy (non-energy) hit's body lands harder: brighter at full heat and a little larger, still inside
	# the flame cap (the clock and the checked intensity are unchanged)
	if not energy and mode == FLAME and layered:
		m.set_shader_parameter("punch", 1.7)
		m.set_shader_parameter("extent", minf(world * 1.25, booked))
