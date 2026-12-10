extends RefCounted

const PILOT := preload("res://fx/layers/pilot.gd")
const RUPTURE := preload("res://fx/layers/rupture.gd")
# Issue 2419 / Issue 3303 (RULEBOOK 6.9a, R492): the CORE layer (the fireball or hot core glow after the flash).
#
# Every hit and death core draws an authored Blender 4x4 flipbook (CORE_FLIPBOOK below, sampling baked atlas,
# optical-flow motion and thickness maps) on the shared picture pool (fx.picture). No procedural noise ball or
# Voronoi orb remains. Faction colours come solely from damage_glow in faction_looks.json (R546), graded on the
# baked heat and coverage. Glasswrights use the authored lw_core_glasswright_death bake (no flame); Eclipse uses
# the authored core_eclipse collapsing void-core bake (no flame); Hullbreakers use core_hullbreaker; wing deaths
# use core_wing; station falls use core_station; Sunward and default hits use lw_core_sunward_heavy_hit; Meridian
# deaths use the on-disk death/{small,cruiser,capital}/flash_* flipbook until PR 3204 lands its Option B atlases.
# The Chorus and acid melts get nothing. Its own random seed (a hash of the point), so it never moves fx.rng.
# Reduce flashing: lower peak, slower rise (live through fx_calm, and at spawn).

const SH := preload("res://fx/fx_shaders.gd")
const DEATH := preload("res://fx/fx_death.gd")
const WEAP := preload("res://fx/fx_weapons.gd")
const LOOK := preload("res://fx/faction_look.gd")
const MERIDIAN := preload("res://fx/layers/meridian.gd")

const FLAME := 0.0
const GLASS := 1.0
const GUTTER := 2.0

const DEATH_LIFE := 0.66        # flame cap 0.70
const HEAT_HOLD := 0.20         # full heat cap 0.25
# The 140 px reference is the existing heavy torpedo staging read.
const HEAVY_HIT_PX := 140.0
const DEATH_SCALE := {"wing": 0.22, "small": 0.78, "destroyer": 1.05, "cruiser": 1.95, "capital": 2.8}
# Issue 3064 run 2 (Neon look r1, cohesion fix (a)): a death core card is at most this share of the dying hull's length
# (times the beat for a follow-on pop).
const DEATH_BODY_MAX_L := 0.5

# Authored Blender 4x4 flipbooks used by the shared core layer.
# Each entry: prefix (relative to res://fx/atlases/, without _<channel>.png), cell crop rect, active [first, last] cells,
# and grade Vector2(heat_scale, alpha_scale) normalizing optical-depth heat and coverage across bake families.
const CORE_ATLASES := {
	"sunward_hit": {
		"prefix": "layer_pilots/lw_core_sunward_heavy_hit/lw_core_sunward_heavy_hit",
		"rect": Vector4(0.38, 0.38, 0.35, 0.35),
		"frames": Vector2(1.0, 5.0),
		"grade": Vector2(2.2, 1.50),
	},
	"glasswright": {
		"prefix": "layer_pilots/lw_core_glasswright_death/lw_core_glasswright_death",
		"rect": Vector4(0.36, 0.34, 0.31, 0.31),
		"frames": Vector2(1.0, 4.0),
		"grade": Vector2(2.1, 1.45),
	},
	"core_hullbreaker": {
		"prefix": "cores/core_hullbreaker/core_hullbreaker",
		"rect": Vector4(0.0, 0.0, 1.0, 1.0),
		"frames": Vector2(0.0, 15.0),
		"grade": Vector2(1.0, 1.0),
	},
	"core_eclipse": {
		"prefix": "cores/core_eclipse/core_eclipse",
		"rect": Vector4(0.0, 0.0, 1.0, 1.0),
		"frames": Vector2(0.0, 15.0),
		"grade": Vector2(1.0, 1.0),
	},
	"core_wing": {
		"prefix": "cores/core_wing/core_wing",
		"rect": Vector4(0.0, 0.0, 1.0, 1.0),
		"frames": Vector2(0.0, 15.0),
		"grade": Vector2(1.15, 1.0),
	},
	"core_station": {
		"prefix": "cores/core_station/core_station",
		"rect": Vector4(0.0, 0.0, 1.0, 1.0),
		"frames": Vector2(0.0, 15.0),
		"grade": Vector2(0.92, 0.95),
	},
	# Meridian uses volumetric billowing cells 6..14 of death/*/cool (never the circular ring in flash cells 0..3)
	# until PR 3204 lands its Option B Meridian atlases.
	"meridian_small": {
		"prefix": "death/small/cool",
		"rect": Vector4(0.37, 0.37, 0.26, 0.26),
		"frames": Vector2(6.0, 14.0),
		"grade": Vector2(2.6, 1.50),
	},
	"meridian_cruiser": {
		"prefix": "death/cruiser/cool",
		"rect": Vector4(0.37, 0.37, 0.26, 0.26),
		"frames": Vector2(6.0, 14.0),
		"grade": Vector2(2.6, 1.50),
	},
	"meridian_capital": {
		"prefix": "death/capital/cool",
		"rect": Vector4(0.37, 0.37, 0.26, 0.26),
		"frames": Vector2(6.0, 14.0),
		"grade": Vector2(2.6, 1.50),
	},
	# Issue 3376 (RULEBOOK 6.9a): authored Blender flipbooks replacing code-drawn arcs, cables, implosion dots,
	# and supplying dedicated per-faction flash cards.
	"death_arc": {
		"prefix": "cores/death_arc/death_arc",
		"rect": Vector4(0.0, 0.0, 1.0, 1.0),
		"frames": Vector2(0.0, 15.0),
		"grade": Vector2(1.25, 1.0),
	},
	"death_cable": {
		"prefix": "cores/death_cable/death_cable",
		"rect": Vector4(0.0, 0.0, 1.0, 1.0),
		"frames": Vector2(0.0, 15.0),
		"grade": Vector2(1.15, 1.0),
	},
	"death_implode": {
		"prefix": "cores/death_implode/death_implode",
		"rect": Vector4(0.0, 0.0, 1.0, 1.0),
		"frames": Vector2(0.0, 15.0),
		"grade": Vector2(1.20, 1.0),
	},
	"flash_burst": {
		"prefix": "cores/flash_burst/flash_burst",
		"rect": Vector4(0.0, 0.0, 1.0, 1.0),
		"frames": Vector2(0.0, 13.0),
		"grade": Vector2(1.30, 1.0),
	},
	"flash_prism": {
		"prefix": "cores/flash_prism/flash_prism",
		"rect": Vector4(0.0, 0.0, 1.0, 1.0),
		"frames": Vector2(0.0, 13.0),
		"grade": Vector2(1.30, 1.0),
	},
}

const SOOT_MAP_KINDS := ["core_hullbreaker", "core_wing", "core_station", "core_eclipse", "death_implode"]

const CORE_FLIPBOOK := """
shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, shadows_disabled, fog_disabled, blend_mix;
""" + SH.COMMON + PILOT.METAL_FIRE_GRADE + """
uniform sampler2D atlas : source_color, filter_linear, repeat_disable;
uniform sampler2D motion : filter_linear, repeat_disable;
uniform sampler2D thickness : filter_linear, repeat_disable;
#ifndef COMPAT
uniform sampler2D core_depth : hint_depth_texture, filter_nearest;
#endif
uniform float born = 0.0;
uniform float lifetime = 0.66;
uniform float heat_hold = 0.20;
uniform float extent = 1.0;
uniform float min_pixels = 0.0;
uniform float max_extent = 0.0;   // issue 3064 run 3: a death core's hull cap, which the pixel floor cannot pass (0: none)
uniform float intensity = 3.8;
uniform float punch = 1.0;        // extra peak and size while at full heat (heavy hits)
uniform float calm_intensity = 1.0;
uniform float soft_flash = 0.0;
uniform bool impact_star = false;
uniform bool impact_tight = false;
uniform float mode = 0.0;
uniform bool metal_fire = false;
uniform float seed = 0.0;
uniform float soot = 0.0;
uniform bool has_soot_map = false;
uniform bool is_flash_card = false;
uniform bool is_soot_card = false;
uniform float flip_life = 0.0;
uniform vec3 velocity = vec3(0.0);
uniform vec3 push_dir = vec3(0.0, 1.0, 0.0);
uniform vec3 span_axis = vec3(0.0);
uniform float span_width = 0.0;
uniform vec3 hot_col = vec3(0.0);
uniform vec3 mid_col = vec3(0.0);
uniform vec3 ember_col = vec3(0.0);
uniform vec3 soot_col = vec3(0.05, 0.045, 0.042);
uniform vec3 accent_col = vec3(1.0, 0.96, 0.88);
uniform vec4 atlas_rect = vec4(0.0, 0.0, 1.0, 1.0);
uniform vec2 frame_range = vec2(0.0, 15.0);
uniform vec2 atlas_grade = vec2(1.0, 1.0);
varying float elapsed;
varying float particle_depth;

vec2 cell_uv(vec2 uv, float frame) {
	return (vec2(mod(frame, 4.0), floor(frame / 4.0)) + clamp(uv, vec2(0.001), vec2(0.999))) / 4.0;
}

vec3 ramp(float h, float calm) {
	vec3 c = mix(ember_col * 0.22, ember_col * 0.85, smoothstep(0.0, 0.28, h));
	c = mix(c, mid_col, smoothstep(0.24, 0.62, h));
	c = mix(c, hot_col, smoothstep(0.58, 0.88, h));
	c = mix(c, vec3(1.0, 0.96, 0.88), smoothstep(0.86, 1.05, h) * (1.0 - 0.55 * calm));
	return c;
}

// AgX-calibrated orange/crimson flame shaper for the mid-heat body only: keeps linear red in 0.65..1.05 with green
// at 0.18..0.28 of red and blue near zero so broad fire lobes read as vivid fiery orange under AgX instead of matte
// cream. The yellow-gold inner zone and white-hot center bypass this cap so every core spans white -> yellow -> orange
// -> deep red -> dark soot (issue 3376).
vec3 flame_grade(vec3 base_col, float cap) {
	float m = max(base_col.r, 0.0001);
	float g_ratio = clamp(base_col.g / m, 0.0, 1.0);
	float b_ratio = clamp(base_col.b / m, 0.0, 1.0);
	vec3 v = m * vec3(1.0, pow(g_ratio, 1.85), pow(b_ratio, 3.0));
	float knee = min(0.82, cap);
	float r = m <= knee ? m : knee + (cap - knee) * tanh((m - knee) / max(cap - knee, 0.0001));
	return v * (r / m);
}

void vertex() {
	elapsed = scene_t - born;
	vec3 centre = MODEL_MATRIX[3].xyz + velocity * max(elapsed, 0.0);
	vec3 view_c = (VIEW_MATRIX * vec4(centre, 1.0)).xyz;
	// Keep slight depth clearance on the struck plate without hiding behind the hull.
	view_c.z += min(extent * 0.04, 0.30);
	particle_depth = -view_c.z;
	if (dot(span_axis, span_axis) > 0.0001) {
		// Pin an authored arc or tether flipbook cleanly from endpoint a to endpoint b with no overshoot floor.
		vec3 sv = (VIEW_MATRIX * vec4(span_axis, 0.0)).xyz;
		float vis = max(length(sv.xy), 0.0001);
		vec2 along = sv.xy / vis;
		vec2 across = vec2(-along.y, along.x);
		float w = max(span_width, px_world(min_pixels, max(-view_c.z, 0.01), PROJECTION_MATRIX));
		vec2 off = along * (VERTEX.y * extent * max(vis, 0.35)) + across * (VERTEX.x * w);
		POSITION = PROJECTION_MATRIX * vec4(view_c + vec3(off, sv.z * VERTEX.y * extent), 1.0);
	} else {
		float size = max(extent, px_world(min_pixels, -view_c.z, PROJECTION_MATRIX));
		if (max_extent > 0.0) { size = min(size, max_extent); }
		float sp = seed * 6.2831853;
		vec2 local = vec2(VERTEX.x * cos(sp) - VERTEX.y * sin(sp), VERTEX.x * sin(sp) + VERTEX.y * cos(sp));
		POSITION = PROJECTION_MATRIX * vec4(view_c + vec3(local * size, 0.0), 1.0);
	}
}

void fragment() {
	float t = elapsed;
	float age = t / max(lifetime, 0.001);
	if (age < 0.0 || age >= 1.0) { discard; }
	float calm = max(soft_flash, step(0.001, calm_intensity) * fx_calm);
	float power = mix(intensity, min(intensity, calm_intensity), calm) / 3.8;
	float pk = mix(punch, 1.0, calm);

	// Advance smoothly across the authored bake's active cells.
	// When flip_life > 0 (separate soot mantle card), keep flipbook playback locked to the core card's frame timing
	// so the dark mantle never slides off the fire shape, then hold the final expanded smoke cell while fading out.
	float f_life = flip_life > 0.0 ? flip_life : lifetime;
	float flip_age = clamp(t / max(f_life, 0.001), 0.0, 1.0);
	float play_age = mix(flip_age, max(0.0, (flip_age - 0.35) / 0.65), calm * 0.45);
	float frame = mix(frame_range.x, frame_range.y, clamp(play_age, 0.0, 1.0));
	float a = floor(frame);
	float b = min(a + 1.0, frame_range.y);
	float blend = fract(frame);
	vec2 uv = atlas_rect.xy + UV * atlas_rect.zw;
	vec2 fa = (texture(motion, cell_uv(uv, a)).rg - 0.5) * 0.25;
	vec2 fb = (texture(motion, cell_uv(uv, b)).ba - 0.5) * 0.25;
	vec2 ua = cell_uv(uv - fa * blend, a);
	vec2 ub = cell_uv(uv - fb * (1.0 - blend), b);
	vec4 gas = mix(texture(atlas, ua), texture(atlas, ub), blend);
	vec3 thick = mix(texture(thickness, ua).rgb, texture(thickness, ub).rgb, blend);
	// Separate volumetric heat (thick.b) from cool soot/obsidian mantle (thick.g) on two-pass bakes.
	float raw_fire = clamp(thick.b * atlas_grade.x, 0.0, 1.0);
	float baked_heat = has_soot_map
		? clamp(raw_fire * (0.76 + 0.24 * thick.r), 0.0, 1.0)
		: clamp((thick.r * 0.66 + thick.b * gas.a * 0.34) * atlas_grade.x, 0.0, 1.0);
	float soot_mask = has_soot_map
		? clamp(thick.g * atlas_grade.y, 0.0, 1.0)
		: clamp(gas.a * (1.0 - smoothstep(0.18, 0.62, baked_heat)), 0.0, 1.0);

	// Volumetric relief from baked optical thickness gradient.
	vec2 e = vec2(1.0 / float(textureSize(thickness, 0).x), 0.0);
	float dx = texture(thickness, ua + e.xy).r - texture(thickness, ua - e.xy).r;
	float dy = texture(thickness, ua + e.yx).r - texture(thickness, ua - e.yx).r;
	vec3 normal = normalize(vec3(-dx * 18.0, dy * 18.0, 0.55));
	vec3 sun = normalize((VIEW_MATRIX * vec4(0.45, 0.70, 0.55, 0.0)).xyz);
	float lit = 0.42 + 0.58 * max(dot(normal, sun), 0.0);

	// R529: full heat capped at heat_hold (<= 0.25 s), then fast cooling and snuff-out (<= 0.70 s).
	float H = t < heat_hold ? 1.0 : exp(-(t - heat_hold) / max((lifetime - heat_hold) * 0.38, 0.01));
	float peak_env = (1.0 - smoothstep(heat_hold * 0.75, heat_hold * 1.65, t)) * (1.0 - calm);
	float fade = 1.0 - smoothstep(0.68, 1.0, age);
	float soft_env = mix(1.0, sin(age * 3.14159265), calm);
	float cov = pow(clamp(gas.a * atlas_grade.y, 0.0, 1.0), 1.15);
	float depth_soft = 1.0;
#ifndef COMPAT
	float z = texture(core_depth, SCREEN_UV).r;
	vec4 hit = INV_PROJECTION_MATRIX * vec4(SCREEN_UV * 2.0 - 1.0, z, 1.0);
	depth_soft = clamp((-hit.z / hit.w - particle_depth) / max(extent * 0.02, 0.04), 0.0, 1.0);
#endif

	vec3 col = vec3(0.0);
	float alpha = 0.0;
	if (is_flash_card) {
		// Dedicated 2-to-5-frame authored flash card: real-fire factions peak white-hot, Glasswright peaks pure stored
		// white light with prism rays, and non-fire GUTTER factions (Meridian, Eclipse) peak at the top of their own palette.
		float fl_h = clamp(baked_heat * (1.0 - smoothstep(0.35, 1.0, age)), 0.0, 1.0);
		vec3 ray_tint = mix(mid_col, accent_col, 0.65);
		vec3 peak_col = vec3(5.4, 4.95, 4.2) * mix(1.0, 0.32, calm);
		if (mode >= 0.5 && mode < 1.5) {
			vec2 fc = UV - 0.5;
			float fang = atan(fc.y, fc.x);
			float frad = length(fc);
			vec3 prism = 0.50 + 0.50 * cos(fang * 3.0 + frad * 8.5 + vec3(0.0, 2.094, 4.189));
			prism = pow(clamp(prism, 0.0, 1.0), vec3(1.35)) * 2.2;
			ray_tint = mix(vec3(0.65, 0.92, 1.15), prism, 0.72);
			peak_col = vec3(4.6, 4.9, 5.2) * mix(1.0, 0.35, calm);
		} else if (mode >= 1.5) {
			peak_col = mix(accent_col, hot_col, 0.55) * 2.35 * mix(1.0, 0.42, calm);
		}
		vec3 fl_col = mix(ray_tint * 1.75, peak_col, smoothstep(0.32, 0.82, fl_h));
		col = fl_col * power * fx_gain;
		alpha = pow(clamp(gas.a * atlas_grade.y, 0.0, 1.0), 0.95) * smoothstep(0.02, 0.16, fl_h) * (1.0 - smoothstep(0.45, 1.0, age)) * depth_soft * soft_env;
	} else if (is_soot_card) {
		// Dedicated separate authored smoke/soot/obsidian mantle layer (issue 3376 run 2 & run 3):
		// sorted behind the hot core (render_priority 0) so the core picture stays soot 0.0 while
		// smoky and void deaths keep their dark faction-tinted volumetric mantle in step with the core,
		// with pure smoke colour and zero fire ember glow.
		if (mode >= 1.5) {
			float void_w = clamp(soot, 0.0, 1.0) * (has_soot_map ? 0.96 : 0.65);
			float void_env = smoothstep(0.02, 0.14, flip_age) * (1.0 - smoothstep(0.68, 1.0, age));
			float void_a = void_w * soot_mask * cov * void_env;
			col = soot_col * mix(0.22, 0.95, lit) * fx_gain;
			alpha = void_a * depth_soft * soft_env;
		} else {
			float soot_env = smoothstep(0.04, 0.22, flip_age) * (1.0 - smoothstep(0.68, 1.0, age));
			float soot_a = clamp(soot, 0.0, 1.0) * soot_mask * cov * soot_env * 0.78;
			col = soot_col * mix(0.28, 1.45, lit * lit) * fx_gain;
			alpha = soot_a * depth_soft * soft_env;
		}
	} else if (mode < 0.5) {
		// FLAME (issue 3376): full 5-stop AgX thermal curve:
		//   dark faction soot -> deep crimson ember -> rich AgX orange -> incandescent yellow-gold -> white-hot center.
		float heat = clamp(pow(baked_heat, 0.82) * H * mix(0.76, 1.18, lit), 0.0, 1.0);
		float pk_t = t < heat_hold ? pk : mix(pk, 1.0, smoothstep(heat_hold, heat_hold + 0.14, t));
		// Stop 1: deep crimson ember (faction rim / ember_col).
		vec3 deep_red = flame_grade(ember_col * (0.48 + 0.90 * smoothstep(0.05, 0.34, heat)) * power * fx_gain, mix(0.62, 0.38, calm));
		// Stop 2: rich saturated AgX orange body (linear R 0.65..1.05, G 0.18..0.28 of R, B ~ 0).
		float body_gain = (0.72 + 1.05 * smoothstep(0.24, 0.68, heat)) * power * pk_t;
		vec3 raw_orange = metal_fire ? metal_fire_color(0.28 + 0.44 * heat, body_gain) : ramp(0.28 + 0.44 * heat, calm) * body_gain * fx_gain;
		vec3 orange = flame_grade(raw_orange, mix(1.06, 0.58, calm));
		// Stop 3: incandescent faction-warm inner zone (bypasses flame_grade green crush; scales green with mid_col so
		// Sunward peaks bright solar yellow-gold while Hullbreaker runs hotter amber-orange-red toward rust/soot).
		float mid_m = max(max(mid_col.r, max(mid_col.g, mid_col.b)), 0.001);
		vec3 mid_hue = clamp(mid_col / mid_m, 0.0, 1.0);
		float g_warm = clamp(mid_hue.g / 0.50, 0.58, 1.12);
		vec3 yellow_gold = mix(vec3(2.15, 0.96 * g_warm, 0.09), vec3(2.85, 1.68 * g_warm, 0.22), smoothstep(0.58, 0.86, heat))
			* mix(1.0, 0.42, calm) * power * pk_t * fx_gain;
		// Stop 4: blinding near-white center while t < heat_hold (uncapped past AgX knee!).
		vec3 white_hot = mix(hot_col * 3.6, vec3(5.4, 4.95, 4.2), 0.65) * power * pk_t * fx_gain;

		vec3 fire_col = mix(deep_red, orange, smoothstep(0.18, 0.42, heat));
		fire_col = mix(fire_col, yellow_gold, smoothstep(0.52, 0.78, heat) * (1.0 - 0.55 * calm));
		float heart_m = smoothstep(0.76, 0.96, baked_heat * H) * peak_env;
		fire_col = mix(fire_col, white_hot, heart_m);

		float fire_a = cov * smoothstep(0.03, 0.22, heat) * mix(0.32, 0.95, smoothstep(0.08, 0.62, heat)) * (1.0 - smoothstep(0.56, 0.94, age));
		// Stop 0: separate dark faction-tinted soot mantle rising around and outliving the cooling flame.
		float soot_env = smoothstep(0.04, 0.22, age) * (1.0 - smoothstep(0.68, 1.0, age));
		float soot_a = clamp(soot, 0.0, 1.0) * soot_mask * cov * soot_env * 0.78;
		vec3 soot_lit = soot_col * mix(0.28, 1.45, lit * lit) * fx_gain;
		// Faint ember underglow where soot hugs hot ridges, never muddy grey-orange wash.
		soot_lit += deep_red * smoothstep(0.16, 0.36, heat) * 0.28;

		float cover = fire_a + soot_a * (1.0 - fire_a);
		float fire_w = min(fire_a * 1.85, 1.0);
		col = (fire_col * fire_w + soot_lit * soot_a * (1.0 - fire_w)) / max(fire_w + soot_a * (1.0 - fire_w), 0.0001);
		alpha = cover * depth_soft * soft_env;
	} else if (mode < 1.5) {
		// GLASS (issue 3376): pure white stored-light core -> crisp faceted ice-diamond -> vivid rainbow dispersion rays
		// (zero pale grey-teal smoke fog).
		vec2 c = UV - 0.5;
		float ang = atan(c.y, c.x);
		float rad = length(c);
		vec3 bow = 0.50 + 0.50 * cos(ang * 3.0 + rad * 9.0 + vec3(0.0, 2.094, 4.189));
		bow = pow(clamp(bow, 0.0, 1.0), vec3(1.4)) * 2.4;
		float g_heat = clamp(baked_heat * mix(0.45, 1.0, H) * mix(0.80, 1.18, lit), 0.0, 1.0);
		float fringe = smoothstep(0.06, 0.44, g_heat) * (1.0 - smoothstep(0.62, 0.92, g_heat));
		vec3 crystal_edge = vec3(0.22, 0.52, 0.95) * (0.45 + 0.85 * g_heat);
		vec3 diamond_mid = vec3(1.65, 2.15, 2.55);
		vec3 pure_white = vec3(5.2, 5.4, 5.6) * mix(1.0, 0.35, calm);
		vec3 gcol = mix(crystal_edge, diamond_mid, smoothstep(0.30, 0.68, g_heat));
		gcol += bow * fringe * 1.15;
		gcol = mix(gcol, pure_white, smoothstep(0.70, 0.94, g_heat) * (0.35 + 0.65 * peak_env));
		col = gcol * power * fx_gain;
		alpha = smoothstep(0.06, 0.30, gas.a * atlas_grade.y) * smoothstep(0.03, 0.14, g_heat) * fade * depth_soft * soft_env * 0.94;
	} else {
		// GUTTER (issue 3376: value and saturation range strictly inside the faction's own palette, never bleached to generic
		// white or orange fire): Eclipse obsidian -> deep indigo -> electric violet -> white-gold corona -> bright violet-white;
		// Meridian dark steel-slate -> deep cobalt -> electric implant blue -> luminous cyan-blue top.
		float flick_v = mix(1.0, 0.86 + 0.14 * sin(t * 42.0 + seed * 19.0), 1.0 - calm);
		float heat = clamp(baked_heat * mix(0.46, 1.0, H) * mix(0.78, 1.16, lit), 0.0, 1.0);
		vec3 norm_mid = mid_col / max(max(mid_col.r, max(mid_col.g, mid_col.b)), 0.001);
		vec3 deep = pow(clamp(norm_mid, 0.0, 1.0), vec3(3.0)) * 0.48;
		vec3 vivid = pow(clamp(norm_mid, 0.0, 1.0), vec3(1.65)) * 1.45;
		vec3 corona = accent_col * 1.95 * mix(1.0, 0.45, calm);
		vec3 palette_top = hot_col * 2.35 * mix(1.0, 0.42, calm);

		vec3 gut_col = mix(deep, vivid, smoothstep(0.14, 0.52, heat));
		gut_col = mix(gut_col, corona, smoothstep(0.54, 0.82, heat));
		float heart_m = smoothstep(0.78, 0.96, baked_heat * H) * (0.30 + 0.70 * peak_env);
		gut_col = mix(gut_col, palette_top, heart_m);
		gut_col *= flick_v * power * fx_gain;

		float emit_a = cov * smoothstep(0.03, 0.20, heat) * mix(0.38, 0.94, smoothstep(0.06, 0.68, heat)) * fade;
		// Dark obsidian void shadow (Eclipse) or dark cool ozone soot (Meridian) only when soot > 0 (never on core cards).
		float void_w = clamp(soot, 0.0, 1.0) * (has_soot_map ? 0.84 : 0.65);
		float void_a = void_w * soot_mask * cov * (1.0 - smoothstep(0.68, 1.0, age));
		vec3 void_col = soot_col * mix(0.22, 0.95, lit) * fx_gain;
		float cover = emit_a + void_a * (1.0 - emit_a);
		float emit_mix = min(emit_a * 1.75, 1.0);
		col = (gut_col * emit_mix + void_col * void_a * (1.0 - emit_mix)) / max(emit_mix + void_a * (1.0 - emit_mix), 0.0001);
		alpha = cover * depth_soft * soft_env;
	}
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


static func is_core_mat(m: Material) -> bool:
	return m is ShaderMaterial and (m as ShaderMaterial).shader != null \
		and (m as ShaderMaterial).shader.code.ends_with(CORE_FLIPBOOK)


static func _mode(faction: String, death: bool) -> float:
	match LOOK.of(faction).get("death", {}).get("style", ""):
		"shatter": return GLASS
		"peel": return GUTTER
		"arc": return GUTTER if death else FLAME
	return FLAME


static func _atlas_kind(faction: String, mode: float, death: bool, tier: String, station := false) -> String:
	if station:
		return "core_station"
	if death and tier == "wing":
		return "core_wing"
	if mode == GLASS:
		return "glasswright"
	if faction == "deathless":
		return "core_eclipse"
	if faction == "corsair":
		return "core_hullbreaker"
	if death and faction == "hegemony":
		if tier == "capital": return "meridian_capital"
		if tier in ["small", "destroyer"]: return "meridian_small"
		return "meridian_cruiser"
	return "sunward_hit"


static func _tex_path(kind: String, channel: String) -> String:
	var row: Dictionary = CORE_ATLASES.get(kind, CORE_ATLASES["sunward_hit"])
	return "res://fx/atlases/" + str(row["prefix"]) + "_" + channel + ".png"


static func _load_tex(fx, path: String) -> Texture2D:
	var cache: Dictionary = fx.dstate.get("core_atlases", {})
	if not cache.has(path):
		cache[path] = load(path)
		fx.dstate["core_atlases"] = cache
	return cache[path] as Texture2D


static func _bind_atlas(fx, m: ShaderMaterial, kind: String) -> void:
	var row: Dictionary = CORE_ATLASES.get(kind, CORE_ATLASES["sunward_hit"])
	m.set_shader_parameter("atlas", _load_tex(fx, _tex_path(kind, "color")))
	m.set_shader_parameter("motion", _load_tex(fx, _tex_path(kind, "flow")))
	m.set_shader_parameter("thickness", _load_tex(fx, _tex_path(kind, "thickness")))
	m.set_shader_parameter("atlas_rect", row["rect"])
	m.set_shader_parameter("frame_range", row["frames"])
	m.set_shader_parameter("atlas_grade", row.get("grade", Vector2.ONE))


static func _seed(p: Vector3) -> float:
	return fposmod(p.dot(Vector3(0.1731, 0.3713, 0.2271)) * 7.13, 1.0)


# issue 2419 r4 / issue 3303: fx.warmup draws this material under the loading cover and preloads all core atlases.
static func warm_mats(fx) -> Array:
	for kind in CORE_ATLASES:
		for ch in ["color", "flow", "thickness"]:
			_load_tex(fx, _tex_path(kind, ch))
	var m := _material(fx, "sunward_hit")
	m.set_shader_parameter("born", fx.now)
	m.set_shader_parameter("intensity", 0.01)
	return [m] + MERIDIAN.warm_mats(fx) + RUPTURE.warm_mats(fx, ["tissue_tear"])


# Issue 3019 run 4: the tear at the split is a spill of broken tissue chunks out of the gap, not one flat strand card.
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


static func _material(fx, kind := "sunward_hit") -> ShaderMaterial:
	var m: ShaderMaterial = fx.mat(CORE_FLIPBOOK, 1, "#define COMPAT\n" if fx.compat else "", "mat core flipbook")
	m.set_shader_parameter("atlas", _load_tex(fx, _tex_path(kind, "color")))
	m.set_shader_parameter("motion", _load_tex(fx, _tex_path(kind, "flow")))
	m.set_shader_parameter("thickness", _load_tex(fx, _tex_path(kind, "thickness")))
	var row: Dictionary = CORE_ATLASES.get(kind, CORE_ATLASES["sunward_hit"])
	m.set_shader_parameter("atlas_rect", row["rect"])
	m.set_shader_parameter("frame_range", row["frames"])
	m.set_shader_parameter("atlas_grade", row.get("grade", Vector2.ONE))
	return m


# One authored core flipbook picture. Record its origin in the hit or moving wreck's frame.
static func _body(fx, src, p: Vector3, at: float, life: float, world: float, floor_px: float, node_name: String, mode: float, push: Vector3,
		hot: Color, mid: Color, soot: float, soft: bool, power: float, frame = null, velocity := Vector3.ZERO,
		anchor: Node3D = null, atlas_kind := "sunward_hit", soot_tint := Color.TRANSPARENT, accent := Color.TRANSPARENT) -> MeshInstance3D:
	var mi: MeshInstance3D
	if is_instance_valid(anchor) and anchor.is_inside_tree():
		mi = MeshInstance3D.new()
		mi.name = node_name
		mi.mesh = fx.pictures().quad
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mi.material_override = _material(fx, atlas_kind)
		anchor.add_child(mi)
		fx.later(at + life + 0.1, fx.free_effect.bind(weakref(mi)))
	else:
		mi = fx.picture("core_body", func() -> ShaderMaterial: return _material(fx, atlas_kind), node_name)
		fx.later(at + life + 0.1, fx.free_picture.bind(weakref(mi), int(mi.get_meta("pic_gen"))))
	mi.set_meta("fx_picture_kind", "core")
	mi.set_meta("core_atlas_kind", atlas_kind)
	mi.set_meta("gas_root", p)
	if frame is Transform3D: mi.set_meta("spawn_frame", frame)
	mi.extra_cull_margin = 100.0
	var m := mi.material_override as ShaderMaterial
	_bind_atlas(fx, m, atlas_kind)
	m.render_priority = 1
	m.set_shader_parameter("born", at)
	m.set_shader_parameter("lifetime", life)
	m.set_shader_parameter("heat_hold", minf(HEAT_HOLD, life * 0.34))
	m.set_shader_parameter("extent", world)
	m.set_shader_parameter("min_pixels", floor_px)
	m.set_shader_parameter("max_extent", 0.0)
	m.set_shader_parameter("intensity", power)
	m.set_shader_parameter("calm_intensity", 1.0)
	m.set_shader_parameter("soft_flash", 1.0 if soft else 0.0)
	m.set_shader_parameter("mode", mode)
	m.set_shader_parameter("seed", fposmod(_seed(p), 1.0))
	m.set_shader_parameter("soot", soot)
	m.set_shader_parameter("has_soot_map", atlas_kind in SOOT_MAP_KINDS)
	m.set_shader_parameter("is_flash_card", false)
	m.set_shader_parameter("is_soot_card", false)
	m.set_shader_parameter("flip_life", 0.0)
	m.set_shader_parameter("impact_star", false)
	m.set_shader_parameter("impact_tight", false)
	m.set_shader_parameter("span_axis", Vector3.ZERO)
	m.set_shader_parameter("span_width", 0.0)
	m.set_shader_parameter("punch", 1.0)
	m.set_shader_parameter("velocity", velocity)
	m.set_shader_parameter("push_dir", push.normalized() if push.length() > 0.01 else Vector3.UP)
	m.set_shader_parameter("hot_col", Vector3(hot.r, hot.g, hot.b))
	m.set_shader_parameter("mid_col", Vector3(mid.r, mid.g, mid.b))
	var sc := soot_tint if soot_tint != Color.TRANSPARENT else LOOK.scorch(src.faction if src != null else LOOK.FALLBACK)
	m.set_shader_parameter("soot_col", Vector3(sc.r, sc.g, sc.b))
	var ac := accent if accent != Color.TRANSPARENT else hot
	m.set_shader_parameter("accent_col", Vector3(ac.r, ac.g, ac.b))
	var metal: bool = mode == FLAME and ((src != null and WEAP._metal_hit(src.faction)) or atlas_kind == "core_station")
	m.set_shader_parameter("metal_fire", metal)
	var warm := mid.r > mid.b
	var ember := Color(mid.r * 0.45, mid.g * 0.16, mid.b * 0.12) if (mode == FLAME and warm) else mid * 0.35
	if metal:
		var rim_fac: String = src.faction if src != null else LOOK.FALLBACK
		var rim_arr: Variant = LOOK.of(rim_fac).get("death", {}).get("rim")
		var rim := Color(float(rim_arr[0]), float(rim_arr[1]), float(rim_arr[2])) if (rim_arr is Array and rim_arr.size() >= 3) else ember
		ember = rim
		m.set_shader_parameter("metal_fire_ramp", PILOT.fire_ramp(hot, mid, rim))
	m.set_shader_parameter("ember_col", Vector3(ember.r, ember.g, ember.b))
	mi.global_position = p
	if is_instance_valid(src): fx.record_spawn(src, p, false, frame)
	return mi


# Issue 3376 run 2: faction dark soot/obsidian mantle weight for the separate authored smoke/soot layer
# (zero for Glasswright clean crystal, Chorus organic rupture, and R398 acid melt kills).
static func soot_amount(faction: String, death_tier := "", station := false, is_melt := false) -> float:
	if is_melt: return 0.0
	if station: return 0.90
	match faction:
		"corsair": return 0.92
		"deathless": return 0.82
		"voidsworn": return 0.58 if death_tier == "wing" else 0.52
		"hegemony": return 0.48
	return 0.0


# Dedicated separate authored dark soot / obsidian mantle card (issue 3376 run 2, RULEBOOK 6.9a):
# sorted behind the hot core (render_priority 0) so hit and death core pictures keep soot 0.0 while
# smoky and void deaths keep their faction-tinted volumetric mantle rising around and outliving the flame (R529).
static func soot_mantle(fx, src, p: Vector3, n: Vector3, at: float, tier: String, soft: bool,
		frame = null, beat := 1.0, duration := DEATH_LIFE, faction := LOOK.FALLBACK,
		station := false, vel_override: Variant = null) -> MeshInstance3D:
	if not p.is_finite() or duration <= 0.0: return null
	var fac: String = src.faction if src != null else faction
	if not station and (fac == "chorus" or MERIDIAN.active(src)): return null
	var is_melt: bool = src != null and DEATH.melting(src)
	var amount := soot_amount(fac, tier, station, is_melt)
	if amount <= 0.0: return null
	var mode := FLAME if station else _mode(fac, true)
	if mode == GLASS: return null
	var atlas_kind := _atlas_kind(fac, mode, true, tier, station)
	var mid := LOOK.core(LOOK.FALLBACK) if station else LOOK.core(fac)
	var hot := mid.lerp(Color.WHITE, 0.38 if mode >= 1.5 else 0.62)
	var soot_fac := LOOK.FALLBACK if station else fac
	var soot_tint := LOOK.scorch(soot_fac)
	var acc_val: Variant = LOOK.of(soot_fac).get("accent")
	var accent := acc_val if acc_val is Color else hot
	var px := death_pixels(tier) * beat
	var world: float = px * DEATH.STAGING_UNITS_PER_PIXEL
	var hull_cap := 0.0
	if src != null:
		hull_cap = float(src.hull.L) * DEATH_BODY_MAX_L * clampf(beat if beat > 0.0 else 1.0, 0.0, 1.0)
		world = minf(world, hull_cap)
	elif station:
		hull_cap = 30.0 * clampf(beat if beat > 0.0 else 1.0, 0.0, 1.0)
		world = minf(world, hull_cap)
	var vel: Vector3 = vel_override if vel_override is Vector3 else (src.get_meta("death_velocity", Vector3.ZERO) * 0.5 if src != null else Vector3.ZERO)
	# Soot mantle outlives the brief 0.70 s flame slightly (R529: brief flame fades fast to gas/smoke).
	var life: float = clampf(duration * 1.40, duration, 1.05)
	var mi := _body(fx, src, p, at, life, world, px, "fx_death_soot", mode, n, hot, mid, amount, soft,
		1.0 if soft else 3.8, frame, vel, null, atlas_kind, soot_tint, accent)
	mi.set_meta("fx_picture_kind", "soot")
	var m := mi.material_override as ShaderMaterial
	m.render_priority = 0
	m.set_shader_parameter("is_soot_card", true)
	m.set_shader_parameter("flip_life", duration)
	m.set_shader_parameter("max_extent", hull_cap)
	m.set_shader_parameter("heat_hold", minf(HEAT_HOLD, duration * 0.34))
	return mi


# Dedicated 2-to-5-frame authored flash card (flash_burst / flash_prism) sorted above the core fireball.
static func flash_card(fx, src, p: Vector3, at: float, life: float, world: float, floor_px: float,
		atlas_kind: String, faction: String, soft: bool, power := 4.4, frame = null, mode_override := -1.0) -> MeshInstance3D:
	if not p.is_finite() or life <= 0.0 or world <= 0.0: return null
	var mid := LOOK.core(faction)
	var mode_val := mode_override if mode_override >= 0.0 else _mode(faction, true)
	var hot := mid.lerp(Color.WHITE, 0.38 if mode_val >= 1.5 else 0.72)
	var acc: Variant = LOOK.of(faction).get("accent")
	var accent := acc if acc is Color else hot
	var mi := _body(fx, src, p, at, life, world, floor_px, "fx_death_flash", mode_val, Vector3.UP,
		hot, mid, 0.0, soft, 1.2 if soft else power, frame, Vector3.ZERO, null, atlas_kind, LOOK.scorch(faction), accent)
	mi.set_meta("fx_picture_kind", "flash")
	var m := mi.material_override as ShaderMaterial
	m.render_priority = 2
	m.set_shader_parameter("is_flash_card", true)
	m.set_shader_parameter("heat_hold", minf(0.08, life * 0.45))
	return mi


# Authored Blender flipbook pinned cleanly between world endpoints a and b (replaces RIBBON k==6 arcs and k==0 cables).
static func span_card(fx, src, a: Vector3, b: Vector3, at: float, life: float, width: float,
		atlas_kind: String, faction: String, power := 3.6, frame = null, mode_val := GUTTER) -> MeshInstance3D:
	if not a.is_finite() or not b.is_finite() or life <= 0.0: return null
	var delta := b - a
	var length := delta.length()
	if length < 1e-3: return null
	var mid := LOOK.core(faction)
	var hot := mid.lerp(Color.WHITE, 0.72)
	var acc: Variant = LOOK.of(faction).get("accent")
	var accent := acc if acc is Color else hot
	var centre := (a + b) * 0.5
	var mi := _body(fx, src, centre, at, life, length * 1.06, 0.0, "fx_death_" + atlas_kind, mode_val, Vector3.UP,
		hot, mid, 0.0, false, power, frame, Vector3.ZERO, null, atlas_kind, LOOK.scorch(faction), accent)
	mi.set_meta("fx_picture_kind", atlas_kind)
	var m := mi.material_override as ShaderMaterial
	m.render_priority = 2
	m.set_shader_parameter("span_axis", delta / length)
	# Cap cross-gap card thickness so longer spans never balloon into wide ribbons (Ryan Dec 9 rule 1).
	m.set_shader_parameter("span_width", minf(maxf(width, length * 0.10), maxf(width * 1.8, 0.35)))
	m.set_shader_parameter("heat_hold", life * 0.5)
	return mi


# Authored Eclipse inward-collapsing singularity filament flipbook (replaces SPRITE k==18 implosion dots).
static func implode_card(fx, src, centre: Vector3, at: float, life: float, world: float, faction: String, frame = null) -> MeshInstance3D:
	if not centre.is_finite() or life <= 0.0 or world <= 0.0: return null
	var mid := LOOK.core(faction)
	var hot := mid.lerp(Color.WHITE, 0.38)
	var acc: Variant = LOOK.of(faction).get("accent")
	var accent := acc if acc is Color else hot
	var is_melt: bool = src != null and DEATH.melting(src)
	var mi := _body(fx, src, centre, at, life, world, 18.0, "fx_death_implode", GUTTER, Vector3.UP,
		hot, mid, 0.0 if is_melt else 0.75, fx.reduce_flashing, 1.4 if fx.reduce_flashing else 4.0, frame, Vector3.ZERO, null,
		"death_implode", LOOK.scorch(faction), accent)
	mi.set_meta("fx_picture_kind", "implode")
	var m := mi.material_override as ShaderMaterial
	m.render_priority = 2
	m.set_shader_parameter("heat_hold", minf(0.18, life * 0.45))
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


# Kept for the authored pilot bench. Runtime deaths use the same authored core flipbook path.
static func big_core(fx, src, p: Vector3, frame, tier: String, n: Vector3, _wreck: Node3D = null) -> void:
	death_body(fx, src, p, n, fx.now, tier, fx.reduce_flashing, frame)


static func death_pixels(tier: String) -> float:
	return HEAVY_HIT_PX * float(DEATH_SCALE[tier])


# Deaths and follow-on pops size the same authored core flipbook. A cruiser and capital
# clear the largest heavy-hit floor, even when the beat uses the calm lane.
static func death_body(fx, src, p: Vector3, n: Vector3, at: float, tier: String,
		soft: bool, frame = null, beat := 1.0, duration := DEATH_LIFE, faction := LOOK.FALLBACK,
		station := false, vel_override: Variant = null) -> MeshInstance3D:
	if not station and (src.faction if src != null else faction) == "chorus": return null  # Tissue ruptures, it does not burn.
	# Issue 3139 (Neon 3116 Gap A): a dying Meridian hull pops as its baked capacitor pop, never the GUTTER glow ball.
	if not station and MERIDIAN.active(src):
		MERIDIAN.pop(fx, src, p, n, at, soft, frame, beat)
		return null
	var scale := float(DEATH_SCALE[tier]) * beat
	var px := death_pixels(tier) * beat
	var vel: Vector3 = vel_override if vel_override is Vector3 else (src.get_meta("death_velocity", Vector3.ZERO) * 0.5 if src != null else Vector3.ZERO)
	# The authored Glasswright split is stored light, not a competing fire or gas source.
	if not station and beat == 1.0 and duration == DEATH_LIFE and PILOT.death_key(src) == PILOT.GLASS:
		var glass_card := PILOT.draw(fx, PILOT.GLASS, "core", p, n, at, src.hull.L * 0.72, 0.65,
				2.1, 38.0, soft, src, null, vel, frame, true)
		if glass_card != null: return glass_card
	return hit_body(fx, src, p, n, at, duration, px, soft, 1.0 if soft else 3.8,
		Color.WHITE, false, 0.0, frame, "", scale, vel, faction, tier, beat, null, station)


# The authored fire/energy body of a staged hit (torpedo, shell) or death core: same pool name
# (fx_staged_body / fx_death_core), clock, size and intensity values, backed by Blender flipbooks.
static func hit_body(fx, src, centre: Vector3, n: Vector3, at: float, duration: float, body_px: float, soft: bool, power: float,
		_contact: Color, energy: bool, flash_px := 0.0, frame = null, hit_profile := "",
		death_scale := 0.0, velocity := Vector3.ZERO, fallback_faction := LOOK.FALLBACK, death_tier := "", death_beat := 0.0,
		anchor: Node3D = null, station := false) -> MeshInstance3D:
	var faction: String = src.faction if src != null else fallback_faction
	var is_death := death_scale > 0.0
	# Issue 3303 run 2: station falls always burn in warm industrial FLAME mode regardless of holder faction.
	var mode := FLAME if station else _mode(faction, is_death)
	var atlas_kind := _atlas_kind(faction, mode, is_death, death_tier, station)
	var mid := LOOK.core(LOOK.FALLBACK) if station else LOOK.core(faction)
	var hot := mid.lerp(Color.WHITE, 0.38 if mode >= 1.5 else 0.62)
	var soot_fac := LOOK.FALLBACK if station else faction
	var soot_tint := LOOK.scorch(soot_fac)
	var acc_val: Variant = LOOK.of(soot_fac).get("accent")
	var accent := acc_val if acc_val is Color else hot
	# Gas and faction soot belong to the separate authored smoke/soot layers, never baked into the core card.
	var soot := 0.0
	var life: float = minf(duration, 0.66)
	if energy: life = minf(duration, 0.36)
	var layered := not is_death and hit_profile.is_empty()
	var world: float = body_px * DEATH.STAGING_UNITS_PER_PIXEL * (1.1 if layered else 1.0)
	if src != null and layered: world = minf(world, float(src.hull.L) * 0.42)
	var booked: float = flash_px * DEATH.STAGING_UNITS_PER_PIXEL if flash_px > 0.0 else INF
	world = minf(world, booked)
	if src != null and is_death:
		world = minf(world, float(src.hull.L) * DEATH_BODY_MAX_L * clampf(death_beat if death_beat > 0.0 else 1.0, 0.0, 1.0))
	var hull_cap := 0.0
	if src != null and is_death:
		hull_cap = float(src.hull.L) * DEATH_BODY_MAX_L * clampf(death_beat if death_beat > 0.0 else 1.0, 0.0, 1.0)
	elif station and is_death:
		var st_cap := 30.0 * clampf(death_beat if death_beat > 0.0 else 1.0, 0.0, 1.0)
		world = minf(world, st_cap)
		hull_cap = st_cap
	var mi := _body(fx, src, centre, at, life, world, body_px * (0.8 if layered else 1.0), "fx_death_core" if is_death else "fx_staged_body", mode, n, hot, mid, soot, soft, power, frame, velocity, anchor, atlas_kind, soot_tint, accent)
	if is_death:
		mi.set_meta("death_core_tier", death_tier)
		mi.set_meta("death_core_beat", death_beat)
	var m := mi.material_override as ShaderMaterial
	m.set_shader_parameter("max_extent", hull_cap)
	m.set_shader_parameter("lifetime", duration if duration <= 0.70 else life)
	m.set_shader_parameter("impact_star", hit_profile == "star")
	m.set_shader_parameter("impact_tight", hit_profile == "tight")
	if not energy and mode == FLAME and layered:
		m.set_shader_parameter("punch", 1.7)
		m.set_shader_parameter("extent", minf(world * 1.25, booked))
	return mi
